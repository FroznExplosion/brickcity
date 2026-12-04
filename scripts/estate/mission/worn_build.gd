class_name WornBuild
extends Node
## A piece of brick furniture worn by a ghost (Docs/HauntRun.md 2): the ghost's
## object layer drawn and broken as real bricks.
##
## The build is a chunk in the scene's BrickWorld (DefenseBricks) with no body of
## its own: the ghost's collider takes the hits, and its HealthPool keeps the
## number. The bricks follow the number, as a tower's do (DefenseBuild): as the
## object layer falls, bricks are thrown off as pieces until the standing share
## matches; when it breaks, every brick left comes off and the furniture falls
## apart into rubble that stays in the room.
##
## Made with `prop_for` BEFORE the ghost enters the tree (BaseGhost.configure
## reads the prop in `_ready`), and added as the ghost's child. The ghost's
## PropVisual is this build's mesh, centred; `_process` keeps the chunk where the
## visual is, so a brick thrown off leaves from where it was drawn.
##
## Meshing a chunk is CPU work on arrays this game built; no renderer read-back
## (CLAUDE.md "Where new code runs").

## A brick was thrown off, or the whole build came apart (`all`).
signal shed(count: int, all: bool)

## Bricks knocked out at this share of the object gone; the rest go when it breaks.
var knock_share := 0.6
## Most bricks the break throws off one by one; the rest leave as one piece.
const SINGLE_MAX := 40

var bricks: DefenseBricks
var id := &""
var chunk := -1
## Bricks laid, and thrown off by damage before the break.
var count := 0
var knocked := 0
## Chunk-local point the visual is centred on.
var centre := Vector3.ZERO
## Half the build's height in metres: a dormant one stands on the floor when
## the ghost's origin is this far above it.
var half_height := 0.0

var _ids := PackedInt32Array()
var _rng := RandomNumberGenerator.new()
var _ghost: BaseGhost
var _broken := false


## The prop a ghost wears to be `furniture_id`, and the WornBuild that draws it:
## {prop, worn}. The worn goes under the ghost (add_child) once it is made.
static func prop_for(p_bricks: DefenseBricks, furniture_id: StringName,
		seed_value: int = 0) -> Dictionary:
	var r := HauntFurniture.recipe(furniture_id)
	if r == null:
		push_error("WornBuild: no furniture '%s'" % furniture_id)
		return {}
	var w := WornBuild.new()
	w.name = "WornBuild"
	w.bricks = p_bricks
	w.id = furniture_id
	w._rng.seed = seed_value if seed_value != 0 else hash(furniture_id)
	var world := p_bricks.world
	var dims := r.chunk_dims()
	w.chunk = world.create_chunk(Vector3i.ZERO, dims)
	r.build(world, w.chunk, p_bricks.palette)
	w.count = world.get_alive_block_count(w.chunk)
	for i in world.get_block_count(w.chunk):
		if world.is_block_alive(w.chunk, i):
			w._ids.append(i)
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var top := 0
	for i in r.size():
		top = maxi(top, r.cell_of(i).y + 3)
	w.half_height = top * plate * 0.5
	w.centre = Vector3(dims.x * stud * 0.5, w.half_height, dims.z * stud * 0.5)

	var p := PossessablePropData.new()
	p.prop_id = furniture_id
	p.display_name = String(furniture_id).capitalize()
	p.weight = HauntFurniture.WEIGHT.get(furniture_id, PossessablePropData.Weight.MEDIUM)
	p.object_hp = maxf(w.count * HauntFurniture.HP_PER_BRICK, HauntFurniture.MIN_HP)
	p.mesh = w.build_mesh()
	return {"prop": p, "worn": w}


## The build's standing bricks as a mesh centred on `centre`.
func build_mesh() -> ArrayMesh:
	var m := ArrayMesh.new()
	if chunk < 0 or not bricks.world.is_chunk_alive(chunk):
		return m
	var arrays: Array = bricks.world.build_chunk_mesh(chunk)
	if arrays.is_empty():
		return m
	var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i in v.size():
		v[i] -= centre
	arrays[Mesh.ARRAY_VERTEX] = v
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return m


func _ready() -> void:
	_ghost = get_parent() as BaseGhost
	if _ghost == null:
		push_warning("WornBuild needs a BaseGhost parent")
		return
	_ghost.fling_debris = false
	_ghost.exposed.connect(func(_at: Vector3) -> void: _break())


func _exit_tree() -> void:
	if chunk >= 0 and bricks != null and is_instance_valid(bricks) \
			and bricks.world.is_chunk_alive(chunk):
		bricks.world.release_chunk(chunk)
	chunk = -1


## Bricks still on the furniture.
func standing() -> int:
	if chunk < 0 or not bricks.world.is_chunk_alive(chunk):
		return 0
	return bricks.world.get_alive_block_count(chunk)


func standing_share() -> float:
	return float(standing()) / float(maxi(count, 1))


func is_broken() -> bool:
	return _broken


func _visual() -> MeshInstance3D:
	return _ghost.get_node_or_null(^"PropVisual") as MeshInstance3D if _ghost != null else null


func _process(_delta: float) -> void:
	if _ghost == null or _broken or _ghost.phase != BaseGhost.Phase.POSSESSED:
		return
	var vis := _visual()
	if vis != null and vis.material_override == null:
		vis.material_override = bricks.material
	var want := floori((1.0 - _ghost.shell_fraction()) * knock_share * count)
	if want <= knocked:
		return
	_sync()
	var thrown := 0
	while knocked < want:
		if not _throw_one():
			break
		knocked += 1
		thrown += 1
	if thrown > 0:
		if vis != null:
			vis.mesh = build_mesh()
		shed.emit(thrown, false)


## The chunk where the visual is drawn.
func _sync() -> void:
	var vis := _visual()
	if vis == null or chunk < 0:
		return
	var xf := vis.global_transform.orthonormalized()
	bricks.world.set_chunk_transform(chunk, xf * Transform3D(Basis(), -centre))


func _alive_ids() -> PackedInt32Array:
	var out := PackedInt32Array()
	for i in _ids:
		if bricks.world.is_block_alive(chunk, i):
			out.append(i)
	return out


## One brick off, flung away from the furniture's middle.
func _throw_one() -> bool:
	var alive := _alive_ids()
	if alive.is_empty():
		return false
	var pick := alive[_rng.randi() % alive.size()]
	return _split(PackedInt32Array([pick]), 2.0, 4.5)


func _split(ids: PackedInt32Array, v_min: float, v_max: float) -> bool:
	var split: Dictionary = bricks.world.split_island(chunk, ids)
	if split.is_empty():
		return false
	var mid := _ghost.aim_center()
	var at: Vector3 = bricks.world.get_chunk_transform(int(split.chunk)) * Vector3(split.local_com)
	var out := at - mid
	out.y = 0.0
	if out.length_squared() < 1e-4:
		out = Vector3(_rng.randf_range(-1.0, 1.0), 0.0, _rng.randf_range(-1.0, 1.0))
	var vel := out.normalized() * _rng.randf_range(v_min, v_max) + Vector3.UP * _rng.randf_range(1.0, 3.0)
	bricks.shed(split, vel)
	return true


## The object broke: every brick left comes off.
func _break() -> void:
	if _broken or chunk < 0:
		return
	_broken = true
	_sync()
	var alive := _alive_ids()
	var n := 0
	for i in alive:
		if n >= SINGLE_MAX:
			break
		if _split(PackedInt32Array([i]), 1.0, 3.5):
			n += 1
	var rest := _alive_ids()
	if not rest.is_empty() and _split(rest, 0.5, 1.5):
		n += 1
	var vis := _visual()
	if vis != null:
		vis.mesh = build_mesh()
	shed.emit(n, true)
