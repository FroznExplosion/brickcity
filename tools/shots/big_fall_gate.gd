extends RefCounted
## -- --gate=bigfall (Docs/HandoffExportPerf.md 3.5): WHERE A BIG FALL'S
## FRAMES GO. The biggest stutter the user sees is a large area of bricks
## breaking off and falling together. A stone slab on a 2x2 pillar, cut free
## by shooting out the pillar's foot (as --gate=collapse does its arm), seen
## from 15 m; for 8 s after the cut every frame's parts are kept: the frame
## (FrameClock: scripts, physics step, idle process, draw), the collapse's own
## _process (survey landing, letting go, building the pieces), the mine
## world's near / deep / far tiers and post, the falling pieces' count.
##
##   godot --path . scenes/terrain_test.tscn -- --gate=bigfall [--bigfall-size=14] [--bigfall-courses=2] [--bigfall-mat=4]
##
## The default slab is the biggest ground that falls: ground let go in a
## group of float_cells (World generation, 500 cells) or more stays where it
## is (BIG GROUPS FLOAT, Docs/TerrainRegions.md 11), so a 24x24 stone slab
## does not fall at all. A building material (--bigfall-mat) falls at any size.
##
## Prints the frames over 25 ms with their parts, the totals, and the
## collapse's worst survey (worker) and apply (main). A measurement, no
## pass/fail: the slab must fall (checked) for the numbers to mean anything.

var _w: Node


func run(w: Node) -> void:
	_w = w
	_run.call_deferred()


func _run() -> void:
	var w := _w
	await w._frames(30)
	var size := 14
	var courses := 2
	var mat := 4
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--bigfall-size="):
			size = int(a.get_slice("=", 1))
		if a.begins_with("--bigfall-courses="):
			courses = int(a.get_slice("=", 1))
		if a.begins_with("--bigfall-mat="):
			mat = int(a.get_slice("=", 1))
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	w._time = 0.42
	w.set_on_foot(false)
	var e: Vector3 = w._eye()
	var o := Vector2i(floori(e.x / stud) + 14, floori(e.z / stud))
	var top := func(x: int, z: int) -> int:
		var yp := BrickTerrain.surface_plate(x, z) + 30
		while yp > -600 and BrickTerrain.solid_at(x, yp, z) == 0:
			yp -= 1
		return yp
	var t_max := -(1 << 30)
	@warning_ignore("integer_division")
	for dz in range(-size / 2 - 1, size / 2 + 2):
		@warning_ignore("integer_division")
		for dx in range(-size / 2 - 1, size / 2 + 2):
			t_max = maxi(t_max, int(top.call(o.x + dx, o.y + dz)))
	var b := (floori(float(t_max + 1) / 3.0) + 1) * 3
	@warning_ignore("confusable_local_declaration")
	var put := func(lo: Vector3i, hi: Vector3i, mat: int) -> void:
		w.terrain_edited(BrickTerrain.fill_box(lo, hi, mat, true))
	# The pillar, 2x2 stone, from the ground to 6 courses over the base. Each
	# column's ground kept: asked again later it would be the pillar's top.
	var foot := {}
	for dz in 2:
		for dx in 2:
			var t: int = top.call(o.x + dx, o.y + dz)
			foot[Vector2i(dx, dz)] = t
			put.call(Vector3i(o.x + dx, t + 1, o.y + dz), Vector3i(o.x + dx, b + 17, o.y + dz), 4)
	# The slab on it: size x size studs, `courses` courses of stone.
	@warning_ignore("integer_division")
	var lo := Vector3i(o.x - size / 2 + 1, b + 18, o.y - size / 2 + 1)
	@warning_ignore("integer_division")
	var hi := Vector3i(o.x + size / 2, b + 18 + courses * 3 - 1, o.y + size / 2)
	put.call(lo, hi, mat)
	var cells := (hi.x - lo.x + 1) * (hi.z - lo.z + 1) * courses
	w._flush_edits()
	var mid := Vector3((o.x + 1) * stud, (b + 18) * plate, (o.y + 1) * stud)
	var eye := mid + Vector3(0, 4.0, -15.0)
	w._streamer.settle(Vector2(eye.x, eye.z))
	w._fly_to(eye - Vector3(0, 1.6, 0), Vector3(0, 0, 1))
	w.walker.pitch = -0.25
	await w._frames(90)
	await w._collapse_quiet(300)
	var stands := BrickTerrain.solid_at(hi.x, hi.y, hi.z) == mat
	print("[bigfall] a %dx%d stud slab, %d courses (%d brick cells) on a 2x2 pillar: %s" % [
			size, size, courses, cells, "stands" if stands else "DID NOT STAND"])
	var clock := FrameClock.new()
	w.add_child(clock)
	await w._frames(30)
	w.collapse.survey_log = []
	var made0 := int(w.collapse.groups_let_go)
	var bricks0 := int(w.collapse.bricks_let_go)
	# The pillar's foot shot out: 2 courses of it.
	var runs := PackedInt32Array()
	for dz in 2:
		for dx in 2:
			var t: int = foot[Vector2i(dx, dz)]
			runs.append_array([o.x + dx, o.y + dz, t + 1, t + 6])
	var pc0 := _pipelines()
	var pc_last := pc0
	w.terrain_edited(BrickTerrain.clear_runs(runs))
	var t0 := Time.get_ticks_msec()
	var frames := []
	var n := 0
	var total := 0.0
	var over25 := 0
	var worst := 0.0
	var most_pieces := 0
	while Time.get_ticks_msec() - t0 < 8000:
		await w.get_tree().process_frame
		var p: Dictionary = clock.last
		var pt: Dictionary = w._ptimes
		var ms := clock.last_ms
		n += 1
		total += ms
		worst = maxf(worst, ms)
		most_pieces = maxi(most_pieces, w.collapse.pieces.pieces.size())
		if ms > 25.0:
			over25 += 1
		var pc := _pipelines()
		var pc_new := pc - pc_last
		pc_last = pc
		frames.append([ms, Time.get_ticks_msec() - t0, float(p.get("scripts", 0.0)), float(p.get("step", 0.0)),
				float(p.get("process", 0.0)), float(p.get("draw", 0.0)), w.collapse.last_us / 1000.0,
				float(pt.get("near", 0.0)), float(pt.get("deep", 0.0)), float(pt.get("far", 0.0)),
				float(pt.get("post", 0.0)), w.collapse.pieces.pieces.size(), w.collapse.pieces.moving(), pc_new])
	var fell := int(w.collapse.groups_let_go) - made0
	print("[bigfall] after the cut: %d piece(s), %d bricks let go; %s" % [fell,
			int(w.collapse.bricks_let_go) - bricks0, "it fell" if fell > 0 else "NOTHING FELL"])
	print("[bigfall] pipelines compiled in the 8 s: %d (a cold shader cache compiles the pieces' on their first fall)" % (pc_last - pc0))
	print("[bigfall] 8 s: %d frames, mean %.1f ms, worst %.1f, %d over 25 ms; pieces up to %d" % [
			n, total / maxf(n, 1), worst, over25, most_pieces])
	print("[bigfall] collapse: survey worst %.1f ms (worker, %s), apply worst %.1f ms (main)" % [
			w.collapse.worst_survey_ms, w.collapse.worst_survey_parts, w.collapse.worst_apply_ms])
	for sv in w.collapse.survey_log:
		print("[bigfall] survey %.1f ms: grown %d, solved %s, %d bricks, %d group(s) let go, %d floated, %d unplaced" % [
				sv.ms, sv.grown, sv.solved, sv.bricks, sv.groups, sv.floated, sv.unplaced])
	var slow := frames.filter(func(f: Array) -> bool: return float(f[0]) > 25.0)
	slow.sort_custom(func(a: Array, c: Array) -> bool: return float(a[0]) > float(c[0]))
	print("[bigfall] slow frames (ms at t ms): scripts / physics step / process / draw | collapse / near / deep / far / post | pieces, moving | pipelines")
	for f in slow.slice(0, 12):
		print("[bigfall]   %5.1f at %4d: %5.1f / %5.1f / %5.1f / %5.1f | %5.1f / %5.1f / %5.1f / %5.1f / %5.1f | %d, %d | %d" % f)
	# The sums over the 8 s, by part.
	var sums := [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
	for f in frames:
		for i in 9:
			sums[i] += float(f[i + 2])
	print("[bigfall] summed: scripts %.0f, physics step %.0f, process %.0f, draw %.0f | collapse %.0f, near %.0f, deep %.0f, far %.0f, post %.0f ms" % sums)
	for line in clock.report_lines():
		print("[bigfall] " + line)
	w.get_tree().quit()


## Pipelines the renderer has compiled so far (a gate may read the renderer).
func _pipelines() -> int:
	var n := 0
	for i in 5:
		n += RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_CANVAS + i)
	return n
