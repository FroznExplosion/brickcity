#include "process_memory.h"

#include <godot_cpp/core/class_db.hpp>

#include <chrono>
#include <cstdint>
#include <vector>

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
// PSAPI_VERSION 2: GetProcessMemoryInfo / GetPerformanceInfo are kernel32's
// K32 forms, so no psapi.lib.
#define PSAPI_VERSION 2
#include <psapi.h>
#include <winternl.h>
#endif

namespace {

constexpr double MB = 1024.0 * 1024.0;

#ifdef _WIN32
typedef LONG(WINAPI *NtQuerySystemInformationFn)(ULONG, PVOID, ULONG, PULONG);

double own_private_mb() {
    PROCESS_MEMORY_COUNTERS_EX pmc{};
    pmc.cb = sizeof(pmc);
    if (!GetProcessMemoryInfo(GetCurrentProcess(), reinterpret_cast<PROCESS_MEMORY_COUNTERS *>(&pmc), sizeof(pmc))) {
        return -1.0;
    }
    return double(pmc.PrivateUsage) / MB;
}

/// Every process's private bytes summed (what Get-Process's
/// PrivateMemorySize64 sums: SYSTEM_PROCESS_INFORMATION.PrivatePageCount).
double all_private_mb() {
    static NtQuerySystemInformationFn query = reinterpret_cast<NtQuerySystemInformationFn>(
            GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "NtQuerySystemInformation"));
    if (query == nullptr) {
        return -1.0;
    }
    // The list is ~200-400 KB; grown and retried while it does not fit.
    thread_local std::vector<uint8_t> buf(512 * 1024);
    for (int tries = 0; tries < 4; tries++) {
        ULONG need = 0;
        const LONG st = query(5 /* SystemProcessInformation */, buf.data(), ULONG(buf.size()), &need);
        if (st == LONG(0xC0000004) /* STATUS_INFO_LENGTH_MISMATCH */) {
            buf.resize(size_t(need) + 64 * 1024);
            continue;
        }
        if (st < 0) {
            return -1.0;
        }
        uint64_t sum = 0;
        size_t at = 0;
        while (true) {
            const SYSTEM_PROCESS_INFORMATION *p = reinterpret_cast<const SYSTEM_PROCESS_INFORMATION *>(buf.data() + at);
            sum += uint64_t(p->PrivatePageCount);
            if (p->NextEntryOffset == 0) {
                break;
            }
            at += p->NextEntryOffset;
        }
        return double(sum) / MB;
    }
    return -1.0;
}
#endif

} // namespace

void ProcessMemory::_bind_methods() {
    ClassDB::bind_static_method("ProcessMemory", D_METHOD("sample"), &ProcessMemory::sample);
    ClassDB::bind_static_method("ProcessMemory", D_METHOD("private_mb"), &ProcessMemory::private_mb);
}

double ProcessMemory::private_mb() {
#ifdef _WIN32
    return own_private_mb();
#else
    return -1.0;
#endif
}

Dictionary ProcessMemory::sample() {
    const auto t0 = std::chrono::steady_clock::now();
    double own = -1.0, commit = -1.0, procs = -1.0, free_mb = -1.0, total = -1.0;
#ifdef _WIN32
    own = own_private_mb();
    PERFORMANCE_INFORMATION pi{};
    pi.cb = sizeof(pi);
    if (GetPerformanceInfo(&pi, sizeof(pi))) {
        const double page = double(pi.PageSize);
        commit = double(pi.CommitTotal) * page / MB;
        free_mb = double(pi.PhysicalAvailable) * page / MB;
        total = double(pi.PhysicalTotal) * page / MB;
    }
    procs = all_private_mb();
#endif
    Dictionary d;
    d["private_mb"] = own;
    d["commit_mb"] = commit;
    d["procs_mb"] = procs;
    d["driver_mb"] = (commit >= 0.0 && procs >= 0.0) ? commit - procs : -1.0;
    d["free_mb"] = free_mb;
    d["total_mb"] = total;
    d["us"] = double(std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now() - t0).count());
    return d;
}
