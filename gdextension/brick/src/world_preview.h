#pragma once

// WorldPreview -- a world that is only looked at and drawn on (the world menu's
// 3D view and the designer; Docs/WorldDesigner.md). It holds its own copy of
// the generator's settings and a design, apart from the live world's: nothing
// asked of it touches the ground being played on.
//
// Every query is safe from a worker, also while the main thread changes it: a
// query takes the world as it was when it began. Changes (set_world, set_lists,
// brush) are the main thread's.

#include "terrain_biomes.h"
#include "world_design.h"

#include <memory>
#include <mutex>
#include <vector>

#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/rect2i.hpp>
#include <godot_cpp/variant/vector2i.hpp>
#include <godot_cpp/variant/vector3.hpp>
#include <godot_cpp/variant/vector3i.hpp>

class WorldPreview : public godot::RefCounted {
    GDCLASS(WorldPreview, godot::RefCounted);

    struct World {
        brick::GenParams p;
        uint32_t seed = 1;
        uint32_t mark = 0;
    };
    mutable std::mutex mx_;
    std::shared_ptr<const World> world_;
    std::shared_ptr<const brick::Design> design_;   ///< never null
    std::vector<std::shared_ptr<const brick::Design>> marks_;

    std::shared_ptr<const World> get() const;
    /// `ground`: it may change the ground (the river networks are made again).
    void publish(std::shared_ptr<const brick::Design> d, bool ground = true);

protected:
    static void _bind_methods();

public:
    /// What is round a place, for a stamp: a square of brush nodes 2 r across
    /// {n, y (its middle's ground, metres over the sea), h, biome, cave, amount}.
    godot::Dictionary grab(int x, int z, double r_m) const;
    /// A grabbed piece of land put down: turned `turns` quarters, flipped, its
    /// ground moved by `dy`, blended in at its edge.
    void stamp(godot::Dictionary piece, int x, int z, int turns, bool flip, double dy);
    /// Can a walker get from the cave at `at` (studs, metres up) to the open
    /// ground? {"ok", "seen"}. And the shortest ramp out of it: [x, z, y, ...].
    godot::Dictionary way_in(godot::Vector3 at) const;
    godot::PackedFloat32Array way_out(godot::Vector3 at) const;
    /// Can a boat so wide, high over the water and deep get from (x, z) to the
    /// open sea? {"ok", "at" (the furthest it got), "berth"}.
    godot::Dictionary boat_way(int x, int z, double width_m, double high_m, double deep_m) const;
    /// Metres of rock over a place, and over the nearest open air above it.
    /// The top plate at (x, z) the world will have, cell by cell: `tops` is the
    /// column's own height, and ragged ground stands up to 3 m off it in a fifth of
    /// the columns. `islands`: a floating island over it counts (surface_plate).
    int top_plate(int x, int z, bool islands) const;
    double roof_over(godot::Vector3 at) const;

    enum Brush { RAISE = 0, SMOOTH, FLATTEN, BIOME, CAVES, CAVE_BIOME, ERASE };

    WorldPreview();
    /// Seed, settings (get_gen_params' shape) and the whole design (its lists
    /// and brush tiles).
    void set_world(int64_t seed, godot::Dictionary params, godot::Dictionary design);
    void set_seed(int64_t seed, godot::Dictionary params);
    /// The design's lists (features, rivers, trails, tunnels, reroute), the
    /// brush tiles kept.
    void set_lists(godot::Dictionary design);
    godot::Dictionary get_tiles() const;
    int tile_count() const;
    /// The brush tiles as they are now, to come back to (undo).
    int keep_tiles();
    int keep_no_tiles();
    void restore_tiles(int id);

    /// One dab at stud (x, z), `r_m` metres across its half (at most 400).
    /// `amount`: metres (RAISE), 0..1 (SMOOTH, ERASE), metres over the sea
    /// (FLATTEN), x (CAVES). `biome`: an index, -1 the generator's own. Returns
    /// the studs it changed.
    godot::Rect2i brush(int op, int x, int z, double r_m, double soft, double amount, int biome);

    /// RGB8, as BrickTerrain.gen_preview; mode 2 a cut `depth_m` down.
    godot::PackedByteArray map(int cx, int cz, int w, int h, int step, int mode, double depth_m) const;
    /// Top courses of nx x nz columns from (x0, z0).
    godot::PackedInt32Array tops(int x0, int z0, int step, int nx, int nz) const;
    /// Is any of nx x nz columns from (x0, z0) under a lake or a river?
    bool wet(int x0, int z0, int step, int nx, int nz) const;
    /// Rows [row0, row1) of the 3D view's block, RGBA8: x fastest, then DOWN
    /// from course `top_b` (`step_b` courses a cell), then z. A is the kind.
    godot::PackedByteArray block(int x0, int z0, int step, int nx, int top_b, int step_b, int ny, int row0, int row1) const;
    /// The first cell shown along a ray through a block's cells (the 3D view's
    /// own walk): from `o` along `d`, metres in the block's frame (y down), the
    /// block clipped to cells [lo, hi). {} or {"pos", "cell",
    /// "kind", "axis" (0 x, 1 y, 2 z: the way the face it met looks)}.
    static godot::Dictionary pick(godot::PackedByteArray cells, godot::Vector3i dims, godot::Vector3 cell_m,
            godot::Vector3 o, godot::Vector3 d, godot::Vector3i lo, godot::Vector3i hi, bool xray, int shown);
    /// `cells` with `part` (size `ps`) laid in at `at`.
    static godot::PackedByteArray paste(godot::PackedByteArray cells, godot::Vector3i dims, godot::PackedByteArray part,
            godot::Vector3i at, godot::Vector3i ps);
    /// The share of the ground's cells round a stud that are cave, down 100 m.
    double cave_share(int x, int z, double r_m) const;
    /// What stands at a stud: height_m (over the sea), biome, cave biomes, water.
    godot::Dictionary column(int x, int z) const;
    godot::PackedColorArray cave_colours() const;

    /// The way a trail would take between two places (studs), round cliffs and
    /// water. `blocked`: Rect2is no trail may cross (houses). It may begin and
    /// end anywhere within `from_r` / `to_r` studs. {"ok", "pts" (x, z, ...),
    /// "why" when not ok, "fords"}; not ok: the way to where it is stopped.
    godot::Dictionary route(godot::Vector2i from, int from_r, godot::Vector2i to, int to_r, godot::Array blocked, double bridge_m) const;
    /// A trail's heights along `pts` (metres, absolute) and what is wrong with
    /// it: {"h", "cut" (metres dug or banked a point), "bad": [[i, why], ...],
    /// "grade" (the steepest), "length_m", "fords"}.
    godot::Dictionary trail_profile(godot::PackedInt32Array pts, godot::PackedInt32Array bridges) const;

    /// Saved cells (records of `size` bytes that begin with x, y, z as int32)
    /// without those over the Rect2is' columns (WorldDesign.clear_saved).
    /// The 16-stud squares (Rect2i, studs) that hold a saved cell of `records`
    /// and whose ground stands otherwise here than in `was`: the player's edits
    /// there would float or be buried.
    godot::Array moved_squares(const godot::Ref<WorldPreview> &was, godot::PackedByteArray records, int size) const;
    static godot::PackedByteArray drop_boxes(godot::PackedByteArray records, int size, godot::PackedInt32Array boxes);
    /// The same, whole columns: `rects` Rect2i.
    static godot::PackedByteArray drop_columns(godot::PackedByteArray records, int size, godot::Array rects);
};

VARIANT_ENUM_CAST(WorldPreview::Brush);
