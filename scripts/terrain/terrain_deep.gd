class_name TerrainDeep
extends Node3D

## THE DEEP TIER (Docs/MineWorld.md 16): the underground under the surface
## tiles' floors, in SECTIONS -- a tile column's plates [sy, sy + 1) *
## DEEP_SECTION_PLATES, clipped to the bedrock below and the tile's floor
## (BrickTerrain.deep_top) above -- baked by BrickTerrain.build_section and
## drawn by TerrainTile, the surface tiles' own node (a section's result has
## the same keys: a mesh, colliders, no studs).
##
## Streamed round the EYE in 3D, and only while the eye is underground
## (`UNDER_PLATES` under the surface of its column): a player on the surface
## loads none, but for the sections under a cave mouth near them (`prefetch`). Never waits on a worker; a few node builds and a capped number
## of collider shapes a frame. `hold` (moving fast, MineWorld.md 14) starts no
## new bakes. A child of the mine world, so the origin shift moves it whole
## (MineWorld.md 15) and its colliders follow their nodes.

## Tiles round the eye's tile, and sections above and below the eye's.
@export var radius := 2
@export var up := 1
@export var down := 1
## Sections within this many tiles (and one section up or down) collide.
@export var collide_radius := 1
@export var max_in_flight := 4
@export var budget_ms := 1.5
## Collider shapes added a frame per section (TerrainTile.add_collision).
@export var shapes_per_frame := 48
## How far under its column's surface the eye must be for the tier to load.
const UNDER_PLATES := 30

var hold := false
## ENTRANCE PREFETCH (Docs/TerrainVisibility.md A1). Surface tiles keep only
## a skin of ground (BrickTerrain.set_skin_depth): the caves under a cave
## mouth are this tier's, and the depth trigger turns it on only 4.2 m in.
## So with the eye on the surface within ENTRANCE_M of a tile flagged "has
## an entrance" (`entrances`, TerrainStreamer's dictionary: tile -> its
## floor plate), the sections under it and its eight neighbours -- its
## floor's section and PREFETCH_DOWN under it -- load at low priority, and
## stay while it is near. Off: `-- --no-prefetch` in the mine world (A/B).
var prefetch := true
var entrances := {}
const ENTRANCE_M := 25.0
const PREFETCH_DOWN := 1
## Sections the prefetch wants now (nearest first), and as a set (kept by
## _drop while wanted); sections it started.
var _pre_want: Array[Vector3i] = []
var _pre_keys := {}
var prefetched := 0
var _pre_frame := -1000
var _pre_count := -1
var active := false
## THE DESIGN'S BIG HALLS (Docs/WorldDesigner.md 9): boxes, metres. A cave with
## an opening a ship goes through is looked into from far outside, and across
## from inside: its sections are drawn whenever the eye is within HALL_VIEW of
## it, over ground or under, past `radius` too.
var halls: Array[AABB] = []
const HALL_VIEW := 130.0
const HALL_SECTIONS := 420       ## at most, the nearest
var _hall_want: Array[Vector3i] = []
var _hall_keys := {}
var _hall_frame := -1000
var built := 0
var dropped := 0
var worst_ms := 0.0

var _material: Material = null
## Vector3i(tx, sy, tz) -> TerrainTile, or null for a section that owns no
## plates (above the floor, under the bedrock).
var _secs := {}
## Vector3i -> [task id, holder]
var _tasks := {}
var _dirty := {}
## Dirty by an edit's cells (refresh_box), not only its light: started first.
var _cells_dirty := {}
## In flight when an edit landed: baked again when it lands.
var _stale := {}
## Each section's edit generation (refresh_box counts it up), the generation
## each running bake and waiting swap was started at, and the one drawn: a
## falling piece's hold waits for its own clear to be drawn, not for every
## later edit to be (Docs/MineWorld.md 21).
var _gen := {}
var _swap_gen := {}
var drawn_gen := {}
var _centre := Vector3i(1 << 30, 0, 0)
var _want: Array[Vector3i] = []
var _collide_pending := {}
## Out of range since (msec), by section: a section goes only after LINGER_MS
## out of range, so an eye that jumps for a frame (a landing, a teleport)
## does not take the floor away.
var _out_since := {}
const LINGER_MS := 600
## REFRESHES SWAP TOGETHER, as the surface tiles' do (TerrainStreamer,
## Docs/MineWorld.md 20): a refreshed section is built hidden and collided
## (`_swaps`, key -> the new TerrainTile or null for none), and the sections
## one edit named (a batch) swap in one frame once all are built; a held
## section (hold_box, ground_collapse.gd) waits for its holder.
var _swaps := {}
var _batch_of := {}
var _holds := {}
## Holders' clears and waiting bakes' `clear_epoch`, by number
## (TerrainStreamer._before_holds).
var _hold_epoch := {}
var hold_older := "--hold-older" in OS.get_cmdline_user_args()
var _swap_epoch := {}
const BATCH_WAIT_MS := 300
## AN EDIT'S BAKE INTO THE SECTION DRAWN (Docs/HandoffEditCells.md 7, the
## tiles' 5b): a refresh of a drawn section is prepared on that section's
## own node (TerrainTile.prepare: its meshes made, not drawn; its changed
## collider regions' bodies built off the space), and at the swap -- the same
## batch, holds and drawn generation as before -- applied in one frame
## (TerrainTile.apply). No new node per edit. Off (`-- --deep-swap-nodes` in
## the mine world): a new hidden node swapped with the old one.
var in_place := false
## An edit's section bakes started at the edit, not at the next follow().
var start_at_edit := true
## LIGHT-ONLY REWRITES (Docs/HandoffEditCells.md 7, the tiles' 5c): a drawn
## section an edit named for its light alone (refresh_light_box, not
## refresh_box) is relit (BrickTerrain.relight_section: a bake from its kept
## regions) and, when only its light changed, written over in place at the
## swap (TerrainTile.apply_light: attribute streams, studs, overlay) -- no
## mesh made, no collider. Its geometry changed after all: drawn as an
## edit's refresh. Needs in_place. Off (`-- --deep-no-light-only`): baked
## and refreshed whole.
var light_only := false
## Keys whose waiting swap is a light rewrite: the relight's result.
var _light_swap := {}
var light_rewrites := 0
var light_rebaked := 0
var light_fell := {}
var _start_queued := false
## Keys whose waiting swap is in place (_swaps[k] is the drawn section).
var _inplace := {}
var refreshed_in_place := 0
## Bakes landed and their build_ms, summed (the cave-shot report).
var bakes_landed := 0
var bake_ms_sum := 0.0
var bake_ms_worst := 0.0
## An edit's section bakes over 30 ms: what they did (the cave-shot report).
var slow_bakes: Array[String] = []
## Frame numbers by section: its last bake started, landed, drawn (the
## cave-shot report's trace).
var trace := {}
## CAVE SIGHT (Docs/TerrainVisibility.md 7): which sections a line of sight
## can reach; the rest are hidden (`_hidden`), never their colliders. The mine
## world steps it after `follow` and calls apply_sight when it changed.
var sight := CaveSight.new()
var _hidden := {}
## Sections whose sight changed while out of view, shown or hidden a few a
## frame (sight_drain).
var _sight_wait := {}
const SIGHT_DRAIN := 64
var stale_trace := {}


func setup(material: Material) -> void:
	_material = material


func _exit_tree() -> void:
	# A worker still inside BrickTerrain when the scene goes crashed the
	# engine on the way out (TerrainStreamer._exit_tree): land every bake.
	for k in _tasks:
		WorkerThreadPool.wait_for_task_completion(_tasks[k][0])
	_tasks.clear()
	sight.finish()


## What cave sight says, onto every drawn section (a refresh waiting for its
## swap stays hidden until then; the swap asks again).
## Sections in view change at once; the rest wait in _sight_wait for
## sight_drain (a switch to "everything" turns ~600 back on: 8 ms in one frame).
func apply_sight() -> void:
	for k in _hidden.keys():
		if _secs.get(k) == null:
			_hidden.erase(k)
	for k in _secs:
		var t = _secs[k]
		if t == null:
			continue
		var unseen := not sight.seen(k)
		if unseen == _hidden.has(k):
			_sight_wait.erase(k)
		elif sight.in_view(k):
			_sight_wait.erase(k)
			_show_sec(k, t)
		else:
			_sight_wait[k] = true


## Each frame: queued sections that came into view at once, then up to `n`
## more. Returns how many it changed.
func sight_drain(n := SIGHT_DRAIN) -> int:
	if _sight_wait.is_empty():
		return 0
	var done := 0
	var left := n
	for k in _sight_wait.keys():
		var t = _secs.get(k)
		var now := sight.in_view(k)
		if t == null:
			_sight_wait.erase(k)
			continue
		if not now and left <= 0:
			continue
		_sight_wait.erase(k)
		if (not sight.seen(k)) != _hidden.has(k):
			_show_sec(k, t)
			done += 1
		if not now:
			left -= 1
	return done


func _show_sec(k: Vector3i, tile: TerrainTile) -> void:
	var shown := sight.seen(k)
	tile.visible = shown
	if shown:
		_hidden.erase(k)
	else:
		_hidden[k] = true


func hidden_count() -> int:
	return _hidden.size()


static func section_of(p: Vector3) -> Vector3i:
	var tile_m := float(BrickTerrain.get_tile_studs()) * BrickWorld.get_stud_metres()
	var yp := floori(p.y / BrickWorld.get_plate_metres())
	return Vector3i(floori(p.x / tile_m), floori(float(yp) / BrickTerrain.get_deep_section_plates()),
			floori(p.z / tile_m))


## Each frame, with the eye in the terrain frame.
func follow(eye: Vector3) -> void:
	var t0 := Time.get_ticks_usec()
	var stud := BrickWorld.get_stud_metres()
	var eye_p := floori(eye.y / BrickWorld.get_plate_metres())
	# Under the column's GENERATED surface: in a shaft the player dug, the
	# current surface is the shaft's bottom and the tier never came on.
	active = eye_p < BrickTerrain.generated_plate(floori(eye.x / stud), floori(eye.z / stud)) - UNDER_PLATES
	var c := section_of(eye)
	if c != _centre:
		_centre = c
		_plan()
	if not halls.is_empty():
		_plan_halls(eye)
	if not active:
		_plan_prefetch(eye)
	elif not _pre_keys.is_empty():
		_pre_want.clear()
		_pre_keys.clear()
	_land(t0)
	# A batch waiting on a straggler swaps once its wait is over.
	for k in _swaps.keys():
		if _swaps.has(k):
			_swap_batch(k)
	# Edits are rebuilt on the surface too: a section stays drawn after the
	# player climbs out, and a shot into it showed nothing till they went back
	# down. New sections load only underground.
	if not hold:
		_start()
	_drop()
	_collide(t0)
	worst_ms = maxf(worst_ms, float(Time.get_ticks_usec() - t0) / 1000.0)


func _plan() -> void:
	_want.clear()
	for dz in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			for dy in range(-down, up + 1):
				_want.append(_centre + Vector3i(dx, dy, dz))
	_want.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		return (a - _centre).length_squared() < (b - _centre).length_squared())
	_collide_pending.clear()
	for k in _secs:
		if _secs[k] != null and _near(k):
			_collide_pending[k] = true
	apply_reach()


## DRAW REACH. A section's studs, scatter and detail pieces (slopes, spikes,
## corners) are drawn only within their ranges (TerrainTile.STUD_RANGE,
## SCATTER_RANGE, DETAIL_KINDS times the Ground detail) of the node's middle,
## so a section further than that makes none of their nodes, and one that
## moves out of reach hands them back to the pool. Every section to the Cave
## view distance used to make them all: at 8, underground, ~14,000 nodes that
## were never drawn, which filled the engine's shader-instance buffer
## ("Too many instances using shader instance variables", 2026-12-03).
func apply_reach() -> void:
	for d in [_secs, _swaps]:
		for k in d:
			if d[k] != null and is_instance_valid(d[k]):
				_apply_reach(k, d[k])


func _apply_reach(k: Vector3i, tile: TerrainTile) -> void:
	var d := _reach_m(k)
	tile.set_studs_in_reach(d < TerrainTile.STUD_RANGE + TerrainTile.RANGE_FADE)
	var detail := 0.0
	for kind in TerrainTile.DETAIL_KINDS:
		detail = maxf(detail, float(TerrainTile.DETAIL_KINDS[kind][2]))
	var scatter := maxf(TerrainTile.SCATTER_RANGE, detail * TerrainTile.detail_scale)
	tile.set_scatter(d < scatter + TerrainTile.RANGE_FADE)


## The least distance from the eye's section to section k, box to box: a
## node's range is from the middle of what it draws, which can be anywhere in
## its section (a section clipped by the surface, a cave in one corner), and
## the eye anywhere in its own. Worked out again when the eye changes section.
func _reach_m(k: Vector3i) -> float:
	var tile_m := float(BrickTerrain.get_tile_studs()) * BrickWorld.get_stud_metres()
	var sec_m := float(BrickTerrain.get_deep_section_plates()) * BrickWorld.get_plate_metres()
	var dk := (k - _centre).abs()
	var v := Vector3(maxf(0.0, (dk.x - 1) * tile_m), maxf(0.0, (dk.y - 1) * sec_m),
			maxf(0.0, (dk.z - 1) * tile_m))
	return v.length()


func _near(k: Vector3i) -> bool:
	return absi(k.x - _centre.x) <= collide_radius and absi(k.z - _centre.z) <= collide_radius \
			and absi(k.y - _centre.y) <= 1


func _start() -> void:
	if not _start_edits():
		return
	var want := _want if active else _pre_want
	if not _hall_want.is_empty():
		want = want + _hall_want
	if want.is_empty():
		return
	var fresh := 0
	for k in _tasks:
		if not _secs.has(k):
			fresh += 1
	for k in want:
		if fresh >= max_in_flight:
			return
		if _tasks.has(k) or (_secs.has(k) and not _dirty.has(k)):
			continue
		_start_one(k)
		fresh += 1
		if not active:
			prefetched += 1


## The prefetch's sections (see `prefetch`), worked out again every few
## frames while the eye is on the surface, and whenever the entrances built
## change in number.
func _plan_halls(eye: Vector3) -> void:
	var f := Engine.get_process_frames()
	if f - _hall_frame < 20:
		return
	_hall_frame = f
	_hall_want.clear()
	_hall_keys.clear()
	for b in halls:
		if eye.distance_to(eye.clamp(b.position, b.end)) > HALL_VIEW:
			continue
		var lo := section_of(b.position)
		var hi := section_of(b.end)
		for y in range(lo.y, hi.y + 1):
			for tz in range(lo.z, hi.z + 1):
				for tx in range(lo.x, hi.x + 1):
					_hall_keys[Vector3i(tx, y, tz)] = true
	for k: Vector3i in _hall_keys:
		_hall_want.append(k)
	_hall_want.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		return (a - _centre).length_squared() < (b - _centre).length_squared())
	for k in _hall_want.slice(HALL_SECTIONS):
		_hall_keys.erase(k)
	_hall_want = _hall_want.slice(0, HALL_SECTIONS)


## How far a hall the eye is in goes on, metres (0: in none). In one there is no
## fade to black: all of it is drawn, and out of its opening the land and sea
## go on in daylight.
func hall_reach(eye: Vector3) -> float:
	var out := 0.0
	for b in halls:
		if b.grow(6.0).has_point(eye):
			var far := (eye - b.position).abs().max((eye - b.end).abs())
			out = maxf(out, far.length() + 25.0)
	return out


func _plan_prefetch(eye: Vector3) -> void:
	var f := Engine.get_process_frames()
	if f - _pre_frame < 10 and entrances.size() == _pre_count:
		return
	_pre_frame = f
	_pre_count = entrances.size()
	_pre_want.clear()
	_pre_keys.clear()
	if not prefetch or entrances.is_empty():
		return
	var tile_m := float(BrickTerrain.get_tile_studs()) * BrickWorld.get_stud_metres()
	var sec := BrickTerrain.get_deep_section_plates()
	var et := Vector2(eye.x, eye.z) / tile_m
	# Candidate tile -> the lowest floor of the entrances naming it.
	var cand := {}
	for t: Vector2i in entrances:
		var dx := maxf(0.0, maxf(float(t.x) - et.x, et.x - float(t.x + 1))) * tile_m
		var dz := maxf(0.0, maxf(float(t.y) - et.y, et.y - float(t.y + 1))) * tile_m
		if dx * dx + dz * dz > ENTRANCE_M * ENTRANCE_M:
			continue
		var fl := int(entrances[t])
		for oz in range(-1, 2):
			for ox in range(-1, 2):
				var n := Vector2i(t.x + ox, t.y + oz)
				cand[n] = mini(int(cand.get(n, fl)), fl)
	for t: Vector2i in cand:
		if absi(t.x - _centre.x) > radius or absi(t.y - _centre.z) > radius:
			continue
		var top_sy := floori(float(int(cand[t]) - 1) / sec)
		for sy in range(top_sy - PREFETCH_DOWN, top_sy + 1):
			var k := Vector3i(t.x, sy, t.y)
			_pre_want.append(k)
			_pre_keys[k] = true
	_pre_want.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		return (a - _centre).length_squared() < (b - _centre).length_squared())


func _start_deferred() -> void:
	_start_queued = false
	if not hold and is_inside_tree():
		_start_edits()


## Edits first, with EDIT_SLOTS more in flight than new sections may take
## (TerrainStreamer's rule, Docs/MineWorld.md 21): a hole in a cave wall
## does not wait behind the caves loading round it. False when the slots
## are full.
## The sections whose cells an edit changed (refresh_box) go before those
## named for their light alone (refresh_light_box): the hole is theirs.
func _start_edits() -> bool:
	var edits: Array[Vector3i] = []
	var later: Array[Vector3i] = []
	for k in _dirty:
		if _secs.has(k) and not _tasks.has(k):
			if _cells_dirty.has(k):
				edits.append(k)
			else:
				later.append(k)
	edits.append_array(later)
	for k in edits:
		if _tasks.size() >= max_in_flight + EDIT_SLOTS:
			return false
		_start_one(k)
	return true


## Edit bakes in flight past the new sections' max_in_flight: an edit names
## a section or two by its cells and a few more by its light (the
## streamer's EDIT_SLOTS is for tiles, 2).
const EDIT_SLOTS := 4


func _start_one(k: Vector3i) -> void:
	var holder := [{}]
	var task := -1
	var light := false
	if light_only and in_place and not _cells_dirty.has(k) and _secs.get(k) != null:
		# Named for its light alone: relit, its geometry kept.
		var layout: PackedInt32Array = (_secs[k] as TerrainTile).light_layout()
		if not layout.is_empty():
			light = true
			task = WorkerThreadPool.add_task(
				func() -> void: holder[0] = BrickTerrain.relight_section(k.x, k.y, k.z, layout),
				true, "deep section light")
	if not light:
		# A new section at low priority, a drawn one's rebake high (as the
		# streamer's tiles, Docs/MineWorld.md 26).
		var high := _secs.has(k) or not TerrainStreamer.low_priority_streaming
		task = WorkerThreadPool.add_task(
			func() -> void: holder[0] = BrickTerrain.build_section(k.x, k.y, k.z),
			high, "deep section")
	_tasks[k] = [task, holder, int(_gen.get(k, 0)), light]
	_dirty.erase(k)
	_cells_dirty.erase(k)
	trace[k] = [Engine.get_process_frames(), -1, -1]


func _land(t0: int) -> void:
	for k in _tasks.keys():
		if float(Time.get_ticks_usec() - t0) / 1000.0 >= budget_ms:
			return
		var job: Array = _tasks[k]
		if not WorkerThreadPool.is_task_completed(job[0]):
			continue
		WorkerThreadPool.wait_for_task_completion(job[0])
		_tasks.erase(k)
		var refresh := _secs.has(k)
		if _stale.has(k):
			# Edited while it baked: baked again. A refresh's older bake is
			# still swapped in (it has the edits before it started): thrown
			# away, sustained fire never let a cave wall's hole show.
			_stale.erase(k)
			_dirty[k] = true
			if not refresh:
				continue
		var data: Dictionary = job[1][0]
		var gen := int(job[2]) if job.size() > 2 else 0
		if job.size() > 3 and bool(job[3]):
			# A relight (light_only): its light-only result waits for the
			# swap; its bake (geometry changed) goes on as a refresh; a
			# fallback is baked whole.
			# (A refresh already prepared there carries older light: the
			# relight's own bake replaces it instead.)
			var prepared := _inplace.has(k) and not _light_swap.has(k)
			if data.has("attr_mesh") and _secs.get(k) != null and not prepared:
				if _swaps.has(k) and not _inplace.has(k) and _swaps[k] != null:
					(_swaps[k] as TerrainTile).recycle()
					(_swaps[k] as TerrainTile).queue_free()
				_swaps[k] = _secs[k]
				_inplace[k] = true
				_light_swap[k] = data
				_swap_gen[k] = gen
				_swap_epoch.erase(k)
				_swap_batch(k)
				continue
			if data.has("full"):
				if data.has("fallback_why"):
					var fw := String(data.fallback_why)
					light_fell[fw] = int(light_fell.get(fw, 0)) + 1
				else:
					light_rebaked += 1
				data = data.full
			else:
				var why := String(data.get("fallback", "?"))
				light_fell[why] = int(light_fell.get(why, 0)) + 1
				_dirty[k] = true
				_cells_dirty[k] = true
				continue
		bakes_landed += 1
		if trace.has(k):
			trace[k][1] = Engine.get_process_frames()
		bake_ms_sum += float(data.get("build_ms", 0.0))
		bake_ms_worst = maxf(bake_ms_worst, float(data.get("build_ms", 0.0)))
		if refresh and float(data.get("build_ms", 0.0)) > 30.0 and slow_bakes.size() < 8:
			var st: Dictionary = data.get("stage_ms", {})
			var parts: Array[String] = []
			for sk in st:
				if float(st[sk]) >= 1.0:
					parts.append("%s %.0f" % [sk, float(st[sk])])
			slow_bakes.append("%s %.0f ms (regions baked %d kept %d relit %d; %s)" % [k, float(data.build_ms),
					int(data.get("regions_baked", 0)), int(data.get("regions_kept", 0)), int(data.get("regions_relit", 0)),
					", ".join(parts)])
		var drawn: TerrainTile = _secs.get(k) if refresh else null
		if in_place and drawn != null and data.has("own_lo") \
				and not ((data.mesh as Array).is_empty() and (data.boxes as PackedFloat32Array).is_empty()):
			# A REFRESH IN PLACE: the section drawn takes the bake (its
			# collider regions that changed built now, off the space: ground
			# rebuilt under the player is never a frame without collision),
			# drawn at the swap with its batch.
			if _swaps.has(k) and not _inplace.has(k) and _swaps[k] != null:
				(_swaps[k] as TerrainTile).recycle()
				(_swaps[k] as TerrainTile).queue_free()
			if _near(k) and not drawn.has_collision():
				# Its collider still going in: finished now, from the boxes it
				# has, so the refresh's changed regions are built against it
				# and the swap never leaves the section without one.
				drawn.add_collision()
				_collide_pending.erase(k)
			_light_swap.erase(k)
			drawn.prepare(data)
			if _near(k):
				drawn.prepare_collision()
			_swaps[k] = drawn
			_inplace[k] = true
			_swap_gen[k] = gen
			_swap_epoch[k] = int(data.get("clear_epoch", 1 << 62))
			_swap_batch(k)
			continue
		var tile: TerrainTile = null
		if data.has("own_lo") and not ((data.mesh as Array).is_empty() and (data.boxes as PackedFloat32Array).is_empty()):
			tile = TerrainTile.new()
			tile.name = "Deep_%d_%d_%d" % [k.x, k.y, k.z]
			tile.phases = true
			add_child(tile)
			tile.build(k.x, k.z, _material, data)
			tile.set_casts_shadow(false)
			# Studs on its cave floors (Docs/MineWorld.md 20).
			tile.set_near(true)
			_apply_reach(k, tile)
			built += 1
		if refresh:
			# A refresh: hidden and collided now (ground just rebuilt under
			# the player must not go a frame without collision), swapped with
			# its batch.
			if _inplace.has(k):
				_inplace.erase(k)
				_light_swap.erase(k)
				if drawn != null:
					drawn.discard_prepared()
			elif _swaps.has(k) and _swaps[k] != null:
				(_swaps[k] as TerrainTile).recycle()
				(_swaps[k] as TerrainTile).queue_free()
			if tile != null:
				tile.visible = false
				# Unchanged collider regions keep the old section's bodies
				# (Docs/HandoffEditCells.md 1), taken at the swap.
				if _secs.get(k) != null:
					tile.adopt_from(_secs[k])
				if _near(k):
					tile.add_collision()
			_swaps[k] = tile
			_swap_gen[k] = gen
			_swap_epoch[k] = int(data.get("clear_epoch", 1 << 62))
			_swap_batch(k)
			continue
		_secs[k] = tile
		drawn_gen[k] = gen
		sight.note_landed(k)
		if tile != null:
			tile.add_instances()
			_show_sec(k, tile)
			if _near(k):
				_collide_pending[k] = true


func _collide(t0: int) -> void:
	for k in _collide_pending.keys():
		if float(Time.get_ticks_usec() - t0) / 1000.0 >= budget_ms:
			return
		var tile = _secs.get(k)
		if tile == null or not _near(k):
			_collide_pending.erase(k)
			continue
		if (tile as TerrainTile).add_collision(shapes_per_frame):
			_collide_pending.erase(k)


func _drop() -> void:
	var n := 0
	var now := Time.get_ticks_msec()
	for k in _secs.keys():
		if (absi(k.x - _centre.x) <= radius + 1 and absi(k.z - _centre.z) <= radius + 1 \
				and k.y >= _centre.y - down - 1 and k.y <= _centre.y + up + 1) or _pre_keys.has(k) or _hall_keys.has(k):
			_out_since.erase(k)
			continue
		if not _out_since.has(k):
			_out_since[k] = now
		if now - int(_out_since[k]) < LINGER_MS:
			continue
		_out_since.erase(k)
		var tile = _secs[k]
		_secs.erase(k)
		_hidden.erase(k)
		_dirty.erase(k)
		_cells_dirty.erase(k)
		trace.erase(k)
		stale_trace.erase(k)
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


## An edit's plate box (fill_box, clear_runs, carve: box_lo / box_hi, cells):
## the sections it touches are baked again, behind the drawn ones.
## `cut` (its `cut_boxes`, lo and hi, 6 ints each): where bricks it cut lie
## over a tile edge, past the margin -- the sections there draw them too, in a
## batch of their own (the edit's hole does not wait for them).
func refresh_box(lo: Vector3i, hi: Vector3i, cut := PackedInt32Array()) -> void:
	var keys := _box_keys(lo, hi)
	for k in keys:
		_cells_dirty[k] = true
	_refresh_keys(keys)
	var over := cut_keys(cut).filter(func(k: Vector3i) -> bool: return not keys.has(k))
	if not over.is_empty():
		for k in over:
			_cells_dirty[k] = true
		_refresh_keys(over)


## The plates whose light an edit changed (its `light_lo` / `light_hi`): the
## sections whose vertices read them. A vertex reads the light cells round a
## point half a cell out, and a behind vertex walks into its sample's margin
## first: 4 studs past a section's edge (light_name_cell's READ, as tiles are
## named) and 2 courses over and under it (Docs/HandoffEditCells.md 7: a cave
## shot 2 studs past a tile edge left the next section's light stale).
func refresh_light_box(lo: Vector3i, hi: Vector3i) -> void:
	_refresh_keys(_box_keys(lo, hi, LIGHT_READ, LIGHT_PLATES))


## One section baked again as an edit's are (swapped whole when it lands):
## the mine world's ring of behind faces (Docs/BrickOverlay.md 6b).
func rebake(k: Vector3i) -> void:
	_refresh_keys([k])


func _refresh_keys(keys: Array) -> void:
	var batch := {"keys": {}, "since": 0}
	for k in keys:
		if _tasks.has(k):
			_stale[k] = true
			stale_trace[k] = Engine.get_process_frames()
		elif _secs.has(k):
			_dirty[k] = true
		else:
			continue
		if _secs.has(k):
			_gen[k] = int(_gen.get(k, 0)) + 1
		if not _secs.has(k):
			continue   # a first bake: nothing to swap
		batch.keys[k] = true
		var old = _batch_of.get(k)
		if old != null and old != batch:
			for t in old.keys:
				batch.keys[t] = true
			# Its wait goes on from when it began: a new edit merged in every
			# few frames restarted it, so under fire a batch never stopped waiting.
			if int(old.since) > 0 and (int(batch.since) == 0 or int(old.since) < int(batch.since)):
				batch.since = old.since
	for t in batch.keys:
		_batch_of[t] = batch
	# The edit's bakes start in its own frame (Docs/HandoffEditCells.md 7, as
	# 5d for tiles), once, at the end of it (deferred): every edit of the
	# frame and both its boxes (cells and light) are in. Started at the next
	# follow() they landed a frame later; started at each refresh, the light
	# box's refresh made the box's bake stale. `start_at_edit` off: the next
	# follow() starts them.
	if start_at_edit and not _start_queued:
		_start_queued = true
		_start_deferred.call_deferred()


## The sections an edit's plate box touches: a face on a section's edge is
## decided by its neighbour, and its sample reads MARGIN (2) studs past its
## edge and a guard plate over and under it -- the studs clear_runs names
## tiles by. `m` / `my`: studs and plates out.
const EDIT_MARGIN := 2
const LIGHT_READ := 4
const LIGHT_PLATES := 6
func _box_keys(lo: Vector3i, hi: Vector3i, m := EDIT_MARGIN, my := 1) -> Array[Vector3i]:
	var tile := BrickTerrain.get_tile_studs()
	var sec := BrickTerrain.get_deep_section_plates()
	var a := Vector3i(floori(float(lo.x - m) / tile), floori(float(lo.y - my) / sec), floori(float(lo.z - m) / tile))
	var b := Vector3i(floori(float(hi.x + m) / tile), floori(float(hi.y + my) / sec), floori(float(hi.z + m) / tile))
	var out: Array[Vector3i] = []
	for z in range(a.z, b.z + 1):
		for y in range(a.y, b.y + 1):
			for x in range(a.x, b.x + 1):
				out.append(Vector3i(x, y, z))
	return out


## The sections holding an edit's `cut_boxes`.
func cut_keys(cut: PackedInt32Array) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	for i in range(0, cut.size() - 5, 6):
		for k in _box_keys(Vector3i(cut[i], cut[i + 1], cut[i + 2]), Vector3i(cut[i + 3], cut[i + 4], cut[i + 5]), 0):
			if not out.has(k):
				out.append(k)
	return out


## Hold the sections over an edit's box for `owner` (TerrainStreamer.hold_tiles).
func hold_box(lo: Vector3i, hi: Vector3i, who, epoch := 0) -> void:
	_hold_epoch[who] = epoch
	for k in _box_keys(lo, hi):
		if _secs.has(k):
			if not _holds.has(k):
				_holds[k] = {}
			# The generation its own clear is drawn at.
			_holds[k][who] = int(_gen.get(k, 0))


func unhold(who) -> void:
	_hold_epoch.erase(who)
	for k in _holds.keys():
		(_holds[k] as Dictionary).erase(who)
		if (_holds[k] as Dictionary).is_empty():
			_holds.erase(k)


## Could every refresh over the box, and the rest of each one's batch, swap
## now (holds by anyone but `who` aside)? Nothing waiting: true. An
## inactive tier still rebuilds its edits (follow).
func ready_box(lo: Vector3i, hi: Vector3i, who = null) -> bool:
	for k in _batch_keys(lo, hi):
		if not _sec_ready(k, who):
			return false
	return true


## Swap every batch over the box that is ready, now.
func swap_ready_box(lo: Vector3i, hi: Vector3i) -> void:
	for k in _batch_keys(lo, hi):
		if _swaps.has(k):
			_swap_batch(k, true)


func _batch_keys(lo: Vector3i, hi: Vector3i) -> Array:
	var out := {}
	for k in _box_keys(lo, hi):
		if not _secs.has(k):
			continue
		out[k] = true
		var b = _batch_of.get(k)
		if b != null:
			for t in b.keys:
				out[t] = true
	return out.keys()


func _held(k: Vector3i, who = null) -> bool:
	var h = _holds.get(k)
	if h == null:
		return false
	for o in h:
		if not TerrainStreamer._owns(o, who):
			return true
	return false


## Ready to swap: not held by others, and its waiting swap built (a newer
## edit's bake still coming does not stop it: it swaps after). For `who`'s
## own hold: its clear's generation drawn, or in the waiting swap.
func _sec_ready(k: Vector3i, who = null) -> bool:
	if not _secs.has(k):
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


## A held section whose waiting bake still has what it is held for.
func _before_holds(k: Vector3i) -> bool:
	return not hold_older and _swaps.has(k) \
			and TerrainStreamer.sampled_before(_holds.get(k), _hold_epoch, int(_swap_epoch.get(k, 1 << 62)))


func _swap_batch(k: Vector3i, force := false) -> void:
	var b = _batch_of.get(k)
	var keys: Array = b.keys.keys() if b != null else [k]
	var all := true
	var older := {}
	for t in keys:
		if _held(t):
			if not _before_holds(t):
				return
			older[t] = true
		elif not _sec_ready(t):
			all = false
	# `force` (a falling piece let go, its own ground ready): what is ready
	# swaps now, the rest when it is.
	if not all and not force:
		if b == null:
			return
		var now := Time.get_ticks_msec()
		if int(b.since) == 0:
			b.since = now
		if now - int(b.since) < BATCH_WAIT_MS:
			return
	for t in keys:
		if _swaps.has(t) and (older.has(t) or _sec_ready(t)):
			_swap_now(t)
			if b != null and _batch_of.get(t) == b and older.is_empty():
				_batch_of.erase(t)
	if all and b != null and older.is_empty():
		for t in keys:
			if _batch_of.get(t) == b:
				_batch_of.erase(t)


func _swap_now(k: Vector3i) -> void:
	_swap_epoch.erase(k)
	var tile = _swaps[k]
	if _light_swap.has(k):
		# Its light only (light_only): the geometry drawn is the same.
		var d: Dictionary = _light_swap[k]
		_light_swap.erase(k)
		_inplace.erase(k)
		_swaps.erase(k)
		var why := (tile as TerrainTile).apply_light(d) if tile != null and is_instance_valid(tile) else "gone"
		if why.is_empty():
			light_rewrites += 1
			drawn_gen[k] = int(_swap_gen.get(k, 0))
			_swap_gen.erase(k)
		else:
			# Not the geometry drawn: baked whole and drawn as a refresh.
			light_fell[why] = int(light_fell.get(why, 0)) + 1
			_swap_gen.erase(k)
			if not _tasks.has(k):
				_dirty[k] = true
				_cells_dirty[k] = true
		return
	_swaps.erase(k)
	drawn_gen[k] = int(_swap_gen.get(k, 0))
	_swap_gen.erase(k)
	if trace.has(k):
		trace[k][2] = Engine.get_process_frames()
	if _inplace.has(k):
		# In place (in_place): one frame, its meshes, studs and collider.
		_inplace.erase(k)
		if tile != null and is_instance_valid(tile):
			(tile as TerrainTile).apply()
			refreshed_in_place += 1
			# Its air changed: drawn until an answer that knew it.
			sight.note_landed(k)
			_show_sec(k, tile as TerrainTile)
			# Its collider was still being added when the bake came (or it
			# had none): added again from the new boxes.
			if _near(k) and not (tile as TerrainTile).has_collision():
				_collide_pending[k] = true
		return
	var old = _secs.get(k)
	if tile != null and old != null:
		(tile as TerrainTile).take_adopted(old)
	if old != null:
		(old as TerrainTile).recycle()
		(old as TerrainTile).queue_free()
	_secs[k] = tile
	sight.note_landed(k)
	_hidden.erase(k)
	if tile != null:
		(tile as TerrainTile).add_instances()
		_show_sec(k, tile)


func _drop_swap(k: Vector3i) -> void:
	if _swaps.has(k):
		var t = _swaps[k]
		if t != null and is_instance_valid(t):
			if _inplace.has(k):
				(t as TerrainTile).discard_prepared()   # the section drawn: only its refresh goes
			else:
				(t as TerrainTile).recycle()
				(t as TerrainTile).queue_free()
		_swaps.erase(k)
	_inplace.erase(k)
	_light_swap.erase(k)
	_swap_gen.erase(k)


func clear() -> void:
	for k in _tasks:
		WorkerThreadPool.wait_for_task_completion(_tasks[k][0])
	_tasks.clear()
	for k in _swaps.keys():
		_drop_swap(k)
	for k in _secs:
		if _secs[k] != null:
			(_secs[k] as TerrainTile).queue_free()
	_secs.clear()
	_hidden.clear()
	_sight_wait.clear()
	_batch_of.clear()
	_holds.clear()
	_dirty.clear()
	_cells_dirty.clear()
	trace.clear()
	stale_trace.clear()
	_stale.clear()
	_gen.clear()
	_swap_gen.clear()
	drawn_gen.clear()
	_collide_pending.clear()
	_centre = Vector3i(1 << 30, 0, 0)


func section_count() -> int:
	var n := 0
	for k in _secs:
		if _secs[k] != null:
			n += 1
	return n


func report() -> String:
	return "%s, %d sections drawn (%d known), %d baking, %d built, %d refreshed in place, %d light rewrites (%d baked, fell back %s), %d dropped, worst %.1f ms" % [
			"underground" if active else "off (on the surface)", section_count(), _secs.size(),
			_tasks.size(), built, refreshed_in_place, light_rewrites, light_rebaked, light_fell, dropped, worst_ms]
