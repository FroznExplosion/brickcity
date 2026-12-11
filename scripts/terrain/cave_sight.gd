class_name CaveSight
extends RefCounted

## CAVE SIGHT (Docs/TerrainVisibility.md 7): underground, only the deep
## sections (and fluid tiles) the eye can see are drawn.
##
## Two answers, both on a worker, never waited on (CLAUDE.md):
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
## The rays' answer stands while the eye is this close to where they started.
const RAY_MOVE_M := 1.5
## A new search after the eye moves or turns this far.
const RESEARCH_M := 0.4
const TURN_DEG := 3.0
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

var _task := -1
var _job: Array = []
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
var _have_rays := false
var _started_ms := -100000

## For the reports.
var searches := 0
var search_ms_sum := 0.0
var search_ms_worst := 0.0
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


## The world applied an answer, taking `ms` on the main thread.
func note_apply(ms: float) -> void:
	applied += 1
	apply_ms_sum += ms
	apply_ms_worst = maxf(apply_ms_worst, ms)
	last_apply_ms = ms
	last_apply_frame = Engine.get_process_frames()


static func cell_of(p: Vector3) -> Vector3i:
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	return Vector3i(floori(p.x / stud / CELL_STUDS), floori(p.y / plate / CELL_PLATES),
			floori(p.z / stud / CELL_STUDS))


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
	var changed := false
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		changed = _take(_job)
	var c := cell_of(eye)
	var m := 0
	if enabled and _have_every and absi(c.x - _cell.x) <= BLOCK and absi(c.y - _cell.y) <= BLOCK \
			and absi(c.z - _cell.z) <= BLOCK:
		m = 1
		if _have_rays and eye.distance_to(_ray_eye) <= RAY_MOVE_M and turned(_ray_basis, view) <= RAY_MARGIN_DEG:
			m = 2
	if m != mode:
		mode = m
		switches += 1
		changed = true
	if not enabled:
		_have_every = false
		_have_rays = false
		_every_dirty = true
		return changed
	if _task < 0:
		var now := Time.get_ticks_msec()
		var landed := dirty and now - _started_ms >= LANDED_WAIT_MS
		var need := not _have_rays or eye.distance_to(_ray_eye) > RESEARCH_M \
				or turned(_ray_basis, view) > TURN_DEG or landed or c != _cell
		if need:
			if landed or c != _cell or not _have_every:
				_every_dirty = true
			dirty = false
			_started_ms = now
			var look := -view.z
			_job = [eye, look, half + Vector2.ONE * RAY_MARGIN_DEG, radius, up, down, c, view, _every_dirty, null]
			_every_dirty = false
			_task = WorkerThreadPool.add_task(_run.bind(_job), false, "cave sight")
	return changed


static func _run(job: Array) -> void:
	var t0 := Time.get_ticks_usec()
	var every = null
	if job[8]:
		every = BrickTerrain.cave_sight(job[0], job[1], 180.0, job[3], job[4], job[5], BLOCK)
	var h: Vector2 = job[2]
	var rays := BrickTerrain.cave_rays(job[0], job[1], h.x, h.y, RAY_STEP_DEG, job[3], job[4], job[5])
	job[9] = [every, rays, float(Time.get_ticks_usec() - t0) / 1000.0]


func _take(job: Array) -> bool:
	if job[9] == null:
		return false
	var every = job[9][0]
	var rays: Dictionary = job[9][1]
	var ms := float(job[9][2])
	searches += 1
	search_ms_sum += ms
	search_ms_worst = maxf(search_ms_worst, ms)
	if every != null:
		_every = _keys((every as Dictionary).sections)
		_every_cols = every.cols
		_every_box = [int(every.tx0), int(every.tz0), int(every.sy0), int(every.nt), int(every.ns)]
		_cell = job[6]
		_have_every = true
		drawn_every = _every.size()
	_rays = _keys(rays.sections)
	_ray_cols = rays.cols
	_ray_box = [int(rays.tx0), int(rays.tz0), int(rays.sy0), int(rays.nt), int(rays.ns)]
	_ray_eye = job[0]
	_ray_basis = job[7]
	_have_rays = true
	drawn_rays = _rays.size()
	return true


static func _keys(secs: PackedInt32Array) -> Dictionary:
	var d := {}
	for i in range(0, secs.size(), 3):
		d[Vector3i(secs[i], secs[i + 1], secs[i + 2])] = true
	return d


static func _in_box(b: Array, k: Vector3i) -> bool:
	return k.x >= b[0] and k.x < b[0] + b[3] and k.z >= b[1] and k.z < b[1] + b[3] \
			and k.y >= b[2] and k.y < b[2] + b[4]


## Deep section k: drawn?
func seen(k: Vector3i) -> bool:
	if mode == 0:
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
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func report() -> String:
	return "cave sight: %s, %d searches (mean %.1f ms, worst %.1f ms on a worker), drawn %d by the rays, %d every way, %d switches; applied %d times (mean %.2f ms, worst %.2f ms on the main thread)" % [
			["everything", "every way", "rays"][mode], searches, search_ms_sum / maxf(1.0, float(searches)),
			search_ms_worst, drawn_rays, drawn_every, switches, applied, apply_ms_sum / maxf(1.0, float(applied)),
			apply_ms_worst]
