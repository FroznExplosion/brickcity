class_name PuzzleRoll
extends RefCounted
## ROLL THE BALL (Docs/MinePuzzles.md 21.19; the user, 2026-12-22: new puzzle
## kinds for the temples). A board of N x N squares, SQ studs each, walled
## round by a brick of stone, low stone blocks on some squares, a gold HOLE
## and a stone BALL.
##
##   roll     RMB the ball: it rolls away from you (the way you stand from it,
##            along the board's nearer axis) square by square until the next
##            is a block or the wall. Over the hole it drops in: solved.
##            Nothing else stops it; nothing stops it rolling.
##   wrong    a roll that leaves the hole out of reach (no rolls lead there
##            any more): PuzzleSites.wrong, and the subtitle says so (reset).
##   generate blocks at random (DENSITY), the ball's square, then a hole whose
##            fewest rolls from the ball are BAND[difficulty] (every square
##            tried, a search each); the board laid again if none. Solvable by
##            construction (2.4).
##   hint     the fewest rolls from where the ball is (`step_hint`).
##
## Reaches the world only through `w` (MinePuzzles.md 11).

const KINDS := ["rolling_ball"]
const ITEM := &"roll_ball"
const SQ := 2
## Board squares by difficulty.
const SIZES := [6, 7, 8]
const DENSITY := [0.14, 0.17, 0.2]
const BAND := [Vector2i(3, 4), Vector2i(5, 6), Vector2i(7, 12)]
const DIRS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
const COLOUR := Color(0.58, 0.56, 0.52)


static func is_kind(kind: String) -> bool:
	return kind in KINDS


# --- the model -----------------------------------------------------------------

## Where a ball at square `at` rolls the way `d` stops: the hole if it passes
## over it. `walls`: {Vector2i: true}.
static func roll(n: int, walls: Dictionary, hole: Vector2i, at: Vector2i, d: int) -> Vector2i:
	var q := at
	while true:
		var nq: Vector2i = q + DIRS[d]
		if nq.x < 0 or nq.y < 0 or nq.x >= n or nq.y >= n or walls.has(nq):
			return q
		q = nq
		if q == hole:
			return q
	return q


## The fewest rolls from `at` into the hole: the ways [d, ...]; [] if none
## (or it is in).
static func solve(n: int, walls: Dictionary, hole: Vector2i, at: Vector2i) -> Array:
	if at == hole:
		return []
	var prev := {at: null}
	var queue: Array = [at]
	var head := 0
	while head < queue.size():
		var q: Vector2i = queue[head]
		head += 1
		for d in 4:
			var nq := roll(n, walls, hole, q, d)
			if nq == q or prev.has(nq):
				continue
			prev[nq] = [q, d]
			if nq == hole:
				var out: Array = []
				var c = nq
				while prev[c] != null:
					out.push_front(int(prev[c][1]))
					c = prev[c][0]
				return out
			queue.append(nq)
	return []


static func _walls(s: Dictionary) -> Dictionary:
	var out := {}
	for q in s.data.get("walls", []):
		out[Vector2i(int(q[0]), int(q[1]))] = true
	return out


static func _q(a) -> Vector2i:
	return Vector2i(int(a[0]), int(a[1]))


# --- the site --------------------------------------------------------------------

## The board's first stud (u, v) of square (0, 0).
static func origin(n: int) -> Vector2i:
	@warning_ignore("integer_division")
	return Vector2i((PuzzleSites.SIZE - n * SQ) / 2, 2)


## Square q's [lo, hi] plate cells, `dy0`..`dy1` over the floor's top.
static func square_box(w, s: Dictionary, n: int, q: Vector2i, dy0: int, dy1: int) -> Array:
	var o := origin(n)
	var a: Vector3i = PuzzleSites.at(w, s, o.x + q.x * SQ, o.y + q.y * SQ, dy0)
	var b: Vector3i = PuzzleSites.at(w, s, o.x + q.x * SQ + SQ - 1, o.y + q.y * SQ + SQ - 1, dy1)
	return [PuzzleSites._min(a, b), PuzzleSites._max(a, b)]


## The board worked out, {} if there is none (any thread: PuzzleSites.prepare).
static func deal(_kind: String, _sd: int, difficulty: int, rng: RandomNumberGenerator) -> Dictionary:
	var dif := clampi(difficulty, 0, 2)
	var n: int = SIZES[dif]
	var band: Vector2i = BAND[dif]
	for attempt in 200:
		var walls := {}
		for j in n:
			for i in n:
				if rng.randf() < float(DENSITY[dif]):
					walls[Vector2i(i, j)] = true
		var free: Array = []
		for j in n:
			for i in n:
				if not walls.has(Vector2i(i, j)):
					free.append(Vector2i(i, j))
		if free.size() < 6:
			continue
		var ball: Vector2i = free[rng.randi_range(0, free.size() - 1)]
		var holes: Array = []
		for h in free:
			if h == ball:
				continue
			var k := solve(n, walls, h, ball).size()
			if k >= band.x and k <= band.y:
				holes.append([h, k])
		if holes.is_empty():
			continue
		var pick: Array = holes[rng.randi_range(0, holes.size() - 1)]
		var hole: Vector2i = pick[0]
		return {"n": n, "walls": walls.keys().map(func(q): return [q.x, q.y]), "hole": [hole.x, hole.y],
				"ball": [ball.x, ball.y], "best": int(pick[1]), "rolls": 0, "in": false}
	push_warning("PuzzleRoll: no board in 200 tries")
	return {}


static func make(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var d := PuzzleSites.dealt(s, rng, deal)
	if not d.is_empty():
		s.data = d
		_lay(w, s)


static func _lay(w, s: Dictionary) -> void:
	var n := int(s.data.n)
	var mat := PuzzleSites.temple_material()
	var o := origin(n)
	# The rim: a stud wide, a brick tall, round the board.
	var e := n * SQ
	for sp in [[o.x - 1, o.y - 1, o.x + e, o.y - 1], [o.x - 1, o.y + e, o.x + e, o.y + e],
			[o.x - 1, o.y, o.x - 1, o.y + e - 1], [o.x + e, o.y, o.x + e, o.y + e - 1]]:
		var a: Vector3i = PuzzleSites.at(w, s, int(sp[0]), int(sp[1]))
		var b: Vector3i = PuzzleSites.at(w, s, int(sp[2]), int(sp[3]), PuzzleSites.COURSE - 1)
		var lo := PuzzleSites._min(a, b)
		var hi := PuzzleSites._max(a, b)
		s.made.append([lo, hi])
		w._edited(w.lay_fn.call(lo, hi, mat))
	for q in s.data.walls:
		var bx := square_box(w, s, n, _q(q), 0, PuzzleSites.COURSE - 1)
		s.made.append(bx)
		w._edited(w.lay_fn.call(bx[0], bx[1], mat))
	var gold := PuzzleStatues._mat_named("gold ore")
	var hb := square_box(w, s, n, _q(s.data.hole), -1, -1)
	w._edited(w.lay_fn.call(hb[0], hb[1], gold))
	var bb := square_box(w, s, n, _q(s.data.ball), 0, 0)
	PuzzleSites._put(w, s, PuzzleSlide.anchor(w, bb[0], bb[1], 0), ITEM, 0, 0, {"k": 0})
	var back := PuzzleSites.SIDES.find(-PuzzleSites.SIDES[int(s.facing)])
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, 1, 0), &"clue_tile", back, 0, {"text":
			"ROLL THE BALL INTO THE GOLD HOLE.\nRIGHT-CLICK IT: IT ROLLS AWAY FROM YOU\nUNTIL A BLOCK OR THE WALL STOPS IT."})


static func ball_of(w, s: Dictionary) -> Vector3i:
	for c in s.devs:
		if w.devices.has(c) and w.devices[c].item == ITEM:
			return c
	return Vector3i(1 << 30, 0, 0)


## The way (DIRS index) a ball at plate cell `c` rolls when pushed from `from`
## (terrain frame, m): away from it along the board's nearer axis.
static func way_from(w, s: Dictionary, c: Vector3i, from: Vector3) -> int:
	var b: AABB = w.device_box(c)
	var rel := b.get_center() - from
	var f := int(s.facing)
	var right: Vector3i = PuzzleSites.SIDES[w.right_of(f)]
	var fwd: Vector3i = PuzzleSites.SIDES[f]
	var u := rel.x * right.x + rel.z * right.z
	var v := rel.x * fwd.x + rel.z * fwd.z
	if absf(u) >= absf(v):
		return 0 if u > 0 else 1
	return 2 if v > 0 else 3


static func use(w, c: Vector3i, _d: Dictionary, how: String) -> bool:
	if how == "turn":
		return false
	var s := PuzzleSites.site_of(w, c)
	if s.is_empty() or bool(s.solved) or not s.data.has("ball"):
		PuzzleSites.say(w, "[the ball rocks and stays]")
		return true
	var from := PuzzleBlocks._player(w)
	if from == Vector3.INF:
		return false
	return push(w, s, way_from(w, s, c, from))


## The ball of site `s` rolled the way `d`. True if it went.
static func push(w, s: Dictionary, d: int) -> bool:
	var n := int(s.data.n)
	var walls := _walls(s)
	var hole := _q(s.data.hole)
	var at := _q(s.data.ball)
	var to := roll(n, walls, hole, at, d)
	if to == at:
		PuzzleSites.say(w, "[it will not roll that way]")
		return false
	var c := ball_of(w, s)
	if not w.devices.has(c):
		return false
	var bb := square_box(w, s, n, to, 0, 0)
	s.data.ball = [to.x, to.y]
	s.data.rolls = int(s.data.get("rolls", 0)) + 1
	PuzzleSites.relay(w, c, PuzzleSlide.anchor(w, bb[0], bb[1], 0), 0, true)
	s.dirty = true
	s.moved = true
	if to == hole:
		s.data["in"] = true
		PuzzleSites.say(w, "[the ball drops into the hole with a thud]")
	elif solve(n, walls, hole, to).is_empty():
		PuzzleSites.say(w, "[the ball rolls -- and can no longer reach the hole: reset]")
		PuzzleSites.wrong(w, s)
	else:
		PuzzleSites.say(w, "[the ball rumbles across the stone]")
	return true


static func check(_w, s: Dictionary) -> bool:
	return bool(s.data.get("in", false))


## The fewest rolls from the start (DIRS: +u, -u, +v, -v).
static func solution(s: Dictionary) -> Array:
	if not s.data.has("ball"):
		return []
	return solve(int(s.data.n), _walls(s), _q(s.data.hole), _q(s.data.ball))


## The next roll from where the ball is (PuzzleHints): where to stand, where
## it stops.
static func step_hint(w, s: Dictionary) -> Dictionary:
	var out := {"text": "", "marks": []}
	var sol := solution(s)
	if sol.is_empty():
		out.text = "The ball cannot reach the hole from here: use the reset lever."
		return out
	var n := int(s.data.n)
	var d := int(sol[0])
	var at := _q(s.data.ball)
	var to := roll(n, _walls(s), _q(s.data.hole), at, d)
	var stand := square_box(w, s, n, at - DIRS[d], 0, 0)
	out.text = "Push the ball from the marked side (%d roll%s to go)." % [sol.size(), "s" if sol.size() > 1 else ""]
	out.marks.append([PuzzleHints.over_box(w, stand), "STAND HERE"])
	out.marks.append([PuzzleHints.over_box(w, square_box(w, s, n, to, 0, 0)), "STOPS HERE"])
	return out


static func readout(w, c: Vector3i) -> Array[String]:
	var out: Array[String] = ["RMB: it rolls away from you until something stops it"]
	var s := PuzzleSites.site_of(w, c)
	if not s.is_empty() and s.data.has("best"):
		out.append("%d rolls made; it can be done in %d from the start" % [int(s.data.get("rolls", 0)), int(s.data.best)])
	return out


# --- the look ----------------------------------------------------------------------

static func build(w, root: Node3D, _box: AABB) -> void:
	var stud: float = w._stud
	var body := StaticBody3D.new()
	body.collision_layer = Layers.WORLD
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var sph := SphereShape3D.new()
	sph.radius = stud * 0.9
	shape.shape = sph
	shape.position = Vector3(0, sph.radius, 0)
	body.add_child(shape)
	root.add_child(body)
	var mi := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = stud * 0.9
	mesh.height = stud * 1.8
	mi.mesh = mesh
	mi.position = Vector3(0, mesh.radius, 0)
	mi.material_override = w._mat(COLOUR, 0.55)
	root.add_child(mi)
	# A band round it, so a roll reads as one.
	var band := MeshInstance3D.new()
	var tor := TorusMesh.new()
	tor.inner_radius = stud * 0.86
	tor.outer_radius = stud * 0.95
	band.mesh = tor
	band.position = mi.position
	band.rotation.x = PI * 0.5
	band.material_override = w._mat(PuzzleSites.GOLD.darkened(0.3), 0.5)
	root.add_child(band)
