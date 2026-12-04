extends SceneTree

## BRICK-JAGGED CAVES (Docs/TerrainRegions.md 14.9), headless. (The file
## keeps its name from the juts, 14.3, which the jagged caves replaced.)
##
##     godot --headless --path . --script res://tools/probes/jut_probe.gd
##
## The cave carving follows the pattern bricks: a brick on a cave's edge that
## is mostly wall stands whole and sticks out into the cave; one that is
## mostly air is cut out whole, a notch. What each check is for:
##
##   * some: with the setting on, the caves under the probe's tiles have
##     bricks sticking out AND notches, tall bricks among them (else the
##     setting does nothing, or only half of it).
##   * only cave edges: a cell filled was cave air (TerrainFit.jag_at says
##     so); a cell cut was wall under its column's generated top course.
##   * whole bricks: every cell of a changed pattern brick (as the library
##     lays it, TerrainFit.brick_at, every course of a tall one) ends the
##     same -- all solid or all air. No brick is left half cut.
##   * the rule: a brick that stands was at most half air; one cut out at
##     least half (the noise's cells, the setting off).
##   * the readers agree: BrickTerrain.solid_at sees every change (it and
##     every other reader -- tile and section samples, the collapse survey,
##     the water -- ask the one generator function, biome_cell).
##   * edits win: a brick sticking out dug away stays dug.
##   * off is off: with the setting off nothing differs from the noise.
##   * run order: the fit turned on BEFORE the world is set (as every probe's
##     `--fitted` does: apply_fitted_flag, then BrickTerrain.configure) gives
##     the same cells as turned on after it. Its library used to stay the one
##     made for the world set then, calibrated on that ground (the classic
##     field: no calibration at all) -- other pattern bricks, other juts: 63
##     cells where 71 belonged, two of them in terrain_collapse_probe's cave
##     ceiling (14.7). The library now knows its world and is made again.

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

	TerrainFit.configure(Presets.complete_bricks({"jagged_caves": false}))
	TerrainFit.set_enabled(true)
	var off := _cells(boxes)
	var off_changed := 0
	for k in off:
		if TerrainFit.jag_at(k.x, k.y, k.z) != 0:
			off_changed += 1
	_expect(off_changed == 0, "off is off: no cell differs from the noise (%d)" % off_changed)
	var t0 := Time.get_ticks_usec()
	TerrainFit.configure(Presets.complete_bricks({"jagged_caves": true}))
	TerrainFit.set_enabled(true)
	var on := _cells(boxes)
	print("    read %d cells twice (%.0f ms the second, jagged on)" % [off.size(), (Time.get_ticks_usec() - t0) / 1000.0])

	var filled := 0
	var cut := 0
	var not_cave := 0
	var above := 0
	var jag_wrong := 0
	var bricks := {}   # Vector4i(x, c, z, dims) -> [brick, "out" | "in"]
	for k in off:
		var a: int = off[k]
		var b: int = on[k]
		if (a == 0) == (b == 0):
			continue
		var j := TerrainFit.jag_at(k.x, k.y, k.z)
		if a == 0:
			filled += 1
			if j != 1:
				not_cave += 1
		else:
			cut += 1
			if j != -1:
				jag_wrong += 1
			if k.y * 3 + 2 >= BrickTerrain.generated_plate(k.x, k.z):
				above += 1
		var br: Dictionary = TerrainFit.brick_at(k.x, k.y, k.z)
		var key := Vector4i(int(br.x), int(br.c), int(br.z), int(br.sx) * 4096 + int(br.sz) * 64 + int(br.h))
		bricks[key] = [br, "out" if a == 0 else "in"]
	print("    %d cells stick out, %d cut, in %d bricks" % [filled, cut, bricks.size()])
	_expect(filled > 0 and cut > 0, "the caves have bricks sticking out (%d cells) and notches (%d cells)" % [filled, cut])
	_expect(not_cave == 0, "a cell filled was cave air (%d were not)" % not_cave)
	_expect(above == 0 and jag_wrong == 0, "a cell cut was wall under the top course (%d over it, %d not named a notch)" % [above, jag_wrong])

	var half := 0
	var wrong := 0
	var tall := 0
	var judged := 0
	var first_bad := ""
	for key in bricks:
		var br: Dictionary = bricks[key][0]
		var air_off := 0
		var air_on := 0
		var n := 0
		var outside := false
		for c in range(int(br.c), int(br.c) + int(br.h)):
			for dz in int(br.sz):
				for dx in int(br.sx):
					var q := Vector3i(int(br.x) + dx, c, int(br.z) + dz)
					if not off.has(q):
						outside = true
						continue
					n += 1
					air_off += 1 if int(off[q]) == 0 else 0
					air_on += 1 if int(on[q]) == 0 else 0
		if outside:
			continue   # reaches past the boxes: not judged
		judged += 1
		if int(br.h) >= 2:
			tall += 1
		if air_on != 0 and air_on != n:
			half += 1
			if first_bad == "":
				first_bad = "%s: %d of %d air" % [br, air_on, n]
		var stands: bool = air_on == 0
		if (stands and air_off * 2 > n) or (not stands and air_off * 2 < n):
			wrong += 1
	_expect(half == 0, "every changed brick ends whole: all solid or all air (%d half; %s)" % [half, first_bad])
	_expect(wrong == 0, "a brick that stands was at most half air, one cut out at least half (%d not, of %d)" % [wrong, judged])
	_expect(tall > 0, "tall bricks stick up or down too (%d of %d bricks)" % [tall, judged])

	var agree := 0
	var disagree := 0
	for k in on:
		if (int(off[k]) == 0) != (int(on[k]) == 0):
			if (BrickTerrain.solid_at(k.x, k.y * 3 + 1, k.z) != 0) == (int(on[k]) != 0):
				agree += 1
			else:
				disagree += 1
	_expect(disagree == 0 and agree == filled + cut, "solid_at sees every change (%d of %d)" % [agree, filled + cut])

	# Edits win: a brick sticking out dug away.
	for k in on:
		if int(off[k]) == 0 and int(on[k]) != 0:
			BrickTerrain.fill_box(Vector3i(k.x, k.y * 3, k.z), Vector3i(k.x, k.y * 3 + 2, k.z), 0, false)
			_expect(BrickTerrain.solid_at(k.x, k.y * 3 + 1, k.z) == 0, "a brick sticking out dug away stays dug")
			break
	BrickTerrain.clear_terrain_edits()

	# Run order: the fit on first, under another world, then this one.
	TerrainFit.set_enabled(false)
	BrickTerrain.set_generator(0)
	BrickTerrain.configure(7)
	TerrainFit.configure(Presets.complete_bricks({"jagged_caves": true}))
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
	print("[jagged] %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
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
