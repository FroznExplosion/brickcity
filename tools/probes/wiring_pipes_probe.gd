extends SceneTree

## Hydraulics, part a (Docs/MineWiring.md 32): pipes, the intake, the valve
## and the pressure sensor -- the rules, on a ground of the probe's own (flat,
## solid under plate 0) and water of its own (WiringPipes.fluid_fn: course
## cell -> BrickFluid.cell_info's shape). What the real water gives is
## --gate=wiring's.
##
##     godot --headless --path . --script res://tools/probes/wiring_pipes_probe.gd
##
## What each group is for:
##   pipes    pipes that touch are one net marked `pipe`; a pipe never joins a
##            wire laid against it; a pipe climbs a brick like a wire.
##   intake   pressure = whole bricks of STILL water over it (2.5 bricks: 2),
##            15 at most; a puddle (under a brick) 0; source, running,
##            falling water and lava 0; the water read again within
##            READ_EVERY ticks after it changes; the pipes beside it carry it.
##   apart    a lamp beside a pressured pipe stays dark; a lever beside a pipe
##            does not give it pressure; a cut pipe's far side loses it.
##   valve    shut: the far pipes 0; powered by a lever: they take the near
##            side's pressure; power gone: 0 again; RMB opens it by hand; an
##            intake right beside a valve feeds through it; two valves in a
##            row pass it along.
##   sensor   reads a pipe's pressure as a wire level (a wire beside it, a
##            lamp lit, a comparator against it); an intake right beside it.
##   wrench   the readouts say pipe, pressure, open or shut.
##   save     pipes stay pipes (not wires), a valve opened by hand stays open,
##            the pressure comes back.
## Part b (Docs/MineWiring.md 33):
##   pump     powered and touching still water (its own course, beside it or
##            over it): 15 to its pipes however shallow; unpowered 0; dry 0;
##            touching only a source 0; it feeds a valve right beside it.
##   ram      a hydraulic piston (facing up, the probe's own placed bricks):
##            no pressure, in; a lever beside it does nothing; pressure 5
##            pushes a stack of 5, comes in at 0; a stack of 6 stalls at 5
##            ("more than 5") and goes once the cistern is 6 deep; at 15 it
##            pushes 13 (past a wired piston's 12); a pump drives it; the
##            readout says the pressure and the limit.

var _pass := 0
var _fail := 0
var _fluid := {}
var _w: MineWiring = null


func _ok(what: String, cond: bool, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  ok   %s" % what)
	else:
		_fail += 1
		print("  FAIL %s%s" % [what, (" -- " + detail) if detail else ""])


var _extra := {}
var _holes := {}
var _placed := {}


func _solid(x: int, y: int, z: int) -> int:
	var c := Vector3i(x, y, z)
	if _holes.has(c):
		return 0
	if _extra.has(c):
		return int(_extra[c]) if _extra[c] is int else 1
	return 1 if y < 0 else 0


## A course of water at (x, course, z): `units` half tiles (6 = full).
func _water(x: int, course: int, z: int, units: int, kind := BrickFluid.STILL, fluid := BrickFluid.WATER) -> void:
	_fluid[Vector3i(x, course, z)] = {"fluid": fluid, "kind": kind, "units": units,
			"amount": ceili(units / 2.0), "capacity": 3}


## A column of still water over (x, z): `bricks` deep (2.5 = two full and a half).
func _pond(x: int, z: int, bricks: float) -> void:
	var units := roundi(bricks * 6.0)
	var course := 0
	while units > 0:
		_water(x, course, z, mini(units, 6))
		units -= 6
		course += 1


func _init() -> void:
	ItemCatalog.load_all(true)
	_w = MineWiring.new()
	_w.solid_fn = _solid
	_w.bodies_fn = func() -> Array: return []
	_w.rect_fn = func(x: int, course: int, z: int) -> Vector4i: return _placed.get(Vector3i(x, course, z), Vector4i())
	_w.clear_fn = func(lo: Vector3i, hi: Vector3i) -> Dictionary: return _box_edit(lo, hi, 0)
	_w.lay_fn = _box_edit
	_w.mark_fn = _mark
	WiringPipes.fluid_fn = func(cell: Vector3i) -> Dictionary: return _fluid.get(cell, {})
	root.add_child(_w)
	_pipes(_w)
	_intake(_w)
	_apart(_w)
	_valve(_w)
	_sensor(_w)
	_save(_w)
	_pump(_w)
	_ram(_w)
	WiringPipes.fluid_fn = Callable()
	_w.queue_free()
	print("WIRING-PIPES-PROBE %s (%d ok, %d fail)" % ["PASS" if _fail == 0 else "FAIL", _pass, _fail])
	quit(0 if _fail == 0 else 1)


func _ticks(w: MineWiring, n: int) -> void:
	for i in n:
		w.tick()


func _fresh(w: MineWiring) -> void:
	w.clear()
	_fluid.clear()
	_extra.clear()
	_holes.clear()
	_placed.clear()
	_ticks(w, 1)


func _run(w: MineWiring, from: Vector3i, n: int, pipe := true) -> void:
	for i in n:
		w.place_cable(from + Vector3i(i, 0, 0), false, pipe)


func _pipes(w: MineWiring) -> void:
	print("pipes")
	_fresh(w)
	_ok("a pipe is laid on the ground", w.place_cable(Vector3i(0, 0, 0), false, true) and w.pipes.has(Vector3i(0, 0, 0)))
	_run(w, Vector3i(1, 0, 0), 3)
	_ticks(w, 1)
	var id: int = w.net_of[Vector3i(0, 0, 0)]
	_ok("four pipes that touch are one pipe net", w.nets.size() == 1 and w.nets[id].cells.size() == 4
			and bool(w.nets[id].pipe))
	w.place_cable(Vector3i(4, 0, 0))   # a wire against the run's end
	w.place_cable(Vector3i(5, 0, 0))
	_ticks(w, 1)
	_ok("a wire laid against it is a net of its own (%d nets)" % w.nets.size(),
			w.nets.size() == 2 and w.net_of[Vector3i(4, 0, 0)] != w.net_of[Vector3i(3, 0, 0)]
			and not bool(w.nets[w.net_of[Vector3i(4, 0, 0)]].pipe))
	# A step of a brick: ground raised under (0..2, 0..2, 3).
	for x in range(0, 3):
		for y in range(0, 3):
			_extra[Vector3i(x, y, 3)] = true
	w.place_cable(Vector3i(0, 0, 2), false, true)
	w.place_cable(Vector3i(0, 3, 3), false, true)
	w.place_cable(Vector3i(1, 3, 3), false, true)
	_ticks(w, 1)
	_ok("a pipe climbs a brick like a wire", w.net_of[Vector3i(0, 0, 2)] == w.net_of[Vector3i(1, 3, 3)])
	_ok("the builder's pick knows a pipe from a wire", w.pipes.has(Vector3i(1, 3, 3)) and not w.pipes.has(Vector3i(5, 0, 0)))


func _intake(w: MineWiring) -> void:
	print("intake")
	_fresh(w)
	var c := Vector3i(0, 0, 0)
	_pond(0, 0, 2.5)
	_ok("an intake is placed", w.place_device(c, &"intake"))
	_run(w, Vector3i(1, 0, 0), 3)
	_ticks(w, 2)
	_ok("2.5 bricks of still water over it: pressure 2 (%d)" % int(w.devices[c].out), int(w.devices[c].out) == 2)
	_ok("the pipes beside it carry 2 (%d)" % w.level_at(Vector3i(3, 0, 0)), w.level_at(Vector3i(3, 0, 0)) == 2)
	_pond(0, 0, 20.0)
	_ticks(w, WiringPipes.READ_EVERY + 1)
	_ok("20 bricks deep: 15 at most (%d)" % w.level_at(Vector3i(1, 0, 0)), w.level_at(Vector3i(1, 0, 0)) == 15)
	_fluid.clear()
	_water(0, 0, 0, 4)
	_ticks(w, WiringPipes.READ_EVERY + 1)
	_ok("a puddle (under a brick): 0 (%d)" % int(w.devices[c].out), int(w.devices[c].out) == 0)
	for k in [[BrickFluid.SOURCE, "a source (sea, lake, spring)"], [BrickFluid.FLOW, "running water"],
			[BrickFluid.FALL, "falling water"]]:
		_fluid.clear()
		for course in 4:
			_water(0, course, 0, 6, int(k[0]))
		_ticks(w, WiringPipes.READ_EVERY + 1)
		_ok("%s 4 bricks deep: 0 (%d)" % [k[1], int(w.devices[c].out)], int(w.devices[c].out) == 0)
	_fluid.clear()
	for course in 4:
		_water(0, course, 0, 6, BrickFluid.STILL, BrickFluid.LAVA)
	_ticks(w, WiringPipes.READ_EVERY + 1)
	_ok("still lava: 0 (water only in part a)", int(w.devices[c].out) == 0)
	_fluid.clear()
	_pond(0, 0, 3.0)
	_water(0, 3, 0, 6, BrickFluid.SOURCE)
	_ticks(w, WiringPipes.READ_EVERY + 1)
	_ok("3 still bricks under a source: the still ones count, 3 (%d)" % int(w.devices[c].out), int(w.devices[c].out) == 3)
	_fluid.clear()
	_pond(0, 0, 4.0)
	_ticks(w, 1)
	var early := int(w.devices[c].out)
	_ticks(w, WiringPipes.READ_EVERY)
	_ok("the water read again within %d ticks (%d then 4: %d)" % [WiringPipes.READ_EVERY, early, int(w.devices[c].out)],
			int(w.devices[c].out) == 4)
	_ok("an intake keeps the wiring ticking (live)", w._live())


func _apart(w: MineWiring) -> void:
	print("apart")
	_fresh(w)
	_pond(0, 0, 5.0)
	w.place_device(Vector3i(0, 0, 0), &"intake")
	_run(w, Vector3i(1, 0, 0), 4)
	var lamp := Vector3i(2, 0, 1)
	w.place_device(lamp, &"lamp")
	_ticks(w, 3)
	_ok("pipes at 5 (%d)" % w.level_at(Vector3i(4, 0, 0)), w.level_at(Vector3i(4, 0, 0)) == 5)
	_ok("a lamp beside a pressured pipe stays dark", not w.is_lit(lamp))
	var lever := Vector3i(3, 0, -1)
	w.place_device(lever, &"lever")
	w.use_device(lever)
	_fluid.clear()
	_ticks(w, WiringPipes.READ_EVERY + 1)
	_ok("a lever on beside a pipe gives it no pressure (%d)" % w.level_at(Vector3i(3, 0, 0)), w.level_at(Vector3i(3, 0, 0)) == 0)
	_pond(0, 0, 5.0)
	_ticks(w, WiringPipes.READ_EVERY + 1)
	w.remove_cable(Vector3i(2, 0, 0), false)
	_ticks(w, 2)
	_ok("a cut pipe: the near side 5, the far side 0 (%d, %d)" % [w.level_at(Vector3i(1, 0, 0)), w.level_at(Vector3i(4, 0, 0))],
			w.level_at(Vector3i(1, 0, 0)) == 5 and w.level_at(Vector3i(4, 0, 0)) == 0)


func _valve(w: MineWiring) -> void:
	print("valve")
	_fresh(w)
	_pond(0, 0, 6.0)
	w.place_device(Vector3i(0, 0, 0), &"intake")
	w.place_cable(Vector3i(1, 0, 0), false, true)
	var v := Vector3i(2, 0, 0)
	_ok("a valve is placed", w.place_device(v, &"valve"))
	_run(w, Vector3i(3, 0, 0), 2)
	var lever := Vector3i(2, 0, -1)
	w.place_device(lever, &"lever")
	_ticks(w, 3)
	_ok("shut: the near pipe 6, the far ones 0 (%d, %d)" % [w.level_at(Vector3i(1, 0, 0)), w.level_at(Vector3i(4, 0, 0))],
			w.level_at(Vector3i(1, 0, 0)) == 6 and w.level_at(Vector3i(4, 0, 0)) == 0)
	w.use_device(lever)
	_ticks(w, 3)
	_ok("powered: open, the far pipes 6 (%d)" % w.level_at(Vector3i(4, 0, 0)),
			bool(w.devices[v].on) and w.level_at(Vector3i(4, 0, 0)) == 6)
	w.use_device(lever)
	_ticks(w, 3)
	_ok("the power gone: shut, 0 again (%d)" % w.level_at(Vector3i(4, 0, 0)),
			not bool(w.devices[v].on) and w.level_at(Vector3i(4, 0, 0)) == 0)
	w.use_device(v)
	_ticks(w, 2)
	_ok("RMB opens it by hand (%d)" % w.level_at(Vector3i(4, 0, 0)), bool(w.devices[v].on) and w.level_at(Vector3i(4, 0, 0)) == 6)
	w.use_device(v)
	_ticks(w, 2)
	_ok("and shuts it", w.level_at(Vector3i(4, 0, 0)) == 0)
	# A valve's own water window shows what goes through it.
	# An intake right beside a valve, and a second valve in the row.
	_pond(10, 0, 3.0)
	w.place_device(Vector3i(10, 0, 0), &"intake")
	var v1 := Vector3i(11, 0, 0)
	w.place_device(v1, &"valve")
	w.place_cable(Vector3i(12, 0, 0), false, true)
	var v2 := Vector3i(13, 0, 0)
	w.place_device(v2, &"valve")
	_run(w, Vector3i(14, 0, 0), 2)
	_ticks(w, 3)
	_ok("an intake beside a shut valve: the pipe past it 0", w.level_at(Vector3i(12, 0, 0)) == 0)
	w.use_device(v1)
	_ticks(w, 2)
	_ok("open: the intake beside it feeds through (%d)" % w.level_at(Vector3i(12, 0, 0)), w.level_at(Vector3i(12, 0, 0)) == 3)
	_ok("the second valve still shut: past it 0", w.level_at(Vector3i(15, 0, 0)) == 0)
	w.use_device(v2)
	_ticks(w, 2)
	_ok("both open: passed along (%d)" % w.level_at(Vector3i(15, 0, 0)), w.level_at(Vector3i(15, 0, 0)) == 3)
	_ok("the valve's readout: open, pressure 3 (%s)" % w.readout({"device": v2}),
			w.readout({"device": v2}).contains("open") and w.readout({"device": v2}).contains("pressure 3"))
	_ok("a pipe's readout: Pipe, pressure (%s)" % w.readout({"cable": Vector3i(15, 0, 0)}),
			w.readout({"cable": Vector3i(15, 0, 0)}).begins_with("Pipe -- pressure 3"))


func _sensor(w: MineWiring) -> void:
	print("sensor")
	_fresh(w)
	_pond(0, 0, 7.0)
	w.place_device(Vector3i(0, 0, 0), &"intake")
	_run(w, Vector3i(1, 0, 0), 3)
	var s := Vector3i(4, 0, 0)
	_ok("a pressure sensor is placed", w.place_device(s, &"pressure_sensor"))
	var lamp := Vector3i(4, 0, 1)
	w.place_device(lamp, &"lamp")
	_run(w, Vector3i(5, 0, 0), 2, false)   # a wire out of its far side
	var cmp := Vector3i(7, 0, 0)
	w.place_device(cmp, &"comparator", false, false, 0, 8)   # faces +x: its back is the wire
	var lamp2 := Vector3i(8, 0, 0)
	w.place_device(lamp2, &"lamp")
	_ticks(w, 4)
	_ok("it reads the pipe's 7 (%d)" % int(w.devices[s].out), int(w.devices[s].out) == 7)
	_ok("the wire beside it carries 7 (%d)" % w.level_at(Vector3i(6, 0, 0)), w.level_at(Vector3i(6, 0, 0)) == 7)
	_ok("a lamp beside it is lit", w.is_lit(lamp))
	_ok("a comparator set to 8 behind it: dark at 7", not w.is_lit(lamp2))
	_pond(0, 0, 9.0)
	_ticks(w, WiringPipes.READ_EVERY + 3)
	_ok("9 bricks: the comparator's lamp lit", int(w.devices[s].out) == 9 and w.is_lit(lamp2))
	_fluid.clear()
	_ticks(w, WiringPipes.READ_EVERY + 3)
	_ok("the cistern drained: 0, lamps dark", int(w.devices[s].out) == 0 and not w.is_lit(lamp) and not w.is_lit(lamp2))
	_ok("its readout says the pressure", w.readout({"device": s}).contains("reads pressure 0"))
	_pond(10, 0, 4.0)
	w.place_device(Vector3i(10, 0, 0), &"intake")
	var s2 := Vector3i(11, 0, 0)
	w.place_device(s2, &"pressure_sensor")
	_ticks(w, 2)
	_ok("an intake right beside a sensor: 4 (%d)" % int(w.devices[s2].out), int(w.devices[s2].out) == 4)


func _save(w: MineWiring) -> void:
	print("save")
	_fresh(w)
	_pond(0, 0, 5.0)
	w.place_device(Vector3i(0, 0, 0), &"intake")
	w.place_cable(Vector3i(1, 0, 0), false, true)
	var v := Vector3i(2, 0, 0)
	w.place_device(v, &"valve")
	_run(w, Vector3i(3, 0, 0), 2)
	w.place_cable(Vector3i(3, 0, 1))   # a wire
	w.use_device(v)
	_ticks(w, 3)
	var saved: Dictionary = w.to_save()
	saved = JSON.parse_string(JSON.stringify(saved))
	w.restore(saved)
	_ticks(w, 3)
	_ok("pipes come back as pipes (%d), the wire as a wire" % w.pipes.size(),
			w.pipes.size() == 3 and w.cables.size() == 4 and not w.pipes.has(Vector3i(3, 0, 1)))
	_ok("the valve opened by hand is still open", bool(w.devices[v].on))
	_ok("the pressure comes back through it (%d)" % w.level_at(Vector3i(4, 0, 0)), w.level_at(Vector3i(4, 0, 0)) == 5)
	_ok("the wire is not a pipe net", not bool(w.nets[w.net_of[Vector3i(3, 0, 1)]].pipe))


# --- part b: the pump and the hydraulic piston -------------------------------

## Any edit to a cell makes it ground again (BrickTerrain's set_edit), as in
## wiring_probe.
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


## A placed 1x1 brick at (x, course, z).
func _brick(x: int, course: int, z: int) -> void:
	var lo := Vector3i(x, course * 3, z)
	var hi := Vector3i(x, course * 3 + 2, z)
	_box_edit(lo, hi, 5)
	_mark(lo, hi, 5)


func _is_brick(x: int, course: int, z: int) -> bool:
	if _placed.get(Vector3i(x, course, z), Vector4i()) != Vector4i(x, z, 1, 1):
		return false
	for p in 3:
		if _solid(x, course * 3 + p, z) == 0:
			return false
	return true


func _pump(w: MineWiring) -> void:
	print("pump")
	_fresh(w)
	var pump := Vector3i(0, 0, 0)
	_ok("a pump is placed", w.place_device(pump, &"pump"))
	var lever := Vector3i(0, 0, -1)
	w.place_device(lever, &"lever")
	_run(w, Vector3i(1, 0, 0), 3)
	_water(0, 0, 0, 2)   # a shallow puddle of still water round it
	_ticks(w, WiringPipes.READ_EVERY + 2)
	_ok("unpowered: its pipes 0 (%d)" % w.level_at(Vector3i(3, 0, 0)), w.level_at(Vector3i(3, 0, 0)) == 0)
	w.use_device(lever)
	_ticks(w, 3)
	_ok("powered, a puddle touching it: its pipes 15 however shallow (%d)" % w.level_at(Vector3i(3, 0, 0)),
			w.level_at(Vector3i(3, 0, 0)) == 15)
	_ok("its readout: powered, wet, gives 15 (%s)" % w.readout({"device": pump}),
			w.readout({"device": pump}).contains("gives 15"))
	_fluid.clear()
	_ticks(w, WiringPipes.READ_EVERY + 2)
	_ok("dry: 0 (%d)" % w.level_at(Vector3i(3, 0, 0)), w.level_at(Vector3i(3, 0, 0)) == 0)
	_water(0, 0, 1, 6)   # beside it
	_ticks(w, WiringPipes.READ_EVERY + 2)
	_ok("still water beside it: 15 again", w.level_at(Vector3i(3, 0, 0)) == 15)
	_fluid.clear()
	_water(0, 1, 0, 6)   # over it
	_ticks(w, WiringPipes.READ_EVERY + 2)
	_ok("still water over it: 15", w.level_at(Vector3i(3, 0, 0)) == 15)
	_fluid.clear()
	for o in [Vector3i(0, 0, 0), Vector3i(0, 0, 1), Vector3i(-1, 0, 0), Vector3i(0, 1, 0)]:
		_water(o.x, o.y, o.z, 6, BrickFluid.SOURCE)
	_ticks(w, WiringPipes.READ_EVERY + 2)
	_ok("in the sea (source water all round): 0 (%d)" % w.level_at(Vector3i(3, 0, 0)), w.level_at(Vector3i(3, 0, 0)) == 0)
	w.use_device(lever)
	_fluid.clear()
	_water(0, 0, 0, 6)
	_ticks(w, WiringPipes.READ_EVERY + 2)
	_ok("the lever off again: 0", w.level_at(Vector3i(3, 0, 0)) == 0)
	# Right beside a valve: it feeds through.
	var pump2 := Vector3i(10, 0, 0)
	w.place_device(pump2, &"pump")
	var lev2 := Vector3i(10, 0, -1)
	w.place_device(lev2, &"lever")
	w.use_device(lev2)
	var v := Vector3i(11, 0, 0)
	w.place_device(v, &"valve", true)
	w.place_cable(Vector3i(12, 0, 0), false, true)
	_water(10, 0, 0, 6)
	_ticks(w, WiringPipes.READ_EVERY + 3)
	_ok("a pump right beside an open valve feeds through it (%d)" % w.level_at(Vector3i(12, 0, 0)),
			w.level_at(Vector3i(12, 0, 0)) == 15)


func _ram(w: MineWiring) -> void:
	print("hydraulic piston")
	var up := MineWiring.FACE_UP
	var p := Vector3i(40, 0, 80)
	# A hydraulic piston facing up, a pipe beside it to an intake.
	var setup := func(n: int, bricks: float) -> void:
		_fresh(w)
		w.place_device(p, &"hydraulic_piston", false, false, up)
		w.place_cable(Vector3i(41, 0, 80), false, true)
		w.place_device(Vector3i(42, 0, 80), &"intake")
		for k in n:
			_brick(40, 1 + k, 80)
		if bricks > 0.0:
			_pond(42, 80, bricks)
	setup.call(5, 0.0)
	_ok("a hydraulic piston may face up", w.devices.has(p) and int(w.devices[p].facing) == up)
	var lever := Vector3i(39, 0, 80)
	w.place_device(lever, &"lever")
	w.use_device(lever)
	_ticks(w, WiringPipes.READ_EVERY + 2)
	_ok("no pressure, a lever on beside it: in, the stack where it was", not bool(w.devices[p].on) and _is_brick(40, 1, 80))
	_pond(42, 80, 5.0)
	_ticks(w, WiringPipes.READ_EVERY + 2)
	_ok("pressure 5: out, the stack of 5 a course up", bool(w.devices[p].on) and _is_brick(40, 2, 80)
			and _is_brick(40, 6, 80) and _solid(40, 3, 80) == 0)
	_ok("its readout: pressure 5, up to 5 bricks (%s)" % w.readout({"device": p}),
			w.readout({"device": p}).contains("pressure 5: pushes up to 5"))
	_fluid.clear()
	_ticks(w, WiringPipes.READ_EVERY + 2)
	_ok("the cistern drained: it comes in, the stack stays", not bool(w.devices[p].on) and _is_brick(40, 2, 80))
	setup.call(6, 5.0)
	_ticks(w, WiringPipes.READ_EVERY + 2)
	_ok("6 bricks at pressure 5: stalled, nothing moved (%s)" % w.last_stall, not bool(w.devices[p].on)
			and _is_brick(40, 1, 80) and str(w.devices[p].get("stall", "")).contains("more than 5"))
	_pond(42, 80, 6.0)
	_ticks(w, WiringPipes.READ_EVERY + 2)
	_ok("filled to 6: it tries again and pushes", bool(w.devices[p].on) and _is_brick(40, 7, 80))
	setup.call(13, 15.0)
	_ticks(w, WiringPipes.READ_EVERY + 2)
	_ok("pressure 15 pushes 13 bricks (a wired piston stalls past 12)", bool(w.devices[p].on)
			and _is_brick(40, 2, 80) and _is_brick(40, 14, 80))
	# A pump drives it.
	_fresh(w)
	w.place_device(p, &"hydraulic_piston", false, false, up)
	w.place_cable(Vector3i(41, 0, 80), false, true)
	var pump := Vector3i(42, 0, 80)
	w.place_device(pump, &"pump")
	var pl := Vector3i(42, 0, 81)
	w.place_device(pl, &"lever")
	_water(42, 0, 80, 3)
	_brick(40, 1, 80)
	_ticks(w, WiringPipes.READ_EVERY + 2)
	_ok("a pump, unpowered: in", not bool(w.devices[p].on))
	w.use_device(pl)
	_ticks(w, 4)
	_ok("the pump's lever on: the ram pushes", bool(w.devices[p].on) and _is_brick(40, 2, 80))
