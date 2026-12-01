extends SceneTree

## WHAT AN EDIT COSTS, stage by stage, for a scripted stream of edits
## (Docs/HandoffEditCells.md step 0). Headless; a report. Every step of the
## edit-cells plan reports against it.
##
##     godot --headless --path . --script res://tools/probes/terrain_edit_bench_probe.gd [-- --check] [-- --quick]
##
## The mine world's terrain set-up (default preset, the pattern library, sky
## light, the deep tier, behind faces round the area), on a fixed seed and
## fixed shot places. Three loads:
##
##   * single   -- one brick at a time (find_brick + clear_runs), each edit's
##                 tiles and deep sections rebuilt before the next.
##   * blast    -- a box of ~200 bricks over a tile corner (4 tiles), found
##                 with find_bricks and cleared at once, as a grenade does.
##   * sustained -- 300 bricks a second for 10 s: 5 shots a frame for 600
##                 frames over a 3 x 3-tile area, each frame's tiles rebuilt
##                 once (what the streamer asks for if every frame's bake ran).
##
## Each load times, on this one thread, what the game runs:
##   on the MAIN thread: clear_runs, and each rebuilt tile's collider through
##     the real TerrainTile path (Docs/HandoffEditCells.md step 1): the new
##     tile adopt_from the old, add_collision builds a body for each collider
##     region whose boxes changed, take_adopted takes the rest, the old tile
##     freed. `--region=N` (8, 16 -- the mine world's -- or 32, one body a
##     tile as before step 1);
##   on WORKERS: find_brick / find_bricks, build_tile split into its stages
##     (build_tile's stage_ms: sample, pack, tops, caves_pieces, faces, behind,
##     studs_scatter, light, arrays_overlay), build_section, the collapse
##     survey.
## Not here (they need the scene): terrain_edited's listeners and the
## streamer's swap -- `res://scenes/terrain_test.tscn -- --gate=multibreak`
## and `--gate=breaklag --burst` measure those.
##
## The light-reach check (always run): light reaches 15 studs, an edit names
## the tiles within 2 studs (clear_runs' `tiles`) and the deep sections within
## one cell (terrain_deep.gd _box_keys). A sealed tunnel is cut across a tile
## edge and baked; then a shaft is opened down to it 8 studs inside one tile.
## Every tile and section the shaft's edit did NOT name is baked again and
## compared with its bake before: any that changed is ground the game leaves
## stale (its light, if its geometry is the same).
##
## `--check`: the same comparison after every single-brick edit, for the 3 x 3
## tiles round it and their sections (any tile or section changed but not
## named is a fail). And after each load, KEPT == FRESH for the colliders
## (step 1): every live tile's region bodies, read back shape by shape from
## the physics server, equal a fresh build_tile's boxes region by region.
## With `--mesh-region=16`, also LIGHT-ONLY == FRESH (step 5c): each tile an
## edit names by its light alone (`light_tiles`) relit (relight_tile) before
## anything bakes it, and its attribute streams, studs, overlay bricks and
## light keys compared with a fresh build_tile's -- the streams written as the
## engine writes them (checked against mesh_create_surface_data_from_arrays).

const Presets := preload("res://scripts/terrain/worldgen_presets.gd")

const STAGES := ["sample", "pack", "tops", "caves_pieces", "faces", "faces_a", "faces_b", "behind", "behind_cells", "behind_a", "behind_b",
		"studs_scatter", "light", "light_overlay", "light_points_k", "light_overlay_k", "arrays_overlay"]

var failures := 0
var check := false
var quick := false
var stud := 0.0
var plate := 0.0
var tile := 32
var sec_plates := 96
var space: RID
var tiles_n := {}         # tile Vector2i -> TerrainTile (its region bodies)
var mat := StandardMaterial3D.new()
var region := 16
var mesh_region := 0
var region_checks := 0
var region_differ := 0
var region_examples: Array[String] = []
var relight_checks := 0
var relight_differ := 0
var relight_falls := {}
var relight_rebaked := {}
var relight_detail := 0   # detail pieces (with their light) in the relit tiles
var relight_examples: Array[String] = []
var relight_ms: Array[float] = []
var encode_checks := 0
var encode_differ := 0
var _rng := RandomNumberGenerator.new()


func _initialize() -> void:
	# Deferred: tiles go into the tree (root is in it only from the first frame).
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	check = "--check" in args
	quick = "--quick" in args
	for a in args:
		if a.begins_with("--region="):
			region = int(a.get_slice("=", 1))
		elif a.begins_with("--mesh-region="):
			mesh_region = int(a.get_slice("=", 1))
	BrickTerrain.set_collider_region(region)
	# `--mesh-region=16`: step 5a's bake by region, kept regions reused.
	BrickTerrain.set_mesh_region(mesh_region)
	# `--no-live`: every sample from the generated cells and the edit table
	# (Docs/HandoffEditCells.md step 2's A/B).
	BrickTerrain.set_live_cells(not ("--no-live" in args))
	# `--old-light`: every bake fills its own light grid (step 4's A/B).
	BrickTerrain.set_kept_light(not ("--old-light" in args))
	# `--edge-serials`: an edge region's reads past the tile by block serials
	# (the old way) instead of its edge boxes and the cell log.
	BrickTerrain.set_edge_serials("--edge-serials" in args)
	_setup()
	space = root.get_world_3d().space
	var centre := _pick_area()
	print("[bench] stud %.3f m, plate %.3f m, tile %d studs, section %d plates; area tile %s; collider regions %d studs"
			% [stud, plate, tile, sec_plates, centre, BrickTerrain.get_collider_region()])
	_behind_at(centre + Vector2i(4, 0))
	_warm(centre + Vector2i(4, 0))
	_light_reach(centre + Vector2i(4, 0))
	BrickTerrain.clear_terrain_edits()
	_clear_bodies()
	_behind_at(centre)
	_warm(centre)
	BrickTerrain.get_tile_pack_stats(true)
	if "--lava" in args:
		# A lava pool on the ground in the middle of the area: block light,
		# every bake lights every region again (5c's lava case).
		var lx := centre.x * tile + 16
		var lz := centre.y * tile + 16
		var course := floori(float(BrickTerrain.surface_plate(lx, lz) + 1) / 3.0)
		for dz in 3:
			for dx in 3:
				BrickFluid.place(Vector3i(lx + dx, course, lz + dz), 2, 0, 3)
		BrickFluid.tick_now(2)
		print("[bench] lava pool at %s course %d: %s" % [Vector2i(lx, lz), course, BrickFluid.stats()])
	var cells_a_brick := _single(centre)
	_why("single")
	_kept_colliders("single")
	_live_check("single")
	BrickTerrain.clear_terrain_edits()
	_clear_bodies()
	_behind_at(centre + Vector2i(0, 3))
	BrickTerrain.get_tile_pack_stats(true)
	_blast(centre + Vector2i(0, 3), cells_a_brick)
	_why("blast")
	_kept_colliders("blast")
	_live_check("blast")
	BrickTerrain.clear_terrain_edits()
	_clear_bodies()
	_behind_at(centre + Vector2i(0, -4))
	BrickTerrain.get_tile_pack_stats(true)
	_sustained(centre + Vector2i(0, -4))
	_why("sustained")
	_kept_colliders("sustained")
	_live_check("sustained")
	BrickTerrain.clear_terrain_edits()
	_clear_bodies()
	BrickTerrain.set_collider_region(0)
	BrickTerrain.set_live_cells(true)
	BrickTerrain.set_kept_light(true)
	TerrainFit.set_enabled(false)
	BrickTerrain.set_behind_faces(false)
	BrickTerrain.set_sky_light(false)
	BrickTerrain.set_deep_tier(false)
	BrickTerrain.set_generator(0)
	BrickTerrain.set_bond_top(false)
	BrickTerrain.set_coarse_smooth_step(8)
	BrickTerrain.set_edge_slopes(false)
	BrickTerrain.set_edge_serials(false)
	if check and mesh_region > 0:
		print("[bench] light-only == fresh: %d relit tiles compared, %d differ %s; %d detail pieces in them; fell back %s; of the relit, baked first %s; relight mean %.2f ms worst %.2f ms; attribute streams as the engine writes them: %d of %d differ"
				% [relight_checks, relight_differ, relight_examples, relight_detail, relight_falls, relight_rebaked, _mean(relight_ms), _worst(relight_ms),
				encode_differ, encode_checks])
		_expect(relight_checks > 0 and relight_differ == 0 and encode_checks > 0 and encode_differ == 0,
				"every light-only rewrite equals a fresh build_tile's light, byte for byte (%d of %d differ, encoding %d of %d)"
				% [relight_differ, relight_checks, encode_differ, encode_checks])
		print("[bench] region-joined == fresh: %d rebuilds compared, %d differ %s" % [region_checks, region_differ,
				region_examples])
		_expect(region_checks > 0 and region_differ == 0,
				"every rebuild from kept regions equals a fresh build_tile, every key (%d of %d differ)"
				% [region_differ, region_checks])
	var rs: Dictionary = BrickTerrain.get_tile_pack_stats(false)
	if mesh_region > 0:
		print("[bench] kept regions: %d tiles, %d regions, %.1f MB" % [int(rs.get("region_tiles", 0)),
				int(rs.get("region_kept_regions", 0)), float(rs.get("region_bytes", 0)) / 1048576.0])
	BrickTerrain.set_mesh_region(0)
	print("[bench] %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures > 0 else 0)


## Behind faces round tile `t`, as MineWorld._behind_follow keeps them round
## the eye (tiles within 2 get them).
func _behind_at(t: Vector2i) -> void:
	BrickTerrain.set_behind_centre(Vector3i(t.x, BrickTerrain.surface_plate(
			t.x * tile + 16, t.y * tile + 16), t.y))


## As MineWorld._ready and _start_world set the terrain up.
func _setup() -> void:
	var s: Dictionary = Presets.load_settings("res://content/base/worldgen/default.json")
	BrickTerrain.set_flat_mode(false)
	BrickTerrain.set_smooth_terrain(false)
	BrickTerrain.set_plate_steps(false)
	BrickTerrain.set_slope_pieces(false)
	BrickTerrain.set_bond_top(true)
	BrickTerrain.set_coarse_smooth_step(0)
	BrickTerrain.set_sun_direction(Vector3.ZERO)
	BrickTerrain.set_sky_light(true)
	BrickTerrain.clear_terrain_edits()
	BrickTerrain.configure(int(s.seed))
	BrickTerrain.set_generator(1)
	BrickTerrain.set_deep_tier(true)
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_gen_params(s.gen)
	var fill: Dictionary = Presets.complete_bricks(s.get("bricks", {}))
	var t0 := Time.get_ticks_usec()
	TerrainFit.configure(fill)
	TerrainFit.set_enabled(bool(fill.get("fitted", false)))
	print("[bench] pattern library %s, set-up %.0f ms" % ["on" if bool(fill.get("fitted", false)) else "off",
			_ms(t0)])
	BrickTerrain.set_behind_faces(true)
	# The ground's detail layer, as the mine world has it (its pieces carry
	# their light: a light-only rewrite must send them back too).
	BrickTerrain.set_edge_slopes(true)
	stud = BrickWorld.get_stud_metres()
	plate = BrickWorld.get_plate_metres()
	tile = BrickTerrain.get_tile_studs()
	sec_plates = BrickTerrain.get_deep_section_plates()
	_rng.seed = 20261128


## A tile on dry, gentle land near the origin (MineWorld._find_spawn's test).
func _pick_area() -> Vector2i:
	var names: PackedStringArray = BrickTerrain.biome_names()
	var bad := ["Dry Ocean", "Dry River", "Beach", "Snowy Beach", "Stony Shore", "Ocean", "River"]
	var sea_p := int(floor(20.0 / plate))
	for ring in 40:
		for i in maxi(1, ring * 8):
			var a := TAU * float(i) / float(maxi(1, ring * 8))
			var t := Vector2i(int(cos(a) * ring * 2), int(sin(a) * ring * 2))
			var cx := t.x * tile + 16
			var cz := t.y * tile + 16
			if names[BrickTerrain.biome_at(cx, cz)] in bad:
				continue
			var h := BrickTerrain.surface_plate(cx, cz)
			if h <= sea_p + 6:
				continue
			return t
	return Vector2i(3, -5)


# ---------------------------------------------------------------------------
# Building and colliding, timed

func _ms(t0: int) -> float:
	return (Time.get_ticks_usec() - t0) / 1000.0


## build_tile, its stages added into `sums` (key -> [total, worst, n]).
func _bake(t: Vector2i, sums: Dictionary) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var d: Dictionary = BrickTerrain.build_tile(t.x, t.y)
	var total := _ms(t0)
	_add(sums, "build_tile", total)
	var st: Dictionary = d.get("stage_ms", {})
	for k in STAGES:
		_add(sums, "  " + k, float(st.get(k, 0.0)))
	_add(sums, "  boxes a tile", float(int(d.get("box_count", 0))))
	if mesh_region > 0:
		_add(sums, "  regions baked a tile", float(int(d.get("regions_baked", 0))))
		_add(sums, "  regions relit a tile", float(int(d.get("regions_relit", 0))))
		if check:
			_region_check(t, d)
	return d


## REGION-JOINED == FRESH (step 5a): a rebuild made from kept regions against
## build_tile with nothing kept, every key but timings and the light pass's
## own counts.
const DIAG := ["stage_ms", "sky_filled", "block_filled", "block_seeds", "sky_points", "sky_overlay_points", "mesh_regions", "regions_baked",
		"regions_kept", "regions_relit"]
func _region_check(t: Vector2i, d: Dictionary) -> void:
	var f: Dictionary = BrickTerrain.build_tile_uncached(t.x, t.y)
	region_checks += 1
	var bad: Array[String] = []
	var keys := d.keys()
	for k in f.keys():
		if not keys.has(k):
			keys.append(k)
	for k in keys:
		if str(k).ends_with("_ms") or DIAG.has(k):
			continue
		if not d.has(k) or not f.has(k) or var_to_bytes(d[k]) != var_to_bytes(f[k]):
			var what := str(k)
			if d.get(k) is Array and f.get(k) is Array and (d[k] as Array).size() == Mesh.ARRAY_MAX 					and (f[k] as Array).size() == Mesh.ARRAY_MAX:
				var parts: Array[String] = []
				for ai in Mesh.ARRAY_MAX:
					if var_to_bytes(d[k][ai]) != var_to_bytes(f[k][ai]):
						var na = d[k][ai].size() if d[k][ai] != null else -1
						var nb = f[k][ai].size() if f[k][ai] != null else -1
						var ndiff := 0
						if na == nb and na > 0:
							for q in na:
								if d[k][ai][q] != f[k][ai][q]:
									ndiff += 1
						parts.append("a%d %d/%d n%d" % [ai, na, nb, ndiff])
				what += str(parts)
			bad.append(what)
	if not bad.is_empty():
		region_differ += 1
		if region_examples.size() < 6:
			region_examples.append("%s %s" % [t, bad])


## LIGHT-ONLY == FRESH (step 5c): relight_tile for tile `t` against a fresh
## build_tile -- each surface's attribute stream, the studs, the overlay's
## bricks, the light keys and the geometry's hash.
func _relight_check(t: Vector2i) -> void:
	var f: Dictionary = BrickTerrain.build_tile_uncached(t.x, t.y)
	var arrays: Array = f.get("mesh", [])
	if arrays.is_empty():
		return
	# The engine's own stream for the same arrays (a read-back: a probe's).
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, TerrainTile.CUSTOM0_FLAGS)
	var sd: Dictionary = RenderingServer.mesh_get_surface(am.get_rid(), 0)
	var layout := TerrainTile.layout_of(am.surface_get_format(0), am.surface_get_array_len(0))
	# Our stream for the fresh arrays against the engine's own.
	encode_checks += 1
	var ours: Dictionary = BrickTerrain.attribute_stream(arrays, layout)
	if not bool(ours.get("ok", false)) or ours.bytes != sd.get("attribute_data", PackedByteArray()):
		encode_differ += 1
		if relight_examples.size() < 6:
			relight_examples.append("%s encoding: ours %d bytes, engine %d (layout %s)" % [t,
					(ours.get("bytes", PackedByteArray()) as PackedByteArray).size(),
					(sd.get("attribute_data", PackedByteArray()) as PackedByteArray).size(), layout])
	# The geometry drawn (the kept regions, as the tile's last bake joined
	# them) must be a fresh bake's: a light-only tile's cells did not change.
	# (geo_hash may still differ: a region's hash reads its neighbours'
	# serials; the tile drawn and the kept regions are one bake, so the
	# streamer compares those two.)
	var kg: Array = BrickTerrain.kept_tile_geometry(t.x, t.y)
	var geo_bad := ""
	if kg.size() == 6:
		var k := 0
		for key in ["mesh", "glass_mesh", "behind_mesh"]:
			var fa: Array = f.get(key, [])
			var fv = fa[Mesh.ARRAY_VERTEX] if not fa.is_empty() else PackedVector3Array()
			var fi = fa[Mesh.ARRAY_INDEX] if not fa.is_empty() else PackedInt32Array()
			if var_to_bytes(kg[k]) != var_to_bytes(fv) or var_to_bytes(kg[k + 1]) != var_to_bytes(fi):
				geo_bad += " " + key
			k += 2
	var t0 := Time.get_ticks_usec()
	var r: Dictionary = BrickTerrain.relight_tile(t.x, t.y, layout)
	relight_ms.append(_ms(t0))
	if r.has("fallback"):
		relight_falls[r.fallback] = int(relight_falls.get(r.fallback, 0)) + 1
		return
	if r.has("full") and not r.has("attr_mesh"):
		var why := "baked, geometry changed (%s)" % r.rebaked
		relight_falls[why] = int(relight_falls.get(why, 0)) + 1
		return
	if r.has("rebaked"):
		var why := "baked, light only (%s)" % r.rebaked
		relight_rebaked[why] = int(relight_rebaked.get(why, 0)) + 1
	relight_checks += 1
	for k in ["slopes", "slopes_long", "slopes_curved", "slope_corners_in", "slope_corners_out", "detail_tiles", "spikes"]:
		relight_detail += (r.get(k, PackedFloat32Array()) as PackedFloat32Array).size() / 20
	var bad: Array[String] = []
	for pair in [["mesh", "mesh"], ["glass_mesh", "glass"], ["behind_mesh", "behind"]]:
		var fa: Array = f.get(pair[0], [])
		var want := PackedByteArray()
		if not fa.is_empty():
			want = (BrickTerrain.attribute_stream(fa, layout) as Dictionary).get("bytes", PackedByteArray())
		var got: PackedByteArray = r.get("attr_" + pair[1], PackedByteArray())
		if got != want:
			var n := 0
			var at := {}
			if got.size() == want.size():
				for i in got.size():
					if got[i] != want[i]:
						n += 1
						at[i % layout[0]] = true
			bad.append("%s %d/%d bytes, %d differ at offsets %s of %s" % [pair[1], got.size(), want.size(), n,
					at.keys(), layout])
	if not geo_bad.is_empty():
		bad.append("GEOMETRY" + geo_bad)
	for k in ["studs", "overlay_bricks", "sky_dark", "light_lo", "light_hi", "stud_stride", "slopes", "slopes_long",
			"slopes_curved", "slope_corners_in", "slope_corners_out", "detail_tiles", "spikes"]:
		if var_to_bytes(r.get(k)) != var_to_bytes(f.get(k)):
			bad.append(k)
	if not bad.is_empty():
		relight_differ += 1
		if relight_examples.size() < 6:
			relight_examples.append("%s %s (relit %d)" % [t, bad, int(r.get("regions_relit", 0))])


func _bake_section(k: Vector3i, sums: Dictionary) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var d: Dictionary = BrickTerrain.build_section(k.x, k.y, k.z)
	_add(sums, "build_section", _ms(t0))
	return d


## The deep sections an edit box rebuilds (terrain_deep.gd _box_keys), only
## those that exist (under their tile's deep top).
func _box_sections(lo: Vector3i, hi: Vector3i) -> Array[Vector3i]:
	var a := Vector3i(floori(float(lo.x - 1) / tile), floori(float(lo.y - 1) / sec_plates), floori(float(lo.z - 1) / tile))
	var b := Vector3i(floori(float(hi.x + 1) / tile), floori(float(hi.y + 1) / sec_plates), floori(float(hi.z + 1) / tile))
	var out: Array[Vector3i] = []
	for z in range(a.z, b.z + 1):
		for x in range(a.x, b.x + 1):
			var top_sy := _top_section(Vector2i(x, z))
			for y in range(a.y, mini(b.y, top_sy) + 1):
				out.append(Vector3i(x, y, z))
	return out


func _top_section(t: Vector2i) -> int:
	return floori(float(BrickTerrain.deep_top(t.x, t.y) - 1) / sec_plates)


## A tile's collider through TerrainTile, as the streamer runs an edit's
## rebuild: the new tile takes over the old one's unchanged region bodies,
## builds the rest, the old tile goes. Only the collider calls are timed.
func _collide(t: Vector2i, d: Dictionary, sums: Dictionary) -> float:
	var old: TerrainTile = tiles_n.get(t)
	var tile := TerrainTile.new()
	tile.phases = true
	root.add_child(tile)
	tile.build(t.x, t.y, mat, d.duplicate())
	var b0 := TerrainTile.bodies_built
	var a0 := TerrainTile.bodies_adopted
	var x0 := TerrainTile.boxes_added
	var t0 := Time.get_ticks_usec()
	if old != null:
		tile.adopt_from(old)
	tile.add_collision()
	if old != null:
		tile.take_adopted(old)
	var t_add := _ms(t0)
	t0 = Time.get_ticks_usec()
	if old != null:
		old.free()
	var t_free := _ms(t0)
	tiles_n[t] = tile
	_add(sums, "collider: bodies built a tile", float(TerrainTile.bodies_built - b0))
	_add(sums, "collider: bodies kept a tile", float(TerrainTile.bodies_adopted - a0))
	_add(sums, "collider: boxes added a tile", float(TerrainTile.boxes_added - x0))
	_add(sums, "collider: built and taken", t_add)
	_add(sums, "collider: old tile freed (its nodes too)", t_free)
	_add(sums, "collider: all", t_add + t_free)
	return t_add + t_free


func _clear_bodies() -> void:
	for t in tiles_n:
		(tiles_n[t] as TerrainTile).free()
	tiles_n.clear()


## KEPT == FRESH (step 1): every live tile's region bodies, read back from the
## physics server, against a fresh build_tile, region by region, box by box.
func _kept_colliders(label: String) -> void:
	if not check:
		return
	var differ := 0
	var regions := 0
	var examples: Array[String] = []
	for t in tiles_n:
		var tile: TerrainTile = tiles_n[t]
		var d: Dictionary = BrickTerrain.build_tile(t.x, t.y)
		var boxes: PackedFloat32Array = d.get("boxes", PackedFloat32Array())
		var regs: PackedInt32Array = d.get("box_regions", PackedInt32Array())
		for r in regs.size() - 1:
			regions += 1
			var want := boxes.slice(regs[r] * 6, regs[r + 1] * 6)
			var have := PackedFloat32Array()
			if r < tile._bodies.size() and tile._bodies[r].is_valid():
				var body := tile._bodies[r]
				for i in PhysicsServer3D.body_get_shape_count(body):
					var o: Vector3 = PhysicsServer3D.body_get_shape_transform(body, i).origin
					var h: Vector3 = PhysicsServer3D.shape_get_data(PhysicsServer3D.body_get_shape(body, i))
					have.append_array([o.x, o.y, o.z, h.x * 2.0, h.y * 2.0, h.z * 2.0])
			if not _boxes_same(have, want):
				differ += 1
				if examples.size() < 4:
					examples.append("%s r%d: %d boxes held, %d fresh" % [t, r, have.size() / 6, want.size() / 6])
	print("[bench] %s: kept colliders == fresh: %d of %d regions differ %s" % [label, differ, regions, examples])
	_expect(differ == 0 and regions > 0, "%s: every region body holds a fresh build's boxes (%d of %d differ)"
			% [label, differ, regions])


## LIVE == FRESH (step 2): every kept tile and section round the load's
## tiles, cell by cell, against the same built afresh from the noise and the
## edit table (BrickTerrain.live_audit); and what the store holds.
func _live_check(label: String) -> void:
	var st: Dictionary = BrickTerrain.get_tile_pack_stats(false)
	print("[bench] %s: live cells %d tiles %.1f MB, %d sections %.1f MB; %d made, %d copies, %d writes, %d refused, %d hits"
			% [label, int(st.get("live_kept", 0)), float(st.get("live_bytes", 0)) / 1048576.0,
			int(st.get("live_sec_kept", 0)), float(st.get("live_sec_bytes", 0)) / 1048576.0,
			int(st.get("live_made", 0)), int(st.get("live_copies", 0)), int(st.get("live_writes", 0)),
			int(st.get("live_refused", 0)), int(st.get("live_hits", 0))])
	if not check:
		return
	var kept := 0
	var cells := 0
	var differ := 0
	var ex: Array = []
	var seen := {}
	for t in tiles_n:
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				var c: Vector2i = t + Vector2i(dx, dz)
				if seen.has(c):
					continue
				seen[c] = true
				var keys: Array = [-2147483648]
				var top := BrickTerrain.surface_plate(c.x * tile + 16, c.y * tile + 16)
				for k in _sections_under(c, top - 2 * sec_plates, top + 20):
					keys.append(k.y)
				for sy in keys:
					var a: Dictionary = BrickTerrain.live_audit(c.x, c.y, sy)
					if not bool(a.kept):
						continue
					kept += 1
					cells += int(a.cells)
					differ += int(a.differ)
					if int(a.differ) > 0 and ex.size() < 4:
						ex.append("%s sy %d: %d differ %s" % [c, sy, int(a.differ), a.examples])
	print("[bench] %s: live cells == fresh: %d kept tiles/sections, %d cells, %d differ %s" % [label, kept, cells, differ, ex])
	_expect(kept > 0 and differ == 0, "%s: kept live cells equal the noise plus the edits (%d of %d cells differ)"
			% [label, differ, cells])
	# KEPT LIGHT == FRESH (step 4): every kept chunk against a fresh fill.
	var st2: Dictionary = BrickTerrain.get_tile_pack_stats(false)
	print("[bench] %s: light chunks made %d, read %d, refused %d" % [label, int(st2.get("light_made", 0)), int(st2.get("light_hits", 0)), int(st2.get("light_refused", 0))])
	print("[bench] %s: kept light %d chunks (%d arrays); %d updates (%d changed nothing, %d fell back), %d cells changed, worst %.2f ms"
			% [label, int(st2.get("light_chunks", 0)), int(st2.get("light_arrays", 0)), int(st2.get("light_updates", 0)),
			int(st2.get("light_quiet", 0)), int(st2.get("light_fallbacks", 0)), int(st2.get("light_changed", 0)),
			float(st2.get("light_update_worst_ms", 0.0))])
	var la: Dictionary = BrickTerrain.light_audit()
	print("[bench] %s: kept light == fresh: %d chunks, %d differ %s" % [label, int(la.chunks), int(la.differ), la.examples])
	_expect(int(la.chunks) > 0 and int(la.differ) == 0, "%s: kept light equals a fresh fill (%d of %d cells differ)"
			% [label, int(la.differ), int(la.cells)])


## Box lists equal: positions exactly, sizes to the shared shape's 1 mm.
func _boxes_same(a: PackedFloat32Array, b: PackedFloat32Array) -> bool:
	if a.size() != b.size():
		return false
	for i in a.size():
		var tol := 0.0006 if i % 6 >= 3 else 0.0
		if absf(a[i] - b[i]) > tol:
			return false
	return true


func _survey(res: Dictionary, sums: Dictionary) -> void:
	if not res.has("box_lo"):
		return
	var t0 := Time.get_ticks_usec()
	TerrainCollapse.survey(res.box_lo, res.box_hi, BrickStrength.tension() * 4.0, BrickPalette.MASS_PER_CELL)
	_add(sums, "collapse survey", _ms(t0))


func _named(res: Dictionary) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var tl: PackedInt32Array = res.get("tiles", PackedInt32Array())
	for k in range(0, tl.size(), 2):
		out.append(Vector2i(tl[k], tl[k + 1]))
	return out


## A shot down onto column (x, z): find_brick then clear_runs. Returns
## clear_runs' result (empty if nothing found) with "find_ms", "clear_ms",
## "cells".
func _shoot(x: int, z: int) -> Dictionary:
	var top := BrickTerrain.surface_plate(x, z)
	var p := Vector3((x + 0.5) * stud, (top + 0.5) * plate, (z + 0.5) * stud)
	var t0 := Time.get_ticks_usec()
	var f: Dictionary = BrickTerrain.find_brick(p, Vector3.UP)
	var find_ms := _ms(t0)
	var runs: PackedInt32Array = f.get("runs", PackedInt32Array())
	if runs.is_empty():
		return {"find_ms": find_ms}
	t0 = Time.get_ticks_usec()
	var res: Dictionary = BrickTerrain.clear_runs(runs)
	res["clear_ms"] = _ms(t0)
	res["find_ms"] = find_ms
	return res


# ---------------------------------------------------------------------------
# The loads

## Why kept regions were baked again during a load (step 5a), and reset.
func _why(label: String) -> void:
	if mesh_region <= 0:
		return
	var st: Dictionary = BrickTerrain.get_tile_pack_stats(true)
	print("[bench] %s: regions baked %d, kept %d, relit %d; baked again because of: global %d, cells %d, behind cells %d, pieces %d, edge (serials or reads) %d"
			% [label, int(st.get("region_baked", 0)), int(st.get("region_reused", 0)), int(st.get("region_relit", 0)),
			int(st.get("region_why_global", 0)), int(st.get("region_why_cells", 0)), int(st.get("region_why_behind", 0)),
			int(st.get("region_why_pieces", 0)), int(st.get("region_why_edges", 0))])
	print("[bench] %s: kept regions lit again because of: light not kept %d, the light's log %d, behind walks %d"
			% [label, int(st.get("region_light_unkept", 0)), int(st.get("region_light_log", 0)),
			int(st.get("region_light_walk", 0))])


## One brick at a time over 12 tiles; every edit's tiles and sections rebuilt.
## Returns the mean plate cells a brick.
## `--warm`: the kept light's chunks made ahead round the area, as the mine
## world does (BrickTerrain.warm_light, Docs/HandoffEditCells.md 5d): a first
## edit then updates them in place and names only what it changed, and the
## checks hold that to a fresh build.
func _warm(centre: Vector2i) -> void:
	if not "--warm" in OS.get_cmdline_user_args():
		return
	var made := 0
	for dz in range(-2, 3):
		for dx in range(-2, 3):
			made += BrickTerrain.warm_light(centre.x + dx, centre.y + dz)
			# ...and the deep sections there (caves: warm_light_section),
			# a broad band of them.
			for sy in range(-6, 3):
				made += BrickTerrain.warm_light_section(centre.x + dx, sy, centre.y + dz)
	print("[bench] warm light round %s: %d chunks made" % [centre, made])


func _single(centre: Vector2i) -> float:
	var sums := {}
	var shots := 24 if quick else 60
	var cells := 0
	var hits := 0
	var named_n := 0
	var secs_n := 0
	var stale_tiles := 0
	var stale_light := 0
	var stale_secs := 0
	var kept := {}   # tile / section -> its bytes as last built
	# The tiles drawn and collided before the first shot, as in play.
	for dz in range(-2, 2):
		for dx in range(-3, 3):
			var w: Vector2i = centre + Vector2i(dx, dz)
			_collide(w, BrickTerrain.build_tile(w.x, w.y), {})
	for i in shots:
		var t := centre + Vector2i(i % 4 - 2, (i / 4) % 3 - 1)
		# Places inside the tile and on its edges (a brick at an edge names
		# its neighbour).
		var x := t.x * tile + _rng.randi_range(0, tile - 1)
		var z := t.y * tile + _rng.randi_range(0, tile - 1)
		if check:
			_warm_ring(t, kept)
		var res := _shoot(x, z)
		_add(sums, "find_brick", float(res.find_ms))
		if check and i % 6 == 3:
			# Placed ground too (--check): a floating slab two courses over the
			# ground, shading what is under it -- the light's update and the
			# live cells' range both have to follow a block placed above.
			var top := BrickTerrain.surface_plate(x, z)
			var slab: Dictionary = BrickTerrain.fill_box(Vector3i(x - 2, top + 7, z - 2), Vector3i(x + 2, top + 9, z + 2), 2, true)
			for c in _named(slab):
				_collide(c, _bake(c, sums), sums)
				kept[c] = _bytes(BrickTerrain.build_tile(c.x, c.y))
			if slab.has("light_lo"):
				for k in _box_sections(slab.light_lo, slab.light_hi):
					kept[k] = _bytes(BrickTerrain.build_section(k.x, k.y, k.z))
		if int(res.get("removed", 0)) == 0:
			continue
		hits += 1
		cells += int(res.removed)
		_add(sums, "clear_runs (main)", float(res.clear_ms))
		var named := _named(res)
		named_n += named.size()
		if check and mesh_region > 0:
			var lt: PackedInt32Array = res.get("light_tiles", PackedInt32Array())
			for k in range(0, lt.size() - 1, 2):
				_relight_check(Vector2i(lt[k], lt[k + 1]))
		var w := 0.0
		for c in named:
			var t0 := Time.get_ticks_usec()
			var d := _bake(c, sums)
			w += _ms(t0)
			_collide(c, d, sums)
			if check:
				kept[c] = _bytes(d)
		var secs := _box_sections(res.box_lo, res.box_hi)
		secs_n += secs.size()
		for k in secs:
			var t0 := Time.get_ticks_usec()
			var d := _bake_section(k, sums)
			w += _ms(t0)
			if check:
				kept[k] = _bytes(d)
		var t1 := Time.get_ticks_usec()
		_survey(res, sums)
		w += _ms(t1)
		_add(sums, "WORKER total an edit", w)
		if check:
			var st := _stale_ring(t, named, secs, kept)
			stale_tiles += st[0]
			stale_light += st[1]
			stale_secs += st[2]
	var per := float(cells) / maxf(1.0, hits)
	print("\n[bench] SINGLE: %d shots, %d bricks broken, %.1f plate cells a brick, %.2f tiles and %.2f deep sections named an edit"
			% [shots, hits, per, float(named_n) / maxf(1.0, hits), float(secs_n) / maxf(1.0, hits)])
	_print(sums)
	if check:
		print("[bench] check: after %d edits, %d tiles (%d of them light only) and %d sections changed that the edit did not name"
				% [hits, stale_tiles, stale_light, stale_secs])
		_expect(stale_tiles == 0 and stale_secs == 0,
				"single: every tile and section an edit changes is one it names (%d tiles, %d sections stale)"
				% [stale_tiles, stale_secs])
	return per


## ~200 bricks in a box over a tile corner, found and cleared at once.
func _blast(corner_tile: Vector2i, cells_a_brick: float) -> void:
	var sums := {}
	var cx := corner_tile.x * tile
	var cz := corner_tile.y * tile
	var top := BrickTerrain.surface_plate(cx, cz)
	# 20 x 20 studs, 4 courses down from the corner's top: ~4,500 cells.
	var lo := Vector3i(cx - 10, top - 11, cz - 10)
	var hi := Vector3i(cx + 9, top + 6, cz + 9)
	for t in [corner_tile, corner_tile - Vector2i(1, 0), corner_tile - Vector2i(0, 1), corner_tile - Vector2i(1, 1)]:
		_collide(t, BrickTerrain.build_tile(t.x, t.y), {})
	var t0 := Time.get_ticks_usec()
	var f: Dictionary = BrickTerrain.find_bricks(lo, hi)
	var find_ms := _ms(t0)
	var runs: PackedInt32Array = f.get("runs", PackedInt32Array())
	t0 = Time.get_ticks_usec()
	var res: Dictionary = BrickTerrain.clear_runs(runs)
	var clear_ms := _ms(t0)
	var removed := int(res.get("removed", 0))
	var named := _named(res)
	var w := find_ms
	var main := clear_ms
	if check and mesh_region > 0:
		var lt: PackedInt32Array = res.get("light_tiles", PackedInt32Array())
		for k in range(0, lt.size() - 1, 2):
			_relight_check(Vector2i(lt[k], lt[k + 1]))
	for c in named:
		var t1 := Time.get_ticks_usec()
		var d := _bake(c, sums)
		w += _ms(t1)
		main += _collide(c, d, sums)
	var secs: Array[Vector3i] = []
	if res.has("box_lo"):
		secs = _box_sections(res.box_lo, res.box_hi)
	for k in secs:
		var t1 := Time.get_ticks_usec()
		_bake_section(k, sums)
		w += _ms(t1)
	var t2 := Time.get_ticks_usec()
	_survey(res, sums)
	w += _ms(t2)
	print("\n[bench] BLAST: %d plate cells (~%d bricks at %.1f cells a brick), %d tiles, %d sections"
			% [removed, roundi(removed / maxf(1.0, cells_a_brick)), cells_a_brick, named.size(), secs.size()])
	print("  find_bricks (worker) %.2f ms, clear_runs (main) %.2f ms" % [find_ms, clear_ms])
	print("  WORKER total %.2f ms; MAIN (clear + colliders) %.2f ms" % [w, main])
	_print(sums)


## 300 bricks a second for 10 s: 5 shots a frame, 600 frames, a 3 x 3-tile
## area; each frame's tiles rebuilt once.
func _sustained(centre: Vector2i) -> void:
	var sums := {}
	var frames := 120 if quick else 600
	var per_frame := 5
	var main_ms: Array[float] = []
	var work_ms: Array[float] = []
	var bricks := 0
	var tiles_built := 0
	for c in [centre]:
		for dz in range(-2, 3):
			for dx in range(-2, 3):
				var t: Vector2i = c + Vector2i(dx, dz)
				_collide(t, BrickTerrain.build_tile(t.x, t.y), {})
	var t_all := Time.get_ticks_usec()
	for f in frames:
		var main := 0.0
		var work := 0.0
		var tiles := {}
		var lit := {}
		var edited := {}
		var lo := Vector3i(1 << 30, 1 << 30, 1 << 30)
		var hi := -lo
		var any := false
		for k in per_frame:
			var x := (centre.x - 1) * tile + _rng.randi_range(0, 3 * tile - 1)
			var z := (centre.y - 1) * tile + _rng.randi_range(0, 3 * tile - 1)
			var res := _shoot(x, z)
			work += float(res.find_ms)
			if int(res.get("removed", 0)) == 0:
				continue
			bricks += 1
			main += float(res.clear_ms)
			for c in _named(res):
				tiles[c] = true
			var lt: PackedInt32Array = res.get("light_tiles", PackedInt32Array())
			var lit_now := {}
			for q in range(0, lt.size() - 1, 2):
				lit_now[Vector2i(lt[q], lt[q + 1])] = true
				lit[Vector2i(lt[q], lt[q + 1])] = true
			for c in _named(res):
				if not lit_now.has(c):
					edited[c] = true
			lo = Vector3i(mini(lo.x, res.box_lo.x), mini(lo.y, res.box_lo.y), mini(lo.z, res.box_lo.z))
			hi = Vector3i(maxi(hi.x, res.box_hi.x), maxi(hi.y, res.box_hi.y), maxi(hi.z, res.box_hi.z))
			any = true
			# Each shot's own box: GroundCollapse merges only boxes near each
			# other (MERGE_GAP), and 5 random shots over 3 tiles rarely are.
			var t1 := Time.get_ticks_usec()
			_survey(res, sums)
			work += _ms(t1)
		# The frame's tiles named only by light, by every shot (5c).
		if check and mesh_region > 0:
			for c in lit:
				if not edited.has(c):
					_relight_check(c)
		lit.clear()
		edited.clear()
		for c in tiles:
			var t0 := Time.get_ticks_usec()
			var d := _bake(c, sums)
			work += _ms(t0)
			main += _collide(c, d, sums)
			tiles_built += 1
		if any:
			for k in _box_sections(lo, hi):
				var t0 := Time.get_ticks_usec()
				_bake_section(k, sums)
				work += _ms(t0)
		main_ms.append(main)
		work_ms.append(work)
	var wall := _ms(t_all) / 1000.0
	var secs := frames / 60.0
	print("\n[bench] SUSTAINED: %d frames (%.0f s of play), %d bricks broken (%.0f a second), %d tile bakes (%.1f a frame); ran %.1f s"
			% [frames, secs, bricks, bricks / secs, tiles_built, float(tiles_built) / frames, wall])
	print("  MAIN a frame (clear_runs + colliders): mean %.2f ms, worst %.2f ms" % [_mean(main_ms), _worst(main_ms)])
	print("  WORKER a frame (find + bakes + sections + survey): mean %.2f ms, worst %.2f ms = %.2f cores"
			% [_mean(work_ms), _worst(work_ms), _mean(work_ms) / (1000.0 / 60.0)])
	_print(sums)


# ---------------------------------------------------------------------------
# The light-reach check, and --check's stale ground

## A tunnel across the edge between tile `t` and t + (1, 0), sealed; baked;
## then a shaft down to it 8 studs inside `t`. What the shaft's edit did not
## name, built again and compared.
func _light_reach(t: Vector2i) -> void:
	var sums := {}
	var edge := (t.x + 1) * tile   # first stud of the east tile
	var z := t.y * tile + 16
	var top := 1 << 30
	for x in range(edge - 20, edge + 20):
		for dz in range(-2, 3):
			top = mini(top, BrickTerrain.surface_plate(x, z + dz))
	# 2 courses tall, 3 studs wide, its roof 4 courses under the lowest top.
	var roof := top - 12
	var floor_p := roof - 5
	BrickTerrain.fill_box(Vector3i(edge - 20, floor_p, z - 1), Vector3i(edge + 19, roof, z + 1), 0, false)
	var ring: Array = []
	for dz in range(-1, 2):
		for dx in range(-1, 3):
			ring.append(t + Vector2i(dx, dz))
	var before := {}
	for c in ring:
		before[c] = BrickTerrain.build_tile(c.x, c.y)
		for k in _sections_under(c, floor_p - 20, top + 10):
			before[k] = BrickTerrain.build_section(k.x, k.y, k.z)
	# The shaft: 2 x 2 studs, 8 studs west of the edge, from the top down to
	# the tunnel's roof.
	var sx := edge - 9
	var runs := PackedInt32Array()
	for zz in range(z, z + 2):
		for xx in range(sx, sx + 2):
			runs.append_array([xx, zz, roof, BrickTerrain.surface_plate(xx, zz)])
	var res: Dictionary = BrickTerrain.clear_runs(runs)
	var named := _named(res)
	var named_secs := _box_sections(res.box_lo, res.box_hi)
	var stale: Array[String] = []
	var light_only := 0
	for k in before:
		if (k is Vector2i and named.has(k)) or (k is Vector3i and named_secs.has(k)):
			continue
		var d: Dictionary = BrickTerrain.build_tile(k.x, k.y) if k is Vector2i 				else BrickTerrain.build_section(k.x, k.y, k.z)
		var b: Dictionary = before[k]
		if _bytes(d) == _bytes(b):
			continue
		var geo_same := _geometry(d) == _geometry(b)
		light_only += 1 if geo_same else 0
		stale.append("%s%s (%d light values differ)" % [k, " light only" if geo_same else " GEOMETRY",
				_light_diff(d, b)])
	print("\n[bench] LIGHT REACH: shaft 2 x 2 studs, 8 studs from the edge of tile %s down to a sealed tunnel across it; the edit named tiles %s and sections %s"
			% [t, named, named_secs])
	for s in stale:
		print("  stale, not named: %s" % s)
	print("  %d tiles/sections changed that the edit did not name (%d light only)" % [stale.size(), light_only])
	_expect(stale.is_empty(), "light reach: a shaft's light reaches no tile or section it did not name (%d stale)"
			% stale.size())


func _sections_under(t: Vector2i, p_lo: int, p_hi: int) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	var top_sy := _top_section(t)
	for sy in range(floori(float(p_lo) / sec_plates), mini(floori(float(p_hi) / sec_plates), top_sy) + 1):
		out.append(Vector3i(t.x, sy, t.y))
	return out


## --check: the 3 x 3 tiles round `t` (and their sections near the surface)
## built and kept before an edit, if not kept yet.
func _warm_ring(t: Vector2i, kept: Dictionary) -> void:
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var c := t + Vector2i(dx, dz)
			if not kept.has(c):
				kept[c] = _bytes(BrickTerrain.build_tile(c.x, c.y))
			var top := BrickTerrain.surface_plate(c.x * tile + 16, c.y * tile + 16)
			for k in _sections_under(c, top - 2 * sec_plates, top + 20):
				if not kept.has(k):
					kept[k] = _bytes(BrickTerrain.build_section(k.x, k.y, k.z))


## Every kept tile and section round `t` that the edit did not name, built
## again: [tiles changed, of them light only, sections changed].
func _stale_ring(t: Vector2i, named: Array[Vector2i], secs: Array[Vector3i], kept: Dictionary) -> Array:
	var n_t := 0
	var n_l := 0
	var n_s := 0
	for k in kept.keys():
		if k is Vector2i:
			if named.has(k) or absi(k.x - t.x) > 1 or absi(k.y - t.y) > 1:
				continue
			var d: Dictionary = BrickTerrain.build_tile(k.x, k.y)
			# Kept regions reused here, past what the edit named (an edge
			# region's reads into the next tile), must be a fresh bake's too.
			if mesh_region > 0:
				_region_check(k, d)
			var b := _bytes(d)
			if b != kept[k]:
				n_t += 1
				kept[k] = b
		else:
			if secs.has(k) or absi(k.x - t.x) > 1 or absi(k.z - t.y) > 1:
				continue
			var b := _bytes(BrickTerrain.build_section(k.x, k.y, k.z))
			if b != kept[k]:
				n_s += 1
				kept[k] = b
	return [n_t, n_l, n_s]


func _bytes(d: Dictionary) -> PackedByteArray:
	var out := var_to_bytes(d.get("mesh", []))
	out.append_array(var_to_bytes(d.get("boxes", PackedFloat32Array())))
	out.append_array(var_to_bytes(d.get("overlay_bricks", PackedFloat32Array())))
	out.append_array(var_to_bytes(d.get("studs", PackedFloat32Array())))
	out.append_array(var_to_bytes(d.get("behind_mesh", [])))
	return out


## The mesh without its light (CUSTOM0), and the colliders.
func _geometry(d: Dictionary) -> PackedByteArray:
	var m: Array = d.get("mesh", [])
	var out := PackedByteArray()
	if m.size() > Mesh.ARRAY_INDEX:
		out.append_array(var_to_bytes(m[Mesh.ARRAY_VERTEX]))
		out.append_array(var_to_bytes(m[Mesh.ARRAY_INDEX]))
	out.append_array(var_to_bytes(d.get("boxes", PackedFloat32Array())))
	return out


func _light_diff(a: Dictionary, b: Dictionary) -> int:
	var ma: Array = a.get("mesh", [])
	var mb: Array = b.get("mesh", [])
	if ma.size() <= Mesh.ARRAY_CUSTOM0 or mb.size() <= Mesh.ARRAY_CUSTOM0:
		return -1
	var ca = ma[Mesh.ARRAY_CUSTOM0]
	var cb = mb[Mesh.ARRAY_CUSTOM0]
	if ca == null or cb == null or ca.size() != cb.size():
		return -1
	var n := 0
	for i in ca.size():
		if ca[i] != cb[i]:
			n += 1
	return n


# ---------------------------------------------------------------------------

func _add(sums: Dictionary, key: String, v: float) -> void:
	if not sums.has(key):
		sums[key] = [0.0, 0.0, 0]
	var a: Array = sums[key]
	a[0] = float(a[0]) + v
	a[1] = maxf(float(a[1]), v)
	a[2] = int(a[2]) + 1


func _print(sums: Dictionary) -> void:
	for key in sums:
		var a: Array = sums[key]
		var unit := "" if key.ends_with("a tile") else " ms"
		print("  %-36s mean %7.2f%s  worst %7.2f%s  (n %d)" % [key, float(a[0]) / maxi(1, int(a[2])), unit,
				float(a[1]), unit, int(a[2])])


func _mean(a: Array[float]) -> float:
	var s := 0.0
	for v in a:
		s += v
	return s / maxf(1.0, a.size())


func _worst(a: Array[float]) -> float:
	var w := 0.0
	for v in a:
		w = maxf(w, v)
	return w


func _expect(ok: bool, what: String) -> void:
	print("[bench] %s  %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		failures += 1
