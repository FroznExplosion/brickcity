extends SceneTree
## CAN THE PLAYER WALK THE CAVES (Docs/TerrainGen2.md 30). Headless; numbers,
## not checks.
##
##   Godot --headless --path . --script res://tools/probes/cave_walk_probe.gd [-- --set=key:value ...]
##
## The default world's settings with the game's ground bricks (the pattern
## library, the brick-jagged caves), as the mine world's. Three places, a
## box of SIZE x SIZE studs from 3 to DEPTH bricks under the middle column's
## top. A cell is a stud x a brick, air when its three plates are. Under
## each column's top only (caves, not the open air):
##   * cave air: the share of the box's cells.
##   * the body: the walker is 4 bricks tall and 0.7 m (2 studs) wide. A
##     STANDING SPOT is 2 x 2 studs x 4 bricks of air over ground (rock
##     under at least one of its four columns). "fits" is the share of the
##     cave air some standing spot covers (the rest is too low or narrow to
##     stand in); "roomy" the same for 3 x 3 studs x 5 bricks (room to turn
##     and jump).
##   * walks: standing spots joined to their 4 neighbours a stud over within
##     a brick up or down. The share of spots in walks of 1 m^2 or less
##     (a pocket), up to 10 m^2, and over 10 m^2, and the biggest (m^2 of
##     floor, a spot is a stud squared).
## `--set=cheese:0` and so on: a generator parameter for this run (several
## allowed), to see each cave family alone.
## `--preset=Smooth`: that world's settings. `--more=N`: N places more, spread
## round the spawn (big caves: three places are too few to tell by).
## `--no-fit`: the noise caves without the pattern bricks (no jagged caves).

const Presets = preload("res://scripts/terrain/worldgen_presets.gd")
const PLACES := [Vector2i(56 * 32, 41 * 32), Vector2i(20 * 32, -58 * 32), Vector2i(-700, 300)]
const SIZE := 80
const DEPTH := 64
const STUD_M := 0.35

var _air := PackedByteArray()
var _under := PackedByteArray()
var _y0 := 0


func _initialize() -> void:
	var s: Dictionary = Presets.load_settings("res://content/base/worldgen/default.json")
	var places: Array = PLACES.duplicate()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--preset="):
			for q in Presets.list():
				if str(q.name) == a.get_slice("=", 1):
					s = Presets.load_settings(q.path)
		elif a.begins_with("--more="):
			for k in int(a.get_slice("=", 1)):
				var at := Vector2.from_angle(k * 2.4) * 160.0 * sqrt(k + 1.0)
				places.append(Vector2i(at))
	BrickTerrain.set_flat_mode(false)
	BrickTerrain.clear_terrain_edits()
	BrickTerrain.configure(int(s.seed))
	BrickTerrain.set_generator(1)
	BrickTerrain.set_deep_tier(true)
	BrickTerrain.reset_gen_params()
	var gen: Dictionary = (s.gen as Dictionary).duplicate(true)
	var sets := []
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--set="):
			var kv := a.substr(6).split(":")
			gen[kv[0]] = float(kv[1])
			sets.append(a.substr(6))
	BrickTerrain.set_gen_params(gen)
	var fit := not ("--no-fit" in OS.get_cmdline_user_args())
	if fit:
		TerrainFit.configure((s.bricks as Dictionary).merged(Presets.fit_top_flag(), true))
		TerrainFit.set_enabled(true)
	var p: Dictionary = BrickTerrain.get_gen_params()
	print("[cave-walk] %s; spaghetti %.2f width %.2f size %.0f m, noodles %.2f, cheese %.2f size %.0f m from %.0f m; %s" % [
			("pattern bricks, jagged caves %s" % TerrainFit.get_configured().get("jagged_caves")) if fit else "noise caves", p.get("spaghetti", 0.0), p.get("spaghetti_width", 0.0),
			p.get("spaghetti_size_m", 0.0), p.get("noodles", 0.0), p.get("cheese", 0.0), p.get("cheese_size_m", 0.0),
			p.get("cheese_from_m", 0.0), sets])
	var t0 := Time.get_ticks_msec()
	var tot := {"cells": 0, "air": 0, "fits": 0, "roomy": 0, "spots": 0, "pocket": 0, "mid": 0, "big": 0}
	var biggest := 0
	for pl: Vector2i in places:
		var r := _place(pl)
		for k in tot:
			tot[k] += int(r[k])
		biggest = maxi(biggest, int(r.biggest))
		_line("%s" % pl, r, int(r.biggest))
	_line("all", tot, biggest)
	print("[cave-walk] %d ms" % (Time.get_ticks_msec() - t0))
	quit(0)


func _line(what: String, r: Dictionary, biggest: int) -> void:
	var air := maxi(int(r.air), 1)
	var sp := maxi(int(r.spots), 1)
	print("[cave-walk] %-14s cave air %4.1f%%, fits %4.1f%%, roomy %4.1f%%; %6d spots: pockets %4.1f%%, to 10 m2 %4.1f%%, over 10 m2 %4.1f%%; biggest %.0f m2" % [
			what, 100.0 * int(r.air) / maxi(int(r.cells), 1), 100.0 * int(r.fits) / air, 100.0 * int(r.roomy) / air,
			int(r.spots), 100.0 * int(r.pocket) / sp, 100.0 * int(r.mid) / sp, 100.0 * int(r.big) / sp,
			biggest * STUD_M * STUD_M])


func _i(x: int, y: int, z: int) -> int:
	return (y * SIZE + z) * SIZE + x


func _place(pl: Vector2i) -> Dictionary:
	var top0 := floori(float(BrickTerrain.surface_plate(pl.x + SIZE / 2, pl.y + SIZE / 2)) / 3.0)
	_y0 = top0 - DEPTH
	var ny := DEPTH - 3
	_air.resize(SIZE * SIZE * ny)
	_under.resize(SIZE * SIZE * ny)
	var cells := 0
	var air := 0
	for z in SIZE:
		for x in SIZE:
			var gx := pl.x + x
			var gz := pl.y + z
			var top := floori(float(BrickTerrain.surface_plate(gx, gz)) / 3.0)
			for y in ny:
				var yb := _y0 + y
				var i := _i(x, y, z)
				var u := 1 if yb < top else 0
				var a := 1
				for q in 3:
					if BrickTerrain.solid_at(gx, yb * 3 + q, gz) != 0:
						a = 0
						break
				_air[i] = a
				_under[i] = u
				if u == 1:
					cells += 1
					air += a
	var fits := _cover(2, 4, ny)
	var roomy := _cover(3, 5, ny)
	# Standing spots (2 x 2 x 4 over ground), and their walks.
	var spot := {}
	for y in range(1, ny - 4):
		for z in SIZE - 1:
			for x in SIZE - 1:
				if _box(x, y, z, 2, 4) and _ground_under(x, y, z):
					spot[Vector3i(x, y, z)] = true
	var seen := {}
	var r := {"cells": cells, "air": air, "fits": fits, "roomy": roomy, "spots": spot.size(), "pocket": 0, "mid": 0, "big": 0, "biggest": 0}
	for s0: Vector3i in spot:
		if seen.has(s0):
			continue
		var stack := [s0]
		seen[s0] = true
		var n := 0
		while not stack.is_empty():
			var c: Vector3i = stack.pop_back()
			n += 1
			for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				for dy in [0, 1, -1]:
					var q := Vector3i(c.x + d.x, c.y + dy, c.z + d.y)
					if spot.has(q) and not seen.has(q):
						seen[q] = true
						stack.append(q)
		var m2 := n * STUD_M * STUD_M
		if m2 <= 1.0:
			r.pocket += n
		elif m2 <= 10.0:
			r.mid += n
		else:
			r.big += n
		r.biggest = maxi(int(r.biggest), n)
	return r


## A w x w studs x h bricks box of air under the tops at (x, y, z).
func _box(x: int, y: int, z: int, w: int, h: int) -> bool:
	for yy in range(y, y + h):
		for zz in range(z, z + w):
			for xx in range(x, x + w):
				var i := _i(xx, yy, zz)
				if _air[i] == 0 or _under[i] == 0:
					return false
	return true


func _ground_under(x: int, y: int, z: int) -> bool:
	for zz in range(z, z + 2):
		for xx in range(x, x + 2):
			if _air[_i(xx, y - 1, zz)] == 0:
				return true
	return false


## Cave air cells some w x w x h box of air covers.
func _cover(w: int, h: int, ny: int) -> int:
	var cov := PackedByteArray()
	cov.resize(_air.size())
	for y in range(0, ny - h + 1):
		for z in SIZE - w + 1:
			for x in SIZE - w + 1:
				if _box(x, y, z, w, h):
					for yy in range(y, y + h):
						for zz in range(z, z + w):
							for xx in range(x, x + w):
								cov[_i(xx, yy, zz)] = 1
	var n := 0
	for i in cov.size():
		if cov[i] == 1:
			n += 1
	return n
