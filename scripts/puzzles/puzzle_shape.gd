class_name PuzzleShape
extends RefCounted
## SHAPE / MOULD (Docs/MinePuzzles.md 4.2, 16): a FRAME inlaid in the site's
## floor (a ring of dark stone round N x N studs) and a MURAL -- a clue tablet
## at the site's far end with the shape raised on its face. Build that shape in
## the frame with bricks, one course on the floor; the door opens.
##
##   check     the frame's studs that have a brick on the floor (its bottom
##             plate solid) against the shape: the same studs, anywhere in the
##             frame, and nothing else there. Difficulty 0-1: any of the four
##             turns counts; 2: only as the mural shows it (the mural's right
##             is the site's right, its top the far end). Never mirrored.
##             What stands on that first course does not count. Read on the
##             CPU only (`w._solid`), when the ground in the site changed
##             (`ground_changed`, from MineWiring.check).
##   generate  a random polyomino of the frame's studs, grown stud by stud
##             from one (connected), from the seed. The mural is drawn from
##             the same cells. The answer: those cells where they were grown.
##
## Reaches the world only through `w` (MinePuzzles.md 11).

const KINDS := ["shape"]
## Difficulty -> [frame side, fewest studs, most studs].
const SIZES := [[6, 4, 5], [6, 6, 8], [8, 9, 12]]


static func is_kind(kind: String) -> bool:
	return KINDS.has(kind)


## The frame: [u0, v0, n] in the site's studs.
static func frame(s: Dictionary) -> Array:
	var n := int(s.data.get("n", 6))
	@warning_ignore("integer_division")
	var u0 := (PuzzleSites.SIZE - n) / 2
	return [u0, 5, n]


static func make(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var g: Array = SIZES[clampi(int(s.difficulty), 0, SIZES.size() - 1)]
	var n := int(g[0])
	var k := rng.randi_range(int(g[1]), int(g[2]))
	var cells := grow(n, k, rng)
	s.data = {"n": n, "cells": cells.map(func(c): return [c.x, c.y]), "turns": int(s.difficulty) < 2}
	var fr := frame(s)
	var u0: int = fr[0]
	var v0: int = fr[1]
	# The ring of dark stone round the frame, inlaid in the floor's top plate.
	var dark := Array(BrickTerrain.material_names()).find("dark stone")
	if dark <= 0:
		dark = PuzzleSites.temple_material()
	for r in [[u0 - 1, v0 - 1, u0 + n, v0 - 1], [u0 - 1, v0 + n, u0 + n, v0 + n],
			[u0 - 1, v0, u0 - 1, v0 + n - 1], [u0 + n, v0, u0 + n, v0 + n - 1]]:
		var a: Vector3i = PuzzleSites.at(w, s, int(r[0]), int(r[1]), -1)
		var b: Vector3i = PuzzleSites.at(w, s, int(r[2]), int(r[3]), -1)
		w._edited(w.lay_fn.call(PuzzleSites._min(a, b), PuzzleSites._max(a, b), dark))
	# The mural at the far end, facing back to the solve brick.
	var back := PuzzleSites.SIDES.find(-PuzzleSites.SIDES[int(s.facing)])
	@warning_ignore("integer_division")
	var mu := PuzzleSites.SIZE / 2 - 1
	var hint := "BUILD THIS SHAPE IN THE FRAME,\nONE BRICK HIGH. %s" % \
			("ANY TURN WILL DO." if bool(s.data.turns) else "TURNED AS SHOWN.")
	# The mural's cells across its face: its right is the site's right
	# (+u), its top the far end (+v).
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, mu + 1, PuzzleSites.SIZE - 2), &"clue_tile", back, 0,
			{"text": hint, "shape": s.data.cells.duplicate(true), "n": n})


## A random polyomino of `k` studs in an n x n square, grown from one stud
## (each new stud beside one already in, at random).
static func grow(n: int, k: int, rng: RandomNumberGenerator) -> Array:
	var start := Vector2i(rng.randi_range(0, n - 1), rng.randi_range(0, n - 1))
	var got := {start: true}
	var out: Array = [start]
	var tries := 0
	while out.size() < k and tries < 4000:
		tries += 1
		var p: Vector2i = out[rng.randi_range(0, out.size() - 1)]
		var q: Vector2i = p + [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)][rng.randi_range(0, 3)]
		if q.x < 0 or q.y < 0 or q.x >= n or q.y >= n or got.has(q):
			continue
		got[q] = true
		out.append(q)
	return out


## The cells moved so their lowest corner is (0, 0), sorted: a shape's form
## whatever its place.
static func normal(cells: Array) -> Array:
	if cells.is_empty():
		return []
	var lo := Vector2i(1 << 30, 1 << 30)
	for c in cells:
		lo = Vector2i(mini(lo.x, c.x), mini(lo.y, c.y))
	var out: Array = cells.map(func(c): return Vector2i(c.x - lo.x, c.y - lo.y))
	out.sort_custom(func(a, b): return a.x < b.x or (a.x == b.x and a.y < b.y))
	return out


## The cells turned a quarter (x, y) -> (y, -x).
static func turned(cells: Array) -> Array:
	return cells.map(func(c): return Vector2i(c.y, -c.x))


## Do `built` cells make the shape `want` (moved anywhere; any turn when
## `turns`)?
static func same(built: Array, want: Array, turns: bool) -> bool:
	if built.size() != want.size():
		return false
	var b := normal(built)
	var t := want
	for k in (4 if turns else 1):
		if normal(t) == b:
			return true
		t = turned(t)
	return false


## The frame's studs with a brick on the floor, in the frame's own cells.
static func built(w, s: Dictionary) -> Array:
	var fr := frame(s)
	var out: Array = []
	for u in int(fr[2]):
		for v in int(fr[2]):
			if w._solid(PuzzleSites.at(w, s, int(fr[0]) + u, int(fr[1]) + v)):
				out.append(Vector2i(u, v))
	return out


static func check(w, s: Dictionary) -> bool:
	if not s.data.has("cells"):
		return false
	var want: Array = (s.data.cells as Array).map(func(a): return Vector2i(int(a[0]), int(a[1])))
	return same(built(w, s), want, bool(s.data.turns))


## The studs to fill, as the site's own (u, v): the shape where it grew.
static func solution(s: Dictionary) -> Array:
	var fr := frame(s)
	return (s.data.get("cells", []) as Array).map(func(a): return [int(fr[0]) + int(a[0]), int(fr[1]) + int(a[1])])


# --- the mural ------------------------------------------------------------------

## A clue tablet with a shape: the shape's studs raised on its face, gold on
## dark stone, in an n x n square (drawn by PuzzleSites.show).
static func draw(w, d: Dictionary, node: Node3D) -> void:
	var old := node.get_node_or_null("Mural")
	if old != null:
		return
	var n := int(d.get("n", 6))
	var height: float = float(w.plates_of(d.item)) * float(w._plate)
	var f := int(d.facing)
	var front := Vector3(PuzzleSites.SIDES[f])
	# Who reads it faces it: their right is the tablet's left.
	var right := -Vector3(PuzzleSites.SIDES[w.right_of(f)])
	var stud: float = w._stud
	var plate: float = w._plate
	var mural := Node3D.new()
	mural.name = "Mural"
	# Face plane: the tablet's slab sits a little behind its middle (build).
	var mid := Vector3(0, height * 0.55, 0) + front * stud * 0.06
	mural.position = mid
	node.add_child(mural)
	var span := minf(height * 0.8, stud * 1.8)
	var cell := span / float(n)
	var back_mat: StandardMaterial3D = w._mat(Color(0.18, 0.16, 0.14), 0.8)
	var gold: StandardMaterial3D = w._mat(PuzzleSites.GOLD, 0.35)
	var bg: MeshInstance3D = w._add_box(mural, Vector3.ONE, Vector3.ZERO, back_mat)
	bg.scale = (right.abs() * span * 1.04 + Vector3(0, span * 1.04, 0) + front.abs() * plate * 0.1)
	# Centred on the face (where it grew in the square is no clue).
	var lo := Vector2(1e9, 1e9)
	var hi := Vector2(-1e9, -1e9)
	for a in d.get("shape", []):
		lo = Vector2(minf(lo.x, int(a[0])), minf(lo.y, int(a[1])))
		hi = Vector2(maxf(hi.x, int(a[0])), maxf(hi.y, int(a[1])))
	var mid_c := (lo + hi) * 0.5
	for a in d.get("shape", []):
		var x := (float(int(a[0])) - mid_c.x) / float(n)
		var y := (float(int(a[1])) - mid_c.y) / float(n)
		var p := right * x * span + Vector3(0, y * span, 0) + front * plate * 0.08
		var b: MeshInstance3D = w._add_box(mural, Vector3.ONE, p, gold)
		b.scale = right.abs() * cell * 0.9 + Vector3(0, cell * 0.9, 0) + front.abs() * plate * 0.12
