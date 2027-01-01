extends SceneTree

## Water and lava on the brick grid (BrickFluid, Docs/MineWater.md 4).
##
##     godot --headless --path . --script res://tools/probes/fluid_probe.gd
##
## - spreading water's new tops pop in at their height, level, and hold it;
##   poured water's tops ease down as they give water, and keep easing when
##   meshed again mid-way (no rise, no snap, no tilted corners);
## Every test stands on a flat stone floor laid by terrain edits high above
## the generated world (course FLOOR), so the ground under it is known
## exactly. What each check is for:
## Amounts are UNITS, half tiles, six to a brick (2026-11-23).
## - a source on flat ground reaches 5 studs and stops; levels 6 (the
##   source, a brick), then half a tile less a stud, 5 to 1;
## - deeper water flows over a tile and not over a brick (R3); water no
##   deeper than a tile stops at one;
## - still water poured on flat ground keeps every tile while it spreads,
##   stops at a tile deep, and the lone tiles dry later (R5);
## - a stream cut off from its source drains and dries (4.1.6), off a step
##   too (no 2-deep puddles left to keep their edges wet);
## - a gap between two sources fills as a source (4.1.7);
## - water off a ledge falls and spreads again where it lands;
## - still water beside a source drains into it; water at a lava source
##   makes obsidian within a tick; lava beside wood sets it alight;
## - lava meeting water makes obsidian (a source) or stone (running lava),
##   only as thick as the lava was; cut-off lava cools into stone (4.6);
## - a calm world has nothing awake (a still world costs nothing);
## - past the sim ring water waits and runs on when the player is back; a far
##   tile's mesh is a fraction of the full one (stage 5);
## - the generated sea is ocean source at the sea course, and a tile of only
##   sea draws no top (the wave tiers draw it);
## - a big still spill's tick cost, as a number;
## - stage 8: a calm pond's top is one merged quad; generated lava pools in
##   caves under the lava line, drawn once primed and still; springs run; a
##   fall into a pit never fills it and, cut off, is gone; a river over a
##   pond leaves its volume as it was (R6, MineWaterNext.md); a source in a
##   brim-full pond makes it a lake that heals, a half-full one does not
##   turn (R9); lakes over the sea; cave
##   pools with no water beside cave air; a mirror rebuilds an authority's
##   water from its change log (multiplayer groundwork); a source on the open
##   sea runs out 2 studs and its water goes back to the sea once it is gone;
## - W3: a written section far away is parked (its changed cells only),
##   reads and saves the same, and is whole again when the player is back;
## - step D: far inland water (past the let-go ring, inside the drop LOD)
##   keeps its far mesh, not its sections; the mesh and the pond the same;
## - S3: a lake's open top rides a wave (rim flat, a lone source flat), the
##   surface asked for is that wave, a ray through a crest hits the lake; a
##   brick laid in it and broken heals, in the middle and at its shore (R4);
## - W4: calm tops are brick tiles: a pond off the 4-stud grid covered
##   exactly by still pieces; a lake's pieces ride the wave at their middle;
## - P: water poured down one arm of a U-bend levels in both, every unit kept;
## - R10 rain: drops soak into open flat ground, land at the foot of walls
##   and on water, pool in a basin and stay; on a source they are nothing;
## - ice: in the cold calm water's open top freezes into ice bricks (the
##   lake under it stays); broken, the water comes back, a source by a lake.

const FLOOR := 1000          ## floor course: plates 3000-3002
const W := FLOOR + 1         ## the course water stands in

var _passed := 0
var _failed := 0


func _initialize() -> void:
	preload("res://scripts/terrain/worldgen_presets.gd").apply_fitted_flag()
	_run.call_deferred()


func _ok(what: String, cond: bool, detail: String = "") -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
	print("  %s %s%s" % ["ok  " if cond else "FAIL", what, ("  (" + detail + ")") if detail != "" else ""])


func _sec(n: String) -> void:
	print("  -- %s at %d ms, %d awake" % [n, Time.get_ticks_msec(), BrickFluid.active_count()])


func _floor(x0: int, z0: int, x1: int, z1: int) -> void:
	var lo := Vector3i(x0, FLOOR * 3, z0)
	var hi := Vector3i(x1, FLOOR * 3 + 2, z1)
	BrickTerrain.fill_box(lo, hi, 4, false)
	BrickFluid.terrain_changed(lo, hi)


func _amt(x: int, b: int, z: int) -> int:
	var c: Dictionary = BrickFluid.cell_info(Vector3i(x, b, z))
	return int(c.units) if int(c.fluid) != 0 else 0


func _info(x: int, b: int, z: int) -> Dictionary:
	return BrickFluid.cell_info(Vector3i(x, b, z))


## Tick and mesh tile (-250, 0) `ticks` times, at once (no time passes):
## its tops' easing offsets (CUSTOM0.x) at the last mesh -- eased (any),
## falling (above their level), the worst rise, tilted tops.
func _ease_run(ticks: int) -> Dictionary:
	var r := { "tops": 0, "moved": 0, "falling": 0, "worst_up": 0.0, "tilted": 0 }
	for t in ticks:
		BrickFluid.tick_now(1)
		var em: Dictionary = BrickFluid.build_tile_mesh(-250, 0)
		var arr: Array = em.water
		if arr.is_empty():
			continue
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var n: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		var c: PackedFloat32Array = arr[Mesh.ARRAY_CUSTOM0]
		r.falling = 0
		# How far a vertex moved: CUSTOM0.x, z on a still brick piece (W4); a
		# lake piece (a source's top) does not ease, it rides the wave.
		var off := func(i: int) -> float:
			var y := c[i * 4 + 1]
			return c[i * 4 + 2] if y > 2.5 else (0.0 if y > 1.5 else c[i * 4])
		for q in range(0, v.size(), 4):
			if n[q].y < 0.9:
				continue
			r.tops += 1
			var o0: float = off.call(q)
			if absf(o0) > 0.001:
				r.moved += 1
			if o0 > 0.01:
				r.falling += 1
			r.worst_up = maxf(r.worst_up, -o0)
			var s0 := v[q].y + o0
			for k in range(1, 4):
				if absf(v[q + k].y + float(off.call(q + k)) - s0) > 0.001:
					r.tilted += 1
					break
	return r


## brick_fluid.cpp's lake_wave (S3), -1..1.
func _lake_wave(x: float, z: float, t: float) -> float:
	var a := (0.8 * x + 0.6 * z) * (TAU / 5.0) - t * 1.6
	var b := (-0.5 * x + 0.866 * z) * (TAU / 3.2) - t * 2.1 + 1.7
	return 0.55 * sin(a) + 0.45 * sin(b)


func _region_units(x0: int, x1: int, z0: int, z1: int, b: int) -> int:
	var n := 0
	for x in range(x0, x1 + 1):
		for z in range(z0, z1 + 1):
			n += _amt(x, b, z)
	return n


func _settle(max_ticks: int) -> int:
	for i in max_ticks:
		BrickFluid.tick_now(1)
		if BrickFluid.active_count() == 0:
			return i + 1
	return max_ticks


func _run() -> void:
	print("[fluid_probe]")
	BrickTerrain.set_generator(0)
	BrickTerrain.configure(1337)
	BrickTerrain.clear_terrain_edits()
	BrickFluid.reset(20.0, false)
	BrickFluid.set_centre(Vector3(0, 0, 0), 100000.0)

	# 0. Spreading water pops each new top in at its own height, level, and
	# holds it: it eases only when its level changes (rising from its floor,
	# a cell that took water rose and at once fell as it passed water on --
	# choppy, the user, 2026-11-24; before that the easing was keyed by the
	# grid corner two cells share and a new cell flashed up to a brick).
	_sec("0")
	# (Wide enough that it settles on it: a calm world is checked later.)
	BrickTerrain.fill_box(Vector3i(-8010, FLOOR * 3, -6), Vector3i(-7960, FLOOR * 3 + 2, 36), 4, false)
	BrickFluid.terrain_changed(Vector3i(-8010, FLOOR * 3, -6), Vector3i(-7960, FLOOR * 3 + 2, 36))
	BrickFluid.place(Vector3i(-7995, W, 15), 1, BrickFluid.SOURCE, 3)
	var e0 := _ease_run(10)
	_ok("a source's new tops pop in at their height, level", e0.tops > 50 and e0.moved == 0 and e0.tilted == 0,
			"%d tops, %d eased, %d tilted" % [e0.tops, e0.moved, e0.tilted])
	# Poured water spreading: its cells give water away, so they ease DOWN,
	# and meshed again and again within milliseconds they are still on their
	# way: each mesh eases on from where the last was DRAWN (a remesh snapped
	# a moving top to its end -- the user, 2026-11-23, "jumps").
	BrickFluid.place(Vector3i(-7975, W, 15), 1, BrickFluid.STILL, 3)
	var e1 := _ease_run(3)
	# (A cell may take a second half tile as the water moves on -- a real
	# rise, eased; never a rise from its floor.)
	_ok("poured water's tops ease down as they give water", e1.falling >= 1 and e1.worst_up < 0.071 and e1.tilted == 0,
			"%d still falling, worst rise %.3f m, %d tilted" % [e1.falling, e1.worst_up, e1.tilted])
	# Its water away again: later sections clear the terrain's edits, and a
	# source without its floor would pour onto the generated world below.
	for x in range(-8010, -7959):
		for z in range(-6, 37):
			if _amt(x, W, z) > 0:
				BrickFluid.remove(Vector3i(x, W, z), -1)
	_settle(50)

	# 1. A source on flat ground.
	_sec("1")
	_floor(-40, -40, 40, 40)
	BrickFluid.place(Vector3i(0, W, 0), 1, BrickFluid.SOURCE, 3)
	var t := _settle(400)
	_ok("source settles", BrickFluid.active_count() == 0, "%d ticks" % t)
	_ok("source cell is a brick of water", _amt(0, W, 0) == 6)
	_ok("half a tile less a stud: 5 at 1, 3 at 3, 1 at 5",
			_amt(1, W, 0) == 5 and _amt(3, W, 0) == 3 and _amt(5, W, 0) == 1,
			"%d %d %d" % [_amt(1, W, 0), _amt(3, W, 0), _amt(5, W, 0)])
	_ok("distance 6 is dry", _amt(6, W, 0) == 0 and _amt(0, W, 6) == 0)
	_ok("diagonal reach is by path", _amt(2, W, 2) == 2 and _amt(3, W, 3) == 0,
			"%d %d" % [_amt(2, W, 2), _amt(3, W, 3)])
	_ok("flowing kind and distance", int(_info(5, W, 0).kind) == BrickFluid.FLOW
			and int(_info(5, W, 0).dist) == 5)
	var m: Dictionary = BrickFluid.build_tile_mesh(0, 0)
	_ok("its tile has a water mesh", (m.water as Array).size() > 0)

	# 2. Over a tile, not over a brick.
	_sec("2")
	_floor(160, -20, 240, 20)
	BrickTerrain.fill_box(Vector3i(203, W * 3, -20), Vector3i(203, W * 3, 20), 4, false)
	BrickTerrain.fill_box(Vector3i(206, W * 3, -20), Vector3i(206, W * 3 + 2, 20), 4, false)
	BrickFluid.terrain_changed(Vector3i(203, W * 3, -20), Vector3i(206, W * 3 + 2, 20))
	BrickFluid.place(Vector3i(200, W, 0), 1, BrickFluid.SOURCE, 3)
	_settle(400)
	# (Distance 3 holds 3 units: it runs over the tile at 203, 1 deep on it.)
	_ok("deeper water flows over a tile", _amt(203, W, 0) >= 1 and _amt(204, W, 0) >= 1,
			"%d %d" % [_amt(203, W, 0), _amt(204, W, 0)])
	_ok("water does not pass a brick", _amt(207, W, 0) == 0)
	# Water no deeper than a tile meets a tile: it stops (never above what
	# feeds it). Distance 4 holds 2 units, a tile: the tile at 195 holds it.
	BrickTerrain.fill_box(Vector3i(195, W * 3, -20), Vector3i(195, W * 3, 20), 4, false)
	BrickFluid.terrain_changed(Vector3i(195, W * 3, -20), Vector3i(195, W * 3, 20))
	_settle(400)
	_ok("water a tile deep stops at a tile", _amt(196, W, 0) >= 1 and _amt(195, W, 0) == 0,
			"%d %d" % [_amt(196, W, 0), _amt(195, W, 0)])

	# 3. Still water: conserved, stops a tile deep, then dries.
	_sec("3")
	_floor(360, -40, 440, 40)
	BrickFluid.place(Vector3i(400, W, 0), 1, BrickFluid.STILL, 3)
	BrickFluid.place(Vector3i(400, W + 1, 0), 1, BrickFluid.STILL, 3)
	BrickFluid.place(Vector3i(400, W + 2, 0), 1, BrickFluid.STILL, 3)
	BrickFluid.tick_now(1)
	var poured := _region_units(360, 440, -40, 40, W) + _region_units(360, 440, -40, 40, W + 1) 			+ _region_units(360, 440, -40, 40, W + 2)
	_settle(140)
	var held := _region_units(360, 440, -40, 40, W)
	var deepest := 0
	for x in range(380, 421):
		for z in range(-20, 21):
			deepest = maxi(deepest, _amt(x, W, z))
	_ok("poured water is 9 tiles (18 units)", poured == 18, str(poured))
	_ok("spreading keeps every unit", held == 18, str(held))
	_ok("it stops spreading at a tile deep", deepest <= 2, "deepest %d" % deepest)
	BrickFluid.tick_now(500)
	_ok("lone tiles dry", _region_units(360, 440, -40, 40, W) == 0, str(_region_units(360, 440, -40, 40, W)))

	# 4. A stream cut off from its source drains and dries.
	_sec("4")
	_floor(560, -40, 640, 40)
	BrickFluid.place(Vector3i(600, W, 0), 1, BrickFluid.SOURCE, 3)
	_settle(400)
	var wet_before := _region_units(585, 615, -15, 15, W)
	BrickFluid.remove(Vector3i(600, W, 0), -1)
	BrickFluid.tick_now(80)
	var flowing := 0
	for x in range(585, 616):
		for z in range(-15, 16):
			var c := _info(x, W, z)
			if int(c.fluid) != 0 and int(c.kind) != BrickFluid.STILL:
				flowing += 1
	_ok("no running water once cut off", flowing == 0, "%d" % flowing)
	BrickFluid.tick_now(600)
	_ok("the stream bed dries", _region_units(585, 615, -15, 15, W) == 0,
			"%d of %d" % [_region_units(585, 615, -15, 15, W), wet_before])

	# 4b. Off a step: the cut-off stream leaves no 2-deep puddles to keep
	# its edges wet (decision 13.3: it drains, then dries).
	_floor(1960, -40, 2040, 40)
	BrickTerrain.fill_box(Vector3i(1990, W * 3, -6), Vector3i(1999, W * 3 + 2, 6), 4, false)
	BrickFluid.terrain_changed(Vector3i(1990, W * 3, -6), Vector3i(1999, W * 3 + 2, 6))
	BrickFluid.place(Vector3i(1994, W + 1, 0), 1, BrickFluid.SOURCE, 3)
	_settle(400)
	var step_wet := _region_units(1975, 2015, -25, 25, W) + _region_units(1975, 2015, -25, 25, W + 1)
	BrickFluid.remove(Vector3i(1994, W + 1, 0), -1)
	BrickFluid.tick_now(700)
	var step_left := _region_units(1975, 2015, -25, 25, W) + _region_units(1975, 2015, -25, 25, W + 1)
	_ok("a stream off a step dries", step_left == 0, "%d of %d" % [step_left, step_wet])

	# 4c. A 2-deep core ringed by tile-deep water on flat open ground thins
	# out and dries (4.2); before, the ring never dried beside the core.
	_floor(2160, -30, 2240, 30)
	BrickFluid.place(Vector3i(2200, W, 0), 1, BrickFluid.STILL, 2)
	for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		BrickFluid.place(Vector3i(2200 + d.x, W, d.y), 1, BrickFluid.STILL, 1)
	BrickFluid.tick_now(700)
	_ok("a 2-deep core on flat ground dries", _region_units(2180, 2220, -20, 20, W) == 0,
			str(_region_units(2180, 2220, -20, 20, W)))
	# ... and a pond in a pit keeps every tile.
	# A 2 x 2 pit a brick deep: 9 tiles in 4 cells stand 2 and 3 deep.
	BrickTerrain.fill_box(Vector3i(2171, W * 3, 16), Vector3i(2174, W * 3 + 2, 19), 4, false)
	BrickTerrain.fill_box(Vector3i(2172, W * 3, 17), Vector3i(2173, W * 3 + 2, 18), 0, false)
	BrickFluid.terrain_changed(Vector3i(2171, W * 3, 16), Vector3i(2174, W * 3 + 2, 19))
	BrickFluid.place(Vector3i(2172, W, 17), 1, BrickFluid.STILL, 3)
	BrickFluid.place(Vector3i(2172, W, 18), 1, BrickFluid.STILL, 3)
	BrickFluid.place(Vector3i(2173, W, 18), 1, BrickFluid.STILL, 3)
	BrickFluid.tick_now(700)
	_ok("a pond in a pit keeps its tiles", _region_units(2172, 2173, 17, 18, W) == 18,
			str(_region_units(2172, 2173, 17, 18, W)))

	# 4d. A calm pond's top is brick tiles (W4; was one merged quad, stage
	# 8): an 8 x 8 pond two plates deep in walls is covered exactly by still
	# 1 x 1 pieces (the user, 2026-11-25: all water 1 x 1).
	_floor(2760, -10, 2800, 30)
	for wall in [[2770, 0, 2779, 0], [2770, 9, 2779, 9], [2770, 0, 2770, 9], [2779, 0, 2779, 9]]:
		BrickTerrain.fill_box(Vector3i(wall[0], W * 3, wall[1]), Vector3i(wall[2], W * 3 + 2, wall[3]), 4, false)
	BrickFluid.terrain_changed(Vector3i(2770, W * 3, 0), Vector3i(2779, W * 3 + 2, 9))
	for x in range(2771, 2779):
		for z in range(1, 9):
			BrickFluid.place(Vector3i(x, W, z), 1, BrickFluid.STILL, 2)
	_settle(50)
	var pm: Dictionary = BrickFluid.build_tile_mesh(floori(2771 / 32.0), 0)
	var nrm: PackedVector3Array = pm.water[Mesh.ARRAY_NORMAL]
	var pv: PackedVector3Array = pm.water[Mesh.ARRAY_VERTEX]
	var pcus: PackedFloat32Array = pm.water[Mesh.ARRAY_CUSTOM0]
	var tiles := 0
	var not_piece := 0
	var area := 0.0
	var biggest := 0.0
	for q in range(0, pv.size(), 4):
		if nrm[q].y < 0.99:
			continue
		if pcus[q * 4 + 1] < 2.5:
			not_piece += 1
			continue
		tiles += 1
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		for k in 4:
			lo = lo.min(Vector2(pv[q + k].x, pv[q + k].z))
			hi = hi.max(Vector2(pv[q + k].x, pv[q + k].z))
		var a := (hi.x - lo.x) * (hi.y - lo.y) / (0.35 * 0.35)
		area += a
		biggest = maxf(biggest, a)
	_ok("a calm pond's top is brick tiles", not_piece == 0 and absf(area - 64.0) < 0.01 and tiles == 64
			and biggest < 1.01, "%d tiles over %.1f studs (want 64), biggest %.0f, %d tops not pieces" % [
			tiles, area, biggest, not_piece])

	# 4e. A fall into a pit never fills it (R6, Docs/MineWaterNext.md: water
	# running from a source adds water nowhere; the pit rule 4.5 went
	# 2026-11-24): its floor is covered as a stream, no still water, nothing
	# over the rim; cut off, it is gone.
	_floor(2900, -20, 2960, 20)
	for wall in [[2920, -5, 2930, -5], [2920, 5, 2930, 5], [2920, -5, 2920, 5], [2930, -5, 2930, 5]]:
		BrickTerrain.fill_box(Vector3i(wall[0], W * 3, wall[1]), Vector3i(wall[2], (W + 2) * 3 + 2, wall[3]), 4, false)
	# A pillar over the pit's middle with a source on it.
	BrickTerrain.fill_box(Vector3i(2925, (W + 4) * 3, 0), Vector3i(2925, (W + 4) * 3 + 2, 0), 4, false)
	BrickFluid.terrain_changed(Vector3i(2920, W * 3, -5), Vector3i(2930, (W + 4) * 3 + 2, 5))
	BrickFluid.place(Vector3i(2925, W + 5, 0), 1, BrickFluid.SOURCE, 3)
	BrickFluid.tick_now(900)
	var pit_full := 0
	for b in range(W, W + 3):
		for x in range(2921, 2930):
			for z in range(-4, 5):
				var pc: Dictionary = _info(x, b, z)
				if int(pc.fluid) == 1 and int(pc.kind) == BrickFluid.STILL and int(pc.units) == 6:
					pit_full += 1
	# (Over the floor only the fall itself: still water at no course.)
	var pit_still := 0
	for b in range(W, W + 3):
		for x in range(2921, 2930):
			for z in range(-4, 5):
				var sc: Dictionary = _info(x, b, z)
				if int(sc.fluid) == 1 and int(sc.kind) == BrickFluid.STILL:
					pit_still += 1
	var outside := _region_units(2900, 2918, -20, 20, W)
	_ok("a fall into a pit never fills it", pit_full == 0 and pit_still == 0 and _region_units(2921, 2929, -4, 4, W) > 0
			and outside == 0, "%d full, %d still, %d outside" % [pit_full, pit_still, outside])
	BrickFluid.remove(Vector3i(2925, W + 5, 0), -1)
	_settle(200)
	_ok("cut off, the fall's water is gone", _region_units(2921, 2929, -4, 4, W) == 0,
			"%d units left" % _region_units(2921, 2929, -4, 4, W))
	# 4f. A river over a pond leaves the pond's volume as it was (R6): a
	# walled 3 x 3 pond a tile deep, a source set in it runs over the rest;
	# the source gone, the pond is back -- no more water, no less.
	_floor(3000, -10, 3020, 10)
	for wall in [[3008, -2, 3012, -2], [3008, 2, 3012, 2], [3008, -2, 3008, 2], [3012, -2, 3012, 2]]:
		BrickTerrain.fill_box(Vector3i(wall[0], W * 3, wall[1]), Vector3i(wall[2], W * 3 + 2, wall[3]), 4, false)
	BrickFluid.terrain_changed(Vector3i(3008, W * 3, -2), Vector3i(3012, W * 3 + 2, 2))
	for x in range(3009, 3012):
		for z in range(-1, 2):
			BrickFluid.place(Vector3i(x, W, z), 1, BrickFluid.STILL, 1)
	_settle(50)
	var pond0 := _region_units(3009, 3011, -1, 1, W)
	BrickFluid.place(Vector3i(3009, W, -1), 1, BrickFluid.SOURCE, 3)
	BrickFluid.tick_now(20)
	var ran := _info(3010, W, -1)
	BrickFluid.remove(Vector3i(3009, W, -1), -1)
	_settle(200)
	# (The source's own cell had 2 units of the pond; the source took them.)
	_ok("a river over a pond leaves its volume as it was", int(ran.kind) == BrickFluid.FLOW
			and _region_units(3009, 3011, -1, 1, W) == pond0 - 2,
			"pond %d, ran over %s, after %d (want %d)" % [pond0, int(ran.kind) == BrickFluid.FLOW, _region_units(3009, 3011, -1, 1, W), pond0 - 2])
	# 4g. A source in a brim-full pond makes it a lake (R9, decision B: the
	# whole connected full body turns); a hole dug in it heals. A half-full
	# pond does not turn: it drains into the source (4.2.4).
	_floor(3100, -12, 3140, 12)
	for wall in [[3104, -3, 3110, -3], [3104, 3, 3110, 3], [3104, -3, 3104, 3], [3110, -3, 3110, 3],
			[3124, -2, 3128, -2], [3124, 2, 3128, 2], [3124, -2, 3124, 2], [3128, -2, 3128, 2]]:
		BrickTerrain.fill_box(Vector3i(wall[0], W * 3, wall[1]), Vector3i(wall[2], W * 3 + 2, wall[3]), 4, false)
	BrickFluid.terrain_changed(Vector3i(3104, W * 3, -3), Vector3i(3128, W * 3 + 2, 3))
	for x in range(3105, 3110):
		for z in range(-2, 3):
			BrickFluid.place(Vector3i(x, W, z), 1, BrickFluid.STILL, 3)
	for x in range(3125, 3128):
		for z in range(-1, 2):
			BrickFluid.place(Vector3i(x, W, z), 1, BrickFluid.STILL, 1)
	_settle(50)
	BrickFluid.place(Vector3i(3105, W, -2), 1, BrickFluid.SOURCE, 3)
	BrickFluid.place(Vector3i(3125, W, -1), 1, BrickFluid.SOURCE, 3)
	BrickFluid.tick_now(30)
	var lake_src := 0
	for x in range(3105, 3110):
		for z in range(-2, 3):
			if int(_info(x, W, z).kind) == BrickFluid.SOURCE:
				lake_src += 1
	_ok("a source in a brim-full pond makes it a lake", lake_src == 25, "%d of 25 cells source" % lake_src)
	BrickFluid.remove(Vector3i(3107, W, 0), -1)
	BrickFluid.tick_now(5)
	_ok("a hole dug in the lake heals", int(_info(3107, W, 0).kind) == BrickFluid.SOURCE)
	var turned := 0
	for x in range(3125, 3128):
		for z in range(-1, 2):
			var hc: Dictionary = _info(x, W, z)
			if int(hc.kind) == BrickFluid.SOURCE and not (x == 3125 and z == -1):
				turned += 1
	_ok("a half-full pond does not turn", turned == 0, "%d turned" % turned)
	BrickFluid.remove(Vector3i(3105, W, -2), -1)
	BrickFluid.remove(Vector3i(3125, W, -1), -1)

	# 4f. Still water touching a source drains into it (the user, 2026-11-19:
	# finite water meeting the sea joins the sea).
	_floor(3260, -10, 3300, 10)
	BrickFluid.place(Vector3i(3280, W, 0), 1, BrickFluid.SOURCE, 3)
	BrickFluid.tick_now(2)
	BrickFluid.place(Vector3i(3281, W, 0), 1, BrickFluid.STILL, 3)
	BrickFluid.tick_now(1)
	var beside := 0
	for x in range(3281, 3300):
		for z in range(-9, 10):
			var c: Dictionary = _info(x, W, z)
			if int(c.fluid) == 1 and int(c.kind) == BrickFluid.STILL:
				beside += int(c.units)
	_ok("still water beside a source drains into it", beside == 0, "%d still tiles left" % beside)

	# 4g. Minecraft's meeting, at once: water reaching a lava SOURCE makes it
	# obsidian within a tick (not on lava's slow tick); lava beside wood sets
	# it alight.
	_floor(3360, -10, 3400, 10)
	BrickTerrain.fill_box(Vector3i(3384, W * 3, 0), Vector3i(3384, W * 3 + 2, 0),
			BrickTerrain.material_names().find("wood"), false)
	BrickFluid.terrain_changed(Vector3i(3384, W * 3, 0), Vector3i(3384, W * 3 + 2, 0))
	BrickFluid.place(Vector3i(3383, W, 0), 2, BrickFluid.SOURCE, 3)
	BrickFluid.tick_now(1)
	BrickFluid.take()
	BrickFluid.tick_now(5)
	var lit: PackedInt32Array = BrickFluid.take().get("fire", PackedInt32Array())
	_ok("lava beside wood sets it alight", lit.size() >= 3 and lit[0] == 3384, str(lit))
	# Water poured onto the lava source from above.
	BrickFluid.place(Vector3i(3383, W + 1, 0), 1, BrickFluid.SOURCE, 3)
	BrickFluid.tick_now(2)
	var rk: PackedInt32Array = BrickFluid.take().terrain
	var obs := false
	for i in range(0, rk.size(), 5):
		if rk[i] == 3383 and rk[i + 4] == BrickTerrain.material_names().find("obsidian"):
			obs = true
	_ok("water at a lava source makes obsidian at once", obs, str(rk))

	# 5. A gap between two sources fills as a source.
	_sec("5")
	_floor(760, -20, 840, 20)
	BrickFluid.place(Vector3i(800, W, 0), 1, BrickFluid.SOURCE, 3)
	BrickFluid.place(Vector3i(802, W, 0), 1, BrickFluid.SOURCE, 3)
	_settle(400)
	_ok("two sources make a third", int(_info(801, W, 0).kind) == BrickFluid.SOURCE)

	# 6. Off a ledge: falls, spreads again where it lands.
	_sec("6")
	_floor(960, -30, 1040, 30)
	BrickTerrain.fill_box(Vector3i(1000, W * 3, 0), Vector3i(1000, (W + 3) * 3 + 2, 0), 4, false)
	BrickFluid.terrain_changed(Vector3i(1000, W * 3, 0), Vector3i(1000, (W + 3) * 3 + 2, 0))
	BrickFluid.place(Vector3i(1000, W + 4, 0), 1, BrickFluid.SOURCE, 3)
	_settle(400)
	_ok("water falls off the pillar", int(_info(1001, W + 2, 0).kind) == BrickFluid.FALL
			or int(_info(1000, W + 2, 1).kind) == BrickFluid.FALL)
	_ok("and spreads where it lands", _amt(1006, W, 0) > 0 and _amt(1000, W, 6) > 0)

	# 7. Lava meets water.
	_sec("7")
	_floor(1160, -20, 1240, 20)
	# Lava alone first.
	BrickFluid.place(Vector3i(1200, W, 0), 2, BrickFluid.SOURCE, 3)
	BrickFluid.tick_now(120)
	_ok("lava's reach is 6", int(_info(1194, W, 0).fluid) == 2 and int(_info(1193, W, 0).fluid) == 0,
			"%d %d" % [int(_info(1194, W, 0).fluid), int(_info(1193, W, 0).fluid)])
	BrickFluid.take()
	# Water reaches 5: one source into running lava beside the lava source
	# (obsidian, and stone beyond), one that runs to the lava's thin end.
	BrickFluid.place(Vector3i(1199, W, 0), 1, BrickFluid.SOURCE, 3)
	BrickFluid.place(Vector3i(1210, W, 0), 1, BrickFluid.SOURCE, 3)
	BrickFluid.tick_now(120)
	var res: Dictionary = BrickFluid.take()
	var terr: PackedInt32Array = res.terrain
	# (x, z, first plate, last plate, material) a cell.
	var mat_names := BrickTerrain.material_names()
	var obsidian := mat_names.find("obsidian")
	var stone := mat_names.find("stone")
	var mats := {}
	var thin := 0
	for i in range(0, terr.size(), 5):
		mats[terr[i + 4]] = true
		if terr[i + 2] == terr[i + 3]:
			thin += 1
	_ok("lava and water make rock", terr.size() > 0, "%d cells" % (terr.size() / 5))
	_ok("running lava makes stone, a source obsidian", mats.has(stone) and mats.has(obsidian),
			str(mats.keys()))
	_ok("rock is as thick as the lava was (a tile of lava, a tile of rock)", thin > 0,
			"%d one-plate cells" % thin)

	# 7b. Lava cut off from its source comes to rest and cools into stone.
	_floor(2560, -20, 2640, 20)
	BrickFluid.place(Vector3i(2600, W, 0), 2, BrickFluid.SOURCE, 3)
	BrickFluid.tick_now(120)
	BrickFluid.take()
	BrickFluid.remove(Vector3i(2600, W, 0), -1)
	BrickFluid.tick_now(900)
	var cooled := 0
	var t7: PackedInt32Array = BrickFluid.take().terrain
	for i in range(0, t7.size(), 5):
		if t7[i + 4] == stone:
			cooled += 1
	var lava_left := 0
	for x in range(2590, 2611):
		for z in range(-10, 11):
			if int(_info(x, W, z).fluid) == 2:
				lava_left += 1
	_ok("cut-off lava cools into stone", cooled > 0 and lava_left == 0,
			"%d cells cooled, %d lava left" % [cooled, lava_left])

	# 8. Calm costs nothing.
	_sec("8")
	_settle(2000)
	_ok("a calm world has nothing awake", BrickFluid.active_count() == 0,
			str(BrickFluid.active_count()))

	# 8b. The sim ring (stage 5, MineWater.md 6, 8): water out of reach
	# waits, frozen, and runs on when the player comes back; a tile out there
	# shows a far mesh, a quad per 4 x 4 studs.
	_floor(2360, -30, 2440, 30)
	BrickFluid.set_centre(Vector3(0, 0, 0), 100.0)      # 2400 studs = 840 m away
	BrickFluid.place(Vector3i(2400, W, 0), 1, BrickFluid.SOURCE, 3)
	BrickFluid.tick_now(60)
	var frozen := int(BrickFluid.stats().frozen)
	_ok("water past the sim ring waits", _amt(2403, W, 0) == 0 and frozen > 0,
			"%d frozen, %d at 3 studs" % [frozen, _amt(2403, W, 0)])
	BrickFluid.set_centre(Vector3(2400 * 0.35, 0, 0), 100.0)
	_settle(400)
	_ok("and runs on when the player comes back", _amt(2404, W, 0) == 2 and BrickFluid.active_count() == 0,
			"%d" % _amt(2404, W, 0))
	BrickFluid.take()
	var ftx := floori(2400 / 32.0)
	BrickFluid.request_far_mesh(ftx, 0)
	BrickFluid.request_mesh(ftx + 1, 0)
	BrickFluid.tick_now(1)
	var outs: Array = BrickFluid.take().meshes
	var far_v := -1
	var near_v := -1
	for mo in outs:
		var arr: Array = mo.water
		var nv := 0 if arr.is_empty() else (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		if bool(mo.far) and mo.tile == Vector2i(ftx, 0):
			far_v = nv
		elif not bool(mo.far) and mo.tile == Vector2i(ftx + 1, 0):
			near_v = nv
	var full: Dictionary = BrickFluid.build_tile_mesh(ftx, 0)
	var full_v := (full.water[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	_ok("a far mesh is a fraction of the full one", far_v > 0 and far_v * 4 < full_v,
			"far %d, full %d vertices (neighbour tile %d)" % [far_v, full_v, near_v])
	BrickFluid.set_centre(Vector3(0, 0, 0), 100000.0)

	# 9. Cost: a big spill.
	_sec("9")
	_floor(1500, -60, 1620, 60)
	for x in range(1540, 1580):
		for z in range(-20, 20):
			BrickFluid.place(Vector3i(x, W + 3, z), 1, BrickFluid.STILL, 3)
	BrickFluid.tick_now(1)
	var worst := 0.0
	var evals := 0
	for i in 40:
		BrickFluid.tick_now(1)
		var s: Dictionary = BrickFluid.stats()
		if float(s.tick_ms) > worst:
			worst = float(s.tick_ms)
			evals = int(s.evals)
	print("  [cost] spill of 1600 cells: worst tick %.2f ms, %d cells (%.0f ns a cell)" % [
			worst, evals, worst * 1.0e6 / maxf(evals, 1)])

	# 10. The generated sea.
	_sec("10")
	BrickTerrain.clear_terrain_edits()
	BrickTerrain.set_generator(1)
	BrickTerrain.reset_gen_params()
	var sea := BrickFluid.reset(20.0, true)
	BrickFluid.set_centre(Vector3.ZERO, 100000.0)
	var names := BrickTerrain.biome_names()
	var found := Vector2i(1 << 30, 0)
	for r in range(0, 12000, 128):   # the oceans start some 6000 studs out
		for a in 16:
			var c := Vector2i(int(cos(a * TAU / 16) * r), int(sin(a * TAU / 16) * r))
			if names[BrickTerrain.biome_at(c.x, c.y)] == "Dry Ocean" \
					and BrickTerrain.surface_plate(c.x, c.y) < BrickFluid.get_sea_course() * 3 - 9:
				found = c
				break
		if found.x != 1 << 30:
			break
	_ok("found the sea", found.x != 1 << 30)
	if found.x != 1 << 30:
		var top := BrickFluid.get_sea_course() - 1
		var c := _info(found.x, top, found.y)
		_ok("sea is ocean source at the sea course", int(c.fluid) == 1
				and int(c.kind) == BrickFluid.SOURCE and bool(c.ocean), str(c))
		_ok("sea level is on a course", absf(sea - BrickFluid.get_sea_course() * 0.42) < 0.001)
		var tx := floori(found.x / 32.0)
		var tz := floori(found.y / 32.0)
		BrickFluid.request_mesh(tx, tz)
		BrickFluid.tick_now(1)
		var sm: Dictionary = BrickFluid.build_tile_mesh(tx, tz)
		_ok("a tile of open sea draws no top", (sm.water as Array).is_empty())
		_ok("surface_at in the sea", absf(BrickFluid.surface_at(
				Vector3(found.x * 0.35, sea - 1.0, found.y * 0.35)) - sea) < 0.01)
		# 11.9: still water laid on the open sea joins it.
		BrickFluid.place(Vector3i(found.x + 3, top + 1, found.y), 1, BrickFluid.STILL, 3)
		BrickFluid.tick_now(6)
		# (It goes in the tick that places it: nothing to see before.)
		_ok("still water on the open sea joins it", _amt(found.x + 3, top + 1, found.y) == 0
				and _region_units(found.x - 6, found.x + 12, found.y - 9, found.y + 9, top + 1) == 0
				and int(_info(found.x + 3, top, found.y).kind) == BrickFluid.SOURCE,
				"%d left" % _region_units(found.x - 6, found.x + 12, found.y - 9, found.y + 9, top + 1))
		# A source brick on the open sea runs out only SEA_REACH (2) studs:
		# the sea takes the rest in (the user, 2026-11-23: it spread 14).
		var sx := found.x + 3
		BrickFluid.place(Vector3i(sx, top + 1, found.y), 1, BrickFluid.SOURCE, 3)
		BrickFluid.tick_now(40)
		var reach := 0
		for d in range(1, 16):
			if _amt(sx + d, top + 1, found.y) > 0:
				reach = d
		_ok("a source on the sea runs out 2 studs", reach == 2, "%d studs" % reach)
		BrickFluid.remove(Vector3i(sx, top + 1, found.y), -1)
		BrickFluid.tick_now(40)
		_ok("and the sea takes it back", _region_units(sx - 4, sx + 4, found.y - 4, found.y + 4, top + 1) == 0,
				"%d left" % _region_units(sx - 4, sx + 4, found.y - 4, found.y + 4, top + 1))
		# 11.9: a brick set in the open sea gets a band of real sea round it,
		# six studs; the wave tiers' mask hides those studs and no others.
		BrickFluid.set_real_sea(true)
		BrickFluid.set_centre(Vector3(found.x * 0.35, sea, found.y * 0.35), 100000.0)
		var plo := Vector3i(found.x, 0, found.y)
		var phi := Vector3i(found.x, top * 3 + 8, found.y)
		BrickTerrain.fill_box(plo, phi, 4, false)
		BrickFluid.terrain_changed(plo, phi)
		BrickFluid.tick_now(4)
		var bm: Dictionary = BrickFluid.build_tile_mesh(floori(found.x / 32.0), floori(found.y / 32.0))
		var mk := BrickFluid.sea_mask(found.x - 10, found.y - 10, 21)
		var near_hidden := mk[(10 * 21 + 10 + 3) * 2] == 255 and mk[(10 * 21 + 10 + 6) * 2] == 255
		var far_shown := mk[(10 * 21 + 10 + 8) * 2] == 0
		_ok("a brick in the sea gets a band of real sea", (bm.water as Array).size() > 0 and near_hidden and far_shown,
				"near hidden %s, 8 studs out shown %s" % [near_hidden, far_shown])
		BrickFluid.set_real_sea(false)
		BrickFluid.tick_now(1)
	# 11. Generated lava pools and springs (stage 8): lava in cave air under
	# the lava line, drawn once its tile is primed; springs out of cliff faces
	# run once primed.
	var gp: Dictionary = BrickTerrain.get_gen_params()
	gp["lava_pools"] = true
	gp["lava_m"] = 6.0
	gp["springs"] = false            # on below, for the springs' own check
	BrickTerrain.set_gen_params(gp)
	BrickFluid.reset(20.0, false)
	BrickFluid.set_centre(Vector3.ZERO, 100000.0)
	var lava_b := floori((20.0 + 6.0) / 0.42)
	var lava_at := Vector2i(1 << 30, 0)
	for r in range(0, 3000, 8):
		for ang in 8:
			var lc := Vector2i(int(cos(ang * TAU / 8) * r), int(sin(ang * TAU / 8) * r))
			if int(_info(lc.x, lava_b - 1, lc.y).fluid) == 2:
				lava_at = lc
				break
		if lava_at.x != 1 << 30:
			break
	_ok("cave air under the lava line is lava", lava_at.x != 1 << 30, str(lava_at))
	if lava_at.x != 1 << 30:
		var ltx := floori(lava_at.x / 32.0)
		var ltz := floori(lava_at.y / 32.0)
		BrickFluid.prime_tile(ltx, ltz)
		BrickFluid.tick_now(1)
		var lm: Array = []
		for mo in BrickFluid.take().meshes:
			if mo.tile == Vector2i(ltx, ltz):
				lm = mo.lava
		_ok("a primed tile draws its lava pool", not lm.is_empty())
		_ok("generated lava stays put (nothing awake)", BrickFluid.active_count() == 0,
				str(BrickFluid.active_count()))
		# A hole dug in solid rock under the lava line is a hole, not lava:
		# only air the world was generated with fills.
		var dug := Vector3i(1 << 30, 0, 0)
		for k in range(1, 400):
			var dx := lava_at.x + (k % 20) - 10
			var dz := lava_at.y + (k / 20) - 10
			var allsolid := true
			for o in [Vector3i(0, 0, 0), Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1), Vector3i(0, 1, 0), Vector3i(0, -1, 0)]:
				if int(_info(dx + o.x, lava_b - 3 + o.y, dz + o.z).capacity) != 0:
					allsolid = false
					break
			if allsolid:
				dug = Vector3i(dx, lava_b - 3, dz)
				break
		if dug.x != 1 << 30:
			var r: Dictionary = BrickTerrain.fill_box(Vector3i(dug.x, dug.y * 3, dug.z), Vector3i(dug.x, dug.y * 3 + 2, dug.z), 0, false)
			BrickFluid.terrain_changed(r.box_lo, r.box_hi)
			BrickFluid.tick_now(10)
			_ok("a hole dug under the lava line stays dry", int(_info(dug.x, dug.y, dug.z).fluid) == 0,
					str(_info(dug.x, dug.y, dug.z)))
	gp["springs"] = true
	gp["spring_chance"] = 0.05
	BrickTerrain.set_gen_params(gp)
	BrickFluid.reset(20.0, false)
	BrickFluid.set_centre(Vector3.ZERO, 100000.0)
	for tz in range(-3, 4):
		for tx in range(-3, 4):
			BrickFluid.prime_tile(tx, tz)
	BrickFluid.tick_now(80)
	var spring_tiles := 0
	for dt in BrickFluid.drawn_tiles():
		var mm: Dictionary = BrickFluid.build_tile_mesh(dt.x, dt.y)
		if not (mm.water as Array).is_empty():
			spring_tiles += 1
	_ok("primed springs run (water in tiles away from the sea)", spring_tiles > 0,
			"%d tiles with water" % spring_tiles)

	# 12. Lakes over the sea and cave pools (stage 8).
	gp = BrickTerrain.get_gen_params()
	gp["springs"] = false
	gp["lava_pools"] = false
	gp["lakes"] = true
	gp["lake_chance"] = 1.0
	gp["cave_pools"] = true
	gp["cave_pool_chance"] = 0.5
	BrickTerrain.set_gen_params(gp)
	BrickFluid.reset(20.0, false)
	BrickFluid.set_centre(Vector3.ZERO, 100000.0)
	var lake := Vector3i(1 << 30, 0, 0)
	for rz in range(-4, 5):
		for rx in range(-4, 5):
			for k in 64:
				var lx := rx * 384 + 64 + (k * 37) % 256
				var lz := rz * 384 + 64 + (k * 53) % 256
				var lt := BrickFluid.lake_top(lx, lz)
				if lt != -2147483648 and int(_info(lx, lt, lz).fluid) == 1:
					lake = Vector3i(lx, lt, lz)
					break
			if lake.x != 1 << 30:
				break
		if lake.x != 1 << 30:
			break
	_ok("a lake over the sea is water to its level", lake.x != 1 << 30, str(lake))
	if lake.x != 1 << 30:
		_ok("and none above it", int(_info(lake.x, lake.y + 1, lake.z).fluid) == 0)
	# Cave pools: the dips of cave floors, each filled to its own lip; never
	# beside cave air at their course. Worked out by the water's thread when a
	# tile is primed (the main thread only reads what it knows).
	gp["cave_pool_chance"] = 1.0
	BrickTerrain.set_gen_params(gp)
	# A few 2x2-tile squares, until one has a pool: whether a given square's
	# caves have a closed dip is the generator's luck (TerrainGen2.md 2: the
	# new caves left none in the first one).
	var pools := 0
	var walls := 0
	for o0 in [Vector2i(0, 0), Vector2i(4, 1), Vector2i(-5, 3), Vector2i(2, -6), Vector2i(-3, -4), Vector2i(7, 7)]:
		BrickFluid.reset(20.0, false)
		BrickFluid.set_centre(Vector3.ZERO, 100000.0)
		for tz in range(o0.y, o0.y + 2):
			for tx in range(o0.x, o0.x + 2):
				BrickFluid.prime_tile(tx, tz, 0, 150)
		BrickFluid.tick_now(1)
		for px in range(o0.x * 32, o0.x * 32 + 64):
			for pz in range(o0.y * 32, o0.y * 32 + 64):
				var top := floori(BrickTerrain.surface_plate(px, pz) / 3.0)
				for b in range(0, top):
					var pc: Dictionary = _info(px, b, pz)
					if int(pc.fluid) != 1 or int(pc.solid) != 0:
						continue
					pools += 1
					for o in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
						var nc: Dictionary = _info(px + o.x, b, pz + o.y)
						if int(nc.fluid) == 0 and int(nc.capacity) > 0:
							walls += 1
		if pools > 0:
			break
	_ok("cave pools are generated", pools > 0, "%d pool cells found" % pools)
	_ok("no pool water beside cave air (closed pockets only)", walls == 0, "%d sides open" % walls)

	# Flooded caves (TerrainGen2.md 12): a flooded region's cave air under its
	# water table is water, whatever its size; a barrier of rock keeps it from
	# dry air beside and under it, so none of it moves once it is loaded.
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_gen_params({"cave_pools": true})   # as the presets have it
	var fi := Array(BrickTerrain.cave_biome_names()).find("Flooded Caves")
	var fl_wet := 0
	var fl_open := 0
	var fl_moved := -1
	var fl_at := Vector3i(1 << 30, 0, 0)
	var tried := 0
	for ring in range(0, 40):
		if fl_wet > 0 or tried >= 6:
			break
		for gz in range(-ring, ring + 1):
			if fl_wet > 0 or tried >= 6:
				break
			for gx in range(-ring, ring + 1):
				if maxi(absi(gx), absi(gz)) != ring or fl_wet > 0 or tried >= 6:
					continue
				var x0 := gx * 40
				var z0 := gz * 40
				var top := floori(BrickTerrain.surface_plate(x0 + 20, z0 + 20) / 3.0)
				var ry := -2147483648
				for r in range(floori(top / 12.0), floori(top / 12.0) - 8, -1):
					if BrickTerrain.cave_biome_at(x0 + 20, r * 12 + 6, z0 + 20) == fi:
						ry = r
						break
				if ry == -2147483648:
					continue
				tried += 1
				var y0 := ry * 12
				BrickFluid.reset(20.0, false)
				BrickFluid.set_centre(Vector3.ZERO, 100000.0)
				for tz in range(floori((z0 - 1) / 32.0), floori((z0 + 40) / 32.0) + 1):
					for tx in range(floori((x0 - 1) / 32.0), floori((x0 + 40) / 32.0) + 1):
						BrickFluid.prime_tile(tx, tz, y0 - 14, y0 + 14)
				BrickFluid.tick_now(1)
				var units0 := 0
				for px in range(x0, x0 + 40):
					for pz in range(z0, z0 + 40):
						for b in range(y0, y0 + 12):
							var fc: Dictionary = _info(px, b, pz)
							if int(fc.fluid) != 1 or int(fc.solid) != 0:
								continue
							fl_wet += 1
							units0 += int(fc.units)
							for o in [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1), Vector3i(0, -1, 0)]:
								var nc: Dictionary = _info(px + o.x, b + o.y, pz + o.z)
								if int(nc.fluid) == 0 and int(nc.capacity) > 0:
									fl_open += 1
				if fl_wet > 0:
					fl_at = Vector3i(x0, y0, z0)
					BrickFluid.tick_now(30)
					var units1 := 0
					for px in range(x0, x0 + 40):
						for pz in range(z0, z0 + 40):
							for b in range(y0, y0 + 12):
								units1 += _amt(px, b, pz)
					fl_moved = absi(units1 - units0)
	_ok("flooded caves hold water", fl_wet > 0, "%d cells in the region at %s (%d regions tried)" % [fl_wet, fl_at, tried])
	_ok("no flood water beside or over dry air", fl_open == 0, "%d sides open" % fl_open)
	_ok("flood water holds still", fl_moved == 0, "%d units moved in 30 ticks" % fl_moved)

	# 13. Multiplayer groundwork (11.5): an authority's changes, read from its
	# change log, rebuild the same water on a mirror that runs no rules.
	BrickTerrain.set_generator(0)
	BrickTerrain.reset_gen_params()
	BrickTerrain.clear_terrain_edits()
	BrickFluid.reset(20.0, false)
	BrickFluid.set_centre(Vector3.ZERO, 100000.0)
	_floor(3060, -20, 3140, 20)
	BrickFluid.set_change_log(true)
	BrickFluid.tick_now(1)
	var v0: int = BrickFluid.get_changes_since(0).version
	BrickFluid.place(Vector3i(3100, W, 0), 1, BrickFluid.SOURCE, 3)
	BrickFluid.place(Vector3i(3110, W, 5), 1, BrickFluid.STILL, 3)
	BrickFluid.tick_now(60)
	var ch: Dictionary = BrickFluid.get_changes_since(v0)
	var host_cells := {}
	for x in range(3080, 3125):
		for z in range(-18, 19):
			var hc: Dictionary = _info(x, W, z)
			if int(hc.fluid) != 0:
				host_cells[Vector2i(x, z)] = [int(hc.fluid), int(hc.kind), int(hc.amount)]
	var d2: Dictionary = BrickFluid.get_changes_since(v0 + 3)
	_ok("a later version sends less", (d2.cells as PackedByteArray).size() <= (ch.cells as PackedByteArray).size()
			and not bool(d2.full))
	# The mirror: the same ground, nothing simulated, the changes applied.
	BrickFluid.reset(20.0, false)
	BrickFluid.set_centre(Vector3.ZERO, 100000.0)
	BrickFluid.set_simulating(false)
	BrickFluid.apply_changes(ch.cells, false)
	BrickFluid.tick_now(3)
	var same := 0
	var differ := 0
	for x in range(3080, 3125):
		for z in range(-18, 19):
			var mc: Dictionary = _info(x, W, z)
			var want = host_cells.get(Vector2i(x, z))
			if want == null:
				if int(mc.fluid) != 0:
					differ += 1
			elif [int(mc.fluid), int(mc.kind), int(mc.amount)] == want:
				same += 1
			else:
				differ += 1
	_ok("a mirror rebuilds the authority's water from its changes", differ == 0 and same == host_cells.size(),
			"%d same, %d differ, %d bytes for %d cells" % [same, differ, (ch.cells as PackedByteArray).size(), host_cells.size()])
	_ok("and runs no rules of its own", BrickFluid.active_count() == 0)
	BrickFluid.set_simulating(true)
	BrickFluid.set_change_log(false)

	BrickTerrain.set_generator(0)
	BrickTerrain.reset_gen_params()
	BrickFluid.reset(20.0, false)
	BrickTerrain.clear_terrain_edits()

	# 13. Water far away is parked (W3, Docs/MineWaterNext.md 6): a written
	# section past twice the sim radius keeps only its changed cells; it
	# still reads and saves the same, and comes back whole when the player
	# does. (Memory grew for good with distance travelled: 122 MB after a
	# 480 m flight over sea, the terrain chat, 2026-11-24.)
	_sec("13")
	BrickFluid.set_centre(Vector3(0, 0, 0), 100000.0)
	_floor(6000, -10, 6020, 10)
	for wall in [[6008, -2, 6012, -2], [6008, 2, 6012, 2], [6008, -2, 6008, 2], [6012, -2, 6012, 2]]:
		BrickTerrain.fill_box(Vector3i(wall[0], W * 3, wall[1]), Vector3i(wall[2], W * 3 + 2, wall[3]), 4, false)
	BrickFluid.terrain_changed(Vector3i(6008, W * 3, -2), Vector3i(6012, W * 3 + 2, 2))
	for x in range(6009, 6012):
		for z in range(-1, 2):
			BrickFluid.place(Vector3i(x, W, z), 1, BrickFluid.STILL, 3)
	_settle(50)
	var pond_near := _region_units(6009, 6011, -1, 1, W)
	var save_near := BrickFluid.get_save().size()
	# The autosave's: asked for, made by the water's thread with its next tick.
	_ok("no save is ready before one is asked for", BrickFluid.take_save().is_empty())
	BrickFluid.request_save()
	BrickFluid.tick_now(1)
	var asked: Dictionary = BrickFluid.take_save()
	_ok("the save the water's thread makes is the same, byte for byte", save_near > 5
			and asked.get("bytes", PackedByteArray()) == BrickFluid.get_save()
			and int(asked.get("count", -1)) == BrickFluid.change_count(), "%d bytes" % save_near)
	_ok("and is handed over once", BrickFluid.take_save().is_empty())
	var mem0: Dictionary = BrickFluid.memory_stats()
	# The player 2 km away, a small sim radius: past it, the pond parks.
	BrickFluid.set_centre(Vector3(-2000, 0, 0), 60.0)
	BrickFluid.tick_now(60)
	var mem1: Dictionary = BrickFluid.memory_stats()
	_ok("a written section far away is parked", int(mem1.parked) >= 1 and int(mem1.sections) < int(mem0.sections),
			"sections %d -> %d, parked %d (%d bytes)" % [int(mem0.sections), int(mem1.sections), int(mem1.parked), int(mem1.parked_bytes)])
	_ok("parked, it reads and saves the same", _region_units(6009, 6011, -1, 1, W) == pond_near
			and BrickFluid.get_save().size() == save_near,
			"%d units (want %d), save %d bytes (want %d)" % [_region_units(6009, 6011, -1, 1, W), pond_near,
			BrickFluid.get_save().size(), save_near])
	BrickFluid.request_save()
	BrickFluid.tick_now(1)
	_ok("parked, the water's thread saves it the same too",
			BrickFluid.take_save().get("bytes", PackedByteArray()) == BrickFluid.get_save())
	BrickFluid.set_centre(Vector3(0, 0, 0), 100000.0)
	BrickFluid.place(Vector3i(6010, W, 0), 1, BrickFluid.STILL, 0)
	BrickFluid.tick_now(5)
	var mem2: Dictionary = BrickFluid.memory_stats()
	_ok("back, it is whole again", _region_units(6009, 6011, -1, 1, W) == pond_near and int(mem2.parked) < int(mem1.parked)
			and BrickFluid.active_count() == 0,
			"%d units (want %d), parked %d, %d awake" % [_region_units(6009, 6011, -1, 1, W), pond_near, int(mem2.parked),
			BrickFluid.active_count()])
	BrickFluid.reset(20.0, false)
	BrickTerrain.clear_terrain_edits()

	# 13b. Far inland water keeps its far mesh, not its sections (step D,
	# Docs/TerrainRegions.md 2.2): past the let-go ring but inside the inland
	# reach (the drop LOD's corner) all that is drawn of a pond is its far
	# mesh, so that mesh is kept and the pond's sections go (they used to stay
	# for it, ~90 KB each); asked for again, the far mesh is the same; the
	# pond reads the same, parked.
	_sec("13b")
	BrickFluid.set_centre(Vector3(0, 0, 0), 100000.0)
	_floor(6496, -4, 6524, 10)
	for wall in [[6508, 1, 6512, 1], [6508, 5, 6512, 5], [6508, 1, 6508, 5], [6512, 1, 6512, 5]]:
		BrickTerrain.fill_box(Vector3i(wall[0], W * 3, wall[1]), Vector3i(wall[2], W * 3 + 2, wall[3]), 4, false)
	BrickFluid.terrain_changed(Vector3i(6508, W * 3, 1), Vector3i(6512, W * 3 + 2, 5))
	for x in range(6509, 6512):
		for z in range(2, 5):
			BrickFluid.place(Vector3i(x, W, z), 1, BrickFluid.STILL, 3)
	_settle(50)
	var pond_d := _region_units(6509, 6511, 2, 4, W)
	var d_tx := floori(6510 / 32.0)
	var far_vn := func() -> int:
		BrickFluid.take()
		BrickFluid.request_far_mesh(d_tx, 0)
		BrickFluid.tick_now(1)
		for mo in BrickFluid.take().meshes:
			if bool(mo.far) and mo.tile == Vector2i(d_tx, 0):
				var arr: Array = mo.water
				return 0 if arr.is_empty() else (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		return -1
	var far_v0: int = far_vn.call()
	var d_drawn0: bool = BrickFluid.drawn_tiles().has(Vector2i(d_tx, 0))
	# The player ~140 m off, a 60 m sim radius (let go past ~101 m), inland
	# water kept to 300 m: two let-go passes (every 50 ticks).
	BrickFluid.set_keep_inland(300.0)
	BrickFluid.set_centre(Vector3((6510 - 400) * 0.35, 0, 0), 60.0)
	BrickFluid.tick_now(110)
	var mem_d: Dictionary = BrickFluid.memory_stats()
	var d_drawn1: bool = BrickFluid.drawn_tiles().has(Vector2i(d_tx, 0))
	_ok("far inland water lets its sections go, its far mesh kept", d_drawn0 and not d_drawn1
			and int(mem_d.get("far_kept", 0)) >= 1,
			"pond tile's sections %s -> %s, %d far meshes kept (%d bytes)" % [d_drawn0, d_drawn1,
			int(mem_d.get("far_kept", 0)), int(mem_d.get("far_kept_bytes", 0))])
	var far_v1: int = far_vn.call()
	_ok("asked for again, the far mesh is the same", far_v0 > 0 and far_v1 == far_v0,
			"%d vertices (was %d)" % [far_v1, far_v0])
	_ok("the pond reads the same, parked", _region_units(6509, 6511, 2, 4, W) == pond_d,
			"%d units (want %d)" % [_region_units(6509, 6511, 2, 4, W), pond_d])
	BrickFluid.set_keep_inland(0.0)
	BrickFluid.reset(20.0, false)
	BrickTerrain.clear_terrain_edits()

	# 14. Waves on lakes (S3, Docs/MineWaterNext.md R1, R2): an infinite
	# body's open top rides a small wave piece by piece, bigger away from its
	# rim (a lone source stays flat); the surface the swimmers and floaters
	# ask for is that wave; a bucket's ray through a crest hits the lake.
	_sec("14")
	BrickFluid.set_centre(Vector3(0, 0, 0), 100000.0)
	_floor(6980, -20, 7040, 20)
	var lx0 := 7000
	for wall in [[lx0 - 1, -8, lx0 + 15, -8], [lx0 - 1, 8, lx0 + 15, 8], [lx0 - 1, -8, lx0 - 1, 8], [lx0 + 15, -8, lx0 + 15, 8]]:
		BrickTerrain.fill_box(Vector3i(wall[0], W * 3, wall[1]), Vector3i(wall[2], W * 3 + 2, wall[3]), 4, false)
	BrickFluid.terrain_changed(Vector3i(lx0 - 1, W * 3, -8), Vector3i(lx0 + 15, W * 3 + 2, 8))
	for x in range(lx0, lx0 + 15):
		for z in range(-7, 8):
			BrickFluid.place(Vector3i(x, W, z), 1, BrickFluid.SOURCE, 3)
	BrickFluid.place(Vector3i(6990, W, 15), 1, BrickFluid.SOURCE, 3)
	_settle(100)
	var lm: Dictionary = BrickFluid.build_tile_mesh(floori(lx0 / 32.0), 0)
	var lcus: PackedFloat32Array = lm.water[Mesh.ARRAY_CUSTOM0]
	var lverts: PackedVector3Array = lm.water[Mesh.ARRAY_VERTEX]
	var pieces := 0
	var amp_max := 0.0
	var rim_piece := false
	for i in range(0, lcus.size(), 16):
		if lcus[i + 1] > 1.5:
			pieces += 1
			amp_max = maxf(amp_max, lcus[i + 2])
			var vx := floori(lverts[i / 4].x / 0.35 + 0.01)
			if vx == lx0 and lcus[i + 2] > 0.0:
				rim_piece = true
	# W4: 1 x 1 pieces; the rim's stay flat.
	_ok("a lake's open top rides a wave, flat at its rim", pieces > 50 and absf(amp_max - 0.09) < 0.001 and not rim_piece,
			"%d piece faces, amplitude %.3f m, rim piece with a wave %s" % [pieces, amp_max, rim_piece])
	var stud := 0.35
	var mx := lx0 + 7
	var top := float((W + 1) * 3) * 0.14
	var ask := Vector3((mx + 0.5) * stud, top - 0.05, 0.5 * stud)
	# (mx, 0)'s piece (W4, 1 x 1): its own stud's middle, well inside the
	# lake (full amplitude).
	var pmid := Vector2((mx + 0.5) * stud, 0.5 * stud)
	var tw := 0.0
	while _lake_wave(pmid.x, pmid.y, tw) < 0.6:
		tw += 0.05
	BrickFluid.set_wave_clock(tw)
	var want := top + 0.09 * _lake_wave(pmid.x, pmid.y, tw)
	var got := BrickFluid.surface_at(ask)
	var got_air := BrickFluid.surface_at(ask + Vector3(0, 0.1, 0))
	_ok("the lake's surface is its wave, from the water or the crest over it", absf(got - want) < 0.001 and absf(got_air - want) < 0.001,
			"%.3f and %.3f, want %.3f (top %.3f)" % [got, got_air, want, top])
	# Level through the crest, a little over the flat top: it hits the lake.
	var ray: Dictionary = BrickFluid.ray_cell(Vector3((mx - 3 + 0.5) * stud, top + 0.03, 0.5 * stud), Vector3(1, 0, 0), 3.0)
	_ok("a ray through a crest hits the lake under it", int(ray.get("fluid", 0)) == 1 and int(ray.get("kind", -1)) == BrickFluid.SOURCE,
			str(ray))
	var lone: Dictionary = BrickFluid.build_tile_mesh(floori(6990 / 32.0), 0)
	var lone_pieces := 0
	var lc2: PackedFloat32Array = lone.water[Mesh.ARRAY_CUSTOM0] if not (lone.water as Array).is_empty() else PackedFloat32Array()
	var lv2: PackedVector3Array = lone.water[Mesh.ARRAY_VERTEX] if not (lone.water as Array).is_empty() else PackedVector3Array()
	for i in range(0, lc2.size(), 16):
		if lc2[i + 1] > 1.5 and lc2[i + 2] > 0.0 and floori(lv2[i / 4].z / 0.35) >= 10:
			lone_pieces += 1
	_ok("a lone source stays flat", lone_pieces == 0, "%d piece faces with a wave" % lone_pieces)
	# A brick laid in the lake and broken again: the body heals (R4), in the
	# middle and against its shore.
	for hx in [lx0 + 7, lx0]:
		var hlo := Vector3i(hx, W * 3, 0)
		var hhi := Vector3i(hx, W * 3 + 2, 0)
		BrickTerrain.fill_box(hlo, hhi, 4, false)
		BrickFluid.terrain_changed(hlo, hhi)
		_settle(20)
		BrickTerrain.fill_box(hlo, hhi, 0, false)
		BrickFluid.terrain_changed(hlo, hhi)
		_settle(20)
	_ok("a brick taken out of the lake heals, middle and shore", int(_info(lx0 + 7, W, 0).kind) == BrickFluid.SOURCE
			and int(_info(lx0, W, 0).kind) == BrickFluid.SOURCE and _amt(lx0, W, 0) == 6,
			"%s %s" % [_info(lx0 + 7, W, 0), _info(lx0, W, 0)])
	BrickFluid.set_wave_clock(0.0)
	BrickFluid.reset(20.0, false)
	BrickTerrain.clear_terrain_edits()

	# 15. Water fills its shape (stage P, Docs/MineWaterNext.md 4): poured
	# down one arm of a U-bend it used to stand there; once calm, the body is
	# levelled -- both arms at one level, every unit kept.
	_sec("15")
	BrickFluid.set_centre(Vector3(0, 0, 0), 100000.0)
	_floor(7990, -10, 8020, 10)
	BrickTerrain.fill_box(Vector3i(8000, W * 3, -1), Vector3i(8006, (W + 4) * 3 + 2, 1), 4, false)
	BrickTerrain.fill_box(Vector3i(8001, W * 3, 0), Vector3i(8005, W * 3 + 2, 0), 0, false)
	BrickTerrain.fill_box(Vector3i(8001, W * 3, 0), Vector3i(8001, (W + 4) * 3 + 2, 0), 0, false)
	BrickTerrain.fill_box(Vector3i(8005, W * 3, 0), Vector3i(8005, (W + 4) * 3 + 2, 0), 0, false)
	BrickFluid.terrain_changed(Vector3i(8000, W * 3, -1), Vector3i(8006, (W + 4) * 3 + 2, 1))
	# (Each brick poured once the last has left the top cell: a place sets a
	# cell, it does not add to it.)
	for i in 8:
		BrickFluid.place(Vector3i(8001, W + 4, 0), 1, BrickFluid.STILL, 3)
		for pt in 60:
			BrickFluid.tick_now(1)
			if pt > 2 and _amt(8001, W + 4, 0) == 0:
				break
	_settle(400)
	var u_total := 0
	for b in range(W, W + 5):
		for x in range(8001, 8006):
			u_total += _amt(x, b, 0)
	_ok("a U-bend fills both arms to one level", _amt(8005, W + 1, 0) == 6 and _amt(8001, W + 1, 0) == 6
			and _amt(8001, W + 2, 0) + _amt(8005, W + 2, 0) == 6 and absi(_amt(8001, W + 2, 0) - _amt(8005, W + 2, 0)) <= 1
			and _amt(8001, W + 3, 0) == 0 and u_total == 48,
			"arm A %d %d %d, arm B %d %d %d, %d units (want 48)" % [_amt(8001, W + 1, 0), _amt(8001, W + 2, 0),
			_amt(8001, W + 3, 0), _amt(8005, W + 1, 0), _amt(8005, W + 2, 0), _amt(8005, W + 3, 0), u_total])
	BrickFluid.reset(20.0, false)
	BrickTerrain.clear_terrain_edits()

	# 16. RAIN (R10, MineWaterNext.md 8): drops are still water on each
	# column's top solid plate; a walled basin keeps what falls in it, flat
	# ground round it dries, and rain on a source adds nothing.
	_sec("16")
	BrickFluid.set_centre(Vector3(0, 0, 0), 100000.0)
	_floor(8100, -12, 8130, 12)
	BrickTerrain.fill_box(Vector3i(8109, W * 3, -4), Vector3i(8116, W * 3 + 2, 3), 4, false)
	BrickTerrain.fill_box(Vector3i(8110, W * 3, -3), Vector3i(8115, W * 3 + 2, 2), 0, false)
	# A 3 x 3 pool of sources, walled to the top (rain asks a stud at least).
	BrickTerrain.fill_box(Vector3i(8123, W * 3, -2), Vector3i(8127, W * 3 + 2, 2), 4, false)
	BrickTerrain.fill_box(Vector3i(8124, W * 3, -1), Vector3i(8126, W * 3 + 2, 1), 0, false)
	BrickFluid.terrain_changed(Vector3i(8100, W * 3, -12), Vector3i(8130, W * 3 + 2, 12))
	for wx in range(8124, 8127):
		for wz in range(-1, 2):
			BrickFluid.place(Vector3i(wx, W, wz), 1, BrickFluid.SOURCE, 3)
	_settle(40)
	var landed0 := BrickFluid.rain_landed()
	var soaked0 := BrickFluid.rain_soaked()
	var mid := Vector3(8113.0 * 0.35, 0.0, 0.0)
	for i in 8:
		BrickFluid.rain(mid, 10.0 * 0.35, 90.0)
		BrickFluid.tick_now(5)
	var landed := BrickFluid.rain_landed() - landed0
	var soaked := BrickFluid.rain_soaked() - soaked0
	var basin_wet := _region_units(8110, 8115, -3, 2, W)
	# Open flat ground soaks it in; at the walls' feet and on water it lands.
	_ok("rain lands where it runs off, soaks into open flat ground", landed > 100 and soaked > landed
			and basin_wet > 60, "%d drops landed, %d soaked in, %d units in the basin" % [landed, soaked, basin_wet])
	# The well's top is a source: a drop there is nothing.
	var well0 := BrickFluid.rain_landed()
	for i in 4:
		BrickFluid.rain(Vector3(8125.5 * 0.35, 0.0, 0.5 * 0.35), 0.3, 20.0)
		BrickFluid.tick_now(1)
	_ok("rain on a source adds nothing", BrickFluid.rain_landed() == well0
			and _amt(8125, W + 1, 0) == 0 and int(_info(8125, W, 0).kind) == BrickFluid.SOURCE,
			"%d landed, %d units over it" % [BrickFluid.rain_landed() - well0, _amt(8125, W + 1, 0)])
	_settle(900)
	var basin := _region_units(8110, 8115, -3, 2, W)
	var rain_out := _region_units(8100, 8108, -12, 12, W) + _region_units(8117, 8121, -12, 12, W)
	_ok("the basin keeps its rain, flat ground dries", basin >= basin_wet / 2 and basin > 20 and rain_out == 0,
			"basin %d units (%d after the rain), %d left outside" % [basin, basin_wet, rain_out])
	BrickFluid.reset(20.0, false)
	BrickTerrain.clear_terrain_edits()

	# 17. ICE (MineWaterNext.md 10): in the cold, calm water's open top
	# freezes into ice bricks (freeze_scan); broken, the ice gives its water
	# back, and next to a lake's sources that water turns source again (R9).
	_sec("17")
	BrickFluid.set_centre(Vector3(0, 0, 0), 100000.0)
	BrickFluid.set_cold_test(true)
	var ice := BrickTerrain.material_names().find("ice")
	_floor(8200, -10, 8230, 10)
	# A pond one course deep, and a pool of sources two deep.
	BrickTerrain.fill_box(Vector3i(8203, W * 3, -1), Vector3i(8208, W * 3 + 2, 4), 4, false)
	BrickTerrain.fill_box(Vector3i(8204, W * 3, 0), Vector3i(8207, W * 3 + 2, 3), 0, false)
	BrickTerrain.fill_box(Vector3i(8213, W * 3, -1), Vector3i(8218, W * 3 + 5, 4), 4, false)
	BrickTerrain.fill_box(Vector3i(8214, W * 3, 0), Vector3i(8217, W * 3 + 5, 3), 0, false)
	BrickFluid.terrain_changed(Vector3i(8200, W * 3, -10), Vector3i(8230, W * 3 + 5, 10))
	for ix in range(8204, 8208):
		for iz in range(0, 4):
			BrickFluid.place(Vector3i(ix, W, iz), 1, BrickFluid.STILL, 3)
			BrickFluid.place(Vector3i(ix + 10, W, iz), 1, BrickFluid.SOURCE, 3)
			BrickFluid.place(Vector3i(ix + 10, W + 1, iz), 1, BrickFluid.SOURCE, 3)
	_settle(100)
	var froze := 0
	for i in 20:
		var f := BrickFluid.freeze_scan(10, 64)
		for k in range(0, f.size(), 4):
			var flo := Vector3i(f[k], f[k + 1], f[k + 3])
			var fhi := Vector3i(f[k], f[k + 2], f[k + 3])
			BrickTerrain.fill_box(flo, fhi, ice, false)
			BrickFluid.terrain_changed(flo, fhi)
			froze += 1
		BrickFluid.tick_now(3)
	var iced := 0
	var under := 0
	for ix in range(8204, 8208):
		for iz in range(0, 4):
			if int(_info(ix, W, iz).solid) == 7 and int(_info(ix, W, iz).fluid) == 0:
				iced += 1
			if int(_info(ix + 10, W + 1, iz).solid) == 7 and int(_info(ix + 10, W + 1, iz).fluid) == 0 					and int(_info(ix + 10, W, iz).kind) == BrickFluid.SOURCE:
				iced += 1
				under += 1
	_ok("calm water freezes into ice in the cold, the lake under it stays", iced == 32 and under == 16 and froze == 32,
			"%d of 32 tops ice (%d over sources), %d frozen" % [iced, under, froze])
	# Broken: the ice's water back (MineRain.melt, what the builder calls).
	var mlo := Vector3i(8215, (W + 1) * 3, 1)
	var mhi := Vector3i(8215, (W + 1) * 3 + 2, 1)
	BrickTerrain.fill_box(mlo, mhi, 0, false)
	BrickFluid.terrain_changed(mlo, mhi)
	MineRain.melt(ice, mlo, mhi)
	var plo := Vector3i(8205, W * 3, 1)
	var phi := Vector3i(8205, W * 3 + 2, 1)
	BrickTerrain.fill_box(plo, phi, 0, false)
	BrickFluid.terrain_changed(plo, phi)
	MineRain.melt(ice, plo, phi)
	_settle(200)
	_ok("broken ice gives its water back, over a lake a source again", int(_info(8215, W + 1, 1).kind) == BrickFluid.SOURCE
			and _amt(8215, W + 1, 1) == 6 and int(_info(8205, W, 1).kind) == BrickFluid.STILL and _amt(8205, W, 1) == 6,
			"lake hole kind %d, %d units; pond hole kind %d, %d units" % [int(_info(8215, W + 1, 1).kind),
			_amt(8215, W + 1, 1), int(_info(8205, W, 1).kind), _amt(8205, W, 1)])
	BrickFluid.set_cold_test(false)
	# Looked at a few times: whether a tile is cold, and its tops, are the
	# worker's to find out, so the first look at one never freezes anything.
	var warm := PackedInt32Array()
	for i in 6:
		warm.append_array(BrickFluid.freeze_scan(10, 64))
		BrickFluid.tick_now(1)
	_ok("nothing freezes where it is not cold", warm.is_empty(), "%d cells" % (warm.size() / 4))

	# Drain a box (MinePuzzles.md 21.8): a puzzle site's cleared box emptied
	# in one command. Half a walled pool drained: that half dry at once, the
	# rest runs in and keeps its water; only the cells round the box wake.
	_sec("drain")
	_floor(9000, -20, 9040, 20)
	for wall in [[Vector3i(9004, 0, -16), Vector3i(9036, 0, -16)], [Vector3i(9004, 0, 16), Vector3i(9036, 0, 16)],
			[Vector3i(9004, 0, -16), Vector3i(9004, 0, 16)], [Vector3i(9036, 0, -16), Vector3i(9036, 0, 16)]]:
		var wl := Vector3i(wall[0].x, W * 3, wall[0].z)
		var wh := Vector3i(wall[1].x, W * 3 + 5, wall[1].z)
		BrickTerrain.fill_box(wl, wh, 4, false)
		BrickFluid.terrain_changed(wl, wh)
	for x in range(9005, 9036):
		for z in range(-15, 16):
			BrickFluid.place(Vector3i(x, W, z), 1, BrickFluid.STILL, 3)
	_settle(50)
	var pool := _region_units(9005, 9035, -15, 15, W)
	var half := _region_units(9005, 9020, -15, 15, W)
	BrickFluid.drain_box(Vector3i(9005, W, -15), Vector3i(9020, W + 1, 15), 2)
	BrickFluid.tick_now(1)
	_ok("a lava drain leaves water", _region_units(9005, 9035, -15, 15, W) == pool,
			"%d of %d units" % [_region_units(9005, 9035, -15, 15, W), pool])
	BrickFluid.drain_box(Vector3i(9005, W, -15), Vector3i(9020, W + 1, 15))
	BrickFluid.tick_now(1)
	var awake := BrickFluid.active_count()
	_ok("a drained box is dry at once, past the edge the water runs in to", _region_units(9005, 9018, -15, 15, W) == 0,
			"%d units left in it" % _region_units(9005, 9018, -15, 15, W))
	# (The 31 wet cells on its edge, and those they wake as they run in that tick.)
	_ok("draining wakes only the cells round the box", awake <= 10 * 31, "%d awake" % awake)
	_settle(600)
	var left := _region_units(9005, 9035, -15, 15, W)
	_ok("the rest of the pool keeps its water", pool > 0 and left <= pool - half and left >= (pool - half) * 9 / 10,
			"%d units, %d before the drain, %d drained" % [left, pool, half])
	BrickFluid.drain_box(Vector3i(9500, W, 0), Vector3i(9600, W + 10, 100))
	BrickFluid.tick_now(1)
	_ok("a dry box drains to nothing and wakes nothing", BrickFluid.active_count() == 0,
			"%d awake" % BrickFluid.active_count())
	BrickFluid.reset(20.0, false)
	BrickTerrain.clear_terrain_edits()

	print("[fluid_probe] %d passed, %d failed" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)
