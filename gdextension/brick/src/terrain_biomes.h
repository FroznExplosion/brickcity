#pragma once

// THE BIOME GENERATOR: a flat, Minecraft-like world for the terrain test.
// Docs/MineWorld.md. Off unless a scene asks for it (`BrickTerrain.set_generator
// (1)`), so every other scene keeps the classic field in Field::base_plate.
//
// What it adds to the classic field, in the order a column is decided:
//
//   1. MACRO HEIGHT from continentalness, erosion and ridge noise -- dry ocean
//      basins, coasts, plains, hills, mountains -- plus dry river valleys.
//   2. CLIMATE (temperature, humidity, weirdness) picks the nearest enabled
//      land biome; terrain rules pick beaches, stony shores, basins, rivers,
//      windswept hills and the two kinds of peak.
//   3. LOCAL DETAIL: each biome's hilliness, blended over nearby climate so a
//      border is not a cliff; cliff terraces; an OVERHANG band of 3D noise
//      above the surface where the cliff mask says so.
//   4. LAYERS: top block, two under layers, stone (or banded terracotta),
//      deepslate, a bedrock floor; caves, ravines, ores and stone patches.
//
// Every number is in GenParams, set from GDScript as one Dictionary
// (BrickTerrain.set_gen_params) -- the world-gen menu's whole interface.
// Params are read by worker threads while tiles bake, so they are only
// changed while nothing is baking (the scene tears its tiers down first).

#include <algorithm>
#include <climits>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

#include <godot_cpp/variant/color.hpp>

#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>

namespace brick {

/// A thread's own cache, freed when the thread ends. The generator's caches
/// are one a thread, made on its first use (a plain pointer: no guard on the
/// hot path); threads made for one call -- the collapse survey's prefetch,
/// the cave sight's -- would otherwise leave theirs (some MB a thread).
void thread_cache_free_at_exit(void (*fn)(void *), void *p);
template <class T> T *thread_cache_new() {
    T *p = new T();
    thread_cache_free_at_exit([](void *q) { delete static_cast<T *>(q); }, p);
    return p;
}
template <class T> T *thread_cache_new_array(size_t n) {
    T *p = new T[n];
    thread_cache_free_at_exit([](void *q) { delete[] static_cast<T *>(q); }, p);
    return p;
}

enum BiomeKind {
    BK_LAND = 0,     ///< chosen by climate
    BK_OCEAN,        ///< below the sea line: a dry, sand-floored basin
    BK_BEACH,
    BK_SHORE,        ///< stony coast where the land is rough
    BK_RIVER,        ///< a dry valley floor
    BK_HILLS,        ///< windswept: high, rough, not a mountain
    BK_PEAKS,        ///< mountain tops (snowy when cold, stony when not)
    BK_SNOWY_PEAKS,
    BK_SNOWY_BEACH,
};

struct BiomeDef {
    std::string name;
    int kind = BK_LAND;
    bool enabled = true;
    float temp = 0.0f, humid = 0.0f, weird = 0.0f;   ///< climate point, -1..1
    int top = 1, under = 2, under2 = 2, stone = 4;   ///< materials
    int under_depth = 3, under2_depth = 0;           ///< bricks
    float hilliness = 0.5f;                          ///< local relief multiplier
    /// How much of its ground terraces into cliffs, 0..1 (TerrainRegions.md
    /// 15.11): the land biomes' blended by climate, as hilliness is, and the
    /// peaks' on mountains. Scales the terraces and their overhangs.
    float cliffs = 0.8f;
    /// FLOATING ISLANDS over this biome (Docs/TerrainGen2.md 4): the share of
    /// island cells over it that hold one (0 none), their radius, how much
    /// the radius varies (0..1, either way), how high over the ground they
    /// float. An island takes the biome under its middle.
    float sky = 0.0f;
    float sky_size_m = 30.0f;
    float sky_size_var = 0.6f;
    float sky_height_m = 40.0f;
    int map_colour = 0;                              ///< filament index, the map's biome view
};

struct OreDef {
    std::string name;
    int material = 0;
    float chance = 0.0f;     ///< veins per 8x8x8 cell, 0..1
    float size = 1.5f;       ///< vein radius, studs
    float min_m = -100.0f;   ///< metres relative to the sea line
    float max_m = 100.0f;
};

/// A LANDFORM (Docs/TerrainGen2.md 1, ReTerraForged's terrain types): one
/// region of the land takes one landform by weight; near a region's edge the
/// nearest ones blend. Its height is added over the continent's land height.
enum LandformKind {
    LF_STEPPE = 0, LF_PLAINS, LF_HILLS, LF_DALES, LF_PLATEAU, LF_BADLANDS,
    LF_TORRIDONIAN, LF_MOUNTAINS, LF_VOLCANO, LF_COUNT
};

struct LandformDef {
    std::string name;
    int kind = LF_PLAINS;
    float weight = 1.0f;     ///< how often a region takes it (0: never)
    float base_m = 0.0f;     ///< raised this much over the land height
    float height_m = 10.0f;  ///< its relief
    float size_m = 300.0f;   ///< its features' horizontal size
    float cliffs = 1.0f;     ///< how much of the cliff terraces it gets, 0..2
};

/// AN UNDERGROUND BIOME (Docs/TerrainGen2.md 3, Minecraft's cave biomes on
/// ReTerraForged's knobs): picked per cell by the nearest climate point of
/// the underground climate (its own noises, mixed with the surface's), within
/// its depth range under the surface. It sets the rock, covers on cave floors
/// and ceilings, spikes hanging and standing in its caves, how much of each
/// cave family it has, its pools and its ores.
enum CaveFluid { CF_WORLD = 0, CF_DRY, CF_POOLS, CF_FLOODED, CF_LAVA };

struct CaveBiomeDef {
    std::string name;
    bool enabled = true;
    float temp = 0.0f, humid = 0.0f, weird = 0.0f;   ///< climate point, -1..1
    float min_depth_m = 0.0f, max_depth_m = 400.0f;  ///< metres under the surface
    int stone = 0, deep = 0;     ///< the rock and the deep band's rock (0: the world's)
    int floor = 0, ceiling = 0;  ///< covers on cave floors and ceilings (0: none)
    float cover = 0.8f;          ///< share of floor and ceiling cells covered
    int spike = 0;               ///< spikes' material (0: none)
    float spikes = 0.0f;         ///< share of 2x2-stud spots with one, up and down
    int spike_len = 4;           ///< longest spike, bricks
    /// The cave families, x the world's amounts (Docs/TerrainGen2.md 2).
    float cheese = 1.0f, spaghetti = 1.0f, noodles = 1.0f, pillars = 1.0f;
    int fluid = CF_WORLD;        ///< CaveFluid
    float ores = 1.0f;           ///< ore veins, x
    int map_colour = 0;
};

struct DeepBand {
    float top_m = -20.0f;    ///< relative to the sea line; this band below it
    int material = 5;
    bool enabled = true;
};

class Design;   // world_design.h: what the player drew over the generator

struct GenParams {
    /// The world's design (Docs/WorldDesigner.md), null for none. Not in the
    /// params' Dictionary: set_gen_design.
    std::shared_ptr<const Design> design;
    // --- world
    float height_scale = 1.0f;
    float sea_m = 20.0f;              ///< absolute Y of the (dry) sea line
    // --- continents (Docs/TerrainGen2.md 1: ReTerraForged's cell continents)
    /// One continent a cell of a jittered grid this big; the coast is the
    /// distance to the cell's edge (its Voronoi border), warped and roughened.
    float continent_size_m = 12000.0f;
    float continent_jitter = 0.8f;    ///< 0 a square grid, 1 fully random points
    float continent_skip = 0.25f;     ///< share of cells left as ocean (the spawn's never)
    float continent_variance = 0.3f;  ///< how much smaller some continents are
    float continent_warp = 0.33f;     ///< warp of the grid, a share of a cell
    float coast_roughness = 0.4f;     ///< bays and capes
    float coast_detail_m = 1600.0f;   ///< their size
    /// Control points on the continent value (0 at a cell's border, 1 deep
    /// inland), in order: deep ocean floor, shelf edge, the shore, the coast's
    /// end, inland. Their gaps are the slope, shelf, beach and coast widths.
    float deep_ocean_pt = 0.10f;
    float shelf_pt = 0.22f;
    float shore_pt = 0.30f;
    float coast_pt = 0.38f;
    float inland_pt = 0.50f;
    float land_height_m = 3.0f;       ///< the land at the inland point, over the sea line
    float uplift_m = 20.0f;           ///< more, toward a continent's middle
    float island_amount = 0.15f;      ///< islands in the ocean, 0 none
    float island_size_m = 1200.0f;
    float ocean_depth_m = 14.0f;      ///< the shelf's floor
    /// THE DEEP OCEAN (Docs/MineOcean.md 2.1): past the shelf the floor drops
    /// to deep_ocean_m, trenches trench_m deeper. deep_ocean_m <= ocean_depth_m: off.
    float deep_ocean_m = 70.0f;
    float trench_m = 20.0f;
    // --- landforms (Docs/TerrainGen2.md 1)
    float landform_region_m = 1100.0f; ///< one landform a region this big
    float landform_blend = 0.3f;       ///< how wide their borders blend, a share of a region
    float landform_scale = 1.0f;       ///< every landform's horizontal size, x
    float mountain_variety = 0.5f;     ///< each range its own height
    float detail_height_m = 2.5f;      ///< small bumps, x the biome's hilliness
    // --- dry river valleys (until rivers, TerrainGen2.md 5)
    // --- rivers (Docs/TerrainGen2.md 5)
    bool rivers = true;
    float river_area_km2 = 0.3f;      ///< drainage a river starts at (was 0.5: TerrainGen2.md 19.4)
    /// The drainage's flats: tie-broken by the ground's unrounded height
    /// (false: first come, first served from the coasts), plus a tilt of
    /// this many metres over kilometres (TerrainGen2.md 19: longer rivers).
    bool river_tie = true;
    float river_tilt_m = 2.0f;
    float river_width_m = 3.0f;       ///< at its source
    float river_width_max_m = 14.0f;  ///< the widest, near the sea
    float river_depth_m = 1.3f;       ///< water over the bed, at the widest
    float river_bank_m = 4.0f;        ///< banks one course over the water
    float river_valley_m = 30.0f;     ///< the valley eased back up to the ground
    float river_gradient = 0.012f;    ///< the most the water rises a metre upstream
    float river_fall_m = 2.5f;        ///< a steeper rise this high or more is a waterfall
    float river_meander = 0.5f;
    // --- streams (Docs/TerrainGen2.md 6): the drainage under a river's
    bool streams = true;
    float stream_area_km2 = 0.07f;    ///< drainage a stream starts at
    float stream_width_m = 1.1f;      ///< at its source (up to a river's at the river's start)
    float stream_valley_m = 10.0f;    ///< the gully it has cut, at a river's start (less above)
    // --- rills (Docs/TerrainGen2.md 6b, 17): cuts where water runs down a
    // slope, whole pattern bricks wide (the jagged surface's rule)
    bool rills = true;
    /// The ground's height, biome and materials held over 2x2-stud blocks
    /// (2) or per column (1): a step's edge then runs along brick seams,
    /// no one-column bump or one-stud ridge (TerrainGen2.md 24; tried, off:
    /// lake shores and the spawn's field broke).
    /// Smooth land (TerrainGen2.md 32): the height averaged over this many
    /// nodes' width (4 studs each) before terraces and courses, and overhangs
    /// at cliffs only, not on whole mountain flanks. 0: as the noise is.
    int smooth_ground = 0;
    /// Shelves (TerrainGen2.md 34; only with smooth_ground): how much of an
    /// even hillside is gathered into level ground and short banks, 0-1. 0: none.
    float shelves = 0.0f;
    float shelf_m = 1.68f;            ///< a bank's height (4 courses)
    /// The rock and gravel in windswept grass where the ground is steep, not
    /// in round patches anywhere (TerrainGen2.md 34; only with smooth_ground).
    bool steep_rock = false;
    int ground_grid = 1;
    int rill_cells = 40;              ///< drainage a rill starts at, cells of 4x4 studs (was 20: TerrainGen2.md 23)
    bool far_lands = false;
    float far_lands_intensity = 0.0f;
    // --- cliffs and overhangs
    float cliff_amount = 0.85f;       ///< share of the ground the cliff mask lets terrace (15.11: ~all)
    float cliff_floor_m = 1.0f;       ///< over the sea line, where terraces start (fully by 3 m more)
    float cliff_step_m = 5.0f;
    float overhang_amount = 0.6f;
    float overhang_size_m = 5.0f;
    // --- sea and beach (dry)
    float beach_width_m = 1.4f;
    int basin_sand_depth = 4;         ///< bricks of sand on a basin floor
    // --- caves
    /// The sea is water (Docs/MineWater.md 9): caves and ravines are sealed
    /// against it, so no water stands beside cave air before anything wakes it.
    bool water = false;
    /// Lava pools (Docs/MineWater.md 9, stage 8): all cave air under
    /// sea_m + lava_m is lava, as Minecraft's caves are at the bottom. Caves
    /// reach the bedrock (deep_caves), so the line sits a few bricks over it:
    /// lava lakes in the deepest caves, not a molten underground.
    bool lava_pools = false;
    float lava_m = -112.0f;
    /// Springs: a column beside a cliff of three bricks or more has this
    /// chance of water running out of the face (a source in the air there).
    bool springs = false;
    float spring_chance = 0.02f;
    /// Lakes above the sea (stage 8): a region in LAKE_REGION studs has this
    /// chance of a lake at its lowest of a few points, filled to a brick under
    /// the lowest of its rim.
    bool lakes = false;
    float lake_chance = 0.5f;
    /// Cave pools (Minecraft's aquifers, stage 8): a region of cave, 40 studs
    /// across and 12 bricks tall, has this chance of water up to a level in
    /// it; stone barriers part pools of different levels.
    bool cave_pools = false;
    float cave_pool_chance = 0.3f;
    bool caves = true;
    /// Caves below cave_max_depth_m too, down to just over the bedrock: the
    /// deep tier draws them (Docs/MineWorld.md 16).
    bool deep_caves = true;
    // The cave families (Docs/TerrainGen2.md 2): amounts 0..1, sizes in metres.
    float cave_warp_m = 6.0f;         ///< how far the caves wander off their noise
    float cave_entrances = 0.35f;     ///< tunnels that reach the surface
    float spaghetti = 0.6f;           ///< winding tunnels
    /// Their bends; also their size (a tunnel's width and height grow with
    /// it, fewer of them). 14 until 2026-12-22: half the tunnels' air too
    /// small for the walker (TerrainGen2 30).
    float spaghetti_size_m = 26.0f;
    float spaghetti_width = 0.5f;
    /// The tunnels' noise this much quicker up than across (TerrainGen2 30):
    /// over 1 squashes them (wider than tall), under 1 stretches them.
    float spaghetti_squash = 1.0f;   ///< 1.4 until 2026-12-22
    /// The narrowest a tunnel pinches, of its base width (TerrainGen2 30).
    float spaghetti_pinch = 1.2f;    ///< 0.5 until 2026-12-22
    float noodles = 0.25f;            ///< thin squiggly passages
    float noodle_size_m = 7.0f;
    float cheese = 0.65f;             ///< caverns
    float cheese_size_m = 34.0f;
    float cheese_from_m = 9.0f;       ///< no caverns nearer the surface
    float pillars = 0.5f;             ///< rock columns in caverns
    float cave_min_depth_m = 1.8f;
    float cave_max_depth_m = 18.0f;
    bool ravines = true;
    float ravine_width = 0.5f;
    float ravine_depth_m = 16.0f;
    // --- climate
    float biome_scale_m = 1600.0f;
    float temp_offset = 0.0f;         ///< the bias: warmer / colder
    float humid_offset = 0.0f;
    /// ReTerraForged's climate knobs: contrast (more: more of the extremes,
    /// less: more of the middle), and the range the values are held in.
    float temp_contrast = 1.0f;
    float humid_contrast = 1.0f;
    float temp_min = -1.0f, temp_max = 1.0f;
    float humid_min = -1.0f, humid_max = 1.0f;
    float climate_warp_m = 220.0f;    ///< climate sampled this far off: borders bend
    float climate_edge_m = 18.0f;     ///< and are ragged at this scale
    float coast_humidity = 0.15f;     ///< wetter near the sea
    float snow_line_m = 50.0f;        ///< above the sea line, every top is snow
    // --- underground
    float bedrock_m = -126.0f;        ///< relative to the sea line: 300 bricks (Docs/MineWorld.md 16)
    float stone_patches = 0.5f;
    /// Air one brick tall between rock above and below goes (a sliver no one
    /// can use, and two faces of wall each). Docs/TerrainGen2.md 11.
    bool cave_slivers = true;
    // --- underground biomes (Docs/TerrainGen2.md 3)
    bool underground_biomes = true;
    float cave_biome_size_m = 130.0f;      ///< horizontal size of the underground climate
    float cave_biome_height_m = 36.0f;     ///< its vertical size
    float cave_biome_coverage = 0.45f;     ///< share of the underground in a cave biome (the rest plain)
    float cave_climate_influence = 0.5f;   ///< how much the surface's climate reaches down (fading by 80 m)
    float cave_banding = 0.3f;             ///< warmer with depth: biomes in layers
    // --- floating islands (Docs/TerrainGen2.md 4; a biome's own settings in BiomeDef)
    bool sky_islands = true;
    float sky_amount = 1.0f;          ///< every biome's amount, x
    float sky_density = 25.0f;        ///< island cells per km² (a biome's amount: the share holding one)
    float sky_height_var = 0.5f;      ///< heights vary this share either way
    float sky_thickness = 1.0f;       ///< the underside's depth, x
    int sky_underside = 3;            ///< 0 flat, 1 tapered, 2 spiky, 3 terraced (TerrainGen2.md 23)
    int sky_layers = 2;               ///< islands stacked over islands, 1-3
    float sky_layer_gap_m = 24.0f;    ///< each layer this much higher
    float sky_erosion = 0.5f;         ///< ragged rims
    float sky_falls = 0.3f;           ///< waterfalls off rims (with springs on)
    float sky_any = 0.0f;             ///< derived: the largest amount (0: no island anywhere)
    uint32_t sky_sig = 0;             ///< derived: new each time params are set (the island memo's key)
    std::vector<DeepBand> bands;
    std::vector<CaveBiomeDef> cave_biomes;
    std::vector<OreDef> ores;
    std::vector<BiomeDef> biomes;
    std::vector<LandformDef> landforms;
};

/// Gradient (Perlin) noise, -1..1 about. Value noise's blobs sit on its
/// lattice; this has no grid look (TerrainGen2.md 1, 2).
float perlin2(float x, float y, uint32_t seed);
float perlin3(float x, float y, float z, uint32_t seed);
float pfbm2(float x, float y, uint32_t seed, int octaves, float gain = 0.5f);
float pfbm3(float x, float y, float z, uint32_t seed, int octaves, float gain = 0.5f);

/// Everything about one column that does not depend on Y.
struct BColumn {
    int sb = 0;          ///< the 2D surface's top BRICK
    int amp = 0;         ///< overhang band half height, bricks (0 = none)
    int biome = 0;
    int top = 1, under = 2, under2 = 2, stone = 4;
    int under_d = 3, under2_d = 0;
    bool basin = false;
    bool snow = false;   ///< above the snow line or a snowy biome's top
    int bound_p = 0;     ///< topmost plate anything can be solid at
    int low_p = 0;       ///< the deepest plate caves or ravines can reach
    /// A ravine's 2D line passes here (it may open to the sky): a surface
    /// tile over it keeps its caves to low_p, not the skin's depth
    /// (Docs/TerrainVisibility.md A1).
    bool ravine = false;
    /// The top brick as the noise has it, before the brick-jagged surface
    /// (Docs/TerrainRegions.md 15) moved `sb` to whole pattern bricks. The
    /// caves and the sea's seal go by this one, so they do not move with it.
    int sb_raw = 0;
    bool lake = false;   ///< a lake's bowl (the jagged surface leaves it alone), or a river's
    /// A river's channel or bank (`lake` too, for the caves' seal), which the
    /// jagged surface does NOT leave: its bricks end whole, held to the water
    /// (TerrainGen2.md 17.2). Not a stream's (they stay `lake` alone).
    bool chan = false;
    /// A `chan` column's water top course: the channel's, or on a bank the
    /// channel's beside it (wet once its bricks leave it under that).
    int chan_w = INT_MIN;
    float temp = 0.0f, humid = 0.0f;   ///< the surface's climate (the underground biomes mix it in)
    int cont_cx = 0, cont_cz = 0;      ///< its continent's cell (the river network's key)
    /// A river's channel: its water's top course, INT_MIN none (TerrainGen2.md 5).
    int river = INT_MIN;
    /// RILLS (TerrainGen2.md 17): the cut's depth in courses under the noise's
    /// top here (0 none), and within RILL_RING studs of a cut (no overhang
    /// band; the bricks a rill takes are all in this ring). `sb` stays the
    /// noise's top in smooth_column: biome_ground cuts whole bricks.
    uint8_t rill_d = 0;
    bool rill_near = false;
    /// FLOATING ISLANDS over the column (Docs/TerrainGen2.md 4): up to two
    /// runs of courses [lo, hi], lowest first, every one over all the ground
    /// can reach (band, jagged surface); each run's top, under and stone
    /// materials and its under depth. `bound_p` includes them.
    int sky_n = 0;
    /// The design's bridges are runs too (Docs/WorldDesigner.md 9): `span` of
    /// them, the lowest, maybe standing on the ground (sky_lo[0] == sb + 1).
    static constexpr int SKY_RUNS = 4;
    int sky_lo[SKY_RUNS] = {}, sky_hi[SKY_RUNS] = {};
    uint8_t sky_top[SKY_RUNS] = {}, sky_under[SKY_RUNS] = {}, sky_stone[SKY_RUNS] = {}, sky_ud[SKY_RUNS] = {};
    uint8_t span = 0;
    /// With runs: `bound_p` before they raised it -- the highest plate the
    /// ground can reach (TerrainGen2.md 18: the ground tile stops there).
    int ground_p = 0;
    /// THE DESIGN's word on the column (Docs/WorldDesigner.md): caves x this,
    /// an underground biome painted (-1 the generator's), a dug tunnel near,
    /// a trail's bed.
    float dcaves = 1.0f;
    int8_t dcave = -1;
    bool dtunnel = false;
    bool trail = false;
    bool pond = false;   ///< a network lake's bowl (its water is `river`)
    bool dsea = false;   ///< a designed sea cave is in reach
};

/// The top plate of the ground under any floating island: where a scan for
/// the ground (not an island) starts.
inline int ground_bound_p(const BColumn &c) {
    return c.sky_n > 0 ? std::min(c.ground_p, c.sky_lo[0] * 3 - 1) : c.bound_p;
}

/// 0 classic (Field), 1 biomes.
int gen_mode();
void set_gen_mode(int mode);
inline bool biomes_on() { return gen_mode() == 1; }

GenParams &gen_params();
void reset_gen_params();
void gen_params_from_dict(const godot::Dictionary &d);
/// Apply a Dictionary to any params block (the live one, or a copy the map
/// preview draws from while the live world keeps baking).
void apply_gen_dict(GenParams &p, const godot::Dictionary &d);
godot::Dictionary gen_params_to_dict();
godot::Dictionary gen_params_to_dict(const GenParams &p);
/// The defaults, the live params untouched.
GenParams default_gen_params();
/// The live world's design (null: none). As the params: only while nothing bakes.
void set_gen_design(std::shared_ptr<const Design> d);
/// A params copy changed by hand (its design): a new mark for the kept
/// networks, lakes and islands.
void gen_params_renew(GenParams &p);

/// PREVIEWS (world_preview.cpp). While it lives this thread's columns are a
/// params copy's own: kept apart from the live world's by `mark` (one a copy),
/// without the brick-jagged surface and the rills.
uint32_t new_preview_mark();
class GenScope {
public:
    explicit GenScope(uint32_t mark, bool no_rivers = false);
    ~GenScope();
    GenScope(const GenScope &) = delete;
    GenScope &operator=(const GenScope &) = delete;

private:
    uint32_t salt_;
    bool surf_, rills_, rivers_;
};
/// The column's ground in metres (absolute, unrounded), before rivers and trails.
float base_ground_m(const GenParams &p, uint32_t seed, int x, int z);
/// The column with lakes, rivers and trails, no bricks to follow.
BColumn plain_column(const GenParams &p, uint32_t seed, int x, int z);
/// A lake's or a river's water over the column (not a stream's or a rill's):
/// no house stands here.
bool standing_water(const GenParams &p, uint32_t seed, int x, int z);
/// Is a cell the world was made OPEN with (under its column's top) the water
/// of a designed sea cave? And the course a designed spring runs from in a
/// column, INT_MIN none.
bool sea_cave_water(const GenParams &p, int x, int yb, int z);
int design_spring(const GenParams &p, int x, int z);
/// What a cell is in the 3D view (its colour in `rgb`).
enum PreviewKind {
    PV_SKY = 0, PV_ROCK, PV_SOIL, PV_ORE, PV_WATER, PV_CAVE_WATER, PV_ISLAND, PV_TRAIL, PV_BUILDING, PV_BEDROCK,
    PV_CAVE = 16   ///< + the underground biome + 1 (16: a plain cave)
};
godot::Color cave_biome_colour(const GenParams &p, int id);
int preview_cell(const GenParams &p, const BColumn &c, uint32_t seed, int x, int yb, int z, uint8_t *rgb);
/// gen_preview over a params block made ready (inside a GenScope). mode 2: a
/// level cut `depth_m` under the surface, its caves by underground biome.
void preview_map(const GenParams &p, uint32_t seed, int cx, int cz, int w, int h, int step, int mode, float depth_m,
        uint8_t *px);

BColumn biome_column(const GenParams &p, uint32_t seed, int x, int z);

/// Cave pools (Docs/MineWater.md 14.8): the water level (a brick course,
/// water at and under it) of the pool region holding (x, yb, z), INT_MIN when
/// it has none. Shared by the generator (barriers) and BrickFluid (water).
constexpr int AQ_XZ = 40;
constexpr int AQ_Y = 12;
int cave_pool_level(const GenParams &p, uint32_t seed, int x, int yb, int z);
/// Is cave cell (x, yb, z) pool water? 1 yes, 0 no, -1 not worked out yet and
/// `may_compute` false (the main thread never works a region out: it asks
/// what the water's thread already has). Pools are a region's CLOSED pockets
/// under its level -- dips in cave floors, filled to their rims.
int cave_pool_water(const GenParams &p, uint32_t seed, int x, int yb, int z, bool may_compute);
/// 1 when the pool region holding (x, yb, z) is lava, not water (its
/// underground biome's fluid, Docs/TerrainGen2.md 3).
int cave_pool_lava(const GenParams &p, uint32_t seed, int x, int yb, int z);

/// A waterfall off a floating island's rim into column (x, z): the course
/// of its source (in this column's air, beside the island's top), INT_MIN
/// when none. A few hashed columns only (sky_falls); BrickFluid's springs.
int sky_fall_course(const GenParams &p, uint32_t seed, int x, int z);
/// May column (x, z) have a floating island over it? False is sure; true
/// asks biome_column. A few kept cells, no noise: for passes that would
/// not otherwise make the column (the sky light's floors).
bool sky_near(const GenParams &p, uint32_t seed, int x, int z);
/// Could any island reach a column of the stud rectangle [x0, x1) x [z0, z1)?
/// sky_near for a rectangle (kept spots, no noise): false means none does.
bool sky_near_rect(const GenParams &p, uint32_t seed, int x0, int z0, int x1, int z1);

/// A river's water over column (x, z): its top course (water at and under
/// it, over the bed), INT_MIN when the column is no channel. The first ask
/// of a continent builds its network (~0.1 s; others asking then wait).
int river_level_at(const GenParams &p, uint32_t seed, int x, int z);
/// A rill's cut at column (x, z) as its patch has it, courses (0 none); the
/// ground there is cut by whole bricks, so the column's top may be lower
/// (probes: BrickTerrain.rill_at).
int rill_at(const GenParams &p, uint32_t seed, int x, int z);
/// Builds (or finds kept) the river networks of the continents and the rill
/// patches over the square of half-side r studs round (x, z): run on a worker
/// ahead of the eye so the main thread never builds one (TerrainGen2.md 19).
int warm_gen(const GenParams &p, uint32_t seed, int x, int z, int r);
/// The main thread's first-ask costs: river builds, their us, river waits,
/// their us; the same for rill patches.
void gen_stalls(int64_t out[8]);
void gen_stalls_reset();
/// Where the main thread's builds came from (script frames: count).
godot::Dictionary gen_stalls_where();
void gen_mark_main_thread();
/// Probes: 1 a river's channel or bank (whole bricks, 17.2), 2 a stream's
/// (the noise's tops), 3 ground flooded beside a channel (a marsh), 0 neither.
int river_kind(const GenParams &p, uint32_t seed, int x, int z);
/// The river network of the continent under column (x, z): max_basin_km2,
/// mouths, river_km, longest_km, lakes (probes, tuning; TerrainGen2.md 19).
godot::Dictionary river_stats(const GenParams &p, uint32_t seed, int x, int z);
/// No rills on this thread while it lives (Docs/TerrainGen2.md 6b): the far
/// tier's columns, whose cells cannot show a cut 1-2 bricks wide, and would
/// build a rill patch (~14 ms) every 90 m out to kilometres.
class NoRills {
public:
    NoRills();
    ~NoRills();
    NoRills(const NoRills &) = delete;
    NoRills &operator=(const NoRills &) = delete;

private:
    bool was_;
};
/// Is a river's channel or a network lake within `extra_m` of column
/// (x, z)? For the far tier, whose cells stand for many columns (a narrow
/// channel would only show where a cell's middle fell in it). `water`, if
/// given, takes the water's top course there (TerrainGen2.md 19: a far cell
/// stands at the water, not at its banks).
bool river_near(const GenParams &p, uint32_t seed, int x, int z, float extra_m, int *water = nullptr);

/// Lakes above the sea: the water level (a course) of the lake over column
/// (x, z), INT_MIN when none; `bed`, when given, gets the course of its bowl's
/// floor. biome_column already has the bowl cut.
constexpr int LAKE_REGION = 384;
int lake_level_at(const GenParams &p, uint32_t seed, int x, int z, int *bed = nullptr);

/// BRICK-JAGGED CAVES (Docs/TerrainRegions.md 14.9, the user's idea of
/// 2026-12-02): the cave carving follows the pattern bricks. A pattern brick
/// on a cave's edge -- some of its cells cave air, the rest wall -- that is
/// mostly wall stays whole and sticks out into the cave; one mostly air is
/// cut out whole, leaving a notch. On tall bricks the same rule gives the odd
/// brick sticking up or down. The fit sets this once the world's library is
/// in (when the setting is on): the whole pattern brick over (x, yb, z) --
/// corner stud, bottom course, size -- or false. Null: caves as the noise
/// cuts them.
using CaveBrickFn = bool (*)(int x, int yb, int z, int &bx, int &bc, int &bz, int &sx, int &sh, int &sz);
void set_cave_hook(CaveBrickFn f);
/// THE BRICK-JAGGED SURFACE (Docs/TerrainRegions.md 15): the same hook for
/// the column's top. Where the smooth top crosses a pattern brick, the brick
/// is ground whole if most of its cells are under the line, air whole if
/// most are over it; `biome_column`'s `sb` is then the top of what stands.
/// Columns of the overhang band and lake bowls, and any brick touching one,
/// keep the noise's top. Null: the noise's top everywhere.
void set_surface_hook(CaveBrickFn f);
/// The column's top course as the noise has it (no jagged surface): what the
/// pattern library's depth bands go by, so a brick never depends on itself.
int smooth_top(uint32_t seed, int x, int z);
/// Is plate `yp` of column (x, z) in a floating island (island pieces on)?
/// For the brick fit (TerrainGen2.md 26): from the column before the
/// jagged surface, which asks the fit's bricks (so no loop).
bool island_cell(int x, int yp, int z);
/// The pattern library changed: what the generator keeps of its bricks goes.
void bump_gen_epoch();
/// A sampler's columns lent to the jagged caves' rule while it reads its
/// cells (`span` x `span`, x fastest, the first at (x0, z0)): the rule reads a
/// brick's other columns from them instead of making each again (a column
/// is ~0.8 us; a tile's 1296 of them were made twice). Lent for the scope.
class ColumnLoan {
public:
    ColumnLoan(const BColumn *cols, int x0, int z0, int span, uint32_t seed);
    ~ColumnLoan();
    ColumnLoan(const ColumnLoan &) = delete;
    ColumnLoan &operator=(const ColumnLoan &) = delete;

private:
    const BColumn *cols_;
    int x0_, z0_, span_;
    uint32_t seed_;
};
/// Cell (x, yb, z) against the caves as the noise cuts them (probes): 1 solid
/// only because its brick sticks out, -1 air only because its brick was cut
/// out, 0 as the noise has it.
int jag_at(uint32_t seed, int x, int yb, int z);
inline BColumn biome_column(uint32_t seed, int x, int z) { return biome_column(gen_params(), seed, x, z); }
/// The material of brick `yb` (absolute brick index) of the column, 0 air.
int biome_cell(const GenParams &p, const BColumn &c, uint32_t seed, int x, int yb, int z);
inline int biome_cell(const BColumn &c, uint32_t seed, int x, int yb, int z) {
    return biome_cell(gen_params(), c, seed, x, yb, z);
}
/// The top block the column shows from above (the coarse tier's colour).
int biome_top(const BColumn &c);
/// The far tier's PLAIN ground (Docs/TerrainGen2.md 22): the top of column
/// (x, z) in metres from its noise alone, unrounded -- no brick-exact top
/// (the jagged rule, rills, a river's water rule), which moves it a course or
/// two and was most of a far block's cost -- and its top material in `mat`.
/// A lake's bowl and a river's channel keep their course.
float far_plain_top(uint32_t seed, int x, int z, int *mat = nullptr);
/// The plate of the bedrock floor's top brick (all bedrock at and below it).
int biome_bedrock_plate();

godot::PackedStringArray biome_names();
/// The underground biome at cell (x, yb, z) of the column: its index in
/// GenParams::cave_biomes, -1 plain rock (Docs/TerrainGen2.md 3).
int cave_biome_at(const GenParams &p, const BColumn &c, uint32_t seed, int x, int yb, int z);
godot::PackedStringArray cave_biome_names();
/// RGB8, w*h pixels, centred on (cx, cz) studs, `step` studs a pixel.
/// mode 0: what the ground looks like from above, hill-shaded; 1: biomes.
/// `params`: overrides on a copy of the live params (empty: the live ones).
godot::PackedByteArray gen_preview(uint32_t seed, const godot::Dictionary &params, int cx, int cz,
        int w, int h, int step, int mode);

} // namespace brick
