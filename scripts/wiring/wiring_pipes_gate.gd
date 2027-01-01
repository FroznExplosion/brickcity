extends RefCounted
## -- --gate=wiring, hydraulics part a (Docs/MineWiring.md 32), in the real
## mine world with the real water: a stone cistern with an intake, a pipe, a
## valve, a pipe and a pressure sensor on its floor; a wire brick in each
## long wall -- a lever outside powers the valve through one, the sensor
## lights a lamp outside through the other. Run after the traps kit, or alone
## with `-- --gate=wiring --pipes`.
##
## What each check is for:
##   lay       RMB with pipes in the hand lays a pipe (not a wire).
##   dry       an empty cistern: the intake 0.
##   filled    still water poured 3 bricks deep (BrickFluid.place, STILL):
##             the intake reads 3 from the real water, the pipe beside it 3;
##             the valve shut: the pipe past it 0, the sensor 0, the lamp dark.
##   valve     the lever outside on (through the wall's wire brick): the valve
##             opens, the sensor reads 3, the wire brick's net carries 3 out,
##             the lamp outside is lit.
##   drained   the top course of water taken (BrickFluid.remove): 2.
##   shot      a shot cuts the pipe by the sensor: 0, the lamp dark.
## Part b (Docs/MineWiring.md 33), in the same cistern:
##   ram       a hydraulic piston facing up, 3 real placed bricks on it, a
##             pipe then laid from the intake's: at pressure 2 it stalls
##             ("more than 2");
##             a course of water poured in (3): it pushes them a course up,
##             still placed bricks; the cistern emptied: it comes in.
##   pump      a pump on the ram's pipe, a lever outside through a wire brick
##             in the wall, a little still water poured round it: the lever
##             on, the pump gives 15 and the ram goes out again.
## Part c (Docs/MineWiring.md 34), beside it: a pond dug into the ground, an
## intake on its floor, a pipe climbing out up two steps to the surface, a jet
## facing +x and (behind a valve) an outlet facing -z:
##   jet       the player standing on foot a stud in front of the jet is
##             pushed away along +x.
##   outlet    the valve opened by hand: real water runs out of the outlet's
##             front onto the ground, taken from the pond (its pressure falls).
##   leak      the pond filled again, the valve shut: a shot breaking a pipe
##             of the pressured run leaks water into its cell.
## The pipe brick (Docs/MineWiring.md 35), beside them: a stone tank whose
## wall has a pipe brick at its intake's course -- intake, pipe, the brick,
## pipe, a pressure sensor and a lamp outside:
##   brick     RMB with pipe bricks lays one (the wiring knows a pipe node).
##   through   water poured in stays in (the pipe brick is solid to it); the
##             sensor outside reads the intake's pressure through the wall and
##             lights its lamp.
##   broken    the pipe brick dug out of the pressured net: it leaks.
## The budget and the hose reel (Docs/MineWiring.md 36): a pit, a hose reel on
## its edge, a pipe behind it to two hydraulic pistons facing up, three real
## placed bricks on each:
##   reel      its hose goes 4 courses down; the pit 4 deep: pressure 4.
##   budget    4 cannot lift 3 + 3: one piston pushes, the other stalls
##             ("more than 1"); the pit drained to 2, under the 3 held: the
##             piston out comes in.
##   pictures  user://dev/wiring_pipes.png, wiring_pipes_ram.png,
##             wiring_pipes_out.png, wiring_pipe_brick.png, wiring_reel.png.

var g = null   # the wiring gate: check, _hold, _picture, _lay_brick, w
var w: Node = null


func run(gate) -> void:
	g = gate
	w = gate.w
	var wr: MineWiring = w.wiring
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	w.set_on_foot(false)
	w.builder.set_active(false)
	await w._frames(10)
	# A flat patch of stone 16 x 16 studs in front of the eye.
	var eye: Vector3 = w._eye()
	var x0 := floori(eye.x / stud) - 4
	var z0 := floori(eye.z / stud) + 10
	var s0 := BrickTerrain.surface_plate(x0, z0)
	var top := floori(float(s0 + 1) / 3.0) * 3 - 1
	for res in [BrickTerrain.fill_box(Vector3i(x0 - 2, top + 1, z0 - 2), Vector3i(x0 + 17, top + 60, z0 + 17), 0, false),
			BrickTerrain.fill_box(Vector3i(x0 - 2, top - 15, z0 - 2), Vector3i(x0 + 17, top, z0 + 17), BrickTerrain.MAT_STONE, false)]:
		w.terrain_edited(res)
	await w._frames(30)
	# The traps kit's parts may stand on this patch (its own overlaps it): a
	# leftover shooter once took a spot of the budget's pistons. Start clean,
	# as the first section does.
	wr.clear()
	await w._frames(2)
	var y := top + 1
	var course := floori(y / 3.0)
	# The cistern: inside 4 x 2 studs (a..a+3, b..b+1), stone walls 4 courses
	# high around it.
	var a := x0 + 6
	var b := z0 + 6
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(a - 1, y, b - 1), Vector3i(a + 4, y + 11, b + 2), BrickTerrain.MAT_STONE, false))
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(a, y, b), Vector3i(a + 3, y + 11, b + 1), 0, false))
	await w._frames(10)
	var wire := BrickTerrain.MAT_WIRE_BRICK
	g._lay_brick(Vector3i(a + 2, y, b - 1), 1, 1, wire)   # the valve's, in the near wall
	g._lay_brick(Vector3i(a + 3, y, b + 2), 1, 1, wire)   # the sensor's, in the far wall
	await w._frames(4)
	var intake := Vector3i(a, y, b)
	var p1 := Vector3i(a + 1, y, b)
	var valve := Vector3i(a + 2, y, b)
	var p2 := Vector3i(a + 3, y, b)
	var sensor := Vector3i(a + 3, y, b + 1)
	var lever := Vector3i(a + 2, y, b - 2)
	var lamp := Vector3i(a + 3, y, b + 3)
	# The first pipe laid with the builder, as a player would.
	w._fly_to(Vector3((a + 1.5) * stud, y * plate + 1.0, (b - 4.0) * stud), Vector3(0, 0, 1))
	w.walker.pitch = -0.6
	await w._frames(4)
	g._hold(&"pipe")
	w.builder.target = {"cell": Vector3i(p1.x, top, p1.z), "normal": Vector3i.UP}
	g.check("pipes: RMB with pipes lays a pipe, not a wire", w.builder.place_target()
			and wr.cables.has(p1) and wr.pipes.has(p1))
	var placed: Array[bool] = [wr.place_device(intake, &"intake"), wr.place_device(valve, &"valve"),
			wr.place_cable(p2, false, true), wr.place_device(sensor, &"pressure_sensor"),
			wr.place_device(lever, &"lever"), wr.place_device(lamp, &"lamp")]
	g.check("pipes: the intake, valve, pipe, sensor, lever and lamp placed (%s)" % [placed], not placed.has(false))
	await w._frames(20)
	g.check("pipes: an empty cistern, the intake 0 (%d)" % int(wr.devices[intake].out), int(wr.devices[intake].out) == 0)
	# Still water, a full course in each stud, 3 courses deep.
	for cy in 3:
		for x in range(a, a + 4):
			for z in range(b, b + 2):
				BrickFluid.place(Vector3i(x, course + cy, z), BrickFluid.WATER, BrickFluid.STILL, 3)
	var got := 0
	for i in 60:
		await w._frames(4)
		got = int(wr.devices[intake].out)
		if got == 3 and wr.level_at(p1) == 3:
			break
	g.check("pipes: 3 bricks of still water, the intake reads 3 from the real water (%d)" % got, got == 3)
	g.check("pipes: the pipe beside it carries 3 (%d)" % wr.level_at(p1), wr.level_at(p1) == 3)
	g.check("pipes: the valve shut, past it 0 and the sensor 0, the lamp dark (%d, %d)" % [wr.level_at(p2),
			int(wr.devices[sensor].out)], wr.level_at(p2) == 0 and int(wr.devices[sensor].out) == 0 and not wr.is_lit(lamp))
	wr.use_device(lever)
	await w._frames(16)
	var wnode := Vector3i(a + 3, y, b + 2)
	g.check("pipes: the lever through the wall opens the valve; the sensor reads 3 (%s, %d)" % [bool(wr.devices[valve].on),
			int(wr.devices[sensor].out)], bool(wr.devices[valve].on) and int(wr.devices[sensor].out) == 3)
	g.check("pipes: out through the far wall's wire brick (%d), the lamp lit" % wr.level_at(wnode),
			wr.level_at(wnode) == 3 and wr.is_lit(lamp))
	await g._picture(Vector3((a + 2) * stud, y * plate + 0.3, (b + 1) * stud), Vector3(0.4, 3.6, -1.4), "wiring_pipes.png")
	# The top course of water taken out: 2 bricks left.
	for x in range(a, a + 4):
		for z in range(b, b + 2):
			BrickFluid.remove(Vector3i(x, course + 2, z), 3)
	got = 3
	for i in 60:
		await w._frames(4)
		got = int(wr.devices[sensor].out)
		if got == 2:
			break
	g.check("pipes: the top course drained, the sensor reads 2 (%d)" % got, got == 2)
	# A shot cuts the pipe beside the sensor.
	g.check("pipes: a shot cuts the pipe by the sensor", wr.shot(wr.cable_box(p2).get_center()) and not wr.cables.has(p2))
	await w._frames(16)
	g.check("pipes: cut, the sensor 0, the lamp dark (%d)" % int(wr.devices[sensor].out),
			int(wr.devices[sensor].out) == 0 and not wr.is_lit(lamp))
	# --- part b: a hydraulic piston facing up (no pipe beside it yet)
	var ram := Vector3i(a + 2, y, b + 1)
	g.check("ram: a hydraulic piston placed facing up", wr.place_device(ram, &"hydraulic_piston", false, false, MineWiring.FACE_UP))
	var dark := BrickTerrain.MAT_DARK_STONE
	for k in 3:
		g._lay_brick(ram + Vector3i(0, 3 + 3 * k, 0), 1, 1, dark)
	await w._frames(20)
	g.check("ram: no pipe yet, it stays in under its bricks", not bool(wr.devices[ram].on)
			and g._is_brick(ram + Vector3i(0, 3, 0), 1, 1))
	var p3 := Vector3i(a + 1, y, b + 1)
	wr.place_cable(p3, false, true)   # joins the intake's pipe beside it
	await w._frames(20)
	g.check("ram: pressure 2 under 3 bricks: stalled (%d, %s)" % [wr.piston_power(ram), str(wr.devices[ram].get("stall", ""))],
			wr.piston_power(ram) == 2 and not bool(wr.devices[ram].on)
			and str(wr.devices[ram].get("stall", "")).contains("more than 2") and g._is_brick(ram + Vector3i(0, 3, 0), 1, 1))
	for x in range(a, a + 4):
		for z in range(b, b + 2):
			BrickFluid.place(Vector3i(x, course + 2, z), BrickFluid.WATER, BrickFluid.STILL, 3)
	var pushed := false
	for i in 80:
		await w._frames(4)
		if bool(wr.devices[ram].on) and wr._moves.is_empty():
			pushed = true
			break
	await g._settle()
	g.check("ram: a course of water more, pressure %d: the 3 bricks pushed a course up, still placed bricks"
			% wr.piston_power(ram), pushed and g._is_brick(ram + Vector3i(0, 6, 0), 1, 1)
			and g._is_brick(ram + Vector3i(0, 12, 0), 1, 1))
	# Empty the cistern: no pressure, it comes in.
	for cy in 4:
		for x in range(a, a + 4):
			for z in range(b, b + 2):
				BrickFluid.remove(Vector3i(x, course + cy, z), 3)
	var came_in := false
	for i in 80:
		await w._frames(4)
		if not bool(wr.devices[ram].on):
			came_in = true
			break
	g.check("ram: the cistern emptied, it comes in (pressure %d)" % wr.piston_power(ram), came_in)
	await g._settle()
	# --- a pump on the ram's pipe, its lever outside through the far wall.
	var pump := Vector3i(a, y, b + 1)
	g._lay_brick(Vector3i(a, y, b + 2), 1, 1, wire)
	var plev := Vector3i(a, y, b + 3)
	var ok_p: bool = wr.place_device(pump, &"pump") and wr.place_device(plev, &"lever")
	g.check("pump: placed on the ram's pipe, its lever outside", ok_p)
	for x in range(a, a + 2):
		BrickFluid.place(Vector3i(x, course, b + 1), BrickFluid.WATER, BrickFluid.STILL, 1)
	await w._frames(30)
	g.check("pump: unpowered, the ram stays in", not bool(wr.devices[ram].on))
	wr.use_device(plev)
	var out := false
	for i in 60:
		await w._frames(4)
		if int(wr.devices[pump].out) == 15 and bool(wr.devices[ram].on):
			out = true
			break
	g.check("pump: the lever on, a little still water touching it: 15, the ram out (%d, %s)" % [int(wr.devices[pump].out),
			wr.readout({"device": pump})], out)
	await g._settle()
	await g._picture(Vector3((a + 2) * stud, y * plate + 0.3, (b + 1) * stud), Vector3(0.4, 3.6, -1.4), "wiring_pipes_ram.png")
	# Leave no water standing for the sections after.
	for cy in 4:
		for x in range(a, a + 4):
			for z in range(b, b + 2):
				BrickFluid.remove(Vector3i(x, course + cy, z), 3)
	await _part_c(x0, z0, y, top)
	await _pipe_brick(x0, z0, y, top)
	await _reel_budget(x0, z0, y)


## Part c: a pond, a jet, an outlet, a leak (Docs/MineWiring.md 34).
func _part_c(x0: int, z0: int, y: int, _top: int) -> void:
	var wr: MineWiring = w.wiring
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var course := floori(y / 3.0)
	var a := x0 + 1
	var b := z0 + 13
	# The pond: 2 x 2 studs, 2 courses deep; its east column a course up (a
	# step), the ground east of that the second step.
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(a, y - 6, b), Vector3i(a + 1, y - 1, b + 1), 0, false))
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(a + 1, y - 6, b), Vector3i(a + 1, y - 4, b + 1), BrickTerrain.MAT_STONE, false))
	await w._frames(10)
	var intake := Vector3i(a, y - 6, b)
	var jet := Vector3i(a + 5, y, b)
	var valve := Vector3i(a + 3, y, b - 1)
	var outlet := Vector3i(a + 3, y, b - 3)
	var placed: Array[bool] = [wr.place_device(intake, &"intake"), wr.place_cable(Vector3i(a + 1, y - 3, b), false, true),
			wr.place_cable(Vector3i(a + 2, y, b), false, true), wr.place_cable(Vector3i(a + 3, y, b), false, true),
			wr.place_cable(Vector3i(a + 4, y, b), false, true), wr.place_device(jet, &"water_jet", false, false, 0),
			wr.place_device(valve, &"valve"), wr.place_cable(Vector3i(a + 3, y, b - 2), false, true),
			wr.place_device(outlet, &"outlet", false, false, 3)]
	g.check("part c: the pond's intake, the pipe up its steps, a jet, a valve and an outlet placed (%s)" % [placed],
			not placed.has(false))
	await _fill_pond(a, b, course)
	var got := 0
	for i in 60:
		await w._frames(4)
		got = int(wr.devices[intake].out)
		if got == 2 and int(wr.devices[jet].out) == 2:
			break
	g.check("part c: the pond 2 deep, its pipe up the steps carries 2 to the jet (%d, %d)" % [got, int(wr.devices[jet].out)],
			got == 2 and int(wr.devices[jet].out) == 2)
	# --- the jet pushes the player on foot standing a stud in front of it.
	var stand := Vector3((a + 6.5) * stud, y * plate + 0.02, (b + 0.5) * stud)
	w.set_on_foot(true, stand)
	await w._frames(6)
	var x_start: float = w.player_feet_local().x
	var far := x_start
	for i in 40:
		await w._frames(2)
		far = maxf(far, float(w.player_feet_local().x))
	g.check("jet: the player standing in front of it is pushed away along +x (%.2f m, pushed %d times)"
			% [far - x_start, int(wr.devices[jet].get("pushed", 0))], far - x_start > 0.3 and int(wr.devices[jet].get("pushed", 0)) > 0)
	w.set_on_foot(false)
	w._fly_to(Vector3((a + 3.0) * stud, y * plate + 2.2, (b + 4.0) * stud), Vector3(0, 0, -1))
	w.walker.pitch = -0.7
	await w._frames(4)
	# --- the outlet: the pond made full again (the jet sprayed some of it
	# away), the valve opened, water out onto the ground. The jet goes first:
	# it emptied the pond again while the pressure was waited for.
	wr.remove_device(jet, false)
	await _fill_pond(a, b, course, true)
	for i in 60:
		await w._frames(4)
		if int(wr.devices[intake].out) == 2:
			break
	wr.use_device(valve)
	var front := Vector3i(a + 3, course, b - 4)
	var wet := false
	for i in 100:
		await w._frames(4)
		if int(BrickFluid.cell_info(front).get("fluid", 0)) == BrickFluid.WATER:
			wet = true
		if wet and int(wr.devices[outlet].get("moved", 0)) >= 4:
			break
	g.check(("outlet: the valve opened, real water runs out of its front onto the ground (%d tiles; outlet pressure %d,"
			+ " valve %s, lake/river top at the pond %d, at its front %d, front %s)")
			% [int(wr.devices[outlet].get("moved", 0)), int(wr.devices[outlet].out), wr.devices[valve].on,
			BrickFluid.lake_top(a, b), BrickFluid.lake_top(front.x, front.z), BrickFluid.cell_info(front)],
			wet and int(wr.devices[outlet].get("moved", 0)) >= 4)
	await g._picture(Vector3((a + 3) * stud, y * plate, (b - 2) * stud), Vector3(-1.4, 2.4, 2.2), "wiring_pipes_out.png")
	var fell := false
	for i in 80:
		await w._frames(4)
		if int(wr.devices[intake].out) < 2:
			fell = true
			break
	g.check("outlet: taken from the pond, its pressure falls (%d)" % int(wr.devices[intake].out), fell)
	# --- a leak: the pond filled again, the valve shut, a pipe shot.
	wr.use_device(valve)
	await _fill_pond(a, b, course, true)
	for i in 60:
		await w._frames(4)
		if int(wr.devices[intake].out) == 2 and wr.level_at(Vector3i(a + 4, y, b)) == 2:
			break
	var cut := Vector3i(a + 4, y, b)
	g.check("leak: a shot breaks a pipe of the pressured run: it leaks", wr.shot(wr.cable_box(cut).get_center()) and wr.leaks.has(cut))
	var leaked := false
	for i in 60:
		await w._frames(4)
		if int(BrickFluid.cell_info(Vector3i(cut.x, course, cut.z)).get("fluid", 0)) == BrickFluid.WATER 				and int(wr.leaks.get(cut, {}).get("moved", 0)) > 0:
			leaked = true
			break
	g.check("leak: water pours out where the pipe was (%d tiles)" % int(wr.leaks.get(cut, {}).get("moved", 0)), leaked)
	# Leave no water standing: the pond and what ran out round it.
	wr.place_cable(cut, false, true)
	for x in range(a - 3, a + 12):
		for z in range(b - 10, b + 5):
			for cy in range(course - 2, course + 1):
				BrickFluid.remove(Vector3i(x, cy, z), -1)
	await w._frames(10)


## Full of still water: 2 courses in the west column, 1 on the step. `empty`
## first: what is left there taken out in the same water tick (a pour on
## water already there would pile up out of the pond).
func _fill_pond(a: int, b: int, course: int, empty := false) -> void:
	if empty:
		for z in range(b, b + 2):
			for cell in [Vector3i(a, course - 2, z), Vector3i(a, course - 1, z), Vector3i(a + 1, course - 1, z)]:
				BrickFluid.remove(cell, -1)
	for z in range(b, b + 2):
		BrickFluid.place(Vector3i(a, course - 2, z), BrickFluid.WATER, BrickFluid.STILL, 3)
		BrickFluid.place(Vector3i(a, course - 1, z), BrickFluid.WATER, BrickFluid.STILL, 3)
		BrickFluid.place(Vector3i(a + 1, course - 1, z), BrickFluid.WATER, BrickFluid.STILL, 3)
	await w._frames(4)


## The pipe brick: a tank's wall carries its intake's pressure out
## (Docs/MineWiring.md 35).
func _pipe_brick(x0: int, z0: int, y: int, top: int) -> void:
	var wr: MineWiring = w.wiring
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var course := floori(y / 3.0)
	var pm := BrickTerrain.MAT_PIPE_BRICK
	# Laid with the builder, as a block.
	var bx := x0 + 13
	var bz := z0 + 7
	w._fly_to(Vector3((bx + 0.5) * stud, y * plate + 1.0, (bz - 3) * stud), Vector3(0, 0, 1))
	w.walker.pitch = -0.6
	await w._frames(4)
	g._hold(&"pipe_brick")
	w.builder.target = {"cell": Vector3i(bx, top, bz), "normal": Vector3i.UP}
	var laid: bool = w.builder.place_target()
	await w._frames(2)
	g.check("brick: RMB with pipe bricks lays one, a pipe node", laid and BrickTerrain.solid_at(bx, y, bz) == pm
			and wr.wires.has(Vector3i(bx, y, bz)) and wr.pipes.has(Vector3i(bx, y, bz)))
	# The tank: inside 2 x 2 (x0+13..14, z0+1..2), stone walls 4 courses high,
	# a pipe brick in its east wall at the bottom course.
	var a := x0 + 13
	var b := z0 + 1
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(a - 1, y, b - 1), Vector3i(a + 2, y + 11, b + 2), BrickTerrain.MAT_STONE, false))
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(a, y, b), Vector3i(a + 1, y + 11, b + 1), 0, false))
	await w._frames(6)
	var node := Vector3i(a + 2, y, b)
	g._lay_brick(node, 1, 1, pm)
	await w._frames(4)
	var intake := Vector3i(a, y, b)
	var sensor := Vector3i(a + 4, y, b)
	var lamp := Vector3i(a + 4, y, b + 1)
	var placed: Array[bool] = [wr.place_device(intake, &"intake"), wr.place_cable(Vector3i(a + 1, y, b), false, true),
			wr.place_cable(Vector3i(a + 3, y, b), false, true), wr.place_device(sensor, &"pressure_sensor"),
			wr.place_device(lamp, &"lamp")]
	g.check("through: the tank's wall a pipe brick, the intake and a pipe inside, a pipe, the sensor and lamp outside (%s, %s)"
			% [wr.pipes.has(node), placed], wr.pipes.has(node) and not placed.has(false))
	for cy in 3:
		for x in range(a, a + 2):
			for z in range(b, b + 2):
				BrickFluid.place(Vector3i(x, course + cy, z), BrickFluid.WATER, BrickFluid.STILL, 3)
	var got := 0
	for i in 60:
		await w._frames(4)
		got = int(wr.devices[sensor].out)
		if got == 3 and wr.is_lit(lamp):
			break
	g.check("through: the sensor outside reads 3 through the wall, its lamp lit (%d)" % got, got == 3 and wr.is_lit(lamp))
	var outside := int(BrickFluid.cell_info(Vector3i(a + 3, course, b)).get("fluid", 0))
	var inside := int(BrickFluid.cell_info(Vector3i(a + 1, course, b)).get("fluid", 0))
	g.check("through: the water stays in -- the pipe brick is solid to it (inside %d, outside %d)" % [inside, outside],
			inside == BrickFluid.WATER and outside == 0)
	await g._picture(Vector3((a + 2) * stud, y * plate + 0.3, (b + 1) * stud), Vector3(2.2, 2.6, -1.6), "wiring_pipe_brick.png")
	# Dug out (a pickaxe's edit): the pressured pipe brick leaks.
	w.terrain_edited(BrickTerrain.fill_box(node, node + Vector3i(0, 2, 0), 0, false))
	await w._frames(4)
	g.check("broken: the pipe brick dug out of the pressured net leaks", not wr.wires.has(node) and wr.leaks.has(node))
	for x in range(a - 3, a + 8):
		for z in range(b - 3, b + 6):
			for cy in range(course - 1, course + 3):
				BrickFluid.remove(Vector3i(x, cy, z), -1)
	await w._frames(10)


## The hose reel and the budget (Docs/MineWiring.md 36).
func _reel_budget(x0: int, z0: int, y: int) -> void:
	var wr: MineWiring = w.wiring
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var course := floori(y / 3.0)
	var pz := z0 + 15
	var pit := Vector3i(x0 + 12, y, pz)
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(pit.x, y - 12, pz), Vector3i(pit.x, y - 1, pz), 0, false))
	await w._frames(6)
	var reel := Vector3i(x0 + 13, y, pz)
	var up := MineWiring.FACE_UP
	var r1 := Vector3i(x0 + 16, y, pz - 1)
	var r2 := Vector3i(x0 + 16, y, pz + 1)
	var placed: Array[bool] = [wr.place_device(reel, &"hose_reel", false, false, 1),
			wr.place_cable(Vector3i(x0 + 14, y, pz), false, true), wr.place_cable(Vector3i(x0 + 15, y, pz), false, true),
			wr.place_cable(Vector3i(x0 + 15, y, pz - 1), false, true), wr.place_cable(Vector3i(x0 + 15, y, pz + 1), false, true),
			wr.place_device(r1, &"hydraulic_piston", false, false, up), wr.place_device(r2, &"hydraulic_piston", false, false, up)]
	g.check("reel: a hose reel on a pit's edge, its pipe to two hydraulic pistons (%s; %s)" % [placed, _why(r1)],
			not placed.has(false))
	var dark := BrickTerrain.MAT_DARK_STONE
	for k in 3:
		g._lay_brick(r1 + Vector3i(0, 3 + 3 * k, 0), 1, 1, dark)
		g._lay_brick(r2 + Vector3i(0, 3 + 3 * k, 0), 1, 1, dark)
	await w._frames(10)
	for cy in range(course - 4, course):
		BrickFluid.place(Vector3i(pit.x, cy, pz), BrickFluid.WATER, BrickFluid.STILL, 3)
	var got := 0
	for i in 60:
		await w._frames(4)
		got = int(wr.devices[reel].out)
		if got == 4 and (bool(wr.devices[r1].on) or bool(wr.devices[r2].on)):
			break
	g.check("reel: its hose 4 courses down, the pit 4 deep: pressure 4 (%d; %s)" % [got, wr.readout({"device": reel})],
			got == 4 and wr.readout({"device": reel}).contains("hose 4 courses down"))
	await g._settle()
	var on1 := bool(wr.devices[r1].on)
	var on2 := bool(wr.devices[r2].on)
	var out_ram: Vector3i = r1 if on1 else r2
	var stalled: Vector3i = r2 if on1 else r1
	g.check("budget: 4 cannot lift 3 + 3 -- one pushes, the other stalls (%s, %s; %s)" % [on1, on2,
			str(wr.devices[stalled].get("stall", ""))], on1 != on2 and str(wr.devices[stalled].get("stall", "")).contains("more than 1"))
	await g._picture(Vector3((x0 + 14) * stud, y * plate + 0.3, pz * stud), Vector3(-1.6, 2.6, -2.4), "wiring_reel.png")
	# The pit drained to 2: under the 3 held, the net is overloaded.
	for cy in range(course - 2, course):
		BrickFluid.remove(Vector3i(pit.x, cy, pz), -1)
	var came_in := false
	for i in 80:
		await w._frames(2)
		if not bool(wr.devices[out_ram].on):
			came_in = true
			break
	g.check("budget: the pit drained to 2, under the 3 held: the piston out comes in", came_in)
	await g._settle()
	for cy in range(course - 5, course + 1):
		BrickFluid.remove(Vector3i(pit.x, cy, pz), -1)
	await w._frames(10)


## What is at a device spot, for a failed placement's message.
func _why(c: Vector3i) -> String:
	var wr: MineWiring = w.wiring
	var cells := []
	for k in [c + Vector3i.DOWN, c, c + Vector3i(0, 1, 0), c + Vector3i(0, 2, 0)]:
		cells.append("%d:%d%s%s" % [k.y - c.y, BrickTerrain.solid_at(k.x, k.y, k.z), "c" if wr.cables.has(k) else "",
				"d" if wr._device_at(k) != null else ""])
	return "at %s %s" % [c, " ".join(cells)]
