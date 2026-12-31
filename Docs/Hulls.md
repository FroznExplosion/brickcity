# Hulls: the air inside, breaches, flooding, venting, repair

Plan, 2026-11-02. Nothing here is built. It comes out of the research in
[Reference/brick-games.md](Reference/brick-games.md) and the user's direction:

> Ships use the **air bricks contained inside** space ships, boats, etc. to know when a breach
> happens, and start to **pour water in or vent air**. In water a ship takes on water **like
> Minecraft, brick by brick** from where water can enter. Near the player the sea is real pieces,
> so it should be **cut out per brick**: a floating ship has no water bricks inside it below the
> waterline. Patching: **brick by brick, or a Red Faction: Armageddon style tool** that restores
> what was there (undecided). Respawns: undecided. **A health bar, not limbs**; limbs may come off
> on death.

Part 1 (§1-§10) is the hull work. Part 2 (§11) is the engine fixes from the research. §12 is the
order to build it all in, each step with its gate.

---

## 1. What already exists to build on

| Need | Already built | Where |
|---|---|---|
| A ship's layout | generated hulls with decks, rooms, bulkheads cutting it into sections | `ShipBuild` (Docs/RoomModules.md 7.5) |
| A ship as a body | one rigid body, sections whole until a final break, the player rides its frame | `SpaceShip`, Docs/Space.md 3.2 |
| Water that flows | one depth per stud column, virtual pipes, active set only, 60 Hz sub-steps, mass conserved | `BrickPools` (`src/brick_pools.cpp`), Water.md 12.7 |
| A 3D water automaton design | mass per cell, down / side / up, `COMPRESS` for pressure, trapped-air cap | Water.md 12.1, after STA (`Reference/sta.md`) |
| Cutting the sea out of a place | `BrickPools.sea_mask`: a byte per stud, `water.gdshader` discards there | Water.md 12.7 |
| The wave height anywhere | `BrickWave.sample_heights`, batched, the same sum the shader runs | Water.md 1, 7 |
| Real water pieces near the camera | tier 0: brick-snapped round plates to 20 m | Water.md 3.0 |
| What a structure *should* be | the recipe: every building and ship is its recipe until touched | Plan.md B1 |
| Damage as a command | recordable, deterministic, ordered | Multiplayer.md |
| Mass of a piece | `get_chunk_mass` | Water.md 7 |

The new work is: an **air grid** per hull (§2), **breaches** found from it (§3), **venting** (§4),
**flooding** (§5), the **sea cut out of the hull** (§6), **floating and sinking** (§7), the
water **drawn inside** (§8), and **repair** (§9).

---

## 2. The air grid: the "air bricks" inside a hull

A hull gets a grid in its **own frame** (it moves and tilts with the ship): one cell per stud by
one brick (0.35 x 0.42 m, Water.md 12.2's cell), over the hull's bounding box. Each cell is one of

| Cell | Meaning |
|---|---|
| `SOLID` | the recipe has a brick here (whether or not it is drawn as bricks yet) |
| `OUTSIDE` | empty and reachable from outside the hull |
| `INSIDE` | empty and enclosed: the hull's **air bricks** |

plus, for `INSIDE` cells, a **compartment id** and a water mass (`u16`, STA's `MAX 4096`).

- **Built from the recipe, once, when the hull is made** (`ShipBuild.make`, or a boat's
  equivalent): a flood fill from the bounding box's faces over empty cells marks `OUTSIDE`;
  whatever empty cell it never reached is `INSIDE`. Connected `INSIDE` cells are a compartment.
- **Doors** are cells with a state. An open door joins two compartments; a closed one splits
  them. Bulkheads are already in `ShipBuild`, so a hit forward does not flood the engine room.
- **From the recipe, not the live bricks**, so a section still drawn as its shell (Space.md 3.2)
  has its air grid all the same. A cell becomes "gone" when bricks are removed there, *or* when a
  shell hole (`damage_profile`) stands for it.
- **Size.** A 60 x 20 x 10 m ship is about 170 x 57 x 24 cells = 230k cells, a byte each plus
  water only where water is: well under 1 MB. Kept sparse (16³ blocks, as zylanntest's
  `ship_voxel_grid`) if hulls get bigger.
- Also works for **buildings** later (a flooded basement, a sealed bunker) -- the same grid over a
  storey band.

## 3. Breaches

A **breach** is a gone hull cell that joins an `INSIDE` cell to an `OUTSIDE` one.

- Found **from the damage, not by scanning**: a hit already lists the cells it removed. For each,
  look at its six neighbours. If it now touches both inside and outside air, it is a breach cell
  of that compartment; the compartment is breached.
- A hit that opens a wall between two compartments **merges** them (re-label the smaller one).
  Only a hit's own cells and the compartments they touch are ever looked at.
- Each breach cell keeps where it is (ship frame), so §4 and §5 know where air leaves and water
  comes in, and how big the hole is (its cell count).
- A repair (§9) that fills a breach cell takes it off the list; when a compartment has no breach
  cells left it is sealed again.

**Gate:** `hull_air_probe` (headless) -- a generated ship has N compartments and no breaches; one
shot through the side breaches exactly that compartment; opening a bulkhead merges two; a repair
seals it. Ships of every seed checked, as `88b5bc6` did for loose bricks.

### 3.1 Built (2026-11-02): `HullAir`

`scripts/hulls/hull_air.gd`, gate `tools/probes/hull_air_probe.gd` (headless, 8 ok).

- Baked from the laid recipe: one `get_solid_cells` call, doors from `BuildDoors.of(recipe)` as
  walls to the fill, an outside fill from the chunk's faces, then inside air labelled into
  compartments (union-find, so merges are cheap).
- **Compartments are rooms and corridor runs**, split by closed doors: seed 1 is 75,210 inside
  cells in 90 compartments for 28 placed rooms (sizes 36 cells -- voids in walls -- to 6,296).
  An open door links two (`links()`); the airlock is the one door onto the outside, and opening
  it breaches what it opens onto.
- Hits are followed from the removed blocks' cells (block id = the recipe's frame-0 order, checked
  against the block count). A shot through the hull breaches exactly its room in 0.06 ms; a wall
  between two rooms merges them; a patched hole seals, and the inner part of a patched thick wall
  goes back to inside air (`_pocket_from`, at most 4,096 cells followed).
- **Bake is 130-300 ms in GDScript** (seeds 1-8). Fine once at generation; it moves to C++ with
  the flooding (§5) or onto a worker.
- **No revive yet:** a killed block keeps its cell, so the probe patches by `remove_block` and a
  new `place_block` (`cells_added`). The repair step (§9) needs a real revive.

## 4. Venting in space

Air moves fast; it does not need to flow brick by brick. **One pressure per compartment.**

- A breached compartment loses air at a rate set by the hole's area (breach cell count) and the
  pressure difference: `dp/dt = -k * area * p / volume`. A big room with a small hole goes slowly;
  a cabin with a wall gone empties in a second.
- While air goes out, things near a breach are **pushed toward it**: loose pieces, items,
  players (a force falling with distance from the breach cells). This is the visual: debris and
  dust drawn out of the hole, then quiet.
- At low pressure: a HUD warning; whether players need a suit or take damage is a design call (§10).
- Sealing the breach stops the loss; air comes back from the ship's supply over time (or a module
  that does it).
- On a planet the outside is air, so venting does nothing; under water it is §5.

**Gate:** in `hull_air_probe`: pressure in a breached compartment falls at the expected rate,
stops when sealed, and the next compartment over (bulkhead closed) does not change.

### 4.1 Built: venting (2026-11-02)

- **HullAir keeps an amount of air per compartment** (cells x atmospheres), so pressure is
  air / cells: two rooms joined add theirs, freed cells joining a room thin it, a patched pocket
  comes in empty. `step(dt, outside)`: a breached room `p -> outside + (p - outside) e^(-k dt)`,
  `k = VENT_K * holes / cells` (VENT_K 30: a 180-cell room with a one-cell hole is at 85 % after
  a second; a big wall gone empties a cabin in about one); open doors between rooms even them out
  (no air lost); a sealed room is topped up by the ship's SUPPLY (2 % a second).
- **The rush:** `pull_at(cell, cell_m)` -- toward the room's nearest hole, up to PULL 30 m/s^2,
  falling off past 3 m, scaled by how fast the air is going and how much is left. The player's
  walker takes it as a drift (`PlanetWalker.push`): the floor takes it back off in a quarter of a
  second, the air slowly, so standing by a hole drags you to it and off your feet you go.
- **Wired into generated ships and stations** (`SpaceStation.air`): baked in `prepare` with the
  template (~265 ms for seed 1, once), every hit followed in `_after_kill` (the bricks killed and
  what the solve sends off), the doors' states each tick (`BuildDoors.open_states`: swung open,
  or the leaf gone with its lintel), stepped while bricked, flown or not.
- **Outside air:** `PlanetSystem` sets each ship's `outside_pressure` -- 1 in a world's air
  (to 4 % of its radius up), thinning to 0 at 8 % -- so a ship parked on a planet with its
  airlock open loses nothing.
- **HUD:** `PlanetSystem.air_at(p)` / `SpaceStation.air_at` (pressure, pull, breached, venting);
  the planet scene shows **HULL BREACH air N %** while the room the player is in is losing air,
  **LOW AIR N %** under 50 %.
- Gates: `hull_air_probe` 13 (the expected rate after 1 s, no other room changes, the rush toward
  the hole, sealed stops and refills, an open door evens two rooms out); `ship_vent_probe` 10
  (a real ship: baked, doors lined up, a hole of five hull bricks killed through the hit path,
  air_at, crumbs on its floor drawn out, a far room untouched, sealed, a world's air lets
  nothing out). planet `--gate=hull` 11 ok.
- **Crumbs drawn out:** `PlanetCrumbs.wind` (a ship's or station's sets it to its `air_at`):
  every crumb is pushed by the rush; one lying down is picked up (a hop) once the rush passes
  WIND_LIFT 2 m/s^2, so a room's broken bits fly out of the hole and away. A point in a brick or on
  its face (a crumb by a wall, the player's feet) takes the air of the cell next to it
  (`air_at(p, near)`).
- How strong it is: a one-brick hole in a 2000-cell room loses ~4 % a second and barely stirs
  anything (1 m/s^2 by it); five bricks out, ~25 % a second, 6-7 m/s^2: crumbs go out, the player
  is dragged.
- ~~Not yet: what low air does to a player~~: §4.3.

### 4.2 Built (2026-11-07): dust at the hole, pieces carried out

- **Large loose pieces:** in space a ship's broken-off sections never become rigid bodies
  inside it; they leave as drifting pieces (`PlanetSystem._on_drifted`). A piece leaving a
  venting room now also carries the rush: its pull at the piece's middle for `VENT_PUSH_S`
  (0.6 s), added to its drift. So a section cut loose by a breach goes out through it.
- **Dust** (`VentDust`, scripts/space/vent_dust.gd): while a room loses air at 1 % a second or
  more, a jet of grey dust blows outward from up to 3 of its hole cells (6 a ship), as strong
  as its pressure and venting rate. GPU particles in world coordinates, so what has blown out
  stays behind a flying ship. Soft round puffs (`VentDust.soft_dot`).
- **Found and fixed:** a `Boat` never had an outside pressure (only `PlanetSystem` set one,
  for its ships), so a holed boat's hold vented as if in space, dragging its crew to the hole.
  `Boat.launch` sets 1 atmosphere.
- Gate: `ship_vent_probe` 11 (+1: a jet at the hole, blowing outward; sealed, no dust). The
  boat pass checks a holed boat on the sea has no dust and no rush.

### 4.3 Built (2026-11-09): low air -- a suit timer, then damage

The user's call: **a suit timer, then damage.** `SuitAir` (scripts/space/suit_air.gd), one per
player, ticked by the planet scene's `_air_tick`:
- **What you breathe:** the room's pressure in a ship or station (`air_at`), else the world's
  air (`PlanetSystem.world_air_at`: full low down, thinning to none past 8 % of its radius up;
  none in space or on an airless world). In the pilot's seat, the cockpit's own (1), its bricks
  laid or not.
- **Under `HullAir.LOW` (50 %):** the suit's air runs down a second a second, from `SUIT_S`
  (60 s). No damage while it lasts. In good air it fills again in `REFILL_S` (8 s).
- **Suit empty:** `HURT_SHARE` (10 %) of health a second, straight to the health layer
  (`apply_to_layer_type`, element `suffocation`: shields and armour keep nothing out of your
  lungs), until you are back in air or dead (10 s). Up again, a full suit.
- **HUD:** the air warning now shows anywhere the air is low (not only aboard), with the suit:
  `LOW AIR 0 %  --  suit air 42 s`, then `--  SUIT EMPTY`.
- Not for AI soldiers yet (they do not leave air). ~~Nor drowning~~: §4.4.
- Gate: `suit_air_probe` 7 (good air keeps it full; the timer with no damage; empty, health
  goes past a full shield; refills; dies; reset; the world's air with height).

### 4.4 Built (2026-11-11): drowning

A head under water breathes nothing, so the same suit timer runs, then the same damage.
- **`SpaceStation.water_at(p)`**: how full the hull's cell at a world point is, 0..1; NAN
  where the point is not in its inside air.
- **`PlanetSystem.under_water_at(p)`**: inside a ship or station, its own water there, a
  cell half full or more (`HEAD_UNDER`). So a dry hold under the sea line is dry, and a
  flooded room over it is not. Anywhere else, under its world's sea (radius plus
  `sea_level`).
- `PlanetScene._air_tick` asks it for the player's head, on foot only. HUD: `UNDER WATER
  --  suit air 42 s`.
- **Not yet:** the city (its `Harbour` boat's hold is 1 m high, no head fits; a swimmer
  there is the debug camera's, which has no health), AI soldiers.
- Gates: `hull_flood_probe` 11 (+1 "under": 1.00 in a flooded room's water, 0.00 at its
  top, NAN outside the hull). Planet `--gate=hull` 23 ok (peak 89 C, not held back). The
  sea's side of `under_water_at` and the HUD line are not in a gate.

## 5. Flooding: water brick by brick

Inside the hull, water is the **3D cell automaton** Water.md 12.1 already designed after STA,
run on the hull's grid: mass per cell, flow down first, then sideways, then up (the `COMPRESS`
term, so a full compartment pushes water up a stairwell). Only cells with water, and their
neighbours, tick (active set). This is what makes it Minecraft-like: water runs along the deck
from the hole, pours down the stairs, and fills the lowest deck first.

- **Where water comes in:** each breach cell **below the outside water level** is a source. The
  level is `BrickWave.sample_heights` at the breach's world position (one batched call for all
  breaches), or a pool's level where a pool is (`water_sea.surface_at`). The inflow is set by how
  far below the surface the hole is (deeper = faster), so a hole at the waterline sloshes in with
  each wave and a hole low on the hull gushes.
- **Where water goes out:** a breach cell **above** the outside level drains the water against
  it, so a ship that rises or rolls the hole out of the water stops filling and can empty.
  Pumps (a module) are a later option.
- **Down is the ship's down.** The ship heels and pitches, so gravity in the grid is world down
  turned into the ship's frame. The automaton steps along the grid axis nearest that direction,
  with the sideways rule favouring the downhill side, so water runs to the low side of a listing
  ship. Past ~45 degrees the "down" axis changes. Good enough to look right; not real fluid.
- **Trapped air:** a sealed compartment that floods from below keeps its air at the top (STA's
  pocket cap), so a capsized ship can have an air pocket to swim up into.
- **Cost:** STA's budget is 100k active cells in ~3 ms on a worker. A flooding ship has a few
  thousand active cells. Run on a worker in C++, next to `BrickPools`, at the same 60 Hz.

**Gate:** `hull_flood_probe` (headless) -- one breach below the line fills its compartment and
stops at the outside level; a closed bulkhead holds; an open door lets it on; water never appears
outside the hull's inside cells; mass in = mass in the grid; a breach lifted out of the water
drains.

### 5.1 Built (2026-11-06, step 9): every ship floods

* **On every ship**, spaceships included: `SpaceStation.hull_water` is a `HullWater` on its air
  grid, stepped at `WATER_HZ` (20) in `_water_step`. The outside water comes from
  `water_depth`, a callable (world point to metres under the surface; NAN for none):
  * a `Boat` gives its sea (`BrickWave.sample_heights` at its wave clock);
  * `PlanetSystem.add_ship` gives a ship its planet's sea (radius plus `sea_level`, radially),
    so a ship parked or sunk in a planet's sea floods through a hole under the surface;
  * none in space, where the hull's air vents to vacuum (§4).
* **Down** is the ship's own: its frame's -Y while its generator pulls, else the world's
  gravity turned into its frame (`water_down`). A boat's is the world's down, so its water runs
  to the low side as it rolls.
* **The automaton** is `HullWater` (scripts/hulls/hull_water.gd: holes, pumps, bookkeeping) on
  `HullFlow` (C++, src/hull_flow.*: the flow passes).
  * It runs 4 passes a step: down to full, then aside (40% of the difference, weighted
    downhill), then up when a cell is over full.
  * Only cells whose water moved are looked at, so a still pool costs nothing. A ship that
    tips enough wakes every wet cell.
  * **In through a hole** under the outside water: `INFLOW` (11 cells/s per hole cell at 1 m,
    as sqrt(2gh) through a stud-by-plate face) up to a head of 1 plus the depth in cells. The
    up rule spends that head, so a room fills to the outside level and no higher.
  * **Out through a hole** over the water: from the compartment's top, which stands level,
    down to the hole (`_drain_top`).
  * `pump(dt, cells)` takes water out (the crew's pumps).
  * Counted: `came_in - went_out - dried` (a film under `DRY` dried off) is what the grid holds.
  * It was GDScript first. A flooded boat's 2,700 wet cells, rolling, cost more than the frame,
    hence the C++ flow.
* **The boat (§7)** carries its water: each column's water weighs where it is, so it lists
  toward a flooded side. Its bricks displace only their plastic (`SOLID_DISPLACE` 0.33; the
  hollow under a brick floods), so a hull flooded through sinks. Patched and pumped out, it
  rises.
* **Gates:**
  * `tools/probes/hull_flood_probe.gd`, 8 ok, on a generated spaceship held still with a level water
    plane. A hole in its floor fills the room to 0.77 m against a 1.0 m outside level in 25 s,
    never over. A shut door holds the next room dry. Opened, 110 cells go through. Water is
    only ever in inside cells and open doorways. Mass: in 371.0 = out 0 + dried 4.05 + held
    367.0. Lowered under the hole, 253 cells run out.
  * `tools/probes/boat_probe.gd`, 7 ok (new: lists, sinks, rises). A 21-brick hole 0.38 m under the
    water floods 61 t into the hold and it lists 5.2° toward it. Left open, its deck goes
    under. Patched and pumped at 300 cells/s, its keel comes back from 2.94 m to 0.53 m with
    no water left.
* **Still open:** the waterfall sheet and foam of §8 (built since: §8.2).

### 5.2 Built (2026-11-07): trapped air

* A room whose **every hole is under the water** cannot let its air out, so the water coming
  in squeezes it. By Boyle's law the pocket shrinks to 1 / (1 + depth / 10.3 m) of the room
  (the deepest hole's depth), and the water stops there with the pocket held at the top
  (`HullWater.pocket_room`, `trapped`). A hole over the water, or an open door to a room with
  one, lets the air out and the room fills to the outside level as before.
* **Air leaks out of a held pocket** at `air_leak` cells a second (`SpaceStation.air_leak`):
  * **0 for spaceships and stations**, which are airtight. A ship sunk in a planet's sea keeps
    its pocket.
  * **Boats: none held** (`Boat.SEAM_LEAK` = INF): a brick hull is not airtight, and its air
    goes out at the seams. Measured in `boat_probe`: at 40 cells/s a holed hold took 90 s and
    did not sink; at 150 it sank in 28 s but no longer listed toward the hole in its first
    15 s (27 t aboard against 61 t). A boat kept afloat by a pocket is a design call; one
    constant.
* Gate: `hull_flood_probe` 10 (+2). Sealed with its hole 1 m under, the room takes 131 of its
  1,587 cells and stops: room for 131.4. Vented, it fills to the outside level as before.

## 6. The sea cut out of the hull, per brick

Near the player the sea is real pieces (tier 0, Water.md 3.0); further out it is the studded tier
and then the smooth sheet. All of them must leave the **inside of a floating hull dry**.

- The hull gives the water shaders a small **3D texture of its `INSIDE` cells** (one byte per
  cell: 255 dry inside, 0 otherwise; flooded cells read 0 so the outside sea is not drawn over
  water that is already drawn inside, §8), plus the hull's world-to-ship transform.
- Each water shader (tier 0 pieces, studded tier, sheet) moves the fragment into the ship's frame,
  **snaps it to the cell grid**, and discards if that cell is dry inside. Because the test is per
  cell, the cut follows the bricks of the hull exactly: no smooth water poking through a brick
  hull, no square cut-out wider than the boat.
- This is `BrickPools.sea_mask` again, made to move: the mask was a world-fixed byte per stud; this
  is a ship-fixed byte per cell. A few ships near the camera at once (an array of masks, nearest
  first).
- **Underwater view:** the waterline split (Water.md 6) and the underwater fog must also ask "is
  the camera in a dry hull cell?" -- a player below the sea line inside a dry hold is not
  underwater.
- **Owned by the terrain and water area** (the water shaders and `water_*.gd`): the hull supplies
  the mask, the water side reads it.

**Gate:** a scene shot (windowed, one run, heat check after): a boat floating low, camera on deck
and in the hold -- no sea pieces inside, sea right up to the hull outside, the cut stepped by
bricks. And a flooded hold: inside water drawn, no doubled surface.

### 6.1 Built (2026-11-06, step 8): the sea cut out of every hull

* **`shaders/hull_mask.gdshaderinc`:** global uniforms for two hulls at once (`hull_mask_a/b`,
  a 3D byte texture; `hull_xf_a/b`, world to cell; `hull_dims_a/b`, the grid's size with
  w = 1 while in use; declared in project.godot's `[shader_globals]`). `hull_dry(world)`
  fetches the cell, unfiltered.
* **Both sea shaders discard where it is true:** `water.gdshader` (the city's tiers, at
  `v_world`) and `planet_ocean.gdshader` (a planet's sea). These are two small edits in the
  terrain and water area's shaders, at the top of each fragment.
* **`HullMasks`** (scripts/hulls/hull_masks.gd):
  * `update(hulls, eye)` fills the two slots from the nearest hulls that stand in water,
    within 400 m.
  * A cell's byte is 255 for a brick or dry inside air, 0 for flooded or outside air. So
    flooded water is drawn by the hull (§8), and the sea is never drawn over it.
  * A mask is rebuilt when the water moved or bricks came or went, at most every 0.25 s.
  * The planet scene calls `update` each frame for its ships; the city's boat pass calls it
    for its boat.
* **Underwater:** `WaterSea.submerged_at` and `WaterSurface.submerged_at` now also ask
  `HullMasks.dry_at`. A camera in a dry hold under the sea line is not under water.
* **Gate:** `city.tscn -- --terrain --boat`, windowed, 2 ok.
  * The boat floats on the city's sea; its hold under the sea line is dry and not "under
    water".
  * Holed, the hold floods (783 cells) and the flooded cells are no longer dry.
  * Shots:
    * `hull_boat_side`: the sea right up to the hull;
    * `hull_boat_deck`;
    * `hull_boat_hold`: no sea inside;
    * `hull_boat_flooded`: the deck lifted, the water drawn in the hold.
  * Heat peak 88 °C.
* **Note:** the first two planet `--gate=hull` runs after the shader change failed on timing
  (the gangway walk, the ghost glide). They passed on the next three runs. The likely cause is
  the first run compiling the changed sea shaders.

### 8.1 Built (2026-11-06): water drawn inside

`SpaceStation._draw_water` draws one unshaded, see-through mesh under the bricks' node, so it
rides with the hull. Each wet column gets a top at its level, stepped by plate, and each wet
cell gets sides toward a lower neighbour. It is rebuilt only when the water moved.

### 8.2 Built (2026-11-07): water that looks like water, spray at holes

* **`shaders/hull_water.gdshader`** on the inside water:
  * pool tops ripple (two crossing swells and a chop, in the hull's frame);
  * a glassy shine and a see-through edge-on (fresnel);
  * foam from the mesh's `COLOR.r`, broken by moving noise. The foam is: on tops against a
    wall or a brick, on the lip of a step down, and most beside a hole the sea came in at
    (`HullWater.inflow`).
  * No screen or depth reads.
* **Spray** (`HullSpray`, scripts/space/hull_spray.gd): at each hole the water came in at in
  its last step, a jet of white drops bursts inward and falls (the waterfall at a hole), as
  hard as the hole is deep. Up to 6 a ship. It stops once the room stands at the outside
  level or holds a pocket.
* **Drawn at most 5 times a second** (`DRAW_WATER_EVERY`). In the boat pass a flooding hold's
  drawing took up to 20.9 ms (GDScript, rebuilt whole) and its step up to 12.2 ms; before, it
  was redrawn at up to 20 Hz. A C++ mesher for it is the next step if it shows in play.
* Gate: `hull_flood_probe` (+1: a jet at the hole, pointing in, while the room fills). Shot
  `hull_boat_flooded`.

### 8.3 Built (2026-11-12): the inside water meshed in C++

`HullFlow.mesh(stud, plate, inflow_cells)` builds what `SpaceStation._draw_water` built in
script: the same tops, sides and foam. `hull_flood_probe` 12 (+1 "mesh") holds it to the old
script, kept in the probe as `_mesh_ref`: 876 vertices, vertex for vertex, 0.08 ms against
2.84 ms. In the boat pass (windowed, another chat's headless probes going, so a rough figure)
the worst drawing went from 70.5 to 23.8 ms. **Not yet looked at:** what the 23.8 ms is. The
first drawing makes the node and its shader material; the rest is the `ArrayMesh` made anew
each time. The step's worst (9.0 ms) is script too: the holes and the spray.

### 8.4 Built (2026-11-14): the first drawing, the holes over the water, the first jet

Timed apart in the boat pass (`[boat] water parts`): the 23.8 ms was all the **first**
drawing (25.2 ms; the ones after 0.3 ms), and the step's worst was the holes (7.9 ms) and the
spray (8.1 ms).

* **The water's node and material are made with the hull's water** (`_water_node`, from
  `_water_step` when `HullWater` is made: at launch), not at the first drawing. One material
  for every hull (it holds nothing of a hull's own).
* **A room's wet cells are sorted once a step** for all its holes over the water
  (`HullWater._room_top`). Each hole cell walked and sorted them for itself: 60 hole cells
  out of the water on a rolling boat, 60 walks.
* **The first spray jet is made ahead** (`HullSpray.warm`), and later ones one an update: the
  first makes the mesh, material and texture they all share.

Boat pass after (windowed; other chats' runs going in every one of these, so rough figures):
worst step 2.6 ms (holes 2.3, flow 0.1, spray 0.3), worst drawing 0.5 ms, the first drawing
0.2 ms. `hull_flood_probe` 12, `boat_probe` 9. What is left of the step is the holes' script:
a depth asked a hole cell (`BrickWave.sample_heights`, one point a call) and the walk of the
wet cells.

## 7. Floating, listing, sinking

- The ship is already one rigid body. Buoyancy adds a force at **sample points per section**
  (or per few metres of keel), each from the wave height there (one batched `sample_heights`
  call per ship per tick, Water.md 7).
- **What floats it** at a sample point: the submerged volume of its column of the hull -- bricks
  plus `INSIDE` air cells that are dry -- times water density. Flooded cells add their water's
  weight instead.
- So the ship **lists toward the flooded side**, settles lower as compartments fill, and sinks
  when the dry air left cannot hold its mass (`get_chunk_mass` for the bricks, plus water).
- A section that breaks off (Space.md 3.2) takes its own cells and compartments with it and floats
  or sinks on its own.
- **A boat is needed first.** Today's generated ship is a spaceship parked on land. A boat hull
  (open deck, keel, a hold) is a `ShipBuild` variant, or built in the workshop by hand.

**Gate:** a boat floats level at its designed waterline; flooding one side lists it that way;
flooding enough sinks it; patching and pumping out lets it rise.

### 7.1 Built (2026-11-05, step 7): a boat that floats, crew aboard

* **`BoatBuild.make(seed, length, beam)`** (scripts/hulls/boat_build.gd), 40 x 14 studs by
  default:
  * a keel of two plate layers crossed a stud, so every plate clicks to the next;
  * brick sides round a tapered bow (its last 12 studs) and a square stern;
  * a closed deck of two plate layers over a sealed hold, and a bulwark.
  It returns what `ShipBuild.make` does, so `SpaceStation._prepare_generated` lays a
  `kind = "boat"` as it lays a ship: bricks, `HullAir` (the hold is one INSIDE room, 3,564
  cells), bands and ghost.
* **`Boat`** (scripts/hulls/boat.gd) extends `SpaceStation`; `Boat.launch(parent, seed, at,
  ghosts)` makes one. It has no Jolt body: it integrates its own rigid motion each physics
  tick.
  * **Mass:** its solid cells at `HULL_DENSITY` 350 kg/m³ (hollow ABS), at their centre,
    with their inertia.
  * **Lift:** each 2 x 2 stud column under the keel is lifted by the part of its envelope
    (bricks plus dry INSIDE air) below the surface there. The surface comes from one batched
    `BrickWave.sample_heights` a tick, and is pushed up at the column's submerged middle.
  * **Drag:** a wet column's share of the mass is damped at `DRAG`, and the turning at
    `ANG_DRAG`.
  * It is always `riding` afloat, so its bricks' collision is its ghost.
  * On the ghost, up is the world's up turned into its frame (`ghost_up`), so the crew feel
    it roll.
* **Gate: `tools/probes/boat_probe.gd`, 4 ok.**
  * 1,012 bricks, 18,344 kg, hull envelope 113.5 m³.
  * Dropped onto a calm sea: after 20 s it is level within 0.03°, at 0.002 m/s, its keel
    0.310 m under for a predicted 0.307 m.
  * A pawn on deck boards its ghost.
  * 12 s of swell: it rolls and pitches up to 13.5° and stays afloat, the crew on its deck
    every frame.
* **Found:** `BrickWave.sample_heights` returns NaN at a wave gain of exactly 0. This is in
  the terrain and water area's C++. The boat treats NaN as the calm sea.
* **Not yet:**
  * ~~No boat in a scene you can play~~: §7.2.
  * ~~No flooding~~ (step 9, §5.1).
  * **No outside collision boxes that move with the swell** for other things to hit; only
    its shell boxes.

### 7.2 Built (2026-11-07): a boat you can play

* **`Harbour`** (scripts/hulls/harbour.gd): the city opens one in normal play when it has a
  sea (terrain mode: `--terrain`, or the terrain ground option). It moors a boat off the
  nearest shore to the start: the nearest point within 1.5 km with 3 m of water under the
  middle and the four corners of an 18 m footprint, the boat lying along the shore.
* It owns the boat's ghost space (`GhostHulls`) and, each physics tick, runs these:
  * the player's crossing (`GhostHulls.tick`): swim or jump onto it and you walk its deck as
    it rolls, with your view on the real boat (`PlayerController._to_view`);
  * every AI soldier's crossing too;
  * loose things on its deck (§7b.4);
  * the sea cut out of its hull (`HullMasks.update`).
* **Shooting:** the boat is in `ShipRays.ships`, so every gun's ray and the AI's sight lines
  find its bricks in its ghost (§7b.2).
* **Leaving and sinking:** off the pawn (the free camera, a vehicle), the player is taken off
  the ghost. Sunk 6 m under and nobody aboard for 12 s, a new boat is launched at the berth.
* Gate: `city.tscn -- --terrain --harbour` (windowed), 6 ok:
  * a berth found and a boat launched, 0.05 m drift at its berth;
  * a player stood over the deck is aboard its ghost after 1 tick;
  * 3 s riding, feet on the deck (0.00 m off), the view on the real boat;
  * off the pawn, off the ghost.
  * Shots: `hull_harbour_shore`, `hull_harbour_aboard`.

**In the mine world too (2026-12-31):** `MineBoats`, with a helm and rock it stops at
(Docs/WorldDesigner.md 10).

### 7.3 Built (2026-11-11): bulkheads, and a full room holds no more than it has cells

* **Bulkheads** (`BoatBuild.BULKHEADS` 3): walls across the hold, keel to deck, no door. The
  hold was one room, so any hole flooded all of it. Now it is 4 stretches (seed 1: 972, 972,
  954 and 360 cells), each a room of its own to `HullAir`. `meta.boat.bulkheads` has their rows.
  * One hole: its stretch fills (16 t), the boat lists 1.4 degrees while it fills, then lies
    nearly level (the water is level across the beam) and floats, its deck 0.89 m over.
  * A hole in every stretch: it sinks (53 t aboard).
  * A blast near a bulkhead takes its bricks too: two stretches flood (33 t, 11.6 degrees,
    the deck 0.06 m over).
* **Found and fixed: a room held many times its cells.** A hole's head lets the cells beside
  it stand over full (1 plus its depth in cells), and the up rule lifts that to the outside
  level. A room full to its ceiling has nowhere to lift it, so every cell crept up to the
  head: a sunk boat took in 27,671 cells of water for about 3,000 cells of hold, and patched,
  its pumps (300 cells/s for 40 s) left 39.9 t aboard. `HullWater._holes` now lets a room take
  no more than its cells (a pocket's room, as before, when its air is trapped). The rooms'
  water is summed in one walk of the wet cells, and only when a room has a hole.
* Gates: `boat_probe` 9 (+1 "holds": one of four stretches wet, afloat; "lists" now reads the
  worst list while the stretch fills; "sinks" holes every stretch; pumped out, 0 kg left).
  `hull_flood_probe` 10. `city.tscn -- --terrain --boat` 3 ok (peak 94 C, not held back; other
  chats' runs were going).

### 7.4 Built (2026-11-14): a boat breaks in two, and the part that leaves floats or sinks

**Found:** a boat cut clean across (732 and 234 bricks, not a stud between them) stayed one
rigid boat. Its solve was a building's: what does not reach the *foundation level* falls, and
every keel plate is at that level, so each half was "grounded" by its own keel.

* **Afloat nothing is its ground** (`SpaceStation.floats_free`, true for a `Boat`): its
  largest joined part is the hull (`BrickWorld.get_components`) and every other part leaves.
  20 bricks or fewer as crumbs, more as a piece, as before.
* **The part that leaves is a `HullPiece`** (scripts/hulls/hull_piece.gd; `Boat._on_piece`
  takes its own `drifted`, which nothing took before: a boat's pieces were simply gone).
  Its mesh, and its own float: its bricks and the air it still shuts in, found on its own
  grid. With a whole stretch of hold in it, it floats (the bow of seed 1: 248 bricks, keeps
  out 10.6 m3 for 4,718 kg). Open, it is a little heavier than water and goes down. Gone 8 m
  under. One afloat is kept as long as the player is near: gone 800 m from the camera
  (`FAR`), and past 16 pieces (`CAP`, all boats together) the farthest from the player fades
  (of equals, the oldest). `boat_break_probe` "cap".
* **`HullFloat`** (scripts/hulls/hull_float.gd): the boat's sums, moved out of `Boat` so a
  piece uses the same ones (measure, forces, integrate). The boat floats exactly as it did
  (`boat_probe`'s numbers unchanged).
* **The boat's air is worked out again** (`HullAir.rebuild`, 7 ms) instead of
  `blocks_removed` for the bricks that left: no list of freed cells says which *air* went
  with them. Its holes and doors stand as walls to the fill, so a holed room is still a room
  with its holes; the hold that left and a stretch cut open are the sea's. Water in a cell
  that is no room's any more is gone (`HullWater.grid_rebuilt`). Then `Boat._measure` again:
  mass 20,180 to 13,542 kg, and it floats on its two whole stretches, the deck 1.19 m over.
  Laid back with the restore tool, it is measured again half a second after.
* **Found and fixed: the boat's bow had columns clicked to nothing.** Where the rim tapers,
  a cell had a 1x1 plate in both keel layers and both deck layers: 8 bricks in a stack (two
  keel plates, three side bricks, two deck plates, the bulwark), joined to nothing beside
  them. Six of them and two single bricks, held only by the keel being "ground". `BoatBuild`
  now lays what the 2x2s leave in 1x2 plates, along its length in one layer and across in
  the next: 1,012 bricks, one joined part.
* **Found and fixed: a column with a gap in it kept no water out past the gap.** A column's
  height was its cells' count, so one of keel and deck with the sea between was "sunk" at
  its keel's top. Never seen on a whole boat (no gaps); an open piece fell like a stone.
  Its envelope is now from its lowest cell to its highest.
* Gates: `tools/probes/boat_break_probe.gd` 7 (built as one part; parts; air; the boat floats
  on; the bow floats; an open stern end sinks and is gone; the cap). `boat_probe` 9, `hull_flood_probe`
  12, `hull_air_probe` 13, `ship_vent_probe` 11, `ghost_hull_probe` 18, `repair_probe` 13.
  Windowed: `--terrain --harbour` 6 ok, `--terrain --boat` 3 ok (peak 91 C, not held back).
* **Not yet:**
  * A piece has no collision and takes no hits; nobody stands on it. Crew on the part that
    leaves lose their floor (its ghost bricks are switched off) and fall in the sea.
  * A piece does not flood: the air it shuts in is its for good.
  * A piece turned far over floats wrongly: its columns stand along its own up.
  * The sea is not cut out of a piece's air (`HullMasks` knows hulls only).
  * ~~Spaceships and stations still part at their joints and their keel's level~~: 7.5.
* **Seen, not from this:** the harbour pass exits with 139 (a crash at quit) after `6 ok`,
  with and without this change.

### 7.5 Built (2026-11-17): the air's fills in C++; a ship in flight breaks in two

* **The fills in C++** (`HullFlow.air_regrid`, `HullFlow.air_fill`): the grid from the
  bricks, then the outside's fill and the rooms' labels, which `HullAir.bake`, `rebuild` and
  a `HullPiece` all ran in script. A ship's bake 250 to 11 ms (73,232 cells of air, 57
  rooms, the same as before); a boat's under 1 ms.
* **A station in orbit and a ship in flight float free** (`floats_free`: a generated
  station, a `SpaceShip` not `landed`). Cut clean across mid-section, its joints whole and
  both halves on its keel's level, the part not joined to its largest now leaves (it stayed
  on before). A ship's own part, though, is not all its bricks: a generated ship is ~570
  joined parts, the largest 16,000 bricks, the next 27 -- its furniture and fittings stand on
  tiled floors and hang from ceilings unclicked. So a part leaves this way only past
  `part_min` (200 bricks); smaller ones keep the keel's rule. A boat's `part_min` is 0.
* **Its joints first:** sections cut off at their joints leave whole as one piece, as
  before; then the rule above on what is left. With the bridge's section gone (a smaller part
  that left), the section with the most bricks left holds the rest.
* A ship's air follows the part that left as a hit's (`blocks_removed`: the rooms it opened
  vent, with their rush toward the hole). A boat's is worked out again (`rebuild`).
* Gates: `ship_build_probe` "cut" (seed 7, after its bulkhead: 519 bricks cut 12 studs from
  its aft end, 1,943 aft of it, 1,798 drift off; old rule: none), `station_sections_probe`
  "joined" (a station is one part: 5,746 bricks, 0.4 ms). Everything else as in 7.4.
* **Not yet:** a cut-off half's furniture (on its tiles, unclicked) stays with the ship, in
  space where the half was: 145 of 1,943 bricks in the gate. It needs "resting on" as well
  as "clicked to" in the parts (C++).

## 7b. Walking inside a moving hull: the ghost hull

From Sink My Bricks' "Ghost ships" short (Reference/brick-games.md 1.1). **This changes the plan.**

**The problem we already have.** A ship that moves puts its brick collision away and keeps only a
shell box (`SpaceStation.ride`: "their collision (world-placed, it would stay behind) put
away"), and a floating-origin shift rebuilds the collision (`on_origin_shift`). So nobody can walk
the decks of a ship while it moves, and a rocking boat would have to rebuild or move thousands of
brick shapes every tick. Walking on a moving platform also jitters as small errors pile up, and an
AI walk map baked for the ship goes stale the moment it moves.

**Their answer.** Every ship has a **ghost double**: a copy of its collision that never moves. A
character who boards is moved onto the ghost, walks there on still ground, and is **drawn** on the
real ship at the same ship-local position: `real = ship.global_transform * ghost_local`. Their
characters have ghosts too. Collision and walk maps are built once and never touched; movement is
jitter-free because the ground really is still.

**Ours:**
- The ghost is the hull's `BuildingCollision` in its **own physics space**
  (`PhysicsServer3D.space_create`), at the identity transform -- not "far across the map" as they
  do it (that needs room in the world and fights our floating origin). Built once at promotion;
  never rebuilt when the ship moves or the origin shifts; edited only by damage and repair, as a
  standing building's bands are.
- A pawn aboard has its body moved into the ghost space; its node is drawn at
  `ship.global_transform * ghost_local` each frame, and the camera follows the drawn one. The
  ship's motion reaches it as a felt force only where wanted (a lurch when the ship is hit, a lean
  in a hard turn), not by moving the floor under it.
- **AI walk map baked once** in ship space (§10's crew, boarding parties).
- **The air grid (§2) and the flooding (§5) live in the same frame**, so water, air and the people
  wading through it share one still coordinate system. Water drawn inside (§8) is drawn at the
  real ship; its "down" is the real ship's tilt (§5).
- The **real** ship keeps its outside collision on its moving rigid body (shell box or a few boxes
  per section, Space.md 3.2) for everything outside: cannonballs, other ships, the sea, debris.
- **Crossing over** is the new work: boarding and getting off (move the body between spaces,
  carry velocity, as the STA frame handoff does); falling overboard through a hole; shots fired
  aboard (ray in the ghost space; a ray that leaves the hull through a gap continues in the world);
  shots from outside that enter through a hole (hit the real hull, then continue in the ghost);
  loose bricks broken off inside (they belong to the ghost until they leave the hull).
- Network: a pawn aboard sends ship-local positions -- small numbers, nothing to correct as the
  ship moves.

**Travel: planet, space, another planet.** Today every frame change rebases each top-level node
(`PlanetSystem`: `m * transform`, velocities turned) and a sleeping planet reparents what stands on
it. With the ghost only the **ship** is handed over: riders live in ship-local coordinates and are
drawn from the ship's transform, so reparenting the ship any number of times moves nothing in the
ghost. Origin shifts never touch it. Getting off is a pawn's only handoff, into whatever world the
ship is in then (ship velocity + its deck velocity turned into the world); docking with another
ship is the same handoff, ghost to ghost.
- **One shared ghost space** for all ships, each ship's ghost in its own slot ~10 km from the
  next -- not a Jolt space per ship (each reserves its own memory, and two independent spaces are
  untested, Planets.md). Per-ship spaces only if a test shows them cheap.
- **Owned by something that lasts** (the system / an autoload), never by one planet's `World3D`,
  so it survives a scene unloading.
- **Gravity aboard is per ship, ship-local:** artificial gravity in flight; parked or low over a
  planet, the planet's radial pull turned into the ship's frame each tick. Pawns apply their own
  gravity already; loose bricks in the ghost need it per body (the space's one gravity cannot be
  everyone's).
- **A ship parked on a planet that goes to sleep:** reparented as now, its ghost slot switched off,
  its crew asleep with it; woken with the planet.

**Gate:** `ghost_hull_probe` (headless): a pawn walks the deck of a rocking, turning ship for 60 s
-- no drift relative to the deck, collision built once, no rebuild on an origin shift; boarding and
getting off keep its velocity; a shot fired aboard hits the wall it was aimed at; the ship flown planet -> space -> a second planet with a pawn walking the whole way: no drift, the
ghost never rebuilt, the pawn's world velocity right when it steps off; a parked ship's crew
sleeps and wakes with its planet.

### 7b.1 Built (2026-11-04): the ghost hull, first cut

* **`GhostHulls`** (scripts/space/ghost_hulls.gd) is one physics space of its own
  (`space_create`). Each generated ship gets a slot 2 km from the next along X, near the
  space's origin so floats keep millimetres. Owned by the `PlanetSystem`: it lasts through a
  planet's sleep and is freed with the system. Jolt runs the two spaces side by side with no
  trouble.
* **A ship's ghost**: `SpaceStation.ghost`, a `BuildingCollision` of its bricks in the
  ghost space at `ghost_slot * frame`.
  * Built once, when its bricks are first in. Hits disable bricks in it and repairs enable
    them, as in its world collision.
  * Never touched by `ride`, `unride`, an origin shift or a reparent. It is freed only on
    `deactivate` or when the ship itself is deleted; `_exit_tree` no longer frees it, since a
    reparent leaves the tree.
  * `ghost_to_real()` maps ghost points to the world, `ghost_up()` is up on its decks,
    `deck_velocity(g)` is a deck point's world velocity over the last frame, and
    `ghost_holds(g)` says whether a ghost point is inside the ship's box.
* **Crossing**: `GhostHulls.board(body, ship)` and `get_off(body, ship, world_space)` move a
  character's body between the spaces. Same place on the ship; velocity is the deck's plus
  its own, turned into the right frame. Boarding marks the body `ghosted`, so
  `PlanetFrame.recentre` and `PlanetSystem._travel` leave it alone: only its ship travels.
* **The pawn aboard**:
  * `Pawn.ghost` holds its ship. Its up is the ship's deck up, held for the whole move by
    the new `Gravity.pin_up`, since no field or planet can say where down is at ghost points.
    With the ship's generator off, it floats.
  * `PawnMoves`' rays and shape tests ask the space the body is in.
  * `PlayerController` draws the camera, and its look frame, through the ship's
    `ghost_to_real`.
  * `PlanetScene._ghost_tick` boards the pawn when it stands in a riding ship. It gets off
    when the ship stops riding (at rest, its bricks' collision back), or when the pawn
    leaves the ship's box (out through a hole).
  * The terrain streaming viewer goes to the camera while aboard, so the ground streams round
    the real ship. `_anchor()` uses the real place.
* **In play**: standing up from the seat over a world no longer stops the ship dead. It
  glides to rest under you, at the unpiloted ship's own braking of about 40-50 m/s², its
  bricks drawn and riding the whole way. Its collision comes back in the world once it is
  slower than `PlanetSystem.COAST_STILL` (0.3 m/s), and you step off the ghost onto it.
* **Gates**:
  * `tools/probes/ghost_hull_probe.gd`, 10 checks. Its ghost is built once in its own space. A body
    boards at the same place. 6 s of rocking, turning and 300 m/s flight: drift 0.0000 m,
    drawn on the real ship 0.0000 m off. It walks the distance it walked. A ray aboard meets
    a real wall. A hole and its repair show in the ghost. A reparent and an origin shift
    never rebuild the ghost. Getting off keeps the velocity.
  * The planet `--gate=hull` adds 2 checks (18 ok). Up from the seat at 66 m/s: on the
    ghost, 0.000 m along the deck while the ship went 17 m. At rest: off the ghost onto the
    solid bricks.
### 7b.2 Built (2026-11-05): the crossings

* **`ShipRays.cast(space, query)`** stands in for `intersect_ray` on every gun ray
  (`GunController`, 6 sites) and the AI's sight lines (`Soldier`, its shelter test,
  `Callouts`).
  * Where a ray crosses a riding ship's box (`SpaceStation.box_span`), that stretch is traced
    in the ship's ghost. Its shell box is never hit.
  * It meets the wall it was aimed at: the ship's shell body as the collider, so
    `_structure_hit` routes it to `damage`. Or it meets a crew member standing there: their
    body. Or it goes on through a hole.
  * The result is the nearest hit along the ray, in world terms.
  * This one change covers shots fired aboard, shots and looks from outside coming in
    through a hole, and walls hiding the crew.
* **Hits and repairs while riding** (the ghost is its collision then). `damage`,
  `restorable` and `restore` are refused only for a riding ship with no ghost. `_damage_step`
  runs while riding, with the world collision absent. The restore tool aims through
  `ShipRays`.
* **Enemies aim at the crew where they really are.** `Pawn.feet()` and `chest()` are world
  positions, through `Pawn.to_world()`. The pawn's own movement uses `feet_here()`, its
  body's frame.
* **Loose bricks inside**: in a riding ship, a group that comes loose with no outside air
  beside it (`_inside_hull`) is thrown as crumbs. Those ride with the ship, in its frame,
  instead of drifting out through the wall as a piece.
* **The ghost lasts the ship's life.** `deactivate` keeps it, and `activate` points it at
  the new chunk (the same block ids, from the same template).
  * **Asleep:** a planet going to sleep switches its parked ships' ghosts off
    (`ghost_switch`: the bodies leave the space), and whoever walks one sleeps with it.
    Both come back on wake.
  * **Docked:** `_ghost_tick` boards from one ship's ghost straight onto another's
    (ghost to ghost).
* **Gate**: `ghost_hull_probe`, 15 checks:
  * 60 s on the deck of a ship rocking, turning and flying (it went 18 km): drift 0.0000 m.
  * Shot aboard: the wall it was aimed at, as structure.
  * A wall hides the crew; hit in flight, the hole is in the ghost too; a shot from
    outside through it meets the crew.
  * Repair in flight.
  * Inside versus hull bricks.
  * Three frames of travel with the origin recentred each time: the ghost never rebuilt,
    the body 1.4 mm from its place on the ship.
  * Asleep and awake; docked ghost to ghost; getting off.
* **Other gates:** planet `--gate=hull` 18 ok, `--gate=seat` 17 ok. Gravity 13, moves 39,
  pawn 7, repair 7, vent 10, air 13, AI moves 7, soldier 8, callouts 9.
### 7b.3 Built (2026-11-05): carried by what it stands on

**The rule (the user's, 2026-11-05):** whatever touches a vehicle, a planet or a station
becomes its child until it touches something else or moves far enough away. It is carried
by it and drawn with it, and never left behind by the frame it stands in.

Where it holds now:

| What | How it is carried |
|---|---|
| The player, and every other pawn (AI soldiers, crew) | On a riding ship's ghost (`GhostHulls.tick`, the same crossing for all; `PlanetSystem._crew_tick` for every pawn but the player's). An AI's world-frame move is turned into the ghost's (`Pawn._physics_process`). A gun held on a ghost fires from the real ship (`GunController._aim_xf`). |
| Doors | Children of the ship in its frame (`BuildDoors.follow_parent`, `local_frame`), with a twin box in its ghost (`ghost_space`, `ghost_frame`) swung with the leaf. They open for crew on the ghost (`figures`: `SpaceStation._crew_points`). **The bug fixed:** the leaves were placed in the world from the chunk's transform, which a parked or flown ship does not keep up, so they did not turn with the ship. |
| Ladders | Children of its bricks' node already. Climbing now works on the ghost: the pawn takes the ladder's transform into its body's frame (`PawnMoves._ladder_xf`). |
| Crumbs | In its frame (its `PlanetCrumbs`). |
| Riders on drifting pieces | `drift_riders`, as before. |
| Everything on a planet when it sleeps | Reparented onto it (`PlanetSystem._sleep`), as before. A ship the player is still aboard is never put to sleep when the frame moves on (`_switch`). |

### 7b.4 Built (2026-11-07): loose things on a flown deck

`ShipCargo` (scripts/space/ship_cargo.gd), ticked by `PlanetSystem._crew_tick` and the
`Harbour`. A dropped gun (`gun_pickups`), or any `RigidBody3D` in group `ship_cargo`, inside a
riding ship's box is taken into its ghost, as a pawn is:
* its body is moved to the ghost space, with its velocity less the deck's;
* the ship's down pulls it (one g, none where the ship has no field);
* its visuals are made top-level and drawn at `ghost_to_real` each tick.

It gets off when it leaves the ghost (through a hole, or when the ship is at rest), back in
the world at the real place with the deck's velocity. A player aboard reaches it, since both
are in the ghost's coordinates. Gate: `ghost_hull_probe` 18 (+2). A crate dropped on the
flying deck falls 0.85 m onto it, rests, and is drawn 0.0000 m off the real ship. Taken off,
it is in the world where it was drawn.

*Before 7b.4:* loose rigid things on a flown ship's deck (dropped loot, small
debris pieces as bodies) were not under the rule. They would need a body in the ghost with their ship's gravity of
their own. They are the next case if it matters in play.

**The autopilot (`SpaceShip.autopilot`, `auto_target`).**
* In the seat, **H** turns it on for the planet the nose points at most nearly. Press H
  again, or a pilot taking the seat, turns it off.
* With nobody at the controls it flies there at cruise: up and away from the world it
  leaves first, turned at the pilot's TURN rate. It lets go `AUTO_ARRIVE` (400 m) over its
  target and glides to rest.
* So the crew walks its decks the whole way: planet shell, space (the ship as the frame),
  the other planet's shell. A riding ship with the autopilot on keeps riding
  (`_ship_bricks`).
* **Gate:** planet `--gate=autopilot`, the hull gate and then the flight, 21 ok. Proto to
  proto c in 24 s, top speed 20.7 km/s, through space, the pawn aboard every one of 1,385
  frames; at rest over it, on its bricks.

**Gates:**
* `ghost_hull_probe`: 16 ok. New: an AI pawn on the ghost, moving along its world-frame
  move (0.95 along it), aimed at in the world.
* The hull gate's new door check: 40 doors where its frame says, worst 0.000 m off, 40
  ghost twins.
* Pawn 7, moves 39, gravity 13, repair 7, callouts 9, soldier 8. The soldier probe's AI
  budget check is flaky with the machine busy: 2.0 / 2.5 / 18.8 ms worst over 3 runs, mean
  0.18 ms each time.

## 8. Water drawn inside

The same drawing as pools (`water_pools.gd`, `water_pool.gdshader`), in the ship's frame and
parented to it: a top per column at its level, stepped by plate so it reads as bricks, sides only
toward dry cells, foam in the direction of flow. Re-meshed at 20 Hz, only where the level moved.
A waterfall sheet where water drops down a stairwell or through a hole in a deck.

## 9. Repair: two front ends, one core

The core is the same either way, and it is mostly free because **every structure is its recipe**:
what is missing is "the recipe minus what is there".

**Core: `restore(structure, cells)`**
- For each requested cell the recipe holds a brick for and the world does not: lay it back (the
  same `BrickWorld` add a promotion uses), re-run the attachment check and the structural solve
  for the band, and take breach cells off the list (§3).
- A restore is a **command**, like damage: deterministic, ordered, recorded, so it networks.
- What it costs (bricks carried, energy, ammo) is a design value, the same for both front ends.

**Front end A: brick by brick.** A combat quick-place from the build tools: the missing bricks of
the structure you look at show as ghosts of the original; click places one (it costs one). Slow,
precise, satisfying for a crew under fire. Needs the build tools' ghost and snapping, which exist.

**Front end B: the restore tool (Red Faction: Armageddon's Reconstructor).** Point at a damaged
area and hold: missing bricks within a radius come back, **nearest the hole's edge first** so a
breach seals quickly, a few per tick. Optionally **pulls the structure's own debris back** --
loose pieces near the hole that came from it fly back and are consumed as the bricks reappear
(pieces are named by what they hold, Multiplayer.md, so we know where they came from).

**Recommendation:** build the core and front end B first (one gun-like tool, easy to play,
useful on buildings too); front end A after, as an option on the same core. Undecided -- the user
picks.

**Gate:** `repair_probe` (headless) -- a shot hull is restored to the recipe exactly; a restored
breach seals its compartment; a restore inside a falling piece is refused; the same commands in
the same order give the same result twice.

### 9.1 Built (2026-11-04): the core and the restore tool

* **C++ `BrickWorld.revive_blocks(chunk, ids)`.** It brings a block back in its own cells:
  destroyed, or `detached` (gone on a piece). A dead block still holds its cells, so nothing
  can have been laid there. It comes back as a new brick: hp 255, and its joint damage
  (`support_broken`, `bottom_broken`, `strained`, `held`) cleared. **Ids stay**, so the
  damage record, the collision shape map and HullAir's block map all hold. Removed (edited
  away), decorative and band-chunk absent blocks are left alone. Its faces are still in the
  bake (dead blocks keep their slots), so the next index patch draws it. A chunk baked
  without its dead (§11 E2, `bake_skips_dead`) is baked again.
* **`DamageLog.Kind.RESTORE`**: `blocks` as ids, as BURN's are, because which bricks a
  restore reaches is the host's choice. `StructureReplayer` applies it like the other
  building kinds.
* **`SpaceStation.restorable(point, radius)`** lists the lost bricks within `radius`. The
  rim comes first: bricks beside one that is still there, nearest the point first. So a hole
  closes from its edge inward and a breach seals soonest.
* **`SpaceStation.restore(ids, point, radius)`** records the command and applies it. Then
  the air takes the bricks back (`HullAir.blocks_added`: the breach seals, the supply
  refills), the collision bands are rebuilt at the next flush (`BuildingCollision.enable`),
  and the bands are redrawn.
* **Refused while the ship `riding`** (flown over a world). A hit is refused then too: its
  bricks' collision is put away. Working on a hull in flight comes with the ghost hull
  (step 6).
* **`RestoreTool`** (front end B): hold `restore` (the **middle mouse button**; every letter
  key was taken, rebindable in Options > Controls) on a ship's or station's hull. The lost
  bricks within RADIUS 2.5 m of where you point (RANGE 6 m along the view) come back, RATE
  8 a second, rim first. Wired in `PlanetScene._restore_tick`.
* **Since settled:** what a brick costs, and the HUD and effects (the pouch, the pop and
  snap: 9.3); front end A (step 10, 9.2) uses the same `restore`.
* **Still open:** bricks that left on a piece come back as new ones. The drifting piece
  stays as debris. Pulling the debris back in (§9 B, optional) is not built.
* **Gate: `tools/probes/repair_probe.gd`, 7 checks:** the shot, the rim first, the tool's rate,
  refused while riding, every brick exactly as built (part, colour, full hp, same id), the
  breach sealed and filling, and the replay. The ship's commands replayed on a fresh ship
  give the same bricks after the shot and at the end.

### 9.2 Built (2026-11-06, step 10): brick by brick

* **One button, both front ends** (`RestoreTool`, "restore", the middle mouse button): a
  **tap** (released before HOLD 0.25 s) lays one brick; **held** past HOLD it is the
  restore tool of 9.1, streaming RATE a second.
* **The ghost**: aimed at a damaged ship or station, the brick a tap would lay is drawn as a
  translucent box on its own cells (`aimed`, `show_ghost`, looked for every 0.1 s, its box
  following a flying hull every frame). Hidden while the tool streams.
* **Which brick**: of the lost bricks within PICK 1 m of the view's ray (never past what the
  ray meets), only ones **beside a brick still there** (`rim_of`: a brick laid against
  nothing could not be placed by hand), the nearest along the ray, then nearest to it
  (score: along + 2 x off). Along the ray, not round the point it meets: aimed into a hole
  the ray goes on through it, and the hole's own bricks are the ones wanted. The held tool
  now gathers round that brick too (before, aimed into an outer hull's hole it gathered
  round a point up to 6 m beyond it and found nothing).
* **Cost**: a tap costs one of `cost`, as the held tool's bricks do (still -1, no limit).
* A tap is the same RESTORE command (one id), so it records and replays.
* **Gates:** `repair_probe` 10 (+3: the ghost is a rim brick on its own cells; a tap lays it
  and only on release; nothing with cost 0). `--gate=hull`: inside the parked ship a wall is
  shot, the ghost shows, a tap lays that brick, held the rest come back (shots
  `hull_gate_patch`, `hull_gate_patched`).

### 9.3 Built (2026-11-06): the ghost as the brick, the snap, the pouch

* **The ghost is the brick itself** (`RestoreTool.shape_of`): its part and colour from the
  recipe, meshed once per part, colour and material in a scratch world (bevelled as the near
  tier is, studs as a MultiMesh), see-through, lifted toward pale blue and gently pulsing.
  `place_of` puts it where the brick goes.
* **Placing** (`RepairFx`): each brick laid pops in (a copy of it 1.25 times its size,
  shrinking onto it and fading in 0.2 s) with a **procedural plastic snap** (a 4 ms click of
  noise and two short high tones, three variants, pitch varied), at the brick, 3D. At most
  three pops a tick, so the held tool's stream is not a wall of them.
* **The brick limit (a guess, the user asked for one):** a **pouch of 120 bricks**
  (`RestoreTool.POUCH`; a tap and the held tool both take from it). **Aboard a ship or
  station** it fills again from the hull's stores, **4 a second**, once the tool has been
  idle 2 s. So a crew mends a few holes in a fight from what it carries and tops up between
  fights. HUD: `BRICKS n / 120` at the bottom middle while there is something to mend in
  view or the pouch is not full (red at 0). Easy to change: two constants.
* Gates: `repair_probe` 13 (+3: the ghost's shape where the brick goes, the pouch, the
  snap); `--gate=hull`'s tap now checks one from the pouch and a snap (shot `hull_gate_pop`).

## 10. Health, limbs, respawn (decisions)

- **Health: a health bar** (the user's choice). The Borderlands-style layers already exist
  (`HealthPool`: shield, armor, health).
- **Limbs on death:** when a brick figure dies it comes apart at its joints -- arms, legs, head,
  torso as loose pieces through the debris system, capped like any other. Cosmetic; no gameplay.
  For mechs, a destroyed arm drops its weapon (optional, later).
- **Respawn: undecided.** Options to choose from when it matters:
  1. at your ship / dropship / Titan while it still stands (Sink My Bricks' rule: lose it and
     respawns stop until you capture another);
  2. at fixed checkpoints;
  3. co-op revive by a teammate within a time, else respawn at 1 or 2.
- **Air in space:** a suit timer, then damage (decided 2026-11-09, built: §4.3).

---

## 11. Engine fixes from the research

From [Reference/brick-games.md](Reference/brick-games.md) §5. Each is measured before it is done.
Timing runs need the editor closed (CLAUDE.md).

| # | Fix | Size | Measure first |
|---|---|---|---|
| E1 | **Debug views**: band bounds, collision per band, centre of mass of loose pieces, bodies that never sleep, live counts against the caps -- one toggle | small | -- |
| E2 | **Batch loose pieces' drawing**: pieces sharing a mesh draw from one `MultiMesh` written once a frame, instead of a `MeshInstance3D` each (`IslandManager`) | small-medium | render and CPU time with the caps full (80/24/96 pieces) |
| E3 | **Reserve memory before the first hit**: size a building's C++ brick arrays from its recipe when it promotes, so laying bricks never grows them | medium | the first-hit tick, before and after |
| E4 | **Band collision rebuilds less**: smaller bands near damage, or rebuild only the touched part of a band's compound | medium-large | is a band rebuild still in the worst tick of a collapse? |
| E5 | **Nearest-first ray order** in our own C++ brick ray tests | small | ray test counts |
| E6 | **Batched, threaded buoyancy** for all floating things (§7 uses it) | small | -- |

**E2 measured (2026-11-04, `city.tscn -- --piececost`, editor closed, no other runs, but
under 1 GB of RAM free -- paging may add noise):** 6 towers blasted gave 24 large pieces
(0 small: the cap was not reached). Each piece has its own mesh (24 distinct), so a
`MultiMesh` has nothing to share. Drawn vs hidden, averaged over 180 frames:

| | render CPU | GPU | draw calls |
|---|---|---|---|
| drawn | 0.870 ms | 11.20 ms | 752 |
| hidden | 0.795 ms | 6.82 ms | 615 |
| **the pieces** | **0.07 ms** | **4.36 ms** | **137** |

The cost is GPU work, not draw calls or CPU. Batching (E2 as written) would not help, so it
is not done.

**What the triangles are (same day, the pass now breaks them down per piece):**

* **91% of the 856k were dead slots.** A loose piece keeps the face bake of the building it
  came from: every face of every brick it was ever part of, the dead patched to (0,0,0) so
  a hit is an index patch and never an upload. One 398-brick piece carried a 121k-slot
  bake. Only 72k triangles were drawn, about 6 a brick.
* **Half of those 72k were 25 stair steps.** The spiral staircase's steps
  (`StaircaseRecipe.step_mesh`, archetypes 288-294) are 1,444 triangles each, against
  about 6 for a wall brick. That is the stair step's studs and curve. It belongs to the
  build-mode area: a lighter step is theirs to make.
* **Coarse stand-ins** of the same pieces: 17.7k triangles, GPU 0.7-1.1 ms against
  3.3-4.2 ms. Bringing the stand-in range (`ISLAND_MESH_RANGE`, 120 m) closer would be a
  visible change (no studs nearer than that), so it is a design call, not done.

**Done: settled pieces are baked again without their dead** (`IslandManager._compact_due`,
C++ `BrickWorld.set_chunk_bake_skips_dead`). A piece that has settled, is drawn as bricks
and has over twice as many slots as drawn triangles (and at least 6,000 slots) is baked
again on the bake thread from its live bricks only. Its old mesh draws until the new one is
up, and later hits patch it as before. In the pass, 13 of 24 pieces were baked again, and
the slots went from 856k to 129k with the same faces drawn. The GPU time barely moved
(dead slots are cheap to draw: 3.3 ms, within the noise). The gain is memory: the bake on
the CPU (224 bytes a face) and the vertex buffer in the GPU's memory, which on this machine
is the same RAM. That is about 80 MB for those 24 pieces. Gate:
`tools/probes/compact_bake_probe.gd`. A brick brought back alive in such a chunk has no faces to
patch in. Revive (§9, step 5) must bake the chunk again.

**E6 measured (2026-11-07, `--harbour` and `--boat` passes, windowed, no other runs):** one
boat afloat (128 columns) costs 0.30-0.84 ms a physics tick on average, worst 2.1 ms. The
waves are already sampled in one batched call per tick. It is the only thing that floats by
buoyancy; swimmers and the water collider read heights only. A worker thread would mean
forces a tick late (`WorkerThreadPool`, never waited on), which risks the float's stability
for under a millisecond. So it is not done. Do it, or move the column loop to C++, when a
scene floats several boats.

**E6 built (2026-11-09, the user's call):** a boat's forces are worked out on the
`WorkerThreadPool` (`Boat._forces`, from a snapshot: its transform, motion, the wave clock and
the water in each column, all read on the main thread). The job starts at the end of a tick
from where the boat now is, so the next tick takes exactly the forces `_float` would work out
then -- no tick late -- when it is done in time. Not done: the last forces again, never waited
on (`late_ticks`). Moved by anything else since (a launch, the floating origin): worked out on
the main thread that tick. `Boat.threaded` false runs it all on the main thread as before.
`boat_probe` 8 (+1): a snapshot worked out on a worker and here gives the same forces; 0 of 972
ticks late; the main thread's part 0.07 ms a tick, the job 0.66 ms.

**E3/E4 measured (2026-11-11, windowed, editor closed, no other Godot runs, 2.8 GB+
free, peak 92 C, never held back; main at 1abc869e).** Neither is called for, so neither is done.

* **E3, `city.tscn -- --storeys --big`.** The first hit on a 27,408-brick, 35-storey tower:
  promote 1.8 ms, worst frame 47.6 ms (tick 9, of which process 23.2 ms), 1,611 bricks
  laid (2 storeys), BrickWorld +8.9 MB. Over the run's 12 promotions (2.1 ms each), the worst
  was 8.8 ms: collision 4.7, sections + bake start 1.7, **bricks 1.4**. Reserving the
  brick arrays could at most save part of that 1.4 ms, so it would not change the first-hit frame.
  (The same run's gate had 2 FAILs in the storey give-way checks, "the part above leaves
  as one shell piece" and "off balance, the rest tips over". That is the storey-units area,
  not E3.)
* **E4, `city.tscn -- --stress --big --buildings=4`.** Worst script tick 25.9 ms (tick
  152): damage 20.4 (of which promote 1.5), spawn 1.8, **collision 0.4** (6 bands merged
  again). Across the run, bands were merged 1,470 times (156.9 ms in all, worst 1.0 ms). A
  band rebuild is not in the worst tick of a collapse. Whole run: mean 17.1 ms, worst 143 ms,
  2.1% of frames over 33.3 ms. Slow frames are idle process (28.2 of 48.4 ms mean) and
  one 260 ms draw, not collision. Worth a look by the destruction area: about 18 ms of
  that worst tick's `damage` is not in its parts (promote, rooms, hit, loose pieces,
  collision update).

E5 is not applicable: our C++ has no brick ray tests of its own (every ray goes through
Jolt; only the workshop's `sdf_form.cpp` casts one).

E4 is only done if E1 and the measurements show band rebuilds still matter. The full Brickadia
answer (one custom collision shape with an index inside) needs a Jolt shape Godot does not
expose -- out of scope unless E4's cheap steps are not enough.

---

## 12. Build order

Each step lands on `main` on its own, with its gate.

1. **E1 debug views.** Helps every step after.
2. **E2 measure, then batch** loose pieces' drawing if the numbers say so (editor closed).
   Measured: GPU triangles, not draw calls -- batching skipped. Settled pieces now drop
   their dead bricks' faces (§11).
3. **Air grid, compartments, breaches** (§2-§3) on the generated spaceship, headless.
   Gate: `hull_air_probe`.
4. **Venting** in space (§4): pressure, the pull toward the hole, a HUD warning.
5. **Repair core + restore tool** (§9 B). Gate: `repair_probe`. Breaches seal.
   Built 2026-11-04 (§9.1).
6. **The ghost hull** (§7b) on the generated spaceship: walk its decks while it flies.
   Gate: `ghost_hull_probe`. First cut built 2026-11-04 (§7b.1): walking, boarding,
   getting off, damage and repair in the ghost; shots aboard and AI built 2026-11-05 (§7b.2).
7. **A boat**, floating by buoyancy (§7) with no flooding yet, crew aboard on its ghost.
   Gate: floats level. Built 2026-11-05 (§7.1): `boat_probe`. Playable in the city since
   2026-11-07 (§7.2).
8. **The sea cut out of the hull** (§6), with the terrain and water area. Gate: the shot.
   Built 2026-11-06 (§6.1): every hull, the city's sea and a planet's.
9. **Flooding** (§5) + water drawn inside (§8) + listing and sinking (§7).
   Gates: `hull_flood_probe`, the boat lists and sinks. Built 2026-11-06 (§5.1, §8.1):
   every ship, spaceships too.
10. **Brick-by-brick patching** (§9 A) on the same core. *Built 2026-11-06, §9.2.*
11. **E3, E4, E5** as measurements call for them. E5 not applicable; E3/E4 measured
    2026-11-11 and not called for (§11). E6 built 2026-11-09 (§11).
12. **Respawn** (§10) when the user decides.

## 13. Open questions

- Repair front end: A, B or both (§9)? B is built (§9.1). What does a repair cost? Should the
  tool pull its debris back? Which key or slot is it on?
- Respawn rule (§10)?
- Low pressure: warn, hurt, or need a suit?
- Pumps and bailing: a module, a tool, or nothing?
- Do buildings get the air grid too (flooded basements, sealed bunkers)?
- Ships bigger than ~60 m: sparse grid blocks from the start, or when needed?
- Waves: keep the vertical-only sine sum, or take Sink My Bricks' inverted-displacement trick
  for choppier crests (Reference/brick-games.md 1.1)? The water area decides. Either way §5 and §7
  read heights only through `BrickWave.sample_heights`, so this plan does not change.
- The ghost hull (§7b): a pawn's body moved to another physics space while its node stays in the
  scene -- prototype first; if Godot fights it, fall back to their way (the ghost placed far off in
  the same world).
