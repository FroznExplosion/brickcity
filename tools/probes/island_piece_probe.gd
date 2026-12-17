extends SceneTree

## Islands as their own piece (Docs/TerrainGen2.md 18). Headless.
##
##     godot --headless --path . --script res://tools/probes/island_piece_probe.gd
##
## What each check is for:
##
##   * island_window finds the tiles with an island, and says none where the
##     island spots reach no column (it is what the streamer bakes by).
##   * the split: with island pieces on, a tile's ground bake has nothing at
##     or over its islands' lowest plate where they are, and the island piece
##     has the islands -- triangles, colliders -- and nothing under its
##     lowest island plate (no floor of boxes in the sky under the islands).
##   * nothing lost: the ground bake and the island piece together draw about
##     what the one tall tile did, plus the ground under the islands, which
##     now has a top of its own (pieces, studs) instead of plain cut faces.
##   * the audit (BrickTerrain.audit_tile, terrain_audit_probe's counts) of
##     both parts: every face open air touches is drawn, no collider holds
##     open air, every such cell is collided.
##   * the ground's top under an island is the ground's (surface_plate stays
##     the island's top: trees and the player stand on the highest).
##   * off is as before: build_island is empty and build_tile has the islands.
##   * cost: interleaved rounds of the tall tile against ground + island
##     piece (ms and triangles), and the kept live cells' bytes.

var failures := 0
const TILES := 12


func _expect(ok: bool, what: String) -> void:
	if ok:
		print("  ok   ", what)
	else:
		failures += 1
		print("  FAIL ", what)


func _initialize() -> void:
	preload("res://scripts/terrain/worldgen_presets.gd").apply_fitted_flag()
	BrickTerrain.configure(424242)
	BrickTerrain.set_generator(1)
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_smooth_terrain(false)
	BrickTerrain.set_plate_steps(false)
	BrickTerrain.set_bond_top(true)
	BrickTerrain.set_deep_tier(true)
	TerrainFit.get_calibration()
	var tiles := _island_tiles()
	print("[island] %d island tiles: %s" % [tiles.size(), tiles])
	_expect(tiles.size() >= TILES, "island tiles found (%d)" % tiles.size())
	_check_window(tiles)
	_check_split(tiles)
	_check_audit(tiles)
	_check_off(tiles)
	_check_cost(tiles)
	BrickTerrain.set_island_pieces(false)
	print("[island] %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures > 0 else 0)


## Tiles with an island over some of their own columns, from a sparse scan.
func _island_tiles() -> Array[Vector2i]:
	var ts := BrickTerrain.get_tile_studs()
	var out: Array[Vector2i] = []
	for z in range(-9000, 9000, 47):
		for x in range(-9000, 9000, 53):
			if BrickTerrain.sky_island_at(x, z).x == 0:
				continue
			var t := Vector2i(floori(float(x) / ts), floori(float(z) / ts))
			if not out.has(t):
				out.append(t)
			if out.size() >= TILES:
				return out
	return out


func _check_window(tiles: Array[Vector2i]) -> void:
	BrickTerrain.set_island_pieces(true)
	var found := 0
	for t in tiles:
		var w := BrickTerrain.island_window(t.x, t.y)
		found += 1 if w.y >= w.x else 0
	_expect(found == tiles.size(), "island_window: every island tile has a window (%d of %d)" % [found, tiles.size()])
	# Tiles with no island column of their own: none.
	var ts := BrickTerrain.get_tile_studs()
	var empty_ok := 0
	var empty_n := 0
	for k in 40:
		var t := Vector2i(k * 7 - 140, 3 - k * 5)
		var any := false
		for lz in range(0, ts, 2):
			for lx in range(0, ts, 2):
				if BrickTerrain.sky_island_at(t.x * ts + lx, t.y * ts + lz).x > 0:
					any = true
		if any:
			continue
		empty_n += 1
		var w := BrickTerrain.island_window(t.x, t.y)
		empty_ok += 1 if w.y < w.x else 0
	_expect(empty_n > 10 and empty_ok == empty_n,
			"island_window: none where no island is (%d of %d)" % [empty_ok, empty_n])


## The lowest and highest vertex y of a bake's meshes (metres), and its boxes'.
func _span(d: Dictionary) -> Dictionary:
	var lo := INF
	var hi := -INF
	for key in ["mesh", "glass_mesh", "behind_mesh", "under_mesh"]:
		var arr = d.get(key, [])
		if not (arr is Array) or (arr as Array).is_empty():
			continue
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		for p in v:
			lo = minf(lo, p.y)
			hi = maxf(hi, p.y)
	var blo := INF
	var bhi := -INF
	var boxes: PackedFloat32Array = d.get("boxes", PackedFloat32Array())
	for i in range(0, boxes.size(), 6):
		blo = minf(blo, boxes[i + 1] - boxes[i + 4] * 0.5)
		bhi = maxf(bhi, boxes[i + 1] + boxes[i + 4] * 0.5)
	return {"lo": lo, "hi": hi, "blo": blo, "bhi": bhi}


func _check_split(tiles: Array[Vector2i]) -> void:
	var plate := BrickWorld.get_plate_metres()
	var ts := BrickTerrain.get_tile_studs()
	var ground_over := 0
	var island_under := 0
	var box_under := 0
	var no_isl := 0
	var pieces_off := 0
	var pieces_on := 0
	var tri_off := 0
	var tri_on := 0
	var studs_off := 0
	var studs_on := 0
	var ground_top := 0
	var ground_cols := 0
	for t in tiles:
		BrickTerrain.set_island_pieces(false)
		var off: Dictionary = BrickTerrain.build_tile(t.x, t.y)
		pieces_off += int(off.piece_count)
		tri_off += int(off.triangle_count)
		studs_off += int(off.stud_count)
		BrickTerrain.set_island_pieces(true)
		var w := BrickTerrain.island_window(t.x, t.y)
		var g: Dictionary = BrickTerrain.build_tile(t.x, t.y)
		var i: Dictionary = BrickTerrain.build_island(t.x, t.y)
		pieces_on += int(g.piece_count) + int(i.piece_count)
		tri_on += int(g.triangle_count) + int(i.triangle_count)
		studs_on += int(g.stud_count) + int(i.stud_count)
		var gs := _span(g)
		var is_ := _span(i)
		if int(i.triangle_count) == 0:
			no_isl += 1
		# The island piece: nothing under its lowest island plate.
		var floor_m := float(w.x) * plate
		if is_.lo < floor_m - 0.01:
			island_under += 1
			print("    island piece under its floor at %s: %.2f < %.2f" % [t, is_.lo, floor_m])
		if is_.blo < floor_m - 0.01:
			box_under += 1
			print("    island box under its floor at %s: %.2f < %.2f" % [t, is_.blo, floor_m])
		# The ground: its top under each island column is the ground's.
		for lz in range(0, ts, 3):
			for lx in range(0, ts, 3):
				var x := t.x * ts + lx
				var z := t.y * ts + lz
				var s := BrickTerrain.sky_island_at(x, z)
				if s.x == 0:
					continue
				ground_cols += 1
				# The ground bake's mesh never reaches the island's run.
				if gs.hi > float(s.y * 3) * plate + 0.01 and _ground_reaches(g, x - t.x * ts, z - t.y * ts, s.y * 3, plate):
					ground_over += 1
				if BrickTerrain.ground_surface_plate(x, z) < s.y * 3:
					ground_top += 1
	print("[island] off: %d pieces, %d triangles, %d studs; on (ground + islands): %d pieces, %d triangles, %d studs"
			% [pieces_off, tri_off, studs_off, pieces_on, tri_on, studs_on])
	_expect(no_isl == 0, "every island piece draws its island (%d empty)" % no_isl)
	_expect(island_under == 0, "no island piece triangle under its lowest island plate (%d tiles)" % island_under)
	_expect(box_under == 0, "no island piece collider under its lowest island plate (%d tiles)" % box_under)
	_expect(ground_over == 0, "the ground bake draws nothing in an island's run (%d columns)" % ground_over)
	_expect(ground_cols > 20 and ground_top == ground_cols,
			"ground_surface_plate under an island is the ground's (%d of %d)" % [ground_top, ground_cols])
	_expect(pieces_on > pieces_off, "the ground under the islands has top pieces (%d > %d)" % [pieces_on, pieces_off])


## Does bake `d`'s mesh have a vertex over tile column (lx, lz) at or over
## plate `p`? (Vertices of the column's cell square, x/z in tile metres.)
func _ground_reaches(d: Dictionary, lx: int, lz: int, p: int, plate: float) -> bool:
	var stud := BrickWorld.get_stud_metres()
	var arr = d.get("mesh", [])
	if not (arr is Array) or (arr as Array).is_empty():
		return false
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var x0 := (float(lx) + 0.25) * stud
	var x1 := (float(lx) + 0.75) * stud
	var z0 := (float(lz) + 0.25) * stud
	var z1 := (float(lz) + 0.75) * stud
	var y := float(p) * plate + 0.01
	for q in v:
		if q.y > y and q.x > x0 and q.x < x1 and q.z > z0 and q.z < z1:
			return true
	return false


func _check_audit(tiles: Array[Vector2i]) -> void:
	BrickTerrain.set_island_pieces(true)
	var undrawn := 0
	var exposed := 0
	var air_top := 0
	var air_cave := 0
	var bare := 0
	var ex := []
	for part in [0, 1]:
		BrickTerrain.set_thread_part(part)
		for t in tiles:
			var a: Dictionary = BrickTerrain.audit_tile(t.x, t.y, -2147483648)
			exposed += int(a.exposed)
			undrawn += int(a.undrawn)
			air_top += int(a.box_air_top)
			air_cave += int(a.box_air_cave)
			bare += int(a.uncollided)
			if int(a.undrawn) + int(a.box_air_top) + int(a.box_air_cave) + int(a.uncollided) > 0 and ex.size() < 6:
				ex.append([part, t, a.undrawn, a.box_air_top, a.box_air_cave, a.uncollided, a.examples, a.air_examples, a.bare_examples])
	BrickTerrain.set_thread_part(0)
	print("[island] audit, both parts: %d exposed, %d undrawn, air in boxes %d top %d cave, %d bare %s"
			% [exposed, undrawn, air_top, air_cave, bare, ex])
	_expect(undrawn == 0, "audit: every exposed face of both parts is drawn (%d)" % undrawn)
	_expect(air_top == 0 and air_cave == 0, "audit: no collider holds open air (%d, %d)" % [air_top, air_cave])
	_expect(bare == 0, "audit: every solid cell open air touches is collided (%d)" % bare)


func _check_off(tiles: Array[Vector2i]) -> void:
	BrickTerrain.set_island_pieces(false)
	var plate := BrickWorld.get_plate_metres()
	var empty := 0
	var tall := 0
	for t in tiles:
		var i: Dictionary = BrickTerrain.build_island(t.x, t.y)
		empty += 1 if (i.get("mesh", []) as Array).is_empty() else 0
		var d: Dictionary = BrickTerrain.build_tile(t.x, t.y)
		var w_lo := 1 << 30
		var ts := BrickTerrain.get_tile_studs()
		for lz in range(0, ts, 3):
			for lx in range(0, ts, 3):
				var s := BrickTerrain.sky_island_at(t.x * ts + lx, t.y * ts + lz)
				if s.x > 0:
					w_lo = mini(w_lo, s.y * 3)
		if w_lo < 1 << 30 and _span(d).hi > float(w_lo) * plate:
			tall += 1
	_expect(empty == tiles.size(), "off: build_island is empty (%d of %d)" % [empty, tiles.size()])
	_expect(tall == tiles.size(), "off: build_tile still draws the islands (%d of %d)" % [tall, tiles.size()])


func _check_cost(tiles: Array[Vector2i]) -> void:
	var t_off := 0.0
	var t_g := 0.0
	var t_i := 0.0
	for round in 3:
		for t in tiles:
			BrickTerrain.set_island_pieces(false)
			BrickTerrain.clear_region_cache()
			t_off += float(BrickTerrain.build_tile(t.x, t.y).build_ms)
			BrickTerrain.set_island_pieces(true)
			BrickTerrain.clear_region_cache()
			t_g += float(BrickTerrain.build_tile(t.x, t.y).build_ms)
			t_i += float(BrickTerrain.build_island(t.x, t.y).build_ms)
	var n := 3.0 * tiles.size()
	print("[island] bake ms a tile, 3 rounds interleaved, new field each bake: tall %.1f; ground %.1f + island %.1f = %.1f"
			% [t_off / n, t_g / n, t_i / n, (t_g + t_i) / n])
	# Live cells kept: the tall tiles' against the ground's.
	for on in [false, true]:
		BrickTerrain.set_island_pieces(on)
		BrickTerrain.clear_region_cache()
		BrickTerrain.get_tile_pack_stats(true)
		for t in tiles:
			BrickTerrain.build_tile(t.x, t.y)
		var st := BrickTerrain.get_tile_pack_stats(false)
		print("[island] pieces %s: live cells kept %d tiles, %.1f MB" % ["on" if on else "off", int(st.live_kept), float(st.live_bytes) / 1048576.0])
