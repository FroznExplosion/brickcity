extends SceneTree

## The world designer's generator side (Docs/WorldDesigner.md). Headless.
##
##     godot --headless --path . --script res://tools/probes/world_design_probe.gd
##
## What each check is for:
##
##   * an empty design changes nothing, and taking one away brings the world
##     back: every world without a design keeps its ground (and its saves).
##   * a preview never touches the live world: the menu draws other settings
##     while the world runs, and its lakes were once kept as the world's.
##   * the preview IS the world: what the 3D view shows is what generates.
##   * each thing a design holds does what it says: a mountain, a flat, a
##     painted biome, caves gone, a painted underground biome, a dug tunnel
##     open to the sky, a drawn river that runs downhill to its mouth and is
##     held by its banks, rivers taken away.
##   * brushes: smoothing makes ground smoother, undo brings it back, the
##     tiles survive being saved.
##   * a trail: routed round water, no steeper than its rule, and a zombie's
##     path-finding walks it on the real blocks.

const SEED := 1234
const S := 0.35
var failures := 0


func check(what: String, ok: bool) -> void:
	print("[design] %s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		failures += 1


func _live() -> int:
	# The live world's answer over a scatter of cells, one number.
	var a := PackedInt32Array()
	for i in 24:
		for j in 24:
			var x := (i - 12) * 97 + 5
			var z := (j - 12) * 89 + 3
			var top := BrickTerrain.surface_plate(x, z)
			a.append(top)
			a.append(BrickTerrain.biome_at(x, z))
			for k in range(2, 60, 7):
				a.append(BrickTerrain.solid_at(x, top - k * 3, z))
	return hash(a)


func _world(gen: Dictionary, design: Dictionary) -> void:
	BrickTerrain.set_generator(1)
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_gen_params(gen)
	BrickTerrain.set_design(design)


## A dry, gentle spot of land near the origin.
func _land(pv: WorldPreview, from := Vector2i.ZERO) -> Vector2i:
	for r in range(0, 6000, 120):
		for a in 12:
			var p := from + Vector2i(int(r * cos(a * TAU / 12)), int(r * sin(a * TAU / 12)))
			var ok := true
			for o in [Vector2i.ZERO, Vector2i(150, 0), Vector2i(-150, 0), Vector2i(0, 150), Vector2i(0, -150)]:
				var c := pv.column(p.x + o.x, p.y + o.y)
				ok = ok and not bool(c.basin) and not bool(c.river) and float(c.height_m) > 3.0 and float(c.height_m) < 25.0
			if ok:
				return p
	return from


func _initialize() -> void:
	BrickTerrain.set_smooth_terrain(false)
	BrickTerrain.set_plate_steps(false)
	var gen: Dictionary = BrickTerrain.default_gen_params()
	for k in ["water", "lakes", "cave_pools", "springs", "lava_pools"]:
		gen[k] = true
	BrickTerrain.configure(SEED)
	_world(gen, {})
	var plain := _live()
	var pv := WorldPreview.new()
	pv.set_world(SEED, gen, {})
	var at := _land(pv)
	print("[design] land at %s" % at)

	# --- previews keep to themselves
	var other := gen.duplicate(true)
	other["lake_chance"] = 1.0
	other["height_scale"] = 1.6
	other["cheese"] = 0.0
	var pv2 := WorldPreview.new()
	pv2.set_world(SEED, other, {"features": [{"kind": "raise", "x": 0, "z": 0, "r": 900.0, "amount": 60.0}]})
	pv2.map(0, 0, 128, 128, 16, 0, 0.0)
	pv2.block(-256, -256, 16, 32, 80, 4, 48, 0, 32)
	BrickTerrain.gen_preview(SEED, other, 0, 0, 128, 128, 16, 0)
	check("a preview of other settings leaves the live world as it was", _live() == plain)

	# --- a design and back
	var design := {"features": [
			{"kind": "raise", "x": at.x, "z": at.y, "r": 60.0, "amount": 40.0, "rough": 0.0, "soft": 1.0},
			{"kind": "biome", "x": at.x, "z": at.y, "r": 60.0, "soft": 0.3, "biome": "Desert"}]}
	var before := pv.column(at.x, at.y)
	pv.set_lists(design)
	var after := pv.column(at.x, at.y)
	check("a hill of 40 m stands about 40 m higher (%.1f -> %.1f)" % [before.height_m, after.height_m],
			absf(after.height_m - before.height_m - 40.0) < 1.0)
	check("its painted biome is Desert", BrickTerrain.biome_names()[after.biome] == "Desert")
	_world(gen, design)
	check("the live world has the design", BrickTerrain.biome_names()[BrickTerrain.biome_at(at.x, at.y)] == "Desert")
	# preview == world, cell by cell
	var diff := 0
	var cells := 0
	var x0 := at.x - 96
	var z0 := at.y - 96
	var top_b := 0
	for t in pv.tops(x0, z0, 6, 32, 32):
		top_b = maxi(top_b, t)
	var t0 := Time.get_ticks_usec()
	var b := pv.block(x0, z0, 6, 32, top_b, 1, 100, 0, 32)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	for j in 32:
		for k in 100:
			for i in 32:
				var kind := b[((j * 100 + k) * 32 + i) * 4 + 3]
				var air := kind == 0 or kind == 4 or kind == 5 or kind >= 16
				var s := BrickTerrain.solid_at(x0 + i * 6, (top_b - k) * 3, z0 + j * 6)
				cells += 1
				if air != (s == 0):
					diff += 1
	check("the 3D view is the world: %d of %d cells differ (%.0f ms, one thread)" % [diff, cells, ms], diff <= cells / 200)
	_world(gen, {})
	check("without the design the world is as it was", _live() == plain)

	# --- flat, caves off, cave biome, tunnel
	pv.set_lists({"features": [{"kind": "flatten", "x": at.x, "z": at.y, "r": 50.0, "amount": 12.0, "soft": 0.4},
			{"kind": "caves", "x": at.x, "z": at.y, "r": 80.0, "amount": 0.0, "soft": 0.1}]})
	var lo := 9999
	var hi := -9999
	for t in pv.tops(at.x - 40, at.y - 40, 8, 11, 11):
		lo = mini(lo, t)
		hi = maxi(hi, t)
	check("flattened ground is flat (%d..%d courses)" % [lo, hi], hi - lo <= 1)
	check("caves x0: none left", _caves_in(pv, at, 40).x == 0)
	pv.set_lists({"features": [{"kind": "caves", "x": at.x, "z": at.y, "r": 80.0, "amount": 1.0, "soft": 0.1}]})
	var c1 := _caves_in(pv, at, 40)
	pv.set_lists({"features": [{"kind": "caves", "x": at.x, "z": at.y, "r": 80.0, "amount": 2.0, "soft": 0.1}]})
	var c2 := _caves_in(pv, at, 40)
	check("caves x2: more cave (%d -> %d cells)" % [c1.x, c2.x], c2.x > c1.x)
	pv.set_lists({"features": [{"kind": "cave_biome", "x": at.x, "z": at.y, "r": 80.0, "biome": "Fungal Caves", "soft": 0.1}]})
	var ids: Array = pv.column(at.x, at.y).cave_biomes
	check("a painted underground biome is there", ids.has(BrickTerrain.cave_biome_names().find("Fungal Caves")))
	var ground: float = before.height_m + float(gen.sea_m)
	pv.set_lists({"tunnels": [{"r": 3.0, "pts": [at.x, at.y, ground + 1.0, at.x + 40, at.y, ground - 15.0]}]})
	var tb := pv.tops(at.x, at.y, 1, 1, 1)[0]
	var tun := pv.block(at.x, at.y, 1, 1, tb, 1, 4, 0, 1)
	check("a dug tunnel is open at its mouth", tun[3] >= 16 or tun[3] == 0)

	_digs(pv, gen, at, ground)
	_rivers(pv, gen, at)
	_brushes(pv, gen, at)
	_trails(pv, gen, at)
	_cost(pv, at)
	print("[design] %s" % ("PASS" if failures == 0 else "%d FAILED" % failures))
	quit(mini(failures, 1))


## Cave cells (x) of all (y) in a block round `at`.
func _caves_in(pv: WorldPreview, at: Vector2i, r: int) -> Vector2i:
	var tb := pv.tops(at.x, at.y, 1, 1, 1)[0] - 3
	var b := pv.block(at.x - r, at.y - r, 4, r / 2, tb, 2, 100, 0, r / 2)
	var n := 0
	for i in range(3, b.size(), 4):
		if b[i] >= 16 or b[i] == 5:
			n += 1
	return Vector2i(n, b.size() / 4)


## The 3D brushes: a ball carved is a ball of air in the world, all of it; a
## ball filled is rock again; a biome painted at a depth it never has.
func _digs(pv: WorldPreview, gen: Dictionary, at: Vector2i, ground: float) -> void:
	var mid := ground - 30.0
	var carve := {"op": "carve", "r": 6.0, "pts": [at.x, at.y, mid]}
	var fill := {"op": "fill", "r": 6.0, "pts": [at.x, at.y, mid]}
	_world(gen, {"tunnels": [carve]})
	var c := _ball(at, mid, 5.4)
	check("a carved ball is air all through (%d of %d cells)" % [c.x, c.y], c.x == c.y and c.y > 1000)
	_world(gen, {"tunnels": [carve, fill]})
	c = _ball(at, mid, 5.4)
	check("filled again it is rock (%d of %d cells air)" % [c.x, c.y], c.x == 0)
	_world(gen, {"tunnels": [fill, carve]})
	check("the later one wins", _ball(at, mid, 5.4).x > 1000)
	pv.set_lists({"tunnels": [{"op": "biome", "r": 12.0, "pts": [at.x, at.y, mid], "biome": "Deep Dark"}]})
	check("a biome painted in 3D holds at any depth", (pv.column(at.x, at.y).cave_biomes as Array).has(
			BrickTerrain.cave_biome_names().find("Deep Dark")))
	_world(gen, {})


func _ball(at: Vector2i, y_m: float, r: float) -> Vector2i:
	var n := Vector2i.ZERO
	for dx in range(-16, 17):
		for dz in range(-16, 17):
			for dy in range(-14, 15):
				var yb := floori(y_m / 0.42) + dy
				var p := Vector3((dx + 0.5) * S, (yb + 0.5) * 0.42 - y_m, (dz + 0.5) * S)
				if p.length() < r:
					n.y += 1
					n.x += int(BrickTerrain.solid_at(at.x + dx, yb * 3 + 1, at.y + dz) == 0)
	return n


func _rivers(pv: WorldPreview, gen: Dictionary, at: Vector2i) -> void:
	# Downhill from `at`: walk to lower ground, a river along the way.
	var pts := [at.x, at.y]
	var p := at
	for n in 14:
		var best := p
		var bh := 1e9
		for a in 16:
			var q := p + Vector2i(int(120 * cos(a * TAU / 16)), int(120 * sin(a * TAU / 16)))
			var seen := false
			for k in range(0, pts.size(), 2):
				seen = seen or Vector2(pts[k], pts[k + 1]).distance_to(Vector2(q)) < 100
			var h: float = pv.column(q.x, q.y).height_m
			if not seen and h < bh:
				bh = h
				best = q
		p = best
		pts.append_array([p.x, p.y])
		if bh < 0.0:
			break
	var d := {"rivers": [{"pts": pts, "width": 8.0}]}
	_world(gen, d)
	pv.set_lists(d)
	var wet := 0
	var spill := 0
	var levels: Array = []
	for k in range(0, pts.size() - 2, 2):
		var a := Vector2(pts[k], pts[k + 1])
		var b := Vector2(pts[k + 2], pts[k + 3])
		for s in 8:
			var c := Vector2i(a.lerp(b, s / 8.0))
			# (the meanders move it by some metres: the nearest channel)
			for o in 40:
				var q := c + Vector2i(int(o * 2 * cos(o * 1.3)), int(o * 2 * sin(o * 1.3)))
				var lv := BrickTerrain.river_at(q.x, q.y)
				if lv > -100000:
					wet += 1
					levels.append(lv)
					for n in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
						var w: Vector2i = q + n
						if BrickTerrain.river_at(w.x, w.y) < -100000 and floori(BrickTerrain.surface_plate(w.x, w.y) / 3.0) < lv:
							spill += 1
					break
	check("a drawn river has water along it (%d of %d spots)" % [wet, (pts.size() / 2 - 1) * 8], wet >= (pts.size() / 2 - 1) * 6)
	check("it runs down to its mouth (level %s -> %s)" % [levels.front() if levels else "-", levels.back() if levels else "-"],
			not levels.is_empty() and levels.back() <= levels.front())
	check("its water is held beside (%d open sides of %d)" % [spill, wet * 4], spill <= wet / 4)
	var dry := {"rivers": [{"pts": pts, "width": 8.0}], "features": []}
	dry.features.append({"kind": "raise", "x": pts[2], "z": pts[3], "r": 40.0, "amount": 30.0, "soft": 0.5})
	_world(gen, dry)
	var lv2 := BrickTerrain.river_at(pts[2], pts[3])
	print("[design] a hill over the river: level there %s" % lv2)
	# the generator's own rivers taken away
	_world(gen, {})
	var spot := Vector2i(1 << 30, 0)
	for r in range(0, 9000, 60):
		for a in 24:
			var q := Vector2i(int(r * cos(a * TAU / 24)), int(r * sin(a * TAU / 24)))
			if spot.x == 1 << 30 and BrickTerrain.river_kind(q.x, q.y) == 1:
				spot = q
	if spot.x != 1 << 30:
		_world(gen, {"features": [{"kind": "no_river", "x": spot.x, "z": spot.y, "r": 200.0}]})
		check("a river taken away at %s is gone" % spot, BrickTerrain.river_kind(spot.x, spot.y) != 1)
	_world(gen, {})


func _rough(pv: WorldPreview, at: Vector2i) -> float:
	var t := pv.tops(at.x - 100, at.y - 100, 8, 26, 26)
	var a := 0.0
	for j in 26:
		for i in 25:
			a += absf(t[j * 26 + i + 1] - t[j * 26 + i])
	return a


func _brushes(pv: WorldPreview, gen: Dictionary, at: Vector2i) -> void:
	pv.set_lists({"features": [{"kind": "raise", "x": at.x, "z": at.y, "r": 50.0, "amount": 40.0, "rough": 1.0, "salt": 7}]})
	var base := hash(pv.tops(at.x - 100, at.y - 100, 8, 26, 26))
	var r0 := _rough(pv, at)
	var id := pv.keep_tiles()
	for i in 4:
		pv.brush(WorldPreview.SMOOTH, at.x, at.y, 60.0, 0.5, 1.0, -1)
	var r1 := _rough(pv, at)
	check("smoothing smooths a ragged mountain (%d -> %d)" % [r0, r1], r1 < r0 * 0.85)
	pv.brush(WorldPreview.BIOME, at.x + 40, at.y, 20.0, 0.5, 0.0, BrickTerrain.biome_names().find("Jungle"))
	check("the biome brush paints", BrickTerrain.biome_names()[pv.column(at.x + 40, at.y).biome] == "Jungle")
	var tiles := pv.get_tiles()
	var was := hash(pv.tops(at.x - 100, at.y - 100, 8, 26, 26))
	var back: Dictionary = bytes_to_var(var_to_bytes({"tiles": tiles, "features": [{"kind": "raise", "x": at.x, "z": at.y,
			"r": 50.0, "amount": 40.0, "rough": 1.0, "salt": 7}]}))
	var pv3 := WorldPreview.new()
	pv3.set_world(SEED, gen, back)
	check("brushed ground survives saving (%d tiles)" % tiles.size(), hash(pv3.tops(at.x - 100, at.y - 100, 8, 26, 26)) == was)
	pv.restore_tiles(id)
	check("undo brings the ground back", hash(pv.tops(at.x - 100, at.y - 100, 8, 26, 26)) == base)


func _trails(pv: WorldPreview, gen: Dictionary, at: Vector2i) -> void:
	pv.set_world(SEED, gen, {})
	var to := _land(pv, at + Vector2i(900, 300))
	var t0 := Time.get_ticks_usec()
	var r := pv.route(at, 10, to, 10, [])
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	var pts: PackedInt32Array = r.pts
	check("a way from %s to %s (%d points, %.0f ms)%s" % [at, to, pts.size() / 2, ms, "" if r.ok else ": " + str(r.why)], bool(r.ok))
	var prof := pv.trail_profile(pts)
	print("[design] trail %.0f m, steepest %.2f, %d fords, %d bad points" % [prof.length_m, prof.grade, prof.fords, prof.bad.size()])
	check("no steeper than its rule", float(prof.grade) <= 0.37)
	var trail := {"pts": Array(pts), "h": Array(prof.h), "width": 3.0}
	_world(gen, {"trails": [trail]})
	var nav := TerrainNav.new()
	var on := 0
	var bad := 0
	var hops := 0
	for i in range(0, pts.size() / 2 - 1, 8):
		var j := mini(i + 8, pts.size() / 2 - 1)
		if BrickTerrain.trail_at(pts[i * 2], pts[i * 2 + 1]):
			on += 1
		var a := nav.stand_near(_feet(pts[i * 2], pts[i * 2 + 1]), MobZombie.BODY, 4)
		var b := nav.stand_near(_feet(pts[j * 2], pts[j * 2 + 1]), MobZombie.BODY, 4)
		hops += 1
		if a == Vector3.INF or b == Vector3.INF or not bool(nav.find_path(a, b, MobZombie.BODY, 8000).get("reached", false)):
			bad += 1
			print("[design]   blocked between %s and %s" % [a, b])
	check("the trail is laid (%d of %d spots)" % [on, hops], on >= hops - 1)
	check("a walker gets along it on the real blocks (%d of %d hops blocked)" % [bad, hops], bad == 0)
	# round a lake, not through it
	pv.set_lists({})
	var lake := Vector2i(1 << 30, 0)
	for r2 in range(0, 9000, 150):
		for a2 in 24:
			var q := Vector2i(int(r2 * cos(a2 * TAU / 24)), int(r2 * sin(a2 * TAU / 24)))
			if lake.x == 1 << 30 and pv.wet(q.x, q.y, 1, 1, 1) and pv.wet(q.x - 80, q.y, 80, 3, 1) and pv.wet(q.x, q.y - 80, 1, 1, 1) \
					and pv.wet(q.x, q.y + 80, 1, 1, 1) and pv.wet(q.x - 80, q.y, 1, 1, 1) and pv.wet(q.x + 80, q.y, 1, 1, 1):
				lake = q
	if lake.x != 1 << 30:
		var e1 := lake
		var e2 := lake
		while pv.wet(e1.x, e1.y, 1, 1, 1):
			e1.x -= 20
		while pv.wet(e2.x, e2.y, 1, 1, 1):
			e2.x += 20
		var way: Dictionary = pv.route(e1 - Vector2i(60, 0), 20, e2 + Vector2i(60, 0), 20, [])
		var deep := 0
		for i in range(0, way.pts.size(), 2):
			deep += int(pv.wet(way.pts[i], way.pts[i + 1], 1, 1, 1))
		check("a way across the lake at %s goes round it (%d of %d points in water; %s)" % [lake, deep, way.pts.size() / 2,
				"arrives" if way.ok else str(way.why)], deep <= 6)
	pv.set_lists({"trails": [trail]})
	# the profile must not come from the trail's own bed
	var again := pv.trail_profile(pts)
	check("a laid trail measures the same again", again.h == prof.h)
	_world(gen, {})


func _feet(x: int, z: int) -> Vector3:
	return Vector3((x + 0.5) * S, (BrickTerrain.surface_plate(x, z) + 1) * 0.14, (z + 0.5) * S)


func _cost(pv: WorldPreview, at: Vector2i) -> void:
	pv.set_lists({"features": [{"kind": "raise", "x": at.x, "z": at.y, "r": 100.0, "amount": 20.0}]})
	var t := Time.get_ticks_usec()
	pv.map(at.x, at.y, 256, 256, 24, 0, 0.0)
	print("[design] map after a change, 256 px at 24 studs: %.0f ms" % ((Time.get_ticks_usec() - t) / 1000.0))
	for r in [20.0, 100.0, 400.0]:
		t = Time.get_ticks_usec()
		pv.brush(WorldPreview.RAISE, at.x, at.y, r, 0.5, 1.0, -1)
		var a := (Time.get_ticks_usec() - t) / 1000.0
		t = Time.get_ticks_usec()
		pv.brush(WorldPreview.SMOOTH, at.x, at.y, r, 0.5, 1.0, -1)
		print("[design] a dab %d m: raise %.1f ms, smooth %.1f ms" % [r, a, (Time.get_ticks_usec() - t) / 1000.0])
	t = Time.get_ticks_usec()
	pv.block(at.x - 512, at.y - 512, 8, 128, 90, 4, 96, 0, 128)
	print("[design] the 3D view's block, 128 x 128 x 96, one thread: %.0f ms" % ((Time.get_ticks_usec() - t) / 1000.0))
