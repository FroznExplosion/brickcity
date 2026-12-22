# Handoff: mine-world wiring (2026-12-11, updated 2026-12-15)

The design and history are in `Docs/MineWiring.md`; this note says where it
stands, what is left and what to build next. In game it is called **wire /
wiring** (the item "Wire" keeps the id `cable`; redstone ore shows as "Wire ore").

## 1. State: stages 1-7, 6b (hydraulics), 4b (turntable, winch) and 5b (placer, breaker) are merged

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
| 6b | hydraulics: pipes, intake, valve, pressure sensor; pump, hydraulic piston; outlets, jets, leaks, lava; pipe brick (MAT 43); budget, hose reel | 32-36 |
| 4b | turntable (the mover turns as well as steps), winch | 37, 38 |
| 5b | placer (lays a brick from its slots), breaker (breaks the brick in front; reach 1 or 2) | 39 |
| 5d | the medium parts: crusher (moves hurt), blade; sensor who, weight plate, sound sensor; turret; laser, mirror, receiver; float brick; smoke vent; boulder; glue and ice tiles; pipe pieces; bow, primed grenade | 40, 42 |
| 5c | the cheap parts: toggle, dice, timer, counter level; keys, keyhole, item detector; spike strip, crumble tile, spring tile; charge brick; false wall, hidden button; the alarm calls wolves and boars | 40, 41 |

Also merged since: 5c, 5d, teleporters (T1-T5) and minecarts (M1-M4); the
last wiring merge into main was 2026-12-13 (minecarts, the 273-ok gate).
Branch `mine-wiring` has nothing unmerged.

Code: `scripts/wiring/` -- 5c's `wiring_logic.gd`, `wiring_keys.gd`,
`wiring_floor.gd`, `wiring_charge.gd`, `wiring_secret.gd`; 5d's
`wiring_blade.gd`, `wiring_sense.gd`, `wiring_turret.gd`, `wiring_laser.gd`,
`wiring_float.gd`, `wiring_smoke.gd`, `wiring_boulder.gd` (and pieces in
`wiring_pipes.gd`, glue/ice in `wiring_floor.gd`); `mine_wiring.gd` (`MineWiring`, the layer, nets,
tick, devices), `wiring_traps.gd` (kit, sensors, counter, comparator; static,
never names MineWiring), `wiring_links.gd` (wireless, wire brick, pipe
brick), `wiring_pipes.gd` (`WiringPipes`: hydraulics), `wiring_turntable.gd`
(`WiringTurns`), `wiring_winch.gd` (`WiringWinch`), `wiring_bore.gd`
(`WiringBore`: placer, breaker),
`wiring_arrow.gd`, `wiring_guide.gd`, the gates `wiring_gate.gd`,
`wiring_gaps_gate.gd`, `wiring_traps_gate.gd`, `wiring_pipes_gate.gd`,
`wiring_turn_gate.gd`, `wiring_bore_gate.gd`. The helper modules are static and take an untyped
`w` (the MineWiring): two class_name scripts that type each other leak and
crash headless on exit. Hooks in `scripts/terrain/mine_builder.gd` (aim, RMB,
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

1. **6b Hydraulics -- DONE (2026-12-08/09).** Pipes, intake, valve,
   pressure sensor (MineWiring.md 32); pump, hydraulic piston (33); outlets,
   jets, leaks, lava (34); the pipe brick, material 43 (35); the budget and
   the hose reel (36). Tests: `tools/probes/wiring_pipes_probe.gd` and the
   `--pipes` part of `--gate=wiring` (`scripts/wiring/wiring_pipes_gate.gd`).
2. **4b Turntable brick and winch -- DONE (2026-12-10).** The turntable
   (MineWiring.md 37; the mover does turns as well as steps) and the winch
   (38). Tests: `tools/probes/wiring_turn_probe.gd`, `--gate=wiring --turns`.
3. **5b Placer and breaker bricks -- DONE (2026-12-11).** MineWiring.md
   39. Tests: `tools/probes/wiring_bore_probe.gd`, `--gate=wiring --bore`.
4. **5c the cheap parts -- DONE (2026-12-11)** (MineWiring.md 41: six steps,
   each merged). Tests: `tools/probes/wiring_parts_probe.gd`,
   `--gate=wiring --parts`. **5d the medium parts -- DONE (2026-12-12)**
   (MineWiring.md 42: ten steps, each merged). Tests:
   `tools/probes/wiring_medium_probe.gd` (81 ok; the pipe pieces in
   `wiring_pipes_probe`), `--gate=wiring --medium`. Teleporters and
   minecarts: planned 2026-12-12 (MineWiring.md 43). **Teleporters T1-T5
   DONE 2026-12-12** (MineWiring.md 44; `wiring_portal_probe`, `--portals`).
   **Minecarts M1-M4 DONE 2026-12-13** (MineWiring.md 45; `wiring_cart_probe`,
   `--carts`). Later: two-brick track, generated mine tracks (with stage 8).
5. **8 Generated traps -- PLANNED 2026-12-15, being built** (MineWiring.md
   46; the user's answers in 3a): code kits of trap rooms, re-arming, a
   puzzle-site vault at a dungeon's end, generated mine tracks. Where the
   world puts them: underground under a mouth (D8, 46.10).
   **D1 DONE 2026-12-15** (46.4: `WiringDungeon`, the trap stone, spike
   corridor, arrow wall; `wiring_dungeon_probe` 30 ok, `--gate=wiring
   --dungeon` 7 ok). **D2 DONE 2026-12-15** (46.5: re-arming;
   probe 39 ok, gate part 9 ok). **D3 DONE 2026-12-16** (46.6: crumbling
   bridge, the third step, the slide; probe 53 ok, gate part 15 ok).
   **D4 DONE 2026-12-16** (46.7: collapsing bridge, crusher hall, the temple
   run, cave-in; probe 71 ok, gate part 24 ok). **D5 DONE 2026-12-16**
   (46.8: laser hall, smoke and spikes, guard post; probe 89 ok, gate part
   31 ok). **D6 DONE 2026-12-18** (46.9: the dungeon chain from one seed,
   laid a piece a tick, shift + RMB on the trap stone; the vault: a puzzle
   site, its door, a locked chest of `dungeon_vault.json` loot, the chamber
   sealed with the site; probe 121 ok, gate part 35 ok). **D8 DONE
   2026-12-21** (46.10: the user left the "where" to Claude: underground,
   entered by a mouth on the surface (a hut and a stair), a 1024-stud region,
   30 %, kept from temples and towns; the world setting "dungeons";
   `DungeonWorld`; probe 130 ok, gate part 41 ok). **D7 DONE 2026-12-21**
   (46.11: mine tracks between some trap rooms, the last ride, the wrong
   turn; a deck that drops, carts that re-arm; probe 140 ok, gate part
   47 ok). Stage 8 is complete. Worktree `C:\Users\lbaun\bc-dungeon`,
   branch `mine-dungeon` (godot-cpp junction linked: remove it first).
6. **2b Ponder-style dioramas**: a small animated scene per part, played
   from the guide.

Every new device must go in `WiringGuide.GROUPS` with a recipe
(`wiring_traps_probe` fails otherwise).

## 3a. Stage 8, generated traps: where planning stopped (2026-12-13)

The chat checked how the world already stamps things before planning:

- **Towns** (`scripts/terrain/mine_buildings.gd`, "Towns (stage 8)"): one
  town at most per 768-stud region, `TOWN_CHANCE` 0.4 from a seeded hash
  (`town_at`), laid when the player comes within `TOWN_NEAR` (260 studs),
  towers stamped one a tend from `_queue`, `towns_done` remembers regions.
  `fit_out(host, corner, base, params)` (same file) fills a building with
  wiring parts. **Generated traps can follow the same path**: a per-region
  seeded chance, laid when near, stamped a piece a tend, fitted out with
  devices placed through the wiring's normal `place_device`.
- **Puzzle sites** (Docs/MinePuzzles.md 2.1-2.5) are the other model: a box
  of ground with a kind, seed and difficulty, protected until solved. A
  dungeon's end could be one.

**Answered 2026-12-15** (the plan is MineWiring.md 46): 1 **deferred**
(decide where later; rooms are tried with a creative `trap_stone` and the
gate until then); 2 **code kits only**; 3 **a puzzle site**; 4 **they
re-arm**, putting back only what the trap itself used -- what the player
broke or took stays gone. The questions as they were asked:

1. Where should the world generate traps? **Underground dungeons**
   (recommended) / surface ruins and towers / rigged rooms in towns.
2. How are the trap rooms made? **Code kits first, then handmade rooms**
   (recommended) / handmade rooms first / code kits only.
3. What waits at the end of a dungeon? **A locked chest and a key hunt**
   (recommended; the 5c keys and keyholes) / an open treasure chest / a
   puzzle site.
4. Once sprung, do traps re-arm? **They re-arm** (recommended) / everything
   is one-shot.

Generated mine tracks (minecarts' "later", MineWiring.md 43.3) belong with
this stage too.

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
- Hydraulics: only water gives pressure (no lava rams); no pipe volume
  (pressure is instant over a net); the jet pushes only what is in front.
- Turntable: one quarter at a time, the group's clutch limit is the piston's
  (12). Winch: 16 courses of rope at most, 12 bricks, steps of one course.
- 5d damage numbers are placeholders (crusher 0.5, blade 0.4 a melee hit,
  boulder by speed up to 1.5, the bow's arrow 0.35): Armory Ledger rows are
  the user's to add. Smoke is a translucent box (no volumetric fog in the
  mine world). The bow lives in MineBuilder, not the arsenal.
- Placer and breaker: a bore does not walk on by itself (a piston does not
  follow what it pushed); the placer lays whole 1x1 bricks of a block in its
  own first colour only (no pieces, chests, fluids); the breaker takes no
  parts or detail pieces.
- FLAKY (2026-12-12): `--pipes`' "outlet: ... runs out of its front" check
  failed 2 of 3 runs with 0 tiles moved, then passed (4 tiles) with nothing
  changed; no lake or river over the patch (`BrickFluid.lake_top`). The check
  now prints the outlet's pressure, the valve, the lake tops and the front
  cell. Next failure (2026-12-12, full run): pressure 1 (the pond had
  dropped from 2 to 1 -- the jet before it sprays some away and the refill
  is waited on as "intake 2"), valve open, no lake, front cell empty, 0
  tiles in the 400 frames: an outlet at pressure 1 pours slowly, so the
  likely fix is the gate refilling the pond until the intake reads 2 right
  before the valve opens, or a longer wait at pressure 1. Not caused by 5c (no pipe code
  touched; `wiring_pipes_probe` 124 ok).
- The winch gate picture `user://dev/wiring_winch.png` is badly framed (the
  winch and rope at the top are cut off); the checks read bricks, not it.
- The old `--gate=inventory` 11 failures are gone (`inventory_probe` 166 ok).
- Not ours: in the MAIN folder, headless `--import` ends with a segfault (exit
  139, "ObjectDB leaked / 498 resources still in use") after the import
  finishes; worktrees exit clean. Probes pass after it. Main also has the
  user's uncommitted `project.godot`, `scenes/terrain_test.tscn` and
  `CLAUDE.md` edits, and a leftover `.git/rebase-merge` (autostash only, from
  Sep 22): leave all of them alone.

## 5. How to work on it

- Worktree `C:\Users\lbaun\bc-wiring` (branch `mine-wiring`). Main is a few
  commits ahead (other chats): `git merge main` first. It has `override.cfg`
  and the godot-cpp junction IS LINKED -- remove it (`cmd /c rmdir
  C:\Users\lbaun\bc-wiring\gdextension\brick\godot-cpp`, check it is gone)
  BEFORE any `git worktree remove`. Its DLL is older than main's newest C++:
  after merging main, rebuild (`python -m SCons` in `gdextension/brick`, no
  other build running) and run `--import`. A windowed run with a stale DLL
  hung 25 min once (a missing method).
- After merging main: run `--import`. A parse error in the class cache means
  the cache or the DLL is stale. `--import` does NOT show a gate script's
  parse errors, and the scene then hangs. Load the script from a SceneTree
  script and grep for `SCRIPT ERROR`.
- Tests:
  - `tools/probes/wiring_probe.gd` (201 ok)
  - `tools/probes/wiring_traps_probe.gd` (113 ok)
  - `tools/probes/wiring_pipes_probe.gd` (124 ok)
  - `tools/probes/wiring_turn_probe.gd` (38 ok: turntable and winch)
  - `tools/probes/wiring_bore_probe.gd` (38 ok: placer and breaker)
  - `tools/probes/wiring_parts_probe.gd` (115 ok: all of 5c)
  - `tools/probes/wiring_medium_probe.gd` (81 ok: all of 5d but the pipe pieces)
  - `puzzle_probe` (135), `inventory_probe` (166) as neighbours.
  - `res://scenes/terrain_test.tscn -- --gate=wiring` (273 ok, windowed,
    about 4 min). `--traps`, `--gaps`, `--pipes`, `--turns`, `--bore`, `--parts`, `--medium`, `--portals`, `--carts` run one part
    alone. Each part's patch must start clean (`wr.clear()`): a leftover
    device from an earlier part blocks placing.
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
  - On the generated world the gate's test patches can land in water or by a
    lake: the builder rightly refuses to lay in water. The `--turns` patch is
    a dry stone plateau 8 courses up; copy that for new parts.
  - Creatures in a test line can race to the player: hold them
    (`mob.held = true`) when the check is about something else.
- Windowed runs: under 80 C, no other Godot test running, free RAM over
  1.5 GB, launched from Bash under `timeout` (one run per command, never
  chained after another). Report the peak with `tools/heat_sum.py`; the last
  runs peaked at 100 C and were held back about 37 s.
- Merging: from the main folder `git merge --no-ff mine-wiring`, then `git
  push origin main`. Never pipe the merge through `| tail` in a chain: it
  hid a failed merge once. An untracked `.uid` in main that blocks a merge:
  commit main's copy of it on the branch first.
- Memory: `mine-wiring-theory.md` carries the merge list; update it after each
  merge.
