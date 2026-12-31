#pragma once

// THE WORLD'S DESIGN (Docs/WorldDesigner.md): what the player drew over the
// generator -- hills, painted biomes, rivers, trails, dug tunnels. A layer
// BETWEEN the generator and the world's edits: the generator reads it as it
// makes a column, so a designed chunk nobody dug in is made fresh each visit
// and is never saved. Only the design is.
//
// Immutable once published: GenParams holds a shared pointer to one, a change
// makes another (its brush tiles shared, only the touched ones copied). Pure
// data and arithmetic: no engine object is kept.
//
// Two scales:
//   * FEATURES: a shape with a middle and a radius (a mountain, a flat, a
//     biome's patch), any size up to tens of kilometres for a few numbers;
//   * BRUSH TILES: a node every DESIGN_G studs (2.8 m) where a brush went.
//
// Lines (rivers, trails) and tunnels are points in studs across and metres up.

#include <cstdint>
#include <memory>
#include <string>
#include <unordered_map>
#include <vector>

#include <godot_cpp/variant/dictionary.hpp>

namespace brick {

constexpr int DESIGN_G = 8;      ///< studs a brush node
constexpr int DESIGN_T = 32;     ///< nodes a side of a brush tile
constexpr int DESIGN_TILE_STUDS = DESIGN_G * DESIGN_T;

struct DesignTile {
    float h[DESIGN_T * DESIGN_T] = {};          ///< metres on the ground
    uint8_t biome[DESIGN_T * DESIGN_T] = {};    ///< surface biome + 1, 0 the generator's
    uint8_t cave[DESIGN_T * DESIGN_T] = {};     ///< underground biome + 1, 0 the generator's
    uint8_t amount[DESIGN_T * DESIGN_T] = {};   ///< caves x: 0 as generated, else (v - 1) / 32
};

enum DesignKind {
    DK_RAISE = 0,   ///< up (or down) by `amount` metres; `rough` makes it a ragged mountain
    DK_FLATTEN,     ///< to `amount` metres over the sea line
    DK_BIOME,       ///< a surface biome
    DK_CAVES,       ///< caves x `amount`
    DK_CAVE_BIOME,  ///< an underground biome
    DK_NO_RIVER,    ///< no river, stream or network lake here
    DKIND_COUNT
};

struct DesignFeature {
    int kind = DK_RAISE;
    float x = 0.0f, z = 0.0f;   ///< metres
    float r = 100.0f;           ///< metres
    float soft = 0.5f;          ///< share of the radius the edge blends over
    float amount = 0.0f;
    float rough = 0.0f;         ///< 0 smooth .. 1 ridged
    int biome = -1;
    uint32_t salt = 0;
};

struct DesignLine {
    std::vector<float> p;   ///< x, z (metres), height (absolute metres; trails only) a point
    float width = 3.0f;     ///< metres
    int material = 0;
    std::vector<uint8_t> bridged;   ///< a trail's pieces that are bridges: no ground is moved
    int count() const { return (int)(p.size() / 3); }
};

/// Something dug underground: a run of balls from a to b (a == b: one ball).
/// A TUNNEL has rough walls and a floor to walk on; the 3D brushes' CARVE,
/// FILL and BIOME are plain balls, so what is cut is what was shown. A later
/// one wins where they overlap (carved, then filled: rock again).
/// A ROOM is a cavern: a and b are on its FLOOR, `r` is half its width and `h`
/// its height (at a; r2, h2 at b), its roof a vault. With `sea` it is a sea
/// cave: what is open in it under the sea line is the sea's water, and rock is
/// kept round it so the caves beside it stay dry.
enum DigOp { DIG_TUNNEL = 0, DIG_CARVE, DIG_FILL, DIG_BIOME, DIG_ROOM, DIG_COUNT };
struct DesignTunnel {
    float ax, ay, az, bx, by, bz;   ///< absolute metres
    float r;
    int op = DIG_TUNNEL;
    int biome = -1;                 ///< DIG_BIOME's
    float r2 = 0.0f, h = 0.0f, h2 = 0.0f, rough = 0.0f;   ///< DIG_ROOM's
    bool sea = false;
    int floor = 0;                  ///< the material of its floor, 0 the rock's
    bool hold = true;               ///< its roof arches: it does not come down whole (TerrainCollapse)
    /// Metres from its line past which nothing of it reaches.
    float reach() const { return (op == DIG_ROOM ? (r > r2 ? r : r2) * 1.3f + (sea ? 6.0f : 1.0f) : r * 1.3f + 1.0f); }
};

/// A BRIDGE: ground (or planks) OVER the ground, made as a floating island's
/// runs are (BColumn::sky_*), so every reader of the world knows it already.
/// a and b are its deck's top at the ends, absolute metres.
enum SpanKind { SPAN_ROCK = 0, SPAN_WOOD, SPAN_STONE, SPAN_ROPE, SPAN_COUNT };
struct DesignSpan {
    float ax, ay, az, bx, by, bz;
    float width = 3.0f;     ///< metres, between its rails
    float rise = 0.0f;      ///< metres the middle stands over the line of its ends (a rope's hangs)
    float thick = 2.0f;     ///< metres of rock at the middle (SPAN_ROCK)
    float gap = 8.0f;       ///< metres between its legs, 0 none
    int kind = SPAN_ROCK;
    uint32_t salt = 0;
    float reach() const { return width * 0.5f * (kind == SPAN_ROCK ? 1.9f : 1.0f) + 3.0f; }
};
/// A run of courses of a span over one column. `leg`: it goes on down to the
/// ground. Materials 0: the ground's own there.
struct SpanRun {
    int lo = 0, hi = 0;
    bool leg = false;
    uint8_t top = 0, under = 0, stone = 0, ud = 0;
    uint16_t span = 0;
};

/// What the design says of one column, besides its height.
struct DesignAt {
    int biome = -1;
    int cave_biome = -1;
    float caves = 1.0f;
    float ridge = 0.0f;     ///< how much of a mountain's rock and overhangs it takes
    float flat = 0.0f;      ///< how much a Flatten holds here: its ground is not ragged
    bool tunnel = false;    ///< something is dug over or under it
    bool sea = false;       ///< a sea cave is in reach of it
    float dug_lo = 1e9f;    ///< the lowest anything is dug, absolute metres
};

struct TrailAt {
    float w = 0.0f;      ///< 1 on the trail, falling to 0 over its shoulder
    float h = 0.0f;      ///< its height, absolute metres
    int material = 0;
    bool on = false;     ///< on the trail itself
};

class Design {
public:
    std::vector<DesignFeature> features;
    std::vector<DesignLine> rivers, trails;
    std::vector<DesignTunnel> tunnels;
    std::vector<DesignSpan> spans;
    /// Springs out of a rock face: column key(x, z) -> the course it runs from.
    std::unordered_map<int64_t, int> springs;
    bool any_dry = false;   ///< derived: a "no rivers" is among the features
    bool any_sea = false;   ///< derived: a sea cave is among the digs
    /// The river networks are worked out over the ground AS DESIGNED. Off, they
    /// keep the courses they had, and cut through what was raised over them.
    bool reroute = false;
    std::unordered_map<int64_t, std::shared_ptr<const DesignTile>> tiles;

    /// The lookup buckets, after the lists change.
    void index();
    bool empty() const { return features.empty() && rivers.empty() && trails.empty() && tunnels.empty() && tiles.empty() && spans.empty() && springs.empty(); }

    /// The ground at (x, z) studs, metres over the sea line, `h` as generated.
    float height(float h, int x, int z) const;
    /// The rest of what it says of the column.
    DesignAt at(int x, int z) const;
    TrailAt trail(int x, int z) const;
    bool dry(float fx, float fz) const;
    /// The cell's middle (metres): 1 dug out, -1 filled in, 0 as generated.
    int dug(float fx, float fy, float fz) const;
    /// The underground biome painted there, -1 none.
    int dug_biome(float fx, float fy, float fz) const;
    /// The floor of a cavern under the cell's middle (the cell is its first
    /// under the air): its material, 0 none said.
    int dug_floor(float fx, float fy, float fz) const;
    /// Is an open cell there, under the sea line, a sea cave's water?
    bool sea_wet(float fx, float fy, float fz) const;
    /// Is a cavern whose roof holds under any of this box (metres)?
    bool roof_holds(float x0, float y0, float z0, float x1, float y1, float z1) const;
    /// The bridges over a column: their runs, at most `most`; how many.
    int span_runs(int x, int z, SpanRun *out, int most) const;
    bool span_near(int x, int z) const;
    /// ... or over any column of a rectangle of studs.
    bool span_near_rect(int x0, int z0, int x1, int z1) const;
    /// Do this and `o` make the same ground, biomes and rivers (they may differ
    /// underground and in their trails)? The river networks and lakes keep.
    bool same_ground(const Design &o) const;

    static int64_t key(int a, int b) { return ((int64_t)a << 32) ^ (int64_t)(uint32_t)b; }
    const DesignTile *tile_at(int nx, int nz, int &i) const;

private:
    std::unordered_map<int64_t, std::vector<uint32_t>> fb_, tb_, ub_, sb_;   ///< features, trail pieces, tunnels, spans
    struct Piece {
        uint32_t line, seg;
    };
    std::vector<Piece> pieces_;
};

/// The design a Dictionary describes (its lists; the brush tiles are bytes
/// under "tiles", Vector2i -> PackedByteArray). Null when it holds nothing.
std::shared_ptr<Design> design_from_dict(const godot::Dictionary &d);
godot::Dictionary design_tiles_to_dict(const Design &d);

} // namespace brick
