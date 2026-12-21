// A sampling profiler for Windows (Docs/TerrainGen2.md 21). Starts a command,
// about every millisecond suspends each of its busy threads (CPU used since the
// last look), walks the stack, and at exit writes the hottest functions (self
// and total) and lines. Names come from the modules' .pdb: build the library
// with `python -m SCons pdb=yes`. Godot itself ships none (its frames are ?).
//
//   tools\sampler\build.bat          (needs the VS 2022 Build Tools)
//   sampler.exe <out.txt> <module filter> <command...>
//   sampler.exe prof.txt libbrick C:\Tools\Godot\Godot_v4.8-stable_win64.exe --headless --path . --script res://...
//
// Run the NON-console exe: the _console one is a wrapper that starts it as a
// child. Only stacks with a frame whose name holds the filter count ("" all).
// Environment:
//   SAMPLER_FOCUS=name  also the five callers above each sample in `name`
//   SAMPLER_MAIN=1      the main thread only, idle or not (where it waits);
//                       walking its stack stops it, so frames it is in grow
//   SAMPLER_RAW=path    every sample, wall-clock time then frames, a line each
//
// Timing: nothing else running (CLAUDE.md); it slows what it samples a little.
#define NOMINMAX
#include <windows.h>
#include <dbghelp.h>
#include <tlhelp32.h>
#include <psapi.h>
#include <cstdio>
#include <string>
#include <vector>
#include <unordered_map>
#include <unordered_set>
#include <map>
#include <algorithm>
#pragma comment(lib, "dbghelp.lib")
#pragma comment(lib, "winmm.lib")

struct Stack { std::vector<DWORD64> pc; double t = 0; };

int main(int argc, char **argv) {
	if (argc < 4) { printf("usage: sampler out.txt module cmd...\n"); return 2; }
	std::string out = argv[1], modf = argv[2], cmd;
	for (int i = 3; i < argc; i++) { if (i > 3) cmd += " "; std::string a = argv[i]; if (a.find(' ') != std::string::npos) cmd += "\"" + a + "\""; else cmd += a; }
	STARTUPINFOA si{ sizeof(si) }; PROCESS_INFORMATION pi{};
	std::vector<char> cl(cmd.begin(), cmd.end()); cl.push_back(0);
	if (!CreateProcessA(nullptr, cl.data(), nullptr, nullptr, FALSE, 0, nullptr, nullptr, &si, &pi)) { printf("CreateProcess failed %lu\n", GetLastError()); return 1; }
	HANDLE hp = pi.hProcess;
	SymSetOptions(SYMOPT_UNDNAME | SYMOPT_LOAD_LINES);
	SymInitialize(hp, nullptr, FALSE);
	timeBeginPeriod(1);
	std::vector<Stack> stacks; stacks.reserve(1 << 20);
	std::unordered_map<DWORD, HANDLE> threads;
	std::unordered_map<DWORD, ULONG64> cycles;
	long ticks = 0;
	DWORD last_enum = 0, last_mods = 0; int nmods = 0;
	while (WaitForSingleObject(hp, 0) == WAIT_TIMEOUT) {
		DWORD now = GetTickCount();
		if (now - last_mods > 200) {
			last_mods = now;
			HMODULE mods[1024]; DWORD need = 0;
			if (EnumProcessModulesEx(hp, mods, sizeof(mods), &need, LIST_MODULES_ALL) && (int)(need / sizeof(HMODULE)) != nmods) {
				nmods = need / sizeof(HMODULE);
				for (int i = 0; i < nmods; i++) {
					char path[MAX_PATH]; MODULEINFO mi;
					if (!GetModuleFileNameExA(hp, mods[i], path, MAX_PATH) || !GetModuleInformation(hp, mods[i], &mi, sizeof(mi))) continue;
					SymLoadModuleEx(hp, nullptr, path, nullptr, (DWORD64)mi.lpBaseOfDll, mi.SizeOfImage, nullptr, 0);
				}
			}
		}
		if (now - last_enum > 50) {
			last_enum = now;
			HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
			THREADENTRY32 te{ sizeof(te) };
			std::unordered_set<DWORD> alive;
			if (Thread32First(snap, &te)) do {
				if (te.th32OwnerProcessID != pi.dwProcessId) continue;
				alive.insert(te.th32ThreadID);
				if (!threads.count(te.th32ThreadID)) {
					HANDLE th = OpenThread(THREAD_SUSPEND_RESUME | THREAD_GET_CONTEXT | THREAD_QUERY_INFORMATION, FALSE, te.th32ThreadID);
					if (th) threads[te.th32ThreadID] = th;
				}
			} while (Thread32Next(snap, &te));
			CloseHandle(snap);
			for (auto it = threads.begin(); it != threads.end();) {
				if (!alive.count(it->first)) { CloseHandle(it->second); it = threads.erase(it); } else ++it;
			}
		}
		ticks++;
		static const bool main_only = getenv("SAMPLER_MAIN") != nullptr;
		for (auto &kv : threads) {
			if (main_only && kv.first != pi.dwThreadId) continue;
			HANDLE th = kv.second;
			ULONG64 cy = 0; QueryThreadCycleTime(th, &cy);
			ULONG64 &was = cycles[kv.first];
			bool idle = cy - was < 200000;   // < ~0.05 ms of CPU since the last look
			was = cy;
			if (idle && !main_only) continue;
			if (SuspendThread(th) == (DWORD)-1) continue;
			CONTEXT ctx{}; ctx.ContextFlags = CONTEXT_FULL;
			if (GetThreadContext(th, &ctx)) {
				STACKFRAME64 sf{};
				sf.AddrPC.Offset = ctx.Rip; sf.AddrPC.Mode = AddrModeFlat;
				sf.AddrFrame.Offset = ctx.Rbp; sf.AddrFrame.Mode = AddrModeFlat;
				sf.AddrStack.Offset = ctx.Rsp; sf.AddrStack.Mode = AddrModeFlat;
				Stack s;
				{ FILETIME ft; GetSystemTimePreciseAsFileTime(&ft); ULARGE_INTEGER u; u.LowPart = ft.dwLowDateTime; u.HighPart = ft.dwHighDateTime; s.t = (double)(u.QuadPart - 116444736000000000ULL) / 1e7; }
				for (int d = 0; d < 48; d++) {
					if (!StackWalk64(IMAGE_FILE_MACHINE_AMD64, hp, th, &sf, &ctx, nullptr, SymFunctionTableAccess64, SymGetModuleBase64, nullptr)) break;
					if (!sf.AddrPC.Offset) break;
					s.pc.push_back(sf.AddrPC.Offset);
				}
				if (!s.pc.empty()) stacks.push_back(std::move(s));
			}
			ResumeThread(th);
		}
		Sleep(1);
	}
	DWORD code = 0; GetExitCodeProcess(hp, &code);
	// resolve
	std::unordered_map<DWORD64, std::string> fn_cache, line_cache;
	auto mod_of = [&](DWORD64 a) -> std::string {
		IMAGEHLP_MODULE64 m{ sizeof(m) };
		if (SymGetModuleInfo64(hp, a, &m)) return m.ModuleName; return "?";
	};
	auto fname = [&](DWORD64 a) -> const std::string & {
		auto it = fn_cache.find(a); if (it != fn_cache.end()) return it->second;
		char buf[sizeof(SYMBOL_INFO) + 512]; SYMBOL_INFO *si2 = (SYMBOL_INFO *)buf; si2->SizeOfStruct = sizeof(SYMBOL_INFO); si2->MaxNameLen = 511;
		DWORD64 disp = 0; std::string n;
		if (SymFromAddr(hp, a, &disp, si2)) n = mod_of(a) + "!" + si2->Name; else n = mod_of(a) + "!?";
		return fn_cache[a] = n;
	};
	auto lname = [&](DWORD64 a) -> const std::string & {
		auto it = line_cache.find(a); if (it != line_cache.end()) return it->second;
		IMAGEHLP_LINE64 ln{ sizeof(ln) }; DWORD disp = 0; std::string n;
		if (SymGetLineFromAddr64(hp, a, &disp, &ln)) { std::string f = ln.FileName; auto p = f.find_last_of("\\/"); n = f.substr(p + 1) + ":" + std::to_string(ln.LineNumber); }
		else n = "?";
		return line_cache[a] = n;
	};
	// only stacks that touch the module
	std::map<std::string, long> self_f, total_f, self_l;
	long n_mod = 0;
	for (auto &s : stacks) {
		bool in = false;
		for (auto a : s.pc) if (fname(a).find(modf) != std::string::npos) { in = true; break; }
		if (!in) continue;
		n_mod++;
		self_f[fname(s.pc[0])]++;
		// self line: first frame in module
		for (auto a : s.pc) if (fname(a).find(modf) != std::string::npos) { self_l[fname(a) + "  " + lname(a)]++; break; }
		std::unordered_set<std::string> seen;
		for (auto a : s.pc) { const std::string &f = fname(a); if (seen.insert(f).second) total_f[f]++; }
	}
	FILE *fo = fopen(out.c_str(), "w");
	fprintf(fo, "exit %lu, ticks %ld, samples %zu, in module %ld\n", code, ticks, stacks.size(), n_mod);
	auto dump = [&](const char *title, std::map<std::string, long> &m, int n) {
		std::vector<std::pair<long, std::string>> v; for (auto &kv : m) v.push_back({ kv.second, kv.first });
		std::sort(v.rbegin(), v.rend());
		fprintf(fo, "\n== %s ==\n", title);
		for (int i = 0; i < (int)v.size() && i < n; i++) fprintf(fo, "%6.2f%%  %7ld  %s\n", 100.0 * v[i].first / std::max(1L, n_mod), v[i].first, v[i].second.c_str());
	};
	dump("self (function)", self_f, 60);
	dump("total (function)", total_f, 80);
	dump("self (line, first frame in module)", self_l, 80);
	if (const char *raw = getenv("SAMPLER_RAW")) {
		FILE *fr = fopen(raw, "w");
		for (auto &s : stacks) {
			fprintf(fr, "%.4f", s.t);
			for (size_t k = 0; k < s.pc.size() && k < 40; k++) { std::string f = fname(s.pc[k]); auto b = f.find('!'); fprintf(fr, "\t%s", (b != std::string::npos ? f.substr(b + 1) : f).c_str()); }
			fprintf(fr, "\n");
		}
		fclose(fr);
	}
	const char *focus = getenv("SAMPLER_FOCUS");
	if (focus) {
		std::map<std::string, long> callers;
		for (auto &s : stacks) {
			for (size_t i = 0; i < s.pc.size(); i++) {
				if (fname(s.pc[i]).find(focus) == std::string::npos) continue;
				std::string chain;
				for (size_t k = i + 1; k < s.pc.size() && k <= i + 5; k++) {
					std::string f = fname(s.pc[k]); auto b = f.find('!'); if (b != std::string::npos) f = f.substr(b + 1);
					chain += (k > i + 1 ? " < " : "") + f + "@" + lname(s.pc[k]);
				}
				callers[chain]++;
				break;
			}
		}
		dump("callers of focus", callers, 40);
	}
	fclose(fo);
	printf("done: exit %lu, %zu samples, %ld in module\n", code, stacks.size(), n_mod);
	return 0;
}
