#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>

using namespace godot;

/// THE PROCESS'S AND THE MACHINE'S MEMORY, CHEAPLY (the metrics panel,
/// scripts/render/metrics_panel.gd; Docs/TerrainRegions.md 2.2).
///
/// What Godot does not report: this process's private bytes (what Task
/// Manager's "Commit size" shows), the system's committed memory, and every
/// process's private bytes summed -- committed minus that sum is the memory
/// no program holds (kernel and drivers; the AMD driver's leak, CLAUDE.md
/// "Low memory that is not the game"). Same definitions as tools/heat_log.ps1.
///
/// `sample()` is one Windows call per figure (GetProcessMemoryInfo,
/// GetPerformanceInfo, NtQuerySystemInformation for the process list): about
/// a millisecond with ~300 processes, so callers run it on a worker every
/// second or two, never in a frame. Thread-safe: it touches no shared state.
/// Not Windows: every figure is -1.
class ProcessMemory : public RefCounted {
    GDCLASS(ProcessMemory, RefCounted)

protected:
    static void _bind_methods();

public:
    /// {"private_mb": this process, "commit_mb": committed system-wide,
    ///  "procs_mb": every process's private bytes summed,
    ///  "driver_mb": commit_mb - procs_mb, "free_mb": available physical,
    ///  "total_mb": physical RAM, "us": how long the sample took}
    static Dictionary sample();
    /// This process's private bytes only (one call, microseconds).
    static double private_mb();
};
