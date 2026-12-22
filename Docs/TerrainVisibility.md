# Load and draw only the ground that can be seen (plan)

The user, 2026-12-09: plan how caves can load faster, or load less of them;
can we skip loading caves the player cannot see; what are the options so
caves and the surface only draw what is on screen.

Steps 1, 2 and 3 are built (sections 5 and 6). Section 4 is the proposed order. Mine world only
(`scenes/terrain_test.tscn`); the city and planets have their own paths.

## 1. What happens today

**Surface tiles build their caves whether anyone can see them or not.** A
surface tile's mask runs from `bound_p` (the top, overhangs included) down
to `low_p`: the column's surface less `cave_max_depth_m` (18 m) and 2 bricks
(terrain_biomes.cpp `column_base`). Every cave in those 18 m is carved,
meshed, given collider boxes and baked into the tile, under every tile
within the detail radius. Cost is linear in mask depth: ~0.55 ms, 170
triangles and 12 boxes a metre with the old caves (MineWorld.md 16); stage 2's
caves have ~70 % more wall (TerrainGen2.md 11: 17.8k cave boxes over 40
tiles against 10.1k, tiles 24-29 ms against 15-23). So most of a surface
tile's bake is caves the player standing on the grass never sees.

**The deep tier builds a whole box.** Once the eye is 30 plates (4.2 m)
under its column's surface (`TerrainDeep.UNDER_PLATES`), sections load in a
box round the eye: radius by the World view's Cave view distance, up/down by
its own setting. The user's view has Cave view distance 8: up to 17 x 17 x 9
= 2,601 sections at ~15 ms each (TerrainGen2.md 11), never timed at that size
(MineWorldNext.md item 3). Every section in the box is baked, whether its
caves join the one the player is in or are sealed in rock 60 m away.

**Drawing.**
- Godot frustum-culls per node by its box (AABB). A surface tile is one
  tall mesh, the grass and the caves under it together, so it is drawn
  whenever any part of it is on screen, caves included.
- **No occlusion culling in the mine world.** The planet scene turns it on
  (`planet_scene.gd`: `get_viewport().use_occlusion_culling = true`, with
  `OccluderInstance3D`s in `planet_buildings.gd`); the mine world does not.
  A hill does not hide the valley behind it, and the ground does not hide
  the caves under it.
- Cave faces are in the tile's "Surface" mesh. (This plan first said it
  casts into the sun's shadow map in a 2-tile ring; in the mine world it
  does not: `mine_world.gd` sets `shadow_radius = -1`, the ground never
  casts, because a brick top shadowing itself drew a grain over every lit
  surface, MineWorld.md 11. Found in step 3, section 6.)
- Already right: studs, scatter and detail layers by reach
  (`TerrainDeep.apply_reach`, MineWorld.md 24); colliders only near the eye;
  new ground bakes at low priority (26); unchanged surfaces not re-uploaded
  (25); behind faces only near (BrickOverlay.md 6b).

## 2. Can we skip caves the player cannot see? Yes.

Sight and light only pass through air. **Air the eye cannot reach through
air cannot be seen**, so any ground that touches only such air need not be
drawn, and need not even be built until that changes. This is how Minecraft
does it (its "cave culling": each 16x16x16 section records which of its six
faces are joined through its air; each frame a search goes out from the
camera's section, crossing only joined faces and only away from the camera,
and every section it does not reach is skipped). Mods such as Sodium build
on the same graph.

Two separate wins:
- **Build less** (bake time, memory, streaming): do not carve and mesh caves
  until they could be seen -- the player near an entrance, or underground in
  air joined to them.
- **Draw less** (GPU, draw calls, shadows): of what is built, hide what is
  off screen, behind the ground, or sealed from the eye's air.

"Seen" must be conservative: a wrong guess shows a hole or pops ground in.
Every option below errs toward drawing too much, and the cave darkness and
fog (MineWorld.md 18) hide the edges of what is loaded.

## 3. The options

### A. Build less

**A1. Shallow surface tiles; the deep tier takes the caves.** The biggest and
simplest. A surface tile's mask stops ~5 m under its lowest surface (enough
to see into an entrance and for the jagged surface), not 18 m; the deep
tier's line B (MineWorld.md 16) moves up with it, so every cave below that is
the deep tier's. Caves are one function of (x, y, z), so the seam rule
already holds.
- Gain: by the linear cost above, roughly half to two-thirds of a surface
  tile's bake, its boxes and triangles. To be measured (section 4 step 1).
- Risk: walking into an entrance, the deep tier would start loading only
  once the eye is 4.2 m under. **Prefetch**: a tile whose caves reach its
  surface (cave air joined to open air -- the bake already knows, from the
  sky light pass) is flagged "has an entrance"; when the player is within
  ~25 m of one, the deep sections under it load at low priority before they
  are needed. The depth trigger stays as the fallback.
- Digging straight down from the grass: the dig rebakes; the deep tier
  starts as the eye goes under. Same as today, 13 m sooner.

**A2. Underground, load the caves joined to the player's, not a box.**
- **Survey before bake**: for a section, evaluate only the generator (no
  meshing, no bricks, no colliders) to get (a) has it any air, (b) which of
  its 6 faces are joined through its air (15 bits, as Minecraft keeps).
  Cheap: one `biome_cell` per cell, ~1-2 ms against ~15 for the bake; or at
  half resolution for a first answer. Cached per section; an edit in it
  re-surveys.
- **Load by search**: from the eye's section, breadth-first through joined
  faces, within the Cave view distance; bake in that order. Sections not
  reached wait. Solid sections bake nothing.
- Gain: at Cave view distance 8 the box is 2,601 sections; the cave system
  the player is in is usually a small part of that. Also the order is right:
  what is joined and near comes first.
- Digging through a wall into a sealed cave: the edit re-surveys the
  section, the search reaches the new cave, it loads -- behind the dark
  (it was never lit) and the dig's own rebake.

**A3. Sealed pockets.** Stage 2's caves make many small air pockets (one-brick
runs 650 against 136 before, TerrainGen2.md 11), each with its own walls and
boxes. A pocket of under ~N cells joined to nothing could be rock in the
generator itself (part of the TerrainGen2 caves: owned by that work). Digging
into one then finds rock, which nobody would notice.

**A4. Cheaper bakes of what must be built.** Deep sections with no player
near need no colliders (already) and no overlay bricks (already by reach);
check that a section far away bakes no collider boxes at all, and that the
pattern-brick fit is skipped for faces nobody will be near enough to see as
bricks.

### B. Draw less

**B1. Cut each tile in two by height: its skin and its underground.** The
"Surface" mesh split into the top (faces within a few bricks of the column's
surface, and anything open to the sky) and the cave part below, each its own
instance with its own box.
- Frustum culling then drops cave parts out of view (looking at the horizon
  from a hill, none of the caves under the near tiles draw).
- **Cave parts cast no sun shadow** (the sun cannot reach a cave; an
  entrance's shadow comes from the skin): the shadow pass loses them all.
- Needed anyway by B2 and B3.

**B2. Per-frame visibility search (Minecraft's cave culling) for drawing.**
With A2's face bits for every built section and every tile's cave part:
each time the eye changes section (or turns enough), search from the eye's
section through joined faces, only away from the camera and inside the
frustum; parts not reached are hidden (`visible = false`, CPU side, no
renderer read-back, so within WhereWorkRuns.md's rules).
- On the surface: every cave part whose caves do not reach the sky in view
  disappears.
- Underground: the surface tiles above and every cave not joined to the
  player's disappear.
- Cost: a search over a few hundred parts when the eye changes section; C++
  if it shows up in `--gate=cpu`.

**B3. Godot's occlusion culling, as the planet does.** Turn on
`use_occlusion_culling` in the mine world; give each surface tile an
`OccluderInstance3D` with a coarse, conservative occluder: the ground's top
as an 8 x 8 grid of quads, each at the LOWEST surface under it minus a
margin, with no quad over a column that has an entrance or an overhang.
Hills then hide the valleys and tiles behind them; the ground hides
whatever is under it from an eye above.
- Godot rasterises occluders on the CPU (Embree) on its own thread; cost to
  measure. Streaming changes occluders often: check the BVH rebuild does not
  hitch (`--gate=stop` at 50 m/s).
- Underground the rock between caves is not a simple occluder; there B2 does
  the work.

**B4. Cave view distance.** The user's 8 is the costly setting the deep tier
was never timed at. With A2 and B2 a distance of 8 costs only what is
joined; until then, measure 4 against 8 and say what it costs.

**Not open to us**: GPU-driven culling (Godot does not have it,
MineWorld.md 23); per-triangle culling beyond back faces.

## 4. Proposed order (each its own merge)

| # | Step | Size | Wins |
|---|---|---|---|
| 1 | Measure: a surface tile's bake with caves to 18 m against to 5 m; triangles drawn and GPU ms on the surface with cave faces dropped; the deep tier at Cave view distance 4 and 8 (`--gate=deep`, `--gate=stop --walk`); how many sections a box holds against how many are joined to the eye's cave | small | numbers to choose by |
| 2 | A1: shallow surface tiles + entrance prefetch | medium | bake time, streaming, memory on the surface |
| 3 | B1: skin and underground as separate parts; no sun shadow for the underground part | small-medium | frustum culling; the parts B2 hides (built: no change on the walk, section 6) |
| 4 | A2: survey + load by search underground | medium | bake time underground, Cave view distance 8 affordable |
| 5 | B2: per-frame visibility search | medium | draws underground and on the surface |
| 6 | B3: occlusion culling with tile occluders | medium, measure first | hills hide what is behind them |
| 7 | A3: sealed pockets as rock (generator, with TerrainGen2) | small | fewer walls and boxes |

Steps 2, 3 and 4 stand alone; 5 needs 4's face bits and 3's parts.
Timing runs need the editor closed (CLAUDE.md); every step reports before
and after with `--gate=stop` (surface flight and cave walk) and
`mine_world_probe`'s bake numbers.

Area: Terrain (`brick_terrain.*`, `scripts/terrain/`). The TerrainGen2 work
(`terrain_biomes.*`) is in progress at the same time in worktree `bc-tgen`;
step 7 belongs with it, and step 2 moves the line B that its caves use, so
merge main between them.

## 5. State (2026-12-10): steps 1 and 2 built, measured and merged

**Built (step 2, A1):**
- `BrickTerrain.set_skin_depth(m)` (default 5 m; 0 gives the old floor).
  While the deep tier is on, a surface tile's floor is its lowest surface
  less the skin (whole bricks), except that columns where a ravine can open
  keep `low_p`. The ravine test is `BColumn.ravine` in terrain_biomes.cpp
  `column_base`: cave_cell's ravine line at its widest. The skin is applied
  in `mask_floor`, which both `tile_floor_of` (deep_top) and `sample_tile`
  use. Cached tiles keep both floor values, so toggling the deep tier stays
  correct.
- `TileSample::entrance`: the open-air fill runs from the sky first, alone.
  Sky air that goes 2 bricks or more under the tile's LOWEST generated top,
  or into the mask's bottom brick, flags the tile. (Measuring under each
  column's own top flagged overhang shade: 118 of 144 tiles; now 35.)
  build_tile returns `entrance` and `mask_floor`.
- `TerrainStreamer.entrances` (tile -> floor plate) is the same dictionary as
  `TerrainDeep.entrances`. While the deep tier is off, `_plan_prefetch` takes
  entrance tiles within 25 m and their 8 neighbours, and wants each floor's
  section and one under it, at low priority. `_drop` keeps those sections
  while they are wanted. The 30-plate depth trigger is unchanged and stays
  the fallback.
- Mine world flags: `-- --skin=<m>` and `-- --no-prefetch` (A/B).
  `--gate=entrance` finds a roofed cave mouth on an entrance tile, follows
  the sky's air down into it, and takes pictures 25 m off, at the mouth and
  3 m in (`mine_entrance_*.png`). It fails if the mouth's floor section is
  not drawn by the time the eye stands at the mouth.
- `BrickTerrain.survey_deep_box(eye, radius, up, down)` and
  `tools/probes/terrain_vis_probe.gd` (`-- --survey` runs the survey only).
- mine_world_probe: the sky pass may now take 60 % of a tile's bake (was
  50 %). The skin took ~45 % of the bake's caves away while the pass stayed
  at ~5 ms, so its share rose to 51 %.

**Numbers** (terrain_vis_probe, seed 424242, 40 tiles; two runs, the second
with one other chat's probe going):

| | old floor (caves to 18 m) | 5 m skin |
|---|---|---|
| tile bake mean / median / worst | 32.5 / 34.0 / 47.4 ms | 18.6 / 16.6 / 45.3 ms |
| triangles (40 tiles) | 233.9k | 122.3k (-48 %) |
| collider boxes (cave) | 24.9k (19.2k) | 13.2k (7.5k) (-47 %) |
| mask depth under the middle column | 20.3 m | 8.8 m |

The skin hands the deep tier 1.8 sections a tile, at 19 ms each. They load
only underground or near an entrance.

In the game (`--gate=entrance`, the default world): 35 of 144 built tiles
have an entrance. On the surface by spawn the prefetch holds 50-60 sections
(about 1 s of bakes at low priority), against the ~14 ms saved on each of
the 144 surface tiles.

- **Prefetch on:** the mouth's floor section was drawn 3 frames after the
  eye arrived 25 m off. The shaft's bottom is dark rock.
- **Prefetch off:** nothing was drawn under the mouth until the eye went in
  (tier on at 7.8 m), and the shaft's bottom showed bright void.

Survey from 5 eyes in deep caves:

| Cave view | box | own ground | hold air | joined to the eye's cave |
|---|---|---|---|---|
| 4 | 405 | 258-405 | 256-405 | 238-401 (92-99 % of those owning ground) |
| 8 | 2,601 | 1,470-2,201 | 1,465-2,197 | 1,434-2,167 (97-99 %) |

**So A2 (load by air search) saves almost nothing:** stage 2's caves join
nearly every section in the box, and only fully solid sections (<1 %) could
be skipped. Drop A2 as a loading win. Underground, the remaining levers are
the Cave view distance itself (405 sections at 4 against 2,601 at 8), B1,
and B2 drawing by direction and frustum (not by connectivity alone).

**Probes:** mine_world, fluid, terrain_collapse, terrain_bricks,
terrain_audit, jut, terrain_nav, edge_slopes `-- --fitted` and terrain_vis
all pass. `--gate=deep`: see the merge commit.

**Surface walk** (`--gate=stop --walk --view-cave_tiles=8`, the user's runs
of 2026-12-10 from the main folder, back to back; 15 s at 6 m/s, then 8 s
standing). Frames are held at 16.7 ms by vsync, so the GPU ms and triangles
are the numbers to compare. No heat log covers these runs (the logger was
down 19:50-00:50).

| | `--skin=0` (old floor) | 5 m skin |
|---|---|---|
| standing: triangles drawn | 0.74M | 0.61M (-18 %) |
| standing: GPU ms (mean of the windows) | 11.9 | 11.3 (-5 %) |
| standing: worst frame of a 0.25 s window | 22.3-24.9 ms | 21.8-25.1 ms |
| moving: triangles at most | 1.04M | 0.89M |
| moving: main thread mean / 99th | 3.92 / 12.5 ms | 3.85 / 10.7 ms |
| moving: frame 99th / worst | 28.4 / 37.5 ms | 27.3 / 31.6 ms |
| moving: frames over 33 ms | 2 | 0 |
| moving: near tiles missing, mean / most | 1.7 / 47 | 1.0 / 43 |

The skin's caves under the near tiles were drawn, though nobody on the grass
can see them: 0.13M triangles. Step 3 (B1: the tile split by height, no sun
shadow for the underground part) is the next win on the surface. The GPU
difference is small because the shadow pass and the far tier dominate it.
Cave view 4 was not run: on the surface the deep tier is off at any
distance, so only the prefetch's reach would change.

## 6. State (2026-12-10): step 3 (B1) built, measured and merged

**Built:**
- `BrickTerrain.set_under_split(m)` (default 0, off; the mine world sets
  3 bricks, 1.26 m; `-- --under=<m>`, 0 for one mesh as before). build_tile
  cuts the joined mesh: a triangle goes to `under_mesh` when the air just
  off its open side is in a column whose top (the highest FLAT up-facing
  triangle over it) is more than the depth above the triangle's highest
  corner. A shaft's column top is its floor, so its walls stay in the skin;
  a face whose air is past the tile's edge or over a column with no flat
  top stays in the skin. Geometry only (never the light): relight_tile,
  relight_rebake and kept_tile_geometry cut the same way and hand back
  `attr_under` / `verts_under`.
- TerrainTile draws it as `SurfaceUnder`: same material, its own box,
  `cast_shadow` always off (set_casts_shadow leaves it off). It is in
  SURFACE_KEYS (in-place refreshes, the kept-surface hash) and
  LIGHT_SURFACES (light-only rewrites; a deep section's rewrite counts 0).
- Two details found on the way: a face's edges sit up to 14 mm off the stud
  lines, so a top face's columns are taken 0.1 stud inside its box (1 mm
  over was the next column); and the field's top (surface_plate, solid_at)
  can be a plate under the drawn top (a cover plate).
- terrain_vis_probe's split part (40 tiles, 5 m skin): 148.5k triangles ->
  skin 83.3k + underground 65.2k (44 %); every triangle kept; no
  underground triangle's air within the depth (+1 plate) of its column's
  top. terrain_audit audits both parts with the split on; the edit bench
  compares `attr_under` too. The mine `--gate=stop` prints the parts.

**Surface walk** (`--gate=stop --walk --view-cave_tiles=8`, from the
worktree with the test window, editor closed, nothing else running, each
run started at 62-67 C; peaks 89-95 C, none held back). Standing, 8 s:

| | `--under=0` (one mesh) | split at 1.26 m |
|---|---|---|
| near tiles: skin / underground parts | one mesh | 192 skins 0.47M, 185 parts 0.59M triangles |
| standing: triangles drawn | 0.59-0.62M | 0.60-0.61M (two runs) |
| standing: `sh` shadow triangles | 0.09M | 0.09M |
| standing: GPU ms (mean of the windows) | 10.3 | 10.4 / 10.4 |
| moving: frames over 33 ms | 0 | 1 / 0 |

**No change.** The underground part casts no shadow, but in the mine world
the ground never cast one (section 1, corrected): the 0.09M shadow triangles
are trees, the player and debris. And at walking height, looking a little
down, the underground parts' boxes of the tiles ahead are in the frustum,
so culling drops few of them. Run A's moving numbers were taken with free
RAM down to 309 MB (paging), so its main-thread figures are not compared.

So B1 alone is not a win on the surface walk; it stays on (no cost seen:
same draws, same GPU) because it is the part B2 hides, and frustum culling
does drop it looking level or up (from a hill to the horizon; not measured).
Cheap to undo: `set_under_split(0)`.

**Probes:** mine_world, fluid, terrain_collapse, terrain_bricks,
terrain_audit, jut, terrain_nav, edge_slopes `-- --fitted` and terrain_vis
pass; `--gate=entrance` passes (floor section drawn 3 frames after the eye
arrived 25 m off); `--gate=deep` loads 405 sections underground, the walker
lands standing. The edit bench `-- --check --quick` fails "kept light equals
a fresh fill" (394 and 222 cells) with main's copy of the bench too: not
this change.

**Next:** B2 (per-frame visibility search) is the step that would hide the
underground parts on the surface; it needs A2's face bits, which section 5
found would not save loading but could still drive drawing.

## 7. Cave sight: B2 for the deep tier (2026-12-10, merged 2026-12-12)

Built by the view-perf chat (Docs/HandoffExportPerf.md 3.4: the cave's GPU).
Underground, deep sections (and fluid tiles) the eye cannot see are hidden
(`TerrainTile.visible`, never their colliders). Surface tiles are untouched,
so this does not overlap step 3 (B1).

**How.** `brick_cave_sight.cpp/.h`, `scripts/terrain/cave_sight.gd`:
- `sample_section` calls `cave_sight_note`, which keeps for each section its
  bricks' air bits (4 KB) and, per 8x8x8-brick cell, the faces its air
  touches and the face pairs one pocket joins (Minecraft's 15 bits).
  Glass and plates the section does not own count as air; a section not
  kept (or from another field) counts as all air.
- `BrickTerrain.cave_rays(eye, dir, hx, hy, step, radius, up, down)`: a
  grid of rays (1 degree) over the view plus 10 degrees, each to its first
  solid brick. Draws the hit section, sections within 3 bricks of the hit,
  the air cell before it and everything within 12 bricks of the eye. It
  also returns per-column fluid cells crossed.
- `BrickTerrain.cave_sight(...)`: the face-pair search, never turning back,
  from a 3x3x3 block of cells round the eye. Conservative, and loose: the
  fallback answer.
- `CaveSight.step` (from `MineWorld._sight_step`, after `_deep.follow`):
  both run on a WorkerThreadPool task, never waited on. Each frame the
  answer in use is chosen:
  - mode 2, the rays: while the view has turned at most 10 degrees and the
    eye has moved at most 1.5 m since that search;
  - mode 1, every way: while the eye is in the search's start block;
  - mode 0: everything drawn.
  A new search starts after 0.4 m, 3 degrees, or sections landing (at most
  every 250 ms). `TerrainDeep.apply_sight`/`_show_sec` and
  `MineWater.apply_sight`/`_sight_tile` apply the answer; a refresh's swap
  asks again. `-- --no-sight` turns it off (A/B).

**Numbers.** `tools/probes/cave_sight_probe.gd` (headless; `-- --quick` =
Cave view 4 only) uses 5 deep-cave eyes, 6 views each:

| per view | Cave view 4 | Cave view 8 |
|---|---|---|
| sections owning ground | 356 | 1904 |
| in a 75-degree cone (~what the frustum keeps) | 198 | 928 |
| face-pair search, cone | 101 | 298 |
| face-pair search, every way | 186 | 645 |
| ray pass | 20 | 21 |
| sections dense probe rays really hit | 12 | 12 |

(Re-run 2026-12-12 after TerrainGen2 stages 4-5 were merged: the counts moved
a little with the generator.)

- **Safety:**
  - Face-pair search: 0 probe rays hit a section it hid (the probe fails on
    any).
  - Ray pass: 0 of 37,626 (Cave view 4) and 0 of 37,649 (8) random rays in
    the camera's view hit a section it hid. A failing check since
    2026-12-12, threshold 0.
- **Cost on a worker (probe):** search worst 13 ms at Cave view 8, rays
  worst 6 ms at 8 and 5 ms at 4.
- **In the game** (`--gate=gpu --gpu-cave --gpu-user-settings --gpu-sight-ab
  --gpu-rows=none`: on, off, on in one run; the user's settings, Cave view
  4, fov 90; quiet machine, peak 98 C, not held back):
  - In the camera's view: 107 sections drawn with sight off; 18 drawn and
    89 hidden with it on.
  - Draws 0.47k -> 0.32-0.37k, triangles 1.19M -> 0.78M, GPU 7.5 -> 5.6-6.7 ms.
  - Measuring order moves the GPU figure by about 1 ms, so trust the counts
    more than the milliseconds.
  - Earlier, with the face-pair search alone: 107 -> 85 in view, GPU in
    the noise.

**Cave walks** (2026-12-12; `--gate=stop --walk --cave --stop-user-settings
--metrics-log --stop-mobs`, with and without `--no-sight`). Other chats'
runs were going during some of them and the starting heat differed, so trust
the counts more than the frame times:

| | CV 4 off | CV 4 on | CV 8 off | CV 8 on |
|---|---|---|---|---|
| started at | 79 C | 68 C | 65 C | 62 C |
| other runs going | the wiring gate, far probe | none | none | gpu_ring_probe, an import |
| frames over 33 ms | 25 | 42 | 15 | 62 |
| main thread mean | 10.3 ms | 10.9 ms | 9.4 ms | 10.3 ms |
| GPU median, last 4 s | 9.4 ms | 11.2 ms | 12.4 ms | 9.3 ms |
| triangles, most | 1.20M | 0.91M | 1.30M | 0.72M |

- **Applying an answer** (TerrainDeep + MineWater `apply_sight`, now timed in
  the `cave sight:` line): mean 0.64-0.85 ms, worst 3.3 ms, 100-180 times in
  a 15 s walk. Slow frames do not line up with it: the stop gate tags a slow
  frame that applied one ("cave sight applied X ms"), and the worst frames'
  time is `post` (mobs, towns, HUD: 20-54 ms), with `deep` at 0.1-3.6 ms.
- **Searches at Cave view 8** take mean 24 ms, worst 82 ms on a worker
  (Cave view 4: 5-7 ms, worst 26). Never waited on; a new search starts at
  most every 250 ms after sections land, so answers trail by about one search.
- **Pop-in:** no hole seen in the `--gate=entrance` pictures (inside the
  tunnel, 7.8 m under: walls, roof and floor complete; floor section drawn
  2 frames after the eye arrived). The walk's steering stays in one cave
  room on this seed (6-12 m covered, frames "in rock"), so it tested turning
  more than walking far. `--gate=water` passes.
- Probes passing: cave_sight (full), fluid, terrain_nav, creature, mine_world.

**All-around rays (2026-12-13, now the default).** On a walk that really
moves (the fixed `--walk --cave`: a 120-stud route, 89 turns, 21 m), the
view-only rays' answer went stale on every sharp turn: 120-150 switches in
15 s, everything drawn (or the every-way answer) until the next landed.
`cave_rays` with a half-angle of 180 now casts every way, rows of latitude
1.5 degrees apart (18,400 rays, ~4 ms of work, 4 bands interleaved by row);
the answer stands for any turn while the eye is within 1.5 m, and new
searches start only on moving 0.4 m or sections landing. Probe: 0 of ~30,000
probe rays every way hit a hidden section at 1, 1.5 or 2 degrees (a failing
check at 1.5); ~40 sections drawn against 645 for the every-way search.
The every-way search is off (`-- --sight-fallback=every`); past the rays'
answer everything is drawn, the sections in view at once and the rest 64 a
frame (`TerrainDeep.sight_drain`). `-- --sight-rays=view`: the old rays.

Same route, Cave view 8, the user's settings, nothing else running:

| | GPU median / 90th | main mean | frames > 33 ms | workers' work | answer dropped | worst apply |
|---|---|---|---|---|---|---|
| view rays, everything past them | 12.0 / 17.1 ms | 10.1 ms | 18 | 190 ms/s | 120 times | 6.9 ms |
| view rays, every-way fallback (24 s held back) | 10.8 / 15.5 ms | 9.9 ms | 13 | 320 ms/s | 152 times | 4.4 ms |
| **all-around rays** (6 s held back) | **10.7 / 15.5 ms** | **8.7 ms** | **11** | **127 ms/s** | **once** | **2.6 ms** |

Small machines (8 threads or fewer): 2 bands (1 at 4 or fewer) and a new
search after 0.8 m instead of 0.4 m (`-- --sight-threads=N` plays one).

**Walk check: pictures while walking and turning (2026-12-16, new PC).**
`-- --sight-shots` on the cave walk (`--gate=stop --walk --cave
--stop-user-settings --sight-shots`, add `--view-cave_tiles=8`): 30
checkpoints, 2-8 frames after a route turn and every second between. At
each, the answer in use is frozen (`CaveSight.frozen`) and the walker held
where it was that frame; the HUD, the gun and the arms are hidden. Picture A
(what the player saw), A2 four frames later (what changes on its own: dust
motes, a swaying light), then cave sight off (everything drawn) and picture B.
8x8-pixel blocks that differ between A and B, beyond A2's (grown by a
block), are pop-in. Each checkpoint also casts a fresh ray pass from the eye
(does it draw a section the answer hid: a stale answer?), lists what is not
built yet (streaming, not sight) and says whether the eye is in rock.
Pictures go to `user://dev/sight_walk_NN_{on,off,diff}.png` (any with pop-in,
and every 5th; red = pop-in, blue = changes on their own).

Found and fixed:
1. **Sections landing after a search started** were hidden by its answer
   (its rays went through them as air). A section that lands is now drawn
   until an answer from a search started after it
   (`CaveSight.note_landed`, from `TerrainDeep`'s three landing spots).
2. **A setting that bakes every tile again** (any field bump) made every
   kept section count as air, so rays went through walls and the walls'
   sections were hidden until baked again. Kept sections now stay until the
   *world* changes (seed, generator, its parameters, edits cleared:
   `cave_sight_world_changed`); a bake of the old world noted later is
   refused.
3. **Stale answers round corners.** An answer serves the eye up to 1.5 m
   from its search; the check caught one hiding a room round a corner the
   eye had walked 0.5 m towards (Cave view 4) and one hiding the floor past
   a corner the walker had just turned to (Cave view 8: a strip of floor at
   the screen's right edge, 211 blocks). The rays are now cast again, 3
   degrees apart, from 0.75 m ahead along the way since the last search and
   from 0.75 m along the view's level forward when that points more than 30
   degrees elsewhere (each stepped back to air if in rock). `--sight-ahead=0`
   turns them off.

Results with the three fixes (the same 120-stud route, 89 turns):

| | Cave view 4 | Cave view 8 |
|---|---|---|
| checkpoints (in turns) | 30 (29) | 30 (29) |
| eye in rock (not counted, below) | 10 | 11 |
| eye in air: with any block differing beyond noise | 8 of 20 | 8 of 19 |
| eye in air: worst | 3 blocks | 5 blocks |
| a fresh pass draws a section the answer hid (eye in air) | 1 checkpoint, 0 blocks on screen | 0 |
| eye moved from the answer's search, most | 0.53 m | 0.51 m |

- **The pictures** (eye in air): A and B show the same walls, roof and
  floor; the few differing blocks are dust motes drifting between the two
  pictures (B is taken a few frames after A). Before fix 3 the Cave view 8 run
  had the floor strip above; before the gun was hidden, its sway and its
  light on the floor made up the rest.
- **Eye in rock:** the walk's route runs under low roofs and the camera goes
  into the rock. From inside, the back faces are culled and the picture shows
  the world beyond (sky, the next caves); sight off draws those sections, so
  these checkpoints differ by 600-3400 blocks. A player's eye is kept out of
  rock by its collider, so these are not pop-in.

**Main-thread A/B on the new PC (2026-12-16; a new baseline, not comparable
with the tables above).** 7700X + RTX 3070 Ti; ABBA order (rays, every way,
every way, rays), Cave view 8, `--gate=stop --walk --cave --stop-user-settings
--metrics-log`, with and without `--sight-fallback=every`; the editor closed,
no other Godot process running (run 4 waited for another chat's probe to
end), 5 minutes idle before each, GPU at 44-45 C at the start (run 4: 41 C;
the GPU is at a third of its load here, so heat does not hold it back). The
frame is held to 60 Hz (16.67 ms), so the main thread is the measure.

| | main thread mean / 90th / 99th | frames > 33 ms | GPU median / 90th, last 4 s | workers' work | switches | worst apply |
|---|---|---|---|---|---|---|
| all-around rays, run 1 | 5.79 / 9.80 / 18.74 ms | 0 | 3.9 / 5.2 ms | 130 ms/s | 1 | 3.48 ms |
| every-way fallback, run 2 | 5.79 / 9.48 / 18.11 ms | 2 | 4.5 / 5.5 ms | 234 ms/s | 1 | 2.08 ms |
| every-way fallback, run 3 | 5.67 / 9.09 / 18.04 ms | 0 | 4.0 / 5.2 ms | 229 ms/s | 1 | 1.86 ms |
| all-around rays, run 4 | 5.44 / 8.65 / 17.58 ms | 0 | 4.3 / 5.3 ms | 114 ms/s | 1 | 1.91 ms |

- The main thread is the same either way (rays 5.62 ms, every way 5.73 ms,
  mean of the two runs: inside run-to-run noise). The every-way search
  costs the workers ~105 ms a second more (109-112 searches, mean 34 ms,
  worst 133 ms) for an answer never used: the rays' answer dropped once in
  each run. Keep it off.
- The rays (with the eyes ahead): 256-264 searches in 15 s, answer in mean
  16.7 ms, worst 37 ms; a band's work worst 12 ms.
- The two frames over 33 ms (run 2) are a draw spike (30 ms) and a 30 ms
  process frame, neither with the sight applied.

**Open:**
1. ~~Pictures for pop-in at turns while walking~~ DONE 2026-12-16 (walk
   check above): three causes fixed; with the eye in air nothing pops in
   at Cave view 4 or 8.
2. ~~A clean main-thread A/B~~ DONE 2026-12-16 on the new PC (above): no
   main-thread difference; the every-way fallback stays off.
3. Rays are sampled, not conservative: thin cracks under 1.5 degrees (3 from
   the eyes ahead) can be missed until the next search. The walk check saw
   none (a fresh pass from the eye never drew a section on screen that the
   answer hid), but a crack narrower than the step is still possible.
4. ~~Cave view 8 searches (worst 82 ms)~~ DONE 2026-12-12: the 82 ms was
   the rays waiting behind the every-way search in one task, then queueing
   behind section bakes. Now `cave_rays(..., band, bands)` takes a band of
   the grid's rows; CaveSight runs RAY_BANDS (4) bands as one HIGH-priority
   group task (polled, merged on the main thread) and the every-way search
   as its own low-priority task. Cave view 8 walk: the rays' answer in mean
   38.5 -> 20.8 ms, worst 158 -> 59 ms (about one frame of it is waiting for
   the next frame to take it), a band's work 5-10 ms, 152 -> 274 searches in
   15 s. The every-way answer (the fallback for fast turns) still takes mean
   ~60 ms, worst ~200 ms: it is searched only on a cell change or sections
   landing. cave_sight_probe checks the bands together equal the whole view.
5. Lava lights are left on (light goes round corners); a hidden fluid tile
   keeps its light.
6. The kept map is never pruned (about 4.3 KB a section sampled). Prune
   past ~2x the Cave view from the eye if memory shows it.

## B1 turned off (2026-12-13)

The user asked whether step 3's split (B1, `set_under_split`) costs more
than it saves: it was kept on as "the part B2 hides", but cave sight hides
deep sections and never touches a surface tile's underground part, and B2
is not built. A/B on the surface walk (`--gate=stop --walk --stop-mobs`,
off / on / on / off, each from under 72 C with nothing else running, all
four held back 6-12 s by heat, so trust the counts over the times):

| | off (`--under=0`) | on (1.26 m) |
|---|---|---|
| GPU median, last 4 s | 9.8 / 9.7 ms | 9.7 / 9.7 ms |
| triangles, most | 0.94 / 0.96 M | 0.94 / 0.93 M |
| frames over 25 ms | 25 / 18 | 32 / 26 |
| main thread mean | 4.53 / 4.11 ms | 3.96 / 4.00 ms |
| meshes | 192 skins | 192 skins + 185 underground parts |

No gain; the mine world now starts with it off (`under` 0). The code stays:
`-- --under=1.26` turns it on, for B2 if that is ever built.


## 8. Step 6, B3: hills hiding what is behind them -- measured, left off (2026-12-21)

**The estimate** (`tools/probes/occlusion_estimate_probe.gd`, headless): 6
spots of the default world, every surface tile within 8 tiles baked and 25
points on its top tested against the ground's heights from the eye. On
foot (1.6 m up) 61 % of the tiles and 62 % of their triangles have no point
seen; from 30 m up, 6 %. An upper bound: it counts every tile round the
eye, those behind it and off the screen included (frustum culling already
skips them), and a tile with a seen slope but no seen sample point.

**Built** (off): `TerrainOccluder.arrays` -- a tile's ground as 4-stud
cells at their columns' lowest top, a top only where every column is solid
at that height (no top over an overhang's air or under an island), walls
between cells only where the higher cell's edge is solid all the way down
(no cave mouth walled over); baked with the tile on its worker (mean 3.5
ms a tile), an `OccluderInstance3D` a tile; `-- --occlusion` bakes them and
turns the viewport's occlusion culling on.

**Measured** (`--gate=stop --walk --stop-mobs`, off/on, on/off, nothing else
windowed): triangles 0.91 / 0.92 M off, 0.89 / 0.89 M on (-2 to 3 %); main
thread 2.84 / 2.82 ms off, 2.74 / 2.70 ms on; GPU median too noisy here to
read (1.0 and 3.3 ms for the same "off"). What is left on screen after
frustum culling is mostly in sight, and a tile half behind a hill is drawn
whole. **Not turned on**: a few % of triangles for a GPU that already
spends a few ms. The code stays for a weaker machine or a city.

**Left of the plan** (section 4): A2 (load underground by search) and A3
(sealed pockets as rock) save bake time, not draws; B2 for surface tiles'
underground parts was measured as B1 (no gain, above). None is worth
building on today's numbers without a frame budget that is short.
