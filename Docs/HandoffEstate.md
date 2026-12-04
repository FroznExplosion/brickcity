# Handoff: Estate, several chats at once (2026-12-04)

Read Docs/Estate.md first (the plan; section 9 says which chat owns what),
then Docs/HauntRun.md (the mission), then your own section below. The repo's
CLAUDE.md rules all apply: your own worktree and branch, merge into main
small and often, headless probes where possible, one windowed run at a time
and the heat log after it.

**Start:** branch from `main` if `git log main --oneline | grep "Estate stage 0"`
finds it; otherwise from the branch `estate` (stage 0 waited on an unrelated
uncommitted CLAUDE.md edit in the main folder). Worktree at a short path,
e.g. `C:\Users\lbaun\bc-estate-<chat>`. Script-only work: copy main's
`addons/brick/bin/libbrick.windows.template_debug.x86_64.dll` into the
worktree (check its date against the last commit to `gdextension/brick/src`),
`cp tools/test_window.cfg override.cfg`, then `--import`.

**Every chat runs before merging:** `estate_boundary_probe` (5/0 at start)
and the haunt room gate
(`--headless --path . --fixed-fps 60 res://scenes/estate/haunt_room.tscn -- --gate`,
20/0 at start), plus its own probes.

**Rules between chats** (Estate.md 9): every game-state change through one
host-run function; solo is a host with no clients; placeholder box rooms
until the House chat's shell lands; a new project class used = a line in
Estate.md 2.1 and the probe's ALLOWED, merged the same day.

## 1. Net (stages 1-2)

Goal: co-op 1-4 players from the start, no AI teammates.

- Read: Docs/Multiplayer.md (the split: commands reliable and ordered,
  physics cosmetic), `scripts/city/world_authority.gd` (host decides,
  request -> commit -> publish), `DamageLog`, `tools/probes/loopback_probe.gd`
  and `replay_probe.gd` (host and client in one process by Callables).
- Build: `EstateNet` (host / join by address on `ENetMultiplayerPeer` /
  loopback for probes), a player spawned per peer, movement synced
  (unreliable ~30 Hz, interpolated), `EstateState` (plain dictionaries: one
  format for save, checkpoint and late join). Then stage 2: the haunt room
  as host + client: room states and breaks as commands, ghosts run on the
  host and sent as snapshots ~20 Hz, a client's hit sent as a request.
- Probe: `estate_net_probe` headless, host + 1-3 clients by loopback, the
  haunt room's gate checks holding on every machine. One two-window check
  at the end (two processes on this PC; one at a time with any other run).
- Write Docs/EstateNet.md: what crosses the wire, the API other chats call.
- You own `haunt_room.gd` / `haunt_room_scene.gd` while converting them;
  tell the Mission chat (via the user) when you are done with them.

## 2. House (stage 3, and how the house is built)

Goal: the main house and every non-destructible wall and building as cheap
as possible, with the few breakable parts (furniture, items, marked wall
panels) cleanly apart. **Investigate first, write it down, and ask the user
before building the big part.**

What there is (looked at 2026-12-04; check each, do not trust this list):

- **The workshop** (`scenes/workshop.tscn` -> `scripts/workshop/workshop.gd`,
  37 lines) owns a `BrickBench` (`scripts/workshop/brick_bench.gd`, ~5,000
  lines): bricks, frames, tools (Draw, Roof, Stairs, Cut, Repeat, Select,
  Rooms), undo, save/load as a `BuildRecipe`. Owners change it through HOOKS
  (`HOOKS`, `wants_tools`), never by overriding. **The asset workshop**
  (`scenes/asset_workshop.tscn`, `asset_workshop.gd`) is the example of a
  focused scene built on the same bench: a model for an
  `estate_builder.tscn` if one is worth having. Docs/BuildTools.md,
  Docs/Workshop.md, Docs/HandoffWorkshopUI.md, addons/workshop_kit.
- **Markers in the workshop:** the rooms tool (O) marks connectors, stair
  links and facade spots (Docs/RoomModules.md 2 and 5, `WorkshopSpaces`,
  `StructureSpaces`). A panel marker (window, weak wall, rebuild gap, rot,
  tool lock: Estate.md 3) would be one more kind there.
- **Furnishing:** `furnish_tool.gd`, the asset placer (rooms store
  `{asset, cell, turn}`), Docs/AssetWorkshop.md; `HauntFurniture` /
  `WornBuild` for possessed pieces.
- **How a placed build is drawn today:** in a `BrickWorld` chunk, the bands
  "as a box a brick" (`BrickBoxes`, `CityDrawing`, Docs/HandoffPerf.md
  8.2-8.5): one MultiMesh a band, 12 triangles a brick, 80 B GPU a brick,
  360 B CPU a brick, static collision merged per band; slopes and stairs by
  their own baked faces; a bevelled box up close (`BrickNear`).
  Docs/PlanetCost.md 4 prices a brick building against a plain mesh one and
  lists what makes them cheaper (occluders, inner storeys only near, draw
  range). Also: the far tiers and shells (Docs/Impostors.md, Structures.md
  2.1), room streaming (Interiors.md 8.15), the lighting rig
  (Docs/Lighting.md: lamps, near lights, the grid light).
- **The haunt room today** builds its walls from `BoxMesh` placeholders
  (`haunt_room_scene.gd` `_box`), and its breakables in `DefenseBricks`.

Questions to answer, with numbers where it matters:

1. What is the cheapest way to draw and collide a house that never breaks?
   Compare at least: (a) a `BrickWorld` chunk with boxes, damage off;
   (b) a bake to one static mesh per room or wing with hidden faces culled,
   studs only where seen, collision as merged boxes; (c) anything better you
   find (merged per material, LightmapGI or baked light for a static shell,
   occluders per room, rooms drawn only when their door is open or near).
   Draw calls, triangles, GPU / CPU memory, load time, how it looks next to
   the breakable parts (the seams, the bevel, the print).
2. How breakable parts sit in the static shell: a panel's gap in the bake,
   its chunk in `DefenseBricks`, how the two meet (no light leaks, no seam),
   and how a panel says intact / broken as a host-run function (for the Net
   chat).
3. How the house is built: the workshop as it is, a focused
   `estate_builder.tscn` on `BrickBench` (only the tools the house needs,
   panel markers, furniture, a preview of the baked result), and how a
   house of many rooms is saved (one build, or rooms joined by connectors,
   in `content/estate/`).
4. What the whole house costs with its furniture and a full defense fight
   in it, against the 16.6 ms budget on this PC (the timing rules: editor
   closed, quiet machine, heat log).

Write Docs/EstateHouse.md (findings, options with numbers, a
recommendation), show the user, then build: the static shell from a build,
panel markers, a window that breaks and is boarded, a weak wall broken and
rebuilt; all panels through one host-run function.

## 3. Mission (stages 6-7)

Goal: the six acts of one relic mission (Estate.md 1, HauntRun.md 1 and 10).

- Read HauntRun.md fully (decisions 7 and 9, the mission plan 10, what has to
  be built 10.7), Docs/Defense.md (the stand), `scripts/td/`, `scripts/ghosts/`.
- Build, in placeholder box rooms until the House shell lands:
  `HauntDirector` (RUSH, EXPLORE, STAND), the act changes (loud: lights,
  music, doors), the Seal (three pieces, carried, assembled, charges, can be
  destroyed), checkpoints and the shared lives pool (HauntRun 8.2),
  the holdout, the final stand indoors (lanes that open a round at a time,
  four waves, the boss in the last), possessable furniture builds in
  `content/estate/builds/furniture/`.
- Each state change through one host-run function (Estate.md 9).
  `haunt_room.gd` / `haunt_room_scene.gd` are the Net chat's while it
  converts them: new files, or wait for its word.
- Update HauntRun.md as you go (it is the mission's doc).

## 4. Capture (stage 8, part)

Goal: the tug-of-war capture of guardian spirits, then the beam tools.

- Read `VacuumBeam`, `BaseGhost`, `SpecialBehavior`, `AnchorTrap`,
  Defense.md 7, HauntRun.md 2 and 8.1.
- Build in `scripts/estate/capture/`: a guardian spirit that pulls against
  the beam (a bar both sides fight over, several players' beams adding up),
  what a win and a loss do; then the attachments (cutting torch, freezing
  nozzle, gravity tether) as beam modes, and tool locks as a panel kind
  (agree the panel interface with the House chat through the user).
- Extend `VacuumBeam` by hooks, not by changing what it does for the
  defense scene (`defense.tscn`'s gate must still pass).
- Write Docs/EstateCapture.md.

## 5. Hub (stages 4-5): start after Net stage 1 and House panels

Goal: the estate as a hub that decays between missions.

- Read Estate.md 5, then EstateNet.md and EstateHouse.md as they are then.
- Build: a small hub (foyer, one wing door, one relic), the save
  (`EstateState`), a relic that loads a mission for the whole team and comes
  back, the caretaker (lines on events, hints, briefings: text first), hub
  events (windows break, fuses blow, relics rattle), the `EstateScaling`
  table.
- Write Docs/EstateHub.md.
