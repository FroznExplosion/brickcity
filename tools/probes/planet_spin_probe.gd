extends SceneTree

## A planet or mine piece that breaks while TURNING gives each part the swing
## of where it was. Headless.
##
##     godot --headless --path . --script res://tools/probes/planet_spin_probe.gd
##
## PlanetPieces.shed takes the parent body's angular velocity and centre of
## mass: each group shed moves at v + w x r from its own box centre and keeps
## the turn (as IslandManager.spawn's spin_pivot, spin_split_probe). Before,
## every group took the parent's linear velocity alone. The tower lies on its
## side and turns about world y, so nothing here leans on "up" being +y.
##
## What each check is for:
##
##   * the tower is one turning piece (PlanetPieces.adopt).
##   * a group from each end, shed in one call, comes off as its own body at
##     v + w x r (within a brick's worth: the shed uses the group's box centre)
##     and keeps the parent's turn.
##   * the two ends move opposite ways along z; the counter says so.
##   * a shed with no turn given still moves every group at v alone.

const SPIN := Vector3(0.0, 0.5, 0.0)   ## rad/s about world y
const LIFT := 30.0                     ## m: in the air, nothing to touch

var _pass := 0
var _fail := 0
var _frames := 0
var _w: BrickWorld
var _pieces: PlanetPieces
var _tower := -1
var _piece: PlanetPieces.Piece


func _ok(what: String, cond: bool, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  ok   %s%s" % [what, ("  " + detail) if detail else ""])
	else:
		_fail += 1
		print("  FAIL %s%s" % [what, (" -- " + detail) if detail else ""])


func _init() -> void:
	print("planet spin probe")
	_w = BrickWorld.new()
	_w.set_seed(4)
	var palette := TowerRecipe.bake_palette(_w)
	_tower = _w.create_chunk(Vector3i.ZERO, TowerRecipe.chunk_dims(6, 6, 60))
	TowerRecipe.build(_w, _tower, palette, 6, 6, 60)
	# On its side: the tower's height runs along world x.
	_w.set_chunk_transform(_tower, Transform3D(Basis(Vector3(0, 0, 1), -PI / 2.0),
			Vector3(0.0, LIFT, 0.0)))
	var planet := Node3D.new()
	root.add_child(planet)
	_pieces = PlanetPieces.new()
	root.add_child(_pieces)
	_pieces.setup(_w, planet, StandardMaterial3D.new())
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
		_piece = _pieces.adopt(_tower, null)
		_ok("the tower is one piece", _piece != null and is_instance_valid(_piece.body))
		if _piece == null:
			_finish()
			return
		_piece.body.linear_velocity = Vector3(1.0, 0.0, 0.0)
		_piece.body.angular_velocity = SPIN
	elif _frames == 3:
		_check()
		_finish()


func _ends(n: int) -> Array:
	var ids := Array(_alive(_tower))
	ids.sort_custom(func(a, b): return _cell_y(_tower, a) < _cell_y(_tower, b))
	return [PackedInt32Array(ids.slice(ids.size() - n)), PackedInt32Array(ids.slice(0, n))]


func _check() -> void:
	print("\neach end of a turning piece takes its own swing")
	var body := _piece.body
	var w := body.angular_velocity
	var v := body.linear_velocity
	_ok("it is turning", w.length() > SPIN.length() * 0.9, str(w))
	# Sync the chunk to the body, as damage and landings do before a shed.
	_w.set_chunk_transform(_tower, body.global_transform * Transform3D(Basis(), -_piece.local_com))
	var pivot := IslandManager.centre_of_mass(body)
	var counted := _pieces.spin_inherited
	var before := _pieces.pieces.size()
	var made := _pieces.shed(_tower, _ends(60), v, PackedInt32Array(), w, pivot)
	var born: Array = _pieces.pieces.slice(before)
	_ok("both ends came off as bodies", made == 2 and born.size() == 2, "%d" % born.size())
	var zs := []
	var slack := 0.6 * w.length() + 0.05
	for q in born:
		var p: PlanetPieces.Piece = q
		var at := p.body.global_position
		var want := v + w.cross(at - pivot)
		var got := p.body.linear_velocity
		_ok("an end %.1f m out moves at v + w x r" % (at - pivot).length(),
				got.distance_to(want) < slack, "got %s want %s" % [got, want])
		_ok("  and keeps the turn", p.body.angular_velocity.is_equal_approx(w))
		zs.append(got.z)
	_ok("the ends move opposite ways", zs.size() == 2 and zs[0] * zs[1] < 0.0, str(zs))
	_ok("the swing was counted", _pieces.spin_inherited - counted == 2,
			"%d" % (_pieces.spin_inherited - counted))

	print("\nno turn given: every group at v")
	before = _pieces.pieces.size()
	_pieces.shed(_tower, _ends(60), v)
	born = _pieces.pieces.slice(before)
	var same := born.size() == 2
	for q in born:
		same = same and (q as PlanetPieces.Piece).body.linear_velocity.is_equal_approx(v)
	_ok("both at the parent's linear velocity", same, "%d" % born.size())


func _finish() -> void:
	print("\nplanet spin probe: %d ok, %d failed" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
