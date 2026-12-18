class_name PuzzleStatues
extends RefCounted
## STATUES (Docs/MinePuzzles.md 4.3, 4.10, 17): a 2 x 2 stone figure two
## bricks tall -- a knight, a queen, or an idol that points -- and three kinds.
##
##   knight    KNIGHT'S PATH: an 8 x 8 board of 2-stud squares (6 x 6 at
##             difficulty 0). Safe squares are stone, the rest sunk a plate
##             into dark stone (height and colour: 2.7), the goal is gold.
##             Walk the knight to the gold square in knight's moves, landing
##             only on safe ones; landing on a sunk one sends it back to its
##             start ("[the floor gives -- the knight is back at its start]").
##   queens    N QUEENS: an n x n chequered board (5, 6, 8 by difficulty), a
##             queen or two fixed to it (they do not move), the others waiting
##             on a bench in front. Place them so no two share a row, a
##             column or a diagonal.
##   point     POINT THE STATUES: idols in a row, each with a symbol on its
##             base; a tablet in the middle of each side of the site with a
##             symbol. Turn each idol to face the tablet with its symbol.
##
## Moving (the user, 2026-12-12, MinePuzzles.md 7 q8: the board moves it):
## RMB on a statue picks it up (it glows); RMB on a square of the board puts
## it there, if its piece may go there (a knight's L, any empty square for a
## queen). RMB on it again puts it down where it is. An idol turns instead:
## RMB a quarter right, shift + RMB left.
##
## Reaches the world only through `w` (MinePuzzles.md 11).

const KINDS := ["knight", "queens", "point"]
const ITEM := &"statue"
## Studs a board square.
const SQ := 2
const KNIGHT_JUMPS := [Vector2i(1, 2), Vector2i(2, 1), Vector2i(2, -1), Vector2i(1, -2),
		Vector2i(-1, -2), Vector2i(-2, -1), Vector2i(-2, 1), Vector2i(-1, 2)]
const STONE := Color(0.82, 0.8, 0.74)
const DARK := Color(0.28, 0.27, 0.27)


static func is_kind(kind: String) -> bool:
	return KINDS.has(kind)


static func _mat_named(name: String) -> int:
	var m := Array(BrickTerrain.material_names()).find(name)
	return m if m > 0 else PuzzleSites.temple_material()


# --- the board -----------------------------------------------------------------

## The board: [u0, v0, n] (studs of the site; n squares a side).
static func board(s: Dictionary) -> Array:
	var n := int(s.data.get("n", 8))
	@warning_ignore("integer_division")
	var u0 := (PuzzleSites.SIZE - n * SQ) / 2
	return [u0, PuzzleSites.SIZE - 1 - n * SQ, n]


## Square (i, j)'s studs: [lo, hi] plate cells, from the floor's top up `dy0`..`dy1`.
static func square_box(w, s: Dictionary, q: Vector2i, dy0: int, dy1: int) -> Array:
	var b := board(s)
	var a: Vector3i = PuzzleSites.at(w, s, int(b[0]) + q.x * SQ, int(b[1]) + q.y * SQ, dy0)
	var c: Vector3i = PuzzleSites.at(w, s, int(b[0]) + q.x * SQ + SQ - 1, int(b[1]) + q.y * SQ + SQ - 1, dy1)
	return [PuzzleSites._min(a, c), PuzzleSites._max(a, c)]


## The square holding plate cell `c` (the floor or what stands on it), or (-1, -1).
static func square_at(w, s: Dictionary, c: Vector3i) -> Vector2i:
	var b := board(s)
	var n := int(b[2])
	for j in n:
		for i in n:
			var bx := square_box(w, s, Vector2i(i, j), -3, 2)
			var lo: Vector3i = bx[0]
			var hi: Vector3i = bx[1]
			if c.x >= lo.x and c.x <= hi.x and c.z >= lo.z and c.z <= hi.z and c.y >= lo.y and c.y <= hi.y + 6:
				return Vector2i(i, j)
	return Vector2i(-1, -1)


static func _put_statue(w, s: Dictionary, lo: Vector3i, hi: Vector3i, f: int, extra: Dictionary) -> Vector3i:
	var c := PuzzleSlide.anchor(w, lo, hi, f)
	PuzzleSites._put(w, s, c, ITEM, f, 0, extra)
	return c


## A statue to square `q`, standing on the floor (facing the solve brick).
static func _place_on(w, s: Dictionary, q: Vector2i, extra: Dictionary) -> Vector3i:
	var bx := square_box(w, s, q, 0, 0)
	var back := PuzzleSites.SIDES.find(-PuzzleSites.SIDES[int(s.facing)])
	return _put_statue(w, s, bx[0], bx[1], back, extra)


## The statue numbered `k` of a site (its cell), or far away.
static func statue_of(w, s: Dictionary, k: int) -> Vector3i:
	for c in s.devs:
		if w.devices.has(c) and w.devices[c].item == ITEM and int(w.devices[c].get("k", -1)) == k:
			return c
	return Vector3i(1 << 30, 0, 0)


## The floor's top plate of square `q` laid in `mat`; `sunk`: taken out (a
## plate lower), the plate under it `mat`.
static func _floor(w, s: Dictionary, q: Vector2i, mat: int, sunk := false) -> void:
	var bx := square_box(w, s, q, -1, -1)
	if sunk:
		w._edited(w.clear_fn.call(bx[0], bx[1]))
		var under := square_box(w, s, q, -2, -2)
		w._edited(w.lay_fn.call(under[0], under[1], mat))
	else:
		w._edited(w.lay_fn.call(bx[0], bx[1], mat))


# --- making ----------------------------------------------------------------------

static func make(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	match str(s.kind):
		"knight":
			_make_knight(w, s, rng)
		"queens":
			_make_queens(w, s, rng)
		"point":
			_make_point(w, s, rng)


static func _make_knight(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var dif := int(s.difficulty)
	var n := 6 if dif <= 0 else 8
	var want: int = [3, 5, 7][clampi(dif, 0, 2)]
	for attempt in 200:
		var start := Vector2i(rng.randi_range(0, n - 1), rng.randi_range(0, n - 1))
		var walk: Array = [start]
		var seen := {start: true}
		for k in want:
			var nexts: Array = []
			for d in KNIGHT_JUMPS:
				var q: Vector2i = walk[-1] + d
				if q.x >= 0 and q.y >= 0 and q.x < n and q.y < n and not seen.has(q):
					nexts.append(q)
			if nexts.is_empty():
				break
			var q2: Vector2i = nexts[rng.randi_range(0, nexts.size() - 1)]
			walk.append(q2)
			seen[q2] = true
		if walk.size() < want + 1:
			continue
		# Decoys: more safe squares, so the path is not just "the safe ones".
		var safe := seen.duplicate()
		var extra := floori(n * n / 4.0)
		for k in extra * 3:
			if safe.size() >= walk.size() + extra:
				break
			safe[Vector2i(rng.randi_range(0, n - 1), rng.randi_range(0, n - 1))] = true
		var path := knight_path(n, safe, start, walk[-1])
		if path.size() - 1 < want - 1:
			continue   # a short cut through the decoys: lay another
		s.data = {"n": n, "start": [start.x, start.y], "goal": [walk[-1].x, walk[-1].y],
				"safe": safe.keys().map(func(q): return [q.x, q.y]), "path": path.map(func(q): return [q.x, q.y]),
				"held": -1}
		var stone := PuzzleSites.temple_material()
		var dark := _mat_named("dark stone")   # obsidian draws magenta on the ground (no texture set)
		var gold := _mat_named("gold ore")
		for j in n:
			for i in n:
				var q := Vector2i(i, j)
				if q == walk[-1]:
					_floor(w, s, q, gold)
				elif safe.has(q):
					_floor(w, s, q, stone)
				else:
					_floor(w, s, q, dark, true)
		_place_on(w, s, start, {"k": 0, "piece": "knight", "at": [start.x, start.y]})
		_tablet(w, s, "WALK THE KNIGHT TO THE GOLD SQUARE.\nRIGHT-CLICK IT, THEN A SQUARE.\nTHE SUNK BLACK SQUARES GIVE WAY.")
		return
	push_warning("PuzzleStatues: no knight's path in 200 tries")


## The fewest knight's moves from `a` to `b` over the safe squares: the
## squares, `a` first; [] if none.
static func knight_path(n: int, safe: Dictionary, a: Vector2i, b: Vector2i) -> Array:
	var prev := {a: a}
	var queue: Array = [a]
	var h := 0
	while h < queue.size():
		var p: Vector2i = queue[h]
		h += 1
		if p == b:
			var out: Array = [b]
			while out[0] != a:
				out.push_front(prev[out[0]])
			return out
		for d in KNIGHT_JUMPS:
			var q: Vector2i = p + d
			if q.x >= 0 and q.y >= 0 and q.x < n and q.y < n and safe.has(q) and not prev.has(q):
				prev[q] = p
				queue.append(q)
	return []


static func _make_queens(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var dif := int(s.difficulty)
	var n: int = [5, 6, 8][clampi(dif, 0, 2)]
	var sol := queens_solution(n, rng)
	var fixed := 1 if dif < 2 else 2
	var order := range(n)
	PuzzleSites._shuffle(order, rng)
	var fixed_rows: Array = order.slice(0, fixed)
	s.data = {"n": n, "answer": sol, "fixed": fixed_rows, "held": -1}
	var light := PuzzleSites.temple_material()
	var dark := _mat_named("dark stone")
	for j in n:
		for i in n:
			_floor(w, s, Vector2i(i, j), dark if (i + j) % 2 == 1 else light)
	# The fixed queens on their squares; the rest on the bench before the board.
	var k := 0
	for r in n:
		if fixed_rows.has(r):
			var q := Vector2i(int(sol[r]), r)
			_place_on(w, s, q, {"k": k, "piece": "queen", "fixed": true, "at": [q.x, q.y]})
			k += 1
	var b := board(s)
	var bench_v := int(b[1]) - SQ - 1
	var back := PuzzleSites.SIDES.find(-PuzzleSites.SIDES[int(s.facing)])
	var slot := 0
	for r in n:
		if fixed_rows.has(r):
			continue
		var u := 3 + slot * SQ   # side by side, clear of the rules tablet at (1, 1)
		slot += 1
		var lo: Vector3i = PuzzleSites.at(w, s, u, bench_v)
		var hi: Vector3i = PuzzleSites.at(w, s, u + 1, bench_v + 1)
		_put_statue(w, s, PuzzleSites._min(lo, hi), PuzzleSites._max(lo, hi), back,
				{"k": k, "piece": "queen", "at": []})
		k += 1
	_tablet(w, s, "PLACE THE QUEENS:\nNO TWO IN A ROW, A COLUMN\nOR ON A DIAGONAL.\nRIGHT-CLICK ONE, THEN A SQUARE.")


## One answer to n queens (one per row: its column), found by a search that
## tries the columns in a random order.
static func queens_solution(n: int, rng: RandomNumberGenerator) -> Array:
	var cols := range(n)
	var out: Array = []
	var orders: Array = []
	for r in n:
		var o := cols.duplicate()
		PuzzleSites._shuffle(o, rng)
		orders.append(o)
	_place_queen(n, 0, out, orders)
	return out


static func _place_queen(n: int, r: int, out: Array, orders: Array) -> bool:
	if r == n:
		return true
	for c in orders[r]:
		var ok := true
		for r2 in out.size():
			var c2 := int(out[r2])
			if c2 == c or absi(c2 - c) == r - r2:
				ok = false
				break
		if ok:
			out.append(c)
			if _place_queen(n, r + 1, out, orders):
				return true
			out.pop_back()
	return false


static func _make_point(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var dif := int(s.difficulty)
	var count: int = [3, 4, 6][clampi(dif, 0, 2)]
	var syms := range(PuzzleSites.SYMBOLS.size())
	PuzzleSites._shuffle(syms, rng)
	# A tablet in the middle of each side, facing in; the site's sides by
	# facing (world): the tablet on side `f` is what a statue facing `f` sees.
	var f0 := int(s.facing)
	var right: int = w.right_of(f0)
	var sides := [f0, right, PuzzleSites.SIDES.find(-PuzzleSites.SIDES[f0]), PuzzleSites.SIDES.find(-PuzzleSites.SIDES[right])]
	var last := PuzzleSites.SIZE - 1
	@warning_ignore("integer_division")
	var mid := PuzzleSites.SIZE / 2 - 1
	var spots := {f0: Vector2i(mid, last), right: Vector2i(last, mid)}
	spots[sides[2]] = Vector2i(mid, 1)
	spots[sides[3]] = Vector2i(0, mid)
	var by_side := {}
	for i in 4:
		var f: int = sides[i]
		by_side[f] = int(syms[i])
		var face := PuzzleSites.SIDES.find(-PuzzleSites.SIDES[f])
		PuzzleSites._put(w, s, PuzzleSites.at(w, s, spots[f].x, spots[f].y), &"clue_tile", face, 0,
				{"sym": int(syms[i]), "text": ""})
	var want: Array = []
	@warning_ignore("integer_division")
	var u0: int = (PuzzleSites.SIZE - (count * 3 - 1)) / 2
	for k in count:
		var f: int = sides[rng.randi_range(0, 3)]
		want.append(f)
		var start: int = sides[rng.randi_range(0, 3)]
		while start == f:
			start = sides[rng.randi_range(0, 3)]
		var lo: Vector3i = PuzzleSites.at(w, s, u0 + k * 3, 9)
		var hi: Vector3i = PuzzleSites.at(w, s, u0 + k * 3 + 1, 10)
		_put_statue(w, s, PuzzleSites._min(lo, hi), PuzzleSites._max(lo, hi), start,
				{"k": k, "piece": "idol", "sym": int(by_side[f])})
	s.data = {"want": want}


## A tablet near the solve brick with the rules (read out by RMB).
static func _tablet(w, s: Dictionary, text: String) -> void:
	var back := PuzzleSites.SIDES.find(-PuzzleSites.SIDES[int(s.facing)])
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, 1, 1), &"clue_tile", back, 0, {"text": text})


# --- using -----------------------------------------------------------------------

## RMB on a statue. An idol turns; a chess piece is picked up or put down.
static func use(w, c: Vector3i, d: Dictionary, how: String) -> bool:
	if how == "turn":
		return false
	var s := PuzzleSites.site_of(w, c)
	if str(d.get("piece", "")) == "idol" or s.is_empty() or bool(s.solved):
		return turn(w, c, -1 if how == "use2" else 1)
	if bool(d.get("fixed", false)):
		PuzzleSites.say(w, "[it is fixed to the floor]")
		return false
	var k := int(d.get("k", -1))
	var held := int(s.data.get("held", -1))
	if held == k:
		_hold(w, s, -1)
		PuzzleSites.say(w, "[the %s settles]" % str(d.piece))
		return true
	_hold(w, s, k)
	PuzzleSites.say(w, "[the %s lifts -- right-click a square]" % str(d.piece))
	return true


static func _hold(w, s: Dictionary, k: int) -> void:
	var was := int(s.data.get("held", -1))
	s.data.held = k
	for i in [was, k]:
		var c := statue_of(w, s, int(i))
		if w.devices.has(c):
			w._show_device(c)


## A statue turned a quarter on its square.
static func turn(w, c: Vector3i, dir: int) -> bool:
	var d: Dictionary = w.devices[c]
	var cells: Array = w.cells_of(c, d.item, int(d.facing))
	var lo: Vector3i = cells[0]
	var hi: Vector3i = cells[0]
	for k in cells:
		lo = PuzzleSites._min(lo, k)
		hi = PuzzleSites._max(hi, k)
	var f := int(d.facing)
	var nf: int = w.right_of(f) if dir > 0 else PuzzleSites.SIDES.find(-PuzzleSites.SIDES[w.right_of(f)])
	PuzzleSites.relay(w, c, PuzzleSlide.anchor(w, lo, hi, nf), nf, false)
	PuzzleSites.say(w, "[stone grinds]")
	PuzzleSites.touched(w, PuzzleSlide.anchor(w, lo, hi, nf))
	return true


## RMB on the board's floor with a statue held: it goes there if it may.
static func use_cell(w, s: Dictionary, c: Vector3i, _how: String) -> bool:
	var q := square_at(w, s, c)
	if q.x < 0:
		return false
	var k := int(s.data.get("held", -1))
	if k < 0:
		return false
	return move(w, s, k, q)


## Statue `k` to square `q`, by its piece's rule. True if it moved.
static func move(w, s: Dictionary, k: int, q: Vector2i) -> bool:
	var c := statue_of(w, s, k)
	if not w.devices.has(c):
		return false
	var d: Dictionary = w.devices[c]
	var at: Array = d.get("at", [])
	var from := Vector2i(int(at[0]), int(at[1])) if at.size() == 2 else Vector2i(-99, -99)
	if q == from:
		return false
	for k2 in s.devs:
		if w.devices.has(k2) and w.devices[k2].item == ITEM and k2 != c:
			var a2: Array = w.devices[k2].get("at", [])
			if a2.size() == 2 and Vector2i(int(a2[0]), int(a2[1])) == q:
				PuzzleSites.say(w, "[a statue stands there]")
				return false
	if str(d.piece) == "knight" and not KNIGHT_JUMPS.has(q - from):
		PuzzleSites.say(w, "[a knight moves in an L: two one way, one the other]")
		return false
	var bx := square_box(w, s, q, 0, 0)
	var f := int(d.facing)
	var nc := PuzzleSlide.anchor(w, bx[0], bx[1], f)
	for x in range(bx[0].x, bx[1].x + 1):
		for z in range(bx[0].z, bx[1].z + 1):
			for y in w.plates_of(ITEM):
				var cell := Vector3i(x, bx[0].y + y, z)
				var dv = w._device_at(cell)
				if w._solid(cell) or (dv != null and dv != c):
					PuzzleSites.say(w, "[something is in the way]")
					return false
	_hold(w, s, -1)
	nc = PuzzleSites.relay(w, c, nc, f, true)
	w.devices[nc]["at"] = [q.x, q.y]
	s.dirty = true
	s.moved = true
	if str(s.kind) == "knight":
		var safe := {}
		for a in s.data.safe:
			safe[Vector2i(int(a[0]), int(a[1]))] = true
		if not safe.has(q):
			# The floor gives: back to its start.
			var st := Vector2i(int(s.data.start[0]), int(s.data.start[1]))
			var sb := square_box(w, s, st, 0, 0)
			nc = PuzzleSites.relay(w, nc, PuzzleSlide.anchor(w, sb[0], sb[1], f), f, true)
			w.devices[nc]["at"] = [st.x, st.y]
			PuzzleSites.say(w, "[the floor gives -- the knight is back at its start]")
			PuzzleSites.wrong(w, s)
			return true
	PuzzleSites.say(w, "[the %s sets down]" % str(d.piece))
	return true


# --- checking ----------------------------------------------------------------------

static func check(w, s: Dictionary) -> bool:
	match str(s.kind):
		"knight":
			var c := statue_of(w, s, 0)
			if not w.devices.has(c):
				return false
			var at: Array = w.devices[c].get("at", [])
			return at.size() == 2 and int(at[0]) == int(s.data.goal[0]) and int(at[1]) == int(s.data.goal[1])
		"queens":
			var qs: Array = []
			for c in s.devs:
				if w.devices.has(c) and w.devices[c].item == ITEM:
					var at: Array = w.devices[c].get("at", [])
					if at.size() != 2:
						return false
					qs.append(Vector2i(int(at[0]), int(at[1])))
			if qs.size() != int(s.data.n):
				return false
			for a in qs.size():
				for b in range(a + 1, qs.size()):
					var p: Vector2i = qs[a]
					var q: Vector2i = qs[b]
					if p.x == q.x or p.y == q.y or absi(p.x - q.x) == absi(p.y - q.y):
						return false
			return true
		"point":
			var want: Array = s.data.get("want", [])
			for k in want.size():
				var c := statue_of(w, s, k)
				if not w.devices.has(c) or int(w.devices[c].facing) != int(want[k]):
					return false
			return not want.is_empty()
	return false


## The answer: knight -> the squares; queens -> [statue, i, j] for the ones on
## the bench; point -> the facing each idol wants.
static func solution(w, s: Dictionary) -> Array:
	match str(s.kind):
		"knight":
			return (s.data.get("path", []) as Array).duplicate(true)
		"queens":
			var out: Array = []
			var free_rows: Array = []
			for r in int(s.data.n):
				if not (s.data.fixed as Array).has(r):
					free_rows.append(r)
			var i := 0
			for c in s.devs:
				if w.devices.has(c) and w.devices[c].item == ITEM and not bool(w.devices[c].get("fixed", false)):
					var r: int = free_rows[i]
					out.append([int(w.devices[c].k), int(s.data.answer[r]), r])
					i += 1
			return out
		"point":
			return (s.data.get("want", []) as Array).duplicate()
	return []


# --- the look ------------------------------------------------------------------------

## A plinth; the figure built by `show` from the record (its piece is set
## after the device is placed).
static func build(w, root: Node3D, turn_node: Node3D, box: AABB) -> void:
	var plate: float = w._plate
	w._add_box(root, Vector3(box.size.x * 0.9, plate * 0.8, box.size.z * 0.9), Vector3(0, plate * 0.4, 0),
			w._mat(PuzzleSites.TEMPLE.darkened(0.2), 0.8))
	var fig := Node3D.new()
	fig.name = "Figure"
	turn_node.add_child(fig)
	var sym := Node3D.new()
	sym.name = "Symbol"
	sym.position = Vector3(float(w._stud) * 0.55, plate * 0.8, 0)   # on the plinth, at its front
	turn_node.add_child(sym)


static func show(w, d: Dictionary, node: Node3D) -> void:
	var fig := node.get_node_or_null("Turn/Figure") as Node3D
	if fig == null:
		return
	var piece := str(d.get("piece", "idol"))
	var held := false
	var s: Dictionary = w.sites.get(int(d.get("site", -1)), {})
	if not s.is_empty() and s.data.has("held"):
		held = int(s.data.held) == int(d.get("k", -2))
	var key := "%s|%s|%s" % [piece, held, bool(d.get("fixed", false))]
	if str(fig.get_meta("key", "")) == key:
		return
	fig.set_meta("key", key)
	for ch in fig.get_children():
		ch.queue_free()
	var stud: float = w._stud
	var plate: float = w._plate
	var col := DARK if bool(d.get("fixed", false)) else STONE
	var mat: StandardMaterial3D = w._mat(col, 0.6)
	if held:
		mat.emission_enabled = true
		mat.emission = Color(1.0, 0.8, 0.35)
		mat.emission_energy_multiplier = 1.5
	fig.position.y = plate * (1.5 if held else 0.0)   # lifted a little while held
	var base := plate * 0.8
	match piece:
		"knight":
			w._add_box(fig, Vector3(stud * 1.1, plate * 2.2, stud * 1.0), Vector3(0, base + plate * 1.1, 0), mat)
			var head: MeshInstance3D = w._add_box(fig, Vector3(stud * 1.1, plate * 1.6, stud * 0.7),
					Vector3(stud * 0.25, base + plate * 2.9, 0), mat)
			head.rotation.z = -0.5
			w._add_box(fig, Vector3(stud * 0.5, plate * 0.7, stud * 0.6), Vector3(stud * 0.7, base + plate * 3.0, 0), mat)
		"queen":
			var cyl := CylinderMesh.new()
			cyl.top_radius = stud * 0.35
			cyl.bottom_radius = stud * 0.6
			cyl.height = plate * 3.4
			var mi := MeshInstance3D.new()
			mi.mesh = cyl
			mi.material_override = mat
			mi.position.y = base + plate * 1.7
			fig.add_child(mi)
			var crown := CylinderMesh.new()
			crown.top_radius = stud * 0.5
			crown.bottom_radius = stud * 0.3
			crown.height = plate * 0.8
			crown.radial_segments = 8
			var ci := MeshInstance3D.new()
			ci.mesh = crown
			ci.material_override = w._mat(PuzzleSites.GOLD, 0.35) if not bool(d.get("fixed", false)) else mat
			ci.position.y = base + plate * 3.8
			fig.add_child(ci)
		_:
			# An idol: a body, a head, an arm pointing to its front (+x).
			w._add_box(fig, Vector3(stud * 1.0, plate * 2.6, stud * 1.2), Vector3(-stud * 0.1, base + plate * 1.3, 0), mat)
			w._add_box(fig, Vector3(stud * 0.8, plate * 1.4, stud * 0.8), Vector3(-stud * 0.1, base + plate * 3.3, 0), mat)
			w._add_box(fig, Vector3(stud * 0.25, plate * 0.4, stud * 0.3), Vector3(stud * 0.35, base + plate * 3.4, 0), mat)
			w._add_box(fig, Vector3(stud * 1.1, plate * 0.5, stud * 0.3), Vector3(stud * 0.55, base + plate * 2.2, stud * 0.35),
					w._mat(PuzzleSites.GOLD, 0.35))
	PuzzleSites._show_symbol(w, node.get_node_or_null("Turn/Symbol") as Node3D, int(d.get("sym", -1)))


static func readout(d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	match str(d.get("piece", "")):
		"idol":
			out.append("an idol: RMB turns it right, shift+RMB left")
			if d.has("sym"):
				out.append(PuzzleSites.symbol_name(int(d.sym)))
		_:
			out.append("a %s%s: RMB picks it up, then RMB a square" % [str(d.get("piece", "statue")),
					" (fixed)" if bool(d.get("fixed", false)) else ""])
	return out
