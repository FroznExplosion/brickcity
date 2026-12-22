extends SceneTree
## HOW MUCH WOULD HILLS HIDE? (Docs/TerrainVisibility.md 8: step 6, B3,
## "measure first".) Headless; a report, not checks. For eyes on the ground
## (1.6 m up) and in the air (30 m up) at several spots of the mine world's
## default world, every surface tile within `--radius=` tiles (default 8:
## the detail square at Ground detail high) is baked (build_tile, for its
## triangles) and tested: is any of 25 points on its top (each at its
## column's surface) seen from the eye over the ground's heights (a ray
## marched every 2 studs against surface_plate)? A tile with none seen is
## one occlusion culling could skip; its triangles are the saving.
##
##     godot --headless --path . --script res://tools/probes/occlusion_estimate_probe.gd [-- --radius=8 --seed=N]

func _initialize() -> void:
	var seed := 20261116
	var radius := 8
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seed="):
			seed = int(a.get_slice("=", 1))
		elif a.begins_with("--radius="):
			radius = int(a.get_slice("=", 1))
	BrickTerrain.configure(seed)
	BrickTerrain.set_generator(1)
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_island_pieces(true)
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var ts := BrickTerrain.get_tile_studs()
	var tris := {}
	var spots := [Vector2i(0, 0), Vector2i(600, 300), Vector2i(-800, 900), Vector2i(1500, -1200), Vector2i(-2000, -600), Vector2i(300, 2400)]
	var tot := {"ground": [0, 0, 0, 0], "air": [0, 0, 0, 0]}   # tiles, hidden, tris, hidden tris
	for sp in spots:
		var sea := int(floor(20.0 / plate))
		if BrickTerrain.surface_plate(sp.x, sp.y) <= sea:
			continue
		for mode in ["ground", "air"]:
			var eye_h := 1.6 if mode == "ground" else 30.0
			var eye := Vector3(sp.x * stud, (BrickTerrain.surface_plate(sp.x, sp.y) + 1) * plate + eye_h, sp.y * stud)
			var ct := Vector2i(floori(float(sp.x) / ts), floori(float(sp.y) / ts))
			var n := [0, 0, 0, 0]
			for dz in range(-radius, radius + 1):
				for dx in range(-radius, radius + 1):
					var k := ct + Vector2i(dx, dz)
					if not tris.has(k):
						tris[k] = int(BrickTerrain.build_tile(k.x, k.y).get("triangle_count", 0))
					var seen := absi(dx) <= 1 and absi(dz) <= 1
					if not seen:
						for pz in range(0, 5):
							for px in range(0, 5):
								var x := k.x * ts + mini(px * 8, ts - 1)
								var z := k.y * ts + mini(pz * 8, ts - 1)
								var p := Vector3(x * stud, (BrickTerrain.surface_plate(x, z) + 1) * plate + 0.05, z * stud)
								if _sees(eye, p, stud, plate):
									seen = true
									break
							if seen:
								break
					n[0] += 1
					n[2] += tris[k]
					if not seen:
						n[1] += 1
						n[3] += tris[k]
			print("spot %s %s: %d tiles, %d hidden (%d%%); %d triangles, %d hidden (%d%%)" % [sp, mode, n[0], n[1],
					roundi(100.0 * n[1] / maxi(n[0], 1)), n[2], n[3], roundi(100.0 * n[3] / maxi(n[2], 1))])
			for i in 4:
				tot[mode][i] += n[i]
	for mode in tot:
		var n: Array = tot[mode]
		print("ALL %s: tiles hidden %d of %d (%d%%), triangles hidden %d%%" % [mode, n[1], n[0],
				roundi(100.0 * n[1] / maxi(n[0], 1)), roundi(100.0 * n[3] / maxi(n[2], 1))])
	quit()


## Is `p` seen from `e` over the ground (the surface's heights)?
func _sees(e: Vector3, p: Vector3, stud: float, plate: float) -> bool:
	var d := p - e
	var steps := int(Vector2(d.x, d.z).length() / (2.0 * stud))
	for i in range(1, steps):
		var q := e + d * (float(i) / steps)
		var top := (BrickTerrain.surface_plate(floori(q.x / stud), floori(q.z / stud)) + 1) * plate
		if top > q.y:
			return false
	return true
