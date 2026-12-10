extends SceneTree

## What loading less of the ground saves (Docs/TerrainVisibility.md, steps 1
## and 2). Headless; timings only with the editor closed (CLAUDE.md).
##
##     godot --headless --path . --script res://tools/probes/terrain_vis_probe.gd
##
## What each part is for:
##
##   * skin: a surface tile's bake with its mask down to the deepest cave
##     (skin 0, the old floor) against a 5 m skin (A1): ms, triangles,
##     collider boxes; and the deep sections the skin hands to the deep tier
##     (what going underground then costs). The skin must cut the surface
##     tile's bake, or A1 is not worth its seam.
##   * entrances: how many tiles say "has an entrance" -- each one's deep
##     sections are fetched when the player is near, so if most tiles say so,
##     the prefetch loads nearly what the old floor did.
##   * split (step 3, B1): each tile's mesh cut into its skin and its
##     underground part (BrickTerrain.set_under_split, 3 bricks, as the mine
##     world bakes) against one mesh: the parts must hold every triangle of
##     the one mesh, and no underground triangle may face air within the
##     split depth of its column's top or open to the sky (it casts no sun
##     shadow: a face the sun can reach must stay in the skin). How much of
##     the tile goes under is what the shadow pass loses.
##   * survey: from a few eyes in deep caves, how many sections the deep
##     tier's box holds at Cave view distance 4 and 8, how many own ground,
##     hold any air, and are joined through air to the eye's cave (what A2's
##     load-by-search would load).
##
## Checks (fail the probe): the skin bakes fewer boxes and triangles than
## the old floor; the tiles' floors are higher; a skin tile's floor meets
## its sections (no plate owned twice or by nobody, deep_top == mask floor);
## fewer than 60 % of tiles have an entrance; the split keeps every
## triangle and puts none the sun can reach under.

var failures := 0
const TILES := 40


func _initialize() -> void:
	preload("res://scripts/terrain/worldgen_presets.gd").apply_fitted_flag()
	BrickTerrain.configure(424242)
	BrickTerrain.set_generator(1)
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_smooth_terrain(false)
	BrickTerrain.set_plate_steps(false)
	BrickTerrain.set_bond_top(true)
	# As the mine world bakes (mine_world.gd _ready / generate).
	BrickTerrain.set_deep_tier(true)
	BrickTerrain.set_sky_light(true)
	BrickTerrain.set_edge_slopes(true)
	BrickTerrain.set_collider_region(16)
	BrickTerrain.set_mesh_region(16)
	BrickTerrain.set_section_region(16)
	TerrainFit.get_calibration()

	var only_survey := "--survey" in OS.get_cmdline_user_args()
	if not only_survey:
		_bake(0.0, true)   # warm-up: fit library, caches
		var old := _bake(0.0)
		var new := _bake(5.0)
		_report(old, new)
		_split()
	BrickTerrain.set_skin_depth(5.0)
	_survey()

	BrickTerrain.set_deep_tier(false)
	BrickTerrain.set_generator(0)
	BrickTerrain.set_bond_top(false)
	print("[tvis] %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures > 0 else 0)


func _tri(d: Dictionary, key: String) -> int:
	var a: Array = d.get(key, [])
	if a.is_empty():
		return 0
	var idx = a[Mesh.ARRAY_INDEX]
	if idx is PackedInt32Array and not (idx as PackedInt32Array).is_empty():
		return (idx as PackedInt32Array).size() / 3
	return (a[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3


func _bake(skin: float, warm := false) -> Dictionary:
	BrickTerrain.set_skin_depth(skin)
	BrickTerrain.clear_region_cache()
	var r := {"ms": [], "tris": 0, "boxes": 0, "cave_boxes": 0, "entr": 0, "depth_m": 0.0,
			"floors": {}, "sec_n": 0, "sec_ms": 0.0, "sec_tris": 0, "sec_boxes": 0}
	var plate := BrickWorld.get_plate_metres()
	for i in (8 if warm else TILES):
		var tx := i * 5 - 100
		var tz := 37 - i * 3
		var t0 := Time.get_ticks_usec()
		var d: Dictionary = BrickTerrain.build_tile_uncached(tx, tz)
		(r.ms as Array).append(float(Time.get_ticks_usec() - t0) / 1000.0)
		if warm:
			continue
		r.tris += _tri(d, "mesh") + _tri(d, "glass_mesh")
		r.boxes += (d.boxes as PackedFloat32Array).size() / 6
		r.cave_boxes += int(d.get("cave_box_count", 0))
		r.entr += 1 if bool(d.get("entrance", false)) else 0
		var fl := BrickTerrain.deep_top(tx, tz)
		r.floors[Vector2i(tx, tz)] = fl
		var top := BrickTerrain.surface_plate(tx * 32 + 16, tz * 32 + 16)
		r.depth_m += float(top - fl) * plate
		if int(d.get("mask_floor", fl)) != fl:
			_fail("tile %d,%d: mask floor %d is not deep_top %d" % [tx, tz, int(d.get("mask_floor", 0)), fl])
	return r


## The sections the skin hands to the deep tier: from each tile's new
## floor down to its old one -- what going under costs on top of the tile.
func _sections_between(old: Dictionary, new: Dictionary) -> Dictionary:
	var sec := BrickTerrain.get_deep_section_plates()
	var r := {"n": 0, "ms": 0.0, "tris": 0, "boxes": 0, "own": 0}
	BrickTerrain.set_skin_depth(5.0)
	BrickTerrain.clear_region_cache()
	for t: Vector2i in new.floors:
		var hi_sy := floori(float(int(new.floors[t]) - 1) / sec)
		var lo_sy := floori(float(int(old.floors[t])) / sec)
		for sy in range(lo_sy, hi_sy + 1):
			var t0 := Time.get_ticks_usec()
			var d: Dictionary = BrickTerrain.build_section_uncached(t.x, sy, t.y)
			r.ms += float(Time.get_ticks_usec() - t0) / 1000.0
			r.n += 1
			if d.has("own_lo"):
				r.own += 1
				r.tris += _tri(d, "mesh") + _tri(d, "glass_mesh")
				r.boxes += (d.boxes as PackedFloat32Array).size() / 6
	return r


func _stats(a: Array) -> String:
	var s := a.duplicate()
	s.sort()
	var sum := 0.0
	for v in s:
		sum += float(v)
	return "mean %.1f, median %.1f, worst %.1f ms" % [sum / s.size(), float(s[s.size() / 2]), float(s[-1])]


func _report(old: Dictionary, new: Dictionary) -> void:
	print("[tvis] old floor (caves to 18 m): %d tiles, %s; %d triangles, %d boxes (%d cave), mask %.1f m under the middle column"
			% [TILES, _stats(old.ms), old.tris, old.boxes, old.cave_boxes, old.depth_m / TILES])
	print("[tvis] 5 m skin:                  %d tiles, %s; %d triangles, %d boxes (%d cave), mask %.1f m under the middle column; %d with an entrance"
			% [TILES, _stats(new.ms), new.tris, new.boxes, new.cave_boxes, new.depth_m / TILES, new.entr])
	var s := _sections_between(old, new)
	print("[tvis] handed to the deep tier: %d sections (%d own ground), %.1f ms each, %d triangles, %d boxes"
			% [s.n, s.own, s.ms / maxi(1, s.n), s.tris, s.boxes])
	_expect(new.boxes < old.boxes, "the skin bakes fewer boxes (%d < %d)" % [new.boxes, old.boxes])
	_expect(new.tris < old.tris, "the skin bakes fewer triangles (%d < %d)" % [new.tris, old.tris])
	_expect(new.depth_m < old.depth_m, "the floors are higher")
	_expect(new.entr < TILES * 0.6, "fewer than 60 %% of tiles have an entrance (%d of %d)" % [new.entr, TILES])


## B1: the tiles baked whole and split (5 m skin, as the mine world).
func _split() -> void:
	var depth := 3.0 * BrickTerrain.get_brick_metres()
	var plate := BrickWorld.get_plate_metres()
	var stud := BrickWorld.get_stud_metres()
	BrickTerrain.set_skin_depth(5.0)
	var whole := 0
	var skin := 0
	var under := 0
	var lost := 0
	var sunlit := 0
	var examples: Array[String] = []
	var ms_whole := 0.0
	var ms_split := 0.0
	for i in TILES:
		var tx := i * 5 - 100
		var tz := 37 - i * 3
		BrickTerrain.set_under_split(0.0)
		BrickTerrain.clear_region_cache()
		var t0 := Time.get_ticks_usec()
		var a: Dictionary = BrickTerrain.build_tile_uncached(tx, tz)
		ms_whole += float(Time.get_ticks_usec() - t0) / 1000.0
		BrickTerrain.set_under_split(depth)
		BrickTerrain.clear_region_cache()
		t0 = Time.get_ticks_usec()
		var b: Dictionary = BrickTerrain.build_tile_uncached(tx, tz)
		ms_split += float(Time.get_ticks_usec() - t0) / 1000.0
		var w := _tri(a, "mesh")
		var s := _tri(b, "mesh")
		var u := _tri(b, "under_mesh")
		whole += w
		skin += s
		under += u
		if s + u != w or int(b.get("triangle_count", -1)) != w:
			lost += 1
			if examples.size() < 4:
				examples.append("tile %d,%d: %d + %d of %d (count %d)" % [tx, tz, s, u, w, int(b.get("triangle_count", -1))])
		# Each underground triangle against the field: the air just off it
		# must be more than `depth` under its column's surface.
		var m: Array = b.get("under_mesh", [])
		if m.is_empty():
			continue
		var v: PackedVector3Array = m[Mesh.ARRAY_VERTEX]
		var nr: PackedVector3Array = m[Mesh.ARRAY_NORMAL]
		var ix: PackedInt32Array = m[Mesh.ARRAY_INDEX]
		for t in range(0, ix.size(), 3):
			var n := (nr[ix[t]] + nr[ix[t + 1]] + nr[ix[t + 2]]).normalized()
			var c := (v[ix[t]] + v[ix[t + 1]] + v[ix[t + 2]]) / 3.0 + n * (0.5 * plate)
			var hy := maxf(v[ix[t]].y, maxf(v[ix[t + 1]].y, v[ix[t + 2]].y))
			var cx := tx * 32 + floori(c.x / stud)
			var cz := tz * 32 + floori(c.z / stud)
			var top_m := float(BrickTerrain.surface_plate(cx, cz) + 1) * plate
			if hy >= top_m - depth + 0.01:
				# surface_plate is the generated surface: the column's real top
				# (bond and jagged tops, an overhang) may stand over it.
				var yp := BrickTerrain.surface_plate(cx, cz) + 40
				while yp > -2000 and BrickTerrain.solid_at(cx, yp, cz) == 0:
					yp -= 1
				top_m = float(yp + 1) * plate
			# A plate of slack: a drawn cover plate stands one over the field's top.
			if hy >= top_m - depth + plate + 0.01:
				sunlit += 1
				if examples.size() < 8:
					examples.append("tile %d,%d: under triangle at %.2f m, its column's top %.2f m" % [tx, tz, hy, top_m])
	print("[tvis] split at %.2f m: %d triangles whole -> skin %d + underground %d (%.0f %% under); bake %.1f -> %.1f ms a tile"
			% [depth, whole, skin, under, 100.0 * under / maxi(1, whole), ms_whole / TILES, ms_split / TILES])
	for e in examples:
		print("[tvis]   " + e)
	_expect(lost == 0, "the parts hold every triangle of the one mesh (%d tiles off)" % lost)
	_expect(under > 0, "some cave faces go under (%d)" % under)
	_expect(sunlit == 0, "no underground triangle faces air near its column's top (%d)" % sunlit)
	BrickTerrain.set_under_split(0.0)


## Eyes in deep caves: down from a few columns, the first stretch of air
## 15-60 m under the surface and under the tile's floor.
func _survey() -> void:
	var stud := 32
	var eyes: Array[Vector3i] = []
	var plate := BrickWorld.get_plate_metres()
	for i in 60:
		if eyes.size() >= 5:
			break
		var x := i * 211 - 3000
		var z := 1500 - i * 157
		var top := BrickTerrain.surface_plate(x, z)
		var fl := BrickTerrain.deep_top(floori(float(x) / stud), floori(float(z) / stud))
		var yp := mini(fl - 3, top - int(15.0 / plate))
		var lo := top - int(60.0 / plate)
		var run := 0
		while yp > lo:
			if BrickTerrain.solid_at(x, yp, z) == 0:
				run += 1
				if run >= 12:
					eyes.append(Vector3i(x, yp + 6, z))
					break
			else:
				run = 0
			yp -= 1
	_expect(eyes.size() >= 3, "found eyes in deep caves (%d)" % eyes.size())
	for e in eyes:
		for cv in [4, 8]:
			var updown := clampi(ceili(cv / 2.0), 1, 4)
			var d := BrickTerrain.survey_deep_box(e, cv, updown, updown)
			print("[tvis] survey eye %s, Cave view %d: box %d sections, %d own ground, %d hold air, %d joined to the eye's cave (%d air cells, %.0f ms)"
					% [e, cv, int(d.box), int(d.owning), int(d.with_air), int(d.joined), int(d.air_reached), float(d.ms)])
			_expect(bool(d.eye_found), "the eye at %s is in air" % e)


func _expect(ok: bool, what: String) -> void:
	if ok:
		print("[tvis] ok: " + what)
	else:
		_fail(what)


func _fail(what: String) -> void:
	failures += 1
	print("[tvis] FAIL: " + what)
