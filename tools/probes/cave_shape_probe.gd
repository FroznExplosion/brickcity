extends SceneTree
## THE CAVES' SHAPE, as numbers and pictures, to compare one generator with
## another (Docs/TerrainGen2.md 20: the cave noise sampled on a coarse grid).
## Headless.
##
##   Godot --headless --path . --script res://tools/probes/cave_shape_probe.gd -- --out=<dir> [--tag=name]
##
## The default world's settings, as the mine world's. For three places: the
## share of cave air by depth under each column's top (0-10, 10-30, 30-70
## bricks), and how rough the walls are (of every air cell, the share with
## rock beside it). And two vertical slices of 384 studs x 100 bricks each
## saved as <dir>/<tag>_slice<k>.png (air black, rock by material, the
## column's top red).

const Presets = preload("res://scripts/terrain/worldgen_presets.gd")
const PLACES := [Vector2i(56 * 32, 41 * 32), Vector2i(20 * 32, -58 * 32), Vector2i(-700, 300)]
const SIZE := 48          # studs a side a place
const DEPTH := 70         # bricks under the top
const BANDS := [10, 30, 70]


func _arg(k: String, d: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--" + k + "="):
			return a.substr(k.length() + 3)
	return d


func _initialize() -> void:
	var s: Dictionary = Presets.load_settings("res://content/base/worldgen/default.json")
	BrickTerrain.set_flat_mode(false)
	BrickTerrain.clear_terrain_edits()
	BrickTerrain.configure(int(s.seed))
	BrickTerrain.set_generator(1)
	BrickTerrain.set_deep_tier(true)
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_gen_params(s.gen)
	var out := _arg("out", "user://")
	var tag := _arg("tag", "caves")
	var t0 := Time.get_ticks_msec()
	var all_air := [0, 0, 0]
	var all_n := [0, 0, 0]
	var rough_a := 0
	var rough_n := 0
	for pl: Vector2i in PLACES:
		var air := [0, 0, 0]
		var n := [0, 0, 0]
		for z in range(pl.y, pl.y + SIZE):
			for x in range(pl.x, pl.x + SIZE):
				var top := floori(float(BrickTerrain.surface_plate(x, z)) / 3.0)
				for d in DEPTH:
					var yb := top - 1 - d
					var a := _air(x, yb, z)
					var b := 0 if d < BANDS[0] else (1 if d < BANDS[1] else 2)
					n[b] += 1
					if a:
						air[b] += 1
						rough_n += 1
						if not _air(x + 1, yb, z) or not _air(x - 1, yb, z) or not _air(x, yb, z + 1) \
								or not _air(x, yb, z - 1) or not _air(x, yb + 1, z) or not _air(x, yb - 1, z):
							rough_a += 1
		for b in 3:
			all_air[b] += air[b]
			all_n[b] += n[b]
		print("[caves] %s %s: air %.2f%% / %.2f%% / %.2f%% (0-10 / 10-30 / 30-70 bricks down)" % [tag, pl,
				100.0 * air[0] / n[0], 100.0 * air[1] / n[1], 100.0 * air[2] / n[2]])
	print("[caves] %s all: air %.2f%% / %.2f%% / %.2f%%, walls: %.1f%% of air cells touch rock (%d air cells), %d ms" % [
			tag, 100.0 * all_air[0] / all_n[0], 100.0 * all_air[1] / all_n[1], 100.0 * all_air[2] / all_n[2],
			100.0 * rough_a / maxi(rough_n, 1), rough_n, Time.get_ticks_msec() - t0])
	for k in 2:
		var pl: Vector2i = PLACES[k]
		var img := Image.create(384, 100, false, Image.FORMAT_RGB8)
		var mid := floori(float(BrickTerrain.surface_plate(pl.x, pl.y)) / 3.0)
		for x in 384:
			var gx := pl.x - 192 + x
			var top := floori(float(BrickTerrain.surface_plate(gx, pl.y)) / 3.0)
			for r in 100:
				var yb := mid + 20 - r
				var c := Color(0.55, 0.75, 1.0)
				if yb <= top:
					var m := _mat(gx, yb, pl.y)
					c = Color.BLACK if m == 0 else Color.from_hsv(fmod(m * 0.137, 1.0), 0.35, 0.75)
				if yb == top:
					c = Color(0.9, 0.1, 0.1) if _mat(gx, yb, pl.y) != 0 else c
				img.set_pixel(x, r, c)
		img.resize(768, 200, Image.INTERPOLATE_NEAREST)
		img.save_png(out.path_join("%s_slice%d.png" % [tag, k]))
	quit(0)


func _mat(x: int, yb: int, z: int) -> int:
	for p in 3:
		var m := BrickTerrain.solid_at(x, yb * 3 + p, z)
		if m != 0:
			return m
	return 0


func _air(x: int, yb: int, z: int) -> bool:
	return _mat(x, yb, z) == 0
