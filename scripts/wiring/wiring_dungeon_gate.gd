extends RefCounted
## -- --gate=wiring, generated traps (Docs/MineWiring.md 46), in the real mine
## world. Run last, or alone with `-- --gate=wiring --dungeon`.
##
## What each check is for:
##   lay       a trap stone set on a stone plateau facing +z lays a spike
##             corridor in the real ground: no part or wire missed, its inside
##             and its door gap cleared, its floor and walls solid.
##   clock     in the real tick the near half's spikes and the far half's both
##             come up within a few seconds, not together.
##   spikes    a zombie held on a near strip is hurt (its health drops).
##   arrows    RMB on the stone: an arrow wall in its place; the player walking
##             across its string fires all four shooters (an arrow each).
##   rearm     (step D2) the player flies 40 m off: within about a minute
##             (AWAY_TICKS) the shooters are full again; back across the
##             string, all four fire again.
##   floor     (D3) the crumbling bridge, the third step, the slide: see
##             _floor_kits.
##   picture   user://dev/wiring_dungeon_spikes.png, wiring_dungeon_arrows.png,
##             wiring_dungeon_bridge.png, wiring_dungeon_slide.png.

var g = null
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
	var x0 := floori(eye.x / stud) - 30
	var z0 := floori(eye.z / stud) + 50
	var s0 := BrickTerrain.surface_plate(x0, z0)
	var ground := floori(float(s0 + 1) / 3.0) * 3 - 1
	var top := ground + 24
	for res in [BrickTerrain.fill_box(Vector3i(x0 - 12, top + 1, z0 - 4), Vector3i(x0 + 14, top + 60, z0 + 30), 0, false),
			BrickTerrain.fill_box(Vector3i(x0 - 12, ground - 15, z0 - 4), Vector3i(x0 + 14, top, z0 + 30), BrickTerrain.MAT_STONE, false)]:
		w.terrain_edited(res)
	await w._frames(30)
	wr.clear()
	await w._frames(2)
	var y := top + 1
	# --- lay: a trap stone facing +z
	var s := Vector3i(x0, y, z0)
	WiringDungeon.misses.clear()
	var ok: bool = wr.place_device(s, &"trap_stone", false, false, 2)
	var id := WiringDungeon.room_of_stone(wr, s)
	g.check("lay: a trap stone facing +z lays a spike corridor (room %d)" % id,
			ok and id > 0 and wr.rooms[id].kind == "spike_corridor")
	if id == 0:
		return
	var r: Dictionary = wr.rooms[id]
	g.check("lay: no part or wire missed (%s)" % [WiringDungeon.misses], WiringDungeon.misses.is_empty())
	var inside := WiringDungeon.at(r, 2, 6, 9)
	var door := WiringDungeon.at(r, 2, 3, -1)
	var floor_c := WiringDungeon.at(r, 2, -1, 9)
	var wall_c := WiringDungeon.at(r, WiringDungeon.WIDE, 6, 9)
	g.check("lay: inside and the door gap clear, floor and wall solid",
			BrickTerrain.solid_at(inside.x, inside.y, inside.z) == 0 and BrickTerrain.solid_at(door.x, door.y, door.z) == 0
			and BrickTerrain.solid_at(floor_c.x, floor_c.y, floor_c.z) != 0 and BrickTerrain.solid_at(wall_c.x, wall_c.y, wall_c.z) != 0)
	# --- spikes: a zombie held on a near strip
	var sp := WiringDungeon.at(r, 2, 0, 2)
	var z = null
	if w.mobs != null:
		z = w.mobs.spawn_zombie(Vector3((sp.x + 0.5) * stud, (sp.y + 1) * plate + 0.02, (sp.z + 0.5) * stud))
		if z != null:
			z.held = true
	w._fly_to(Vector3((sp.x + 0.5) * stud, y * plate + 1.6, (sp.z - 3.0) * stud), Vector3(0, 0, 1))
	var hp0: float = z.hp() if z != null else 0.0
	await w._frames(4)
	# A spawn finds the ground's top -- here the room's roof: put it on the
	# strip by its feet.
	var on_strip := Vector3((sp.x + 0.5) * stud, (sp.y + 1) * plate + 0.02, (sp.z + 0.5) * stud)
	if z != null and z.pawn != null and z.feet().distance_to(on_strip) > 0.3:
		z.pawn.place(wr.to_global(on_strip))
	await w._frames(16)
	var zf: Vector3 = z.feet() if z != null else Vector3.INF
	var near_up := 0
	var far_up := 0
	var both := 0
	var far := WiringDungeon.at(r, 2, 0, 11)
	for i in 40:
		await w._frames(4)
		var a: bool = wr.devices.has(sp) and bool(wr.devices[sp].on)
		var b: bool = wr.devices.has(far) and bool(wr.devices[far].on)
		near_up += 1 if a else 0
		far_up += 1 if b else 0
		both += 1 if a and b else 0
	g.check("clock: the near and far halves' spikes both come up, not together (%d, %d, both %d of 40)"
			% [near_up, far_up, both], near_up >= 8 and far_up >= 8 and both <= 6)
	var hp1: float = z.hp() if z != null and is_instance_valid(z) else hp0
	var zf_end: Vector3 = z.feet() if z != null and is_instance_valid(z) else Vector3.INF
	g.check("spikes: a zombie held on a near strip is hurt (hp %.0f -> %.0f, %d hurts, feet %.2f m from the strip's top, %.2f m at the end)"
			% [hp0, hp1, int(wr.devices[sp].get("hurt", 0)) if wr.devices.has(sp) else -1, zf.distance_to(on_strip),
			zf_end.distance_to(on_strip)],
			z != null and hp1 < hp0)
	await g._picture(Vector3((sp.x + 0.5) * stud, y * plate + 0.3, (sp.z + 4.0) * stud), Vector3(-1.2, 2.0, -3.5),
			"wiring_dungeon_spikes.png")
	if z != null and is_instance_valid(z) and z.pawn != null and not z.dead:
		z.pawn.health.apply_impact(1000.0, &"")
	# --- arrows: RMB on the stone, then walk across the string
	wr.use_device(s)
	await w._frames(10)
	var id2 := WiringDungeon.room_of_stone(wr, s)
	g.check("arrows: RMB on the stone lays an arrow wall in its place (room %d)" % id2,
			id2 > 0 and wr.rooms[id2].kind == "arrow_wall" and wr.rooms.size() == 1)
	if id2 == 0:
		return
	var r2: Dictionary = wr.rooms[id2]
	var shooters := []
	for e: Dictionary in r2.stock:
		if str(e.item) == "dispenser" and wr.devices.has(e.at):
			shooters.append(e.at)
	var start := WiringDungeon.at(r2, 3, 0, 1)
	w.set_on_foot(true, Vector3((start.x + 0.5) * stud, y * plate + 0.05, (start.z + 0.5) * stud))
	await w._frames(20)
	var across := WiringDungeon.at(r2, 3, 0, 6)
	w.set_on_foot(false)
	w.set_on_foot(true, Vector3((across.x + 0.5) * stud, y * plate + 0.05, (across.z + 0.5) * stud))
	var fired := 0
	for i in 20:
		await w._frames(3)
		fired = 0
		for c: Vector3i in shooters:
			fired += int(wr.devices[c].get("fired", 0))
		if fired >= shooters.size():
			break
	g.check("arrows: the player crossing the string fires all %d shooters (%d shots)" % [shooters.size(), fired],
			shooters.size() == 4 and fired >= 4)
	w.set_on_foot(false)
	await g._picture(Vector3((across.x + 0.5) * stud, y * plate + 1.0, (across.z + 0.5) * stud), Vector3(-1.0, 1.4, -3.0),
			"wiring_dungeon_arrows.png")
	# --- rearm: away, back, again
	var before := WiringDungeon.rearmed
	w._fly_to(Vector3((across.x + 0.5) * stud, y * plate + 3.0, (across.z + 0.5) * stud - 40.0), Vector3(0, 0, 1))
	var t0 := Time.get_ticks_msec()
	for i in 200:
		await w._frames(30)
		if WiringDungeon.rearmed > before:
			break
	var full := 0
	for c: Vector3i in shooters:
		var sl = wr.devices[c].slots[0] if wr.devices.has(c) else null
		if sl != null and int(sl.count) == WiringDungeon.ARROWS:
			full += 1
	g.check("rearm: 40 m off, the room re-arms in about a minute (%.0f s), its shooters full (%d of 4)"
			% [(Time.get_ticks_msec() - t0) / 1000.0, full], WiringDungeon.rearmed > before and full == 4)
	var shots0 := 0
	for c: Vector3i in shooters:
		shots0 += int(wr.devices[c].get("fired", 0))
	w.set_on_foot(true, Vector3((start.x + 0.5) * stud, y * plate + 0.05, (start.z + 0.5) * stud))
	await w._frames(20)
	w.set_on_foot(false)
	w.set_on_foot(true, Vector3((across.x + 0.5) * stud, y * plate + 0.05, (across.z + 0.5) * stud))
	var shots1 := shots0
	for i in 20:
		await w._frames(3)
		shots1 = 0
		for c: Vector3i in shooters:
			shots1 += int(wr.devices[c].get("fired", 0))
		if shots1 >= shots0 + 4:
			break
	g.check("rearm: back across the string, all four fire again (%d more shots)" % (shots1 - shots0), shots1 - shots0 >= 4)
	w.set_on_foot(false)
	await _floor_kits(wr, s, y, stud, plate)


## Stage 8 D3, the floor kits, each laid by RMB on the same trap stone:
##   bridge   the crumbling bridge laid with nothing missed; the player
##            standing on its walkway: the tile gives way and the player ends
##            up in the pit under it.
##   third    the third step: the player crosses its string three times; the
##            trapdoor opens on the third only.
##   slide    the slide: the player standing on its ice has the ice's grip.
func _floor_kits(wr: MineWiring, s: Vector3i, y: int, stud: float, plate: float) -> void:
	var feet := func(r: Dictionary, i: int, dy: int, k: int) -> Vector3:
		var c := WiringDungeon.at(r, i, dy, k)
		return Vector3((c.x + 0.5) * stud, c.y * plate + 0.05, (c.z + 0.5) * stud)
	# --- bridge
	WiringDungeon.misses.clear()
	wr.use_device(s)
	await w._frames(10)
	var id := WiringDungeon.room_of_stone(wr, s)
	g.check("bridge: RMB lays a crumbling bridge, nothing missed (%s)" % [WiringDungeon.misses],
			id > 0 and wr.rooms[id].kind == "crumbling_bridge" and WiringDungeon.misses.is_empty())
	if id == 0:
		return
	var r: Dictionary = wr.rooms[id]
	var tile := WiringDungeon.at(r, 2, 0, 7)
	w.set_on_foot(true, feet.call(r, 2, 1, 7))
	await w._frames(2)
	var f0: Vector3 = w.player_feet_local()
	var cracked := false
	var fell := false
	var low := INF
	for i in 80:
		await w._frames(3)
		var f: Vector3 = w.player_feet_local()
		low = minf(low, f.y)
		cracked = cracked or (wr.devices.has(tile) and bool(wr.devices[tile].get("cracked", false)))
		if not wr.devices.has(tile) and f.y < (y - 3) * plate:
			fell = true
			break
	var want: Vector3 = feet.call(r, 2, 1, 7)
	g.check("bridge: the player on the walkway -- the tile gives way and the player drops into the pit (lowest %.2f m under the floor, now %.2f; placed at %s for %s, cracked %s, tile there %s)"
			% [y * plate - low, y * plate - w.player_feet_local().y, f0, want, cracked, wr.devices.has(tile)], fell)
	await g._picture(feet.call(r, 2, 0, 9) + Vector3(0, 0.5, 0), Vector3(-1.5, 2.0, -3.5), "wiring_dungeon_bridge.png")
	w.set_on_foot(false)
	# --- third step
	WiringDungeon.misses.clear()
	wr.use_device(s)
	await w._frames(10)
	id = WiringDungeon.room_of_stone(wr, s)
	g.check("third: RMB lays the third step, nothing missed (%s)" % [WiringDungeon.misses],
			id > 0 and wr.rooms[id].kind == "third_step" and WiringDungeon.misses.is_empty())
	if id == 0:
		return
	r = wr.rooms[id]
	var door := WiringDungeon.at(r, 2, 0, 8)
	var opened := []
	for n in 3:
		var was := false
		w.set_on_foot(false)
		w.set_on_foot(true, feet.call(r, 2, 0, 1))
		await w._frames(10)
		w.set_on_foot(false)
		w.set_on_foot(true, feet.call(r, 2, 0, 4))
		for i in 30:
			await w._frames(2)
			was = was or (wr.devices.has(door) and bool(wr.devices[door].on))
		w.set_on_foot(false)
		w._fly_to(feet.call(r, 2, 0, 1) + Vector3(0, 1.5, 0), Vector3(0, 0, 1))
		for i in 20:
			await w._frames(3)
			was = was or (wr.devices.has(door) and bool(wr.devices[door].on))
		opened.append(was)
	g.check("third: crossed three times, the trapdoor opens on the third only (%s)" % [opened], opened == [false, false, true])
	# --- slide
	WiringDungeon.misses.clear()
	wr.use_device(s)
	await w._frames(10)
	id = WiringDungeon.room_of_stone(wr, s)
	g.check("slide: RMB lays the slide, nothing missed (%s)" % [WiringDungeon.misses],
			id > 0 and wr.rooms[id].kind == "slide" and WiringDungeon.misses.is_empty())
	if id == 0:
		return
	r = wr.rooms[id]
	w.set_on_foot(true, feet.call(r, 2, 1, 9))
	var grip := 1.0
	for i in 30:
		await w._frames(2)
		if w.pawn != null:
			grip = minf(grip, w.pawn.floor_grip)
	g.check("slide: the player on its ice slides (grip %.2f, feet %s for %s, under them %s)" % [grip, w.player_feet_local(),
			feet.call(r, 2, 1, 9), WiringFloor.ground_of(wr, w.player_feet_local())], is_equal_approx(grip, WiringFloor.ICE_GRIP))
	await g._picture(feet.call(r, 2, 0, 12) + Vector3(0, 0.5, 0), Vector3(-1.5, 2.0, -3.5), "wiring_dungeon_slide.png")
	w.set_on_foot(false)
