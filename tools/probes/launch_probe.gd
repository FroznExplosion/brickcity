extends SceneTree

## A piece caught inside a falling section is not fired out of it
## (IslandManager._undo_launch, LAUNCH_SLACK).
##
##     godot --headless --path . --script tools/probes/launch_probe.gd
##
## Pieces in the air pass through each other. A dozen bricks deep in a section
## a thousand times their mass touch the ground first, start to collide with
## it, and are inside its boxes on every side: the solver threw them out at up
## to 460 m/s. Which positions do that is the solver's business (twelve set up
## by hand did not; city.tscn -- --jam --big finds one most runs), so here the
## step's outcome is written by hand, as recorded there, and what the pieces'
## tick makes of it is checked: put back, the two apart for good -- and a push
## that was meant, or one off the ground, left alone.

## What a step left a 13-brick piece with (2026-12-23).
const THROWN := Vector3(20.0, 458.0, -200.0)

var _pass := 0
var _fail := 0
var _w: BrickWorld
var _palette: Dictionary
var _started := false


func _init() -> void:
	print("a piece inside a falling section lands")
	_w = BrickWorld.new()
	_palette = TowerRecipe.bake_palette(_w)
	physics_frame.connect(_run)


func _ok(what: String, cond: bool, detail := "") -> void:
	if cond:
		_pass += 1
		print("  ok   %s%s" % [what, ("  " + detail) if detail else ""])
	else:
		_fail += 1
		print("  FAIL %s%s" % [what, (" -- " + detail) if detail else ""])


func _piece(m: IslandManager, fx: int, fz: int, courses: int, at: Vector3, v: Vector3) -> BrickIsland:
	var c := _w.create_chunk(Vector3i.ZERO, TowerRecipe.chunk_dims(fx, fz, courses))
	TowerRecipe.build(_w, c, _palette, fx, fz, courses)
	_w.set_chunk_transform(c, Transform3D(Basis(), at))
	var ids := PackedInt32Array()
	for id in _w.get_block_count(c):
		ids.append(id)
	return m.spawn(c, ids, v, Vector3.ZERO, -1, -1)


func _run() -> void:
	if _started:
		return
	_started = true
	var ground := StaticBody3D.new()
	ground.collision_layer = Layers.WORLD
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400.0, 1.0, 400.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	ground.add_child(shape)
	root.add_child(ground)
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.look_at_from_position(Vector3(0.0, 6.0, -25.0), Vector3.ZERO)
	var m := IslandManager.new()
	root.add_child(m)
	m.setup(_w, null, camera)
	m.interest = func() -> PackedVector3Array: return PackedVector3Array([Vector3(0, 1, -300)])
	# The section, and a small piece through its wall, both falling, it the
	# nearer the ground; and another by itself.
	var fall := Vector3(0.0, -6.0, 0.0)
	var big := _piece(m, 20, 20, 18, Vector3(-4.0, 0.7, 0.0), fall)
	var small := _piece(m, 8, 8, 3, Vector3(-4.7, 0.1, 1.1), fall)
	var alone := _piece(m, 8, 8, 3, Vector3(20.0, 0.1, 0.0), fall)
	for t in 60:
		await physics_frame
		if small.landed and _touches(small, big) and small.left_tick == Engine.get_physics_frames() - 1:
			break
		m.tick()
	_ok("the small one is down, and touches the section it is in",
			small.landed and not small.settled and _touches(small, big))
	var from := small.left_at
	var going := small.left_linear
	_throw(small)
	m.tick()
	_ok("thrown out of it, it is put back where it was, going as it was",
			m.launches_undone == 1 and small.body.global_position.distance_to(from.origin) < 0.001
			and small.body.linear_velocity.distance_to(going) < 0.01,
			"%.2f m off, %s m/s" % [small.body.global_position.distance_to(from.origin), small.body.linear_velocity])
	_ok("and the grid says so too: what is drawn did not go",
			_w.get_chunk_transform(small.chunk).is_equal_approx(small.chunk_transform()))
	await physics_frame
	await physics_frame
	_ok("the two pass through each other from then on", not _touches(small, big))
	# Not a launch: off the ground alone, and a blast's own push.
	while alone.left_tick != Engine.get_physics_frames() - 1 or alone.body.get_contact_count() == 0:
		m.tick()
		await physics_frame
		if alone.settled:
			break
	_throw(alone)
	m.tick()
	_ok("one that met no other piece is not put back", m.launches_undone == 1,
			"%d undone" % m.launches_undone)
	await physics_frame
	small.body.remove_collision_exception_with(big.body)
	for t in 60:
		m.tick()
		await physics_frame
		if _touches(small, big) and small.left_tick == Engine.get_physics_frames() - 1:
			break
	var ready := _touches(small, big) and not small.settled
	small.pushed_tick = Engine.get_physics_frames() - 1
	_throw(small)
	m.tick()
	_ok("nor one a blast has just pushed", ready and m.launches_undone == 1,
			"touching %s, %d undone" % [ready, m.launches_undone])
	print("\n%d passed, %d failed" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


## What the solver did to it: gone ten metres, and going.
func _throw(isl: BrickIsland) -> void:
	isl.body.global_position += Vector3(0.7, 15.2, -6.6)
	isl.body.linear_velocity = THROWN


func _touches(a: BrickIsland, b: BrickIsland) -> bool:
	var st := PhysicsServer3D.body_get_direct_state(a.body.get_rid())
	for i in st.get_contact_count():
		if st.get_contact_collider(i) == b.body.get_rid():
			return true
	return false
