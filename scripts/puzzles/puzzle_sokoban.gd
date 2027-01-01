class_name PuzzleSokoban
extends RefCounted
## SOKOBAN (Docs/MinePuzzles.md 4.9, 21): push the stone crates onto the gold
## squares. A 6 x 6 grid of 3-stud cells inside a wall three bricks tall, an
## ENTRANCE gap in its near side (by the solve brick), inner walls of whole
## cells, the targets inlaid in the floor in gold.
##
##   crate   a device (`sokoban_crate`, 2 x 2 studs, three bricks tall: too tall
##           to jump or step onto, 4.9's numbers), standing in a cell's near
##           corner so the 1-stud gaps between crates and walls keep a player
##           (1.5 studs across) out. RMB pushes it one cell, ONLY from the cell
##           right behind it (Sokoban's rule: you push along the line you stand
##           on). It cannot be pulled (the user, 2026-12-12: no pull).
##   shut in a push is refused if afterwards the player could no longer walk
##           back to the entrance ("[it would shut you in]"): no one is ever
##           walled into the board. The table's answers keep the same rule.
##   check   every target holds a crate, read from the model (`s.data.crates`).
##
## The levels come from a table (`content/base/puzzles/sokoban_levels.json`,
## written by tools/make/make_sokoban.gd), each graded by the fewest pushes
## with these rules and carrying its answer, so play never runs a solver
## (solvable by construction, 2.4). The seed picks a level of its grade and
## may mirror it.
##
## The rules below work on cell numbers (j * N + i; i across the site, j
## forward) and are shared by the game, the table maker and the probe.
##
## Reaches the world only through `w` (the wiring, untyped: MinePuzzles.md 11).

const KINDS := ["sokoban"]
const N := 6
## Studs in a cell.
const SQ := 3
## Plates a crate and a wall stand: three bricks.
const TALL := 9
const ITEM := &"sokoban_crate"
## Difficulty -> the fewest pushes a level of it needs: [least, most].
const GRADES := [[4, 9], [10, 17], [18, 999]]
const TABLE := "puzzles/sokoban_levels.json"
## The four ways: +i, -i, +j, -j.
const DIRS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
const COLOUR := Color(0.47, 0.42, 0.36)

static var _table: Array = []


static func is_kind(kind: String) -> bool:
	return KINDS.has(kind)


# --- the rules, on cell numbers ----------------------------------------------------

static func cell(i: int, j: int) -> int:
	return j * N + i


static func step(c: int, d: int) -> int:
	## The cell beside `c` the way `d`, or -1 off the board.
	var i := c % N + DIRS[d].x
	@warning_ignore("integer_division")
	var j := c / N + DIRS[d].y
	if i < 0 or j < 0 or i >= N or j >= N:
		return -1
	return j * N + i


static func mask(cells: Array) -> int:
	var m := 0
	for c in cells:
		m |= 1 << int(c)
	return m


## The cells reachable on foot from `from` over the free cells `free`
## (bit c set: cell c is free), as a mask. 0 if `from` is not free.
static func region(free: int, from: int) -> int:
	if from < 0 or not (free >> from) & 1:
		return 0
	var col0 := 0
	var col5 := 0
	for j in N:
		col0 |= 1 << (j * N)
		col5 |= 1 << (j * N + N - 1)
	var r := 1 << from
	var g := 0
	while g != r:
		g = r
		r = (r | ((r << 1) & ~col0) | ((r >> 1) & ~col5) | (r << N) | (r >> N)) & free
	return r


## The free cells: not a wall, not a crate.
static func free_of(walls: int, crates: int) -> int:
	return ((1 << (N * N)) - 1) & ~walls & ~crates


## Why crate `k` cannot be pushed the way `d` ("" : it can): "behind" (the
## cell behind it is not where the player can stand), "blocked" (a wall, a
## crate or the board's edge ahead), "shut" (it would cut the player off from
## the entrance).
static func why_not(walls: int, crates: Array, entrance: int, k: int, d: int) -> String:
	var c := int(crates[k])
	var back := step(c, d ^ 1)
	var to := step(c, d)
	var cm := mask(crates)
	var reach := region(free_of(walls, cm), entrance)
	if back < 0 or not (reach >> back) & 1:
		return "behind"
	if to < 0 or (walls >> to) & 1 or (cm >> to) & 1:
		return "blocked"
	var after := (cm & ~(1 << c)) | (1 << to)
	if not (region(free_of(walls, after), entrance) >> c) & 1:
		return "shut"
	return ""


static func pushed(crates: Array, k: int, d: int) -> Array:
	var out := crates.duplicate()
	out[k] = step(int(crates[k]), d)
	return out


static func solved(crates: Array, targets: Array) -> bool:
	return mask(crates) == mask(targets)


## Play `moves` ([crate, way] each) from `crates`; [] if one is not legal.
static func play(walls: int, crates: Array, entrance: int, moves: Array) -> Array:
	var b := crates
	for m in moves:
		if why_not(walls, b, entrance, int(m[0]), int(m[1])) != "":
			return []
		b = pushed(b, int(m[0]), int(m[1]))
	return b


## The fewest pushes that solve it, by a breadth-first search over the crates
## (the player always somewhere in the entrance's region); [] when it cannot
## be done or is done already.
static func solve(walls: int, crates: Array, targets: Array, entrance: int, limit := 200000) -> Array:
	if solved(crates, targets):
		return []
	var start := mask(crates)
	var prev := {start: null}
	var queue: Array = [crates]
	var head := 0
	while head < queue.size() and prev.size() < limit:
		var b: Array = queue[head]
		head += 1
		var code := mask(b)
		for k in b.size():
			for d in 4:
				if why_not(walls, b, entrance, k, d) != "":
					continue
				var nb := pushed(b, k, d)
				var nc := mask(nb)
				if prev.has(nc):
					continue
				prev[nc] = [code, k, d]
				if solved(nb, targets):
					var out := []
					var at = nc
					while prev[at] != null:
						out.push_front([int(prev[at][1]), int(prev[at][2])])
						at = prev[at][0]
					return out
				queue.append(nb)
	return []


## A level from the table as numbers: {walls (mask), crates, targets (cells),
## entrance (cell), solution, pushes}.
static func unpack(level: Dictionary) -> Dictionary:
	var cells := func(a: Array) -> Array: return a.map(func(q): return cell(int(q[0]), int(q[1])))
	return {"walls": mask(cells.call(level.walls)), "crates": cells.call(level.crates),
			"targets": cells.call(level.targets), "entrance": cell(int(level.entrance), 0),
			"solution": (level.solution as Array).duplicate(true), "pushes": int(level.pushes)}


## A level mirrored across (i -> N - 1 - i), its answer with it.
static func mirrored(level: Dictionary) -> Dictionary:
	var flip := func(a: Array) -> Array: return a.map(func(q): return [N - 1 - int(q[0]), int(q[1])])
	return {"walls": flip.call(level.walls), "crates": flip.call(level.crates), "targets": flip.call(level.targets),
			"entrance": N - 1 - int(level.entrance), "pushes": int(level.pushes),
			"solution": (level.solution as Array).map(func(m): return [int(m[0]), [1, 0, 2, 3][int(m[1])]])}


# --- the table -----------------------------------------------------------------

static func table() -> Array:
	if _table.is_empty():
		_table = _read_table(ContentPacks.resolve(TABLE))
	return _table


## Any thread.
static func _read_table(path: String) -> Array:
	var out: Array = []
	if path != "":
		var data = JSON.parse_string(FileAccess.get_file_as_string(path))
		if data is Dictionary:
			for b in data.get("levels", []):
				out.append(PuzzleSites._ints(b))
	return out


## Read already? If not, a worker reads it (PuzzleSites.prepare).
static func table_ready() -> bool:
	if not _table.is_empty():
		return true
	var got = GenWarm.take(TABLE)
	if got != null:
		_table = got
		return true   # (an empty one too: `make` says so)
	var path := ContentPacks.resolve(TABLE)
	GenWarm.ask(TABLE, func() -> Array: return _read_table(path))
	return false


## The levels of a difficulty (all of them when it has none).
static func graded(difficulty: int) -> Array:
	var g: Array = GRADES[clampi(difficulty, 0, GRADES.size() - 1)]
	var out := table().filter(func(b): return int(b.pushes) >= int(g[0]) and int(b.pushes) <= int(g[1]))
	return out if not out.is_empty() else table()


# --- the site -----------------------------------------------------------------

static func make(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var levels := graded(int(s.difficulty))
	if levels.is_empty():
		push_warning("PuzzleSokoban: no levels (%s)" % TABLE)
		return
	var pick: Dictionary = levels[rng.randi_range(0, levels.size() - 1)]
	if rng.randf() < 0.5:
		pick = mirrored(pick)
	var lv := unpack(pick)
	s.data = lv
	var mat := PuzzleSites.temple_material()
	# The ring: a stud wide, three bricks tall, the entrance left open.
	var last := PuzzleSites.SIZE - 1
	var e0 := 1 + (int(lv.entrance) % N) * SQ
	for sp in [[0, 0, e0 - 1, 0], [e0 + SQ, 0, last, 0], [0, last, last, last], [0, 1, 0, last - 1],
			[last, 1, last, last - 1]]:
		if int(sp[2]) < int(sp[0]):
			continue
		_wall(w, s, int(sp[0]), int(sp[1]), int(sp[2]), int(sp[3]), mat)
	# The inner walls: whole cells.
	for c in N * N:
		if (int(lv.walls) >> c) & 1:
			var u := 1 + (c % N) * SQ
			@warning_ignore("integer_division")
			var v := 1 + (c / N) * SQ
			_wall(w, s, u, v, u + SQ - 1, v + SQ - 1, mat)
	# The targets: gold inlaid in the floor's top plate, flush.
	var gold := PuzzleStatues._mat_named("gold ore")
	for c in lv.targets:
		var u := 1 + (int(c) % N) * SQ
		@warning_ignore("integer_division")
		var v := 1 + (int(c) / N) * SQ
		var a: Vector3i = PuzzleSites.at(w, s, u, v, -1)
		var b: Vector3i = PuzzleSites.at(w, s, u + SQ - 1, v + SQ - 1, -1)
		w._edited(w.lay_fn.call(PuzzleSites._min(a, b), PuzzleSites._max(a, b), gold))
	for k in (lv.crates as Array).size():
		var r := _rect(w, s, int(lv.crates[k]))
		PuzzleSites._put(w, s, PuzzleSlide.anchor(w, r[0], r[1], 0), ITEM, 0, 0, {"crate": k})


## A wall from stud (u0, v0) to (u1, v1), TALL plates from the floor's top,
## sealed with the floor (`made`).
static func _wall(w, s: Dictionary, u0: int, v0: int, u1: int, v1: int, mat: int) -> void:
	var a: Vector3i = PuzzleSites.at(w, s, u0, v0)
	var b: Vector3i = PuzzleSites.at(w, s, u1, v1, TALL - 1)
	var lo := PuzzleSites._min(a, b)
	var hi := PuzzleSites._max(a, b)
	s.made.append([lo, hi])
	w._edited(w.lay_fn.call(lo, hi, mat))


## A crate in cell `c`: [lo, hi] plate cells, its 2 x 2 studs in the cell's
## near-left corner, TALL plates.
static func _rect(w, s: Dictionary, c: int) -> Array:
	var u := 1 + (c % N) * SQ
	@warning_ignore("integer_division")
	var v := 1 + (c / N) * SQ
	var a: Vector3i = PuzzleSites.at(w, s, u, v)
	var b: Vector3i = PuzzleSites.at(w, s, u + 1, v + 1, TALL - 1)
	return [PuzzleSites._min(a, b), PuzzleSites._max(a, b)]


## The board cell under a point (terrain frame, metres), or -1 off the board.
static func cell_at(w, s: Dictionary, p: Vector3) -> int:
	var f := int(s.facing)
	var fwd: Vector3i = PuzzleSites.SIDES[f]
	var right: Vector3i = PuzzleSites.SIDES[w.right_of(f)]
	var rel := Vector3i(floori(p.x / float(w._stud)), 0, floori(p.z / float(w._stud))) - Vector3i(s.start)
	var u := rel.x * right.x + rel.z * right.z
	var v := rel.x * fwd.x + rel.z * fwd.z
	if u < 1 or v < 1 or u > N * SQ or v > N * SQ:
		return -1
	@warning_ignore("integer_division")
	return cell((u - 1) / SQ, (v - 1) / SQ)


## The device of crate `k`.
static func device_of(w, s: Dictionary, k: int) -> Vector3i:
	for c in s.devs:
		if w.devices.has(c) and int(w.devices[c].get("crate", -1)) == k:
			return c
	return Vector3i(1 << 30, 0, 0)


## RMB on a crate. In a site: pushed a cell away from the player, who must
## stand in the cell right behind it; never pulled. Alone (or its site
## solved): pushed a step away, as a pushable block, never pulled.
static func use(w, c: Vector3i, d: Dictionary, how: String) -> bool:
	if how == "turn":
		return false
	if how == "use2":
		PuzzleSites.say(w, "[it is too heavy to pull]")
		return false
	var s := PuzzleSites.site_of(w, c)
	if s.is_empty() or bool(s.solved) or not d.has("crate"):
		return PuzzleBlocks.use(w, c, d, how)
	var from := PuzzleBlocks._player(w)
	if from == Vector3.INF:
		return false
	var k := int(d.crate)
	var at := cell_at(w, s, from)
	var cc := int(s.data.crates[k])
	var way := -1
	for dd in 4:
		if step(cc, dd ^ 1) == at and at >= 0:
			way = dd
	if way < 0:
		PuzzleSites.say(w, "[push it from right behind]")
		return false
	return push(w, s, k, way)


## Crate `k` of site `s` pushed a cell the way `d`. True if it went.
static func push(w, s: Dictionary, k: int, d: int) -> bool:
	var why := why_not(int(s.data.walls), s.data.crates, int(s.data.entrance), k, d)
	if why == "shut":
		PuzzleSites.say(w, "[it would shut you in]")
		return false
	if why == "blocked":
		PuzzleSites.say(w, "[it will not budge]")
		return false
	var c := device_of(w, s, k)
	if not w.devices.has(c):
		return false
	var to := step(int(s.data.crates[k]), d)
	var r := _rect(w, s, to)
	var bodies: Array = w.bodies_fn.call() if w.bodies_fn.is_valid() else []
	if not PuzzleSlide._cells_clear(w, r[0], r[1], c, bodies):
		PuzzleSites.say(w, "[it will not budge]")   # a brick or someone in the way
		return false
	s.data.crates[k] = to
	PuzzleSites.relay(w, c, PuzzleSlide.anchor(w, r[0], r[1], 0), 0, true)
	PuzzleSites.say(w, "[stone grinds]")
	s.dirty = true
	s.moved = true
	return true


static func check(_w, s: Dictionary) -> bool:
	var crates: Array = s.data.get("crates", [])
	return not crates.is_empty() and solved(crates, s.data.targets)


static func solution(s: Dictionary) -> Array:
	return (s.data.get("solution", []) as Array).duplicate(true)


# --- the look -----------------------------------------------------------------

static func readout(s: Dictionary) -> Array[String]:
	var out: Array[String] = ["RMB from the cell right behind it: push it a cell; it cannot be pulled",
			"onto the gold squares"]
	if not s.is_empty() and s.data.has("pushes"):
		out.append("level of %d pushes" % int(s.data.pushes))
	return out
