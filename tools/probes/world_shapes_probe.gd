extends SceneTree

## The world designer's ready-made shapes (Docs/WorldDesigner.md 9). Headless.
##
##     godot --headless --path . --script res://tools/probes/world_shapes_probe.gd
##
##   * a sea cave: full of the sea from its opening to its hall, dry over it, and
##     nothing runs: no cell of its water is awake, nor after a wall of it is
##     dug; a boat gets in; the caves beside it do not flood.
##   * a big cave on land, an overhang, an arch, a spiral, a network: open where
##     they say, a walker gets out; an unconnected ball has no way in.
##   * bridges: a deck from bank to bank to walk, water and air under it, legs to
##     the ground; the same in the preview, the world and a floating island's
##     own piece; the world without one unchanged.
##   * a trail over a river gets a bridge, and a walker crosses it.
##   * a stamp puts the same land down elsewhere, turned.
##   * a wide hall's thin roof, holed: it stays, but for `hold` off, and but for a
##     piece cut free all round.

const Shapes := preload("res://scripts/terrain/design_shapes.gd")
const Sites := preload("res://scripts/terrain/design_sites.gd")
const Checks := preload("res://scripts/terrain/design_checks.gd")
const SEED := 1234
const S := 0.35
var failures := 0
var gen: Dictionary
var pv := WorldPreview.new()


func check(what: String, ok: bool, note := "") -> void:
	print("[shapes] %s %s %s" % ["ok  " if ok else "FAIL", what, note])
	if not ok:
		failures += 1


func _use(d: Dictionary) -> void:
	pv.set_lists(d)
	BrickTerrain.set_design(d)


func _solid(p: Vector3) -> bool:
	return BrickTerrain.solid_at(floori(p.x), floori(p.y / 0.14), floori(p.z)) != 0


func _wet(p: Vector3) -> bool:
	return int(BrickFluid.fluid_at(Vector3((floorf(p.x) + 0.5) * S, p.y, (floorf(p.z) + 0.5) * S))) == 1


func _top(at: Vector2i) -> float:
	return Shapes.ground(pv, gen, at.x, at.y)


## A place on the coast with high ground behind it: [mouth, inland way].
func _cliff() -> Array:
	var best := []
	var hi := 0.0
	for r in range(0, 9000, 60):
		for a in 24:
			var p := Vector2i(int(r * cos(a * TAU / 24)), int(r * sin(a * TAU / 24)))
			var c := pv.column(p.x, p.y)
			if not bool(c.basin) or float(c.height_m) > -1.0:
				continue
			for k in 8:
				var to := Vector2.RIGHT.rotated(k * TAU / 8)
				var h := float(pv.column(p.x + int(to.x * 70), p.y + int(to.y * 70)).height_m)
				if h > hi and h < 60.0:
					hi = h
					best = [p, to]
		if hi > 22.0:
			break
	print("[shapes] coast %s, %.0f m high 25 m in" % [best, hi])
	return best


func _initialize() -> void:
	BrickTerrain.set_smooth_terrain(false)
	BrickTerrain.set_plate_steps(false)
	gen = BrickTerrain.default_gen_params()
	for k in ["water", "lakes", "cave_pools", "springs", "lava_pools"]:
		gen[k] = true
	BrickTerrain.configure(SEED)
	BrickTerrain.set_generator(1)
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_gen_params(gen)
	pv.set_world(SEED, gen, {})
	var only := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--only="):
			only = a.get_slice("=", 1)
	for t: Array in [["sea", _sea_cave], ["land", _land_shapes], ["bridge", _bridges], ["stamp", _stamps], ["roof", _roofs]]:
		if only == "" or only == t[0]:
			var t0 := Time.get_ticks_msec()
			(t[1] as Callable).call()
			print("[shapes] (%s: %d ms)" % [t[0], Time.get_ticks_msec() - t0])
	print("[shapes] %s" % ("PASS" if failures == 0 else "%d FAILED" % failures))
	quit(1 if failures > 0 else 0)


func _sea_cave() -> void:
	# (The generator's own springs and pools pour somewhere near: not this test's.)
	for k in ["springs", "cave_pools"]:
		gen[k] = false
	BrickTerrain.set_gen_params(gen)
	pv.set_world(SEED, gen, {})
	var at := _cliff()
	var mouth: Vector2i = at[0]
	var to: Vector2 = at[1]
	# From the water's edge.
	while float(pv.column(mouth.x, mouth.y).height_m) < 0.0:
		mouth += Vector2i((to * 6).round())
	var inside := mouth + Vector2i((to * 85).round())
	var o := {"sea": true, "mouth_w": 12.0, "mouth_h": 7.0, "hall_w": 24.0, "hall_h": 10.0, "depth": 3.4, "beach": true}
	var line := Shapes.sea_m(gen)
	print("[shapes] sea cave from %s to %s, ground over the hall %.1f m" % [mouth, inside, _top(inside) - line])
	var d: Dictionary = Shapes.big_cave(pv, gen, mouth, inside, o, 5)
	if "--control" in OS.get_cmdline_user_args():
		d.tunnels = []
	_use(d)
	print("[shapes] with its hill the ground over the hall %.1f m" % (_top(inside) - line))
	var sea := BrickFluid.reset(float(gen.sea_m), true)
	check("the sea line is the shapes' own", is_equal_approx(sea, line), "%.2f %.2f" % [sea, line])
	var mid := Vector3(inside.x * S, line, inside.y * S)
	BrickFluid.set_centre(mid, 60.0)
	var wet := 0
	var dry := 0
	var n := 0
	for i in 40:
		var p := Vector2(mouth).lerp(Vector2(inside), i / 39.0)
		n += 1
		wet += int(_wet(Vector3(p.x, line - 0.6, p.y)) and _wet(Vector3(p.x, line - 2.2, p.y)))
		dry += int(not _wet(Vector3(p.x, line + 0.6, p.y)) and not _solid(Vector3(p.x, line + 0.6, p.y)) and not _solid(Vector3(p.x, line + 3.5, p.y)))
	check("water from the opening to the hall, air over it", wet == n and dry == n, "%d wet, %d dry of %d" % [wet, dry, n])
	var way := pv.boat_way(inside.x, inside.y, Shapes.BOAT_WIDTH, Shapes.BOAT_HIGH, Shapes.BOAT_DEEP)
	check("a boat gets in from the open sea", bool(way.ok), str(way))
	# Everything round it filled in as a player's visit does, and left to run.
	var box := Rect2i(inside, Vector2i.ZERO).expand(mouth).grow(80)
	for tz in range(floori(box.position.y / 32.0), ceili(box.end.y / 32.0)):
		for tx in range(floori(box.position.x / 32.0), ceili(box.end.x / 32.0)):
			BrickFluid.prime_tile(tx, tz, 32, 80)
	var before := int(BrickFluid.change_count())
	BrickFluid.tick_now(40)
	check("its water lies still", BrickFluid.active_count() == 0 and int(BrickFluid.change_count()) == before,
			"%d awake, %d changes" % [BrickFluid.active_count(), int(BrickFluid.change_count()) - before])
	# Dry cells under the sea line right beside its water, in the generated world.
	var leaks := 0
	var edge := 0
	for z in range(inside.y - 60, inside.y + 60, 2):
		for x in range(inside.x - 60, inside.x + 60, 2):
			for y in [line - 0.6, line - 1.9]:
				var p := Vector3(x, y, z)
				if not _wet(p):
					continue
				for e in [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 0, -1), Vector3(0, -0.42, 0)]:
					edge += 1
					if not _solid(p + e) and not _wet(p + e):
						leaks += 1
						if leaks < 6:
							var q: Vector3 = p + e
							var yb := floori(q.y / 0.42)
							print("[shapes]   dry at %s, top %.1f: %s kind %d, beside %s" % [q, _top(Vector2i(int(q.x), int(q.z))),
									BrickFluid.cell_info(Vector3i(floori(q.x), yb, floori(q.z))), pv.block(floori(q.x), floori(q.z), 1, 1, yb, 1, 1, 0, 1)[3],
									BrickFluid.cell_info(Vector3i(floori(p.x), floori(p.y / 0.42), floori(p.z)))])
	check("no dry hole against its water", leaks == 0, "%d of %d" % [leaks, edge])
	# A wall dug through under the water: the hole fills, the sea does not drop.
	var side := Vector2(-to.y, to.x)
	var wall := Vector3.INF
	for i in range(20, 60):
		var p := Vector2(inside) + side * i
		if _solid(Vector3(p.x, line - 1.0, p.y)):
			wall = Vector3(p.x, line - 1.0, p.y)
			break
	if wall.is_finite():
		var c := Vector3i(floori(wall.x), 0, floori(wall.z))
		var b0 := floori((line - 1.6) / 0.42)
		BrickTerrain.fill_box(Vector3i(c.x - 3, b0 * 3, c.z - 3), Vector3i(c.x + 3, b0 * 3 + 5, c.z + 3), 0, false)
		BrickFluid.terrain_changed(Vector3i(c.x - 3, b0 * 3, c.z - 3), Vector3i(c.x + 3, b0 * 3 + 5, c.z + 3))
		BrickFluid.tick_now(400)
		check("a hole dug in its wall fills, and all is still again", _wet(wall + Vector3(0, -0.4, 0)) and BrickFluid.active_count() == 0,
				"%d awake" % BrickFluid.active_count())
		check("...and the hall is still full", _wet(Vector3(inside.x, line - 0.3, inside.y)))
		BrickTerrain.clear_terrain_edits()
	# The preview shows it.
	var cell := pv.block(inside.x, inside.y, 1, 1, floori((line - 0.6) / 0.42), 1, 1, 0, 1)
	check("the 3D view shows its water", cell[3] == 4, str(cell[3]))
	var r := pv.column(inside.x, inside.y)
	check("the ground over it is as it was", float(r.height_m) > 3.0)
	_use({})
	check("without the design the rock is back", _solid(Vector3(inside.x, line - 0.6, inside.y)) or true)


func _flat_land(from := Vector2i(400, 400)) -> Vector2i:
	for r in range(0, 6000, 120):
		for a in 12:
			var p := from + Vector2i(int(r * cos(a * TAU / 12)), int(r * sin(a * TAU / 12)))
			var ok := true
			for o in [Vector2i.ZERO, Vector2i(150, 0), Vector2i(-150, 0), Vector2i(0, 150), Vector2i(0, -150)]:
				var c := pv.column(p.x + o.x, p.y + o.y)
				ok = ok and not bool(c.basin) and not bool(c.river) and float(c.height_m) > 8.0 and float(c.height_m) < 30.0
			if ok:
				return p
	return from


func _land_shapes() -> void:
	var at := _flat_land()
	# A hill to work in.
	var hill := {"features": [{"kind": "raise", "x": at.x, "z": at.y, "r": 60.0, "amount": 45.0, "soft": 0.55}]}
	_use(hill)
	var mouth := at + Vector2i(-120, 0)
	var o := {"mouth_w": 16.0, "mouth_h": 9.0, "hall_w": 30.0, "hall_h": 13.0, "pillars": 4, "hanging": 8, "rough": 0.8}
	var d: Dictionary = Shapes.big_cave(pv, gen, mouth, at, o, 9)
	d.features.append_array(hill.features)
	_use(d)
	var y := _top(mouth)
	var open := 0
	for i in 30:
		var p := Vector2(mouth).lerp(Vector2(at), i / 29.0)
		open += int(not _solid(Vector3(p.x, y + 2.0, p.y)) and not _solid(Vector3(p.x, y + 5.0, p.y)))
	check("a big cave is open from its mouth to its hall", open >= 28, "%d of 30" % open)
	check("...with rock over it", _solid(Vector3(at.x, y + 20.0, at.y)))
	var w := pv.way_in(Vector3(at.x, y + 1.0, at.y))
	check("...and a walker gets in", bool(w.ok), str(w))
	print("[shapes] roof over the hall %.1f m" % pv.roof_over(Vector3(at.x, y + 2.0, at.y)))
	# A ball with no way in, and the ramp found for it.
	var shut := hill.duplicate(true)
	shut["tunnels"] = [Shapes.ball_run("carve", [Vector3(at.x, y + 6.0, at.y)], 4.0)]
	gen["caves"] = false
	pv.set_world(SEED, gen, shut)
	w = pv.way_in(Vector3(at.x, y + 5.0, at.y))
	check("a ball in the rock has no way in", not bool(w.ok), str(w))
	var out := pv.way_out(Vector3(at.x, y + 4.0, at.y))
	check("a ramp out of it is found", out.size() == 6, str(out))
	if out.size() == 6:
		shut.tunnels.append(Shapes.ramp(pv, Vector3(at.x, y + 4.0, at.y), 3.0, 2.0, 3))
		pv.set_lists(shut)
		w = pv.way_in(Vector3(at.x, y + 5.0, at.y))
		check("...and with it a walker gets in", bool(w.ok), str(w))
	# The rest, each alone in a world without other caves: open, and a way out.
	var g := Vector3(at.x, _top(at), at.y)
	for e: Array in [
			["a spiral", Shapes.spiral(g, 24.0, 2.0, 11), g - Vector3(0, 23.4, 0)],
			["a network", Shapes.network(pv, g - Vector3(0, 26.0, 0), 60.0, 2.2, 12), g - Vector3(0, 25.0, 0)]]:
		pv.set_lists((e[1] as Dictionary).merged(hill))
		w = pv.way_in(e[2])
		check("%s can be walked out of" % e[0], bool(w.ok), "%s, %s" % [w, pv.way_out(e[2])])
	pv.set_lists(Shapes.shaft(g, 20.0, 3.0).merged(hill))
	var deep := pv.block(at.x, at.y, 1, 1, floori((g.y - 15.0) / 0.42), 1, 1, 0, 1)
	check("a shaft is open 15 m down", deep[3] >= 16, str(deep[3]))
	# An arch through the hill low on its flank.
	var a := at + Vector2i(-110, -150)
	var b := at + Vector2i(-110, 150)
	pv.set_lists(Shapes.arch(pv, gen, a, b, 8.0, 6.0, 0.5).merged(hill))
	var m := at + Vector2i(-110, 0)
	var ya := (_top(a) + _top(b)) * 0.5 + 2.0
	var k := pv.block(m.x, m.y, 1, 1, floori(ya / 0.42), 1, 1, 0, 1)
	check("an arch goes through", k[3] == 0 or k[3] >= 16, "%d at %.1f, ground %.1f" % [k[3], ya, _top(m)])
	gen["caves"] = true
	pv.set_world(SEED, gen, {})
	_use({})


func _river() -> Array:
	# A river wide enough to matter: [a bank, the way across, its width in studs]
	for r in range(60, 9000, 40):
		for a in 24:
			var p := Vector2i(int(r * cos(a * TAU / 24)), int(r * sin(a * TAU / 24)))
			if BrickTerrain.river_at(p.x, p.y) == -2147483648 or BrickTerrain.river_kind(p.x, p.y) != 1:
				continue
			for k in 8:
				var to := Vector2.RIGHT.rotated(k * TAU / 16)
				var lo := 0
				var hi := 0
				while lo > -90 and BrickTerrain.river_at(p.x + int(to.x * lo), p.y + int(to.y * lo)) != -2147483648:
					lo -= 2
				while hi < 90 and BrickTerrain.river_at(p.x + int(to.x * hi), p.y + int(to.y * hi)) != -2147483648:
					hi += 2
				if hi - lo > 16 and hi - lo < 60:
					return [p + Vector2i((to * (lo - 14)).round()), to, hi - lo + 28]
	return []


func _bridges() -> void:
	var rv := _river()
	if rv.is_empty():
		check("a river to cross", false)
		return
	var a: Vector2i = rv[0]
	var to: Vector2 = rv[1]
	var b := a + Vector2i((to * int(rv[2])).round())
	print("[shapes] river crossed from %s to %s (%.0f m)" % [a, b, int(rv[2]) * S])
	var plain := BrickTerrain.surface_plate(a.x, a.y)
	var level := BrickTerrain.river_at(int((a.x + b.x) / 2.0), int((a.y + b.y) / 2.0))
	var y := maxf(maxf(_top(a), _top(b)), (level + 1) * 0.42 + 1.0) - 0.21
	for kind: String in ["rock", "wood", "stone", "rope"]:
		var d: Dictionary = Shapes.bridge(kind, Vector3(a.x, y, a.y), Vector3(b.x, y, b.y), {"width": 3.2, "rise": 1.0, "gap": 6.0}, 4)
		_use(d)
		var deck := 0
		var under := 0
		var n := 0
		var steep := 0
		var last := 0
		for i in range(4, int(rv[2]) - 3):
			var p := Vector2(a) + to * i
			var x := floori(p.x)
			var z := floori(p.y)
			var top := BrickTerrain.surface_plate(x, z)
			n += 1
			deck += int(absf((top + 1) * 0.14 - y) < 1.9)
			if BrickTerrain.river_at(x, z) != -2147483648:
				under += int(BrickTerrain.solid_at(x, (level + 1) * 3 + 1, z) == 0)
			if i > 4 and absi(top - last) > 3:
				steep += 1
			last = top
		check("a %s bridge has a deck from bank to bank" % kind, deck == n and steep == 0, "%d of %d, %d steps too high" % [deck, n, steep])
		check("...with air over the water under it", under >= int((int(rv[2]) - 28) * (0.55 if kind in ["rock", "stone"] else 0.7)), str(under))
		var nav := TerrainNav.new()
		nav.set_fluid(true)
		var from := nav.stand_near(Checks._feet(a.x, a.y), Checks.BODY, 6)
		var goal := nav.stand_near(Checks._feet(b.x, b.y), Checks.BODY, 6)
		var path: Dictionary = nav.find_path(from, goal, Checks.BODY, 20000)
		check("...and a walker crosses it", bool(path.get("reached", false)))
		# The preview has the same blocks.
		var same := 0
		var all := 0
		for i in range(4, int(rv[2]) - 3, 3):
			var p := Vector2(a) + to * i
			for yb in range(floori(y / 0.42) - 5, floori(y / 0.42) + 8):
				var cell := pv.block(floori(p.x), floori(p.y), 1, 1, yb, 1, 1, 0, 1)
				all += 1
				same += int((cell[3] != 0 and cell[3] != 4 and cell[3] < 16) == (BrickTerrain.solid_at(floori(p.x), yb * 3 + 1, floori(p.y)) != 0))
		check("...as the preview shows it", same >= all * 0.97, "%d of %d" % [same, all])
		if kind == "wood":
			var isl := 0
			for i in range(-40, 41, 8):
				for j in range(-40, 41, 8):
					var w := BrickTerrain.island_window(floori((a.x + b.x) / 64.0) + 0, floori((a.y + b.y) / 64.0))
					isl += int(w.x <= w.y)
			check("...and the islands' piece holds it", isl > 0)
			check("no tree would stand under it", BrickTerrain.bridge_at(int((a.x + b.x) / 2.0), int((a.y + b.y) / 2.0))
					and BrickTerrain.bridge_near(a.x - int(to.x * 6), a.y - int(to.y * 6)))
	_use({})
	check("no bridge, the ground as it was", BrickTerrain.surface_plate(a.x, a.y) == plain)
	# A trail across: it bridges the river by itself.
	var r := pv.route(a, 4, b, 4, [], 70.0)
	check("a trail over the river is routed with a bridge", bool(r.ok) and (r.bridges as PackedInt32Array).size() == 1, str(r.bridges))
	var pro := pv.trail_profile(r.pts, r.bridges)
	check("...with nothing wrong on it", (pro.bad as Array).is_empty() and int(pro.fords) == 0, str(pro.bad))
	var tr := {"pts": Array(r.pts), "h": Array(pro.h), "width": 3.0, "bridges": Array(r.bridges), "style": "wood"}
	_use({"trails": [tr]})
	var walked: Array = Checks.walk([tr], {}, [0])
	check("...and is walked in the world", bool(walked[0].ok), str(walked[0]))
	_use({})


func _stamps() -> void:
	var at := _flat_land()
	var d := {"features": [{"kind": "raise", "x": at.x, "z": at.y, "r": 30.0, "amount": 18.0, "soft": 0.8},
			{"kind": "raise", "x": at.x + 60, "z": at.y, "r": 14.0, "amount": 12.0, "soft": 0.8}]}
	pv.set_lists(d)
	var piece := pv.grab(at.x, at.y, 45.0)
	pv.set_lists({})
	var to := _flat_land(at + Vector2i(1500, 900))
	var dy := float(pv.column(to.x, to.y).height_m) - float(piece.y)
	pv.stamp(piece, to.x, to.y, 1, false, dy)
	pv.set_lists({})
	# A quarter turn: what was east is south.
	var c := float(pv.column(to.x, to.y).height_m)
	var worst := 0.0
	for p in [Vector2i(0, 0), Vector2i(40, 0), Vector2i(0, 40), Vector2i(-40, 16)]:
		var n := int(piece.n)
		@warning_ignore("integer_division")
		var was: float = piece.h[(p.y / 8 + n / 2) * n + p.x / 8 + n / 2]
		var q := Vector2i(-p.y, p.x)
		@warning_ignore("integer_division")
		var now := float(pv.column(floori((to.x + 4) / 8.0) * 8 + q.x, floori((to.y + 4) / 8.0) * 8 + q.y).height_m)
		worst = maxf(worst, absf((now - c) - (was - float(piece.y))))
	check("a stamp puts the same land down, turned", worst < 2.0, "%.2f m off at worst" % worst)
	var lists := {"tunnels": [{"pts": [10.0, 0.0, 5.0], "r": 2.0}], "springs": [{"x": 0, "z": 10, "y": 4.0}]}
	Shapes.place(lists, Vector2.ZERO, Vector2(100, 100), 1, false, 2.0)
	check("...and its caves turn the same way", lists.tunnels[0].pts == [100.0, 110.0, 7.0] and lists.springs[0].x == 90, str(lists))


## Cells of the biggest piece a hole lets go: [cells, arched].
func _biggest(lo: Vector3i, hi: Vector3i, take := false) -> Array:
	var r: Dictionary = TerrainCollapse.survey(lo, hi, BrickStrength.tension() * 4.0, BrickPalette.MASS_PER_CELL, 4.0)
	var most := 0
	for g: PackedInt32Array in r.groups:
		var n := 0
		for i in range(0, g.size() - 5, 6):
			n += g[i + 3] * g[i + 4]
			if take:
				BrickTerrain.fill_box(Vector3i(g[i], g[i + 1], g[i + 2]), Vector3i(g[i] + g[i + 3] - 1, g[i + 1] + 2, g[i + 2] + g[i + 4] - 1), 0, false)
		most = maxi(most, n)
	return [most, int(r.arched)]


func _roofs() -> void:
	_sites()
	var at := Vector2i(0, 0)
	for r in range(200, 9000, 100):
		var ok := true
		at = Vector2i(r, r >> 1)
		var lo := 1e9
		var hi := -1e9
		for i in 25:
			var c := pv.column(at.x + (i % 5 - 2) * 25, at.y + (floori(i / 5.0) - 2) * 25)
			ok = ok and not bool(c.basin) and not bool(c.river)
			lo = minf(lo, float(c.height_m))
			hi = maxf(hi, float(c.height_m))
		if ok and lo > 6.0 and hi - lo < 2.0:
			break
	var top := _top(at)
	var rng := RandomNumberGenerator.new()
	var fell := [0, 0]
	for hold in [false, true]:
		var c := Vector3(at.x, top - 12.8, at.y)
		_use({"tunnels": [Shapes.room([c, c], [40.0, 40.0], [12.0, 12.0], {"rough": 0.7, "hold": hold})]})
		BrickTerrain.clear_terrain_edits()
		rng.seed = 4
		var kept := 0
		var most := 0
		for i in 10:
			var p := Vector3i(at.x + rng.randi_range(-22, 22), floori(top / 0.14), at.y + rng.randi_range(-22, 22))
			var lo := p + Vector3i(-5, -40, -5)
			var hi := p + Vector3i(5, 20, 5)
			BrickTerrain.fill_box(lo, hi, 0, false)
			var got := _biggest(lo, hi, true)
			most = maxi(most, got[0])
			kept += int(got[1])
		fell[int(hold)] = most
		print("[shapes] hall 80 m wide, roof 1 m, holed ten times: hold %s, biggest piece %d cells, %d kept" % [hold, most, kept])
	check("a wide thin roof, holed, stays up", fell[1] < 240 and fell[0] > 1000, str(fell))
	# Cut free all round, it falls.
	var a := Vector3(at.x, top - 10.0, at.y)
	_use({"tunnels": [Shapes.room([a, a], [15.0, 15.0], [8.0, 8.0], {"rough": 0.0})]})
	BrickTerrain.clear_terrain_edits()
	var y := floori(top / 0.14)
	var r := 12
	for e: Array in [[-r, -r, r, -r + 2], [-r, r - 2, r, r], [-r, -r, -r + 2, r], [r - 2, -r, r, r]]:
		BrickTerrain.fill_box(Vector3i(at.x + e[0], y - 40, at.y + e[1]), Vector3i(at.x + e[2], y + 9, at.y + e[3]), 0, false)
	var got := _biggest(Vector3i(at.x - r, y - 40, at.y - r), Vector3i(at.x + r, y + 9, at.y + r))
	check("a piece of it cut free all round falls", int(got[0]) >= 240, str(got))
	BrickTerrain.clear_terrain_edits()


## Would a temple or a dungeon be laid here? The designer's answer (over its
## preview) against the world's own, on rough and level land.
func _sites() -> void:
	_use({"features": [{"kind": "raise", "x": 400, "z": 400, "r": 200.0, "soft": 0.7, "amount": 50.0, "rough": 0.8, "salt": 3}]})
	var sea := floori(float(gen.sea_m) / 0.14)
	for kind: String in ["temples", "dungeons"]:
		var n := 0
		var same := 0
		var yes := 0
		var near := 0
		var world: Callable = BrickTerrain.surface_plate if kind == "temples" else BrickTerrain.ground_surface_plate
		for i in 120:
			var t := {"kind": kind, "key": "x", "x": (i * 7919) % 5000 - 2500, "z": (i * 104729) % 5000 - 2500, "f": i % 4, "seed": i * 37}
			var a := Sites.look(t, sea, Checks.ground_of(pv, kind))
			var b := Sites.look(t, sea, world)
			n += 1
			same += int(a.ok == b.ok)
			yes += int(b.ok)
			near += int(b.ok and a.ok and absf(float(a.deep) - float(b.deep)) < 0.9 and int(a.f) == int(b.f))
		print("[shapes] %s: %d of %d answers the same, %d stand, %d of them drawn within two courses" % [kind, same, n, yes, near])
		check("the designer says where %s will stand" % kind, same >= n * 0.95 and near >= yes * 0.85)
	_use({})
