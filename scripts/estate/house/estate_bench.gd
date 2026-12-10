class_name EstateBench
extends Node
## The estate level's timing pass (Docs/EstateHouse.md 7, 9.12):
##
##     godot --path . res://scenes/estate/estate_level.tscn -- --layout=hub --estate-bench
##     ... --estate-bench --fight-only   (the two fights alone, with their spike log)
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
	var views_on := not ("--fight-only" in OS.get_cmdline_user_args())
	for near_on in ([true, false] if views_on else []):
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
	if level.point("relic_brickwell") != Vector3.INF:
		await _fight(vp, "holdout")
		await _fight(vp, "defense")
	print("\n[estate-bench] %s, %s" % [level.layout_name, str(level.wings[0].shell.stats)])
	for row in rows:
		print("[estate-bench] ", row)
	for p in shots:
		print("[estate-bench] shot ", p)
	get_tree().quit(0)


## The FIGHT (EstateHouse.md 7): the mission's holdout (HauntStand) started in
## the hub's foyer, the Seal at the relic, ghosts on three lanes (the mission's
## ids: hall = the wing door, garden_w = the west window, garden_e = the front
## door). Its 15 s build first, then FIGHT_S measured from the foyer while
## panels and furniture are hit every HIT_EVERY_S, so bricks fly.
const FIGHT_WAIT_S := 22.0
const FIGHT_S := 20.0
const HIT_EVERY_S := 0.7

## "holdout": the mission's holdout (three lanes, ~25 ghosts). "defense": the
## mission's defense from its last round (THE BOILER: the boss, a brood, and
## 18 more on three lanes) -- the heavy case.
func _fight(vp: RID, kind: String) -> void:
	var seal := level.point("relic_brickwell")
	var front := level.point("spawn")
	var win := level.panels_with("foyer_w1")
	var bars := level.panels_with("east_door_bars")
	if win == null or bars == null:
		return
	var w_c := win.centre("foyer_w1")
	var b_c := bars.centre("east_door_bars")
	var floor_y := seal.y - 1.3
	var at := func(v: Vector3) -> Vector3: return Vector3(v.x, floor_y, v.z)
	var lanes := [] if kind == "defense" else [
		{"id": "hall", "door": at.call(b_c + Vector3(0, 0, -4.0)), "markers": [at.call(b_c), at.call(seal + Vector3(0, 0, -1.5))], "opens": 0},
		{"id": "garden_w", "door": at.call(w_c + Vector3(-6.0, 0, 0)), "markers": [at.call(w_c), at.call(seal + Vector3(-1.5, 0, 0))], "opens": 0},
		{"id": "garden_e", "door": at.call(front + Vector3(0, 0, 4.0)), "markers": [at.call(front + Vector3(0, 0, -3.0)), at.call(seal + Vector3(0, 0, 1.5))], "opens": 0},
	]
	if kind == "defense":
		# The defense's lane ids, on the same three ways in.
		lanes = [
			{"id": "portal", "door": at.call(b_c + Vector3(0, 0, -4.0)), "markers": [at.call(b_c), at.call(seal + Vector3(0, 0, -1.5))], "opens": 0},
			{"id": "chute", "door": at.call(w_c + Vector3(-6.0, 0, 0)), "markers": [at.call(w_c), at.call(seal + Vector3(-1.5, 0, 0))], "opens": 1},
			{"id": "stair", "door": at.call(front + Vector3(0, 0, 4.0)), "markers": [at.call(front + Vector3(0, 0, -3.0)), at.call(seal + Vector3(0, 0, 1.5))], "opens": 2},
		]
	var dummy := Node3D.new()
	dummy.name = "BenchPlayer"
	add_child(dummy)
	dummy.global_position = seal + Vector3(0, 0, 3.0)
	var stand := HauntStand.new()
	stand.name = "BenchStand"
	stand.bricks = level.bricks
	stand.player_body = dummy
	stand.hurt_player = func(_a: float) -> float: return 0.0
	level.add_child(stand)
	if kind == "defense":
		stand.begin("defense", lanes, HauntStand.defense_rounds(), at.call(seal), 50000.0, 50000.0, 3)
	else:
		stand.begin("holdout", lanes, HauntStand.holdout_rounds(), at.call(seal), 5000.0, 5000.0)
	# Inside the foyer, south-east of the pedestal, looking across it at the
	# wing door and the west window (two of the lanes).
	_cam.global_position = seal + Vector3(3.0, 0.4, 1.8)
	_cam.look_at(seal, Vector3.UP)
	await _wait(FIGHT_WAIT_S + (6.0 if kind == "defense" else 0.0))
	# Hits on panels and furniture while it is measured.
	var targets := ["foyer_w1", "foyer_w2"]
	var rooms: EstateRooms = level.wings[0].rooms
	var hit_t := Time.get_ticks_msec()
	var until := Time.get_ticks_msec() + int(FIGHT_S * 1000.0)
	var n := 0
	var sum := 0.0
	var worst := 0.0
	var gpu := 0.0
	var draws := 0
	var tris := 0
	var most_ghosts := 0
	var last := Time.get_ticks_usec()
	var k := 0
	var t0 := Time.get_ticks_msec()
	var no_shots := "--no-shots" in OS.get_cmdline_user_args()
	var spikes: Array[String] = []
	var hit_now := ""
	var added: Array[String] = []
	var on_added := func(nd: Node) -> void:
		if added.size() < 6:
			added.append("%s(%s)" % [nd.name, nd.get_class()])
	get_tree().node_added.connect(on_added)
	while Time.get_ticks_msec() < until:
		var was_alive := stand.alive()
		var was_spawned := stand.spawned
		var was_pieces := level.bricks.pieces_made
		var was_hit := hit_now
		var was_objs := int(Performance.get_monitor(Performance.OBJECT_COUNT))
		var was_nodes := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
		hit_now = ""
		added.clear()
		if no_shots:
			# The experiment: no ghost shoots (does a shot make the slow frame?).
			for g in stand.live_ghosts():
				var gb := (g as Node).get_node_or_null(^"GhostBehavior") as GhostBehavior
				if gb != null:
					gb.throw_interval = 1.0e9
					gb.set("_cooldown", 1.0e9)
		var was_phys := Engine.get_physics_frames()
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		var ms := float(now - last) / 1000.0
		last = now
		# What happened round a frame over budget: spawns, ghosts gone,
		# pieces made, the bench's own hits.
		if ms > 12.0 and spikes.size() < 16:
			spikes.append(Time.get_time_string_from_system() + "  t %5.1f s  %5.1f ms  physics steps %d  render cpu %.1f gpu %.1f  objects %+d nodes %+d %s  ghosts %d->%d  spawned +%d  pieces +%d  %s" % [
					float(Time.get_ticks_msec() - t0) / 1000.0, ms, Engine.get_physics_frames() - was_phys,
					RenderingServer.viewport_get_measured_render_time_cpu(vp),
					RenderingServer.viewport_get_measured_render_time_gpu(vp),
					int(Performance.get_monitor(Performance.OBJECT_COUNT)) - was_objs,
					int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)) - was_nodes,
					str(added) if not added.is_empty() else "", was_alive, stand.alive(),
					stand.spawned - was_spawned, level.bricks.pieces_made - was_pieces, was_hit])
		n += 1
		sum += ms
		worst = maxf(worst, ms)
		gpu += RenderingServer.viewport_get_measured_render_time_gpu(vp)
		draws = maxi(draws, int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)))
		tris = maxi(tris, int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)))
		most_ghosts = maxi(most_ghosts, stand.alive())
		if Time.get_ticks_msec() - hit_t > int(HIT_EVERY_S * 1000.0):
			hit_t = Time.get_ticks_msec()
			k += 1
			if k % 3 == 0:
				var id: String = targets[int(k / 3.0) % targets.size()]
				win.panel_hit(id, 40.0)
				hit_now = "panel hit " + id
			else:
				for room_id: String in rooms.rooms:
					for f: Dictionary in rooms.rooms[room_id].furniture:
						if not (f.laid as Dictionary).is_empty() and randf() < 0.3:
							var xf := level.bricks.world.get_chunk_transform(int(f.laid.chunk))
							level.bricks.world.apply_hit(int(f.laid.chunk), xf * Vector3(0.4, 0.4, 0.4), 0.35)
							hit_now = "furniture hit"
	await _shot("fight_" + kind)
	rows.append("%-11s %-4s  frame %6.2f mean %7.2f worst   GPU %6.2f   draws %5d   tris %8d   ghosts up to %d, pieces %d" % [
			"fight " + kind.left(4), "on", sum / maxi(n, 1), worst, gpu / maxi(n, 1), draws, tris, most_ghosts,
			level.bricks.pieces.size()])
	get_tree().node_added.disconnect(on_added)
	for sp in spikes:
		rows.append("            spike " + sp)
	if kind == "defense":
		rows.append("            boss %s" % ("up" if stand.boss != null and is_instance_valid(stand.boss) else "not up"))
	stand.finish(false)
	dummy.queue_free()
	stand.queue_free()
	for i in 30:
		await get_tree().process_frame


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
