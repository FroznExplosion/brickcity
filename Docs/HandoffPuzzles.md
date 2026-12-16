# Handoff: mine-world puzzles (2026-12-16)

The plan and everything built is in `Docs/MinePuzzles.md`; this page is where
it stands, what is next, and how to test. Code: `scripts/puzzles/`.

## Where it stands

- Steps 1-8 and circuits: built and merged (MinePuzzles.md 9-20).
- **Sokoban: built** (MinePuzzles.md 21.3). Kind `sokoban`, part
  `sokoban_crate`, levels from `content/base/puzzles/sokoban_levels.json`
  (written by `tools/make/make_sokoban.gd`, about 5 s).
- **Room sites and be the knight: built** (MinePuzzles.md 21.4). Site size
  by kind (`size_of`, `clear_of`, `ROOM_KINDS`, 36 studs);
  `PuzzleSites.room_shell` (walls, entrance, a step outside); kind
  `knight_room`, part `knight_tile` (`scripts/puzzles/puzzle_knight_room.gd`).
- **Crate jam: built** (MinePuzzles.md 21.5). Kind `crate_jam` (a room),
  parts `jam_crate` and `jam_crate_long`
  (`scripts/puzzles/puzzle_crate_jam.gd`), boards from
  `content/base/puzzles/crate_jam_boards.json` (written by
  `tools/make/make_crate_jam.gd`, about 2.5 minutes). A push moves a crate one
  square, not as far as it goes: the boards were at most 6 pushes deep
  otherwise (21.5).
- **Water levels: built** (MinePuzzles.md 21.6). Kind `water_levels` (a
  room), parts `sluice_wheel` and `water_gauge`
  (`scripts/puzzles/puzzle_water_levels.gd`). Three glass tanks and a
  cistern of real still water; each wheel runs a sluice (or the pump) as one
  whole move; the model (whole courses) is the truth, and play never reads
  the water back. Generated when laid; no table.
- **The room puzzles of 21.2 are all built.**
- The user's decisions for what follows are in MinePuzzles.md 21.1, and the
  step list is in 21.2.

## What is next (21.2), each its own merge

1. Still only ideas, for the user to order: timing lock and weigh-and-compare
   (circuits, 19-20); the temples (step 10).

## How to test

- Probe: `--headless --path . --script res://tools/probes/puzzle_probe.gd`.
  415 ok at the water levels merge.
- Gate: `--path . res://scenes/terrain_test.tscn -- --gate=puzzles`.
  - It needs a window. Launch it from Git Bash in a worktree with
    `override.cfg` (CLAUDE.md).
  - Pictures go to `%APPDATA%\Godot\app_userdata\Brickcity\dev\puzzles_*.png`.
  - The gate dies silently on a script error: the window stays open and
    never quits. Watch its log for `SCRIPT ERROR` and stop the process
    yourself.
- Other probes a change here touches: `wiring_probe`, `wiring_traps_probe`,
  `wiring_medium_probe`, `inventory_probe`, `content_packs_probe`.
- `inventory_layout_probe` fails one check, "(640, 400): the editor tab keeps
  the size". It fails on main as well; it is not from the puzzles.

## This PC (the desktop, since 2026-12-14)

- Tools:
  - git: `C:\Program Files\Git\cmd\git.exe`
  - Python: `%LOCALAPPDATA%\Programs\Python\Python313\python.exe`
    (`python -m SCons`)
  - Godot console: `C:\Tools\Godot\Godot_v4.8-stable_win64_console.exe`
- **godot-cpp: do not junction it to the main folder here.** The main
  folder's copy has its libraries but no object files, so a worktree build
  through the junction regenerates and rebuilds godot-cpp IN THE MAIN FOLDER.
  Two chats doing that at once raced over the same files.
  - Clone it standalone into the worktree at the submodule's commit instead
    (`git ls-tree HEAD gdextension/brick/godot-cpp`).
  - The first build there takes about 3 minutes.
- A new `class_name` needs `--headless --import` before a `--script` run can
  find it.
- The gate drives the pawn on foot in the knight room stop: how is in
  MinePuzzles.md 21.4, last paragraph; the crate jam stop walks a route of
  squares with `_cj_walk` (turn to the point each frame, forward held).
  The water levels stop reads the real water back with `BrickFluid.cell_info`
  (a gate may; play must not: it waits on the fluid's worker).
- The puzzles gate counts frames, not seconds, so steps that wait on time can
  behave differently on a faster PC.
