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
