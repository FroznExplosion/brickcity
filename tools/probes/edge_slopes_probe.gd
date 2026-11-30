extends SceneTree

## EDGE SLOPES (Docs/TerrainRegions.md 14), headless.
##
##     godot --headless --path . --script res://tools/probes/edge_slopes_probe.gd [-- --fitted]
##
## What each check is for:
##
##   * off, none: with BrickTerrain.set_edge_slopes(false) a tile has no slope
##     instances -- every scene but the mine world is as it was.
##   * on, some: the mine world's ground has one-course steps, so tiles get
##     slopes (else the layer is drawn for nothing and nobody would notice).
##   * at a step: every slope stands on the lower ground with the step one
##     course higher behind it, its top flush with the upper ground -- placed
##     by the terrain, not scattered. A gentle one's second cell is on the
##     same lower ground.
##   * a layer only: the tile's surface mesh and colliders are the same with
##     slopes on or off (no collision, nothing in the brick store).
##   * nothing under them: no rock or tuft stands on a slope's cells. Studs
##     stay (hidden inside the slope, there when it has faded), and the
##     slope's surface is higher than a stud over every one of its cells.

var failures := 0
const TILE := 32


func _initialize() -> void:
	preload("res://scripts/terrain/worldgen_presets.gd").apply_fitted_flag()
	BrickTerrain.configure(424242)
	BrickTerrain.set_generator(1)
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_flat_mode(false)
	BrickTerrain.set_smooth_terrain(false)
	BrickTerrain.set_plate_steps(false)
	BrickTerrain.set_slope_pieces(false)
	BrickTerrain.set_bond_top(true)
	BrickTerrain.set_coarse_smooth_step(0)
	BrickTerrain.clear_terrain_edits()
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var tiles: Array[Vector2i] = []
	for i in 8:
		tiles.append(Vector2i(i * 5 - 20, 17 - i * 3))

	BrickTerrain.set_edge_slopes(false)
	var off := {}
	var none := 0
	for t in tiles:
		var d: Dictionary = BrickTerrain.build_tile(t.x, t.y)
		off[t] = d
		none += (d.get("slopes", PackedFloat32Array()) as PackedFloat32Array).size() \
				+ (d.get("slopes_long", PackedFloat32Array()) as PackedFloat32Array).size()
	_expect(none == 0, "off: no slopes (%d floats)" % none)

	BrickTerrain.set_edge_slopes(true)
	var n := [0, 0]
	var bad := 0
	var first_bad := ""
	var same_mesh := 0
	var under := 0
	var under_by := {}
	for t in tiles:
		var d: Dictionary = BrickTerrain.build_tile(t.x, t.y)
		var o: Dictionary = off[t]
		if _mesh_size(d) == _mesh_size(o) and (d.get("boxes") as PackedFloat32Array) == (o.get("boxes") as PackedFloat32Array):
			same_mesh += 1
		var taken := {}
		for k in 2:
			var buf: PackedFloat32Array = d.get("slopes_long" if k == 1 else "slopes", PackedFloat32Array())
			for i in range(0, buf.size(), 16):
				n[k] += 1
				var zdir := Vector3(buf[i + 2], 0.0, buf[i + 10])
				var org := Vector3(buf[i + 3], buf[i + 7], buf[i + 11])
				var cells: Array[Vector2i] = []
				for c in k + 1:
					var p := org + zdir * stud * (0.5 + c)
					cells.append(Vector2i(t.x * TILE + floori(p.x / stud), t.y * TILE + floori(p.z / stud)))
				var wp := org - zdir * stud * 0.5
				var wall := Vector2i(t.x * TILE + floori(wp.x / stud), t.y * TILE + floori(wp.z / stud))
				var lo := BrickTerrain.surface_plate(cells[0].x, cells[0].y)
				var ok := BrickTerrain.surface_plate(wall.x, wall.y) == lo + 3 \
						and absf(org.y - (lo + 1) * plate) < 0.001
				for c in cells:
					ok = ok and BrickTerrain.surface_plate(c.x, c.y) == lo
					taken[c - Vector2i(t.x * TILE, t.y * TILE)] = true
				if not ok:
					bad += 1
					if first_bad == "":
						first_bad = "tile %s at %s wall %s: lower %d, wall %d, y %.3f" % [t, cells[0], wall, lo,
								BrickTerrain.surface_plate(wall.x, wall.y), org.y]
		# Rocks, tufts and studs on a slope's cells.
		for key in ["pebbles", "tufts"]:
			var b: PackedFloat32Array = d.get(key, PackedFloat32Array())
			for i in range(0, b.size(), 16):
				var c := Vector2i(floori(b[i + 3] / stud), floori(b[i + 11] / stud))
				if taken.has(c):
					under += 1
					under_by[key] = int(under_by.get(key, 0)) + 1
	print("    slopes: %d steep (1 stud), %d gentle (2 studs) in %d tiles" % [n[0], n[1], tiles.size()])
	_expect(n[0] + n[1] > 0, "on: tiles have slopes (%d)" % (n[0] + n[1]))
	_expect(bad == 0, "every slope at a one-course step, flush with its top (%d off; %s)" % [bad, first_bad])
	_expect(same_mesh == tiles.size(), "a layer only: surface mesh and colliders the same (%d of %d tiles)" % [same_mesh, tiles.size()])
	_expect(under == 0, "no rock or tuft on a slope's cells (%d: %s)" % [under, under_by])
	# The slope's lowest point over a stud: the stud's front edge on the last
	# cell (PieceMeshes.slope: a brick tall at the back, a lip at the front).
	var stud_h := PieceMeshes.STUD_H
	var lowest := INF
	for depth in [1, 2]:
		var aabb := PieceMeshes.slope(depth).get_aabb()
		var lip := PieceMeshes.PLATE * 0.35
		var hgt := aabb.size.y
		var front := (float(depth) - 0.5) * stud + PieceMeshes.STUD_R
		lowest = minf(lowest, lip + (hgt - lip) * (1.0 - front / (float(depth) * stud)))
	_expect(lowest > stud_h, "a slope hides the studs under it (%.3f m over them at the least, a stud %.3f)" % [lowest, stud_h])
	BrickTerrain.set_edge_slopes(false)
	BrickTerrain.set_generator(0)
	BrickTerrain.set_bond_top(false)
	BrickTerrain.set_coarse_smooth_step(8)
	print("[slopes] %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures > 0 else 0)


func _mesh_size(d: Dictionary) -> int:
	var m: Array = d.get("mesh", [])
	if m.is_empty():
		return 0
	return (m[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()


func _expect(ok: bool, what: String) -> void:
	print("  %s  %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		failures += 1
