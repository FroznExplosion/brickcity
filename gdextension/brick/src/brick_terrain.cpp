#include <array>
#include <map>
#include "brick_terrain.h"
#include "brick_fluid.h"
#include "brick_cave_sight.h"
#include "terrain_biomes.h"
#include "world_design.h"
#include "terrain_bond.h"
#include "terrain_fit.h"

#include <shared_mutex>
#include <mutex>
#include <condition_variable>
#include <thread>
#include <godot_cpp/classes/time.hpp>
#include <godot_cpp/classes/mesh.hpp>
#include <godot_cpp/classes/physics_server3d.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>

#include <algorithm>
#include <cstring>
#include <atomic>
#include <cmath>
#include <functional>
#include <memory>
#include <optional>
#include <unordered_map>
#include <unordered_set>
#include <set>
#include <deque>
#include <climits>

using namespace godot;

namespace brick {

// --- noise -----------------------------------------------------------------

static inline float fade(float t) {
    // Quintic. A cubic fade leaves second-derivative discontinuities at the
    // lattice, which show up as faint grid lines once the height is quantised
    // to terraces -- the quantisation amplifies exactly the artefact a cubic
    // has.
    return t * t * t * (t * (t * 6.0f - 15.0f) + 10.0f);
}

static inline float grad01(int ix, int iy, uint32_t seed) {
    return hashf(ix, iy, (int32_t)seed) * 2.0f - 1.0f;
}

float value_noise(float x, float y, uint32_t seed) {
    const float fx = std::floor(x);
    const float fy = std::floor(y);
    const int ix = (int)fx;
    const int iy = (int)fy;
    const float tx = fade(x - fx);
    const float ty = fade(y - fy);

    const float v00 = grad01(ix, iy, seed);
    const float v10 = grad01(ix + 1, iy, seed);
    const float v01 = grad01(ix, iy + 1, seed);
    const float v11 = grad01(ix + 1, iy + 1, seed);

    const float a = v00 + (v10 - v00) * tx;
    const float b = v01 + (v11 - v01) * tx;
    return a + (b - a) * ty;
}

/// A slow 0..1 field over the ground for the calm ground's choices
/// (TerrainGen2 31): `scale` studs a cell, `salt` a field of its own.
static inline float calm01(uint32_t seed, int x, int z, float scale, uint32_t salt) {
    return 0.5f + 0.5f * value_noise((float)x / scale, (float)z / scale, seed ^ salt);
}

float fbm(float x, float y, uint32_t seed, int octaves, float lacunarity, float gain) {
    float sum = 0.0f;
    float amp = 1.0f;
    float norm = 0.0f;
    float fx = x;
    float fy = y;
    for (int i = 0; i < octaves; ++i) {
        sum += value_noise(fx, fy, seed + (uint32_t)i * 7919U) * amp;
        norm += amp;
        amp *= gain;
        fx *= lacunarity;
        fy *= lacunarity;
    }
    return norm > 0.0f ? sum / norm : 0.0f;
}

static inline int floor_div(int a, int b) {
    const int q = a / b;
    return (a % b != 0 && ((a < 0) != (b < 0))) ? q - 1 : q;
}

float value_noise3(float x, float y, float z, uint32_t seed) {
    const float fx = std::floor(x), fy = std::floor(y), fz = std::floor(z);
    const int ix = (int)fx, iy = (int)fy, iz = (int)fz;
    const float tx = fade(x - fx), ty = fade(y - fy), tz = fade(z - fz);
    float c[8];
    for (int k = 0; k < 8; ++k) {
        c[k] = hashf(ix + (k & 1), iy + ((k >> 1) & 1),
                (int32_t)(seed ^ (uint32_t)(iz + ((k >> 2) & 1)) * 2654435761U)) * 2.0f - 1.0f;
    }
    const float x00 = c[0] + (c[1] - c[0]) * tx;
    const float x10 = c[2] + (c[3] - c[2]) * tx;
    const float x01 = c[4] + (c[5] - c[4]) * tx;
    const float x11 = c[6] + (c[7] - c[6]) * tx;
    const float y0v = x00 + (x10 - x00) * ty;
    const float y1v = x01 + (x11 - x01) * ty;
    return y0v + (y1v - y0v) * tz;
}

// --- the field -------------------------------------------------------------

/// An authored flat spot. See BrickTerrain::add_pad.
struct Pad {
    int x = 0, z = 0;
    int radius = 0;     ///< studs of dead flat, in X
    int radius_z = 0;   ///< and in Z: a pad is a rectangle
    int skirt = 0;      ///< studs of blend back to the natural ground
    float plates = 0.0f;
};
static std::vector<Pad> g_pads;

/// An authored patch of material. See BrickTerrain::add_paint.
struct Paint {
    int x = 0, z = 0, radius = 0, skirt = 0;
    uint8_t mat = 0;
};
static std::vector<Paint> g_paints;

/// Direction TO the sun. Zero means "bake no shadow".
static Vector3 g_sun_dir(0.0f, 0.0f, 0.0f);
/// How far a shadow may reach, in studs, and the step along the ray.
///
/// 64 studs is 22 m: a 12 m hill at a 30-degree sun casts about that far.
/// Two studs a step is half a brick of horizontal resolution, which is finer
/// than the ground it is marching over.
constexpr int SUN_REACH = 64;
constexpr int SUN_STEP = 2;
/// What a shadowed piece is multiplied by. Not black: the sky still lights
/// it, and the ambient term in the shader is doing that job for everything
/// else.
constexpr float SUN_SHADE = 0.62f;

/// Collision heights under a curve are rounded to this, so the greedy merge
/// still has equal values to join. See build_tile.
constexpr float COLLIDE_QUANTUM = PLATE_M * 0.25f;

/// Curved ground. See BrickTerrain::set_smooth_terrain.
static bool g_smooth_terrain = false;
/// Which ground curves. See BrickTerrain::set_smooth_slopes.
static bool g_smooth_slopes = false;
/// Studs a side of one LOW-POLY curve quad. See BrickTerrain::set_curve_step.
static int g_curve_step = 4;
/// Share of curve cells a brick patch starts on. See set_curve_bricks. Off:
/// bricks standing proud of a slope were not what was wanted (18.8) -- the
/// bricks belong flush, in the flat places.
static float g_curve_bricks = 0.0f;
/// On "slopes" ground, the share of level curve cells that take a stud.
constexpr float CURVE_STUD_CHANCE = 0.125f;
/// Plates a stud: broad steepness above which ground curves (18.8).
static float g_curve_slope = 0.15f;
/// SHELVES on slopes ground (Terrain.md 18.8): bricks a level, and the share
/// of each level's rise that is flat shelf. 0 bricks for none.
static float g_shelf_bricks = 4.0f;
static float g_shelf_share = 0.3f;
/// Bumped by every pad edit, so a cache of the field can tell it moved.
static std::atomic<uint32_t> g_pad_gen{ 1 };

namespace smoothcfg {
/// ~67 studs (23 m) a biome patch.
///
/// This was 0.0035 -- a 285-stud patch -- and the whole 160-stud test field
/// then sat INSIDE ONE NOISE CELL, so the "regional" mask was a single
/// constant and 100% of the map came out curved. A mask whose wavelength
/// exceeds the world cannot be a mask. The plate-step mask had exactly the
/// same bug and the same fix; both are measured now rather than asserted.
constexpr float FREQ = 0.015f;
/// Above this the biome asks for curves. value_noise is [-1, 1], so zero is
/// about half the map before steepness gets a say -- and half the map was
/// far too much: curved ground has no PIECES in it, so wherever it went the
/// 2x4s and the smooth tiles went with it, and the ground stopped reading as
/// laid brick. Curves are meant to be the odd hillside, not the default
/// surface. 0.35 puts them on about a quarter of it.
constexpr float BIAS = 0.35f;
/// ...but only where it is not steep. A cliff of stacked courses looks
/// BUILT, and a smooth 45-degree slope is where a heightfield looks most
/// like a heightfield -- so steepness overrules the biome, never the other
/// way round.
///
/// In plates a stud, on the UNQUANTISED surface, and sampled ONCE PER
/// REGION rather than per column.
///
/// Per column it was salt and pepper. Measured on this field the slope is
/// median 0.17 and p90 0.50, so a 0.30 threshold rejected about a third of
/// the columns INSIDE a curved patch -- and each one came back as a single
/// brick standing in the middle of smooth ground. The terrain has to be one
/// thing or the other over an area you can walk across: a smooth hillside,
/// or laid brick.
///
/// 0.45 with a regional sample leaves the gate for ground that is genuinely
/// steep across a whole region, which is where stacked courses look built.
constexpr float MAX_SLOPE = 0.45f;
/// Studs. The block the steepness question is asked about — 2.8 m, a few
/// paces, so a region is never smaller than something you can stand on.
constexpr int REGION = 8;
/// ...and the same test on the QUANTISED surface, in plates, because the
/// continuous one does not know about the plate-step mask: a curve can be
/// gentle and still straddle the boundary where quantisation changes from
/// plates to bricks, and the drawn step there is a whole brick. The probe
/// found a 3-plate cliff under a curve on the first run.
constexpr int MAX_QSTEP = 2;
/// Slopes mode's cliff, in plates a stud, regional: steeper than this is
/// stacked courses. 3.0 is ~50 degrees. It was 1.5, steeper than anything
/// the noise made -- until shelves (18.8) gathered each level's rise into
/// ramps up to twice as steep, and every steep stretch of hillside came out
/// as stacked brick: rows of ledges across the slopes, the "smooth tiles
/// everywhere" the curves were meant to replace. A cliff is for sculpted and
/// dug ground.
constexpr float CLIFF_SLOPE = 3.0f;
}

/// Steepness at a column, in plates a stud: the larger of the two central
/// differences of the unquantised surface.
static float surface_slope(const Field &f, int x, int z) {
    const float dx = (f.raw_plate(x + 1, z) - f.raw_plate(x - 1, z)) * 0.5f;
    const float dz = (f.raw_plate(x, z + 1) - f.raw_plate(x, z - 1)) * 0.5f;
    return std::max(std::abs(dx), std::abs(dz));
}

static int layer_form(int x, int z);
static bool on_pad_flat(int x, int z);
static uint64_t sculpt_gen_now();

/// Steepness of the 8-stud block whose middle is (bx, bz), remembered: the
/// slope rule asks four blocks a column and a tile asks the same few dozen
/// over and over. Direct-mapped, per thread, keyed by the block and by
/// everything that moves the field (seed, sculpt, pads).
static float block_slope(const Field &f, int bx, int bz) {
    struct Slot { int x, z; uint32_t seed, pads; uint64_t sculpt; float v; bool ok; };
    thread_local Slot slots[256] = {};
    const uint32_t pads = g_pad_gen.load(std::memory_order_acquire);
    const uint64_t sculpt = sculpt_gen_now();
    Slot &s = slots[((uint32_t)bx * 73856093u ^ (uint32_t)bz * 19349663u) & 255u];
    if (!s.ok || s.x != bx || s.z != bz || s.seed != f.seed || s.pads != pads
            || s.sculpt != sculpt) {
        s = { bx, bz, f.seed, pads, sculpt, surface_slope(f, bx, bz), true };
    }
    return s.v;
}

/// Steepness for the slope rule: the block slopes, blended bilinearly
/// between block middles. A threshold on that is a smooth CONTOUR -- an
/// organic edge between laid brick and curved ground, not 8-stud squares --
/// and still cannot speckle, because the blend never flips between
/// neighbours the way a per-column slope does (§18.5).
static float regional_slope(const Field &f, int x, int z) {
    const int r = smoothcfg::REGION;
    const int h = r / 2;
    const int x0 = floor_div(x - h, r) * r + h;
    const int z0 = floor_div(z - h, r) * r + h;
    const float tx = (float)(x - x0) / (float)r;
    const float tz = (float)(z - z0) / (float)r;
    const float a = block_slope(f, x0, z0);
    const float b = block_slope(f, x0 + r, z0);
    const float c = block_slope(f, x0, z0 + r);
    const float d = block_slope(f, x0 + r, z0 + r);
    return (a + (b - a) * tx) + ((c + (d - c) * tx) - (a + (b - a) * tx)) * tz;
}

/// How flat the ground is ROUND a block: the steepest of the 3 x 3 blocks
/// centred on it. Laid brick on slopes ground is for ground that is flat
/// across a place -- a hill top, a valley floor, a plain (Terrain.md 18.8) --
/// not every few studs that happen to level off on the way down a hill; a
/// block counts as flat only if its neighbours are too, so a flat patch is
/// never smaller than ~24 studs across.
static float broad_block_slope(const Field &f, int bx, int bz) {
    const int r = smoothcfg::REGION;
    float worst = 0.0f;
    for (int dz = -1; dz <= 1; ++dz) {
        for (int dx = -1; dx <= 1; ++dx) {
            worst = std::max(worst, block_slope(f, bx + dx * r, bz + dz * r));
        }
    }
    return worst;
}

/// broad_block_slope blended between block middles, as regional_slope: a
/// threshold on it is a smooth contour, never squares and never speckle.
static float broad_slope(const Field &f, int x, int z) {
    const int r = smoothcfg::REGION;
    const int h = r / 2;
    const int x0 = floor_div(x - h, r) * r + h;
    const int z0 = floor_div(z - h, r) * r + h;
    const float tx = (float)(x - x0) / (float)r;
    const float tz = (float)(z - z0) / (float)r;
    const float a = broad_block_slope(f, x0, z0);
    const float b = broad_block_slope(f, x0 + r, z0);
    const float c = broad_block_slope(f, x0, z0 + r);
    const float d = broad_block_slope(f, x0 + r, z0 + r);
    return (a + (b - a) * tx) + ((c + (d - c) * tx) - (a + (b - a) * tx)) * tz;
}

/// Curve or bricks, for one column. `qstep` is the largest step to a
/// neighbour on the QUANTISED surface, in plates -- the caller has it to
/// hand, and recomputing it would be four more field evaluations a cell.
static bool smooth_column(const Field &f, int x, int z, int qstep) {
    // SLOPES mode (Terrain.md 18.6): the ground is curved where it slopes
    // and laid brick where it is flat -- the other way round from the biome
    // rule below. What the author painted wins; a pad is somewhere a thing
    // stands, so it is brick; a cliff stays stacked courses.
    //
    // A cliff here is REGIONAL steepness, not the drawn step: where the
    // plate-step mask quantises to whole bricks every terrace edge is a
    // 3-plate step, and the per-column test below bricked all of them --
    // the slope could never curve, and its flat tops came out as lone
    // curved cells. The curve is drawn from the unquantised surface, so a
    // brick step under it is not a wall.
    if (g_smooth_slopes) {
        const int painted = layer_form(x, z);
        if (painted != 0xFF) {
            return painted == 1;
        }
        if (on_pad_flat(x, z)) {
            return false;
        }
        // Broad slope, not regional: brick only where the ground is flat
        // across a place (18.8). The cliff test stays on the block's own
        // slope -- a cliff is a cliff however flat the land above it is.
        const float s = broad_slope(f, x, z);
        return s > g_curve_slope && regional_slope(f, x, z) < smoothcfg::CLIFF_SLOPE;
    }
    // A real cliff stays brick wherever it is. This is per COLUMN because a
    // step of more than two plates is a wall, and a wall is a wall whatever
    // the ground around it is doing.
    if (qstep > smoothcfg::MAX_QSTEP) {
        return false;
    }
    // Steepness, asked once for the whole region: the same answer for every
    // column in an 8-stud block, so it cannot speckle.
    const int bx = floor_div(x, smoothcfg::REGION) * smoothcfg::REGION
            + smoothcfg::REGION / 2;
    const int bz = floor_div(z, smoothcfg::REGION) * smoothcfg::REGION
            + smoothcfg::REGION / 2;
    if (surface_slope(f, bx, bz) > smoothcfg::MAX_SLOPE) {
        return false;
    }
    // The biome boundary stays PER COLUMN, because it is a smooth field and
    // its contour is the organic edge between the two kinds of ground. Only
    // the tests that can flip between neighbours had to become regional.
    return value_noise((float)x * smoothcfg::FREQ, (float)z * smoothcfg::FREQ,
            f.seed + 6197U) > smoothcfg::BIAS;
}

/// Quantise the surface to plates rather than bricks. See set_plate_steps.
static bool g_plate_steps = false;

/// The surface, in PLATES, before quantisation. THE one height function.
///
/// Three scales, because one is a plain and two is a lumpy plain:
///
///   LANDFORM  ~400 studs (140 m), 34 bricks. The hills you walk between.
///   RELIEF    ~100 studs (35 m), 9 bricks. What a hillside is made of.
///   DETAIL    ~29 studs (10 m), 1.5 bricks. Enough to break a terrace edge.
///
/// This was one octave at 7 bricks, which is 2.9 m of total relief — the
/// whole world inside a two-storey building, and it read as flat ground with
/// texture on it. The landform octave is what makes a view distance worth
/// having: at 560 m you can now see something that is not at your eye level.
/// A pad's influence at a column: 1 inside the flat, 0 outside the skirt.
///
/// Chebyshev distance, not Euclidean: a building is a rectangle on a square
/// lattice, and a round pad under a square building leaves corners hanging.
static float pad_weight(const Pad &p, int x, int z) {
    // How far outside the flat RECTANGLE, Chebyshev: 0 inside it.
    const int d = std::max(std::abs(x - p.x) - p.radius, std::abs(z - p.z) - p.radius_z);
    if (d <= 0) {
        return 1.0f;
    }
    if (d >= p.skirt || p.skirt <= 0) {
        return 0.0f;
    }
    const float t = (float)d / (float)p.skirt;
    // Smoothstep, so the skirt meets the natural ground without a crease.
    return 1.0f - (t * t * (3.0f - 2.0f * t));
}

static bool on_pad_flat(int x, int z) {
    for (const Pad &p : g_pads) {
        if (pad_weight(p, x, z) >= 1.0f) {
            return true;
        }
    }
    return false;
}

// --- sculpt ------------------------------------------------------------------
//
// A height offset per stud column, in plates, stored per tile. Tiles bake on
// worker threads while the editor paints, so the map is COPY-ON-WRITE: a
// writer builds a new map (tile pointers copied, touched tiles cloned) and
// publishes it; a reader holds whichever map it loaded for as long as it
// likes. Readers keep a thread-local pointer and reload only when the
// generation moves, so a bake does not touch the shared pointer per column.

struct SculptTile {
    float v[TILE * TILE] = {};
    /// Surface paint (§20.7): material and colour per column, 255 = none.
    uint8_t mat[TILE * TILE];
    uint8_t col[TILE * TILE];
    /// Brick or curve, painted (§18.6): 0 brick, 1 curve, 255 = the rule's.
    uint8_t form[TILE * TILE];
    SculptTile() {
        std::fill(std::begin(mat), std::end(mat), (uint8_t)0xFF);
        std::fill(std::begin(col), std::end(col), (uint8_t)0xFF);
        std::fill(std::begin(form), std::end(form), (uint8_t)0xFF);
    }
};
using SculptMap = std::unordered_map<int64_t, std::shared_ptr<const SculptTile>>;
static std::shared_ptr<const SculptMap> g_sculpt = std::make_shared<SculptMap>();
static std::atomic<uint64_t> g_sculpt_gen{ 1 };
static std::atomic<bool> g_sculpt_any{ false };

static inline int64_t sculpt_key(int tx, int tz) {
    return ((int64_t)tx << 32) ^ (int64_t)(uint32_t)tz;
}

static const SculptMap &sculpt_map() {
    thread_local uint64_t gen = 0;
    thread_local std::shared_ptr<const SculptMap> held;
    const uint64_t now = g_sculpt_gen.load(std::memory_order_acquire);
    if (gen != now) {
        held = std::atomic_load(&g_sculpt);
        gen = now;
    }
    return *held;
}

static const SculptTile *layer_tile(int x, int z, int &i) {
    if (!g_sculpt_any.load(std::memory_order_acquire)) {
        return nullptr;
    }
    const SculptMap &m = sculpt_map();
    const int tx = floor_div(x, TILE);
    const int tz = floor_div(z, TILE);
    auto it = m.find(sculpt_key(tx, tz));
    if (it == m.end()) {
        return nullptr;
    }
    i = (z - tz * TILE) * TILE + (x - tx * TILE);
    return it->second.get();
}

static int layer_material(int x, int z) {
    int i = 0;
    const SculptTile *t = layer_tile(x, z, i);
    return t == nullptr ? 0xFF : t->mat[i];
}

static int layer_colour(int x, int z) {
    int i = 0;
    const SculptTile *t = layer_tile(x, z, i);
    return t == nullptr ? 0xFF : t->col[i];
}

static int layer_form(int x, int z) {
    int i = 0;
    const SculptTile *t = layer_tile(x, z, i);
    return t == nullptr ? 0xFF : t->form[i];
}

static uint64_t sculpt_gen_now() {
    return g_sculpt_gen.load(std::memory_order_acquire);
}

/// Set while reading the field as generated (BrickTerrain::generated_plate).
/// Per thread, so a worker building a tile is not affected.
static thread_local bool t_bare_field = false;
// The last packed_tile's sample time on this thread (terrain_edit_bench_probe:
// build_tile's stage_ms, Docs/HandoffEditCells.md step 0).
static thread_local double t_sample_ms = 0.0;
/// A sample for finding a brick (find_brick): no open-air flood fill, which
/// only the mesher and the colliders read.
static thread_local bool t_sample_lite = false;
static double ms_since(uint64_t t) {
    return (double)(Time::get_singleton()->get_ticks_usec() - t) / 1000.0;
}

static float sculpt_plates(int x, int z) {
    if (t_bare_field || !g_sculpt_any.load(std::memory_order_acquire)) {
        return 0.0f;
    }
    const SculptMap &m = sculpt_map();
    const int tx = floor_div(x, TILE);
    const int tz = floor_div(z, TILE);
    auto it = m.find(sculpt_key(tx, tz));
    if (it == m.end()) {
        return 0.0f;
    }
    return it->second->v[(z - tz * TILE) * TILE + (x - tx * TILE)];
}

float Field::base_plate(int x, int z) const {
    const float landform = fbm((float)x * 0.0025f, (float)z * 0.0025f, seed + 5501U,
            3, 2.0f, 0.5f);
    const float relief = fbm((float)x * 0.010f, (float)z * 0.010f, seed, 3, 2.0f, 0.5f);
    const float detail = value_noise((float)x * 0.035f, (float)z * 0.035f, seed + 977U);
    // fBm over value noise rarely reaches its extremes, so the multipliers
    // are bigger than the nominal range suggests.
    // 90 bricks is 38 m of landform amplitude and gives ~25 m of real
    // relief, because three octaves of fBm over value noise sit well inside
    // their nominal range: 34 measured only 9.8 m across 140 m of ground.
    float bricks = landform * 90.0f + relief * 9.0f + detail * 1.5f + 14.0f;
    // SHELVES (Terrain.md 18.8), on slopes ground only. Laid brick there is
    // for places that are flat ON PURPOSE -- hill tops, valley floors -- and
    // noise has almost none: 2% of the test field is flat across 24 studs.
    // So every `g_shelf_bricks` of height, the first `g_shelf_share` of the
    // rise is held flat and the rest climbs to the next shelf on a
    // smoothstep, flat-in and flat-out so a shelf meets its slope without a
    // crease. Where the land is gentle -- tops and bottoms -- a shelf is wide
    // and the broad-flat rule lays it in brick; on a hillside it is a ledge
    // a few studs wide, too narrow for brick, and the hill stays a curve.
    if (g_smooth_slopes && g_smooth_terrain && g_shelf_bricks > 0.0f) {
        const float k = bricks / g_shelf_bricks;
        const float level = std::floor(k);
        const float t = k - level;
        float u = t <= g_shelf_share ? 0.0f
                : (t - g_shelf_share) / std::max(1.0f - g_shelf_share, 1e-3f);
        u = u * u * (3.0f - 2.0f * u);
        bricks = (level + u) * g_shelf_bricks;
    }
    // Sculpted strokes on the noise, under the pads (§20.6).
    return bricks * (float)PLATES_PER_CELL + sculpt_plates(x, z);
}

// Authored pads last: they are a statement about the world that the noise
// does not get to overrule. `flat` says whether the column ends up on some
// pad's dead-flat part (no later pad's skirt over it).
//
// A pad's FLAT part beats every other pad's skirt: a building stands on its
// pad, and a neighbour's skirt reaching under it tilted 718 of the default
// city's 23,100 footprint columns (§21.8). Two neighbours at different heights
// now meet at the edge of the higher one's flat -- a terrace step, which is
// what a row of buildings on a hillside has.
static float apply_pads(float plates, int x, int z, bool *flat) {
    const Pad *on = nullptr;
    for (const Pad &p : g_pads) {
        const float w = pad_weight(p, x, z);
        if (w >= 1.0f) {
            on = &p;   // the last pad flat here is the one standing here
        } else if (w > 0.0f) {
            plates = plates + (p.plates - plates) * w;
        }
    }
    if (flat != nullptr) {
        *flat = on != nullptr;
    }
    return on != nullptr ? on->plates : plates;
}

float Field::raw_plate(int x, int z) const {
    if (biomes_on()) {
        return (float)((biome_column(seed, x, z).sb + 1) * PLATES_PER_CELL);
    }
    return apply_pads(base_plate(x, z), x, z, nullptr);
}

int Field::top_plate(int x, int z) const {
    // The biome generator (terrain_biomes.h): the top plate anything in the
    // column can be solid at -- its overhang band included -- so every scan
    // down from here still finds the real surface.
    if (biomes_on()) {
        return biome_column(seed, x, z).bound_p;
    }
    // ONE height function, quantised two ways. This used to be a second copy
    // of the expression in `raw_plate` and the two drifted apart the moment
    // the relief changed.
    bool flat = false;
    const float plates = apply_pads(base_plate(x, z), x, z, &flat);
    // ON A PAD the ground's top IS the pad's height, whatever the region
    // would quantise it to: a building's floor is read off the field, and a
    // footprint straddling a plate-step patch and a brick-step one stood a
    // plate on one side and three on the other (§21.8).
    if (flat) {
        return (int)std::lround(plates) - 1;
    }
    // Plate steps are REGIONAL, not global. Everywhere at once cost 60% more
    // triangles and a third of the studs (section 17.23) for a smoothness
    // that only some ground wants; a low-frequency mask puts it on about
    // half the map, in patches big enough to read as terrain rather than as
    // noise.
    // 0.012 is a ~83-stud patch. It was 0.004, a 250-stud one, which is
    // wider than the test field -- so "about half the map" was in fact all
    // of it, every time. Measured now.
    if (g_plate_steps
            && value_noise((float)x * 0.012f, (float)z * 0.012f, seed + 3301U) > 0.0f) {
        return (int)std::floor(plates);
    }
    // Quantised to a whole BRICK: the top plate of the course it lands in.
    const int brick = (int)std::floor(plates / (float)PLATES_PER_CELL);
    return (brick + 1) * PLATES_PER_CELL - 1;
}

int Field::nominal_height(int x, int z) const {
    return floor_div(top_plate(x, z), PLATES_PER_CELL);
}

/// Which painted patch owns a column, or -1.
///
/// The skirt is DITHERED: inside it, a hash of the column decides, with the
/// odds falling off with distance. A blended material would have to be half
/// of two things, and there is no such material; a hard edge would draw a
/// visible circle on the ground. Breaking the boundary up is what a hand
/// would do with a brush.
static int painted_at(int x, int z, uint32_t seed) {
    for (size_t i = 0; i < g_paints.size(); ++i) {
        const Paint &p = g_paints[i];
        const int d = std::max(std::abs(x - p.x), std::abs(z - p.z));
        if (d <= p.radius) {
            return (int)i;
        }
        if (p.skirt <= 0 || d >= p.radius + p.skirt) {
            continue;
        }
        const float t = (float)(d - p.radius) / (float)p.skirt;
        if (hashf(x, z, (int32_t)(seed ^ 0x9A17U)) > t) {
            return (int)i;
        }
    }
    return -1;
}

int Field::material_at(int x, int z, int h) const {
    if (biomes_on()) {
        return biome_top(biome_column(seed, x, z));
    }
    // A brush-painted column first: the most specific thing an author said.
    const int brushed = layer_material(x, z);
    if (brushed != 0xFF) {
        return brushed;
    }
    // Authored paint wins over anything the noise has to say.
    const int painted = painted_at(x, z, seed);
    if (painted >= 0) {
        return g_paints[(size_t)painted].mat;
    }
    const float d = value_noise((float)x * 0.021f, (float)z * 0.021f, seed + 4241U);
    if (h <= 1) {
        return MAT_SAND;
    }
    // The bands moved with the relief. At 7 bricks they were tuned for a
    // world 8 bricks tall; with a landform octave that put stone on almost
    // everything, because almost everything is now above seven courses.
    if (h >= 26) {
        return d < 0.2f ? MAT_STONE : MAT_DARK_STONE;
    }
    if (d > 0.45f) {
        return MAT_DIRT;
    }
    return MAT_GRASS;
}

/// Caves, as two crossing sheets of ridged noise.
///
/// A single threshold on 3D noise gives blobs; the ABSOLUTE value of two
/// independent fields, both near zero at once, gives tubes -- which is what a
/// cave is. It is the cheapest generator that produces something you can walk
/// along rather than stand in.
///
/// Caves are held below the surface by a depth ramp, so the ground is not
/// shredded everywhere; where one does reach up, it opens a mouth, and that
/// is the interesting case rather than a bug.
bool Field::cave_at(int x, int yp, int z) const {
    return cave_at(x, yp, z, (nominal_height(x, z) + 1) * PLATES_PER_CELL);
}

bool Field::cave_at(int x, int yp, int z, int top) const {
    const int depth = top - yp;
    // A band, not a half-space. Below it the rock is solid, which is what
    // keeps the conservative reachability fill affordable: there are no deep
    // sealed chambers left to mesh, so nothing has to be culled by guessing.
    if (depth < 4 || depth > 34) {
        return false;   // never break the top plate from below
    }
    const float fx = (float)x * 0.028f;
    const float fy = (float)yp * 0.020f;
    const float fz = (float)z * 0.028f;
    const float a = value_noise3(fx, fy, fz, seed + 5501U);
    const float b = value_noise3(fx + 31.7f, fy + 11.3f, fz - 17.9f, seed + 9203U);
    // Widen with depth, so a cave is a thread near the surface and a chamber
    // lower down rather than a uniform lattice of holes.
    //
    // Two independent |noise| < w tests multiply, and trilinear value noise
    // is peaked around zero, so the joint probability falls off far faster
    // than w suggests: 0.055 measured 0.35% subsurface air, which is no caves
    // at all. These numbers are tuned against the probe's measurement, not
    // derived.
    const float w = 0.15f + 0.16f * std::min((float)depth / 40.0f, 1.0f);
    return std::fabs(a) < w && std::fabs(b) < w;
}

/// Heightfield mode. See BrickTerrain::set_flat_mode.
static bool g_flat_mode = false;

int Field::solid_at(int x, int yp, int z) const {
    if (biomes_on()) {
        // The live cells (step 2), where the column's tile is kept: the same
        // answer as the generator and the edit table, read once.
        LiveColumn lc;
        if (live_column(x, z, lc) && lc.has(yp)) {
            return lc.at(yp);
        }
        if (!edits_empty()) {
            const int e = edit_at(pack_cell(x, yp, z));
            if (e >= 0) {
                return e;
            }
        }
        return biome_cell(biome_column(seed, x, z), seed, x, floor_div(yp, PLATES_PER_CELL), z);
    }
    if (g_flat_mode) {
        const int t = top_plate(x, z);
        return yp > t ? MAT_AIR : material_at(x, z, floor_div(t, PLATES_PER_CELL));
    }
    if (!edits_empty()) {
        const int e = edit_at(pack_cell(x, yp, z));
        if (e >= 0) {
            return e;   // an edit is the truth, air included
        }
    }
    const int t = top_plate(x, z);
    if (yp > t) {
        return MAT_AIR;
    }
    const int h = floor_div(t, PLATES_PER_CELL);
    if (cave_at(x, yp, z)) {
        return MAT_AIR;
    }
    return material_at(x, z, h);
}

/// solid_at of `n` plates of one column from plate y0 up, the column's ground
/// worked out at most once.
void Field::solid_column(int x, int z, int y0, int n, int *out) const {
    if (!biomes_on()) {
        for (int i = 0; i < n; ++i) {
            out[i] = solid_at(x, y0 + i, z);
        }
        return;
    }
    LiveColumn lc;
    const bool live = live_column(x, z, lc);
    const bool any_edits = !edits_empty();
    BColumn c;
    bool have = false;
    int last_b = INT_MIN;
    int last_v = MAT_AIR;
    for (int i = 0; i < n; ++i) {
        const int yp = y0 + i;
        if (live && lc.has(yp)) {
            out[i] = lc.at(yp);
            continue;
        }
        const int e = any_edits ? edit_at(pack_cell(x, yp, z)) : -1;
        if (e >= 0) {
            out[i] = e;
            continue;
        }
        const int yb = floor_div(yp, PLATES_PER_CELL);
        if (yb != last_b) {
            if (!have) {
                c = biome_column(seed, x, z);
                have = true;
            }
            last_b = yb;
            last_v = biome_cell(c, seed, x, yb, z);
        }
        out[i] = last_v;
    }
}

// --- edits -----------------------------------------------------------------

namespace {

/// A hash table with ONE writer (the main thread: shots, blocks, sand, lava
/// rock, a save loading) and any number of readers on other threads that
/// take no lock: the tile bakes, find_brick, the collapse survey, the deep
/// tier, the water, the shore field. It replaced three std::unordered_maps
/// that the bakes read with no lock while the main thread inserted -- a race
/// the old comment owned up to, and past the 65 536 reserved entries a rehash
/// under a reader (a crash, or a tile baked from garbage).
///
/// Open addressing, linear probing, nothing is ever deleted (an edit back to
/// air is an edit). An insert writes the value, then publishes the key with
/// release; a reader loads the key with acquire, so a key it sees has its
/// value. Growing builds a bigger table and publishes it; the old ones are
/// kept (a reader may still be probing one) until clear(), which frees all
/// but the last. A reader that misses an edit made while it ran is the same
/// as one that started a moment earlier: the streamer bakes a tile again when
/// an edit lands during its bake.
class EditTable {
public:
    static constexpr uint64_t EMPTY = ~(uint64_t)0;

    EditTable() { cur_.store(make(1024), std::memory_order_release); }

    /// Any thread. False when the key has no entry.
    bool find(uint64_t key, int32_t &out) const {
        const Table *t = cur_.load(std::memory_order_acquire);
        size_t i = slot(key, t->mask);
        for (;;) {
            const uint64_t k = t->keys[i].load(std::memory_order_acquire);
            if (k == key) {
                out = t->vals[i].load(std::memory_order_relaxed);
                return true;
            }
            if (k == EMPTY) {
                return false;
            }
            i = (i + 1) & t->mask;
        }
    }

    /// The writer only. True when the key was new.
    bool put(uint64_t key, int32_t val) {
        Table *t = cur_.load(std::memory_order_relaxed);
        if ((count_.load(std::memory_order_relaxed) + 1) * 2 > t->mask + 1) {
            t = grow(t);
        }
        if (insert(t, key, val)) {
            count_.fetch_add(1, std::memory_order_relaxed);
            return true;
        }
        return false;
    }

    size_t size() const { return count_.load(std::memory_order_relaxed); }

    /// Bytes held: every table not yet freed (the old ones stay, for readers).
    size_t bytes() const {
        size_t b = 0;
        for (const auto &t : owned_) {
            b += (t->mask + 1) * (sizeof(uint64_t) + sizeof(int32_t));
        }
        return b;
    }

    /// The writer only: every entry.
    template <typename F> void each(F f) const {
        const Table *t = cur_.load(std::memory_order_relaxed);
        for (size_t i = 0; i <= t->mask; ++i) {
            const uint64_t k = t->keys[i].load(std::memory_order_relaxed);
            if (k != EMPTY) {
                f(k, t->vals[i].load(std::memory_order_relaxed));
            }
        }
    }

    /// The writer only, with no bake running (a new world: the streamer and
    /// the deep tier wait for theirs as they leave the tree). Readers that
    /// hold edit_lock() shared are kept out by the caller's exclusive lock.
    void clear() {
        Table *old = cur_.load(std::memory_order_relaxed);
        Table *fresh = make(1024);
        cur_.store(fresh, std::memory_order_release);
        count_.store(0, std::memory_order_relaxed);
        // Keep the table just replaced one more round; free the rest.
        std::vector<std::unique_ptr<Table>> keep;
        for (auto &p : owned_) {
            if (p.get() == old || p.get() == fresh) {
                keep.push_back(std::move(p));
            }
        }
        owned_.swap(keep);
    }

private:
    struct Table {
        size_t mask = 0;
        std::unique_ptr<std::atomic<uint64_t>[]> keys;
        std::unique_ptr<std::atomic<int32_t>[]> vals;
    };

    static size_t slot(uint64_t k, size_t mask) {
        k ^= k >> 30;
        k *= 0xbf58476d1ce4e5b9ULL;
        k ^= k >> 27;
        k *= 0x94d049bb133111ebULL;
        k ^= k >> 31;
        return (size_t)k & mask;
    }

    Table *make(size_t cap) {
        auto t = std::make_unique<Table>();
        t->mask = cap - 1;
        t->keys.reset(new std::atomic<uint64_t>[cap]);
        t->vals.reset(new std::atomic<int32_t>[cap]);
        for (size_t i = 0; i < cap; ++i) {
            t->keys[i].store(EMPTY, std::memory_order_relaxed);
            t->vals[i].store(0, std::memory_order_relaxed);
        }
        Table *raw = t.get();
        owned_.push_back(std::move(t));
        return raw;
    }

    /// True when the key was new.
    static bool insert(Table *t, uint64_t key, int32_t val) {
        size_t i = slot(key, t->mask);
        for (;;) {
            const uint64_t k = t->keys[i].load(std::memory_order_relaxed);
            if (k == key) {
                t->vals[i].store(val, std::memory_order_relaxed);
                return false;
            }
            if (k == EMPTY) {
                t->vals[i].store(val, std::memory_order_relaxed);
                t->keys[i].store(key, std::memory_order_release);
                return true;
            }
            i = (i + 1) & t->mask;
        }
    }

    Table *grow(Table *t) {
        Table *n = make((t->mask + 1) * 2);
        for (size_t i = 0; i <= t->mask; ++i) {
            const uint64_t k = t->keys[i].load(std::memory_order_relaxed);
            if (k != EMPTY) {
                insert(n, k, t->vals[i].load(std::memory_order_relaxed));
            }
        }
        cur_.store(n, std::memory_order_release);
        return n;
    }

    std::atomic<Table *> cur_{ nullptr };
    std::atomic<size_t> count_{ 0 };
    std::vector<std::unique_ptr<Table>> owned_;   ///< every table not yet freed
};

/// Plate cell -> material.
EditTable g_edits;

/// EDITS BY REGION (Docs/MineWorld.md 9): each REGION_STUDS square keeps the
/// cells edited in it and whether any changed since the last save asked, so
/// a save writes the regions that changed and nothing else. It used to pack
/// every edit of the world on the main thread each autosave (get_edits: 1.6 ms
/// at 100k edits, 16.6 ms at 1M) and rewrite the whole file. The main thread's
/// alone: written by set_edit, read by take_dirty_regions / get_region_edits.
/// The edit table above is still what every reader looks cells up in.
constexpr int REGION_STUDS = 256;
struct EditRegion {
    std::vector<uint64_t> keys;   ///< cells edited here, each once
    bool dirty = false;
};
std::unordered_map<int64_t, EditRegion> g_regions;

inline int64_t region_key(int rx, int rz) {
    return ((int64_t)(rx & 0xFFFFFFF) << 28) | (int64_t)(rz & 0xFFFFFFF);
}
/// Deepest edited plate per tile column, so `sample_tile` knows how far down
/// it has to look. Without it the mask stopped SECTION_BELOW plates under the
/// surface, anything dug past that was edited in the field but still read as
/// solid rock to the mesher, and the floor of a deep pit was simply not
/// there.
EditTable g_tile_floor;
/// Highest edited SOLID plate per tile column.
EditTable g_tile_ceiling;
/// Placed bricks: (x, course, z) packed like a plate cell -> the brick's
/// rectangle as an offset and size (placed_code). 0: none (an entry is never
/// removed, only zeroed).
EditTable g_placed;

inline int32_t placed_code(int dx, int dz, int sx, int sz) {
    return (1 << 20) | (dx & 15) | ((dz & 15) << 4) | ((sx & 15) << 8) | ((sz & 15) << 12);
}

} // namespace

/// Held alone by clear_edits, shared by the water's thread (BrickFluid) and
/// the shore field while they read. Nothing else needs it any more: the
/// tables above are safe to read while the main thread writes. set_edit no
/// longer takes it per cell, so an edit never waits for the water to finish
/// sampling a column.
static std::shared_mutex g_edit_rw;

std::shared_mutex &edit_lock() { return g_edit_rw; }

int64_t pack_cell(int x, int yp, int z) {
    // 21 bits each, signed, which is +-1 million studs and +-1 million
    // plates. The city is a thousand studs across.
    return ((int64_t)(x & 0x1FFFFF) << 42) | ((int64_t)(yp & 0x1FFFFF) << 21)
            | (int64_t)(z & 0x1FFFFF);
}

int edit_at(int64_t key) {
    int32_t v;
    return g_edits.find((uint64_t)key, v) ? (int)v : -1;
}

bool built_cell(int x, int course, int z) {
    if (g_edits.size() == 0) {
        return false;
    }
    for (int p = 0; p < PLATES_PER_CELL; ++p) {
        if (edit_at(pack_cell(x, course * PLATES_PER_CELL + p, z)) > 0) {
            return true;
        }
    }
    return false;
}

static inline int64_t tile_key(int tx, int tz) {
    return ((int64_t)(tx & 0xFFFFFFF) << 28) | (int64_t)(tz & 0xFFFFFFF);
}

// --- islands as their own piece (Docs/TerrainGen2.md 18) ---------------------
//
// On, a tile's floating islands are baked apart from its ground: the ground
// tile owns each column's plates UNDER its islands, the island piece
// (BrickTerrain.build_island) the island's and those over it. Per column, so
// a hill beside an island never forces the two into one box. Off, the tile
// is one piece as before (t_part stays 0 and every cap is INT_MAX).
static std::atomic<bool> g_island_pieces{ true };
/// The part this thread's sample and bake are for: 0 the ground (the whole
/// tile, off), 1 the islands. Every cache a surface bake keys by its tile
/// keys by piece_key, so the two parts never read each other's.
static thread_local int t_part = 0;
static inline bool island_pieces() { return g_island_pieces.load(std::memory_order_relaxed); }
static inline int64_t piece_key(int tx, int tz) {
    return tile_key(tx, tz) | (t_part == 1 ? ((int64_t)1 << 60) : 0);
}
/// The plate a column's islands start at with island pieces on (INT_MAX: no
/// island, or off). The ground owns the plates under it.
static inline int island_cap(const BColumn &c) {
    return (island_pieces() && c.sky_n > 0) ? c.sky_lo[0] * PLATES_PER_CELL : INT_MAX;
}
/// Does part `part` own plate `yp` of a column whose islands start at `cap`?
static inline bool part_owns(int part, int cap, int yp) {
    return part == 1 ? yp >= cap : yp < cap;
}
/// The highest plate part `part` may hold in column `c` (INT_MIN: none).
static inline int part_bound(const BColumn &c, int part) {
    const int cap = island_cap(c);
    if (part == 1) {
        return cap == INT_MAX ? INT_MIN : c.bound_p;
    }
    return cap == INT_MAX ? c.bound_p : ground_bound_p(c);
}
int brick::bake_part() { return island_pieces() ? t_part : 0; }
brick::PartScope::PartScope(int part) : was(t_part) { t_part = part; }
brick::PartScope::~PartScope() { t_part = was; }
int brick::current_part() { return t_part; }

bool placed_at(int x, int course, int z, int &rx, int &rz, int &rsx, int &rsz) {
    if (g_placed.size() == 0) {
        return false;
    }
    int32_t v;
    if (!g_placed.find((uint64_t)pack_cell(x, course, z), v) || v == 0) {
        return false;
    }
    rx = x - (v & 15);
    rz = z - ((v >> 4) & 15);
    rsx = (v >> 8) & 15;
    rsz = (v >> 12) & 15;
    return true;
}

extern bool g_bond_top;   // the bond's top course (set_bond_top), defined below

/// A CELL AN EDIT UNCOVERED (Docs/TerrainRegions.md 15.15): generated under
/// its column's top course, its own course untouched, now that column's top.
/// It stays the body brick's it always was -- asked of a column's top course
/// only. Without this it became the surface packer's, which laid it again: a
/// 2x4 half under a broken brick turned into a piece and two 1x1s (the user,
/// 2027-01-01: a brick does not change because the one next to it is gone).
/// A brick 2 or 3 courses tall has no outline as a top piece: as before.
bool dug_cell(PatternView &pat, int x, int course, int z) {
    if (g_edits.size() == 0 || !g_bond_top || !pat.on() || !fit_top_enabled()) {
        return false;
    }
    int plate = 0, mat = 0;
    if (!generated_top(x, z, plate, mat) || floor_div(plate, PLATES_PER_CELL) <= course) {
        return false;
    }
    for (int p = course * PLATES_PER_CELL; p < (course + 1) * PLATES_PER_CELL; ++p) {
        if (edit_at(pack_cell(x, p, z)) >= 0) {
            return false;
        }
    }
    int a, b, c, d;
    FitBrick fb;
    return !placed_at(x, course, z, a, b, c, d) && pat.brick(x, course, z, fb) && fb.h == 1;
}

bool step_brick(PatternView &pat, int x, int course, int z, const std::function<int(int, int)> &bond,
        std::unordered_map<int64_t, int8_t> &memo, FitBrick &out) {
    // The bond's top course only (the mine world's look): the ladder's top
    // pieces never carry the brick's outline.
    if (!g_bond_top || !pat.on() || !fit_whole_steps() || !pat.brick(x, course, z, out) || out.h != 1) {
        return false;
    }
    const int64_t key = bond_key(out.x, out.c, out.z);
    auto it = memo.find(key);
    if (it != memo.end()) {
        return it->second != 0;
    }
    int tops = 0, covered = 0, top_mat = -1;
    bool medium = false, ok = true;
    const bool edits = g_edits.size() != 0;
    for (int zz = out.z; zz < out.z + out.sz && ok; ++zz) {
        for (int xx = out.x; xx < out.x + out.sx && ok; ++xx) {
            int plate = 0, mat = 0;
            if (!generated_top(xx, zz, plate, mat)) {
                ok = false;
                break;
            }
            const int tc = floor_div(plate, PLATES_PER_CELL);
            if (tc < course) {
                ok = false;
                break;
            }
            if (tc == course) {
                // A whole course on top, one material for all the top cells.
                ok = plate == course * PLATES_PER_CELL + PLATES_PER_CELL - 1 && (top_mat < 0 || mat == top_mat);
                top_mat = mat;
                ++tops;
            } else {
                ++covered;
            }
            if (ok && edits) {
                // As generated: this course, and nothing built on a top cell.
                // (A covered cell dug bare stays this brick's: dug_cell.)
                const int to = tc == course ? tc + 2 : course + 1;
                for (int p = course * PLATES_PER_CELL; p < to * PLATES_PER_CELL && ok; ++p) {
                    ok = edit_at(pack_cell(xx, p, zz)) < 0;
                }
            }
            int a, b, c2, d;
            if (ok && placed_at(xx, course, zz, a, b, c2, d)) {
                ok = false;
            }
            if (ok) {
                const int g = bond(xx, zz);
                ok = g == BOND_MEDIUM || g == BOND_STRONG;
                medium = medium || g == BOND_MEDIUM;
            }
        }
    }
    ok = ok && tops > 0 && covered > 0 && (!medium || out.sx * out.sz <= pat.medium_max());
    memo.emplace(key, ok ? 1 : 0);
    return ok;
}

static std::atomic<uint32_t> g_field_serial{ 1 };
static constexpr int TILE_SERIAL_SLOTS = 4096;
static std::atomic<uint32_t> g_tile_serial[TILE_SERIAL_SLOTS];

static inline size_t tile_serial_slot(int tx, int tz) {
    uint32_t h = (uint32_t)tx * 0x8DA6B343U ^ (uint32_t)tz * 0xD8163841U;
    h ^= h >> 15;
    return (size_t)(h & (TILE_SERIAL_SLOTS - 1));
}

/// A cell at (x, z) changed: its tile and the ones round it (a tile is
/// sampled with a margin) are not what they were.
static inline void bump_tiles_near(int x, int z) {
    const int tx = floor_div(x, TILE), tz = floor_div(z, TILE);
    for (int dz = -1; dz <= 1; ++dz) {
        for (int dx = -1; dx <= 1; ++dx) {
            g_tile_serial[tile_serial_slot(tx + dx, tz + dz)].fetch_add(1, std::memory_order_relaxed);
        }
    }
}

/// What step 5a's kept regions read past their tile's sample (Docs/
/// HandoffEditCells.md 5a): a pattern brick of an odd course's square cut by
/// the tile edge reaches up to 9 studs into the next tile. A serial for each
/// 4 x 4-stud block of the world (hashed slots), bumped when a cell in it
/// changes. Cells FILLED by an edit (bricks of the old pattern, which cross
/// mesh regions) and placed bricks: a serial a stud column (brick_serial).
static constexpr int BLOCK_SERIAL_STUDS = 4;
static constexpr int BLOCK_SERIAL_SLOTS = 1 << 16;
static std::atomic<uint32_t> g_block_serial[BLOCK_SERIAL_SLOTS];

static inline size_t block_serial_slot(int bx, int bz) {
    uint32_t h = (uint32_t)bx * 0x8DA6B343U ^ (uint32_t)bz * 0xD8163841U;
    h ^= h >> 16;
    return (size_t)(h & (BLOCK_SERIAL_SLOTS - 1));
}

static inline void bump_block_serial(int x, int z) {
    g_block_serial[block_serial_slot(floor_div(x, BLOCK_SERIAL_STUDS), floor_div(z, BLOCK_SERIAL_STUDS))]
            .fetch_add(1, std::memory_order_relaxed);
}

uint32_t block_serial(int bx, int bz) {
    return g_block_serial[block_serial_slot(bx, bz)].load(std::memory_order_acquire);
}

/// Counted up when a built or placed cell of the stud column changes, AFTER
/// the change is written: who reads the count first and the cells after never
/// keeps old cells under the new count. A count a tile (fills) and one for the
/// world (placed) baked all 13 regions of a tile again for one brick of a
/// building, 4 of them changed (Docs/HandoffEditCells.md 5e).
///
/// A page a tile, made at its first count and never freed (a pointer to one
/// stays good): no two columns share a count. Hashed into 65,536 slots, a room
/// built anywhere counted up ~1 % of all columns, a region reads ~700 of them,
/// and the first shot on ground beside a building baked all 13 regions
/// (Docs/HandoffEditCells.md 5g).
///
/// ...and a page a LAYER of 8 courses (5i): a tall tile's regions are cut by
/// height, and a count for the whole column baked every one of a wall's again.
constexpr int BRICK_LAYER = 8 * PLATES_PER_CELL;
struct BrickSerialPages {
    typedef std::array<std::atomic<uint32_t>, (size_t)TILE * TILE> Page;
    std::shared_mutex lock;
    /// A tile's pages by layer (floor_div(plate, BRICK_LAYER)).
    std::unordered_map<int64_t, std::map<int, std::unique_ptr<Page>>> pages;
};
static BrickSerialPages *g_brick_serials = new BrickSerialPages();

/// Tile (tx, tz)'s page of layer `layer`, made if it has none.
static BrickSerialPages::Page *brick_serial_page(int tx, int tz, int layer) {
    std::unique_lock<std::shared_mutex> lk(g_brick_serials->lock);
    std::unique_ptr<BrickSerialPages::Page> &p = g_brick_serials->pages[piece_key(tx, tz)][layer];
    if (!p) {
        p = std::make_unique<BrickSerialPages::Page>();
        for (std::atomic<uint32_t> &v : *p) {
            v.store(0, std::memory_order_relaxed);
        }
    }
    return p.get();
}

static inline void bump_brick_serial(int x, int yp, int z) {
    const int tx = floor_div(x, TILE), tz = floor_div(z, TILE), layer = floor_div(yp, BRICK_LAYER);
    // A writer counts column by column: its last page, not the lock again.
    thread_local BrickSerialPages::Page *page = nullptr;
    thread_local int px = 0, pz = 0, pl = 0;
    if (page == nullptr || px != tx || pz != tz || pl != layer) {
        page = brick_serial_page(tx, tz, layer);
        px = tx;
        pz = tz;
        pl = layer;
    }
    (*page)[(size_t)(x - tx * TILE) + (size_t)TILE * (z - tz * TILE)].fetch_add(1, std::memory_order_release);
}

uint64_t tile_version(int tx, int tz) {
    return ((uint64_t)g_field_serial.load(std::memory_order_acquire) << 32)
            | g_tile_serial[tile_serial_slot(tx, tz)].load(std::memory_order_acquire);
}

void bump_field_version() {
    g_field_serial.fetch_add(1, std::memory_order_acq_rel);
}

uint32_t field_serial() {
    return g_field_serial.load(std::memory_order_acquire);
}

static void live_write(int x, int yp, int z, int material);
static void light_note(int x, int yp, int z);
static void light_flush_into(std::set<std::pair<int, int>> &touched, Dictionary &out,
        int plate_hi = INT_MAX);

/// EVERY CELL EDIT, as one box (studs x plates) a writer call, numbered
/// (Docs/HandoffEditCells.md 5c): a light-only rewrite cannot walk a behind
/// vertex to its light again (no sample), so it falls back to a whole bake
/// when an edit since that walk came near it. Logged when the call's kept
/// light updates (light_update, which every writer ends with).
struct CellLog {
    struct Entry {
        uint64_t seq;
        Vector3i lo, hi;
    };
    std::mutex lock;
    uint64_t seq = 1;
    uint64_t dropped_to = 0;
    std::deque<Entry> e;
    static constexpr size_t MAX = 8192;
};
static CellLog g_cell_log;
static thread_local Vector3i t_edit_lo, t_edit_hi;
static thread_local bool t_edit_any = false;

/// THE CLEARS OF WHAT FALLS, numbered (Docs/HandoffEditCells.md 5g): the
/// collapse takes the next number just before it clears a piece's cells, and a
/// bake says the last one taken when its sample was done (`clear_epoch`). A
/// lower one than the piece's: the sample still has the piece, whole.
static std::atomic<int64_t> g_clear_epoch{ 0 };
int64_t next_clear_epoch() { return g_clear_epoch.fetch_add(1) + 1; }
int64_t clear_epoch_now() { return g_clear_epoch.load(); }

static uint64_t cell_log_seq() {
    std::lock_guard<std::mutex> lk(g_cell_log.lock);
    return g_cell_log.seq;
}

/// This thread's edits since the last call, into the log.
static void cell_log_flush() {
    if (!t_edit_any) {
        return;
    }
    t_edit_any = false;
    std::lock_guard<std::mutex> lk(g_cell_log.lock);
    g_cell_log.e.push_back(CellLog::Entry{ g_cell_log.seq++, t_edit_lo, t_edit_hi });
    while (g_cell_log.e.size() > CellLog::MAX) {
        g_cell_log.dropped_to = g_cell_log.e.front().seq;
        g_cell_log.e.pop_front();
    }
}

/// Was a cell in [lo, hi] edited after number `since`?
static bool cell_log_hit(uint64_t since, const Vector3i &lo, const Vector3i &hi) {
    std::lock_guard<std::mutex> lk(g_cell_log.lock);
    if (since <= g_cell_log.dropped_to) {
        return true;
    }
    for (auto it = g_cell_log.e.rbegin(); it != g_cell_log.e.rend() && it->seq >= since; ++it) {
        if (it->lo.x <= hi.x && it->hi.x >= lo.x && it->lo.y <= hi.y && it->hi.y >= lo.y
                && it->lo.z <= hi.z && it->hi.z >= lo.z) {
            return true;
        }
    }
    return false;
}

void set_edit(int x, int yp, int z, int material) {
    if (!t_edit_any) {
        t_edit_lo = t_edit_hi = Vector3i(x, yp, z);
        t_edit_any = true;
    } else {
        t_edit_lo = Vector3i(std::min(t_edit_lo.x, x), std::min(t_edit_lo.y, yp), std::min(t_edit_lo.z, z));
        t_edit_hi = Vector3i(std::max(t_edit_hi.x, x), std::max(t_edit_hi.y, yp), std::max(t_edit_hi.z, z));
    }
    // Before anything changes: the kept light's note of the cell, and of its
    // column's sky floor as it was (Docs/HandoffEditCells.md step 4).
    light_note(x, yp, z);
    bump_tiles_near(x, z);
    bump_block_serial(x, z);
    // Built cells (built_cell: an edit filled them) are bricks of the old
    // pattern, which crosses mesh regions, and placed ones their own shape:
    // the column's serial, counted once all is written (below).
    int32_t old_edit = 0;
    bool brick_changed = material != MAT_AIR
            || (g_edits.find((uint64_t)pack_cell(x, yp, z), old_edit) && old_edit > 0);
    // Any other edit to a placed brick's cell makes it ground again (a
    // placement marks it after its fill_box: BrickTerrain::mark_placed).
    if (g_placed.size() > 0) {
        const uint64_t pk = (uint64_t)pack_cell(x, floor_div(yp, PLATES_PER_CELL), z);
        int32_t pv;
        if (g_placed.find(pk, pv) && pv != 0) {
            g_placed.put(pk, 0);
            brick_changed = true;
        }
    }
    const uint64_t tk = (uint64_t)tile_key(floor_div(x, TILE), floor_div(z, TILE));
    // The column bounds first: a bake that sees the new cell must also reach
    // down (or up) to it.
    int32_t was;
    if (!g_tile_floor.find(tk, was) || yp < was) {
        g_tile_floor.put(tk, yp);
    }
    if (material != MAT_AIR && (!g_tile_ceiling.find(tk, was) || yp > was)) {
        g_tile_ceiling.put(tk, yp);
    }
    const uint64_t key = (uint64_t)pack_cell(x, yp, z);
    const bool fresh = g_edits.put(key, (int32_t)(uint8_t)material);
    EditRegion &r = g_regions[region_key(floor_div(x, REGION_STUDS), floor_div(z, REGION_STUDS))];
    if (fresh) {
        r.keys.push_back(key);
    }
    r.dirty = true;
    // Again after the write: a reader that read the version before the bump
    // above but sampled before the write must not keep what it packed under
    // the new version (packed_tile, the collapse's top course).
    bump_tiles_near(x, z);
    // The kept live cells of every tile and section that holds it.
    live_write(x, yp, z, material);
    if (brick_changed) {
        bump_brick_serial(x, yp, z);
    }
}

int highest_edit_near(int tx, int tz) {
    if (g_tile_ceiling.size() == 0) {
        return INT_MIN;
    }
    int best = INT_MIN;
    for (int dz = -1; dz <= 1; ++dz) {
        for (int dx = -1; dx <= 1; ++dx) {
            int32_t v;
            if (g_tile_ceiling.find((uint64_t)tile_key(tx + dx, tz + dz), v)) {
                best = std::max(best, (int)v);
            }
        }
    }
    return best;
}

int deepest_edit_near(int tx, int tz) {
    if (g_tile_floor.size() == 0) {
        return INT_MAX;
    }
    int best = INT_MAX;
    for (int dz = -1; dz <= 1; ++dz) {
        for (int dx = -1; dx <= 1; ++dx) {
            int32_t v;
            if (g_tile_floor.find((uint64_t)tile_key(tx + dx, tz + dz), v)) {
                best = std::min(best, (int)v);
            }
        }
    }
    return best;
}

void clear_edits() {
    bump_field_version();
    cave_sight_world_changed();   // the old edits' caves
    std::unique_lock<std::shared_mutex> lk(g_edit_rw);
    g_edits.clear();
    g_tile_floor.clear();
    g_tile_ceiling.clear();
    g_placed.clear();
    g_regions.clear();
}

size_t edit_count() {
    return g_edits.size();
}

bool edits_empty() {
    return g_edits.size() == 0;
}

// --- sampling --------------------------------------------------------------

// Off by default (2026-10-16): the user prefers terrace edges as plain
// bricks. The pieces still work; F10's dev menu turns them back on.
bool g_slope_pieces = false;

// EDGE SLOPES (Docs/TerrainRegions.md 14): LEGO slope pieces laid in front of
// a step one course high, on the lower ground -- placed by the terrain (the
// step), drawn as their own instanced layer that fades out with distance
// like the tufts and pebbles. Off: the plain step (the mine world turns it on).
bool g_edge_slopes = false;

// CALM GROUND (Docs/TerrainGen2.md 31; the user, 2026-12-22: "slopes and
// angles, tiles, rocks, grass ... all just seem way too random and probably
// too much"). On: the surface's choices follow the place, not a roll a
// piece -- a stretch of ground takes one slope style in runs of 8 studs
// (some stretches none), smooth tiles come in patches (fewer, and no extra
// detail tiles), rocks and tufts gather in clusters with bare ground
// between, a cluster's rocks one colour. Off: the old rolls (`--busy-ground`).
bool g_calm_ground = true;

// RAMPS (Docs/TerrainRegions.md 14.13), a look test: the surface's slopes
// follow the land instead of a choice a run. Every step of one to three
// courses gets a ramp as long as the flat ground in front of it (up to 4
// studs) but for the ground's outer row, which keeps its studs; on steep
// ground some steps are left plain for theirs. Off: the edge slopes as they
// are. The mine world's `-- --ramps` turns it on. Drawn only.
bool g_ramps = false;

// The world's own slopes and corners, on the surface's steps and in the caves
// (the edge slopes; spikes, tiles and the rest stay). Off in a world that asks
// for plain steps (the preset's "slopes"). What a player puts down is drawn.
bool g_world_slopes = true;

// GREEN PATCHES (Docs/TerrainGen2.md 34; a world's "patches"): every grass
// brick was one green, +-4 % a brick, so a hillside had only its steps to look
// at. A drift some 15 m across and a wider one under it, lighter to darker, and
// a third towards straw; and the bricks a little less alike. Greens
// only (the grass, moss): rock and sand have their own variety.
float g_green_patches = 0.0f;
Color green_patch(const Color &c, uint32_t seed, int x, int z) {
    if (g_green_patches <= 0.0f || c.g <= c.r || c.g <= c.b) {
        return c;
    }
    const float fx = (float)x, fz = (float)z;
    const float lo = value_noise(fx / 90.0f, fz / 90.0f, seed + 2201U);
    const float hi = value_noise(fx / 22.0f, fz / 22.0f, seed + 2202U);
    // Towards straw only: the other way the grass went mint.
    const float hue = 0.5f + 0.5f * value_noise(fx / 38.0f, fz / 38.0f, seed + 2203U);
    const float one = hashf(x, z, (int32_t)(seed ^ 0x6A31U)) - 0.5f;
    const float k = g_green_patches;
    const float t = 1.0f + k * (0.10f * lo + 0.14f * hi + 0.12f * one);
    return Color(c.r * t * (1.0f + k * 0.55f * hue), c.g * t * (1.0f + k * 0.05f * hue), c.b * t * (1.0f - k * 0.30f * hue), c.a);
}


/// THE GROUND'S DETAIL LAYER (Docs/TerrainRegions.md 14): pieces placed by
/// the ground's shape, drawn as instanced layers that fade with distance.
/// Each kind is one MultiMesh layer (TerrainTile.DETAIL_KINDS, same keys).
enum DetailKind {
    DK_SLOPE1,       ///< a slope 1 stud deep in front of a one-course step
    DK_SLOPE2,       ///< 2 studs deep
    DK_CURVED2,      ///< a curved slope, 2 studs deep
    DK_CORNER_IN,    ///< an inside corner (two steps meet round it)
    DK_CORNER_OUT,   ///< an outside corner (a step's end turning)
    DK_TILE,         ///< a smooth tile laid on a brick top (1 plate)
    DK_SPIKE,        ///< a stalactite or stalagmite (caves)
    DK_TALL2,        ///< a slope 2 courses tall, 2 studs deep (a two-course step)
    DK_TALL3,        ///< a slope 3 courses tall, 1 stud deep (a three-course step)
    DK_SIDE_STUD,    ///< a stud standing out of a cliff face
    DK_SHORE,        ///< a wet smooth tile on the land at the sea's edge
    DK_SHORE_PLATE,  ///< a 1x2 plate on the shore, its far stud over the water
    DK_ROUND_PLATE,  ///< a 1x1 round plate on the shore (a pebble at the water)
    DK_BRACKET,      ///< a 1x2 bracket on a cliff face: a shelf hung on the face
    DK_CORNER_INV_IN,   ///< an inside corner upside down, under a cave roof's steps
    DK_CORNER_INV_OUT,  ///< an outside corner upside down, under a cave roof's step turning
    DK_RAMP,            ///< the ramp test's straight ramps, RAMP_SHAPES in order
    DK_RAMP_OUT = DK_RAMP + 7,   ///< ... and its outside corners, the same order
    DK_COUNT = DK_RAMP_OUT + 7
};
/// The ramp test's shapes: studs deep, courses tall (TerrainTile.RAMP_LAYERS).
constexpr int RAMP_SHAPES[7][2] = { { 1, 1 }, { 2, 1 }, { 3, 1 }, { 4, 1 }, { 1, 2 }, { 2, 2 }, { 1, 3 } };
// detail_key stores the kind in 4 bits (5..8) and a fifth in bit 61, so 32
// kinds fit; old keys (kinds under 16) are unchanged.
static_assert(DK_COUNT <= 32, "detail_key holds 5 bits of kind");
const char *const DETAIL_KEYS[DK_COUNT] = { "slopes", "slopes_long", "slopes_curved",
    "slope_corners_in", "slope_corners_out", "detail_tiles", "spikes", "slopes_tall2",
    "slopes_tall3", "side_studs", "shore_tiles", "shore_plates", "round_plates", "brackets",
    "slope_corners_inv_in", "slope_corners_inv_out",
    "ramp_1_1", "ramp_2_1", "ramp_3_1", "ramp_4_1", "ramp_1_2", "ramp_2_2", "ramp_1_3",
    "ramp_out_1_1", "ramp_out_2_1", "ramp_out_3_1", "ramp_out_4_1", "ramp_out_1_2", "ramp_out_2_2",
    "ramp_out_1_3" };
using DetailBufs = std::array<PackedFloat32Array, DK_COUNT>;

// The top course on the bond, not the packer's ladder (Docs/TerrainBond.md).
bool g_bond_top = false;

/// Sky light in the cells (Docs/MineWorld.md 18); set_sky_light.
static std::atomic<bool> g_sky_light{ false };
/// Bake behind faces (BrickTerrain.set_behind_faces; the mine world).
static std::atomic<bool> g_behind_faces{ false };
/// Collider region size in studs (BrickTerrain.set_collider_region); 0 = the
/// whole tile.
static std::atomic<int> g_coll_region{ 0 };
static int coll_region() {
    const int r = g_coll_region.load(std::memory_order_relaxed);
    return (r == 8 || r == 16) ? r : TILE;
}
/// ...only round the eye (set_behind_centre): they are drawn only within the
/// overlay's 12 m, and every tile and section carrying them was ~200 MB more
/// (the machine paged: --gate=deep's worst frame 82 -> 1538 ms). Tiles within
/// BEHIND_RING of the eye's tile; sections also within BEHIND_PLATES of its
/// plate.
static std::atomic<int> g_behind_cx{ 0 }, g_behind_cz{ 0 }, g_behind_cy{ 0 };
constexpr int BEHIND_RING = 2;
constexpr int BEHIND_PLATES = 128;
/// BY THE EYE'S DISTANCE (set_behind_reach, Docs/HandoffEditCells.md 5d):
/// with a reach (studs) set, a tile has them only if its footprint comes
/// within that reach of the eye's stud (set_behind_eye) -- the overlay's 12 m
/// and a margin -- not every tile 2 from the eye's tile: a 20 m shot's tile
/// baked behind faces nobody could see (~4 ms of its ~15 ms bake). 0: the
/// ring above (the probes', the bench's).
static std::atomic<int> g_behind_reach{ 0 };
static std::atomic<int> g_behind_ex{ 0 }, g_behind_ez{ 0 };
static bool behind_tile(int tx, int tz) {
    if (!g_behind_faces.load(std::memory_order_relaxed)) {
        return false;
    }
    const int reach = g_behind_reach.load(std::memory_order_relaxed);
    if (reach > 0) {
        const int ex = g_behind_ex.load(std::memory_order_relaxed);
        const int ez = g_behind_ez.load(std::memory_order_relaxed);
        const int x0 = tx * TILE, z0 = tz * TILE;
        const int64_t dx = std::max({ x0 - ex, 0, ex - (x0 + TILE - 1) });
        const int64_t dz = std::max({ z0 - ez, 0, ez - (z0 + TILE - 1) });
        return dx * dx + dz * dz <= (int64_t)reach * reach;
    }
    return std::abs(tx - g_behind_cx.load(std::memory_order_relaxed)) <= BEHIND_RING
            && std::abs(tz - g_behind_cz.load(std::memory_order_relaxed)) <= BEHIND_RING;
}

bool g_deep_tier = false;

/// THE SKIN (Docs/TerrainVisibility.md A1). With the deep tier on, a surface
/// tile's mask stops this far (metres) under its lowest surface, not under
/// its columns' deepest cave (cave_max_depth_m, 18 m): every cave below is
/// the deep tier's, loaded once the eye goes under or nears an entrance
/// (TerrainDeep.prefetch). A tile with a column a ravine can open at keeps
/// that column's full depth: a ravine is open to the sky. 0: off, the floor
/// as before (SECTION_BELOW under the lowest surface, or the deepest cave).
static std::atomic<float> g_skin_m{ 5.0f };
static bool skin_on() {
    return g_deep_tier && g_skin_m.load(std::memory_order_relaxed) > 0.0f;
}
/// Plates kept under the lowest surface: the skin (whole bricks), or
/// SECTION_BELOW.
static int below_plates() {
    if (!skin_on()) {
        return SECTION_BELOW;
    }
    const int bricks = std::max(1, (int)std::ceil(g_skin_m.load(std::memory_order_relaxed) / BRICK_M));
    return bricks * PLATES_PER_CELL;
}
/// A tile's mask floor from its lowest surface (`lo`, the overhang band's
/// bottom less a plate), its columns' deepest cave (`deep`) and its ravine
/// columns' (`deep_rav`).
static int mask_floor(int lo, int deep, int deep_rav) {
    return std::min(lo + 1 - below_plates(), skin_on() ? deep_rav : deep);
}

/// A surface tile's mask floor from the generator alone (never from edits):
/// what the deep tier partitions on. The same rule sample_tile has always
/// used for its mask's bottom.
static int tile_floor_of(const std::vector<BColumn> &bcols) {
    int lo = 1000000, deep = 1000000, deep_rav = 1000000;
    for (const BColumn &c : bcols) {
        lo = std::min(lo, (c.sb - c.amp + 1) * PLATES_PER_CELL - 1);
        deep = std::min(deep, c.low_p);
        if (c.ravine) {
            deep_rav = std::min(deep_rav, c.low_p);
        }
    }
    return mask_floor(lo, deep, deep_rav);
}

/// EACH TILE'S FLOOR, as the deep tier partitions on it (step 7,
/// Docs/HandoffEditCells.md): noted when a section under the tile is sampled
/// (or deep_top asked), read by the writers -- an edit under a tile's floor
/// is not that tile's. Generator-only, so it holds per field.
struct TileFloors {
    std::mutex lock;
    std::unordered_map<int64_t, std::pair<uint32_t, int>> floors;   ///< tile -> field, floor plate
};
static TileFloors *g_tile_floors = new TileFloors();
/// BrickTerrain.set_below_floor_unnamed (on; off = every edit names the
/// tiles over it as before, the A/B).
static std::atomic<bool> g_below_unnamed{ true };
static void tile_floor_note(int tx, int tz, uint32_t field, int floor_p) {
    std::lock_guard<std::mutex> lk(g_tile_floors->lock);
    if (g_tile_floors->floors.size() > 4096) {
        g_tile_floors->floors.clear();
    }
    g_tile_floors->floors[((int64_t)tx << 32) ^ (int64_t)(uint32_t)tz] = { field, floor_p };
}
/// True when tile (tx, tz) reads no plate at or under `plate_hi`: the deep
/// tier is on and its sample's lowest plate (the guard under its floor) is
/// above it. Unknown floor: false.
static bool tile_below_floor(int tx, int tz, int plate_hi) {
    if (!g_deep_tier || plate_hi == INT_MAX || !g_below_unnamed.load(std::memory_order_relaxed)) {
        return false;
    }
    int floor_p;
    {
        std::lock_guard<std::mutex> lk(g_tile_floors->lock);
        auto it = g_tile_floors->floors.find(((int64_t)tx << 32) ^ (int64_t)(uint32_t)tz);
        if (it == g_tile_floors->floors.end() || it->second.first != field_serial()) {
            return false;
        }
        floor_p = it->second.second;
    }
    return plate_hi < floor_p - 1;
}

// --- generated tiles -------------------------------------------------------
//
// A tile's GENERATED cells, kept (Docs/MineWorld.md 21, item 1). The noise is
// nearly all of a sample (~5 ms of 5.1), and no edit changes it: a shot
// re-sampled the whole tile from noise for find_brick and again for the
// rebuild. Kept, a re-sample is a copy plus the edits.
namespace {
struct GenTile {
    int lo = 0, hi = 0, deep = 0;   ///< sample_tile's bounds from the columns
    int deep_rav = 1000000;         ///< `deep` over its ravine columns (the skin)
    int gy0 = 0, gys = 0;           ///< the plates `vox` holds
    std::vector<uint8_t> vox;       ///< SPAN * gys * SPAN, TileSample's layout
    std::vector<int16_t> top;       ///< generated top plate a column, gy0 - 1: none
    /// Island pieces on: each column's island_cap (TileSample::idx), for the
    /// edits' mask; empty when no column of it has an island.
    std::vector<int> cap;
};
struct GenStore {
    std::mutex lock;
    struct Entry {
        uint32_t field = 0;
        uint64_t used = 0;
        std::shared_ptr<const GenTile> gen;
    };
    std::unordered_map<uint64_t, Entry> tiles;
    uint64_t clock = 0;
    int64_t hits = 0, made = 0;
};
/// Surface tiles: ~180 KB each (36 x 36 columns, ~140 plates). The tiles
/// sampled again are the ones being dug, near the eye; streaming passes
/// through. Deep sections (Docs/MineWorld.md 16): one store of their own, so
/// a cave's sections and the ground over it do not push each other out.
GenStore g_gen, g_gen_sec;
constexpr size_t GEN_MAX = 64;

std::shared_ptr<const GenTile> gen_find(GenStore &st, uint64_t k, uint32_t field) {
    std::lock_guard<std::mutex> lk(st.lock);
    auto it = st.tiles.find(k);
    if (it == st.tiles.end() || it->second.field != field) {
        return nullptr;
    }
    it->second.used = ++st.clock;
    ++st.hits;
    return it->second.gen;
}

void gen_keep(GenStore &st, uint64_t k, uint32_t field, std::shared_ptr<const GenTile> gen) {
    std::lock_guard<std::mutex> lk(st.lock);
    ++st.made;
    if (st.tiles.size() >= GEN_MAX && st.tiles.find(k) == st.tiles.end()) {
        std::vector<uint64_t> used;
        used.reserve(st.tiles.size());
        for (const auto &e : st.tiles) {
            used.push_back(e.second.used);
        }
        const size_t q = used.size() / 4;
        std::nth_element(used.begin(), used.begin() + q, used.end());
        const uint64_t cut = used[q];
        for (auto it = st.tiles.begin(); it != st.tiles.end();) {
            it = it->second.used <= cut ? st.tiles.erase(it) : std::next(it);
        }
    }
    st.tiles[k] = GenStore::Entry{ field, ++st.clock, std::move(gen) };
}

// --- live cells (Docs/HandoffEditCells.md step 2) ----------------------------
//
// A tile's (or a deep section's) cells as they are NOW, edits written in, in
// a sample's layout (SPAN x plates x SPAN, the margin included), so a sample
// is a copy and a reader never looks a plate up in the edit table. The main
// thread's writers (set_edit, from clear_runs, fill_box, carve, set_edits)
// write every kept tile and section whose span holds the cell: the first
// write of a writer call copies the cells (copy-on-write), the copy is
// published at the end of the call (LiveBatch), and the tile's version is
// bumped once more after it, so a worker holds one consistent state and
// never keeps a bake made from cells older than the version it read.
// A cell outside a kept tile's plates is not written: a sample that needs
// more plates than are kept (a pit dug under a tile, a block placed over
// every top) builds the cells again from the generated ones and the edit
// table and keeps those.
struct LiveCells {
    bool islands = false;   ///< a column has an island over it (its plates are the island piece's)
    int tx = 0, tz = 0;
    int lo = 0, hi = 0, deep = 0;   ///< sample_tile's bounds (a section: hi = its top)
    int deep_rav = 1000000;         ///< `deep` over its ravine columns (the skin)
    int gy0 = 0, gys = 0;           ///< the plates `vox` holds
    std::shared_ptr<const std::vector<uint8_t>> vox;
    std::shared_ptr<const std::vector<int16_t>> top;   ///< generated top a column (tiles)
};
struct LiveStore {
    std::mutex lock;
    struct Entry {
        uint32_t field = 0;
        uint64_t used = 0;
        LiveCells cells;
    };
    std::unordered_map<uint64_t, Entry> tiles;
    uint64_t clock = 0;
    int64_t hits = 0, made = 0, writes = 0, copies = 0, refused = 0;
};
LiveStore g_live, g_live_sec;
/// Kept a store: the tiles and sections round the eye (dug or streamed),
/// least recently used out. ~190 KB a tile, ~130 KB a section.
constexpr size_t LIVE_MAX = 64;
std::atomic<bool> g_live_on{ true };
/// Kept light (step 4): BrickTerrain.set_kept_light.
std::atomic<bool> g_kept_light{ true };
/// ...round this tile (set_light_centre; INT_MIN: everywhere).
std::atomic<int> g_light_cx{ INT_MIN }, g_light_cz{ 0 };
constexpr int LIGHT_RING = 2;
bool light_ring(int tx, int tz) {
    const int cx = g_light_cx.load(std::memory_order_relaxed);
    return cx == INT_MIN || (std::abs(tx - cx) <= LIGHT_RING
            && std::abs(tz - g_light_cz.load(std::memory_order_relaxed)) <= LIGHT_RING);
}

uint64_t sec_key(int tx, int sy, int tz) {
    return (uint64_t)tile_key(tx, tz) * 0x9E3779B97F4A7C15ULL ^ (uint64_t)(uint32_t)sy;
}

bool live_find(LiveStore &st, uint64_t k, uint32_t field, LiveCells &out) {
    if (!g_live_on.load(std::memory_order_relaxed)) {
        return false;
    }
    std::lock_guard<std::mutex> lk(st.lock);
    auto it = st.tiles.find(k);
    if (it == st.tiles.end()) {
        return false;
    }
    if (it->second.field != field) {
        st.tiles.erase(it);   // another field's: never right again
        return false;
    }
    if (!it->second.cells.vox) {
        return false;   // taken by a writer this moment
    }
    it->second.used = ++st.clock;
    ++st.hits;
    out = it->second.cells;
    return true;
}

/// The main thread's copies of this writer call, not yet published.
struct LivePend {
    std::shared_ptr<std::vector<uint8_t>> vox;
    int gy0 = 0, gys = 0, tx = 0, tz = 0;
};
thread_local int t_live_depth = 0;
thread_local std::map<std::pair<LiveStore *, uint64_t>, LivePend> t_live_pend;
} // namespace

bool live_column(int x, int z, LiveColumn &out) {
    if (!g_live_on.load(std::memory_order_relaxed)) {
        return false;
    }
    const int tx = floor_div(x, TILE), tz = floor_div(z, TILE);
    const uint32_t field = field_serial();
    LiveStore &st = g_live;
    const uint64_t k = (uint64_t)tile_key(tx, tz);
    {
        std::lock_guard<std::mutex> lk(st.lock);
        auto it = st.tiles.find(k);
        if (it == st.tiles.end() || it->second.field != field) {
            return false;
        }
        if (it->second.cells.vox) {
            out.vox = it->second.cells.vox;
            out.y0 = it->second.cells.gy0;
            out.n = it->second.cells.gys;
        } else {
            // Taken by this thread's writer call (written in place till its
            // publish): its copy is the cells as they are now.
            auto pi = t_live_pend.find(std::make_pair(&st, k));
            if (pi == t_live_pend.end()) {
                return false;
            }
            out.vox = pi->second.vox;
            out.y0 = pi->second.gy0;
            out.n = pi->second.gys;
        }
    }
    const int lx = x - tx * TILE, lz = z - tz * TILE;
    out.stride = SPAN;
    out.base = (size_t)(lx + MARGIN) + (size_t)SPAN * (size_t)out.n * (size_t)(lz + MARGIN);
    return true;
}

/// Do `lc`'s plates reach over everything solid in column (x, z)? A block
/// placed over the plates a tile kept is not in them (a sample needing it
/// builds anew); the column's top is then not the live cells' to say.
bool live_reaches_top(const LiveColumn &lc, int x, int z) {
    const int placed = highest_edit_near(floor_div(x, TILE), floor_div(z, TILE));
    return placed == INT_MIN || placed + PLATES_PER_CELL < lc.y0 + lc.n;
}

/// A column's live cells in deep section `sy` of its tile (step 2), if kept.
bool live_column_section(int x, int sy, int z, LiveColumn &out) {
    if (!g_live_on.load(std::memory_order_relaxed)) {
        return false;
    }
    const int tx = floor_div(x, TILE), tz = floor_div(z, TILE);
    const uint32_t field = field_serial();
    {
        std::lock_guard<std::mutex> lk(g_live_sec.lock);
        auto it = g_live_sec.tiles.find(sec_key(tx, sy, tz));
        if (it == g_live_sec.tiles.end() || it->second.field != field || !it->second.cells.vox) {
            return false;
        }
        out.vox = it->second.cells.vox;
        out.y0 = it->second.cells.gy0;
        out.n = it->second.cells.gys;
    }
    const int lx = x - tx * TILE, lz = z - tz * TILE;
    out.stride = SPAN;
    out.base = (size_t)(lx + MARGIN) + (size_t)SPAN * (size_t)out.n * (size_t)(lz + MARGIN);
    return true;
}

namespace {
/// Keep `cells` -- made from the generated cells and the edit table under
/// version `ver0` of tile (tx, tz) -- unless an edit landed since (checked
/// under the lock the writers take too: either the writer finds it kept and
/// writes it, or this sees the writer's version and keeps nothing).
void live_keep(LiveStore &st, uint64_t k, uint32_t field, uint64_t ver0, LiveCells cells) {
    if (!g_live_on.load(std::memory_order_relaxed)) {
        return;
    }
    std::lock_guard<std::mutex> lk(st.lock);
    if (tile_version(cells.tx, cells.tz) != ver0) {
        ++st.refused;
        return;
    }
    if (st.tiles.size() >= LIVE_MAX && st.tiles.find(k) == st.tiles.end()) {
        // The surface tiles round the eye stay: streamed in first, they were
        // the least recently used, out as the rest of the near square came,
        // and the next shot there built its tile's cells again on the main
        // thread (10-50 ms, Docs/HandoffEditCells.md 5e).
        const bool ring = &st == &g_live && g_light_cx.load(std::memory_order_relaxed) != INT_MIN;
        const auto stays = [&](const LiveStore::Entry &e) { return ring && light_ring(e.cells.tx, e.cells.tz); };
        std::vector<uint64_t> used;
        used.reserve(st.tiles.size());
        for (const auto &e : st.tiles) {
            if (!stays(e.second)) {
                used.push_back(e.second.used);
            }
        }
        const size_t q = used.size() / 4;
        std::nth_element(used.begin(), used.begin() + q, used.end());
        const uint64_t cut = used[q];
        for (auto it = st.tiles.begin(); it != st.tiles.end();) {
            it = it->second.used <= cut && !stays(it->second) ? st.tiles.erase(it) : std::next(it);
        }
    }
    ++st.made;
    st.tiles[k] = LiveStore::Entry{ field, ++st.clock, std::move(cells) };
}

/// Samples that must not read or keep live cells (live_audit's fresh one).
thread_local bool t_no_live = false;

void live_publish() {
    for (auto &kv : t_live_pend) {
        LiveStore &st = *kv.first.first;
        LivePend &p = kv.second;
        {
            std::lock_guard<std::mutex> lk(st.lock);
            auto it = st.tiles.find(kv.first.second);
            if (it != st.tiles.end()) {
                it->second.cells.vox = std::move(p.vox);
            }
        }
        // After the cells: a reader that read the version before this saw
        // the old cells and must not keep what it made under the new one.
        g_tile_serial[tile_serial_slot(p.tx, p.tz)].fetch_add(1, std::memory_order_acq_rel);
    }
    t_live_pend.clear();
}

void live_write_store(LiveStore &st, uint64_t k, int tx, int tz, int lx, int lz, int yp, int material) {
    const auto pk = std::make_pair(&st, k);
    auto it = t_live_pend.find(pk);
    if (it == t_live_pend.end()) {
        LivePend p;
        {
            std::lock_guard<std::mutex> lk(st.lock);
            auto e = st.tiles.find(k);
            if (e == st.tiles.end()) {
                return;
            }
            LiveCells &c = e->second.cells;
            if (!c.vox || yp < c.gy0 || yp >= c.gy0 + c.gys) {
                return;   // not a plate it holds (a sample needing it builds anew)
            }
            if (c.vox.use_count() == 1) {
                // Nobody else holds them (a worker takes the pointer under
                // this lock): taken over, written in place, put back at the
                // publish. Meanwhile a sample finds none and builds anew --
                // and keeps nothing, the version having moved on.
                p.vox = std::const_pointer_cast<std::vector<uint8_t>>(std::move(c.vox));
                c.vox.reset();
            } else {
                p.vox = std::make_shared<std::vector<uint8_t>>(*c.vox);
                ++st.copies;
            }
            p.gy0 = c.gy0;
            p.gys = c.gys;
            p.tx = tx;
            p.tz = tz;
        }
        it = t_live_pend.emplace(pk, std::move(p)).first;
    }
    LivePend &p = it->second;
    if (yp < p.gy0 || yp >= p.gy0 + p.gys) {
        return;
    }
    (*p.vox)[(size_t)(lx + MARGIN) + SPAN * ((size_t)(yp - p.gy0) + (size_t)p.gys * (lz + MARGIN))] =
            (uint8_t)material;
    ++st.writes;
}
} // namespace

static void light_update_any();

/// One writer call's live copies, published when it ends (nested calls
/// publish with the outermost); the kept light updated after them.
struct LiveBatch {
    LiveBatch() { ++t_live_depth; }
    ~LiveBatch() {
        if (--t_live_depth == 0) {
            live_publish();
            light_update_any();
        }
    }
};

/// A writer's cells published now (before it reports its tiles).
static void live_publish_now() {
    live_publish();
}

static void live_write(int x, int yp, int z, int material) {
    if (!g_live_on.load(std::memory_order_relaxed)) {
        return;
    }
    LiveBatch batch;
    const int ctx = floor_div(x, TILE), ctz = floor_div(z, TILE);
    const int sy = floor_div(yp, DEEP_SECTION_PLATES);
    for (int dtz = -1; dtz <= 1; ++dtz) {
        for (int dtx = -1; dtx <= 1; ++dtx) {
            const int tx = ctx + dtx, tz = ctz + dtz;
            const int lx = x - tx * TILE, lz = z - tz * TILE;
            if (lx < -MARGIN || lz < -MARGIN || lx >= TILE + MARGIN || lz >= TILE + MARGIN) {
                continue;
            }
            live_write_store(g_live, (uint64_t)tile_key(tx, tz), tx, tz, lx, lz, yp, material);
            // A section holds its plates and one guard plate each side.
            for (int s = sy - 1; s <= sy + 1; ++s) {
                if (yp >= s * DEEP_SECTION_PLATES - 1 && yp <= (s + 1) * DEEP_SECTION_PLATES) {
                    live_write_store(g_live_sec, sec_key(tx, s, tz), tx, tz, lx, lz, yp, material);
                }
            }
        }
    }
}

/// The edits over a sample's generated cells, from the deepest edit of its
/// tile and the neighbours (the margin reaches into them) up: under it
/// nothing was edited, and most of a sample's plates are under it.
static void apply_edits(TileSample &out) {
    const int dug_to = deepest_edit_near(out.tx, out.tz);
    if (dug_to == INT_MAX) {
        return;
    }
    const int gx0 = out.tx * TILE, gz0 = out.tz * TILE;
    const int ylo = std::max(out.y0, dug_to);
    for (int lz = -MARGIN; lz < TILE + MARGIN; ++lz) {
        for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
            const int gx = gx0 + lx, gz = gz0 + lz;
            for (int yp = ylo; yp < out.y0 + out.ysize; ++yp) {
                const int e = edit_at(pack_cell(gx, yp, gz));
                if (e >= 0) {
                    out.vox[out.vidx(lx, yp, lz)] = (uint8_t)e;
                }
            }
        }
    }
}

void sample_tile(const Field &f, int tx, int tz, TileSample &out) {
    out.tx = tx;
    out.tz = tz;

    const int gx0 = tx * TILE;
    const int gz0 = tz * TILE;

    // The mask spans from a little above the highest nominal surface down
    // SECTION_BELOW plates from the lowest. Everything above is air and
    // everything below is rock, and neither needs storing (section 17.4).
    int hi = -1000000, lo = 1000000;
    // The biome generator decides each column once (2D noise, biome, band)
    // and every plate of it reads that: per cell would be ~25 octaves of
    // noise a plate.
    const bool biomes = biomes_on();
    std::vector<BColumn> bcols;
    int deep = 1000000, deep_rav = 1000000;
    // The field's serial: configure, the generator and its params bump it.
    const uint64_t ver0 = tile_version(tx, tz);
    const uint32_t field = (uint32_t)(ver0 >> 32);
    // Islands as their own piece (18): which part this sample is, and each
    // column's island cap (the edits' mask) once known.
    const bool split = biomes && island_pieces();
    const int part = split ? t_part : 0;
    std::vector<int> caps;
    const uint64_t gkey = (uint64_t)piece_key(tx, tz);
    // The live cells (step 2): the cells as they are now, edits written in.
    // The ground's only: an island piece is made from its generated cells.
    LiveCells live;
    const bool have_live = biomes && part == 0 && !t_no_live && live_find(g_live, gkey, field, live);
    std::shared_ptr<const GenTile> gen = (biomes && !have_live) ? gen_find(g_gen, gkey, field) : nullptr;
    if (have_live) {
        hi = live.hi;
        lo = live.lo;
        deep = live.deep;
        deep_rav = live.deep_rav;
    } else if (gen) {
        hi = gen->hi;
        lo = gen->lo;
        deep = gen->deep;
        deep_rav = gen->deep_rav;
        caps = gen->cap;
    } else if (biomes) {
        bcols.resize((size_t)SPAN * SPAN);
        bool any_cap = false;
        if (split) {
            caps.assign((size_t)SPAN * SPAN, INT_MAX);
        }
        for (int lz = -MARGIN; lz < TILE + MARGIN; ++lz) {
            for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
                const BColumn c = biome_column(f.seed, gx0 + lx, gz0 + lz);
                bcols[TileSample::idx(lx, lz)] = c;
                const int cap = island_cap(c);
                if (split) {
                    caps[TileSample::idx(lx, lz)] = cap;
                    any_cap = any_cap || cap != INT_MAX;
                }
                if (part == 1) {
                    // The island piece: from the lowest island plate up to
                    // the highest island's bound.
                    if (cap != INT_MAX) {
                        lo = std::min(lo, cap);
                        hi = std::max(hi, c.bound_p);
                    }
                    continue;
                }
                hi = std::max(hi, cap == INT_MAX ? c.bound_p : ground_bound_p(c));
                lo = std::min(lo, (c.sb - c.amp + 1) * PLATES_PER_CELL - 1);
                deep = std::min(deep, c.low_p);
                if (c.ravine) {
                    deep_rav = std::min(deep_rav, c.low_p);
                }
            }
        }
        if (!any_cap) {
            caps.clear();
        }
        if (part == 1 && hi < lo) {
            lo = 1;   // no island: an empty piece (hi < lo)
            hi = 0;
        }
    } else {
        for (int lz = -MARGIN; lz < TILE + MARGIN; ++lz) {
            for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
                const int t = f.top_plate(gx0 + lx, gz0 + lz);
                hi = std::max(hi, t);
                lo = std::min(lo, t);
            }
        }
    }
    // Placed blocks can stand above every column's generated top.
    const int placed = highest_edit_near(tx, tz);
    if (placed != INT_MIN) {
        hi = std::max(hi, placed + 1);
    }
    const int top_plate = hi + 1;
    out.y0 = lo + 1 - SECTION_BELOW;
    if (biomes) {
        out.y0 = mask_floor(lo, deep, deep_rav);
    }
    // The deep tier owns everything under the generated floor: the mask
    // stops there (plus one guard plate, sampled, not drawn), and what is dug
    // below it is the sections' (Docs/MineWorld.md 16).
    const bool deep_tier = biomes && g_deep_tier && part == 0;
    // Reach whatever has been dug, plus a little, or the bottom of a deep pit
    // falls outside the mask and is never meshed.
    const int dug = (deep_tier || part == 1) ? INT_MAX : deepest_edit_near(tx, tz);
    if (dug != INT_MAX) {
        out.y0 = std::min(out.y0, dug - 6);
    }
    if (part == 1) {
        // The island piece: its lowest island plate up, one guard plate of
        // air under it (sampled, not drawn: the ground's).
        out.y0 = lo;
    }
    if (deep_tier || part == 1) {
        out.own_lo = out.y0;
        out.y0 -= 1;
    }
    out.ysize = top_plate - out.y0 + 1;
    if (deep_tier || part == 1) {
        out.own_hi = out.y0 + out.ysize;
    }
    out.vox.assign((size_t)SPAN * out.ysize * SPAN, (uint8_t)MAT_AIR);

    // `nominal_height` is three octaves of fBm and `material_at` another
    // noise, and BOTH are functions of the column alone. Calling solid_at per
    // CELL recomputed them for all ~85 plates of every column: 9.4 ms a tile,
    // against 0.6 ms for the heightfield it replaced. Hoisted out, only the
    // cave test and the edit lookup remain per cell.
    const bool no_edits = edits_empty() || g_flat_mode;
    out.gtp.assign(SPAN * SPAN, (int16_t)(out.y0 - 1));
    const bool live_short = have_live && !live.islands && live.gy0 <= out.y0 && live.gy0 + live.gys > out.y0
            && live.gy0 + live.gys < out.y0 + out.ysize;
    // Live cells holding every plate of this sample: a copy, and done.
    if (have_live && live.gy0 <= out.y0 && live.gy0 + live.gys >= out.y0 + out.ysize) {
        const std::vector<uint8_t> &lv = *live.vox;
        for (int lz = 0; lz < SPAN; ++lz) {
            std::memcpy(&out.vox[(size_t)SPAN * (size_t)out.ysize * lz],
                    &lv[(size_t)SPAN * ((out.y0 - live.gy0) + (size_t)live.gys * lz)],
                    (size_t)SPAN * out.ysize);
        }
        const std::vector<int16_t> &lt = *live.top;
        for (int i = 0; i < SPAN * SPAN; ++i) {
            out.gtp[i] = lt[i] >= out.y0 ? lt[i] : (int16_t)(out.y0 - 1);
        }
        gen = nullptr;
        bcols.clear();
    } else if (live_short) {
        // KEPT BUT FOR PLATES ON TOP (Docs/HandoffEditCells.md 5i): a block
        // laid over them raised the sample. Nothing is generated up there
        // (they were made to a plate over every column's bound), and the
        // writers skip plates a tile does not keep: air, and the edits read
        // here. The whole tile was made from the noise again for one plate
        // of air: ~20 ms in the bake of the next shot there.
        const std::vector<uint8_t> &lv = *live.vox;
        const int n = live.gy0 + live.gys - out.y0;
        for (int lz = 0; lz < SPAN; ++lz) {
            std::memcpy(&out.vox[(size_t)SPAN * (size_t)out.ysize * lz],
                    &lv[(size_t)SPAN * ((out.y0 - live.gy0) + (size_t)live.gys * lz)], (size_t)SPAN * n);
        }
        for (int lz = -MARGIN; lz < TILE + MARGIN; ++lz) {
            for (int yp = out.y0 + n; yp < out.y0 + out.ysize; ++yp) {
                for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
                    const int e = edit_at(pack_cell(gx0 + lx, yp, gz0 + lz));
                    if (e >= 0) {
                        out.vox[out.vidx(lx, yp, lz)] = (uint8_t)e;
                    }
                }
            }
        }
        const std::vector<int16_t> &lt = *live.top;
        for (int i = 0; i < SPAN * SPAN; ++i) {
            out.gtp[i] = lt[i] >= out.y0 ? lt[i] : (int16_t)(out.y0 - 1);
        }
        if (live.gy0 == out.y0) {
            LiveCells made = live;
            made.gys = out.ysize;
            made.vox = std::make_shared<std::vector<uint8_t>>(out.vox);
            live_keep(g_live, gkey, field, ver0, std::move(made));
        }
        gen = nullptr;
        bcols.clear();
    } else if (have_live) {
        // Not enough plates kept: built again from the generated cells.
        gen = gen_find(g_gen, gkey, field);
        if (!gen || out.y0 < gen->gy0) {
            gen = nullptr;
            bcols.resize((size_t)SPAN * SPAN);
            for (int lz = -MARGIN; lz < TILE + MARGIN; ++lz) {
                for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
                    bcols[TileSample::idx(lx, lz)] = biome_column(f.seed, gx0 + lx, gz0 + lz);
                }
            }
        }
    }
    const bool from_live = live_short
            || (have_live && live.gy0 <= out.y0 && live.gy0 + live.gys >= out.y0 + out.ysize);
    // The kept cells reach as deep as this sample's, or they are made again
    // (a pit dug past them, the deep tier off).
    if (gen && out.y0 < gen->gy0) {
        gen = nullptr;
        bcols.resize((size_t)SPAN * SPAN);
        for (int lz = -MARGIN; lz < TILE + MARGIN; ++lz) {
            for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
                bcols[TileSample::idx(lx, lz)] = biome_column(f.seed, gx0 + lx, gz0 + lz);
            }
        }
    }
    if (gen) {
        // Row by row (a row is SPAN columns of one plate): what the kept
        // tile has; above it, air (it reaches past every column's bound).
        const int ylast = std::min(out.y0 + out.ysize, gen->gy0 + gen->gys);
        for (int lz = 0; lz < SPAN; ++lz) {
            for (int yp = out.y0; yp < ylast; ++yp) {
                std::memcpy(&out.vox[(size_t)SPAN * ((yp - out.y0) + (size_t)out.ysize * lz)],
                        &gen->vox[(size_t)SPAN * ((yp - gen->gy0) + (size_t)gen->gys * lz)], SPAN);
            }
        }
        for (int i = 0; i < SPAN * SPAN; ++i) {
            out.gtp[i] = gen->top[i] >= out.y0 ? gen->top[i] : (int16_t)(out.y0 - 1);
        }
    }
    if (biomes && !gen && !from_live) {
        // The jagged caves read a brick's other columns from these (14.9).
        const ColumnLoan loan(bcols.data(), gx0 - MARGIN, gz0 - MARGIN, SPAN, f.seed);
        for (int lz = -MARGIN; lz < TILE + MARGIN; ++lz) {
            for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
                const int gx = gx0 + lx, gz = gz0 + lz;
                const BColumn &c = bcols[TileSample::idx(lx, lz)];
                int last_b = INT_MIN;
                uint8_t last_v = (uint8_t)MAT_AIR;
                int16_t gen_top = (int16_t)(out.y0 - 1);
                // The air between the ground and a floating island over it
                // (TerrainGen2.md 4) is air: no cell asked there.
                const int gap_lo = ground_bound_p(c), gap_hi = c.sky_n > 0 ? c.sky_lo[0] * PLATES_PER_CELL : INT_MIN;
                // Islands as their own piece (18): the other part's plates
                // are air here.
                const int cap = island_cap(c);
                for (int yp = out.y0; yp < out.y0 + out.ysize; ++yp) {
                    uint8_t v = (uint8_t)MAT_AIR;
                    if ((yp > gap_lo && yp < gap_hi) || (split && !part_owns(part, cap, yp))) {
                        out.vox[out.vidx(lx, yp, lz)] = v;
                        continue;
                    }
                    if (yp <= c.bound_p) {
                        const int yb = floor_div(yp, PLATES_PER_CELL);
                        if (yb != last_b) {
                            last_b = yb;
                            last_v = (uint8_t)biome_cell(c, f.seed, gx, yb, gz);
                        }
                        v = last_v;
                    }
                    if (v != MAT_AIR) {
                        gen_top = (int16_t)yp;
                    }
                    out.vox[out.vidx(lx, yp, lz)] = v;
                }
                out.gtp[TileSample::idx(lx, lz)] = gen_top;
            }
        }
        auto made = std::make_shared<GenTile>();
        made->lo = lo;
        made->hi = hi;
        made->deep = deep;
        made->deep_rav = deep_rav;
        made->gy0 = out.y0;
        made->gys = out.ysize;
        made->vox = out.vox;
        made->top = out.gtp;
        if (split) {
            if (caps.empty()) {
                caps.assign((size_t)SPAN * SPAN, INT_MAX);
                bool any_cap = false;
                for (size_t i = 0; i < bcols.size(); ++i) {
                    caps[i] = island_cap(bcols[i]);
                    any_cap = any_cap || caps[i] != INT_MAX;
                }
                if (!any_cap) {
                    caps.clear();
                }
            }
            made->cap = caps;
        }
        gen_keep(g_gen, gkey, field, std::move(made));
    } else if (split && gen) {
        caps = gen->cap;
    }
    if (biomes && !no_edits && !from_live) {
        apply_edits(out);
    }
    // Islands as their own piece (18): an edit belongs to the part that owns
    // its plate -- a block laid on an island is the island's, one under it
    // the ground's.
    bool spans_caps = false;
    if (split && !from_live) {
        if (part == 1 && caps.empty()) {
            std::fill(out.vox.begin(), out.vox.end(), (uint8_t)MAT_AIR);
        }
        for (size_t i = 0; i < caps.size(); ++i) {
            const int cap = caps[i];
            if (part == 0 && cap >= out.y0 + out.ysize) {
                continue;
            }
            spans_caps = spans_caps || part == 0;
            const int lx = (int)(i % SPAN) - MARGIN, lz = (int)(i / SPAN) - MARGIN;
            for (int yp = out.y0; yp < out.y0 + out.ysize; ++yp) {
                if (!part_owns(part, cap, yp)) {
                    out.vox[out.vidx(lx, yp, lz)] = (uint8_t)MAT_AIR;
                }
            }
        }
    }
    // The ground's live cells only where they hold no island plate: readers
    // (solid_at, the light) take them as the column's cells.
    if (biomes && !from_live && !t_no_live && part == 0 && !spans_caps) {
        LiveCells made;
        made.tx = tx;
        made.tz = tz;
        made.lo = lo;
        made.hi = hi;
        made.deep = deep;
        made.deep_rav = deep_rav;
        made.gy0 = out.y0;
        made.gys = out.ysize;
        made.vox = std::make_shared<std::vector<uint8_t>>(out.vox);
        made.top = std::make_shared<const std::vector<int16_t>>(out.gtp);
        made.islands = split && !caps.empty();
        live_keep(g_live, gkey, field, ver0, std::move(made));
    }
    for (int lz = -MARGIN; lz < TILE + MARGIN && !biomes; ++lz) {
        for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
            const int gx = gx0 + lx, gz = gz0 + lz;
            const int ctop_plate = f.top_plate(gx, gz);
            const int ch = floor_div(ctop_plate, PLATES_PER_CELL);
            const int ctop = ctop_plate + 1;
            const uint8_t cmat = (uint8_t)f.material_at(gx, gz, ch);
            int16_t gen_top = (int16_t)(out.y0 - 1);
            for (int yp = out.y0; yp < out.y0 + out.ysize; ++yp) {
                uint8_t v;
                if (yp >= ctop) {
                    v = (uint8_t)MAT_AIR;
                } else if (!g_flat_mode && f.cave_at(gx, yp, gz, ctop)) {
                    v = (uint8_t)MAT_AIR;
                } else {
                    v = cmat;
                }
                if (v != MAT_AIR) {
                    gen_top = (int16_t)yp;
                }
                if (!no_edits) {
                    const int e = edit_at(pack_cell(gx, yp, gz));
                    if (e >= 0) {
                        v = (uint8_t)e;
                    }
                }
                out.vox[out.vidx(lx, yp, lz)] = v;
            }
            out.gtp[TileSample::idx(lx, lz)] = gen_top;
        }
    }

    // --- which air can actually be reached ---------------------------------
    //
    // Caves tripled the triangle count the moment they existed, and almost
    // all of it was chambers sealed inside the rock: real air, real faces,
    // and no way for anyone to ever be in the room. A flood fill from the sky
    // and from the section's open sides says which air is connected to the
    // outside, and only faces touching THAT are drawn.
    //
    // It is not a heuristic. Blast into a sealed chamber and the fill reruns
    // on the rebuild, the chamber becomes reachable, and its walls appear.
    out.open.assign((size_t)SPAN * out.ysize * SPAN, 0);
    if (!t_sample_lite) {
        // A ROW OF COLUMNS AT A TIME (Docs/HandoffEditCells.md 5i): a plate's
        // row is one word, a bit a cell, spread along itself in a few shifts
        // and handed to the four rows beside it. Cell by cell it was ~1.5 ms
        // of every sample. What is reached does not depend on the order.
        static_assert(SPAN <= 64 && MAT_AIR == 0, "a row's cells are bits of one word");
        const size_t rows = (size_t)out.ysize * SPAN;   // (yp - y0) + ysize * (lz + MARGIN), as vidx
        std::vector<uint64_t> air(rows, 0), reached(rows, 0);
        constexpr uint64_t LSB = 0x0101010101010101ULL;
        for (size_t r = 0; r < rows; ++r) {
            const uint8_t *c = &out.vox[r * SPAN];
            uint64_t bits = 0;
            for (int k = 0; k < SPAN; k += 8) {
                uint64_t w = 0;
                std::memcpy(&w, c + k, (size_t)std::min(8, SPAN - k));
                w |= w >> 4;
                w |= w >> 2;
                w |= w >> 1;
                bits |= (((w & LSB) * 0x0102040810204080ULL) >> 56) << k;   // solid cells
            }
            air[r] = ~bits & ((1ULL << SPAN) - 1);
        }
        std::vector<std::pair<int32_t, uint64_t>> stack;   // a row, and its cells just reached
        stack.reserve(4096);
        auto push_row = [&](size_t r, uint64_t from) {
            uint64_t a = air[r], g = from & a & ~reached[r];
            if (g == 0) {
                return;
            }
            uint64_t l = g, pl = a, h = g, ph = a;
            for (int k = 1; k < 64; k <<= 1) {
                l |= pl & (l << k);
                pl &= pl << k;
                h |= ph & (h >> k);
                ph &= ph >> k;
            }
            g = (l | h) & ~reached[r];
            reached[r] |= g;
            stack.emplace_back((int32_t)r, g);
        };
        auto push = [&](int lx, int yp, int lz) {
            push_row((size_t)(yp - out.y0) + (size_t)out.ysize * (lz + MARGIN), 1ULL << (lx + MARGIN));
        };
        // The tile's lowest generated top: air from the sky under it is a
        // way down (an overhang's shade, a jagged edge's notch are over it).
        int low_top = INT_MAX;
        for (int lz = 0; lz < TILE; ++lz) {
            for (int lx = 0; lx < TILE; ++lx) {
                low_top = std::min(low_top, (int)out.gtp[TileSample::idx(lx, lz)]);
            }
        }
        const int entrance_under = low_top - 2 * PLATES_PER_CELL;
        auto drain = [&](bool sky_pass) {
            constexpr uint64_t OWN = ((1ULL << TILE) - 1) << MARGIN;   // the tile's own columns
            while (!stack.empty()) {
                const size_t r = (size_t)stack.back().first;
                const uint64_t g = stack.back().second;
                stack.pop_back();
                const int b = (int)(r % (size_t)out.ysize), c = (int)(r / (size_t)out.ysize);
                const int yp = b + out.y0, lz = c - MARGIN;
                if (sky_pass && part == 0 && !out.entrance && (g & OWN) != 0 && lz >= 0 && lz < TILE
                        && (yp < entrance_under || yp < out.y0 + PLATES_PER_CELL)) {
                    out.entrance = true;
                }
                if (b > 0) {
                    push_row(r - 1, g);
                }
                if (b + 1 < out.ysize) {
                    push_row(r + 1, g);
                }
                if (c > 0) {
                    push_row(r - (size_t)out.ysize, g);
                }
                if (c + 1 < SPAN) {
                    push_row(r + (size_t)out.ysize, g);
                }
            }
        };
        // Seed: the top layer is sky, and the four sides of the sampled span
        // are open to whatever the neighbouring tile holds. The sky first,
        // alone: what it reaches says whether the tile has an entrance
        // (TileSample::entrance); the open set is the same either way.
        const int ytop = out.y0 + out.ysize - 1;
        for (int lz = -MARGIN; lz < TILE + MARGIN; ++lz) {
            for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
                push(lx, ytop, lz);
            }
        }
        drain(true);
        // Seed the SIDES of the span as well as the sky, and this is not an
        // optimisation choice -- it is the only version that is correct.
        //
        // The fill can only see one tile's span. Sky-only culled far more,
        // but it culled air that reaches the sky by a path LEAVING the span,
        // and that air is genuinely open: standing in a dug-out cavern you
        // could see straight through the ground where its faces had been
        // thrown away. Seeding the boundary makes the test conservative --
        // it now only culls a pocket that is entirely inside the span and
        // reaches no sky, which really is sealed, globally and not just
        // locally.
        //
        // It culls much less. The triangles that buys back are paid for by
        // bounding cave DEPTH in `cave_at` instead, which is a generation
        // decision rather than a rendering lie.
        for (int yp = out.y0; yp < out.y0 + out.ysize; ++yp) {
            for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
                push(lx, yp, -MARGIN);
                push(lx, yp, TILE + MARGIN - 1);
            }
            for (int lz = -MARGIN; lz < TILE + MARGIN; ++lz) {
                push(-MARGIN, yp, lz);
                push(TILE + MARGIN - 1, yp, lz);
            }
        }
        // With a deep tier under it the floor is open too: air there may be
        // a cave going on down into a section. An island piece's floor is
        // the open air under its islands.
        if (deep_tier || part == 1) {
            for (int lz = -MARGIN; lz < TILE + MARGIN; ++lz) {
                for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
                    push(lx, out.y0, lz);
                }
            }
        }
        drain(false);
        for (size_t r = 0; r < rows; ++r) {
            if (reached[r] == 0) {
                continue;
            }
            uint8_t *c = &out.open[r * SPAN];
            for (int k = 0; k < SPAN; ++k) {
                c[k] = (uint8_t)((reached[r] >> k) & 1);
            }
        }
    }

    // --- derive the surface -------------------------------------------------
    out.h.assign(SPAN * SPAN, 0);
    out.tp.assign(SPAN * SPAN, 0);
    out.mat.assign(SPAN * SPAN, 0);
    out.col.assign(SPAN * SPAN, 0xFF);
    out.plate.assign(SPAN * SPAN, 0);
    out.ramp.assign(SPAN * SPAN, 255);
    out.smooth.assign(SPAN * SPAN, 0);

    for (int lz = -MARGIN; lz < TILE + MARGIN; ++lz) {
        // Each column's highest solid plate, a plate's row at a time.
        int16_t tops[SPAN];
        std::fill(tops, tops + SPAN, (int16_t)(out.y0 - 1));
        int left = SPAN;
        for (int yp = out.y0 + out.ysize - 1; yp >= out.y0 && left > 0; --yp) {
            const uint8_t *row = &out.vox[out.vidx(-MARGIN, yp, lz)];
            for (int k = 0; k < SPAN; ++k) {
                if (row[k] != MAT_AIR && tops[k] < out.y0) {
                    tops[k] = (int16_t)yp;
                    --left;
                }
            }
        }
        for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
            const int i = TileSample::idx(lx, lz);
            const int yp = tops[lx + MARGIN];
            // A column carved through entirely reads as the mask floor; the
            // surface tier draws nothing there and the face mesher draws the
            // hole. floor_div, because a broken brick leaves a partial one.
            const int h = floor_div(yp, PLATES_PER_CELL);
            out.h[i] = (int16_t)h;
            out.tp[i] = (int16_t)yp;
            out.mat[i] = (uint8_t)(yp >= out.y0
                    ? out.vox[out.vidx(lx, yp, lz)]
                    : (uint8_t)MAT_STONE);
            out.col[i] = (uint8_t)layer_colour(tx * TILE + lx, tz * TILE + lz);
        }
    }

    for (int lz = -MARGIN + 1; lz < TILE + MARGIN - 1; ++lz) {
        for (int lx = -MARGIN + 1; lx < TILE + MARGIN - 1; ++lx) {
            const int i = TileSample::idx(lx, lz);
            const int h = out.h[i];
            const int n[4] = {
                out.h[TileSample::idx(lx - 1, lz)],
                out.h[TileSample::idx(lx + 1, lz)],
                out.h[TileSample::idx(lx, lz - 1)],
                out.h[TileSample::idx(lx, lz + 1)],
            };
            // With an integer height this is an EQUALITY test, not a normal
            // threshold. No tuning constant, and a slope gets NO studs rather
            // than some -- spec section 4's "no half-studs melting into hills".
            // Flat means the same exact PLATE. Comparing bricks called a
            // one-plate step flat, which with plate quantisation is most of
            // the terrain.
            const int t = out.tp[i];
            const int nt[4] = {
                out.tp[TileSample::idx(lx - 1, lz)],
                out.tp[TileSample::idx(lx + 1, lz)],
                out.tp[TileSample::idx(lx, lz - 1)],
                out.tp[TileSample::idx(lx, lz + 1)],
            };
            out.plate[i] = (nt[0] == t && nt[1] == t && nt[2] == t && nt[3] == t) ? 1 : 0;
            // EDITS DO NOT RE-LAY THE BRICKS ROUND THEM (Docs/MineWorld.md
            // 10). Judged against the edited tops, a hole took the studs off
            // every brick at its rim, the packer cut them differently, and a
            // shot looked like the ground being rebuilt round it. So:
            //   * an untouched column judges a neighbour an edit moved by
            //     that neighbour's GENERATED top -- it is laid as it was;
            //   * a column an edit moved is a brick top where nothing beside
            //     it stands higher: a placed block has studs, and so does the
            //     floor a shot opened, as the bricks under it would.
            if (!no_edits) {
                const int nidx[4] = {
                    TileSample::idx(lx - 1, lz), TileSample::idx(lx + 1, lz),
                    TileSample::idx(lx, lz - 1), TileSample::idx(lx, lz + 1),
                };
                if (out.tp[i] != out.gtp[i]) {
                    out.plate[i] = (nt[0] <= t && nt[1] <= t && nt[2] <= t && nt[3] <= t) ? 1 : 0;
                } else {
                    bool flat = true;
                    for (int k = 0; k < 4; ++k) {
                        const int j = nidx[k];
                        const int ref = out.tp[j] != out.gtp[j] ? out.gtp[j] : out.tp[j];
                        flat = flat && ref == t;
                    }
                    out.plate[i] = flat ? 1 : 0;
                }
            }

            // CURVED or BRICKED, from the biome and the steepness together.
            //
            // Steepness is free: the four neighbours are already in hand,
            // and it is the half that carries the idea -- steep ground goes
            // bricked because a stack of courses is what a cliff should look
            // like. The biome decides what happens on the flat.
            if (g_smooth_terrain) {
                int qstep = 0;
                for (int k = 0; k < 4; ++k) {
                    qstep = std::max(qstep, std::abs(nt[k] - t));
                }
                out.smooth[i] = smooth_column(f, out.tx * TILE + lx,
                        out.tz * TILE + lz, qstep) ? 1 : 0;
            }

            int lower = -1, count = 0;
            for (int k = 0; k < 4; ++k) {
                if (n[k] < h) { ++count; lower = k; }
            }
            out.ramp[i] = (RAMPS_ENABLED && count == 1 && n[lower] == h - 1)
                    ? (uint8_t)lower : (uint8_t)255;
        }
    }

    // SLOPE COLUMNS (Terrain.md 19.24). Decided per column from the FIELD, not
    // by the packer's first-come order, so the tile next door reaches the same
    // answer about a shared edge -- a slope drawn against a neighbour whose
    // pieces it could not see was the fins and slivers at tile borders.
    //
    // A column is part of a slope toward side r when walking toward r over
    // level ground of the same material and colour reaches, within 4 studs, a
    // FRONT whose next cell is lower; the run back from that front (2-4 studs,
    // 1-2 for a steep 2-3 brick fall) must reach this column. Of the sides
    // that qualify, the longest run wins.
    out.sl_r.assign(SPAN * SPAN, 255);
    out.sl_len.assign(SPAN * SPAN, 0);
    out.sl_d.assign(SPAN * SPAN, 0);
    out.sl_fall.assign(SPAN * SPAN, 0);
    if (g_slope_pieces && g_flat_mode && !g_smooth_terrain) {
        constexpr int GM = 8;
        constexpr int GN = TILE + 2 * GM;
        std::vector<int16_t> gt((size_t)GN * GN);
        std::vector<uint8_t> gm((size_t)GN * GN), gc((size_t)GN * GN);
        for (int z = 0; z < GN; ++z) {
            for (int x = 0; x < GN; ++x) {
                const int wx = tx * TILE + x - GM, wz = tz * TILE + z - GM;
                const int t = f.top_plate(wx, wz);
                const size_t k = (size_t)x + (size_t)GN * z;
                gt[k] = (int16_t)t;
                gm[k] = (uint8_t)f.material_at(wx, wz, floor_div(t, PLATES_PER_CELL));
                gc[k] = (uint8_t)layer_colour(wx, wz);
            }
        }
        auto G = [&](int lx, int lz) { return (size_t)(lx + GM) + (size_t)GN * (lz + GM); };
        auto same = [&](size_t a, size_t b) {
            return gt[a] == gt[b] && gm[a] == gm[b] && gc[a] == gc[b];
        };
        const int DX[4] = { -1, 1, 0, 0 };
        const int DZ[4] = { 0, 0, -1, 1 };
        for (int lz = -MARGIN; lz < TILE + MARGIN; ++lz) {
            for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
                int best_r = -1, best_len = 0, best_d = 0, best_fall = 0;
                for (int r = 0; r < 4; ++r) {
                    int fx = lx, fz = lz, d = 0, fall = 0;
                    while (d <= 3) {
                        const size_t a = G(fx, fz), b = G(fx + DX[r], fz + DZ[r]);
                        if (gt[b] < gt[a]) {
                            fall = gt[a] - gt[b];
                            break;
                        }
                        if (d == 3 || !same(a, b)) {
                            break;
                        }
                        fx += DX[r];
                        fz += DZ[r];
                        ++d;
                    }
                    if (fall < 1) {
                        continue;
                    }
                    const bool steep = fall > PLATES_PER_CELL;
                    if (steep && fall < 2 * PLATES_PER_CELL) {
                        continue;   // 4-5 plates: neither a slope nor a steep one
                    }
                    const size_t front = G(fx, fz);
                    int n = 0;
                    while (n < 4 && same(G(fx - DX[r] * n, fz - DZ[r] * n), front)) {
                        ++n;
                    }
                    n = std::min(n, steep ? 2 : 4);
                    if ((!steep && n < 2) || d >= n) {
                        continue;
                    }
                    if (n > best_len) {
                        best_len = n;
                        best_r = r;
                        best_d = d;
                        best_fall = std::min(fall, 3 * PLATES_PER_CELL);
                    }
                }
                if (best_r >= 0) {
                    const int i = TileSample::idx(lx, lz);
                    out.sl_r[i] = (uint8_t)best_r;
                    out.sl_len[i] = (uint8_t)best_len;
                    out.sl_d[i] = (uint8_t)best_d;
                    out.sl_fall[i] = (uint8_t)best_fall;
                }
            }
        }
    }
}

// --- the packer ------------------------------------------------------------

/// Partitions of PERIOD. First entry is the segment count; repeats of a whole
/// row are weights, so [4,4,4] appearing six times is what makes three 2x4s in
/// a row the commonest outcome.
///
/// On FLAT ground this table puts 112 of 144 cells (78%) in a 4-long segment.
/// On real relief it does much less, and that gap is the interesting number:
/// every terrace edge and every material boundary is a forced cut, so measured
/// over a field with ten brick terraces of relief the mean piece is about half
/// what a flat tile would give. Terrain chops bricks; the table only decides
/// what it chops them from. The probe prints the measured mix.
static const int8_t PARTITIONS[][5] = {
    {3, 4, 4, 4, 0},
    {3, 4, 4, 4, 0},
    {3, 4, 4, 4, 0},
    {3, 4, 4, 4, 0},
    {3, 4, 4, 4, 0},
    {3, 4, 4, 4, 0},
    {4, 4, 4, 2, 2},
    {4, 2, 4, 4, 2},
    {4, 4, 2, 4, 2},
    {3, 6, 4, 2, 0},
    {3, 4, 6, 2, 0},
    {4, 4, 4, 3, 1},
    {2, 6, 6, 0, 0},
};
static const int PARTITION_COUNT = (int)(sizeof(PARTITIONS) / sizeof(PARTITIONS[0]));

int row_offset(uint32_t seed, int row_key, int axis) {
    return (int)(hash3(row_key, axis, (int32_t)(seed ^ 0x51EDU)) % (uint32_t)PERIOD);
}

bool pair_bonds(uint32_t seed, int pair_key, int axis) {
    return hashf(pair_key, axis + 7, (int32_t)(seed ^ 0x2B0DU)) < BOND_CHANCE;
}

bool cut_before(uint32_t seed, int u, int row_key, int axis) {
    const int t = u - row_offset(seed, row_key, axis);
    const int period_index = floor_div(t, PERIOD);
    const int local = t - period_index * PERIOD;
    const uint32_t pick = hash3(period_index, row_key * 31 + axis,
                                (int32_t)(seed ^ 0xB105U)) % (uint32_t)PARTITION_COUNT;
    const int8_t *part = PARTITIONS[pick];
    const int n = part[0];
    int acc = 0;
    for (int i = 1; i <= n; ++i) {
        if (local == acc) {
            return true;
        }
        acc += part[i];
    }
    return false;
}

/// Index into the sample by (run coordinate, row), whichever axis the course
/// runs along. Keeping the packer axis-agnostic is what lets a tile lay its
/// bricks the other way with no second code path.
static inline int at(int u, int row, int axis) {
    return axis == 0 ? TileSample::idx(u, row) : TileSample::idx(row, u);
}

/// The size ladder. `chance` is a hashed skip, so the largest sizes do not
/// carpet the ground in a regular grid -- a 2x6 that is skipped leaves room
/// for the 2x4 and 2x3 passes to make something less repetitive.
///
/// 2x4 and 2x2 are never skipped. 2x4 because it is the brief; 2x2 because it
/// is the piece that keeps the 1x1 count down.
struct SizeStep {
    int8_t a, b;
    float chance;
};

// A per-CELL chance on a big piece buys far more AREA than it looks: 2x6 at
// 0.22 measured 43% of the ground and pushed 2x4 down to 25%. The acceptance
// rate has to be divided by the piece's area to read as a share.
static const SizeStep LADDER[] = {
    { 2, 6, 0.05f },
    { 2, 4, 1.00f },
    { 2, 3, 0.80f },
    { 1, 4, 0.50f },
    { 2, 2, 1.00f },
    { 1, 3, 0.65f },
    { 1, 2, 1.00f },
    { 1, 1, 1.00f },
};
static const int LADDER_COUNT = (int)(sizeof(LADDER) / sizeof(LADDER[0]));

/// How many brick pieces carry a second course — a tile or a plate laid on
/// their studs. Runtime so a scene can turn it off and compare.
static float g_overlay_chance = OVERLAY_CHANCE;
static std::atomic<bool> g_overlay_facing{ true };
/// Metres a radian off the view's middle added to a brick's distance when
/// the overlay picks fewer than are in reach (0: nearest first).
static std::atomic<float> g_overlay_aim{ 0.0f };
/// VIEW ONLY (overlay_rank): the half angle (radians) round the view's middle
/// the overlay lays bricks in, those the eye looks at only; 0: off (aimed).
static std::atomic<float> g_overlay_look{ 0.0f };


/// A slope piece's top height at `s` studs from its back edge, in metres.
/// `top` is the terrace, `yf` where the face meets the front lip.
static float slope_profile(float s, int len, float top, float yf, bool straight = false) {
    if (straight) {
        // A cheese slope: one straight face from the back to the front.
        return top + (yf - top) * (s / (float)len);
    }
    if (len <= 1) {
        // A steep 1x1 face: straight from the top to the lip.
        return top + (yf - top) * s;
    }
    if (len <= 2) {
        // 1x2 slope: flat over the back stud, a straight face over the front.
        return s <= 1.0f ? top : top + (yf - top) * (s - 1.0f);
    }
    // Curved slope: flat at the back, falling ever steeper to the front.
    const float u = s / (float)len;
    return top - (top - yf) * u * u;
}


} // namespace brick
namespace {
static bool scatter_ground_ok(const brick::TileSample &s, int gx, int gz, int lx, int lz);
}
namespace brick {

/// The body's brick of a bond cell, as the walls draw it (BondView, below);
/// `view` keeps the reader between calls.
static BondRect body_rect(const TileSample &s, std::shared_ptr<void> &view, int x, int c, int z);

void pack_tile(const Field &f, const TileSample &s, std::vector<Piece> &out,
        std::vector<int32_t> &owner) {
    out.clear();
    owner.assign(TILE * TILE, -1);
    // Pieces of a brick across a step (Docs/TerrainRegions.md 15.8): their
    // outline runs under the course above, so no plate is laid on them.
    std::vector<int> step_pieces;
    // Pieces an edit made (uncovered, or what is left of a cut brick).
    std::vector<int> edit_pieces;
    const bool edits = g_edits.size() != 0;
    std::shared_ptr<void> body_view;

    const uint32_t seed = f.seed;
    const int gx0 = s.tx * TILE;
    const int gz0 = s.tz * TILE;

    auto emit = [&](int ox, int oz, int sx, int sz, int kind, int ramp,
            int brx = 0, int brz = 0, int brsx = 0, int brsz = 0, bool held = false) {
        const int i = TileSample::idx(ox, oz);
        Piece pc;
        pc.ox = (int16_t)ox;
        pc.oz = (int16_t)oz;
        pc.sx = (int16_t)sx;
        pc.sz = (int16_t)sz;
        if (brsx > 0 && (brx != ox || brz != oz || brsx != sx || brsz != sz)) {
            pc.bx = (int16_t)brx;
            pc.bz = (int16_t)brz;
            pc.bsx = (int16_t)brsx;
            pc.bsz = (int16_t)brsz;
        }
        pc.h = s.h[i];
        pc.top = s.tp[i];
        pc.mat = s.mat[i];
        pc.kind = (uint8_t)kind;
        pc.ramp = (uint8_t)ramp;
        // Only a flat plate of a material that takes them carries studs. A
        // tile is smooth by definition and a ramp is not flat, so neither
        // does -- which is also why neither can be built on (section 7.6).
        pc.studded = (kind == PIECE_BRICK && material_studded(pc.mat)) ? 1 : 0;
        // Some flat pieces are laid smooth. A tile takes no studs and nothing
        // clips to it, so this is also a BUILD rule, not only a look: you
        // cannot build on a tiled patch (section 7.6).
        // By the BRICK's corner: both tiles' parts of a brick agree. Never a
        // brick something stands on (`held`): it holds that by its studs.
        pc.held = held ? 1 : 0;
        // Calm ground: in patches (a slow field at the brick's corner), about
        // one brick in nine, instead of one in five anywhere.
        if (pc.studded && !held
                && (g_calm_ground
                        ? calm01(seed, gx0 + pc.brick_x(), gz0 + pc.brick_z(), 18.0f, 0x7113U) > 0.73f
                        : hashf(gx0 + pc.brick_x(), gz0 + pc.brick_z(), (int32_t)(seed ^ 0x7113U))
                                < TILE_CHANCE)) {
            pc.kind = (uint8_t)PIECE_TILE;
            pc.studded = 0;
        }
        pc.overlay = 0;
        const int index = (int)out.size();
        out.push_back(pc);
        for (int dz = 0; dz < sz; ++dz) {
            for (int dx = 0; dx < sx; ++dx) {
                owner[(ox + dx) + TILE * (oz + dz)] = index;
            }
        }
    };

    // SLOPES FIRST (19.22, 19.24): pieces from the slope columns sample_tile
    // decided. A piece runs along the fall from the back-most column of its
    // run in this tile to the front-most, and up to 4 wide along the contour
    // where the columns beside it are the same run.
    if (!s.sl_r.empty()) {
        const int DXS[4] = { -1, 1, 0, 0 };
        const int DZS[4] = { 0, 0, -1, 1 };
        auto in_tile = [](int x, int z) { return x >= 0 && z >= 0 && x < TILE && z < TILE; };
        auto group = [&](int x, int z, int r, int len, int fall, int top) {
            const int i = TileSample::idx(x, z);
            return s.sl_r[i] == r && s.sl_len[i] == len && s.sl_fall[i] == fall && s.tp[i] == top;
        };
        for (int lz = 0; lz < TILE; ++lz) {
            for (int lx = 0; lx < TILE; ++lx) {
                if (owner[lx + TILE * lz] >= 0) {
                    continue;
                }
                const int i0 = TileSample::idx(lx, lz);
                if (s.sl_r[i0] == 255) {
                    continue;
                }
                const int r = s.sl_r[i0], len = s.sl_len[i0], fall = s.sl_fall[i0], top = s.tp[i0];
                // Back to the back-most column of this run in the tile.
                int bx = lx, bz = lz, bd = s.sl_d[i0];
                while (in_tile(bx - DXS[r], bz - DZS[r]) && owner[(bx - DXS[r]) + TILE * (bz - DZS[r])] < 0
                        && group(bx - DXS[r], bz - DZS[r], r, len, fall, top)
                        && s.sl_d[TileSample::idx(bx - DXS[r], bz - DZS[r])] == bd + 1) {
                    bx -= DXS[r];
                    bz -= DZS[r];
                    ++bd;
                }
                // Forward to the front-most.
                int cnt = 1;
                while (cnt <= bd && in_tile(bx + DXS[r] * cnt, bz + DZS[r] * cnt)
                        && owner[(bx + DXS[r] * cnt) + TILE * (bz + DZS[r] * cnt)] < 0
                        && group(bx + DXS[r] * cnt, bz + DZS[r] * cnt, r, len, fall, top)
                        && s.sl_d[TileSample::idx(bx + DXS[r] * cnt, bz + DZS[r] * cnt)] == bd - cnt) {
                    ++cnt;
                }
                // Across the contour: the same strip beside it.
                const int ax = r < 2 ? 0 : 1, az = r < 2 ? 1 : 0;
                int w = 1;
                while (w < 4) {
                    bool ok = true;
                    for (int k = 0; k < cnt && ok; ++k) {
                        const int x = bx + DXS[r] * k + ax * w, z = bz + DZS[r] * k + az * w;
                        ok = in_tile(x, z) && owner[x + TILE * z] < 0 && group(x, z, r, len, fall, top)
                                && s.sl_d[TileSample::idx(x, z)] == bd - k;
                    }
                    if (!ok) {
                        break;
                    }
                    ++w;
                }
                // The rectangle: from the back cell, cnt along the fall, w across.
                const int ex = bx + DXS[r] * (cnt - 1), ez = bz + DZS[r] * (cnt - 1);
                int ox = std::min(bx, ex), oz = std::min(bz, ez);
                int sx = std::abs(ex - bx) + 1, sz = std::abs(ez - bz) + 1;
                if (r < 2) {
                    sz = w;
                } else {
                    sx = w;
                }
                emit(ox, oz, sx, sz, PIECE_SLOPE, r);
                out.back().slope_len = (uint8_t)len;
                out.back().fall = (uint8_t)fall;
                out.back().slope_s0 = (uint8_t)(len - 1 - bd);
                out.back().top = (int16_t)top;
                out.back().h = s.h[i0];
            }
        }
    }

    // Ramps first. They are 1x1 by nature -- a tilted top cannot be shared by
    // a longer piece -- and placing them before anything else stops a tile run
    // from swallowing one and drawing it flat.
    for (int lz = 0; lz < TILE; ++lz) {
        for (int lx = 0; lx < TILE; ++lx) {
            const int i = TileSample::idx(lx, lz);
            if (s.smooth[i]) {
                continue;   // curved ground is not made of pieces
            }
            if (s.ramp[i] != 255) {
                emit(lx, lz, 1, 1, PIECE_RAMP, s.ramp[i]);
            }
        }
    }

    // A candidate fits if every cell it covers is free, of the right kind,
    // and agrees about height and material. A piece is one moulded part, so
    // it is flat and of one colour by construction.
    auto fits = [&](int ox, int oz, int sx, int sz, bool want_plate) {
        if (ox < 0 || oz < 0 || ox + sx > TILE || oz + sz > TILE) {
            return false;
        }
        const int i0 = TileSample::idx(ox, oz);
        const int16_t h0 = s.h[i0];
        const int16_t tp0 = s.tp[i0];
        const uint8_t m0 = s.mat[i0];
        const uint8_t c0 = s.col[i0];
        for (int dz = 0; dz < sz; ++dz) {
            for (int dx = 0; dx < sx; ++dx) {
                const int cx = ox + dx;
                const int cz = oz + dz;
                if (owner[cx + TILE * cz] >= 0) {
                    return false;
                }
                const int i = TileSample::idx(cx, cz);
                // A curve has no pieces in it, so no piece may reach into
                // one. This is the whole of the packer's involvement.
                if (s.smooth[i]) {
                    return false;
                }
                if ((s.plate[i] == 1) != want_plate) {
                    return false;
                }
                // Same exact top PLATE, not merely the same brick: two
                // columns whose bricks match but whose crater-cut tops differ
                // are not one flat piece.
                if (s.tp[i] != tp0 || s.h[i] != h0 || s.mat[i] != m0 || s.col[i] != c0) {
                    return false;
                }
            }
        }
        return true;
    };

    // One walk down the ladder, for one kind of cell.
    auto place_pass = [&](bool want_plate, int kind) {
        for (int step = 0; step < LADDER_COUNT; ++step) {
            const SizeStep &sz_step = LADDER[step];
            for (int lz = 0; lz < TILE; ++lz) {
                for (int lx = 0; lx < TILE; ++lx) {
                    if (owner[lx + TILE * lz] >= 0) {
                        continue;
                    }
                    const int gx = gx0 + lx;
                    const int gz = gz0 + lz;
                    if (sz_step.chance < 1.0f &&
                            hashf(gx, gz, (int32_t)(seed ^ 0xC0DEU) + step) >= sz_step.chance) {
                        continue;
                    }
                    // Which way round to try first. This is the whole of
                    // "courses run both ways": a 4x2 and a 2x4 are the same
                    // brick, and the hash decides which one this cell reaches
                    // for.
                    const bool flip = (hash3(gx, gz, (int32_t)(seed ^ 0x5A1DU) + step) & 1U) != 0;
                    const int8_t first_x = flip ? sz_step.b : sz_step.a;
                    const int8_t first_z = flip ? sz_step.a : sz_step.b;
                    if (fits(lx, lz, first_x, first_z, want_plate)) {
                        emit(lx, lz, first_x, first_z, kind, 255);
                    } else if (sz_step.a != sz_step.b &&
                            fits(lx, lz, first_z, first_x, want_plate)) {
                        emit(lx, lz, first_z, first_x, kind, 255);
                    }
                }
            }
        }
    };

    if (g_bond_top) {
        // THE BOND'S TOP COURSE (Docs/TerrainBond.md): the surface laid on
        // the same 4 x 4 blocks and parity rule as the ground under it, so
        // its seams never stand over the course below's. The ladder above
        // put pieces wherever a cell was free, and a seam over a seam split
        // a two-course arm (the collapse falls by these bricks).
        //
        // A brick here is the run of top cells of one exact top plate,
        // material and colour inside a bond footprint. It may cross the
        // tile's edge: each tile emits its part, knowing the whole (the
        // outline, the tint, breaking and the collapse go by the brick).
        // Past the sample the field answers, so both tiles agree.
        constexpr int PAD = 4;
        constexpr int SIDE = TILE + 2 * PAD;
        struct TopCell {
            int tp = 0, mat = 0, col = 0;
            bool free = true, known = false;
        };
        std::vector<TopCell> cells((size_t)SIDE * SIDE);
        // Ramps and slopes are placed already; nothing else is yet.
        const std::vector<int32_t> pre_owned = owner;
        // The region fit's top course (Docs/TerrainRegions.md 12.3), when
        // the game's bricks come from the fit.
        const bool fit_top_on = brick::fit_top_enabled();
        brick::TopFitMemo top_memo;
        // A column's generated class (top plate, material, colour), kept by
        // absolute column for this pack.
        struct GenTop { int plate = 0, mat = 0, col = 0; bool ok = false; };
        std::unordered_map<int64_t, GenTop> gen_tops;
        auto gen_top = [&](int x, int z) -> const GenTop & {
            GenTop &g = gen_tops[((int64_t)x << 32) ^ (int64_t)(uint32_t)z];
            if (!g.ok) {
                g.ok = true;
                if (!brick::generated_top(x, z, g.plate, g.mat)) {
                    g.plate = INT_MIN;
                }
                g.col = layer_colour(x, z);
            }
            return g;
        };
        // Past PAD (the fit's squares reach 23 studs out): kept by cell.
        std::unordered_map<int64_t, TopCell> far_cells;
        auto top_at = [&](int lx, int lz) -> const TopCell & {
            const bool in_pad = lx >= -PAD && lz >= -PAD && lx < TILE + PAD && lz < TILE + PAD;
            TopCell &t = in_pad ? cells[(size_t)(lx + PAD) + SIDE * (size_t)(lz + PAD)]
                    : far_cells[((int64_t)lx << 32) ^ (int64_t)(uint32_t)lz];
            if (t.known) {
                return t;
            }
            t.known = true;
            if (lx >= -MARGIN && lz >= -MARGIN && lx < TILE + MARGIN && lz < TILE + MARGIN) {
                const int i = TileSample::idx(lx, lz);
                t.tp = s.tp[i];
                t.mat = s.mat[i];
                t.col = s.col[i];
                t.free = !s.smooth[i];
                if (lx >= 0 && lz >= 0 && lx < TILE && lz < TILE && pre_owned[lx + TILE * lz] >= 0) {
                    t.free = false;
                }
            } else {
                const int x = gx0 + lx, z = gz0 + lz;
                t.tp = BrickTerrain::surface_plate(x, z);
                t.mat = f.solid_at(x, t.tp, z);
                t.col = layer_colour(x, z);
            }
            return t;
        };
        // The fitted top brick of column (x, z) (absolute): fitted from the
        // generated columns, kept only while the column is as generated and
        // every cell of the brick still is and is free.
        std::unordered_map<int64_t, bool> top_whole;
        auto fitted_top = [&](int x, int z, brick::FitBrick &fb) -> bool {
            const GenTop &g = gen_top(x, z);
            if (g.plate == INT_MIN) {
                return false;
            }
            const TopCell &t = top_at(x - gx0, z - gz0);
            int a, b2, c2, d2;
            if (!t.free || t.tp != g.plate || t.mat != g.mat || t.col != g.col
                    || placed_at(x, floor_div(g.plate, PLATES_PER_CELL), z, a, b2, c2, d2)) {
                return false;
            }
            const int gp = g.plate, gm = g.mat, gc = g.col;
            const int grp = bond_group(gm);
            const uint64_t cls = ((uint64_t)(uint16_t)gp << 40) | ((uint64_t)gm << 16) | (uint64_t)(uint16_t)gc;
            if (!brick::fit_top(top_memo, x, floor_div(gp, PLATES_PER_CELL), z, cls, [&](int cx, int cz) {
                        const GenTop &o = gen_top(cx, cz);
                        return (o.plate == gp && o.mat == gm && o.col == gc) ? grp : (int)BOND_NONE;
                    }, fb)) {
                return false;
            }
            const int64_t key = bond_key(fb.x, fb.c, fb.z);
            auto it = top_whole.find(key);
            if (it != top_whole.end()) {
                return it->second;
            }
            bool ok = true;
            for (int zz = fb.z; zz < fb.z + fb.sz && ok; ++zz) {
                for (int xx = fb.x; xx < fb.x + fb.sx && ok; ++xx) {
                    const TopCell &u = top_at(xx - gx0, zz - gz0);
                    ok = u.free && u.tp == gp && u.mat == gm && u.col == gc
                            && !placed_at(xx, fb.c, zz, a, b2, c2, d2);
                }
            }
            top_whole[key] = ok;
            return ok;
        };
        // THE BRICK ACROSS A STEP (Docs/TerrainRegions.md 15.8): a top
        // piece of a pattern brick that also runs under the course above
        // carries the whole brick's outline (the body takes its covered
        // cells and, BondView::group, its top cells: one brick).
        brick::PatternView step_pat;
        std::unordered_map<int64_t, int8_t> step_memo;
        auto course_bond = [&](int x, int c, int z) -> int {
            const int lx = x - gx0, lz = z - gz0;
            const bool in = lx >= -MARGIN && lz >= -MARGIN && lx < TILE + MARGIN && lz < TILE + MARGIN;
            for (int p = 0; p < PLATES_PER_CELL; ++p) {
                const int yp = c * PLATES_PER_CELL + p;
                const int m = (in && s.in_y(yp)) ? s.voxel(lx, yp, lz) : f.solid_at(x, yp, z);
                if (m != MAT_AIR) {
                    return bond_group(m);
                }
            }
            return (int)BOND_NONE;
        };
        // Solid at plate yp of column (x, z), absolute studs: the sample where
        // it has the cell, the field past it.
        auto solid_g = [&](int x, int yp, int z) -> bool {
            const int lx = x - gx0, lz = z - gz0;
            if (lx >= -MARGIN && lz >= -MARGIN && lx < TILE + MARGIN && lz < TILE + MARGIN
                    && s.in_y(yp)) {
                return s.solid(lx, yp, lz);
            }
            return f.solid_at(x, yp, z) != MAT_AIR;
        };
        for (int lz = 0; lz < TILE; ++lz) {
            for (int lx = 0; lx < TILE; ++lx) {
                if (owner[lx + TILE * lz] >= 0) {
                    continue;
                }
                const TopCell &q = top_at(lx, lz);
                if (!q.free) {
                    continue;
                }
                const int qtp = q.tp, qmat = q.mat, qcol = q.col;
                const int qc = floor_div(qtp, PLATES_PER_CELL);
                int px, pz, psx, psz;
                const bool q_placed = placed_at(gx0 + lx, qc, gz0 + lz, px, pz, psx, psz);
                auto group = [&](int x, int z) {
                    const TopCell &t = top_at(x - gx0, z - gz0);
                    int a, b2, c2, d2;
                    return (t.free && t.tp == qtp && t.mat == qmat && t.col == qcol
                            && !placed_at(x, qc, z, a, b2, c2, d2))
                            ? BOND_STRONG : BOND_NONE;
                };
                // UNCOVERED BY AN EDIT: still the body's brick (dug_cell),
                // this tile's part of it, with the whole brick's outline.
                // Studded: a brick stood on it.
                if (!q_placed && fit_top_on && qtp == qc * PLATES_PER_CELL + PLATES_PER_CELL - 1
                        && brick::dug_cell(step_pat, gx0 + lx, qc, gz0 + lz)) {
                    const BondRect b = body_rect(s, body_view, gx0 + lx, qc, gz0 + lz);
                    auto same = [&](int x, int z) {
                        if (x >= TILE || z >= TILE || x >= b.x - gx0 + b.sx || z >= b.z - gz0 + b.sz
                                || owner[x + TILE * z] >= 0) {
                            return false;
                        }
                        const TopCell &t = top_at(x, z);
                        return t.free && t.tp == qtp && t.mat == qmat && t.col == qcol
                                && brick::dug_cell(step_pat, gx0 + x, qc, gz0 + z);
                    };
                    int w = 1, d = 1;
                    while (same(lx + w, lz)) {
                        ++w;
                    }
                    for (bool row = true; row;) {
                        for (int k = 0; k < w && row; ++k) {
                            row = same(lx + k, lz + d);
                        }
                        d += row ? 1 : 0;
                    }
                    edit_pieces.push_back((int)out.size());
                    emit(lx, lz, w, d, PIECE_BRICK, 255, b.x - gx0, b.z - gz0, b.sx, b.sz, true);
                    continue;
                }
                // A placed block is the brick the player laid, whatever the
                // bond would have cut it into.
                BondRect r = q_placed ? BondRect{ px, pz, psx, psz }
                        : BondRect{ gx0 + lx, gz0 + lz, 1, 1 };
                bool stepped = false;
                bool cut = false;   // what an edit left of a fitted brick
                BondRect outline{ 0, 0, 0, 0 };
                if (!q_placed && fit_top_on) {
                    brick::FitBrick fb;
                    fb.sx = 0;
                    if (fitted_top(gx0 + lx, gz0 + lz, fb)) {
                        r = BondRect{ fb.x, fb.z, fb.sx, fb.sz };
                        brick::FitBrick sb;
                        if (brick::step_brick(step_pat, gx0 + lx, qc, gz0 + lz,
                                    [&](int x, int z) { return course_bond(x, qc, z); }, step_memo, sb)) {
                            outline = BondRect{ sb.x, sb.z, sb.sx, sb.sz };
                            stepped = true;
                        }
                    } else {
                        // Not as generated, or its fitted brick cut: the old
                        // pattern among the cells no whole fitted brick holds.
                        cut = fb.sx > 0;
                        r = bond_rect(gx0 + lx, qc, gz0 + lz, [&](int x, int z) {
                            brick::FitBrick q2;
                            return fitted_top(x, z, q2) ? (int)BOND_NONE : group(x, z);
                        });
                    }
                } else if (!q_placed) {
                    r = bond_rect(gx0 + lx, qc, gz0 + lz, group);
                }
                int cx0 = std::max(r.x - gx0, 0), cz0 = std::max(r.z - gz0, 0);
                int cx1 = std::min(r.x - gx0 + r.sx, TILE);
                int cz1 = std::min(r.z - gz0 + r.sz, TILE);
                if (q_placed) {
                    // Part of a placed brick may be built over or gone: then
                    // this cell alone (still outlined as the whole brick).
                    bool whole = true;
                    for (int z = cz0; z < cz1 && whole; ++z) {
                        for (int x = cx0; x < cx1 && whole; ++x) {
                            const TopCell &t = top_at(x, z);
                            int a, b2, c2, d2;
                            whole = owner[x + TILE * z] < 0 && t.free && t.tp == qtp
                                    && placed_at(gx0 + x, qc, gz0 + z, a, b2, c2, d2)
                                    && a == r.x && b2 == r.z;
                        }
                    }
                    if (!whole) {
                        cx0 = lx;
                        cz0 = lz;
                        cx1 = lx + 1;
                        cz1 = lz + 1;
                    }
                }
                bool plate = true;
                for (int z = cz0; z < cz1; ++z) {
                    for (int x = cx0; x < cx1; ++x) {
                        plate = plate && s.plate[TileSample::idx(x, z)] == 1;
                    }
                }
                // HELD (Docs/MineWorld.md 20): the user's rule, "any brick with
                // a brick on top of it must always have studs". The bond cuts
                // a top brick out of its course's 4 x 2 footprint; where that
                // footprint reaches under a higher column -- the foot of every
                // step, a wall standing on the course -- the brick is what the
                // course above stands on, so it is a studded brick, never a
                // smooth tile (a tile only had to be one because its column
                // was not level with all four neighbours).
                bool held = false;
                if (!q_placed) {
                    // The fit's brick is its own footprint; the old pattern's
                    // is the 4 x 2 it is cut from.
                    const BondRect fp = bond_rect(gx0 + lx, qc, gz0 + lz,
                            [](int, int) { return BOND_STRONG; });
                    const int above = (qc + 1) * PLATES_PER_CELL;
                    for (int z = fp.z; z < fp.z + fp.sz && !held; ++z) {
                        for (int x = fp.x; x < fp.x + fp.sx && !held; ++x) {
                            const TopCell &t = top_at(x - gx0, z - gz0);
                            // (A cell an edit took counts as there: the
                            // brick does not turn smooth because one over or
                            // beside it was broken.)
                            auto was = [&](int yp) {
                                return solid_g(x, yp, z) || (edits && edit_at(brick::pack_cell(x, yp, z)) == MAT_AIR);
                            };
                            held = (t.tp >= above || edits) && was(above) && was(above - 1);
                        }
                    }
                }
                if (cut || (edits && !scatter_ground_ok(s, gx0 + lx, gz0 + lz, lx, lz))) {
                    edit_pieces.push_back((int)out.size());
                }
                if (!stepped) {
                    outline = r;
                } else {
                    step_pieces.push_back((int)out.size());
                }
                emit(cx0, cz0, cx1 - cx0, cz1 - cz0, (plate || held) ? PIECE_BRICK : PIECE_TILE, 255,
                        outline.x - gx0, outline.z - gz0, outline.sx, outline.sz, held);
            }
        }
    } else {
        place_pass(true, PIECE_BRICK);
        place_pass(false, PIECE_TILE);
    }

    // A second course, laid on some of the bricks.
    //
    // A real build is not one layer deep. Putting a tile or a plate on a
    // brick gives the ground a 0.14 m lip, breaks the flatness, and mixes
    // smooth faces in among the studded ones -- and because the overlay
    // covers its brick EXACTLY, the brick's top face is culled rather than
    // drawn and hidden. Whole-piece coverage is what buys that: a partly
    // covered piece would have to keep its top and pay for both.
    std::vector<uint8_t> is_step(out.size(), 0);
    for (int i : step_pieces) {
        is_step[(size_t)i] = 1;
    }
    // NOR ON A PIECE AN EDIT MADE: the roll for a laid plate is the ground's as
    // generated. Rolled again for what a break uncovered, it put loose plates
    // and tiles in the hole (the user, 2027-01-01).
    for (int i : edit_pieces) {
        is_step[(size_t)i] = 1;
    }
    for (size_t pi = 0; pi < out.size(); ++pi) {
        Piece &pc = out[pi];
        if (pc.kind != PIECE_BRICK || is_step[pi]) {
            continue;
        }
        const int gx = gx0 + pc.brick_x();   // the brick's corner: both tiles agree
        const int gz = gz0 + pc.brick_z();
        if (hashf(gx, gz, (int32_t)(seed ^ 0x0A11U)) >= g_overlay_chance
                || (biomes_on() && BrickTerrain::bridge_at(gx, gz))) {   // no loose plate to trip on
            continue;
        }
        // A held brick may take a studded plate, never a smooth tile.
        const bool smooth = pc.held == 0
                && hashf(gx, gz, (int32_t)(seed ^ 0x71E5U)) < OVERLAY_TILE_SHARE;
        pc.overlay = smooth ? 1 : 2;
        // A smooth tile has nothing to clip to, so it takes no studs and
        // cannot be built on -- the same rule PIECE_TILE follows, and the
        // same one `mates()` enforces for free (section 7.6).
        if (smooth) {
            pc.studded = 0;
        }
    }
}

} // namespace brick

// ---------------------------------------------------------------------------
// BrickTerrain
// ---------------------------------------------------------------------------

using namespace brick;

static Field g_field;

// --- the bond's view of a tile (Docs/TerrainBond.md) -------------------------

namespace {
static void face_band(const TileSample &s, int &lo, int &hi);
} // namespace

namespace {

/// THE CELLS A REGION READS PAST ITS SAMPLE (Docs/HandoffEditCells.md, after
/// 5c), noted by BondView while a region bakes: column (x << 32 | z)
/// -> its plates read, lo and hi (a top read: from that top up, INT_MAX).
/// The region is used again only while no edit since its bake meets them.
using EdgeReads = std::unordered_map<int64_t, std::pair<int, int>>;
static thread_local EdgeReads *t_edge_reads = nullptr;
static inline void edge_read(int x, int z, int p_lo, int p_hi) {
    auto [it, fresh] = t_edge_reads->try_emplace(((int64_t)x << 32) | (uint32_t)z, p_lo, p_hi);
    if (!fresh) {
        it->second.first = std::min(it->second.first, p_lo);
        it->second.second = std::max(it->second.second, p_hi);
    }
}

/// What the bond (terrain_bond.h) needs to know of one course cell -- its
/// group, or none -- read from a tile's sample where it reaches and from the
/// field past it, so two tiles agree on a brick across their shared edge.
///
/// `tops`: the sample is a surface tile, whose top courses are the packer's
/// pieces (a cell at or above its column's top course is not the bond's).
/// A deep-tier section has no top courses.
struct BondView {
    const TileSample &s;
    bool tops;
    int c_lo = 0, c_n = 0;            ///< courses the memo spans
    static constexpr int PAD = 6;     ///< studs past the tile the memo spans (a pattern's 6-long brick reaches 5)
    static constexpr int SIDE = TILE + 2 * PAD;
    std::vector<uint8_t> memo;        ///< group + 1 (low 4 bits), 16: built (built_cell); 0 unknown
    std::vector<int32_t> top_memo;    ///< top plate past the sample, INT_MIN unknown
    /// The pattern library's bricks (Docs/HandoffBrickPatterns.md), when
    /// the game uses them (TerrainFit.set_enabled); else the old pattern.
    brick::PatternView pat;
    /// Bricks across a step asked (brick::step_brick).
    std::unordered_map<int64_t, int8_t> step_memo;

    BondView(const TileSample &p_s, bool p_tops) : s(p_s), tops(p_tops) {
        c_lo = floor_div(s.y0, PLATES_PER_CELL) - 1;
        c_n = floor_div(s.y0 + s.ysize - 1, PLATES_PER_CELL) - c_lo + 2;
        memo.assign((size_t)SIDE * SIDE * c_n, 0);
        top_memo.assign((size_t)SIDE * SIDE, INT_MIN);
    }

    bool in_sample(int lx, int lz) const {
        return lx >= -MARGIN && lz >= -MARGIN && lx < TILE + MARGIN && lz < TILE + MARGIN;
    }

    /// The column's topmost solid plate (absolute studs).
    int top_plate(int x, int z) {
        const int lx = x - s.tx * TILE, lz = z - s.tz * TILE;
        if (in_sample(lx, lz)) {
            return s.tp[TileSample::idx(lx, lz)];
        }
        const bool memoed = lx >= -PAD && lz >= -PAD && lx < TILE + PAD && lz < TILE + PAD;
        const size_t i = memoed ? (size_t)(lx + PAD) + SIDE * (size_t)(lz + PAD) : 0;
        int t;
        if (memoed && top_memo[i] != INT_MIN) {
            t = top_memo[i];
        } else {
            t = BrickTerrain::surface_plate(x, z);
            if (memoed) {
                top_memo[i] = t;
            }
        }
        if (t_edge_reads != nullptr) {
            edge_read(x, z, t, INT_MAX);   // an edit at or over its top moves it
        }
        return t;
    }

    /// The material of the cell's lowest solid plate, or air.
    int material(int x, int c, int z) const {
        const int lx = x - s.tx * TILE, lz = z - s.tz * TILE;
        const bool in = in_sample(lx, lz);
        for (int p = 0; p < PLATES_PER_CELL; ++p) {
            const int yp = c * PLATES_PER_CELL + p;
            const int m = (in && s.in_y(yp)) ? s.voxel(lx, yp, lz) : g_field.solid_at(x, yp, z);
            if (m != MAT_AIR) {
                return m;
            }
        }
        return MAT_AIR;
    }

    int group(int x, int c, int z) {
        const int lx = x - s.tx * TILE, lz = z - s.tz * TILE;
        if (t_edge_reads != nullptr && !in_sample(lx, lz)) {
            edge_read(x, z, c * PLATES_PER_CELL, c * PLATES_PER_CELL + PLATES_PER_CELL - 1);
        }
        const bool memoed = lx >= -PAD && lz >= -PAD && lx < TILE + PAD && lz < TILE + PAD
                && c >= c_lo && c < c_lo + c_n;
        size_t i = 0;
        if (memoed) {
            i = (size_t)(lx + PAD) + SIDE * ((size_t)(lz + PAD) + SIDE * (size_t)(c - c_lo));
            if (memo[i] != 0) {
                return (memo[i] & 15) - 1;
            }
        }
        int g = bond_group(material(x, c, z));
        if (g != BOND_NONE && tops && c >= floor_div(top_plate(x, z), PLATES_PER_CELL)) {
            // The top course: the packer's piece -- but for a brick across a
            // step (Docs/TerrainRegions.md 15.8), whole with its covered cells,
            // and a cell an edit uncovered, still the body's (dug_cell).
            brick::FitBrick sb;
            if (!(c == floor_div(top_plate(x, z), PLATES_PER_CELL)
                        && (brick::dug_cell(pat, x, c, z) || brick::step_brick(pat, x, c, z,
                                [&](int xx, int zz) { return bond_group(material(xx, c, zz)); }, step_memo, sb)))) {
                g = BOND_NONE;
            }
        }
        int px, pz, psx, psz;
        if (g != BOND_NONE && placed_at(x, c, z, px, pz, psx, psz)) {
            g = BOND_NONE;   // a placed brick: its own shape
        }
        if (memoed) {
            memo[i] = (uint8_t)((g + 1) | (pat.on() && g != BOND_NONE && built_cell(x, c, z) ? 16 : 0));
        }
        return g;
    }

    /// Bond cell (x, c, z) built by an edit (built_cell), with the patterns on.
    bool built(int x, int c, int z) {
        if (!pat.on() || group(x, c, z) == BOND_NONE) {
            return false;
        }
        const int lx = x - s.tx * TILE, lz = z - s.tz * TILE;
        if (lx >= -PAD && lz >= -PAD && lx < TILE + PAD && lz < TILE + PAD && c >= c_lo && c < c_lo + c_n) {
            return (memo[(size_t)(lx + PAD) + SIDE * ((size_t)(lz + PAD) + SIDE * (size_t)(c - c_lo))] & 16) != 0;
        }
        if (t_edge_reads != nullptr && !in_sample(lx, lz)) {
            edge_read(x, z, c * PLATES_PER_CELL, c * PLATES_PER_CELL + PLATES_PER_CELL - 1);
        }
        return built_cell(x, c, z);
    }

    /// The brick of a bond cell (group MEDIUM or STRONG; anything else is
    /// its own 1x1). Its `c` and `h` always set: the fitted brick's bottom
    /// course and height, else `c` and 1.
    BondRect rect(int x, int c, int z) {
        int px, pz, psx, psz;
        if (placed_at(x, c, z, px, pz, psx, psz)) {
            return BondRect{ px, pz, psx, psz, c, 1 };
        }
        if (pat.on()) {
            if (built(x, c, z)) {
                // Ground built by edits (filled in, a landed pile): the old
                // pattern among the built cells, as the region fit laid it.
                BondRect r = bond_rect(x, c, z, [&](int cx, int cz) {
                    return built(cx, c, cz) ? group(cx, c, cz) : (int)BOND_NONE;
                });
                r.c = c;
                r.h = 1;
                return r;
            }
            // The pattern's brick, or where the ground cuts it (cave air, a
            // hole, the top course, sand, built cells) its piece: read from
            // its own cells only, so every cell of it agrees.
            // A region baking notes the whole pattern brick's cells past the
            // sample: PatternView keeps each brick's pieces, so asked again it
            // reads none of them (t_edge_reads would miss them).
            if (t_edge_reads != nullptr) {
                FitBrick fb;
                if (pat.brick(x, c, z, fb)) {
                    for (int bz = fb.z; bz < fb.z + fb.sz; ++bz) {
                        for (int bx = fb.x; bx < fb.x + fb.sx; ++bx) {
                            if (!in_sample(bx - s.tx * TILE, bz - s.tz * TILE)) {
                                edge_read(bx, bz, fb.c * PLATES_PER_CELL, (fb.c + fb.h) * PLATES_PER_CELL - 1);
                                // ...and the top it reads there (a top course is not the bond's).
                                if (tops) {
                                    top_plate(bx, bz);
                                }
                            }
                        }
                    }
                }
            }
            BondRect r;
            if (pat.rect(x, c, z, [&](int cx, int cc, int cz) {
                    return built(cx, cc, cz) ? (int)BOND_NONE : group(cx, cc, cz);
                }, r)) {
                return r;
            }
        }
        BondRect r = bond_rect(x, c, z, [&](int cx, int cz) { return group(cx, c, cz); });
        r.c = c;
        r.h = 1;
        return r;
    }
};

} // namespace

static BondRect brick::body_rect(const TileSample &s, std::shared_ptr<void> &view, int x, int c, int z) {
    if (!view) {
        view = std::make_shared<BondView>(s, true);
    }
    return static_cast<BondView *>(view.get())->rect(x, c, z);
}

namespace {

/// clear_runs' runs for a top-course piece's whole brick (tile `s`'s piece;
/// its brick may reach into the next tile, whose tops the view reads).
void piece_runs(const TileSample &s, int bx, int bz, int bsx, int bsz, BondView &view, PackedInt32Array &runs) {
    for (int dz = 0; dz < bsz; ++dz) {
        for (int dx = 0; dx < bsx; ++dx) {
            const int x = s.tx * TILE + bx + dx;
            const int z = s.tz * TILE + bz + dz;
            const int t = view.top_plate(x, z);
            runs.push_back(x);
            runs.push_back(z);
            runs.push_back(floor_div(t, PLATES_PER_CELL) * PLATES_PER_CELL);
            runs.push_back(t);
        }
    }
}

/// clear_runs' runs for one bond brick (BondView::rect's): every column of
/// it, all its courses.
void bond_runs(const BondRect &r, PackedInt32Array &runs) {
    for (int dz = 0; dz < r.sz; ++dz) {
        for (int dx = 0; dx < r.sx; ++dx) {
            runs.push_back(r.x + dx);
            runs.push_back(r.z + dz);
            runs.push_back(r.c * PLATES_PER_CELL);
            runs.push_back((r.c + r.h) * PLATES_PER_CELL - 1);
        }
    }
}

/// The top course's brick of a column (TileTops `pr`, from the tile's
/// corner; `course_plate` the column's top course's first plate): its runs
/// added to `runs` (when given) and the key it is taken by once. A brick
/// across a step (Docs/TerrainRegions.md 15.8) -- its outline holds columns
/// whose top is higher -- is a bond brick of this course, with the bond's key
/// (the body names it for its covered cells).
int64_t top_brick_runs(const TileSample &s, const int8_t *pr, int course_plate, BondView &view,
        PackedInt32Array *runs) {
    const int bx = s.tx * TILE + pr[0], bz = s.tz * TILE + pr[1];
    const int c = floor_div(course_plate, PLATES_PER_CELL);
    bool step = false;
    for (int dz = 0; dz < pr[3] && !step; ++dz) {
        for (int dx = 0; dx < pr[2] && !step; ++dx) {
            step = floor_div(view.top_plate(bx + dx, bz + dz), PLATES_PER_CELL) != c;
        }
    }
    if (step) {
        if (runs != nullptr) {
            bond_runs(BondRect{ bx, bz, pr[2], pr[3], c, 1 }, *runs);
        }
        return bond_key(bx, c, bz);
    }
    if (runs != nullptr) {
        piece_runs(s, pr[0], pr[1], pr[2], pr[3], view, *runs);
    }
    return bond_key(bx, c + (1 << 20), bz);
}

} // namespace


/// The old geometry chamfer (a chamfered copy of each near tile) was deleted
/// on 2026-11-24: real bevels are the brick overlay's instanced bricks
/// (TerrainBricks, Docs/BrickOverlay.md). The mesher draws flat faces only.

void BrickTerrain::configure(int64_t world_seed) {
    g_field.seed = (uint32_t)(world_seed & 0xffffffff);
    brick::fit_world_changed();   // the pattern library was the old world's
    brick::bump_field_version();
    brick::cave_sight_world_changed();
}

int BrickTerrain::get_field_version() { return FIELD_VERSION; }
int64_t BrickTerrain::get_seed() { return (int64_t)g_field.seed; }
float BrickTerrain::get_brick_metres() { return BRICK_M; }
int BrickTerrain::get_tile_studs() { return TILE; }
int BrickTerrain::get_max_piece_length() { return MAX_LEN; }
int BrickTerrain::get_period() { return PERIOD; }

int BrickTerrain::get_piece_stride() { return PIECE_STRIDE; }

/// The real surface, in bricks: scan down from the nominal top until
/// something solid. A cave mouth or a crater lowers it; nothing raises it.
int BrickTerrain::height_at(int x, int z) {
    return floor_div(surface_plate(x, z), PLATES_PER_CELL);
}

/// Does the sun reach this column's top?
///
/// A ray march over the heightfield, which is the whole of it: step along the
/// sun's horizontal direction, raise the ray by the sun's slope, and if the
/// ground is ever above the ray the column is in shadow.
///
/// Cheap enough to do per PIECE at build time (24 field samples) and far too
/// expensive to do per frame, which is the trade the whole idea rests on.
static bool sun_reaches(int x, int z) {
    if (g_sun_dir.length_squared() < 1e-6f) {
        return true;
    }
    const Vector3 d = g_sun_dir.normalized();
    const float horiz = std::sqrt(d.x * d.x + d.z * d.z);
    if (d.y <= 0.02f) {
        return true;    // the sun is on the horizon; nothing is lit by it
    }
    if (horiz < 1e-4f) {
        return true;    // straight overhead
    }
    const float start = (float)(BrickTerrain::surface_plate(x, z) + 1) * PLATE_M;
    // Rise per stud travelled along the ground.
    const float rise = (d.y / horiz) * STUD_M;
    const float sx = d.x / horiz;
    const float sz = d.z / horiz;
    for (int t = SUN_STEP; t <= SUN_REACH; t += SUN_STEP) {
        const int px = x + (int)std::lround(sx * (float)t);
        const int pz = z + (int)std::lround(sz * (float)t);
        const float ray = start + rise * (float)t;
        const float ground = (float)(BrickTerrain::surface_plate(px, pz) + 1) * PLATE_M;
        if (ground > ray) {
            return false;
        }
        // Once the ray is above anything the field can reach, stop.
        if (ray - ground > 40.0f) {
            break;
        }
    }
    return true;
}

void BrickTerrain::add_pad(int x, int z, int radius, int skirt, double height_m,
        int radius_z) {
    Pad p;
    p.x = x;
    p.z = z;
    p.radius = std::max(radius, 0);
    p.radius_z = radius_z < 0 ? p.radius : radius_z;
    p.skirt = std::max(skirt, 0);
    // Snapped to 1/64 plate: a height that came back through a float as
    // 128.99999 plates floored to the plate below the building's floor.
    p.plates = (float)(std::round(height_m / (double)PLATE_M * 64.0) / 64.0);
    g_pads.push_back(p);
    g_pad_gen.fetch_add(1, std::memory_order_acq_rel);
}

void BrickTerrain::clear_pads() {
    g_pads.clear();
    g_pad_gen.fetch_add(1, std::memory_order_acq_rel);
}
int BrickTerrain::pad_count() { return (int)g_pads.size(); }

int BrickTerrain::pad_at(int x, int z) {
    for (size_t i = 0; i < g_pads.size(); ++i) {
        if (pad_weight(g_pads[i], x, z) >= 1.0f) {
            return (int)i;
        }
    }
    return -1;
}

Dictionary BrickTerrain::get_pad(int index) {
    Dictionary d;
    if (index < 0 || index >= (int)g_pads.size()) {
        return d;
    }
    const Pad &p = g_pads[(size_t)index];
    d["x"] = p.x;
    d["z"] = p.z;
    d["radius"] = p.radius;
    d["radius_z"] = p.radius_z;
    d["skirt"] = p.skirt;
    d["height"] = (double)p.plates * (double)PLATE_M;
    return d;
}

void BrickTerrain::set_pad(int index, int x, int z, int radius, int skirt,
        double height_m, int radius_z) {
    if (index < 0 || index >= (int)g_pads.size()) {
        return;
    }
    Pad &p = g_pads[(size_t)index];
    p.x = x;
    p.z = z;
    p.radius = std::max(radius, 0);
    p.radius_z = radius_z < 0 ? p.radius : radius_z;
    p.skirt = std::max(skirt, 0);
    // Snapped to 1/64 plate: a height that came back through a float as
    // 128.99999 plates floored to the plate below the building's floor.
    p.plates = (float)(std::round(height_m / (double)PLATE_M * 64.0) / 64.0);
    g_pad_gen.fetch_add(1, std::memory_order_acq_rel);
}

void BrickTerrain::remove_pad(int index) {
    if (index < 0 || index >= (int)g_pads.size()) {
        return;
    }
    g_pads.erase(g_pads.begin() + index);
    g_pad_gen.fetch_add(1, std::memory_order_acq_rel);
}

Rect2i BrickTerrain::pad_bounds(int index) {
    if (index < 0 || index >= (int)g_pads.size()) {
        return Rect2i();
    }
    const Pad &p = g_pads[(size_t)index];
    const int rx = p.radius + p.skirt;
    const int rz = p.radius_z + p.skirt;
    return Rect2i(p.x - rx, p.z - rz, rx * 2 + 1, rz * 2 + 1);
}

// --- sculpt, the writing half --------------------------------------------------

namespace {
struct Stroke {
    // The tiles as they were before the stroke first touched them; null for a
    // tile that did not exist.
    std::unordered_map<int64_t, std::shared_ptr<const SculptTile>> before;
    Rect2i bounds;
};
std::vector<Stroke> g_strokes;
constexpr size_t MAX_STROKES = 64;

void publish(std::shared_ptr<const SculptMap> m) {
    const bool any = !m->empty();
    std::atomic_store(&g_sculpt, std::move(m));
    g_sculpt_any.store(any, std::memory_order_release);
    g_sculpt_gen.fetch_add(1, std::memory_order_acq_rel);
}

Rect2i merge_rect(const Rect2i &a, const Rect2i &b) {
    if (a.size.x <= 0) {
        return b;
    }
    return a.merge(b);
}
} // namespace

Rect2i BrickTerrain::sculpt(int x, int z, double radius, int mode, double amount, double target_m) {
    const float r = (float)std::max(radius, 0.5);
    const int ri = (int)std::ceil(r);
    const Rect2i box(x - ri, z - ri, ri * 2 + 1, ri * 2 + 1);
    auto next = std::make_shared<SculptMap>(*std::atomic_load(&g_sculpt));

    // The surface BEFORE this dab: noise plus sculpt, no pads. Read once for
    // the box (and a margin, for smoothing) so every column of the dab sees
    // the same ground.
    const int m = 1;
    const int w = box.size.x + 2 * m;
    std::vector<float> before((size_t)w * (size_t)(box.size.y + 2 * m));
    // Without the pads: the offset is measured against the ground the stroke
    // paints, not against a building's flat spot over it. `base_plate` reads
    // the PUBLISHED sculpt, which is what `next` was copied from.
    for (int dz = 0; dz < box.size.y + 2 * m; ++dz) {
        for (int dx = 0; dx < w; ++dx) {
            const int cx = box.position.x - m + dx;
            const int cz = box.position.y - m + dz;
            before[(size_t)dz * w + dx] = g_field.base_plate(cx, cz);
        }
    }
    auto h_at = [&](int cx, int cz) {
        return before[(size_t)(cz - box.position.y + m) * w + (cx - box.position.x + m)];
    };

    Stroke *stroke = g_strokes.empty() ? nullptr : &g_strokes.back();
    const float target = (float)(target_m / (double)PLATE_M);
    const float raise = (float)(amount / (double)PLATE_M);
    const float k = (float)std::clamp(amount, 0.0, 1.0);
    std::unordered_map<int64_t, std::shared_ptr<SculptTile>> writable;
    for (int cz = box.position.y; cz < box.position.y + box.size.y; ++cz) {
        for (int cx = box.position.x; cx < box.position.x + box.size.x; ++cx) {
            const float d = std::sqrt((float)((cx - x) * (cx - x) + (cz - z) * (cz - z)));
            if (d > r) {
                continue;
            }
            const float t = d / r;
            const float fall = 1.0f - t * t * (3.0f - 2.0f * t);
            float delta = 0.0f;
            if (mode == 0) {
                delta = raise * fall;
            } else if (mode == 1) {
                delta = (target - h_at(cx, cz)) * k * fall;
            } else {
                float sum = 0.0f;
                for (int oz = -1; oz <= 1; ++oz) {
                    for (int ox = -1; ox <= 1; ++ox) {
                        sum += h_at(cx + ox, cz + oz);
                    }
                }
                delta = (sum / 9.0f - h_at(cx, cz)) * k * fall;
            }
            if (delta == 0.0f) {
                continue;
            }
            const int tx = floor_div(cx, TILE);
            const int tz = floor_div(cz, TILE);
            const int64_t key = sculpt_key(tx, tz);
            auto wit = writable.find(key);
            if (wit == writable.end()) {
                auto old = next->find(key);
                std::shared_ptr<const SculptTile> was = old == next->end() ? nullptr : old->second;
                if (stroke != nullptr && stroke->before.find(key) == stroke->before.end()) {
                    stroke->before.emplace(key, was);
                }
                auto fresh = was ? std::make_shared<SculptTile>(*was) : std::make_shared<SculptTile>();
                wit = writable.emplace(key, fresh).first;
                (*next)[key] = fresh;
            }
            wit->second->v[(cz - tz * TILE) * TILE + (cx - tx * TILE)] += delta;
        }
    }
    publish(std::move(next));
    if (stroke != nullptr) {
        stroke->bounds = merge_rect(stroke->bounds, box);
    }
    return box;
}

void BrickTerrain::sculpt_begin_stroke() {
    if (!g_strokes.empty() && g_strokes.back().before.empty()) {
        return;   // the last one never touched anything: reuse it
    }
    g_strokes.emplace_back();
    if (g_strokes.size() > MAX_STROKES) {
        g_strokes.erase(g_strokes.begin());
    }
}

Rect2i BrickTerrain::sculpt_undo() {
    while (!g_strokes.empty() && g_strokes.back().before.empty()) {
        g_strokes.pop_back();
    }
    if (g_strokes.empty()) {
        return Rect2i();
    }
    Stroke s = std::move(g_strokes.back());
    g_strokes.pop_back();
    auto next = std::make_shared<SculptMap>(*std::atomic_load(&g_sculpt));
    for (auto &kv : s.before) {
        if (kv.second) {
            (*next)[kv.first] = kv.second;
        } else {
            next->erase(kv.first);
        }
    }
    publish(std::move(next));
    return s.bounds;
}

int BrickTerrain::sculpt_undo_depth() {
    int n = 0;
    for (const Stroke &s : g_strokes) {
        n += s.before.empty() ? 0 : 1;
    }
    return n;
}

void BrickTerrain::clear_sculpt() {
    g_strokes.clear();
    publish(std::make_shared<SculptMap>());
}

double BrickTerrain::sculpt_at(int x, int z) {
    return (double)sculpt_plates(x, z) * (double)PLATE_M;
}

Array BrickTerrain::sculpt_tiles() {
    Array out;
    for (const auto &kv : *std::atomic_load(&g_sculpt)) {
        const int tx = (int)(kv.first >> 32);
        const int tz = (int)(int32_t)(uint32_t)(kv.first & 0xFFFFFFFF);
        out.append(Vector2i(tx, tz));
    }
    return out;
}

PackedFloat32Array BrickTerrain::get_sculpt_tile(int tx, int tz) {
    PackedFloat32Array out;
    auto m = std::atomic_load(&g_sculpt);
    auto it = m->find(sculpt_key(tx, tz));
    if (it == m->end()) {
        return out;
    }
    out.resize(TILE * TILE);
    for (int i = 0; i < TILE * TILE; ++i) {
        out.set(i, it->second->v[i] * PLATE_M);
    }
    return out;
}

Rect2i BrickTerrain::paint_surface(int x, int z, double radius, int material, int colour) {
    const float r = (float)std::max(radius, 0.5);
    const int ri = (int)std::ceil(r);
    const Rect2i box(x - ri, z - ri, ri * 2 + 1, ri * 2 + 1);
    auto next = std::make_shared<SculptMap>(*std::atomic_load(&g_sculpt));
    Stroke *stroke = g_strokes.empty() ? nullptr : &g_strokes.back();
    std::unordered_map<int64_t, std::shared_ptr<SculptTile>> writable;
    auto code = [](int v, int was) {
        return v == -1 ? was : (v == -2 ? 0xFF : std::clamp(v, 0, 254));
    };
    for (int cz = box.position.y; cz < box.position.y + box.size.y; ++cz) {
        for (int cx = box.position.x; cx < box.position.x + box.size.x; ++cx) {
            const float d2 = (float)((cx - x) * (cx - x) + (cz - z) * (cz - z));
            if (d2 > r * r) {
                continue;
            }
            const int tx = floor_div(cx, TILE);
            const int tz = floor_div(cz, TILE);
            const int64_t key = sculpt_key(tx, tz);
            const int i = (cz - tz * TILE) * TILE + (cx - tx * TILE);
            auto wit = writable.find(key);
            if (wit == writable.end()) {
                auto old = next->find(key);
                std::shared_ptr<const SculptTile> was = old == next->end() ? nullptr : old->second;
                const int m_was = was ? was->mat[i] : 0xFF;
                const int c_was = was ? was->col[i] : 0xFF;
                if (code(material, m_was) == m_was && code(colour, c_was) == c_was) {
                    continue;   // nothing to change, and no tile worth cloning
                }
                if (stroke != nullptr && stroke->before.find(key) == stroke->before.end()) {
                    stroke->before.emplace(key, was);
                }
                auto fresh = was ? std::make_shared<SculptTile>(*was) : std::make_shared<SculptTile>();
                wit = writable.emplace(key, fresh).first;
                (*next)[key] = fresh;
            }
            SculptTile &t = *wit->second;
            t.mat[i] = (uint8_t)code(material, t.mat[i]);
            t.col[i] = (uint8_t)code(colour, t.col[i]);
        }
    }
    publish(std::move(next));
    if (stroke != nullptr) {
        stroke->bounds = merge_rect(stroke->bounds, box);
    }
    return box;
}

Rect2i BrickTerrain::paint_form(int x, int z, double radius, int form) {
    const float r = (float)std::max(radius, 0.5);
    const int ri = (int)std::ceil(r);
    const Rect2i box(x - ri, z - ri, ri * 2 + 1, ri * 2 + 1);
    const int code = form < 0 ? 0xFF : std::clamp(form, 0, 1);
    auto next = std::make_shared<SculptMap>(*std::atomic_load(&g_sculpt));
    Stroke *stroke = g_strokes.empty() ? nullptr : &g_strokes.back();
    std::unordered_map<int64_t, std::shared_ptr<SculptTile>> writable;
    for (int cz = box.position.y; cz < box.position.y + box.size.y; ++cz) {
        for (int cx = box.position.x; cx < box.position.x + box.size.x; ++cx) {
            const float d2 = (float)((cx - x) * (cx - x) + (cz - z) * (cz - z));
            if (d2 > r * r) {
                continue;
            }
            const int tx = floor_div(cx, TILE);
            const int tz = floor_div(cz, TILE);
            const int64_t key = sculpt_key(tx, tz);
            const int i = (cz - tz * TILE) * TILE + (cx - tx * TILE);
            auto wit = writable.find(key);
            if (wit == writable.end()) {
                auto old = next->find(key);
                std::shared_ptr<const SculptTile> was = old == next->end() ? nullptr : old->second;
                if ((was ? was->form[i] : 0xFF) == code) {
                    continue;   // nothing to change, and no tile worth cloning
                }
                if (stroke != nullptr && stroke->before.find(key) == stroke->before.end()) {
                    stroke->before.emplace(key, was);
                }
                auto fresh = was ? std::make_shared<SculptTile>(*was) : std::make_shared<SculptTile>();
                wit = writable.emplace(key, fresh).first;
                (*next)[key] = fresh;
            }
            wit->second->form[i] = (uint8_t)code;
        }
    }
    publish(std::move(next));
    if (stroke != nullptr) {
        stroke->bounds = merge_rect(stroke->bounds, box);
    }
    return box;
}

int BrickTerrain::form_at(int x, int z) { return layer_form(x, z); }

PackedByteArray BrickTerrain::get_form_tile(int tx, int tz) {
    PackedByteArray out;
    auto m = std::atomic_load(&g_sculpt);
    auto it = m->find(sculpt_key(tx, tz));
    if (it == m->end()) {
        return out;
    }
    out.resize(TILE * TILE);
    for (int i = 0; i < TILE * TILE; ++i) {
        out.set(i, it->second->form[i]);
    }
    return out;
}

void BrickTerrain::set_form_tile(int tx, int tz, const PackedByteArray &bytes) {
    if (bytes.size() != TILE * TILE) {
        return;
    }
    auto next = std::make_shared<SculptMap>(*std::atomic_load(&g_sculpt));
    auto old = next->find(sculpt_key(tx, tz));
    auto t = old == next->end() ? std::make_shared<SculptTile>()
                                : std::make_shared<SculptTile>(*old->second);
    for (int i = 0; i < TILE * TILE; ++i) {
        t->form[i] = bytes[i];
    }
    (*next)[sculpt_key(tx, tz)] = t;
    publish(std::move(next));
}

Vector2i BrickTerrain::surface_paint_at(int x, int z) {
    return Vector2i(layer_material(x, z), layer_colour(x, z));
}

int BrickTerrain::colour_at(int x, int z) {
    const int painted = layer_colour(x, z);
    return painted != 0xFF ? painted : brick::material_filament(material_at(x, z));
}

PackedByteArray BrickTerrain::get_surface_paint_tile(int tx, int tz) {
    PackedByteArray out;
    auto m = std::atomic_load(&g_sculpt);
    auto it = m->find(sculpt_key(tx, tz));
    if (it == m->end()) {
        return out;
    }
    out.resize(TILE * TILE * 2);
    for (int i = 0; i < TILE * TILE; ++i) {
        out.set(i, it->second->mat[i]);
        out.set(TILE * TILE + i, it->second->col[i]);
    }
    return out;
}

void BrickTerrain::set_surface_paint_tile(int tx, int tz, const PackedByteArray &bytes) {
    if (bytes.size() != TILE * TILE * 2) {
        return;
    }
    auto next = std::make_shared<SculptMap>(*std::atomic_load(&g_sculpt));
    auto old = next->find(sculpt_key(tx, tz));
    auto t = old == next->end() ? std::make_shared<SculptTile>()
                                : std::make_shared<SculptTile>(*old->second);
    for (int i = 0; i < TILE * TILE; ++i) {
        t->mat[i] = bytes[i];
        t->col[i] = bytes[TILE * TILE + i];
    }
    (*next)[sculpt_key(tx, tz)] = t;
    publish(std::move(next));
}

void BrickTerrain::set_sculpt_tile(int tx, int tz, const PackedFloat32Array &metres) {
    auto next = std::make_shared<SculptMap>(*std::atomic_load(&g_sculpt));
    auto old = next->find(sculpt_key(tx, tz));
    auto t = old == next->end() ? std::make_shared<SculptTile>()
                                : std::make_shared<SculptTile>(*old->second);
    for (int i = 0; i < TILE * TILE; ++i) {
        t->v[i] = metres.size() == TILE * TILE ? metres[i] / PLATE_M : 0.0f;
    }
    (*next)[sculpt_key(tx, tz)] = t;
    publish(std::move(next));
}

void BrickTerrain::add_paint(int x, int z, int radius, int skirt, int material) {
    Paint p;
    p.x = x;
    p.z = z;
    p.radius = std::max(radius, 0);
    p.skirt = std::max(skirt, 0);
    p.mat = (uint8_t)std::min(std::max(material, 1), (int)MAT_ROAD);
    g_paints.push_back(p);
}

void BrickTerrain::clear_paints() { g_paints.clear(); }
int BrickTerrain::paint_count() { return (int)g_paints.size(); }

Dictionary BrickTerrain::get_paint(int index) {
    Dictionary d;
    if (index < 0 || index >= (int)g_paints.size()) {
        return d;
    }
    const Paint &p = g_paints[(size_t)index];
    d["x"] = p.x;
    d["z"] = p.z;
    d["radius"] = p.radius;
    d["skirt"] = p.skirt;
    d["material"] = (int)p.mat;
    return d;
}

void BrickTerrain::set_paint(int index, int x, int z, int radius, int skirt,
        int material) {
    if (index < 0 || index >= (int)g_paints.size()) {
        return;
    }
    Paint &p = g_paints[(size_t)index];
    p.x = x;
    p.z = z;
    p.radius = std::max(radius, 0);
    p.skirt = std::max(skirt, 0);
    p.mat = (uint8_t)std::min(std::max(material, 1), (int)MAT_ROAD);
}

void BrickTerrain::remove_paint(int index) {
    if (index < 0 || index >= (int)g_paints.size()) {
        return;
    }
    g_paints.erase(g_paints.begin() + index);
}

Rect2i BrickTerrain::paint_bounds(int index) {
    if (index < 0 || index >= (int)g_paints.size()) {
        return Rect2i();
    }
    const Paint &p = g_paints[(size_t)index];
    const int r = p.radius + p.skirt;
    return Rect2i(p.x - r, p.z - r, r * 2 + 1, r * 2 + 1);
}

int BrickTerrain::paint_at(int x, int z) { return painted_at(x, z, g_field.seed); }

PackedStringArray BrickTerrain::material_names() {
    PackedStringArray out;
    out.push_back("air");
    out.push_back("grass");
    out.push_back("dirt");
    out.push_back("sand");
    out.push_back("stone");
    out.push_back("dark stone");
    out.push_back("road");
    for (const char *n : { "snow", "gravel", "sandstone", "red sand", "terracotta",
            "cream terracotta", "red terracotta", "clay", "bedrock", "coal ore", "iron ore",
            "copper ore", "gold ore", "redstone ore", "lapis ore", "diamond ore", "podzol",
            "dry grass", "lush grass", "cold grass", "dark grass", "granite", "diorite", "ice", "obsidian",
            "wood", "leaves", "pale wood", "birch wood", "light leaves",
            "autumn leaves", "red leaves", "farmland", "wet farmland", "glass", "wire brick", "pipe brick" }) {
        out.push_back(n);
    }
    return out;
}

void BrickTerrain::set_sun_direction(Vector3 to_sun) { g_sun_dir = to_sun; }
Vector3 BrickTerrain::get_sun_direction() { return g_sun_dir; }
bool BrickTerrain::sunlit(int x, int z) { return sun_reaches(x, z); }

/// The top solid plate of column (x, z): with `islands` false, the ground's
/// under any floating island (Docs/TerrainGen2.md 4) -- what the coarse far
/// tier draws as a heightfield, where an island would be a pillar.
static int surface_scan(int x, int z, bool islands);

int BrickTerrain::surface_plate(int x, int z) { return surface_scan(x, z, true); }

/// The ground's top under any floating island (the coarse tier's height).
static int ground_plate(int x, int z) { return surface_scan(x, z, false); }

/// A far cell over a river or a network lake (Docs/TerrainGen2.md 5):
/// water's colour, so a channel narrower than the cell still shows as a
/// line of cells. Rivers wider than a third of a cell show; the rest of
/// the cell's half-width is searched.
/// `water_m`, if given, takes the water's top in metres (unchanged where no
/// river): the cell is drawn there, not at its banks' height -- a light blue
/// block on the land, before (TerrainGen2.md 19).
static Color far_river_tint(int px, int pz, int step, Color col, float *water_m = nullptr) {
    if (!biomes_on() || !gen_params().rivers) {
        return col;
    }
    int w = INT_MIN;
    if (!river_near(gen_params(), g_field.seed, px, pz, (float)step * STUD_M * 0.35f, water_m != nullptr ? &w : nullptr)) {
        return col;
    }
    if (water_m != nullptr && w != INT_MIN) {
        *water_m = (float)(w + 1) * BRICK_M;
    }
    return Color(0.20f, 0.42f, 0.70f, col.a);
}

static int surface_scan(int x, int z, bool islands) {
    if (biomes_on()) {
        // One column decision, then a scan down it: solid_at per plate would
        // decide the column again for every plate of air above the ground.
        const BColumn c = biome_column(g_field.seed, x, z);
        int floor_p = c.low_p - SECTION_BELOW;
        const int dug = deepest_edit_near(floor_div(x, TILE), floor_div(z, TILE));
        if (dug != INT_MAX) {
            floor_p = std::min(floor_p, dug - 6);
        }
        const bool any_edits = !edits_empty();
        int last_b = INT_MIN;
        int last_v = MAT_AIR;
        const int placed = highest_edit_near(floor_div(x, TILE), floor_div(z, TILE));
        const int from = std::max(islands ? c.bound_p : ground_bound_p(c), placed);
        for (int yp = from; yp > floor_p; --yp) {
            int v;
            const int e = any_edits ? edit_at(pack_cell(x, yp, z)) : -1;
            if (e >= 0) {
                v = e;
            } else {
                const int yb = floor_div(yp, PLATES_PER_CELL);
                if (yb != last_b) {
                    last_b = yb;
                    last_v = biome_cell(c, g_field.seed, x, yb, z);
                }
                v = last_v;
            }
            if (v != MAT_AIR) {
                return yp;
            }
        }
        return floor_p;
    }
    const int top = g_field.top_plate(x, z);
    if (g_flat_mode) {
        return top;   // nothing is ever carved out of it
    }
    int floor_p = top - SECTION_BELOW;
    const int dug = deepest_edit_near(floor_div(x, TILE), floor_div(z, TILE));
    if (dug != INT_MAX) {
        floor_p = std::min(floor_p, dug - 6);
    }
    const int placed = highest_edit_near(floor_div(x, TILE), floor_div(z, TILE));
    for (int yp = std::max(top, placed); yp > floor_p; --yp) {
        if (g_field.solid_at(x, yp, z) != MAT_AIR) {
            return yp;
        }
    }
    return floor_p;
}

/// TerrainNav (ai/terrain_nav.cpp, Docs/MineCreatures.md 2): plates
/// [y0, y0 + n) of column (x, z), 1 solid, 0 air. The same answer as
/// solid_at per plate, with the biome column decided once and each brick's
/// cell once -- solid_at decides the column again for every plate. Safe from
/// a worker: the edit tables are read lock-free (edit_lock).
void terrain_column_solid(int x, int z, int y0, int n, uint8_t *out) {
    if (biomes_on()) {
        // The live cells (step 2) when they hold every plate asked.
        LiveColumn lc;
        if (live_column(x, z, lc) && lc.has(y0) && lc.has(y0 + n - 1)) {
            for (int i = 0; i < n; ++i) {
                out[i] = lc.at(y0 + i) != MAT_AIR ? 1 : 0;
            }
            return;
        }
        const BColumn c = biome_column(g_field.seed, x, z);
        const bool any_edits = !edits_empty();
        int last_b = INT_MIN;
        int last_v = MAT_AIR;
        for (int i = 0; i < n; ++i) {
            const int yp = y0 + i;
            int v = any_edits ? edit_at(pack_cell(x, yp, z)) : -1;
            if (v < 0) {
                const int yb = floor_div(yp, PLATES_PER_CELL);
                if (yb != last_b) {
                    last_b = yb;
                    last_v = biome_cell(c, g_field.seed, x, yb, z);
                }
                v = last_v;
            }
            out[i] = v != MAT_AIR ? 1 : 0;
        }
        return;
    }
    for (int i = 0; i < n; ++i) {
        out[i] = g_field.solid_at(x, y0 + i, z) != MAT_AIR ? 1 : 0;
    }
}

int BrickTerrain::generated_plate(int x, int z) {
    if (biomes_on()) {
        // The biome world's own surface, not the classic field's: the shore
        // field asked this whether dug ground was sea, and with the classic
        // answer a pit dug below the sea line inland drew the sea in it.
        return biome_column(g_field.seed, x, z).sb * PLATES_PER_CELL + PLATES_PER_CELL - 1;
    }
    t_bare_field = true;
    const int top = g_field.top_plate(x, z);
    t_bare_field = false;
    return top;
}

int BrickTerrain::solid_at(int x, int yp, int z) { return g_field.solid_at(x, yp, z); }

PackedInt32Array BrickTerrain::material_courses(Vector3i lo, Vector3i hi, int material, int plates) {
    // WiringLinks.scan's walk in one call (Docs/HandoffEditCells.md step 6:
    // a solid_at Callable a course-stud was a grenade's 0.1-0.3 ms). The same
    // cells in the same order: x, then z, then y by `plates` from lo.y.
    PackedInt32Array out;
    if (plates < 1 || hi.x < lo.x || hi.z < lo.z || hi.y < lo.y) {
        return out;
    }
    std::vector<int32_t> v;
    for (int x = lo.x; x <= hi.x; ++x) {
        for (int z = lo.z; z <= hi.z; ++z) {
            for (int y = lo.y; y <= hi.y; y += plates) {
                bool all = true;
                for (int p = 0; p < plates && all; ++p) {
                    all = g_field.solid_at(x, y + p, z) == material;
                }
                if (all) {
                    v.push_back(x);
                    v.push_back(y);
                    v.push_back(z);
                }
            }
        }
    }
    out.resize((int64_t)v.size());
    if (!v.empty()) {
        std::memcpy(out.ptrw(), v.data(), v.size() * sizeof(int32_t));
    }
    return out;
}

int BrickTerrain::get_edit_count() { return (int)edit_count(); }

static void light_store_clear();
static void light_stats_into(Dictionary &d, bool reset);

void BrickTerrain::clear_terrain_edits() {
    clear_edits();
    light_store_clear();
    for (LiveStore *st : { &g_live, &g_live_sec }) {
        std::lock_guard<std::mutex> lk(st->lock);
        st->tiles.clear();
    }
}

void BrickTerrain::set_live_cells(bool on) {
    g_live_on.store(on, std::memory_order_relaxed);
    for (LiveStore *st : { &g_live, &g_live_sec }) {
        std::lock_guard<std::mutex> lk(st->lock);
        st->tiles.clear();
    }
}

bool BrickTerrain::get_live_cells() { return g_live_on.load(std::memory_order_relaxed); }

void BrickTerrain::set_kept_light(bool on) {
    g_kept_light.store(on, std::memory_order_relaxed);
    light_store_clear();
}

bool BrickTerrain::get_kept_light() { return g_kept_light.load(std::memory_order_relaxed); }

void BrickTerrain::set_light_centre(Vector2i tile) {
    g_light_cz.store(tile.y, std::memory_order_relaxed);
    g_light_cx.store(tile.x, std::memory_order_relaxed);
}

/// A setting the PACKER reads: when it changes, the kept tiles (packed_tile)
/// were laid under the old one, so none may be handed out again. Without it
/// curves switched on or off kept the old pieces: holes where a curve was,
/// two tops where one came (terrain_probe, "curved ground").
template <typename T>
static void set_packer_setting(T &setting, T value) {
    if (setting != value) {
        setting = value;
        brick::bump_field_version();
    }
}

void BrickTerrain::set_flat_mode(bool on) { set_packer_setting(g_flat_mode, on); }

void BrickTerrain::set_behind_faces(bool on) {
    g_behind_faces.store(on, std::memory_order_relaxed);
    brick::bump_field_version();
}

bool BrickTerrain::get_behind_faces() { return g_behind_faces.load(std::memory_order_relaxed); }

void BrickTerrain::set_collider_region(int studs) {
    g_coll_region.store(studs, std::memory_order_relaxed);
}

int BrickTerrain::get_collider_region() { return coll_region(); }

// Shared box shapes by size (mm), as TerrainTile._box_shape keeps them.
static std::unordered_map<uint64_t, RID> g_box_shapes;

int BrickTerrain::add_boxes(RID body, const PackedFloat32Array &boxes, int from, int to) {
    PhysicsServer3D *ps = PhysicsServer3D::get_singleton();
    const int n = (int)(boxes.size() / 6);
    from = std::max(0, from);
    to = std::min(n, to);
    const float *b = boxes.ptr();
    for (int i = from; i < to; ++i) {
        const float *o = b + (size_t)i * 6;
        const int64_t kx = (int64_t)std::lround(o[3] * 1000.0f);
        const int64_t ky = (int64_t)std::lround(o[4] * 1000.0f);
        const int64_t kz = (int64_t)std::lround(o[5] * 1000.0f);
        const uint64_t key = ((uint64_t)(kx & 0x1FFFFF) << 42) | ((uint64_t)(ky & 0x1FFFFF) << 21)
                | (uint64_t)(kz & 0x1FFFFF);
        auto it = g_box_shapes.find(key);
        if (it == g_box_shapes.end()) {
            const RID rid = ps->box_shape_create();
            ps->shape_set_data(rid, Vector3(o[3], o[4], o[5]) * 0.5f);
            it = g_box_shapes.emplace(key, rid).first;
        }
        ps->body_add_shape(body, it->second, Transform3D(Basis(), Vector3(o[0], o[1], o[2])));
    }
    return std::max(0, to - from);
}

void BrickTerrain::free_box_shapes() {
    PhysicsServer3D *ps = PhysicsServer3D::get_singleton();
    for (auto &kv : g_box_shapes) {
        ps->free_rid(kv.second);
    }
    g_box_shapes.clear();
}

void BrickTerrain::set_behind_centre(Vector3i tile_plate) {
    g_behind_cx.store(tile_plate.x, std::memory_order_relaxed);
    g_behind_cy.store(tile_plate.y, std::memory_order_relaxed);
    g_behind_cz.store(tile_plate.z, std::memory_order_relaxed);
}

void BrickTerrain::set_behind_reach(int studs) {
    g_behind_reach.store(std::max(studs, 0), std::memory_order_relaxed);
}
int BrickTerrain::get_behind_reach() { return g_behind_reach.load(std::memory_order_relaxed); }
void BrickTerrain::set_behind_eye(Vector2i stud) {
    g_behind_ex.store(stud.x, std::memory_order_relaxed);
    g_behind_ez.store(stud.y, std::memory_order_relaxed);
}

bool BrickTerrain::behind_wanted(int tx, int sy, int tz) {
    if (!behind_tile(tx, tz)) {
        return false;
    }
    if (sy == INT_MIN) {
        return true;
    }
    const int lo = sy * DEEP_SECTION_PLATES, hi = lo + DEEP_SECTION_PLATES;
    const int cy = g_behind_cy.load(std::memory_order_relaxed);
    return hi > cy - BEHIND_PLATES && lo < cy + BEHIND_PLATES;
}

void BrickTerrain::set_plate_steps(bool on) { set_packer_setting(g_plate_steps, on); }
bool BrickTerrain::get_plate_steps() { return g_plate_steps; }

void BrickTerrain::set_smooth_terrain(bool on) { set_packer_setting(g_smooth_terrain, on); }
bool BrickTerrain::get_smooth_terrain() { return g_smooth_terrain; }
void BrickTerrain::set_shelves(double bricks, double share) {
    set_packer_setting(g_shelf_bricks, (float)std::max(0.0, bricks));
    set_packer_setting(g_shelf_share, (float)std::clamp(share, 0.0, 0.9));
}
Vector2 BrickTerrain::get_shelves() { return Vector2(g_shelf_bricks, g_shelf_share); }
void BrickTerrain::set_curve_step(int studs) { g_curve_step = std::max(1, studs); }
int BrickTerrain::get_curve_step() { return g_curve_step; }
void BrickTerrain::set_smooth_slopes(bool on) { set_packer_setting(g_smooth_slopes, on); }
bool BrickTerrain::get_smooth_slopes() { return g_smooth_slopes; }
void BrickTerrain::set_curve_slope(double plates_per_stud) {
    set_packer_setting(g_curve_slope, (float)std::max(0.0, plates_per_stud));
}
double BrickTerrain::get_curve_slope() { return (double)g_curve_slope; }

double BrickTerrain::surface_raw(int x, int z) {
    // The half plate matches the mesher: the curve runs through the middle
    // of the staircase it replaces, not along its top.
    return ((double)g_field.raw_plate(x, z) + 0.5) * (double)PLATE_M;
}

void BrickTerrain::set_curve_bricks(double share) {
    g_curve_bricks = (float)std::max(0.0, std::min(1.0, share));
}
double BrickTerrain::get_curve_bricks() { return (double)g_curve_bricks; }

bool BrickTerrain::smooth_at(int x, int z) {
    if (!g_smooth_terrain) {
        return false;
    }
    const int t = g_field.top_plate(x, z);
    int qstep = 0;
    qstep = std::max(qstep, std::abs(g_field.top_plate(x - 1, z) - t));
    qstep = std::max(qstep, std::abs(g_field.top_plate(x + 1, z) - t));
    qstep = std::max(qstep, std::abs(g_field.top_plate(x, z - 1) - t));
    qstep = std::max(qstep, std::abs(g_field.top_plate(x, z + 1) - t));
    return smooth_column(g_field, x, z, qstep);
}

void BrickTerrain::set_overlay_chance(double c) {
    g_overlay_chance = (float)std::max(0.0, std::min(1.0, c));
}

double BrickTerrain::get_overlay_chance() { return (double)g_overlay_chance; }

void BrickTerrain::set_overlay_facing(bool on) { g_overlay_facing.store(on, std::memory_order_relaxed); }
bool BrickTerrain::get_overlay_facing() { return g_overlay_facing.load(std::memory_order_relaxed); }
void BrickTerrain::set_overlay_aim(double m) { g_overlay_aim.store((float)std::max(m, 0.0), std::memory_order_relaxed); }
double BrickTerrain::get_overlay_aim() { return g_overlay_aim.load(std::memory_order_relaxed); }
void BrickTerrain::set_overlay_look(double deg) {
    g_overlay_look.store((float)(std::max(deg, 0.0) * Math_PI / 180.0), std::memory_order_relaxed);
}
double BrickTerrain::get_overlay_look() { return g_overlay_look.load(std::memory_order_relaxed) * 180.0 / Math_PI; }
bool BrickTerrain::get_flat_mode() { return g_flat_mode; }

namespace {
/// A column an edit changed: its lowest and highest changed plate.
struct EditCol { int x, z, lo, hi; };

/// THE BRICKS AN EDIT CUTS OVER A TILE EDGE. The tiles within MARGIN of a
/// changed cell are named because their samples hold it; but a pattern brick
/// is up to 6 studs long, and a tile reads every brick that lies in it or in
/// the MARGIN round it (its faces' edges, its behind faces), so a cell changed
/// up to 7 studs past a tile's edge can cut (or make whole) a brick that tile
/// reads. After an edit: each changed column 3 to 7 studs from an edge, the
/// bricks its change can have cut that reach the tile's margin --
///  * those of the changed courses, and of the column's new top course or the
///    one just covered (a top course is the packer's, not the bond's);
///  * bricks across a step (step_brick) under them: whole only while every
///    column of theirs is as generated up to the course over its top;
///  * the old pattern's, of cells built by edits (bond_rect's 4 x 4 block).
/// Their tiles go into `touched`, and into `out` ("cut_boxes": lo and hi, 6
/// ints a tile) for the deep sections and islands, named by box, and
/// "cut_tiles" (they are in `tiles` too): baked, but the edit's hole need not
/// wait for them -- no cell of theirs changed. (Found by
/// terrain_edit_bench_probe, --edges: a 2x6 stayed whole in the next tile.)
void name_cut_bricks(const std::vector<EditCol> &cols, std::set<std::pair<int, int>> &touched, Dictionary &out) {
    constexpr int BRICK = 5;                  // a brick's other end from a cell of it
    constexpr int REACH = BRICK + MARGIN;     // ...and to a tile that reads it
    if (cols.empty() || !biomes_on()) {
        return;
    }
    brick::PatternView pat;
    if (!pat.on()) {
        return;
    }
    const std::set<std::pair<int, int>> near = touched;
    std::map<std::pair<int, int>, std::array<int, 6>> cut;
    auto add = [&](int x0, int z0, int x1, int z1, int c0, int c1, bool built) {
        for (int tz = floor_div(z0 - MARGIN, TILE); tz <= floor_div(z1 + MARGIN, TILE); ++tz) {
            for (int tx = floor_div(x0 - MARGIN, TILE); tx <= floor_div(x1 + MARGIN, TILE); ++tx) {
                if (near.count({ tx, tz }) > 0) {
                    continue;
                }
                const int ax = std::max(x0, tx * TILE - MARGIN), bx = std::min(x1, tx * TILE + TILE - 1 + MARGIN);
                const int az = std::max(z0, tz * TILE - MARGIN), bz = std::min(z1, tz * TILE + TILE - 1 + MARGIN);
                // Only if there is some of the brick there to read. (Only
                // bricks beside open air there, 2026-12-23: behind faces went
                // stale, and it named only 8 % fewer.)
                bool any = false;
                for (int c = c0; c <= c1 && !any; ++c) {
                    for (int z = az; z <= bz && !any; ++z) {
                        for (int x = ax; x <= bx && !any; ++x) {
                            any = built ? built_cell(x, c, z)
                                        : g_field.solid_at(x, c * PLATES_PER_CELL, z) != MAT_AIR;
                        }
                    }
                }
                if (!any) {
                    continue;
                }
                // The box as that tile's own (its nearest studs): sections
                // and islands are told by it with no margin added.
                const int qx0 = std::clamp(ax, tx * TILE, tx * TILE + TILE - 1), qx1 = std::clamp(bx, tx * TILE, tx * TILE + TILE - 1);
                const int qz0 = std::clamp(az, tz * TILE, tz * TILE + TILE - 1), qz1 = std::clamp(bz, tz * TILE, tz * TILE + TILE - 1);
                const int p0 = c0 * PLATES_PER_CELL, p1 = c1 * PLATES_PER_CELL + PLATES_PER_CELL - 1;
                auto it = cut.find({ tx, tz });
                if (it == cut.end()) {
                    cut[{ tx, tz }] = { qx0, p0, qz0, qx1, p1, qz1 };
                } else {
                    auto &b = it->second;
                    b = { std::min(b[0], qx0), std::min(b[1], p0), std::min(b[2], qz0),
                        std::max(b[3], qx1), std::max(b[4], p1), std::max(b[5], qz1) };
                }
            }
        }
    };
    for (const EditCol &e : cols) {
        bool far_edge = false;
        for (int dz = -1; dz <= 1 && !far_edge; ++dz) {
            for (int dx = -1; dx <= 1 && !far_edge; ++dx) {
                far_edge = near.count({ floor_div(e.x + dx * REACH, TILE), floor_div(e.z + dz * REACH, TILE) }) == 0;
            }
        }
        if (!far_edge) {
            continue;
        }
        const int lo = floor_div(e.lo, PLATES_PER_CELL), hi = floor_div(e.hi, PLATES_PER_CELL);
        auto at = [&](int c) {
            brick::FitBrick b;
            if (pat.brick(e.x, c, e.z, b)) {
                add(b.x, b.z, b.x + b.sx - 1, b.z + b.sz - 1, b.c, b.c + b.h - 1, false);
            }
            // bond_rect's block of this cell.
            const int p = c & 1, row = bond_fdiv(e.z - p, 4), bz = row * 4 + p;
            const int ox = p + 2 * (int)(bond_hash(row, c, 0x51) & 1U), bx = bond_fdiv(e.x - ox, 4) * 4 + ox;
            add(bx, bz, bx + 3, bz + 3, c, c, true);
        };
        for (int c = lo; c <= hi; ++c) {
            at(c);
        }
        const int top = floor_div(BrickTerrain::surface_plate(e.x, e.z), PLATES_PER_CELL);
        if (top < lo) {
            at(top);
        } else if (top <= hi) {
            at(lo - 1);
        }
        // Bricks across a step under the change.
        int gp = 0;
        if (!brick::generated_top_kept(e.x, e.z, gp) || lo > floor_div(gp, PLATES_PER_CELL) + 1) {
            continue;
        }
        int lowest = INT_MAX;
        for (int dz = -BRICK; dz <= BRICK; ++dz) {
            for (int dx = -BRICK; dx <= BRICK; ++dx) {
                int p = 0;
                if (brick::generated_top_kept(e.x + dx, e.z + dz, p)) {
                    lowest = std::min(lowest, floor_div(p, PLATES_PER_CELL));
                }
            }
        }
        for (int c = lo - 1; c >= lowest; --c) {
            brick::FitBrick b;
            if (!pat.brick(e.x, c, e.z, b)) {
                break;
            }
            bool step = false;
            for (int z = b.z; z < b.z + b.sz && !step; ++z) {
                for (int x = b.x; x < b.x + b.sx && !step; ++x) {
                    int p = 0;
                    step = brick::generated_top_kept(x, z, p) && floor_div(p, PLATES_PER_CELL) == c;
                }
            }
            if (step) {
                add(b.x, b.z, b.x + b.sx - 1, b.z + b.sz - 1, b.c, b.c + b.h - 1, false);
            }
        }
    }
    if (cut.empty()) {
        return;
    }
    PackedInt32Array boxes, tiles;
    for (const auto &kv : cut) {
        touched.insert(kv.first);
        tiles.push_back(kv.first.first);
        tiles.push_back(kv.first.second);
        for (int v : kv.second) {
            boxes.push_back(v);
        }
    }
    out["cut_boxes"] = boxes;
    out["cut_tiles"] = tiles;
}
} // namespace

Dictionary BrickTerrain::carve(Vector3 world_point, double radius_m) {
    LiveBatch live_batch;   // live cells published at the end (step 2)
    Dictionary out;
    const double r = std::max(radius_m, (double)STUD_M * 0.5);
    const int cx = (int)std::floor(world_point.x / STUD_M);
    const int cy = (int)std::floor(world_point.y / PLATE_M);
    const int cz = (int)std::floor(world_point.z / STUD_M);
    const int rx = (int)std::ceil(r / STUD_M) + 1;
    const int ry = (int)std::ceil(r / PLATE_M) + 1;

    std::set<std::pair<int, int>> touched;
    PackedFloat32Array debris;
    int removed = 0;

    // A sphere in METRES, not in cells -- the grid is anisotropic (0.35 by
    // 0.14) and testing in cells would carve a lens.
    std::vector<EditCol> cols;
    for (int z = cz - rx; z <= cz + rx; ++z) {
        for (int x = cx - rx; x <= cx + rx; ++x) {
            EditCol col{ x, z, INT_MAX, INT_MIN };
            struct Keep {
                std::vector<EditCol> &v;
                EditCol &c;
                ~Keep() {
                    if (c.lo <= c.hi) {
                        v.push_back(c);
                    }
                }
            } keep{ cols, col };
            for (int y = cy - ry; y <= cy + ry; ++y) {
                const double wx = ((double)x + 0.5) * STUD_M - world_point.x;
                const double wy = ((double)y + 0.5) * PLATE_M - world_point.y;
                const double wz = ((double)z + 0.5) * STUD_M - world_point.z;
                if (wx * wx + wy * wy + wz * wz > r * r) {
                    continue;
                }
                const int mat = g_field.solid_at(x, y, z);
                // Bedrock is the floor of the world and does not break.
                if (mat == MAT_AIR || mat == MAT_BEDROCK) {
                    continue;
                }
                set_edit(x, y, z, MAT_AIR);
                ++removed;
                col.lo = std::min(col.lo, y);
                col.hi = std::max(col.hi, y);

                // Every cell within one stud of the tile edge dirties the
                // neighbour too: its mask reads across the boundary, so its
                // faces change even though none of its own cells did.
                for (int ddz = -1; ddz <= 1; ++ddz) {
                    for (int ddx = -1; ddx <= 1; ++ddx) {
                        touched.insert({ floor_div(x + ddx * MARGIN, TILE),
                                         floor_div(z + ddz * MARGIN, TILE) });
                    }
                }

                // Throw a piece for a thin shell of what was destroyed. The
                // whole volume would be thousands of bodies; the rim is what
                // anyone actually sees leave.
                const double d2 = wx * wx + wy * wy + wz * wz;
                if (d2 > (r * 0.62) * (r * 0.62) && hashf(x, y, z) < 0.10f) {
                    Color c = filament_colour(material_filament(mat));
                    const float t = piece_tint(g_field.seed, x, z);
                    debris.push_back(((float)x + 0.5f) * STUD_M);
                    debris.push_back(((float)y + 0.5f) * PLATE_M);
                    debris.push_back(((float)z + 0.5f) * STUD_M);
                    debris.push_back(STUD_M);
                    debris.push_back(PLATE_M * (float)PLATES_PER_CELL);
                    debris.push_back(STUD_M);
                    debris.push_back(c.r * t);
                    debris.push_back(c.g * t);
                    debris.push_back(c.b * t);
                }
            }
        }
    }

    // The kept light updated; the tiles whose light changed named too
    // (Docs/HandoffEditCells.md step 4).
    name_cut_bricks(cols, touched, out);
    light_flush_into(touched, out, cy + ry);
    PackedInt32Array tiles;
    for (const auto &t : touched) {
        tiles.push_back(t.first);
        tiles.push_back(t.second);
    }
    out["tiles"] = tiles;
    out["removed"] = removed;
    // The plate cells the sphere could have touched: the water reads its
    // ground again there (Docs/MineWater.md 4.3).
    out["box_lo"] = Vector3i(cx - rx, cy - ry, cz - rx);
    out["box_hi"] = Vector3i(cx + rx, cy + ry, cz + rx);
    out["debris"] = debris;
    out["edits"] = (int)edit_count();
    return out;
}

static inline int unpack21(int64_t v) {
    const int x = (int)(v & 0x1FFFFF);
    return (x & 0x100000) ? x - 0x200000 : x;
}

PackedByteArray BrickTerrain::get_edits() {
    PackedByteArray out;
    out.resize((int64_t)g_edits.size() * 13);
    uint8_t *w = out.ptrw();
    size_t i = 0;
    g_edits.each([&](uint64_t key, int32_t mat) {
        const int64_t k = (int64_t)key;
        const int32_t v[3] = { unpack21(k >> 42), unpack21(k >> 21), unpack21(k) };
        for (int a = 0; a < 3; ++a) {
            const uint32_t u = (uint32_t)v[a];
            w[i++] = (uint8_t)(u & 0xFF);
            w[i++] = (uint8_t)((u >> 8) & 0xFF);
            w[i++] = (uint8_t)((u >> 16) & 0xFF);
            w[i++] = (uint8_t)((u >> 24) & 0xFF);
        }
        w[i++] = (uint8_t)mat;
    });
    return out;
}

int BrickTerrain::set_edits(const PackedByteArray &bytes) {
    LiveBatch live_batch;   // live cells published at the end (step 2)
    const int64_t n = bytes.size() / 13;
    const uint8_t *r = bytes.ptr();
    for (int64_t k = 0; k < n; ++k) {
        int32_t v[3];
        for (int a = 0; a < 3; ++a) {
            const uint8_t *p = r + k * 13 + a * 4;
            v[a] = (int32_t)((uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16)
                    | ((uint32_t)p[3] << 24));
        }
        const int m = clamp_material((int)r[k * 13 + 12]);
        set_edit(v[0], v[1], v[2], m);
    }
    return (int)n;
}

int BrickTerrain::mark_placed(Vector3i lo, Vector3i hi, int material) {
    const int x0 = std::min(lo.x, hi.x), x1 = std::max(lo.x, hi.x);
    const int z0 = std::min(lo.z, hi.z), z1 = std::max(lo.z, hi.z);
    const int c0 = floor_div(std::min(lo.y, hi.y), PLATES_PER_CELL);
    const int c1 = floor_div(std::max(lo.y, hi.y), PLATES_PER_CELL);
    const int sx = x1 - x0 + 1, sz = z1 - z0 + 1;
    // A block is a brick: a few studs, a course or so. Nothing bigger.
    if (sx > 15 || sz > 15 || c1 - c0 > 8) {
        return 0;
    }
    int n = 0;
    for (int cc = c0; cc <= c1; ++cc) {
        for (int z = z0; z <= z1; ++z) {
            for (int x = x0; x <= x1; ++x) {
                bool all = true;
                for (int p = 0; p < PLATES_PER_CELL && all; ++p) {
                    all = g_field.solid_at(x, cc * PLATES_PER_CELL + p, z) == material;
                }
                if (!all) {
                    continue;
                }
                g_placed.put((uint64_t)pack_cell(x, cc, z), placed_code(x - x0, z - z0, sx, sz));
                bump_tiles_near(x, z);
                bump_brick_serial(x, cc * PLATES_PER_CELL, z);
                ++n;
            }
        }
    }
    return n;
}

int BrickTerrain::get_region_studs() { return REGION_STUDS; }

PackedInt32Array BrickTerrain::take_dirty_regions() {
    PackedInt32Array out;
    for (auto &e : g_regions) {
        if (!e.second.dirty) {
            continue;
        }
        e.second.dirty = false;
        const int64_t k = e.first;
        const int rx = (int)((k >> 28) & 0xFFFFFFF), rz = (int)(k & 0xFFFFFFF);
        // 28-bit signed back to int.
        out.push_back((rx & 0x8000000) ? rx - 0x10000000 : rx);
        out.push_back((rz & 0x8000000) ? rz - 0x10000000 : rz);
    }
    return out;
}

PackedByteArray BrickTerrain::get_region_edits(int rx, int rz) {
    PackedByteArray out;
    auto it = g_regions.find(region_key(rx, rz));
    if (it == g_regions.end()) {
        return out;
    }
    const std::vector<uint64_t> &keys = it->second.keys;
    out.resize((int64_t)keys.size() * 13);
    uint8_t *w = out.ptrw();
    size_t i = 0;
    for (uint64_t key : keys) {
        int32_t mat = 0;
        g_edits.find(key, mat);
        const int64_t k = (int64_t)key;
        const int32_t v[3] = { unpack21(k >> 42), unpack21(k >> 21), unpack21(k) };
        for (int a = 0; a < 3; ++a) {
            const uint32_t u = (uint32_t)v[a];
            w[i++] = (uint8_t)(u & 0xFF);
            w[i++] = (uint8_t)((u >> 8) & 0xFF);
            w[i++] = (uint8_t)((u >> 16) & 0xFF);
            w[i++] = (uint8_t)((u >> 24) & 0xFF);
        }
        w[i++] = (uint8_t)mat;
    }
    return out;
}

PackedInt32Array BrickTerrain::get_placed() {
    PackedInt32Array out;
    g_placed.each([&](uint64_t key, int32_t v) {
        if (v == 0) {
            return;
        }
        const int64_t k = (int64_t)key;
        out.push_back(unpack21(k >> 42));
        out.push_back(unpack21(k >> 21));
        out.push_back(unpack21(k));
        out.push_back(v);
    });
    return out;
}

Vector4i BrickTerrain::placed_rect(int x, int course, int z) {
    int rx = 0, rz = 0, sx = 0, sz = 0;
    if (!placed_at(x, course, z, rx, rz, sx, sz)) {
        return Vector4i();
    }
    return Vector4i(rx, rz, sx, sz);
}

int BrickTerrain::set_placed(const PackedInt32Array &cells) {
    int n = 0;
    for (int64_t i = 0; i + 3 < cells.size(); i += 4) {
        g_placed.put((uint64_t)pack_cell(cells[i], cells[i + 1], cells[i + 2]), cells[i + 3]);
        bump_brick_serial(cells[i], cells[i + 1] * PLATES_PER_CELL, cells[i + 2]);
        ++n;
    }
    return n;
}

Dictionary BrickTerrain::fill_box(Vector3i lo, Vector3i hi, int material, bool only_air) {
    LiveBatch live_batch;   // live cells published at the end (step 2)
    Dictionary out;
    const int mat = clamp_material(material);
    std::set<std::pair<int, int>> touched;
    int changed = 0;
    // A placed block is at most a few studs across; refuse anything huge.
    if ((int64_t)(hi.x - lo.x + 1) * (hi.y - lo.y + 1) * (hi.z - lo.z + 1) > 200000) {
        out["tiles"] = PackedInt32Array();
        out["changed"] = 0;
        return out;
    }
    std::vector<EditCol> cols;
    // A column's cells read first, its ground worked out once: a cell at a time
    // worked the whole column out again for each plate where the tile is not
    // kept (a temple laid 112 m off: Docs/FrameHunt.md 12).
    std::vector<int> was((size_t)std::max(0, hi.y - lo.y + 1));
    for (int z = lo.z; z <= hi.z; ++z) {
        for (int x = lo.x; x <= hi.x; ++x) {
            g_field.solid_column(x, z, lo.y, (int)was.size(), was.data());
            int y0 = INT_MAX, y1 = INT_MIN;
            for (int y = lo.y; y <= hi.y; ++y) {
                const int old = was[(size_t)(y - lo.y)];
                if (old == mat || old == MAT_BEDROCK) {
                    continue;
                }
                if (only_air && old != MAT_AIR) {
                    continue;
                }
                set_edit(x, y, z, mat);
                ++changed;
                y0 = std::min(y0, y);
                y1 = std::max(y1, y);
            }
            if (y0 <= y1) {
                cols.push_back(EditCol{ x, z, y0, y1 });
                for (int ddz = -1; ddz <= 1; ++ddz) {
                    for (int ddx = -1; ddx <= 1; ++ddx) {
                        touched.insert({ floor_div(x + ddx * MARGIN, TILE),
                                         floor_div(z + ddz * MARGIN, TILE) });
                    }
                }
            }
        }
    }
    // The kept light updated; the tiles whose light changed named too
    // (Docs/HandoffEditCells.md step 4).
    name_cut_bricks(cols, touched, out);
    light_flush_into(touched, out, hi.y);
    PackedInt32Array tiles;
    for (const auto &t : touched) {
        tiles.push_back(t.first);
        tiles.push_back(t.second);
    }
    out["tiles"] = tiles;
    out["changed"] = changed;
    out["box_lo"] = lo;
    out["box_hi"] = hi;
    return out;
}

namespace {
Color piece_colour(const TileSample &s, int ox, int oz, int mat, bool studded);
}

Dictionary BrickTerrain::find_brick(Vector3 point, Vector3 normal) {
    Dictionary out;
    PackedInt32Array runs;
    PackedFloat32Array debris;
    out["runs"] = runs;
    out["debris"] = debris;
    const Vector3 n = normal.length_squared() > 1e-6 ? normal.normalized() : Vector3(0, 1, 0);
    // The cell just inside the face that was hit; a glancing hit lands on the
    // face itself, so step in a little further until it is solid.
    int x = 0, yp = 0, z = 0;
    bool found = false;
    for (int k = 1; k <= 6 && !found; ++k) {
        const Vector3 in = point - n * (real_t)(0.03 * k);
        x = (int)std::floor(in.x / STUD_M);
        yp = (int)std::floor(in.y / PLATE_M);
        z = (int)std::floor(in.z / STUD_M);
        const int m = g_field.solid_at(x, yp, z);
        found = m != MAT_AIR && m != MAT_BEDROCK;
    }
    if (!found) {
        return out;
    }
    return find_brick_cell(Vector3i(x, yp, z));
}

Dictionary BrickTerrain::find_brick_cell(Vector3i cell) {
    Dictionary out;
    PackedInt32Array runs;
    PackedFloat32Array debris;
    out["runs"] = runs;
    out["debris"] = debris;
    const int x = cell.x, yp = cell.y, z = cell.z;
    {
        const int m = g_field.solid_at(x, yp, z);
        if (m == MAT_AIR || m == MAT_BEDROCK) {
            return out;
        }
    }
    const int tx = floor_div(x, TILE), tz = floor_div(z, TILE);
    const int lx = x - tx * TILE, lz = z - tz * TILE;
    // An island's cell is the island piece's, its top course the island's
    // (Docs/TerrainGen2.md 18).
    const brick::PartScope part(brick::part_at(x, yp, z));
    // The tile sampled (its live cells, step 2) without the open-air fill a
    // brick's shape never reads, and its kept tops: the packs are no longer
    // kept (Docs/TerrainRegions.md 12.5).
    // Its tops: kept, or packed from this very sample (not a second one).
    const uint64_t ver = tile_version(tx, tz);
    TileSample s;
    t_sample_lite = true;
    sample_tile(g_field, tx, tz, s);
    t_sample_lite = false;
    const std::shared_ptr<const brick::TileTops> tops = brick::packed_tops_sampled(tx, tz, s, ver);

    const int col_top = s.tp[TileSample::idx(lx, lz)];
    const int course = floor_div(col_top, PLATES_PER_CELL) * PLATES_PER_CELL;
    const int8_t *pr = &tops->rect[(size_t)(lx + TILE * lz) * 4];
    Color col = filament_colour(material_filament(g_field.solid_at(x, yp, z)));
    Vector3 lo_m, hi_m;
    if (pr[2] != 0 && yp >= course) {
        // The top course: the whole piece -- the whole BRICK, where the
        // bond's top course laid one across a tile edge.
        const int cx = std::max(0, std::min(TILE - 1, (int)pr[0]));
        const int cz = std::max(0, std::min(TILE - 1, (int)pr[1]));
        col = piece_colour(s, cx, cz, s.mat[TileSample::idx(lx, lz)], false);
        BondView view(s, true);
        top_brick_runs(s, pr, course, view, &runs);
        lo_m = Vector3((float)(tx * TILE + pr[0]) * STUD_M, (float)course * PLATE_M,
                (float)(tz * TILE + pr[1]) * STUD_M);
        hi_m = lo_m + Vector3((float)pr[2] * STUD_M, (float)(col_top - course + 1) * PLATE_M,
                (float)pr[3] * STUD_M);
    } else {
        // A wall, a cave face, the face of a pit: the whole brick of the
        // ground's bond (Docs/TerrainBond.md), the one the wall draws.
        const int c = floor_div(yp, PLATES_PER_CELL);
        BondView view(s, true);
        const BondRect r = view.rect(x, c, z);
        bond_runs(r, runs);
        const int b = r.c * PLATES_PER_CELL;
        lo_m = Vector3((float)r.x * STUD_M, (float)b * PLATE_M, (float)r.z * STUD_M);
        hi_m = lo_m + Vector3((float)r.sx * STUD_M, BRICK_M * (float)r.h, (float)r.sz * STUD_M);
    }
    const Vector3 c = (lo_m + hi_m) * 0.5f;
    const Vector3 size = hi_m - lo_m;
    const float d[9] = { c.x, c.y, c.z, size.x, size.y, size.z, col.r, col.g, col.b };
    for (float v : d) {
        debris.push_back(v);
    }
    out["runs"] = runs;
    out["debris"] = debris;
    return out;
}

namespace {
/// brick::packed_tile's tiles. Most recently used kept; past PACKS_MAX the
/// least used quarter goes. ~10-30 KB a tile.
struct PackStore {
    std::mutex lock;
    struct Entry {
        uint64_t version = 0;
        uint64_t used = 0;
        std::shared_ptr<const brick::TileTops> pack;
        /// The whole pack, for the most recently used tiles only
        /// (PACKS_FULL_MAX): a rebake of an unchanged tile (lava light, sky
        /// light, behind faces) reuses it instead of packing again.
        std::shared_ptr<const brick::TilePack> full;
    };
    std::unordered_map<uint64_t, Entry> tiles;
    uint64_t clock = 0;
    int64_t hits = 0;
    int64_t packs = 0;
};
PackStore g_packs;
/// The mine world keeps ~240 tiles drawn; the rest is the survey's ring and
/// the far edits round them.
constexpr size_t PACKS_MAX = 768;
/// Whole packs kept for this many tiles (~14 KB each, ~3.5 MB): about the
/// drawn near tiles; past it only their tops.
constexpr size_t PACKS_FULL_MAX = 256;
} // namespace

std::shared_ptr<const brick::TilePack> brick::packed_tile(int tx, int tz, TileSample &s) {
    // The version BEFORE sampling: an edit landing after it changes it, and
    // the tops are then not kept.
    const uint64_t ver = tile_version(tx, tz);
    const uint64_t ts = Time::get_singleton()->get_ticks_usec();
    sample_tile(g_field, tx, tz, s);
    t_sample_ms = ms_since(ts);
    return pack_sampled(tx, tz, s, ver, nullptr);
}

/// The pack of tile (tx, tz) from a sample already taken (`ver`: the tile's
/// version read before it was sampled); kept as packed_tile keeps it.
/// `tops_out` gets its tops. The packer reads cells and tops only, so a
/// find's sample (no open-air fill) packs the same.
std::shared_ptr<const brick::TilePack> brick::pack_sampled(int tx, int tz, const TileSample &s, uint64_t ver,
        std::shared_ptr<const TileTops> *tops_out) {
    const uint64_t k = (uint64_t)piece_key(tx, tz);
    {
        std::lock_guard<std::mutex> lk(g_packs.lock);
        auto it = g_packs.tiles.find(k);
        if (it != g_packs.tiles.end() && it->second.version == ver && it->second.full) {
            it->second.used = ++g_packs.clock;
            ++g_packs.hits;
            if (tops_out) {
                *tops_out = it->second.pack;
            }
            return it->second.full;
        }
    }
    // Packed; kept whole for the recent tiles, as TileTops for the rest.
    auto fresh = std::make_shared<TilePack>();
    pack_tile(g_field, s, fresh->pieces, fresh->owner);
    if (brick::bake_part() == 1) {
        // An island piece (Docs/TerrainGen2.md 18): a column with no island
        // over it has nothing in the piece -- its "top" is the window's
        // floor, and a piece there would be a floor in the sky.
        std::vector<int32_t> remap(fresh->pieces.size(), -1);
        std::vector<Piece> kept;
        kept.reserve(fresh->pieces.size());
        for (size_t k = 0; k < fresh->pieces.size(); ++k) {
            if (fresh->pieces[k].top >= s.lo_owned()) {
                remap[k] = (int32_t)kept.size();
                kept.push_back(fresh->pieces[k]);
            }
        }
        if (kept.size() != fresh->pieces.size()) {
            fresh->pieces = std::move(kept);
            for (int32_t &o : fresh->owner) {
                o = o >= 0 ? remap[(size_t)o] : -1;
            }
        }
    }
    fresh->top.resize((size_t)TILE * TILE);
    for (int lz = 0; lz < TILE; ++lz) {
        for (int lx = 0; lx < TILE; ++lx) {
            fresh->top[(size_t)lx + TILE * lz] = s.tp[TileSample::idx(lx, lz)];
        }
    }
    auto tops = std::make_shared<TileTops>();
    tops->top = fresh->top;
    tops->rect.assign((size_t)TILE * TILE * 4, 0);
    for (int i = 0; i < TILE * TILE; ++i) {
        const int32_t o = fresh->owner[(size_t)i];
        if (o < 0) {
            continue;
        }
        const Piece &p = fresh->pieces[(size_t)o];
        int8_t *r = &tops->rect[(size_t)i * 4];
        r[0] = (int8_t)p.brick_x();
        r[1] = (int8_t)p.brick_z();
        r[2] = (int8_t)std::max(1, std::min(127, p.brick_sx()));
        r[3] = (int8_t)std::max(1, std::min(127, p.brick_sz()));
    }
    if (tops_out) {
        *tops_out = tops;
    }
    std::lock_guard<std::mutex> lk(g_packs.lock);
    ++g_packs.packs;
    if (tile_version(tx, tz) == ver) {
        if (g_packs.tiles.size() >= PACKS_MAX && g_packs.tiles.find(k) == g_packs.tiles.end()) {
            std::vector<uint64_t> used;
            used.reserve(g_packs.tiles.size());
            for (const auto &e : g_packs.tiles) {
                used.push_back(e.second.used);
            }
            const size_t q = used.size() / 4;
            std::nth_element(used.begin(), used.begin() + q, used.end());
            const uint64_t cut = used[q];
            for (auto it = g_packs.tiles.begin(); it != g_packs.tiles.end();) {
                it = it->second.used <= cut ? g_packs.tiles.erase(it) : std::next(it);
            }
        }
        g_packs.tiles[k] = PackStore::Entry{ ver, ++g_packs.clock, tops, fresh };
        // Whole packs past PACKS_FULL_MAX: the least used quarter's dropped.
        size_t full = 0;
        for (const auto &e : g_packs.tiles) {
            full += e.second.full ? 1 : 0;
        }
        if (full > PACKS_FULL_MAX) {
            std::vector<uint64_t> used;
            for (const auto &e : g_packs.tiles) {
                if (e.second.full) {
                    used.push_back(e.second.used);
                }
            }
            const size_t q = used.size() / 4;
            std::nth_element(used.begin(), used.begin() + q, used.end());
            const uint64_t cut = used[q];
            for (auto &e : g_packs.tiles) {
                if (e.second.full && e.second.used <= cut) {
                    e.second.full.reset();
                }
            }
        }
    }
    return fresh;
}

std::shared_ptr<const brick::TileTops> brick::packed_tops_kept(int tx, int tz) {
    const uint64_t ver = tile_version(tx, tz);
    std::lock_guard<std::mutex> lk(g_packs.lock);
    auto it = g_packs.tiles.find((uint64_t)piece_key(tx, tz));
    if (it == g_packs.tiles.end() || it->second.version != ver) {
        return nullptr;
    }
    it->second.used = ++g_packs.clock;
    ++g_packs.hits;
    return it->second.pack;
}

std::shared_ptr<const brick::TileTops> brick::packed_tops(int tx, int tz, bool *packed) {
    if (packed) {
        *packed = false;
    }
    {
        const uint64_t ver = tile_version(tx, tz);
        const uint64_t k = (uint64_t)piece_key(tx, tz);
        std::lock_guard<std::mutex> lk(g_packs.lock);
        auto it = g_packs.tiles.find(k);
        if (it != g_packs.tiles.end() && it->second.version == ver) {
            it->second.used = ++g_packs.clock;
            ++g_packs.hits;
            return it->second.pack;
        }
    }
    if (packed) {
        *packed = true;
    }
    TileSample s;
    packed_tile(tx, tz, s);
    const uint64_t k = (uint64_t)piece_key(tx, tz);
    std::lock_guard<std::mutex> lk(g_packs.lock);
    auto it = g_packs.tiles.find(k);
    if (it != g_packs.tiles.end()) {
        return it->second.pack;
    }
    // Edited while packing (not kept): this answer once.
    auto t = std::make_shared<TileTops>();
    t->top.assign((size_t)TILE * TILE, (int16_t)0);
    t->rect.assign((size_t)TILE * TILE * 4, 0);
    for (int lz = 0; lz < TILE; ++lz) {
        for (int lx = 0; lx < TILE; ++lx) {
            t->top[(size_t)lx + TILE * lz] = s.tp[TileSample::idx(lx, lz)];
        }
    }
    return t;
}

/// packed_tops for a tile just sampled (`ver` read before): kept, or packed
/// from `s` -- not sampled a second time.
std::shared_ptr<const brick::TileTops> brick::packed_tops_sampled(int tx, int tz, const TileSample &s, uint64_t ver) {
    {
        std::lock_guard<std::mutex> lk(g_packs.lock);
        auto it = g_packs.tiles.find((uint64_t)piece_key(tx, tz));
        if (it != g_packs.tiles.end() && it->second.version == ver) {
            it->second.used = ++g_packs.clock;
            ++g_packs.hits;
            return it->second.pack;
        }
    }
    std::shared_ptr<const TileTops> tops;
    pack_sampled(tx, tz, s, ver, &tops);
    return tops;
}

static void region_cache_stats(Dictionary &d, bool reset);
static void sec_cache_stats(Dictionary &d, bool reset);
static void sec_boxes_stats(Dictionary &d, bool reset);
Dictionary BrickTerrain::get_tile_pack_stats(bool reset) {
    std::lock_guard<std::mutex> lk(g_packs.lock);
    Dictionary d;
    d["hits"] = g_packs.hits;
    d["packs"] = g_packs.packs;
    d["kept"] = (int64_t)g_packs.tiles.size();
    {
        std::lock_guard<std::mutex> glk(g_gen.lock);
        d["gen_hits"] = g_gen.hits;
        d["gen_made"] = g_gen.made;
        d["gen_kept"] = (int64_t)g_gen.tiles.size();
        if (reset) {
            g_gen.hits = 0;
            g_gen.made = 0;
        }
    }
    light_stats_into(d, reset);
    region_cache_stats(d, reset);
    sec_cache_stats(d, reset);
    sec_boxes_stats(d, reset);
    for (int w = 0; w < 2; ++w) {
        LiveStore &st = w == 0 ? g_live : g_live_sec;
        const String p = String(w == 0 ? "live_" : "live_sec_");
        std::lock_guard<std::mutex> llk(st.lock);
        int64_t bytes = 0;
        for (const auto &e : st.tiles) {
            bytes += e.second.cells.vox ? (int64_t)e.second.cells.vox->size() : 0;
            if (e.second.cells.top) {
                bytes += (int64_t)e.second.cells.top->size() * 2;
            }
        }
        d[p + String("kept")] = (int64_t)st.tiles.size();
        d[p + String("bytes")] = bytes;
        d[p + String("hits")] = st.hits;
        d[p + String("made")] = st.made;
        d[p + String("copies")] = st.copies;
        d[p + String("writes")] = st.writes;
        d[p + String("refused")] = st.refused;
        if (reset) {
            st.hits = st.made = st.copies = st.writes = st.refused = 0;
        }
    }
    {
        std::lock_guard<std::mutex> glk(g_gen_sec.lock);
        d["gen_sec_hits"] = g_gen_sec.hits;
        d["gen_sec_made"] = g_gen_sec.made;
        if (reset) {
            g_gen_sec.hits = 0;
            g_gen_sec.made = 0;
        }
    }
    if (reset) {
        g_packs.hits = 0;
        g_packs.packs = 0;
    }
    return d;
}

static bool sample_section(int tx, int sy, int tz, TileSample &out);

Dictionary BrickTerrain::live_audit(int tx, int tz, int sy) {
    Dictionary d;
    const bool section = sy != INT_MIN;
    LiveStore &st = section ? g_live_sec : g_live;
    const uint64_t k = section ? sec_key(tx, sy, tz) : (uint64_t)tile_key(tx, tz);
    LiveCells live;
    bool kept = false;
    {
        std::lock_guard<std::mutex> lk(st.lock);
        auto it = st.tiles.find(k);
        if (it != st.tiles.end() && it->second.field == field_serial() && it->second.cells.vox) {
            live = it->second.cells;
            kept = true;
        }
    }
    d["kept"] = kept;
    d["cells"] = 0;
    d["differ"] = 0;
    if (!kept) {
        return d;
    }
    // Afresh: the generated cells (kept or from the noise) and the edit table.
    TileSample s;
    t_no_live = true;
    if (section) {
        sample_section(tx, sy, tz, s);
    } else {
        sample_tile(g_field, tx, tz, s);
    }
    t_no_live = false;
    const int y0 = std::max(s.y0, live.gy0), y1 = std::min(s.y0 + s.ysize, live.gy0 + live.gys);
    int64_t cells = 0, differ = 0;
    Array examples;
    const std::vector<uint8_t> &lv = *live.vox;
    for (int lz = -MARGIN; lz < TILE + MARGIN; ++lz) {
        for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
            for (int yp = y0; yp < y1; ++yp) {
                const uint8_t a = lv[(size_t)(lx + MARGIN) + SPAN * ((size_t)(yp - live.gy0) + (size_t)live.gys * (lz + MARGIN))];
                const uint8_t b = s.vox[s.vidx(lx, yp, lz)];
                ++cells;
                if (a != b) {
                    ++differ;
                    if (examples.size() < 4) {
                        examples.push_back(Vector4i(tx * TILE + lx, yp, tz * TILE + lz, a * 256 + b));
                    }
                }
            }
        }
    }
    d["cells"] = cells;
    d["differ"] = differ;
    d["examples"] = examples;
    d["plates"] = Vector2i(y0, y1);
    return d;
}

void brick::top_columns(int tx, int tz, std::vector<TopColumn> &out, bool *was_packed) {
    const std::shared_ptr<const brick::TileTops> packed = brick::packed_tops(tx, tz, was_packed);
    out.assign((size_t)TILE * TILE, TopColumn());
    for (int lz = 0; lz < TILE; ++lz) {
        for (int lx = 0; lx < TILE; ++lx) {
            TopColumn &c = out[(size_t)lx + TILE * lz];
            c.top = packed->top[(size_t)lx + TILE * lz];
            const int8_t *r = &packed->rect[(size_t)(lx + TILE * lz) * 4];
            if (r[2] != 0) {
                c.piece = true;
                c.px = tx * TILE + r[0];   // the whole brick: it may cross the tile edge
                c.pz = tz * TILE + r[1];
                c.psx = r[2];
                c.psz = r[3];
            }
        }
    }
}

Dictionary BrickTerrain::find_bricks(Vector3i lo, Vector3i hi) {
    Dictionary out;
    PackedInt32Array runs;
    const int x0 = std::min(lo.x, hi.x), x1 = std::max(lo.x, hi.x);
    const int z0 = std::min(lo.z, hi.z), z1 = std::max(lo.z, hi.z);
    const int y0 = std::min(lo.y, hi.y), y1 = std::max(lo.y, hi.y);
    // A pickaxe's reach, not a crater: refuse anything huge.
    if ((int64_t)(x1 - x0 + 1) * (z1 - z0 + 1) > 4096 || y1 - y0 > 300) {
        out["runs"] = runs;
        return out;
    }
    // Bond bricks reach past the box and across tiles: each is taken once.
    std::set<int64_t> bond_taken;
    // In an island (Docs/TerrainGen2.md 18): the island piece's bricks.
    const brick::PartScope part(brick::part_at((x0 + x1) / 2, y0, (z0 + z1) / 2));
    for (int tz = floor_div(z0, TILE); tz <= floor_div(z1, TILE); ++tz) {
        for (int tx = floor_div(x0, TILE); tx <= floor_div(x1, TILE); ++tx) {
            TileSample s;
            sample_tile(g_field, tx, tz, s);
            const std::shared_ptr<const brick::TileTops> tops = brick::packed_tops(tx, tz);
            BondView view(s, true);
            const int ax0 = std::max(x0, tx * TILE), ax1 = std::min(x1, tx * TILE + TILE - 1);
            const int az0 = std::max(z0, tz * TILE), az1 = std::min(z1, tz * TILE + TILE - 1);
            for (int z = az0; z <= az1; ++z) {
                for (int x = ax0; x <= ax1; ++x) {
                    const int lx = x - tx * TILE, lz = z - tz * TILE;
                    const int col_top = s.tp[TileSample::idx(lx, lz)];
                    const int course = floor_div(col_top, PLATES_PER_CELL) * PLATES_PER_CELL;
                    const int8_t *pr = &tops->rect[(size_t)(lx + TILE * lz) * 4];
                    int below_hi = y1;
                    if (pr[2] != 0) {
                        below_hi = std::min(y1, course - 1);
                        // The top course in the box: its whole brick, once
                        // (a brick across a tile edge is two tiles' pieces).
                        if (y1 >= course && y0 <= col_top) {
                            const int64_t k = top_brick_runs(s, pr, course, view, nullptr);
                            if (bond_taken.insert(k).second) {
                                top_brick_runs(s, pr, course, view, &runs);
                            }
                        }
                    }
                    // Under it (a wall, a cave face, the face of a pit): the
                    // bond's bricks (Docs/TerrainBond.md), each whole.
                    if (below_hi < y0) {
                        continue;
                    }
                    for (int b = floor_div(y0, PLATES_PER_CELL); b <= floor_div(below_hi, PLATES_PER_CELL); ++b) {
                        const BondRect r = view.rect(x, b, z);
                        if (bond_taken.insert(bond_key(r.x, r.c, r.z)).second) {
                            bond_runs(r, runs);
                        }
                    }
                }
            }
        }
    }
    out["runs"] = runs;
    return out;
}

PackedInt32Array BrickTerrain::runs_gone(const PackedInt32Array &runs) {
    PackedInt32Array out;
    for (int64_t i = 0; i + 3 < runs.size(); i += 4) {
        const int x = runs[i], z = runs[i + 1], hi = runs[i + 3];
        for (int y = runs[i + 2]; y <= hi; y += PLATES_PER_CELL) {
            bool any = false;
            for (int k = y; k < y + PLATES_PER_CELL && k <= hi && !any; ++k) {
                any = g_field.solid_at(x, k, z) != MAT_AIR;
            }
            if (!any) {
                out.push_back((int32_t)(i / 4));
                break;
            }
        }
    }
    return out;
}

Dictionary BrickTerrain::clear_runs(const PackedInt32Array &runs) {
    LiveBatch live_batch;   // live cells published at the end (step 2)
    Dictionary out;
    std::set<std::pair<int, int>> touched;
    int removed = 0;
    Vector3i box_lo(INT_MAX, INT_MAX, INT_MAX), box_hi(INT_MIN, INT_MIN, INT_MIN);
    std::vector<EditCol> cols;
    for (int64_t i = 0; i + 3 < runs.size(); i += 4) {
        const int x = runs[i], z = runs[i + 1], lo = runs[i + 2], hi = runs[i + 3];
        cols.push_back(EditCol{ x, z, lo, hi });
        box_lo = Vector3i(std::min(box_lo.x, x), std::min(box_lo.y, lo), std::min(box_lo.z, z));
        box_hi = Vector3i(std::max(box_hi.x, x), std::max(box_hi.y, hi), std::max(box_hi.z, z));
        for (int y = lo; y <= hi; ++y) {
            const int m = g_field.solid_at(x, y, z);
            if (m == MAT_AIR || m == MAT_BEDROCK) {
                continue;
            }
            set_edit(x, y, z, MAT_AIR);
            ++removed;
        }
        for (int ddz = -1; ddz <= 1; ++ddz) {
            for (int ddx = -1; ddx <= 1; ++ddx) {
                touched.insert({ floor_div(x + ddx * MARGIN, TILE), floor_div(z + ddz * MARGIN, TILE) });
            }
        }
    }
    // The kept light updated; the tiles whose light changed named too
    // (Docs/HandoffEditCells.md step 4).
    if (removed > 0) {
        name_cut_bricks(cols, touched, out);
    }
    light_flush_into(touched, out, box_hi.y);
    PackedInt32Array tiles;
    if (removed > 0) {
        for (const auto &t : touched) {
            tiles.push_back(t.first);
            tiles.push_back(t.second);
        }
    }
    out["tiles"] = tiles;
    out["removed"] = removed;
    if (removed > 0) {
        // The plate cells cleared: the water reads its ground again there
        // (Docs/MineWater.md 4.3).
        out["box_lo"] = box_lo;
        out["box_hi"] = box_hi;
    }
    return out;
}

Dictionary BrickTerrain::break_brick(Vector3 point, Vector3 normal) {
    Dictionary found = find_brick(point, normal);
    Dictionary out = clear_runs(found["runs"]);
    out["debris"] = (int)out["removed"] > 0 ? found["debris"] : Variant(PackedFloat32Array());
    return out;
}

Dictionary BrickTerrain::ray_cell(Vector3 from, Vector3 dir, double max_metres) {
    // Amanatides-Woo over the anisotropic grid: each axis has its own cell
    // size, so the step and the crossing distances are per axis.
    Dictionary out;
    if (dir.length_squared() < 1e-12) {
        return out;
    }
    const Vector3 d = dir.normalized();
    const double size[3] = { STUD_M, PLATE_M, STUD_M };
    const double o[3] = { from.x, from.y, from.z };
    const double v[3] = { d.x, d.y, d.z };
    int cell[3], step[3];
    double t_max[3], t_delta[3];
    for (int a = 0; a < 3; ++a) {
        cell[a] = (int)std::floor(o[a] / size[a]);
        if (v[a] > 0.0) {
            step[a] = 1;
            t_max[a] = (((double)cell[a] + 1.0) * size[a] - o[a]) / v[a];
            t_delta[a] = size[a] / v[a];
        } else if (v[a] < 0.0) {
            step[a] = -1;
            t_max[a] = ((double)cell[a] * size[a] - o[a]) / v[a];
            t_delta[a] = -size[a] / v[a];
        } else {
            step[a] = 0;
            t_max[a] = 1e30;
            t_delta[a] = 1e30;
        }
    }
    int entered = -1;
    double t = 0.0;
    for (int i = 0; i < 4000 && t <= max_metres; ++i) {
        const int m = g_field.solid_at(cell[0], cell[1], cell[2]);
        if (m != MAT_AIR && i > 0) {
            Vector3i n(0, 0, 0);
            if (entered == 0) n.x = -step[0];
            if (entered == 1) n.y = -step[1];
            if (entered == 2) n.z = -step[2];
            out["cell"] = Vector3i(cell[0], cell[1], cell[2]);
            out["normal"] = n;
            out["material"] = m;
            out["position"] = from + d * (real_t)t;
            out["distance"] = t;   // metres along `dir` (step 3: a shot compares it)
            return out;
        }
        int a = 0;
        if (t_max[1] < t_max[a]) a = 1;
        if (t_max[2] < t_max[a]) a = 2;
        t = t_max[a];
        t_max[a] += t_delta[a];
        cell[a] += step[a];
        entered = a;
    }
    return out;
}

int BrickTerrain::material_at(int x, int z) {
    const int yp = surface_plate(x, z);
    const int m = g_field.solid_at(x, yp, z);
    return m == MAT_AIR ? MAT_STONE : m;
}

bool BrickTerrain::is_plate(int x, int z) {
    const int h = height_at(x, z);
    return height_at(x - 1, z) == h && height_at(x + 1, z) == h &&
           height_at(x, z - 1) == h && height_at(x, z + 1) == h;
}

bool BrickTerrain::stud_at(int x, int z) {
    return is_plate(x, z) && material_studded(material_at(x, z));
}

int BrickTerrain::ramp_dir(int x, int z) {
    // Must agree with `sample_tile`, or the query says a cell ramps while the
    // mesher lays a tile there.
    if (!RAMPS_ENABLED) {
        return -1;
    }
    const int h = height_at(x, z);
    const int n[4] = {
        height_at(x - 1, z), height_at(x + 1, z),
        height_at(x, z - 1), height_at(x, z + 1)
    };
    int lower = -1;
    int count = 0;
    for (int k = 0; k < 4; ++k) {
        if (n[k] < h) { ++count; lower = k; }
    }
    return (count == 1 && n[lower] == h - 1) ? lower : -1;
}

int BrickTerrain::material_filament_index(int m) { return brick::material_filament(m); }
bool BrickTerrain::material_takes_studs(int m) { return brick::material_studded(m); }

int64_t BrickTerrain::hash3(int a, int b, int c) { return (int64_t)brick::hash3(a, b, c); }
double BrickTerrain::hashf(int a, int b, int c) { return (double)brick::hashf(a, b, c); }

bool BrickTerrain::cut_before(int u, int row_key, int axis) {
    return brick::cut_before(g_field.seed, u, row_key, axis);
}

PackedInt32Array BrickTerrain::pack_tile(int tx, int tz) {
    TileSample s;
    const std::shared_ptr<const brick::TilePack> packed = brick::packed_tile(tx, tz, s);
    const std::vector<Piece> &pieces = packed->pieces;
    const std::vector<int32_t> &owner = packed->owner;

    PackedInt32Array out;
    out.resize((int)pieces.size() * PIECE_STRIDE);
    int32_t *w = out.ptrw();
    for (size_t i = 0; i < pieces.size(); ++i) {
        const Piece &p = pieces[i];
        const size_t o = i * PIECE_STRIDE;
        w[o + 0] = p.ox;
        w[o + 1] = p.oz;
        w[o + 2] = p.sx;
        w[o + 3] = p.sz;
        w[o + 4] = p.h;
        w[o + 5] = p.mat;
        w[o + 6] = p.kind;
        w[o + 7] = p.ramp;
    }
    return out;
}

// --- tile build ------------------------------------------------------------

namespace {



/// Which axis a unit axis-aligned direction lies on. Used to decide, without
/// either face knowing about the other, which of two faces sharing an edge
/// draws the chamfer facet between them.
static inline int axis_of(const Vector3 &v) {
    const float ax = std::fabs(v.x), ay = std::fabs(v.y), az = std::fabs(v.z);
    if (ax >= ay && ax >= az) {
        return 0;
    }
    return (ay >= az) ? 1 : 2;
}

/// A mesh stream while it is being made: a plain C++ array, a Godot one only
/// when it is handed out (`packed`, or put in a Variant). Godot's own
/// push_back is a call into the engine for every value -- ~40 a face, most of
/// a region's bake (Docs/HandoffEditCells.md 5i).
template <typename T, typename P>
struct Stream {
    std::vector<T> a;
    int size() const { return (int)a.size(); }
    bool is_empty() const { return a.empty(); }
    void push_back(const T &x) { a.push_back(x); }
    void resize(int64_t n) { a.resize((size_t)n); }
    void reserve(size_t n) { a.reserve(n); }
    void clear() { a.clear(); }
    void set(int64_t i, const T &x) { a[(size_t)i] = x; }
    const T *ptr() const { return a.data(); }
    T *ptrw() { return a.data(); }
    const T &operator[](int64_t i) const { return a[(size_t)i]; }
    void append_array(const Stream &o) { a.insert(a.end(), o.a.begin(), o.a.end()); }
    P packed() const {
        P p;
        p.resize((int64_t)a.size());
        if (!a.empty()) {
            memcpy(p.ptrw(), a.data(), a.size() * sizeof(T));
        }
        return p;
    }
    operator Variant() const { return Variant(packed()); }
    void take(const P &p) { a.assign(p.ptr(), p.ptr() + p.size()); }
    bool operator==(const Stream &o) const { return a == o.a; }
    bool operator!=(const Stream &o) const { return !(a == o.a); }
};

struct MeshBuf {
    Stream<Vector3, PackedVector3Array> verts;
    Stream<Vector3, PackedVector3Array> normals;
    Stream<Color, PackedColorArray> colours;
    Stream<Vector2, PackedVector2Array> uvs;
    Stream<Vector2, PackedVector2Array> uv2s;
    Stream<int32_t, PackedInt32Array> indices;
    /// ARRAY_CUSTOM0, RGBA8: which terrain MATERIAL this surface is.
    ///
    /// Spec section 2 wants wood-fill, metal-fill, TPU and the rest to look
    /// different, and "different" is a surface response — roughness,
    /// specular, rim — not a colour. The colour is already in COLOR.rgb and
    /// carries no such information: two filaments can be the same grey and
    /// behave nothing alike.
    ///
    /// One byte a vertex, in the red channel, indexing a surface table in
    /// the shader (§18.3). The other three channels are spare — the print
    /// material proper (PLA, wood-fill, TPU) goes in one of them when the
    /// generator has an opinion about it.
    Stream<uint8_t, PackedByteArray> custom0;
    /// What `quad`/`tri` stamp into custom0 for the vertices they emit.
    uint8_t material = 0;
    /// custom0.b: BOXED_FACE on a flat face with a brick of the overlay over
    /// it (Docs/BrickOverlay.md: the shader sinks it under the brick's box
    /// near the eye); 255 was the deleted geometry chamfer's facet
    /// (the top's print paths stop at the edge instead of running down it).
    uint8_t facet = 0;

    void reserve(size_t nv, size_t ni) {
        verts.reserve(nv);
        normals.reserve(nv);
        colours.reserve(nv);
        uvs.reserve(nv);
        uv2s.reserve(nv);
        custom0.reserve(nv * 4);
        indices.reserve(ni);
    }

    void push_custom(int n) {
        for (int i = 0; i < n; ++i) {
            custom0.push_back(material);
            custom0.push_back(0);
            custom0.push_back(facet);
            custom0.push_back(255);
        }
    }

    void raw_quad(const Vector3 &n, const Color &c, const Vector2 &face,
            const Vector3 &a, const Vector3 &b, const Vector3 &d, const Vector3 &e,
            const Vector2 &ua, const Vector2 &ub, const Vector2 &ud, const Vector2 &ue) {
        const int base = verts.size();
        verts.push_back(a); verts.push_back(b); verts.push_back(d); verts.push_back(e);
        push_custom(4);
        for (int i = 0; i < 4; ++i) {
            normals.push_back(n);
            colours.push_back(c);
            uv2s.push_back(face);
        }
        uvs.push_back(ua); uvs.push_back(ub); uvs.push_back(ud); uvs.push_back(ue);
        indices.push_back(base); indices.push_back(base + 1); indices.push_back(base + 2);
        indices.push_back(base); indices.push_back(base + 2); indices.push_back(base + 3);
    }

    /// A quad with a normal PER VERTEX, so the GPU interpolates across it.
    /// Everything else in this buffer is a flat face of a brick and wants
    /// one normal for four corners; curved ground is the one thing that
    /// does not, and it is the only reason this exists.
    void quad_soft(const Color &c, const Vector2 &face,
            const Vector3 v[4], const Vector3 nrm[4], const Vector2 uv[4]) {
        const int base = verts.size();
        push_custom(4);
        for (int i = 0; i < 4; ++i) {
            verts.push_back(v[i]);
            normals.push_back(nrm[i]);
            colours.push_back(c);
            uv2s.push_back(face);
            uvs.push_back(uv[i]);
        }
        indices.push_back(base); indices.push_back(base + 1); indices.push_back(base + 2);
        indices.push_back(base); indices.push_back(base + 2); indices.push_back(base + 3);
    }

    /// A triangle whose winding is CORRECTED to face `n`, rather than
    /// trusted. Four hand-derived winding errors in this system is enough:
    /// the corner fans below have eight sign cases and deriving them by hand
    /// is how the last three happened.
    void tri_facing(const Vector3 &n, const Color &c, const Vector2 &face,
            const Vector3 &a, const Vector3 &b, const Vector3 &d,
            const Vector2 &ua, const Vector2 &ub, const Vector2 &ud) {
        if ((b - a).cross(d - a).dot(n) > 0.0f) {
            tri(n, c, face, a, d, b, ua, ud, ub);
        } else {
            tri(n, c, face, a, b, d, ua, ub, ud);
        }
    }

    void tri(const Vector3 &n, const Color &c, const Vector2 &face,
            const Vector3 &a, const Vector3 &b, const Vector3 &d,
            const Vector2 &ua, const Vector2 &ub, const Vector2 &ud) {
        const int base = verts.size();
        verts.push_back(a); verts.push_back(b); verts.push_back(d);
        push_custom(3);
        for (int i = 0; i < 3; ++i) {
            normals.push_back(n);
            colours.push_back(c);
            uv2s.push_back(face);
        }
        uvs.push_back(ua); uvs.push_back(ub); uvs.push_back(ud);
        indices.push_back(base); indices.push_back(base + 1); indices.push_back(base + 2);
    }

    /// A face quad. `convex`, `square` and `cut_corner` were the old
    /// geometry chamfer's (deleted 2026-11-24); kept in the signature so the
    /// callers' edge flags still compile, ignored.
    void quad(const Vector3 &n, const Color &c, const Vector2 &face,
            const Vector3 &a, const Vector3 &b, const Vector3 &d, const Vector3 &e,
            const Vector2 &ua, const Vector2 &ub, const Vector2 &ud, const Vector2 &ue,
            uint8_t convex = 0, uint8_t square = 0, uint8_t cut_corner = 0) {
        (void)convex;
        (void)square;
        (void)cut_corner;
        raw_quad(n, c, face, a, b, d, e, ua, ub, ud, ue);
    }
};

/// How far a brick is pulled back from its neighbour, per side. Two of these
/// meet as a 16 mm groove, which is the visible join between bricks.
constexpr float BRICK_GAP = 0.008f;

/// How far the backing sits below the surface. The groove between two bricks
/// shows this, so it is the groove's depth.
constexpr float BACKING_DROP = 0.030f;

/// A piece, as a brick standing on a backing.
///
/// This replaces six rounds of chamfered-FACE geometry, and the reason is
/// structural rather than a preference. A face chamfer needs every facet to
/// agree with the facet on the other side of the edge -- and the other side
/// might belong to the packer, to the greedy mask, or to nothing at all,
/// because the volume behind the surface is not meshed. Three systems, no
/// shared knowledge, and an agreement required at every edge. Each round
/// found a real bug in one of those contracts and the next round found the
/// next one.
///
/// Here NOTHING agrees with anything:
///
///   * the brick is a CLOSED box with every edge convex against air. It is
///     `PieceMeshes.chamfered_box` in C++, the one piece of chamfer geometry
///     that has never produced an artefact -- it is what the debris uses.
///   * it is pulled back by BRICK_GAP on any side with a neighbour, so the
///     join between two bricks is a real physical gap, not a negotiated V.
///   * behind it sits a BACKING quad. Every gap, and every mistake in the
///     gap, shows backing rather than daylight.
///
/// The property that matters: a wrong inset is now a cosmetic gap width. It
/// can no longer be a hole.
///
/// A side where the ground DROPS AWAY is not pulled back -- there is no
/// neighbouring brick to leave a gap against, and the brick's own face is
/// the cliff.
void piece_brick(MeshBuf &m, const Color &col, float x0, float y0, float z0,
        float x1, float y1, float z1) {
    const Vector2 fxz(x1 - x0, z1 - z0);
    const Vector2 fxy(x1 - x0, y1 - y0);
    const Vector2 fzy(z1 - z0, y1 - y0);
    const uint8_t ALL = 0xF;

    m.quad(Vector3(0, 1, 0), col, fxz,
        Vector3(x0, y1, z0), Vector3(x1, y1, z0), Vector3(x1, y1, z1), Vector3(x0, y1, z1),
        Vector2(0, 0), Vector2(fxz.x, 0), fxz, Vector2(0, fxz.y), ALL);
    m.quad(Vector3(0, -1, 0), col, fxz,
        Vector3(x0, y0, z0), Vector3(x0, y0, z1), Vector3(x1, y0, z1), Vector3(x1, y0, z0),
        Vector2(0, 0), Vector2(fxz.x, 0), fxz, Vector2(0, fxz.y), ALL);
    m.quad(Vector3(-1, 0, 0), col, fzy,
        Vector3(x0, y0, z1), Vector3(x0, y0, z0), Vector3(x0, y1, z0), Vector3(x0, y1, z1),
        Vector2(0, 0), Vector2(fzy.x, 0), fzy, Vector2(0, fzy.y), ALL);
    m.quad(Vector3(1, 0, 0), col, fzy,
        Vector3(x1, y0, z0), Vector3(x1, y0, z1), Vector3(x1, y1, z1), Vector3(x1, y1, z0),
        Vector2(0, 0), Vector2(fzy.x, 0), fzy, Vector2(0, fzy.y), ALL);
    m.quad(Vector3(0, 0, -1), col, fxy,
        Vector3(x0, y0, z0), Vector3(x1, y0, z0), Vector3(x1, y1, z0), Vector3(x0, y1, z0),
        Vector2(0, 0), Vector2(fxy.x, 0), fxy, Vector2(0, fxy.y), ALL);
    m.quad(Vector3(0, 0, 1), col, fxy,
        Vector3(x1, y0, z1), Vector3(x0, y0, z1), Vector3(x0, y1, z1), Vector3(x1, y1, z1),
        Vector2(0, 0), Vector2(fxy.x, 0), fxy, Vector2(0, fxy.y), ALL);
}

/// COLOR.a carries "this piece takes studs" to the shader, which is what lets
/// the painted stud tier know where to draw with no second texture. A piece
/// never spans the plate/non-plate boundary -- the packer forces a cut there --
/// so one flag a piece is exact rather than an approximation.
Color piece_colour(const TileSample &s, int ox, int oz, int mat, bool studded) {
    const int painted = s.col[TileSample::idx(ox, oz)];
    const Color c = brick::green_patch(filament_colour(painted != 0xFF ? painted : material_filament(mat)),
            g_field.seed, s.tx * TILE + ox, s.tz * TILE + oz);
    const float t = piece_tint(g_field.seed, s.tx * TILE + ox, s.tz * TILE + oz);
    return Color(c.r * t, c.g * t, c.b * t, studded ? 1.0f : 0.0f);
}

/// THE BRICK OVERLAY (Docs/BrickOverlay.md): every brick a bake draws a face
/// of, for real bevelled instances laid over the flat ground near the camera.
/// Keyed by the brick's corner and course; its plates the union of what the
/// faces found solid. Set by build_tile / build_section for their own call
/// (thread-local: bakes run on workers side by side).
/// CUSTOM0.b of a flat face an overlay brick covers (MeshBuf::facet).
constexpr uint8_t BOXED_FACE = 64;
/// How far such a face sinks near the eye (terrain.gdshader OVERLAY_RECESS).
constexpr float OVERLAY_RECESS_M = 0.013f;
/// CUSTOM0.b of a BEHIND face (Docs/BrickOverlay.md 6b): a face of the solid
/// behind the overlay's bricks -- the brick under a top brick, a wall's next
/// course in -- drawn now, inside the ground, so a shot brick's hole shows
/// real bricks the frame it is hit. The shader keeps it only within the
/// overlay's reach (and sunk like a boxed face); past it, it is collapsed.
constexpr uint8_t BEHIND_FACE = 96;
/// Set by build_tile / build_section for their behind pass: the cells of
/// every exposed brick (the sample's vox layout, 1 = part of a brick open
/// air touches). mask_faces then draws only faces of other solid cells
/// that touch one; sky_light_pass reads a behind vertex's light from the
/// far side of the brick in front of it.
static thread_local const std::vector<uint8_t> *t_behind = nullptr;
/// The bond view mask_faces takes for the behind pass (the main pass's).
static thread_local bool t_behind_tops = false;
/// The plates the behind pass looks at: the exposed bricks' and one past.
static thread_local int t_behind_lo = 0, t_behind_hi = 0;

struct OutBrick {
    int x0, z0, x1, z1;   ///< studs, absolute, [x0, x1)
    int p0, p1;           ///< plates, [p0, p1)
    uint8_t mat;
    Color col;
    bool studded;         ///< its top drew studs (any face noting it so)
    /// What of each face the bake drew (face f: +x -x +y -y +z -z): one
    /// bit a cell, in the face's own axes -- x faces (u z studs, v y
    /// plates), y faces (u x, v z studs), z faces (u x studs, v y plates) --
    /// bit (u - u base) + 8 (v - v base), u from the brick's corner, v from
    /// its z corner (y faces) or OutBrick::v_base (plates). Cells past 8 are
    /// not kept. 0: none drawn (a surface piece's side the packer draws),
    /// the face is taken whole.
    uint64_t drawn[6];
    /// The plate the plate faces' v counts from: two under the key's course.
    int v_base;
    /// Sky light (levels 0..15) at each face's 4 corners (corner c: bit 0
    /// the face's u max, bit 1 its v max), read as the flat mesh reads a
    /// vertex's -- half a cell out along the face's normal -- at the corners
    /// of what of the face is drawn: a brick through a wall has a face in
    /// the room and one outside, and corners of the whole brick lit the
    /// room's face with the outside's light. Block light (lava) a face.
    /// sky_light_pass fills them; with no sky light, the open air's 15.
    uint8_t sky[6][4];
    uint8_t blk[6];
};
/// A bake's bricks by key: found by hash while they are noted (a tall tile
/// notes thousands of faces; a std::map's walk was ~2 ms of its bake), read
/// in the key's order, as the map gave them (Docs/HandoffEditCells.md 5i).
struct BrickMap {
    typedef std::array<int, 3> Key;
    typedef std::pair<Key, OutBrick> Item;
    std::vector<Item> v;
    std::vector<int32_t> slot;   // 1 + index into v; 0 empty; a power of two
    mutable std::vector<int32_t> order;
    static size_t hash(const Key &k) {
        uint64_t h = (uint64_t)(uint32_t)k[0] * 0x9E3779B97F4A7C15ULL;
        h ^= (uint64_t)(uint32_t)k[1] * 0xC2B2AE3D27D4EB4FULL;
        h ^= (uint64_t)(uint32_t)k[2] * 0x165667B19E3779F9ULL;
        return (size_t)(h ^ (h >> 29));
    }
    size_t size() const { return v.size(); }
    OutBrick *find(const Key &k) {
        if (slot.empty()) {
            return nullptr;
        }
        for (size_t i = hash(k) & (slot.size() - 1);; i = (i + 1) & (slot.size() - 1)) {
            if (slot[i] == 0) {
                return nullptr;
            }
            Item &it = v[(size_t)slot[i] - 1];
            if (it.first == k) {
                return &it.second;
            }
        }
    }
    void put(size_t at) {
        size_t i = hash(v[at].first) & (slot.size() - 1);
        while (slot[i] != 0) {
            i = (i + 1) & (slot.size() - 1);
        }
        slot[i] = (int32_t)at + 1;
    }
    /// A key not in it yet.
    void add(const Key &k, const OutBrick &b) {
        v.emplace_back(k, b);
        order.clear();
        if (v.size() * 2 > slot.size()) {
            slot.assign(std::max<size_t>(slot.size() * 2, 1024), 0);
            for (size_t i = 0; i < v.size(); ++i) {
                put(i);
            }
        } else {
            put(v.size() - 1);
        }
    }
    /// The places in `v` in key order.
    const std::vector<int32_t> &sorted() const {
        if (order.size() != v.size()) {
            order.resize(v.size());
            for (size_t i = 0; i < v.size(); ++i) {
                order[i] = (int32_t)i;
            }
            std::sort(order.begin(), order.end(), [&](int32_t a, int32_t b) {
                return v[(size_t)a].first < v[(size_t)b].first;
            });
        }
        return order;
    }
};
static thread_local BrickMap *t_bricks = nullptr;
/// A region bake's notes (Docs/HandoffEditCells.md 5a): note_brick and
/// note_face as called, replayed into the tile's map in region order, so a
/// kept region's notes join a fresh one's exactly as a full bake's would.
struct NoteRec {
    int8_t kind;          ///< 0 note_brick, 1 note_face
    uint8_t mat;
    bool studded;
    int a[9];
    Color col;
};
static thread_local std::vector<NoteRec> *t_note_log = nullptr;

/// `course`: the brick's bottom course, its key (INT_MIN: p0's). A tall
/// brick's columns may start on different plates (partly solid cells), so
/// a bond brick is keyed by its own course, not by a column's lowest plate.
static void note_brick(int x0, int z0, int sx, int sz, int p0, int p1, int mat, const Color &col,
        bool studded, int course = INT_MIN) {
    if (t_bricks == nullptr || sx <= 0 || sz <= 0 || p1 <= p0 || material_is_glass(mat)) {
        return;
    }
    if (t_note_log != nullptr) {
        t_note_log->push_back(NoteRec{ 0, (uint8_t)mat, studded, { x0, z0, sx, sz, p0, p1, course, 0, 0 }, col });
        return;
    }
    const std::array<int, 3> k{ x0, z0, course != INT_MIN ? course : floor_div(p0, PLATES_PER_CELL) };
    OutBrick *had = t_bricks->find(k);
    if (had == nullptr) {
        OutBrick b{ x0, z0, x0 + sx, z0 + sz, p0, p1, (uint8_t)mat, col, studded, {}, 0, {}, {} };
        b.v_base = floor_div(p0, PLATES_PER_CELL) * PLATES_PER_CELL - 2;
        for (int f = 0; f < 6; ++f) {
            b.drawn[f] = 0;
            b.blk[f] = 0;
            for (int c = 0; c < 4; ++c) {
                b.sky[f][c] = 15;
            }
        }
        t_bricks->add(k, b);
    } else {
        had->p0 = std::min(had->p0, p0);
        had->p1 = std::max(had->p1, p1);
        had->studded = had->studded || studded;
    }
}

/// The face `f` of the brick at corner x0 z0, course of plate p0 (as
/// note_brick keyed it) drew [u0, u1) x [v0, v1) in that face's axes.
static void note_face(int x0, int z0, int p0, int f, int u0, int v0, int u1, int v1, int course = INT_MIN) {
    if (t_bricks == nullptr) {
        return;
    }
    if (t_note_log != nullptr) {
        t_note_log->push_back(NoteRec{ 1, 0, false, { x0, z0, p0, f, u0, v0, u1, v1, course }, Color() });
        return;
    }
    OutBrick *had = t_bricks->find(BrickMap::Key{ x0, z0, course != INT_MIN ? course : floor_div(p0, PLATES_PER_CELL) });
    if (had == nullptr) {
        return;
    }
    OutBrick &b = *had;
    const int ax = f / 2;
    const int ub = ax == 0 ? b.z0 : b.x0;
    const int vb = ax == 1 ? b.z0 : b.v_base;
    for (int v = std::max(v0, vb); v < std::min(v1, vb + 8); ++v) {
        for (int u = std::max(u0, ub); u < std::min(u1, ub + 8); ++u) {
            b.drawn[f] |= 1ULL << ((u - ub) + 8 * (v - vb));
        }
    }
}

/// A face's index: +x 0, -x 1, +y 2, -y 3, +z 4, -z 5.
static inline int face_index(int dx, int dy, int dz) {
    return dx > 0 ? 0 : dx < 0 ? 1 : dy > 0 ? 2 : dy < 0 ? 3 : dz > 0 ? 4 : 5;
}

/// The noted bricks as floats, 17 a brick: min corner, max corner (metres,
/// absolute), material, colour r g b, 1 if its top drew studs (else 0), then
/// its light as whole numbers of 24 bits, 4 bits a level: sky words 0-3
/// (face f's corner c is level 4 f + c, six to a word, the first at bit 0),
/// the block word (face f at bit 4 f), and the drawn word: how much of face
/// f this bake drew (cells, at most 15; 0 none) -- a brick
/// across a tile edge is in two tiles' lists, each lit from what that tile
/// drew of it, and overlay_pick takes each face from the one that drew more.
/// OutBrick::sky for the order.
static PackedFloat32Array bricks_floats(const BrickMap &m) {
    PackedFloat32Array out;
    out.resize((int64_t)m.size() * 17);
    float *w = out.ptrw();
    for (int32_t at : m.sorted()) {
        const OutBrick &b = m.v[(size_t)at].second;
        *w++ = (float)b.x0 * STUD_M;
        *w++ = (float)b.p0 * PLATE_M;
        *w++ = (float)b.z0 * STUD_M;
        *w++ = (float)b.x1 * STUD_M;
        *w++ = (float)b.p1 * PLATE_M;
        *w++ = (float)b.z1 * STUD_M;
        *w++ = (float)b.mat;
        *w++ = b.col.r;
        *w++ = b.col.g;
        *w++ = b.col.b;
        *w++ = b.studded ? 1.0f : 0.0f;
        int words[4] = { 0, 0, 0, 0 };
        int blk = 0;
        for (int f = 0; f < 6; ++f) {
            for (int c = 0; c < 4; ++c) {
                const int n = f * 4 + c;
                words[n / 6] |= (int)std::min<uint8_t>(b.sky[f][c], 15) << (4 * (n % 6));
            }
            blk |= (int)std::min<uint8_t>(b.blk[f], 15) << (4 * f);
        }
        for (int q = 0; q < 4; ++q) {
            *w++ = (float)words[q];
        }
        *w++ = (float)blk;
        int drawn = 0;
        for (int f = 0; f < 6; ++f) {
            int cells = 0;
            for (uint64_t m = b.drawn[f]; m != 0; m &= m - 1) {
                ++cells;
            }
            drawn |= std::min(cells, 15) << (4 * f);
        }
        *w++ = (float)drawn;
    }
    return out;
}

/// Every exposed face of the volumetric mask, greedy-merged, EXCEPT the top
/// faces the surface packer has already drawn.
///
/// This replaces the old height-comparison skirts, and it had to: a
/// heightfield could draw a terrace face by comparing two numbers, but a cave
/// roof, an overhang underside and the wall of a fresh crater are not
/// expressible that way at all. Walking the mask is the only thing that sees
/// them.
///
/// Greedy per direction, the standard voxel pass: sweep each slice, grow a
/// rectangle right while the face is exposed and the material matches, then
/// grow it down while the whole row matches. A flat terrace face comes out as
/// one quad, which is what the hand-written merge used to do and now happens
/// for all six directions instead of four.
/// WINDING, once, because getting it wrong is silent.
///
/// A face whose outward normal is N must be wound so that
/// (b - a) x (c - a) points along -N. That is not a convention anyone can
/// derive from first principles -- it is read off the one face that was
/// already known to render, the packer's top quad -- and every quad emitted
/// anywhere in this file has to obey it. `_check_winding` in the probe now
/// asserts it for every triangle of a tile.
void push_stud(PackedFloat32Array &buf, float px, float py, float pz, const Color &c, int mat = MAT_AIR);

void mask_faces(MeshBuf &m, const TileSample &s, const std::vector<int32_t> &owner,
        const std::vector<Piece> &pieces, uint32_t seed, PackedFloat32Array &studs, int &stud_count);

/// The plates of a sample where solid can meet open air: one under its
/// lowest open cell (the sky over it counts) to its highest solid one + 1.
/// Most of a sample is rock under that or air over it.
static void face_band(const TileSample &s, int &lo, int &hi) {
    int lo_open = INT_MAX, hi_solid = INT_MIN;
    const int ytop = s.y0 + s.ysize;
    for (int lz = -MARGIN; lz < TILE + MARGIN; ++lz) {
        for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
            for (int yp = s.y0; yp < ytop && yp < lo_open; ++yp) {
                if (s.open[(size_t)s.vidx(lx, yp, lz)] != 0) {
                    lo_open = yp;
                    break;
                }
            }
            for (int yp = ytop - 1; yp >= s.y0 && yp > hi_solid; --yp) {
                if (s.vox[(size_t)s.vidx(lx, yp, lz)] != MAT_AIR) {
                    hi_solid = yp;
                    break;
                }
            }
        }
    }
    lo_open = std::min(lo_open, ytop);
    lo = lo_open - 1;
    hi = hi_solid + 1;
}

/// EACH COLUMN'S BAND (Docs/HandoffEditCells.md 5): where a column's cells
/// can meet open air -- its lowest open plate (the sky over the sample
/// counts) and its highest solid one -- for every column of the sample
/// (TileSample::idx). A face is a solid cell beside open air: one under the
/// column's own lowest open cell, or beside a neighbour's open cell, at most
/// its highest solid one. The tile-wide face band is the loosest of these;
/// in a crater most columns' bands are far narrower than it.
struct ColBands {
    std::vector<int16_t> lo_open, hi_solid;
    void make(const TileSample &s) {
        lo_open.assign((size_t)SPAN * SPAN, 0);
        hi_solid.assign((size_t)SPAN * SPAN, 0);
        const int ytop = s.y0 + s.ysize;
        // A plate's row of columns at a time, as the cells lie in memory.
        for (int lz = -MARGIN; lz < TILE + MARGIN; ++lz) {
            int16_t *lo = &lo_open[(size_t)TileSample::idx(-MARGIN, lz)];
            int16_t *hi = &hi_solid[(size_t)TileSample::idx(-MARGIN, lz)];
            for (int i = 0; i < SPAN; ++i) {
                lo[i] = (int16_t)ytop;
                hi[i] = (int16_t)(s.y0 - 1);
            }
            int left = SPAN;
            for (int yp = s.y0; yp < ytop && left > 0; ++yp) {
                const uint8_t *row = &s.open[(size_t)s.vidx(-MARGIN, yp, lz)];
                for (int i = 0; i < SPAN; ++i) {
                    if (row[i] != 0 && lo[i] == ytop) {
                        lo[i] = (int16_t)yp;
                        --left;
                    }
                }
            }
            left = SPAN;
            for (int yp = ytop - 1; yp >= s.y0 && left > 0; --yp) {
                const uint8_t *row = &s.vox[(size_t)s.vidx(-MARGIN, yp, lz)];
                for (int i = 0; i < SPAN; ++i) {
                    if (row[i] != MAT_AIR && hi[i] == s.y0 - 1) {
                        hi[i] = (int16_t)yp;
                        --left;
                    }
                }
            }
        }
    }
    /// The plates of column (lx, lz) where a solid cell can have open air
    /// beside it, [lo, hi]; its four neighbours must be in the sample.
    void face_range(int lx, int lz, int &lo, int &hi) const {
        const int i = TileSample::idx(lx, lz);
        lo = std::min({ lo_open[(size_t)i] - 1, (int)lo_open[(size_t)i - 1], (int)lo_open[(size_t)i + 1],
                (int)lo_open[(size_t)i - SPAN], (int)lo_open[(size_t)i + SPAN] });
        hi = hi_solid[(size_t)i];
    }
};
/// Set by build_tile / build_section for their call: the sample's bands.
static thread_local const ColBands *t_cols = nullptr;
/// Set by build_tile for its call (5a): one bond view and rect memo for
/// every pass and region of the bake.
static thread_local BondView *t_view = nullptr;
static thread_local std::vector<BondRect> *t_rect_memo = nullptr;
/// ...and what each memoised brick read past the sample (its memo index ->
/// columns, as t_edge_reads notes them): a region that takes a brick from
/// the memo notes its reads as if it had made it.
using RectReads = std::unordered_map<size_t, std::vector<std::array<int, 4>>>;
static thread_local RectReads *t_rect_reads = nullptr;
/// ...and each sample column's behind cells, lowest and highest.
static thread_local const std::vector<int16_t> *t_bcol_lo = nullptr, *t_bcol_hi = nullptr;

/// Every cell of every brick open air touches (a face of it drawn: the
/// overlay's bricks), in the sample's vox layout. A brick is its bond
/// rectangle (the `tops` view, as the main pass draws it) and the solid
/// plates of its course.
/// exposed_brick_cells for sample rows lz0..lz1-1 (the cells they mark may lie
/// in other rows: a brick's rect), into `out` (sized and cleared by the
/// caller), widening ylo_out / yhi_out. The cells marked are the union of
/// every exposed cell's brick, whatever the order: rows split over threads
/// and ORed give the same cells (Docs/HandoffEditCells.md 5d).
static void exposed_brick_rows(const TileSample &s, BondView &view, const ColBands *cols,
        int scan_lo, int scan_hi, std::vector<uint8_t> &out, int lz0, int lz1, int &ylo_out, int &yhi_out) {
    const int gx0 = s.tx * TILE, gz0 = s.tz * TILE;
    const int ylo = s.y0, yhi = s.y0 + s.ysize;
    for (int lz = lz0; lz < lz1; ++lz) {
        for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
            // This column's cells beside open air (the sample's edge columns
            // read the band past them as the sky, as open_air does).
            int clo = scan_lo, chi = scan_hi - 1;
            if (lx > -MARGIN && lz > -MARGIN && lx < TILE + MARGIN - 1 && lz < TILE + MARGIN - 1) {
                int a = 0, b = 0;
                cols->face_range(lx, lz, a, b);
                clo = std::max(clo, a);
                chi = std::min(chi, b);
            }
            for (int yp = clo; yp <= chi; ++yp) {
                const size_t i = (size_t)s.vidx(lx, yp, lz);
                if (out[i] != 0 || s.vox[i] == MAT_AIR) {
                    continue;
                }
                // Deep in the rock (all six neighbours solid, read straight
                // from vox) most cells are: no open air beside them.
                if (lx > -MARGIN && lz > -MARGIN && lx < TILE + MARGIN - 1 && lz < TILE + MARGIN - 1
                        && yp > ylo && yp < yhi - 1) {
                    const size_t sy = (size_t)SPAN, sz = (size_t)SPAN * (size_t)s.ysize;
                    if (s.vox[i - 1] != MAT_AIR && s.vox[i + 1] != MAT_AIR && s.vox[i - sy] != MAT_AIR
                            && s.vox[i + sy] != MAT_AIR && s.vox[i - sz] != MAT_AIR && s.vox[i + sz] != MAT_AIR) {
                        continue;
                    }
                }
                if (!(s.open_air(lx - 1, yp, lz) || s.open_air(lx + 1, yp, lz)
                            || s.open_air(lx, yp - 1, lz) || s.open_air(lx, yp + 1, lz)
                            || s.open_air(lx, yp, lz - 1) || s.open_air(lx, yp, lz + 1))) {
                    continue;
                }
                const int c = floor_div(yp, PLATES_PER_CELL);
                const BondRect r = view.rect(gx0 + lx, c, gz0 + lz);
                for (int z = r.z; z < r.z + r.sz; ++z) {
                    for (int x = r.x; x < r.x + r.sx; ++x) {
                        const int bx = x - gx0, bz = z - gz0;
                        if (bx < -MARGIN || bz < -MARGIN || bx >= TILE + MARGIN || bz >= TILE + MARGIN) {
                            continue;
                        }
                        for (int q = r.c * PLATES_PER_CELL; q < (r.c + r.h) * PLATES_PER_CELL; ++q) {
                            if (s.in_y(q) && s.solid(bx, q, bz)) {
                                out[(size_t)s.vidx(bx, q, bz)] = 1;
                                ylo_out = std::min(ylo_out, q);
                                yhi_out = std::max(yhi_out, q);
                            }
                        }
                    }
                }
            }
        }
    }
}
/// The plates exposed_brick_rows scans (the band where solid meets open air).
static void exposed_scan_band(const TileSample &s, int &scan_lo, int &scan_hi) {
    int band_lo = 0, band_hi = 0;
    face_band(s, band_lo, band_hi);
    scan_lo = std::max(s.y0, band_lo);
    scan_hi = std::min(s.y0 + s.ysize, band_hi);
}
static void exposed_brick_cells(const TileSample &s, bool tops, std::vector<uint8_t> &out,
        int &ylo_out, int &yhi_out) {
    out.assign(s.vox.size(), 0);
    ylo_out = INT_MAX;
    yhi_out = INT_MIN;
    std::unique_ptr<BondView> own_view;
    if (t_view == nullptr || t_view->tops != tops || &t_view->s != &s) {
        own_view = std::make_unique<BondView>(s, tops);
    }
    BondView &view = own_view ? *own_view : *t_view;
    int scan_lo = 0, scan_hi = 0;
    exposed_scan_band(s, scan_lo, scan_hi);
    ColBands own_cols;
    const ColBands *cols = t_cols;
    if (cols == nullptr) {
        own_cols.make(s);
        cols = &own_cols;
    }
    exposed_brick_rows(s, view, cols, scan_lo, scan_hi, out, -MARGIN, TILE + MARGIN, ylo_out, yhi_out);
}

/// Every vertex whose CUSTOM0 byte `byte` is `value` (and its triangles)
/// moved out of `m` into mesh arrays of its own. Empty: none.
static Array mesh_arrays(const MeshBuf &b) {
    Array mesh;
    mesh.resize(Mesh::ARRAY_MAX);
    mesh[Mesh::ARRAY_VERTEX] = b.verts;
    mesh[Mesh::ARRAY_NORMAL] = b.normals;
    mesh[Mesh::ARRAY_COLOR] = b.colours;
    mesh[Mesh::ARRAY_TEX_UV] = b.uvs;
    mesh[Mesh::ARRAY_TEX_UV2] = b.uv2s;
    mesh[Mesh::ARRAY_INDEX] = b.indices;
    mesh[Mesh::ARRAY_CUSTOM0] = b.custom0;
    return mesh;
}
/// split_faces into a MeshBuf (empty: none moved).
static void split_faces_buf(MeshBuf &m, int byte, uint8_t value, MeshBuf &out);
static Array split_faces(MeshBuf &m, int byte, uint8_t value) {
    MeshBuf b;
    split_faces_buf(m, byte, value, b);
    return b.verts.is_empty() ? Array() : mesh_arrays(b);
}
static void split_faces_buf(MeshBuf &m, int byte, uint8_t value, MeshBuf &out) {
    const int nv = m.verts.size();
    const uint8_t *cu = m.custom0.ptr();
    std::vector<uint8_t> which((size_t)nv, 0);
    bool any = false;
    for (int i = 0; i < nv; ++i) {
        which[(size_t)i] = cu[(size_t)i * 4 + byte] == value ? 1 : 0;
        any = any || which[(size_t)i] != 0;
    }
    if (!any) {
        return;
    }
    MeshBuf part[2];
    std::vector<int32_t> map((size_t)nv, -1);
    const Vector3 *v = m.verts.ptr();
    const Vector3 *nr = m.normals.ptr();
    const Color *co = m.colours.ptr();
    const Vector2 *uv = m.uvs.ptr();
    const Vector2 *uv2 = m.uv2s.ptr();
    for (int i = 0; i < nv; ++i) {
        MeshBuf &d = part[which[(size_t)i]];
        map[(size_t)i] = d.verts.size();
        d.verts.push_back(v[i]);
        d.normals.push_back(nr[i]);
        d.colours.push_back(co[i]);
        d.uvs.push_back(uv[i]);
        d.uv2s.push_back(uv2[i]);
        for (int k = 0; k < 4; ++k) {
            d.custom0.push_back(cu[(size_t)i * 4 + k]);
        }
    }
    const int ni = m.indices.size();
    const int32_t *ix = m.indices.ptr();
    for (int t = 0; t < ni; ++t) {
        part[which[(size_t)ix[t]]].indices.push_back(map[(size_t)ix[t]]);
    }
    m.verts = part[0].verts;
    m.normals = part[0].normals;
    m.colours = part[0].colours;
    m.uvs = part[0].uvs;
    m.uv2s = part[0].uv2s;
    m.indices = part[0].indices;
    m.custom0 = part[0].custom0;
    out = part[1];
}

/// Every BEHIND_FACE triangle moved out of `m` into mesh arrays of its own
/// (build_tile's "behind_mesh"): drawn by a node of its own with a short
/// visibility range, so a far tile's are not processed at all. Empty: none.
static Array split_behind(MeshBuf &m) {
    return split_faces(m, 2, BEHIND_FACE);
}

/// Every GLASS face (material byte MAT_GLASS, stamped by the near mesher)
/// moved out of `m` (build_tile's "glass_mesh", Docs/TerrainBuildings.md 5b):
/// the terrain is one opaque pass, so TerrainTile draws these with a
/// blended material of their own. Before split_behind: a glass face never
/// lands in the behind mesh. Empty: none.
static Array split_glass(MeshBuf &m) {
    return split_faces(m, 0, (uint8_t)MAT_GLASS);
}

/// B1 (Docs/TerrainVisibility.md 3): how far under its column's top a surface
/// tile's face is underground (BrickTerrain.set_under_split); 0: no split.
static std::atomic<float> g_under_m{ 0.0f };

/// THE UNDERGROUND PART OF A SURFACE TILE (Docs/TerrainVisibility.md B1):
/// every triangle of the joined mesh `m` whose open side is more than
/// g_under_m under its column's top, moved into `out` ("under_mesh"), drawn
/// by a node of its own that casts no sun shadow and is culled by its own
/// box. What stays is the skin: the top, anything within g_under_m of it,
/// and whatever is open to the sky (a shaft's column top is its floor, so
/// its walls are over it).
///
/// A column's top is the highest flat up-facing triangle over it (in `m` or
/// `glass`; a fitted slope's rise over the column below it is not its top).
/// A face whose open side is past the tile's edge, or over a column with no
/// flat top (curved ground), stays in the skin: when unsure, it casts.
///
/// GEOMETRY ONLY (positions, normals, indices; never the light), so
/// relight_tile splits a relit tile's joined mesh the same way and its
/// attribute streams fit the nodes drawn. Vertices keep `m`'s order in each
/// part; one both parts use is in both.
static void split_under(MeshBuf &m, const MeshBuf &glass, MeshBuf &out) {
    const float depth = g_under_m.load(std::memory_order_relaxed);
    const int ni = m.indices.size();
    const int nv = m.verts.size();
    if (depth <= 0.0f || ni < 3 || m.normals.size() != nv) {
        return;
    }
    std::vector<float> top((size_t)TILE * TILE, -1e30f);
    auto col = [](float x) -> int { return (int)std::floor(x / STUD_M); };
    auto face_n = [](const Vector3 *nr, const int32_t *ix, int t) -> Vector3 {
        return nr[ix[t]] + nr[ix[t + 1]] + nr[ix[t + 2]];
    };
    const MeshBuf *bufs[2] = { &m, &glass };
    for (const MeshBuf *b : bufs) {
        if (b->normals.size() != b->verts.size()) {
            continue;
        }
        const Vector3 *v = b->verts.ptr();
        const Vector3 *nr = b->normals.ptr();
        const int32_t *ix = b->indices.ptr();
        const int n = b->indices.size();
        for (int t = 0; t + 2 < n; t += 3) {
            const Vector3 fn = face_n(nr, ix, t);
            if (fn.y < 0.99f * fn.length()) {
                continue;   // not a flat top (a fitted slope's rise is not the column's)
            }
            const Vector3 &a = v[ix[t]], &bb = v[ix[t + 1]], &c = v[ix[t + 2]];
            const float hy = std::max(a.y, std::max(bb.y, c.y));
            // Inside its columns: a face's edges sit up to ~14 mm off the
            // stud lines (inset bricks), a millimetre over was the next column.
            const float e = 0.1f * STUD_M;
            int x0 = col(std::min(a.x, std::min(bb.x, c.x)) + e);
            int x1 = col(std::max(a.x, std::max(bb.x, c.x)) - e);
            int z0 = col(std::min(a.z, std::min(bb.z, c.z)) + e);
            int z1 = col(std::max(a.z, std::max(bb.z, c.z)) - e);
            x1 = std::max(x1, x0);
            z1 = std::max(z1, z0);
            x0 = std::max(x0, 0);
            z0 = std::max(z0, 0);
            x1 = std::min(x1, TILE - 1);
            z1 = std::min(z1, TILE - 1);
            for (int z = z0; z <= z1; ++z) {
                for (int x = x0; x <= x1; ++x) {
                    float &tp = top[(size_t)z * TILE + x];
                    tp = std::max(tp, hy);
                }
            }
        }
    }
    // Each triangle's part: 1 underground.
    const Vector3 *v = m.verts.ptr();
    const Vector3 *nr = m.normals.ptr();
    const int32_t *ix = m.indices.ptr();
    const int nt = ni / 3;
    std::vector<uint8_t> part_t((size_t)nt, 0);
    std::vector<uint8_t> used((size_t)nv, 0);   // bit 0 skin, bit 1 underground
    bool any = false;
    for (int k = 0; k < nt; ++k) {
        const int t = k * 3;
        Vector3 fn = face_n(nr, ix, t);
        const float len = fn.length();
        uint8_t p = 0;
        if (len > 1e-6f) {
            fn /= len;
            const Vector3 &a = v[ix[t]], &bb = v[ix[t + 1]], &c = v[ix[t + 2]];
            // A point just off the face on its open side: that air's column.
            const Vector3 o = (a + bb + c) / 3.0f + fn * (0.5f * PLATE_M);
            const int cx = col(o.x), cz = col(o.z);
            if (cx >= 0 && cx < TILE && cz >= 0 && cz < TILE) {
                const float tp = top[(size_t)cz * TILE + cx];
                const float hy = std::max(a.y, std::max(bb.y, c.y));
                if (tp > -1e29f && hy < tp - depth) {
                    p = 1;
                    any = true;
                }
            }
        }
        part_t[(size_t)k] = p;
        for (int j = 0; j < 3; ++j) {
            used[(size_t)ix[t + j]] |= (uint8_t)(1u << p);
        }
    }
    if (!any) {
        return;
    }
    MeshBuf part[2];
    std::vector<int32_t> map[2] = { std::vector<int32_t>((size_t)nv, -1), std::vector<int32_t>((size_t)nv, -1) };
    const Vector3 *mn = m.normals.ptr();
    const Color *co = m.colours.ptr();
    const Vector2 *uv = m.uvs.ptr();
    const Vector2 *uv2 = m.uv2s.ptr();
    const uint8_t *cu = m.custom0.ptr();
    const bool has_co = m.colours.size() == nv, has_uv = m.uvs.size() == nv;
    const bool has_uv2 = m.uv2s.size() == nv, has_cu = m.custom0.size() == nv * 4;
    for (int i = 0; i < nv; ++i) {
        const uint8_t u = used[(size_t)i] != 0 ? used[(size_t)i] : 1;   // unused: the skin's
        for (int p = 0; p < 2; ++p) {
            if ((u & (1u << p)) == 0) {
                continue;
            }
            MeshBuf &d = part[p];
            map[p][(size_t)i] = d.verts.size();
            d.verts.push_back(v[i]);
            d.normals.push_back(mn[i]);
            if (has_co) {
                d.colours.push_back(co[i]);
            }
            if (has_uv) {
                d.uvs.push_back(uv[i]);
            }
            if (has_uv2) {
                d.uv2s.push_back(uv2[i]);
            }
            if (has_cu) {
                for (int k = 0; k < 4; ++k) {
                    d.custom0.push_back(cu[(size_t)i * 4 + k]);
                }
            }
        }
    }
    for (int k = 0; k < nt; ++k) {
        const int p = part_t[(size_t)k];
        for (int j = 0; j < 3; ++j) {
            part[p].indices.push_back(map[p][(size_t)ix[k * 3 + j]]);
        }
    }
    m = part[0];
    out = part[1];
}

/// The behind pass (BEHIND_FACE): into `m`, after the main pass; `cells`
/// stays set (t_behind) for sky_light_pass, which the caller clears.
static thread_local double t_behind_cells_ms = 0.0, t_behind_mask_ms = 0.0;
static void behind_mask(MeshBuf &m, const TileSample &s, bool tops, std::vector<uint8_t> &cells,
        int ylo, int yhi);
static void behind_faces(MeshBuf &m, const TileSample &s, bool tops, std::vector<uint8_t> &cells) {
    const uint64_t t0 = Time::get_singleton()->get_ticks_usec();
    int ylo = 0, yhi = 0;
    exposed_brick_cells(s, tops, cells, ylo, yhi);
    t_behind_cells_ms = (double)(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
    behind_mask(m, s, tops, cells, ylo, yhi);
}
/// The behind pass's faces of `cells` (exposed_brick_cells' plates ylo..yhi)
/// in t_rgn's region; `cells` stays set (t_behind) for sky_light_pass.
static void behind_mask(MeshBuf &m, const TileSample &s, bool tops, std::vector<uint8_t> &cells,
        int ylo, int yhi) {
    const uint64_t t1 = Time::get_singleton()->get_ticks_usec();
    const std::vector<int32_t> owner((size_t)TILE * TILE, -1);
    const std::vector<Piece> pieces;
    PackedFloat32Array no_studs;
    int no_count = 0;
    auto *bricks = t_bricks;
    t_bricks = nullptr;   // nothing here is an overlay brick's face
    if (ylo > yhi) {
        t_behind_mask_ms = 0.0;
        return;
    }
    t_behind = &cells;
    t_behind_tops = tops;
    t_behind_lo = ylo - 1;
    t_behind_hi = yhi + 2;
    mask_faces(m, s, owner, pieces, g_field.seed, no_studs, no_count);
    t_bricks = bricks;
    t_behind_mask_ms = (double)(Time::get_singleton()->get_ticks_usec() - t1) / 1000.0;
}

static thread_local double t_mf_a = 0.0, t_mf_b = 0.0;   // each pass's two halves (stage_ms)
/// The cells a mask_faces call draws (Docs/HandoffEditCells.md 5a): columns
/// [x0, x1) x [z0, z1) of the tile, and only courses of `parity` (0 even, 1
/// odd; -1 every course). The whole tile by default.
struct RegionRect {
    int x0 = 0, z0 = 0, x1 = TILE, z1 = TILE;
    int parity = -1;
    /// Step 7's height bands (deep sections): only cells of plates [y0, y1)
    /// (whole courses). Every plate by default.
    int y0 = INT_MIN, y1 = INT_MAX;
    /// A tall tile's (5i): its surface things alone, or its faces alone (a
    /// band of them). ALL: both, a tile that is not cut by height.
    enum : uint8_t { ALL = 0, SURFACE = 1, FACES = 2 };
    uint8_t what = ALL;
    bool same(const RegionRect &o) const {
        return x0 == o.x0 && z0 == o.z0 && x1 == o.x1 && z1 == o.z1 && parity == o.parity && y0 == o.y0
                && y1 == o.y1 && what == o.what;
    }
};
static thread_local RegionRect t_rgn;
void mask_faces(MeshBuf &m, const TileSample &s, const std::vector<int32_t> &owner,
        const std::vector<Piece> &pieces, uint32_t seed, PackedFloat32Array &studs, int &stud_count) {
    static const int DIRS[6][3] = {
        { -1, 0, 0 }, { 1, 0, 0 }, { 0, -1, 0 }, { 0, 1, 0 }, { 0, 0, -1 }, { 0, 0, 1 }
    };

    // The plates this sample draws (a guard plate past a deep-tier boundary
    // is sampled for its faces but drawn by its owner).
    const int y0 = s.lo_owned();
    const int y1 = s.hi_owned();
    // THE PLATES WORTH SCANNING (Docs/MineWorld.md 21, item 4). A face is
    // where solid meets open air, and most of a sample is rock under every
    // open cell or sky over every solid one: scanning all of it in six
    // directions was 3.7 ms of a 7 ms bake. From one under the lowest open
    // cell to the highest solid one; the behind pass, where its exposed
    // bricks are. y0/y1 stay the sample's own plates (the edge tests below).
    int sy0 = y0, sy1 = y1;
    if (t_behind != nullptr) {
        sy0 = std::max(y0, t_behind_lo);
        sy1 = std::min(y1, t_behind_hi);
    } else {
        int lo = 0, hi = 0;
        face_band(s, lo, hi);
        sy0 = std::max(y0, lo);
        sy1 = std::min(y1, hi);
    }
    if (sy1 < sy0) {
        sy1 = sy0;
    }
    std::vector<uint8_t> face_buf;
    std::vector<int64_t> key_buf;

    // EACH COLUMN'S PLATES WORTH LOOKING AT (ColBands): a face is a solid
    // cell beside open air (the behind pass: beside an exposed brick's cell),
    // so outside [rlo, rhi] of its column there is none. Most of a crater
    // tile's band is rock under one column and sky over the next.
    std::vector<int16_t> rlo((size_t)TILE * TILE), rhi((size_t)TILE * TILE);
    if (t_behind == nullptr) {
        ColBands own_cols;
        const ColBands *cols = t_cols;
        if (cols == nullptr) {
            own_cols.make(s);
            cols = &own_cols;
        }
        for (int lz = t_rgn.z0; lz < t_rgn.z1; ++lz) {
            for (int lx = t_rgn.x0; lx < t_rgn.x1; ++lx) {
                int a = 0, b = 0;
                cols->face_range(lx, lz, a, b);
                rlo[(size_t)lx + TILE * lz] = (int16_t)std::max(a, (int)INT16_MIN);
                rhi[(size_t)lx + TILE * lz] = (int16_t)std::min(b, (int)INT16_MAX);
            }
        }
    } else {
        // Each column's behind cells, lowest and highest: the bake's when it
        // made them (t_bcol), else made here.
        std::vector<int16_t> own_lo, own_hi;
        if (t_bcol_lo == nullptr) {
            own_lo.assign((size_t)SPAN * SPAN, INT16_MAX);
            own_hi.assign((size_t)SPAN * SPAN, INT16_MIN);
            const int ytop = s.y0 + s.ysize;
            for (int lz = -MARGIN; lz < TILE + MARGIN; ++lz) {
                for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
                    const int ci = TileSample::idx(lx, lz);
                    for (int yp = std::max(s.y0, t_behind_lo - 1); yp < std::min(ytop, t_behind_hi + 1); ++yp) {
                        if ((*t_behind)[(size_t)s.vidx(lx, yp, lz)] != 0) {
                            own_lo[(size_t)ci] = (int16_t)std::min<int>(own_lo[(size_t)ci], yp);
                            own_hi[(size_t)ci] = (int16_t)std::max<int>(own_hi[(size_t)ci], yp);
                        }
                    }
                }
            }
        }
        const std::vector<int16_t> &blo = t_bcol_lo != nullptr ? *t_bcol_lo : own_lo;
        const std::vector<int16_t> &bhi = t_bcol_hi != nullptr ? *t_bcol_hi : own_hi;
        for (int lz = t_rgn.z0; lz < t_rgn.z1; ++lz) {
            for (int lx = t_rgn.x0; lx < t_rgn.x1; ++lx) {
                const int i = TileSample::idx(lx, lz);
                int a = blo[(size_t)i] == INT16_MAX ? INT_MAX : blo[(size_t)i] - 1;
                int b = bhi[(size_t)i] == INT16_MIN ? INT_MIN : bhi[(size_t)i] + 1;
                const int nb[4] = { i - 1, i + 1, i - SPAN, i + SPAN };
                for (int k = 0; k < 4; ++k) {
                    a = std::min<int>(a, blo[(size_t)nb[k]]);
                    b = std::max<int>(b, bhi[(size_t)nb[k]]);
                }
                rlo[(size_t)lx + TILE * lz] = (int16_t)std::clamp(a, (int)INT16_MIN, (int)INT16_MAX);
                rhi[(size_t)lx + TILE * lz] = (int16_t)std::clamp(b, (int)INT16_MIN, (int)INT16_MAX);
            }
        }
    }
    // The slices need span only the plates of this region's columns.
    {
        int a = INT_MAX, b = INT_MIN;
        for (int lz = t_rgn.z0; lz < t_rgn.z1; ++lz) {
            for (int lx = t_rgn.x0; lx < t_rgn.x1; ++lx) {
                a = std::min<int>(a, rlo[(size_t)lx + TILE * lz]);
                b = std::max<int>(b, rhi[(size_t)lx + TILE * lz]);
            }
        }
        sy0 = std::max(sy0, a);
        sy1 = std::min(sy1, b + 1);
        // ...and only its height band's (step 7).
        sy0 = std::max(sy0, t_rgn.y0);
        sy1 = std::min(sy1, t_rgn.y1);
        if (sy1 < sy0) {
            sy1 = sy0;
        }
    }

    // THE BOND (Docs/TerrainBond.md): a face is merged only within one
    // brick, so the seams drawn on a wall, a cave roof or a cave floor are
    // the edges of the bricks a shot or a pickaxe takes and the collapse
    // holds. They used to come from a random cut lattice that nothing else
    // knew about. Memoised per cell and course (a cell's three plates and up
    // to six faces ask the same).
    // One view and memo a bake (t_view, 5a): every region's passes ask the
    // same bricks; a view is the same answer however much it has memoised.
    std::unique_ptr<BondView> own_view;
    std::vector<BondRect> own_memo;
    const bool tops_here = t_behind != nullptr ? t_behind_tops : !pieces.empty();
    if (t_view == nullptr || t_view->tops != tops_here || &t_view->s != &s) {
        own_view = std::make_unique<BondView>(s, tops_here);
        own_memo.assign((size_t)TILE * TILE * own_view->c_n, BondRect{ 0, 0, 0, 0 });
    }
    BondView &view = own_view ? *own_view : *t_view;
    std::vector<BondRect> &rect_memo = own_view ? own_memo : *t_rect_memo;
    RectReads own_reads;
    RectReads &rect_reads = (own_view || t_rect_reads == nullptr) ? own_reads : *t_rect_reads;
    auto brick_rect = [&](int lx, int yp, int lz) -> BondRect {
        const int c = floor_div(yp, PLATES_PER_CELL);
        const int x = s.tx * TILE + lx, z = s.tz * TILE + lz;
        const bool memoed = lx >= 0 && lz >= 0 && lx < TILE && lz < TILE
                && c >= view.c_lo && c < view.c_lo + view.c_n;
        const size_t i = memoed
                ? (size_t)lx + TILE * ((size_t)lz + TILE * (size_t)(c - view.c_lo)) : 0;
        if (memoed && rect_memo[i].sx != 0) {
            if (t_edge_reads != nullptr) {
                auto it = rect_reads.find(i);
                if (it != rect_reads.end()) {
                    for (const auto &q : it->second) {
                        edge_read(q[0], q[1], q[2], q[3]);
                    }
                }
            }
            return rect_memo[i];
        }
        // Its reads past the sample, kept with it (and noted for the region
        // baking now, if one is).
        EdgeReads *outer = t_edge_reads;
        EdgeReads mine;
        t_edge_reads = &mine;
        const BondRect r = view.rect(x, c, z);
        t_edge_reads = outer;
        if (memoed) {
            rect_memo[i] = r;
        }
        if (!mine.empty()) {
            std::vector<std::array<int, 4>> list;
            list.reserve(mine.size());
            for (const auto &kv : mine) {
                const int qx = (int)(kv.first >> 32), qz = (int)(int32_t)(uint32_t)(kv.first & 0xFFFFFFFF);
                list.push_back({ qx, qz, kv.second.first, kv.second.second });
                if (outer != nullptr) {
                    edge_read(qx, qz, kv.second.first, kv.second.second);
                }
            }
            if (memoed) {
                rect_reads[i] = std::move(list);
            }
        }
        return r;
    };
    auto brick_key = [&](int lx, int yp, int lz) -> int64_t {
        // The brick's BOTTOM course: a tall brick's faces are one brick's,
        // no seam drawn between its courses.
        const BondRect r = brick_rect(lx, yp, lz);
        return bond_key(r.x, r.c, r.z);
    };

    // A cell's colour comes from its own material, jittered by the piece that
    // owns its column where there is one, so a crater wall and the ground
    // above it read as the same rock rather than as two materials.
    auto cell_colour = [&](int lx, int yp, int lz) {
        const int mat = s.voxel(lx, yp, lz);
        const bool inside = lx >= -MARGIN && lz >= -MARGIN && lx < TILE + MARGIN && lz < TILE + MARGIN;
        const int painted = inside ? s.col[TileSample::idx(lx, lz)] : 0xFF;
        const Color c = brick::green_patch(filament_colour(painted != 0xFF ? painted : material_filament(mat)),
                seed, s.tx * TILE + lx, s.tz * TILE + lz);
        const float t = piece_tint(seed, s.tx * TILE + lx, s.tz * TILE + lz);
        return Color(c.r * t, c.g * t, c.b * t, 0.0f);
    };

    // Is this face the one the ramp's tilted quad already covers?
    //
    // ONLY the low side. The first version skipped every lateral face of the
    // wedge's brick, on the reasoning that a ramp has exactly one lower
    // neighbour so its other three sides face solid rock. That is true of the
    // GENERATED surface, where every column's top is brick-aligned -- and
    // false the moment anything is carved, because `ramp_dir` compares brick
    // heights (`h`) while the real surface is a plate (`tp`). Two columns can
    // share a brick and not share a top, and then the perpendicular face IS
    // exposed and skipping it punches the hole that showed up beside every
    // ramp.
    auto ramp_covers = [&](int lx, int yp, int lz, int dx, int dz) {
        if (lx < -MARGIN || lz < -MARGIN || lx >= TILE + MARGIN || lz >= TILE + MARGIN) {
            return false;
        }
        const int i = TileSample::idx(lx, lz);
        const uint8_t r = s.ramp[i];
        if (r == 255) {
            return false;
        }
        const int t = s.tp[i];
        if (yp > t || yp <= t - PLATES_PER_CELL) {
            return false;
        }
        // 0 = -X, 1 = +X, 2 = -Z, 3 = +Z
        const int rdx = (r == 0) ? -1 : ((r == 1) ? 1 : 0);
        const int rdz = (r == 2) ? -1 : ((r == 3) ? 1 : 0);
        return dx == rdx && dz == rdz;
    };

    // Is this cell inside the brick a solid piece occupies?
    auto in_piece_solid = [&](int lx, int yp, int lz) {
        if (lx < 0 || lz < 0 || lx >= TILE || lz >= TILE) {
            return false;
        }
        const int32_t o = owner[(size_t)lx + TILE * lz];
        if (o < 0 || pieces[o].kind == PIECE_RAMP) {
            return false;
        }
        const int t = pieces[o].top;
        // A steep slope reaches below its own brick, to the ground in front
        // of it, and draws every face of that column itself.
        const int depth = pieces[o].kind == PIECE_SLOPE
                ? std::max<int>(pieces[o].fall, PLATES_PER_CELL) : PLATES_PER_CELL;
        return yp <= t && yp > t - depth;
    };

    // Is this +Y face already drawn by a packed surface piece?
    auto top_is_packed = [&](int lx, int yp, int lz) {
        if (lx < 0 || lz < 0 || lx >= TILE || lz >= TILE) {
            return false;
        }
        const int32_t o = owner[(size_t)lx + TILE * lz];
        if (o < 0) {
            return false;
        }
        // The packer draws the top of the column's topmost solid PLATE.
        // Comparing against the brick top instead left the real top face
        // undrawn AND a packed quad floating above it.
        return yp == pieces[o].top;
    };

    // WHICH SIDES A PIECE DRAWS ITSELF (build_tile): a plain brick or tile only
    // where the ground beside it DROPS (its lo_* edges), an overlay's brick
    // none, a slope every face of its column. Everything else of a piece's
    // brick that air can see -- a side against a cave or an overhang under a
    // higher column, an overlay brick's sides, its underside -- is drawn here,
    // keyed by the piece. Skipping every face inside a piece left those
    // see-through (terrain_audit_probe, Docs/MineWorld.md 20).
    // Worked out for a piece when a face asks (a region meets few pieces).
    std::vector<uint8_t> sides_memo(pieces.size(), 0xFF);
    auto sides_drawn_of = [&](size_t i) -> uint8_t {
        if (sides_memo[i] != 0xFF) {
            return sides_memo[i];
        }
        const Piece &p = pieces[i];
        if (p.kind == PIECE_SLOPE) {
            return sides_memo[i] = 0xF;
        }
        if (p.kind == PIECE_RAMP || p.overlay != 0) {
            return sides_memo[i] = 0;
        }
        uint8_t f = 0;
        for (int k = 0; k < p.sx; ++k) {
            if (s.tp[TileSample::idx(p.ox + k, p.oz - 1)] < p.top) f |= 4u;
            if (s.tp[TileSample::idx(p.ox + k, p.oz + p.sz)] < p.top) f |= 8u;
        }
        for (int k = 0; k < p.sz; ++k) {
            if (s.tp[TileSample::idx(p.ox - 1, p.oz + k)] < p.top) f |= 1u;
            if (s.tp[TileSample::idx(p.ox + p.sx, p.oz + k)] < p.top) f |= 2u;
        }
        return sides_memo[i] = f;
    };
    auto side_bit = [](int dx, int dz) -> uint8_t {
        return dx < 0 ? 1u : (dx > 0 ? 2u : (dz < 0 ? 4u : 8u));
    };
    // A face keyed by a piece (bit 63) is part of that piece's brick: its
    // rectangle, absolute studs.
    auto piece_rect = [&](int64_t key) -> BondRect {
        const Piece &p = pieces[(size_t)(key & 0x7FFFFFFF)];
        return BondRect{ s.tx * TILE + p.brick_x(), s.tz * TILE + p.brick_z(),
            p.brick_sx(), p.brick_sz() };
    };

    for (int d = 0; d < 6; ++d) {
        const int dx = DIRS[d][0], dy = DIRS[d][1], dz = DIRS[d][2];

        // u and v are the two axes of the slice; w is the slice normal.
        // Sizes are in CELLS; the metre conversion happens at emit.
        const bool along_y = (dy != 0);
        const int u_count = along_y ? TILE : (dx != 0 ? TILE : TILE);
        (void)u_count;

        // Iterate slices along the normal axis.
        const RegionRect R = t_rgn;
        const int w_lo = (dx != 0) ? R.x0 : ((dy != 0) ? sy0 : R.z0);
        const int w_hi = (dx != 0) ? R.x1 : ((dy != 0) ? sy1 : R.z1);

        for (int w = w_lo; w < w_hi; ++w) {
            if (dy != 0 && R.parity >= 0 && (floor_div(w, PLATES_PER_CELL) & 1) != R.parity) {
                continue;   // another region's course
            }
            // Mask of this slice: material where a face is exposed, 0 where not.
            const int su = (dx != 0) ? (R.z1 - R.z0) : (R.x1 - R.x0);
            const int sv = (dy != 0) ? (R.z1 - R.z0) : (sy1 - sy0);
            // One buffer for every slice of every direction. Allocating per
            // slice was six directions times ~85 slices of churn a tile.
            face_buf.assign((size_t)su * sv, 0);
            key_buf.resize((size_t)su * sv);
            std::vector<uint8_t> &face = face_buf;
            std::vector<int64_t> &fkey = key_buf;
            const uint64_t pa0 = Time::get_singleton()->get_ticks_usec();

            for (int v = 0; v < sv; ++v) {
                for (int u = 0; u < su; ++u) {
                    int lx, yp, lz;
                    if (dx != 0) {        // slice at x = w, u along z, v along y
                        lx = w; lz = R.z0 + u; yp = sy0 + v;
                    } else if (dy != 0) { // slice at y = w, u along x, v along z
                        lx = R.x0 + u; lz = R.z0 + v; yp = w;
                    } else {              // slice at z = w, u along x, v along y
                        lx = R.x0 + u; lz = w; yp = sy0 + v;
                    }
                    if (dy == 0 && R.parity >= 0 && (floor_div(yp, PLATES_PER_CELL) & 1) != R.parity) {
                        continue;
                    }
                    {
                        const size_t ci = (size_t)lx + TILE * (size_t)lz;
                        if (yp < rlo[ci] || yp > rhi[ci]) {
                            continue;
                        }
                    }
                    if (!s.solid(lx, yp, lz)) {
                        continue;
                    }
                    if (t_behind != nullptr) {
                        // BEHIND: a face of a cell that is not an exposed
                        // brick's, toward one that is. Keyed by both bricks,
                        // so a quad faces one brick in front (its light).
                        const int nx = lx + dx, ny = yp + dy, nz = lz + dz;
                        if (!s.in_y(ny) || (*t_behind)[(size_t)s.vidx(lx, yp, lz)] != 0
                                || (*t_behind)[(size_t)s.vidx(nx, ny, nz)] == 0) {
                            continue;
                        }
                        face[(size_t)u + su * v] = (uint8_t)s.voxel(lx, yp, lz);
                        // By regions (5a): keyed by its own brick only. The
                        // brick in front may be another region's, and a key
                        // reading it would make this region read that brick's
                        // cells; a quad may then face two bricks in front.
                        fkey[(size_t)u + su * v] = R.parity >= 0 ? (brick_key(lx, yp, lz) & INT64_MAX)
                                : ((brick_key(lx, yp, lz)
                                  ^ (brick_key(nx, ny, nz) * (int64_t)0x9E3779B97F4A7C1LL)) & INT64_MAX);
                        continue;
                    }
                    if (s.solid(lx + dx, yp + dy, lz + dz)) {
                        continue;   // interior face, never drawn
                    }
                    if (!s.open_air(lx + dx, yp + dy, lz + dz)) {
                        continue;   // faces a sealed pocket; nobody can be there
                    }
                    if (dy > 0 && top_is_packed(lx, yp, lz)) {
                        continue;   // the surface packer owns this one
                    }
                    // A CURVED column's top and sides are the curve's
                    // (Terrain.md 18.8). Its exposed faces only ever face
                    // lower ground, and between two curves the shared
                    // corners already close it, while against lower brick
                    // the curve draws its own skirt. Drawn here as well,
                    // the voxel staircase under every curve stood through
                    // it -- the curve runs through the middle of each step,
                    // so the top half of every step's wall and its top
                    // showed: the ledges and "smooth tiles everywhere" on
                    // curved hills, since 18.5.
                    if (dy >= 0 && g_smooth_terrain && lx >= 0 && lz >= 0
                            && lx < TILE && lz < TILE
                            && s.smooth[TileSample::idx(lx, lz)]) {
                        continue;
                    }
                    if (in_piece_solid(lx, yp, lz)) {
                        // A piece draws its own top and, where the ground
                        // beside it drops, its own sides, so the seams on them
                        // are the same brick as its top (sides_drawn above).
                        // Every OTHER face of its brick is drawn here, keyed by
                        // the piece (bit 63, which no bond_key sets) so it
                        // outlines that brick too: its UNDERSIDE over open air
                        // -- a built roof or a carved slab one course thick was
                        // see-through from below (MineWorld.md 18) -- and a side
                        // the piece does not draw.
                        const int32_t o = owner[(size_t)lx + TILE * lz];
                        if (dy == 0 && (sides_drawn_of((size_t)o) & side_bit(dx, dz)) != 0) {
                            continue;
                        }
                        if (dy >= 0 && pieces[(size_t)o].kind == PIECE_SLOPE) {
                            continue;
                        }
                        face[(size_t)u + su * v] = (uint8_t)s.voxel(lx, yp, lz);
                        fkey[(size_t)u + su * v] = INT64_MIN | (int64_t)o;
                        continue;
                    }
                    if (dy == 0 && ramp_covers(lx, yp, lz, dx, dz)) {
                        // The wedge replaces the flat wall on its low side --
                        // that rectangle standing exactly where the slope is
                        // was the square behind every angled piece.
                        continue;
                    }
                    face[(size_t)u + su * v] = (uint8_t)s.voxel(lx, yp, lz);
                    fkey[(size_t)u + su * v] = brick_key(lx, yp, lz);
                }
            }

            const uint64_t pa1 = Time::get_singleton()->get_ticks_usec();
            t_mf_a += (double)(pa1 - pa0) / 1000.0;
            // Greedy rectangles over the slice.
            for (int v = 0; v < sv; ++v) {
                for (int u = 0; u < su;) {
                    const uint8_t mat = face[(size_t)u + su * v];
                    if (mat == 0) {
                        ++u;
                        continue;
                    }
                    // --- keep the merge brick-sized ------------------
                    //
                    // An unbounded greedy merge turned a three-metre cliff
                    // into ONE quad, and since UV2 carries the quad's size
                    // the seam shader drew one brick outline around the whole
                    // wall. So a merged face is one brick's: the same bond
                    // key all along it (a key is a brick of one course, so a
                    // wall reads as courses, and its joints are staggered by
                    // the bond itself, Docs/TerrainBond.md).
                    const int64_t key = fkey[(size_t)u + su * v];

                    int wdt = 1;
                    while (u + wdt < su && wdt < MAX_LEN
                            && face[(size_t)(u + wdt) + su * v] == mat
                            && fkey[(size_t)(u + wdt) + su * v] == key) {
                        ++wdt;
                    }
                    int hgt = 1;
                    while (v + hgt < sv) {
                        bool ok = true;
                        for (int k = 0; k < wdt; ++k) {
                            if (face[(size_t)(u + k) + su * (v + hgt)] != mat
                                    || fkey[(size_t)(u + k) + su * (v + hgt)] != key) {
                                ok = false;
                                break;
                            }
                        }
                        if (!ok) {
                            break;
                        }
                        ++hgt;
                    }
                    for (int b = 0; b < hgt; ++b) {
                        for (int a = 0; a < wdt; ++a) {
                            face[(size_t)(u + a) + su * (v + b)] = 0;
                        }
                    }

                    // Back to world space.
                    int lx, yp, lz;
                    if (dx != 0) {
                        lx = w; lz = R.z0 + u; yp = sy0 + v;
                    } else if (dy != 0) {
                        lx = R.x0 + u; lz = R.z0 + v; yp = w;
                    } else {
                        lx = R.x0 + u; lz = w; yp = sy0 + v;
                    }
                    Color col = cell_colour(lx, yp, lz);
                    // The brick this face is part of: a piece's (bit 63), or
                    // the bond's.
                    const bool of_piece = key < 0;
                    const BondRect br = of_piece ? piece_rect(key) : brick_rect(lx, yp, lz);
                    // STUDS ON THE TOPMOST BRICKS OF A CAVE (Docs/MineWorld.md
                    // 19), in the mine world's look (the bond's top course):
                    // a cave floor or ledge is a brick's top as much as the
                    // surface is, and drew none at all. More often studded
                    // than the surface, smooth otherwise, by the brick's corner
                    // and course, so every face of one brick agrees.
                    bool studded = false;
                    if (dy > 0 && g_bond_top && material_studded(mat) && t_behind == nullptr) {
                        const int c = floor_div(yp, PLATES_PER_CELL);
                        studded = hashf(br.x, br.z, (int32_t)(seed ^ 0xCA5EU) + c) < CAVE_STUD_CHANCE;
                    }
                    if (t_bricks != nullptr) {
                        // The brick's plates: a piece's course under its top,
                        // or the solid plates of this cell's course.
                        int bp0 = 0, bp1 = 0;
                        if (of_piece) {
                            const Piece &pp = pieces[(size_t)(key & 0x7FFFFFFF)];
                            bp0 = pp.top - (PLATES_PER_CELL - 1);
                            bp1 = pp.top + 1;
                        } else {
                            const int cb = br.c * PLATES_PER_CELL;
                            bp0 = INT_MAX;
                            bp1 = INT_MIN;
                            for (int q = cb; q < cb + br.h * PLATES_PER_CELL; ++q) {
                                if (s.solid(lx, q, lz)) {
                                    bp0 = std::min(bp0, q);
                                    bp1 = std::max(bp1, q + 1);
                                }
                            }
                        }
                        const int bk = of_piece ? INT_MIN : br.c;
                        note_brick(br.x, br.z, br.sx, br.sz, bp0, bp1, mat, col, studded, bk);
                        // What of the face this quad draws, in its axes.
                        const int ax = s.tx * TILE + lx, az = s.tz * TILE + lz;
                        if (dx != 0) {
                            note_face(br.x, br.z, bp0, face_index(dx, dy, dz), az, yp, az + wdt, yp + hgt, bk);
                        } else if (dy != 0) {
                            note_face(br.x, br.z, bp0, face_index(dx, dy, dz), ax, az, ax + wdt, az + hgt, bk);
                        } else {
                            note_face(br.x, br.z, bp0, face_index(dx, dy, dz), ax, yp, ax + wdt, yp + hgt, bk);
                        }
                    }
                    if (studded) {
                        col.a = 1.0f;
                        for (int b = 0; b < hgt; ++b) {
                            for (int a = 0; a < wdt; ++a) {
                                push_stud(studs, ((float)(lx + a) + 0.5f) * STUD_M,
                                        (float)(yp + 1) * PLATE_M, ((float)(lz + b) + 0.5f) * STUD_M, col,
                                        s.voxel(lx + a, yp, lz + b));
                                ++stud_count;
                            }
                        }
                    }

                    const float X = (float)lx * STUD_M;
                    const float Z = (float)lz * STUD_M;
                    const float Y = (float)yp * PLATE_M;
                    const float WU = (dy != 0) ? (float)wdt * STUD_M
                            : ((dx != 0) ? (float)wdt * STUD_M : (float)wdt * STUD_M);
                    const float HV = (dy != 0) ? (float)hgt * STUD_M : (float)hgt * PLATE_M;

                    Vector3 a0, b0, c0, d0;
                    Vector2 fsz;
                    if (dx < 0) {
                        a0 = Vector3(X, Y, Z + WU); b0 = Vector3(X, Y, Z);
                        c0 = Vector3(X, Y + HV, Z); d0 = Vector3(X, Y + HV, Z + WU);
                        fsz = Vector2(WU, HV);
                    } else if (dx > 0) {
                        a0 = Vector3(X + STUD_M, Y, Z); b0 = Vector3(X + STUD_M, Y, Z + WU);
                        c0 = Vector3(X + STUD_M, Y + HV, Z + WU);
                        d0 = Vector3(X + STUD_M, Y + HV, Z);
                        fsz = Vector2(WU, HV);
                    } else if (dy < 0) {
                        // Wound the OTHER way round from the +Y face below.
                        // Both of these were back to front, so every cave
                        // roof and every overhang underside was backface
                        // culled and you saw sky through the ground.
                        a0 = Vector3(X, Y, Z); b0 = Vector3(X, Y, Z + HV);
                        c0 = Vector3(X + WU, Y, Z + HV); d0 = Vector3(X + WU, Y, Z);
                        fsz = Vector2(WU, HV);
                    } else if (dy > 0) {
                        const float YT = Y + PLATE_M;
                        a0 = Vector3(X, YT, Z); b0 = Vector3(X + WU, YT, Z);
                        c0 = Vector3(X + WU, YT, Z + HV); d0 = Vector3(X, YT, Z + HV);
                        fsz = Vector2(WU, HV);
                    } else if (dz < 0) {
                        a0 = Vector3(X, Y, Z); b0 = Vector3(X + WU, Y, Z);
                        c0 = Vector3(X + WU, Y + HV, Z); d0 = Vector3(X, Y + HV, Z);
                        fsz = Vector2(WU, HV);
                    } else {
                        a0 = Vector3(X + WU, Y, Z + STUD_M); b0 = Vector3(X, Y, Z + STUD_M);
                        c0 = Vector3(X, Y + HV, Z + STUD_M);
                        d0 = Vector3(X + WU, Y + HV, Z + STUD_M);
                        fsz = Vector2(WU, HV);
                    }
                    // Which of this quad's edges has a perpendicular face
                    // on it. The in-plane neighbour being AIR is exactly the
                    // condition for this cell to have an exposed lateral
                    // face there -- the face the chamfer has to meet.
                    //
                    // Corners were wound a0 -> b0 -> c0 -> d0, so edge 0 runs
                    // along U, 1 along V, 2 back along U, 3 back along V.
                    uint8_t convex = 0;
                    uint8_t square = 0;
                    // Square because the neighbour is solid and covered (not
                    // only because a piece is beside it): where a face
                    // reaches past its edge (the skirts below).
                    uint8_t covered = 0;
                    // Square only because this sample stops there (another
                    // tile or tier draws on, flat): the backing reaches past.
                    // Edges whose neighbour is past this sample's plates (a
                    // tile's floor, a section's top or bottom): the flat
                    // face must not reach past them (see `reach` below).
                    uint8_t past_y = 0;
                    {
                        // Unit steps along the slice's U and V axes.
                        const int ux = (dx != 0) ? 0 : 1;
                        const int uz = (dx != 0) ? 1 : 0;
                        const int vy = (dy != 0) ? 0 : 1;
                        const int vz = (dy != 0) ? 1 : 0;
                        // Two tests give all three states:
                        //   neighbour air                  -> convex
                        //   neighbour solid, ITS n-face air -> coplanar
                        //   neighbour solid and covered     -> square
                        // A solid piece beside butts square against this face;
                        // its own bottom is square too, so neither bevels the
                        // join.
                        //
                        // Along the WHOLE edge, every cell of it: one probe at
                        // its first cell gave a merged face one state where
                        // the cells along it differed, and a convex edge whose
                        // far half was really coplanar left a slit there. An
                        // edge whose cells disagree is SQUARE: the face then
                        // reaches its full extent and whatever meets it can
                        // only overlap it, never open a gap.
                        const int probe[4][3] = {
                            { 0, -vy, -vz },
                            { ux * wdt, 0, uz * wdt },
                            { 0, vy * hgt, vz * hgt },
                            { -ux, 0, -uz },
                        };
                        for (int k = 0; k < 4; ++k) {
                            const int nx2 = lx + probe[k][0];
                            const int ny2 = yp + probe[k][1];
                            const int nz2 = lz + probe[k][2];
                            if (ny2 < y0 || ny2 >= y1) {
                                past_y |= (uint8_t)(1u << k);
                            }
                            if (!s.solid(nx2, ny2, nz2)) {
                                convex |= (uint8_t)(1u << k);
                            } else if (s.solid(nx2 + dx, ny2 + dy, nz2 + dz)) {
                                square |= (uint8_t)(1u << k);
                                covered |= (uint8_t)(1u << k);
                            }
                        }
                        // The probes above are in slice order (0 V-, 1 U+,
                        // 2 V+, 3 U-); `quad` reads bit i as the edge from
                        // corner i to i+1, and not every face is wound
                        // a0 -> b0 along +U. The -X and +Z walls run a0 -> b0
                        // along -U, so their two upright edges swap; the -Y
                        // face runs a0 -> b0 along +V, so edge i is probe
                        // 3 - i. Read unswapped, a brick at a room's inside
                        // corner bevelled its corner edge (nothing meets it
                        // there) and squared its seam edge (half the groove
                        // gone): two slits to daylight up every inside
                        // corner, the bright dotted lines in a dark room
                        // (MineWorld.md 19, --gate=seams).
                        auto remap = [&](uint8_t m) -> uint8_t {
                            if (dy < 0) {
                                return (uint8_t)(((m >> 3) & 1u) | (((m >> 2) & 1u) << 1)
                                        | (((m >> 1) & 1u) << 2) | ((m & 1u) << 3));
                            }
                            if (dx < 0 || dz > 0) {
                                return (uint8_t)((m & 0x5u) | ((m & 0x2u) << 2) | ((m & 0x8u) >> 2));
                            }
                            return m;
                        };
                        convex = remap(convex);
                        square = remap(square);
                        covered = remap(covered);
                        past_y = remap(past_y);
                    }
                    // Each face overlaps its neighbours by FLAT_OVERLAP past every
                    // edge that is not an outside corner. Where one face's
                    // edge meets two faces' edges part way along (a 1x1
                    // brick beside a 1x2, a wall's corner against a roof's
                    // edge) the T-junction cracked to single pixels of
                    // whatever is behind: the white dots in a dark cave
                    // (MineWorld.md 19, --gate=seams' flat tier). Overlapped,
                    // there is no line left between them. No triangles added.
                    {
                        constexpr float FLAT_OVERLAP = 0.001f;
                        const Vector3 n((float)dx, (float)dy, (float)dz);
                        Vector3 *rim[4] = { &a0, &b0, &c0, &d0 };
                        const Vector3 centre = (a0 + b0 + c0 + d0) * 0.25f;
                        Vector3 grow[4];
                        for (int i = 0; i < 4; ++i) {
                            const Vector3 p = *rim[i];
                            const Vector3 q = *rim[(i + 1) % 4];
                            Vector3 o = n.cross(q - p).normalized();
                            if (o.dot((p + q) * 0.5f - centre) < 0.0f) {
                                o = -o;
                            }
                            // An INSIDE corner (the neighbour solid and covered:
                            // a floor's edge at a wall's foot) reaches the
                            // brick overlay's recess further, into the solid
                            // behind the face it meets, where nothing sees it:
                            // near the eye both faces sink 13 mm under their
                            // bricks (terrain.gdshader overlay_reach), and a
                            // floor ending at the wall's old plane stopped
                            // 13 mm short of the sunken wall -- a slit along
                            // every wall's foot (--gate=seams --deep --at-top),
                            // where the brick under the wall, buried, has no
                            // box to hide it.
                            // Not past the sample's own plates: the tier
                            // beyond draws that side (mine_world_probe: a
                            // tile draws nothing under its floor).
                            const float reach = FLAT_OVERLAP
                                    + ((covered & ~past_y & (1u << i)) ? OVERLAY_RECESS_M : 0.0f);
                            grow[i] = (convex & (1u << i)) ? Vector3() : o * reach;
                        }
                        for (int i = 0; i < 4; ++i) {
                            *rim[i] += grow[i] + grow[(i + 3) % 4];
                        }
                    }
                    // UV is this quad's place in its BRICK and UV2 the
                    // brick's face (Docs/TerrainBond.md): a brick across a
                    // tile edge is drawn by two tiles and still outlined
                    // once. `ua` is the brick-side coordinate of corner a0
                    // along the quad's U (a0 -> b0).
                    {
                        const int ax = s.tx * TILE + lx, az = s.tz * TILE + lz;
                        const int c = floor_div(yp, PLATES_PER_CELL);
                        // Up the brick's side from its foot: a piece's brick
                        // stands on the plate under its top course.
                        const int foot = of_piece
                                ? pieces[(size_t)(key & 0x7FFFFFFF)].top - (PLATES_PER_CELL - 1)
                                : c * PLATES_PER_CELL;
                        const float va_y = (float)(yp - foot) * PLATE_M;
                        float ua = 0.0f, va = 0.0f;
                        Vector2 bf;
                        if (dx != 0) {
                            ua = (float)(dx < 0 ? (br.z + br.sz) - (az + wdt) : az - br.z) * STUD_M;
                            va = va_y;
                            bf = Vector2((float)br.sz * STUD_M, BRICK_M);
                        } else if (dz != 0) {
                            ua = (float)(dz > 0 ? (br.x + br.sx) - (ax + wdt) : ax - br.x) * STUD_M;
                            va = va_y;
                            bf = Vector2((float)br.sx * STUD_M, BRICK_M);
                        } else {
                            ua = (float)(ax - br.x) * STUD_M;   // along X
                            va = (float)(az - br.z) * STUD_M;   // along Z
                            bf = Vector2((float)br.sx * STUD_M, (float)br.sz * STUD_M);
                        }
                        // Every face here is a listed brick's (note_brick).
                        m.facet = t_behind != nullptr ? BEHIND_FACE : BOXED_FACE;
                        // Its own material byte: terrain.gdshader draws glass
                        // see-through by it, and wood and leaves from their
                        // PBR sets. Until 2026-12-23 only glass was written
                        // and the rest kept the last piece's: every wood or
                        // leaf brick with one on top was drawn as printed
                        // plastic, and a tile whose last piece was wood gave
                        // its rock the grain (Docs/PbrWood.md 8).
                        const uint8_t mat_was = m.material;
                        m.material = (uint8_t)mat;
                        if (dy < 0) {
                            // Wound a0 -> b0 along Z here: UV.x stays along X.
                            m.quad(Vector3((float)dx, (float)dy, (float)dz), col, bf,
                                a0, b0, c0, d0,
                                Vector2(ua, va), Vector2(ua, va + HV), Vector2(ua + WU, va + HV),
                                Vector2(ua + WU, va), convex, square);
                        } else {
                            m.quad(Vector3((float)dx, (float)dy, (float)dz), col, bf,
                                a0, b0, c0, d0,
                                Vector2(ua, va), Vector2(ua + fsz.x, va), Vector2(ua + fsz.x, va + fsz.y),
                                Vector2(ua, va + fsz.y), convex, square);
                        }
                        m.facet = 0;
                        m.material = mat_was;
                    }
                    u += wdt;
                }
            }
            t_mf_b += (double)(Time::get_singleton()->get_ticks_usec() - pa1) / 1000.0;
        }
    }
}

/// A box instance (a brick poking out of curved ground, §18.7): axis-aligned
/// on the stud grid, `sx` x `sy` x `sz` times the unit mesh.
void push_box_instance(PackedFloat32Array &buf, float px, float py, float pz,
        const Color &c, float sx, float sy, float sz) {
    buf.push_back(sx);   buf.push_back(0.0f); buf.push_back(0.0f); buf.push_back(px);
    buf.push_back(0.0f); buf.push_back(sy);   buf.push_back(0.0f); buf.push_back(py);
    buf.push_back(0.0f); buf.push_back(0.0f); buf.push_back(sz);   buf.push_back(pz);
    buf.push_back(c.r);  buf.push_back(c.g);  buf.push_back(c.b); buf.push_back(c.a);
}

void push_instance(PackedFloat32Array &buf, float px, float py, float pz,
        float yaw, const Color &c, float scale = 1.0f, float scale_y = -1.0f) {
    // XZ and Y scale separately. A single uniform scale made a 3-stud boulder
    // three times TALLER as well as wider -- 1.26 m of rock on ground whose
    // whole relief is 4 m. A wide rock is a wide rock, not a monolith.
    if (scale_y < 0.0f) {
        scale_y = scale;
    }
    const float cs = std::cos(yaw) * scale;
    const float sn = std::sin(yaw) * scale;
    // MultiMesh.set_buffer, TRANSFORM_3D with use_colors: three rows of four,
    // then rgba. Emitting it here means GDScript uploads a tile's studs with
    // one call and no per-instance loop.
    buf.push_back(cs);   buf.push_back(0.0f); buf.push_back(sn);  buf.push_back(px);
    buf.push_back(0.0f); buf.push_back(scale_y); buf.push_back(0.0f); buf.push_back(py);
    buf.push_back(-sn);  buf.push_back(0.0f); buf.push_back(cs);  buf.push_back(pz);
    buf.push_back(c.r);  buf.push_back(c.g);  buf.push_back(c.b); buf.push_back(c.a);
}

/// Floats a stud takes in the "studs" buffer: 16 (transform, colour), or 20
/// with the sky light on -- then four of custom data after the colour, the
/// cell's sky and block light (sky_light_pass fills them; full sky until it
/// does), so a stud in a cave is as dark as the floor it stands on
/// (TerrainTile's sky studs, printed_core INSTANCE_SKY; Docs/MineWorld.md 20).
int stud_stride() {
    return g_sky_light.load(std::memory_order_relaxed) ? 20 : 16;
}

/// A stud's alpha: the brick material printed.gdshader draws it as
/// (brick_grid.h BRICK_MATERIALS: 10 Wood, 13 Leaf; the low five bits of
/// 1 - alpha, grain along X). The ground's wood and leaves are drawn from
/// the PBR sets, their studs with them (Docs/PbrWood.md 8); the rest PLA.
static float stud_alpha(int mat) {
    const int bm = material_is_wood(mat) ? 10 : (material_is_leaves(mat) ? 13 : 0);
    return 1.0f - (float)bm / 255.0f;
}

void push_stud(PackedFloat32Array &buf, float px, float py, float pz, const Color &c, int mat) {
    Color k = c;
    k.a = stud_alpha(mat);
    push_instance(buf, px, py, pz, 0.0f, k);
    if (stud_stride() == 20) {
        buf.push_back(1.0f); buf.push_back(0.0f); buf.push_back(0.0f); buf.push_back(0.0f);
    }
}

/// A detail piece (DetailKind): its basis X Y Z (columns), origin, colour,
/// and with the sky light on the stud's four floats of light (filled by
/// light_details once the tile is lit).
void push_detail(PackedFloat32Array &b, const Vector3 &X, const Vector3 &Y, const Vector3 &Z,
        const Vector3 &o, const Color &c) {
    b.push_back(X.x); b.push_back(Y.x); b.push_back(Z.x); b.push_back(o.x);
    b.push_back(X.y); b.push_back(Y.y); b.push_back(Z.y); b.push_back(o.y);
    b.push_back(X.z); b.push_back(Y.z); b.push_back(Z.z); b.push_back(o.z);
    b.push_back(c.r); b.push_back(c.g); b.push_back(c.b); b.push_back(1.0f);
    if (stud_stride() == 20) {
        b.push_back(1.0f); b.push_back(0.0f); b.push_back(0.0f); b.push_back(0.0f);
    }
}

/// BROKEN DETAIL PIECES (Docs/TerrainRegions.md 14.4): each piece is named by
/// its kind, its world origin (half studs, half plates) and which way it
/// faces -- worked out the same way by TerrainTile.detail_key -- and one
/// broken is left out of every bake after. A tile's serial here is in its
/// regions' cache key, so a kept region is not reused with the piece in it.
static std::mutex g_detail_rm_lock;
static std::unordered_set<int64_t> g_detail_rm;
static std::unordered_map<int64_t, uint32_t> g_detail_rm_serial;   // tile key -> removals
static std::atomic<bool> g_detail_rm_any{ false };
/// The tile (or section's tile) being baked: its origin in studs.
static thread_local int t_detail_gx0 = 0, t_detail_gz0 = 0;

int64_t detail_key(int kind, const Vector3 &world_o, const Vector3 &Y, const Vector3 &Z) {
    const Vector3 zn = Z.normalized();
    const int64_t ix = (int64_t)std::lround(world_o.x / STUD_M * 2.0f);
    const int64_t iy = (int64_t)std::lround(world_o.y / PLATE_M * 2.0f);
    const int64_t iz = (int64_t)std::lround(world_o.z / STUD_M * 2.0f);
    const int64_t zx = (int64_t)std::lround(zn.x) + 1, zz = (int64_t)std::lround(zn.z) + 1;
    const int64_t ys = Y.y > 0.0f ? 1 : 0;
    return ((ix & 0x7FFFF) << 42) | ((iy & 0x3FFF) << 28) | ((iz & 0x7FFFF) << 9)
            | ((int64_t)(kind & 15) << 5) | ((int64_t)((kind >> 4) & 1) << 61)
            | ((zx & 3) << 3) | ((zz & 3) << 1) | ys;
}

static uint32_t detail_rm_serial(int tx, int tz) {
    if (!g_detail_rm_any.load(std::memory_order_relaxed)) {
        return 0;
    }
    std::lock_guard<std::mutex> lk(g_detail_rm_lock);
    auto it = g_detail_rm_serial.find(((int64_t)tx << 32) ^ (int64_t)(uint32_t)tz);
    return it == g_detail_rm_serial.end() ? 0 : it->second;
}

/// push_detail into d[kind], unless that piece is broken.
static void push_detail_k(DetailBufs &d, int kind, const Vector3 &X, const Vector3 &Y, const Vector3 &Z,
        const Vector3 &o, const Color &c) {
    if (g_detail_rm_any.load(std::memory_order_relaxed)) {
        const int64_t k = detail_key(kind, o + Vector3((float)t_detail_gx0 * STUD_M, 0.0f,
                (float)t_detail_gz0 * STUD_M), Y, Z);
        std::lock_guard<std::mutex> lk(g_detail_rm_lock);
        if (g_detail_rm.count(k) != 0) {
            return;
        }
    }
    push_detail(d[(size_t)kind], X, Y, Z, o, c);
}

static Vector3 detail_probe(int kind, const float *b);

/// PLACED PIECES (Docs/TerrainRegions.md 14.6): the player's, by name; each
/// tile's names (its anchor's tile) for the bake. Under g_detail_rm_lock.
struct PlacedDetail {
    int kind = 0;
    float b[16];          ///< push_detail's 16 floats, the origin in world (terrain) metres
    int ax = 0, ap = 0, az = 0;   ///< the cell it fills (its anchor), plates
    int sx = 0, sp = 0, sz = 0;   ///< the cell it stands on
};
static std::unordered_map<int64_t, PlacedDetail> g_detail_placed;
static std::unordered_map<int64_t, std::vector<int64_t>> g_detail_placed_tile;   // tile key -> names
static std::atomic<bool> g_detail_placed_any{ false };

static int64_t detail_tile_key(int tx, int tz) {
    return ((int64_t)tx << 32) ^ (int64_t)(uint32_t)tz;
}

/// Fills a placed piece's cells from its frame: the anchor is the middle of
/// what it fills (detail_probe), the support half a cell back along -Y.
static void placed_cells(PlacedDetail &p) {
    const Vector3 q = detail_probe(p.kind, p.b);
    const Vector3 yn = Vector3(p.b[1], p.b[5], p.b[9]).normalized();
    const Vector3 o(p.b[3], p.b[7], p.b[11]);
    p.ax = (int)std::floor(q.x / STUD_M);
    p.ap = (int)std::floor(q.y / PLATE_M);
    p.az = (int)std::floor(q.z / STUD_M);
    // Upright or hung: the plate under (over) its origin, in the anchor's
    // column; sideways (a side stud): the cell behind its face, at its height.
    const bool vertical = std::fabs(yn.y) > 0.5f;
    const Vector3 sp = vertical ? Vector3(q.x, o.y - yn.y * 0.5f * PLATE_M, q.z)
                                : Vector3(q.x - yn.x * STUD_M, q.y, q.z - yn.z * STUD_M);
    p.sx = (int)std::floor(sp.x / STUD_M);
    p.sp = (int)std::floor(sp.y / PLATE_M);
    p.sz = (int)std::floor(sp.z / STUD_M);
}

static bool placed_stands(const PlacedDetail &p) {
    return g_field.solid_at(p.ax, p.ap, p.az) == MAT_AIR && g_field.solid_at(p.sx, p.sp, p.sz) != MAT_AIR;
}

/// The placed pieces of tile (tx, tz) whose anchor is in columns [x0, x1) x
/// [z0, z1) (tile-local) and plates [lo, hi), standing: into d (tile-local).
static void push_placed(DetailBufs &d, int tx, int tz, int x0, int z0, int x1, int z1, int lo, int hi) {
    if (!g_detail_placed_any.load(std::memory_order_relaxed)) {
        return;
    }
    std::vector<PlacedDetail> mine;
    {
        std::lock_guard<std::mutex> lk(g_detail_rm_lock);
        auto it = g_detail_placed_tile.find(detail_tile_key(tx, tz));
        if (it == g_detail_placed_tile.end()) {
            return;
        }
        for (int64_t k : it->second) {
            auto pit = g_detail_placed.find(k);
            if (pit == g_detail_placed.end()) {
                continue;
            }
            const PlacedDetail &p = pit->second;
            const int lx = p.ax - tx * TILE, lz = p.az - tz * TILE;
            if (lx >= x0 && lx < x1 && lz >= z0 && lz < z1 && p.ap >= lo && p.ap < hi) {
                mine.push_back(p);
            }
        }
    }
    const float ox = (float)(tx * TILE) * STUD_M, oz = (float)(tz * TILE) * STUD_M;
    for (const PlacedDetail &p : mine) {
        if (!placed_stands(p)) {
            continue;
        }
        const float *b = p.b;
        push_detail(d[(size_t)p.kind], Vector3(b[0], b[4], b[8]), Vector3(b[1], b[5], b[9]),
                Vector3(b[2], b[6], b[10]), Vector3(b[3] - ox, b[7], b[11] - oz), Color(b[12], b[13], b[14], 1.0f));
    }
}

/// Where a detail piece reads its light: the middle of what it fills, by
/// kind (corners and tiles have their origin at a corner of their cell).
static Vector3 detail_probe(int kind, const float *b) {
    const Vector3 X(b[0], b[4], b[8]), Y(b[1], b[5], b[9]), Z(b[2], b[6], b[10]);
    const Vector3 o(b[3], b[7], b[11]);
    const Vector3 xn = X.normalized(), yn = Y.normalized(), zn = Z.normalized();
    if (kind >= DK_RAMP_OUT) {
        return o + (xn + zn) * (0.5f * STUD_M) + yn * (0.5f * BRICK_M);
    }
    switch (kind) {
        case DK_CORNER_IN:
        case DK_CORNER_OUT:
        case DK_CORNER_INV_IN:
        case DK_CORNER_INV_OUT:
            return o + (xn + zn) * (0.5f * STUD_M) + yn * (0.5f * BRICK_M);
        case DK_TILE:
        case DK_SHORE:
        case DK_ROUND_PLATE:
            return o + (xn + zn) * (0.5f * STUD_M) + yn * (0.5f * PLATE_M);
        case DK_SHORE_PLATE:
            return o + zn * (0.5f * STUD_M) + yn * (0.5f * PLATE_M);   // its land stud
        case DK_SIDE_STUD:
            return o + yn * (0.5f * STUD_M);
        case DK_BRACKET:
            // Y out of the face, Z up, X along it: its first cell's middle.
            return o + xn * (0.5f * STUD_M) + yn * (0.5f * STUD_M) + zn * (0.5f * BRICK_M);
        case DK_TALL2:
        case DK_TALL3:
            return o + zn * (0.5f * STUD_M) + yn * (0.5f * BRICK_M);
        case DK_SPIKE:
            return o + yn * (0.5f * BRICK_M);
        default:
            return o + zn * (0.5f * STUD_M) + yn * (0.5f * BRICK_M);
    }
}

/// THE DETAIL LAYER'S LIGHT: each piece takes the light of the lit mesh
/// vertex nearest the middle of what it fills, facing it -- the face of the
/// floor, step or roof it stands against -- so a slope in a cave is as dark
/// as the cave. Runs on the joined, lit mesh (kept regions' light included).
static void light_details(const MeshBuf &m, DetailBufs &d) {
    constexpr int SS = 20;
    if (stud_stride() != SS || m.verts.is_empty() || m.custom0.size() < m.verts.size() * 4) {
        return;
    }
    auto cell = [](const Vector3 &p) -> Vector3i {
        return Vector3i((int)std::floor(p.x / STUD_M), (int)std::floor(p.y / BRICK_M), (int)std::floor(p.z / STUD_M));
    };
    std::vector<Vector3> probes;
    std::vector<Vector3i> around;   // each probe's 27 cells
    Vector3i lo(INT_MAX, INT_MAX, INT_MAX), hi(INT_MIN, INT_MIN, INT_MIN);
    for (int k = 0; k < DK_COUNT; ++k) {
        const float *pf = d[k].ptr();
        for (int64_t i = 0, e = d[k].size(); i + SS <= e; i += SS) {
            const Vector3 p = detail_probe(k, pf + i);
            probes.push_back(p);
            for (int dz = -1; dz <= 1; ++dz)
                for (int dy = -1; dy <= 1; ++dy)
                    for (int dx = -1; dx <= 1; ++dx) {
                        const Vector3i c = cell(p + Vector3(dx * STUD_M, dy * BRICK_M, dz * STUD_M));
                        around.push_back(c);
                        lo = Vector3i(std::min(lo.x, c.x), std::min(lo.y, c.y), std::min(lo.z, c.z));
                        hi = Vector3i(std::max(hi.x, c.x), std::max(hi.y, c.y), std::max(hi.z, c.z));
                    }
        }
    }
    if (probes.empty()) {
        return;
    }
    // The cells asked for, in a box over them all (a tile's, so small: an
    // array, not a hash of cells -- 2 ms of every bake, 5i): 0 not asked,
    // else 1 + its list; the lists one after another, vertices in order.
    const Vector3i dim = hi - lo + Vector3i(1, 1, 1);
    std::vector<int32_t> slot((size_t)dim.x * dim.y * dim.z, 0);
    auto at = [&](const Vector3i &c) -> size_t {
        return (size_t)(c.x - lo.x) + (size_t)dim.x * ((size_t)(c.y - lo.y) + (size_t)dim.y * (size_t)(c.z - lo.z));
    };
    int lists = 0;
    for (const Vector3i &c : around) {
        int32_t &q = slot[at(c)];
        if (q == 0) {
            q = ++lists;
        }
    }
    const Vector3 *v = m.verts.ptr();
    const int nv = m.verts.size();
    std::vector<int32_t> of((size_t)nv, 0), start((size_t)lists + 2, 0);
    for (int i = 0; i < nv; ++i) {
        const Vector3i c = cell(v[i]);
        if (c.x < lo.x || c.y < lo.y || c.z < lo.z || c.x > hi.x || c.y > hi.y || c.z > hi.z) {
            continue;
        }
        const int32_t q = slot[at(c)];
        of[(size_t)i] = q;
        if (q > 0) {
            ++start[(size_t)q + 1];
        }
    }
    for (size_t q = 1; q < start.size(); ++q) {
        start[q] += start[q - 1];
    }
    std::vector<int32_t> fill(start), inlist((size_t)start.back());
    for (int i = 0; i < nv; ++i) {
        if (of[(size_t)i] > 0) {
            inlist[(size_t)fill[(size_t)of[(size_t)i]]++] = i;
        }
    }
    const Vector3 *nr = m.normals.ptr();
    const uint8_t *cu = m.custom0.ptr();
    size_t pi = 0;
    for (int k = 0; k < DK_COUNT; ++k) {
        float *b = d[k].ptrw();
        for (int64_t i = 0; i + SS <= d[k].size(); i += SS, ++pi) {
            const Vector3 p = probes[pi];
            float best = 1e30f;
            int bi = -1;
            for (size_t a = pi * 27; a < pi * 27 + 27; ++a) {
                const size_t q = (size_t)slot[at(around[a])];
                for (int32_t w = start[q]; w < start[q + 1]; ++w) {
                    const int vi = inlist[(size_t)w];
                    const Vector3 to = p - v[vi];
                    if (nr[vi].dot(to) <= 0.0f) {
                        continue;   // a face looking away from it
                    }
                    const float dd = to.length_squared();
                    if (dd < best) {
                        best = dd;
                        bi = vi;
                    }
                }
            }
            if (bi >= 0) {
                b[i + 16] = (float)cu[(size_t)bi * 4 + 3] / 255.0f;
                b[i + 17] = std::min(1.0f, (float)cu[(size_t)bi * 4 + 1] / 60.0f);
            }
        }
    }
}

/// A course with no edit in any of its plates (the detail layer goes on the
/// ground as generated only: digging and building never grow pieces).
static bool course_unedited(int x, int course, int z) {
    if (edits_empty()) {
        return true;
    }
    for (int p = 0; p < PLATES_PER_CELL; ++p) {
        if (edit_at(pack_cell(x, course * PLATES_PER_CELL + p, z)) >= 0) {
            return false;
        }
    }
    return true;
}

/// Rocks and tufts go on the ground AS GENERATED only, as the detail layer
/// does (TerrainRegions.md 14.2): the column's top where the generator made
/// it, no edit in its top course, no placed brick on it -- so digging,
/// building and levelling (a puzzle site's floor, MinePuzzles.md 12) never
/// grow them. An edit that writes back what was there still counts, so the
/// region key carries this (scatter_ground_bits).
static bool scatter_ground_ok(const TileSample &s, int gx, int gz, int lx, int lz) {
    const int i = TileSample::idx(lx, lz);
    if (s.tp[i] != s.gtp[i]) {
        return false;
    }
    const int tc = floor_div(s.tp[i], PLATES_PER_CELL);
    int a, b, c, d;
    return course_unedited(gx, tc, gz) && !placed_at(gx, tc, gz, a, b, c, d);
}

/// One choice for a run of 4 studs along a step (TerrainRegions.md 14): 0
/// none, 1 steep, 2 gentle, 3 curved. Steps are found from either side by
/// the same (direction, line, run), so a step takes its pieces in stretches.
static int step_choice(int r, int line, int along) {
    if (g_calm_ground) {
        // One style a stretch of ground (a slow field over the step's place),
        // runs of 8 studs: about half the ground bare but for 1 run in 20,
        // the rest its style in 7 runs of 10 -- steep, gentle, or (rarely)
        // curved.
        const int run = floor_div(along, 8);
        const bool across_x = (r & 3) < 2;   // DX != 0: `line` is x
        const int wx = across_x ? line : along, wz = across_x ? along : line;
        const float zone = calm01(g_field.seed, wx, wz, 28.0f, 0x5107U + (uint32_t)(r >> 2) * 0x101U);
        const int key = (r * 7919) ^ line;
        if (zone < 0.5f) {
            return hashf(run, key, 0x51A7) < 0.05f ? 1 : 0;
        }
        if (hashf(run, key, 0x51A7) >= 0.70f) {
            return 0;
        }
        return zone < 0.74f ? 1 : (zone < 0.88f ? 2 : 3);
    }
    const int run = floor_div(along, 4);
    const int key = (r * 7919) ^ line;
    if (hashf(run, key, 0x51A7) >= 0.6f) {
        return 0;
    }
    const float h = hashf(run, key, 0x51A8);
    return h < 0.45f ? 1 : (h < 0.75f ? 2 : 3);
}

/// THE CAVES' DETAIL (TerrainRegions.md 14.2), from the voxels: slopes in
/// front of one-course steps of a cave floor, the same hung upside down
/// under one-course steps of a roof, and spikes (stalactites from roofs,
/// stalagmites from floors) -- columns [x0, x1) x [z0, z1), plates [lo, hi).
/// `top_of(lx, lz)` (or null): a column's top plate, whose floor the surface
/// rule has (so it is skipped here). Unedited courses only.
static thread_local int t_detail_c0 = INT_MIN, t_detail_c1 = INT_MAX;
static void place_voxel_details(const TileSample &s, int x0, int z0, int x1, int z1, int lo, int hi,
        DetailBufs &d, const std::function<int(int, int)> &top_of) {
    static const int DX[4] = { -1, 1, 0, 0 };
    static const int DZ[4] = { 0, 0, -1, 1 };
    const int gx0 = s.tx * TILE, gz0 = s.tz * TILE;
    auto solid_c = [&](int lx, int c, int lz) {
        return s.solid(lx, c * PLATES_PER_CELL + 1, lz);
    };
    auto colour = [&](int lx, int c, int lz) {
        const int mat = s.voxel(lx, c * PLATES_PER_CELL + 1, lz);
        Color k = filament_colour(material_filament(mat));
        const float t = piece_tint(g_field.seed, gx0 + lx, gz0 + lz);
        return Color(k.r * t, k.g * t, k.b * t, 1.0f);
    };
    auto unedited = [&](int lx, int c, int lz) { return course_unedited(gx0 + lx, c, gz0 + lz); };
    int c_lo = floor_div(lo, PLATES_PER_CELL) + 2, c_hi = floor_div(hi - 1, PLATES_PER_CELL) - 1;
    // A height band's courses only (step 7): the same pieces, by band.
    c_lo = std::max(c_lo, t_detail_c0);
    c_hi = std::min(c_hi, t_detail_c1);
    // A STEP of a cave floor (sgn +1: the neighbour's floor k courses up) or
    // roof (sgn -1: its roof k courses down), k 1 to 3, the cave open k
    // courses over (under) this cell: a steep slope (1), a tall slope over 2
    // studs (2: the cell behind on the same floor, as open), a steep tall
    // slope (3). Upside down under a roof: Y down, X = Y x Z keeps it a turn,
    // not a mirror (the same mesh, its faces out).
    auto open_k = [&](int x, int z, int c, int sgn, int k) {
        for (int j = 1; j <= k; ++j) {
            if (solid_c(x, c + sgn * j, z) || !unedited(x, c + sgn * j, z)) {
                return false;
            }
        }
        return unedited(x, c, z) && solid_c(x, c, z);
    };
    // The step on side r of a floor or roof cell: its height in courses
    // (0 none), as cave_step places by it.
    auto cave_rise = [&](int lx, int lz, int c, int sgn, int r) -> int {
        const int wx = lx + DX[r], wz = lz + DZ[r];
        int k = 0;
        while (k < 3 && solid_c(wx, c + sgn * (k + 1), wz) && unedited(wx, c + sgn * (k + 1), wz)) {
            ++k;
        }
        if (k == 0 || solid_c(wx, c + sgn * (k + 1), wz) || !open_k(lx, lz, c, sgn, k)) {
            return 0;
        }
        if (k == 2 && !open_k(lx - DX[r], lz - DZ[r], c, sgn, 2)) {
            return 0;   // a two-course slope needs its two studs
        }
        return k;
    };
    // The run of side r's step has pieces (step_choice; floors and roofs apart).
    auto cave_run = [&](int lx, int lz, int c, int sgn, int r) {
        const int wx = lx + DX[r], wz = lz + DZ[r];
        const int line = DX[r] != 0 ? gx0 + wx : gz0 + wz;
        const int along = (DX[r] != 0 ? gz0 + lz : gx0 + lx) + (sgn > 0 ? 31 : 37) * c;
        return step_choice(r + (sgn > 0 ? 0 : 4), line, along) != 0;
    };
    // The side cave_step takes (its rise in `k`), or -1.
    auto cave_pick = [&](int lx, int lz, int c, int sgn, int &k) -> int {
        for (int r = 0; r < 4; ++r) {
            k = cave_rise(lx, lz, c, sgn, r);
            if (k != 0 && cave_run(lx, lz, c, sgn, r)) {
                return r;
            }
        }
        k = 0;
        return -1;
    };
    auto cave_step = [&](int lx, int lz, int c, int sgn) -> bool {
        int k = 0;
        const int r = cave_pick(lx, lz, c, sgn, k);
        if (r >= 0) {
            const int wx = lx + DX[r], wz = lz + DZ[r];
            const Vector3 Z((float)-DX[r], 0.0f, (float)-DZ[r]);
            const Vector3 Y(0.0f, (float)sgn, 0.0f);
            const Vector3 o(((float)lx + 0.5f + 0.5f * DX[r]) * STUD_M,
                    (float)((sgn > 0 ? c + 1 : c) * PLATES_PER_CELL) * PLATE_M,
                    ((float)lz + 0.5f + 0.5f * DZ[r]) * STUD_M);
            const DetailKind kind = k == 1 ? DK_SLOPE1 : (k == 2 ? DK_TALL2 : DK_TALL3);
            // Off, its place stays taken: the spikes are the same either way.
            if (g_world_slopes) {
                push_detail_k(d, kind, Y.cross(Z), Y, Z, o, colour(wx, c + sgn, wz));
            }
            return true;
        }
        return false;
    };
    // INVERTED CORNERS under a roof (TerrainRegions.md 14.8), the surface's
    // corners turned over as the roof slopes are: a roof cell with one-
    // course steps down on two sides (one run chosen) takes an inside corner
    // instead of a slope; a roof cell with none, whose two side cells each
    // take a one-course slope toward the lower roof's corner diagonal from
    // it, takes an outside corner so the turn is whole. Y down; X and Z away
    // from the walls, swapped where that would mirror it.
    auto hang_corner = [&](DetailKind kind, int lx, int lz, int c, int sx, int sz, const Color &col) {
        Vector3 X((float)sx, 0.0f, 0.0f), Z(0.0f, 0.0f, (float)sz);
        if (sx * sz > 0) {
            std::swap(X, Z);
        }
        const Vector3 o(((float)lx + (sx > 0 ? 0.0f : 1.0f)) * STUD_M, (float)(c * PLATES_PER_CELL) * PLATE_M,
                ((float)lz + (sz > 0 ? 0.0f : 1.0f)) * STUD_M);
        if (g_world_slopes) {
            push_detail_k(d, kind, X, Vector3(0.0f, -1.0f, 0.0f), Z, o, col);
        }
    };
    auto roof_corner = [&](int lx, int lz, int c) -> bool {
        int rise[4];
        for (int r = 0; r < 4; ++r) {
            rise[r] = cave_rise(lx, lz, c, -1, r);
        }
        const int rx = rise[0] == 1 ? 0 : (rise[1] == 1 ? 1 : -1);
        const int rz = rise[2] == 1 ? 2 : (rise[3] == 1 ? 3 : -1);
        if (rx >= 0 && rz >= 0) {
            if (!cave_run(lx, lz, c, -1, rx) && !cave_run(lx, lz, c, -1, rz)) {
                return false;
            }
            hang_corner(DK_CORNER_INV_IN, lx, lz, c, -DX[rx], -DZ[rz], colour(lx + DX[rx], c - 1, lz));
            return true;
        }
        if (rise[0] != 0 || rise[1] != 0 || rise[2] != 0 || rise[3] != 0
                || !unedited(lx, c, lz) || !unedited(lx, c - 1, lz)) {
            return false;
        }
        for (int sx = -1; sx <= 1; sx += 2) {
            for (int sz = -1; sz <= 1; sz += 2) {
                const int ax = lx + sx, bz = lz + sz;
                if (!solid_c(ax, c - 1, bz) || solid_c(ax, c - 2, bz) || !unedited(ax, c - 1, bz)) {
                    continue;   // the lower roof's corner, one course down
                }
                const int want_a = sz < 0 ? 2 : 3, want_b = sx < 0 ? 0 : 1;
                int ka = 0, kb = 0;
                if (cave_pick(ax, lz, c, -1, ka) != want_a || ka != 1
                        || cave_pick(lx, bz, c, -1, kb) != want_b || kb != 1) {
                    continue;
                }
                hang_corner(DK_CORNER_INV_OUT, lx, lz, c, -sx, -sz, colour(ax, c - 1, bz));
                return true;
            }
        }
        return false;
    };
    for (int lz = z0; lz < z1; ++lz) {
        for (int lx = x0; lx < x1; ++lx) {
            const int top = top_of ? top_of(lx, lz) : INT_MAX;
            for (int c = c_lo; c <= c_hi; ++c) {
                const bool here = solid_c(lx, c, lz);
                const bool below = solid_c(lx, c - 1, lz);
                const bool above = solid_c(lx, c + 1, lz);
                // A FLOOR (solid here, air over it), not the column's top.
                if (here && !above && (c + 1) * PLATES_PER_CELL <= top - 1) {
                    const bool placed = cave_step(lx, lz, c, 1);
                    // A stalagmite where the cave is two courses tall over it.
                    if (!placed && !solid_c(lx, c + 2, lz) && unedited(lx, c, lz) && unedited(lx, c + 1, lz)
                            && hashf(gx0 + lx, gz0 + lz * 977 + c, 0x5A16) < 1.0f / 70.0f) {
                        const float sc = 0.7f + 0.8f * hashf(gx0 + lx, gz0 + lz, c ^ 0x5A17);
                        push_detail_k(d, DK_SPIKE, Vector3(sc, 0, 0), Vector3(0, sc, 0), Vector3(0, 0, sc),
                                Vector3(((float)lx + 0.5f) * STUD_M, (float)((c + 1) * PLATES_PER_CELL) * PLATE_M,
                                        ((float)lz + 0.5f) * STUD_M), colour(lx, c, lz));
                    }
                }
                // A ROOF (solid here, air under it).
                if (here && !below) {
                    const bool placed = roof_corner(lx, lz, c) || cave_step(lx, lz, c, -1);
                    // A stalactite where the cave is two courses tall under it.
                    if (!placed && !solid_c(lx, c - 2, lz) && unedited(lx, c, lz) && unedited(lx, c - 1, lz)
                            && hashf(gx0 + lx, gz0 + lz * 977 + c, 0x5A18) < 1.0f / 40.0f) {
                        const float sc = 0.7f + 0.9f * hashf(gx0 + lx, gz0 + lz, c ^ 0x5A19);
                        push_detail_k(d, DK_SPIKE, Vector3(-sc, 0, 0), Vector3(0, -sc, 0), Vector3(0, 0, sc),
                                Vector3(((float)lx + 0.5f) * STUD_M, (float)(c * PLATES_PER_CELL) * PLATE_M,
                                        ((float)lz + 0.5f) * STUD_M), colour(lx, c, lz));
                    }
                }
            }
        }
    }
}

} // namespace

static int g_coarse_smooth_step = 8;
/// The rings past the first plain smooth ground (build_coarse_plain).
static bool g_coarse_plain = false;
void BrickTerrain::set_slope_pieces(bool on) { set_packer_setting(brick::g_slope_pieces, on); }
void BrickTerrain::set_edge_slopes(bool on) { brick::g_edge_slopes = on; }
void BrickTerrain::set_calm_ground(bool on) { brick::g_calm_ground = on; }
bool BrickTerrain::get_calm_ground() { return brick::g_calm_ground; }
void BrickTerrain::set_ramps(bool on) { brick::g_ramps = on; }
bool BrickTerrain::get_ramps() { return brick::g_ramps; }
void BrickTerrain::set_world_slopes(bool on) { brick::g_world_slopes = on; }
bool BrickTerrain::get_world_slopes() { return brick::g_world_slopes; }
void BrickTerrain::set_green_patches(double a) { brick::g_green_patches = (float)std::max(0.0, std::min(a, 1.0)); }
double BrickTerrain::get_green_patches() { return brick::g_green_patches; }
int64_t BrickTerrain::detail_key(int kind, Vector3 world_origin, Vector3 y_axis, Vector3 z_axis) {
    return ::detail_key(kind, world_origin, y_axis, z_axis);
}
int BrickTerrain::remove_detail(int64_t key, int tx, int tz) {
    std::lock_guard<std::mutex> lk(::g_detail_rm_lock);
    auto pit = ::g_detail_placed.find(key);
    if (pit != ::g_detail_placed.end()) {
        const int ptx = brick::floor_div(pit->second.ax, TILE), ptz = brick::floor_div(pit->second.az, TILE);
        auto &v = ::g_detail_placed_tile[::detail_tile_key(ptx, ptz)];
        v.erase(std::remove(v.begin(), v.end(), key), v.end());
        ::g_detail_placed.erase(pit);
        ++::g_detail_rm_serial[::detail_tile_key(ptx, ptz)];
        ::g_detail_rm_any.store(true);
        return 2;
    }
    if (!::g_detail_rm.insert(key).second) {
        return 0;
    }
    ++::g_detail_rm_serial[::detail_tile_key(tx, tz)];
    ::g_detail_rm_any.store(true);
    return 1;
}
Dictionary BrickTerrain::place_detail(int kind, Vector3 x_axis, Vector3 y_axis, Vector3 z_axis,
        Vector3 world_origin, Color colour) {
    Dictionary out;
    if (kind < 0 || kind >= ::DK_COUNT) {
        return out;
    }
    ::PlacedDetail p;
    p.kind = kind;
    PackedFloat32Array b;
    ::push_detail(b, x_axis, y_axis, z_axis, world_origin, colour);
    for (int i = 0; i < 16; ++i) {
        p.b[i] = b[i];
    }
    p.b[15] = 1.0f;
    ::placed_cells(p);
    const int64_t key = ::detail_key(kind, world_origin, y_axis, z_axis);
    const int ptx = brick::floor_div(p.ax, TILE), ptz = brick::floor_div(p.az, TILE);
    {
        std::lock_guard<std::mutex> lk(::g_detail_rm_lock);
        if (::g_detail_placed.count(key) != 0) {
            return out;
        }
        ::g_detail_placed[key] = p;
        ::g_detail_placed_tile[::detail_tile_key(ptx, ptz)].push_back(key);
        ++::g_detail_rm_serial[::detail_tile_key(ptx, ptz)];
        ::g_detail_rm_any.store(true);
        ::g_detail_placed_any.store(true);
    }
    out["key"] = key;
    out["tx"] = ptx;
    out["tz"] = ptz;
    out["lo"] = Vector3i(std::min(p.ax, p.sx), std::min(p.ap, p.sp), std::min(p.az, p.sz));
    out["hi"] = Vector3i(std::max(p.ax, p.sx), std::max(p.ap, p.sp), std::max(p.az, p.sz));
    out["stands"] = ::placed_stands(p);
    return out;
}
PackedFloat32Array BrickTerrain::get_detail_placed() {
    PackedFloat32Array out;
    std::lock_guard<std::mutex> lk(::g_detail_rm_lock);
    for (const auto &kv : ::g_detail_placed) {
        const ::PlacedDetail &p = kv.second;
        out.push_back((float)p.kind);
        for (int i = 0; i < 12; ++i) {
            out.push_back(p.b[i]);
        }
        out.push_back(p.b[12]);
        out.push_back(p.b[13]);
        out.push_back(p.b[14]);
    }
    return out;
}
void BrickTerrain::set_detail_placed(PackedFloat32Array data) {
    {
        std::lock_guard<std::mutex> lk(::g_detail_rm_lock);
        ::g_detail_placed.clear();
        ::g_detail_placed_tile.clear();
    }
    for (int64_t i = 0; i + 16 <= data.size(); i += 16) {
        const float *f = data.ptr() + i;
        const Vector3 X(f[1], f[5], f[9]), Y(f[2], f[6], f[10]), Z(f[3], f[7], f[11]), o(f[4], f[8], f[12]);
        place_detail((int)f[0], X, Y, Z, o, Color(f[13], f[14], f[15], 1.0f));
    }
    {
        std::lock_guard<std::mutex> lk(::g_detail_rm_lock);
        ::g_detail_placed_any.store(!::g_detail_placed.empty());
    }
    brick::bump_field_version();   // every tile baked again with them
}
PackedFloat32Array BrickTerrain::take_placed_in(Vector3i lo, Vector3i hi) {
    PackedFloat32Array out;
    if (!::g_detail_placed_any.load(std::memory_order_relaxed)) {
        return out;
    }
    auto in_box = [&](int x, int y, int z) {
        return x >= lo.x && x <= hi.x && y >= lo.y && y <= hi.y && z >= lo.z && z <= hi.z;
    };
    std::vector<std::pair<int64_t, ::PlacedDetail>> near;
    {
        std::lock_guard<std::mutex> lk(::g_detail_rm_lock);
        for (int tz = brick::floor_div(lo.z - 1, TILE); tz <= brick::floor_div(hi.z + 1, TILE); ++tz) {
            for (int tx = brick::floor_div(lo.x - 1, TILE); tx <= brick::floor_div(hi.x + 1, TILE); ++tx) {
                auto it = ::g_detail_placed_tile.find(::detail_tile_key(tx, tz));
                if (it == ::g_detail_placed_tile.end()) {
                    continue;
                }
                for (int64_t k : it->second) {
                    const ::PlacedDetail &p = ::g_detail_placed.at(k);
                    if (in_box(p.ax, p.ap, p.az) || in_box(p.sx, p.sp, p.sz)) {
                        near.emplace_back(k, p);
                    }
                }
            }
        }
    }
    for (const auto &kp : near) {
        const ::PlacedDetail &p = kp.second;
        if (::placed_stands(p)) {
            continue;
        }
        if (remove_detail(kp.first, 0, 0) == 2) {
            const Vector3 q = ::detail_probe(p.kind, p.b);
            out.push_back((float)p.kind);
            out.push_back(q.x);
            out.push_back(q.y);
            out.push_back(q.z);
        }
    }
    return out;
}
PackedInt64Array BrickTerrain::get_detail_removed() {
    PackedInt64Array out;
    std::lock_guard<std::mutex> lk(::g_detail_rm_lock);
    for (int64_t k : ::g_detail_rm) {
        out.push_back(k);
    }
    return out;
}
void BrickTerrain::set_detail_removed(PackedInt64Array keys) {
    {
        std::lock_guard<std::mutex> lk(::g_detail_rm_lock);
        ::g_detail_rm.clear();
        ::g_detail_rm_serial.clear();
        for (int64_t i = 0; i < keys.size(); ++i) {
            ::g_detail_rm.insert(keys[i]);
        }
        ::g_detail_rm_any.store(!::g_detail_rm.empty());
    }
    brick::bump_field_version();   // every tile baked again without them
}
bool BrickTerrain::get_edge_slopes() { return brick::g_edge_slopes; }
bool BrickTerrain::get_slope_pieces() { return brick::g_slope_pieces; }
void BrickTerrain::set_bond_top(bool on) {
    brick::g_bond_top = on;
    brick::bump_field_version();
}
bool BrickTerrain::get_bond_top() { return brick::g_bond_top; }

/// How far every edge of a terrain LOD piece hangs down: the detail tiles'
/// outer skirt, a coarse block's edge walls and a smooth block's skirt. Deep
/// enough to cover the step between two levels on the steepest ground the
/// field makes over one coarse cell (Terrain.md 19.15).
constexpr float EDGE_SKIRT_M = 4.0f * BRICK_M;

/// A coarse block's edge skirt, scaled to its sample spacing (19.17): the
/// next ring out samples twice as far apart, and on a 45-degree hill two
/// samples that far apart differ by that much in height. 1.68 m fixed left
/// gaps at every blocky-to-smooth and smooth-to-smooth border on steep ground.
static inline float coarse_skirt_m(int step) {
    return std::max(EDGE_SKIRT_M, 2.0f * (float)step * STUD_M);
}
void BrickTerrain::set_coarse_smooth_step(int step) { g_coarse_smooth_step = std::max(step, 0); }
void BrickTerrain::set_coarse_plain(bool on) { g_coarse_plain = on; }
bool BrickTerrain::get_coarse_plain() { return g_coarse_plain; }
int BrickTerrain::get_coarse_smooth_step() { return g_coarse_smooth_step; }

void BrickTerrain::set_generator(int mode) {
    brick::gen_params();   // built here, on the main thread, not first by a worker
    brick::set_gen_mode(mode);
    brick::fit_world_changed();
    brick::bump_field_version();
    brick::cave_sight_world_changed();
}
int BrickTerrain::get_generator() { return brick::gen_mode(); }
void BrickTerrain::set_gen_params(Dictionary params) {
    brick::gen_params_from_dict(params);
    brick::fit_world_changed();
    brick::bump_field_version();
    brick::cave_sight_world_changed();
}
Dictionary BrickTerrain::get_gen_params() { return brick::gen_params_to_dict(); }
void BrickTerrain::reset_gen_params() {
    brick::reset_gen_params();
    brick::fit_world_changed();
    brick::bump_field_version();
    brick::cave_sight_world_changed();
}
int BrickTerrain::biome_at(int x, int z) {
    return brick::biome_column(g_field.seed, x, z).biome;
}
PackedStringArray BrickTerrain::biome_names() { return brick::biome_names(); }
int BrickTerrain::cave_biome_at(int x, int yb, int z) {
    const brick::GenParams &p = brick::gen_params();
    const brick::BColumn c = brick::biome_column(p, g_field.seed, x, z);
    return brick::cave_biome_at(p, c, g_field.seed, x, yb, z);
}
PackedStringArray BrickTerrain::cave_biome_names() { return brick::cave_biome_names(); }
void BrickTerrain::set_design(Dictionary design) {
    brick::set_gen_design(brick::design_from_dict(design));
    brick::fit_world_changed();
    brick::bump_field_version();
    brick::cave_sight_world_changed();
}
Dictionary BrickTerrain::default_gen_params() { return brick::gen_params_to_dict(brick::default_gen_params()); }
bool BrickTerrain::standing_water(int x, int z) {
    return brick::standing_water(brick::gen_params(), g_field.seed, x, z);
}
bool BrickTerrain::bridge_at(int x, int z) {
    const brick::GenParams &p = brick::gen_params();
    return p.design != nullptr && p.design->span_near(x, z) && brick::biome_column(g_field.seed, x, z).span > 0;
}
bool BrickTerrain::bridge_near(int x, int z) {
    const brick::GenParams &p = brick::gen_params();
    return p.design != nullptr && p.design->span_near(x, z);
}
bool BrickTerrain::dug_open_at(int x, int z) {
    const brick::GenParams &p = brick::gen_params();
    const brick::BColumn c = brick::biome_column(g_field.seed, x, z);
    return p.design != nullptr && c.dtunnel
            && p.design->dug(((float)x + 0.5f) * STUD_M, ((float)c.sb + 0.5f) * BRICK_M, ((float)z + 0.5f) * STUD_M) > 0;
}
bool BrickTerrain::trail_at(int x, int z) { return brick::biome_column(g_field.seed, x, z).trail; }
int BrickTerrain::river_at(int x, int z) {
    return brick::river_level_at(brick::gen_params(), g_field.seed, x, z);
}
int BrickTerrain::rill_at(int x, int z) {
    return brick::rill_at(brick::gen_params(), g_field.seed, x, z);
}
int BrickTerrain::warm_gen(int x, int z, int r) {
    return brick::warm_gen(brick::gen_params(), g_field.seed, x, z, r);
}
Dictionary BrickTerrain::gen_stalls() {
    int64_t v[8];
    brick::gen_stalls(v);
    Dictionary d;
    d["river_builds"] = v[0];
    d["river_ms"] = (double)v[1] / 1000.0;
    d["river_waits"] = v[2];
    d["river_wait_ms"] = (double)v[3] / 1000.0;
    d["rill_builds"] = v[4];
    d["rill_ms"] = (double)v[5] / 1000.0;
    d["rill_waits"] = v[6];
    d["rill_wait_ms"] = (double)v[7] / 1000.0;
    d["where"] = brick::gen_stalls_where();
    return d;
}
Dictionary BrickTerrain::river_stats(int x, int z) {
    return brick::river_stats(brick::gen_params(), g_field.seed, x, z);
}
void BrickTerrain::gen_stalls_reset() {
    brick::gen_stalls_reset();
}
int BrickTerrain::river_kind(int x, int z) {
    return brick::river_kind(brick::gen_params(), g_field.seed, x, z);
}
Vector3i BrickTerrain::sky_island_at(int x, int z) {
    // No island reaches here: said without making the column, whose rills
    // are a 256-stud patch (~42 ms the first time, 2026-12-22) -- asked over
    // a wide area it took minutes. At the 2x2's middle, the point sky_column
    // measures from, so the answer is the column's own. Where one may reach,
    // the column is asked whole: its rills can move the bottom of an island
    // hanging low over them.
    if (!brick::sky_near(brick::gen_params(), g_field.seed, (x & ~1) + 1, (z & ~1) + 1)) {
        return Vector3i();
    }
    const brick::BColumn c = brick::biome_column(g_field.seed, x, z);
    return c.sky_n > 0 ? Vector3i(c.sky_n, c.sky_lo[c.sky_n - 1], c.sky_hi[c.sky_n - 1]) : Vector3i();
}
PackedByteArray BrickTerrain::gen_preview(int64_t seed, Dictionary params, int cx, int cz, int w,
        int h, int step, int mode) {
    return brick::gen_preview((uint32_t)(seed & 0xffffffff), params, cx, cz, w, h, step, mode);
}

/// A coarse block as a SMOOTH grid: one vertex a sample, heights at the
/// sample, a colour and a material a vertex. Neighbouring blocks sample the
/// same corners on their shared edge, so they meet exactly; a skirt round the
/// edge hides the join against a blocky neighbour, whose tops sit at the MAX
/// of a cell and so can stand above this edge.
/// PLAIN FAR GROUND (Docs/TerrainGen2.md 22): the rings past the first (a
/// step of g_coarse_smooth_step or more) when g_coarse_plain is on -- the
/// mine world's. A smooth sheet: heights from the columns' noise alone
/// (far_plain_top: no brick-exact top, no course snapping), a smooth normal
/// at every corner from the heights round it (sampled one step past the
/// block, so neighbours agree), one colour a cell. CUSTOM0.g = PLAIN_FAR_G:
/// under the shader's far rules (no flat lighting, no ramp shade, no course
/// lines), lit as ground.
constexpr uint8_t PLAIN_FAR_G = 32;

static Dictionary build_coarse_plain(int tx0, int tz0, int span, int step, uint64_t t0) {
    const NoRills no_rills;
    const uint32_t seed = g_field.seed;
    const int W = span * TILE;
    const int N = std::max(W / step, 1);
    const int gx0 = tx0 * TILE;
    const int gz0 = tz0 * TILE;
    // Corner heights with a ring of one sample round the block (the normals).
    const int V = N + 3;
    std::vector<float> hq((size_t)V * V);
    for (int cz = -1; cz <= N + 1; ++cz) {
        for (int cx = -1; cx <= N + 1; ++cx) {
            hq[(size_t)(cx + 1) + (size_t)V * (cz + 1)] = far_plain_top(seed, gx0 + cx * step, gz0 + cz * step);
        }
    }
    auto Hr = [&](int cx, int cz) -> float & { return hq[(size_t)(cx + 1) + (size_t)V * (cz + 1)]; };
    // Rivers and network lakes (TerrainGen2.md 19): the cell's colour, and its
    // corners down to the water.
    std::vector<uint8_t> wet((size_t)N * N, 0);
    std::vector<Color> wet_col((size_t)N * N);
    for (int cz = 0; cz < N; ++cz) {
        for (int cx = 0; cx < N; ++cx) {
            const int px = gx0 + cx * step + step / 2;
            const int pz = gz0 + cz * step + step / 2;
            float water_m = INFINITY;
            const Color c = far_river_tint(px, pz, step, Color(-1.0f, 0.0f, 0.0f, 1.0f), &water_m);
            if (c.r < 0.0f) {
                continue;
            }
            wet[(size_t)cx + (size_t)N * cz] = 1;
            wet_col[(size_t)cx + (size_t)N * cz] = c;
            if (std::isfinite(water_m)) {
                for (int k = 0; k < 4; ++k) {
                    float &h = Hr(cx + (k & 1), cz + (k >> 1));
                    h = std::min(h, water_m);
                }
            }
        }
    }
    const float cs = (float)step * STUD_M;
    auto normal_at = [&](int cx, int cz) {
        const float dx = (Hr(cx + 1, cz) - Hr(cx - 1, cz)) / (2.0f * cs);
        const float dz = (Hr(cx, cz + 1) - Hr(cx, cz - 1)) / (2.0f * cs);
        return Vector3(-dx, 1.0f, -dz).normalized();
    };
    MeshBuf m;
    const Vector2 no_seam(0.0f, 0.0f);
    std::vector<Color> ccol((size_t)N * N);
    std::vector<uint8_t> cmat((size_t)N * N);
    for (int cz = 0; cz < N; ++cz) {
        for (int cx = 0; cx < N; ++cx) {
            const int px = gx0 + cx * step + step / 2;
            const int pz = gz0 + cz * step + step / 2;
            int mat = MAT_GRASS;
            far_plain_top(seed, px, pz, &mat);
            const int painted = layer_colour(px, pz);
            Color col = brick::green_patch(filament_colour(painted != 0xFF ? painted : material_filament(mat)),
                    g_field.seed, px, pz);
            if (wet[(size_t)cx + (size_t)N * cz]) {
                const Color w = wet_col[(size_t)cx + (size_t)N * cz];
                col = Color(w.r, w.g, w.b, col.a);
            }
            if (!sun_reaches(px, pz)) {
                col = Color(col.r * SUN_SHADE, col.g * SUN_SHADE, col.b * SUN_SHADE, col.a);
            }
            col.a = 0.0f;   // takes no studs
            ccol[(size_t)cx + (size_t)N * cz] = col;
            cmat[(size_t)cx + (size_t)N * cz] = (uint8_t)mat;
            const float x0 = (float)cx * cs, x1 = x0 + cs;
            const float z0 = (float)cz * cs, z1 = z0 + cs;
            const int ix[4] = { cx, cx + 1, cx + 1, cx }, iz[4] = { cz, cz, cz + 1, cz + 1 };
            const float vx[4] = { x0, x1, x1, x0 }, vz[4] = { z0, z0, z1, z1 };
            const int base = m.verts.size();
            for (int k = 0; k < 4; ++k) {
                const Vector3 v(vx[k], Hr(ix[k], iz[k]), vz[k]);
                m.verts.push_back(v);
                m.normals.push_back(normal_at(ix[k], iz[k]));
                m.colours.push_back(col);
                m.uvs.push_back(Vector2(v.x, v.z));
                m.uv2s.push_back(no_seam);
                m.custom0.push_back((uint8_t)mat);
                m.custom0.push_back(PLAIN_FAR_G);
                m.custom0.push_back(0);
                m.custom0.push_back(255);
            }
            m.indices.push_back(base); m.indices.push_back(base + 1); m.indices.push_back(base + 2);
            m.indices.push_back(base); m.indices.push_back(base + 2); m.indices.push_back(base + 3);
        }
    }
    // The skirt round the block's edge, facing out of it (19.17/19.18).
    const float drop = coarse_skirt_m(step);
    auto skirt = [&](int ax, int az, int bx, int bz, int ccx, int ccz, const Vector3 &out) {
        const Vector3 pa((float)ax * cs, Hr(ax, az), (float)az * cs);
        const Vector3 pb((float)bx * cs, Hr(bx, bz), (float)bz * cs);
        const size_t c = (size_t)ccx + (size_t)N * ccz;
        m.material = cmat[c];
        m.raw_quad(out, ccol[c], no_seam,
            Vector3(pb.x, pb.y - drop, pb.z), Vector3(pa.x, pa.y - drop, pa.z), pa, pb,
            Vector2(0, drop), Vector2(cs, drop), Vector2(cs, 0), Vector2(0, 0));
        const int n = m.custom0.size();
        for (int k = 0; k < 4; ++k) {
            m.custom0.set(n - 16 + k * 4 + 1, PLAIN_FAR_G);
        }
    };
    for (int k = 0; k < N; ++k) {
        skirt(k + 1, 0, k, 0, k, 0, Vector3(0, 0, -1));
        skirt(k, N, k + 1, N, k, N - 1, Vector3(0, 0, 1));
        skirt(0, k, 0, k + 1, 0, k, Vector3(-1, 0, 0));
        skirt(N, k + 1, N, k, N - 1, k, Vector3(1, 0, 0));
    }
    Array mesh;
    mesh.resize(Mesh::ARRAY_MAX);
    mesh[Mesh::ARRAY_VERTEX] = m.verts;
    mesh[Mesh::ARRAY_NORMAL] = m.normals;
    mesh[Mesh::ARRAY_COLOR] = m.colours;
    mesh[Mesh::ARRAY_TEX_UV] = m.uvs;
    mesh[Mesh::ARRAY_TEX_UV2] = m.uv2s;
    mesh[Mesh::ARRAY_INDEX] = m.indices;
    mesh[Mesh::ARRAY_CUSTOM0] = m.custom0;
    Dictionary out;
    out["mesh"] = mesh;
    out["triangle_count"] = m.indices.size() / 3;
    out["smooth"] = true;
    out["build_ms"] = (double)(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
    return out;
}

static Dictionary build_coarse_smooth(int tx0, int tz0, int span, int step, uint64_t t0) {
    const NoRills no_rills;   // a far cell cannot show a rill (TerrainGen2.md 6b)
    // SMOOTH FAR GROUND THAT READS AS BRICK (Terrain.md 19.20):
    //   * corner heights snapped to a brick COURSE, so gentle ground is flat
    //     shelves joined by short ramps -- terraces, not a rubber sheet;
    //   * each cell its OWN four vertices, so its colour and material are one
    //     flat patch with a hard edge, like a blocky cell, not blended blobs
    //     (same triangles; four vertices a cell instead of one). Neighbours
    //     read the same corner heights, so the surface has no cracks;
    //   * the shader lights each triangle flat, so a shelf is a brick top and a
    //     ramp is a step face.
    const int W = span * TILE;
    const int N = std::max(W / step, 1);
    const int gx0 = tx0 * TILE;
    const int gz0 = tz0 * TILE;
    const int V = N + 1;
    std::vector<float> hq((size_t)V * V);
    for (int cz = 0; cz <= N; ++cz) {
        for (int cx = 0; cx <= N; ++cx) {
            const float h = (float)(ground_plate(gx0 + cx * step, gz0 + cz * step) + 1) * PLATE_M;
            hq[(size_t)cx + (size_t)V * cz] = std::round(h / BRICK_M) * BRICK_M;
        }
    }
    // River and network-lake cells first (TerrainGen2.md 19): their corners
    // down to the water, so the channel is a valley the neighbours slope
    // into, not a blue shelf at the banks' height.
    std::vector<uint8_t> wet((size_t)N * N, 0);
    std::vector<Color> wet_col((size_t)N * N);
    for (int cz = 0; cz < N; ++cz) {
        for (int cx = 0; cx < N; ++cx) {
            const int px = gx0 + cx * step + step / 2;
            const int pz = gz0 + cz * step + step / 2;
            float water_m = INFINITY;
            const Color probe(-1.0f, 0.0f, 0.0f, 1.0f);
            const Color c = far_river_tint(px, pz, step, probe, &water_m);
            if (c.r < 0.0f) {
                continue;
            }
            wet[(size_t)cx + (size_t)N * cz] = 1;
            wet_col[(size_t)cx + (size_t)N * cz] = c;
            if (std::isfinite(water_m)) {
                const float w = std::round(water_m / BRICK_M) * BRICK_M;
                for (int k = 0; k < 4; ++k) {
                    float &h = hq[(size_t)(cx + (k & 1)) + (size_t)V * (cz + (k >> 1))];
                    h = std::min(h, w);
                }
            }
        }
    }
    auto H = [&](int cx, int cz) { return hq[(size_t)cx + (size_t)V * cz]; };
    const float cs = (float)step * STUD_M;
    MeshBuf m;
    const Vector2 no_seam(0.0f, 0.0f);
    std::vector<Color> ccol((size_t)N * N);
    std::vector<uint8_t> cmat((size_t)N * N);
    for (int cz = 0; cz < N; ++cz) {
        for (int cx = 0; cx < N; ++cx) {
            // The cell's own colour and material, from its middle.
            const int px = gx0 + cx * step + step / 2;
            const int pz = gz0 + cz * step + step / 2;
            const int mat = g_field.material_at(px, pz,
                    floor_div(ground_plate(px, pz), PLATES_PER_CELL));
            const int painted = layer_colour(px, pz);
            Color col = brick::green_patch(filament_colour(painted != 0xFF ? painted : material_filament(mat)),
                    g_field.seed, px, pz);
            if (wet[(size_t)cx + (size_t)N * cz]) {
                const Color w = wet_col[(size_t)cx + (size_t)N * cz];
                col = Color(w.r, w.g, w.b, col.a);
            }
            if (!sun_reaches(px, pz)) {
                col = Color(col.r * SUN_SHADE, col.g * SUN_SHADE, col.b * SUN_SHADE, col.a);
            }
            col.a = 0.0f;   // takes no studs
            ccol[(size_t)cx + (size_t)N * cz] = col;
            cmat[(size_t)cx + (size_t)N * cz] = (uint8_t)mat;
            const float x0 = (float)cx * cs, x1 = x0 + cs;
            const float z0 = (float)cz * cs, z1 = z0 + cs;
            const Vector3 v[4] = {
                Vector3(x0, H(cx, cz), z0), Vector3(x1, H(cx + 1, cz), z0),
                Vector3(x1, H(cx + 1, cz + 1), z1), Vector3(x0, H(cx, cz + 1), z1),
            };
            // The cell's REAL slope as its vertex normal. The shader lights it
            // flat anyway, but shadow bias reads the vertex normal: "up" on a
            // steep ramp was shadow acne, a speckle along every seam (19.21).
            Vector3 cn = (v[2] - v[0]).cross(v[1] - v[3]);
            cn = cn.y < 0.0f ? -cn : cn;
            cn = cn.length_squared() > 1e-8f ? cn.normalized() : Vector3(0, 1, 0);
            const int base = m.verts.size();
            for (int k = 0; k < 4; ++k) {
                m.verts.push_back(v[k]);
                m.normals.push_back(cn);
                m.colours.push_back(col);
                m.uvs.push_back(Vector2(v[k].x, v[k].z));
                m.uv2s.push_back(no_seam);
                m.custom0.push_back((uint8_t)mat);
                m.custom0.push_back(255);   // G: smooth far ground
                m.custom0.push_back(0);
                m.custom0.push_back(255);
            }
            m.indices.push_back(base); m.indices.push_back(base + 1); m.indices.push_back(base + 2);
            m.indices.push_back(base); m.indices.push_back(base + 2); m.indices.push_back(base + 3);
        }
    }
    // The skirt round the block's edge, facing out of it (19.17/19.18).
    const float drop = coarse_skirt_m(step);
    auto skirt = [&](int ax, int az, int bx, int bz, int ccx, int ccz, const Vector3 &out) {
        const Vector3 pa((float)ax * cs, H(ax, az), (float)az * cs);
        const Vector3 pb((float)bx * cs, H(bx, bz), (float)bz * cs);
        const size_t c = (size_t)ccx + (size_t)N * ccz;
        m.material = cmat[c];
        m.raw_quad(out, ccol[c], no_seam,
            Vector3(pb.x, pb.y - drop, pb.z), Vector3(pa.x, pa.y - drop, pa.z), pa, pb,
            Vector2(0, drop), Vector2(cs, drop), Vector2(cs, 0), Vector2(0, 0));
        // raw_quad wrote CUSTOM0.g = 0: flag these as smooth far ground too.
        const int n = m.custom0.size();
        for (int k = 0; k < 4; ++k) {
            m.custom0.set(n - 16 + k * 4 + 1, 255);
        }
    };
    for (int k = 0; k < N; ++k) {
        skirt(k + 1, 0, k, 0, k, 0, Vector3(0, 0, -1));
        skirt(k, N, k + 1, N, k, N - 1, Vector3(0, 0, 1));
        skirt(0, k, 0, k + 1, 0, k, Vector3(-1, 0, 0));
        skirt(N, k + 1, N, k, N - 1, k, Vector3(1, 0, 0));
    }
    Array mesh;
    mesh.resize(Mesh::ARRAY_MAX);
    mesh[Mesh::ARRAY_VERTEX] = m.verts;
    mesh[Mesh::ARRAY_NORMAL] = m.normals;
    mesh[Mesh::ARRAY_COLOR] = m.colours;
    mesh[Mesh::ARRAY_TEX_UV] = m.uvs;
    mesh[Mesh::ARRAY_TEX_UV2] = m.uv2s;
    mesh[Mesh::ARRAY_INDEX] = m.indices;
    mesh[Mesh::ARRAY_CUSTOM0] = m.custom0;
    Dictionary out;
    out["mesh"] = mesh;
    out["triangle_count"] = m.indices.size() / 3;
    out["smooth"] = true;
    out["build_ms"] = (double)(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
    return out;
}

Dictionary BrickTerrain::build_far_island(int tx, int tz, int step) {
    const uint64_t t0 = Time::get_singleton()->get_ticks_usec();
    Dictionary out;
    out["mesh"] = Array();
    step = std::min(std::max(step, 1), TILE);
    const brick::GenParams &p = brick::gen_params();
    const uint32_t seed = g_field.seed;
    const int x0 = tx * TILE, z0 = tz * TILE;
    if (!island_pieces() || !biomes_on() || !brick::sky_near_rect(p, seed, x0 - step, z0 - step, x0 + TILE + step, z0 + TILE + step)) {
        out["triangle_count"] = 0;
        return out;
    }
    const brick::NoRills no_rills;
    // Samples one past the tile each way, so a side knows its neighbour.
    const int N = TILE / step;
    const int M = N + 2;
    std::vector<int> lo((size_t)M * M, INT_MAX), hi((size_t)M * M, INT_MIN);
    std::vector<uint8_t> top((size_t)M * M, 0), stone((size_t)M * M, 0);
    bool any = false;
    for (int j = 0; j < M; ++j) {
        for (int i = 0; i < M; ++i) {
            int x = x0 + (i - 1) * step + step / 2, z = z0 + (j - 1) * step + step / 2;
            // A bridge is narrower than a far cell: any of it in the cell is it.
            if (step > 2 && p.design != nullptr
                    && p.design->span_near_rect(x - step / 2, z - step / 2, x + step / 2, z + step / 2)) {
                for (int q = 0; q < 64; ++q) {
                    const int sx = x - step / 2 + (q % 8) * step / 8, sz = z - step / 2 + (q / 8) * step / 8;
                    if (p.design->span_near(sx, sz) && brick::biome_column(seed, sx, sz).span > 0) {
                        x = sx;
                        z = sz;
                        break;
                    }
                }
            }
            if (!brick::sky_near(p, seed, x, z)) continue;
            const brick::BColumn c = brick::biome_column(seed, x, z);
            if (c.sky_n <= 0) continue;
            // (A bridge's deck, not the rail over it, when no island is.)
            const int k = c.sky_n == c.span ? 0 : c.sky_n - 1;
            const size_t a = (size_t)i + (size_t)M * j;
            lo[a] = c.sky_lo[k];
            hi[a] = c.sky_hi[k];
            top[a] = c.sky_top[k];
            stone[a] = c.sky_stone[k];
            any = any || (i > 0 && j > 0 && i <= N && j <= N);
        }
    }
    if (!any) {
        out["triangle_count"] = 0;
        return out;
    }
    MeshBuf m;
    const float cs = (float)step * STUD_M;
    const Vector2 face(0.0f, 0.0f);
    auto col_of = [](int mat) { return filament_colour(material_filament(mat)); };
    struct Dir { int dx, dz; Vector3 n; };
    const Dir dirs[4] = {
        { 0, -1, Vector3(0, 0, -1) }, { 0, 1, Vector3(0, 0, 1) },
        { -1, 0, Vector3(-1, 0, 0) }, { 1, 0, Vector3(1, 0, 0) },
    };
    for (int j = 1; j <= N; ++j) {
        for (int i = 1; i <= N; ++i) {
            const size_t a = (size_t)i + (size_t)M * j;
            if (hi[a] < lo[a]) continue;
            const float yt = (float)(hi[a] + 1) * BRICK_M, yb = (float)lo[a] * BRICK_M;
            const float xa = (float)(i - 1) * cs, xb = xa + cs, za = (float)(j - 1) * cs, zb = za + cs;
            const Color ct = col_of(top[a]), cu = col_of(stone[a]);
            m.material = top[a];
            m.raw_quad(Vector3(0, 1, 0), ct, face,
                Vector3(xa, yt, za), Vector3(xb, yt, za), Vector3(xb, yt, zb), Vector3(xa, yt, zb),
                Vector2(0, 0), Vector2(cs, 0), Vector2(cs, cs), Vector2(0, cs));
            m.material = stone[a];
            m.raw_quad(Vector3(0, -1, 0), cu, face,
                Vector3(xa, yb, zb), Vector3(xb, yb, zb), Vector3(xb, yb, za), Vector3(xa, yb, za),
                Vector2(0, 0), Vector2(cs, 0), Vector2(cs, cs), Vector2(0, cs));
            for (const Dir &d : dirs) {
                const size_t b = (size_t)(i + d.dx) + (size_t)M * (j + d.dz);
                // The open spans of this box's side: above and below the
                // neighbour's box (all of it with no neighbour).
                float spans[2][2];
                int ns = 0;
                if (hi[b] < lo[b]) {
                    spans[ns][0] = yb; spans[ns][1] = yt; ++ns;
                } else {
                    const float nt = (float)(hi[b] + 1) * BRICK_M, nb = (float)lo[b] * BRICK_M;
                    if (nt < yt) { spans[ns][0] = std::max(nt, yb); spans[ns][1] = yt; ++ns; }
                    if (nb > yb) { spans[ns][0] = yb; spans[ns][1] = std::min(nb, yt); ++ns; }
                }
                Vector3 pa, pb;
                if (d.dz == -1) { pa = Vector3(xa, 0, za); pb = Vector3(xb, 0, za); }
                else if (d.dz == 1) { pa = Vector3(xb, 0, zb); pb = Vector3(xa, 0, zb); }
                else if (d.dx == -1) { pa = Vector3(xa, 0, zb); pb = Vector3(xa, 0, za); }
                else { pa = Vector3(xb, 0, za); pb = Vector3(xb, 0, zb); }
                for (int s = 0; s < ns; ++s) {
                    const float y0 = spans[s][0], y1 = spans[s][1];
                    if (y1 <= y0 + 1e-4f) continue;
                    // The top course's side in the top's colour, the rest stone.
                    const bool rim = y1 >= yt - 1e-4f && y0 >= yt - BRICK_M - 1e-4f;
                    m.material = rim ? top[a] : stone[a];
                    m.raw_quad(d.n, rim ? ct : cu, face,
                        Vector3(pa.x, y0, pa.z), Vector3(pb.x, y0, pb.z),
                        Vector3(pb.x, y1, pb.z), Vector3(pa.x, y1, pa.z),
                        Vector2(0, y1 - y0), Vector2(cs, y1 - y0), Vector2(cs, 0), Vector2(0, 0));
                }
            }
        }
    }
    for (int k = 1; k < m.custom0.size(); k += 4) {
        m.custom0.set(k, 128);   // far blocky ground's shading (build_coarse)
    }
    Array mesh;
    if (!m.verts.is_empty()) {
        mesh.resize(Mesh::ARRAY_MAX);
        mesh[Mesh::ARRAY_VERTEX] = m.verts;
        mesh[Mesh::ARRAY_NORMAL] = m.normals;
        mesh[Mesh::ARRAY_COLOR] = m.colours;
        mesh[Mesh::ARRAY_TEX_UV] = m.uvs;
        mesh[Mesh::ARRAY_TEX_UV2] = m.uv2s;
        mesh[Mesh::ARRAY_INDEX] = m.indices;
        mesh[Mesh::ARRAY_CUSTOM0] = m.custom0;
    }
    out["mesh"] = mesh;
    out["triangle_count"] = m.indices.size() / 3;
    out["build_ms"] = (double)(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
    return out;
}

Dictionary BrickTerrain::build_coarse(int tx0, int tz0, int span, int step) {
    const brick::NoRills no_rills;   // a far cell cannot show a rill (TerrainGen2.md 6b)
    const uint64_t t0 = Time::get_singleton()->get_ticks_usec();
    span = std::max(span, 1);
    step = std::max(step, 1);
    if (g_coarse_smooth_step > 0 && step >= g_coarse_smooth_step) {
        if (g_coarse_plain && biomes_on()) {
            return build_coarse_plain(tx0, tz0, span, step, t0);
        }
        return build_coarse_smooth(tx0, tz0, span, step, t0);
    }

    const int W = span * TILE;          // studs across the block
    const int N = std::max(W / step, 1); // coarse cells across the block
    const int gx0 = tx0 * TILE;
    const int gz0 = tz0 * TILE;

    // Corner heights, one sample every `step` studs. Sampling the CORNERS
    // rather than the middle means two neighbouring blocks read the same
    // number on their shared edge and cannot disagree about where the
    // ground is.
    std::vector<float> corner((size_t)(N + 1) * (N + 1));
    for (int cz = 0; cz <= N; ++cz) {
        for (int cx = 0; cx <= N; ++cx) {
            const int gx = gx0 + cx * step;
            const int gz = gz0 + cz * step;
            corner[(size_t)cx + (size_t)(N + 1) * cz] =
                    (float)(ground_plate(gx, gz) + 1) * PLATE_M;
        }
    }

    // The MAX of a cell's four corners, not the mean. A coarse cell stands
    // in for up to step^2 columns and the tallest of them is what the
    // silhouette should follow; averaging sinks the mesh into the hills and
    // the near tier pokes through the join.
    std::vector<float> cell((size_t)N * N);
    for (int cz = 0; cz < N; ++cz) {
        for (int cx = 0; cx < N; ++cx) {
            const float a = corner[(size_t)cx + (size_t)(N + 1) * cz];
            const float b = corner[(size_t)(cx + 1) + (size_t)(N + 1) * cz];
            const float c = corner[(size_t)(cx + 1) + (size_t)(N + 1) * (cz + 1)];
            const float d = corner[(size_t)cx + (size_t)(N + 1) * (cz + 1)];
            // The MIN of the four corners, not the max (Terrain.md 19.15). A
            // coarse cell stands in for up to step^2 columns, and the max
            // put it ABOVE the detailed ground at every border -- a step up
            // into the far tier, with a slit of water or sky under it. At or
            // below, the nearer level's skirt covers the join from above.
            cell[(size_t)cx + (size_t)N * cz] = std::min(std::min(a, b), std::min(c, d));
        }
    }

    MeshBuf m;
    const float cs = (float)step * STUD_M;
    const Vector2 face(0.0f, 0.0f);   // no piece, so no seam and no perimeter

    // Each cell's colour and material first, so neighbours can be compared:
    // runs of cells that agree are drawn as ONE quad (Terrain.md 19.18).
    std::vector<Color> ccol((size_t)N * N);
    std::vector<uint8_t> cmat((size_t)N * N);
    for (int cz = 0; cz < N; ++cz) {
        for (int cx = 0; cx < N; ++cx) {
            const int px = gx0 + cx * step + step / 2;
            const int pz = gz0 + cz * step + step / 2;
            const int mat = g_field.material_at(px, pz,
                    floor_div(ground_plate(px, pz), PLATES_PER_CELL));
            const int painted_c = layer_colour(px, pz);
            Color col = brick::green_patch(filament_colour(painted_c != 0xFF ? painted_c : material_filament(mat)),
                    g_field.seed, px, pz);
            float water_m = INFINITY;
            col = far_river_tint(px, pz, step, col, &water_m);
            float &ch = cell[(size_t)cx + (size_t)N * cz];
            ch = std::min(ch, water_m);
            if (!sun_reaches(px, pz)) {
                col = Color(col.r * SUN_SHADE, col.g * SUN_SHADE, col.b * SUN_SHADE, col.a);
            }
            ccol[(size_t)cx + (size_t)N * cz] = col;
            cmat[(size_t)cx + (size_t)N * cz] = (uint8_t)mat;
        }
    }
    auto Y = [&](int cx, int cz) { return cell[(size_t)cx + (size_t)N * cz]; };
    auto same = [&](int a, int b) {
        return cell[a] == cell[b] && cmat[a] == cmat[b] && ccol[a] == ccol[b];
    };
    // The height a cell's side drops to: the neighbour, or at the block's
    // edge a skirt deep enough to meet the next level.
    auto drop_to = [&](int cx, int cz, int dx, int dz) {
        const int nx = cx + dx, nz = cz + dz;
        if (nx < 0 || nz < 0 || nx >= N || nz >= N) {
            return Y(cx, cz) - coarse_skirt_m(step);
        }
        return Y(nx, nz);
    };
    auto is_edge = [&](int cx, int cz, int dx, int dz) {
        const int nx = cx + dx, nz = cz + dz;
        return nx < 0 || nz < 0 || nx >= N || nz >= N;
    };

    // TOPS: runs along X.
    for (int cz = 0; cz < N; ++cz) {
        int cx = 0;
        while (cx < N) {
            const int a = cx + N * cz;
            int e = cx + 1;
            while (e < N && same(a, e + N * cz)) {
                ++e;
            }
            const float y = cell[a];
            const float x0 = (float)cx * cs, x1 = (float)e * cs;
            const float z0 = (float)cz * cs, z1 = z0 + cs;
            m.material = cmat[a];
            m.raw_quad(Vector3(0, 1, 0), ccol[a], face,
                Vector3(x0, y, z0), Vector3(x1, y, z0),
                Vector3(x1, y, z1), Vector3(x0, y, z1),
                Vector2(0, 0), Vector2(x1 - x0, 0), Vector2(x1 - x0, cs), Vector2(0, cs));
            cx = e;
        }
    }

    // WALLS, one direction at a time, merged along the wall's own length
    // while the cells agree and drop to the same height. A block-EDGE wall is
    // a skirt over the next level and lit like ground (19.16); it faces out
    // of the block, which is the only side it can be seen from (19.18).
    struct Dir { int dx, dz; Vector3 n; };
    const Dir dirs[4] = {
        { 0, -1, Vector3(0, 0, -1) }, { 0, 1, Vector3(0, 0, 1) },
        { -1, 0, Vector3(-1, 0, 0) }, { 1, 0, Vector3(1, 0, 0) },
    };
    for (const Dir &d : dirs) {
        const bool along_x = d.dz != 0;   // a Z-facing wall runs along X
        for (int row = 0; row < N; ++row) {
            int k = 0;
            while (k < N) {
                const int cx = along_x ? k : row;
                const int cz = along_x ? row : k;
                const int a = cx + N * cz;
                const float y = cell[a];
                const float ny = drop_to(cx, cz, d.dx, d.dz);
                if (ny >= y - 1e-4f) {
                    ++k;
                    continue;
                }
                const bool edge = is_edge(cx, cz, d.dx, d.dz);
                int e = k + 1;
                while (e < N) {
                    const int ex = along_x ? e : row;
                    const int ez = along_x ? row : e;
                    const int b = ex + N * ez;
                    if (!same(a, b) || drop_to(ex, ez, d.dx, d.dz) != ny
                            || is_edge(ex, ez, d.dx, d.dz) != edge) {
                        break;
                    }
                    ++e;
                }
                // The wall's two ends, wound to face along d.n.
                const float lo = (float)k * cs, hi = (float)e * cs;
                Vector3 pa, pb;
                if (d.dz == -1) {
                    const float z = (float)cz * cs;
                    pa = Vector3(lo, 0, z); pb = Vector3(hi, 0, z);
                } else if (d.dz == 1) {
                    const float z = (float)(cz + 1) * cs;
                    pa = Vector3(hi, 0, z); pb = Vector3(lo, 0, z);
                } else if (d.dx == -1) {
                    const float x = (float)cx * cs;
                    pa = Vector3(x, 0, hi); pb = Vector3(x, 0, lo);
                } else {
                    const float x = (float)(cx + 1) * cs;
                    pa = Vector3(x, 0, lo); pb = Vector3(x, 0, hi);
                }
                const float len = hi - lo;
                m.material = cmat[a];
                (void)edge;
                m.raw_quad(d.n, ccol[a], face,
                    Vector3(pa.x, ny, pa.z), Vector3(pb.x, ny, pb.z),
                    Vector3(pb.x, y, pb.z), Vector3(pa.x, y, pa.z),
                    Vector2(0, y - ny), Vector2(len, y - ny),
                    Vector2(len, 0), Vector2(0, 0));
                k = e;
            }
        }
    }
    // CUSTOM0.g = 128: blocky FAR ground. The shader lights it by the same
    // rules as smooth far ground (tops full, steps darkened alike), so at the
    // LOD 1 / LOD 2 border only the shape changes, not the shading (19.21).
    for (int k = 1; k < m.custom0.size(); k += 4) {
        m.custom0.set(k, 128);
    }

    Array mesh;
    if (!m.verts.is_empty()) {
        mesh.resize(Mesh::ARRAY_MAX);
        mesh[Mesh::ARRAY_VERTEX] = m.verts;
        mesh[Mesh::ARRAY_NORMAL] = m.normals;
        mesh[Mesh::ARRAY_COLOR] = m.colours;
        mesh[Mesh::ARRAY_TEX_UV] = m.uvs;
        mesh[Mesh::ARRAY_TEX_UV2] = m.uv2s;
        mesh[Mesh::ARRAY_INDEX] = m.indices;
        mesh[Mesh::ARRAY_CUSTOM0] = m.custom0;
    }
    Dictionary out;
    out["mesh"] = mesh;
    out["triangle_count"] = m.indices.size() / 3;
    out["build_ms"] = (double)(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
    return out;
}

/// A slope's front: one plate above the lower ground (the LEGO lip), or ON it
/// for a one-plate fall (a cheese slope).
static float slope_front_at(float top, int fall) {
    const float lower = top - (float)fall * PLATE_M;
    return fall >= 2 ? lower + PLATE_M : lower;
}

/// The surface of a column at a point inside it, (fx, fz) its fraction across
/// the stud: the slope profile where it is a slope column, else its top. Pure
/// in the field (19.24), so a tile can ask it of its neighbour's columns.
static float column_surface(const TileSample &s, int lx, int lz, float fx, float fz) {
    const int i = TileSample::idx(lx, lz);
    const float top = (float)(s.tp[i] + 1) * PLATE_M;
    if (s.sl_r.empty() || s.sl_r[i] == 255) {
        return top;
    }
    const int r = s.sl_r[i];
    const float u = r == 1 ? fx : (r == 0 ? 1.0f - fx : (r == 3 ? fz : 1.0f - fz));
    const int len = s.sl_len[i];
    const float sv = (float)(len - 1 - s.sl_d[i]) + std::clamp(u, 0.0f, 1.0f);
    return slope_profile(sv, len, top, slope_front_at(top, s.sl_fall[i]), s.sl_fall[i] < 2);
}

Dictionary BrickTerrain::ray_ground(const Vector3 &from, const Vector3 &dir, double max_metres) {
    Dictionary out;
    const Vector3 d = dir.normalized();
    auto ground = [](const Vector3 &p) {
        return (double)(surface_plate((int)std::floor(p.x / STUD_M), (int)std::floor(p.z / STUD_M)) + 1)
                * (double)PLATE_M;
    };
    const double step = 0.5;
    for (double t = 0.0; t < max_metres; t += step) {
        const Vector3 p = from + d * (real_t)(t + step);
        if ((double)p.y > ground(p)) {
            continue;
        }
        double lo = t, hi = t + step;
        for (int i = 0; i < 5; ++i) {
            const double mid = (lo + hi) * 0.5;
            if ((double)(from + d * (real_t)mid).y <= ground(from + d * (real_t)mid)) {
                hi = mid;
            } else {
                lo = mid;
            }
        }
        const Vector3 at = from + d * (real_t)hi;
        out["position"] = Vector3(at.x, (real_t)ground(at), at.z);
        return out;
    }
    return out;
}

PackedFloat32Array BrickTerrain::water_floor_tile(int tx, int tz) {
    TileSample s;
    sample_tile(g_field, tx, tz, s);
    PackedFloat32Array out;
    out.resize(TILE * TILE);
    float *w = out.ptrw();
    for (int lz = 0; lz < TILE; ++lz) {
        for (int lx = 0; lx < TILE; ++lx) {
            w[lx + TILE * lz] = column_surface(s, lx, lz, 0.5f, 0.5f);
        }
    }
    return out;
}

/// The surface at a tile-local point in metres.
static float surface_point(const TileSample &s, float x, float z) {
    const float gx = x / STUD_M, gz = z / STUD_M;
    const int lx = (int)std::floor(gx), lz = (int)std::floor(gz);
    return column_surface(s, std::clamp(lx, -MARGIN, TILE + MARGIN - 1),
            std::clamp(lz, -MARGIN, TILE + MARGIN - 1), gx - (float)lx, gz - (float)lz);
}

/// A quad facing `want`, whatever order its corners came in.
static void quad_facing(MeshBuf &m, const Vector3 &want, const Color &col, const Vector2 &face,
        const Vector3 &a, const Vector3 &b, const Vector3 &d, const Vector3 &e,
        const Vector2 &ua, const Vector2 &ub, const Vector2 &ud, const Vector2 &ue) {
    // raw_quad's front face has its winding normal pointing AWAY from `n`.
    // Read from the DIAGONALS: a side wall that tapers to nothing at one end
    // has a degenerate first triangle, and reading that one flipped 312
    // triangles the wrong way (the probe's winding check).
    const Vector3 wn = (d - a).cross(e - b);
    if (wn.length_squared() < 1e-12f) {
        return;   // no area: nothing to draw
    }
    if (wn.dot(want) > 0.0f) {
        m.raw_quad(want, col, face, a, e, d, b, ua, ue, ud, ub);
    } else {
        m.raw_quad(want, col, face, a, b, d, e, ua, ub, ud, ue);
    }
}

/// One slope piece (19.22-19.24): its profiled top, its front lip where it
/// reaches the front, a back wall where the ground behind is lower, and each
/// side a wall down to lower ground or a CHEEK up to higher -- the filler that
/// plugs the gap between an angled top and its neighbour. Neighbours are read
/// from the pure column surface, so both sides of any edge agree. Every face
/// of a piece carries the piece's own UV frame, so its outline is drawn round
/// the whole piece, not round every segment.
static void emit_slope(MeshBuf &m, const TileSample &s, const Piece &p, const Color &col) {
    const int r = p.ramp;
    const int len = p.slope_len;
    const bool along_x = r < 2;
    const int width = along_x ? p.sz : p.sx;
    const int cnt = along_x ? p.sx : p.sz;
    const float s0 = (float)p.slope_s0, s1 = s0 + (float)cnt;
    const float top = (float)(p.top + 1) * PLATE_M;
    const float yf = slope_front_at(top, p.fall);
    const float yb = top - (float)std::max<int>(p.fall, PLATES_PER_CELL) * PLATE_M;
    const bool cheese = p.fall < 2;
    const float W = (float)width;
    // Profile station sv (0 = back of the whole slope) at local q across -> tile metres.
    auto P = [&](float sv, float q, float y) {
        const float k = sv - s0;   // cells from this piece's back edge
        float x, z;
        if (along_x) {
            x = r == 1 ? ((float)p.ox + k) * STUD_M : ((float)(p.ox + p.sx) - k) * STUD_M;
            z = ((float)p.oz + q) * STUD_M;
        } else {
            z = r == 3 ? ((float)p.oz + k) * STUD_M : ((float)(p.oz + p.sz) - k) * STUD_M;
            x = ((float)p.ox + q) * STUD_M;
        }
        return Vector3(x, y, z);
    };
    const Vector3 fall_n = along_x ? Vector3(r == 1 ? 1.0f : -1.0f, 0, 0)
                                   : Vector3(0, 0, r == 3 ? 1.0f : -1.0f);
    const Vector3 across_n = along_x ? Vector3(0, 0, 1) : Vector3(1, 0, 0);
    auto Y = [&](float sv) { return slope_profile(sv, len, top, yf, cheese); };
    // Stations: a curve bends, two a stud; a 1x2 breaks at one stud; a
    // straight face needs only its ends.
    std::vector<float> st;
    if (cheese || len <= 1) {
        st = { s0, s1 };
    } else if (len == 2) {
        st.push_back(s0);
        if (s0 < 1.0f && s1 > 1.0f) {
            st.push_back(1.0f);
        }
        st.push_back(s1);
    } else {
        for (float v = s0; v < s1 - 1e-4f; v += 0.5f) {
            st.push_back(v);
        }
        st.push_back(s1);
    }
    const float L = (float)cnt * STUD_M;
    const float H = top - yb;

    // TOP, in one UV frame: the seam outline goes round the piece.
    const Vector2 top_face(W * STUD_M, L);
    for (size_t k = 0; k + 1 < st.size(); ++k) {
        const float a0 = st[k], a1 = st[k + 1];
        const Vector3 a = P(a0, 0, Y(a0)), b = P(a0, W, Y(a0));
        const Vector3 d = P(a1, W, Y(a1)), e = P(a1, 0, Y(a1));
        Vector3 n = (d - a).cross(e - b);
        n = n.y < 0.0f ? -n : n;
        const float v0 = (a0 - s0) * STUD_M, v1 = (a1 - s0) * STUD_M;
        quad_facing(m, n.normalized(), col, top_face, a, b, d, e,
            Vector2(0, v0), Vector2(W * STUD_M, v0), Vector2(W * STUD_M, v1), Vector2(0, v1));
    }
    // FRONT lip, where the piece reaches the slope's front.
    if (p.slope_s0 + cnt == len) {
        const Vector2 f(W * STUD_M, yf - yb);
        quad_facing(m, fall_n, col, f,
            P(s1, 0, yb), P(s1, W, yb), P(s1, W, yf), P(s1, 0, yf),
            Vector2(0, f.y), Vector2(f.x, f.y), Vector2(f.x, 0), Vector2(0, 0));
    }
    // The ground just outside the piece at station sv, across q.
    auto outside = [&](float sv, float q) {
        const Vector3 w = P(sv, q, 0.0f);
        return surface_point(s, w.x, w.z);
    };
    // BACK wall, where the ground behind is lower.
    {
        const Vector2 f(W * STUD_M, H);
        for (int q = 0; q < width; ++q) {
            const float ny = outside(s0 - 0.02f, (float)q + 0.5f);
            const float yt = Y(s0);
            if (ny < yt - 1e-4f) {
                const float lo = std::max(ny, yb);
                quad_facing(m, -fall_n, col, f,
                    P(s0, (float)q, lo), P(s0, (float)q + 1, lo), P(s0, (float)q + 1, yt), P(s0, (float)q, yt),
                    Vector2((float)q * STUD_M, top - lo), Vector2((float)(q + 1) * STUD_M, top - lo),
                    Vector2((float)(q + 1) * STUD_M, top - yt), Vector2((float)q * STUD_M, top - yt));
            }
        }
    }
    // SIDES: wall or cheek against the neighbour's real surface, split where
    // the two cross, sampled at the same stations as the top.
    // Whole studs on a straight face, half studs on a curve: a neighbour is
    // straight between stud lines unless it is a curve too.
    const float side_step = (!cheese && len >= 3) ? 0.5f : 1.0f;
    std::vector<float> ss;
    for (float v = s0; v < s1 - 1e-4f; v += side_step) {
        ss.push_back(v);
    }
    ss.push_back(s1);
    const Vector2 side_face(L, H);
    for (int side = 0; side < 2; ++side) {
        const float q = side == 0 ? 0.0f : W;
        const float qo = side == 0 ? -0.02f : W + 0.02f;
        const Vector3 out_n = side == 0 ? -across_n : across_n;
        auto uv = [&](float sv, float y) { return Vector2((sv - s0) * STUD_M, top - y); };
        auto piece = [&](float a0, float a1, float y0, float y1, float n0, float n1) {
            if (n0 <= y0 + 1e-5f && n1 <= y1 + 1e-5f) {
                const float b0 = std::max(n0, yb), b1 = std::max(n1, yb);
                const float t0 = std::max(y0, b0), t1 = std::max(y1, b1);
                quad_facing(m, out_n, col, side_face,
                    P(a0, q, b0), P(a1, q, b1), P(a1, q, t1), P(a0, q, t0),
                    uv(a0, b0), uv(a1, b1), uv(a1, t1), uv(a0, t0));
            } else if (n0 >= y0 - 1e-5f && n1 >= y1 - 1e-5f) {
                const float h0 = std::min(n0, top), h1 = std::min(n1, top);
                const float l0 = std::min(y0, h0), l1 = std::min(y1, h1);
                quad_facing(m, -out_n, col, side_face,
                    P(a0, q, l0), P(a1, q, l1), P(a1, q, h1), P(a0, q, h0),
                    uv(a0, l0), uv(a1, l1), uv(a1, h1), uv(a0, h0));
            }
        };
        for (size_t k = 0; k + 1 < ss.size(); ++k) {
            const float a0 = ss[k], a1 = ss[k + 1];
            const float y0 = Y(a0), y1 = Y(a1);
            const float n0 = outside(a0 + 1e-3f, qo), n1 = outside(a1 - 1e-3f, qo);
            const float d0 = n0 - y0, d1 = n1 - y1;
            if ((d0 > 1e-5f && d1 < -1e-5f) || (d0 < -1e-5f && d1 > 1e-5f)) {
                const float t = d0 / (d0 - d1);
                const float am = a0 + (a1 - a0) * t;
                const float ym = y0 + (y1 - y0) * t;
                piece(a0, am, y0, ym, n0, ym);
                piece(am, a1, ym, y1, ym, n1);
            } else {
                piece(a0, a1, y0, y1, n0, n1);
            }
        }
    }
}

// --- cave colliders -------------------------------------------------------------
//
// (Docs/MineWorld.md 13.) Every solid plate cell this sample owns that touches
// OPEN air, or lies within a brick under a floor of it, merged greedily into
// boxes that may grow through any cell that is not open air. A surface tile
// leaves out what its column-top boxes cover; a deep `section` collides all it
// owns. Returns how many boxes it added.
/// Which columns (-1 .. TILE) have open air: add_cave_boxes looks only near
/// them. True if any has.
static bool cave_open_columns(const TileSample &s, bool section, std::vector<uint8_t> &col_open) {
    const int hi = s.hi_owned();
    const int lo = s.lo_owned();
    const int CS = TILE + 2;   // columns -1 .. TILE
    col_open.assign((size_t)CS * CS, 0);
    bool any = false;
    for (int lz = -1; lz <= TILE; ++lz) {
        int tops[TILE + 2];
        int highest = INT_MIN;
        for (int lx = -1; lx <= TILE; ++lx) {
            // From the guard plate under the owned ones to the one over them
            // (a deep-tier sample): a cave wholly in the next sample still has
            // its ceiling or floor here, and it went uncollided
            // (terrain_audit_probe).
            tops[lx + 1] = section ? std::min(hi, s.y0 + s.ysize - 1)
                    : std::min<int>(s.tp[TileSample::idx(lx, lz)], hi - 1);
            highest = std::max(highest, tops[lx + 1]);
        }
        // A plate's row at a time, as the cells lie in memory.
        uint8_t *oc = &col_open[(size_t)CS * (lz + 1)];
        int left = CS;
        for (int yp = std::max(lo - 1, s.y0); yp <= highest && left > 0; ++yp) {
            const uint8_t *row = &s.open[(size_t)s.vidx(-1, yp, lz)];
            for (int k = 0; k < CS; ++k) {
                if (row[k] != 0 && oc[k] == 0 && yp <= tops[k]) {
                    oc[k] = 1;
                    any = true;
                    --left;
                }
            }
        }
    }
    return any;
}

/// The cave boxes of the columns rx..rx+rw-1, rz..rz+rd-1 (a collider region,
/// Docs/HandoffEditCells.md step 1): merged inside that rect only, so the
/// whole tile is its regions' boxes in order and a region's depend only on
/// its own columns and the cells one stud round them.
static int add_cave_boxes_rect(const TileSample &s, PackedFloat32Array &boxes, bool section,
        const std::vector<int16_t> *cov, const std::vector<uint8_t> &col_open,
        std::vector<uint8_t> &want, int rx, int rz, int rw, int rd) {
    int cave_boxes = 0;
    const int lo = s.lo_owned();
    const int hi = s.hi_owned();
    const int ny = s.ysize;
    const int CS = TILE + 2;
    const int rx1 = rx + rw, rz1 = rz + rd;
    {
        // 0 = not wanted, 1 = wanted, 2 = in a box already. One buffer for
        // all of a bake's regions (they never overlap, and each reads and
        // writes only its own columns): made once, zeroed once.
        if (want.size() != (size_t)TILE * ny * TILE) {
            want.assign((size_t)TILE * ny * TILE, 0);
        }
        auto widx = [&](int lx, int yp, int lz) -> size_t {
            return (size_t)lx + TILE * ((size_t)(yp - s.y0) + (size_t)ny * lz);
        };
        int ylo = INT_MAX, yhi = INT_MIN;
        for (int lz = rz; lz < rz1; ++lz) {
            for (int lx = rx; lx < rx1; ++lx) {
                bool near_open = false;
                for (int dz = -1; dz <= 1 && !near_open; ++dz) {
                    for (int dx = -1; dx <= 1; ++dx) {
                        if (col_open[(size_t)(lx + dx + 1) + CS * (lz + dz + 1)]) {
                            near_open = true;
                            break;
                        }
                    }
                }
                if (!near_open) {
                    continue;
                }
                // The plates the column's top box covers, from its top down
                // (a section has none): build_tile says how many (`cov`).
                const int covered = cov != nullptr ? (*cov)[(size_t)lx + TILE * lz] : PLATES_PER_CELL;
                const int top = section ? hi - 1
                        : std::min<int>(s.tp[TileSample::idx(lx, lz)] - covered, hi - 1);
                for (int yp = lo; yp <= top; ++yp) {
                    if (s.vox[s.vidx(lx, yp, lz)] == MAT_AIR) {
                        continue;
                    }
                    bool w = s.open_air(lx + 1, yp, lz) || s.open_air(lx - 1, yp, lz)
                            || s.open_air(lx, yp, lz + 1) || s.open_air(lx, yp, lz - 1)
                            || s.open_air(lx, yp - 1, lz);
                    for (int k = 1; k <= PLATES_PER_CELL && !w; ++k) {
                        w = s.open_air(lx, yp + k, lz);
                    }
                    if (w) {
                        want[widx(lx, yp, lz)] = 1;
                        ylo = std::min(ylo, yp);
                        yhi = std::max(yhi, yp);
                    }
                }
            }
        }
        auto seed_cell = [&](int lx, int yp, int lz) -> bool {
            return want[widx(lx, yp, lz)] == 1;
        };
        auto free_cell = [&](int lx, int yp, int lz) -> bool {
            return !s.open[s.vidx(lx, yp, lz)];
        };
        for (int yp = ylo; yp <= yhi; ++yp) {
            for (int lz = rz; lz < rz1; ++lz) {
                for (int lx = rx; lx < rx1; ++lx) {
                    if (!seed_cell(lx, yp, lz)) {
                        continue;
                    }
                    int w = 1;
                    while (lx + w < rx1 && free_cell(lx + w, yp, lz)) {
                        ++w;
                    }
                    int d = 1;
                    for (; lz + d < rz1; ++d) {
                        bool ok = true;
                        for (int k = 0; k < w && ok; ++k) {
                            ok = free_cell(lx + k, yp, lz + d);
                        }
                        if (!ok) {
                            break;
                        }
                    }
                    int h = 1;
                    for (; yp + h <= yhi; ++h) {
                        bool ok = true;
                        for (int kz = 0; kz < d && ok; ++kz) {
                            for (int kx = 0; kx < w && ok; ++kx) {
                                ok = free_cell(lx + kx, yp + h, lz + kz);
                            }
                        }
                        if (!ok) {
                            break;
                        }
                    }
                    for (int ky = 0; ky < h; ++ky) {
                        for (int kz = 0; kz < d; ++kz) {
                            for (int kx = 0; kx < w; ++kx) {
                                uint8_t &c = want[widx(lx + kx, yp + ky, lz + kz)];
                                if (c == 1) {
                                    c = 2;
                                }
                            }
                        }
                    }
                    boxes.push_back(((float)lx + (float)w * 0.5f) * STUD_M);
                    boxes.push_back(((float)yp + (float)h * 0.5f) * PLATE_M);
                    boxes.push_back(((float)lz + (float)d * 0.5f) * STUD_M);
                    boxes.push_back((float)w * STUD_M);
                    boxes.push_back((float)h * PLATE_M);
                    boxes.push_back((float)d * STUD_M);
                    ++cave_boxes;
                }
            }
        }
    }
    return cave_boxes;
}

/// A deep section's colliders, region by region; `regions` gets each
/// region's first box and, last, the end.
static int add_section_boxes(const TileSample &s, PackedFloat32Array &boxes, PackedInt32Array &regions) {
    std::vector<uint8_t> col_open;
    const bool any = cave_open_columns(s, true, col_open);
    const int R = coll_region();
    int n = 0;
    std::vector<uint8_t> want;
    for (int rz = 0; rz < TILE; rz += R) {
        for (int rx = 0; rx < TILE; rx += R) {
            regions.push_back((int32_t)(boxes.size() / 6));
            if (any) {
                n += add_cave_boxes_rect(s, boxes, true, nullptr, col_open, want, rx, rz, R, R);
            }
        }
    }
    regions.push_back((int32_t)(boxes.size() / 6));
    return n;
}

// --- the deep tier (Docs/MineWorld.md 16) ------------------------------------------

void BrickTerrain::set_deep_tier(bool on) { g_deep_tier = on; }
bool BrickTerrain::get_deep_tier() { return g_deep_tier; }
int BrickTerrain::get_deep_section_plates() { return DEEP_SECTION_PLATES; }
int BrickTerrain::get_bedrock_plate() { return biome_bedrock_plate(); }

static void span_columns(int tx, int tz, std::vector<BColumn> &bcols) {
    bcols.resize((size_t)SPAN * SPAN);
    for (int lz = -MARGIN; lz < TILE + MARGIN; ++lz) {
        for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
            bcols[TileSample::idx(lx, lz)] = biome_column(g_field.seed, tx * TILE + lx, tz * TILE + lz);
        }
    }
}

int BrickTerrain::deep_top(int tx, int tz) {
    if (!biomes_on()) {
        return INT_MIN;
    }
    std::vector<BColumn> bcols;
    span_columns(tx, tz, bcols);
    const int f = tile_floor_of(bcols);
    tile_floor_note(tx, tz, (uint32_t)(tile_version(tx, tz) >> 32), f);
    return f;
}

void BrickTerrain::set_skin_depth(double metres) {
    const float m = std::max(0.0f, (float)metres);
    if (m != g_skin_m.load(std::memory_order_relaxed)) {
        g_skin_m.store(m, std::memory_order_relaxed);
        brick::bump_field_version();
    }
}
double BrickTerrain::get_skin_depth() { return g_skin_m.load(std::memory_order_relaxed); }
void BrickTerrain::set_under_split(double metres) {
    g_under_m.store(std::max(0.0f, (float)metres), std::memory_order_relaxed);
}
double BrickTerrain::get_under_split() { return g_under_m.load(std::memory_order_relaxed); }

Dictionary BrickTerrain::survey_deep_box(Vector3i eye, int radius, int up, int down) {
    Dictionary out;
    if (!biomes_on()) {
        return out;
    }
    const uint64_t t0 = Time::get_singleton()->get_ticks_usec();
    const int ctx = floor_div(eye.x, TILE), ctz = floor_div(eye.z, TILE);
    const int csy = floor_div(eye.y, DEEP_SECTION_PLATES);
    const int nt = 2 * radius + 1, ns = up + down + 1;
    const int x0 = (ctx - radius) * TILE, z0 = (ctz - radius) * TILE;
    const int sx = nt * TILE, sz = nt * TILE;
    // Bricks: sections are 32 bricks, floors and the bedrock brick-aligned.
    constexpr int SB = DEEP_SECTION_PLATES / PLATES_PER_CELL;
    const int yb0 = (csy - down) * SB, sy = ns * SB;
    const int bed_b = floor_div(biome_bedrock_plate() + PLATES_PER_CELL - 1, PLATES_PER_CELL);
    std::vector<int> floor_b((size_t)nt * nt);
    for (int j = 0; j < nt; ++j) {
        for (int i = 0; i < nt; ++i) {
            // Cells at or over the floor are the tile's.
            floor_b[(size_t)j * nt + i] = floor_div(deep_top(ctx - radius + i, ctz - radius + j), PLATES_PER_CELL);
        }
    }
    std::vector<BColumn> cols((size_t)sx * sz);
    for (int z = 0; z < sz; ++z) {
        for (int x = 0; x < sx; ++x) {
            cols[(size_t)z * sx + x] = biome_column(g_field.seed, x0 + x, z0 + z);
        }
    }
    // 0 unknown, 1 solid or not the tier's, 2 air, 3 air reached.
    std::vector<uint8_t> st((size_t)sx * sy * sz, 0);
    auto at = [&](int x, int y, int z) -> size_t { return ((size_t)z * sy + y) * sx + x; };
    auto tier = [&](int x, int y, int z) -> bool {
        const int yb = yb0 + y;
        return yb >= bed_b && yb < floor_b[(size_t)(z / TILE) * nt + x / TILE];
    };
    auto air = [&](int x, int y, int z) -> bool {
        uint8_t &v = st[at(x, y, z)];
        if (v == 0) {
            v = (tier(x, y, z) && biome_cell(cols[(size_t)z * sx + x], g_field.seed, x0 + x, yb0 + y, z0 + z) == MAT_AIR)
                    ? 2 : 1;
        }
        return v >= 2;
    };
    // Sections: owning plates, any air.
    int owning = 0, with_air = 0;
    std::vector<uint8_t> sec_air((size_t)nt * nt * ns, 0);
    for (int j = 0; j < nt; ++j) {
        for (int i = 0; i < nt; ++i) {
            for (int k = 0; k < ns; ++k) {
                bool owns = false, any = false;
                for (int y = k * SB; y < (k + 1) * SB && !any; ++y) {
                    if (!tier(i * TILE, y, j * TILE)) {
                        // The floor is the tile's; the bedrock the world's.
                        if (yb0 + y >= bed_b) {
                            break;
                        }
                        continue;
                    }
                    owns = true;
                    for (int z = j * TILE; z < (j + 1) * TILE && !any; ++z) {
                        for (int x = i * TILE; x < (i + 1) * TILE && !any; ++x) {
                            any = air(x, y, z);
                        }
                    }
                }
                owning += owns ? 1 : 0;
                with_air += any ? 1 : 0;
                sec_air[((size_t)j * nt + i) * ns + k] = any ? 1 : 0;
            }
        }
    }
    // The eye's air: the eye's cell, or the nearest air a few cells round.
    int ex = eye.x - x0, ey = floor_div(eye.y, PLATES_PER_CELL) - yb0, ez = eye.z - z0;
    bool found = false;
    for (int r = 0; r <= 3 && !found; ++r) {
        for (int dy = -r; dy <= r && !found; ++dy) {
            for (int dz = -r; dz <= r && !found; ++dz) {
                for (int dx = -r; dx <= r && !found; ++dx) {
                    const int x = ex + dx, y = ey + dy, z = ez + dz;
                    if (x >= 0 && y >= 0 && z >= 0 && x < sx && y < sy && z < sz && air(x, y, z)) {
                        ex = x; ey = y; ez = z;
                        found = true;
                    }
                }
            }
        }
    }
    int64_t reached = 0;
    std::vector<uint8_t> sec_joined((size_t)nt * nt * ns, 0);
    if (found) {
        std::vector<int32_t> q;
        q.reserve(1 << 16);
        auto visit = [&](int x, int y, int z) {
            if (x < 0 || y < 0 || z < 0 || x >= sx || y >= sy || z >= sz || !air(x, y, z)) {
                return;
            }
            uint8_t &v = st[at(x, y, z)];
            if (v == 3) {
                return;
            }
            v = 3;
            ++reached;
            sec_joined[((size_t)(z / TILE) * nt + x / TILE) * ns + y / SB] = 1;
            q.push_back(x);
            q.push_back(y);
            q.push_back(z);
        };
        visit(ex, ey, ez);
        while (!q.empty()) {
            const int z = q.back(); q.pop_back();
            const int y = q.back(); q.pop_back();
            const int x = q.back(); q.pop_back();
            visit(x - 1, y, z);
            visit(x + 1, y, z);
            visit(x, y - 1, z);
            visit(x, y + 1, z);
            visit(x, y, z - 1);
            visit(x, y, z + 1);
        }
    }
    int joined = 0;
    for (uint8_t b : sec_joined) {
        joined += b;
    }
    out["box"] = nt * nt * ns;
    out["owning"] = owning;
    out["with_air"] = with_air;
    out["joined"] = joined;
    out["eye_found"] = found;
    out["air_reached"] = (int64_t)reached;
    out["ms"] = (double)(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
    return out;
}

/// Section (tx, sy, tz): the plates [sy, sy + 1) * DEEP_SECTION_PLATES of the
/// tile column, clipped to above the bedrock floor and below the surface
/// mask's floor; one guard plate sampled each side. False when it owns none.
static bool sample_section(int tx, int sy, int tz, TileSample &out) {
    out.tx = tx;
    out.tz = tz;
    if (!biomes_on()) {
        return false;
    }
    // The kept cells (see GenTile): the section's plates are the
    // generator's alone, so a kept one is always the whole of it.
    const uint64_t ver0 = tile_version(tx, tz);
    const uint32_t field = (uint32_t)(ver0 >> 32);
    const uint64_t gkey = sec_key(tx, sy, tz);
    LiveCells live;
    const bool have_live = !t_no_live && live_find(g_live_sec, gkey, field, live);
    std::shared_ptr<const GenTile> gen = have_live ? nullptr : gen_find(g_gen_sec, gkey, field);
    std::vector<BColumn> bcols;
    int top;
    if (have_live) {
        top = live.hi;
    } else if (gen) {
        top = gen->hi;
    } else {
        span_columns(tx, tz, bcols);
        top = tile_floor_of(bcols);
    }
    tile_floor_note(tx, tz, field, top);
    const int lo = std::max(sy * DEEP_SECTION_PLATES, biome_bedrock_plate());
    const int hi = std::min((sy + 1) * DEEP_SECTION_PLATES, top);
    if (lo >= hi) {
        return false;
    }
    out.own_lo = lo;
    out.own_hi = hi;
    out.y0 = lo - 1;
    out.ysize = hi - lo + 2;
    const bool no_edits = edits_empty();
    const int gx0 = tx * TILE, gz0 = tz * TILE;
    // A section's plates never depend on edits: kept live cells are all of it.
    const bool from_live = have_live && live.gy0 == out.y0 && live.gys == out.ysize;
    if (from_live) {
        out.vox = *live.vox;
    } else if (have_live) {
        span_columns(tx, tz, bcols);
        gen = nullptr;
    }
    if (from_live) {
    } else if (gen) {
        out.vox = gen->vox;
    } else {
        out.vox.assign((size_t)SPAN * out.ysize * SPAN, (uint8_t)MAT_AIR);
        // The jagged caves read a brick's other columns from these (14.9).
        const ColumnLoan loan(bcols.data(), gx0 - MARGIN, gz0 - MARGIN, SPAN, g_field.seed);
        for (int lz = -MARGIN; lz < TILE + MARGIN; ++lz) {
            for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
                const int gx = gx0 + lx, gz = gz0 + lz;
                const BColumn &c = bcols[TileSample::idx(lx, lz)];
                int last_b = INT_MIN;
                uint8_t last_v = (uint8_t)MAT_AIR;
                const int gap_lo = ground_bound_p(c), gap_hi = c.sky_n > 0 ? c.sky_lo[0] * PLATES_PER_CELL : INT_MIN;
                for (int yp = out.y0; yp < out.y0 + out.ysize; ++yp) {
                    uint8_t v = (uint8_t)MAT_AIR;
                    if (yp <= c.bound_p && !(yp > gap_lo && yp < gap_hi)) {
                        const int yb = floor_div(yp, PLATES_PER_CELL);
                        if (yb != last_b) {
                            last_b = yb;
                            last_v = (uint8_t)biome_cell(c, g_field.seed, gx, yb, gz);
                        }
                        v = last_v;
                    }
                    out.vox[out.vidx(lx, yp, lz)] = v;
                }
            }
        }
        auto made = std::make_shared<GenTile>();
        made->hi = top;
        made->gy0 = out.y0;
        made->gys = out.ysize;
        made->vox = out.vox;
        gen_keep(g_gen_sec, gkey, field, std::move(made));
    }
    if (!no_edits && !from_live) {
        apply_edits(out);
    }
    if (!from_live && !t_no_live) {
        LiveCells made;
        made.tx = tx;
        made.tz = tz;
        made.hi = top;
        made.gy0 = out.y0;
        made.gys = out.ysize;
        made.vox = std::make_shared<std::vector<uint8_t>>(out.vox);
        live_keep(g_live_sec, gkey, field, ver0, std::move(made));
    }
    // Open air: every side of a section is open to its neighbours,
    // conservatively (only a pocket entirely inside it is sealed).
    out.open.assign(out.vox.size(), 0);
    std::vector<int> stack;
    auto push = [&](int lx, int yp, int lz) {
        if (lx < -MARGIN || lz < -MARGIN || lx >= TILE + MARGIN || lz >= TILE + MARGIN
                || yp < out.y0 || yp >= out.y0 + out.ysize) {
            return;
        }
        const int i = out.vidx(lx, yp, lz);
        if (out.vox[i] != MAT_AIR || out.open[i]) {
            return;
        }
        out.open[i] = 1;
        stack.push_back(i);
    };
    for (int yp = out.y0; yp < out.y0 + out.ysize; ++yp) {
        const bool cap = yp == out.y0 || yp == out.y0 + out.ysize - 1;
        for (int lz = -MARGIN; lz < TILE + MARGIN; ++lz) {
            for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
                if (cap || lx == -MARGIN || lz == -MARGIN || lx == TILE + MARGIN - 1
                        || lz == TILE + MARGIN - 1) {
                    push(lx, yp, lz);
                }
            }
        }
    }
    while (!stack.empty()) {
        const int i = stack.back();
        stack.pop_back();
        const int a = i % SPAN;
        const int rest = i / SPAN;
        const int b = rest % out.ysize;
        const int cc = rest / out.ysize;
        const int lx = a - MARGIN, yp = b + out.y0, lz = cc - MARGIN;
        push(lx - 1, yp, lz);
        push(lx + 1, yp, lz);
        push(lx, yp - 1, lz);
        push(lx, yp + 1, lz);
        push(lx, yp, lz - 1);
        push(lx, yp, lz + 1);
    }
    // No surface: the column fields the face mesher reads say so.
    const size_t cols = (size_t)SPAN * SPAN;
    out.h.assign(cols, (int16_t)floor_div(out.y0 - 1, PLATES_PER_CELL));
    out.tp.assign(cols, (int16_t)(out.y0 - 1));
    out.gtp.assign(cols, (int16_t)(out.y0 - 1));
    out.mat.assign(cols, (uint8_t)MAT_STONE);
    out.col.assign(cols, 0xFF);
    out.plate.assign(cols, 0);
    out.ramp.assign(cols, 255);
    out.smooth.assign(cols, 0);
    for (int lz = -MARGIN; lz < TILE + MARGIN; ++lz) {
        for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
            out.col[TileSample::idx(lx, lz)] = (uint8_t)layer_colour(gx0 + lx, gz0 + lz);
        }
    }
    cave_sight_note(tx, sy, tz, field, out);
    return true;
}

bool brick::section_sample_only(int tx, int sy, int tz) {
    TileSample s;
    return sample_section(tx, sy, tz, s);
}

// The region fit's cells (terrain_fit.cpp): the generator's, never the edits.
// From the kept tiles and sections where they are kept; otherwise made here,
// only the columns and plates asked for, by the formula sample_tile and
// sample_section use (a column's biome, then a material a course up to its
// bound plate) -- not a whole sample with its derived arrays, nor a section's
// flood fill, which a neighbour's slice was costing.
static thread_local bool t_gen_made_only = false;
/// generated_cells samples a missing tile whole and keeps it (shared with
/// the bake), rather than making only the slice it needs.
static bool g_gen_share = false;
void brick::set_generated_made_only(bool on) { t_gen_made_only = on; }

bool brick::generated_cells(int tx, int tz, int y_lo, int y_hi, std::vector<uint8_t> &vox,
        std::vector<int16_t> &gtop, uint32_t *field_out, int lx0, int lx1, int lz0, int lz1) {
    lx0 = std::max(lx0, 0);
    lz0 = std::max(lz0, 0);
    lx1 = std::min(lx1, TILE);
    lz1 = std::min(lz1, TILE);
    if (!biomes_on() || y_hi <= y_lo || lx1 <= lx0 || lz1 <= lz0) {
        return false;
    }
    const uint32_t field = (uint32_t)(tile_version(tx, tz) >> 32);
    if (field_out) {
        *field_out = field;
    }
    const int ny = y_hi - y_lo;
    vox.resize((size_t)TILE * TILE * ny);
    gtop.assign((size_t)TILE * TILE, (int16_t)INT16_MIN);
    std::vector<uint8_t> done((size_t)ny, 0);   // plates filled from a kept tile or section
    auto copy = [&](const GenTile &g, int lo, int hi) {
        lo = std::max(lo, y_lo);
        hi = std::min(hi, y_hi);
        for (int yp = lo; yp < hi; ++yp) {
            for (int lz = lz0; lz < lz1; ++lz) {
                const uint8_t *src = &g.vox[(size_t)(MARGIN + lx0) + SPAN * ((size_t)(yp - g.gy0) + (size_t)g.gys * (lz + MARGIN))];
                std::memcpy(&vox[(size_t)lx0 + TILE * ((size_t)lz + TILE * (size_t)(yp - y_lo))], src, (size_t)(lx1 - lx0));
            }
            done[(size_t)(yp - y_lo)] = 1;
        }
    };
    const uint64_t gkey = (uint64_t)piece_key(tx, tz);
    std::shared_ptr<const GenTile> gen = t_gen_made_only ? nullptr : gen_find(g_gen, gkey, field);
    if (!gen && !t_gen_made_only && g_gen_share && y_hi > INT_MIN / 2) {
        // The tile's own sample makes its generated cells and KEEPS them
        // (the noise is ~all of a sample): its bake, soon after, reuses them
        // instead of making the same noise again.
        TileSample tmp;
        sample_tile(g_field, tx, tz, tmp);
        gen = gen_find(g_gen, gkey, field);
    }
    if (gen) {
        for (int lz = lz0; lz < lz1; ++lz) {
            for (int lx = lx0; lx < lx1; ++lx) {
                gtop[(size_t)lx + TILE * lz] = gen->top[TileSample::idx(lx, lz)];
            }
        }
        copy(*gen, gen->gy0, gen->gy0 + gen->gys);
    }
    // Kept deep sections under it (their own plates, not the guard ones).
    for (int sy = floor_div(y_lo, DEEP_SECTION_PLATES); sy <= floor_div(y_hi - 1, DEEP_SECTION_PLATES); ++sy) {
        const uint64_t skey = (uint64_t)tile_key(tx, tz) * 0x9E3779B97F4A7C15ULL ^ (uint64_t)(uint32_t)sy;
        std::shared_ptr<const GenTile> sec = t_gen_made_only ? nullptr : gen_find(g_gen_sec, skey, field);
        if (sec) {
            copy(*sec, sec->gy0 + 1, sec->gy0 + sec->gys - 1);
        }
    }
    bool rest = false;
    for (uint8_t d : done) {
        rest = rest || d == 0;
    }
    if (!rest && gen) {
        return true;
    }
    // The rest from the generator, a column at a time.
    const uint32_t seed = g_field.seed;
    const int bed = biome_bedrock_plate();
    for (int lz = lz0; lz < lz1; ++lz) {
        for (int lx = lx0; lx < lx1; ++lx) {
            const int gx = tx * TILE + lx, gz = tz * TILE + lz;
            const BColumn c = biome_column(g_field.seed, gx, gz);
            // Islands as their own piece (18): this bake's part's cells.
            const int cap = island_cap(c);
            const int part = island_pieces() ? t_part : 0;
            int last_b = INT_MIN;
            uint8_t last_v = (uint8_t)MAT_AIR;
            for (int yp = y_lo; yp < y_hi; ++yp) {
                if (done[(size_t)(yp - y_lo)]) {
                    continue;
                }
                uint8_t v = (uint8_t)MAT_AIR;
                if (yp < bed) {
                    v = 255;   // under the bedrock: no cell
                } else if (yp <= c.bound_p && part_owns(part, cap, yp)) {
                    const int yb = floor_div(yp, PLATES_PER_CELL);
                    if (yb != last_b) {
                        last_b = yb;
                        last_v = (uint8_t)biome_cell(c, seed, gx, yb, gz);
                    }
                    v = last_v;
                }
                vox[(size_t)lx + TILE * ((size_t)lz + TILE * (size_t)(yp - y_lo))] = v;
            }
            if (!gen) {
                // The generated top: the highest solid course under the
                // bound, its top plate (none above the bound).
                const int bound = part_bound(c, part);
                const int floor_b = part == 1 && bound != INT_MIN
                        ? floor_div(cap, PLATES_PER_CELL) : floor_div(bed, PLATES_PER_CELL);
                int yb = bound == INT_MIN ? floor_b - 1 : floor_div(bound, PLATES_PER_CELL);
                while (yb >= floor_b && biome_cell(c, seed, gx, yb, gz) == MAT_AIR) {
                    --yb;
                }
                gtop[(size_t)lx + TILE * lz] = (int16_t)(yb >= floor_b
                        ? std::min(bound, yb * PLATES_PER_CELL + PLATES_PER_CELL - 1) : bed - 1);
            }
        }
    }
    return true;
}

bool brick::generated_tops(int tx, int tz, int16_t *plate, uint8_t *mat) {
    if (!biomes_on()) {
        return false;
    }
    const uint32_t field = (uint32_t)(tile_version(tx, tz) >> 32);
    const std::shared_ptr<const GenTile> gen = t_gen_made_only ? nullptr
            : gen_find(g_gen, (uint64_t)piece_key(tx, tz), field);
    const uint32_t seed = g_field.seed;
    const int bed = biome_bedrock_plate();
    const int floor_b = floor_div(bed, PLATES_PER_CELL);
    // Islands as their own piece (18): the tops of this bake's part -- the
    // ground's under its islands, or the islands' (none: no island there).
    const int part = island_pieces() ? t_part : 0;
    for (int lz = 0; lz < TILE; ++lz) {
        for (int lx = 0; lx < TILE; ++lx) {
            const int i = lx + TILE * lz;
            const int gx = tx * TILE + lx, gz = tz * TILE + lz;
            if (gen) {
                // The kept sample: its top, and its cell there while it holds it.
                const int tp = gen->top[TileSample::idx(lx, lz)];
                if (part == 1 && tp < gen->gy0) {
                    plate[i] = (int16_t)(bed - 1);
                    mat[i] = 255;
                    continue;
                }
                plate[i] = (int16_t)tp;
                if (tp >= gen->gy0 && tp < gen->gy0 + gen->gys) {
                    mat[i] = gen->vox[(size_t)(MARGIN + lx) + SPAN * ((size_t)(tp - gen->gy0) + (size_t)gen->gys * (lz + MARGIN))];
                } else if (tp < bed) {
                    mat[i] = 255;
                } else {
                    const BColumn c = biome_column(seed, gx, gz);
                    mat[i] = tp <= c.bound_p ? (uint8_t)biome_cell(c, seed, gx, floor_div(tp, PLATES_PER_CELL), gz)
                            : (uint8_t)MAT_AIR;
                }
                continue;
            }
            // generated_cells' top: the highest solid course under the
            // bound; the cell that ends the walk is the material there.
            const BColumn c = biome_column(seed, gx, gz);
            const int bound = part_bound(c, part);
            const int stop_b = part == 1 && bound != INT_MIN
                    ? floor_div(island_cap(c), PLATES_PER_CELL) : floor_b;
            int yb = bound == INT_MIN ? floor_b - 1 : floor_div(bound, PLATES_PER_CELL);
            int m = MAT_AIR;
            while (yb >= stop_b && (m = biome_cell(c, seed, gx, yb, gz)) == MAT_AIR) {
                --yb;
            }
            if (yb >= stop_b) {
                plate[i] = (int16_t)std::min(bound, yb * PLATES_PER_CELL + PLATES_PER_CELL - 1);
                mat[i] = (uint8_t)m;
            } else {
                plate[i] = (int16_t)(bed - 1);
                mat[i] = 255;
            }
        }
    }
    return true;
}

// --- sky light in the cells (Docs/MineWorld.md 18) ----------------------------------

namespace {

/// Levels 15 (open sky) to 0: a step to a neighbour cell costs one.
constexpr int SKY_MAX = 15;
/// A fill from the generator and the edit table only, never the live cells
/// (light_audit's independent reference, Docs/HandoffEditCells.md step 4).
thread_local bool t_sky_no_live = false;
/// Cells past what a pass reads that its fill covers: light at a cell depends
/// only on cells within SKY_MAX steps, plus one for the eight-cell blend.
constexpr int SKY_PAD = SKY_MAX + 2;
/// Block light's full level in CUSTOM0.g: under 64 (0.25), where the shader
/// starts reading G as the far meshes' smooth-ground flag.
constexpr int BLOCK_BYTE = 60;

/// What a sky-light fill reads -- is a cell opaque, where does a column's sky
/// stop -- worked out on demand and kept, over a box of columns and courses.
/// A cell is one stud by one course (PLATES_PER_CELL plates); OPAQUE when all
/// its plates are solid.
struct SkyGrid {
    const TileSample *s = nullptr;
    /// `s` is a surface tile: its `tp` is each column's real top. A deep
    /// section's (or none) is not.
    bool surface = false;
    int x0 = 0, z0 = 0, c0 = 0;   ///< absolute cell of index 0
    int nx = 0, nz = 0, nc = 0;
    std::vector<uint8_t> state;   ///< 0 unknown, 1 open, 2 opaque
    std::vector<uint8_t> level;   ///< below the sky floor; the fill's result
    std::vector<uint8_t> block;   ///< block light (lava), once fill_block ran
    std::vector<int32_t> floors;  ///< per column: sky floor course, INT_MIN unknown
    std::vector<BColumn> cols;
    std::vector<uint8_t> col_done;
    /// The live cells' columns (Docs/HandoffEditCells.md step 2): opacity and
    /// sky floors read from them where the column's tile is kept -- the same
    /// answer as the generator plus the edits, without either.
    std::vector<LiveColumn> lcols;
    std::vector<uint8_t> lstate;   ///< 0 not asked, 1 kept, 2 not kept
    /// ...and in the deep sections: the last section asked a column.
    std::vector<LiveColumn> scols;
    std::vector<int32_t> ssy;      ///< its section, INT_MIN none asked
    bool biomes = false;
    bool any_edits = false;
    int64_t cells_filled = 0;
    int64_t block_filled = 0;

    void init(int p_x0, int p_z0, int p_c0, int p_nx, int p_nz, int p_nc) {
        x0 = p_x0; z0 = p_z0; c0 = p_c0;
        nx = p_nx; nz = p_nz; nc = p_nc;
        state.assign((size_t)nx * nz * nc, 0);
        level.assign((size_t)nx * nz * nc, 0);
        floors.assign((size_t)nx * nz, INT_MIN);
        biomes = biomes_on();
        if (biomes) {
            cols.resize((size_t)nx * nz);
            col_done.assign((size_t)nx * nz, 0);
        }
        any_edits = !edits_empty();
        lcols.assign((size_t)nx * nz, LiveColumn());
        lstate.assign((size_t)nx * nz, 0);
        scols.assign((size_t)nx * nz, LiveColumn());
        ssy.assign((size_t)nx * nz, INT_MIN);
    }

    /// Plate yp of the column from the live cells (the tile's, else its deep
    /// section's): the material, or -1 when neither holds it.
    int live_plate(int x, int yp, int z) {
        if (t_sky_no_live) {
            return -1;
        }
        if (const LiveColumn *lc = live_col(x, z)) {
            if (lc->has(yp)) {
                return lc->at(yp);
            }
        }
        if (!in_cols(x, z)) {
            return -1;
        }
        const size_t k = ki(x, z);
        const int sy = floor_div(yp, DEEP_SECTION_PLATES);
        if (ssy[k] != sy) {
            ssy[k] = sy;
            scols[k] = LiveColumn();
            live_column_section(x, sy, z, scols[k]);
        }
        return scols[k].has(yp) ? scols[k].at(yp) : -1;
    }

    const LiveColumn *live_col(int x, int z) {
        if (!in_cols(x, z) || t_sky_no_live) {
            return nullptr;
        }
        const size_t k = ki(x, z);
        if (lstate[k] == 0) {
            lstate[k] = live_column(x, z, lcols[k]) ? 1 : 2;
        }
        return lstate[k] == 1 ? &lcols[k] : nullptr;
    }

    int c1() const { return c0 + nc - 1; }
    bool in_cols(int x, int z) const { return x >= x0 && z >= z0 && x < x0 + nx && z < z0 + nz; }
    bool in(int x, int c, int z) const { return in_cols(x, z) && c >= c0 && c < c0 + nc; }
    size_t ki(int x, int z) const { return (size_t)(x - x0) + (size_t)nx * (size_t)(z - z0); }
    size_t ci(int x, int c, int z) const { return ki(x, z) + (size_t)nx * nz * (size_t)(c - c0); }

    /// The biome generator's column, kept (in the box) or made.
    BColumn column(int x, int z) {
        if (!in_cols(x, z)) {
            return biome_column(g_field.seed, x, z);
        }
        const size_t k = ki(x, z);
        if (!col_done[k]) {
            cols[k] = biome_column(g_field.seed, x, z);
            col_done[k] = 1;
        }
        return cols[k];
    }

    bool sample_has(int x, int z, int &lx, int &lz) const {
        if (s == nullptr) {
            return false;
        }
        lx = x - s->tx * TILE;
        lz = z - s->tz * TILE;
        return lx >= -MARGIN && lz >= -MARGIN && lx < TILE + MARGIN && lz < TILE + MARGIN;
    }

    bool opaque_raw(int x, int c, int z) {
        const int yp0 = c * PLATES_PER_CELL;
        int lx, lz;
        // The tile's own sample where it reaches: the same field, already read.
        if (sample_has(x, z, lx, lz) && s->in_y(yp0) && s->in_y(yp0 + PLATES_PER_CELL - 1)) {
            for (int p = 0; p < PLATES_PER_CELL; ++p) {
                const uint8_t v = s->vox[s->vidx(lx, yp0 + p, lz)];
                if (v == MAT_AIR || material_is_glass(v)) {
                    return false;
                }
            }
            return true;
        }
        {
            int known = 0;
            bool all = true;
            for (int p = 0; p < PLATES_PER_CELL; ++p) {
                const int v = live_plate(x, yp0 + p, z);
                if (v < 0) {
                    break;
                }
                ++known;
                if (v == MAT_AIR || material_is_glass(v)) {
                    all = false;
                    break;
                }
            }
            if (!all) {
                return false;
            }
            if (known == PLATES_PER_CELL) {
                return true;
            }
        }
        if (biomes) {
            // One generator cell a course (biome_cell is per brick); edits per plate.
            int base = -1;
            for (int p = 0; p < PLATES_PER_CELL; ++p) {
                if (any_edits) {
                    const int e = edit_at(pack_cell(x, yp0 + p, z));
                    if (e >= 0) {
                        if (e == MAT_AIR || material_is_glass(e)) {
                            return false;
                        }
                        continue;
                    }
                }
                if (base < 0) {
                    // Glass lets light through here too: the generator lays it
                    // (Crystal Caves), and read as rock a crystal was dark or
                    // clear by whether its live cells were kept.
                    const int m = biome_cell(column(x, z), g_field.seed, x, c, z);
                    base = m != MAT_AIR && !material_is_glass(m) ? 1 : 0;
                }
                if (base == 0) {
                    return false;
                }
            }
            return true;
        }
        for (int p = 0; p < PLATES_PER_CELL; ++p) {
            const int v = g_field.solid_at(x, yp0 + p, z);
            if (v == MAT_AIR || material_is_glass(v)) {
                return false;
            }
        }
        return true;
    }

    bool opaque(int x, int c, int z) {
        if (!in(x, c, z)) {
            return opaque_raw(x, c, z);
        }
        const size_t i = ci(x, c, z);
        if (state[i] == 0) {
            state[i] = opaque_raw(x, c, z) ? 2 : 1;
        }
        return state[i] == 2;
    }

    /// The column's sky floor: cells at and above it see the sky (level 15),
    /// down to the first opaque cell from the top. Any value past the box's
    /// top means "no sky in the box"; any at or below its bottom, "all sky".
    int floor_raw(int x, int z) {
        int top_c;
        int lx, lz;
        // A floating island (Docs/TerrainGen2.md 4) is no roof: the air
        // under it is out of doors, so the walk starts under its bottom.
        int isl_lo = INT_MAX;
        if (biomes && sky_near(gen_params(), g_field.seed, x, z)) {
            const BColumn col = column(x, z);
            if (col.sky_n > 0) {
                isl_lo = col.sky_lo[0];
            }
        }
        const LiveColumn *lc = nullptr;
        if (!(surface && sample_has(x, z, lx, lz))) {
            lc = live_col(x, z);
        }
        if (lc != nullptr && live_reaches_top(*lc, x, z)) {
            // The live column holds every solid plate of it (its plates reach
            // past the top of anything there): the highest opaque course in
            // it, else (open to below its plates) the generator's way.
            const int hi_c = std::min(floor_div(lc->y0 + lc->n, PLATES_PER_CELL) - 1, isl_lo - 1);
            const int lo_c = floor_div(lc->y0 + PLATES_PER_CELL - 1, PLATES_PER_CELL);
            for (int c = hi_c; c >= lo_c; --c) {
                if (opaque(x, c, z)) {
                    return c + 1;
                }
            }
        }
        if (surface && sample_has(x, z, lx, lz)) {
            top_c = std::min(floor_div(s->tp[TileSample::idx(lx, lz)], PLATES_PER_CELL), isl_lo - 1);
        } else if (!surface && biomes) {
            // Deep in the ground, the box's top is far under the surface: the
            // first opaque cell above the box settles it, and is nearly
            // always the one just above. Only a column open all the way up
            // needs the scan down from the box's top.
            const BColumn col = column(x, z);
            const int placed = highest_edit_near(floor_div(x, TILE), floor_div(z, TILE));
            const int lim = std::min(floor_div(std::max(col.bound_p, placed), PLATES_PER_CELL) + 1, isl_lo - 1);
            for (int c = c1() + 1; c <= lim; ++c) {
                if (opaque_raw(x, c, z)) {
                    return c + 1;
                }
            }
            top_c = std::min(c1(), lim);
        } else if (biomes) {
            // BrickTerrain::surface_plate's scan on the grid's kept column
            // (it worked the column out again: the jagged surface's walk is
            // most of a pad column's cost, 15.12); and a top course the
            // generator gave whole -- no edit in its plates, not glass -- is
            // opaque as it stands: no second ask.
            int mat = MAT_AIR;
            bool whole = false;
            const int yp = surface_scan(x, z, mat, whole);
            top_c = floor_div(yp, PLATES_PER_CELL);
            if (top_c >= isl_lo) {
                top_c = isl_lo - 1;
            } else if (whole && top_c >= c0 && mat != MAT_AIR && !material_is_glass(mat)) {
                return top_c + 1;
            }
        } else {
            top_c = floor_div(BrickTerrain::surface_plate(x, z), PLATES_PER_CELL);
        }
        int c = top_c;
        while (c >= c0 && !opaque(x, c, z)) {
            --c;
        }
        return c + 1;
    }

    /// BrickTerrain::surface_plate (biomes) on column(x, z). `mat` the
    /// material there; `whole`: the generator's for all of that course's
    /// plates (no edit among them), so its opacity is the material's.
    int surface_scan(int x, int z, int &mat, bool &whole) {
        const BColumn c = column(x, z);
        int floor_p = c.low_p - SECTION_BELOW;
        const int dug = deepest_edit_near(floor_div(x, TILE), floor_div(z, TILE));
        if (dug != INT_MAX) {
            floor_p = std::min(floor_p, dug - 6);
        }
        int last_b = INT_MIN;
        int last_v = MAT_AIR;
        const int placed = highest_edit_near(floor_div(x, TILE), floor_div(z, TILE));
        const int from = std::max(c.bound_p, placed);
        whole = false;
        for (int yp = from; yp > floor_p; --yp) {
            int v;
            const int e = any_edits ? edit_at(pack_cell(x, yp, z)) : -1;
            if (e >= 0) {
                v = e;
            } else {
                const int yb = floor_div(yp, PLATES_PER_CELL);
                if (yb != last_b) {
                    last_b = yb;
                    last_v = biome_cell(c, g_field.seed, x, yb, z);
                }
                v = last_v;
            }
            if (v != MAT_AIR) {
                mat = v;
                if (e < 0) {
                    whole = true;
                    const int b0 = floor_div(yp, PLATES_PER_CELL) * PLATES_PER_CELL;
                    for (int p = 0; any_edits && p < PLATES_PER_CELL; ++p) {
                        if (edit_at(pack_cell(x, b0 + p, z)) >= 0) {
                            whole = false;
                        }
                    }
                }
                return yp;
            }
        }
        mat = MAT_AIR;
        return floor_p;
    }

    int sky_floor(int x, int z) {
        if (!in_cols(x, z)) {
            return floor_raw(x, z);
        }
        const size_t k = ki(x, z);
        if (floors[k] == INT_MIN) {
            floors[k] = floor_raw(x, z);
        }
        return floors[k];
    }

    bool sky(int x, int c, int z) { return c >= sky_floor(x, z); }

    /// A cell's level once filled: 15 at and above the sky floor, 0 opaque.
    int light(int x, int c, int z) {
        if (sky(x, c, z)) {
            return SKY_MAX;
        }
        if (!in(x, c, z)) {
            return 0;
        }
        return level[ci(x, c, z)];
    }

    /// The breadth-first fill, exact inside `lo..hi` (absolute cells,
    /// inclusive): seeds are the sky cells within SKY_MAX of the box that
    /// touch a cell below its column's sky floor, and no step is taken where
    /// the light left could not reach the box.
    void fill(const Vector3i &lo, const Vector3i &hi) {
        auto dist = [&](int x, int c, int z) {
            return std::max(0, lo.x - x) + std::max(0, x - hi.x) + std::max(0, lo.y - c)
                    + std::max(0, c - hi.y) + std::max(0, lo.z - z) + std::max(0, z - hi.z);
        };
        std::vector<uint32_t> bucket[SKY_MAX + 1];
        const int sx0 = std::max(x0, lo.x - SKY_MAX), sx1 = std::min(x0 + nx - 1, hi.x + SKY_MAX);
        const int sz0 = std::max(z0, lo.z - SKY_MAX), sz1 = std::min(z0 + nz - 1, hi.z + SKY_MAX);
        const int sc0 = std::max(c0, lo.y - SKY_MAX), sc1 = std::min(c1(), hi.y + SKY_MAX);
        static const int DX[4] = { -1, 1, 0, 0 }, DZ[4] = { 0, 0, -1, 1 };
        for (int z = sz0; z <= sz1; ++z) {
            for (int x = sx0; x <= sx1; ++x) {
                if (dist(x, std::clamp(lo.y, sc0, sc1), z) >= SKY_MAX) {
                    continue;   // too far sideways for any of it to arrive
                }
                const int f = sky_floor(x, z);
                // Its sky cells beside a neighbour's cells under that one's
                // floor; the bottom one also faces down onto opaque, nothing.
                int top = f;
                for (int k = 0; k < 4; ++k) {
                    top = std::max(top, sky_floor(x + DX[k], z + DZ[k]) - 1);
                }
                for (int c = std::max(f, sc0); c <= std::min(top, sc1); ++c) {
                    if (dist(x, c, z) < SKY_MAX) {
                        bucket[SKY_MAX].push_back((uint32_t)ci(x, c, z));
                    }
                }
            }
        }
        const size_t plane = (size_t)nx * nz;
        for (int L = SKY_MAX; L >= 2; --L) {
            const int nl = L - 1;
            for (size_t b = 0; b < bucket[L].size(); ++b) {
                const uint32_t i = bucket[L][b];
                const int c = c0 + (int)(i / plane);
                const size_t r = i % plane;
                const int z = z0 + (int)(r / (size_t)nx);
                const int x = x0 + (int)(r % (size_t)nx);
                if (L < SKY_MAX && level[i] != L) {
                    continue;   // raised since it was queued
                }
                static const int NX[6] = { -1, 1, 0, 0, 0, 0 };
                static const int NY[6] = { 0, 0, -1, 1, 0, 0 };
                static const int NZ[6] = { 0, 0, 0, 0, -1, 1 };
                for (int k = 0; k < 6; ++k) {
                    const int ax = x + NX[k], ac = c + NY[k], az = z + NZ[k];
                    if (!in(ax, ac, az) || dist(ax, ac, az) >= nl) {
                        continue;
                    }
                    const size_t j = ci(ax, ac, az);
                    if (level[j] >= nl || sky(ax, ac, az) || opaque(ax, ac, az)) {
                        continue;
                    }
                    level[j] = (uint8_t)nl;
                    bucket[nl].push_back((uint32_t)j);
                    ++cells_filled;
                }
            }
        }
    }

    /// BLOCK LIGHT from lava, exact inside `lo..hi` like fill(): every lava
    /// cell (x, course, z triples) within SKY_MAX of the box is a seed at 15,
    /// and light steps to the six neighbours one level less through cells
    /// that are not opaque -- sky cells included, which block light ignores.
    /// Returns the seeds used.
    int fill_block(const Vector3i &lo, const Vector3i &hi, const std::vector<int32_t> &lava) {
        auto dist = [&](int x, int c, int z) {
            return std::max(0, lo.x - x) + std::max(0, x - hi.x) + std::max(0, lo.y - c)
                    + std::max(0, c - hi.y) + std::max(0, lo.z - z) + std::max(0, z - hi.z);
        };
        block.assign(state.size(), 0);
        std::vector<uint32_t> bucket[SKY_MAX + 1];
        int seeds = 0;
        for (size_t k = 0; k + 2 < lava.size(); k += 3) {
            const int x = lava[k], c = lava[k + 1], z = lava[k + 2];
            if (!in(x, c, z) || dist(x, c, z) >= SKY_MAX || opaque(x, c, z)) {
                continue;
            }
            const size_t i = ci(x, c, z);
            if (block[i] == SKY_MAX) {
                continue;
            }
            block[i] = SKY_MAX;
            bucket[SKY_MAX].push_back((uint32_t)i);
            ++seeds;
        }
        const size_t plane = (size_t)nx * nz;
        static const int NX[6] = { -1, 1, 0, 0, 0, 0 };
        static const int NY[6] = { 0, 0, -1, 1, 0, 0 };
        static const int NZ[6] = { 0, 0, 0, 0, -1, 1 };
        for (int L = SKY_MAX; L >= 2; --L) {
            const int nl = L - 1;
            for (size_t b = 0; b < bucket[L].size(); ++b) {
                const uint32_t i = bucket[L][b];
                if (block[i] != L) {
                    continue;   // raised since it was queued
                }
                const int c = c0 + (int)(i / plane);
                const size_t r = i % plane;
                const int z = z0 + (int)(r / (size_t)nx);
                const int x = x0 + (int)(r % (size_t)nx);
                for (int k = 0; k < 6; ++k) {
                    const int ax = x + NX[k], ac = c + NY[k], az = z + NZ[k];
                    if (!in(ax, ac, az) || dist(ax, ac, az) >= nl) {
                        continue;
                    }
                    const size_t j = ci(ax, ac, az);
                    if (block[j] >= nl || opaque(ax, ac, az)) {
                        continue;
                    }
                    block[j] = (uint8_t)nl;
                    bucket[nl].push_back((uint32_t)j);
                    ++block_filled;
                }
            }
        }
        return seeds;
    }

    int block_light(int x, int c, int z) const {
        if (block.empty() || !in(x, c, z)) {
            return 0;
        }
        return block[ci(x, c, z)];
    }
};


// --- kept light (Docs/HandoffEditCells.md step 4) ---------------------------------
//
// Sky light by light cell, kept: 32 x 32 columns x 32 courses a chunk (a
// tile's footprint), each cell 0..15 or LIGHT_OPAQUE; a chunk all one value
// (all sky above the ground, all rock under it) is kept as that value alone.
// A fresh chunk is SkyGrid's exact fill over it; a bake reads the chunks its
// vertices need (making the missing ones), and a writer call updates the kept
// chunks near what it changed (light removed and re-added, as block games do)
// and names every tile and section that reads a changed cell.
constexpr int LC = 32;
constexpr uint8_t LIGHT_OPAQUE = 255;
struct LightChunk {
    std::shared_ptr<const std::vector<uint8_t>> v;   ///< LC^3, x fastest, then z, then course; null: all `fill`
    uint8_t fill = 0;
    uint8_t at(int i) const { return v ? (*v)[(size_t)i] : fill; }
};
struct LightStore {
    std::mutex lock;
    struct Entry {
        uint32_t field = 0;
        uint64_t used = 0;
        LightChunk c;
    };
    std::unordered_map<uint64_t, Entry> chunks;
    uint64_t clock = 0, epoch = 0;
    int64_t made = 0, hits = 0, refused = 0, updates = 0, quiet = 0, fallbacks = 0, changed = 0;
    double update_worst_ms = 0.0;
};
LightStore g_lstore;
/// Kept chunks at most (most are one value: a few bytes).
constexpr size_t LIGHT_MAX = 4096;

inline uint64_t lchunk_key(int cx, int cy, int cz) {
    return ((uint64_t)(cx & 0x1FFFFF) << 42) | ((uint64_t)(cy & 0x1FFFFF) << 21) | (uint64_t)(cz & 0x1FFFFF);
}
inline int lidx(int x, int c, int z) {
    return (x - floor_div(x, LC) * LC) + LC * ((z - floor_div(z, LC) * LC) + LC * (c - floor_div(c, LC) * LC));
}

/// A chunk filled afresh from the cells (live where kept): SkyGrid's exact
/// fill over it, seeds from SKY_MAX round it.
LightChunk light_chunk_fresh(int cx, int cy, int cz) {
    SkyGrid g;
    g.init(cx * LC - SKY_PAD, cz * LC - SKY_PAD, cy * LC - SKY_PAD, LC + 2 * SKY_PAD, LC + 2 * SKY_PAD,
            LC + 2 * SKY_PAD);
    const Vector3i lo(cx * LC, cy * LC, cz * LC), hi(lo.x + LC - 1, lo.y + LC - 1, lo.z + LC - 1);
    g.fill(lo, hi);
    auto v = std::make_shared<std::vector<uint8_t>>((size_t)LC * LC * LC);
    std::vector<uint8_t> &out_v = *v;
    // Column by column: its sky floor once (every cell at or over it is sky,
    // 15 -- none of them opaque), the cells under it opaque or their level.
    for (int z = 0; z < LC; ++z) {
        for (int x = 0; x < LC; ++x) {
            const int ax = lo.x + x, az = lo.z + z;
            const int f = g.sky_floor(ax, az);
            const LiveColumn *lcol = g.live_col(ax, az);
            for (int c = 0; c < LC; ++c) {
                const int ac = lo.y + c;
                const size_t i = (size_t)x + LC * ((size_t)z + LC * (size_t)c);
                if (ac >= f) {
                    out_v[i] = (uint8_t)SKY_MAX;
                    continue;
                }
                bool opq;
                const int yp0 = ac * PLATES_PER_CELL;
                if (lcol != nullptr && yp0 >= lcol->y0 && yp0 + PLATES_PER_CELL - 1 < lcol->y0 + lcol->n) {
                    opq = true;
                    for (int p = 0; p < PLATES_PER_CELL && opq; ++p) {
                        const uint8_t m = lcol->at(yp0 + p);
                        opq = m != MAT_AIR && !material_is_glass(m);
                    }
                } else {
                    opq = g.opaque(ax, ac, az);   // the grid's (deep live cells, else generator)
                }
                out_v[i] = opq ? LIGHT_OPAQUE : g.level[g.ci(ax, ac, az)];
            }
        }
    }
    bool uniform = true;
    const uint8_t first = out_v[0];
    for (size_t i = 1; i < out_v.size(); ++i) {
        if (out_v[i] != first) {
            uniform = false;
            break;
        }
    }
    LightChunk out;
    if (uniform) {
        out.fill = first;
    } else {
        out.v = std::move(v);
    }
    return out;
}

/// The kept chunk, or one made now (kept unless an edit's update ran
/// meanwhile: the store's epoch).
LightChunk light_chunk(int cx, int cy, int cz) {
    const uint64_t k = lchunk_key(cx, cy, cz);
    const uint32_t field = field_serial();
    uint64_t e0;
    {
        std::lock_guard<std::mutex> lk(g_lstore.lock);
        auto it = g_lstore.chunks.find(k);
        if (it != g_lstore.chunks.end()) {
            if (it->second.field == field) {
                it->second.used = ++g_lstore.clock;
                ++g_lstore.hits;
                return it->second.c;
            }
            g_lstore.chunks.erase(it);
        }
        e0 = g_lstore.epoch;
    }
    LightChunk made = light_chunk_fresh(cx, cy, cz);
    std::lock_guard<std::mutex> lk(g_lstore.lock);
    if (g_lstore.epoch != e0 || field_serial() != field) {
        ++g_lstore.refused;
        return made;
    }
    if (g_lstore.chunks.size() >= LIGHT_MAX) {
        std::vector<uint64_t> used;
        used.reserve(g_lstore.chunks.size());
        for (const auto &e : g_lstore.chunks) {
            used.push_back(e.second.used);
        }
        const size_t q = used.size() / 4;
        std::nth_element(used.begin(), used.begin() + q, used.end());
        const uint64_t cut = used[q];
        for (auto it = g_lstore.chunks.begin(); it != g_lstore.chunks.end();) {
            it = it->second.used <= cut ? g_lstore.chunks.erase(it) : std::next(it);
        }
    }
    ++g_lstore.made;
    g_lstore.chunks[k] = LightStore::Entry{ field, ++g_lstore.clock, made };
    return made;
}


/// A cell's opacity now (all its plates solid, none glass): the live cells,
/// else the generator and the edits.
bool cell_opaque_now(int x, int c, int z) {
    for (int p = 0; p < PLATES_PER_CELL; ++p) {
        const int m = g_field.solid_at(x, c * PLATES_PER_CELL + p, z);
        if (m == MAT_AIR || material_is_glass(m)) {
            return false;
        }
    }
    return true;
}

/// A column's sky floor now: one over its highest opaque course.
int floor_now(int x, int z) {
    LiveColumn lc;
    if (live_column(x, z, lc) && live_reaches_top(lc, x, z)) {
        const int hi_c = floor_div(lc.y0 + lc.n, PLATES_PER_CELL) - 1;
        const int lo_c = floor_div(lc.y0 + PLATES_PER_CELL - 1, PLATES_PER_CELL);
        for (int c = hi_c; c >= lo_c; --c) {
            bool all = true;
            for (int p = 0; p < PLATES_PER_CELL && all; ++p) {
                const uint8_t m = lc.at(c * PLATES_PER_CELL + p);
                all = m != MAT_AIR && !material_is_glass(m);
            }
            if (all) {
                return c + 1;
            }
        }
    }
    int c = floor_div(BrickTerrain::surface_plate(x, z), PLATES_PER_CELL);
    const int stop = floor_div(biome_bedrock_plate(), PLATES_PER_CELL) - 1;
    while (c > stop && !cell_opaque_now(x, c, z)) {
        --c;
    }
    return c + 1;
}

/// One writer call's cells, noted before they change.
struct LightNote {
    std::unordered_map<int64_t, int> old_floor;   ///< column (pack_cell(x, 0, z)) -> its floor before
    std::unordered_set<int64_t> courses;          ///< pack_cell(x, course, z)
    std::unordered_map<int64_t, bool> old_opaque; ///< each course's opacity before
};
thread_local LightNote t_ln;
/// What the last update named: tiles, and the plates whose light changed.
thread_local std::set<std::pair<int, int>> t_light_tiles;
/// Each named tile's highest course named (step 7: a light change under a
/// tile's floor is the deep sections' alone).
thread_local std::map<std::pair<int, int>, int> t_light_tile_c;
thread_local Vector3i t_light_lo, t_light_hi;
thread_local bool t_light_box = false;

void light_name_cell(int x, int c, int z) {
    // A tile's bake reads the 8 cells round a point half a cell out of each
    // vertex: a cell past its edge (two at the far side), four for behind
    // faces (their point walks through the sample's margin, 2 studs, and the
    // cells round it are the two past that: 3 left one stale in
    // terrain_edit_bench_probe --edges, 2026-12-23). Overlay bricks' faces
    // are read only where the tile drew them.
    constexpr int READ = 4;
    for (int tz = floor_div(z - READ, TILE); tz <= floor_div(z + READ, TILE); ++tz) {
        for (int tx = floor_div(x - READ, TILE); tx <= floor_div(x + READ, TILE); ++tx) {
            t_light_tiles.insert({ tx, tz });
            auto it = t_light_tile_c.find({ tx, tz });
            if (it == t_light_tile_c.end()) {
                t_light_tile_c[{ tx, tz }] = c;
            } else {
                it->second = std::max(it->second, c);
            }
        }
    }
    const Vector3i lo(x, c * PLATES_PER_CELL, z), hi(x, c * PLATES_PER_CELL + PLATES_PER_CELL - 1, z);
    if (!t_light_box) {
        t_light_lo = lo;
        t_light_hi = hi;
        t_light_box = true;
    } else {
        t_light_lo = Vector3i(std::min(t_light_lo.x, lo.x), std::min(t_light_lo.y, lo.y), std::min(t_light_lo.z, lo.z));
        t_light_hi = Vector3i(std::max(t_light_hi.x, hi.x), std::max(t_light_hi.y, hi.y), std::max(t_light_hi.z, hi.z));
    }
}

/// The kept chunks an update reads and changes: copies made on first write,
/// put in the store when it ends (the store's lock held all the while).
/// EVERY CHANGE OF THE KEPT LIGHT, as boxes of light cells (stud x course),
/// numbered (Docs/HandoffEditCells.md 5a): a region baked with the light at
/// number n keeps its CUSTOM0 while no later box meets the cells its vertices
/// read. A box from INT_MIN to INT_MAX: everything (the store cleared).
struct LightLog {
    struct Entry {
        uint64_t seq;
        Vector3i lo, hi;
    };
    std::mutex lock;
    uint64_t seq = 1;
    uint64_t dropped_to = 0;   ///< entries up to here are gone: anything older is stale
    std::deque<Entry> e;
    static constexpr size_t MAX = 8192;
};
static LightLog g_light_log;

static uint64_t light_log_seq() {
    std::lock_guard<std::mutex> lk(g_light_log.lock);
    return g_light_log.seq;
}

static void light_log_add(const Vector3i &lo, const Vector3i &hi) {
    std::lock_guard<std::mutex> lk(g_light_log.lock);
    g_light_log.e.push_back(LightLog::Entry{ g_light_log.seq++, lo, hi });
    while (g_light_log.e.size() > LightLog::MAX) {
        g_light_log.dropped_to = g_light_log.e.front().seq;
        g_light_log.e.pop_front();
    }
}

/// The light cells a region's vertices read, as a course range per 4 x 4
/// block of a 12 x 12 grid from the tile's corner less 8 studs (5a): a
/// crater's walls read courses far apart, and one box over them all was lit
/// again by any change between. `over`: a read fell outside the grid.
constexpr int LBLOCK = 4, LBLOCKS = 12, LBLOCK_PAD = 8;
struct LightReads {
    std::array<int16_t, LBLOCKS * LBLOCKS * 2> c;
    bool over = false;
    LightReads() {
        for (int i = 0; i < LBLOCKS * LBLOCKS; ++i) {
            c[(size_t)i * 2] = INT16_MAX;
            c[(size_t)i * 2 + 1] = INT16_MIN;
        }
    }
    void note(int gx0, int gz0, int x, int cc, int z) {
        const int bx = floor_div(x - gx0 + LBLOCK_PAD, LBLOCK), bz = floor_div(z - gz0 + LBLOCK_PAD, LBLOCK);
        if (bx < 0 || bz < 0 || bx >= LBLOCKS || bz >= LBLOCKS) {
            over = true;
            return;
        }
        const size_t i = (size_t)(bx + LBLOCKS * bz) * 2;
        c[i] = (int16_t)std::min<int>(c[i], cc);
        c[i + 1] = (int16_t)std::max<int>(c[i + 1], cc);
    }
    bool meets(int gx0, int gz0, const Vector3i &lo, const Vector3i &hi) const {
        const int bx0 = std::max(floor_div(lo.x - gx0 + LBLOCK_PAD, LBLOCK), 0);
        const int bx1 = std::min(floor_div(hi.x - gx0 + LBLOCK_PAD, LBLOCK), LBLOCKS - 1);
        const int bz0 = std::max(floor_div(lo.z - gz0 + LBLOCK_PAD, LBLOCK), 0);
        const int bz1 = std::min(floor_div(hi.z - gz0 + LBLOCK_PAD, LBLOCK), LBLOCKS - 1);
        for (int bz = bz0; bz <= bz1; ++bz) {
            for (int bx = bx0; bx <= bx1; ++bx) {
                const size_t i = (size_t)(bx + LBLOCKS * bz) * 2;
                if (c[i] <= hi.y && c[i + 1] >= lo.y) {
                    return true;
                }
            }
        }
        return false;
    }
};

/// Did the light change, after number `since`, where `reads` (when given)
/// says a region read it?
static bool light_log_hit_reads(uint64_t since, const Vector3i &lo, const Vector3i &hi, const LightReads &reads,
        int gx0, int gz0) {
    std::lock_guard<std::mutex> lk(g_light_log.lock);
    if (since <= g_light_log.dropped_to) {
        return true;
    }
    for (auto it = g_light_log.e.rbegin(); it != g_light_log.e.rend() && it->seq >= since; ++it) {
        if (it->lo.x <= hi.x && it->hi.x >= lo.x && it->lo.y <= hi.y && it->hi.y >= lo.y
                && it->lo.z <= hi.z && it->hi.z >= lo.z) {
            // Clipped to (huge entries: "everything") the box, then by block.
            const Vector3i a(std::max(it->lo.x, lo.x), std::max(it->lo.y, lo.y), std::max(it->lo.z, lo.z));
            const Vector3i b(std::min(it->hi.x, hi.x), std::min(it->hi.y, hi.y), std::min(it->hi.z, hi.z));
            if (reads.over || reads.meets(gx0, gz0, a, b)) {
                return true;
            }
        }
    }
    return false;
}

/// Did the light change, after number `since`, anywhere in [lo, hi]?
static bool light_log_hit(uint64_t since, const Vector3i &lo, const Vector3i &hi) {
    std::lock_guard<std::mutex> lk(g_light_log.lock);
    if (since <= g_light_log.dropped_to) {
        return true;
    }
    for (auto it = g_light_log.e.rbegin(); it != g_light_log.e.rend() && it->seq >= since; ++it) {
        if (it->lo.x <= hi.x && it->hi.x >= lo.x && it->lo.y <= hi.y && it->hi.y >= lo.y
                && it->lo.z <= hi.z && it->hi.z >= lo.z) {
            return true;
        }
    }
    return false;
}

struct LightWork {
    std::unordered_map<uint64_t, std::shared_ptr<std::vector<uint8_t>>> w;
    bool missing = false;
    int64_t changed = 0;
    /// The cells it changed, a box (light_log_add).
    Vector3i lo{ INT_MAX, INT_MAX, INT_MAX }, hi{ INT_MIN, INT_MIN, INT_MIN };
    int last_cx = INT_MIN, last_cy = INT_MIN, last_cz = INT_MIN;
    const LightChunk *last_base = nullptr;
    std::vector<uint8_t> *last_w = nullptr;
    bool seek(int x, int c, int z) {
        const int cx = x >> 5, cy = c >> 5, cz = z >> 5;
        if (cx == last_cx && cy == last_cy && cz == last_cz) {
            return last_base != nullptr || last_w != nullptr;
        }
        last_cx = cx;
        last_cy = cy;
        last_cz = cz;
        last_base = nullptr;
        last_w = nullptr;
        const uint64_t k = lchunk_key(cx, cy, cz);
        auto wi = w.find(k);
        if (wi != w.end()) {
            last_w = wi->second.get();
            return true;
        }
        auto it = g_lstore.chunks.find(k);
        if (it == g_lstore.chunks.end() || it->second.field != field_serial()) {
            return false;
        }
        last_base = &it->second.c;
        return true;
    }
    int get(int x, int c, int z) {
        if (!seek(x, c, z)) {
            missing = true;
            return -1;
        }
        const int i = (x & 31) + LC * ((z & 31) + LC * (c & 31));
        return last_w != nullptr ? (*last_w)[(size_t)i] : last_base->at(i);
    }
    void set(int x, int c, int z, int v) {
        const int cur = get(x, c, z);
        if (cur < 0 || cur == v) {
            return;
        }
        lo = Vector3i(std::min(lo.x, x), std::min(lo.y, c), std::min(lo.z, z));
        hi = Vector3i(std::max(hi.x, x), std::max(hi.y, c), std::max(hi.z, z));
        if (last_w == nullptr) {
            const uint64_t k = lchunk_key(x >> 5, c >> 5, z >> 5);
            auto copy = std::make_shared<std::vector<uint8_t>>((size_t)LC * LC * LC);
            for (int i = 0; i < LC * LC * LC; ++i) {
                (*copy)[(size_t)i] = last_base->at(i);
            }
            last_w = copy.get();
            w[k] = std::move(copy);
            last_base = nullptr;
        }
        (*last_w)[(size_t)((x & 31) + LC * ((z & 31) + LC * (c & 31)))] = (uint8_t)v;
        ++changed;
        light_name_cell(x, c, z);
    }
};

/// WARM THE KEPT LIGHT (Docs/HandoffEditCells.md 5d): every chunk over tile
/// (tx, tz)'s columns from 16 courses under its lowest sky floor to 16 over
/// its highest, made now if it is not kept. Unedited ground is lit by each
/// bake's own fill (light_kept_for), so its chunks did not exist: the first
/// edit there could not update them, fell back to naming its whole reach
/// (6 tiles, every region relit, 17-33 ms a tile) and the chunks were made
/// inside those bakes -- that shot's hole drawn 3-4 frames late, the next
/// shots there 2-3. Made here, on a worker, the update finds them. A chunk is
/// SkyGrid's exact fill (light_chunk_fresh), so a bake's own fill and the
/// kept chunk agree byte for byte: what tiles read does not change.
int warm_chunks(int cx0, int cx1, int cy0, int cy1, int cz0, int cz1);
int warm_light_tile(int tx, int tz) {
    if (!g_kept_light.load(std::memory_order_relaxed) || !g_sky_light.load(std::memory_order_relaxed)) {
        return 0;
    }
    const int x0 = tx * TILE, z0 = tz * TILE;
    int fmin = INT_MAX, fmax = INT_MIN;
    for (int z = z0; z < z0 + TILE; z += 4) {
        for (int x = x0; x < x0 + TILE; x += 4) {
            for (int k = 0; k < 4; ++k) {
                // Each 4 x 4 block's corners and middle: a pit narrower than
                // the step still reaches the band through the margin.
                const int f = floor_now(x + (k & 1) * 3, z + (k >> 1) * 3);
                fmin = std::min(fmin, f);
                fmax = std::max(fmax, f);
            }
        }
    }
    if (fmin > fmax) {
        return 0;
    }
    // A chunk more each way: a bake's behind walks and caves read past the
    // light's reach from the floors (the burst made 5 chunks in its bakes
    // with the band alone).
    const int cy0 = floor_div(fmin - SKY_MAX - 1, LC) - 1, cy1 = floor_div(fmax + SKY_MAX + 1, LC) + 1;
    const int cx0 = floor_div(x0, LC), cx1 = floor_div(x0 + TILE - 1, LC);
    const int cz0 = floor_div(z0, LC), cz1 = floor_div(z0 + TILE - 1, LC);
    return warm_chunks(cx0, cx1, cy0, cy1, cz0, cz1);
}

/// Every kept chunk in the box (chunk coordinates) made now if not kept;
/// the count made.
int warm_chunks(int cx0, int cx1, int cy0, int cy1, int cz0, int cz1) {
    const uint32_t field = field_serial();
    int made = 0;
    for (int cy = cy0; cy <= cy1; ++cy) {
        for (int cz = cz0; cz <= cz1; ++cz) {
            for (int cx = cx0; cx <= cx1; ++cx) {
                bool have = false;
                {
                    std::lock_guard<std::mutex> lk(g_lstore.lock);
                    auto it = g_lstore.chunks.find(lchunk_key(cx, cy, cz));
                    have = it != g_lstore.chunks.end() && it->second.field == field;
                }
                if (!have) {
                    light_chunk(cx, cy, cz);
                    ++made;
                }
            }
        }
    }
    return made;
}

/// WARM A DEEP SECTION'S LIGHT (5d; the deep tier, step 7): the chunks over
/// section (tx, sy, tz)'s courses and a chunk above and below (light from a
/// cave reaches 15 courses), so a first edit in a cave updates them in place
/// instead of naming its whole reach. warm_light_tile covers only the surface
/// band.
int warm_light_section(int tx, int sy, int tz) {
    if (!g_kept_light.load(std::memory_order_relaxed) || !g_sky_light.load(std::memory_order_relaxed)) {
        return 0;
    }
    const int c0 = floor_div(sy * DEEP_SECTION_PLATES, PLATES_PER_CELL);
    const int c1 = floor_div(sy * DEEP_SECTION_PLATES + DEEP_SECTION_PLATES - 1, PLATES_PER_CELL);
    const int x0 = tx * TILE, z0 = tz * TILE;
    return warm_chunks(floor_div(x0, LC), floor_div(x0 + TILE - 1, LC), floor_div(c0, LC) - 1,
            floor_div(c1, LC) + 1, floor_div(z0, LC), floor_div(z0 + TILE - 1, LC));
}

/// The kept light after one writer call (main thread, its cells published):
/// every cell whose state changed (opacity; sky, between a column's old and
/// new floor) set, light removed where it darkened and added back from what
/// still lights it, then spread -- the fill's rule, so the result equals a
/// fresh fill. A kept chunk it needs missing (an edit far from the eye):
/// the chunks round the edit dropped and every tile within reach named.
void light_update() {
    cell_log_flush();
    if (t_ln.courses.empty()) {
        return;
    }
    const uint64_t u0 = Time::get_singleton()->get_ticks_usec();
    LightNote note;
    std::swap(note, t_ln);
    // Edited columns: their courses' range, old and new floors.
    struct Col { int x, z, lo, hi, fo, fn; };
    std::unordered_map<int64_t, Col> cols;
    for (int64_t ck : note.courses) {
        const int x = (int)((ck >> 42) & 0x1FFFFF), c = (int)((ck >> 21) & 0x1FFFFF), z = (int)(ck & 0x1FFFFF);
        const int sx = x >= (1 << 20) ? x - (1 << 21) : x, sc = c >= (1 << 20) ? c - (1 << 21) : c;
        const int sz = z >= (1 << 20) ? z - (1 << 21) : z;
        const int64_t col = pack_cell(sx, 0, sz);
        auto it = cols.find(col);
        if (it == cols.end()) {
            const auto of = note.old_floor.find(col);
            cols[col] = Col{ sx, sz, sc, sc, of != note.old_floor.end() ? of->second : INT_MIN, 0 };
        } else {
            it->second.lo = std::min(it->second.lo, sc);
            it->second.hi = std::max(it->second.hi, sc);
        }
    }
    for (auto &kv : cols) {
        kv.second.fn = floor_now(kv.second.x, kv.second.z);
    }
    auto is_edited = [&](int x, int c, int z) { return note.courses.count(pack_cell(x, c, z)) > 0; };

    std::lock_guard<std::mutex> lk(g_lstore.lock);
    ++g_lstore.epoch;
    ++g_lstore.updates;
    LightWork W;
    std::vector<std::array<int, 4>> rem;
    std::vector<std::array<int, 3>> add, relight;
    bool ok = true;
    // 1. Every cell whose state changed: from the top edited course of each
    // column down past both floors.
    for (auto &kv : cols) {
        const Col &cl = kv.second;
        const int lowest = std::min(std::min(cl.lo, cl.fn), cl.fo == INT_MIN ? cl.lo : cl.fo);
        // The column's live cells once (a lock a column, not a plate).
        LiveColumn lcol;
        const bool have_lcol = live_column(cl.x, cl.z, lcol);
        auto opaque_now = [&](int c) -> bool {
            const int yp0 = c * PLATES_PER_CELL;
            if (have_lcol && lcol.has(yp0) && lcol.has(yp0 + PLATES_PER_CELL - 1)) {
                for (int p = 0; p < PLATES_PER_CELL; ++p) {
                    const uint8_t m = lcol.at(yp0 + p);
                    if (m == MAT_AIR || material_is_glass(m)) {
                        return false;
                    }
                }
                return true;
            }
            return cell_opaque_now(cl.x, c, cl.z);
        };
        for (int c = std::max(cl.hi, std::max(cl.fn, cl.fo)); c >= lowest - 1 && ok; --c) {
            const int ov = W.get(cl.x, c, cl.z);
            if (ov < 0) {
                ok = false;
                break;
            }
            const bool oopq = ov == LIGHT_OPAQUE, osky = ov == SKY_MAX;
            const bool nopq = is_edited(cl.x, c, cl.z) ? opaque_now(c) : oopq;
            const bool nsky = !nopq && c >= cl.fn;
            if (nopq == oopq && nsky == osky) {
                continue;
            }
            if (nopq) {
                W.set(cl.x, c, cl.z, LIGHT_OPAQUE);
                if (ov > 0 && ov <= SKY_MAX) {
                    rem.push_back({ cl.x, c, cl.z, ov });
                }
            } else if (nsky) {
                W.set(cl.x, c, cl.z, SKY_MAX);
                add.push_back({ cl.x, c, cl.z });
            } else {
                W.set(cl.x, c, cl.z, 0);
                if (ov > 0 && ov <= SKY_MAX) {
                    rem.push_back({ cl.x, c, cl.z, ov });
                }
                relight.push_back({ cl.x, c, cl.z });
            }
        }
        if (!ok) {
            break;
        }
    }
    static const int NX[6] = { -1, 1, 0, 0, 0, 0 };
    static const int NY[6] = { 0, 0, -1, 1, 0, 0 };
    static const int NZ[6] = { 0, 0, 0, 0, -1, 1 };
    // 2. Light that came through what darkened goes; what lit it from
    // elsewhere is where it comes back from.
    for (size_t i = 0; i < rem.size() && ok; ++i) {
        const auto r = rem[i];
        for (int k = 0; k < 6; ++k) {
            const int x = r[0] + NX[k], c = r[1] + NY[k], z = r[2] + NZ[k];
            const int nv = W.get(x, c, z);
            if (nv < 0) {
                ok = false;
                break;
            }
            if (nv == LIGHT_OPAQUE) {
                continue;
            }
            if (nv == SKY_MAX) {
                add.push_back({ x, c, z });
                continue;
            }
            if (nv != 0 && nv < r[3]) {
                W.set(x, c, z, 0);
                rem.push_back({ x, c, z, nv });
            } else if (nv >= r[3]) {
                add.push_back({ x, c, z });
            }
        }
    }
    // 3. Cells opened in the dark take their brightest neighbour less one.
    for (size_t i = 0; i < relight.size() && ok; ++i) {
        const auto r = relight[i];
        int best = 0;
        for (int k = 0; k < 6; ++k) {
            const int nv = W.get(r[0] + NX[k], r[1] + NY[k], r[2] + NZ[k]);
            if (nv < 0) {
                ok = false;
                break;
            }
            if (nv != LIGHT_OPAQUE) {
                best = std::max(best, nv - 1);
            }
        }
        if (ok && best > 0) {
            W.set(r[0], r[1], r[2], best);
            add.push_back({ r[0], r[1], r[2] });
        }
    }
    // 4. Spread, brightest first (the fill's buckets).
    if (ok) {
        std::vector<std::array<int, 3>> bucket[SKY_MAX + 1];
        for (const auto &a : add) {
            const int v = W.get(a[0], a[1], a[2]);
            if (v >= 2 && v <= SKY_MAX) {
                bucket[v].push_back(a);
            }
        }
        for (int L = SKY_MAX; L >= 2 && ok; --L) {
            for (size_t i = 0; i < bucket[L].size() && ok; ++i) {
                const auto a = bucket[L][i];
                if (W.get(a[0], a[1], a[2]) != L) {
                    continue;
                }
                for (int k = 0; k < 6; ++k) {
                    const int x = a[0] + NX[k], c = a[1] + NY[k], z = a[2] + NZ[k];
                    const int nv = W.get(x, c, z);
                    if (nv < 0) {
                        ok = false;
                        break;
                    }
                    if (nv == LIGHT_OPAQUE || nv == SKY_MAX || nv >= L - 1) {
                        continue;
                    }
                    W.set(x, c, z, L - 1);
                    bucket[L - 1].push_back({ x, c, z });
                }
            }
        }
    }
    if (ok) {
        // The cells whose light ENDS different (5a's change log): light taken
        // away and given back the same is not a change to anyone's vertices.
        Vector3i dlo(INT_MAX, INT_MAX, INT_MAX), dhi(INT_MIN, INT_MIN, INT_MIN);
        for (auto &kv : W.w) {
            auto it = g_lstore.chunks.find(kv.first);
            if (it == g_lstore.chunks.end()) {
                continue;
            }
            const std::vector<uint8_t> &v = *kv.second;
            {
                auto unpack = [&](int sh) {
                    int q = (int)((kv.first >> sh) & 0x1FFFFF);
                    return q >= (1 << 20) ? q - (1 << 21) : q;
                };
                const int bx = unpack(42) * LC, bc = unpack(21) * LC, bz = unpack(0) * LC;
                const LightChunk &was = it->second.c;
                for (int i = 0; i < LC * LC * LC; ++i) {
                    if (v[(size_t)i] != was.at(i)) {
                        const int x = bx + (i % LC), z = bz + ((i / LC) % LC), c = bc + i / (LC * LC);
                        dlo = Vector3i(std::min(dlo.x, x), std::min(dlo.y, c), std::min(dlo.z, z));
                        dhi = Vector3i(std::max(dhi.x, x), std::max(dhi.y, c), std::max(dhi.z, z));
                    }
                }
            }
            bool uniform = true;
            for (size_t i = 1; i < v.size() && uniform; ++i) {
                uniform = v[i] == v[0];
            }
            LightChunk lc;
            if (uniform) {
                lc.fill = v[0];
            } else {
                lc.v = kv.second;
            }
            it->second.c = lc;
        }
        g_lstore.changed += W.changed;
        if (W.changed == 0) {
            ++g_lstore.quiet;
        }
        if (dlo.x <= dhi.x) {
            light_log_add(dlo, dhi);
        }
    } else {
        // A chunk it needed is not kept (ground never edited, or far from
        // the eye: lit by each bake's own fill). Every cell whose state
        // changed is named (its tiles and sections); the whole reach only if
        // light can spread from the change -- a changed cell, or a neighbour
        // of one, open air under its column's sky floor (a cave, an
        // overhang). A shot into open ground spreads nothing.
        ++g_lstore.fallbacks;
        std::unordered_map<int64_t, int> floors;
        auto floor_of = [&](int x, int z) {
            const int64_t k = pack_cell(x, 0, z);
            auto it = floors.find(k);
            if (it != floors.end()) {
                return it->second;
            }
            const auto c = cols.find(k);
            const int f = c != cols.end() ? c->second.fn : floor_now(x, z);
            floors[k] = f;
            return f;
        };
        auto dark_open = [&](int x, int c, int z) {
            return c < floor_of(x, z) && !cell_opaque_now(x, c, z);
        };
        bool spread = false;
        int x0 = INT_MAX, x1 = INT_MIN, z0 = INT_MAX, z1 = INT_MIN, c0 = INT_MAX, c1 = INT_MIN;
        auto changed_cell = [&](int x, int c, int z, bool was_dark_open, bool now_dark_open) {
            light_name_cell(x, c, z);
            x0 = std::min(x0, x); x1 = std::max(x1, x);
            z0 = std::min(z0, z); z1 = std::max(z1, z);
            c0 = std::min(c0, c); c1 = std::max(c1, c);
            if (spread) {
                return;
            }
            if (was_dark_open || now_dark_open) {
                spread = true;
                return;
            }
            for (int k = 0; k < 6 && !spread; ++k) {
                spread = dark_open(x + NX[k], c + NY[k], z + NZ[k]);
            }
        };
        for (const auto &kv : cols) {
            const Col &cl = kv.second;
            const int fo = cl.fo == INT_MIN ? cl.fn : cl.fo;
            for (int c = std::min(fo, cl.fn); c < std::max(fo, cl.fn); ++c) {
                // Sky in one and not the other (opacity unchanged there, or
                // an edited course, also seen below).
                const bool opq = cell_opaque_now(cl.x, c, cl.z);
                changed_cell(cl.x, c, cl.z, !opq && c < fo, !opq && c < cl.fn);
            }
        }
        for (int64_t ck : note.courses) {
            const int ux = (int)((ck >> 42) & 0x1FFFFF), uc = (int)((ck >> 21) & 0x1FFFFF), uz = (int)(ck & 0x1FFFFF);
            const int x = ux >= (1 << 20) ? ux - (1 << 21) : ux, c = uc >= (1 << 20) ? uc - (1 << 21) : uc;
            const int z = uz >= (1 << 20) ? uz - (1 << 21) : uz;
            const auto oo = note.old_opaque.find(ck);
            const bool was = oo != note.old_opaque.end() ? oo->second : true;
            const bool now = cell_opaque_now(x, c, z);
            if (was == now) {
                continue;
            }
            const Col &cl = cols[pack_cell(x, 0, z)];
            const int fo = cl.fo == INT_MIN ? cl.fn : cl.fo;
            changed_cell(x, c, z, !was && c < fo, !now && c < cl.fn);
        }
        if (x0 <= x1) {
            x0 -= SKY_MAX + 1;
            x1 += SKY_MAX + 1;
            z0 -= SKY_MAX + 1;
            z1 += SKY_MAX + 1;
            c0 -= SKY_MAX + 1;
            c1 += SKY_MAX + 1;
            // What may have changed: the whole reach if light can spread,
            // else only the changed cells (the chunks dropped come back the
            // same everywhere else).
            if (spread) {
                light_log_add(Vector3i(x0, c0, z0), Vector3i(x1, c1, z1));
            } else {
                light_log_add(Vector3i(x0 + SKY_MAX + 1, c0 + SKY_MAX + 1, z0 + SKY_MAX + 1),
                        Vector3i(x1 - SKY_MAX - 1, c1 - SKY_MAX - 1, z1 - SKY_MAX - 1));
            }
            // Kept chunks it can reach are stale now: dropped.
            for (auto it = g_lstore.chunks.begin(); it != g_lstore.chunks.end();) {
                auto unpack = [&](int sh) {
                    int v = (int)((it->first >> sh) & 0x1FFFFF);
                    return v >= (1 << 20) ? v - (1 << 21) : v;
                };
                const int cx = unpack(42), cy = unpack(21), cz = unpack(0);
                const bool hit = cx * LC <= x1 && cx * LC + LC - 1 >= x0 && cz * LC <= z1 && cz * LC + LC - 1 >= z0
                        && cy * LC <= c1 && cy * LC + LC - 1 >= c0;
                it = hit ? g_lstore.chunks.erase(it) : std::next(it);
            }
            if (spread) {
                light_name_cell(x0, c0, z0);
                light_name_cell(x1, c1, z1);
                for (int z = z0; z <= z1; z += TILE / 2) {
                    for (int x = x0; x <= x1; x += TILE / 2) {
                        light_name_cell(x, c0, z);
                        // Its top too: a tile is told apart from the deep
                        // sections under it by the highest course named.
                        light_name_cell(x, c1, z);
                    }
                }
            }
        }
    }
    g_lstore.update_worst_ms = std::max(g_lstore.update_worst_ms, ms_since(u0));
}

/// A bake's view of the kept light: chunks fetched (or made) as cells are
/// asked for, value(x, c, z) as the fill would give it.
struct KeptLight {
    std::unordered_map<uint64_t, LightChunk> ch;
    int lcx = INT_MIN, lcy = INT_MIN, lcz = INT_MIN;
    const LightChunk *last = nullptr;
    /// The last cell asked (a blend asks a cell opaque?, sky?, level? in turn).
    int qx = INT_MIN, qc = INT_MIN, qz = INT_MIN;
    uint8_t qv = 0;
    static_assert(LC == 32, "shifts below assume 32-cell chunks");
    uint8_t at(int x, int c, int z) {
        if (x == qx && c == qc && z == qz) {
            return qv;
        }
        const int cx = x >> 5, cy = c >> 5, cz = z >> 5;   // floor_div by 32
        if (cx != lcx || cy != lcy || cz != lcz) {
            const uint64_t k = lchunk_key(cx, cy, cz);
            auto it = ch.find(k);
            if (it == ch.end()) {
                it = ch.emplace(k, light_chunk(cx, cy, cz)).first;
            }
            lcx = cx;
            lcy = cy;
            lcz = cz;
            last = &it->second;
        }
        qx = x;
        qc = c;
        qz = z;
        qv = last->at((x & 31) + LC * ((z & 31) + LC * (c & 31)));
        return qv;
    }
};

} // namespace

// --- the bake crew (Docs/HandoffEditCells.md 5d) ------------------------------
//
// A tile's dirty regions are baked side by side: a far shot's tile rebakes
// 3-4 of them, ~2 ms each, and the hole shows only once the whole tile has
// landed. A few helper threads of our own (not the WorkerThreadPool: the bake
// itself runs on a pool worker, and a worker waiting on pool tasks can starve
// the pool). The caller works too, and waits only for items a helper has
// already started, so a busy crew (another tile's bake has it) costs nothing:
// that bake runs its regions itself, one after another, as before.
static std::atomic<int> g_bake_threads{ 6 };   ///< threads a bake uses, the caller's included; 1: one after another
/// Deep sections' regions and behind rows on the crew too (after
/// Docs/HandoffEditCells.md step 8); off: one after another, as before.
static std::atomic<bool> g_sec_crew{ true };
class BakeCrew {
public:
    /// False: another bake has this crew (nothing done).
    bool run(int n, int helpers, const std::function<void(int)> &fn) {
        std::unique_lock<std::mutex> run_lk(run_mx_, std::defer_lock);
        if (!run_lk.try_lock()) {
            return false;
        }
        Job job;
        job.fn = &fn;
        job.n = n;
        {
            std::lock_guard<std::mutex> lk(mx_);
            while ((int)threads_.size() < helpers) {
                threads_.emplace_back([this]() { helper(); });
            }
            job_ = &job;
            job.seats = helpers;
            ++gen_;
        }
        cv_.notify_all();
        work(job);
        std::unique_lock<std::mutex> lk(mx_);
        done_cv_.wait(lk, [&]() { return job.done.load() == n && active_ == 0; });
        job_ = nullptr;
        return true;
    }
    void stop() {
        {
            std::lock_guard<std::mutex> lk(mx_);
            stop_ = true;
        }
        cv_.notify_all();
        for (std::thread &t : threads_) {
            if (t.joinable()) {
                t.join();
            }
        }
        threads_.clear();
        stop_ = false;
    }

private:
    struct Job {
        const std::function<void(int)> *fn = nullptr;
        int n = 0;
        int seats = 0;   ///< helpers that may join (the rest stay asleep)
        std::atomic<int> next{ 0 }, done{ 0 };
    };
    static void work(Job &j) {
        for (;;) {
            const int i = j.next.fetch_add(1);
            if (i >= j.n) {
                return;
            }
            (*j.fn)(i);
            j.done.fetch_add(1);
        }
    }
    void helper() {
        std::unique_lock<std::mutex> lk(mx_);
        uint64_t seen = gen_;
        for (;;) {
            cv_.wait(lk, [&]() { return stop_ || gen_ != seen; });
            if (stop_) {
                return;
            }
            seen = gen_;
            Job *j = job_;
            if (j == nullptr || j->seats <= 0) {
                continue;
            }
            --j->seats;
            ++active_;
            lk.unlock();
            work(*j);
            lk.lock();
            --active_;
            done_cv_.notify_all();
        }
    }
    std::mutex run_mx_;   ///< one bake at a time has it
    std::mutex mx_;
    std::condition_variable cv_, done_cv_;
    std::vector<std::thread> threads_;
    Job *job_ = nullptr;
    uint64_t gen_ = 0;
    int active_ = 0;
    bool stop_ = false;
};
/// Two: a shot by a tile edge bakes two tiles at once, and its hole shows when
/// both have landed; with one crew the second ran one region after another
/// (Docs/HandoffEditCells.md 5g). A crew's threads start at its first job.
struct BakeCrews {
    static constexpr int N = 2;
    BakeCrew c[N];
    std::atomic<int> use{ N };   ///< set_bake_crews, the A/B
    void run(int n, const std::function<void(int)> &fn) {
        const int helpers = std::min(g_bake_threads.load(std::memory_order_relaxed) - 1, n - 1);
        const int crews = helpers > 0 ? use.load(std::memory_order_relaxed) : 0;
        for (int k = 0; k < crews; ++k) {
            if (c[k].run(n, helpers, fn)) {
                return;
            }
        }
        for (int i = 0; i < n; ++i) {
            fn(i);
        }
    }
    void stop() {
        for (BakeCrew &b : c) {
            b.stop();
        }
    }
};
static BakeCrews *g_bake_crew = new BakeCrews();
void BrickTerrain::set_bake_crews(int n) { g_bake_crew->use.store(std::clamp(n, 0, BakeCrews::N)); }
static std::atomic<uint64_t> g_bake_seq{ 0 };   ///< each tile bake's id (a helper's view is that bake's)

/// One bake's helper threads' own bond views: a helper keeps the same one
/// the whole bake -- its rows of behind cells, then its regions -- so the
/// view it warmed is the one it bakes with. A view's caches have no lock.
struct CrewView {
    std::unique_ptr<BondView> view;
    std::vector<BondRect> memo;      ///< made by the region bake, when it needs it
    RectReads reads;
    std::vector<uint8_t> cells;      ///< its rows' behind cells (exposed_brick_cells_crew)
    int ylo = INT_MAX, yhi = INT_MIN;
};
struct CrewViews {
    const uint64_t id = g_bake_seq.fetch_add(1) + 1;
    std::atomic<int> next{ 0 };
    /// A bake's jobs may go to different crews (whichever is free), so it can
    /// meet every helper of each: 8 was enough for two crews of 3 (5i).
    std::vector<CrewView> v = std::vector<CrewView>((size_t)BakeCrews::N * 8);   // g_bake_threads <= 8
    /// The calling helper's, its view made for `s` the first time it asks.
    CrewView &mine(const TileSample &s, bool tops) {
        thread_local uint64_t tl_bake = 0;
        thread_local int tl_slot = 0;
        if (tl_bake != id) {
            tl_bake = id;
            tl_slot = next.fetch_add(1);
        }
        CrewView &cv = v[(size_t)tl_slot];
        if (!cv.view) {
            cv.view = std::make_unique<BondView>(s, tops);
        }
        return cv;
    }
};

/// exposed_brick_cells with the sample's rows split over the bake crew
/// (Docs/HandoffEditCells.md 5d, lever 2): the caller marks into `out` with
/// its own view (t_view, as exposed_brick_cells), each helper into its own
/// cells with its crew view, ORed after. The same cells: what is marked is
/// the union of every exposed cell's brick. One thread (set_bake_threads(1))
/// or a busy crew: the caller does every row, as before. `beside`: work that
/// needs none of this, done as one more item (the tile's packing, 5i).
static void exposed_brick_cells_crew(const TileSample &s, bool tops, CrewViews &crew,
        std::vector<uint8_t> &out, int &ylo_out, int &yhi_out, const std::function<void()> *beside = nullptr) {
    if (g_bake_threads.load(std::memory_order_relaxed) <= 1) {
        if (beside != nullptr) {
            (*beside)();
        }
        exposed_brick_cells(s, tops, out, ylo_out, yhi_out);
        return;
    }
    out.assign(s.vox.size(), 0);
    ylo_out = INT_MAX;
    yhi_out = INT_MIN;
    std::unique_ptr<BondView> own_view;
    if (t_view == nullptr || t_view->tops != tops || &t_view->s != &s) {
        own_view = std::make_unique<BondView>(s, tops);
    }
    BondView &view = own_view ? *own_view : *t_view;
    int scan_lo = 0, scan_hi = 0;
    exposed_scan_band(s, scan_lo, scan_hi);
    ColBands own_cols;
    const ColBands *cols = t_cols;
    if (cols == nullptr) {
        own_cols.make(s);
        cols = &own_cols;
    }
    constexpr int ROWS = 3;   // rows a piece: 12 pieces of the 36 rows, so a cave's rows spread
    const int first = beside != nullptr ? 1 : 0;
    const int n = (SPAN + ROWS - 1) / ROWS + first;
    const std::thread::id caller = std::this_thread::get_id();
    const std::function<void(int)> one = [&](int item) {
        if (item < first) {
            (*beside)();
            return;
        }
        const int k = item - first;
        const int lz0 = -MARGIN + k * ROWS;
        const int lz1 = std::min(lz0 + ROWS, TILE + MARGIN);
        if (std::this_thread::get_id() == caller) {
            exposed_brick_rows(s, view, cols, scan_lo, scan_hi, out, lz0, lz1, ylo_out, yhi_out);
            return;
        }
        CrewView &cv = crew.mine(s, tops);
        if (cv.cells.empty()) {
            cv.cells.assign(s.vox.size(), 0);
        }
        exposed_brick_rows(s, *cv.view, cols, scan_lo, scan_hi, cv.cells, lz0, lz1, cv.ylo, cv.yhi);
    };
    g_bake_crew->run(n, one);
    for (CrewView &cv : crew.v) {
        if (cv.cells.empty()) {
            continue;
        }
        if (cv.ylo <= cv.yhi) {
            const uint8_t *src = cv.cells.data();
            uint8_t *dst = out.data();
            for (size_t i = 0, e = out.size(); i < e; ++i) {
                dst[i] |= src[i];
            }
            ylo_out = std::min(ylo_out, cv.ylo);
            yhi_out = std::max(yhi_out, cv.yhi);
        }
        std::vector<uint8_t>().swap(cv.cells);
    }
}

/// Each vertex's sky light into CUSTOM0.a (Docs/MineWorld.md 18): the light
/// half a cell out along its normal, blended over the eight cell centres round
/// that point, opaque cells left out. Vertex positions are tile-local in X and
/// Z (the tile's origin is stud gx0, gz0), absolute in Y.
/// `studs` (stud_stride 20): each stud's custom data gets the light of the
/// cell it stands in, as a vertex facing up there would (Docs/MineWorld.md 20).
/// Step 5a's regions (Docs/HandoffEditCells.md): the pass lights several
/// regions' meshes at once. `vseg` / `sseg`: where each region's vertices and
/// studs start (one more entry: the end); `seg_box` gets, per region, the box
/// of light cells its vertices and studs read (x, c, z lo then hi) and
/// `seg_dark` whether one read an open cell under the sky floor. `y_lo` /
/// `y_hi`: the heights of every region of the tile (kept ones too), so the
/// grid and light_lo / light_hi are the whole tile's.
/// THE CELLS A BEHIND WALK READ (after Docs/HandoffEditCells.md step 8). A
/// behind vertex's walk steps along its normal while the cell is a behind
/// cell inside the sample; what it decides depends on nothing else. So a
/// kept region whose geometry is the same, and whose walked cells each give
/// the same answer, has walks that end where they did -- and the light read
/// there is the light log's to check. Each cell packed: x and z (+64, 8 bits
/// each, bits 40 and 32), the plate (32 bits), the answer (bit 48).
/// set_walk_cells(false): the old check, every behind cell in the walks' box
/// hashed (a change anywhere in the box relit the region).
static std::atomic<bool> g_walk_cells{ true };
static inline bool walk_in(const TileSample &s, const std::vector<uint8_t> &cells, int lx, int yp, int lz) {
    return !(lx < -MARGIN || lz < -MARGIN || lx >= TILE + MARGIN || lz >= TILE + MARGIN)
            && s.in_y(yp) && !cells.empty() && cells[(size_t)s.vidx(lx, yp, lz)] != 0;
}
static inline uint64_t walk_pack(int lx, int yp, int lz, bool in) {
    return ((uint64_t)(uint8_t)(lx + 64) << 40) | ((uint64_t)(uint8_t)(lz + 64) << 32) | (uint64_t)(uint32_t)yp
            | (in ? (1ULL << 48) : 0ULL);
}
/// Sorted, each cell once (four corners of a quad walk the same cells).
static std::vector<uint64_t> walk_cells_done(std::vector<uint64_t> &v) {
    std::sort(v.begin(), v.end());
    v.erase(std::unique(v.begin(), v.end()), v.end());
    std::vector<uint64_t> out;
    out.swap(v);
    return out;
}
static bool walk_cells_same(const TileSample &s, const std::vector<uint8_t> &cells, const std::vector<uint64_t> &w) {
    for (const uint64_t e : w) {
        const int lx = (int)((e >> 40) & 0xFF) - 64;
        const int lz = (int)((e >> 32) & 0xFF) - 64;
        const int yp = (int)(int32_t)(uint32_t)(e & 0xFFFFFFFFULL);
        if (walk_in(s, cells, lx, yp, lz) != ((e >> 48) & 1ULL)) {
            return false;
        }
    }
    return true;
}

struct LightSegs {
    std::vector<int> vseg, sseg;
    std::vector<std::array<int, 6>> box;
    /// The behind cells (sample plates, lx yp lz lo then hi) a region's
    /// behind vertices walked through to their light (t_behind).
    std::vector<std::array<int, 6>> wbox;
    /// ...and each cell it stepped through, with its answer (walk_pack).
    std::vector<std::vector<uint64_t>> wcells;
    std::vector<uint8_t> dark;
    std::vector<LightReads> reads;
    float y_lo = 1e30f, y_hi = -1e30f;
    bool overlay_dark = false;
    /// Step 5c (Docs/HandoffEditCells.md): `rec` keeps, for each BEHIND_FACE
    /// vertex, the point its light was read at (`bq`, by vertex) -- the far
    /// side of the brick in front. A light-only pass puts those points in
    /// place of the vertices and runs with no behind cells: the same bytes.
    bool rec = false;
    std::vector<Vector3> bq;
};
/// A point's eight cells as the bounds pass found them (TerrainRegions
/// 15.13): its corner cell, weights, and which of the eight are opaque and
/// which see the sky -- so the light loops need not work them out again.
struct SkyCorner {
    int ix, iy, iz;
    float fx, fy, fz;
    uint8_t opq, sky;
};
static thread_local std::vector<SkyCorner> t_sky_corners;

/// WHICH OF A CORNER'S EIGHT CELLS ITS FACE CAN SEE (Docs/TerrainGen2.md 33):
/// `opq` the opaque ones, `own` the one before the face itself. The cells
/// joined to it through open ones that count (a weight over 1 %). A cell that
/// only touches it across an edge, both cells between them solid, is another
/// room: over a cave with a roof one brick thick, half the cave's dark was
/// blended into the corners of the steps on top. 255 when `own` is opaque or
/// not known (-1): all of them, as before.
static uint8_t corner_cells_seen(uint8_t opq, float fx, float fy, float fz, int own) {
    if (own < 0 || ((opq >> own) & 1) != 0) {
        return 255;
    }
    uint8_t in = 0;
    for (int k = 0; k < 8; ++k) {
        const float w = ((k & 1) ? fx : 1.0f - fx) * (((k >> 1) & 1) ? fy : 1.0f - fy)
                * (((k >> 2) & 1) ? fz : 1.0f - fz);
        if (((opq >> k) & 1) == 0 && w > 0.01f) {
            in |= (uint8_t)(1u << k);
        }
    }
    uint8_t seen = (uint8_t)(1u << own);
    for (int step = 0; step < 3; ++step) {
        uint8_t next = seen;
        for (int k = 0; k < 8; ++k) {
            if ((seen >> k) & 1) {
                next |= (uint8_t)((1u << (k ^ 1)) | (1u << (k ^ 2)) | (1u << (k ^ 4)));
            }
        }
        seen = (uint8_t)(seen | (next & in));
    }
    return seen;
}

/// The cell before a face's corner: the corner `pos` of a face with normal
/// `nrm`, moved a little way `in` along the face (towards its middle).
static int corner_own(const Vector3 &pos, const Vector3 &nrm, const Vector3 &in, int gx0, int gz0,
        int ix, int iy, int iz) {
    const Vector3 q = pos + Vector3(nrm.x * STUD_M, nrm.y * BRICK_M, nrm.z * STUD_M) * 0.5f + in;
    const int ox = (int)std::floor(q.x / STUD_M) + gx0 - ix;
    const int oy = (int)std::floor(q.y / BRICK_M) - iy;
    const int oz = (int)std::floor(q.z / STUD_M) + gz0 - iz;
    return ((ox | oy | oz) & ~1) != 0 ? -1 : (ox | (oy << 1) | (oz << 2));
}

/// Towards the middle of the flat quad a vertex is a corner of, 2 cm each way
/// along it; zero for anything else (a triangle, a curve, a slope). Quads are
/// pushed four vertices at a time, a b c d round (MeshBuf::raw_quad).
static void quad_inward(const Vector3 *v, const Vector3 *nr, int n, std::vector<Vector3> &out) {
    out.assign((size_t)n, Vector3());
    for (int i = 0; i + 3 < n;) {
        const Vector3 &nn = nr[i];
        const bool flat = nr[i + 1] == nn && nr[i + 2] == nn && nr[i + 3] == nn
                && std::fabs(nn.x) + std::fabs(nn.y) + std::fabs(nn.z) < 1.001f;
        if (!flat || ((v[i] + v[i + 2]) - (v[i + 1] + v[i + 3])).length_squared() > 1e-6f) {
            ++i;
            continue;
        }
        const Vector3 mid = (v[i] + v[i + 2]) * 0.5f;
        for (int k = 0; k < 4; ++k) {
            const Vector3 d = mid - v[i + k];
            auto s = [](float a) { return a > 1e-4f ? 0.02f : a < -1e-4f ? -0.02f : 0.0f; };
            out[(size_t)(i + k)] = Vector3(s((float)d.x), s((float)d.y), s((float)d.z));
        }
        i += 4;
    }
}

static void sky_light_pass(MeshBuf &m, const TileSample &s, bool surface, Dictionary &out,
        PackedFloat32Array *studs = nullptr, LightSegs *segs = nullptr, const std::function<void()> *notes = nullptr) {
    if (!g_sky_light.load(std::memory_order_relaxed)) {
        return;
    }
    // A region bake (segs) lights whatever it is handed, if the tile has
    // any mesh at all: its keys must not depend on which regions were kept.
    if (segs == nullptr ? m.verts.is_empty() : segs->y_lo > segs->y_hi) {
        return;
    }
    const uint64_t t0 = Time::get_singleton()->get_ticks_usec();
    const int n = m.verts.size();
    const Vector3 *v = m.verts.ptr();
    const Vector3 *nr = m.normals.ptr();
    const int gx0 = s.tx * TILE, gz0 = s.tz * TILE;
    float ymin = segs != nullptr ? segs->y_lo : 1e30f, ymax = segs != nullptr ? segs->y_hi : -1e30f;
    for (int i = 0; i < n; ++i) {
        ymin = std::min(ymin, v[i].y);
        ymax = std::max(ymax, v[i].y);
    }
    SkyGrid g;
    g.s = &s;
    g.surface = surface;
    const int cl = (int)std::floor(ymin / BRICK_M) - 1, ch = (int)std::floor(ymax / BRICK_M) + 1;
    // The kept light (step 4) when on: read, not filled; the grid only for
    // block light (lava), made then.
    // ...round the eye, and only where something was edited: ground that was
    // never edited is lit as always (streaming pays nothing more); the first
    // edit near it keeps its light from then on.
    const bool kept = g_kept_light.load(std::memory_order_relaxed) && light_ring(s.tx, s.tz)
            && deepest_edit_near(s.tx, s.tz) != INT_MAX;
    bool grid_made = false;
    auto make_grid = [&]() {
        if (!grid_made) {
            g.init(gx0 - 1 - SKY_PAD, gz0 - 1 - SKY_PAD, cl - SKY_PAD, TILE + 2 + 2 * SKY_PAD,
                    TILE + 2 + 2 * SKY_PAD, ch - cl + 1 + 2 * SKY_PAD);
            grid_made = true;
        }
    };
    if (!kept) {
        make_grid();
    }
    // LAVA NEAR, NOT ANYWHERE (Docs/HandoffEditCells.md 7): block light
    // reads only lava within the grid's box -- every cell a point here can
    // read, and the light's reach round them -- so with none there the
    // bounds pass is not needed either (5d made the grid wait for lava in
    // reach): the same bytes. Any lava in the world was every deep section's
    // bake, and every tile's lit regions, paying a pass over every point.
    bool lava_near = false;
    if (BrickFluid::lava_total() > 0) {
        std::vector<int32_t> lv;
        BrickFluid::lava_cells_in(Vector3i(gx0 - 1 - SKY_PAD, cl - SKY_PAD, gz0 - 1 - SKY_PAD),
                Vector3i(gx0 + TILE + SKY_PAD, ch + SKY_PAD, gz0 + TILE + SKY_PAD), lv);
        lava_near = !lv.empty();
    }
    KeptLight kl;
    auto OPQ = [&](int x, int c, int z) -> bool {
        return kept ? kl.at(x, c, z) == LIGHT_OPAQUE : (g.opaque(x, c, z) && !g.sky(x, c, z));
    };
    auto SKY = [&](int x, int c, int z) -> bool {
        return kept ? kl.at(x, c, z) == SKY_MAX : g.sky(x, c, z);
    };
    auto LIT = [&](int x, int c, int z) -> int {
        return kept ? (int)kl.at(x, c, z) : g.light(x, c, z);
    };

    // A stud is a point facing up at its foot (12 floats of transform, its
    // origin at 3, 7, 11).
    const int SS = 20;
    const int ns = (studs != nullptr && stud_stride() == SS) ? studs->size() / SS : 0;
    auto stud_at = [&](int k) -> Vector3 {
        const float *b = studs->ptr() + (size_t)k * SS;
        return Vector3(b[3], b[7], b[11]);
    };
    const Vector3 UP(0.0f, 1.0f, 0.0f);
    // The kept light and no lava: every point's light is a read of the kept
    // chunks, so all of it can be shared out (regions 5d, the bricks 5i).
    const bool side_by_side = kept && !lava_near && g_bake_threads.load(std::memory_order_relaxed) > 1;
    const bool split = segs != nullptr && side_by_side && (segs->vseg.size() > 2 || notes != nullptr);
    if (notes != nullptr && !split) {
        (*notes)();   // the bricks lit below
    }
    // The overlay's bricks (Docs/BrickOverlay.md): each face's 4 corners --
    // of what of the face was drawn (the whole face if none was noted) --
    // read as a vertex there with the face's normal.
    const uint64_t t_ob0 = Time::get_singleton()->get_ticks_usec();
    // Corner `c` of what of face `f` of brick `b` was drawn.
    auto brick_point = [&](const OutBrick &b, int f, int c) -> Vector3 {
        const int ax = f / 2;   // 0 x, 1 y, 2 z
        // The face's whole rect in its axes.
        int u0, v0, u1, v1;
        if (ax == 0) {
            u0 = b.z0; u1 = b.z1; v0 = b.p0; v1 = b.p1;
        } else if (ax == 1) {
            u0 = b.x0; u1 = b.x1; v0 = b.z0; v1 = b.z1;
        } else {
            u0 = b.x0; u1 = b.x1; v0 = b.p0; v1 = b.p1;
        }
        const int ub = ax == 0 ? b.z0 : b.x0;
        const int vb = ax == 1 ? b.z0 : b.v_base;
        const bool hi = (f & 1) == 0;
        // The corner of the drawn cell nearest this corner of the
        // face (a face drawn in an L has a corner nowhere drawn,
        // maybe in the open air past a wall).
        const int tu = (c & 1) ? u1 : u0, tv = (c & 2) ? v1 : v0;
        float u = (float)tu, v = (float)tv;
        if (b.drawn[f] != 0) {
            int best = INT_MAX;
            int bit = 0;
            for (uint64_t m = b.drawn[f]; m != 0; m >>= 1, ++bit) {
                if ((m & 1ULL) == 0) {
                    continue;
                }
                const int cu = ub + (bit & 7) + ((c & 1) ? 1 : 0);
                const int cv = vb + (bit >> 3) + ((c & 2) ? 1 : 0);
                const int d = std::abs(cu - tu) + std::abs(cv - tv);
                if (d < best) {
                    best = d;
                    u = (float)cu;
                    v = (float)cv;
                }
            }
        }
        Vector3 q;
        if (ax == 0) {
            q = Vector3((float)((hi ? b.x1 : b.x0) - gx0) * STUD_M, v * PLATE_M,
                    (u - (float)gz0) * STUD_M);
        } else if (ax == 1) {
            q = Vector3((u - (float)gx0) * STUD_M, (float)(hi ? b.p1 : b.p0) * PLATE_M,
                    (v - (float)gz0) * STUD_M);
        } else {
            q = Vector3((u - (float)gx0) * STUD_M, v * PLATE_M,
                    (float)((hi ? b.z1 : b.z0) - gz0) * STUD_M);
        }
        return q;
    };
    static const Vector3 NRM[6] = { Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 1, 0),
        Vector3(0, -1, 0), Vector3(0, 0, 1), Vector3(0, 0, -1) };
    // Towards the middle of each vertex's quad, and of a near brick's face
    // from its corner `c` (brick_point's).
    // (Worked out at the first corner that has a dark cell: none in most
    // open tiles. Regions side by side: before they start.)
    static thread_local std::vector<Vector3> inward_buf;
    std::vector<Vector3> &inward = inward_buf;
    bool inward_made = false;
    auto make_inward = [&]() {
        if (!inward_made) {
            quad_inward(v, nr, n, inward);
            inward_made = true;
        }
    };
    auto brick_inward = [](int f, int c) {
        const float u = (c & 1) ? -0.02f : 0.02f, w = (c & 2) ? -0.02f : 0.02f;
        return f < 2 ? Vector3(0.0f, w, u) : f < 4 ? Vector3(u, 0.0f, w) : Vector3(u, w, 0.0f);
    };
    std::vector<OutBrick *> obs;
    std::vector<Vector3> bpts;
    std::vector<Vector3> bnrm;
    // Each sample's brick (index into obs), face and corner.
    std::vector<std::array<int, 3>> bref;
    if (t_bricks != nullptr && !side_by_side) {
        obs.reserve(t_bricks->size());
        bpts.reserve(t_bricks->size() * 24);
        bnrm.reserve(t_bricks->size() * 24);
        for (int32_t at : t_bricks->sorted()) {
            OutBrick &b = t_bricks->v[(size_t)at].second;
            obs.push_back(&b);
            for (int f = 0; f < 6; ++f) {
                // Only what the bake drew is ever seen: a face drawn by none
                // takes the brick's brightest drawn face's light (below).
                if (b.drawn[f] == 0) {
                    continue;
                }
                for (int c = 0; c < 4; ++c) {
                    bpts.push_back(brick_point(b, f, c));
                    bnrm.push_back(NRM[f]);
                    bref.push_back({ (int)obs.size() - 1, f, c });
                }
            }
        }
    }
    const int nb = (int)bpts.size();
    double overlay_ms = (double)(Time::get_singleton()->get_ticks_usec() - t_ob0) / 1000.0;
    // The eight cells round a point's sample point, and their weights.
    auto corners_at = [&](const Vector3 &pos, const Vector3 &nrm, int &ix, int &iy, int &iz,
            float &fx, float &fy, float &fz) {
        const Vector3 q = pos + Vector3(nrm.x * STUD_M, nrm.y * BRICK_M, nrm.z * STUD_M) * 0.5f;
        const float cx = q.x / STUD_M + (float)gx0 - 0.5f;
        const float cy = q.y / BRICK_M - 0.5f;
        const float cz = q.z / STUD_M + (float)gz0 - 0.5f;
        ix = (int)std::floor(cx);
        iy = (int)std::floor(cy);
        iz = (int)std::floor(cz);
        fx = cx - (float)ix;
        fy = cy - (float)iy;
        fz = cz - (float)iz;
    };
    // A BEHIND vertex (BEHIND_FACE) faces the brick in front of it, solid
    // now: its light is what the hole will have, read from the far side of
    // that brick (stepping along the normal while the cell is that brick's).
    const uint8_t *c0 = m.custom0.ptr();
    std::array<int, 6> *walk = nullptr;   // the vertex's region's walk box (segs)
    std::vector<uint64_t> *wcell = nullptr;   // ...and its walked cells
    auto behind_at = [&](int i) -> Vector3 {
        const Vector3 nrm = nr[i];
        const Vector3 step(nrm.x * STUD_M, nrm.y * PLATE_M, nrm.z * STUD_M);
        Vector3 q = v[i];
        for (int k = 0; k < 64; ++k) {
            const Vector3 mid = q + step * 0.5f;
            const int lx = (int)std::floor(mid.x / STUD_M), yp = (int)std::floor(mid.y / PLATE_M);
            const int lz = (int)std::floor(mid.z / STUD_M);
            if (walk != nullptr) {
                std::array<int, 6> &b = *walk;
                b[0] = std::min(b[0], lx); b[1] = std::min(b[1], yp); b[2] = std::min(b[2], lz);
                b[3] = std::max(b[3], lx); b[4] = std::max(b[4], yp); b[5] = std::max(b[5], lz);
            }
            const bool in = walk_in(s, *t_behind, lx, yp, lz);
            if (wcell != nullptr) {
                wcell->push_back(walk_pack(lx, yp, lz, in));
            }
            if (!in) {
                break;
            }
            q += step;
        }
        return q;
    };
    const bool rec = segs != nullptr && segs->rec;
    if (rec) {
        segs->bq.assign((size_t)n, Vector3());
    }
    // The cell before vertex i's own face (corner_own); -1 for a behind
    // vertex, whose light is read past the brick in front of it.
    auto own_from = [&](const Vector3 *in_a, int i, int ix, int iy, int iz) -> int {
        const Vector3 &in = in_a[i];
        if (c0[(size_t)i * 4 + 2] == BEHIND_FACE || in == Vector3()) {
            return -1;
        }
        return corner_own(v[i], nr[i], in, gx0, gz0, ix, iy, iz);
    };
    auto own_at = [&](int i, int ix, int iy, int iz) { return own_from(inward.data(), i, ix, iy, iz); };
    auto corners = [&](int i, int &ix, int &iy, int &iz, float &fx, float &fy, float &fz) {
        if (c0[(size_t)i * 4 + 2] == BEHIND_FACE && (t_behind != nullptr || rec)) {
            const Vector3 q = t_behind != nullptr ? behind_at(i) : v[i];
            if (rec) {
                segs->bq[(size_t)i] = q;
            }
            corners_at(q, nr[i], ix, iy, iz, fx, fy, fz);
            return;
        }
        corners_at(v[i], nr[i], ix, iy, iz, fx, fy, fz);
    };
    // Which of those cells are under their column's sky floor and open: the
    // ones the fill must answer for.
    Vector3i lo(INT_MAX, INT_MAX, INT_MAX), hi(INT_MIN, INT_MIN, INT_MIN);
    // Block light answers for every open cell a vertex reads, sky or not.
    Vector3i blo(INT_MAX, INT_MAX, INT_MAX), bhi(INT_MIN, INT_MIN, INT_MIN);
    bool dark = false;
    // The kept light needs no bounds (nothing to fill) unless there is lava
    // to light from: then only block light's box is wanted.
    const bool bounds = !kept || lava_near;
    // Which region a vertex or stud is of (segs), and its box.
    const int nseg = segs != nullptr ? (int)segs->vseg.size() - 1 : 0;
    if (segs != nullptr) {
        segs->box.assign((size_t)std::max(nseg, 0), std::array<int, 6>{ INT_MAX, INT_MAX, INT_MAX, INT_MIN, INT_MIN, INT_MIN });
        segs->dark.assign((size_t)std::max(nseg, 0), 0);
        segs->reads.assign((size_t)std::max(nseg, 0), LightReads());
        segs->wbox.assign((size_t)std::max(nseg, 0), std::array<int, 6>{ INT_MAX, INT_MAX, INT_MAX, INT_MIN, INT_MIN, INT_MIN });
        segs->wcells.assign((size_t)std::max(nseg, 0), std::vector<uint64_t>());
        segs->overlay_dark = false;
    }
    int seg_v = 0, seg_s = 0;
    auto seg_of = [&](int i) -> int {   // i: a vertex (< n), a stud (< n + ns), else -1
        if (segs == nullptr || i >= n + ns) {
            return -1;
        }
        if (i < n) {
            while (seg_v + 1 < nseg && i >= segs->vseg[(size_t)seg_v + 1]) ++seg_v;
            while (seg_v > 0 && i < segs->vseg[(size_t)seg_v]) --seg_v;
            return seg_v;
        }
        const int k = i - n;
        while (seg_s + 1 < nseg && k >= segs->sseg[(size_t)seg_s + 1]) ++seg_s;
        while (seg_s > 0 && k < segs->sseg[(size_t)seg_s]) --seg_s;
        return seg_s;
    };
    auto seg_note = [&](int sg, int ix, int iy, int iz) {
        if (sg < 0) {
            return;
        }
        std::array<int, 6> &b = segs->box[(size_t)sg];
        b[0] = std::min(b[0], ix); b[1] = std::min(b[1], iy); b[2] = std::min(b[2], iz);
        b[3] = std::max(b[3], ix + 1); b[4] = std::max(b[4], iy + 1); b[5] = std::max(b[5], iz + 1);
        LightReads &r = segs->reads[(size_t)sg];
        for (int k = 0; k < 4; ++k) {
            r.note(gx0, gz0, ix + (k & 1), iy, iz + (k >> 1));
            r.note(gx0, gz0, ix + (k & 1), iy + 1, iz + (k >> 1));
        }
    };
    auto seg_dark = [&](int sg) {
        if (sg >= 0) {
            segs->dark[(size_t)sg] = 1;
        } else if (segs != nullptr) {
            segs->overlay_dark = true;
        }
    };
    // Each point's corners, kept from the bounds pass for the light loops.
    // OPQ and SKY never both hold (OPQ is opaque and not sky), and neither
    // changes with the fill: the masks answer for the loops below.
    std::vector<SkyCorner> &pc = t_sky_corners;
    if (bounds) {
        pc.resize((size_t)(n + ns + nb));
    }
    for (int i = 0; bounds && i < n + ns + nb; ++i) {
        int ix, iy, iz;
        float fx, fy, fz;
        if (i < n) {
            corners(i, ix, iy, iz, fx, fy, fz);
        } else if (i < n + ns) {
            corners_at(stud_at(i - n), UP, ix, iy, iz, fx, fy, fz);
        } else {
            corners_at(bpts[(size_t)(i - n - ns)], bnrm[(size_t)(i - n - ns)], ix, iy, iz, fx, fy, fz);
        }
        SkyCorner &p = pc[(size_t)i];
        p.ix = ix; p.iy = iy; p.iz = iz;
        p.fx = fx; p.fy = fy; p.fz = fz;
        p.opq = 0;
        p.sky = 0;
        for (int k = 0; k < 8; ++k) {
            const int x = ix + (k & 1), c = iy + ((k >> 1) & 1), z = iz + ((k >> 2) & 1);
            if (OPQ(x, c, z)) {
                p.opq |= (uint8_t)(1u << k);
                continue;
            }
            blo = Vector3i(std::min(blo.x, x), std::min(blo.y, c), std::min(blo.z, z));
            bhi = Vector3i(std::max(bhi.x, x), std::max(bhi.y, c), std::max(bhi.z, z));
            if (SKY(x, c, z)) {
                p.sky |= (uint8_t)(1u << k);
                continue;
            }
            dark = true;
            seg_dark(i < n + ns ? seg_of(i) : -1);
            lo = Vector3i(std::min(lo.x, x), std::min(lo.y, c), std::min(lo.z, z));
            hi = Vector3i(std::max(hi.x, x), std::max(hi.y, c), std::max(hi.z, z));
        }
    }
    if (dark && !kept) {
        g.fill(lo, hi);
    }
    // BLOCK LIGHT: the water's lava cells that could reach the box (any
    // thread: BrickFluid takes its lock a moment, nothing when no lava).
    const uint64_t tb = Time::get_singleton()->get_ticks_usec();
    int seeds = 0;
    if (blo.x <= bhi.x && lava_near) {
        // The lava in reach asked first, over the box the grid would have
        // (make_grid's): the grid -- a whole fill -- is made only when there
        // is some. Made for any lava anywhere, it was every bake's cost once
        // a cave had lava (Docs/HandoffEditCells.md 5d).
        const int gx_lo = gx0 - 1 - SKY_PAD, gz_lo = gz0 - 1 - SKY_PAD, gc_lo = cl - SKY_PAD;
        const int gx_hi = gx_lo + TILE + 2 + 2 * SKY_PAD - 1, gz_hi = gz_lo + TILE + 2 + 2 * SKY_PAD - 1;
        const int gc_hi = gc_lo + (ch - cl + 1 + 2 * SKY_PAD) - 1;
        std::vector<int32_t> lava;
        const Vector3i qlo(std::max(gx_lo, blo.x - SKY_MAX), std::max(gc_lo, blo.y - SKY_MAX), std::max(gz_lo, blo.z - SKY_MAX));
        const Vector3i qhi(std::min(gx_hi, bhi.x + SKY_MAX), std::min(gc_hi, bhi.y + SKY_MAX),
                std::min(gz_hi, bhi.z + SKY_MAX));
        BrickFluid::lava_cells_in(qlo, qhi, lava);
        if (!lava.empty()) {
            make_grid();
            seeds = g.fill_block(blo, bhi, lava);
        }
    }
    const double block_ms = (double)(Time::get_singleton()->get_ticks_usec() - tb) / 1000.0;
    const bool lit = seeds > 0;
    uint8_t *cu = n > 0 ? m.custom0.ptrw() : nullptr;
    // REGIONS SIDE BY SIDE (Docs/HandoffEditCells.md 5d): with the kept light
    // and no grid (no lava in reach: the edit's case) a point's light reads
    // only the kept chunks, and each region writes only its own vertices,
    // studs and boxes -- so the regions are lit at once, each with a chunk
    // cache of its own. The same arithmetic as below, the same bytes.
    // (`split`, above; with the notes, one region is shared out too.)
    if (split) {
        make_inward();   // the crew's threads read this one's
        const Vector3 *in_at = inward.data();
        const std::vector<uint8_t> *tbh = t_behind;
        float *sp = ns > 0 ? studs->ptrw() : nullptr;
        std::vector<uint8_t> dark_k((size_t)nseg, 0);
        const int first = notes != nullptr ? 1 : 0;
        const std::function<void(int)> one = [&](int item) {
            if (item < first) {
                (*notes)();
                return;
            }
            const int sg = item - first;
            KeptLight kk;
            bool dk = false;
            auto blend = [&](int ix, int iy, int iz, float fx, float fy, float fz, float &sum, float &wsum,
                    int own = -1) {
                uint8_t opq = 0;
                for (int k = 0; k < 8 && own >= 0; ++k) {
                    opq |= (uint8_t)((kk.at(ix + (k & 1), iy + ((k >> 1) & 1), iz + ((k >> 2) & 1)) == LIGHT_OPAQUE ? 1u : 0u) << k);
                }
                const uint8_t seen = corner_cells_seen(opq, fx, fy, fz, own);
                for (int k = 0; k < 8; ++k) {
                    const int x = ix + (k & 1), c = iy + ((k >> 1) & 1), z = iz + ((k >> 2) & 1);
                    if (kk.at(x, c, z) == LIGHT_OPAQUE || ((seen >> k) & 1) == 0) {
                        continue;
                    }
                    const float w = ((k & 1) ? fx : 1.0f - fx) * (((k >> 1) & 1) ? fy : 1.0f - fy)
                            * (((k >> 2) & 1) ? fz : 1.0f - fz);
                    const int lit_here = (int)kk.at(x, c, z);
                    if (!bounds && lit_here != SKY_MAX) {
                        dk = true;
                    }
                    sum += w * (float)lit_here;
                    wsum += w;
                }
            };
            std::array<int, 6> &wb = segs->wbox[(size_t)sg];
            std::vector<uint64_t> &wc = segs->wcells[(size_t)sg];
            for (int i = segs->vseg[(size_t)sg]; i < segs->vseg[(size_t)sg + 1]; ++i) {
                int ix, iy, iz;
                float fx, fy, fz;
                Vector3 q = v[i];
                if (c0[(size_t)i * 4 + 2] == BEHIND_FACE && (tbh != nullptr || rec)) {
                    if (tbh != nullptr) {
                        const Vector3 nrm = nr[i];
                        const Vector3 step(nrm.x * STUD_M, nrm.y * PLATE_M, nrm.z * STUD_M);
                        for (int k = 0; k < 64; ++k) {
                            const Vector3 mid = q + step * 0.5f;
                            const int lx = (int)std::floor(mid.x / STUD_M), yp = (int)std::floor(mid.y / PLATE_M);
                            const int lz = (int)std::floor(mid.z / STUD_M);
                            wb[0] = std::min(wb[0], lx); wb[1] = std::min(wb[1], yp); wb[2] = std::min(wb[2], lz);
                            wb[3] = std::max(wb[3], lx); wb[4] = std::max(wb[4], yp); wb[5] = std::max(wb[5], lz);
                            const bool in = walk_in(s, *tbh, lx, yp, lz);
                            wc.push_back(walk_pack(lx, yp, lz, in));
                            if (!in) {
                                break;
                            }
                            q += step;
                        }
                    }
                    if (rec) {
                        segs->bq[(size_t)i] = q;
                    }
                }
                corners_at(q, nr[i], ix, iy, iz, fx, fy, fz);
                seg_note(sg, ix, iy, iz);
                float sum = 0.0f, wsum = 0.0f;
                blend(ix, iy, iz, fx, fy, fz, sum, wsum, own_from(in_at, i, ix, iy, iz));
                float lv = 0.0f;
                if (wsum > 1e-5f) {
                    lv = sum / wsum;
                } else {
                    const int x = ix + (fx > 0.5f), c = iy + (fy > 0.5f), z = iz + (fz > 0.5f);
                    lv = kk.at(x, c, z) == SKY_MAX ? (float)SKY_MAX : 0.0f;
                }
                cu[(size_t)i * 4 + 3] = (uint8_t)std::lround(std::clamp(lv / (float)SKY_MAX, 0.0f, 1.0f) * 255.0f);
            }
            for (int k = segs->sseg[(size_t)sg]; k < segs->sseg[(size_t)sg + 1] && k < ns; ++k) {
                int ix, iy, iz;
                float fx, fy, fz;
                corners_at(stud_at(k), UP, ix, iy, iz, fx, fy, fz);
                seg_note(sg, ix, iy, iz);
                float sum = 0.0f, wsum = 0.0f;
                blend(ix, iy, iz, fx, fy, fz, sum, wsum);
                float *b = sp + (size_t)k * SS;
                b[16] = wsum > 1e-5f ? std::clamp(sum / wsum / (float)SKY_MAX, 0.0f, 1.0f) : 1.0f;
                b[17] = 0.0f;
            }
            if (dk) {
                segs->dark[(size_t)sg] = 1;
                dark_k[(size_t)sg] = 1;
            }
        };
        g_bake_crew->run(nseg + first, one);
        for (int k = 0; k < nseg; ++k) {
            dark = dark || dark_k[(size_t)k] != 0;
        }
    }
    // With the bounds pass run (`bounds`), a point's corners and masks are
    // kept (pc); else each is worked out here, as before.
    auto opq_k = [&](const SkyCorner &p, int k, int x, int c, int z) -> bool {
        return bounds ? ((p.opq >> k) & 1) != 0 : OPQ(x, c, z);
    };
    auto lit_k = [&](const SkyCorner &p, int k, int x, int c, int z) -> int {
        return bounds && ((p.sky >> k) & 1) != 0 ? SKY_MAX : LIT(x, c, z);
    };
    auto sky_k = [&](const SkyCorner &p, int k, int x, int c, int z) -> bool {
        return bounds ? ((p.sky >> k) & 1) != 0 : SKY(x, c, z);
    };
    const SkyCorner none_pc{};
    auto seen_of = [&](const SkyCorner &p, int ix, int iy, int iz, float fx, float fy, float fz, int own) -> uint8_t {
        if (own < 0) {
            return 255;
        }
        uint8_t opq = 0;
        for (int k = 0; k < 8; ++k) {
            opq |= (uint8_t)((opq_k(p, k, ix + (k & 1), iy + ((k >> 1) & 1), iz + ((k >> 2) & 1)) ? 1u : 0u) << k);
        }
        return corner_cells_seen(opq, fx, fy, fz, own);
    };
    for (int i = 0; !split && i < n; ++i) {
        int ix, iy, iz;
        float fx, fy, fz;
        const int sg = seg_of(i);
        const SkyCorner &p = bounds ? pc[(size_t)i] : none_pc;
        // A behind vertex walking its brick again: the walk boxes and cells
        // are noted on this walk only (the bounds pass notes none).
        if (bounds && !(c0[(size_t)i * 4 + 2] == BEHIND_FACE && t_behind != nullptr)) {
            ix = p.ix; iy = p.iy; iz = p.iz;
            fx = p.fx; fy = p.fy; fz = p.fz;
        } else {
            walk = sg >= 0 ? &segs->wbox[(size_t)sg] : nullptr;
            wcell = sg >= 0 ? &segs->wcells[(size_t)sg] : nullptr;
            corners(i, ix, iy, iz, fx, fy, fz);
            walk = nullptr;
            wcell = nullptr;
        }
        seg_note(sg, ix, iy, iz);
        float sum = 0.0f, wsum = 0.0f;
        // All its open cells in full light: whichever it sees, the same.
        uint8_t seen = 255;
        if (!bounds || (p.opq | p.sky) != 255) {
            make_inward();
            seen = seen_of(p, ix, iy, iz, fx, fy, fz, own_at(i, ix, iy, iz));
        }
        for (int k = 0; k < 8; ++k) {
            const int x = ix + (k & 1), c = iy + ((k >> 1) & 1), z = iz + ((k >> 2) & 1);
            if (((seen >> k) & 1) == 0 || opq_k(p, k, x, c, z)) {
                continue;
            }
            const float w = ((k & 1) ? fx : 1.0f - fx) * (((k >> 1) & 1) ? fy : 1.0f - fy)
                    * (((k >> 2) & 1) ? fz : 1.0f - fz);
            const int lit_here = lit_k(p, k, x, c, z);
            if (!bounds && lit_here != SKY_MAX) {   // as the bounds pass says it
                dark = true;
                seg_dark(sg);
            }
            sum += w * (float)lit_here;
            wsum += w;
        }
        float lv = 0.0f;
        if (wsum > 1e-5f) {
            lv = sum / wsum;
        } else {
            // All eight opaque (a face inside a part-filled course): the
            // nearest cell's own answer.
            const int kn = (fx > 0.5f ? 1 : 0) | (fy > 0.5f ? 2 : 0) | (fz > 0.5f ? 4 : 0);
            const int x = ix + (fx > 0.5f), c = iy + (fy > 0.5f), z = iz + (fz > 0.5f);
            lv = sky_k(p, kn, x, c, z) ? (float)SKY_MAX : 0.0f;
        }
        cu[(size_t)i * 4 + 3] = (uint8_t)std::lround(std::clamp(lv / (float)SKY_MAX, 0.0f, 1.0f) * 255.0f);
        if (!lit) {
            continue;
        }
        // Block light the same way, into CUSTOM0.g as 0..BLOCK_BYTE: under
        // the far meshes' 64 (their G is 128 or 255, smooth far ground), so
        // the shader tells them apart and every other scene ignores it.
        float bs = 0.0f, bw = 0.0f;
        for (int k = 0; k < 8; ++k) {
            const int x = ix + (k & 1), c = iy + ((k >> 1) & 1), z = iz + ((k >> 2) & 1);
            if (opq_k(p, k, x, c, z)) {
                continue;
            }
            const float w = ((k & 1) ? fx : 1.0f - fx) * (((k >> 1) & 1) ? fy : 1.0f - fy)
                    * (((k >> 2) & 1) ? fz : 1.0f - fz);
            bs += w * (float)g.block_light(x, c, z);
            bw += w;
        }
        const float bl = bw > 1e-5f ? bs / bw : 0.0f;
        cu[(size_t)i * 4 + 1] = (uint8_t)std::lround(std::clamp(bl / (float)SKY_MAX, 0.0f, 1.0f) * (float)BLOCK_BYTE);
    }
    // The studs: the same blend, into their custom data (sky, block; 0..1).
    for (int k = 0; !split && k < ns; ++k) {
        int ix, iy, iz;
        float fx, fy, fz;
        const SkyCorner &p = bounds ? pc[(size_t)(n + k)] : none_pc;
        if (bounds) {
            ix = p.ix; iy = p.iy; iz = p.iz;
            fx = p.fx; fy = p.fy; fz = p.fz;
        } else {
            corners_at(stud_at(k), UP, ix, iy, iz, fx, fy, fz);
        }
        const int sg = seg_of(n + k);
        seg_note(sg, ix, iy, iz);
        float sum = 0.0f, wsum = 0.0f, bs = 0.0f;
        for (int c8 = 0; c8 < 8; ++c8) {
            const int x = ix + (c8 & 1), c = iy + ((c8 >> 1) & 1), z = iz + ((c8 >> 2) & 1);
            if (opq_k(p, c8, x, c, z)) {
                continue;
            }
            const float w = ((c8 & 1) ? fx : 1.0f - fx) * (((c8 >> 1) & 1) ? fy : 1.0f - fy)
                    * (((c8 >> 2) & 1) ? fz : 1.0f - fz);
            const int lit_here = lit_k(p, c8, x, c, z);
            if (!bounds && lit_here != SKY_MAX) {
                dark = true;
                seg_dark(sg);
            }
            sum += w * (float)lit_here;
            if (lit) {
                bs += w * (float)g.block_light(x, c, z);
            }
            wsum += w;
        }
        float *b = studs->ptrw() + (size_t)k * SS;
        b[16] = wsum > 1e-5f ? std::clamp(sum / wsum / (float)SKY_MAX, 0.0f, 1.0f) : 1.0f;
        b[17] = wsum > 1e-5f ? std::clamp(bs / wsum / (float)SKY_MAX, 0.0f, 1.0f) : 0.0f;
    }
    const uint64_t t_ob1 = Time::get_singleton()->get_ticks_usec();
    int brick_points = nb;
    if (side_by_side && t_bricks != nullptr) {
        // The bricks a few dozen at a time, side by side: each writes only
        // its own light. The same arithmetic as the loop below.
        obs.reserve(t_bricks->size());
        for (int32_t at : t_bricks->sorted()) {
            obs.push_back(&t_bricks->v[(size_t)at].second);
        }
        constexpr int LOT = 64;
        const int lots = ((int)obs.size() + LOT - 1) / LOT;
        std::vector<uint8_t> dark_k((size_t)lots, 0);
        std::atomic<int> points{ 0 };
        const std::function<void(int)> lot = [&](int l) {
            KeptLight kk;
            int np = 0;
            for (int i = l * LOT; i < std::min((l + 1) * LOT, (int)obs.size()); ++i) {
                OutBrick &ob = *obs[(size_t)i];
                for (int f = 0; f < 6; ++f) {
                    if (ob.drawn[f] == 0) {
                        continue;
                    }
                    for (int cc = 0; cc < 4; ++cc) {
                        ++np;
                        int ix, iy, iz;
                        float fx, fy, fz;
                        const Vector3 bp = brick_point(ob, f, cc);
                        corners_at(bp, NRM[f], ix, iy, iz, fx, fy, fz);
                        float sum = 0.0f, wsum = 0.0f;
                        int lvs[8];
                        uint8_t opq = 0;
                        for (int c8 = 0; c8 < 8; ++c8) {
                            lvs[c8] = (int)kk.at(ix + (c8 & 1), iy + ((c8 >> 1) & 1), iz + ((c8 >> 2) & 1));
                            opq |= (uint8_t)((lvs[c8] == LIGHT_OPAQUE ? 1u : 0u) << c8);
                        }
                        const uint8_t seen = corner_cells_seen(opq, fx, fy, fz,
                                corner_own(bp, NRM[f], brick_inward(f, cc), gx0, gz0, ix, iy, iz));
                        for (int c8 = 0; c8 < 8; ++c8) {
                            const int lv = lvs[c8];
                            if (lv == LIGHT_OPAQUE || ((seen >> c8) & 1) == 0) {
                                continue;
                            }
                            const float w = ((c8 & 1) ? fx : 1.0f - fx) * (((c8 >> 1) & 1) ? fy : 1.0f - fy)
                                    * (((c8 >> 2) & 1) ? fz : 1.0f - fz);
                            if (lv != SKY_MAX) {
                                dark_k[(size_t)l] = 1;
                            }
                            sum += w * (float)lv;
                            wsum += w;
                        }
                        const float lv = wsum > 1e-5f ? sum / wsum : 0.0f;
                        ob.sky[f][cc] = (uint8_t)std::clamp((int)std::lround(lv), 0, SKY_MAX);
                    }
                    ob.blk[f] = 0;   // no lava in reach
                }
            }
            points.fetch_add(np);
        };
        g_bake_crew->run(lots, lot);
        brick_points = points.load();
        for (uint8_t d : dark_k) {
            if (d != 0) {
                dark = true;
                seg_dark(-1);
            }
        }
    }
    // The overlay bricks' faces: the open cells' blend, as a vertex's.
    for (int k = 0; k < nb; ++k) {
        int ix, iy, iz;
        float fx, fy, fz;
        const SkyCorner &p = bounds ? pc[(size_t)(n + ns + k)] : none_pc;
        if (bounds) {
            ix = p.ix; iy = p.iy; iz = p.iz;
            fx = p.fx; fy = p.fy; fz = p.fz;
        } else {
            corners_at(bpts[(size_t)k], bnrm[(size_t)k], ix, iy, iz, fx, fy, fz);
        }
        const int sg = -1;
        float sum = 0.0f, wsum = 0.0f, bs = 0.0f;
        const int of = bref[(size_t)k][1];
        const uint8_t seen = bounds && (p.opq | p.sky) == 255 ? (uint8_t)255
                : seen_of(p, ix, iy, iz, fx, fy, fz, corner_own(bpts[(size_t)k], bnrm[(size_t)k],
                        brick_inward(of, bref[(size_t)k][2]), gx0, gz0, ix, iy, iz));
        for (int c8 = 0; c8 < 8; ++c8) {
            const int x = ix + (c8 & 1), c = iy + ((c8 >> 1) & 1), z = iz + ((c8 >> 2) & 1);
            if (((seen >> c8) & 1) == 0 || opq_k(p, c8, x, c, z)) {
                continue;
            }
            const float w = ((c8 & 1) ? fx : 1.0f - fx) * (((c8 >> 1) & 1) ? fy : 1.0f - fy)
                    * (((c8 >> 2) & 1) ? fz : 1.0f - fz);
            const int lit_here = lit_k(p, c8, x, c, z);
            if (!bounds && lit_here != SKY_MAX) {
                dark = true;
                seg_dark(sg);
            }
            sum += w * (float)lit_here;
            if (lit) {
                bs += w * (float)g.block_light(x, c, z);
            }
            wsum += w;
        }
        OutBrick &ob = *obs[(size_t)bref[(size_t)k][0]];
        const int f = bref[(size_t)k][1], cc = bref[(size_t)k][2];
        const float lv = wsum > 1e-5f ? sum / wsum : 0.0f;
        ob.sky[f][cc] = (uint8_t)std::clamp((int)std::lround(lv), 0, SKY_MAX);
        const int bl = (int)std::lround(wsum > 1e-5f ? bs / wsum : 0.0f);
        ob.blk[f] = (uint8_t)std::clamp(std::max((int)ob.blk[f] * (cc > 0 ? 1 : 0), bl), 0, SKY_MAX);
    }
    // Faces drawn by none: the brightest drawn face's light, all over.
    for (OutBrick *ob : obs) {
        int sky = -1, blk = 0;
        for (int f = 0; f < 6; ++f) {
            if (ob->drawn[f] == 0) {
                continue;
            }
            for (int c = 0; c < 4; ++c) {
                sky = std::max(sky, (int)ob->sky[f][c]);
            }
            blk = std::max(blk, (int)ob->blk[f]);
        }
        if (sky < 0) {
            continue;
        }
        for (int f = 0; f < 6; ++f) {
            if (ob->drawn[f] != 0) {
                continue;
            }
            for (int c = 0; c < 4; ++c) {
                ob->sky[f][c] = (uint8_t)sky;
            }
            ob->blk[f] = (uint8_t)blk;
        }
    }
    overlay_ms += (double)(Time::get_singleton()->get_ticks_usec() - t_ob1) / 1000.0;
    out["sky_ms"] = (double)(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
    out["sky_overlay_ms"] = overlay_ms;
    out["sky_points"] = n + ns;
    out["sky_overlay_points"] = brick_points;
    out["sky_filled"] = grid_made ? g.cells_filled : 0;
    out["sky_dark"] = dark;
    out["sky_kept"] = kept;
    out["block_ms"] = block_ms;
    out["block_seeds"] = seeds;
    out["block_filled"] = grid_made ? g.block_filled : 0;
    // The plates the light grid covers: lava outside them cannot change
    // this mesh's light (mine_world.gd skips relighting the tile then).
    out["light_lo"] = (cl - SKY_PAD) * PLATES_PER_CELL;
    out["light_hi"] = (ch + SKY_PAD + 1) * PLATES_PER_CELL - 1;
}

namespace brick {
static void light_note(int x, int yp, int z) {
    if (!g_kept_light.load(std::memory_order_relaxed) || !g_sky_light.load(std::memory_order_relaxed)) {
        return;
    }
    const int c = floor_div(yp, PLATES_PER_CELL);
    const int64_t ck = pack_cell(x, c, z);
    if (t_ln.courses.insert(ck).second) {
        t_ln.old_opaque[ck] = cell_opaque_now(x, c, z);
    }
    const int64_t col = pack_cell(x, 0, z);
    if (t_ln.old_floor.find(col) == t_ln.old_floor.end()) {
        t_ln.old_floor[col] = floor_now(x, z);
    }
}

/// The light's part of a writer call, before it says which tiles changed:
/// its cells published (live cells), the kept light updated, the tiles whose
/// light changed added to `touched` and the plates to `out` (light_lo/hi).
static void light_flush_into(std::set<std::pair<int, int>> &touched, Dictionary &out, int plate_hi) {
    live_publish_now();
    light_update();
    // Step 7 (Docs/HandoffEditCells.md): an edit wholly under a surface
    // tile's floor (the deep tier's plates, a cave) changes nothing that tile
    // reads -- its sample starts one guard plate under its floor -- so it is
    // not named: `below_tiles` (the far tier still hears of them). Only for
    // tiles whose floor is known (a section under them sampled); else named.
    PackedInt32Array below;
    for (auto it = touched.begin(); it != touched.end();) {
        if (tile_below_floor(it->first, it->second, plate_hi)) {
            below.push_back(it->first);
            below.push_back(it->second);
            it = touched.erase(it);
        } else {
            ++it;
        }
    }
    // Step 5c: the tiles named only by light (no cell of theirs changed) --
    // a light-only rewrite can do for them (BrickTerrain.relight_tile).
    // A tile's vertices read light 1 course round them and its behind ones
    // walk into its guard plate: light changed 2 courses under that is the
    // sections'.
    PackedInt32Array light_only;
    for (const auto &t : t_light_tiles) {
        const auto c = t_light_tile_c.find(t);
        const int top_c = c != t_light_tile_c.end() ? c->second : INT_MAX;
        if (top_c != INT_MAX && tile_below_floor(t.first, t.second, top_c * PLATES_PER_CELL + PLATES_PER_CELL - 1
                + 2 * PLATES_PER_CELL)) {
            continue;
        }
        if (touched.insert(t).second) {
            light_only.push_back(t.first);
            light_only.push_back(t.second);
        }
    }
    out["light_tiles"] = light_only;
    out["below_tiles"] = below;
    if (t_light_box) {
        out["light_lo"] = t_light_lo;
        out["light_hi"] = t_light_hi;
    }
    t_light_tiles.clear();
    t_light_tile_c.clear();
    t_light_box = false;
}
} // namespace brick

namespace brick {
static void light_update_any() {
    light_update();
    t_light_tiles.clear();
    t_light_tile_c.clear();
    t_light_box = false;
}
} // namespace brick

static void light_store_clear() {
    {
        std::lock_guard<std::mutex> lk(g_lstore.lock);
        g_lstore.chunks.clear();
        ++g_lstore.epoch;
        t_ln = LightNote();
    }
    light_log_add(Vector3i(INT_MIN, INT_MIN, INT_MIN), Vector3i(INT_MAX, INT_MAX, INT_MAX));
}

static void light_stats_into(Dictionary &d, bool reset) {
    {
        std::lock_guard<std::mutex> llk(g_lstore.lock);
        int64_t arrays = 0;
        for (const auto &e : g_lstore.chunks) {
            arrays += e.second.c.v ? 1 : 0;
        }
        d["light_chunks"] = (int64_t)g_lstore.chunks.size();
        d["light_arrays"] = arrays;
        d["light_bytes"] = arrays * (int64_t)(LC * LC * LC);
        d["light_made"] = g_lstore.made;
        d["light_hits"] = g_lstore.hits;
        d["light_refused"] = g_lstore.refused;
        d["light_updates"] = g_lstore.updates;
        d["light_quiet"] = g_lstore.quiet;
        d["light_fallbacks"] = g_lstore.fallbacks;
        d["light_changed"] = g_lstore.changed;
        d["light_update_worst_ms"] = g_lstore.update_worst_ms;
        if (reset) {
            g_lstore.made = g_lstore.hits = g_lstore.refused = g_lstore.updates = 0;
            g_lstore.quiet = g_lstore.fallbacks = g_lstore.changed = 0;
            g_lstore.update_worst_ms = 0.0;
        }
    }
}

Dictionary BrickTerrain::light_audit() {
    std::vector<std::pair<uint64_t, LightChunk>> kept;
    {
        std::lock_guard<std::mutex> lk(g_lstore.lock);
        for (const auto &e : g_lstore.chunks) {
            if (e.second.field == field_serial()) {
                kept.push_back({ e.first, e.second.c });
            }
        }
    }
    auto unpack = [](uint64_t k, int sh) {
        int v = (int)((k >> sh) & 0x1FFFFF);
        return v >= (1 << 20) ? v - (1 << 21) : v;
    };
    int64_t cells = 0, differ = 0;
    Array examples;
    for (const auto &kc : kept) {
        const int cx = unpack(kc.first, 42), cy = unpack(kc.first, 21), cz = unpack(kc.first, 0);
        // Afresh, and from the generator and the edit table alone (not the
        // live cells the kept light and the bakes read): an independent answer.
        t_sky_no_live = true;
        const LightChunk fresh = light_chunk_fresh(cx, cy, cz);
        t_sky_no_live = false;
        for (int i = 0; i < LC * LC * LC; ++i) {
            ++cells;
            if (fresh.at(i) != kc.second.at(i)) {
                ++differ;
                if (examples.size() < 6) {
                    const int x = i % LC, z = (i / LC) % LC, c = i / (LC * LC);
                    examples.push_back(Vector4i(cx * LC + x, cy * LC + c, cz * LC + z,
                            (int)kc.second.at(i) * 256 + (int)fresh.at(i)));
                }
            }
        }
    }
    Dictionary d;
    d["chunks"] = (int64_t)kept.size();
    d["cells"] = cells;
    d["differ"] = differ;
    d["examples"] = examples;
    return d;
}

void brick::sky_levels_into(const PackedVector3Array &verts, const PackedVector3Array &norms,
        PackedColorArray &col) {
    const int n = verts.size();
    if (!g_sky_light.load(std::memory_order_relaxed) || n == 0 || col.size() != n || norms.size() != n) {
        return;
    }
    const Vector3 *v = verts.ptr();
    const Vector3 *nr = norms.ptr();
    Vector3 lo = v[0], hi = v[0];
    for (int i = 1; i < n; ++i) {
        lo = Vector3(std::min(lo.x, v[i].x), std::min(lo.y, v[i].y), std::min(lo.z, v[i].z));
        hi = Vector3(std::max(hi.x, v[i].x), std::max(hi.y, v[i].y), std::max(hi.z, v[i].z));
    }
    const int x0 = (int)std::floor(lo.x / STUD_M) - 1, x1 = (int)std::floor(hi.x / STUD_M) + 1;
    const int z0 = (int)std::floor(lo.z / STUD_M) - 1, z1 = (int)std::floor(hi.z / STUD_M) + 1;
    const int c0 = (int)std::floor(lo.y / BRICK_M) - 1, c1 = (int)std::floor(hi.y / BRICK_M) + 1;
    SkyGrid g;
    g.init(x0 - SKY_PAD, z0 - SKY_PAD, c0 - SKY_PAD, x1 - x0 + 1 + 2 * SKY_PAD,
            z1 - z0 + 1 + 2 * SKY_PAD, c1 - c0 + 1 + 2 * SKY_PAD);
    auto corners = [&](int i, int &ix, int &iy, int &iz, float &fx, float &fy, float &fz) {
        const Vector3 q = v[i] + Vector3(nr[i].x * STUD_M, nr[i].y * BRICK_M, nr[i].z * STUD_M) * 0.5f;
        const float cx = q.x / STUD_M - 0.5f;
        const float cy = q.y / BRICK_M - 0.5f;
        const float cz = q.z / STUD_M - 0.5f;
        ix = (int)std::floor(cx);
        iy = (int)std::floor(cy);
        iz = (int)std::floor(cz);
        fx = cx - (float)ix;
        fy = cy - (float)iy;
        fz = cz - (float)iz;
    };
    Vector3i dlo(INT_MAX, INT_MAX, INT_MAX), dhi(INT_MIN, INT_MIN, INT_MIN);
    bool dark = false;
    for (int i = 0; i < n; ++i) {
        int ix, iy, iz;
        float fx, fy, fz;
        corners(i, ix, iy, iz, fx, fy, fz);
        for (int k = 0; k < 8; ++k) {
            const int x = ix + (k & 1), c = iy + ((k >> 1) & 1), z = iz + ((k >> 2) & 1);
            if (g.sky(x, c, z) || g.opaque(x, c, z)) {
                continue;
            }
            dark = true;
            dlo = Vector3i(std::min(dlo.x, x), std::min(dlo.y, c), std::min(dlo.z, z));
            dhi = Vector3i(std::max(dhi.x, x), std::max(dhi.y, c), std::max(dhi.z, z));
        }
    }
    if (dark) {
        g.fill(dlo, dhi);
    }
    Color *cw = col.ptrw();
    for (int i = 0; i < n; ++i) {
        int ix, iy, iz;
        float fx, fy, fz;
        corners(i, ix, iy, iz, fx, fy, fz);
        float sum = 0.0f, wsum = 0.0f;
        for (int k = 0; k < 8; ++k) {
            const int x = ix + (k & 1), c = iy + ((k >> 1) & 1), z = iz + ((k >> 2) & 1);
            if (g.opaque(x, c, z) && !g.sky(x, c, z)) {
                continue;
            }
            const float w = ((k & 1) ? fx : 1.0f - fx) * (((k >> 1) & 1) ? fy : 1.0f - fy)
                    * (((k >> 2) & 1) ? fz : 1.0f - fz);
            sum += w * (float)g.light(x, c, z);
            wsum += w;
        }
        const float lv = wsum > 1e-5f ? sum / wsum : (float)SKY_MAX;
        cw[i].b = std::clamp(lv / (float)SKY_MAX, 0.0f, 1.0f);
    }
}

void BrickTerrain::set_sky_light(bool on) { g_sky_light.store(on); }
bool BrickTerrain::get_sky_light() { return g_sky_light.load(); }

/// The eye's level: a fill backwards from its cell through open cells, the
/// first sky cell met at d steps giving 15 - d -- the same answer the bake's
/// fill gives that cell, for the cells near the eye only.
double BrickTerrain::sky_light_at(Vector3 point) {
    const int x = (int)std::floor(point.x / STUD_M);
    const int c = (int)std::floor(point.y / BRICK_M);
    const int z = (int)std::floor(point.z / STUD_M);
    SkyGrid g;
    g.init(x - SKY_MAX, z - SKY_MAX, c - SKY_MAX, 2 * SKY_MAX + 1, 2 * SKY_MAX + 1, 2 * SKY_MAX + 1);
    if (g.sky(x, c, z)) {
        return SKY_MAX;
    }
    // `level` doubles as the visited mark: steps + 1.
    std::vector<uint32_t> cur, next;
    cur.push_back((uint32_t)g.ci(x, c, z));
    g.level[g.ci(x, c, z)] = 1;
    const size_t plane = (size_t)g.nx * g.nz;
    static const int NX[6] = { -1, 1, 0, 0, 0, 0 };
    static const int NY[6] = { 0, 0, -1, 1, 0, 0 };
    static const int NZ[6] = { 0, 0, 0, 0, -1, 1 };
    for (int d = 1; d <= SKY_MAX && !cur.empty(); ++d) {
        next.clear();
        for (uint32_t i : cur) {
            const int cc = g.c0 + (int)(i / plane);
            const size_t r = i % plane;
            const int zz = g.z0 + (int)(r / (size_t)g.nx);
            const int xx = g.x0 + (int)(r % (size_t)g.nx);
            for (int k = 0; k < 6; ++k) {
                const int ax = xx + NX[k], ac = cc + NY[k], az = zz + NZ[k];
                if (!g.in(ax, ac, az)) {
                    continue;
                }
                const size_t j = g.ci(ax, ac, az);
                if (g.level[j] != 0) {
                    continue;
                }
                g.level[j] = 1;
                if (g.opaque(ax, ac, az)) {
                    continue;
                }
                if (g.sky(ax, ac, az)) {
                    return SKY_MAX - d;
                }
                next.push_back((uint32_t)j);
            }
        }
        cur.swap(next);
    }
    return 0.0;
}

/// The block light of the cell holding `point`: the bake's fill_block over a
/// box light's reach round it, seeded by the lava in that box. Nothing to do,
/// and no grid made, when there is no lava near.
double BrickTerrain::block_light_at(Vector3 point) {
    if (BrickFluid::lava_total() <= 0) {
        return 0.0;
    }
    const int x = (int)std::floor(point.x / STUD_M);
    const int c = (int)std::floor(point.y / BRICK_M);
    const int z = (int)std::floor(point.z / STUD_M);
    std::vector<int32_t> lava;
    BrickFluid::lava_cells_in(Vector3i(x - SKY_MAX, c - SKY_MAX, z - SKY_MAX),
            Vector3i(x + SKY_MAX, c + SKY_MAX, z + SKY_MAX), lava);
    if (lava.empty()) {
        return 0.0;
    }
    SkyGrid g;
    g.init(x - SKY_MAX, z - SKY_MAX, c - SKY_MAX, 2 * SKY_MAX + 1, 2 * SKY_MAX + 1, 2 * SKY_MAX + 1);
    const Vector3i at(x, c, z);
    if (g.fill_block(at, at, lava) == 0) {
        return 0.0;
    }
    return (double)g.block_light(x, c, z);
}

/// A colour as one whole number of 24 bits (8 a channel, r at bit 0): exact
/// in a float, which the overlay's instance colour is.
static inline float pack_rgb(float r, float g, float b) {
    auto q = [](float v) { return (int)std::lround(std::clamp(v, 0.0f, 1.0f) * 255.0f); };
    return (float)(q(r) | (q(g) << 8) | (q(b) << 16));
}

/// A box face's corner as a corner of the box (bit 0 x max, bit 1 y max,
/// bit 2 z max), and back. Face f: +x -x +y -y +z -z; a face's corner c: bit
/// 0 its u max, bit 1 its v max (x faces u z, v y; y faces u x, v z; z faces
/// u x, v y).
static inline int box_vertex(int f, int c) {
    const int a = f >> 1, hi = (f & 1) == 0 ? 1 : 0, cu = c & 1, cv = (c >> 1) & 1;
    if (a == 0) {
        return hi | (cv << 1) | (cu << 2);
    }
    if (a == 1) {
        return cu | (hi << 1) | (cv << 2);
    }
    return cu | (cv << 1) | (hi << 2);
}
/// The corner of face f at box vertex v, or -1 if f does not touch it.
static inline int face_corner(int f, int v) {
    const int a = f >> 1, hi = (f & 1) == 0 ? 1 : 0;
    const int sx = v & 1, sy = (v >> 1) & 1, sz = (v >> 2) & 1;
    if ((a == 0 ? sx : a == 1 ? sy : sz) != hi) {
        return -1;
    }
    return a == 0 ? (sz | (sy << 1)) : a == 1 ? (sx | (sz << 1)) : (sx | (sy << 1));
}

/// A laid brick's faces no list drew: each corner takes the light the drawn
/// faces have at that same corner of the box, else the brick's brightest
/// drawn face's. A wall brick through a one-brick wall has a dark face in the
/// room and a lit one outside; one light all over its hidden faces drew bright
/// lines in a dark room (the bricks gate's room_wall, BrickOverlay.md 6). A
/// brick with no face drawn in any list (a surface piece's side, drawn whole)
/// is left as it is.
/// Where drawn faces of different light meet, the DARKER: a hidden face shows
/// only as a strip deep in a groove (a bevel reads its own drawn face, the box
/// shader), and a corner brick's end in the daylight past the wall lit the
/// strip of its underside in the room (a bright slit, HandoffEditCells.md 5h).
static void overlay_fill_undrawn(int sky[4], int &blk, int drawn) {
    if (drawn == 0) {
        return;
    }
    auto lv = [&](int f, int c) { const int n = f * 4 + c; return (sky[n / 6] >> (4 * (n % 6))) & 15; };
    int top = 0, top_blk = 0;
    for (int f = 0; f < 6; ++f) {
        if (((drawn >> (4 * f)) & 15) == 0) {
            continue;
        }
        for (int c = 0; c < 4; ++c) {
            top = std::max(top, lv(f, c));
        }
        top_blk = std::max(top_blk, (blk >> (4 * f)) & 15);
    }
    int out[4] = { sky[0], sky[1], sky[2], sky[3] };
    for (int f = 0; f < 6; ++f) {
        if (((drawn >> (4 * f)) & 15) != 0) {
            continue;
        }
        for (int c = 0; c < 4; ++c) {
            const int v = box_vertex(f, c);
            int best = -1;
            for (int g = 0; g < 6; ++g) {
                if (g == f || ((drawn >> (4 * g)) & 15) == 0) {
                    continue;
                }
                const int gc = face_corner(g, v);
                if (gc >= 0) {
                    best = best < 0 ? lv(g, gc) : std::min(best, lv(g, gc));
                }
            }
            const int l = best >= 0 ? best : top;
            const int n = f * 4 + c, wq = n / 6, sh = 4 * (n % 6);
            out[wq] = (out[wq] & ~(15 << sh)) | (l << sh);
        }
        blk = (blk & ~(15 << (4 * f))) | (top_blk << (4 * f));
    }
    for (int q = 0; q < 4; ++q) {
        sky[q] = out[q];
    }
}

/// The faces of `drawn` (4 bits a face) that are drawn, a bit each, for the box
/// shader: a bevel takes the light of a drawn face (terrain.gdshader
/// TERRAIN_BOX). None counted (a surface piece's side, drawn whole): all.
static float overlay_drawn_mask(int drawn) {
    int m = 0;
    for (int f = 0; f < 6; ++f) {
        m |= ((drawn >> (4 * f)) & 15) != 0 ? 1 << f : 0;
    }
    return (float)(m != 0 ? m : 63);
}

/// The overlay's ranking, shared by overlay_pick and overlay_pick_fast (their
/// answers stay byte for byte the same). `cands` are those in reach, in the
/// cone and facing the eye; the first `take` (returned) are laid.
///
/// VIEW ONLY (the user, 2026-12-08; set_overlay_look): the bricks the eye
/// looks at, out to the whole reach, and none elsewhere. The eye's middle ray
/// finds the first brick box it enters. None within `r` (the eye looks past
/// the reach, at the sky, or far ground): NO brick is laid -- not the near
/// ones at the view's edge -- until it looks at near ground again. Else those
/// within `look` of the middle and no deeper than a metre past the hit (not
/// behind a crest), the smallest angle first, the hit brick before all.
///
/// Else AIMED (2026-12-07): distance plus `aim` metres a radian off the
/// middle, or nearest first with aim 0.
template <class C>
static int64_t overlay_rank(std::vector<C> &cands, const Vector3 &eye, const Vector3 &f, float r,
        int max_bricks, float &far_m, float &look_m) {
    const int64_t total = (int64_t)cands.size();
    int64_t take = std::min<int64_t>(total, std::max(0, max_bricks));
    far_m = r;
    look_m = -1.0f;
    const float look = g_overlay_look.load(std::memory_order_relaxed);
    if (look > 0.0f) {
        constexpr float DEPTH = 1.0f;
        float th = std::numeric_limits<float>::infinity();
        size_t hit = SIZE_MAX;
        for (size_t i = 0; i < cands.size(); ++i) {
            const float *b = cands[i].b;
            float t0 = 0.0f, t1 = th;
            bool in = true;
            for (int ax = 0; ax < 3 && in; ++ax) {
                const float o = eye[ax], d = f[ax], lo = b[ax], hi = b[3 + ax];
                if (std::fabs(d) < 1e-8f) {
                    in = o >= lo && o <= hi;
                    continue;
                }
                float ta = (lo - o) / d, tb = (hi - o) / d;
                if (ta > tb) {
                    std::swap(ta, tb);
                }
                t0 = std::max(t0, ta);
                t1 = std::min(t1, tb);
                in = t0 <= t1;
            }
            if (in && t0 < th) {
                th = t0;
                hit = i;
            }
        }
        if (hit == SIZE_MAX || th > r) {
            return 0;
        }
        look_m = th;
        const float cos_cap = std::cos(look);
        size_t w = 0;
        for (size_t i = 0; i < cands.size(); ++i) {
            C c = cands[i];
            const float *b = c.b;
            const Vector3 to = Vector3((b[0] + b[3]) * 0.5f, (b[1] + b[4]) * 0.5f, (b[2] + b[5]) * 0.5f) - eye;
            const float tl = to.length();
            const float cs = tl > 1e-4f ? to.dot(f) / tl : 1.0f;
            if (i != hit && (std::sqrt(c.d2) > th + DEPTH || cs < cos_cap)) {
                continue;
            }
            c.d2 = i == hit ? -2.0f : -cs;   // a rank from here on: the hit, then the smallest angle
            cands[w++] = c;
        }
        cands.resize(w);
        take = std::min<int64_t>((int64_t)w, std::max(0, max_bricks));
        if (take < (int64_t)w) {
            std::nth_element(cands.begin(), cands.begin() + take, cands.end(),
                    [](const C &x, const C &y) { return x.d2 < y.d2; });
        }
        return take;
    }
    const float aim = g_overlay_aim.load(std::memory_order_relaxed);
    if (take < total && aim > 0.0f) {
        // AIMED (the user, 2026-12-07: a few real bricks, those looked at
        // first; past 3-4 bricks the shader's bevel looks the same): a
        // brick's distance plus `aim` metres a radian off the view's middle.
        // The ground's recess still reaches range_m (far_m): a face sunk
        // along the eye's ray with no box on it draws on the same pixel.
        for (C &c : cands) {
            const float *b = c.b;
            const Vector3 to = Vector3((b[0] + b[3]) * 0.5f, (b[1] + b[4]) * 0.5f, (b[2] + b[5]) * 0.5f) - eye;
            const float tl = to.length();
            const float ang = tl > 1e-4f ? std::acos(std::clamp(to.dot(f) / tl, -1.0f, 1.0f)) : 0.0f;
            c.d2 = std::sqrt(c.d2) + aim * ang;   // a rank from here on, not a distance
        }
        std::nth_element(cands.begin(), cands.begin() + take, cands.end(),
                [](const C &x, const C &y) { return x.d2 < y.d2; });
    } else if (take < total) {
        std::nth_element(cands.begin(), cands.begin() + take, cands.end(),
                [](const C &x, const C &y) { return x.d2 < y.d2; });
        far_m = std::sqrt(cands[(size_t)take].d2);
    }
    return take;
}

Dictionary BrickTerrain::overlay_pick(const Array &lists, Vector3 eye, Vector3 forward, double range_m,
        double cos_half, int max_bricks, const PackedVector3Array &hidden) {
    constexpr int IN = 17, OUT = 20;
    struct Cand {
        float d2;
        const float *b;
        int sky[4];   ///< the faces' sky words, merged
        int blk;
        int drawn;
    };
    std::vector<Cand> cands;
    std::unordered_map<uint64_t, size_t> keys;
    const float r = (float)range_m, r2 = r * r;
    const float ch = (float)cos_half;
    const Vector3 f = forward.length_squared() > 1e-12f ? forward.normalized() : Vector3(0, 0, -1);
    int64_t seen = 0;
    int64_t away = 0;
    const bool facing = g_overlay_facing.load(std::memory_order_relaxed);
    // The arrays stay referenced by `lists` for the call: pointers into them hold.
    for (int64_t li = 0; li < lists.size(); ++li) {
        const Variant &v = lists[li];
        if (v.get_type() != Variant::PACKED_FLOAT32_ARRAY) {
            continue;
        }
        const PackedFloat32Array a = v;   // shares the list's buffer (copy on write)
        const int64_t n = a.size() / IN;
        const float *p = a.ptr();
        seen += n;
        for (int64_t i = 0; i < n; ++i) {
            const float *b = p + i * IN;
            const Vector3 lo(b[0], b[1], b[2]), hi(b[3], b[4], b[5]);
            // Distance to the box.
            const Vector3 q(std::clamp(eye.x, lo.x, hi.x), std::clamp(eye.y, lo.y, hi.y),
                    std::clamp(eye.z, lo.z, hi.z));
            const float d2 = (q - eye).length_squared();
            if (d2 > r2) {
                continue;
            }
            // In the cone: its bounding sphere.
            const Vector3 mid = (lo + hi) * 0.5f;
            const Vector3 to = mid - eye;
            const float rad = (hi - lo).length() * 0.5f;
            const float tl = to.length();
            if (tl > rad && to.dot(f) < tl * ch - rad) {
                continue;
            }
            // Inside a hidden box (a millimetre's give): left out.
            bool gone = false;
            for (int64_t q = 0; q + 1 < hidden.size(); q += 2) {
                const Vector3 &a = hidden[q], &e = hidden[q + 1];
                if (lo.x >= a.x - 1e-3f && lo.y >= a.y - 1e-3f && lo.z >= a.z - 1e-3f
                        && hi.x <= e.x + 1e-3f && hi.y <= e.y + 1e-3f && hi.z <= e.z + 1e-3f) {
                    gone = true;
                    break;
                }
            }
            if (gone) {
                continue;
            }
            const uint64_t k = ((uint64_t)(uint32_t)(int32_t)std::lround(lo.x / STUD_M) & 0x1FFFFFULL)
                    | (((uint64_t)(uint32_t)(int32_t)std::lround(lo.z / STUD_M) & 0x1FFFFFULL) << 21)
                    | (((uint64_t)(uint32_t)floor_div((int)std::lround(lo.y / PLATE_M), PLATES_PER_CELL)
                            & 0x3FFFFFULL) << 42);
            auto found = keys.find(k);
            if (found != keys.end()) {
                // The same brick from another tile: each face from the list
                // that drew more of it.
                Cand &c = cands[found->second];
                const int dr = (int)b[16];
                for (int f = 0; f < 6; ++f) {
                    const int mine = (c.drawn >> (4 * f)) & 15, theirs = (dr >> (4 * f)) & 15;
                    if (theirs <= mine) {
                        continue;
                    }
                    for (int cc = 0; cc < 4; ++cc) {
                        const int n = f * 4 + cc, wq = n / 6, sh = 4 * (n % 6);
                        c.sky[wq] = (c.sky[wq] & ~(15 << sh)) | (((int)b[11 + wq] >> sh & 15) << sh);
                    }
                    c.blk = (c.blk & ~(15 << (4 * f))) | (((int)b[15] >> (4 * f) & 15) << (4 * f));
                    c.drawn = (c.drawn & ~(15 << (4 * f))) | (theirs << (4 * f));
                }
                continue;
            }
            keys.emplace(k, cands.size());
            cands.push_back(Cand{ d2, b, { (int)b[11], (int)b[12], (int)b[13], (int)b[14] }, (int)b[15],
                    (int)b[16] });
        }
    }
    // FACING (the user, 2026-11-28: real bricks only where they are seen): a
    // brick whose drawn faces (4 bits a face, +x -x +y -y +z -z; merged over
    // every list it is in) all turn away from the eye is not seen from here
    // -- a cave wall from behind, a passage past the rock. A brick with no
    // face counted (a surface piece's side, drawn whole) stays.
    if (facing) {
        size_t w = 0;
        for (size_t i = 0; i < cands.size(); ++i) {
            const Cand &c = cands[i];
            bool keep = c.drawn == 0;
            if (!keep) {
                const float *b = c.b;
                const bool vis[6] = { eye.x > b[3], eye.x < b[0], eye.y > b[4], eye.y < b[1],
                        eye.z > b[5], eye.z < b[2] };
                for (int fc = 0; fc < 6 && !keep; ++fc) {
                    keep = vis[fc] && ((c.drawn >> (4 * fc)) & 15) != 0;
                }
            }
            if (keep) {
                cands[w++] = c;
            } else {
                ++away;
            }
        }
        cands.resize(w);
    }
    const int64_t total = (int64_t)cands.size();
    float far_m = r, look_m = -1.0f;
    const int64_t take = overlay_rank(cands, eye, f, r, max_bricks, far_m, look_m);
    PackedFloat32Array buf;
    buf.resize(take * OUT);
    float *w = buf.ptrw();
    for (int64_t i = 0; i < take; ++i) {
        Cand cd = cands[(size_t)i];
        overlay_fill_undrawn(cd.sky, cd.blk, cd.drawn);
        const float *b = cd.b;
        const float sx = b[3] - b[0], sy = b[4] - b[1], sz = b[5] - b[2];
        const float o[OUT] = {
            sx, 0.0f, 0.0f, (b[0] + b[3]) * 0.5f,
            0.0f, sy, 0.0f, (b[1] + b[4]) * 0.5f,
            0.0f, 0.0f, sz, (b[2] + b[5]) * 0.5f,
            pack_rgb(b[7], b[8], b[9]), (float)cd.blk, overlay_drawn_mask(cd.drawn), b[6] * 2.0f + (b[10] > 0.5f ? 1.0f : 0.0f),
            (float)cd.sky[0], (float)cd.sky[1], (float)cd.sky[2], (float)cd.sky[3],
        };
        std::memcpy(w + i * OUT, o, sizeof(o));
    }
    Dictionary out;
    out["buffer"] = buf;
    out["count"] = take;
    out["far_m"] = far_m;
    out["look_m"] = look_m;
    out["seen"] = seen;
    out["away"] = away;
    out["inside"] = total;
    return out;
}

/// overlay_pick's table from a brick's key to its candidate (Docs/
/// HandoffEditCells.md step 6): open addressing, kept between calls and
/// cleared by a stamp, not a node allocated a brick. One a thread.
struct OverlayKeys {
    std::vector<uint64_t> key;
    std::vector<uint32_t> val;
    std::vector<uint32_t> stamp;
    uint32_t gen = 0;
    size_t mask = 0;
    void begin(size_t most) {
        size_t cap = 1024;
        while (cap < most * 2) {
            cap <<= 1;
        }
        if (cap > key.size()) {
            key.assign(cap, 0);
            val.assign(cap, 0);
            stamp.assign(cap, 0);
            gen = 0;
        }
        mask = key.size() - 1;
        if (++gen == 0) {
            std::fill(stamp.begin(), stamp.end(), 0u);
            gen = 1;
        }
    }
    /// The slot of `k`: its value if `found`, else where to put it.
    size_t find(uint64_t k, bool &found) const {
        size_t i = (size_t)((k * 0x9E3779B97F4A7C15ULL) >> 20) & mask;
        while (stamp[i] == gen) {
            if (key[i] == k) {
                found = true;
                return i;
            }
            i = (i + 1) & mask;
        }
        found = false;
        return i;
    }
};

Dictionary BrickTerrain::overlay_pick_fast(const Array &lists, Vector3 eye, Vector3 forward, double range_m,
        double cos_half, int max_bricks, const PackedVector3Array &hidden) {
    // overlay_pick, the same answer byte for byte (the same tests in the same
    // order, the candidates in the same order), with a flat key table, kept
    // buffers, and the hidden boxes' bounds tested before each box.
    constexpr int IN = 17, OUT = 20;
    struct Cand {
        float d2;
        const float *b;
        int sky[4];
        int blk;
        int drawn;
    };
    thread_local std::vector<Cand> cands;
    thread_local OverlayKeys keys;
    cands.clear();
    const float r = (float)range_m, r2 = r * r;
    const float ch = (float)cos_half;
    const Vector3 f = forward.length_squared() > 1e-12f ? forward.normalized() : Vector3(0, 0, -1);
    int64_t seen = 0;
    int64_t away = 0;
    const bool facing = g_overlay_facing.load(std::memory_order_relaxed);
    for (int64_t li = 0; li < lists.size(); ++li) {
        const Variant &v = lists[li];
        if (v.get_type() == Variant::PACKED_FLOAT32_ARRAY) {
            const PackedFloat32Array a = v;
            seen += a.size() / IN;
        }
    }
    keys.begin((size_t)seen);
    // The hidden boxes' bounds, a millimetre out: a box not inside them is in
    // none of them.
    Vector3 hlo(1e30f, 1e30f, 1e30f), hhi(-1e30f, -1e30f, -1e30f);
    for (int64_t q = 0; q + 1 < hidden.size(); q += 2) {
        const Vector3 &ha = hidden[q], &he = hidden[q + 1];
        hlo = Vector3(std::min(hlo.x, ha.x - 1e-3f), std::min(hlo.y, ha.y - 1e-3f), std::min(hlo.z, ha.z - 1e-3f));
        hhi = Vector3(std::max(hhi.x, he.x + 1e-3f), std::max(hhi.y, he.y + 1e-3f), std::max(hhi.z, he.z + 1e-3f));
    }
    const int64_t nh = hidden.size();
    const Vector3 *hv = hidden.ptr();
    for (int64_t li = 0; li < lists.size(); ++li) {
        const Variant &v = lists[li];
        if (v.get_type() != Variant::PACKED_FLOAT32_ARRAY) {
            continue;
        }
        const PackedFloat32Array a = v;   // shares the list's buffer (copy on write)
        const int64_t n = a.size() / IN;
        const float *p = a.ptr();
        for (int64_t i = 0; i < n; ++i) {
            const float *b = p + i * IN;
            const Vector3 lo(b[0], b[1], b[2]), hi(b[3], b[4], b[5]);
            const Vector3 q(std::clamp(eye.x, lo.x, hi.x), std::clamp(eye.y, lo.y, hi.y),
                    std::clamp(eye.z, lo.z, hi.z));
            const float d2 = (q - eye).length_squared();
            if (d2 > r2) {
                continue;
            }
            const Vector3 mid = (lo + hi) * 0.5f;
            const Vector3 to = mid - eye;
            const float rad = (hi - lo).length() * 0.5f;
            const float tl = to.length();
            if (tl > rad && to.dot(f) < tl * ch - rad) {
                continue;
            }
            if (lo.x >= hlo.x && lo.y >= hlo.y && lo.z >= hlo.z && hi.x <= hhi.x && hi.y <= hhi.y
                    && hi.z <= hhi.z) {
                bool gone = false;
                for (int64_t qq = 0; qq + 1 < nh; qq += 2) {
                    const Vector3 &ha = hv[qq], &he = hv[qq + 1];
                    if (lo.x >= ha.x - 1e-3f && lo.y >= ha.y - 1e-3f && lo.z >= ha.z - 1e-3f
                            && hi.x <= he.x + 1e-3f && hi.y <= he.y + 1e-3f && hi.z <= he.z + 1e-3f) {
                        gone = true;
                        break;
                    }
                }
                if (gone) {
                    continue;
                }
            }
            const uint64_t k = ((uint64_t)(uint32_t)(int32_t)std::lround(lo.x / STUD_M) & 0x1FFFFFULL)
                    | (((uint64_t)(uint32_t)(int32_t)std::lround(lo.z / STUD_M) & 0x1FFFFFULL) << 21)
                    | (((uint64_t)(uint32_t)floor_div((int)std::lround(lo.y / PLATE_M), PLATES_PER_CELL)
                            & 0x3FFFFFULL) << 42);
            bool found;
            const size_t slot = keys.find(k, found);
            if (found) {
                // The same brick from another tile: each face from the list
                // that drew more of it.
                Cand &c = cands[keys.val[slot]];
                const int dr = (int)b[16];
                for (int fc = 0; fc < 6; ++fc) {
                    const int mine = (c.drawn >> (4 * fc)) & 15, theirs = (dr >> (4 * fc)) & 15;
                    if (theirs <= mine) {
                        continue;
                    }
                    for (int cc = 0; cc < 4; ++cc) {
                        const int nn = fc * 4 + cc, wq = nn / 6, sh = 4 * (nn % 6);
                        c.sky[wq] = (c.sky[wq] & ~(15 << sh)) | (((int)b[11 + wq] >> sh & 15) << sh);
                    }
                    c.blk = (c.blk & ~(15 << (4 * fc))) | (((int)b[15] >> (4 * fc) & 15) << (4 * fc));
                    c.drawn = (c.drawn & ~(15 << (4 * fc))) | (theirs << (4 * fc));
                }
                continue;
            }
            keys.key[slot] = k;
            keys.val[slot] = (uint32_t)cands.size();
            keys.stamp[slot] = keys.gen;
            cands.push_back(Cand{ d2, b, { (int)b[11], (int)b[12], (int)b[13], (int)b[14] }, (int)b[15],
                    (int)b[16] });
        }
    }
    if (facing) {
        size_t w = 0;
        for (size_t i = 0; i < cands.size(); ++i) {
            const Cand &c = cands[i];
            bool keep = c.drawn == 0;
            if (!keep) {
                const float *b = c.b;
                const bool vis[6] = { eye.x > b[3], eye.x < b[0], eye.y > b[4], eye.y < b[1],
                        eye.z > b[5], eye.z < b[2] };
                for (int fc = 0; fc < 6 && !keep; ++fc) {
                    keep = vis[fc] && ((c.drawn >> (4 * fc)) & 15) != 0;
                }
            }
            if (keep) {
                cands[w++] = c;
            } else {
                ++away;
            }
        }
        cands.resize(w);
    }
    const int64_t total = (int64_t)cands.size();
    float far_m = r, look_m = -1.0f;
    const int64_t take = overlay_rank(cands, eye, f, r, max_bricks, far_m, look_m);
    PackedFloat32Array buf;
    buf.resize(take * OUT);
    float *w = buf.ptrw();
    for (int64_t i = 0; i < take; ++i) {
        Cand cd = cands[(size_t)i];
        overlay_fill_undrawn(cd.sky, cd.blk, cd.drawn);
        const float *b = cd.b;
        const float sx = b[3] - b[0], sy = b[4] - b[1], sz = b[5] - b[2];
        const float o[OUT] = {
            sx, 0.0f, 0.0f, (b[0] + b[3]) * 0.5f,
            0.0f, sy, 0.0f, (b[1] + b[4]) * 0.5f,
            0.0f, 0.0f, sz, (b[2] + b[5]) * 0.5f,
            pack_rgb(b[7], b[8], b[9]), (float)cd.blk, overlay_drawn_mask(cd.drawn), b[6] * 2.0f + (b[10] > 0.5f ? 1.0f : 0.0f),
            (float)cd.sky[0], (float)cd.sky[1], (float)cd.sky[2], (float)cd.sky[3],
        };
        std::memcpy(w + i * OUT, o, sizeof(o));
    }
    Dictionary out;
    out["buffer"] = buf;
    out["count"] = take;
    out["far_m"] = far_m;
    out["look_m"] = look_m;
    out["seen"] = seen;
    out["away"] = away;
    out["inside"] = total;
    return out;
}

Dictionary BrickTerrain::overlay_find(const Array &lists, Vector3 point) {
    constexpr int IN = 17;
    constexpr float E = 1e-3f;
    Dictionary out;
    const float *hit = nullptr;
    PackedFloat32Array best;   // a copy of the brick's floats, merged
    std::vector<PackedFloat32Array> held;
    held.reserve((size_t)lists.size());
    for (int64_t li = 0; li < lists.size(); ++li) {
        const Variant &v = lists[li];
        if (v.get_type() != Variant::PACKED_FLOAT32_ARRAY) {
            continue;
        }
        held.push_back(v);
    }
    // The brick: the first box holding the point; then the same brick in the
    // other lists, each face from the one that drew more of it.
    for (const PackedFloat32Array &a : held) {
        const float *p = a.ptr();
        const int64_t n = a.size() / IN;
        for (int64_t i = 0; i < n; ++i) {
            const float *b = p + i * IN;
            if (point.x < b[0] || point.y < b[1] || point.z < b[2] || point.x > b[3] || point.y > b[4]
                    || point.z > b[5]) {
                continue;
            }
            if (hit == nullptr) {
                hit = b;
                best.resize(IN);
                std::memcpy(best.ptrw(), b, sizeof(float) * IN);
                continue;
            }
            if (std::fabs(b[0] - hit[0]) > E || std::fabs(b[2] - hit[2]) > E || std::fabs(b[1] - hit[1]) > 0.13f) {
                continue;
            }
            float *w = best.ptrw();
            int sky[4] = { (int)w[11], (int)w[12], (int)w[13], (int)w[14] };
            int blk = (int)w[15], drawn = (int)w[16];
            for (int f = 0; f < 6; ++f) {
                const int mine = (drawn >> (4 * f)) & 15, theirs = ((int)b[16] >> (4 * f)) & 15;
                if (theirs <= mine) {
                    continue;
                }
                for (int cc = 0; cc < 4; ++cc) {
                    const int k = f * 4 + cc, wq = k / 6, sh = 4 * (k % 6);
                    sky[wq] = (sky[wq] & ~(15 << sh)) | ((((int)b[11 + wq]) >> sh & 15) << sh);
                }
                blk = (blk & ~(15 << (4 * f))) | ((((int)b[15]) >> (4 * f) & 15) << (4 * f));
                drawn = (drawn & ~(15 << (4 * f))) | (theirs << (4 * f));
            }
            for (int q = 0; q < 4; ++q) {
                w[11 + q] = (float)sky[q];
            }
            w[15] = (float)blk;
            w[16] = (float)drawn;
        }
    }
    if (hit == nullptr) {
        return out;
    }
    const float *w = best.ptr();
    Vector3 lo(w[0], w[1], w[2]), hi(w[3], w[4], w[5]);
    // Stacked on or under it, the same footprint: one piece.
    for (bool grew = true; grew;) {
        grew = false;
        for (const PackedFloat32Array &a : held) {
            const float *p = a.ptr();
            const int64_t n = a.size() / IN;
            for (int64_t i = 0; i < n; ++i) {
                const float *b = p + i * IN;
                if (std::fabs(b[0] - lo.x) > E || std::fabs(b[3] - hi.x) > E || std::fabs(b[2] - lo.z) > E
                        || std::fabs(b[5] - hi.z) > E) {
                    continue;
                }
                if (std::fabs(b[1] - hi.y) < E && b[4] > hi.y + E) {
                    hi.y = b[4];
                    grew = true;
                } else if (std::fabs(b[4] - lo.y) < E && b[1] < lo.y - E) {
                    lo.y = b[1];
                    grew = true;
                }
            }
        }
    }
    out["brick"] = best;
    out["lo"] = lo;
    out["hi"] = hi;
    return out;
}

/// set_section_region (Docs/HandoffEditCells.md 7): 16 = the deep sections
/// baked by region and kept round the eye (build_section_impl); 0 = below.
static std::atomic<int> g_sec_region{ 0 };
static Dictionary build_section_impl(int tx, int sy, int tz, bool use_cache);
Dictionary BrickTerrain::build_section(int tx, int sy, int tz) {
    if (g_sec_region.load(std::memory_order_relaxed) == 16) {
        return build_section_impl(tx, sy, tz, true);
    }
    BrickMap overlay;
    t_bricks = &overlay;
    struct OverlayReset { ~OverlayReset() { t_bricks = nullptr; } } overlay_reset;
    const uint64_t t0 = Time::get_singleton()->get_ticks_usec();
    Dictionary out;
    TileSample s;
    MeshBuf m;
    PackedFloat32Array boxes;
    PackedInt32Array box_regions;
    int cave_boxes = 0;
    PackedFloat32Array studs;
    int stud_count = 0;
    DetailBufs detail;
    ColBands cols;
    struct ColsReset { ~ColsReset() { t_cols = nullptr; } } cols_reset;
    // Each stage's time (the bench's deep case, Docs/HandoffEditCells.md 7).
    Dictionary stage_ms;
    uint64_t ts = t0;
    auto stage = [&](const char *k) {
        stage_ms[k] = ms_since(ts);
        ts = Time::get_singleton()->get_ticks_usec();
    };
    if (sample_section(tx, sy, tz, s)) {
        stage("sample");
        cols.make(s);
        t_cols = &cols;
        const std::vector<int32_t> owner((size_t)TILE * TILE, -1);
        const std::vector<Piece> pieces;
        mask_faces(m, s, owner, pieces, g_field.seed, studs, stud_count);
        stage("faces");
        std::vector<uint8_t> behind;
        if (behind_wanted(tx, sy, tz)) {
            behind_faces(m, s, false, behind);
            out["behind_baked"] = true;
        }
        stage("behind");
        cave_boxes = add_section_boxes(s, boxes, box_regions);
        stage("boxes");
        if (g_edge_slopes) {
            t_detail_gx0 = s.tx * TILE;
            t_detail_gz0 = s.tz * TILE;
            place_voxel_details(s, 0, 0, TILE, TILE, s.lo_owned(), s.hi_owned(), detail, nullptr);
            push_placed(detail, s.tx, s.tz, 0, 0, TILE, TILE, s.lo_owned(), s.hi_owned());
        }
        stage("details");
        sky_light_pass(m, s, false, out, &studs);
        light_details(m, detail);
        stage("light");
        stage_ms["light_overlay"] = (double)out.get("sky_overlay_ms", 0.0);
        t_behind = nullptr;
        out["glass_mesh"] = split_glass(m);
        out["behind_mesh"] = split_behind(m);
        out["own_lo"] = s.own_lo;
        out["own_hi"] = s.own_hi;
    }
    Array mesh;
    if (!m.verts.is_empty()) {
        mesh.resize(Mesh::ARRAY_MAX);
        mesh[Mesh::ARRAY_VERTEX] = m.verts;
        mesh[Mesh::ARRAY_NORMAL] = m.normals;
        mesh[Mesh::ARRAY_COLOR] = m.colours;
        mesh[Mesh::ARRAY_TEX_UV] = m.uvs;
        mesh[Mesh::ARRAY_TEX_UV2] = m.uv2s;
        mesh[Mesh::ARRAY_INDEX] = m.indices;
        mesh[Mesh::ARRAY_CUSTOM0] = m.custom0;
    }
    // The keys TerrainTile reads, so a section is drawn by the same node.
    out["mesh"] = mesh;
    // The bricks it drew a face of (Docs/BrickOverlay.md).
    out["overlay_bricks"] = bricks_floats(overlay);
    t_bricks = nullptr;
    // Studs on the cave floors (Docs/MineWorld.md 20), drawn by the section's
    // TerrainTile like a surface tile's.
    out["studs"] = studs;
    out["stud_stride"] = stud_stride();
    out["tufts"] = PackedFloat32Array();
    out["pebbles"] = PackedFloat32Array();
    for (int k = 0; k < DK_COUNT; ++k) {
        out[DETAIL_KEYS[k]] = detail[(size_t)k];
    }
    out["bricks"] = PackedFloat32Array();
    out["brick_count"] = 0;
    out["boxes"] = boxes;
    out["box_count"] = boxes.size() / 6;
    out["box_regions"] = box_regions;
    out["box_region_studs"] = coll_region();
    out["cave_box_count"] = cave_boxes;
    out["piece_count"] = 0;
    out["triangle_count"] = m.indices.size() / 3;
    out["stud_count"] = stud_count;
    out["scatter_count"] = 0;
    stage("arrays_overlay");
    out["stage_ms"] = stage_ms;
    out["build_ms"] = (double)(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
    return out;
}

// --- step 5a: regions, their hashes and the kept regions ----------------------
// (Docs/HandoffEditCells.md 5a)

/// One region's bake: its meshes (lit), things, overlay notes, and what it
/// read (`geo`) and when its light was made.
struct RegionOut {
    RegionRect r;
    uint64_t geo = 0;
    uint64_t geo_parts[5] = { 0, 0, 0, 0, 0 };
    bool geo_ok = false;
    MeshBuf main, glass, behind;
    PackedFloat32Array studs, tufts, pebbles, bricks;
    DetailBufs detail;   ///< the detail layer's pieces, by DetailKind
    int stud_count = 0, scatter_count = 0, brick_count = 0, curve_cells = 0;
    std::vector<NoteRec> notes;
    /// Lit from the kept light (else: lit again next bake), at log number
    /// lit_seq, reading the light cells in lit_box (x c z lo, then hi).
    bool lit_kept = false;
    uint64_t lit_seq = 0;
    std::array<int, 6> lit_box{ 0, 0, 0, -1, -1, -1 };
    LightReads lit_reads;
    /// Lit with the kept light on (its changes are all in the log).
    bool lit_logged = false;
    /// Its behind vertices' walks (sample plates) and the behind cells there.
    std::array<int, 6> walk_box{ 0, 0, 0, -1, -1, -1 };
    uint64_t walk_hash = 0;
    /// ...the cells they stepped through and what each read (walk_pack;
    /// g_walk_cells: the check, in place of walk_hash).
    std::vector<uint64_t> walk_cells;
    /// Step 5c: where each BEHIND_FACE vertex of main, glass, behind (in
    /// vertex order) read its light (LightSegs::bq); `lpts_ok` once lit so.
    std::vector<Vector3> lpts[3];
    bool lpts_ok = false;
    /// What it read PAST THE SAMPLE (an odd square cut by the tile edge: the
    /// next tile's cells of its pattern bricks; t_edge_reads): x, z, plates
    /// lo and hi a column, their box, and the cell log's number before the
    /// sample it was baked from -- used again only while no edit since meets
    /// one of them.
    std::vector<std::array<int, 4>> edge_cols;
    std::array<int, 6> edge_box{ 0, 0, 0, -1, -1, -1 };
    uint64_t edge_seq = 0;
    bool dark = false;
    float ylo = 1e30f, yhi = -1e30f;
};

static std::atomic<int> g_mesh_region{ 0 };

/// The tile's regions; false (one region, the tile) when they are off. The
/// pattern library's squares: even courses' at multiples of its square,
/// odd courses' shifted by its offset -- a pattern brick never crosses one.
static bool tile_regions(std::vector<RegionRect> &out) {
    out.clear();
    const int sq = brick::fit_square();
    const int off = brick::fit_square_offset();
    const bool on = g_mesh_region.load(std::memory_order_relaxed) == 16 && sq == 16 && off >= 0
            && TILE == 32 && g_bond_top && !g_smooth_terrain && !brick::g_slope_pieces
            && g_sun_dir.length_squared() < 1e-6f;
    if (!on) {
        out.push_back(RegionRect());
        return false;
    }
    for (int z = 0; z < TILE; z += 16) {
        for (int x = 0; x < TILE; x += 16) {
            out.push_back(RegionRect{ x, z, x + 16, z + 16, 0 });
        }
    }
    const int o = ((off % 16) + 16) % 16;
    std::vector<int> cuts{ 0 };
    for (int c = o; c < TILE; c += 16) {
        if (c > 0) {
            cuts.push_back(c);
        }
    }
    cuts.push_back(TILE);
    for (size_t zi = 0; zi + 1 < cuts.size(); ++zi) {
        for (size_t xi = 0; xi + 1 < cuts.size(); ++xi) {
            out.push_back(RegionRect{ cuts[xi], cuts[zi], cuts[xi + 1], cuts[zi + 1], 1 });
        }
    }
    return true;
}

/// HEIGHT BANDS FOR TALL TILES (Docs/HandoffEditCells.md 5i; set_tile_band,
/// courses; 0: none). A building's tile is ~50 courses of walls: every shot
/// baked and lit whole regions of it, roof to ground, for one brick. A region
/// whose columns have faces over more than two bands is cut at every band
/// edge (the same heights whatever is built or dug, so an edit moves none but
/// the end ones): its surface things (pieces, studs, scatter, details) one
/// region, its faces a region a band. A face is one course tall whoever draws
/// it, so no face is cut: the same faces in another order.
static std::atomic<int> g_tile_band{ 12 };
static void band_regions(std::vector<RegionRect> &regs, const ColBands &cols) {
    const int band = g_tile_band.load(std::memory_order_relaxed) * PLATES_PER_CELL;
    if (band <= 0) {
        return;
    }
    std::vector<RegionRect> sq;
    sq.swap(regs);
    for (const RegionRect &R : sq) {
        int lo = INT_MAX, hi = INT_MIN;
        for (int z = R.z0; z < R.z1; ++z) {
            for (int x = R.x0; x < R.x1; ++x) {
                int a = 0, b = 0;
                cols.face_range(x, z, a, b);
                lo = std::min(lo, a);
                hi = std::max(hi, b);
            }
        }
        // The first edge at least a band over the lowest face, the last one
        // at least half a band under the highest.
        const int first = (floor_div(lo, band) + 2) * band;
        const int last = floor_div(hi - band / 2, band) * band;
        if (hi - lo <= 2 * band || first > last) {
            regs.push_back(R);
            continue;
        }
        if (R.parity == 0) {
            RegionRect r = R;
            r.what = RegionRect::SURFACE;
            regs.push_back(r);
        }
        for (int y = first - band; y <= last; y += band) {
            RegionRect r = R;
            r.what = RegionRect::FACES;
            r.y0 = y == first - band ? INT_MIN : y;
            r.y1 = y == last ? INT_MAX : y + band;
            regs.push_back(r);
        }
    }
}

struct H64 {
    uint64_t h = 0x243F6A8885A308D3ULL;
    void u64(uint64_t v) {
        h ^= v + 0x9E3779B97F4A7C15ULL + (h << 6) + (h >> 2);
        h *= 0xFF51AFD7ED558CCDULL;
        h ^= h >> 31;
    }
    void bytes(const void *p, size_t n) {
        const uint8_t *b = (const uint8_t *)p;
        while (n >= 8) {
            uint64_t v;
            memcpy(&v, b, 8);
            u64(v);
            b += 8;
            n -= 8;
        }
        uint64_t v = 0;
        memcpy(&v, b, n);
        u64(v ^ ((uint64_t)n << 56));
    }
};

/// The plates past a height band (RegionRect::y0, y1) its bake may read: a
/// face's neighbour, a tall brick under it, a detail piece's step 4 courses off.
constexpr int BAND_HALO = 4 * PLATES_PER_CELL + 1;

/// The brick serials (brick_serial) of every column a tile's regions may read
/// a built or placed brick of, taken BEFORE its sample.
struct BrickSerials {
    /// A region's cells and HALO (2) round them ask their bricks; the old
    /// pattern's (bond_rect) reads 3 studs from the cell asked.
    static constexpr int REACH = 5;
    static constexpr int PAD = 15 + REACH;   ///< an odd square cut by the tile edge
    static constexpr int SIDE = TILE + 2 * PAD;
    int tx, tz;
    std::map<int, std::vector<uint32_t>> layers;   ///< by height (BRICK_LAYER); none: every count 0
    BrickSerials(int p_tx, int p_tz) : tx(p_tx), tz(p_tz) {
        static_assert(PAD <= TILE, "the tiles next to it hold its reach");
        for (int dz = -1; dz <= 1; ++dz) {
            for (int dx = -1; dx <= 1; ++dx) {
                std::vector<std::pair<int, const BrickSerialPages::Page *>> pages;   // never freed
                {
                    std::shared_lock<std::shared_mutex> lk(g_brick_serials->lock);
                    auto it = g_brick_serials->pages.find(piece_key(tx + dx, tz + dz));
                    if (it != g_brick_serials->pages.end()) {
                        for (const auto &kv : it->second) {
                            pages.emplace_back(kv.first, kv.second.get());
                        }
                    }
                }
                const int x0 = std::max(dx * TILE, -PAD), x1 = std::min((dx + 1) * TILE, TILE + PAD);
                const int z0 = std::max(dz * TILE, -PAD), z1 = std::min((dz + 1) * TILE, TILE + PAD);
                for (const auto &pg : pages) {
                    std::vector<uint32_t> &v = layers[pg.first];
                    v.resize((size_t)SIDE * SIDE, 0);
                    for (int z = z0; z < z1; ++z) {
                        for (int x = x0; x < x1; ++x) {
                            v[(size_t)(x + PAD) + (size_t)SIDE * (z + PAD)] =
                                    (*pg.second)[(size_t)(x - dx * TILE) + (size_t)TILE * (z - dz * TILE)].load(std::memory_order_acquire);
                        }
                    }
                }
            }
        }
    }
    /// Region R's: its whole pattern square(s) -- a brick cut by a built cell
    /// is cut whole -- and REACH round them.
    void hash(H64 &h, const RegionRect &R) const {
        int x0 = R.x0, z0 = R.z0, x1 = R.x1, z1 = R.z1;
        if (R.parity == 1) {
            const int off = brick::fit_square_offset();
            const int gx = tx * TILE, gz = tz * TILE;
            x0 = off + 16 * floor_div(gx + R.x0 - off, 16) - gx;
            z0 = off + 16 * floor_div(gz + R.z0 - off, 16) - gz;
            x1 = off + 16 * (floor_div(gx + R.x1 - 1 - off, 16) + 1) - gx;
            z1 = off + 16 * (floor_div(gz + R.z1 - 1 - off, 16) + 1) - gz;
        }
        x0 = std::max(x0 - REACH + PAD, 0);
        z0 = std::max(z0 - REACH + PAD, 0);
        x1 = std::min(x1 + REACH + PAD, SIDE);
        z1 = std::min(z1 + REACH + PAD, SIDE);
        for (const auto &kv : layers) {
            // A height band's own plates and what it reads past them.
            const int lo = kv.first * BRICK_LAYER, hi = lo + BRICK_LAYER;   // [lo, hi)
            if ((R.y0 != INT_MIN && hi <= R.y0 - BAND_HALO) || (R.y1 != INT_MAX && lo >= R.y1 + BAND_HALO)) {
                continue;
            }
            // A layer nothing was counted in here is as no layer at all: a
            // page made for another corner of the tile changes no hash.
            H64 l;
            uint32_t any = 0;
            for (int z = z0; z < z1; ++z) {
                const uint32_t *row = &kv.second[(size_t)x0 + (size_t)SIDE * z];
                for (int x = 0; x < x1 - x0; ++x) {
                    any |= row[x];
                }
                l.bytes(row, (size_t)(x1 - x0) * sizeof(uint32_t));
            }
            if (any != 0) {
                h.u64((uint64_t)(uint32_t)kv.first);
                h.u64(l.h);
            }
        }
    }
};

/// What every region of a tile reads alike: the field, the switches.
static uint64_t region_global_hash(int tx, int tz, bool behind_baked, bool tops, uint8_t mat0) {
    H64 h;
    h.u64(field_serial());
    h.u64(((uint64_t)(uint32_t)tx << 32) | (uint32_t)tz);
    h.u64((g_sky_light.load(std::memory_order_relaxed) ? 1u : 0u) | (behind_baked ? 2u : 0u)
            | (tops ? 4u : 0u) | (g_bond_top ? 8u : 0u) | ((uint64_t)mat0 << 8)
            | ((uint64_t)stud_stride() << 16) | ((uint64_t)(uint32_t)brick::fit_square_offset() << 32)
            | ((uint64_t)(g_edge_slopes ? 1u : 0u) << 24) | ((uint64_t)(g_calm_ground ? 1u : 0u) << 25)
            | ((uint64_t)(g_ramps ? 1u : 0u) << 26) | ((uint64_t)(g_world_slopes ? 0u : 1u) << 27)
            | ((uint64_t)(uint32_t)(g_green_patches * 100.0f + 0.5f) << 48));
    h.u64(g_edge_slopes && BrickFluid::get_sea_on() ? (uint64_t)(uint32_t)BrickFluid::get_sea_course() : ~0ULL);
    h.u64(detail_rm_serial(tx, tz));
    return h.h;
}

static void hash_piece(H64 &h, const Piece &p) {
    h.u64(((uint64_t)(uint16_t)p.ox) | ((uint64_t)(uint16_t)p.oz << 16) | ((uint64_t)(uint16_t)p.sx << 32)
            | ((uint64_t)(uint16_t)p.sz << 48));
    h.u64(((uint64_t)(uint16_t)p.h) | ((uint64_t)(uint16_t)p.top << 16) | ((uint64_t)p.mat << 32)
            | ((uint64_t)p.studded << 40) | ((uint64_t)p.kind << 48) | ((uint64_t)p.ramp << 56));
    h.u64(((uint64_t)p.slope_len) | ((uint64_t)p.fall << 8) | ((uint64_t)p.slope_s0 << 16)
            | ((uint64_t)p.overlay << 24) | ((uint64_t)p.held << 32));
    h.u64(((uint64_t)(uint16_t)p.bx) | ((uint64_t)(uint16_t)p.bz << 16) | ((uint64_t)(uint16_t)p.bsx << 32)
            | ((uint64_t)(uint16_t)p.bsz << 48));
}

/// The old edge part of the region hash (block serials): BrickTerrain.
/// set_edge_serials(true), the A/B.
static std::atomic<bool> g_edge_serials{ false };

/// Did an edit since the region's bake meet a cell it read past its sample?
static bool region_edge_hit(const RegionOut &r) {
    if (r.edge_cols.empty()) {
        return false;
    }
    const Vector3i blo(r.edge_box[0], r.edge_box[1], r.edge_box[2]), bhi(r.edge_box[3], r.edge_box[4], r.edge_box[5]);
    std::lock_guard<std::mutex> lk(g_cell_log.lock);
    if (r.edge_seq <= g_cell_log.dropped_to) {
        return true;
    }
    for (auto it = g_cell_log.e.rbegin(); it != g_cell_log.e.rend() && it->seq >= r.edge_seq; ++it) {
        if (it->lo.x > bhi.x || it->hi.x < blo.x || it->lo.y > bhi.y || it->hi.y < blo.y
                || it->lo.z > bhi.z || it->hi.z < blo.z) {
            continue;
        }
        for (const auto &c : r.edge_cols) {
            if (c[0] >= it->lo.x && c[0] <= it->hi.x && c[1] >= it->lo.z && c[1] <= it->hi.z
                    && it->lo.y <= c[3] && it->hi.y >= c[2]) {
                return true;
            }
        }
    }
    return false;
}

/// WHAT A REGION READS, hashed. Its faces read cells round them, and a cell's
/// brick (BondView) reads the cells of that brick, which is in the region's
/// own square (the pattern library's rule; the behind pass keys a face by
/// its own brick only) -- so: every sample array over the region and HALO
/// round it (cells over the
/// plates where any of those columns meets open air, a tall brick under it,
/// the air over); the behind pass's cells there; the pieces owning those
/// columns and the columns round each piece that touches the region. Past
/// the sample it reads the next tiles' cells: their edge serials.
static uint64_t region_geo_hash(uint64_t *parts, const TileSample &s, const RegionRect &R, const std::vector<Piece> &pieces,
        const std::vector<int32_t> &owner, const std::vector<uint8_t> *behind, const ColBands &cols,
        uint64_t global, int tx, int tz, const std::vector<int16_t> *blo, const std::vector<int16_t> *bhi,
        const BrickSerials &bricks) {
    // Cells beside a face, and the cell beside that (the edge probes); a
    // face's brick is in its region's square (pattern bricks never cross one).
    constexpr int HALO = 2;
    H64 h, hc, hb, hp, he;   // the parts (why a region was baked again: stats)
    h.u64(global);
    h.u64((uint64_t)R.x0 | ((uint64_t)R.z0 << 8) | ((uint64_t)R.x1 << 16) | ((uint64_t)R.z1 << 24)
            | ((uint64_t)(R.parity + 1) << 32) | ((uint64_t)R.what << 40));
    const int wx0 = std::max(R.x0 - HALO, -MARGIN), wx1 = std::min(R.x1 + HALO, TILE + MARGIN);
    const int wz0 = std::max(R.z0 - HALO, -MARGIN), wz1 = std::min(R.z1 + HALO, TILE + MARGIN);
    const int ww = wx1 - wx0;
    int lo = INT_MAX, hi = INT_MIN;
    for (int z = wz0; z < wz1; ++z) {
        for (int x = wx0; x < wx1; ++x) {
            const int i = TileSample::idx(x, z);
            lo = std::min(lo, (int)cols.lo_open[(size_t)i] - 1);
            hi = std::max(hi, (int)cols.hi_solid[(size_t)i]);
        }
    }
    lo -= 3 * PLATES_PER_CELL + 1;   // a tall brick's courses under its exposed one
    hi += 1;
    // The behind cells here, wherever the air that exposed their bricks is.
    if (blo != nullptr) {
        for (int z = wz0; z < wz1; ++z) {
            for (int x = wx0; x < wx1; ++x) {
                const int i = TileSample::idx(x, z);
                if ((*blo)[(size_t)i] <= (*bhi)[(size_t)i]) {
                    lo = std::min(lo, (int)(*blo)[(size_t)i] - 2);
                    hi = std::max(hi, (int)(*bhi)[(size_t)i] + 2);
                }
            }
        }
    }
    if (R.y0 != INT_MIN || R.y1 != INT_MAX) {
        // A height band (step 7) reads its own plates and a few courses
        // round them (a face's neighbour, a tall brick under it, a detail
        // piece's step 4 courses off): only those. After the behind cells
        // above: they widened a band to its whole column again, and a shot
        // at a wall baked every band of it (5i).
        h.u64(((uint64_t)(uint32_t)R.y0 << 32) | (uint32_t)R.y1);
        // (The end bands have no edge: INT_MIN - 13 wraps round to no plates
        // at all, and they were used again whatever changed in them.)
        if (R.y0 != INT_MIN) {
            lo = std::max(lo, R.y0 - BAND_HALO);
        }
        if (R.y1 != INT_MAX) {
            hi = std::min(hi, R.y1 - 1 + BAND_HALO);
        }
    }
    bricks.hash(hc, R);
    const int ytop = s.y0 + s.ysize;
    hc.u64((uint64_t)(uint32_t)lo | ((uint64_t)(uint32_t)hi << 32));
    hc.u64(lo < s.y0 ? (uint64_t)(uint32_t)s.y0 : 0);
    hc.u64(hi >= ytop ? (uint64_t)(uint32_t)ytop : 0);
    hc.u64(s.lo_owned() >= lo - 2 ? (uint64_t)(uint32_t)s.lo_owned() : 0);
    hc.u64(s.hi_owned() <= hi + 2 ? (uint64_t)(uint32_t)s.hi_owned() : 0);
    const int ylo = std::max(lo, s.y0), yhi = std::min(hi, ytop - 1);
    for (int z = wz0; z < wz1; ++z) {
        for (int y = ylo; y <= yhi; ++y) {
            const size_t i = (size_t)s.vidx(wx0, y, z);
            hc.bytes(&s.vox[i], (size_t)ww);
            hc.bytes(&s.open[i], (size_t)ww);
            if (behind != nullptr) {
                hb.bytes(&(*behind)[i], (size_t)ww);
            }
        }
        const size_t c = (size_t)TileSample::idx(wx0, z);
        hc.bytes(&s.tp[c], (size_t)ww * sizeof(int16_t));
        hc.bytes(&s.gtp[c], (size_t)ww * sizeof(int16_t));
        hc.bytes(&s.h[c], (size_t)ww * sizeof(int16_t));
        hc.bytes(&s.mat[c], (size_t)ww);
        hc.bytes(&s.col[c], (size_t)ww);
        hc.bytes(&s.plate[c], (size_t)ww);
        hc.bytes(&s.ramp[c], (size_t)ww);
        hc.bytes(&s.smooth[c], (size_t)ww);
        for (const std::vector<uint8_t> *a : { &s.sl_r, &s.sl_len, &s.sl_d, &s.sl_fall }) {
            if (!a->empty()) {
                hc.bytes(&(*a)[c], (size_t)ww);
            }
        }
        for (int x = std::max(wx0, 0); x < std::min(wx1, TILE); ++x) {
            if (z < 0 || z >= TILE) {
                break;
            }
            const int32_t o = owner[(size_t)x + TILE * z];
            if (o < 0) {
                hp.u64(~0ULL);
            } else {
                hash_piece(hp, pieces[(size_t)o]);
            }
        }
    }
    // Each piece that touches the region: the columns round it (its sides,
    // its partners) -- a piece may reach past the halo.
    std::vector<uint8_t> seen(pieces.size(), 0);
    auto ring = [&](size_t pi) {
        if (seen[pi]) {
            return;
        }
        seen[pi] = 1;
        const Piece &p = pieces[pi];
        hash_piece(hp, p);
        for (int z = p.oz - 1; z <= p.oz + p.sz; ++z) {
            for (int x = p.ox - 1; x <= p.ox + p.sx; ++x) {
                const int i = TileSample::idx(x, z);
                hp.u64((uint64_t)(uint16_t)s.tp[(size_t)i] | ((uint64_t)s.smooth[(size_t)i] << 16)
                        | ((uint64_t)s.ramp[(size_t)i] << 24) | ((uint64_t)(s.sl_r.empty() ? 0 : s.sl_r[(size_t)i]) << 32));
                const int32_t o = (x >= 0 && z >= 0 && x < TILE && z < TILE) ? owner[(size_t)x + TILE * z] : -1;
                hp.u64(o < 0 ? ~0ULL : ((uint64_t)pieces[(size_t)o].kind | ((uint64_t)pieces[(size_t)o].overlay << 8)));
            }
        }
    };
    for (int z = R.z0; z < R.z1; ++z) {
        for (int x = R.x0; x < R.x1; ++x) {
            const int32_t o = owner[(size_t)x + TILE * z];
            if (o >= 0) {
                ring((size_t)o);
            }
        }
    }
    for (size_t pi = 0; pi < pieces.size(); ++pi) {
        const Piece &p = pieces[pi];
        if (p.ox >= R.x0 && p.ox < R.x1 && p.oz >= R.z0 && p.oz < R.z1) {
            ring(pi);
        }
    }
    // Past the sample: an odd course's square cut by the tile edge holds
    // bricks reaching into the next tiles, read by BondView past the
    // sample's margin. The serials of that square's blocks out there.
    // (Not any more: the edge boxes, region_edge_boxes, and the cell log
    // decide it -- block serials over the whole square, every height, baked
    // the next tile's edge regions again for nearly every shot near an edge,
    // Docs/HandoffEditCells.md 5c. `edge_serials` brings the old way back.)
    if (g_edge_serials.load(std::memory_order_relaxed) && R.parity == 1
            && (R.x0 == 0 || R.z0 == 0 || R.x1 == TILE || R.z1 == TILE)) {
        const int off = brick::fit_square_offset();
        const int gx0 = tx * TILE, gz0 = tz * TILE;
        const int sx0 = off + 16 * floor_div(gx0 + R.x0 - off, 16), sz0 = off + 16 * floor_div(gz0 + R.z0 - off, 16);
        const int B = BLOCK_SERIAL_STUDS;
        for (int bz = floor_div(sz0, B); bz <= floor_div(sz0 + 15, B); ++bz) {
            for (int bx = floor_div(sx0, B); bx <= floor_div(sx0 + 15, B); ++bx) {
                const bool inside = bx * B >= gx0 - MARGIN && bx * B + B <= gx0 + TILE + MARGIN
                        && bz * B >= gz0 - MARGIN && bz * B + B <= gz0 + TILE + MARGIN;
                if (!inside) {
                    he.u64(((uint64_t)(uint32_t)bx << 32) | (uint32_t)bz);
                    he.u64(block_serial(bx, bz));
                }
            }
        }
    }
    // Where rocks and tufts may go (scatter_ground_ok) reads the edits, not
    // just the cells: a course written back as it was is no longer ground as
    // generated. Its answer for the region's columns, with the cells.
    if (!edits_empty()) {
        uint64_t bits = 0;
        int k = 0;
        for (int z = R.z0; z < R.z1; ++z) {
            for (int x = R.x0; x < R.x1; ++x) {
                bits = (bits << 1) | (scatter_ground_ok(s, tx * TILE + x, tz * TILE + z, x, z) ? 1U : 0U);
                if (++k == 64) {
                    hc.u64(bits);
                    bits = 0;
                    k = 0;
                }
            }
        }
        hc.u64(bits);
    }
    const uint64_t pv[5] = { h.h, hc.h, hb.h, hp.h, he.h };
    H64 all;
    for (int k = 0; k < 5; ++k) {
        all.u64(pv[k]);
        if (parts != nullptr) {
            parts[k] = pv[k];
        }
    }
    return all.h;
}

/// The behind cells in `b` (sample plates, clipped to the sample).
static uint64_t behind_box_hash(const TileSample &s, const std::vector<uint8_t> &cells, const std::array<int, 6> &b) {
    H64 h;
    const int x0 = std::max(b[0], -MARGIN), x1 = std::min(b[3], TILE + MARGIN - 1);
    const int z0 = std::max(b[2], -MARGIN), z1 = std::min(b[5], TILE + MARGIN - 1);
    const int y0 = std::max(b[1], s.y0), y1 = std::min(b[4], s.y0 + s.ysize - 1);
    h.u64(((uint64_t)(uint32_t)y0 << 32) | (uint32_t)y1);
    if (cells.empty()) {
        return h.h;
    }
    for (int z = z0; z <= z1; ++z) {
        for (int y = y0; y <= y1 && x0 <= x1; ++y) {
            h.bytes(&cells[(size_t)s.vidx(x0, y, z)], (size_t)(x1 - x0 + 1));
        }
    }
    return h.h;
}

/// Did a kept region's behind walks change (they would end elsewhere)?
static bool walk_changed(const TileSample &s, const std::vector<uint8_t> &behind, const RegionOut &r) {
    if (r.walk_box[0] > r.walk_box[3]) {
        return false;   // no behind vertex walked
    }
    if (g_walk_cells.load(std::memory_order_relaxed)) {
        return !walk_cells_same(s, behind, r.walk_cells);
    }
    return behind_box_hash(s, behind, r.walk_box) != r.walk_hash;
}
/// What a relit region keeps of its walks: the box, and the cells or the
/// box's hash (whichever g_walk_cells checks).
static void walk_keep(RegionOut &o, const TileSample &s, const std::vector<uint8_t> &behind, LightSegs &segs, size_t k) {
    o.walk_box = k < segs.wbox.size() ? segs.wbox[k] : std::array<int, 6>{ 0, 0, 0, -1, -1, -1 };
    const bool walked = o.walk_box[0] <= o.walk_box[3];
    if (g_walk_cells.load(std::memory_order_relaxed)) {
        o.walk_hash = 0;
        o.walk_cells = walked && k < segs.wcells.size() ? walk_cells_done(segs.wcells[k]) : std::vector<uint64_t>();
    } else {
        o.walk_hash = walked ? behind_box_hash(s, behind, o.walk_box) : 0;
        o.walk_cells.clear();
    }
}

/// THE KEPT REGIONS: the tiles round the eye (light_ring), least recently
/// used out. Never destroyed at exit with the engine gone: a pointer, cleared
/// by BrickTerrain::release_caches from the module's uninitialize.
struct RegionCache {
    std::mutex lock;
    struct Tile {
        std::vector<std::shared_ptr<const RegionOut>> r;
        uint64_t used = 0;
        /// The cell log's number before the sample its regions were last
        /// checked against (a bake's, or a light-only rewrite's, 5c).
        uint64_t geo_seq = 0;
    };
    std::unordered_map<int64_t, Tile> tiles;
    uint64_t clock = 0;
    std::atomic<int64_t> baked{ 0 }, kept{ 0 }, relit{ 0 }, builds{ 0 };
    /// Why kept regions were baked again: global, cells, behind, pieces, edges.
    std::atomic<int64_t> why[5] = { 0, 0, 0, 0, 0 };
    /// Which part of the global hash changed for a tile since its last bake
    /// (field, flags -- sky, behind, tops, mat0): 5d.
    std::atomic<int64_t> why_global[2] = { 0, 0 };
    std::mutex glock;
    std::unordered_map<uint64_t, std::array<uint64_t, 2>> gparts;
    /// Why kept regions were lit again: not kept light (or lava), the log, a walk.
    std::atomic<int64_t> why_light[3] = { 0, 0, 0 };
};
static RegionCache *g_rcache = new RegionCache();
constexpr size_t RCACHE_MAX = 25;   // the light ring's 5 x 5

static void region_cache_get(int tx, int tz, std::vector<std::shared_ptr<const RegionOut>> &out,
        uint64_t *geo_seq = nullptr) {
    std::lock_guard<std::mutex> lk(g_rcache->lock);
    auto it = g_rcache->tiles.find(piece_key(tx, tz));
    if (it != g_rcache->tiles.end()) {
        out = it->second.r;
        it->second.used = ++g_rcache->clock;
        if (geo_seq != nullptr) {
            *geo_seq = it->second.geo_seq;
        }
    }
}

static void region_cache_put(int tx, int tz, const std::vector<std::shared_ptr<const RegionOut>> &r,
        uint64_t geo_seq = 0) {
    std::vector<std::shared_ptr<const RegionOut>> old;   // freed out of the lock
    std::lock_guard<std::mutex> lk(g_rcache->lock);
    RegionCache::Tile &t = g_rcache->tiles[piece_key(tx, tz)];
    old.swap(t.r);
    t.r = r;
    t.geo_seq = geo_seq;
    t.used = ++g_rcache->clock;
    while (g_rcache->tiles.size() > RCACHE_MAX) {
        auto worst = g_rcache->tiles.begin();
        for (auto it = g_rcache->tiles.begin(); it != g_rcache->tiles.end(); ++it) {
            if (it->second.used < worst->second.used) {
                worst = it;
            }
        }
        g_rcache->tiles.erase(worst);
    }
}

static void region_cache_clear() {
    std::unordered_map<int64_t, RegionCache::Tile> old;
    std::lock_guard<std::mutex> lk(g_rcache->lock);
    old.swap(g_rcache->tiles);
}

static void region_cache_stats(Dictionary &d, bool reset) {
    int64_t bytes = 0;
    int regions = 0;
    {
        std::lock_guard<std::mutex> lk(g_rcache->lock);
        for (const auto &kv : g_rcache->tiles) {
            for (const auto &r : kv.second.r) {
                ++regions;
                for (const MeshBuf *b : { &r->main, &r->glass, &r->behind }) {
                    bytes += (int64_t)b->verts.size() * (12 + 12 + 16 + 8 + 8 + 4) + (int64_t)b->indices.size() * 4;
                }
                bytes += ((int64_t)r->studs.size() + r->tufts.size() + r->pebbles.size() + r->bricks.size()) * 4;
                for (const PackedFloat32Array &db : r->detail) {
                    bytes += (int64_t)db.size() * 4;
                }
                bytes += (int64_t)r->notes.size() * (int64_t)sizeof(NoteRec);
                bytes += (int64_t)r->walk_cells.size() * 8;
            }
        }
        d["region_tiles"] = (int)g_rcache->tiles.size();
    }
    d["region_kept_regions"] = regions;
    d["region_bytes"] = bytes;
    d["region_builds"] = g_rcache->builds.load();
    d["region_baked"] = g_rcache->baked.load();
    d["region_reused"] = g_rcache->kept.load();
    d["region_relit"] = g_rcache->relit.load();
    static const char *WHY[5] = { "region_why_global", "region_why_cells", "region_why_behind", "region_why_pieces",
        "region_why_edges" };
    static const char *WHYL[3] = { "region_light_unkept", "region_light_log", "region_light_walk" };
    for (int k = 0; k < 3; ++k) {
        d[WHYL[k]] = g_rcache->why_light[k].load();
        if (reset) {
            g_rcache->why_light[k] = 0;
        }
    }
    static const char *WHYG[2] = { "region_global_field", "region_global_flags" };
    for (int k = 0; k < 2; ++k) {
        d[WHYG[k]] = g_rcache->why_global[k].load();
        if (reset) {
            g_rcache->why_global[k] = 0;
        }
    }
    for (int k = 0; k < 5; ++k) {
        d[WHY[k]] = g_rcache->why[k].load();
        if (reset) {
            g_rcache->why[k] = 0;
        }
    }
    if (reset) {
        g_rcache->builds = 0;
        g_rcache->baked = 0;
        g_rcache->kept = 0;
        g_rcache->relit = 0;
    }
}

/// A region's notes into the tile's overlay list (t_bricks), as called.
static void replay_notes(const std::vector<NoteRec> &notes) {
    std::vector<NoteRec> *log = t_note_log;
    t_note_log = nullptr;
    for (const NoteRec &n : notes) {
        if (n.kind == 0) {
            note_brick(n.a[0], n.a[1], n.a[2], n.a[3], n.a[4], n.a[5], n.mat, n.col, n.studded, n.a[6]);
        } else {
            note_face(n.a[0], n.a[1], n.a[2], n.a[3], n.a[4], n.a[5], n.a[6], n.a[7], n.a[8]);
        }
    }
    t_note_log = log;
}

/// `src` appended to `dst`, its indices moved on.
static void join_mesh(MeshBuf &dst, const MeshBuf &src) {
    const int nv = src.verts.size();
    if (nv == 0) {
        return;
    }
    const int base = dst.verts.size();
    if (base == 0 && dst.verts.a.capacity() == 0) {
        dst.verts = src.verts;
        dst.normals = src.normals;
        dst.colours = src.colours;
        dst.uvs = src.uvs;
        dst.uv2s = src.uv2s;
        dst.indices = src.indices;
        dst.custom0 = src.custom0;
        return;
    }
    dst.verts.append_array(src.verts);
    dst.normals.append_array(src.normals);
    dst.colours.append_array(src.colours);
    dst.uvs.append_array(src.uvs);
    dst.uv2s.append_array(src.uv2s);
    dst.custom0.append_array(src.custom0);
    const int ni = src.indices.size();
    const int at = dst.indices.size();
    dst.indices.resize(at + ni);
    int32_t *w = dst.indices.ptrw() + at;
    const int32_t *r = src.indices.ptr();
    for (int i = 0; i < ni; ++i) {
        w[i] = r[i] + base;
    }
}

/// Is tile (tx, tz) lit from the kept light (sky_light_pass's `kept`)?
static bool light_kept_for(int tx, int tz) {
    return g_kept_light.load(std::memory_order_relaxed) && light_ring(tx, tz)
            && deepest_edit_near(tx, tz) != INT_MAX;
}

/// Step 5c: what the tile's regions read, all of them, in order -- the same
/// number means the same geometry (a light-only rewrite checks it against
/// the tile drawn).
static uint64_t tile_geo_hash(const std::vector<std::shared_ptr<const RegionOut>> &use) {
    H64 h;
    h.u64((uint64_t)use.size());
    for (const auto &r : use) {
        h.u64(r ? r->geo : 0);
    }
    return h.h;
}

/// The kept regions of (tx, tz) replaced by `now` only if they are still
/// `was` (a full bake may have put its own meanwhile).
static bool region_cache_swap(int tx, int tz, const std::vector<std::shared_ptr<const RegionOut>> &was,
        const std::vector<std::shared_ptr<const RegionOut>> &now, uint64_t geo_seq) {
    std::vector<std::shared_ptr<const RegionOut>> old;   // freed out of the lock
    std::lock_guard<std::mutex> lk(g_rcache->lock);
    auto it = g_rcache->tiles.find(piece_key(tx, tz));
    if (it == g_rcache->tiles.end() || it->second.r != was) {
        return false;
    }
    old.swap(it->second.r);
    it->second.r = now;
    it->second.used = ++g_rcache->clock;
    it->second.geo_seq = geo_seq;
    return true;
}

/// Lava within the light's reach of these regions of tile (tx, tz) (their
/// heights +- 15 courses, the tile +- 19 studs). Block light is not in the
/// light log, so a region near lava is lit again at every bake; lava ANYWHERE
/// was every region of every bake (the mine world's caves have lava:
/// Docs/HandoffEditCells.md 5d).
static bool lava_near_regions(int tx, int tz, const std::vector<std::shared_ptr<const RegionOut>> &regions) {
    if (BrickFluid::lava_total() <= 0) {
        return false;
    }
    float ylo = 1e30f, yhi = -1e30f;
    for (const auto &r : regions) {
        if (r) {
            ylo = std::min(ylo, r->ylo);
            yhi = std::max(yhi, r->yhi);
        }
    }
    if (ylo > yhi) {
        return false;
    }
    const float course_m = PLATE_M * (float)PLATES_PER_CELL;
    const int reach = SKY_MAX + 4;   // the light's reach, and the studs a vertex reads round it
    const int gx0 = tx * TILE, gz0 = tz * TILE;
    const Vector3i qlo(gx0 - reach, (int)std::floor(ylo / course_m) - SKY_MAX - 1, gz0 - reach);
    const Vector3i qhi(gx0 + TILE - 1 + reach, (int)std::floor(yhi / course_m) + SKY_MAX + 1, gz0 + TILE - 1 + reach);
    std::vector<int32_t> lv;
    BrickFluid::lava_cells_in(qlo, qhi, lv);
    return !lv.empty();
}


void BrickTerrain::set_tile_band(int courses) { g_tile_band.store(std::max(courses, 0), std::memory_order_relaxed); }

void BrickTerrain::set_bake_threads(int n) {
    g_bake_threads.store(std::clamp(n, 1, 8), std::memory_order_relaxed);
}
int64_t BrickTerrain::next_clear_epoch() { return brick::next_clear_epoch(); }
int BrickTerrain::get_bake_threads() { return g_bake_threads.load(std::memory_order_relaxed); }

static Dictionary build_tile_impl(int tx, int tz, bool use_cache);
Dictionary BrickTerrain::build_tile(int tx, int tz) {
    return build_tile_impl(tx, tz, true);
}
Dictionary BrickTerrain::build_tile_uncached(int tx, int tz) {
    return build_tile_impl(tx, tz, false);
}

void BrickTerrain::set_island_pieces(bool on) {
    if (on != g_island_pieces.load(std::memory_order_relaxed)) {
        g_island_pieces.store(on, std::memory_order_relaxed);
        brick::bump_field_version();
    }
}
bool BrickTerrain::get_island_pieces() { return island_pieces(); }

Dictionary BrickTerrain::build_island(int tx, int tz) {
    struct PartScope {
        int was;
        PartScope() : was(t_part) { t_part = 1; }
        ~PartScope() { t_part = was; }
    } scope;
    if (!island_pieces() || !biomes_on()) {
        // Nothing of its own: the whole tile is build_tile's.
        t_part = 0;
        Dictionary d;
        d["mesh"] = Array();
        d["empty"] = true;
        return d;
    }
    return build_tile_impl(tx, tz, true);
}

Vector2i BrickTerrain::island_window(int tx, int tz) {
    if (!island_pieces() || !biomes_on()) {
        return Vector2i(1, 0);
    }
    const GenParams &p = gen_params();
    const uint32_t seed = g_field.seed;
    const int x0 = tx * TILE, z0 = tz * TILE;
    if (!sky_near_rect(p, seed, x0, z0, x0 + TILE, z0 + TILE)) {
        return Vector2i(1, 0);
    }
    int lo = INT_MAX, hi = INT_MIN;
    for (int lz = 0; lz < TILE; ++lz) {
        for (int lx = 0; lx < TILE; ++lx) {
            if (!sky_near(p, seed, x0 + lx, z0 + lz)) {
                continue;
            }
            const BColumn c = biome_column(seed, x0 + lx, z0 + lz);
            const int cap = island_cap(c);
            if (cap != INT_MAX) {
                lo = std::min(lo, cap);
                hi = std::max(hi, c.bound_p);
            }
        }
    }
    return hi >= lo ? Vector2i(lo, hi) : Vector2i(1, 0);
}

void BrickTerrain::set_thread_part(int part) { t_part = part == 1 ? 1 : 0; }
int brick::part_at(int x, int yp, int z) {
    if (!island_pieces() || !biomes_on() || !sky_near(gen_params(), g_field.seed, x, z)) {
        return 0;
    }
    return yp >= island_cap(biome_column(g_field.seed, x, z)) ? 1 : 0;
}
int BrickTerrain::ground_surface_plate(int x, int z) { return ground_plate(x, z); }
void BrickTerrain::set_mesh_region(int studs) {
    g_mesh_region.store(studs == 16 ? 16 : 0, std::memory_order_relaxed);
    region_cache_clear();
}
int BrickTerrain::get_mesh_region() { return g_mesh_region.load(std::memory_order_relaxed); }
static void sec_cache_clear();
static void sec_boxes_clear();
void BrickTerrain::clear_region_cache() {
    region_cache_clear();
    sec_cache_clear();
    sec_boxes_clear();
}
void BrickTerrain::release_caches() {
    region_cache_clear();
    sec_cache_clear();
    sec_boxes_clear();
    g_bake_crew->stop();
}

static Dictionary build_tile_impl(int tx, int tz, bool use_cache) {
    BrickMap overlay;
    t_bricks = &overlay;
    struct OverlayReset { ~OverlayReset() { t_bricks = nullptr; } } overlay_reset;
    const uint64_t t0 = Time::get_singleton()->get_ticks_usec();

    const uint64_t cell_seq0 = cell_log_seq();   // before the sample (5c)
    const BrickSerials bricks0(tx, tz);   // and these
    TileSample s;
    const uint64_t pack_ver = brick::tile_version(tx, tz);   // before it, as packed_tile
    sample_tile(g_field, tx, tz, s);
    const int64_t clear_epoch = brick::clear_epoch_now();   // after the sample
    // Each stage's ms (terrain_edit_bench_probe; Docs/HandoffEditCells.md 0).
    Dictionary stage_ms;
    stage_ms["sample"] = ms_since(t0);
    ColBands cols;
    cols.make(s);
    t_cols = &cols;
    struct ColsReset { ~ColsReset() { t_cols = nullptr; } } cols_reset;
    // THE PACKING BESIDE THE BEHIND CELLS (Docs/HandoffEditCells.md 5i): both
    // read the sample only, so the pack is one item of the crew's rows. The
    // behind cells ask whether the tile has pieces at all (`tops_view`):
    // taken as yes, and done again in the case it has none.
    std::shared_ptr<const brick::TilePack> packed;
    const int pack_part = brick::current_part();
    const std::function<void()> pack = [&]() {
        const brick::PartScope as(pack_part);   // a helper's own is the ground's
        packed = brick::pack_sampled(tx, tz, s, pack_ver, nullptr);
    };
    const bool behind_baked = behind_tile(tx, tz) && t_bricks != nullptr;
    std::vector<uint8_t> behind;
    int behind_lo = 0, behind_hi = -1;
    double behind_cells_ms = 0.0, behind_mask_ms = 0.0;
    std::optional<BondView> bake_view_o;
    std::vector<BondRect> bake_memo;
    // The crew's views for this bake: the behind cells' rows, then the
    // regions, each helper with the same one (5d).
    std::optional<CrewViews> crew_o;
    struct ViewReset { ~ViewReset() { t_view = nullptr; t_rect_memo = nullptr; t_rect_reads = nullptr; } } view_reset;
    auto views = [&](bool tops) {
        t_rect_memo = nullptr;
        bake_view_o.emplace(s, tops);
        bake_memo.assign((size_t)TILE * TILE * bake_view_o->c_n, BondRect{ 0, 0, 0, 0 });
        crew_o.emplace();
        t_view = &*bake_view_o;
        t_rect_memo = &bake_memo;
    };
    RectReads bake_rect_reads;
    t_rect_reads = &bake_rect_reads;
    {
        const uint64_t tb = Time::get_singleton()->get_ticks_usec();
        views(true);
        if (behind_baked) {
            exposed_brick_cells_crew(s, true, *crew_o, behind, behind_lo, behind_hi, &pack);
        } else {
            pack();
        }
        if (packed->pieces.empty()) {
            bake_rect_reads = RectReads();
            views(false);
            if (behind_baked) {
                exposed_brick_cells_crew(s, false, *crew_o, behind, behind_lo, behind_hi);
            }
        }
        behind_cells_ms = behind_baked ? ms_since(tb) : 0.0;
    }
    CrewViews &crew = *crew_o;
    const std::vector<Piece> &pieces = packed->pieces;
    const std::vector<int32_t> &owner = packed->owner;
    // (With the behind cells, whose ms it is beside.)
    stage_ms["pack"] = ms_since(t0) - (double)stage_ms["sample"];
    uint64_t ts = Time::get_singleton()->get_ticks_usec();

    MeshBuf m;
    PackedFloat32Array boxes;
    const int gx0 = tx * TILE;
    const int gz0 = tz * TILE;

    // --- curved ground ---------------------------------------------------
    //
    // The same field and the same `tp`, with a different top face: one
    // vertex a column, interpolated. See Terrain.md 18.5.
    //
    // A corner's height is the mean of the four columns that meet there --
    // EXCEPT where one of them is bricked, and then it takes that brick's
    // exact top. The curve has to land on the brick's top edge rather than
    // near it, or the boundary is a row of pinholes.
    const int CLO = -1, CHI = TILE + 1;
    const int CSPAN = CHI - CLO + 1;
    std::vector<float> cy;
    if (g_smooth_terrain) {
        cy.assign((size_t)CSPAN * CSPAN, 0.0f);
        for (int cz = CLO; cz <= CHI; ++cz) {
            for (int cx = CLO; cx <= CHI; ++cx) {
                // THE CONTINUOUS FIELD, not the mean of the quantised tops.
                //
                // Averaging `tp` was the first version and it is barely a
                // curve at all: `tp` IS the staircase, and the mean of four
                // steps is another step with a bevel on it. On gentle
                // plate-quantised ground the four columns round a corner
                // usually agree, so the average equalled the column and the
                // "curve" was the same flat quad the bricks would have
                // drawn -- except without the packing, so the ground lost
                // its 2x4s and gained nothing. That is exactly what it
                // looked like.
                //
                // `raw_plate` is the surface BEFORE the floor, so a corner
                // is smooth by construction and the cells either side of it
                // interpolate a real slope. The half plate puts the curve
                // through the middle of the staircase it replaces rather
                // than along its top.
                float sum = 0.0f;
                int n = 0;
                int hard = -100000;
                for (int dz = -1; dz <= 0; ++dz) {
                    for (int dx = -1; dx <= 0; ++dx) {
                        const int i = TileSample::idx(cx + dx, cz + dz);
                        sum += (g_field.raw_plate(gx0 + cx + dx, gz0 + cz + dz) + 0.5f)
                                * PLATE_M;
                        ++n;
                        if (!s.smooth[i]) {
                            hard = std::max<int>(hard, s.tp[i]);
                        }
                    }
                }
                // Against brick, the curve lands on the brick's top edge
                // exactly -- that has not changed and is what keeps the
                // seam shut.
                cy[(size_t)(cx - CLO) + CSPAN * (cz - CLO)] =
                        hard > -100000 ? (float)(hard + 1) * PLATE_M : sum / (float)n;
            }
        }
    }
    // LOW-POLY CURVES (Terrain.md 18.7). A curve drawn one quad a stud costs
    // about twice the triangles of packed brick (§18.5). On a grid of K-stud
    // blocks:
    //
    //  1. EDGES. Every K-long edge of the grid with curve on BOTH sides of it
    //     along its whole length has the corners along it moved onto the
    //     straight line between its two ends. Both tiles that share a tile
    //     edge see the cells either side of it (the sample carries a cell of
    //     border), so they move the same corners the same way, and a 1x1
    //     curve cell next to a merged block reads the block's edge exactly --
    //     no gap. An edge next to brick is never moved: its corners take the
    //     brick's exact top (above), which is what keeps that seam shut.
    //  2. BLOCKS. A block whose K x K cells are all curve and whose four edges
    //     were all moved is drawn as ONE quad, and the corners inside it are
    //     moved onto that quad so collision and studs agree with the drawing.
    const int K = (g_smooth_terrain && g_curve_step > 1 && TILE % g_curve_step == 0)
            ? g_curve_step : 1;
    const int KB = TILE / K;
    std::vector<uint8_t> coarse;
    if (K > 1) {
        auto at = [&](int cx, int cz) -> float & {
            return cy[(size_t)(cx - CLO) + CSPAN * (cz - CLO)];
        };
        auto sm = [&](int lx, int lz) -> bool { return s.smooth[TileSample::idx(lx, lz)] != 0; };
        // Edges along X at z = j*K (cells z-1 and z either side), and along Z.
        std::vector<uint8_t> ex((size_t)KB * (KB + 1), 0), ez((size_t)(KB + 1) * KB, 0);
        for (int j = 0; j <= KB; ++j) {
            for (int i = 0; i < KB; ++i) {
                const int x0 = i * K, z = j * K;
                bool all = true;
                for (int k = 0; k < K && all; ++k) {
                    all = sm(x0 + k, z - 1) && sm(x0 + k, z);
                }
                if (all) {
                    ex[(size_t)i + KB * j] = 1;
                    const float a = at(x0, z), b = at(x0 + K, z);
                    for (int k = 1; k < K; ++k) {
                        at(x0 + k, z) = a + (b - a) * ((float)k / (float)K);
                    }
                }
                const int x = j * K, z0 = i * K;
                all = true;
                for (int k = 0; k < K && all; ++k) {
                    all = sm(x - 1, z0 + k) && sm(x, z0 + k);
                }
                if (all) {
                    ez[(size_t)j + (KB + 1) * i] = 1;
                    const float a = at(x, z0), b = at(x, z0 + K);
                    for (int k = 1; k < K; ++k) {
                        at(x, z0 + k) = a + (b - a) * ((float)k / (float)K);
                    }
                }
            }
        }
        coarse.assign((size_t)KB * KB, 0);
        for (int bz = 0; bz < KB; ++bz) {
            for (int bx = 0; bx < KB; ++bx) {
                if (!ex[(size_t)bx + KB * bz] || !ex[(size_t)bx + KB * (bz + 1)]
                        || !ez[(size_t)bx + (KB + 1) * bz] || !ez[(size_t)(bx + 1) + (KB + 1) * bz]) {
                    continue;
                }
                const int x0 = bx * K, z0 = bz * K;
                bool all = true;
                for (int lz = z0; lz < z0 + K && all; ++lz) {
                    for (int lx = x0; lx < x0 + K; ++lx) {
                        if (!sm(lx, lz)) {
                            all = false;
                            break;
                        }
                    }
                }
                if (!all) {
                    continue;
                }
                coarse[(size_t)bx + KB * bz] = 1;
                const float a = at(x0, z0), b = at(x0 + K, z0);
                const float c = at(x0 + K, z0 + K), d = at(x0, z0 + K);
                for (int cz = z0 + 1; cz < z0 + K; ++cz) {
                    for (int cx = x0 + 1; cx < x0 + K; ++cx) {
                        const float u = (float)(cx - x0) / (float)K;
                        const float v = (float)(cz - z0) / (float)K;
                        at(cx, cz) = (a + (b - a) * u) * (1.0f - v) + (d + (c - d) * u) * v;
                    }
                }
            }
        }
    }
    auto corner_y = [&](int cx, int cz) -> float {
        return cy[(size_t)(cx - CLO) + CSPAN * (cz - CLO)];
    };
    // Central differences over the corner grid. A vertex normal, which is
    // the whole point: a flat quad per cell would be a staircase with the
    // steps painted out.
    // The drawn height at the middle of a cell: what stands on it has to
    // agree with what it looks like.
    auto cell_surface = [&](int lx, int lz) -> float {
        return 0.25f * (corner_y(lx, lz) + corner_y(lx + 1, lz)
                + corner_y(lx + 1, lz + 1) + corner_y(lx, lz + 1));
    };
    auto corner_n = [&](int cx, int cz) -> Vector3 {
        const float dx = corner_y(cx - 1, cz) - corner_y(cx + 1, cz);
        const float dz = corner_y(cx, cz - 1) - corner_y(cx, cz + 1);
        return Vector3(dx, 2.0f * STUD_M, dz).normalized();
    };

    // Collision is merged across the whole tile, NOT emitted per piece.
    //
    // A piece is a rendering decision; the collider only has to match the
    // SURFACE. One box a piece meant 338 CollisionShape3D nodes a tile and
    // 8,450 across the test field -- which was the entire 813 ms scene build
    // against 0.5 ms of C++. Greedy rectangles over equal collision height
    // bring a flat tile back to a handful.
    //
    // A RAMP collides at half a brick rather than at its full step, so the
    // 0.42 m rise a ramp exists to soften is actually soft to walk up and not
    // only to look at. A proper wedge shape is the real answer and is what
    // `bake_shaped_archetype` is for; this is the cheap version.
    std::vector<float> ctop((size_t)TILE * TILE, 0.0f);
    for (int lz = 0; lz < TILE; ++lz) {
        for (int lx = 0; lx < TILE; ++lx) {
            const int i = TileSample::idx(lx, lz);
            float full = (float)(s.tp[i] + 1) * PLATE_M;
            if (g_smooth_terrain && s.smooth[i]) {
                // The middle of the drawn cell, not the column it was cut
                // from: a curve's surface sits up to half a plate away from
                // its own `tp`, and walking a curve while standing on the
                // staircase under it is exactly the mismatch curves were
                // supposed to remove.
                //
                // QUANTISED to a quarter plate, and that is the whole trick
                // that keeps this affordable: the merge below joins cells of
                // EQUAL height, continuous heights are never equal, and an
                // unquantised curve would hand back one box a cell -- 1,024
                // a tile, which is the 813 ms scene build this merge exists
                // to prevent. A quarter plate is 3.5 cm of worst-case error
                // against 7 cm before.
                full = std::round(cell_surface(lx, lz) / COLLIDE_QUANTUM)
                        * COLLIDE_QUANTUM;
            }
            const int32_t o = owner[(size_t)lx + TILE * lz];
            if (o >= 0 && pieces[o].overlay != 0) {
                full += OVERLAY_M;   // you stand on the tile, not on the brick
            }
            ctop[(size_t)lx + TILE * lz] = (s.ramp[i] != 255) ? full - BRICK_M * 0.5f : full;
            if (o >= 0 && pieces[o].kind == PIECE_SLOPE) {
                // On a slope, the box at the slope's height over this cell,
                // quantised so a row of cells still merges.
                ctop[(size_t)lx + TILE * lz] = std::round(column_surface(s, lx, lz, 0.5f, 0.5f)
                        / COLLIDE_QUANTUM) * COLLIDE_QUANTUM;
            }
        }
    }

    // WHERE EACH COLUMN'S TOP STOPS BEING SOLID (Docs/MineWorld.md 20): the
    // lowest plate of the solid run down from its top, or INT16_MIN past
    // RUN_CAP plates. A top box reached down to the lowest neighbouring column
    // whatever was under the top, so over a cave under a roof -- a course or
    // two thick, beside lower ground -- it filled the cave with a wall you
    // walked into and could not break, drawn open (terrain_audit_probe: 7,158
    // open-air cells inside top boxes over 30 tiles). A merged box that would
    // reach into air under one of its columns is merged again inside itself,
    // over columns that stop alike, and each part stops at its first air; a
    // part over solid ground still reaches its lowest neighbour, so a terrace
    // face keeps its box.
    constexpr int RUN_CAP = 96;
    std::vector<int16_t> sbot((size_t)TILE * TILE, INT16_MIN);
    for (int lz = 0; lz < TILE; ++lz) {
        for (int lx = 0; lx < TILE; ++lx) {
            int yp = s.tp[TileSample::idx(lx, lz)];
            int n = 0;
            while (n < RUN_CAP && s.solid(lx, yp, lz)) {
                --yp;
                ++n;
            }
            if (n < RUN_CAP) {
                sbot[(size_t)lx + TILE * lz] = (int16_t)(yp + 1);
            }
        }
    }
    // Plates of each column its top box covers, from the top down: the cave
    // colliders take the rest (add_cave_boxes).
    std::vector<int16_t> cov((size_t)TILE * TILE, (int16_t)PLATES_PER_CELL);
    // Down to the lowest neighbouring column, so a terrace face has no gap
    // under it. Clamped: a cliff does not need a box to the seabed, only far
    // enough that nothing walks through the face.
    auto box_depth = [&](int x0, int z0, int w, int d, float t) -> float {
        int lowest_p = s.tp[TileSample::idx(x0, z0)];
        for (int dz = -1; dz <= d; ++dz) {
            for (int dx = -1; dx <= w; ++dx) {
                if (dx >= 0 && dx < w && dz >= 0 && dz < d) {
                    continue;
                }
                lowest_p = std::min<int>(lowest_p, s.tp[TileSample::idx(x0 + dx, z0 + dz)]);
            }
        }
        const float floor_y = (float)(lowest_p + 1) * PLATE_M;
        return std::max(t - floor_y, BRICK_M);
    };
    // Each collider region's boxes, made side by side, joined after (5i).
    static thread_local PackedFloat32Array *t_boxes = nullptr;
    auto emit_box = [&](int x0, int z0, int w, int d, float t, int cap) {
        PackedFloat32Array &boxes = *t_boxes;
        float depth = box_depth(x0, z0, w, d, t);
        if (cap != INT16_MIN) {
            depth = std::max(std::min(depth, t - (float)cap * PLATE_M), 0.02f);
        }
        const int bottom = (int)std::ceil((t - depth) / PLATE_M - 1e-3f);
        for (int dz = 0; dz < d; ++dz) {
            for (int dx = 0; dx < w; ++dx) {
                const int tp = s.tp[TileSample::idx(x0 + dx, z0 + dz)];
                cov[(size_t)(x0 + dx) + TILE * (z0 + dz)] = (int16_t)std::max(tp - bottom + 1, 0);
            }
        }
        boxes.push_back(((float)x0 + (float)w * 0.5f) * STUD_M);
        boxes.push_back(t - depth * 0.5f);
        boxes.push_back(((float)z0 + (float)d * 0.5f) * STUD_M);
        boxes.push_back((float)w * STUD_M);
        boxes.push_back(depth);
        boxes.push_back((float)d * STUD_M);
    };
    // Greedy rectangles of equal collision height (and equal `key`) over a
    // region of the tile, handed to `on_rect(x0, z0, w, d)`.
    std::vector<uint8_t> done((size_t)TILE * TILE, 0);
    std::vector<int16_t> key((size_t)TILE * TILE, INT16_MIN);
    auto greedy = [&](int rx, int rz, int rw, int rd,
            const std::function<void(int, int, int, int)> &on_rect) {
        for (int lz = rz; lz < rz + rd; ++lz) {
            for (int lx = rx; lx < rx + rw; ++lx) {
                if (done[(size_t)lx + TILE * lz]) {
                    continue;
                }
                const float t = ctop[(size_t)lx + TILE * lz];
                const int16_t kk = key[(size_t)lx + TILE * lz];
                auto same = [&](int x, int z) {
                    const size_t i = (size_t)x + TILE * z;
                    return !done[i] && ctop[i] == t && key[i] == kk;
                };
                int w = 1;
                while (lx + w < rx + rw && same(lx + w, lz)) {
                    ++w;
                }
                int d = 1;
                while (lz + d < rz + rd) {
                    bool row_ok = true;
                    for (int k = 0; k < w && row_ok; ++k) {
                        row_ok = same(lx + k, lz + d);
                    }
                    if (!row_ok) {
                        break;
                    }
                    ++d;
                }
                for (int dz = 0; dz < d; ++dz) {
                    for (int dx = 0; dx < w; ++dx) {
                        done[(size_t)(lx + dx) + TILE * (lz + dz)] = 1;
                    }
                }
                on_rect(lx, lz, w, d);
            }
        }
    };
    auto top_rect = [&](int x0, int z0, int w, int d) {
        const float t = ctop[(size_t)x0 + TILE * z0];
        const float bottom = t - box_depth(x0, z0, w, d, t);
        bool through_air = false;
        for (int dz = 0; dz < d; ++dz) {
            for (int dx = 0; dx < w; ++dx) {
                const size_t i = (size_t)(x0 + dx) + TILE * (z0 + dz);
                if (sbot[i] != INT16_MIN && (float)sbot[i] * PLATE_M > bottom + 1e-4f) {
                    through_air = true;
                    key[i] = sbot[i];
                }
            }
        }
        if (!through_air) {
            emit_box(x0, z0, w, d, t, INT16_MIN);
            return;
        }
        for (int dz = 0; dz < d; ++dz) {
            for (int dx = 0; dx < w; ++dx) {
                done[(size_t)(x0 + dx) + TILE * (z0 + dz)] = 0;
            }
        }
        greedy(x0, z0, w, d, [&](int ax, int az, int aw, int ad) {
            emit_box(ax, az, aw, ad, t, key[(size_t)ax + TILE * az]);
        });
    };

    stage_ms["tops"] = ms_since(ts);
    ts = Time::get_singleton()->get_ticks_usec();
    double tops_ms = (double)stage_ms["tops"];
    (void)tops_ms;
    // --- cave colliders -----------------------------------------------------
    //
    // The boxes above follow each column's TOP and reach a brick (or the
    // lowest neighbour) down. Under that -- a cave floor, the ground under an
    // overhang, a tunnel's walls -- there was no collider at all: land in a
    // cave and the pawn fell through bricks it could see (Docs/MineWorld.md
    // 13). So every solid plate cell under its column's top box that touches
    // OPEN air (the air the mesher draws faces against), or lies within a
    // brick under a floor of it, is collided, greedily merged: along x, then
    // z, then up. Floors come out a brick thick, so nothing falls through a
    // plate-thin box. A box may grow through any cell that is not open air
    // -- rock, or a sealed chamber nobody can reach -- so the rock round a
    // cave is a few large boxes rather than a shell of thin ones (the shell
    // alone was ~400 boxes a cave tile).
    //
    // Cheap where there are no caves: a column only looks at its cells when
    // it, or a neighbour, has open air under its top.
    // REGION BY REGION (Docs/HandoffEditCells.md step 1): each region's top
    // boxes, then its cave boxes, merged inside it only; `box_regions` says
    // where each region's boxes start. One region (the default) is the tile
    // as it always was.
    // Made on the bake crew beside the regions (5d): the colliders read the
    // sample and their own arrays only, and nothing but the output reads
    // them, so the regions' mesh does not wait for them.
    PackedInt32Array box_regions;
    int cave_boxes = 0;
    double colliders_ms = 0.0;
    const int coll_part = brick::bake_part();
    const int coll_R = coll_region();
    const int coll_n = (TILE / coll_R) * (TILE / coll_R);
    std::vector<PackedFloat32Array> coll_boxes((size_t)coll_n);
    std::vector<int> coll_caves((size_t)coll_n, 0);
    std::vector<double> coll_ms((size_t)coll_n + 1, 0.0);
    std::vector<uint8_t> col_open, coll_want;
    bool any_open = false;
    std::atomic<bool> coll_ready{ false };
    // What every collider region reads, then each region's own.
    auto colliders_first = [&]() {
        const uint64_t tc = Time::get_singleton()->get_ticks_usec();
        any_open = cave_open_columns(s, false, col_open);
        if (any_open) {
            coll_want.assign((size_t)TILE * s.ysize * TILE, 0);
        }
        if (coll_part == 1) {
            // An island piece's columns with no island: no top box (18).
            for (int lz = 0; lz < TILE; ++lz) {
                for (int lx = 0; lx < TILE; ++lx) {
                    if (s.tp[TileSample::idx(lx, lz)] < s.lo_owned()) {
                        done[(size_t)lx + TILE * lz] = 1;
                        cov[(size_t)lx + TILE * lz] = 0;
                    }
                }
            }
        }
        coll_ms[(size_t)coll_n] = ms_since(tc);
        coll_ready.store(true, std::memory_order_release);
    };
    auto collider_region = [&](int k) {
        while (!coll_ready.load(std::memory_order_acquire)) {
            std::this_thread::yield();
        }
        const uint64_t tc = Time::get_singleton()->get_ticks_usec();
        const int rx = (k % (TILE / coll_R)) * coll_R, rz = (k / (TILE / coll_R)) * coll_R;
        t_boxes = &coll_boxes[(size_t)k];
        greedy(rx, rz, coll_R, coll_R, top_rect);
        t_boxes = nullptr;
        if (any_open) {
            coll_caves[(size_t)k] = add_cave_boxes_rect(s, coll_boxes[(size_t)k], false, &cov, col_open, coll_want,
                    rx, rz, coll_R, coll_R);
        }
        coll_ms[(size_t)k] = ms_since(tc);
    };

    // --- THE BAKE BY REGION (Docs/HandoffEditCells.md 5a) ------------------
    //
    // The tile's faces, studs, scatter and overlay notes are made region by
    // region and joined in a fixed order: the full bake IS the regions joined,
    // so a tile whose kept regions are reused cannot differ from a fresh one.
    // With the regions on (set_mesh_region(16), the pattern library) they are
    // the library's squares -- even courses' 16 x 16 squares, odd courses'
    // shifted ones -- so no pattern brick crosses a region; off, one region
    // is the tile, as it always was.
    std::vector<RegionRect> regs;
    const bool regioned = tile_regions(regs);
    if (regioned) {
        band_regions(regs, cols);   // a tall tile's, by height
    }
    const bool tops_view = !pieces.empty();
    // Each sample column's behind cells, lowest and highest (the regions'
    // hashes read them).
    std::vector<int16_t> bcol_lo, bcol_hi;
    if (behind_baked) {
        if (behind_lo <= behind_hi) {
            bcol_lo.assign((size_t)SPAN * SPAN, INT16_MAX);
            bcol_hi.assign((size_t)SPAN * SPAN, INT16_MIN);
            for (int lz = -MARGIN; lz < TILE + MARGIN; ++lz) {
                for (int yp = behind_lo; yp <= behind_hi; ++yp) {
                    for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
                        const size_t ci = (size_t)TileSample::idx(lx, lz);
                        if (behind[(size_t)s.vidx(lx, yp, lz)] != 0) {
                            bcol_lo[ci] = (int16_t)std::min<int>(bcol_lo[ci], yp);
                            bcol_hi[ci] = (int16_t)std::max<int>(bcol_hi[ci], yp);
                        }
                    }
                }
            }
        } else {
            bcol_lo.assign((size_t)SPAN * SPAN, INT16_MAX);
            bcol_hi.assign((size_t)SPAN * SPAN, INT16_MIN);
        }
        t_bcol_lo = &bcol_lo;
        t_bcol_hi = &bcol_hi;
    }
    struct BcolReset { ~BcolReset() { t_bcol_lo = nullptr; t_bcol_hi = nullptr; } } bcol_reset;
    // The material byte mask_faces' quads carry is whatever the last piece
    // set (MeshBuf::material): the tile's, in every region.
    const uint8_t mat0 = pieces.empty() ? (uint8_t)0 : (uint8_t)pieces.back().mat;
    double ms_curves_pieces = 0.0, ms_faces = 0.0, ms_behind = 0.0, ms_studs = 0.0;
    double ms_faces_a = 0.0, ms_faces_b = 0.0, ms_behind_a = 0.0, ms_behind_b = 0.0;
    // Each region's stage times (regions bake side by side, 5d), summed after.
    struct BakeTimes {
        double curves_pieces = 0.0, faces = 0.0, behind = 0.0, studs = 0.0;
        double faces_a = 0.0, faces_b = 0.0, behind_a = 0.0, behind_b = 0.0, behind_mask = 0.0;
    };
    // A REGION IN THREE PARTS (Docs/HandoffEditCells.md 5i), each on any
    // thread: its surface pieces and faces; its behind faces; its things
    // (studs, scatter, the detail layer). One big region was most of a wall
    // shot's bake, the other threads waiting for it. Each part writes its
    // own arrays; whoever ends last joins them, in the order they were made
    // when one thread did them all: the bytes are the same.
    struct RegionParts {
        enum { FACES = 0, BEHIND = 1, THINGS = 2, PARTS = 3 };
        MeshBuf behind;
        PackedFloat32Array cave_studs;
        int cave_stud_count = 0;
        EdgeReads reads[PARTS];
        std::atomic<int> state{ 0 };   ///< 0 not asked yet, 1 the kept one holds, 2 to bake
        std::atomic<int> left{ PARTS };
    };
    constexpr int PART_FACES = RegionParts::FACES, PART_BEHIND = RegionParts::BEHIND;
    constexpr int PART_THINGS = RegionParts::THINGS, PARTS = RegionParts::PARTS;
    auto bake_part = [&](const RegionRect &R, RegionOut &o, RegionParts &rp, BakeTimes &bt, int part) {
        double &ms_curves_pieces = bt.curves_pieces, &ms_faces = bt.faces, &ms_behind = bt.behind;
        double &ms_studs = bt.studs, &ms_faces_a = bt.faces_a, &ms_faces_b = bt.faces_b;
        double &ms_behind_a = bt.behind_a, &ms_behind_b = bt.behind_b, &behind_mask_ms = bt.behind_mask;
        BrickMap unused_notes;   // t_bricks while notes are logged
        MeshBuf &m = part == PART_BEHIND ? rp.behind : o.main;
        PackedFloat32Array &studs = o.studs;
        PackedFloat32Array &tufts = o.tufts;
        PackedFloat32Array &pebbles = o.pebbles;
        PackedFloat32Array &bricks = o.bricks;
        DetailBufs &o_detail = o.detail;
        t_detail_gx0 = s.tx * TILE;
        t_detail_gz0 = s.tz * TILE;
        int &stud_count = o.stud_count;
        int &scatter_count = o.scatter_count;
        int &brick_count = o.brick_count;
        int &curve_cells = o.curve_cells;
        // The surface's things (curves, pieces, scatter, studs) are the even
        // regions' (or the whole tile's); odd regions are faces only.
        const bool surface_things = R.parity <= 0 && R.what != RegionRect::FACES;
        const bool has_faces = R.what != RegionRect::SURFACE;
        auto piece_in = [&](const Piece &p) {
            return surface_things && p.ox >= R.x0 && p.ox < R.x1 && p.oz >= R.z0 && p.oz < R.z1;
        };
        t_bricks = &unused_notes;
        t_note_log = &o.notes;
        t_rgn = R;
        t_edge_reads = &rp.reads[part];
        uint64_t tr = Time::get_singleton()->get_ticks_usec();
        if (part == PART_FACES) {
        if (surface_things) {
    if (g_smooth_terrain) {
        for (int lz = R.z0; lz < R.z1; ++lz) {
            for (int lx = R.x0; lx < R.x1; ++lx) {
                const int i = TileSample::idx(lx, lz);
                if (!s.smooth[i]) {
                    continue;
                }
                ++curve_cells;
                // A cell of a merged block: its block's first cell draws the
                // whole block, and no skirt is ever needed (its ring is all
                // curve). The rest draw nothing.
                int span = 1;
                if (K > 1 && coarse[(size_t)(lx / K) + KB * (lz / K)]) {
                    if (lx % K != 0 || lz % K != 0) {
                        continue;
                    }
                    span = K;
                }
                const float x0 = (float)lx * STUD_M, x1 = (float)(lx + span) * STUD_M;
                const float z0 = (float)lz * STUD_M, z1 = (float)(lz + span) * STUD_M;
                const float y00 = corner_y(lx, lz);
                const float y10 = corner_y(lx + span, lz);
                const float y11 = corner_y(lx + span, lz + span);
                const float y01 = corner_y(lx, lz + span);
                // UV2 ZERO says "no piece here" to the shader: no outline to
                // draw and no perimeter for the nozzle to walk, because a
                // curve is not a moulded part with edges.
                const Vector2 face(0.0f, 0.0f);
                m.material = (uint8_t)s.mat[i];
                // On "slopes" ground a curve is NOT studded: the shader paints
                // a stud on every studded cell past the geometry studs' range,
                // and across a curved hillside that drew the brick grid back
                // over it from a distance (18.7). Its few real studs are
                // instances.
                Color col = piece_colour(s, lx, lz, s.mat[i], !g_smooth_slopes);
                if (g_smooth_slopes) {
                    // ...and not tinted cell by cell. A brick gets its own
                    // shade of the filament so neighbouring pieces read as
                    // pieces; on a curve that shade per stud cell drew a
                    // mosaic of 1x1 squares over the hill. A slow drift of
                    // a few percent instead, so a slope is not one flat
                    // colour either.
                    const int painted = s.col[i];
                    const Color base = filament_colour(painted != 0xFF ? painted
                            : material_filament(s.mat[i]));
                    const float t = 1.0f + 0.05f * value_noise((float)(gx0 + lx) * 0.03f,
                            (float)(gz0 + lz) * 0.03f, g_field.seed + 911U);
                    col = Color(base.r * t, base.g * t, base.b * t, 0.0f);
                }
                const Vector3 v[4] = {
                    Vector3(x0, y00, z0), Vector3(x1, y10, z0),
                    Vector3(x1, y11, z1), Vector3(x0, y01, z1),
                };
                const Vector3 nrm[4] = {
                    corner_n(lx, lz), corner_n(lx + span, lz),
                    corner_n(lx + span, lz + span), corner_n(lx, lz + span),
                };
                const Vector2 uv[4] = {
                    Vector2(x0, z0), Vector2(x1, z0), Vector2(x1, z1), Vector2(x0, z1),
                };
                m.quad_soft(col, face, v, nrm, uv);
                if (span > 1) {
                    continue;
                }

                // The skirt. Wherever the neighbouring column's surface is
                // BELOW this cell's edge, a wall closes the difference --
                // the same rule the brick mesher follows, and the reason a
                // curve can sit next to a terrace without a hole between
                // them. Against a bricked neighbour the brick draws its own
                // face at the same plane facing the other way, which costs
                // one quad and never z-fights.
                struct Edge {
                    int dx, dz;
                    Vector3 n;
                    float ax, az, bx, bz;
                    float ya, yb;
                };
                const Edge edges[4] = {
                    { 0, -1, Vector3(0, 0, -1), x0, z0, x1, z0, y00, y10 },
                    { 0,  1, Vector3(0, 0,  1), x1, z1, x0, z1, y11, y01 },
                    { -1, 0, Vector3(-1, 0, 0), x0, z1, x0, z0, y01, y00 },
                    {  1, 0, Vector3(1, 0,  0), x1, z0, x1, z1, y10, y11 },
                };
                for (const Edge &e : edges) {
                    const int ni = TileSample::idx(lx + e.dx, lz + e.dz);
                    // NEVER against another curve. Two neighbouring curve
                    // cells SHARE their corner vertices, so their surfaces
                    // already meet exactly and there is nothing to close --
                    // and the skirt was being sized from the neighbour's
                    // COLUMN, `(tp + 1) * plate`, which is not where a curve
                    // is drawn at all. Where that came out above the
                    // neighbour's real surface the skirt stood up THROUGH
                    // it: two surfaces in the same place, which is the
                    // z-fighting along the curved ground.
                    //
                    // A curve only ever needs a wall against BRICK.
                    if (s.smooth[ni]) {
                        continue;
                    }
                    const float ny = (float)(s.tp[ni] + 1) * PLATE_M;
                    const float lo = std::min(e.ya, e.yb);
                    if (ny >= lo - 1e-5f) {
                        continue;   // nothing showing
                    }
                    const Vector2 wall(STUD_M, lo - ny);
                    m.raw_quad(e.n, col, wall,
                        Vector3(e.ax, ny, e.az), Vector3(e.bx, ny, e.bz),
                        Vector3(e.bx, e.yb, e.bz), Vector3(e.ax, e.ya, e.az),
                        Vector2(0, wall.y), Vector2(wall.x, wall.y),
                        Vector2(wall.x, 0), Vector2(0, 0));
                }
            }
        }
    }

    for (const Piece &p : pieces) {
        if (!piece_in(p)) {
            continue;
        }
        m.material = (uint8_t)p.mat;
        Color col = piece_colour(s, p.ox, p.oz, p.mat, p.studded != 0);
        if (p.bsx > 0) {
            // A brick across a tile edge (the bond's top course): ONE moulded
            // colour, tinted by the brick's corner, not each part's.
            const float k = piece_tint(g_field.seed, gx0 + p.brick_x(), gz0 + p.brick_z())
                    / piece_tint(g_field.seed, gx0 + p.ox, gz0 + p.oz);
            col = Color(col.r * k, col.g * k, col.b * k, col.a);
        }
        // One march a piece, at its middle. A 2x4 is 1.4 m long and the sun
        // does not change over that, so per piece is the right granularity:
        // per column would be eight times the cost for an edge nobody can
        // see, and per tile would put a hard line down the middle of a hill.
        if (!sun_reaches(gx0 + p.brick_x() + p.brick_sx() / 2, gz0 + p.brick_z() + p.brick_sz() / 2)) {
            col = Color(col.r * SUN_SHADE, col.g * SUN_SHADE, col.b * SUN_SHADE, col.a);
        }
        if (p.kind == PIECE_BRICK || p.kind == PIECE_TILE) {
            note_brick(gx0 + p.brick_x(), gz0 + p.brick_z(), p.brick_sx(), p.brick_sz(),
                    p.top - (PLATES_PER_CELL - 1), p.top + 1, p.mat, col,
                    p.overlay == 0 && p.studded != 0);
            // Its top as this tile draws it (the piece's part of the brick).
            note_face(gx0 + p.brick_x(), gz0 + p.brick_z(),
                    p.overlay != 0 ? p.top + 1 : p.top - (PLATES_PER_CELL - 1), 2,
                    gx0 + p.ox, gz0 + p.oz, gx0 + p.ox + p.sx, gz0 + p.oz + p.sz);
            if (p.overlay != 0) {
                // The tile or plate laid on it: its own one-plate brick.
                note_brick(gx0 + p.brick_x(), gz0 + p.brick_z(), p.brick_sx(), p.brick_sz(),
                        p.top + 1, p.top + 2, p.mat, col, p.studded != 0);
            }
        }
        const float top = (float)(p.top + 1) * PLATE_M;
        const float x0 = (float)p.ox * STUD_M, x1 = (float)(p.ox + p.sx) * STUD_M;
        const float z0 = (float)p.oz * STUD_M, z1 = (float)(p.oz + p.sz) * STUD_M;
        // UV2 is the PIECE's size, so the seam shader outlines a 2x4 as one
        // 2x4 -- not as a grid of eight 1x1s. That is the difference between
        // laid brick and a moulded baseplate, and the reason the mesher packs.
        const Vector2 face((float)p.sx * STUD_M, (float)p.sz * STUD_M);
        // ...and of a brick across a tile edge, the WHOLE brick's size, with
        // UV this part's place in it: each tile draws its part and the seam
        // shader still outlines one brick, with no line at the tile edge.
        const float bx0 = (float)p.brick_x() * STUD_M, bz0 = (float)p.brick_z() * STUD_M;
        const float bx1 = bx0 + (float)p.brick_sx() * STUD_M, bz1 = bz0 + (float)p.brick_sz() * STUD_M;
        const Vector2 bface(bx1 - bx0, bz1 - bz0);
        const Vector2 uv0(x0 - bx0, z0 - bz0);

        // WHAT OF A SIDE SHOWS (Docs/TerrainGen2.md 33): the stretches of side
        // `f` (face_index) with any air in front, plates lo to hi, as [a, b)
        // studs from the piece's low corner. A side was drawn whole if any of
        // it showed; the part inside the next brick read no light there, and
        // that black ran out over the part you see (dark smudges in the
        // corners of every step).
        auto shown = [&](int f, int lo, int hi, auto &&draw) {
            const bool along_z = f < 2;
            const int len = along_z ? p.sz : p.sx;
            auto open = [&](int k) {
                const int nx = along_z ? (f == 0 ? p.ox + p.sx : p.ox - 1) : p.ox + k;
                const int nz = along_z ? p.oz + k : (f == 4 ? p.oz + p.sz : p.oz - 1);
                const int i = TileSample::idx(nx, nz);
                if (s.smooth[i] || s.ramp[i] != 255 || (!s.sl_r.empty() && s.sl_r[i] != 255)) {
                    return true;   // not a whole brick there: no saying what it hides
                }
                for (int yp = lo; yp <= hi; ++yp) {
                    if (!s.in_y(yp) || !s.solid(nx, yp, nz)) {
                        return true;
                    }
                }
                return false;
            };
            for (int a = 0; a < len;) {
                if (!open(a)) {
                    ++a;
                    continue;
                }
                int b = a + 1;
                while (b < len && open(b)) {
                    ++b;
                }
                draw(a, b);
                a = b;
            }
        };
        if (p.kind == PIECE_SLOPE) {
            emit_slope(m, s, p, col);
        } else if (p.kind == PIECE_RAMP) {
            const float lo = top - BRICK_M;
            float y00 = top, y10 = top, y11 = top, y01 = top;
            switch (p.ramp) {
                case 0: y00 = lo; y01 = lo; break;
                case 1: y10 = lo; y11 = lo; break;
                case 2: y00 = lo; y10 = lo; break;
                default: y01 = lo; y11 = lo; break;
            }
            const Vector3 a(x0, y00, z0), b(x1, y10, z0);
            const Vector3 c(x1, y11, z1), d(x0, y01, z1);
            Vector3 n = (c - a).cross(d - b).normalized();
            if (n.y < 0.0f) {
                n = -n;
            }
            // SQUARE all round: no neighbour bevels back against a tilted
            // top, so a chamfer here was a slit with nothing behind it.
            m.quad(n, col, face, a, b, c, d,
                Vector2(0, 0), Vector2(face.x, 0), face, Vector2(0, face.y), 0, 0xF);
        } else if (p.overlay != 0) {
            // The overlay's top, one plate up. The brick's own top is NOT
            // emitted: it is covered exactly, so it is culled.
            const float oy = top + OVERLAY_M;
            // The overlay's top and lips: its one-plate brick's box.
            const bool boxed = p.kind == PIECE_BRICK || p.kind == PIECE_TILE;
            if (boxed) {
                m.facet = BOXED_FACE;
                // Its top and four lips, as the faces this tile draws of it.
                const int bx = gx0 + p.brick_x(), bz = gz0 + p.brick_z();
                const int ax0 = gx0 + p.ox, ax1 = gx0 + p.ox + p.sx;
                const int az0 = gz0 + p.oz, az1 = gz0 + p.oz + p.sz;
                const int lp = p.top + 1;
                note_face(bx, bz, lp, 2, ax0, az0, ax1, az1);
                (void)ax1;
                (void)az1;
                for (const int f : { 1, 0 }) {
                    shown(f, lp, lp, [&](int a, int b) { note_face(bx, bz, lp, f, az0 + a, lp, az0 + b, lp + 1); });
                }
                for (const int f : { 5, 4 }) {
                    shown(f, lp, lp, [&](int a, int b) { note_face(bx, bz, lp, f, ax0 + a, lp, ax0 + b, lp + 1); });
                }
            }
            // The top's bevel runs down onto the overlay's OWN lip walls
            // (always drawn), so it needs nobody else; the lips are square.
            m.quad(Vector3(0, 1, 0), col, bface,
                Vector3(x0, oy, z0), Vector3(x1, oy, z0),
                Vector3(x1, oy, z1), Vector3(x0, oy, z1),
                uv0, uv0 + Vector2(face.x, 0), uv0 + face, uv0 + Vector2(0, face.y));
            const uint8_t LIP_SQ = 0xF;
            // V runs UP the lip, as up every other side: the shader finds a
            // face's brick from UV (terrain.gdshader overlay_holes).
            // The lip: one-plate walls round the overlay, drawn against a
            // neighbour at the same brick height (a plate lower unless it
            // carries an overlay too), not inside a higher one.
            const float lb = top;
            const int lp1 = p.top + 1;
            const Vector2 lip(face.x, OVERLAY_M);
            const Vector2 lip_z(face.y, OVERLAY_M);
            auto wall = [&](const Vector3 &n, const Vector2 &f, float xa, float za, float xb, float zb, float u) {
                const float l = std::fabs(xb - xa) + std::fabs(zb - za);
                m.quad(n, col, f, Vector3(xa, lb, za), Vector3(xb, lb, zb), Vector3(xb, oy, zb), Vector3(xa, oy, za),
                    Vector2(u, 0), Vector2(u + l, 0), Vector2(u + l, OVERLAY_M), Vector2(u, OVERLAY_M), 0, LIP_SQ);
            };
            shown(5, lp1, lp1, [&](int a, int b) {
                wall(Vector3(0, 0, -1), lip, x0 + a * STUD_M, z0, x0 + b * STUD_M, z0, a * STUD_M);
            });
            shown(4, lp1, lp1, [&](int a, int b) {
                wall(Vector3(0, 0, 1), lip, x0 + b * STUD_M, z1, x0 + a * STUD_M, z1, (p.sx - b) * STUD_M);
            });
            shown(1, lp1, lp1, [&](int a, int b) {
                wall(Vector3(-1, 0, 0), lip_z, x0, z0 + b * STUD_M, x0, z0 + a * STUD_M, (p.sz - b) * STUD_M);
            });
            shown(0, lp1, lp1, [&](int a, int b) {
                wall(Vector3(1, 0, 0), lip_z, x1, z0 + a * STUD_M, x1, z0 + b * STUD_M, a * STUD_M);
            });
            if (boxed) {
                m.facet = 0;
            }
        } else {
            // A side is convex where the ground DROPS AWAY, because that is
            // where a wall face exists for the chamfer to meet. Level with a
            // neighbour, or under one, it is coplanar or concave, and there
            // the two half-facets close the groove between them.
            uint8_t convex = 0;
            uint8_t square = 0;
            bool lo_zm = false, lo_zp = false, lo_xm = false, lo_xp = false;
            bool hi_zm = false, hi_zp = false, hi_xm = false, hi_xp = false;
            // A LEVEL neighbour closes the groove only if it bevels back: a
            // plain brick or tile in this tile with no overlay. Anything else
            // -- an overlay's lip, a slope, a ramp, curved ground, a column
            // in the next tile whose pieces this tile cannot see -- leaves our
            // half-groove a slit down to nothing, which is the see-through-
            // the-world gap. Such an edge is SQUARE: the user's rule, "only
            // chamfer where the brick beside it chamfers too".
            auto partner = [&](int nlx, int nlz) -> bool {
                if (nlx < 0 || nlz < 0 || nlx >= TILE || nlz >= TILE) {
                    return false;
                }
                const int i = TileSample::idx(nlx, nlz);
                if (s.smooth[i] || s.ramp[i] != 255 || (!s.sl_r.empty() && s.sl_r[i] != 255)) {
                    return false;
                }
                const int32_t o = owner[(size_t)nlx + TILE * nlz];
                if (o < 0) {
                    return false;
                }
                const Piece &q = pieces[(size_t)o];
                return q.kind != PIECE_SLOPE && q.kind != PIECE_RAMP && q.overlay == 0;
            };
            bool lv_zm = false, lv_zp = false, lv_xm = false, lv_xp = false;
            // Any column along the edge level with this one (partner or not).
            bool eq_zm = false, eq_zp = false, eq_xm = false, eq_xp = false;
            for (int dx2 = 0; dx2 < p.sx; ++dx2) {
                const int16_t a2 = s.tp[TileSample::idx(p.ox + dx2, p.oz - 1)];
                const int16_t b2 = s.tp[TileSample::idx(p.ox + dx2, p.oz + p.sz)];
                if (a2 < p.top) lo_zm = true;
                if (b2 < p.top) lo_zp = true;
                if (a2 > p.top) hi_zm = true;
                if (b2 > p.top) hi_zp = true;
                if (a2 == p.top && !partner(p.ox + dx2, p.oz - 1)) lv_zm = true;
                if (b2 == p.top && !partner(p.ox + dx2, p.oz + p.sz)) lv_zp = true;
                if (a2 == p.top) eq_zm = true;
                if (b2 == p.top) eq_zp = true;
            }
            for (int dz2 = 0; dz2 < p.sz; ++dz2) {
                const int16_t a2 = s.tp[TileSample::idx(p.ox - 1, p.oz + dz2)];
                const int16_t b2 = s.tp[TileSample::idx(p.ox + p.sx, p.oz + dz2)];
                if (a2 < p.top) lo_xm = true;
                if (b2 < p.top) lo_xp = true;
                if (a2 > p.top) hi_xm = true;
                if (b2 > p.top) hi_xp = true;
                if (a2 == p.top && !partner(p.ox - 1, p.oz + dz2)) lv_xm = true;
                if (b2 == p.top && !partner(p.ox + p.sx, p.oz + dz2)) lv_xp = true;
                if (a2 == p.top) eq_xm = true;
                if (b2 == p.top) eq_xp = true;
            }
            if (lv_zm) square |= 1u;
            if (lv_xp) square |= 2u;
            if (lv_zp) square |= 4u;
            if (lv_xm) square |= 8u;
            // A HIGHER neighbour is an inside corner: a wall standing on this
            // floor. Bevelling there cut a slot along the foot of every wall.
            if (hi_zm) square |= 1u;
            if (hi_xp) square |= 2u;
            if (hi_zp) square |= 4u;
            if (hi_xm) square |= 8u;
            // Corners are (x0,z0) (x1,z0) (x1,z1) (x0,z1), so edge 0 faces
            // -Z, edge 1 faces +X, edge 2 faces +Z, edge 3 faces -X.
            if (lo_zm) convex |= 1u;
            if (lo_xp) convex |= 2u;
            if (lo_zp) convex |= 4u;
            if (lo_xm) convex |= 8u;
            {
                // TOP EDGES ONLY.
                //
                // Every artefact in six rounds came from a facet having to
                // agree with one drawn by somebody else -- the greedy mask,
                // a neighbouring piece, or unmeshed space. The four top edges
                // of a piece meet the piece's OWN side faces, which it now
                // draws itself (section 17.23), so there is no second party.
                //
                // The top is emitted coplanar on all four edges, which is the
                // half-facet case: level neighbours meet in the groove
                // between them, and at a drop the strip runs down onto this
                // piece's own side face. The sides themselves are SQUARE --
                // no bevel, nothing to negotiate.
                //
                // On a floor seen at a grazing angle the top edge is the only
                // one that reads, which is where this started.
                //
                // Its top and sides (below): its brick's box.
                const bool boxed = p.kind == PIECE_BRICK || p.kind == PIECE_TILE;
                if (boxed) {
                    m.facet = BOXED_FACE;
                }
                m.quad(Vector3(0, 1, 0), col, bface,
                    Vector3(x0, top, z0), Vector3(x1, top, z0),
                    Vector3(x1, top, z1), Vector3(x0, top, z1),
                    uv0, uv0 + Vector2(face.x, 0), uv0 + face, uv0 + Vector2(0, face.y));
                if (boxed) {
                    m.facet = 0;
                }
                // ...and its own sides, so a brick's side seam is the same
                // brick as its top. Only where the ground drops away; level
                // with a neighbour the face is interior. SQUARE: the top's
                // strip already runs down onto them.
                const float yb = top - BRICK_M;
                // One side, from corner ka to corner kb (wound as before).
                // `u0`: where along the BRICK's side this side starts, and
                // `blen` that side's length (a part of a brick across a tile
                // edge outlines as the whole brick).
                const auto side = [&](const Vector3 &n, int ka, int kb, float xa, float za,
                        float xb, float zb, float yt, float u0, float blen) {
                    const Vector3 dir = Vector3(xb - xa, 0.0f, zb - za).normalized();
                    const float len = std::fabs(xb - xa) + std::fabs(zb - za);
                    (void)ka;
                    (void)kb;
                    const float sa = 0.0f, sb = 0.0f;
                    const Vector3 pa = Vector3(xa, 0.0f, za) + dir * sa;
                    const Vector3 pb = Vector3(xb, 0.0f, zb) - dir * sb;
                    const Vector2 f(blen, BRICK_M);
                    const auto at = [](const Vector3 &q, float y) { return Vector3(q.x, y, q.z); };
                    // One brick tall, on the piece's brick: its box covers it.
                    if (boxed) {
                        m.facet = BOXED_FACE;
                        // What of the brick's side this draws (note_face's axes).
                        const int sxa = gx0 + (int)std::lround(xa / STUD_M), sxb = gx0 + (int)std::lround(xb / STUD_M);
                        const int sza = gz0 + (int)std::lround(za / STUD_M), szb = gz0 + (int)std::lround(zb / STUD_M);
                        const int f = face_index((int)n.x, 0, (int)n.z);
                        const int pb0 = p.top - (PLATES_PER_CELL - 1);
                        if (n.x != 0.0f) {
                            note_face(gx0 + p.brick_x(), gz0 + p.brick_z(), pb0, f, std::min(sza, szb),
                                    pb0, std::max(sza, szb), p.top + 1);
                        } else {
                            note_face(gx0 + p.brick_x(), gz0 + p.brick_z(), pb0, f, std::min(sxa, sxb),
                                    pb0, std::max(sxa, sxb), p.top + 1);
                        }
                    }
                    m.quad(n, col, f, at(pa, yb), at(pb, yb), at(pb, yt), at(pa, yt),
                        Vector2(u0 + sa, 0), Vector2(u0 + len - sb, 0), Vector2(u0 + len - sb, f.y),
                        Vector2(u0 + sa, f.y), 0, 0xF);
                    if (boxed) {
                        m.facet = 0;
                    }
                };
                const int plo = p.top - (PLATES_PER_CELL - 1);
                if (lo_xm) {
                    shown(1, plo, p.top, [&](int a, int b) {
                        const float za = z0 + b * STUD_M;
                        side(Vector3(-1, 0, 0), 3, 0, x0, za, x0, z0 + a * STUD_M, top, bz1 - za, bface.y);
                    });
                }
                if (lo_xp) {
                    shown(0, plo, p.top, [&](int a, int b) {
                        const float za = z0 + a * STUD_M;
                        side(Vector3(1, 0, 0), 1, 2, x1, za, x1, z0 + b * STUD_M, top, za - bz0, bface.y);
                    });
                }
                if (lo_zm) {
                    shown(5, plo, p.top, [&](int a, int b) {
                        const float xa = x0 + a * STUD_M;
                        side(Vector3(0, 0, -1), 0, 1, xa, z0, x0 + b * STUD_M, z0, top, xa - bx0, bface.x);
                    });
                }
                if (lo_zp) {
                    shown(4, plo, p.top, [&](int a, int b) {
                        const float xa = x0 + b * STUD_M;
                        side(Vector3(0, 0, 1), 2, 3, xa, z1, x0 + a * STUD_M, z1, top, bx1 - xa, bface.x);
                    });
                }
            }
        }
    }

        }
        ms_curves_pieces += ms_since(tr);
        tr = Time::get_singleton()->get_ticks_usec();
        if (regioned) {
            m.material = mat0;
        }
        t_mf_a = t_mf_b = 0.0;
        if (has_faces) {
            mask_faces(m, s, owner, pieces, g_field.seed, rp.cave_studs, rp.cave_stud_count);
        }
        ms_faces += ms_since(tr);
        ms_faces_a += t_mf_a;
        ms_faces_b += t_mf_b;
        }
        if (part == PART_BEHIND && has_faces && behind_baked && behind_lo <= behind_hi) {
            m.material = mat0;
            t_mf_a = t_mf_b = 0.0;
            behind_mask(m, s, tops_view, behind, behind_lo, behind_hi);
            behind_mask_ms += t_behind_mask_ms;
            ms_behind_a += t_mf_a;
            ms_behind_b += t_mf_b;
            ms_behind += ms_since(tr);
        }
        t_behind = nullptr;
        if (part == PART_THINGS && surface_things) {
    std::vector<uint8_t> blocked((size_t)TILE * TILE, 0);

    // BRICKS POKING OUT OF CURVED GROUND (Terrain.md 18.7). Curved ground has
    // no pieces, so a hillside of it is plastic with no bricks in it at all;
    // a few laid bricks half in the slope say what the world is made of, the
    // way LEGO games dress smooth ground. Each is its OWN instance on the
    // stud grid -- not cells of the ground -- which is also what a patch on a
    // planet has to be (Planets.md 9.4).
    //
    // Level, its top a plate over the highest ground under it, and as deep
    // as it must be to reach the lowest: buried uphill, standing proud
    // downhill, never floating. Studs on top, from the stud buffer; one in
    // four gets a 2x2 stacked on it. No collision, like scatter.
    if (g_smooth_terrain && g_curve_bricks > 0.0f) {
        auto all_curve = [&](int lx, int lz, int w, int d) {
            if (lx + w > R.x1 || lz + d > R.z1) {
                return false;   // a region's things stay in it (5a)
            }
            for (int dz = 0; dz < d; ++dz) {
                for (int dx = 0; dx < w; ++dx) {
                    if (blocked[(size_t)(lx + dx) + TILE * (lz + dz)]
                            || !s.smooth[TileSample::idx(lx + dx, lz + dz)]) {
                        return false;
                    }
                }
            }
            return true;
        };
        auto lay = [&](int lx, int lz, int w, int d, float top, float bottom, const Color &c) {
            push_box_instance(bricks, ((float)lx + (float)w * 0.5f) * STUD_M,
                    (top + bottom) * 0.5f, ((float)lz + (float)d * 0.5f) * STUD_M, c,
                    (float)w, (top - bottom) / BRICK_M, (float)d);
            for (int dz = 0; dz < d; ++dz) {
                for (int dx = 0; dx < w; ++dx) {
                    push_stud(studs, ((float)(lx + dx) + 0.5f) * STUD_M, top,
                            ((float)(lz + dz) + 0.5f) * STUD_M, c);
                    ++stud_count;
                }
            }
            ++brick_count;
        };
        for (int lz = R.z0; lz < R.z1; ++lz) {
            for (int lx = R.x0; lx < R.x1; ++lx) {
                const int i = TileSample::idx(lx, lz);
                if (!s.smooth[i] || s.mat[i] == MAT_ROAD || material_is_farmland(s.mat[i])) {
                    continue;
                }
                const int gx = gx0 + lx;
                const int gz = gz0 + lz;
                if (hashf(gx, gz, 0xB51C) >= g_curve_bricks) {
                    continue;
                }
                const float r = hashf(gx, gz, 0xB52D);
                int w = 2, d = r < 0.4f ? 2 : 4;
                if (hashf(gx, gz, 0xB53E) < 0.5f) {
                    std::swap(w, d);
                }
                if (!all_curve(lx, lz, w, d)) {
                    if (!all_curve(lx, lz, 2, 2)) {
                        continue;
                    }
                    w = d = 2;
                }
                // The drawn ground at the brick's corners and middle.
                float hi = -1e9f, lo = 1e9f;
                for (int cz = lz; cz <= lz + d; ++cz) {
                    for (int cx = lx; cx <= lx + w; ++cx) {
                        const float y = corner_y(cx, cz);
                        hi = std::max(hi, y);
                        lo = std::min(lo, y);
                    }
                }
                const float top = hi + PLATE_M;
                const float bottom = std::min(top - BRICK_M, lo - PLATE_M);
                Color c = piece_colour(s, lx, lz, s.mat[i], true);
                c.a = 1.0f;
                lay(lx, lz, w, d, top, bottom, c);
                if (hashf(gx, gz, 0xB54F) < 0.25f) {
                    lay(lx + (w - 2) / 2, lz + (d - 2) / 2, 2, 2, top + BRICK_M, top, c);
                }
                for (int dz = 0; dz < d; ++dz) {
                    for (int dx = 0; dx < w; ++dx) {
                        blocked[(size_t)(lx + dx) + TILE * (lz + dz)] = 1;
                    }
                }
            }
        }
    }

    // THE DETAIL LAYER ON THE SURFACE (Docs/TerrainRegions.md 14). A brick-
    // or tile-topped cell whose neighbour is exactly one course higher gets a
    // slope in front of that step: back against it, top flush with the upper
    // ground, falling away 1 stud (steep) or 2 (gentle, or curved). Where two
    // steps meet round a cell, an inside corner; where a step's end turns
    // (two slopes meeting at a corner of the upper ground), an outside
    // corner. Chosen in runs of 4 studs along a step (step_choice). On the
    // ground AS GENERATED only (top as generated, no placed brick): digging
    // and building never grow pieces. A cell takes one piece; rocks and tufts
    // keep off it. Its studs stay: every piece is higher than a stud over its
    // cells (0.086 m at the least against 0.074), so they are hidden while
    // it is drawn and there when it has faded. Then smooth tiles on flat
    // studded tops, and the caves' pieces under overhangs. Visual only.
    std::vector<int32_t> detail_cells;
    if (g_edge_slopes && !g_smooth_terrain) {
        const int DX[4] = { -1, 1, 0, 0 };
        const int DZ[4] = { 0, 0, -1, 1 };
        const Vector3 UPV(0.0f, 1.0f, 0.0f);
        auto in_r = [&](int lx, int lz) { return lx >= R.x0 && lz >= R.z0 && lx < R.x1 && lz < R.z1; };
        auto as_made = [&](int lx, int lz) {
            const int i = TileSample::idx(lx, lz);
            int a, b, c, d;
            return s.tp[i] == s.gtp[i]
                    && !placed_at(gx0 + lx, floor_div(s.tp[i], PLATES_PER_CELL), gz0 + lz, a, b, c, d);
        };
        const GenParams &sgp = gen_params();
        const bool spans = biomes_on() && sgp.design != nullptr && sgp.design->span_near_rect(gx0, gz0, gx0 + TILE, gz0 + TILE);
        auto lower_ok = [&](int lx, int lz, int tp) {
            if (!in_r(lx, lz) || blocked[(size_t)lx + TILE * lz]
                    || (spans && BrickTerrain::bridge_at(gx0 + lx, gz0 + lz))) {   // a bridge's deck is laid even
                return false;
            }
            const int i = TileSample::idx(lx, lz);
            if (s.tp[i] != tp || s.smooth[i] || s.ramp[i] != 255
                    || s.mat[i] == MAT_ROAD || material_is_farmland(s.mat[i])) {
                return false;
            }
            const int32_t ow = owner[(size_t)lx + TILE * lz];
            if (ow < 0 || pieces[(size_t)ow].overlay != 0
                    || (pieces[(size_t)ow].kind != PIECE_BRICK && pieces[(size_t)ow].kind != PIECE_TILE)) {
                return false;
            }
            return as_made(lx, lz);
        };
        auto wall_ok = [&](int wx, int wz, int tp) {
            const int j = TileSample::idx(wx, wz);
            return s.tp[j] == tp + PLATES_PER_CELL && !s.smooth[j] && s.ramp[j] == 255
                    && s.mat[j] != MAT_ROAD && as_made(wx, wz);
        };
        auto take = [&](int lx, int lz) {
            blocked[(size_t)lx + TILE * lz] = 1;
            detail_cells.push_back(lx + TILE * lz);
        };
        auto colour_of = [&](int lx, int lz) {
            const int i = TileSample::idx(lx, lz);
            Color c = piece_colour(s, lx, lz, s.mat[i], true);
            c.a = 1.0f;
            return c;
        };
        auto base_y = [&](int tp) { return (float)(tp + 1) * PLATE_M; };
        auto choice = [&](int lx, int lz, int r) {
            const int wx = lx + DX[r], wz = lz + DZ[r];
            return step_choice(r, DX[r] != 0 ? gx0 + wx : gz0 + wz, DX[r] != 0 ? gz0 + lz : gx0 + lx);
        };
        // A corner piece's frame: X and Z away from its walls (sx, sz), the
        // origin at the cell's corner where they meet; a corner is the same
        // turned over its diagonal, so X and Z swap to keep it a turn.
        auto corner = [&](DetailKind k, int lx, int lz, int sx, int sz, int tp, const Color &col) {
            Vector3 X((float)sx, 0.0f, 0.0f), Z(0.0f, 0.0f, (float)sz);
            if (sx * sz < 0) {
                std::swap(X, Z);
            }
            const Vector3 o(((float)lx + (sx > 0 ? 0.0f : 1.0f)) * STUD_M, base_y(tp),
                    ((float)lz + (sz > 0 ? 0.0f : 1.0f)) * STUD_M);
            push_detail_k(o_detail, k, X, UPV, Z, o, col);
        };
        // What each cell took: -1 none, else kind * 4 + direction.
        std::vector<int16_t> rec((size_t)TILE * TILE, -1);
        // A straight steep slope at (lx, lz) facing r, taken.
        auto steep = [&](int lx, int lz, int r, int tp) {
            take(lx, lz);
            rec[(size_t)lx + TILE * lz] = (int16_t)(DK_SLOPE1 * 4 + r);
            const Vector3 Z((float)-DX[r], 0.0f, (float)-DZ[r]);
            const Vector3 o(((float)lx + 0.5f + 0.5f * DX[r]) * STUD_M, base_y(tp),
                    ((float)lz + 0.5f + 0.5f * DZ[r]) * STUD_M);
            push_detail_k(o_detail, DK_SLOPE1, UPV.cross(Z), UPV, Z, o, colour_of(lx + DX[r], lz + DZ[r]));
        };
        // RAMPS (g_ramps, TerrainRegions.md 14.13) in place of the slopes
        // below. Everything is a function of the ground's height round the
        // cell, so regions and tiles agree across their edges: a region lays
        // the ramps that START in it, whole, and only keeps rocks and tufts
        // off the ones that reach into it. Two ramps may fill the same cell
        // (an inside corner, a gully): each stands on the same level, so
        // together they are the mitred corner.
        if (g_ramps) {
            constexpr int FAR = 4, PAD = 12;   // the deepest ramp; the furthest cell read
            const int gw = R.x1 - R.x0 + 2 * PAD, gd = R.z1 - R.z0 + 2 * PAD;
            std::vector<int> top((size_t)gw * gd, INT_MAX);
            // The column's top as generated, or INT_MIN (dug, built on).
            auto H = [&](int lx, int lz) -> int {
                int &t = top[(size_t)(lx - R.x0 + PAD) + (size_t)gw * (lz - R.z0 + PAD)];
                if (t == INT_MAX) {
                    if (lx >= -MARGIN && lz >= -MARGIN && lx < TILE + MARGIN && lz < TILE + MARGIN) {
                        t = as_made(lx, lz) ? (int)s.tp[TileSample::idx(lx, lz)] : INT_MIN;
                    } else {
                        t = ground_plate(gx0 + lx, gz0 + lz);
                    }
                }
                return t;
            };
            const int MOST[4] = { 0, FAR, 2, 1 };   // the deepest ramp by courses
            auto rise_at = [&](int lx, int lz, int r) -> int {
                const int h = H(lx, lz), w = H(lx + DX[r], lz + DZ[r]);
                if (h == INT_MIN || w == INT_MIN || w <= h || (w - h) % PLATES_PER_CELL != 0) {
                    return 0;
                }
                const int c = (w - h) / PLATES_PER_CELL;
                return c <= 3 ? c : 0;
            };
            // The ramp for the level ground in front of the step: all of it
            // but its outer row, which stays flat and keeps its studs, as a
            // slope brick's does. One stud of ground is all ramp: the step's
            // side would show otherwise.
            auto tread = [&](int lx, int lz, int r, int c) -> int {
                const int h = H(lx, lz);
                int n = 1;
                while (n <= MOST[c] + 1 && H(lx - DX[r] * n, lz - DZ[r] * n) == h) {
                    ++n;
                }
                // Longer than any ramp: the hill's foot, not a tread of it.
                // A short ramp there, and the flat ground's studs.
                return n > MOST[c] + 1 ? std::min(MOST[c], 2) : std::max(1, n - 1);
            };
            // The least of the step's treads 2 cells either way along it, so
            // a ramp's front does not jump in and out a stud at a time.
            auto depth_at = [&](int lx, int lz, int r, int c) -> int {
                const int h = H(lx, lz), ax = DZ[r] != 0 ? 1 : 0, az = 1 - ax;
                int n = tread(lx, lz, r, c);
                for (int way = -1; way <= 1; way += 2) {
                    for (int k = 1; k <= 2; ++k) {
                        const int qx = lx + ax * way * k, qz = lz + az * way * k;
                        if (H(qx, qz) != h || rise_at(qx, qz, r) != c) {
                            break;
                        }
                        n = std::min(n, tread(qx, qz, r, c));
                    }
                }
                return n;
            };
            // STEEP GROUND has no outer row to keep (a stud of ground a
            // course): there about one course in three is left a plain step,
            // studs and all. Which one shifts from place to place, so the
            // steps run along the hill a way and stop, not round it as
            // stripes. One-course ramps a stud deep only.
            auto bare = [&](int lx, int lz, int c, int n) -> bool {
                if (c != 1 || n != 1) {
                    return false;
                }
                const float v = value_noise((gx0 + lx) / 14.0f, (gz0 + lz) / 14.0f, 0x52414d50u);
                const int k = floor_div(H(lx, lz), PLATES_PER_CELL) + (int)((v + 1.0f) * 3.0f);
                return k == 3 * floor_div(k, 3);
            };
            auto shape_of = [](int depth, int c) -> int {
                for (int k = 0; k < 7; ++k) {
                    if (RAMP_SHAPES[k][0] == depth && RAMP_SHAPES[k][1] == c) {
                        return k;
                    }
                }
                return 0;
            };
            // The ground a ramp may start on, where this tile has it.
            auto starts_ok = [&](int lx, int lz) {
                const int i = TileSample::idx(lx, lz);
                return !(s.smooth[i] || s.ramp[i] != 255 || s.mat[i] == MAT_ROAD || material_is_farmland(s.mat[i])
                        || (spans && BrickTerrain::bridge_at(gx0 + lx, gz0 + lz)));
            };
            // Nothing else stands under a ramp, studs neither (not take(): a
            // slope keeps the studs under it for when it breaks; a ramp does
            // not break, and a stud shows through the front of a deep one).
            auto keep_off = [&](int lx, int lz) {
                if (in_r(lx, lz)) {
                    blocked[(size_t)lx + TILE * lz] = 1;
                }
            };
            for (int lz = R.z0 - FAR; lz < R.z1 + FAR; ++lz) {
                for (int lx = R.x0 - FAR; lx < R.x1 + FAR; ++lx) {
                    const int tp = H(lx, lz);
                    const bool mine = in_r(lx, lz);
                    if (tp == INT_MIN || (mine && !starts_ok(lx, lz))) {
                        continue;
                    }
                    for (int r = 0; r < 4; ++r) {
                        const int c = rise_at(lx, lz, r);
                        if (c == 0) {
                            continue;
                        }
                        const int n = depth_at(lx, lz, r, c);
                        if (bare(lx, lz, c, n)) {
                            continue;
                        }
                        for (int q = 0; q < n; ++q) {
                            keep_off(lx - DX[r] * q, lz - DZ[r] * q);
                        }
                        if (mine) {
                            const Vector3 Z((float)-DX[r], 0.0f, (float)-DZ[r]);
                            const Vector3 o(((float)lx + 0.5f + 0.5f * DX[r]) * STUD_M, base_y(tp),
                                    ((float)lz + 0.5f + 0.5f * DZ[r]) * STUD_M);
                            push_detail_k(o_detail, DK_RAMP + shape_of(n, c), UPV.cross(Z), UPV, Z, o,
                                    colour_of(lx + DX[r], lz + DZ[r]));
                        }
                    }
                    // An outside corner: the upper ground's corner diagonal
                    // from here, the two cells between level with this one.
                    for (int sx = -1; sx <= 1; sx += 2) {
                        for (int sz = -1; sz <= 1; sz += 2) {
                            if (H(lx + sx, lz) != tp || H(lx, lz + sz) != tp) {
                                continue;
                            }
                            const int rz = sz < 0 ? 2 : 3, rx = sx < 0 ? 0 : 1;
                            const int c = rise_at(lx + sx, lz, rz);
                            if (c == 0) {
                                continue;
                            }
                            int n = std::min(depth_at(lx + sx, lz, rz, c), depth_at(lx, lz + sz, rx, c));
                            for (int k = 1; k < n; ++k) {
                                bool level = true;
                                for (int j = 0; j <= k && level; ++j) {
                                    level = H(lx - sx * k, lz - sz * j) == tp && H(lx - sx * j, lz - sz * k) == tp;
                                }
                                if (!level) {
                                    n = k;
                                }
                            }
                            if (bare(lx, lz, c, n)) {
                                continue;
                            }
                            for (int j = 0; j < n; ++j) {
                                for (int k = 0; k < n; ++k) {
                                    keep_off(lx - sx * j, lz - sz * k);
                                }
                            }
                            if (mine) {
                                corner((DetailKind)(DK_RAMP_OUT + shape_of(n, c)), lx, lz, -sx, -sz, tp,
                                        colour_of(lx + sx, lz + sz));
                            }
                        }
                    }
                }
            }
        }
        // OUTSIDE CORNERS first: a cell diagonal from a corner of the upper
        // ground (one course up), the two cells between level with it and
        // each in front of that corner. If either side's run has pieces, the
        // corner takes the outside corner and both sides a steep slope (as an
        // inside corner takes either run's), so the turn is whole.
        for (int lz = R.z0; lz < R.z1 && !g_ramps && g_world_slopes; ++lz) {
            for (int lx = R.x0; lx < R.x1; ++lx) {
                const int tp = s.tp[TileSample::idx(lx, lz)];
                if (!lower_ok(lx, lz, tp)) {
                    continue;
                }
                bool done = false;
                for (int sx = -1; sx <= 1 && !done; sx += 2) {
                    for (int sz = -1; sz <= 1 && !done; sz += 2) {
                        const int rz = sz < 0 ? 2 : 3, rx = sx < 0 ? 0 : 1;
                        const int ax = lx + sx, bz = lz + sz;
                        if (!wall_ok(ax, bz, tp) || !lower_ok(ax, lz, tp) || !lower_ok(lx, bz, tp)
                                || wall_ok(lx + DX[rz], lz + DZ[rz], tp) || wall_ok(lx + DX[rx], lz + DZ[rx], tp)) {
                            continue;
                        }
                        if (choice(ax, lz, rz) == 0 && choice(lx, bz, rx) == 0) {
                            continue;
                        }
                        corner(DK_CORNER_OUT, lx, lz, -sx, -sz, tp, colour_of(ax, bz));
                        take(lx, lz);
                        rec[(size_t)lx + TILE * lz] = (int16_t)(DK_CORNER_OUT * 4);
                        steep(ax, lz, rz, tp);
                        steep(lx, bz, rx, tp);
                        done = true;
                    }
                }
            }
        }
        for (int lz = R.z0; lz < R.z1 && !g_ramps && g_world_slopes; ++lz) {
            for (int lx = R.x0; lx < R.x1; ++lx) {
                const int tp = s.tp[TileSample::idx(lx, lz)];
                if (!lower_ok(lx, lz, tp)) {
                    continue;
                }
                bool w[4];
                for (int r = 0; r < 4; ++r) {
                    w[r] = wall_ok(lx + DX[r], lz + DZ[r], tp);
                }
                // Two steps round it: an inside corner, if either run has one.
                int rx = w[0] ? 0 : (w[1] ? 1 : -1), rz = w[2] ? 2 : (w[3] ? 3 : -1);
                if (rx >= 0 && rz >= 0 && (choice(lx, lz, rx) != 0 || choice(lx, lz, rz) != 0)) {
                    corner(DK_CORNER_IN, lx, lz, -DX[rx], -DZ[rz], tp, colour_of(lx + DX[rx], lz));
                    take(lx, lz);
                    rec[(size_t)lx + TILE * lz] = (int16_t)(DK_CORNER_IN * 4);
                    continue;
                }
                for (int r = 0; r < 4; ++r) {
                    const int ch = w[r] ? choice(lx, lz, r) : 0;
                    if (ch == 0) {
                        continue;
                    }
                    int depth = ch >= 2 ? 2 : 1;
                    if (depth == 2 && !lower_ok(lx - DX[r], lz - DZ[r], tp)) {
                        depth = 1;
                    }
                    // The step ends here at a corner of the upper ground (the
                    // cell beside it level with this one, the step not going
                    // on): steep, so the outside corner there fits it.
                    for (int p = 0; p < 4 && depth == 2; ++p) {
                        if (DX[p] * DX[r] + DZ[p] * DZ[r] != 0) {
                            continue;
                        }
                        const int wx = lx + DX[r] + DX[p], wz = lz + DZ[r] + DZ[p];
                        const int nx = lx + DX[p], nz = lz + DZ[p];
                        if (s.tp[TileSample::idx(nx, nz)] == tp && s.tp[TileSample::idx(wx, wz)] == tp) {
                            depth = 1;
                        }
                    }
                    const DetailKind k = depth == 1 ? DK_SLOPE1 : (ch == 3 ? DK_CURVED2 : DK_SLOPE2);
                    for (int q = 0; q < depth; ++q) {
                        take(lx - DX[r] * q, lz - DZ[r] * q);
                    }
                    rec[(size_t)lx + TILE * lz] = (int16_t)(k * 4 + r);
                    const Vector3 Z((float)-DX[r], 0.0f, (float)-DZ[r]);
                    const Vector3 o(((float)lx + 0.5f + 0.5f * DX[r]) * STUD_M, base_y(tp),
                            ((float)lz + 0.5f + 0.5f * DZ[r]) * STUD_M);
                    push_detail_k(o_detail, k, UPV.cross(Z), UPV, Z, o, colour_of(lx + DX[r], lz + DZ[r]));
                    break;
                }
            }
        }
        // TALL STEPS: a cell in front of a step two or three courses high
        // (and no one-course piece) gets a taller slope: 2 courses over 2
        // studs, or 3 over 1 (as LEGO's 75-degree slope), the same runs.
        auto tall_ok = [&](int wx, int wz, int tp, int rise) {
            const int j = TileSample::idx(wx, wz);
            return s.tp[j] == tp + rise * PLATES_PER_CELL && !s.smooth[j] && s.ramp[j] == 255
                    && s.mat[j] != MAT_ROAD && as_made(wx, wz);
        };
        for (int lz = R.z0; lz < R.z1 && !g_ramps && g_world_slopes; ++lz) {
            for (int lx = R.x0; lx < R.x1; ++lx) {
                const int tp = s.tp[TileSample::idx(lx, lz)];
                if (!lower_ok(lx, lz, tp)) {
                    continue;
                }
                for (int r = 0; r < 4; ++r) {
                    const int wx = lx + DX[r], wz = lz + DZ[r];
                    const int rise = tall_ok(wx, wz, tp, 2) ? 2 : (tall_ok(wx, wz, tp, 3) ? 3 : 0);
                    if (rise == 0 || choice(lx, lz, r) == 0) {
                        continue;
                    }
                    const int depth = rise == 2 && lower_ok(lx - DX[r], lz - DZ[r], tp) ? 2 : 1;
                    if (rise == 2 && depth == 1) {
                        continue;   // a two-course slope needs its two studs
                    }
                    for (int q = 0; q < depth; ++q) {
                        take(lx - DX[r] * q, lz - DZ[r] * q);
                    }
                    const Vector3 Z((float)-DX[r], 0.0f, (float)-DZ[r]);
                    const Vector3 o(((float)lx + 0.5f + 0.5f * DX[r]) * STUD_M, base_y(tp),
                            ((float)lz + 0.5f + 0.5f * DZ[r]) * STUD_M);
                    push_detail_k(o_detail, rise == 2 ? DK_TALL2 : DK_TALL3, UPV.cross(Z), UPV, Z, o,
                            colour_of(wx, wz));
                    break;
                }
            }
        }
        // SMOOTH TILES on flat studded tops: one patch in 28 cells, 1x1 to
        // 2x2, one plate tall, the brick's own colour.
        for (int lz = R.z0; lz < R.z1; ++lz) {
            for (int lx = R.x0; lx < R.x1; ++lx) {
                const int gx = gx0 + lx, gz = gz0 + lz;
                if (g_calm_ground || hashf(gx, gz, 0x711E) >= 1.0f / 28.0f) {
                    continue;   // calm ground: none (the patches are the tiles)
                }
                const float hs = hashf(gx, gz, 0x711F);
                int w = hs < 0.4f ? 1 : 2, dd = (hs < 0.25f || (hs >= 0.4f && hs < 0.6f)) ? 1 : 2;
                const int tp = s.tp[TileSample::idx(lx, lz)];
                auto fits = [&](int w2, int d2) {
                    for (int dz = 0; dz < d2; ++dz)
                        for (int dx = 0; dx < w2; ++dx) {
                            const int cx = lx + dx, cz = lz + dz;
                            if (!lower_ok(cx, cz, tp) || !s.plate[TileSample::idx(cx, cz)]) {
                                return false;
                            }
                            const int32_t ow = owner[(size_t)cx + TILE * cz];
                            if (pieces[(size_t)ow].studded == 0) {
                                return false;
                            }
                        }
                    return true;
                };
                if (!fits(w, dd)) {
                    w = 1;
                    dd = 1;
                    if (!fits(1, 1)) {
                        continue;
                    }
                }
                for (int dz = 0; dz < dd; ++dz)
                    for (int dx = 0; dx < w; ++dx) {
                        take(lx + dx, lz + dz);
                    }
                push_detail_k(o_detail, DK_TILE, Vector3((float)w, 0, 0), UPV, Vector3(0, 0, (float)dd),
                        Vector3((float)lx * STUD_M, base_y(tp), (float)lz * STUD_M), colour_of(lx, lz));
            }
        }
        // CLIFF FACES: a column standing three courses or more over its
        // neighbour shows a stud on that face now and then (a headlight
        // brick's), one in 45 face cells under its top course. The column is
        // this region's, the face looks out of it.
        auto side_stud_at = [&](int lx, int lz, int r, int c) {
            return hashf(gx0 + lx + 977 * r, gz0 + lz, c ^ 0x51D5) < 1.0f / 45.0f;
        };
        for (int lz = R.z0; lz < R.z1; ++lz) {
            for (int lx = R.x0; lx < R.x1; ++lx) {
                const int i = TileSample::idx(lx, lz);
                if (!as_made(lx, lz) || s.smooth[i]) {
                    continue;
                }
                const int top_c = floor_div(s.tp[i], PLATES_PER_CELL);
                for (int r = 0; r < 4; ++r) {
                    const int nx = lx + DX[r], nz = lz + DZ[r];
                    const int nc = floor_div(s.tp[TileSample::idx(nx, nz)], PLATES_PER_CELL);
                    if (top_c - nc < 3 || !as_made(nx, nz)) {
                        continue;
                    }
                    for (int c = nc + 1; c < top_c; ++c) {
                        if (!side_stud_at(lx, lz, r, c) || !course_unedited(gx0 + lx, c, gz0 + lz)) {
                            continue;
                        }
                        const Vector3 Y((float)DX[r], 0.0f, (float)DZ[r]);
                        const Vector3 Zs(0.0f, 1.0f, 0.0f);
                        const Vector3 o(((float)lx + 0.5f + 0.5f * DX[r]) * STUD_M,
                                ((float)(c * PLATES_PER_CELL) + 1.5f) * PLATE_M,
                                ((float)lz + 0.5f + 0.5f * DZ[r]) * STUD_M);
                        const int mat = s.voxel(lx, c * PLATES_PER_CELL + 1, lz);
                        Color k = filament_colour(material_filament(mat));
                        const float t = piece_tint(g_field.seed, gx0 + lx, gz0 + lz);
                        push_detail_k(o_detail, DK_SIDE_STUD, Y.cross(Zs), Y, Zs, o,
                                Color(k.r * t, k.g * t, k.b * t, 1.0f));
                    }
                }
            }
        }
        // BRACKETS on cliff faces: a 1x2 bracket (a shelf, its plate hung
        // down the face) on two face cells side by side in one course, where
        // the face stands four courses or more over the ground in front (so
        // never over a tall slope there) and a course over that ground at the
        // least. One in 40 pairs; a pair starts on an even cell along the
        // face, so two never overlap; not where a side stud is.
        for (int lz = R.z0; lz < R.z1; ++lz) {
            for (int lx = R.x0; lx < R.x1; ++lx) {
                const int i = TileSample::idx(lx, lz);
                if (!as_made(lx, lz) || s.smooth[i]) {
                    continue;
                }
                const int top_c = floor_div(s.tp[i], PLATES_PER_CELL);
                for (int r = 0; r < 4; ++r) {
                    const Vector3 Y((float)DX[r], 0.0f, (float)DZ[r]);
                    const Vector3 Zs(0.0f, 1.0f, 0.0f);
                    const Vector3 X = Y.cross(Zs);   // along the face
                    const int ax = (int)std::lround(X.x), az = (int)std::lround(X.z);
                    const int along = ax != 0 ? gx0 + lx : gz0 + lz;
                    if ((along & 1) != 0) {
                        continue;
                    }
                    const int bx = lx + ax, bz = lz + az;   // the second face cell
                    const int bi = TileSample::idx(bx, bz);
                    if (!as_made(bx, bz) || s.smooth[bi]) {
                        continue;
                    }
                    const int b_top = floor_div(s.tp[bi], PLATES_PER_CELL);
                    const int na = floor_div(s.tp[TileSample::idx(lx + DX[r], lz + DZ[r])], PLATES_PER_CELL);
                    const int nb = floor_div(s.tp[TileSample::idx(bx + DX[r], bz + DZ[r])], PLATES_PER_CELL);
                    if (top_c - na < 4 || b_top - nb < 4 || !as_made(lx + DX[r], lz + DZ[r])
                            || !as_made(bx + DX[r], bz + DZ[r])) {
                        continue;
                    }
                    const int c_lo = std::max(na, nb) + 2, c_hi = std::min(top_c, b_top) - 1;
                    // A course picked where the face is not solid there (a
                    // jagged face's teeth: TerrainRegions.md 15.10) takes the
                    // nearest one of this pair that is, so a toothed face keeps
                    // its brackets; one bracket a course.
                    int used_n = 0;
                    int used[8];
                    auto bracket_ok = [&](int cc) {
                        for (int u = 0; u < used_n; ++u) {
                            if (used[u] == cc) {
                                return false;
                            }
                        }
                        return !side_stud_at(lx, lz, r, cc) && !side_stud_at(bx, bz, r, cc)
                                && s.solid(lx, cc * PLATES_PER_CELL + 1, lz) && s.solid(bx, cc * PLATES_PER_CELL + 1, bz)
                                && course_unedited(gx0 + lx, cc, gz0 + lz) && course_unedited(gx0 + bx, cc, gz0 + bz);
                    };
                    for (int pick = c_lo; pick <= c_hi && used_n < 8; ++pick) {
                        if (hashf(gx0 + lx + 613 * r, gz0 + lz, pick ^ 0xB4AC) >= 1.0f / 40.0f) {
                            continue;
                        }
                        int c = INT_MIN;
                        for (int d = 0; d <= c_hi - c_lo && c == INT_MIN; ++d) {
                            if (pick - d >= c_lo && bracket_ok(pick - d)) {
                                c = pick - d;
                            } else if (d > 0 && pick + d <= c_hi && bracket_ok(pick + d)) {
                                c = pick + d;
                            }
                        }
                        if (c == INT_MIN) {
                            continue;
                        }
                        used[used_n++] = c;
                        // The origin: on the face, at the first cell's edge
                        // away from the second, the course's foot.
                        const Vector3 o(((float)lx + 0.5f + 0.5f * DX[r] - 0.5f * X.x) * STUD_M,
                                (float)(c * PLATES_PER_CELL) * PLATE_M,
                                ((float)lz + 0.5f + 0.5f * DZ[r] - 0.5f * X.z) * STUD_M);
                        const int mat = s.voxel(lx, c * PLATES_PER_CELL + 1, lz);
                        Color k = filament_colour(material_filament(mat));
                        const float t = piece_tint(g_field.seed, gx0 + lx, gz0 + lz);
                        push_detail_k(o_detail, DK_BRACKET, X, Y, Zs, o, Color(k.r * t, k.g * t, k.b * t, 1.0f));
                    }
                }
            }
        }
        // SHORES: land whose top is the water's top course -- the sea's, or a
        // generated lake's (lake_level_at, the generator's own) -- beside a
        // column the water covers (both as generated), takes a wet piece
        // (darker): in runs of 4 studs along the shore (3 in 10 runs) a 1x2
        // plate whose far stud stands out over the water, where that water
        // cell has no other land beside it (two never cross); else one cell
        // in 6 a round plate (a pebble at the water); else a smooth tile.
        {
            const bool sea = BrickFluid::get_sea_on();
            const int sea_top = sea ? BrickFluid::get_sea_course() - 1 : INT_MIN;   // the sea's top course
            const bool lakes = biomes_on() && gen_params().lakes;
            const uint32_t seed = (uint32_t)BrickTerrain::get_seed();
            for (int lz = R.z0; lz < R.z1; ++lz) {
                for (int lx = R.x0; lx < R.x1; ++lx) {
                    const int tp = s.tp[TileSample::idx(lx, lz)];
                    const int tc = floor_div(tp, PLATES_PER_CELL);
                    if ((!sea && !lakes) || !lower_ok(lx, lz, tp)) {
                        continue;
                    }
                    bool shore = false;
                    int wr = -1;   // the water's side
                    for (int r = 0; r < 4 && !shore; ++r) {
                        const int nx = lx + DX[r], nz = lz + DZ[r];
                        const int nc = floor_div(s.tp[TileSample::idx(nx, nz)], PLATES_PER_CELL);
                        if (nc >= tc || !as_made(nx, nz)) {
                            continue;
                        }
                        if (sea && tc == sea_top) {
                            shore = true;
                        } else if (lakes) {
                            const int l = lake_level_at(gen_params(), seed, gx0 + nx, gz0 + nz);
                            shore = l != INT_MIN && l == tc;
                        }
                        wr = shore ? r : -1;
                    }
                    if (!shore) {
                        continue;
                    }
                    take(lx, lz);
                    Color c = colour_of(lx, lz);
                    c = Color(c.r * 0.72f, c.g * 0.72f, c.b * 0.78f, 1.0f);
                    // A shore plate: its run chosen, the water cell beside no
                    // other land (only lower ground round it but this cell).
                    const int wx = lx + DX[wr], wz = lz + DZ[wr];
                    const int line = DX[wr] != 0 ? gx0 + lx : gz0 + lz;
                    const int along = DX[wr] != 0 ? gz0 + lz : gx0 + lx;
                    bool plate_ok = hashf(floor_div(along, 4), line * 4 + wr, 0x5B01) < 0.3f;
                    for (int q = 0; q < 4 && plate_ok; ++q) {
                        const int ox = wx + DX[q], oz = wz + DZ[q];
                        if ((ox != lx || oz != lz) && floor_div(s.tp[TileSample::idx(ox, oz)], PLATES_PER_CELL) >= tc) {
                            plate_ok = false;
                        }
                    }
                    if (plate_ok) {
                        const Vector3 Z((float)DX[wr], 0.0f, (float)DZ[wr]);
                        push_detail_k(o_detail, DK_SHORE_PLATE, UPV.cross(Z), UPV, Z,
                                Vector3(((float)lx + 0.5f - 0.5f * DX[wr]) * STUD_M, base_y(tp),
                                        ((float)lz + 0.5f - 0.5f * DZ[wr]) * STUD_M), c);
                    } else if (hashf(gx0 + lx, gz0 + lz, 0x5B02) < 1.0f / 6.0f) {
                        const float g = 0.85f + 0.2f * hashf(gx0 + lx, gz0 + lz, 0x5B03);
                        push_detail_k(o_detail, DK_ROUND_PLATE, Vector3(1, 0, 0), UPV, Vector3(0, 0, 1),
                                Vector3((float)lx * STUD_M, base_y(tp), (float)lz * STUD_M),
                                Color(c.r * g, c.g * g, c.b * g, 1.0f));
                    } else {
                        push_detail_k(o_detail, DK_SHORE, Vector3(1, 0, 0), UPV, Vector3(0, 0, 1),
                                Vector3((float)lx * STUD_M, base_y(tp), (float)lz * STUD_M), c);
                    }
                }
            }
        }
        // The caves under overhangs: the voxel rule (as a deep section's),
        // below each column's top.
        place_voxel_details(s, R.x0, R.z0, R.x1, R.z1, s.lo_owned(), s.hi_owned(), o_detail,
                [&](int lx, int lz) { return s.tp[TileSample::idx(lx, lz)]; });
        push_placed(o_detail, s.tx, s.tz, R.x0, R.z0, R.x1, R.z1, s.lo_owned(), s.hi_owned());
    }

    // Does an n x n footprint at (lx, lz) sit on one flat, plate, unoccupied
    // patch? A boulder half on a terrace edge would float.
    auto footprint_ok = [&](int lx, int lz, int n) {
        if (lx + n > R.x1 || lz + n > R.z1) {
            return false;   // a region's things stay in it (5a)
        }
        const int h0 = s.h[TileSample::idx(lx, lz)];
        for (int dz = 0; dz < n; ++dz) {
            for (int dx = 0; dx < n; ++dx) {
                if (blocked[(size_t)(lx + dx) + TILE * (lz + dz)]) {
                    return false;
                }
                const int i = TileSample::idx(lx + dx, lz + dz);
                if (s.plate[i] == 0 || s.h[i] != h0) {
                    return false;
                }
                if (!scatter_ground_ok(s, gx0 + lx + dx, gz0 + lz + dz, lx + dx, lz + dz)) {
                    return false;   // dug, built or levelled: no rocks or tufts
                }
                const int32_t o = owner[(size_t)(lx + dx) + TILE * (lz + dz)];
                // A studded brick, or curved ground -- which has no piece at
                // all and was therefore refusing every boulder and every
                // tuft on it. Scatter went from 492 to 146 the moment curves
                // were switched on, and nothing said so; it is the kind of
                // loss that hides as "the terrain changed".
                //
                // Tiles and ramps still refuse: a smooth tile has nothing to
                // clip to, and a ramp is not flat.
                const bool ok = o >= 0 ? pieces[o].kind == PIECE_BRICK
                                       : s.smooth[i] != 0;
                if (!ok) {
                    return false;
                }
            }
        }
        return true;
    };

    for (int lz = R.z0; lz < R.z1; ++lz) {
        for (int lx = R.x0; lx < R.x1; ++lx) {
            if (blocked[(size_t)lx + TILE * lz]) {
                continue;
            }
            const int i = TileSample::idx(lx, lz);
            if (s.plate[i] == 0 || s.mat[i] == MAT_ROAD || material_is_farmland(s.mat[i])) {
                continue;
            }
            const int gx = gx0 + lx;
            const int gz = gz0 + lz;
            // One in 22 eligible cells. Lower than the old one in 16 because
            // the pieces are bigger now and cover more ground each.
            // Calm ground: clusters -- a slow field, nothing under 0.5, up to
            // one cell in 9 at its peaks (about one in 34 all told).
            const float want = g_calm_ground
                    ? std::clamp((calm01(g_field.seed, gx, gz, 22.0f, 0x5CA8U) - 0.5f) / 0.3f, 0.0f, 1.0f) * (1.0f / 9.0f)
                    : 1.0f / 22.0f;
            if (hashf(gx, gz, 0x5CA7) >= want) {
                continue;
            }
            const float sr = hashf(gx, gz, 0x512E);
            int n = sr < 0.52f ? 1 : (sr < 0.84f ? 2 : 3);
            while (n > 1 && !footprint_ok(lx, lz, n)) {
                --n;
            }
            if (!footprint_ok(lx, lz, n)) {
                continue;
            }

            const int32_t o = owner[(size_t)lx + TILE * lz];
            const float base = (o < 0 && g_smooth_terrain && s.smooth[i])
                    ? cell_surface(lx, lz)
                    : (float)(s.tp[i] + 1) * PLATE_M
                      + (o >= 0 && pieces[o].overlay != 0 ? OVERLAY_M : 0.0f);
            for (int dz = 0; dz < n; ++dz) {
                for (int dx = 0; dx < n; ++dx) {
                    blocked[(size_t)(lx + dx) + TILE * (lz + dz)] = 1;
                }
            }

            // Centred on the whole footprint, not on the first cell, so a
            // 2x2 boulder straddles the four studs it covers.
            const float px = ((float)lx + (float)n * 0.5f) * STUD_M;
            const float pz = ((float)lz + (float)n * 0.5f) * STUD_M;
            // One of the eight grid-legal yaws, same as a placed part gets.
            const float yaw = (float)(Math_TAU *
                (double)(hash3(gx, gz, 0x1AE) % 8U) / 8.0);
            const float g = piece_tint(g_field.seed, gx, gz);
            if (s.mat[i] == MAT_GRASS && n == 1) {
                push_instance(tufts, px, base, pz, yaw,
                    Color(0.24f * g, 0.52f * g, 0.22f * g, 1.0f), 1.0f, 1.0f);
            } else {
                // Rocks come out of the filament palette like everything
                // else, so a boulder and a brick printed in the same colour
                // ARE the same colour. A hand-mixed grey read as chalk-white
                // next to ground that was using the palette properly.
                // Calm ground: a cluster's rocks one colour (a slow field).
                const float pick = g_calm_ground ? calm01(g_field.seed, gx, gz, 30.0f, 0x80C6U) : hashf(gx, gz, 0x80C5);
                const int fil = pick < 0.45f ? FIL_DARK_GREY
                        : (pick < 0.80f ? FIL_GREY : FIL_BROWN);
                Color rc = filament_colour(fil);
                // Height grows far more slowly than width.
                const float sy = 0.75f + 0.15f * (float)n;
                push_instance(pebbles, px, base, pz, yaw,
                    Color(rc.r * g, rc.g * g, rc.b * g, 1.0f), (float)n, sy);
            }
            ++scatter_count;
        }
    }

    // The detail layer's cells keep their studs (above).
    for (int32_t c : detail_cells) {
        blocked[(size_t)c] = 0;
    }
    for (int lz = R.z0; lz < R.z1; ++lz) {
        for (int lx = R.x0; lx < R.x1; ++lx) {
            if (blocked[(size_t)lx + TILE * lz]) {
                continue;   // something is standing here
            }
            const int32_t o = owner[(size_t)lx + TILE * lz];
            const int i = TileSample::idx(lx, lz);
            if (o < 0 && s.smooth[i]) {
                // Curved ground takes studs on its FLAT spots and nowhere
                // else -- which is what `plate` already means, and is the
                // original idea from section 4: curves, with studs standing
                // out of them where the ground levels off. A flat cell's
                // four corners are all at its own height, so the stud sits
                // exactly on the surface and not near it.
                // Some flat patches of a curve are laid SMOOTH, the same
                // one-in-five the packer tiles a brick floor with and off
                // the same hash, so a curve gets the same mix of studded
                // and smooth ground that laid brick does. A curve has no
                // pieces to be a tile, so a tile here is simply a cell that
                // takes no stud.
                const bool tiled = hashf(gx0 + lx, gz0 + lz,
                        (int32_t)(g_field.seed ^ 0x7113U)) < TILE_CHANCE;
                // On "slopes" ground (18.7) studs are SCATTERED: one flat cell
                // in eight, and flat means the drawn curve is level there --
                // `plate` only says the four columns are on one plate, which
                // on gentle curved ground is most of it, and a stud on every
                // such cell drew terraces of studs across the hills.
                bool scattered = true;
                if (g_smooth_slopes) {
                    const float c0 = corner_y(lx, lz), c1 = corner_y(lx + 1, lz);
                    const float c2 = corner_y(lx + 1, lz + 1), c3 = corner_y(lx, lz + 1);
                    const float spread = std::max(std::max(c0, c1), std::max(c2, c3))
                            - std::min(std::min(c0, c1), std::min(c2, c3));
                    scattered = spread < PLATE_M * 0.25f
                            && hashf(gx0 + lx, gz0 + lz, 0x57D5) < CURVE_STUD_CHANCE;
                }
                if (s.plate[i] && !tiled && scattered && material_studded(s.mat[i])) {
                    Color c = piece_colour(s, lx, lz, s.mat[i], true);
                    c.a = 1.0f;
                    // On the CURVE's own surface. The column top is up to
                    // half a plate away from it now that the curve follows
                    // the unquantised field, and a stud floating 7 cm over
                    // the ground is the first thing anyone would notice.
                    push_stud(studs, ((float)lx + 0.5f) * STUD_M,
                        cell_surface(lx, lz),
                        ((float)lz + 0.5f) * STUD_M, c);
                    ++stud_count;
                }
                continue;
            }
            // A stud belongs to a PIECE, not to a cell: a tile, a ramp and a
            // smooth overlay are studless however flat the cell under them
            // is, and asking the piece is the only way to know which this is.
            if (o < 0 || pieces[o].studded == 0) {
                continue;
            }
            const float y = (float)(s.tp[i] + 1) * PLATE_M
                    + (pieces[o].overlay != 0 ? OVERLAY_M : 0.0f);
            // The colour of the piece it stands on, so a stud can never
            // disagree with its brick (section 7.3).
            Color c = piece_colour(s, pieces[o].ox, pieces[o].oz, pieces[o].mat, true);
            c.a = 1.0f;
            push_stud(studs, ((float)lx + 0.5f) * STUD_M, y,
                ((float)lz + 0.5f) * STUD_M, c, pieces[o].mat);
            ++stud_count;
        }
    }

        }
        if (part == PART_THINGS) {
            ms_studs += ms_since(tr);
        }
        t_note_log = nullptr;
        t_rgn = RegionRect();
        t_edge_reads = nullptr;
        // Glass, then behind faces, into meshes of their own (as the whole
        // tile's were split): this part's, joined below.
        if (part == PART_FACES) {
            split_faces_buf(o.main, 0, (uint8_t)MAT_GLASS, o.glass);
            split_faces_buf(o.main, 2, BEHIND_FACE, o.behind);
        }
        if (rp.left.fetch_sub(1) > 1) {
            return;
        }
        // The last part done: the region.
        o.r = R;
        if (!rp.behind.verts.is_empty()) {
            MeshBuf glass, back;
            split_faces_buf(rp.behind, 0, (uint8_t)MAT_GLASS, glass);
            split_faces_buf(rp.behind, 2, BEHIND_FACE, back);
            join_mesh(o.main, rp.behind);
            join_mesh(o.glass, glass);
            join_mesh(o.behind, back);
        }
        o.studs.append_array(rp.cave_studs);
        o.stud_count += rp.cave_stud_count;
        EdgeReads &edge_reads = rp.reads[0];
        for (int k = 1; k < PARTS; ++k) {
            for (const auto &kv : rp.reads[k]) {
                auto [it, fresh] = edge_reads.try_emplace(kv.first, kv.second);
                if (!fresh) {
                    it->second.first = std::min(it->second.first, kv.second.first);
                    it->second.second = std::max(it->second.second, kv.second.second);
                }
            }
        }
        o.edge_cols.clear();
        o.edge_box = { INT_MAX, INT_MAX, INT_MAX, INT_MIN, INT_MIN, INT_MIN };
        for (const auto &kv : edge_reads) {
            const int x = (int)(kv.first >> 32), z = (int)(int32_t)(uint32_t)(kv.first & 0xFFFFFFFF);
            o.edge_cols.push_back({ x, z, kv.second.first, kv.second.second });
            auto &b = o.edge_box;
            b[0] = std::min(b[0], x); b[1] = std::min(b[1], kv.second.first); b[2] = std::min(b[2], z);
            b[3] = std::max(b[3], x); b[4] = std::max(b[4], kv.second.second); b[5] = std::max(b[5], z);
        }
        o.ylo = 1e30f;
        o.yhi = -1e30f;
        for (const MeshBuf *b : { &o.main, &o.glass, &o.behind }) {
            const Vector3 *v = b->verts.ptr();
            for (int i = 0; i < b->verts.size(); ++i) {
                o.ylo = std::min(o.ylo, v[i].y);
                o.yhi = std::max(o.yhi, v[i].y);
            }
        }
    };
    ts = Time::get_singleton()->get_ticks_usec();

    // What each region read, hashed; the kept regions whose hash is the same
    // are used again (region_geo_hash says what goes in).
    const bool keep = regioned && use_cache && light_ring(tx, tz);
    std::vector<std::shared_ptr<const RegionOut>> kept_r;
    if (keep) {
        region_cache_get(tx, tz, kept_r);
    }
    const uint64_t global = region_global_hash(tx, tz, behind_baked, tops_view, mat0);
    {
        // Which part of it moved since this tile's last bake (a count, 5d).
        const std::array<uint64_t, 2> now = { (uint64_t)field_serial(),
            (behind_baked ? 2u : 0u) | (tops_view ? 4u : 0u) | ((uint64_t)mat0 << 8)
                    | (g_sky_light.load(std::memory_order_relaxed) ? 1u : 0u) };
        std::lock_guard<std::mutex> lk(g_rcache->glock);
        auto it = g_rcache->gparts.find(piece_key(tx, tz));
        if (it != g_rcache->gparts.end()) {
            for (int k = 0; k < 2; ++k) {
                if (it->second[k] != now[k]) {
                    g_rcache->why_global[k].fetch_add(1);
                }
            }
        }
        g_rcache->gparts[piece_key(tx, tz)] = now;
    }
    std::vector<std::shared_ptr<RegionOut>> outs(regs.size());
    std::vector<std::shared_ptr<const RegionOut>> use(regs.size());
    int baked = 0, reused = 0;
    // The regions side by side (Docs/HandoffEditCells.md 5d): each works out
    // whether its kept one still holds and bakes it if not (5i: the hashes
    // were worked out one after another first, ~1 ms). Each writes only its
    // own RegionOut; what a bake shares is read-only but for the bond view
    // and its rect memo (caches with no lock), so a helper thread bakes with
    // a view of its own -- the same answers, however much either has
    // memoised. The caller keeps the tile's (warmed by the behind cells).
    // Joined below in region order: the bytes are the same whoever baked.
    // Item 0 is what the colliders read; then every region's hash, then the
    // collider regions, then every region's parts, the longest kind first. A
    // collider region waits for item 0, a part for its own region's hash, taken before it (~0.1 ms).
    {
        std::vector<BakeTimes> times(regs.size());
        std::vector<RegionParts> rparts(regs.size());
        const size_t nreg = regs.size();
        const std::thread::id caller = std::this_thread::get_id();
        const std::vector<int16_t> *bl = t_bcol_lo, *bh = t_bcol_hi;
        auto part_of = [&](size_t i, RegionParts &rp, int part) {
            if (std::this_thread::get_id() == caller) {
                bake_part(regs[i], *outs[i], rp, times[i], part);
                return;
            }
            // A helper: its own view for this bake (the one its behind rows
            // warmed), kept for its next part.
            CrewView &hv = crew.mine(s, tops_view);
            if (hv.memo.empty()) {
                hv.memo.assign((size_t)TILE * TILE * hv.view->c_n, BondRect{ 0, 0, 0, 0 });
            }
            t_cols = &cols;
            t_view = hv.view.get();
            t_rect_memo = &hv.memo;
            t_rect_reads = &hv.reads;
            t_bcol_lo = bl;
            t_bcol_hi = bh;
            bake_part(regs[i], *outs[i], rp, times[i], part);
            t_cols = nullptr;
            t_view = nullptr;
            t_rect_memo = nullptr;
            t_rect_reads = nullptr;
            t_bcol_lo = nullptr;
            t_bcol_hi = nullptr;
            t_bricks = nullptr;
        };
        const std::function<void(int)> one = [&](int item) {
            if (item == 0) {
                colliders_first();
                return;
            }
            if ((size_t)item > nreg && (size_t)item <= nreg + (size_t)coll_n) {
                collider_region(item - 1 - (int)nreg);
                return;
            }
            if ((size_t)item > nreg) {
                const size_t j = (size_t)item - 1 - nreg - (size_t)coll_n;
                const size_t i = j % nreg;
                RegionParts &rp = rparts[i];
                while (rp.state.load(std::memory_order_acquire) == 0) {
                    std::this_thread::yield();
                }
                if (rp.state.load(std::memory_order_acquire) == 2) {
                    part_of(i, rp, (int)(j / nreg));
                }
                return;
            }
            const size_t i = (size_t)item - 1;
            // The one kept for the same square and heights (its place moves
            // when a region beside it is cut anew).
            std::shared_ptr<const RegionOut> was;
            if (keep && i < kept_r.size() && kept_r[i] && kept_r[i]->r.same(regs[i])) {
                was = kept_r[i];
            } else if (keep) {
                for (const auto &k : kept_r) {
                    if (k && k->r.same(regs[i])) {
                        was = k;
                        break;
                    }
                }
            }
            uint64_t parts[5] = { 0, 0, 0, 0, 0 };
            const uint64_t geo = regioned ? region_geo_hash(parts, s, regs[i], pieces, owner,
                    behind_baked ? &behind : nullptr, cols, global, tx, tz,
                    behind_baked ? &bcol_lo : nullptr, behind_baked ? &bcol_hi : nullptr, bricks0) : 0;
            if (was) {
                const bool edge_hit = region_edge_hit(*was);
                if (was->geo == geo && was->geo_ok && !edge_hit) {
                    use[i] = was;
                    rparts[i].state.store(1, std::memory_order_release);
                    return;
                }
                for (int k = 0; k < 5; ++k) {
                    if (was->geo_parts[k] != parts[k]) {
                        g_rcache->why[k].fetch_add(1);
                    }
                }
                if (edge_hit && was->geo == geo) {
                    g_rcache->why[4].fetch_add(1);   // an edit past the edge, in reach
                }
            }
            auto o = std::make_shared<RegionOut>();
            o->geo = geo;
            memcpy(o->geo_parts, parts, sizeof(parts));
            o->geo_ok = regioned;
            o->edge_seq = cell_seq0;
            outs[i] = o;
            use[i] = o;
            rparts[i].state.store(2, std::memory_order_release);
        };
        g_bake_crew->run((int)(1 + nreg + nreg * PARTS) + coll_n, one);
        for (int k = 0; k < coll_n; ++k) {
            box_regions.push_back((int32_t)(boxes.size() / 6));
            boxes.append_array(coll_boxes[(size_t)k]);
            cave_boxes += coll_caves[(size_t)k];
        }
        box_regions.push_back((int32_t)(boxes.size() / 6));
        for (double ms : coll_ms) {
            colliders_ms += ms;
        }
        for (const auto &o : outs) {
            baked += o ? 1 : 0;
            reused += o ? 0 : 1;
        }
        for (const BakeTimes &b : times) {
            ms_curves_pieces += b.curves_pieces;
            ms_faces += b.faces;
            ms_behind += b.behind;
            ms_studs += b.studs;
            ms_faces_a += b.faces_a;
            ms_faces_b += b.faces_b;
            ms_behind_a += b.behind_a;
            ms_behind_b += b.behind_b;
            behind_mask_ms += b.behind_mask;
        }
    }
    t_bricks = &overlay;
    const double ms_regions = ms_since(ts);
    ts = Time::get_singleton()->get_ticks_usec();

    // The overlay's notes, every region's in order, into the tile's list:
    // beside the regions' light, which does not read them (5i). `use` holds
    // new copies of relit regions only after the light.
    bool noted = false;
    const std::function<void()> notes = [&]() {
        BrickMap *was = t_bricks;
        t_bricks = &overlay;
        for (const auto &r : use) {
            replay_notes(r->notes);
        }
        t_bricks = was;
        noted = true;
    };

    // LIGHT (sky_light_pass) for the regions baked now, and for kept regions
    // whose light changed since (the light's change log, over the cells their
    // vertices read) -- or every region where the light is not kept (ground
    // never edited) or there is lava within the light's reach of them. (Lava
    // ANYWHERE was every region of every bake relit -- the mine world's caves
    // have lava, so a shot's bake relit all 13 regions: Docs/HandoffEditCells.md
    // 5d. Block light is not in the log; lava placed or flowing near later
    // relights the tile (MineWorld's lava relight), and this asks again.)
    const bool sky = g_sky_light.load(std::memory_order_relaxed);
    const bool kept_light = light_kept_for(tx, tz);
    const bool lava = lava_near_regions(tx, tz, use);
    const uint64_t seq0 = light_log_seq();
    MeshBuf lm;
    PackedFloat32Array lstuds;
    LightSegs segs;
    segs.rec = regioned;
    std::vector<int> relit;
    for (size_t i = 0; i < use.size(); ++i) {
        const RegionOut &r = *use[i];
        segs.y_lo = std::min(segs.y_lo, r.ylo);
        segs.y_hi = std::max(segs.y_hi, r.yhi);
        // Every light change is in the log while the kept light is on (kept
        // chunks exactly, the rest as the cells they name), so a region lit
        // then keeps its light until the log says otherwise.
        const bool logged = g_kept_light.load(std::memory_order_relaxed);
        bool need = sky && (outs[i] != nullptr || !r.lit_logged || !logged || lava);
        if (sky && need && outs[i] == nullptr) {
            g_rcache->why_light[0].fetch_add(1);
        }
        if (sky && !need && r.lit_box[0] <= r.lit_box[3]) {
            need = light_log_hit_reads(r.lit_seq, Vector3i(r.lit_box[0], r.lit_box[1], r.lit_box[2]),
                    Vector3i(r.lit_box[3], r.lit_box[4], r.lit_box[5]), r.lit_reads, tx * TILE, tz * TILE);
            if (need) {
                g_rcache->why_light[1].fetch_add(1);
            }
        }
        if (sky && !need && r.walk_box[0] <= r.walk_box[3]) {
            // A behind vertex's light is read past the brick in front, which
            // the behind cells say (they may change outside the region).
            need = walk_changed(s, behind, r);
            if (need) {
                g_rcache->why_light[2].fetch_add(1);
            }
        }
        if (!need) {
            continue;
        }
        relit.push_back((int)i);
        segs.vseg.push_back(lm.verts.size());
        segs.sseg.push_back(lstuds.size() / std::max(stud_stride(), 1));
        for (const MeshBuf *b : { &r.main, &r.glass, &r.behind }) {
            lm.verts.append_array(b->verts);
            lm.normals.append_array(b->normals);
            lm.custom0.append_array(b->custom0);
        }
        lstuds.append_array(r.studs);
    }
    segs.vseg.push_back(lm.verts.size());
    segs.sseg.push_back(lstuds.size() / std::max(stud_stride(), 1));
    Dictionary sky_out;
    if (behind_baked) {
        t_behind = &behind;
    }
    stage_ms["light_pick"] = ms_since(ts);
    sky_light_pass(lm, s, true, sky_out, &lstuds, &segs, &notes);
    if (!noted) {
        notes();   // no sky light, or nothing drawn
    }
    stage_ms["light_pass"] = ms_since(ts);
    t_behind = nullptr;
    // Each relit region's light back into its own arrays (a copy of a kept one).
    {
        const uint8_t *lc = lm.custom0.ptr();
        const int SS = std::max(stud_stride(), 1);
        for (size_t k = 0; k < relit.size(); ++k) {
            const int i = relit[k];
            std::shared_ptr<RegionOut> o = outs[(size_t)i];
            if (!o) {
                o = std::make_shared<RegionOut>(*use[(size_t)i]);
                outs[(size_t)i] = o;
                use[(size_t)i] = o;
            }
            int at = segs.vseg[k];
            int mi = 0;
            for (MeshBuf *b : { &o->main, &o->glass, &o->behind }) {
                const int nv = b->verts.size();
                if (nv > 0) {
                    uint8_t *dst = b->custom0.ptrw();
                    memcpy(dst, lc + (size_t)at * 4, (size_t)nv * 4);
                }
                std::vector<Vector3> &lp = o->lpts[mi++];
                lp.clear();
                if (segs.rec && segs.bq.size() >= (size_t)(at + nv)) {
                    const uint8_t *bc = b->custom0.ptr();
                    for (int j = 0; j < nv; ++j) {
                        if (bc[(size_t)j * 4 + 2] == BEHIND_FACE) {
                            lp.push_back(segs.bq[(size_t)(at + j)]);
                        }
                    }
                }
                at += nv;
            }
            o->lpts_ok = segs.rec && sky_out.has("sky_ms");
            const int s0 = segs.sseg[k], s1 = segs.sseg[k + 1];
            if (s1 > s0) {
                float *dst = o->studs.ptrw();
                memcpy(dst, lstuds.ptr() + (size_t)s0 * SS, (size_t)(s1 - s0) * SS * sizeof(float));
            }
            o->lit_kept = kept_light && !lava;
            o->lit_logged = g_kept_light.load(std::memory_order_relaxed) && !lava;
            o->lit_reads = k < segs.reads.size() ? segs.reads[k] : LightReads();
            o->lit_seq = seq0;
            o->lit_box = k < segs.box.size() ? segs.box[k] : std::array<int, 6>{ 0, 0, 0, -1, -1, -1 };
            o->dark = k < segs.dark.size() && segs.dark[k] != 0;
            walk_keep(*o, s, behind, segs, k);
        }
    }
    t_bricks = nullptr;
    stage_ms["light"] = ms_since(ts);
    stage_ms["light_overlay"] = (double)sky_out.get("sky_overlay_ms", 0.0);
    stage_ms["light_points_k"] = (double)(int)sky_out.get("sky_points", 0) / 1000.0;
    stage_ms["light_overlay_k"] = (double)(int)sky_out.get("sky_overlay_points", 0) / 1000.0;
    ts = Time::get_singleton()->get_ticks_usec();
    if (keep) {
        region_cache_put(tx, tz, use, cell_seq0);
    }
    stage_ms["put"] = ms_since(ts);

    // --- joined, in region order --------------------------------------------
    MeshBuf jm, jg, jb;
    PackedFloat32Array studs, tufts, pebbles, bricks;
    DetailBufs detail;
    int stud_count = 0, scatter_count = 0, brick_count = 0, curve_cells = 0;
    bool dark = segs.overlay_dark;
    for (const auto &r : use) {
        studs.append_array(r->studs);
        for (int k = 0; k < DK_COUNT; ++k) {
            detail[(size_t)k].append_array(r->detail[(size_t)k]);
        }
        tufts.append_array(r->tufts);
        pebbles.append_array(r->pebbles);
        bricks.append_array(r->bricks);
        stud_count += r->stud_count;
        scatter_count += r->scatter_count;
        brick_count += r->brick_count;
        curve_cells += r->curve_cells;
        dark = dark || r->dark;
    }
    {
        // Each mesh's join on its own (5i).
        const std::function<void(int)> join = [&](int k) {
            MeshBuf &to = k == 0 ? jm : (k == 1 ? jb : jg);
            int nv = 0, ni = 0;
            for (const auto &r : use) {
                const MeshBuf &from = k == 0 ? r->main : (k == 1 ? r->behind : r->glass);
                nv += from.verts.size();
                ni += from.indices.size();
            }
            to.reserve(nv, ni);
            for (const auto &r : use) {
                join_mesh(to, k == 0 ? r->main : (k == 1 ? r->behind : r->glass));
            }
        };
        g_bake_crew->run(3, join);
    }
    stage_ms["join"] = ms_since(ts);

    // No edge skirt on the detail tiles (19.18): the detail square always
    // surrounds the camera, so a skirt facing out of it is never seen, and
    // the coarse tier's own skirts face back in to cover every border.

    Dictionary out = sky_out;
    if (sky_out.has("sky_dark")) {
        out["sky_dark"] = dark;
    }
    // The detail layer's pieces take the light of the whole joined mesh,
    // before the underground part leaves it.
    // Beside it, what does not wait for it (5i): the overlay's bricks and
    // the behind and glass meshes handed out.
    Array out_glass, out_behind;
    PackedFloat32Array out_bricks;
    const std::function<void(int)> hand_out = [&](int k) {
        switch (k) {
            case 0: light_details(jm, detail); break;
            case 1: out_bricks = bricks_floats(overlay); break;
            case 2: out_behind = jb.verts.is_empty() ? Array() : mesh_arrays(jb); break;
            default: out_glass = jg.verts.is_empty() ? Array() : mesh_arrays(jg); break;
        }
    };
    g_bake_crew->run(4, hand_out);
    stage_ms["details"] = ms_since(ts);
    const int tris_all = jm.indices.size() / 3;
    // B1 (Docs/TerrainVisibility.md): the underground part, its own node.
    MeshBuf ju;
    split_under(jm, jg, ju);
    out["mesh"] = jm.verts.is_empty() ? Array() : mesh_arrays(jm);
    out["under_mesh"] = ju.verts.is_empty() ? Array() : mesh_arrays(ju);
    out["glass_mesh"] = out_glass;
    out["behind_mesh"] = out_behind;
    out["behind_baked"] = behind_baked;
    out["behind_cells_ms"] = behind_cells_ms;
    out["behind_mask_ms"] = behind_mask_ms;
    stage_ms["out_mesh"] = ms_since(ts);
    // The bricks it drew a face of (Docs/BrickOverlay.md).
    out["overlay_bricks"] = out_bricks;
    stage_ms["out_bricks"] = ms_since(ts);
    out["studs"] = studs;
    out["stud_stride"] = stud_stride();
    out["tufts"] = tufts;
    out["pebbles"] = pebbles;
    for (int k = 0; k < DK_COUNT; ++k) {
        out[DETAIL_KEYS[k]] = detail[(size_t)k];
    }
    out["bricks"] = bricks;
    out["brick_count"] = brick_count;
    out["boxes"] = boxes;
    out["box_count"] = boxes.size() / 6;
    out["box_regions"] = box_regions;
    out["box_region_studs"] = coll_region();
    out["cave_box_count"] = cave_boxes;
    out["piece_count"] = (int)pieces.size();
    out["triangle_count"] = tris_all;   // both parts
    out["under_triangles"] = ju.indices.size() / 3;
    // Cells drawn as a curve, and cells owned by a piece. They must add up
    // to the tile EXACTLY: one top surface a cell, no cell drawn twice (two
    // surfaces in the same place is z-fighting) and none left undrawn (a
    // hole). The invariant is cheap and it is the one a mixed surface can
    // break silently.
    int owned_cells = 0;
    for (int i = 0; i < TILE * TILE; ++i) {
        if (owner[(size_t)i] >= 0) {
            ++owned_cells;
        }
    }
    out["curve_cells"] = curve_cells;
    out["owned_cells"] = owned_cells;
    out["entrance"] = s.entrance;
    out["mask_floor"] = s.lo_owned();
    out["clear_epoch"] = clear_epoch;
    out["stud_count"] = stud_count;
    out["scatter_count"] = scatter_count;
    g_rcache->builds.fetch_add(1);
    g_rcache->baked.fetch_add(baked);
    g_rcache->kept.fetch_add(reused);
    g_rcache->relit.fetch_add((int64_t)relit.size());
    out["mesh_regions"] = (int)regs.size();
    out["regions_baked"] = baked;
    out["regions_kept"] = reused;
    out["regions_relit"] = (int)relit.size();
    out["geo_hash"] = regioned ? (int64_t)tile_geo_hash(use) : (int64_t)0;
    stage_ms["caves_pieces"] = colliders_ms + ms_curves_pieces;
    stage_ms["colliders"] = colliders_ms;   // beside the regions (in their wall time)
    stage_ms["faces"] = ms_faces;
    stage_ms["faces_a"] = ms_faces_a;
    stage_ms["faces_b"] = ms_faces_b;
    stage_ms["behind"] = behind_cells_ms + ms_behind;
    stage_ms["behind_cells"] = behind_cells_ms;
    stage_ms["behind_a"] = ms_behind_a;
    stage_ms["behind_b"] = ms_behind_b;
    stage_ms["studs_scatter"] = ms_studs;
    stage_ms["regions"] = ms_regions;
    stage_ms["arrays_overlay"] = ms_since(ts);
    out["stage_ms"] = stage_ms;
    out["build_ms"] = (double)(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
    return out;
}

// --- step 7: the deep sections by region (Docs/HandoffEditCells.md 7) ---------
//
// What 5a did for the tiles, for build_section: the section's faces, behind
// faces, cave studs, detail pieces and overlay notes made region by region
// (the pattern library's squares, the tiles' 13 regions, each the section's
// whole height) and joined in a fixed order -- the full bake IS the regions
// joined -- and the regions KEPT for the sections round the eye, used again
// while what they read hashes the same and the light's log says their light
// did not change. Off (set_section_region(0)): build_section as before.

/// The kept regions of the deep sections round the eye: by section key,
/// least recently used out.
static RegionCache *g_scache = new RegionCache();
constexpr size_t SCACHE_MAX = 27;   // the light ring's 3 x 3 x the eye's section and one up and down

static void sec_cache_get(uint64_t k, std::vector<std::shared_ptr<const RegionOut>> &out) {
    std::lock_guard<std::mutex> lk(g_scache->lock);
    auto it = g_scache->tiles.find((int64_t)k);
    if (it != g_scache->tiles.end()) {
        out = it->second.r;
        it->second.used = ++g_scache->clock;
    }
}

static void sec_cache_put(uint64_t k, const std::vector<std::shared_ptr<const RegionOut>> &r, uint64_t geo_seq) {
    std::vector<std::shared_ptr<const RegionOut>> old;   // freed out of the lock
    std::unordered_map<int64_t, RegionCache::Tile> dropped;
    std::lock_guard<std::mutex> lk(g_scache->lock);
    RegionCache::Tile &t = g_scache->tiles[(int64_t)k];
    old.swap(t.r);
    t.r = r;
    t.geo_seq = geo_seq;
    t.used = ++g_scache->clock;
    while (g_scache->tiles.size() > SCACHE_MAX) {
        auto worst = g_scache->tiles.begin();
        for (auto it = g_scache->tiles.begin(); it != g_scache->tiles.end(); ++it) {
            if (it->second.used < worst->second.used) {
                worst = it;
            }
        }
        dropped[worst->first] = std::move(worst->second);
        g_scache->tiles.erase(worst);
    }
}

static void sec_cache_clear() {
    std::unordered_map<int64_t, RegionCache::Tile> old;
    std::lock_guard<std::mutex> lk(g_scache->lock);
    old.swap(g_scache->tiles);
}

static void sec_cache_stats(Dictionary &d, bool reset) {
    int64_t bytes = 0;
    int regions = 0;
    {
        std::lock_guard<std::mutex> lk(g_scache->lock);
        for (const auto &kv : g_scache->tiles) {
            for (const auto &r : kv.second.r) {
                ++regions;
                for (const MeshBuf *b : { &r->main, &r->glass, &r->behind }) {
                    bytes += (int64_t)b->verts.size() * (12 + 12 + 16 + 8 + 8 + 4) + (int64_t)b->indices.size() * 4;
                }
                bytes += ((int64_t)r->studs.size() + r->tufts.size() + r->pebbles.size() + r->bricks.size()) * 4;
                for (const PackedFloat32Array &db : r->detail) {
                    bytes += (int64_t)db.size() * 4;
                }
                bytes += (int64_t)r->notes.size() * (int64_t)sizeof(NoteRec);
                for (const auto &lp : r->lpts) {
                    bytes += (int64_t)lp.size() * 12;
                }
                bytes += (int64_t)r->walk_cells.size() * 8;
            }
        }
        d["sec_region_sections"] = (int)g_scache->tiles.size();
    }
    d["sec_region_kept_regions"] = regions;
    d["sec_region_bytes"] = bytes;
    d["sec_region_builds"] = g_scache->builds.load();
    d["sec_region_baked"] = g_scache->baked.load();
    d["sec_region_reused"] = g_scache->kept.load();
    d["sec_region_relit"] = g_scache->relit.load();
    static const char *WHY[5] = { "sec_region_why_global", "sec_region_why_cells", "sec_region_why_behind",
        "sec_region_why_pieces", "sec_region_why_edges" };
    for (int k = 0; k < 5; ++k) {
        d[WHY[k]] = g_scache->why[k].load();
        if (reset) {
            g_scache->why[k] = 0;
        }
    }
    static const char *WHYL[3] = { "sec_region_light_unkept", "sec_region_light_log", "sec_region_light_walk" };
    for (int k = 0; k < 3; ++k) {
        d[WHYL[k]] = g_scache->why_light[k].load();
        if (reset) {
            g_scache->why_light[k] = 0;
        }
    }
    if (reset) {
        g_scache->builds = 0;
        g_scache->baked = 0;
        g_scache->kept = 0;
        g_scache->relit = 0;
    }
}

/// The section's regions: the tiles' (tile_regions' squares) when
/// set_section_region(16) and the pattern library's squares are 16; else
/// one region, the section (false).
static std::atomic<int> g_sec_band{ 0 };
static bool section_regions(std::vector<RegionRect> &out, int sy) {
    out.clear();
    const int sq = brick::fit_square();
    const int off = brick::fit_square_offset();
    const bool on = g_sec_region.load(std::memory_order_relaxed) == 16 && sq == 16 && off >= 0
            && TILE == 32 && g_bond_top;
    if (!on) {
        out.push_back(RegionRect());
        return false;
    }
    for (int z = 0; z < TILE; z += 16) {
        for (int x = 0; x < TILE; x += 16) {
            out.push_back(RegionRect{ x, z, x + 16, z + 16, 0 });
        }
    }
    const int o = ((off % 16) + 16) % 16;
    std::vector<int> cuts{ 0 };
    for (int c = o; c < TILE; c += 16) {
        if (c > 0) {
            cuts.push_back(c);
        }
    }
    cuts.push_back(TILE);
    for (size_t zi = 0; zi + 1 < cuts.size(); ++zi) {
        for (size_t xi = 0; xi + 1 < cuts.size(); ++xi) {
            out.push_back(RegionRect{ cuts[xi], cuts[zi], cuts[xi + 1], cuts[zi + 1], 1 });
        }
    }
    // HEIGHT BANDS (set_section_band, courses): each square cut into bands
    // of the section's plates, bottom up -- an edit bakes again only the
    // band it is in (and one next to it within reach).
    const int band = g_sec_band.load(std::memory_order_relaxed) * PLATES_PER_CELL;
    if (band > 0 && band < DEEP_SECTION_PLATES) {
        std::vector<RegionRect> sq;
        sq.swap(out);
        const int base = sy * DEEP_SECTION_PLATES;
        for (int y = base; y < base + DEEP_SECTION_PLATES; y += band) {
            for (RegionRect r : sq) {
                // The first band takes the guard plate under, the last the
                // one over (the sample's), so every plate is one band's.
                r.y0 = y == base ? INT_MIN : y;
                r.y1 = y + band >= base + DEEP_SECTION_PLATES ? INT_MAX : y + band;
                out.push_back(r);
            }
        }
    }
    return true;
}

/// THE SECTIONS' COLLIDER REGIONS KEPT (step 7): each region's boxes with
/// the hash of what its merge reads -- the cells and open air of its columns
/// and one stud round them, every plate -- used again while that is the
/// same. For the kept sections (sec_keep), SCACHE_MAX-ish at most.
struct SecBoxes {
    uint32_t field = 0;
    int y0 = 0, ysize = 0, lo = 0, hi = 0;
    std::vector<uint64_t> hash;
    std::vector<PackedFloat32Array> boxes;
    std::vector<int> cave;   ///< add_cave_boxes_rect's count, by region
};
struct SecBoxStore {
    std::mutex lock;
    std::unordered_map<uint64_t, std::shared_ptr<const SecBoxes>> m;
    std::atomic<int64_t> reused{ 0 }, made{ 0 };
};
static SecBoxStore *g_sboxes = new SecBoxStore();
static void sec_boxes_stats(Dictionary &d, bool reset) {
    d["sec_boxes_reused"] = g_sboxes->reused.load();
    d["sec_boxes_made"] = g_sboxes->made.load();
    if (reset) {
        g_sboxes->reused = 0;
        g_sboxes->made = 0;
    }
}

static int add_section_boxes_kept(const TileSample &s, uint64_t key, bool keep, PackedFloat32Array &boxes,
        PackedInt32Array &regions) {
    const int R = coll_region();
    std::vector<std::array<int, 2>> rects;
    for (int rz = 0; rz < TILE; rz += R) {
        for (int rx = 0; rx < TILE; rx += R) {
            rects.push_back({ rx, rz });
        }
    }
    const uint32_t field = field_serial();
    std::shared_ptr<const SecBoxes> was;
    if (keep) {
        std::lock_guard<std::mutex> lk(g_sboxes->lock);
        auto it = g_sboxes->m.find(key);
        if (it != g_sboxes->m.end()) {
            was = it->second;
        }
    }
    if (was && (was->field != field || was->y0 != s.y0 || was->ysize != s.ysize || was->lo != s.lo_owned()
            || was->hi != s.hi_owned() || was->hash.size() != rects.size())) {
        was = nullptr;
    }
    auto made = std::make_shared<SecBoxes>();
    made->field = field;
    made->y0 = s.y0;
    made->ysize = s.ysize;
    made->lo = s.lo_owned();
    made->hi = s.hi_owned();
    std::vector<uint8_t> col_open;
    bool any = false, any_done = false;
    std::vector<uint8_t> want;
    int n = 0;
    for (size_t i = 0; i < rects.size(); ++i) {
        const int rx = rects[i][0], rz = rects[i][1];
        H64 h;
        h.u64((uint64_t)R);
        const int x0 = std::max(rx - 1, -MARGIN), x1 = std::min(rx + R + 1, TILE + MARGIN);
        const int z0 = std::max(rz - 1, -MARGIN), z1 = std::min(rz + R + 1, TILE + MARGIN);
        for (int z = z0; z < z1; ++z) {
            for (int y = s.y0; y < s.y0 + s.ysize; ++y) {
                const size_t vi = (size_t)s.vidx(x0, y, z);
                h.bytes(&s.vox[vi], (size_t)(x1 - x0));
                h.bytes(&s.open[vi], (size_t)(x1 - x0));
            }
        }
        regions.push_back((int32_t)(boxes.size() / 6));
        if (was && was->hash[i] == h.h) {
            boxes.append_array(was->boxes[i]);
            made->boxes.push_back(was->boxes[i]);
            made->cave.push_back(was->cave[i]);
            n += was->cave[i];
            g_sboxes->reused.fetch_add(1);
        } else {
            if (!any_done) {
                any = cave_open_columns(s, true, col_open);
                any_done = true;
            }
            PackedFloat32Array mine;
            const int c = any ? add_cave_boxes_rect(s, mine, true, nullptr, col_open, want, rx, rz, R, R) : 0;
            boxes.append_array(mine);
            made->boxes.push_back(mine);
            made->cave.push_back(c);
            n += c;
            g_sboxes->made.fetch_add(1);
        }
        made->hash.push_back(h.h);
    }
    regions.push_back((int32_t)(boxes.size() / 6));
    if (keep) {
        std::shared_ptr<const SecBoxes> old;   // freed out of the lock
        std::lock_guard<std::mutex> lk(g_sboxes->lock);
        if (g_sboxes->m.size() > 2 * SCACHE_MAX && g_sboxes->m.find(key) == g_sboxes->m.end()) {
            g_sboxes->m.clear();
        }
        auto &slot = g_sboxes->m[key];
        old = slot;
        slot = made;
    }
    return n;
}

/// Kept regions for section (tx, sy, tz)? Round the eye: its tile and the
/// eight round it (the light centre), its section and one over and under
/// (the behind centre's plate) -- SCACHE_MAX of them, so a section edited
/// near the eye is never one the streaming round it pushed out (the light
/// ring by the behind band was ~75: a first shot's neighbour section baked
/// whole, 86 ms). No centre set (probes): every section with behind faces.
static bool sec_keep(int tx, int sy, int tz) {
    if (!BrickTerrain::behind_wanted(tx, sy, tz)) {
        return false;
    }
    const int cx = g_light_cx.load(std::memory_order_relaxed);
    if (cx == INT_MIN) {
        return true;
    }
    const int csy = floor_div(g_behind_cy.load(std::memory_order_relaxed), DEEP_SECTION_PLATES);
    return std::abs(tx - cx) <= 1 && std::abs(tz - g_light_cz.load(std::memory_order_relaxed)) <= 1
            && std::abs(sy - csy) <= 1;
}

static Dictionary build_section_impl(int tx, int sy, int tz, bool use_cache) {
    BrickMap overlay;
    t_bricks = &overlay;
    struct OverlayReset {
        ~OverlayReset() { t_bricks = nullptr; t_note_log = nullptr; t_rgn = RegionRect(); t_edge_reads = nullptr; }
    } overlay_reset;
    const uint64_t t0 = Time::get_singleton()->get_ticks_usec();
    const uint64_t cell_seq0 = cell_log_seq();   // before the sample (5c)
    const BrickSerials bricks0(tx, tz);   // and these
    Dictionary stage_ms;
    uint64_t ts = t0;
    auto stage = [&](const char *k) {
        stage_ms[k] = ms_since(ts);
        ts = Time::get_singleton()->get_ticks_usec();
    };
    TileSample s;
    PackedFloat32Array boxes;
    PackedInt32Array box_regions;
    int cave_boxes = 0;
    ColBands cols;
    struct ColsReset { ~ColsReset() { t_cols = nullptr; } } cols_reset;
    Dictionary out;
    std::vector<std::shared_ptr<const RegionOut>> use;
    std::vector<RegionRect> regs;
    const bool regioned = section_regions(regs, sy);
    int baked = 0, reused = 0, relit_n = 0;
    bool dark = false;
    const bool have = sample_section(tx, sy, tz, s);
    out["clear_epoch"] = brick::clear_epoch_now();   // after the sample
    if (have) {
        stage("sample");
        cols.make(s);
        t_cols = &cols;
        const std::vector<int32_t> owner((size_t)TILE * TILE, -1);
        const std::vector<Piece> pieces;
        const bool behind_baked = BrickTerrain::behind_wanted(tx, sy, tz);
        BondView bake_view(s, false);
        std::vector<BondRect> bake_memo((size_t)TILE * TILE * bake_view.c_n, BondRect{ 0, 0, 0, 0 });
        RectReads bake_rect_reads;
        t_view = &bake_view;
        t_rect_memo = &bake_memo;
        // What each memoised brick read past the sample, as the tiles keep
        // it: a region taking a brick from the memo notes its reads too.
        t_rect_reads = &bake_rect_reads;
        struct ViewReset { ~ViewReset() { t_view = nullptr; t_rect_memo = nullptr; t_rect_reads = nullptr; } } view_reset;
        // The crew's views for this bake: the behind rows, then the regions
        // (as build_tile_impl, 5d); off or one thread: all on this one.
        const bool on_crew = g_sec_crew.load(std::memory_order_relaxed);
        CrewViews crew;
        // The behind cells (the whole section's: the behind pass's mask reads
        // past a region), and each column's lowest and highest.
        std::vector<uint8_t> behind;
        int behind_lo = 0, behind_hi = -1;
        std::vector<int16_t> bcol_lo, bcol_hi;
        if (behind_baked) {
            if (on_crew) {
                exposed_brick_cells_crew(s, false, crew, behind, behind_lo, behind_hi);
            } else {
                exposed_brick_cells(s, false, behind, behind_lo, behind_hi);
            }
            bcol_lo.assign((size_t)SPAN * SPAN, INT16_MAX);
            bcol_hi.assign((size_t)SPAN * SPAN, INT16_MIN);
            for (int lz = -MARGIN; lz < TILE + MARGIN && behind_lo <= behind_hi; ++lz) {
                for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
                    const size_t ci = (size_t)TileSample::idx(lx, lz);
                    for (int yp = behind_lo; yp <= behind_hi; ++yp) {
                        if (behind[(size_t)s.vidx(lx, yp, lz)] != 0) {
                            bcol_lo[ci] = (int16_t)std::min<int>(bcol_lo[ci], yp);
                            bcol_hi[ci] = (int16_t)std::max<int>(bcol_hi[ci], yp);
                        }
                    }
                }
            }
            t_bcol_lo = &bcol_lo;
            t_bcol_hi = &bcol_hi;
        }
        struct BcolReset { ~BcolReset() { t_bcol_lo = nullptr; t_bcol_hi = nullptr; } } bcol_reset;
        stage("behind_cells");
        double ms_faces = 0.0, ms_behind = 0.0, ms_details = 0.0;
        // Each region's stage times (regions bake side by side), summed after.
        struct SecTimes {
            double faces = 0.0, behind = 0.0, details = 0.0;
        };
        auto bake_region = [&](const RegionRect &R, RegionOut &o, SecTimes &tm) {
            double &ms_faces = tm.faces, &ms_behind = tm.behind, &ms_details = tm.details;
            BrickMap unused_notes;   // t_bricks while notes are logged
            o.r = R;
            MeshBuf &m = o.main;
            t_bricks = &unused_notes;
            t_note_log = &o.notes;
            t_rgn = R;
            // The cells it reads past its sample (pattern bricks reaching into
            // the next tile): an edit there bakes it again (region_edge_hit).
            EdgeReads edge_reads;
            t_edge_reads = &edge_reads;
            uint64_t tr = Time::get_singleton()->get_ticks_usec();
            mask_faces(m, s, owner, pieces, g_field.seed, o.studs, o.stud_count);
            ms_faces += ms_since(tr);
            tr = Time::get_singleton()->get_ticks_usec();
            if (behind_baked && behind_lo <= behind_hi) {
                behind_mask(m, s, false, behind, behind_lo, behind_hi);
            }
            t_behind = nullptr;
            ms_behind += ms_since(tr);
            tr = Time::get_singleton()->get_ticks_usec();
            // The detail layer on the cave faces: the even squares' (they
            // cover the section once).
            if (g_edge_slopes && R.parity <= 0) {
                t_detail_gx0 = s.tx * TILE;
                t_detail_gz0 = s.tz * TILE;
                t_detail_c0 = R.y0 == INT_MIN ? INT_MIN : floor_div(R.y0, PLATES_PER_CELL);
                t_detail_c1 = R.y1 == INT_MAX ? INT_MAX : floor_div(R.y1 - 1, PLATES_PER_CELL);
                place_voxel_details(s, R.x0, R.z0, R.x1, R.z1, s.lo_owned(), s.hi_owned(), o.detail, nullptr);
                push_placed(o.detail, s.tx, s.tz, R.x0, R.z0, R.x1, R.z1,
                        std::max(s.lo_owned(), R.y0), std::min(s.hi_owned(), R.y1));
                t_detail_c0 = INT_MIN;
                t_detail_c1 = INT_MAX;
            }
            ms_details += ms_since(tr);
            t_note_log = nullptr;
            t_rgn = RegionRect();
            t_edge_reads = nullptr;
            o.edge_cols.clear();
            o.edge_box = { INT_MAX, INT_MAX, INT_MAX, INT_MIN, INT_MIN, INT_MIN };
            for (const auto &kv : edge_reads) {
                const int x = (int)(kv.first >> 32), z = (int)(int32_t)(uint32_t)(kv.first & 0xFFFFFFFF);
                o.edge_cols.push_back({ x, z, kv.second.first, kv.second.second });
                auto &b = o.edge_box;
                b[0] = std::min(b[0], x); b[1] = std::min(b[1], kv.second.first); b[2] = std::min(b[2], z);
                b[3] = std::max(b[3], x); b[4] = std::max(b[4], kv.second.second); b[5] = std::max(b[5], z);
            }
            split_faces_buf(m, 0, (uint8_t)MAT_GLASS, o.glass);
            split_faces_buf(m, 2, BEHIND_FACE, o.behind);
            o.ylo = 1e30f;
            o.yhi = -1e30f;
            for (const MeshBuf *b : { &o.main, &o.glass, &o.behind }) {
                const Vector3 *v = b->verts.ptr();
                for (int i = 0; i < b->verts.size(); ++i) {
                    o.ylo = std::min(o.ylo, v[i].y);
                    o.yhi = std::max(o.yhi, v[i].y);
                }
            }
        };
        // What each region read, hashed (the tiles' rule); kept regions
        // whose hash is the same are used again.
        const uint64_t skey = sec_key(tx, sy, tz);
        const bool keep = regioned && use_cache && sec_keep(tx, sy, tz);
        std::vector<std::shared_ptr<const RegionOut>> kept_r;
        if (keep) {
            sec_cache_get(skey, kept_r);
        }
        uint64_t global;
        {
            H64 g;
            g.u64(region_global_hash(tx, tz, behind_baked, false, 0));
            g.u64((uint64_t)(uint32_t)sy);
            g.u64(((uint64_t)(uint32_t)s.own_lo << 32) | (uint32_t)s.own_hi);
            global = g.h;
        }
        std::vector<std::shared_ptr<RegionOut>> outs(regs.size());
        use.assign(regs.size(), nullptr);
        std::vector<int> todo;   // the regions to bake now
        for (size_t i = 0; i < regs.size(); ++i) {
            uint64_t parts[5] = { 0, 0, 0, 0, 0 };
            const uint64_t geo = regioned ? region_geo_hash(parts, s, regs[i], pieces, owner,
                    behind_baked ? &behind : nullptr, cols, global, tx, tz,
                    behind_baked ? &bcol_lo : nullptr, behind_baked ? &bcol_hi : nullptr, bricks0) : 0;
            const bool edge_hit = keep && i < kept_r.size() && kept_r[i] && region_edge_hit(*kept_r[i]);
            if (keep && i < kept_r.size() && kept_r[i] && kept_r[i]->geo == geo && kept_r[i]->geo_ok && !edge_hit) {
                use[i] = kept_r[i];
                ++reused;
                continue;
            }
            if (keep && i < kept_r.size() && kept_r[i]) {
                for (int k = 0; k < 5; ++k) {
                    if (kept_r[i]->geo_parts[k] != parts[k]) {
                        g_scache->why[k].fetch_add(1);
                    }
                }
                if (edge_hit && kept_r[i]->geo == geo) {
                    g_scache->why[4].fetch_add(1);   // an edit past the edge, in reach
                }
            }
            auto o = std::make_shared<RegionOut>();
            o->geo = geo;
            memcpy(o->geo_parts, parts, sizeof(parts));
            o->geo_ok = regioned;
            o->edge_seq = cell_seq0;
            outs[i] = o;
            use[i] = o;
            todo.push_back((int)i);
            ++baked;
        }
        // The regions to bake, side by side, and the colliders beside them
        // (item 0), as build_tile_impl does (Docs/HandoffEditCells.md 5d):
        // each writes only its own RegionOut; a helper bakes with its own
        // view and memo -- the same answers. Joined below in region order:
        // the same bytes. Off (or one thread): one after another.
        double boxes_ms = 0.0;
        auto make_boxes = [&]() {
            const uint64_t tb = Time::get_singleton()->get_ticks_usec();
            // Colliders by collider region, a region whose cells are the
            // same keeping its boxes (step 7).
            cave_boxes = add_section_boxes_kept(s, skey, keep, boxes, box_regions);
            boxes_ms = ms_since(tb);
        };
        {
            std::vector<SecTimes> times(todo.size());
            const std::thread::id caller = std::this_thread::get_id();
            const std::vector<int16_t> *bl = t_bcol_lo, *bh = t_bcol_hi;
            const std::function<void(int)> one = [&](int item) {
                if (item == 0) {
                    make_boxes();
                    return;
                }
                const int k = item - 1;
                const int i = todo[(size_t)k];
                if (std::this_thread::get_id() == caller) {
                    bake_region(regs[(size_t)i], *outs[(size_t)i], times[(size_t)k]);
                    return;
                }
                CrewView &hv = crew.mine(s, false);
                if (hv.memo.empty()) {
                    hv.memo.assign((size_t)TILE * TILE * hv.view->c_n, BondRect{ 0, 0, 0, 0 });
                }
                t_cols = &cols;
                t_view = hv.view.get();
                t_rect_memo = &hv.memo;
                t_rect_reads = &hv.reads;
                t_bcol_lo = bl;
                t_bcol_hi = bh;
                bake_region(regs[(size_t)i], *outs[(size_t)i], times[(size_t)k]);
                t_cols = nullptr;
                t_view = nullptr;
                t_rect_memo = nullptr;
                t_rect_reads = nullptr;
                t_bcol_lo = nullptr;
                t_bcol_hi = nullptr;
                t_bricks = nullptr;
            };
            if (on_crew) {
                g_bake_crew->run((int)todo.size() + 1, one);
            } else {
                for (int item = 1; item <= (int)todo.size(); ++item) {
                    one(item);
                }
                one(0);
            }
            for (const SecTimes &tm : times) {
                ms_faces += tm.faces;
                ms_behind += tm.behind;
                ms_details += tm.details;
            }
        }
        t_bricks = &overlay;
        stage_ms["faces"] = ms_faces;
        stage_ms["behind"] = ms_behind + (double)stage_ms.get("behind_cells", 0.0);
        stage_ms["details"] = ms_details;
        stage("regions");
        for (const auto &r : use) {
            replay_notes(r->notes);
        }
        stage_ms["boxes"] = boxes_ms;   // beside the regions (in their wall time)
        ts = Time::get_singleton()->get_ticks_usec();

        // LIGHT: the regions baked now, and kept ones whose light the log
        // says changed (or not kept / lava near / their behind walks moved),
        // in one pass -- as build_tile_impl lights its regions.
        const bool sky = g_sky_light.load(std::memory_order_relaxed);
        const bool kept_light = light_kept_for(tx, tz);
        const bool lava = lava_near_regions(tx, tz, use);
        const uint64_t seq0 = light_log_seq();
        MeshBuf lm;
        PackedFloat32Array lstuds;
        LightSegs segs;
        segs.rec = regioned;
        std::vector<int> relit;
        for (size_t i = 0; i < use.size(); ++i) {
            const RegionOut &r = *use[i];
            segs.y_lo = std::min(segs.y_lo, r.ylo);
            segs.y_hi = std::max(segs.y_hi, r.yhi);
            const bool logged = g_kept_light.load(std::memory_order_relaxed);
            bool need = sky && (outs[i] != nullptr || !r.lit_logged || !logged || lava);
            if (sky && need && outs[i] == nullptr) {
                g_scache->why_light[0].fetch_add(1);
            }
            if (sky && !need && r.lit_box[0] <= r.lit_box[3]) {
                need = light_log_hit_reads(r.lit_seq, Vector3i(r.lit_box[0], r.lit_box[1], r.lit_box[2]),
                        Vector3i(r.lit_box[3], r.lit_box[4], r.lit_box[5]), r.lit_reads, tx * TILE, tz * TILE);
                if (need) {
                    g_scache->why_light[1].fetch_add(1);
                }
            }
            if (sky && !need && r.walk_box[0] <= r.walk_box[3]) {
                need = walk_changed(s, behind, r);
                if (need) {
                    g_scache->why_light[2].fetch_add(1);
                }
            }
            if (!need) {
                continue;
            }
            relit.push_back((int)i);
            segs.vseg.push_back(lm.verts.size());
            segs.sseg.push_back(lstuds.size() / std::max(stud_stride(), 1));
            for (const MeshBuf *b : { &r.main, &r.glass, &r.behind }) {
                lm.verts.append_array(b->verts);
                lm.normals.append_array(b->normals);
                lm.custom0.append_array(b->custom0);
            }
            lstuds.append_array(r.studs);
        }
        segs.vseg.push_back(lm.verts.size());
        segs.sseg.push_back(lstuds.size() / std::max(stud_stride(), 1));
        Dictionary sky_out;
        if (behind_baked) {
            t_behind = &behind;
        }
        sky_light_pass(lm, s, false, sky_out, &lstuds, &segs);
        t_behind = nullptr;
        {
            const uint8_t *lc = lm.custom0.ptr();
            const int SS = std::max(stud_stride(), 1);
            for (size_t k = 0; k < relit.size(); ++k) {
                const int i = relit[k];
                std::shared_ptr<RegionOut> o = outs[(size_t)i];
                if (!o) {
                    o = std::make_shared<RegionOut>(*use[(size_t)i]);
                    outs[(size_t)i] = o;
                    use[(size_t)i] = o;
                }
                int at = segs.vseg[k];
                int mi = 0;
                for (MeshBuf *b : { &o->main, &o->glass, &o->behind }) {
                    const int nv = b->verts.size();
                    if (nv > 0) {
                        uint8_t *dst = b->custom0.ptrw();
                        memcpy(dst, lc + (size_t)at * 4, (size_t)nv * 4);
                    }
                    std::vector<Vector3> &lp = o->lpts[mi++];
                    lp.clear();
                    if (segs.rec && segs.bq.size() >= (size_t)(at + nv)) {
                        const uint8_t *bc = b->custom0.ptr();
                        for (int j = 0; j < nv; ++j) {
                            if (bc[(size_t)j * 4 + 2] == BEHIND_FACE) {
                                lp.push_back(segs.bq[(size_t)(at + j)]);
                            }
                        }
                    }
                    at += nv;
                }
                o->lpts_ok = segs.rec && sky_out.has("sky_ms");
                const int s0 = segs.sseg[k], s1 = segs.sseg[k + 1];
                if (s1 > s0) {
                    float *dst = o->studs.ptrw();
                    memcpy(dst, lstuds.ptr() + (size_t)s0 * SS, (size_t)(s1 - s0) * SS * sizeof(float));
                }
                o->lit_kept = kept_light && !lava;
                o->lit_logged = g_kept_light.load(std::memory_order_relaxed) && !lava;
                o->lit_reads = k < segs.reads.size() ? segs.reads[k] : LightReads();
                o->lit_seq = seq0;
                o->lit_box = k < segs.box.size() ? segs.box[k] : std::array<int, 6>{ 0, 0, 0, -1, -1, -1 };
                o->dark = k < segs.dark.size() && segs.dark[k] != 0;
                walk_keep(*o, s, behind, segs, k);
            }
        }
        relit_n = (int)relit.size();
        t_bricks = nullptr;
        stage("light");
        stage_ms["light_overlay"] = (double)sky_out.get("sky_overlay_ms", 0.0);
        if (keep) {
            sec_cache_put(skey, use, cell_seq0);
        }
        out = sky_out;
        dark = segs.overlay_dark;
        if (behind_baked) {
            out["behind_baked"] = true;
        }
    }
    // Joined, in region order.
    MeshBuf jm, jg, jb;
    PackedFloat32Array studs;
    DetailBufs detail;
    int stud_count = 0;
    for (const auto &r : use) {
        join_mesh(jm, r->main);
        join_mesh(jg, r->glass);
        join_mesh(jb, r->behind);
        studs.append_array(r->studs);
        for (int k = 0; k < DK_COUNT; ++k) {
            detail[(size_t)k].append_array(r->detail[(size_t)k]);
        }
        stud_count += r->stud_count;
        dark = dark || r->dark;
    }
    if (have) {
        if (out.has("sky_dark")) {
            out["sky_dark"] = dark;
        }
        light_details(jm, detail);
        out["glass_mesh"] = jg.verts.is_empty() ? Array() : mesh_arrays(jg);
        out["behind_mesh"] = jb.verts.is_empty() ? Array() : mesh_arrays(jb);
        out["own_lo"] = s.own_lo;
        out["own_hi"] = s.own_hi;
    }
    // The keys TerrainTile reads, as build_section's.
    out["mesh"] = jm.verts.is_empty() ? Array() : mesh_arrays(jm);
    out["overlay_bricks"] = bricks_floats(overlay);
    t_bricks = nullptr;
    out["studs"] = studs;
    out["stud_stride"] = stud_stride();
    out["tufts"] = PackedFloat32Array();
    out["pebbles"] = PackedFloat32Array();
    for (int k = 0; k < DK_COUNT; ++k) {
        out[DETAIL_KEYS[k]] = detail[(size_t)k];
    }
    out["bricks"] = PackedFloat32Array();
    out["brick_count"] = 0;
    out["boxes"] = boxes;
    out["box_count"] = boxes.size() / 6;
    out["box_regions"] = box_regions;
    out["box_region_studs"] = coll_region();
    out["cave_box_count"] = cave_boxes;
    out["piece_count"] = 0;
    out["triangle_count"] = jm.indices.size() / 3;
    out["stud_count"] = stud_count;
    out["scatter_count"] = 0;
    g_scache->builds.fetch_add(1);
    g_scache->baked.fetch_add(baked);
    g_scache->kept.fetch_add(reused);
    g_scache->relit.fetch_add(relit_n);
    out["mesh_regions"] = (int)regs.size();
    out["regions_baked"] = baked;
    out["regions_kept"] = reused;
    out["regions_relit"] = relit_n;
    out["geo_hash"] = regioned ? (int64_t)tile_geo_hash(use) : (int64_t)0;
    stage("arrays_overlay");
    out["stage_ms"] = stage_ms;
    out["build_ms"] = (double)(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
    return out;
}

Dictionary BrickTerrain::build_section_uncached(int tx, int sy, int tz) {
    if (g_sec_region.load(std::memory_order_relaxed) != 16) {
        return build_section(tx, sy, tz);
    }
    return build_section_impl(tx, sy, tz, false);
}

void BrickTerrain::set_section_region(int studs) {
    g_sec_region.store(studs == 16 ? 16 : 0, std::memory_order_relaxed);
    sec_cache_clear();
    sec_boxes_clear();
}

int BrickTerrain::get_section_region() { return g_sec_region.load(std::memory_order_relaxed); }

static void sec_boxes_clear() {
    std::unordered_map<uint64_t, std::shared_ptr<const SecBoxes>> old;
    std::lock_guard<std::mutex> lk(g_sboxes->lock);
    old.swap(g_sboxes->m);
}

void BrickTerrain::set_section_band(int courses) {
    g_sec_band.store(courses > 0 ? courses : 0, std::memory_order_relaxed);
    sec_cache_clear();
}

// --- step 5c: light-only rewrites (Docs/HandoffEditCells.md 5c) ---------------

namespace {
std::atomic<int64_t> g_relight_calls{ 0 }, g_relight_fallbacks{ 0 }, g_relight_regions{ 0 },
        g_relight_lost{ 0 };
}

/// The attribute stream of `b` as the engine lays it out (RenderingServer's
/// _surface_set_data for a surface of mesh_arrays' arrays, uncompressed):
/// `layout` = stride, then the offsets of COLOR, TEX_UV, TEX_UV2, CUSTOM0
/// (-1: not in the format). False when an array the format has is missing.
static bool attribute_bytes(const MeshBuf &b, const PackedInt32Array &layout, PackedByteArray &out) {
    const int nv = b.verts.size();
    if (layout.size() < 5 || layout[0] <= 0) {
        return false;
    }
    const int stride = layout[0], oc = layout[1], ou = layout[2], ou2 = layout[3], oc0 = layout[4];
    if ((oc >= 0 && b.colours.size() != nv) || (ou >= 0 && b.uvs.size() != nv)
            || (ou2 >= 0 && b.uv2s.size() != nv) || (oc0 >= 0 && b.custom0.size() != nv * 4)) {
        return false;
    }
    out.resize((int64_t)nv * stride);
    uint8_t *w = out.ptrw();
    memset(w, 0, (size_t)nv * stride);
    const Color *co = b.colours.ptr();
    const Vector2 *uv = b.uvs.ptr();
    const Vector2 *uv2 = b.uv2s.ptr();
    const uint8_t *c0 = b.custom0.ptr();
    for (int i = 0; i < nv; ++i) {
        uint8_t *d = w + (size_t)i * stride;
        if (oc >= 0) {
            const Color &c = co[i];
            // As the engine does it: scaled, clamped, cut (not rounded).
            auto u8 = [](float f) -> uint8_t { return (uint8_t)std::clamp((double)f * 255.0, 0.0, 255.0); };
            const uint8_t c8[4] = { u8(c.r), u8(c.g), u8(c.b), u8(c.a) };
            memcpy(d + oc, c8, 4);
        }
        if (ou >= 0) {
            const float f[2] = { (float)uv[i].x, (float)uv[i].y };
            memcpy(d + ou, f, 8);
        }
        if (ou2 >= 0) {
            const float f[2] = { (float)uv2[i].x, (float)uv2[i].y };
            memcpy(d + ou2, f, 8);
        }
        if (oc0 >= 0) {
            memcpy(d + oc0, c0 + (size_t)i * 4, 4);
        }
    }
    return true;
}

Dictionary BrickTerrain::attribute_stream(const Array &arrays, const PackedInt32Array &layout) {
    Dictionary out;
    MeshBuf b;
    if (arrays.size() < Mesh::ARRAY_MAX) {
        return out;
    }
    b.verts.take(arrays[Mesh::ARRAY_VERTEX]);
    if (arrays[Mesh::ARRAY_COLOR].get_type() == Variant::PACKED_COLOR_ARRAY) {
        b.colours.take(arrays[Mesh::ARRAY_COLOR]);
    }
    if (arrays[Mesh::ARRAY_TEX_UV].get_type() == Variant::PACKED_VECTOR2_ARRAY) {
        b.uvs.take(arrays[Mesh::ARRAY_TEX_UV]);
    }
    if (arrays[Mesh::ARRAY_TEX_UV2].get_type() == Variant::PACKED_VECTOR2_ARRAY) {
        b.uv2s.take(arrays[Mesh::ARRAY_TEX_UV2]);
    }
    if (arrays[Mesh::ARRAY_CUSTOM0].get_type() == Variant::PACKED_BYTE_ARRAY) {
        b.custom0.take(arrays[Mesh::ARRAY_CUSTOM0]);
    }
    PackedByteArray bytes;
    out["ok"] = attribute_bytes(b, layout, bytes);
    out["bytes"] = bytes;
    return out;
}

/// A LIGHT-ONLY REWRITE of tile (tx, tz): its kept regions (5a) whose light
/// the log says changed lit again from the kept light, handed back as the
/// joined surfaces' attribute streams (`layout`, attribute_bytes), the studs,
/// the overlay's bricks and the light keys -- what a full bake would give for
/// them, with no sample and no mesh made. "fallback" (why) when it cannot:
/// regions or kept light off, the tile not kept, lava, a region lit before 5c.
/// Are two bakes of a region the same but for their light (CUSTOM0 bytes
/// 1 and 3, the studs' floats 16-17)? Its overlay notes may differ: a light
/// rewrite hands the overlay over whole.
static bool same_but_light(const RegionOut &a, const RegionOut &b) {
    if (&a == &b) {
        return true;
    }
    auto same_mesh = [](const MeshBuf &x, const MeshBuf &y) -> bool {
        const int n = x.verts.size();
        if (n != y.verts.size() || x.indices != y.indices || x.verts != y.verts || x.normals != y.normals
                || x.colours != y.colours || x.uvs != y.uvs || x.uv2s != y.uv2s || x.custom0.size() != y.custom0.size()) {
            return false;
        }
        const uint8_t *p = x.custom0.ptr(), *q = y.custom0.ptr();
        for (int i = 0; i < n; ++i) {
            if (p[(size_t)i * 4] != q[(size_t)i * 4] || p[(size_t)i * 4 + 2] != q[(size_t)i * 4 + 2]) {
                return false;
            }
        }
        return true;
    };
    if (!same_mesh(a.main, b.main) || !same_mesh(a.glass, b.glass) || !same_mesh(a.behind, b.behind)) {
        return false;
    }
    if (a.tufts != b.tufts || a.pebbles != b.pebbles || a.bricks != b.bricks) {
        return false;
    }
    // Instances with their light (stride 20: floats 16-17): all but that.
    auto same_lit = [](const PackedFloat32Array &x, const PackedFloat32Array &y) -> bool {
        if (x.size() != y.size()) {
            return false;
        }
        const int SS = std::max(stud_stride(), 1);
        const float *p = x.ptr(), *q = y.ptr();
        for (int i = 0; i < x.size(); ++i) {
            const int f = i % SS;
            if ((SS != 20 || (f != 16 && f != 17)) && p[i] != q[i]) {
                return false;
            }
        }
        return true;
    };
    if (!same_lit(a.studs, b.studs)) {
        return false;
    }
    for (int k = 0; k < DK_COUNT; ++k) {
        if (!same_lit(a.detail[(size_t)k], b.detail[(size_t)k])) {
            return false;
        }
    }
    return true;
}

/// A MeshBuf of mesh arrays (attribute_bytes' input).
static void meshbuf_of(const Array &arrays, MeshBuf &b) {
    if (arrays.size() < Mesh::ARRAY_MAX) {
        return;
    }
    b.verts.take(arrays[Mesh::ARRAY_VERTEX]);
    b.colours.take(arrays[Mesh::ARRAY_COLOR]);
    b.uvs.take(arrays[Mesh::ARRAY_TEX_UV]);
    b.uv2s.take(arrays[Mesh::ARRAY_TEX_UV2]);
    b.custom0.take(arrays[Mesh::ARRAY_CUSTOM0]);
}

namespace {
std::atomic<int64_t> g_relight_rebakes{ 0 }, g_relight_rebake_light{ 0 };
}

/// relight_tile when what a region reads changed: build_tile (the kept
/// regions used, the changed ones baked again). Every region baked again the
/// kept one but for its light: the light-only result (as relight_tile's),
/// else "full": the bake, for the streamer to draw as an edit's refresh.
/// Either way the bake is "full" too (its boxes are checked by the tile).
static Dictionary relight_rebake(int tx, int tz, const std::vector<std::shared_ptr<const RegionOut>> &was,
        const PackedInt32Array &layout, const char *why, uint64_t t0) {
    g_relight_rebakes.fetch_add(1);
    Dictionary full = build_tile_impl(tx, tz, true);
    std::vector<std::shared_ptr<const RegionOut>> after;
    region_cache_get(tx, tz, after);
    Dictionary out;
    out["full"] = full;
    out["rebaked"] = String(why);
    bool same = after.size() == was.size() && (int64_t)full.get("geo_hash", (int64_t)0) == (int64_t)tile_geo_hash(after);
    for (size_t i = 0; same && i < after.size(); ++i) {
        same = after[i] && was[i] && same_but_light(*was[i], *after[i]);
    }
    if (same) {
        MeshBuf jm, jg, jb, ju;
        meshbuf_of(full.get("mesh", Array()), jm);
        meshbuf_of(full.get("glass_mesh", Array()), jg);
        meshbuf_of(full.get("behind_mesh", Array()), jb);
        meshbuf_of(full.get("under_mesh", Array()), ju);
        PackedByteArray am, ag, ab, au;
        if ((jm.verts.size() > 0 && !attribute_bytes(jm, layout, am))
                || (jg.verts.size() > 0 && !attribute_bytes(jg, layout, ag))
                || (jb.verts.size() > 0 && !attribute_bytes(jb, layout, ab))
                || (ju.verts.size() > 0 && !attribute_bytes(ju, layout, au))) {
            same = false;
        } else {
            g_relight_rebake_light.fetch_add(1);
            for (const char *k : { "sky_dark", "sky_kept", "light_lo", "light_hi", "studs", "stud_stride", "overlay_bricks" }) {
                if (full.has(k)) {
                    out[k] = full[k];
                }
            }
            for (int k = 0; k < DK_COUNT; ++k) {
                out[DETAIL_KEYS[k]] = full.get(DETAIL_KEYS[k], PackedFloat32Array());
            }
            out["attr_mesh"] = am;
            out["attr_glass"] = ag;
            out["attr_behind"] = ab;
            out["attr_under"] = au;
            out["verts_mesh"] = jm.verts.size();
            out["verts_glass"] = jg.verts.size();
            out["verts_behind"] = jb.verts.size();
            out["verts_under"] = ju.verts.size();
            out["geo_hash"] = full.get("geo_hash", (int64_t)0);
            // The tile drawn has the old regions' number.
            out["geo_hash_was"] = (int64_t)tile_geo_hash(was);
            out["regions_relit"] = full.get("regions_relit", 0);
        }
    }
    out["relight_ms"] = (double)(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
    return out;
}

/// A LIGHT-ONLY REWRITE OF A DEEP SECTION (Docs/HandoffEditCells.md 7, the
/// tiles' 5c by its third path): the section baked from its kept regions --
/// only those whose reads changed baked again, those the light's log names
/// relit -- and, when every region came out the kept one but for its light,
/// handed back as the joined surfaces' attribute streams (`layout`), studs,
/// detail pieces, overlay bricks and light keys: what TerrainTile.apply_light
/// writes over the section drawn (no mesh made, no collider). Else "full":
/// the bake, for terrain_deep to draw as an edit's refresh ("fallback_why"
/// too when nothing was kept to relight from: regions or kept light off, the
/// section not kept).
Dictionary BrickTerrain::relight_section(int tx, int sy, int tz, const PackedInt32Array &layout) {
    const uint64_t t0 = Time::get_singleton()->get_ticks_usec();
    Dictionary out;
    // Nothing kept to relight from: the bake itself, as "full" (terrain_deep
    // draws it as a refresh -- no second round trip for the bake).
    auto fall = [&](const char *why) -> Dictionary {
        Dictionary f;
        f["full"] = BrickTerrain::build_section(tx, sy, tz);
        f["fallback_why"] = String(why);
        return f;
    };
    if (!g_sky_light.load(std::memory_order_relaxed)) {
        return fall("sky light off");
    }
    if (g_sec_region.load(std::memory_order_relaxed) != 16) {
        return fall("regions off");
    }
    if (!g_kept_light.load(std::memory_order_relaxed) || !light_kept_for(tx, tz)) {
        return fall("light not kept");
    }
    if (!sec_keep(tx, sy, tz)) {
        return fall("section not kept");
    }
    const uint64_t skey = sec_key(tx, sy, tz);
    std::vector<std::shared_ptr<const RegionOut>> was;
    sec_cache_get(skey, was);
    if (was.empty()) {
        return fall("section not kept");
    }
    for (const auto &r : was) {
        if (!r || !r->geo_ok) {
            return fall("region not kept");
        }
    }
    Dictionary full = build_section_impl(tx, sy, tz, true);
    std::vector<std::shared_ptr<const RegionOut>> after;
    sec_cache_get(skey, after);
    out["full"] = full;
    bool same = after.size() == was.size() && (int64_t)full.get("geo_hash", (int64_t)0) == (int64_t)tile_geo_hash(after);
    for (size_t i = 0; same && i < after.size(); ++i) {
        same = after[i] && was[i] && same_but_light(*was[i], *after[i]);
    }
    if (same) {
        MeshBuf jm, jg, jb;
        meshbuf_of(full.get("mesh", Array()), jm);
        meshbuf_of(full.get("glass_mesh", Array()), jg);
        meshbuf_of(full.get("behind_mesh", Array()), jb);
        PackedByteArray am, ag, ab;
        if ((jm.verts.size() > 0 && !attribute_bytes(jm, layout, am))
                || (jg.verts.size() > 0 && !attribute_bytes(jg, layout, ag))
                || (jb.verts.size() > 0 && !attribute_bytes(jb, layout, ab))) {
            same = false;
        } else {
            for (const char *k : { "sky_dark", "sky_kept", "light_lo", "light_hi", "studs", "stud_stride", "overlay_bricks" }) {
                if (full.has(k)) {
                    out[k] = full[k];
                }
            }
            for (int k = 0; k < DK_COUNT; ++k) {
                out[DETAIL_KEYS[k]] = full.get(DETAIL_KEYS[k], PackedFloat32Array());
            }
            out["attr_mesh"] = am;
            out["attr_glass"] = ag;
            out["attr_behind"] = ab;
            out["verts_mesh"] = jm.verts.size();
            out["verts_glass"] = jg.verts.size();
            out["verts_behind"] = jb.verts.size();
            out["geo_hash"] = full.get("geo_hash", (int64_t)0);
            // The section drawn has the kept regions' number from before.
            out["geo_hash_was"] = (int64_t)tile_geo_hash(was);
            out["regions_relit"] = full.get("regions_relit", 0);
        }
    }
    out["relight_ms"] = (double)(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
    return out;
}

Dictionary BrickTerrain::relight_tile(int tx, int tz, const PackedInt32Array &layout) {
    const uint64_t t0 = Time::get_singleton()->get_ticks_usec();
    Dictionary out;
    g_relight_calls.fetch_add(1);
    auto fall = [&](const char *why) -> Dictionary {
        g_relight_fallbacks.fetch_add(1);
        Dictionary f;
        f["fallback"] = String(why);
        return f;
    };
    if (!g_sky_light.load(std::memory_order_relaxed)) {
        return fall("sky light off");
    }
    std::vector<RegionRect> regs;
    if (!tile_regions(regs)) {
        return fall("regions off");
    }
    if (!g_kept_light.load(std::memory_order_relaxed) || !light_kept_for(tx, tz)) {
        return fall("light not kept");
    }
    std::vector<std::shared_ptr<const RegionOut>> was;
    uint64_t geo_seq = 0;
    region_cache_get(tx, tz, was, &geo_seq);
    if (was.size() < regs.size()) {
        return fall("not kept");   // (more: a tall tile's, cut by height; each knows its rect)
    }
    for (const auto &r : was) {
        if (!r || !r->geo_ok || !r->lpts_ok) {
            return fall("region not kept");
        }
    }
    // Lava within reach: block light, filled from the sample's grid -- every
    // region lit again, as the full bake lights them then (the sample made
    // below). Lava further off reaches none of them (lava_near_regions, 5d).
    const bool lava = lava_near_regions(tx, tz, was);
    std::vector<std::shared_ptr<const RegionOut>> use = was;
    const uint64_t seq0 = light_log_seq();

    // Which regions to light again: as build_tile_impl picks them (no region
    // is new; the kept light is on, no lava).
    std::vector<uint8_t> need(use.size(), 0);
    for (size_t i = 0; i < use.size(); ++i) {
        const RegionOut &r = *use[i];
        bool n = !r.lit_logged || lava;
        if (!n && r.lit_box[0] <= r.lit_box[3]) {
            n = light_log_hit_reads(r.lit_seq, Vector3i(r.lit_box[0], r.lit_box[1], r.lit_box[2]),
                    Vector3i(r.lit_box[3], r.lit_box[4], r.lit_box[5]), r.lit_reads, tx * TILE, tz * TILE);
        }
        need[i] = n ? 1 : 0;
    }
    // WHAT THE REGIONS READ, AGAIN, when a cell near the tile was edited
    // since they were last checked: everything a region's bake reads is
    // within REACH studs of the tile (its sample's margin, a brick crossing
    // it, an odd course's square cut by the tile edge -- 15 studs into the
    // next tile). Then the sample is made and every region's hash is
    // compared, as the full bake does: one differs and the tile is baked
    // whole. Its behind walks too (walk_hash): those that changed are walked
    // again (WALK MODE: every relit region lit as the full bake lights it).
    // Else each behind vertex reads its light where its last walk ended
    // (RegionOut::lpts), no sample made.
    constexpr int REACH = 18;
    const bool near = lava || cell_log_hit(geo_seq, Vector3i(tx * TILE - REACH, INT_MIN, tz * TILE - REACH),
            Vector3i(tx * TILE + TILE - 1 + REACH, INT_MAX, tz * TILE + TILE - 1 + REACH));
    TileSample s;
    std::vector<uint8_t> behind;
    uint64_t new_geo_seq = geo_seq;
    bool walk_mode = false;
    const char *geo_why = nullptr;   // a region's hash differs (why)
    bool has_behind = false;
    double sample_ms = 0.0;
    if (near) {
        const uint64_t ts = Time::get_singleton()->get_ticks_usec();
        new_geo_seq = cell_log_seq();
        const BrickSerials bricks0(tx, tz);
        const std::shared_ptr<const brick::TilePack> packed = brick::packed_tile(tx, tz, s);
        const std::vector<Piece> &pieces = packed->pieces;
        ColBands cols;
        cols.make(s);
        t_cols = &cols;
        struct ColsReset { ~ColsReset() { t_cols = nullptr; } } cols_reset;
        const bool tops_view = !pieces.empty();
        BondView view(s, tops_view);
        std::vector<BondRect> memo((size_t)TILE * TILE * view.c_n, BondRect{ 0, 0, 0, 0 });
        t_view = &view;
        t_rect_memo = &memo;
        struct ViewReset { ~ViewReset() { t_view = nullptr; t_rect_memo = nullptr; } } view_reset;
        const bool behind_baked = behind_tile(tx, tz);
        std::vector<int16_t> bcol_lo, bcol_hi;
        if (behind_baked) {
            int behind_lo = 0, behind_hi = -1;
            CrewViews crew;
            exposed_brick_cells_crew(s, tops_view, crew, behind, behind_lo, behind_hi);
            bcol_lo.assign((size_t)SPAN * SPAN, INT16_MAX);
            bcol_hi.assign((size_t)SPAN * SPAN, INT16_MIN);
            for (int lz = -MARGIN; lz < TILE + MARGIN && behind_lo <= behind_hi; ++lz) {
                for (int lx = -MARGIN; lx < TILE + MARGIN; ++lx) {
                    const size_t ci = (size_t)TileSample::idx(lx, lz);
                    for (int yp = behind_lo; yp <= behind_hi; ++yp) {
                        if (behind[(size_t)s.vidx(lx, yp, lz)] != 0) {
                            bcol_lo[ci] = (int16_t)std::min<int>(bcol_lo[ci], yp);
                            bcol_hi[ci] = (int16_t)std::max<int>(bcol_hi[ci], yp);
                        }
                    }
                }
            }
        }
        const uint8_t mat0 = pieces.empty() ? (uint8_t)0 : (uint8_t)pieces.back().mat;
        const uint64_t global = region_global_hash(tx, tz, behind_baked, tops_view, mat0);
        for (size_t i = 0; i < use.size(); ++i) {
            uint64_t parts[5] = { 0, 0, 0, 0, 0 };
            const uint64_t geo = region_geo_hash(parts, s, use[i]->r, pieces, packed->owner,
                    behind_baked ? &behind : nullptr, cols, global, tx, tz,
                    behind_baked ? &bcol_lo : nullptr, behind_baked ? &bcol_hi : nullptr, bricks0);
            if (geo == use[i]->geo && region_edge_hit(*use[i])) {
                geo_why = "edge reads";
                break;
            }
            if (geo != use[i]->geo) {
                static const char *WHY[5] = { "global", "cells", "behind cells", "pieces", "edge serials" };
                geo_why = "other";
                for (int k = 0; k < 5; ++k) {
                    if (parts[k] != use[i]->geo_parts[k]) {
                        geo_why = WHY[k];
                        break;
                    }
                }
                break;
            }
            const RegionOut &r = *use[i];
            if (walk_changed(s, behind, r)) {
                need[i] = 1;
            }
        }
        // The sample in hand: every relit region lit exactly as the full bake
        // lights it (its behind vertices walked through the behind cells).
        walk_mode = true;
        has_behind = behind_baked;
        sample_ms = (double)(Time::get_singleton()->get_ticks_usec() - ts) / 1000.0;
    }
    if (geo_why != nullptr) {
        // What a region reads changed: the bake itself (kept regions used,
        // the changed ones baked again) -- and if every region it made again
        // is the kept one but for its light, the light alone is handed back.
        return relight_rebake(tx, tz, was, layout, geo_why, t0);
    }
    s.tx = tx;
    s.tz = tz;

    MeshBuf lm;
    PackedFloat32Array lstuds;
    LightSegs segs;
    segs.rec = true;
    std::vector<int> relit;
    for (size_t i = 0; i < use.size(); ++i) {
        const RegionOut &r = *use[i];
        segs.y_lo = std::min(segs.y_lo, r.ylo);
        segs.y_hi = std::max(segs.y_hi, r.yhi);
        if (!need[i]) {
            continue;
        }
        relit.push_back((int)i);
        segs.vseg.push_back(lm.verts.size());
        segs.sseg.push_back(lstuds.size() / std::max(stud_stride(), 1));
        int mi = 0;
        for (const MeshBuf *b : { &r.main, &r.glass, &r.behind }) {
            const int at = lm.verts.size();
            lm.verts.append_array(b->verts);
            lm.normals.append_array(b->normals);
            lm.custom0.append_array(b->custom0);
            const std::vector<Vector3> &lp = r.lpts[mi++];
            if (walk_mode) {
                continue;   // walked again from the vertices themselves
            }
            // Each behind vertex where its light was read (LightSegs::rec).
            const uint8_t *bc = b->custom0.ptr();
            Vector3 *vw = lm.verts.ptrw() + at;
            size_t k = 0;
            for (int j = 0; j < b->verts.size(); ++j) {
                if (bc[(size_t)j * 4 + 2] == BEHIND_FACE) {
                    if (k >= lp.size()) {
                        return fall("light points");
                    }
                    vw[j] = lp[k++];
                }
            }
            if (k != lp.size()) {
                return fall("light points");
            }
        }
        lstuds.append_array(r.studs);
    }
    segs.vseg.push_back(lm.verts.size());
    segs.sseg.push_back(lstuds.size() / std::max(stud_stride(), 1));

    // The overlay's bricks, every region's notes in order, lit with them.
    BrickMap overlay;
    t_bricks = &overlay;
    struct OverlayReset { ~OverlayReset() { t_bricks = nullptr; } } overlay_reset;
    for (const auto &r : use) {
        replay_notes(r->notes);
    }
    Dictionary sky_out;
    const std::vector<uint8_t> *behind_was = t_behind;
    t_behind = walk_mode && has_behind ? &behind : nullptr;
    sky_light_pass(lm, s, true, sky_out, &lstuds, &segs);
    t_behind = behind_was;
    t_bricks = nullptr;

    // Each relit region's light into a copy of it (and, walked again, its
    // walks); a suspect one whose walks held, its walk number moved on.
    {
        const uint8_t *lc = lm.custom0.ptr();
        const int SS = std::max(stud_stride(), 1);
        for (size_t k = 0; k < relit.size(); ++k) {
            const int i = relit[k];
            auto o = std::make_shared<RegionOut>(*use[(size_t)i]);
            int at = segs.vseg[k];
            int mi = 0;
            for (MeshBuf *b : { &o->main, &o->glass, &o->behind }) {
                const int nv = b->verts.size();
                if (nv > 0) {
                    memcpy(b->custom0.ptrw(), lc + (size_t)at * 4, (size_t)nv * 4);
                }
                if (walk_mode) {
                    std::vector<Vector3> &lp = o->lpts[mi];
                    lp.clear();
                    const uint8_t *bc = b->custom0.ptr();
                    for (int j = 0; j < nv && segs.bq.size() >= (size_t)(at + nv); ++j) {
                        if (bc[(size_t)j * 4 + 2] == BEHIND_FACE) {
                            lp.push_back(segs.bq[(size_t)(at + j)]);
                        }
                    }
                }
                ++mi;
                at += nv;
            }
            const int s0 = segs.sseg[k], s1 = segs.sseg[k + 1];
            if (s1 > s0) {
                memcpy(o->studs.ptrw(), lstuds.ptr() + (size_t)s0 * SS, (size_t)(s1 - s0) * SS * sizeof(float));
            }
            o->lit_kept = !lava;
            o->lit_logged = !lava;
            o->lit_reads = k < segs.reads.size() ? segs.reads[k] : LightReads();
            o->lit_seq = seq0;
            o->lit_box = k < segs.box.size() ? segs.box[k] : std::array<int, 6>{ 0, 0, 0, -1, -1, -1 };
            o->dark = k < segs.dark.size() && segs.dark[k] != 0;
            if (walk_mode) {
                walk_keep(*o, s, behind, segs, k);
            }
            use[(size_t)i] = o;
        }
    }
    const bool changed = !relit.empty() || new_geo_seq != geo_seq;
    const bool kept = !changed || region_cache_swap(tx, tz, was, use, new_geo_seq);
    if (!kept) {
        g_relight_lost.fetch_add(1);
    }
    g_relight_regions.fetch_add((int64_t)relit.size());

    // Joined, in region order, as build_tile_impl joins them.
    MeshBuf jm, jg, jb;
    PackedFloat32Array studs;
    DetailBufs detail;
    bool dark = segs.overlay_dark;
    for (const auto &r : use) {
        join_mesh(jm, r->main);
        join_mesh(jg, r->glass);
        join_mesh(jb, r->behind);
        studs.append_array(r->studs);
        for (int k = 0; k < DK_COUNT; ++k) {
            detail[(size_t)k].append_array(r->detail[(size_t)k]);
        }
        dark = dark || r->dark;
    }
    // The detail layer's pieces take the light of the joined mesh (as the
    // bake's light_details).
    light_details(jm, detail);
    for (int k = 0; k < DK_COUNT; ++k) {
        out[DETAIL_KEYS[k]] = detail[(size_t)k];
    }
    // The underground part split off as the bake splits it (geometry only:
    // the same vertices in the same order as the node drawn).
    MeshBuf ju;
    split_under(jm, jg, ju);
    PackedByteArray am, ag, ab, au;
    if ((jm.verts.size() > 0 && !attribute_bytes(jm, layout, am))
            || (jg.verts.size() > 0 && !attribute_bytes(jg, layout, ag))
            || (jb.verts.size() > 0 && !attribute_bytes(jb, layout, ab))
            || (ju.verts.size() > 0 && !attribute_bytes(ju, layout, au))) {
        return fall("layout");
    }
    for (const Variant &k : sky_out.keys()) {
        out[k] = sky_out[k];
    }
    if (sky_out.has("sky_dark")) {
        out["sky_dark"] = dark;
    }
    out["attr_mesh"] = am;
    out["attr_glass"] = ag;
    out["attr_behind"] = ab;
    out["attr_under"] = au;
    out["verts_mesh"] = jm.verts.size();
    out["verts_glass"] = jg.verts.size();
    out["verts_behind"] = jb.verts.size();
    out["verts_under"] = ju.verts.size();
    out["studs"] = studs;
    out["stud_stride"] = stud_stride();
    out["overlay_bricks"] = bricks_floats(overlay);
    out["geo_hash"] = (int64_t)tile_geo_hash(use);
    out["regions_relit"] = (int)relit.size();
    out["walked"] = walk_mode;
    out["sampled"] = near;
    out["sample_ms"] = sample_ms;
    out["cache_kept"] = kept;
    out["relight_ms"] = (double)(Time::get_singleton()->get_ticks_usec() - t0) / 1000.0;
    return out;
}

/// The kept regions of (tx, tz) joined: each surface's vertices and indices
/// (the bench's check that a light-only tile's geometry is a fresh bake's).
void BrickTerrain::set_edge_serials(bool on) {
    g_edge_serials.store(on, std::memory_order_relaxed);
    region_cache_clear();
}

void BrickTerrain::set_section_crew(bool on) {
    g_sec_crew.store(on, std::memory_order_relaxed);
}

void BrickTerrain::set_walk_cells(bool on) {
    g_walk_cells.store(on, std::memory_order_relaxed);
    region_cache_clear();
    sec_cache_clear();
}

Array BrickTerrain::kept_tile_geometry(int tx, int tz) {
    std::vector<std::shared_ptr<const RegionOut>> use;
    region_cache_get(tx, tz, use);
    MeshBuf jm, jg, jb;
    for (const auto &r : use) {
        if (!r) {
            return Array();
        }
        join_mesh(jm, r->main);
        join_mesh(jg, r->glass);
        join_mesh(jb, r->behind);
    }
    // ...the underground part split off as the bake splits it (last).
    MeshBuf ju;
    split_under(jm, jg, ju);
    Array out;
    for (const MeshBuf *b : { &jm, &jg, &jb, &ju }) {
        out.push_back(b->verts);
        out.push_back(b->indices);
    }
    return out;
}

Dictionary BrickTerrain::relight_stats(bool reset) {
    Dictionary d;
    d["relight_calls"] = g_relight_calls.load();
    d["relight_fallbacks"] = g_relight_fallbacks.load();
    d["relight_regions"] = g_relight_regions.load();
    d["relight_lost"] = g_relight_lost.load();
    d["relight_rebakes"] = g_relight_rebakes.load();
    d["relight_rebake_light"] = g_relight_rebake_light.load();
    if (reset) {
        g_relight_calls = 0;
        g_relight_fallbacks = 0;
        g_relight_regions = 0;
        g_relight_lost = 0;
        g_relight_rebakes = 0;
        g_relight_rebake_light = 0;
    }
    return d;
}

// --- the audit (probes; Docs/MineWorld.md 20) ----------------------------------------
//
// Is every face of an owned solid cell that open air can see covered by a
// triangle of the FLAT mesh (the far one; the chamfered one is
// bevel_gap_probe's), and does no collider box hold open air? Both are the
// field against what build_tile hands out, so a mesher or collider shortcut
// that leaves a face out ("see-through") or collides where nothing is drawn
// ("an invisible wall") shows as a count.
Dictionary BrickTerrain::audit_tile(int tx, int tz, int sy) {
    TileSample s;
    Dictionary d;
    const bool section = sy != INT32_MIN;
    if (section) {
        if (!sample_section(tx, sy, tz, s)) {
            return Dictionary();
        }
        d = build_section(tx, sy, tz);
    } else {
        sample_tile(g_field, tx, tz, s);
        d = build_tile(tx, tz);
    }

    // Unit faces the mesh covers: (axis, sign, plane, u, v) in cells.
    auto fkey = [](int axis, int sgn, int plane, int u, int v) -> int64_t {
        return ((int64_t)(axis * 2 + (sgn > 0 ? 1 : 0)) << 56)
                | ((int64_t)(plane + 4096) << 40) | ((int64_t)(u + 4096) << 24)
                | (int64_t)(v + (1 << 23));
    };
    std::set<int64_t> covered;
    // Glass faces are split into their own mesh (blended): they cover too
    // (Crystal Caves have glass, TerrainGen2.md 12).
    // The underground part (B1, Docs/TerrainVisibility.md) is the same mesh cut in two.
    for (const char *mesh_key : { "mesh", "glass_mesh", "under_mesh" }) {
    const Array mesh = d.get(mesh_key, Array());
    if (mesh.size() > Mesh::ARRAY_INDEX) {
        const PackedVector3Array verts = mesh[Mesh::ARRAY_VERTEX];
        const PackedVector3Array norms = mesh[Mesh::ARRAY_NORMAL];
        const PackedInt32Array idx = mesh[Mesh::ARRAY_INDEX];
        for (int t = 0; t + 2 < idx.size(); t += 3) {
            const Vector3 a = verts[idx[t]], b = verts[idx[t + 1]], c = verts[idx[t + 2]];
            const Vector3 n = norms[idx[t]];
            int axis = 0;
            float big = std::fabs(n.x);
            if (std::fabs(n.y) > big) { axis = 1; big = std::fabs(n.y); }
            if (std::fabs(n.z) > big) { axis = 2; big = std::fabs(n.z); }
            if (big < 0.99f) {
                continue;
            }
            const int sgn = n[axis] > 0.0f ? 1 : -1;
            const int ua = axis == 0 ? 2 : 0;
            const int va = axis == 1 ? 2 : 1;
            const float ps = axis == 1 ? PLATE_M : STUD_M;
            const float us = STUD_M;
            const float vs = axis == 1 ? STUD_M : PLATE_M;
            const float pf = a[axis] / ps;
            const int plane = (int)std::lround(pf);
            if (std::fabs(pf - (float)plane) > 1e-3f) {
                continue;   // off the grid (a skirt, a lip's foot)
            }
            const float au = a[ua] / us, av = a[va] / vs;
            const float bu = b[ua] / us, bv = b[va] / vs;
            const float cu = c[ua] / us, cv = c[va] / vs;
            const int u0 = (int)std::floor(std::min({ au, bu, cu }));
            const int u1 = (int)std::ceil(std::max({ au, bu, cu }));
            const int v0 = (int)std::floor(std::min({ av, bv, cv }));
            const int v1 = (int)std::ceil(std::max({ av, bv, cv }));
            const float area = (bu - au) * (cv - av) - (cu - au) * (bv - av);
            if (std::fabs(area) < 1e-6f) {
                continue;
            }
            for (int v = v0; v < v1; ++v) {
                for (int u = u0; u < u1; ++u) {
                    const float pu = (float)u + 0.5f, pv = (float)v + 0.5f;
                    const float w0 = ((bu - pu) * (cv - pv) - (cu - pu) * (bv - pv)) / area;
                    const float w1 = ((cu - pu) * (av - pv) - (au - pu) * (cv - pv)) / area;
                    const float w2 = 1.0f - w0 - w1;
                    if (w0 >= -1e-4f && w1 >= -1e-4f && w2 >= -1e-4f) {
                        covered.insert(fkey(axis, sgn, plane, u, v));
                    }
                }
            }
        }
    }
    }

    static const int DIRS[6][3] = {
        { -1, 0, 0 }, { 1, 0, 0 }, { 0, -1, 0 }, { 0, 1, 0 }, { 0, 0, -1 }, { 0, 0, 1 }
    };
    int exposed = 0, undrawn = 0;
    PackedInt32Array undrawn_dir;
    undrawn_dir.resize(6);
    for (int k = 0; k < 6; ++k) {
        undrawn_dir[k] = 0;
    }
    Array examples;
    const int lo = s.lo_owned(), hi = s.hi_owned();
    for (int lz = 0; lz < TILE; ++lz) {
        for (int lx = 0; lx < TILE; ++lx) {
            for (int yp = lo; yp < hi; ++yp) {
                if (!s.solid(lx, yp, lz)) {
                    continue;
                }
                for (int k = 0; k < 6; ++k) {
                    const int dx = DIRS[k][0], dy = DIRS[k][1], dz = DIRS[k][2];
                    if (s.solid(lx + dx, yp + dy, lz + dz) || !s.open_air(lx + dx, yp + dy, lz + dz)) {
                        continue;
                    }
                    ++exposed;
                    bool ok;
                    if (dx != 0) {
                        ok = covered.count(fkey(0, dx, lx + (dx > 0 ? 1 : 0), lz, yp)) > 0;
                    } else if (dz != 0) {
                        ok = covered.count(fkey(2, dz, lz + (dz > 0 ? 1 : 0), lx, yp)) > 0;
                    } else if (dy < 0) {
                        ok = covered.count(fkey(1, -1, yp, lx, lz)) > 0;
                    } else {
                        // An overlay is drawn a plate up, over its brick.
                        ok = covered.count(fkey(1, 1, yp + 1, lx, lz)) > 0
                                || covered.count(fkey(1, 1, yp + 2, lx, lz)) > 0;
                    }
                    if (!ok) {
                        ++undrawn;
                        undrawn_dir[k] = undrawn_dir[k] + 1;
                        if (examples.size() < 12) {
                            examples.push_back(Vector4i(tx * TILE + lx, yp, tz * TILE + lz, k));
                        }
                    }
                }
            }
        }
    }

    const PackedFloat32Array boxes = d.get("boxes", PackedFloat32Array());
    const int nbox = boxes.size() / 6;
    const int ncave = (int)d.get("cave_box_count", 0);
    const int ntop = nbox - ncave;
    int air_top = 0, air_cave = 0;
    Array air_examples;
    for (int b = 0; b < nbox; ++b) {
        const int o = b * 6;
        const float cx = boxes[o], cyy = boxes[o + 1], cz = boxes[o + 2];
        const float hx = boxes[o + 3] * 0.5f, hy = boxes[o + 4] * 0.5f, hz = boxes[o + 5] * 0.5f;
        const int x0 = (int)std::ceil((cx - hx) / STUD_M - 0.5f + 1e-3f);
        const int x1 = (int)std::floor((cx + hx) / STUD_M - 0.5f - 1e-3f);
        const int z0 = (int)std::ceil((cz - hz) / STUD_M - 0.5f + 1e-3f);
        const int z1 = (int)std::floor((cz + hz) / STUD_M - 0.5f - 1e-3f);
        const int y0p = (int)std::ceil((cyy - hy) / PLATE_M - 0.5f + 1e-3f);
        const int y1p = (int)std::floor((cyy + hy) / PLATE_M - 0.5f - 1e-3f);
        for (int lz = z0; lz <= z1; ++lz) {
            for (int lx = x0; lx <= x1; ++lx) {
                if (lx < -MARGIN || lz < -MARGIN || lx >= TILE + MARGIN || lz >= TILE + MARGIN) {
                    continue;
                }
                // Over the column's top is the sky (a lip or an overlay's
                // box reaching a plate up); under it is what a cave is.
                const int top = s.tp[TileSample::idx(lx, lz)];
                for (int yp = y0p; yp <= y1p && yp < top; ++yp) {
                    if (!s.in_y(yp) || s.solid(lx, yp, lz) || !s.open_air(lx, yp, lz)) {
                        continue;
                    }
                    if (b < ntop) {
                        ++air_top;
                    } else {
                        ++air_cave;
                    }
                    if (air_examples.size() < 12) {
                        air_examples.push_back(Vector4i(tx * TILE + lx, yp, tz * TILE + lz,
                                b < ntop ? 0 : 1));
                    }
                }
            }
        }
    }
    // ...and the other way round: every owned solid cell open air touches is
    // inside some box, or a walker falls through what is drawn.
    const int ny = std::max(hi - lo, 1);
    std::vector<uint8_t> inbox((size_t)TILE * ny * TILE, 0);
    for (int b = 0; b < nbox; ++b) {
        const int o = b * 6;
        const float cx = boxes[o], cyy = boxes[o + 1], cz = boxes[o + 2];
        const float hx = boxes[o + 3] * 0.5f, hy = boxes[o + 4] * 0.5f, hz = boxes[o + 5] * 0.5f;
        const int x0 = std::max((int)std::ceil((cx - hx) / STUD_M - 0.5f - 1e-3f), 0);
        const int x1 = std::min((int)std::floor((cx + hx) / STUD_M - 0.5f + 1e-3f), TILE - 1);
        const int z0 = std::max((int)std::ceil((cz - hz) / STUD_M - 0.5f - 1e-3f), 0);
        const int z1 = std::min((int)std::floor((cz + hz) / STUD_M - 0.5f + 1e-3f), TILE - 1);
        const int y0p = std::max((int)std::ceil((cyy - hy) / PLATE_M - 0.5f - 1e-3f), lo);
        const int y1p = std::min((int)std::floor((cyy + hy) / PLATE_M - 0.5f + 1e-3f), hi - 1);
        for (int lz = z0; lz <= z1; ++lz) {
            for (int yp = y0p; yp <= y1p; ++yp) {
                for (int lx = x0; lx <= x1; ++lx) {
                    inbox[(size_t)lx + TILE * ((size_t)(yp - lo) + (size_t)ny * lz)] = 1;
                }
            }
        }
    }
    int uncollided = 0;
    Array bare_examples;
    for (int lz = 0; lz < TILE; ++lz) {
        for (int lx = 0; lx < TILE; ++lx) {
            for (int yp = lo; yp < hi; ++yp) {
                if (!s.solid(lx, yp, lz) || inbox[(size_t)lx + TILE * ((size_t)(yp - lo) + (size_t)ny * lz)]) {
                    continue;
                }
                bool open = false;
                for (int k = 0; k < 6 && !open; ++k) {
                    const int dx = DIRS[k][0], dy = DIRS[k][1], dz = DIRS[k][2];
                    open = !s.solid(lx + dx, yp + dy, lz + dz) && s.open_air(lx + dx, yp + dy, lz + dz);
                }
                if (open) {
                    ++uncollided;
                    if (bare_examples.size() < 12) {
                        bare_examples.push_back(Vector3i(tx * TILE + lx, yp, tz * TILE + lz));
                    }
                }
            }
        }
    }
    // STUDS (Docs/MineWorld.md 20). The top course: how many of its cells
    // show studs (a studded brick, or a studded plate laid on one), and the
    // held bricks -- something stands on their footprint -- that show none.
    // The caves: their topmost bricks' cells (a +Y face the packer did not
    // draw) and how many have a stud instance on them.
    int top_cells = 0, top_studded = 0, held = 0, held_bare = 0;
    std::set<int64_t> cave_cells;
    {
        std::vector<Piece> pieces;
        std::vector<int32_t> owner((size_t)TILE * TILE, -1);
        if (!section) {
            brick::pack_tile(g_field, s, pieces, owner);
        }
        for (const Piece &p : pieces) {
            if (p.kind == PIECE_RAMP || p.kind == PIECE_SLOPE) {
                continue;
            }
            const int n = p.sx * p.sz;
            const bool shows = p.studded != 0 && p.overlay != 1;
            top_cells += n;
            top_studded += shows ? n : 0;
            if (p.held && material_studded(p.mat)) {
                ++held;
                held_bare += shows ? 0 : 1;
            }
        }
        for (int lz = 0; lz < TILE; ++lz) {
            for (int lx = 0; lx < TILE; ++lx) {
                const int32_t o = owner[(size_t)lx + TILE * lz];
                for (int yp = lo; yp < hi; ++yp) {
                    if (!s.solid(lx, yp, lz) || s.solid(lx, yp + 1, lz) || !s.open_air(lx, yp + 1, lz)) {
                        continue;
                    }
                    if (o >= 0 && pieces[(size_t)o].top == yp) {
                        continue;   // the top course's
                    }
                    if (!material_studded(s.voxel(lx, yp, lz))) {
                        continue;
                    }
                    cave_cells.insert(((int64_t)lx << 40) | ((int64_t)lz << 24) | (int64_t)(yp + (1 << 23)));
                }
            }
        }
    }
    int cave_studded = 0;
    {
        const PackedFloat32Array st = d.get("studs", PackedFloat32Array());
        const int stride = (int)d.get("stud_stride", 16);
        for (int i = 0; i + stride <= st.size(); i += stride) {
            const int lx = (int)std::floor(st[i + 3] / STUD_M);
            const int lz = (int)std::floor(st[i + 11] / STUD_M);
            const int yp = (int)std::lround(st[i + 7] / PLATE_M) - 1;
            if (lx < 0 || lz < 0) {
                continue;
            }
            if (cave_cells.count(((int64_t)lx << 40) | ((int64_t)lz << 24) | (int64_t)(yp + (1 << 23)))) {
                ++cave_studded;
            }
        }
    }
    Dictionary out;
    out["top_cells"] = top_cells;
    out["top_studded"] = top_studded;
    out["held"] = held;
    out["held_bare"] = held_bare;
    out["cave_cells"] = (int)cave_cells.size();
    out["cave_studded"] = cave_studded;
    out["uncollided"] = uncollided;
    out["bare_examples"] = bare_examples;
    out["exposed"] = exposed;
    out["undrawn"] = undrawn;
    out["undrawn_dir"] = undrawn_dir;
    out["examples"] = examples;
    out["box_air_top"] = air_top;
    out["box_air_cave"] = air_cave;
    out["air_examples"] = air_examples;
    out["boxes"] = nbox;
    out["cave_boxes"] = ncave;
    return out;
}

// --- Memory (Docs/TerrainRegions.md 2, A0: terrain_mem_probe) --------------

namespace {
template <typename T> size_t vec_bytes(const std::vector<T> &v) { return v.capacity() * sizeof(T); }

size_t sample_bytes(const brick::TileSample &s) {
    return vec_bytes(s.vox) + vec_bytes(s.open) + vec_bytes(s.h) + vec_bytes(s.tp) + vec_bytes(s.gtp)
            + vec_bytes(s.mat) + vec_bytes(s.col) + vec_bytes(s.sl_r) + vec_bytes(s.sl_len)
            + vec_bytes(s.sl_d) + vec_bytes(s.sl_fall) + vec_bytes(s.plate) + vec_bytes(s.ramp)
            + vec_bytes(s.smooth);
}

/// Runs of one material up each owned column of the tile (margin left out):
/// what a run-length store of the cells would keep (stage A's estimate).
void count_runs(const brick::TileSample &s, int64_t &runs, int64_t &columns, int64_t &solid) {
    const int lo = s.lo_owned();
    const int hi = s.hi_owned();
    for (int lz = 0; lz < brick::TILE; ++lz) {
        for (int lx = 0; lx < brick::TILE; ++lx) {
            int last = -1;
            for (int yp = lo; yp < hi; ++yp) {
                const int m = s.vox[s.vidx(lx, yp, lz)];
                if (m != last) {
                    ++runs;
                    last = m;
                }
                if (m != 0) {
                    ++solid;
                }
            }
            ++columns;
        }
    }
}

Dictionary sample_report(const brick::TileSample &s, uint64_t us) {
    Dictionary d;
    int64_t runs = 0, columns = 0, solid = 0;
    count_runs(s, runs, columns, solid);
    d["ms"] = (double)us / 1000.0;
    d["bytes"] = (int64_t)sample_bytes(s);
    d["vox_bytes"] = (int64_t)(vec_bytes(s.vox) + vec_bytes(s.open));
    d["plates"] = s.hi_owned() - s.lo_owned();
    d["runs"] = runs;
    d["columns"] = columns;
    d["solid_cells"] = solid;
    return d;
}
} // namespace

Dictionary BrickTerrain::memory_stats() {
    Dictionary d;
    {
        std::lock_guard<std::mutex> lk(g_packs.lock);
        int64_t bytes = 0;
        int64_t pieces = 0;
        for (const auto &e : g_packs.tiles) {
            const brick::TileTops &p = *e.second.pack;
            bytes += (int64_t)(sizeof(brick::TileTops) + vec_bytes(p.top) + vec_bytes(p.rect));
            bytes += 64;   // the map node, the shared_ptr's control block
            if (e.second.full) {
                const brick::TilePack &f = *e.second.full;
                bytes += (int64_t)(sizeof(brick::TilePack) + vec_bytes(f.pieces) + vec_bytes(f.owner) + vec_bytes(f.top));
                pieces += (int64_t)f.pieces.size();
            }
        }
        d["packs_kept"] = (int64_t)g_packs.tiles.size();
        d["packs_bytes"] = bytes;
        d["packs_pieces"] = pieces;
        d["piece_bytes"] = (int64_t)sizeof(brick::Piece);
    }
    d["edits"] = (int64_t)g_edits.size();
    d["edits_bytes"] = (int64_t)g_edits.bytes();
    return d;
}

Dictionary BrickTerrain::sample_stats(int tx, int tz) {
    brick::TileSample s;
    const uint64_t t0 = Time::get_singleton()->get_ticks_usec();
    brick::sample_tile(g_field, tx, tz, s);
    return sample_report(s, Time::get_singleton()->get_ticks_usec() - t0);
}

Dictionary BrickTerrain::section_sample_stats(int tx, int sy, int tz) {
    brick::TileSample s;
    const uint64_t t0 = Time::get_singleton()->get_ticks_usec();
    if (!sample_section(tx, sy, tz, s)) {
        return Dictionary();
    }
    return sample_report(s, Time::get_singleton()->get_ticks_usec() - t0);
}

bool BrickTerrain::cells_kept(int tx, int tz) {
    if (!g_live_on.load(std::memory_order_relaxed) || !biomes_on()) {
        return true;   // none are kept: nothing to warm
    }
    {
        std::lock_guard<std::mutex> lk(g_live.lock);
        auto it = g_live.tiles.find((uint64_t)tile_key(tx, tz));
        if (it == g_live.tiles.end() || it->second.field != field_serial()) {
            return false;
        }
    }
    int plate = 0;
    return !brick::fit_top_enabled() || brick::generated_top_kept(tx * TILE, tz * TILE, plate);
}

void BrickTerrain::warm_cells(int tx, int tz) {
    const brick::PartScope part(0);
    TileSample s;
    t_sample_lite = true;
    sample_tile(g_field, tx, tz, s);
    t_sample_lite = false;
    // And its tops as generated, which its bricks are fitted to (pack_tile):
    // a first shot's bake made them itself, 7-10 ms (HandoffEditCells 5g).
    if (brick::fit_top_enabled()) {
        int plate = 0, mat = 0;
        brick::generated_top(tx * TILE, tz * TILE, plate, mat);
    }
}

int BrickTerrain::warm_light(int tx, int tz) {
    return warm_light_tile(tx, tz);
}

int BrickTerrain::warm_light_section(int tx, int sy, int tz) {
    return ::warm_light_section(tx, sy, tz);
}

void BrickTerrain::set_below_floor_unnamed(bool on) {
    g_below_unnamed.store(on, std::memory_order_relaxed);
}

void BrickTerrain::_bind_methods() {
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("memory_stats"), &BrickTerrain::memory_stats);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("sample_stats", "tx", "tz"), &BrickTerrain::sample_stats);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("section_sample_stats", "tx", "sy", "tz"),
        &BrickTerrain::section_sample_stats);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("audit_tile", "tx", "tz", "sy"),
        &BrickTerrain::audit_tile);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("configure", "world_seed"),
        &BrickTerrain::configure);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_field_version"),
        &BrickTerrain::get_field_version);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_seed"), &BrickTerrain::get_seed);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_brick_metres"),
        &BrickTerrain::get_brick_metres);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_tile_studs"),
        &BrickTerrain::get_tile_studs);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_max_piece_length"),
        &BrickTerrain::get_max_piece_length);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_period"), &BrickTerrain::get_period);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("height_at", "x", "z"),
        &BrickTerrain::height_at);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("solid_at", "x", "yp", "z"),
        &BrickTerrain::solid_at);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("material_courses", "lo", "hi", "material", "plates"),
        &BrickTerrain::material_courses);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("surface_plate", "x", "z"),
        &BrickTerrain::surface_plate);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("carve", "world_point", "radius_m"),
        &BrickTerrain::carve);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("clear_terrain_edits"),
        &BrickTerrain::clear_terrain_edits);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_flat_mode", "on"),
        &BrickTerrain::set_flat_mode);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_plate_steps", "on"),
        &BrickTerrain::set_plate_steps);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_plate_steps"),
        &BrickTerrain::get_plate_steps);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_smooth_terrain", "on"),
        &BrickTerrain::set_smooth_terrain);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_smooth_terrain"),
        &BrickTerrain::get_smooth_terrain);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_shelves", "bricks", "share"),
        &BrickTerrain::set_shelves);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_shelves"),
        &BrickTerrain::get_shelves);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_curve_bricks", "share"),
        &BrickTerrain::set_curve_bricks);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_curve_bricks"),
        &BrickTerrain::get_curve_bricks);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_curve_step", "studs"),
        &BrickTerrain::set_curve_step);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_curve_step"),
        &BrickTerrain::get_curve_step);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_smooth_slopes", "on"),
        &BrickTerrain::set_smooth_slopes);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_smooth_slopes"),
        &BrickTerrain::get_smooth_slopes);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_curve_slope", "plates_per_stud"),
        &BrickTerrain::set_curve_slope);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_curve_slope"),
        &BrickTerrain::get_curve_slope);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("paint_form", "x", "z", "radius", "form"),
        &BrickTerrain::paint_form);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("form_at", "x", "z"),
        &BrickTerrain::form_at);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_form_tile", "tx", "tz"),
        &BrickTerrain::get_form_tile);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_form_tile", "tx", "tz", "bytes"),
        &BrickTerrain::set_form_tile);
    ClassDB::bind_static_method("BrickTerrain",
        D_METHOD("add_pad", "x", "z", "radius", "skirt", "height_m", "radius_z"),
        &BrickTerrain::add_pad, DEFVAL(-1));
    ClassDB::bind_static_method("BrickTerrain",
        D_METHOD("sculpt", "x", "z", "radius", "mode", "amount", "target_m"),
        &BrickTerrain::sculpt);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("sculpt_begin_stroke"),
        &BrickTerrain::sculpt_begin_stroke);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("sculpt_undo"),
        &BrickTerrain::sculpt_undo);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("sculpt_undo_depth"),
        &BrickTerrain::sculpt_undo_depth);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("clear_sculpt"),
        &BrickTerrain::clear_sculpt);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("sculpt_at", "x", "z"),
        &BrickTerrain::sculpt_at);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("generated_plate", "x", "z"),
        &BrickTerrain::generated_plate);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("water_floor_tile", "tx", "tz"),
        &BrickTerrain::water_floor_tile);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("ray_ground", "from", "dir", "max_metres"),
        &BrickTerrain::ray_ground);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("sculpt_tiles"),
        &BrickTerrain::sculpt_tiles);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_sculpt_tile", "tx", "tz"),
        &BrickTerrain::get_sculpt_tile);
    ClassDB::bind_static_method("BrickTerrain",
        D_METHOD("set_sculpt_tile", "tx", "tz", "metres"),
        &BrickTerrain::set_sculpt_tile);
    ClassDB::bind_static_method("BrickTerrain",
        D_METHOD("paint_surface", "x", "z", "radius", "material", "colour"),
        &BrickTerrain::paint_surface);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("surface_paint_at", "x", "z"),
        &BrickTerrain::surface_paint_at);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("colour_at", "x", "z"),
        &BrickTerrain::colour_at);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_surface_paint_tile", "tx", "tz"),
        &BrickTerrain::get_surface_paint_tile);
    ClassDB::bind_static_method("BrickTerrain",
        D_METHOD("set_surface_paint_tile", "tx", "tz", "bytes"),
        &BrickTerrain::set_surface_paint_tile);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("clear_pads"),
        &BrickTerrain::clear_pads);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("pad_count"),
        &BrickTerrain::pad_count);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("pad_at", "x", "z"),
        &BrickTerrain::pad_at);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_pad", "index"),
        &BrickTerrain::get_pad);
    ClassDB::bind_static_method("BrickTerrain",
        D_METHOD("set_pad", "index", "x", "z", "radius", "skirt", "height_m", "radius_z"),
        &BrickTerrain::set_pad, DEFVAL(-1));
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("remove_pad", "index"),
        &BrickTerrain::remove_pad);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("pad_bounds", "index"),
        &BrickTerrain::pad_bounds);
    ClassDB::bind_static_method("BrickTerrain",
        D_METHOD("add_paint", "x", "z", "radius", "skirt", "material"),
        &BrickTerrain::add_paint);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("clear_paints"),
        &BrickTerrain::clear_paints);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("paint_count"),
        &BrickTerrain::paint_count);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_paint", "index"),
        &BrickTerrain::get_paint);
    ClassDB::bind_static_method("BrickTerrain",
        D_METHOD("set_paint", "index", "x", "z", "radius", "skirt", "material"),
        &BrickTerrain::set_paint);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("remove_paint", "index"),
        &BrickTerrain::remove_paint);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("paint_bounds", "index"),
        &BrickTerrain::paint_bounds);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("paint_at", "x", "z"),
        &BrickTerrain::paint_at);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("material_names"),
        &BrickTerrain::material_names);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_sun_direction", "to_sun"),
        &BrickTerrain::set_sun_direction);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_sun_direction"),
        &BrickTerrain::get_sun_direction);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("sunlit", "x", "z"),
        &BrickTerrain::sunlit);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("smooth_at", "x", "z"),
        &BrickTerrain::smooth_at);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("surface_raw", "x", "z"),
        &BrickTerrain::surface_raw);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_overlay_chance", "chance"),
        &BrickTerrain::set_overlay_chance);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_overlay_facing", "on"),
        &BrickTerrain::set_overlay_facing);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_overlay_aim", "metres_a_radian"),
        &BrickTerrain::set_overlay_aim);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_overlay_look", "half_angle_deg"),
        &BrickTerrain::set_overlay_look);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_overlay_look"), &BrickTerrain::get_overlay_look);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_overlay_aim"), &BrickTerrain::get_overlay_aim);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_overlay_facing"),
        &BrickTerrain::get_overlay_facing);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_overlay_chance"),
        &BrickTerrain::get_overlay_chance);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_flat_mode"),
        &BrickTerrain::get_flat_mode);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_edit_count"),
        &BrickTerrain::get_edit_count);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("material_at", "x", "z"),
        &BrickTerrain::material_at);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("is_plate", "x", "z"),
        &BrickTerrain::is_plate);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("stud_at", "x", "z"),
        &BrickTerrain::stud_at);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("ramp_dir", "x", "z"),
        &BrickTerrain::ramp_dir);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("material_filament_index", "material"),
        &BrickTerrain::material_filament_index);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("material_takes_studs", "material"),
        &BrickTerrain::material_takes_studs);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("hash3", "a", "b", "c"),
        &BrickTerrain::hash3);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("hashf", "a", "b", "c"),
        &BrickTerrain::hashf);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("cut_before", "u", "row_key", "axis"),
        &BrickTerrain::cut_before);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("pack_tile", "tx", "tz"),
        &BrickTerrain::pack_tile);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_piece_stride"),
        &BrickTerrain::get_piece_stride);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_island_pieces", "on"),
        &BrickTerrain::set_island_pieces);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_island_pieces"),
        &BrickTerrain::get_island_pieces);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("build_island", "tx", "tz"),
        &BrickTerrain::build_island);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("island_window", "tx", "tz"),
        &BrickTerrain::island_window);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("ground_surface_plate", "x", "z"),
        &BrickTerrain::ground_surface_plate);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_thread_part", "part"),
        &BrickTerrain::set_thread_part);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("build_tile", "tx", "tz"),
        &BrickTerrain::build_tile);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_deep_tier", "on"),
        &BrickTerrain::set_deep_tier);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_deep_tier"),
        &BrickTerrain::get_deep_tier);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_sky_light", "on"), &BrickTerrain::set_sky_light);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_sky_light"), &BrickTerrain::get_sky_light);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("sky_light_at", "point"), &BrickTerrain::sky_light_at);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("block_light_at", "point"), &BrickTerrain::block_light_at);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("deep_top", "tx", "tz"),
        &BrickTerrain::deep_top);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_skin_depth", "metres"),
        &BrickTerrain::set_skin_depth);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_skin_depth"),
        &BrickTerrain::get_skin_depth);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("cave_sight", "eye", "dir", "half_deg", "radius", "up", "down", "block", "count_cone"),
        &BrickTerrain::cave_sight, DEFVAL(false));
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("cave_rays", "eye", "dir", "half_x_deg", "half_y_deg", "step_deg",
            "radius", "up", "down", "band", "bands"), &BrickTerrain::cave_rays, DEFVAL(0), DEFVAL(1));
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("cave_sight_kept"), &BrickTerrain::cave_sight_kept);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("cave_sight_forget"), &BrickTerrain::cave_sight_forget);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("cave_sight_sample_box", "eye", "radius", "up", "down"),
        &BrickTerrain::cave_sight_sample_box);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_under_split", "metres"),
        &BrickTerrain::set_under_split);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_under_split"),
        &BrickTerrain::get_under_split);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("survey_deep_box", "eye", "radius", "up", "down"),
        &BrickTerrain::survey_deep_box);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_deep_section_plates"),
        &BrickTerrain::get_deep_section_plates);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_bedrock_plate"),
        &BrickTerrain::get_bedrock_plate);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("build_section", "tx", "sy", "tz"),
        &BrickTerrain::build_section);
    ClassDB::bind_static_method("BrickTerrain",
        D_METHOD("overlay_pick", "lists", "eye", "forward", "range_m", "cos_half", "max_bricks", "hidden"),
        &BrickTerrain::overlay_pick, DEFVAL(PackedVector3Array()));
    ClassDB::bind_static_method("BrickTerrain",
        D_METHOD("overlay_pick_fast", "lists", "eye", "forward", "range_m", "cos_half", "max_bricks", "hidden"),
        &BrickTerrain::overlay_pick_fast, DEFVAL(PackedVector3Array()));
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("overlay_find", "lists", "point"),
        &BrickTerrain::overlay_find);
    ClassDB::bind_static_method("BrickTerrain",
        D_METHOD("build_coarse", "tx0", "tz0", "span", "step"),
        &BrickTerrain::build_coarse);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("build_far_island", "tx", "tz", "step"),
        &BrickTerrain::build_far_island);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_slope_pieces", "on"),
        &BrickTerrain::set_slope_pieces);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_slope_pieces"),
        &BrickTerrain::get_slope_pieces);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_edge_slopes", "on"),
        &BrickTerrain::set_edge_slopes);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_edge_slopes"),
        &BrickTerrain::get_edge_slopes);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_ramps", "on"), &BrickTerrain::set_ramps);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_ramps"), &BrickTerrain::get_ramps);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_world_slopes", "on"),
        &BrickTerrain::set_world_slopes);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_green_patches", "amount"),
        &BrickTerrain::set_green_patches);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_green_patches"),
        &BrickTerrain::get_green_patches);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_world_slopes"),
        &BrickTerrain::get_world_slopes);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_calm_ground", "on"),
        &BrickTerrain::set_calm_ground);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_calm_ground"),
        &BrickTerrain::get_calm_ground);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("detail_key", "kind", "world_origin", "y_axis", "z_axis"),
        &BrickTerrain::detail_key);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("remove_detail", "key", "tx", "tz"),
        &BrickTerrain::remove_detail);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_detail_removed"),
        &BrickTerrain::get_detail_removed);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_detail_removed", "keys"),
        &BrickTerrain::set_detail_removed);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("place_detail", "kind", "x_axis", "y_axis", "z_axis",
            "world_origin", "colour"), &BrickTerrain::place_detail);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_detail_placed"), &BrickTerrain::get_detail_placed);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_detail_placed", "data"),
        &BrickTerrain::set_detail_placed);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("take_placed_in", "lo", "hi"),
        &BrickTerrain::take_placed_in);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_region_studs"), &BrickTerrain::get_region_studs);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_tile_pack_stats", "reset"), &BrickTerrain::get_tile_pack_stats, DEFVAL(false));
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("take_dirty_regions"), &BrickTerrain::take_dirty_regions);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_region_edits", "rx", "rz"),
        &BrickTerrain::get_region_edits);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("mark_placed", "lo", "hi", "material"),
        &BrickTerrain::mark_placed);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_placed"), &BrickTerrain::get_placed);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("placed_rect", "x", "course", "z"),
        &BrickTerrain::placed_rect);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_placed", "cells"),
        &BrickTerrain::set_placed);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_bond_top", "on"),
        &BrickTerrain::set_bond_top);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_bond_top"),
        &BrickTerrain::get_bond_top);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_coarse_smooth_step", "step"),
        &BrickTerrain::set_coarse_smooth_step);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_coarse_plain", "on"),
        &BrickTerrain::set_coarse_plain);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_coarse_plain"),
        &BrickTerrain::get_coarse_plain);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_coarse_smooth_step"),
        &BrickTerrain::get_coarse_smooth_step);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("break_brick", "point", "normal"),
        &BrickTerrain::break_brick);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("find_brick", "point", "normal"),
        &BrickTerrain::find_brick);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("find_bricks", "lo", "hi"),
        &BrickTerrain::find_bricks);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("runs_gone", "runs"),
        &BrickTerrain::runs_gone);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("clear_runs", "runs"),
        &BrickTerrain::clear_runs);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_edits"), &BrickTerrain::get_edits);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_edits", "bytes"), &BrickTerrain::set_edits);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_behind_faces", "on"), &BrickTerrain::set_behind_faces);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_mesh_region", "studs"), &BrickTerrain::set_mesh_region);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_mesh_region"), &BrickTerrain::get_mesh_region);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("next_clear_epoch"), &BrickTerrain::next_clear_epoch);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_bake_crews", "n"), &BrickTerrain::set_bake_crews);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_tile_band", "courses"), &BrickTerrain::set_tile_band);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_bake_threads", "n"), &BrickTerrain::set_bake_threads);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_bake_threads"), &BrickTerrain::get_bake_threads);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("clear_region_cache"), &BrickTerrain::clear_region_cache);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("build_tile_uncached", "tx", "tz"), &BrickTerrain::build_tile_uncached);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("relight_tile", "tx", "tz", "layout"), &BrickTerrain::relight_tile);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("relight_stats", "reset"), &BrickTerrain::relight_stats, DEFVAL(false));
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("kept_tile_geometry", "tx", "tz"), &BrickTerrain::kept_tile_geometry);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_edge_serials", "on"), &BrickTerrain::set_edge_serials);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_walk_cells", "on"), &BrickTerrain::set_walk_cells);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_section_crew", "on"), &BrickTerrain::set_section_crew);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("attribute_stream", "arrays", "layout"), &BrickTerrain::attribute_stream);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_behind_faces"), &BrickTerrain::get_behind_faces);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_collider_region", "studs"), &BrickTerrain::set_collider_region);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_collider_region"), &BrickTerrain::get_collider_region);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("add_boxes", "body", "boxes", "from", "to"), &BrickTerrain::add_boxes);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("free_box_shapes"), &BrickTerrain::free_box_shapes);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_live_cells", "on"), &BrickTerrain::set_live_cells);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_live_cells"), &BrickTerrain::get_live_cells);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("live_audit", "tx", "tz", "sy"), &BrickTerrain::live_audit);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_kept_light", "on"), &BrickTerrain::set_kept_light);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_kept_light"), &BrickTerrain::get_kept_light);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_light_centre", "tile"), &BrickTerrain::set_light_centre);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("warm_light", "tx", "tz"), &BrickTerrain::warm_light);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("cells_kept", "tx", "tz"), &BrickTerrain::cells_kept);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("warm_cells", "tx", "tz"), &BrickTerrain::warm_cells);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("warm_light_section", "tx", "sy", "tz"), &BrickTerrain::warm_light_section);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_below_floor_unnamed", "on"),
        &BrickTerrain::set_below_floor_unnamed);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("build_section_uncached", "tx", "sy", "tz"),
        &BrickTerrain::build_section_uncached);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_section_region", "studs"),
        &BrickTerrain::set_section_region);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_section_region"), &BrickTerrain::get_section_region);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_section_band", "courses"), &BrickTerrain::set_section_band);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("relight_section", "tx", "sy", "tz", "layout"),
        &BrickTerrain::relight_section);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("light_audit"), &BrickTerrain::light_audit);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("find_brick_cell", "cell"), &BrickTerrain::find_brick_cell);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_behind_centre", "tile_plate"), &BrickTerrain::set_behind_centre);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("behind_wanted", "tx", "sy", "tz"), &BrickTerrain::behind_wanted);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_behind_reach", "studs"), &BrickTerrain::set_behind_reach);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_behind_reach"), &BrickTerrain::get_behind_reach);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_behind_eye", "stud"), &BrickTerrain::set_behind_eye);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("fill_box", "lo", "hi", "material", "only_air"),
        &BrickTerrain::fill_box);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("ray_cell", "from", "dir", "max_metres"),
        &BrickTerrain::ray_cell);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_generator", "mode"),
        &BrickTerrain::set_generator);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_generator"),
        &BrickTerrain::get_generator);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_gen_params", "params"),
        &BrickTerrain::set_gen_params);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("get_gen_params"),
        &BrickTerrain::get_gen_params);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("set_design", "design"), &BrickTerrain::set_design);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("default_gen_params"), &BrickTerrain::default_gen_params);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("standing_water", "x", "z"), &BrickTerrain::standing_water);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("trail_at", "x", "z"), &BrickTerrain::trail_at);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("bridge_at", "x", "z"), &BrickTerrain::bridge_at);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("bridge_near", "x", "z"), &BrickTerrain::bridge_near);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("dug_open_at", "x", "z"), &BrickTerrain::dug_open_at);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("reset_gen_params"),
        &BrickTerrain::reset_gen_params);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("biome_at", "x", "z"),
        &BrickTerrain::biome_at);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("biome_names"),
        &BrickTerrain::biome_names);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("cave_biome_at", "x", "yb", "z"),
        &BrickTerrain::cave_biome_at);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("sky_island_at", "x", "z"),
        &BrickTerrain::sky_island_at);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("river_at", "x", "z"),
        &BrickTerrain::river_at);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("rill_at", "x", "z"),
        &BrickTerrain::rill_at);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("warm_gen", "x", "z", "r"),
        &BrickTerrain::warm_gen);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("gen_stalls"),
        &BrickTerrain::gen_stalls);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("gen_stalls_reset"),
        &BrickTerrain::gen_stalls_reset);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("river_stats", "x", "z"),
        &BrickTerrain::river_stats);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("river_kind", "x", "z"),
        &BrickTerrain::river_kind);
    ClassDB::bind_static_method("BrickTerrain", D_METHOD("cave_biome_names"),
        &BrickTerrain::cave_biome_names);
    ClassDB::bind_static_method("BrickTerrain",
        D_METHOD("gen_preview", "seed", "params", "cx", "cz", "w", "h", "step", "mode"),
        &BrickTerrain::gen_preview);

    // Plain integer constants rather than BIND_ENUM_CONSTANT: the enum lives
    // in namespace brick, outside the class, and binding it as a real enum
    // would mean VARIANT_ENUM_CAST on a type the destruction core also uses.
    ClassDB::bind_integer_constant("BrickTerrain", "Material", "MAT_AIR", MAT_AIR);
    ClassDB::bind_integer_constant("BrickTerrain", "Material", "MAT_GRASS", MAT_GRASS);
    ClassDB::bind_integer_constant("BrickTerrain", "Material", "MAT_DIRT", MAT_DIRT);
    ClassDB::bind_integer_constant("BrickTerrain", "Material", "MAT_SAND", MAT_SAND);
    ClassDB::bind_integer_constant("BrickTerrain", "Material", "MAT_STONE", MAT_STONE);
    ClassDB::bind_integer_constant("BrickTerrain", "Material", "MAT_DARK_STONE", MAT_DARK_STONE);
    ClassDB::bind_integer_constant("BrickTerrain", "Material", "MAT_ROAD", MAT_ROAD);
    ClassDB::bind_integer_constant("BrickTerrain", "Material", "MAT_FARMLAND", MAT_FARMLAND);
    ClassDB::bind_integer_constant("BrickTerrain", "Material", "MAT_WET_FARMLAND", MAT_WET_FARMLAND);
    ClassDB::bind_integer_constant("BrickTerrain", "Material", "MAT_WIRE_BRICK", MAT_WIRE_BRICK);
    ClassDB::bind_integer_constant("BrickTerrain", "Material", "MAT_PIPE_BRICK", MAT_PIPE_BRICK);
    ClassDB::bind_integer_constant("BrickTerrain", "PieceKind", "PIECE_BRICK", PIECE_BRICK);
    ClassDB::bind_integer_constant("BrickTerrain", "PieceKind", "PIECE_TILE", PIECE_TILE);
    ClassDB::bind_integer_constant("BrickTerrain", "PieceKind", "PIECE_RAMP", PIECE_RAMP);
    ClassDB::bind_integer_constant("BrickTerrain", "PieceKind", "PIECE_SLOPE", PIECE_SLOPE);
}

// ---------------------------------------------------------------------------
// BrickWave
// ---------------------------------------------------------------------------

namespace {

struct WaveComponent {
    double amplitude;
    double wavelength;
    double angle;
    double phase;
};

/// TWO crossing swells, and that is deliberate.
///
/// Water.md section 2 derived the terrace width from a SINGLE component
/// (A=1 m, L=12 m, slope 0.52, terrace 2.3 studs). Slopes ADD, so a
/// four-component sea summed to slope 1.67 and a 0.72-stud terrace -- under
/// one stud, which is exactly the "reads as noise, not terraces" failure that
/// section warned about for plate quantisation. The probe caught it.
///
/// The general rule the arithmetic gives: on a brick-stepped surface a
/// component whose amplitude is below the 0.42 m step cannot move the surface
/// at all, so it spends slope budget and buys no visible detail. A stepped sea
/// carries two or three big components, not an ocean spectrum. Small-scale
/// texture belongs in the normal and in the cosmetic ripples of section 1.2.
///
/// These two sum to slope 0.57 and a 2.1-stud terrace.
const WaveComponent WAVES[] = {
    { 0.90, 13.0, 0.00, 0.0 },
    { 0.45, 21.0, 0.95, 1.7 },
};
const int WAVE_COUNT = (int)(sizeof(WAVES) / sizeof(WAVES[0]));

double g_sea_level = 1.1;
double g_wave_gain = 1.0;

/// Wave GROUPS: long envelopes over the swell, travelling with it at group
/// speed (half the phase speed, deep water). Two, at 170 m and 240 m as MvsC
/// found worked, each +/-15%, so together +/-30%: a heaped stretch, then a
/// calm one, rather than the same sea everywhere.
struct GroupEnvelope {
    double fraction;
    double length;
    int follows;      ///< which swell component it rides with
    double phase;
};
const GroupEnvelope GROUPS[] = {
    { 0.15, 170.0, 0, 0.3 },
    { 0.15, 240.0, 1, 2.2 },
};
const int GROUP_COUNT = (int)(sizeof(GROUPS) / sizeof(GROUPS[0]));

/// THE SHORE BAND. Phased on DISTANCE to the nearest dry ground --
/// A(s) sin(k s + w t + drift) -- so a crest is a line parallel to the coast,
/// and since the phase is constant where k s + w t is, it moves to smaller
/// s as t grows: every crest rolls in toward its own shore.
///
/// It was phased on DEPTH first (MvsC's choice), and on this terrain that was
/// invisible: the ground drops steeply, so every line of equal depth was
/// crammed into a strip a few metres wide at the waterline and the open sea
/// moving one way was all anyone saw. Distance spaces the crests evenly
/// however steep the seabed is.
/// Off (Water.md 9.9): a second wave laid over the swell near the shore read
/// as the sea being clamped at the beach. The swell itself now carries the
/// shore, dying down with distance. Kept at 0 so the uniform layout holds.
constexpr double BAND_AMP = 0.0;
constexpr double BAND_WAVELENGTH = 15.0;  ///< metres between crests
constexpr double BAND_PERIOD = 6.0;       ///< seconds between crests
constexpr double BAND_REACH = 70.0;       ///< metres out from the shore
constexpr int BAND_LATTICE = 8;           ///< studs between seabed samples

/// THE SWELL IS STEERED TO THE SHORE. Within SWELL_NEAR metres of land each
/// swell component is phased on distance to the nearest shore -- crests
/// parallel to the coast, moving in -- so on a lake or a bay the sea rolls
/// out from the middle toward every shore rather than all one way. Past
/// SWELL_FAR, in open ocean, it is the directional swell again, which is
/// what an ocean with no coast in reach looks like.
double SWELL_NEAR = 250.0;
double SWELL_FAR = 400.0;
constexpr double SWELL_DRIFT = 1.0;

/// The field the band reads: (ground, distance) per lattice corner.
std::vector<float> g_shore;
int g_shore_n = 0;
int g_shore_half = 0;
int g_shore_step = BAND_LATTICE;
/// The field's centre, studs: an endless world builds it round the player
/// (Docs/MineWater.md 7.2). 0, 0 for a world built round its origin.
int g_shore_cx = 0;
int g_shore_cz = 0;

/// Depth over which the swell is throttled to nothing. 2.5 m is a little
/// under two full-gain wave heights, so the surf is already half its size a
/// couple of metres out and flat by the waterline.
constexpr double SHORE_TAPER_DEPTH = 2.5;

/// How far the swell is allowed to run, as a fraction of its full height,
/// where the ground is unknown (outside the sampled field).
constexpr double OPEN_SEA_TAPER = 1.0;

/// Deep-water dispersion: a wave of length L travels at sqrt(gL/2pi), so the
/// long swell and the ripples cannot share a speed without the sea looking
/// like a scrolling texture. g at 1:1 -- the world is scaled, the physics of a
/// water surface is not, and scaled gravity made the swell crawl.
constexpr double G = 9.81;

inline double omega(double wavelength) {
    return std::sqrt(G * (Math_TAU / wavelength));
}

} // namespace

int BrickWave::component_count() { return WAVE_COUNT; }

void BrickWave::set_sea_level(double m) { g_sea_level = m; }
double BrickWave::get_sea_level() { return g_sea_level; }

/// A TALLER SWELL IS ALSO A LONGER ONE.
///
/// The gain scales wavelength as well as amplitude, so wave steepness -- and
/// with it the terrace width, which is section 2's whole argument -- does not
/// move. Scaling amplitude alone at gain 2.2 tripled the surface slope and
/// cut the terraces to 1.0 stud: every cell on a different step, which reads
/// as chaos rather than as a swell, and is exactly the failure section 2
/// warned about for plate quantisation. Measured, in the water captures.
///
/// It is also the physical answer. Real swell holds H/L roughly constant; a
/// 4 m wave 13 m long is not a swell, it is a wall. Speed follows for free,
/// because omega comes from the wavelength.
void BrickWave::set_wave_gain(double g) { g_wave_gain = std::max(g, 0.0); }
double BrickWave::get_wave_gain() { return g_wave_gain; }

double BrickWave::get_shore_taper_depth() { return SHORE_TAPER_DEPTH; }

namespace {

/// The shore ramp, from the SAME ground the seabed texture is built from --
/// (height + 1) * brick -- so the CPU surface and the drawn one agree to
/// within the texture's own quantisation rather than by construction.
double shore_taper(double x, double z) {
    // No depth RAMP (9.9): the strength comes from the distance to the shore,
    // in swell_near_shore. Dry land is still 0 -- nothing to wave there.
    const int gx = (int)std::floor(x / (double)STUD_M);
    const int gz = (int)std::floor(z / (double)STUD_M);
    const double ground = (double)(BrickTerrain::height_at(gx, gz) + 1) * (double)BRICK_M;
    return g_sea_level - ground > 0.0 ? 1.0 : 0.0;
}

} // namespace

/// Water quantises to one BRICK, not one plate. At A=1 m, L=12 m the mean
/// surface slope is 0.52, so a plate step gives a 0.76-stud terrace -- every
/// cell on a different step, which reads as noise. A brick step gives 2.3
/// studs, which reads as a terrace (Water section 2).
double BrickWave::get_step_metres() { return (double)BRICK_M; }

double BrickWave::shore_gain(double x, double z) { return shore_taper(x, z); }

namespace {

inline double smoothstep_d(double a, double b, double x) {
    const double t = std::clamp((x - a) / (b - a), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

/// The ground under a point, bilinear over the seabed lattice -- the same
/// corners the seabed texture holds, so CPU and shader read one surface.
double lattice_ground(double x, double z) {
    const double xs = x / (double)STUD_M / (double)BAND_LATTICE;
    const double zs = z / (double)STUD_M / (double)BAND_LATTICE;
    const int i0 = (int)std::floor(xs);
    const int j0 = (int)std::floor(zs);
    const double fx = xs - (double)i0;
    const double fz = zs - (double)j0;
    auto g = [](int i, int j) {
        return (double)(BrickTerrain::surface_plate(i * BAND_LATTICE, j * BAND_LATTICE) + 1)
                * (double)PLATE_M;
    };
    const double a = g(i0, j0), b = g(i0 + 1, j0), cc = g(i0, j0 + 1), d = g(i0 + 1, j0 + 1);
    return (a + (b - a) * fx) * (1.0 - fz) + (cc + (d - cc) * fx) * fz;
}

double group_factor(double x, double z, double t) {
    double f = 1.0;
    for (int j = 0; j < GROUP_COUNT; ++j) {
        const GroupEnvelope &g = GROUPS[j];
        const WaveComponent &w = WAVES[g.follows];
        const double swell_len = w.wavelength * g_wave_gain;
        const double group_speed = 0.5 * std::sqrt(G * swell_len / Math_TAU);
        const double len = g.length * g_wave_gain;
        const double k = Math_TAU / len;
        f += g.fraction * std::sin((std::cos(w.angle) * x + std::sin(w.angle) * z) * k
                - k * group_speed * t + g.phase);
    }
    return f;
}

double band_drift(double x, double z) {
    return 1.2 * std::sin(0.013 * x + 0.7) + 1.2 * std::sin(0.011 * z + 2.1);
}

/// Bilinear over the shore field's distance channel; 1e9 outside it.
double field_distance(double x, double z) {
    if (g_shore_n <= 1) {
        return 1.0e9;
    }
    const double q = (x / (double)STUD_M + (double)(g_shore_half - g_shore_cx)) / (double)g_shore_step;
    const double r = (z / (double)STUD_M + (double)(g_shore_half - g_shore_cz)) / (double)g_shore_step;
    const int i0 = (int)std::floor(q);
    const int j0 = (int)std::floor(r);
    if (i0 < 0 || j0 < 0 || i0 + 1 >= g_shore_n || j0 + 1 >= g_shore_n) {
        return 1.0e9;
    }
    const double fx = q - (double)i0;
    const double fz = r - (double)j0;
    auto d = [](int i, int j) { return (double)g_shore[((size_t)j * g_shore_n + i) * 2 + 1]; };
    return (d(i0, j0) + (d(i0 + 1, j0) - d(i0, j0)) * fx) * (1.0 - fz)
            + (d(i0, j0 + 1) + (d(i0 + 1, j0 + 1) - d(i0, j0 + 1)) * fx) * fz;
}

/// THE WAVE STRENGTH, by distance to the shore and nothing else: full in the
/// middle of the water, dying down as it travels in, a quarter of it where it
/// meets the beach (9.9). There is no depth clamp any more -- that is what
/// read as the sea being cut off at the shore.
double SHORE_FADE = 150.0;
double SHORE_STRENGTH = 0.25;
double swell_near_shore(double dist) {
    return SHORE_STRENGTH + (1.0 - SHORE_STRENGTH) * smoothstep_d(0.0, SHORE_FADE, dist);
}

/// A slow wobble per swell component, so shore-steered crests are not
/// perfect contour lines of the distance field.
double swell_drift(int i, double x, double z) {
    return SWELL_DRIFT * (std::sin(0.017 * x + 1.3 * (double)i) + std::sin(0.014 * z + 0.7 * (double)i));
}

double band_value(double x, double z, double t) {
    const double depth = g_sea_level - lattice_ground(x, z);
    if (depth <= 0.0) {
        return 0.0;
    }
    const double dist = field_distance(x, z);
    // A third at the waterline and growing out to sea -- a beach gets small
    // rollers, the approach bigger ones -- then gone past the reach.
    const double wgt = (0.35 + 0.65 * smoothstep_d(0.0, 20.0, dist))
            * (1.0 - smoothstep_d(0.6 * BAND_REACH, BAND_REACH, dist))
            * smoothstep_d(0.2, 1.0, depth);
    if (wgt <= 0.0) {
        return 0.0;
    }
    return BAND_AMP * g_wave_gain * wgt
            * std::sin((Math_TAU / BAND_WAVELENGTH) * dist + (Math_TAU / BAND_PERIOD) * t
            + band_drift(x, z));
}

} // namespace

double BrickWave::band_depth(double x, double z) { return g_sea_level - lattice_ground(x, z); }
double BrickWave::shore_distance(double x, double z) { return field_distance(x, z); }

PackedFloat32Array BrickWave::build_shore_field(int half_studs, int step) {
    PackedFloat32Array out = compute_shore_field(0, 0, half_studs, step);
    install_shore_field(0, 0, half_studs, step, out);
    return out;
}

void BrickWave::install_shore_field(int cx, int cz, int half_studs, int step,
        const PackedFloat32Array &field) {
    step = std::max(step, 1);
    const int n = std::max(2 * half_studs / step, 2);
    if (field.size() != (int64_t)n * n * 2) {
        return;
    }
    g_shore.assign(field.ptr(), field.ptr() + field.size());
    g_shore_n = n;
    g_shore_half = half_studs;
    g_shore_step = step;
    g_shore_cx = cx;
    g_shore_cz = cz;
}

PackedFloat32Array BrickWave::compute_shore_field(int cx, int cz, int half_studs, int step) {
    step = std::max(step, 1);
    const int n = std::max(2 * half_studs / step, 2);
    std::vector<float> g_shore((size_t)n * n * 2, 0.0f);
    std::vector<float> dist((size_t)n * n);
    const float INF = 1.0e9f;
    // THE GROUND, cheaply (Docs/MineWater.md 12.2). The field is a sample
    // every `step` studs, so it never needed a column's exact top: in the
    // biome world a column no edit is near takes the noise's top as the far
    // tier draws it (smooth_top: no brick-jagged surface, no rills, no
    // floating island over it). The exact top -- the whole jagged surface,
    // a river's bricks (TerrainGen2.md 17.2), an overhang, a scan down
    // every course -- was ~130 us a sample on the mine world (590k samples:
    // 75 s of its load, 2026-12-16); this is ~3 us. Columns near an edit
    // still scan, for the dug-pit rule below. Rows on up to 8 threads.
    const bool smooth = biomes_on();
    const uint32_t seed = g_field.seed;
    auto row = [&](int iz) {
        std::shared_lock<std::shared_mutex> rd(g_edit_rw);
        for (int ix = 0; ix < n; ++ix) {
            const int gx = ix * step - half_studs + cx;
            const int gz = iz * step - half_studs + cz;
            const size_t k = (size_t)iz * n + ix;
            if (smooth) {
                const int tx = floor_div(gx, TILE), tz = floor_div(gz, TILE);
                if (highest_edit_near(tx, tz) == INT_MIN && deepest_edit_near(tx, tz) == INT_MAX) {
                    const float g = (float)((brick::smooth_top(seed, gx, gz) + 1) * PLATES_PER_CELL) * PLATE_M;
                    g_shore[k * 2] = g;
                    dist[k] = g < (float)g_sea_level ? INF : 0.0f;
                    continue;
                }
            }
            float ground = (float)(BrickTerrain::surface_plate(gx, gz) + 1) * PLATE_M;
            // Ground dug below the sea where the world as generated was dry
            // is not sea: the sea tiers must not draw in it. Its water is a
            // pool, which fills by flowing (BrickPools, Water.md 12).
            if (ground < (float)g_sea_level
                    && (float)(BrickTerrain::generated_plate(gx, gz) + 1) * PLATE_M
                            >= (float)g_sea_level) {
                // Well over any crest: one plate up, the waves rose over it
                // and the tiers drew sea down a pit dug inland.
                ground = (float)g_sea_level + 100.0f;
            }
            g_shore[k * 2] = ground;
            dist[k] = ground < (float)g_sea_level ? INF : 0.0f;
        }
    };
    {
        const int crew = std::max(1, std::min({ 8, n, (int)std::thread::hardware_concurrency() }));
        std::atomic<int> next{ 0 };
        auto work = [&]() {
            for (int iz = next.fetch_add(1); iz < n; iz = next.fetch_add(1)) {
                row(iz);
            }
        };
        std::vector<std::thread> helpers;
        for (int i = 1; i < crew; ++i) {
            helpers.emplace_back(work);
        }
        work();
        for (std::thread &t : helpers) {
            t.join();
        }
    }
    // Two-pass chamfer distance, in cells: a close enough Euclidean for
    // spacing wave crests, and 160k cells in a couple of milliseconds.
    const float D1 = 1.0f, D2 = 1.41421356f;
    for (int iz = 0; iz < n; ++iz) {
        for (int ix = 0; ix < n; ++ix) {
            float &v = dist[(size_t)iz * n + ix];
            if (ix > 0) v = std::min(v, dist[(size_t)iz * n + ix - 1] + D1);
            if (iz > 0) {
                v = std::min(v, dist[(size_t)(iz - 1) * n + ix] + D1);
                if (ix > 0) v = std::min(v, dist[(size_t)(iz - 1) * n + ix - 1] + D2);
                if (ix + 1 < n) v = std::min(v, dist[(size_t)(iz - 1) * n + ix + 1] + D2);
            }
        }
    }
    for (int iz = n - 1; iz >= 0; --iz) {
        for (int ix = n - 1; ix >= 0; --ix) {
            float &v = dist[(size_t)iz * n + ix];
            if (ix + 1 < n) v = std::min(v, dist[(size_t)iz * n + ix + 1] + D1);
            if (iz + 1 < n) {
                v = std::min(v, dist[(size_t)(iz + 1) * n + ix] + D1);
                if (ix + 1 < n) v = std::min(v, dist[(size_t)(iz + 1) * n + ix + 1] + D2);
                if (ix > 0) v = std::min(v, dist[(size_t)(iz + 1) * n + ix - 1] + D2);
            }
        }
    }
    const float cell_m = (float)step * STUD_M;
    for (size_t k = 0; k < dist.size(); ++k) {
        // Open sea with no shore in the field reads as far out.
        g_shore[k * 2 + 1] = dist[k] >= INF * 0.5f ? 10000.0f : dist[k] * cell_m;
    }
    PackedFloat32Array out;
    out.resize((int64_t)g_shore.size());
    std::copy(g_shore.begin(), g_shore.end(), out.ptrw());
    return out;
}
Array BrickWave::wet_cells(int cell_studs) {
    Array out;
    cell_studs = std::max(cell_studs, 1);
    std::set<std::pair<int, int>> seen;
    for (int iz = 0; iz < g_shore_n; ++iz) {
        for (int ix = 0; ix < g_shore_n; ++ix) {
            if (g_shore[((size_t)iz * g_shore_n + ix) * 2] >= (float)g_sea_level) {
                continue;
            }
            const int cx = (int)std::floor((double)(ix * g_shore_step - g_shore_half + g_shore_cx) / cell_studs);
            const int cz = (int)std::floor((double)(iz * g_shore_step - g_shore_half + g_shore_cz) / cell_studs);
            if (seen.insert({ cx, cz }).second) {
                out.append(Vector2i(cx, cz));
            }
        }
    }
    return out;
}

double BrickWave::group_at(double x, double z, double t) { return group_factor(x, z, t); }
double BrickWave::band_at(double x, double z, double t) { return band_value(x, z, t); }

PackedVector4Array BrickWave::group_uniform_array() {
    PackedVector4Array out;
    for (int j = 0; j < GROUP_COUNT; ++j) {
        const GroupEnvelope &g = GROUPS[j];
        const WaveComponent &w = WAVES[g.follows];
        const double swell_len = w.wavelength * g_wave_gain;
        const double group_speed = 0.5 * std::sqrt(G * swell_len / Math_TAU);
        const double k = Math_TAU / (g.length * g_wave_gain);
        out.push_back(Vector4((float)g.fraction, (float)k,
            (float)std::cos(w.angle), (float)std::sin(w.angle)));
        out.push_back(Vector4((float)(k * group_speed), (float)g.phase, 0.0f, 0.0f));
    }
    return out;
}

void BrickWave::set_swell_steer(double near_m, double far_m) {
    SWELL_NEAR = std::max(near_m, 0.0);
    SWELL_FAR = std::max(far_m, SWELL_NEAR + 1.0);
}

void BrickWave::set_shore_calm(double strength, double fade_m) {
    SHORE_STRENGTH = std::clamp(strength, 0.0, 1.0);
    SHORE_FADE = std::max(fade_m, 1.0);
}

Vector2 BrickWave::shore_calm_uniform() {
    return Vector2((float)SHORE_STRENGTH, (float)SHORE_FADE);
}

Vector4 BrickWave::swell_blend_uniform() {
    return Vector4((float)SWELL_NEAR, (float)SWELL_FAR, (float)SWELL_DRIFT, 0.0f);
}

Vector4 BrickWave::shore_band_uniform() {
    return Vector4((float)(BAND_AMP * g_wave_gain), (float)(Math_TAU / BAND_WAVELENGTH),
        (float)(Math_TAU / BAND_PERIOD), (float)BAND_REACH);
}

namespace {
bool g_river_calm = false;
constexpr double RIVER_OPEN_R = 16.0;   ///< metres looked out for open water
constexpr double RIVER_NARROW_LO = 5.0; ///< open within it under this: a river, calm
constexpr double RIVER_NARROW_HI = 12.0; ///< ...over this: the sea's full swell
constexpr double RIVER_AMP = 0.03;      ///< the ripple, metres
constexpr double RIVER_LEN = 4.0;       ///< metres between its crests
constexpr double RIVER_SPEED = 0.8;     ///< metres a second, downstream
constexpr double RIVER_AHEAD = 30.0;    ///< metres looked along the banks for the wider way
/// How much of the swell narrow water keeps (0 a river .. 1 open water),
/// and the ripple running along it. water's sea_wave.gdshaderinc
/// river_shape, the same samples of the same field.
double river_shape(double x, double z, double dist, double t, double &narrow) {
    narrow = 1.0;
    if (!g_river_calm || dist >= RIVER_OPEN_R) {
        return 0.0;
    }
    double open = dist;
    open = std::max(open, field_distance(x + RIVER_OPEN_R, z));
    open = std::max(open, field_distance(x - RIVER_OPEN_R, z));
    open = std::max(open, field_distance(x, z + RIVER_OPEN_R));
    open = std::max(open, field_distance(x, z - RIVER_OPEN_R));
    narrow = smoothstep_d(RIVER_NARROW_LO, RIVER_NARROW_HI, open);
    if (narrow >= 1.0) {
        return 0.0;
    }
    // Along the banks: across the distance's slope, the way the water widens.
    const double e = 2.8;
    const double gx = field_distance(x + e, z) - field_distance(x - e, z);
    const double gz = field_distance(x, z + e) - field_distance(x, z - e);
    double ax = -gz, az = gx;
    const double l = std::sqrt(ax * ax + az * az);
    if (l < 1e-6) {
        return 0.0;
    }
    ax /= l;
    az /= l;
    if (field_distance(x - ax * RIVER_AHEAD, z - az * RIVER_AHEAD)
            > field_distance(x + ax * RIVER_AHEAD, z + az * RIVER_AHEAD)) {
        ax = -ax;
        az = -az;
    }
    const double k = Math_TAU / RIVER_LEN;
    return RIVER_AMP * (1.0 - narrow) * std::sin(k * (ax * x + az * z) - k * RIVER_SPEED * t);
}
} // namespace

void BrickWave::set_river_calm(bool on) { g_river_calm = on; }
bool BrickWave::get_river_calm() { return g_river_calm; }

double BrickWave::height_at(double x, double z, double t) {
    // One field query a sample, for the shore ramp. That is an fBm evaluation
    // where there used to be none, so this is a per-BODY call and not a
    // per-vertex one -- which is what `sample_heights` is for.
    const double taper = shore_taper(x, z);
    const double dist = field_distance(x, z);
    // 0 near land (steered to the shore), 1 in open ocean (directional).
    const double open = smoothstep_d(SWELL_NEAR, SWELL_FAR, dist);
    double swell = 0.0;
    for (int i = 0; i < WAVE_COUNT; ++i) {
        const WaveComponent &w = WAVES[i];
        const double len = w.wavelength * g_wave_gain;
        const double k = Math_TAU / len;
        const double directional = std::sin((std::cos(w.angle) * x + std::sin(w.angle) * z) * k
                - omega(len) * t + w.phase);
        // + omega t: the phase is constant where k dist + w t is, so the
        // crest moves to smaller distance -- toward the shore.
        const double steered = std::sin(k * std::min(dist, SWELL_FAR) + omega(len) * t + w.phase
                + swell_drift(i, x, z));
        swell += w.amplitude * g_wave_gain * (steered * (1.0 - open) + directional * open);
    }
    // The swell, shaped by the groups and dying in the shallows, and the
    // shore band on top of it: the same expression the shader draws.
    double narrow = 1.0;
    const double ripple = river_shape(x, z, dist, t, narrow);
    return g_sea_level + taper * group_factor(x, z, t) * swell_near_shore(dist) * swell * narrow
            + band_value(x, z, t) * narrow + ripple;
}

/// The surface as the pieces actually sit. Gameplay uses the CONTINUOUS height
/// -- a swimmer should not teleport 0.42 m -- and presentation uses this one.
/// Both come from the same expression, which is the property that matters.
double BrickWave::stepped_at(double x, double z, double t) {
    const double step = get_step_metres();
    return std::floor(height_at(x, z, t) / step) * step;
}

PackedFloat32Array BrickWave::sample_heights(const PackedVector2Array &points, double t) {
    PackedFloat32Array out;
    out.resize(points.size());
    float *w = out.ptrw();
    for (int i = 0; i < points.size(); ++i) {
        const Vector2 p = points[i];
        w[i] = (float)height_at(p.x, p.y, t);
    }
    return out;
}

PackedVector4Array BrickWave::uniform_array() {
    PackedVector4Array out;
    for (int i = 0; i < WAVE_COUNT; ++i) {
        const WaveComponent &w = WAVES[i];
        // Gained here -- amplitude AND wavelength -- so the shader has no
        // knob of its own to disagree with.
        const double len = w.wavelength * g_wave_gain;
        const double k = Math_TAU / len;
        out.push_back(Vector4((float)(w.amplitude * g_wave_gain), (float)k,
            (float)std::cos(w.angle), (float)std::sin(w.angle)));
        out.push_back(Vector4((float)omega(len), (float)w.phase, 0.0f, 0.0f));
    }
    return out;
}

double BrickWave::terrace_studs() {
    double slope = 0.0;
    for (int i = 0; i < WAVE_COUNT; ++i) {
        // Gain cancels: it scales both. That is the point of it.
        slope += Math_TAU * (WAVES[i].amplitude * g_wave_gain)
                / (WAVES[i].wavelength * g_wave_gain);
    }
    return (get_step_metres() / std::max(slope, 1e-4)) / (double)STUD_M;
}

void BrickWave::_bind_methods() {
    ClassDB::bind_static_method("BrickWave", D_METHOD("component_count"),
        &BrickWave::component_count);
    ClassDB::bind_static_method("BrickWave", D_METHOD("set_sea_level", "m"),
        &BrickWave::set_sea_level);
    ClassDB::bind_static_method("BrickWave", D_METHOD("get_sea_level"), &BrickWave::get_sea_level);
    ClassDB::bind_static_method("BrickWave", D_METHOD("set_wave_gain", "g"),
        &BrickWave::set_wave_gain);
    ClassDB::bind_static_method("BrickWave", D_METHOD("get_wave_gain"),
        &BrickWave::get_wave_gain);
    ClassDB::bind_static_method("BrickWave", D_METHOD("get_shore_taper_depth"),
        &BrickWave::get_shore_taper_depth);
    ClassDB::bind_static_method("BrickWave", D_METHOD("shore_gain", "x", "z"),
        &BrickWave::shore_gain);
    ClassDB::bind_static_method("BrickWave", D_METHOD("get_step_metres"),
        &BrickWave::get_step_metres);
    ClassDB::bind_static_method("BrickWave", D_METHOD("height_at", "x", "z", "t"),
        &BrickWave::height_at);
    ClassDB::bind_static_method("BrickWave", D_METHOD("stepped_at", "x", "z", "t"),
        &BrickWave::stepped_at);
    ClassDB::bind_static_method("BrickWave", D_METHOD("sample_heights", "points", "t"),
        &BrickWave::sample_heights);
    ClassDB::bind_static_method("BrickWave", D_METHOD("uniform_array"), &BrickWave::uniform_array);
    ClassDB::bind_static_method("BrickWave", D_METHOD("group_uniform_array"),
        &BrickWave::group_uniform_array);
    ClassDB::bind_static_method("BrickWave", D_METHOD("shore_band_uniform"),
        &BrickWave::shore_band_uniform);
    ClassDB::bind_static_method("BrickWave", D_METHOD("swell_blend_uniform"),
        &BrickWave::swell_blend_uniform);
    ClassDB::bind_static_method("BrickWave", D_METHOD("set_swell_steer", "near_m", "far_m"),
        &BrickWave::set_swell_steer);
    ClassDB::bind_static_method("BrickWave", D_METHOD("set_shore_calm", "strength", "fade_m"),
        &BrickWave::set_shore_calm);
    ClassDB::bind_static_method("BrickWave", D_METHOD("shore_calm_uniform"),
        &BrickWave::shore_calm_uniform);
    ClassDB::bind_static_method("BrickWave", D_METHOD("set_river_calm", "on"), &BrickWave::set_river_calm);
    ClassDB::bind_static_method("BrickWave", D_METHOD("get_river_calm"), &BrickWave::get_river_calm);
    ClassDB::bind_static_method("BrickWave", D_METHOD("band_depth", "x", "z"),
        &BrickWave::band_depth);
    ClassDB::bind_static_method("BrickWave", D_METHOD("shore_distance", "x", "z"),
        &BrickWave::shore_distance);
    ClassDB::bind_static_method("BrickWave", D_METHOD("build_shore_field", "half_studs", "step"),
        &BrickWave::build_shore_field);
    ClassDB::bind_static_method("BrickWave", D_METHOD("compute_shore_field", "cx", "cz", "half_studs", "step"), &BrickWave::compute_shore_field);
    ClassDB::bind_static_method("BrickWave", D_METHOD("install_shore_field", "cx", "cz", "half_studs", "step", "field"), &BrickWave::install_shore_field);
    ClassDB::bind_static_method("BrickWave", D_METHOD("wet_cells", "cell_studs"),
        &BrickWave::wet_cells);
    ClassDB::bind_static_method("BrickWave", D_METHOD("group_at", "x", "z", "t"),
        &BrickWave::group_at);
    ClassDB::bind_static_method("BrickWave", D_METHOD("band_at", "x", "z", "t"),
        &BrickWave::band_at);
    ClassDB::bind_static_method("BrickWave", D_METHOD("terrace_studs"), &BrickWave::terrace_studs);
}
