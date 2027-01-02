extends RefCounted
## -- --gate=ramps (Docs/TerrainRegions.md 14.13): pictures of one hillside,
## for the ground's ramps on and off. Run it twice and compare:
##
##   godot --path . scenes/terrain_test.tscn -- --gate=ramps --seed=7
##   godot --path . scenes/terrain_test.tscn -- --gate=ramps --seed=7 --ramps
##
## The hillside is the same in both (found from the ground's heights, which
## ramps do not change): grass, 24 studs that climb 6 to 11 courses a course
## at a time, the straightest within 400 studs of the spawn. `--hill=x,z,dx,dz`
## names one instead. Four views: from the foot at eye height, close to the
## bricks, along the slope, and the whole hill from further back:
## user://dev/ramps_<view>_<before|after>.png. Prints the pieces laid round it.
##
## `--cost` (with --hill, --ramps or not): times instead of pictures. Flat out
## (vsync and the frame cap off) on the player's own video settings, in memory
## only: standing in each of the four views, a walk of 120 m up the hill's way
## at 8 m/s with the ground streaming in, and building 25 tiles from nothing.
## A run is one side only: run the two in turn, several times. Editor closed,
## nothing else running (CLAUDE.md).
##
## `--ab`: the same comparison inside ONE run, for a machine that will not stay
## quiet: ramps switched off, on, on, off ... with the ground built again each
## time, and a second timed on each side, so both have the same other load.
## `--feel` (Docs/TerrainGen2.md 33): the same views with one thing of the
## LIGHTING changed at a time -- as it is, the ground casting sun shadows,
## contact shade (SSAO), both -- to tell a lighting fault from the ground's own.
## ramps_feel_<view>_<hour>_<variant>_<tag>.png.
## `--ab=on`: on first. Compare p10 (a window's undisturbed frames; other load only adds time).

const LEN := 24
var _w: Node


func run(w: Node) -> void:
	_w = w
	_run.call_deferred()


func _run() -> void:
	var w := _w
	DirAccess.make_dir_recursive_absolute(UserPaths.DEV)
	var stud := BrickWorld.get_stud_metres()
	var vp := w.get_viewport()
	vp.scaling_3d_scale = 1.0
	vp.msaa_3d = Viewport.MSAA_4X
	vp.use_taa = false
	w._time = 0.40
	if "--contact" in OS.get_cmdline_user_args():
		LightRig.set_gi(LightRig.GI_SCREEN)   # the contact shade, as the player has it
	w.set_on_foot(false)
	w.view.process_mode = Node.PROCESS_MODE_DISABLED
	w.view.rig.visible = false
	if w.view.arms != null:
		w.view.arms.visible = false
	for n in w.get_tree().root.find_children("*", "CanvasLayer", true, false):
		(n as CanvasLayer).visible = false
	await w._frames(20)
	var e: Vector3 = w._eye()
	var hill := []
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--hill="):
			var q := a.trim_prefix("--hill=").split(",")
			hill = [Vector2i(int(q[0]), int(q[1])), Vector2i(int(q[2]), int(q[3]))]
	if hill.is_empty():
		hill = _find(Vector2i(floori(e.x / stud), floori(e.z / stud)))
	if hill.is_empty():
		print("[ramps] no hillside found")
		w.get_tree().quit(1)
		return
	var foot: Vector2i = hill[0]
	var up: Vector2i = hill[1]
	var tag := "after" if BrickTerrain.get_ramps() else "before"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--tag="):
			tag = a.trim_prefix("--tag=")   # the pictures' name, for other A/Bs
	print("[ramps] %s: --hill=%d,%d,%d,%d" % [tag, foot.x, foot.y, up.x, up.y])
	var side := Vector2i(up.y, up.x)
	var mid := foot + up * 12
	var ab := "--ab" in OS.get_cmdline_user_args() or "--ab=on" in OS.get_cmdline_user_args()
	var cost := "--cost" in OS.get_cmdline_user_args()
	if cost or ab:
		_flat_out()
	if "--feel" in OS.get_cmdline_user_args():
		await _feel(foot, up, tag)
		w.get_tree().quit()
		return
	if "--on-foot" in OS.get_cmdline_user_args():
		await _on_foot(foot, up)
		w.get_tree().quit()
		return
	# [name, eye column, metres over its ground, column looked at]
	var views := [["foot", foot - up * 8 + side * 3, 1.6, mid],
			["close", foot + up * 3, 1.5, foot + up * 9 + side * 3],
			["along", mid - side * 14, 2.2, mid + side * 6],
			["hill", foot - up * 26 + side * 12, 7.0, mid]]
	if "--wide" in OS.get_cmdline_user_args():   # the land, from a hilltop's height
		views = [["wide", foot - up * 50 + side * 20, 20.0, mid + up * 20], ["wideb", foot + up * 60, 14.0, foot + up * 60 + side * 60], views[0], views[3]]
	for v: Array in views:
		if ab:
			await _pairs(v[0], v[1], v[2], v[3])
		elif cost:
			await _stand(v[0], v[1], v[2], v[3], tag)
		else:
			await _view(v[0], v[1], v[2], v[3], tag)
	if ab:
		_tile_pairs(mid)
	elif cost:
		await _walk(foot, up, tag)
		_tiles(mid, tag)
	_count(mid, tag)
	_bumps(foot, tag)
	print("[ramps] done")
	w.get_tree().quit()


func _at(c: Vector2i, over: float) -> Vector3:
	var stud := BrickWorld.get_stud_metres()
	return Vector3((c.x + 0.5) * stud, _w._ground_m(c.x, c.y) + over, (c.y + 0.5) * stud)


func _view(name: String, from: Vector2i, over: float, to: Vector2i, tag: String) -> void:
	await _go(from, over, to, 300 if name == "hill" else 30)
	await _w._shot(UserPaths.DEV + "ramps_%s_%s.png" % [name, tag])


## The camera there, and everything round it loaded: at least `least` frames.
func _go(from: Vector2i, over: float, to: Vector2i, least: int) -> void:
	var w := _w
	var eye := _at(from, over)
	w._streamer.settle(Vector2(eye.x, eye.z))
	w._fly_to(eye - Vector3(0, 1.6, 0), Vector3(1, 0, 0))
	await w._frames(3)
	var dir: Vector3 = (_at(to, 0.3) - w._eye()).normalized()
	w._fly_to(eye - Vector3(0, 1.6, 0), Vector3(dir.x, 0, dir.z).normalized())
	w.walker.pitch = asin(clampf(dir.y, -1.0, 1.0))
	# Until the detail queue has stayed empty for 20 frames (ten seconds at
	# most); the wide view longer, for the trees, which stream in after.
	var still := 0
	for k in 600:
		await w._frames(1)
		still = still + 1 if TerrainTile.details_waiting() == 0 else 0
		if k >= least and still >= 20:
			break


# --- --cost -----------------------------------------------------------------

const STAND_S := 2.0
const SETTLE_S := 3.0
const WALK_S := 15.0
const WALK_MPS := 8.0


func _flat_out() -> void:
	print("[ramps-cost] the player's video settings: %s" % ", ".join(_w.use_user_video_settings()))
	var settings: Node = _w.get_node_or_null(^"/root/MenuSettings")
	if settings != null:
		settings.set_value(&"vsync", 0, false)      # in memory: never saved
		settings.set_value(&"max_fps", 0, false)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var vp: Viewport = _w.get_viewport()
	print("[ramps-cost] %s at render scale %.2f, msaa %d, debug build %s" % [
			vp.get_visible_rect().size, vp.scaling_3d_scale, vp.msaa_3d, OS.is_debug_build()])


func _seconds(s: float) -> void:
	await _w.get_tree().create_timer(s).timeout


## Frames for `s` seconds, `each` (seconds so far) called before every one.
func _time_frames(s: float, each: Callable) -> Dictionary:
	var clock := FrameClock.new()
	_w.add_child(clock)
	await _w._frames(3)
	var ms: Array[float] = []
	var gpu: Array[float] = []
	var t0 := Time.get_ticks_usec()
	var sum := {}
	while Time.get_ticks_usec() - t0 < s * 1e6:
		each.call((Time.get_ticks_usec() - t0) / 1e6)
		await _w._frames(1)
		ms.append(clock.last_ms)
		gpu.append(float(clock.last.gpu))
		for k in clock.last:
			sum[k] = float(sum.get(k, 0.0)) + float(clock.last[k])
	clock.queue_free()
	ms.sort()
	gpu.sort()
	var n := ms.size()
	var out := {"n": n, "p10": ms[int(n * 0.1)], "gpu10": gpu[int(n * 0.1)], "p50": ms[n >> 1], "p99": ms[int(n * 0.99)], "worst": ms[-1],
			"gpu50": gpu[n >> 1], "gpu99": gpu[int(n * 0.99)],
			"over": ms.filter(func(m: float) -> bool: return m > 16.7).size()}
	for k in ["process", "draw", "draws_k", "tris_M", "sh_draws_k", "sh_tris_M"]:
		out[k] = float(sum[k]) / n
	return out


func _say(what: String, tag: String, m: Dictionary) -> void:
	print("[ramps-cost] %s %s: n %d p50 %.3f p99 %.3f worst %.1f over16 %d | gpu50 %.3f gpu99 %.3f | process %.3f draw %.3f | draws_k %.3f tris_M %.4f sh_draws_k %.3f sh_tris_M %.4f" % [
			tag, what, m.n, m.p50, m.p99, m.worst, m.over, m.gpu50, m.gpu99, m.process, m.draw,
			m.draws_k, m.tris_M, m.sh_draws_k, m.sh_tris_M])


func _stand(name: String, from: Vector2i, over: float, to: Vector2i, tag: String) -> void:
	await _go(from, over, to, 30)
	await _seconds(SETTLE_S)
	_say(name, tag, await _time_frames(STAND_S, func(_t: float) -> void: pass))
	if name == "hill":
		print("[ramps-cost] %s memory: video_MB %.1f static_MB %.1f" % [tag,
				Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0,
				Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0])


## By the clock, not by the frame, so both sides cross the same ground in the
## same time. The height is smoothed: no jolt a step.
func _walk(foot: Vector2i, up: Vector2i, tag: String) -> void:
	await _go(foot, 1.6, foot + up * 12, 30)
	await _seconds(SETTLE_S)
	var stud := BrickWorld.get_stud_metres()
	var start := _at(foot, 0.0)
	var dir := Vector3(up.x, 0, up.y)
	var y := [start.y]
	_say("walk", tag, await _time_frames(WALK_S, func(t: float) -> void:
		var p := start + dir * WALK_MPS * t
		y[0] = lerpf(y[0], _w._ground_m(floori(p.x / stud), floori(p.z / stud)), 0.05)
		_w._fly_to(Vector3(p.x, y[0], p.z), dir)))


## Tiles from nothing, one after another on this thread (in play: on workers).
func _tiles(c: Vector2i, tag: String) -> void:
	var t: Vector2i = _w._tile_of(_at(c, 0.0))
	var runs: Array[float] = []
	for r in 5:
		BrickTerrain.clear_region_cache()
		var t0 := Time.get_ticks_usec()
		for z in range(-2, 3):
			for x in range(-2, 3):
				BrickTerrain.build_tile(t.x + x, t.y + z)
		runs.append((Time.get_ticks_usec() - t0) / 25000.0)
	runs.sort()
	print("[ramps-cost] %s tiles: ms_a_tile %.3f (of 5: %.3f to %.3f)" % [tag, runs[2], runs[0], runs[4]])


## `--ab=on` starts with ramps on: run both, so order is out of it too.
const AB := [false, true, true, false]


func _order() -> Array:
	return AB if not "--ab=on" in OS.get_cmdline_user_args() else AB.map(func(b: bool) -> bool: return not b)


## Ramps on or off, and every near tile laid again with it.
func _switch(on: bool) -> void:
	var st: Node = _w._streamer
	BrickTerrain.set_ramps(on)
	st.detail_radius = _w._detail_radius()
	st.invalidate(Rect2i(-100000, -100000, 200000, 200000))


func _pairs(name: String, from: Vector2i, over: float, to: Vector2i) -> void:
	var got := {false: [], true: []}
	for on: bool in _order():
		_switch(on)
		await _go(from, over, to, 30)
		await _seconds(0.4)
		var m := await _time_frames(1.0, func(_t: float) -> void: pass)
		got[on].append(m)
	for k in ["p10", "p50", "gpu10", "gpu50", "process", "draw", "draws_k", "tris_M"]:
		var line := ""
		for on: bool in [false, true]:
			line += " %s" % ("on" if on else "off")
			for m: Dictionary in got[on]:
				line += " %.3f" % m[k]
		print("[ramps-ab] %s %s:%s" % [name, k, line])


func _tile_pairs(c: Vector2i) -> void:
	var t: Vector2i = _w._tile_of(_at(c, 0.0))
	var got := {false: "", true: ""}
	for on: bool in _order():
		BrickTerrain.set_ramps(on)
		BrickTerrain.clear_region_cache()
		# The first tile pays for the columns' caches: not timed.
		BrickTerrain.build_tile(t.x - 3, t.y)
		var t0 := Time.get_ticks_usec()
		for z in range(-2, 3):
			for x in range(-2, 3):
				BrickTerrain.build_tile(t.x + x, t.y + z)
		got[on] += " %.3f" % ((Time.get_ticks_usec() - t0) / 25000.0)
	print("[ramps-ab] tiles ms: off%s on%s" % [got[false], got[true]])


## [foot column, direction up], or [].
func _find(c0: Vector2i) -> Array:
	var grass := Array(BrickTerrain.material_names()).find("grass")
	var best := []
	var best_s := -INF
	for z in range(c0.y - 400, c0.y + 400, 12):
		for x in range(c0.x - 400, c0.x + 400, 12):
			var h0 := BrickTerrain.surface_plate(x, z)
			for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				# Cheap first: the ends' difference.
				var rise := BrickTerrain.surface_plate(x + d.x * LEN, z + d.y * LEN) - h0
				if rise < 18 or rise > 33:
					continue
				var s := _score(Vector2i(x, z), d, grass)
				if s > best_s:
					best_s = s
					best = [Vector2i(x, z), d]
	return best


## How even a climb: single-course steps up count for it, all else against.
func _score(c: Vector2i, d: Vector2i, grass: int) -> float:
	var s := 0.0
	var side := Vector2i(d.y, d.x)
	for lane: int in [-8, -4, 0, 4, 8]:
		var p := c + side * lane
		var h := BrickTerrain.surface_plate(p.x, p.y)
		if BrickTerrain.solid_at(p.x, h, p.y) != grass:
			return -INF
		for k in range(1, LEN + 1):
			var h1 := BrickTerrain.surface_plate(p.x + d.x * k, p.y + d.y * k)
			s += 1.0 if h1 - h == 3 else (0.0 if h1 == h else -2.0)
			h = h1
	return s


## `--on-foot`: the player walked 12 s up the hill's way and 12 s across it by
## the real controls, the camera and the feet each drawn frame (StepEase,
## Docs/TerrainGen2.md 32): how fast each goes up and down.
func _on_foot(foot: Vector2i, up: Vector2i) -> void:
	var w := _w
	w.player.drive_uncaptured = true
	for d: Vector2i in [up, Vector2i(up.y, up.x)]:
		var at := _at(foot, 0.1)
		w._streamer.settle(Vector2(at.x, at.z))
		w._fly_to(at, Vector3(d.x, 0, d.y))
		w.set_on_foot(true, at)
		await _seconds(1.5)
		Input.action_press(&"move_forward")
		var cam: Camera3D = w.get_viewport().get_camera_3d()
		var eye: Array[float] = []
		var feet: Array[float] = []
		var t0 := Time.get_ticks_usec()
		var was := t0
		var ey := cam.global_position.y
		var fy: float = w.pawn.feet_interpolated().y
		var from: Vector3 = w.pawn.feet()
		while Time.get_ticks_usec() - t0 < 12e6:
			await RenderingServer.frame_pre_draw   # the camera and the feet of one frame
			var now := Time.get_ticks_usec()
			var dt := (now - was) / 1e6
			was = now
			eye.append(absf(cam.global_position.y - ey) / dt)
			feet.append(absf(w.pawn.feet_interpolated().y - fy) / dt)
			ey = cam.global_position.y
			fy = w.pawn.feet_interpolated().y
		Input.action_release(&"move_forward")
		eye.sort()
		feet.sort()
		var n := eye.size()
		print("[on-foot] %s: %.1f m in 12 s, %d frames; up-and-down speed m/s: feet p99 %.1f most %.1f, eye p99 %.1f most %.1f" % [
				d, w.pawn.feet().distance_to(from), n, feet[int(n * 0.99)], feet[-1], eye[int(n * 0.99)], eye[-1]])


## How bumpy the land is, over 256 x 256 studs round `c`: the share of
## neighbouring columns on different heights; columns standing over, or sunk
## under, three or four of their neighbours; and walking straight across it,
## how often a step up is undone within 3 studs (or a step down), in 10 m.
func _bumps(c: Vector2i, tag: String) -> void:
	const N := 256
	var h := PackedInt32Array()
	h.resize(N * N)
	for z in N:
		for x in N:
			h[x + N * z] = BrickTerrain.surface_plate(c.x + x - N / 2, c.y + z - N / 2)
	var steps := 0
	var pairs := 0
	var lone := 0
	var undone := 0
	# The land from above, 3 pixels a column: light by height (a course each
	# way is a shade), red where a step is undone.
	var img := Image.create(N * 3, N * 3, false, Image.FORMAT_RGB8)
	for z in N:
		for x in N:
			@warning_ignore("integer_division")
			var shade := 0.35 + 0.1 * posmod(h[x + N * z] / 3, 6)
			img.fill_rect(Rect2i(x * 3, z * 3, 3, 3), Color(shade, shade, shade))
	for z in range(1, N - 1):
		for x in range(1, N - 1):
			var i := x + N * z
			var over := 0
			var under := 0
			for j: int in [i - 1, i + 1, i - N, i + N]:
				over += int(h[i] > h[j])
				under += int(h[i] < h[j])
			lone += int(over >= 3 or under >= 3)
			for d: int in [1, N]:
				pairs += 1
				if h[i + d] == h[i]:
					continue
				steps += 1
				for k in range(2, 5):
					if (x if d == 1 else z) + k >= N:
						break
					if (h[i + d * k] - h[i + d]) * (h[i + d] - h[i]) < 0:
						undone += 1
						img.fill_rect(Rect2i(x * 3, z * 3, 3, 3), Color.RED)
						break
	img.save_png(UserPaths.DEV + "ramps_bumps_%s.png" % tag)
	# THE TREADS' LENGTHS (TerrainGen2.md 34): level runs between two steps the
	# same way. An even hillside's are all alike (a contour map); spread over
	# mean says how alike.
	var treads := PackedFloat32Array()
	for z in N:
		var last := -1
		var way := 0
		for x in range(1, N):
			var d := h[x + N * z] - h[x - 1 + N * z]
			if d != 0:
				if last >= 0 and signi(d) == way:
					treads.append(x - last)
				last = x
				way = signi(d)
	var mean := 0.0
	for v in treads:
		mean += v / treads.size()
	var spread := 0.0
	for v in treads:
		spread += (v - mean) * (v - mean) / treads.size()
	print("[bumps] level runs between steps: %.1f studs on average, spread %.2f of that" % [mean, sqrt(spread) / maxf(mean, 0.01)])
	var tens := pairs * BrickWorld.get_stud_metres() / 10.0
	print("[bumps] neighbours on different heights %.1f %%; lone columns %.2f %%; a step undone within 3 studs %.2f times in 10 m (of %.2f steps)" % [
			100.0 * steps / pairs, 100.0 * lone / ((N - 2) * (N - 2)), undone / tens, steps / tens])


func _count(c: Vector2i, tag: String) -> void:
	var tile: Vector2i = _w._tile_of(_at(c, 0.0))
	var t0 := Time.get_ticks_usec()
	var d: Dictionary = BrickTerrain.build_tile(tile.x, tile.y)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	var stride := int(d.get("stud_stride", 16))
	var line := ""
	for kind in TerrainTile.LAYERS:
		@warning_ignore("integer_division")
		var n := (d.get(TerrainTile.LAYERS[kind][0], PackedFloat32Array()) as PackedFloat32Array).size() / stride
		if n > 0:
			line += "%s %d  " % [kind, n]
	# The studs left showing, over the 5 x 5 tiles round the hill, and that
	# none is under a ramp, its own tile's or the next one's: it would show
	# through the front of a deep one.
	var studs := 0
	var at := {}      # cell -> the stud's height
	var under := {}   # cell -> the ramp's foot
	var stud := BrickWorld.get_stud_metres()
	for z in range(-2, 3):
		for x in range(-2, 3):
			var t: Dictionary = BrickTerrain.build_tile(tile.x + x, tile.y + z)
			var org := Vector2i(tile.x + x, tile.y + z) * BrickTerrain.get_tile_studs()
			var step := int(t.get("stud_stride", 16))
			var b: PackedFloat32Array = t.get("studs", PackedFloat32Array())
			for i in range(0, b.size(), step):
				studs += 1
				at[org + Vector2i(floori(b[i + 3] / stud), floori(b[i + 11] / stud))] = b[i + 7]
			for kind: String in TerrainTile.RAMP_LAYERS:
				var id: PackedStringArray = (TerrainTile.RAMP_LAYERS[kind][1] as String).split("_")
				b = t.get(TerrainTile.RAMP_LAYERS[kind][0], PackedFloat32Array())
				for i in range(0, b.size(), step):
					var o := Vector3(b[i + 3], b[i + 7], b[i + 11])
					var xn := Vector3(b[i], b[i + 4], b[i + 8]).normalized() * stud
					var zn := Vector3(b[i + 2], b[i + 6], b[i + 10]).normalized() * stud
					for q in int(id[1]):
						for k in (int(id[1]) if id[0] == "rampout" else 1):
							var p := o + zn * (q + 0.5) + (xn * (k + 0.5) if id[0] == "rampout" else Vector3.ZERO)
							under[org + Vector2i(floori(p.x / stud), floori(p.z / stud))] = o.y
	var bad := 0
	for cell: Vector2i in under:
		if at.has(cell) and absf(float(at[cell]) - float(under[cell])) < 0.1:
			bad += 1
	print("[ramps] %s: %d cells under ramps, %d of them with a stud: %s" % [tag, under.size(), bad,
			"PASS" if bad == 0 else "FAIL"])
	@warning_ignore("integer_division")
	print("[ramps] %s: %d studs on 25 tiles, %d on the hill's" % [tag, studs,
			(d.get("studs", PackedFloat32Array()) as PackedFloat32Array).size() / stride])
	print("[ramps] %s, tile %s (%.1f ms): %s" % [tag, tile, ms, line])


# --- --feel -----------------------------------------------------------------

func _feel(foot: Vector2i, up: Vector2i, tag: String) -> void:
	var w := _w
	var side := Vector2i(up.y, up.x)
	var mid := foot + up * 12
	var sun: DirectionalLight3D = w._rig.sun
	var bias := [sun.shadow_normal_bias, sun.shadow_bias]
	for v: Array in [["hill", foot - up * 26 + side * 12, 7.0, mid], ["foot", foot - up * 8 + side * 3, 1.6, mid]]:
		for hour: float in [0.40, 0.31]:
			w._time = hour
			await _go(v[1], v[2], v[3], 200 if hour == 0.40 else 60)
			for k in 4:
				var shade: bool = k == 1 or k == 3
				w._streamer.shadow_radius = 99 if shade else -1
				for t: TerrainTile in w._streamer._tiles.values():
					t.set_casts_shadow(shade)
				# No grain on a brick's own top: the map is read a little off the face.
				sun.shadow_normal_bias = 2.5 if shade else bias[0]
				sun.shadow_bias = 0.06 if shade else bias[1]
				LightRig.set_gi(LightRig.GI_SCREEN if k >= 2 else LightRig.GI_OFF)
				await w._frames(12)
				await w._shot(UserPaths.DEV + "ramps_feel_%s_%d_%s_%s.png" % [v[0], int(hour * 100.0),
						["now", "shadow", "contact", "both"][k], tag])
