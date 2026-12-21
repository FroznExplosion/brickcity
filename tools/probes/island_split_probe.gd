extends SceneTree
## THE BRICKS AN ISLAND DRAWS (Docs/TerrainGen2.md 23). Headless; a report,
## not checks. The mine world's fill (as brick_split_probe), island pieces
## on; the first island tiles found round the spawn are baked
## (BrickTerrain.build_island) and every brick drawn is counted by footprint:
##   * tops     -- its top face is drawn (studded, seen from above)
##   * under    -- open air right under it (the island's underside)
##   * sides    -- the rest (faces round the edge)
## sand, red sand and gravel (always 1x1) counted apart.
##
##     godot --headless --path . --script res://tools/probes/island_split_probe.gd [-- --seed=N --tiles=N --underside=0..3]

const Presets := preload("res://scripts/terrain/worldgen_presets.gd")


func _initialize() -> void:
	var seed := 20261116
	var want := 8
	var over := {}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seed="):
			seed = int(a.get_slice("=", 1))
		elif a.begins_with("--tiles="):
			want = int(a.get_slice("=", 1))
		elif a.begins_with("--underside="):
			over["sky_underside"] = int(a.get_slice("=", 1))
	BrickTerrain.configure(seed)
	BrickTerrain.set_generator(1)
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_gen_params(over)
	BrickTerrain.set_smooth_terrain(false)
	BrickTerrain.set_bond_top(true)
	BrickTerrain.set_island_pieces(true)
	var fill: Dictionary = Presets.complete_bricks(Presets.fit_top_flag())
	TerrainFit.configure(fill)
	TerrainFit.set_enabled(true)
	var names := BrickTerrain.material_names()
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	# Island tiles: a spiral out from the spawn's tile.
	var tiles: Array[Vector2i] = []
	var r := 0
	while tiles.size() < want and r < 120:
		for dz in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dz)) != r or tiles.size() >= want:
					continue
				var w := BrickTerrain.island_window(dx, dz)
				if w.y >= w.x:
					tiles.append(Vector2i(dx, dz))
		r += 1
	print("island tiles (seed %d): %s" % [seed, tiles])
	var groups := {"all": {}, "tops": {}, "under": {}, "sides": {}}
	var area := {"all": {}, "tops": {}, "under": {}, "sides": {}}
	var loose := 0
	var total := 0
	var cols := 0
	var under_steps := {}
	for t in tiles:
		var d: Dictionary = BrickTerrain.build_island(t.x, t.y)
		var b: PackedFloat32Array = d.get("overlay_bricks", PackedFloat32Array())
		for i in range(0, b.size(), 17):
			var w := roundi((b[i + 3] - b[i]) / stud)
			var dd := roundi((b[i + 5] - b[i + 2]) / stud)
			var mat := int(b[i + 6])
			total += 1
			var nm: String = names[mat] if mat < names.size() else str(mat)
			if nm in ["sand", "red sand", "gravel"]:
				loose += 1
				continue
			var key := "%dx%d" % [mini(w, dd), maxi(w, dd)]
			var x0 := roundi(b[i] / stud)
			var z0 := roundi(b[i + 2] / stud)
			var p0 := roundi(b[i + 1] / plate)
			var g := "sides"
			if b[i + 10] > 0.5:
				g = "tops"
			else:
				var open := 0
				for zz in range(z0, z0 + dd):
					for xx in range(x0, x0 + w):
						if BrickTerrain.solid_at(xx, p0 - 1, zz) == 0:
							open += 1
				if open > 0:
					g = "under"
			for k in ["all", g]:
				groups[k][key] = int(groups[k].get(key, 0)) + 1
				area[k][key] = int(area[k].get(key, 0)) + w * dd
		# The underside's shape: how far each column's bottom steps from its
		# neighbour's (courses), over the tile's island columns.
		for lz in range(0, 32, 2):
			for lx in range(1, 32, 2):
				var x := t.x * 32 + lx
				var z := t.y * 32 + lz
				var a := BrickTerrain.sky_island_at(x, z)
				var n := BrickTerrain.sky_island_at(x + 1, z)
				if a.x != 1 or n.x != 1:
					continue
				cols += 1
				var step := absi(a.y - n.y)
				var sk := str(mini(step, 6)) + ("+" if step >= 6 else "")
				under_steps[sk] = int(under_steps.get(sk, 0)) + 1
	print("%d bricks drawn, sand/gravel %d" % [total, loose])
	for g in ["all", "tops", "sides", "under"]:
		var n := 0
		var cells := 0
		for k in groups[g]:
			n += int(groups[g][k])
			cells += int(area[g][k])
		var keys: Array = groups[g].keys()
		keys.sort_custom(func(x, y) -> bool: return int(groups[g][x]) > int(groups[g][y]))
		var parts := []
		for k in keys:
			parts.append("%s %d%% (area %d%%)" % [k, roundi(100.0 * groups[g][k] / maxf(1, n)), roundi(100.0 * area[g][k] / maxf(1, cells))])
		print("%s (%d bricks): %s" % [g, n, "  ".join(parts)])
	print("underside: step to the next column (courses, sky_island_at y: the bottom), %d pairs: %s" % [cols, under_steps])
	quit()
