extends SceneTree

## Stage 5d, the medium parts (Docs/MineWiring.md 40.3, 42): the rules, on a
## ground of the probe's own (flat, solid under plate 0) with placed bricks
## of its own (as wiring_parts_probe's). What the real world does is
## --gate=wiring's (--medium).
##
##     godot --headless --path . --script res://tools/probes/wiring_medium_probe.gd
##
## What each group is for:
##   crusher   a piston pushing a brick into a body standing in front hurts
##             it once (the probe's hurt_fn, whole body); one standing on the
##             pushed brick rides and is not hurt; a piston pushing into air
##             hurts nobody.
##   blade     powered, it swings and hurts a body in its sweep (in front),
##             again 5 ticks later; one behind it is never hurt; unpowered
##             nothing.
##   who       a pressure tile and a motion sensor set to players only press
##             or see only the player (the probe's players_fn), set to
##             creatures only only the other bodies; a pushable-block weight
##             counts for "anyone" only.
##   weight    two bodies on a weight plate: 10; one: 5; none: 0.
##   sound     a shot heard 5 m off: 15, back to 0 a second later; one 40 m
##             off with a reach of 8: nothing; reach 16 (RMB) hears 12 m; a
##             player running near (the probe's clock): heard; walking: not.
##   turret    arrows in its slots, a body 6 studs off +x: unpowered nothing;
##             powered it fires one, aimed at it; the body moved to +z: it
##             turns (aim, facing +z) and fires again 10 ticks later; a wall
##             between: it sees nobody, nothing fired; set to players only, a
##             creature is left alone.
##   laser     a laser +x into a receiver 5 studs off: lit; a body between
##             cuts it (dark, "a body"); glass between lets it through, stone
##             stops it; a mirror "/" turns +x to +z into a receiver round the
##             corner, flipped it misses; set to "while powered", unpowered:
##             dark.
##   float     a float brick on the ground, a placed brick on it: no water,
##             it stays; water beside it up to the course over it: it rises a
##             course with the brick; higher water: another; drained: it sinks
##             back down to the ground, the brick still on it; alone, it
##             rises too.
##   smoke     a motion sensor sees a creature 4 studs off; a smoke vent beside
##             it powered: smoke in front, the sensor no longer sees it; the
##             vent off: the smoke lingers 3 s, then it is gone and seen again.
##   boulder   on the ground, unpowered: it waits; powered: let go (the part
##             gone, a roll counted); one whose ground is dug out from under
##             it: let go too, never just broken; the damage by speed: none
##             under 1.5 m/s, more when faster, 1.5 at most.
##   floors    feet on a glue tile read "glue", on an ice tile "ice", beside
##             them ""; a Pawn's floor_speed and floor_grip start at 1.
##   primed    a dropper with a primed grenade lets it fall live (thrown onto
##             the ground under its front, not dropped as a pickup); a plain
##             grenade it still drops as a pickup. The bow is an item of kind
##             bow, the primed grenade of kind grenade.
var _pass := 0
var _fail := 0
var _extra := {}
var _holes := {}
var _placed := {}
var _bodies: Array = []
var _w: MineWiring = null
var _stone := 1
var _rolls: Array = []


func _ok(what: String, cond: bool, detail: String = "") -> void:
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
		return int(_extra[c])
	return _stone if y < 0 else 0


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


var _hurts: Array = []


## A placed brick sx x sz at course `course`, its low corner (x, z).
func _brick(x: int, course: int, z: int, sx := 1, sz := 1, mat := 5) -> void:
	var lo := Vector3i(x, course * 3, z)
	var hi := Vector3i(x + sx - 1, course * 3 + 2, z + sz - 1)
	_box_edit(lo, hi, mat)
	_mark(lo, hi, mat)


func _init() -> void:
	ItemCatalog.load_all(true)
	var names := Array(BrickTerrain.material_names())
	_stone = maxi(names.find("stone"), 1)
	_w = MineWiring.new()
	_w.solid_fn = _solid
	_w.bodies_fn = func() -> Array: return _bodies
	_w.rect_fn = func(x: int, course: int, z: int) -> Vector4i: return _placed.get(Vector3i(x, course, z), Vector4i())
	_w.clear_fn = func(lo: Vector3i, hi: Vector3i) -> Dictionary: return _box_edit(lo, hi, 0)
	_w.lay_fn = _box_edit
	_w.mark_fn = _mark
	WiringTraps.edit_fn = func(lo: Vector3i, hi: Vector3i, mat: int) -> void: _box_edit(lo, hi, mat)
	WiringFloor.hurt_fn = func(_ww, box: AABB, melees: float, whole := false, skip_above := INF) -> int:
		var n := 0
		for b in _bodies:
			var q: Vector3 = b
			var hit := false
			if whole:
				hit = q.y < skip_above - 0.05 and AABB(q - Vector3(0.3, 0, 0.3), Vector3(0.6, 1.8, 0.6)).intersects(box)
			else:
				hit = box.grow(0.1).has_point(q + Vector3(0, 0.05, 0))
			if hit:
				n += 1
		if n > 0:
			_hurts.append(melees)
		return n
	root.add_child(_w)
	_crusher(_w)
	_blade(_w)
	_who(_w)
	_weight(_w)
	_sound(_w)
	_turret(_w)
	_laser(_w)
	_float(_w)
	_smoke(_w)
	_boulder(_w)
	_floors(_w)
	_primed(_w)
	_items()
	WiringTraps.edit_fn = Callable()
	WiringFloor.hurt_fn = Callable()
	WiringSense.clock_fn = Callable()
	WiringTraps.fluid_fn = Callable()
	_w.queue_free()
	print("WIRING-MEDIUM-PROBE %s (%d ok, %d fail)" % ["PASS" if _fail == 0 else "FAIL", _pass, _fail])
	quit(0 if _fail == 0 else 1)


func _fresh(w: MineWiring) -> void:
	w.clear()
	_extra.clear()
	_holes.clear()
	_placed.clear()
	_bodies.clear()
	_hurts.clear()
	w.tick()


func _ticks(w: MineWiring, n: int) -> void:
	for i in n:
		w.tick()


## A body's feet at the middle of stud (x, z), plate y.
func _at(w: MineWiring, x: int, y: int, z: int) -> Vector3:
	return Vector3((x + 0.5) * w._stud, y * w._plate, (z + 0.5) * w._stud)


func _crusher(w: MineWiring) -> void:
	print("crusher")
	_fresh(w)
	var p := Vector3i(0, 0, 0)
	var lev := Vector3i(0, 0, -1)
	w.place_device(p, &"piston", false, false, 0)
	w.place_device(lev, &"lever")
	_brick(1, 0, 0)
	_bodies.append(_at(w, 2, 0, 0))      # in front of the brick, on the ground
	_bodies.append(_at(w, 1, 3, 0))      # standing on the brick
	_ticks(w, 2)
	w.use_device(lev)
	_ticks(w, 2)
	_ok("the piston pushes the brick into the one in front: hurt once (%s)" % [_hurts], _hurts.size() == 1
			and w.crushed == 1)
	_ok("the one standing on it rode and was not hurt", w.crushed == 1)
	_fresh(w)
	w.place_device(p, &"piston", false, false, 0)
	w.place_device(lev, &"lever")
	_brick(1, 0, 0)
	_bodies.append(_at(w, 5, 0, 0))
	_ticks(w, 2)
	var c0 := w.crushed
	w.use_device(lev)
	_ticks(w, 2)
	_ok("pushing into air hurts nobody", _hurts.is_empty() and w.crushed == c0)


func _blade(w: MineWiring) -> void:
	print("blade")
	_fresh(w)
	var bl := Vector3i(0, 0, 0)
	var lev := Vector3i(0, 0, -1)
	_ok("a blade facing +x and a lever", w.place_device(bl, &"blade", false, false, 0) and w.place_device(lev, &"lever"))
	_bodies.append(_at(w, 2, 0, 0))       # in its sweep
	_bodies.append(_at(w, -3, 0, 0))      # behind it
	_ticks(w, 6)
	_ok("unpowered: still, nobody hurt", not bool(w.devices[bl].on) and _hurts.is_empty())
	w.use_device(lev)
	_ticks(w, 2)
	_ok("powered: swinging, the one in front hurt once", bool(w.devices[bl].on) and _hurts.size() == 1
			and int(w.devices[bl].get("hurt", 0)) == 1)
	_ticks(w, 6)
	_ok("again 5 ticks later, the one behind never", _hurts.size() == 2 and int(w.devices[bl].hurt) == 2)
	w.use_device(lev)
	_ticks(w, 12)
	_ok("off: still, no more", not bool(w.devices[bl].on) and _hurts.size() == 2)


var _players: Array = []


func _who(w: MineWiring) -> void:
	print("who")
	_fresh(w)
	w.players_fn = func() -> Array: return _players
	var pt := Vector3i(0, 0, 0)
	w.place_device(pt, &"pressure_tile")
	var d: Dictionary = w.devices[pt]
	var on_tile := _at(w, 0, 1, 0)
	_bodies.append(on_tile)        # a creature on the tile
	_players.clear()
	_ticks(w, 2)
	_ok("anyone: a creature presses it", int(d.out) == 15)
	w.use_device(pt)
	_ticks(w, 8)
	_ok("RMB, players only: the creature does not (%s)" % w.readout({"device": pt}), int(d.out) == 0
			and w.readout({"device": pt}).contains("players only"))
	_players.append(on_tile)       # that body is the player now
	_ticks(w, 2)
	_ok("the player does", int(d.out) == 15)
	w.use_device(pt)
	_ticks(w, 8)
	_ok("creatures only: the player does not", int(d.out) == 0)
	_players.clear()
	_ticks(w, 2)
	_ok("a creature does", int(d.out) == 15)
	_bodies.clear()
	# A motion sensor facing +x, a body 3 studs in front.
	var ms := Vector3i(0, 0, 5)
	w.place_device(ms, &"motion_sensor", false, false, 0)
	var m: Dictionary = w.devices[ms]
	_bodies.append(_at(w, 3, 0, 5))
	_ticks(w, 3)
	_ok("a motion sensor sees a creature", int(m.out) == 15)
	w.use_device(ms, "use2")
	_ticks(w, 8)
	_ok("shift + RMB, players only: it does not", int(m.out) == 0)
	_players.append(_bodies[0])
	_ticks(w, 3)
	_ok("the player it does", int(m.out) == 15)
	w.players_fn = func() -> Array: return []


func _weight(w: MineWiring) -> void:
	print("weight")
	_fresh(w)
	var wp := Vector3i(0, 0, 0)
	_ok("a weight plate", w.place_device(wp, &"weight_plate"))
	_ticks(w, 2)
	_ok("nothing on it: 0", int(w.devices[wp].out) == 0)
	_bodies.append(_at(w, 0, 1, 0))
	_ticks(w, 2)
	_ok("one body: %d (half of 15)" % WiringSense.WEIGHT_BODY, int(w.devices[wp].out) == WiringSense.WEIGHT_BODY)
	_bodies.append(_at(w, 0, 1, 0) + Vector3(0.05, 0, 0))
	_ticks(w, 2)
	_ok("two: %d (%s)" % [2 * WiringSense.WEIGHT_BODY, w.readout({"device": wp})],
			int(w.devices[wp].out) == 2 * WiringSense.WEIGHT_BODY)


var _now := 0.0


func _sound(w: MineWiring) -> void:
	print("sound")
	_fresh(w)
	_now = 100.0
	WiringSense.clock_fn = func() -> float: return _now
	w.players_fn = func() -> Array: return _players
	_players.clear()
	var ss := Vector3i(0, 0, 0)
	_ok("a sound sensor (reach 8 m)", w.place_device(ss, &"sound_sensor"))
	var d: Dictionary = w.devices[ss]
	var at: Vector3 = w.device_box(ss).get_center()
	_ticks(w, 2)
	_ok("quiet: 0", int(d.out) == 0)
	w.hear(at + Vector3(5, 0, 0), 60.0, "a shot")
	w.tick()
	_ok("a shot 5 m off: 15 (%s)" % d.get("last", ""), int(d.out) == 15 and str(d.get("last", "")) == "a shot")
	_ticks(w, 12)
	_ok("a second later: 0", int(d.out) == 0)
	w.hear(at + Vector3(40, 0, 0), 60.0, "a shot")
	w.tick()
	_ok("one 40 m off: nothing", int(d.out) == 0)
	w.use_device(ss)
	w.hear(at + Vector3(12, 0, 0), 60.0, "a blast")
	w.tick()
	_ok("RMB, reach 16: it hears 12 m (%s)" % w.readout({"device": ss}), int(d.out) == 15)
	_ticks(w, 12)
	# Footsteps: a player 3 m off walking (2 m/s), then running (8 m/s).
	_players.append(at + Vector3(3, 0, 0))
	for i in 6:
		_now += 0.1
		_players[0] = (_players[0] as Vector3) + Vector3(0, 0, 0.2)
		w.tick()
	_ok("walking near: not heard", int(d.out) == 0)
	for i in 3:
		_now += 0.1
		_players[0] = (_players[0] as Vector3) + Vector3(0, 0, 0.8)
		w.tick()
	_ok("running near: heard (%s)" % d.get("last", ""), int(d.out) == 15 and str(d.last) == "someone running")
	w.players_fn = func() -> Array: return []


func _turret(w: MineWiring) -> void:
	print("turret")
	_fresh(w)
	w.players_fn = func() -> Array: return []
	var t := Vector3i(0, 0, 0)
	var lev := Vector3i(-1, 0, 0)
	_ok("a turret and a lever", w.place_device(t, &"turret", false, false, 0) and w.place_device(lev, &"lever"))
	var d: Dictionary = w.devices[t]
	d.slots[0] = ItemStack.make(&"arrow", 5)
	_bodies.append(_at(w, 6, 0, 0))
	_ticks(w, 12)
	_ok("unpowered: nothing fired", d.slots[0].count == 5)
	w.use_device(lev)
	_ticks(w, 2)
	_ok("powered: one arrow, aimed at the body (%s)" % [d.get("aim", Vector3.ZERO)], d.slots[0].count == 4
			and (d.aim as Vector3).x > 0.8 and str(d.get("last", "")).begins_with("arrow"))
	_bodies[0] = _at(w, 0, 0, 6)
	_ticks(w, 11)
	_ok("the body at +z: turned to it, fired again (facing %d)" % int(d.facing), d.slots[0].count == 3
			and (d.aim as Vector3).z > 0.8 and int(d.facing) == 2)
	for y in 6:
		_extra[Vector3i(0, y, 3)] = _stone
		_extra[Vector3i(-1, y, 3)] = _stone
		_extra[Vector3i(1, y, 3)] = _stone
	_ticks(w, 22)
	_ok("a wall between: it sees nobody, nothing fired (%s)" % w.readout({"device": t}), d.slots[0].count == 3
			and w.readout({"device": t}).contains("sees nobody"))
	_extra.clear()
	w.use_device(t, "use2")
	_ticks(w, 22)
	_ok("players only: the creature is left alone", d.slots[0].count == 3 and w.readout({"device": t}).contains("players only"))


func _laser(w: MineWiring) -> void:
	print("laser")
	_fresh(w)
	var lz := Vector3i(0, 0, 0)
	var rx := Vector3i(5, 0, 0)
	_ok("a laser facing +x, a receiver 5 studs off", w.place_device(lz, &"laser", false, false, 0)
			and w.place_device(rx, &"laser_receiver"))
	_ticks(w, 2)
	_ok("lit (%s)" % w.readout({"device": lz}), int(w.devices[rx].out) == 15 and w.readout({"device": lz}).contains("a receiver"))
	_bodies.append(_at(w, 3, 0, 0))
	_ticks(w, 2)
	_ok("a body between cuts it", int(w.devices[rx].out) == 0 and str(w.devices[lz].get("stop", "")) == "a body")
	_bodies.clear()
	var glass := MineBuildings.glass_material()
	for y in 3:
		_extra[Vector3i(2, y, 0)] = glass
	_ticks(w, 2)
	_ok("glass between lets it through", int(w.devices[rx].out) == 15)
	for y in 3:
		_extra[Vector3i(2, y, 0)] = _stone
	_ticks(w, 2)
	_ok("stone stops it", int(w.devices[rx].out) == 0 and str(w.devices[lz].stop) == "a wall")
	_extra.clear()
	# Round a corner.
	var l2 := Vector3i(0, 0, 10)
	var mr := Vector3i(4, 0, 10)
	var r2 := Vector3i(4, 0, 13)
	w.place_device(l2, &"laser", false, false, 0)
	w.place_device(mr, &"mirror")
	w.place_device(r2, &"laser_receiver")
	_ticks(w, 2)
	_ok("a mirror / turns +x to +z into a receiver round the corner", int(w.devices[r2].out) == 15)
	w.use_device(mr)
	_ticks(w, 2)
	_ok("flipped (\\): it misses (%s)" % w.readout({"device": mr}), int(w.devices[r2].out) == 0)
	w.use_device(mr)
	w.use_device(l2)
	_ticks(w, 2)
	_ok("the laser set to while powered, unpowered: dark", int(w.devices[r2].out) == 0 and not bool(w.devices[l2].on))
	w.place_device(Vector3i(0, 0, 9), &"lever")
	w.use_device(Vector3i(0, 0, 9))
	_ticks(w, 3)
	_ok("powered: lit again", int(w.devices[r2].out) == 15)


var _water := {}


func _is_brick(x: int, course: int, z: int, sx := 1, sz := 1) -> bool:
	for bx in range(x, x + sx):
		for bz in range(z, z + sz):
			if _placed.get(Vector3i(bx, course, bz), Vector4i()) != Vector4i(x, z, sx, sz):
				return false
			for p in 3:
				if _solid(bx, course * 3 + p, bz) == 0:
					return false
	return true


func _float(w: MineWiring) -> void:
	print("float")
	_fresh(w)
	_water.clear()
	WiringTraps.fluid_fn = func(cell: Vector3i) -> Dictionary:
		return {"fluid": BrickFluid.WATER, "amount": 3} if _water.has(cell) else {"fluid": 0, "amount": 0}
	var f := Vector3i(0, 0, 0)
	_ok("a float brick on the ground", w.place_device(f, &"float_brick"))
	_brick(0, 1, 0)
	_ticks(w, 12)
	_ok("no water: it stays, the brick on it", w.devices.has(f) and _is_brick(0, 1, 0))
	for course in 2:
		_water[Vector3i(1, course, 0)] = true
	_ticks(w, 12)
	_ok("water up to the course over it: up a course with its brick (%s)" % w.readout({"device": Vector3i(0, 3, 0)}),
			w.devices.has(Vector3i(0, 3, 0)) and not w.devices.has(f) and _is_brick(0, 2, 0))
	_water[Vector3i(1, 2, 0)] = true
	_ticks(w, 12)
	_ok("higher water: up another", w.devices.has(Vector3i(0, 6, 0)) and _is_brick(0, 3, 0))
	_water.clear()
	_ticks(w, 30)
	var where := []
	for c in w.devices:
		where.append([c, w.readout({"device": c})])
	_ok("drained: back down on the ground, the brick still on it (%s)" % [where], w.devices.has(f) and _is_brick(0, 1, 0))
	_fresh(w)
	w.place_device(f, &"float_brick")
	for course in 2:
		_water[Vector3i(-1, course, 0)] = true
	_ticks(w, 12)
	_ok("alone, it rises too", w.devices.has(Vector3i(0, 3, 0)))
	_water.clear()
	WiringTraps.fluid_fn = Callable()


func _smoke(w: MineWiring) -> void:
	print("smoke")
	_fresh(w)
	w.players_fn = func() -> Array: return []
	var v := Vector3i(0, 0, 0)
	var lev := Vector3i(-1, 0, 0)
	var ms := Vector3i(0, 0, 2)
	_ok("a smoke vent facing +x, a lever, a motion sensor beside it", w.place_device(v, &"smoke_vent", false, false, 0)
			and w.place_device(lev, &"lever") and w.place_device(ms, &"motion_sensor", false, false, 0))
	_bodies.append(_at(w, 4, 0, 2))
	_ticks(w, 3)
	_ok("no smoke: the sensor sees the creature", w.smokes.is_empty() and int(w.devices[ms].out) == 15)
	w.use_device(lev)
	_ticks(w, 8)
	_ok("the vent powered: smoke in front, the sensor does not see through it (%s)" % w.readout({"device": v}),
			w.smokes.size() == 1 and int(w.devices[ms].out) == 0)
	_ok("WiringSmoke.blocks a line through it", WiringSmoke.blocks(w, _at(w, 0, 1, 2), _at(w, 6, 1, 2)))
	w.use_device(lev)
	_ticks(w, 20)
	_ok("off: it lingers", w.smokes.size() == 1)
	_ticks(w, 20)
	_ok("3 s later gone, the creature seen again", w.smokes.is_empty() and int(w.devices[ms].out) == 15)


func _boulder(w: MineWiring) -> void:
	print("boulder")
	_fresh(w)
	var b := Vector3i(0, 0, 0)
	var lev := Vector3i(-1, 0, 0)
	_ok("a boulder (2 x 2) and a lever", w.place_device(b, &"boulder", false, false, 0) and w.place_device(lev, &"lever"))
	_ticks(w, 4)
	_ok("unpowered, on the ground: it waits", w.devices.has(b))
	var r0 := w.boulders_rolled
	w.use_device(lev)
	_ticks(w, 2)
	_ok("powered: let go", not w.devices.has(b) and w.boulders_rolled == r0 + 1)
	_fresh(w)
	w.place_device(b, &"boulder", false, false, 0)
	_ticks(w, 2)
	for x in 3:
		for z in 3:
			_holes[Vector3i(x - 1, -1, z - 1)] = true
	w.check(Vector3i(-2, -2, -2), Vector3i(3, 6, 3))
	_ticks(w, 2)
	_ok("its ground dug out: let go, not broken", not w.devices.has(b) and w.boulders_rolled == r0 + 2)
	_ok("damage by speed", is_zero_approx(WiringBoulder.hit_melees(1.0)) and WiringBoulder.hit_melees(4.0) > 0.5
			and is_equal_approx(WiringBoulder.hit_melees(30.0), 1.5))


func _floors(w: MineWiring) -> void:
	print("floors")
	_fresh(w)
	_ok("a glue tile and an ice tile", w.place_device(Vector3i(0, 0, 0), &"glue_tile") and w.place_device(Vector3i(2, 0, 0), &"ice_tile"))
	_ok("feet on the glue: glue", WiringFloor.ground_of(w, _at(w, 0, 1, 0)) == "glue")
	_ok("feet on the ice: ice", WiringFloor.ground_of(w, _at(w, 2, 1, 0)) == "ice")
	_ok("beside them: nothing", WiringFloor.ground_of(w, _at(w, 1, 0, 0)) == "")
	var pw := Pawn.new()
	_ok("a pawn's legs and grip start at 1", is_equal_approx(pw.floor_speed, 1.0) and is_equal_approx(pw.floor_grip, 1.0))
	pw.free()


func _primed(w: MineWiring) -> void:
	print("primed")
	_fresh(w)
	var dr := Vector3i(0, 3, 0)
	var lev := Vector3i(-1, 3, 0)
	for y in 3:
		_extra[Vector3i(0, y, 0)] = _stone
		_extra[Vector3i(-1, y, 0)] = _stone
	_ok("a dropper on a pillar facing +x, a lever", w.place_device(dr, &"dropper", false, false, 0) and w.place_device(lev, &"lever"))
	var d: Dictionary = w.devices[dr]
	d.slots[0] = ItemStack.make(&"primed_grenade", 2)
	w.use_device(lev)
	_ticks(w, 2)
	_ok("a primed grenade falls live onto the ground under its front (%s, %s)" % [d.get("last", ""), d.get("grenade_to", "")],
			str(d.get("last", "")).begins_with("primed") and d.get("grenade_to") == Vector3i(1, 0, 0) and d.slots[0].count == 1)
	d.slots[0] = ItemStack.make(&"grenade", 1)
	w.use_device(lev)
	_ticks(w, 2)
	w.use_device(lev)
	_ticks(w, 2)
	_ok("a plain grenade it still drops as a pickup (%s)" % d.get("last", ""), str(d.get("last", "")) == "drop grenade")
	_ok("the bow is of kind bow, the primed grenade of kind grenade", ItemCatalog.kind(&"bow") == "bow"
			and ItemCatalog.kind(&"primed_grenade") == "grenade")


func _items() -> void:
	print("items")
	for id in [&"blade", &"weight_plate", &"sound_sensor", &"turret", &"laser", &"mirror", &"laser_receiver", &"float_brick", &"smoke_vent", &"boulder", &"glue_tile", &"ice_tile"]:
		var def := ItemCatalog.get_def(id)
		_ok("%s: a device item, in the wiring guide" % id, str(def.get("kind", "")) == "device"
				and WiringGuide.part_text(id).contains(str(def.name).to_upper()))
