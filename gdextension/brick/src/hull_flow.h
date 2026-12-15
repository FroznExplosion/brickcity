#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/vector3i.hpp>

#include <vector>

using namespace godot;

/// Water inside a hull, the automaton's flow (Docs/Hulls.md 5; scripts/hulls/hull_water.gd
/// keeps the holes, the pumps and the bookkeeping and calls this for the flow).
///
/// A fill a cell on the hull's air grid; water stands only in passable cells
/// (inside air, open doorways). A step runs `passes` passes over the cells whose
/// water moved last time, and what they touched: down the ship's down first (to
/// full), then aside (a share of the difference, weighted toward the low side),
/// then up where a cell is over full. A transfer under `still` is no move, so a
/// pool at rest drops out of the moving set and costs nothing until something
/// touches it (water added, the ship tipped: `wake_all`).
///
/// Was GDScript (hull_water.gd's _flow): a flooded boat's 2,700 wet cells,
/// rolling, cost more than the frame.
class HullFlow : public RefCounted {
    GDCLASS(HullFlow, RefCounted)

protected:
    static void _bind_methods();

public:
    void setup(Vector3i dims);
    /// Which cells water may stand in: HullAir's states (INSIDE passes) and the
    /// cells of doors that are open now.
    void set_passable(const PackedByteArray &state, int inside_state, const PackedInt32Array &open_door_cells);

    /// A cell's water, uncapped. Not named `get`: Godot 4.8 refuses a method
    /// that shadows Object.get, and scripts then call Object.get(StringName).
    float amount(int i) const;
    /// Capped at full: what is drawn and what weighs.
    float level(int i) const;
    void set_fill(int i, float v);
    /// `v` added to cell `i` (taken if negative, never below 0); it moves next step.
    float add(int i, float v);
    bool is_passable(int i) const;

    /// `passes` passes. `lateral` four grid steps aside, `weights` theirs.
    /// Returns whether any water moved.
    bool flow(int down_step, const PackedInt32Array &lateral, const PackedFloat32Array &weights,
            int passes, float side, float up, float dry, float still);
    void wake_all();

    PackedInt32Array wet() const;
    int wet_count() const;
    int moving_count() const;
    double total() const;
    /// The water as a mesh (Docs/Hulls.md 8), in the grid's own metres (a cell
    /// `stud` square by `plate` high): a top on each wet cell with none over it,
    /// at its level, and a side toward each passable cell beside it that stands
    /// lower. [vertices, normals, colours], triangles; a colour's red is its foam:
    /// a top beside a hole the sea came in at (`inflow_cells`: the cells beside
    /// those holes) 1, against a wall 0.75, else 0; a side 0.8 at its lip, 0.2 at
    /// its foot. Empty arrays when nothing is wet enough to draw.
    /// Was GDScript (SpaceStation._draw_water): up to 70 ms for a flooding boat.
    Array mesh(float stud, float plate, const PackedInt32Array &inflow_cells) const;
    /// HullAir's grid from a chunk's bricks (Docs/Hulls.md 2): per cell SOLID (1)
    /// where `solid` is non-zero, else what `state` has if it is `keep_a` or
    /// `keep_b` (doors, holes kept as walls), else EMPTY (0). `state` empty: all
    /// EMPTY but the bricks.
    static PackedByteArray air_regrid(const PackedByteArray &state, const PackedByteArray &solid,
            int keep_a, int keep_b);
    /// HullAir's two fills: every EMPTY cell the chunk's edge reaches through EMPTY
    /// cells becomes `outside`, every other EMPTY cell `inside`, labelled by its
    /// room (6-joined). Anything not EMPTY is a wall. [state, comp (per cell its
    /// room 0.., or -1), sizes (cells a room), firsts (a room's first cell)].
    /// Was GDScript: 250 ms for a ship.
    static Array air_fill(const PackedByteArray &state, Vector3i dims, int outside, int inside);
    /// Thin film under `dry` taken away by the flow, all told.
    double get_dried() const { return dried; }

private:
    Vector3i dims;
    std::vector<float> fill;
    std::vector<uint8_t> pass;
    std::vector<uint8_t> in_wet;
    std::vector<int32_t> wet_list;
    std::vector<uint8_t> in_moving;
    std::vector<int32_t> moving;
    double dried = 0.0;

    int move(int i, int step) const;
    void mark_wet(int i);
    void mark_moving(int i, std::vector<int32_t> &into, std::vector<uint8_t> &flag);
    void compact_wet();
};
