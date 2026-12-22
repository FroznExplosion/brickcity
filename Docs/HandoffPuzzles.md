# Handoff: mine-world puzzles (2026-12-18, timing locks, weigh and compare, temples)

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
| The box drain (`BrickFluid.drain_box`) | 21.8 | 8c13dc3d |
| Timing locks (`timing_run` room, `timing_pulse`) | 21.9 | this merge |
| Weigh and compare (`weigh_compare`, chain / balance) | 21.10 | this merge |
| Temples (`PuzzleTemple`), wrong moves (`PuzzleSites.wrong`) | 21.11 | this merge |
| Hints (`PuzzleHints`, the hint stone) | 21.18 | 2026-12-22 |
| Stacking stones (`stones`), roll the ball (`rolling_ball`) | 21.19 | 2026-12-22 |
| Temple loot table, hints' price, waypoint progress | 21.20 | 2026-12-22 |

- **The room kinds** (`PuzzleSites.ROOM_KINDS`) share one size: 36 studs, 30
  plates of air.
  - Only the wrench lays a room; a solve brick placed by a player never does.
  - `PuzzleSites.room_shell` lays the walls, the entrance and a step outside
    it.
  - The wrench's RMB steps the kinds in this order: ..., circuit_fix,
    timing_pulse, weigh_compare, gear_lock, wheel_aqueduct, stones,
    rolling_ball, sokoban, knight_room, crate_jam,
    water_levels, timing_run, then back to combination.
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

- **Timing locks** (`puzzle_timing.gd`): beat the timer is a ROOM (RMB
  reaches 6 m); meet the pulse a 20-stud site. A puzzle's timer, delays,
  pulse gates and comparators are `held`: RMB refused while sealed.
- **Weigh and compare** (`puzzle_compare.gd`): one kind, layout by the
  seed's parity (even chain, odd balance). A sealed jug has `w`.
- **Temples** (`puzzle_temple.gd`): shrine, a stair cut from one stone
  block, 2-4 halls, the chamber's locked chest; each site guards what lies
  past it; laid a piece a call from a saved queue; placed by the world as
  towns are, when the world setting "Temples" is on: ON in every shipped
  preset since 2026-12-21 (MinePuzzles.md 21.12), never over placed bricks
  (`built_on`); one every ~380 m, laid from 112 m, the nearest named in the
  F3 readout (21.14; `temple_sites_probe` maps them). Lit by lamps in the walls; traps on each hall's trap
  channel by depth (smoke, arrows, arrows + alarm).
- **Hints** (`puzzle_hints.gd`, 21.18): a hint stone beside every solve
  brick. A NEW KIND needs its lines in `PuzzleHints.rule`, `tip` and
  `step` (the probe's "hints" section fails a kind without them).
- **Wrong moves** (`PuzzleSites.wrong`): a site's `trap` channel on for a
  second. Only temple halls have one, a receiver and lamp in the far left
  corner, and the hall's traps (21.12).

## What is next

Nothing ordered. Worth asking the user about:
- Decided 2026-12-21 (the user: "decide on your own", temples on by
  default): traps, light and the default, MinePuzzles.md 21.12.
- The temple laying cost: 45 ms at worst now (21.13: shells a slab a call,
  device lighting spread over frames).
- The wiring area's dungeon world placement (MineWiring 46, D8) waited on
  the user's "where"; temples now have an answer (both). Their chat may
  want to know.
- Gears and axles (Create-style kinetics): Docs/MineKinetics.md. K1
  (shafts, cogs, motor, carry; 2026-12-19) and K2 (stress, water wheel,
  fan, millstone, press, drill, saw, stress gauge; 2026-12-20) and K3
  (belt, windmill, mechanical bearing, rope pulley, mechanical pump; parts
  now held on parts; 2026-12-20) built: `--gate=kinetic` PASS. K4 (2026-12-20, MineKinetics.md 10): the gear
  lock (`gear_lock`, `puzzle_gears.gd`; temple halls may hold one) and the
  wheel aqueduct (`wheel_aqueduct`: a water wheel in a basin, turning once
  solved). K5 (2026-12-21, section 11): belts feed chests,
  windmills faster higher up, clean gate pictures. K6 (2026-12-21,
  section 12): sloped belts (`belt_slope`), the hinge bearing (a
  drawbridge) and windmill sails of placed bricks (both `kinetic_swing.gd`:
  bricks lifted off the grid while turned), the gear lock's way round (the
  tablet names it; shift + RMB turns its motor). Section 13 (2026-12-21):
  a player rides a turning deck, large cogs side by side drawn apart, bricks
  with no room drop. `kinetic_probe` 104 ok.

The open points the room puzzles left (MinePuzzles.md 21.7, 2026-12-16):
- Fixed: the Sokoban crate's text no longer says it is too tall to climb.
- Decided and fixed: the knight room's wall-run is a challenge (the user);
  its tip says so.
- Fixed: `inventory_layout_probe` passes again (the recipe editor's lists
  clip their text).
- Fixed (21.8, 2026-12-18, the user's go-ahead): water left in a site's
  box. `_level` queues one `BrickFluid.drain_box` over the cleared box (new
  C++ in `brick_fluid.cpp`): the fluid's worker empties only the wet cells
  and wakes only the wet cells round the box. Every folder's library must
  be rebuilt to have `drain_box`, the main folder's too.

## How to test

- Probe: `--headless --path . --script res://tools/probes/puzzle_probe.gd`.
  466 ok (MinePuzzles.md 21.16). Every group's purpose is in its header.
- Gate: `--path . res://scenes/terrain_test.tscn -- --gate=puzzles`.
  - It needs a window. Launch it from Git Bash in a worktree with
    `override.cfg` (CLAUDE.md), and **only when no other chat has a windowed
    Godot running** (check the processes; wait if one does).
  - It runs about 3.5 minutes on this desktop (187 checks, 2026-12-18).
  - The crate jam's walk on foot out of its exit failed in 2 of 14 runs:
    a flaky walk, not a puzzle bug. Run again before chasing it. Pictures go to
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
  with main after this merge.
  - It has `override.cfg`, a built library and its own godot-cpp clone, so
    it can be reused.
  - Before new work: `git merge main`, then rebuild (`python -m SCons` in
    `gdextension/brick`) if C++ came in.
  - Merge into main from the main folder
    (`C:\dev\brickcity`; it was in OneDrive until 2026-12-16) with
    `git merge --no-ff puzzles-room`, then `git push origin main`.
  - Other chats may have uncommitted work in the main folder: leave it,
    never stage it.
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
- No heat rule on this PC (CLAUDE.md "The machine"): check free RAM before
  a windowed run, run them one at a time, and never alongside another
  chat's (other chats ask by message for a quiet window: answer them).
- **Water levels is the canary for a busy fluid**: if its tanks read empty
  30 frames after laying, something queued too many fluid commands before
  it (21.7, 21.11). Use `BrickFluid.drain_box`, never a remove per cell.
- The puzzles gate counts frames, not seconds, so steps that wait on time can
  behave differently on a faster PC.
