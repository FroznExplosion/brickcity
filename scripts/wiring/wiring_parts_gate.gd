extends RefCounted
## -- --gate=wiring, stage 5c the cheap parts (Docs/MineWiring.md 41), in the
## real mine world. Run after the placer and breaker, or alone with
## `-- --gate=wiring --parts`.
##
## What each check is for:
##   keyhole   the builder's RMB with a red key in hand puts it in a red
##             keyhole (a lamp beside it lights); RMB again gives it back.
##   spikes    a zombie held standing on a spike strip: the lever on, it is
##             hurt (its health drops).
##   crumble   a zombie standing on a crumble tile (let go: a held one presses
##             nothing): the tile is gone about a second later.
##   spring    the same on a spring tile: it throws it (the tile counts a
##             throw).
##   charge    two charge bricks in a stone wall, a lever at the first: on,
##             both go off (the second a tick after, a chain -- also when the
##             blast took its ground first) and the wall round them is broken.
##   false     a false wall in a gap of a stone wall: it took the stone's
##             look, and a ray through it hits the stone behind, not it.
##   picture   user://dev/wiring_parts.png.

var g = null   # the wiring gate: check, _hold, _picture, _settle, w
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
	# A dry stone plateau 8 courses up (the --turns patch's recipe), beyond the
	# bore's patch.
	var x0 := floori(eye.x / stud) + 26
	var z0 := floori(eye.z / stud) + 50
	var s0 := BrickTerrain.surface_plate(x0, z0)
	var ground := floori(float(s0 + 1) / 3.0) * 3 - 1
	var top := ground + 24
	for res in [BrickTerrain.fill_box(Vector3i(x0 - 2, top + 1, z0 - 2), Vector3i(x0 + 21, top + 60, z0 + 13), 0, false),
			BrickTerrain.fill_box(Vector3i(x0 - 2, ground - 15, z0 - 2), Vector3i(x0 + 21, top, z0 + 13), BrickTerrain.MAT_STONE, false)]:
		w.terrain_edited(res)
	var c0 := floori((top + 1) / 3.0)
	for x in range(x0 - 2, x0 + 22):
		for z in range(z0 - 2, z0 + 14):
			for cy in range(c0, c0 + 8):
				BrickFluid.remove(Vector3i(x, cy, z), -1)
	await w._frames(30)
	wr.clear()
	await w._frames(2)
	var y := top + 1
	if w.mobs != null:
		w.mobs.auto = false
	# --- keyhole with the builder's hand
	var kh := Vector3i(x0 + 2, y, z0 + 2)
	var lamp := Vector3i(x0 + 3, y, z0 + 2)
	var ok_k: bool = wr.place_device(kh, &"keyhole") and wr.place_device(lamp, &"lamp")
	w._fly_to(Vector3((kh.x + 0.5) * stud, y * plate + 1.0, (kh.z - 4.0) * stud), Vector3(0, 0, 1))
	await w._frames(10)
	g._hold(&"key_red")
	w.builder.target = {"device": kh}
	var put: bool = w.builder.place_target()
	await g._settle()
	g.check("keyhole: RMB with a red key puts it in, the lamp beside lights (%s; %s)" % [ok_k, wr.readout({"device": kh})],
			put and int(wr.devices[kh].get("key", -1)) == 0 and bool(wr.devices[lamp].lit))
	w.builder.target = {"device": kh}
	var back: bool = w.builder.place_target()
	await g._settle()
	g.check("keyhole: RMB again gives it back, the lamp dark", back and int(wr.devices[kh].key) == -1
			and not bool(wr.devices[lamp].lit))
	# --- spikes, crumble, spring: a zombie held standing on each
	var sp := Vector3i(x0 + 6, y, z0 + 6)
	var cr := Vector3i(x0 + 10, y, z0 + 6)
	var sg := Vector3i(x0 + 14, y, z0 + 6)
	var slev := Vector3i(sp.x - 1, y, sp.z)
	var ok_f: bool = wr.place_device(sp, &"spike_strip") and wr.place_device(slev, &"lever") \
			and wr.place_device(cr, &"crumble_tile") and wr.place_device(sg, &"spring_tile", false, false, 2)
	g.check("floor: a spike strip, a crumble tile, a spring tile laid (%s)" % ok_f, ok_f)
	var zs := []
	for c in [sp, cr, sg]:
		var z = null
		if w.mobs != null:
			z = w.mobs.spawn_zombie(Vector3((c.x + 0.5) * stud, (y + 1) * plate + 0.02, (c.z + 0.5) * stud))
			if z != null:
				z.held = true
		zs.append(z)
	w._fly_to(Vector3((x0 + 10.5) * stud, y * plate + 2.2, (z0 - 2.0) * stud), Vector3(0, 0, 1))
	await w._frames(30)
	var hp0: float = zs[0].hp() if zs[0] != null else 0.0
	# A held creature presses no tile (MineWiring.creature_feet): the two on
	# the crumble and spring tiles are let go -- their first tick there is
	# enough.
	for z in [zs[1], zs[2]]:
		if z != null:
			z.held = false
	wr.use_device(slev)
	for i in 6:
		await w._frames(10)
	var hp1: float = zs[0].hp() if zs[0] != null and is_instance_valid(zs[0]) else hp0
	g.check("spikes: the lever on, the zombie on them hurt (hp %.0f -> %.0f, %d hurts)" % [hp0, hp1,
			int(wr.devices[sp].get("hurt", 0))], zs[0] != null and hp1 < hp0)
	var cracked: bool = wr.devices.has(cr) and bool(wr.devices[cr].get("cracked", false))
	for i in 12:
		if not wr.devices.has(cr):
			break
		cracked = cracked or bool(wr.devices[cr].get("cracked", false))
		await w._frames(10)
	g.check("crumble: the zombie on it -- the tile gone about a second later (%s)"
			% ("gone" if not wr.devices.has(cr) else ("cracked, still there" if cracked else "never cracked")),
			not wr.devices.has(cr))
	g.check("spring: the zombie on it thrown (%d)" % int(wr.devices[sg].get("thrown", 0)),
			int(wr.devices[sg].get("thrown", 0)) > 0)
	await g._picture(Vector3((x0 + 10.5) * stud, y * plate + 0.3, (z0 + 6.5) * stud), Vector3(-1.5, 2.2, -3.2), "wiring_parts.png")
	for z in zs:
		if z != null and is_instance_valid(z) and z.pawn != null and not z.dead:
			z.pawn.health.apply_impact(1000.0, &"")
	# --- charge bricks in a stone wall
	var wz := z0 + 10
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(x0 + 2, y, wz), Vector3i(x0 + 12, y + 8, wz), BrickTerrain.MAT_STONE, false))
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(x0 + 5, y, wz), Vector3i(x0 + 5, y + 2, wz), 0, false))
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(x0 + 8, y, wz), Vector3i(x0 + 8, y + 2, wz), 0, false))
	await w._frames(10)
	var ca := Vector3i(x0 + 5, y, wz)
	var cb := Vector3i(x0 + 8, y, wz)
	var clev := Vector3i(x0 + 5, y, wz - 1)
	var ok_c: bool = wr.place_device(ca, &"charge_brick") and wr.place_device(cb, &"charge_brick") and wr.place_device(clev, &"lever")
	await w._frames(10)
	var gone0: int = wr.charges_gone
	w._fly_to(Vector3((x0 + 6.5) * stud, y * plate + 1.4, (wz - 14.0) * stud), Vector3(0, 0, 1))
	await w._frames(10)
	wr.use_device(clev)
	for i in 8:
		await w._frames(10)
	var holes := 0
	for x in [x0 + 4, x0 + 6, x0 + 7, x0 + 9]:
		if BrickTerrain.solid_at(x, y + 4, wz) == 0:
			holes += 1
	g.check("charge: both go off, the second a chain (%s; gone %d)" % [ok_c, wr.charges_gone - gone0],
			ok_c and wr.charges_gone - gone0 == 2 and not wr.devices.has(ca) and not wr.devices.has(cb))
	g.check("charge: the wall round them broken (%d of 4 studs over them open)" % holes, holes >= 2)
	# --- a false wall in a gap of a stone wall, stone behind it
	var fz := z0 + 2
	var fx := x0 + 18
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(fx - 1, y, fz), Vector3i(fx + 1, y + 5, fz), BrickTerrain.MAT_STONE, false))
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(fx, y, fz), Vector3i(fx, y + 2, fz), 0, false))
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(fx - 1, y, fz + 3), Vector3i(fx + 1, y + 5, fz + 3), BrickTerrain.MAT_STONE, false))
	await w._frames(10)
	var fw := Vector3i(fx, y, fz)
	var ok_w: bool = wr.place_device(fw, &"false_wall")
	await w._frames(30)
	var from: Vector3 = w.to_global(Vector3((fx + 0.5) * stud, (y + 1.5) * plate, (fz - 3.0) * stud))
	var to: Vector3 = w.to_global(Vector3((fx + 0.5) * stud, (y + 1.5) * plate, (fz + 6.0) * stud))
	var q := PhysicsRayQueryParameters3D.create(from, to, Layers.WORLD | Layers.STRUCTURE)
	var hit: Dictionary = (w as Node3D).get_world_3d().direct_space_state.intersect_ray(q)
	var hz: float = (w.to_local(hit.position) as Vector3).z / stud if not hit.is_empty() else -1.0
	g.check("false wall: it took the stone's look (%s)" % [wr.devices[fw].get("mat", 0) if ok_w else "not laid"],
			ok_w and int(wr.devices[fw].get("mat", 0)) == BrickTerrain.MAT_STONE)
	g.check("false wall: a ray through it hits the stone behind (stud z %.2f; the false wall is %d..%d)" % [hz, fz, fz + 1],
			ok_w and hz >= float(fz + 2))
