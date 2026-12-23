extends SceneTree
## THE STREAMING BENCH (Docs/HandoffBrickPatterns.md, TerrainRegions.md 13):
## what a NEW tile costs to bake, the way the mine world streams them --
## 7 x 7 tiles in rings round a centre, `build_tile` each, cold (a fresh
## process: nothing kept). Two centres: the steepest ground the region fit's
## probe finds (cliffs, caves) and the highest. Run it once with the fit off
## and once with `-- --fitted` (the pattern library), each in its own process.
##
##   Godot --headless --path . --script res://tools/probes/terrain_stream_bench_probe.gd [-- --fitted]
##
## `-- --stages`: also build_tile's stage_ms -- the mean of each stage and
## the five worst tiles stage by stage (what a slow tile spends its time on).
##
## Prints the mean and worst ms a tile and the library's set-up cost. Timing:
## only with the editor closed and nothing else running (CLAUDE.md).
##
## `-- --sections`: also each tile's first SECTIONS deep sections under its
## floor (BrickTerrain.build_section, as terrain_deep.gd bakes them), timed
## apart: most caves are there (`--jagged`, Docs/TerrainRegions.md 14.9).

const Presets = preload("res://scripts/terrain/worldgen_presets.gd")
const CENTRES := [Vector2i(56, 41), Vector2i(20, -58)]
const RINGS := 3   # 7 x 7
const SECTIONS := 3


func _initialize() -> void:
	var s: Dictionary = Presets.load_settings("res://content/base/worldgen/default.json")
	BrickTerrain.set_flat_mode(false)
	BrickTerrain.set_smooth_terrain(false)
	BrickTerrain.set_plate_steps(false)
	BrickTerrain.set_slope_pieces(false)
	# -- --edge-slopes: the ground's detail layer on, as in the mine world
	# (Docs/TerrainRegions.md 14).
	BrickTerrain.set_edge_slopes("--edge-slopes" in OS.get_cmdline_user_args())
	BrickTerrain.set_bond_top(true)
	# -- --sky: the sky light on, as the mine world bakes (Docs/MineWorld.md 18).
	BrickTerrain.set_sky_light("--sky" in OS.get_cmdline_user_args())
	BrickTerrain.clear_terrain_edits()
	BrickTerrain.configure(int(s.seed))
	BrickTerrain.set_generator(1)
	BrickTerrain.set_deep_tier(true)
	BrickTerrain.reset_gen_params()
	# -- --old-tunnels: the tunnels before TerrainGen2 30 (14 m, squashed,
	# pinched); -- --busy-ground: calm ground off (31). For A/Bs.
	if "--old-tunnels" in OS.get_cmdline_user_args():
		s.gen["spaghetti_size_m"] = 14.0
		s.gen["spaghetti_squash"] = 1.4
		s.gen["spaghetti_pinch"] = 0.5
	BrickTerrain.set_calm_ground(not "--busy-ground" in OS.get_cmdline_user_args())
	BrickTerrain.set_gen_params(s.gen)
	var fitted := "--fitted" in OS.get_cmdline_user_args()
	var t_set := Time.get_ticks_usec()
	if fitted:
		TerrainFit.configure(Presets.complete_bricks(Presets.fit_top_flag()))
		TerrainFit.set_enabled(true)
	var set_ms := float(Time.get_ticks_usec() - t_set) / 1000.0
	var times: Array[float] = []
	var sec_times: Array[float] = []
	var stages: Array[Dictionary] = []
	var tiles: Array[Vector2i] = []
	var sections := "--sections" in OS.get_cmdline_user_args()
	var sec_p := BrickTerrain.get_deep_section_plates()
	for c: Vector2i in CENTRES:
		for t: Vector2i in _rings(c):
			var t0 := Time.get_ticks_usec()
			var d: Dictionary = BrickTerrain.build_tile(t.x, t.y)
			times.append(float(Time.get_ticks_usec() - t0) / 1000.0)
			stages.append(d.get("stage_ms", {}))
			tiles.append(t)
			if d.is_empty():
				print("[bench] tile %s: empty" % t)
			if sections:
				var sy_top := floori(float(BrickTerrain.deep_top(t.x, t.y)) / sec_p)
				for sy in range(sy_top, sy_top - SECTIONS, -1):
					t0 = Time.get_ticks_usec()
					BrickTerrain.build_section(t.x, sy, t.y)
					sec_times.append(float(Time.get_ticks_usec() - t0) / 1000.0)
	var sum := 0.0
	var worst := 0.0
	for ms in times:
		sum += ms
		worst = maxf(worst, ms)
	var sorted := times.duplicate()
	sorted.sort()
	print("[bench] %s: %d tiles, a tile mean %.1f ms, median %.1f, worst %.1f; set-up %.0f ms %s" % [
			"PATTERNS (fit on)" if fitted else "old pattern (fit off)", times.size(), sum / times.size(),
			sorted[sorted.size() / 2], worst, set_ms, TerrainFit.get_calibration() if fitted else {}])
	if sections:
		var ssum := 0.0
		var sworst := 0.0
		for ms in sec_times:
			ssum += ms
			sworst = maxf(sworst, ms)
		var ssorted := sec_times.duplicate()
		ssorted.sort()
		print("[bench] deep sections: %d, a section mean %.1f ms, median %.1f, worst %.1f%s" % [
				sec_times.size(), ssum / maxf(sec_times.size(), 1), ssorted[ssorted.size() / 2], sworst,
				", jagged caves" if fitted and bool(TerrainFit.get_configured().get("jagged_caves", false)) else ""])
	if "--stages" in OS.get_cmdline_user_args():
		_print_stages(times, stages, tiles)
	if fitted:
		TerrainFit.set_enabled(false)
	BrickTerrain.set_generator(0)
	BrickTerrain.set_sky_light(false)
	BrickTerrain.set_bond_top(false)
	BrickTerrain.set_deep_tier(false)
	quit(0)


## Tiles round `c`, ring by ring outwards, each ring in order round it.
func _rings(c: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = [c]
	for r in range(1, RINGS + 1):
		for dz in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dz)) == r:
					out.append(c + Vector2i(dx, dz))
	return out


## `-- --stages`: each stage's mean over the tiles, then the five worst tiles
## stage by stage, stages of 0.5 ms or more.
func _print_stages(times: Array[float], stages: Array[Dictionary], tiles: Array[Vector2i]) -> void:
	var mean := {}
	for st in stages:
		for k in st:
			mean[k] = float(mean.get(k, 0.0)) + float(st[k]) / stages.size()
	print("[bench] stages, mean: %s" % _stage_line(mean))
	var order := range(times.size())
	order.sort_custom(func(a: int, b: int) -> bool: return times[a] > times[b])
	for i in mini(5, order.size()):
		var j: int = order[i]
		print("[bench]   tile %s %.1f ms: %s" % [tiles[j], times[j], _stage_line(stages[j])])


func _stage_line(st: Dictionary) -> String:
	var keys := st.keys()
	keys.sort_custom(func(a, b) -> bool: return float(st[a]) > float(st[b]))
	var parts: PackedStringArray = []
	for k in keys:
		if float(st[k]) >= 0.5 and not str(k).ends_with("_k"):
			parts.append("%s %.1f" % [k, float(st[k])])
	return ", ".join(parts)
