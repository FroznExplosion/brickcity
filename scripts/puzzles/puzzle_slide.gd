class_name PuzzleSlide
extends RefCounted
## SLIDING BRICKS, the parking-app board (Docs/MinePuzzles.md 4.14, 13): a
## 6 x 6 board of 3-stud squares framed by a course of stone with one gap, the
## EXIT. On it long bricks lying flat -- 1 x 2 and 1 x 3 squares -- each sliding
## only along its own length. Slide the gold KEY brick out of the exit.
##
##   piece   a device (slide_piece 3 x 6 studs, slide_piece_long 3 x 9, the
##           slide_key 3 x 6 in gold), a brick tall, an ARROW on its top along
##           its length (its facing). RMB: it slides the way its arrow points,
##           as far as it can go -- to the first piece, the frame, a brick or a
##           device in the way, or someone standing there. RMB on its other
##           end turns the arrow round and slides it that way; shift + RMB
##           only turns the arrow (decided, 4.14: no drag, no aiming).
##   board   the site owns its pieces: `s.data.pieces` holds where each is
##           ([i, j, length, axis], square (i, j) its lowest; axis 0 across
##           the site, 1 forward), the devices are laid from it, a slide moves
##           both. The checker is one line: the key at the exit.
##
## The boards come from a table (`content/base/puzzles/sliding_boards.json`,
## written by tools/make/make_sliding_boards.gd): each one graded by a breadth-
## first search over the game's own move -- slide as far as it goes, either
## way -- so play never waits on a solver, and each comes with its answer
## (solvable by construction, 2.4). The seed picks a board of the difficulty
## and mirrors and flips it.
##
## A piece laid alone (not a site's) slides over any ground the same way, stud
## by stud, while there is ground under it and nothing in the way.
##
## Reaches the world only through `w` (the wiring, untyped: MinePuzzles.md 11).

const N := 6
## Studs in a board square.
const SQ := 3
## The key's row in the table (the exit's row before a flip).
const KEY_ROW := 2
const ITEMS := [&"slide_piece", &"slide_piece_long", &"slide_key"]
## Each piece's length in squares (MineWiring.DEVICES: d = this * SQ, w = SQ).
const SQUARES := {&"slide_piece": 2, &"slide_piece_long": 3, &"slide_key": 2}
## A lone piece's longest slide, studs.
const LONE_REACH := 24
## Difficulty -> the fewest moves a board of it needs: [least, most].
const GRADES := [[4, 9], [10, 17], [18, 999]]
const TABLE := "puzzles/sliding_boards.json"
const PIECE_COLOURS := [Color(0.42, 0.5, 0.58), Color(0.55, 0.36, 0.26), Color(0.36, 0.5, 0.38),
		Color(0.5, 0.42, 0.56), Color(0.6, 0.56, 0.46), Color(0.33, 0.42, 0.55)]

static var _table: Array = []


static func is_piece(item: StringName) -> bool:
	return ITEMS.has(item)


# --- the board, as numbers (shared with the generator and the probe) ----------

## The squares piece `p` = [i, j, length, axis] covers.
static func squares(p: Array) -> Array:
	var out := []
	for k in int(p[2]):
		out.append(Vector2i(int(p[0]) + (k if int(p[3]) == 0 else 0), int(p[1]) + (k if int(p[3]) == 1 else 0)))
	return out


## Every covered square as a bit (j * N + i), but piece `skip`'s.
static func occupancy(pieces: Array, skip := -1) -> int:
	var occ := 0
	for n in pieces.size():
		if n == skip:
			continue
		for q in squares(pieces[n]):
			occ |= 1 << (q.y * N + q.x)
	return occ


## How many squares piece `n` slides the way `sg` (+1 / -1 along its axis)
## before the board's edge or another piece.
static func reach(pieces: Array, n: int, sg: int) -> int:
	var occ := occupancy(pieces, n)
	var p: Array = pieces[n]
	var k := 0
	while true:
		var i := int(p[0]) + (k + 1) * sg if int(p[3]) == 0 else int(p[0])
		var j := int(p[1]) + (k + 1) * sg if int(p[3]) == 1 else int(p[1])
		if sg > 0:
			i += (int(p[2]) - 1) if int(p[3]) == 0 else 0
			j += (int(p[2]) - 1) if int(p[3]) == 1 else 0
		if i < 0 or j < 0 or i >= N or j >= N or (occ >> (j * N + i)) & 1:
			break
		k += 1
	return k


## The pieces after piece `n` moved `k` squares the way `sg`.
static func moved(pieces: Array, n: int, sg: int, k: int) -> Array:
	var out := pieces.duplicate(true)
	var p: Array = out[n]
	p[int(p[3])] = int(p[int(p[3])]) + sg * k
	return out


## Is the key (piece 0) at the exit on the `exit` side (+1: square N - 1)?
static func at_exit(pieces: Array, exit: int) -> bool:
	var key: Array = pieces[0]
	return int(key[0]) == (N - int(key[2]) if exit > 0 else 0)


## Play `moves` ([piece, way], each as far as it goes) from `pieces`; the
## board after. A move that goes nowhere is played as nothing.
static func play(pieces: Array, moves: Array) -> Array:
	var b := pieces
	for m in moves:
		b = moved(b, int(m[0]), int(m[1]), reach(b, int(m[0]), int(m[1])))
	return b


## The fewest moves that bring the key to the exit, by a breadth-first search
## over the game's move (each piece as far as it goes, either way); [] when
## it cannot be done (or it is done already), capped at `limit` boards seen.
static func solve(pieces: Array, exit := 1, limit := 200000) -> Array:
	if at_exit(pieces, exit):
		return []
	var start := encode(pieces)
	var prev := {start: null}
	var queue: Array = [pieces]
	var head := 0
	while head < queue.size() and prev.size() < limit:
		var b: Array = queue[head]
		head += 1
		var code := encode(b)
		for n in b.size():
			for sg in [1, -1]:
				var k := reach(b, n, sg)
				if k == 0:
					continue
				var nb := moved(b, n, sg, k)
				var nc := encode(nb)
				if prev.has(nc):
					continue
				prev[nc] = [code, n, sg]
				if at_exit(nb, exit):
					var out := []
					var at = nc
					while prev[at] != null:
						out.push_front([int(prev[at][1]), int(prev[at][2])])
						at = prev[at][0]
					return out
				queue.append(nb)
	return []


## A board as one number: each piece's place along its axis, 3 bits each.
static func encode(pieces: Array) -> int:
	var code := 0
	for p in pieces:
		code = (code << 3) | int(p[int(p[3])])
	return code


## A board mirrored across (`mx`) and/or flipped forward-back (`fy`), its
## answer with it. Returns [pieces, moves, exit].
static func transform(pieces: Array, moves: Array, mx: bool, fy: bool) -> Array:
	var ps := []
	for p in pieces:
		var q: Array = (p as Array).duplicate()
		if mx:
			q[0] = N - int(q[0]) - (int(q[2]) if int(q[3]) == 0 else 1)
		if fy:
			q[1] = N - int(q[1]) - (int(q[2]) if int(q[3]) == 1 else 1)
		ps.append(q)
	var ms := []
	for m in moves:
		var axis := int(pieces[int(m[0])][3])
		var sg := int(m[1])
		if (axis == 0 and mx) or (axis == 1 and fy):
			sg = -sg
		ms.append([int(m[0]), sg])
	return [ps, ms, -1 if mx else 1]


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


# --- the site -----------------------------------------------------------------

## The board laid: the frame with its exit, the pieces from a board of the
## table (mirrored, flipped by the seed), their arrows at random.
static func make(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var boards := graded(int(s.difficulty))
	if boards.is_empty():
		push_warning("PuzzleSlide: no boards (%s)" % TABLE)
		return
	var pick: Dictionary = boards[rng.randi_range(0, boards.size() - 1)]
	var t := transform(pick.pieces, pick.solution, rng.randf() < 0.5, rng.randf() < 0.5)
	var pieces: Array = t[0]
	var exit: int = t[2]
	s.data = {"pieces": pieces, "solution": t[1], "exit": exit, "moves": int(pick.moves)}
	_frame(w, s, int(pieces[0][1]), exit)
	for n in pieces.size():
		var p: Array = pieces[n]
		var item: StringName = &"slide_key" if n == 0 else (&"slide_piece_long" if int(p[2]) == 3 else &"slide_piece")
		var sg := 1 if rng.randf() < 0.5 else -1
		var rect := _rect(w, s, p)
		var f := _facing(w, s, int(p[3]), sg)
		PuzzleSites._put(w, s, anchor(w, rect[0], rect[1], f), item, f, 0,
				{"piece": n, "tint": rng.randi_range(0, PIECE_COLOURS.size() - 1)})


## The frame: a course of stone round the board, one square of it left open
## at the key's row on the exit side. Sealed with the floor (`made`).
static func _frame(w, s: Dictionary, row: int, exit: int) -> void:
	var last := PuzzleSites.SIZE - 1
	var gap0 := 1 + row * SQ
	var spans := [[0, 0, 0, last], [0, last, last, last], [0, 0, last, 0], [last, 0, last, last]]
	var mat := PuzzleSites.temple_material()
	for sp in spans:
		var parts := [sp]
		var gap_u := last if exit > 0 else 0
		if int(sp[0]) == gap_u and int(sp[2]) == gap_u:
			parts = [[gap_u, 0, gap_u, gap0 - 1], [gap_u, gap0 + SQ, gap_u, last]]
		for q in parts:
			var a: Vector3i = PuzzleSites.at(w, s, int(q[0]), int(q[1]))
			var b: Vector3i = PuzzleSites.at(w, s, int(q[2]), int(q[3]), PuzzleSites.COURSE - 1)
			var lo := PuzzleSites._min(a, b)
			var hi := PuzzleSites._max(a, b)
			s.made.append([lo, hi])
			w._edited(w.lay_fn.call(lo, hi, mat))


## Piece `p`'s studs: [lo, hi] plate cells, a brick tall from the floor's top.
static func _rect(w, s: Dictionary, p: Array) -> Array:
	var u0 := 1 + int(p[0]) * SQ
	var v0 := 1 + int(p[1]) * SQ
	var u1 := u0 + (int(p[2]) * SQ if int(p[3]) == 0 else SQ) - 1
	var v1 := v0 + (int(p[2]) * SQ if int(p[3]) == 1 else SQ) - 1
	var a: Vector3i = PuzzleSites.at(w, s, u0, v0)
	var b: Vector3i = PuzzleSites.at(w, s, u1, v1, PuzzleSites.COURSE - 1)
	return [PuzzleSites._min(a, b), PuzzleSites._max(a, b)]


## The facing of a piece on `axis` (0 across, 1 forward) whose arrow points
## `sg` along it.
static func _facing(w, s: Dictionary, axis: int, sg: int) -> int:
	var f := int(s.facing)
	var dir: Vector3i = (PuzzleSites.SIDES[w.right_of(f)] if axis == 0 else PuzzleSites.SIDES[f]) * sg
	return PuzzleSites.SIDES.find(dir)


## The cell a device facing `f` is keyed at so that its footprint is the
## rectangle lo..hi (its back-left corner).
static func anchor(w, lo: Vector3i, hi: Vector3i, f: int) -> Vector3i:
	var front: Vector3i = PuzzleSites.SIDES[f]
	var right: Vector3i = PuzzleSites.SIDES[w.right_of(f)]
	return Vector3i(lo.x if front.x + right.x > 0 else hi.x, lo.y, lo.z if front.z + right.z > 0 else hi.z)


## The board's way `sg` for a piece facing `f` in site `s` (+1 / -1 along its
## axis).
static func _way(w, s: Dictionary, axis: int, f: int) -> int:
	return 1 if _facing(w, s, axis, 1) == f else -1


## The device of piece `n`.
static func device_of(w, s: Dictionary, n: int) -> Vector3i:
	for c in s.devs:
		if w.devices.has(c) and int(w.devices[c].get("piece", -1)) == n:
			return c
	return Vector3i(1 << 30, 0, 0)


## RMB on a piece: "use" slides it the way of its arrow (the other end aimed
## at -- `PuzzleSites.use_at` -- turns the arrow first), "use2" turns the arrow.
static func use(w, c: Vector3i, d: Dictionary, how: String) -> bool:
	if how == "turn":
		return false
	var s := PuzzleSites.site_of(w, c)
	var at: Vector3 = PuzzleSites.use_at
	if how == "use" and at != Vector3.INF:
		var box: AABB = w.device_box(c)
		var front: Vector3i = PuzzleSites.SIDES[int(d.facing)]
		var rel := at - box.get_center()
		if rel.x * front.x + rel.z * front.z < -0.01:
			how = "flip_slide"   # the back end aimed at: turned round, then slid
	if how == "use2" or how == "flip_slide":
		c = _turn_round(w, c)
		d = w.devices[c]
		if how == "use2":
			PuzzleSites.say(w, "[the arrow turns round]")
			return true
	if s.is_empty() or not d.has("piece") or bool(s.solved):
		return _slide_lone(w, c)
	return slide(w, s, int(d.piece), _way(w, s, int(s.data.pieces[int(d.piece)][3]), int(d.facing)))


## The arrow turned round: the same rectangle, facing the other way (keyed at
## its other corner). The new cell.
static func _turn_round(w, c: Vector3i) -> Vector3i:
	var d: Dictionary = w.devices[c]
	var cells: Array = w.cells_of(c, d.item, int(d.facing))
	var lo: Vector3i = cells[0]
	var hi: Vector3i = cells[0]
	for k in cells:
		lo = PuzzleSites._min(lo, k)
		hi = PuzzleSites._max(hi, k)
	var f := PuzzleSites.SIDES.find(-PuzzleSites.SIDES[int(d.facing)])
	return PuzzleSites.relay(w, c, anchor(w, lo, hi, f), f, false)


## Piece `n` of site `s` slides the way `sg` as far as it goes: the board's
## pieces and edge, and in the world the frame, anything laid on the board,
## or someone standing there. True if it moved.
static func slide(w, s: Dictionary, n: int, sg: int) -> bool:
	var pieces: Array = s.data.pieces
	var c := device_of(w, s, n)
	if not w.devices.has(c):
		return false
	var k := reach(pieces, n, sg)
	var bodies: Array = w.bodies_fn.call() if w.bodies_fn.is_valid() else []
	var free := 0
	while free < k:
		var next := moved(pieces, n, sg, free + 1)
		if not _clear(w, s, next[n], c, bodies):
			break
		free += 1
	if free == 0:
		PuzzleSites.say(w, "[thunk -- it will not slide that way]")
		return false
	var p2: Array = moved(pieces, n, sg, free)[n]
	pieces[n] = p2
	var rect := _rect(w, s, p2)
	var f := int(w.devices[c].facing)
	PuzzleSites.relay(w, c, anchor(w, rect[0], rect[1], f), f, true)
	PuzzleSites.say(w, "[stone slides] %s" % ("the KEY" if n == 0 else "%d square%s" % [free, "" if free == 1 else "s"]))
	s.dirty = true
	s.moved = true
	return true


## Are piece `p`'s cells free in the world (no ground, no device but its own
## at `own`, no one standing in it)?
static func _clear(w, s: Dictionary, p: Array, own: Vector3i, bodies: Array) -> bool:
	var rect := _rect(w, s, p)
	return _cells_clear(w, rect[0], rect[1], own, bodies)


static func _cells_clear(w, lo: Vector3i, hi: Vector3i, own: Vector3i, bodies: Array) -> bool:
	for x in range(lo.x, hi.x + 1):
		for z in range(lo.z, hi.z + 1):
			for y in range(lo.y, hi.y + 1):
				var k := Vector3i(x, y, z)
				if w._solid(k):
					return false
				var dv = w._device_at(k)
				if dv != null and dv != own:
					return false
	var stud: float = w._stud
	var plate: float = w._plate
	for b in bodies:
		var q: Vector3 = b
		if q.x > lo.x * stud and q.x < (hi.x + 1) * stud and q.z > lo.z * stud and q.z < (hi.z + 1) * stud \
				and q.y > lo.y * plate - 0.3 and q.y < (hi.y + 1) * plate - 0.1:
			return false
	return true


## A piece of no site's (or a solved one's): slides stud by stud along its
## arrow while there is ground under it and nothing in the way.
static func _slide_lone(w, c: Vector3i) -> bool:
	var d: Dictionary = w.devices[c]
	var step: Vector3i = PuzzleSites.SIDES[int(d.facing)]
	var cells: Array = w.cells_of(c, d.item, int(d.facing))
	var lo: Vector3i = cells[0]
	var hi: Vector3i = cells[0]
	for k in cells:
		lo = PuzzleSites._min(lo, k)
		hi = PuzzleSites._max(hi, k)
	var bodies: Array = w.bodies_fn.call() if w.bodies_fn.is_valid() else []
	var n := 0
	while n < LONE_REACH:
		var a := lo + step * (n + 1)
		var b := hi + step * (n + 1)
		if not _cells_clear(w, a, b, c, bodies):
			break
		var held := true
		for x in range(a.x, b.x + 1):
			for z in range(a.z, b.z + 1):
				if not w._solid(Vector3i(x, a.y - 1, z)):
					held = false
		if not held:
			break
		n += 1
	if n == 0:
		PuzzleSites.say(w, "[thunk -- it will not slide that way]")
		return false
	PuzzleSites.relay(w, c, c + step * n, int(d.facing), true)
	PuzzleSites.say(w, "[stone slides]")
	return true


static func check(_w, s: Dictionary) -> bool:
	var pieces: Array = s.data.get("pieces", [])
	return not pieces.is_empty() and at_exit(pieces, int(s.data.get("exit", 1)))


static func solution(s: Dictionary) -> Array:
	return (s.data.get("solution", []) as Array).duplicate(true)


# --- the look -----------------------------------------------------------------

## A long brick lying flat, its arrow on top pointing to its front (+x of
## `turn`, the device's facing); the key in gold, with KEY on it (2.7: never
## only a colour).
static func build(w, turn: Node3D, item: StringName) -> void:
	var stud: float = w._stud
	var plate: float = w._plate
	var length := float(SQUARES.get(item, 2) * SQ) * stud
	var width := float(SQ) * stud
	var h := plate * PuzzleSites.COURSE
	var key := item == &"slide_key"
	var body: MeshInstance3D = w._add_box(turn, Vector3(length * 0.97, h * 0.96, width * 0.94), Vector3(0, h * 0.48, 0),
			w._mat(PuzzleSites.GOLD if key else PIECE_COLOURS[0], 0.45 if key else 0.7))
	body.name = "Body"
	# The arrow: a shaft and a head, pale, a little proud of the top.
	var pale: StandardMaterial3D = w._mat(Color(0.95, 0.93, 0.86), 0.5)
	var arrow := Node3D.new()
	arrow.name = "Arrow"
	arrow.position = Vector3(0, h * 0.96 + plate * 0.06, 0)
	turn.add_child(arrow)
	w._add_box(arrow, Vector3(length * 0.42, plate * 0.12, width * 0.16), Vector3(-length * 0.08, 0, 0), pale)
	var head := CylinderMesh.new()
	head.top_radius = width * 0.26
	head.bottom_radius = width * 0.26
	head.height = plate * 0.12
	head.radial_segments = 3
	var hm := MeshInstance3D.new()
	hm.mesh = head
	hm.material_override = pale
	# A three-sided cylinder has a corner at its own +z; turned to +x.
	hm.rotation.y = PI * 0.5
	hm.position = Vector3(length * 0.2, 0, 0)
	arrow.add_child(hm)
	if key:
		var lab := Label3D.new()
		lab.text = "KEY"
		lab.font_size = 56
		lab.pixel_size = 0.004
		lab.outline_size = 8
		lab.modulate = Color(0.25, 0.16, 0.05)
		lab.rotation = Vector3(-PI * 0.5, 0, 0)
		lab.position = Vector3(-length * 0.12, h * 0.96 + plate * 0.08, width * 0.3)   # beside the arrow
		turn.add_child(lab)


static func show(w, d: Dictionary, node: Node3D) -> void:
	if d.item == &"slide_key":
		return
	var b := node.get_node_or_null("Turn/Body") as MeshInstance3D
	if b != null and int(b.get_meta("tint", -1)) != int(d.get("tint", 0)):
		b.set_meta("tint", int(d.get("tint", 0)))
		w.set_colour(b, PIECE_COLOURS[posmod(int(d.get("tint", 0)), PIECE_COLOURS.size())])


static func readout(s: Dictionary, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	out.append("the KEY: slide it out of the gap" if d.item == &"slide_key" else "a sliding brick")
	out.append("RMB: slides along its arrow (aim at its back end: the other way); shift+RMB: turns the arrow")
	if not s.is_empty() and s.data.has("moves"):
		out.append("board of %d moves" % int(s.data.moves))
	return out
