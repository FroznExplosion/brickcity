class_name CaveSight
extends RefCounted

## CAVE SIGHT (Docs/TerrainVisibility.md 7): underground, only the deep
## sections (and fluid tiles) the eye can see are drawn.
##
## Two answers, each its own worker task, never waited on (CLAUDE.md); the
## rays split into RAY_BANDS bands of rows, one worker each, merged when all
## are done, so their answer lands in about a band's time:
##   * RAYS (BrickTerrain.cave_rays): a grid of rays, one a degree, over the
##     view and RAY_MARGIN_DEG more each way, each to its first solid brick;
##     the sections they hit, those within a few bricks, and those round the
##     eye. ~20 sections a view where the frustum keeps ~200 at Cave view 4
##     (cave_sight_probe: no hidden section hit by 37,000 random rays).
##   * EVERY WAY (BrickTerrain.cave_sight): a search through the face pairs
##     each 8-brick cell's air joins, never turning back -- every section any
##     line of sight from the eye's cells can reach. Conservative by
##     construction, and loose (~100 sections a view).
## The rays' answer is drawn while the view has turned less than its margin
## and the eye moved less than RAY_MOVE_M since that search; past that the
## every-way answer (a fast turn never shows a hole while the next search
## runs); and everything once the eye leaves the every-way search's start
## block (BLOCK cells round its eye) or the tier is off. A new search starts
## when the eye moves RESEARCH_M or turns TURN_DEG, or sections land (their
## air changed what is seen); the every-way search only when the eye changes
## cell or sections landed.

var enabled := true
## Degrees past the camera's view the rays cover, each way.
const RAY_MARGIN_DEG := 10.0
const RAY_STEP_DEG := 1.0
## AROUND (the default): the rays go every way, AROUND_STEP_DEG apart, so a
## turn never leaves their answer behind -- only moving RAY_MOVE_M does. A
## walk with sharp turns dropped the view-only rays' answer 120-150 times in
## 15 s (everything drawn until the next landed). cave_sight_probe: every
## way at 1.5 degrees, 0 of ~30,000 probe rays hit a hidden section, ~40
## sections drawn, ~4 ms of work (1 ms a band on 4 workers).
## -- --sight-rays=view: the view-only rays (A/B).
static var AROUND := true
const AROUND_STEP_DEG := 1.5
## The rays' answer stands while the eye is this close to where they started.
const RAY_MOVE_M := 1.5
## A moving eye: the rays are cast again from AHEAD_M along its way, and
## from AHEAD_M along the view's level forward when that points more than
## AHEAD_APART_DEG elsewhere (where a player walks after a turn), each stepped
## back to air if in rock, AHEAD_STEP_DEG apart, all drawn. An answer serves
## the eye for a while after its search: the cave walk's check caught one
## hiding the room round a corner the eye had walked 0.5 m towards
## (2026-12-15), and one hiding the floor past a corner the walker had just
## turned to (2026-12-16, Cave view 8). What a corner opens up is large; 3
## degrees find it.
const AHEAD_M := 0.75
const AHEAD_STEP_DEG := 3.0
const AHEAD_APART_DEG := 30.0
## -- --sight-ahead=0: no second pass (A/B).
static var AHEAD := true
## A new search after the eye moves or turns this far (machines with 8
## threads or fewer: 0.8 m and 5 degrees, half the searches; still inside
## RAY_MOVE_M and RAY_MARGIN_DEG, so the rays' answer stays in use).
static var RESEARCH_M := 0.4
static var TURN_DEG := 3.0
## Cells round the eye's the every-way search starts from (each 8 studs x 8 bricks).
const BLOCK := 1
const CELL_STUDS := 8
const CELL_PLATES := 24
## Sections landing start a new search at most this often.
const LANDED_WAIT_MS := 250

## 0 everything drawn, 1 the every-way answer, 2 the rays'.
var mode := 0
## Sections changed (landed, rebuilt) since the last search started.
var dirty := false
## Sections landed (built or rebuilt) since the rays' answer in use started,
## by the count of searches started when each landed: drawn until an answer
## from a search started after it lands. The search before counted them as
## air (a section not kept), its rays went through them, and its answer hid
## them -- the ground behind showed through until the next search (the cave
## walk's pop-in check, 2026-12-15).
var _landed := {}
var _searches_started := 0
## A gate holds the answer in use as it is (`step` does nothing): the cave
## walk's pop-in check (`--sight-shots`) pictures a walking frame's answer.
var frozen := false

## The rays run as one group task of RAY_BANDS bands of rows (one worker
## each); the every-way search as its own task, so the rays' answer never
## waits behind it (Cave view 8: rays ~6 ms of work, every way up to ~80).
## 4 bands with 12+ threads, 2 with 8, 1 with 4 or fewer (the pool has one
## worker a thread; -- --sight-threads=N plays a machine with N threads).
static var RAY_BANDS := 4
## Past the rays' answer (turned or moved past their reach before the next
## lands) everything is drawn; TerrainDeep shows the sections in view at once
## and the rest a few a frame. The every-way search used to fill that gap:
## at Cave view 8 it cost ~140-185 ms of worker time a second and saved no
## GPU the frustum did not (Docs/TerrainVisibility.md 7).
## -- --sight-fallback=every brings it back (A/B).
static var EVERY_WAY := false
static var _sized := false


## The machine's threads (or --sight-threads=N) set the bands and how often
## the rays search; once.
static func size_for_machine() -> void:
	if _sized:
		return
	_sized = true
	var threads := OS.get_processor_count()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--sight-threads="):
			threads = maxi(1, int(a.get_slice("=", 1)))
		if a == "--sight-fallback=every":
			EVERY_WAY = true
		if a == "--sight-rays=view":
			AROUND = false
		if a == "--sight-ahead=0":
			AHEAD = false
	RAY_BANDS = 4 if threads >= 12 else (2 if threads >= 8 else 1)
	if threads <= 8:
		RESEARCH_M = 0.8
		TURN_DEG = 5.0
var _ray_group := -1
var _ray_job: Array = []
var _rays_dirty := false
var _every_task := -1
var _every_job: Array = []
## The every-way answer and the cell its search started from.
var _every := {}
var _every_cols := PackedInt64Array()
var _every_box := [0, 0, 0, 0, 0]
var _cell := Vector3i(1 << 30, 0, 0)
var _have_every := false
var _every_dirty := true
## The rays' answer, where its eye was and how it looked.
var _rays := {}
var _ray_cols := PackedInt64Array()
var _ray_box := [0, 0, 0, 0, 0]
var _ray_eye := Vector3(INF, INF, INF)
var _ray_basis := Basis()
## The eye and view of the last step, for in_view.
var _view_eye := Vector3(INF, INF, INF)
var _view_fwd := Vector3.FORWARD
var _view_half := PI
var _have_rays := false
var _started_ms := -100000

## For the reports.
## From a search's start to the frame its answer was taken (wall time).
var ray_searches := 0
var ray_ms_sum := 0.0
var ray_ms_worst := 0.0
## The busiest band's own work, ms (what one worker spent).
var ray_band_worst := 0.0
var every_searches := 0
## Work on the workers (sum of the bands' own ms, the every-way search's),
## from the first search on: the CPU cave sight takes, waiting not counted.
var ray_work_ms := 0.0
var every_work_ms := 0.0
var _first_usec := 0
var every_ms_sum := 0.0
var every_ms_worst := 0.0
var drawn_rays := 0
var drawn_every := 0
var switches := 0
## Applying an answer (the world times TerrainDeep and MineWater's
## apply_sight): how often, its cost on the main thread, and the frame of
## the last (so a gate can tell a slow frame that applied one).
var applied := 0
var apply_ms_sum := 0.0
var apply_ms_worst := 0.0
var last_apply_ms := 0.0
var last_apply_frame := -10


## Deep section k landed (TerrainDeep): drawn until an answer that knew it.
func note_landed(k: Vector3i) -> void:
	dirty = true
	if enabled:
		_landed[k] = _searches_started


func landed_count() -> int:
	return _landed.size()


## The world applied an answer, taking `ms` on the main thread.
func note_apply(ms: float) -> void:
	applied += 1
	apply_ms_sum += ms
	apply_ms_worst = maxf(apply_ms_worst, ms)
	last_apply_ms = ms
	last_apply_frame = Engine.get_process_frames()


func _init() -> void:
	size_for_machine()


static func cell_of(p: Vector3) -> Vector3i:
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	return Vector3i(floori(p.x / stud / CELL_STUDS), floori(p.y / plate / CELL_PLATES),
			floori(p.z / stud / CELL_STUDS))


## The rays' answer still stands: the eye within RAY_MOVE_M of where they
## started and (view-only rays) the view within their margin.
func _rays_fresh(eye: Vector3, view: Basis) -> bool:
	return _have_rays and eye.distance_to(_ray_eye) <= RAY_MOVE_M \
			and (AROUND or turned(_ray_basis, view) <= RAY_MARGIN_DEG)


## How far the eye moved (m) and the view turned (degrees) since the rays'
## answer in use was searched (a gate's report; INF without one).
func ray_age(eye: Vector3, view: Basis) -> Vector2:
	if not _have_rays:
		return Vector2(INF, INF)
	return Vector2(eye.distance_to(_ray_eye), turned(_ray_basis, view))


## The camera's half field of view, degrees: x across, y up.
static func half_view(cam: Camera3D, aspect: float) -> Vector2:
	var t := tan(deg_to_rad(cam.fov * 0.5))
	var tv := t
	var th := t * aspect
	if cam.keep_aspect == Camera3D.KEEP_WIDTH:
		th = t
		tv = t / maxf(aspect, 0.01)
	return Vector2(rad_to_deg(atan(th)), rad_to_deg(atan(tv)))


## The angle, degrees, the view turned from `a` to `b` (any axis, roll too).
static func turned(a: Basis, b: Basis) -> float:
	var q := (b * a.inverse()).orthonormalized().get_rotation_quaternion()
	return rad_to_deg(2.0 * acos(clampf(absf(q.w), 0.0, 1.0)))


## Each frame, the eye and the camera's basis in the terrain frame. True when
## what is drawn changed (a search landed, or the answer in use switched).
func step(eye: Vector3, view: Basis, half: Vector2, radius: int, up: int, down: int) -> bool:
	if frozen:
		return false
	var changed := false
	if _ray_group >= 0 and WorkerThreadPool.is_group_task_completed(_ray_group):
		WorkerThreadPool.wait_for_group_task_completion(_ray_group)   # done: frees it
		_ray_group = -1
		changed = _take_rays(_ray_job) or changed
	if _every_task >= 0 and WorkerThreadPool.is_task_completed(_every_task):
		WorkerThreadPool.wait_for_task_completion(_every_task)   # done: frees it
		_every_task = -1
		changed = _take_every(_every_job) or changed
	_view_eye = eye
	_view_fwd = -view.z.normalized()
	_view_half = deg_to_rad(maxf(half.x, half.y) + RAY_MARGIN_DEG)
	var c := cell_of(eye)
	var m := 0
	if enabled and not EVERY_WAY and _rays_fresh(eye, view):
		m = 2
	elif enabled and _have_every and absi(c.x - _cell.x) <= BLOCK and absi(c.y - _cell.y) <= BLOCK \
			and absi(c.z - _cell.z) <= BLOCK:
		m = 1
		if _rays_fresh(eye, view):
			m = 2
	if m != mode:
		mode = m
		switches += 1
		changed = true
	if not enabled:
		_have_every = false
		_have_rays = false
		_every_dirty = true
		_landed.clear()
		return changed
	# Sections landing (their air changed what is seen): both answers again,
	# at most every LANDED_WAIT_MS.
	var now := Time.get_ticks_msec()
	if dirty and now - _started_ms >= LANDED_WAIT_MS:
		dirty = false
		_started_ms = now
		_rays_dirty = true
		_every_dirty = true
	if _ray_group < 0 and (_rays_dirty or not _have_rays or eye.distance_to(_ray_eye) > RESEARCH_M
			or (not AROUND and turned(_ray_basis, view) > TURN_DEG)):
		_rays_dirty = false
		if _first_usec == 0:
			_first_usec = Time.get_ticks_usec()
		var bands := []
		bands.resize(RAY_BANDS)
		var span := Vector2(180.0, 180.0) if AROUND else half + Vector2.ONE * RAY_MARGIN_DEG
		_searches_started += 1
		_ray_job = [eye, -view.z, span, radius, up, down, view, bands, Time.get_ticks_usec(), _searches_started,
				_ahead_eyes(eye, view) if AROUND and AHEAD else []]
		# High priority: a few ms of work that would otherwise queue behind the
		# section bakes (Cave view 8 walk: 5.5 ms of work answered in 38-158 ms).
		_ray_group = WorkerThreadPool.add_group_task(_run_band.bind(_ray_job), RAY_BANDS, -1, true,
				"cave sight rays")
	if EVERY_WAY and _every_task < 0 and (_every_dirty or not _have_every or c != _cell):
		_every_dirty = false
		_every_job = [eye, -view.z, radius, up, down, c, null, Time.get_ticks_usec()]
		_every_task = WorkerThreadPool.add_task(_run_every.bind(_every_job), false, "cave sight every way")
	return changed


## The eyes ahead (main thread, a few brick reads): AHEAD_M along the way
## since the last search, if the eye has moved; and AHEAD_M along the view's
## level forward unless that is within AHEAD_APART_DEG of the way.
func _ahead_eyes(eye: Vector3, view: Basis) -> Array:
	var out := []
	var way := Vector3.ZERO
	if _ray_eye.x != INF and (eye - _ray_eye).length() >= 0.1:
		way = (eye - _ray_eye).normalized()
		var p: Variant = _air_along(eye, way)
		if p != null:
			out.append(p)
	var fwd := Vector3(-view.z.x, 0.0, -view.z.z)
	if fwd.length() > 0.1:
		fwd = fwd.normalized()
		if way == Vector3.ZERO or rad_to_deg(fwd.angle_to(way)) > AHEAD_APART_DEG:
			var p: Variant = _air_along(eye, fwd)
			if p != null:
				out.append(p)
	return out


## The point AHEAD_M along dir from the eye, stepped back towards the eye
## while in rock; null when there is no air ahead.
static func _air_along(eye: Vector3, dir: Vector3) -> Variant:
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	for f in [1.0, 0.75, 0.5, 0.25]:
		var p: Vector3 = eye + dir * (AHEAD_M * f)
		if BrickTerrain.solid_at(floori(p.x / stud), floori(p.y / plate), floori(p.z / stud)) == 0:
			return p
	return null


## One band of the rays' rows, on a worker (the group task passes the band);
## and the same band from each eye ahead, drawn with it.
static func _run_band(band: int, job: Array) -> void:
	var h: Vector2 = job[2]
	var step_deg := AROUND_STEP_DEG if h.x >= 180.0 else RAY_STEP_DEG
	var r := BrickTerrain.cave_rays(job[0], job[1], h.x, h.y, step_deg, job[3], job[4], job[5],
			band, RAY_BANDS)
	for ahead in job[10]:
		var r2 := BrickTerrain.cave_rays(ahead, job[1], h.x, h.y, AHEAD_STEP_DEG, job[3], job[4], job[5],
				band, RAY_BANDS)
		var ps: PackedInt32Array = r.sections
		ps.append_array(r2.sections)
		r.sections = ps
		r.ms = float(r.ms) + float(r2.ms)
		# Its fluid cells, when its box is the eye's (the same tile and section).
		if int(r2.tx0) == int(r.tx0) and int(r2.tz0) == int(r.tz0) and int(r2.sy0) == int(r.sy0):
			var c: PackedInt64Array = r.cols
			var c2: PackedInt64Array = r2.cols
			for i in mini(c.size(), c2.size()):
				c[i] |= c2[i]
			r.cols = c
	(job[7] as Array)[band] = r   # each band its own slot


static func _run_every(job: Array) -> void:
	job[6] = BrickTerrain.cave_sight(job[0], job[1], 180.0, job[2], job[3], job[4], BLOCK)


## The bands, merged: a section any band drew, a fluid cell any band crossed.
func _take_rays(job: Array) -> bool:
	var bands: Array = job[7]
	var secs := {}
	var cols := PackedInt64Array()
	var box := []
	var work := 0.0
	for r in bands:
		if r == null:
			return false
		var d: Dictionary = r
		var ps: PackedInt32Array = d.sections
		for i in range(0, ps.size(), 3):
			secs[Vector3i(ps[i], ps[i + 1], ps[i + 2])] = true
		var pc: PackedInt64Array = d.cols
		if cols.is_empty():
			cols = pc
			box = [int(d.tx0), int(d.tz0), int(d.sy0), int(d.nt), int(d.ns)]
		else:
			for i in pc.size():
				cols[i] |= pc[i]
		work = maxf(work, float(d.ms))
		ray_work_ms += float(d.ms)
	var ms := (Time.get_ticks_usec() - int(job[8])) / 1000.0
	ray_searches += 1
	ray_ms_sum += ms
	ray_ms_worst = maxf(ray_ms_worst, ms)
	ray_band_worst = maxf(ray_band_worst, work)
	_rays = secs
	_ray_cols = cols
	_ray_box = box
	_ray_eye = job[0]
	_ray_basis = job[6]
	_have_rays = true
	drawn_rays = _rays.size()
	# Sections landed before this search started: it knew them.
	var gen := int(job[9])
	for k in _landed.keys():
		if int(_landed[k]) < gen:
			_landed.erase(k)
	return true


func _take_every(job: Array) -> bool:
	if job[6] == null:
		return false
	var every: Dictionary = job[6]
	var ms := (Time.get_ticks_usec() - int(job[7])) / 1000.0
	every_searches += 1
	every_ms_sum += ms
	every_ms_worst = maxf(every_ms_worst, ms)
	every_work_ms += float(every.ms)
	_every = _keys(every.sections)
	_every_cols = every.cols
	_every_box = [int(every.tx0), int(every.tz0), int(every.sy0), int(every.nt), int(every.ns)]
	_cell = job[5]
	_have_every = true
	drawn_every = _every.size()
	return true


static func _keys(secs: PackedInt32Array) -> Dictionary:
	var d := {}
	for i in range(0, secs.size(), 3):
		d[Vector3i(secs[i], secs[i + 1], secs[i + 2])] = true
	return d


static func _in_box(b: Array, k: Vector3i) -> bool:
	return k.x >= b[0] and k.x < b[0] + b[3] and k.z >= b[1] and k.z < b[1] + b[3] \
			and k.y >= b[2] and k.y < b[2] + b[4]


## Deep section k inside the camera's view (and RAY_MARGIN_DEG more) as of
## the last step: a cone round the view's widest half-angle, widened by the
## section's own reach. Changes to these are applied at once; the rest can
## wait a few frames (TerrainDeep.sight_drain).
func in_view(k: Vector3i) -> bool:
	if _view_eye.x == INF:
		return true
	var tile_m := float(BrickTerrain.get_tile_studs()) * BrickWorld.get_stud_metres()
	var sec_m := float(BrickTerrain.get_deep_section_plates()) * BrickWorld.get_plate_metres()
	var centre := Vector3((k.x + 0.5) * tile_m, (k.y + 0.5) * sec_m, (k.z + 0.5) * tile_m)
	var r := 0.5 * sqrt(2.0 * tile_m * tile_m + sec_m * sec_m)
	var to := centre - _view_eye
	var d := to.length()
	if d <= r:
		return true
	var ang := acos(clampf(to.dot(_view_fwd) / d, -1.0, 1.0))
	return ang <= _view_half + asin(clampf(r / d, 0.0, 1.0))


## Deep section k: drawn?
func seen(k: Vector3i) -> bool:
	if mode == 0 or _landed.has(k):
		return true
	var b: Array = _ray_box if mode == 2 else _every_box
	if not _in_box(b, k):
		return true
	return (_rays if mode == 2 else _every).has(k)


## A fluid tile (the deep tiles' grid, x and z) whose mesh spans heights
## [y_lo, y_hi] metres: drawn?
func fluid_seen(tile: Vector2i, y_lo: float, y_hi: float) -> bool:
	if mode == 0:
		return true
	var b: Array = _ray_box if mode == 2 else _every_box
	var i := tile.x - int(b[0])
	var j := tile.y - int(b[1])
	var nt := int(b[3])
	if i < 0 or j < 0 or i >= nt or j >= nt:
		return true
	var plate := BrickWorld.get_plate_metres()
	var per := _per_section()
	var lo := floori(y_lo / plate / CELL_PLATES) - int(b[2]) * per
	var hi := floori(y_hi / plate / CELL_PLATES) - int(b[2]) * per
	if lo < 0 or hi >= int(b[4]) * per:
		return true
	var bits := (_ray_cols if mode == 2 else _every_cols)[j * nt + i]
	var mask := ((1 << (hi - lo + 1)) - 1) << lo
	return (bits & mask) != 0


## Cells a section tall (4).
static func _per_section() -> int:
	@warning_ignore("integer_division")
	return BrickTerrain.get_deep_section_plates() / CELL_PLATES


## Leaving the tree: the search in flight finished (not during play).
func finish() -> void:
	if _ray_group >= 0:
		WorkerThreadPool.wait_for_group_task_completion(_ray_group)
		_ray_group = -1
	if _every_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_every_task)
		_every_task = -1


## Worker ms a second since the first search (rays, every way).
func work_per_s() -> Vector2:
	var secs := maxf(0.001, (Time.get_ticks_usec() - _first_usec) / 1e6) if _first_usec > 0 else 1.0
	return Vector2(ray_work_ms, every_work_ms) / secs


func report() -> String:
	var w := work_per_s()
	return "cave sight: %s; rays (%s) %d searches on %d workers (answer in mean %.1f ms, worst %.1f ms; a band's work worst %.1f ms), every way %d searches (mean %.1f ms, worst %.1f ms)%s; drawn %d by the rays, %d every way, %d switches; applied %d times (mean %.2f ms, worst %.2f ms on the main thread); workers' work %.0f ms a second (rays %.0f, every way %.0f; %.0f %% of one thread)" % [
			["everything", "every way", "rays"][mode], "every way" if AROUND else "the view", ray_searches, RAY_BANDS,
			ray_ms_sum / maxf(1.0, float(ray_searches)), ray_ms_worst, ray_band_worst,
			every_searches, every_ms_sum / maxf(1.0, float(every_searches)), every_ms_worst,
			"" if EVERY_WAY else " (off: everything drawn past the rays)",
			drawn_rays, drawn_every, switches, applied, apply_ms_sum / maxf(1.0, float(applied)),
			apply_ms_worst, w.x + w.y, w.x, w.y, (w.x + w.y) / 10.0]
