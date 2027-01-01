class_name PuzzleCrateJam
extends RefCounted
## CRATE JAM (Docs/MinePuzzles.md 4.16, 21.5): a room puzzle where YOU are the
## key. A 6 x 6 floor of 5-stud squares inside the room's walls, jammed with
## long wooden crates as tall as you; an ENTRANCE gap in the near wall, an
## EXIT gap in the far one, its square inlaid in gold. Open a way on foot from
## the entrance to the exit and walk out.
##
##   crate    a device (`jam_crate` 5 x 10 studs, `jam_crate_long` 5 x 15, both
##            12 plates: four bricks, as tall as you), lying along a row or a
##            column. RMB from the square right behind one of its ends: it moves
##            a square away from you along its length (heavy: one square a push;
##            "as far as it goes" gave boards of at most 6 pushes, 21.5). From
##            anywhere else: "[push it from its end]". Never pulled.
##   shut     a push is refused if afterwards you could no longer walk back to
##            the entrance ("[it would shut you away from the entrance]"), so
##            the square you stand on is always the entrance's: the player's
##            place is no part of the puzzle's state, only the crates are.
##   on foot  where you may push from and whether the way is open are read
##            from the model (the entrance's region over the crates), never
##            from where you got to: climbing over the crates (they are a jump
##            high) reaches no square the puzzle counts.
##   solved   your feet at floor level on the exit square (or in its gap) while
##            the exit is in the entrance's region.
##
## The boards come from a table (`content/base/puzzles/crate_jam_boards.json`,
## written by tools/make/make_crate_jam.gd), each graded by the fewest pushes
## with these rules and carrying its answer, so play never runs a solver
## (solvable by construction, 2.4). The seed picks a board of its grade and
## may mirror it.
##
## Pieces are PuzzleSlide's [i, j, length, axis] (i across the site, j forward;
## axis 0 across, 1 forward; (i, j) the lowest square), on the same 6 x 6
## board, so its `reach`, `moved` and `occupancy` are shared.
##
## Reaches the world only through `w` (the wiring, untyped: MinePuzzles.md 11).

const KINDS := ["crate_jam"]
const N := 6
## Studs a square; the board's first stud (inside the 2-stud wall and a stud of
## margin).
const SQ := 5
const OFF := 3
## Plates a crate and the walls stand: four bricks.
const TALL := 12
const ITEMS := [&"jam_crate", &"jam_crate_long"]
## Each crate's length in squares (MineWiring.DEVICES: d = this * SQ, w = SQ).
const SQUARES := {&"jam_crate": 2, &"jam_crate_long": 3}
## Difficulty -> the fewest pushes a board of it needs: [least, most].
const GRADES := [[4, 5], [6, 7], [8, 999]]
const TABLE := "puzzles/crate_jam_boards.json"
const WOOD := [Color(0.56, 0.4, 0.24), Color(0.5, 0.34, 0.2), Color(0.62, 0.47, 0.3), Color(0.46, 0.33, 0.22)]
const CAP := Color(0.88, 0.8, 0.62)
## Feet within this of the floor's top: standing on the floor (not on a crate).
const FLOOR_M := 0.3

static var _table: Array = []


static func is_kind(kind: String) -> bool:
	return KINDS.has(kind)


static func is_crate(item: StringName) -> bool:
	return ITEMS.has(item)


# --- the rules, on squares (shared with the table maker and the probe) ---------

static func cell(i: int, j: int) -> int:
	return j * N + i


## The free squares: covered by no crate (bit j * N + i).
static func free_of(pieces: Array) -> int:
	return ((1 << (N * N)) - 1) & ~PuzzleSlide.occupancy(pieces)


## The squares walked to from the entrance (column `entrance` of row 0).
static func region(pieces: Array, entrance: int) -> int:
	return PuzzleSokoban.region(free_of(pieces), cell(entrance, 0))


## The square right behind piece `p`'s end for a push the way `sg` (+1: its
## low end, the push goes up its axis), or -1 off the board.
static func behind(p: Array, sg: int) -> int:
	var k := -1 if sg > 0 else int(p[2])
	var i := int(p[0]) + (k if int(p[3]) == 0 else 0)
	var j := int(p[1]) + (k if int(p[3]) == 1 else 0)
	if i < 0 or j < 0 or i >= N or j >= N:
		return -1
	return cell(i, j)


## Why piece `n` cannot be pushed the way `sg` ("": it can): "behind" (the
## square behind its end is not the entrance's), "blocked" (it would not
## move), "shut" (it would cut that square off from the entrance). `k`: how
## far it goes (-1: a square, if the board lets it).
static func why_not(pieces: Array, entrance: int, n: int, sg: int, k := -1) -> String:
	var b := behind(pieces[n], sg)
	if b < 0 or not (region(pieces, entrance) >> b) & 1:
		return "behind"
	if k < 0:
		k = mini(PuzzleSlide.reach(pieces, n, sg), 1)
	if k <= 0:
		return "blocked"
	if not (region(PuzzleSlide.moved(pieces, n, sg, k), entrance) >> b) & 1:
		return "shut"
	return ""


## Piece `n` pushed a square the way `sg` (the caller checked it may go).
static func pushed(pieces: Array, n: int, sg: int) -> Array:
	return PuzzleSlide.moved(pieces, n, sg, 1)


## Is the exit (column `exit` of the far row) walked to from the entrance?
static func is_open(pieces: Array, entrance: int, exit: int) -> bool:
	return bool((region(pieces, entrance) >> cell(exit, N - 1)) & 1)


## Play `moves` ([piece, way] each) from `pieces`; [] if one is not legal.
static func play(pieces: Array, entrance: int, moves: Array) -> Array:
	var b := pieces
	for m in moves:
		if why_not(b, entrance, int(m[0]), int(m[1])) != "":
			return []
		b = pushed(b, int(m[0]), int(m[1]))
	return b


## The fewest pushes that open the exit, by a breadth-first search over the
## crates; [] when it cannot be done (or it is open already).
static func solve(pieces: Array, entrance: int, exit: int, limit := 200000) -> Array:
	if is_open(pieces, entrance, exit):
		return []
	var prev := {PuzzleSlide.encode(pieces): null}
	var queue: Array = [pieces]
	var head := 0
	while head < queue.size() and prev.size() < limit:
		var b: Array = queue[head]
		head += 1
		var code := PuzzleSlide.encode(b)
		for n in b.size():
			for sg in [1, -1]:
				if why_not(b, entrance, n, sg) != "":
					continue
				var nb := pushed(b, n, sg)
				var nc := PuzzleSlide.encode(nb)
				if prev.has(nc):
					continue
				prev[nc] = [code, n, sg]
				if is_open(nb, entrance, exit):
					var out := []
					var at = nc
					while prev[at] != null:
						out.push_front([int(prev[at][1]), int(prev[at][2])])
						at = prev[at][0]
					return out
				queue.append(nb)
	return []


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
			for b in data.get("boards", []):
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


## The boards of a difficulty (all of them when it has none).
static func graded(difficulty: int) -> Array:
	var g: Array = GRADES[clampi(difficulty, 0, GRADES.size() - 1)]
	var out := table().filter(func(b): return int(b.moves) >= int(g[0]) and int(b.moves) <= int(g[1]))
	return out if not out.is_empty() else table()


## A board mirrored across (i -> N - 1 - i), its answer with it.
static func mirrored(board: Dictionary) -> Dictionary:
	var t := PuzzleSlide.transform(board.pieces, board.solution, true, false)
	return {"pieces": t[0], "solution": t[1], "entrance": N - 1 - int(board.entrance),
			"exit": N - 1 - int(board.exit), "moves": int(board.moves)}


# --- the site -----------------------------------------------------------------

static func make(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var boards := graded(int(s.difficulty))
	if boards.is_empty():
		push_warning("PuzzleCrateJam: no boards (%s)" % TABLE)
		return
	var pick: Dictionary = (boards[rng.randi_range(0, boards.size() - 1)] as Dictionary).duplicate(true)
	if rng.randf() < 0.5:
		pick = mirrored(pick)
	s.data = {"pieces": pick.pieces, "entrance": int(pick.entrance), "exit": int(pick.exit),
			"solution": pick.solution, "moves": int(pick.moves), "reached": false}
	_lay(w, s)
	var pieces: Array = s.data.pieces
	for n in pieces.size():
		var p: Array = pieces[n]
		var item: StringName = &"jam_crate_long" if int(p[2]) == 3 else &"jam_crate"
		var r := rect(w, s, p)
		var f := PuzzleSlide._facing(w, s, int(p[3]), 1)
		PuzzleSites._put(w, s, PuzzleSlide.anchor(w, r[0], r[1], f), item, f, 0,
				{"piece": n, "tint": rng.randi_range(0, WOOD.size() - 1)})
	_tablet(w, s)


## Square column `i`'s studs across: [u0, u1].
static func span(i: int) -> Vector2i:
	return Vector2i(OFF + i * SQ, OFF + i * SQ + SQ - 1)


## The ground: the room's walls (four bricks) with the entrance and exit gaps,
## a stud of wall inside them round the board (the margin), the entrance
## square inlaid in dark stone and the exit's in gold. All sealed.
static func _lay(w, s: Dictionary) -> void:
	var n := PuzzleSites.size_of(str(s.kind))
	var en := span(int(s.data.entrance))
	var ex := span(int(s.data.exit))
	PuzzleSites.room_shell(w, s, -PuzzleSites.COURSE, TALL, en.x, en.y)
	var mat := PuzzleSites.temple_material()
	var last := OFF + N * SQ   # the far margin's stud
	for r in [[2, 2, en.x - 1, 2], [en.y + 1, 2, last, 2], [2, last, ex.x - 1, last], [ex.y + 1, last, last, last],
			[2, 3, 2, last - 1], [last, 3, last, last - 1]]:
		if int(r[2]) < int(r[0]):
			continue
		var a := PuzzleSites.at(w, s, int(r[0]), int(r[1]), 0)
		var b := PuzzleSites.at(w, s, int(r[2]), int(r[3]), TALL - 1)
		s.made.append([PuzzleSites._min(a, b), PuzzleSites._max(a, b)])
		w._edited(w.lay_fn.call(PuzzleSites._min(a, b), PuzzleSites._max(a, b), mat))
	# The entrance's margin stud, and the exit through the far wall.
	var g0 := PuzzleSites.at(w, s, en.x, 2, 0)
	var g1 := PuzzleSites.at(w, s, en.y, 2, TALL - 1)
	w._edited(w.clear_fn.call(PuzzleSites._min(g0, g1), PuzzleSites._max(g0, g1)))
	var x0 := PuzzleSites.at(w, s, ex.x, last, 0)
	var x1 := PuzzleSites.at(w, s, ex.y, n - 1, TALL - 1)
	w._edited(w.clear_fn.call(PuzzleSites._min(x0, x1), PuzzleSites._max(x0, x1)))
	# A step outside the exit as outside the entrance: the ground may be anything.
	var o0 := PuzzleSites.at(w, s, ex.x, n, -PuzzleSites.COURSE)
	var o1 := PuzzleSites.at(w, s, ex.y, n + 1, -1)
	w._edited(w.lay_fn.call(PuzzleSites._min(o0, o1), PuzzleSites._max(o0, o1), mat))
	var c0 := PuzzleSites.at(w, s, ex.x, n, 0)
	var c1 := PuzzleSites.at(w, s, ex.y, n + 1, TALL - 1)
	w._edited(w.clear_fn.call(PuzzleSites._min(c0, c1), PuzzleSites._max(c0, c1)))
	# The marks in the floor's top plate, flush.
	for m in [[int(s.data.entrance), 0, "dark stone"], [int(s.data.exit), N - 1, "gold ore"]]:
		var a := PuzzleSites.at(w, s, span(int(m[0])).x, OFF + int(m[1]) * SQ, -1)
		var b := PuzzleSites.at(w, s, span(int(m[0])).y, OFF + int(m[1]) * SQ + SQ - 1, -1)
		w._edited(w.lay_fn.call(PuzzleSites._min(a, b), PuzzleSites._max(a, b), PuzzleStatues._mat_named(str(m[2]))))
	# A niche for the rule tablet in the front wall, beside the entrance.
	var nu := en.x - 2 if en.x - 2 >= 2 else en.y + 1
	var n0 := PuzzleSites.at(w, s, nu, 0, 0)
	var n1 := PuzzleSites.at(w, s, nu + 1, 0, 6)
	w._edited(w.clear_fn.call(PuzzleSites._min(n0, n1), PuzzleSites._max(n0, n1)))
	s.data["niche"] = nu


static func _tablet(w, s: Dictionary) -> void:
	var nu := int(s.data.get("niche", 0))
	var back := PuzzleSites.SIDES.find(-PuzzleSites.SIDES[int(s.facing)])
	var n0 := PuzzleSites.at(w, s, nu, 0, 0)
	var n1 := PuzzleSites.at(w, s, nu + 1, 0, 0)
	var c := PuzzleSlide.anchor(w, PuzzleSites._min(n0, n1), PuzzleSites._max(n0, n1), back)
	PuzzleSites._put(w, s, c, &"clue_tile", back, 0,
			{"text": "YOU ARE THE KEY.\nPUSH A CRATE FROM ITS END.\nOPEN A WAY ON FOOT TO THE GOLD\nAND WALK OUT."})


## Piece `p`'s plate cells: [lo, hi], TALL plates from the floor's top.
static func rect(w, s: Dictionary, p: Array) -> Array:
	var u0 := OFF + int(p[0]) * SQ
	var v0 := OFF + int(p[1]) * SQ
	var u1 := u0 + (int(p[2]) * SQ if int(p[3]) == 0 else SQ) - 1
	var v1 := v0 + (int(p[2]) * SQ if int(p[3]) == 1 else SQ) - 1
	var a := PuzzleSites.at(w, s, u0, v0)
	var b := PuzzleSites.at(w, s, u1, v1, TALL - 1)
	return [PuzzleSites._min(a, b), PuzzleSites._max(a, b)]


## The site's (u, v) under a point (terrain frame, m).
static func uv_at(w, s: Dictionary, p: Vector3) -> Vector2i:
	return PuzzleKnightRoom.uv_of(w, s, Vector3i(floori(p.x / float(w._stud)), 0, floori(p.z / float(w._stud))))


## The board square under (u, v), or -1 off the board.
static func square_at(uv: Vector2i) -> int:
	var a := uv - Vector2i(OFF, OFF)
	if a.x < 0 or a.y < 0 or a.x >= N * SQ or a.y >= N * SQ:
		return -1
	@warning_ignore("integer_division")
	return cell(a.x / SQ, a.y / SQ)


## Feet at `p` standing on the floor (not on a crate, not in the air)?
static func on_floor(w, s: Dictionary, p: Vector3) -> bool:
	return absf(p.y - float(Vector3i(s.solve).y) * float(w._plate)) <= FLOOR_M


## The device of piece `n`.
static func device_of(w, s: Dictionary, n: int) -> Vector3i:
	for c in s.devs:
		if w.devices.has(c) and is_crate(w.devices[c].item) and int(w.devices[c].get("piece", -1)) == n:
			return c
	return Vector3i(1 << 30, 0, 0)


## RMB on a crate. In an unsolved site: pushed a square away from the player, who must
## stand on the floor in the square right behind one of its ends. Alone (or
## its site solved): it slides along its length away from a player at an end.
static func use(w, c: Vector3i, d: Dictionary, how: String) -> bool:
	if how == "turn":
		return false
	if how == "use2":
		PuzzleSites.say(w, "[it is too heavy to pull]")
		return false
	var from := PuzzleBlocks._player(w)
	if from == Vector3.INF:
		return false
	var s := PuzzleSites.site_of(w, c)
	if s.is_empty() or bool(s.solved) or not d.has("piece") or not s.data.has("pieces"):
		return _lone(w, c, from)
	var n := int(d.piece)
	var p: Array = s.data.pieces[n]
	var at := square_at(uv_at(w, s, from)) if on_floor(w, s, from) else -1
	var sg := 0
	if at >= 0 and at == behind(p, 1):
		sg = 1
	elif at >= 0 and at == behind(p, -1):
		sg = -1
	if sg == 0:
		PuzzleSites.say(w, "[push it from its end]")
		return false
	return push(w, s, n, sg)


## Piece `n` of site `s` pushed a square the way `sg`, if the board and the
## world let it (a brick laid on the floor, someone standing there). True if
## it went.
static func push(w, s: Dictionary, n: int, sg: int) -> bool:
	var pieces: Array = s.data.pieces
	var e := int(s.data.entrance)
	var why := why_not(pieces, e, n, sg)
	if why == "behind":
		PuzzleSites.say(w, "[it will not budge -- you are cut off from the entrance]")
		return false
	if why == "blocked":
		PuzzleSites.say(w, "[thunk -- it will not move that way]")
		return false
	var c := device_of(w, s, n)
	if not w.devices.has(c):
		return false
	if why == "shut":
		PuzzleSites.say(w, "[it would shut you away from the entrance]")
		return false
	var p2: Array = pushed(pieces, n, sg)[n]
	var r2 := rect(w, s, p2)
	var bodies: Array = w.bodies_fn.call() if w.bodies_fn.is_valid() else []
	if not PuzzleSlide._cells_clear(w, r2[0], r2[1], c, bodies):
		PuzzleSites.say(w, "[thunk -- something is in the way]")
		return false
	pieces[n] = p2
	var f := int(w.devices[c].facing)
	PuzzleSites.relay(w, c, PuzzleSlide.anchor(w, r2[0], r2[1], f), f, true)
	PuzzleSites.say(w, "[wood scrapes]")
	s.dirty = true
	s.moved = true
	return true


## A crate of no site's (or a solved one's): slides stud by stud along its
## length away from a player standing off one of its ends.
static func _lone(w, c: Vector3i, from: Vector3) -> bool:
	var d: Dictionary = w.devices[c]
	var box: AABB = w.device_box(c)
	var front: Vector3i = PuzzleSites.SIDES[int(d.facing)]
	var rel := from - box.get_center()
	var along := rel.x * front.x + rel.z * front.z
	var across := absf(rel.x * front.z) + absf(rel.z * front.x)
	var half_w := absf(box.size.x * front.z) + absf(box.size.z * front.x)
	if across > half_w * 0.5 + 0.2:
		PuzzleSites.say(w, "[push it from its end]")
		return false
	if along > 0.0:
		c = PuzzleSlide._turn_round(w, c)   # the player at its front: it goes back
	return PuzzleSlide._slide_lone(w, c)


## Each tick of an unsolved crate jam: the player's feet on the exit.
static func tend(w, s: Dictionary) -> void:
	if not s.data.has("pieces"):
		return
	var p := PuzzleBlocks._player(w)
	if p == Vector3.INF:
		return
	step(w, s, p)


## The rules for feet at `p` (terrain frame, m): the probes call it too.
static func step(w, s: Dictionary, p: Vector3) -> void:
	var uv := uv_at(w, s, p)
	var ex := span(int(s.data.exit))
	var n := PuzzleSites.size_of(str(s.kind))
	var on_exit := square_at(uv) == cell(int(s.data.exit), N - 1) \
			or (uv.x >= ex.x and uv.x <= ex.y and uv.y >= OFF + N * SQ and uv.y <= n + 1)
	if not on_exit or not on_floor(w, s, p):
		s.data.erase("told")
		return
	if is_open(s.data.pieces, int(s.data.entrance), int(s.data.exit)):
		s.data.reached = true
		s.dirty = true
	elif not s.data.has("told"):
		s.data.told = true
		PuzzleSites.say(w, "[nothing -- the way from the entrance is not open on foot]")


static func check(_w, s: Dictionary) -> bool:
	return bool(s.data.get("reached", false))


## The answer: [crate, way] each, a push from behind its end.
static func solution(s: Dictionary) -> Array:
	return (s.data.get("solution", []) as Array).duplicate(true)


static func readout(s: Dictionary) -> Array[String]:
	var out: Array[String] = ["RMB from the square right behind an end: it moves a square away; never pulled",
			"open a way on foot from the entrance to the gold square"]
	if not s.is_empty() and s.data.has("moves"):
		out.append("board of %d pushes" % int(s.data.moves))
	return out


# --- the look -----------------------------------------------------------------

## A long wooden crate (+x of `turn` along its length): planks, dark slats
## round it, and pale end caps proud of both ends -- the faces you push.
static func build(w, turn: Node3D, item: StringName) -> void:
	var stud: float = w._stud
	var plate: float = w._plate
	var length := float(SQUARES.get(item, 2) * SQ) * stud
	var width := float(SQ) * stud
	var h := plate * TALL
	var body: MeshInstance3D = w._add_box(turn, Vector3(length * 0.985, h * 0.98, width * 0.95), Vector3(0, h * 0.49, 0),
			w._mat(WOOD[0], 0.85))
	body.name = "Body"
	var slat: StandardMaterial3D = w._mat(WOOD[0].darkened(0.45), 0.9)
	for y in [0.12, 0.5, 0.88]:
		w._add_box(turn, Vector3(length * 0.99, h * 0.07, width * 0.97), Vector3(0, h * y, 0), slat)
	for x in range(1, int(SQUARES.get(item, 2)) * 2):
		var at := -length * 0.5 + length * float(x) / float(int(SQUARES.get(item, 2)) * 2)
		w._add_box(turn, Vector3(stud * 0.3, h * 0.97, width * 0.97), Vector3(at, h * 0.485, 0), slat)
	var cap: StandardMaterial3D = w._mat(CAP, 0.7)
	for sg in [-1.0, 1.0]:
		w._add_box(turn, Vector3(stud * 0.16, h * 0.8, width * 0.7), Vector3(sg * length * 0.495, h * 0.5, 0), cap)


static func show(w, d: Dictionary, node: Node3D) -> void:
	var b := node.get_node_or_null("Turn/Body") as MeshInstance3D
	if b != null and int(b.get_meta("tint", -1)) != int(d.get("tint", 0)):
		b.set_meta("tint", int(d.get("tint", 0)))
		w.set_colour(b, WOOD[posmod(int(d.get("tint", 0)), WOOD.size())])
