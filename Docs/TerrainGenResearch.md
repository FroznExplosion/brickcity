# Terrain generation: ours against ReTerraForged, Minecraft, Hytale and others

Research, 2026-12-08. The user asked: how does our mine-world generator work,
how do ReTerraForged and other terrain mods and systems work (their options,
caves, biomes), how does Hytale place structures and biomes (biomes
underground too), how different are we, and what would converting take.

Nothing here is built. Section 7 is a proposed order of work for the user to
pick from.

How sure the outside facts are: Minecraft's are from minecraft.wiki (good).
TerraForged's settings are from the FreeTerraForged wiki, a fork whose screens
match ReTerraForged's pages (World, Climate, Terrain, Rivers, Filters,
Miscellaneous, Underground); ReTerraForged's own repo documents no settings.
Hytale's are from its official 2020 post (V1, flagged "outdated" by Hytale),
its 2026 patch notes, and unofficial modding docs read from the game's code;
V2 is still changing. Sources at the end.

Units, because every comparison needs them: a stud is 0.35 m across, a brick
0.42 m tall (`brick_grid.h`, `brick_terrain.h`). A Minecraft block (1 m) is
about 2.9 studs by 2.4 bricks. Below, "blocks" means Minecraft metres.

## 1. What we have (terrain_biomes.cpp, Docs/MineWorld.md 2, 16)

One column at a time, a pure function of (seed, x, z) -- no column looks at
its neighbours' results:

1. **Macro height** (`column_base`): fbm continentalness (1400 m), erosion
   (700 m), ridged noise (420 m) for mountains over a threshold, hill noise
   scaled by the biomes' hilliness, dry-river valleys from |noise| near 0,
   ocean shelf, deep ocean and trenches.
2. **Cliffs**: terraces (`cliff_step_m` 5 m) where a cliff mask and the
   biome's `cliffs` say, risers sharpened by the biome.
3. **Biome**: rule biomes first (Ocean, River, Beach, Snowy Beach, Stony
   Shore, Stony/Snowy Peaks, Windswept Hills), else the nearest of 12 land
   biomes to (temperature, humidity, weirdness) -- Minecraft's multi-noise
   lookup with 3 parameters instead of 6. Hilliness and cliffs are blended by
   climate distance so borders have no step.
4. **Overhang band**: the only 3D shaping. A band of 3D noise round the
   surface on cliff edges and mountain flanks (`overhang_amount`, `_size_m`).
5. **Cells** (`biome_cell`): top, under, under2, stone (or badlands
   stripes), deep bands (deepslate from -42 m), granite/diorite/gravel
   patches, ores in 8x8x8 cells by depth, jagged bedrock at -126 m.
6. **Caves** (`cave_cell`, one function of (x, y, z) so a surface tile and a
   deep section agree at their seam): spaghetti = two 3D noise sheets
   crossing; cheese chambers below 45 % of `cave_max_depth_m`, thinning past
   it; ravines from a 2D line noise in some regions. Then the brick-jagged
   rule (TerrainRegions.md 14.9) snaps cave walls to whole pattern bricks.
7. **Water** (optional): sea sealed from caves, lakes in 384-stud regions,
   cave pools (our aquifers, a priority flood per 40x12 region), lava under
   -112 m, springs on cliffs.
8. **Placed on top**: trees per biome (`TerrainTrees`, 128-stud cells),
   towns (`MineBuildings.town_at`: one 768-stud region grid, 40 % have a
   town, stamped when the player is within 260 studs), puzzle sites (placed by
   a builder; world-made ones planned, MinePuzzles.md 2.5).

The menu (M) edits all of it as one Dictionary (`set_gen_params`) with a
C++-drawn map; presets are JSON in `content/base/worldgen/`.

Shape of the world: sea line at 20 m, bedrock 126 m under it (300 bricks),
peaks to ~90 m over it: about 215 m, ~510 bricks. Minecraft's is 384 blocks
(-64..320). A column costs ~0.8 us; a tile bakes in 9-16 ms.

**What we do not have**: no 3D density terrain (arches, floating islands,
real overhangs away from cliffs), no landform regions (all land is one
formula scaled by hilliness), no continents as shapes (fbm only), no river
network (valleys are noise, not flowing downhill to the sea), no erosion, no
underground biomes (the underground is the same everywhere but for depth
bands), no zones, no structure placement system (towns are a one-off), no
props placed by scanning the ground.

## 2. ReTerraForged (TerraForged's continuation, 1.19+)

**Approach**: a 2D heightmap generator, like ours, but the heightmap is built
from **large regions and passes** instead of one noise formula, then
**filtered** (erosion, smoothing). It looks the way it does because of three
things we lack: continents as shapes, landform types per region, and river
networks with erosion.

### 2.1 World and continents
- Continent Type: `UPLIFT` (continents rise toward their middle; 3D rivers),
  `MULTI_IMPROVED` (organic continents of varied size), `SINGLE` (one
  continent in ocean), `MULTI` (shaped round a cell grid).
- Continent Shape (MULTI, SINGLE): `MANHATTAN` (angular, wide oceans),
  `EUCLIDEAN` (round, narrow oceans), `NATURAL`.
- Continent Scale (500..10000; ~2,000..40,000 blocks wide), Jitter (centres
  off the grid), Skipping (share of grid cells left ocean), Size Variance,
  coastline Noise Octaves / Gain / Lacunarity.
- Ordered thresholds: Deep Ocean, Shallow Ocean, Beach, Coast, Inland,
  Island Coast, Island Inland -- the gaps between them are the shelf and
  beach widths.
- Spawn type, world height (320/640/1024), depth, sea level, lava level.

So continents are a **jittered cell grid** (Worley/Voronoi-like): each cell
is one continent or ocean, its edge distance (by the chosen metric) plus
noise is the coast. That is why TerraForged has real separate continents and
oceans with coasts that run for kilometres, where fbm gives blobby lakes and
peninsulas.

### 2.2 Climate
Temperature and moisture each: Seed Offset, Scale, Falloff (how much sits
near the middle vs extremes), Min, Max, Bias. Then Surface Biome Size, Biome
Warp Size/Strength (domain warp of where biomes are sampled), and **biome
edge** noise (type smooth/cellular/ridged/repeating/random, scale, octaves,
gain, lacunarity, strength in blocks) that moves the climate sample near a
border so borders are ragged, not contour lines. Macro noise for rare biomes
(mushroom islands).

### 2.3 Terrain types (the core of the look)
Terrain Region Size picks one landform per region, by weight; each has
Weight, Base Scale, Vertical Scale, Horizontal Scale:
**Steppe, Plains, Hills, Dales, Plateau, Badlands, Torridonian (flat ground
with rough terraced hills), Mountains, Volcano.** Plus Global Vertical /
Horizontal Scale, Fancy Mountains (an extra shaping pass), Mountain Variety
(each range its own height, width, ruggedness).

Each type is its own small noise program. Regions blend into each other at
their edges. This is the biggest difference from us: our land is one
formula whose amplitude a biome turns up or down; theirs is nine different
landforms, chosen independently of the biome.

### 2.4 Rivers and lakes
River Count main rivers per continent, branches joining them, running to the
coast. Per main/branch: Bed Depth, Min/Max Bank Height, Bed Width, Bank
Width, Fade. **Lakes** are a river widened and deepened where it crosses flat
ground (Chance, Start Distance along the route, Depth, Size). **Wetlands**:
low mounded ground along rivers. Rivers are laid out as **paths over the
continent** (a network), so they always flow downhill to the sea and the
valleys follow them.

### 2.5 Filters
- **Hydraulic erosion**: water droplets per chunk run downhill, pick up
  material and drop it (Droplets Per Chunk, Lifetime, Volume, Velocity,
  Erosion Rate, Deposit Rate). This is what makes gullies and fans.
- **Smoothing**: Iterations, Radius, Rate.
Both need neighbours, so they run on a cached region of heightmap, not per
column.

### 2.6 Underground (caves and cave biomes)
Entrance Cave Chance, Cheese Cave Depth Offset, Cheese / Spaghetti / Noodle
Cave Chance, Large Ore Veins, and an **underground biome layer**:
Underground Biome Horizontal Size, Vertical Size, Cave Biome Coverage
(0-100 %), Cave Climate Influence (0-100 %: how much the surface climate
decides the cave biome), Vertical Cave Biome Banding. The caves themselves
are Minecraft's noise caves (the names match).

### 2.7 Other pages
Snow decorators (keep snow off steep rock), Strata decorator (soil, sand,
gravel, clay, rock in broad layers, Strata Region Size), vanilla springs and
lava lakes toggles. Structures use Minecraft's own structure sets.

## 3. Minecraft 1.18+ (what Tectonic, Lithosphere, Terralith build on)

**Approach**: **3D density**. Every block has a density; positive is stone.
The noise router's `final_density` is built from continentalness, erosion
and ridges through **splines** (offset = height, factor = vertical stretch,
jaggedness = spikes), so overhangs and arches fall out of the same function.
Noise is sampled on coarse cells and interpolated (that is how it stays
fast).

**Biomes**: 6 parameters -- temperature, humidity, continentalness, erosion,
weirdness (and peaks-and-valleys from it), **depth** -- each biome a box of
intervals; the nearest box wins. Only depth varies with Y (0 at the surface,
+1/128 a block down), and that is how **underground biomes** work: Dripstone
Caves (depth 0.2-0.9, continentalness 0.8-1), Lush Caves (depth 0.2-0.9,
humidity 0.7-1), Deep Dark (depth 1.1, erosion low). Biomes are stored per
4x4x4 cell, so they are 3D.

**Caves**: noise caves are part of the terrain density -- **cheese** (big
chambers, with **pillars**), **spaghetti** (long winding tunnels at the edge
of a noise field), **noodle** (1-5 blocks, squiggly) -- plus old-style
**carvers** (worm tunnels with rooms, 85-112 blocks long) and ravines.
**Aquifers**: 16x12x16 cells, each with its own water level, chosen from the
surface above (sea under sea, flooded or partly flooded by noise; levels
cluster every 40 blocks), lava under -10 when a lava noise says; stone
**barriers** grow where two cells of different level meet. Ore veins (big
iron/copper ribbons) are their own noises.

**Structures** (`structure_set`): `random_spread` -- a grid of `spacing`
chunks, one attempt per cell offset up to `spacing - separation`, a `salt` per
set so sets do not line up, `frequency`, `exclusion_zone` (e.g. outposts
not within 10 chunks of villages); `concentric_rings` for strongholds. Each
structure lists its biomes and a terrain adaptation (beard, bury,
encapsulate: the ground is pulled to or cut from the piece). Big ones are
**jigsaw** structures: pieces with connectors pulled from weighted template
pools to a depth limit (villages, ancient cities, trial chambers) -- the same
idea as our room modules (grow by connectors).

**Surface rules**: an ordered list of conditions (biome, depth into stone, Y
above, noise threshold, steepness) choosing the top blocks.

### 3.1 Mods on top of it
- **Tectonic**: retunes the vanilla density. Options: vertical scale,
  increased height (to y640), ultrasmooth; continents/erosion/ridge scale,
  ocean offset, flat-terrain skew, rolling hills, jungle pillars, islands
  (scale, multiplier, offset), ocean and deep-ocean depth; temperature and
  vegetation multiplier/scale/offset; caves: depth cutoff start and size,
  cheese / noodle / spaghetti on-off and additive, carvers, **underground
  rivers** that run under mountains, **lava tunnels** deep down.
- **Lithosphere**: replaces `final_density` (no splines' onion-ring
  mountains), continents and archipelagos, karst, rarer river valleys, big
  lakes with islands, overhauled caves. No options.
- **Terralith**: ~95 new biomes over vanilla's noise, and **cave biomes**
  (Underground Jungle, Fungal Caves, Frostfire Caves, Infested, stone-type
  caves replacing the granite/diorite blobs), plus structures (Spire,
  fortified villages, mage towers). It is mostly content, not new maths.
- **Terra** (PolyhedralDev): a platform, not a world. Config packs; a biome
  **pipeline** (a source layout, then stages that replace biomes by noise and
  tags, edge blending); per-biome terrain as 2D or 3D expressions; carving
  as a 3D expression; palettes (layer lists of blocks); features as
  distributor + locator (find air, match a pattern) + structure. It is the
  closest to "everything is data".
- **Open Terrain Generator**: biome groups, rarity and size, isle and
  border biomes, custom objects (BO3/BO4). Its wiki could not be read.

## 4. Hytale

Two generators. **V1** (2016-2020) makes the exploration worlds released in
January 2026; **V2** (node graph, "HytaleGenerator") is for Orbis and mods and
is still changing (Update 5 added Prop, Positions and Prop Distribution
assets to the node editor; a new Graph System came in June 2026).

### 4.1 Zones, then biomes
- **Zones** are the top layer: thousands of blocks each, each its own biome
  set, cave generator, creatures, prefabs, difficulty (Emerald Grove, Howling
  Sands, Borea, Devastated Lands). Laid out from a **colour mask**: world
  (x, z) goes through a `MaskProvider` to a pixel, its colour maps to a zone
  (`ZoneColorMapping`; one colour can map to several zones, picked per cell
  by a point generator). Every column knows its **distance to the zone
  border** (`getBorderDistance`), used to fade biomes and keep features off
  borders.
- **Unique zones**: placed once, inside a given parent zone, with a search
  radius and padding from its edge.
- **Tile biomes** inside a zone: a **point generator** scatters cell centres
  (hundreds of blocks apart); each cell is one biome picked by **weight**,
  with a size modifier. So biomes are a patchwork of cells, chosen by
  designers' weights, not by climate.
- **Custom biomes** override tile biomes where their own noise passes a
  threshold, only over allowed parent biomes, highest priority first (a
  clearing in a forest, a lake in a plain).
- **Interpolation** blends height and blocks over a radius at biome borders
  (default 5, per-biome radii).
- Each biome carries: heightmap noise and its interpreter (thresholds -> the
  height), **layers** (blocks under the surface), **covers** (grass, moss,
  crystals on surfaces, also underground), prefabs, tint, environment
  (light, fog, music), water.

### 4.2 Caves: grown as trees of shapes, per zone
Not noise caves. A zone's `CaveGenerator` holds **cave types**; a cave type
has an entry point generator, entry height/pitch/yaw/depth, a **height
condition**, a **fluid level** (water or lava up to a height), an
environment, a maximum size, and a **biome mask** with three flags per
biome: may **start** here, may **carve** here, may **continue/branch**
through here. A cave is a tree of **nodes**; each node type has a shape
(ellipsoid, pipe, cylinder, distorted versions, or a **prefab** room), a
filling, **covers** on floor and ceiling (by height, density and parent
conditions), prefabs placed in it, and weighted **children** (chance, repeat,
depth limit, anchor, turn). So a "cave biome" in Hytale is a cave type: its
own shape grammar, blocks, fluids, decorations, rooms and environment,
chosen per zone and gated by the surface biome.

### 4.3 Props and prefabs (structures)
- V1: big prefabs and points of interest on **Voronoi cells** (about 20 % of
  space used, tunable); trees and small things as "incidental prefabs"
  scattered like ground cover.
- V2: **Positions** (point grids: mesh/triangular grids, cell noise, jitter)
  -> a **Prop** (a prefab, a column, a cluster...) -> **conditions** and a
  **scanner** that reads the ground round each point (depth, air above,
  slope; "floor = air over solid"; "10+ blocks of air above") -> **Prop
  Distribution** assigns props to biomes and chains them. Example: log
  bridges only where a river has two facing banks; Deep Root trees over cave
  entrances. ~7,000 prefabs, each with ground type, height, biomes and
  spacing rules.
- Dungeons are prefab rooms attached to child rooms (connector growth), as
  with jigsaw and our room modules.

## 5. How different we are

| | Ours | ReTerraForged | Minecraft 1.18+ | Hytale |
|---|---|---|---|---|
| Terrain | 2D column + overhang band | 2D heightmap + region passes + filters | 3D density, splines | 2D heightmap per biome (V1), density graphs (V2) |
| Continents | fbm | jittered cells, coasts by distance | fbm continentalness + splines | zone mask |
| Landforms | one formula x hilliness | 9 terrain types by region | splines of C/E/PV | per biome |
| Rivers | noise valleys, dry or sea-level | networks per continent, lakes, wetlands | noise valleys | noise thresholds |
| Erosion | none | droplets + smoothing | none (shaped by splines) | some (V2) |
| Biome pick | nearest in 3 climate params + terrain rules | climate cells, warp, edge noise | nearest in 6 params | zone -> weighted cells -> custom overrides |
| Underground biomes | none (depth bands only) | 3D cave-biome field (size, coverage, climate influence, banding) | depth parameter | cave types per zone |
| Caves | spaghetti (2 sheets), cheese, ravines | vanilla noise caves | cheese/spaghetti/noodle/pillars + carvers + aquifers | node trees of shapes and prefab rooms |
| Structures | town region grid; manual puzzle sites | vanilla sets | structure sets + jigsaw + terrain adaptation | positions + scanner + props; unique prefabs per zone |
| Config | one Dictionary, menu, JSON presets | ~10 menu pages, presets | data packs | node graph assets |

Where we are already close: the climate lookup is Minecraft's method; cave
pools are Minecraft's aquifers; lakes and pools already use **cached regions
on worker threads** (the thing rivers, erosion and structures need); towns
are a crude `random_spread`; room modules are jigsaw; the brick-jagged rule,
pattern bricks and overlay do not care how the height was made, so they
carry over unchanged.

Where we are far: landform variety, continents, rivers, erosion, anything
underground that is not depth, and a placement system.

## 6. What converting means for us

### 6.1 Do not convert to a 3D density router
Everything after the generator assumes **one surface per column**: `BColumn.sb`,
`bound_p`/`low_p` (the plates a tile has to look at), the jagged surface hook,
the sea seal, the coarse far tier (one top colour per column), the map
preview, trees, towns, snow cover, the deep tier's B line (Docs/MineWorld.md
16). A Minecraft-style density would touch every one, and sampling it per
cell costs much more than a column (Minecraft only manages by sampling 4x8x4
cells and interpolating). What a density gives -- overhangs, arches, floating
islands -- we can get by **widening the overhang band** where a biome or
terrain type asks for it (an arch biome, a floating-island biome with its own
band high over the column). Recommendation: stay 2D + bands, like
TerraForged.

### 6.2 TerraForged's ideas fit our column generator
- **Climate upgrades** (bias, falloff, min/max, domain warp, edge noise): a
  few lines in `column_base`. Cheap, no new state.
- **Terrain types**: a cell noise picks a landform per region (Steppe,
  Plains, Hills, Dales, Plateau, Badlands, Torridonian, Mountains, Volcano),
  each a small function of (x, z) with its own scales; blend near cell edges
  by distance to the second-nearest cell. Replaces the hill term; our cliffs
  and overhang band stay. Pure per column, so tiles, coarse tier and map need
  nothing new.
- **Continents as cells**: jittered grid, skip chance, edge distance + noise
  for coasts, thresholds for shelf/beach/coast/inland. Also pure per column.
- **Rivers and erosion are the hard part**: both need a whole region worked
  out at once (a river path, droplets running downhill). That means a
  **region cache**: e.g. 1024 x 1024 studs, generated on a worker the first
  time any column in it is asked for, with a margin so neighbours agree,
  kept in an LRU. Lakes (`LAKE_REGION`) and cave pools already do this on a
  small scale. Costs to check: the far tier asks for columns kilometres away
  (each region it touches has to be made: rivers can be traced coarsely, at
  8-16 studs, and erosion only on regions near the player, faded out with
  distance), and the menu map (draw from a coarse river trace). Rivers with
  real water also need the water to step down along the river (the sea line
  is one level today); MineWater's sheets would need a level per river
  segment.

### 6.3 Underground biomes: add depth to our biome lookup
The cleanest fit is Minecraft's own trick on our existing `climate_pick`,
with TerraForged's knobs:

- A new biome kind `BK_CAVE` with a climate point **plus a depth range**
  (and an optional terrain/zone condition).
- An **underground climate** sampled in 3D at coarse cells (e.g. 16x16x8
  studs/bricks, like ores' 8x8x8): its own noises for size (horizontal and
  vertical size), mixed with the surface climate by a "climate influence"
  amount, and "coverage" for how much of the underground is plain stone.
- What a cave biome sets: stone material, floor and ceiling **covers**
  (moss, crystals, dripstone, ice, mushrooms -- new materials/parts), cave
  shape (more cheese and pillars, or noodle-thin, by biome), fluid (dry,
  water pools, lava lakes), ore bias, light (glowing blocks), environment
  (fog, sound) and creatures.
- It goes where `stone_at` already picks deep bands, and into `cave_cell`'s
  widths. One function of (x, y, z), so the tile / deep-section seam rule
  holds.
- The menu gets an Underground Biomes tab; the map a "depth" slider to draw
  a slice.

### 6.4 Hytale's ideas
- **Zones** as a layer over climate: the endless world needs procedural
  zones (big jittered cells, thousands of studs), optionally with a hand-drawn
  **mask** for a fixed story continent round spawn. A zone chooses: which
  biomes may appear (filters our climate pick), which cave biomes and cave
  types, which structure sets, creatures and difficulty. Border distance per
  column (from the cells) fades biomes and keeps structures off borders.
  This is the piece that makes "Hytale-like" regions with a theme.
- **Sub-biomes** (Hytale's custom biomes): noise-threshold patches over
  allowed parents. We already do it by hand (taiga podzol, windswept stone);
  make it data.
- **Tree caves** (Hytale's node caves) as an extra cave kind beside our
  noise caves: chambers, pipes and prefab rooms grown from an entry. To keep
  caves one function of (x, y, z), generate each region's cave trees in the
  region cache and test a cell against the shapes whose bounds hold it (a
  spatial hash). Gives designed cave systems -- a dungeon run through a
  cave, a crystal grotto with a room at its end -- which noise caves cannot.
- **Props by scanner**: positions (jittered grid / cells) -> conditions (biome,
  zone, height, slope) -> a scan of the actual ground (flat enough, air above,
  water on both sides) -> place. Our trees, rocks, ruins, puzzle temples and
  towns would all go through it.

### 6.5 A structure system (Minecraft's sets + Hytale's scanner)
One data file per structure set in `content/base/worldgen/structures/`:
spacing and separation (in studs), salt, chance, allowed zones/biomes,
height or depth range (surface, cave floor, underwater), a scanner test,
terrain adaptation (flatten under, bury, carve out round), exclusion from
other sets, unique-per-zone. Towns move onto it (`town_at` today); puzzle
temples (MinePuzzles.md 2.5) and cave ruins are the next users. Placement
stays lazy (stamped when the player comes near, saved as done), as towns are.

### 6.6 What has to be kept in mind whatever is chosen
- **A new generator is a new world.** Saved edits are keyed by the settings
  hash; old worlds must keep their generator. Keep today's as a version and
  add new behaviour behind new params whose defaults are "off" until a new
  world opts in -- or a generator version number in the preset.
- **Seams**: everything per column or per (x, y, z) is safe. Anything per
  region needs the margin rule (both sides of a region edge compute the same
  answer) and must be ready before a tile bakes (`is_task_completed`, never a
  wait: CLAUDE.md "Where new code runs").
- **Cost budget**: a column is ~0.8 us and a tile 9-16 ms. Terrain types and
  continents add noise per column (fine); an underground biome per coarse 3D
  cell is cheap; rivers/erosion/tree caves are region work done once and
  cached.
- **Scale**: settings must be thought in metres, not copied in blocks: a
  Minecraft 5-block cave is ~14 studs wide, 12 bricks tall.
- **Probes**: mine_world_probe (ores, caves, seams), `--gate=deep`, the menu
  gate, terrain_probe; new region caches need a seam probe of their own.

## 7. Proposed order (each its own merge)

| # | Step | Size | Gives |
|---|---|---|---|
| 1 | Climate: bias, falloff, min/max, warp, edge noise | small | ragged, natural biome borders |
| 2 | Terrain types by region (9 landforms) | medium | most of TerraForged's look |
| 3 | Continents as cells, coast thresholds, islands | medium | real continents and oceans |
| 4 | Underground biomes (depth in the lookup, 3D climate, covers, cave shape per biome) + noodle caves and pillars | medium-large (needs new materials/parts) | the "biomes underground" asked for |
| 5 | Structure sets + scanner placement (towns, temples, cave ruins) | medium | Hytale/Minecraft-style structure spread |
| 6 | Zones (procedural, optional mask) choosing biomes, cave biomes, structures, creatures | medium | Hytale's themed regions |
| 7 | Tree caves with prefab rooms | medium | designed cave systems, dungeons |
| 8 | River networks with stepped water, lakes, wetlands; droplet erosion near the player | large, riskiest | TerraForged's rivers and valleys |

Steps 1-4 are pure functions of position and touch only
`terrain_biomes.cpp`, the menu and presets. 5-7 add region caches and data
files. 8 touches water and the far tier.

## Sources

- FreeTerraForged wiki (TerraForged settings): https://github.com/ETcodehome/FreeTerraForged/wiki/World-Settings and its Climate, Terrain, River, Filter, Miscellaneous and Underground pages
- ReTerraForged: https://github.com/racoonman2/ReTerraForged ; From the Ashes fork: https://www.modpackindex.com/mod/214933/reterraforged-from-the-ashes
- Minecraft: https://minecraft.wiki/w/World_generation , https://minecraft.wiki/w/Noise_router , https://minecraft.wiki/w/Cave , https://minecraft.wiki/w/Biome , https://minecraft.wiki/w/Structure_set , https://minecraft.wiki/w/Template_pool
- Tectonic: https://modrinth.com/datapack/tectonic , https://github.com/Apollounknowndev/tectonic/wiki/Config
- Terralith: https://modrinth.com/datapack/terralith ; Lithosphere: https://modrinth.com/datapack/lithosphere
- Terra: https://github.com/PolyhedralDev/Terra , https://terra.polydev.org/
- Hytale, official: https://www.hytale.com/news/2020/6/a-closer-look-at-landscape-generation-in-hytale , https://hytale.com/news/2026/5/2026-05-25-update-5-patch-notes/
- Hytale, unofficial: https://hytale-docs.pages.dev/modding/worldgen (zones, biomes, caves pages), https://britakee-studios.gitbook.io/hytale-modding-documentation/resources-and-tools/16-world-generation-modding , https://critpick.me/blog/hytale-worldgen-v2/ , https://hytalecharts.com/news/hytale-world-gen-v2-graph-system-nodes-guide , https://allthings.how/how-hytales-procedurally-generated-world-actually-works/
