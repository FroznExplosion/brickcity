extends RefCounted
## -- --gate=mobs (Docs/MineCreatures.md 7): the creatures in the real mine
## world, on a walled stone arena laid by the spawn.
##
##   godot --path . scenes/terrain_test.tscn -- --gate=mobs
##
## What each check is for:
##   chase     a zombie 12 m off walks to the player on the shared flow field
##             and hits (a shove: the player cannot be hurt yet). Knocked up
##             by the blow, the player lands again (Pawn.shove: the lift is
##             one tick's; a lift that only decayed kept them in the air).
##   gap       a wall 2 bricks high across the arena with a 2-stud gap: the
##             zombie comes round through the gap.
##   shut out  the gap closed: it cannot get in, waits by the wall, no hits --
##             zombies cannot break bricks or climb 2 bricks.
##   step      the wall cut to 1 brick: it steps over and reaches the player.
##   trample   a zombie falling 4 bricks onto a carrot tramples it; a pig
##             falling 1 brick onto one does not, 3 bricks does (pig 2, zombie 3).
##   scent     a pig herd 11 m off, the player standing still: with the wind
##             blowing from the player to them notice fills faster than with
##             it blowing from them to the player.
##   flee      a shot (the gun's `fired`) sends the herd off together: the
##             herd's middle moves away and they stay bunched.
##   crops     a calm herd walks to open carrots and eats them back.
##   fences    a fence item placed through the builder lays a panel; a field
##             ringed by a 2-brick fence is not eaten and the pigs find no way
##             in; a zombie outside the ring never reaches the player inside.
##   far       (section 11) with the far tier at 8 m, a zombie 21 m off rides the
##             nav (no physics) and still reaches the player.
##   death     survival: a zombie's blow kills a player at 4 health; "You died",
##             then back at the spawn, whole.
##   gates     a fence gate placed through the builder; shut, a ring of fence
##             with it is closed to a zombie; RMB opens it (way in), RMB shuts.
##   save      pigs in a 2-brick ring are penned and saved, a free herd is
##             not; a zombie near the player is saved by the host, not by a
##             client; the save restored into an empty world brings them back.
##   species   a deer herd jumps a 2-brick wall; a wolf pack hunts and bites a
##             pig; a boar hurt by the player charges and hits them.
##   lava      lava poured is LAVA to the nav, and no body fits in it.
##   spawn     (section 12) the creative Spawn tab lists a spawn item for the
##             zombie and every animal; RMB with one through the builder makes
##             one there; a second pig joins the first one's herd.
##   crowd     (section 13) many creatures cost little: the player's light
##             (a 31-cube flood fill under ground) is read once for all of
##             them, not once an animal a think; the brains think spread over
##             the ticks, not all in one; a wild herd BORN shut in (a cave, a
##             pit) is not penned -- it stays wild, one of the wild groups,
##             and is not saved (cave herds piled up to 105 in one save);
##             one that was free once and is shut in now is penned; a save's
##             herds come back one a frame, not all in one.
##   pictures  user://dev/mobs_zombie.png, mobs_pigs.png, mobs_fence.png,
##             mobs_species.png, mobs_spawn_tab.png.
## Preloaded by mine_world.gd (`--gate=mobs`).

var w: Node = null
var m: MineMobs = null
var fails: Array[String] = []
var stud := 0.35
var plate := 0.14
var top := 0
var x0 := 0
var z0 := 0
const SIZE := 96
const PIG_BODY := Vector4i(2, 6, 3, 9)


func check(what: String, ok: bool) -> void:
	print("[mobs-gate] %s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		fails.append(what)


func run(host: Node) -> void:
	w = host
	m = w.mobs
	FarmPlant.trouble = false
	stud = BrickWorld.get_stud_metres()
	plate = BrickWorld.get_plate_metres()
	w._time = 0.5
	w.set_on_foot(false)
	await w._frames(30)
	w.builder.aim_trees = false
	_arena()
	await w._frames(40)
	await _await_floor()
	# -- --only=<name>: one part (after the arena), for working on it.
	var only := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--only="):
			only = arg.split("=")[1]
	for part in ["zombie", "trample", "pig", "fence", "far", "death", "gate", "save", "species", "lava", "spawn", "crowd"]:
		if only == "" or only == part:
			await call("_%s_checks" % part)
	print("[mobs-gate] fields built %d, last %.1f ms; nav %s" % [m.fields_built, m.last_field_ms, m.nav.get_stats()])
	print("[mobs-gate] %s" % ("MOBS-GATE PASS" if fails.is_empty() else "MOBS-GATE FAIL: " + "; ".join(fails)))
	w.get_tree().quit(0 if fails.is_empty() else 1)


# ---------------------------------------------------------------------------
# The arena: SIZE x SIZE studs of stone, cleared over, walled round 3 bricks.

func _arena() -> void:
	var eye: Vector3 = w._eye()
	# On the 6-stud lattice, so fence rings and plots line up (see _ring).
	x0 = floori(eye.x / stud / 6.0) * 6 + 6
	@warning_ignore("integer_division")
	z0 = floori(eye.z / stud / 6.0) * 6 - SIZE / 2
	# On dry ground (Docs/TerrainGen2.md 5): clearing the bricks leaves a
	# river's, a stream's or a lake's generated water standing in the arena,
	# and a floating island over it would be its "surface".
	var dry := _dry_corner(x0, z0)
	x0 = dry.x
	z0 = dry.y
	var s0 := BrickTerrain.surface_plate(x0, z0)
	top = floori(float(s0 + 1) / 3.0) * 3 - 1
	# Cleared over in slabs (fill_box refuses a box of more than 200k cells).
	for zs in range(z0 - 1, z0 + SIZE + 1, 16):
		w.terrain_edited(BrickTerrain.fill_box(Vector3i(x0 - 1, top + 1, zs), Vector3i(x0 + SIZE, top + 45, mini(zs + 15, z0 + SIZE)), 0, false))
	# Its trees felled: a test of walls and gaps, not of trunks (those are
	# terrain_nav_probe's and MineMobs.trunk_boxes').
	var felled := 0
	var trees = w._trees
	for c in trees._cells.keys():
		for row in (trees._cells[c] as Array).duplicate():
			if int(row.x) >= x0 - 2 and int(row.x) <= x0 + SIZE + 2 and int(row.z) >= z0 - 2 and int(row.z) <= z0 + SIZE + 2:
				trees.fell(Vector2i(int(row.x), int(row.z)))
				felled += 1
	print("[mobs-gate] arena at column (%d, %d), ground plate %d, %d trees felled" % [x0, z0, top, felled])
	# Solid under it, deep: cleared hills over a cave would otherwise come down
	# (the ground's collapse) and take the floor with them. Down to the lowest
	# ground under the square at least: a gully or valley deeper than 12 m
	# under it (TerrainGen2.md 6) left the player in a hole 15 m below the
	# zombie (2026-12-12).
	var low := top - 36
	for dz in range(-1, SIZE + 1, 3):
		for dx in range(-1, SIZE + 1, 3):
			low = mini(low, BrickTerrain.surface_plate(x0 + dx, z0 + dz) - 6)
	for zs in range(z0 - 1, z0 + SIZE + 1, 8):
		w.terrain_edited(BrickTerrain.fill_box(Vector3i(x0 - 1, low, zs), Vector3i(x0 + SIZE, top - 7, mini(zs + 7, z0 + SIZE)), BrickTerrain.MAT_STONE, false))
	for res in [BrickTerrain.fill_box(Vector3i(x0 - 1, top - 6, z0 - 1), Vector3i(x0 + SIZE, top - 1, z0 + SIZE), BrickTerrain.MAT_DIRT, false),
			BrickTerrain.fill_box(Vector3i(x0 - 1, top, z0 - 1), Vector3i(x0 + SIZE, top, z0 + SIZE), BrickTerrain.MAT_GRASS, false),
			# The ring wall, 3 bricks: nothing walks out round the tests' walls.
			BrickTerrain.fill_box(Vector3i(x0 - 1, top + 1, z0 - 1), Vector3i(x0 + SIZE, top + 9, z0 - 1), BrickTerrain.MAT_STONE, false),
			BrickTerrain.fill_box(Vector3i(x0 - 1, top + 1, z0 + SIZE), Vector3i(x0 + SIZE, top + 9, z0 + SIZE), BrickTerrain.MAT_STONE, false),
			BrickTerrain.fill_box(Vector3i(x0 - 1, top + 1, z0 - 1), Vector3i(x0 - 1, top + 9, z0 + SIZE), BrickTerrain.MAT_STONE, false),
			BrickTerrain.fill_box(Vector3i(x0 + SIZE, top + 1, z0 - 1), Vector3i(x0 + SIZE, top + 9, z0 + SIZE), BrickTerrain.MAT_STONE, false)]:
		w.terrain_edited(res)


## The nearest arena corner (on the 6-stud lattice) from (x, z) whose square,
## and 6 studs round it, has no generated water, no floating island over it
## and stands over the sea.
func _dry_corner(x: int, z: int) -> Vector2i:
	var none := -2147483648
	var sea_p := (BrickFluid.get_sea_course() + 1) * 3   # over the sea's top
	for r in range(0, 2400, 48):
		var n := maxi(1, int(TAU * r / 48.0))
		for k in n:
			var cx := x + int(round(r * cos(TAU * k / n) / 6.0)) * 6
			var cz := z + int(round(r * sin(TAU * k / n) / 6.0)) * 6
			var ok := true
			for dz in range(-6, SIZE + 7, 4):
				for dx in range(-6, SIZE + 7, 4):
					if BrickFluid.lake_top(cx + dx, cz + dz) != none or BrickTerrain.sky_island_at(cx + dx, cz + dz).x > 0 \
							or BrickTerrain.surface_plate(cx + dx, cz + dz) < sea_p:
						ok = false
						break
				if not ok:
					break
			if ok:
				if r > 0:
					print("[mobs-gate] arena moved %d studs to dry ground" % r)
				return Vector2i(cx, cz)
	return Vector2i(x, z)


## Until the arena's floor is in the physics at its corners and middle (a
## ray down finds it within 0.3 m), at most 10 s: the tiles are re-made on
## workers, and a player put down before theirs is in falls through to the
## ground as it was -- by the spawn a stream valley 15 m under the arena's
## corner (TerrainGen2.md 6) left the zombie on the floor overhead, never
## hitting (2026-12-12).
func _await_floor() -> void:
	var space: PhysicsDirectSpaceState3D = (w as Node3D).get_world_3d().direct_space_state
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 10000:
		var all := true
		for c in [Vector2(6, 6), Vector2(SIZE - 6, 6), Vector2(6, SIZE - 6), Vector2(SIZE - 6, SIZE - 6), Vector2(SIZE / 2.0, SIZE / 2.0), Vector2(80, 48), Vector2(20, 48)]:
			var at := _at(c.x, c.y)
			var q := PhysicsRayQueryParameters3D.create((w as Node3D).to_global(at + Vector3(0, 4, 0)), (w as Node3D).to_global(at - Vector3(0, 30, 0)))
			var hit: Dictionary = space.intersect_ray(q)
			if hit.is_empty() or absf((w as Node3D).to_local(hit.position).y - at.y) > 0.3:
				all = false
				break
		if all:
			print("[mobs-gate] the arena's floor is in the physics after %d ms" % (Time.get_ticks_msec() - t0))
			return
		await w._frames(5)
	print("[mobs-gate] the arena's floor is NOT all in the physics after 10 s")


## Feet on the arena at column (x, z) from its corner (terrain frame).
func _at(x: float, z: float, up_plates := 0) -> Vector3:
	return Vector3((x0 + x) * stud, (top + 1 + up_plates) * plate, (z0 + z) * stud)


func _player_to(p: Vector3, look_at := Vector3.INF) -> void:
	w.set_on_foot(true, p)
	await w._frames(4)
	if look_at != Vector3.INF:
		FpsRig.face(w.cam, w.pawn, (look_at - p).normalized())


func _edit(lo: Vector3i, hi: Vector3i, mat: int) -> void:
	w.terrain_edited(BrickTerrain.fill_box(lo, hi, mat, false))


## Wait until `cond` is true or `secs` pass; true if it came true.
func _until(cond: Callable, secs: float) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(secs * 1000.0):
		if cond.call():
			return true
		await w._frames(1)
	return cond.call()


func _kill_all() -> void:
	for x in m.mobs:
		if is_instance_valid(x) and not x.dead:
			x.pawn.health.apply_impact(9999.0, &"")
	await w._frames(30)
	m.mobs.clear()
	m.herds.clear()


## Where a zombie stands stuck: the nav's next step and the cells round it.
func _dump_stuck(z: MobZombie) -> void:
	var f := z.feet()
	var n: Vector3 = m.field_next(f)
	print("[mobs-gate]   stuck at %s (col %.1f, %.1f, plate %.1f), next %s" % [f, f.x / stud - x0, f.z / stud - z0, f.y / plate, n])
	var cx := floori(f.x / stud)
	var cz := floori(f.z / stud)
	var cy := floori(f.y / plate)
	for dz in range(-3, 4):
		var line := ""
		for dx in range(-3, 4):
			var h := 0
			for yy in range(cy, cy + 14):
				if BrickTerrain.solid_at(cx + dx, yy, cz + dz) != 0:
					h = yy - cy + 1
			line += "%3d" % h
		print("[mobs-gate]     z%+d %s" % [dz, line])
	var q := PhysicsShapeQueryParameters3D.new()
	var sh := SphereShape3D.new()
	sh.radius = 0.6
	q.shape = sh
	q.transform = Transform3D(Basis(), z.pawn.body.global_position)
	q.collision_mask = Layers.PAWN_MASK
	q.exclude = [z.pawn.body.get_rid()]
	for hit in z.pawn.body.get_world_3d().direct_space_state.intersect_shape(q, 8):
		var col = hit.get("collider")
		print("[mobs-gate]     touching %s (layer %s)" % [col, col.get("collision_layer") if col != null else hit.get("rid")])


func _flat_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


# ---------------------------------------------------------------------------

func _zombie_checks() -> void:
	var me := _at(80, 48)
	await _player_to(me, _at(20, 48))
	var z := m.spawn_zombie(m.nav.stand_near(_at(20, 48), MobZombie.BODY, 4))
	var used_field := [false]
	var close := await _until(func() -> bool:
			used_field[0] = used_field[0] or z.on_field
			return _flat_dist(z.feet(), m.player_feet()) < 1.6, 25.0)
	await _until(func() -> bool: return z.hits > 0, 4.0)
	check("chase: a zombie 21 m off reaches the player (%.1f m, on the field %s)" % [_flat_dist(z.feet(), m.player_feet()), used_field[0]],
			close and used_field[0])
	# (A hit needs the field's cost under 2.5, the reach, and feet within
	# 1 m of height: say which failed.)
	check("chase: it hits the player (%d hits; %.1f m off, %.2f m apart in height, field cost %.1f, player feet %s, zombie %s)" % [
			z.hits, _flat_dist(z.feet(), m.player_feet()), m.player_feet().y - z.feet().y, m.field_cost(z.feet()),
			m.player_feet(), z.feet()], z.hits > 0)
	await w.get_tree().create_timer(0.5).timeout
	var pb: CharacterBody3D = w.pawn.body
	var landed := await _until(func() -> bool: return pb.is_on_floor(), 2.0)
	check("chase: knocked up by the blow, the player lands again (on the floor %s, %.2f m over the arena)"
			% [landed, m.player_feet().y - (top + 1) * plate], landed)
	await w._shot("user://dev/mobs_zombie.png")

	# A wall 2 bricks high across the arena at x = 48, with a 2-stud gap.
	_edit(Vector3i(x0 + 48, top + 1, z0), Vector3i(x0 + 48, top + 6, z0 + SIZE - 1), BrickTerrain.MAT_STONE)
	_edit(Vector3i(x0 + 48, top + 1, z0 + 60), Vector3i(x0 + 48, top + 6, z0 + 61), 0)
	z.pawn.place(m.to_world(m.nav.stand_near(_at(24, 24), MobZombie.BODY, 4)))
	await _player_to(_at(72, 24), _at(24, 24))
	var via_gap := [false]
	var dbg := [0]
	var got := await _until(func() -> bool:
			var f := z.feet()
			dbg[0] += 1
			if dbg[0] % 120 == 0:
				print("[mobs-gate]   zombie %s at col (%.1f, %.1f) on_field %s field %d cost %.1f path %d reached %s" % [z.state,
						f.x / stud - x0, f.z / stud - z0, z.on_field, m.field_id, m.field_cost(f), z._path.size(), z.path_reached])
			if absf(f.x / stud - (x0 + 48.5)) < 1.5:
				var cz := f.z / stud - z0
				via_gap[0] = via_gap[0] or (cz > 58.0 and cz < 64.0)
			return _flat_dist(f, m.player_feet()) < 1.6, 35.0)
	if not got:
		_dump_stuck(z)
	check("gap: round through the 2-stud gap in a 2-brick wall (reached %s, crossed at the gap %s)" % [got, via_gap[0]], got and via_gap[0])

	# Shut the gap: it cannot get in.
	_edit(Vector3i(x0 + 48, top + 1, z0 + 60), Vector3i(x0 + 48, top + 6, z0 + 61), BrickTerrain.MAT_STONE)
	z.pawn.place(m.to_world(m.nav.stand_near(_at(24, 24), MobZombie.BODY, 4)))
	await w._frames(10)
	var hits0 := z.hits
	await _until(func() -> bool: return false, 12.0)
	var zf := z.feet()
	check("shut out: never reaches the player behind a 2-brick wall (%.1f m off, %d hits)" % [_flat_dist(zf, m.player_feet()), z.hits - hits0],
			_flat_dist(zf, m.player_feet()) > 3.0 and z.hits == hits0)
	check("shut out: it waits by the wall (%.1f m from it)" % (absf(zf.x / stud - (x0 + 48)) * stud), absf(zf.x / stud - (x0 + 48)) * stud < 1.5)

	# Cut the wall to 1 brick: it steps over.
	_edit(Vector3i(x0 + 48, top + 4, z0), Vector3i(x0 + 48, top + 6, z0 + SIZE - 1), 0)
	var over := await _until(func() -> bool: return _flat_dist(z.feet(), m.player_feet()) < 1.6, 20.0)
	check("step: over a 1-brick wall to the player", over)
	_edit(Vector3i(x0 + 48, top + 1, z0), Vector3i(x0 + 48, top + 3, z0 + SIZE - 1), 0)
	await _kill_all()


## A carrot on a tilled plot at arena column (x, z) (even): its b.
func _carrot(x: int, z: int) -> Vector3i:
	var f: MineFarming = w.farming
	var cx := x0 + x
	var cz := z0 + z
	f.till({"cell": Vector3i(cx, top, cz), "normal": Vector3i.UP})
	var tilled := f.till({"cell": Vector3i(cx, top, cz), "normal": Vector3i.UP})
	var planted := f.plant({"cell": Vector3i(cx, top, cz), "normal": Vector3i.UP}, &"carrot")
	if not planted:
		print("[mobs-gate]   carrot at (%d, %d) tilled %s planted %s: %s" % [x, z, tilled, planted, f.log_lines.slice(-3)])
	return Vector3i(floori(cx / 2.0), top, floori(cz / 2.0))


func _trample_checks() -> void:
	var f: MineFarming = w.farming
	await _player_to(_at(88, 88))
	var bz := _carrot(20, 84)
	var bp1 := _carrot(30, 84)
	var bp3 := _carrot(40, 84)
	await w._frames(5)
	check("trample: three carrots planted", not f.store.get_plot(bz).is_empty() and not f.store.get_plot(bp1).is_empty()
			and not f.store.get_plot(bp3).is_empty() and f.store.get_plot(bz).crop != &"")
	var t0 := f.trampled
	var z := m.spawn_zombie(Vector3((bz.x * 2 + 1) * stud, (top + 1 + 12) * plate, (bz.z * 2 + 1) * stud))
	z.held = true      # no chasing off the plot before it lands
	await _until(func() -> bool: return z.pawn.is_on_floor(), 4.0)
	await w._frames(5)
	check("trample: a zombie falling 4 bricks onto a carrot tramples it (fell %.2f m)" % z.pawn.last_fall,
			f.trampled == t0 + 1 and f.store.get_plot(bz).is_empty())
	var h := m.spawn_herd(&"pig", _at(2, 2), 2)
	var p1 = h.members[0]
	var p3 = h.members[1]
	h.blind = true
	p1.held = true
	p3.held = true
	p1.pawn.place(m.to_world(Vector3((bp1.x * 2 + 1) * stud, (top + 1 + 3) * plate, (bp1.z * 2 + 1) * stud)))
	p3.pawn.place(m.to_world(Vector3((bp3.x * 2 + 1) * stud, (top + 1 + 9) * plate, (bp3.z * 2 + 1) * stud)))
	await _until(func() -> bool: return p1.pawn.is_on_floor() and p3.pawn.is_on_floor(), 4.0)
	await w._frames(5)
	check("trample: a pig falling 1 brick does not (fell %.2f m)" % p1.pawn.last_fall, not f.store.get_plot(bp1).is_empty())
	check("trample: a pig falling 3 bricks does (fell %.2f m)" % p3.pawn.last_fall, f.store.get_plot(bp3).is_empty())
	# Clear what is left for the pigs' own checks.
	if not f.store.get_plot(bp1).is_empty():
		f.trample(f.store.get_plot(bp1))
	await _kill_all()


func _pig_checks() -> void:
	var me := _at(72, 48)
	var h := m.spawn_herd(&"pig", _at(40, 48), 3)
	check("a herd of 3 pigs", h.alive().size() == 3)
	await _player_to(me, _at(40, 48))
	await w._frames(20)
	# Wind from the pigs to the player: the player is downwind, nothing to smell.
	m.set_wind((me - h.centre()).normalized())
	h.notice = 0.0
	h.alert = Herd.Alert.CALM
	await _until(func() -> bool: return false, 5.0)
	var down := h.notice
	m.set_wind((h.centre() - me).normalized())
	h.notice = 0.0
	h.alert = Herd.Alert.CALM
	await _until(func() -> bool: return false, 5.0)
	var up := h.notice
	check("scent: notice fills faster upwind of them (%.2f) than downwind (%.2f)" % [up, down], up > down + 0.1)
	check("standing still 11 m off, downwind, they stay calm or wary, not off (%.2f)" % down, down < Herd.FLEE_AT)
	await w._shot("user://dev/mobs_pigs.png")
	# A shot: the gun's `fired` (the hook MineMobs puts on it).
	for p in h.alive():
		p.pawn.place(m.to_world(m.nav.stand_near(h.slot(p.index, _at(40, 48)), PIG_BODY, 4)))
	h.anchor = _at(40, 48)
	h.home = h.anchor
	await w._frames(20)
	var c0 := h.centre()
	h.notice = 0.0
	h.alert = Herd.Alert.CALM
	w.gun.fired.emit({})
	await w._frames(2)
	check("flee: a shot sends them off (%s)" % h.alert_name(), h.alert == Herd.Alert.FLEE)
	await _until(func() -> bool: return false, 7.0)
	var c1 := h.centre()
	var spread := 0.0
	for p in h.alive():
		spread = maxf(spread, _flat_dist(p.feet(), c1))
	check("flee: the herd moved off together (%.1f m away from the player, %.1f m further; spread %.1f m)"
			% [_flat_dist(c1, me), _flat_dist(c1, me) - _flat_dist(c0, me), spread],
			_flat_dist(c1, me) > _flat_dist(c0, me) + 4.0 and spread < 5.0)
	# Crops: calm and blind, three carrots 7 m off.
	h.blind = true
	h.notice = 0.0
	h.alert = Herd.Alert.CALM
	var f: MineFarming = w.farming
	var e0 := f.eaten
	var crops := [_carrot(50, 20), _carrot(52, 20), _carrot(54, 20)]
	var ate := await _until(func() -> bool: return f.eaten > e0, 40.0)
	check("crops: a calm herd walks to open carrots and eats (%d bites)" % (f.eaten - e0), ate)
	for b in crops:
		var plot := f.store.get_plot(b)
		if not plot.is_empty():
			f.trample(plot)
	_herd = h


var _herd: Herd = null


## A ring of fence panels round the stud box [ax, bx] x [az, bz] (multiples of 3).
func _ring(ax: int, az: int, bx: int, bz: int, plates: int) -> void:
	var mat := BrickTerrain.material_names().find("wood")
	for a in range(ax - 3, bx + 4, 3):
		for zz in [az, bz]:
			for r in MineFences.place(Vector3i(a, top + 1, zz), true, plates, mat):
				w.terrain_edited(r)
	for a in range(az - 3, bz + 4, 3):
		for xx in [ax, bx]:
			for r in MineFences.place(Vector3i(xx, top + 1, a), false, plates, mat):
				w.terrain_edited(r)


func _fence_checks() -> void:
	var f: MineFarming = w.farming
	# The builder's own way: a fence in the hand, RMB on the ground.
	var inv: Inventory = w.builder.inv
	inv.ensure_item(&"fence")
	if not inv.select_item(&"fence"):
		inv.pick(&"fence")
	await _player_to(_at(80, 76), _at(80, 60))
	var at := Vector3i(x0 + 80, top, z0 + 70)
	w.builder.target = {"cell": at, "normal": Vector3i.UP}
	var placed: bool = w.builder.place_target()
	var along_x := absf((w.cam as Node3D).global_transform.basis.x.x) >= absf((w.cam as Node3D).global_transform.basis.x.z)
	check("a fence item lays a panel through the builder (%s)" % placed, placed and MineFences.is_laid(at + Vector3i.UP, along_x, 6))
	# A field of 2 x 2 plots, ringed with a 2-brick fence.
	var ax := x0 + 12
	var az := z0 + 36
	_ring(ax, az, ax + 9, az + 9, 6)
	var field := []
	for i in 2:
		for k in 2:
			field.append(_carrot(15 + i * 2, 39 + k * 2))
	await w._frames(10)
	var h := _herd
	if h == null or h.alive().is_empty():
		h = m.spawn_herd(&"pig", _at(44, 44), 3)
	h.blind = true
	h.alert = Herd.Alert.CALM
	for p in h.alive():
		p.pawn.place(m.to_world(m.nav.stand_near(_at(40, 44), PIG_BODY, 6)))
	var e0 := f.eaten
	var logs0 := m.log_lines.size()
	await _until(func() -> bool: return false, 25.0)
	var no_way := false
	for i in range(logs0, m.log_lines.size()):
		no_way = no_way or m.log_lines[i].contains("no way")
	check("fences: a field ringed by a 2-brick fence is not eaten (%d bites)" % (f.eaten - e0), f.eaten == e0)
	check("fences: the pigs found no way in", no_way)
	await w._shot("user://dev/mobs_fence.png")
	# A zombie outside, the player inside the ring.
	await _kill_all()
	await _player_to(_at(17.0, 41.0))
	var z := m.spawn_zombie(m.nav.stand_near(_at(40, 40), MobZombie.BODY, 4))
	var inside := [false]
	await _until(func() -> bool:
			var zf := z.feet()
			var cx := zf.x / stud - x0
			var cz := zf.z / stud - z0
			inside[0] = inside[0] or (cx > 12.5 and cx < 21.5 and cz > 36.5 and cz < 45.5)
			return false, 15.0)
	check("fences: a zombie outside a 2-brick fence never gets in or hits the player inside (%.1f m, %d hits, got in %s)"
			% [_flat_dist(z.feet(), m.player_feet()), z.hits, inside[0]], z.hits == 0 and not inside[0])
	await _kill_all()


# ---------------------------------------------------------------------------
# Section 11

func _far_checks() -> void:
	m.far_at = 8.0
	await _player_to(_at(80, 20), _at(20, 20))
	var z := m.spawn_zombie(m.nav.stand_near(_at(20, 20), MobZombie.BODY, 4))
	var rode := [false]
	var got := await _until(func() -> bool:
			rode[0] = rode[0] or z.far
			return _flat_dist(z.last_feet, m.player_feet()) < 1.6, 25.0)
	check("far: past the far tier a zombie rides the nav and still reaches the player (rode %s, %.1f m)"
			% [rode[0], _flat_dist(z.last_feet, m.player_feet())], rode[0] and got)
	m.far_at = 56.0
	_far_zombie = z


var _far_zombie: MobZombie = null


func _death_checks() -> void:
	var s: MineSurvival = w.survival_rules
	w.set_survival(true)
	await w._frames(5)
	var pawn: Pawn = w.pawn
	pawn.health.reset()
	pawn.health.apply_impact(96.0, &"")
	var z := _far_zombie
	if z == null or z.dead:
		z = m.spawn_zombie(m.nav.stand_near(m.player_feet() + Vector3(3, 0, 0), MobZombie.BODY, 4))
	var d0 := s.deaths
	var died := await _until(func() -> bool: return s.deaths > d0, 12.0)
	check("death: in survival a zombie kills a player at 4 health (%d deaths)" % (s.deaths - d0), died)
	await _kill_all()
	var back := await _until(func() -> bool: return not s.dead, 6.0)
	var sp: Vector2 = w.spawn_xz
	var pf := m.player_feet()
	check("death: back at the spawn, whole (%.1f m from it, health %.0f)" % [Vector2(pf.x, pf.z).distance_to(sp), pawn.health.total_current()],
			back and Vector2(pf.x, pf.z).distance_to(sp) < 3.0 and pawn.health.total_current() >= 99.0)
	w.set_survival(false)
	await _player_to(_at(80, 20))


## A ring of fence round [ax, bx] x [az, bz] with a GATE (through the builder)
## for the panel at x = ax + 3 on the z = az side.
func _ring_with_gate(ax: int, az: int, bx: int, bz: int) -> Vector3i:
	var mat := BrickTerrain.material_names().find("wood")
	for a in range(ax - 3, bx + 4, 3):
		for zz in [az, bz]:
			if zz == az and a == ax + 3:
				continue
			for r in MineFences.place(Vector3i(a, top + 1, zz), true, 6, mat):
				w.terrain_edited(r)
	for a in range(az - 3, bz + 4, 3):
		for xx in [ax, bx]:
			for r in MineFences.place(Vector3i(xx, top + 1, a), false, 6, mat):
				w.terrain_edited(r)
	return Vector3i(ax + 3, top + 1, az)


func _gate_checks() -> void:
	var inv: Inventory = w.builder.inv
	inv.ensure_item(&"fence_gate")
	if not inv.select_item(&"fence_gate"):
		inv.pick(&"fence_gate")
	var ax := x0 + 60
	var az := z0 + 60
	var gate_at := _ring_with_gate(ax, az, ax + 12, az + 12)
	# The player faces along z so the panel runs along x, as the ring's side.
	await _player_to(_at(64.5, 54), _at(64.5, 70))
	w.builder.target = {"cell": gate_at - Vector3i(0, 1, 0), "normal": Vector3i.UP}
	var placed: bool = w.builder.place_target()
	check("gates: a fence gate placed through the builder (%s, %d gates)" % [placed, m.gates.size()], placed and m.gates.size() == 1)
	var inside := _at(66, 66)
	var outside := _at(66, 50)
	var shut: bool = m.nav.find_path(outside, inside, MobZombie.BODY, 8000).reached
	w.builder.target = {"cell": gate_at + Vector3i(1, 2, 0), "normal": Vector3i.BACK}
	w.builder.rmb_repeat = false
	w.builder.place_target()
	await w._frames(2)
	var opened: bool = m.nav.find_path(outside, inside, MobZombie.BODY, 8000).reached
	w.builder.target = {"cell": gate_at + Vector3i(0, 2, 0), "normal": Vector3i.BACK}
	w.builder.place_target()
	await w._frames(2)
	var shut2: bool = m.nav.find_path(outside, inside, MobZombie.BODY, 8000).reached
	check("gates: shut, no way in; RMB opens it (a way in); RMB shuts it (shut %s, open %s, shut %s)" % [shut, opened, shut2],
			not shut and opened and not shut2)


func _save_checks() -> void:
	await _kill_all()
	# Pigs penned in the gate ring, a free herd outside, a zombie by the player.
	var pen := m.spawn_herd(&"pig", _at(66, 66), 3)
	var free := m.spawn_herd(&"pig", _at(30, 80), 2)
	pen.blind = true
	free.blind = true
	await _player_to(_at(70, 50))
	var z := m.spawn_zombie(m.nav.stand_near(_at(74, 46), MobZombie.BODY, 4))
	z.held = true
	await w._frames(10)
	m.judge_pens_now()
	var d := m.to_save()
	var penned := 0
	for a in d.animals:
		penned += 1
	check("save: the 3 penned pigs are saved and the 2 free ones are not (%d saved)" % penned, penned == 3)
	check("save: a zombie near the player is saved by the host (%d)" % (d.zombies as Array).size(), (d.zombies as Array).size() == 1)
	m.host_override = 0
	var d2 := m.to_save()
	check("save: a client leaving saves no enemies (%d zombies, %d animals)" % [(d2.zombies as Array).size(), (d2.animals as Array).size()],
			(d2.zombies as Array).is_empty() and (d2.animals as Array).size() == 3)
	m.host_override = -1
	# The world closed and opened again: an empty world given the save.
	var text := JSON.stringify(d)
	m.reset()
	await w._frames(10)
	m.restore(JSON.parse_string(text))
	var back := await _until(func() -> bool: return m.mobs.size() >= 4, 6.0)
	var pigs := 0
	var zs := 0
	for x in m.mobs:
		if x.kind == &"pig" and x.penned:
			pigs += 1
		if x.kind == &"zombie":
			zs += 1
	check("save: restored, 3 penned pigs and the zombie come back, and the gate (%d pigs, %d zombies, %d gates)" % [pigs, zs, m.gates.size()],
			back and pigs == 3 and zs == 1 and m.gates.size() == 1)
	await _kill_all()


func _species_checks() -> void:
	# A 2-brick wall across at x = 30 (z 0..40); a deer herd on the west side
	# grazing round an anchor on the east.
	_edit(Vector3i(x0 + 30, top + 1, z0), Vector3i(x0 + 30, top + 6, z0 + 40), BrickTerrain.MAT_STONE)
	await _player_to(_at(88, 88))
	var deer := m.spawn_herd(&"deer", _at(20, 20), 3)
	deer.blind = true
	deer.home = _at(40, 20)
	deer.anchor = deer.home
	var dbg := [0]
	var over := await _until(func() -> bool:
			dbg[0] += 1
			if dbg[0] % 90 == 0:
				for x in deer.alive():
					print("[mobs-gate]   deer %s col (%.1f, %.1f) y %.2f path %d/%d reached %s floor %s vy %.1f" % [x.state,
							x.last_feet.x / stud - x0, x.last_feet.z / stud - z0, x.last_feet.y, x._wp, x._path.size(),
							x.path_reached, x.pawn.is_on_floor(), x.pawn.body.velocity.y])
			for x in deer.alive():
				if x.last_feet.x / stud - x0 > 31.5:
					return true
			return false, 30.0)
	check("species: a deer jumps a 2-brick wall", over)
	await w._shot("user://dev/mobs_species.png")
	await _kill_all()
	_edit(Vector3i(x0 + 30, top + 1, z0), Vector3i(x0 + 30, top + 6, z0 + 40), 0)
	# Wolves on pigs: the player far off, in the day.
	w._time = 0.5
	var pigs := m.spawn_herd(&"pig", _at(20, 70), 3)
	pigs.blind = true
	var wolves := m.spawn_herd(&"wolf", _at(40, 70), 4)
	var bit := await _until(func() -> bool:
			var b := 0
			for x in wolves.alive():
				b += x.bites
			return b > 0, 30.0)
	var hp_lost := 0.0
	for x in pigs.members:
		hp_lost += 30.0 - x.hp()
	check("species: a wolf pack hunts the pigs and bites (%s, pigs lost %.0f hp, kills %d)" % [wolves.alert_name(), hp_lost, wolves.kills],
			bit and hp_lost > 0.0)
	await _kill_all()
	# A boar hurt by the player turns and charges.
	w.set_survival(true)
	await _player_to(_at(70, 30), _at(60, 30))
	var pawn: Pawn = w.pawn
	pawn.health.reset()
	var boars := m.spawn_herd(&"boar", _at(58, 30), 2)
	await w._frames(10)
	var h0 := m.hits_on_player
	var b0 = boars.members[0]
	b0.last_hit_from = Vector3.INF
	b0.pawn.health.apply_impact(10.0, &"")
	var charged := await _until(func() -> bool: return m.hits_on_player > h0, 10.0)
	check("species: a boar hurt by the player charges and hits (%s, player health %.0f)" % [boars.alert_name(), pawn.health.total_current()],
			charged and pawn.health.total_current() < 100.0)
	w.set_survival(false)
	pawn.health.reset()
	await _kill_all()


func _lava_checks() -> void:
	var cell := Vector3i(x0 + 50, top + 1, z0 + 50)
	var course := floori(float(cell.y) / 3.0)
	w.water.manual = true
	for dz in 3:
		for dx in 3:
			BrickFluid.place(Vector3i(cell.x + dx, course, cell.z + dz), 2, 0, 3)
	w.water.step(1)
	m.nav.update_fluid()
	var at := Vector3((cell.x + 1.5) * stud, (cell.y + 0.5) * plate, (cell.z + 1.5) * stud)
	var code: int = m.nav.code_at(at)
	var fits: bool = m.nav.fits(Vector3((cell.x + 1) * stud, (top + 1) * plate, (cell.z + 1) * stud), MobZombie.BODY)
	check("lava: the nav reads lava (code %d) and no zombie fits in it (fits %s)" % [code, fits], code == 3 and not fits)
	w.water.manual = false


func _spawn_checks() -> void:
	await _kill_all()
	var inv: Inventory = w.builder.inv
	var want := [&"spawn_zombie"]
	for k in CreatureBook.ids():
		want.append(StringName("spawn_%s" % k))
	var ids := ItemCatalog.spawn_ids()
	var all_there := true
	for id in want:
		all_there = all_there and ids.has(id)
	check("spawn: a spawn item for the zombie and every animal (%s)" % ", ".join(ids.map(func(i): return String(i))), all_there)
	await _player_to(_at(48, 30), _at(48, 40))
	var made := {}
	for id in [&"spawn_pig", &"spawn_pig", &"spawn_zombie", &"spawn_wolf"]:
		inv.ensure_item(id)
		if not inv.select_item(id):
			inv.pick(id)
		w.builder.rmb_repeat = false
		w.builder.target = {"cell": Vector3i(x0 + 48 + made.size() * 4, top, z0 + 40), "normal": Vector3i.UP}
		var before := m.mobs.size()
		w.builder.place_target()
		made[made.size()] = m.mobs.size() - before
	var pig_herds := 0
	var pigs := 0
	for h in m.herds:
		if (h as Herd).kind == &"pig":
			pig_herds += 1
			pigs += (h as Herd).alive().size()
	check("spawn: RMB with spawn items makes a pig, a pig, a zombie, a wolf (%s)" % str(made.values()), made.values() == [1, 1, 1, 1])
	check("spawn: the second pig joined the first one's herd (%d herds, %d pigs)" % [pig_herds, pigs], pig_herds == 1 and pigs == 2)
	# The Spawn tab, in the screen.
	w.toggle_inventory()
	await w._frames(10)
	var scr: InventoryScreen = w._inv_screen
	scr.show_page("spawn")
	await w._frames(10)
	var shown := 0
	for c in scr._spawn_grid.get_children():
		if (c as Control).visible:
			shown += 1
	check("spawn: the Spawn tab shows them (%d slots, page %s)" % [shown, scr.page], scr.page == "spawn" and shown == want.size())
	await w._shot("user://dev/mobs_spawn_tab.png")
	w.toggle_inventory()
	await w._frames(5)
	await _kill_all()


# ---------------------------------------------------------------------------
# Many creatures (section 13)

func _crowd_checks() -> void:
	await _kill_all()
	# A cave room under the arena, shut in stone: no sky over the player.
	_edit(Vector3i(x0 + 10, top - 30, z0 + 10), Vector3i(x0 + 46, top - 13, z0 + 46), 0)
	var cave := Vector3((x0 + 28) * stud, (top - 30) * plate, (z0 + 28) * stud)
	await _player_to(cave)
	await w._frames(20)
	# Thirty calls: what thirty animals thinking in one tick asked.
	var t0 := Time.get_ticks_usec()
	for i in 30:
		m.player_info()
	var per := (Time.get_ticks_usec() - t0) / 1000.0 / 30.0
	check("crowd: the player's info in a cave, 30 calls, %.3f ms a call" % per, per < 0.1)
	# The ground round the cave streams in first (a 260 ms frame): not theirs.
	await w._frames(150)
	# Ten herds of three on the arena over the cave.
	for i in 10:
		@warning_ignore("integer_division")
		m.spawn_herd(&"pig", _at(12 + (i % 5) * 16, 60 + (i / 5) * 16), 3)
	var n := m.mobs.size()
	var seen := {}
	for x in m.mobs:
		seen[x] = x._next_think
	var most := 0
	var worst := 0.0
	var total := 0.0
	var frames := 0
	var t := Time.get_ticks_usec()
	while frames < 150:
		await w._frames(1)
		var now_us := Time.get_ticks_usec()
		var dt := (now_us - t) / 1000.0
		t = now_us
		worst = maxf(worst, dt)
		total += dt
		frames += 1
		var thought := 0
		for x in m.mobs:
			if seen.get(x) != x._next_think:
				seen[x] = x._next_think
				thought += 1
		most = maxi(most, thought)
	print("[mobs-gate]   crowd of %d: frames %.1f ms mean, %.1f worst" % [n, total / frames, worst])
	check("crowd: %d animals think spread over the ticks (at most %d in one frame)" % [n, most], most * 2 <= n)
	await _kill_all()
	# A wild herd born in the cave: shut in, yet wild -- not penned, not saved.
	var wild := m.spawn_herd(&"pig", cave + Vector3(2, 0, 2), 3)
	wild.set(&"wild_born", true)
	wild.blind = true
	await w._frames(10)
	m.judge_pens_now()
	var saved: int = (m.to_save().animals as Array).size()
	check("crowd: a wild herd born shut in a cave is not penned (%s) nor saved (%d)" % [wild.penned, saved],
			not wild.penned and saved == 0)
	# Once free, then shut in: penned (livestock).
	wild.set(&"seen_free", true)
	m.judge_pens_now()
	check("crowd: a wild herd that was free once and is shut in now is penned (%s)" % wild.penned, wild.penned)
	await _kill_all()
	# A save of ten penned herds back in an empty world: one herd a frame.
	var animals := []
	for i in 10:
		for j in 3:
			@warning_ignore("integer_division")
			var p := _at(12 + (i % 5) * 16 + j * 2, 60 + (i / 5) * 16)
			animals.append({"kind": "pig", "p": [p.x, p.y, p.z], "hp": 10.0, "herd": 100 + i})
	await _player_to(_at(48, 48))
	m.reset()
	await w._frames(5)
	m.restore({"v": 1, "animals": animals, "zombies": [], "gates": []})
	var most_herds := 0
	var last := 0
	var spawn_worst := 0.0
	t = Time.get_ticks_usec()
	for i in 240:
		await w._frames(1)
		var now_us := Time.get_ticks_usec()
		spawn_worst = maxf(spawn_worst, (now_us - t) / 1000.0)
		t = now_us
		most_herds = maxi(most_herds, m.herds.size() - last)
		last = m.herds.size()
		if last >= 10:
			break
	print("[mobs-gate]   restoring 30: worst frame %.1f ms" % spawn_worst)
	check("crowd: a save's 10 herds come back, at most %d in one frame (%d back)" % [most_herds, last],
			last == 10 and most_herds <= 2)
	await _kill_all()
