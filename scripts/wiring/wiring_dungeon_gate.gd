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
##   heavy     (D4) the collapsing bridge, the crusher hall, the temple run,
##             the cave-in: see _heavy_kits.
##   sight     (D5) the laser hall, smoke and spikes, the guard post: see
##             _sight_kits.
##   dungeon   (D6) shift + RMB: a whole dungeon and its vault: see
##             _dungeon_chain.
##   tracks    (D7) the last ride, the wrong turn, the mine track, each laid
##             by RMB on the trap stone: see _track_kits.
##   world     (D8) a dungeon the world places (DungeonWorld) in the real
##             ground near the player: see _world_dungeon.
##   picture   user://dev/wiring_dungeon_spikes.png, wiring_dungeon_arrows.png,
##             wiring_dungeon_bridge.png, wiring_dungeon_slide.png,
##             wiring_dungeon_collapse.png, wiring_dungeon_crusher.png,
##             wiring_dungeon_temple.png, wiring_dungeon_cavein.png,
##             wiring_dungeon_laser.png, wiring_dungeon_smoke.png,
##             wiring_dungeon_guard.png, wiring_dungeon_vault.png,
##             wiring_dungeon_chest.png, wiring_dungeon_mouth.png,
##             wiring_dungeon_stair.png, wiring_dungeon_lastride.png,
##             wiring_dungeon_fork.png, wiring_dungeon_track.png.

var g = null
var w: Node = null


## The player is shot, crushed and dropped all through this gate, and nothing
## here measures what it takes: no harm lands. Dead, it was back at the spawn
## some seconds later, in the middle of a later check, far from the rooms
## (their ground not loaded). Each frame: another pawn may be put in.
func _keep_alive() -> void:
	if w != null and w.pawn != null and w.pawn.health != null:
		w.pawn.health.invulnerable = true


func run(gate) -> void:
	g = gate
	w = gate.w
	w.get_tree().physics_frame.connect(_keep_alive)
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
	# `-- --gate=wiring --dungeon --tracks`: the track kits alone (D7).
	if OS.get_cmdline_user_args().has("--tracks"):
		wr.devices[s].setting = WiringDungeon.KINDS.find("guard_post")
		await _track_kits(wr, s, stud, plate)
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
	# Nothing of the two rooms' roofs came down: rubble under a string lifts who
	# crosses it over it (46.12).
	await w._frames(60)
	var rubble := _pieces_in(r2, -1, WiringDungeon.WIDE, 0, WiringDungeon.TALL + WiringDungeon.ROOF, -1, 20)
	g.check("arrows: no brick of a roof fell into the rooms (%d pieces)" % rubble, rubble == 0)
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
	await _heavy_kits(wr, s, y, stud, plate)
	await _sight_kits(wr, s, y, stud, plate)
	await _dungeon_chain(wr, s, y, stud, plate)
	await _track_kits(wr, s, stud, plate)
	await _world_dungeon(wr, s, stud, plate)


## Stage 8 D3, the floor kits, each laid by RMB on the same trap stone:
##   bridge   the crumbling bridge laid with nothing missed; the player
##            standing on its walkway: the tile gives way and the player ends
##            up in the pit under it.
##   third    the third step: the player crosses its string three times; the
##            trapdoor opens on the third only.
##   slide    the slide: the player standing on its ice has the ice's grip.
func _floor_kits(wr: MineWiring, s: Vector3i, y: int, stud: float, plate: float) -> void:
	@warning_ignore("confusable_local_declaration")
	var feet := func(r: Dictionary, i: int, dy: int, k: int) -> Vector3:
		var c := WiringDungeon.at(r, i, dy, k)
		return Vector3((c.x + 0.5) * stud, c.y * plate + 0.05, (c.z + 0.5) * stud)
	# --- bridge
	await _fresh_ground(wr, s)
	WiringDungeon.misses.clear()
	wr.use_device(s)
	await w._frames(10)
	await _settle()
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
	g.check("bridge: the player on the walkway -- the tile gives way and the player drops into the pit (lowest %.2f m under the floor, now %.2f; placed at %s for %s, cracked %s, tile there %s; %s)"
			% [y * plate - low, y * plate - w.player_feet_local().y, f0, want, cracked, wr.devices.has(tile), _under(want)], fell)
	await g._picture(feet.call(r, 2, 0, 9) + Vector3(0, 0.5, 0), Vector3(-1.5, 2.0, -3.5), "wiring_dungeon_bridge.png")
	w.set_on_foot(false)
	# --- third step
	await _fresh_ground(wr, s)
	WiringDungeon.misses.clear()
	wr.use_device(s)
	await w._frames(10)
	await _settle()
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
	await _fresh_ground(wr, s)
	WiringDungeon.misses.clear()
	wr.use_device(s)
	await w._frames(10)
	await _settle()
	id = WiringDungeon.room_of_stone(wr, s)
	g.check("slide: RMB lays the slide, nothing missed (%s)" % [WiringDungeon.misses],
			id > 0 and wr.rooms[id].kind == "slide" and WiringDungeon.misses.is_empty())
	if id == 0:
		return
	r = wr.rooms[id]
	await w._frames(20)     # the tiles' bodies in before the player stands on them
	# Placed again until the feet are on the ice (a player just set down
	# settles for a second or two, and once was found off the tile).
	var on_ice: Vector3 = feet.call(r, 2, 1, 9)
	# Rubble thrown when the room was laid lies about for its 7 s: the player
	# set down on a piece of it stood on that, not on the ice.
	var rubble := 0
	for i in 300:
		rubble = _rubble_near(on_ice)
		if rubble == 0:
			break
		await w._frames(2)
	var grip := 1.0
	for attempt in 3:
		w.set_on_foot(true, on_ice)
		await w._frames(30)
		if absf(w.player_feet_local().y - on_ice.y) < 0.3:
			break
		w.set_on_foot(false)
	for i in 60:
		await w._frames(2)
		if w.pawn != null:
			grip = minf(grip, w.pawn.floor_grip)
	g.check("slide: the player on its ice slides (grip %.2f, feet %s for %s, under them %s; %s; rubble near %d)" % [grip, w.player_feet_local(),
			feet.call(r, 2, 1, 9), WiringFloor.ground_of(wr, w.player_feet_local()), _under(on_ice), rubble], is_equal_approx(grip, WiringFloor.ICE_GRIP))
	await g._picture(feet.call(r, 2, 0, 12) + Vector3(0, 0.5, 0), Vector3(-1.5, 2.0, -3.5), "wiring_dungeon_slide.png")
	w.set_on_foot(false)


## The next kind by RMB on the trap stone: its room, checked laid with
## nothing missed.
func _next_kind(wr: MineWiring, s: Vector3i, kind: String, what: String) -> Dictionary:
	await _fresh_ground(wr, s)
	WiringDungeon.misses.clear()
	wr.use_device(s)
	await w._frames(10)
	await _settle()
	var id := WiringDungeon.room_of_stone(wr, s)
	var ok: bool = id > 0 and wr.rooms[id].kind == kind and WiringDungeon.misses.is_empty()
	g.check("%s: RMB lays %s, nothing missed (%s)" % [kind.split("_")[0], what, WiringDungeon.misses], ok)
	return wr.rooms[id] if ok else {}


## Every kind is laid in the same place, and what one left behind spoiled
## the next (an older pit under the floor let it fall, a hook with it; the
## player stood on a fallen piece): before the next, solid ground under the
## room as it was, open air over its roof, no pieces lying about.
func _fresh_ground(wr: MineWiring, s: Vector3i) -> void:
	var id := WiringDungeon.room_of_stone(wr, s)
	if id == 0:
		return
	var r: Dictionary = wr.rooms[id]
	# The player out of it, flying, a few metres before the way in: standing
	# in the next room as it is laid, they would set off its floor.
	var away := WiringDungeon.at(r, 2, 4 * WiringDungeon.TALL, -10)
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	w.set_on_foot(false)
	w._fly_to(Vector3((away.x + 0.5) * stud, away.y * plate, (away.z + 0.5) * stud), Vector3(0, 0, 1))
	# Its release bricks first: taken later, they would clear their cells in
	# the ground laid here.
	for e: Dictionary in r.stock:
		if str(e.item) == "release_brick" and wr.devices.has(e.at):
			wr.remove_device(e.at, false)
	WiringTraps.flush(wr)
	var t := WiringDungeon.TALL + WiringDungeon.COURSE
	# As far along as the longest kind (the mine track, 30).
	var under: Array = WiringDungeon.box(r, -5, WiringDungeon.WIDE + 4, -6 * WiringDungeon.COURSE, -WiringDungeon.COURSE - 1, -2, 34)
	var over: Array = WiringDungeon.box(r, -5, WiringDungeon.WIDE + 4, t, t + 16 * WiringDungeon.COURSE, -2, 34)
	w.terrain_edited(BrickTerrain.fill_box(under[0], under[1], BrickTerrain.MAT_STONE, false))
	w.terrain_edited(BrickTerrain.fill_box(over[0], over[1], 0, false))
	await w._frames(30)
	if w.collapse != null:
		w.collapse.reset()
	await w._frames(2)


## A room just laid: what its edits left loose has fallen (the collapse
## idle, at most 3 s), and its pieces are gone -- a check starts on the room
## alone.
func _settle() -> void:
	for i in 90:
		if w.collapse == null or not w.collapse.busy():
			break
		await w._frames(2)
	if w.collapse != null:
		w.collapse.reset()
	await w._frames(4)


## A room's release bricks: how many times each let go, which are let go now,
## which cells are solid (for a check's message).
func _releases(wr: MineWiring, r: Dictionary) -> String:
	var out := []
	for e: Dictionary in r.stock:
		if str(e.item) == "release_brick":
			var d: Dictionary = wr.devices.get(e.at, {})
			out.append("%d%s%s" % [int(d.get("released", 0)), "L" if bool(d.get("on", false)) else "",
					"#" if _solid(e.at) else "_"])
	return " ".join(out)


## Which courses of a stud column are solid, bottom up (a check's message).
func _column(r: Dictionary, i: int, k: int, y0: int, y1: int) -> String:
	var s := ""
	for c in range(floori(y0 / 3.0), floori(y1 / 3.0) + 1):
		s += "#" if _solid(WiringDungeon.at(r, i, c * 3, k)) else "."
	return s


## What stands under the player (a check's message): the ray down's
## collider and the mobs within 4 m of `at`.
func _under(at: Vector3) -> String:
	var from: Vector3 = w.to_global(w.player_feet_local() + Vector3(0, 0.3, 0))
	var q := PhysicsRayQueryParameters3D.create(from, from + Vector3(0, -3.0, 0))
	if w.pawn != null and w.pawn.body != null:
		q.exclude = [w.pawn.body.get_rid()]
	var hit: Dictionary = w.get_world_3d().direct_space_state.intersect_ray(q)
	var near := []
	if w.mobs != null:
		for m in w.mobs.mobs:
			if m != null and is_instance_valid(m) and m.has_method("feet") and (m.feet() as Vector3).distance_to(at) < 4.0:
				near.append("%s %s%s" % [m.get_class(), m.feet(), " dead" if "dead" in m and m.dead else ""])
	return "ray hits %s at %s, mobs near %s" % [hit.get("collider"), w.to_local(hit.get("position", Vector3.ZERO)) if not hit.is_empty() else null, near]


## Pieces of rubble (TerrainDebris) within 3 m of `at`.
func _rubble_near(at: Vector3) -> int:
	var n := 0
	if w.debris != null:
		for b: RigidBody3D in w.debris.bodies:
			if is_instance_valid(b) and w.to_local(b.global_position).distance_to(at) < 3.0:
				n += 1
	return n


## Collapse pieces whose middle is in a room's box `i0..i1, y0..y1, k0..k1`.
func _pieces_in(r: Dictionary, i0: int, i1: int, y0: int, y1: int, k0: int, k1: int) -> int:
	if w.collapse == null:
		return 0
	var bx: Array = WiringDungeon.box(r, i0, i1, y0, y1, k0, k1)
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var aabb := AABB(Vector3(bx[0].x * stud, bx[0].y * plate, bx[0].z * stud),
			Vector3((bx[1].x - bx[0].x + 1) * stud, (bx[1].y - bx[0].y + 1) * plate, (bx[1].z - bx[0].z + 1) * stud))
	var n := 0
	for p in w.collapse.pieces.pieces:
		if p.body != null and is_instance_valid(p.body) and aabb.has_point(w.to_local(p.body.global_position)):
			n += 1
	return n


func _solid(c: Vector3i) -> bool:
	return BrickTerrain.solid_at(c.x, c.y, c.z) != 0


## Stage 8 D4, the heavy kits, each by RMB on the same trap stone (the real
## collapse and the real physics):
##   collapse  the collapsing bridge: the player crosses the tiles and stands
##             on the deck -- the release bricks let go, the deck falls, the
##             player with it into the pit.
##   crusher   the crusher hall: a zombie held on the first slab's tiles --
##             the slab comes down on it (its health drops); once it is gone
##             the slab goes up again.
##   temple    the temple run: the idol taken -- the boulder is let go and
##             rolls down the steps toward the way in.
##   cavein    the cave-in: the player crosses the string -- the block comes
##             down out of the roof and lies in the corridor by the way in.
func _heavy_kits(wr: MineWiring, s: Vector3i, y: int, stud: float, plate: float) -> void:
	@warning_ignore("confusable_local_declaration")
	var feet := func(r: Dictionary, i: int, dy: int, k: int) -> Vector3:
		var c := WiringDungeon.at(r, i, dy, k)
		return Vector3((c.x + 0.5) * stud, c.y * plate + 0.05, (c.z + 0.5) * stud)
	# --- collapsing bridge
	var r: Dictionary = await _next_kind(wr, s, "collapsing_bridge", "a collapsing bridge")
	if r.is_empty():
		return
	await w._frames(20)
	var deck := WiringDungeon.at(r, 2, -2, 8)
	var deck_was := _solid(deck)
	# On the tiles for a wiring tick or two (10 a second), then onto the deck.
	w.set_on_foot(true, feet.call(r, 3, 1, 1))
	await w._frames(14)
	w.set_on_foot(false)
	w.set_on_foot(true, feet.call(r, 2, 0, 7))
	var fell := false
	var low := INF
	var tile_hit := 0
	for e: Dictionary in r.stock:
		if str(e.item) == "pressure_tile" and wr.devices.has(e.at):
			tile_hit = maxi(tile_hit, int(wr.devices[e.at].get("out", 0)))
	var rel_mid := _releases(wr, r)
	var mid_c := WiringDungeon.at(r, 2, -2, 8)
	var end_c := WiringDungeon.at(r, 2, -2, 4)
	var rect_mid := BrickTerrain.placed_rect(mid_c.x, floori(mid_c.y / 3.0), mid_c.z)
	var rect_end := BrickTerrain.placed_rect(end_c.x, floori(end_c.y / 3.0), end_c.z)
	var surveys0: int = w.collapse.surveys if w.collapse != null else -1
	if w.collapse != null:
		w.collapse.survey_log = []
	var let0: int = w.collapse.groups_let_go if w.collapse != null else 0
	var probe := ""
	for i in 80:
		await w._frames(3)
		if probe == "" and _releases(wr, r).contains("L_"):
			# The moment they let go: the survey asked here, and what keeps a group.
			var rl := WiringDungeon.at(r, 2, -6, 4)
			var rh := WiringDungeon.at(r, 3, -4, int(r.long) - 5)
			var sv: Dictionary = TerrainCollapse.survey(Vector3i(mini(rl.x, rh.x), rl.y, mini(rl.z, rh.z)),
					Vector3i(maxi(rl.x, rh.x), rh.y, maxi(rl.z, rh.z)), BrickStrength.tension() * 4.0, BrickPalette.MASS_PER_CELL, 4.0)
			var gs := []
			for gg: PackedInt32Array in sv.get("groups", []):
				var runs := PackedInt32Array()
				for j in range(0, gg.size(), 6):
					for dz in gg[j + 4]:
						for dx in gg[j + 3]:
							runs.append_array([gg[j] + dx, gg[j + 2] + dz, gg[j + 1], gg[j + 1] + 2])
				@warning_ignore("incompatible_ternary", "integer_division")
				gs.append("%d bricks at %s held %s sealed %s" % [gg.size() / 6, Vector3i(gg[0], gg[1], gg[2]) if gg.size() > 2 else null,
						wr.holds(gg), PuzzleSites.runs_sealed(runs)])
			probe = "now %s: solved %s, %d groups %s" % [_releases(wr, r), sv.get("solved"), gs.size(), gs]
		var f: Vector3 = w.player_feet_local()
		low = minf(low, f.y)
		if not _solid(deck) and f.y < (y - 6) * plate:
			fell = true
			break
	var slog: Variant = w.collapse.survey_log if w.collapse != null else null
	if w.collapse != null:
		w.collapse.survey_log = null
	g.check("collapse: across the tiles onto the deck -- it lets go and falls, the player with it (deck there %s, now %s; lowest %.2f m under the floor; tiles %d; release bricks then %s, now %s; placed mid %s end %s; surveys %d -> %d %s; let go %d; asked %s)"
			% [deck_was, _solid(deck), y * plate - low, tile_hit, rel_mid, _releases(wr, r), rect_mid, rect_end,
			surveys0, w.collapse.surveys if w.collapse != null else -1, slog,
			(w.collapse.groups_let_go if w.collapse != null else 0) - let0, probe], deck_was and fell)
	await g._picture(feet.call(r, 2, 0, 3) + Vector3(0, 1.2, 0), Vector3(-1.0, 1.8, -3.0), "wiring_dungeon_collapse.png")
	w.set_on_foot(false)
	# --- crusher hall
	r = await _next_kind(wr, s, "crusher_hall", "a crusher hall")
	if r.is_empty():
		return
	var up1 := WiringDungeon.at(r, 2, WiringDungeon.TALL - 3, 4)
	var dn1 := WiringDungeon.at(r, 2, 3, 4)
	var hung := _solid(up1) and not _solid(dn1)
	var tile := WiringDungeon.at(r, 2, 0, 5)
	var on_tile := Vector3((tile.x + 0.5) * stud, (tile.y + 1) * plate + 0.02, (tile.z + 0.5) * stud)
	var z = w.mobs.spawn_zombie(on_tile) if w.mobs != null else null
	if z != null:
		z.held = true
	# Held zombies are no bodies to the wiring (MineWiring.creature_feet):
	# this one is counted here, as the medium gate does.
	var old_fn: Callable = wr.bodies_fn
	wr.bodies_fn = func() -> Array:
		var out: Array = old_fn.call()
		if z != null and is_instance_valid(z) and not z.dead:
			out.append(z.feet())
		return out
	w._fly_to(on_tile + Vector3(0, 1.4, -3.0 * stud), Vector3(0, 0, 1))
	var hp0: float = z.hp() if z != null else 0.0
	await w._frames(4)
	if z != null and z.pawn != null and z.feet().distance_to(on_tile) > 0.3:
		z.pawn.place(wr.to_global(on_tile))
	# The slab comes down a course a move; the moves take their time.
	var wc := WiringDungeon.at(r, -1, WiringDungeon.TALL, 3)
	var down := false
	for i in 120:
		await w._frames(3)
		# Held on its tile (a held zombie still drifts a little).
		if z != null and is_instance_valid(z) and not z.dead and z.pawn != null \
				and Vector2(z.feet().x - on_tile.x, z.feet().z - on_tile.z).length() > 0.12:
			z.pawn.place(wr.to_global(on_tile))
		if _solid(dn1) and int(wr.devices.get(wc, {}).get("raised", -1)) == 0:
			down = true
			break
	await w._frames(10)
	var hp1: float = z.hp() if z != null and is_instance_valid(z) else hp0
	var tc := WiringDungeon.at(r, 2, 0, 5)
	g.check("crusher: a zombie stopped on the first slab's tiles -- the slab comes down on it (hung up %s, down %s, hp %.0f -> %.0f; tile %s, winch raised %s stall '%s'; slab columns i0 %s i2 %s i5 %s; zombie feet %s for %s)"
			% [hung, down, hp0, hp1, wr.devices.get(tc, {}).get("out"), wr.devices.get(wc, {}).get("raised"),
			wr.devices.get(wc, {}).get("stall", ""), _column(r, 0, 4, 0, 23), _column(r, 2, 4, 0, 23), _column(r, 5, 4, 0, 23), z.feet() if z != null and is_instance_valid(z) else null, on_tile],
			hung and down and z != null and hp1 < hp0)
	await g._picture(on_tile + Vector3(0, 0.6, 0), Vector3(-1.2, 1.0, -3.2), "wiring_dungeon_crusher.png")
	if z != null and is_instance_valid(z) and z.pawn != null and not z.dead:
		z.pawn.health.apply_impact(1000.0, &"")
	wr.bodies_fn = old_fn
	var back_up := false
	for i in 60:
		await w._frames(3)
		if _solid(up1) and not _solid(dn1):
			back_up = true
			break
	g.check("crusher: nobody on its tiles, the slab goes up again", back_up)
	# --- temple run
	r = await _next_kind(wr, s, "temple_run", "the temple run")
	if r.is_empty():
		return
	var top: int = WiringDungeon.RISE.temple_run
	var land := int(r.long) - 3
	var bc := WiringDungeon.at(r, 2, top, land + 1)
	var jug := WiringDungeon.at(r, 1, top, land - 2)
	await w._frames(10)
	var waits: bool = wr.devices.has(bc) and wr.devices.has(jug)
	var bstart: Vector3 = wr.device_box(bc).get_center() if wr.devices.has(bc) else Vector3.ZERO
	var rolled0 := wr.boulders_rolled
	w._fly_to(feet.call(r, 2, 0, 1) + Vector3(0, 1.4, 0), Vector3(0, 0, 1))
	wr.remove_device(jug, true)
	var ball: Node3D = null
	var moved := -1.0
	for i in 120:
		await w._frames(3)
		for ch in wr.get_children():
			if ch is WiringBoulder:
				ball = ch
		if ball != null:
			moved = maxf(moved, ball.position.distance_to(bstart))
			if moved > 3.5:
				break
	g.check("temple: the idol taken, the boulder is let go and rolls down toward the way in (waited %s, moved %.2f m)"
			% [waits, moved], waits and wr.boulders_rolled == rolled0 + 1 and moved > 3.5)
	await g._picture(feet.call(r, 2, 0, 3) + Vector3(0, 0.8, 0), Vector3(-1.0, 1.6, -3.0), "wiring_dungeon_temple.png")
	# A boulder still rolling would break the next room's bricks (it breaks
	# what it hits hard): gone before the next room is laid here.
	for ch in wr.get_children():
		if ch is WiringBoulder:
			ch.queue_free()
	await w._frames(2)
	# --- cave-in
	r = await _next_kind(wr, s, "cave_in", "a cave-in")
	if r.is_empty():
		return
	var block := WiringDungeon.at(r, 2, WiringDungeon.TALL + 1, 3)
	await w._frames(20)
	var held := _solid(block)
	# Across the string: standing in it for a wiring tick or two, then on.
	w.set_on_foot(true, feet.call(r, 2, 0, 10))
	await w._frames(14)
	w.set_on_foot(false)
	w.set_on_foot(true, feet.call(r, 2, 0, 12))
	var fallen := 0
	var trip_rel := _releases(wr, r)
	var hook_a := WiringDungeon.at(r, 0, 0, int(r.long) - 4)
	var hook_b := WiringDungeon.at(r, WiringDungeon.WIDE - 1, 0, int(r.long) - 4)
	var dly := WiringDungeon.at(r, -2, 0, 7)
	var outs := "hooks %s %s out %s %s, delay %s out %s" % [wr.devices.get(hook_a, {}).get("item"), wr.devices.get(hook_b, {}).get("item"),
			wr.devices.get(hook_a, {}).get("out"), wr.devices.get(hook_b, {}).get("out"),
			wr.devices.get(dly, {}).get("item"), wr.devices.get(dly, {}).get("out")]
	outs += "; b's cell solid %s, under it %s, pairs %s" % [_solid(hook_b), _solid(hook_b - Vector3i(0, 1, 0)), wr.pairs.size()]
	for i in 60:
		await w._frames(4)
		if not _solid(block):
			# The block comes down as pieces of the collapse, lying where they land.
			fallen = _pieces_in(r, 0, WiringDungeon.WIDE - 1, 0, WiringDungeon.TALL - 1, 0, 6)
			if fallen >= 1 and i > 30:
				break
	g.check("cavein: across the string, the block comes down out of the roof by the way in (held %s, now %s; %d pieces of it in the corridor; release bricks then %s, now %s; %s; player %s for %s)"
			% [held, _solid(block), fallen, trip_rel, _releases(wr, r), outs, w.player_feet_local(), feet.call(r, 2, 0, 10)], held and not _solid(block) and fallen >= 1)
	await g._picture(feet.call(r, 2, 0, 9) + Vector3(0, 1.0, 0), Vector3(0.0, 0.8, 3.0), "wiring_dungeon_cavein.png")
	w.set_on_foot(false)


## Shots by the shooters (or turrets) at `cells`.
func _shots(wr: MineWiring, cells: Array) -> int:
	var n := 0
	for c: Vector3i in cells:
		n += int(wr.devices.get(c, {}).get("fired", 0))
	return n


## Stage 8 D5, the sight kits, each by RMB on the same trap stone:
##   laser     the laser hall: every receiver lit (the chest beam round its
##             two mirrors); the player steps into the shin beam -- its
##             receiver goes dark, the four shooters fire, the alarm sounds.
##   smoke     smoke and spikes: the player on the tiles at the way in --
##             both vents smoke, the spikes come up after the delay, and the
##             turret, blind in the smoke, does not shoot; the smoke thins and
##             it shoots.
##   guard     the guard post: the player inside without crossing the tiles
##             -- the turret sleeps; across them it wakes and shoots.
func _sight_kits(wr: MineWiring, s: Vector3i, _y: int, stud: float, plate: float) -> void:
	@warning_ignore("confusable_local_declaration")
	var feet := func(r: Dictionary, i: int, dy: int, k: int) -> Vector3:
		var c := WiringDungeon.at(r, i, dy, k)
		return Vector3((c.x + 0.5) * stud, c.y * plate + 0.05, (c.z + 0.5) * stud)
	var co := WiringDungeon.COURSE
	# --- laser hall
	var r: Dictionary = await _next_kind(wr, s, "laser_hall", "a laser hall")
	if r.is_empty():
		return
	await w._frames(20)
	var rec := [WiringDungeon.at(r, -1, 0, 3), WiringDungeon.at(r, -1, 3 * co, 9), WiringDungeon.at(r, -1, 0, 12)]
	var shooters := []
	for k in [4, 7, 10, 13]:
		shooters.append(WiringDungeon.at(r, -2, 2 * co, k))
	var alarm := WiringDungeon.at(r, -3, 0, 14)
	var lit := []
	for c: Vector3i in rec:
		lit.append(int(wr.devices.get(c, {}).get("out", -1)))
	w.set_on_foot(true, feet.call(r, 2, 0, 3))
	var dark := false
	var sounded := false
	for i in 30:
		await w._frames(3)
		dark = dark or int(wr.devices.get(rec[0], {}).get("out", 15)) == 0
		sounded = sounded or bool(wr.devices.get(alarm, {}).get("on", false))
		if _shots(wr, shooters) >= 4 and sounded:
			break
	g.check("laser: every receiver lit; the player steps into the shin beam -- its receiver goes dark, the four shooters fire, the alarm sounds (lit %s, dark %s, %d shots, alarm %s)"
			% [lit, dark, _shots(wr, shooters), sounded], lit == [15, 15, 15] and dark and _shots(wr, shooters) >= 4 and sounded)
	w.set_on_foot(false)
	await g._picture(feet.call(r, 2, 0, 6) + Vector3(0, 1.0, 0), Vector3(-1.4, 1.4, -3.4), "wiring_dungeon_laser.png")
	# --- smoke and spikes
	r = await _next_kind(wr, s, "smoke_and_spikes", "smoke and spikes")
	if r.is_empty():
		return
	await w._frames(20)
	var tur := WiringDungeon.at(r, WiringDungeon.WIDE - 1, 2 * co, int(r.long) - 1)
	var vents := [WiringDungeon.at(r, -1, 2 * co, 3), WiringDungeon.at(r, -1, 2 * co, 9)]
	var strip := WiringDungeon.at(r, 2, 0, 8)
	var clouds := func() -> int:
		var n := 0
		for sm in wr.smokes:
			if vents.has(sm.src):
				n += 1
		return n
	w.set_on_foot(true, feet.call(r, 2, 1, 1))
	await w._frames(14)
	w.set_on_foot(false)
	w.set_on_foot(true, feet.call(r, 2, 0, 4))
	var f0 := _shots(wr, [tur])
	var most := 0
	var up := false
	for i in 40:
		await w._frames(3)
		most = maxi(most, clouds.call())
		up = up or bool(wr.devices.get(strip, {}).get("on", false))
	var blind := _shots(wr, [tur]) - f0
	g.check("smoke: on the tiles at the way in -- both vents smoke, the spikes come up after the delay, the turret shoots nothing through the smoke (%d clouds, spikes %s, %d shots)"
			% [most, up, blind], most == 2 and up and blind == 0)
	await g._picture(feet.call(r, 2, 0, 6) + Vector3(0, 0.8, 0), Vector3(-1.2, 1.2, -3.4), "wiring_dungeon_smoke.png")
	w.set_on_foot(true, feet.call(r, 2, 0, 4))
	var f1 := _shots(wr, [tur])
	var shot := false
	for i in 150:
		await w._frames(3)
		if clouds.call() == 0 and _shots(wr, [tur]) > f1:
			shot = true
			break
	g.check("smoke: the smoke thins -- the turret sees the player and shoots (%d clouds, %d shots)" % [clouds.call(), _shots(wr, [tur]) - f1], shot)
	w.set_on_foot(false)
	# --- guard post
	r = await _next_kind(wr, s, "guard_post", "a guard post")
	if r.is_empty():
		return
	await w._frames(20)
	var gt := WiringDungeon.at(r, 2, 3 * co, 6)
	w.set_on_foot(true, feet.call(r, 4, 0, 3))
	await w._frames(60)
	var asleep: bool = _shots(wr, [gt]) == 0 and int(wr.devices.get(gt, {}).get("prev", 1)) == 0
	w.set_on_foot(false)
	w.set_on_foot(true, feet.call(r, 4, 1, 1))
	await w._frames(14)
	w.set_on_foot(false)
	w.set_on_foot(true, feet.call(r, 4, 0, 3))
	var woke := false
	for i in 40:
		await w._frames(3)
		if _shots(wr, [gt]) > 0:
			woke = true
			break
	g.check("guard: inside without crossing the tiles the turret sleeps; across them it wakes and shoots (asleep %s, %d shots)"
			% [asleep, _shots(wr, [gt])], asleep and woke)
	await g._picture(feet.call(r, 2, 0, 6) + Vector3(0, 1.0, 0), Vector3(-1.4, 1.4, -3.4), "wiring_dungeon_guard.png")
	w.set_on_foot(false)


## Stage 8 D6, the dungeon chain and the vault, from the same trap stone:
##   chain    shift + RMB lays a whole dungeon in front of the stone (its
##            room taken first): not all in the frame it was asked for, then
##            a piece a tick until every piece is laid, nothing missed; each
##            room's way out is open air on the next one's way in, over its
##            floor, in the real ground.
##   vault    the vault holds the puzzle site, its door shut and the locked
##            chest locked; the chamber's wall is sealed; the player standing
##            in the vault's aisle stays there (a floor under them).
##   solved   the vault's puzzle (made a combination lock for the gate) solved
##            by RMB on its dials: the door opens, the chest unlocks.
##   picture  user://dev/wiring_dungeon_vault.png (the vault from its way in:
##            the puzzle, the vault wall and its door), wiring_dungeon_chest.png
##            (through the open door: the chest).
func _dungeon_chain(wr: MineWiring, s: Vector3i, y: int, stud: float, plate: float) -> void:
	@warning_ignore("confusable_local_declaration")
	var feet := func(r: Dictionary, i: int, dy: int, k: int) -> Vector3:
		var c := WiringDungeon.at(r, i, dy, k)
		return Vector3((c.x + 0.5) * stud, c.y * plate + 0.05, (c.z + 0.5) * stud)
	await _fresh_ground(wr, s)
	# A long plateau for it: stone under, air over, as far as a dungeon goes
	# (an entry, five rooms of up to 20 studs, the vault).
	var span := 8 + 5 * 21 + 34
	var lo := Vector3i(s.x - 24, y - 15 - WiringDungeon.COURSE, s.z - 4)
	var hi := Vector3i(s.x + 26, y - 1, s.z + span)
	w.terrain_edited(BrickTerrain.fill_box(lo, hi, BrickTerrain.MAT_STONE, false))
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(lo.x, y, lo.z), Vector3i(hi.x, y + 60, hi.z), 0, false))
	await w._frames(30)
	if w.collapse != null:
		w.collapse.reset()
	WiringDungeon.misses.clear()
	var laid0 := WiringDungeon.pieces_laid
	wr.use_device(s, "use2")
	var gid := WiringDungeon.dungeon_of_stone(wr, s)
	var at_once := wr.rooms.size()
	if gid == 0:
		g.check("chain: shift + RMB on the trap stone plans a dungeon", false)
		return
	var gd: Dictionary = wr.dungeons[gid]
	# The gate's vault is a combination lock: it is solved by RMB, the way
	# the player does.
	gd.puzzle = "combination"
	var n: int = (gd.pieces as Array).size()
	for i in 120:
		await w._frames(2)
		if not WiringDungeon.laying(wr):
			break
	await _settle()
	g.check("chain: shift + RMB lays a dungeon of %d pieces (%s), none in the frame it was asked for, a piece a tick, nothing missed (%s)"
			% [n, (gd.pieces as Array).map(func(p): return p[0]), WiringDungeon.misses],
			at_once == 0 and WiringDungeon.pieces_laid - laid0 == n and wr.rooms.size() == n and WiringDungeon.misses.is_empty())
	var why := ""
	for j in range(0, n - 1):
		var r: Dictionary = wr.rooms[gd.rooms[j]]
		var nx: Dictionary = wr.rooms[gd.rooms[j + 1]]
		var up := int(WiringDungeon.RISE.get(str(r.kind), 0))
		@warning_ignore("integer_division")
		var out := WiringDungeon.at(r, WiringDungeon.WIDE / 2 - 1, up + 1, int(r.long))
		@warning_ignore("integer_division")
		var step := WiringDungeon.at(nx, int(nx.wide) / 2 - 1, -1, 0)
		if _solid(out) or not _solid(step):
			why += " %s->%s (door %s, floor %s)" % [r.kind, nx.kind, _solid(out), _solid(step)]
	g.check("chain: each room's way out opens on the next one's way in, over its floor%s" % why, why == "")
	# --- the vault
	var v: Dictionary = wr.rooms[gd.rooms[n - 1]]
	var vd: Dictionary = v.get("vault", {})
	var sid := int(vd.get("site", 0))
	@warning_ignore("integer_division")
	var vb := int(v.wide) / 2 - 1
	var door := WiringDungeon.at(v, vb, 0, WiringDungeon.VAULT_WALL)
	var key := str(vd.get("chest", ""))
	var wallc := WiringDungeon.at(v, 3, 3, WiringDungeon.VAULT_WALL)
	# The dungeon was laid far from the eye: its floor's collider goes in as
	# its tile is built, and a player put there before it falls through.
	var spot := feet.call(v, vb - 4, 0, 0) as Vector3
	w._fly_to(spot + Vector3(0, 0.5, 0), Vector3(0, 0, 1))
	var t_floor := Time.get_ticks_msec()
	var on := {}
	while on.is_empty() and Time.get_ticks_msec() - t_floor < 10000:
		await w.get_tree().physics_frame
		on = w.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(
				w.to_global(spot + Vector3(0, 0.3, 0)), w.to_global(spot - Vector3(0, 0.3, 0)), Layers.WORLD))
	print("[wiring-gate] vault: its floor's collider there after %d ms" % (Time.get_ticks_msec() - t_floor))
	w.set_on_foot(true, spot)
	await w._frames(60)
	var f: Vector3 = w.player_feet_local() if w.has_method("player_feet_local") else Vector3.INF
	var stand := feet.call(v, vb - 4, 0, 0) as Vector3
	g.check("vault: its puzzle site (%s), the door shut, the chest locked, the chamber sealed; the player stands in its aisle (%.2f m off)"
			% [wr.sites.get(sid, {}).get("kind", "-"), f.distance_to(stand)],
			wr.sites.has(sid) and str(wr.sites[sid].kind) == "combination" and wr.devices.has(door) and not wr.is_open(door)
			and w.chests.chests.has(key) and w.chests.locked(key) and PuzzleSites.cell_sealed(wallc) and f.distance_to(stand) < 0.5)
	w.set_on_foot(false)
	await g._picture(feet.call(v, vb, 0, 14) + Vector3(0, 0.5, 0), (feet.call(v, vb, 0, 1) - feet.call(v, vb, 0, 14)) + Vector3(0, 1.3, 0),
			"wiring_dungeon_vault.png")
	# --- solved by the dials
	var s0: Dictionary = wr.sites.get(sid, {})
	var code: Array = s0.get("data", {}).get("code", [])
	var i := 0
	for c in s0.get("devs", []):
		if not wr.devices.has(c) or wr.devices[c].item != &"dial" or i >= code.size():
			continue
		for t in 10:
			if int(wr.devices[c].setting) == int(code[i]):
				break
			wr.use_device(c, "use")
		i += 1
	var opened := false
	for t in 40:
		await w._frames(3)
		if wr.is_open(door) and not w.chests.locked(key):
			opened = true
			break
	g.check("solved: the dials set to the code -- the vault door opens and the chest unlocks (door %s, chest locked %s)"
			% [wr.is_open(door), w.chests.locked(key)], opened)
	var chest_at := feet.call(v, vb, 0, WiringDungeon.VAULT_WALL + 3) as Vector3
	await g._picture(chest_at + Vector3(0, 0.3, 0), (feet.call(v, vb, 0, WiringDungeon.VAULT_WALL - 4) - chest_at) + Vector3(0, 1.2, 0),
			"wiring_dungeon_chest.png")


## Stage 8 D8, a dungeon placed as the world places one (DungeonWorld), in
## the real generated ground some way off:
##   placed   a spot is found (DungeonWorld.place) within a few tries;
##            begun, the mouth is there at once and the chain is laid a piece
##            a tick, nothing missed.
##   cover    every room's roof is under the generated ground with COVER
##            plates to spare.
##   stair    each step's air is clear over a solid tread and under a solid
##            roof, from the hut's landing down to the entry's door. A roof
##            open with air over it too is a cave running over the stair
##            (it took the roof with its ceiling): reported, not a fault.
##   holds    some seconds on (the terrain's collapse has had its look), the
##            hut's roof and the stair's treads are still there.
##   walk     the player set on foot on the landing stands there (not in a
##            wall, not fallen); set on the stair's middle step, the same.
##   picture  wiring_dungeon_mouth.png (the hut from outside, its doorway),
##            wiring_dungeon_stair.png (down the stair from the landing).
func _world_dungeon(wr: MineWiring, s: Vector3i, stud: float, plate: float) -> void:
	var sea := floori(float(w.settings.gen.get("sea_m", 20.0)) / BrickWorld.get_plate_metres())
	var p := {}
	var tries := 0
	for t in 16:
		tries += 1
		var spot := Vector2i(s.x - 220 - 40 * (t % 4), s.z + 40 * (t >> 2))
		p = DungeonWorld.place({"x": spot.x, "z": spot.y, "f": 2, "seed": 7 + t}, sea)
		if not p.is_empty():
			break
	g.check("world: a spot for a dungeon in the real ground (%d tries: facing %d, %d courses of stair)"
			% [tries, int(p.get("f", -1)), int(p.get("depth", -1))], not p.is_empty())
	if p.is_empty():
		return
	var o := DungeonWorld.origin_of(p)
	var r := {"origin": o, "facing": int(p.f)}
	var depth := int(p.depth)
	var top := depth * WiringDungeon.COURSE
	var k1 := -2 - 2 * depth
	var at_pos := func(i: int, dy: int, k: int) -> Vector3:
		var c := WiringDungeon.at(r, i, dy, k)
		return Vector3((c.x + 0.5) * stud, c.y * plate + 0.05, (c.z + 0.5) * stud)
	# The ground's streaming there before anything is laid.
	w._fly_to(at_pos.call(2, top + 30, k1) + Vector3(0, 4, 0), Vector3(0, 0, 1))
	await w._frames(90)
	WiringDungeon.misses.clear()
	var rooms0 := wr.rooms.size()
	var gid := DungeonWorld.begin(wr, p)
	var mouth_now := not _solid(WiringDungeon.at(r, 2, top + 2, k1 - 2)) and _solid(WiringDungeon.at(r, 2, top - 1, k1 - 2))
	for i in 120:
		await w._frames(2)
		if not WiringDungeon.laying(wr):
			break
	await _settle()
	var gd: Dictionary = wr.dungeons.get(gid, {})
	var n := (gd.get("pieces", []) as Array).size()
	g.check("world: begun, the mouth there at once (%s), the chain laid a piece a tick (%d of %d), nothing missed (%s)"
			% [mouth_now, wr.rooms.size() - rooms0, n, WiringDungeon.misses],
			mouth_now and n > 0 and wr.rooms.size() - rooms0 == n and WiringDungeon.misses.is_empty())
	var low := ""
	for rid in gd.get("rooms", []):
		var rr: Dictionary = wr.rooms[rid]
		var hi: Vector3i = rr.hi
		var lo: Vector3i = rr.lo
		var under := 1 << 30
		for x in range(lo.x, hi.x + 1, 3):
			for z in range(lo.z, hi.z + 1, 3):
				under = mini(under, BrickTerrain.ground_surface_plate(x, z))
		if under - hi.y < DungeonWorld.COVER:
			low += " %s (%d)" % [rr.kind, under - hi.y]
	g.check("world: every room's roof under the ground with %d plates to spare%s" % [DungeonWorld.COVER, low], low == "")
	var caves: Array = []
	var steps := func() -> String:
		caves.clear()
		var bad := ""
		for st in depth:
			var ka := -3 - 2 * st
			var fl := (st + 1) * WiringDungeon.COURSE
			var why := ""
			if _solid(WiringDungeon.at(r, 2, fl, ka)):
				why += "air"
			if _solid(WiringDungeon.at(r, 3, fl + DungeonWorld.TALL - 1, ka)):
				why += "head"
			if not _solid(WiringDungeon.at(r, 2, fl - 1, ka)):
				why += "tread"
			if not _solid(WiringDungeon.at(r, 2, fl + DungeonWorld.TALL, ka)):
				# Open over the roof too: a cave runs over the stair here and
				# took the roof with its ceiling -- a way in, as the design
				# allows (46.10). Missing under solid ground: a fault.
				if not _solid(WiringDungeon.at(r, 2, fl + DungeonWorld.TALL + DungeonWorld.ROOF, ka)):
					caves.append(st)
				else:
					why += "roof"
			if why != "":
				bad += " %d:%s" % [st, why]
		return bad
	var bad0: String = steps.call()
	g.check("world: each of the %d steps clear over a solid tread, under a roof (or open to a cave: %s), down to the entry's door (bad:%s)"
			% [depth, caves, bad0], bad0 == "")
	for i in 6:
		await w._frames(30)
	var roof := WiringDungeon.at(r, 2, top + DungeonWorld.TALL + 1, k1 - 2)
	var bad1: String = steps.call()
	g.check("world: some seconds on, the hut's roof (%s) and the treads (bad:%s) still there" % [_solid(roof), bad1],
			_solid(roof) and bad1 == "")
	var land := at_pos.call(2, top, k1 - 2) as Vector3
	w.set_on_foot(true, land)
	await w._frames(60)
	var f1: Vector3 = w.player_feet_local()
	var mid_st := depth >> 1
	var mid := at_pos.call(2, (mid_st + 1) * WiringDungeon.COURSE, -3 - 2 * mid_st) as Vector3
	w.set_on_foot(false)
	w.set_on_foot(true, mid)
	await w._frames(60)
	var f2: Vector3 = w.player_feet_local()
	w.set_on_foot(false)
	g.check("world: the player stands on the landing (%.2f m off) and on the middle step (%.2f m off)"
			% [f1.distance_to(land), f2.distance_to(mid)], f1.distance_to(land) < 0.5 and f2.distance_to(mid) < 0.5)
	# Outside, in front of the doorway, looking at the hut.
	var door := at_pos.call(2, top, k1 - DungeonWorld.LANDING) as Vector3
	var back := (at_pos.call(2, top, k1 - DungeonWorld.LANDING - 20) as Vector3) - door
	await g._picture(door + Vector3(0, 1.5, 0), back.normalized() * 6.0 + Vector3(0, 2.5, 0), "wiring_dungeon_mouth.png")
	# From the landing's far end, down the stair.
	var foot := at_pos.call(2, 0, 0) as Vector3
	var from := at_pos.call(2, top, k1 - DungeonWorld.LANDING + 2) as Vector3
	# The camera at eye height (the hut is 15 plates, about 2.4 m: higher and
	# it sits in the roof).
	await g._picture(foot + Vector3(0, 1.0, 0), from - foot + Vector3(0, 0.6, 0), "wiring_dungeon_stair.png")


## The room's cart (the first on its rails), or null.
func _room_cart(wr: MineWiring, r: Dictionary):
	for k in wr.carts:
		if is_instance_valid(k) and WiringDungeon._inside(k.cell, r.lo, r.hi):
			return k
	return null


## Stage 8 D7, the track kits, each laid by RMB on the trap stone:
##   last     the last ride: the player gets in its cart and pushes it on (W
##            for a second and a half): the deck drops under it in the real
##            ground (the terrain's collapse), the cart gone, the player down
##            in the pit.
##   wrong    the wrong turn: three carts let go from its stop rail by its
##            button in turn: two held at the far station, the third takes
##            the turn and drops with its deck.
##   track    the mine track: the player gets in, presses the button from the
##            seat: carried over the hump to the far station, held there, the
##            player still in it.
##   picture  wiring_dungeon_lastride.png (down the rails from behind the
##            cart), wiring_dungeon_fork.png (the fork from the start),
##            wiring_dungeon_track.png (the hump and the station).
func _track_kits(wr: MineWiring, s: Vector3i, stud: float, plate: float) -> void:
	@warning_ignore("confusable_local_declaration")
	var feet := func(r: Dictionary, i: int, dy: int, k: int) -> Vector3:
		var c := WiringDungeon.at(r, i, dy, k)
		return Vector3((c.x + 0.5) * stud, c.y * plate + 0.05, (c.z + 0.5) * stud)
	# --- the last ride
	var r := await _next_kind(wr, s, "last_ride", "the last ride")
	if r.is_empty():
		return
	var cart = _room_cart(wr, r)
	await g._picture(feet.call(r, 2, 0, 12) + Vector3(0, 0.3, 0), (feet.call(r, 2, 0, -1) - feet.call(r, 2, 0, 12)) + Vector3(0, 1.6, 0),
			"wiring_dungeon_lastride.png")
	w.set_on_foot(true, feet.call(r, 3, 0, 1))
	await w._frames(20)
	if cart != null:
		w.enter_cart(cart)
	var rode: bool = cart != null and w.riding_cart == cart
	var push := [true]
	WiringCart.ride_fn = func() -> int: return 1 if push[0] else 0
	var deck := WiringDungeon.at(r, 2, -2, 12)
	var floor_y: float = r.origin.y * plate
	var low := INF
	var t0 := Time.get_ticks_msec()
	for i in 300:
		await w._frames(2)
		if Time.get_ticks_msec() - t0 > 1500:
			push[0] = false
		var f: Vector3 = w.player_feet_local()
		low = minf(low, f.y)
		if not _solid(deck) and f.y < floor_y - 1.0 and _room_cart(wr, r) == null:
			break
	WiringCart.ride_fn = Callable()
	g.check("last: in the cart (%s), pushed on: the deck drops under it (%s), the cart gone (%s), the player down in the pit (%.2f m under the floor)"
			% [rode, not _solid(deck), _room_cart(wr, r) == null, floor_y - low],
			rode and not _solid(deck) and _room_cart(wr, r) == null and low < floor_y - 1.0)
	w.set_on_foot(false)
	# --- the wrong turn
	r = await _next_kind(wr, s, "wrong_turn", "the wrong turn")
	if r.is_empty():
		return
	await g._picture(feet.call(r, 2, 0, 9) + Vector3(0, 0.3, 0), (feet.call(r, 1, 0, 0) - feet.call(r, 2, 0, 9)) + Vector3(0, 1.8, 0),
			"wiring_dungeon_fork.png")
	var lng := int(r.long)
	var stn := WiringDungeon.at(r, 1, 0, lng - 3)
	var wdeck := WiringDungeon.at(r, WiringDungeon.TURN_I, -2, 14)
	var ends := []
	for n in 3:
		if n > 0:
			for k in wr.carts.duplicate():
				if WiringDungeon._inside(k.cell, r.lo, r.hi):
					wr.remove_cart(k, false)
			wr.place_cart(WiringDungeon.at(r, 1, 0, 2), WiringDungeon.SIDES[int(r.facing)])
		await w._frames(6)
		cart = _room_cart(wr, r)
		wr.use_device(WiringDungeon.at(r, 0, 0, 2))
		var end := "-"
		var turned := false
		var right: Vector3i = WiringDungeon.SIDES[WiringDungeon.face(r, "right")]
		for i in 200:
			await w._frames(2)
			if not is_instance_valid(cart) or not wr.carts.has(cart):
				end = "gone"
				break
			if cart.cell == stn and cart.held:
				end = "station"
				break
			# On the turn's line: its i (studs right of the left wall) is TURN_I.
			var rel: Vector3i = cart.cell - (r.origin as Vector3i)
			turned = turned or rel.x * right.x + rel.z * right.z == WiringDungeon.TURN_I
		if end == "-" and is_instance_valid(cart):
			end = "at %s, %.1f m/s%s" % [cart.cell, cart.speed, ", turned" if turned else ""]
		ends.append(end)
	g.check("wrong: three carts let go in turn: %s; the turn's deck dropped (%s; release bricks %s)" % [ends, not _solid(wdeck),
			_releases(wr, r)],
			ends == ["station", "station", "gone"] and not _solid(wdeck))
	# --- the mine track
	r = await _next_kind(wr, s, "mine_track", "a mine track")
	if r.is_empty():
		return
	lng = int(r.long)
	cart = _room_cart(wr, r)
	w.set_on_foot(true, feet.call(r, 3, 0, 4))
	await w._frames(20)
	if cart != null:
		w.enter_cart(cart)
	await w._frames(10)
	var before := "cart at start %s, held %s, ridden %s, stop powered %s" % [cart != null and cart.cell == WiringDungeon.at(r, 2, 0, 2),
			cart.held if cart != null else false, w.riding_cart == cart, WiringRails.powered(wr, WiringDungeon.at(r, 2, 0, 2))]
	var btn_ok := wr.use_device(WiringDungeon.at(r, 3, 0, 2))
	var lit := false
	for i in 6:
		await w._frames(2)
		lit = lit or WiringRails.powered(wr, WiringDungeon.at(r, 2, 0, 2))
	var station := WiringDungeon.at(r, 2, 0, lng - 3)
	var top := 0
	for i in 300:
		await w._frames(2)
		if cart != null and is_instance_valid(cart):
			top = maxi(top, cart.cell.y - int(r.origin.y))
			if cart.cell == station and cart.held:
				break
	var fp: Vector3 = w.player_feet_local()
	var at_stn := feet.call(r, 2, 0, lng - 3) as Vector3
	g.check("track: in the cart, the button from the seat: over the hump (%d plates up), held at the far station (%s), the player with it (%.2f m off) [%s; button %s, stop lit %s]"
			% [top, cart.cell if cart != null else "-", Vector2(fp.x - at_stn.x, fp.z - at_stn.z).length(), before, btn_ok, lit],
			cart != null and cart.cell == station and cart.held and top == 2 * WiringDungeon.COURSE
			and w.riding_cart == cart and Vector2(fp.x - at_stn.x, fp.z - at_stn.z).length() < 0.6)
	w._leave_cart()
	w.set_on_foot(false)
	# From near the way in, along the rails to the hump.
	var hump := feet.call(r, 2, 2 * WiringDungeon.COURSE, 14) as Vector3
	await g._picture(hump, (feet.call(r, 4, 0, 1) as Vector3) - hump + Vector3(0, 1.6, 0), "wiring_dungeon_track.png")

