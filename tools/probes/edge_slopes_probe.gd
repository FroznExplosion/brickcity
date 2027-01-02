extends SceneTree

## THE GROUND'S DETAIL LAYER (Docs/TerrainRegions.md 14), headless.
##
##     godot --headless --path . --script res://tools/probes/edge_slopes_probe.gd [-- --fitted]
##
## What each check is for:
##
##   * off, none: with BrickTerrain.set_edge_slopes(false) a tile or a cave
##     section has no detail pieces -- every scene but the mine world is as
##     it was.
##   * on, some: the mine world's ground has one-course steps, so tiles get
##     slopes (else the layer is drawn for nothing and nobody would notice).
##   * at a step: every straight or curved slope stands on the lower ground
##     with the step one course higher behind it, its top flush with the upper
##     ground -- placed by the terrain, not scattered. A 2-deep one's second
##     cell is on the same lower ground.
##   * corners: an inside corner has a step on both its near sides, an
##     outside corner the upper ground's corner diagonal from it.
##   * tiles: on a flat top, one plate over it.
##   * a layer only: the tile's surface mesh and colliders are the same with
##     the layer on or off (no collision, nothing in the brick store).
##   * nothing under them: no rock or tuft stands on a piece's cells. Studs
##     stay (hidden inside the piece, there when it has faded); a slope's
##     surface is higher than a stud over every one of its cells.
##   * as generated only: a pit dug one course deep in flat ground gets no
##     pieces round its floor (digging and building never grow pieces).
##   * rocks and tufts too (MinePuzzles.md 12): a patch whose top course is
##     cleared and laid back exactly as it was (a puzzle site's floor) gets
##     none, the rest of the tile keeps its own; edits gone, they come back.
##   * breaking (14.4): a shot down into a gentle slope finds it
##     (TerrainTile.detail_hit, from the tile's own arrays), breaks it and only
##     it (the next bake has one fewer, the rest as they were), and the
##     broken list brought back empty brings it back. Collision: the tile's
##     ramps body holds one wedge a walkable piece (2 deep), none for the rest.
##   * placing (14.6): a tile and a gentle slope put on a flat top are in
##     the next bake (the slope with its wedge), named by place_detail's
##     key; the save list round-trips; filling the cell a piece stands in
##     takes it out (take_placed_in) and the bake is as before; a broken
##     piece falls as debris (its own mesh, a body).
##   * caves: the deep sections get slopes (upright on cave floors, upside
##     down under roofs) and spikes; with the sky light on a cave's pieces
##     carry its darkness (lit from the faces they stand against).
##   * shared corner node (14.12): inverted corners are drawn in the upright
##     corners' node (TerrainTile.DETAIL_GUESTS), after its own instances,
##     and make no node of their own -- one MultiMesh fewer a cave section.

var failures := 0
const TILE := 32
const KEYS := ["slopes", "slopes_long", "slopes_curved", "slope_corners_in", "slope_corners_out",
		"detail_tiles", "spikes", "slopes_tall2", "slopes_tall3", "side_studs", "shore_tiles", "shore_plates",
		"round_plates", "brackets", "slope_corners_inv_in", "slope_corners_inv_out"]
## Caves' only (counted with the caves).
const CAVE_KEYS := ["spikes", "slope_corners_inv_in", "slope_corners_inv_out"]
var stud := 0.0
var plate := 0.0
var sea_top := 0


func _initialize() -> void:
	# Deferred: a tile goes into the tree (root is in it only from the first frame).
	_run.call_deferred()


func _run() -> void:
	preload("res://scripts/terrain/worldgen_presets.gd").apply_fitted_flag()
	# -- --busy-ground: the old rolls a piece (calm ground off, TerrainGen2 31).
	BrickTerrain.set_calm_ground(not "--busy-ground" in OS.get_cmdline_user_args())
	BrickTerrain.configure(424242)
	BrickTerrain.set_generator(1)
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_flat_mode(false)
	BrickTerrain.set_smooth_terrain(false)
	BrickTerrain.set_plate_steps(false)
	BrickTerrain.set_slope_pieces(false)
	BrickTerrain.set_bond_top(true)
	BrickTerrain.set_coarse_smooth_step(0)
	BrickTerrain.set_sky_light(true)
	BrickTerrain.clear_terrain_edits()
	stud = BrickWorld.get_stud_metres()
	plate = BrickWorld.get_plate_metres()
	var tiles: Array[Vector2i] = []
	for i in 8:
		tiles.append(Vector2i(i * 5 - 20, 17 - i * 3))
	# And the steepest tiles round about (cliffs: three-course steps, faces).
	tiles.append_array(_steep_tiles(3))
	# A sea through the probe's ground (its lowest quarter), for the shores.
	var tops: Array[int] = []
	for t in tiles:
		for k in 16:
			tops.append(floori(BrickTerrain.surface_plate(t.x * TILE + (k % 4) * 8, t.y * TILE + int(k / 4) * 8) / 3.0))
	tops.sort()
	sea_top = tops[tops.size() / 4]
	BrickFluid.reset((sea_top + 1) * 3 * BrickWorld.get_plate_metres() - 0.01, true)
	sea_top = BrickFluid.get_sea_course() - 1
	# And tiles ON that shore: the eleven had 3 shore cells between them on
	# 2026-12-22, too few for a kind 1 cell in 6 takes (the round plates).
	# Only for the pieces' own checks: the later ones keep the eleven.
	var inland := tiles.duplicate()
	for t in _shore_tiles(4):
		if t not in tiles:
			tiles.append(t)

	BrickTerrain.set_edge_slopes(false)
	var off := {}
	var none := 0
	for t in tiles:
		var d: Dictionary = BrickTerrain.build_tile(t.x, t.y)
		off[t] = d
		none += _count(d)
	_expect(none == 0, "off: no detail pieces (%d)" % none)

	BrickTerrain.set_edge_slopes(true)
	var n := {}
	var bad := 0
	var first_bad := ""
	var same_mesh := 0
	var under := 0
	var lit_sum := 0.0
	var lit_n := 0
	for t in tiles:
		var d: Dictionary = BrickTerrain.build_tile(t.x, t.y)
		var o: Dictionary = off[t]
		if _mesh_size(d) == _mesh_size(o) and (d.get("boxes") as PackedFloat32Array) == (o.get("boxes") as PackedFloat32Array):
			same_mesh += 1
		var ss := int(d.get("stud_stride", 16))
		var base := Vector2i(t.x * TILE, t.y * TILE)
		var taken := {}
		for key in KEYS:
			var buf: PackedFloat32Array = d.get(key, PackedFloat32Array())
			for i in range(0, buf.size(), ss):
				var X := Vector3(buf[i], buf[i + 4], buf[i + 8])
				var Y := Vector3(buf[i + 1], buf[i + 5], buf[i + 9])
				var Z := Vector3(buf[i + 2], buf[i + 6], buf[i + 10])
				var org := Vector3(buf[i + 3], buf[i + 7], buf[i + 11])
				# On the column's top (the surface rule), or a cave's piece
				# inside the tile (the voxel rule, checked with the caves).
				var cornered: bool = key.begins_with("slope_corners") or key == "detail_tiles" \
						or key == "round_plates"
				var probe := org + ((X.normalized() + Z.normalized()) if cornered else Z.normalized()) * stud * 0.5
				var pc := base + Vector2i(floori(probe.x / stud), floori(probe.z / stud))
				var on_top := absf(org.y - (BrickTerrain.surface_plate(pc.x, pc.y) + 1) * plate) < 0.001
				if key == "side_studs" or key == "brackets":
					on_top = true   # on a face: its own check
				if Y.y < 0.0 or key in CAVE_KEYS or not on_top:
					n["(caves)"] = int(n.get("(caves)", 0)) + 1
					continue
				n[key] = int(n.get(key, 0)) + 1
				if ss == 20:
					lit_sum += buf[i + 16]
					lit_n += 1
				var why := _check_piece(key, base, X, Z, org, taken)
				if why != "":
					bad += 1
					if first_bad == "":
						first_bad = "tile %s %s: %s" % [t, key, why]
		for key in ["pebbles", "tufts"]:
			var b: PackedFloat32Array = d.get(key, PackedFloat32Array())
			for i in range(0, b.size(), 16):
				if taken.has(Vector2i(floori(b[i + 3] / stud), floori(b[i + 11] / stud))):
					under += 1
	print("    surface pieces in %d tiles (8 + 3 steep, the rest on the shore): %s" % [tiles.size(), n])
	_expect(int(n.get("slopes", 0)) + int(n.get("slopes_long", 0)) > 0, "on: tiles have slopes")
	for key in KEYS:
		if key == "detail_tiles" and BrickTerrain.get_calm_ground():
			# Calm ground lays its tiles as whole bricks in patches, no extra
			# detail tiles (TerrainGen2 31).
			_expect(int(n.get(key, 0)) == 0, "calm ground: no detail tiles (%d)" % int(n.get(key, 0)))
		elif not key in CAVE_KEYS:
			_expect(int(n.get(key, 0)) > 0, "%s occur on the surface (%d)" % [key, int(n.get(key, 0))])
	_expect(bad == 0, "every piece where its rule puts it (%d off; %s)" % [bad, first_bad])
	_expect(same_mesh == tiles.size(), "a layer only: surface mesh and colliders the same (%d of %d tiles)" % [same_mesh, tiles.size()])
	_expect(under == 0, "no rock or tuft on a piece's cells (%d)" % under)
	_expect(lit_n > 0 and lit_sum / lit_n > 0.8, "surface pieces lit by the open sky (mean %.2f of %d)" % [
			lit_sum / maxf(lit_n, 1), lit_n])
	var lowest := INF
	for depth in [1, 2]:
		var hgt := PieceMeshes.slope(depth).get_aabb().size.y
		var lip := PieceMeshes.PLATE * 0.35
		var front := (float(depth) - 0.5) * stud + PieceMeshes.STUD_R
		lowest = minf(lowest, lip + (hgt - lip) * (1.0 - front / (float(depth) * stud)))
	_expect(lowest > PieceMeshes.STUD_H, "a slope hides the studs under it (%.3f m over them at the least, a stud %.3f)" % [
			lowest, PieceMeshes.STUD_H])

	tiles = inland
	_check_break(tiles)
	_check_place(tiles[0])
	_check_pit(tiles[3])
	_check_scatter(tiles)
	_check_caves(tiles)
	_check_lake()

	BrickTerrain.clear_terrain_edits()
	BrickFluid.reset(0.0, false)
	BrickTerrain.set_edge_slopes(false)
	BrickTerrain.set_sky_light(false)
	BrickTerrain.set_deep_tier(false)
	BrickTerrain.set_generator(0)
	BrickTerrain.set_bond_top(false)
	BrickTerrain.set_coarse_smooth_step(8)
	print("[slopes] %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures > 0 else 0)


## "" when a surface piece stands where its rule puts it; else why not.
## Marks its cells (tile-local) in `taken`.
func _check_piece(key: String, base: Vector2i, X: Vector3, Z: Vector3, org: Vector3, taken: Dictionary) -> String:
	var xn := X.normalized()
	var zn := Z.normalized()
	var cell := func(p: Vector3) -> Vector2i:
		return base + Vector2i(floori(p.x / stud), floori(p.z / stud))
	var top := func(c: Vector2i) -> int:
		return BrickTerrain.surface_plate(c.x, c.y)
	match key:
		"slopes", "slopes_long", "slopes_curved":
			var depth := 1 if key == "slopes" else 2
			var first: Vector2i = cell.call(org + zn * stud * 0.5)
			var lo: int = top.call(first)
			var wall: Vector2i = cell.call(org - zn * stud * 0.5)
			if top.call(wall) != lo + 3:
				return "step behind %s is %d, ground %d" % [wall, top.call(wall), lo]
			if absf(org.y - (lo + 1) * plate) > 0.001:
				return "not on the ground at %s" % first
			for q in depth:
				var c: Vector2i = cell.call(org + zn * stud * (0.5 + q))
				if top.call(c) != lo:
					return "cell %s not level" % c
				taken[c - base] = true
		"slopes_tall2", "slopes_tall3":
			var rise := 2 if key == "slopes_tall2" else 3
			var first: Vector2i = cell.call(org + zn * stud * 0.5)
			var lo: int = top.call(first)
			var wall: Vector2i = cell.call(org - zn * stud * 0.5)
			if top.call(wall) != lo + 3 * rise:
				return "tall step behind %s is %d, ground %d" % [wall, top.call(wall), lo]
			for q in (2 if rise == 2 else 1):
				taken[cell.call(org + zn * stud * (0.5 + q)) - base] = true
		"side_studs":
			var out_dir := Z.cross(X).normalized()   # the stud's Y: out of the face (X = Y x Z)
			var behind: Vector2i = cell.call(org - out_dir * stud * 0.5)
			var front: Vector2i = cell.call(org + out_dir * stud * 0.5)
			var plate_y := roundi(org.y / plate - 1.5)
			if top.call(behind) <= plate_y or top.call(front) >= plate_y:
				return "side stud at %s not on a face (behind %d, front %d, at %d)" % [behind, top.call(behind),
						top.call(front), plate_y]
		"shore_plates":
			# Its land stud on the shore, its far stud over the water, that
			# water cell beside no other land.
			var c: Vector2i = cell.call(org + zn * stud * 0.5)
			var w: Vector2i = cell.call(org + zn * stud * 1.5)
			if floori(top.call(c) / 3.0) != sea_top or floori(top.call(w) / 3.0) >= sea_top:
				return "shore plate at %s: land %d, water %d, sea %d" % [c, floori(top.call(c) / 3.0),
						floori(top.call(w) / 3.0), sea_top]
			if absf(org.y - (top.call(c) + 1) * plate) > 0.001:
				return "shore plate not on its shore at %s" % c
			for dd in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				if w + dd != c and floori(top.call(w + dd) / 3.0) >= sea_top:
					return "shore plate's water %s has land at %s too" % [w, w + dd]
			taken[c - base] = true
		"brackets":
			# Two face cells side by side in one course, the face four
			# courses or more over the ground in front, a course clear over it.
			var out_dir := Z.cross(X).normalized()
			var course := roundi(org.y / plate)
			if course % 3 != 0:
				return "bracket at %s not at a course's foot (plate %d)" % [org, course]
			@warning_ignore("integer_division")
			var c := course / 3
			for q in 2:
				var behind: Vector2i = cell.call(org + xn * stud * (0.5 + q) - out_dir * stud * 0.5)
				var front: Vector2i = cell.call(org + xn * stud * (0.5 + q) + out_dir * stud * 0.5)
				var bc := floori(top.call(behind) / 3.0)
				var fc := floori(top.call(front) / 3.0)
				if bc <= c or fc > c - 2 or bc - fc < 4 or BrickTerrain.solid_at(behind.x, course + 1, behind.y) == 0:
					return "bracket cell %d at %s not on a cliff face (behind %d, front %d, course %d)" % [
							q, behind, bc, fc, c]
		"shore_tiles", "round_plates":
			var c: Vector2i = cell.call(org + Vector3(0.5, 0.0, 0.5) * stud)
			var lo: int = top.call(c)
			if floori(lo / 3.0) != sea_top:
				return "shore at %s not at the sea's top (%d, sea %d)" % [c, floori(lo / 3.0), sea_top]
			var wet := false
			for dd in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				wet = wet or floori(top.call(c + dd) / 3.0) < sea_top
			if not wet:
				return "shore at %s has no sea beside it" % c
			taken[c - base] = true
		"slope_corners_in", "slope_corners_out":
			var c: Vector2i = cell.call(org + (xn + zn) * stud * 0.5)
			var lo: int = top.call(c)
			taken[c - base] = true
			if key == "slope_corners_in":
				var wa: Vector2i = cell.call(org + (zn - xn) * stud * 0.5)
				var wb: Vector2i = cell.call(org + (xn - zn) * stud * 0.5)
				if top.call(wa) != lo + 3 or top.call(wb) != lo + 3:
					return "inside corner %s: sides %d, %d, ground %d" % [c, top.call(wa), top.call(wb), lo]
			else:
				var dg: Vector2i = cell.call(org - (xn + zn) * stud * 0.5)
				if top.call(dg) != lo + 3:
					return "outside corner %s: diagonal %d, ground %d" % [c, top.call(dg), lo]
		"detail_tiles":
			var w := roundi(X.length())
			var dd := roundi(Z.length())
			var c0: Vector2i = cell.call(org + Vector3(0.5, 0.0, 0.5) * stud)
			var lo: int = top.call(c0)
			if absf(org.y - (lo + 1) * plate) > 0.001:
				return "tile not on its brick at %s" % c0
			for dz in dd:
				for dx in w:
					var c := c0 + Vector2i(dx, dz)
					if top.call(c) != lo:
						return "tile over uneven ground at %s" % c
					taken[c - base] = true
	return ""


## A pit one course deep dug in flat ground: its floor is the ground one
## course under its rim all round -- a step on every side -- and must get no
## piece (edited ground).
func _check_pit(t: Vector2i) -> void:
	# Anywhere in the tile but its 2-stud edge, from the middle out: with
	# cliffs everywhere (Docs/TerrainRegions.md 15.11) the middle 14 x 14
	# had no 5 x 5 flat.
	var c := Vector2i(t.x * TILE + 16, t.y * TILE + 16)
	var found := false
	var spots: Array[Vector2i] = []
	for z in range(t.y * TILE + 2, t.y * TILE + TILE - 2):
		for x in range(t.x * TILE + 2, t.x * TILE + TILE - 2):
			spots.append(Vector2i(x, z))
	var mid := c
	spots.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return (a - mid).length_squared() < (b - mid).length_squared())
	for sp in spots:
		var x := sp.x
		var z := sp.y
		var tp := BrickTerrain.surface_plate(x, z)
		var flat := true
		for dz in range(-2, 3):
			for dx in range(-2, 3):
				flat = flat and BrickTerrain.surface_plate(x + dx, z + dz) == tp
		if flat:
			c = Vector2i(x, z)
			found = true
			break
	if not found:
		_expect(false, "found flat ground for the pit")
		return
	var tp := BrickTerrain.surface_plate(c.x, c.y)
	BrickTerrain.fill_box(Vector3i(c.x, tp - 2, c.y), Vector3i(c.x, tp, c.y), 0, false)
	var d: Dictionary = BrickTerrain.build_tile(t.x, t.y)
	var ss := int(d.get("stud_stride", 16))
	var hits := 0
	for key in KEYS:
		var buf: PackedFloat32Array = d.get(key, PackedFloat32Array())
		for i in range(0, buf.size(), ss):
			var p := Vector3(buf[i + 3], buf[i + 7], buf[i + 11])
			var q := Vector2i(t.x * TILE + floori(p.x / stud), t.y * TILE + floori(p.z / stud))
			if absi(q.x - c.x) <= 1 and absi(q.y - c.y) <= 1 and p.y > (tp - 3) * plate and p.y < (tp + 1) * plate - 0.01:
				hits += 1
	_expect(BrickTerrain.surface_plate(c.x, c.y) == tp - 3 and hits == 0,
			"a pit dug one course deep gets no pieces (%d at %s)" % [hits, c])
	BrickTerrain.clear_terrain_edits()


## Rocks and tufts on the ground as generated only: the top course of a
## 12 x 12 patch round a tile's first rock cleared and written back as it was
## (the same cells, but edits): none in the patch, the rest as before.
func _check_scatter(tiles: Array[Vector2i]) -> void:
	# The tile with the most, the patch round its middle one.
	var t := Vector2i.MAX
	var cells0: Array[Vector2i] = []
	for tt in tiles:
		var cs := _scatter_cells(tt, BrickTerrain.build_tile(tt.x, tt.y))
		if cs.size() > cells0.size():
			cells0 = cs
			t = tt
	if cells0.size() < 4:
		_expect(false, "a tile with rocks or tufts (%d)" % cells0.size())
		return
	var mid := Vector2i(t.x * TILE + TILE / 2, t.y * TILE + TILE / 2)
	var c: Vector2i = cells0[0]
	for q in cells0:
		if (q - mid).length_squared() < (c - mid).length_squared():
			c = q
	var lo := c - Vector2i(6, 6)
	var hi := c + Vector2i(5, 5)
	var inside := func(q: Vector2i) -> bool:
		return q.x >= lo.x and q.x <= hi.x and q.y >= lo.y and q.y <= hi.y
	# Away from it: a rock up to 3 studs wide starting in the patch has its
	# middle just past the edge.
	var far := func(q: Vector2i) -> bool:
		return q.x < lo.x - 3 or q.x > hi.x + 3 or q.y < lo.y - 3 or q.y > hi.y + 3
	var in0 := cells0.filter(inside).size()
	var out0 := cells0.filter(far).size()
	for x in range(lo.x, hi.x + 1):
		for z in range(lo.y, hi.y + 1):
			var tp := BrickTerrain.surface_plate(x, z)
			var c0 := floori(tp / 3.0) * 3
			for y in range(c0, tp + 1):
				var m := BrickTerrain.solid_at(x, y, z)
				BrickTerrain.fill_box(Vector3i(x, y, z), Vector3i(x, y, z), 0, false)
				BrickTerrain.fill_box(Vector3i(x, y, z), Vector3i(x, y, z), m, false)
	var cells1 := _scatter_cells(t, BrickTerrain.build_tile(t.x, t.y))
	var in1 := cells1.filter(inside).size()
	_expect(in0 > 0 and in1 == 0, "a top course laid back as it was grows no rocks or tufts (%d before, %d after)" % [in0, in1])
	var out1 := cells1.filter(far).size()
	_expect(out1 == out0, "the rest of the tile keeps its own (%d, %d before)" % [out1, out0])
	BrickTerrain.clear_terrain_edits()
	var cells2 := _scatter_cells(t, BrickTerrain.build_tile(t.x, t.y))
	_expect(cells2.size() == cells0.size(), "the edits gone, they come back (%d of %d)" % [cells2.size(), cells0.size()])


## The cells (world studs) of a tile's rocks and tufts.
func _scatter_cells(t: Vector2i, d: Dictionary) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for key in ["pebbles", "tufts"]:
		var b: PackedFloat32Array = d.get(key, PackedFloat32Array())
		for i in range(0, b.size(), 16):
			out.append(Vector2i(t.x * TILE + floori(b[i + 3] / stud), t.y * TILE + floori(b[i + 11] / stud)))
	return out


## The deep sections under the probe's tiles: slopes upright and upside
## down, spikes, and their light.
func _check_caves(tiles: Array[Vector2i]) -> void:
	BrickTerrain.set_deep_tier(true)
	var up := 0
	var down := 0
	var spikes := 0
	var tall := 0
	var dark := 0
	var all := 0
	var inv := {}
	var inv_bad := 0
	var inv_dark := 0
	var inv_first := ""
	for t in tiles:
		var top := BrickTerrain.deep_top(t.x, t.y)
		var sy := floori(float(top - 1) / BrickTerrain.get_deep_section_plates())
		for k in 4:
			var d: Dictionary = BrickTerrain.build_section(t.x, sy - k, t.y)
			var ss := int(d.get("stud_stride", 16))
			for key in KEYS:
				var buf: PackedFloat32Array = d.get(key, PackedFloat32Array())
				for i in range(0, buf.size(), ss):
					all += 1
					if key.begins_with("slope_corners_inv"):
						inv[key] = int(inv.get(key, 0)) + 1
						if ss == 20 and buf[i + 16] < 0.5:
							inv_dark += 1
						var why := _check_inv_corner(key, Vector2i(t.x * TILE, t.y * TILE), buf, i)
						if why != "":
							inv_bad += 1
							if inv_first == "":
								inv_first = why
						continue
					if key == "spikes":
						spikes += 1
					elif key.begins_with("slopes_tall"):
						tall += 1
					elif buf[i + 5] < 0.0:
						down += 1
					else:
						up += 1
					if ss == 20 and buf[i + 16] < 0.5:
						dark += 1
	print("    caves: %d slopes on floors, %d under roofs (%d of them tall), %d spikes; %d of %d in the dark" % [
			up, down, tall, spikes, dark, all])
	_expect(up > 0 and down > 0 and spikes > 0, "caves get floor slopes, roof slopes and spikes")
	# With the brick-jagged caves a cave's edge follows the pattern bricks,
	# and the odd course offset never lines a seam up two courses running:
	# every cave step is one course, so no tall slopes (TerrainGen2 28.1).
	if bool(TerrainFit.get_configured().get("jagged_caves", false)) and TerrainFit.get_enabled():
		print("    caves: brick-jagged, every step one course; no tall slopes expected (%d)" % tall)
	else:
		_expect(tall > 0, "caves' two- and three-course steps get tall slopes (%d)" % tall)
	_expect(dark > 0, "cave pieces carry the cave's darkness")
	print("    caves: inverted corners %s, %d in the dark" % [inv, inv_dark])
	_expect(int(inv.get("slope_corners_inv_in", 0)) > 0 and int(inv.get("slope_corners_inv_out", 0)) > 0,
			"caves' roofs get inverted inside and outside corners (%s)" % [inv])
	_expect(inv_bad == 0, "every inverted corner under a roof where its rule puts it (%d off; %s)" % [inv_bad, inv_first])
	var inv_n := int(inv.get("slope_corners_inv_in", 0)) + int(inv.get("slope_corners_inv_out", 0))
	_expect(inv_n > 0 and inv_dark * 2 > inv_n, "inverted corners carry the cave's darkness (%d of %d)" % [inv_dark, inv_n])
	_check_shared_corners(tiles)
	_check_no_slopes(tiles)


## A world without slopes (the Smooth preset's "slopes": false; TerrainGen2
## 32.2): no slope or corner on the surface or in the caves, every other piece
## -- the spikes above all -- and the mesh as they are with them.
func _check_no_slopes(tiles: Array[Vector2i]) -> void:
	var left := 0
	var gone := 0
	var spikes := 0
	var other := 0
	for t in tiles:
		var sy := floori(float(BrickTerrain.deep_top(t.x, t.y) - 1) / BrickTerrain.get_deep_section_plates())
		for k in range(-1, 3):   # -1: the surface tile
			var got := []
			for on in [true, false]:
				BrickTerrain.set_world_slopes(on)
				got.append(BrickTerrain.build_tile(t.x, t.y) if k < 0 else BrickTerrain.build_section(t.x, sy - k, t.y))
			for key in KEYS:
				var a: PackedFloat32Array = got[0].get(key, PackedFloat32Array())
				var b: PackedFloat32Array = got[1].get(key, PackedFloat32Array())
				if key.begins_with("slope"):
					gone += a.size()
					left += b.size()
				elif k < 0 and key in ["detail_tiles", "shore_tiles", "shore_plates", "round_plates"]:
					pass   # these may take a surface step a slope had
				elif a != b:
					other += 1
					print("    slopes off: ", key, " ", t, " ", "surface" if k < 0 else "section", " ", a.size(), " -> ", b.size())
				if key == "spikes":
					spikes += b.size()
			if got[0].get("mesh", []) != got[1].get("mesh", []):
				other += 1
	BrickTerrain.set_world_slopes(true)
	_expect(gone > 0 and left == 0, "slopes off: none on the surface or in the caves (%d floats with them, %d without)" % [gone, left])
	_expect(spikes > 0 and other == 0, "slopes off: the same spikes, other pieces and mesh (%d differ)" % other)


## One node for two kinds (TerrainRegions.md 14.12): an inverted corner is
## drawn in its upright kind's node (TerrainTile.DETAIL_GUESTS), after that
## kind's own, so the guest makes no node of its own and a broken guest's
## instance is found at that offset.
func _check_shared_corners(tiles: Array[Vector2i]) -> void:
	var d := {}
	for t in tiles:
		var top := BrickTerrain.deep_top(t.x, t.y)
		var sy := floori(float(top - 1) / BrickTerrain.get_deep_section_plates())
		for k in 4:
			var s: Dictionary = BrickTerrain.build_section(t.x, sy - k, t.y)
			if (s.get("slope_corners_inv_in", PackedFloat32Array()) as PackedFloat32Array).size() > 0:
				d = s
				break
		if not d.is_empty():
			break
	if d.is_empty():
		_expect(false, "shared corner node: a cave section with inverted corners to test")
		return
	var tile := TerrainTile.new()
	root.add_child(tile)
	tile.build(0, 0, StandardMaterial3D.new(), d)
	var ss := int(d.get("stud_stride", 16))
	var own: PackedFloat32Array = d.get("slope_corners_in", PackedFloat32Array())
	var guest: PackedFloat32Array = d.get("slope_corners_inv_in", PackedFloat32Array())
	var mi := tile.get_node_or_null(^"SlopeCornersIn") as MultiMeshInstance3D
	var n: int = mi.multimesh.instance_count if mi != null else -1
	_expect(tile.get_node_or_null(^"SlopeCornersInvIn") == null and tile.get_node_or_null(^"SlopeCornersInvOut") == null,
			"shared corner node: inverted corners make no node of their own")
	@warning_ignore("integer_division")
	_expect(n == (own.size() + guest.size()) / ss,
			"shared corner node: the inside corners' node holds both kinds (%d, want %d + %d)" % [n, own.size() / ss, guest.size() / ss])
	# The node's buffer as uploaded (headless, the MultiMesh reads back blank).
	var joined := tile._detail_buffer("SlopeCornersIn")
	var want := tile._instance_xf(guest, 0)
	var got := tile._instance_xf(joined, own.size()) if joined.size() > own.size() else Transform3D()
	_expect(got.origin.is_equal_approx(want.origin) and got.basis.is_equal_approx(want.basis),
			"shared corner node: the first inverted corner is right after the upright ones (%s vs %s)" % [got.origin, want.origin])
	tile.queue_free()


## "" when an inverted corner hangs where its rule puts it: under a roof
## course (solid over its cell, air in it), an inside one with a step one
## course down on both its near sides, an outside one the lower roof's corner
## diagonal from it; else why not.
func _check_inv_corner(key: String, base: Vector2i, b: PackedFloat32Array, i: int) -> String:
	var X := Vector3(b[i], b[i + 4], b[i + 8])
	var Y := Vector3(b[i + 1], b[i + 5], b[i + 9])
	var Z := Vector3(b[i + 2], b[i + 6], b[i + 10])
	var org := Vector3(b[i + 3], b[i + 7], b[i + 11])
	if Y.y >= 0.0:
		return "%s not hung (Y %s)" % [key, Y]
	var xn := X.normalized()
	var zn := Z.normalized()
	if X.cross(Y).dot(Z) <= 0.0:
		return "%s mirrored, not turned" % key
	var cell := func(p: Vector3) -> Vector2i:
		return base + Vector2i(floori(p.x / stud), floori(p.z / stud))
	var roof := roundi(org.y / plate)   # the roof course's foot plate
	var c: Vector2i = cell.call(org + (xn + zn) * stud * 0.5)
	if BrickTerrain.solid_at(c.x, roof + 1, c.y) == 0 or BrickTerrain.solid_at(c.x, roof - 2, c.y) != 0:
		return "%s at %s not under a roof (plate %d)" % [key, c, roof]
	var walls: Array = []
	if key == "slope_corners_inv_in":
		walls = [cell.call(org + (zn - xn) * stud * 0.5), cell.call(org + (xn - zn) * stud * 0.5)]
	else:
		walls = [cell.call(org - (xn + zn) * stud * 0.5)]
	for w: Vector2i in walls:
		if BrickTerrain.solid_at(w.x, roof - 2, w.y) == 0:
			return "%s at %s: no step down at %s" % [key, c, w]
	return ""


## The `want` tiles with the most steps three courses or more high, of a
## coarse search (every 4th stud) over 21 x 21 tiles.
func _steep_tiles(want: int) -> Array[Vector2i]:
	var scored: Array = []
	for tz in range(-50, 55, 5):
		for tx in range(-50, 55, 5):
			var n := 0
			for z in range(0, 32, 4):
				for x in range(0, 32, 4):
					var gx := tx * TILE + x
					var gz := tz * TILE + z
					var c := BrickTerrain.surface_plate(gx, gz)
					var rx := absi(BrickTerrain.surface_plate(gx + 1, gz) - c)
					var rz := absi(BrickTerrain.surface_plate(gx, gz + 1) - c)
					if rx >= 9 or rz >= 9:
						n += 1
			scored.append([n, Vector2i(tx, tz)])
	scored.sort_custom(func(a, b): return a[0] > b[0])
	var out: Array[Vector2i] = []
	for k in want:
		out.append(scored[k][1])
	print("    steep tiles: %s" % [scored.slice(0, want)])
	return out


## The `want` tiles with the most land at the sea's top course beside lower
## ground (the shore rule's cells), of the same coarse search.
func _shore_tiles(want: int) -> Array[Vector2i]:
	var scored: Array = []
	for tz in range(-50, 55, 5):
		for tx in range(-50, 55, 5):
			var n := 0
			for z in range(0, 32, 4):
				for x in range(0, 32, 4):
					var gx := tx * TILE + x
					var gz := tz * TILE + z
					if floori(BrickTerrain.surface_plate(gx, gz) / 3.0) == sea_top \
							and (floori(BrickTerrain.surface_plate(gx + 1, gz) / 3.0) < sea_top \
							or floori(BrickTerrain.surface_plate(gx, gz + 1) / 3.0) < sea_top):
						n += 1
			scored.append([n, Vector2i(tx, tz)])
	scored.sort_custom(func(a, b): return a[0] > b[0])
	var out: Array[Vector2i] = []
	for k in want:
		out.append(scored[k][1])
	print("    shore tiles: %s" % [scored.slice(0, want)])
	return out


## Generated lakes' shores: lakes on (as the mine world's presets), the first
## LAKES lakes of a coarse search, each one's tile and the ring round it: shore
## pieces occur, each on land at the lake's level beside lake water. Several
## lakes, not one: where a lake lies in steep ground nearly every shore cell
## has a slope on it, and the first found had 4 shore cells and no piece
## (2026-12-22), the rule being right.
const LAKES := 8
const LAKE_PIECES := 10   ## all of them together; 41 plain, 46 fitted on 2026-12-22

func _check_lake() -> void:
	BrickTerrain.set_gen_params({"lakes": true})
	BrickFluid.reset(-50.0, true)
	var found: Array[Vector2i] = []
	for tz in range(-40, 41, 2):
		for tx in range(-40, 41, 2):
			# A generated lake's (lake_level_at): lake_top also answers a
			# river's or a stream's water (TerrainGen2.md 5, 6), whose banks
			# take no shore pieces.
			if found.size() < LAKES and BrickFluid.lake_top(tx * TILE + 16, tz * TILE + 16) != -2147483648 \
					and BrickTerrain.river_at(tx * TILE + 16, tz * TILE + 16) == -2147483648:
				found.append(Vector2i(tx, tz))
	_expect(found.size() == LAKES, "found %d generated lakes (%d)" % [LAKES, found.size()])
	# Tiles as a set: two finds may be one lake, or neighbours.
	var around := {}
	for l in found:
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				around[l + Vector2i(dx, dz)] = true
	var shores := 0
	var bad := 0
	for t: Vector2i in around:
		var d: Dictionary = BrickTerrain.build_tile(t.x, t.y)
		var ss := int(d.get("stud_stride", 16))
		for key in ["shore_tiles", "round_plates", "shore_plates"]:
			var buf: PackedFloat32Array = d.get(key, PackedFloat32Array())
			for i in range(0, buf.size(), ss):
				# Its shore cell: a tile's and a round plate's origin is its
				# corner, a shore plate's its land edge (Z toward the water).
				var at := Vector3(buf[i + 3], 0.0, buf[i + 11])
				if key == "shore_plates":
					at += Vector3(buf[i + 2], 0.0, buf[i + 10]).normalized() * stud * 0.5
				else:
					at += Vector3(0.5, 0.0, 0.5) * stud
				var c := Vector2i(t.x * TILE + floori(at.x / stud), t.y * TILE + floori(at.z / stud))
				var tc := floori(BrickTerrain.surface_plate(c.x, c.y) / 3.0)
				var wet := false
				for nd in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var l := BrickFluid.lake_top(c.x + nd.x, c.y + nd.y)
					wet = wet or (l == tc and floori(BrickTerrain.surface_plate(c.x + nd.x, c.y + nd.y) / 3.0) < tc)
				shores += 1
				if not wet:
					bad += 1
	_expect(shores >= LAKE_PIECES and bad == 0, "lakes' shores get wet tiles and plates at their level (%d, want %d; %d not beside the lake)" % [
			shores, LAKE_PIECES, bad])
	BrickTerrain.reset_gen_params()


func _check_break(tiles: Array[Vector2i]) -> void:
	BrickTerrain.set_detail_removed(PackedInt64Array())
	var t := Vector2i.ZERO
	var data := {}
	for c in tiles:
		data = BrickTerrain.build_tile(c.x, c.y)
		if (data.get("slopes_long", PackedFloat32Array()) as PackedFloat32Array).size() > 0:
			t = c
			break
	var tile := TerrainTile.new()
	root.add_child(tile)
	tile.build(t.x, t.y, StandardMaterial3D.new(), data)
	var ss := int(data.get("stud_stride", 16))
	var b: PackedFloat32Array = data["slopes_long"]
	var o := Vector3(b[3], b[7], b[11])
	var z := Vector3(b[2], b[6], b[10]).normalized()
	var inside := o + z * stud * 0.5 + Vector3(0, 0.12, 0)
	var h := tile.detail_hit(inside + Vector3(0, 2.0, 0), inside - Vector3(0, 0.05, 0))
	_expect(not h.is_empty() and h.kind == "SlopesLong" and int(h.index) == 0,
			"a shot down into a gentle slope finds it (%s)" % [h])
	# Collision: a wedge a walkable piece.
	tile.add_collision()
	var ramps := 0
	for kind in TerrainTile.RAMP_KINDS:
		ramps += (data.get(TerrainTile.DETAIL_KINDS[kind][0], PackedFloat32Array()) as PackedFloat32Array).size() / ss
	var shapes := PhysicsServer3D.body_get_shape_count(tile._ramp_body) if tile._ramp_body.is_valid() else 0
	_expect(ramps > 0 and shapes == ramps, "the walkable pieces have wedges on the collider (%d of %d)" % [shapes, ramps])
	var before := _per_kind(BrickTerrain.build_tile(t.x, t.y))
	var broke := not h.is_empty() and tile.break_detail(h.kind, int(h.index))
	var after := _per_kind(BrickTerrain.build_tile(t.x, t.y))
	var shapes2 := PhysicsServer3D.body_get_shape_count(tile._ramp_body) if tile._ramp_body.is_valid() else 0
	var same := true
	for k in KEYS:
		var want: int = int(before.get(k, 0)) - (1 if k == "slopes_long" else 0)
		same = same and int(after.get(k, 0)) == want
	_expect(broke and same and BrickTerrain.get_detail_removed().size() == 1 and shapes2 == shapes - 1,
			"breaking it takes that one piece out of the bakes and the collider (%s -> %s, wedges %d -> %d)" % [
			before.get("slopes_long", 0), after.get("slopes_long", 0), shapes, shapes2])
	BrickTerrain.set_detail_removed(PackedInt64Array())
	var back := _per_kind(BrickTerrain.build_tile(t.x, t.y))
	_expect(back == before, "an empty broken list brings it back")
	tile.queue_free()


func _check_place(t: Vector2i) -> void:
	BrickTerrain.set_detail_removed(PackedInt64Array())
	BrickTerrain.set_detail_placed(PackedFloat32Array())
	var before := _per_kind(BrickTerrain.build_tile(t.x, t.y))
	# A column of the tile with 3 cells to its +x at its own height and air
	# over them all (room for a 2-deep slope facing -x... and a tile).
	var spot := Vector3i.ZERO
	var have := false
	for z in range(4, TILE - 4):
		for x in range(4, TILE - 6):
			var gx := t.x * TILE + x
			var gz := t.y * TILE + z
			var tp := BrickTerrain.surface_plate(gx, gz)
			var ok := true
			for dx in 4:
				ok = ok and BrickTerrain.surface_plate(gx + dx, gz) == tp
				for p in range(1, 10):
					ok = ok and BrickTerrain.solid_at(gx + dx, tp + p, gz) == 0
			if ok:
				spot = Vector3i(gx, tp, gz)
				have = true
				break
		if have:
			break
	if not have:
		_expect(false, "placing: no flat spot in tile %s" % t)
		return
	var kinds := TerrainTile.DETAIL_KINDS.keys()
	var y0 := (spot.y + 1) * plate
	var col := Color(0.8, 0.2, 0.2)
	var tile_res: Dictionary = BrickTerrain.place_detail(kinds.find("DetailTiles"), Vector3.RIGHT, Vector3.UP,
			Vector3.BACK, Vector3(spot.x * stud, y0, spot.z * stud), col)
	# A gentle slope two studs on: its back (wall) toward +x, falling to -x.
	var sx := spot.x + 3
	var zz := Vector3(-1, 0, 0)
	var slope_res: Dictionary = BrickTerrain.place_detail(kinds.find("SlopesLong"), Vector3.UP.cross(zz), Vector3.UP,
			zz, Vector3((sx + 1.0) * stud, y0, (spot.z + 0.5) * stud), col)
	var again: Dictionary = BrickTerrain.place_detail(kinds.find("DetailTiles"), Vector3.RIGHT, Vector3.UP,
			Vector3.BACK, Vector3(spot.x * stud, y0, spot.z * stud), col)
	_expect(not tile_res.is_empty() and bool(tile_res.stands) and not slope_res.is_empty() and bool(slope_res.stands)
			and again.is_empty() and Vector2i(int(tile_res.tx), int(tile_res.tz)) == t,
			"placing: a tile and a gentle slope stand on a top; the same piece twice is refused (%s %s)" % [
			tile_res, slope_res])
	var data := BrickTerrain.build_tile(t.x, t.y)
	var with := _per_kind(data)
	_expect(int(with.detail_tiles) == int(before.detail_tiles) + 1
			and int(with.slopes_long) == int(before.slopes_long) + 1,
			"placing: the next bake has both (tiles %d -> %d, gentle %d -> %d)" % [before.detail_tiles,
			with.detail_tiles, before.slopes_long, with.slopes_long])
	var tile := TerrainTile.new()
	root.add_child(tile)
	tile.build(t.x, t.y, StandardMaterial3D.new(), data)
	tile.add_collision()
	var shapes := PhysicsServer3D.body_get_shape_count(tile._ramp_body) if tile._ramp_body.is_valid() else 0
	var ss := int(data.get("stud_stride", 16))
	var ramps := 0
	for kind in TerrainTile.RAMP_KINDS:
		ramps += (data.get(TerrainTile.DETAIL_KINDS[kind][0], PackedFloat32Array()) as PackedFloat32Array).size() / ss
	_expect(shapes == ramps and ramps > 0, "placing: the placed gentle slope has its wedge (%d of %d)" % [shapes, ramps])
	# The key TerrainTile works out for the placed slope is place_detail's.
	var b: PackedFloat32Array = data["slopes_long"]
	var found := false
	for i in range(0, b.size(), ss):
		if tile._detail_key("SlopesLong", b, i) == int(slope_res.key):
			found = true
	_expect(found, "placing: the tile names the placed slope by place_detail's key")
	var saved := BrickTerrain.get_detail_placed()
	BrickTerrain.set_detail_placed(PackedFloat32Array())
	var gone := _per_kind(BrickTerrain.build_tile(t.x, t.y))
	BrickTerrain.set_detail_placed(saved)
	var back := _per_kind(BrickTerrain.build_tile(t.x, t.y))
	_expect(saved.size() == 32 and gone == before and back == with,
			"placing: the save list round-trips (%d floats)" % saved.size())
	# A block laid in the tile's cell: it is taken, the slope stays placed (the
	# generated slopes beside the new block go: not as generated there).
	var cell := Vector3i(spot.x, spot.y + 1, spot.z)
	var fill: Dictionary = BrickTerrain.fill_box(cell, cell, 1, true)
	var taken := BrickTerrain.take_placed_in(cell, cell)
	var after := _per_kind(BrickTerrain.build_tile(t.x, t.y))
	_expect(int(fill.changed) == 1 and taken.size() == 4 and int(taken[0]) == kinds.find("DetailTiles")
			and int(after.detail_tiles) == int(before.detail_tiles) and BrickTerrain.get_detail_placed().size() == 16,
			"placing: a block laid in a piece's cell takes it out, the other stays (%s; tiles %d)" % [
			taken, after.detail_tiles])
	BrickTerrain.fill_box(cell, cell, 0, false)
	# Breaking the placed slope: out of the list (2), not into the broken set.
	var how := BrickTerrain.remove_detail(int(slope_res.key), t.x, t.y)
	_expect(how == 2 and BrickTerrain.get_detail_placed().is_empty() and BrickTerrain.get_detail_removed().is_empty(),
			"placing: breaking a placed piece takes it off the placed list (%d)" % how)
	# A broken piece falls as debris: its own mesh, a body.
	var debris: Node3D = preload("res://scripts/terrain/terrain_debris.gd").new()
	root.add_child(debris)
	var xf := Transform3D(Basis(Vector3.UP.cross(zz), Vector3.UP, zz), Vector3(1, 2, 3))
	var body: RigidBody3D = debris.spawn_piece(TerrainTile.detail_mesh("slope2"), xf, col)
	_expect(body != null and debris.bodies.size() == 1, "a broken piece falls as debris (its own mesh)")
	debris.clear()
	debris.queue_free()
	tile.queue_free()
	BrickTerrain.set_detail_placed(PackedFloat32Array())
	_check_place_new(spot)


## The builder's frames for the 14.8 kinds (MineBuilder._piece_frame) stand
## where placed: a shore plate and a round plate on the flat top, a bracket
## on the face of a block laid there, an inverted corner hung under a plate
## laid in the air. The edits cleared after.
func _check_place_new(spot: Vector3i) -> void:
	var mb: Node3D = preload("res://scripts/terrain/mine_builder.gd").new()
	var kinds := TerrainTile.DETAIL_KINDS.keys()
	var look := Vector3(1, -0.3, 0.2).normalized()
	# The block beside the flat row (+z), its -z face over the row: the
	# bracket's second cell is to that face's right (+x), on the row too.
	var wall := Vector3i(spot.x + 1, spot.y + 1, spot.z + 1)
	var lid := Vector3i(spot.x + 3, spot.y + 5, spot.z)
	BrickTerrain.fill_box(wall, wall + Vector3i(0, 5, 0), 1, true)
	BrickTerrain.fill_box(lid, lid, 1, true)
	var tries := [
		["ShorePlates", Vector3i(spot.x + 1, spot.y, spot.z), Vector3i.UP],
		["RoundPlates", Vector3i(spot.x + 3, spot.y, spot.z), Vector3i.UP],
		["Brackets", wall + Vector3i(0, 3, 0), Vector3i(0, 0, -1)],
		["SlopeCornersInvIn", lid, Vector3i.DOWN],
		["SlopeCornersInvOut", lid, Vector3i.DOWN],
	]
	var bad: Array = []
	for t: Array in tries:
		BrickTerrain.set_detail_placed(PackedFloat32Array())
		var f: Array = mb._piece_frame(t[0], t[1], t[2], look, stud, plate)
		var res: Dictionary = {} if f.is_empty() else BrickTerrain.place_detail(kinds.find(t[0]), f[0], f[1], f[2], f[3],
				Color.WHITE)
		if res.is_empty() or not bool(res.stands):
			bad.append(t[0])
	BrickTerrain.set_detail_placed(PackedFloat32Array())
	BrickTerrain.clear_terrain_edits()   # air written back is still an edit
	mb.free()
	_expect(bad.is_empty(), "placing: the builder's shore plate, round plate, bracket and inverted corners stand (%s)" % [bad])


func _per_kind(d: Dictionary) -> Dictionary:
	var out := {}
	var ss := int(d.get("stud_stride", 16))
	for k in KEYS:
		out[k] = (d.get(k, PackedFloat32Array()) as PackedFloat32Array).size() / ss
	return out


func _count(d: Dictionary) -> int:
	var c := 0
	for key in KEYS:
		c += (d.get(key, PackedFloat32Array()) as PackedFloat32Array).size()
	return c


func _mesh_size(d: Dictionary) -> int:
	var m: Array = d.get("mesh", [])
	if m.is_empty():
		return 0
	return (m[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()


func _expect(ok: bool, what: String) -> void:
	print("  %s  %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		failures += 1
