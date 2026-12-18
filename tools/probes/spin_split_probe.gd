extends SceneTree

## A piece that leaves a TURNING body takes the body's swing with it. Headless.
##
##     godot --headless --path . --script res://tools/probes/spin_split_probe.gd
##
## A body turning at w moves a brick r from its centre of mass at v + w x r, so
## a piece shed from a toppling tower's top flies out on the swing and one from
## its foot goes the other way (IslandManager.spawn, spin_pivot). Before, every
## piece shed took the parent's linear velocity alone, whatever its place.
##
## What each check is for:
##
##   * the centre of mass the shed reads (IslandManager.centre_of_mass) is the
##     body's, not some other point: near the middle of the tower.
##   * a group from the top and one from the bottom of a tower turning about z
##     come off with v + w x r, r from the parent's centre of mass to each
##     piece's own (within a brick's worth, since the shed uses the group's box
##     centre), and so move in opposite directions along x.
##   * the counter (spin_inherited) says the swing was applied.

const SPIN := Vector3(0.0, 0.0, 0.6)    ## rad/s about z
const LIFT := 6.0                       ## m: in the air, so nothing touches it

var _pass := 0
var _fail := 0
var _frames := 0
var _w: BrickWorld
var _islands: IslandManager
var _camera: Camera3D
var _tower := -1
var _isl: BrickIsland


func _ok(what: String, cond: bool, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  ok   %s%s" % [what, ("  " + detail) if detail else ""])
	else:
		_fail += 1
		print("  FAIL %s%s" % [what, (" -- " + detail) if detail else ""])


func _init() -> void:
	print("spin split probe")
	_w = BrickWorld.new()
	_w.set_seed(4)
	var palette := TowerRecipe.bake_palette(_w)
	_tower = _w.create_chunk(Vector3i.ZERO, TowerRecipe.chunk_dims(8, 8, 60))
	TowerRecipe.build(_w, _tower, palette, 8, 8, 60)
	_w.set_chunk_transform(_tower, Transform3D(Basis(), Vector3(0.0, LIFT, 0.0)))
	_camera = Camera3D.new()
	root.add_child(_camera)
	_islands = IslandManager.new()
	root.add_child(_islands)
	_islands.setup(_w, null, _camera)
	physics_frame.connect(_tick)


func _cell_y(chunk: int, id: int) -> int:
	return StructureReplayer.block_cell(_w, chunk, id).y


func _alive(chunk: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	for id in _w.get_block_count(chunk):
		var c := StructureReplayer.block_cell(_w, chunk, id)
		if _w.is_solid(chunk, _w.get_chunk_origin(chunk) + c):
			out.append(id)
	return out


func _tick() -> void:
	_frames += 1
	if _frames == 1:
		var all := _alive(_tower)
		var box: AABB = _w.get_chunk_transform(_tower) * _w.get_blocks_box(_tower, all)
		_camera.global_position = box.get_center() + Vector3(0.0, 0.0, 25.0)
		_camera.look_at(box.get_center(), Vector3.UP)
		_isl = _islands.spawn(_tower, all)
		_ok("the whole tower is one body", _isl != null)
		if _isl == null:
			_finish()
			return
		_isl.body.gravity_scale = 0.0
		_isl.body.linear_velocity = Vector3.ZERO
		_isl.body.angular_velocity = SPIN
	elif _frames == 3:
		_check_shed()
		_finish()


func _check_shed() -> void:
	print("\na piece takes the swing of the body it leaves")
	var body := _isl.body
	var pivot := IslandManager.centre_of_mass(body)
	_ok("its centre of mass is about the body's position",
			pivot.distance_to(body.global_position) < 1.0,
			"%s vs %s" % [pivot, body.global_position])
	var w := body.angular_velocity
	var v := body.linear_velocity
	_ok("it is turning", w.length() > SPIN.length() * 0.9, str(w))

	# The piece has a chunk of its own now, with its own block ids.
	var chunk := _isl.chunk
	var ids := Array(_alive(chunk))
	ids.sort_custom(func(a, b): return _cell_y(chunk, a) < _cell_y(chunk, b))
	var bottom := PackedInt32Array(ids.slice(0, 60))
	var top := PackedInt32Array(ids.slice(ids.size() - 60))
	# One group a call: a shed takes one big group a pass and keeps the rest
	# for the next. The centre is read before each, as the shed reads it.
	var counted := _islands.spin_inherited
	var xs := []
	for group in [top, bottom]:
		var pivot_now := IslandManager.centre_of_mass(body)
		var before := _islands.islands.size()
		_islands._shed(_isl, [group])
		var born: Array = _islands.islands.slice(before)
		_ok("the group came off as a body", born.size() == 1, "%d" % born.size())
		if born.size() != 1:
			continue
		var piece: BrickIsland = born[0]
		var at := piece.body.global_position
		var want := v + w.cross(at - pivot_now)
		var got := piece.body.linear_velocity
		# The shed takes the group's box centre, the body sits at its centre of
		# mass: a brick's worth apart at most, times w.
		var slack := 0.6 * w.length() + 0.05
		_ok("a piece %.1f m from the centre moves at v + w x r" % (at.y - pivot_now.y),
				got.distance_to(want) < slack, "got %s want %s" % [got, want])
		xs.append(got.x)
	_ok("the swing was counted", _islands.spin_inherited - counted == 2,
			"%d" % (_islands.spin_inherited - counted))
	_ok("top and bottom move opposite ways", xs.size() == 2 and xs[0] * xs[1] < 0.0, str(xs))


func _finish() -> void:
	print("\nspin split probe: %d ok, %d failed" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
