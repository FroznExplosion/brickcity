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
## The winch (Docs/MineWiring.md 38), beside it: a stone ledge 5 courses
## high, a winch on it facing over the edge, a portcullis of three real
## placed bricks stacked under its rope (the bottom one on the ground):
##   hooked    the readout says 3 bricks.
##   lifted    a lever on, travel 2: the whole stack two courses up, still
##             placed bricks, its bottom off the ground -- and still there a
##             second later (the collapse leaves what hangs on the rope).
##   lowered   off: back down, standing on the ground.
##   pictures  user://dev/wiring_turntable.png, wiring_winch.png.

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
	var ground := floori(float(s0 + 1) / 3.0) * 3 - 1
	# A plateau 8 courses over the ground there: a lake beside a patch cut to
	# the ground's level flooded it once, and the builder (rightly) lays no
	# brick floating in water (Docs/MineWaterNext.md R3).
	var top := ground + 24
	for res in [BrickTerrain.fill_box(Vector3i(x0 - 2, top + 1, z0 - 2), Vector3i(x0 + 13, top + 60, z0 + 13), 0, false),
			BrickTerrain.fill_box(Vector3i(x0 - 2, ground - 15, z0 - 2), Vector3i(x0 + 13, top, z0 + 13), BrickTerrain.MAT_STONE, false)]:
		w.terrain_edited(res)
	var c0 := floori((top + 1) / 3.0)
	for x in range(x0 - 2, x0 + 14):
		for z in range(z0 - 2, z0 + 14):
			for cy in range(c0, c0 + 8):
				BrickFluid.remove(Vector3i(x, cy, z), -1)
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
	# Why a refused block was refused (the builder's own tests).
	var b: Node = w.builder
	var to_b: Vector3i = b._block_of(Vector3i(tgt.get("cell", Vector3i.ZERO))) + Vector3i.UP
	var bbox := AABB(b._cell_lo(to_b), b._block_size_m())
	var why := "player %s, chest %s, device %s, water %s" % [b._blocks_player(to_b), w.chests.overlaps(bbox),
			wr.overlaps(bbox), b.floats_on_water(to_b)]
	var put: bool = w.builder.place_target()
	await w._frames(30)
	var on_top := 0
	for k in WiringTurns.top_cells(wr, tc):
		if BrickTerrain.solid_at(k.x, k.y, k.z) != 0:
			on_top += 1
	g.check("on top: RMB lays the block on it, and it stays standing (%d of its 4 studs covered; %s)" % [on_top, why],
			put and on_top > 0)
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
	await _winch(x0, z0, y)


## The winch: a portcullis lifted and lowered (Docs/MineWiring.md 38).
func _winch(x0: int, z0: int, y: int) -> void:
	var wr: MineWiring = w.wiring
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var lx := x0 + 2
	var lz := z0 + 10
	# The ledge: stone 2 studs (z) x 1 (x), 5 courses high -- the stack's top
	# goes up two courses and the rope winds in at the winch's own course.
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(lx, y, lz), Vector3i(lx, y + 14, lz + 1), BrickTerrain.MAT_STONE, false))
	await w._frames(6)
	var winch := Vector3i(lx, y + 15, lz)
	var lever := Vector3i(lx, y + 15, lz + 1)
	var ok_p: bool = wr.place_device(winch, &"winch", false, false, 0, 2) and wr.place_device(lever, &"lever")
	var dark := BrickTerrain.MAT_DARK_STONE
	for k in 3:
		g._lay_brick(Vector3i(lx + 1, y + 3 * k, lz), 1, 1, dark)
	await w._frames(20)
	g.check("winch: on a ledge facing over its edge, a portcullis of 3 under its rope -- hooked (%s; %s)"
			% [ok_p, wr.readout({"device": winch})], ok_p and wr.readout({"device": winch}).contains("hooked 3 bricks"))
	wr.use_device(lever)
	for i in 6:
		await g._settle()
		if int(wr.devices[winch].get("raised", 0)) == 2 and wr._moves.is_empty():
			break
	var up_ok: bool = g._is_brick(Vector3i(lx + 1, y + 6, lz), 1, 1) and g._is_brick(Vector3i(lx + 1, y + 12, lz), 1, 1) \
			and BrickTerrain.solid_at(lx + 1, y, lz) == 0
	g.check("winch: on, travel 2 -- the whole stack two courses up, still placed, off the ground (up %d)"
			% int(wr.devices[winch].get("raised", 0)), up_ok)
	await w._frames(60)
	g.check("winch: a second later it still hangs there (the collapse leaves it)",
			g._is_brick(Vector3i(lx + 1, y + 6, lz), 1, 1) and g._is_brick(Vector3i(lx + 1, y + 12, lz), 1, 1))
	await g._picture(Vector3((lx + 1) * stud, (y + 6) * plate, lz * stud), Vector3(-1.6, 1.2, -2.2), "wiring_winch.png")
	wr.use_device(lever)
	for i in 6:
		await g._settle()
		if int(wr.devices[winch].get("raised", 0)) == 0 and wr._moves.is_empty():
			break
	g.check("winch: off -- back down, standing on the ground (up %d)" % int(wr.devices[winch].get("raised", 0)),
			g._is_brick(Vector3i(lx + 1, y, lz), 1, 1) and g._is_brick(Vector3i(lx + 1, y + 6, lz), 1, 1))
