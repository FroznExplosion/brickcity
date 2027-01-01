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
## Part c (Docs/MineWiring.md 34), the probe's water moved by place/remove:
##   outlet   pours a tile a tick out of its front, taken from the intake's
##            column: the still water's total never changes; it stops when
##            the cell in front is full, goes on when it drains; a shut valve
##            stops it; not into a solid stud, not into the other fluid;
##            facing up it pours into the course over it; fed by a pump, it
##            takes the pump's puddle and stops when that is dry.
##   late     water that does its commands later, as the real one does: no
##            more is drawn than is there; a cistern filled to the same level
##            in the tick that took from it gives again.
##   lava     still lava gives pressure (4 deep: 4); an outlet pours lava, a
##            tile every 5 ticks.
##   leak     a shot pipe of a pressured net leaks into its cell (total kept);
##            one taken by hand does not; a pipe laid there mends it; no
##            pressure, no leak; a leak is saved.
##   jet      pushes a body in front along its line (and up a little); not
##            one behind it, past its reach or past a wall; more pressure
##            reaches farther; facing up it throws up; it sprays a little.
## Pipe bricks (Docs/MineWiring.md 35), the probe's own ground cells:
##   brick    a course of pipe brick is a node in `wires` and `pipes`; a pipe
##            either side of it is one pipe net through it (pressure carried
##            through a wall); one stacked on it joins; a wire brick beside it
##            and a wire on it stay apart; a lamp beside it stays dark; a
##            pressure sensor beside it reads it; saved as a pipe brick;
##            broken out (pressured) it leaks and the far side loses
##            pressure; a wire brick laid in its place is a wire node.
## The budget and the hose reel (Docs/MineWiring.md 36):
##   budget   two hydraulic pistons on one pipe net at pressure 10, stacks of
##            6 and 6: one pushes, the other stalls (only 4 left); the
##            readout says the net's load 6 of 10; the cistern down to 5
##            (under the load): it comes in, the other still stalls; stacks of
##            4 and 4: both go (8 of 10); the load saved; two pistons on one
##            intake right beside them share it too.
##   reel     a hose reel on a pit's edge: its hose 4 courses down, the
##            still water over its end (3) on the pipe behind it; source
##            water 0; an outlet on its pipe draws from the pit (total kept);
##            a solid stud in front: no room, 0.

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
	WiringPipes.place_fn = _place
	WiringPipes.remove_fn = _remove
	WiringPipes.push_fn = _push
	root.add_child(_w)
	_pipes(_w)
	_intake(_w)
	_pieces(_w)
	_apart(_w)
	_valve(_w)
	_sensor(_w)
	_save(_w)
	_pump(_w)
	_ram(_w)
	_outlet(_w)
	_late(_w)
	_leak(_w)
	_jet(_w)
	_pipe_bricks(_w)
	_budget(_w)
	_reel(_w)
	WiringPipes.fluid_fn = Callable()
	WiringPipes.place_fn = Callable()
	WiringPipes.remove_fn = Callable()
	WiringPipes.sent_fn = Callable()
	WiringPipes.landed_fn = Callable()
	WiringPipes.push_fn = Callable()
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


## Pipe pieces (Docs/MineWiring.md 42.9): an intake of 3, pipes, two
## straight pieces in a row, a pipe after them: 3 through; the second turned
## a quarter (open to the sides): 0; turned back: 3; an elbow open to the
## pipe and up the side carries it round the corner and not on.
func _pieces(w: MineWiring) -> void:
	print("pieces")
	_fresh(w)
	_pond(0, 0, 3.0)
	w.place_device(Vector3i(0, 0, 0), &"intake")
	_run(w, Vector3i(1, 0, 0), 2)
	var a := Vector3i(3, 0, 0)
	var b := Vector3i(4, 0, 0)
	_ok("two straight pipe pieces facing +x", w.place_device(a, &"pipe_straight", false, false, 0)
			and w.place_device(b, &"pipe_straight", false, false, 0))
	w.place_cable(Vector3i(5, 0, 0), false, true)
	_ticks(w, WiringPipes.READ_EVERY + 2)
	_ok("through both: the pipe after them carries 3 (%d)" % w.level_at(Vector3i(5, 0, 0)), w.level_at(Vector3i(5, 0, 0)) == 3
			and int(w.devices[b].out) == 3)
	w.use_device(b)
	_ticks(w, 3)
	_ok("the second turned a quarter (%s): 0 after it" % w.readout({"device": b}), w.level_at(Vector3i(5, 0, 0)) == 0)
	w.use_device(b)
	w.use_device(b)
	w.use_device(b)
	_ticks(w, 3)
	_ok("turned round to +x again: 3", w.level_at(Vector3i(5, 0, 0)) == 3)
	# An elbow at b facing -x (open -x and its right, -z): round the corner.
	w.remove_device(b, false)
	w.place_device(b, &"pipe_elbow", false, false, 1)
	w.place_cable(Vector3i(4, 0, -1), false, true)
	_ticks(w, 3)
	_ok("an elbow open back to the piece and to -z: the pipe at -z 3, the one ahead 0",
			w.level_at(Vector3i(4, 0, -1)) == 3 and w.level_at(Vector3i(5, 0, 0)) == 0)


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
	_ok("still lava 4 deep: lava pressure 4 (part c; %d)" % int(w.devices[c].out), int(w.devices[c].out) == 4
			and int(w.devices[c].fluid) == BrickFluid.LAVA)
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


# --- part c: outlets, leaks, jets, lava -------------------------------------

var _bodies: Array = []
var _pushes: Array = []


## BrickFluid.place for the probe: still fluid into a course cell, what does
## not fit is lost (as the real one's, which this never asks it to do).
func _place(cell: Vector3i, fluid: int, tiles: int) -> void:
	var e: Dictionary = _fluid.get(cell, {})
	var u := int(e.get("units", 0)) if int(e.get("fluid", 0)) == fluid else 0
	_water(cell.x, cell.y, cell.z, mini(u + tiles * 2, 6), BrickFluid.STILL, fluid)


func _remove(cell: Vector3i, tiles: int) -> void:
	var e: Dictionary = _fluid.get(cell, {})
	var u := maxi(int(e.get("units", 0)) - tiles * 2, 0)
	if u == 0:
		_fluid.erase(cell)
	else:
		_water(cell.x, cell.y, cell.z, u, int(e.kind), int(e.fluid))


func _push(_w2, box: AABB, v: Vector3) -> int:
	var n := 0
	for f in _bodies:
		if box.grow(0.1).has_point(f + Vector3(0, 0.1, 0)):
			n += 1
			_pushes.append(v)
	return n


## The still fluid of one kind in all the probe's water (units).
func _total(fluid := BrickFluid.WATER) -> int:
	var t := 0
	for k in _fluid:
		if int(_fluid[k].fluid) == fluid:
			t += int(_fluid[k].units)
	return t


func _units(x: int, course: int, z: int) -> int:
	return int(_fluid.get(Vector3i(x, course, z), {}).get("units", 0))


var _late_cmds: Array[Callable] = []
var _late_sent := 0
var _late_done := 0


func _late_land() -> void:
	for c in _late_cmds:
		c.call()
	_late_cmds.clear()
	_late_done = _late_sent


func _late(w: MineWiring) -> void:
	print("late water")
	WiringPipes.place_fn = func(c: Vector3i, fl: int, n: int) -> void:
		_late_sent += 1
		_late_cmds.append(_place.bind(c, fl, n))
	WiringPipes.remove_fn = func(c: Vector3i, n: int) -> void:
		_late_sent += 1
		_late_cmds.append(_remove.bind(c, n))
	WiringPipes.sent_fn = func() -> int: return _late_sent
	WiringPipes.landed_fn = func() -> int: return _late_done
	_fresh(w)
	_pond(0, 0, 1.0)
	w.place_device(Vector3i(0, 0, 0), &"intake")
	_run(w, Vector3i(1, 0, 0), 2)
	var o := Vector3i(3, 0, 0)
	w.place_device(o, &"outlet", false, false, 0)
	var total := _total()
	_ticks(w, 12)
	var moved := int(w.devices[o].get("moved", 0))
	_ok("before the water's tick: no more drawn than is there (%d of 3 tiles)" % moved, moved == 3)
	_late_land()
	_ok("they land: the total kept (%d, %d)" % [total, _total()], _total() == total)
	# Filled again in every tick that takes from it; what ran out runs off.
	for i in 3:
		_fluid.erase(Vector3i(4, 0, 0))
		_fluid.erase(Vector3i(4, 1, 0))
		_pond(0, 0, 1.0)
		_ticks(w, 12)
		_late_land()
	moved = int(w.devices[o].get("moved", 0))
	_ok("filled to the same level unseen: it goes on giving (%d tiles)" % moved, moved == 12)
	_fresh(w)
	WiringPipes.place_fn = _place
	WiringPipes.remove_fn = _remove
	WiringPipes.sent_fn = Callable()
	WiringPipes.landed_fn = Callable()


func _outlet(w: MineWiring) -> void:
	print("outlet")
	_fresh(w)
	_pond(0, 0, 3.0)
	w.place_device(Vector3i(0, 0, 0), &"intake")
	_run(w, Vector3i(1, 0, 0), 2)
	var o := Vector3i(3, 0, 0)
	_ok("an outlet is placed facing +x", w.place_device(o, &"outlet", false, false, 0))
	var total := _total()
	_ticks(w, 2)
	_ok("pressure 3: a tile poured in front of it (%d units there)" % _units(4, 0, 0), _units(4, 0, 0) >= 2)
	_ok("taken from the cistern: the still water's total the same (%d, %d)" % [total, _total()], _total() == total)
	_ticks(w, 8)
	_ok("the cell in front full: it piles into the course over it, total still %d (%d; %d over)" % [total, _total(), _units(4, 1, 0)],
			_units(4, 0, 0) == 6 and _units(4, 1, 0) > 0 and _total() == total)
	_ticks(w, 8)
	_ok("both full (2 courses): it stops, total still kept", _units(4, 0, 0) == 6 and _units(4, 1, 0) == 6 and _total() == total)
	_fluid.erase(Vector3i(4, 0, 0))   # the water in front ran off
	_fluid.erase(Vector3i(4, 1, 0))
	total = _total()
	_ticks(w, 2)
	_ok("drained in front: it pours again", _units(4, 0, 0) >= 2 and _total() == total)
	_ok("its readout: pressure and tiles out (%s)" % w.readout({"device": o}), w.readout({"device": o}).contains("tiles out"))
	# A shut valve before it.
	_fresh(w)
	_pond(0, 0, 3.0)
	w.place_device(Vector3i(0, 0, 0), &"intake")
	w.place_cable(Vector3i(1, 0, 0), false, true)
	var v := Vector3i(2, 0, 0)
	w.place_device(v, &"valve")
	w.place_cable(Vector3i(3, 0, 0), false, true)
	w.place_device(Vector3i(4, 0, 0), &"outlet", false, false, 0)
	_ticks(w, 6)
	_ok("a shut valve before it: nothing out", _units(5, 0, 0) == 0)
	w.use_device(v)
	_ticks(w, 3)
	_ok("opened: it pours", _units(5, 0, 0) > 0)
	# Into a solid stud, into the other fluid: nothing.
	_fresh(w)
	_pond(0, 0, 3.0)
	w.place_device(Vector3i(0, 0, 0), &"intake")
	w.place_cable(Vector3i(1, 0, 0), false, true)
	w.place_device(Vector3i(2, 0, 0), &"outlet", false, false, 0)
	for y in 3:
		_extra[Vector3i(3, y, 0)] = true
	total = _total()
	_ticks(w, 5)
	_ok("a wall in front: nothing out, nothing taken", _total() == total and _units(3, 0, 0) == 0)
	_extra.clear()
	_water(3, 0, 0, 2, BrickFluid.STILL, BrickFluid.LAVA)
	_ticks(w, 5)
	_ok("lava in front: no water goes into it", _units(3, 0, 0) == 2 and int(_fluid[Vector3i(3, 0, 0)].fluid) == BrickFluid.LAVA
			and _total() == total)
	# Facing up: into the course over it.
	_fresh(w)
	_pond(0, 0, 3.0)
	w.place_device(Vector3i(0, 0, 0), &"intake")
	w.place_cable(Vector3i(1, 0, 0), false, true)
	w.place_device(Vector3i(2, 0, 0), &"outlet", false, false, MineWiring.FACE_UP)
	_ticks(w, 3)
	_ok("facing up: it pours into the course over it (%d)" % _units(2, 1, 0), _units(2, 1, 0) > 0)
	# A pump's puddle: 2 tiles, then dry.
	_fresh(w)
	var pump := Vector3i(0, 0, 0)
	w.place_device(pump, &"pump")
	var lev := Vector3i(0, 0, -1)
	w.place_device(lev, &"lever")
	w.use_device(lev)
	_water(0, 0, 0, 4)
	w.place_cable(Vector3i(1, 0, 0), false, true)
	w.place_device(Vector3i(2, 0, 0), &"outlet", false, false, 0)
	_ticks(w, 3)
	_ok("fed by a pump: it takes the pump's puddle (%d left, %d out)" % [_units(0, 0, 0), _units(3, 0, 0)],
			_units(3, 0, 0) > 0 and _units(0, 0, 0) + _units(3, 0, 0) == 4)
	_ticks(w, WiringPipes.READ_EVERY * 3)
	_ok("the puddle gone: it stops, 4 units out, none made (%d)" % _units(3, 0, 0), _units(3, 0, 0) == 4 and _units(0, 0, 0) == 0)
	_ok("and the pump, dry, gives 0", int(w.devices[pump].out) == 0)
	# Lava: pressure, poured at lava's pace.
	print("lava")
	_fresh(w)
	for course in 4:
		_water(0, course, 0, 6, BrickFluid.STILL, BrickFluid.LAVA)
	w.place_device(Vector3i(0, 0, 0), &"intake")
	w.place_cable(Vector3i(1, 0, 0), false, true)
	w.place_device(Vector3i(2, 0, 0), &"outlet", false, false, 0)
	var lava0 := _total(BrickFluid.LAVA)
	_ticks(w, 11)
	_ok("an outlet on lava pressure pours lava, a tile every 5 ticks (%d units in 11 ticks)" % _units(3, 0, 0),
			int(_fluid.get(Vector3i(3, 0, 0), {}).get("fluid", 0)) == BrickFluid.LAVA and _units(3, 0, 0) == 4
			and _total(BrickFluid.LAVA) == lava0)


func _leak(w: MineWiring) -> void:
	print("leak")
	_fresh(w)
	_pond(0, 0, 3.0)
	w.place_device(Vector3i(0, 0, 0), &"intake")
	_run(w, Vector3i(1, 0, 0), 4)
	_ticks(w, 2)
	var total := _total()
	var cut := Vector3i(3, 0, 0)
	_ok("a shot breaks a pressured pipe: it leaks", w.shot(w.cable_box(cut).get_center()) and w.leaks.has(cut))
	_ticks(w, 3)
	_ok("the leak pours into its cell, taken from the cistern (%d there, total %d = %d)" % [_units(3, 0, 0), _total(), total],
			_units(3, 0, 0) > 0 and _total() == total)
	_ok("the wiring keeps ticking while it leaks", w._live())
	var saved: Dictionary = JSON.parse_string(JSON.stringify(w.to_save()))
	w.restore(saved)
	_ok("the leak is saved", w.leaks.has(cut))
	w.place_cable(cut, false, true)
	_ticks(w, 1)
	var after := _units(3, 0, 0)
	_ticks(w, 3)
	_ok("a pipe laid there again mends it", not w.leaks.has(cut) and _units(3, 0, 0) == after)
	w.remove_cable(cut, false)   # by hand
	_ok("a pipe taken by hand does not leak", not w.leaks.has(cut))
	w.place_cable(cut, false, true)
	_fluid.clear()
	_ticks(w, WiringPipes.READ_EVERY + 2)
	w.shot(w.cable_box(cut).get_center())
	_ok("a shot pipe with no pressure: no leak", not w.leaks.has(cut))


func _jet(w: MineWiring) -> void:
	print("jet")
	_fresh(w)
	var st := w._stud
	_pond(-1, 0, 3.0)
	w.place_device(Vector3i(-1, 0, 0), &"intake")
	var j := Vector3i(0, 0, 0)
	_ok("a water jet is placed facing +x", w.place_device(j, &"water_jet", false, false, 0))
	_bodies = [Vector3(2.5 * st, 0.0, 0.5 * st)]
	_pushes.clear()
	_ticks(w, 2)
	_ok("pressure 3: a body 2 studs in front is pushed along +x and up (%s)" % [_pushes.back() if not _pushes.is_empty() else "none"],
			not _pushes.is_empty() and (_pushes.back() as Vector3).x > 3.0 and (_pushes.back() as Vector3).y > 0.0)
	_bodies = [Vector3(-2.5 * st, 0.0, 0.5 * st)]
	_pushes.clear()
	_ticks(w, 2)
	_ok("one behind it is not", _pushes.is_empty())
	_bodies = [Vector3(5.5 * st, 0.0, 0.5 * st)]
	_ticks(w, 2)
	_ok("one 5 studs out: past its reach at pressure 3 (3 studs)", _pushes.is_empty())
	_pond(-1, 0, 15.0)
	_ticks(w, WiringPipes.READ_EVERY + 2)
	_ok("at 15 it reaches 7 studs: pushed, harder (%s)" % [_pushes.back() if not _pushes.is_empty() else "none"],
			not _pushes.is_empty() and (_pushes.back() as Vector3).x > 10.0)
	for y in 3:
		_extra[Vector3i(3, y, 0)] = true
	_pushes.clear()
	_ticks(w, 2)
	_ok("a wall at 3 studs: the body past it is not pushed", _pushes.is_empty())
	_ok("it sprays a little water in front (%d)" % _units(1, 0, 0), _units(1, 0, 0) > 0)
	_extra.clear()
	_fresh(w)
	_pond(-1, 0, 6.0)
	w.place_device(Vector3i(-1, 0, 0), &"intake")
	w.place_device(j, &"water_jet", false, false, MineWiring.FACE_UP)
	_bodies = [Vector3(0.5 * st, 5.0 * w._plate, 0.5 * st)]
	_pushes.clear()
	_ticks(w, 2)
	_ok("facing up: a body over it is thrown up (%s)" % [_pushes.back() if not _pushes.is_empty() else "none"],
			not _pushes.is_empty() and (_pushes.back() as Vector3).y > 5.0)
	_bodies = []


# --- pipe bricks ----------------------------------------------------------------

## A course of terrain material `m` at (x, course, z) in the probe's ground
## (0: air), and the check its edit runs (the scan finds it).
func _course(w: MineWiring, x: int, course: int, z: int, m: int) -> void:
	for p in 3:
		var c := Vector3i(x, course * 3 + p, z)
		if m == 0:
			_extra.erase(c)
		else:
			_extra[c] = m
	w.check(Vector3i(x, course * 3, z), Vector3i(x, course * 3 + 2, z))


func _pipe_bricks(w: MineWiring) -> void:
	print("pipe bricks")
	var pm := WiringLinks.pipe_material()
	var wm := WiringLinks.wire_material()
	_ok("the library knows the pipe brick (material %d, MAT_PIPE_BRICK %d)" % [pm, BrickTerrain.MAT_PIPE_BRICK],
			pm > 0 and pm == BrickTerrain.MAT_PIPE_BRICK)
	_fresh(w)
	_pond(0, 0, 4.0)
	w.place_device(Vector3i(0, 0, 0), &"intake")
	w.place_cable(Vector3i(1, 0, 0), false, true)
	# A stone wall at x = 2, 2 courses high; its bottom middle course a pipe
	# brick; a gap at z = -1 for a lamp right beside the brick.
	for z in [0, 1]:
		for y in range(0, 6):
			_extra[Vector3i(2, y, z)] = 4
	_course(w, 2, 0, 0, pm)
	var node := Vector3i(2, 0, 0)
	_ok("a course of pipe brick is a pipe node", w.wires.has(node) and w.pipes.has(node))
	w.place_cable(Vector3i(3, 0, 0), false, true)
	_ticks(w, 3)
	_ok("pipes either side are one net through it: 4 past the wall (%d)" % w.level_at(Vector3i(3, 0, 0)),
			w.net_of.get(Vector3i(1, 0, 0), -1) == w.net_of.get(Vector3i(3, 0, 0), -2) and w.level_at(Vector3i(3, 0, 0)) == 4)
	_ok("its readout: Pipe brick, pressure 4 (%s)" % w.readout({"cell": Vector3i(2, 1, 0)}),
			w.readout({"cell": Vector3i(2, 1, 0)}).begins_with("Pipe brick -- pressure 4"))
	_course(w, 2, 1, 0, pm)
	_ticks(w, 1)
	_ok("one stacked on it joins", w.net_of.get(Vector3i(2, 3, 0), -1) == w.net_of.get(node, -2))
	_course(w, 2, 0, 1, wm)
	w.place_cable(Vector3i(2, 6, 0))   # a wire on the stack's top
	_ticks(w, 2)
	var wnode := Vector3i(2, 0, 1)
	_ok("a wire brick beside it and a wire on it stay apart (level %d, %d)" % [w.level_at(wnode), w.level_at(Vector3i(2, 6, 0))],
			w.wires.has(wnode) and not w.pipes.has(wnode) and w.net_of.get(wnode, -1) != w.net_of.get(node, -1)
			and w.level_at(wnode) == 0 and w.level_at(Vector3i(2, 6, 0)) == 0)
	var lamp := Vector3i(2, 0, -1)
	var sensor := Vector3i(3, 0, 1)
	var ok_p := w.place_device(lamp, &"lamp") and w.place_device(sensor, &"pressure_sensor")
	_ticks(w, 3)
	_ok("a lamp right beside the pipe brick stays dark", ok_p and not w.is_lit(lamp))
	_ok("a pressure sensor beside it reads 4 (%d)" % int(w.devices[sensor].out), int(w.devices[sensor].out) == 4)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(w.to_save()))
	_ok("saved as pipe bricks (%d nodes), not as pipe tiles (%d)" % [(saved.get("pipe_bricks", []) as Array).size() / 3,
			(saved.pipes as Array).size() / 3], (saved.get("pipe_bricks", []) as Array).size() == 6 and (saved.pipes as Array).size() == 6)
	w.restore(saved)
	_ticks(w, 3)
	_ok("back after loading: a pipe node, 4 past the wall", w.pipes.has(node) and w.level_at(Vector3i(3, 0, 0)) == 4)
	_course(w, 2, 0, 0, 0)
	_ok("broken out of a pressured net: it leaks", not w.wires.has(node) and w.leaks.has(node))
	_ticks(w, 3)
	_ok("the far side cut off: 0 (%d)" % w.level_at(Vector3i(3, 0, 0)), w.level_at(Vector3i(3, 0, 0)) == 0)
	_course(w, 2, 0, 0, wm)
	_ticks(w, 2)
	_ok("a wire brick laid in its place: a wire node, the leak mended", w.wires.has(node) and not w.pipes.has(node)
			and not w.leaks.has(node))


# --- the budget and the hose reel ----------------------------------------------

## Two hydraulic pistons facing up at (40, 0, 80) and (40, 0, 82), on one pipe
## run to an intake at (43, 0, 80): stacks of n1 and n2 bricks, a cistern
## `bricks` deep.
func _two_rams(w: MineWiring, n1: int, n2: int, bricks: float) -> Array[Vector3i]:
	_fresh(w)
	var up := MineWiring.FACE_UP
	var r1 := Vector3i(40, 0, 80)
	var r2 := Vector3i(40, 0, 82)
	w.place_device(r1, &"hydraulic_piston", false, false, up)
	w.place_device(r2, &"hydraulic_piston", false, false, up)
	for c in [Vector3i(41, 0, 80), Vector3i(41, 0, 81), Vector3i(41, 0, 82), Vector3i(42, 0, 80)]:
		w.place_cable(c, false, true)
	w.place_device(Vector3i(43, 0, 80), &"intake")
	for k in n1:
		_brick(40, 1 + k, 80)
	for k in n2:
		_brick(40, 1 + k, 82)
	_pond(43, 80, bricks)
	_ticks(w, WiringPipes.READ_EVERY + 3)
	return [r1, r2]


func _budget(w: MineWiring) -> void:
	print("budget")
	var r := _two_rams(w, 6, 6, 10.0)
	var on1 := bool(w.devices[r[0]].on)
	var on2 := bool(w.devices[r[1]].on)
	var stalled: Vector3i = r[1] if on1 else r[0]
	_ok("pressure 10, stacks of 6 and 6: one pushes, the other stalls (%s, %s; %s)" % [on1, on2,
			str(w.devices[stalled].get("stall", ""))], on1 != on2 and str(w.devices[stalled].get("stall", "")).contains("more than 4"))
	_ok("the readout: its net's load 6 of 10 (%s)" % w.readout({"device": stalled}),
			w.readout({"device": stalled}).contains("load 6 of 10"))
	_ok("a pipe's readout says the load (%s)" % w.readout({"cable": Vector3i(41, 0, 81)}),
			w.readout({"cable": Vector3i(41, 0, 81)}).contains("load 6"))
	var out_ram: Vector3i = r[0] if on1 else r[1]
	_fluid.clear()
	_pond(43, 80, 5.0)
	var came_in := false
	for i in WiringPipes.READ_EVERY + 3:
		w.tick()
		came_in = came_in or not bool(w.devices[out_ram].on)
	# (Its stack is left a course up, so its head may then go out into the
	# gap under it: 1 of the budget. In the game the stack falls as pieces.)
	_ok("the cistern down to 5, under the 6 held: overloaded, it comes in, its stack left where it was",
			came_in and _is_brick(out_ram.x, 2, out_ram.z) and _is_brick(out_ram.x, 7, out_ram.z))
	_ok("and the other, 6 over 5, still stalls", not bool(w.devices[stalled].on))
	r = _two_rams(w, 4, 4, 10.0)
	_ok("stacks of 4 and 4 at 10: both go (8 of 10)", bool(w.devices[r[0]].on) and bool(w.devices[r[1]].on)
			and w.readout({"device": r[0]}).contains("load 8 of 10"))
	var saved: Dictionary = JSON.parse_string(JSON.stringify(w.to_save()))
	w.restore(saved)
	_ticks(w, WiringPipes.READ_EVERY + 3)
	_ok("the load saved: 8 of 10 after loading (%s)" % w.readout({"device": r[0]}),
			w.readout({"device": r[0]}).contains("load 8 of 10") and bool(w.devices[r[0]].on))
	# Two pistons right beside one intake (no pipe) share it.
	_fresh(w)
	var up := MineWiring.FACE_UP
	var a := Vector3i(49, 0, 80)
	var b := Vector3i(51, 0, 80)
	w.place_device(a, &"hydraulic_piston", false, false, up)
	w.place_device(b, &"hydraulic_piston", false, false, up)
	w.place_device(Vector3i(50, 0, 80), &"intake")
	for k in 4:
		_brick(49, 1 + k, 80)
		_brick(51, 1 + k, 80)
	_pond(50, 80, 6.0)
	_ticks(w, WiringPipes.READ_EVERY + 3)
	_ok("two pistons beside one intake at 6, 4 and 4: they share it, only one goes",
			bool(w.devices[a].on) != bool(w.devices[b].on))


func _reel(w: MineWiring) -> void:
	print("hose reel")
	_fresh(w)
	# A pit in front of it: the stud column x = 1 dug 4 courses down.
	for y in range(-12, 0):
		_holes[Vector3i(1, y, 0)] = true
	for course in range(-4, -1):
		_water(1, course, 0, 6)
	var reel := Vector3i(0, 0, 0)
	_ok("a hose reel is placed facing the pit (+x)", w.place_device(reel, &"hose_reel", false, false, 0))
	w.place_cable(Vector3i(-1, 0, 0), false, true)
	_ticks(w, WiringPipes.READ_EVERY + 2)
	_ok("its hose 4 courses down, to the pit's bottom (%s)" % w.readout({"device": reel}),
			w.readout({"device": reel}).contains("hose 4 courses down"))
	_ok("3 bricks of still water over its end: the pipe behind it 3 (%d)" % w.level_at(Vector3i(-1, 0, 0)),
			w.level_at(Vector3i(-1, 0, 0)) == 3)
	var o := Vector3i(-1, 0, 1)
	w.place_device(o, &"outlet", false, false, 2)
	var total := _total()
	var pit0 := _units(1, -2, 0) + _units(1, -3, 0) + _units(1, -4, 0)
	_ticks(w, 3)
	var pit1 := _units(1, -2, 0) + _units(1, -3, 0) + _units(1, -4, 0)
	_ok("an outlet on its pipe draws from the pit (%d -> %d units), total kept" % [pit0, pit1],
			pit1 < pit0 and _total() == total and _units(-1, 0, 2) > 0)
	w.remove_device(o, false)
	_fluid.clear()
	for course in range(-4, -1):
		_water(1, course, 0, 6, BrickFluid.SOURCE)
	_ticks(w, WiringPipes.READ_EVERY + 2)
	_ok("source water in the pit: 0", w.level_at(Vector3i(-1, 0, 0)) == 0)
	_fresh(w)
	for y in 3:
		_extra[Vector3i(0, y, -1)] = true
	w.place_device(reel, &"hose_reel", false, false, 3)
	_ticks(w, WiringPipes.READ_EVERY + 2)
	_ok("a solid stud in front: no room for its hose, 0 (%s)" % w.readout({"device": reel}),
			w.readout({"device": reel}).contains("no room") and int(w.devices[reel].out) == 0)
