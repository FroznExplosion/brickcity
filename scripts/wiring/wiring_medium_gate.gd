extends RefCounted
## -- --gate=wiring, stage 5d the medium parts (Docs/MineWiring.md 42), in the
## real mine world. Run after the cheap parts, or alone with
## `-- --gate=wiring --medium`. Zombies are held standing (brain off) where a
## check needs a body; a held one is hurt as any body, but the wiring's
## senses leave held creatures out, so the turret, laser and smoke checks
## count them in by hand (bodies_fn).
##
## What each check is for:
##   crusher   a piston pushes a placed brick into a zombie: it is hurt.
##   blade     a zombie in a blade's sweep: hurt once the lever is on.
##   turret    a turret of arrows set to creatures only (the player is near),
##             a zombie 6 studs off: it shoots it.
##   laser     a laser lights a receiver; a zombie stood in the beam: dark.
##   smoke     a motion sensor sees a zombie; a smoke vent powered: it does
##             not, and the cloud's look is in the scene.
##   ice       a zombie on an ice tile: its pawn's grip is the ice's.
##   float     a float brick in a walled pit, still water poured round it up
##             over its top: it rises.
##   boulder   a boulder on a ledge, a lever: it rolls off (the ball moves).
##   bow       a bow in the hand, arrows carried: RMB shoots one.
##   picture   user://dev/wiring_medium.png.

var g = null
var w: Node = null
var stud := 0.0
var plate := 0.0


func _zombie(c: Vector3i, y_plate: int):
	if w.mobs == null:
		return null
	var z = w.mobs.spawn_zombie(Vector3((c.x + 0.5) * stud, y_plate * plate + 0.02, (c.z + 0.5) * stud))
	if z != null:
		z.held = true
	return z


func _kill(z) -> void:
	if z != null and is_instance_valid(z) and z.pawn != null and not z.dead:
		z.pawn.health.apply_impact(1000.0, &"")


func run(gate) -> void:
	g = gate
	w = gate.w
	var wr: MineWiring = w.wiring
	stud = BrickWorld.get_stud_metres()
	plate = BrickWorld.get_plate_metres()
	w.set_on_foot(false)
	await w._frames(10)
	var eye: Vector3 = w._eye()
	var x0 := floori(eye.x / stud) + 26
	var z0 := floori(eye.z / stud) + 70
	var s0 := BrickTerrain.surface_plate(x0, z0)
	var ground := floori(float(s0 + 1) / 3.0) * 3 - 1
	var top := ground + 24
	for res in [BrickTerrain.fill_box(Vector3i(x0 - 2, top + 1, z0 - 2), Vector3i(x0 + 29, top + 60, z0 + 21), 0, false),
			BrickTerrain.fill_box(Vector3i(x0 - 2, ground - 15, z0 - 2), Vector3i(x0 + 29, top, z0 + 21), BrickTerrain.MAT_STONE, false)]:
		w.terrain_edited(res)
	var c0 := floori((top + 1) / 3.0)
	for x in range(x0 - 2, x0 + 30):
		for z in range(z0 - 2, z0 + 22):
			for cy in range(c0, c0 + 8):
				BrickFluid.remove(Vector3i(x, cy, z), -1)
	await w._frames(30)
	wr.clear()
	await w._frames(2)
	var y := top + 1
	if w.mobs != null:
		w.mobs.auto = false
	w._fly_to(Vector3((x0 + 12.5) * stud, y * plate + 3.0, (z0 - 6.0) * stud), Vector3(0, 0, 1))
	await w._frames(10)
	# --- crusher: a piston, a brick, a zombie in front of it
	var pis := Vector3i(x0 + 2, y, z0 + 2)
	var plev := Vector3i(pis.x - 1, y, pis.z)
	wr.place_device(pis, &"piston", false, false, 0)
	wr.place_device(plev, &"lever")
	g._lay_brick(Vector3i(pis.x + 1, y, pis.z), 1, 1, BrickTerrain.MAT_DARK_STONE)
	var zc = _zombie(Vector3i(pis.x + 2, y, pis.z), y)
	# --- blade: a zombie in its sweep
	var bl := Vector3i(x0 + 2, y, z0 + 8)
	var blev := Vector3i(bl.x - 1, y, bl.z)
	wr.place_device(bl, &"blade", false, false, 0)
	wr.place_device(blev, &"lever")
	var zb = _zombie(Vector3i(bl.x + 2, y, bl.z), y)
	# Held zombies are no bodies to the wiring (MineWiring.creature_feet):
	# for the turret, the beam and the sensor they are counted here.
	var held_bodies: Array = []
	var old_fn: Callable = wr.bodies_fn
	wr.bodies_fn = func() -> Array:
		var out: Array = old_fn.call()
		for z in held_bodies:
			if z != null and is_instance_valid(z) and not z.dead:
				out.append(z.feet())
		return out
	# --- turret: arrows, a zombie 6 studs off
	var tu := Vector3i(x0 + 2, y, z0 + 14)
	var tlev := Vector3i(tu.x - 1, y, tu.z)
	wr.place_device(tu, &"turret", false, false, 0)
	wr.place_device(tlev, &"lever")
	wr.devices[tu].slots[0] = ItemStack.make(&"arrow", 8)
	# Creatures only: the player flying nearby is otherwise the nearest body.
	wr.use_device(tu, "use2")
	wr.use_device(tu, "use2")
	var zt = _zombie(Vector3i(tu.x + 6, y, tu.z), y)
	held_bodies.append(zt)
	await w._frames(30)
	var hp_c: float = zc.hp() if zc != null else 0.0
	var hp_b: float = zb.hp() if zb != null else 0.0
	var hp_t: float = zt.hp() if zt != null else 0.0
	var crushed0 := wr.crushed
	for lv in [plev, blev, tlev]:
		wr.use_device(lv)
	for i in 8:
		await w._frames(10)
	g.check("crusher: the piston drove its brick into the zombie (hp %.0f -> %.0f, crushed %d)"
			% [hp_c, zc.hp() if zc != null and is_instance_valid(zc) else -1.0, wr.crushed - crushed0],
			zc != null and wr.crushed > crushed0)
	g.check("blade: the zombie in its sweep hurt (hp %.0f -> %.0f)" % [hp_b, zb.hp() if zb != null and is_instance_valid(zb) else -1.0],
			zb != null and (not is_instance_valid(zb) or zb.hp() < hp_b))
	g.check("turret: it shot the zombie 6 studs off (%s; hp %.0f -> %.0f)" % [wr.readout({"device": tu}), hp_t,
			zt.hp() if zt != null and is_instance_valid(zt) else -1.0],
			wr.devices[tu].slots[0].count < 8 and zt != null and (not is_instance_valid(zt) or zt.hp() < hp_t))
	await g._picture(Vector3((x0 + 4.5) * stud, y * plate + 0.4, (z0 + 8.5) * stud), Vector3(-3.0, 3.0, -4.0), "wiring_medium.png")
	for z in [zc, zb, zt]:
		_kill(z)
	# --- laser into a receiver, a zombie stood in the beam
	var lz := Vector3i(x0 + 10, y, z0 + 2)
	var rx := Vector3i(x0 + 18, y, z0 + 2)
	wr.place_device(lz, &"laser", false, false, 0)
	wr.place_device(rx, &"laser_receiver")
	await w._frames(20)
	var lit_before: bool = int(wr.devices[rx].out) == 15
	var zl = _zombie(Vector3i(x0 + 14, y, z0 + 2), y)
	held_bodies.append(zl)
	await w._frames(30)
	g.check("laser: the receiver lit, then dark with a zombie in the beam (%s; %s)" % [lit_before, wr.readout({"device": lz})],
			lit_before and int(wr.devices[rx].out) == 0)
	_kill(zl)
	# --- smoke between a motion sensor and a zombie
	var ms := Vector3i(x0 + 10, y, z0 + 8)
	var vent := Vector3i(x0 + 10, y, z0 + 6)
	var vlev := Vector3i(vent.x - 1, y, vent.z)
	wr.place_device(ms, &"motion_sensor", false, false, 0)
	wr.place_device(vent, &"smoke_vent", false, false, 0)
	wr.place_device(vlev, &"lever")
	var zs = _zombie(Vector3i(x0 + 14, y, z0 + 8), y)
	held_bodies.append(zs)
	await w._frames(30)
	var saw: bool = int(wr.devices[ms].out) == 15
	wr.use_device(vlev)
	await w._frames(30)
	var cloud: bool = not wr.smokes.is_empty() and wr.smokes[0].node != null and is_instance_valid(wr.smokes[0].node)
	g.check("smoke: the sensor saw the zombie, then not through the smoke (%s, cloud %s)" % [saw, cloud],
			saw and int(wr.devices[ms].out) == 0 and cloud)
	_kill(zs)
	wr.use_device(vlev)
	wr.bodies_fn = old_fn
	# --- ice under a zombie
	var ice := Vector3i(x0 + 10, y, z0 + 14)
	wr.place_device(ice, &"ice_tile")
	var zi = _zombie(ice, y + 1)
	await w._frames(30)
	g.check("ice: the zombie on it slides (grip %s)" % [zi.pawn.floor_grip if zi != null else "no zombie"],
			zi != null and zi.pawn.floor_grip < 0.5)
	_kill(zi)
	# --- a float brick in a walled pit, water poured round it
	var px := x0 + 22
	var pz := z0 + 3
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(px - 1, y - 6, pz - 1), Vector3i(px + 1, y - 1, pz + 1), 0, false))
	await w._frames(10)
	var fl := Vector3i(px, y - 6, pz)
	var ok_f: bool = wr.place_device(fl, &"float_brick")
	await w._frames(6)
	var course := floori((y - 6) / 3.0)
	for dx in [-1, 0, 1]:
		for dz in [-1, 0, 1]:
			if dx == 0 and dz == 0:
				continue
			for k in 2:
				BrickFluid.place(Vector3i(px + dx, course + k, pz + dz), BrickFluid.WATER, BrickFluid.STILL, 3)
	var rose := false
	for i in 40:
		await w._frames(6)
		if not wr.devices.has(fl):
			rose = true
			break
	g.check("float: water poured round it up over its top, it rose (%s; %s)" % [ok_f, wr.readout({"device": fl}) if wr.devices.has(fl) else "moved"],
			ok_f and rose)
	# --- a boulder on a ledge
	var lx := x0 + 22
	var lzz := z0 + 12
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(lx, y, lzz), Vector3i(lx + 1, y + 5, lzz + 1), BrickTerrain.MAT_STONE, false))
	await w._frames(6)
	var bo := Vector3i(lx, y + 6, lzz)
	var ok_b: bool = wr.place_device(bo, &"boulder", false, false, 0)
	var rolled0 := wr.boulders_rolled
	await w._frames(10)
	var bstart: Vector3 = wr.device_box(bo).get_center() if ok_b else Vector3.ZERO
	var blev2 := Vector3i(lx - 1, y + 6, lzz)
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(lx - 1, y, lzz), Vector3i(lx - 1, y + 5, lzz), BrickTerrain.MAT_STONE, false))
	wr.place_device(blev2, &"lever")
	wr.use_device(blev2)
	await w._frames(60)
	var ball: Node3D = null
	for ch in wr.get_children():
		if ch is WiringBoulder:
			ball = ch
	var moved: float = ball.position.distance_to(bstart) if ball != null else -1.0
	g.check("boulder: let go off its ledge, it rolls (%s; moved %.2f m)" % [ok_b, moved],
			ok_b and wr.boulders_rolled == rolled0 + 1 and (ball == null or moved > 0.5))
	# --- the bow
	g._hold(&"bow")
	var shots0: int = WiringArrow.shot_count
	w.builder._bow_next = 0.0
	var shot: bool = w.builder.place_target()
	await w._frames(4)
	g.check("bow: RMB with it shoots an arrow (%s)" % shot, shot and WiringArrow.shot_count == shots0 + 1)
