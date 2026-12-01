class_name DefenseBricks
extends Node3D
## The defense scene's bricks (Docs/Defense.md 6): one BrickWorld, its palette
## and material, every laid build (DefenseBuild) and every piece that has come
## off one. The brick sandbox's pipeline (scripts/core/brick_sandbox.gd) at the
## size of a tower: a hit kills blocks, a collapse step solves stress and finds
## what no longer reaches the ground, and each such group leaves as a rigid
## piece -- a chunk of its own on a RigidBody3D, so it can be hit again.
##
## A build that was hit takes one collapse step a physics tick until it settles,
## at most PIECES_PER_TICK pieces a tick. Pieces settle (frozen once asleep),
## and are cleared after RUBBLE_SECONDS, oldest first past MAX_PIECES.

## One stud connection's hold, game scale (BrickSandbox.TENSION_PER_STUD).
const TENSION_PER_STUD := 9.3
const MASS_SCALE := 10.0
const PIECES_PER_TICK := 4
const MAX_STEPS := 40
const SETTLE_MS := 900
const RUBBLE_SECONDS := 25.0
const MAX_PIECES := 120

var world: BrickWorld
var palette: Dictionary
var material: ShaderMaterial
var pieces: Array[BrickIsland] = []
## Seconds a fallen piece lies before it is cleared. The haunted house keeps its
## wreckage longer (Docs/HauntRun.md 2); MAX_PIECES still caps how many stand.
var rubble_seconds := RUBBLE_SECONDS
## For the gate: every piece made, and bricks they carried.
var pieces_made := 0
var bricks_fallen := 0

var _builds: Array = []          # DefenseBuild, laid
var _collapsing := {}            # DefenseBuild -> steps taken
var _shape_cache := {}
var _piece_born := {}            # BrickIsland -> seconds


func _init() -> void:
	name = "Bricks"
	world = BrickWorld.new()
	world.set_seed(1)
	palette = TowerRecipe.bake_palette(world)
	material = ShaderMaterial.new()
	material.shader = load("res://shaders/brick.gdshader")
	material.set_shader_parameter("seams_enabled", true)


func _exit_tree() -> void:
	for rid in _shape_cache.values():
		PhysicsServer3D.free_rid(rid)
	_shape_cache.clear()


## The recipe for `id`: the player's own (their library, as the workshop saves
## it), else the content packs' (a mod's over the game's), else DefenseBuilds'.
static func recipe(id: StringName) -> BuildRecipe:
	var rel := "builds/defense/%s.json" % id
	var path := UserPaths.LIBRARY + rel
	if not FileAccess.file_exists(path):
		path = ContentPacks.resolve(rel)
	if not path.is_empty():
		var r := BuildRecipe.load_from(path)
		if r != null and not r.is_empty():
			return r
	return DefenseBuilds.make(id)


# --------------------------------------------------------------------------- laying

## A chunk for `r`, its footprint centred on `xform`'s origin, standing on it.
## Returns {chunk, placed, body, mesh, shapes, dims}.
func lay(r: BuildRecipe, xform: Transform3D) -> Dictionary:
	var dims := r.chunk_dims()
	var chunk := world.create_chunk(Vector3i.ZERO, dims)
	var placed := r.build(world, chunk, palette)
	world.set_tension_per_stud(chunk, TENSION_PER_STUD)
	var stud := BrickWorld.get_stud_metres()
	var centre := Vector3(dims.x * stud * 0.5, 0.0, dims.z * stud * 0.5)
	var at := xform * Transform3D(Basis(), -centre)
	world.set_chunk_transform(chunk, at)
	var body := PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(body, PhysicsServer3D.BODY_MODE_STATIC)
	PhysicsServer3D.body_set_collision_layer(body, Layers.STRUCTURE)
	PhysicsServer3D.body_set_collision_mask(body, Layers.STRUCTURE_MASK)
	var shapes := _add_boxes(body, world.get_block_boxes(chunk))
	PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM, at)
	PhysicsServer3D.body_set_space(body, get_world_3d().space)
	var mi := MeshInstance3D.new()
	mi.material_override = material
	add_child(mi)
	mi.global_transform = at
	var out := {"chunk": chunk, "placed": placed, "body": body, "mesh": mi,
			"shapes": shapes, "dims": dims}
	_remesh(out)
	return out


func adopt(b: DefenseBuild) -> void:
	if not _builds.has(b):
		_builds.append(b)


## The build is gone from the field: its standing bricks stay where they are
## only if `keep`; otherwise the chunk, body and mesh go with it.
func forget(b: DefenseBuild, keep := false) -> void:
	_builds.erase(b)
	_collapsing.erase(b)
	if keep or b.laid.is_empty():
		return
	PhysicsServer3D.free_rid(b.laid.body)
	if is_instance_valid(b.laid.mesh):
		b.laid.mesh.queue_free()
	world.release_chunk(int(b.laid.chunk))
	b.laid = {}


func _remesh(laid: Dictionary) -> void:
	var arrays: Array = world.build_chunk_mesh(int(laid.chunk))
	var m := ArrayMesh.new()
	if not arrays.is_empty():
		m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	(laid.mesh as MeshInstance3D).mesh = m


func _shape_rid(size: Vector3) -> RID:
	if not _shape_cache.has(size):
		var rid := PhysicsServer3D.box_shape_create()
		PhysicsServer3D.shape_set_data(rid, size * 0.5)
		_shape_cache[size] = rid
	return _shape_cache[size]


## Shapes on a body before it joins a space (BrickSandbox._add_boxes): block id
## -> its shape indices.
func _add_boxes(body: RID, boxes: Array) -> Dictionary:
	var map := {}
	for i in boxes.size():
		var box: Dictionary = boxes[i]
		PhysicsServer3D.body_add_shape(body, _shape_rid(box.size), Transform3D(Basis(), box.pos))
		var bid: int = box.block
		if not map.has(bid):
			map[bid] = PackedInt32Array()
		map[bid].append(i)
		if box.has("alive") and not box.alive:
			PhysicsServer3D.body_set_shape_disabled(body, i, true)
	return map


func _disable(laid: Dictionary, ids: PackedInt32Array) -> void:
	var shapes: Dictionary = laid.shapes
	for bid in ids:
		if shapes.has(bid):
			for si in shapes[bid]:
				PhysicsServer3D.body_set_shape_disabled(laid.body, si, true)


# --------------------------------------------------------------------------- damage

## Kill the blocks of `b` within `radius` of `point`; the collapse follows on
## the next ticks. Returns how many died.
func hit(b: DefenseBuild, point: Vector3, radius: float) -> int:
	if b.laid.is_empty():
		return 0
	var killed: PackedInt32Array = world.apply_hit(int(b.laid.chunk), point, radius)
	if killed.is_empty():
		return 0
	_disable(b.laid, killed)
	_remesh(b.laid)
	_collapsing[b] = 0
	return killed.size()


## Cut a build's bottom course: everything above it comes down.
func fell(b: DefenseBuild) -> void:
	if b.laid.is_empty():
		return
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var dims: Vector3i = b.laid.dims
	var xf := world.get_chunk_transform(int(b.laid.chunk))
	var ids := PackedInt32Array()
	for x in range(0, dims.x, 1):
		for z in range(0, dims.z, 1):
			var p := xf * Vector3((x + 0.5) * stud, plate * 0.5, (z + 0.5) * stud)
			ids.append_array(world.apply_hit(int(b.laid.chunk), p, stud * 0.45))
	_disable(b.laid, ids)
	_remesh(b.laid)
	_collapsing[b] = 0


func _physics_process(_delta: float) -> void:
	for b in _collapsing.keys():
		if not is_instance_valid(b) or b.laid.is_empty():
			_collapsing.erase(b)
			continue
		_step(b)
	_update_pieces()


## One collapse round for `b`: stress, then what no longer reaches the ground.
func _step(b: DefenseBuild) -> void:
	var chunk := int(b.laid.chunk)
	_collapsing[b] = int(_collapsing[b]) + 1
	var stress: Dictionary = world.solve_stress(chunk)
	var groups: Array = world.find_detached_groups(chunk)
	if (int(stress.get("failures", 0)) == 0 and groups.is_empty()) \
			or int(_collapsing[b]) >= MAX_STEPS:
		_collapsing.erase(b)
		b.settled()
		return
	var made := 0
	for g in groups:
		if made >= PIECES_PER_TICK:
			break
		var split: Dictionary = world.split_island(chunk, g)
		if split.is_empty():
			continue
		_disable(b.laid, split.source_blocks)
		_spawn_piece(split)
		made += 1
	_remesh(b.laid)
	b.lost_bricks()


## A split (BrickWorld.split_island) off a chunk that is not a DefenseBuild --
## a ghost's furniture (WornBuild) -- thrown off at `velocity`.
func shed(split: Dictionary, velocity: Vector3) -> BrickIsland:
	var isl := _spawn_piece(split)
	if isl != null and isl.body != null:
		isl.body.linear_velocity = velocity
		isl.body.angular_velocity = velocity.cross(Vector3.UP) * 1.5
	return isl


func _spawn_piece(split: Dictionary) -> BrickIsland:
	var isl := BrickIsland.new()
	isl.chunk = int(split.chunk)
	isl.local_com = split.local_com
	isl.body = RigidBody3D.new()
	isl.body.mass = maxf(float(split.mass) * MASS_SCALE, 0.5)
	isl.body.collision_layer = Layers.DEBRIS
	isl.body.collision_mask = Layers.WORLD | Layers.STRUCTURE | Layers.DEBRIS
	var boxes: Array = (world.get_body_boxes(isl.chunk) as Dictionary).boxes
	isl.shape_map = _add_boxes(isl.body.get_rid(), boxes)
	isl.shape_count = boxes.size()
	isl.mesh = MeshInstance3D.new()
	isl.mesh.material_override = material
	isl.mesh.position = -isl.local_com
	isl.body.add_child(isl.mesh)
	isl.body.transform = world.get_chunk_transform(isl.chunk) * Transform3D(Basis(), isl.local_com)
	add_child(isl.body)
	isl.born_ms = Time.get_ticks_msec()
	var arrays: Array = world.build_chunk_mesh(isl.chunk)
	var m := ArrayMesh.new()
	if not arrays.is_empty():
		m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	isl.mesh.mesh = m
	pieces.append(isl)
	_piece_born[isl] = Time.get_ticks_msec() / 1000.0
	pieces_made += 1
	bricks_fallen += int(split.get("block_count", 0))
	while pieces.size() > MAX_PIECES:
		_drop_piece(pieces[0])
	return isl


func _drop_piece(isl: BrickIsland) -> void:
	pieces.erase(isl)
	_piece_born.erase(isl)
	if isl.body != null and is_instance_valid(isl.body):
		isl.body.queue_free()
	if world.is_chunk_alive(isl.chunk):
		world.release_chunk(isl.chunk)


func _update_pieces() -> void:
	var now := Time.get_ticks_msec()
	var t := now / 1000.0
	for i in range(pieces.size() - 1, -1, -1):
		var isl := pieces[i]
		if not isl.is_valid():
			_drop_piece(isl)
			continue
		if t - float(_piece_born.get(isl, t)) > rubble_seconds:
			_drop_piece(isl)
			continue
		world.set_chunk_transform(isl.chunk, isl.chunk_transform())
		if not isl.settled and now - isl.born_ms >= SETTLE_MS and isl.body.sleeping:
			isl.body.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
			isl.body.freeze = true
			isl.settled = true
