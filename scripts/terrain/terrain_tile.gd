class_name TerrainTile
extends Node3D

## One 32x32 stud tile of brick ground — 11.2 m, the same XZ footprint a chunk
## has, so a tile that takes damage becomes exactly one chunk
## ([Docs/Terrain.md](../../Docs/Terrain.md) §3, §11).
##
## **Nothing here decides anything.** The generator, the packer, the surface
## classification and the mesh all live in `BrickTerrain` (D1 — the core is
## C++ from day one, and terrain truth is core). This script is the Godot-side
## assembly: turn one `build_tile` result into nodes.
##
## That split is why there is one boundary crossing a tile rather than one a
## piece. `build_tile` hands back the mesh arrays ready for
## `add_surface_from_arrays`, the stud and scatter buffers in exactly
## `MultiMesh.set_buffer`'s layout, and the collision boxes as six floats each,
## so the loops below are uploads and not work.

## Real bevels near the camera are the brick overlay's instanced bricks
## (TerrainBricks, Docs/BrickOverlay.md). The old chamfered copy of each near
## tile (build_tile_chamfered) was deleted on 2026-11-24.
## How far from the eye a tile's behind faces are drawn at all: the overlay's
## reach (12 m) plus a tile's diagonal (16 m), from the tile's corner.
const BEHIND_RANGE := 30.0
## Did this tile's bake make its behind faces (it was near the eye)?
var behind_baked := false


## Its behind faces gone (the eye went away): memory back, drawn no more.
func drop_behind() -> void:
	behind_baked = false
	_drawn_hash.erase("SurfaceBehind")
	var n := get_node_or_null(^"SurfaceBehind")
	if n != null:
		n.queue_free()

const STUD_RANGE := 18.0      ## §7.2 tier 0 — geometry studs inside this.

const SCATTER_RANGE := 30.0   ## §8.
const BRICK_RANGE := 70.0     ## Terrain.md 18.7: bricks in curved ground.
const RANGE_FADE := 6.0

## MultiMesh.set_buffer, TRANSFORM_3D with use_colors: twelve floats of
## transform then four of colour.
const FLOATS_PER_INSTANCE := 16
## ...and with use_custom_data, four more: the ground's studs with the sky
## light on (build_tile's "stud_stride" 20: each stud's sky and block light,
## Docs/MineWorld.md 20), drawn by sky_stud_material in their own kinds.
const FLOATS_PER_SKY_STUD := 20

## The surface format flag for the print-material channel. One place, because
## every mesh that uses `terrain.gdshader` needs the same one.
const CUSTOM0_FLAGS := Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT

var tx := 0
var tz := 0

var piece_count := 0
var tri_count := 0
var stud_count := 0
var scatter_count := 0
var build_ms := 0.0
## Cells drawn as curved ground rather than packed into pieces (§18.5).
var curve_cells := 0

## The tile's collider, owned directly rather than through nodes: ONE STATIC
## BODY A COLLIDER REGION (Docs/HandoffEditCells.md step 1). Jolt rebuilds a
## body's whole compound on any change, so the body is what an edit pays for:
## build_tile merges boxes inside each region only (`box_regions`), and a tile
## rebuilt by an edit takes over the old tile's bodies of every region whose
## boxes did not change (adopt_from, take_adopted). One region (the default,
## BrickTerrain.set_collider_region) is one body, as it always was.
var _bodies: Array[RID] = []
## The first region's body (one region: the tile's body), for callers that
## knew one body a tile (planet passes, ground_tools_probe).
@warning_ignore("unused_private_class_variable")
var _body: RID:
	get:
		return _bodies[0] if not _bodies.is_empty() else RID()
## The tile this one replaces (an edit's rebuild): its unchanged regions'
## bodies are taken at the swap, not built again.
var _adopt_src: TerrainTile = null
## Regions planned to be taken from `_adopt_src` (region -> true).
var _adopt := {}
## Collider regions this call has built so far.
var _coll_r := 0
## Bodies built and taken, for the bench and gates.
static var bodies_built := 0
static var bodies_adopted := 0
static var boxes_added := 0

## THE BRICK OVERLAY (Docs/BrickOverlay.md): the bake's `overlay_bricks`
## (17 floats a brick, terrain frame; brick_terrain.cpp bricks_floats), for
## TerrainBricks. Every tile in the
## tree with a list is in `overlay_tiles`; `overlay_version` counts every
## change to what they show (a build, a tile in or out, shown or hidden), so
## TerrainBricks picks again only then.
var overlay := PackedFloat32Array()
static var overlay_tiles := {}
static var overlay_version := 0


## NOT physics-interpolated (Docs/MineWorld.md 20): a tile never moves between
## ticks, and its pooled stud MultiMeshes are refilled with another layout --
## interpolated, each stud was drawn for up to a tick halfway between its old
## buffer slot and its new one (the studs that flashed when a brick broke, a
## stray stud beside a block as it started to fall). Children inherit it.
func _init() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF


## Throw away every node and build again from the field.
##
## Cheap enough to do on a hit because `build_tile` is ~3 ms and the node
## churn is bounded by the collision merge (§10). A section that stayed
## materialised would be the right answer at city scale; at test-scene scale
## rebuilding is simpler and the cost is measured in the HUD.
func rebuild(material: Material) -> void:
	_free_body()
	_instances_done = false
	_collision_done = false
	_coll_i = 0
	_coll_r = 0
	recycle()
	for child in get_children():
		remove_child(child)
		child.queue_free()
	build(tx, tz, material)


static var _glass_mat: ShaderMaterial = null


## The blended material of a tile's glass faces (shaders/terrain_glass).
static func glass_material() -> ShaderMaterial:
	if _glass_mat == null:
		_glass_mat = ShaderMaterial.new()
		_glass_mat.shader = load("res://shaders/terrain_glass.gdshader")
	return _glass_mat


## The C++ half, with no scene tree involved — safe to run on a worker
## thread, because `build_tile` only READS the field and returns fresh
## arrays. Hand the result to `build()`.
static func bake(tile_x: int, tile_z: int) -> Dictionary:
	var d := BrickTerrain.build_tile(tile_x, tile_z)
	# Each surface's fingerprint, on the worker: a refresh whose surface is
	# the one drawn keeps it (prepare) -- no conversion on the main thread.
	for k in SURFACE_KEYS:
		var a: Array = d.get(k, [])
		if not a.is_empty():
			d[k + "_hash"] = _surface_hash(a)
	return d


## The bake's keys for each surface node.
## "under_mesh": the underground part (BrickTerrain.set_under_split,
## Docs/TerrainVisibility.md B1), SurfaceUnder: never casts a sun shadow.
const SURFACE_KEYS := {"mesh": "Surface", "under_mesh": "SurfaceUnder", "behind_mesh": "SurfaceBehind",
		"glass_mesh": "SurfaceGlass"}
## A refresh whose surface is the one drawn keeps the drawn mesh (Docs/MineWorld.md
## 25). `-- --no-surface-skip`: every refresh converts every surface again.
static var surface_skip := not ("--no-surface-skip" in OS.get_cmdline_user_args())
## Surfaces a refresh kept (for gates).
static var surfaces_kept := 0


## Mesh arrays' fingerprint: their contents' hash and their sizes.
static func _surface_hash(a: Array) -> String:
	var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var ix: PackedInt32Array = a[Mesh.ARRAY_INDEX] if a[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	return "%d/%d/%d" % [hash(a), v.size(), ix.size()]


## Build the surface only and leave the rest to `add_instances()` and
## `add_collision()`. Set by the streamer; direct callers get all of it.
var phases := false
var _data := {}
var _instances_done := false
var _collision_done := false
var _shadow_on := true
var _coll_i := 0


func build(tile_x: int, tile_z: int, material: Material,
		baked: Dictionary = {}) -> void:
	tx = tile_x
	tz = tile_z
	var tile := BrickTerrain.get_tile_studs()
	var stud := BrickWorld.get_stud_metres()
	position = Vector3(tx * tile * stud, 0.0, tz * tile * stud)

	var data: Dictionary = baked if not baked.is_empty() \
			else BrickTerrain.build_tile(tx, tz)
	if not phases:
		# Nobody streams a direct caller's tiles: it is near, all of it.
		_near = true
	piece_count = data["piece_count"]
	tri_count = data["triangle_count"]
	stud_count = data["stud_count"]
	scatter_count = data["scatter_count"]
	curve_cells = int(data.get("curve_cells", 0))
	build_ms = data["build_ms"]

	_material = material
	for k in SURFACE_KEYS:
		_drawn_hash[SURFACE_KEYS[k]] = str(data.get(k + "_hash", ""))
	_far_surface = _add_surface(data["mesh"], material, 0.0, 0.0)
	# On the GPU now; nothing reads the arrays again. Kept, they were the
	# biggest part of what every resident tile held on the CPU
	# (terrain_mem_probe, 2026-11-28).
	data.erase("mesh")
	# THE UNDERGROUND PART (Docs/TerrainVisibility.md B1): the cave faces
	# under the skin, their own node with their own box -- culled when out of
	# view, and never in the sun's shadow map (the sun cannot reach them;
	# whatever an entrance shades is the skin's).
	var under: Array = data.get("under_mesh", [])
	if not under.is_empty():
		var us := _add_surface(under, material, 0.0, 0.0)
		if us != null:
			us.name = "SurfaceUnder"
			us.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	data.erase("under_mesh")
	# The solid behind the overlay's bricks (BrickTerrain.set_behind_faces,
	# Docs/BrickOverlay.md 6b): its own node, drawn only near the eye (the
	# shader keeps it within the overlay's 12 m reach; past BEHIND_RANGE from
	# the tile the engine skips it whole), no shadow (it is inside the ground).
	# Baked only round the eye (BrickTerrain.set_behind_centre); the mine
	# world bakes a tile again as it comes near, and drops them as it leaves.
	behind_baked = bool(data.get("behind_baked", false))
	var behind: Array = data.get("behind_mesh", [])
	if not behind.is_empty():
		var bs := _add_surface(behind, material, 0.0, BEHIND_RANGE)
		if bs != null:
			bs.name = "SurfaceBehind"
			bs.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	data.erase("behind_mesh")   # on the GPU now: not kept twice
	# GLASS (Docs/TerrainBuildings.md 5b): its faces split out of the mesh,
	# drawn blended (the terrain shader is one opaque pass). No shadow: a
	# window lets the sun into the room behind it.
	var glass: Array = data.get("glass_mesh", [])
	if not glass.is_empty():
		var gs := _add_surface(glass, glass_material(), 0.0, 0.0)
		if gs != null:
			gs.name = "SurfaceGlass"
			gs.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	data.erase("glass_mesh")
	overlay = data.get("overlay_bricks", PackedFloat32Array())
	data.erase("overlay_bricks")   # kept once, as `overlay`
	overlay_version += 1
	_data = data
	if phases:
		return   # the streamer will ask for the rest, a frame at a time
	add_instances()
	add_collision()


## The instanced half: studs, tufts, pebbles. Three MultiMesh uploads.
##
## Separate from the surface because assembling a whole tile in one frame is
## a 54 ms hitch, and a hitch is what streaming exists to avoid. Split three
## ways it is three frames of a few milliseconds.
func add_instances() -> void:
	if _instances_done or _data.is_empty():
		return
	_instances_done = true
	# Bevelled studs on tiles round the camera, plain ones elsewhere; which is
	# shown is the streamer's call, by the tile's ring (set_near). NOT by a
	# visibility range: Godot fades a range per OBJECT, and the object here is
	# a whole 11 m tile -- standing in one, every stud on it was mid-fade,
	# dithered half see-through.
	# Only the set shown now; the other when the tile first switches
	# (_apply_near). A tile rebuilt by an edit is near the player, and its
	# far set was a second node add in the same frame -- the one that
	# sometimes took 12 ms (Docs/MineWorld.md 9).
	if _studs_shown:
		_add_studs(_near)
	_apply_near()
	if _scatter:
		_add_scatter()
	# Bricks poking out of curved ground (Terrain.md 18.7): further than the
	# scatter, because a brick is big enough to be missed when it goes.
	_add_instances("Bricks", PieceMeshes.chamfered_box(Vector3(
			BrickWorld.get_stud_metres(), BrickTerrain.get_brick_metres(),
			BrickWorld.get_stud_metres())), _data.get("bricks", PackedFloat32Array()),
			BRICK_RANGE)
	_data.erase("bricks")   # instanced once, never again


## The collider: 200-300 merged boxes through the physics server.
##
## The most expensive phase and the one nobody can see, so the streamer only
## asks for it on tiles close enough to stand on.
## Returns true when the collider is complete. `max_shapes` caps how many
## boxes go in on this call, because one tile's collider is 200-300 of them
## and doing them all at once measured an 18.9 ms spike — a budget checked
## between tiles cannot help with a single tile that big.
func add_collision(max_shapes := 0) -> bool:
	if _collision_done:
		return true
	if _data.is_empty():
		return true
	var boxes: PackedFloat32Array = _data["boxes"]
	@warning_ignore("integer_division")
	var n := boxes.size() / 6
	if n == 0:
		_collision_done = true
		return true
	var regs := _regions()
	var nr := regs.size() - 1
	if _bodies.size() != nr:
		_bodies.resize(nr)
	if _coll_r == 0:
		_plan_adopt(boxes, regs)
	# Each region's body joins the physics space only once every box is on
	# it. Added to a body already IN the space, Jolt rebuilds the whole
	# compound shape on each box: 670 boxes measured 24.9 ms a tile that way,
	# 0.77 ms added first and put in the space after -- 32x. A region's boxes
	# go in in one C++ call (BrickTerrain.add_boxes); `max_shapes` stops
	# between regions (at least one a call).
	var done := 0
	while _coll_r < nr:
		var a := regs[_coll_r]
		var b := regs[_coll_r + 1]
		if b <= a or _adopt.has(_coll_r):
			_coll_r += 1
			continue
		if max_shapes > 0 and done > 0 and done + (b - a) > max_shapes:
			return false
		_bodies[_coll_r] = _region_body(boxes, a, b)
		done += b - a
		_coll_r += 1
	_collision_done = true
	_build_ramps()
	return true


## Each region's first box, then the end (one region if the bake has none).
func _regions() -> PackedInt32Array:
	var regs: PackedInt32Array = _data.get("box_regions", PackedInt32Array())
	if regs.size() < 2:
		@warning_ignore("integer_division")
		regs = PackedInt32Array([0, (_data["boxes"] as PackedFloat32Array).size() / 6])
	return regs


## A static body with boxes [a, b), put in the space (unless `in_space` is
## false: an in-place refresh's body, put in at apply()).
func _region_body(boxes: PackedFloat32Array, a: int, b: int, in_space := true) -> RID:
	var body := PhysicsServer3D.body_create()
	set_notify_transform(true)
	PhysicsServer3D.body_set_mode(body, PhysicsServer3D.BODY_MODE_STATIC)
	PhysicsServer3D.body_set_collision_layer(body, Layers.WORLD)
	PhysicsServer3D.body_set_collision_mask(body, Layers.STRUCTURE_MASK)
	PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM, global_transform)
	BrickTerrain.add_boxes(body, boxes, a, b)
	if in_space:
		PhysicsServer3D.body_set_space(body, get_world_3d().space)
	bodies_built += 1
	boxes_added += b - a
	return body


## This tile replaces `old` (an edit's rebuild, not yet swapped in): the
## regions whose boxes are the same in both keep old's bodies (take_adopted at
## the swap). Call before add_collision.
func adopt_from(old: TerrainTile) -> void:
	_adopt_src = old


func _plan_adopt(boxes: PackedFloat32Array, regs: PackedInt32Array) -> void:
	_adopt.clear()
	var old := _adopt_src
	if old == null or not is_instance_valid(old) or not old._collision_done or old._data.is_empty():
		return
	if int(old._data.get("box_region_studs", 0)) != int(_data.get("box_region_studs", 0)):
		return
	var oregs := old._regions()
	if oregs.size() != regs.size():
		return
	var ob: PackedFloat32Array = old._data["boxes"]
	for r in regs.size() - 1:
		var a := regs[r]
		var b := regs[r + 1]
		var oa := oregs[r]
		var obb := oregs[r + 1]
		if b - a != obb - oa:
			continue
		if b == a:
			_adopt[r] = true
			continue
		if r >= old._bodies.size() or not old._bodies[r].is_valid():
			continue
		if boxes.slice(a * 6, b * 6) == ob.slice(oa * 6, obb * 6):
			_adopt[r] = true


## At the swap: take `old`'s bodies of the regions planned (adopt_from). A
## body old no longer has is built here instead.
func take_adopted(old: TerrainTile) -> void:
	if _adopt.is_empty():
		return
	var regs := _regions()
	var boxes: PackedFloat32Array = _data["boxes"]
	for r in _adopt:
		if regs[r + 1] <= regs[r]:
			continue
		if old != null and is_instance_valid(old) and r < old._bodies.size() and old._bodies[r].is_valid():
			_bodies[r] = old._bodies[r]
			old._bodies[r] = RID()
			bodies_adopted += 1
		else:
			_bodies[r] = _region_body(boxes, regs[r], regs[r + 1])
	_adopt.clear()
	_adopt_src = null


# ---------------------------------------------------------------------------
# IN-PLACE REFRESH (Docs/HandoffEditCells.md 5b)
#
# An edit's rebuild no longer makes a new tile node beside this one and swaps
# them. The landing hands the bake to THIS tile (prepare): its meshes are made
# then (not drawn yet), and the collider regions whose boxes changed get new
# bodies off the physics space over the next frames (prepare_collision, a few
# boxes a frame). At the swap -- the streamer's same batch, holds and drawn
# generation as before -- apply() puts it all on screen and in the space in
# one frame: each surface node takes its new mesh, the stud and scatter
# MultiMeshes are refilled where they are, the changed regions' bodies go in
# and the old ones out. No node is made or freed (unless a tile gains or loses
# glass or behind faces).

var _next := {}               ## the refresh waiting for apply()
var _next_meshes := {}        ## surface node name -> its new ArrayMesh, or null (none)
var _next_same := {}          ## surface node name -> true: the drawn mesh is the refresh's
## Surface node name -> the fingerprint of the mesh it draws (bake's "<key>_hash").
var _drawn_hash := {}
var _next_bodies: Array[RID] = []   ## changed regions' new bodies, off the space
var _next_keep := {}          ## region -> true: the body now there stays
var _next_r := 0
var _next_coll := false       ## prepare_collision done
var _next_had_coll := false   ## the tile had its collider when the refresh came
static var refreshed_in_place := 0


func _mesh_of(arrays: Array) -> ArrayMesh:
	if arrays.is_empty():
		return null
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, CUSTOM0_FLAGS)
	return mesh


## Take `data` (build_tile's) as this tile's next state; drawn at apply().
func prepare(data: Dictionary) -> void:
	discard_prepared()
	_next = data
	_next_meshes = {}
	for k in SURFACE_KEYS:
		var nm: String = SURFACE_KEYS[k]
		var h := str(data.get(k + "_hash", ""))
		# The same surface as the one drawn (a refresh for the faces behind the
		# overlay, which leaves the rest alone): kept, not converted again.
		if surface_skip and h != "" and str(_drawn_hash.get(nm, "")) == h \
				and get_node_or_null(NodePath(nm)) != null:
			_next_same[nm] = true
			surfaces_kept += 1
		else:
			_next_meshes[nm] = _mesh_of(data.get(k, []))
		data.erase(k)
	_next_r = 0
	_next_coll = false
	_next_had_coll = _collision_done


func has_prepared() -> bool:
	return not _next.is_empty()


## The prepared refresh's collider, `max_shapes` boxes a call (0: all): a body
## for each region whose boxes changed, off the space. True when done.
func prepare_collision(max_shapes := 0) -> bool:
	if _next_coll or _next.is_empty():
		return true
	if not _next_had_coll:
		_next_coll = true   # no collider yet: the streamer adds it later
		return true
	var boxes: PackedFloat32Array = _next.get("boxes", PackedFloat32Array())
	var regs := _regions_of(_next)
	var nr := regs.size() - 1
	if _next_r == 0:
		_next_bodies.clear()
		_next_bodies.resize(maxi(nr, 0))
		_plan_keep(boxes, regs)
	var done := 0
	while _next_r < nr:
		var a := regs[_next_r]
		var b := regs[_next_r + 1]
		if b <= a or _next_keep.has(_next_r):
			_next_r += 1
			continue
		if max_shapes > 0 and done > 0 and done + (b - a) > max_shapes:
			return false
		_next_bodies[_next_r] = _region_body(boxes, a, b, false)
		done += b - a
		_next_r += 1
	_next_coll = true
	return true


func _regions_of(d: Dictionary) -> PackedInt32Array:
	var regs: PackedInt32Array = d.get("box_regions", PackedInt32Array())
	if regs.size() < 2:
		@warning_ignore("integer_division")
		regs = PackedInt32Array([0, (d.get("boxes", PackedFloat32Array()) as PackedFloat32Array).size() / 6])
	return regs


## The regions whose boxes are the same now and next: their bodies stay.
func _plan_keep(boxes: PackedFloat32Array, regs: PackedInt32Array) -> void:
	_next_keep.clear()
	if not _collision_done or _data.is_empty():
		return
	if int(_data.get("box_region_studs", 0)) != int(_next.get("box_region_studs", 0)):
		return
	var oregs := _regions()
	if oregs.size() != regs.size():
		return
	var ob: PackedFloat32Array = _data["boxes"]
	for r in regs.size() - 1:
		var a := regs[r]
		var b := regs[r + 1]
		var oa := oregs[r]
		var obb := oregs[r + 1]
		if b - a != obb - oa:
			continue
		if b == a:
			_next_keep[r] = true
			continue
		if r >= _bodies.size() or not _bodies[r].is_valid():
			continue
		if boxes.slice(a * 6, b * 6) == ob.slice(oa * 6, obb * 6):
			_next_keep[r] = true


## Draw and collide the prepared refresh, now, in one frame.
## apply()'s parts, worst ms each (the mine --gate prints them).
static var apply_worst := {}


static func _apply_note(part: String, t0: int) -> int:
	var now := Time.get_ticks_usec()
	apply_worst[part] = maxf(float(apply_worst.get(part, 0.0)), float(now - t0) / 1000.0)
	return now


func apply() -> void:
	if _next.is_empty():
		return
	var tp := Time.get_ticks_usec()
	if not _next_coll:
		prepare_collision(0)
	tp = _apply_note("collider left", tp)
	var data := _next
	_next = {}
	# The collider: kept regions' bodies stay, changed ones go out and their
	# new bodies come in, the same frame.
	if _next_had_coll:
		var regs := _regions_of(data)
		var nr := maxi(regs.size() - 1, 0)
		var nb: Array[RID] = []
		nb.resize(nr)
		var space := get_world_3d().space
		for r in nr:
			if _next_keep.has(r) and r < _bodies.size() and _bodies[r].is_valid():
				nb[r] = _bodies[r]
				_bodies[r] = RID()
				bodies_adopted += 1
			elif r < _next_bodies.size() and _next_bodies[r].is_valid():
				nb[r] = _next_bodies[r]
				PhysicsServer3D.body_set_state(nb[r], PhysicsServer3D.BODY_STATE_TRANSFORM, global_transform)
				PhysicsServer3D.body_set_space(nb[r], space)
		for body in _bodies:
			if body.is_valid():
				PhysicsServer3D.free_rid(body)
		_bodies = nb
		_collision_done = true
		_ramps_due = true
	else:
		_free_body()
		_collision_done = false
		_coll_i = 0
	_next_bodies.clear()
	_next_keep.clear()
	tp = _apply_note("bodies", tp)
	# The surfaces: each node takes its new mesh.
	for k in SURFACE_KEYS:
		var nm: String = SURFACE_KEYS[k]
		if _next_same.has(nm):
			continue   # drawn already
		_drawn_hash[nm] = str(data.get(k + "_hash", ""))
		var mesh: ArrayMesh = _next_meshes.get(nm)
		var mi := get_node_or_null(NodePath(nm)) as MeshInstance3D
		if mesh == null:
			if mi != null:
				remove_child(mi)
				mi.queue_free()
				if mi == _far_surface:
					_far_surface = null
			continue
		if mi != null:
			mi.mesh = mesh
			continue
		var mat: Material = _material if nm != "SurfaceGlass" else glass_material()
		var made := MeshInstance3D.new()
		made.mesh = mesh
		made.material_override = mat
		if mat is ShaderMaterial and _sky_light_shader != null \
				and (mat as ShaderMaterial).shader == _sky_light_shader:
			made.layers = RenderLayers.BLOCK_LIT
		if nm == "SurfaceBehind":
			made.visibility_range_end = BEHIND_RANGE
			made.visibility_range_end_margin = RANGE_FADE
		made.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		if nm != "Surface" or not _shadow_on:
			made.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(made)
		made.name = nm
		if nm == "Surface":
			_far_surface = made
	_next_meshes.clear()
	_next_same.clear()
	tp = _apply_note("surfaces", tp)
	behind_baked = bool(data.get("behind_baked", false))
	piece_count = data["piece_count"]
	tri_count = data["triangle_count"]
	stud_count = data["stud_count"]
	scatter_count = data["scatter_count"]
	curve_cells = int(data.get("curve_cells", 0))
	build_ms = data["build_ms"]
	overlay = data.get("overlay_bricks", PackedFloat32Array())
	data.erase("overlay_bricks")
	overlay_version += 1
	_data = data
	# The instances: each MultiMesh refilled where it is.
	if _instances_done:
		_refill_instances()
	tp = _apply_note("instances", tp)
	if _ramps_due:
		_ramps_due = false
		_build_ramps()
	tp = _apply_note("ramps", tp)
	refreshed_in_place += 1


func _refill_instances() -> void:
	var sky := int(_data.get("stud_stride", FLOATS_PER_INSTANCE)) == FLOATS_PER_SKY_STUD
	var have := {}
	for pair in _mms:
		var kind: String = pair[0]
		var mm: MultiMesh = pair[1]
		var buf := PackedFloat32Array()
		var stride := FLOATS_PER_INSTANCE
		if kind.begins_with("Studs"):
			if kind.begins_with("StudsSky") != sky:
				continue   # the stud kind changed (sky light switched): left as is
			buf = _data.get("studs", PackedFloat32Array())
			stride = FLOATS_PER_SKY_STUD if sky else FLOATS_PER_INSTANCE
		elif kind == "Tufts" or kind == "Pebbles":
			buf = _data.get(kind.to_lower(), PackedFloat32Array())
		elif LAYERS.has(kind):
			buf = _detail_buffer(kind)
			stride = _detail_stride()
		elif kind == "Bricks":
			buf = _data.get("bricks", PackedFloat32Array())
		@warning_ignore("integer_division")
		var count := buf.size() / stride
		mm.instance_count = count
		if count > 0:
			mm.set_buffer(buf)
		# No MultiMeshCopies.drop here: turning a MultiMesh's interpolation on
		# and off stalls the renderer, 15-57 ms an edit's swap (mine --gate,
		# 2026-12-01: swap step 22-25 ms with it, 0.8-0.9 without). Its copies
		# come back on the tiles an edit refills only; a tile's first fill
		# (_add_instances) still drops them.
		have[kind] = true
	# Kinds it had none of before.
	if _studs_shown:
		_add_studs(_near)
	if _scatter:
		for kind in LAYERS:
			if not have.has(kind) and not DETAIL_GUESTS.has(kind):
				_want_details()
				break
		if not have.has("Tufts"):
			_add_instances("Tufts", PieceMeshes.tuft(), _data.get("tufts", PackedFloat32Array()),
					SCATTER_RANGE, tuft_material())
		if not have.has("Pebbles"):
			_add_instances("Pebbles", PieceMeshes.pebble(), _data.get("pebbles", PackedFloat32Array()),
					SCATTER_RANGE)
	if not have.has("Bricks"):
		_add_instances("Bricks", PieceMeshes.chamfered_box(Vector3(
				BrickWorld.get_stud_metres(), BrickTerrain.get_brick_metres(),
				BrickWorld.get_stud_metres())), _data.get("bricks", PackedFloat32Array()), BRICK_RANGE)
	_data.erase("bricks")


## LIGHT-ONLY REWRITES (Docs/HandoffEditCells.md 5c). The surfaces' node
## names and relight_tile's keys for them.
const LIGHT_SURFACES := [["Surface", "mesh"], ["SurfaceGlass", "glass"], ["SurfaceBehind", "behind"],
		["SurfaceUnder", "under"]]
## Light-only rewrites this tile has taken (all tiles), for the bench.
static var relit_in_place := 0


## The attribute stream's layout of this tile's surfaces, as relight_tile
## takes it: stride, then the offsets of COLOR, TEX_UV, TEX_UV2, CUSTOM0 (-1:
## not in the format). From the surface's format (format functions, no read-
## back). Empty: no surface.
func light_layout() -> PackedInt32Array:
	for pair in LIGHT_SURFACES:
		var mi := get_node_or_null(NodePath(pair[0])) as MeshInstance3D
		if mi != null and mi.mesh is ArrayMesh and (mi.mesh as ArrayMesh).get_surface_count() > 0:
			var am := mi.mesh as ArrayMesh
			return layout_of(am.surface_get_format(0), am.surface_get_array_len(0))
	return PackedInt32Array()


static func layout_of(fmt: int, n: int) -> PackedInt32Array:
	var out := PackedInt32Array([RenderingServer.mesh_surface_get_format_attribute_stride(fmt, n)])
	for pair in [[Mesh.ARRAY_COLOR, Mesh.ARRAY_FORMAT_COLOR], [Mesh.ARRAY_TEX_UV, Mesh.ARRAY_FORMAT_TEX_UV],
			[Mesh.ARRAY_TEX_UV2, Mesh.ARRAY_FORMAT_TEX_UV2], [Mesh.ARRAY_CUSTOM0, Mesh.ARRAY_FORMAT_CUSTOM0]]:
		out.append(RenderingServer.mesh_surface_get_format_offset(fmt, n, pair[0]) if fmt & int(pair[1]) else -1)
	return out


## Is relight_tile's `d` for the geometry drawn here? "" when it is, else why
## not (the streamer refreshes the tile whole then).
func light_fits(d: Dictionary) -> String:
	if not _next.is_empty():
		return "prepared"
	if _data.is_empty() or int(_data.get("geo_hash", 0)) == 0:
		return "no hash"
	if int(d.get("geo_hash_was", d.get("geo_hash", 0))) != int(_data.get("geo_hash", 0)):
		return "geometry"
	if not d.has("attr_mesh"):
		return "baked"
	# Baked first (relight_tile found a region's reads changed): its
	# colliders too must be the ones drawn.
	if d.has("full") and (d.full as Dictionary).get("boxes", PackedFloat32Array()) \
			!= _data.get("boxes", PackedFloat32Array()):
		return "colliders"
	for pair in LIGHT_SURFACES:
		var mi := get_node_or_null(NodePath(pair[0])) as MeshInstance3D
		var have := 0
		if mi != null and not mi.is_queued_for_deletion() and mi.mesh is ArrayMesh \
				and (mi.mesh as ArrayMesh).get_surface_count() > 0:
			have = (mi.mesh as ArrayMesh).surface_get_array_len(0)
		# A deep section's rewrite has no underground part (none: 0).
		if have != int(d.get("verts_" + pair[1], 0 if pair[1] == "under" else -1)):
			return "vertices"
	for kind in LAYERS:
		var key: String = LAYERS[kind][0]
		if (d.get(key, PackedFloat32Array()) as PackedFloat32Array).size() \
				!= (_data.get(key, PackedFloat32Array()) as PackedFloat32Array).size():
			return "detail"
	if int(d.get("stud_stride", 0)) != int(_data.get("stud_stride", 0)) \
			or (d.get("studs", PackedFloat32Array()) as PackedFloat32Array).size() \
			!= (_data.get("studs", PackedFloat32Array()) as PackedFloat32Array).size():
		return "studs"
	return ""


## Take relight_tile's `d` as this tile's light, now: each surface's attribute
## stream (CUSTOM0's light with it) written over in place, the studs' buffer,
## the overlay's bricks. "" when done, else why not (nothing changed then).
func apply_light(d: Dictionary) -> String:
	var why := light_fits(d)
	if not why.is_empty():
		return why
	for pair in LIGHT_SURFACES:
		var bytes: PackedByteArray = d.get("attr_" + pair[1], PackedByteArray())
		if bytes.is_empty():
			continue
		var mi := get_node(NodePath(pair[0])) as MeshInstance3D
		RenderingServer.mesh_surface_update_attribute_region(mi.mesh.get_rid(), 0, 0, bytes)
		# Its light is not the bake's any more: the next refresh converts it.
		_drawn_hash.erase(pair[0])
	var studs: PackedFloat32Array = d.get("studs", PackedFloat32Array())
	_data["studs"] = studs
	for kind in LAYERS:
		_data[LAYERS[kind][0]] = d.get(LAYERS[kind][0], PackedFloat32Array())
	for pair in _mms:
		var kind: String = pair[0]
		var buf := PackedFloat32Array()
		if kind.begins_with("StudsSky"):
			buf = studs
		elif LAYERS.has(kind):
			buf = _detail_buffer(kind)
		else:
			continue
		if not buf.is_empty():
			(pair[1] as MultiMesh).set_buffer(buf)
	for k in ["sky_dark", "sky_kept", "light_lo", "light_hi", "geo_hash"]:
		if d.has(k):
			_data[k] = d[k]
	overlay = d.get("overlay_bricks", PackedFloat32Array())
	overlay_version += 1
	relit_in_place += 1
	return ""


## A prepared refresh thrown away (a newer one, or the tile leaving): its
## bodies were never in the space.
func discard_prepared() -> void:
	for body in _next_bodies:
		if body.is_valid():
			PhysicsServer3D.free_rid(body)
	_next_bodies.clear()
	_next_keep.clear()
	_next = {}
	_next_meshes.clear()
	_next_same.clear()
	_next_coll = false


## Whether this tile's ground casts into the sun's shadow map.
##
## Measured at a 145 m detail radius: the shadow pass was 290k triangles and
## 167 draw calls of the 429 drawn, and turning it off took the frame from
## 9.1 ms to 2.6. A brick terrace a hundred metres away casts almost nothing
## anyone can see on ground this gentle, so distance decides it.
func set_casts_shadow(on: bool) -> void:
	if on == _shadow_on:
		return
	_shadow_on = on
	var mode := GeometryInstance3D.SHADOW_CASTING_SETTING_ON if on 			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for child in get_children():
		# Glass lets the sun in; the underground part is out of its reach.
		if child is MeshInstance3D and child.name != &"SurfaceGlass" and child.name != &"SurfaceUnder":
			(child as MeshInstance3D).cast_shadow = mode


## Whether this tile casts into the sun's shadow map (set_casts_shadow): a
## tile rebuilt by an edit takes the one it replaces.
func casts_shadow() -> bool:
	return _shadow_on


func has_collision() -> bool:
	return _collision_done


## The detailed version of this tile -- bevelled studs -- or the plain one.
## Set by the streamer from the tile's ring round the camera; a whole-tile
## switch a tile or more away, where a 13 mm bevel is a
## pixel or two, so it does not read as a pop.
## Grass and pebbles: drawn only within SCATTER_RANGE (+ RANGE_FADE) of the
## tile's centre, so a tile further out than that never shows them. The
## streamer says which tiles are close enough (scatter_radius); the others
## make no nodes for them -- the mine world's outer ring was ~40% of its
## tiles, every one uploading scatter nobody could see (2026-11-28).
var _scatter := true


func set_scatter(on: bool) -> void:
	if on == _scatter:
		return
	_scatter = on
	if on and _instances_done:
		_add_scatter()
	if not on:
		# Handed to the pool, not hidden: a hidden node still holds its 16
		# slots of the shader-instance buffer (InstanceCensus), and the cave
		# tier's sections out of reach filled it (2026-12-03).
		_shed(func(kind: String) -> bool:
				return kind == "Tufts" or kind == "Pebbles" or LAYERS.has(kind))


## A detail node's instances: its kind's array, then its guests'
## (DETAIL_GUESTS) in order.
func _detail_buffer(kind: String) -> PackedFloat32Array:
	var buf: PackedFloat32Array = _data.get(LAYERS[kind][0], PackedFloat32Array())
	for g in DETAIL_GUESTS:
		if DETAIL_GUESTS[g] == kind:
			var more: PackedFloat32Array = _data.get(DETAIL_KINDS[g][0], PackedFloat32Array())
			if not more.is_empty():
				buf = buf + more
	return buf


## QUEUED DETAIL (Docs/TerrainRegions.md 14.12). Making a tile's detail nodes
## was done where it was asked for: in add_instances (inside the streamer's
## budget), and on a ring change for a whole row of tiles in one frame. With
## `detail_queue_on` (the mine world) a tile only asks (_want_details) and
## drain_details makes them, nearest tile first, a budget a frame -- and not
## at all while the camera is fast (the caller does not drain then), as a
## piece 20 m off at 50 m/s is gone before it is seen.
static var detail_queue_on := false
## Detail nodes made (not refilled) since the gate zeroed it.
static var details_made := 0
static var _detail_queue: Array = []
var _detail_due := false
## The detail layer on this tile: the streamer's call, by its ring
## (TerrainStreamer.detail_radius, Ground detail's reach).
var _detail := true


func _want_details() -> void:
	if not detail_queue_on:
		_make_details()
		return
	if _detail_due:
		return
	_detail_due = true
	_detail_queue.append(self)


func _make_details() -> void:
	if not (_scatter and _detail and _instances_done) or _data.is_empty() or detail_scale <= 0.0:
		return
	for kind in LAYERS:
		_add_detail(kind)


## Tiles waiting for their detail nodes (the gate prints it).
static func details_waiting() -> int:
	return _detail_queue.size()


## Drops waiting entries that no longer want detail (tiles freed, rebuilt or
## out of the ring): while the camera is fast nothing drains, and a long
## flight would otherwise keep every tile it passed.
static func prune_details() -> void:
	var kept: Array = []
	for t in _detail_queue:
		if is_instance_valid(t) and (t as TerrainTile)._detail_due and (t as TerrainTile)._detail \
				and (t as TerrainTile).is_inside_tree():
			kept.append(t)
		elif is_instance_valid(t):
			(t as TerrainTile)._detail_due = false
	_detail_queue = kept


## Makes waiting tiles' detail nodes, nearest `eye` first, until `budget_us`
## is spent (one tile at least). Returns how many tiles.
static func drain_details(eye: Vector3, budget_us: int) -> int:
	var t0 := Time.get_ticks_usec()
	var n := 0
	while not _detail_queue.is_empty():
		var best := -1
		var best_d := INF
		var i := 0
		while i < _detail_queue.size():
			var t = _detail_queue[i]
			if not is_instance_valid(t) or not (t as TerrainTile)._detail_due \
					or not (t as TerrainTile).is_inside_tree():
				if is_instance_valid(t):
					(t as TerrainTile)._detail_due = false
				_detail_queue.remove_at(i)
				continue
			var d := eye.distance_squared_to((t as TerrainTile).global_position)
			if d < best_d:
				best_d = d
				best = i
			i += 1
		if best < 0:
			break
		var tile: TerrainTile = _detail_queue[best]
		_detail_queue.remove_at(best)
		tile._detail_due = false
		tile._make_details()
		n += 1
		if Time.get_ticks_usec() - t0 >= budget_us:
			break
	return n


func set_detail(on: bool) -> void:
	if on == _detail:
		return
	_detail = on
	if on and _scatter and _instances_done:
		_want_details()
	if not on:
		_shed(func(kind: String) -> bool: return LAYERS.has(kind))


## THE GROUND'S DETAIL LAYER (Docs/TerrainRegions.md 14): pieces the ground's
## shape places (BrickTerrain.set_edge_slopes), each kind its own instanced
## layer, drawn and faded like the scatter: node name -> [build_tile's data
## key, mesh, range in metres at High]. Past its range the ground is the
## plain ground it always was (every piece stands in front of a face, never
## in place of one).
const DETAIL_KINDS := {
	"Slopes": ["slopes", "slope1", 30.0],
	"SlopesLong": ["slopes_long", "slope2", 30.0],
	"SlopesCurved": ["slopes_curved", "curved", 30.0],
	"SlopeCornersIn": ["slope_corners_in", "corner_in", 30.0],
	"SlopeCornersOut": ["slope_corners_out", "corner_out", 30.0],
	"DetailTiles": ["detail_tiles", "tile", STUD_RANGE],
	"Spikes": ["spikes", "spike", 30.0],
	"SlopesTall2": ["slopes_tall2", "tall2", 30.0],
	"SlopesTall3": ["slopes_tall3", "tall3", 30.0],
	"SideStuds": ["side_studs", "side_stud", STUD_RANGE],
	"ShoreTiles": ["shore_tiles", "tile", 30.0],
	"ShorePlates": ["shore_plates", "shore_plate", 30.0],
	"RoundPlates": ["round_plates", "round_plate", STUD_RANGE],
	"Brackets": ["brackets", "bracket", 30.0],
	"SlopeCornersInvIn": ["slope_corners_inv_in", "corner_in", 30.0],
	"SlopeCornersInvOut": ["slope_corners_inv_out", "corner_out", 30.0],
}
## THE RAMP TEST'S LAYERS (Docs/TerrainRegions.md 14.13; BrickTerrain.
## set_ramps, the mine world's `-- --ramps`): ramps as long as the ground in
## front of their step, and their outside corners; the mesh id is ramp or
## rampout _ studs deep _ courses tall. Drawn only, and apart from
## DETAIL_KINDS on purpose: no hits, breaking, items or collision. Drawn
## further than the slopes (at Medium 42 m: every near tile), as a hillside
## that turns to steps half way up is not one.
const RAMP_LAYERS := {
	"Ramps11": ["ramp_1_1", "ramp_1_1", 60.0], "Ramps21": ["ramp_2_1", "ramp_2_1", 60.0],
	"Ramps31": ["ramp_3_1", "ramp_3_1", 60.0], "Ramps41": ["ramp_4_1", "ramp_4_1", 60.0],
	"Ramps12": ["ramp_1_2", "ramp_1_2", 60.0], "Ramps22": ["ramp_2_2", "ramp_2_2", 60.0],
	"Ramps13": ["ramp_1_3", "ramp_1_3", 60.0],
	"RampsOut11": ["ramp_out_1_1", "rampout_1_1", 60.0], "RampsOut21": ["ramp_out_2_1", "rampout_2_1", 60.0],
	"RampsOut31": ["ramp_out_3_1", "rampout_3_1", 60.0], "RampsOut41": ["ramp_out_4_1", "rampout_4_1", 60.0],
	"RampsOut12": ["ramp_out_1_2", "rampout_1_2", 60.0], "RampsOut22": ["ramp_out_2_2", "rampout_2_2", 60.0],
	"RampsOut13": ["ramp_out_1_3", "rampout_1_3", 60.0],
}
## Everything drawn as a detail layer: the kinds, then the ramp test's.
static var LAYERS: Dictionary = DETAIL_KINDS.merged(RAMP_LAYERS)
## Kinds drawn in another kind's node (same mesh, same range): one MultiMesh
## the fewer a tile, for the cave corners (Docs/TerrainRegions.md 14.12).
## Their arrays, hits, breaking and save keys stay their own; only the node is
## shared -- the host's buffer, then the guest's (_detail_buffer).
const DETAIL_GUESTS := {
	"SlopeCornersInvIn": "SlopeCornersIn",
	"SlopeCornersInvOut": "SlopeCornersOut",
}
## World view's Ground detail (0 High, 1 Medium, 2 Low, 3 Off): each kind's
## range times this (0: none drawn, no nodes made).
const DETAIL_SCALES := [1.0, 0.7, 0.4, 0.0]
static var detail_scale := 0.7
static var _detail_sky_material: ShaderMaterial = null


static func detail_mesh(id: String) -> Mesh:
	if id.begins_with("ramp"):
		var n := id.split("_")
		return PieceMeshes.slope(int(n[1]), int(n[2])) if n[0] == "ramp" \
				else PieceMeshes.slope_corner(false, int(n[1]), int(n[2]))
	match id:
		"slope1":
			return PieceMeshes.slope(1)
		"slope2":
			return PieceMeshes.slope(2)
		"curved":
			return PieceMeshes.slope_curved()
		"corner_in":
			return PieceMeshes.slope_corner(true)
		"corner_out":
			return PieceMeshes.slope_corner(false)
		"tile":
			return PieceMeshes.detail_tile()
		"tall2":
			return PieceMeshes.slope(2, 2)
		"tall3":
			return PieceMeshes.slope(1, 3)
		"side_stud":
			return PieceMeshes.stud()
		"shore_plate":
			return PieceMeshes.shore_plate()
		"round_plate":
			return PieceMeshes.detail_round_plate()
		"bracket":
			return PieceMeshes.bracket()
	return PieceMeshes.spike()


## The detail pieces' floats each: 20 with their light (the sky light on),
## as the studs.
func _detail_stride() -> int:
	return FLOATS_PER_SKY_STUD if int(_data.get("stud_stride", FLOATS_PER_INSTANCE)) \
			== FLOATS_PER_SKY_STUD else FLOATS_PER_INSTANCE


## The pieces' plastic: the instance material, or with their light (a slope
## in a cave as dark as the cave) the same with `#define INSTANCE_SKY`.
static func detail_material(sky: bool) -> ShaderMaterial:
	if not sky:
		return instance_material()
	if _detail_sky_material == null:
		_detail_sky_material = ShaderMaterial.new()
		_detail_sky_material.shader = instance_sky_shader()
		WeatherFx.register(_detail_sky_material)
	return _detail_sky_material


func _add_detail(kind: String) -> void:
	if detail_scale <= 0.0 or not _detail or DETAIL_GUESTS.has(kind) or has_node(NodePath(kind)):
		return
	var k: Array = LAYERS[kind]
	var stride := _detail_stride()
	var buf := _detail_buffer(kind)
	if buf.is_empty():
		return
	_add_instances(kind, detail_mesh(k[1]), buf,
			float(k[2]) * detail_scale, detail_material(stride == FLOATS_PER_SKY_STUD), 0.0,
			RANGE_FADE, stride)
	details_made += 1


## Ground detail changed (World view): each kind's range, made if it was
## Off, hidden if it is now.
func apply_detail_scale() -> void:
	var missing := false
	for kind in LAYERS:
		if DETAIL_GUESTS.has(kind):
			continue
		var mi := get_node_or_null(NodePath(kind)) as MultiMeshInstance3D
		if mi == null:
			missing = true
			continue
		mi.visible = _scatter and _detail and detail_scale > 0.0
		if detail_scale > 0.0:
			mi.visibility_range_end = float(LAYERS[kind][2]) * detail_scale
	if missing:
		_want_details()


## BREAKING AND COLLISION (Docs/TerrainRegions.md 14.4). The kinds a player
## walks up: their wedges are on the tile's collider (near players only:
## built with it). A steep 1-stud piece has none; the step under it is.
const RAMP_KINDS := {"SlopesLong": [2, 1], "SlopesCurved": [2, 1], "SlopesTall2": [2, 2]}
static var _ramp_shapes := {}   ## [depth, courses] -> convex shape RID
var _ramp_body := RID()
## Off: no ramp bodies (an A/B; the mine world's -- --no-ramps).
static var ramps_enabled := true
## The worst ramp build, ms (a swap's share of it; the mine gate prints it).
static var ramps_worst_ms := 0.0
var _ramps_due := false   ## an in-place refresh's collider is in: ramps again at the end of apply()


## A piece's name, as BrickTerrain.detail_key: kind index (DETAIL_KINDS
## order = the C++ DetailKind), world origin in studs, Y and Z.
func _detail_key(kind: String, b: PackedFloat32Array, i: int) -> int:
	var stud := BrickWorld.get_stud_metres()
	var ts := float(BrickTerrain.get_tile_studs())
	var o := Vector3(b[i + 3] + tx * ts * stud, b[i + 7], b[i + 11] + tz * ts * stud)
	return BrickTerrain.detail_key(DETAIL_KINDS.keys().find(kind), o,
			Vector3(b[i + 1], b[i + 5], b[i + 9]), Vector3(b[i + 2], b[i + 6], b[i + 10]))


static func _instance_xf(b: PackedFloat32Array, i: int) -> Transform3D:
	return Transform3D(Basis(Vector3(b[i], b[i + 4], b[i + 8]), Vector3(b[i + 1], b[i + 5], b[i + 9]),
			Vector3(b[i + 2], b[i + 6], b[i + 10])), Vector3(b[i + 3], b[i + 7], b[i + 11]))


## The detail piece a segment (tile-local) meets first: {kind, index, at
## (tile-local), d}, or {} -- from the tile's own arrays (no renderer read).
func detail_hit(from: Vector3, to: Vector3) -> Dictionary:
	var best := {}
	var best_d := INF
	var stride := _detail_stride()
	var seg := to - from
	var seg_len := seg.length()
	if seg_len < 1e-5:
		return best
	var dirn := seg / seg_len
	for kind in DETAIL_KINDS:
		var buf: PackedFloat32Array = _data.get(DETAIL_KINDS[kind][0], PackedFloat32Array())
		if buf.is_empty():
			continue
		var box := detail_mesh(DETAIL_KINDS[kind][1]).get_aabb().grow(0.02)
		for i in range(0, buf.size(), stride):
			var o := Vector3(buf[i + 3], buf[i + 7], buf[i + 11])
			# Far from the segment: not this one (a piece is under 1.3 m).
			var along := clampf((o - from).dot(dirn), 0.0, seg_len)
			if (from + dirn * along).distance_squared_to(o) > 2.0:
				continue
			var xf := _instance_xf(buf, i)
			if xf.basis.determinant() == 0.0:
				continue   # broken (scaled to nothing)
			var inv := xf.affine_inverse()
			var hit = box.intersects_segment(inv * from, inv * to)
			if hit == null:
				continue
			var at: Vector3 = xf * (hit as Vector3)
			var d := from.distance_to(at)
			if d < best_d:
				best_d = d
				@warning_ignore("integer_division")
				best = {"kind": kind, "index": i / stride, "at": at, "d": d}
	return best


## What breaking a piece gives (Docs/TerrainRegions.md 14.6): the piece item
## of its kind (a shore's wet tile is a tile).
const DETAIL_ITEMS := {
	"Slopes": &"piece_slope", "SlopesLong": &"piece_slope_long", "SlopesCurved": &"piece_slope_curved",
	"SlopeCornersIn": &"piece_corner_in", "SlopeCornersOut": &"piece_corner_out", "DetailTiles": &"piece_tile",
	"Spikes": &"piece_spike", "SlopesTall2": &"piece_slope_tall2", "SlopesTall3": &"piece_slope_tall3",
	"SideStuds": &"piece_side_stud", "ShoreTiles": &"piece_tile", "ShorePlates": &"piece_shore_plate",
	"RoundPlates": &"piece_round_plate", "Brackets": &"piece_bracket",
	"SlopeCornersInvIn": &"piece_corner_inv_in", "SlopeCornersInvOut": &"piece_corner_inv_out",
}
## The pieces broken since the caller last took them (break_detail appends,
## the mine world drains): {kind, xf (global), colour, placed}.
static var broken_out: Array = []


## Breaks one piece (detail_hit's): gone from the screen now (its instance
## scaled to nothing, here and in the kept array), from every bake after
## (BrickTerrain.remove_detail) and from the ramps' collider.
func break_detail(kind: String, index: int) -> bool:
	var stride := _detail_stride()
	var key: String = DETAIL_KINDS[kind][0]
	var buf: PackedFloat32Array = _data.get(key, PackedFloat32Array())
	var i := index * stride
	if i + stride > buf.size():
		return false
	var how := int(BrickTerrain.remove_detail(_detail_key(kind, buf, i), tx, tz))
	if how == 0:
		return false
	if is_inside_tree():
		broken_out.append({"kind": kind, "xf": global_transform * _instance_xf(buf, i),
				"colour": Color(buf[i + 12], buf[i + 13], buf[i + 14]), "placed": how == 2})
	for k in [0, 1, 2, 4, 5, 6, 8, 9, 10]:
		buf[i + k] = 0.0
	_data[key] = buf
	var node_kind: String = DETAIL_GUESTS.get(kind, kind)
	var at := index
	if node_kind != kind:
		@warning_ignore("integer_division")
		at += (_data.get(DETAIL_KINDS[node_kind][0], PackedFloat32Array()) as PackedFloat32Array).size() / stride
	var mi := get_node_or_null(NodePath(node_kind)) as MultiMeshInstance3D
	if mi != null and mi.multimesh != null and at < mi.multimesh.instance_count:
		mi.multimesh.set_instance_transform(at, _instance_xf(buf, i))
	if RAMP_KINDS.has(kind) and _ramp_body.is_valid():
		_build_ramps()
	return true


## Is a piece's origin within `r` of `at` (tile-local)? A placed piece is
## refused where one stands already.
func detail_near(at: Vector3, r: float) -> bool:
	var stride := _detail_stride()
	var r2 := r * r
	for kind in DETAIL_KINDS:
		var buf: PackedFloat32Array = _data.get(DETAIL_KINDS[kind][0], PackedFloat32Array())
		for i in range(0, buf.size(), stride):
			if Vector3(buf[i + 3], buf[i + 7], buf[i + 11]).distance_squared_to(at) <= r2 \
					and _instance_xf(buf, i).basis.determinant() != 0.0:
				return true
	return false


## A blast: every piece whose origin is within `radius` of `at` (tile-local)
## broken. Returns how many.
func break_details_in(at: Vector3, radius: float) -> int:
	var n := 0
	var stride := _detail_stride()
	var r2 := radius * radius
	for kind in DETAIL_KINDS:
		var buf: PackedFloat32Array = _data.get(DETAIL_KINDS[kind][0], PackedFloat32Array())
		for i in range(0, buf.size(), stride):
			var o := Vector3(buf[i + 3], buf[i + 7], buf[i + 11])
			if o.distance_squared_to(at) <= r2 and _instance_xf(buf, i).basis.determinant() != 0.0:
				@warning_ignore("integer_division")
				if break_detail(kind, i / stride):
					n += 1
				buf = _data.get(DETAIL_KINDS[kind][0], PackedFloat32Array())
	return n


static func _ramp_shape(depth: int, courses: int) -> RID:
	var k := Vector2i(depth, courses)
	if _ramp_shapes.has(k):
		return _ramp_shapes[k]
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var w := stud * 0.5
	var h := plate * 3.0 * courses
	var lip := plate * 0.35
	var d := stud * depth
	var pts := PackedVector3Array([Vector3(-w, 0, 0), Vector3(w, 0, 0), Vector3(-w, h, 0), Vector3(w, h, 0),
			Vector3(-w, 0, d), Vector3(w, 0, d), Vector3(-w, lip, d), Vector3(w, lip, d)])
	var rid := PhysicsServer3D.convex_polygon_shape_create()
	PhysicsServer3D.shape_set_data(rid, pts)
	_ramp_shapes[k] = rid
	return rid


## The walkable pieces' wedges as one static body (with the tile's collider).
func _build_ramps() -> void:
	_free_ramps()
	if _data.is_empty() or not is_inside_tree() or not ramps_enabled:
		return
	var t0 := Time.get_ticks_usec()
	var stride := _detail_stride()
	var body := RID()
	for kind in RAMP_KINDS:
		var buf: PackedFloat32Array = _data.get(DETAIL_KINDS[kind][0], PackedFloat32Array())
		var dc: Array = RAMP_KINDS[kind]
		for i in range(0, buf.size(), stride):
			var xf := _instance_xf(buf, i)
			if xf.basis.determinant() == 0.0:
				continue
			if not body.is_valid():
				body = PhysicsServer3D.body_create()
				PhysicsServer3D.body_set_mode(body, PhysicsServer3D.BODY_MODE_STATIC)
				PhysicsServer3D.body_set_collision_layer(body, Layers.WORLD)
				PhysicsServer3D.body_set_collision_mask(body, Layers.STRUCTURE_MASK)
			PhysicsServer3D.body_add_shape(body, _ramp_shape(int(dc[0]), int(dc[1])), xf)
	if body.is_valid():
		PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM, global_transform)
		PhysicsServer3D.body_set_space(body, get_world_3d().space)
		_ramp_body = body
	ramps_worst_ms = maxf(ramps_worst_ms, (Time.get_ticks_usec() - t0) / 1000.0)


func _free_ramps() -> void:
	if _ramp_body.is_valid():
		PhysicsServer3D.free_rid(_ramp_body)
	_ramp_body = RID()


func _add_scatter() -> void:
	if _data.is_empty():
		return
	_want_details()
	if has_node(^"Tufts"):
		return
	_add_instances("Tufts", PieceMeshes.tuft(), _data["tufts"], SCATTER_RANGE,
			tuft_material())
	_add_instances("Pebbles", PieceMeshes.pebble(), _data["pebbles"], SCATTER_RANGE)


func set_near(on: bool) -> void:
	if on == _near:
		return
	_near = on
	_apply_near()


## The near (bevelled) or far (plain) stud set, if it is not there yet.
## Studs that carry their light (stud_stride 20) are kinds of their own.
func _add_studs(near: bool) -> void:
	var sky := int(_data.get("stud_stride", FLOATS_PER_INSTANCE)) == FLOATS_PER_SKY_STUD
	var node_name := ("StudsSky" if near else "StudsSkyFar") if sky else ("Studs" if near else "StudsFar")
	if has_node(NodePath(node_name)):
		return
	_add_instances(node_name, PieceMeshes.stud() if near else PieceMeshes.stud_plain(),
			_data["studs"], STUD_RANGE, sky_stud_material() if sky else stud_material(),
			0.0, RANGE_FADE, FLOATS_PER_SKY_STUD if sky else FLOATS_PER_INSTANCE)


func _apply_near() -> void:
	if _instances_done and _studs_shown and not _data.is_empty():
		_add_studs(_near)
	for c in get_children():
		if c is MultiMeshInstance3D:
			if c.name == "Studs" or c.name == "StudsSky":
				(c as Node3D).visible = _near and _studs_shown
			elif c.name == "StudsFar" or c.name == "StudsSkyFar":
				(c as Node3D).visible = not _near and _studs_shown


## F4 in the heightfield scene: instances on or off, the near/far choice kept.
func set_studs_shown(on: bool) -> void:
	_studs_shown = on
	_apply_near()


## Studs made only while the tile is within their draw range (the cave tier's
## sections, TerrainDeep._apply_reach): out of it, its stud nodes go back to
## the pool, so they hold no shader-instance slots.
func set_studs_in_reach(on: bool) -> void:
	if on == _studs_shown:
		return
	_studs_shown = on
	if on:
		_apply_near()
	else:
		_shed(func(kind: String) -> bool: return kind.begins_with("Studs"))


## This tile's instance nodes of the kinds `which` says, handed to the pool
## now (as `recycle` does them all); made again from it when wanted.
func _shed(which: Callable) -> void:
	var kept: Array = []
	for pair in _mms:
		var mi = pair[2] if (pair as Array).size() > 2 else null
		if not which.call(String(pair[0])) or mi == null or not is_instance_valid(mi) \
				or (mi as Node).get_parent() != self:
			kept.append(pair)
			continue
		remove_child(mi)
		if not _mmi_pool.has(pair[0]):
			_mmi_pool[pair[0]] = []
		(_mmi_pool[pair[0]] as Array).append(mi)
	_mms = kept


var _near := false
var _studs_shown := true


## Is the tile drawn as it should be up close -- its instances in? A tile
## an edit rebuilt used to show flat and bare for a few frames
## (TerrainStreamer._assemble swaps it whole now).
func is_whole() -> bool:
	return _data.is_empty() or _instances_done


var _far_surface: MeshInstance3D = null
var _material: Material = null


func _add_surface(arrays: Array, material: Material,
		range_begin: float, range_end: float) -> MeshInstance3D:
	if arrays.is_empty():
		return null
	var mesh := ArrayMesh.new()
	# CUSTOM0 carries the print material (§18.3). A custom channel is
	# ignored unless the surface says what format it is in, so the flag
	# travels with every upload of a terrain surface — including the coarse
	# tier's, which shares this shader.
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
			CUSTOM0_FLAGS)
	var mi := MeshInstance3D.new()
	mi.name = "Surface"
	mi.mesh = mesh
	mi.material_override = material
	# Block light is in its cells: off the lava lights' layer (RenderLayers).
	if material is ShaderMaterial and _sky_light_shader != null 			and (material as ShaderMaterial).shader == _sky_light_shader:
		mi.layers = RenderLayers.BLOCK_LIT
	mi.visibility_range_begin = range_begin
	mi.visibility_range_end = range_end
	if range_begin > 0.0:
		mi.visibility_range_begin_margin = RANGE_FADE
	if range_end > 0.0:
		mi.visibility_range_end_margin = RANGE_FADE
	mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	# The tile's shadow choice (set_casts_shadow), for a surface added after
	# it was made -- one landing frames later cast
	# whatever the tile said: the ground round the camera shadowed itself into
	# a fine grain (Docs/MineWorld.md 11).
	if not _shadow_on:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi


## A new ground material: `terrain.gdshader` with the stud's real numbers in
## it and the sun the ground's baked shadow was cast from. One place, because
## every scene with ground made its own and they are meant to be the same
## ground (heightfield_scene, city_scene).
##
## `sun_travel` is the way the light shines: `-sun.global_transform.basis.z`.
## `sky_light`: the copy of the shader that reads the bake's sky light
## (CUSTOM0.a, BrickTerrain.set_sky_light; Docs/MineWorld.md 18) -- the mine
## world's. Every other scene draws the shader as it is.
static func ground_material(sun_travel: Vector3, sky_light := false) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = sky_light_shader() if sky_light else load("res://shaders/terrain.gdshader")
	WeatherFx.register(mat)
	mat.set_shader_parameter("stud_pitch", BrickWorld.get_stud_metres())
	mat.set_shader_parameter("stud_radius", PieceMeshes.STUD_R)
	mat.set_shader_parameter("stud_height", PieceMeshes.STUD_H)
	mat.set_shader_parameter("sun_dir", sun_travel)
	return mat


static var _sky_light_shader: Shader = null


## `terrain.gdshader` with `#define SKY_LIGHT` in front of it, made once.
static func sky_light_shader() -> Shader:
	if _sky_light_shader == null:
		var code: String = (load("res://shaders/terrain.gdshader") as Shader).code
		var at := code.find("\n") + 1
		_sky_light_shader = Shader.new()
		_sky_light_shader.code = code.insert(at, "#define SKY_LIGHT\n")
	return _sky_light_shader


## Instanced pieces need a material that reads the per-instance colour, or
## `use_colors` writes a buffer nothing looks at and every stud renders white —
## which is what the first capture showed. §7.3's "a stud can never disagree
## with its brick" is only true once this exists.
static var _instance_material: ShaderMaterial = null
static var _stud_material: ShaderMaterial = null
static var _sky_stud_material: ShaderMaterial = null
static var _tuft_material: ShaderMaterial = null

## Scatter and debris: printed plastic with a 45° raster on top faces.
##
## A `StandardMaterial3D` until it was noticed that the studs — the single
## most numerous thing on screen, and the thing the player's eye is closest
## to — were the only surface in the world with no layer lines on them,
## because a standard material cannot draw any.
static func instance_material() -> ShaderMaterial:
	if _instance_material == null:
		_instance_material = ShaderMaterial.new()
		_instance_material.shader = load("res://shaders/printed.gdshader")
		# The engine's rim light takes no notice of shadows: pebbles and grass
		# in a hill's shade glowed as if in the sun (Docs/Lighting.md 10).
		_instance_material.set_shader_parameter("surface_rim", 0.0)
		WeatherFx.register(_instance_material)   # wet in rain (Disasters.md 19)
	return _instance_material


## Studs: the same plastic, with the nozzle walking the outline instead of
## rastering it. A stud is an OCTAGON (PieceMeshes.SIDES), so concentric
## circles would be visibly the wrong shape on the part there are most of.
static func stud_material() -> ShaderMaterial:
	if _stud_material == null:
		_stud_material = ShaderMaterial.new()
		_stud_material.shader = load("res://shaders/printed.gdshader")
		_stud_material.set_shader_parameter("top_mode", 1)
		_stud_material.set_shader_parameter("contour_sides", PieceMeshes.SIDES)
		_stud_material.set_shader_parameter("contour_radius",
				PieceMeshes.STUD_R * PieceMeshes.STUD_TAPER)
		WeatherFx.register(_stud_material)
	return _stud_material


## printed.gdshader with `#define INSTANCE_SKY`: ONE Shader for the sky-lit
## studs and the detail pieces. Two Shader objects of the same code are
## compiled twice: each its own pipelines (~0.7 MB of driver memory each) and
## its own first-draw compile (~100 ms) (Docs/TerrainRegions.md 2.3).
static var _instance_sky_shader: Shader
static func instance_sky_shader() -> Shader:
	if _instance_sky_shader == null:
		var code: String = (load("res://shaders/printed.gdshader") as Shader).code
		var at := code.find("\n") + 1
		_instance_sky_shader = Shader.new()
		_instance_sky_shader.code = code.insert(at, "#define INSTANCE_SKY\n")
	return _instance_sky_shader


## The ground's studs where the bake lights them (the mine world): the stud
## material with `#define INSTANCE_SKY` (printed_core), which reads each
## stud's sky and block light from its custom data -- so a stud in a cave is
## as dark as the floor under it, not lit by the open sky (Docs/MineWorld.md 20).
static func sky_stud_material() -> ShaderMaterial:
	if _sky_stud_material == null:
		_sky_stud_material = ShaderMaterial.new()
		_sky_stud_material.shader = instance_sky_shader()
		_sky_stud_material.set_shader_parameter("top_mode", 1)
		_sky_stud_material.set_shader_parameter("contour_sides", PieceMeshes.SIDES)
		_sky_stud_material.set_shader_parameter("contour_radius",
				PieceMeshes.STUD_R * PieceMeshes.STUD_TAPER)
		WeatherFx.register(_sky_stud_material)
	return _sky_stud_material


## Grass blades are single quads with no back, so they need the two-sided
## build of the same shader — `render_mode` is a property of the shader, not
## of the material.
static func tuft_material() -> ShaderMaterial:
	if _tuft_material == null:
		_tuft_material = ShaderMaterial.new()
		_tuft_material.shader = load("res://shaders/printed_double.gdshader")
		_tuft_material.set_shader_parameter("surface_rim", 0.0)
		WeatherFx.register(_tuft_material)
	return _tuft_material


## Opt-in timing of the instances phase, by kind and step (a pass turns it
## on and prints it): {"<kind> <step>": worst ms}. Off, it costs nothing.
static var profile_instances := false
static var instance_ms := {}


static func _note_ms(key: String, t0: int) -> void:
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	instance_ms[key] = maxf(float(instance_ms.get(key, 0.0)), ms)
	instance_ms[key + " n"] = float(instance_ms.get(key + " n", 0.0)) + 1.0
	if ms > 3.0:
		instance_ms[key + " >3ms"] = float(instance_ms.get(key + " >3ms", 0.0)) + 1.0


func _add_instances(node_name: String, mesh: Mesh, buffer: PackedFloat32Array,
		range_end: float, mat: Material = null, range_begin := 0.0, fade := RANGE_FADE,
		stride := FLOATS_PER_INSTANCE) -> void:
	@warning_ignore("integer_division")
	var count := buffer.size() / stride
	if count == 0:
		return
	var t0 := Time.get_ticks_usec()
	# A recycled node first (`recycle`): node, render instance and MultiMesh
	# all drawn before, so filling it is a buffer copy.
	var mi: MultiMeshInstance3D = null
	var mm: MultiMesh = null
	var nodes: Array = _mmi_pool.get(node_name, [])
	while mi == null and not nodes.is_empty():
		var cand = nodes.pop_back()
		if is_instance_valid(cand):
			mi = cand
	if mi != null:
		mm = mi.multimesh
		var custom := stride == FLOATS_PER_SKY_STUD
		if mm.use_custom_data != custom:
			mm.instance_count = 0
			mm.use_custom_data = custom
		_mms.append([node_name, mm, mi])
		if profile_instances:
			instance_ms[node_name + " reused"] = float(instance_ms.get(node_name + " reused", 0.0)) + 1.0
	else:
		mm = _take_multimesh(node_name, mesh)
		mi = MultiMeshInstance3D.new()
		mi.multimesh = mm
		(_mms.back() as Array).append(mi)
		if profile_instances:
			instance_ms[node_name + " new"] = float(instance_ms.get(node_name + " new", 0.0)) + 1.0
	mm.instance_count = count
	if profile_instances:
		_note_ms(node_name + " alloc", t0)
		t0 = Time.get_ticks_usec()
	# One upload. C++ already emitted the engine's own buffer layout, so there
	# is no per-instance loop on this side at all.
	mm.set_buffer(buffer)
	# The engine's interpolation copies (3x the buffer) are KEPT: letting them
	# go (MultiMeshCopies.drop) stalls the renderer ~23 ms a new tile for ~70
	# MB (quiet A/B, 2026-12-02, Docs/TerrainRegions.md 14.5). The user: a
	# steady frame rate and smooth streaming before memory, as long as the
	# game stays in Minecraft's range.
	if profile_instances:
		_note_ms(node_name + " buffer", t0)
		instance_ms[node_name + " count"] = maxf(float(instance_ms.get(node_name + " count", 0.0)), count)
		t0 = Time.get_ticks_usec()

	mi.name = node_name
	mi.visible = true
	mi.material_override = mat if mat != null else instance_material()
	# §7.4: studs never cast. 8.3k instances through two cascades is ~365k
	# depth-only triangles a frame, to draw a shadow 0.07 m long — and the
	# surface shader draws that shadow analytically for nothing instead.
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = range_end
	mi.visibility_range_end_margin = fade
	if range_begin > 0.0:
		mi.visibility_range_begin = range_begin
		mi.visibility_range_begin_margin = fade
	mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	# Grass moves in the wind (weather.gdshaderinc); studs and pebbles do not.
	if node_name == "Tufts":
		mi.set_instance_shader_parameter("weather_sway",
				WeatherFx.sway_grass(mesh.get_aabb().end.y))
	add_child(mi)
	if profile_instances:
		_note_ms(node_name + " node", t0)


## Six floats a box: centre then size. §10 — one box a piece for now, where
## the resident tier will eventually use `add_chunk_shapes(..., merge)`, which
## `brick_world.cpp:1155` already implements.
## Collision goes through the PHYSICS SERVER, not through nodes.
##
## A node each was 200-300 `CollisionShape3D` per tile, and at 21x21 that is
## ~100,000 nodes: measured, the C++ bake of that field was 141 ms and
## assembling it took another 3.2 seconds, nearly all of it here. A server
## body takes the same boxes as transforms with no scene tree behind them.
##
## Box shapes are SHARED by size. A merged tile collider is mostly a few
## repeated footprints, so a couple of dozen shape RIDs cover a whole field
## and every tile after the first reuses them. `brick_sandbox.gd` has done
## this since M3; terrain simply never did.
static var _box_shapes := {}

## MultiMeshes kept for reuse, by kind ("Studs", "Tufts", "Pebbles").
##
## A NEW MultiMesh entering the tree stalls on the render thread: measured
## 4.5 ms a node on average and 19 ms at worst, whatever its size -- one stud
## or a thousand. That was the "inst" worst-tile spike while walking (21-105
## ms). A MultiMesh that has been drawn before costs 0.04 ms to fill and show
## again, in a brand-new node. So a tile hands its MultiMeshes back when it
## leaves, and the next tile takes them.
static var _mm_pool := {}
## This tile's MultiMeshes, [kind, MultiMesh, MultiMeshInstance3D], to give back.
var _mms: Array = []
## Instance NODES kept for reuse, by kind, each holding its MultiMesh. A tile
## the streamer replaces or drops hands them over at once (`recycle`), not
## when it is finally freed at the end of the frame: a tile rebuilt by an edit
## asks for its instances while the tile it replaces still holds them, the
## MultiMesh pool was empty, and a never-drawn MultiMesh in a new node stalled
## 11-21 ms about one time in 78 (Docs/MineWorld.md 9).
static var _mmi_pool := {}


func _take_multimesh(kind: String, mesh: Mesh) -> MultiMesh:
	var mm: MultiMesh = null
	# Studs and detail pieces carrying their light have four floats of it.
	var custom := kind.begins_with("StudsSky") \
			or (LAYERS.has(kind) and _detail_stride() == FLOATS_PER_SKY_STUD)
	var free: Array = _mm_pool.get(kind, [])
	if not free.is_empty():
		mm = free.pop_back()
		if mm.use_custom_data != custom:
			mm.instance_count = 0
			mm.use_custom_data = custom
	else:
		mm = MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = custom
		mm.mesh = mesh
	_mms.append([kind, mm])
	return mm


## PRE-WARMED INSTANCE NODES (Docs/MineWorld.md 14). Until tiles start being
## dropped the pool is empty, so the first new ground after a world is made
## put every tile's studs and scatter into never-drawn nodes -- the spawn
## spike. `prewarm_begin` adds `per_kind[kind]` nodes of each kind, one invisible
## speck each at `at` (in view, so they are really drawn), at load time;
## `prewarm_end`, a few frames later, hands them to the pool.
static func prewarm_begin(parent: Node3D, at: Vector3, per_kind: Dictionary) -> Array:
	var kinds := {
		"Studs": [PieceMeshes.stud(), stud_material()],
		"StudsFar": [PieceMeshes.stud_plain(), stud_material()],
		"StudsSky": [PieceMeshes.stud(), sky_stud_material()],
		"StudsSkyFar": [PieceMeshes.stud_plain(), sky_stud_material()],
		"Tufts": [PieceMeshes.tuft(), tuft_material()],
		"Pebbles": [PieceMeshes.pebble(), instance_material()],
	}
	var out := []
	for kind in kinds:
		for i in int(per_kind.get(kind, 0)):
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_colors = true
			mm.use_custom_data = kind.begins_with("StudsSky")
			mm.mesh = kinds[kind][0]
			mm.instance_count = 1
			mm.set_instance_transform(0, Transform3D(Basis().scaled(Vector3.ONE * 0.001),
					parent.to_local(at)))
			mm.set_instance_color(0, Color(0, 0, 0, 0))
			var mi := MultiMeshInstance3D.new()
			mi.name = "Warm%s" % kind
			mi.multimesh = mm
			mi.material_override = kinds[kind][1]
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
			parent.add_child(mi)
			out.append([kind, mi])
	return out


static func prewarm_end(warm: Array) -> void:
	for pair in warm:
		var mi = pair[1]
		if not is_instance_valid(mi):
			continue
		(mi as Node).get_parent().remove_child(mi)
		if not _mmi_pool.has(pair[0]):
			_mmi_pool[pair[0]] = []
		(_mmi_pool[pair[0]] as Array).append(mi)


## Let every pooled MultiMesh go. For a streamer leaving the tree (see its
## `_exit_tree`); the pool fills again from the next tiles that leave.
static func clear_pool() -> void:
	_mm_pool.clear()
	# Pooled nodes are out of the tree, so nothing frees them but this.
	for kind in _mmi_pool:
		for mi in _mmi_pool[kind]:
			if is_instance_valid(mi):
				(mi as Node).free()
	_mmi_pool.clear()


## Hand this tile's instance nodes to the pool now, before it is freed: the
## streamer calls it as it replaces or drops a tile. The tile's own children
## are gone after this; the surface and collider are not touched.
func recycle() -> void:
	for pair in _mms:
		var mi = pair[2] if (pair as Array).size() > 2 else null
		if mi != null and is_instance_valid(mi) and (mi as Node).get_parent() == self:
			remove_child(mi)
			if not _mmi_pool.has(pair[0]):
				_mmi_pool[pair[0]] = []
			(_mmi_pool[pair[0]] as Array).append(mi)
		else:
			if not _mm_pool.has(pair[0]):
				_mm_pool[pair[0]] = []
			(_mm_pool[pair[0]] as Array).append(pair[1])
	_mms.clear()


func _release_multimeshes() -> void:
	for pair in _mms:
		if not _mm_pool.has(pair[0]):
			_mm_pool[pair[0]] = []
		(_mm_pool[pair[0]] as Array).append(pair[1])
	_mms.clear()
## Live tiles. The shared shapes outlive any one tile and have to be freed
## when the last one goes, or Jolt reports them leaked at exit — which it
## did, 305 of them, the first time this ran.
static var _live_tiles := 0

static func _box_shape(size: Vector3) -> RID:
	var key := size.snapped(Vector3(0.001, 0.001, 0.001))
	if not _box_shapes.has(key):
		var rid := PhysicsServer3D.box_shape_create()
		PhysicsServer3D.shape_set_data(rid, size * 0.5)   # half extents
		_box_shapes[key] = rid
	return _box_shapes[key]


## The collider has no node: when the tile is moved (an origin shift moves
## its streamer, Docs/MineWorld.md 15) the body is moved with it.
func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED:
		overlay_version += 1
	if what == NOTIFICATION_TRANSFORM_CHANGED:
		for body in _bodies:
			if body.is_valid():
				PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM,
						global_transform)
		if _ramp_body.is_valid():
			PhysicsServer3D.body_set_state(_ramp_body, PhysicsServer3D.BODY_STATE_TRANSFORM,
					global_transform)


func _free_body() -> void:
	for body in _bodies:
		if body.is_valid():
			PhysicsServer3D.free_rid(body)
	_bodies.clear()
	_free_ramps()
	_adopt.clear()
	_adopt_src = null
	_coll_r = 0


func _enter_tree() -> void:
	_live_tiles += 1
	overlay_tiles[get_instance_id()] = self
	overlay_version += 1


func _exit_tree() -> void:
	overlay_tiles.erase(get_instance_id())
	overlay_version += 1
	discard_prepared()
	_free_body()
	_release_multimeshes()
	_live_tiles -= 1
	if _live_tiles <= 0:
		for rid in _box_shapes.values():
			PhysicsServer3D.free_rid(rid)
		_box_shapes.clear()
		for rid in _ramp_shapes.values():
			PhysicsServer3D.free_rid(rid)
		_ramp_shapes.clear()
		BrickTerrain.free_box_shapes()
		clear_pool()
