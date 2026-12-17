# Handoff: mine-world puzzles (2026-12-16, end of the room puzzles)

The plan and everything built is in `Docs/MinePuzzles.md`; this page says
where it stands, what is next, how to test, and what the last chat learnt.
Code: `scripts/puzzles/`. The user's decisions are in MinePuzzles.md 21.1,
the step list in 21.2.

## Where it stands

Everything below is merged into `main` and pushed. Nothing is half done.

| Step | Section | Merge on main |
|---|---|---|
| Steps 1-8 and the circuits | MinePuzzles.md 9-20 | earlier |
| Sokoban (kind `sokoban`) | 21.3 | 98e4746a, 23058aea |
| Room sites and be the knight (`knight_room`) | 21.4 | 195be58d |
| Crate jam (`crate_jam`) | 21.5 | a2fda124 |
| Water levels (`water_levels`) | 21.6 | b92bd5d2 |

- **The room kinds** (`PuzzleSites.ROOM_KINDS`) share one size: 36 studs, 30
  plates of air.
  - Only the wrench lays a room; a solve brick placed by a player never does.
  - `PuzzleSites.room_shell` lays the walls, the entrance and a step outside
    it.
  - The wrench's RMB steps the kinds in this order: ..., sokoban,
    knight_room, crate_jam, water_levels, then back to combination.
- **Sokoban:** levels from `content/base/puzzles/sokoban_levels.json`,
  written by `tools/make/make_sokoban.gd` (about 5 s).
- **Crate jam:** parts `jam_crate` and `jam_crate_long`.
  - Boards from `content/base/puzzles/crate_jam_boards.json`, written by
    `tools/make/make_crate_jam.gd` (about 2.5 minutes).
  - A push moves a crate one square. The plan said "as far as it goes", but
    that gave boards of at most 6 pushes.
- **Water levels:** parts `sluice_wheel` and `water_gauge`.
  - Three glass tanks and a cistern of real still water.
  - Each wheel runs a sluice (or the pump) as one whole move.
  - The model, in whole courses, is the truth; play never reads the water
    back.
  - Generated when laid, so there is no table.
  - The user approved the design first (21.6 lists what changed from it:
    no float brick, no real hole in the walls, whole courses).

## What is next

The user has not ordered these yet; ask before starting any:
- the **timing lock** and **weigh-and-compare** circuit ideas (19-20);
- the **temples** (step 10). A temple is the other way, besides the wrench,
  that rooms are meant to appear.

Open points noticed, not acted on:
- **The Sokoban crate's description is stale.** It says the crate is "too
  tall to climb", but at 1.26 m it is within the pawn's mantle (1.68 m). The
  puzzle is not broken: pushes are judged on the model, and a square stood
  on from a crate's top is never "behind" one. Only the text in
  `content/base/data/items/wiring.json` and 4.9's note are out of date.
- **The pawn's wall-run in the knight room** (21.4): a jump along a side
  wall can carry 4.08 m and overshoot the tile. The user has not said
  whether that is a challenge or a trick. The gate avoids those jumps.
- **Water left under a site.** A site's `_level` clears the ground but not
  standing water. The gate's own lake water shows on the water-levels
  room's walkway in its pictures. This is true of every kind.
- `inventory_layout_probe` fails one check on main ("(640, 400): the editor
  tab keeps the size"). It is not from the puzzles.

## How to test

- Probe: `--headless --path . --script res://tools/probes/puzzle_probe.gd`.
  415 ok at the water levels merge. Every group's purpose is in its header.
- Gate: `--path . res://scenes/terrain_test.tscn -- --gate=puzzles`.
  - It needs a window. Launch it from Git Bash in a worktree with
    `override.cfg` (CLAUDE.md), and **only when no other chat has a windowed
    Godot running** (check the processes; wait if one does).
  - It runs about 5 minutes. Pictures go to
    `%APPDATA%\Godot\app_userdata\Brickcity\dev\puzzles_*.png`; look at the
    room ones before calling a look done.
  - It dies silently on a script error: the window stays open and never
    quits. Watch its log for `SCRIPT ERROR` and stop only your own process.
  - It logs every kind's laying cost ("laid X: ms in the RMB, the worst
    frame after"). Read it as a timing only with the editor closed.
- Other probes a change here touches: `wiring_probe`, `wiring_traps_probe`,
  `wiring_medium_probe`, `wiring_dungeon_probe`, `inventory_probe`,
  `content_packs_probe`, and `place_probe` (the builder refuses blocks and
  buckets in a water room's tanks, in `mine_builder.gd`). Some print
  "N ok, 0 failed" or "N passed", not PASS.

## Things the last chat learnt (read before designing a new puzzle)

- **Height keeps no one out.**
  - The pawn's grapple reaches 32 m.
  - A tap of jump clears 4 bricks (1.68 m), and the ledge grab then hangs
    2.43 m over the feet (about 4.1 m in all).
  - A room has 4.2 m of air.
  So judge a puzzle on its MODEL (landings against the last tile, the
  entrance's region, the water's depths), never on where the player got
  to. The knight room, the crate jam and water levels all do.
- **`BrickFluid.cell_info` (and so `WiringFloat`) locks against the fluid's
  worker**: a gate may read with it, play must not.
  - `BrickFluid.place` and `remove` are queued commands and never wait.
  - Still water one TILE deep dries (MineWater.md 4.2.3), so keep water in
    whole courses.
- **Generators:**
  - Searching forward from random boards gave shallow puzzles.
  - Working backward (pulls) from a solved or open state, then solving the
    farthest boards forward for their true fewest moves, worked.
  - Hill-climbing (add, drop or move a piece, keep the change if it is no
    easier) added a little more depth (crate jam: 9 to 10 pushes).
  - Prototype the rules in Python first to see what depths they can give
    (water levels did).
- **The gate solves a room, then sets it back unsolved** (`s.solved = false`
  and `reseal`), because the wrench refuses a solved site and the
  combination stop after it uses the same solve brick.
- **Driving the pawn in the gate:**
  - `w.set_on_foot(true, feet)` and `w.player.drive_uncaptured = true`.
  - `Input.action_press` for moving; `FpsRig.face` to turn.
  - A jump starts only with `w.pawn.intents.jump = true`.
  - Swimming shows in `w.pawn.moves.swimming`.
  - A picture taken on foot is the pawn's eyes, so fly
    (`set_on_foot(false)`) for overviews.
- **Line endings:** some files in the worktree are CRLF. An edit script that
  matches multi-line text must handle both; git normalises to LF on commit.

## The worktree and this PC (the desktop, since 2026-12-14)

- Worktree `C:\Users\lbaun\bc-puzzles-room`, branch `puzzles-room`, level
  with main after b92bd5d2.
  - It has `override.cfg`, a built library and its own godot-cpp clone, so
    it can be reused.
  - Before new work: `git merge main`, then rebuild (`python -m SCons` in
    `gdextension/brick`) if C++ came in.
  - Merge into main from the main folder
    (`C:\dev\brickcity`; it was in OneDrive until 2026-12-16) with
    `git merge --no-ff puzzles-room`, then `git push origin main`.
  - The main folder has the user's own uncommitted edit to CLAUDE.md: leave
    it.
- Tools:
  - git: `C:\Program Files\Git\cmd\git.exe`
  - Python: `%LOCALAPPDATA%\Programs\Python\Python313\python.exe`
    (`python -m SCons`); not on Git Bash's PATH.
  - Godot console: `C:\Tools\Godot\Godot_v4.8-stable_win64_console.exe`
- **godot-cpp: do not junction it to the main folder here.** The main
  folder's copy has its libraries but no object files, so a worktree build
  through the junction rebuilds godot-cpp IN THE MAIN FOLDER, and two chats
  doing that at once raced over the same files.
  - Clone it standalone into a new worktree at the submodule's commit
    (`git ls-tree HEAD gdextension/brick/godot-cpp`). The first build takes
    about 3 minutes.
- A new `class_name` needs `--headless --import` before a `--script` run can
  find it.
- CLAUDE.md's heat log cannot read this PC's CPU (it reads a fixed 16.9 C):
  say so after a windowed run, and run them one at a time.
- The puzzles gate counts frames, not seconds, so steps that wait on time can
  behave differently on a faster PC.
