extends SceneTree
## THE BRICK SPLIT THE GAME DRAWS (Docs/TerrainRegions.md 13.4). Headless; a
## report, not checks. The mine world's fill (DEFAULT_BRICKS, patterns on,
## the patterns' top course, calibrated), eight surface tiles and a deep
## section under each:
##   * every brick a tile draws a face of (build_tile's overlay_bricks), by
##     footprint, by count and by cells covered: all of them, the studded
##     tops, the rest (step and cliff faces); sand, red sand and gravel (1x1
##     always) apart. One-stud-wide bricks: their ends read as 1x1 squares
##     on a face.
##   * what the bricks cost a tile: bricks drawn, triangles, studs, the
##     section's bricks and triangles. Fewer bricks are fewer instances for
##     the near overlay, fewer seams in the mesh, fewer bricks for a collapse
##     survey and solve. Bake ms printed too, but debug build and whatever
##     else runs: ratios between runs of one session at most.
##
##     godot --headless --path . --script res://tools/probes/brick_split_probe.gd [-- --shapes=2x4:0.3,1x1:0.05]
##             [--running] [--jagged-surface]
##
## `--shapes=` overrides shares of DEFAULT_BRICKS.shapes for an A/B;
## `--running` the running bond, `--jagged-surface` the brick-jagged surface,
## `--jagged` / `--no-jagged` the brick-jagged caves (Docs/TerrainRegions.md
## 15, 14.9; WorldgenPresets.fit_top_flag).

const TILES := [Vector2i(0, 0), Vector2i(3, -2), Vector2i(-5, 4), Vector2i(8, 8), Vector2i(-12, -7),
		Vector2i(20, 3), Vector2i(-30, 15), Vector2i(41, -22)]


func _initialize() -> void:
	var presets = load("res://scripts/terrain/worldgen_presets.gd")
	BrickTerrain.configure(424242)
	BrickTerrain.set_generator(1)
	BrickTerrain.reset_gen_params()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--grid="):   # the ground's grid (TerrainGen2.md 24), 1: per column
			BrickTerrain.set_gen_params({"ground_grid": int(a.get_slice("=", 1))})
	BrickTerrain.set_flat_mode("--flat" in OS.get_cmdline_user_args())
	BrickTerrain.set_smooth_terrain(false)
	BrickTerrain.set_bond_top(true)
	var fill: Dictionary = presets.complete_bricks(presets.fit_top_flag())
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--offset="):   # odd courses' shift (TerrainGen2.md 24)
			fill["offset"] = int(a.get_slice("=", 1))
	print("bond %s, jagged surface %s" % [fill.bond, fill.jagged_surface])
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shapes="):
			for kv in a.substr(9).split(","):
				var p := kv.split(":")
				fill.shapes[p[0]] = float(p[1])
	print("shapes asked: %s" % [fill.shapes])
	var c0 := Time.get_ticks_msec()
	TerrainFit.configure(fill)
	TerrainFit.set_enabled(true)
	print("fit set-up (library + calibration): %d ms" % (Time.get_ticks_msec() - c0))
	var names := BrickTerrain.material_names()
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var groups := {"visible": {}, "tops": {}, "faces": {}, "surface": {}, "under": {}}
	var cells := {"visible": {}, "tops": {}, "faces": {}, "surface": {}, "under": {}}
	var loose := 0
	var total := 0
	var tris := 0
	var studs := 0
	var ms := 0.0
	var sec_bricks := 0
	var sec_tris := 0
	var one_wide := 0
	# Each drawn brick against its pattern brick (TerrainFit.brick_at, uncut):
	# whole, or a piece of one the ground cut. [whole, cut] by footprint.
	var whole_cut := {}
	var top_cut := {}
	var cut_why := {}
	var one_wide_near := [0, 0]
	var cut_from := {}
	var ones_where := {}
	var corner_where := {}
	for t: Vector2i in TILES:
		var d: Dictionary = BrickTerrain.build_tile(t.x, t.y)
		tris += int(d.get("triangle_count", 0))
		studs += int(d.get("stud_count", 0))
		ms += float(d.get("build_ms", 0.0))
		var b: PackedFloat32Array = d.get("overlay_bricks", PackedFloat32Array())
		# WHERE THE 1x1s SIT (TerrainGen2.md 23): each drawn cell's brick size,
		# then each 1x1's four sides in its course: air, ground in another
		# drawn 1x1 (a merge across a seam would make a 1x2), other ground.
		var at := {}
		for i in range(0, b.size(), 17):
			var w0 := roundi((b[i + 3] - b[i]) / stud)
			var d0 := roundi((b[i + 5] - b[i + 2]) / stud)
			var ct0 := floori((roundi(b[i + 4] / plate) - 1) / 3.0)
			var cl0 := floori(roundi(b[i + 1] / plate) / 3.0)
			for cc in range(cl0, ct0 + 1):
				for zz in range(roundi(b[i + 2] / stud), roundi(b[i + 2] / stud) + d0):
					for xx in range(roundi(b[i] / stud), roundi(b[i] / stud) + w0):
						at[Vector3i(xx, cc, zz)] = [w0 * d0, int(b[i + 6]), i]
		for i in range(0, b.size(), 17):
			var w1 := roundi((b[i + 3] - b[i]) / stud)
			var d1 := roundi((b[i + 5] - b[i + 2]) / stud)
			var nm1: String = names[int(b[i + 6])] if int(b[i + 6]) < names.size() else ""
			if w1 * d1 != 1 or nm1 in ["sand", "red sand", "gravel"]:
				continue
			var x1 := roundi(b[i] / stud)
			var z1 := roundi(b[i + 2] / stud)
			var c1 := floori((roundi(b[i + 4] / plate) - 1) / 3.0)
			var air := 0
			var mate := false
			for nb in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var q := Vector3i(x1 + nb.x, c1, z1 + nb.y)
				if BrickTerrain.solid_at(q.x, c1 * 3 + 1, q.z) == 0:
					air += 1
				elif at.has(q) and int(at[q][0]) == 1 and int(at[q][1]) == int(b[i + 6]):
					mate = true
			var kk := "air %d sides" % air if air >= 3 else ("next to a 1x1 (merge)" if mate else "air %d sides, no 1x1 beside" % air)
			ones_where[kk] = int(ones_where.get(kk, 0)) + 1
			if air == 2 and not mate:
				# A CORNER (TerrainGen2.md 28): the air beside it open to the
				# sky (a step or cliff face) or under ground (a cave wall).
				var under_ground := 0
				for nb in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					if BrickTerrain.solid_at(x1 + nb.x, c1 * 3 + 1, z1 + nb.y) == 0 \
							and floori(BrickTerrain.surface_plate(x1 + nb.x, z1 + nb.y) / 3.0) > c1:
						under_ground += 1
				var ck := "cave wall" if under_ground == 2 else ("open face" if under_ground == 0 else "both")
				corner_where[ck] = int(corner_where.get(ck, 0)) + 1
		for i in range(0, b.size(), 17):
			var w := roundi((b[i + 3] - b[i]) / stud)
			var dd := roundi((b[i + 5] - b[i + 2]) / stud)
			var mat := int(b[i + 6])
			total += 1
			var nm: String = names[mat] if mat < names.size() else "building"
			if nm in ["sand", "red sand", "gravel"]:
				loose += 1
				continue
			if mini(w, dd) == 1:
				one_wide += 1
			var key := "%dx%d" % [mini(w, dd), maxi(w, dd)]
			var x0 := roundi(b[i] / stud)
			var z0 := roundi(b[i + 2] / stud)
			var p1 := roundi(b[i + 4] / plate)
			var course := floori((p1 - 1) / 3.0)
			var pb: Dictionary = TerrainFit.brick_at(x0, course, z0)
			var whole := not pb.is_empty() and int(pb.x) == x0 and int(pb.z) == z0 					and int(pb.sx) == w and int(pb.sz) == dd
			var wc: Array = whole_cut.get(key, [0, 0])
			wc[0 if whole else 1] += 1
			whole_cut[key] = wc
			if not whole and not pb.is_empty():
				var pk := "%dx%d" % [mini(int(pb.sx), int(pb.sz)), maxi(int(pb.sx), int(pb.sz))]
				cut_from[pk] = int(cut_from.get(pk, 0)) + 1
				# Why it was cut: some of its pattern brick's cells are air
				# (a step, a cave), or all ground but the brick holds the
				# column's top course and the course under it (the top course
				# is laid apart), or other materials.
				var air := 0
				var tops := 0
				var n := 0
				var mats := {}
				for zz in range(int(pb.z), int(pb.z) + int(pb.sz)):
					for xx in range(int(pb.x), int(pb.x) + int(pb.sx)):
						for cc in range(int(pb.c), int(pb.c) + int(pb.h)):
							n += 1
							var m := BrickTerrain.solid_at(xx, cc * 3 + 1, zz)
							if m == 0:
								air += 1
								continue
							mats[m] = true
							if floori(BrickTerrain.surface_plate(xx, zz) / 3.0) == cc:
								tops += 1
				var why := "air" if air > 0 else ("top+under" if tops > 0 and tops < n else ("materials" if mats.size() > 1 else "other"))
				var wk := ("surface " if course >= floori(BrickTerrain.surface_plate(x0, z0) / 3.0) - 2 else "under ") + why
				cut_why[wk] = int(cut_why.get(wk, 0)) + 1
			var top := b[i + 10] > 0.5
			# The surface (what is seen walking about): the brick within two
			# courses of its column's top; under it, cave walls and overhangs.
			var near := course >= floori(BrickTerrain.surface_plate(x0, z0) / 3.0) - 2
			for tg in ["tops" if top else "faces", "surface" if near else "under"]:
				var tc: Array = top_cut.get(tg, [0, 0])
				tc[0 if whole else 1] += 1
				top_cut[tg] = tc
			if near:
				one_wide_near[0 if mini(w, dd) == 1 else 1] += 1
			for g in ["visible", "tops" if top else "faces", "surface" if near else "under"]:
				groups[g][key] = int(groups[g].get(key, 0)) + 1
				cells[g][key] = int(cells[g].get(key, 0)) + w * dd
		# A deep section under the tile (caves).
		var top_plate := BrickTerrain.surface_plate(t.x * 32 + 16, t.y * 32 + 16)
		var sy := floori(float(top_plate - 120) / BrickTerrain.get_deep_section_plates())
		var s: Dictionary = BrickTerrain.build_section(t.x, sy, t.y)
		sec_bricks += (s.get("overlay_bricks", PackedFloat32Array()) as PackedFloat32Array).size() / 17
		sec_tris += int(s.get("triangle_count", 0))
	# What cuts the top course (fit_top: a brick holds one column class, top
	# plate and material): neighbouring columns that differ.
	var pairs := 0
	var d_plate := 0
	var d_course := 0
	var d_mat := 0
	var mats := {}
	for t: Vector2i in TILES:
		for z in range(t.y * 32, t.y * 32 + 32):
			for x in range(t.x * 32, t.x * 32 + 32):
				var tp := BrickTerrain.surface_plate(x, z)
				var m := BrickTerrain.solid_at(x, tp, z)
				mats[m] = int(mats.get(m, 0)) + 1
				for nb in [Vector2i(1, 0), Vector2i(0, 1)]:
					var tp2 := BrickTerrain.surface_plate(x + nb.x, z + nb.y)
					var m2 := BrickTerrain.solid_at(x + nb.x, tp2, z + nb.y)
					pairs += 1
					if tp2 != tp:
						if floori(tp2 / 3.0) == floori(tp / 3.0):
							d_plate += 1
						else:
							d_course += 1
					elif m2 != m:
						d_mat += 1
	print("neighbouring columns: %d%% differ by plates within a course, %d%% by a course or more, %d%% same height other material" % [
			roundi(100.0 * d_plate / pairs), roundi(100.0 * d_course / pairs), roundi(100.0 * d_mat / pairs)])
	var mk: Array = mats.keys()
	mk.sort_custom(func(a, bb): return mats[a] > mats[bb])
	var ml := "top materials:"
	for m in mk.slice(0, 8):
		ml += " %s %d%%" % [names[m] if m < names.size() else str(m), roundi(100.0 * mats[m] / (TILES.size() * 1024))]
	print(ml)
	var n_tiles := TILES.size()
	print("a tile: %d bricks drawn (sand/gravel %d), %d triangles, %d studs, bake %.1f ms; a deep section: %d bricks, %d triangles" % [
			total / n_tiles, loose / n_tiles, tris / n_tiles, studs / n_tiles, ms / n_tiles,
			sec_bricks / n_tiles, sec_tris / n_tiles])
	print("one stud wide (ends read as 1x1 on a face): %d%% of bricks" % roundi(100.0 * one_wide / maxi(total - loose, 1)))
	var wl := "whole pattern bricks / cut pieces, by footprint:"
	var all_w := 0
	var all_c := 0
	for k in ["1x1", "1x2", "1x3", "1x4", "2x2", "2x3", "2x4", "2x6"]:
		var wc: Array = whole_cut.get(k, [0, 0])
		all_w += wc[0]
		all_c += wc[1]
		wl += "  %s %d/%d" % [k, wc[0], wc[1]]
	print(wl)
	for k in whole_cut:
		if not k in ["1x1", "1x2", "1x3", "1x4", "2x2", "2x3", "2x4", "2x6"]:
			all_w += whole_cut[k][0]
			all_c += whole_cut[k][1]
	print("drawn bricks cut by the ground: %d%%; cut from (pattern brick): %s" % [roundi(100.0 * all_c / maxi(all_w + all_c, 1)), cut_from])
	print("  why cut: %s" % cut_why)
	print("1x1s (not sand/gravel) by their sides in their course: %s" % ones_where)
	print("  the corners (air on 2 sides): %s" % corner_where)
	for g in top_cut:
		print("  %s: %d whole, %d pieces (%d%% pieces)" % [g, top_cut[g][0], top_cut[g][1], roundi(100.0 * top_cut[g][1] / maxi(top_cut[g][0] + top_cut[g][1], 1))])
	print("one stud wide at the surface: %d%%" % roundi(100.0 * one_wide_near[0] / maxi(one_wide_near[0] + one_wide_near[1], 1)))
	for g in ["visible", "tops", "faces", "surface", "under"]:
		var n := 0
		var c := 0
		for k in groups[g]:
			n += groups[g][k]
			c += cells[g][k]
		var keys: Array = groups[g].keys()
		keys.sort_custom(func(a, bb): return groups[g][a] > groups[g][bb])
		var line := "%s (%d bricks):" % [g, n]
		for k in keys.slice(0, 10):
			line += "  %s %d%% (area %d%%)" % [k, roundi(100.0 * groups[g][k] / n), roundi(100.0 * cells[g][k] / c)]
		print(line)
	quit()
