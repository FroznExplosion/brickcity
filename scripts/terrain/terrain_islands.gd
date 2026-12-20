class_name TerrainIslands
extends Node3D

## FLOATING ISLANDS AS THEIR OWN PIECE (Docs/TerrainGen2.md 18). With
## BrickTerrain.set_island_pieces on, a surface tile's bake (TerrainStreamer)
## holds only the ground; each tile's islands are a piece of their own --
## each column's plates from its lowest island plate up -- baked by
## BrickTerrain.build_island and drawn by TerrainTile, the tiles' own node.
##
## Streamed round the eye in their own, wider square (`radius` tiles; the
## ground's detailed tiles reach 3, the coarse tier past them draws no
## island), so islands are seen from further off. A tile with no island
## costs one cheap answer on a worker (BrickTerrain.island_window: the
## island spots, no noise) and is kept as "none" (null). Never waits on a
## worker; a few node builds a frame under `budget_ms`. Colliders within
## `collide_radius` tiles; studs, scatter and detail pieces in their ranges,
## as TerrainDeep's sections. A child of the mine world, so the origin shift
## moves it whole.
##
## Edits: the mine world hands it every edit's box (refresh_box, beside
## TerrainDeep's); a piece whose islands the box reaches is baked again,
## built hidden and swapped in whole. A falling piece's hold (hold_box,
## ground_collapse.gd) keeps the old piece drawn until the hold's own clear
## is in the waiting swap, as TerrainDeep does.

## Tiles round the eye's tile with their island pieces loaded (a square).
@export var radius := 10
## Pieces within this many tiles collide.
@export var collide_radius := 2
@export var max_in_flight := 3
@export var budget_ms := 1.0
## Collider shapes added a frame per piece (TerrainTile.add_collision).
@export var shapes_per_frame := 48
## An edit's box reaches this many studs past it (a sample's margin, 2).
const EDIT_MARGIN := 2
## A piece out of range goes after this long (a landing or a teleport's
## one-frame jump does not drop the islands).
const LINGER_MS := 600
## Edit bakes may take this many slots past max_in_flight.
const EDIT_SLOTS := 2
const BATCH_WAIT_MS := 300

## Moving fast (MineWorld.md 14): no new pieces started.
var hold := false
var built := 0
var dropped := 0
var worst_ms := 0.0
var bakes_landed := 0
var bake_ms_sum := 0.0

var _material: Material = null
## Vector2i tile -> TerrainTile, or null for a tile with no island.
var _pieces := {}
## Vector2i -> its island window (lowest island plate, highest bound).
var _windows := {}
## Vector2i -> [task id, holder, generation]
var _tasks := {}
var _dirty := {}
var _stale := {}
var _gen := {}
## Refreshes landed and waiting for their swap: key -> TerrainTile or null.
var _swaps := {}
var _swap_gen := {}
var drawn_gen := {}
var _holds := {}
var _batch_of := {}
var _centre := Vector2i(1 << 30, 0)
var _want: Array[Vector2i] = []
var _collide_pending := {}
var _out_since := {}


func setup(material: Material) -> void:
	_material = material


func _exit_tree() -> void:
	# A worker still inside BrickTerrain when the scene goes crashed the
	# engine on the way out (TerrainStreamer._exit_tree): land every bake.
	for k in _tasks:
		WorkerThreadPool.wait_for_task_completion(_tasks[k][0])
	_tasks.clear()


static func tile_of(p: Vector3) -> Vector2i:
	var tile_m := float(BrickTerrain.get_tile_studs()) * BrickWorld.get_stud_metres()
	return Vector2i(floori(p.x / tile_m), floori(p.z / tile_m))


## Each frame, with the eye in the terrain frame.
func follow(eye: Vector3) -> void:
	var t0 := Time.get_ticks_usec()
	var c := tile_of(eye)
	if c != _centre:
		_centre = c
		_plan()
	_land(t0)
	for k in _swaps.keys():
		if _swaps.has(k):
			_swap_batch(k)
	_start_edits()
	if not hold:
		_start()
	_drop()
	_collide(t0)
	worst_ms = maxf(worst_ms, float(Time.get_ticks_usec() - t0) / 1000.0)


func _plan() -> void:
	_want.clear()
	for dz in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			_want.append(_centre + Vector2i(dx, dz))
	_want.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return (a - _centre).length_squared() < (b - _centre).length_squared())
	_collide_pending.clear()
	for k in _pieces:
		if _pieces[k] != null and _near(k):
			_collide_pending[k] = true
	apply_reach()


## Studs, scatter and detail pieces only within their ranges of the eye's
## tile (TerrainDeep.apply_reach's rule).
func apply_reach() -> void:
	for d in [_pieces, _swaps]:
		for k in d:
			if d[k] != null and is_instance_valid(d[k]):
				_apply_reach(k, d[k])


func _apply_reach(k: Vector2i, tile: TerrainTile) -> void:
	var tile_m := float(BrickTerrain.get_tile_studs()) * BrickWorld.get_stud_metres()
	var dk := (k - _centre).abs()
	var d := Vector2(maxf(0.0, (dk.x - 1) * tile_m), maxf(0.0, (dk.y - 1) * tile_m)).length()
	tile.set_studs_in_reach(d < TerrainTile.STUD_RANGE + TerrainTile.RANGE_FADE)
	var detail := 0.0
	for kind in TerrainTile.DETAIL_KINDS:
		detail = maxf(detail, float(TerrainTile.DETAIL_KINDS[kind][2]))
	var scatter := maxf(TerrainTile.SCATTER_RANGE, detail * TerrainTile.detail_scale)
	tile.set_scatter(d < scatter + TerrainTile.RANGE_FADE)


func _near(k: Vector2i) -> bool:
	return absi(k.x - _centre.x) <= collide_radius and absi(k.y - _centre.y) <= collide_radius


func _start() -> void:
	var fresh := 0
	for k in _tasks:
		if not _pieces.has(k):
			fresh += 1
	for k in _want:
		if fresh >= max_in_flight:
			return
		if _tasks.has(k) or _pieces.has(k):
			continue
		_start_one(k)
		fresh += 1


## Edits first, with EDIT_SLOTS more in flight than new pieces may take.
func _start_edits() -> void:
	for k in _dirty.keys():
		if _tasks.size() >= max_in_flight + EDIT_SLOTS:
			return
		if _pieces.has(k) and not _tasks.has(k):
			_start_one(k)


func _start_one(k: Vector2i) -> void:
	var holder := [{}]
	# A tile with no island answers at once (island_window: no noise where no
	# island spot reaches it); one that has them bakes its piece.
	var task := WorkerThreadPool.add_task(func() -> void:
			var w := BrickTerrain.island_window(k.x, k.y)
			if w.y < w.x:
				holder[0] = {"none": true}
			else:
				var d := BrickTerrain.build_island(k.x, k.y)
				d["window"] = w
				holder[0] = d,
			_pieces.has(k), "island piece")
	_tasks[k] = [task, holder, int(_gen.get(k, 0))]
	_dirty.erase(k)


func _land(t0: int) -> void:
	for k in _tasks.keys():
		if float(Time.get_ticks_usec() - t0) / 1000.0 >= budget_ms:
			return
		var job: Array = _tasks[k]
		if not WorkerThreadPool.is_task_completed(job[0]):
			continue
		WorkerThreadPool.wait_for_task_completion(job[0])
		_tasks.erase(k)
		var refresh := _pieces.has(k)
		if _stale.has(k):
			# Edited while it baked: baked again (a refresh's older bake is
			# thrown away).
			_stale.erase(k)
			_dirty[k] = true
			continue
		var data: Dictionary = job[1][0]
		var gen := int(job[2])
		var tile: TerrainTile = null
		if not data.has("none") and not data.get("empty", false) \
				and not ((data.get("mesh", []) as Array).is_empty() and (data.get("boxes", PackedFloat32Array()) as PackedFloat32Array).is_empty()):
			_windows[k] = data.get("window", Vector2i(1, 0))
			bakes_landed += 1
			bake_ms_sum += float(data.get("build_ms", 0.0))
			tile = TerrainTile.new()
			tile.name = "Island_%d_%d" % [k.x, k.y]
			tile.phases = true
			add_child(tile)
			tile.build(k.x, k.y, _material, data)
			# Not in the sun's shadow map: the ground bakes its own sun
			# shadow (TerrainStreamer.shadow_radius 0), and the islands were
			# part of it before they were a piece.
			tile.set_casts_shadow(false)
			tile.set_near(true)
			_apply_reach(k, tile)
			built += 1
		if refresh:
			if _swaps.has(k) and _swaps[k] != null:
				(_swaps[k] as TerrainTile).recycle()
				(_swaps[k] as TerrainTile).queue_free()
			if tile != null:
				tile.visible = false
				if _pieces.get(k) != null:
					tile.adopt_from(_pieces[k])
				if _near(k):
					tile.add_collision()
			_swaps[k] = tile
			_swap_gen[k] = gen
			_swap_batch(k)
			continue
		_pieces[k] = tile
		drawn_gen[k] = gen
		if tile != null:
			tile.add_instances()
			if _near(k):
				_collide_pending[k] = true


func _collide(t0: int) -> void:
	for k in _collide_pending.keys():
		if float(Time.get_ticks_usec() - t0) / 1000.0 >= budget_ms:
			return
		var tile = _pieces.get(k)
		if tile == null or not _near(k):
			_collide_pending.erase(k)
			continue
		if (tile as TerrainTile).add_collision(shapes_per_frame):
			_collide_pending.erase(k)


func _drop() -> void:
	var n := 0
	var now := Time.get_ticks_msec()
	for k in _pieces.keys():
		if absi(k.x - _centre.x) <= radius + 1 and absi(k.y - _centre.y) <= radius + 1:
			_out_since.erase(k)
			continue
		if not _out_since.has(k):
			_out_since[k] = now
		if now - int(_out_since[k]) < LINGER_MS:
			continue
		_out_since.erase(k)
		var tile = _pieces[k]
		_pieces.erase(k)
		_windows.erase(k)
		_dirty.erase(k)
		_drop_swap(k)
		_batch_of.erase(k)
		_holds.erase(k)
		drawn_gen.erase(k)
		if tile != null:
			(tile as TerrainTile).recycle()
			(tile as TerrainTile).queue_free()
			dropped += 1
			n += 1
			if n >= 4:
				return


## An edit's plate box (fill_box, clear_runs, carve: box_lo / box_hi; or a
## light box): the island pieces whose plates it reaches are baked again.
func refresh_box(lo: Vector3i, hi: Vector3i) -> void:
	var batch := {"keys": {}, "since": 0}
	for k in _box_keys(lo, hi):
		if _tasks.has(k):
			_stale[k] = true
		elif _pieces.get(k) != null:
			_dirty[k] = true
		else:
			continue
		_gen[k] = int(_gen.get(k, 0)) + 1
		if _pieces.get(k) == null:
			continue
		batch.keys[k] = true
		var old = _batch_of.get(k)
		if old != null and old != batch:
			for t in old.keys:
				batch.keys[t] = true
			if int(old.since) > 0 and (int(batch.since) == 0 or int(old.since) < int(batch.since)):
				batch.since = old.since
	for t in batch.keys:
		_batch_of[t] = batch


## The pieces holding islands whose plates an edit's box reaches (a guard
## plate and the sample's margin out).
func _box_keys(lo: Vector3i, hi: Vector3i) -> Array[Vector2i]:
	var tile := BrickTerrain.get_tile_studs()
	var a := Vector2i(floori(float(lo.x - EDIT_MARGIN) / tile), floori(float(lo.z - EDIT_MARGIN) / tile))
	var b := Vector2i(floori(float(hi.x + EDIT_MARGIN) / tile), floori(float(hi.z + EDIT_MARGIN) / tile))
	var out: Array[Vector2i] = []
	for z in range(a.y, b.y + 1):
		for x in range(a.x, b.x + 1):
			var k := Vector2i(x, z)
			if not _pieces.has(k) and not _tasks.has(k):
				continue
			var w: Vector2i = _windows.get(k, Vector2i(-(1 << 30), 1 << 30))
			if _pieces.get(k) != null and hi.y + 1 < w.x:
				continue   # under its islands: the ground's
			out.append(k)
	return out


## Hold the pieces over an edit's box for `who` (TerrainDeep.hold_box).
func hold_box(lo: Vector3i, hi: Vector3i, who) -> void:
	for k in _box_keys(lo, hi):
		if _pieces.get(k) != null:
			if not _holds.has(k):
				_holds[k] = {}
			_holds[k][who] = int(_gen.get(k, 0))


func unhold(who) -> void:
	for k in _holds.keys():
		(_holds[k] as Dictionary).erase(who)
		if (_holds[k] as Dictionary).is_empty():
			_holds.erase(k)


func ready_box(lo: Vector3i, hi: Vector3i, who = null) -> bool:
	for k in _batch_keys(lo, hi):
		if not _piece_ready(k, who):
			return false
	return true


func swap_ready_box(lo: Vector3i, hi: Vector3i) -> void:
	for k in _batch_keys(lo, hi):
		if _swaps.has(k):
			_swap_batch(k, true)


func _batch_keys(lo: Vector3i, hi: Vector3i) -> Array:
	var out := {}
	for k in _box_keys(lo, hi):
		if _pieces.get(k) == null:
			continue
		out[k] = true
		var b = _batch_of.get(k)
		if b != null:
			for t in b.keys:
				out[t] = true
	return out.keys()


func _held(k: Vector2i, who = null) -> bool:
	var h = _holds.get(k)
	if h == null:
		return false
	for o in h:
		if not TerrainStreamer._owns(o, who):
			return true
	return false


func _piece_ready(k: Vector2i, who = null) -> bool:
	if _pieces.get(k) == null:
		return true
	if _held(k, who):
		return false
	var need := TerrainStreamer._own_need(_holds.get(k), who)
	if need >= 0:
		if int(drawn_gen.get(k, -1)) >= need:
			return true
		return _swaps.has(k) and int(_swap_gen.get(k, -1)) >= need
	if _swaps.has(k):
		return true
	return not _tasks.has(k) and not _dirty.has(k) and not _stale.has(k)


func _swap_batch(k: Vector2i, force := false) -> void:
	var b = _batch_of.get(k)
	var keys: Array = b.keys.keys() if b != null else [k]
	var all := true
	for t in keys:
		if _held(t):
			return
		if not _piece_ready(t):
			all = false
	if not all and not force:
		if b == null:
			return
		var now := Time.get_ticks_msec()
		if int(b.since) == 0:
			b.since = now
		if now - int(b.since) < BATCH_WAIT_MS:
			return
	for t in keys:
		if _swaps.has(t) and _piece_ready(t):
			_swap_now(t)
			if b != null and _batch_of.get(t) == b:
				_batch_of.erase(t)
	if all and b != null:
		for t in keys:
			if _batch_of.get(t) == b:
				_batch_of.erase(t)


func _swap_now(k: Vector2i) -> void:
	var tile = _swaps[k]
	_swaps.erase(k)
	drawn_gen[k] = int(_swap_gen.get(k, 0))
	_swap_gen.erase(k)
	var old = _pieces.get(k)
	if tile != null and old != null:
		(tile as TerrainTile).take_adopted(old)
	if old != null:
		(old as TerrainTile).recycle()
		(old as TerrainTile).queue_free()
	_pieces[k] = tile
	if tile != null:
		(tile as TerrainTile).visible = true
		(tile as TerrainTile).add_instances()


func _drop_swap(k: Vector2i) -> void:
	if _swaps.has(k):
		var t = _swaps[k]
		if t != null and is_instance_valid(t):
			(t as TerrainTile).recycle()
			(t as TerrainTile).queue_free()
		_swaps.erase(k)
	_swap_gen.erase(k)


func clear() -> void:
	for k in _tasks:
		WorkerThreadPool.wait_for_task_completion(_tasks[k][0])
	_tasks.clear()
	for k in _swaps.keys():
		_drop_swap(k)
	for k in _pieces:
		if _pieces[k] != null:
			(_pieces[k] as TerrainTile).queue_free()
	_pieces.clear()
	_windows.clear()
	_batch_of.clear()
	_holds.clear()
	_dirty.clear()
	_stale.clear()
	_gen.clear()
	drawn_gen.clear()
	_collide_pending.clear()
	_centre = Vector2i(1 << 30, 0)


## Is the island piece over the stud column (x, z) drawn? (TerrainTrees'
## isle_shown: a far island's trees wait for it.)
func drawn_at(x: int, z: int) -> bool:
	var ts := BrickTerrain.get_tile_studs()
	return _pieces.get(Vector2i(floori(float(x) / ts), floori(float(z) / ts))) != null


## Pieces drawn (tiles with islands) and tiles known.
func piece_count() -> int:
	var n := 0
	for k in _pieces:
		if _pieces[k] != null:
			n += 1
	return n


func pieces() -> Array:
	var out := []
	for k in _pieces:
		if _pieces[k] != null:
			out.append(_pieces[k])
	return out


func report() -> String:
	return "%d island pieces drawn (%d tiles known), %d baking, %d built, %d dropped, bake mean %.1f ms, worst frame %.1f ms" % [
			piece_count(), _pieces.size(), _tasks.size(), built, dropped,
			bake_ms_sum / maxf(1.0, float(bakes_landed)), worst_ms]
