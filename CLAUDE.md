# Printed Brick City — working here

Several Claude chats work on this project at once. These rules exist so they do
not step on each other.

## One chat, one worktree

- Each chat works in **its own git worktree** on its own branch, never in another
  chat's folder. The main folder (`C:\Users\lbaun\Documents\brickcity`, branch
  `main`) is where the user runs Godot; work reaches it by merging.
- **Before each task:** bring your branch up to date — `git merge main` (or
  `git rebase main` if the branch is private and unpushed).
- **When something works:** merge it into `main` promptly, small and often — a
  feature or a fix, not a week of work. From the main folder:
  `git merge --no-ff <branch>` then `git push origin main`.
- **Uncommitted work in the main folder is allowed** (some areas keep work
  there). Git refuses a merge that would change a file with uncommitted edits;
  if that happens, do not force it or stash someone else's work — tell the user
  which file, and wait for that area to commit.
- Stage only your own files. Never commit another area's half-finished work.
- Temporary worktrees for experiments go in your scratchpad and are removed
  when done (`git worktree remove`).
- **Remove the godot-cpp junction FIRST** (see Building):
  `cmd /c rmdir <worktree>\gdextension\brick\godot-cpp`, check it is gone,
  then `git worktree remove`. A forced `git worktree remove` (or any recursive
  delete) follows the junction and empties the MAIN folder's godot-cpp --
  sources and built library -- which breaks every worktree's build. It
  happened once (2026-09-25). To restore it, CLONE it standalone
  (`git clone https://github.com/godotengine/godot-cpp.git` into that folder,
  then check out the commit `git submodule status` names) and run a full
  `python -m SCons` in the main folder. Not `git submodule update --init`: that
  leaves a `.git` FILE with a relative path, which breaks `git status` in every
  worktree that reaches it through a junction.

## Areas

Advisory, to keep merges clean. Anyone may make a small change anywhere; a large
change in another area is that area's job.

| Area | Owns |
|---|---|
| Build mode | `scripts/workshop/`, `scripts/build/`, materials (`scripts/render/brick_materials.gd`, `shaders/brick*.gdshader*`, the material tables in `brick_grid.h`, `textures/`), `Docs/Parts/`, `content/base/builds/` |
| Terrain and water | `brick_terrain.*`, `scripts/terrain/`, `scripts/water/`, `heightfield_*`, `shaders/terrain*`, `shaders/water*` |
| Weapons and effects | `scripts/guns/`, `scripts/combat/`, `scripts/loot/`, `scripts/elements/`, `scripts/effects/`, `scripts/status/`, `scripts/autoload/`, `tools/tests/` |
| Tower defense | `scripts/td/` and `scripts/ghosts/` (the modules from BoomerBorder), `scripts/defense/`, `scenes/defense.tscn`, `tools/probes/td_probe.gd` + `td_checks/`, `Docs/Defense.md` |
| Estate (co-op haunted house, kept apart to move to its own project; Docs/Estate.md) | `scripts/estate/`, `scenes/estate/`, `content/estate/`, `tools/probes/estate_*`, `Docs/Estate.md`, `Docs/HauntRun.md`; until stage 0 moves them: `scripts/haunt/`, `scenes/haunt_room.tscn` |
| Disasters | `scripts/disasters/`, `shaders/disaster_*`, `tools/probes/disaster_probe.gd`, `Docs/Disasters.md` |
| City and buildings (shared) | `scripts/city_scene.gd`, `scripts/city/`, `scripts/rooms/`, `scripts/destruction/`, `scripts/build/tower_recipe.gd` — small changes by anyone, merged soon |

## Where a script goes

No loose scripts at the top of the project, of `scripts/` (only
`city_scene.gd`) or of `tools/` (only the heat tools and `test_window.cfg`).
A new script goes in the folder of what it is part of:

- `scripts/`: `build/` (parts, recipes, placing), `workshop/`, `rooms/`,
  `city/`, `destruction/`, `terrain/`, `water/`, `render/` (materials, light,
  impostors, debug views), `core/` (clocks, paths, layers, cameras), and the
  feature folders (`ai/`, `guns/`, `planet/`, `space/` ...).
- `tools/`: `probes/` (every `*_probe.gd`, and `ai_arena.gd` they share),
  `passes/` (`city_passes.gd`, the planet passes and gates), `shots/`
  (pictures and tables), `make/` (generators that write shipped content),
  `tests/` (the weapons test scenes).
- Autoloads are in `scripts/autoload/`; shaders in `shaders/`.
- Scripts find each other by `class_name`, so a move breaks no code; a path
  in a `.tscn`, `project.godot`, `load()` or a doc must be changed with it.

## Where content goes

Docs/Content.md. The game's own content is the pack `content/base/` (builds,
rooms, items, guns, mechs, figures, parts, bricks, worlds, data); a DLC is
`content/<id>/`, a mod `user://mods/<id>/`, all the same shape.

- New shipped content goes in `content/base/<kind>/`, never a new top-level
  folder.
- Code that lists or loads content asks `ContentPacks` (`dirs`, `files`,
  `resolve`, `every`) or a library built on it (`BuildRecipe.library`,
  `PartCatalog.load_all`), never one hard-coded `res://` folder: a hard-coded
  folder is content a mod cannot add to.
- What the game writes for a player goes under a folder `UserPaths` names
  (`library/`, `profile/`, `workshop/`, `exports/`, `dev/`), never the top of
  `user://`. Probe and shot files: `user://dev/` (Docs/Content.md section 10).
- Probes: `content_packs_probe`, `user_paths_probe`.

## Where new code runs

Docs/WhereWorkRuns.md says where each kind of work belongs. Two rules there
matter for every change, because one day the renderer moves off the main
thread (its section 3.1) and each break of them is one more place to rework:

- **No renderer read-backs during play.** No `get_image()`,
  `surface_get_arrays()`, `get_instance_shader_parameter()`, or other
  `RenderingServer` getters in a tick, a frame, or anything a hit or a spawn
  runs. Keep what you need on the CPU side (the arrays you built, the values
  you set). Probes, screenshots and load-time are fine.
- **No waiting on a worker during play.** Do not call
  `WorkerThreadPool.wait_for_task_completion` on a job that may not be done:
  check `is_task_completed` and come back next tick. Textures are updated
  from the main thread, never from a worker.

## Building

The engine library is **not committed**; each worktree builds its own.

- A new worktree has an empty `gdextension/brick/godot-cpp` (a submodule).
  Link the main folder's already-built copy instead of cloning and building it:
  `cmd /c mklink /J gdextension\brick\godot-cpp C:\Users\lbaun\Documents\brickcity\gdextension\brick\godot-cpp`
  (remove the empty directory first).
- Build: `python -m SCons` from `gdextension/brick` (`scons` is not on PATH).
  The Godot editor locks the DLL of the folder it has open — that is only ever
  the main folder, so worktree builds are never blocked.
- Before running scripts, refresh Godot's caches once:
  `Godot_v4.6.2-stable_win64_console.exe --headless --path . --import`.

## Testing

- Console Godot: `C:\Users\lbaun\Downloads\godot_bin_tmp\Godot_v4.6.2-stable_win64_console.exe`.
- Probes: `--headless --path . --script res://tools/probes/<name>_probe.gd` (build mode:
  `place_probe`, `city_place_probe`, `palette_probe`, `shaped_probe`, `scale_probe`,
  `wood_probe` (materials; Docs/PbrWood.md);
  the workshop gate: `--path . res://scenes/workshop.tscn -- --gate`).
- The brick mesher or its near tier (`bake_faces_into`, `chamfer_faces_into`,
  `brick_near.gd`, `brick.gdshader`): `brick_bevel_probe`, `brick_bevel_gap_probe`
  (not headless) and `--path . res://scenes/city.tscn -- --chamfer`
  (Docs/BrickBevel.md).
- City scene passes (`res://scenes/city.tscn -- --<pass>`) live in
  `tools/passes/city_passes.gd`, not in `city_scene.gd`: the city reads the flag and
  calls `_pass_runner()._run_<x>_pass()`. A pass reaches the city through
  `city.` (typed, so a missing name is a parse error). New passes and their
  helpers go there too. They need a window: headless they hang after setup.
- Run the probes your change could affect before merging.

### Open issue: the PC crashes and shuts itself off

We are tracking whole-PC crashes: the screen freezes, goes black, and the
machine is off (Kernel-Power 41, bugcheck 0, no blue screen, no dump). Most
have come during test runs, especially windowed `combat_arena` passes
(2026-10-06, 10-07, twice on 10-09). Suspects: heat, or the AMD graphics
driver (Legion Go, Ryzen Z1 Extreme; driver 32.0.23044.19 of 2026-06-28 --
the newest there is: AMD and Lenovo appear to have stopped Z1 Extreme driver
updates in 2026, so updating is not an option).

- `tools/heat_log.ps1` runs at login (user's Startup folder) and writes
  temperature, throttling, CPU/GPU load, free RAM and every running Godot
  process (what it runs, its RAM) about every 7 s to
  `%LOCALAPPDATA%\brickcity-heat\heat_<date>.csv`.
- **After every windowed or long test run**, say in chat the peak temperature
  and whether the chip was held back: `python tools/heat_sum.py <start> [<end>]`
  (or `--last <minutes>`). Held back is a sample at 99 C or more (the chip
  throttles itself there; `passive_pct` does not show it), `passive_pct` under
  100, or a throttle reason -- the log's `limit` column. If a run was held
  back, do not start the next windowed run until it has cooled under 80 C.
- **When the user says the PC crashed or was found off**, read the heat log
  first: the last lines before the gap show the temperature, load and which
  Godot runs were going. Match the gap with the System event log
  (Kernel-Power 41 / EventLog 6008) and the chats' last tool calls, and report
  what was running and whether it looks like heat (90 °C or more, throttling)
  or the driver (normal readings up to the end).
- If the heat log has no lines for today, the logger is not running: tell the
  user (it is started by `brickcity heat log` in their Startup folder).
- Until the cause is known, do not run several windowed passes back to back
  or at the same time as another chat's; run one, then check the heat log.

### Test windows stay out of the user's way

The user works on this machine while tests run. A run that opens a window --
any scene pass (`-- --something`), any probe marked `## Not headless` -- must
not take their keyboard, their mouse, or the middle of their screen. It used
to do all three, and Escape (their way out) paused the pass.

- **Once per worktree:** `cp tools/test_window.cfg override.cfg` (beside
  `project.godot`; untracked and gitignored). **Never in the main folder** --
  the game window there could not be clicked into.
- With it, every window that worktree opens: never takes the keyboard, never
  captures the mouse, opens as a title bar in the bottom right corner and is
  off the screen about three seconds later (`scripts/core/test_window.gd`), and
  draws at 1280x720. It is still drawn there; screenshots are as before.
- **Do not pass `--resolution`.** It makes the window full size while the
  engine starts, in the corner but large. The test window sizes itself.
- **Launch from Bash**, as the passes always have been. PowerShell's
  `Start-Process` gives the new window the keyboard whatever the setting says.
- Do not add `borderless` or a minimised start to `override.cfg`: either one
  takes the keyboard (measured 2026-10-06).
- Without the file a scripted pass still never captures the mouse and cannot
  be paused (`CityScene._scripted`), but its window opens mid-screen with the
  keyboard. Copy the file.
- New code that captures the mouse must not do it when `PlayerCamera.hands_off`
  is set (today `PlayerCamera._set_captured` is the only place that captures;
  DebugCamera, the free camera, extends PlayerCamera).
- A test window, and any scripted city pass, runs on the settings menu's
  **defaults**, in memory (`TestWindow.use_default_settings`): what the user
  has saved in Options no longer changes a gate's pictures or numbers. So a
  pass must **never save settings** -- `MenuSettings.set_value(id, v, false)`,
  never the saving form, never `reset_tab`/`reset_all`/`rebind`: it would write
  the defaults over the user's own `settings.cfg`.

### Low memory that is not the game: the graphics driver

The AMD driver keeps memory it never gives back. After 19 days up
(2026-11-29) 32.7 of 40.7 GB was committed while every process together held
11.2 GB: kernel pools 6 GB, the desktop compositor (dwm) 2.6 GB of GPU memory,
~13 GB held by drivers. Runs then hit LOW RAM or were stopped for low memory.

- **When runs keep hitting low memory**, check before blaming the game:
  free RAM and commit (`Get-CimInstance Win32_OperatingSystem`: FreePhysicalMemory,
  TotalVirtualMemorySize - FreeVirtualMemory) against all processes' private
  bytes summed. A gap of several GB is the driver, not a leak in a run.
  The heat log records it every few seconds (`driver_mb`, with the kernel
  pools), and `heat_sum.py` prints it over a run's span and says DRIVER
  MEMORY HIGH past 6 GB: a run whose span shows it climbing is one that
  feeds the driver.
- Then suggest to the user, in this order:
  1. **Win + Ctrl + Shift + B** -- resets the graphics driver (the screen blinks
     black for a second; programs and chats keep running). Frees the
     compositor's GPU memory and the driver's desktop state.
  2. **A full Restart** (Start -> Restart, not Shut down: with Fast Startup on, a
     shut down keeps the kernel and its leaks). The chats come back with
     `claude --resume <session id>`.
- Never start a windowed run while free RAM is under ~1.5 GB: the game needs
  ~3 GB and the run pages or is stopped.
- No newer driver exists (see the crash section), so the answer is the reset
  and periodic restarts. The user does restarts; Fast Startup off makes a
  Shut down clear it too.

### Know what a test measures, and prune what no longer matters

- Before running a probe or pass (or trusting its result), read what each
  check is FOR -- its comment and the doc section it cites -- not just its name.
- If a check measures something the game no longer has or needs (a removed
  feature, a replaced approach, a number nobody uses), remove that check (or
  that part of the pass) in the same change that made it obsolete, and say in
  the commit message why it went.
- Pruning is not a way to make a failing test pass: a check that fails on
  something still wanted is a bug to fix, not a check to delete.
- Stay in your area: prune checks in the files your area owns (Areas table);
  for another area's tests, tell the user which check looks obsolete and why.

### Performance measurements need the editor closed

Frame times, `--bench`, `--stress`, `--lod` and any other timing pass are only
trustworthy with the user's Godot EDITOR closed (an open editor inflates frame
times several-fold). Correctness probes and gates are fine with it open.

- Before a timing run, check for the editor: a Godot process whose command
  line has `--editor` (PowerShell:
  `Get-CimInstance Win32_Process -Filter "name like 'Godot%'" | Select CommandLine`).
- If it is open and there is other work left, **skip the timing run and carry
  on** with the next task; come back to it later.
- If the timing run is the LAST thing left, wait **30 minutes** (a background
  wait, not a sleep loop) and check once more. Still open: stop, do not keep
  retrying, and say in chat that the measurement was not taken because the
  editor was open.
- Never close the user's editor yourself.
- Report numbers taken with other test runs going (other chats' Godot
  processes) as unreliable, and say so.
- Same for a run short of RAM: `heat_sum.py` prints `LOW RAM` when free memory
  fell under 200 MB. Paging then stalls a frame 350-520 ms wherever it is
  (Docs/BrickBevel.md 6): the worst frame is not the game's, the mean still is.
