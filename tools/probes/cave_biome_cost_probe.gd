extends SceneTree

## The underground biomes' cost (Docs/TerrainGen2.md 3), as an A/B in one
## process so the machine's drift hits both sides alike: rounds of the same
## 24 surface tiles and their deep sections baked with the stage off
## (`underground_biomes` and `cave_slivers` off) and on, interleaved.
##
##     godot --headless --path . --script res://tools/probes/cave_biome_cost_probe.gd [-- --fitted --rounds=3]
##
## Prints each side's mean tile and section ms, cave boxes and triangles.

const Presets := preload("res://scripts/terrain/worldgen_presets.gd")


func _initialize() -> void:
	Presets.apply_fitted_flag()
	var rounds := 3
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--rounds="):
			rounds = int(a.get_slice("=", 1))
	BrickTerrain.configure(424242)
	BrickTerrain.set_generator(1)
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_smooth_terrain(false)
	BrickTerrain.set_plate_steps(false)
	BrickTerrain.set_bond_top(true)
	BrickTerrain.set_deep_tier(true)
	TerrainFit.get_calibration()
	var sides := {"off": {"underground_biomes": false, "cave_slivers": false},
			"biomes": {"underground_biomes": true, "cave_slivers": false},
			"on": {"underground_biomes": true, "cave_slivers": true}}
	var acc := {}
	for k in sides:
		acc[k] = {"tile_ms": 0.0, "tiles": 0, "sec_ms": 0.0, "secs": 0, "cave_boxes": 0, "sec_boxes": 0, "sec_tris": 0}
	var sec := BrickTerrain.get_deep_section_plates()
	var bed := BrickTerrain.get_bedrock_plate()
	for r in rounds:
		for k in sides:
			BrickTerrain.set_gen_params(sides[k])
			var a: Dictionary = acc[k]
			for i in 24:
				var tx := i * 7 - 80
				var tz := 41 - i * 5
				var t0 := Time.get_ticks_usec()
				var d: Dictionary = BrickTerrain.build_tile(tx, tz)
				a.tile_ms += float(Time.get_ticks_usec() - t0) / 1000.0
				a.tiles += 1
				a.cave_boxes += int(d.get("cave_box_count", 0))
				if i % 4 != 0:
					continue
				var floor_p := BrickTerrain.deep_top(tx, tz)
				for sy in range(floori(float(bed) / sec), floori(float(floor_p) / sec) + 1):
					t0 = Time.get_ticks_usec()
					var s: Dictionary = BrickTerrain.build_section(tx, sy, tz)
					a.sec_ms += float(Time.get_ticks_usec() - t0) / 1000.0
					if not s.has("own_lo"):
						continue
					a.secs += 1
					a.sec_tris += int(s.triangle_count)
					a.sec_boxes += (s.boxes as PackedFloat32Array).size() / 6
	for k in sides:
		var a: Dictionary = acc[k]
		print("[cave-cost] %-6s tiles %.1f ms each, %d cave boxes a round; sections %.1f ms each, %d boxes, %d tris each"
				% [k, a.tile_ms / maxf(a.tiles, 1), a.cave_boxes / rounds, a.sec_ms / maxf(a.secs, 1),
				a.sec_boxes / maxi(a.secs, 1), a.sec_tris / maxi(a.secs, 1)])
	quit(0)
