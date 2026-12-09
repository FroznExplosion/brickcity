# Terrain generation 2 -- the conversion (plan and handoff)

The user, 2026-12-08: take the features of ReTerraForged, Hytale and the other
generators (Docs/TerrainGenResearch.md); rivers like ReTerraForged's that join
real bodies of water, flow more realistically, run down hills with waterfalls
in places; caves that feel random, not "large rounded rooms joined by
tunnels"; a **floating islands biome** with settings for island size, size
variation, amount, density. **Old worlds and the old generator need not be
kept**: the old params, presets and saved mine worlds may all go.

This doc is the plan and the running state. Each stage is its own merge; when
one is done, say so in its "State" line and in section 9.

Where it lives: `gdextension/brick/src/terrain_biomes.cpp/.h` (the generator),
`scripts/terrain/worldgen_menu.gd` + `worldgen_presets.gd` (menu, presets),
`content/base/worldgen/*.json`, `tools/probes/mine_world_probe.gd`. Units: a
stud 0.35 m, a brick 0.42 m; settings are in metres.

## 0. Rules for every stage

- **Pure where it can be.** Anything that is a function of (seed, x, z) or
  (seed, x, y, z) needs nothing new: tiles, deep sections, the coarse far tier
  and the menu map all just call it. Only rivers, erosion, structures and
  tree caves need **region caches** (section 6).
- **Seams.** Caves and underground biomes stay one function of (x, y, z) so a
  surface tile and a deep section agree (MineWorld.md 16). A region cache
  must give both sides of its edge the same answer (a margin).
- **No waiting during play** (CLAUDE.md): a region not ready yet is asked for
  again next tick (`is_task_completed`); tiles that need it wait in the
  queue, never block.
- **Cost.** A column is ~0.8 us, a tile 9-16 ms. Measure each stage with
  mine_world_probe's timings; say the before and after.
- **The old generator goes.** Replace params in place; delete dropped ones
  from GenParams, the Dictionary, the menu and presets. Bump the field
  version so old saves are refused, not misread.

## 1. Stage 1 -- continents, climate, landforms (pure per column)

From ReTerraForged (Research 2.1-2.3; its code, read 2026-12-08:
`continent/advanced/AdvancedContinentGenerator.java`).

**Continents as cells.** A jittered grid of continent points, cell size
`continent_scale_m * 4` (RTF: 3000 x 4 blocks); the sample is domain-warped
first (perlin, scale 0.225 of the cell, strength 0.33). Nearest point in the
3x3 cells = the continent (its id). **Edge value** = distance to the nearest
Voronoi border (to the bisectors with the 8 neighbours), mapped 0.05..0.25 ->
0..1. Then coastline noise (cliff noise and bays) inside the coast band.
Settings: scale, jitter, skipping (share of cells left ocean; cell (0,0)
never), size variance, coast noise octaves/gain/lacunarity, and the ordered
**control points** deep ocean < shallow ocean < beach < coast < inland that
turn the edge value into sea floor, shelf, beach, coast, inland (their gaps
are the shelf and beach widths). Islands: small cells of their own in the
ocean (amount, size). Replaces today's fbm continentalness.

**Climate** (Research 2.2): temperature and humidity each get scale,
falloff, min, max, bias; biome **warp** (size, strength) and **edge noise**
(type, scale, strength) move where climate is sampled near a border so
borders are ragged. Cheap: a few noises per column.

**Landforms by region** (Research 2.3): a cell noise (`terrain_region_m`)
picks one landform per region by weight; near a region edge the two nearest
blend by their distance difference. Each landform is a small height function
with weight, base, vertical and horizontal scale: **Steppe, Plains, Hills,
Dales, Plateau, Badlands, Torridonian, Mountains, Volcano**. Replaces the hill
and ridge terms; mountains move into the landform list (mountain variety:
each range its own height, width, ruggedness). Our **cliffs and overhang
band stay** (the user likes them); a landform sets how much of them it gets.
Global vertical / horizontal scale.

**Biome choice** stays the nearest climate point, with the landform and
continent band as extra rules (beach at the beach band, peaks on mountains,
badlands biome preferred on badlands landform...).

**Noise.** Add gradient noise (2D and 3D Perlin/simplex) beside
`value_noise`; new code uses it. Value noise's lattice look (blobs on a grid)
is part of why caves look samey (stage 2).

Done when: the menu map shows separate continents with long coasts, the
nine landforms are each recognisable in a picture, mine_world_probe passes
(ores, bedrock, caves still under the surface), column cost within +50 %.

## 2. Stage 2 -- caves that feel random

**Why today's caves look samey** (`cave_cell`): every shape is ONE octave of
`value_noise3` at one fixed frequency. Value noise interpolates random values
on a lattice: its blobs are all about one size, round, and lined up on the
grid. Spaghetti is two such sheets crossing (tubes of even width everywhere);
cheese is one threshold of one octave (round rooms of one size). So: rooms of
one size, tunnels of one width, on a hidden grid.

What changes:
- **Gradient noise + fbm + domain warp** for every cave field (warped by a
  low-frequency 3D noise, so tunnels wander and rooms are lopsided).
- **Width varies along a tunnel**: spaghetti's threshold scaled by its own
  low-frequency noise (pinches, wide spots, dead thin bits).
- **Several families at different scales**, each with on/off, amount and
  depth range (Tectonic's and Minecraft's knobs): **cheese** (big caverns,
  multi-octave so their walls are rough, flattened floors), **spaghetti**
  (winding tunnels, 2 scales), **noodle** (thin squiggly 1-3 brick passages),
  **pillars** in cheese caverns, **entrances** (spaghetti that may reach the
  surface where a mask says), **ravines** with jagged walls, **underground
  rivers** (2D-noise tunnels with water at a level) and **lava tunnels** deep
  down.
- **Worm caves** (Minecraft's old carvers, Hytale's node caves) in stage 7.
- Every family's numbers can be changed by the **cave biome** (stage 3).

Done when: pictures from 5 cave spots (shallow, mid, deep, a cavern, a
ravine) show rooms of mixed sizes, tunnels of varying width, no grid
alignment; deep tier seams still clean (`--gate=deep`); `cave_cell` cost
measured.

## 3. Stage 3 -- underground biomes

Minecraft's method on our lookup, with ReTerraForged's knobs (Research 2.6,
3, 6.3):
- Biome kind `BK_CAVE`: a climate point (temperature, humidity, weirdness)
  **plus a depth range** in metres under the surface.
- An **underground climate**, sampled per coarse 3D cell (16 x 16 studs x
  8 bricks, cached per tile/section): its own noises, mixed with the surface
  climate by **climate influence**; **horizontal size**, **vertical size**,
  **coverage** (how much is plain stone), **vertical banding**.
- A cave biome sets: stone and deep materials, floor/ceiling **covers**
  (moss, crystals, dripstone, ice, mushrooms, glow blocks -- new materials and
  parts in the materials table), the stage-2 cave family numbers (a fungal
  cave is all cheese; a crystal cave noodles), fluids (dry, pools, lava),
  ore bias, light, fog/sound, creature tags.
- First set: Lush Caves, Dripstone Caves, Crystal Caves, Fungal Caves, Ice
  Caves, Flooded Caves, Magma Depths, Deep Dark (names may change; new art).
- Menu: an Underground tab with the knobs and the cave biome list; the map
  gets a depth slider (a slice).

## 4. Stage 4 -- the floating islands biome

The user likes that turned-up cliffs give floating bits; make it a biome on
purpose. Islands are a **second band** over the column, its own 3D field:
- Where: **a setting of every biome** (the user, 2026-12-08: any biome may
  have islands over it), not a biome of its own. Each BiomeDef gets its
  island settings (below; amount 0 = none), blended over nearby climate as
  hilliness is, plus a global multiplier; ocean biomes too.
- Settings: **amount** (share of the sky band with islands), **density**
  (islands per km²), **size** min/max and **size variation**, **height**
  min/max over the ground, **thickness**, **underside** (flat, tapered,
  spiky stalactites), **layers** (stacked islands), **top** (grass with
  trees, rock, snow by climate), **waterfalls** off their edges (a source at
  a rim brick), **erosion** of the rim (jagged).
- Shape: island points on a jittered 3D grid; each island an ellipsoid top
  half flattened + a tapered cone under, both warped by gradient noise.
- The column then has two surfaces. `bound_p` grows to the top island over
  it, so only island columns bake taller (cost per metre of mask, MineWorld.md
  16). The coarse far tier draws the higher surface's top colour first;
  a later step may give islands their own far meshes.
- Trees and grass on islands: TerrainTrees asks the island top, not `sb`.

## 5. Stage 5 -- rivers that join water and run downhill

**What ReTerraForged really does** (its code, 2026-12-08,
`rivermap/river/BaseRiverGenerator`, `RiverPopulator`, `RiverWarp`,
`SimpleRiverGenerator`):
- Per continent, `riverCount` (8) **main rivers**, at angles round the
  continent centre (evenly spaced, jittered), each from an inland point
  (400 blocks or 5-50 % of the way out) **to the coast** (found by a binary
  search along the direction for the shallow-ocean edge).
- **Forks** (tributaries) to depth 2: each 0.44 x its parent's length (not
  under 300), joined at offsets 0.25..0.9 along the parent, alternate sides,
  about 27 deg off, both ends inland, none within 250 blocks of another river.
- A river is ONE straight segment; it **meanders** by a warp: an offset along
  its normal = simplex(x, z) x scale (125-175) x a fade at both ends, plus a
  wiggle with distance; the column is warped too (two perlin warps).
- **Carving**: by the squared distance to the segment: bed (width 8 main, 5
  fork), banks (20, 14), a valley mask 275 wide. It only **lowers** ground to
  the bed height. **Lakes** at each river's source (30 %, 75-150 wide,
  10 deep); **wetlands** along rivers (60 %).
- **Its water is all at sea level**: the bed height is the water level less
  the bed depth everywhere; a river never steps down. There are no
  waterfalls in the river code (a separate WaterfallPopulator was not
  read). A column finds rivers by looping over its continent's networks
  (bounds boxes), no grid.

**Ours goes further** (the user's ask: rivers that flow downhill, falls in
places, joining real bodies of water):

1. **Network per continent**, in a region cache keyed by the continent id,
   built on a worker the first time any column of that continent asks. Same
   layout rules as RTF (roots to the coast, forks to depth 2-3, no overlaps),
   but rivers are **polylines** that bend toward lower ground: each step
   (32-64 studs) of a river grown from its mouth upstream picks, among a few
   headings near its course, the one whose ground is lowest-but-rising.
2. **Water level along the river.** Sample the pre-river ground (stages 1's
   height, no rivers) along each polyline. Walk from the mouth (level = sea)
   upstream: the level may rise at most a gentle gradient (setting, e.g. 1
   brick per 24 studs); where the ground ahead is higher than that allows by
   more than a **fall height** (e.g. 2.5 m), the level **steps up** -- a
   **waterfall** -- to the ground less the bank; otherwise the valley is cut
   down to the level (canyons where the ground keeps climbing). Settings:
   max gradient, fall min height, fall chance (else rapids: a run of small
   steps), plunge pool depth.
3. **Lakes as nodes**: a fork's source may be a lake (RTF's headwater lake);
   where the walk meets a basin (ground under the level), the basin is a lake
   at that level and the river leaves it by its outflow. Today's random lakes
   (`lake_level_at`) become: network lakes + rare closed basins.
4. **The column query**: a grid of the network's segments (cells of 128
   studs) -> nearest segment within the valley width -> distance, t, water
   level, bed depth, widths -> carve the bed (level - depth, profile by
   distance), banks to the terrain over the valley width, raise levees over
   small dips (a river never floats). Below the level in the channel: **water
   sources** at the level, as the sea's; caves sealed under rivers as under
   the sea.
5. **Falls come from our water**: each stretch's channel is full of sources
   at its level; at a step the upper stretch's sources reach the lip, and
   MineWater's rules (MineWater.md 4.1) run them over as falling water into
   the lower pool; the white water and splash shading is already there
   (MineWorld.md 17). The plunge pool is cut deeper at the foot.
6. **Joining bodies of water**: mouths end in the sea (a delta/estuary:
   wider, sandbars), forks join their parent at its level at the join point,
   lakes join by inflow/outflow, underground rivers (stage 2) may come out of
   cliff springs.
7. **Wetlands** (RTF): low mounded marsh along flat stretches; swamp biome
   preferred there.
8. **Far tier and map**: the coarse tier gets rivers from the same query (a
   river is under a coarse cell at far rings only if wide enough); the menu
   map draws the network lines.

Settings (Rivers tab): count per continent, fork depth, fork length factor,
main/fork bed depth, bed width, bank width, valley width, meander scale and
wiggle, max gradient, fall height, fall chance, plunge depth, lake chance and
size, wetland chance and size, delta width.

## 6. Stage 6 -- erosion and smoothing (region filter)

RTF (`tile/filter/Erosion.java`): droplets per chunk (135), lifetime 12,
volume 0.7, velocity 0.7, erosion rate 0.5, deposit rate 0.5, inertia 0.05,
radius-4 brush; then smoothing (1 pass, radius 1.8, rate 0.9). It runs on
tiles with a border; droplets are seeded by **world** chunk coordinates, so
the overlapping border makes the same droplets on both sides (its seam fix).
River cells are masked out.

Ours: a heightmap region of 256 x 256 studs at 2-stud resolution with a
64-stud border, eroded once on a worker, cached (LRU); columns read the
eroded height bilinearly. Problem to solve first: the far tier asks for
columns kilometres away -- either erode every region it touches at a coarser
resolution, or let erosion fade out with distance from the player
(heights then differ near and far: test for popping). Decide by measuring.

## 7. Stage 7 -- structures, props, zones, worm caves

- **Structure sets** (Research 6.5): data files in
  `content/base/worldgen/structures/`: spacing, separation (studs), salt,
  chance, zones/biomes, height or depth band (surface, cave floor,
  underwater, floating island), a **scanner** test (flat enough, air above,
  water on both sides...), terrain adaptation (flatten under, bury, carve
  round), exclusion from other sets, unique per zone. Towns
  (`MineBuildings.town_at`) move onto it; puzzle temples, cave ruins, island
  shrines next. Laid lazily when the player comes near, as towns are.
- **Props** (Hytale V2): positions (jittered grid / cells) -> conditions ->
  scanner -> place. Trees, boulders, fallen logs, cave crystals, log bridges
  over narrow rivers.
- **Zones** (Hytale): big procedural cells (thousands of studs), optional
  hand-drawn mask round spawn; a zone picks its biome pool, cave biomes,
  structure sets, creatures, difficulty; border distance per column fades
  biomes and keeps structures off borders. Sub-biomes (Hytale's custom
  biomes): noise patches over allowed parents.
- **Worm caves** (Hytale's node trees, Minecraft's carvers): per region,
  trees of chambers, pipes and prefab rooms from an entry; a cell tests the
  shapes whose bounds hold it (spatial hash). For dungeons through caves.

## 8. Stage 8 -- the menu and presets

Tabs: World, Continents, Climate, Landforms, Rivers & Lakes, Erosion, Caves,
Underground Biomes, Floating Islands, Ores, Structures, Zones. Each stage
adds its own tab as it lands (not all at the end). New presets replace the
old seven: Default, Archipelago, Supercontinent, Highlands, Sky Islands,
Deep Caves, Flat.

## 9. State

- 2026-12-08: plan written (this doc). Research in TerrainGenResearch.md.
  Stage 1 started in worktree `bc-tgen`, branch `terrain-gen2`.
