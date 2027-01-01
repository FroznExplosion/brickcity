extends SceneTree

## Wiring stage 1 (Docs/MineWiring.md 3.3, 4, 10): cable tiles, nets, lever,
## lamp -- the rules, on a ground of the probe's own (no terrain baked).
##
##     godot --headless --path . --script res://tools/probes/wiring_probe.gd
##
## What each group is for:
##   nets      touching cables are one net; a gap makes two; a run climbs or
##             drops a step of up to a brick and no more; a lamp between two
##             runs does not join them (devices never conduct).
##   power     a lever on drives its net to 15, the lamp at the far end lights
##             one tick later; off, it goes dark; a lever right beside a lamp
##             lights it with no cable; a cut run leaves the far lamp dark.
##   ground    a cable needs air and ground under it; filling its cell or
##             taking the ground away breaks it (check); a device the same.
##   hits      a shot at a cable's spot cuts it; a blast clears its radius.
##   rebuild   a cable laid floods only the nets it touched, not all of them.
##   save      to_save / restore give the same cables, devices, lever state
##             and lit lamps back.
##   items     the base pack has the cable, lever and lamp items.
## Stage 2 (Docs/MineWiring.md 14):
##   sensors   a button is on for a second; a pressure tile while someone
##             stands on it (and a moment after); a trip string pairs two
##             hooks facing each other, powers both while crossed, and does
##             not pair through ground or between hooks facing the same way.
##   gates     NOT, AND, OR, XOR, latch, delay (exact ticks), pulse (exact
##             length) on their back/left/right inputs; output only out of the
##             front; a NOT feeding its own back is a clock, not a hang; an OR
##             is a one-way joint.
##   wrench    the readout names the net's level and a gate's facing and
##             inputs; turning a gate moves its output.
## Stage 3 (Docs/MineWiring.md 15):
##   door      fills 2 studs x 14 plates (no cable in it), opens with power
##             from a side and shuts when it goes, RMB by hand, is not turned
##             by the wrench, breaks when the ground under it goes.
##   trapdoor  held by ground beside it over a pit (not in mid-air), opens
##             with power from a lever a step up.
##   observer  an edit or a cable in the stud it watches gives 15 out of its
##             back for exactly 2 ticks, nothing at its side, nothing for an
##             edit elsewhere; a load is not a change.
## Stage 3b (Docs/MineWiring.md 16):
##   gate tile a stack and a row of gate tiles is one group: a lever at one
##             opens all (passable), off shuts all; not in mid-air, but beside
##             another; one apart is its own group.
##   sequencer program [5, 5, 5]: 5 on, 5 off, 5 on, then off though its back
##             stays on; RMB picks the next program; it is saved.
##   display   shows the level beside it: 15 with the lever on, 0 off.
## The gaps after stage 4 (Docs/MineWiring.md 21-27):
##   creatures a creature's feet press a tile and cross a string as the
##             player's do; a dead or held one does not; a far one counts
##             where it was last (21).
##   gate tile a bridge of gate tiles hanging off one that stands falls
##             whole when that one's ground goes (check); taking the tile
##             that joins it drops the rest the next tick, not the one on
##             ground; a stack on a hanging tile goes with it (24).
##   cave light wires laid with a light source take its levels per cell
##             (dark under a roof, 15 in the open), drawn by the SKY_LIT wire
##             shader with per-instance data; an edit asks the cells near it
##             again; a device's glow and alpha change on a sky-lit copy as on
##             its StandardMaterial3D (22).
##   lamps     of 12 lit lamps only the 4 nearest the eye (the cap) hang a
##             real light, from a pool; the eye moved, the nearest change; a
##             lamp gone dark gives its light up; Off (0) hangs none; no lamp
##             has a light of its own (23).
##   sequencer a program of its own (2 on, 3 off, 1 on) runs exactly so; it
##             is saved; RMB's preset step drops it; the panel shows its steps,
##             adds and takes one, sets a preset, and closes (25).
## Stage 4 (Docs/MineWiring.md 18), on placed bricks of the probe's own:
##   piston    facing up, a 2x2 placed brick rises a course and is still one
##             brick; a plain piston leaves it, a sticky one pulls it back
##             (with what is clutched on it); a stack of 3 clutched bricks
##             rides along, a brick only under an overhang does not; 12
##             move, 13 stall (and it tries again); generated ground on top
##             or over the head stalls; sideways the brick in its line is
##             pushed too and a cable left without ground breaks; a device in
##             the way stalls; power at its front does not count; 4 pushes
##             a tick, the fifth the next; laid facing up when looking down
##             (a gate not); the wrench's turn order; saved.
## Stage 7 (Docs/MineWiring.md 20):
##   wire brick a terrain material; a check over an edit finds wire bricks,
##             a wall of them carries a lever's power up and along to a lamp,
##             the wrench reads its net, one broken cuts the circuit, a wire
##             on its top joins it, saved.
##   links     a receiver 40 studs away follows its transmitter's channel;
##             another channel stays dark; RMB / shift+RMB step the two
##             colours; the readout names the channel; no latch beside its
##             own transmitter; the channel is saved.

var _pass := 0
var _fail := 0
## The probe's ground: plate cells that are solid. Flat at plate -1 and under,
## a raised step (3 plates, a brick) for x 20..25, z 3..9.
var _extra := {}
var _holes := {}
## Who stands where (feet, terrain frame): the sensors' bodies.
var _bodies: Array = []
## Placed bricks (stage 4): Vector3i(x, course, z) -> Vector4i(rx, rz, sx, sz).
var _placed := {}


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
	if y < 0:
		return 1
	if x >= 20 and x < 26 and z >= 3 and z < 10 and y < 3:
		return 1
	return 0


func _init() -> void:
	var w := MineWiring.new()
	w.solid_fn = _solid
	w.bodies_fn = func() -> Array: return _bodies
	w.rect_fn = _rect
	w.clear_fn = func(lo: Vector3i, hi: Vector3i) -> Dictionary: return _box_edit(lo, hi, 0)
	w.lay_fn = _box_edit
	w.mark_fn = _mark
	root.add_child(w)
	_nets(w)
	_power(w)
	_ground(w)
	_hits(w)
	_rebuild(w)
	_sensors(w)
	_gates(w)
	_wrench(w)
	_stage3(w)
	_stage3b(w)
	_stage4(w)
	_stage7(w)
	_save(w)
	_save2(w)
	_gaps(w)
	_items()
	w.queue_free()
	print("WIRING-PROBE %s (%d ok, %d fail)" % ["PASS" if _fail == 0 else "FAIL", _pass, _fail])
	quit(0 if _fail == 0 else 1)


func _line(w: MineWiring, x0: int, x1: int, y: int, z: int) -> void:
	for x in range(x0, x1 + 1):
		w.place_cable(Vector3i(x, y, z))


func _nets(w: MineWiring) -> void:
	print("nets")
	w.clear()
	_line(w, 0, 5, 0, 0)
	w.tick()
	_ok("six touching cables are one net", w.nets.size() == 1 and w.nets.values()[0].cells.size() == 6)
	_line(w, 0, 5, 0, 2)
	w.tick()
	_ok("a run two studs away is a net of its own", w.nets.size() == 2)
	w.remove_cable(Vector3i(3, 0, 0))
	w.tick()
	_ok("a cable taken out of a run makes two nets", w.nets.size() == 3)
	# Climbing: x = 19 on the flat (plate 0), x = 20 on the step (plate 3).
	w.clear()
	w.place_cable(Vector3i(18, 0, 5))
	w.place_cable(Vector3i(19, 0, 5))
	w.place_cable(Vector3i(20, 3, 5))
	w.tick()
	_ok("a run climbs a brick's step", w.nets.size() == 1)
	w.clear()
	for y in 4:
		_extra[Vector3i(11, y, 5)] = true
	w.place_cable(Vector3i(10, 0, 5))
	w.place_cable(Vector3i(11, 4, 5))
	w.tick()
	_ok("but not a step of more than a brick", w.cables.size() == 2 and w.nets.size() == 2)
	_extra.clear()
	w.clear()
	_line(w, 0, 2, 0, 0)
	w.place_device(Vector3i(3, 0, 0), &"lamp")
	_line(w, 4, 6, 0, 0)
	w.tick()
	_ok("a lamp between two runs keeps them two nets", w.nets.size() == 2)


func _power(w: MineWiring) -> void:
	print("power")
	w.clear()
	var lever := Vector3i(-1, 0, 0)
	var lamp := Vector3i(8, 0, 0)
	w.place_device(lever, &"lever")
	_line(w, 0, 7, 0, 0)
	w.place_device(lamp, &"lamp")
	w.tick()
	_ok("lever off: the lamp is dark", not w.is_lit(lamp) and w.level_at(Vector3i(4, 0, 0)) == 0)
	w.use_device(lever)
	w.tick()
	_ok("lever on: the net is 15 and the lamp lit one tick later", w.is_lit(lamp)
			and w.level_at(Vector3i(4, 0, 0)) == MineWiring.LEVEL_MAX)
	_ok("RMB on a lamp does nothing", not w.use_device(lamp))
	w.use_device(lever)
	w.tick()
	_ok("lever off again: dark", not w.is_lit(lamp))
	w.use_device(lever)
	w.remove_cable(Vector3i(5, 0, 0))
	w.tick()
	_ok("a cut run leaves the far lamp dark", not w.is_lit(lamp) and w.level_at(Vector3i(2, 0, 0)) == 15)
	w.clear()
	w.place_device(Vector3i(0, 0, 3), &"lever", true)
	w.place_device(Vector3i(1, 0, 3), &"lamp")
	w.tick()
	_ok("a lever right beside a lamp lights it, no cable", w.is_lit(Vector3i(1, 0, 3)))
	# The lamp lights on the step's top, the run climbing to it.
	w.clear()
	w.place_device(Vector3i(17, 0, 8), &"lever", true)
	_line(w, 18, 19, 0, 8)
	w.place_cable(Vector3i(20, 3, 8))
	w.place_device(Vector3i(21, 3, 8), &"lamp")
	w.tick()
	_ok("power climbs the step to a lamp up there", w.is_lit(Vector3i(21, 3, 8)))


func _ground(w: MineWiring) -> void:
	print("ground")
	w.clear()
	_ok("no cable in mid-air", not w.place_cable(Vector3i(0, 4, 0)))
	_ok("no cable inside the ground", not w.place_cable(Vector3i(0, -1, 0)))
	_ok("a cable on the ground", w.place_cable(Vector3i(0, 0, 0)))
	_ok("not two in one cell", not w.place_cable(Vector3i(0, 0, 0)))
	_ok("no device on a cable", not w.place_device(Vector3i(0, 0, 0), &"lamp"))
	_ok("a lamp on the ground", w.place_device(Vector3i(2, 0, 0), &"lamp"))
	_ok("no cable inside a lamp's height", not w.place_cable(Vector3i(2, 1, 0)))
	_extra[Vector3i(0, 0, 0)] = true
	var gone := w.check(Vector3i(0, 0, 0), Vector3i(0, 0, 0))
	_ok("ground put into a cable's cell breaks it", gone == 1 and not w.cables.has(Vector3i(0, 0, 0)))
	_extra.clear()
	_holes[Vector3i(2, -1, 0)] = true
	w.check(Vector3i(2, -1, 0), Vector3i(2, -1, 0))
	_ok("the ground under a lamp gone: the lamp breaks", not w.devices.has(Vector3i(2, 0, 0)))
	_holes.clear()
	w.place_cable(Vector3i(5, 0, 0))
	_holes[Vector3i(5, -1, 0)] = true
	w.check(Vector3i(40, -1, 40), Vector3i(41, -1, 41))
	_ok("a check of a box far away leaves it alone", w.cables.has(Vector3i(5, 0, 0)))
	w.check()
	_ok("a whole check finds it", not w.cables.has(Vector3i(5, 0, 0)))
	_holes.clear()


func _hits(w: MineWiring) -> void:
	print("hits")
	w.clear()
	_line(w, 0, 9, 0, 0)
	w.tick()
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	# The bullet hits the ground's top under the cable: y = 0.
	_ok("a shot at a cable's spot cuts it", w.shot(Vector3(4.5 * stud, 0.0, 0.5 * stud))
			and not w.cables.has(Vector3i(4, 0, 0)))
	_ok("a shot beside the run hits nothing", not w.shot(Vector3(4.5 * stud, 0.0, 3.5 * stud)))
	w.tick()
	_ok("the cut made two nets", w.nets.size() == 2)
	var n := w.blast(Vector3(8.5 * stud, plate, 0.5 * stud), stud * 1.2)
	_ok("a blast clears what is in its radius (%d)" % n, n >= 2 and not w.cables.has(Vector3i(8, 0, 0))
			and w.cables.has(Vector3i(0, 0, 0)))


func _rebuild(w: MineWiring) -> void:
	print("rebuild")
	w.clear()
	for z in 10:
		_line(w, 0, 17, 0, z * 2)
	w.tick()
	_ok("ten runs, ten nets", w.nets.size() == 10)
	_ok("one cable laid", w.place_cable(Vector3i(18, 0, 0)))
	w.tick()
	_ok("and it floods only its own net (%d cells, not 181)" % w.last_flooded, w.last_flooded == 19)


func _save(w: MineWiring) -> void:
	print("save")
	w.clear()
	w.place_device(Vector3i(-1, 0, 0), &"lever", true)
	_line(w, 0, 4, 0, 0)
	w.place_device(Vector3i(5, 0, 0), &"lamp")
	w.place_device(Vector3i(0, 0, 4), &"lever", false)
	w.tick()
	var saved: Variant = JSON.parse_string(JSON.stringify(w.to_save()))
	var w2 := MineWiring.new()
	w2.solid_fn = _solid
	root.add_child(w2)
	w2.restore(saved)
	_ok("restored: 5 cables, 3 devices", w2.cables.size() == 5 and w2.devices.size() == 3)
	_ok("restored: the lever on, the lamp lit", bool(w2.devices[Vector3i(-1, 0, 0)].on) and w2.is_lit(Vector3i(5, 0, 0)))
	_ok("restored: the other lever off", not bool(w2.devices[Vector3i(0, 0, 4)].on))
	w2.queue_free()


func _ticks(w: MineWiring, n: int) -> void:
	for i in n:
		w.tick()


func _sensors(w: MineWiring) -> void:
	print("sensors")
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	w.clear()
	w.place_device(Vector3i(0, 0, 30), &"button")
	w.place_device(Vector3i(1, 0, 30), &"lamp")
	w.tick()
	_ok("button: dark before", not w.is_lit(Vector3i(1, 0, 30)))
	w.use_device(Vector3i(0, 0, 30))
	w.tick()
	_ok("pressed: the lamp lit", w.is_lit(Vector3i(1, 0, 30)))
	var on := 1
	for i in 15:
		w.tick()
		if w.is_lit(Vector3i(1, 0, 30)):
			on += 1
	_ok("on for a second, then off (%d ticks)" % on, on == MineWiring.BUTTON_TICKS and not w.is_lit(Vector3i(1, 0, 30)))
	# Pressure tile.
	w.clear()
	_ok("a pressure tile on the ground", w.place_device(Vector3i(0, 0, 20), &"pressure_tile"))
	_ok("no cable on top of a pressure tile (a device is not ground)", not w.place_cable(Vector3i(0, 1, 20)))
	w.place_device(Vector3i(1, 0, 20), &"lamp")
	_bodies = [Vector3(0.5 * stud, plate, 20.5 * stud)]
	w.tick()
	_ok("someone on the tile: the lamp lit", w.is_lit(Vector3i(1, 0, 20)))
	_bodies = [Vector3(5.5 * stud, 0.0, 20.5 * stud)]
	w.tick()
	_ok("stepped off: still lit a moment", w.is_lit(Vector3i(1, 0, 20)))
	_ticks(w, MineWiring.SENSOR_HOLD + 1)
	_ok("then dark", not w.is_lit(Vector3i(1, 0, 20)))
	_bodies = [Vector3(0.5 * stud, plate + 1.5, 20.5 * stud)]
	_ticks(w, 2)
	_ok("someone flying over it does not press it", not w.is_lit(Vector3i(1, 0, 20)))
	_bodies = []
	# Trip string.
	w.clear()
	var a := Vector3i(0, 0, 10)
	var b := Vector3i(8, 0, 10)
	w.place_device(a, &"trip_hook", false, false, 0)
	w.place_device(b, &"trip_hook", false, false, 1)
	w.place_device(Vector3i(0, 0, 11), &"lamp")
	w.tick()
	_ok("two hooks facing each other 8 studs apart pair", w.pairs.get(a, Vector3i.ZERO) == b and w.pairs.get(b, Vector3i.ZERO) == a)
	_ok("nobody there: dark", not w.is_lit(Vector3i(0, 0, 11)))
	_bodies = [Vector3(4.5 * stud, 0.0, 10.5 * stud)]
	w.tick()
	_ok("someone across the string: both hooks on, the lamp lit", w.is_lit(Vector3i(0, 0, 11))
			and w.output_of(a) == 15 and w.output_of(b) == 15)
	_bodies = [Vector3(4.5 * stud, 0.0, 14.5 * stud)]
	_ticks(w, MineWiring.SENSOR_HOLD + 1)
	_ok("walked past: dark again", not w.is_lit(Vector3i(0, 0, 11)))
	_bodies = [Vector3(4.5 * stud, 3.0, 10.5 * stud)]
	_ticks(w, 2)
	_ok("someone far over the string does not trip it", not w.is_lit(Vector3i(0, 0, 11)))
	_bodies = []
	_extra[Vector3i(4, 1, 10)] = true
	w.check()
	w.tick()
	_ok("ground put across the line: no string", not w.pairs.has(a))
	_extra.clear()
	w.check()
	w.tick()
	_ok("taken away: the string again", w.pairs.has(a))
	w.use_device(b, "turn")
	w.tick()
	_ok("one hook turned away: no string", not w.pairs.has(a))
	w.clear()
	w.place_device(Vector3i(0, 0, 10), &"trip_hook", false, false, 0)
	w.place_device(Vector3i(13, 0, 10), &"trip_hook", false, false, 1)
	w.tick()
	_ok("13 studs apart: too far", w.pairs.is_empty())


## A gate at `g` facing +x, levers or lamps round it.
func _gates(w: MineWiring) -> void:
	print("gates")
	# NOT: lever -> cable -> NOT -> lamp; a lamp at the gate's left stays dark.
	w.clear()
	var lever := Vector3i(8, 0, 0)
	w.place_device(lever, &"lever")
	w.place_cable(Vector3i(9, 0, 0))
	var g := Vector3i(10, 0, 0)
	w.place_device(g, &"not_gate", false, false, 0)
	w.place_device(Vector3i(11, 0, 0), &"lamp")
	w.place_device(Vector3i(10, 0, -1), &"lamp")
	_ticks(w, 2)
	_ok("NOT: lever off, the lamp at its front lit", w.is_lit(Vector3i(11, 0, 0)))
	_ok("but not the lamp at its side (output only out of the front)", not w.is_lit(Vector3i(10, 0, -1)))
	w.use_device(lever)
	_ticks(w, 2)
	_ok("NOT: lever on, dark", not w.is_lit(Vector3i(11, 0, 0)))
	w.use_device(g, "turn")
	w.use_device(lever)
	_ticks(w, 3)
	_ok("turned to face +z: its output moved off the old lamp", not w.is_lit(Vector3i(11, 0, 0))
			and int(w.devices[g].facing) == 2)
	# Two-input gates: levers at the left (-z) and right (+z) of a gate facing +x.
	for t in [["and_gate", [false, true, false, false]], ["or_gate", [false, true, true, true]],
			["xor_gate", [false, false, true, true]]]:
		w.clear()
		var gg := Vector3i(20, 0, 0)
		var left := Vector3i(20, 0, -1)
		var right := Vector3i(20, 0, 1)
		w.place_device(gg, StringName(t[0]), false, false, 0)
		w.place_device(left, &"lever")
		w.place_device(right, &"lever")
		w.place_device(Vector3i(21, 0, 0), &"lamp")
		var want: Array = t[1]
		var got: Array = []
		# both on, both off, left only, right only
		for case in [[true, true], [false, false], [true, false], [false, true]]:
			w.devices[left].on = case[0]
			w.devices[right].on = case[1]
			_ticks(w, 3)
			got.append(w.is_lit(Vector3i(21, 0, 0)))
		# want is [off/off? ...] reorder to the cases' order
		var expect: Array = [want[1], want[0], want[2], want[3]]
		_ok("%s: both on %s, both off %s, left %s, right %s" % [t[0], got[0], got[1], got[2], got[3]], got == expect)
	# Latch: left sets, right resets, it remembers.
	w.clear()
	var lg := Vector3i(40, 0, 0)
	w.place_device(lg, &"latch", false, false, 0)
	w.place_device(Vector3i(40, 0, -1), &"button")
	w.place_device(Vector3i(40, 0, 1), &"button")
	w.place_device(Vector3i(41, 0, 0), &"lamp")
	_ticks(w, 2)
	_ok("latch: dark at first", not w.is_lit(Vector3i(41, 0, 0)))
	w.use_device(Vector3i(40, 0, -1))
	_ticks(w, 15)
	_ok("set by the left, remembered after the button is off", w.is_lit(Vector3i(41, 0, 0)))
	w.use_device(Vector3i(40, 0, 1))
	_ticks(w, 15)
	_ok("reset by the right", not w.is_lit(Vector3i(41, 0, 0)))
	# Delay of 3 ticks.
	w.clear()
	var dg := Vector3i(50, 0, 0)
	w.place_device(Vector3i(49, 0, 0), &"lever")
	w.place_device(dg, &"delay", false, false, 0, 3)
	_ticks(w, 2)
	w.use_device(Vector3i(49, 0, 0))
	var first := -1
	for i in 10:
		w.tick()
		if first < 0 and w.output_of(dg) > 0:
			first = i + 1
	_ok("delay 3: the output turns on in the 4th tick (3 + its own) -- %d" % first, first == 4)
	w.use_device(dg)
	_ok("RMB steps it: 4", int(w.devices[dg].setting) == 4)
	# Pulse of 5 ticks.
	w.clear()
	var pg := Vector3i(60, 0, 0)
	w.place_device(Vector3i(59, 0, 0), &"lever")
	w.place_device(pg, &"pulse", false, false, 0, 5)
	_ticks(w, 2)
	w.use_device(Vector3i(59, 0, 0))
	var n_on := 0
	for i in 20:
		w.tick()
		if w.output_of(pg) > 0:
			n_on += 1
	_ok("pulse 5: on for exactly 5 ticks though its back stays on (%d)" % n_on, n_on == 5)
	# A clock: a NOT whose front cable runs round to its back.
	w.clear()
	var cg := Vector3i(70, 0, 0)
	w.place_device(cg, &"not_gate", false, false, 0)
	for c in [Vector3i(71, 0, 0), Vector3i(71, 0, 2), Vector3i(71, 0, 1), Vector3i(70, 0, 2),
			Vector3i(69, 0, 2), Vector3i(69, 0, 1), Vector3i(69, 0, 0)]:
		w.place_cable(c)
	var flips := 0
	var last := w.output_of(cg)
	for i in 20:
		w.tick()
		if w.output_of(cg) != last:
			flips += 1
			last = w.output_of(cg)
	_ok("a NOT feeding its own back is a clock (%d flips in 20 ticks)" % flips, flips >= 8)
	# An OR is a one-way joint: a lever at its front does not reach its back.
	w.clear()
	w.place_device(Vector3i(80, 0, 0), &"or_gate", false, false, 0)
	w.place_device(Vector3i(81, 0, 0), &"lever", true)
	w.place_device(Vector3i(79, 0, 0), &"lamp")
	_ticks(w, 3)
	_ok("a lever at an OR's front does not light the lamp at its back", not w.is_lit(Vector3i(79, 0, 0)))


func _wrench(w: MineWiring) -> void:
	print("wrench")
	w.clear()
	w.place_device(Vector3i(-1, 0, 0), &"lever", true)
	_line(w, 0, 3, 0, 0)
	w.place_device(Vector3i(4, 0, 0), &"and_gate", false, false, 0)
	_ticks(w, 2)
	var t := w.readout({"cable": Vector3i(1, 0, 0)})
	_ok("cable readout: level, cables, devices (%s)" % t, t.contains("level 15") and t.contains("4 wires")
			and t.contains("2 devices"))
	var gt := w.readout({"device": Vector3i(4, 0, 0)})
	_ok("gate readout: facing and inputs (%s)" % gt, gt.contains("faces +x") and gt.contains("back 15"))
	_ok("nothing looked at: no readout", w.readout({}) == "")


func _stage3(w: MineWiring) -> void:
	print("doors and observers")
	w.clear()
	var door := Vector3i(0, 0, 50)
	_ok("a door on the ground", w.place_device(door, &"door", false, false, 0))
	_ok("it fills its second stud to its top", w._device_at(Vector3i(0, 13, 51)) == door
			and w._device_at(Vector3i(0, 14, 51)) == null)
	_ok("no cable inside it", not w.place_cable(Vector3i(0, 0, 51)))
	w.place_device(Vector3i(-1, 0, 50), &"lever")
	w.tick()
	_ok("shut while nothing powers it", not w.is_open(door))
	w.use_device(Vector3i(-1, 0, 50))
	w.tick()
	_ok("the lever on: open", w.is_open(door))
	w.use_device(Vector3i(-1, 0, 50))
	w.tick()
	_ok("the lever off: shut", not w.is_open(door))
	_ok("RMB opens it by hand", w.use_device(door) and w.is_open(door))
	w.tick()
	_ok("and it stays open with no power change", w.is_open(door))
	_ok("the wrench does not turn a door", not w.use_device(door, "turn"))
	_holes[Vector3i(0, -1, 51)] = true
	w.check(Vector3i(0, -1, 51), Vector3i(0, -1, 51))
	_ok("the ground under its second stud gone: it breaks", not w.devices.has(door)
			and w._device_at(Vector3i(0, 5, 50)) == null)
	_holes.clear()
	# Trapdoor over a pit 4 plates deep.
	w.clear()
	for x in [10, 11]:
		for z in [50, 51]:
			for y in range(-4, 0):
				_holes[Vector3i(x, y, z)] = true
	var trap := Vector3i(10, -1, 50)
	_ok("no trapdoor in mid-air", not w.place_device(Vector3i(30, 3, 50), &"trapdoor", false, false, 0))
	_ok("a trapdoor over the pit, held by the ground beside it", w.place_device(trap, &"trapdoor", false, false, 0))
	w.place_device(Vector3i(12, 0, 50), &"lever")
	w.tick()
	_ok("shut", not w.is_open(trap))
	w.use_device(Vector3i(12, 0, 50))
	w.tick()
	_ok("a lever a step up beside it: open", w.is_open(trap))
	_holes.clear()
	# Observer: watches (21, 0..2, 50), its back at 19.
	w.clear()
	var ob := Vector3i(20, 0, 50)
	w.place_device(ob, &"observer", false, false, 0)
	w.place_device(Vector3i(19, 0, 50), &"lamp")
	w.place_device(Vector3i(20, 0, 51), &"lamp")
	_ticks(w, 3)
	_ok("nothing changed: dark", not w.is_lit(Vector3i(19, 0, 50)))
	_extra[Vector3i(21, 0, 50)] = true
	w.check(Vector3i(21, 0, 50), Vector3i(21, 0, 50))
	var lit := 0
	var side := false
	for i in 6:
		w.tick()
		if w.is_lit(Vector3i(19, 0, 50)):
			lit += 1
		side = side or w.is_lit(Vector3i(20, 0, 51))
	_ok("ground put in the stud it watches: its back lit for exactly 2 ticks (%d)" % lit, lit == 2)
	_ok("nothing out of its side", not side)
	_extra.clear()
	w.check(Vector3i(21, 0, 50), Vector3i(21, 0, 50))
	_ticks(w, 4)
	w.check(Vector3i(25, 0, 50), Vector3i(25, 0, 50))
	w.tick()
	_ok("an edit elsewhere: nothing", not w.is_lit(Vector3i(19, 0, 50)))
	w.place_cable(Vector3i(21, 0, 50))
	w.tick()
	_ok("a cable laid in front of it: a pulse", w.is_lit(Vector3i(19, 0, 50)))
	_ticks(w, 4)
	var saved: Variant = JSON.parse_string(JSON.stringify(w.to_save()))
	var w2 := MineWiring.new()
	w2.solid_fn = _solid
	root.add_child(w2)
	w2.restore(saved)
	_ticks(w2, 2)
	_ok("loaded again: the observer faces +x and does not fire for the load", int(w2.devices[ob].facing) == 0
			and not w2.is_lit(Vector3i(19, 0, 50)))
	w2.queue_free()


func _stage3b(w: MineWiring) -> void:
	print("gate tiles, sequencer, number display")
	w.clear()
	var lever := Vector3i(-1, 0, 60)
	w.place_device(lever, &"lever")
	var tiles: Array[Vector3i] = [Vector3i(0, 0, 60), Vector3i(0, 3, 60), Vector3i(1, 0, 60), Vector3i(1, 3, 60), Vector3i(2, 3, 60)]
	var all_in := true
	for t in tiles:
		all_in = all_in and w.place_device(t, &"gate_tile")
	_ok("gate tiles: on ground, stacked, and one held only beside another", all_in)
	_ok("not in mid-air", not w.place_device(Vector3i(6, 4, 60), &"gate_tile"))
	w.place_device(Vector3i(4, 0, 60), &"gate_tile")
	w.tick()
	var shut := true
	for t in tiles:
		shut = shut and not w.is_open(t)
	_ok("unpowered: all solid", shut)
	w.use_device(lever)
	w.tick()
	var open := true
	for t in tiles:
		open = open and w.is_open(t)
	_ok("a lever at one: the whole group open", open)
	_ok("a tile one stud apart is its own group: still solid", not w.is_open(Vector3i(4, 0, 60)))
	w.use_device(lever)
	w.tick()
	_ok("the lever off: all solid again", not w.is_open(Vector3i(2, 3, 60)))
	# Sequencer [5, 5, 5].
	w.clear()
	var sq := Vector3i(10, 0, 60)
	w.place_device(Vector3i(9, 0, 60), &"lever")
	w.place_device(sq, &"sequencer", false, false, 0, 0)
	_ticks(w, 2)
	w.use_device(Vector3i(9, 0, 60))
	var pattern := ""
	for i in 20:
		w.tick()
		pattern += "1" if w.output_of(sq) > 0 else "0"
	_ok("program 5 on, 5 off, 5 on, then off with its back still on (%s)" % pattern,
			pattern == "11111000001111100000")
	w.use_device(sq)
	_ok("RMB picks the next program", int(w.devices[sq].setting) == 1)
	var saved: Variant = JSON.parse_string(JSON.stringify(w.to_save()))
	var w2 := MineWiring.new()
	w2.solid_fn = _solid
	root.add_child(w2)
	w2.restore(saved)
	_ok("its program comes back", int(w2.devices[sq].setting) == 1)
	w2.queue_free()
	# Number display.
	w.clear()
	var disp := Vector3i(20, 0, 60)
	w.place_device(Vector3i(19, 0, 60), &"lever")
	w.place_device(disp, &"number_display", false, false, 0)
	w.tick()
	_ok("display: 0 with the lever off", w.output_of(disp) == 0)
	w.use_device(Vector3i(19, 0, 60))
	w.tick()
	_ok("15 with it on", w.output_of(disp) == 15)
	var lab := (w.devices[disp].node as Node3D).get_node("Turn/Number") as Label3D
	_ok("printed on its front: \"%s\"" % lab.text, lab.text == "15")
	_ok("and it drives nothing (a lamp beside it stays dark)", w.place_device(Vector3i(20, 0, 62), &"lamp")
			and _tick_lit(w, Vector3i(20, 0, 62)) == false)


func _tick_lit(w: MineWiring, c: Vector3i) -> bool:
	w.tick()
	return w.is_lit(c)


func _save2(w: MineWiring) -> void:
	print("save (stage 2)")
	w.clear()
	w.place_device(Vector3i(0, 0, 0), &"delay", false, false, 2, 7)
	w.place_device(Vector3i(3, 0, 0), &"trip_hook", false, false, 3)
	var saved: Variant = JSON.parse_string(JSON.stringify(w.to_save()))
	var w2 := MineWiring.new()
	w2.solid_fn = _solid
	root.add_child(w2)
	w2.restore(saved)
	_ok("a delay's facing and ticks, a hook's facing come back", int(w2.devices[Vector3i(0, 0, 0)].facing) == 2
			and int(w2.devices[Vector3i(0, 0, 0)].setting) == 7 and int(w2.devices[Vector3i(3, 0, 0)].facing) == 3)
	w2.queue_free()


func _items() -> void:
	print("items")
	ItemCatalog.load_all(true)
	_ok("cable, lever, lamp are items", ItemCatalog.has(&"cable") and ItemCatalog.has(&"lever") and ItemCatalog.has(&"lamp"))
	var every := true
	for id in MineWiring.DEVICES:
		every = every and ItemCatalog.has(id) and ItemCatalog.kind(id) == "device"
	_ok("every device is an item of kind device, and the wrench", every and ItemCatalog.kind(&"wrench") == "wrench")
	_ok("in game it is called Wire, and the ore Wire ore (names decided 2026-11-26)", str(ItemCatalog.get_def(&"cable").name) == "Wire"
			and ItemCatalog.has(&"redstone_ore") and str(ItemCatalog.get_def(&"redstone_ore").name) == "Wire ore")
	_ok("the wire brick is a block item named Wire brick", ItemCatalog.has(&"wire_brick")
			and ItemCatalog.kind(&"wire_brick") == "block" and str(ItemCatalog.get_def(&"wire_brick").name) == "Wire brick"
			and int(ItemCatalog.get_def(&"wire_brick").material) == BrickTerrain.MAT_WIRE_BRICK)
	_ok("their kinds: wire, device", ItemCatalog.kind(&"cable") == "wire" and ItemCatalog.kind(&"lever") == "device")
	for id in [&"cable", &"lever", &"lamp", &"button", &"pressure_tile", &"trip_hook", &"and_gate", &"wrench", &"piston", &"sticky_piston", &"wire_transmitter", &"wire_receiver"]:
		var m := ItemIcons._model(ItemCatalog.get_def(id))
		_ok("%s has a model" % id, m != null and m.get_child(0).get_child_count() >= 2)
		m.free()


# --- stage 4: pistons, on the probe's own placed bricks --------------------

func _rect(x: int, course: int, z: int) -> Vector4i:
	return _placed.get(Vector3i(x, course, z), Vector4i())


## Any edit to a cell makes it ground again (BrickTerrain's set_edit).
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


## A placed brick sx x sz studs at course `course`, its low corner (x, z).
func _brick(x: int, course: int, z: int, sx: int, sz: int, mat := 5) -> void:
	var lo := Vector3i(x, course * 3, z)
	var hi := Vector3i(x + sx - 1, course * 3 + 2, z + sz - 1)
	_box_edit(lo, hi, mat)
	_mark(lo, hi, mat)


## Is there one whole placed brick sx x sz at (x, course, z)?
func _is_brick(x: int, course: int, z: int, sx: int, sz: int) -> bool:
	for bx in range(x, x + sx):
		for bz in range(z, z + sz):
			if _rect(bx, course, bz) != Vector4i(x, z, sx, sz):
				return false
			for p in 3:
				if _solid(bx, course * 3 + p, bz) == 0:
					return false
	return true


func _reset(w: MineWiring) -> void:
	w.clear()
	_extra.clear()
	_holes.clear()
	_placed.clear()


func _stage4(w: MineWiring) -> void:
	print("stage 4: pistons")
	var up := MineWiring.FACE_UP
	# Facing up: a 2x2 brick over it, a lever beside it.
	_reset(w)
	var p := Vector3i(40, 0, 80)
	var lev := Vector3i(39, 0, 80)
	_ok("a piston may face up", w.place_device(p, &"piston", false, false, up) and int(w.devices[p].facing) == up)
	_brick(40, 1, 80, 2, 2)
	w.place_device(lev, &"lever")
	w.tick()
	_ok("unpowered: in, the brick where it was", not bool(w.devices[p].on) and _is_brick(40, 1, 80, 2, 2))
	w.use_device(lev)
	w.tick()
	_ok("powered: out, the brick a course up and still one 2x2 brick", bool(w.devices[p].on)
			and _is_brick(40, 2, 80, 2, 2) and _solid(40, 3, 80) == 0 and _solid(41, 5, 81) == 0)
	_ok("the wrench readout says it is out", w.readout({"device": p}).contains("extended"))
	w.use_device(lev)
	w.tick()
	_ok("off: a plain piston comes in and leaves the brick", not bool(w.devices[p].on) and _is_brick(40, 2, 80, 2, 2))
	# A stack of 3 clutched on each other, offset: all ride up; a brick under
	# the overhang (not on a group brick's top) stays.
	_reset(w)
	w.place_device(p, &"piston", false, false, up)
	w.place_device(lev, &"lever")
	_brick(40, 1, 80, 2, 2)
	_brick(41, 2, 80, 2, 1)
	_brick(42, 3, 80, 1, 1)
	_brick(42, 1, 80, 1, 1)
	w.use_device(lev)
	w.tick()
	_ok("a stack of 3 clutched on each other rides up", _is_brick(40, 2, 80, 2, 2) and _is_brick(41, 3, 80, 2, 1)
			and _is_brick(42, 4, 80, 1, 1))
	_ok("the brick under the overhang stays", _is_brick(42, 1, 80, 1, 1))
	# The collapse may hand back a stack's top brick as a group of its own:
	# held all the same, since it is clutched in a chain down to the head; a
	# brick on the ground beside is not.
	_ok("a group of only the stack's top brick is held by the piston", w.holds(PackedInt32Array([42, 12, 80, 1, 1, 5])))
	_brick(50, 0, 80, 1, 1)
	_ok("a brick not on the piston's chain is not", not w.holds(PackedInt32Array([50, 0, 80, 1, 1, 5])))
	# The limit: 12 move, 13 stall (and it tries again each tick).
	for n in [12, 13]:
		_reset(w)
		w.place_device(p, &"piston", false, false, up)
		w.place_device(lev, &"lever")
		for k in n:
			_brick(40, 1 + k, 80, 1, 1)
		w.use_device(lev)
		w.tick()
		if n == 12:
			_ok("12 bricks: pushed", bool(w.devices[p].on) and _is_brick(40, 13, 80, 1, 1) and _solid(40, 3, 80) == 0)
		else:
			_ok("13 bricks: stalled, nothing moved (%s)" % w.last_stall, not bool(w.devices[p].on)
					and _is_brick(40, 1, 80, 1, 1) and w.last_stall.contains("more than"))
			_ok("and it tries again each tick", w._live())
	# Generated ground: on top of the brick, or right over the piston.
	_reset(w)
	w.place_device(p, &"piston", false, false, up)
	w.place_device(lev, &"lever")
	_brick(40, 1, 80, 1, 1)
	for y in range(6, 9):
		_extra[Vector3i(40, y, 80)] = true
	w.use_device(lev)
	w.tick()
	_ok("generated ground on the brick's top stalls it (%s)" % w.last_stall, not bool(w.devices[p].on)
			and _is_brick(40, 1, 80, 1, 1) and w.last_stall.contains("ground"))
	_reset(w)
	w.place_device(p, &"piston", false, false, up)
	w.place_device(lev, &"lever")
	for y in range(3, 6):
		_extra[Vector3i(40, y, 80)] = true
	w.use_device(lev)
	w.tick()
	_ok("generated ground over the head stalls it (%s)" % w.last_stall, not bool(w.devices[p].on)
			and w.last_stall.contains("ground in front"))
	# Nothing in front: the head goes out into the air.
	_reset(w)
	w.place_device(p, &"piston", false, false, up)
	w.place_device(lev, &"lever", true)
	w.tick()
	_ok("nothing over it: out all the same", bool(w.devices[p].on))
	# Sideways (+x): the brick a stud over, the one in its line too; a cable
	# on the brick's top is left without ground and breaks.
	_reset(w)
	var sp := Vector3i(60, 0, 80)
	var slev := Vector3i(59, 0, 80)
	w.place_device(sp, &"piston", false, false, 0)
	_brick(61, 0, 80, 2, 1)
	_brick(63, 0, 80, 1, 1)
	w.place_cable(Vector3i(61, 3, 80))
	w.place_device(slev, &"lever")
	w.use_device(slev)
	w.tick()
	_ok("sideways: the 2x1 a stud over, the brick in its line pushed too", bool(w.devices[sp].on)
			and _is_brick(62, 0, 80, 2, 1) and _is_brick(64, 0, 80, 1, 1) and _solid(61, 0, 80) == 0)
	_ok("the wire on the pushed brick's top rode along", not w.cables.has(Vector3i(61, 3, 80))
			and w.cables.has(Vector3i(62, 3, 80)))
	# A lamp in the way stalls it.
	_reset(w)
	w.place_device(sp, &"piston", false, false, 0)
	_brick(61, 0, 80, 1, 1)
	w.place_device(Vector3i(62, 0, 80), &"lamp")
	w.place_device(slev, &"lever", true)
	w.tick()
	_ok("a device in the way stalls it (%s)" % w.last_stall, not bool(w.devices[sp].on) and _is_brick(61, 0, 80, 1, 1)
			and w.last_stall.contains("device"))
	# Power at its front (the head's side) does not count.
	_reset(w)
	w.place_device(sp, &"piston", false, false, 1)   # faces -x: its front is x 59
	w.place_device(slev, &"lever", true)
	w.tick()
	_ok("a lever at its front does not power it", not bool(w.devices[sp].on))
	# Sticky: pushed out, pulled back with the brick clutched on it.
	_reset(w)
	w.place_device(sp, &"sticky_piston", false, false, 0)
	_brick(61, 0, 80, 1, 1)
	_brick(61, 1, 80, 1, 1)
	w.place_device(slev, &"lever")
	w.use_device(slev)
	w.tick()
	_ok("sticky: pushed out", _is_brick(62, 0, 80, 1, 1) and _is_brick(62, 1, 80, 1, 1))
	w.use_device(slev)
	w.tick()
	_ok("power off: pulled back, the brick on it too", not bool(w.devices[sp].on)
			and _is_brick(61, 0, 80, 1, 1) and _is_brick(61, 1, 80, 1, 1) and _solid(62, 0, 80) == 0)
	# A sticky one facing up pulls down.
	_reset(w)
	w.place_device(p, &"sticky_piston", false, false, up)
	_brick(40, 1, 80, 2, 1)
	w.place_device(lev, &"lever")
	w.use_device(lev)
	w.tick()
	w.use_device(lev)
	w.tick()
	_ok("sticky, facing up: up and back down", not bool(w.devices[p].on) and _is_brick(40, 1, 80, 2, 1)
			and _solid(40, 6, 80) == 0)
	# At most 4 pushes a tick: five pistons on one lever.
	_reset(w)
	w.place_device(Vector3i(70, 0, 100), &"lever")
	for k in 5:
		w.place_cable(Vector3i(71, 0, 100 + k))
		w.place_device(Vector3i(72, 0, 100 + k), &"piston", false, false, 0)
		_brick(73, 0, 100 + k, 1, 1)
	w.tick()
	w.use_device(Vector3i(70, 0, 100))
	w.tick()
	var out := 0
	for k in 5:
		out += 1 if bool(w.devices[Vector3i(72, 0, 100 + k)].on) else 0
	_ok("five pistons, one lever: 4 push this tick (%d)" % out, out == 4)
	w.tick()
	out = 0
	for k in 5:
		out += 1 if _is_brick(74, 0, 100 + k, 1, 1) else 0
	_ok("the fifth the next (%d bricks moved)" % out, out == 5)
	# Laying and turning: looking steeply down gives up (a gate never); the
	# wrench turns +x, +z, -x, -z, up, +x; not while out.
	_ok("looking steeply down lays a piston facing up, a gate not",
			MineWiring.facing_for(&"piston", Vector3(0.1, -0.95, 0.1)) == up
			and MineWiring.facing_for(&"not_gate", Vector3(0.1, -0.95, 0.1)) != up
			and MineWiring.facing_for(&"piston", Vector3(1, -0.3, 0)) == 0)
	_reset(w)
	w.place_device(sp, &"piston", false, false, 3)
	w.use_device(sp, "turn")
	var f1 := int(w.devices[sp].facing)
	w.use_device(sp, "turn")
	_ok("the wrench turns -z to up, up to +x (%d, %d)" % [f1, int(w.devices[sp].facing)], f1 == up
			and int(w.devices[sp].facing) == 0)
	# What stands on a moved brick rides: a lever and a wire on a brick a
	# piston lifts go up a course with it, and still work.
	_reset(w)
	w.place_device(p, &"piston", false, false, up)
	w.place_device(lev, &"lever")
	_brick(40, 1, 80, 3, 1)
	var rider := Vector3i(40, 6, 80)
	var rlev := Vector3i(42, 6, 80)
	w.place_device(rider, &"lamp")
	w.place_cable(Vector3i(41, 6, 80))
	w.place_device(rlev, &"lever")
	w.use_device(lev)
	w.tick()
	var up3 := Vector3i(0, 3, 0)
	_ok("a lamp, a wire and a lever on the lifted brick ride up a course", _is_brick(40, 2, 80, 3, 1)
			and w.devices.has(rider + up3) and not w.devices.has(rider) and w.devices.has(rlev + up3)
			and w.cables.has(Vector3i(41, 9, 80)) and not w.cables.has(Vector3i(41, 6, 80)))
	w.use_device(rlev + up3)
	_ticks(w, 2)
	_ok("and still work there: the lever lights the lamp through the wire", w.is_lit(rider + up3))
	# An out head fills its stud: no wire, no device, no block there.
	_reset(w)
	w.place_device(sp, &"piston", false, false, 0)
	w.place_device(slev, &"lever", true)
	w.tick()
	_ok("an out head's stud takes no wire, no device, no block", bool(w.devices[sp].on)
			and not w.can_place_cable(Vector3i(61, 0, 80)) and not w.can_place_device(Vector3i(61, 0, 80), &"lamp")
			and w.overlaps(AABB(Vector3(61 * 0.35, 0.0, 80 * 0.35), Vector3(0.35, 0.42, 0.35))))
	# Sand (generated, loose) a course deep moves as a 1x1 and stays loose;
	# sand only part of a course is ground: it stalls.
	_reset(w)
	w.place_device(sp, &"piston", false, false, 0)
	for y in 3:
		_extra[Vector3i(61, y, 80)] = BrickTerrain.MAT_SAND
	w.place_device(slev, &"lever", true)
	w.tick()
	_ok("a course of sand pushed a stud over, still sand, still loose (not placed)", bool(w.devices[sp].on)
			and _solid(61, 0, 80) == 0 and _solid(62, 2, 80) == BrickTerrain.MAT_SAND and _rect(62, 0, 80) == Vector4i())
	_reset(w)
	w.place_device(sp, &"piston", false, false, 0)
	_extra[Vector3i(61, 0, 80)] = BrickTerrain.MAT_SAND
	_extra[Vector3i(61, 1, 80)] = true
	w.place_device(slev, &"lever", true)
	w.tick()
	_ok("sand under stone in one course: ground, it stalls", not bool(w.devices[sp].on))
	# A sideways move hops over studs, slides on smooth tiles (road).
	_reset(w)
	_brick(61, 0, 80, 1, 1)
	var b1 := w.brick_at(Vector3i(61, 0, 80))
	var hop_stone := w.hops([b1])
	for x in range(61, 62):
		_extra[Vector3i(x, -1, 80)] = BrickTerrain.MAT_ROAD
	var hop_road := w.hops([b1])
	_ok("on studs it hops, on road it slides (%s, %s)" % [hop_stone, hop_road], hop_stone and not hop_road)
	# Saved: facing up, out.
	w.clear()
	w.place_device(p, &"sticky_piston", true, false, up)
	var saved: Variant = JSON.parse_string(JSON.stringify(w.to_save()))
	var w2 := MineWiring.new()
	w2.solid_fn = _solid
	root.add_child(w2)
	w2.restore(saved)
	_ok("a sticky piston facing up, out, comes back so", w2.devices.has(p) and int(w2.devices[p].facing) == up
			and w2.devices[p].item == &"sticky_piston")
	w2.queue_free()
	_reset(w)


# --- stage 7: wireless links and wire bricks ---------------------------------

## A wire brick's stud of a course: its three plates, as the builder lays it.
func _wire(x: int, course: int, z: int) -> void:
	for p in 3:
		_holes.erase(Vector3i(x, course * 3 + p, z))
		_extra[Vector3i(x, course * 3 + p, z)] = WiringLinks.wire_material()


func _stage7(w: MineWiring) -> void:
	print("stage 7: wireless links, wire bricks")
	_ok("the wire brick is a terrain material (%d)" % WiringLinks.wire_material(),
			WiringLinks.wire_material() == BrickTerrain.MAT_WIRE_BRICK and WiringLinks.wire_material() > 0)
	# A wall of wire bricks: a lever at its foot, a lamp at its far side two
	# courses up -- the signal runs up and along inside it.
	_reset(w)
	var lev := Vector3i(100, 0, 100)
	var lamp := Vector3i(103, 3, 100)
	_wire(101, 0, 100)
	_wire(101, 1, 100)
	_wire(102, 1, 100)
	for y in 3:
		_extra[Vector3i(103, y, 100)] = true    # the lamp's ground
	w.check(Vector3i(99, -1, 99), Vector3i(104, 8, 101))
	w.place_device(lev, &"lever")
	w.place_device(lamp, &"lamp")
	_ticks(w, 2)
	_ok("the edit's check finds three wire bricks, one net", w.wires.size() == 3 and w.net_of.has(Vector3i(101, 0, 100))
			and w.net_of[Vector3i(101, 0, 100)] == w.net_of[Vector3i(102, 3, 100)])
	_ok("lever off: the lamp dark", not w.is_lit(lamp))
	w.use_device(lev)
	_ticks(w, 2)
	_ok("lever on: up the wall and along it, the lamp lit", w.is_lit(lamp))
	_ok("the wrench reads a wire brick's net", w.readout({"cell": Vector3i(101, 4, 100)}).contains("Wire brick")
			and w.readout({"cell": Vector3i(101, 4, 100)}).contains("level 15"))
	# A shot (or a pickaxe) breaks the middle one: the circuit is cut.
	for p in 3:
		_extra.erase(Vector3i(101, 3 + p, 100))
		_holes[Vector3i(101, 3 + p, 100)] = true
	w.check(Vector3i(101, 3, 100), Vector3i(101, 5, 100))
	_ticks(w, 2)
	_ok("the middle wire brick broken: gone from the nets, the lamp dark", not w.wires.has(Vector3i(101, 3, 100))
			and not w.is_lit(lamp))
	# A cable on a wire brick's top joins its net.
	_reset(w)
	_wire(110, 0, 100)
	for y in 3:
		_extra[Vector3i(111, y, 100)] = true
	w.check(Vector3i(109, -1, 99), Vector3i(112, 3, 101))
	w.place_cable(Vector3i(110, 3, 100))
	w.place_device(Vector3i(109, 0, 100), &"lever", true)
	w.place_device(Vector3i(111, 3, 100), &"lamp")
	_ticks(w, 3)
	_ok("a wire on a wire brick's top joins it: lit through both", w.is_lit(Vector3i(111, 3, 100)))
	# Saved and back.
	var saved: Variant = JSON.parse_string(JSON.stringify(w.to_save()))
	var w2 := MineWiring.new()
	w2.solid_fn = _solid
	root.add_child(w2)
	w2.restore(saved)
	_ticks(w2, 3)
	_ok("saved: the wire brick and the lit lamp come back", w2.wires.has(Vector3i(110, 0, 100))
			and w2.is_lit(Vector3i(111, 3, 100)))
	w2.queue_free()
	# Wireless: a transmitter beside a lever, a receiver far away beside a lamp.
	_reset(w)
	var tx := Vector3i(120, 0, 100)
	var rx := Vector3i(150, 0, 130)
	var tl := Vector3i(119, 0, 100)
	var rl := Vector3i(151, 0, 130)
	w.place_device(tl, &"lever")
	w.place_device(tx, &"wire_transmitter")
	w.place_device(rx, &"wire_receiver")
	w.place_device(rl, &"lamp")
	_ticks(w, 2)
	_ok("unpowered: the far lamp dark", not w.is_lit(rl))
	w.use_device(tl)
	_ticks(w, 3)
	_ok("the lever on: the receiver 40 studs away lights its lamp", w.output_of(rx) == 15 and w.is_lit(rl))
	w.use_device(rx)
	_ticks(w, 3)
	_ok("the receiver's first colour stepped: another channel, dark (%s)" % WiringLinks.channel_name(int(w.devices[rx].setting)),
			not w.is_lit(rl) and int(w.devices[rx].setting) == 8)
	w.use_device(tx, "use2")
	w.use_device(tx)
	w.use_device(rx, "use2")
	_ticks(w, 3)
	_ok("both on blue + blue (RMB, shift + RMB): lit again", int(w.devices[tx].setting) == 9
			and int(w.devices[rx].setting) == 9 and w.is_lit(rl))
	_ok("the wrench names the channel", w.readout({"device": rx}).contains("channel blue + blue"))
	w.use_device(tl)
	_ticks(w, 3)
	_ok("the lever off: dark", not w.is_lit(rl))
	# A receiver beside its own channel's transmitter does not hold it on.
	_reset(w)
	w.place_device(tl, &"lever")
	w.place_device(tx, &"wire_transmitter")
	var rnear := Vector3i(121, 0, 100)
	w.place_device(rnear, &"wire_receiver")
	w.use_device(tl)
	_ticks(w, 3)
	var on1 := w.output_of(rnear) == 15
	w.use_device(tl)
	_ticks(w, 4)
	_ok("a receiver beside its own transmitter: on with the lever, off again (no latch)", on1 and w.output_of(rnear) == 0)
	# The channel is saved.
	w.use_device(rnear, "use2")
	var saved2: Variant = JSON.parse_string(JSON.stringify(w.to_save()))
	var w3 := MineWiring.new()
	w3.solid_fn = _solid
	root.add_child(w3)
	w3.restore(saved2)
	_ok("a receiver's channel comes back", int(w3.devices[rnear].setting) == 1)
	w3.queue_free()
	_reset(w)
	# Standing on a wire brick: a lever drives it, a lamp is lit by it; a
	# gate does not take it (its inputs have sides).
	_reset(w)
	_wire(200, 0, 200)
	_wire(201, 0, 200)
	_wire(210, 0, 200)
	_wire(220, 0, 200)
	for y in 3:
		_extra[Vector3i(221, y, 200)] = true
	w.check(Vector3i(199, -1, 199), Vector3i(222, 3, 201))
	var onlev := Vector3i(200, 3, 200)
	var besidelamp := Vector3i(202, 0, 200)
	w.place_device(onlev, &"lever")
	w.place_device(besidelamp, &"lamp")
	w.place_device(Vector3i(209, 0, 200), &"lever", true)
	var onlamp := Vector3i(210, 3, 200)
	w.place_device(onlamp, &"lamp")
	w.place_device(Vector3i(219, 0, 200), &"lever", true)
	var notg := Vector3i(220, 3, 200)
	var notlamp := Vector3i(221, 3, 200)
	w.place_device(notg, &"not_gate", false, false, 0)
	w.place_device(notlamp, &"lamp")
	_ticks(w, 3)
	_ok("a lamp standing on a powered wire brick is lit", w.is_lit(onlamp))
	_ok("a NOT gate on a powered wire brick does not read it: its lamp lit", w.is_lit(notlamp))
	_ok("a lever on a wire brick, off: the lamp beside the wire dark", not w.is_lit(besidelamp))
	w.use_device(onlev)
	_ticks(w, 2)
	_ok("on: it drives the brick it stands on, the lamp beside lit", w.is_lit(besidelamp))
	# A receiver wired back to its own transmitter does not latch.
	_reset(w)
	var lt := Vector3i(229, 0, 230)
	var t2 := Vector3i(230, 0, 230)
	var r2 := Vector3i(240, 0, 230)
	w.place_device(lt, &"lever")
	w.place_device(t2, &"wire_transmitter")
	w.place_device(r2, &"wire_receiver")
	for x in range(231, 240):
		w.place_cable(Vector3i(x, 0, 230))
	w.use_device(lt)
	_ticks(w, 4)
	var was_on := w.output_of(r2) == 15 and w.level_at(Vector3i(235, 0, 230)) == 15
	w.use_device(lt)
	_ticks(w, 5)
	_ok("a receiver wired back to its transmitter: on with the lever, off again", was_on and w.output_of(r2) == 0)
	_reset(w)


## A creature as MineWiring.creature_feet reads one (Mob's fields).
class FakeMob:
	extends RefCounted
	var at := Vector3.ZERO
	var last_feet := Vector3.ZERO
	var far := false
	var held := false
	var dead := false

	func is_dead() -> bool:
		return dead

	func feet() -> Vector3:
		return at


func _gaps(w: MineWiring) -> void:
	print("gaps")
	_gap_creatures(w)
	_gap_gatetiles(w)
	_gap_light()
	_gap_lamps(w)
	_gap_sequencer(w)


func _gap_creatures(w: MineWiring) -> void:
	w.clear()
	_bodies = []
	var tile := Vector3i(2, 0, 40)
	var lamp := Vector3i(3, 0, 40)
	w.place_device(tile, &"pressure_tile")
	w.place_device(lamp, &"lamp")
	var top := w.device_box(tile).end.y
	var m := FakeMob.new()
	m.at = Vector3(2.5 * 0.35, top, 40.5 * 0.35)
	m.last_feet = Vector3(30.0, 0.0, 30.0)
	_bodies = MineWiring.creature_feet([m])
	_ticks(w, 3)
	_ok("a creature on a pressure tile lights its lamp", w.is_lit(lamp))
	m.dead = true
	_bodies = MineWiring.creature_feet([m])
	_ticks(w, 8)
	_ok("a dead one does not", not w.is_lit(lamp))
	m.dead = false
	m.held = true
	_ok("nor a held one", MineWiring.creature_feet([m]).is_empty())
	m.held = false
	m.far = true
	_ok("a far one counts where it was last", MineWiring.creature_feet([m]) == [m.last_feet])
	_bodies = []
	w.clear()


func _gap_gatetiles(w: MineWiring) -> void:
	w.clear()
	# A pit under x 41..44 at z 50: A stands at 40, B..D hang off it, E on D.
	for x in range(41, 45):
		_holes[Vector3i(x, -1, 50)] = true
	var a := Vector3i(40, 0, 50)
	var row: Array[Vector3i] = [a, Vector3i(41, 0, 50), Vector3i(42, 0, 50), Vector3i(43, 0, 50)]
	var placed := true
	for c in row:
		placed = placed and w.place_device(c, &"gate_tile")
	var e := Vector3i(43, 3, 50)
	placed = placed and w.place_device(e, &"gate_tile")
	w.check(Vector3i(39, -2, 49), Vector3i(45, 6, 51))
	_ok("a bridge of gate tiles hangs off the one that stands", placed and w.devices.size() == 5)
	# Taking the joining tile: what hangs past it falls the next tick.
	w.remove_device(Vector3i(41, 0, 50))
	w.tick()
	_ok("the tile joining it taken: the rest falls, the standing one stays",
			w.devices.size() == 1 and w.devices.has(a))
	# Again, then the ground under the standing one goes.
	for c in row.slice(1):
		w.place_device(c, &"gate_tile")
	w.place_device(e, &"gate_tile")
	_holes[Vector3i(40, -1, 50)] = true
	var gone := w.check(Vector3i(40, -1, 50), Vector3i(40, -1, 50))
	_ok("the ground under the standing one gone: all five fall (%d)" % gone, w.devices.is_empty() and gone == 5)
	for x in range(40, 45):
		_holes.erase(Vector3i(x, -1, 50))
	w.clear()


func _gap_light() -> void:
	# A wiring of its own: the sky light stays on it.
	var w := MineWiring.new()
	w.solid_fn = _solid
	root.add_child(w)
	var roof := {"z": 61}   # cells at z >= roof.z are under a roof: level 0
	w.use_sky_light(func(p: Vector3) -> Vector2: return Vector2(0.0 if floori(p.z / 0.35) >= int(roof.z) else 15.0, 0.0))
	for z in range(58, 64):
		w.place_cable(Vector3i(5, 0, z))
	w.ask_lights(true)
	w.tick()
	var mat := w._tiles_mi.material_override as ShaderMaterial
	_ok("the wires draw with the sky-lit shader, data per instance", mat != null and mat.shader == MineWiring.wire_shader(true)
			and w._tiles_mi.multimesh.use_custom_data and w._cable_mi.multimesh.use_custom_data)
	_ok("open cells 15, roofed cells 0", w.cell_light.get(Vector3i(5, 0, 59), Vector2.ZERO).x == 15.0
			and w.cell_light.get(Vector3i(5, 0, 62), Vector2.ONE).x == 0.0 and w.lights_asked == 6)
	roof.z = 59
	w.check(Vector3i(5, 0, 59), Vector3i(5, 2, 60))
	w.ask_lights(true)
	_ok("the roof grown (an edit): the cells near it asked again, now dark",
			w.cell_light.get(Vector3i(5, 0, 59), Vector2.ONE).x == 0.0 and w.lights_asked == 12)
	w.queue_free()
	# Glow and alpha on either material.
	var mi := MeshInstance3D.new()
	var std := StandardMaterial3D.new()
	mi.material_override = std
	MineWiring.set_glow(mi, 3.0)
	var sm := ShaderMaterial.new()
	sm.shader = MineSkyLit.item_shader(true)
	sm.set_shader_parameter(&"albedo", Color(0.2, 0.4, 0.5, 1.0))
	var mi2 := MeshInstance3D.new()
	mi2.material_override = sm
	MineWiring.set_glow(mi2, 2.0)
	MineWiring.set_alpha(mi2, 0.22)
	_ok("glow and alpha set on a StandardMaterial3D and on a sky-lit copy", std.emission_energy_multiplier == 3.0
			and float(sm.get_shader_parameter(&"emission_energy")) == 2.0
			and is_equal_approx((sm.get_shader_parameter(&"albedo") as Color).a, 0.22))
	mi.free()
	mi2.free()


func _gap_lamps(w: MineWiring) -> void:
	w.clear()
	var eye := {"p": Vector3(0.0, 0.0, 70.0 * 0.35)}
	w.view_fn = func() -> Vector3: return eye.p
	w.lamp_lights = 4
	var lev := Vector3i(0, 0, 72)
	var lamps: Array[Vector3i] = []
	for x in range(0, 12):
		w.place_cable(Vector3i(x, 0, 71))
		var l := Vector3i(x, 0, 70)
		w.place_device(l, &"lamp")
		lamps.append(l)
	w.place_device(lev, &"lever", true)
	_ticks(w, 3)
	w.place_lamp_lights()
	var lit := lamps.filter(func(c): return w.is_lit(c)).size()
	var shown := w._lamp_pool.filter(func(l): return l.visible).size()
	_ok("12 lamps lit, 4 real lights, on the 4 nearest the eye (%d lit, %d lights)" % [lit, shown],
			lit == 12 and shown == 4 and w.lamp_light_of.size() == 4
			and lamps.slice(0, 4).all(func(c): return w.lamp_light_of.has(c)))
	_ok("a lamp has no light of its own", (w.devices[lamps[0]].node as Node).find_children("*", "Light3D", true, false).is_empty())
	eye.p = Vector3(11.0 * 0.35, 0.0, 70.0 * 0.35)
	w.place_lamp_lights()
	_ok("the eye at the other end: the lights there", lamps.slice(8).all(func(c): return w.lamp_light_of.has(c))
			and w._lamp_pool.size() == 4)
	# MinePuzzles.md 21.17: a small move where lamps are about as near (a
	# temple's) trades no light -- picked by distance alone they flickered.
	eye.p = Vector3(5.5 * 0.35, 0.0, 70.0 * 0.35)
	w.place_lamp_lights()
	var held := w.lamp_light_of.duplicate()
	var steady := true
	for k in 8:
		eye.p.x += 0.06 * (1.0 if k % 2 == 0 else -1.0) + 0.02
		w.place_lamp_lights()
		for c in held:
			steady = steady and w.lamp_light_of.get(c) == held[c]
	_ok("the eye moving a little between lamps as near: no light changes lamp (no flicker)", steady and held.size() == 4)
	w.use_device(lev)
	_ticks(w, 3)
	w.place_lamp_lights()
	_ok("all dark: no light shows", w.lamp_light_of.is_empty() and w._lamp_pool.all(func(l): return not l.visible))
	w.use_device(lev)
	_ticks(w, 3)
	w.lamp_lights = 0
	w.place_lamp_lights()
	_ok("Lamp Lights Off: none", w.lamp_light_of.is_empty())
	w.lamp_lights = -1
	w.view_fn = Callable()
	w.clear()


func _gap_sequencer(w: MineWiring) -> void:
	w.clear()
	var lev := Vector3i(9, 0, 90)
	var sq := Vector3i(10, 0, 90)
	w.place_device(lev, &"lever")
	w.place_device(sq, &"sequencer", false, false, 0, 0)
	_ok("set_program takes only a sequencer", w.set_program(sq, [2, 3, 1]) and not w.set_program(lev, [1]))
	_ticks(w, 2)
	w.use_device(lev)
	var pattern := ""
	for i in 10:
		w.tick()
		pattern += "1" if w.output_of(sq) > 0 else "0"
	_ok("its own program 2 on, 3 off, 1 on runs so (%s)" % pattern, pattern == "1100010000")
	_ok("the steps are kept to 1..%d ticks, %d steps" % [MineWiring.STEP_MAX, MineWiring.PROGRAM_STEPS],
			w.set_program(sq, [0, 500] + range(30)) and w.program_of(sq).size() == MineWiring.PROGRAM_STEPS
			and w.program_of(sq)[0] == 1 and w.program_of(sq)[1] == MineWiring.STEP_MAX)
	w.set_program(sq, [4, 6, 8])
	var saved: Variant = JSON.parse_string(JSON.stringify(w.to_save()))
	var w2 := MineWiring.new()
	w2.solid_fn = _solid
	root.add_child(w2)
	w2.restore(saved)
	_ok("its own program comes back after a save", w2.program_of(sq) == [4, 6, 8])
	w2.queue_free()
	w.use_device(sq)
	_ok("RMB's preset step drops it for the next preset", not w.devices[sq].has("program")
			and w.program_of(sq) == MineWiring.PROGRAMS[1])
	# The panel, on a host of the probe's own.
	var host := Node.new()
	root.add_child(host)
	var p := SequencerPanel.open_on(host, w, sq)
	_ok("the panel shows the preset's steps", p.steps() == MineWiring.PROGRAMS[1])
	p.type_steps([3, 7])
	p._add_step()
	_ok("typed 3, 7, then + step: the sequencer's program is 3, 7, 5", w.program_of(sq) == [3, 7, 5]
			and p.steps() == [3, 7, 5])
	p._take_step()
	p._take_step()
	p._take_step()
	_ok("- step down to one, no further", w.program_of(sq) == [3])
	p._preset(3)
	_ok("a preset button: that preset", w.program_of(sq) == MineWiring.PROGRAMS[3] and not w.devices[sq].has("program"))
	p.close()
	_ok("Done closes it", not p.is_open())
	host.queue_free()
	w.clear()
