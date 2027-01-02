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

**The user, 2026-12-12**: see where water would run down a hill in
streams, and erode there. Erosion happens ONLY at world generation, never
from the player's water. Streams should be there when a chunk loads, not
poured in by the water's ticks (or faded in once mostly done).

How: MineWater only GENERATES sources (sea, lakes, rivers, springs) when
a section loads; flowing water is simulated, a cell a tick. But a stream
the generator makes is known in advance, as a river is: so streams are
made like the rivers (stage 5) -- smaller channels down slopes from the
drainage (cells under `river_area_km2` but over a stream threshold, and
hillside flow lines on a finer grid), their water as SOURCES at stepped
levels (each steep step a small fall), there the moment the section
loads. No timing and no fade needed. The erosion follows the same lines:
channels cut where water runs (droplet erosion along the flow, RTF's
filter below), so valleys and streams agree.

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
- 2026-12-09: **stages 1 and 2 built** (sections 10, 11).
- 2026-12-09: **stage 3 built and merged** (section 12): cave biomes, the
  sliver rule, menu tab, presets, the cost probe; the generator probes pass;
  pictures of all 8 cave biomes looked at. Open: see the end of section 12.
- 2026-12-10: the three found in the pictures fixed (section 12, "Fixed
  2026-12-10"): flooded caves hold water, the climate points re-balanced, the
  gate asks for a roofed room.
- 2026-12-11: **stage 4 built** (section 13): floating islands as a
  setting of every biome, the Floating Islands tab, a Sky Islands preset.
- 2026-12-11: stage 4 merged (main 2478e27c). Stage 5 started, nothing
  built yet. Plan in two merges: 5a a coarse height grid per continent
  (~96 m), priority-flood + flow accumulation for the network (downhill by
  construction, basins become lakes), river polylines with stepped water
  levels (falls), carving, water as sources like lakes (`lake_course` /
  `gen_fluid` in brick_fluid.cpp take a `river_course`); dry valleys go.
  Networks built on a background thread for the player's continent and its
  neighbours, synchronously only if asked before (load time). 5b: lakes as
  nodes, deltas, wetlands, map lines, the Rivers tab.
- 2026-12-11: **stage 5a built** (section 14): river networks per
  continent, stepped levels and falls, carved channels with water, the
  Rivers tab; dry valleys deleted. Next 5b (lakes as nodes, deltas,
  wetlands, map lines).
- 2026-12-13: **6b rills built, OFF by default** (section 17): they cut
  through the top course's pattern bricks (half bricks along every rill);
  next, cuts of whole bricks.
- 2026-12-12: **stage 6a built** (section 16): streams in gullies.
  Islands as a part of their own: the user wants it, deferred (section 13).
- 2026-12-12: rivers flood the dips they cross (no levees); islands: tile
  cost 71 -> 61 ms, the float rule checked (section 13); stage 6 plan
  gets the user's stream rules (section 6).
- 2026-12-11: **stage 5b built** (section 15): lakes as network nodes,
  estuaries, river lines on the map. Left of stage 5: wetlands, rivers on
  the far tier, closed basins without a river, underground rivers.
- 2026-12-16: rills cut whole bricks, on; rivers' edges whole bricks
  (17.1, 17.2).
- 2026-12-17: **islands as their own piece** (section 18): baked apart
  from the ground (per column), streamed 10 tiles out by TerrainIslands,
  the ground under them a normal top with trees. On by default.

## 10. Stage 1 as built (2026-12-09)

- `continent_value`: jittered grid cells of `continent_size_m` (12 km),
  warped (2 octaves; the fBm only reaches about a third of its range, so the
  warp is scaled x1.5 -- with 3 octaves at x2.2 the continents broke into
  archipelagos), edge = distance to the Voronoi border, minus a per-cell
  size variance, plus coast roughness (5 octaves at `coast_detail_m` 1.6 km,
  0.3 of a cell x `coast_roughness` 0.4). Value = edge / 0.45. Skipped cells
  return 0 (open ocean). Islands: their own cells (`island_size_m` 1.2 km),
  `island_amount` x 0.6 of them get a rough blob.
- Height from the control points (deep 0.10, shelf 0.22, shore 0.30, coast
  0.38, inland 0.50), plus `uplift_m` toward the middle. `land` (0 at the
  shore point, 1 inland) scales the landforms.
- Climate: `biome_scale_m` 1600 (temperature x1.5 of it), contrast, min/max,
  `climate_warp_m` 220, `climate_edge_m` 18, `coast_humidity` 0.15.
- `landforms_at`: warped cells of `landform_region_m` (1.1 km), the three
  nearest blended by `max(0, 1 - (d - d1) / blend)^2`. Steppe, Plains,
  Hills, Dales (billows), Plateau (three steps), Badlands (ridged, terraced),
  Torridonian (flat + terraced hills), Mountains (ridged multifractal,
  per-range variety, massifs), Volcano (cone + crater round its region's
  point). Biome hilliness now scales only `detail_height_m` bumps; the
  landform's `cliffs` multiplies the biome's.
- Biome rules: peaks need the mountain weight; Windswept Hills the hills /
  torridonian weight; Badlands is preferred on the badlands landform when
  warm; stony shore where a patch noise or mountains reach the coast.
- Kept for now: the dry valleys (stage 5 replaces them), far lands, cliffs,
  overhangs. Old shape params deleted; FIELD_VERSION 3.
- Measured (mine_world_probe, 12 km table): land 51 %, heights p50 0 m,
  p90 20 m, p99 53 m, max ~110 m; every biome present. Column ~2.6x the old
  cost (map preview 192 px: 45 ms, was 17; coarse 4x4 block 4.6 ms, was
  2.9); tile bakes unchanged (15-20 ms). Probe 77/77 (the pickaxe check now
  looks for a spot flat over its whole box: it had found a terraced peak).
- `tools/shots/worldgen_map_shot.gd`: maps at 70 / 17.5 / 4.2 m a pixel,
  ground and biomes, and a land / biome / height table; `--caves` for the
  cave table and a vertical slice.

## 11. Stage 2 as built (2026-12-09)

- `cave_cell` rewritten: a value-noise warp (`cave_warp_m` 6), then
  spaghetti (gradient noise, `spaghetti_size_m` 14, width swelling and
  pinching x0.5..1.7 along a tunnel), noodles (`noodle_size_m` 7, in regions
  only), cheese (`cheese_size_m` 34, from `cheese_from_m` 9 m down, Y
  squashed x1.5, a second octave for rough walls, rock pillars), entrances
  (`cave_entrances`: tunnels allowed to the surface where a 2D mask says),
  ravines with jagged walls. Every test rejects early.
- Air (worldgen_map_shot --caves, 400 columns): 12 / 18 / 16 / 13 % at
  0-18 / 18-40 / 40-80 / 80-150 m under (the old: 17 / 23 / 20 / 15).
  Evaluation cost per cell about the same as before (1.8 against 1.55 us
  with the solid_at call round it).
- **The cost is geometry**: more, smaller, twistier caves have more wall.
  40 tiles: 18.4k cave boxes (old 10.1k); deep sections 15.7 ms, 353 boxes,
  3.5k triangles each (old 9.9 ms, 179, 2.6k); surface tiles 24-28 ms (old
  15-23). Noodles off saves only ~10 % (16.9k boxes, 13.8 ms), so they stay
  at 0.25. Tried and kept out: a third cheese octave and a deeper pinch
  (more one-brick pockets, more boxes).
- Probe: the lava light check now looks for a box of solid rock to dig
  (a natural cave under it let the lava run out).
- Not yet: underground rivers and lava tunnels (they need stage 5's water
  levels), worm caves (stage 7).

- Pictures (2026-12-09, `--gate=cave`): the landing is a big lopsided
  cavern 26 m down with rough stepped walls, a hanging rock pillar and no
  grid look; `--gate=tgen` pictures now have no HUD. The slice
  (`worldgen_map_shot --caves`) shows mixed sizes, but the run table had
  1-brick-tall air as the most common run (544 of ~2350): slivers no one
  can use, two faces of wall each. Fixed by `cave_slivers` (section 12).

## 12. Stage 3 as built (2026-12-09, branch terrain-gen2)

- `CaveBiomeDef` (`GenParams::cave_biomes`, dict key `cave_biomes`, merged
  by name in presets): climate point, depth range (m under the surface),
  rock and deep rock (0: the world's), floor / ceiling covers and their
  share, spikes (material, share of 2x2-stud spots, longest; one stud of a
  spot full length, the rest half: a taper; hanging and standing), the
  cave families x (cheese, spaghetti, noodles, pillars), fluid (world, dry,
  more pools, flooded, lava pools -- a pool region takes the fluid of the
  biome at its middle; lava pools are lava sources, BrickFluid gen_fluid),
  ores x.
- The underground climate: 4 gradient-noise channels (temp, humid, weird,
  coverage) at the corners of 16-stud x 8-brick cells, kept a thread and
  blended trilinearly; surface climate mixed in by `cave_climate_influence`
  (fading to none by 80 m); `cave_banding` warms with depth; coverage
  `cave_biome_coverage` 0.45 (the rest plain). Families blend between the
  two nearest biomes; rock dithered at coverage and depth-range edges.
- First set, all from existing materials (no materials table change):
  Lush (lush grass floor, leaves ceiling and hanging leaves, pools), Dripstone
  (terracotta cream rock, red deep, clay floor, cream spikes), Crystal
  (diorite, glass ceiling and glass spikes, noodles x2.5, dry), Fungal
  (podzol floor, red leaves ceiling, pale wood stalks, all caverns), Ice
  (snow floor, ice ceiling, icicles, dry), Flooded (clay floor, every pool
  region full), Magma Depths (60 m+, dark stone, obsidian floor, lava
  pools), Deep Dark (85 m+, dark stone, dark grass floor, big caverns,
  pillars). Light, fog, sound and creature tags: not yet.
- `cave_slivers` (on): cave air with rock both above and below (one brick
  tall) is rock. A thread memo of cave cells makes the neighbour asks
  (slivers, covers, spikes) nearly free in a tile's bottom-to-top reads.
- `BrickTerrain.cave_biome_at(x, yb, z)`, `cave_biome_names()`; menu tab
  Underground Biomes; mine_world_probe `-- --gen-off=key,key` for an A/B.
- Cost (`tools/probes/cave_biome_cost_probe.gd`, off / biomes / both
  interleaved in one process, 3 rounds of 24 tiles): tiles 26.4 / 28.9 /
  28.4 ms; deep sections 16.8 / 17.9 / 17.7 ms; cave boxes a round 10645 /
  10585 / 9351 (-12 %); section boxes 337 / 328 / 301, tris 3312 / 3207 /
  2982. (Separate probe runs swung 27-42 ms a tile with heat: only the
  interleaved numbers count.) mine_world_probe PASS with both on.
- Probes (after merging main): mine_world, fluid (82/0), terrain_collapse,
  terrain_bricks, terrain_audit, jut, edge_slopes `-- --fitted`, terrain_nav
  all PASS. terrain_audit first failed: 16848 "undrawn" faces, all in Crystal
  Caves. They were drawn, as glass, which the mesher splits into its own
  `glass_mesh` that the audit never read (no generated cave had glass
  before). The audit now reads both meshes; it also takes `-- --gen-off=`
  (biomes off: 655189 exposed faces, on: 703156, 0 undrawn either way).
- Pictures (`-- --gate=tgen --caves`, seed default, 2026-12-09; peak 97 C,
  not held back): the scan found all 8 within 2000 studs (underground share:
  Ice 19 %, Dripstone 19 %, Fungal 12 %, Crystal 11 %, the others 1-2 %, plain
  35 %). Crystal (diorite, glass spikes), Dripstone (cream and red tapered
  columns), Magma (dark stone, obsidian floor) and Fungal (red leaves
  ceiling over a pool) each read as their own place. Found (fixed below):
  - Flooded shows no water: a big room is no closed pocket, and pools only
    fill closed pockets (pool_compute), so "every pool region full" seldom
    shows. Needs flooding that does not ask for a closed pocket.
  - Lush, Flooded, Magma and Deep Dark are 1-2 % of the underground (their
    climate points / depth ranges are far out); Ice and Dripstone take
    most. Re-balance the climate points.
  - The gate picks rooms near the top (Ice 6 m under, a crevice to the sky;
    Lush open to the sky): it should ask for a roofed room.
  - Deep Dark's picture had Crystal's glass in it (the two-biome blend at
    an edge) and white holes far off (deep sections not yet built there).
- Fixed 2026-12-10:
  - FLOODED CAVES hold water. A flooded region (by the biome at its middle)
    has a water table: the topmost flooded region of a column up to 3 bricks
    under its top, one with a flooded region over it full. Every cave cell
    under the table is water (cave_pool_water; no closed pocket asked), and
    a cell of it that would touch dry air beside or under it -- a region not
    flooded, a lower table, open air -- is rock: a barrier, as Minecraft's
    aquifers have. fluid_probe 12 finds a flooded region, primes it and
    checks it: 1931 water cells, 0 beside or over dry air, 0 units moved in
    30 ticks. Lava pools stay closed pockets.
  - Climate points spread round the middle (Ice far out at -0.9: shallow
    caves run cold; Deep Dark not cold: deep ones run warm). Share of the
    underground by depth, seeds 1337 / 424242, before -> after:
    2-25 m Ice 18-21 -> 9-12 %, Flooded 1 -> 6-7 %, Lush 6 -> 9 %;
    25-60 m Flooded 1-2 -> 4 %; 60-85 m Magma 1 -> 7-8 %;
    85-130 m Magma 7-8 / Deep Dark 14-16 / Crystal 12-13 -> 14 / 13-14 /
    10-11 %. Each biome a band allows now has 3-14 %; plain stays ~60 %.
    (A scratch script read cave_biome_at over 1500 columns x 2-130 m.)
  - The gate asks for a room under a roof: rock over the spot and 4 spots
    8 studs round it, 4+ bricks under the surface there; waits 240 frames
    (was 150) before a picture. New pictures (peak 97.1 C, not held back):
    Flooded a flat sheet of water over the cavern floor with spikes out of
    it; Lush and Ice roofed (Lush over a pool).
  - Not changed: the blend of two biomes at an edge (Deep Dark with
    Crystal's glass) is by design; light, fog, sound and creature tags
    still to do.

## 13. Stage 4 as built (2026-12-11, branch terrain-gen2)

- **Where**: a jittered grid of island spots, `sky_density` a km² (25:
  one spot in 200 m square), one grid a layer (`sky_layers` 2, each
  `sky_layer_gap_m` 24 m higher, amount x0.55 and size x0.8 a layer). A spot
  holds an island by the amount (`sky`) of the **biome under its middle**
  (one column_base there, kept a thread), times `sky_amount`; the island
  takes that biome's `sky_size_m` (radius), `sky_size_var`, `sky_height_m`
  over the ground (varied by `sky_height_var`), and its top / under / stone
  materials (over water's edges a land biome's by climate; snow over the
  snow line). Not blended over climate as the plan said: each island is
  one biome's, whole. Defaults: Jungle 0.35, Windswept Hills 0.3, Meadow
  0.25, Badlands and Stony Peaks 0.2, Snowy Peaks 0.15, Dark Forest 0.12,
  Savanna 0.1, Taiga 0.08, Dry Ocean 0.05 (big ones), the rest 0.
- **Shape**: an ellipse (aspect 0.7-1.3, turned), warped by gradient
  noise, its rim ragged (`sky_erosion`); a flattened dome on top with
  bumps; under it `sky_underside` flat (a slab), tapered (a lumpy cone
  `sky_thickness` x 0.7 r deep) or spiky (tapered + stalactites from 2x2
  stud spots). Pure in (x, z): each column asks the 3x3 spots round it a
  layer (kept cells), noise only inside an island's reach.
- **The column**: up to two runs of courses (`BColumn::sky_lo/hi`, merged
  where they touch, the two highest kept), always 12 courses over all the
  ground can reach (overhang band, jagged surface), so no ground rule needs
  to know them: `biome_cell` answers island cells first. `bound_p` grows to
  the top run: every scan down from it (surface_plate, trees, the fluid's
  tops, generated_tops) finds the island top. `ground_bound_p(c)` is the
  ground's bound for scans that want the ground.
- **Kept off islands**: the coarse far tier draws the ground under them
  (`ground_plate`; a heightfield made an island a pillar down to the
  ground); cliff springs scan the ground only. Island tops get trees
  (surface_plate) and the top-course fit (generated_top).
- **Sky light** (MineWorld.md 18): an island is no roof. The sky floor
  walk starts under an island's bottom (the underside was black, read as
  a cave). `sky_near` (kept spots, no noise) keeps the column decision to
  the columns near an island.
- **Waterfalls**: a spring source in the air beside an island's top, in
  hashed columns (`sky_falls` 0.3: 1 in 333 columns; only rim columns
  have one), with springs on. MineWater runs it over the edge.
- Menu: the Floating Islands tab (globals, then each biome's amount,
  size, variation, height). Preset: Sky Islands (amount x2.5, density 35,
  3 layers, plains/forest/ocean islands too).
- `BrickTerrain.sky_island_at(x, z)` -> (runs, top run's bottom, its top).
  mine_world_probe: islands exist (1.2 % of columns), runs solid, air under
  them, the surface is the top, none when off. `--gate=tgen --sky`: the
  three nearest islands from beside, under and over.
- **Cost**: plain tiles unchanged (33.5 / 36.4 ms on / off, interleaved,
  3 rounds of 12 tiles). **Island tiles 71 ms against 33**: the tile's mask
  reaches from the ground's skin up over the air gap to the island's top,
  and every pass after the sample works the whole box. Under the 120 ms
  limit and on workers, but open: an island as a part of its own (as B1
  split the skin from the underground) would bake it at its own height.
- **Cost, 2026-12-12**: the tile sample no longer asks a cell in the air
  between the ground and an island (`ground_bound_p` .. `sky_lo`): island
  tiles 61 against 33 ms (was 71), interleaved, 3 rounds of 12. Where the
  rest goes (per tile, on / off): sample 36.5 / 24.1, faces 17.5 / 5.7,
  regions 19.9 / 6.8, colliders 6.0 / 2.5, cave pieces 6.4 / 2.8;
  triangles 13.0k / 6.3k. It is the island's own bricks -- about a second
  ground surface -- not the air. Smaller would need fewer faces (the spiky
  underside is most of them) or the island as its own part. **The user
  (2026-12-12): islands should be a separate piece; deferred till later.** Done 2026-12-17 (18).
- **Islands follow the bricks' rule** (the user, 2026-12-12): a loose group
  of `float_cells` (500, Bricks tab) or more stays where it is, smaller ones
  fall once an edit reaches them (TerrainRegions.md 11, with the fitted
  bricks). Islands are generated ground, so nothing new: a generated island
  is thousands of cells and stays; bits cut off one fall.
  terrain_collapse_probe: a shaft dug into an island's middle lets only a
  stray cell fall (plain and `--fitted`).
- Open: island far meshes (the
  coarse tier does not draw them; past the near tiles they are gone);
  island shadows on the far tier. **2026-12-17: islands are their own piece
  (18), streamed 10 tiles out; past that still none, and no shadows.**

## 14. Stage 5a as built (2026-12-11, branch terrain-gen2)

Not RTF's straight segments to the coast: a DRAINAGE network, so rivers run
downhill by construction.
- **Per continent** (the column's continent cell, `BColumn::cont_cx/cz`):
  a grid of 128 m cells over a square 2.5 continent cells wide; a cell is
  land when its continent is this one and its pre-river ground
  (`column_base`) is over the sea. Priority-flood from the sea (filled
  level, FIFO on flats): every land cell gets the neighbour it drains to;
  the drainage is counted down the flow; a cell draining `river_area_km2`
  (0.5) or more is river. Built by the first thread that asks (~40 ms a
  continent: the ground only on its land), the others wait; kept until the
  params or seed change. The map preview draws none (a dozen continents a
  zoomed-out map; its lines are 5b's).
- **Levels**, from the mouth (the sea's top course) upstream in flood
  order: rise at most `river_gradient` (0.012) a metre; where the ground
  less a course stands higher than that by `river_fall_m` (2.5 m) or more,
  the level steps up to it -- a fall, halfway along the segment; else the
  channel cuts down (canyons); where the ground is under the level, banks
  are raised (levees).
- **Segments** (a river cell to the one it drains into, centres jittered)
  in 64 m buckets; a column warps its point (`river_meander`) and takes
  the nearest within reach: channel (width from the drainage, 3 to 14 m;
  bed 1-3 courses under the water), banks (`river_bank_m`, one course over
  the water: cut down or raised), valley (`river_valley_m`, eased back up
  to the ground). Channel and banks keep the noise's top (the lake flag),
  take the River biome (sand bed, gravel banks), no overhang band; caves
  are sealed 4 courses under them (and under lake bowls).
- **Water**: `river_level_at` (the column's `river`) joins `lake_course`
  in BrickFluid: sources up to the level over the bed, as a lake's (so
  rivers need water and lakes on). At a fall the upper stretch's sources
  meet the lower's channel; MineWater pours them over.
- Deleted: the dry valleys (`valley_depth_m`, `valley_width`,
  `valley_scale_m`); "Dry River" is "River".
- `BrickTerrain.river_at(x, z)`; mine_world_probe: rivers on the spawn's
  continent, water over its bed, never under the sea's top, held by its
  banks (6 of 708 sampled columns spill, at joins). `--gate=tgen --rivers`
  pictures a channel and a fall.
- Cost: river tiles 33.4 against 29.4 ms (rivers off), plain tiles the
  same (37.8 / 37.8), interleaved, 3 rounds of 12.
- Open: the spawn's continent drains in small basins (its largest 1.5
  km²), so rivers are short there (**2026-12-20, 19.4: its coast is ragged,
  bays on every side; the flats' tie-break helps a little, the rest is the
  start threshold, left at 0.5 km² for now**); falls only where the ground climbs
  2.5 m more in one 128 m cell than the gradient allows (rare on gentle
  land); no lakes as
  network nodes yet (a river crosses a filled depression on levees), no
  deltas, wetlands, map lines; the far tier does not cut rivers.

## 15. Stage 5b as built (2026-12-11, branch terrain-gen2)

- **Lakes as nodes**: cells the priority flood filled to one level (a
  depression) that a river runs through, two or more of them, become a
  lake: an ellipse over the cells (plus a third of a cell round), its level
  a course under the lowest column of its rim (every column the edge
  passes, as the old lakes' rule), its bowl cut 1-4 courses under it. The
  rivers through it take its level; the rivers above it start from it;
  the outflow leaves by its channel. Only with `lakes` on (their water is
  BrickFluid's lake_course, and so is the rivers'); a rim at the sea makes
  none. Two to four a continent on the default world.
- **Estuaries**: a river's last three cells to the sea are up to 1.9x
  wider.
- **The map** (`gen_preview`) draws rivers and network lakes when zoomed in
  to 32 studs a pixel or closer (a few continents' networks, 0.4-0.7 s a
  480 px map); farther out none. The network cache is keyed by the params
  too and keeps 32, so the map's copies do not throw the world's away.
- Probe: the river check runs with lakes on (5762 sampled channel and lake
  columns, 16 spill beside, at joins).
- **Fixed 2026-12-12**: a lake's ellipse was its filled group's bounding
  box, and a long flat filled run along a valley made a lake of most of it
  (rivers and lakes on ~10 % of the default world's columns, 70 % near the
  spawn; the gate's scan crawled). Now a hollow 2+ courses deep, its middle
  one of its cells, an ellipse of its area (at most 260 m); about 2 % of
  the columns are rivers and lakes. mine_world_probe guards the share.
- **Far tier (5c)**: a coarse cell within a third of its size of a channel
  or a network lake takes water's colour (`river_near`): rivers show past
  the near tiles as lines of cells (`--gate=tgen --rivers`, tgen_river_far).
- Pictures (2026-12-12): river, fall, far view as wanted. Found: where a
  river crossed a dip, its raised banks stood over the land like an
  aqueduct. **Fixed**: ground under the river's level beside its channel
  (within its reach) is flooded at that level and keeps its own top -- a
  marsh pond the river runs through (the first wetlands). Water columns
  on the probe's sample 2160 -> 5473, spill beside 16 -> 36 (at a flood's
  edge, where the reach ends; MineWater runs it off as flowing water).
  Open: far cells tinted for water stand at the bank's height (light blue
  blocks); a flood's outline follows the segments' reach (straight edges
  in places). **2026-12-20: both fixed (19.2, 19.3).**
- Left of stage 5: wetlands; rivers on the far tier (a coarse cell hits a
  narrow channel only by luck); closed basins with no river (still the
  old random lakes); underground rivers out of cliff springs.

## 16. Stage 6a as built (2026-12-12): streams

The user's rules (section 6): streams where water would run down a hill,
erosion there, both only at world generation, the water there when the
ground loads.
- The river network (section 14) goes on under a river's threshold, down
  to `stream_area_km2` (0.07 km², about 4 cells of 128 m): those cells
  are STREAMS. Width from `stream_width_m` (1.1 m) at their source up to a
  river's at the river's start; one course deep; banks 1 m.
- A stream's water follows the ground: its level is the ground less a
  course at each cell (no gradient cap, no big falls -- the lerp along a
  segment rounds to one-course steps: cascades), and in a column never
  over that column's own ground (`min(L, ground - 1)`): where it crosses a
  side slope it runs lower, and nothing beside it is flooded or raised (it
  may spill a little, as a brook does). A stream column at the sea line is
  the sea's.
- Its GULLY is the erosion along the flow lines: a V cut from a course over
  the water back up to the ground over `stream_valley_m` (10 m at a
  river's start, 40 % of it at the source). Generated with the world, so
  there when the ground loads; the water is sources, as a river's.
- Menu: a Streams section on the Rivers tab. `--gate=tgen --rivers`
  pictures one (tgen_river_stream: a brook in its gravel bed by the spawn).
- Probes: all 8 pass; mine_world 7093 water columns sampled (rivers,
  lakes, floods, streams), 36 spill. edge_slopes' lake search now skips
  river and stream water (lake_top answers those too).
- Next (6b): droplet erosion of the slopes (RTF's filter, section 6),
  or more streams on steep ground (the 128 m grid sees a hillside as one
  or two cells: a finer grid for slopes).

## 17. Stage 6b as built (2026-12-13): rills -- whole bricks and on since 2026-12-16 (17.1)

The user's idea (2026-12-12), done in the generator: see where water would
run down a slope, cut the bricks under it, the water there when the ground
loads; cuts 1-2 bricks wide, near the player only in effect (pure in x, z;
the far tier skips them: `NoRills` in the coarse builders).
- **Patches** of 256 studs with a 96-stud margin, on a 4-stud grid of the
  ground as rivers and streams left it (sample points jittered a stud or so
  so 45-degree grid lines do not show). Routed by a priority flood from the
  patch's edge and its water (a steepest-lower-neighbour rule died on every
  terrace: brick-stepped ground is all flats and pits); drainage counted
  down the flow. A cell draining `rill_cells` (20 cells of 4x4 studs) or
  more, on a fall of a course or more to the next cell, cuts the line to it
  1 course deep (2 where four times as much drains), 1.2 / 2.1 studs wide.
  A patch takes ~14 ms; kept 256, built by the first thread that asks.
- **Water**: a course under the rim (a 1-course cut stays dry), and a course
  under every dry neighbour's plain ground; no water over the bed, a dry cut.
  Columns beside a rill keep the plain top (no brick-jagged surface, no
  overhang band), so that cap is the real ground. Found on the way: asking
  `biome_column` for the neighbours inside the generator deadlocked (a
  thread in the jagged surface's hook waiting for a patch another thread
  built through the same hook): the plain ground only.
- Probe (`mine_world_probe`, rills on): on the steepest 600-stud square near
  the spawn, water columns 2606 -> 2887, 61 beside them lower (some of it a
  wet stretch running into the dry cut below it, which is wanted).
- **Why off**: `jut_probe` with rills on -- surface bricks end whole 793 of
  899 pieces bad, a brick across a step breaks as one 35 of 60. A cut 1-2
  studs wide slices through the top course's pattern bricks (2x4 and the
  like), leaving half bricks along every rill. Off, jut passes (0 of 204,
  60 of 60). Rivers' and streams' channel edges may do the same where they
  cross the probe's ground (not seen yet).
- **Next**: cut WHOLE top-course bricks along the rill -- the pattern
  library knows each brick's footprint (the jagged surface's hook); a rill
  touching a brick cuts all of it. `smooth_top` (the pattern's depth bands)
  must then ignore rills, or a brick depends on itself.
- Menu: Rills on the Rivers tab (on/off, drainage to start).


### 17.1 Rills cut whole bricks -- on by default (2026-12-16)

- **The rule** (terrain_biomes.cpp, the rill section's comment): the patch
  now marks each column's cut depth and a RING (within `RILL_RING` = 5 studs
  of a cut: any pattern brick touching a rill lies in it; no overhang band
  there). `smooth_column` no longer cuts: its top stays the noise's, so
  `smooth_top` -- the pattern's depth bands -- never sees a rill (and runs
  under `NoRills`, so the surface hook never builds or waits on a patch).
  The brick-jagged surface does the cut: `surf_brick` answers `RILL_AIR` for
  any brick with a cell over a rill column's bed (its noise top less the
  cut), whatever else it touches; the columns it covers drop with it, so a
  rill is whole bricks wide.
- **No ground over a taken brick**: everything under a column's top is
  ground, so a column whose top a standing brick raised kept a cell of the
  rill's brick under it (486 of 2562 rill bricks kept a piece). A ring
  column's top now goes under the lowest taken brick within 8 courses.
- **Banks cave in**: a brick resting on a taken one, wholly in the ring and
  partly ground, is taken too (down `CAVE_DEPTH` = 6 courses under each
  column's noise top: a pure function of the brick). Else the brick over the
  cut kept a piece where its columns dropped (193 of 1038 surface pieces).
- **Bed and water** (`ground_core`, `rill_water`): the rill's own line is its
  gravel bed; columns its bricks took keep their own top (grass down the
  notch). A 2-course rill's water is a course under the lowest rim it
  touches, held by every neighbour that keeps none: a neighbour the rill took
  counts as holding its own only if, asked one step further, it has water.
  `river_level_at` answers ring columns from `biome_column` (only BrickFluid
  and probes ask it). With the surface hook off, a rill column is cut alone
  (`rill_cut_plain`, as 6b did). Caves are sealed 4 courses under a ring
  column's top.
- **Locks**: unchanged rules (17's comment): a patch build asks
  `smooth_column` only; nothing in `smooth_column` or under it calls the hook
  or `biome_column`.
- **Numbers** (default world, seed 424242): jut_probe's 48 tiles have 3046
  rill columns (6.2 %); 26 % of the surface's columns sit lower than with
  rills off (whole bricks and caved banks; most of the jagged surface's
  pieces are near rills). jut_probe passes with rills on: 0 of 2562 rill
  bricks keep a piece, surface 7 of 688, steps 60 of 60 (the step check now
  leaves out loose tops -- gravel, sand -- which break as 1x1 by design).
  Fitted mine_world_probe: water 2606 -> 2835 columns on the steep square,
  64 spill (5 % allowed), 0 floating. A patch ~12 ms, as before.
- **Rivers' and streams' edges**: their channel and bank columns kept the
  noise's top (`lake`), so bricks across their edges were cut too (near the
  spawn 35 of 35 over the water, 25 of 63 at or under it -- a wide
  stream's, as it turned out). Rivers: whole since 17.2; streams: still so.
- Pictures: `--gate=tgen --rivers` -> tgen_river_rill_side / _above: a
  gravel thread down a notch of whole grass bricks.
- Known, not rills': the fitted mine_world_probe's "sky light pass under 60 %
  of a tile's bake" reads 63-65 % on this PC on main too.

### 17.2 Rivers' edges whole bricks (2026-12-16)

- **Which columns**: a river's channel and banks (and a network lake's
  bowl) are `chan` now: still `lake` (the caves' seal, no rill there), but
  the jagged surface no longer leaves them. Each carries `chan_w`, the
  water's top course there (on a bank, the channel's beside it). A
  stream's channel and banks stay as the noise has them (below).
- **The rule** (`surf_brick`): the majority, as any brick. At or under the
  water of a channel column it touches (`wl`): (1) touching ground outside
  the river's columns at its course (a network lake's rim, a valley where
  the bank is thin) it stands -- that ground holds the water and has none
  to take; (2) a brick under one that stands stands too, asked up through
  the river's columns only, else the columns under the upper brick kept a
  piece of it under the water. So a channel's edge moves a brick either
  way: a bed filled to the water's top is dry, a bank whose brick the water
  took is wet.
- **Water** (`ground_core`, `chan_water`): a `chan` column under `chan_w`
  by its bricks holds water at `chan_w`, no higher than any neighbour that
  keeps none (asked one step further, as the rills'). `river_level_at`
  answers `chan` columns from `biome_column` with the surface hook on (only
  BrickFluid and probes ask it). Hook off: as before.
- **Streams stay**: a stream is a course deep and 1-3 m wide (a brick or
  two), its water a course over each column's own ground. Tried whole: down
  a slope the bricks raise a bed a course here and drop a bank a course
  there; holding the water dried the stream (steep square 2606 -> 893
  water columns), letting it follow its bed spilt it (541 of 2158). So
  their edges keep pieces (jut_probe: 48 of 72 across the water's edge);
  the user's call (2026-12-16): leave them so, rather than widen streams.
- **Numbers** (seed 424242, surface on): rivers grid 7093 -> 6664 water
  columns (-6 %: filled beds and wet banks about even, filling a little
  ahead), spill 37 -> 47 (2 % allowed), 0 standing over their bed. jut_probe
  checks a river's edges (at most 3 % pieces): 0 of 144 at the nearest
  river (a network lake's shore; its rim was the last 5 pieces before the
  hold rule). (17.1's "river" numbers were a wide stream's: the probe now
  tells them apart.) New probe API
  `BrickTerrain.river_kind(x, z)`: 1 river, 2 stream, 0 neither.

## 18. Islands as their own piece (2026-12-17, branch tgen-rills)

The user (2026-12-12, again 2026-12-16): islands should be a piece of their
own; with it, seen further off, and the ground under them a normal top
(grass, pattern bricks, trees). Before, a tile with an island baked ONE box
from the ground's floor up to the island's top (13): the island was the
column's top, so the ground under it was drawn as cut faces (a cave floor),
with no top pieces and no trees, and past the near tiles the islands were
gone (the coarse tier draws only the ground).

- **The split is per column** (`island_cap`): a column's islands start at
  its lowest island plate (`sky_lo[0] * 3`); the ground tile owns the plates
  under it, the island piece that plate and those over it -- a block laid on
  an island is the island's, one under it the ground's. Per column, so a
  hill beside an island never forces the two into one box. `BColumn.ground_p`
  keeps `bound_p` from before the islands raised it, so `ground_bound_p` is
  the ground's own bound and the ground tile's window stops there (it
  reached up to the island's bottom before: the air gap sampled for nothing).
- **The bake**: `BrickTerrain.build_island(tx, tz)` runs build_tile's whole
  bake with a thread-local part (`t_part` 1): `sample_tile` takes the window
  from the tile's lowest island plate (one guard plate of air under it, not
  owned) to its highest island bound, the other part's plates air. Every
  cache a surface bake keys by its tile keys by `piece_key` (the generated
  cells, the packs, the region cache and its kept parts); the fit's
  generated tops follow the part (`brick::bake_part`). A column with no
  island over it has nothing in the piece: its pieces and top box are
  dropped (its "top" was the window's floor: a floor in the sky). The
  ground keeps live cells only where its window holds no island plate
  (readers take live cells as the column's cells); an island piece keeps
  none.
- **Reads by part**: brick finding (`find_brick_cell`, `find_bricks`), the
  collapse survey and rain (`rain_top`) read the island piece's top course
  where the cell is an island's (`brick::part_at`, `PartScope`);
  `surface_plate` stays the highest (the island's top), and
  `BrickTerrain.ground_surface_plate(x, z)` is the ground's under it.
- **Streaming**: `TerrainIslands` (scripts/terrain/terrain_islands.gd), a
  child of the mine world beside TerrainDeep: the island pieces of the
  tiles in a square of `radius` 10 tiles (112 m; `-- --island-radius=N`)
  round the eye, against the ground's 3 detailed (5 kept). A tile asks
  `island_window` on a worker first -- the island spots, no noise
  (`sky_near_rect`, then `sky_near` a column) -- and one without islands is
  kept as none. Colliders within the ground's collide radius; studs,
  scatter and details within their ranges; no sun shadow (the ground's is
  baked, as before). An edit's box (and its light box) rebakes the pieces
  whose islands it reaches; falling-piece holds as TerrainDeep's.
- **Trees under islands** (`Trees.scatter`): where a tree spot has an
  island over it, the ground under it grows one too, at its own jitter (the
  felling key is x, z), where the island's underside clears the tallest
  tree (19 courses and a brick).
- **On by default**; `-- --no-island-pieces` in the mine world (and
  `BrickTerrain.set_island_pieces(false)`) is the tall tile as before.

**Numbers** (island_piece_probe, seed 424242, 12 island tiles, 3 rounds
interleaved, a new field each bake so nothing is kept):

| | tall tile (off) | ground + island piece (on) |
|---|---|---|
| bake, ms a tile | 27.3 | 10.4 + 14.9 = 25.3 |
| live cells kept, 12 tiles | 6.1 MB | 0.9 MB (the ground's; none for islands) |
| triangles | 116.4k | 117.0k |
| top pieces | 2958 | 5965 (the ground under the islands has them now) |
| studs | 17.7k | 13.5k (that ground was a cave floor, studded more often) |

**Probes**: `island_piece_probe` (new): island_window finds every island
tile and none where no island is; the ground bake draws nothing in an
island's run, the island piece nothing (triangle or box) under its lowest
island plate; the ground's top under an island is the ground's; both parts
pass the audit (every exposed face drawn, no air in a box, every touched
cell collided); off is as before. The generator probes pass with it on.

**The walk A/B** (2026-12-18, editor closed, nothing else running; heat
not logged on this PC). `--gate=stop --walk --stop-mobs --stop-isle`: the
walk starts 40 m before the nearest island (126 m from the spawn) and
passes under it; `--stop-isle` waits for the near tiles and island pieces
first. On / off / off / on:

| | on | off |
|---|---|---|
| GPU median, last 4 s | 3.8 / 3.9 ms | 4.0 / 3.9 ms |
| triangles, most | 0.63 / 0.61 M | 0.56 / 0.56 M |
| frames over 25 ms | 7 / 9 | 6 / 6 |
| main thread mean | 2.88 / 3.03 ms | 2.55 / 2.75 ms |
| frame mean | 17.44 / 17.44 ms | 17.24 / 17.29 ms |
| streamed in before the walk | 4.8 / 5.0 s | 2.7 / 2.7 s |

On draws 14 island pieces (bake mean 42 ms on a worker, worst frame for
them 1.3 ms). The pieces cost about 0.3 ms of main thread and a few
frames over 25 ms; the GPU is the same, with islands now in view out to
10 tiles. Every run has one ~360 ms frame near frame 500, all in draw,
on and off alike: not the islands'. The plain walk (`--walk`, no island
on its route) is the same on and off (GPU 4.4 / 4.6 ms, 9 / 9 frames
over 25 ms).

## 19. Hitches, far rivers, flood edges, short rivers (2026-12-20, branch tgen-rills)

The four open points of sections 13-16 (HandoffTerrainGen2 8, item 3).

### 19.1 The generator's first asks off the main thread

A river network (~30-80 ms a continent) and a rill patch (~14-21 ms) are
built by the first thread that asks. Counted now on the main thread
(`BrickTerrain.gen_stalls()`: builds, waits, their ms and the script frames
that asked; the stop gate prints them, loading and moving):
- Loading: 1 network and 51 patches (~1 s) -> 1 network and 4 patches
  (`_find_spawn`, behind the load).
- Moving (`--gate=stop`, 8 s at 50 m/s): 32 patches, 724 ms -> none.

They came from the TREES (`Trees.scatter` out to 420 m, past the tiles the
workers bake) and the sea CURRENTS (a region's start point on land). And the
trees cost more than the patches: a cell's scatter was 20-250 ms on the main
thread, most of it `BrickFluid.lake_top` per grid point (its river answer
asks the jagged surface near water). So:
- **Tree cells scatter on workers** (`TerrainTrees`, 2 at a time; a cell
  waits for its scatter, then places on the main thread as before;
  `-- --trees-main` is the old way, the A/B). Same trees (748 / 750 on the
  walk, a cell still pending at its end).
- **Currents**: a region's river networks, rill patches and lake regions
  are built on a worker first (`GenWarm`, `BrickTerrain.warm_gen`).

| | before | after |
|---|---|---|
| walk (`--walk --stop-mobs`): frames over 25 ms | 9 | 0 |
| walk: worst frame | 152 ms (trees 146) | 21 ms |
| walk: main thread 99th | 24.6 ms | 6.8 ms |
| fly (50 m/s): frames over 25 ms | 46 | 19 |
| fly: main thread mean / 99th | 10.4 / 109.6 ms | 4.0 / 9.1 ms |

(The fly's remaining slow frames are draw and streaming at 50 m/s.)

### 19.2 Far river cells at the water

The far tier's cells near a channel or network lake took water's colour at
the ground's height: on the banks, light blue blocks over the land.
`river_near` now gives the water's course too; the blocky builder draws such
a cell at the water (or its ground, if lower), the smooth one lowers the
cell's corners to it first, so its neighbours slope down into the channel.
`--gate=tgen --rivers` has a low far view (`tgen_river_far_low`: a river
200-400 m off from 40 m up). On the default world most far rivers already
lay in their valleys: a modest change, the blue shelves on the banks gone.

### 19.3 Flood edges that wobble

A flood (15: ground under a river's level beside its channel) reached the
segment's reach and stopped there: a straight line across a dip, often a
long one. Now:
- A river segment's flood may reach `RIV_FLOOD_EXTRA` (20 m) past its
  reach (its buckets hold it that much further), to a wobbling line between
  the banks' edge and there (a 16 m noise, 30-95 % of the way out).
- Past that line, ground within a course of the water is a dry SHORE a
  course over it (its own top: grass beside a marsh); deeper ground stays as
  it was (the water spills there, as at the reach before, along a wobbly
  line).
- `BrickTerrain.river_kind` answers 3 for flooded ground; `--gate=tgen
  --rivers` pictures a marsh from above (`tgen_river_marsh`,
  `-- --marsh-at=x,z` for one place).

On a marsh by the spawn's southern river (seed 424242, a 180-stud map) the
long straight edge is gone; flooded columns 9984 -> 10107 (the extra reach
in, the shore out). mine_world_probe: 7173 channel columns sampled, 39
spill beside (before: 36 of 5473 -- the same rate).

### 19.4 Rivers on the spawn's continent

Measured (`BrickTerrain.river_stats(x, z)`: the continent's land, largest
basin, mouths, river km, longest river):

| seed 424242 | land | largest basin | river mouths | rivers | longest |
|---|---|---|---|---|---|
| spawn's continent (0, 0) | 45 km² | 1.5 km² | 12 | 6.1 km | 0.9 km |
| (0, -1) | 58 km² | 5.2 km² | 18 | 18.7 km | 2.6 km |
| (-1, 0) | 61 km² | 5.2 km² | 18 | 15.1 km | 1.9 km |

The map shows why: the spawn's continent is ragged, bays cut into it on
every side, so its land drains in short runs to the nearest bay. Two
causes were ruled out: no river ends on a neighbouring continent's land
(0 such mouths), and the flats (the course rounds gentle land to wide
flats, which the flood shared out first come, first served from every
coast) are only part of it.
- **The flats' tie-break** (`river_tie`, on): on a level, the priority
  flood takes the ground's unrounded height, plus a tilt of
  `river_tilt_m` (2 m) over kilometres, before arrival order. It never
  lets a level run uphill. Largest basins 1.5 -> 1.8, 5.2 -> 5.7, 5.2 ->
  4.8 km²; the longest rivers 0.9 -> 1.0, 2.6 -> 2.9, 1.9 -> 2.6 km.
  Same build time (30-33 ms). mine_world_probe: 7581 channel columns
  sampled, 75 spill beside (1 %; 39 of 7173 without it -- at joins). On
  the Rivers tab: "Flats drain by the land's own lie", "Land's tilt over
  kilometres".
- **The start threshold** is the real lever, and a choice for the user:
  `river_area_km2` 0.3 makes the spawn's longest river 1.3 km, 0.2 makes it
  1.7 km, but doubles and triples the rivers everywhere (mouths 12 -> 26
  -> 40 on the spawn's continent; 18 -> 28 -> 44 next door). **Now 0.3**
  (the user, 2026-12-20). The stop walk from the spawn: 0 frames over 33
  ms, worst 21.6 ms; trees on it 748 -> 962 (the same spawn). Pinned down
  with `-- --gen-set=river_area_km2=0.5,river_tie=false,river_tilt_m=0`
  (generator settings over the world's for one run) and `--stop-lakes`
  (the held cells' tree spots split by ground, water and biome): the old
  settings give 748 again; the threshold alone moves little (986 at 0.5
  with the tie, 962 at 0.3); **the flats' tie-break** is it. The ground
  takes the same spots (6678 / 6681); the River biome (bank and flood
  columns, tree chance 0) under the walk's trees went 1587 -> 740 spots,
  and the ground it gave back is mostly Taiga (+301) and Birch Forest
  (+176), chance 0.5 each: the old flats spread one river's flood wide
  through that forest.

### 19.5 Trees on far floating islands

Islands are drawn only near the eye (`TerrainIslands`, 10 tiles, ~112 m),
trees out to the tree reach (~180 m, streamed to ~220 m), so a far
island's trees stood in the air. `Trees.scatter` flags a tree standing on
an island (`"isle"`, from `sky_island_at`, island pieces on); with
`TerrainTrees.isle_shown` set (the mine world: `TerrainIslands.drawn_at`)
such a tree is held back and placed only while its island's piece is
drawn, taken away when it is not (every 10th frame). A felled one is
forgotten. The stop gate prints the counts: the island walk (`--stop-isle`)
8 shown, 7 held, 0 shown with no island drawn.


## 20. The cave noise on a coarse grid (2026-12-20, branch coarse-caves)

A tile nobody had drawn cost ~13 ms to sample (`terrain_stream_bench_probe
-- --stages --sky`, new desktop), most of it the generator cell by cell:
the caves' noise (warp, spaghetti, noodles, cheese, ravines) asked again for
every brick. Those fields are smooth (7-120 m across, a cell is 0.35 x 0.42
m), so they are now worked out at grid nodes 4 studs x 3 bricks apart and
blended between them (trilinear; `cave_node` / `CaveAt`, terrain_biomes.cpp),
as the underground biomes' fields already were (`ug_sample`).

- On the grid: the warp's 3, the spaghetti's 3, the noodles' 3 (region and
  both sheets), the cheese's 2, the ravines' 3 (region, line, jagged width),
  the stone patches' 2 (granite / diorite / gravel). Still a cell: the cave
  pillars (4.5 m: the grid would blur them) and the shallow entrances' 2D
  mask (shallow cells only).
- Each node is a function of its place and the generator: every reader and
  thread agrees (the live cells, solid_at, the survey, the drawing).
- A thread keeps 8192 nodes and the last block's eight corners; a cell blends
  only the fields it asks.
- **It changes the world**: caves move by up to a few cells at their edges.
  Saved mine worlds made before it were deleted (the user, 2026-12-20).

| 98 tiles, `--stages --sky` | before | after |
|---|---|---|
| sample, mean | 13.0 ms | 9.6 ms |
| a tile, mean | 22.5 ms | 19.0 ms |

Shape (`cave_shape_probe`, three places, 48 x 48 studs x 70 bricks): cave air
by depth 3.59 / 7.42 / 19.84 % before, 3.61 / 7.58 / 19.90 % after; air cells
touching rock 18.7 % vs 18.9 %. Slices side by side match but for a cell or
two at the edges.

What is left of a sample: the columns' 2D noise (~3.5 ms, `biome_column`),
the underground biomes' rules (~1.2), the rock's ores and patches (~1.4).
Measured by switching each off in turn, not by timers in the cells: timers
cost as much as what they timed.

Checks (2026-12-21): terrain_audit, terrain_collapse, terrain_bricks,
terrain_hash, terrain_nav, terrain_vis, mine_world, fluid (90/90),
cave_sight, cave_biome_cost, mine_buildings, wiring_bore all pass;
terrain_probe has its two known failures, the same on the code before;
`--gate=collapse`, `--gate=handover` pass; `--gate`'s flight 15.4 s, detail
held 883 of 900 frames, as before. (`--gate` then stops after
mine_night.png and never quits -- the code before does the same.)

## 21. Where a new tile's time goes; the columns kept (2026-12-21, branch perf-deep)

**Measured with a sampling profiler** (`tools/sampler`: it starts Godot,
walks each busy thread's stack about every millisecond, and names functions
and lines from the library's .pdb; build the library with `pdb=yes`). The
switch-one-part-off method of 20 is still the way to get a part's ms; this is
for finding the parts. On the bench's 4 x 81 tiles (`--stages --sky`), of
`build_tile`:

| part | share |
|---|---|
| the sample (`sample_tile`) | 57 % |
| -- its columns (`column_base` under `smooth_column`) | 24 % |
| -- caves (`cave_open`, the coarse grid of 20) | 14 % |
| -- the rock (`stone_at`) | 8 % |
| the sky light (`sky_light_pass`) | 27 % |
| faces (`mask_faces`) | 9 % |

**A column was worked out about four times a tile.** Counted: a tile's sample
needs 36 x 36 = 1.3k columns and asked `biome_column` 1.3k times,
`smooth_column` 2.4k (the jagged top's cache misses, the rills' and rivers'
water asking neighbours) and `column_base` 3.1k; after the sample the sky
light asked 1.9k more, each from scratch.

**Kept now**: each of the three levels a thread, 64 x 64, one slot per
(x mod 64, z mod 64) -- a tile and its margin never push themselves out.
Keyed by the settings (their address), the seed, the generator's epoch (read
before the column is made) and t_no_rills; the epoch is bumped by every
change of settings, pattern library or hook, as the jagged caches already
relied on. Built tiles are the same: a hash of 75 tiles' arrays and 4800
columns' tops matched with the caches on and bypassed, fit off and on.

| 98 tiles, `--stages --sky`, three runs each | before | after |
|---|---|---|
| a tile, mean | 20.3 ms | 19.1 ms |
| sky light, mean | 6.2 ms | 5.3 ms |
| sample, mean | 10.4 ms | 10.2 ms |

(A pdb build; the sample's own columns are mostly new, so the gain is the
sky light's.)

**A thread's caches are freed when it ends.** They were plain pointers made
on first use and never freed (~3 MB a thread if it touched them all: the
jagged caves' 1.3 MB, the cave nodes' 0.8, the jagged top's 0.6). Threads
that live for one call -- the collapse survey's prefetch (TerrainCollapse.md
8.5), the cave sight's section crew -- left theirs: 800 surveys at fresh
places grew the process from 414 to 796 MB; now 402 to 454. The pattern
view each thread keeps (terrain_fit) is freed too; it held the library.

**The flight (`--gate=flight`) on this PC**: its slow frames are drawing, not
the world -- each prints the clock's parts now (FrameClock) and the
pipelines compiled in it. 6-8 of 900 frames over 33 ms, worst 42-50 ms,
draw 30-46 ms with the GPU at 0.4-5 ms, no pipelines compiled, the world's
own parts under 1 ms. The test window holds 60 fps even with
`--disable-vsync`, so a frame a little over 16.6 ms shows as 33. Frames of
100-300 ms seen earlier were other chats' runs beside it (and the profiler
itself, which stops the main thread to read it).

Left, largest first: the columns' own noise (~15 % of a tile -- a coarse
grid as the caves' would change the surface); the sky light reading a ring
of columns past the tile that its neighbours read again (~4 %); loading the
mine world -- generating 5.2-5.9 s, the item icons 7.0-7.8 s.

Checks (2026-12-21): terrain_audit, terrain_collapse, terrain_bricks,
terrain_hash, terrain_nav, terrain_vis, mine_world, cave_sight,
mine_buildings, fluid (90/90) pass; cave_biome_cost reports as before;
`--gate=collapse` passes (worst survey 95.9 ms, was 114), `--gate=handover`
passes.

**A crash at quit, after this (found 2026-12-21).** With the columns kept,
`--gate=load` crashed as it quit in 7 of 24 runs (0 of 36 before): a null
read inside the engine on a worker. The tree scatters still in flight call
the mine world's chance and variant callables, and the world was freed
under them -- TerrainTrees' `_exit_tree` did not wait for them, nor did the
mine world for GenWarm's warm-ups (the currents'). Faster ground let the gate
reach its quit while they ran. Both are waited for now: 0 of 48.

## 22. Loading the mine world; plain far ground (2026-12-21, branch load-time)

**Where the load went** (`--gate=load`, this PC, ~11.8 s to running smoothly):
the engine 0.7 s (a bare project's `_ready`); compiling the game's scripts
~4.5 s (the autoloads reach 230 scripts through `TestWindow` ->
`PlayerCamera` -> aim assist -> guns -> space station, the menu host 87
more, the mine scene 101 more: 416 scripts, 154k lines, most of which the
mine world uses); generating 4.5-4.8 s, of which the far tier 3.0 s (its
blocks' bakes waited for on the main thread), settling the near tiles
0.8, the player 0.2, the water 0.2, the spawn 0.15; then ~1.1 s until
frames run smoothly. The item icons' "6-7 s" is mostly that wait: their own
main-thread cost is 0.45 s (the 8,096 models made in `_ready`).

**The far tier's samples were the cost**: each far cell asked the ground's
exact top -- the brick-jagged rule, a river's water rule, rills -- for
ground a kilometre off. The user's call: the first ring (LOD 1) stays
blocky and brick-exact; past it, no tiles and no slopes.

- `BrickTerrain.set_coarse_plain(true)` (the mine world): blocks sampled at
  the coarse-smooth step or coarser are PLAIN (`build_coarse_plain`): a
  smooth sheet, heights from `far_plain_top` -- the column's noise height,
  unrounded, its biome's top material; a lake's bowl or a river's channel
  keeps its course -- a smooth normal at each corner (sampled a step past
  the block, so neighbours agree), one colour a cell, rivers as before.
  CUSTOM0.g = 32: under the shader's far rules, so no flat lighting, ramp
  shade or course lines; lit as ground.
- The mine world sets the coarse-smooth step to ring 2's at the current
  Distant Ground Detail (8 studs at High, 16 Medium, 32 Low) whenever it
  makes a tier, so LOD 1 stays blocky at every detail. `-- --far-blocky`:
  blocky at every ring, as before; `-- --far-smooth=N`: the old terraced
  smooth from step N.
- **Not waited for**: `generate` makes an empty tier and starts the real one
  as `_far_next`; `_follow_far` bakes it over the first frames (2 ms of the
  main thread a frame) and swaps it in, as at a re-anchor. `-- --far-wait`:
  waited for, as before. `--gate=load` prints when the far ground came in.

| `--gate=load` | before | after |
|---|---|---|
| generating | 4.5-4.8 s | 1.5-1.6 s |
| far ground in, after generating | (in it) | 0.7-0.8 s |
| far ground waited for (`--far-wait`) | 3.0 s | ~0.3 s |
| start to running smoothly | ~11.8 s | ~9.0 s |

`--gate=flight`'s far-away picture with both (the far tier 71k -> 83k
triangles: four corners a plain cell); the flight itself as before.
## 23. Island undersides, rills, far islands, the ground's 1x1s (2026-12-21, branch tgen-rills)

The user (2026-12-21): too many 1x1 bricks, on islands "nearly half or more"
and the underside "nearly all 1x1": smooth it and change its design; draw
the far islands; cut the rills back by about half.

### 23.1 Island undersides terraced (`sky_underside` 3, the default)

Measured first (`tools/probes/island_split_probe.gd`, seed 20261116, the
first 8 island tiles round the spawn, the mine world's fill): 27 % of the
bricks 1x1 and 27 % 1x2 -- one stud wide, 54 %, their ends 1x1 squares from
below; 40 % of neighbouring underside columns stepped a course or more
(the spiky drips: 2x2-stud spots, the lumpy cone at 7 m).

Now an upside-down stepped bowl: the underside's d asked at each 2x2's
middle (a step runs along brick seams), held to rings at least 4 studs wide,
each ring's depth rounded to a step of whole courses (about 3), a slow lump
(17 m); in the middle (d < 0.55) a hanging block on 8 % of a 4x4-stud grid,
2-6 courses. Menu: Islands, "Terraced".

| underside | bricks | underside bricks | 1x1 under | steps 0 / 1 / 2+ courses |
|---|---|---|---|---|
| spiky (old) | 3908 | 1855 | 25 % | 457 / 343 / 191 |
| terraced | 3451 | 983 | 12 % | 687 / 2 / 302 |
| flat | 2477 | 1013 | 13 % | 840 / 148 / 3 |

The step faces (sides) went 1468 -> 1883 bricks, 22 % 1x1 (cut pieces:
23.3). Pictures: `--gate=tgen --sky` (`tgen_sky_<k>_under.png`).

### 23.2 Rills halved: `rill_cells` 20 -> 40

jut_probe's tiles: 3046 -> 957 rill columns (2562 -> 857 bricks taken).
mine_world_probe's rill check: 3546 -> 3497 water columns on its square.

### 23.3 The ground's 1x1s: where they sit

brick_split_probe (seed 424242, 8 tiles): 26 % of visible bricks 1x1 (7 %
by area), every one a piece of a pattern brick the ground cut (none
whole). A cut brick is already split into the biggest shapes that fit --
inside its own footprint (`PatternView::split`). Each 1x1's four sides in
its course: air on 2 sides (a step's outer corner) 1306 of 2646 (49 %);
air on 3-4 sides (one-column bumps, one-stud ridges) 282 (11 %); beside
another 1x1 across a seam 396 (15 %); the rest 662. So a refit across seams
reaches about 15 %, a despeckle 11 %; the corners (half) come from the
ground's contours jogging one stud at a time.

### 23.4 Far islands and island shadows

`BrickTerrain.build_far_island(tx, tz, step)`: a tile's islands as boxes, a
`step`-stud sample (the column's highest run), top, underside and the
sides a neighbour does not cover, far-ground shading (CUSTOM0.g 128).
`TerrainFarIslands` streams them on workers round the eye out to 40 tiles
(~450 m; 4 studs to 24 tiles, 8 past), a node a tile with islands. Drawn
where no near piece is (`TerrainIslands.drawn_at`); where one is, kept as
SHADOW ONLY: every island casts the sun's shadow (the near pieces cast none).
`-- --no-far-islands`, `-- --no-island-shadows` for A/Bs.
Island walk A/B (`--stop-isle`, one windowed run at a time): main thread
mean 3.56 ms on, 3.78 off; 85 far island tiles (13 shadow only), bake mean
0.8 ms. The tile checks (`island_window`) run in the workers' batches: on
the main thread, 5,445 tiles cost ~0.7 ms a frame. mine_world_probe's
first tile bake 50 ms on, 38 off (the far bakes share the pool; limit
120). Pictures: `--gate=tgen --sky` shows islands far off in the sky
(`tgen_sky_1_far.png`). Not yet seen in a picture: the islands' shadow on
the ground (the casters are there; the shadow reach is SUN_SHADOW_M or the
detail's edge).

**Open:** the island walk's first moving frames hold a draw stall of 1.0-1.4
s (12-20 and today, with far islands on or off; 0.36 s on 12-18): not this
section's, not yet looked into. The ground's 1x1s (23.3): a refit across
seams and a despeckle are the user's pick; the step corners need a choice.
Block light across from an island piece to the ground; the visibility
steps (HandoffTerrainGen2 4, item 5).

## 24. The ground's grid and the course offset (2026-12-21, branch tgen-rills)

The user (2026-12-21): step edges on the 2-stud grid as well as the refit
and despeckle (23.3).

- **`ground_grid` 2** (GenParams; 1, per column, stays the default): a
  column's base (height, biome, materials: `column_base`) is its 2x2
  block's, the even corner's; so is the overhang band's noise. Rivers,
  rills, caves stay per column. Alone it did nothing for the bricks: with
  the fit on, the brick-jagged surface decides every top by the pattern's
  bricks (`surf_brick`), and within a 2x2 block 26 % of neighbouring tops
  still differed (8 % with the fit off, from 30 %).
- **The cause of the step faces' slivers: the running bond's course offset
  was 7** -- odd courses' seams on odd studs, even courses' on even studs,
  so a step's edge along one course's brick cut the next course's one stud
  from its seam. Tried 6 (`FitParams.offset`).

brick_split_probe (seed 424242, 8 tiles; `--grid=`, `--offset=`):

| | visible bricks | 1x1 (not sand/gravel) | one stud wide | bricks a tile |
|---|---|---|---|---|
| grid 1, offset 7 (old) | 10443 | 2705 | 54 % | 1587 |
| grid 1, offset 6 | 9648 | 2348 | 52 % | 1488 |
| grid 2, offset 6 | 9387 | 2221 | 50 % | 1471 |
| grid 2, offset 8 | 9399 | 2231 | 50 % | 1473 |

So -18 % 1x1s, -10 % bricks. The step corners' 1x1s (air on two sides)
barely moved (1335 -> 1266): not the offset or the grid; not found yet.
The refit across seams would reach the 1x1s beside a 1x1 (204 now).
**Not kept (both back to the old defaults: `ground_grid` 1, offset 7),
the user to decide.** With them the probes broke: offset 6 -- jut_probe
"surface bricks end whole" (17 of 369 pieces) and "a river's edges end
whole" (36 of 105), edge_slopes_probe `--fitted`: no shore plates and no
round plates on the surface at all, 23 pieces off their rule; grid 2 --
terrain_nav "a field at the spawn has room to walk" (203 nodes), and a
lake's shore gets no wet tiles. Those rules were built round offset 7 and
per-column tops. `--gen-set=ground_grid=2` and brick_split_probe's
`--grid=` / `--offset=` keep the A/B.

## 25. The columns' noise on a coarse grid; the finished columns kept wider (2026-12-21, branch coarse-columns)

**The grid.** What a column takes from noise far wider than a stud -- the
continent, the landforms and their mix, the climate, the cliff mask, the
biome patch noise, the ravines' region and line -- is made at the nodes of
a 4-stud grid (`COL_G`, `column_fields`) and blended between the four round
the column; the continent's cell is the nearest node's. What is sharp is
still worked out per column from the blend: the terraces, the course, the
biome's pick, the hills' and taiga's small top patches (value noise at 8-11
m), the overhang band. A thread keeps 64 x 64 nodes. The river network
samples on the nodes (its 128 m grid, moved under 2 studs), so a sample is
one node, not four.

**It changes the world, a little** (6 places 192 x 192 studs, every stud;
and every 16 studs over 6 x 6 km): the top course of 2.6 % of columns moved
(0.9 % of the survey's), by 0.09 bricks on average; 97.4 % by none, 1.3 %
by one; 0.2 % by six or more -- a cliff's riser a stud to one side. The
biome changed in 0.02-0.04 %.

**The finished columns are kept 128 x 128 a thread** (was 64): the sky light
reads SKY_PAD (17) past the tile all round, 66 x 66 columns, which pushed
itself and its neighbour's out of 64 (~2.4 MB a thread that makes tiles).

| 98 tiles, `--stages --sky`, alternated with main | main | after |
|---|---|---|
| a tile, mean | 19.8-20.1 ms | 18.2-18.5 ms |
| median | 17.2-17.3 ms | 14.8-15.7 ms |
| sky light | 5.3-5.4 ms | 4.3 ms |
| sample | 10.6-10.7 ms | 10.0-10.3 ms |

(Other chats' runs were on the machine; the two rounds they spoiled are left
out.) Of what the columns' noise still costs, nearly all is the rill
patches' samples, already a node apart (4 studs): their count, not the
blend, is the cost.
## 26. Islands in bricks bigger than 1x1 (2026-12-21, branch tgen-rills)

The user (2026-12-21): mostly bricks bigger than 1x1, "so we can actually
have everything connect via studs properly"; islands the worst case.

- **The whole island on the 2-stud grid**: `sky_column` asks the rim, top
  and underside at each 2x2's middle (the underside already was, 23.1).
- **Island cells laid with an even course offset** (`ISLAND_OFFSET` 6,
  terrain_fit.h; the ground keeps 7, 24): `PatternView::brick` moves an odd
  course's library brick by the difference (the library's bricks carry its
  own offset -- without that, 35 % 1x1s: bricks that did not hold their
  cell). Which cells are island: `brick::island_cell(x, yp, z)` -- the
  column before the jagged surface plus its island runs (`part_at` asks the
  full column, whose jagged surface asks these bricks: a loop that crashed).
  `PatternView::rect` lets a brick take only its own part's cells and keys
  its cache by part.

island_split_probe (seed 20261116, 8 island tiles):

| | bricks | 1x1 | 1x2 | 2x2 | 2x4 | 2x6 |
|---|---|---|---|---|---|---|
| spiky (old) | 3908 | 27 % | 27 % | 21 % | 23 % | 2 % |
| terraced (23.1) | 3451 | 20 % | 27 % | 22 % | 28 % | 3 % |
| + the grid | 3416 | 16 % | 29 % | 24 % | 29 % | 4 % |
| + the even offset (now) | 2261 | 0 | 0 | 43 % | 51 % | 6 % |

Every island brick two studs wide or more: tops, sides and underside.
The ground's bricks are unchanged (brick_split_probe: 10443 visible, 1587 a
tile).

## 27. Flooded ground took seconds a column (2026-12-21)

Beside a river, in ground its flood covers, one column could take 12-34 s
(default seed: (-2256, 1824), (-2208, 1968), (-2928, 1872)); a tile there
would have held its worker for minutes. Found by `mine_load_probe`, which no
longer ended.

**Why.** By 17.2 a brick under a river's water asks the bricks standing on it,
each of those the ones on them, up to the water's top. The answers were kept
only in `SurfThread::bricks`, 8192 slots: two bricks sharing a slot pushed
each other out, and each lost answer was its whole tree again.

**Now** an answer one brick gives another is also kept in a map
(`SurfThread::asked`), which loses nothing within a question. It stays from
column to column, for one seed and epoch, and is emptied between questions
past ASKED_MAX (32768) answers. The ground is the same: every row of
`surface_plate`, `generated_plate` and `river_kind` hashes that the old
library finished (220 rows, 40 columns a dense row, 128 a sparse one) matched.

| (other runs were on the machine) | before | after |
|---|---|---|
| worst column, 6 dense patches and the probe's 48-stud grid | 34 s | 0.15 s |
| `mine_load_probe` | not done in 170 s | 43 s |

What is left of a lone far lookup is its rill patch (6b: ~12.5k columns, some
15 ms, then kept for its 256 x 256 studs).

## 28. The ground's 1x1s are cave walls; the island walk's stall (2026-12-22, branch tgen-rills)

The user (2026-12-22): look at the ground's many 1x1s, and the island walk's
draw stall (23.4, open).

### 28.1 Where the ground's 1x1s are

brick_split_probe (seed 424242, 8 tiles) now splits the corner 1x1s (air on
two sides in their course, 23.3) by the air beside them: **1253 of 1346 are
cave walls** (the air under ground), 88 open step or cliff faces, 5 both.
Three in four drawn bricks of a surface tile are under its top (cave walls),
and the caves are cut cell by cell from the noise: the brick-jagged caves
(TerrainRegions.md 14.9) that keep or cut a cave edge's pattern bricks
whole have been off since 2026-12-03 (+44 % a new tile, the old machine).

| brick_split_probe | jagged caves off | on (`--jagged`) |
|---|---|---|
| visible bricks (8 tiles) | 10513 | 7349 (-30 %) |
| 1x1 (not sand/gravel) | 26 % (2729) | 9 % (659) |
| one stud wide | 55 % | 19 % |
| under the top: pieces | 75 % | 7 % |
| a tile: bricks / triangles | 1590 / 6838 | 1210 / 5730 |
| 2x4 by count / area | 23 / 48 % | 52 / 63 % |

The surface is the same either way (surface pieces 58 %, one stud wide
45-46 %): the step corners left there are the odd course offset's (24).

**Cost** (`terrain_stream_bench_probe -- --fitted --stages --sky --sections`,
this PC, three alternated rounds each, one light gate run of another chat
going):

| | off | on |
|---|---|---|
| a new tile, mean | 21.6-22.3 ms | 24.9-25.0 ms (+15 %) |
| median | 18.1-18.8 ms | 20.9-21.7 ms |
| its sample | 9.2-9.6 ms | 13.1-13.3 ms |
| a deep section, mean | 12.5-12.9 ms | 16.0-16.1 ms (+27 %) |

**Checks with it on**: mine_world, terrain_collapse, terrain_bricks,
terrain_audit, jut, terrain_nav pass; edge_slopes `--fitted` fails one:
"caves' two- and three-course steps get tall slopes" (0; 1280 off). With
the caves on the bricks, a cave's step is a pattern brick's edge, and the
running bond's odd offset (7) puts the seam between two columns on every
other course only: a step is one course, never two or three, so the tall
slopes have none to stand on (the one-course slopes go 8937 -> 11023).
**Switched on, 2026-12-22, the user's call** (`bricks.jagged_caves`,
worldgen_presets.gd; `--no-jagged` for the old caves). Saved mine worlds'
caves differ at their edges. The edge_slopes check now asks for tall cave
slopes only with the rule off (on, it prints the count and says none are
expected: it asked for steps the bond no longer makes).

### 28.2 `island_cell` kept a column

Island cells take their own course offset (26); `brick::island_cell` asked
nine island cells (sky_near) and the column's runs on EVERY pattern-brick
lookup -- the fit, the jagged surface and the jagged caves: ~10 % of the
bench (the sampler, 21). Now each thread keeps a column's lowest island
plate (4096 columns, keyed by seed and the generator's epoch). Same bricks:
brick_split_probe 10513 visible, island_split_probe 2261, no 1x1. Bench, a
new tile 23.5 -> 21.6-22.3 ms (fit on, jagged caves off).

### 28.3 The island walk's stall: the old far ground, gone

The walk's 1.1-1.4 s draw frame (`--walk --stop-isle`, frame ~500, no
pipeline compiled, far islands on or off) does not come any more (two
walks: worst frame 61 and 64 ms). With `-- --far-blocky --far-wait` (the far
ground as before 22) it is back: 350 ms at frame 506, draw 336. So it was
the old blocky far rings, which the plain far ground past LOD 1 (22,
branch load-time, merged 2026-12-21 16:08 -- just after the last walk that
stalled) took away.

## 29. The bond's bricks both ways (2026-12-22)

The user: "make sure the pattern has bricks going in different directions
not all just lined up perfectly". The running bond (TerrainRegions 15.1)
laid every course of a 3-course layer as rows of 2-deep bricks one way --
even layers along x, odd along z -- so a flat course was parallel rows and
a cliff face three courses of long sides, then three of ends.

- **`bricks.bond_turn`** (worldgen_presets.gd, 0.5; `-- --bond-turn=X`):
  `build_running` tiles each course's 16 x 16 square on its 2-stud grid
  (`MixCourse`, terrain_fit.cpp) with 2x2, 2x4 and 2x6, each long brick
  along the layer's way or turned across it, `bond_turn` of them turned.
  **No four bricks meet at one corner** (no cross joint -- the rows' rule
  that rows side by side never share a seam, for bricks both ways), first
  empty cell first, depth first, a 20000-placement budget (all 384 courses
  tile well inside it; rows if one ever does not). 0 gives the old rows.
- **No seam over a seam is kept by construction:** every brick still sits
  on even studs of its course's square and odd courses are still shifted 7,
  so each course's seams lie on the other parity to the courses over and
  under it, whichever way a brick runs.
- **Measured** (region_fit_probe `-- --bond`, three 5 x 5 areas): the
  library 2x4 65 / 2x2 16 / 2x6 19 % (rows 61 / 22 / 17), 5068 long
  bricks turned (~44 %); bricks a tile 9387 -> 9156; seams over seams
  9.0 -> 9.3 a 1000 joints (cut pieces); the lookup 0 wrong.
  brick_split_probe (seed 424242, 8 tiles): visible 7349 -> 7223, 1x1 9 %
  either way. island_split_probe: 2248 bricks, no 1x1.
- **Cost:** the library 1.1-1.4 -> 27-32 ms once at world set-up (debug);
  a new tile the same or less in alternated rounds (busy machine, debug:
  70.7 / 42.8 rows against 44.6 / 38.6 both ways).
- **Checks:** edge_slopes `--fitted`, mine_world, terrain_collapse,
  terrain_bricks, terrain_audit, jut, terrain_nav, fluid all pass. jut
  first failed one brick of 60 "across a step": a 2x4 with gravel in two
  covered cells of its course, which the game rightly breaks as 1x1s
  (loose is always 1x1); the probe now leaves out bricks with loose cells
  in their course, not only on top (passes 60 of 60 both ways).
- **Pictures:** region_fit_probe's wall (user://dev/region_fit/1.png: long
  sides and ends mixed in every course); `--gate=look --look=above` (grass
  and stone from above, user://dev/mine_look_above_*.png).
- Saved mine worlds' bricks change their layout (not their ground).

## 30. Caves the walker fits in (2026-12-22)

The user: "the caves are nearly all too small for the player to actually
walk through". The walker is 4 bricks tall (1.68 m) and 0.7 m (2 studs)
wide (planet_walker.gd).

**`cave_walk_probe`** (new; `-- --set=key:value` for a generator
parameter, `--no-fit` for the noise caves): three places, 80 x 80 studs
from 3 to 64 bricks under the top, the game's bricks (jagged caves). Of the
cave air, the share some standing spot (2 x 2 studs x 4 bricks of air over
ground) covers ("fits"), and 3 x 3 x 5 ("roomy"); standing spots joined a
stud over within a brick up or down into walks, by floor area.

**What was small: the tunnels (spaghetti).** The caverns (cheese) were
walkable (92 % of their air fits) but start 9 m down; near the surface the
tunnels are all there is, and only half their air fitted the walker (a
third roomy; the shallow place 22 %, no walk over 9 m^2). Two causes in the
noise: the tunnels were SQUASHED (their noise 1.4 x quicker up than across:
wider than tall, where the walker is taller than wide), and they PINCHED to
half their base width along their length. Wider tunnels alone (width 0.5 ->
2.0) fit 81 % but carve 5.6 x the air.

**Changed** (GenParams defaults, terrain_biomes.h; new `spaghetti_squash`,
`spaghetti_pinch`): `spaghetti_size_m` 14 -> 26 (every tunnel wider and
taller, fewer of them: the size scales a tunnel and its spacing alike),
squash 1.4 -> 1.0, pinch 0.5 -> 1.2. Tried (tunnels alone, fits / roomy /
air): squash 1.0 or 0.8 alone 59-61 / 46-49 / 4.0-4.4 %; pinch 1.0 alone
48 / 29 / 5.7 %; size 20 or 26 alone 64-71 / 48-59 / 3.7-4.1 %; size 30,
squash 1, pinch 1 86 / 80 / 6.2 % (the shallow place's walks smaller);
**size 26, squash 1, pinch 1.2: 84 / 74 / 7.3 %, walks over 10 m^2 91 %,
pockets 4 %.**

All families (the default world):

| | before | after |
|---|---|---|
| cave air of the rock | 8.8 % | 12.7 % |
| fits / roomy | 78 / 71 % | 88 / 81 % |
| standing spots in walks over 10 m^2 | 74 % | 89 % |
| the shallow place: fits, biggest walk | 21 %, 9 m^2 | 82 %, 227 m^2 |

The noodles (thin passages, 0.6 % of the rock, deep only) are unchanged.
`--gate=cave` lands STANDING 8 m down. **Saved worlds keep their caves:**
a world's settings carry every generator parameter, so one made before
this has `spaghetti_size_m` 14 and no squash or pinch; the mine world gives
it the old 1.4 and 0.5 (mine_world.gd, before set_gen_params), so its digs
and builds still meet the caves they were made in. New worlds get the
walkable tunnels.

## 31. Calm ground (2026-12-22)

The user: "the slopes and angles, tiles, rocks, grass, etc ... all just
seem way too random and probably too much". Each was a roll a piece: a
step's slope in runs of 4 studs (40 % none, else steep, gentle or curved
by a hash), one top brick in five smooth (TILE_CHANCE), a detail tile on
one cell in 28, rocks and tufts on one eligible cell in 22, each rock's
colour of three.

**`BrickTerrain.set_calm_ground`** (`g_calm_ground`, brick_terrain.cpp; on
by default; the mine world's `-- --busy-ground` and edge_slopes_probe's
for the old rolls; part of the region cache's key). The choices follow
slow fields over the ground (`calm01`, one octave of value noise):

- **Slopes:** a stretch of ground (28-stud field) takes ONE style, in runs
  of 8 studs: about half the ground bare (1 run in 20), the rest its style
  in 7 runs of 10 -- steep, gentle, or (the top 12 %) curved. Corners and
  tall slopes follow the runs (step_choice). The caves' pieces use the same
  choice.
- **Smooth tiles:** whole bricks in patches (18-stud field over 0.73),
  about one in nine; no extra detail tiles.
- **Rocks and tufts:** clusters (22-stud field: none under 0.5, up to one
  cell in 9 at the peaks); a cluster's rocks one colour (30-stud field).

edge_slopes_probe `--fitted`, 15 tiles, busy -> calm: slopes 2257 -> 1487,
gentle 186 -> 68, curved 134 -> 16, corners 702 + 551 -> 412 + 320, tall
461 -> 298, detail tiles 77 -> 0, cave pieces 5448 -> 3547. Pictures:
`--gate=look --look=eye [--busy-ground]` (user://dev/mine_look_eye_*.png).

**Cost of 30 and 31 together** (terrain_stream_bench `--fitted --stages
--sky --sections --edge-slopes`, against `--old-tunnels --busy-ground`,
two alternated rounds, quiet machine): a new tile 25.8 / 25.8 ms old,
26.3 / 25.7 new; a deep section 16.5 / 16.4 old, 16.2 / 15.8 new. None.
Probes: edge_slopes `--fitted`, mine_world, terrain_collapse,
terrain_bricks, terrain_audit, jut, terrain_nav, fluid, cave_sight pass.

## 32. Smooth land, and walking over steps (2027-01-01)

The user, after the ramps (TerrainRegions.md 14.13): not sold on ramps at
all; "we really need to smooth out the terrain as we have so many jagged
features"; walking over a tile throws the camera up and drops it again.
Bricks stay bricks: nothing changes shape because its neighbour went.

### 32.1 What was jagged

Measured by `--gate=ramps` (tools/shots/ramps_gate.gd `_bumps`): 256 x 256
studs, how often a step is undone within 3 studs, in 10 m walked straight.
A map of where: `user://dev/ramps_bumps_<tag>.png`.

| | seed 7, a lowland | seed 11, a river valley |
|---|---|---|
| the default | 0.55 | 0.66 |
| jagged surface off | 0.48 | - |
| overhangs off | 0.16 | 0.48 |
| cliffs 0.3 (not 0.85) | 0.06 | 0.66 |
| all of Smooth (32.2) | 0.01 | 0.24 |

- **Cliffs over ~all land** (TerrainRegions.md 15.11) and the **overhang
  band** on them and on every mountain flank: most of it on low land.
- **The brick-jagged surface**: teeth a stud or two out of every step's edge.
- **Rills**: cuts a stud or two wide down the hillsides.
- The height's own noise was NOT it: averaging it alone changed little.
- What is left in the valley is the river's stepped water and its banks.
- `ground_grid` 2 (24) made no visible difference; not used.

### 32.2 The preset "Smooth"

content/base/worldgen/smooth.json: `smooth_ground` 2, `cliff_amount` 0.3,
`rills` off, `bricks.jagged_surface` off, `slopes` off. The other presets and
every world already made are as they were.

- **`smooth_ground`** (GenParams, 0-4, 0 off): the height a cubic B-spline
  over every n-th node (4 studs each), before the terraces; and overhangs at
  the cliffs only, not whole mountain flanks.
- **Written in the settings only when on.** A plain world's saves are named by
  a hash of its `gen` settings: a key more in the defaults would lose every
  older world its edits. Any new GenParams key must do the same.
- **`slopes`** (a world's setting, not `gen`: drawn only): the surface's own
  slopes and corners; `BrickTerrain.set_world_slopes`. The caves' too since
  later that day (the user: "Remove cave slopes"); their spikes are the same
  ones with it on or off, and a slope the player puts down is drawn.
- The menu's Continents tab has both ("Smooth land").
- **The terrain test starts in it** since 2027-01-01 (the user). Gates and
  the plain scene keep Default, whose places and numbers they were made for;
  `-- --preset=Default` opens the old world, its save as it was. `--seed=`
  goes with either.

### 32.3 Walking over steps

The body goes over a course in one physics tick: 0.42 m in 1/30 s, with the
eye fixed to it. Now the eye is late (`StepEase`): `Pawn.stepped` sums what
was walked up or down in steps, and the first two courses of a drop walked
off, and the camera makes it up on a critically damped spring. Slopes, lifts,
jumps and landings are as before; so are the body and where it can walk.

Two more found by walking the real player (`--gate=ramps --on-foot`):
- Coming down off a step the body **ducked in the air** (the next brick was in
  front of its feet) and stood again. It no longer does.
- An air crouch's eye snap was taken a tick before the feet moved: the view
  **jumped 17 cm down and back**. Snap and height are now blended with them.

Fastest the eye goes up or down, walking Smooth (seed 7): 10.7 -> 2.0 m/s up
the hill, 6.0 -> 3.0 across it (the feet: up to 14). pawn_probe checks a step.

**Checks**: pawn, pawn_weight, planet_walk, boat, float, mine_world, edge_slopes
(also `--fitted`), terrain, terrain_bricks, terrain_collapse, terrain_audit (the
three also `--fitted --no-jagged-surface`), jut, terrain_nav, fluid, aim_assist,
loadout, inventory, kit_save, content_packs pass. `--gate=collapse --seed=7`
fails "pieces draw their studs" on Smooth (44 of 63) and on the default ground
(47 of 58, and four more): not this change's, not looked into.
**Not measured**: frame times.

## 33. "Something feels off": black corners on the steps (2027-01-01)

The user, on Smooth: better, "but just feels off, im unsure if its the lighting
or the generation". Pictures with one thing changed at a time
(`--gate=ramps --preset=Smooth --hill=0,0,0,1 --feel`, morning and 9:36):

- **The ground casting sun shadows** (off since MineWorld.md 11): little
  change; the steps are one brick high. Left off.
- **Contact shade** (SSAO, Options > Global Illumination): a clear gain in
  depth; the player already has it on.
- **Dark smudges in the inner corners of steps, in every picture**: a fault.
  A piece's side was drawn whole if any of it showed; the end inside the next
  brick read no light, and the black ran out over the part in view. Now only
  the stretches with air in front are drawn (`shown`, build_tile), the laid
  plates' lips too. `step_light_probe` (new), six tiles of Smooth: open side
  triangles with a dark corner 588 of 5486 -> 77, near bricks' faces 346 of
  2399 -> 44. The rest was beside ground one brick thick with a cave
  under it (the spawn is over one): the corner's blend took in the cave's
  cell past the edge. A corner now blends only the cells joined to the one
  before its own face (`corner_cells_seen`): 0 and 0.

Of the generation: every slope is one-brick steps at an even pitch in one
green, so hills read as contour lines. Not changed.

**Cost** of this and TerrainRegions.md 15.15 together (2027-01-01,
`terrain_stream_bench_probe -- --fitted --sky --no-jagged-surface`, three
alternating rounds, no other Godot): a new tile 21.7-21.9 -> 22.4-22.6 ms mean,
worst 127-128 -> 128-129.

## 34. Hills that are not contour maps (2027-01-01; on in Smooth since 2027-01-02)

The user, after 33: "please see what could be done about generation". An even
hillside is one-brick steps at an even pitch, in one green, with round gravel
patches that take no notice of the land. Three things, each on its own:

- **`shelves`** (GenParams, 0-1; `shelf_m`, a bank's height): level ground and
  short banks, the bank's place in each rise wandering with a slow noise
  (`shelve`, after smooth_height). Fades out from a slope of 0.65 to 1.15 (a
  bank there would be a wall) and by the shore. 1.68 m was too little to see;
  3.36 m (8 courses) at 0.9 reads from afar.
- **`steep_rock`** (GenParams): windswept hills' rock and gravel where the
  ground is steep, not in patches of their own.
- **`patches`** (a world's setting, drawn only; `-- --patches=0.8`): drifts of
  lighter, darker and straw-warm green over the grass (`green_patch`), the far
  ground's too. Towards blue as well it went mint.

All in the settings only when on, so no older world's save changes its name;
every other preset bakes byte for byte as before.

**In Smooth since 2027-01-02** (the user: "yes please all three"): shelves 0.9,
shelf_m 3.36, steep_rock, patches 0.8. Other ground, so a save of its own. The
Smooth from before is the preset **"Smooth (old)"** (`smooth_old.json`), with
the very settings it had, because they name its save (`20261116_355f80dc`):
do not add a key to it. `smooth_worlds_probe` holds both to that. The menu has
the four settings under Smooth land (Continents tab); turned off they leave no
key behind (`worldgen_presets.gd` `tidy_gen`), so the world is the one it was before them.
The shelves need `smooth_ground` on.

Seed 20261116's spawn, 256 x 256 studs: a step undone within 3 studs 0.02 ->
0.03 times in 10 m (still smooth to walk); level runs between steps 5.6 -> 4.9
studs, their spread 1.35 -> 2.08 of the mean. A tile's bake: no difference out
of the noise (three runs each way, 24.8-33.9 ms with, 26.8-28.5 without).
break_hole, step_light, mine_world and terrain_audit pass with all three on.

Pictures: `--gate=ramps --contact --wide --hill=0,0,0,1` with `--preset=Smooth`
and `"--preset=Smooth (old)"`.

## 35. Caves: cramped and sharp (2027-01-02; both changes on in Smooth)

The user: "the caves feel very cramped and sharp ... much wider and larger or
less jagged?" `--gate=caves` (new) measures every place to stand 5-45 m down
within 220 studs of the spawn. Smooth, seed 20261116:

| | width 20 % / middle / 80 % (m) | height, middle | walls' roughness | air |
|---|---|---|---|---|
| now | 3.1 / 5.6 / 10.1 | 5.5 | 1.16 m | 19.0 % |
| `jagged_caves` off | 2.8 / 5.2 / 10.1 | 5.9 | 0.50 m | 19.1 % |
| tunnels 42 m, caverns 52 m | 4.9 / 8.0 / 14.3 | 7.6 | 1.55 m | 20.4 % |
| both | 4.5 / 8.0 / 13.3 | 8.8 | 0.46 m | 20.4 % |

Sharp is the brick-jagged rule (TerrainRegions.md 14.9: whole bricks left
sticking out); cramped is the size. Bigger alone is rougher, so the size wants
the rule off. The sizes are `gen`: a save of its own. `jagged_caves` is a
`bricks` setting, no part of the save's name: the same save, its cave walls
other than they were round what was dug. Half of "sharp" was the
light (Lighting.md 10: white outlines), fixed.

`--gate=caves --preset=Smooth --tag=both --no-jagged
--gen-set=spaghetti_size_m=42,cheese_size_m=52`.

**In Smooth since 2027-01-02** (the user: "yes option 2"): `spaghetti_size_m`
42, `cheese_size_m` 52, `jagged_caves` off. A new save; the one from the
morning of that day (section 34's) is not kept as a preset (the user's word).
"Smooth (old)" stays as it was.

Walkable (`cave_walk_probe -- --preset=Smooth --more=24`, 27 places; its usual
three are too few for caves this size and said otherwise): standing room in
walks over 10 m2 82.8 -> 84.6 %, air the walker fits 89.9 -> 97.5 %. Frames
in five caves, old and new in turn twice, nothing else running
(`--gate=caves --cost`): GPU 2.34 -> 2.48 ms mean; a new ground tile 11.7-12.1
-> 8.7-10.2 ms.

Seen in the pictures, old and new, not looked into: some cave pools hang over
dry air, seen from below as a blue ceiling; the sky shows through far gaps past
the drawn caves.
