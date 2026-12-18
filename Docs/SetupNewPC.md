# Setting up the new PC (2026-12-15)

The project moved to a new machine on 2026-12-14: a **desktop**, Gigabyte
B650M, Ryzen 7 7700X, GeForce RTX 3070 Ti (plus the CPU's Radeon iGPU),
31 GB RAM, Godot 4.8. The old Legion Go folders (`C:\Users\lbaun\Documents\brickcity`,
every `bc-*` worktree) do not exist here. Everything the chats committed is
on `main` (`3c630d3f`, pushed).

## 1. What is missing (checked 2026-12-15)

| Needed for | Tool | State |
|---|---|---|
| everything (worktrees, merges, Claude Code's Bash) | Git for Windows | **installed 2026-12-15** (2.56.1, `C:\Program Files\Git`) |
| the build (`python -m SCons`), `heat_sum.py` | Python 3 + SCons | **installed** (3.13.17 user install, SCons 4.11.1) |
| the build (MSVC) | Visual Studio Build Tools, C++ workload + Windows SDK | **installed** (2022 Build Tools, MSVC 14.44, SDK 10.0.26100) |
| probes and passes | Godot 4.8 **console** exe | installed 2026-12-15: `C:\Tools\Godot\Godot_v4.8-stable_win64_console.exe` (and the editor exe beside it; official zip, SHA-512 checked). Use this path in place of CLAUDE.md's 4.6.2 one |
| editing | VS Code (optional) | **installed** |

Shells opened before the install do not have the new PATH: use
`C:\Program Files\Git\cmd\git.exe` and
`%LOCALAPPDATA%\Programs\Python\Python313\python.exe`, or a new terminal.

First build on this PC (2026-12-15): `python -m SCons` in `gdextension\brick`
built cleanly in about a minute. Checked in Godot 4.8: the old parse-error chain
loads, `hull_flood_probe`, `hull_air_probe`, `hull_probe`, `td_probe` pass.
`swarm_probe` fails "it closes on the goal" (2.2 m of the 3 m wanted) at
uncapped headless frame rates and passes with `--fixed-fps 60`: it counts frames,
not time, and this PC's frames are shorter. Not caused by the renames; the
probe's owner should make it time-based.
| heat log | `tools/heat_log.ps1` at login | not in Startup; and its sensor does not work here (section 4) |

`winget` is present, so everything installs from a terminal.

## 2. Install (each in a terminal; the Build Tools ask for admin)

```powershell
winget install --id Git.Git -e
winget install --id Python.Python.3.13 -e
winget install --id Microsoft.VisualStudio.2022.BuildTools -e --override "--passive --wait --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended"
winget install --id Microsoft.VisualStudioCode -e
```

Then open a **new** terminal (so PATH is fresh) and:

```powershell
python -m pip install scons
git config --global user.name "Lukas"
```

- If `python` still opens the Microsoft Store: Settings -> Apps -> Advanced app
  settings -> App execution aliases, turn off the two Python aliases.
- Git asks you to sign in to GitHub (a browser window) on the first push.
- VS Code extensions worth adding: *godot-tools* (GDScript) and *C/C++*.
- Godot: download the 4.8 **console** build too (the Windows zip has both
  `Godot_v4.8-stable_win64.exe` and `..._console.exe`). Put both in a folder
  outside OneDrive, e.g. `C:\Tools\Godot\` (done on this PC).

## 3. Move the project out of OneDrive (recommended)

The project is in `OneDrive\Desktop\Godot Games`. OneDrive syncs `.git`,
`.godot` and the build output while they change: files get locked mid-build,
can become cloud-only placeholders (brickcity's `.git` already is a OneDrive
reparse point), and 3.5 GB churns. `Documents` is redirected to OneDrive too,
so use a plain folder, e.g. `C:\dev\brickcity` (copy with Godot and all chats closed, then work only in the new copy).

**Done 2026-12-16:** copied to `C:\dev\brickcity` (every file checked: same count and bytes); the
live worktrees (`C:\dev\bc-rills`, `C:\Users\lbaun\bc-dungeon`, `C:\Users\lbaun\bc-puzzles-room`)
repaired to it, and bc-dungeon's godot-cpp junction relinked to its godot-cpp. The OneDrive copy is
deleted once OneDrive is unlinked. A "Godot Games" shortcut on the Desktop opens `C:\dev`.

## 4. First steps after the install (a Claude chat can do these)

In brickcity's main folder:

1. `git status`: see what is uncommitted (the 4.8 upgrade's own changes to
   `project.godot` and `.import`/`.uid` files, the user's old uncommitted
   `project.godot`, `scenes/terrain_test.tscn`, `CLAUDE.md` edits). Commit the
   4.8 upgrade on its own. (Done 2026-12-15 as `14382728`; `CLAUDE.md`'s
   spaces-to-tabs edit was left uncommitted.)
2. `git worktree prune`: forgets the 60+ worktrees whose folders were on the
   old PC. `.claude\worktrees\` (2.3 GB) is a copy of old chat worktrees whose
   `.git` files point at the old paths; check none holds work you want, then
   delete it.
3. Build the library: in `gdextension\brick`, `python -m SCons` and
   `python -m SCons target=template_release`. The first build also rebuilds
   godot-cpp's libraries for this compiler. Godot's editor must be closed (it
   locks the DLL).
4. `Godot_v4.8-stable_win64_console.exe --headless --path . --import`, then
   open the editor: the 4.8 parse errors in `scripts/hulls/hull_water.gd`
   should be gone (fixed 2026-12-15: `HullFlow.get` -> `amount`, LaneGraph's
   stored arrays renamed to plural; both clashed with 4.8's name checks).
5. Probes that touch the fix: `hull_flood_probe`, `hull_air_probe`,
   `hull_probe`, `ghost_hull_probe`, `swarm_probe`, `td_probe`.

godot-cpp is built against the 4.6 API (`compatibility_minimum = "4.6"`),
which 4.8 loads. Moving godot-cpp to its 4.8 branch is optional, later.

## 5. CLAUDE.md is written for the old PC

To change once the folder is settled:

- Paths: the main folder, `C:\Users\lbaun\Documents\...` worktree paths, the
  console Godot (`Downloads\godot_bin_tmp\Godot_v4.6.2-...`).
- **The crash / heat / driver-memory sections are about the Legion Go**
  (Ryzen Z1 Extreme, its AMD driver). On this desktop:
  - `heat_log.ps1` reads Windows' ACPI thermal zone, which here reports a
    fixed 16.9 C: it does not see the CPU. A real reading needs a sensor
    tool (LibreHardwareMonitor or HWiNFO) the logger can read, or the heat
    rules can be relaxed (a 7700X with a desktop cooler is built to run at
    up to 95 C under boost; "held back at 99 C" was the Z1's limit).
  - The driver-memory leak was the Z1's AMD driver; the game should now draw
    on the RTX 3070 Ti. Check the monitor is plugged into the GeForce card,
    and that Godot reports the 3070 Ti at start.
  - Timing numbers from the old PC are not comparable with new ones.

**Done 2026-12-18:** CLAUDE.md now names `C:\dev\brickcity` and the 4.8 console Godot, replaces
the Legion Go's crash, heat and driver-memory sections with "The machine" (this desktop's specs;
the monitor is on the GeForce), and says every measurement from before 2026-12-14 is void.
