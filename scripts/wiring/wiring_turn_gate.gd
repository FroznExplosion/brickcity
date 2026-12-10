extends RefCounted
## -- --gate=wiring, stage 4b the turntable (Docs/MineWiring.md 37), in the
## real mine world with real placed bricks. Run after the pipes, or alone with
## `-- --gate=wiring --turns`.
##
## What each check is for:
##   lay       RMB with a turntable lays one (2 x 2) facing away from the
##             camera.
##   on top    a block in the hand, the camera looking down at the
##             turntable's top: the builder aims at it and RMB lays the block
##             ON it, and the collapse leaves it standing there.
##   turn      a 2x1 brick on it, a lever beside it (step right): on, the
##             brick turns a quarter about the turntable's middle -- still one
##             placed brick, now its turned rectangle.
##   swing     swing right: on, a quarter out; off, back.
##   pictures  user://dev/wiring_turntable.png.

var g = null   # the wiring gate: check, _hold, _picture, _lay_brick, _is_brick, _settle, w
var w: Node = null


func run(gate) -> void:
	g = gate
	w = gate.w
	var wr: MineWiring = w.wiring
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	w.set_on_foot(false)
	await w._frames(10)
	var eye: Vector3 = w._eye()
	# Off to one side of the pipes' patch: their pistons' dropped stacks lie
	# there as fallen pieces, and the builder aims at a piece before the
	# ground (the first full run's empty target).
	var x0 := floori(eye.x / stud) + 26
	var z0 := floori(eye.z / stud) + 10
	var s0 := BrickTerrain.surface_plate(x0, z0)
	var top := floori(float(s0 + 1) / 3.0) * 3 - 1
	for res in [BrickTerrain.fill_box(Vector3i(x0 - 2, top + 1, z0 - 2), Vector3i(x0 + 13, top + 60, z0 + 13), 0, false),
			BrickTerrain.fill_box(Vector3i(x0 - 2, top - 15, z0 - 2), Vector3i(x0 + 13, top, z0 + 13), BrickTerrain.MAT_STONE, false)]:
		w.terrain_edited(res)
	await w._frames(30)
	wr.clear()   # nothing of the sections before stands on this patch
	await w._frames(2)
	var y := top + 1
	# --- laid with the builder, facing away from the camera (+z)
	var tc := Vector3i(x0 + 5, y, z0 + 4)
	w._fly_to(Vector3((tc.x + 0.5) * stud, y * plate + 1.0, (tc.z - 4.0) * stud), Vector3(0, 0, 1))
	w.walker.pitch = -0.5
	await w._frames(6)
	g._hold(&"turntable")
	w.builder.target = {"cell": Vector3i(tc.x, top, tc.z), "normal": Vector3i.UP}
	var laid: bool = w.builder.place_target()
	g.check("lay: RMB with a turntable lays one facing away (+z) (%s)" % laid, laid and wr.devices.has(tc)
			and int(wr.devices[tc].facing) == 2)
	if not wr.devices.has(tc):
		return
	var pv := WiringTurns.pivot(wr, tc)
	var mx := pv.x - 1
	var mz := pv.y - 1
	var tbox := wr.device_box(tc)
	# --- a block laid ON its top: the camera looking straight down at it.
	var aim := Vector3(pv.x * stud - stud * 0.5, tbox.end.y, pv.y * stud - stud * 0.5)
	# (The eye 2.6 m up and 1.2 m back: nearer, the flying player's own box
	# reached into where the block goes and the builder refused it.)
	var eye_at := aim + Vector3(0, 2.6, -1.2)
	w._fly_to(eye_at - Vector3(0, 1.6, 0), Vector3(0, 0, 1))
	var dv := (aim - eye_at).normalized()
	w.walker.pitch = asin(clampf(dv.y, -1.0, 1.0))
	await w._frames(14)
	g._hold(&"stone")
	# Build mode on: a section before turned the builder off, and it aims at
	# nothing then (the first full run's empty target).
	w.builder.set_active(true)
	await w._frames(2)
	w.builder.update_target()
	var tgt: Dictionary = w.builder.target
	var ec: Camera3D = w._eye_camera()
	g.check("on top: a block in the hand, looking at its top -- aimed at it to lay on (%s; eye %s looking %s, aim %s, on foot %s)"
			% [str(tgt), w.to_local(ec.global_position), -ec.global_transform.basis.z, aim, w.on_foot],
			tgt.has("device") and tgt.has("cell") and Vector3i(tgt.get("normal", Vector3i.ZERO)) == Vector3i.UP
			and int(Vector3i(tgt.cell).y) == y + 2)
	var put: bool = w.builder.place_target()
	await w._frames(30)
	var on_top := 0
	for k in WiringTurns.top_cells(wr, tc):
		if BrickTerrain.solid_at(k.x, k.y, k.z) != 0:
			on_top += 1
	g.check("on top: RMB lays the block on it, and it stays standing (%d of its 4 studs covered)" % on_top, put and on_top > 0)
	# Cleared for the turn test (a 2x2 block on a 2x2 turntable turns into itself).
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(mx - 2, y + 3, mz - 2), Vector3i(mx + 3, y + 8, mz + 3), 0, false))
	await w._frames(10)
	# --- a 2x1 brick on it, a lever beside it: step right.
	var dark := BrickTerrain.MAT_DARK_STONE
	g._lay_brick(Vector3i(mx, y + 3, mz), 2, 1, dark)
	var lever := Vector3i(mx - 1, y, mz)
	wr.place_device(lever, &"lever")
	await w._frames(20)
	g.check("turn: a 2x1 brick stands on it (held up)", g._is_brick(Vector3i(mx, y + 3, mz), 2, 1))
	wr.use_device(lever)
	await g._settle()
	var r1 := WiringTurns.turn_rect(Vector4i(mx, mz, 2, 1), pv, 1)
	g.check("turn: the lever on -- a quarter right, still one placed brick, now %s (turns %d)"
			% [r1, int(wr.devices[tc].get("turns", 0))], g._is_brick(Vector3i(r1.x, y + 3, r1.y), r1.z, r1.w)
			and not g._is_brick(Vector3i(mx, y + 3, mz), 2, 1))
	await g._picture(Vector3(pv.x * stud, y * plate + 0.4, pv.y * stud), Vector3(-1.2, 1.8, -1.8), "wiring_turntable.png")
	# --- swing right: out on, back off.
	wr.use_device(lever)
	await g._settle()
	wr.use_device(tc)
	wr.use_device(tc)
	await w._frames(4)
	wr.use_device(lever)
	await g._settle()
	var r2 := WiringTurns.turn_rect(r1, pv, 1)
	g.check("swing: mode swing right, on -- a quarter out (%s)" % [r2], g._is_brick(Vector3i(r2.x, y + 3, r2.y), r2.z, r2.w)
			and bool(wr.devices[tc].on))
	wr.use_device(lever)
	await g._settle()
	g.check("swing: off -- back", g._is_brick(Vector3i(r1.x, y + 3, r1.y), r1.z, r1.w) and not bool(wr.devices[tc].on))
