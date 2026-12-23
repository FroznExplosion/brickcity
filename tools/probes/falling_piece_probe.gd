extends SceneTree

## What falls in the mine world, against the ground (Docs/TerrainCollapse.md
## 8.5), headless: the real GroundCollapse and PlanetPieces, and the colliders
## BrickTerrain.build_tile makes, on a world that answers yes to every
## question about its tiles.
##
##     godot --headless --fixed-fps 30 --path . --script res://tools/probes/falling_piece_probe.gd
##
## `--fixed-fps 30` runs the physics as fast as it goes; without it the drops
## take their real time.
##
## What each check is for:
##
##   * drops: 1-brick, 32-brick and merged (384-brick) pieces from 10 to 60 m
##     end on a real tile's ground, not in it or under it. A real tile, not one
##     wide box: its many small boxes are what let them through. None faster
##     than the city's debris either.
##   * slope: a piece sliding fast along a wall is not held by the look ahead.
##   * stale survey: a block shot at while its survey runs falls without the
##     bricks shot away, in as many pieces as it is then in.
##   * propped meanwhile: a block given a pillar while its survey runs stays:
##     the answer is of the ground as it was. (A hut half laid was let go.)
##   * mass: a piece weighs what its bricks do after a hit took some.
##   * undercut: ground dug from under a settled piece lets it fall, and the
##     piece lying on that one after it; a put-away piece dug under falls when
##     it is laid again; one left alone stays settled.
##   * cap: more loose blocks than MAX_FALLING: never more falling at once, and
##     all of them down in the end.
##   * saved in the air: a piece saved in mid-fall falls on once it is loaded.
##   * no collider: a piece falling onto ground whose collider is not built (a
##     cave far under the player) lies on it.
##   * lost: a piece under the bedrock is taken out, not moving forever.


class World extends Node3D:
	var sky_lit = null
	var wiring = null
	var gc: Node = null
	var near := true
	func terrain_edited(res: Dictionary) -> void: gc.queue(res)
	func hold_ground(_r, _lo, _hi, _who, _epoch := 0) -> void: pass
	func unhold_ground(_r, _who) -> void: pass
	func ground_ready(_r, _lo, _hi, _who) -> bool: return true
	func swap_ground(_r, _lo, _hi) -> void: pass
	func near_tile(_t: Vector2i) -> bool: return near
	func _eye_render() -> Vector3: return Vector3.ZERO


var failures := 0
var w: World
var gc: Node
var plate := 0.0
var stud := 0.0
var at := Vector3i.ZERO   ## a flat spot's corner: x, ground top plate, z
var ground: StaticBody3D


func _initialize() -> void:
	BrickTerrain.configure(424242)
	BrickTerrain.set_generator(1)
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_smooth_terrain(false)
	BrickTerrain.set_plate_steps(false)
	BrickTerrain.set_bond_top(true)
	plate = BrickWorld.get_plate_metres()
	stud = BrickWorld.get_stud_metres()
	w = World.new()
	root.add_child(w)
	gc = load("res://scripts/terrain/ground_collapse.gd").new()
	w.gc = gc
	w.add_child(gc)
	_run.call_deferred()


func _expect(ok: bool, what: String) -> void:
	print("  %s  %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		failures += 1


func _run() -> void:
	await process_frame
	gc.setup(w, StandardMaterial3D.new())
	gc._warm_frames = 0
	if _find_flat():
		await _check_drops()
		await _check_slope()
		await _check_stale()
		await _check_propped()
		await _check_mass()
		await _check_undercut()
		await _check_cap()
		await _check_saved_falling()
		await _check_no_collider()
		await _check_lost()
	else:
		_expect(false, "found a flat spot")
	gc.reset()
	BrickTerrain.clear_terrain_edits()
	print("[falling] %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures > 0 else 0)


func _top(x: int, z: int) -> int:
	var y := BrickTerrain.surface_plate(x, z) + 12
	while y > -400 and BrickTerrain.solid_at(x, y, z) == 0:
		y -= 1
	return y


## 16 x 16 studs of level ground in one tile, solid 30 plates down.
func _find_flat() -> bool:
	for tz in range(-20, 20):
		for tx in range(-20, 20):
			var x := tx * 32 + 8
			var z := tz * 32 + 8
			var y := _top(x, z)
			var ok := true
			for dz in 16:
				for dx in 16:
					if not ok or _top(x + dx, z + dz) != y:
						ok = false
						break
					for k in range(1, 30, 3):
						ok = ok and BrickTerrain.solid_at(x + dx, y - k, z + dz) != 0
			if ok:
				at = Vector3i(x, y, z)
				return true
	return false


func _tile_ground() -> void:
	if is_instance_valid(ground):
		ground.free()
	var tx := floori(at.x / 32.0)
	var tz := floori(at.z / 32.0)
	var boxes: PackedFloat32Array = BrickTerrain.build_tile(tx, tz)["boxes"]
	ground = StaticBody3D.new()
	ground.collision_layer = Layers.WORLD
	@warning_ignore("integer_division")
	BrickTerrain.add_boxes(ground.get_rid(), boxes, 0, boxes.size() / 6)
	w.add_child(ground)
	ground.position = Vector3(tx * 32 * stud, 0, tz * 32 * stud)


func _floor_y() -> float:
	return (at.y + 1) * plate


func _spot(dx := 0.0, up := 0.0, dz := 0.0) -> Vector3:
	return Vector3((at.x + dx) * stud, _floor_y() + up, (at.z + dz) * stud)


## A falling piece of 1x1 bricks, `dims` of them.
func _piece(corner: Vector3, dims: Vector3i) -> PlanetPieces.Piece:
	var c: int = gc.bricks.create_chunk(Vector3i.ZERO, Vector3i(dims.x, dims.y * 3, dims.z))
	gc.bricks.set_chunk_transform(c, Transform3D(Basis(), corner))
	var cells := PackedInt32Array()
	var archs := PackedInt32Array()
	var cols := PackedByteArray()
	for y in dims.y:
		for z in dims.z:
			for x in dims.x:
				cells.append_array([x, y * 3, z])
				archs.append(int(gc.palette["brick_1x1"]))
				cols.append(1)
	gc.bricks.place_blocks(c, Vector3i.ZERO, cells, archs, cols)
	gc.bricks.set_tension_per_stud(c, 1000.0)
	return gc.pieces.adopt(c, null)


func _clear_pieces() -> void:
	for p in gc.pieces.pieces.duplicate():
		gc._drop_piece(p)
	await physics_frame


## Waits (frames at 30 a second) till `done` or `seconds` of game time. The
## settle rule reads the wall clock, so it waits real time too.
func _until(done: Callable, seconds: float) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < seconds * 1000.0:
		if done.call():
			return true
		await physics_frame
		OS.delay_msec(2)
	return done.call()


func _check_drops() -> void:
	_tile_ground()
	await physics_frame
	await physics_frame
	var through := 0
	var n := 0
	var fastest := 0.0
	var detail := ""
	for dims: Vector3i in [Vector3i(1, 1, 1), Vector3i(4, 2, 4), Vector3i(8, 6, 8)]:
		for h: float in [10.0, 20.0, 40.0, 60.0]:
			var ps: Array = []
			for k in (40 if dims.x < 8 else 8):
				var p := _piece(_spot(6, h + k * 0.037, 6), dims)
				# They fall through each other, not the ground.
				p.body.collision_layer = 0
				p.body.collision_mask = Layers.WORLD
				ps.append(p)
			for t in 150:
				await physics_frame
				for p: PlanetPieces.Piece in ps:
					if is_instance_valid(p.body):
						fastest = maxf(fastest, -p.body.linear_velocity.y)
			# Where they END: one sinks into the ground for a tick as it
			# lands, and is pushed back out of the top.
			var under := 0
			for p: PlanetPieces.Piece in ps:
				if not is_instance_valid(p.body):
					continue
				# Of the bricks it still has: a broken piece keeps the frame
				# of the whole one.
				var mid := IslandManager.centre_of_mass(p.body) - _spot(6 + dims.x * 0.5, 0, 6 + dims.z * 0.5)
				if mid.y < 0.0 and Vector2(mid.x, mid.z).length() < 1.5:
					under += 1
			through += under
			n += ps.size()
			detail += " %d" % under
			await _clear_pieces()
	_expect(through == 0, "pieces dropped 10-60 m land on the ground (%d of %d ended in it or under it:%s)" % [through, n, detail])
	# ...by the collider, not picked up out of it by the no-collider rule.
	var caught: int = gc.get("caught") if gc.get("caught") != null else 0
	_expect(caught == 0, "none of them had to be laid there (%d)" % caught)
	_expect(fastest <= IslandManager.MAX_DEBRIS_SPEED + 1.0, "no piece faster than the city's debris (%.1f m/s)" % fastest)


## Down a steep plank at speed: what it loses is friction's, not the sweep's.
func _check_slope() -> void:
	var plank := StaticBody3D.new()
	plank.collision_layer = Layers.WORLD
	var mat := PhysicsMaterial.new()
	mat.friction = 0.0
	plank.physics_material_override = mat
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200, 2, 20)
	shape.shape = box
	plank.add_child(shape)
	w.add_child(plank)
	var tilt := Basis(Vector3.BACK, deg_to_rad(-40.0))
	plank.global_transform = Transform3D(tilt, Vector3(0, 500, 0))
	await physics_frame
	var p := _piece(plank.global_transform * Vector3(-80, 1.02, 0), Vector3i(4, 2, 4))
	p.body.global_transform = Transform3D(tilt, p.body.global_position)
	p.body.linear_velocity = tilt * Vector3(12, 0, 0)
	for t in 30:
		await physics_frame
	var along := p.body.linear_velocity.dot(tilt.x) if is_instance_valid(p.body) else 0.0
	_expect(along > 14.0, "a piece sliding down a slope keeps its speed (12 to %.1f m/s)" % along)
	plank.free()
	await _clear_pieces()


func _solid_in(lo: Vector3i, hi: Vector3i) -> int:
	var n := 0
	for y in range(lo.y, hi.y + 1):
		for z in range(lo.z, hi.z + 1):
			for x in range(lo.x, hi.x + 1):
				if BrickTerrain.solid_at(x, y, z) != 0:
					n += 1
	return n


func _check_stale() -> void:
	gc.set_process(false)
	var y := (floori(at.y / 3.0) + 12) * 3
	var lo := Vector3i(at.x, y, at.z)
	var hi := Vector3i(at.x + 7, y + 5, at.z + 3)
	gc.queue(BrickTerrain.fill_box(lo, hi, 2, true))
	gc._start_survey()
	# Shot after the survey read the block, before its answer is used: shot
	# while it ran, the worker may or may not have seen it.
	while not WorkerThreadPool.is_task_completed(gc._job):
		await process_frame
	var res: Dictionary = BrickTerrain.clear_runs(BrickTerrain.find_brick_cell(Vector3i(lo.x + 1, y + 1, lo.z + 1)).runs)
	var left := _solid_in(lo, hi)
	gc._land_survey()
	gc.queue(res)
	# Asked again till it is let go; the pieces' plates are counted as made.
	for t in 200:
		if not gc._waiting.is_empty() and gc._boxes.is_empty() and gc._job < 0:
			break
		if gc._job < 0 and not gc._boxes.is_empty():
			gc._start_survey()
		await process_frame
		OS.delay_msec(5)
		gc._land_survey()
	var plates := 0.0
	var parts := 0
	var whole := 0
	for q in gc._waiting:
		if q.kind == "piece":
			parts += 1
			plates += gc.bricks.get_chunk_mass(int(q.chunk)) / BrickPalette.MASS_PER_CELL
			whole += int(gc.bricks.get_components(int(q.chunk)).size() == 1)
	_expect(int(res.removed) > 0 and roundi(plates) == left and _solid_in(lo, hi) == 0,
			"a block shot at during its survey falls as what is left (%d plates left, %d fell)" % [left, roundi(plates)])
	_expect(parts > 0 and whole == parts, "each piece of it hangs together (%d of %d)" % [whole, parts])
	gc.set_process(true)
	await _until(func() -> bool: return gc._waiting.is_empty(), 5.0)
	await _clear_pieces()


func _check_propped() -> void:
	gc.set_process(false)
	var y := (floori(at.y / 3.0) + 6) * 3
	var lo := Vector3i(at.x + 4, y, at.z + 4)
	var hi := lo + Vector3i(3, 5, 3)
	gc.queue(BrickTerrain.fill_box(lo, hi, 2, true))
	gc._start_survey()
	while not WorkerThreadPool.is_task_completed(gc._job):
		await process_frame
	gc.queue(BrickTerrain.fill_box(Vector3i(lo.x, at.y + 1, lo.z), Vector3i(hi.x, y - 1, hi.z), 2, true))
	var whole := _solid_in(lo, hi)
	for t in 200:
		if gc._job < 0 and gc._boxes.is_empty():
			break
		if gc._job < 0:
			gc._start_survey()
		await process_frame
		OS.delay_msec(5)
		gc._land_survey()
	_expect(whole == 96 and _solid_in(lo, hi) == whole and gc._waiting.is_empty(),
			"a block propped up while its survey ran stays (%d of %d plates)" % [_solid_in(lo, hi), whole])
	BrickTerrain.fill_box(Vector3i(lo.x, at.y + 1, lo.z), hi, 0, false)
	gc._boxes.clear()
	gc.set_process(true)
	await _until(func() -> bool: return gc._waiting.is_empty(), 5.0)
	await _clear_pieces()


func _check_mass() -> void:
	var p := _piece(_spot(4, 300, 4), Vector3i(1, 12, 1))
	var before := p.body.mass
	var hit: Vector3 = gc.bricks.get_chunk_transform(p.chunk) * Vector3(stud * 0.5, plate * 7.5, stud * 0.5)
	gc.pieces.damage(p, hit, {"blast": false, "radius": 0.0, "hp": 1 << 20})
	var should: float = gc.bricks.get_chunk_mass(p.chunk) * IslandManager.MASS_SCALE
	_expect(should < before and absf(p.body.mass - should) < 0.01,
			"a piece shot in two weighs its own bricks (%.1f before, %.1f now, bricks %.1f)" % [before, p.body.mass, should])
	await _clear_pieces()


func _dig(lo: Vector3i, hi: Vector3i) -> void:
	var runs := PackedInt32Array()
	for z in range(lo.z, hi.z + 1):
		for x in range(lo.x, hi.x + 1):
			runs.append_array([x, z, lo.y, hi.y])
	var res: Dictionary = BrickTerrain.clear_runs(runs)
	_tile_ground()
	w.terrain_edited(res)


func _check_undercut() -> void:
	_tile_ground()
	var a := _piece(_spot(3, 0.01, 3), Vector3i(3, 2, 3))
	await _until(func() -> bool: return a.settled, 6.0)
	var b := _piece(_spot(3, 6 * plate + 0.03, 3), Vector3i(3, 2, 3))
	var c := _piece(_spot(12, 0.01, 12), Vector3i(3, 2, 3))
	await _until(func() -> bool: return b.settled and c.settled, 6.0)
	_expect(a.settled and b.settled and c.settled, "three pieces settled, one on another")
	var ya := a.body.global_position.y
	var yb := b.body.global_position.y
	var yc := c.body.global_position.y
	_dig(Vector3i(at.x + 1, at.y - 8, at.z + 1), Vector3i(at.x + 8, at.y, at.z + 8))
	await _until(func() -> bool: return ya - a.body.global_position.y > 0.9 and yb - b.body.global_position.y > 0.9 \
			and a.settled and b.settled, 8.0)
	_expect(ya - a.body.global_position.y > 0.9, "the ground dug from under it, a settled piece falls (%.2f m)" % (ya - a.body.global_position.y))
	_expect(yb - b.body.global_position.y > 0.9, "...and the piece on it after it (%.2f m)" % (yb - b.body.global_position.y))
	_expect(c.settled and absf(yc - c.body.global_position.y) < 0.02, "a piece away from the hole stays settled")
	# Put away, dug under, laid again.
	await _until(func() -> bool: return (gc.get("_undercut") as Array if gc.get("_undercut") != null else []).is_empty(), 3.0)
	w.near = false
	# One whose mesh is still being made waits a tend.
	await _until(func() -> bool: return gc.pieces.pieces.is_empty(), 5.0)
	var away: int = gc.dormant_count()
	# The two that fell may have broken to 3 bricks or fewer: deleted.
	_expect(away >= 1 and gc.pieces.pieces.is_empty(), "out of the near tiles they are put away (%d kept)" % away)
	_dig(Vector3i(at.x + 10, at.y - 8, at.z + 10), Vector3i(at.x + 15, at.y, at.z + 15))
	w.near = true
	gc._tend()
	var low := func() -> float:
		var y := INF
		for p in gc.pieces.pieces:
			if Vector2(p.body.global_position.x - c_xz.x, p.body.global_position.z - c_xz.y).length() < 1.5:
				y = p.body.global_position.y
		return y
	c_xz = Vector2(_spot(13.5).x, _spot(0, 0, 13.5).z)
	await _until(func() -> bool: return yc - low.call() > 0.9, 6.0)
	_expect(yc - low.call() > 0.9 and low.call() != INF, "a put-away piece dug under falls when laid again (%.2f m)" % (yc - low.call()))
	await _clear_pieces()


var c_xz := Vector2.ZERO


func _check_cap() -> void:
	BrickTerrain.clear_terrain_edits()
	_tile_ground()
	# 100 blocks in the air, a stud by two courses, three studs apart, their
	# edit one box.
	var y := (floori(at.y / 3.0) + 14) * 3
	var n := 0
	var res := {}
	var lo := Vector3i(at.x - 8, y, at.z - 8)
	var hi := lo
	for i in 100:
		@warning_ignore("integer_division")
		var c := lo + Vector3i((i % 10) * 3, 0, (i / 10) * 3)
		res = BrickTerrain.fill_box(c, c + Vector3i(0, 5, 0), 2, true)
		n += int(int(res.get("changed", 0)) > 0)
		hi = Vector3i(maxi(hi.x, c.x), y + 5, maxi(hi.z, c.z))
	var go0: int = gc.groups_let_go
	gc.queue({"box_lo": lo, "box_hi": hi, "tiles": res.tiles})
	var state := {"most": 0}
	await _until(func() -> bool:
			state.most = maxi(state.most, gc.pieces.moving() + gc._waiting.size())
			return gc.groups_let_go - go0 >= n and (gc.get("_later") as Array if gc.get("_later") != null else []).is_empty(), 25.0)
	_expect(n == 100 and gc.groups_let_go - go0 == n, "every loose block came down (%d of %d; %d surveys left some for later)" % [gc.groups_let_go - go0, n, int(gc.get("deferred")) if gc.get("deferred") != null else -1])
	_expect(state.most <= PlanetPieces.MAX_MOVING, "never more than %d falling at once (%d)" % [PlanetPieces.MAX_MOVING, state.most])
	await _until(func() -> bool: return gc._waiting.is_empty() and gc._job < 0, 5.0)
	await _clear_pieces()


func _check_saved_falling() -> void:
	BrickTerrain.clear_terrain_edits()
	_tile_ground()
	await physics_frame
	await physics_frame
	_piece(_spot(6, 15, 6), Vector3i(3, 2, 3))
	for t in 6:
		await physics_frame
	var saved: Array = bytes_to_var(var_to_bytes(gc.to_save()))
	gc.reset()
	await physics_frame
	gc.restore(saved)
	gc._tend()
	var ps: Array = gc.pieces.pieces
	var from: float = ps[0].body.global_position.y - _floor_y() if ps.size() == 1 else INF
	await _until(func() -> bool: return ps.size() == 1 and ps[0].settled \
			and ps[0].body.global_position.y - _floor_y() < 2.0, 6.0)
	var y: float = ps[0].body.global_position.y - _floor_y() if ps.size() >= 1 else INF
	_expect(from > 10.0 and from < 16.0 and y > 0.0 and y < 2.0,
			"a piece saved in mid-fall falls on when loaded (from %.1f m to %.2f m)" % [from, y])
	await _clear_pieces()


func _check_no_collider() -> void:
	BrickTerrain.clear_terrain_edits()
	ground.free()
	var p := _piece(_spot(6, 25, 6), Vector3i(2, 1, 2))
	await _until(func() -> bool: return p.settled or not is_instance_valid(p.body), 4.0)
	var y: float = p.body.global_position.y - _floor_y() if is_instance_valid(p.body) else -INF
	_expect(p.settled and absf(y - 0.21) < 0.1, "a piece falling onto ground with no collider lies on it (its middle %.2f m over it)" % y)
	await _clear_pieces()


func _check_lost() -> void:
	var p := _piece(Vector3(0, (BrickTerrain.get_bedrock_plate() - 60) * plate, 0), Vector3i(2, 2, 2))
	await _until(func() -> bool: return not gc.pieces.pieces.has(p), 3.0)
	_expect(not gc.pieces.pieces.has(p) and gc.pieces.moving() == 0, "a piece under the bedrock is taken out")
