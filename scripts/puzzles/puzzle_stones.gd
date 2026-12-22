class_name PuzzleStones
extends RefCounted
## STACKING STONES (Docs/MinePuzzles.md 21.19; the user, 2026-12-22: new
## puzzle kinds for the temples). Three stone plinths in a row; round stones
## of N sizes on them, never a bigger one on a smaller one.
##
##   move     RMB a plinth: its top stone is lifted (it floats over it,
##            glowing); RMB another plinth: set down there, if the stone on
##            top there is bigger (or there is none). RMB the same plinth, or
##            shift+RMB any: put back. A stone on a smaller one: refused, a
##            wrong move (PuzzleSites.wrong: a temple's traps).
##   goal     every stone on the GOLD plinth (and none in the hand).
##   generate N = 3 / 4 / 5 stones by difficulty; every legal spread of them
##            (3^N) by its fewest moves from the goal (a search); the start a
##            spread BAND[difficulty] moves away, never one pile elsewhere
##            (that is only the textbook's). Solvable by construction (2.4).
##   hint     the fewest moves from the stones as they are (`step_hint`).
##
## Reaches the world only through `w` (MinePuzzles.md 11).

const KINDS := ["stones"]
const ITEM := &"stone_plinth"
## Plinths' middles (u), their v, studs a side.
const US := [4, 10, 16]
const V := 10
const SIDE := 3
## Fewest moves from the start to the goal, by difficulty.
const BAND := [Vector2i(4, 7), Vector2i(8, 15), Vector2i(16, 31)]
const COLOURS := [Color(0.85, 0.82, 0.74), Color(0.72, 0.6, 0.45), Color(0.55, 0.62, 0.7),
		Color(0.62, 0.5, 0.62), Color(0.5, 0.55, 0.42)]


static func is_kind(kind: String) -> bool:
	return kind in KINDS


# --- the model -----------------------------------------------------------------
# A spread: each stone's plinth, stone 0 the smallest ([p0, p1, ...]). On a
# plinth the stones lie biggest at the bottom: a spread is always legal.

static func code(spread: Array) -> int:
	var c := 0
	for i in range(spread.size() - 1, -1, -1):
		c = c * 3 + int(spread[i])
	return c


## The smallest stone on plinth p, or -1.
static func top(spread: Array, p: int) -> int:
	for i in spread.size():
		if int(spread[i]) == p:
			return i
	return -1


## Every move from a spread: [from, to].
static func moves(spread: Array) -> Array:
	var out: Array = []
	for a in 3:
		var ta := top(spread, a)
		if ta < 0:
			continue
		for b in 3:
			if b == a:
				continue
			var tb := top(spread, b)
			if tb < 0 or tb > ta:
				out.append([a, b])
	return out


static func moved(spread: Array, m: Array) -> Array:
	var out := spread.duplicate()
	out[top(spread, int(m[0]))] = int(m[1])
	return out


## The fewest moves from `spread` to all on `goal`: [[from, to], ...]; []
## when it is there.
static func solve(spread: Array, goal: int) -> Array:
	var n := spread.size()
	var want: Array = []
	want.resize(n)
	want.fill(goal)
	var target := code(want)
	var start := code(spread)
	if start == target:
		return []
	var prev := {start: null}
	var queue: Array = [spread]
	var head := 0
	while head < queue.size():
		var b: Array = queue[head]
		head += 1
		var bc := code(b)
		for m in moves(b):
			var nb := moved(b, m)
			var nc := code(nb)
			if prev.has(nc):
				continue
			prev[nc] = [bc, m]
			if nc == target:
				var out: Array = []
				var at = nc
				while prev[at] != null:
					out.push_front(prev[at][1])
					at = prev[at][0]
				return out
			queue.append(nb)
	return []


## Every spread by its fewest moves to all on `goal`: {code: [spread, d]}.
static func distances(n: int, goal: int) -> Dictionary:
	var start: Array = []
	start.resize(n)
	start.fill(goal)
	var out := {code(start): [start, 0]}
	var queue: Array = [start]
	var head := 0
	while head < queue.size():
		var b: Array = queue[head]
		head += 1
		var d := int(out[code(b)][1])
		for m in moves(b):
			var nb := moved(b, m)
			var nc := code(nb)
			if not out.has(nc):
				out[nc] = [nb, d + 1]
				queue.append(nb)
	return out


## The plinths' piles as sizes, bottom first ([[4, 2], [], [3, 1, 0]]).
static func piles(spread: Array) -> Array:
	var out: Array = [[], [], []]
	for i in range(spread.size() - 1, -1, -1):
		(out[int(spread[i])] as Array).append(i)
	return out


# --- the site --------------------------------------------------------------------

static func make(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var dif := clampi(int(s.difficulty), 0, 2)
	var n := 3 + dif
	var goal := rng.randi_range(0, 2)
	var band: Vector2i = BAND[dif]
	var pick: Array = []
	for e in distances(n, goal).values():
		var d := int(e[1])
		var sp: Array = e[0]
		if d < band.x or d > band.y:
			continue
		var one := true
		for i in sp.size():
			one = one and int(sp[i]) == int(sp[0])
		if not one:
			pick.append(e)
	if pick.is_empty():
		push_warning("PuzzleStones: no start for %d stones" % n)
		return
	var e2: Array = pick[rng.randi_range(0, pick.size() - 1)]
	s.data = {"n": n, "goal": goal, "spread": (e2[0] as Array).duplicate(), "hand": -1, "best": int(e2[1]), "moves": 0}
	var back := PuzzleSites.SIDES.find(-PuzzleSites.SIDES[int(s.facing)])
	for k in 3:
		var u: int = US[k] - 1
		var a: Vector3i = PuzzleSites.at(w, s, u, V - 1)
		var b: Vector3i = PuzzleSites.at(w, s, u + SIDE - 1, V + SIDE - 2)
		PuzzleSites._put(w, s, PuzzleSlide.anchor(w, PuzzleSites._min(a, b), PuzzleSites._max(a, b), 0), ITEM, 0, 0,
				{"k": k, "goal": k == goal})
	_sync(w, s)
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, 9, 3), &"clue_tile", back, 0, {"text":
			"STACK EVERY STONE ON THE GOLD PLINTH.\nRIGHT-CLICK A PLINTH: LIFT ITS TOP STONE.\nRIGHT-CLICK ANOTHER: SET IT DOWN.\nNEVER A BIGGER STONE ON A SMALLER ONE."})


static func plinth_of(w, s: Dictionary, k: int) -> Vector3i:
	for c in s.devs:
		if w.devices.has(c) and w.devices[c].item == ITEM and int(w.devices[c].get("k", -1)) == k:
			return c
	return Vector3i(1 << 30, 0, 0)


## Each plinth's record from the site's: its pile, whether its top is lifted.
static func _sync(w, s: Dictionary) -> void:
	var ps := piles(s.data.spread)
	for k in 3:
		var c := plinth_of(w, s, k)
		if not w.devices.has(c):
			continue
		w.devices[c]["stack"] = (ps[k] as Array).duplicate()
		w.devices[c]["lifted"] = int(s.data.hand) == k
		w._show_device(c)


static func use(w, c: Vector3i, d: Dictionary, how: String) -> bool:
	if how == "turn":
		return false
	var s := PuzzleSites.site_of(w, c)
	if s.is_empty() or bool(s.solved) or not s.data.has("spread"):
		PuzzleSites.say(w, "[the stones stay where they are]")
		return true
	var k := int(d.get("k", -1))
	var hand := int(s.data.hand)
	var spread: Array = s.data.spread
	if how == "use2" or hand == k:
		if hand >= 0:
			s.data.hand = -1
			PuzzleSites.say(w, "[the stone is set back down]")
			_sync(w, s)
		return true
	if hand < 0:
		if top(spread, k) < 0:
			PuzzleSites.say(w, "[nothing to lift]")
			return true
		s.data.hand = k
		PuzzleSites.say(w, "[a stone rises -- size %d of %d]" % [top(spread, k) + 1, spread.size()])
		_sync(w, s)
		return true
	var lifted := top(spread, hand)
	var under := top(spread, k)
	if under >= 0 and under < lifted:
		PuzzleSites.say(w, "[it will not sit on a smaller stone]")
		PuzzleSites.wrong(w, s)
		return true
	s.data.spread = moved(spread, [hand, k])
	s.data.hand = -1
	s.data.moves = int(s.data.get("moves", 0)) + 1
	PuzzleSites.say(w, "[stone on stone]")
	_sync(w, s)
	s.dirty = true
	s.moved = true
	return true


static func check(_w, s: Dictionary) -> bool:
	if not s.data.has("spread") or int(s.data.hand) >= 0:
		return false
	for p in s.data.spread:
		if int(p) != int(s.data.goal):
			return false
	return true


## The fewest moves from the start: [[from, to], ...] (plinths 0..2 left to right).
static func solution(s: Dictionary) -> Array:
	if not s.data.has("spread"):
		return []
	return solve(s.data.spread, int(s.data.goal))


## The next move from the stones as they are (PuzzleHints).
static func step_hint(w, s: Dictionary) -> Dictionary:
	var out := {"text": "", "marks": []}
	var sol := solution(s)
	var hand := int(s.data.get("hand", -1))
	if sol.is_empty():
		out.text = "Set the lifted stone down on the gold plinth." if hand >= 0 else "They are all on the gold plinth."
		return out
	var m: Array = sol[0]
	if hand >= 0 and hand != int(m[0]):
		out.text = "Put the lifted stone back first (shift+RMB)."
		out.marks.append([PuzzleHints.over(w, plinth_of(w, s, hand)), "PUT IT BACK"])
		return out
	out.text = "Move the top stone from the marked plinth to the other mark (%d move%s to go)." % [sol.size(), "s" if sol.size() > 1 else ""]
	if hand < 0:
		out.marks.append([PuzzleHints.over(w, plinth_of(w, s, int(m[0]))) + Vector3(0, 0.6, 0), "LIFT"])
	out.marks.append([PuzzleHints.over(w, plinth_of(w, s, int(m[1]))) + Vector3(0, 0.6, 0), "SET DOWN"])
	return out


static func readout(w, c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var st: Array = d.get("stack", [])
	out.append("stones %s (bottom to top)" % (" ".join(st.map(func(i): return str(int(i) + 1))) if not st.is_empty() else "none"))
	if bool(d.get("goal", false)):
		out.append("the gold plinth: stack them all here")
	if bool(d.get("lifted", false)):
		out.append("its top stone is lifted: RMB another plinth to set it down")
	var s := PuzzleSites.site_of(w, c)
	if not s.is_empty() and s.data.has("best"):
		out.append("%d moves made; it can be done in %d from the start" % [int(s.data.get("moves", 0)), int(s.data.best)])
	return out


# --- the look ----------------------------------------------------------------------

static func build(w, root: Node3D, box: AABB) -> void:
	var stud: float = w._stud
	var plate: float = w._plate
	var body := StaticBody3D.new()
	body.collision_layer = Layers.WORLD
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(box.size.x, plate * 2.0, box.size.z)
	shape.shape = bs
	shape.position = Vector3(0, plate, 0)
	body.add_child(shape)
	root.add_child(body)
	w._add_box(root, Vector3(box.size.x * 0.96, plate * 2.0, box.size.z * 0.96), Vector3(0, plate, 0),
			w._mat(PuzzleSites.TEMPLE, 0.75))
	var cap: MeshInstance3D = w._add_box(root, Vector3(box.size.x * 0.9, plate * 0.3, box.size.z * 0.9), Vector3(0, plate * 2.15, 0),
			w._mat(PuzzleSites.TEMPLE.darkened(0.2), 0.7))
	cap.name = "Cap"
	var post := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = stud * 0.12
	cyl.bottom_radius = stud * 0.12
	cyl.height = plate * 8.0
	post.mesh = cyl
	post.position = Vector3(0, plate * 2.0 + cyl.height * 0.5, 0)
	post.material_override = w._mat(Color(0.35, 0.3, 0.26), 0.6)
	root.add_child(post)
	var pile := Node3D.new()
	pile.name = "Pile"
	pile.position = Vector3(0, plate * 2.3, 0)
	root.add_child(pile)


static func show(w, d: Dictionary, node: Node3D) -> void:
	var cap := node.get_node_or_null("Cap") as MeshInstance3D
	if cap != null:
		var gold := bool(d.get("goal", false))
		if bool(cap.get_meta("gold", false)) != gold:
			cap.set_meta("gold", gold)
			cap.material_override = w._mat(PuzzleSites.GOLD if gold else PuzzleSites.TEMPLE.darkened(0.2), 0.4)
	var pile := node.get_node_or_null("Pile") as Node3D
	if pile == null:
		return
	var st: Array = d.get("stack", [])
	var lifted := bool(d.get("lifted", false))
	var key := "%s%s" % [str(st), lifted]
	if str(pile.get_meta("key", "")) == key:
		return
	pile.set_meta("key", key)
	for ch in pile.get_children():
		ch.queue_free()
	var stud: float = w._stud
	var plate: float = w._plate
	var y := 0.0
	for j in st.size():
		var size := int(st[j])
		var h := plate * 1.3
		var cyl := CylinderMesh.new()
		cyl.top_radius = stud * (0.42 + 0.2 * size)
		cyl.bottom_radius = cyl.top_radius
		cyl.height = h
		cyl.radial_segments = 20
		var mi := MeshInstance3D.new()
		mi.mesh = cyl
		var top_one := j == st.size() - 1
		var mat: StandardMaterial3D = w._mat(COLOURS[size % COLOURS.size()], 0.6)
		var lift := 0.0
		if top_one and lifted:
			mat = mat.duplicate()
			mat.emission_enabled = true
			mat.emission = Color(1.0, 0.85, 0.4)
			mat.emission_energy_multiplier = 0.6
			lift = plate * 4.0
		mi.material_override = mat
		mi.position = Vector3(0, y + h * 0.5 + lift, 0)
		pile.add_child(mi)
		var lab := Label3D.new()
		lab.text = str(size + 1)
		lab.font_size = 40
		lab.pixel_size = 0.003
		lab.outline_size = 6
		lab.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lab.modulate = Color(0.98, 0.95, 0.85)
		lab.position = Vector3(0, y + h * 0.5 + lift, cyl.top_radius + 0.02)
		pile.add_child(lab)
		y += h
