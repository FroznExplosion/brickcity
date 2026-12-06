class_name EstateBench
extends Node
## The estate level's timing pass (Docs/EstateHouse.md 7, 9.12):
##
##     godot --path . res://scenes/estate/estate_level.tscn -- --layout=hub --estate-bench
##
## Windowed (it measures the renderer). Timing rules (CLAUDE.md): the editor
## closed, nothing else running, a cool start; read the heat log after.
## Vsync off, so the GPU is measured flat out (a vsynced GPU clocks down).
##
## The level in play mode, a camera of its own held at a few views of the
## house (outside, in the foyer, at a window up close, at the wing door, in the
## far room), HOLD_S each after SETTLE_S, twice: the near tier on, then off
## (BrickNear.max_tris 0). Prints a table: frame ms (mean / worst), GPU ms
## (mean), draw calls, triangles, near tiles; a picture of each view (near on)
## to user://dev/estate_<view>.png. Then quits.
##
## Renderer read-backs (measured render time, monitors) are fine here: a
## bench, not play (CLAUDE.md).

const SETTLE_S := 1.5
const HOLD_S := 3.0

var level: EstateLevel
var _cam: Camera3D
var rows: Array[String] = []
var shots: Array[String] = []


func _init(p_level: EstateLevel) -> void:
	name = "Bench"
	level = p_level


func _ready() -> void:
	_run.call_deferred()


## The views: [name, eye, look-at], from the level's points and its wing.
func views() -> Array:
	var shell: EstateShell = level.wings[0].shell
	var relic := level.point("relic_brickwell")
	var spawn := level.point("spawn")
	var fuse := level.point("fuse_foyer")
	var o := shell.global_position
	var cell := BrickWorld.get_cell_size()
	var eye_h := 1.7
	var out := []
	out.append(["outside", spawn + Vector3(0, 3.0, 8.0), relic])
	if relic != Vector3.INF:
		out.append(["foyer", relic + Vector3(0, eye_h - 1.2, 3.5), relic + Vector3(0, 0, -6.0)])
	var win := level.panels_with("foyer_w1")
	if win != null:
		var c := win.centre("foyer_w1")
		out.append(["window 1 m", c + Vector3(1.0, 0.0, 0.3), c])
	var bars := level.panels_with("east_door_bars")
	if bars != null:
		var c := bars.centre("east_door_bars")
		out.append(["wing door", c + Vector3(0.0, 0.2, 2.5), c])
		out.append(["east wing", c + Vector3(0.0, 0.0, -3.0), c + Vector3(0, 0, -8.0)])
	if fuse != Vector3.INF:
		out.append(["fuse box", fuse + Vector3(-1.2, 0.3, 0.5), fuse])
	var _unused := o + cell
	return out


func _run() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var vp := get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	_cam = Camera3D.new()
	_cam.far = 900.0
	add_child(_cam)
	_cam.current = true
	level.set_view(_cam)
	var keep := BrickNear.max_tris
	for near_on in [true, false]:
		BrickNear.max_tris = keep if near_on else 0
		for v: Array in views():
			_cam.global_position = v[1]
			_cam.look_at(v[2], Vector3.UP)
			await _wait(SETTLE_S)
			var r := await _measure(HOLD_S, vp)
			if near_on:
				await _shot(String(v[0]))
			rows.append("%-11s %-4s  frame %6.2f mean %7.2f worst   GPU %6.2f   draws %5d   tris %8d   near tiles %d" % [
					v[0], "on" if near_on else "off", r.mean, r.worst, r.gpu, r.draws, r.tris, r.near])
	BrickNear.max_tris = keep
	print("\n[estate-bench] %s, %s" % [level.layout_name, str(level.wings[0].shell.stats)])
	for row in rows:
		print("[estate-bench] ", row)
	for p in shots:
		print("[estate-bench] shot ", p)
	get_tree().quit(0)


## A picture of the view as it is now: user://dev/estate_<view>.png.
func _shot(view: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := UserPaths.DEV + "estate_%s.png" % view.replace(" ", "_")
	DirAccess.make_dir_recursive_absolute(UserPaths.DEV)
	img.save_png(path)
	shots.append(ProjectSettings.globalize_path(path))


func _wait(s: float) -> void:
	var until := Time.get_ticks_msec() + int(s * 1000.0)
	while Time.get_ticks_msec() < until:
		await get_tree().process_frame


func _measure(s: float, vp: RID) -> Dictionary:
	var until := Time.get_ticks_msec() + int(s * 1000.0)
	var n := 0
	var sum := 0.0
	var worst := 0.0
	var gpu := 0.0
	var draws := 0
	var tris := 0
	var last := Time.get_ticks_usec()
	while Time.get_ticks_msec() < until:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		var ms := float(now - last) / 1000.0
		last = now
		n += 1
		sum += ms
		worst = maxf(worst, ms)
		gpu += RenderingServer.viewport_get_measured_render_time_gpu(vp)
		draws = maxi(draws, int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)))
		tris = maxi(tris, int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)))
	var near := 0
	for w: Dictionary in level.wings:
		near += (w.near as EstateShellNear).near.size()
	return {"mean": sum / maxi(n, 1), "worst": worst, "gpu": gpu / maxi(n, 1), "draws": draws,
			"tris": tris, "near": near}
