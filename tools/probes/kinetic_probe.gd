extends SceneTree

## Kinetics, stage K1 (Docs/MineKinetics.md 7): the parts' joins and speeds
## on a ground of the probe's own (solid under plate 0), no terrain.
##
##     godot --headless --path . --script res://tools/probes/kinetic_probe.gd
##
## What each group is for:
##   crank      a hand crank's RMB turns a line of shafts and a cog at its
##              speed, the same way; it winds down after its ticks; shift +
##              RMB the other way.
##   cogs       cogs side by side on one axis turn the other way, as fast
##              (across and up); a cog on another axis is not meshed.
##   large      a motor under an upright large cog (powered by a lever): the
##              cog a diagonal away twice as fast, the other way; a cog right
##              beside it not meshed.
##   gearbox    a part on a + face turns as the box, on a - face the other
##              way (a bevel cross): straight through, the turn reverses about
##              the axis; two gearboxes side by side do not join.
##   clutch / gearshift   powered: what is after it stops / turns the other
##              way; unpowered, straight through.
##   jam        two motors that disagree on one line: the whole line stops,
##              jammed; one turned round agrees: it runs.
##   meter      a speedometer's level to the wiring (64 rpm: 4) lights a lamp.
##   quiet      solved only when something changes: ticks with nothing new
##              solve nothing.
##   carry      what stands on an upright large cog moves at w x r and turns
##              at w; on a level shaft it is moved across the axis at w r.
##   save       a motor's speed and way round come back; the speeds again.
##   cost       a line of 2000 shafts solved, the time printed.
##
## K2 (section 8):
##   stress     a crank (256 SU) drives a millstone at 32 rpm (128 SU): it runs,
##              a stress gauge reads 8; a press added (256 more): the whole
##              network stops, OVERSTRESSED, the gauge 15.
##   wheel      water falling past one side of a wheel (a made-up flow): 16
##              rpm, the way round the side says, a shaft turned; the other
##              side the other way; dry, it stops; stood up, never.
##   fan        at 64 rpm it blows 8 studs the way it turns, a pawn in its
##              column pushed 4 m/s that way (Pawn.air_push), out of it still;
##              ground in the way cuts the column short.
##   mill       two bricks of stone in its slots: after 2 s at 32 rpm one is
##              gravel; iron ore to two iron dusts; faster at 64 rpm. Saved
##              and loaded, its slots come back.
##   press      sand to sandstone.
##   drill      at 32 rpm it breaks the brick in front in a second.
##   saw        it cuts wood in front, and leaves stone alone.
##
## K3 (section 9):
##   belt       a motor turns a line of three belts (joined end to end) at its
##              speed; what stands on one is carried the way it runs; a drop
##              on its far end rides it into a millstone's slots.
##   windmill   high up, clear round: 16 rpm through a shaft; a brick in its
##              sails' sweep stops it; shift + RMB the other way.
##   bearing    a motor under a bearing (16 rpm): after a quarter turn of the
##              shaft the 2x1 on its top has turned a quarter left (+rpm is
##              anticlockwise from above), still one placed brick; held up;
##              the motor off, it turns no more.
##   pulley     on a ledge, its rope to a brick on the ground: turned + it
##              winds it up a course in about half a turn, held; turned back
##              it lets it down; on the ground it stalls.
##   held       a part stands on ground or on another part, or hangs on a
##              part on its axle; alone in the air it breaks.
##   pump       turned at 32 rpm with a puddle touching it: its pipes 4; 64
##              rpm: 8; stopped: 0.
##
## K6 (MineKinetics.md 12):
##   slope      a flat belt, three sloped ones and a flat one a course up run
##              as one; carried up a plate a stud; a drop rides up on its top
##              and back down; a slope whose end misses a belt is not joined.
##   hinge      a deck held down by it; into the ground it stalls; the other
##              way lifted off the grid, a quarter turn and it holds; saved and
##              loaded raised; down into a brick stopped short; cleared, laid
##              as the same bricks.
##   sails      bricks on a windmill's front lifted and turned, their SU by
##              their studs; a half turn maps a brick onto the grid; something
##              in their sweep stops it, laid at a half turn.

var _pass := 0
var _fail := 0
var _cells := {}


func _ok(what: String, cond: bool, detail := "") -> void:
	if cond:
		_pass += 1
		print("  ok   %s" % what)
	else:
		_fail += 1
		print("  FAIL %s%s" % [what, (" -- " + detail) if detail != "" else ""])


func _solid(x: int, y: int, z: int) -> int:
	var c := Vector3i(x, y, z)
	if _cells.has(c):
		return int(_cells[c])
	return 1 if y < 0 else 0


func _wiring() -> MineWiring:
	_cells.clear()
	var w := MineWiring.new()
	w.solid_fn = _solid
	w.clear_fn = func(lo: Vector3i, hi: Vector3i) -> Dictionary: return {}
	w.lay_fn = func(lo: Vector3i, hi: Vector3i, _m: int) -> Dictionary: return {}
	w.mark_fn = func(_lo: Vector3i, _hi: Vector3i, _mat: int) -> int: return 0
	w.bodies_fn = func() -> Array: return []
	root.add_child(w)
	return w


func _put(w: MineWiring, c: Vector3i, item: StringName, facing := 0, setting := 0) -> bool:
	return w.place_device(c, item, false, true, facing, setting)


func _ticks(w: MineWiring, n: int) -> void:
	for i in n:
		w.tick()


func _rpm(w: MineWiring, c: Vector3i) -> float:
	return Kinetics.rpm_of(w.devices[c]) if w.devices.has(c) else -999.0


func _init() -> void:
	ItemCatalog.load_all(true)
	_crank()
	_cogs()
	_large()
	_gearbox()
	_switched()
	_jam()
	_meter()
	_carry()
	_save()
	_cost()
	_stress()
	_wheel()
	_fan()
	_mill()
	_bites()
	_belt()
	_windmill()
	_bearing()
	_pulley()
	_pump()
	_held()
	_slope()
	_hinge()
	_sails()
	_stagger()
	_items()
	print("KINETIC-PROBE %s (%d ok, %d fail)" % ["PASS" if _fail == 0 else "FAIL", _pass, _fail])
	quit(0 if _fail == 0 else 1)


func _crank() -> void:
	print("crank")
	var w := _wiring()
	_put(w, Vector3i(0, 0, 0), &"hand_crank", 0)
	for x in [1, 2]:
		_put(w, Vector3i(x, 0, 0), &"shaft", 0)
	_put(w, Vector3i(3, 0, 0), &"cog", 1)   # facing -x: the same axis
	_ticks(w, 2)
	_ok("still before it is turned", _rpm(w, Vector3i(3, 0, 0)) == 0.0)
	w.use_device(Vector3i(0, 0, 0), "use")
	_ticks(w, 2)
	var all := [0, 1, 2, 3].all(func(x): return is_equal_approx(_rpm(w, Vector3i(x, 0, 0)), Kinetics.CRANK_RPM))
	_ok("RMB: the crank, the shafts and the cog at %d rpm, the same way" % int(Kinetics.CRANK_RPM), all,
			str([0, 1, 2, 3].map(func(x): return _rpm(w, Vector3i(x, 0, 0)))))
	_ticks(w, Kinetics.CRANK_TICKS + 2)
	_ok("it winds down after its ticks", _rpm(w, Vector3i(3, 0, 0)) == 0.0)
	w.use_device(Vector3i(0, 0, 0), "use2")
	_ticks(w, 2)
	_ok("shift + RMB: the other way", is_equal_approx(_rpm(w, Vector3i(2, 0, 0)), -Kinetics.CRANK_RPM))
	w.free()


func _cogs() -> void:
	print("cogs")
	var w := _wiring()
	_put(w, Vector3i(0, 0, 0), &"hand_crank", 0)
	_put(w, Vector3i(1, 0, 0), &"cog", 0)
	_put(w, Vector3i(1, 0, 1), &"cog", 0)   # beside it across the axis (z)
	_put(w, Vector3i(1, 3, 0), &"cog", 0)   # a brick over it
	_put(w, Vector3i(1, 0, -1), &"cog", 2)  # beside it, but on the z axis
	w.use_device(Vector3i(0, 0, 0), "use")
	_ticks(w, 2)
	var r := Kinetics.CRANK_RPM
	_ok("a cog beside it on its axis: the other way, as fast", is_equal_approx(_rpm(w, Vector3i(1, 0, 1)), -r))
	_ok("a cog a brick over it: the other way", is_equal_approx(_rpm(w, Vector3i(1, 3, 0)), -r))
	_ok("a cog on another axis: not meshed", _rpm(w, Vector3i(1, 0, -1)) == 0.0)
	w.free()


func _large() -> void:
	print("large")
	var w := _wiring()
	_put(w, Vector3i(0, 0, 0), &"motor", Kinetics.FACE_UP, 1)   # 32 rpm
	_put(w, Vector3i(0, 3, 0), &"large_cog", Kinetics.FACE_UP)
	_put(w, Vector3i(1, 3, 1), &"cog", Kinetics.FACE_UP)    # a diagonal away
	_put(w, Vector3i(-1, 3, 0), &"cog", Kinetics.FACE_UP)   # right beside it
	_put(w, Vector3i(1, 0, 0), &"lever")
	_ticks(w, 2)
	_ok("unpowered, the motor is still", _rpm(w, Vector3i(0, 3, 0)) == 0.0)
	w.use_device(Vector3i(1, 0, 0), "use")
	_ticks(w, 3)
	_ok("powered: the large cog at 32 rpm", is_equal_approx(_rpm(w, Vector3i(0, 3, 0)), 32.0), str(_rpm(w, Vector3i(0, 3, 0))))
	_ok("the cog a diagonal away twice as fast, the other way", is_equal_approx(_rpm(w, Vector3i(1, 3, 1)), -64.0),
			str(_rpm(w, Vector3i(1, 3, 1))))
	_ok("a cog right beside a large cog: not meshed", _rpm(w, Vector3i(-1, 3, 0)) == 0.0)
	w.free()


func _gearbox() -> void:
	print("gearbox")
	var w := _wiring()
	_put(w, Vector3i(0, 0, 0), &"motor", 0, 0)    # 16 rpm about +x
	_put(w, Vector3i(-1, 0, 0), &"lever")
	_put(w, Vector3i(1, 0, 0), &"gearbox")
	_put(w, Vector3i(2, 0, 0), &"shaft", 0)
	_put(w, Vector3i(1, 0, 1), &"shaft", 2)
	_put(w, Vector3i(1, 0, -1), &"shaft", 2)
	_put(w, Vector3i(1, 3, 0), &"shaft", Kinetics.FACE_UP)
	_put(w, Vector3i(3, 0, 0), &"gearbox")
	_put(w, Vector3i(4, 0, 0), &"gearbox")
	_put(w, Vector3i(5, 0, 0), &"shaft", 0)
	w.use_device(Vector3i(-1, 0, 0), "use")
	_ticks(w, 3)
	_ok("straight through: the turn reverses about the axis (-16)", is_equal_approx(_rpm(w, Vector3i(2, 0, 0)), -16.0),
			str(_rpm(w, Vector3i(2, 0, 0))))
	# The gearbox's turn g: the motor on its -x face turns -g (16), so g = -16;
	# a part on a + face turns g, on a - face -g.
	_ok("round the corners: +z face -16, -z face +16, up -16", is_equal_approx(_rpm(w, Vector3i(1, 0, 1)), -16.0)
			and is_equal_approx(_rpm(w, Vector3i(1, 0, -1)), 16.0) and is_equal_approx(_rpm(w, Vector3i(1, 3, 0)), -16.0),
			"%s %s %s" % [_rpm(w, Vector3i(1, 0, 1)), _rpm(w, Vector3i(1, 0, -1)), _rpm(w, Vector3i(1, 3, 0))])
	_ok("two gearboxes side by side do not join", _rpm(w, Vector3i(5, 0, 0)) == 0.0)
	w.free()


func _switched() -> void:
	print("clutch / gearshift")
	for it in [&"clutch", &"gearshift"]:
		var w := _wiring()
		_put(w, Vector3i(0, 0, 0), &"motor", 0, 0)
		_put(w, Vector3i(0, 0, 1), &"lever")
		w.use_device(Vector3i(0, 0, 1), "use")
		_put(w, Vector3i(1, 0, 0), it, 0)
		_put(w, Vector3i(2, 0, 0), &"shaft", 0)
		_put(w, Vector3i(1, 0, -1), &"lever")
		_ticks(w, 3)
		_ok("%s unpowered: straight through" % it, is_equal_approx(_rpm(w, Vector3i(2, 0, 0)), 16.0))
		w.use_device(Vector3i(1, 0, -1), "use")
		_ticks(w, 3)
		if it == &"clutch":
			_ok("clutch powered: what is after it stops", _rpm(w, Vector3i(2, 0, 0)) == 0.0, str(_rpm(w, Vector3i(2, 0, 0))))
		else:
			_ok("gearshift powered: what is in front turns the other way", is_equal_approx(_rpm(w, Vector3i(2, 0, 0)), -16.0),
					str(_rpm(w, Vector3i(2, 0, 0))))
		w.free()


func _jam() -> void:
	print("jam")
	var w := _wiring()
	_put(w, Vector3i(0, 0, 0), &"motor", 0, 0)
	_put(w, Vector3i(0, 0, 1), &"lever")
	_put(w, Vector3i(1, 0, 0), &"shaft", 0)
	_put(w, Vector3i(2, 0, 0), &"motor", 0, 0)
	_put(w, Vector3i(2, 0, 1), &"lever")
	w.use_device(Vector3i(0, 0, 1), "use")
	w.use_device(Vector3i(2, 0, 1), "use")
	w.use_device(Vector3i(2, 0, 0), "use2")   # the other way round
	_ticks(w, 3)
	_ok("two motors that disagree: the line stops, jammed", _rpm(w, Vector3i(1, 0, 0)) == 0.0
			and bool(w.devices[Vector3i(1, 0, 0)].get("jam", false)))
	w.use_device(Vector3i(2, 0, 0), "use2")
	_ticks(w, 3)
	_ok("turned round to agree: it runs", is_equal_approx(_rpm(w, Vector3i(1, 0, 0)), 16.0)
			and not bool(w.devices[Vector3i(1, 0, 0)].get("jam", false)))
	w.free()


func _meter() -> void:
	print("meter")
	var w := _wiring()
	_put(w, Vector3i(0, 0, 0), &"motor", 0, 2)   # 64 rpm
	_put(w, Vector3i(0, 0, 1), &"lever")
	w.use_device(Vector3i(0, 0, 1), "use")
	_put(w, Vector3i(1, 0, 0), &"speedometer", 0)
	_put(w, Vector3i(1, 0, -1), &"lamp")
	_ticks(w, 4)
	_ok("a speedometer at 64 rpm gives 4", int(w.devices[Vector3i(1, 0, 0)].out) == 4, str(w.devices[Vector3i(1, 0, 0)].out))
	_ok("  a lamp beside it lights", bool(w.devices[Vector3i(1, 0, -1)].get("lit", false)))
	var n0 := Kinetics.solves
	_ticks(w, 20)
	_ok("quiet: twenty ticks with nothing new solve nothing", Kinetics.solves == n0, "%d solves" % (Kinetics.solves - n0))
	w.free()


func _carry() -> void:
	print("carry")
	var w := _wiring()
	_put(w, Vector3i(0, 0, 0), &"motor", Kinetics.FACE_UP, 1)
	_put(w, Vector3i(1, 0, 0), &"lever")
	w.use_device(Vector3i(1, 0, 0), "use")
	_put(w, Vector3i(0, 3, 0), &"large_cog", Kinetics.FACE_UP)
	_put(w, Vector3i(5, 0, 0), &"motor", 0, 1)
	_put(w, Vector3i(5, 0, 1), &"lever")
	w.use_device(Vector3i(5, 0, 1), "use")
	_put(w, Vector3i(6, 0, 0), &"shaft", 0)
	_ticks(w, 3)
	var mid: Vector3 = w.device_box(Vector3i(0, 3, 0)).get_center()
	var top: float = w.device_box(Vector3i(0, 3, 0)).end.y
	var feet := Vector3(mid.x + w._stud * 1.2, top, mid.z)
	var on = Kinetics.under(w, feet)
	_ok("feet on the large cog's disc a stud from its middle: it is under them", on == Vector3i(0, 3, 0), str(on))
	var m := Kinetics.motion_at(w, Vector3i(0, 3, 0), feet)
	var om := 32.0 * TAU / 60.0
	_ok("carried at w x r, turned at w", Vector3(m[0]).is_equal_approx(Vector3(0, 0, -om * w._stud * 1.2))
			and is_equal_approx(float(m[1]), om), str(m))
	var sb: AABB = w.device_box(Vector3i(6, 0, 0))
	var m2 := Kinetics.motion_at(w, Vector3i(6, 0, 0), Vector3(sb.get_center().x, sb.end.y, sb.get_center().z))
	_ok("on a level shaft: moved across its axis at w r, not turned",
			is_equal_approx(Vector3(m2[0]).z, om * Kinetics.RADIUS.shaft * w._stud) and float(m2[1]) == 0.0, str(m2))
	w.free()


func _save() -> void:
	print("save")
	var w := _wiring()
	_put(w, Vector3i(0, 0, 0), &"motor", 0, 3)
	_put(w, Vector3i(0, 0, 1), &"lever")
	w.use_device(Vector3i(0, 0, 1), "use")
	w.use_device(Vector3i(0, 0, 0), "use2")
	_put(w, Vector3i(1, 0, 0), &"cog", 0)
	_ticks(w, 3)
	var before := _rpm(w, Vector3i(1, 0, 0))
	var saved: Variant = JSON.parse_string(JSON.stringify(w.to_save()))
	w.free()
	var w2 := _wiring()
	w2.restore(saved)
	_ticks(w2, 3)
	_ok("saved and loaded: the motor's speed and way round, the cog again (%.0f)" % before, before == -128.0
			and is_equal_approx(_rpm(w2, Vector3i(1, 0, 0)), before), str(_rpm(w2, Vector3i(1, 0, 0))))
	w2.free()


func _cost() -> void:
	print("cost")
	var w := _wiring()
	_put(w, Vector3i(0, 0, 0), &"motor", 0, 1)
	_put(w, Vector3i(0, 0, 1), &"lever")
	w.use_device(Vector3i(0, 0, 1), "use")
	for x in range(1, 2001):
		_put(w, Vector3i(x, 0, 0), &"shaft", 0)
	var t0 := Time.get_ticks_usec()
	_ticks(w, 1)
	var t1 := Time.get_ticks_usec()
	_ticks(w, 1)
	var t2 := Time.get_ticks_usec()
	print("  a line of 2000 shafts: the tick that solved it %.1f ms, the next %.1f ms (this desktop, 2026-12-19)" % [
			(t1 - t0) / 1000.0, (t2 - t1) / 1000.0])
	_ok("a line of 2000 shafts all turning", is_equal_approx(_rpm(w, Vector3i(2000, 0, 0)), 32.0))
	var t3 := Time.get_ticks_usec()
	Kinetics.evaluate(w)
	print("  Kinetics.evaluate alone, nothing changed: %.1f ms" % ((Time.get_ticks_usec() - t3) / 1000.0))
	w.free()


func _stack(w: MineWiring, c: Vector3i, id: StringName) -> int:
	var n := 0
	for s in w.devices[c].get("slots", []):
		if s != null and (s as ItemStack).id == id:
			n += (s as ItemStack).count
	return n


func _stress() -> void:
	print("stress")
	var w := _wiring()
	_put(w, Vector3i(0, 0, 0), &"hand_crank", 0)
	_put(w, Vector3i(1, 0, 0), &"millstone", 0)
	_put(w, Vector3i(2, 0, 0), &"stress_gauge", 0)
	w.use_device(Vector3i(0, 0, 0), "use")
	_ticks(w, 2)
	_ok("a crank drives a millstone at 32 rpm (128 of 256 SU)", is_equal_approx(_rpm(w, Vector3i(1, 0, 0)), 32.0),
			str(_rpm(w, Vector3i(1, 0, 0))))
	_ok("the stress gauge gives 8", int(w.devices[Vector3i(2, 0, 0)].out) == 8, str(w.devices[Vector3i(2, 0, 0)].out))
	_put(w, Vector3i(3, 0, 0), &"mechanical_press", 0)
	w.use_device(Vector3i(0, 0, 0), "use")
	_ticks(w, 2)
	var d: Dictionary = w.devices[Vector3i(1, 0, 0)]
	_ok("a press added (384 SU): all of it stops, overstressed", _rpm(w, Vector3i(1, 0, 0)) == 0.0
			and _rpm(w, Vector3i(0, 0, 0)) == 0.0 and bool(d.get("over", false)) and not bool(d.get("jam", false)))
	_ok("the gauge gives 15", int(w.devices[Vector3i(2, 0, 0)].out) == 15)
	_ok("the readout says so", w.readout({"device": Vector3i(1, 0, 0)}).contains("OVERSTRESSED"),
			w.readout({"device": Vector3i(1, 0, 0)}))
	w.remove_device(Vector3i(3, 0, 0))
	_ticks(w, 2)
	_ok("the press taken: it runs again", is_equal_approx(_rpm(w, Vector3i(1, 0, 0)), 32.0))
	w.free()


func _wheel() -> void:
	print("wheel")
	var w := _wiring()
	_put(w, Vector3i(0, 0, 0), &"water_wheel", 0)   # axis x
	_put(w, Vector3i(1, 0, 0), &"shaft", 0)
	var mid: Vector3 = w.device_box(Vector3i(0, 0, 0)).get_center()
	var side := [1.0]
	KineticMachines.flow_fn = func(p: Vector3) -> Vector3:
		return Vector3(0, -2, 0) if side[0] != 0.0 and (p.z - mid.z) * side[0] > 0.1 else Vector3.ZERO
	_ticks(w, 2)
	_ok("water falling past its +z side: 16 rpm about +x, a shaft turned", is_equal_approx(_rpm(w, Vector3i(1, 0, 0)), 16.0),
			str(_rpm(w, Vector3i(1, 0, 0))))
	side[0] = -1.0
	_ticks(w, 2)
	_ok("past the other side: the other way", is_equal_approx(_rpm(w, Vector3i(1, 0, 0)), -16.0))
	side[0] = 0.0
	_ticks(w, 2)
	_ok("dry: it stops", _rpm(w, Vector3i(1, 0, 0)) == 0.0)
	_ok("a wheel keeps the wiring ticking (it watches the water)", Kinetics.live(w.devices[Vector3i(0, 0, 0)]))
	_ok("it cannot be stood up", not MineWiring.can_face_up(&"water_wheel"))
	KineticMachines.flow_fn = Callable()
	w.free()


func _fan() -> void:
	print("fan")
	var w := _wiring()
	_put(w, Vector3i(-1, 0, 0), &"lever")
	_put(w, Vector3i(0, 0, 0), &"motor", 0, 2)   # 64 rpm about +x
	_put(w, Vector3i(1, 0, 0), &"fan", 0)
	var pawn := Pawn.new()
	var feet := [Vector3((3.5) * w._stud, 0.0, 0.5 * w._stud)]
	KineticMachines.pawns_fn = func() -> Array: return [[pawn, feet[0]]]
	w.use_device(Vector3i(-1, 0, 0), "use")
	_ticks(w, 3)
	var d: Dictionary = w.devices[Vector3i(1, 0, 0)]
	_ok("at 64 rpm it blows 8 studs", int(d.get("reach", 0)) == 8, str(d.get("reach")))
	_ok("a pawn in its column pushed 4 m/s along +x", pawn.air_push.is_equal_approx(Vector3(4, 0, 0)), str(pawn.air_push))
	feet[0] = Vector3(3.5 * w._stud, 0.0, 3.5 * w._stud)
	_ticks(w, 1)
	_ok("out of the column: still", pawn.air_push == Vector3.ZERO, str(pawn.air_push))
	_cells[Vector3i(5, 1, 0)] = 1
	_ticks(w, 1)
	_ok("ground 4 studs on: the column is 3 long", int(d.get("reach", 0)) == 3, str(d.get("reach")))
	KineticMachines.pawns_fn = Callable()
	pawn.free()
	w.free()


func _mill() -> void:
	print("mill")
	var w := _wiring()
	_put(w, Vector3i(-1, 0, 0), &"lever")
	_put(w, Vector3i(0, 0, 0), &"motor", 0, 1)   # 32 rpm
	_put(w, Vector3i(1, 0, 0), &"millstone", 0)
	var m := Vector3i(1, 0, 0)
	w.devices[m].slots[0] = ItemStack.make(&"stone", 24)
	w.use_device(Vector3i(-1, 0, 0), "use")
	_ticks(w, 15)
	_ok("1.5 s: not ground yet", _stack(w, m, &"gravel") == 0)
	_ticks(w, 8)
	_ok("2 s at 32 rpm: a brick of stone is gravel", _stack(w, m, &"gravel") == 12 and _stack(w, m, &"stone") == 12,
			"%d gravel, %d stone" % [_stack(w, m, &"gravel"), _stack(w, m, &"stone")])
	w.devices[m].slots[0] = null
	w.devices[m].slots[1] = null
	w.devices[m].slots[0] = ItemStack.make(&"iron_ore", 12)
	w.use_device(Vector3i(0, 0, 0), "use")   # 64 rpm
	_ticks(w, 23)
	_ok("iron ore to two iron dusts in 2 s at 64 rpm (4 s at 32)", _stack(w, m, &"iron_dust") == 2 and _stack(w, m, &"iron_ore") == 0,
			"%d dust" % _stack(w, m, &"iron_dust"))
	_ok("iron dust smelts to an iron ingot", Smelting.recipe_of(&"iron_dust").get("output", &"") == &"iron_ingot")
	var saved: Variant = JSON.parse_string(JSON.stringify(w.to_save()))
	w.free()
	var w2 := _wiring()
	w2.restore(saved)
	_ok("saved and loaded: its slots come back", _stack(w2, m, &"iron_dust") == 2)
	w2.free()
	print("press")
	var w3 := _wiring()
	_put(w3, Vector3i(-1, 0, 0), &"lever")
	_put(w3, Vector3i(0, 0, 0), &"motor", 0, 1)
	_put(w3, Vector3i(1, 0, 0), &"mechanical_press", 0)
	w3.devices[m].slots[0] = ItemStack.make(&"sand", 12)
	w3.use_device(Vector3i(-1, 0, 0), "use")
	_ticks(w3, 23)
	_ok("sand pressed to sandstone", _stack(w3, m, &"sandstone") == 12 and _stack(w3, m, &"sand") == 0)
	_ok("the tables: 5 milling, 3 pressing", KineticMachines.recipes("milling").size() == 5
			and KineticMachines.recipes("pressing").size() == 3,
			"%d, %d" % [KineticMachines.recipes("milling").size(), KineticMachines.recipes("pressing").size()])
	w3.free()


func _bites() -> void:
	var stone := WiringBore.block_material(&"stone")
	var wood := WiringBore.block_material(&"wood")
	var picked: Array = []
	WiringBore.pick_fn = func(k: Vector3i) -> Dictionary:
		picked.append(k)
		_cells.erase(k)
		return {"removed": 3}
	for item in [&"mechanical_drill", &"mechanical_saw"]:
		print("drill" if item == &"mechanical_drill" else "saw")
		var w := _wiring()
		_put(w, Vector3i(-1, 0, 0), &"lever")
		_put(w, Vector3i(0, 0, 0), &"motor", 0, 1)
		_put(w, Vector3i(1, 0, 0), item, 0)
		_cells[Vector3i(2, 1, 0)] = stone
		picked.clear()
		w.use_device(Vector3i(-1, 0, 0), "use")
		_ticks(w, 14)
		if item == &"mechanical_drill":
			_ok("at 32 rpm it breaks the stone in front in a second", picked.size() == 1, str(picked))
		else:
			_ok("a saw leaves stone alone", picked.is_empty(), str(picked))
			_cells[Vector3i(2, 1, 0)] = wood
			_ticks(w, 8)
			_ok("and cuts wood", picked.size() == 1, str(picked))
		w.free()
	WiringBore.pick_fn = Callable()


func _items() -> void:
	print("items")
	var ids := [&"shaft", &"cog", &"large_cog", &"gearbox", &"hand_crank", &"motor", &"clutch", &"gearshift", &"speedometer",
			&"water_wheel", &"fan", &"millstone", &"mechanical_press", &"mechanical_drill", &"mechanical_saw", &"stress_gauge",
			&"belt", &"windmill", &"mechanical_bearing", &"rope_pulley", &"mechanical_pump"]
	_ok("the parts are items", ids.all(func(i): return ItemCatalog.has(i)))
	var in_guide := false
	for g in WiringGuide.GROUPS:
		if (g[1] as Array).has(&"cog"):
			in_guide = true
	_ok("in the wiring guide", in_guide and ids.all(func(i): return WiringGuide.TIPS.has(i)))


# --- K3 ------------------------------------------------------------------------------

var _placed := {}


## A wiring whose edits are real on the probe's own cells (the bricks a
## bearing or a pulley moves): placed bricks remembered as rectangles.
func _wiring_b() -> MineWiring:
	var w := _wiring()
	_placed.clear()
	w.rect_fn = func(x: int, course: int, z: int) -> Vector4i: return _placed.get(Vector3i(x, course, z), Vector4i())
	w.clear_fn = func(lo: Vector3i, hi: Vector3i) -> Dictionary: return _box_edit(lo, hi, 0)
	w.lay_fn = _box_edit
	w.mark_fn = _mark
	return w


func _box_edit(lo: Vector3i, hi: Vector3i, mat: int) -> Dictionary:
	var n := 0
	for x in range(lo.x, hi.x + 1):
		for y in range(lo.y, hi.y + 1):
			for z in range(lo.z, hi.z + 1):
				_placed.erase(Vector3i(x, floori(y / 3.0), z))
				_cells[Vector3i(x, y, z)] = mat
				n += 1
	return {"tiles": PackedInt32Array(), "changed": n, "box_lo": lo, "box_hi": hi}


func _mark(lo: Vector3i, hi: Vector3i, mat: int) -> int:
	var n := 0
	for course in range(floori(lo.y / 3.0), floori(hi.y / 3.0) + 1):
		for x in range(lo.x, hi.x + 1):
			for z in range(lo.z, hi.z + 1):
				var all := true
				for q in 3:
					all = all and _solid(x, course * 3 + q, z) == mat
				if all:
					_placed[Vector3i(x, course, z)] = Vector4i(lo.x, lo.z, hi.x - lo.x + 1, hi.z - lo.z + 1)
					n += 1
	return n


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
			for q in 3:
				if _solid(bx, course * 3 + q, bz) == 0:
					return false
	return true


func _belt() -> void:
	print("belt")
	var w := _wiring()
	_put(w, Vector3i(-1, 0, 0), &"lever")
	_put(w, Vector3i(0, 0, 0), &"motor", 0, 1)   # 32 rpm about +x
	for z in 3:
		_put(w, Vector3i(1, 0, z), &"belt", 2)    # running +z: its axis x
	_put(w, Vector3i(1, 0, 3), &"millstone", Kinetics.FACE_UP)
	var drops := DroppedItems.new()
	w.drops = drops
	w.use_device(Vector3i(-1, 0, 0), "use")
	_ticks(w, 2)
	_ok("a motor at its side turns three belts end to end at 32 rpm",
			[0, 1, 2].all(func(z): return is_equal_approx(_rpm(w, Vector3i(1, 0, z)), 32.0)),
			str([0, 1, 2].map(func(z): return _rpm(w, Vector3i(1, 0, z)))))
	var feet := Vector3(1.5 * w._stud, w._plate, 1.5 * w._stud)
	var under = Kinetics.under(w, feet)
	var m := Kinetics.motion_at(w, Vector3i(1, 0, 1), feet) if under != null else [Vector3.ZERO, 0.0]
	_ok("standing on one: carried the way it runs (+z)", under == Vector3i(1, 0, 1) and Vector3(m[0]).z > 0.1
			and absf(Vector3(m[0]).x) < 1e-4, str(m))
	drops.drops.append({"stack": ItemStack.make(&"stone", 12), "pos": Vector3(1.5 * w._stud, w._plate + 0.01, 0.4 * w._stud),
			"vel": Vector3.ZERO, "age": 0.0, "node": null, "rest": true})
	_ticks(w, 40)
	_ok("a drop on its far end rides into the millstone at its end", drops.drops.is_empty()
			and _stack(w, Vector3i(1, 0, 3), &"stone") == 12,
			"%d drops, %d in the mill" % [drops.drops.size(), _stack(w, Vector3i(1, 0, 3), &"stone")])
	drops.free()
	w.free()


func _windmill() -> void:
	print("windmill")
	var w := _wiring()
	var c := Vector3i(0, 12, 0)
	_put(w, c, &"windmill", 1)   # axis x, its sails in the stud at -x
	_put(w, c + Vector3i(1, 0, 0), &"shaft", 0)
	_ticks(w, 2)
	var wind := KineticMachines.wind_rpm_at(w, c)
	_ok("clear round: the wind's speed for its height through a shaft (%.0f)" % wind,
			is_equal_approx(_rpm(w, c + Vector3i(1, 0, 0)), wind), str(_rpm(w, c + Vector3i(1, 0, 0))))
	_cells[c + Vector3i(-1, 1, 2)] = 1
	_ticks(w, 2)
	_ok("a brick in its sails' sweep: it stops (%s)" % w.readout({"device": c}), _rpm(w, c + Vector3i(1, 0, 0)) == 0.0
			and w.readout({"device": c}).contains("blocked"))
	_cells.erase(c + Vector3i(-1, 1, 2))
	w.use_device(c, "use2")
	_ticks(w, 2)
	_ok("cleared, shift + RMB: the other way", is_equal_approx(_rpm(w, c + Vector3i(1, 0, 0)), -wind))
	_ok("it cannot be stood up", not MineWiring.can_face_up(&"windmill"))
	_cells[c + Vector3i(0, -1, 0)] = 1   # the tower under it is no blocker
	_ticks(w, 2)
	_ok("standing on a tower does not block it", absf(_rpm(w, c + Vector3i(1, 0, 0))) == wind)
	w.free()
	# K5: higher over the sea, faster -- 16 at the sea, 24 from 16 m over it,
	# 32 from 32 m (its middle's height), never more.
	var got: Array = []
	for over in [3.0, 17.0, 33.0, 80.0]:
		var hw := _wiring()
		var hy := floori((BrickFluid.get_sea_level() + over) / hw._plate)
		var hc := Vector3i(0, hy, 0)
		_put(hw, hc, &"windmill", 1)
		_put(hw, hc + Vector3i(1, 0, 0), &"shaft", 0)
		_ticks(hw, 2)
		got.append(absf(_rpm(hw, hc + Vector3i(1, 0, 0))))
		hw.free()
	_ok("K5: a windmill 3, 17, 33 and 80 m over the sea: 16 / 24 / 32 / 32 rpm (%s)" % str(got), got == [16.0, 24.0, 32.0, 32.0])


func _bearing() -> void:
	print("bearing")
	var w := _wiring_b()
	_put(w, Vector3i(-1, 0, 0), &"lever")
	_put(w, Vector3i(0, 0, 0), &"motor", Kinetics.FACE_UP, 0)   # 16 rpm, upright
	_put(w, Vector3i(0, 3, 0), &"mechanical_bearing", 0)        # x 0..1, z 0..1
	_brick(0, 2, 0, 2, 1)
	w.use_device(Vector3i(-1, 0, 0), "use")
	_ticks(w, 2)
	_ok("the motor under its corner turns it (16 rpm)", is_equal_approx(_rpm(w, Vector3i(0, 3, 0)), 16.0),
			str(_rpm(w, Vector3i(0, 3, 0))))
	_ok("not yet a quarter: the 2x1 still", _is_brick(0, 2, 0, 2, 1))
	_ticks(w, 9)
	_ok("a quarter turn of the shaft: the 2x1 turned a quarter left, the 1x2 at (0, 0)", _is_brick(0, 2, 0, 1, 2)
			and int(w.devices[Vector3i(0, 3, 0)].get("turns", 0)) == 3, str(_placed))
	_ok("held up on it: the collapse leaves it", w.holds(PackedInt32Array([0, 6, 0, 1, 2, 5])))
	w.use_device(Vector3i(-1, 0, 0), "use")
	_ticks(w, 20)
	_ok("the motor off: it turns no more", _is_brick(0, 2, 0, 1, 2))
	w.free()


func _pulley() -> void:
	print("pulley")
	var w := _wiring_b()
	for z in 2:
		for y in 9:
			_cells[Vector3i(0, y, z)] = 4
	var p := Vector3i(0, 9, 0)
	_put(w, p, &"rope_pulley", 0)                       # rope down x = 1; its axis z
	_put(w, Vector3i(0, 9, 1), &"motor", 2, 1)          # 32 rpm about +z
	_put(w, Vector3i(-1, 9, 1), &"lever")
	_brick(1, 0, 0)
	_ticks(w, 1)
	_ok("its rope hooks the brick on the ground (%s)" % w.readout({"device": p}), w.readout({"device": p}).contains("hooked 1 bricks"))
	w.use_device(Vector3i(-1, 9, 1), "use")
	_ticks(w, 11)
	_ok("turned +32 rpm: wound up a course in about half a turn", _is_brick(1, 1, 0) and not _is_brick(1, 0, 0), str(_placed))
	_ok("held on its rope: the collapse leaves it", w.holds(PackedInt32Array([1, 3, 0, 1, 1, 5])))
	w.use_device(Vector3i(0, 9, 1), "use2")   # the motor the other way
	_ticks(w, 11)
	_ok("turned back: let down to the ground", _is_brick(1, 0, 0))
	_ticks(w, 12)
	_ok("on the ground it stalls (%s)" % w.readout({"device": p}), _is_brick(1, 0, 0)
			and str(w.devices[p].get("stall", "")) != "")
	w.free()


func _pump() -> void:
	print("pump")
	var w := _wiring()
	var fl := {Vector3i(0, 0, 0): {"fluid": BrickFluid.WATER, "kind": BrickFluid.STILL, "units": 2, "amount": 1, "capacity": 3}}
	WiringPipes.fluid_fn = func(cell: Vector3i) -> Dictionary: return fl.get(cell, {})
	_put(w, Vector3i(-1, 0, -1), &"lever")
	_put(w, Vector3i(0, 0, -1), &"motor", 2, 1)        # 32 rpm about +z
	_put(w, Vector3i(0, 0, 0), &"mechanical_pump", 2)
	for x in range(1, 4):
		w.place_cable(Vector3i(x, 0, 0), false, true)
	w.use_device(Vector3i(-1, 0, -1), "use")
	_ticks(w, WiringPipes.READ_EVERY + 3)
	_ok("turned at 32 rpm, a puddle touching it: its pipes 4 (%d)" % w.level_at(Vector3i(3, 0, 0)), w.level_at(Vector3i(3, 0, 0)) == 4)
	w.use_device(Vector3i(0, 0, -1), "use")   # 64 rpm
	_ticks(w, 3)
	_ok("64 rpm: 8 (%d)" % w.level_at(Vector3i(3, 0, 0)), w.level_at(Vector3i(3, 0, 0)) == 8)
	_ok("its readout (%s)" % w.readout({"device": Vector3i(0, 0, 0)}), w.readout({"device": Vector3i(0, 0, 0)}).contains("gives 8"))
	w.use_device(Vector3i(-1, 0, -1), "use")
	_ticks(w, 3)
	_ok("stopped: 0", w.level_at(Vector3i(3, 0, 0)) == 0)
	WiringPipes.fluid_fn = Callable()
	w.free()


func _held() -> void:
	print("held")
	var w := _wiring()
	_put(w, Vector3i(0, 0, 0), &"motor", Kinetics.FACE_UP)
	_put(w, Vector3i(0, 3, 0), &"shaft", Kinetics.FACE_UP)    # on the motor
	_put(w, Vector3i(0, 6, 0), &"cog", 0)                     # on the shaft, level
	_put(w, Vector3i(1, 6, 0), &"shaft", 0)                   # hangs on the cog's axle
	_put(w, Vector3i(5, 6, 0), &"shaft", 0)                   # alone in the air
	w.check()
	_ok("on ground, on a part, or on a part's axle: held", [Vector3i(0, 3, 0), Vector3i(0, 6, 0), Vector3i(1, 6, 0)].all(
			func(c): return w.devices.has(c)))
	_ok("alone in the air: broken", not w.devices.has(Vector3i(5, 6, 0)))
	w.free()


# --- K6 (Docs/MineKinetics.md 12) ---------------------------------------------------------

func _slope() -> void:
	print("sloped belt")
	var w := _wiring()
	_put(w, Vector3i(-1, 0, 0), &"lever")
	_put(w, Vector3i(0, 0, 0), &"motor", 0, 1)   # 32 rpm about +x
	_put(w, Vector3i(1, 0, 0), &"belt", 2)        # flat, running +z
	for i in 3:
		for y in i:
			_cells[Vector3i(1, y, 1 + i)] = 1     # what each slope stands on
		_put(w, Vector3i(1, i, 1 + i), &"belt_slope", 2)   # rising toward +z
	for y in 3:
		_cells[Vector3i(1, y, 4)] = 1
	_put(w, Vector3i(1, 3, 4), &"belt", 2)        # flat again, a course up
	for y in range(3, 7):
		_cells[Vector3i(1, y, 5)] = 1             # a wall at its end: what rides stops there
	_put(w, Vector3i(3, 0, 1), &"belt", 2)        # a flat belt by itself
	_put(w, Vector3i(3, 0, 2), &"belt_slope", 3)  # rising toward -z: its low end not at the flat one's top
	_ok("its ends: a plate up a stud toward its facing", Kinetics.belt_ends(Vector3i(1, 0, 1), &"belt_slope", 2) == Vector2i(1, 2)
			and Kinetics.belt_ends(Vector3i(1, 0, 1), &"belt_slope", 3) == Vector2i(2, 1)
			and Kinetics.belt_ends(Vector3i(1, 0, 1), &"belt", 2) == Vector2i(1, 1))
	var drops := DroppedItems.new()
	w.drops = drops
	w.use_device(Vector3i(-1, 0, 0), "use")
	_ticks(w, 2)
	var line := [Vector3i(1, 0, 0), Vector3i(1, 0, 1), Vector3i(1, 1, 2), Vector3i(1, 2, 3), Vector3i(1, 3, 4)]
	_ok("a flat belt, three sloped ones a course up and a flat one at the top run as one (32 rpm)",
			line.all(func(c): return is_equal_approx(_rpm(w, c), 32.0)), str(line.map(func(c): return _rpm(w, c))))
	var feet := Vector3(1.5 * w._stud, 1.5 * w._plate, 1.5 * w._stud)
	var under = Kinetics.under(w, feet)
	var m := Kinetics.motion_at(w, Vector3i(1, 0, 1), feet) if under != null else [Vector3.ZERO, 0.0]
	var v := Vector3(m[0])
	_ok("standing on a slope: carried up it (+z, and up a plate a stud)", under == Vector3i(1, 0, 1) and v.z > 0.1
			and is_equal_approx(v.y, v.z * w._plate / w._stud), str(m))
	drops.drops.append({"stack": ItemStack.make(&"stone", 5), "pos": Vector3(1.5 * w._stud, w._plate + 0.01, 0.3 * w._stud),
			"vel": Vector3.ZERO, "age": 0.0, "node": null, "rest": true})
	var mid_y := 0.0
	for i in 45:
		_ticks(w, 1)
		var dp: Vector3 = drops.drops[0].pos
		if dp.z > 2.5 * w._stud and dp.z < 2.6 * w._stud:
			mid_y = dp.y
	var end: Vector3 = drops.drops[0].pos
	_ok("a drop rides up the slope on its top (%.3f m at its middle, %.3f m at the top)" % [mid_y, end.y],
			absf(mid_y - 2.5 * w._plate) < 0.03 and end.z > 4.0 * w._stud and absf(end.y - 4.0 * w._plate) < 0.03, str(end))
	w.use_device(Vector3i(0, 0, 0), "use2")   # the motor the other way
	_ticks(w, 50)
	var back: Vector3 = drops.drops[0].pos
	_ok("turned back: it rides down again (%s)" % str(back), back.z < 1.0 * w._stud and back.y < 1.2 * w._plate + 0.02)
	_ok("a slope whose end does not meet a belt's top is not joined to it", _rpm(w, Vector3i(3, 0, 2)) == 0.0)
	drops.free()
	w.free()


## A second wiring over the same cells (a load).
func _wiring_again() -> MineWiring:
	var w := MineWiring.new()
	w.solid_fn = _solid
	w.rect_fn = func(x: int, course: int, z: int) -> Vector4i: return _placed.get(Vector3i(x, course, z), Vector4i())
	w.clear_fn = func(lo: Vector3i, hi: Vector3i) -> Dictionary: return _box_edit(lo, hi, 0)
	w.lay_fn = _box_edit
	w.mark_fn = _mark
	w.bodies_fn = func() -> Array: return []
	root.add_child(w)
	return w


func _hinge() -> void:
	print("hinge bearing")
	var w := _wiring_b()
	var h := Vector3i(0, 0, 0)
	_put(w, Vector3i(-2, 0, 0), &"lever")
	_put(w, Vector3i(-1, 0, 0), &"motor", 0, 0)   # 16 rpm about +x
	_put(w, h, &"hinge_bearing", 0)               # its axle x, its front the stud at x = 1
	_brick(1, 0, 0, 1, 4)                         # the deck: a 1x4 out along +z
	_brick(1, 1, 1, 1, 2)                         # and a 1x2 clutched on it
	_ok("the deck down: held by the hinge (the collapse leaves it)", w.holds(PackedInt32Array([1, 0, 0, 1, 4, 5])))
	w.use_device(Vector3i(-2, 0, 0), "use")
	_ticks(w, 4)
	_ok("turned + (down, into the ground): stalled, the deck where it was (%s)" % str(w.devices[h].get("stall", "")),
			_is_brick(1, 0, 0, 1, 4) and str(w.devices[h].get("stall", "")).contains("in the way") and not w.devices[h].has("swing"))
	w.use_device(Vector3i(-1, 0, 0), "use2")      # the motor the other way: up
	_ticks(w, 3)
	var d: Dictionary = w.devices[h]
	_ok("turned the other way: lifted off the grid, rising (%.0f degrees)" % rad_to_deg(float(d.get("ang", 0.0))),
			d.has("swing") and float(d.ang) < -0.1 and not _is_brick(1, 0, 0, 1, 4) and _solid(1, 0, 0) == 0
			and is_instance_valid(d.swing.get("node")))
	_ticks(w, 12)
	_ok("a quarter turn up and it stops there (%.0f degrees), the shaft still turning" % rad_to_deg(float(d.get("ang", 0.0))),
			is_equal_approx(float(d.ang), -PI * 0.5) and absf(_rpm(w, h)) > 1.0)
	_ok("its readout (%s)" % w.readout({"device": h}), w.readout({"device": h}).contains("-90 degrees (off the grid)"))
	var saved := w.to_save()
	var w2 := _wiring_again()
	w2.restore(saved)
	_ticks(w2, 2)
	var d2: Dictionary = w2.devices[h]
	_ok("saved raised, loaded raised: its bricks still off the grid", d2.has("swing") and (d2.swing.bricks as Array).size() == 2
			and is_equal_approx(float(d2.ang), -PI * 0.5) and _solid(1, 0, 0) == 0)
	w2.free()
	_cells[Vector3i(1, 3, 1)] = 1                 # something where the deck comes down through
	w.use_device(Vector3i(-1, 0, 0), "use2")      # down again
	_ticks(w, 6)
	_ok("coming down into a brick: stopped short (%s)" % str(d.get("stall", "")), d.has("swing") and float(d.ang) < -0.2
			and str(d.get("stall", "")).contains("in the way"))
	_cells.erase(Vector3i(1, 3, 1))
	_ticks(w, 14)
	_ok("cleared: down and laid as bricks again, where they were", not d.has("swing") and _is_brick(1, 0, 0, 1, 4)
			and _is_brick(1, 1, 1, 1, 2) and float(d.ang) == 0.0, str(_placed))
	# 13: raised again, the 1x2's place filled, the hinge taken away: the deck
	# laid back, the 1x2 with no room dropped (as items, in survival).
	w.use_device(Vector3i(-1, 0, 0), "use2")
	_ticks(w, 15)
	var dropped0 := KineticSwing.dropped
	_cells[Vector3i(1, 4, 1)] = 1
	w.remove_device(h, false)
	_ok("13: the hinge taken while raised: the deck laid back, the brick with no room dropped (%d)" % (KineticSwing.dropped - dropped0),
			_is_brick(1, 0, 0, 1, 4) and KineticSwing.dropped - dropped0 == 1)
	w.free()


func _sails() -> void:
	print("sails of bricks")
	var w := _wiring_b()
	var c := Vector3i(0, 12, 0)
	_put(w, c, &"windmill", 1)                 # its axle x, its sails at x = -1
	_put(w, c + Vector3i(1, 0, 0), &"shaft", 0)
	_ticks(w, 2)
	_ok("no bricks on its front: its drawn sails", not bool(w.devices[c].get("brick_sails", false))
			and absf(_rpm(w, c)) > 1.0)
	# A cross of bricks on its front: a 1x7 across, two up, two down, and one
	# more up (lopsided, to see a half turn mirror it).
	var cross := [[-1, 4, -3, 1, 7], [-1, 5, 0, 1, 1], [-1, 6, 0, 1, 1], [-1, 3, 0, 1, 1], [-1, 2, 0, 1, 1], [-1, 7, 0, 1, 1]]
	for b in cross:
		_brick(b[0], b[1], b[2], b[3], b[4])
	var d: Dictionary = w.devices[c]
	_ok("half a turn round maps a brick onto the grid (course 7 -> 1, a 1x2 at z 1 -> z -2)",
			KineticSwing._half(c, d, {"rect": Vector4i(-1, 1, 1, 2), "course": 7, "cols": [Vector2i(-1, 1), Vector2i(-1, 2)], "mat": 5}).course == 1
			and KineticSwing._half(c, d, {"rect": Vector4i(-1, 1, 1, 2), "course": 7, "cols": [Vector2i(-1, 1), Vector2i(-1, 2)], "mat": 5}).rect == Vector4i(-1, -2, 1, 2))
	_ticks(w, 3)
	_ok("bricks on its front are its sails: lifted and turned (%.0f degrees)" % rad_to_deg(float(d.get("ang", 0.0))),
			bool(d.get("brick_sails", false)) and d.has("swing") and absf(float(d.ang)) > 0.05 and _solid(-1, 12, 0) == 0
			and (d.swing.bricks as Array).size() == cross.size())
	_ok("12 studs of sail: it drives 384 SU (%d)" % int(Kinetics.capacity_of(d)), is_equal_approx(Kinetics.capacity_of(d), 384.0))
	_cells[Vector3i(-1, 18, 2)] = 1            # into the sails' sweep, not where they lie
	_ticks(w, 2)
	_ok("something in their sweep: it stops (%s)" % str(d.get("blocked", "")), absf(_rpm(w, c)) < 0.01
			and str(d.get("blocked", "")).contains("blocked"))
	_ticks(w, 40)
	var home := cross.all(func(b): return _is_brick(b[0], b[1], b[2], b[3], b[4]))
	var half := cross.all(func(b): return _is_brick(b[0], 8 - int(b[1]), -int(b[2]) - int(b[4]) + 1, b[3], b[4]))
	_ok("stopped: they turn on to a half turn and are laid there (%s)" % ("as built" if home else ("half a turn round" if half else "neither")),
			not d.has("swing") and (home or half), str(_placed))
	_cells.erase(Vector3i(-1, 18, 2))
	_ticks(w, 3)
	_ok("cleared: off again", d.has("swing") and absf(_rpm(w, c)) > 1.0)
	w.free()


func _stagger() -> void:
	print("large cogs side by side")
	var w := _wiring()
	_put(w, Vector3i(0, 0, 0), &"large_cog", Kinetics.FACE_UP)
	_put(w, Vector3i(1, 0, 1), &"large_cog", Kinetics.FACE_UP)   # a diagonal away
	_put(w, Vector3i(5, 0, 0), &"large_cog", Kinetics.FACE_UP)   # alone
	for c in [Vector3i(0, 0, 0), Vector3i(1, 0, 1), Vector3i(5, 0, 0)]:
		w._show_device(c)
	var look := func(c: Vector3i) -> Array:
		var out: Array = []
		for t in w.devices[c].node.get_meta("turning", []):
			out.append([(t as Node3D).get_meta("col") == Kinetics.COL_IRON, snappedf((t as Node3D).position.y, 0.001), snappedf((t as Node3D).scale.y, 0.01)])
		return out
	var a: Array = look.call(Vector3i(0, 0, 0))
	var b: Array = look.call(Vector3i(1, 0, 1))
	var lone: Array = look.call(Vector3i(5, 0, 0))
	var wood_a: Array = a.filter(func(e): return not e[0])
	var wood_b: Array = b.filter(func(e): return not e[0])
	_ok("13: two large cogs a diagonal apart drawn thin at two heights, their axles whole (%s / %s)" % [str(a), str(b)],
			not wood_a.is_empty() and wood_a[0][2] < 0.5 and wood_b[0][2] < 0.5 and wood_a[0][1] != wood_b[0][1]
			and a.filter(func(e): return e[0]).all(func(e): return e[1] == 0.0 and e[2] == 1.0))
	_ok("13: a large cog alone drawn whole (%s)" % str(lone), lone.all(func(e): return e[1] == 0.0 and e[2] == 1.0))
	w.free()
