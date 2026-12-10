# Handoff: mine-world wiring (2026-12-08)

The design and history are in `Docs/MineWiring.md`; this note says where it
stands, what is left and what to build next. In game it is called **wire /
wiring** (the item "Wire" keeps the id `cable`; redstone ore shows as "Wire ore").

## 1. State: everything in the build order up to stage 7 is merged

| Stage | What | Doc |
|---|---|---|
| 1 | wire tiles (sparse layer, nets, 10 Hz tick), lever, lamp | 13 |
| 2 | button, pressure tile, trip string; gates, delay, pulse; the wrench (x-ray view, readout, turn, take) | 14 |
| 3a | door, trapdoor, observer | 15 |
| 3b | gate tile, sequencer, number display | 16 |
| 4 | pistons (placed bricks, hop over studs, 12-brick push, riders, `BrickTerrain.placed_rect`) | 17, 18 |
| 5-6 | Shooter (id `dispenser`: arrows, gun rounds, grenades), dropper (pickups only), release brick, alarm | 19 |
| 7 | transmitter / receiver (two antenna colours = 64 channels), wire brick (terrain MAT 42) | 20 |
| gaps | creatures press tiles, sky light in caves, lamp light pool, gate tiles fall, sequencer editor, trapdoor drop, piston stand-in as bricks + shoves pieces | 21-27 |
| extra | motion / light / fluid sensors, counter | 28 |
| extra | in-game Wiring guide tab (`WiringGuide`) | 29 |
| extra | recipes (wire ore smelts to wire) | 30 |
| extra | comparator | 31 |

Code: `scripts/wiring/` -- `mine_wiring.gd` (`MineWiring`, the layer, nets,
tick, devices), `wiring_traps.gd` (kit, sensors, counter, comparator; static,
never names MineWiring), `wiring_links.gd` (wireless, wire brick),
`wiring_arrow.gd`, `wiring_guide.gd`, the gates `wiring_gate.gd` and
`wiring_gaps_gate.gd`. Hooks in `scripts/terrain/mine_builder.gd` (aim, RMB,
LMB, facing, wrench) and `mine_world.gd` (setup, check, shot, blast, save,
`--gate=wiring`). Items `content/base/data/items/wiring.json`; recipes
`content/base/data/recipes/wiring.json` + `smelting/wiring.json`.

## 2. The user's decisions that still hold

- The mix: visible wire tiles, conductive (wire) bricks, the wrench as the
  view tool, wireless by antenna colour. Levels 0-15, no decay.
- **Hydraulics are part of the wiring, finite water only**: only STILL water
  gives pressure; the sea, lakes, rivers, springs and source buckets give 0.
- Technic-style rotation and other NEW systems are **parked**: finish the
  build order (MineWiring.md 10) first, then plan again whether they are wanted.
- On 2026-11-27 the user said "do not build yet" for new wiring features; the
  comparator and recipes came after that at their pick. **Ask before starting
  the next stage**, offering the list in section 3.

## 3. Next to build (the rest of MineWiring.md 10, in order)

1. **6b Hydraulics** (MineWiring.md 11 has the whole design; 12 adds the
   budget). **Parts (a), (b) and (c) are built** (MineWiring.md 32-34,
   2026-12-08). Left of 6b: the hydraulic budget (pumps and rams drawing on
   a finite volume, section 12) and the hose reel. The pipe brick (pressure
   through walls) is built: MineWiring.md 35, 2026-12-09. Pipes are a second medium of the same
   nets (a pipe never joins a wire); a pipe net's level is pressure 0-15.
   - Intake: pressure = depth of STILL water over it in bricks, cap 15;
     sources give 0. Several intakes: the highest.
   - Pump (wire-powered: full pressure from any touching still water), valve
     (gate on a pipe), pressure sensor (pipe level -> wire level).
   - Hydraulic piston / ram: closed, uses no water, pushes 1 brick per level
     (reuse the stage-4 piston group code).
   - Outlet and jet: open, `place`s water and `remove`s the same from an
     intake's cell (still water conserved, a few units a tick); a broken
     pipe on a pressured net becomes an outlet (leak).
   - Lava pipes on lava's 2 Hz tick; wooden pipes burn.
   - Hose reel and the budget (12) can be a second step.
   - Water API to use: `BrickFluid.cell_info`, `surface_at`, `place`,
     `remove`, `terrain_changed` (commands land next water tick).
   Suggested split: (a) pipe layer + intake + pressure sensor + valve;
   (b) pump + hydraulic piston; (c) outlet, jet, leaks, lava pipes. Each
   with probe checks and a `--gate=wiring` section, and each merged.
2. **4b Turntable brick and winch**, built on the piston's group mover.
3. **5b Placer and breaker bricks.**
4. **8 Generated traps**: the world stamps trap rooms (dungeons, towers)
   into the field.
5. **2b Ponder-style dioramas**: a small animated scene per part, played
   from the guide.

Every new device must go in `WiringGuide.GROUPS` with a recipe
(`wiring_traps_probe` fails otherwise).

## 4. Small open items in what is built

From the "not yet" lines of MineWiring.md 18, 19, 27 and 28. None is
blocking:

- A device riding a piston group moves even if only one of its studs stood
  on the group (`check` then breaks it if unheld). The piston head's own
  collider does not push the player.
- The Shooter does not aim. Arrows have no recipe (creative catalog only).
  There is no bow and there are no primed grenades. Arrow damage is a
  placeholder and is not in the Armory Ledger.
- The alarm calls zombies only (wolves and boars are not called).
- No sensor tells the player from a creature. The counter has no level
  output (its count as a level).
- Recipe numbers are a first pass, not balanced.
- Wiring items are NOT in the starting kit (`--gate=inventory` needs the
  kit's storage empty); in creative, take them from the catalog (E, Storage).
- Unverified: once, a zombie got stuck at the trench edge of the fallen-bridge
  trap in the gate (nav staleness?).
- Not ours: `--gate=inventory` failed 11 checks on main from "storage starts
  empty" on, with and without wiring (likely farming items in the kit).
  Re-check it before blaming a wiring change.

## 5. How to work on it

- Worktree `C:\Users\lbaun\bc-wiring` (branch `mine-wiring`) is up to date
  with main as of this note; it has `override.cfg` and NO godot-cpp junction.
  Script-only work: copy main's DLL in. C++ work (BrickTerrain): link the
  junction (CLAUDE.md, Building), and remove it again before any
  `git worktree remove`.
- After merging main: run `--import`. A parse error in the class cache means
  the cache or the DLL is stale. `--import` does NOT show a gate script's
  parse errors, and the scene then hangs. Load the script from a SceneTree
  script and grep for `SCRIPT ERROR`.
- Tests:
  - `tools/probes/wiring_probe.gd` (201 ok)
  - `tools/probes/wiring_traps_probe.gd` (113 ok)
  - `res://scenes/terrain_test.tscn -- --gate=wiring` (148 ok, windowed).
    `--traps` and `--gaps` run one part alone.
  - Never run `terrain_test.tscn` without a `--gate` flag: it re-saves the
    player's world.
- Gate lessons:
  - Waits after a wiring change must be longer than 2 ticks (14 frames).
  - A dark room is walls plus ONE placed brick as the roof (loose roofs fall).
  - One course of bricks is not joined sideways: a test bridge needs two
    lapped courses.
  - Check every `place_device` result. A wire brick is laid as a 2x2, so a
    device placed on that stud fails silently.
  - A script error inside a section can still end in PASS: grep the log.
- Windowed runs: under 80 C and no other Godot test running, launched from
  Bash under `timeout`. Report the peak with `tools/heat_sum.py`.
