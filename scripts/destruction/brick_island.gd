class_name BrickIsland
extends RefCounted

## A detached piece of structure, carried by a rigid body.
##
## The island IS a chunk in BrickWorld -- same grid, same archetypes, same
## connectivity -- so everything that works on a building works on a piece of
## one. That is what lets it be shot at, re-solved and broken apart again when
## it lands. A bag of boxes could do none of those.
##
## Collision goes on the body's RID rather than as CollisionShape3D children.
## 633 shapes as nodes measured 1.8 SECONDS to spawn; the same shapes on the RID
## are milliseconds, and it is the same lesson as the static body: shapes go on
## before the body joins a space.

var chunk := -1
## Which piece this is, the same number on every machine: the seq of the command
## that created it (DamageLog.piece_id). -1 for a piece nothing recorded.
var piece_id := -1
## The building it came from.
var owner := -1
var body: RigidBody3D
var mesh: MeshInstance3D
## The surface whose index bytes get patched in place. Held separately because
## MeshInstance3D.mesh is typed Mesh, and losing this reference is what forces a
## full vertex re-upload.
var array_mesh: ArrayMesh
## Band meshes inherited from a building that toppled whole (city_scene
## SECTION_PLATES). They already hold the right geometry, so a piece that has
## just come down draws for nothing; damage PATCHES them, band by band, as it
## does a standing building's (IslandManager._patch_bands). Only a change a
## patch cannot carry frees them and makes it an ordinary one-mesh island.
var bands: Array = []
## Each band's index buffer size in bytes, as the building had it: a band can
## be patched only while its buffer is the length it was built at.
var band_bytes: Array = []
## Bands the building was still uploading when it toppled, handed over rather
## than waited for (CityDrawing.take_bands; Docs/WhereWorkRuns.md 3.1): slot ->
## [task, holder, arrays, alive]. Their slots are holes until the upload is done;
## IslandManager._fill_band_holes takes the mesh then, if the bricks are still
## the ones it was built from (`alive`), and builds the band itself if not.
var owed_bands: Dictionary = {}
## Size of that surface's index buffer, in bytes. A patch is only valid
## while the buffer is the length it was built at.
var index_bytes := 0
## 2 or 4: the width that surface stores indices at.
var index_width := 4
var local_com := Vector3.ZERO
## Half the diagonal of this piece's bounding box. A cheap sphere test with it
## rejects most islands before anything has to build a world-space AABB, which
## matters because every hit used to ask every island whether it was in range.
var radius := 0.0
## block id -> the shape indices it owns on the body. A shaped part contributes
## more than one, so this cannot be an identity map the way the static chunk's is.
var shape_map := {}
var shape_count := 0
## Its collision is merged boxes that ignore block identity, so no block can
## be disabled on its own. Anything that damages this piece has to rebuild
## the shapes per block first.
var merged := false
## It FALLS with merged collision: a big piece carries as few boxes as its shape
## allows from the moment it breaks off, not one per brick (IslandManager.
## MERGE_FALLING_BLOCKS). Whatever changes its blocks while it is moving marks
## it `reshape_due`, and it is rebuilt merged once, at the end of the tick.
var fly_merged := false
var reshape_due := false
## The physics tick its merged collision was last rebuilt after a change
## (IslandManager._flush_reshapes, AIR_RESHAPE_TICKS).
var reshaped_tick := -1000
## Bumped by every change to its blocks (IslandManager._touched). A capture
## spread over several ticks is only good if nothing changed while it ran.
var edits := 0
## Being captured to go to sleep, a slice a tick. See IslandManager._sleep_or_begin.
var capturing := false
var prev_speed := 0.0
var peak_speed := 0.0
var max_speed_lost := 0.0
## Half the length of what is left of it, and the middle of that from its body's
## origin (IslandManager._measure). `radius` is a sphere round the origin that holds
## the piece as it was made; one brick left of a tower had 55 m of it.
var reach := 0.0
var mid := Vector3.ZERO
## Since when it has been awake but for moments: its age, for the rule that nothing
## may move for good (IslandManager.RESTLESS_MS).
var restless_since := 0
var born_ms := 0   ## IslandManager.clock_ms, as every time here: of physics, not of the wall
var settled := false
## When it came to rest, for the debris cap's eviction order. `born_ms` is when
## it was CUT, which for a piece that tumbled for ten seconds is a different
## thing -- and what "oldest debris" means is oldest at rest, not first cut.
var settled_ms := 0
## Blocks it held when it settled. Cached because the cap sorts on it every
## time it runs and asking the world costs a call per island.
var settled_blocks := 0
## Debris (IslandManager.DEBRIS_MAX_BLOCKS): kept while it can be seen, gone once
## it cannot. Big sections never are -- a piece that stays intact is what the
## whole model exists to produce.
var disposable := false
## Big enough to hide behind or stand on (IslandManager.is_landmark_size). The
## opposite of disposable except for a fixture made rubble on purpose.
var landmark := false
## Debris only (disposable): the physics tick this machine's camera last had it
## in view on, and when it started shrinking away (0: it has not). Ticks, not
## milliseconds: a hitch longer than DEBRIS_UNSEEN_TICKS is not a second of
## nobody looking. See IslandManager.DEBRIS_UNSEEN_TICKS.
var seen_tick := 0
## A mesh being built for it on a worker (IslandManager._mesh_jobs): the task id,
## or -1. Anything asked of its mesh meanwhile waits for it (mesh_again), since
## the patches that follow are worked out against the mesh that job builds.
var mesh_job := -1
## Its bands are a toppled building's, drawn as a box a brick (BrickBoxes):
## a hit fills again the bands it reached (IslandManager._patch_bands), and
## they are whole without a bake.
var boxed := false
## It carries lamp bricks, and has no power: every node that draws it is told
## (IslandManager.unpower), so its lights are off.
var dark := false
## Its mesh is built and waiting for the upload budget
## (IslandManager.UPLOAD_VERTS_PER_TICK): treated like a job in flight.
var upload_waiting := false
## Drawn far off as the coarse stand-in (IslandManager.ISLAND_MESH_RANGE;
## BrickWorld.build_chunk_coarse_mesh), its bake given back: whatever changes
## it builds the stand-in again. Set false to ask for its bricks back.
var coarse := false
## What it is drawing NOW is the stand-in -- which lags `coarse` while the
## bricks it asked for are baking. A stand-in's index buffer is not the bake's,
## and is never patched.
var coarse_drawn := false
## Bands being built for it a few a tick (IslandManager._advance_slices), while
## what it drew before goes on drawing; they replace it when the last is built.
## `slicing` is set from the start of that until the swap.
var slicing := false
var slices: Array = []
var slice_bytes: Array = []
var slice_gen := 0       ## bumped when its bands are dropped: a mesh still on a worker is then thrown away
var slice_pending := 0   ## of its bands, meshes still being made on a worker
## The arrays its coarse mesh was made from, while it is drawn by one: what a
## stand-in it leaves is merged from (IslandManager's rubble field). Reading a
## mesh back from the renderer instead was the GPU's copy -- 54 ms of a merge on
## the main thread, 545 on a worker.
var coarse_arrays: Array = []
## The physics tick its stand-in was last built (IslandManager.COARSE_REBUILD_TICKS).
var coarse_tick := -1000000
## How long its last stand-in took to build, ms (IslandManager.coarse_wait).
var coarse_ms := 0.0
## Its shadow from further off than CityScene.BRICK_SHADOW_RANGE: its coarse
## stand-in, shadows only, under `mesh` (IslandManager.want_shadow_proxy). Null
## until the first is built; its bricks cast meanwhile.
var shadow_mesh: MeshInstance3D
## The chunk version the shadow was built from, and the tick it was asked for.
var shadow_alive := -1
var shadow_tick := -1000000
## The index slots its bake had when it was last baked again to leave dead faces
## out (IslandManager._compact_due): never baked again for the same slots.
var compact_slots := 0
## Where it was when it was woken or cut out, and whether it has started to
## move since. Once it moves, what was resting on it there is woken
## (IslandManager.support_gone) -- not before: something woken that stays put
## was holding up what it held up, and still is.
var ripple_box := AABB()
var ripple_pending := false
## Times it was about to settle with nothing under it and was nudged instead
## (IslandManager.SUPPORT_TRIES).
var unsupported_tries := 0
## Something outside physics is holding this piece up or pushing it about --
## a tornado's wind -- until this time (IslandManager.clock_ms). It does not settle
## before then, however slow it is: slow in the wind is not at rest.
## IslandManager.hold_awake.
var hold_until_ms := 0
## Where the last IslandManager.tick left it and how it was moving, and which
## tick that was: what a launch is put back to (IslandManager._undo_launch).
var left_at := Transform3D.IDENTITY
var left_linear := Vector3.ZERO
var left_angular := Vector3.ZERO
var left_tick := -1
## The bodies it passes through until it is clear of them, a launch out of them
## undone (IslandManager._undo_launch, _end_passing).
var passing: Array = []
## How often it has had bricks crushed out of it, or out of what it lay in, as it
## came to rest (IslandManager._crush_overlap).
var crushes := 0
## It has been let go once from under a heavier piece that came to rest on it
## (IslandManager._free_posts).
var was_post := false
## The tick something last pushed it on purpose (IslandManager.push_near).
var pushed_tick := -1
## Ticks in a row it has been going faster than IMPACT_MIN_SPEED, up to the
## last one: what makes a speed drop a landing rather than a jolt.
var fall_ticks := 0
var mesh_again := false
var mesh_again_full := false
var fade_since := 0
## 1 drawn at full size, 0 shrunk away.
var fade := 1.0
## When this piece last dropped under IslandManager.SETTLE_SPEED and stayed
## there; 0 while it is moving faster. What settles it by rule rather than by
## waiting for the physics to call it asleep.
var slow_since := 0
## Something is under it: it has come down on the ground, a building or a piece
## (IslandManager._note_landing). Until then it is in the air, and passes
## through other pieces in the air (Layers.AIRBORNE_MASK).
var landed := false
## IslandManager.body_census: its size class when it was made, and from what.
var census_cls := -1
var census_from := ""
## What last broke it, for the census of what comes off it: "landing" (it
## landed), "struck" (something landed on it), "hit" (a blast or a shot).
var shed_cause := ""
## Cracks across this piece a landing has put in and the split has still to
## cut it along (IslandManager.split_if_broken): planes in cells from its
## grid's origin, along X and along Z (BrickWorld.crack_components).
var cracks_x := PackedInt32Array()
## A landing the strength tree breaks, still to be cut (IslandManager.
## split_if_broken): [point in chunk-local metres, energy in first cuts, falloff in
## metres] for BrickWorld.strength_split (relative). Empty: none.
var tree_hit: Array = []
var cracks_z := PackedInt32Array()
## Ticks a landed piece has been falling fast and touching nothing: in the air
## again (IslandManager.AIRBORNE_AGAIN_TICKS).
var air_ticks := 0
## When it last went slower than IslandManager.SETTLE_JITTER_SPEED, landed, and
## stayed so (0: it has not). See SETTLE_JITTER_SPEED.
var jitter_since := 0
var jitter_at := Transform3D.IDENTITY   ## where it lay then (SETTLE_JITTER_ROOM)
## The same for one too old to wait for (IslandManager.SETTLE_MAX_ROOM).
var old_since := 0
var old_at := Transform3D.IDENTITY
## Non-zero when this island is a single brick drawn from a shared MultiMesh
## rather than its own MeshInstance3D. The key is the brick's box size.
var mm_key := Vector3.ZERO
var mm_colour := Color.WHITE

## Set whenever this island loses blocks. Only then is it worth asking the
## extension how many it has left -- that question walks every block in the
## chunk, and asking it for every island every tick was most of a frame at 373
## islands.
var changed := true
## Already waiting in the landing queue; do not queue it twice.
var fracture_queued := false
## Physics ticks this piece has existed with a MeshInstance3D and nothing in it
## -- i.e. ticks spent invisible. Reset when it finally gets geometry.
var blind_ticks := 0
## Of those ticks, what it was waiting for (IslandManager._count_meshless).
var blind_stages := {}
## Do not rebuild this piece's mesh before this process frame: a child it shed
## is still coming up, and until it has, these bricks are drawn by nobody else.
var hold_until := -1
## When that hold began, and the children it is for that were shed undrawn
## (their mesh on a worker): the hold lasts until they are drawn, up to
## IslandManager.HOLD_MAX_FRAMES.
var hold_started := -1
## Band meshes a full rebuild has replaced, still drawing until the one mesh
## it builds is up (IslandManager._apply_mesh lets them go).
var retiring_bands: Array = []
var waiting_children: Array = []
var fractures := 0   ## times damage split this island
var impacts := 0     ## times it landed hard enough to lose blocks
## Times it has come back from sleep. Diagnostic: a piece that has been through a
## ChunkRecord round trip is the first suspect when it disagrees with a replay.
var wakes := 0


func is_valid() -> bool:
	return chunk >= 0 and is_instance_valid(body)


## Body space and chunk space differ by the centre-of-mass offset, because the
## body is positioned AT the centre of mass and its shapes are laid out around
## the origin. Everything that converts between them goes through here.
func chunk_transform() -> Transform3D:
	return body.global_transform * Transform3D(Basis(), -local_com)


func chunk_to_world(local: Vector3) -> Vector3:
	return chunk_transform() * local


func world_to_chunk(world_point: Vector3) -> Vector3:
	return chunk_transform().affine_inverse() * world_point


## Take these blocks' collision out of the body.
##
## The body is lifted out of its space first. `body_set_shape_disabled` costs
## time proportional to the body's shape count while the body is IN a space, so
## disabling a thousand shapes in a loop is quadratic -- the same trap the
## static chunk bodies hit, and the reason breaking a large fallen section
## stalled the game.
func disable_blocks(ids: PackedInt32Array, space: RID = RID()) -> void:
	if ids.is_empty():
		return
	# Merged boxes span blocks, so there is no one block's shape to switch
	# off. A piece that is merged at this point is falling merged, and is
	# rebuilt whole at the end of the tick (IslandManager._flush_reshapes).
	if merged:
		return
	var rid := body.get_rid()
	var was_space := PhysicsServer3D.body_get_space(rid) if space == RID() else space
	if was_space.is_valid():
		PhysicsServer3D.body_set_space(rid, RID())
	for bid in ids:
		if not shape_map.has(bid):
			continue
		for shape_index in shape_map[bid]:
			PhysicsServer3D.body_set_shape_disabled(rid, shape_index, true)
	if was_space.is_valid():
		PhysicsServer3D.body_set_space(rid, was_space)
		# Rejoining a space is a teleport as far as interpolation is concerned,
		# even though the body has not moved a millimetre. Without this the
		# interpolator blends it in from whatever transform it held before the
		# lift -- for one frame the piece is drawn somewhere else entirely,
		# which reads as it vanishing at the exact moment it is shot.
		#
		# Same reasoning as the spawn path in IslandManager, which already does
		# this; damage is just a second door into the same problem.
		body.reset_physics_interpolation()
		if mesh != null:
			mesh.reset_physics_interpolation()
