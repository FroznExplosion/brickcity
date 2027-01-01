extends SceneTree

## Stage 4b, the turntable and the winch (Docs/MineWiring.md 37, 38): the
## rules, on a ground of
## the probe's own (flat, solid under plate 0) with placed bricks of its own
## (the wiring's rect_fn / clear_fn / lay_fn / mark_fn, as wiring_probe's
## pistons). What the real terrain, the stand-in and the builder do is
## --gate=wiring's.
##
##     godot --headless --path . --script res://tools/probes/wiring_turn_probe.gd
##
## What each group is for:
##   geometry  a quarter right then left is home; four rights are home; a
##             rectangle turns into its swapped one; facings turn with it.
##   step      a turntable (2 x 2, facing +x: cells 0..1, pivot (1, 1)), a 2x1
##             brick on its top, mode step right: the lever on turns it a
##             quarter (a 1x2), off does nothing, on again another quarter;
##             step left turns it the other way.
##   group     a brick clutched on the turned one turns too; a 4x1 hanging past
##             the edge turns about the same middle; a wire and a NOT gate on a
##             brick ride, the gate's facing turned.
##   swing     swing right: on, a quarter out; off, back home.
##   stall     ground where a brick would go: stalled, nothing moved, tried
##             each tick (live), turns once the ground is gone; 13 bricks
##             stall (12 at most).
##   held      the collapse's question: a brick on its top is held up.
##   empty     with nothing on it, the lever still turns its disc.
##   winch     on a pillar 3 courses tall facing +x, its rope down x = 1: a
##             1x1 on the ground hooked; on (travel 3): up 3 courses, held up
##             for the collapse; off: back down; a stack of 3 (a portcullis)
##             hooked by its top lifts whole (the bottom off the ground); a
##             lamp on the lifted brick rides; ground over a brick's other
##             stud stops it a course up (stalled); a rope on the ground:
##             nothing hooked; 13 clutched bricks stall; RMB steps the travel;
##             saved up, no move on loading.
##   save      its mode and how far it turned come back -- and loading it with
##             its lever on is no turn-on (it turned again once, before its
##             last power was saved).

var _pass := 0
var _fail := 0
var _extra := {}
var _holes := {}
var _placed := {}
var _w: MineWiring = null


func _ok(what: String, cond: bool, detail: String = "") -> void:
	# The parts' index (MineWiring._index) right after every step, pushes and turns too.
	for n in root.get_children():
		if n is MineWiring and (n as MineWiring).index_wrong() != "":
			_fail += 1
			print("  FAIL the parts' index, at: %s -- %s" % [what, (n as MineWiring).index_wrong()])
	if cond:
		_pass += 1
		print("  ok   %s" % what)
	else:
		_fail += 1
		print("  FAIL %s%s" % [what, (" -- " + detail) if detail else ""])


func _solid(x: int, y: int, z: int) -> int:
	var c := Vector3i(x, y, z)
	if _holes.has(c):
		return 0
	if _extra.has(c):
		return int(_extra[c]) if _extra[c] is int else 1
	return 1 if y < 0 else 0


func _box_edit(lo: Vector3i, hi: Vector3i, mat: int) -> Dictionary:
	var n := 0
	for x in range(lo.x, hi.x + 1):
		for y in range(lo.y, hi.y + 1):
			for z in range(lo.z, hi.z + 1):
				var c := Vector3i(x, y, z)
				_placed.erase(Vector3i(x, floori(y / 3.0), z))
				if mat == 0:
					_extra.erase(c)
					_holes[c] = true
				else:
					_holes.erase(c)
					_extra[c] = mat
				n += 1
	return {"tiles": PackedInt32Array(), "changed": n, "box_lo": lo, "box_hi": hi}


func _mark(lo: Vector3i, hi: Vector3i, mat: int) -> int:
	var n := 0
	for course in range(floori(lo.y / 3.0), floori(hi.y / 3.0) + 1):
		for x in range(lo.x, hi.x + 1):
			for z in range(lo.z, hi.z + 1):
				var all := true
				for p in 3:
					all = all and _solid(x, course * 3 + p, z) == mat
				if all:
					_placed[Vector3i(x, course, z)] = Vector4i(lo.x, lo.z, hi.x - lo.x + 1, hi.z - lo.z + 1)
					n += 1
	return n


## A placed brick sx x sz at course `course`, its low corner (x, z).
func _brick(x: int, course: int, z: int, sx := 1, sz := 1) -> void:
	var lo := Vector3i(x, course * 3, z)
	var hi := Vector3i(x + sx - 1, course * 3 + 2, z + sz - 1)
	_box_edit(lo, hi, 5)
	_mark(lo, hi, 5)


func _is_brick(x: int, course: int, z: int, sx := 1, sz := 1) -> bool:
	for bx in range(x, x + sx):
		for bz in range(z, z + sz):
			if _placed.get(Vector3i(bx, course, bz), Vector4i()) != Vector4i(x, z, sx, sz):
				return false
			for p in 3:
				if _solid(bx, course * 3 + p, bz) == 0:
					return false
	return true


func _init() -> void:
	ItemCatalog.load_all(true)
	_w = MineWiring.new()
	_w.solid_fn = _solid
	_w.bodies_fn = func() -> Array: return []
	_w.rect_fn = func(x: int, course: int, z: int) -> Vector4i: return _placed.get(Vector3i(x, course, z), Vector4i())
	_w.clear_fn = func(lo: Vector3i, hi: Vector3i) -> Dictionary: return _box_edit(lo, hi, 0)
	_w.lay_fn = _box_edit
	_w.mark_fn = _mark
	root.add_child(_w)
	_geometry()
	_step(_w)
	_group(_w)
	_swing(_w)
	_stall(_w)
	_held_empty_save(_w)
	_winch(_w)
	_w.queue_free()
	print("WIRING-TURN-PROBE %s (%d ok, %d fail)" % ["PASS" if _fail == 0 else "FAIL", _pass, _fail])
	quit(0 if _fail == 0 else 1)


func _fresh(w: MineWiring) -> void:
	w.clear()
	_extra.clear()
	_holes.clear()
	_placed.clear()
	w.tick()


const T := Vector3i(0, 0, 0)
const LEVER := Vector3i(-1, 0, 0)


## A turntable at T facing +x (cells 0..1 x 0..1, pivot (1, 1)) and a lever
## beside it; `mode` set by RMB.
func _table(w: MineWiring, mode := 0) -> void:
	_fresh(w)
	w.place_device(T, &"turntable", false, false, 0)
	w.place_device(LEVER, &"lever")
	for i in mode:
		w.use_device(T)
	w.tick()


func _flip(w: MineWiring) -> void:
	w.use_device(LEVER)
	w.tick()
	w.tick()


func _geometry() -> void:
	print("geometry")
	var p := Vector2i(1, 1)
	var k := Vector3i(3, 5, -2)
	_ok("a quarter right then left is home", WiringTurns.turn_cell(WiringTurns.turn_cell(k, p, 1), p, -1) == k)
	var k4 := k
	for i in 4:
		k4 = WiringTurns.turn_cell(k4, p, 1)
	_ok("four quarters right are home", k4 == k)
	_ok("a 2x1 at (0, 0) turned right is the 1x2 at (1, 0)", WiringTurns.turn_rect(Vector4i(0, 0, 2, 1), p, 1) == Vector4i(1, 0, 1, 2))
	_ok("and left, the 1x2 at (0, 0)", WiringTurns.turn_rect(Vector4i(0, 0, 2, 1), p, -1) == Vector4i(0, 0, 1, 2))
	_ok("facing +x turned right faces +z (MineWiring.right_of), left faces -z",
			WiringTurns.turn_facing(0, 1) == MineWiring.right_of(0) and WiringTurns.turn_facing(0, -1) == 3
			and WiringTurns.turn_facing(MineWiring.FACE_UP, 1) == MineWiring.FACE_UP)


func _step(w: MineWiring) -> void:
	print("step")
	_table(w)
	_ok("a turntable is placed, 2 x 2, its pivot (1, 1)", w.devices.has(T) and WiringTurns.pivot(w, T) == Vector2i(1, 1)
			and w._device_at(Vector3i(1, 0, 1)) != null)
	_brick(0, 1, 0, 2, 1)
	w.tick()
	_ok("a 2x1 on its top stays while unpowered", _is_brick(0, 1, 0, 2, 1))
	_flip(w)
	_ok("the lever on (step right): a quarter -- the 1x2 at (1, 0)", _is_brick(1, 1, 0, 1, 2) and not _is_brick(0, 1, 0, 2, 1)
			and int(w.devices[T].get("turns", 0)) == 1)
	_flip(w)
	_ok("the lever off: nothing", _is_brick(1, 1, 0, 1, 2))
	_flip(w)
	_ok("on again: another quarter -- the 2x1 at (0, 1)", _is_brick(0, 1, 1, 2, 1) and int(w.devices[T].turns) == 2)
	_ok("its readout: mode, quarters (%s)" % w.readout({"device": T}),
			w.readout({"device": T}).contains("step right") and w.readout({"device": T}).contains("turned 2 quarters"))
	_table(w, 1)
	_brick(0, 1, 0, 2, 1)
	_flip(w)
	_ok("step left: the other way -- the 1x2 at (0, 0)", _is_brick(0, 1, 0, 1, 2) and int(w.devices[T].turns) == 3)


func _group(w: MineWiring) -> void:
	print("group")
	_table(w)
	_brick(0, 1, 0, 2, 1)
	_brick(1, 2, 0, 1, 1)   # clutched on its top
	_flip(w)
	_ok("a brick clutched on the turned one turns too", _is_brick(1, 1, 0, 1, 2)
			and _is_brick(WiringTurns.turn_cell(Vector3i(1, 6, 0), Vector2i(1, 1), 1).x, 2, 1))
	_table(w)
	_brick(0, 1, 0, 4, 1)   # hanging two studs past its edge
	_flip(w)
	_ok("a 4x1 hanging past the edge turns about the same middle: the 1x4 at (1, 0)", _is_brick(1, 1, 0, 1, 4))
	# Riders: a 2x2 on it, a NOT gate (facing +x) and a wire on that.
	_table(w)
	_brick(0, 1, 0, 2, 2)
	var g := Vector3i(0, 6, 0)
	var cable := Vector3i(1, 6, 1)
	var ok_p := w.place_device(g, &"not_gate", false, false, 0) and w.place_cable(cable)
	w.tick()
	_flip(w)
	var g2 := WiringTurns.turn_cell(g, Vector2i(1, 1), 1)
	var c2 := WiringTurns.turn_cell(cable, Vector2i(1, 1), 1)
	_ok("a NOT gate on it rides to %s, facing +z now (%s)" % [g2, str(w.devices.get(g2, {}).get("facing", "-"))],
			ok_p and w.devices.has(g2) and not w.devices.has(g) and int(w.devices[g2].facing) == 2)
	_ok("a wire on it rides to %s" % c2, w.cables.has(c2) and not w.cables.has(cable))


func _swing(w: MineWiring) -> void:
	print("swing")
	_table(w, 2)
	_brick(0, 1, 0, 2, 1)
	_flip(w)
	_ok("swing right, on: a quarter out", _is_brick(1, 1, 0, 1, 2) and bool(w.devices[T].on))
	_flip(w)
	_ok("off: back home", _is_brick(0, 1, 0, 2, 1) and not bool(w.devices[T].on) and int(w.devices[T].turns) == 0)


func _stall(w: MineWiring) -> void:
	print("stall")
	_table(w)
	_brick(0, 1, 0, 2, 1)
	# Ground where the turned brick's second stud would go: (1, course 1, 1).
	for p in 3:
		_extra[Vector3i(1, 3 + p, 1)] = 4
	_flip(w)
	_ok("ground where it would go: stalled, nothing moved (%s)" % str(w.devices[T].get("stall", "")),
			_is_brick(0, 1, 0, 2, 1) and str(w.devices[T].get("stall", "")).contains("ground"))
	_ok("and it tries again each tick", w._live())
	for p in 3:
		_extra.erase(Vector3i(1, 3 + p, 1))
	w.tick()
	w.tick()
	_ok("the ground gone: it turns", _is_brick(1, 1, 0, 1, 2))
	_table(w)
	for k in 13:
		_brick(0, 1 + k, 0)
	_flip(w)
	_ok("13 bricks: stalled (%s)" % str(w.devices[T].get("stall", "")), _is_brick(0, 1, 0)
			and str(w.devices[T].get("stall", "")).contains("more than 12"))


func _held_empty_save(w: MineWiring) -> void:
	print("held, empty, save")
	_table(w)
	_brick(0, 1, 0, 2, 1)
	w.tick()
	_ok("the collapse's question: a brick on its top is held up", w.holds(PackedInt32Array([0, 3, 0, 2, 1, 5])))
	_ok("a brick on the ground beside it is not", not w.holds(PackedInt32Array([5, 0, 5, 1, 1, 5])))
	_table(w)
	_flip(w)
	_ok("with nothing on it, the lever still turns its disc", int(w.devices[T].get("turns", 0)) == 1)
	_table(w, 1)
	_brick(0, 1, 0, 2, 1)
	_flip(w)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(w.to_save()))
	w.restore(saved)
	_ok("its mode and how far it turned come back, no turn on loading (%s)" % w.readout({"device": T}),
			w.devices.has(T) and int(w.devices[T].setting) == 1 and int(w.devices[T].get("turns", 0)) == 3)


# --- the winch -----------------------------------------------------------------

const WINCH := Vector3i(0, 9, 0)
const WLEVER := Vector3i(0, 9, 1)


## A pillar (x 0, z 0..1, 3 courses), a winch on it facing +x (its rope down
## x = 1, z = 0), a lever beside it; travel `travel`.
func _winch_at(w: MineWiring, travel := 3) -> void:
	_fresh(w)
	for z in 2:
		for y in 9:
			_extra[Vector3i(0, y, z)] = 4
	w.place_device(WINCH, &"winch", false, false, 0, travel)
	w.place_device(WLEVER, &"lever")


func _ticks(w: MineWiring, n: int) -> void:
	for i in n:
		w.tick()


func _winch(w: MineWiring) -> void:
	print("winch")
	_winch_at(w)
	_brick(1, 0, 0)
	w.tick()
	_ok("a winch on a ledge, its rope down to a 1x1 on the ground: hooked (%s)" % w.readout({"device": WINCH}),
			w.devices.has(WINCH) and w.readout({"device": WINCH}).contains("hooked 1 bricks"))
	w.use_device(WLEVER)
	_ticks(w, 6)
	_ok("on, travel 3: up 3 courses, one at a time (up %d)" % int(w.devices[WINCH].get("raised", 0)),
			_is_brick(1, 3, 0) and not _is_brick(1, 0, 0) and int(w.devices[WINCH].raised) == 3)
	_ok("held up on its rope: the collapse leaves it", w.holds(PackedInt32Array([1, 9, 0, 1, 1, 5])))
	w.use_device(WLEVER)
	_ticks(w, 6)
	_ok("off: back down to the ground", _is_brick(1, 0, 0) and int(w.devices[WINCH].raised) == 0)
	# A portcullis: three stacked, hooked by the top one, lifted whole.
	_winch_at(w, 1)
	for k in 3:
		_brick(1, k, 0)
	w.use_device(WLEVER)
	_ticks(w, 3)
	_ok("a stack of 3 hooked by its top lifts whole, its bottom off the ground", _is_brick(1, 1, 0)
			and _is_brick(1, 3, 0) and not _is_brick(1, 0, 0))
	# A lamp on the lifted brick rides.
	_winch_at(w)
	_brick(1, 0, 0)
	var lamp := Vector3i(1, 3, 0)
	var placed := w.place_device(lamp, &"lamp")
	w.use_device(WLEVER)
	_ticks(w, 6)
	_ok("a lamp standing on the lifted brick rides up with it", placed and _is_brick(1, 3, 0) and w.devices.has(Vector3i(1, 12, 0)))
	# Ground over a 2x1's other stud: a course up, then stalled.
	_winch_at(w)
	_brick(1, 0, 0, 2, 1)
	for p in 3:
		_extra[Vector3i(2, 6 + p, 0)] = 4
	w.use_device(WLEVER)
	_ticks(w, 6)
	_ok("ground over its other stud: a course up, then stalled (%s)" % str(w.devices[WINCH].get("stall", "")),
			_is_brick(1, 1, 0, 2, 1) and int(w.devices[WINCH].raised) == 1 and str(w.devices[WINCH].stall).contains("ground"))
	_ok("and it keeps trying (live)", w._live())
	# The rope on the ground: nothing to lift.
	_winch_at(w)
	w.use_device(WLEVER)
	_ticks(w, 3)
	_ok("its rope on the ground: nothing to lift (%s)" % w.readout({"device": WINCH}),
			int(w.devices[WINCH].get("raised", 0)) == 0 and w.readout({"device": WINCH}).contains("nothing to lift"))
	# 13 clutched: stalled.
	_winch_at(w)
	for k in 13:
		_brick(1, k, 0)
	w.use_device(WLEVER)
	_ticks(w, 3)
	_ok("13 bricks clutched to the hook: stalled (%s)" % str(w.devices[WINCH].get("stall", "")),
			_is_brick(1, 0, 0) and str(w.devices[WINCH].get("stall", "")).contains("more than 12"))
	# RMB steps the travel; saved.
	_winch_at(w)
	w.use_device(WINCH)
	_ok("RMB: travel 3 -> 4", int(w.devices[WINCH].setting) == 4)
	_brick(1, 0, 0)
	w.use_device(WLEVER)
	_ticks(w, 6)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(w.to_save()))
	w.restore(saved)
	_ticks(w, 2)
	_ok("saved: travel 4, up 3 (wound in at its own course), no move on loading (up %d)" % int(w.devices[WINCH].get("raised", 0)),
			int(w.devices[WINCH].setting) == 4 and int(w.devices[WINCH].raised) == 3 and _is_brick(1, 3, 0))
