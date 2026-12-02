extends SceneTree

## THE SAME OUTPUT, BYTE FOR BYTE (Docs/HandoffEditCells.md step 5): every key
## build_tile and build_section hand out, hashed, for a fixed area of the mine
## world's ground after a fixed script of edits (shots, a slab placed, a blast
## and a pit into a cave). Headless.
##
##     godot --headless --path . --script res://tools/probes/terrain_hash_probe.gd -- --save=NAME
##     godot --headless --path . --script res://tools/probes/terrain_hash_probe.gd -- --compare=NAME
##
## `--save` writes the hashes to user://dev/terrain_hashes_NAME.txt; `--compare`
## builds again and names every tile, section and key that differs from it. A
## change that must not change the ground (a faster pass, the region bake with
## one region) is checked by saving with the old DLL and comparing with the
## new. `--region=N`: BrickTerrain.set_mesh_region(N) first (0 / 32: the
## whole tile, as before step 5). `--bake-threads=N`: the threads a tile's
## regions bake on (1: one after another; save with 1, compare with 4).

const Presets := preload("res://scripts/terrain/worldgen_presets.gd")

var tile := 32
var sec_plates := 96
var stud := 0.0
var plate := 0.0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var save := ""
	var compare := ""
	var region := 0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--save="):
			save = a.get_slice("=", 1)
		elif a.begins_with("--compare="):
			compare = a.get_slice("=", 1)
		elif a.begins_with("--region="):
			region = int(a.get_slice("=", 1))
		elif a.begins_with("--bake-threads="):
			# Regions baked side by side or one after another (HandoffEditCells.md 5d).
			ClassDB.class_call_static("BrickTerrain", "set_bake_threads", int(a.get_slice("=", 1)))
	_setup()
	if region != 0 and ClassDB.class_has_method("BrickTerrain", "set_mesh_region"):
		ClassDB.class_call_static("BrickTerrain", "set_mesh_region", region)
	var centre := _pick_area()
	BrickTerrain.set_behind_centre(Vector3i(centre.x, BrickTerrain.surface_plate(
			centre.x * tile + 16, centre.y * tile + 16), centre.y))
	BrickTerrain.set_light_centre(centre)
	_edits(centre)
	var lines := PackedStringArray()
	var t0 := Time.get_ticks_usec()
	for dz in range(-2, 2):
		for dx in range(-2, 3):
			var t := centre + Vector2i(dx, dz)
			var d: Dictionary = BrickTerrain.build_tile(t.x, t.y)
			lines.append_array(_hash_lines("tile %d %d" % [t.x, t.y], d))
			var top := BrickTerrain.surface_plate(t.x * tile + 16, t.y * tile + 16)
			var top_sy := floori(float(BrickTerrain.deep_top(t.x, t.y) - 1) / sec_plates)
			for sy in range(floori(float(top - 2 * sec_plates) / sec_plates), top_sy + 1):
				var s: Dictionary = BrickTerrain.build_section(t.x, sy, t.y)
				lines.append_array(_hash_lines("section %d %d %d" % [t.x, sy, t.y], s))
	print("[hash] %d lines, built in %.0f ms" % [lines.size(), (Time.get_ticks_usec() - t0) / 1000.0])
	DirAccess.make_dir_recursive_absolute(UserPaths.DEV)
	var failures := 0
	if save != "":
		var f := FileAccess.open(UserPaths.DEV + "terrain_hashes_%s.txt" % save, FileAccess.WRITE)
		f.store_string("\n".join(lines))
		f.close()
		print("[hash] saved %s" % save)
	if compare != "":
		var f := FileAccess.open(UserPaths.DEV + "terrain_hashes_%s.txt" % compare, FileAccess.READ)
		if f == null:
			print("[hash] FAIL no saved hashes named %s" % compare)
			failures += 1
		else:
			var want := f.get_as_text().split("\n")
			var have := {}
			for l in lines:
				have[l.rsplit(" ", true, 1)[0]] = l
			var differ := 0
			var missing := 0
			for l in want:
				var k := l.rsplit(" ", true, 1)[0]
				if not have.has(k):
					missing += 1
					if missing <= 8:
						print("  missing now: %s" % k)
				elif have[k] != l:
					differ += 1
					if differ <= 24:
						print("  differs: %s" % k)
			print("[hash] compare with %s: %d of %d keys differ, %d missing, %d now" % [compare, differ,
					want.size(), missing, lines.size()])
			failures += 1 if differ > 0 or missing > 0 or want.size() != lines.size() else 0
	print("[hash] %s" % ("PASS" if failures == 0 else "FAIL"))
	quit(1 if failures > 0 else 0)


## Every key's bytes hashed, one line a key ("<what> <key> <sha256>").
func _hash_lines(what: String, d: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var keys := d.keys()
	keys.sort()
	for k in keys:
		if str(k).ends_with("_ms") or k == "stage_ms" or str(k).begins_with("regions_") 				or k == "mesh_regions":
			continue   # timings, and how many regions were baked or kept
		var h := HashingContext.new()
		h.start(HashingContext.HASH_SHA256)
		h.update(var_to_bytes(d[k]))
		out.append("%s %s %s" % [what, k, h.finish().hex_encode().substr(0, 16)])
	return out


## Shots, a slab, a blast and a pit, all on a fixed seed and fixed places.
func _edits(c: Vector2i) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5150
	for i in 40:
		var x := (c.x - 2) * tile + rng.randi_range(0, 5 * tile - 1)
		var z := (c.y - 2) * tile + rng.randi_range(0, 4 * tile - 1)
		var top := BrickTerrain.surface_plate(x, z)
		var f: Dictionary = BrickTerrain.find_brick(Vector3((x + 0.5) * stud, (top + 0.5) * plate,
				(z + 0.5) * stud), Vector3.UP)
		var runs: PackedInt32Array = f.get("runs", PackedInt32Array())
		if not runs.is_empty():
			BrickTerrain.clear_runs(runs)
	# A slab two courses over the ground.
	var sx := c.x * tile + 5
	var sz := c.y * tile + 9
	var st := BrickTerrain.surface_plate(sx, sz)
	BrickTerrain.fill_box(Vector3i(sx - 2, st + 7, sz - 2), Vector3i(sx + 3, st + 9, sz + 3), 2, true)
	# A blast over a tile corner.
	var bx := c.x * tile
	var bz := c.y * tile
	var bt := BrickTerrain.surface_plate(bx, bz)
	var fb: Dictionary = BrickTerrain.find_bricks(Vector3i(bx - 8, bt - 9, bz - 8), Vector3i(bx + 7, bt + 6, bz + 7))
	var br: PackedInt32Array = fb.get("runs", PackedInt32Array())
	if not br.is_empty():
		BrickTerrain.clear_runs(br)
	# A pit 30 plates deep in the next tile, and a tunnel off its foot.
	var px := (c.x + 1) * tile + 12
	var pz := c.y * tile + 14
	var pt := BrickTerrain.surface_plate(px, pz)
	BrickTerrain.fill_box(Vector3i(px, pt - 30, pz), Vector3i(px + 3, pt, pz + 3), 0, false)
	BrickTerrain.fill_box(Vector3i(px - 14, pt - 30, pz + 1), Vector3i(px, pt - 25, pz + 2), 0, false)


## As MineWorld._ready and _start_world set the terrain up (the bench's).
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
	TerrainFit.configure(fill)
	TerrainFit.set_enabled(bool(fill.get("fitted", false)))
	BrickTerrain.set_behind_faces(true)
	BrickTerrain.set_collider_region(16)
	stud = BrickWorld.get_stud_metres()
	plate = BrickWorld.get_plate_metres()
	tile = BrickTerrain.get_tile_studs()
	sec_plates = BrickTerrain.get_deep_section_plates()


## A tile on dry, gentle land near the origin (the bench's).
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
			if BrickTerrain.surface_plate(cx, cz) <= sea_p + 6:
				continue
			return t
	return Vector2i(3, -5)
