extends SceneTree

## Top-down maps of the mine-world generator (Docs/TerrainGen2.md), and a
## table of what the land is made of: no window, a few seconds.
##
##     godot --headless --path . --script res://tools/shots/worldgen_map_shot.gd -- [--seed=N] [--preset=name]
##
## Writes user://dev/worldgen/map_<view>_<metres a pixel>.png (ground, hill-
## shaded, and biomes) at three zooms round the origin, and prints the share
## of land, of each biome, and the height spread of a 12 km square.

const OUT := "user://dev/worldgen/"
const Presets := preload("res://scripts/terrain/worldgen_presets.gd")


func _init() -> void:
	var seed := 1234
	var gen := {}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seed="):
			seed = int(a.substr(7))
		elif a.begins_with("--preset="):
			var want := a.substr(9)
			for e in Presets.list():
				if str(e.name).to_lower().replace(" ", "_") == want.to_lower():
					var d: Dictionary = Presets.read(e.path)
					gen = d.get("gen", {})
					seed = int(d.get("seed", seed))
	DirAccess.make_dir_recursive_absolute(OUT)
	BrickTerrain.set_generator(1)
	if "--caves" in OS.get_cmdline_user_args():
		_caves(seed, gen)
		quit(0)
		return
	# Three zooms: 70 m a pixel (36 km), 17.5 m (9 km), 4.2 m (2 km).
	for step in [200, 50, 12]:
		for mode in [0, 1]:
			var t := Time.get_ticks_msec()
			var px: PackedByteArray = BrickTerrain.gen_preview(seed, gen, 0, 0, 512, 512, step, mode)
			var img := Image.create_from_data(512, 512, false, Image.FORMAT_RGB8, px)
			var name := "%smap_%s_%dm.png" % [OUT, "ground" if mode == 0 else "biomes", int(round(step * 0.35))]
			img.save_png(name)
			print("[map] %s (%d ms)" % [ProjectSettings.globalize_path(name), Time.get_ticks_msec() - t])
	_table(seed, gen)
	quit(0)


## `--caves` (Docs/TerrainGen2.md 2): the share of the underground that is
## cave air, by depth under the surface, over 400 columns of 2 km; and how
## long the cave runs are (air cells in a row down a column), which tells
## tunnels from caverns; and a vertical slice picture through the caves.
func _caves(seed: int, gen: Dictionary) -> void:
	if not gen.is_empty():
		BrickTerrain.set_gen_params(gen)
	BrickTerrain.configure(seed)
	var bands := [[0.0, 18.0], [18.0, 40.0], [40.0, 80.0], [80.0, 150.0]]
	var air := [0, 0, 0, 0]
	var all := [0, 0, 0, 0]
	var runs := {}
	var plate := BrickWorld.get_plate_metres()
	var t := Time.get_ticks_usec()
	var cells := 0
	for i in 20:
		for j in 20:
			var x := (i - 10) * 300 + 7
			var z := (j - 10) * 300 + 11
			var top := BrickTerrain.surface_plate(x, z)
			var run := 0
			for k in range(3, 400):
				var yp := top - k * 3
				var d := float(k * 3) * plate
				var s := BrickTerrain.solid_at(x, yp, z)
				if s < 0:
					break
				cells += 1
				var bi := -1
				for b in bands.size():
					if d >= bands[b][0] and d < bands[b][1]:
						bi = b
				if s == 0:
					run += 1
					if bi >= 0:
						air[bi] += 1
				elif run > 0:
					var key := mini(run, 16)
					runs[key] = int(runs.get(key, 0)) + 1
					run = 0
				if bi >= 0:
					all[bi] += 1
	print("[caves] %d cells, %.2f us a cell (with solid_at)" % [cells, float(Time.get_ticks_usec() - t) / maxf(cells, 1)])
	for b in bands.size():
		print("[caves] %3d-%3d m under: %5.1f%% air (%d cells)" % [bands[b][0], bands[b][1], 100.0 * air[b] / maxf(all[b], 1), all[b]])
	var line := ""
	for k in range(1, 17):
		line += " %d:%d" % [k, int(runs.get(k, 0))]
	print("[caves] air runs down a column, bricks (16 = 16+):" + line)
	# A vertical slice, 512 studs across by 300 bricks deep, under the origin.
	var img := Image.create(512, 300, false, Image.FORMAT_RGB8)
	for xi in 512:
		var x := xi - 256
		var top := BrickTerrain.surface_plate(x, 0)
		for yi in 300:
			var yp := top - 6 - yi * 3
			var s := BrickTerrain.solid_at(x, yp, 0)
			var c := Color(0.08, 0.08, 0.1) if s == 0 else (Color(0.55, 0.5, 0.45) if s > 0 else Color(0.2, 0, 0))
			img.set_pixel(xi, yi, c)
	var name := OUT + "cave_slice.png"
	img.save_png(name)
	print("[caves] slice %s" % ProjectSettings.globalize_path(name))


## Share of land and of each biome, and the heights, on a grid over 12 km.
func _table(seed: int, gen: Dictionary) -> void:
	if not gen.is_empty():
		BrickTerrain.set_gen_params(gen)
	BrickTerrain.configure(seed)
	var names: PackedStringArray = BrickTerrain.biome_names()
	var count := {}
	var heights: Array[float] = []
	var plate_m := BrickWorld.get_plate_metres()
	var sea_m := float(BrickTerrain.get_gen_params().get("sea_m", 20.0))
	var n := 0
	var land := 0
	var t := Time.get_ticks_usec()
	for i in 120:
		for j in 120:
			var x := (i - 60) * 286
			var z := (j - 60) * 286
			var b := names[BrickTerrain.biome_at(x, z)]
			count[b] = int(count.get(b, 0)) + 1
			var h := float(BrickTerrain.surface_plate(x, z) + 1) * plate_m - sea_m
			heights.append(h)
			n += 1
			if h > 0.0:
				land += 1
	var us := float(Time.get_ticks_usec() - t) / float(n)
	heights.sort()
	print("[map] land %d%% of %d columns (%.1f us a column, with the surface scan)" % [100 * land / n, n, us])
	print("[map] height m: min %.0f  10%% %.0f  median %.0f  90%% %.0f  99%% %.0f  max %.0f" % [heights[0],
			heights[n / 10], heights[n / 2], heights[n * 9 / 10], heights[n * 99 / 100], heights[n - 1]])
	var keys := count.keys()
	keys.sort_custom(func(a, b): return count[a] > count[b])
	for k in keys:
		print("[map]   %-16s %5.1f%%" % [k, 100.0 * float(count[k]) / float(n)])
