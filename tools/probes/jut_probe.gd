extends SceneTree

## JUTS (Docs/TerrainRegions.md 14.3), headless.
##
##     godot --headless --path . --script res://tools/probes/jut_probe.gd
##
## Juts are generated ground: a pattern brick running 1-2 studs out of a
## cave wall into the air. What each check is for:
##
##   * some: with the pattern library on and the default share, the caves
##     under the probe's tiles have juts (else the setting does nothing).
##   * only air becomes solid: turning juts on never takes a solid cell away.
##   * only cave air: every jut cell is under its column's generated top.
##   * most of the brick in the wall: each jut cell's pattern brick (as the
##     library lays it, TerrainFit.brick_at) has at most 2 cells of air in
##     that course without juts, fewer than half its cells.
##   * the readers agree: BrickTerrain.solid_at sees every jut (it and every
##     other reader -- tile and section samples, the collapse survey, the
##     water -- ask the one generator function, biome_cell).
##   * edits win: a jut dug out stays dug.
##   * run order: the fit turned on BEFORE the world is set (as every probe's
##     `--fitted` does: apply_fitted_flag, then BrickTerrain.configure) gives
##     the same cells as turned on after it. Its library was made for the
##     world that was set then, calibrated on that ground (the classic field:
##     no calibration at all) -- other pattern bricks, so other juts; 63 cells
##     where 71 belong, two of them in terrain_collapse_probe's cave ceiling
##     (Docs/TerrainRegions.md 14.7). A world change now drops the library and
##     it is made again for the new world.

var failures := 0
const TILE := 32
const Presets := preload("res://scripts/terrain/worldgen_presets.gd")


func _initialize() -> void:
	BrickTerrain.configure(424242)
	BrickTerrain.set_generator(1)
	BrickTerrain.reset_gen_params()
	BrickTerrain.clear_terrain_edits()
	var tiles: Array[Vector2i] = []
	for i in 4:
		tiles.append(Vector2i(i * 5 - 20, 17 - i * 3))
	var boxes: Array = []
	for t in tiles:
		var top := BrickTerrain.deep_top(t.x, t.y)
		var c_hi := floori(float(top - 1) / 3.0) - 1
		boxes.append([t, c_hi - 24, c_hi])

	TerrainFit.configure(Presets.complete_bricks({"juts": 0.0}))
	TerrainFit.set_enabled(true)
	var off := _cells(boxes)
	var t0 := Time.get_ticks_usec()
	# The share the probe tries (the preset's is 0 until the user decides).
	TerrainFit.configure(Presets.complete_bricks({"juts": 0.3}))
	TerrainFit.set_enabled(true)
	var on := _cells(boxes)
	print("    read %d cells twice (%.0f ms the second, juts on)" % [off.size(), (Time.get_ticks_usec() - t0) / 1000.0])

	var juts := 0
	var lost := 0
	var above := 0
	var bad := 0
	var first_bad := ""
	for k in off:
		var a: int = off[k]
		var b: int = on[k]
		if a != 0 and b == 0:
			lost += 1
		if a == 0 and b != 0:
			juts += 1
			if k.y * 3 + 2 >= BrickTerrain.generated_plate(k.x, k.z):
				above += 1
			var br: Dictionary = TerrainFit.brick_at(k.x, k.y, k.z)
			var air := 0
			var n := int(br.sx) * int(br.sz)
			for dz in int(br.sz):
				for dx in int(br.sx):
					var q := Vector3i(int(br.x) + dx, k.y, int(br.z) + dz)
					var v: int = off.get(q, -1)
					if v == -1:
						n = -1   # reaches past the boxes: not judged
					elif v == 0:
						air += 1
			if n < 0:
				continue
			if air > 2 or air * 2 >= n:
				bad += 1
				if first_bad == "":
					first_bad = "%s: brick %s, %d air of %d" % [k, br, air, n]
	print("    juts: %d cells" % juts)
	_expect(juts > 0, "the caves have juts (%d)" % juts)
	_expect(lost == 0, "juts only fill air (%d solid cells lost)" % lost)
	_expect(above == 0, "juts only in caves, under the generated top (%d over it)" % above)
	_expect(bad == 0, "each jut's brick is mostly in the wall (%d not; %s)" % [bad, first_bad])

	var agree := 0
	var disagree := 0
	for k in on:
		if int(off[k]) == 0 and int(on[k]) != 0:
			if BrickTerrain.solid_at(k.x, k.y * 3 + 1, k.z) != 0:
				agree += 1
			else:
				disagree += 1
	_expect(disagree == 0 and agree == juts, "solid_at sees every jut (%d of %d)" % [agree, juts])

	# Edits win: one jut dug out.
	for k in on:
		if int(off[k]) == 0 and int(on[k]) != 0:
			BrickTerrain.fill_box(Vector3i(k.x, k.y * 3, k.z), Vector3i(k.x, k.y * 3 + 2, k.z), 0, false)
			_expect(BrickTerrain.solid_at(k.x, k.y * 3 + 1, k.z) == 0, "a jut dug out stays dug")
			break
	BrickTerrain.clear_terrain_edits()

	# Run order: the fit on first, under another world, then this one.
	TerrainFit.set_enabled(false)
	BrickTerrain.set_generator(0)
	BrickTerrain.configure(7)
	TerrainFit.configure(Presets.complete_bricks({"juts": 0.3}))
	TerrainFit.set_enabled(true)
	BrickTerrain.configure(424242)
	BrickTerrain.set_generator(1)
	BrickTerrain.reset_gen_params()
	var late := _cells(boxes)
	var differ := 0
	for k in on:
		if int(on[k]) != int(late.get(k, -1)):
			differ += 1
	_expect(differ == 0, "the fit turned on before the world gives the same cells (%d differ)" % differ)
	var cal: Dictionary = TerrainFit.get_calibration()
	_expect(cal.has("scales"), "and its library is calibrated on this world's ground")

	TerrainFit.set_enabled(false)
	BrickTerrain.set_deep_tier(false)
	BrickTerrain.set_generator(0)
	print("[juts] %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures > 0 else 0)


## Each cell of the boxes (course granularity), its material at the course's
## middle plate: Vector3i(x, course, z) -> material.
func _cells(boxes: Array) -> Dictionary:
	var out := {}
	for bx in boxes:
		var t: Vector2i = bx[0]
		for c in range(int(bx[1]), int(bx[2]) + 1):
			for z in TILE:
				for x in TILE:
					var gx := t.x * TILE + x
					var gz := t.y * TILE + z
					out[Vector3i(gx, c, gz)] = BrickTerrain.solid_at(gx, c * 3 + 1, gz)
	return out


func _expect(ok: bool, what: String) -> void:
	print("  %s  %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		failures += 1
