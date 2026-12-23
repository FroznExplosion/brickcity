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
##
## `--deep` (Docs/HandoffEditCells.md step 7): instead of the loads above,
## the same three inside a cave of the deep tier (section stages, section
## colliders, the same --check checks; see _deep_run). `--sec-region=16`:
## sections baked by region (step 7), each bake from kept regions compared
## with build_section_uncached under --check. `--deep-names-tiles`: a cave
## edit names the surface tiles over it (the old way).

const Presets := preload("res://scripts/terrain/worldgen_presets.gd")

const STAGES := ["sample", "pack", "tops", "caves_pieces", "faces", "faces_a", "faces_b", "behind", "behind_cells", "behind_a", "behind_b",
		"studs_scatter", "light", "light_overlay", "light_points_k", "light_overlay_k", "arrays_overlay"]

var failures := 0
var tile_band := 12        # as the library's own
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
## `--sec-region=16`: step 7's deep sections baked by region, kept regions
## reused; with --check every section bake compared with
## build_section_uncached.
var sec_region := 0
var sec_checks := 0
var sec_differ := 0
var sec_examples: Array[String] = []
var sec_relit := 0
var sec_relit_differ := 0
var sec_relit_falls := {}
var sec_relit_examples: Array[String] = []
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
		elif a.begins_with("--sec-region="):
			sec_region = int(a.get_slice("=", 1))
		elif a.begins_with("--bake-threads="):
			# A tile's regions baked side by side (default 4) or, 1, one
			# after another (Docs/HandoffEditCells.md 5d).
			BrickTerrain.set_bake_threads(int(a.get_slice("=", 1)))
		elif a.begins_with("--tile-band="):
			tile_band = int(a.get_slice("=", 1))
			BrickTerrain.set_tile_band(tile_band)
		elif a.begins_with("--sec-band="):
			BrickTerrain.set_section_band(int(a.get_slice("=", 1)))
		elif a.begins_with("--bake-threads="):
			# 5d's bake crew bakes a tile's dirty regions on up to 4 threads,
			# so a bake's ms are wall time. `--bake-threads=1`: one thread,
			# the ms are the worker's CPU time (step 8's "worker time a brick").
			BrickTerrain.set_bake_threads(int(a.get_slice("=", 1)))
	BrickTerrain.set_collider_region(region)
	# `--mesh-region=16`: step 5a's bake by region, kept regions reused.
	BrickTerrain.set_mesh_region(mesh_region)
	BrickTerrain.set_section_region(sec_region)
	# The underground part apart, as the mine world bakes (Docs/TerrainVisibility.md
	# B1): its light-only rewrite must fit it too.
	BrickTerrain.set_under_split(3.0 * BrickTerrain.get_brick_metres())
	# `--no-live`: every sample from the generated cells and the edit table
	# (Docs/HandoffEditCells.md step 2's A/B).
	BrickTerrain.set_live_cells(not ("--no-live" in args))
	# `--old-light`: every bake fills its own light grid (step 4's A/B).
	BrickTerrain.set_kept_light(not ("--old-light" in args))
	# `--deep-names-tiles`: an edit under a tile's floor names it anyway
	# (step 7's A/B).
	BrickTerrain.set_below_floor_unnamed(not ("--deep-names-tiles" in args))
	# `--edge-serials`: an edge region's reads past the tile by block serials
	# (the old way) instead of its edge boxes and the cell log.
	BrickTerrain.set_edge_serials("--edge-serials" in args)
	# `--walk-box`: a kept region's behind walks checked by every behind cell
	# in their box (the old way) instead of the cells they stepped through.
	BrickTerrain.set_walk_cells(not ("--walk-box" in args))
	# `--no-sec-crew`: a deep section's regions and behind rows one after
	# another (the old way) instead of on the bake crew.
	BrickTerrain.set_section_crew(not ("--no-sec-crew" in args))
	_setup()
	# `--seed=N`: other shots (the world is the same).
	for a in args:
		if a.begins_with("--seed="):
			_rng.seed = int(a.get_slice("=", 1))
	space = root.get_world_3d().space
	var centre := _pick_area()
	print("[bench] stud %.3f m, plate %.3f m, tile %d studs, section %d plates; area tile %s; collider regions %d studs"
			% [stud, plate, tile, sec_plates, centre, BrickTerrain.get_collider_region()])
	if "--deep" in args:
		_deep_run(centre, args)
		return
	if "--built" in args:
		_built(centre)
		print("[bench] %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
		quit(1 if failures > 0 else 0)
		return
	if "--edges" in args:
		_edges(centre)
		print("[bench] %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
		quit(1 if failures > 0 else 0)
		return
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
	# The mine world warms the light round the eye (WARM_RING 3), so a blast
	# near the player lands on warmed light: warm round each load's own area
	# (before 2026-12-03 only the single load's was, and the blast's and the
	# sustained load's first bakes made their light chunks, ~3 ms each).
	_warm(centre + Vector2i(0, 3))
	BrickTerrain.get_tile_pack_stats(true)
	_blast(centre + Vector2i(0, 3), cells_a_brick)
	_why("blast")
	_kept_colliders("blast")
	_live_check("blast")
	BrickTerrain.clear_terrain_edits()
	_clear_bodies()
	_behind_at(centre + Vector2i(0, -4))
	_warm(centre + Vector2i(0, -4))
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


## -- --edges --mesh-region=16 --sec-region=16 [--seed=N] [--quick]: small edits
## 2 to 8 studs inside a tile edge, on the surface and in the caves under it.
## A pattern brick reaches 5 studs over an edge, and a tile reads the bricks in
## the 2 studs round it, so an edit there can cut a brick the NEIGHBOUR reads: every tile and section over the edge that the
## edit did not name is built again and must be as it was (found by one shot
## in 24 of the single load, 2026-12-23: a 2x6 across the edge stayed whole in
## the next tile). And each named one from its kept regions == a fresh bake.
func _edges(centre: Vector2i) -> void:
	_behind_at(centre)
	_warm(centre)
	var kept := {}
	var what_n := {}      # kind -> [edits, named over the edge, stale]
	var examples: Array[String] = []
	var by := {}          # what named a tile over the edge -> [times, unchanged]
	for i in 120 if quick else 400:
		# 2-7 whole studs between it and one of the area's tile edges, along x or z.
		var side := _rng.randi() % 4
		var deep_in := _rng.randi_range(2, 7)
		var t := centre + Vector2i(_rng.randi_range(-1, 1), _rng.randi_range(-1, 1))
		var along := _rng.randi_range(0, tile - 1)
		var u: int = [deep_in, tile - 1 - deep_in, along, along][side]
		var v: int = [along, along, deep_in, tile - 1 - deep_in][side]
		var over: Vector2i = t + [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)][side]
		var x := t.x * tile + u
		var z := t.y * tile + v
		var top := BrickTerrain.surface_plate(x, z)
		var kind: String = ["dug", "cliff", "laid", "shot", "cave", "cave laid"][i % 6]
		var c := floori(top / 3.0)
		if kind == "cliff":
			c -= _rng.randi_range(1, 4)
		elif kind == "laid":
			c += 1
		elif kind.begins_with("cave"):
			# The first cave wall under the ground here (its floor's top cell).
			var y := top - _rng.randi_range(12, 90)
			var lowest := y - 240
			while y > lowest and BrickTerrain.solid_at(x, y, z) != 0:
				y -= 3
			while y > lowest and BrickTerrain.solid_at(x, y, z) == 0:
				y -= 1
			if y <= lowest:
				continue
			c = floori(y / 3.0) + (1 if kind == "cave laid" else 0)
		var lo := Vector3i(x, c * 3, z)
		# What is drawn over the edge, before.
		var keys: Array = [over]
		for k in _sections_under(over, lo.y - 20, lo.y + 20):
			keys.append(k)
		for k in keys:
			if not kept.has(k):
				kept[k] = _parts(BrickTerrain.build_tile(k.x, k.y) if k is Vector2i else BrickTerrain.build_section(k.x, k.y, k.z))
		var res := {}
		match kind:
			"laid", "cave laid":
				res = BrickTerrain.fill_box(lo, lo + Vector3i(0, 2, 0), 4, true)
			"shot":
				res = BrickTerrain.clear_runs(BrickTerrain.find_brick_cell(Vector3i(x, top, z)).get("runs", PackedInt32Array()))
			_:
				res = BrickTerrain.fill_box(lo, lo + Vector3i(0, 2, 0), 0, false)
		if int(res.get("changed", res.get("removed", 0))) == 0:
			continue
		var w: Array = what_n.get_or_add(kind, [0, 0, 0])
		w[0] += 1
		var named := _named(res)
		var secs := _edit_sections(res)
		for k in keys:
			var is_named: bool = named.has(k) if k is Vector2i else secs.has(k)
			var d: Dictionary = BrickTerrain.build_tile(k.x, k.y) if k is Vector2i else BrickTerrain.build_section(k.x, k.y, k.z)
			if k is Vector2i and mesh_region > 0:
				_region_check(k, d)
			var b := _parts(d)
			if is_named:
				w[1] += 1
				if k is Vector2i:
					# Its cells (the margin), a brick cut, or its light alone.
					var why := "cells"
					var cut: PackedInt32Array = res.get("cut_boxes", PackedInt32Array())
					for q in range(0, cut.size() - 5, 6):
						if Vector2i(floori(cut[q] / float(tile)), floori(cut[q + 2] / float(tile))) == k:
							why = "brick"
					var lt: PackedInt32Array = res.get("light_tiles", PackedInt32Array())
					for q in range(0, lt.size() - 1, 2):
						if Vector2i(lt[q], lt[q + 1]) == k:
							why = "light"
					var n: Array = by.get_or_add(why, [0, 0])
					n[0] += 1
					n[1] += 1 if b == kept[k] else 0
			elif b != kept[k]:
				w[2] += 1
				if examples.size() < 8:
					examples.append("%s at %s, over the edge in %s: %s" % [kind, lo, k, ", ".join(_parts_differ(kept[k], b))])
			kept[k] = b
		# The rest of what it named, for the next edits near.
		for k in kept.keys():
			if not keys.has(k) and (named.has(k) if k is Vector2i else secs.has(k)):
				kept.erase(k)
	var stale := 0
	for k in what_n:
		stale += int(what_n[k][2])
		print("[bench] edges: %-9s %3d edits, %3d named over the edge, %d stale" % [k, what_n[k][0], what_n[k][1], what_n[k][2]])
	for e in examples:
		print("  stale, not named: %s" % e)
	for k in by:
		print("[bench] edges: %d tiles over the edge named by %s, %d of them unchanged" % [by[k][0], k, by[k][1]])
	_expect(stale == 0, "edges: an edit names every tile and section over the edge whose bricks it cuts (%d stale)" % stale)
	if mesh_region > 0:
		_expect(region_checks > 0 and region_differ == 0, "edges: every rebuild from kept regions equals a fresh one (%d of %d differ) %s"
				% [region_differ, region_checks, region_examples])


## -- --built --mesh-region=16 --sec-region=16 [--check] [--seed=N]: a BUILDING
## (a tower's placed bricks, stamped as MineBuildings does) over four tiles'
## corner, edited at random: its bricks shot, bricks laid placed and not,
## bricks laid out anew with no cell changed, ground dug beside it. Each edit's tiles baked from their kept regions;
## with --check each against a fresh bake, every key. Prints the regions
## baked an edit: a shot's few, not all 13 (Docs/HandoffEditCells.md 5e).
func _built(t: Vector2i) -> void:
	_behind_at(t)
	var corner := Vector2i(t.x * tile - 10, t.y * tile - 10)
	var base := -(1 << 30)
	for z in 20:
		for x in 20:
			base = maxi(base, BrickTerrain.surface_plate(corner.x + x, corner.y + z) + 1)
	base = ceili(base / 3.0) * 3
	var o := Vector3i(corner.x, base, corner.y)
	var tower: Array = MineBuildings.tower_cells({"x": 20, "z": 20, "courses": 2 * TowerRecipe.COURSES_PER_FLOOR,
			"rooms": true, "windows": true, "stairs": true})
	BrickTerrain.fill_box(Vector3i(o.x, base - 30, o.z), Vector3i(o.x + 19, base - 1, o.z + 19), 4, true)
	for b: Array in tower:
		BrickTerrain.fill_box(o + b[0], o + b[1], int(b[2]), false)
		if b[3]:
			BrickTerrain.mark_placed(o + b[0], o + b[1], int(b[2]))
	_warm(t)
	var near: Array[Vector2i] = [t, t + Vector2i(-1, 0), t + Vector2i(0, -1), t + Vector2i(-1, -1)]
	for c in near:
		BrickTerrain.build_tile(c.x, c.y)
	var stats := {}   # what -> [edits, tiles, regions baked, regions]
	var ms := {}
	var digest := 0
	var stages := {}   # what -> stage -> [total, worst, n]
	for i in 60 if quick else 160:
		var what: String = ["shot", "shot", "laid", "built", "dug", "marked"][_rng.randi() % 6]
		var at := o + Vector3i(_rng.randi_range(-8, 27), _rng.randi_range(-6, 40), _rng.randi_range(-8, 27))
		var res := {}
		match what:
			"shot":
				var b: Array = tower[_rng.randi() % tower.size()]
				var found: Dictionary = BrickTerrain.find_brick_cell(o + (b[0] as Vector3i))
				if not found.has("runs"):
					continue
				res = BrickTerrain.clear_runs(found.runs)
			"laid", "built":
				var lo := Vector3i(at.x, floori(at.y / 3.0) * 3, at.z)
				var hi := lo + Vector3i(_rng.randi_range(0, 5), 2, _rng.randi_range(0, 3))
				res = BrickTerrain.fill_box(lo, hi, 4 + _rng.randi() % 3, false)
				if what == "laid":
					BrickTerrain.mark_placed(lo, hi, BrickTerrain.solid_at(lo.x, lo.y, lo.z))
			"marked":
				# Bricks laid out anew, no cell changed: only the key's brick
				# serials can tell (the check without them must fail).
				var mc := o + (tower[_rng.randi() % tower.size()][0] as Vector3i)
				mc.y = floori(mc.y / 3.0) * 3
				var mm := BrickTerrain.solid_at(mc.x, mc.y, mc.z)
				var mh := mc + Vector3i(_rng.randi_range(0, 3), 2, _rng.randi_range(0, 3))
				if mm == 0 or BrickTerrain.mark_placed(mc, mh, mm) == 0:
					continue
				res = {"tiles": PackedInt32Array([near[0].x, near[0].y, near[1].x, near[1].y,
						near[2].x, near[2].y, near[3].x, near[3].y])}
			"dug":
				res = BrickTerrain.fill_box(at, at + Vector3i(_rng.randi_range(0, 3), 2, _rng.randi_range(0, 3)), 0, false)
		var tiles: PackedInt32Array = res.get("tiles", PackedInt32Array())
		var st: Array = stats.get_or_add(what, [0, 0, 0, 0])
		st[0] += 1
		for k in range(0, tiles.size(), 2):
			var c := Vector2i(tiles[k], tiles[k + 1])
			if not near.has(c):
				continue
			var t0 := Time.get_ticks_usec()
			var d: Dictionary = BrickTerrain.build_tile(c.x, c.y)
			_add(ms, what, _ms(t0))
			digest = hash([digest, _digest(d)])
			var bst: Dictionary = d.get("stage_ms", {})
			for k2 in bst:
				_add(stages.get_or_add(what, {}), k2, float(bst[k2]))
			st[1] += 1
			st[2] += int(d.get("regions_baked", 0))
			st[3] += int(d.get("mesh_regions", 0))
			if check:
				_region_check(c, d)
	for k in stats:
		var st: Array = stats[k]
		print("[bench] built, %s: %d edits, %d tile bakes, %.1f of %.0f regions baked each, mean %.1f ms" % [k, st[0], st[1],
				float(st[2]) / maxi(1, st[1]), float(st[3]) / maxi(1, st[1]), float(ms[k][0]) / maxi(1, st[1]) if ms.has(k) else 0.0])
	print("[bench] built, digest of every bake (two builds that draw the same ground print the same): %d" % digest)
	for k in ["shot"]:
		var parts: Array[String] = []
		for k2 in stages.get(k, {}):
			var a: Array = stages[k][k2]
			parts.append("%s %.2f" % [k2, float(a[0]) / maxi(1, int(a[2]))])
		print("[bench] built, %s, a bake's ms: %s" % [k, ", ".join(parts)])
	if check:
		_bands_check(near)
		_expect(region_checks > 0 and region_differ == 0, "built: every bake from kept regions equals a fresh one, every key (%d of %d differ) %s"
				% [region_differ, region_checks, region_examples])


## A TALL TILE CUT BY HEIGHT (5i, set_tile_band) draws what it did uncut: the
## same triangles, studs and details with the same light, in another order.
func _bands_check(tiles: Array[Vector2i]) -> void:
	var cut := 0
	var bad: Array[String] = []
	for c in tiles:
		BrickTerrain.set_tile_band(0)
		var a: Dictionary = BrickTerrain.build_tile_uncached(c.x, c.y)
		BrickTerrain.set_tile_band(tile_band)
		var b: Dictionary = BrickTerrain.build_tile_uncached(c.x, c.y)
		cut += 1 if int(b.mesh_regions) > int(a.mesh_regions) else 0
		for k in a:
			if str(k).ends_with("_ms") or DIAG.has(k) or k in ["clear_epoch", "geo_hash"]:
				continue
			if _unordered(k, a[k]) != _unordered(k, b.get(k)):
				bad.append("%s %s" % [c, k])
	_expect(cut > 0 and bad.is_empty(), "built: %d of %d tiles cut by height, each draws what it did uncut %s" % [
			cut, tiles.size(), bad.slice(0, 8)])


## A bake's value as something equal for the same things in any order.
func _unordered(k: String, v: Variant) -> Variant:
	var out: Array = []
	if v is Array and (v as Array).size() == Mesh.ARRAY_MAX:
		var ix: PackedInt32Array = v[Mesh.ARRAY_INDEX]
		var vs: Array[int] = []
		for i in (v[Mesh.ARRAY_VERTEX] as PackedVector3Array).size():
			vs.append(hash([v[Mesh.ARRAY_VERTEX][i], v[Mesh.ARRAY_NORMAL][i], v[Mesh.ARRAY_COLOR][i],
					v[Mesh.ARRAY_TEX_UV][i], v[Mesh.ARRAY_TEX_UV2][i],
					(v[Mesh.ARRAY_CUSTOM0] as PackedByteArray).decode_u32(i * 4)]))
		for t in range(0, ix.size(), 3):
			out.append(hash([vs[ix[t]], vs[ix[t + 1]], vs[ix[t + 2]]]))
	elif v is PackedFloat32Array and k != "boxes" and k != "overlay_bricks" and (v as PackedFloat32Array).size() % 20 == 0:
		for i in range(0, (v as PackedFloat32Array).size(), 20):
			out.append(hash((v as PackedFloat32Array).slice(i, i + 20)))
	else:
		return v
	out.sort()
	return out


## What a bake hands out, in one number (timings and counts left out).
func _digest(d: Dictionary) -> int:
	var keys: Array = d.keys()
	keys.sort()
	var parts: Array[int] = []
	for k in keys:
		if not (str(k).ends_with("_ms") or DIAG.has(k) or k == "clear_epoch"):
			parts.append(hash([str(k), hash(var_to_bytes(d[k]))]))
	return hash(parts)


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
	if kg.size() == 8:
		var k := 0
		for key in ["mesh", "glass_mesh", "behind_mesh", "under_mesh"]:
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
	for pair in [["mesh", "mesh"], ["glass_mesh", "glass"], ["behind_mesh", "behind"], ["under_mesh", "under"]]:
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


## The deep sections an edit box rebuilds (terrain_deep.gd _box_keys: m studs
## and my plates out), only those that exist (under their tile's deep top).
func _box_sections(lo: Vector3i, hi: Vector3i, m := TerrainDeep.EDIT_MARGIN, my := 1) -> Array[Vector3i]:
	var a := Vector3i(floori(float(lo.x - m) / tile), floori(float(lo.y - my) / sec_plates), floori(float(lo.z - m) / tile))
	var b := Vector3i(floori(float(hi.x + m) / tile), floori(float(hi.y + my) / sec_plates), floori(float(hi.z + m) / tile))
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
	var st: Dictionary = BrickTerrain.get_tile_pack_stats(true)
	# Light chunks made in the load (each ~3.5 ms, inside a bake's light stage).
	print("[bench] %s: light chunks made %d, read %d, refused %d" % [label, int(st.get("light_made", 0)),
			int(st.get("light_hits", 0)), int(st.get("light_refused", 0))])
	if mesh_region <= 0 and sec_region <= 0:
		return
	if sec_region > 0:
		print("[bench] %s: section regions baked %d, kept %d, relit %d; baked again because of: global %d, cells %d, behind cells %d, edge serials %d; lit again: not kept %d, log %d, walks %d"
				% [label, int(st.get("sec_region_baked", 0)), int(st.get("sec_region_reused", 0)), int(st.get("sec_region_relit", 0)),
				int(st.get("sec_region_why_global", 0)), int(st.get("sec_region_why_cells", 0)), int(st.get("sec_region_why_behind", 0)),
				int(st.get("sec_region_why_edges", 0)), int(st.get("sec_region_light_unkept", 0)), int(st.get("sec_region_light_log", 0)),
				int(st.get("sec_region_light_walk", 0))])
		print("[bench] %s: section collider regions kept %d, made %d" % [label, int(st.get("sec_boxes_reused", 0)),
				int(st.get("sec_boxes_made", 0))])
	if mesh_region <= 0:
		return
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
				kept[c] = _parts(BrickTerrain.build_tile(c.x, c.y))
			if slab.has("light_lo"):
				for k in _box_sections(slab.light_lo, slab.light_hi, TerrainDeep.LIGHT_READ, TerrainDeep.LIGHT_PLATES):
					kept[k] = _parts(BrickTerrain.build_section(k.x, k.y, k.z))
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
				kept[c] = _parts(d)
		var secs := _edit_sections(res)
		secs_n += secs.size()
		for k in secs:
			var t0 := Time.get_ticks_usec()
			var d := _bake_section(k, sums)
			w += _ms(t0)
			if check:
				kept[k] = _parts(d)
		var t1 := Time.get_ticks_usec()
		_survey(res, sums)
		w += _ms(t1)
		_add(sums, "WORKER total an edit", w)
		if check:
			var st := _stale_ring(t, named, secs, kept)
			stale_tiles += st[0]
			stale_light += st[1]
			stale_secs += st[2]
			for e in st[3]:
				print("  stale, not named: shot %d in %s, box %s..%s, light plates %s..%s, named %s: %s" % [i, t,
						res.get("box_lo"), res.get("box_hi"), res.get("light_lo"), res.get("light_hi"), named, e])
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
		secs = _edit_sections(res)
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
	var named_secs := _edit_sections(res)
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
				kept[c] = _parts(BrickTerrain.build_tile(c.x, c.y))
			var top := BrickTerrain.surface_plate(c.x * tile + 16, c.y * tile + 16)
			for k in _sections_under(c, top - 2 * sec_plates, top + 20):
				if not kept.has(k):
					kept[k] = _parts(BrickTerrain.build_section(k.x, k.y, k.z))


## Every kept tile and section round `t` that the edit did not name, built
## again: [tiles changed, of them light only, sections changed, what differs].
func _stale_ring(t: Vector2i, named: Array[Vector2i], secs: Array[Vector3i], kept: Dictionary) -> Array:
	var n_t := 0
	var n_l := 0
	var n_s := 0
	var ex: Array[String] = []
	for k in kept.keys():
		if k is Vector2i:
			if named.has(k) or absi(k.x - t.x) > 1 or absi(k.y - t.y) > 1:
				continue
			var d: Dictionary = BrickTerrain.build_tile(k.x, k.y)
			# Kept regions reused here, past what the edit named (an edge
			# region's reads into the next tile), must be a fresh bake's too.
			if mesh_region > 0:
				_region_check(k, d)
			var b := _parts(d)
			if b != kept[k]:
				n_t += 1
				var what := _parts_differ(kept[k], b)
				n_l += 1 if what == ["light"] else 0
				ex.append("tile %s: %s" % [k, ", ".join(what)])
				kept[k] = b
		else:
			if secs.has(k) or absi(k.x - t.x) > 1 or absi(k.z - t.y) > 1:
				continue
			var b := _parts(BrickTerrain.build_section(k.x, k.y, k.z))
			if b != kept[k]:
				n_s += 1
				ex.append("section %s: %s" % [k, ", ".join(_parts_differ(kept[k], b))])
				kept[k] = b
	return [n_t, n_l, n_s, ex]


## A bake's parts, each as bytes: what _bytes compares, told apart (the light
## is the mesh's and the behind mesh's CUSTOM0).
func _parts(d: Dictionary) -> Dictionary:
	var light := PackedByteArray()
	var out := {}
	for part in ["mesh", "behind_mesh"]:
		var m: Array = (d.get(part, []) as Array).duplicate()
		if m.size() > Mesh.ARRAY_CUSTOM0:
			light.append_array(var_to_bytes(m[Mesh.ARRAY_CUSTOM0]))
			m[Mesh.ARRAY_CUSTOM0] = null
		out[part] = var_to_bytes(m)
	out["light"] = light
	for part in ["boxes", "overlay_bricks", "studs"]:
		out[part] = var_to_bytes(d.get(part, PackedFloat32Array()))
	return out


func _parts_differ(a: Dictionary, b: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for k: String in a:
		if a[k] != b[k]:
			out.append(k)
	return out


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
# THE DEEP CASE (`--deep`, Docs/HandoffEditCells.md step 7): the same three
# loads inside a cave of the deep tier (a section, under its tile's deep
# top), shot from inside the cave as the player would (ray_cell, then
# find_brick_cell). Each edit's sections are rebuilt as the mine world asks
# (terrain_deep.gd: the edit's box, and the light's box), and the tiles it
# names. build_section's stages (its stage_ms), each section's collider
# through TerrainTile (adopt_from / take_adopted), and the kept light's
# counts (chunks made, fallbacks) during the shots. `--check`: stale
# sections (changed, not named), kept section colliders == fresh, live ==
# fresh for the sections round the cave, kept light == independent fill.

const SEC_STAGES := ["sample", "behind_cells", "regions", "faces", "behind", "boxes", "details", "light", "light_overlay", "arrays_overlay"]
var deep_secs := {}          # section Vector3i -> TerrainTile (its region bodies)
var _cave_cells: Array[Vector3i] = []


func _deep_run(centre: Vector2i, args: PackedStringArray) -> void:
	var cave := _find_cave(centre)
	if cave.is_empty():
		_expect(false, "deep: a cave in the deep tier near the area")
		quit(1)
		return
	var ct: Vector2i = cave.tile
	var cy: int = cave.plate
	print("[bench] DEEP: cave in tile %s around plate %d (deep top %d, section %d): %d air cells with a wall near"
			% [ct, cy, BrickTerrain.deep_top(ct.x, ct.y), floori(float(cy) / sec_plates), _cave_cells.size()])
	# The eye in the cave: behind faces round it (MineWorld._behind_follow),
	# and the kept light's chunks warmed as the mine world does (`--warm`).
	BrickTerrain.set_behind_centre(Vector3i(ct.x, cy, ct.y))
	_warm(ct)
	if "--lava" in args:
		# Lava somewhere in the world, far from the cave (on the surface three
		# tiles off): a section bake must not light again for it.
		var lx := (ct.x + 3) * tile + 16
		var lz := ct.y * tile + 16
		var course := floori(float(BrickTerrain.surface_plate(lx, lz) + 1) / 3.0)
		for dz in 3:
			for dx in 3:
				BrickFluid.place(Vector3i(lx + dx, course, lz + dz), 2, 0, 3)
		BrickFluid.tick_now(2)
		print("[bench] lava pool far from the cave at %s course %d: %s" % [Vector2i(lx, lz), course, BrickFluid.stats()])
	BrickTerrain.get_tile_pack_stats(true)
	_deep_single(ct, cy)
	_light_line("deep single")
	_why("deep single")
	_kept_sections("deep single")
	_live_check_deep("deep single", ct, cy)
	_deep_blast(ct, cy)
	_light_line("deep blast")
	_why("deep blast")
	_kept_sections("deep blast")
	_live_check_deep("deep blast", ct, cy)
	_deep_sustained(ct, cy)
	_light_line("deep sustained")
	_why("deep sustained")
	_kept_sections("deep sustained")
	_live_check_deep("deep sustained", ct, cy)
	if sec_region > 0:
		var rs: Dictionary = BrickTerrain.get_tile_pack_stats(false)
		print("[bench] kept section regions: %d sections, %d regions, %.1f MB" % [int(rs.get("sec_region_sections", 0)),
				int(rs.get("sec_region_kept_regions", 0)), float(rs.get("sec_region_bytes", 0)) / 1048576.0])
		if check:
			print("[bench] section region-joined == fresh: %d bakes compared, %d differ %s" % [sec_checks, sec_differ, sec_examples])
			_expect(sec_checks > 0 and sec_differ == 0,
					"every section bake from kept regions equals build_section_uncached, every key (%d of %d differ)"
					% [sec_differ, sec_checks])
			print("[bench] section light-only == fresh: %d relit, %d differ %s; not relit %s" % [sec_relit, sec_relit_differ,
					sec_relit_examples, sec_relit_falls])
			_expect(sec_relit > 0 and sec_relit_differ == 0,
					"every section light-only rewrite equals build_section_uncached's light (%d of %d differ)"
					% [sec_relit_differ, sec_relit])
	BrickTerrain.set_section_region(0)
	for k in deep_secs:
		(deep_secs[k] as TerrainTile).free()
	deep_secs.clear()
	_clear_bodies()
	BrickTerrain.clear_terrain_edits()
	BrickTerrain.set_collider_region(0)
	BrickTerrain.set_mesh_region(0)
	TerrainFit.set_enabled(false)
	BrickTerrain.set_behind_faces(false)
	BrickTerrain.set_sky_light(false)
	BrickTerrain.set_deep_tier(false)
	BrickTerrain.set_generator(0)
	BrickTerrain.set_bond_top(false)
	BrickTerrain.set_coarse_smooth_step(8)
	BrickTerrain.set_edge_slopes(false)
	print("[bench] %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures > 0 else 0)


## The tile near `centre` whose deep sections hold the most cave: air runs of
## 9 plates or more (3 courses) in its columns, from 6 plates under its deep
## top down two sections. Fills _cave_cells with each run's middle cell where
## solid ground is within 6 studs sideways (a wall to shoot).
func _find_cave(centre: Vector2i) -> Dictionary:
	var best := {}
	var best_cells: Array[Vector3i] = []
	for dz in range(-2, 3):
		for dx in range(-2, 3):
			var t := centre + Vector2i(dx, dz)
			var top := BrickTerrain.deep_top(t.x, t.y)
			var cells: Array[Vector3i] = []
			for z in range(t.y * tile + 2, t.y * tile + tile - 2, 3):
				for x in range(t.x * tile + 2, t.x * tile + tile - 2, 3):
					var yp := top - 6
					var lo := top - 2 * sec_plates
					while yp > lo:
						if BrickTerrain.solid_at(x, yp, z) != 0:
							yp -= 1
							continue
						var hi := yp
						while yp > lo and BrickTerrain.solid_at(x, yp, z) == 0:
							yp -= 1
						if hi - yp >= 9:
							var mid := Vector3i(x, (hi + yp) / 2, z)
							for d in [Vector2i(6, 0), Vector2i(-6, 0), Vector2i(0, 6), Vector2i(0, -6)]:
								if BrickTerrain.solid_at(x + d.x, mid.y, z + d.y) != 0:
									cells.append(mid)
									break
			if cells.size() > best_cells.size():
				best_cells = cells
				var ys := 0
				for c in cells:
					ys += c.y
				best = {"tile": t, "plate": ys / cells.size()}
	_cave_cells = best_cells
	return best


## A shot from a cave cell along a random direction (mostly sideways): the
## cell the ray meets (ray_cell, the game's walk), its brick
## (find_brick_cell), cleared. As _shoot returns.
func _shoot_cave() -> Dictionary:
	for attempt in 8:
		var c: Vector3i = _cave_cells[_rng.randi_range(0, _cave_cells.size() - 1)]
		var a := _rng.randf() * TAU
		var p := _rng.randf_range(-0.5, 0.5)
		var dir := Vector3(cos(a) * cos(p), sin(p), sin(a) * cos(p))
		var from := Vector3((c.x + 0.5) * stud, (c.y + 0.5) * plate, (c.z + 0.5) * stud)
		var t0 := Time.get_ticks_usec()
		var hit: Dictionary = BrickTerrain.ray_cell(from, dir, 8.0)
		if not hit.has("cell"):
			continue
		var f: Dictionary = BrickTerrain.find_brick_cell(hit.cell)
		var find_ms := _ms(t0)
		var runs: PackedInt32Array = f.get("runs", PackedInt32Array())
		if runs.is_empty():
			continue
		t0 = Time.get_ticks_usec()
		var res: Dictionary = BrickTerrain.clear_runs(runs)
		res["clear_ms"] = _ms(t0)
		res["find_ms"] = find_ms
		return res
	return {"find_ms": 0.0}


## build_section with its stages into `sums`.
func _bake_sec(k: Vector3i, sums: Dictionary) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var d: Dictionary = BrickTerrain.build_section(k.x, k.y, k.z)
	_add(sums, "build_section", _ms(t0))
	var st: Dictionary = d.get("stage_ms", {})
	for s in SEC_STAGES:
		_add(sums, "  sec " + s, float(st.get(s, 0.0)))
	_add(sums, "  boxes a section", float(int(d.get("box_count", 0))))
	if d.has("regions_baked") and sec_region > 0:
		_add(sums, "  regions baked a section", float(int(d.regions_baked)))
		_add(sums, "  regions relit a section", float(int(d.get("regions_relit", 0))))
		if check:
			_sec_check(k, d)
	return d


## REGION-JOINED == FRESH for a section (step 7): a bake from kept regions
## against build_section_uncached, every key but timings and the counts.
func _sec_check(k: Vector3i, d: Dictionary) -> void:
	var f: Dictionary = BrickTerrain.build_section_uncached(k.x, k.y, k.z)
	sec_checks += 1
	var bad: Array[String] = []
	var keys := d.keys()
	for q in f.keys():
		if not keys.has(q):
			keys.append(q)
	for q in keys:
		if str(q).ends_with("_ms") or DIAG.has(q):
			continue
		if not d.has(q) or not f.has(q) or var_to_bytes(d[q]) != var_to_bytes(f[q]):
			bad.append(str(q))
	if not bad.is_empty():
		sec_differ += 1
		if sec_examples.size() < 6:
			sec_examples.append("%s %s" % [k, bad])


## A section's collider through TerrainTile, as terrain_deep.gd's refresh:
## the new section adopts the old one's unchanged region bodies.
func _collide_sec(k: Vector3i, d: Dictionary, sums: Dictionary) -> float:
	var old: TerrainTile = deep_secs.get(k)
	if not d.has("own_lo"):
		return 0.0
	var t := TerrainTile.new()
	t.phases = true
	root.add_child(t)
	t.build(k.x, k.z, mat, d.duplicate())
	var b0 := TerrainTile.bodies_built
	var x0 := TerrainTile.boxes_added
	var t0 := Time.get_ticks_usec()
	if old != null:
		t.adopt_from(old)
	t.add_collision()
	if old != null:
		t.take_adopted(old)
		old.free()
	var ms := _ms(t0)
	deep_secs[k] = t
	_add(sums, "section collider: bodies built", float(TerrainTile.bodies_built - b0))
	_add(sums, "section collider: boxes added", float(TerrainTile.boxes_added - x0))
	_add(sums, "section collider (main)", ms)
	return ms


## The sections an edit asks for in the mine world: its box's, and its
## light box's (terrain_deep.refresh_box twice, mine_world.gd).
func _edit_sections(res: Dictionary) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	if res.has("box_lo"):
		out = _box_sections(res.box_lo, res.box_hi)
	# As TerrainDeep.refresh_box: where bricks it cut lie over a tile edge.
	var cut: PackedInt32Array = res.get("cut_boxes", PackedInt32Array())
	for i in range(0, cut.size() - 5, 6):
		for k in _box_sections(Vector3i(cut[i], cut[i + 1], cut[i + 2]), Vector3i(cut[i + 3], cut[i + 4], cut[i + 5]), 0):
			if not out.has(k):
				out.append(k)
	if res.has("light_lo"):
		for k in _box_sections(res.light_lo, res.light_hi, TerrainDeep.LIGHT_READ, TerrainDeep.LIGHT_PLATES):
			if not out.has(k):
				out.append(k)
	return out


## The sections round the cave (3 x 3 tiles, the cave's section and one up
## and down) drawn and collided before the shots, as in play.
func _deep_ring(ct: Vector2i, cy: int) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	var sy := floori(float(cy) / sec_plates)
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var t := ct + Vector2i(dx, dz)
			var top_sy := _top_section(t)
			for y in range(sy - 1, mini(sy + 1, top_sy) + 1):
				out.append(Vector3i(t.x, y, t.y))
	return out


func _light_line(label: String) -> void:
	var st: Dictionary = BrickTerrain.get_tile_pack_stats(false)
	print("[bench] %s: kept light %d updates (%d changed nothing, %d fell back), %d chunks made, worst update %.2f ms"
			% [label, int(st.get("light_updates", 0)), int(st.get("light_quiet", 0)), int(st.get("light_fallbacks", 0)),
			int(st.get("light_made", 0)), float(st.get("light_update_worst_ms", 0.0))])


func _light_counts() -> Array:
	var st: Dictionary = BrickTerrain.get_tile_pack_stats(false)
	return [int(st.get("light_made", 0)), int(st.get("light_fallbacks", 0))]


func _deep_single(ct: Vector2i, cy: int) -> void:
	var sums := {}
	var shots := 24 if quick else 60
	var hits := 0
	var cells := 0
	var tiles_named := 0
	var secs_named := 0
	var stale_secs := 0
	var stale_tiles := 0
	var stale_ex: Array[String] = []
	var kept := {}
	var kept_geo := {}
	var ring := _deep_ring(ct, cy)
	for k in ring:
		var d: Dictionary = BrickTerrain.build_section(k.x, k.y, k.z)
		_collide_sec(k, d, {})
		if check:
			kept[k] = _bytes(d)
			kept_geo[k] = _geometry(d)
	if check:
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				var t := ct + Vector2i(dx, dz)
				kept[t] = _bytes(BrickTerrain.build_tile(t.x, t.y))
	var lc0 := _light_counts()
	for i in shots:
		var res := _shoot_cave()
		_add(sums, "find (ray_cell + find_brick_cell)", float(res.find_ms))
		if int(res.get("removed", 0)) == 0:
			continue
		hits += 1
		cells += int(res.removed)
		_add(sums, "clear_runs (main)", float(res.clear_ms))
		var named := _named(res)
		tiles_named += named.size()
		var w := 0.0
		for c in named:
			var t0 := Time.get_ticks_usec()
			var d := _bake(c, sums)
			w += _ms(t0)
			if check:
				kept[c] = _bytes(d)
		var secs := _edit_sections(res)
		secs_named += secs.size()
		if check and sec_region > 0:
			var cell_secs := _box_sections(res.box_lo, res.box_hi)
			for k in secs:
				if not cell_secs.has(k):
					_sec_relight_check(k)
		var ws := 0.0
		for k in secs:
			var t0 := Time.get_ticks_usec()
			var d := _bake_sec(k, sums)
			ws += _ms(t0)
			_collide_sec(k, d, sums)
			if check:
				kept[k] = _bytes(d)
				kept_geo[k] = _geometry(d)
		w += ws
		_add(sums, "SECTIONS an edit (worker)", ws)
		_add(sums, "WORKER total an edit", w)
		if check:
			for k in kept.keys():
				if k is Vector3i and not secs.has(k):
					var d2: Dictionary = BrickTerrain.build_section(k.x, k.y, k.z)
					var b := _bytes(d2)
					if b != kept[k]:
						stale_secs += 1
						if stale_ex.size() < 6:
							stale_ex.append("%s (edit box %s..%s, light %s..%s, %s)" % [k, res.get("box_lo"), res.get("box_hi"),
									res.get("light_lo"), res.get("light_hi"), "light only" if _geometry(d2) == kept_geo.get(k, PackedByteArray()) else "geometry or unknown"])
						kept[k] = b
				elif k is Vector2i and not named.has(k):
					var b := _bytes(BrickTerrain.build_tile(k.x, k.y))
					if b != kept[k]:
						stale_tiles += 1
						kept[k] = b
	var lc1 := _light_counts()
	print("\n[bench] DEEP SINGLE: %d shots, %d bricks broken, %.1f plate cells a brick, %.2f tiles and %.2f sections named an edit; light chunks made in the shots %d, fallbacks %d"
			% [shots, hits, float(cells) / maxf(1.0, hits), float(tiles_named) / maxf(1.0, hits),
			float(secs_named) / maxf(1.0, hits), lc1[0] - lc0[0], lc1[1] - lc0[1]])
	_print(sums)
	_expect(hits > 0, "deep single: shots in the cave break bricks (%d of %d)" % [hits, shots])
	if check:
		print("[bench] deep check: after %d edits, %d sections and %d tiles changed that the edit did not name %s"
				% [hits, stale_secs, stale_tiles, stale_ex])
		_expect(stale_secs == 0 and stale_tiles == 0,
				"deep single: every section and tile an edit changes is one it names (%d sections, %d tiles stale)"
				% [stale_secs, stale_tiles])


## ~150 bricks out of a cave wall at once (a grenade in a cave): a box of
## 12 x 12 studs and 4 courses round a wall cell next to the cave.
func _deep_blast(ct: Vector2i, cy: int) -> void:
	var sums := {}
	var c: Vector3i = _cave_cells[_cave_cells.size() / 2]
	var lo := Vector3i(c.x - 6, c.y - 6, c.z - 6)
	var hi := Vector3i(c.x + 5, c.y + 5, c.z + 5)
	var t0 := Time.get_ticks_usec()
	var f: Dictionary = BrickTerrain.find_bricks(lo, hi)
	var find_ms := _ms(t0)
	t0 = Time.get_ticks_usec()
	var res: Dictionary = BrickTerrain.clear_runs(f.get("runs", PackedInt32Array()))
	var clear_ms := _ms(t0)
	var w := find_ms
	var main := clear_ms
	var named := _named(res)
	for t in named:
		var t1 := Time.get_ticks_usec()
		_bake(t, sums)
		w += _ms(t1)
	var secs := _edit_sections(res)
	var ws := 0.0
	for k in secs:
		var t1 := Time.get_ticks_usec()
		var d := _bake_sec(k, sums)
		ws += _ms(t1)
		main += _collide_sec(k, d, sums)
	w += ws
	print("\n[bench] DEEP BLAST: %d plate cells at %s, %d tiles, %d sections named" % [int(res.get("removed", 0)), c,
			named.size(), secs.size()])
	print("  find_bricks (worker) %.2f ms, clear_runs (main) %.2f ms" % [find_ms, clear_ms])
	print("  SECTIONS (worker) %.2f ms; WORKER total %.2f ms; MAIN (clear + section colliders) %.2f ms" % [ws, w, main])
	_print(sums)


## 300 bricks a second in the cave: 5 shots a frame, each frame's tiles and
## sections rebuilt once.
func _deep_sustained(ct: Vector2i, cy: int) -> void:
	var sums := {}
	var frames := 120 if quick else 600
	var main_ms: Array[float] = []
	var work_ms: Array[float] = []
	var sec_ms: Array[float] = []
	var bricks := 0
	var bakes := 0
	var lc0 := _light_counts()
	for f in frames:
		var main := 0.0
		var work := 0.0
		var tiles := {}
		var secs := {}
		for k in 5:
			var res := _shoot_cave()
			work += float(res.find_ms)
			if int(res.get("removed", 0)) == 0:
				continue
			bricks += 1
			main += float(res.clear_ms)
			for c in _named(res):
				tiles[c] = true
			for s in _edit_sections(res):
				secs[s] = true
		for c in tiles:
			var t0 := Time.get_ticks_usec()
			_bake(c, sums)
			work += _ms(t0)
		var ws := 0.0
		for s in secs:
			var t0 := Time.get_ticks_usec()
			var d := _bake_sec(s, sums)
			ws += _ms(t0)
			main += _collide_sec(s, d, sums)
			bakes += 1
		work += ws
		main_ms.append(main)
		work_ms.append(work)
		sec_ms.append(ws)
	var lc1 := _light_counts()
	var secs_t := frames / 60.0
	print("\n[bench] DEEP SUSTAINED: %d frames (%.0f s of play), %d bricks (%.0f a second), %d section bakes (%.1f a frame); light chunks made %d, fallbacks %d"
			% [frames, secs_t, bricks, bricks / secs_t, bakes, float(bakes) / frames, lc1[0] - lc0[0], lc1[1] - lc0[1]])
	print("  MAIN a frame (clear_runs + section colliders): mean %.2f ms, worst %.2f ms" % [_mean(main_ms), _worst(main_ms)])
	print("  SECTIONS a frame (worker): mean %.2f ms, worst %.2f ms" % [_mean(sec_ms), _worst(sec_ms)])
	print("  WORKER a frame (find + tiles + sections): mean %.2f ms, worst %.2f ms = %.2f cores"
			% [_mean(work_ms), _worst(work_ms), _mean(work_ms) / (1000.0 / 60.0)])
	_print(sums)


## LIGHT-ONLY == FRESH for a section (step 7, the tiles' 5c): a section the
## edit named for its light alone relit (relight_section) before anything
## bakes it, its attribute streams, studs, overlay bricks and light keys
## against build_section_uncached's.
func _sec_relight_check(k: Vector3i) -> void:
	var f: Dictionary = BrickTerrain.build_section_uncached(k.x, k.y, k.z)
	var arrays: Array = f.get("mesh", [])
	if arrays.is_empty():
		return
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, TerrainTile.CUSTOM0_FLAGS)
	var layout := TerrainTile.layout_of(am.surface_get_format(0), am.surface_get_array_len(0))
	var r: Dictionary = BrickTerrain.relight_section(k.x, k.y, k.z, layout)
	if r.has("fallback_why"):
		sec_relit_falls[r.fallback_why] = int(sec_relit_falls.get(r.fallback_why, 0)) + 1
		return
	if not r.has("attr_mesh"):
		sec_relit_falls["geometry changed"] = int(sec_relit_falls.get("geometry changed", 0)) + 1
		return
	sec_relit += 1
	var bad: Array[String] = []
	for pair in [["mesh", "mesh"], ["glass_mesh", "glass"], ["behind_mesh", "behind"]]:
		var fa: Array = f.get(pair[0], [])
		var want := PackedByteArray()
		if not fa.is_empty():
			want = (BrickTerrain.attribute_stream(fa, layout) as Dictionary).get("bytes", PackedByteArray())
		if r.get("attr_" + pair[1], PackedByteArray()) != want:
			bad.append(pair[1])
	for q in ["studs", "overlay_bricks", "sky_dark", "light_lo", "light_hi", "stud_stride", "slopes", "slopes_long",
			"slopes_curved", "slope_corners_in", "slope_corners_out", "detail_tiles", "spikes"]:
		if var_to_bytes(r.get(q)) != var_to_bytes(f.get(q)):
			bad.append(q)
	if int(r.get("geo_hash", 0)) != int(f.get("geo_hash", 0)):
		bad.append("geo_hash")
	if not bad.is_empty():
		sec_relit_differ += 1
		if sec_relit_examples.size() < 6:
			sec_relit_examples.append("%s %s" % [k, bad])


## KEPT == FRESH for the sections' colliders: every held section's region
## bodies against a fresh build_section's boxes.
func _kept_sections(label: String) -> void:
	if not check:
		return
	var differ := 0
	var regions := 0
	var ex: Array[String] = []
	for k in deep_secs:
		var t: TerrainTile = deep_secs[k]
		var d: Dictionary = BrickTerrain.build_section(k.x, k.y, k.z)
		var boxes: PackedFloat32Array = d.get("boxes", PackedFloat32Array())
		var regs: PackedInt32Array = d.get("box_regions", PackedInt32Array())
		for r in regs.size() - 1:
			regions += 1
			var want := boxes.slice(regs[r] * 6, regs[r + 1] * 6)
			var have := PackedFloat32Array()
			if r < t._bodies.size() and t._bodies[r].is_valid():
				var body := t._bodies[r]
				for i in PhysicsServer3D.body_get_shape_count(body):
					var o: Vector3 = PhysicsServer3D.body_get_shape_transform(body, i).origin
					var h: Vector3 = PhysicsServer3D.shape_get_data(PhysicsServer3D.body_get_shape(body, i))
					have.append_array([o.x, o.y, o.z, h.x * 2.0, h.y * 2.0, h.z * 2.0])
			if not _boxes_same(have, want):
				differ += 1
				if ex.size() < 4:
					ex.append("%s r%d: %d held, %d fresh" % [k, r, have.size() / 6, want.size() / 6])
	print("[bench] %s: kept section colliders == fresh: %d of %d regions differ %s" % [label, differ, regions, ex])
	_expect(differ == 0 and regions > 0, "%s: every section region body holds a fresh build's boxes (%d of %d differ)"
			% [label, differ, regions])


## LIVE == FRESH for the sections round the cave and their tiles, and the
## kept light against an independent fill (as _live_check).
func _live_check_deep(label: String, ct: Vector2i, cy: int) -> void:
	var st: Dictionary = BrickTerrain.get_tile_pack_stats(false)
	print("[bench] %s: live cells %d tiles %.1f MB, %d sections %.1f MB" % [label, int(st.get("live_kept", 0)),
			float(st.get("live_bytes", 0)) / 1048576.0, int(st.get("live_sec_kept", 0)),
			float(st.get("live_sec_bytes", 0)) / 1048576.0])
	if not check:
		return
	var kept := 0
	var cells := 0
	var differ := 0
	var ex: Array = []
	var sy0 := floori(float(cy) / sec_plates)
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var t := ct + Vector2i(dx, dz)
			for sy in [-2147483648, sy0 - 1, sy0, sy0 + 1]:
				var a: Dictionary = BrickTerrain.live_audit(t.x, t.y, sy)
				if not bool(a.kept):
					continue
				kept += 1
				cells += int(a.cells)
				differ += int(a.differ)
				if int(a.differ) > 0 and ex.size() < 4:
					ex.append("%s sy %d: %d differ %s" % [t, sy, int(a.differ), a.examples])
	print("[bench] %s: live cells == fresh: %d kept tiles/sections, %d cells, %d differ %s" % [label, kept, cells, differ, ex])
	_expect(kept > 0 and differ == 0, "%s: kept live cells equal the noise plus the edits (%d of %d cells differ)"
			% [label, differ, cells])
	var st2: Dictionary = BrickTerrain.get_tile_pack_stats(false)
	print("[bench] %s: kept light %d chunks; %d updates (%d fell back), worst %.2f ms" % [label,
			int(st2.get("light_chunks", 0)), int(st2.get("light_updates", 0)), int(st2.get("light_fallbacks", 0)),
			float(st2.get("light_update_worst_ms", 0.0))])
	var la: Dictionary = BrickTerrain.light_audit()
	print("[bench] %s: kept light == fresh: %d chunks, %d differ %s" % [label, int(la.chunks), int(la.differ), la.examples])
	_expect(int(la.chunks) > 0 and int(la.differ) == 0, "%s: kept light equals a fresh fill (%d of %d cells differ)"
			% [label, int(la.differ), int(la.cells)])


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
