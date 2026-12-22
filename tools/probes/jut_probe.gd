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

	TerrainFit.configure(Presets.complete_bricks(Presets.fit_top_flag().merged({"jagged_caves": false}, true)))
	TerrainFit.set_enabled(true)
	var off := _cells(boxes)
	var off_changed := 0
	for k in off:
		if TerrainFit.jag_at(k.x, k.y, k.z) != 0:
			off_changed += 1
	_expect(off_changed == 0, "off is off: no cell differs from the noise (%d)" % off_changed)
	var t0 := Time.get_ticks_usec()
	TerrainFit.configure(Presets.complete_bricks(Presets.fit_top_flag().merged({"jagged_caves": true}, true)))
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
	_expect(tall > 0 or str(TerrainFit.get_configured().get("bond", "quota")) == "running", "tall bricks stick up or down too (%d of %d bricks)" % [tall, judged])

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
	TerrainFit.configure(Presets.complete_bricks(Presets.fit_top_flag().merged({"jagged_caves": true}, true)))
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
	if str(TerrainFit.get_configured().get("bond", "quota")) != "running":
		_expect(cal.has("scales"), "and its library is calibrated on this world's ground")

	_surface()

	TerrainFit.set_enabled(false)
	BrickTerrain.set_deep_tier(false)
	BrickTerrain.set_generator(0)
	print("[jagged] %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures > 0 else 0)


## THE BRICK-JAGGED SURFACE (Docs/TerrainRegions.md 15): the jagged caves'
## rule on the column's top. What each check is for:
##   * off is off: the setting off, every column's top is the noise's.
##   * some: on, tops move both ways (bricks standing whole over the noise's
##     line, bricks left out under it).
##   * whole bricks: every pattern brick the top line crosses (some of its
##     columns' tops at or over its course, some under) in the top courses of
##     columns outside the overhang band ends all ground or all air; a few
##     may keep a piece where a brick said air is under one said ground (the
##     column stays a column: 15). At most 3 %.
##   * the readers agree: surface_plate (the tiles' and the water's top) is
##     the rule's top, column by column.
##   * edits win: a cell of a brick standing over the noise's line dug away
##     stays dug.
func _surface() -> void:
	# The mine world's top course (the bond's, BrickTerrain.set_bond_top):
	# a brick across a step is whole only there.
	BrickTerrain.set_bond_top(true)
	BrickTerrain.set_generator(1)
	BrickTerrain.configure(424242)
	BrickTerrain.reset_gen_params()
	BrickTerrain.clear_terrain_edits()
	# 48 tiles on a coarse grid: hills (no overhang band) are what the
	# column rule acts on.
	var areas: Array[Vector2i] = []
	for i in 48:
		areas.append(Vector2i((i % 8) * 7 - 28, (i / 8) * 9 - 27))
	TerrainFit.configure(Presets.complete_bricks(Presets.fit_top_flag().merged({"jagged_surface": false}, true)))
	TerrainFit.set_enabled(true)
	var moved_off := 0
	for t in areas:
		for z in TILE:
			for x in TILE:
				var sa: Vector3i = TerrainFit.surface_at(t.x * TILE + x, t.y * TILE + z)
				# A rill's column is cut with the setting off too (alone, by
				# column: TerrainGen2.md 17); the rule moves no other top.
				if sa.x != sa.y and BrickTerrain.rill_at(t.x * TILE + x, t.y * TILE + z) == 0:
					moved_off += 1
	_expect(moved_off == 0, "surface off is off: every top the noise's, rills' aside (%d moved)" % moved_off)
	TerrainFit.configure(Presets.complete_bricks(Presets.fit_top_flag().merged({"jagged_surface": true}, true)))
	TerrainFit.set_enabled(true)
	var up := 0
	var down := 0
	var cols := 0
	var disagree := 0
	var tops := {}
	for t in areas:
		for z in TILE:
			for x in TILE:
				var gx := t.x * TILE + x
				var gz := t.y * TILE + z
				var sa: Vector3i = TerrainFit.surface_at(gx, gz)
				tops[Vector2i(gx, gz)] = sa
				cols += 1
				up += 1 if sa.y > sa.x else 0
				down += 1 if sa.y < sa.x else 0
				# Overhang columns' tops are the band's (cell by cell); the
				# column's own top is the rule's elsewhere.
				var sp := floori(BrickTerrain.surface_plate(gx, gz) / 3.0)
				if sa.z == 0 and sp != sa.y and BrickTerrain.solid_at(gx, sa.y * 3 + 1, gz) != 0 and BrickTerrain.solid_at(gx, sa.y * 3 + 4, gz) == 0:
					disagree += 1
	print("    surface: %d columns, %d raised, %d lowered" % [cols, up, down])
	_expect(up > 0 and down > 0, "surface on: tops move both ways")
	_expect(disagree == 0, "surface_plate is the rule's top (%d columns differ)" % disagree)
	# Every brick the top line crosses, in the top two courses of each column.
	var seen := {}
	var whole := 0
	var pieces := 0
	var crossed := 0
	var steps: Array = []
	for k: Vector2i in tops:
		var sa: Vector3i = tops[k]
		for c in [sa.y, sa.y + 1]:
			var b: Dictionary = TerrainFit.brick_at(k.x, c, k.y)
			if b.is_empty():
				continue
			var key := Vector3i(b.x, b.c, b.z)
			if seen.has(key):
				continue
			seen[key] = true
			var lo := 1 << 30
			var hi := -(1 << 30)
			var ground := 0
			var n := 0
			var all_known := true
			var glo := 1 << 30
			var ghi := -(1 << 30)
			for zz in range(int(b.z), int(b.z) + int(b.sz)):
				for xx in range(int(b.x), int(b.x) + int(b.sx)):
					var q: Vector3i = tops.get(Vector2i(xx, zz), Vector3i(1 << 30, 1 << 30, 0))
					if q.x == 1 << 30:
						all_known = false
						continue
					lo = mini(lo, q.x)
					hi = maxi(hi, q.x)
					glo = mini(glo, q.y)
					ghi = maxi(ghi, q.y)
					for cc in range(int(b.c), int(b.c) + int(b.h)):
						n += 1
						ground += 1 if BrickTerrain.solid_at(xx, cc * 3 + 1, zz) != 0 else 0
			# A brick across a step (15.8): ground, one course, some of its
			# columns' tops on it and some over it (outside the band); 8 cells at
			# most (grass on a 2x6 is a medium brick past medium_max: the body
			# splits it, so it is left out; so are loose tops, always 1x1).
			if all_known and ground == n and int(b.h) == 1 and glo == int(b.c) and ghi > int(b.c) and int(b.sx) * int(b.sz) <= 8 and steps.size() < 60:
				# Outside the overhang band, its top cells one material.
				var no_band := true
				var top_mats := {}
				var body_mats := {}
				for zz in range(int(b.z), int(b.z) + int(b.sz)):
					for xx in range(int(b.x), int(b.x) + int(b.sx)):
						var q: Vector3i = tops[Vector2i(xx, zz)]
						no_band = no_band and q.z == 0
						if q.y == int(b.c):
							top_mats[BrickTerrain.solid_at(xx, q.y * 3 + 2, zz)] = true
						else:
							body_mats[BrickTerrain.solid_at(xx, int(b.c) * 3 + 1, zz)] = true
				# Loose cells (sand, red sand, gravel -- a rill's bed, 17), on
				# top or covered in the brick's course, are 1x1 whatever the bond
				# says: they break as 1x1s.
				var loose := false
				for m in [3, 8, 10]:
					loose = loose or top_mats.has(m) or body_mats.has(m)
				if no_band and top_mats.size() == 1 and not loose:
					steps.append(b)
			# Crossed by the noise's line, every column known, none in the
			# overhang band (its tops are not a column's: surface_plate over
			# the band's top course).
			if not all_known or lo >= int(b.c) + int(b.h) - 1 or hi < int(b.c):
				continue
			var band := false
			for zz in range(int(b.z), int(b.z) + int(b.sz)):
				for xx in range(int(b.x), int(b.x) + int(b.sx)):
					var q: Vector3i = tops[Vector2i(xx, zz)]
					if q.z > 0:
						band = true
			if band:
				continue
			crossed += 1
			if ground == 0 or ground == n:
				whole += 1
			else:
				pieces += 1
	print("    surface: %d bricks the line crosses, %d whole, %d keep a piece" % [crossed, whole, pieces])
	_expect(crossed > 100 and pieces * 100 <= crossed * 3, "surface bricks end whole (%d of %d pieces)" % [pieces, crossed])
	_rills(tops)
	# A brick across a step breaks as ONE brick, this course only, whether a
	# top cell or a covered cell of it is hit (find_brick_cell's runs).
	var step_ok := 0
	var step_bad := 0
	for b: Dictionary in steps:
		var want := {}
		for zz in range(int(b.z), int(b.z) + int(b.sz)):
			for xx in range(int(b.x), int(b.x) + int(b.sx)):
				want[Vector2i(xx, zz)] = true
		var good := true
		for top_cell in [true, false]:
			var hit := Vector2i(1 << 30, 0)
			for k: Vector2i in want:
				var q: Vector3i = tops[k]
				if (q.y == int(b.c)) == top_cell:
					hit = k
					break
			var d: Dictionary = BrickTerrain.find_brick_cell(Vector3i(hit.x, int(b.c) * 3 + 1, hit.y))
			var runs: PackedInt32Array = d.get("runs", PackedInt32Array())
			var got := {}
			for i in range(0, runs.size(), 4):
				got[Vector2i(runs[i], runs[i + 1])] = true
				if runs[i + 2] != int(b.c) * 3 or runs[i + 3] != int(b.c) * 3 + 2:
					good = false
			if got.size() != want.size():
				good = false
		if good:
			step_ok += 1
		else:
			step_bad += 1
			if step_bad <= 3:
				print("    step brick %s breaks otherwise" % b)
	var whole_steps := str(TerrainFit.get_configured().get("bond", "")) != "" and bool(TerrainFit.get_configured().get("fit_top", true))
	print("    surface: %d bricks across a step, %d break whole" % [steps.size(), step_ok])
	if whole_steps:
		_expect(steps.size() > 10 and step_bad == 0, "a brick across a step breaks as one brick, top or covered cell (%d of %d)" % [step_ok, steps.size()])

	# Edits win: a raised cell dug stays dug.
	var dug := false
	for k: Vector2i in tops:
		var sa: Vector3i = tops[k]
		if sa.y > sa.x and floori(BrickTerrain.surface_plate(k.x, k.y) / 3.0) == sa.y:
			BrickTerrain.fill_box(Vector3i(k.x, sa.y * 3, k.y), Vector3i(k.x, sa.y * 3 + 2, k.y), 0, false)
			_expect(BrickTerrain.solid_at(k.x, sa.y * 3 + 1, k.y) == 0, "a raised cell dug away stays dug")
			dug = true
			break
	_expect(dug, "found a raised cell to dig")
	BrickTerrain.clear_terrain_edits()
	TerrainFit.configure(Presets.complete_bricks(Presets.fit_top_flag().merged({"jagged_surface": false}, true)))
	BrickTerrain.set_bond_top(false)


## RILLS (Docs/TerrainGen2.md 17), on by default: a rill takes every pattern
## brick it touches whole. What each check is for:
##   * some: the surface's tiles have rill columns (else nothing is judged).
##   * open: a rill column's top is at or under its bed (the noise's top less
##     its cut): no brick stands over a rill.
##   * whole: every brick with a cell over a rill column's bed (the bricks the
##     rill takes), every column known, ends all air -- or keeps a piece where
##     it lies under a brick that stands (a column stays a column, as the
##     surface rule's pieces). At most 3 % keep one.
func _rills(tops: Dictionary) -> void:
	var cols := 0
	var shut := 0
	var seen := {}
	var taken := 0
	var kept := 0
	var first_bad := ""
	for k: Vector2i in tops:
		var r := BrickTerrain.rill_at(k.x, k.y)
		if r <= 0:
			continue
		cols += 1
		var sa: Vector3i = tops[k]
		var bed := sa.x - r
		if sa.y > bed:
			shut += 1
		for c in range(bed + 1, sa.x + 2):
			var b: Dictionary = TerrainFit.brick_at(k.x, c, k.y)
			if b.is_empty():
				continue
			var key := Vector3i(b.x, b.c, b.z)
			if seen.has(key):
				continue
			seen[key] = true
			var n := 0
			var ground := 0
			var known := true
			for zz in range(int(b.z), int(b.z) + int(b.sz)):
				for xx in range(int(b.x), int(b.x) + int(b.sx)):
					if not tops.has(Vector2i(xx, zz)):
						known = false
					for cc in range(int(b.c), int(b.c) + int(b.h)):
						n += 1
						ground += 1 if BrickTerrain.solid_at(xx, cc * 3 + 1, zz) != 0 else 0
			if not known:
				continue
			taken += 1
			if ground != 0:
				kept += 1
				if first_bad == "":
					first_bad = "%s: %d of %d ground" % [b, ground, n]
	print("    rills: %d rill columns, %d bricks taken, %d keep a piece%s" % [cols, taken, kept, "" if first_bad == "" else " (first %s)" % first_bad])
	_expect(cols > 0 and taken > 0, "the surface's tiles have rills (%d columns, %d bricks)" % [cols, taken])
	_expect(shut == 0, "a rill column's top is at or under its bed (%d over it)" % shut)
	_expect(kept * 100 <= taken * 3, "a rill takes whole bricks (%d of %d keep a piece)" % [kept, taken])
	_channel_edges()


## RIVER AND STREAM EDGES (TerrainGen2.md 17.2): a river's channel and banks
## end in whole bricks like any ground (at most 3 % pieces, as the surface);
## a stream's keep the noise's tops (reported only: a brick or two wide, a
## course deep -- whole bricks dried or spilt it). Counted near the spawn's
## nearest river and stream (`river_kind`): bricks of the top two courses
## touching a water column (`river_at`), whole or pieces, over the water's
## top course or at/under it (water sits in those cells), and those across
## the water's edge (touching a dry column too).
func _channel_edges() -> void:
	var none := -2147483648
	var sea := BrickFluid.get_sea_course()
	var river := Vector2i(1 << 30, 0)
	var stream := Vector2i(1 << 30, 0)
	for r in range(0, 6000, 8):
		var n := maxi(1, int(TAU * r / 8.0))
		for i in n:
			var c := Vector2i(int(r * cos(TAU * i / n)), int(r * sin(TAU * i / n)))
			var lv := BrickTerrain.river_at(c.x, c.y)
			if lv == none or lv < sea + 4 or _rill_near(c):
				continue
			var wide := BrickTerrain.river_at(c.x + 5, c.y) != none and BrickTerrain.river_at(c.x - 5, c.y) != none
			var narrow := BrickTerrain.river_at(c.x + 8, c.y) == none and BrickTerrain.river_at(c.x - 8, c.y) == none \
					and BrickTerrain.river_at(c.x, c.y + 8) == none and BrickTerrain.river_at(c.x, c.y - 8) == none
			var kind := BrickTerrain.river_kind(c.x, c.y)
			if wide and kind == 1 and river.x == 1 << 30:
				river = c
			if narrow and kind == 2 and stream.x == 1 << 30:
				stream = c
		if river.x != 1 << 30 and stream.x != 1 << 30:
			break
	for pair in [["river", river], ["stream", stream]]:
		var at: Vector2i = pair[1]
		if at.x == 1 << 30:
			print("    edges: no %s within 6000 studs" % pair[0])
			continue
		var tops := {}
		var wet := {}
		for z in range(at.y - 24, at.y + 24):
			for x in range(at.x - 24, at.x + 24):
				tops[Vector2i(x, z)] = TerrainFit.surface_at(x, z)
				wet[Vector2i(x, z)] = BrickTerrain.river_at(x, z)
		var seen := {}
		var counts := {"over": [0, 0], "under": [0, 0], "edge": [0, 0]}   # [whole, pieces]
		for k: Vector2i in tops:
			var sa: Vector3i = tops[k]
			for c in [sa.y, sa.y + 1]:
				var b: Dictionary = TerrainFit.brick_at(k.x, c, k.y)
				if b.is_empty():
					continue
				var key := Vector3i(b.x, b.c, b.z)
				if seen.has(key):
					continue
				seen[key] = true
				var known := true
				var any_wet := false
				var any_dry := false
				var level := none
				var n := 0
				var ground := 0
				for zz in range(int(b.z), int(b.z) + int(b.sz)):
					for xx in range(int(b.x), int(b.x) + int(b.sx)):
						var q := Vector2i(xx, zz)
						if not tops.has(q):
							known = false
							continue
						if int(wet[q]) != none:
							any_wet = true
							level = maxi(level, int(wet[q]))
						else:
							any_dry = true
						for cc in range(int(b.c), int(b.c) + int(b.h)):
							n += 1
							ground += 1 if BrickTerrain.solid_at(xx, cc * 3 + 1, zz) != 0 else 0
				if not known or not any_wet or ground == 0:
					continue
				var side := "over" if int(b.c) > level else "under"
				counts[side][0 if ground == n else 1] += 1
				if any_dry:
					counts.edge[0 if ground == n else 1] += 1
		print("    edges: %s at %s -- over the water %d whole, %d pieces; at/under it %d whole, %d pieces; across the water's edge %d whole, %d pieces" % [
				pair[0], at, counts.over[0], counts.over[1], counts.under[0], counts.under[1], counts.edge[0], counts.edge[1]])
		if pair[0] == "river":
			var whole: int = counts.over[0] + counts.under[0]
			var pieces: int = counts.over[1] + counts.under[1]
			_expect(whole > 20 and pieces * 100 <= (whole + pieces) * 3,
					"a river's edges end whole (%d of %d pieces)" % [pieces, whole + pieces])


## A rill within 8 studs (its water is river_at's too): not a channel.
func _rill_near(c: Vector2i) -> bool:
	for dz in range(-8, 9, 2):
		for dx in range(-8, 9, 2):
			if BrickTerrain.rill_at(c.x + dx, c.y + dz) > 0:
				return true
	return false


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
