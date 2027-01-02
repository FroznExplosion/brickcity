#include <chrono>
#include <climits>
#include <thread>
#include <condition_variable>
#include <memory>
#include <queue>
#include <mutex>
#include <unordered_map>
#include "terrain_biomes.h"
#include "world_design.h"

#include "brick_terrain.h"

#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/classes/script_backtrace.hpp>
#include <godot_cpp/variant/dictionary.hpp>

#include <algorithm>
#include <atomic>
#include <cmath>

using namespace godot;

namespace brick {

static std::atomic<int> g_mode{ 0 };
static GenParams g_params;
static bool g_params_ready = false;

int gen_mode() { return g_mode.load(std::memory_order_acquire); }
void set_gen_mode(int mode) { g_mode.store(mode, std::memory_order_release); }

static inline float clampf(float v, float lo, float hi) { return std::min(std::max(v, lo), hi); }
static inline float smooth01(float t) {
    t = clampf(t, 0.0f, 1.0f);
    return t * t * (3.0f - 2.0f * t);
}
static inline float smoothstep(float a, float b, float v) {
    return smooth01((v - a) / std::max(b - a, 1e-5f));
}
/// Bumped when the live params change: cached lakes are worked out again.
static int g_params_gen = 0;

static inline int fdiv(int a, int b) {
    const int q = a / b;
    return (a % b != 0 && ((a < 0) != (b < 0))) ? q - 1 : q;
}
static inline int fbrick(float metres) { return (int)std::floor(metres / BRICK_M); }

/// fBm over value noise sits well inside its nominal range (three octaves
/// rarely pass 0.5), so every macro noise is spread back out to about -1..1.
static inline float spread(float v) { return clampf(v * 1.9f, -1.0f, 1.0f); }

// --- defaults ----------------------------------------------------------------

static void sky_derive(GenParams &p);

static BiomeDef bdef(const char *name, int kind, float t, float h, float w, int top, int under,
        int ud, int under2, int u2d, int stone, float hill, int map) {
    BiomeDef b;
    b.name = name;
    b.kind = kind;
    b.temp = t;
    b.humid = h;
    b.weird = w;
    b.top = top;
    b.under = under;
    b.under_depth = ud;
    b.under2 = under2;
    b.under2_depth = u2d;
    b.stone = stone;
    b.hilliness = hill;
    b.map_colour = map;
    return b;
}

static OreDef odef(const char *name, int mat, float chance, float size, float lo, float hi) {
    OreDef o;
    o.name = name;
    o.material = mat;
    o.chance = chance;
    o.size = size;
    o.min_m = lo;
    o.max_m = hi;
    return o;
}

// The biome ids are these indices: the menu and the trees refer to them.
enum BiomeId {
    B_OCEAN = 0, B_BEACH, B_SHORE, B_RIVER, B_PLAINS, B_FOREST, B_BIRCH, B_DARK_FOREST,
    B_TAIGA, B_SNOWY_PLAINS, B_SNOWY_TAIGA, B_DESERT, B_SAVANNA, B_BADLANDS, B_JUNGLE,
    B_MEADOW, B_HILLS, B_STONY_PEAKS, B_SNOWY_PEAKS, B_SNOWY_BEACH, B_COUNT
};

/// Bumped whenever the generator's settings change (the jagged caves' caches).
static std::atomic<uint32_t> g_gen_epoch{ 1 };
/// A preview's own mark (GenScope), 0 for the live world: every kept column,
/// cave cell and brick is keyed by gen_ep(), so a thread that drew a preview
/// never hands its cells to the world, nor one preview's to the next (the
/// caches go by the params' ADDRESS, which a freed copy's successor can have).
static thread_local uint32_t t_ep_salt = 0;
static inline uint32_t gen_ep() {
    return g_gen_epoch.load(std::memory_order_acquire) ^ t_ep_salt;
}
static std::atomic<CaveBrickFn> g_cave{ nullptr };
static std::atomic<CaveBrickFn> g_surf{ nullptr };
/// This thread ignores the surface hook (the map preview, gen_preview): its
/// columns are the noise's, as with no world running. A map pixel is a lone
/// column 24 studs from the next, so each one worked the jagged surface and
/// the channels' flooding out afresh (14 s a map in a running world,
/// 2026-12-22). Its columns never reach a world's caches: those are keyed by
/// the params' address, and the preview has its own copy.
static thread_local bool t_no_surf = false;
static inline CaveBrickFn surf_fn() {
    return t_no_surf ? nullptr : g_surf.load(std::memory_order_relaxed);
}

GenParams default_gen_params() {
    GenParams p;
    // DEEP WORLDS (Docs/MineWorld.md 16): bedrock 300 bricks (126 m) under
    // the sea line, and everything that was laid out for a 48 m world
    // stretched to it (x 2.625 below the sea line): deepslate from a third
    // of the way down, each ore over the same share of the depth.
    p.bands.push_back(DeepBand{ -42.0f, MAT_DARK_STONE, true });
    p.ores = {
        odef("Coal", MAT_COAL, 0.50f, 1.8f, -52.0f, 70.0f),
        odef("Iron", MAT_IRON, 0.35f, 1.5f, -105.0f, 30.0f),
        odef("Copper", MAT_COPPER, 0.30f, 1.6f, -52.0f, 20.0f),
        odef("Gold", MAT_GOLD, 0.15f, 1.2f, -121.0f, -31.0f),
        odef("Redstone", MAT_REDSTONE, 0.20f, 1.4f, -126.0f, -63.0f),
        odef("Lapis", MAT_LAPIS, 0.12f, 1.2f, -118.0f, -21.0f),
        odef("Diamond", MAT_DIAMOND, 0.08f, 1.0f, -126.0f, -84.0f),
    };
    p.biomes.resize(B_COUNT);
    p.biomes[B_OCEAN] = bdef("Dry Ocean", BK_OCEAN, 0, 0, 0, MAT_SAND, MAT_SAND, 3, MAT_GRAVEL, 1, MAT_STONE, 0.25f, 47);
    p.biomes[B_BEACH] = bdef("Beach", BK_BEACH, 0, 0, 0, MAT_SAND, MAT_SAND, 3, MAT_SANDSTONE, 2, MAT_STONE, 0.0f, 29);
    p.biomes[B_SHORE] = bdef("Stony Shore", BK_SHORE, 0, 0, 0, MAT_STONE, MAT_STONE, 2, MAT_STONE, 0, MAT_STONE, 0.3f, 13);
    p.biomes[B_RIVER] = bdef("River", BK_RIVER, 0, 0, 0, MAT_SAND, MAT_SAND, 2, MAT_GRAVEL, 1, MAT_STONE, 0.0f, 44);
    p.biomes[B_PLAINS] = bdef("Plains", BK_LAND, 0.10f, -0.10f, 0.0f, MAT_GRASS, MAT_DIRT, 3, MAT_DIRT, 0, MAT_STONE, 0.12f, 7);
    p.biomes[B_FOREST] = bdef("Forest", BK_LAND, 0.15f, 0.30f, 0.0f, MAT_GRASS, MAT_DIRT, 3, MAT_DIRT, 0, MAT_STONE, 0.55f, 41);
    p.biomes[B_BIRCH] = bdef("Birch Forest", BK_LAND, -0.05f, 0.10f, 0.0f, MAT_GRASS, MAT_DIRT, 3, MAT_DIRT, 0, MAT_STONE, 0.45f, 38);
    p.biomes[B_DARK_FOREST] = bdef("Dark Forest", BK_LAND, 0.30f, 0.65f, 0.0f, MAT_DARK_GRASS, MAT_DIRT, 3, MAT_DIRT, 0, MAT_STONE, 0.60f, 34);
    p.biomes[B_TAIGA] = bdef("Taiga", BK_LAND, -0.50f, 0.30f, 0.0f, MAT_COLD_GRASS, MAT_DIRT, 3, MAT_DIRT, 0, MAT_STONE, 0.70f, 39);
    p.biomes[B_SNOWY_PLAINS] = bdef("Snowy Plains", BK_LAND, -0.90f, -0.30f, 0.0f, MAT_SNOW, MAT_DIRT, 3, MAT_DIRT, 0, MAT_STONE, 0.15f, 0);
    p.biomes[B_SNOWY_TAIGA] = bdef("Snowy Taiga", BK_LAND, -0.90f, 0.35f, 0.0f, MAT_SNOW, MAT_DIRT, 3, MAT_DIRT, 0, MAT_STONE, 0.60f, 48);
    p.biomes[B_DESERT] = bdef("Desert", BK_LAND, 0.80f, -0.70f, 0.0f, MAT_SAND, MAT_SAND, 3, MAT_SANDSTONE, 4, MAT_STONE, 0.35f, 30);
    p.biomes[B_SAVANNA] = bdef("Savanna", BK_LAND, 0.55f, -0.35f, 0.0f, MAT_DRY_GRASS, MAT_DIRT, 3, MAT_DIRT, 0, MAT_STONE, 0.30f, 33);
    p.biomes[B_BADLANDS] = bdef("Badlands", BK_LAND, 0.85f, -0.45f, 0.8f, MAT_RED_SAND, MAT_RED_SAND, 1, MAT_TERRA_ORANGE, 0, MAT_TERRA_ORANGE, 1.10f, 60);
    p.biomes[B_JUNGLE] = bdef("Jungle", BK_LAND, 0.70f, 0.70f, 0.0f, MAT_LUSH_GRASS, MAT_DIRT, 3, MAT_DIRT, 0, MAT_STONE, 0.90f, 35);
    p.biomes[B_MEADOW] = bdef("Meadow", BK_LAND, -0.25f, -0.10f, -0.8f, MAT_LUSH_GRASS, MAT_DIRT, 3, MAT_DIRT, 0, MAT_STONE, 0.25f, 36);
    p.biomes[B_HILLS] = bdef("Windswept Hills", BK_HILLS, 0, 0, 0, MAT_GRASS, MAT_DIRT, 2, MAT_DIRT, 0, MAT_STONE, 1.00f, 63);
    p.biomes[B_STONY_PEAKS] = bdef("Stony Peaks", BK_PEAKS, 0, 0, 0, MAT_STONE, MAT_STONE, 2, MAT_STONE, 0, MAT_STONE, 1.00f, 2);
    p.biomes[B_SNOWY_PEAKS] = bdef("Snowy Peaks", BK_SNOWY_PEAKS, 0, 0, 0, MAT_SNOW, MAT_SNOW, 2, MAT_STONE, 0, MAT_STONE, 1.00f, 12);
    p.biomes[B_SNOWY_BEACH] = bdef("Snowy Beach", BK_SNOWY_BEACH, 0, 0, 0, MAT_SNOW, MAT_SAND, 3, MAT_SANDSTONE, 1, MAT_STONE, 0.0f, 32);
    // Cliffs (15.11): every land biome has them; flat ones fewer, badlands
    // and the peaks most. Water's edges (ocean, beaches, shore, river) none.
    for (BiomeDef &b : p.biomes) {
        b.cliffs = (b.kind == BK_LAND || b.kind == BK_HILLS || b.kind == BK_PEAKS || b.kind == BK_SNOWY_PEAKS) ? 0.8f : 0.0f;
    }
    p.biomes[B_PLAINS].cliffs = 0.6f;
    p.biomes[B_MEADOW].cliffs = 0.6f;
    p.biomes[B_SNOWY_PLAINS].cliffs = 0.6f;
    p.biomes[B_BADLANDS].cliffs = 1.0f;
    p.biomes[B_STONY_PEAKS].cliffs = 1.0f;
    p.biomes[B_SNOWY_PEAKS].cliffs = 1.0f;
    // Floating islands (TerrainGen2.md 4): any biome may have them; by
    // default the wild ones do, the plain and the farmed ones not.
    auto sky = [&](int id, float amount, float size, float height) {
        BiomeDef &b = p.biomes[(size_t)id];
        b.sky = amount;
        b.sky_size_m = size;
        b.sky_height_m = height;
    };
    sky(B_OCEAN, 0.05f, 45.0f, 35.0f);
    sky(B_JUNGLE, 0.35f, 30.0f, 38.0f);
    sky(B_MEADOW, 0.25f, 26.0f, 34.0f);
    sky(B_DARK_FOREST, 0.12f, 24.0f, 32.0f);
    sky(B_TAIGA, 0.08f, 24.0f, 36.0f);
    sky(B_SAVANNA, 0.10f, 34.0f, 36.0f);
    sky(B_BADLANDS, 0.20f, 28.0f, 34.0f);
    sky(B_HILLS, 0.30f, 30.0f, 36.0f);
    sky(B_STONY_PEAKS, 0.20f, 28.0f, 30.0f);
    sky(B_SNOWY_PEAKS, 0.15f, 26.0f, 28.0f);
    // Landforms (TerrainGen2.md 1): ReTerraForged's nine, in metres.
    auto lf = [](const char *name, int kind, float w, float base, float height, float size, float cliffs) {
        LandformDef L;
        L.name = name;
        L.kind = kind;
        L.weight = w;
        L.base_m = base;
        L.height_m = height;
        L.size_m = size;
        L.cliffs = cliffs;
        return L;
    };
    p.landforms = {
        lf("Steppe", LF_STEPPE, 0.8f, 1.0f, 4.0f, 500.0f, 0.3f),
        lf("Plains", LF_PLAINS, 1.2f, 1.0f, 7.0f, 350.0f, 0.5f),
        lf("Hills", LF_HILLS, 1.0f, 2.0f, 20.0f, 260.0f, 0.8f),
        lf("Dales", LF_DALES, 0.8f, 2.0f, 16.0f, 320.0f, 0.7f),
        lf("Plateau", LF_PLATEAU, 0.5f, 4.0f, 26.0f, 520.0f, 1.3f),
        lf("Badlands", LF_BADLANDS, 0.4f, 3.0f, 26.0f, 300.0f, 1.5f),
        lf("Torridonian", LF_TORRIDONIAN, 0.5f, 2.0f, 22.0f, 300.0f, 1.2f),
        lf("Mountains", LF_MOUNTAINS, 0.9f, 8.0f, 70.0f, 650.0f, 1.0f),
        lf("Volcano", LF_VOLCANO, 0.08f, 2.0f, 70.0f, 420.0f, 0.6f),
    };
    // Underground biomes (TerrainGen2.md 3): Minecraft's and a few more, made
    // of the ground materials there already are.
    auto cb = [](const char *name, float t, float h, float w, float lo, float hi, int stone, int deep,
            int floor, int ceiling, float cover, int spike, float spikes, int spike_len, float cheese,
            float spaghetti, float noodles, float pillars, int fluid, float ores, int map) {
        CaveBiomeDef b;
        b.name = name;
        b.temp = t;
        b.humid = h;
        b.weird = w;
        b.min_depth_m = lo;
        b.max_depth_m = hi;
        b.stone = stone;
        b.deep = deep;
        b.floor = floor;
        b.ceiling = ceiling;
        b.cover = cover;
        b.spike = spike;
        b.spikes = spikes;
        b.spike_len = spike_len;
        b.cheese = cheese;
        b.spaghetti = spaghetti;
        b.noodles = noodles;
        b.pillars = pillars;
        b.fluid = fluid;
        b.ores = ores;
        b.map_colour = map;
        return b;
    };
    // Climate points spread round the middle so each biome gets a fair share
    // of the depths it is allowed (TerrainGen2.md 12: the first points were at
    // the climate's edges, and Lush, Flooded, Magma and Deep Dark got 1-2 %).
    // Shallow caves run cold (banding), so Ice sits far out at -0.9; deep ones
    // run warm, so Deep Dark is not cold.
    p.cave_biomes = {
        cb("Lush Caves", 0.25f, 0.4f, -0.1f, 4.0f, 70.0f, 0, 0, MAT_LUSH_GRASS, MAT_LEAVES, 0.85f,
                MAT_LEAVES, 0.12f, 3, 1.2f, 1.0f, 0.6f, 1.2f, CF_POOLS, 1.0f, 35),
        cb("Dripstone Caves", 0.3f, -0.5f, 0.0f, 8.0f, 100.0f, MAT_TERRA_CREAM, MAT_TERRA_RED, MAT_CLAY, 0, 0.5f,
                MAT_TERRA_CREAM, 0.45f, 5, 1.0f, 1.2f, 0.5f, 1.5f, CF_POOLS, 1.3f, 60),
        cb("Crystal Caves", 0.0f, -0.1f, 0.6f, 25.0f, 400.0f, MAT_DIORITE, MAT_DIORITE, 0, MAT_GLASS, 0.35f,
                MAT_GLASS, 0.35f, 4, 0.6f, 0.7f, 2.5f, 0.5f, CF_DRY, 1.6f, 38),
        cb("Fungal Caves", -0.1f, 0.1f, -0.6f, 10.0f, 90.0f, 0, 0, MAT_PODZOL, MAT_RED_LEAVES, 0.9f,
                MAT_PALE_WOOD, 0.1f, 4, 1.6f, 0.4f, 0.0f, 1.6f, CF_WORLD, 0.8f, 34),
        cb("Ice Caves", -0.9f, 0.0f, 0.0f, 2.0f, 60.0f, 0, 0, MAT_SNOW, MAT_ICE, 0.8f,
                MAT_ICE, 0.35f, 4, 1.0f, 1.0f, 1.0f, 1.0f, CF_DRY, 1.0f, 0),
        cb("Flooded Caves", -0.35f, 0.6f, 0.25f, 6.0f, 80.0f, 0, 0, MAT_CLAY, 0, 0.7f,
                0, 0.0f, 4, 1.3f, 1.3f, 0.5f, 1.0f, CF_FLOODED, 0.9f, 47),
        cb("Magma Depths", 0.75f, -0.1f, -0.1f, 60.0f, 400.0f, MAT_DARK_STONE, MAT_DARK_STONE, MAT_OBSIDIAN,
                MAT_TERRA_RED, 0.5f, 0, 0.0f, 4, 1.2f, 1.0f, 0.5f, 1.0f, CF_LAVA, 1.2f, 63),
        cb("Deep Dark", 0.2f, 0.2f, -0.4f, 85.0f, 400.0f, MAT_DARK_STONE, MAT_DARK_STONE, MAT_DARK_GRASS, 0,
                0.7f, 0, 0.0f, 4, 1.5f, 0.6f, 0.3f, 1.8f, CF_DRY, 0.7f, 12),
    };
    sky_derive(p);
    return p;
}

void reset_gen_params() {
    ++g_params_gen;
    g_params = default_gen_params();
    g_params_ready = true;
    g_gen_epoch.fetch_add(1);
}

void set_gen_design(std::shared_ptr<const Design> d) {
    GenParams &p = gen_params();
    p.design = std::move(d);
    sky_derive(p);      // the river networks', rills' and lakes' key
    ++g_params_gen;
    g_gen_epoch.fetch_add(1);
}

void gen_params_renew(GenParams &p) { sky_derive(p); }

GenParams &gen_params() {
    if (!g_params_ready) {
        reset_gen_params();
    }
    return g_params;
}

namespace {
struct ThreadCacheBin {
    std::vector<std::pair<void (*)(void *), void *>> v;
    ~ThreadCacheBin() {
        for (auto &e : v) {
            e.first(e.second);
        }
    }
};
thread_local ThreadCacheBin t_cache_bin;
} // namespace

void thread_cache_free_at_exit(void (*fn)(void *), void *p) {
    t_cache_bin.v.emplace_back(fn, p);
}

void bump_gen_epoch() {
    g_gen_epoch.fetch_add(1);
}

void set_cave_hook(CaveBrickFn f) {
    if (g_cave.exchange(f) != f) {
        g_gen_epoch.fetch_add(1);
    }
}

void set_surface_hook(CaveBrickFn f) {
    if (g_surf.exchange(f) != f) {
        g_gen_epoch.fetch_add(1);
    }
}

// --- Dictionary <-> params ----------------------------------------------------

#define GP_FLOAT(key, field) \
    if (d.has(key)) { p.field = (float)(double)d[key]; }
#define GP_INT(key, field) \
    if (d.has(key)) { p.field = (int)d[key]; }
#define GP_BOOL(key, field) \
    if (d.has(key)) { p.field = (bool)d[key]; }

static int clamp_mat(int m) { return std::min(std::max(m, 1), (int)MATERIAL_COUNT - 1); }

void gen_params_from_dict(const Dictionary &d) {
    apply_gen_dict(gen_params(), d);
    ++g_params_gen;     // lakes are worked out again
    g_gen_epoch.fetch_add(1);   // and the jagged caves' kept columns
}

void apply_gen_dict(GenParams &p, const Dictionary &d) {
    GP_FLOAT("height_scale", height_scale)
    GP_FLOAT("sea_m", sea_m)
    GP_FLOAT("continent_size_m", continent_size_m)
    GP_FLOAT("continent_jitter", continent_jitter)
    GP_FLOAT("continent_skip", continent_skip)
    GP_FLOAT("continent_variance", continent_variance)
    GP_FLOAT("continent_warp", continent_warp)
    GP_FLOAT("coast_roughness", coast_roughness)
    GP_FLOAT("coast_detail_m", coast_detail_m)
    GP_FLOAT("deep_ocean_pt", deep_ocean_pt)
    GP_FLOAT("shelf_pt", shelf_pt)
    GP_FLOAT("shore_pt", shore_pt)
    GP_FLOAT("coast_pt", coast_pt)
    GP_FLOAT("inland_pt", inland_pt)
    GP_FLOAT("land_height_m", land_height_m)
    GP_FLOAT("uplift_m", uplift_m)
    GP_FLOAT("island_amount", island_amount)
    GP_FLOAT("island_size_m", island_size_m)
    GP_FLOAT("ocean_depth_m", ocean_depth_m)
    GP_FLOAT("deep_ocean_m", deep_ocean_m)
    GP_FLOAT("trench_m", trench_m)
    GP_FLOAT("landform_region_m", landform_region_m)
    GP_FLOAT("landform_blend", landform_blend)
    GP_FLOAT("landform_scale", landform_scale)
    GP_FLOAT("mountain_variety", mountain_variety)
    GP_FLOAT("detail_height_m", detail_height_m)
    GP_FLOAT("temp_contrast", temp_contrast)
    GP_FLOAT("humid_contrast", humid_contrast)
    GP_FLOAT("temp_min", temp_min)
    GP_FLOAT("temp_max", temp_max)
    GP_FLOAT("humid_min", humid_min)
    GP_FLOAT("humid_max", humid_max)
    GP_FLOAT("climate_warp_m", climate_warp_m)
    GP_FLOAT("climate_edge_m", climate_edge_m)
    GP_FLOAT("coast_humidity", coast_humidity)
    GP_BOOL("rivers", rivers)
    GP_FLOAT("river_area_km2", river_area_km2)
    GP_BOOL("river_tie", river_tie)
    GP_FLOAT("river_tilt_m", river_tilt_m)
    GP_FLOAT("river_width_m", river_width_m)
    GP_FLOAT("river_width_max_m", river_width_max_m)
    GP_FLOAT("river_depth_m", river_depth_m)
    GP_FLOAT("river_bank_m", river_bank_m)
    GP_FLOAT("river_valley_m", river_valley_m)
    GP_FLOAT("river_gradient", river_gradient)
    GP_FLOAT("river_fall_m", river_fall_m)
    GP_FLOAT("river_meander", river_meander)
    GP_BOOL("streams", streams)
    GP_FLOAT("stream_area_km2", stream_area_km2)
    GP_FLOAT("stream_width_m", stream_width_m)
    GP_FLOAT("stream_valley_m", stream_valley_m)
    GP_BOOL("rills", rills)
    GP_INT("rill_cells", rill_cells)
    GP_INT("ground_grid", ground_grid)
    GP_INT("smooth_ground", smooth_ground)
    GP_FLOAT("shelves", shelves)
    GP_FLOAT("shelf_m", shelf_m)
    GP_BOOL("steep_rock", steep_rock)
    GP_BOOL("far_lands", far_lands)
    GP_FLOAT("far_lands_intensity", far_lands_intensity)
    GP_FLOAT("cliff_amount", cliff_amount)
    GP_FLOAT("cliff_step_m", cliff_step_m)
    GP_FLOAT("cliff_floor_m", cliff_floor_m)
    GP_FLOAT("overhang_amount", overhang_amount)
    GP_FLOAT("overhang_size_m", overhang_size_m)
    GP_FLOAT("beach_width_m", beach_width_m)
    GP_INT("basin_sand_depth", basin_sand_depth)
    GP_BOOL("water", water)
    GP_BOOL("lava_pools", lava_pools)
    GP_FLOAT("lava_m", lava_m)
    GP_BOOL("springs", springs)
    GP_FLOAT("spring_chance", spring_chance)
    GP_BOOL("lakes", lakes)
    GP_FLOAT("lake_chance", lake_chance)
    GP_BOOL("cave_pools", cave_pools)
    GP_FLOAT("cave_pool_chance", cave_pool_chance)
    GP_BOOL("caves", caves)
    GP_BOOL("deep_caves", deep_caves)
    GP_FLOAT("cave_warp_m", cave_warp_m)
    GP_FLOAT("cave_entrances", cave_entrances)
    GP_FLOAT("spaghetti", spaghetti)
    GP_FLOAT("spaghetti_size_m", spaghetti_size_m)
    GP_FLOAT("spaghetti_width", spaghetti_width)
    GP_FLOAT("spaghetti_squash", spaghetti_squash)
    GP_FLOAT("spaghetti_pinch", spaghetti_pinch)
    GP_FLOAT("noodles", noodles)
    GP_FLOAT("noodle_size_m", noodle_size_m)
    GP_FLOAT("cheese", cheese)
    GP_FLOAT("cheese_size_m", cheese_size_m)
    GP_FLOAT("cheese_from_m", cheese_from_m)
    GP_FLOAT("pillars", pillars)
    GP_FLOAT("cave_min_depth_m", cave_min_depth_m)
    GP_FLOAT("cave_max_depth_m", cave_max_depth_m)
    GP_BOOL("ravines", ravines)
    GP_FLOAT("ravine_width", ravine_width)
    GP_FLOAT("ravine_depth_m", ravine_depth_m)
    GP_FLOAT("biome_scale_m", biome_scale_m)
    GP_FLOAT("temp_offset", temp_offset)
    GP_FLOAT("humid_offset", humid_offset)
    GP_FLOAT("snow_line_m", snow_line_m)
    GP_FLOAT("bedrock_m", bedrock_m)
    GP_FLOAT("stone_patches", stone_patches)
    GP_BOOL("cave_slivers", cave_slivers)
    GP_BOOL("underground_biomes", underground_biomes)
    GP_FLOAT("cave_biome_size_m", cave_biome_size_m)
    GP_FLOAT("cave_biome_height_m", cave_biome_height_m)
    GP_FLOAT("cave_biome_coverage", cave_biome_coverage)
    GP_FLOAT("cave_climate_influence", cave_climate_influence)
    GP_FLOAT("cave_banding", cave_banding)
    GP_BOOL("sky_islands", sky_islands)
    GP_FLOAT("sky_amount", sky_amount)
    GP_FLOAT("sky_density", sky_density)
    GP_FLOAT("sky_height_var", sky_height_var)
    GP_FLOAT("sky_thickness", sky_thickness)
    GP_INT("sky_underside", sky_underside)
    GP_INT("sky_layers", sky_layers)
    GP_FLOAT("sky_layer_gap_m", sky_layer_gap_m)
    GP_FLOAT("sky_erosion", sky_erosion)
    GP_FLOAT("sky_falls", sky_falls)
    // Guard rails: a zero scale is a division by zero and a world of NaN.
    p.continent_size_m = std::max(p.continent_size_m, 200.0f);
    p.continent_jitter = clampf(p.continent_jitter, 0.0f, 1.0f);
    p.island_size_m = std::max(p.island_size_m, 50.0f);
    p.coast_detail_m = std::max(p.coast_detail_m, 20.0f);
    p.landform_region_m = std::max(p.landform_region_m, 50.0f);
    p.landform_scale = std::max(p.landform_scale, 0.05f);
    // The control points in order, each at least a little past the last.
    p.deep_ocean_pt = clampf(p.deep_ocean_pt, 0.0f, 0.95f);
    p.shelf_pt = clampf(p.shelf_pt, p.deep_ocean_pt + 0.005f, 0.96f);
    p.shore_pt = clampf(p.shore_pt, p.shelf_pt + 0.005f, 0.97f);
    p.coast_pt = clampf(p.coast_pt, p.shore_pt + 0.005f, 0.98f);
    p.inland_pt = clampf(p.inland_pt, p.coast_pt + 0.005f, 0.99f);
    p.river_area_km2 = clampf(p.river_area_km2, 0.1f, 200.0f);
    p.river_tilt_m = clampf(p.river_tilt_m, 0.0f, 20.0f);
    p.river_width_m = clampf(p.river_width_m, 0.5f, 60.0f);
    p.river_width_max_m = clampf(p.river_width_max_m, p.river_width_m, 120.0f);
    p.river_depth_m = clampf(p.river_depth_m, 0.4f, 8.0f);
    p.river_bank_m = clampf(p.river_bank_m, 0.0f, 40.0f);
    p.river_valley_m = clampf(p.river_valley_m, 0.0f, 200.0f);
    p.river_gradient = clampf(p.river_gradient, 0.0f, 0.5f);
    p.river_fall_m = clampf(p.river_fall_m, 0.5f, 40.0f);
    p.river_meander = clampf(p.river_meander, 0.0f, 1.5f);
    p.stream_area_km2 = clampf(p.stream_area_km2, 0.02f, p.river_area_km2);
    p.stream_width_m = clampf(p.stream_width_m, 0.35f, p.river_width_m);
    p.stream_valley_m = clampf(p.stream_valley_m, 0.0f, 100.0f);
    p.rill_cells = std::min(std::max(p.rill_cells, 2), 2000);
    p.ground_grid = p.ground_grid >= 2 ? 2 : 1;
    p.smooth_ground = std::min(std::max(p.smooth_ground, 0), 4);
    p.shelves = clampf(p.shelves, 0.0f, 1.0f);
    p.shelf_m = clampf(p.shelf_m, 0.42f, 12.0f);
    p.biome_scale_m = std::max(p.biome_scale_m, 50.0f);
    p.cliff_step_m = std::max(p.cliff_step_m, 1.0f);
    p.overhang_size_m = clampf(p.overhang_size_m, 0.0f, 30.0f);
    p.cave_max_depth_m = clampf(p.cave_max_depth_m, 0.0f, 60.0f);
    p.ravine_depth_m = clampf(p.ravine_depth_m, 0.0f, 60.0f);
    p.basin_sand_depth = std::max(p.basin_sand_depth, 1);
    p.cave_biome_size_m = std::max(p.cave_biome_size_m, 10.0f);
    p.cave_biome_height_m = std::max(p.cave_biome_height_m, 4.0f);
    p.cave_biome_coverage = clampf(p.cave_biome_coverage, 0.0f, 1.0f);
    p.cave_climate_influence = clampf(p.cave_climate_influence, 0.0f, 1.0f);
    p.cave_banding = clampf(p.cave_banding, -1.0f, 1.0f);
    p.sky_amount = clampf(p.sky_amount, 0.0f, 10.0f);
    p.sky_density = clampf(p.sky_density, 0.25f, 200.0f);
    p.sky_height_var = clampf(p.sky_height_var, 0.0f, 1.0f);
    p.sky_thickness = clampf(p.sky_thickness, 0.1f, 4.0f);
    p.sky_underside = std::min(std::max(p.sky_underside, 0), 3);
    p.sky_layers = std::min(std::max(p.sky_layers, 1), 3);
    p.sky_layer_gap_m = clampf(p.sky_layer_gap_m, 4.0f, 200.0f);
    p.sky_erosion = clampf(p.sky_erosion, 0.0f, 1.0f);
    p.sky_falls = clampf(p.sky_falls, 0.0f, 1.0f);

    if (d.has("bands")) {
        const Array a = d["bands"];
        p.bands.clear();
        for (int i = 0; i < a.size(); ++i) {
            const Dictionary b = a[i];
            DeepBand band;
            band.top_m = (float)(double)b.get("top_m", -16.0);
            band.material = clamp_mat((int)b.get("material", (int)MAT_DARK_STONE));
            band.enabled = (bool)b.get("enabled", true);
            p.bands.push_back(band);
        }
    }
    if (d.has("ores")) {
        const Array a = d["ores"];
        for (int i = 0; i < a.size() && i < (int)p.ores.size(); ++i) {
            const Dictionary o = a[i];
            OreDef &od = p.ores[(size_t)i];
            od.chance = clampf((float)(double)o.get("chance", od.chance), 0.0f, 1.0f);
            od.size = clampf((float)(double)o.get("size", od.size), 0.5f, 3.0f);
            od.min_m = (float)(double)o.get("min_m", od.min_m);
            od.max_m = (float)(double)o.get("max_m", od.max_m);
        }
    }
    if (d.has("biomes")) {
        const Array a = d["biomes"];
        for (int i = 0; i < a.size() && i < (int)p.biomes.size(); ++i) {
            const Dictionary o = a[i];
            BiomeDef &b = p.biomes[(size_t)i];
            b.enabled = (bool)o.get("enabled", b.enabled);
            b.temp = clampf((float)(double)o.get("temp", b.temp), -1.0f, 1.0f);
            b.humid = clampf((float)(double)o.get("humid", b.humid), -1.0f, 1.0f);
            b.weird = clampf((float)(double)o.get("weird", b.weird), -1.0f, 1.0f);
            b.top = clamp_mat((int)o.get("top", b.top));
            b.under = clamp_mat((int)o.get("under", b.under));
            b.under2 = clamp_mat((int)o.get("under2", b.under2));
            b.stone = clamp_mat((int)o.get("stone", b.stone));
            b.under_depth = std::max((int)o.get("under_depth", b.under_depth), 0);
            b.under2_depth = std::max((int)o.get("under2_depth", b.under2_depth), 0);
            b.hilliness = clampf((float)(double)o.get("hilliness", b.hilliness), 0.0f, 3.0f);
            b.cliffs = clampf((float)(double)o.get("cliffs", b.cliffs), 0.0f, 1.0f);
            b.sky = clampf((float)(double)o.get("sky", b.sky), 0.0f, 1.0f);
            b.sky_size_m = clampf((float)(double)o.get("sky_size_m", b.sky_size_m), 4.0f, 400.0f);
            b.sky_size_var = clampf((float)(double)o.get("sky_size_var", b.sky_size_var), 0.0f, 1.0f);
            b.sky_height_m = clampf((float)(double)o.get("sky_height_m", b.sky_height_m), 6.0f, 300.0f);
        }
    }
    if (d.has("cave_biomes")) {
        // By index, as the biomes (presets merge them by name first).
        const Array a = d["cave_biomes"];
        for (int i = 0; i < a.size() && i < (int)p.cave_biomes.size(); ++i) {
            const Dictionary o = a[i];
            CaveBiomeDef &b = p.cave_biomes[(size_t)i];
            auto mat0 = [](int m) { return m <= 0 ? 0 : clamp_mat(m); };
            b.enabled = (bool)o.get("enabled", b.enabled);
            b.temp = clampf((float)(double)o.get("temp", b.temp), -1.0f, 1.0f);
            b.humid = clampf((float)(double)o.get("humid", b.humid), -1.0f, 1.0f);
            b.weird = clampf((float)(double)o.get("weird", b.weird), -1.0f, 1.0f);
            b.min_depth_m = clampf((float)(double)o.get("min_depth_m", b.min_depth_m), 0.0f, 400.0f);
            b.max_depth_m = clampf((float)(double)o.get("max_depth_m", b.max_depth_m), b.min_depth_m, 400.0f);
            b.stone = mat0((int)o.get("stone", b.stone));
            b.deep = mat0((int)o.get("deep", b.deep));
            b.floor = mat0((int)o.get("floor", b.floor));
            b.ceiling = mat0((int)o.get("ceiling", b.ceiling));
            b.cover = clampf((float)(double)o.get("cover", b.cover), 0.0f, 1.0f);
            b.spike = mat0((int)o.get("spike", b.spike));
            b.spikes = clampf((float)(double)o.get("spikes", b.spikes), 0.0f, 1.0f);
            b.spike_len = std::min(std::max((int)o.get("spike_len", b.spike_len), 1), 12);
            b.cheese = clampf((float)(double)o.get("cheese", b.cheese), 0.0f, 3.0f);
            b.spaghetti = clampf((float)(double)o.get("spaghetti", b.spaghetti), 0.0f, 3.0f);
            b.noodles = clampf((float)(double)o.get("noodles", b.noodles), 0.0f, 3.0f);
            b.pillars = clampf((float)(double)o.get("pillars", b.pillars), 0.0f, 3.0f);
            b.fluid = std::min(std::max((int)o.get("fluid", b.fluid), (int)CF_WORLD), (int)CF_LAVA);
            b.ores = clampf((float)(double)o.get("ores", b.ores), 0.0f, 4.0f);
        }
    }
    if (d.has("landforms")) {
        const Array a = d["landforms"];
        for (int i = 0; i < a.size() && i < (int)p.landforms.size(); ++i) {
            const Dictionary o = a[i];
            LandformDef &L = p.landforms[(size_t)i];
            L.weight = clampf((float)(double)o.get("weight", L.weight), 0.0f, 10.0f);
            L.base_m = clampf((float)(double)o.get("base_m", L.base_m), -20.0f, 100.0f);
            L.height_m = clampf((float)(double)o.get("height_m", L.height_m), 0.0f, 300.0f);
            L.size_m = clampf((float)(double)o.get("size_m", L.size_m), 20.0f, 5000.0f);
            L.cliffs = clampf((float)(double)o.get("cliffs", L.cliffs), 0.0f, 2.0f);
        }
    }
    sky_derive(p);
}

Dictionary gen_params_to_dict() { return gen_params_to_dict(gen_params()); }

Dictionary gen_params_to_dict(const GenParams &p) {
    Dictionary d;
    d["height_scale"] = p.height_scale;
    d["sea_m"] = p.sea_m;
    d["continent_size_m"] = p.continent_size_m;
    d["continent_jitter"] = p.continent_jitter;
    d["continent_skip"] = p.continent_skip;
    d["continent_variance"] = p.continent_variance;
    d["continent_warp"] = p.continent_warp;
    d["coast_roughness"] = p.coast_roughness;
    d["coast_detail_m"] = p.coast_detail_m;
    d["deep_ocean_pt"] = p.deep_ocean_pt;
    d["shelf_pt"] = p.shelf_pt;
    d["shore_pt"] = p.shore_pt;
    d["coast_pt"] = p.coast_pt;
    d["inland_pt"] = p.inland_pt;
    d["land_height_m"] = p.land_height_m;
    d["uplift_m"] = p.uplift_m;
    d["island_amount"] = p.island_amount;
    d["island_size_m"] = p.island_size_m;
    d["ocean_depth_m"] = p.ocean_depth_m;
    d["deep_ocean_m"] = p.deep_ocean_m;
    d["trench_m"] = p.trench_m;
    d["landform_region_m"] = p.landform_region_m;
    d["landform_blend"] = p.landform_blend;
    d["landform_scale"] = p.landform_scale;
    d["mountain_variety"] = p.mountain_variety;
    d["detail_height_m"] = p.detail_height_m;
    d["temp_contrast"] = p.temp_contrast;
    d["humid_contrast"] = p.humid_contrast;
    d["temp_min"] = p.temp_min;
    d["temp_max"] = p.temp_max;
    d["humid_min"] = p.humid_min;
    d["humid_max"] = p.humid_max;
    d["climate_warp_m"] = p.climate_warp_m;
    d["climate_edge_m"] = p.climate_edge_m;
    d["coast_humidity"] = p.coast_humidity;
    d["rivers"] = p.rivers;
    d["river_area_km2"] = p.river_area_km2;
    d["river_tie"] = p.river_tie;
    d["river_tilt_m"] = p.river_tilt_m;
    d["river_width_m"] = p.river_width_m;
    d["river_width_max_m"] = p.river_width_max_m;
    d["river_depth_m"] = p.river_depth_m;
    d["river_bank_m"] = p.river_bank_m;
    d["river_valley_m"] = p.river_valley_m;
    d["river_gradient"] = p.river_gradient;
    d["river_fall_m"] = p.river_fall_m;
    d["river_meander"] = p.river_meander;
    d["streams"] = p.streams;
    d["stream_area_km2"] = p.stream_area_km2;
    d["stream_width_m"] = p.stream_width_m;
    d["stream_valley_m"] = p.stream_valley_m;
    d["rills"] = p.rills;
    d["rill_cells"] = p.rill_cells;
    d["ground_grid"] = p.ground_grid;
    if (p.smooth_ground > 0) {
        // Only when on: a world's saves are named by a hash of these settings
        // (mine_world.gd save_path), and a key more would lose every older
        // world its edits.
        d["smooth_ground"] = p.smooth_ground;
    }
    if (p.shelves > 0.0f) {   // ...and these, for the same reason
        d["shelves"] = p.shelves;
        d["shelf_m"] = p.shelf_m;
    }
    if (p.steep_rock) {
        d["steep_rock"] = true;
    }
    d["far_lands"] = p.far_lands;
    d["far_lands_intensity"] = p.far_lands_intensity;
    d["cliff_amount"] = p.cliff_amount;
    d["cliff_step_m"] = p.cliff_step_m;
    d["cliff_floor_m"] = p.cliff_floor_m;
    d["overhang_amount"] = p.overhang_amount;
    d["overhang_size_m"] = p.overhang_size_m;
    d["beach_width_m"] = p.beach_width_m;
    d["basin_sand_depth"] = p.basin_sand_depth;
    d["water"] = p.water;
    d["lava_pools"] = p.lava_pools;
    d["lava_m"] = p.lava_m;
    d["springs"] = p.springs;
    d["spring_chance"] = p.spring_chance;
    d["lakes"] = p.lakes;
    d["lake_chance"] = p.lake_chance;
    d["cave_pools"] = p.cave_pools;
    d["cave_pool_chance"] = p.cave_pool_chance;
    d["caves"] = p.caves;
    d["deep_caves"] = p.deep_caves;
    d["cave_warp_m"] = p.cave_warp_m;
    d["cave_entrances"] = p.cave_entrances;
    d["spaghetti"] = p.spaghetti;
    d["spaghetti_size_m"] = p.spaghetti_size_m;
    d["spaghetti_width"] = p.spaghetti_width;
    d["spaghetti_squash"] = p.spaghetti_squash;
    d["spaghetti_pinch"] = p.spaghetti_pinch;
    d["noodles"] = p.noodles;
    d["noodle_size_m"] = p.noodle_size_m;
    d["cheese"] = p.cheese;
    d["cheese_size_m"] = p.cheese_size_m;
    d["cheese_from_m"] = p.cheese_from_m;
    d["pillars"] = p.pillars;
    d["cave_min_depth_m"] = p.cave_min_depth_m;
    d["cave_max_depth_m"] = p.cave_max_depth_m;
    d["ravines"] = p.ravines;
    d["ravine_width"] = p.ravine_width;
    d["ravine_depth_m"] = p.ravine_depth_m;
    d["biome_scale_m"] = p.biome_scale_m;
    d["temp_offset"] = p.temp_offset;
    d["humid_offset"] = p.humid_offset;
    d["snow_line_m"] = p.snow_line_m;
    d["bedrock_m"] = p.bedrock_m;
    d["stone_patches"] = p.stone_patches;
    d["cave_slivers"] = p.cave_slivers;
    d["underground_biomes"] = p.underground_biomes;
    d["cave_biome_size_m"] = p.cave_biome_size_m;
    d["cave_biome_height_m"] = p.cave_biome_height_m;
    d["cave_biome_coverage"] = p.cave_biome_coverage;
    d["cave_climate_influence"] = p.cave_climate_influence;
    d["cave_banding"] = p.cave_banding;
    d["sky_islands"] = p.sky_islands;
    d["sky_amount"] = p.sky_amount;
    d["sky_density"] = p.sky_density;
    d["sky_height_var"] = p.sky_height_var;
    d["sky_thickness"] = p.sky_thickness;
    d["sky_underside"] = p.sky_underside;
    d["sky_layers"] = p.sky_layers;
    d["sky_layer_gap_m"] = p.sky_layer_gap_m;
    d["sky_erosion"] = p.sky_erosion;
    d["sky_falls"] = p.sky_falls;
    Array bands;
    for (const DeepBand &b : p.bands) {
        Dictionary e;
        e["top_m"] = b.top_m;
        e["material"] = b.material;
        e["enabled"] = b.enabled;
        bands.push_back(e);
    }
    d["bands"] = bands;
    Array ores;
    for (const OreDef &o : p.ores) {
        Dictionary e;
        e["name"] = String(o.name.c_str());
        e["material"] = o.material;
        e["chance"] = o.chance;
        e["size"] = o.size;
        e["min_m"] = o.min_m;
        e["max_m"] = o.max_m;
        ores.push_back(e);
    }
    d["ores"] = ores;
    Array biomes;
    for (const BiomeDef &b : p.biomes) {
        Dictionary e;
        e["name"] = String(b.name.c_str());
        e["kind"] = b.kind;
        e["enabled"] = b.enabled;
        e["temp"] = b.temp;
        e["humid"] = b.humid;
        e["weird"] = b.weird;
        e["top"] = b.top;
        e["under"] = b.under;
        e["under2"] = b.under2;
        e["stone"] = b.stone;
        e["under_depth"] = b.under_depth;
        e["under2_depth"] = b.under2_depth;
        e["hilliness"] = b.hilliness;
        e["cliffs"] = b.cliffs;
        e["sky"] = b.sky;
        e["sky_size_m"] = b.sky_size_m;
        e["sky_size_var"] = b.sky_size_var;
        e["sky_height_m"] = b.sky_height_m;
        e["map_colour"] = b.map_colour;
        biomes.push_back(e);
    }
    d["biomes"] = biomes;
    Array landforms;
    for (const LandformDef &L : p.landforms) {
        Dictionary e;
        e["name"] = String(L.name.c_str());
        e["kind"] = L.kind;
        e["weight"] = L.weight;
        e["base_m"] = L.base_m;
        e["height_m"] = L.height_m;
        e["size_m"] = L.size_m;
        e["cliffs"] = L.cliffs;
        landforms.push_back(e);
    }
    d["landforms"] = landforms;
    Array caves;
    for (const CaveBiomeDef &b : p.cave_biomes) {
        Dictionary e;
        e["name"] = String(b.name.c_str());
        e["enabled"] = b.enabled;
        e["temp"] = b.temp;
        e["humid"] = b.humid;
        e["weird"] = b.weird;
        e["min_depth_m"] = b.min_depth_m;
        e["max_depth_m"] = b.max_depth_m;
        e["stone"] = b.stone;
        e["deep"] = b.deep;
        e["floor"] = b.floor;
        e["ceiling"] = b.ceiling;
        e["cover"] = b.cover;
        e["spike"] = b.spike;
        e["spikes"] = b.spikes;
        e["spike_len"] = b.spike_len;
        e["cheese"] = b.cheese;
        e["spaghetti"] = b.spaghetti;
        e["noodles"] = b.noodles;
        e["pillars"] = b.pillars;
        e["fluid"] = b.fluid;
        e["ores"] = b.ores;
        e["map_colour"] = b.map_colour;
        caves.push_back(e);
    }
    d["cave_biomes"] = caves;
    return d;
}

PackedStringArray biome_names() {
    PackedStringArray out;
    for (const BiomeDef &b : gen_params().biomes) {
        out.push_back(String(b.name.c_str()));
    }
    return out;
}

// --- gradient noise (Docs/TerrainGen2.md 1) -------------------------------------
//
// Perlin noise: a random gradient at each lattice corner, so features have no
// favoured size on the lattice and no grid look (value noise's blobs sit on
// its lattice -- part of why the old caves looked samey, TerrainGen2.md 2).

static inline uint32_t nhash(int32_t x, int32_t y, int32_t z, uint32_t seed) {
    uint32_t h = (uint32_t)x * 0x8DA6B343U ^ (uint32_t)y * 0xD8163841U ^ (uint32_t)z * 0xCB1AB31FU ^ seed * 0x165667B1U;
    h ^= h >> 15;
    h *= 0x2C1B3C6DU;
    h ^= h >> 12;
    h *= 0x297A2D39U;
    h ^= h >> 15;
    return h;
}
static inline float nhash01(int32_t x, int32_t y, uint32_t seed) {
    return (float)(nhash(x, y, 0x5bd1e995, seed) >> 8) * (1.0f / 16777216.0f);
}
static inline float qfade(float t) { return t * t * t * (t * (t * 6.0f - 15.0f) + 10.0f); }
static inline float lerpf(float a, float b, float t) { return a + (b - a) * t; }

static inline float grad2(uint32_t h, float dx, float dy) {
    switch (h & 7U) {
        case 0: return dx + dy;
        case 1: return -dx + dy;
        case 2: return dx - dy;
        case 3: return -dx - dy;
        case 4: return dx * 1.41421f;
        case 5: return -dx * 1.41421f;
        case 6: return dy * 1.41421f;
        default: return -dy * 1.41421f;
    }
}

float perlin2(float x, float y, uint32_t seed) {
    const float fx = std::floor(x), fy = std::floor(y);
    const int ix = (int)fx, iy = (int)fy;
    const float dx = x - fx, dy = y - fy;
    const float n00 = grad2(nhash(ix, iy, 0, seed), dx, dy);
    const float n10 = grad2(nhash(ix + 1, iy, 0, seed), dx - 1.0f, dy);
    const float n01 = grad2(nhash(ix, iy + 1, 0, seed), dx, dy - 1.0f);
    const float n11 = grad2(nhash(ix + 1, iy + 1, 0, seed), dx - 1.0f, dy - 1.0f);
    const float u = qfade(dx), v = qfade(dy);
    return lerpf(lerpf(n00, n10, u), lerpf(n01, n11, u), v);
}

static inline float grad3(uint32_t h, float x, float y, float z) {
    switch (((h >> 8) & 0xFFFFU) * 12U >> 16) {
        case 0: return x + y;
        case 1: return -x + y;
        case 2: return x - y;
        case 3: return -x - y;
        case 4: return x + z;
        case 5: return -x + z;
        case 6: return x - z;
        case 7: return -x - z;
        case 8: return y + z;
        case 9: return -y + z;
        case 10: return y - z;
        default: return -y - z;
    }
}

float perlin3(float x, float y, float z, uint32_t seed) {
    const float fx = std::floor(x), fy = std::floor(y), fz = std::floor(z);
    const int ix = (int)fx, iy = (int)fy, iz = (int)fz;
    const float dx = x - fx, dy = y - fy, dz = z - fz;
    const float u = qfade(dx), v = qfade(dy), w = qfade(dz);
    const float n000 = grad3(nhash(ix, iy, iz, seed), dx, dy, dz);
    const float n100 = grad3(nhash(ix + 1, iy, iz, seed), dx - 1.0f, dy, dz);
    const float n010 = grad3(nhash(ix, iy + 1, iz, seed), dx, dy - 1.0f, dz);
    const float n110 = grad3(nhash(ix + 1, iy + 1, iz, seed), dx - 1.0f, dy - 1.0f, dz);
    const float n001 = grad3(nhash(ix, iy, iz + 1, seed), dx, dy, dz - 1.0f);
    const float n101 = grad3(nhash(ix + 1, iy, iz + 1, seed), dx - 1.0f, dy, dz - 1.0f);
    const float n011 = grad3(nhash(ix, iy + 1, iz + 1, seed), dx, dy - 1.0f, dz - 1.0f);
    const float n111 = grad3(nhash(ix + 1, iy + 1, iz + 1, seed), dx - 1.0f, dy - 1.0f, dz - 1.0f);
    const float x00 = lerpf(n000, n100, u), x10 = lerpf(n010, n110, u);
    const float x01 = lerpf(n001, n101, u), x11 = lerpf(n011, n111, u);
    return lerpf(lerpf(x00, x10, v), lerpf(x01, x11, v), w);
}

float pfbm2(float x, float y, uint32_t seed, int octaves, float gain) {
    float sum = 0.0f, amp = 1.0f, norm = 0.0f;
    for (int i = 0; i < octaves; ++i) {
        sum += perlin2(x, y, seed + (uint32_t)i * 7919U) * amp;
        norm += amp;
        amp *= gain;
        // A turn between octaves so their lattices never line up.
        const float nx = x * 1.6f - y * 1.2f, ny = x * 1.2f + y * 1.6f;
        x = nx + 17.3f;
        y = ny - 9.1f;
    }
    return norm > 0.0f ? sum / norm : 0.0f;
}

float pfbm3(float x, float y, float z, uint32_t seed, int octaves, float gain) {
    float sum = 0.0f, amp = 1.0f, norm = 0.0f;
    for (int i = 0; i < octaves; ++i) {
        sum += perlin3(x, y, z, seed + (uint32_t)i * 7919U) * amp;
        norm += amp;
        amp *= gain;
        const float nx = x * 1.6f - z * 1.2f, nz = x * 1.2f + z * 1.6f;
        x = nx + 17.3f;
        z = nz - 9.1f;
        y = y * 2.0f + 5.7f;
    }
    return norm > 0.0f ? sum / norm : 0.0f;
}

/// Perlin fBm sits well inside -1..1 (about +-0.45 for three octaves):
/// spread back out where a full range is wanted (climate).
static inline float pspread(float v) { return clampf(v * 2.2f, -1.0f, 1.0f); }

// --- cells: continents, islands, landform regions ---------------------------------

struct CellHit {
    int cx = 0, cz = 0;        ///< the nearest point's cell
    float px = 0, pz = 0;      ///< the nearest point, cell units
    float edge = 0;            ///< distance to its Voronoi border, cell units
    int n = 0;                 ///< the nearest points, nearest first
    int ncx[3] = { 0, 0, 0 }, ncz[3] = { 0, 0, 0 };
    float nd[3] = { 0, 0, 0 };
    float npx[3] = { 0, 0, 0 }, npz[3] = { 0, 0, 0 };
};

static inline void cell_point(int cx, int cz, uint32_t seed, float jitter, float &px, float &pz) {
    const uint32_t h = nhash(cx, cz, 0x2545F491, seed);
    px = (float)cx + 0.5f + ((float)(h & 0xFFFFU) * (1.0f / 65535.0f) - 0.5f) * jitter;
    pz = (float)cz + 0.5f + ((float)(h >> 16) * (1.0f / 65535.0f) - 0.5f) * jitter;
}

/// The jittered grid's nearest points to (u, v) (cell units) and the distance
/// to the nearest one's border (the bisectors with the other eight).
static void cells_near(float u, float v, uint32_t seed, float jitter, CellHit &o) {
    const int bx = (int)std::floor(u), bz = (int)std::floor(v);
    float px[9], pz[9], d[9];
    int cx[9], cz[9];
    int best = 0;
    for (int k = 0; k < 9; ++k) {
        cx[k] = bx + k % 3 - 1;
        cz[k] = bz + k / 3 - 1;
        cell_point(cx[k], cz[k], seed, jitter, px[k], pz[k]);
        const float dx = px[k] - u, dz = pz[k] - v;
        d[k] = dx * dx + dz * dz;
        if (d[k] < d[best]) {
            best = k;
        }
    }
    float edge = 1e9f;
    for (int k = 0; k < 9; ++k) {
        if (k == best) {
            continue;
        }
        const float nx = px[k] - px[best], nz = pz[k] - pz[best];
        const float len = std::sqrt(nx * nx + nz * nz);
        if (len < 1e-6f) {
            continue;
        }
        const float mx = (px[k] + px[best]) * 0.5f, mz = (pz[k] + pz[best]) * 0.5f;
        edge = std::min(edge, ((mx - u) * nx + (mz - v) * nz) / len);
    }
    o.cx = cx[best];
    o.cz = cz[best];
    o.px = px[best];
    o.pz = pz[best];
    o.edge = std::max(edge, 0.0f);
    // The three nearest, for the landforms' blend.
    int idx[9];
    for (int k = 0; k < 9; ++k) {
        idx[k] = k;
    }
    std::partial_sort(idx, idx + 3, idx + 9, [&](int a, int b) { return d[a] < d[b]; });
    o.n = 3;
    for (int i = 0; i < 3; ++i) {
        o.ncx[i] = cx[idx[i]];
        o.ncz[i] = cz[idx[i]];
        o.nd[i] = std::sqrt(d[idx[i]]);
        o.npx[i] = px[idx[i]];
        o.npz[i] = pz[idx[i]];
    }
}

/// THE CONTINENT VALUE (ReTerraForged's AdvancedContinentGenerator): 0 on the
/// border between two continent cells (mid-ocean), about 1 in a continent's
/// middle. Cell (0, 0) is centred on the world's origin and never skipped, so
/// the spawn is inland.
static float continent_value(const GenParams &p, uint32_t seed, float fx, float fz, int *ocx = nullptr,
        int *ocz = nullptr) {
    const float cell = p.continent_size_m;
    float wx = fx, wz = fz;
    if (p.continent_warp > 0.0f) {
        const float ws = cell * 0.225f, wa = cell * p.continent_warp * 1.5f;
        // Pinned: the warp at the origin is taken off, so the origin stays at
        // cell (0, 0)'s point.
        wx += wa * (pfbm2(fx / ws, fz / ws, seed + 111U, 2) - pfbm2(0.0f, 0.0f, seed + 111U, 2));
        wz += wa * (pfbm2(fx / ws + 31.7f, fz / ws - 12.9f, seed + 121U, 2)
                - pfbm2(31.7f, -12.9f, seed + 121U, 2));
    }
    float p0x, p0z;
    cell_point(0, 0, seed + 101U, p.continent_jitter, p0x, p0z);
    CellHit hit;
    cells_near(wx / cell + p0x, wz / cell + p0z, seed + 101U, p.continent_jitter, hit);
    if (ocx != nullptr) {
        *ocx = hit.cx;
        *ocz = hit.cz;
    }
    float e = hit.edge;
    if (hit.cx != 0 || hit.cz != 0) {
        if (nhash01(hit.cx, hit.cz, seed + 131U) < p.continent_skip) {
            return 0.0f;
        }
        e -= p.continent_variance * 0.22f * nhash01(hit.cx, hit.cz, seed + 137U);
    }
    // Bays and capes: roughness noise, strongest round the coast.
    const float cd = std::max(p.coast_detail_m, 20.0f);
    e += p.coast_roughness * 0.30f * pfbm2(fx / cd, fz / cd, seed + 151U, 5, 0.55f);
    float c = clampf(e / 0.45f, 0.0f, 1.0f);
    // Islands in the ocean: their own sparse cells, a rough round blob each.
    if (p.island_amount > 0.0f && c < p.coast_pt) {
        const float is = std::max(p.island_size_m, 50.0f);
        CellHit ih;
        cells_near(fx / is, fz / is, seed + 161U, 0.9f, ih);
        if (nhash01(ih.cx, ih.cz, seed + 163U) < p.island_amount * 0.6f) {
            const float r = 0.22f + 0.24f * nhash01(ih.cx, ih.cz, seed + 167U);
            const float dd = ih.nd[0] + 0.10f * pfbm2(fx / (is * 0.25f), fz / (is * 0.25f), seed + 171U, 3);
            const float ci = clampf(1.0f - dd / r, 0.0f, 1.0f);
            c = std::max(c, ci * (p.inland_pt + 0.12f));
        }
    }
    return c;
}

/// One landform's height over the land (metres) at (fx, fz): `pdx`, `pdz`
/// are metres from its region's point (the volcano's cone), `rh` its region's
/// own random (mountain variety).
static float landform_height(const LandformDef &L, const GenParams &p, uint32_t seed, float fx, float fz,
        float pdx, float pdz, float rh) {
    const float s = std::max(L.size_m * p.landform_scale, 10.0f);
    const float x = fx / s, z = fz / s;
    const uint32_t sd = seed + 7000U + (uint32_t)L.kind * 131U;
    const float H = L.height_m;
    switch (L.kind) {
        case LF_STEPPE: {
            const float n = pfbm2(x, z, sd, 3);
            return L.base_m + H * clampf(0.5f + n, 0.0f, 1.0f);
        }
        case LF_PLAINS: {
            const float n = clampf(0.5f + pfbm2(x, z, sd, 4), 0.0f, 1.0f);
            return L.base_m + H * n * n;
        }
        case LF_HILLS: {
            const float t = clampf(0.5f + 1.1f * pfbm2(x, z, sd, 5), 0.0f, 1.0f);
            return L.base_m + H * t * t * (3.0f - 2.0f * t);
        }
        case LF_DALES: {
            // Billows: rounded rises with creased valleys between.
            const float b = clampf(std::fabs(pfbm2(x, z, sd, 4)) * 2.2f, 0.0f, 1.0f);
            return L.base_m + H * std::sqrt(b);
        }
        case LF_PLATEAU: {
            const float n = pfbm2(x, z, sd, 3);
            float m = smoothstep(-0.08f, 0.10f, n) * 3.0f;     // three steps up to the top
            const float q = std::floor(std::min(m, 2.999f));
            m = (q + smoothstep(0.7f, 1.0f, m - q)) / 3.0f;
            const float rough = 0.06f * H * pfbm2(x * 4.0f, z * 4.0f, sd + 7U, 2);
            return L.base_m + H * (0.15f + 0.85f * m) + rough;
        }
        case LF_BADLANDS: {
            float r = 1.0f - std::fabs(pfbm2(x, z, sd, 4) * 1.8f);
            r = clampf(r, 0.0f, 1.0f);
            float h = H * r * r;
            const float step = std::max(2.0f, H / 7.0f);
            const float q = std::floor(h / step) * step;
            h = q + step * smoothstep(0.72f, 1.0f, (h - q) / step);
            return L.base_m + h;
        }
        case LF_TORRIDONIAN: {
            const float n = pfbm2(x, z, sd, 4);
            const float flat = H * 0.08f * (0.5f + pfbm2(x * 3.0f, z * 3.0f, sd + 3U, 2));
            float hill = std::pow(clampf((n - 0.02f) * 2.4f, 0.0f, 1.0f), 0.8f) * H;
            const float step = std::max(2.0f, H / 5.0f);
            const float q = std::floor(hill / step) * step;
            hill = q + step * smoothstep(0.65f, 1.0f, (hill - q) / step);
            return L.base_m + flat + hill;
        }
        case LF_MOUNTAINS: {
            // Ridged multifractal: sharp ridges, each octave weighted by the last.
            float sum = 0.0f, amp = 1.0f, norm = 0.0f, w = 1.0f, fxo = x, fzo = z;
            for (int i = 0; i < 5; ++i) {
                float r = 1.0f - std::fabs(perlin2(fxo, fzo, sd + (uint32_t)i * 17U) * 1.5f);
                r = clampf(r, 0.0f, 1.0f);
                r *= r;
                r *= w;
                w = clampf(r * 1.8f, 0.0f, 1.0f);
                sum += r * amp;
                norm += amp;
                amp *= 0.5f;
                const float nx = fxo * 1.7f - fzo * 1.1f, nz = fxo * 1.1f + fzo * 1.7f;
                fxo = nx + 3.1f;
                fzo = nz - 7.7f;
            }
            const float m = clampf(sum / norm / 0.55f, 0.0f, 1.2f);
            const float variety = 1.0f + p.mountain_variety * (rh - 0.5f) * 1.2f;
            const float massif = 0.55f + 0.45f * clampf(0.5f + pfbm2(x * 0.4f, z * 0.4f, sd + 99U, 2), 0.0f, 1.0f);
            return L.base_m + H * variety * massif * std::pow(m, 1.35f);
        }
        case LF_VOLCANO: {
            const float r = std::sqrt(pdx * pdx + pdz * pdz);
            const float R = s;
            const float rough = 1.0f + 0.10f * pfbm2(fx / 40.0f, fz / 40.0f, sd + 5U, 3);
            if (r >= R) {
                return L.base_m;
            }
            float h = H * std::pow(1.0f - r / R, 1.6f) * rough;
            const float cr = R * 0.16f;
            if (r < cr) {
                const float rim = H * std::pow(1.0f - cr / R, 1.6f) * rough;
                h = rim - H * 0.30f * (1.0f - (r / cr) * (r / cr));
            }
            return L.base_m + h;
        }
        default:
            return L.base_m;
    }
}

struct LandformMix {
    float h = 0.0f;         ///< metres over the land
    float cliffs = 1.0f;    ///< the landforms' cliff factor, blended
    float mountain = 0.0f;  ///< weight of mountains and volcanoes
    float hills = 0.0f;     ///< of hills, torridonian
    float badlands = 0.0f;
};

static int landform_pick(const GenParams &p, uint32_t seed, int cx, int cz) {
    float total = 0.0f;
    for (const LandformDef &L : p.landforms) {
        total += std::max(L.weight, 0.0f);
    }
    if (total <= 0.0f) {
        return -1;
    }
    float r = nhash01(cx, cz, seed + 211U) * total;
    for (size_t i = 0; i < p.landforms.size(); ++i) {
        r -= std::max(p.landforms[i].weight, 0.0f);
        if (r < 0.0f) {
            return (int)i;
        }
    }
    return (int)p.landforms.size() - 1;
}

static LandformMix landforms_at(const GenParams &p, uint32_t seed, float fx, float fz) {
    LandformMix out;
    if (p.landforms.empty()) {
        return out;
    }
    const float R = std::max(p.landform_region_m, 50.0f);
    // Region borders wander: the cells are looked up a little off.
    const float wx = fx + R * 0.18f * pfbm2(fx / (R * 0.35f), fz / (R * 0.35f), seed + 221U, 3);
    const float wz = fz + R * 0.18f * pfbm2(fx / (R * 0.35f) + 9.4f, fz / (R * 0.35f) - 3.3f, seed + 223U, 3);
    CellHit hit;
    cells_near(wx / R, wz / R, seed + 201U, 0.85f, hit);
    const float blend = std::max(p.landform_blend, 0.01f);
    float wsum = 0.0f;
    float w[3];
    for (int i = 0; i < hit.n; ++i) {
        const float t = clampf(1.0f - (hit.nd[i] - hit.nd[0]) / blend, 0.0f, 1.0f);
        w[i] = t * t;
        wsum += w[i];
    }
    out.cliffs = 0.0f;
    for (int i = 0; i < hit.n; ++i) {
        if (w[i] <= 0.0f) {
            continue;
        }
        const float wi = w[i] / wsum;
        const int id = landform_pick(p, seed, hit.ncx[i], hit.ncz[i]);
        if (id < 0) {
            out.cliffs += wi;
            continue;
        }
        const LandformDef &L = p.landforms[(size_t)id];
        const float pdx = (wx / R - hit.npx[i]) * R, pdz = (wz / R - hit.npz[i]) * R;
        out.h += wi * landform_height(L, p, seed, fx, fz, pdx, pdz, nhash01(hit.ncx[i], hit.ncz[i], seed + 227U));
        out.cliffs += wi * L.cliffs;
        if (L.kind == LF_MOUNTAINS || L.kind == LF_VOLCANO) {
            out.mountain += wi;
        } else if (L.kind == LF_HILLS || L.kind == LF_TORRIDONIAN) {
            out.hills += wi;
        } else if (L.kind == LF_BADLANDS) {
            out.badlands += wi;
        }
    }
    return out;
}

// --- the column -----------------------------------------------------------------

/// Nearest enabled LAND biome to a climate point; -1 if none is enabled.
static int climate_pick(const GenParams &p, float t, float h, float w) {
    int best = -1;
    float bd = 1e9f;
    for (size_t i = 0; i < p.biomes.size(); ++i) {
        const BiomeDef &b = p.biomes[i];
        if (b.kind != BK_LAND || !b.enabled) {
            continue;
        }
        const float dt = t - b.temp, dh = h - b.humid, dw = (w - b.weird) * 0.7f;
        const float dist = dt * dt + dh * dh + dw * dw;
        if (dist < bd) {
            bd = dist;
            best = (int)i;
        }
    }
    return best;
}

/// The land biomes' hilliness, weighted by closeness in climate space, so a
/// biome border changes the relief gradually instead of with a step.
static float climate_hilliness(const GenParams &p, float t, float h, float w) {
    float sum = 0.0f, wsum = 0.0f;
    for (const BiomeDef &b : p.biomes) {
        if (b.kind != BK_LAND || !b.enabled) {
            continue;
        }
        const float dt = t - b.temp, dh = h - b.humid, dw = (w - b.weird) * 0.7f;
        const float k = std::exp(-(dt * dt + dh * dh + dw * dw) * 14.0f);
        sum += b.hilliness * k;
        wsum += k;
    }
    return wsum > 1e-6f ? sum / wsum : 0.5f;
}

/// The land biomes' cliffs, weighted as climate_hilliness weighs theirs;
/// toward the peaks' on mountain ground (`mt`).
static float climate_cliffs(const GenParams &p, float t, float h, float w, float mt) {
    float sum = 0.0f, wsum = 0.0f;
    for (const BiomeDef &b : p.biomes) {
        if (b.kind != BK_LAND || !b.enabled) {
            continue;
        }
        const float dt = t - b.temp, dh = h - b.humid, dw = (w - b.weird) * 0.7f;
        const float k = std::exp(-(dt * dt + dh * dh + dw * dw) * 14.0f);
        sum += b.cliffs * k;
        wsum += k;
    }
    const float land = wsum > 1e-6f ? sum / wsum : 0.5f;
    float peaks = 0.0f;
    int n = 0;
    for (const BiomeDef &b : p.biomes) {
        if ((b.kind == BK_PEAKS || b.kind == BK_SNOWY_PEAKS) && b.enabled) {
            peaks += b.cliffs;
            ++n;
        }
    }
    return n > 0 ? land + (peaks / (float)n - land) * clampf(mt * 2.0f, 0.0f, 1.0f) : land;
}

static bool usable(const GenParams &p, int id) {
    return id >= 0 && id < (int)p.biomes.size() && p.biomes[(size_t)id].enabled;
}

// --- the column's smooth part on a coarse grid (Docs/TerrainGen2.md 25) ------
//
// Everything in a column that is a function of noise far wider than a stud --
// the continent, the landforms and their mix, the climate, the cliff mask,
// the biome patch noise, the ravines' -- is made at the nodes of a grid
// COL_G studs apart and blended between the four round a column; what is
// sharp (the terraces, the course, the biome's pick, the top's small patches,
// the overhang band) is still worked out per column from the blend. A node
// is a function of its place: every reader and thread agrees.
namespace {
constexpr int COL_G = 4;
enum ColField {
    COLF_H,        ///< metres over the sea line, landforms and all, height-scaled
    COLF_HMT,      ///< the same before the far lands and height scale (the peaks' test)
    COLF_LAND, COLF_C, COLF_TEMP, COLF_HUMID, COLF_WEIRD,
    COLF_LMT, COLF_LHILLS, COLF_LBAD, COLF_LCLIFFS,
    COLF_CM, COLF_PATCH, COLF_RREG, COLF_RLINE,
    COLF_N
};
struct ColNodeE {
    int nx = INT_MIN, nz = 0;
    uint32_t seed = 0, epoch = 0;
    const GenParams *p = nullptr;
    int ccx = 0, ccz = 0;
    float v[COLF_N];
};
thread_local ColNodeE *t_col_nodes = nullptr;
} // namespace

static void column_fields(const GenParams &p, uint32_t seed, float fx, float fz, float *v, int &ccx, int &ccz) {

    // --- the continent (TerrainGen2.md 1): sea floor, shelf, shore, coast, inland
    const float c = continent_value(p, seed, fx, fz, &ccx, &ccz);
    const float deep_floor = std::max(p.deep_ocean_m, p.ocean_depth_m);
    float h;
    if (c < p.deep_ocean_pt) {
        h = -deep_floor;
        if (p.deep_ocean_m > p.ocean_depth_m && p.trench_m > 0.0f) {
            // Trenches along ridged lines of the deep floor.
            float tr = 1.0f - std::fabs(pfbm2(fx / 900.0f, fz / 900.0f, seed + 303U, 3) * 2.2f);
            tr = clampf((tr - 0.75f) / 0.25f, 0.0f, 1.0f);
            h -= p.trench_m * tr * tr;
        }
    } else if (c < p.shelf_pt) {
        h = lerpf(-deep_floor, -p.ocean_depth_m, smoothstep(p.deep_ocean_pt, p.shelf_pt, c));
    } else if (c < p.shore_pt) {
        const float t = (c - p.shelf_pt) / std::max(p.shore_pt - p.shelf_pt, 1e-4f);
        h = lerpf(-p.ocean_depth_m, -0.6f, std::sqrt(clampf(t, 0.0f, 1.0f)));
    } else if (c < p.coast_pt) {
        h = lerpf(-0.6f, std::max(p.beach_width_m, 0.8f), smoothstep(p.shore_pt, p.coast_pt, c));
    } else {
        h = lerpf(std::max(p.beach_width_m, 0.8f), p.land_height_m, smoothstep(p.coast_pt, p.inland_pt, c));
        h += p.uplift_m * smoothstep(p.inland_pt, 1.0f, c);
    }
    // How much of the landforms stand here: none at sea, all from inland.
    const float land = smoothstep(p.shore_pt, p.inland_pt, c);
    if (land < 1.0f) {
        h += (1.0f - land) * 1.5f * pfbm2(fx / 120.0f, fz / 120.0f, seed + 404U, 3);
    }

    // --- climate: warped so biome borders bend, edged so they are ragged
    float cx = fx, cz = fz;
    if (p.climate_warp_m > 0.0f) {
        const float s = p.climate_warp_m * 4.0f;
        cx += p.climate_warp_m * pfbm2(fx / s, fz / s, seed + 515U, 3);
        cz += p.climate_warp_m * pfbm2(fx / s + 5.1f, fz / s - 8.3f, seed + 525U, 3);
    }
    if (p.climate_edge_m > 0.0f) {
        const float s = p.climate_edge_m * 3.0f;
        cx += p.climate_edge_m * perlin2(fx / s, fz / s, seed + 535U);
        cz += p.climate_edge_m * perlin2(fx / s + 2.7f, fz / s + 6.1f, seed + 545U);
    }
    const float bs = p.biome_scale_m;
    const float temp = clampf(pspread(pfbm2(cx / (bs * 1.5f), cz / (bs * 1.5f), seed + 505U, 3)) * p.temp_contrast + p.temp_offset,
            p.temp_min, p.temp_max);
    const float humid = clampf(pspread(pfbm2(cx / bs, cz / bs, seed + 606U, 3)) * p.humid_contrast + p.humid_offset
            + p.coast_humidity * (1.0f - smoothstep(p.coast_pt, p.inland_pt + 0.2f, c)),
            p.humid_min, p.humid_max);
    const float weird = pspread(pfbm2(cx / (bs * 0.7f), cz / (bs * 0.7f), seed + 707U, 2));

    // --- landforms (ReTerraForged's terrain types), over the land only
    LandformMix lf;
    if (land > 0.0f) {
        lf = landforms_at(p, seed, fx, fz);
        h += land * lf.h;
        // Small bumps, by the biomes' hilliness (blended by climate).
        h += land * p.detail_height_m * climate_hilliness(p, temp, humid, weird)
                * pfbm2(fx / 70.0f, fz / 70.0f, seed + 414U, 3);
    }
    v[COLF_HMT] = h;
    if (p.far_lands && p.far_lands_intensity > 0.0f) {
        const float r2 = 1.0f - std::fabs(spread(fbm(fx / 45.0f, fz / 45.0f, seed + 1212U, 3, 2.0f, 0.5f)));
        h += p.far_lands_intensity * 45.0f * r2 * r2 * r2;
    }
    h *= p.height_scale;
    const float cm_raw = clampf((pspread(pfbm2(fx / 260.0f, fz / 260.0f, seed + 909U, 2))
            + (p.cliff_amount * 2.0f - 1.0f)) * 2.0f, 0.0f, 1.0f);
    v[COLF_H] = h;
    v[COLF_LAND] = land;
    v[COLF_C] = c;
    v[COLF_TEMP] = temp;
    v[COLF_HUMID] = humid;
    v[COLF_WEIRD] = weird;
    v[COLF_LMT] = lf.mountain;
    v[COLF_LHILLS] = lf.hills;
    v[COLF_LBAD] = lf.badlands;
    v[COLF_LCLIFFS] = lf.cliffs;
    v[COLF_CM] = cm_raw;
    v[COLF_PATCH] = pfbm2(fx / 180.0f, fz / 180.0f, seed + 1111U, 2);
    v[COLF_RREG] = 0.0f;
    v[COLF_RLINE] = 0.0f;
    if (p.ravines) {
        v[COLF_RREG] = value_noise(fx * 0.004f, fz * 0.004f, seed + 4321U);
        v[COLF_RLINE] = pspread(pfbm2(fx / 120.0f, fz / 120.0f, seed + 4400U, 3));
    }
}

static const ColNodeE &col_node(const GenParams &p, uint32_t seed, int nx, int nz) {
    if (t_col_nodes == nullptr) {
        t_col_nodes = thread_cache_new_array<ColNodeE>(4096);
    }
    const uint32_t ep = gen_ep();
    ColNodeE &e = t_col_nodes[((uint32_t)nx & 63u) | (((uint32_t)nz & 63u) << 6)];
    if (e.nx != nx || e.nz != nz || e.seed != seed || e.epoch != ep || e.p != &p) {
        column_fields(p, seed, (float)(nx * COL_G) * STUD_M, (float)(nz * COL_G) * STUD_M, e.v, e.ccx, e.ccz);
        e.nx = nx;
        e.nz = nz;
        e.seed = seed;
        e.epoch = ep;
        e.p = &p;
    }
    return e;
}

/// The height at a column averaged over the nodes round it: a cubic B-spline on
/// every `k`-th node (smooth_ground), so nothing narrower than about 8k studs is
/// left in it to cross a course and back on the way up a hill.
/// `slope`: how steep that is there, metres a metre (its own derivative).
static float smooth_height(const GenParams &p, uint32_t seed, int x, int z, float *slope = nullptr) {
    const int g = COL_G * p.smooth_ground;
    const int nx = fdiv(x, g), nz = fdiv(z, g);
    auto weights = [](float t, float *w) {
        const float u = 1.0f - t;
        w[0] = u * u * u / 6.0f;
        w[1] = (3.0f * t * t * t - 6.0f * t * t + 4.0f) / 6.0f;
        w[2] = (3.0f * u * u * u - 6.0f * u * u + 4.0f) / 6.0f;
        w[3] = t * t * t / 6.0f;
    };
    float wx[4], wz[4];
    weights((float)(x - nx * g) / (float)g, wx);
    weights((float)(z - nz * g) / (float)g, wz);
    auto rates = [](float t, float *w) {
        const float u = 1.0f - t;
        w[0] = -0.5f * u * u;
        w[1] = 1.5f * t * t - 2.0f * t;
        w[2] = -1.5f * u * u + 2.0f * u;
        w[3] = 0.5f * t * t;
    };
    float rx[4], rz[4];
    rates((float)(x - nx * g) / (float)g, rx);
    rates((float)(z - nz * g) / (float)g, rz);
    float h = 0.0f, dx = 0.0f, dz = 0.0f;
    for (int j = 0; j < 4; ++j) {
        for (int i = 0; i < 4; ++i) {
            const float v = col_node(p, seed, (nx + i - 1) * p.smooth_ground, (nz + j - 1) * p.smooth_ground).v[COLF_H];
            h += wx[i] * wz[j] * v;
            dx += rx[i] * wz[j] * v;
            dz += wx[i] * rz[j] * v;
        }
    }
    if (slope != nullptr) {
        *slope = std::sqrt(dx * dx + dz * dz) / ((float)g * STUD_M);
    }
    return h;
}

/// SHELVES (Docs/TerrainGen2.md 34): an even hillside is one-brick steps at an
/// even pitch, the same lines over every hill. Here each `shelf_m` of height is
/// level ground and one bank up to the next, and where in it the bank comes
/// wanders with a slow noise, so the banks cross the slope instead of following
/// it, run together and part. Steep ground is left as it is (a bank there would
/// be a wall), and so are shores.
/// `slope` comes back as the ground's own there (a bank steeper, a shelf level).
static float shelve(const GenParams &p, uint32_t seed, float fx, float fz, float h, float &slope) {
    const float k = p.shelves * smoothstep(1.0f, 4.0f, h) * (1.0f - smoothstep(0.65f, 1.15f, slope));
    if (k <= 0.0f) {
        return h;
    }
    constexpr float BANK = 0.50f;   // of a shelf's rise, where the whole rise is made
    const float q = std::floor(h / p.shelf_m), f = h / p.shelf_m - q;
    const float n = clampf(0.5f + 1.1f * pfbm2(fx / 30.0f, fz / 30.0f, seed + 1717U, 2), 0.0f, 1.0f);
    const float at = n * (1.0f - BANK);
    const bool bank = f > at && f < at + BANK;
    slope *= (1.0f - k) + (bank ? k / BANK : 0.0f);
    const float shelved = (q + clampf((f - at) / BANK, 0.0f, 1.0f)) * p.shelf_m;
    return h + (shelved - h) * k;
}

static BColumn column_base_raw(const GenParams &p, uint32_t seed, int x, int z, float *h_out, bool bare) {
    const float fx = (float)x * STUD_M;
    const float fz = (float)z * STUD_M;
    // The four nodes round the column, blended.
    const int nx0 = fdiv(x, COL_G), nz0 = fdiv(z, COL_G);
    const float tx = (float)(x - nx0 * COL_G) / (float)COL_G;
    const float tz = (float)(z - nz0 * COL_G) / (float)COL_G;
    const float w[4] = { (1.0f - tx) * (1.0f - tz), tx * (1.0f - tz), (1.0f - tx) * tz, tx * tz };
    float v[COLF_N] = {};
    int ccx = 0, ccz = 0;
    float wbest = -1.0f;
    for (int k = 0; k < 4; ++k) {
        if (w[k] <= 0.0f) {
            continue;
        }
        const ColNodeE &e = col_node(p, seed, nx0 + (k & 1), nz0 + (k >> 1));
        for (int f = 0; f < COLF_N; ++f) {
            v[f] += w[k] * e.v[f];
        }
        if (w[k] > wbest) {   // the continent's cell: the nearest node's
            wbest = w[k];
            ccx = e.ccx;
            ccz = e.ccz;
        }
    }
    const float c = v[COLF_C];
    const float temp = v[COLF_TEMP], humid = v[COLF_HUMID], weird = v[COLF_WEIRD];
    LandformMix lf;
    lf.mountain = v[COLF_LMT];
    lf.hills = v[COLF_LHILLS];
    lf.badlands = v[COLF_LBAD];
    lf.cliffs = v[COLF_LCLIFFS];
    float mt = clampf(lf.mountain * smoothstep(12.0f, 35.0f, v[COLF_HMT]), 0.0f, 1.0f);
    float slope = 0.0f;
    float h = p.smooth_ground > 0 ? smooth_height(p, seed, x, z, &slope) : v[COLF_H];
    if (p.shelves > 0.0f && p.smooth_ground > 0) {
        h = shelve(p, seed, fx, fz, h, slope);
    }
    const float cm_raw = v[COLF_CM];
    // Everywhere (TerrainRegions.md 15.11): from cliff_floor_m over the sea
    // line (fully 3 m higher), by the biome's cliffs (blended by climate, the
    // peaks' on mountains) times the landform's; the mask's patches only
    // where cliff_amount leaves them. A biome's cliffs set how sharp a
    // terrace's riser is: 0 none, 0.25 a slope over 28 % of the step, 1 near
    // upright (3 %).
    const float raised = smoothstep(p.cliff_floor_m, p.cliff_floor_m + 3.0f, h);
    const float bc = clampf(climate_cliffs(p, temp, humid, weird, mt) * lf.cliffs, 0.0f, 1.0f);
    const float cm = cm_raw * raised * smoothstep(0.0f, 0.25f, bc);
    // Where a terrace's riser is (its face, and the lip over it): the
    // overhangs lean out there, not over the whole terraced ground.
    float cliff_edge = 0.0f;
    if (cm > 0.0f && p.cliff_amount > 0.0f) {
        const float step = p.cliff_step_m;
        const float q = std::floor(h / step) * step;
        const float f = (h - q) / step;
        const float riser = 0.72f + 0.25f * clampf((bc - 0.25f) / 0.75f, 0.0f, 1.0f);
        const float terraced = q + step * smoothstep(riser, 1.0f, f);
        h = h + (terraced - h) * cm;
        cliff_edge = cm * std::max(smoothstep(riser - 0.06f, riser, f), 1.0f - smoothstep(0.0f, 0.1f, f));
    }

    // THE DESIGN (Docs/WorldDesigner.md): the player's hills over the noise's,
    // after the terraces so a brush's slope stays the slope it drew.
    DesignAt da;
    const bool designed = p.design != nullptr && !bare;
    if (designed) {
        h = p.design->height(h, x, z);
        da = p.design->at(x, z);
        mt = std::max(mt, da.ridge);
    }

    BColumn col;
    if (designed) {
        col.dcaves = da.caves;
        col.dcave = (int8_t)da.cave_biome;
        col.dtunnel = da.tunnel;
        col.dsea = da.sea;
    }
    col.sb = fbrick(p.sea_m + h);
    if (h_out != nullptr) {
        *h_out = p.sea_m + h;   // metres, before the course rounds it (river_build)
    }
    col.basin = h < -0.4f;
    col.temp = temp;
    col.humid = humid;
    col.cont_cx = ccx;
    col.cont_cz = ccz;

    // --- biome
    int id = -1;
    const float patch = v[COLF_PATCH];
    if (col.basin) {
        id = B_OCEAN;
    } else if (h < p.beach_width_m * p.height_scale && c < p.coast_pt + 0.04f) {
        id = (patch < -0.22f || lf.mountain > 0.3f) ? B_SHORE : (temp < -0.5f ? B_SNOWY_BEACH : B_BEACH);
    } else if (mt > 0.45f && h > 32.0f * p.height_scale) {
        id = (temp < -0.25f || h > p.snow_line_m * p.height_scale) ? B_SNOWY_PEAKS : B_STONY_PEAKS;
    } else if (lf.hills > 0.5f && h > 14.0f * p.height_scale && patch > 0.12f) {
        id = B_HILLS;
    } else if (lf.badlands > 0.55f && temp > 0.05f) {
        id = B_BADLANDS;
    }
    if (!usable(p, id)) {
        id = climate_pick(p, temp, humid, weird);
    }
    if (id < 0) {
        id = B_PLAINS;
    }
    // A painted biome: any but the sea's own floor (water needs its sand).
    if (da.biome >= 0 && da.biome < (int)p.biomes.size() && !col.basin) {
        id = da.biome;
    }
    col.biome = id;
    const BiomeDef &b = p.biomes[(size_t)id];
    col.top = b.top;
    col.under = b.under;
    col.under_d = b.under_depth;
    col.under2 = b.under2;
    col.under2_d = b.under2_depth;
    col.stone = b.stone;
    if (id == B_OCEAN) {
        col.under_d = std::max(p.basin_sand_depth - 1, col.under_d);
    }
    col.snow = col.top == MAT_SNOW || (!col.basin && h > p.snow_line_m * p.height_scale);
    // Windswept hills and stony shores show rock through the grass in patches.
    if (id == B_HILLS || id == B_SHORE) {
        const float pn = value_noise(fx * 0.09f, fz * 0.09f, seed + 1313U);
        if (p.steep_rock && p.smooth_ground > 0 && id == B_HILLS) {
            // Where the ground is steep: bare rock on the banks that are, a
            // little gravel at the edge of it, grass on the rest.
            const float bare = slope + 0.45f * pn;
            if (bare > 1.02f) {
                col.top = bare > 1.10f ? MAT_STONE : MAT_GRAVEL;
                col.under = MAT_STONE;
            }
        } else if (pn > 0.12f) {
            col.top = pn > 0.35f ? MAT_GRAVEL : MAT_STONE;
            col.under = MAT_STONE;
        }
    }
    if (id == B_TAIGA && value_noise(fx * 0.12f, fz * 0.12f, seed + 1414U) > 0.25f) {
        col.top = MAT_PODZOL;
    }

    // --- overhangs: cliffs and mountain flanks get a 3D band above the surface
    float oh = 0.0f;
    if (!col.basin && id != B_BEACH && id != B_RIVER && id != B_SNOWY_BEACH) {
        oh = p.smooth_ground > 0 ? cliff_edge : std::max(cliff_edge, mt * 0.8f * raised);
    }
    col.amp = (int)std::lround(p.overhang_amount * oh * (1.0f - da.flat) * p.overhang_size_m / BRICK_M);
    col.bound_p = (col.sb + col.amp + 1) * PLATES_PER_CELL - 1;
    const float deepest = std::max(p.caves ? p.cave_max_depth_m : 0.0f, p.ravines ? p.ravine_depth_m : 0.0f);
    col.low_p = (col.sb - col.amp - fbrick(deepest) - 2) * PLATES_PER_CELL;
    if (da.dug_lo < 1e8f) {   // a dig under every cave the world has
        col.low_p = std::min(col.low_p, (fbrick(da.dug_lo) - 2) * PLATES_PER_CELL);
    }
    col.sb_raw = col.sb;
    if (p.ravines) {
        // cave_cell's ravine test at its widest (the top, jag 1.35): a
        // column it can never pass is no ravine at any depth.
        const float region = v[COLF_RREG];
        if (region > 0.22f) {
            const float line = v[COLF_RLINE];
            const float widest = (0.010f + 0.030f * p.ravine_width) * 1.36f * smoothstep(0.22f, 0.40f, region);
            col.ravine = std::fabs(line) < widest;
        }
    }
    return col;
}

// --- the columns, kept a thread (Docs/TerrainGen2.md 21) -------------------
//
// A column is a pure function of the settings, the seed and (x, z) -- and,
// past column_base, of the pattern library (the epoch) and whether rills are
// asked (t_no_rills). A tile asks each of its columns several times over
// (the jagged top's neighbours, the rills' and rivers' water, the sky light
// after the sample): kept here, one slot per (x, z) mod the cache's side, so
// a tile and its margin never push themselves out -- 64 a side for the
// noise's and the smooth columns; 128 for the finished ones, which the sky
// light reads SKY_PAD (17) past the tile all round: its 66 x 66 and its
// neighbour's (Docs/TerrainGen2.md 25).
namespace {
struct ColEntry {
    int x = INT_MIN, z = 0;
    uint32_t seed = 0, epoch = 0;
    const GenParams *p = nullptr;
    bool no_rills = false;
    float h = 0.0f;
    BColumn c;
};
template <uint32_t SIDE> struct ColCache {
    ColEntry e[SIDE * SIDE];
};
template <uint32_t SIDE> inline ColEntry &col_slot(ColCache<SIDE> *&t, int x, int z) {
    if (t == nullptr) {
        t = thread_cache_new<ColCache<SIDE>>();
    }
    return t->e[((uint32_t)x & (SIDE - 1)) | (((uint32_t)z & (SIDE - 1)) * SIDE)];
}
inline bool col_hit(const ColEntry &e, const GenParams &p, uint32_t seed, uint32_t ep, int x, int z, bool nr) {
    return e.x == x && e.z == z && e.seed == seed && e.epoch == ep && e.p == &p && e.no_rills == nr;
}
thread_local ColCache<64> *t_cols_base = nullptr;
thread_local ColCache<64> *t_cols_smooth = nullptr;
thread_local ColCache<128> *t_cols_biome = nullptr;
} // namespace

/// `bare`: the ground without the player's design (the rivers' courses keep to
/// it unless the design re-routes them).
static BColumn column_base(const GenParams &p, uint32_t seed, int x, int z, float *h_out = nullptr, bool bare = false) {
    if (p.ground_grid == 2 && ((x | z) & 1) != 0) {
        // The 2x2 block's: its even corner (TerrainGen2.md 24).
        return column_base(p, seed, x & ~1, z & ~1, h_out, bare);
    }
    // The epoch read first: settings changed while this one is made leave it stale.
    const uint32_t ep = gen_ep();
    ColEntry &e = col_slot(t_cols_base, x, z);
    if (!col_hit(e, p, seed, ep, x, z, bare)) {   // (its `no_rills` is `bare` here)
        // Filled after the call: a column it asks for may share the slot.
        float h = 0.0f;
        const BColumn c = column_base_raw(p, seed, x, z, &h, bare);
        e.c = c;
        e.h = h;
        e.x = x;
        e.z = z;
        e.seed = seed;
        e.epoch = ep;
        e.p = &p;
        e.no_rills = bare;
    }
    if (h_out != nullptr) {
        *h_out = e.h;
    }
    return e.c;
}

// --- floating islands (Docs/TerrainGen2.md 4) ---------------------------------
//
// A second band over the column: islands on a jittered grid of cells
// (`sky_density` cells a km²), one grid a layer, each layer higher. A cell
// holds an island by the amount of the biome under its middle; the island
// takes that biome's size, size variation, height and materials. Its shape:
// an ellipse (aspect and turn per island), warped and with a ragged rim; a
// flattened dome on top and under it a flat, tapered or spiky underside.
// Pure in (x, z): a column asks the 3x3 cells round it in each layer, each
// worked out once a thread (the ground under its middle is a column_base).
// An island never reaches down into what the ground can reach: a column
// keeps its runs SKY_CLEAR courses over the band's top.

static void sky_derive(GenParams &p) {
    static std::atomic<uint32_t> sig{ 1 };
    float any = 0.0f;
    if (p.sky_islands) {
        for (const BiomeDef &b : p.biomes) {
            if (b.enabled) {
                any = std::max(any, b.sky * p.sky_amount);
            }
        }
    }
    p.sky_any = any;
    p.sky_sig = sig.fetch_add(1);
}

namespace {
constexpr int SKY_CLEAR = 12;   ///< courses: the band (3 over) and the jagged surface (6 up), and a gap
struct SkyCell {
    int i = INT_MIN, j = 0, layer = -1;
    uint32_t seed = 0, sig = 0;
    bool on = false;
    float cx = 0.0f, cz = 0.0f;     ///< metres
    float r = 0.0f;                 ///< metres
    float ax = 1.0f, ca = 1.0f, sa = 0.0f;
    float base = 0.0f;              ///< absolute metres: the rim
    float top_h = 0.0f, depth = 0.0f;
    float snow_y = 0.0f;            ///< absolute metres: a top over this is snow
    uint32_t salt = 0;
    uint8_t top = 1, under = 2, stone = 4, ud = 3;
};
struct SkyThread {
    SkyCell c[512];
};
thread_local SkyThread *t_sky = nullptr;

inline float sky_grid_m(const GenParams &p) {
    return 1000.0f / std::sqrt(p.sky_density);
}

const SkyCell &sky_cell(const GenParams &p, uint32_t seed, int layer, int i, int j) {
    if (t_sky == nullptr) {
        t_sky = thread_cache_new<SkyThread>();
    }
    SkyCell &s = t_sky->c[nhash(i, j, layer, 0x51A7U) & 511U];
    if (s.i == i && s.j == j && s.layer == layer && s.seed == seed && s.sig == p.sky_sig) {
        return s;
    }
    s.i = i;
    s.j = j;
    s.layer = layer;
    s.seed = seed;
    s.sig = p.sky_sig;
    s.on = false;
    const uint32_t ls = seed + 9001U + (uint32_t)layer * 7717U;
    auto u = [&](int k) { return (float)(nhash(i, j, k, ls) >> 8) * (1.0f / 16777216.0f); };
    const float g = sky_grid_m(p);
    s.cx = ((float)i + 0.15f + 0.7f * u(1)) * g;
    s.cz = ((float)j + 0.15f + 0.7f * u(2)) * g;
    const float lk = std::pow(0.55f, (float)layer);
    // Cheap first: a cell no biome could fill needs no ground.
    if (u(3) >= p.sky_any * lk) {
        return s;
    }
    const BColumn gc = column_base(p, seed, (int)std::floor(s.cx / STUD_M), (int)std::floor(s.cz / STUD_M));
    const BiomeDef &b = p.biomes[(size_t)gc.biome];
    if (!b.enabled || u(3) >= b.sky * p.sky_amount * lk) {
        return s;
    }
    s.on = true;
    s.salt = nhash(i, j, layer, ls + 31U);
    s.r = clampf(b.sky_size_m * (1.0f + b.sky_size_var * (2.0f * u(4) - 1.0f)) * std::pow(0.8f, (float)layer),
            4.0f, g * 0.95f);
    s.ax = 0.7f + 0.6f * u(5);
    const float ang = u(6) * 6.2831853f;
    s.ca = std::cos(ang);
    s.sa = std::sin(ang);
    const float ground = (float)std::max(gc.sb, fbrick(p.sea_m)) * BRICK_M;
    s.base = ground + b.sky_height_m * (1.0f + p.sky_height_var * (2.0f * u(7) - 1.0f))
            + (float)layer * p.sky_layer_gap_m;
    s.top_h = 1.2f + s.r * 0.08f;
    s.depth = s.r * 0.7f * p.sky_thickness;
    // Its materials: the biome's, a land biome's by climate over water's
    // edges (a sand-topped island over the sea reads as a stray beach).
    const BiomeDef *m = &b;
    if (b.kind != BK_LAND && b.kind != BK_HILLS && b.kind != BK_PEAKS && b.kind != BK_SNOWY_PEAKS) {
        const int id = climate_pick(p, gc.temp, gc.humid, 0.0f);
        if (id >= 0) {
            m = &p.biomes[(size_t)id];
        }
    }
    s.top = (uint8_t)m->top;
    s.under = (uint8_t)m->under;
    s.stone = (uint8_t)m->stone;
    s.ud = (uint8_t)std::min(std::max(m->under_depth, 1), 6);
    s.snow_y = m->top == MAT_SNOW ? -1e9f : p.sea_m + p.snow_line_m * p.height_scale;
    return s;
}

struct SkyRun {
    int lo, hi;
    uint8_t top, under, stone, ud;
};
/// Metres of leg a bridge has at most: deeper water or a deeper gap has none.
constexpr int LEG_MOST = 107;

/// Courses of ground a built bridge's deck cuts through (its way stays open).
constexpr int DECK_CUT = 8;

/// The design's bridges over the column (Docs/WorldDesigner.md 9), into
/// `runs`; the ground made to meet them. Lowest first, none touching.
int span_column(const GenParams &p, uint32_t seed, int x, int z, BColumn &col, SkyRun *runs, int most) {
    SpanRun s[8];
    const int m = p.design->span_runs(x, z, s, 8);
    int n = 0;
    // (Not its overhang band: that goes, below.)
    bool stands = false;
    for (int i = 0; i < m && n < most; ++i) {
        SkyRun r{ s[i].lo, s[i].hi, s[i].top, s[i].under, s[i].stone, s[i].ud };
        if (r.hi <= col.sb_raw) {
            if (r.top == 0 || col.sb_raw - r.hi > DECK_CUT) {
                continue;   // in the ground
            }
            // A built deck a little under a bank: the bank is cut down to it.
            col.sb = col.sb_raw = r.hi - 1;
        }
        const int g = col.sb_raw;
        if (s[i].leg && r.hi - g <= LEG_MOST) {
            r.lo = std::min(r.lo, col.sb_raw + 1);
        }
        if (r.lo <= g + 2) {   // no slit between it and the ground
            r.lo = col.sb_raw + 1;
            stands = true;
        }
        if (r.top == 0) {
            // Rock: the ground's own at the end nearer.
            const DesignSpan &sp = p.design->spans[s[i].span];
            const float fx = (float)x * STUD_M, fz = (float)z * STUD_M;
            const bool a = (fx - sp.ax) * (fx - sp.ax) + (fz - sp.az) * (fz - sp.az)
                    < (fx - sp.bx) * (fx - sp.bx) + (fz - sp.bz) * (fz - sp.bz);
            const BColumn e = column_base(p, seed, fdiv((int)((a ? sp.ax : sp.bx) / STUD_M), 1),
                    fdiv((int)((a ? sp.az : sp.bz) / STUD_M), 1));
            r.top = (uint8_t)(e.basin ? (int)MAT_STONE : e.snow ? (int)MAT_SNOW : e.top);
            r.under = (uint8_t)(e.basin ? (int)MAT_STONE : e.under);
            r.stone = (uint8_t)e.stone;
        }
        runs[n++] = r;
    }
    if (n == 0) {
        return 0;
    }
    std::sort(runs, runs + n, [](const SkyRun &a, const SkyRun &b) { return a.lo < b.lo; });
    int k = 0;
    for (int i = 1; i < n; ++i) {
        SkyRun &last = runs[k];
        if (runs[i].lo <= last.hi + 1) {
            if (runs[i].hi > last.hi) {
                const int lo = last.lo;
                last = runs[i];
                last.lo = lo;
            }
        } else {
            runs[++k] = runs[i];
        }
    }
    // The ground under it as the noise has it: no jagged brick and no overhang
    // pokes up through a deck, no slit is left under a leg.
    col.amp = 0;
    if (stands) {
        col.sb = col.sb_raw;
    } else {
        col.sb = std::min(col.sb, runs[0].lo - 2);
    }
    col.bound_p = (col.sb + 1) * PLATES_PER_CELL - 1;
    return k + 1;
}
} // namespace

/// The column's floating island runs (BColumn::sky_*), and its bound.
static void sky_column(const GenParams &p, uint32_t seed, int x, int z, BColumn &col) {
    constexpr int SPANS = 3;
    SkyRun own[8];
    const int spans = p.design != nullptr && p.design->span_near(x, z)
            ? std::min(span_column(p, seed, x, z, col, own, 8), SPANS) : 0;
    if (p.sky_any <= 0.0f && spans == 0) {
        return;
    }
    // The whole island on the 2-stud grid (TerrainGen2.md 26): its rim, top
    // and underside asked at each 2x2's middle, so every edge runs along
    // brick seams and no one-stud sliver is left.
    const float fx = ((float)(x & ~1) + 1.0f) * STUD_M, fz = ((float)(z & ~1) + 1.0f) * STUD_M;
    const float g = sky_grid_m(p);
    const int floor_b = std::max(std::max(col.sb, col.sb_raw) + col.amp, spans > 0 ? own[spans - 1].hi : INT_MIN) + SKY_CLEAR;
    SkyRun runs[9 * 3];
    int n = 0;
    for (int layer = 0; p.sky_any > 0.0f && layer < p.sky_layers; ++layer) {
        const int i0 = (int)std::floor(fx / g), j0 = (int)std::floor(fz / g);
        for (int dj = -1; dj <= 1; ++dj) {
            for (int di = -1; di <= 1; ++di) {
                const SkyCell &s = sky_cell(p, seed, layer, i0 + di, j0 + dj);
                if (!s.on) {
                    continue;
                }
                const float dx = fx - s.cx, dz = fz - s.cz;
                const float reach = s.r * 1.45f;
                if (dx * dx + dz * dz > reach * reach) {
                    continue;
                }
                // Warped, so a rim wanders; then the ellipse.
                const float ws = s.r * 0.7f;
                const float wx = dx + s.r * 0.22f * perlin2(fx / ws, fz / ws, s.salt);
                const float wz = dz + s.r * 0.22f * perlin2(fx / ws + 3.7f, fz / ws - 1.9f, s.salt + 1U);
                const float uu = (wx * s.ca + wz * s.sa) / (s.r * s.ax);
                const float vv = (wz * s.ca - wx * s.sa) / (s.r / s.ax);
                float d = std::sqrt(uu * uu + vv * vv);
                if (p.sky_erosion > 0.0f) {
                    // The rim ragged at a few metres: bites and spurs.
                    d *= 1.0f + p.sky_erosion * 0.3f * pfbm2(fx / 4.0f, fz / 4.0f, s.salt + 2U, 2)
                            * smoothstep(0.55f, 0.95f, d);
                }
                if (d >= 1.0f) {
                    continue;
                }
                // The underside's own d, on a 2-stud grid (terraced): the
                // same warped ellipse, asked at the 2x2's middle, so a step
                // runs along brick seams (TerrainGen2.md 23).
                float dg = d;
                if (p.sky_underside == 3) {
                    const float gx = ((float)(x & ~1) + 1.0f) * STUD_M, gz = ((float)(z & ~1) + 1.0f) * STUD_M;
                    const float gdx = gx - s.cx, gdz = gz - s.cz;
                    const float gwx = gdx + s.r * 0.22f * perlin2(gx / ws, gz / ws, s.salt);
                    const float gwz = gdz + s.r * 0.22f * perlin2(gx / ws + 3.7f, gz / ws - 1.9f, s.salt + 1U);
                    const float gu = (gwx * s.ca + gwz * s.sa) / (s.r * s.ax);
                    const float gv = (gwz * s.ca - gwx * s.sa) / (s.r / s.ax);
                    dg = std::min(std::sqrt(gu * gu + gv * gv), 0.999f);
                }
                const float d2 = d * d;
                float top = s.base + s.top_h * std::sqrt(std::max(0.0f, 1.0f - d2 * d2))
                        + 0.9f * (1.0f - d) * perlin2(fx / 11.0f, fz / 11.0f, s.salt + 3U);
                float bot;
                if (p.sky_underside == 3) {
                    // Terraced: an upside-down stepped bowl. Rings at least
                    // 4 studs wide (d held to the ring's inner edge), each a
                    // step of whole courses; a slow lump (17 m) so it is not
                    // a perfect cone; a few hanging blocks on a 4x4 grid in
                    // the middle, 2-6 courses -- big bricks fit all of it
                    // (the spiky drips were 1-2 studs: 54 % one-stud bricks).
                    const float ring = std::max(4.0f * STUD_M / s.r, 0.08f);
                    const float dq = std::floor(dg / ring) * ring;
                    const float lx = ((float)(x & ~1) + 1.0f) * STUD_M, lz = ((float)(z & ~1) + 1.0f) * STUD_M;
                    const float lump = 0.8f + 0.4f * (0.5f + 0.5f * perlin2(lx / 17.0f, lz / 17.0f, s.salt + 4U));
                    const float deep = s.depth * std::pow(1.0f - dq, 1.4f) * lump;
                    // Whole steps: the ring's depth rounded to its share.
                    const float step = std::max(BRICK_M, s.depth * ring * 1.2f);
                    bot = s.base - std::max(BRICK_M, std::round(deep / step) * step) - 0.4f;
                    if (dg < 0.55f) {
                        const uint32_t h = nhash(x >> 2, z >> 2, 78, s.salt + 5U);
                        if ((h & 1023U) < 80U) {
                            bot -= BRICK_M * (float)(2 + ((h >> 10) % 5U));
                        }
                    }
                } else if (p.sky_underside == 0) {
                    // Flat: a slab a few bricks thick, rounded at the rim.
                    bot = s.base - std::min(3.0f, 0.15f * s.depth + 0.8f) * std::sqrt(std::max(0.0f, 1.0f - d2));
                } else {
                    // Tapered: a cone under the rim, its tip lumpy.
                    const float lump = 0.75f + 0.5f * (0.5f + 0.5f * perlin2(fx / 7.0f, fz / 7.0f, s.salt + 4U));
                    bot = s.base - s.depth * std::pow(1.0f - d, 1.4f) * lump - 0.4f;
                    if (p.sky_underside == 2) {
                        // Spiky: stalactites from 2x2-stud spots.
                        const uint32_t h = nhash(x >> 1, z >> 1, 77, s.salt + 5U);
                        if ((h & 1023U) < 190U) {
                            bot -= s.depth * 0.55f * (1.0f - d) * (float)((h >> 10) & 255U) * (1.0f / 255.0f);
                        }
                    }
                }
                SkyRun rr;
                rr.lo = std::max(fbrick(bot), floor_b);
                rr.hi = fbrick(top);
                if (rr.hi < rr.lo) {
                    continue;
                }
                rr.top = top > s.snow_y ? (uint8_t)MAT_SNOW : s.top;
                rr.under = s.under;
                rr.stone = s.stone;
                rr.ud = s.ud;
                runs[n++] = rr;
            }
        }
    }
    if (n == 0 && spans == 0) {
        return;
    }
    // Lowest first; runs that touch become one (the higher top's materials).
    std::sort(runs, runs + n, [](const SkyRun &a, const SkyRun &b) { return a.lo < b.lo; });
    int m = 0;
    for (int k = 1; k < n; ++k) {
        SkyRun &last = runs[m];
        if (runs[k].lo <= last.hi + 1) {
            if (runs[k].hi > last.hi) {
                const int lo = last.lo;
                last = runs[k];
                last.lo = lo;
            }
        } else {
            runs[++m] = runs[k];
        }
    }
    n = n == 0 ? 0 : m + 1;
    // Two at most: the highest two (a third, rare, is lost under them), one
    // over a bridge with rails. The bridges' own under them.
    const int isles = std::min(n, std::min(2, BColumn::SKY_RUNS - spans));
    const int first = n - isles;
    col.sky_n = isles + spans;
    col.span = (uint8_t)spans;
    for (int k = 0; k < col.sky_n; ++k) {
        const SkyRun &r = k < spans ? own[k] : runs[first + k - spans];
        col.sky_lo[k] = r.lo;
        col.sky_hi[k] = r.hi;
        col.sky_top[k] = r.top;
        col.sky_under[k] = r.under;
        col.sky_stone[k] = r.stone;
        col.sky_ud[k] = r.ud;
    }
    col.ground_p = col.bound_p;
    col.bound_p = std::max(col.bound_p, (col.sky_hi[col.sky_n - 1] + 1) * PLATES_PER_CELL - 1);
}

/// The island cell (x, yb, z) of a column with runs, yb at or over the
/// lowest run's bottom: its material, or air.
static inline int sky_cell_mat(const BColumn &c, int yb) {
    for (int k = c.sky_n - 1; k >= 0; --k) {
        if (yb > c.sky_hi[k]) {
            return MAT_AIR;
        }
        if (yb >= c.sky_lo[k]) {
            const int d = c.sky_hi[k] - yb;
            return d == 0 ? c.sky_top[k] : d <= c.sky_ud[k] ? c.sky_under[k] : c.sky_stone[k];
        }
    }
    return MAT_AIR;
}

bool sky_near(const GenParams &p, uint32_t seed, int x, int z) {
    if (p.design != nullptr && p.design->span_near(x, z)) {
        return true;
    }
    if (p.sky_any <= 0.0f) {
        return false;
    }
    const float fx = (float)x * STUD_M, fz = (float)z * STUD_M;
    const float g = sky_grid_m(p);
    const int i0 = (int)std::floor(fx / g), j0 = (int)std::floor(fz / g);
    for (int layer = 0; layer < p.sky_layers; ++layer) {
        for (int dj = -1; dj <= 1; ++dj) {
            for (int di = -1; di <= 1; ++di) {
                const SkyCell &s = sky_cell(p, seed, layer, i0 + di, j0 + dj);
                const float dx = fx - s.cx, dz = fz - s.cz, reach = s.r * 1.45f;
                if (s.on && dx * dx + dz * dz <= reach * reach) {
                    return true;
                }
            }
        }
    }
    return false;
}

bool sky_near_rect(const GenParams &p, uint32_t seed, int x0, int z0, int x1, int z1) {
    if (p.design != nullptr && p.design->span_near_rect(x0, z0, x1, z1)) {
        return true;
    }
    if (p.sky_any <= 0.0f) {
        return false;
    }
    const float ax = (float)x0 * STUD_M, az = (float)z0 * STUD_M;
    const float bx = (float)x1 * STUD_M, bz = (float)z1 * STUD_M;
    const float g = sky_grid_m(p);
    const int i0 = (int)std::floor(ax / g) - 1, i1 = (int)std::floor(bx / g) + 1;
    const int j0 = (int)std::floor(az / g) - 1, j1 = (int)std::floor(bz / g) + 1;
    for (int layer = 0; layer < p.sky_layers; ++layer) {
        for (int j = j0; j <= j1; ++j) {
            for (int i = i0; i <= i1; ++i) {
                const SkyCell &s = sky_cell(p, seed, layer, i, j);
                if (!s.on) {
                    continue;
                }
                const float dx = s.cx - std::max(ax, std::min(s.cx, bx));
                const float dz = s.cz - std::max(az, std::min(s.cz, bz));
                const float reach = s.r * 1.45f;
                if (dx * dx + dz * dz <= reach * reach) {
                    return true;
                }
            }
        }
    }
    return false;
}

int sky_fall_course(const GenParams &p, uint32_t seed, int x, int z) {
    if (p.sky_any <= 0.0f || p.sky_falls <= 0.0f) {
        return INT_MIN;
    }
    // One column in a hundred at falls 1 (rim columns only can have one).
    const uint32_t cut = (uint32_t)(p.sky_falls * 0.01f * 4294967295.0f);
    if (nhash(x, z, 4242, seed + 61U) >= cut) {
        return INT_MIN;
    }
    static const int NX[4] = { 1, -1, 0, 0 }, NZ[4] = { 0, 0, 1, -1 };
    for (int i = 0; i < 4; ++i) {
        const BColumn nc = biome_column(p, seed, x + NX[i], z + NZ[i]);
        if (nc.sky_n == nc.span) {
            continue;   // no island (a bridge has no spring)
        }
        const int top = nc.sky_hi[nc.sky_n - 1];
        const BColumn own = biome_column(p, seed, x, z);
        bool inside = false;
        for (int k = 0; k < own.sky_n; ++k) {
            inside = inside || (top >= own.sky_lo[k] - 1 && top <= own.sky_hi[k] + 1);
        }
        if (!inside && top > own.sb + 3) {
            return top;
        }
    }
    return INT_MIN;
}

static BColumn smooth_column(const GenParams &p, uint32_t seed, int x, int z);

// --- rivers (Docs/TerrainGen2.md 5) ------------------------------------------
//
// A NETWORK PER CONTINENT, worked out once (the first column of that
// continent to ask builds it; the others wait) and kept: the continent's
// pre-river ground on a grid of RIV_G metres, PRIORITY-FLOODED from the sea
// (every land cell drains to a lower or equal neighbour, depressions filled),
// the drainage counted down the flow, and every cell draining more than
// `river_area_km2` is river. So rivers run downhill by construction, join
// into trees and end in the sea.
//
// WATER LEVELS go up from the mouth (the sea's top course): a step upstream
// may rise `river_gradient` a metre; where the ground ahead stands higher
// than that by `river_fall_m` or more, the level steps up to the ground --
// a WATERFALL (MineWater runs the upper stretch's sources over the lip);
// otherwise the channel cuts down through the ground (a canyon where it
// keeps climbing). Where the ground dips under the level, banks are raised.
//
// A COLUMN finds the segments (a river cell to the one it drains into) in
// a 64 m bucket of its meander-warped point, and from the nearest within
// reach takes: the channel (bed `depth` under the level, water sources up
// to the level), the banks (one course over the level) and the valley
// (eased back up to the ground). Pure in (x, z) once the network is made.

namespace {
constexpr float RIV_G = 128.0f;      ///< the drainage grid, metres
constexpr float RIV_BUCKET = 64.0f;  ///< the segments' lookup buckets, metres
/// A river's flood (a marsh, 15) may reach this far past its segment's
/// reach, to a wobbling edge (TerrainGen2.md 19): at the reach itself the
/// flood's outline was the segment's, a straight line across the dip.
constexpr float RIV_FLOOD_EXTRA = 20.0f;

struct RSeg {
    float ax, az, bx, bz;   ///< metres: upstream cell, downstream cell
    int la, lb;             ///< water's top course at each end
    float hw;               ///< half the channel's width, metres
    float reach;            ///< hw + bank + valley
    int depth;              ///< bricks of water over the bed
    bool fall;              ///< the level steps (halfway) rather than slopes
    bool stream;            ///< a stream (6): water follows its own column's ground
    float bank, valley;     ///< metres
};
/// A lake on the network (5b): a depression the flood filled, as an
/// ellipse; its level a course under the lowest column of its rim, so the
/// rim (untouched) holds it.
struct RLake {
    float cx, cz, rx, rz;   ///< metres
    int level;              ///< water's top course
};
struct RNet {
    // Probes and tuning (TerrainGen2.md 19): the largest basin draining to
    // the sea (km2), river mouths, river cells, the longest river (cells).
    float max_basin_km2 = 0.0f;
    int mouths = 0, river_cells = 0, longest = 0;
    int land_cells = 0, border_mouths = 0;   ///< mouths onto another continent's land
    std::vector<RSeg> segs;
    std::unordered_map<int64_t, std::vector<uint32_t>> buckets;
    std::vector<RLake> lakes;
    std::unordered_map<int64_t, std::vector<uint32_t>> lbuckets;
};
struct REntry {
    bool ready = false;
    uint64_t used = 0;
    std::shared_ptr<const RNet> net;
};
uint64_t g_rclock = 0;
std::mutex g_rmx;
std::condition_variable g_rcv;
std::unordered_map<int64_t, REntry> g_rnets;
uint32_t g_rseed = 0;
/// Set by the map preview: no networks for a params copy it draws once.
thread_local bool t_no_rivers = false;
struct RLast {
    int cx = INT_MIN, cz = 0;
    uint32_t seed = 0, sig = 0;
    std::shared_ptr<const RNet> net;
};
thread_local RLast t_rlast;

inline int64_t rkey(int a, int b) { return ((int64_t)a << 32) ^ (int64_t)(uint32_t)b; }
inline int64_t bkey(float fx, float fz) {
    return rkey((int)std::floor(fx / RIV_BUCKET), (int)std::floor(fz / RIV_BUCKET));
}
} // namespace

/// Rivers here: the generator's, or the player's own drawn ones.
static inline bool rivers_on(const GenParams &p) {
    return p.rivers || (p.design != nullptr && !p.design->rivers.empty());
}

/// Where the meanders push a point (river_hit): a segment lies in the pushed
/// space, so a drawn river's points go through it too.
static inline void river_warp(const GenParams &p, uint32_t seed, float fx, float fz, float &wx, float &wz) {
    const float ms = RIV_G * 1.6f, ma = p.river_meander * RIV_G * 0.35f;
    wx = fx + ma * pfbm2(fx / ms, fz / ms, seed + 2101U, 2);
    wz = fz + ma * pfbm2(fx / ms + 7.3f, fz / ms - 3.1f, seed + 2111U, 2);
}

static void river_put(RNet &net, const RSeg &s) {
    const uint32_t id = (uint32_t)net.segs.size();
    net.segs.push_back(s);
    const float rb = s.reach + (s.stream ? 0.0f : RIV_FLOOD_EXTRA);
    const float lo_x = std::min(s.ax, s.bx) - rb, hi_x = std::max(s.ax, s.bx) + rb;
    const float lo_z = std::min(s.az, s.bz) - rb, hi_z = std::max(s.az, s.bz) + rb;
    for (int bz = (int)std::floor(lo_z / RIV_BUCKET); bz <= (int)std::floor(hi_z / RIV_BUCKET); ++bz) {
        for (int bx = (int)std::floor(lo_x / RIV_BUCKET); bx <= (int)std::floor(hi_x / RIV_BUCKET); ++bx) {
            net.buckets[rkey(bx, bz)].push_back(id);
        }
    }
}

/// THE PLAYER'S RIVERS (Docs/WorldDesigner.md): drawn from source to mouth,
/// put in the network of every continent they come near. The mouth's level is
/// the sea's, or the river's it runs into, or a course under its own ground
/// (it ends there). Levels go up from it by the generator's own rule: a gentle
/// climb, a waterfall where the ground steps up, a cut where it keeps climbing.
static void river_drawn(const GenParams &p, uint32_t seed, int ccx, int ccz, RNet &net) {
    float p0x, p0z, px, pz;
    cell_point(0, 0, seed + 101U, p.continent_jitter, p0x, p0z);
    cell_point(ccx, ccz, seed + 101U, p.continent_jitter, px, pz);
    const float cell = p.continent_size_m, half = cell * 1.25f;
    const float mx = (px - p0x) * cell, mz = (pz - p0z) * cell;
    const int sea_top = fbrick(p.sea_m) - 1;
    const float fall_b = p.river_fall_m / BRICK_M;
    for (const DesignLine &l : p.design->rivers) {
        // Points at most 48 m apart, so a long stroke follows the ground.
        std::vector<float> q;
        bool near = false;
        for (int i = 0; i < l.count(); ++i) {
            const float x1 = l.p[(size_t)i * 3], z1 = l.p[(size_t)i * 3 + 1];
            near = near || (std::fabs(x1 - mx) < half && std::fabs(z1 - mz) < half);
            if (i > 0) {
                const float x0 = l.p[(size_t)i * 3 - 3], z0 = l.p[(size_t)i * 3 - 2];
                const int n = (int)(std::sqrt((x1 - x0) * (x1 - x0) + (z1 - z0) * (z1 - z0)) / 48.0f);
                for (int k = 1; k <= n; ++k) {
                    const float t = (float)k / (float)(n + 1);
                    q.push_back(x0 + (x1 - x0) * t);
                    q.push_back(z0 + (z1 - z0) * t);
                }
            }
            q.push_back(x1);
            q.push_back(z1);
        }
        const int n = (int)q.size() / 2;
        if (!near || n < 2) {
            continue;
        }
        auto ground = [&](int i) {
            return column_base(p, seed, (int)std::floor(q[(size_t)i * 2] / STUD_M), (int)std::floor(q[(size_t)i * 2 + 1] / STUD_M));
        };
        std::vector<float> w((size_t)n * 2);
        for (int i = 0; i < n; ++i) {
            river_warp(p, seed, q[(size_t)i * 2], q[(size_t)i * 2 + 1], w[(size_t)i * 2], w[(size_t)i * 2 + 1]);
        }
        const BColumn end = ground(n - 1);
        int base = end.basin ? sea_top : std::max(end.sb - 1, sea_top);
        if (!end.basin) {
            const float ex = w[(size_t)n * 2 - 2], ez = w[(size_t)n * 2 - 1];
            auto it = net.buckets.find(bkey(ex, ez));
            float best = 1e9f;
            if (it != net.buckets.end()) {
                for (uint32_t id : it->second) {
                    const RSeg &s = net.segs[id];
                    const float vx = s.bx - s.ax, vz = s.bz - s.az;
                    const float len2 = vx * vx + vz * vz;
                    const float t = len2 > 1e-6f ? clampf(((ex - s.ax) * vx + (ez - s.az) * vz) / len2, 0.0f, 1.0f) : 0.0f;
                    const float dx = ex - (s.ax + vx * t), dz = ez - (s.az + vz * t);
                    const float d = std::sqrt(dx * dx + dz * dz) - s.hw;
                    if (!s.stream && d < 24.0f && d < best) {
                        best = d;
                        base = s.fall ? (t < 0.5f ? s.la : s.lb) : (int)std::lround(lerpf((float)s.la, (float)s.lb, t));
                    }
                }
            }
        }
        float climb = 0.0f;
        for (int i = n - 2; i >= 0; --i) {
            RSeg s;
            s.ax = w[(size_t)i * 2];
            s.az = w[(size_t)i * 2 + 1];
            s.bx = w[(size_t)i * 2 + 2];
            s.bz = w[(size_t)i * 2 + 3];
            const float len = std::sqrt((s.bx - s.ax) * (s.bx - s.ax) + (s.bz - s.az) * (s.bz - s.az));
            climb += p.river_gradient * len / BRICK_M;
            const BColumn g = ground(i);
            const int target = g.basin ? sea_top : g.sb - 1;
            int lv = base;
            s.fall = false;
            if (target > base) {
                if ((float)(target - base) > climb + fall_b) {
                    lv = target;
                    s.fall = true;
                    climb = 0.0f;
                } else {
                    const int up = std::min(target - base, (int)std::floor(climb));
                    lv = base + up;
                    climb -= (float)up;
                }
            }
            s.la = lv;
            s.lb = base;
            s.stream = false;
            s.hw = l.width * 0.5f;
            s.depth = std::max(1, (int)std::lround(p.river_depth_m * std::sqrt(l.width / std::max(p.river_width_max_m, 1.0f)) / BRICK_M));
            s.bank = p.river_bank_m;
            s.valley = p.river_valley_m;
            s.reach = s.hw + s.bank + s.valley;
            river_put(net, s);
            base = lv;
        }
    }
}

static std::shared_ptr<RNet> river_build_own(const GenParams &p, uint32_t seed, int ccx, int ccz) {
    auto net = std::make_shared<RNet>();
    if (!p.rivers) {
        return net;   // only the player's
    }
    // The courses keep to the ground without the design, unless it re-routes.
    const bool bare = p.design != nullptr && !p.design->reroute;
    if ((ccx != 0 || ccz != 0) && nhash01(ccx, ccz, seed + 131U) < p.continent_skip) {
        return net;   // a skipped cell: open ocean
    }
    const float cell = p.continent_size_m;
    float p0x, p0z, px, pz;
    cell_point(0, 0, seed + 101U, p.continent_jitter, p0x, p0z);
    cell_point(ccx, ccz, seed + 101U, p.continent_jitter, px, pz);
    const float half = cell * 1.25f;
    const int N = (int)std::ceil(2.0f * half / RIV_G);
    const float x0 = (px - p0x) * cell - half, z0 = (pz - p0z) * cell - half;
    const int sea_top = fbrick(p.sea_m) - 1;
    const size_t NN = (size_t)N * N;
    std::vector<int> h(NN, sea_top);
    std::vector<float> hf(NN, 0.0f);   // metres, unrounded: the flats' tie-break
    std::vector<uint8_t> land(NN, 0);
    std::vector<uint8_t> other(NN, 0);   // another continent's land (stats)
    auto cx_of = [&](int i) { return x0 + ((float)(i % N) + 0.5f) * RIV_G; };
    auto cz_of = [&](int i) { return z0 + ((float)(i / N) + 0.5f) * RIV_G; };
    for (int i = 0; i < (int)NN; ++i) {
        const float fx = cx_of(i), fz = cz_of(i);
        int ox = 0, oz = 0;
        const float c = continent_value(p, seed, fx, fz, &ox, &oz);
        if (ox != ccx || oz != ccz || c < p.shore_pt) {
            other[(size_t)i] = c >= p.shore_pt;
            continue;
        }
        float hm = 0.0f;
        // On the columns' grid (25): one node, not four, a sample.
        const int sx = fdiv((int)std::floor(fx / STUD_M) + COL_G / 2, COL_G) * COL_G;
        const int sz = fdiv((int)std::floor(fz / STUD_M) + COL_G / 2, COL_G) * COL_G;
        const BColumn b = column_base(p, seed, sx, sz, &hm, bare);
        if (!b.basin) {
            land[(size_t)i] = 1;
            h[(size_t)i] = b.sb;
            // A gentle tilt over kilometres, so wide flats drain one way
            // together rather than each to its nearest coast.
            hf[(size_t)i] = hm + p.river_tilt_m * pfbm2(fx / 3000.0f, fz / 3000.0f, seed + 2141U, 2);
        }
    }
    // Priority flood from the sea: (level, arrival) ascending, FIFO on flats.
    std::vector<int> recv(NN, -1), order;
    std::vector<uint8_t> seen(NN, 0);
    std::vector<int> filled(NN, sea_top);
    using QE = std::pair<int64_t, int>;
    std::priority_queue<QE, std::vector<QE>, std::greater<QE>> q;
    int64_t tick = 0;
    // (level, then on a level the ground's unrounded height and tilt, then
    // arrival). FIFO alone on flats (the course rounds gentle land to wide
    // flats) split them among the nearest coasts: many small basins, short
    // rivers (TerrainGen2.md 19). The tie-break never lets a level run uphill.
    auto prio = [&](int lvl, float tie_m) {
        const int64_t k = (int64_t)clampf((tie_m - (float)lvl * BRICK_M + 8.0f) * 256.0f, 0.0f, 65535.0f);
        return ((int64_t)(lvl + (1 << 20)) << 40) | (k << 24) | (int64_t)((tick++) & 0xFFFFFF);
    };
    for (int i = 0; i < (int)NN; ++i) {
        if (!land[(size_t)i]) {
            seen[(size_t)i] = 1;
            const int gx = i % N, gz = i / N;
            bool shore = false;
            for (int k = 0; k < 8 && !shore; ++k) {
                static const int DX[8] = { 1, -1, 0, 0, 1, 1, -1, -1 }, DZ[8] = { 0, 0, 1, -1, 1, -1, 1, -1 };
                const int nx = gx + DX[k], nz = gz + DZ[k];
                shore = nx >= 0 && nz >= 0 && nx < N && nz < N && land[(size_t)(nx + N * nz)];
            }
            if (shore) {
                q.push(QE(prio(sea_top, (float)sea_top * BRICK_M), i));
            }
        }
    }
    order.reserve(NN);
    while (!q.empty()) {
        const int i = q.top().second;
        q.pop();
        const int gx = i % N, gz = i / N;
        for (int k = 0; k < 8; ++k) {
            static const int DX[8] = { 1, -1, 0, 0, 1, 1, -1, -1 }, DZ[8] = { 0, 0, 1, -1, 1, -1, 1, -1 };
            const int nx = gx + DX[k], nz = gz + DZ[k];
            if (nx < 0 || nz < 0 || nx >= N || nz >= N) {
                continue;
            }
            const int n = nx + N * nz;
            if (seen[(size_t)n]) {
                continue;
            }
            seen[(size_t)n] = 1;
            filled[(size_t)n] = std::max(h[(size_t)n], filled[(size_t)i]);
            recv[(size_t)n] = i;
            order.push_back(n);
            q.push(QE(prio(filled[(size_t)n], p.river_tilt_m > 0.0f || p.river_tie ? hf[(size_t)n] : (float)filled[(size_t)n] * BRICK_M), n));
        }
    }
    // Drainage, from the tops down (discovery order reversed: a donor was
    // found after its receiver).
    std::vector<float> acc(NN, 0.0f);
    for (int n : order) {
        acc[(size_t)n] = 1.0f;
    }
    for (auto it = order.rbegin(); it != order.rend(); ++it) {
        const int r = recv[(size_t)*it];
        if (r >= 0 && land[(size_t)r]) {
            acc[(size_t)r] += acc[(size_t)*it];
        }
    }
    const float cell_km2 = RIV_G * RIV_G * 1e-6f;
    const float min_cells = std::max(p.river_area_km2 / cell_km2, 2.0f);
    {
        // Stats (19): basins at the sea, and each river cell's cells to it.
        std::vector<int> run(NN, 0);
        for (int n : order) {
            const int r = recv[(size_t)n];
            const bool river = land[(size_t)n] && acc[(size_t)n] >= min_cells;
            if (land[(size_t)n]) {
                ++net->land_cells;
            }
            if (land[(size_t)n] && (r < 0 || !land[(size_t)r])) {
                net->max_basin_km2 = std::max(net->max_basin_km2, acc[(size_t)n] * cell_km2);
                if (river) {
                    ++net->mouths;
                    if (r >= 0 && other[(size_t)r]) {
                        ++net->border_mouths;
                    }
                }
            }
            if (river) {
                run[(size_t)n] = (r >= 0 && land[(size_t)r] ? run[(size_t)r] : 0) + 1;
                net->longest = std::max(net->longest, run[(size_t)n]);
                ++net->river_cells;
            }
        }
    }
    // A cell centre, jittered so the grid does not show.
    auto ctr = [&](int i, float &ox, float &oz) {
        const uint32_t hh = nhash(i % N + (int)std::floor(x0 / RIV_G), i / N + (int)std::floor(z0 / RIV_G), 911, seed);
        ox = cx_of(i) + RIV_G * 0.5f * ((float)(hh & 1023U) / 1023.0f - 0.5f);
        oz = cz_of(i) + RIV_G * 0.5f * ((float)((hh >> 10) & 1023U) / 1023.0f - 0.5f);
    };
    // LAKES (5b): connected cells the flood filled to one level (a
    // depression) that a river runs through become a lake: an ellipse over
    // them, its level a course under the lowest column of its rim.
    std::vector<int> lake_of(NN, -1);
    {
        std::vector<int> stack, cells;
        std::vector<uint8_t> done(NN, 0);
        for (int i = 0; i < (int)NN; ++i) {
            if (done[(size_t)i] || !land[(size_t)i] || filled[(size_t)i] <= h[(size_t)i]) {
                continue;
            }
            const int lvl = filled[(size_t)i];
            cells.clear();
            stack.assign(1, i);
            done[(size_t)i] = 1;
            float amax = 0.0f;
            while (!stack.empty()) {
                const int c = stack.back();
                stack.pop_back();
                cells.push_back(c);
                amax = std::max(amax, acc[(size_t)c]);
                const int gx = c % N, gz = c / N;
                for (int k = 0; k < 8; ++k) {
                    static const int DX[8] = { 1, -1, 0, 0, 1, 1, -1, -1 }, DZ[8] = { 0, 0, 1, -1, 1, -1, 1, -1 };
                    const int nx = gx + DX[k], nz = gz + DZ[k];
                    if (nx < 0 || nz < 0 || nx >= N || nz >= N) {
                        continue;
                    }
                    const int n = nx + N * nz;
                    if (!done[(size_t)n] && land[(size_t)n] && filled[(size_t)n] == lvl && filled[(size_t)n] > h[(size_t)n]) {
                        done[(size_t)n] = 1;
                        stack.push_back(n);
                    }
                }
            }
            if ((int)cells.size() < 2 || amax < min_cells || !p.lakes) {
                continue;
            }
            float mx = 0.0f, mz = 0.0f, lo_x = 1e30f, hi_x = -1e30f, lo_z = 1e30f, hi_z = -1e30f;
            for (int c : cells) {
                mx += cx_of(c);
                mz += cz_of(c);
                lo_x = std::min(lo_x, cx_of(c));
                hi_x = std::max(hi_x, cx_of(c));
                lo_z = std::min(lo_z, cz_of(c));
                hi_z = std::max(hi_z, cz_of(c));
            }
            // A real hollow (2 courses deep or more), roughly round (its
            // middle one of its cells), sized by its AREA: a long flat
            // filled run's bounding box was most of a valley.
            int deepest = lvl;
            for (int c : cells) {
                deepest = std::min(deepest, h[(size_t)c]);
            }
            RLake L;
            L.cx = mx / (float)cells.size();
            L.cz = mz / (float)cells.size();
            const int mid_gx = (int)std::floor((L.cx - x0) / RIV_G), mid_gz = (int)std::floor((L.cz - z0) / RIV_G);
            const int mid = mid_gx + N * mid_gz;
            if (lvl - deepest < 2 || mid_gx < 0 || mid_gz < 0 || mid_gx >= N || mid_gz >= N
                    || filled[(size_t)mid] != lvl || filled[(size_t)mid] <= h[(size_t)mid]) {
                continue;
            }
            const float req = std::min(std::sqrt((float)cells.size() / 3.14159f) * RIV_G * 0.8f, 260.0f);
            const float wx_ = hi_x - lo_x + RIV_G, wz_ = hi_z - lo_z + RIV_G;
            const float asp = clampf(std::sqrt(wx_ / wz_), 0.6f, 1.6f);
            L.rx = std::max(req * asp, RIV_G * 0.35f);
            L.rz = std::max(req / asp, RIV_G * 0.35f);
            // The rim: every column the ellipse's edge passes (a stud apart).
            int rim = INT_MAX;
            const int steps = (int)std::ceil(6.2831853f * std::max(L.rx, L.rz) / STUD_M);
            for (int k = 0; k < steps; ++k) {
                const float a = 6.2831853f * (float)k / (float)steps;
                const BColumn b = column_base(p, seed, (int)std::floor((L.cx + L.rx * std::cos(a)) / STUD_M),
                        (int)std::floor((L.cz + L.rz * std::sin(a)) / STUD_M));
                rim = std::min(rim, b.basin ? sea_top : b.sb);
            }
            L.level = rim - 1;
            if (L.level <= sea_top) {
                continue;   // its rim is at the sea: no lake over it
            }
            if (p.design != nullptr && p.design->dry(L.cx, L.cz)) {
                continue;   // the player wants no water here
            }
            const int id = (int)net->lakes.size();
            net->lakes.push_back(L);
            for (int c : cells) {
                lake_of[(size_t)c] = id;
            }
            const float reach = std::max(L.rx, L.rz);
            for (int bz = (int)std::floor((L.cz - reach) / RIV_BUCKET); bz <= (int)std::floor((L.cz + reach) / RIV_BUCKET); ++bz) {
                for (int bx = (int)std::floor((L.cx - reach) / RIV_BUCKET); bx <= (int)std::floor((L.cx + reach) / RIV_BUCKET); ++bx) {
                    net->lbuckets[rkey(bx, bz)].push_back((uint32_t)id);
                }
            }
        }
    }
    std::vector<int> lev(NN, INT_MIN), mouth(NN, 0);
    std::vector<uint8_t> fall(NN, 0);
    const float fall_b = p.river_fall_m / BRICK_M;
    // STREAMS (6): the drainage under a river's down to `stream_area_km2`.
    const float smin = p.streams ? std::min(std::max(p.stream_area_km2 / cell_km2, 1.5f), min_cells) : min_cells;
    for (int c : order) {
        if (acc[(size_t)c] < smin) {
            continue;
        }
        const bool stream = acc[(size_t)c] < min_cells;
        const int r = recv[(size_t)c];
        const bool out = r < 0 || !land[(size_t)r];
        const int base = out ? sea_top : lev[(size_t)r];
        if (base == INT_MIN) {
            continue;   // its receiver is no river (cannot happen: drainage only grows downstream)
        }
        mouth[(size_t)c] = out ? 0 : mouth[(size_t)r] + 1;
        const bool diag = r >= 0 && (r % N) != (c % N) && (r / N) != (c / N);
        const float rise = p.river_gradient * RIV_G * (diag ? 1.414f : 1.0f) / BRICK_M;
        const int target = h[(size_t)c] - 1;
        int lv;
        if (lake_of[(size_t)c] >= 0) {
            lv = std::max(net->lakes[(size_t)lake_of[(size_t)c]].level, base);   // through its lake
        } else if (target <= base) {
            lv = base;   // ground under the level: banks hold it
        } else if (stream) {
            lv = target;   // a stream runs down with its ground: cascades, no big falls
        } else if ((float)(target - base) > rise + fall_b) {
            lv = target;   // a waterfall between here and downstream
            fall[(size_t)c] = 1;
        } else {
            lv = std::min(target, base + (int)std::floor(rise));
        }
        lev[(size_t)c] = lv;
        RSeg s;
        ctr(c, s.ax, s.az);
        if (r >= 0) {
            ctr(r, s.bx, s.bz);
        } else {
            s.bx = s.ax;
            s.bz = s.az;
        }
        s.la = lv;
        s.lb = base;
        s.stream = stream;
        if (stream) {
            // Width and gully grow with the drainage, up to a river's start.
            const float k = clampf(std::sqrt((acc[(size_t)c] - smin) / std::max(min_cells - smin, 1.0f)), 0.0f, 1.0f);
            s.hw = lerpf(p.stream_width_m, p.river_width_m, k) * 0.5f;
            s.depth = 1;
            s.bank = std::min(p.river_bank_m, 1.0f);
            s.valley = p.stream_valley_m * (0.4f + 0.6f * k);
        } else {
            const float share = std::sqrt(acc[(size_t)c] / min_cells);
            const float w = clampf(p.river_width_m * share, p.river_width_m, std::max(p.river_width_max_m, p.river_width_m));
            // Estuaries: wider over the last few cells to the sea.
            s.hw = w * 0.5f * (1.0f + 0.9f * std::max(0.0f, 1.0f - (float)mouth[(size_t)c] / 3.0f));
            s.depth = std::max(1, (int)std::lround(p.river_depth_m * std::sqrt(w / std::max(p.river_width_max_m, 1.0f)) / BRICK_M));
            s.bank = p.river_bank_m;
            s.valley = p.river_valley_m;
        }
        s.reach = s.hw + s.bank + s.valley;
        s.fall = fall[(size_t)c] != 0;
        if (p.design != nullptr && p.design->any_dry) {
            // Asked all along it: a stretch is some 60 m, and by its middle alone a
            // small circle missed the river that ran through it.
            bool gone = false;
            for (int e = 0; e < 7 && !gone; ++e) {
                const float t = (float)e / 6.0f;
                // Back through the meanders, to ask the place it shows at.
                const float wx = s.ax + (s.bx - s.ax) * t, wz = s.az + (s.bz - s.az) * t;
                float qx = wx, qz = wz;
                for (int k = 0; k < 3; ++k) {
                    float ux, uz;
                    river_warp(p, seed, qx, qz, ux, uz);
                    qx += wx - ux;
                    qz += wz - uz;
                }
                gone = p.design->dry(qx, qz);
            }
            if (gone) {
                continue;
            }
        }
        river_put(*net, s);
    }
    return net;
}

static std::shared_ptr<const RNet> river_build(const GenParams &p, uint32_t seed, int ccx, int ccz) {
    std::shared_ptr<RNet> net = river_build_own(p, seed, ccx, ccz);
    if (p.design != nullptr && !p.design->rivers.empty()) {
        river_drawn(p, seed, ccx, ccz, *net);
    }
    return net;
}

// --- First-ask costs on the main thread (TerrainGen2.md 19): a river
// network (~40 ms) or a rill patch (~14 ms) built, or waited for, by the
// main thread is a hitch. Counted here; warm_gen builds them on a worker
// ahead of the eye.
static std::thread::id g_gen_main_tid;
static std::atomic<bool> g_gen_main_set{false};
static std::atomic<int64_t> g_gs[8];   // river builds, us, waits, us; rill builds, us, waits, us

void gen_mark_main_thread() {
    g_gen_main_tid = std::this_thread::get_id();
    g_gen_main_set = true;
}

static inline bool gen_on_main() {
    return g_gen_main_set && std::this_thread::get_id() == g_gen_main_tid;
}

static inline int64_t gen_us() {
    return std::chrono::duration_cast<std::chrono::microseconds>(
            std::chrono::steady_clock::now().time_since_epoch()).count();
}

// Where the main thread's builds came from: the script's frames (a
// tally, main thread only, so no lock).
// (Made on first use: a global Variant would be built when the DLL loads,
// before Godot's interface is there, and the load fails.)
static godot::Dictionary &gen_where() {
    static godot::Dictionary *d = new godot::Dictionary();
    return *d;
}

static void gen_note_where(const char *what) {
    using namespace godot;
    TypedArray<Ref<ScriptBacktrace>> bts = Engine::get_singleton()->capture_script_backtraces(false);
    String key = String(what);
    for (int i = 0; i < bts.size(); ++i) {
        Ref<ScriptBacktrace> bt = bts[i];
        if (bt.is_null()) {
            continue;
        }
        for (int f = 0; f < std::min(bt->get_frame_count(), 4); ++f) {
            key += String(" < ") + bt->get_frame_file(f).get_file() + ":" + String::num_int64(bt->get_frame_line(f))
                    + " " + bt->get_frame_function(f);
        }
    }
    gen_where()[key] = (int64_t)gen_where().get(key, 0) + 1;
}

godot::Dictionary gen_stalls_where() {
    return gen_where().duplicate();
}

void gen_stalls(int64_t out[8]) {
    for (int i = 0; i < 8; ++i) {
        out[i] = g_gs[i].load();
    }
}

void gen_stalls_reset() {
    for (int i = 0; i < 8; ++i) {
        g_gs[i] = 0;
    }
    gen_where().clear();
}

/// The network of continent cell (ccx, ccz): kept, or built by this thread
/// (another asking meanwhile waits for it).
static std::shared_ptr<const RNet> river_net(const GenParams &p, uint32_t seed, int ccx, int ccz) {
    RLast &l = t_rlast;
    if (l.cx == ccx && l.cz == ccz && l.seed == seed && l.sig == p.sky_sig && l.net) {
        return l.net;
    }
    const int64_t k = rkey(ccx, ccz) ^ ((int64_t)p.sky_sig * 0x9E3779B97F4A7C15LL);
    std::shared_ptr<const RNet> net;
    {
        std::unique_lock<std::mutex> lk(g_rmx);
        if (g_rseed != seed) {
            g_rnets.clear();
            g_rseed = seed;
        }
        if (g_rnets.size() > 32) {
            // The least used ready ones go (the map's copies, old params).
            uint64_t cut = UINT64_MAX;
            for (const auto &e : g_rnets) {
                if (e.second.ready) {
                    cut = std::min(cut, e.second.used);
                }
            }
            for (auto e = g_rnets.begin(); e != g_rnets.end();) {
                e = e->second.ready && e->second.used <= cut + 8 ? g_rnets.erase(e) : std::next(e);
            }
        }
        auto it = g_rnets.find(k);
        if (it == g_rnets.end()) {
            g_rnets[k] = REntry();   // this thread builds it
        } else {
            const bool mw = !it->second.ready && gen_on_main();
            const int64_t w0 = mw ? gen_us() : 0;
            g_rcv.wait(lk, [&] {
                auto jt = g_rnets.find(k);
                return jt == g_rnets.end() || jt->second.ready;
            });
            if (mw) {
                g_gs[2] += 1;
                g_gs[3] += gen_us() - w0;
            }
            auto jt = g_rnets.find(k);
            if (jt != g_rnets.end()) {
                net = jt->second.net;
                jt->second.used = ++g_rclock;
            }
        }
    }
    if (!net) {
        const bool m = gen_on_main();
        const int64_t b0 = m ? gen_us() : 0;
        net = river_build(p, seed, ccx, ccz);
        if (m) {
            gen_note_where("river net");
            g_gs[0] += 1;
            g_gs[1] += gen_us() - b0;
        }
        std::lock_guard<std::mutex> lk(g_rmx);
        if (g_rseed == seed) {
            REntry &e = g_rnets[k];
            e.ready = true;
            e.used = ++g_rclock;
            e.net = net;
        }
        g_rcv.notify_all();
    }
    l.cx = ccx;
    l.cz = ccz;
    l.seed = seed;
    l.sig = p.sky_sig;
    l.net = net;
    return net;
}

namespace {
/// What the nearest river segments say about one column.
struct RHit {
    bool any = false;        ///< some segment reaches it
    bool channel = false;
    bool bank = false;       ///< in a channel or on its banks
    int water = INT_MIN;     ///< the channel's top water course
    int sb = INT_MAX;        ///< the ground the river leaves
    float near = 1e9f;       ///< metres past the channel's edge (0 inside)
    bool lake = false;       ///< in a network lake's ellipse: its water is `water`
    int edge = INT_MIN;      ///< on a bank: the water's top course beside it (17.2)
    bool stream = false;     ///< in a stream's channel or banks, no river's (17.2)
    bool flood = false;      ///< ground under a river's level beside it: flooded (a marsh)
    float lake_r2 = 0.0f;    ///< how far out in it, 0 middle .. 1 edge (squared)
};
}

static RHit river_hit(const GenParams &p, uint32_t seed, float fx, float fz, int ccx, int ccz, int g) {
    RHit o;
    if (!rivers_on(p) || t_no_rivers) {
        return o;
    }
    const std::shared_ptr<const RNet> net = river_net(p, seed, ccx, ccz);
    if (net->segs.empty()) {
        return o;
    }
    // A network lake first: a bowl under its level, the rim holds it.
    auto lt = net->lbuckets.find(bkey(fx, fz));
    if (lt != net->lbuckets.end()) {
        for (uint32_t id : lt->second) {
            const RLake &L = net->lakes[id];
            const float ux = (fx - L.cx) / L.rx, uz = (fz - L.cz) / L.rz;
            const float r2 = ux * ux + uz * uz;
            if (r2 < 1.0f) {
                o.any = true;
                o.lake = true;
                o.channel = true;
                o.bank = true;
                o.water = L.level;
                o.lake_r2 = r2;
                o.near = 0.0f;
                o.sb = L.level - (1 + (int)std::lround(3.0f * (1.0f - r2)));
                return o;
            }
        }
    }
    // Meanders: the column's point wanders, so a straight segment bends.
    const float ms = RIV_G * 1.6f, ma = p.river_meander * RIV_G * 0.35f;
    const float wx = fx + ma * pfbm2(fx / ms, fz / ms, seed + 2101U, 2);
    const float wz = fz + ma * pfbm2(fx / ms + 7.3f, fz / ms - 3.1f, seed + 2111U, 2);
    auto it = net->buckets.find(bkey(wx, wz));
    if (it == net->buckets.end()) {
        return o;
    }
    int ch_sb = INT_MAX, sb = INT_MAX;
    bool rch = false, sst = false;
    float fk = -2.0f;   // the flood edge's noise at this column, once asked
    for (uint32_t id : it->second) {
        const RSeg &s = net->segs[id];
        const float ex = s.bx - s.ax, ez = s.bz - s.az;
        const float len2 = ex * ex + ez * ez;
        float t = len2 > 1e-6f ? ((wx - s.ax) * ex + (wz - s.az) * ez) / len2 : 0.0f;
        t = clampf(t, 0.0f, 1.0f);
        const float dx = wx - (s.ax + ex * t), dz = wz - (s.az + ez * t);
        const float d = std::sqrt(dx * dx + dz * dz);
        const float rb = s.reach + (s.stream ? 0.0f : RIV_FLOOD_EXTRA);
        if (d >= rb) {
            continue;
        }
        const int L = s.fall ? (t < 0.5f ? s.la : s.lb) : (int)std::lround(lerpf((float)s.la, (float)s.lb, t));
        if (d >= s.reach && g < INT_MAX / 4 && g > L) {
            continue;   // past the reach only a flood reaches, over ground under it
        }
        o.any = true;
        o.near = std::min(o.near, std::max(0.0f, d - s.hw));
        if (s.stream && g < INT_MAX / 4) {
            // A stream's water never stands over its own column's ground:
            // where the channel crosses a side slope it runs lower, and
            // beside it nothing is flooded or raised (it may spill a little,
            // as a brook does).
            const int Ls = std::min(L, g - 1);
            if (Ls < fbrick(p.sea_m) - 1) {
                continue;   // at the sea line: the sea's water, not the stream's
            }
            if (d < s.hw) {
                o.channel = true;
                o.water = std::max(o.water, Ls);
                ch_sb = std::min(ch_sb, Ls - s.depth);
                sst = true;
            } else if (d < s.hw + s.bank) {
                o.bank = true;
                sst = true;
                o.edge = std::max(o.edge, Ls);
                sb = std::min(sb, std::min(g, Ls + 1));
            } else if (g > Ls + 1) {
                const float k = (d - s.hw - s.bank) / std::max(s.valley, 0.01f);   // a V: a gully
                sb = std::min(sb, Ls + 1 + (int)std::lround((float)(g - Ls - 1) * clampf(k, 0.0f, 1.0f)));
            } else {
                sb = std::min(sb, g);
            }
            continue;
        }
        if (d < s.hw) {
            o.channel = true;
            o.water = std::max(o.water, L);
            ch_sb = std::min(ch_sb, L - s.depth);
            rch = true;
        } else if (g <= L) {
            // Ground under the water beside the channel (a dip it crosses):
            // flooded at the river's level, its own ground kept -- a marsh,
            // not a levee standing over the land like an aqueduct.
            // Its EDGE (19): a wobbling line between the banks' edge and
            // RIV_FLOOD_EXTRA past the reach, not the segment's straight
            // reach. Past it, ground within a course of the water is a dry
            // shore a course over it; deeper ground stays dry (the water
            // spills there, as at the reach before, along a wobbly line).
            if (fk < -1.0f) {
                fk = clampf(0.5f + 0.9f * pfbm2(fx / 16.0f, fz / 16.0f, seed + 2131U, 2), 0.0f, 1.0f);
            }
            const float inner = s.hw + s.bank;
            if (d < inner + (rb - inner) * (0.3f + 0.65f * fk)) {
                o.channel = true;
                o.flood = true;
                rch = true;
                o.water = std::max(o.water, L);
                ch_sb = std::min(ch_sb, std::min(g, L - 1));
            } else if (g >= L - 1) {
                sb = std::min(sb, L + 1);   // the shore: dry, a course over the water
            } else {
                sb = std::min(sb, g);
            }
        } else if (d < s.hw + s.bank) {
            o.bank = true;
            rch = true;
            o.edge = std::max(o.edge, L);
            sb = std::min(sb, L + 1);   // cut down to a course over the water
            const float k = smoothstep(s.hw + s.bank, s.reach, d);
            sb = std::min(sb, L + 1 + (int)std::lround((float)(g - L - 1) * k));
        } else {
            sb = std::min(sb, g);
        }
    }
    o.bank = o.bank || o.channel;
    o.sb = o.channel ? ch_sb : sb;
    o.stream = sst && !rch;
    return o;
}

/// The column's rivers (smooth_column): the channel, banks and valley cut.
static void river_column(const GenParams &p, uint32_t seed, int x, int z, BColumn &col) {
    if (col.basin || col.lake) {
        return;
    }
    const RHit r = river_hit(p, seed, (float)x * STUD_M, (float)z * STUD_M, col.cont_cx, col.cont_cz, col.sb);
    if (!r.any || r.sb == INT_MAX) {
        return;
    }
    col.sb = r.sb;
    col.sb_raw = r.sb;
    if (r.near < p.river_bank_m + p.river_valley_m * 0.6f) {
        col.amp = 0;   // no overhang band leaning over a river
    }
    const int own_top = col.top;
    col.pond = r.lake;
    if (r.bank) {
        // The channel and its banks: whole bricks held to the water by the
        // jagged surface (surf_brick, TerrainGen2.md 17.2).
        col.lake = true;
        // (A stream's stay as the noise has them: a course deep and a brick
        // or two wide, its water a course over each column's own ground --
        // whole bricks either dried it down a slope or spilt it.)
        col.chan = !r.stream;
        col.chan_w = r.water != INT_MIN ? r.water : r.edge;
        col.river = r.water;
        col.biome = B_RIVER;
        const BiomeDef &b = p.biomes[(size_t)B_RIVER];
        col.top = r.channel ? (r.lake ? MAT_SAND : b.top) : MAT_GRAVEL;
        if (r.flood && !r.lake) {
            col.top = own_top;   // the flooded ground keeps its own top: a marsh
        }
        col.under = b.under;
        col.under_d = b.under_depth;
        col.under2 = b.under2;
        col.under2_d = b.under2_depth;
        col.snow = false;
        col.amp = 0;
    }
    col.bound_p = (col.sb + col.amp + 1) * PLATES_PER_CELL - 1;
    const float deepest = std::max(p.caves ? p.cave_max_depth_m : 0.0f, p.ravines ? p.ravine_depth_m : 0.0f);
    col.low_p = (col.sb - col.amp - fbrick(deepest) - 2) * PLATES_PER_CELL;
}

bool river_near(const GenParams &p, uint32_t seed, int x, int z, float extra_m, int *water) {
    if (!rivers_on(p) || t_no_rivers) {
        return false;
    }
    const float fx = (float)x * STUD_M, fz = (float)z * STUD_M;
    int ox = 0, oz = 0;
    if (continent_value(p, seed, fx, fz, &ox, &oz) < p.shore_pt) {
        return false;
    }
    const std::shared_ptr<const RNet> net = river_net(p, seed, ox, oz);
    auto lt = net->lbuckets.find(bkey(fx, fz));
    if (lt != net->lbuckets.end()) {
        for (uint32_t id : lt->second) {
            const RLake &L = net->lakes[id];
            const float ux = (fx - L.cx) / (L.rx + extra_m), uz = (fz - L.cz) / (L.rz + extra_m);
            if (ux * ux + uz * uz < 1.0f) {
                if (water != nullptr) {
                    *water = L.level;
                }
                return true;
            }
        }
    }
    const float ms = RIV_G * 1.6f, ma = p.river_meander * RIV_G * 0.35f;
    const float wx = fx + ma * pfbm2(fx / ms, fz / ms, seed + 2101U, 2);
    const float wz = fz + ma * pfbm2(fx / ms + 7.3f, fz / ms - 3.1f, seed + 2111U, 2);
    auto it = net->buckets.find(bkey(wx, wz));
    if (it == net->buckets.end()) {
        return false;
    }
    bool hit = false;
    for (uint32_t id : it->second) {
        const RSeg &s = net->segs[id];
        const float ex = s.bx - s.ax, ez = s.bz - s.az;
        const float len2 = ex * ex + ez * ez;
        const float t = len2 > 1e-6f ? clampf(((wx - s.ax) * ex + (wz - s.az) * ez) / len2, 0.0f, 1.0f) : 0.0f;
        const float dx = wx - (s.ax + ex * t), dz = wz - (s.az + ez * t);
        const float r = s.hw + std::min(extra_m, s.reach - s.hw);
        if (dx * dx + dz * dz < r * r) {
            if (water == nullptr) {
                return true;
            }
            // The level where the segment passes (a fall's: the lower), the
            // highest of the segments that reach (a join).
            const int L = s.fall ? (t < 0.5f ? s.la : s.lb) : (int)std::lround(lerpf((float)s.la, (float)s.lb, t));
            *water = hit ? std::max(*water, L) : L;
            hit = true;
        }
    }
    return hit;
}

static int rill_info(const GenParams &p, uint32_t seed, int x, int z);
constexpr int RILL_NEAR = 4;   ///< rill_info's bit: within RILL_RING of a cut

int river_level_at(const GenParams &p, uint32_t seed, int x, int z) {
    // A rill's water (6b, 17): the column's own answer, which the whole
    // bricks the rill takes decide (biome_ground), so in its whole ring.
    // (Never asked from inside the column path: BrickFluid and probes.)
    if (p.rills && (rill_info(p, seed, x, z) & RILL_NEAR) != 0) {
        return biome_column(p, seed, x, z).river;
    }
    if (!rivers_on(p)) {
        return INT_MIN;
    }
    // Cheap first: no channel near, no river (the water asks every column).
    const float fx = (float)x * STUD_M, fz = (float)z * STUD_M;
    int ox = 0, oz = 0;
    // (Any segment in reach: a flooded dip beside a channel is water too,
    // and only the column's ground says which.)
    if (continent_value(p, seed, fx, fz, &ox, &oz) < p.shore_pt
            || !river_hit(p, seed, fx, fz, ox, oz, INT_MAX / 2).any) {
        return INT_MIN;
    }
    // Then the column's own answer (a lake's bowl or a basin takes none).
    const BColumn c = smooth_column(p, seed, x, z);
    if (c.chan && surf_fn() != nullptr) {
        // Whole bricks moved its top (17.2): a bed filled to the water's top
        // is dry, a bank whose brick the water took is wet.
        return biome_column(p, seed, x, z).river;
    }
    return c.river;
}

// --- lakes above the sea (Docs/MineWater.md 14.8) -----------------------------
//
// One region in LAKE_REGION studs may hold a lake: at the lowest of nine
// hashed points in it, an ellipse 18-47 studs a radius. Its level is a brick
// under the lowest column of its rim (the inside columns touching the
// outside), worked out from the columns as generated WITHOUT lakes; inside
// the rim the ground is cut to a sand bowl 1-4 bricks under the level, so
// every lake has water, and the rim, untouched, holds it in.

namespace {
struct LakeR {
    bool on = false;
    int cx = 0, cz = 0, rx = 1, rz = 1, level = 0;
};
std::mutex g_lake_mx;
std::unordered_map<int64_t, LakeR> g_lakes;
uint32_t g_lake_seed = 0;
int g_lake_gen = -1;

inline bool in_ell(int dx, int dz, int rx, int rz) {
    return (int64_t)dx * dx * rz * rz + (int64_t)dz * dz * rx * rx <= (int64_t)rx * rx * rz * rz;
}
inline bool lake_inner(int dx, int dz, int rx, int rz) {
    return in_ell(dx, dz, rx, rz) && in_ell(dx + 1, dz, rx, rz) && in_ell(dx - 1, dz, rx, rz)
            && in_ell(dx, dz + 1, rx, rz) && in_ell(dx, dz - 1, rx, rz);
}
inline uint32_t lmix(uint32_t h) {
    h ^= h >> 16; h *= 0x7feb352dU; h ^= h >> 15; h *= 0x846ca68bU; h ^= h >> 16;
    return h;
}

LakeR lake_region(const GenParams &p, uint32_t seed, int rx, int rz) {
    // By the params' mark too: the map preview's lakes were kept as the live
    // world's (same seed, other settings).
    const int64_t key = (((int64_t)(rx & 0xFFFFFFF) << 28) | (int64_t)(rz & 0xFFFFFFF))
            ^ ((int64_t)p.sky_sig * 0x9E3779B97F4A7C15LL);
    {
        std::lock_guard<std::mutex> lk(g_lake_mx);
        if (g_lake_seed != seed || g_lake_gen != g_params_gen || g_lakes.size() > 60000) {
            g_lakes.clear();
            g_lake_seed = seed;
            g_lake_gen = g_params_gen;
        }
        auto it = g_lakes.find(key);
        if (it != g_lakes.end()) return it->second;
    }
    LakeR L;
    const uint32_t h = lmix((uint32_t)rx * 0x27D4EB2FU ^ (uint32_t)rz * 0x165667B1U ^ seed ^ 0x1A4Eu);
    if (p.lakes && (double)h < (double)p.lake_chance * 4294967296.0) {
        int best = INT_MAX;
        for (int i = 0; i < 9; ++i) {
            const uint32_t hi = lmix(h + (uint32_t)i * 0x9E3779B9U);
            const int px = rx * LAKE_REGION + 64 + (int)(hi % (uint32_t)(LAKE_REGION - 128));
            const int pz = rz * LAKE_REGION + 64 + (int)((hi >> 11) % (uint32_t)(LAKE_REGION - 128));
            const int sb = column_base(p, seed, px, pz).sb;
            if (sb < best) { best = sb; L.cx = px; L.cz = pz; }
        }
        L.rx = 18 + (int)(h % 30u);
        L.rz = 18 + (int)((h >> 7) % 30u);
        int rim = INT_MAX;
        for (int dz = -L.rz; dz <= L.rz; ++dz) {
            for (int dx = -L.rx; dx <= L.rx; ++dx) {
                if (!in_ell(dx, dz, L.rx, L.rz) || lake_inner(dx, dz, L.rx, L.rz)) continue;
                rim = std::min(rim, column_base(p, seed, L.cx + dx, L.cz + dz).sb);
            }
        }
        L.level = rim - 1;
        L.on = rim != INT_MAX && L.level > fbrick(p.sea_m) + 1
                && !(p.design != nullptr && p.design->dry((float)L.cx * STUD_M, (float)L.cz * STUD_M));
    }
    std::lock_guard<std::mutex> lk(g_lake_mx);
    g_lakes[key] = L;
    return L;
}
} // namespace

int lake_level_at(const GenParams &p, uint32_t seed, int x, int z, int *bed) {
    if (!p.lakes) return INT_MIN;
    const LakeR L = lake_region(p, seed, fdiv(x, LAKE_REGION), fdiv(z, LAKE_REGION));
    const int dx = x - L.cx, dz = z - L.cz;
    if (!L.on || !lake_inner(dx, dz, L.rx, L.rz)) return INT_MIN;
    if (bed != nullptr) {
        const double r2 = (double)dx * dx / ((double)L.rx * L.rx) + (double)dz * dz / ((double)L.rz * L.rz);
        *bed = L.level - (1 + (int)std::lround(3.0 * (1.0 - std::min(1.0, r2))));
    }
    return L.level;
}

/// The column as the noise makes it, lakes cut, before the jagged surface.
// --- rills (Docs/TerrainGen2.md 6b) -------------------------------------------
//
// The user's idea (2026-12-12): see where water would run down a hill, cut
// the bricks under it, and have the water there when the ground loads. Done
// in the generator, once a PATCH (RILL_P studs square, with RILL_M of margin
// so a neighbour patch sees the same slopes): the ground as the rivers and
// streams left it, on a RILL_G-stud grid; each cell drains to its steepest
// lower neighbour; the drainage is counted down the slopes; where it passes
// `rill_cells` cells on a slope of a course or more a cell, the line to the
// next cell is cut 1 course deep (2 where four times as much drains), 1-2
// studs wide, with water in it at the ground's old top less the cut's
// second course: a rill, there when the section loads. Only near the
// player matters (a cut 1-2 bricks wide is not seen from far), but it is
// pure in (x, z) all the same: the far tier just never shows it.
//
// WHOLE BRICKS (section 17, 2026-12-15): the patch's cut is only where the
// rill runs. smooth_column marks it (BColumn::rill_d, rill_near) and keeps
// the noise's top; the brick-jagged surface (biome_ground, surf_brick) then
// takes every pattern brick with a cell over a rill column's bed whole, and
// the columns that brick covers drop with it: the rill is whole bricks wide.
// Its bed and water are decided there too. smooth_top so never sees a rill,
// and the pattern's depth bands (which ask it) cannot depend on one.
//
// LOCKS (a deadlock, 2026-12-13): a patch is built by the first thread that
// asks; others wait for it. So nothing a patch build runs may wait on
// anything that waits on a patch: rill_build asks smooth_column only, with
// t_no_rills set (no patch in a patch), and smooth_column and everything
// under it never call the surface hook or biome_column. The hook's own
// reads (PatternView -> smooth_top) run under NoRills: they never touch a
// patch. biome_ground (hook, then patches through smooth_column) is outside.

namespace {
constexpr int RILL_P = 256;   ///< a patch, studs
constexpr int RILL_M = 96;    ///< its margin, studs
constexpr int RILL_G = 4;     ///< its grid, studs
/// How far from a cut a pattern brick touching it may reach (the longest
/// brick is 6 studs): columns in this ring have no overhang band.
constexpr int RILL_RING = 5;
struct RillPatch {
    /// RILL_P x RILL_P: bits 0-1 the cut's depth (courses, 0 none), bit 2
    /// (RILL_NEAR) within RILL_RING studs of a cut.
    std::vector<uint8_t> d;
};
struct RLEntry {
    bool ready = false;
    uint64_t used = 0;
    std::shared_ptr<const RillPatch> pt;
};
std::mutex g_rlmx;
std::condition_variable g_rlcv;
std::unordered_map<int64_t, RLEntry> g_rills;
uint32_t g_rlseed = 0;
uint64_t g_rlclock = 0;
/// A patch's own samples ask the ground without rills (no patch in a patch).
thread_local bool t_no_rills = false;
struct RLLast {
    int px = INT_MIN, pz = 0;
    uint32_t seed = 0, sig = 0;
    std::shared_ptr<const RillPatch> pt;
};
thread_local RLLast t_rllast;
} // namespace

static std::shared_ptr<const RillPatch> rill_build(const GenParams &p, uint32_t seed, int px, int pz) {
    auto pt = std::make_shared<RillPatch>();
    pt->d.assign((size_t)RILL_P * RILL_P, 0);
    constexpr int N = (RILL_P + 2 * RILL_M) / RILL_G;
    const int ox = px * RILL_P - RILL_M, oz = pz * RILL_P - RILL_M;
    std::vector<int> h((size_t)N * N, INT_MIN);
    std::vector<uint8_t> ok((size_t)N * N, 0);
    // Cell centres jittered a stud or so: a grid's 45-degree lines do not show.
    std::vector<float> jx((size_t)N * N), jz((size_t)N * N);
    const bool was = t_no_rills;
    t_no_rills = true;
    for (int gz = 0; gz < N; ++gz) {
        for (int gx = 0; gx < N; ++gx) {
            const size_t i = (size_t)gx + (size_t)N * gz;
            const int cx = ox + gx * RILL_G, cz = oz + gz * RILL_G;
            const uint32_t hh = nhash(cx, cz, 515, seed);
            jx[i] = (float)cx + 2.0f + 1.6f * ((float)(hh & 255U) / 255.0f - 0.5f);
            jz[i] = (float)cz + 2.0f + 1.6f * ((float)((hh >> 8) & 255U) / 255.0f - 0.5f);
            const BColumn c = smooth_column(p, seed, (int)std::floor(jx[i]), (int)std::floor(jz[i]));
            h[i] = c.sb;
            ok[i] = !c.basin && !c.lake && c.river == INT_MIN ? 1 : 0;
        }
    }
    t_no_rills = was;
    // Routed as the rivers are (a priority flood from the patch's edge and
    // its water): brick-stepped ground is full of flats and pits, and a
    // steepest-lower-neighbour rule let the drainage die on every terrace.
    static const int DX[8] = { 1, -1, 0, 0, 1, 1, -1, -1 }, DZ[8] = { 0, 0, 1, -1, 1, -1, 1, -1 };
    std::vector<int> recv((size_t)N * N, -1), order;
    std::vector<uint8_t> seen((size_t)N * N, 0);
    {
        using QE = std::pair<int64_t, int>;
        std::priority_queue<QE, std::vector<QE>, std::greater<QE>> q;
        int64_t tick = 0;
        auto prio = [&](int lvl) { return ((int64_t)(lvl + (1 << 20)) << 32) | (int64_t)(tick++); };
        for (int gz = 0; gz < N; ++gz) {
            for (int gx = 0; gx < N; ++gx) {
                const size_t i = (size_t)gx + (size_t)N * gz;
                if (gx == 0 || gz == 0 || gx == N - 1 || gz == N - 1 || !ok[i]) {
                    seen[i] = 1;
                    q.push(QE(prio(h[i]), (int)i));
                }
            }
        }
        std::vector<int> filled(h);
        order.reserve((size_t)N * N);
        while (!q.empty()) {
            const int i = q.top().second;
            q.pop();
            const int gx = i % N, gz = i / N;
            for (int k = 0; k < 8; ++k) {
                const int nx = gx + DX[k], nz = gz + DZ[k];
                if (nx < 0 || nz < 0 || nx >= N || nz >= N) {
                    continue;
                }
                const size_t n = (size_t)nx + (size_t)N * nz;
                if (seen[n]) {
                    continue;
                }
                seen[n] = 1;
                filled[n] = std::max(h[n], filled[(size_t)i]);
                recv[n] = i;
                order.push_back((int)n);
                q.push(QE(prio(filled[n]), (int)n));
            }
        }
    }
    std::vector<float> acc((size_t)N * N, 1.0f);
    for (auto it = order.rbegin(); it != order.rend(); ++it) {
        const int r = recv[(size_t)*it];
        if (r >= 0) {
            acc[(size_t)r] += acc[(size_t)*it];
        }
    }
    // The cuts, drawn along each rill cell's line to its receiver.
    const float amin = (float)std::max(p.rill_cells, 2);
    const int x0 = px * RILL_P, z0 = pz * RILL_P;
    for (size_t i = 0; i < (size_t)N * N; ++i) {
        const int r = recv[i];
        if (!ok[i] || r < 0 || !ok[(size_t)r] || acc[i] < amin || h[i] - h[(size_t)r] < 1) {
            continue;
        }
        const uint8_t depth = acc[i] >= amin * 4.0f ? 2 : 1;
        const float rad = depth == 2 ? 1.05f : 0.6f;
        // The ring: any column a brick touching the cut can reach (a 3x6 at
        // most: 5 studs along, 2 across, from the cut column's middle).
        const float ring = rad + (float)RILL_RING + 0.5f;
        const float ax = jx[i], az = jz[i], bx = jx[(size_t)r], bz = jz[(size_t)r];
        const float len = std::sqrt((bx - ax) * (bx - ax) + (bz - az) * (bz - az));
        const int steps = std::max(1, (int)std::ceil(len * 2.0f));
        for (int s = 0; s <= steps; ++s) {
            const float t = (float)s / (float)steps;
            const float qx = ax + (bx - ax) * t, qz = az + (bz - az) * t;
            for (int cz = std::max((int)std::floor(qz - ring), z0); cz <= std::min((int)std::floor(qz + ring), z0 + RILL_P - 1); ++cz) {
                for (int cx = std::max((int)std::floor(qx - ring), x0); cx <= std::min((int)std::floor(qx + ring), x0 + RILL_P - 1); ++cx) {
                    const float dx = (float)cx + 0.5f - qx, dz = (float)cz + 0.5f - qz;
                    const float d2 = dx * dx + dz * dz;
                    if (d2 > ring * ring) {
                        continue;
                    }
                    uint8_t &d = pt->d[(size_t)(cx - x0) + (size_t)RILL_P * (size_t)(cz - z0)];
                    d |= (uint8_t)RILL_NEAR;
                    if (d2 <= rad * rad && (d & 3) < depth) {
                        d = (uint8_t)((d & ~3) | depth);
                    }
                }
            }
        }
    }
    return pt;
}

/// The patch holding column (x, z): kept, or built by this thread (another
/// asking meanwhile waits for it).
static std::shared_ptr<const RillPatch> rill_patch(const GenParams &p, uint32_t seed, int px, int pz) {
    RLLast &l = t_rllast;
    if (l.px == px && l.pz == pz && l.seed == seed && l.sig == p.sky_sig && l.pt) {
        return l.pt;
    }
    const int64_t k = rkey(px, pz) ^ ((int64_t)p.sky_sig * 0x9E3779B97F4A7C15LL);
    std::shared_ptr<const RillPatch> pt;
    {
        std::unique_lock<std::mutex> lk(g_rlmx);
        if (g_rlseed != seed) {
            g_rills.clear();
            g_rlseed = seed;
        }
        if (g_rills.size() > 256) {
            uint64_t cut = UINT64_MAX;
            for (const auto &e : g_rills) {
                if (e.second.ready) {
                    cut = std::min(cut, e.second.used);
                }
            }
            for (auto e = g_rills.begin(); e != g_rills.end();) {
                e = e->second.ready && e->second.used <= cut + 64 ? g_rills.erase(e) : std::next(e);
            }
        }
        auto it = g_rills.find(k);
        if (it == g_rills.end()) {
            g_rills[k] = RLEntry();
        } else {
            const bool mw = !it->second.ready && gen_on_main();
            const int64_t w0 = mw ? gen_us() : 0;
            g_rlcv.wait(lk, [&] {
                auto jt = g_rills.find(k);
                return jt == g_rills.end() || jt->second.ready;
            });
            if (mw) {
                g_gs[6] += 1;
                g_gs[7] += gen_us() - w0;
            }
            auto jt = g_rills.find(k);
            if (jt != g_rills.end()) {
                pt = jt->second.pt;
                jt->second.used = ++g_rlclock;
            }
        }
    }
    if (!pt) {
        const bool m = gen_on_main();
        const int64_t b0 = m ? gen_us() : 0;
        pt = rill_build(p, seed, px, pz);
        if (m) {
            gen_note_where("rill patch");
            g_gs[4] += 1;
            g_gs[5] += gen_us() - b0;
        }
        std::lock_guard<std::mutex> lk(g_rlmx);
        if (g_rlseed == seed) {
            RLEntry &e = g_rills[k];
            e.ready = true;
            e.used = ++g_rlclock;
            e.pt = pt;
        }
        g_rlcv.notify_all();
    }
    l.px = px;
    l.pz = pz;
    l.seed = seed;
    l.sig = p.sky_sig;
    l.pt = pt;
    return pt;
}

NoRills::NoRills() : was_(t_no_rills) { t_no_rills = true; }
NoRills::~NoRills() { t_no_rills = was_; }

/// The patch's byte at column (x, z): the cut's depth (bits 0-1) and
/// RILL_NEAR; 0 where this thread has no rills (a patch's own samples, the
/// far tier, the pattern's depth bands).
static int rill_info(const GenParams &p, uint32_t seed, int x, int z) {
    if (!p.rills || t_no_rills || t_no_rivers) {
        return 0;
    }
    const int px = fdiv(x, RILL_P), pz = fdiv(z, RILL_P);
    const std::shared_ptr<const RillPatch> pt = rill_patch(p, seed, px, pz);
    return pt->d[(size_t)(x - px * RILL_P) + (size_t)RILL_P * (size_t)(z - pz * RILL_P)];
}

godot::Dictionary river_stats(const GenParams &p, uint32_t seed, int x, int z) {
    godot::Dictionary d;
    int ox = 0, oz = 0;
    const float fx = (float)x * STUD_M, fz = (float)z * STUD_M;
    if (!rivers_on(p) || continent_value(p, seed, fx, fz, &ox, &oz) < p.shore_pt) {
        return d;
    }
    const std::shared_ptr<const RNet> net = river_net(p, seed, ox, oz);
    d["continent"] = godot::Vector2i(ox, oz);
    d["max_basin_km2"] = net->max_basin_km2;
    d["mouths"] = net->mouths;
    d["river_km"] = (float)net->river_cells * RIV_G / 1000.0f;
    d["longest_km"] = (float)net->longest * RIV_G / 1000.0f;
    d["lakes"] = (int)net->lakes.size();
    d["land_km2"] = (float)net->land_cells * RIV_G * RIV_G * 1e-6f;
    d["border_mouths"] = net->border_mouths;
    return d;
}

int warm_gen(const GenParams &p, uint32_t seed, int x, int z, int r) {
    int n = 0;
    // The lakes over the sea: a region's rim is a few hundred columns.
    if (p.lakes) {
        for (int rz = fdiv(z - r, LAKE_REGION); rz <= fdiv(z + r, LAKE_REGION); ++rz) {
            for (int rx = fdiv(x - r, LAKE_REGION); rx <= fdiv(x + r, LAKE_REGION); ++rx) {
                lake_region(p, seed, rx, rz);
                ++n;
            }
        }
    }
    if (!rivers_on(p) || t_no_rivers) {
        return n;
    }
    // The continents round (x, z): every 128 studs over the square (a
    // continent cell is kilometres; the shore's corner cases are caught).
    int last_x = INT_MIN, last_z = INT_MIN;
    for (int dz = -r; dz <= r; dz += 128) {
        for (int dx = -r; dx <= r; dx += 128) {
            int ox = 0, oz = 0;
            if (continent_value(p, seed, (float)(x + dx) * STUD_M, (float)(z + dz) * STUD_M, &ox, &oz) < p.shore_pt) {
                continue;
            }
            if (ox == last_x && oz == last_z) {
                continue;
            }
            last_x = ox;
            last_z = oz;
            river_net(p, seed, ox, oz);
            ++n;
        }
    }
    if (p.rills && !t_no_rills) {
        for (int pz = fdiv(z - r, RILL_P); pz <= fdiv(z + r, RILL_P); ++pz) {
            for (int px = fdiv(x - r, RILL_P); px <= fdiv(x + r, RILL_P); ++px) {
                rill_patch(p, seed, px, pz);
                ++n;
            }
        }
    }
    return n;
}

int rill_at(const GenParams &p, uint32_t seed, int x, int z) {
    return rill_info(p, seed, x, z) & 3;
}

int river_kind(const GenParams &p, uint32_t seed, int x, int z) {
    const BColumn c = smooth_column(p, seed, x, z);
    if (c.chan) {
        // Flooded ground beside a channel (a marsh) answers 3 (gates, probes).
        const BColumn b = column_base(p, seed, x, z);
        if (river_hit(p, seed, (float)x * STUD_M, (float)z * STUD_M, c.cont_cx, c.cont_cz, b.sb).flood) {
            return 3;
        }
        return 1;
    }
    return c.lake && c.biome == B_RIVER ? 2 : 0;
}

/// The column's rill (smooth_column, after the rivers): marked, NOT cut --
/// the noise's top stays, and biome_ground takes whole bricks (17). In the
/// ring round a cut no overhang band, so the column rule applies there.
static void rill_mark(const GenParams &p, uint32_t seed, int x, int z, BColumn &col) {
    if (col.basin || col.lake || col.river != INT_MIN) {
        return;
    }
    if (col.dsea && p.design->dug(((float)x + 0.5f) * STUD_M, ((float)col.sb + 0.5f) * BRICK_M, ((float)z + 0.5f) * STUD_M) > 0) {
        return;   // a sea cave's channel: the brook runs into it, no bed of its own across
    }
    const int b = rill_info(p, seed, x, z);
    if ((b & RILL_NEAR) == 0) {
        return;
    }
    col.rill_near = true;
    const int d = b & 3;
    if (d > 0 && col.sb - d >= fbrick(p.sea_m)) {
        col.rill_d = (uint8_t)d;
    }
    if (col.amp > 0) {
        col.amp = 0;
        col.bound_p = (col.sb + 1) * PLATES_PER_CELL - 1;
    }
}

/// A rill's bed and water with no pattern bricks to follow (the surface hook
/// off): the column cut alone, as stage 6b first did. Water a course under
/// the rim (so only a 2-course cut holds any) and a course under the ground
/// of every dry neighbour (one beside it that is no rill): on a side slope
/// the downhill side is lower, and it would pour out.
static void rill_cut_plain(const GenParams &p, uint32_t seed, int x, int z, BColumn &col) {
    const int top = col.sb;
    col.sb = top - col.rill_d;
    int water = top - 1;
    static const int NX[4] = { 1, -1, 0, 0 }, NZ[4] = { 0, 0, 1, -1 };
    for (int k = 0; k < 4; ++k) {
        const int nx = x + NX[k], nz = z + NZ[k];
        if ((rill_info(p, seed, nx, nz) & 3) != 0) {
            continue;
        }
        const BColumn n = smooth_column(p, seed, nx, nz);
        if (n.river == INT_MIN && !n.basin) {
            water = std::min(water, n.sb - 1);
        }
    }
    col.river = water > col.sb ? water : INT_MIN;
    col.top = MAT_GRAVEL;
    col.snow = false;
    col.bound_p = (col.sb + 1) * PLATES_PER_CELL - 1;
}

/// THE PLAYER'S TRAILS (Docs/WorldDesigner.md): the ground brought to the
/// trail's height on it and eased back over its shoulder, after the rivers. A
/// river it meets is a ford: a course of water over gravel. The sea and a
/// small lake's bowl are left alone (the router keeps out of them).
static void trail_column(const GenParams &p, int x, int z, BColumn &col) {
    const int gx = p.ground_grid == 2 ? (x & ~1) : x, gz = p.ground_grid == 2 ? (z & ~1) : z;
    const TrailAt t = p.design->trail(gx, gz);
    if (t.w <= 0.0f || col.basin || col.pond || (col.lake && col.biome != B_RIVER)) {
        return;
    }
    if (col.river != INT_MIN) {
        if (!t.on) {
            return;
        }
        col.sb = std::max(col.sb, col.river - 1);
        col.top = MAT_GRAVEL;
    } else {
        int sb = (int)std::lround(lerpf((float)col.sb, (float)fbrick(t.h), t.w));
        if (col.chan && col.chan_w != INT_MIN) {
            // A bank still holds its water; on the trail at its very level, a
            // step from the ford's bed (a course higher is two: no walker's).
            sb = std::max(sb, col.chan_w + (t.on ? 0 : 1));
        }
        col.sb = std::max(sb, fbrick(p.sea_m));
        if (t.on) {
            col.top = t.material > 0 ? t.material : MAT_GRAVEL;
            col.snow = false;
        }
    }
    col.sb_raw = col.sb;
    col.trail = t.on;
    if (t.on) {
        col.rill_d = 0;
    }
    col.amp = 0;
    col.bound_p = (col.sb + 1) * PLATES_PER_CELL - 1;
    const float deepest = std::max(p.caves ? p.cave_max_depth_m : 0.0f, p.ravines ? p.ravine_depth_m : 0.0f);
    col.low_p = (col.sb - fbrick(deepest) - 2) * PLATES_PER_CELL;
}

static BColumn smooth_column_raw(const GenParams &p, uint32_t seed, int x, int z) {
    BColumn col = column_base(p, seed, x, z);
    if (p.lakes) {
        int bed = 0;
        if (lake_level_at(p, seed, x, z, &bed) != INT_MIN && bed < col.sb) {
            // The lake's bowl: sand, no overhang over the water.
            col.sb = bed;
            col.sb_raw = bed;
            col.lake = true;
            col.top = MAT_SAND;
            col.under = MAT_SAND;
            col.amp = 0;
            col.snow = false;
            col.bound_p = (col.sb + 1) * PLATES_PER_CELL - 1;
            const float deepest = std::max(p.caves ? p.cave_max_depth_m : 0.0f, p.ravines ? p.ravine_depth_m : 0.0f);
            col.low_p = (col.sb - fbrick(deepest) - 2) * PLATES_PER_CELL;
        }
    }
    if (rivers_on(p)) {
        river_column(p, seed, x, z, col);
    }
    if (p.rills) {
        rill_mark(p, seed, x, z, col);
    }
    if (p.design != nullptr && !p.design->trails.empty()) {
        trail_column(p, x, z, col);
    }
    return col;
}

static BColumn smooth_column(const GenParams &p, uint32_t seed, int x, int z) {
    const uint32_t ep = gen_ep();
    ColEntry &e = col_slot(t_cols_smooth, x, z);
    if (!col_hit(e, p, seed, ep, x, z, t_no_rills)) {
        const BColumn c = smooth_column_raw(p, seed, x, z);
        e.c = c;
        e.x = x;
        e.z = z;
        e.seed = seed;
        e.epoch = ep;
        e.p = &p;
        e.no_rills = t_no_rills;
    }
    return e.c;
}

static int stone_at(const GenParams &p, const BColumn &c, uint32_t seed, int x, int yb, int z,
        const CaveBiomeDef *cb = nullptr);

// --- the brick-jagged surface (Docs/TerrainRegions.md 15) ---------------------
//
// The user's plan of 2026-12-03, the jagged caves' rule (14.9) on the top:
// where the noise's top crosses a pattern brick, the brick stands whole if
// most of its cells are under it and is left out whole if most are over it.
// Done to the column's top here, in the one function every reader of the
// generator calls (tiles, surface_plate, generated_top, the water, the
// collapse survey, solid_at), so all agree; a brick's answer is a function
// of the brick and the noise's tops alone. The column's top is the highest
// course its bricks say is ground (a few courses up and many down at most);
// everything under it is ground as before, so a brick said to be air under
// one said to be ground keeps a cell or two (a piece) rather than leave a
// hole under a brick.

namespace {
/// The noise's top a column, kept a thread (each column is read by the
/// bricks of every course round it).
struct SurfCol {
    int x = INT_MIN, z = 0;
    uint32_t seed = 0, epoch = 0;
    bool no_rills = false;   ///< made under NoRills (the far tier's threads)
    int sb = 0, amp = 0;
    bool fixed = false;   ///< a lake's bowl: the rule leaves it
    int rl = INT_MIN;     ///< a river's channel or bank: the water's top course there (17.2)
    int rd = 0;           ///< a rill's cut here (courses under sb), 0 none
    bool near = false;    ///< in a rill's ring (BColumn::rill_near)
};
/// Each brick's answer, kept a thread: 1 ground whole, -1 air whole, 0 as the
/// noise has it (it touches a fixed column), RILL_AIR taken by a rill.
constexpr int RILL_AIR = -2;
/// How far under a column's noise top a rill's bank may cave in.
constexpr int CAVE_DEPTH = 6;
struct SurfBrick {
    int x = INT_MIN, c = 0, z = 0;
    uint32_t dims = 0, seed = 0, epoch = 0;
    bool no_rills = false;
    int8_t d = 0;
    /// RILL_AIR: the water's rim of the rills it touches (a course under the
    /// lowest one's noise top), INT_MIN when one of them is 1 course deep
    /// (a dry cut).
    int w = INT_MIN;
};
/// Most of SurfThread::asked kept past a column (~2 MB a thread, and only one
/// that makes flooded or rill ground).
constexpr size_t ASKED_MAX = 32768;
/// A brick asked by another brick (SurfThread::asked).
struct SurfAsk {
    int x, c, z;
    uint32_t dims;
    bool no_rills;
    bool operator==(const SurfAsk &o) const {
        return x == o.x && c == o.c && z == o.z && dims == o.dims && no_rills == o.no_rills;
    }
};
struct SurfAskHash {
    size_t operator()(const SurfAsk &k) const {
        uint64_t h = ((uint64_t)(uint32_t)k.x << 32 | (uint32_t)k.z) * 0x9E3779B97F4A7C15ULL;
        h ^= h >> 32;
        h = (h ^ ((uint64_t)(uint32_t)k.c << 32 | k.dims)) * 0xD6E8FEB86659FD93ULL;
        return (size_t)(h ^ (h >> 32));
    }
};
struct SurfThread {
    SurfCol cols[8192];
    SurfBrick bricks[8192];
    /// The answers (d, w) of the bricks asked by other bricks. `bricks` alone
    /// lets two that share a slot push each other out, and in a flood's deep
    /// water, where each brick asks all those over it course by course, every
    /// lost answer was its whole tree again: one column took 34 s
    /// (Docs/TerrainGen2.md 27). Kept from column to column (the next one asks
    /// mostly the same), for one seed and epoch; emptied between two outermost
    /// surf_bricks when over ASKED_MAX.
    std::unordered_map<SurfAsk, std::pair<int8_t, int>, SurfAskHash> asked;
    uint32_t asked_seed = 0, asked_epoch = 0;
    int depth = 0;   ///< surf_bricks running on this thread
};
/// Plain pointer, made on a thread's first jagged column (~260 KB).
thread_local SurfThread *t_surf = nullptr;

inline const SurfCol &surf_col(SurfThread &t, const GenParams &p, uint32_t seed, uint32_t ep, int x, int z) {
    SurfCol &s = t.cols[((uint32_t)x * 73856093u ^ (uint32_t)z * 19349663u) & 8191u];
    if (s.x != x || s.z != z || s.seed != seed || s.epoch != ep || s.no_rills != t_no_rills) {
        const BColumn c = smooth_column(p, seed, x, z);
        s.x = x;
        s.z = z;
        s.seed = seed;
        s.epoch = ep;
        s.no_rills = t_no_rills;
        s.sb = c.sb;
        s.amp = c.amp;
        s.fixed = c.lake && !c.chan;
        s.rl = c.chan ? c.chan_w : INT_MIN;
        s.rd = c.rill_d;
        s.near = c.rill_near;
    }
    return s;
}

/// The overhang band's density (biome_cell_raw's): ground where above 0.
inline float band_density(int sb, int amp, int x, int y, int z, uint32_t seed) {
    const float fh = STUD_M / 6.0f, fv = BRICK_M / 4.0f;
    return (float)(sb - y) / (float)amp
            + value_noise3((float)x * fh, (float)y * fv, (float)z * fh, seed + 1111U) * 1.6f;
}

/// Cell (x, c, z) as the noise has it, for the rule: under the top, or in
/// the overhang band where its density says so.
inline bool surf_ground(int sb, int amp, int x, int c, int z, uint32_t seed) {
    if (amp <= 0) {
        return c <= sb;
    }
    if (c > sb + amp) {
        return false;
    }
    if (c < sb - amp) {
        return true;
    }
    return band_density(sb, amp, x, c, z, seed) > 0.0f;
}

int surf_brick(SurfThread &t, const GenParams &p, uint32_t seed, uint32_t ep, int bx, int bc, int bz, int sx,
        int sh, int sz, int *w_out = nullptr) {
    const uint32_t dims = (uint32_t)sx | ((uint32_t)sz << 8) | ((uint32_t)sh << 16);
    SurfBrick &s = t.bricks[((uint32_t)bx * 73856093u ^ (uint32_t)bz * 19349663u ^ (uint32_t)bc * 83492791u)
            & 8191u];
    if (s.x == bx && s.c == bc && s.z == bz && s.dims == dims && s.seed == seed && s.epoch == ep
            && s.no_rills == t_no_rills) {
        if (w_out != nullptr) {
            *w_out = s.w;
        }
        return s.d;
    }
    const SurfAsk key{ bx, bc, bz, dims, t_no_rills };
    if (t.depth == 0 && (t.asked_seed != seed || t.asked_epoch != ep || t.asked.size() > ASKED_MAX)) {
        t.asked.clear();
        t.asked_seed = seed;
        t.asked_epoch = ep;
    }
    if (!t.asked.empty()) {
        const auto it = t.asked.find(key);
        if (it != t.asked.end()) {
            if (w_out != nullptr) {
                *w_out = it->second.second;
            }
            return it->second.first;
        }
    }
    ++t.depth;
    int n = 0, under = 0;
    bool fixed = false;
    // RILLS (TerrainGen2.md 17): a brick with a cell over a rill column's bed
    // is the rill's, whole -- first, whatever else it touches.
    bool rill = false, dry = false, near_all = true;
    int rim = INT_MAX;
    int col_sb[64];
    // RIVERS (17.2): the highest water over a channel column it touches, and
    // whether it touches ground at its course outside the river's columns
    // (a network lake's rim, a valley where the bank is thin).
    int wl = INT_MIN;
    bool hold = false;
    bool col_rl[64];
    for (int iz = bz; iz < bz + sz; ++iz) {
        for (int ix = bx; ix < bx + sx; ++ix) {
            const SurfCol &sc = surf_col(t, p, seed, ep, ix, iz);
            const int sb = sc.sb, amp = sc.amp;
            fixed = fixed || sc.fixed;
            near_all = near_all && sc.near;
            const size_t ci = std::min((size_t)63, (size_t)(ix - bx) + (size_t)sx * (size_t)(iz - bz));
            col_sb[ci] = sb;
            col_rl[ci] = sc.rl != INT_MIN;
            if (sc.rl != INT_MIN) {
                if (sb < sc.rl) {
                    wl = std::max(wl, sc.rl);
                }
            } else if ((amp > 0 ? sb - amp : sb) >= bc) {
                hold = true;
            }
            if (sc.rd > 0 && bc + sh - 1 > sb - sc.rd) {
                rill = true;
                dry = dry || sc.rd < 2;
                rim = std::min(rim, sb - 1);
            }
            for (int cc = bc; cc < bc + sh; ++cc) {
                ++n;
                under += surf_ground(sb, amp, ix, cc, iz, seed) ? 1 : 0;
            }
        }
    }
    if (!rill && near_all && under > 0) {
        // A bank caving in (17): a brick resting on one the rill took, wholly
        // in its ring and partly ground, is taken too -- else it would stand
        // over the cut on the columns that dropped, a piece of it kept. Down
        // at most CAVE_DEPTH courses under each column's noise top: a pure
        // function of the brick, whatever asks first.
        const CaveBrickFn f = surf_fn();
        for (int iz = bz; iz < bz + sz && f != nullptr; ++iz) {
            for (int ix = bx; ix < bx + sx; ++ix) {
                const int below = bc - 1;
                if (below < col_sb[std::min((size_t)63, (size_t)(ix - bx) + (size_t)sx * (size_t)(iz - bz))] - CAVE_DEPTH) {
                    continue;
                }
                int ux, uc, uz, usx, ush, usz;
                if (!f(ix, below, iz, ux, uc, uz, usx, ush, usz)) {
                    continue;
                }
                int bw = INT_MIN;
                if (surf_brick(t, p, seed, ep, ux, uc, uz, usx, ush, usz, &bw) == RILL_AIR) {
                    rill = true;
                    dry = dry || bw == INT_MIN;
                    if (bw != INT_MIN) {
                        rim = std::min(rim, bw);
                    }
                }
            }
        }
    }
    int d = 0;
    if (rill) {
        d = RILL_AIR;
    } else if (!fixed) {
        d = under == 0 ? -1 : under == n ? 1 : under * 2 > n ? 1 : under * 2 < n ? -1
                : ((hash3(bx, bc * 7 + 0x5F3, bz) & 1U) ? 1 : -1);
        if (wl != INT_MIN && bc <= wl && d < 0) {
            // At or under a river's water (17.2), by the majority like any
            // brick: a channel's edge moves a brick either way (a column of
            // the river's left under the water takes it: ground_core). But
            // touching ground outside the river's columns it stands: that
            // ground holds the water and has none to take. And a brick under
            // one that stands stands too, else the columns under the upper
            // one would keep a piece of it under the water: asked up through
            // the river's columns only (a rill's ring never holds one, so
            // this never meets the caving-in check's way down).
            if (hold) {
                d = 1;
            } else {
                const CaveBrickFn f = surf_fn();
                for (int iz = bz; iz < bz + sz && f != nullptr && d < 0; ++iz) {
                    for (int ix = bx; ix < bx + sx && d < 0; ++ix) {
                        if (!col_rl[std::min((size_t)63, (size_t)(ix - bx) + (size_t)sx * (size_t)(iz - bz))]) {
                            continue;
                        }
                        int ux, uc, uz, usx, ush, usz;
                        if (f(ix, bc + sh, iz, ux, uc, uz, usx, ush, usz)
                                && surf_brick(t, p, seed, ep, ux, uc, uz, usx, ush, usz) > 0) {
                            d = 1;
                        }
                    }
                }
            }
        }
    }
    // (The slot again: the caving-in check above may have reused it.)
    SurfBrick &o = t.bricks[((uint32_t)bx * 73856093u ^ (uint32_t)bz * 19349663u ^ (uint32_t)bc * 83492791u)
            & 8191u];
    o.x = bx;
    o.c = bc;
    o.z = bz;
    o.dims = dims;
    o.seed = seed;
    o.epoch = ep;
    o.no_rills = t_no_rills;
    o.d = (int8_t)d;
    o.w = rill && !dry ? rim : INT_MIN;
    if (--t.depth > 0) {
        t.asked.emplace(key, std::make_pair(o.d, o.w));
    }
    if (w_out != nullptr) {
        *w_out = o.w;
    }
    return d;
}

/// Cell (x, c, z) ground by its brick's answer (`h0`: the noise's top here).
inline bool surf_solid(SurfThread &t, CaveBrickFn f, const GenParams &p, uint32_t seed, uint32_t ep, int x,
        int c, int z, int h0) {
    int bx, bc, bz, sx, sh, sz;
    if (!f(x, c, z, bx, bc, bz, sx, sh, sz)) {
        return c <= h0;
    }
    const int d = surf_brick(t, p, seed, ep, bx, bc, bz, sx, sh, sz);
    return d == 0 ? c <= h0 : d > 0;
}

/// How far over its band an overhang column's bricks may stand (a whole brick
/// reaching out from higher ground beside it); past it, cut.
constexpr int BAND_OVER = 3;

/// The overhang band's cell (x, yb, z) by its brick (biome_cell, with the
/// surface hook): ground or air whole, the brick's answer; its material as
/// the band's (the top's where the cell over it is air by the rule).
int band_cell(CaveBrickFn f, const GenParams &p, const BColumn &c, uint32_t seed, int x, int yb, int z) {
    if (t_surf == nullptr) {
        t_surf = thread_cache_new<SurfThread>();
    }
    SurfThread &t = *t_surf;
    const uint32_t ep = gen_ep();
    auto ground = [&](int y) -> bool {
        if (y > c.sb_raw + c.amp + BAND_OVER) {
            return false;
        }
        int bx, bc, bz, sx, sh, sz;
        if (f(x, y, z, bx, bc, bz, sx, sh, sz)) {
            const int d = surf_brick(t, p, seed, ep, bx, bc, bz, sx, sh, sz);
            if (d != 0) {
                return d > 0;
            }
        }
        return surf_ground(c.sb_raw, c.amp, x, y, z, seed);
    };
    if (!ground(yb)) {
        return MAT_AIR;
    }
    if (ground(yb + 1)) {
        return stone_at(p, c, seed, x, yb, z);
    }
    // Open over it: the top's material only where it is this column's own
    // surface (TerrainRegions.md 15.10) -- the noise's top here, or a brick
    // raised a course on it. A brick standing out of a cliff face from
    // beside, or a course cut into the face over the noise's ground, is the
    // face's stone: else every tooth of a jagged face wore grass.
    const bool own = surf_ground(c.sb_raw, c.amp, x, yb, z, seed);
    const bool surface = own ? !surf_ground(c.sb_raw, c.amp, x, yb + 1, z, seed)
            : surf_ground(c.sb_raw, c.amp, x, yb - 1, z, seed);
    return surface ? biome_top(c) : stone_at(p, c, seed, x, yb, z);
}
} // namespace

/// The column's ground by the brick-jagged surface, the rills' whole bricks
/// taken (TerrainGen2.md 17), without a rill's water: `cut` when its top was
/// lowered by a rill (a brick of one, or its own cut), `w` that water's rim
/// (INT_MIN: a dry cut). With the hook off, a rill column is cut alone
/// (rill_cut_plain, water and all).
static BColumn ground_core(const GenParams &p, uint32_t seed, int x, int z, bool &cut, int &w) {
    cut = false;
    w = INT_MIN;
    BColumn col = smooth_column(p, seed, x, z);
    const CaveBrickFn f = surf_fn();
    if (col.lake && !col.chan) {
        return col;
    }
    if (f == nullptr) {
        if (col.rill_d > 0) {
            rill_cut_plain(p, seed, x, z, col);
        }
        return col;
    }
    if (col.amp > 0) {
        // The band is the rule's cell by cell (band_cell): bricks from beside
        // it may stand a little over it.
        col.bound_p = (col.sb + col.amp + BAND_OVER + 1) * PLATES_PER_CELL - 1;
        return col;
    }
    if (t_surf == nullptr) {
        t_surf = thread_cache_new<SurfThread>();
    }
    SurfThread &t = *t_surf;
    const uint32_t ep = gen_ep();
    const int h0 = col.sb;
    // Up: a brick over the noise's top that is mostly ground (two courses
    // with none end it). Else down: the first course whose brick stands.
    constexpr int UP = 6, DOWN = 24;
    // (A river's bed: up to its banks, bricks over the water standing.)
    const int up = col.chan && col.chan_w != INT_MIN ? std::max(UP, col.chan_w + 3 - h0) : UP;
    int top = INT_MIN, miss = 0;
    for (int c = h0 + 1; c <= h0 + up; ++c) {
        if (surf_solid(t, f, p, seed, ep, x, c, z, h0)) {
            top = c;
            miss = 0;
        } else if (++miss >= 2) {
            break;
        }
    }
    // A rill's bricks passed on the way down make this column the rill's.
    bool rill = col.rill_d > 0, dry = col.rill_d == 1;
    int rim = col.rill_d >= 2 ? h0 - 1 : INT_MAX;
    const int lowest = fbrick(p.sea_m + p.bedrock_m) + 3;
    // Course c's brick: solid, or a rill's (`taken`, its rim noted).
    auto ask = [&](int c, bool &taken) -> bool {
        taken = false;
        int bx, bc, bz, sx, sh, sz;
        if (!f(x, c, z, bx, bc, bz, sx, sh, sz)) {
            return c <= h0;
        }
        int bw = INT_MIN;
        const int d = surf_brick(t, p, seed, ep, bx, bc, bz, sx, sh, sz, &bw);
        if (d == RILL_AIR) {
            taken = true;
            rill = true;
            dry = dry || bw == INT_MIN;
            if (bw != INT_MIN) {
                rim = std::min(rim, bw);
            }
            return false;
        }
        return d == 0 ? c <= h0 : d > 0;
    };
    // Down from `from`: the first course whose brick stands.
    auto down = [&](int from) -> int {
        for (int c = from; c >= std::max(h0 - DOWN, lowest); --c) {
            bool taken = false;
            if (ask(c, taken)) {
                return c;
            }
        }
        return std::max(h0 - DOWN - 1, lowest - 1);
    };
    if (top == INT_MIN) {
        top = down(h0);
    }
    if (col.rill_near) {
        // No ground kept over a brick a rill took (17): everything under a
        // column's top is ground, so a brick standing over the rill's (a
        // raised column, a brick mostly in the ground) would leave a piece
        // of it. The top goes under the lowest one within a rill's reach.
        for (int guard = 0; guard < 4; ++guard) {
            int low = INT_MIN;
            for (int c = top; c >= std::max(top - 8, lowest); --c) {
                bool taken = false;
                ask(c, taken);
                if (taken) {
                    low = c;
                }
            }
            if (low == INT_MIN) {
                break;
            }
            top = down(low - 1);
        }
    }
    if (col.rill_d > 0) {
        // Its own cut at least (a thread with no brick to ask: the library
        // being made).
        top = std::min(top, h0 - col.rill_d);
    }
    if (top != h0) {
        col.sb = top;
        col.bound_p = (col.sb + col.amp + 1) * PLATES_PER_CELL - 1;
    }
    if (col.chan && col.chan_w != INT_MIN) {
        // A river's column under its water by its bricks holds it, a bank
        // the water's bricks took included; a bed they filled is dry (17.2).
        col.river = top < col.chan_w ? col.chan_w : INT_MIN;
    }
    if (rill && top < h0 && !col.chan) {
        cut = true;
        w = dry || rim == INT_MAX ? INT_MIN : rim;
        if (col.rill_d > 0) {
            // The rill's own line is its gravel bed; the columns its whole
            // bricks took keep their own top (grass down the notch's sides).
            col.top = MAT_GRAVEL;
            col.snow = false;
        }
    }
    return col;
}

/// A cut column's water (TerrainGen2.md 17): its rim `w`, held by every
/// neighbour that keeps no water of its own -- on a side slope the downhill
/// side is lower, and it would pour out. A neighbour the rill took holds its
/// own water (a wet stretch running into the dry cut below it, as a brook
/// does) when, asked one step further (`depth`), it has some; else it is a
/// bank like any other. INT_MIN: none.
static int rill_water(const GenParams &p, uint32_t seed, int x, int z, int sb, int w, int depth) {
    static const int NX[4] = { 1, -1, 0, 0 }, NZ[4] = { 0, 0, 1, -1 };
    for (int k = 0; k < 4 && w > sb; ++k) {
        const int nx = x + NX[k], nz = z + NZ[k];
        bool ncut = false;
        int nw = INT_MIN;
        const BColumn n = ground_core(p, seed, nx, nz, ncut, nw);
        if (n.river != INT_MIN || n.basin) {
            continue;
        }
        if (ncut && nw != INT_MIN && (depth == 0 || rill_water(p, seed, nx, nz, n.sb, nw, depth - 1) != INT_MIN)) {
            continue;
        }
        // An overhang column's own top may be anywhere in its band.
        w = std::min(w, n.amp > 0 ? n.sb - n.amp : n.sb);
    }
    return w > sb ? w : INT_MIN;
}

/// How many steps out chan_water asks whether a neighbour keeps its water.
constexpr int CHAN_ASK = 1;

/// A river's column's water (17.2), held: no higher than any neighbour that
/// has none of its own (by ground_core: its bricks left it under its water),
/// asked CHAN_ASK steps out (a neighbour whose own water would pour out is
/// a bank like any other).
static int chan_water(const GenParams &p, uint32_t seed, int x, int z, int sb, int w, int depth) {
    static const int NX[4] = { 1, -1, 0, 0 }, NZ[4] = { 0, 0, 1, -1 };
    for (int k = 0; k < 4 && w > sb; ++k) {
        bool ncut = false;
        int nw = INT_MIN;
        const BColumn n = ground_core(p, seed, x + NX[k], z + NZ[k], ncut, nw);
        if (n.basin) {
            continue;
        }
        if (n.chan && n.river != INT_MIN
                && (depth == 0 || chan_water(p, seed, x + NX[k], z + NZ[k], n.sb, n.river, depth - 1) != INT_MIN)) {
            continue;
        }
        w = std::min(w, n.amp > 0 ? n.sb - n.amp : n.sb);
    }
    return w > sb ? w : INT_MIN;
}

static BColumn biome_ground(const GenParams &p, uint32_t seed, int x, int z) {
    bool cut = false;
    int w = INT_MIN;
    BColumn col = ground_core(p, seed, x, z, cut, w);
    if (col.chan && col.river != INT_MIN && surf_fn() != nullptr) {
        col.river = chan_water(p, seed, x, z, col.sb, col.river, CHAN_ASK);
        return col;
    }
    if (!cut || w == INT_MIN || surf_fn() == nullptr) {
        return col;
    }
    col.river = rill_water(p, seed, x, z, col.sb, w, 1);
    return col;
}

static BColumn biome_column_raw(const GenParams &p, uint32_t seed, int x, int z) {
    BColumn col = biome_ground(p, seed, x, z);
    sky_column(p, seed, x, z, col);
    return col;
}

BColumn biome_column(const GenParams &p, uint32_t seed, int x, int z) {
    const uint32_t ep = gen_ep();
    ColEntry &e = col_slot(t_cols_biome, x, z);
    if (!col_hit(e, p, seed, ep, x, z, t_no_rills)) {
        const BColumn c = biome_column_raw(p, seed, x, z);
        e.c = c;
        e.x = x;
        e.z = z;
        e.seed = seed;
        e.epoch = ep;
        e.p = &p;
        e.no_rills = t_no_rills;
    }
    return e.c;
}

bool island_cell(int x, int yp, int z) {
    if (!BrickTerrain::get_island_pieces() || !biomes_on()) {
        return false;
    }
    const GenParams &p = gen_params();
    const uint32_t seed = (uint32_t)BrickTerrain::get_seed();
    // The column's lowest island plate, kept a thread: every pattern brick
    // the fit, the jagged surface and the jagged caves look up asks, and
    // asked fresh it was ~10 % of a bake (nine island cells a call;
    // TerrainGen2.md 28.2).
    struct IsleMemo { int x = INT_MIN, z = 0; uint32_t seed = 0, epoch = 0; int lo = 0; };
    thread_local IsleMemo *memo = nullptr;
    if (memo == nullptr) {
        memo = thread_cache_new_array<IsleMemo>(4096);
    }
    const uint32_t ep = gen_ep();
    IsleMemo &m = memo[((uint32_t)x * 73856093u ^ (uint32_t)z * 19349663u) & 4095u];
    if (m.x != x || m.z != z || m.seed != seed || m.epoch != ep) {
        int lo = INT_MAX;
        if (sky_near(p, seed, x, z)) {
            const NoRills plain;
            BColumn c = smooth_column(p, seed, x, z);
            sky_column(p, seed, x, z, c);
            if (c.sky_n > 0) {
                lo = c.sky_lo[0] * PLATES_PER_CELL;
            }
        }
        m.x = x;
        m.z = z;
        m.seed = seed;
        m.epoch = ep;
        m.lo = lo;
    }
    return yp >= m.lo;
}

int smooth_top(uint32_t seed, int x, int z) {
    // The rills never move it (17); NoRills so the pattern's band lookup
    // (the surface hook's own read) never builds or waits on a rill patch.
    const NoRills plain;
    return smooth_column(gen_params(), seed, x, z).sb;
}

int biome_bedrock_plate() {
    const GenParams &p = gen_params();
    return fbrick(p.sea_m + p.bedrock_m) * PLATES_PER_CELL;
}

int biome_top(const BColumn &c) {
    return c.snow ? (int)MAT_SNOW : c.top;
}

float far_plain_top(uint32_t seed, int x, int z, int *mat) {
    const GenParams &p = gen_params();
    float h = 0.0f;
    const BColumn b = column_base(p, seed, x, z, &h);
    const BColumn c = smooth_column(p, seed, x, z);
    if (mat != nullptr) {
        *mat = biome_top(c);
    }
    if (c.sb != b.sb || c.lake || c.chan) {
        return (float)(c.sb + 1) * BRICK_M;   // a lake's bowl, a river's channel: their course
    }
    // A brick top stands over the noise by half a brick on average.
    return h + 0.5f * BRICK_M;
}

// --- underground biomes (Docs/TerrainGen2.md 3) --------------------------------------
//
// Minecraft's cave biomes on ReTerraForged's knobs. The underground has its own
// climate: three noises (temperature, humidity, weirdness) and a coverage noise,
// sampled at the corners of coarse cells (16 studs x 8 bricks) and blended
// between them, so a tile's cells ask a few corners, not four noises each.
// The surface's climate is mixed in near the surface (climate influence, gone
// by 80 m down), and banding warms it with depth (biomes in layers). A cell
// takes the nearest enabled cave biome whose depth range holds it, where the
// coverage noise lets one be; the cave families blend between the two
// nearest, so a cave does not change shape on a line. Pure in (x, y, z).

namespace {
constexpr int UG_XZ = 16;   ///< a coarse cell, studs
constexpr int UG_Y = 8;     ///< and bricks
struct UgCorner {
    int x = INT_MIN, y = 0, z = 0;
    uint32_t seed = 0, epoch = 0;
    const GenParams *p = nullptr;
    float v[4];
};
struct UgThread {
    UgCorner corners[2048];
    int cx = INT_MIN, cy = 0, cz = 0;   ///< the coarse cell last asked
    uint32_t seed = 0, epoch = 0;
    const GenParams *p = nullptr;
    float v[8][4];
};
thread_local UgThread *t_ug = nullptr;

void ug_corner(const GenParams &p, uint32_t seed, int cx, int cy, int cz, float *out) {
    const float hs = 1.0f / std::max(p.cave_biome_size_m, 10.0f);
    const float vs = 1.0f / std::max(p.cave_biome_height_m, 4.0f);
    const float x = (float)(cx * UG_XZ) * STUD_M * hs;
    const float y = (float)(cy * UG_Y) * BRICK_M * vs;
    const float z = (float)(cz * UG_XZ) * STUD_M * hs;
    out[0] = pspread(pfbm3(x, y, z, seed + 9101U, 2));
    out[1] = pspread(pfbm3(x + 17.3f, y - 5.1f, z + 9.7f, seed + 9102U, 2));
    out[2] = pspread(pfbm3(x * 1.3f - 4.4f, y * 1.3f + 8.8f, z * 1.3f + 2.2f, seed + 9103U, 2));
    out[3] = pspread(pfbm3(x * 0.8f + 3.3f, y * 0.8f + 1.9f, z * 0.8f - 6.6f, seed + 9104U, 2));
}

/// The underground climate at a cell: the coarse cell's corners blended.
void ug_sample(const GenParams &p, uint32_t seed, int x, int yb, int z, float *out) {
    if (t_ug == nullptr) {
        t_ug = thread_cache_new<UgThread>();
    }
    UgThread &t = *t_ug;
    const uint32_t ep = gen_ep();
    const int cx = fdiv(x, UG_XZ), cy = fdiv(yb, UG_Y), cz = fdiv(z, UG_XZ);
    if (t.cx != cx || t.cy != cy || t.cz != cz || t.seed != seed || t.epoch != ep || t.p != &p) {
        for (int k = 0; k < 8; ++k) {
            const int ax = cx + (k & 1), ay = cy + ((k >> 1) & 1), az = cz + ((k >> 2) & 1);
            UgCorner &e = t.corners[((uint32_t)ax * 73856093u ^ (uint32_t)ay * 83492791u ^ (uint32_t)az * 19349663u) & 2047u];
            if (e.x != ax || e.y != ay || e.z != az || e.seed != seed || e.epoch != ep || e.p != &p) {
                ug_corner(p, seed, ax, ay, az, e.v);
                e.x = ax;
                e.y = ay;
                e.z = az;
                e.seed = seed;
                e.epoch = ep;
                e.p = &p;
            }
            for (int i = 0; i < 4; ++i) {
                t.v[k][i] = e.v[i];
            }
        }
        t.cx = cx;
        t.cy = cy;
        t.cz = cz;
        t.seed = seed;
        t.epoch = ep;
        t.p = &p;
    }
    const float fx = ((float)(x - cx * UG_XZ) + 0.5f) / (float)UG_XZ;
    const float fy = ((float)(yb - cy * UG_Y) + 0.5f) / (float)UG_Y;
    const float fz = ((float)(z - cz * UG_XZ) + 0.5f) / (float)UG_XZ;
    for (int i = 0; i < 4; ++i) {
        const float a = lerpf(t.v[0][i], t.v[1][i], fx), b = lerpf(t.v[2][i], t.v[3][i], fx);
        const float c = lerpf(t.v[4][i], t.v[5][i], fx), d = lerpf(t.v[6][i], t.v[7][i], fx);
        out[i] = lerpf(lerpf(a, b, fy), lerpf(c, d, fy), fz);
    }
}
} // namespace

/// What a cell's underground biome does to it: its def (materials, covers,
/// spikes; null: plain rock) and the cave families' multipliers, blended.
struct CaveMods {
    int id = -1;
    const CaveBiomeDef *def = nullptr;
    float cheese = 1.0f, spaghetti = 1.0f, noodles = 1.0f, pillars = 1.0f;
};

static CaveMods cave_mods_own(const GenParams &p, const BColumn &c, uint32_t seed, int x, int yb, int z) {
    CaveMods m;
    if (!p.underground_biomes || p.cave_biomes.empty() || p.cave_biome_coverage <= 0.0f) {
        return m;
    }
    const float depth_m = (float)(c.sb_raw - yb) * BRICK_M;
    if (depth_m < 0.0f) {
        return m;
    }
    float v[4];
    ug_sample(p, seed, x, yb, z, v);
    // Coverage: the rest of the underground is plain rock and plain caves.
    const float thr = 1.0f - 2.0f * clampf(p.cave_biome_coverage, 0.0f, 1.0f);
    const float cw = smoothstep(thr - 0.08f, thr + 0.08f, v[3]);
    if (cw <= 0.0f) {
        return m;
    }
    const float infl = clampf(p.cave_climate_influence, 0.0f, 1.0f) * clampf(1.0f - depth_m / 80.0f, 0.0f, 1.0f);
    const float t = lerpf(v[0], c.temp, infl) + p.cave_banding * clampf((depth_m - 40.0f) / 60.0f, -1.0f, 1.5f);
    const float h = lerpf(v[1], c.humid, infl);
    const float w = v[2];
    // Depth ranges' edges dithered over 3 m, so a range ends raggedly.
    const float dj = depth_m + (hashf(x * 3 + 7, yb, z * 3 - 5) - 0.5f) * 3.0f;
    int b1 = -1, b2 = -1;
    float d1 = 1e9f, d2 = 1e9f;
    for (size_t i = 0; i < p.cave_biomes.size(); ++i) {
        const CaveBiomeDef &b = p.cave_biomes[i];
        if (!b.enabled || dj < b.min_depth_m || dj > b.max_depth_m) {
            continue;
        }
        const float dt = t - b.temp, dh = h - b.humid, dw = w - b.weird;
        const float d = dt * dt + dh * dh + dw * dw;
        if (d < d1) {
            d2 = d1;
            b2 = b1;
            d1 = d;
            b1 = (int)i;
        } else if (d < d2) {
            d2 = d;
            b2 = (int)i;
        }
    }
    if (b1 < 0) {
        return m;
    }
    // The rock is the biome's where coverage is whole; at its edge, dithered.
    if (cw >= 1.0f || cw > hashf(x * 5 - 3, yb * 7 + 1, z * 5 + 9)) {
        m.id = b1;
        m.def = &p.cave_biomes[(size_t)b1];
    }
    const CaveBiomeDef &A = p.cave_biomes[(size_t)b1];
    const CaveBiomeDef &B = b2 >= 0 ? p.cave_biomes[(size_t)b2] : A;
    const float a = b2 >= 0 ? 0.5f + 0.5f * clampf((std::sqrt(d2) - std::sqrt(d1)) / 0.15f, 0.0f, 1.0f) : 1.0f;
    auto mix = [&](float fa, float fb) { return lerpf(1.0f, lerpf(fb, fa, a), cw); };
    m.cheese = mix(A.cheese, B.cheese);
    m.spaghetti = mix(A.spaghetti, B.spaghetti);
    m.noodles = mix(A.noodles, B.noodles);
    m.pillars = mix(A.pillars, B.pillars);
    return m;
}

/// The generator's, then the design's: a painted underground biome wherever
/// its own depths allow it, and more or fewer caves.
static CaveMods cave_mods(const GenParams &p, const BColumn &c, uint32_t seed, int x, int yb, int z) {
    CaveMods m;
    const CaveBiomeDef *own = nullptr;
    int own_id = c.dcave;
    if (c.dtunnel && p.design != nullptr) {
        // Painted in 3D: here whatever the depth.
        const int id = p.design->dug_biome(((float)x + 0.5f) * STUD_M, ((float)yb + 0.5f) * BRICK_M, ((float)z + 0.5f) * STUD_M);
        if (id >= 0 && id < (int)p.cave_biomes.size()) {
            own = &p.cave_biomes[(size_t)id];
            own_id = id;
        }
    }
    if (own == nullptr && c.dcave >= 0 && c.dcave < (int)p.cave_biomes.size()) {
        const CaveBiomeDef &b = p.cave_biomes[(size_t)c.dcave];
        const float depth_m = (float)(c.sb_raw - yb) * BRICK_M + (hashf(x * 3 + 7, yb, z * 3 - 5) - 0.5f) * 3.0f;
        own = depth_m >= b.min_depth_m && depth_m <= b.max_depth_m ? &b : nullptr;
    }
    if (own != nullptr) {
        m.id = own_id;
        m.def = own;
        m.cheese = own->cheese;
        m.spaghetti = own->spaghetti;
        m.noodles = own->noodles;
        m.pillars = own->pillars;
    } else {
        m = cave_mods_own(p, c, seed, x, yb, z);
    }
    if (c.dcaves != 1.0f) {
        m.cheese *= c.dcaves;
        m.spaghetti *= c.dcaves;
        m.noodles *= c.dcaves;
    }
    return m;
}

int cave_biome_at(const GenParams &p, const BColumn &c, uint32_t seed, int x, int yb, int z) {
    return cave_mods(p, c, seed, x, yb, z).id;
}

PackedStringArray cave_biome_names() {
    PackedStringArray out;
    for (const CaveBiomeDef &b : gen_params().cave_biomes) {
        out.push_back(String(b.name.c_str()));
    }
    return out;
}

/// A pool region's fluid, by the underground biome at its middle.
static int pool_fluid_r(const GenParams &p, uint32_t seed, int rx, int ry, int rz) {
    if (!p.underground_biomes || p.cave_biomes.empty()) {
        return CF_WORLD;
    }
    const int x = rx * AQ_XZ + AQ_XZ / 2, yb = ry * AQ_Y + AQ_Y / 2, z = rz * AQ_XZ + AQ_XZ / 2;
    const BColumn c = smooth_column(p, seed, x, z);
    const CaveMods m = cave_mods(p, c, seed, x, yb, z);
    return m.def != nullptr ? m.def->fluid : CF_WORLD;
}

int cave_pool_lava(const GenParams &p, uint32_t seed, int x, int yb, int z) {
    return pool_fluid_r(p, seed, fdiv(x, AQ_XZ), fdiv(yb, AQ_Y), fdiv(z, AQ_XZ)) == CF_LAVA ? 1 : 0;
}

// FLOODED CAVES (TerrainGen2.md 12): closed pockets alone left a flooded
// cavern dry (a big room is open on every region's side). A flooded region
// instead has a water table: the topmost flooded region of a column (none
// over it) up to FLOOD_AIR bricks under its top, one with a flooded region
// over it full. Every cave cell under the table is water, and a cell of it
// that would touch dry air -- beside it or under it: a region not flooded,
// one with a lower table, the open air -- is rock instead (a barrier, as an
// aquifer's). So water never stands beside air at its own height and never
// over air: it holds still when the world loads.
namespace {
constexpr int FLOOD_AIR = 3;
struct FloodE {
    int rx = INT_MIN, ry = 0, rz = 0;
    uint32_t seed = 0, epoch = 0;
    const GenParams *p = nullptr;
    int level = INT_MIN;
};
thread_local FloodE *t_flood = nullptr;
} // namespace

/// A region's flood level (its water's top course), INT_MIN: not flooded.
static bool player_dug(const GenParams &p, const BColumn &c, int x, int yb, int z);

static int flood_level_r(const GenParams &p, uint32_t seed, int rx, int ry, int rz) {
    if (!p.cave_pools || !p.underground_biomes || p.cave_biomes.empty()) {
        return INT_MIN;
    }
    if (t_flood == nullptr) {
        t_flood = thread_cache_new_array<FloodE>(1024);
    }
    const uint32_t ep = gen_ep();
    FloodE &e = t_flood[((uint32_t)rx * 73856093u ^ (uint32_t)ry * 83492791u ^ (uint32_t)rz * 19349663u) & 1023u];
    if (e.rx == rx && e.ry == ry && e.rz == rz && e.seed == seed && e.epoch == ep && e.p == &p) {
        return e.level;
    }
    int lv = INT_MIN;
    const int base = ry * AQ_Y;
    // Over the lava line by a band, as the pools.
    if (base > fbrick(p.sea_m + p.lava_m) + AQ_Y && pool_fluid_r(p, seed, rx, ry, rz) == CF_FLOODED) {
        lv = pool_fluid_r(p, seed, rx, ry + 1, rz) == CF_FLOODED ? base + AQ_Y - 1 : base + AQ_Y - 1 - FLOOD_AIR;
    }
    e.rx = rx;
    e.ry = ry;
    e.rz = rz;
    e.seed = seed;
    e.epoch = ep;
    e.p = &p;
    e.level = lv;
    return lv;
}

static inline int flood_level_at(const GenParams &p, uint32_t seed, int x, int yb, int z) {
    return flood_level_r(p, seed, fdiv(x, AQ_XZ), fdiv(yb, AQ_Y), fdiv(z, AQ_XZ));
}

// --- the cell ---------------------------------------------------------------------

static int pool_level_r(const GenParams &p, uint32_t seed, int rx, int ry, int rz) {
    if (!p.cave_pools) return INT_MIN;
    uint32_t h = (uint32_t)rx * 0x8DA6B343U ^ (uint32_t)ry * 0xD8163841U ^ (uint32_t)rz * 0xCB1AB31FU ^ seed ^ 0xA0F1u;
    h ^= h >> 15; h *= 0x2C1B3C6DU; h ^= h >> 12; h *= 0x297A2D39U; h ^= h >> 15;
    // The underground biome's fluid: dry none, pools more, flooded and lava
    // every region (lava's pools are lava, BrickFluid).
    const int fl = pool_fluid_r(p, seed, rx, ry, rz);
    if (fl == CF_FLOODED) {
        return flood_level_r(p, seed, rx, ry, rz);
    }
    const float chance = fl == CF_DRY ? 0.0f : fl == CF_POOLS ? std::min(p.cave_pool_chance * 2.5f, 1.0f)
            : (fl == CF_FLOODED || fl == CF_LAVA) ? 1.0f : p.cave_pool_chance;
    if ((float)(h & 0xFFFF) >= chance * 65536.0f) return INT_MIN;
    const int base = ry * AQ_Y;
    // Over the lava line (lava pools stay lava) by a band.
    if (base <= fbrick(p.sea_m + p.lava_m) + AQ_Y) return INT_MIN;
    if (fl == CF_LAVA) {
        return base + AQ_Y - 1;   // up to the region's top: every closed pocket full
    }
    return base + 2 + (int)((h >> 16) % 7u);
}

int cave_pool_level(const GenParams &p, uint32_t seed, int x, int yb, int z) {
    return pool_level_r(p, seed, fdiv(x, AQ_XZ), fdiv(yb, AQ_Y), fdiv(z, AQ_XZ));
}

// --- cave pools as closed basins (Docs/MineWater.md 14.8, 2026-11-20) -------
//
// The first pools filled a whole grid region of cave under a level and left
// thin stone walls and floors round it: rectangles of water floating in the
// caves, and when a brick of a floor went, the whole floor fell and all the
// water moved at once. Now a region's water is only its CLOSED pockets: the
// cave air under its level that is joined to nothing outside the region, to
// no air under it, and to no open air -- a dip in a cave floor, filled to its
// rim. Nothing is added to the ground. Worked out once a region (on the
// water's thread), cached.

namespace {
struct PoolBits {
    std::vector<uint8_t> w;     ///< a bit a cell, AQ_XZ x AQ_Y x AQ_XZ
    bool any = false;
};
std::mutex g_pool_mx;
std::unordered_map<int64_t, PoolBits> g_pools;
uint32_t g_pool_seed = 0;
int g_pool_gen = -1;

inline int64_t pool_key(int rx, int ry, int rz) {
    return ((int64_t)(rx & 0x1FFFFF) << 42) | ((int64_t)(ry & 0x1FFFFF) << 21) | (int64_t)(rz & 0x1FFFFF);
}

/// Each cave cell's SPILL height: the lowest course water standing there
/// would have to reach to get out -- over the region's sides, down under
/// it, or into open air -- found as the least "highest point on the way" over
/// every way out (a priority flood). A cave cell under its spill height is
/// pool water: the dips of cave floors, each filled to its own lip, never
/// beside air at the same height.
PoolBits pool_compute(const GenParams &p, uint32_t seed, int rx, int ry, int rz) {
    PoolBits out;
    if (pool_level_r(p, seed, rx, ry, rz) == INT_MIN) return out;   // this region has none
    const int x0 = rx * AQ_XZ, z0 = rz * AQ_XZ, y0 = ry * AQ_Y;
    const int NX = AQ_XZ, NZ = AQ_XZ, NY = AQ_Y + 1;      // a course under the band too
    // 0 rock, 1 cave air, 2 open air (over the ground).
    std::vector<uint8_t> g((size_t)NX * NY * NZ, 0);
    auto idx = [&](int x, int y, int z) { return ((size_t)y * NZ + z) * NX + x; };
    for (int z = 0; z < NZ; ++z) {
        for (int x = 0; x < NX; ++x) {
            const BColumn c = biome_column(p, seed, x0 + x, z0 + z);
            for (int y = 0; y < NY; ++y) {
                const int yb = y0 - 1 + y;
                if (yb > c.sb) { g[idx(x, y, z)] = 2; continue; }
                // What the player dug is dry (Docs/WorldDesigner.md 9): a way out.
                if (c.dtunnel && player_dug(p, c, x0 + x, yb, z0 + z)) { g[idx(x, y, z)] = 2; continue; }
                g[idx(x, y, z)] = biome_cell(c, seed, x0 + x, yb, z0 + z) == MAT_AIR ? 1 : 0;
            }
        }
    }
    const int INF = 1 << 30;
    std::vector<int> spill(g.size(), INF);
    // Ways out: a cell on the region's sides, the course under the band, the
    // band's top course, open air -- water there leaves at its own height.
    using QE = std::pair<int, int>;   // (spill, cell)
    std::priority_queue<QE, std::vector<QE>, std::greater<QE>> q;
    for (int y = 0; y < NY; ++y) {
        for (int z = 0; z < NZ; ++z) {
            for (int x = 0; x < NX; ++x) {
                const size_t i = idx(x, y, z);
                if (g[i] == 0) continue;
                const bool out_way = x == 0 || z == 0 || x == NX - 1 || z == NZ - 1 || y == 0
                        || y == NY - 1 || g[i] == 2;
                if (out_way) {
                    spill[i] = y;
                    q.push({ y, (int)i });
                }
            }
        }
    }
    static const int D[6][3] = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } };
    while (!q.empty()) {
        const QE e = q.top();
        q.pop();
        if (e.first != spill[(size_t)e.second]) continue;
        const int i = e.second;
        const int cx = i % NX, cz = (i / NX) % NZ, cy = i / (NX * NZ);
        for (const auto &d : D) {
            const int nx = cx + d[0], ny2 = cy + d[1], nz = cz + d[2];
            if (nx < 0 || nz < 0 || ny2 < 0 || nx >= NX || nz >= NZ || ny2 >= NY) continue;
            const size_t j = idx(nx, ny2, nz);
            if (g[j] == 0) continue;
            const int cand = std::max(e.first, ny2);
            if (cand < spill[j]) {
                spill[j] = cand;
                q.push({ cand, (int)j });
            }
        }
    }
    out.w.assign((size_t)AQ_XZ * AQ_Y * AQ_XZ, 0);
    for (int y = 1; y < NY; ++y) {
        for (int z = 0; z < NZ; ++z) {
            for (int x = 0; x < NX; ++x) {
                const size_t i = idx(x, y, z);
                if (g[i] == 1 && y < spill[i] && spill[i] < INF) {
                    out.w[((size_t)(y - 1) * AQ_XZ + z) * AQ_XZ + x] = 1;
                    out.any = true;
                }
            }
        }
    }
    return out;
}
} // namespace

static int biome_cell_raw(const GenParams &p, const BColumn &c, uint32_t seed, int x, int yb, int z,
        bool skip_cave, bool *cave_air);

int cave_pool_water(const GenParams &p, uint32_t seed, int x, int yb, int z, bool may_compute) {
    if (!p.cave_pools) return 0;
    const int rx = fdiv(x, AQ_XZ), ry = fdiv(yb, AQ_Y), rz = fdiv(z, AQ_XZ);
    const int flv = flood_level_r(p, seed, rx, ry, rz);
    if (flv != INT_MIN) {
        // A flooded region: cave air under the table (the barrier is rock).
        if (yb > flv) return 0;
        const BColumn c = biome_column(p, seed, x, z);
        bool cave = false;
        return biome_cell_raw(p, c, seed, x, yb, z, false, &cave) == MAT_AIR && cave
                && !(c.dtunnel && player_dug(p, c, x, yb, z)) ? 1 : 0;
    }
    const int64_t key = pool_key(rx, ry, rz);
    {
        std::lock_guard<std::mutex> lk(g_pool_mx);
        if (g_pool_seed != seed || g_pool_gen != g_params_gen) {
            g_pools.clear();
            g_pool_seed = seed;
            g_pool_gen = g_params_gen;
        }
        auto it = g_pools.find(key);
        if (it != g_pools.end()) {
            if (!it->second.any) return 0;
            const int lx = x - rx * AQ_XZ, ly = yb - ry * AQ_Y, lz = z - rz * AQ_XZ;
            return it->second.w[((size_t)ly * AQ_XZ + lz) * AQ_XZ + lx];
        }
    }
    if (!may_compute) return -1;
    PoolBits b = pool_compute(p, seed, rx, ry, rz);
    const int lx = x - rx * AQ_XZ, ly = yb - ry * AQ_Y, lz = z - rz * AQ_XZ;
    const int r = b.any ? b.w[((size_t)ly * AQ_XZ + lz) * AQ_XZ + lx] : 0;
    std::lock_guard<std::mutex> lk(g_pool_mx);
    g_pools[key] = std::move(b);
    return r;
}

// THE CAVES (Docs/TerrainGen2.md 2). The old caves were one octave of value
// noise at one size: rooms of one size, tunnels of one width, on a hidden
// grid. Now every family is gradient noise looked up through a 3D warp (so
// tunnels wander and rooms are lopsided), each at its own size:
//   spaghetti -- winding tunnels whose width swells and pinches along them;
//   noodles   -- thin squiggly passages, in some regions only;
//   cheese    -- caverns, wider than tall, rough-walled, with rock pillars;
//   entrances -- tunnels that may reach the surface where a mask says;
//   ravines   -- with jagged walls.
// Each test rejects early, so most cells cost a warp and one or two lookups.
// Still one function of (x, y, z): a surface tile and a deep section agree.
namespace {
/// THE CAVE NOISE ON A COARSE GRID (Docs/TerrainGen2.md 20): the smooth
/// fields -- the warp, the spaghetti's three, the noodles' three, the
/// cheese's two, the ravines' three, the stone patches' two -- are worked out
/// at grid nodes CG_XZ studs and CG_Y bricks apart and blended between them
/// (trilinear); only the pillars (4.5 m) are still asked a cell. They were most of a tile's sample (2026-12-20: ~9 of 13 ms).
/// The nodes are a function of their place and the generator alone, so every
/// reader and thread agrees.
constexpr int CG_XZ = 4;
constexpr int CG_Y = 3;
enum CaveField { CF_WX, CF_WY, CF_WZ, CF_SA, CF_SW, CF_SB, CF_NREG, CF_NA, CF_NB, CF_C1, CF_C2, CF_RREG, CF_RLINE, CF_RJAG, CF_P1, CF_P2, CF_N };
struct CaveNode {
    int x = INT_MIN, y = 0, z = 0;
    uint32_t seed = 0, epoch = 0;
    const GenParams *p = nullptr;
    float v[CF_N];
};
constexpr uint32_t CAVE_NODES = 8192;
thread_local CaveNode *t_cave_nodes = nullptr;

/// The fields at node (nx, ny, nz): studs nx * CG_XZ, bricks ny * CG_Y.
const CaveNode &cave_node(const GenParams &p, uint32_t seed, int nx, int ny, int nz) {
    if (t_cave_nodes == nullptr) {
        t_cave_nodes = thread_cache_new_array<CaveNode>(CAVE_NODES);
    }
    const uint32_t ep = gen_ep();
    CaveNode &e = t_cave_nodes[((uint32_t)nx * 73856093u ^ (uint32_t)ny * 83492791u ^ (uint32_t)nz * 19349663u)
            & (CAVE_NODES - 1)];
    if (e.x == nx && e.y == ny && e.z == nz && e.seed == seed && e.epoch == ep && e.p == &p) {
        return e;
    }
    const float px = (float)(nx * CG_XZ) * STUD_M, py = (float)(ny * CG_Y) * BRICK_M,
            pz = (float)(nz * CG_XZ) * STUD_M;
    float *v = e.v;
    for (int i = 0; i < CF_N; ++i) {
        v[i] = 0.0f;
    }
    const float wm = std::max(p.cave_warp_m, 0.0f);
    float wx = px, wy = py, wz = pz;
    if (wm > 0.0f) {
        const float wf = 1.0f / (wm * 5.0f + 4.0f);
        v[CF_WX] = wm * value_noise3(px * wf, py * wf, pz * wf, seed + 5601U);
        v[CF_WY] = 0.6f * wm * value_noise3(px * wf + 11.1f, py * wf - 3.7f, pz * wf + 5.3f, seed + 5602U);
        v[CF_WZ] = wm * value_noise3(px * wf - 7.9f, py * wf + 2.2f, pz * wf - 13.4f, seed + 5603U);
        wx += v[CF_WX];
        wy += v[CF_WY];
        wz += v[CF_WZ];
    }
    if (p.caves) {
        const float sf = 1.0f / std::max(p.spaghetti_size_m, 2.0f);
        const float sq = std::max(p.spaghetti_squash, 0.2f);
        v[CF_SA] = perlin3(wx * sf, wy * sf * sq, wz * sf, seed + 5501U);
        v[CF_SW] = perlin3(wx * sf * 0.3f, wy * sf * 0.3f, wz * sf * 0.3f, seed + 5503U);
        v[CF_SB] = perlin3(wx * sf + 31.7f, wy * sf * sq + 11.3f, wz * sf - 17.9f, seed + 9203U);
        const float nf = 1.0f / std::max(p.noodle_size_m, 2.0f);
        v[CF_NREG] = perlin3(wx * nf * 0.2f, wy * nf * 0.2f, wz * nf * 0.2f, seed + 5701U);
        v[CF_NA] = perlin3(wx * nf, wy * nf * 1.5f, wz * nf, seed + 5711U);
        v[CF_NB] = perlin3(wx * nf - 9.3f, wy * nf * 1.5f + 4.1f, wz * nf + 21.7f, seed + 5713U);
        const float cf = 1.0f / std::max(p.cheese_size_m, 4.0f);
        v[CF_C1] = perlin3(wx * cf, wy * cf * 1.5f, wz * cf, seed + 777U);
        v[CF_C2] = perlin3(wx * cf * 2.3f, wy * cf * 2.6f, wz * cf * 2.3f, seed + 778U);
    }
    if (p.stone_patches > 0.0f) {
        v[CF_P1] = value_noise3(px * 0.07f, py * 0.09f, pz * 0.07f, seed + 6060U);
        v[CF_P2] = value_noise3(px * 0.11f, py * 0.13f, pz * 0.11f, seed + 6161U);
    }
    if (p.ravines) {
        v[CF_RREG] = value_noise(px * 0.004f, pz * 0.004f, seed + 4321U);
        v[CF_RLINE] = pfbm2(px / 120.0f, pz / 120.0f, seed + 4400U, 3);
        v[CF_RJAG] = perlin3(px * 0.12f, py * 0.18f, pz * 0.12f, seed + 4411U);
    }
    e.x = nx;
    e.y = ny;
    e.z = nz;
    e.seed = seed;
    e.epoch = ep;
    e.p = &p;
    return e;
}

/// The last block's corners (CaveAt), plain so no first-use check.
struct CaveBlock {
    int nx, ny, nz;
    uint32_t seed, epoch;   ///< epoch 0: never filled (the generator's starts at 1)
    const GenParams *p;
    float v[8][CF_N];
};
thread_local CaveBlock t_cave_block;

/// The fields at cell (x, yb, z), blended from its block's eight nodes: the
/// weights once, each field only when asked (a cell asks a few of them).
/// Read it before the thread's next CaveAt: the corners are the thread's.
struct CaveAt {
    float w[8];
    const float (*v)[CF_N];
    CaveAt(const GenParams &p, uint32_t seed, int x, int yb, int z) {
        const int nx = fdiv(x, CG_XZ), ny = fdiv(yb, CG_Y), nz = fdiv(z, CG_XZ);
        // The block's eight corners, kept: a tile reads a column bottom to
        // top and the next column beside it, so most cells are in the last
        // block.
        CaveBlock &bk = t_cave_block;
        const uint32_t ep = gen_ep();
        if (bk.nx != nx || bk.ny != ny || bk.nz != nz || bk.seed != seed || bk.epoch != ep || bk.p != &p) {
            for (int k = 0; k < 8; ++k) {
                const CaveNode &n = cave_node(p, seed, nx + (k & 1), ny + ((k >> 1) & 1), nz + ((k >> 2) & 1));
                for (int i = 0; i < CF_N; ++i) {
                    bk.v[k][i] = n.v[i];
                }
            }
            bk.nx = nx;
            bk.ny = ny;
            bk.nz = nz;
            bk.seed = seed;
            bk.epoch = ep;
            bk.p = &p;
        }
        v = bk.v;
        const float fx = (float)(x - nx * CG_XZ) * (1.0f / CG_XZ);
        const float fy = (float)(yb - ny * CG_Y) * (1.0f / CG_Y);
        const float fz = (float)(z - nz * CG_XZ) * (1.0f / CG_XZ);
        const float gx = 1.0f - fx, gy = 1.0f - fy, gz = 1.0f - fz;
        w[0] = gx * gy * gz;
        w[1] = fx * gy * gz;
        w[2] = gx * fy * gz;
        w[3] = fx * fy * gz;
        w[4] = gx * gy * fz;
        w[5] = fx * gy * fz;
        w[6] = gx * fy * fz;
        w[7] = fx * fy * fz;
    }
    float operator[](int i) const {
        float a = 0.0f;
        for (int k = 0; k < 8; ++k) {
            a += w[k] * v[k][i];
        }
        return a;
    }
};
} // namespace

static bool cave_cell(const GenParams &p, uint32_t seed, int x, int yb, int z, float depth_m, const CaveMods &cm) {
    // The underground biome's share of each family (Docs/TerrainGen2.md 3).
    const float spaghetti = std::min(p.spaghetti * cm.spaghetti, 1.5f);
    const float noodles = std::min(p.noodles * cm.noodles, 1.5f);
    const float cheese = std::min(p.cheese * cm.cheese, 1.4f);
    const float pillars = std::min(p.pillars * cm.pillars, 1.5f);
    const float px = (float)x * STUD_M, py = (float)yb * BRICK_M, pz = (float)z * STUD_M;
    // Below cave_max_depth_m the same caves go on down to three bricks over
    // the bedrock (deep worlds, Docs/MineWorld.md 16).
    const bool deep_ok = p.deep_caves && yb > fbrick(p.sea_m + p.bedrock_m) + 3;
    if (p.caves && depth_m >= 0.4f && (depth_m <= p.cave_max_depth_m || deep_ok)) {
        // Entrances: above the shallowest cave depth only where the mask lets
        // the tunnels through to the surface.
        bool shallow_ok = depth_m >= p.cave_min_depth_m;
        if (!shallow_ok && p.cave_entrances > 0.0f) {
            const float m = pfbm2(px / 160.0f, pz / 160.0f, seed + 5801U, 2);
            shallow_ok = m > 0.42f - 0.55f * p.cave_entrances;
        }
        if (shallow_ok) {
            const float deep = clampf(depth_m / std::max(p.cave_max_depth_m, 1.0f), 0.0f, 1.0f);
            // The smooth fields from the coarse grid (CaveAt); the warp
            // is a smooth, slow push, blended as well.
            const CaveAt fv(p, seed, x, yb, z);
            const float wx = px + fv[CF_WX], wy = py + fv[CF_WY], wz = pz + fv[CF_WZ];
            // Spaghetti: two sheets crossing make a tunnel; a slow third noise
            // swells and pinches it along its length.
            if (spaghetti > 0.0f) {
                const float sf = 1.0f / std::max(p.spaghetti_size_m, 2.0f);
                const float base = (0.035f + 0.075f * p.spaghetti_width) * (0.35f + 0.65f * spaghetti)
                        * (1.0f + 0.4f * deep);
                (void)sf;
                const float a = fv[CF_SA];
                if (std::fabs(a) < base * 1.7f) {
                    const float sw = fv[CF_SW];
                    const float pin = clampf(p.spaghetti_pinch, 0.0f, 1.7f);
                    const float w = base * (pin + (1.7f - pin) * clampf(0.5f + sw * 1.6f, 0.0f, 1.0f));
                    if (std::fabs(a) < w) {
                        const float b = fv[CF_SB];
                        if (std::fabs(b) < w) {
                            return true;
                        }
                    }
                }
            }
            // Noodles: thin, squiggly, only where their region noise allows.
            if (noodles > 0.0f && depth_m >= p.cave_min_depth_m) {
                const float nf = 1.0f / std::max(p.noodle_size_m, 2.0f);
                const float reg = fv[CF_NREG];
                if (reg > 0.25f - 0.55f * noodles) {
                    const float w = 0.032f + 0.022f * noodles;
                    const float a = fv[CF_NA];
                    if (std::fabs(a) < w) {
                        const float b = fv[CF_NB];
                        if (std::fabs(b) < w) {
                            return true;
                        }
                    }
                }
            }
            // Cheese: caverns, from cheese_from_m down; flattened (wider than
            // tall), rough-walled; rock pillars left standing in them. Under
            // the old deepest cave they grow rarer over 10 m (at full strength
            // all the way down a quarter of the deep world was air).
            if (cheese > 0.0f && depth_m >= p.cheese_from_m) {
                const float cf = 1.0f / std::max(p.cheese_size_m, 4.0f);
                const float under = clampf((depth_m - p.cave_max_depth_m) / 10.0f, 0.0f, 1.0f);
                const float ramp = smoothstep(p.cheese_from_m, p.cheese_from_m + 6.0f, depth_m);
                const float thr = 0.50f - 0.30f * cheese * ramp + 0.06f * under;
                (void)cf;
                const float n1 = fv[CF_C1];
                if (n1 > thr - 0.25f) {
                    const float n = n1 + 0.35f * fv[CF_C2];
                    if (n > thr) {
                        if (pillars > 0.0f) {
                            // Columns: fine across, slow along Y.
                            const float pc = perlin3(px * 0.22f, py * 0.035f, pz * 0.22f, seed + 781U);
                            if (pc > 0.58f - 0.16f * pillars) {
                                return false;
                            }
                        }
                        return true;
                    }
                }
            }
        }
    }
    if (p.ravines && depth_m <= p.ravine_depth_m) {
        const CaveAt fv(p, seed, x, yb, z);
        const float region = fv[CF_RREG];
        if (region > 0.22f) {
            const float line = pspread(fv[CF_RLINE]);
            // Jagged walls: the width shakes with a 3D noise.
            const float jag = 0.65f + 0.7f * clampf(0.5f + fv[CF_RJAG], 0.0f, 1.0f);
            const float width = (0.010f + 0.030f * p.ravine_width) * jag
                    * (1.0f - depth_m / std::max(p.ravine_depth_m, 1.0f)) * smoothstep(0.22f, 0.40f, region);
            if (std::fabs(line) < width) {
                return true;
            }
        }
    }
    return false;
}

static int ore_or(const GenParams &p, uint32_t seed, int x, int yb, int z, int base, float bias = 1.0f) {
    constexpr int G = 8;
    const int cx = fdiv(x, G), cy = fdiv(yb, G), cz = fdiv(z, G);
    const float rel_m = (float)yb * BRICK_M - p.sea_m;
    for (size_t i = 0; i < p.ores.size(); ++i) {
        const OreDef &o = p.ores[i];
        if (o.chance <= 0.0f || rel_m < o.min_m || rel_m > o.max_m) {
            continue;
        }
        const uint32_t h = hash3(cx * 7 + (int)i * 131, cy ^ (int)(seed & 0xffff), cz + (int)(seed >> 16));
        if ((float)(h & 0xffffU) * (1.0f / 65536.0f) >= o.chance * bias) {
            continue;
        }
        const int ox = cx * G + 2 + (int)((h >> 16) & 3U);
        const int oy = cy * G + 2 + (int)((h >> 20) & 3U);
        const int oz = cz * G + 2 + (int)((h >> 24) & 3U);
        const float dx = (float)(x - ox), dy = (float)(yb - oy) * 1.2f, dz = (float)(z - oz);
        const float r = o.size * (0.75f + 0.5f * hashf(x, yb, z));
        if (dx * dx + dy * dy + dz * dz <= r * r) {
            return o.material;
        }
    }
    return base;
}

static int stone_at(const GenParams &p, const BColumn &c, uint32_t seed, int x, int yb, int z,
        const CaveBiomeDef *cb) {
    const float rel_m = (float)yb * BRICK_M - p.sea_m;
    // An underground biome's rock (Docs/TerrainGen2.md 3) in place of the
    // column's, and its deep rock in place of the deep bands'.
    int base = cb != nullptr && cb->stone > 0 ? cb->stone : c.stone;
    // Deep bands: the lowest band whose top is above this brick wins. The
    // boundary is jittered a brick so it is not a ruled line.
    float best_top = 1e9f;
    const float jitter = (hashf(x, yb, z) - 0.5f) * BRICK_M * 2.0f;
    for (const DeepBand &band : p.bands) {
        if (band.enabled && rel_m + jitter < band.top_m && band.top_m < best_top) {
            best_top = band.top_m;
            base = cb != nullptr && cb->deep > 0 ? cb->deep : band.material;
        }
    }
    if (base == MAT_TERRA_ORANGE) {
        // Badlands: horizontal stripes, by absolute height so they line up
        // across a whole mesa.
        static const int STRIPES[8] = { MAT_TERRA_ORANGE, MAT_TERRA_ORANGE, MAT_TERRA_CREAM,
                MAT_TERRA_ORANGE, MAT_TERRA_RED, MAT_CLAY, MAT_TERRA_ORANGE, MAT_TERRA_CREAM };
        const int s = (int)(hash3(fdiv(yb, 2), 0, (int)seed) & 7U);
        return STRIPES[s];
    }
    if (base != MAT_STONE && base != MAT_DARK_STONE) {
        return cb != nullptr ? ore_or(p, seed, x, yb, z, base, cb->ores) : base;
    }
    if (p.stone_patches > 0.0f) {
        // The patches' two noises from the caves' coarse grid (CaveAt):
        // blotches 9-14 m across.
        const CaveAt fv(p, seed, x, yb, z);
        const float n = fv[CF_P1];
        const float t = 0.78f - 0.22f * p.stone_patches;
        if (n > t) {
            base = MAT_GRANITE;
        } else if (n < -t) {
            base = MAT_DIORITE;
        } else if (base == MAT_STONE
                && fv[CF_P2] > 0.70f - 0.15f * p.stone_patches) {
            base = MAT_GRAVEL;
        }
    }
    return ore_or(p, seed, x, yb, z, base, cb != nullptr ? cb->ores : 1.0f);
}

/// Sealed against the sea (MineWater.md 9): under the sea course, a column
/// that is sea floor or low shore keeps its caves and ravines shut, so no
/// cave air lies under or beside sea water (a "water wall" until woken).
/// A cliff higher than this over the sea can still open a cave to it.
static inline bool sea_sealed(const GenParams &p, const BColumn &c, int yb) {
    return p.water && yb <= fbrick(p.sea_m) + 1
            && c.sb_raw <= fbrick(p.sea_m) + fbrick(p.cave_min_depth_m) + 3;
}

namespace {
/// Cave air as the noise cuts it, kept a thread: the covers, the slivers rule
/// and the spikes ask a cell's neighbours above and below, and a tile reads
/// its columns bottom to top, so the next cell's answer is mostly known.
struct CaveMemoE {
    int x = INT_MIN, y = 0, z = 0;
    uint32_t seed = 0, epoch = 0;
    const GenParams *p = nullptr;
    bool v = false;
};
thread_local CaveMemoE *t_cave_memo = nullptr;
} // namespace

/// Kept shut whatever is dug: against the sea, under a trail's bed, a river's
/// or a lake's, and a rill's bricks.
static bool cave_sealed(const GenParams &p, const BColumn &c, int yb) {
    const int cdepth = c.sb_raw - yb;
    return (sea_sealed(p, c, yb) && !c.dsea) || (c.trail && cdepth <= 6) || (c.lake && cdepth <= 4) || (c.rill_near && yb > c.sb - 4);
}

/// What the player dug at a cell: 1 out, -1 filled, 0 nothing (or sealed).
static inline int design_dug(const GenParams &p, const BColumn &c, int x, int yb, int z) {
    if (!c.dtunnel || p.design == nullptr || cave_sealed(p, c, yb)) {
        return 0;
    }
    return p.design->dug(((float)x + 0.5f) * STUD_M, ((float)yb + 0.5f) * BRICK_M, ((float)z + 0.5f) * STUD_M);
}

/// Opened by the design. (A jagged brick may stand over the noise's top: it
/// goes too.)
static bool player_dug(const GenParams &p, const BColumn &c, int x, int yb, int z) {
    return design_dug(p, c, x, yb, z) > 0;
}

static bool cave_raw(const GenParams &p, const BColumn &c, uint32_t seed, int x, int yb, int z,
        const CaveMods *known) {
    const int cdepth = c.sb_raw - yb;
    // (A dug tunnel may take the top course: that is its mouth.)
    if (cdepth < (c.dtunnel ? 0 : 1) || (sea_sealed(p, c, yb) && !c.dsea)) {
        return false;
    }
    if (c.trail && cdepth <= 6) {
        return false;   // a trail's bed: no cave or ravine breaks it
    }
    // Sealed under a river's channel and banks, and a lake's bowl: water
    // over a cave roof would pour in (TerrainGen2.md 5).
    if (c.lake && cdepth <= 4) {
        return false;
    }
    // And under a rill's bricks (TerrainGen2.md 17), from the column's top:
    // a bed the whole bricks took can lie a few courses under the noise's.
    if (c.rill_near && yb > c.sb - 4) {
        return false;
    }
    const int dug = design_dug(p, c, x, yb, z);
    if (dug != 0) {
        return dug > 0;
    }
    if (c.dsea && sea_sealed(p, c, yb)) {
        return false;   // beside a sea cave the noise's caves are sealed as ever
    }
    if (c.dcaves <= 0.0f || cdepth <= 0) {
        return false;
    }
    if (t_cave_memo == nullptr) {
        t_cave_memo = thread_cache_new_array<CaveMemoE>(4096);
    }
    const uint32_t ep = gen_ep();
    CaveMemoE &e = t_cave_memo[((uint32_t)x * 73856093u ^ (uint32_t)yb * 83492791u ^ (uint32_t)z * 19349663u) & 4095u];
    if (e.x == x && e.y == yb && e.z == z && e.seed == seed && e.epoch == ep && e.p == &p) {
        return e.v;
    }
    const CaveMods m = known != nullptr ? *known : cave_mods(p, c, seed, x, yb, z);
    e.v = cave_cell(p, seed, x, yb, z, (float)cdepth * BRICK_M, m);
    e.x = x;
    e.y = yb;
    e.z = z;
    e.seed = seed;
    e.epoch = ep;
    e.p = &p;
    return e.v;
}

/// Cave air as the world has it: the noise's, less the slivers (air one brick
/// tall with rock over and under it) when the setting says so.
static bool cave_open(const GenParams &p, const BColumn &c, uint32_t seed, int x, int yb, int z,
        const CaveMods *known) {
    if (!cave_raw(p, c, seed, x, yb, z, known)) {
        return false;
    }
    return !p.cave_slivers || cave_raw(p, c, seed, x, yb - 1, z, nullptr) || cave_raw(p, c, seed, x, yb + 1, z, nullptr);
}

/// SPIKES (dripstone, icicles, crystals): on a 2x2-stud spot that has one, a
/// spike hangs from the cave's ceiling or stands on its floor; one stud of
/// the four reaches the full length, the others half (a taper). True: cave
/// air at (x, yb, z) is spike.
static bool spike_at(const GenParams &p, const BColumn &c, uint32_t seed, int x, int yb, int z,
        const CaveBiomeDef &d) {
    const int sx = fdiv(x, 2), sz = fdiv(z, 2);
    const int stud = (x - sx * 2) + 2 * (z - sz * 2);
    const int most = std::max(d.spike_len, 1);
    const uint32_t h = hash3(sx * 31 + 7, (int)(seed & 0xffffU) ^ 0x51CE, sz * 17 - 3);
    if ((float)(h & 0xffU) < d.spikes * 256.0f) {
        const int len = 1 + (int)((h >> 8) % (uint32_t)most);
        const int reach = (int)((h >> 4) & 3U) == stud ? len : (len + 1) / 2;
        for (int k = 1; k <= reach; ++k) {
            if (!cave_open(p, c, seed, x, yb + k, z, nullptr)) {
                return c.sb_raw - (yb + k) > 0;   // rock over it, not the sky
            }
        }
    }
    const uint32_t g = hash3(sx * 13 - 1, (int)(seed >> 16) ^ 0x2B07, sz * 29 + 5);
    if ((float)(g & 0xffU) < d.spikes * 0.7f * 256.0f) {
        const int len = 1 + (int)((g >> 8) % (uint32_t)most);
        const int reach = (int)((g >> 4) & 3U) == stud ? len : (len + 1) / 2;
        for (int k = 1; k <= reach; ++k) {
            if (!cave_open(p, c, seed, x, yb - k, z, nullptr)) {
                return true;
            }
        }
    }
    return false;
}

namespace {
/// The columns the flood barrier reads beside a cell, kept a thread.
struct FloodCol {
    int x = INT_MIN, z = 0;
    uint32_t seed = 0, epoch = 0;
    const GenParams *p = nullptr;
    BColumn c;
};
thread_local FloodCol *t_fcols = nullptr;
} // namespace

static const BColumn &flood_column(const GenParams &p, uint32_t seed, int x, int z) {
    if (t_fcols == nullptr) {
        t_fcols = thread_cache_new_array<FloodCol>(512);
    }
    const uint32_t ep = gen_ep();
    FloodCol &e = t_fcols[((uint32_t)x * 73856093u ^ (uint32_t)z * 19349663u) & 511u];
    if (e.x != x || e.z != z || e.seed != seed || e.epoch != ep || e.p != &p) {
        e.c = biome_column(p, seed, x, z);
        e.x = x;
        e.z = z;
        e.seed = seed;
        e.epoch = ep;
        e.p = &p;
    }
    return e.c;
}

/// Flood water at (x, yb, z) -- cave air under its region's table -- that
/// would touch dry air beside or under it: rock instead (FLOODED CAVES).
/// Dry air: open air (at or over a column's top band, to be safe), or cave
/// air over its own region's table. A spike counts as air: a barrier more.
static bool flood_barrier(const GenParams &p, const BColumn &c, uint32_t seed, int x, int yb, int z) {
    static const int D[5][3] = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 0, 1 }, { 0, 0, -1 }, { 0, -1, 0 } };
    for (const auto &d : D) {
        const int nx = x + d[0], ny = yb + d[1], nz = z + d[2];
        const BColumn &nc = (d[0] == 0 && d[2] == 0) ? c : flood_column(p, seed, nx, nz);
        if (ny >= nc.sb - nc.amp || nc.sb_raw - ny <= 0) {
            return true;
        }
        if (!cave_open(p, nc, seed, nx, ny, nz, nullptr)) {
            continue;   // rock
        }
        if (ny > flood_level_at(p, seed, nx, ny, nz) || (nc.dtunnel && player_dug(p, nc, nx, ny, nz))) {
            return true;
        }
    }
    return false;
}

/// The cell as the noise makes it. `skip_cave`: as if no cave were cut here
/// (a brick sticking out: its material); `cave_air`, when given, says a cave
/// cut it.
static int biome_cell_raw(const GenParams &p, const BColumn &c, uint32_t seed, int x, int yb, int z,
        bool skip_cave, bool *cave_air) {
    if (yb > c.sb + c.amp) {
        return MAT_AIR;
    }
    const int bed = fbrick(p.sea_m + p.bedrock_m);
    if (yb <= bed) {
        return MAT_BEDROCK;
    }
    if (yb <= bed + 2 && hashf(x, yb, z) < (float)(bed + 3 - yb) / 3.0f) {
        return MAT_BEDROCK;
    }
    if (c.amp > 0 && yb >= c.sb - c.amp) {
        if (design_dug(p, c, x, yb, z) > 0) {
            if (cave_air != nullptr) {
                *cave_air = true;
            }
            return MAT_AIR;
        }
        // The overhang band: density falls with height, 3D noise pushes it
        // about, so a cliff face leans out over itself and is undercut.
        const float fh = STUD_M / 6.0f, fv = BRICK_M / 4.0f;
        // On the ground's grid (TerrainGen2.md 24): the 2x2 block's noise.
        const int gx = p.ground_grid == 2 ? (x & ~1) : x, gz = p.ground_grid == 2 ? (z & ~1) : z;
        auto dens = [&](int y) {
            return (float)(c.sb - y) / (float)c.amp
                    + value_noise3((float)gx * fh, (float)y * fv, (float)gz * fh, seed + 1111U) * 1.6f;
        };
        if (dens(yb) <= 0.0f) {
            return MAT_AIR;
        }
        const bool exposed = yb + 1 > c.sb + c.amp || dens(yb + 1) <= 0.0f;
        if (exposed) {
            return biome_top(c);
        }
        return stone_at(p, c, seed, x, yb, z);
    }
    const int depth = c.sb - yb;
    // The caves by the noise's top (the jagged surface does not move them).
    const int cdepth = c.sb_raw - yb;
    // The underground biome (Docs/TerrainGen2.md 3): its cave families, rock,
    // covers and spikes.
    CaveMods cm;
    if (cdepth > 0) {
        cm = cave_mods(p, c, seed, x, yb, z);
    }
    if (c.dtunnel && cdepth < 0 && !skip_cave && player_dug(p, c, x, yb, z)) {
        if (cave_air != nullptr) {
            *cave_air = true;
        }
        return MAT_AIR;   // a jagged brick over the noise's top
    }
    const CaveBiomeDef *cb = cm.def;
    if (!skip_cave && cdepth >= (c.dtunnel ? 0 : 1) && cave_open(p, c, seed, x, yb, z, &cm)) {
        if (cb != nullptr && cb->spike > 0 && cb->spikes > 0.0f && spike_at(p, c, seed, x, yb, z, *cb)) {
            return cb->spike;
        }
        const int flv = flood_level_at(p, seed, x, yb, z);
        if (flv != INT_MIN && yb <= flv && !(c.dtunnel && player_dug(p, c, x, yb, z)) && flood_barrier(p, c, seed, x, yb, z)) {
            return stone_at(p, c, seed, x, yb, z, cb);
        }
        if (cave_air != nullptr) {
            *cave_air = true;
        }
        return MAT_AIR;
    }
    if (c.dtunnel && !skip_cave && p.design != nullptr && cdepth > 0) {
        const int m = p.design->dug_floor(((float)x + 0.5f) * STUD_M, ((float)yb + 0.5f) * BRICK_M, ((float)z + 0.5f) * STUD_M);
        if (m > 0 && cave_open(p, c, seed, x, yb + 1, z, nullptr)) {
            return m;
        }
    }
    if (depth == 0) {
        return biome_top(c);
    }
    if (depth <= c.under_d) {
        return c.under;
    }
    if (depth <= c.under_d + c.under2_d) {
        return c.under2;
    }
    if (cb != nullptr && !skip_cave && (cb->floor > 0 || cb->ceiling > 0)
            && hashf(x * 11 + 3, yb, z * 7 - 1) < cb->cover) {
        // Covers: moss, dripstone, ice... on the rock round a cave.
        if (cb->floor > 0 && cdepth > 1 && cave_open(p, c, seed, x, yb + 1, z, nullptr)) {
            return cb->floor;
        }
        if (cb->ceiling > 0 && cave_open(p, c, seed, x, yb - 1, z, nullptr)) {
            return cb->ceiling;
        }
    }
    return stone_at(p, c, seed, x, yb, z, cb);
}

namespace {
/// The columns a sampler lends (ColumnLoan): plain, so no first-use check.
struct Loan {
    const BColumn *cols;
    int x0, z0, span;
    uint32_t seed;
};
thread_local Loan t_loan = { nullptr, 0, 0, 0, 0 };
} // namespace

ColumnLoan::ColumnLoan(const BColumn *cols, int x0, int z0, int span, uint32_t seed)
        : cols_(t_loan.cols), x0_(t_loan.x0), z0_(t_loan.z0), span_(t_loan.span), seed_(t_loan.seed) {
    t_loan = Loan{ cols, x0, z0, span, seed };
}

ColumnLoan::~ColumnLoan() {
    t_loan = Loan{ cols_, x0_, z0_, span_, seed_ };
}

namespace {
/// The columns the jagged rule reads round a cell, kept a thread (a tile's
/// cells ask their neighbours' again and again).
struct JagColumns {
    struct E { int x = INT_MIN, z = 0; uint32_t seed = 0, epoch = 0; BColumn c; };
    E e[4096];
    const BColumn &at(const GenParams &p, uint32_t seed, int x, int z) {
        const Loan &l = t_loan;
        if (l.cols != nullptr && l.seed == seed && (unsigned)(x - l.x0) < (unsigned)l.span
                && (unsigned)(z - l.z0) < (unsigned)l.span) {
            return l.cols[(size_t)(z - l.z0) * l.span + (x - l.x0)];
        }
        const uint32_t ep = gen_ep();
        E &s = e[((uint32_t)x * 73856093u ^ (uint32_t)z * 19349663u) & 4095u];
        if (s.x != x || s.z != z || s.seed != seed || s.epoch != ep) {
            s.c = biome_column(p, seed, x, z);
            s.x = x;
            s.z = z;
            s.seed = seed;
            s.epoch = ep;
        }
        return s.c;
    }
};

/// What a cell is to the jagged rule: air a cave cut, wall the rule may cut
/// (under the top course, below the overhang band, over the bedrock's band,
/// not sealed against the sea), or neither -- a brick with any such cell is
/// left as the noise has it (no notch in the surface, an overhang, the
/// bedrock or under the sea).
enum JagClass { J_OUT = 0, J_WALL = 1, J_CAVE = 2 };
/// The params' courses the rule asks of every cell, worked out once a call.
struct JagLines {
    int bed2;      ///< the bedrock's band's top course
    int seal_hi;   ///< sealed against the sea: at or under this course...
    int seal_sb;   ///< ...in a column whose top is at or under this one
    explicit JagLines(const GenParams &p)
            : bed2(fbrick(p.sea_m + p.bedrock_m) + 2),
              seal_hi(p.water ? fbrick(p.sea_m) + 1 : INT_MIN),
              seal_sb(fbrick(p.sea_m) + fbrick(p.cave_min_depth_m) + 3) {}
    bool outside(const BColumn &c, int yb) const {
        return yb >= c.sb || (c.amp > 0 && yb >= c.sb - c.amp) || yb <= bed2;
    }
};
int jag_class(const GenParams &p, const JagLines &L, const BColumn &c, uint32_t seed, int x, int yb, int z,
        int *mat) {
    bool cave = false;
    const int m = biome_cell_raw(p, c, seed, x, yb, z, false, &cave);
    *mat = m;
    if (m == MAT_AIR) {
        return cave ? J_CAVE : J_OUT;
    }
    if (L.outside(c, yb) || (yb <= L.seal_hi && c.sb_raw <= L.seal_sb)) {
        return J_OUT;
    }
    return J_WALL;
}

/// Each pattern brick's answer, kept a thread, with every cell's material:
/// `d` 1 whole (sticks out), -1 cut out whole (a notch), 0 as the noise has
/// it. A function of the brick's place and size and the generator alone, so
/// every cell of it agrees. The cells' materials are read once, a brick (a
/// tile's columns ask a brick's cells from several columns and rows).
constexpr int JAG_KEEP = 64;   ///< a brick of more cells keeps its answer only
struct JagBrick {
    int x = INT_MIN, c = 0, z = 0;
    uint32_t dims = 0, seed = 0, epoch = 0;
    int8_t d = 0;
    bool kept = false;
    uint8_t mat[JAG_KEEP];
};
/// A thread's kept columns and bricks (~1.1 MB), made on its first jagged
/// cell. Held by a plain pointer: a thread_local with a constructor is
/// checked for its first use on every access, and the generator asks this
/// for every cell under the ground.
/// The brick last found at each course (a tile's columns are read bottom
/// to top, column after column: the next column's cell at a course is
/// mostly in the same brick) -- no library and no hash for it.
struct JagMemo {
    int bx = 0, bc = 0, bz = 0, sx = 0, sh = 0, sz = 0;
    uint32_t dims = 0, seed = 0, epoch = 0;
    const JagBrick *e = nullptr;
};
struct JagThread {
    JagColumns cols;
    JagBrick bricks[8192];
    JagMemo memo[128];
};
thread_local JagThread *t_jag = nullptr;
inline JagThread &jag_thread() {
    if (t_jag == nullptr) {
        t_jag = thread_cache_new<JagThread>();
    }
    return *t_jag;
}

const JagBrick &jag_brick(JagThread &t, const GenParams &p, const JagLines &L, uint32_t seed, int bx, int bc,
        int bz, int sx, int sh, int sz) {
    const uint32_t ep = gen_ep();
    const uint32_t dims = (uint32_t)sx | ((uint32_t)sz << 8) | ((uint32_t)sh << 16);
    JagBrick &s = t.bricks[((uint32_t)bx * 73856093u ^ (uint32_t)bz * 19349663u
            ^ (uint32_t)bc * 83492791u) & 8191u];
    if (s.x == bx && s.c == bc && s.z == bz && s.dims == dims && s.seed == seed && s.epoch == ep) {
        return s;
    }
    const int n = sx * sz * sh;
    s.kept = n <= JAG_KEEP;
    uint8_t cls[JAG_KEEP];
    int cave = 0, wall = 0;
    bool out = false;
    for (int iz = bz; iz < bz + sz; ++iz) {
        for (int ix = bx; ix < bx + sx; ++ix) {
            const BColumn &nc = t.cols.at(p, seed, ix, iz);
            for (int cc = bc; cc < bc + sh; ++cc) {
                int m = MAT_AIR;
                const int k = jag_class(p, L, nc, seed, ix, cc, iz, &m);
                if (s.kept) {
                    const int i = ((cc - bc) * sz + (iz - bz)) * sx + (ix - bx);
                    s.mat[i] = (uint8_t)m;
                    cls[i] = (uint8_t)k;
                } else if (k == J_OUT) {
                    out = true;   // the answer alone: no need to read on
                    break;
                }
                out = out || k == J_OUT;
                ++(k == J_CAVE ? cave : wall);
            }
            if (out && !s.kept) {
                break;
            }
        }
        if (out && !s.kept) {
            break;
        }
    }
    int d = 0;
    if (!out && cave > 0 && wall > 0) {
        // Mostly wall: whole, sticking out. Mostly air: cut out. Half and
        // half: either, by the brick.
        const int all = cave + wall;
        d = cave * 2 < all ? 1 : cave * 2 > all ? -1 : ((hash3(bx, bc * 7 + 0x1A9, bz) & 1U) ? 1 : -1);
    }
    if (s.kept && d != 0) {
        for (int cc = bc; cc < bc + sh; ++cc) {
            for (int iz = bz; iz < bz + sz; ++iz) {
                for (int ix = bx; ix < bx + sx; ++ix) {
                    const int i = ((cc - bc) * sz + (iz - bz)) * sx + (ix - bx);
                    if (d > 0 && cls[i] == J_CAVE) {
                        s.mat[i] = (uint8_t)biome_cell_raw(p, t.cols.at(p, seed, ix, iz), seed, ix, cc, iz,
                                true, nullptr);
                    } else if (d < 0 && cls[i] == J_WALL) {
                        s.mat[i] = (uint8_t)MAT_AIR;
                    }
                }
            }
        }
    }
    s.x = bx;
    s.c = bc;
    s.z = bz;
    s.dims = dims;
    s.seed = seed;
    s.epoch = ep;
    s.d = (int8_t)d;
    return s;
}
} // namespace

int jag_at(uint32_t seed, int x, int yb, int z) {
    const GenParams &p = gen_params();
    const BColumn c = biome_column(p, seed, x, z);
    bool cave = false;
    const int raw = biome_cell_raw(p, c, seed, x, yb, z, false, &cave);
    const int now = biome_cell(p, c, seed, x, yb, z);
    if (raw == MAT_AIR && cave && now != MAT_AIR) {
        return 1;
    }
    return raw != MAT_AIR && now == MAT_AIR ? -1 : 0;
}

int biome_cell(const GenParams &p, const BColumn &c, uint32_t seed, int x, int yb, int z) {
    // Floating islands (TerrainGen2.md 4): over everything the ground can
    // reach, so no rule below need know them.
    if (c.sky_n > 0 && yb >= c.sky_lo[0]) {
        return sky_cell_mat(c, yb);
    }
    // THE BRICK-JAGGED SURFACE in the overhang band (TerrainRegions.md 15):
    // cell by cell, as the caves'. Outside it the column's top (biome_column)
    // already is the rule's.
    if (c.amp > 0 && yb >= c.sb - c.amp && yb <= c.sb + c.amp + BAND_OVER) {
        const CaveBrickFn fs = surf_fn();
        if (fs != nullptr) {
                    return design_dug(p, c, x, yb, z) > 0 ? MAT_AIR : band_cell(fs, p, c, seed, x, yb, z);
        }
    }
    const CaveBrickFn f = g_cave.load(std::memory_order_relaxed);
    // JAGGED CAVES (Docs/TerrainRegions.md 14.9): a cave edge's pattern
    // brick stands whole (mostly wall) or is cut out whole (mostly air).
    // Every reader of the generator agrees, being this function. A cell the
    // rule never touches (over the top course, the overhang band, bedrock)
    // asks no brick.
    if (f == nullptr) {
        return biome_cell_raw(p, c, seed, x, yb, z, false, nullptr);
    }
    const JagLines L(p);
    if (L.outside(c, yb)) {
        return biome_cell_raw(p, c, seed, x, yb, z, false, nullptr);
    }
    JagThread &t = jag_thread();
    const uint32_t ep = gen_ep();
    JagMemo &mm = t.memo[yb & 127];
    const JagBrick *e = mm.e;
    if (e != nullptr && mm.epoch == ep && mm.seed == seed && x >= mm.bx && x < mm.bx + mm.sx && z >= mm.bz
            && z < mm.bz + mm.sz && yb >= mm.bc && yb < mm.bc + mm.sh && e->x == mm.bx && e->c == mm.bc
            && e->z == mm.bz && e->dims == mm.dims && e->epoch == ep && e->seed == seed) {
        // the same brick as the last cell asked at this course
    } else {
        int bx, bc, bz, sx, sh, sz;
        if (!f(x, yb, z, bx, bc, bz, sx, sh, sz) || sx * sz * sh < 2) {
            return biome_cell_raw(p, c, seed, x, yb, z, false, nullptr);
        }
        e = &jag_brick(t, p, L, seed, bx, bc, bz, sx, sh, sz);
        mm.bx = bx;
        mm.bc = bc;
        mm.bz = bz;
        mm.sx = sx;
        mm.sh = sh;
        mm.sz = sz;
        mm.dims = e->dims;
        mm.seed = seed;
        mm.epoch = ep;
        mm.e = e;
    }
    const JagBrick &b = *e;
    if (b.kept) {
        return b.mat[((yb - mm.bc) * mm.sz + (z - mm.bz)) * mm.sx + (x - mm.bx)];
    }
    int m = MAT_AIR;
    const int k = jag_class(p, L, c, seed, x, yb, z, &m);
    if (b.d > 0 && k == J_CAVE) {
        return biome_cell_raw(p, c, seed, x, yb, z, true, nullptr);
    }
    return b.d < 0 && k == J_WALL ? MAT_AIR : m;
}

// --- the previews: the map and the 3D view (Docs/WorldDesigner.md) ------------------

uint32_t new_preview_mark() {
    static std::atomic<uint32_t> n{ 1 };
    return 0x80000000U | (n.fetch_add(1) & 0x7FFFFFFFU);
}

GenScope::GenScope(uint32_t mark, bool no_rivers)
        : salt_(t_ep_salt), surf_(t_no_surf), rills_(t_no_rills), rivers_(t_no_rivers) {
    t_ep_salt = mark;
    t_no_surf = true;
    // Never rills: a patch is 256 studs and ~25 ms, and a 256-wide map at
    // step 24 touches ~576 of them (15 s on opening the world menu,
    // 2026-12-22); a rill's cut is a stud or two, too fine for any map pixel.
    t_no_rills = true;
    t_no_rivers = no_rivers;
}

GenScope::~GenScope() {
    t_ep_salt = salt_;
    t_no_surf = surf_;
    t_no_rills = rills_;
    t_no_rivers = rivers_;
}

float base_ground_m(const GenParams &p, uint32_t seed, int x, int z) {
    float h = 0.0f;
    column_base(p, seed, x, z, &h);
    return h;
}

BColumn plain_column(const GenParams &p, uint32_t seed, int x, int z) { return smooth_column(p, seed, x, z); }

bool standing_water(const GenParams &p, uint32_t seed, int x, int z) {
    const NoRills plain;
    const BColumn c = smooth_column(p, seed, x, z);
    return c.pond || (c.chan && c.river != INT_MIN) || (c.lake && !c.chan && c.river == INT_MIN && c.biome != B_RIVER);
}

bool sea_cave_water(const GenParams &p, int x, int yb, int z) {
    return p.design != nullptr && p.design->any_sea && p.water && yb < (int)std::llround(p.sea_m / BRICK_M)
            && p.design->sea_wet(((float)x + 0.5f) * STUD_M, ((float)yb + 0.5f) * BRICK_M, ((float)z + 0.5f) * STUD_M);
}

int design_spring(const GenParams &p, int x, int z) {
    if (p.design == nullptr || p.design->springs.empty()) {
        return INT_MIN;
    }
    auto it = p.design->springs.find(Design::key(x, z));
    return it == p.design->springs.end() ? INT_MIN : it->second;
}

static inline void put_colour(uint8_t *rgb, const Color &c) {
    rgb[0] = (uint8_t)clampf(c.r * 255.0f, 0.0f, 255.0f);
    rgb[1] = (uint8_t)clampf(c.g * 255.0f, 0.0f, 255.0f);
    rgb[2] = (uint8_t)clampf(c.b * 255.0f, 0.0f, 255.0f);
}

int preview_cell(const GenParams &p, const BColumn &c, uint32_t seed, int x, int yb, int z, uint8_t *rgb) {
    static const Color WATER(0.18f, 0.45f, 0.85f), DEEP(0.10f, 0.30f, 0.70f);
    for (int k = 0; k < c.sky_n; ++k) {
        if (yb >= c.sky_lo[k] && yb <= c.sky_hi[k]) {
            put_colour(rgb, filament_colour(material_filament(sky_cell_mat(c, yb))));
            return PV_ISLAND;
        }
    }
    if (yb > c.sb + c.amp) {
        const bool sea = p.water && c.basin && yb < fbrick(p.sea_m);
        if (sea || (c.river != INT_MIN && yb <= c.river) || (c.lake && c.river == INT_MIN && !c.chan
                && yb <= lake_level_at(p, seed, x, z))) {
            put_colour(rgb, WATER);
            return PV_WATER;
        }
        return PV_SKY;
    }
    bool cave = false;
    const int m = biome_cell_raw(p, c, seed, x, yb, z, false, &cave);
    if (m == MAT_AIR) {
        if (!cave) {
            return PV_SKY;   // under an overhang
        }
        if (c.dsea && sea_cave_water(p, x, yb, z)) {
            put_colour(rgb, WATER);
            return PV_WATER;
        }
        const int flood = flood_level_at(p, seed, x, yb, z);
        if (flood != INT_MIN && yb <= flood && !(c.dtunnel && player_dug(p, c, x, yb, z))) {
            put_colour(rgb, DEEP);
            return PV_CAVE_WATER;
        }
        const int id = cave_biome_at(p, c, seed, x, yb, z);
        return PV_CAVE + 1 + id;   // its colour is the view's own, by biome
    }
    put_colour(rgb, filament_colour(material_filament(m)));
    if (m == MAT_BEDROCK) {
        return PV_BEDROCK;
    }
    if (c.trail && yb == c.sb) {
        return PV_TRAIL;
    }
    if (c.sb - yb <= c.under_d) {
        return PV_SOIL;
    }
    for (const OreDef &o : p.ores) {
        if (o.material == m) {
            return PV_ORE;
        }
    }
    return PV_ROCK;
}

void preview_map(const GenParams &p, uint32_t seed, int cx, int cz, int w, int h, int step, int mode, float depth_m,
        uint8_t *px) {
    const int sea_b = fbrick(p.sea_m);
    std::vector<int> prev((size_t)w, 0);
    for (int j = 0; j < h; ++j) {
        int left = 0;
        for (int i = 0; i < w; ++i) {
            const int x = cx + (i - w / 2) * step;
            const int z = cz + (j - h / 2) * step;
            const BColumn c = biome_column(p, seed, x, z);
            const bool isle = c.sky_n > 0 && mode != 2;
            const int top_b = isle ? c.sky_hi[c.sky_n - 1] : c.sb;
            const size_t k = ((size_t)j * w + i) * 3;
            if (mode == 2) {
                uint8_t rgb[3] = { 0, 0, 0 };
                const int kind = preview_cell(p, c, seed, x, c.sb - std::max(1, fbrick(depth_m)), z, rgb);
                Color col;
                if (kind == PV_CAVE) {
                    col = Color(0.78f, 0.78f, 0.80f);
                } else if (kind > PV_CAVE) {
                    col = cave_biome_colour(p, kind - PV_CAVE - 1);
                } else if (kind == PV_CAVE_WATER || kind == PV_WATER) {
                    col = Color(0.15f, 0.40f, 0.90f);
                } else {
                    // Rock: dark, tinted by the biome its caves would be.
                    const int id = cave_biome_at(p, c, seed, x, c.sb - std::max(1, fbrick(depth_m)), z);
                    col = id < 0 ? Color(0.12f, 0.12f, 0.13f) : Color(0.12f, 0.12f, 0.13f).lerp(cave_biome_colour(p, id), 0.28f);
                }
                put_colour(px + k, col);
                continue;
            }
            Color col;
            if (mode == 1) {
                col = filament_colour(p.biomes[(size_t)c.biome].map_colour);
                if (isle) {
                    col = col.lerp(Color(1, 1, 1), 0.45f);   // islands over the biome, pale
                }
            } else {
                col = filament_colour(material_filament(isle ? c.sky_top[c.sky_n - 1] : biome_top(c)));
            }
            if (c.river != INT_MIN && !isle) {
                col = Color(0.18f, 0.45f, 0.85f);   // a river or a network lake
            }
            // Hill shade from the neighbours already drawn (north-west light).
            float shade = 1.0f;
            if (i > 0 && j > 0) {
                const float slope = (float)((top_b - left) + (top_b - prev[(size_t)i]));
                shade = clampf(1.0f + slope * 0.06f * (4.0f / (float)step), 0.55f, 1.35f);
            }
            if (c.basin) {
                shade *= clampf(1.0f - (float)(sea_b - top_b) * 0.012f, 0.55f, 1.0f);
            }
            left = top_b;
            prev[(size_t)i] = top_b;
            put_colour(px + k, Color(col.r * shade, col.g * shade, col.b * shade));
        }
    }
}

/// The underground biomes' colours in the previews: bright and far apart,
/// not their rocks' (WorldPreview hands the same to the 3D view).
Color cave_biome_colour(const GenParams &p, int id) {
    static const struct { const char *name; float r, g, b; } OWN[] = {
        { "Lush Caves", 0.31f, 0.75f, 0.27f }, { "Dripstone Caves", 0.80f, 0.59f, 0.37f },
        { "Crystal Caves", 0.75f, 0.47f, 0.92f }, { "Fungal Caves", 0.84f, 0.27f, 0.27f },
        { "Ice Caves", 0.59f, 0.86f, 0.98f }, { "Flooded Caves", 0.16f, 0.43f, 0.86f },
        { "Magma Depths", 1.0f, 0.47f, 0.08f }, { "Deep Dark", 0.10f, 0.42f, 0.46f },
    };
    if (id < 0 || id >= (int)p.cave_biomes.size()) {
        return Color(0.62f, 0.62f, 0.65f);
    }
    for (const auto &o : OWN) {
        if (p.cave_biomes[(size_t)id].name == o.name) {
            return Color(o.r, o.g, o.b);
        }
    }
    return filament_colour(p.cave_biomes[(size_t)id].map_colour);
}

PackedByteArray gen_preview(uint32_t seed, const Dictionary &params, int cx, int cz, int w, int h,
        int step, int mode) {
    PackedByteArray out;
    w = std::max(w, 1);
    h = std::max(h, 1);
    step = std::max(step, 1);
    out.resize((int64_t)w * h * 3);
    GenParams p = gen_params();
    if (!params.is_empty()) {
        apply_gen_dict(p, params);
    }
    // No river networks for a zoomed-out map (a whole continent's each, ~0.1 s,
    // and it spans a dozen); zoomed in, a few continents'.
    const GenScope scope(new_preview_mark(), step > 32);
    preview_map(p, seed, cx, cz, w, h, step, mode, 0.0f, out.ptrw());
    return out;
}

} // namespace brick
