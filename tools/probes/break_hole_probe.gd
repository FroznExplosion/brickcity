extends SceneTree

## A BROKEN BRICK LEAVES A CLEAN HOLE (the user, 2027-01-01: "i broke a 2x4
## brick but inside of it was a few 1x1 tiles"; and 2026-12-31: bricks act as
## bricks, and do not change because the brick next to them is deleted).
##
##     godot --headless --path . --script res://tools/probes/break_hole_probe.gd [-- --preset=Default]
##
## The mine world's own settings (the preset's, the pattern library on). One
## drawn brick after another is broken, the tile baked after each:
##
##   * whole: the cells a break clears are the brick that was drawn.
##   * empty: no brick of the next bake, no laid plate or tile, no piece of
##     the detail layer, no rock or tuft is where the broken brick was.
##   * neighbours: every other brick drawn before is drawn after, the same box
##     and none loses its studs (one uncovered may show its own).
##   * under and beside it: the bricks round the hole are still the same
##     bricks (the cells a break of them would clear), buried ones too.

const Presets := preload("res://scripts/terrain/worldgen_presets.gd")
const STRIDE := 17
const TILE := 32
const EPS := 0.01
const THINGS := ["slopes", "slopes_long", "slopes_curved", "slope_corners_in", "slope_corners_out",
		"detail_tiles", "spikes", "slopes_tall2", "slopes_tall3", "shore_tiles", "shore_plates",
		"round_plates", "tufts", "pebbles"]

var failures := 0
var stud := 0.0
var plate := 0.0
var breaks := 0
var not_whole := 0
var filled := 0
var filled_things := 0
var changed := 0
var restudded := 0
var recut := 0
var looked := 0
var said := {}


func _initialize() -> void:
	var which := "Smooth"
	var per_tile := 40
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--preset="):
			which = a.get_slice("=", 1)
		elif a.begins_with("--breaks="):
			per_tile = int(a.get_slice("=", 1))
	var path := ""
	for p in Presets.list():
		if bool(p.builtin) and str(p.name) == which:
			path = p.path
	var s: Dictionary = Presets.load_settings(path)
	BrickTerrain.set_flat_mode(false)
	BrickTerrain.set_smooth_terrain(false)
	BrickTerrain.set_plate_steps(false)
	BrickTerrain.set_slope_pieces(false)
	BrickTerrain.set_edge_slopes(true)
	BrickTerrain.set_calm_ground(true)
	BrickTerrain.set_bond_top(true)
	BrickTerrain.set_coarse_smooth_step(0)
	BrickTerrain.set_sky_light(true)
	BrickTerrain.clear_terrain_edits()
	BrickTerrain.configure(int(s.seed))
	BrickTerrain.set_generator(1)
	BrickTerrain.set_deep_tier(true)
	BrickTerrain.set_skin_depth(5.0)
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_gen_params(s.gen)
	BrickTerrain.set_surface_slopes(bool(s.get("slopes", true)))
	TerrainFit.configure(s.bricks)
	TerrainFit.set_enabled(true)
	stud = BrickWorld.get_stud_metres()
	plate = BrickWorld.get_plate_metres()
	var t0 := Time.get_ticks_msec()
	# The spawn's tiles, and some further out (other ground, other biomes).
	var tiles: Array[Vector2i] = [Vector2i(0, 0), Vector2i(-1, -1), Vector2i(1, 0), Vector2i(0, -2),
			Vector2i(24, -18), Vector2i(-31, 12), Vector2i(-57, 40), Vector2i(70, 66)]
	for t in tiles:
		_tile(t, per_tile)
	_expect(breaks > per_tile * 4, "bricks broken: %d on %d tiles of '%s' (%d ms)" % [breaks, tiles.size(), which,
			Time.get_ticks_msec() - t0])
	_expect(not_whole == 0, "whole: each break cleared the brick drawn (%d did not)" % not_whole)
	_expect(filled == 0, "empty: no brick, plate or tile where the broken one was (%d holes had some)" % filled)
	_expect(filled_things == 0, "empty: no detail piece, rock or tuft there (%d holes had some)" % filled_things)
	_expect(changed == 0, "neighbours: no other drawn brick changed (%d did)" % changed)
	_expect(restudded == 0, "neighbours: none lost its studs (%d did)" % restudded)
	_expect(recut == 0, "round the hole: the same bricks as before (%d of %d were cut anew)" % [recut, looked])
	TerrainFit.set_enabled(false)
	print("[hole] %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures > 0 else 0)


func _expect(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
	print("[hole] %s  %s" % ["ok  " if ok else "FAIL", what])


## The first few of each kind of failure, in words.
func _say(kind: String, what: String) -> void:
	said[kind] = int(said.get(kind, 0)) + 1
	if said[kind] <= 6:
		print("[hole]   %s: %s" % [kind, what])


## Box in plate cells (lo, hi) of every brick a bake lists -> studded.
func _bricks(d: Dictionary) -> Dictionary:
	var out := {}
	var b: PackedFloat32Array = d.get("overlay_bricks", PackedFloat32Array())
	for i in range(0, b.size(), STRIDE):
		var lo := Vector3i(roundi(b[i] / stud), roundi(b[i + 1] / plate), roundi(b[i + 2] / stud))
		var hi := Vector3i(roundi(b[i + 3] / stud), roundi(b[i + 4] / plate), roundi(b[i + 5] / stud))
		out[AABB(Vector3(lo), Vector3(hi - lo))] = b[i + 10] > 0.5
	return out


## The cells of the brick at a cell, as one value to compare (sorted runs).
func _brick_at(c: Vector3i) -> Array:
	var r: PackedInt32Array = BrickTerrain.find_brick_cell(c).runs
	var l := []
	for i in range(0, r.size(), 4):
		l.append([r[i], r[i + 1], r[i + 2], r[i + 3]])
	l.sort()
	return l


func _tile(t: Vector2i, n: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(t)
	var org := Vector3(t.x * TILE * stud, 0.0, t.y * TILE * stud)
	var was := _bricks(BrickTerrain.build_tile(t.x, t.y))
	for k in n:
		var keys := was.keys()
		var pick := AABB()
		var cell := Vector3i.ZERO
		for tries in 200:
			pick = keys[rng.randi() % keys.size()]
			cell = Vector3i(pick.position) + Vector3i(int(pick.size.x) >> 1, 0, int(pick.size.z) >> 1)
			var inside := pick.position.x >= t.x * TILE + 1 and pick.end.x <= (t.x + 1) * TILE - 1 \
					and pick.position.z >= t.y * TILE + 1 and pick.end.z <= (t.y + 1) * TILE - 1
			if inside and BrickTerrain.solid_at(cell.x, cell.y, cell.z) > 1:
				break
			cell = Vector3i(0, -99999, 0)
		if cell.y == -99999:
			return
		var runs: PackedInt32Array = BrickTerrain.find_brick_cell(cell).runs
		if runs.is_empty():
			continue
		breaks += 1
		# The cells cleared: their box, and a set to look things up in.
		var gone := {}
		var box := AABB(Vector3(runs[0], runs[2], runs[1]), Vector3.ZERO)
		for i in range(0, runs.size(), 4):
			box = box.expand(Vector3(runs[i], runs[i + 2], runs[i + 1]))
			box = box.expand(Vector3(runs[i] + 1, runs[i + 3] + 1, runs[i + 1] + 1))
			for y in range(runs[i + 2], runs[i + 3] + 1):
				gone[Vector3i(runs[i], y, runs[i + 1])] = true
		if box.position.x != pick.position.x or box.position.z != pick.position.z or box.size.x != pick.size.x \
				or box.size.z != pick.size.z or box.position.y > pick.position.y:
			not_whole += 1
			_say("not whole", "drawn %s, cleared %s" % [pick, box])
		# The bricks round it before.
		var round := {}
		for c: Vector3i in gone:
			for dir: Vector3i in [Vector3i.DOWN, Vector3i.LEFT, Vector3i.RIGHT, Vector3i.FORWARD, Vector3i.BACK]:
				var q := c + dir
				if not gone.has(q) and not round.has(q) and BrickTerrain.solid_at(q.x, q.y, q.z) > 1:
					round[q] = _brick_at(q)
		BrickTerrain.clear_runs(runs)
		var d: Dictionary = BrickTerrain.build_tile(t.x, t.y)
		var now := _bricks(d)
		var hole := AABB(box.position, box.size)
		# Its own laid plate goes with it: one plate more.
		var lid := AABB(box.position, box.size + Vector3.UP)
		for b: AABB in now:
			if b.intersects(hole.grow(-EPS)) and _holds(b, gone):
				filled += 1
				_say("in the hole", "%s in %s" % [b, box])
				break
		for b: AABB in was:
			if b.intersects(lid.grow(-EPS)) and (_holds(b, gone) or b.size.y == 1.0):
				continue
			if not now.has(b):
				# Still that brick, its faces now drawn by the deep tier (the
				# tile's floor moved) or by nothing: not cut.
				var c := Vector3i(b.position)
				if _brick_at(c).size() == int(b.size.x * b.size.z):
					continue
				changed += 1
				_say("gone", "%s beside %s" % [b, box])
			elif now[b] != was[b] and was[b]:
				restudded += 1
				_say("studs", "%s beside %s, studs %s -> %s" % [b, box, was[b], now[b]])
		var ss := int(d.get("stud_stride", 16))
		var found := ""
		for key: String in THINGS:
			var step: int = 16 if key in ["tufts", "pebbles"] else ss
			var buf: PackedFloat32Array = d.get(key, PackedFloat32Array())
			for i in range(0, buf.size(), step):
				var at := Vector3(buf[i + 3], buf[i + 7], buf[i + 11]) + org
				at += (Vector3(buf[i], buf[i + 4], buf[i + 8]) + Vector3(buf[i + 2], buf[i + 6], buf[i + 10])).limit_length(0.02)
				if gone.has(Vector3i(floori(at.x / stud), floori(at.y / plate + 0.05), floori(at.z / stud))):
					found = key
		if found != "":
			filled_things += 1
			_say("thing", "%s in %s" % [found, box])
		for q: Vector3i in round:
			looked += 1
			var then := _brick_at(q)
			if then != round[q]:
				recut += 1
				_say("recut", "%s: %d columns %s -> %d %s" % [q, round[q].size(), round[q].slice(0, 2),
						then.size(), then.slice(0, 2)])
		was = now


## Any cell of the cleared ones in this box.
func _holds(b: AABB, gone: Dictionary) -> bool:
	for c: Vector3i in gone:
		if b.has_point(Vector3(c) + Vector3.ONE * 0.5):
			return true
	return false
