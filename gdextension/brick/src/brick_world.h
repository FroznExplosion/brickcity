#ifndef BRICK_WORLD_H
#define BRICK_WORLD_H

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/color.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/vector2i.hpp>
#include <godot_cpp/variant/vector3.hpp>
#include <godot_cpp/variant/vector3i.hpp>

#include "brick_types.h"
#include "strength_tree.h"

#include <unordered_map>

#include <atomic>
#include <deque>
#include <map>
#include <utility>
#include <memory>
#include <thread>
#include <unordered_set>
#include <vector>

using namespace godot;

/// Resident destruction state. Plan.md section 3.
///
/// This class OWNS the brick world -- it is not a stateless helper the way a
/// geometry utility would be. GDScript talks to it in deltas: place a block,
/// apply a hit, ask for a mesh. Block data never crosses the boundary.
///
/// M0 scope: the archetype library, dense chunks, integer grid transforms, and
/// mesh building with face culling. Connectivity, stress, clusters and LOD land
/// in M1 through M4 on top of exactly this data layout.
///
/// Registered as RefCounted and held by one autoload. It becomes a real engine
/// singleton when more than one system needs it.
class BrickWorld : public RefCounted {
    GDCLASS(BrickWorld, RefCounted);

protected:
    static void _bind_methods();

public:
    BrickWorld();
    ~BrickWorld();

    // --- archetype library -------------------------------------------------

    /// Bake a part type that fills its bounding box. Size is (studs, plates, studs).
    int bake_archetype(const String &name, Vector3i size, float mass);

    /// Bake a part that does NOT fill its bounding box.
    ///
    ///   cells    size.x*size.y*size.z, 1 where the part is solid. Empty = full box.
    ///   studs    size.x*size.z, 1 where the top carries a stud. Empty = all.
    ///   sockets  size.x*size.z, 1 where the underside accepts one. Empty = all.
    ///
    /// This is the seam for slopes, arches, brackets and anything else spec
    /// section 2 calls a curve. Occupancy, connectivity, stress, meshing and
    /// collision all read the mask, so nothing downstream assumes a box.
    int bake_shaped_archetype(const String &name, Vector3i size, float mass,
            const PackedByteArray &cells, const PackedByteArray &studs,
            const PackedByteArray &sockets);

    /// Bake an ORIENTED copy of an existing archetype. Docs/BuildMode.md
    /// section 3: orientation is baked as separate archetypes, never stored on
    /// a block, because the alternative puts a rotation on the hot path to save
    /// memory that is not scarce.
    ///
    /// `yaw` is quarter turns about +Y, 0..3 -- both axes are studs, so this is
    /// always integer. `flip` is 180 degrees about X, which leaves every extent
    /// unchanged and swaps which face carries studs. Those eight are the only
    /// grid-legal orientations; a sideways brick is not one of them and cannot
    /// be (section 2.1).
    ///
    /// Returns the id of an EXISTING archetype when the result is identical to
    /// one -- a square brick yawed 90 degrees is the brick it already was, so
    /// callers should expect a many-to-one mapping.
    int bake_variant(int base_archetype, const String &name, int yaw, bool flip);

    /// Face masks, two bits per column: 0 none, 1 stud, 2 socket. Empty arrays
    /// keep the default -- studs up, sockets down.
    int bake_faced_archetype(const String &name, Vector3i size, float mass,
            const PackedByteArray &cells, const PackedByteArray &up_face,
            const PackedByteArray &down_face);

    /// Give a part studs on its LATERAL faces. Six ints per stud:
    /// cell x, y, z then the outward normal dx, dy, dz.
    ///
    /// These are what a sideways frame attaches to. See `get_side_studs`.
    /// Give a part an AUTHORED surface: triangles in its own local metres,
    /// three positions and three normals each. The face bake draws these in
    /// place of voxel faces; nothing else changes -- connectivity, stress and
    /// collision still read the cell mask (gap 8, Docs/BuildMode.md section 10).
    ///
    /// Winding does not matter: each triangle is turned to face along its
    /// normals. Pass empty arrays to go back to voxel faces.
    void set_archetype_mesh(int archetype_id, const PackedVector3Array &positions,
            const PackedVector3Array &normals);
    int get_archetype_mesh_triangles(int archetype_id) const;

    /// Give a part CONVEX HULLS to collide as, each a PackedVector3Array of at
    /// least four points in its own local metres. Both collision paths -- one
    /// body shape per block, and a standing building's merged boxes -- then use
    /// one shared convex shape per hull for it instead of boxes. Pass an empty
    /// array to go back to boxes.
    void set_archetype_hulls(int archetype_id, const Array &hulls);
    int get_archetype_hull_count(int archetype_id) const;

    void set_side_studs(int archetype_id, const PackedInt32Array &studs);
    PackedInt32Array get_archetype_side_studs(int archetype_id) const;

    /// Exposed side studs of a placed block, in WORLD TICKS.
    ///
    /// One dictionary per stud: `lo` and `hi` are the owning cell's tick box,
    /// `dir` is the outward normal in world axes. A stud is left out when the
    /// cell beyond it in this chunk is filled -- it is buried and nothing can
    /// clip to it.
    ///
    /// The caller turns these into a frame: the face plane is `lo` or `hi`
    /// along `dir`'s axis, and a frame whose origin puts its build plane there
    /// meets the stud exactly, whatever the stud/plate parity would otherwise
    /// allow (Docs/BuildMode.md section 2.2).
    Array get_side_studs(int chunk_id, int block_id) const;

    /// What a part offers on its top and bottom faces, per column, for a UI or
    /// a probe. Length is size.x * size.z.
    PackedByteArray get_archetype_up_face(int archetype_id) const;
    PackedByteArray get_archetype_down_face(int archetype_id) const;

    int get_archetype_count() const;
    Vector3i get_archetype_size(int archetype_id) const;
    String get_archetype_name(int archetype_id) const;
    bool is_archetype_full_box(int archetype_id) const;
    int get_archetype_solid_cells(int archetype_id) const;

    // --- chunks ------------------------------------------------------------

    /// Create a dense chunk. origin is in absolute grid coords, dims in cells.
    int create_chunk(Vector3i origin, Vector3i dims);
    int get_chunk_count() const;
    Vector3i get_chunk_origin(int chunk_id) const;
    Vector3i get_chunk_dims(int chunk_id) const;

    /// Place a block with its min corner at an ABSOLUTE grid cell. Returns the
    /// block id, or -1 if it would leave the chunk or overlap something.
    /// `decorative` places the block in the interior role (Block::decorative)
    /// AND KEEPS THE FACE BAKE VALID.
    ///
    /// That second half is the whole reason the argument exists rather than
    /// leaving set_blocks_decorative to do it afterwards. A decorative block is
    /// not in the bake, so placing one changes nothing the bake holds -- and
    /// invalidating it anyway is what made opening one room in a 50,000-brick
    /// building cost 225 ms, 56% of it re-baking faces that had not moved.
    int place_block(int chunk_id, Vector3i cell, int archetype_id, int colour,
            bool decorative = false);

    // --- editing -----------------------------------------------------------
    //
    // Damage and editing are different operations and must stay different.
    // kill_block DESTROYS: the brick is gone and its cells stay claimed, so
    // nothing can be rebuilt into a crater. remove_block UNDOES a placement:
    // the cells come back and the space is reusable. Build mode needs the
    // second and must never get the first (Docs/BuildMode.md section 10).

    /// Take a block out of the chunk and give its cells back. Returns true if
    /// anything was removed. The block RECORD survives as a tombstone owning no
    /// cells, so block ids stay stable for everything that keys on them.
    bool remove_block(int chunk_id, int block_id);

    /// Would this part fit here? Pure occupancy: every solid cell of the
    /// archetype in bounds and unclaimed. This is exactly the test place_block
    /// runs, without the write, so a ghost can ask it every frame.
    bool can_place(int chunk_id, Vector3i cell, int archetype_id) const;

    /// How many stud joints a part placed here would make. 0 means it fits but
    /// floats; -1 means it would not fit at all. Non-mutating.
    ///
    /// This is the ghost's three tint states in one call: -1 red, 0 amber,
    /// positive cyan (Docs/BuildMode.md section 4-5).
    int would_connect(int chunk_id, Vector3i cell, int archetype_id) const;

    /// Kill the block covering an absolute cell. Returns its id, or -1.
    /// M0: flips the alive bit. M1 routes this through connectivity.
    int kill_block(int chunk_id, Vector3i cell);

    /// Destroy blocks by id. This is how a damage record is replayed onto a
    /// freshly materialised building: the bricks are regenerated by the recipe,
    /// then the ones that were gone are made gone again. Requires the recipe to
    /// be deterministic, so id N always means the same brick.
    void kill_blocks(int chunk_id, const PackedInt32Array &ids);
    /// Bring blocks back as they were laid (Docs/Hulls.md 9, the repair core):
    /// destroyed ones, and ones that left on a piece (`detached`), each in its
    /// own cells, which a dead block still holds. A new brick: full hp, its
    /// joint damage gone. Ids stay, so the damage record, the shape map and
    /// HullAir's block map hold. Removed (edited away), decorative and absent
    /// blocks are left alone, and so is one whose cells are not its own any
    /// more. Returns the ids brought back.
    PackedInt32Array revive_blocks(int chunk_id, const PackedInt32Array &ids);

    /// Which XZ columns still hold anything alive between two grid heights.
    ///
    /// dims.x * dims.z bytes, 1 where any alive cell exists in [y0, y1). This
    /// is the cheap representation's view of damage: a shell is built from the
    /// recipe and cannot ask "is block N dead", but it can ask this and get a
    /// silhouette. Deliberately knows nothing about courses, walls or recipes
    /// -- the caller decides what a band is (Docs/BuildMode.md section 9.5).
    PackedByteArray get_column_mask(int chunk_id, int y0, int y1) const;

    /// Every EXPOSED stud in a chunk, as a MultiMesh buffer in chunk-local
    /// metres: TRANSFORM_3D with colours, sixteen floats an instance -- the
    /// same layout BrickTerrain emits, so the same mesh and material draw both.
    ///
    /// A stud is drawn where a live block's face offers one (`up_face` STUD, or
    /// `down_face` STUD on an inverted part) AND the cell it would stand in is
    /// empty. Covering it with another brick removes it, which is not a visual
    /// nicety: a covered stud is inside the brick above it, and drawing it is
    /// ~0.8k wasted triangles a course on a wall and a z-fight on every seam.
    ///
    /// Dead blocks show their neighbours' studs again, because `solid_at` asks
    /// about LIVE blocks -- a crater exposes the studs under it.
    PackedFloat32Array get_chunk_studs(int chunk_id) const;
    /// The same, for one drawing band of the chunk (set_chunk_section_plates)
    /// or, with section < 0, all of them: the studs of the blocks that band
    /// draws -- so none of furniture's, which no band does (FurnitureMesh). A
    /// building's studs are drawn band by band, near the camera only.
    PackedFloat32Array get_chunk_studs_section(int chunk_id, int section) const;
    /// One section's studs, furniture's as well (as get_chunk_studs does).
    PackedFloat32Array get_section_studs(int chunk_id, int section) const;
    /// The blocks of a section with side studs, for a grid drawn a section at a
    /// time: a build rarely has any, and asking every brick is not cheap.
    PackedInt32Array get_section_side_stud_blocks(int chunk_id, int section) const;
    /// One byte a stud, in get_chunk_studs_section's order: 1 when nothing in
    /// the chunk is over it -- a top stud with no live brick anywhere above it
    /// in its column, a bottom stud with none below. A roof, a ledge, a floor
    /// a blast opened. 0 is a stud under a ceiling: a storey's floor, seen
    /// only through a window. BrickNear draws those near and not as far cards.
    PackedByteArray get_chunk_studs_open(int chunk_id, int section) const;
    /// Both of the above from ONE walk: [buffer, open]. Asked separately each
    /// walks every block of the chunk for the band's, and the second throws
    /// its buffer away -- every band's stud fetch (BrickNear) did it twice.
    Array get_chunk_studs_and_open(int chunk_id, int section) const;
    /// Whether a part at `corner` (chunk cells) of `size` lies turned a quarter
    /// from the way it was printed (chunk_studs; ps_top_turned in the shader).
    static bool stud_turn(const Vector3i &size, const Vector3i &corner);
    /// Archetype::MeshTri::feature, for a part's whole mesh.
    static void mark_feature_edges(std::vector<brick::Archetype::MeshTri> &mesh);
    /// An authored triangle's UV2 (bake_faces_into; brick.gdshader reads them):
    /// x is this plus the third edge distance, y one of the two marks.
    static constexpr float AUTHORED_UV2 = 200.0f;
    static constexpr float AUTHORED_UV2Y = 300.0f;
    static constexpr float AUTHORED_TURNED = 400.0f;
    /// The distance an edge that is not a real one is given: far past any band.
    static constexpr float AUTHORED_FAR = 30.0f;
    /// A stud buffer (as the two above give) sorted into rings round `eye`,
    /// which is in the buffer's own space: one buffer for the studs nearer
    /// than each of `rings` (metres, rising) and not nearer than the one
    /// before; a stud past the last is in none. For drawing each ring with a
    /// stud mesh of its own (BrickNear).
    ///
    /// With `open` (get_chunk_studs_open, the same studs), a stud whose byte
    /// is 0 is put only in the first `closed_rings` rings: past them it is in
    /// none.
    static Array split_studs(const PackedFloat32Array &buffer, Vector3 eye,
            const PackedFloat32Array &rings, const PackedByteArray &open = PackedByteArray(),
            int closed_rings = 0);

    /// Gate G1b: what the cheap representation needs to know about the damage.
    ///
    /// band index -> four segment masks, one per wall side; a band with every
    /// segment standing carries no entry, so an intact building profiles empty.
    /// `bands` is (y0, plates) pairs, because the recipe owns the band layout
    /// and this owns the bricks.
    Dictionary build_damage_profile(int chunk_id, int fx, int fz, int thick,
            int segments, PackedInt32Array bands) const;

    /// The damage record: ids of every block destroyed in this chunk. Small for
    /// a lightly damaged building, and the only thing that has to survive
    /// de-materialisation.
    PackedInt32Array get_dead_blocks(int chunk_id) const;
    /// Ids of every block that left this chunk as part of a piece of its own
    /// (split_island): not destroyed, not here. The other half of what a
    /// building rebuilt from its recipe must not grow back -- get_dead_blocks
    /// leaves these out on purpose, and a record of damage alone brought them
    /// back while the piece they left on still existed.
    PackedInt32Array get_detached_blocks(int chunk_id) const;
    /// How many blocks this chunk has lost to damage, without building the
    /// list of them.
    ///
    /// The count is what callers usually want -- "has the damage moved on since
    /// I last looked" is a comparison, not a set -- and building a
    /// PackedInt32Array of every dead block to ask it allocates once per call.
    /// The room streaming pass asked it thousands of times a tick and that was
    /// 180 ms of a 183 ms pass.
    int get_dead_block_count(int chunk_id) const;

    int get_block_archetype(int chunk_id, int block_id) const;
    int get_block_colour(int chunk_id, int block_id) const;
    /// Repaint a placed block: the paint brush. Colour is only a vertex
    /// attribute, so nothing structural changes -- but a face bake holds
    /// colours, so the chunk's bake is dropped and rebuilds on next demand.
    bool set_block_colour(int chunk_id, int block_id, int colour);
    /// Materials (brick_grid.h BRICK_MATERIALS): what a block is made of. The colour
    /// byte is read through it, so repainting a material keeps its colour
    /// index -- which may name a different colour in the new material's list.
    int get_block_material(int chunk_id, int block_id) const;
    bool set_block_material(int chunk_id, int block_id, int material);

    bool is_solid(int chunk_id, Vector3i cell) const;
    // is_solid for every cell of the chunk at once, one byte a cell, x fastest
    // then y then z (local cells): for a worker that may not ask the live world.
    PackedByteArray get_solid_cells(int chunk_id) const;
    // The same for rows `ys` only (one x-z plane each, in that order, x fastest
    // then z) and only the columns within `ring` of a face; the rest read 0.
    PackedByteArray get_solid_cells_at(int chunk_id, PackedInt32Array ys, int ring) const;
    // The chunk's light grid (Docs/Lighting.md 6.1): one cell a stud across
    // and `cell_plates` plates up, with a cell of open air all round (ground
    // under it). Sky: 255 open to the sky, `sky_step` less each cell further
    // in (three times that through a see-through block); lamp: from Glow
    // blocks, `lamp_step` less a cell. Its size in cells, margin included:
    Vector3i chunk_light_dims(int chunk_id, int cell_plates) const;
    // ...and the grid itself, four bytes a cell (sky; the lamps' light as
    // r, g, b, each its colour times how much reaches the cell), each y layer
    // an x-by-z tile, tiles left to right then down a `width` x `height`
    // image (RGBA8). Empty when it does not fit.
    // The centres of `chunk_id`'s live Glow PLA blocks, chunk-local metres:
    // where BrickGridLight hangs its lamps (Docs/Lighting.md 6.3).
    PackedVector3Array chunk_glow_points(int chunk_id) const;
    // Every live block that gives light (Glow PLA, Lamp), eight floats each:
    // where it shines from (chunk-local metres: its centre, or the middle of
    // its lit face), which way (0 all round, 1 up, -1 down), its light's
    // colour (r, g, b) and its power (Glow 1, Lamp 2.5).
    PackedFloat32Array chunk_lamps(int chunk_id) const;
    PackedByteArray chunk_light_tiles(int chunk_id, int cell_plates, int width, int height,
            int sky_step, int lamp_step) const;
    int block_at(int chunk_id, Vector3i cell) const;

    int get_block_count(int chunk_id) const;
    /// O(1): Chunk::alive_count, kept at every alive write.
    int get_alive_block_count(int chunk_id) const;
    /// The chunk's change stamp: different after any brick in it died, came
    /// back, was laid or removed. Unique across chunks (a reused id never
    /// repeats one). 0 for an invalid id. Compare this, not the alive count,
    /// to ask "did this chunk change" -- a death and a placement cancel out
    /// in a count.
    int64_t get_chunk_version(int chunk_id) const;
    /// The alive count by walking every block, as get_alive_block_count used
    /// to: for probes, which check the counter against it.
    int debug_alive_walk(int chunk_id) const;

    /// Index range this block owns in the last built mesh, as (start, count).
    /// The partition that makes damage an index exclusion rather than a remesh.
    Vector2i get_block_index_range(int chunk_id, int block_id) const;

    // --- meshing -----------------------------------------------------------

    /// Build the chunk's surface arrays, ready for
    /// ArrayMesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ...).
    /// Cut this chunk's drawing into horizontal bands `plates` tall.
    ///
    /// Drawing only: the chunk, the occupancy, the damage record, the stress
    /// solve and the collision are all untouched and stay whole-chunk. What
    /// changes is that the face bake comes out grouped by band, so a band can
    /// be rebuilt and re-uploaded on its own -- and rebuilding a 50,000-brick
    /// tower's mesh costs about 104 ms, which a collapse forces.
    ///
    /// 0 means one band, which is what every chunk is until asked otherwise.
    /// Re-bakes on change.
    void set_chunk_section_plates(int chunk_id, int plates);
    /// Sections `studs` across on plan as well: tiles, not bands (0: bands).
    void set_chunk_section_studs(int chunk_id, int studs);
    int get_chunk_sections(int chunk_id) const;
    /// Is this chunk's face bake current? A band built while it is not pays
    /// for re-baking the WHOLE chunk on the calling thread -- 55 ms against
    /// 2.6 for an ordinary band -- so the caller waits for an async bake.
    bool has_bake(int chunk_id) const;

    /// One band's arrays, ready for `add_surface_from_arrays`.
    ///
    /// A slice, not a gather: faces are baked band by band, so a band's
    /// vertices are contiguous and this copies a range rather than walking the
    /// chunk. Indices are local to the band.
    Array build_chunk_mesh_section(int chunk_id, int section);

    /// Re-index every band and return the ones whose index bytes MOVED.
    ///
    /// One array of {section, offset, data, changed_bytes} per band that
    /// changed, so damage uploads the band it happened in rather than the
    /// building it happened to. Empty when the bake is gone and the caller must
    /// rebuild.
    Array update_index_regions(int chunk_id, int index_bytes);

    /// Vertices are local to the chunk origin. Interior faces are culled.
    Array build_chunk_mesh(int chunk_id);

    // --- the chamfered near mesh (Docs/BrickBevel.md) ------------------------
    //
    // The same faces as the flat mesh, each with its free edges cut off at 45
    // degrees: drawn instead of the flat band close to the camera. Built from
    // the face bake, in the bake's order, so damage is the same index patch.

    /// The whole chunk, chamfered, now: only the faces drawn at this moment,
    /// nothing kept. For what is small and rebuilt whole on every change -- a
    /// workshop frame, a placement ghost.
    Array build_chunk_chamfer_mesh(int chunk_id, double bevel);
    /// Each of these sections' chamfered meshes, in their order (empty for one
    /// with nothing in it), baked just for this call: their own blocks, none of
    /// the chunk's. A chunk edited all the time would throw a bake of the whole
    /// of it away with every brick. Built side by side. Docs/BuildTools.md 16, 17.
    Array build_sections_chamfer_mesh(int chunk_id, const PackedInt32Array &sections, double bevel);
    /// The sections to mesh again since the last call: every block is stamped
    /// and compared, so no edit has to report itself. A change marks the
    /// sections its box touches, grown by `margin` cells: it changes the faces
    /// of what is round it. The first call names every section with bricks.
    PackedInt32Array take_changed_sections(int chunk_id, int margin);
    /// BrickShapes.pack_courses (workshop_shapes.gd), line for line: `cells` and
    /// `taken` keyed by Vector3i, `sizes` three ints a part in the parts' order,
    /// `starts` keyed by layer. Four ints a brick laid: part, x, y, z.
    /// Docs/BuildTools.md section 18.
    static PackedInt32Array pack_courses(const Dictionary &cells, const PackedInt32Array &sizes,
            bool staggered, const Dictionary &taken, int base, const Dictionary &starts, bool strict);
    /// One band's chamfered mesh, on a worker -- or the whole chunk's as one,
    /// with section < 0, for a chunk drawn as one mesh (build_chunk_mesh).
    /// Needs the bake (bake_ready); ask chamfer_ready, then
    /// take_chamfer_section.
    void chamfer_section_async(int chunk_id, int section, double bevel);
    bool chamfer_pending(int chunk_id, int section) const;
    bool chamfer_ready(int chunk_id, int section) const;
    /// The finished band's arrays, indexed for the bricks alive NOW, and the
    /// band is held from here on so update_chamfer_regions can patch it. Empty
    /// when the bake it was built from has gone: ask again.
    Array take_chamfer_section(int chunk_id, int section);
    /// As update_index_regions, for the chamfered bands held: one
    /// {section, offset, data, changed_bytes} per band whose indices moved, and
    /// {section, stale = true} for a band whose bake has gone -- drop it.
    /// Each band's bytes are in the index width its own mesh has: two up to
    /// 65,536 vertices, four past that, as the engine chooses.
    ///
    /// `sections`, if not empty, is the bands to look at: the ones whose FLAT
    /// band moved (update_index_regions) are the only ones whose chamfered
    /// band can have, and re-indexing a band is the whole cost of this.
    Array update_chamfer_regions(int chunk_id, const PackedInt32Array &sections);
    /// Stop holding a band and throw away one still being built. `all` is
    /// every band of the chunk, whatever `section` says.
    void drop_chamfer(int chunk_id, int section, bool all = false);
    /// Triangles a held band SHOULD be drawing, worked out afresh from the
    /// bricks alive now: what a gate compares against what the band's index
    /// buffer really holds after its patches. -1 if the band is not held.
    int get_chamfer_expected_triangles(int chunk_id, int section) const;
    /// Triangles in the last chamfered mesh made (take or build), and how long
    /// the builder took.
    int get_last_chamfer_triangles() const { return last_chamfer_tris; }
    double get_last_chamfer_ms() const { return last_chamfer_ms; }

    /// A far piece's stand-in (IslandManager's coarse tier): the live bricks'
    /// outer surface, merged ACROSS bricks wherever the colour agrees, with a
    /// brick-sized UV2 so the seam shader still draws brick outlines. The same
    /// arrays as build_chunk_mesh, local to the chunk origin; needs no bake and
    /// makes none. Empty when nothing is alive.
    Array build_chunk_coarse_mesh(int chunk_id);
    /// How long the last build_chunk_coarse_mesh took, in ms.
    double get_last_coarse_ms() const { return last_coarse_ms; }
    /// The same build on a worker, for a big piece: 17-22 ms for a 5,000-7,000
    /// brick chunk of a far collapse, the worst tick of a big city's pass when
    /// it was built in the mesh queue. Start it, ask coarse_ready, then
    /// take_coarse_mesh (which also sets get_last_coarse_ms). The worker reads
    /// the chunk as it stands; a brick killed meanwhile may or may not be in
    /// the stand-in, which is built again when the piece changes anyway. What
    /// would pull the chunk out from under it -- release_chunk, a block placed
    /// or removed, a template loaded -- waits for the worker first.
    void coarse_chunk_async(int chunk_id);
    bool coarse_pending(int chunk_id) const;
    bool coarse_ready(int chunk_id) const;
    Array take_coarse_mesh(int chunk_id);

    /// Stats from the last build_chunk_mesh call on this chunk.
    Dictionary get_mesh_stats(int chunk_id) const;

    /// Where the memory actually is, in bytes, per chunk and in total. The
    /// question "how many buildings fit" is answered here, not by arithmetic.
    Dictionary get_memory_report() const;

    /// Recompute which faces are drawn and hand back ONLY the bytes that
    /// changed, for RenderingServer.mesh_surface_update_index_region.
    ///
    /// Returns {} when nothing changed, otherwise {offset, data, drawn_faces,
    /// changed_bytes, update_ms}. The vertex buffer is never touched: damage
    /// only ever swaps a face's indices between real and degenerate.
    /// `index_bytes` is the width the SURFACE stores indices at: Godot uses
    /// uint16 at 65536 vertices or fewer and uint32 above, and a patch written
    /// at the wrong width lands as garbage or past the end of the buffer.
    Dictionary update_index_region(int chunk_id, int index_bytes = 4);

    // --- connectivity (M1) -------------------------------------------------

    /// Blocks joined to this one by studs. Derived from the occupancy grid, not
    /// stored: two blocks connect when their footprints overlap in XZ and one
    /// sits directly on the other. Side-by-side blocks in the same course do
    /// NOT connect -- which is what makes a running bond mean something.
    PackedInt32Array get_block_neighbours(int chunk_id, int block_id) const;

    /// One byte per block: 1 where the block is still reachable from a
    /// foundation through live stud connections. Flood fill over the whole
    /// chunk; M2 narrows it to dirty regions.
    PackedByteArray solve_grounded(int chunk_id);
    // Which blocks STAND: reached from the ground (the foundation, an anchor
    // level) through their joints, as solve_grounded -- but a part hanging
    // from a hang level is no seed. A ceiling light left hanging from a
    // storey not laid holds nothing up (BuildingRegistry.storey_gave_way).
    // Reads only: no stats, nothing marked.
    PackedByteArray solve_standing(int chunk_id);

    /// Live blocks that no longer reach the ground, split into connected
    /// groups. Returns Array[PackedInt32Array], largest group first.
    Array find_detached_groups(int chunk_id);

    /// Cells at or below this grid Y anchor the structure. Default 0.
    void set_foundation_level(int chunk_id, int grid_y);
    /// More anchors, above the foundation: a block whose bottom is at exactly
    /// one of these grid Ys is held there too. A building laid a storey at a
    /// time stands each run of laid storeys on the intact ones under it
    /// (Docs/Space.md 5.3a); the lowest run is the foundation level, the rest
    /// are these. Weight above an anchor is held there, not passed down.
    void set_anchor_levels(int chunk_id, const PackedInt32Array &grid_ys);
    /// Levels a part HANGS from: a block with nothing underneath (no socket
    /// in its down face -- an under-tile, a ceiling light) whose TOP is at
    /// exactly one of these grid Ys is held there, by an intact storey over
    /// it that is not laid (Docs/Space.md 5.3a; Docs/Lighting.md 6.3). Only
    /// such parts: a wall topping out there is carried down, not hung.
    void set_hang_levels(int chunk_id, const PackedInt32Array &grid_ys);

    // --- stress (M2) -------------------------------------------------------

    /// Flow weight down the structure and break joints that cannot carry it.
    ///
    /// Each block's load is its own weight plus everything resting on it,
    /// shared between its supporters in proportion to contact area. A joint's
    /// capacity comes from the same contact area, so a brick holding on by two
    /// studs carries a quarter of what one holding by eight does.
    ///
    /// Blocks are walked in descending grid Y, which is exactly the order that
    /// makes a single pass correct: load only ever moves downward, so a block's
    /// total is final by the time it is reached.
    ///
    /// Only joints in TENSION can fail -- a block hanging from something above
    /// it. Compression is free. A failed joint SEPARATES: both bricks survive
    /// and the hanging piece becomes debris, because ABS does not pulverise
    /// (Docs/BrickFailure.md section 5).
    ///
    /// Returns {failures, separated, max_ratio, blocks_loaded, peak_load,
    /// solve_ms}. Marks support_broken; it does NOT detach anything -- run
    /// find_detached_groups afterwards.
    Dictionary solve_stress(int chunk_id);

    /// A sideways load: the ground accelerating at `accel_g` (in g) toward
    /// `world_dir`, as an earthquake or a gale does. Pure query -- it changes
    /// nothing; the caller cuts where it says (a SEVER command) so the result
    /// is a command like every other change.
    ///
    /// At every course boundary above the foundation it weighs what is above:
    /// the inertial force a * W at its centre of mass tries to overturn it
    /// about the TOE -- the last contact on the far side, in `world_dir` --
    /// and two things hold it: gravity (W times how far the centre of mass is
    /// behind the toe) and the studs across the boundary, each carrying
    /// tension_per_stud at its own lever from the toe. A block that runs
    /// through the boundary rather than meeting at it is solid plastic there
    /// and holds like SOLID_STUDS studs per cell.
    ///
    /// Returns {ratio, level (world point on the boundary at the building's
    /// centre), level_cell (grid y), mass_above (mass units), boundaries}
    /// for the boundary with the worst demand / capacity. ratio >= 1: it goes
    /// there. Grid-aligned: `world_dir` is snapped to the chunk's nearest
    /// horizontal axis.
    Dictionary lateral_check(int chunk_id, float accel_g, Vector3 world_dir);

    /// Studs across a region of the load check (gravity_check): a tile's
    /// width (Docs/Structures.md 2.2, 2.3).
    static constexpr int GRAVITY_REGION = 32;

    /// Gravity alone, storey by storey (Docs/Collapse.md, "per-floor"). The
    /// stress solve fails only joints in tension, and the stability test asks
    /// only whether the whole building stands on its foundation -- so a top
    /// resting on one corner of a storey could neither tip off it nor crush
    /// it: six bricks held up nine hundred. Pure query, like lateral_check.
    ///
    /// At every course boundary above the foundation, of what is grounded:
    ///   TIP    the weight above, at its centre of mass, outside the extent
    ///          of the contact at the boundary on some side: it overturns
    ///          about that edge unless the studs behind it, each holding
    ///          tension_per_stud at its own lever, hold it back.
    ///   CRUSH  the weight above against the contact at the boundary, each
    ///          stud bearing `crush_per_stud` times tension_per_stud.
    /// Returns {ratio, kind ("tip" or "crush"), level, level_cell, mass_above,
    /// boundaries} for the worst boundary; ratio >= 1 fails there.
    ///   And CRUSH by REGION: the footprint cut into columns GRAVITY_REGION
    ///          studs square, each weighed against its own contact -- one bay
    ///          of a wide building losing what holds it hardly moves the sum
    ///          over the whole boundary. {region_ratio, region (Rect2i, cells
    ///          x/z), region_level_cell, region_mass_above} for the worst.
    Dictionary gravity_check(int chunk_id, float crush_per_stud);

    /// How far a floor reaches between its supports (Docs/Structures.md 2.3).
    /// A block is HELD FROM BELOW when any stud column of it is: a column
    /// stands on the foundation, or on the block under it held in that same
    /// column and joined to it -- a wall, a column, what stands on them, a
    /// panel lying on them at its edges; not a corbel stepping out. Every other block is carried across: its reach is how
    /// far it is, across the floor plan and through its joints, from the
    /// nearest block held from below. A block whose reach is more than
    /// `reach_studs` times its material's toughness has nothing near enough
    /// under it; the RIM of what has nothing -- those of its blocks joined to
    /// one that has -- is what gives. With `apply` the rim's blocks are joined
    /// to nothing (support_broken) and what they bounded falls as one piece at
    /// the next solve; without, nothing changes. Returns the rim, sorted.
    /// Standing chunks only (down is -y).
    PackedInt32Array cut_spans(int chunk_id, float reach_studs, bool apply);
    /// The same for a piece at rest, lying level (its up within ~25 degrees of
    /// the world's): what holds it is the bricks of it resting on something --
    /// a solid cell of one of `building_chunks` just under the brick, or the
    /// ground (`ground_y`, world metres). A wide slab lying across two stubs
    /// is held at its ends and gives way past its reach in between.
    PackedInt32Array cut_spans_resting(int piece_chunk, const Transform3D &piece_xform,
            const PackedInt32Array &building_chunks, float ground_y, float reach_studs, bool apply);

    // --- snow cover (Docs/Disasters.md 21) ----------------------------------

    /// Snow on a chunk: smooth tiles, `thickness` metres thick, on every top
    /// a living block shows to the SKY -- each column scanned from the top
    /// down to its first living, structural, attached block. A floor under a
    /// roof gets none; a roof blown away lets it onto the floor below.
    /// Equal neighbouring tops are merged into rectangles, each a low box
    /// (top and four sides, no bottom). Mesh arrays in chunk-local metres;
    /// COLOR.r is 1 on the top of the snow and 0 at its foot, so a shader can
    /// grow it from nothing. Empty Array when there is no exposed top.
    Array build_snow_cover(int chunk_id, float thickness);
    /// The same from a grid of tops: `tops` is w x d plate heights (the top of
    /// the ground in plates, row-major x fastest), any value below -1000000
    /// for "no snow here". `cell` is the cell's metres across, `plate` a
    /// plate's height, and the grid's corner is at `origin` (world XZ).
    /// Vertices in world metres. For the terrain.
    static Array build_snow_cover_tops(const PackedInt32Array &tops, int w, int d, float cell,
            float plate, float thickness, Vector2 origin);

    /// What one cell of stud contact can carry IN TENSION, in the same mass
    /// units archetypes use. This is a real quantity, not a tuning knob: a
    /// brick connection releases at 3-5 N, a brick weighs about 2.5 g, so a
    /// stud holds roughly 400 times a 1-unit mass. See Docs/BrickFailure.md.
    ///
    /// There is deliberately no compression capacity. A brick joint carries
    /// ~4200 N in compression against ~4 N in tension -- a thousand to one --
    /// so a stack never crushes, and a standing tower is stable forever.
    void set_tension_per_stud(int chunk_id, float capacity);
    float get_tension_per_stud(int chunk_id) const;

    /// Worst load-to-capacity ratio from the last solve. Below 1.0 the
    /// structure stands.
    float get_max_stress_ratio(int chunk_id) const;

    /// Mark blocks as fixed TO the structure rather than as structure: they
    /// weigh nothing in the stress solve and are left out of the balance test.
    /// See Block::decorative. Returns how many records actually changed.
    ///
    /// Set after placing, not during: place_block always appends a fresh record,
    /// so there is no state to thread through it and no path by which a reused
    /// id inherits somebody else's role.
    int set_blocks_decorative(int chunk_id, const PackedInt32Array &block_ids, bool on);
    bool is_block_decorative(int chunk_id, int block_id) const;
    /// Every decorative block still alive, ascending. For probes and for saving.
    PackedInt32Array get_decorative_blocks(int chunk_id) const;

    /// A block's severed joints, as bits: JOINT_SUPPORT_BROKEN (joined to
    /// nothing) and JOINT_BOTTOM_BROKEN (cut from what is below it). For a
    /// ChunkRecord to carry them through a piece's sleep -- without them every
    /// joint a landing had severed was whole again when the piece woke.
    static constexpr int JOINT_SUPPORT_BROKEN = 1;
    static constexpr int JOINT_BOTTOM_BROKEN = 2;
    static constexpr int JOINT_STRAINED = 4;    ///< Block::strained
    static constexpr int JOINT_HELD = 8;        ///< Block::held
    int get_block_joints(int chunk_id, int block_id) const;
    /// Restore a block's severed joints. Only ever sets what a record captured;
    /// it is not a way to break or mend structure by hand.
    void set_block_joints(int chunk_id, int block_id, int joints);
    /// Mend every severed joint in a chunk. What makes a CLUSTER: a mega
    /// building's collapse is cut into a few chunks (CollapseDirector), and a
    /// chunk falls as one piece and breaks where it lands -- not along the
    /// joints the stress solve already failed, which would have taken it apart
    /// the first time anything touched it. Returns how many blocks changed.
    int heal_joints(int chunk_id);

    /// Per-block readouts, for debug overlays and probes.
    float get_block_load(int chunk_id, int block_id) const;

    /// Weight resting on this chunk from outside it -- settled wreckage lying on
    /// a building (Docs/AI.md 3.10). `mass_each` on each of `block_ids`, under
    /// `owner` (the piece's id), replacing whatever that owner had here before.
    /// Every solve adds it to the blocks' own weight, so a hanging section under
    /// it can give way and a floor on columns does not. Loads are commands
    /// (DamageLog LOAD / UNLOAD): a load one machine has and another does not
    /// changes how the next blast breaks (AIPlan R5).
    void set_load(int chunk_id, int owner, const PackedInt32Array &block_ids, float mass_each);
    /// set_load with a mass a block, `masses[i]` kg on `block_ids[i]`: what a
    /// run of storeys laid alone carries of the storeys over it, each top
    /// brick its share as the whole building would give it (Docs/Space.md 5.3c).
    void set_load_each(int chunk_id, int owner, const PackedInt32Array &block_ids,
            const PackedFloat32Array &masses);
    /// After solve_stress: the load each of `block_ids` carried, kg -- its own
    /// mass and everything that rested on it, or with `minus_own` only what
    /// came down onto it. 0 for a block the solve did not reach.
    PackedFloat32Array get_carried_loads(int chunk_id, const PackedInt32Array &block_ids,
            bool minus_own) const;
    void clear_load(int chunk_id, int owner);
    /// The external weight on one block, all owners together. For probes.
    float get_external_load(int chunk_id, int block_id) const;

    /// How much more mass (archetype units) could rest on a block before a
    /// joint on its way to the ground fails, from the last solve_stress
    /// (Docs/AI.md 3.10, AIPlan R6/R7). INF where every way down is
    /// compression -- almost every block of a standing building. Worst case
    /// by design: the whole added mass is taken to reach every joint below,
    /// where the solve would share it, so a mistake costs a needless solve
    /// and never a missed break. -1 when the chunk has not been solved since
    /// the block existed: ask for a solve.
    float get_headroom(int chunk_id, int block_id) const;
    PackedInt32Array get_load_owners(int chunk_id) const;
    float get_block_capacity(int chunk_id, int block_id) const;
    bool is_support_broken(int chunk_id, int block_id) const;

    /// Is what is still standing actually balanced on what still holds it up?
    ///
    /// Stress answers "can this joint carry the pull". It cannot answer "is this
    /// building about to fall over", because toppling is a rigid-body question:
    /// the centre of mass leaves the support footprint and the whole thing
    /// rotates. Without this, a tower with half its base blown away stays
    /// standing forever -- standing structure is a STATIC body, and only a
    /// piece that disconnects ever becomes dynamic.
    ///
    /// Returns {stable, com, support_min, support_max, overhang, blocks}.
    /// `blocks` is everything still standing, ready to be handed to
    /// split_island so the building topples as one piece.
    Dictionary check_stability(int chunk_id);

    /// solve_stress, check_stability and find_detached_groups, in that order --
    /// the three questions a damaged building is asked every time it is
    /// solved -- in one call, and with the answers those three calls would
    /// give: {stress, stability, groups}.
    ///
    /// What it saves is the grounding walk. Each of the three starts with one,
    /// a walk over every joint in the chunk, and a stress solve that broke
    /// nothing changes nothing any of them can see: so the stability test and
    /// the detach reuse the walk the stress solve already made. A stress solve
    /// that did break a joint gets a fresh walk, as it always did.
    ///
    /// A CASCADE: a stress solve that fails joints moves the load they carried
    /// onto others, and the next solve fails those -- one generation a solve,
    /// and the city solves a building once a tick, so the top of a tower whose
    /// storey was blown out hung for thirty ticks while its last walls gave
    /// way one generation at a time. Up to `max_rounds` stress solves are run
    /// here, each on what the last left, until one fails nothing or
    /// `budget_ms` has gone (0: no clock). stress.rounds is how many of them
    /// failed something, which is what a SOLVE command must replay to land in
    /// the same place (DamageLog); stress.failures and stress.separated are
    /// all of theirs.
    Dictionary solve_structure(int chunk_id, int max_rounds = 1, double budget_ms = 0.0);
    /// solve_structure for several chunks at once, one thread each (up to
    /// SOLVE_SLOTS), results in the order given. The chunks must be different:
    /// each solve reads and writes its own chunk only, so the answers are
    /// exactly what calling solve_structure on each in turn gives.
    Array solve_structures(const PackedInt32Array &chunk_ids, int max_rounds = 1,
            double budget_ms = 0.0);
    /// solve_structure on a worker, for take_solve to collect later -- the
    /// city starts a tick's solves at the end of the tick before, so they run
    /// while the physics steps and the frames draw. Until it is taken, any
    /// call on the main thread that touches the chunk waits for it first
    /// (valid_chunk), and one that changes its structure (structural_write)
    /// marks the answer stale. False if the chunk is invalid, already being
    /// solved, or every worker slot is busy: solve it in the tick as before.
    bool solve_structure_async(int chunk_id, int max_rounds = 1, double budget_ms = 0.0);
    /// Whether a solve_structure_async for the chunk is waiting to be taken.
    bool solve_pending(int chunk_id) const;
    /// The answer of solve_structure_async (waiting for it if it has not
    /// finished), with "stale": true if the chunk's structure changed after
    /// it started, and "ms" the worker's time; {} if none was started.
    Dictionary take_solve(int chunk_id);
    /// How the async solves have gone: {started, waited (joined by a main
    /// thread call before they finished), wait_ms, stale, busy (no slot)}.
    Dictionary get_solve_async_stats() const;
    /// What a SOLVE command replays: `rounds` stress solves, then the groups
    /// that came loose held where their own studs hold them
    /// (reattach_held_groups) -- exactly what solve_structure did to the
    /// chunk. {failures, reattached}.
    Dictionary solve_rounds(int chunk_id, int rounds);
    /// The groups that came loose (detached_groups_of, against `grounded`) of
    /// REATTACH_MAX_BLOCKS or fewer, every broken brick in them strained and
    /// none held before, whose own weight the studs joining them to grounded
    /// bricks hold: made held (Block::held). How many groups.
    int reattach_held_groups(int chunk_id, const Array &groups, const uint8_t *grounded);
    /// Crumb-sized (IslandManager.DEBRIS_MAX_BLOCKS): the single bricks and
    /// handfuls that sprayed off a break. It was 48, and wall chunks of that
    /// size hung on a few studs where they should have fallen (--ghost).
    static constexpr int REATTACH_MAX_BLOCKS = 8;

    // --- templates ---------------------------------------------------------

    /// Remember a chunk's blocks exactly as they are -- ids, cells, parts,
    /// colours, materials, roles, and the joints between them -- so that
    /// another chunk of the same shape can be given them without being built
    /// again. A city is a few recipes many times over; building the biggest
    /// block by block was 26 ms of every promotion. Returns a template id.
    int save_template(int chunk_id);
    /// place_block for a whole list, in order: block i at origin + (cells[3i],
    /// cells[3i+1], cells[3i+2]) with archetypes[i] and colours[i]. Returns each
    /// one's id, or -1 where place_block would have refused it -- exactly what
    /// the same calls one by one return. For ChunkRecord.restore, which made them
    /// one by one from script: 11-16 ms to wake a sleeping 8,000-brick piece.
    PackedInt32Array place_blocks(int chunk_id, Vector3i origin, const PackedInt32Array &cells,
            const PackedInt32Array &archetype_ids, const PackedByteArray &colours);
    /// Give an EMPTY chunk, of the dims and origin the template was saved
    /// from, the template's blocks. The ids come out as they went in, so a
    /// damage record keyed on them replays the same. False, and nothing
    /// changed, if the chunk does not fit.
    bool load_template(int template_id, int chunk_id);
    int get_template_count() const;

    // --- a building a storey at a time (Docs/Space.md 5.3a) -------------------

    /// A chunk with the template's origin, dims and every block -- all of them
    /// ABSENT: in the list, so every block id is the template's, but owning no
    /// cells and in no solve, mesh, hit or count. The occupancy grid is empty
    /// until lay_band. Returns the chunk id, or -1.
    int create_band_chunk(int template_id);
    /// Make present every absent block whose cell Y is in [y_lo, y_hi) (grid
    /// Y, absolute), with the damage record it carried while absent. Grows the
    /// occupancy window to hold it. Returns how many were laid.
    int lay_band(int chunk_id, int template_id, int y_lo, int y_hi);
    /// The reverse of lay_band: every present block whose cell Y is in
    /// [y_lo, y_hi) becomes absent again, its damage kept in its record bits,
    /// its cells given back. A storey given back to the rest shell under a
    /// brick budget (Docs/Space.md 5.3). Only template blocks: anything placed
    /// after them (a room's piece laid as bricks) is the caller's. Returns how
    /// many went.
    int unlay_band(int chunk_id, int y_lo, int y_hi, int template_blocks);
    /// How many blocks of a band chunk are absent (0 for any other chunk).
    int get_absent_count(int chunk_id) const;
    bool is_block_absent(int chunk_id, int block_id) const;
    /// Alive: not killed, and not cut out into another chunk (split_island
    /// leaves the moved blocks' cells claimed here, dead). What a hit on a
    /// cell has to ask before it is that block's.
    bool is_block_alive(int chunk_id, int block_id) const;
    /// Mass in kg of the template's structure (not decorative) whose cell Y is
    /// in [y_lo, y_hi): the weight the intact storeys there put on what is laid.
    float get_template_mass(int template_id, int y_lo, int y_hi) const;
    /// Live structure whose top face is at grid Y `y`: what carries the storey
    /// standing on y.
    PackedInt32Array get_blocks_topping(int chunk_id, int y) const;
    /// Live structure and furniture whose cell Y is in [y_lo, y_hi): a run of
    /// storeys, to be cut out as a piece.
    PackedInt32Array get_blocks_in_band(int chunk_id, int y_lo, int y_hi) const;
    /// Bytes the chunk's occupancy grid holds (the window, for a band chunk).
    int64_t get_occupancy_bytes(int chunk_id) const;
    /// Mass-weighted centre, in cells (absolute grid), of the template's
    /// structure whose cell Y is in [y_lo, y_hi): where the intact storeys
    /// there put their weight. Zero when there is none.
    Vector3 get_template_com(int template_id, int y_lo, int y_hi) const;
    /// The corners on plan (x, z, cells, absolute grid) of each of these blocks:
    /// four a block. What a run of storeys stands the storey over it on.
    PackedVector2Array get_blocks_footprint(int chunk_id, const PackedInt32Array &ids) const;

    // --- damage ------------------------------------------------------------

    /// Kill every block within radius_m of a world point. Returns the ids
    /// killed, in ascending order.
    PackedInt32Array apply_hit(int chunk_id, Vector3 world_point, float radius_m);
    /// Blocks the last apply_hit left alive with less hp (a material tougher
    /// than PLA). That hp is state, so a hit that killed nothing but hurt
    /// something still has to be logged.
    int get_last_hit_hurt() const { return last_hit_hurt; }

    /// Wear bricks down rather than destroy them: every block with a cell
    /// centre within radius_m of a world point -- and always the block whose
    /// cell holds the point itself, so a bullet with no radius still hits what
    /// it hit -- loses `damage` of its 255 hp. Integer, so every machine agrees
    /// to the last point. Returns the ids that reached 0 and died, ascending.
    /// The gun -> brick mapping is StructuralDamage (GDScript); this is its
    /// only door into the grid.
    PackedInt32Array chip_hit(int chunk_id, Vector3 world_point, float radius_m, int damage);
    /// Every living block below full hp, as flat [id, hp, id, hp, ...]. What a
    /// chunk has to carry across being dematerialised or put to sleep, since a
    /// rebuild from a recipe or a record starts every brick at 255.
    PackedInt32Array get_worn_blocks(int chunk_id) const;
    /// Char bricks: every living block whose cell centre is within radius_m of
    /// a world point (and always the one the point is in) takes its material's
    /// darkest colour (brick_material_darkest). Nothing dies, no joint changes.
    /// Returns the ids newly scorched, ascending; the caller remeshes.
    PackedInt32Array scorch_hit(int chunk_id, Vector3 world_point, float radius_m);
    /// Every living scorched block's id -- what a chunk carries across being
    /// dematerialised, like get_worn_blocks.
    PackedInt32Array get_scorched_blocks(int chunk_id) const;
    /// Char these blocks again. Ids that are gone are skipped.
    void set_scorched_blocks(int chunk_id, const PackedInt32Array &ids);

    // --- fire, brick by brick (Docs/Disasters.md 29) -------------------------
    //
    // Each block has heat; a BURNING block has fuel, by its material and size,
    // and when the fuel is gone the block is. A burning block heats what is
    // next to it -- most of all what is above it (flames climb), more of what
    // is downwind -- and reaches across a few cells of air upward and
    // downwind. A block catches when its heat passes 1 AND it touches air: a
    // brick buried in others heats but cannot burn until what is round it has
    // burnt away, which is why a canopy burns from the outside in and a wall
    // from its faces, with nothing special-cased. Metal and stone never burn,
    // only char. The state is the host's; what it DOES (blocks killed and
    // charred) is returned, so the caller can commit it as commands.

    /// Add heat to every block with a cell within radius_m of a world point
    /// (and the one the point is in). A flame put to it (by_material false):
    /// what burns takes it whole, what does not its share. An ember (true):
    /// everything by how readily its material takes heat -- leaves catch from
    /// a couple, plastic hardly. Returns how many of them can burn.
    int fire_heat(int chunk_id, Vector3 world_point, float radius_m, float heat,
            bool by_material = false);
    /// One step of `dt` seconds under `wind` (world, m/s) and `damp` (1 dry,
    /// less in rain). Kills what burnt out and chars what got hot, and returns
    /// {"killed", "charred": ids; "points": world centres of burning blocks;
    /// "power": their flames 0..1; "loose": where burning blocks were carried
    /// off on a piece since the last step; "caught": how many caught this step;
    /// "burning": how many burn; "active": whether anything is still hot}.
    Dictionary fire_step(int chunk_id, float dt, Vector3 wind, float damp, int max_burning);
    /// Put the chunk's fire out: every block's heat and flame gone.
    void fire_clear(int chunk_id);
    /// How many of the chunk's blocks are burning.
    int fire_burning(int chunk_id) const;
    /// One block's fire, for probes: [heat, 1 if burning, fuel left, seconds
    /// burning]; all 0 for a block with none.
    PackedFloat32Array fire_get(int chunk_id, int block_id) const;
    /// Seconds a block of this material and this many cells burns; 0 for one
    /// that does not burn.
    static float fire_burn_seconds(int material, int cells);

    /// How many authored triangles the chunk's living blocks draw (a curved
    /// stair tread's `mesh`, against a brick's handful of voxel faces). Bricks
    /// are a poor measure of a bake: a staircase piece of 146 of them is
    /// 90,000 vertices of spiral step. O(blocks), no bake needed.
    int get_chunk_authored_tris(int chunk_id) const;

    /// The box these blocks fill, in the chunk's own metres (what
    /// get_chunk_transform maps to the world), alive or not -- a group just cut
    /// out of the chunk still has a box. Empty for no blocks.
    AABB get_blocks_box(int chunk_id, const PackedInt32Array &block_ids) const;
    /// The same of every block still standing in it (alive, not cut out).
    AABB get_alive_box(int chunk_id) const;

    /// What ChunkRecord keeps of blocks [from, from + count) of a chunk, in id
    /// order, for every block still standing in it (alive, not cut out into
    /// another piece, not removed): "cells" (3 ints a block, its world tick
    /// origin in cells), "archetypes", "colours", "loose" (indices, as
    /// decorative), "materials" ([index, material] pairs, the non-zero ones),
    /// "decorative" (indices into
    /// this slice), "joints" and "worn" ([index into this slice, value] pairs),
    /// "count", and "lo"/"hi", the slice's box in the chunk's metres. One call
    /// where the record asked five a block from script: ~4 us a block, and a
    /// piece of 2,000 put to sleep was 8 ms of one tick.
    Dictionary capture_blocks(int chunk_id, int from, int count) const;
    /// Put hp back from get_worn_blocks' list. Ids that are gone are skipped.
    void set_worn_blocks(int chunk_id, const PackedInt32Array &worn);

    /// Shear the joints near a world point WITHOUT destroying anything.
    ///
    /// This is what a hard landing does. A brick does not vaporise on impact --
    /// it comes loose. Blocks in range are marked support_broken, which makes
    /// get_components treat each of them as joined to nothing, so the contact
    /// band falls apart into loose bricks and the island splits if that band
    /// cut it in two. Compare apply_hit, which is a projectile destroying
    /// material. Docs/BrickFailure.md section 4.3.
    /// Shear the joints around a point. `max_blocks` above zero keeps only the
    /// nearest that many.
    ///
    /// The cap is not a performance tweak, it is the model. A sphere measured in
    /// METRES over-selects flat thin geometry: a floor plate is one plate tall
    /// against a brick's three and spans the whole footprint, so a 2.6 m sweep
    /// catches eighteen layers of flooring against six courses of wall. Measured
    /// on a 24-course tower, one sweep loosened 86 blocks, 74% of them plates.
    /// An impact carries finite energy; it does not sever an unbounded area.
    /// Shear the joints around a point.
    ///
    /// `peel` false marks every block in range support_broken -- each becomes
    /// its own piece, which is rubble. `peel` true severs only the underside of
    /// the struck region, so it comes away as one clump held together by its
    /// own running bond. Impacts use peel; see Block::bottom_broken.
    PackedInt32Array separate_near(int chunk_id, Vector3 world_point, float radius_m,
            int max_blocks = 0, bool peel = false);

    /// Cut along course boundaries: the seam a brick model separates at.
    ///
    /// Unlike separate_planes, which turns a whole course into loose brick,
    /// this severs one layer of downward joints and leaves both sides solid.
    /// Only works where the cut normal is the chunk's own Y (the only axis
    /// joints run along); returns empty otherwise so the caller can fall back.
    ///
    /// `through`: a block that runs through the seam (a column a storey tall)
    /// is cut too, at its own foot, and goes with the upper side -- without
    /// it such a block holds the two sides together and nothing parts. Off by
    /// default: a command recorded before it existed replays as it was made.
    PackedInt32Array sever_seams(int chunk_id, PackedVector3Array world_points,
            Vector3 world_normal, bool through = false);

    /// What holds a chunk together across each course boundary from `from_k`
    /// to `to_k` -- boundaries as sever_seams counts them, in cells up the
    /// chunk's own Y from its origin. Three numbers a boundary:
    ///   studs          the stud contacts meeting there, between living
    ///                  structural blocks whose joint is whole
    ///   through        the living structural blocks that run THROUGH it
    ///                  (the middle of a course; a column a storey tall)
    ///   through_studs  the studs at the feet of those
    /// A seam there with `through` lets go of studs + through_studs, and the
    /// boundary near where a piece is struck that lets go of the fewest is
    /// where it snaps (IslandManager._weak_seam). Pure query.
    PackedInt32Array seam_studs(int chunk_id, int from_k, int to_k);

    /// A crack ACROSS a chunk's own X or Z -- a slab or a wall lying flat,
    /// snapped the way no seam runs. Joints run along Y only, so a brick there
    /// has no seam to part at: it goes with the side its middle is on, and the
    /// crack steps round it, along the bond. Boundary k is the plane k cells
    /// along `axis` (0 X, 2 Z) from the chunk's origin; for each k from `from_k`
    /// to `to_k`, the stud contacts between bricks whose middles are on
    /// opposite sides of it -- what that crack lets go of
    /// (IslandManager._weak_crack). Pure query.
    PackedInt32Array crack_studs(int chunk_id, int axis, int from_k, int to_k);

    /// The chunk's parts as get_components gives them, with every joint across
    /// a crack at the planes `planes_x` and `planes_z` (cells from the origin,
    /// as crack_studs counts them) taken as let go: each brick on the side of
    /// each plane its middle is on. Largest first. What a snap across a slab
    /// cuts it into; nothing is changed in the chunk.
    Array crack_components(int chunk_id, const PackedInt32Array &planes_x,
            const PackedInt32Array &planes_z);

    /// The pieces a hit of `energy` (in studs) at `point` (chunk-local metres,
    /// as get_blocks_box) breaks the chunk into, by its strength tree
    /// (strength_tree.h; Docs/DestructionFirstPrinciples.md A5, B6): the tree
    /// baked from the live joints, each connected part walked from its top, a
    /// cut made where the energy reaching it -- halved at `falloff` metres --
    /// beats its studs. Every live block is in exactly one group, largest
    /// first: furniture (decorative) goes with what it stands on, a sheared
    /// block (support_broken) alone, as get_components has them. One group
    /// when nothing parts. Nothing in the chunk is changed.
    ///
    /// `relative`: `energy` is a multiple of what each part's FIRST cut costs
    /// from `point` (its studs over the falloff there), not studs. Builds differ
    /// twenty-fold in how hard their joints are for their size, and pieces come
    /// out about energy / a typical cut -- so a landing measured this way makes
    /// as few or as many parts of a cottage as of a tower.
    Array strength_split(int chunk_id, Vector3 point, double energy, double falloff,
            bool relative = false);
    /// The tree strength_split walks, for probes: {left, right, size, studs,
    /// leaf_block, roots, joints, bake_usec}. Leaves first, then merges in order.
    Dictionary strength_tree_info(int chunk_id);
    /// [bakes, cache hits, bake microseconds all told, the worst bake].
    PackedInt64Array get_strength_tree_stats() const;

    /// What draws a piece while its mesh is still being made (IslandStandins,
    /// Docs/DestructionFirstPrinciples.md B10): every live block as a box, as
    /// MultiMesh buffers ready to assign -- {box size in metres: buffer}, one
    /// instance per block of that size, 16 floats each (TRANSFORM_3D with
    /// colours: an unturned basis, the box's centre in the chunk's own metres
    /// as get_blocks_box has them, then the colour its mesh would carry,
    /// block_rgba_grain: material and grain in alpha). No bake, no occupancy
    /// walk: O(blocks), and the script assigns a buffer per size.
    Dictionary get_standin_buffers(int chunk_id) const;

    /// Mark blocks as an item's loose bricks (Block::loose; Docs/Interiors.md
    /// 8.16), or not. Returns how many changed. Carried by split_island.
    int set_blocks_loose(int chunk_id, const PackedInt32Array &block_ids, bool on);
    /// The live loose blocks of a chunk, in id order.
    PackedInt32Array get_loose_blocks(int chunk_id) const;
    /// The colour a block's mesh carries (block_rgba_grain): RGB resolved
    /// through its material, the material and grain in alpha -- what a crumb
    /// or a heap brick needs to be drawn as wood or metal, not as a filament.
    Color get_block_rgba(int chunk_id, int block_id) const;
    // A box a brick, for drawing a building's bands with no bake (the
    // 2026-11-11 audit's experiment; CityDrawing.instanced_bands). One
    // MultiMesh buffer a drawing section: a UNIT box's transform scaled to
    // the brick, its colour as the mesher writes it, and its centre again as
    // custom data (the shader's chunk-local position). Every block the
    // section holds has a slot, a dead one a zero matrix, so a hit writes
    // the same length again. `sections` empty: all of them, one walk.
    // Only true boxes are instances. A part that is not one -- an authored
    // surface (a slope, a round brick, a stair) or a shape that does not
    // fill its box -- comes as "special": mesh arrays of its faces, baked
    // here for those blocks alone, as the mesher bakes them. Every face of
    // them (none hidden behind a neighbour), so the mesh changes only when
    // one of THEM goes: "special_stamp" says which are drawn, and a section
    // whose stamp is the one in `special_held` (one a section asked for, or
    // empty) is not baked again -- "special_same". A held stamp of -1 asks
    // for no bake at all ("special_skipped" when there was something to
    // bake): a whole building's buffers in one call, its stairs' faces a
    // band at a time afterwards.
    Array get_instance_buffers(int chunk_id, const PackedInt32Array &sections,
            const PackedInt64Array &special_held) const;
    // A stamp a drawing section of WHICH blocks are drawn in it (a sum over
    // their ids, so one brick going as another comes is a different stamp):
    // what the buffers above were made at, as their "stamp".
    PackedInt64Array get_section_stamps(int chunk_id) const;

    // --- detachment --------------------------------------------------------

    /// Lift a group of blocks out of the chunk and hand back everything needed
    /// to spawn it as one rigid cluster:
    ///   mesh   surface arrays, vertices relative to the centre of mass
    ///   boxes  [{pos, size}] per block, also relative to the centre of mass
    ///   com    centre of mass in world space
    ///   mass, block_count
    /// The blocks are marked detached, so the chunk stops meshing and
    /// colliding them.
    Dictionary detach_group(int chunk_id, const PackedInt32Array &block_ids);

    /// Lift a group of blocks out and make them a CHUNK OF THEIR OWN.
    ///
    /// The island keeps the grid, the archetypes, the connectivity and the
    /// block ids' meaning, so every query works on it: it can be shot, re-solved
    /// and split again. That is what a bag of boxes cannot do, and it is the
    /// groundwork for breaking a cluster apart when it lands.
    ///
    /// Returns {chunk (the new id), com (world), mass, block_count, local_com}.
    /// `local_com` is the centre of mass in the island's own space, which is
    /// what a rigid body wants as its centre-of-mass offset.
    Dictionary split_island(int chunk_id, const PackedInt32Array &block_ids);

    /// Connected components of the live blocks, ignoring the ground entirely.
    /// This is the island question: after damage, is this still one piece?
    /// Largest first, same as find_detached_groups.
    Array get_components(int chunk_id);

    /// get_components, from what has changed: for a chunk known to be in one
    /// piece -- get_components found it so, or the caller has cut away every
    /// other group it found (mark_chunk_whole) -- the search starts at the
    /// blocks changed since (killed, cut, sheared, placed, removed) and their
    /// neighbours, all at once, and stops when every walk has met another (one
    /// piece still) or all but one have run out: those are the groups that came
    /// off, and the one still going is the rest. The first group is then the
    /// rest, EMPTY -- nobody walked it -- and the others are as get_components
    /// gives them, largest first. A group bigger than the rest, or a chunk not
    /// known to be whole, is answered by walking everything, as
    /// get_components does (and in its form).
    Array get_components_near(int chunk_id);
    /// Every group but the first that get_components(_near) gave has been cut
    /// away: what is left is one piece.
    void mark_chunk_whole(int chunk_id);
    /// Walk everything beside each get_components_near, and count where the
    /// two differ (get_components_near_stats). For probes.
    void set_components_check(bool on);
    /// [calls, answered whole with nothing changed, searched from what
    /// changed, blocks those walked, answered by walking everything, check
    /// differences, the chunk was not what it was said to be (walked all)].
    PackedInt64Array get_components_near_stats() const;

    /// Free a chunk's storage. Ids are not reused, so anything still holding
    /// this id gets an empty answer rather than somebody else's blocks.
    void release_chunk(int chunk_id);
    bool is_chunk_alive(int chunk_id) const;
    bool is_chunk_anchored(int chunk_id) const;
    /// Hand a standing chunk over to the physics: it stops being held up by its
    /// own foundation and starts being held up by whatever it lands on.
    void set_chunk_anchored(int chunk_id, bool anchored);

    /// Centre of mass of a chunk's living blocks, in chunk space. Cheap -- the
    /// same walk as get_chunk_mass, with no boxes built.
    Vector3 get_chunk_com(int chunk_id) const;

    /// Sever every joint in a slab of the chunk, rather than a ball of it.
    ///
    /// This is what a long piece striking something across its middle does. A
    /// beam hit mid-span is in bending, and the tension runs across the WHOLE
    /// cross-section at the point of impact, so it comes apart in two long
    /// pieces rather than shedding a handful of bricks around the contact.
    /// `thickness` is the full width of the band, in metres.
    /// `within`, when it has an area, keeps the slab to the blocks whose
    /// middle is inside it on plan: chunk-space metres, x and z (a region of
    /// the load check, gravity_check).
    PackedInt32Array separate_plane(int chunk_id, Vector3 world_point,
            Vector3 world_normal, float thickness, Rect2 within = Rect2());

    /// Several parallel breaks in ONE walk of the chunk.
    ///
    /// A landing can tear a piece across in half a dozen places, and doing them
    /// one at a time walks every block in the chunk half a dozen times. The
    /// planes all share a normal -- they are slices across the same long axis --
    /// so one pass can test a block against all of them.
    PackedInt32Array separate_planes(int chunk_id, PackedVector3Array world_points,
            Vector3 world_normal, float thickness);

    // --- placement in the world -------------------------------------------

    /// Islands move, so every world-space query goes through this.
    void set_chunk_transform(int chunk_id, Transform3D xform);
    Transform3D get_chunk_transform(int chunk_id) const;

    // --- collision authoring ----------------------------------------------

    /// Collision boxes for a compound body, in block-id order.
    ///
    /// {block, pos (chunk-local metres), size (metres), alive}. A box-shaped
    /// part contributes ONE entry; a masked part contributes one per solid
    /// cell, so shape index no longer equals block id and the caller has to
    /// keep a block -> shape-indices map. That is the price of odd shapes and
    /// it is worth paying here rather than discovering it later.
    Array get_block_boxes(int chunk_id) const;

    /// Where a piece lying at `piece_xform` rests on `building_chunk`: for each
    /// live box of the piece, as get_block_boxes lists them and in that order,
    /// the point just under its lowest extent in the world -- and the building's
    /// cell there, if that cell is solid and holds a brick. Each cell once, in
    /// the order first found, as x, y, z triples. CityScene._wreck_settled's
    /// walk: in script it was a Dictionary a brick and 12-31 ms for a piece of
    /// 4,000-8,000 bricks coming to rest.
    /// Is any brick of `a` inside a brick of `b`, each where its transform puts
    /// it? Asked of each brick's middle and the corners of the box `share` of
    /// its size round it: 0.9 is all but touching, 0.6 a fifth of a brick deep.
    /// Ask with the smaller as `a` -- it is the one walked. A long brick crossing
    /// `b` between those points is missed; its neighbours seldom are too.
    bool chunks_overlap(int a, const Transform3D &a_xform, int b, const Transform3D &b_xform,
            double share) const;
    /// Every brick of `a` that is, asked at a point a cell over the same box, so
    /// a long brick across `b` is not missed. For a piece about to be frozen, not
    /// for every tick.
    PackedInt32Array overlapping_blocks(int a, const Transform3D &a_xform, int b,
            const Transform3D &b_xform, double share) const;
    PackedInt32Array rest_contacts(int piece_chunk, const Transform3D &piece_xform,
            int building_chunk) const;

    /// Is the centre of any live box of this chunk -- as get_block_boxes lists
    /// them: a whole block's, or each cell of a shaped one -- inside `box`,
    /// leaving out the blocks in `exclude`? CityScene._with_stairs asks it of a
    /// stairwell: walked in script over get_block_boxes it was a Dictionary a
    /// brick, 60-70 ms for a 22,000-brick tower, in the tick a section fell.
    bool any_block_centre_in(int chunk_id, const AABB &box, const PackedInt32Array &exclude) const;

    /// any_block_centre_in for a stack of levels at once: `box` cut into slices
    /// `level_height` tall from its bottom, and a byte per slice, 1 where the
    /// centre of a live box (as get_block_boxes lists them) not in `exclude`
    /// lies in it. One walk of the chunk -- CityScene._sweep_stairs asks it of
    /// every storey round a stairwell at once.
    PackedByteArray block_centre_levels(int chunk_id, const AABB &box, float level_height,
            const PackedInt32Array &exclude) const;

    /// Same list, offset so the centre of mass is at the origin -- what a
    /// rigid body wants. Returns {boxes, com, mass}.
    Dictionary get_body_boxes(int chunk_id) const;

    /// Timings and counts from the last solve_grounded / find_detached_groups.
    Dictionary get_solve_stats(int chunk_id) const;

    // --- grid --------------------------------------------------------------

    static Vector3 grid_to_world(Vector3i cell);
    static Vector3i world_to_grid(Vector3 pos);
    static Vector3 get_cell_size();
    static float get_stud_metres();
    static float get_plate_metres();
    static Color get_filament_colour(int index);
    static int get_filament_count();
    static int get_material_count();
    static String get_material_name(int material);
    static bool is_filament_material(int material);
    static int get_material_colour_count(int material);
    /// Multiple of PLA's life a block of this material has (apply_hit).
    static float get_material_toughness(int material);
    /// Light passes through it (PETG): drawn in the brick shader's blended
    /// pass, and an opaque face against it is kept rather than culled.
    static bool is_material_translucent(int material);
    /// What is left of a block, 0..255 of full; its material scales what full is.
    int get_block_hp(int chunk_id, int block_id) const;
    /// RGB resolved through the material; alpha carries the material to the
    /// shaders (1.0 = material 0). See brick_grid.h block_rgba.
    static Color get_material_colour(int material, int colour);
    static String get_material_colour_name(int material, int colour);

    // --- determinism (Plan.md D9) -----------------------------------------

    /// Every random draw in the brick world comes from here. Never randf().
    // --- threaded face bake -------------------------------------------------
    // The bake is a pure function of a chunk's geometry: which blocks sit
    // where, what shape they are, what colour. It reads none of the state
    // damage changes, so it can run off the main thread while the game keeps
    // playing. It is the single most expensive thing a collapse does.
    void bake_chunk_async(int chunk_id);
    bool bake_ready(int chunk_id);
    bool bake_pending(int chunk_id) const;
    /// Throw a chunk's baked faces away. The bake is 98% of what a chunk costs,
    /// and wreckage nobody is near has no use for it; bake_chunk_async builds it
    /// again when it matters.
    void drop_chunk_bake(int chunk_id);
    /// Bake only the blocks alive now (Chunk::bake_skips_dead): a settled loose
    /// piece sheds the faces of the building it came from. Takes effect at the
    /// next bake (drop_chunk_bake, then bake_chunk_async).
    void set_chunk_bake_skips_dead(int chunk_id, bool on);
    bool get_chunk_bake_skips_dead(int chunk_id) const;
    int bakes_in_flight() const;
    /// Microseconds the main thread has waited in join_chunk_readers, all told:
    /// a write to a chunk a worker was still reading.
    int64_t get_join_wait_usec() const { return join_wait_usec; }

    /// Which way is down for this chunk, in ITS OWN grid axes.
    ///
    /// A chunk's grid does not rotate when the piece it holds topples -- only
    /// its transform does. So for a building lying on its side, weight no
    /// longer flows along grid -Y, and a solve that assumes it does is solving
    /// a building that is not there. Pass the world's down vector rotated into
    /// chunk space and snapped to the nearest grid axis; the foundation level
    /// is recomputed from the blocks that are actually lowest along it.
    void set_chunk_gravity(int chunk_id, Vector3i down);
    Vector3i get_chunk_gravity(int chunk_id) const;

    /// Build a body's collision shapes for a whole chunk, in one call.
    ///
    /// The same work done from GDScript is one `body_add_shape` per block
    /// across the script/engine boundary -- 2,800 of them for a toppling
    /// building, and 35% of what cutting an island out of one costs. Box shapes
    /// are cached by size and shared, because a city has a handful of distinct
    /// brick sizes and tens of thousands of bricks.
    ///
    /// `offset` is subtracted from every box position, for bodies positioned at
    /// their centre of mass. Returns block id -> the shape indices it owns.
    /// `merge` collapses runs of solid cells into as few boxes as possible,
    /// ignoring which block owns them. A settled piece is inert scenery and one
    /// box per brick is what a collapse makes the solver pay for; a merged box
    /// cannot be disabled per block, so anything that damages the piece has to
    /// rebuild its shapes un-merged first.
    ///
    /// `section` >= 0 builds only the blocks of that band of the chunk (the
    /// mesh's bands, `set_chunk_section_plates`; a block is in the band its
    /// lowest cell is in). A standing building's collision is one body a band,
    /// so a hit rebuilds the band it landed in rather than the whole tower.
    ///
    /// `skip_decorative` leaves furniture out: a standing building's furniture
    /// collides through a body of its own (CityScene._room_body), and a piece's
    /// carries its furniture in its own shapes.
    Dictionary add_chunk_shapes(RID body, int chunk_id, Vector3 offset, bool skip_dead,
            bool merge = false, int section = -1, bool skip_decorative = false);

    /// Merged shapes for several bands at once: bodies[i] gets band
    /// sections[i]'s, as add_chunk_shapes(bodies[i], ..., true, true,
    /// sections[i]) would give it. One walk over the chunk's blocks for all of
    /// them, where a call a band walked every block of the building twice --
    /// a mega tower's worst tick merged 15 bands again. Returns each body's
    /// shape count.
    PackedInt32Array add_band_shapes(const Array &bodies, int chunk_id, Vector3 offset,
            const PackedInt32Array &sections, bool skip_decorative = false);

    /// The band (`section` above) each of these blocks is in, -1 for an id
    /// that is not a block of the chunk -- or, with `skip_decorative`, one that
    /// is furniture.
    PackedInt32Array get_block_sections(int chunk_id, const PackedInt32Array &block_ids,
            bool skip_decorative = false) const;

    /// A stable name for what a chunk HOLDS, independent of how it came to
    /// hold it.
    ///
    /// Chunk ids are array indices handed out in creation order, and creation
    /// order is decided by wall-clock budgets -- so two machines running the
    /// same damage shed the same pieces but number them differently. Hashing
    /// the content instead gives every piece the same name everywhere. Built
    /// from each living block's absolute cell and archetype, in sorted cell
    /// order, so it does not depend on block ordering either.
    int64_t get_chunk_content_hash(int chunk_id) const;

    /// Total mass of a chunk's living blocks. Cheap; no boxes built.
    float get_chunk_mass(int chunk_id) const;

    // --- frames -----------------------------------------------------------
    //
    // A FRAME is this chunk at one of the 24 axis-aligned rotations, offset by
    // an exact integer number of TICKS. Docs/BuildMode.md section 2.
    //
    // A tick is gcd(stud, plate) = 0.07 m, so a stud is 5 ticks and a plate is
    // 2. That is the coincidence the whole thing rests on -- 5 plates is
    // exactly 2 studs -- and it means two frames at different rotations can be
    // offset so their bricks actually meet, with no float anywhere in the test.
    //
    // The tick lattice is NEVER an occupancy grid. It is three integers per
    // frame, not per cell; nothing allocates against it. (A 0.07 m occupancy
    // grid would be 50x the cells per block and is not on the table.)

    static int ticks_per_stud();
    static int ticks_per_plate();

    /// Place this chunk as a frame: one of the 24 rotations, at a tick offset.
    /// Recomputes the chunk transform, so nothing downstream needs to know.
    void set_chunk_frame(int chunk_id, int rotation, Vector3i origin_ticks);
    int get_chunk_rotation(int chunk_id) const;
    Vector3i get_chunk_origin_ticks(int chunk_id) const;

    /// Number of axis-aligned rotations. 24, and the sideways ones are in here
    /// -- that is the point of a frame.
    static int rotation_count();

    /// Chunks with more cells than this hold their occupancy in pages, allocated
    /// only where blocks are (Occupancy, brick_types.h). A script asks before making
    /// a huge chunk: a library without paging would allocate it whole.
    static int64_t paged_chunk_cells();

    /// A block's axis-aligned bounding box in WORLD TICKS, as (min, size).
    /// Exact integers whatever the frame's rotation.
    Array get_block_ticks(int chunk_id, int block_id) const;

    /// Would a part placed here collide with anything in another frame?
    /// Occupancy is per chunk, so nothing else can see across a frame boundary.
    /// Authoring-time only; never on the damage path.
    bool overlaps_frame(int chunk_id, Vector3i cell, int archetype_id, int other_chunk) const;

    /// Live blocks of `other_chunk` whose tick box intersects this block's.
    PackedInt32Array get_frame_overlaps(int chunk_id, int block_id, int other_chunk) const;

    // --- welds ------------------------------------------------------------
    //
    // The one STORED graph in the system. Everything else is derived from the
    // occupancy grid and so cannot go stale -- a weld names two specific
    // blocks, so it can.
    //
    // The answer is to store the endpoints but DERIVE the aliveness: a weld is
    // alive exactly while both of its blocks are. Nothing has to be invalidated
    // when a block dies, because nothing cached the answer.

    int add_weld(int chunk_a, int block_a, int chunk_b, int block_b);
    int get_weld_count() const;
    bool is_weld_alive(int weld_id) const;
    Dictionary get_weld(int weld_id) const;
    /// Ids of every weld whose endpoints are both still alive.
    PackedInt32Array get_live_welds() const;
    /// Drop a weld permanently. Editing, not damage.
    bool remove_weld(int weld_id);

    // --- grounding from an explicit seed set -------------------------------

    /// solve_grounded, but seeded from the blocks you name instead of from the
    /// foundation plane.
    ///
    /// A rotated frame has no foundation of its own: its path to ground runs
    /// sideways, through a weld, into another chunk. Without this every
    /// sideways sub-assembly reads as ungrounded and falls off on the first
    /// solve -- the same failure the interior floor slabs had, and it presents
    /// identically. Docs/BuildMode.md section 3.3.
    PackedByteArray solve_grounded_from(int chunk_id, const PackedInt32Array &seeds);

    void set_seed(int64_t seed);
    int64_t get_seed() const;

private:
    /// chunks_overlap, and with `all` the bricks that do instead of the first.
    bool find_overlap(int a, const Transform3D &a_xform, int b, const Transform3D &b_xform,
            double share, PackedInt32Array *all) const;
    // AIWorld walks chunk occupancy cell by cell and has to read it directly --
    // that is the whole reason it lives in this extension (AIPlan R1). It reads;
    // it never writes.
    friend class AIWorld;
    std::vector<brick::Archetype> archetypes;
    /// A read-only copy of `archetypes` for worker jobs, made when a job first
    /// needs it after a change and shared by every job until the next change.
    /// Every bake used to copy the whole palette for itself: with the city's
    /// 273 parts that was ~1 ms of the main thread per building promoted, a
    /// 348-brick tower's bake start costing more than its bricks.
    std::shared_ptr<const std::vector<brick::Archetype>> parts_snapshot;
    std::shared_ptr<const std::vector<brick::Archetype>> palette_snapshot();
    /// Every change to `archetypes` calls this: the next job copies afresh.
    void palette_changed() {
        parts_snapshot.reset();
        join_solves(); // a solve on a worker reads the archetypes
    }
    // A deque, not a vector, for one reason: the face bake runs on a worker
    // thread holding a reference to its chunk, and creating another chunk
    // meanwhile must not move the one being baked. deque never invalidates
    // references on push_back; vector does.
    std::deque<brick::Chunk> chunks;
    // Chunk ids are never reused. A released chunk keeps its slot and answers
    // empty, so a stale id is harmless rather than pointing at an island that
    // happens to have been created since.
    std::vector<uint8_t> chunk_live;

    struct MeshStats {
        int faces_emitted = 0;
        int faces_culled = 0;
        int vertices = 0;
        int indices = 0;
        int blocks_meshed = 0;
        int baked_faces = 0;
        double bake_ms = 0.0;
        double compact_ms = 0.0;
    };
    std::vector<MeshStats> stats;

    struct SolveStats {
        int blocks_visited = 0;
        int grounded = 0;
        int ungrounded = 0;
        int groups = 0;
        double solve_ms = 0.0;
    };
    std::vector<SolveStats> solve_stats;
    std::vector<int> foundation_level;
    /// Per chunk, grid Ys above the foundation that anchor too (set_anchor_levels).
    std::vector<std::vector<int>> anchor_levels;
    /// Per chunk, grid Ys a socketless part hangs from (set_hang_levels).
    std::vector<std::vector<int>> hang_levels;
    /// Is `b` a socketless part hanging from one of `chunk_id`'s hang levels?
    bool hangs_at(int chunk_id, const brick::Block &b) const;
    /// Per block of a band chunk: 1 if it is laid, alive, and its bottom rests
    /// on a block not laid whose record says intact (absent, alive, not
    /// detached) -- held by the storey under it, which stands though it is not
    /// laid (Docs/Space.md 5.3a). Empty for any other chunk, or with no such
    /// block. A staircase (one fixture up a stairwell with no floor in it)
    /// stands only by stacking from the ground, and a storey laid on its own
    /// had its slice of it resting on the slice below, not laid, and falling
    /// (user, 2026-11-15: "the staircase ... falls when I get close").
    std::vector<uint8_t> absent_rests(int chunk_id) const;
    /// Off: absent_rests holds nothing and hangs_at only parts with no sockets
    /// under them, as before 2026-11-16 -- for an A/B (`-- --no-storey-holds`).
    static void set_storey_holds(bool on);
    static bool get_storey_holds();
    static bool storey_holds;
    /// Is a block whose bottom is at height `h` held by the ground there?
    bool grounded_at(int chunk_id, int h) const {
        if (h <= foundation_level[(size_t)chunk_id]) {
            return true;
        }
        const std::vector<int> &a = anchor_levels[(size_t)chunk_id];
        return !a.empty() && std::find(a.begin(), a.end(), h) != a.end();
    }
    /// An anchor above the foundation: weight above it is held there.
    bool extra_anchor(int chunk_id, int h) const {
        const std::vector<int> &a = anchor_levels[(size_t)chunk_id];
        return !a.empty() && h > foundation_level[(size_t)chunk_id]
                && std::find(a.begin(), a.end(), h) != a.end();
    }
    /// Rebuild a chunk's occupancy for the window [y0, y1) (local Y) from its
    /// present blocks.
    void set_occupancy_window(brick::Chunk &c, int y0, int y1);
    /// Per chunk, which grid direction gravity pulls toward. (0,-1,0) unless a
    /// piece has toppled and someone told us otherwise.
    std::vector<Vector3i> chunk_down;

    struct StressState {
        // Tension only. 3-5 N to release a connection, ~2.5 g per brick, so a stud
        // holds roughly 400 times a 1-unit mass. Docs/BrickFailure.md section 4.2.
        float tension_per_stud = 400.0f;
        float max_ratio = 0.0f;
        int failures = 0;
        // Weight resting on this chunk from outside it, in mass units: owner (a
        // piece's id) -> (block, units) pairs. Every solve adds it to the blocks'
        // own weight. Ordered, so two machines sum in the same order.
        std::map<int32_t, std::vector<std::pair<int32_t, int64_t>>> loads;
        // Per block, from the last solve: how much more mass could rest on it
        // before a tension joint on its way to the ground lets go. INT64_MAX
        // for a block whose every way down is compression (Docs/AI.md 3.10).
        // Empty until the chunk has been solved.
        std::vector<int64_t> headroom;
    };
    std::vector<StressState> stress;

    /// Fire, per chunk: the blocks with any heat, by id (ordered: the step is
    /// the same every run). See fire_step.
    struct FireBlock {
        float heat = 0.0f;
        float fuel = 0.0f;      ///< seconds left; burning while > 0
        float fuel0 = 0.0f;
        float age = 0.0f;       ///< seconds burning
        bool burning = false;
    };
    std::vector<std::map<int32_t, FireBlock>> fire_state;
    std::map<int32_t, FireBlock> *fire_of(int chunk_id);

    // Scratch for the structural solve, one set per thread that solves
    // (solve_structures runs several buildings' solves at once). Slot 0 is the
    // calling thread's, so everything that solves on the main thread and then
    // reads the result back (get_block_capacity) sees what it always saw.
    //
    // depth: the support DAG from the last grounding solve, how far each
    // block is from the ground along its load path, counted in cells of
    // height (plates in a city, courses in the mine world's ground) -- not in
    // joints (solve_grounded says why) -- with queue the order the walk
    // settled them in, nondecreasing depth. Load flows from a block to every
    // neighbour of strictly lower depth, shared by contact area -- NOT down a
    // spanning tree, which would funnel a whole building through one edge,
    // and not straight down either, which leaves an undercut wall
    // transmitting nothing. buckets is the walk's queue, a list per depth,
    // empty between walks. mark and grounded are reused across solves so a
    // collapse does not allocate per hit.
    struct SolveScratch {
        std::vector<int32_t> depth;
        std::vector<uint8_t> mark;
        std::vector<int32_t> queue;
        std::vector<uint8_t> grounded;
        std::vector<std::vector<int32_t>> buckets;
        std::vector<int32_t> height;   // each block's height along up, this walk
    };
    int last_hit_hurt = 0;   // get_last_hit_hurt
    static constexpr int SOLVE_SLOTS = 8;
    SolveScratch scratch_slots[SOLVE_SLOTS];
    static thread_local int scratch_slot;
    SolveScratch &solve_scratch() { return scratch_slots[scratch_slot]; }
    const SolveScratch &solve_scratch() const { return scratch_slots[scratch_slot]; }

    int64_t rng_seed = 0;
    uint64_t rng_state = 0;


    // One per chunk, built the first time a chunk is solved and dropped when a
    // block is placed in it or removed from it. See brick::JointCache.
    std::vector<brick::JointCache> joint_cache;
    // One per chunk: whether it is known to be in one piece, and the blocks
    // changed since (get_components_near). Every place a block dies, is cut
    // (support_broken, bottom_broken), placed or removed says so (conn_touch);
    // what changes a chunk wholesale says it is not known any more
    // (conn_forget). Past CONN_TOUCHED_MAX changes it is not known either.
    struct ConnWatch {
        bool whole = false;
        std::vector<int32_t> touched;
        /// Moves on every structural change, whole or not (conn_touch,
        /// conn_forget, a role changed): what the strength tree cache keys on.
        /// 0 for a chunk made or freed since: never a cache hit.
        uint64_t stamp = 0;
    };
    uint64_t struct_clock = 0;
    void struct_bump(int chunk_id) {
        conn_watch[(size_t)chunk_id].stamp = ++struct_clock;
    }
    std::vector<ConnWatch> conn_watch;
    static constexpr size_t CONN_TOUCHED_MAX = 4096;
    void conn_touch(int chunk_id, int32_t bid) {
        ConnWatch &w = conn_watch[(size_t)chunk_id];
        w.stamp = ++struct_clock;
        if (!w.whole) {
            return;
        }
        if (w.touched.size() >= CONN_TOUCHED_MAX) {
            w.whole = false;
            w.touched.clear();
            return;
        }
        w.touched.push_back(bid);
    }
    void conn_forget(int chunk_id) {
        ConnWatch &w = conn_watch[(size_t)chunk_id];
        w.stamp = ++struct_clock;
        w.whole = false;
        w.touched.clear();
    }
    Array components_all(int chunk_id);
    PackedInt32Array spans_from(int chunk_id, float reach_studs, const std::vector<uint8_t> *seeds,
            bool apply);
    bool components_check = false;
    int64_t near_stats[7] = { 0, 0, 0, 0, 0, 0, 0 };
    struct ChunkTemplate {
        Vector3i origin;
        Vector3i dims;
        std::vector<brick::Block> blocks;
        brick::JointCache joints;
    };
    std::vector<ChunkTemplate> templates;
    const brick::JointCache &joints_of(int chunk_id);
    /// Bake the chunk's strength tree over its live structural blocks.
    /// `leaf_block` gets each leaf's block id; returns the bake's microseconds.
    int64_t bake_strength_tree(int chunk_id, brick::StrengthTree &tree,
            std::vector<int32_t> &leaf_block, int64_t *joint_count = nullptr);
    /// The last strength tree baked per chunk, kept until its stamp moves: a
    /// landing asks strength_split, then the split asks again with nothing
    /// changed in between, and a piece that lands twice untouched is not baked
    /// twice. Main thread only (strength_split is).
    struct TreeCache {
        uint64_t stamp = 0;
        brick::StrengthTree tree;
        std::vector<int32_t> leaf_block;
    };
    std::unordered_map<int, TreeCache> tree_cache;
    int64_t tree_bakes = 0;
    int64_t tree_hits = 0;
    int64_t tree_bake_usec = 0;
    int64_t tree_bake_worst_usec = 0;
    /// The chunk's tree: from the cache, or baked and kept.
    const TreeCache &strength_tree_of(int chunk_id);
    /// One block's runs, in the order joints_of lays them: up, then down.
    void block_runs(const brick::Chunk &c, int32_t bid, std::vector<brick::JointRun> &out) const;
    /// Keep a built cache true after `bid` was placed or removed: its runs and
    /// those of `touching` (what is directly above and below its cells) redone.
    void joints_changed(int chunk_id, int32_t bid, const std::vector<int32_t> &touching,
            bool placed);
    /// What is directly above and below `bid`'s solid cells, itself excluded.
    void blocks_touching(const brick::Chunk &c, int32_t bid, std::vector<int32_t> &out) const;

    // check_stability and find_detached_groups on the grounding already in
    // scratch_depth, without walking it again. See solve_structure.
    Dictionary stability_of_grounding(int chunk_id);

    // A chunk's centre of mass (chunk space) and total mass, from its live
    // blocks. What get_body_boxes reports as com and mass, without the boxes.
    void body_mass(int chunk_id, Vector3 &com, float &mass) const;
    Array detached_groups_of(int chunk_id, const uint8_t *grounded);

    /// A weld: two blocks in two frames, held rigidly together.
    ///
    /// `present` is whether the weld was ever removed by an EDIT. Whether it is
    /// currently load-bearing is derived from its blocks and never stored.
    struct Weld {
        int32_t chunk_a = -1;
        int32_t block_a = -1;
        int32_t chunk_b = -1;
        int32_t block_b = -1;
        bool present = false;
    };
    std::vector<Weld> welds;

    bool valid_chunk(int chunk_id) const;
    bool valid_archetype(int archetype_id) const;

    /// Generate every potentially-visible face of a chunk, once. Invalidated
    /// by placement, never by damage.
    void bake_chunk_faces(brick::Chunk &c);

    /// One chunk's bake, running or finished, on a thread of its own.
    /// A stand-in's arrays as plain vectors: what a worker can fill.
    struct CoarseOut {
        std::vector<Vector3> vv;
        std::vector<Vector3> nn;
        std::vector<Color> cc;
        std::vector<Vector2> uu;
        std::vector<Vector2> u2;
        std::vector<int32_t> ii;
        double ms = 0.0;
    };
    struct CoarseJob {
        int chunk_id = -1;
        CoarseOut out;
        /// `out` as the mesh's arrays, made on the worker too: copying them
        /// was 2-5 ms of the main thread a stand-in (take_coarse_mesh).
        Array arrays;
        std::shared_ptr<const std::vector<brick::Archetype>> parts; // as a BakeJob's
        std::atomic<bool> done{false};
        std::thread worker;
    };
    std::vector<std::unique_ptr<CoarseJob>> coarse_jobs;
    static void coarse_faces_into(const brick::Chunk &c, const std::vector<brick::Archetype> &archetypes,
            CoarseOut &out);
    static Array coarse_arrays(const CoarseOut &o);
    /// Wait for a chunk's stand-in worker and drop what it made.
    void settle_coarse_job(int chunk_id);

    /// What the chamfer builder reads: a run of baked faces, by pointer.
    struct ChamferIn {
        const Vector3 *verts = nullptr;   // four a face, from the run's first
        const Vector3 *normals = nullptr;
        const Color *colours = nullptr;
        const Vector2 *uvs = nullptr;
        const Vector2 *uv2s = nullptr;
        const uint32_t *edge = nullptr;   // one a face
        const uint8_t *corner = nullptr;  // one a face (FaceBake::corner)
        const uint8_t *drawn = nullptr;   // one a face, or null for every face
        /// The run's facet floors (FaceBake::floors), and the bake's number
        /// for the run's first face (a floor names its face by that).
        const brick::FaceBake::Floor *floors = nullptr;
        int floor_count = 0;
        int face_base = 0;
        int faces = 0;
        float bevel = 0.0f;
        /// One a face, or null: the block that owns it, the block on its far
        /// side (-1 open air), and whether its block is a plain box. A box is
        /// drawn as a WHOLE bevelled box of its own (chamfer_faces_into),
        /// carried by its first face.
        const int32_t *owner = nullptr;
        const int32_t *other = nullptr;
        const uint8_t *box = nullptr;
        /// Corner posts (chamfer_posts), or null: POST_FLOATS floats a post,
        /// and per face the first of its posts (faces + 1, the last closing).
        /// A carrier face draws its posts with its box.
        const float *posts = nullptr;
        const int32_t *post_at = nullptr;
    };
    /// A corner post: axis, from, to (metres along it), the edge line's two
    /// other coordinates, and the diamond's half diagonal.
    static constexpr int POST_FLOATS = 6;
    struct ChamferOut {
        std::vector<Vector3> vv;
        std::vector<Vector3> nn;
        std::vector<Color> cc;
        std::vector<Vector2> uu;
        std::vector<Vector2> u2;
        /// Per face, the first of its quads (four vertices each); one more
        /// closes the last. A face not drawn (ChamferIn::drawn) has none.
        std::vector<int32_t> quad_first;
        /// Per face: 1 where it carries its block's whole box -- drawn while
        /// the block lives, whatever stands against the face.
        std::vector<uint8_t> carrier;
        double ms = 0.0;
    };
    static void chamfer_faces_into(const ChamferIn &in, ChamferOut &out);
    struct ChamferJob {
        int chunk_id = -1;
        int section = -1;
        uint32_t serial = 0;
        // The bake's arrays, held so the worker's pointers stay good: a bake
        // is never written after it is made, only replaced.
        PackedVector3Array verts;
        PackedVector3Array normals;
        PackedColorArray colours;
        PackedVector2Array uvs;
        PackedVector2Array uv2s;
        std::vector<uint32_t> edge;
        std::vector<uint8_t> corner;
        std::vector<brick::FaceBake::Floor> floors;
        std::vector<int32_t> owner;
        std::vector<int32_t> other;
        std::vector<uint8_t> box;
        std::vector<float> posts;
        std::vector<int32_t> post_at;
        ChamferIn in;
        ChamferOut out;
        /// `out`'s vertices as the mesh's arrays, made on the worker (as a
        /// CoarseJob's): the copy is the main thread's no more.
        Array arrays;
        std::atomic<bool> done{false};
        std::thread worker;
    };
    std::vector<std::unique_ptr<ChamferJob>> chamfer_jobs;
    /// A chamfered band on the GPU: what is needed to patch its indices.
    struct ChamferBand {
        uint32_t serial = 0;
        std::vector<int32_t> quad_first;
        std::vector<uint8_t> carrier;
        PackedInt32Array live;
    };
    std::map<std::pair<int, int>, ChamferBand> chamfer_bands;
    /// A chamfered band's indices for the bricks alive now: six a quad, zeros
    /// for a face not drawn, so the length never changes.
    /// Which faces of a run belong to plain boxes (ChamferIn::box).
    void chamfer_box_flags(const brick::Chunk &c, const brick::FaceBake &bake, int first, int faces,
            std::vector<uint8_t> &out) const;
    /// The corner posts of a run's boxes (Docs/BrickBevel.md 2.6), carried by
    /// the faces `box` marks as carriers.
    void chamfer_posts(const brick::Chunk &c, const brick::FaceBake &bake, int first, int faces,
            float bevel, const std::vector<uint8_t> &box, std::vector<float> &posts,
            std::vector<int32_t> &post_at) const;
    /// The chamfered mesh of a bake of this chunk, whole. Writes to nothing but
    /// its answer, so it can run on a worker.
    Array chamfer_mesh_of(const brick::Chunk &c, const brick::FaceBake &bake, double bevel,
            int &quads_out, double &ms_out) const;
    static void chamfer_indices(const brick::Chunk &c, int section,
            const std::vector<int32_t> &quad_first, PackedInt32Array &out,
            const std::vector<uint8_t> &carrier = {});
    static Array chamfer_arrays(const ChamferOut &o);
    PackedFloat32Array chunk_studs(int chunk_id, int section, bool furniture,
            std::vector<uint8_t> *open = nullptr) const;
    int last_chamfer_tris = 0;
    double last_chamfer_ms = 0.0;

    struct BakeJob {
        int chunk_id = -1;
        brick::FaceBake bake;
        // The palette as it was when the job started (palette_snapshot): held
        // for as long as the worker reads it, whatever the palette does since.
        std::shared_ptr<const std::vector<brick::Archetype>> parts;
        std::atomic<bool> done{false};
        // Set by join_chunk_readers: the chunk is about to be written, so the
        // worker stops at its next block rather than finishing a bake the
        // main thread would have to wait the whole of.
        std::atomic<bool> cancel{false};
        std::thread worker;
    };
    std::vector<std::unique_ptr<BakeJob>> bake_jobs;
    int64_t join_wait_usec = 0;

    // A building's structure solve on a worker (solve_structure_async). It
    // reads and writes its own chunk and reads the archetypes and the
    // per-chunk tables, so the main thread waits for it before touching that
    // chunk (wait_solve, from valid_chunk), and for all of them before
    // growing a table (join_solves: create_chunk, palette_changed).
    struct SolveJob {
        int chunk_id = -1;
        int slot = 0;          ///< scratch slot, 1..SOLVE_SLOTS-1 (0 is the main thread's)
        std::thread worker;
        std::atomic<bool> done{false};
        bool stale = false;    ///< its structure was written after the solve began
        double ms = 0.0;
        Dictionary result;
    };
    mutable std::vector<std::unique_ptr<SolveJob>> solve_jobs;
    std::atomic<int> solves_live{0}; ///< solve_jobs.size(), readable from any thread
    std::thread::id main_thread = std::this_thread::get_id();
    mutable int64_t solve_started = 0, solve_waited = 0, solve_wait_usec = 0,
            solve_stale = 0, solve_busy = 0;
    void wait_solve(int chunk_id) const;
    void join_solves() const;
    /// A write that changes what a solve would answer: waits for (valid_chunk
    /// already has) and marks stale any solve of the chunk in flight.
    void structural_write(int chunk_id);
    /// Chunks whose bake was cancelled by a write: bake_ready starts it again
    /// when next asked, once the writes of the tick are over.
    std::unordered_set<int> bake_restart;

    /// Box collision shapes, shared by size. Keyed by size in tenths of a
    /// millimetre so a float size is a stable key.
    std::map<Vector3i, RID> box_shapes;
    /// (archetype, hull) -> shared convex shape. Created on first use, like
    /// box_shapes, and freed with the world.
    std::map<std::pair<int, int>, RID> hull_shapes;
    RID hull_shape_for(int archetype_id, int hull);
    void free_hull_shapes(int archetype_id);
    RID box_shape_for(const Vector3 &size);
    double last_coarse_ms = 0.0;
    Dictionary add_merged_shapes(RID body, int chunk_id, Vector3 offset, int section = -1,
            bool skip_decorative = false);
    /// The merge itself, over the blocks given (alive ones): as few boxes as
    /// cover their solid cells, and a hull shape each for authored parts.
    /// Returns the shape count.
    int merge_blocks_into(RID body, const brick::Chunk &c, Vector3 offset,
            const std::vector<const brick::Block *> &blocks);

    BakeJob *find_bake_job(int chunk_id);
    /// Join a chunk's bake if one is running. `adopt` takes the result; without
    /// it the work is thrown away, which is what a geometry change wants.
    void settle_bake_job(int chunk_id, bool adopt);
    /// Stop every worker reading this chunk before ANY write to its blocks or
    /// occupancy: a push_back can move the block list out from under one. A
    /// running bake is cancelled and restarted by bake_ready; a finished one,
    /// and a stand-in, are waited for and kept.
    void join_chunk_readers(int chunk_id);

    /// Fill c.live_indices for the current alive state. Fixed length: six per
    /// baked face, degenerate where the face is not drawn.
    void fill_indices(brick::Chunk &c, MeshStats &st, PackedInt32Array &out);
    /// After a full fill_indices into c.live_indices: what it was filled
    /// against, for refill_changed.
    void track_indices(brick::Chunk &c, int emitted);
    /// Redo, in c.live_indices, only the faces of blocks whose alive flag has
    /// changed since the last fill, and the faces they hid. The faces written
    /// go in `changed`. False when it cannot (no fill to go from, another bake,
    /// too much changed): the caller fills in full.
    bool refill_changed(brick::Chunk &c, std::vector<int32_t> &changed);
    /// Probes: every patch made by refill_changed is checked against a full
    /// fill. get_index_patch_stats: [patches made from what changed, full
    /// fills, faces written, patches that differed from a full fill].
    bool index_check = false;
    int64_t index_stats[4] = { 0, 0, 0, 0 };
    void set_index_check(bool on) { index_check = on; }
    PackedInt64Array get_index_patch_stats() const {
        PackedInt64Array a;
        for (int i = 0; i < 4; ++i) {
            a.push_back(index_stats[i]);
        }
        return a;
    }
    void index_verify(brick::Chunk &c);

    /// Shared meshing core. mask == nullptr means "every live block"; otherwise
    /// only masked blocks are meshed AND only masked blocks cull each other's
    /// faces, so a group that breaks away grows a surface where the break was.
    Array build_mesh_internal(brick::Chunk &c, MeshStats &st,
            const std::vector<uint8_t> *mask, const Vector3 &offset, bool write_ranges);

    /// Centre of a block in chunk-local metres, plus its size in metres.
    void block_extent(const brick::Chunk &c, const brick::Block &b,
            Vector3 &out_centre, Vector3 &out_size) const;
};

#endif // BRICK_WORLD_H
