class_name PuzzleKnightRoom
extends RefCounted
## REMEMBER THE WAY (Docs/MinePuzzles.md 21.16; was "be the knight", 21.4 --
## the kind keeps its name, `knight_room`, for saves and the wrench). An 8 x 8
## board of floor TILES (4 x 4 studs, a plate thick) over a pit two bricks
## deep, inside the room's walls. The user, 2026-12-21: the knight's jumps
## were not plausible (a 3.1 m sprint-jump from one tile over open ones, and
## decoys that led nowhere); "more of a memory game where the path is set
## and can be memorized then once the player jumps to next square all turn
## grey".
##
##   the way     a path of plain steps (to the tile ahead, behind or to a
##               side, never a corner) from the START (by the entrance,
##               ringed in gold) to the GOAL (gold), 6 / 9 / 12 steps by
##               difficulty, never touching itself (one way to read it).
##   shown       before you step off the start, the way's tiles are marked:
##               pale gold, each with its number. Step onto the second tile
##               and every mark fades: the floor is all grey but the goal.
##   a landing   standing on a shut tile you were not on. The start from the
##               entrance, or any tile of the way: safe (back along it too).
##               Any other tile gives way under you (its leaves swing down).
##   the pit     fallen in, out again by the entrance: the board shuts and
##               the marks show again; start over.
##   solved      the goal reached. The board shuts for good.
##
## Generated as a random walk from a start on the front row (column 1 or
## 6). Reaches the world only through `w` (MinePuzzles.md 11).

const KINDS := ["knight_room"]
const ITEM := &"knight_tile"
## The board: N x N tiles of SQ studs, a WALL each side.
const N := 8
const SQ := 4
const WALL := 2
## The pit's depth under the tiles' top (plates) and its floor's.
const PIT := 6
const DEEP := 9
## The room's air over the board (plates).
const TALL := 12
const JUMPS := PuzzleStatues.KNIGHT_JUMPS
const STEPS := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
## The way's length (steps) by difficulty.
const LENGTHS := [6, 9, 12]
const STONE := Color(0.8, 0.78, 0.72)
const MARKED := Color(0.93, 0.8, 0.45)
## A landing: the feet within this of the tiles' top (m); below it by FALLEN: in the pit.
const LAND_M := 0.12
## Over a tile that gave way this many ticks (0.8 s) and not down: caught by the
## hands on the wall (a ledge grab). It counts as the fall.
const CATCH_TICKS := 8
const FALLEN_M := 0.3
const NONE := Vector2i(-1, -1)


static func is_kind(kind: String) -> bool:
	return KINDS.has(kind)


# --- the board -----------------------------------------------------------------

## Tile q's plate cells (u, v of the site, at the floor's top plate): [lo, hi].
static func tile_box(w, s: Dictionary, q: Vector2i) -> Array:
	var a: Vector3i = PuzzleSites.at(w, s, WALL + q.x * SQ, WALL + q.y * SQ, -1)
	var b: Vector3i = PuzzleSites.at(w, s, WALL + q.x * SQ + SQ - 1, WALL + q.y * SQ + SQ - 1, -1)
	return [PuzzleSites._min(a, b), PuzzleSites._max(a, b)]


## The site's (u, v) of plate cell `c` (its x, z).
static func uv_of(w, s: Dictionary, c: Vector3i) -> Vector2i:
	var f := int(s.facing)
	var d: Vector3i = c - Vector3i(s.start)
	var r: Vector3i = PuzzleSites.SIDES[w.right_of(f)]
	var fw: Vector3i = PuzzleSites.SIDES[f]
	return Vector2i(d.x * r.x + d.z * r.z, d.x * fw.x + d.z * fw.z)


## The tile under (u, v), or NONE off the board.
static func tile_at_uv(uv: Vector2i) -> Vector2i:
	var a := uv - Vector2i(WALL, WALL)
	if a.x < 0 or a.y < 0 or a.x >= N * SQ or a.y >= N * SQ:
		return NONE
	@warning_ignore("integer_division")
	return Vector2i(a.x / SQ, a.y / SQ)


static func tile_dev(w, s: Dictionary, q: Vector2i) -> Vector3i:
	for c in s.devs:
		if w.devices.has(c) and w.devices[c].item == ITEM and PuzzleSites._ints(w.devices[c].get("at", [])) == [q.x, q.y]:
			return c
	return Vector3i(1 << 30, 0, 0)


static func _q(a) -> Vector2i:
	return Vector2i(int(a[0]), int(a[1])) if a is Array and a.size() == 2 else NONE


static func is_jump(a: Vector2i, b: Vector2i) -> bool:
	return JUMPS.has(b - a)


## The entrance: the front wall's gap, in front of the start tile (u0, u1).
static func gap(s: Dictionary) -> Vector2i:
	var st := _q(s.data.get("start", []))
	return Vector2i(WALL + st.x * SQ, WALL + st.x * SQ + SQ - 1)


# --- making ----------------------------------------------------------------------

static func make(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var want: int = LENGTHS[clampi(int(s.difficulty), 0, 2)]
	for attempt in 400:
		# The start on the front row, off the middle: the entrance is clear
		# of the solve brick and its reset lever.
		var start := Vector2i(1 if rng.randi() % 2 == 0 else 6, 0)
		var walk: Array = [start]
		var seen := {start: true}
		for k in want:
			var here: Vector2i = walk[-1]
			var nexts: Array = []
			for d in STEPS:
				var q: Vector2i = here + d
				if q.x < 0 or q.y < 0 or q.x >= N or q.y >= N or seen.has(q):
					continue
				# Never beside an earlier tile of the way: one way to read it.
				var touches := false
				for d2 in STEPS:
					var r: Vector2i = q + d2
					if r != here and seen.has(r):
						touches = true
				if touches:
					continue
				nexts.append(q)
				if d == Vector2i(0, 1):
					nexts.append(q)   # on into the room, more often
			if nexts.is_empty():
				break
			var q2: Vector2i = nexts[rng.randi_range(0, nexts.size() - 1)]
			walk.append(q2)
			seen[q2] = true
		if walk.size() < want + 1 or Vector2i(walk[-1]).y < 3:
			continue
		var goal: Vector2i = walk[-1]
		s.data = {"n": N, "start": [start.x, start.y], "goal": [goal.x, goal.y],
				"path": walk.map(func(q): return [q.x, q.y]),
				"at": [NONE.x, NONE.y], "fallen": false, "reached": false, "shown": true}
		_lay(w, s)
		if not spread:
			lay_tiles(w, s, 0, N * N)
		return
	push_warning("PuzzleKnightRoom: no way in 400 tries")


## On: `make` leaves the tiles to who asked (PuzzleTemple._lay_hall, a few a
## frame: all 64 are ~12 ms).
static var spread := false


## Tiles `from` up to `to` (row by row), the tablet after the last. True when it is.
static func lay_tiles(w, s: Dictionary, from: int, to: int) -> bool:
	if not s.data.has("path"):
		return true
	for k in range(from, mini(to, N * N)):
		@warning_ignore("integer_division")
		var q := Vector2i(k % N, k / N)
		var idx := index_of(s, q)
		var role := "goal" if q == _q(s.data.goal) else ("start" if idx == 0 else ("path" if idx >= 0 else "plain"))
		var bx := tile_box(w, s, q)
		var c := PuzzleSlide.anchor(w, bx[0], bx[1], int(s.facing))
		PuzzleSites._put(w, s, c, ITEM, int(s.facing), 0, {"piece": role, "at": [q.x, q.y], "num": idx + 1, "lit": true})
	if to < N * N:
		return false
	_tablet(w, s)
	return true


## The ground: the pit under the board (its floor stone), the room's walls
## with the entrance gap in front of the start tile. All sealed; the pit is
## filled again when the site is laid anew (`fill`).
static func _lay(w, s: Dictionary) -> void:
	var stone := PuzzleSites.temple_material()
	var last := WALL + N * SQ - 1
	var p0: Vector3i = PuzzleSites.at(w, s, WALL, WALL, -PIT)
	var p1: Vector3i = PuzzleSites.at(w, s, last, last, -1)
	var plo := PuzzleSites._min(p0, p1)
	var phi := PuzzleSites._max(p0, p1)
	var f0: Vector3i = PuzzleSites.at(w, s, WALL, WALL, -DEEP)
	var f1: Vector3i = PuzzleSites.at(w, s, last, last, -PIT - 1)
	w._edited(w.lay_fn.call(PuzzleSites._min(f0, f1), PuzzleSites._max(f0, f1), stone))
	w._edited(w.clear_fn.call(plo, phi))
	s.made.append([PuzzleSites._min(f0, f1), PuzzleSites._max(f0, f1)])
	s.data["fill"] = [PuzzleSites._v(plo), PuzzleSites._v(phi)]
	var g := gap(s)
	PuzzleSites.room_shell(w, s, -DEEP, TALL, g.x, g.y)
	# A niche for the rule tablet in the front wall, left of the entrance.
	var n0: Vector3i = PuzzleSites.at(w, s, g.x - 2, 0, 0)
	var n1: Vector3i = PuzzleSites.at(w, s, g.x - 1, 0, 6)
	w._edited(w.clear_fn.call(PuzzleSites._min(n0, n1), PuzzleSites._max(n0, n1)))


static func _tablet(w, s: Dictionary) -> void:
	var g := gap(s)
	var back := PuzzleSites.SIDES.find(-PuzzleSites.SIDES[int(s.facing)])
	var n0: Vector3i = PuzzleSites.at(w, s, g.x - 2, 0, 0)
	var n1: Vector3i = PuzzleSites.at(w, s, g.x - 1, 0, 0)
	var c := PuzzleSlide.anchor(w, PuzzleSites._min(n0, n1), PuzzleSites._max(n0, n1), back)
	PuzzleSites._put(w, s, c, &"clue_tile", back, 0,
			{"text": "REMEMBER THE WAY.\nTHE MARKED TILES ARE SAFE, 1 TO %d.\nSTEP OFF THE START: THE MARKS FADE.\nANY OTHER TILE GIVES WAY." % ((s.data.path as Array).size() - 1)})


# --- the tick ------------------------------------------------------------------

## Each tick of an unsolved knight room: where the player's feet are.
static func tend(w, s: Dictionary) -> void:
	if not s.data.has("start"):
		return
	var p := PuzzleBlocks._player(w)
	if p == Vector3.INF:
		return
	step(w, s, p)


## The rules for feet at `p` (terrain frame, m): the probes call it too.
static func step(w, s: Dictionary, p: Vector3) -> void:
	var top := float(Vector3i(s.solve).y) * float(w._plate)
	var cell := Vector3i(floori(p.x / float(w._stud)), 0, floori(p.z / float(w._stud)))
	var uv := uv_of(w, s, cell)
	var q := tile_at_uv(uv)
	var at := _q(s.data.at)
	if bool(s.data.fallen):
		if q == NONE and p.y >= top - FALLEN_M:
			_start_again(w, s)
		return
	if q == NONE:
		if at != NONE and p.y >= top - FALLEN_M:
			# Off the board at floor level (back at the entrance, on the wall).
			_start_again(w, s)
		return
	if p.y < top - FALLEN_M:
		_fall(w, s)
		return
	var under := tile_dev(w, s, q)
	if w.devices.has(under) and bool(w.devices[under].on):
		# Over a tile that gave way: falling, or hanging on the wall beside it.
		s.data["caught"] = int(s.data.get("caught", 0)) + 1
		if int(s.data.caught) >= CATCH_TICKS:
			_fall(w, s)
		return
	s.data["caught"] = 0
	if absf(p.y - top) > LAND_M or q == at:
		return
	var c := under
	if not w.devices.has(c):
		return
	var idx := index_of(s, q)
	var legal := (at == NONE and idx == 0) or (at != NONE and idx >= 0)
	s.moved = true
	if not legal:
		w.devices[c].on = true
		w._show_device(c)
		PuzzleSites.say(w, "[crack -- the tile gives way]")
		PuzzleSites.wrong(w, s)
		return
	s.data.at = [q.x, q.y]
	if idx >= 1 and bool(s.data.get("shown", true)):
		s.data.shown = false
		_set_marks(w, s, false)
		PuzzleSites.say(w, "[the marks fade -- remember the way]")
	if q == _q(s.data.goal):
		s.data.reached = true
		s.dirty = true
		_set_open(w, s, func(_q2): return false)


## Fallen (or hanging over the pit): every tile opens till you are out again.
static func _fall(w, s: Dictionary) -> void:
	s.data.fallen = true
	s.data["caught"] = 0
	s.data.at = [NONE.x, NONE.y]
	_set_open(w, s, func(_q2): return true)
	PuzzleSites.say(w, "[you fall -- climb out by the entrance to try again]")


## Back to the start: the board shut, off it, the marks shown again.
static func _start_again(w, s: Dictionary) -> void:
	s.data.fallen = false
	s.data.at = [NONE.x, NONE.y]
	_set_open(w, s, func(_q2): return false)
	if not bool(s.data.get("shown", true)):
		s.data.shown = true
		_set_marks(w, s, true)
	PuzzleSites.say(w, "[stone grinds -- the tiles close, the marks come back]")


## Tile q's place on the way (0 the start), or -1.
static func index_of(s: Dictionary, q: Vector2i) -> int:
	var path: Array = s.data.get("path", [])
	for i in path.size():
		if _q(path[i]) == q:
			return i
	return -1


## The way's marks shown or faded on every tile (a tile's `lit`).
static func _set_marks(w, s: Dictionary, on: bool) -> void:
	for c in s.devs:
		if w.devices.has(c) and w.devices[c].item == ITEM and bool(w.devices[c].get("lit", false)) != on:
			w.devices[c].lit = on
			w._show_device(c)


## The marks lit again (a hint, PuzzleHints): they fade as before, once the
## player steps past the start.
static func show_marks(w, s: Dictionary) -> void:
	s.data["shown"] = true
	_set_marks(w, s, true)


## Every tile opened or shut by `open_of(q)`.
static func _set_open(w, s: Dictionary, open_of: Callable) -> void:
	for c in s.devs:
		if not w.devices.has(c) or w.devices[c].item != ITEM:
			continue
		var d: Dictionary = w.devices[c]
		var o: bool = open_of.call(_q(PuzzleSites._ints(d.get("at", []))))
		if bool(d.on) != o:
			d.on = o
			w._show_device(c)
	w._logic_dirty = true


static func check(_w, s: Dictionary) -> bool:
	return bool(s.data.get("reached", false))


## The answer: the tiles to land on, the start first.
static func solution(s: Dictionary) -> Array:
	return (s.data.get("path", []) as Array).duplicate()


static func readout(w, c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var role := str(d.get("piece", ""))
	var marked := role == "path" and bool(d.get("lit", false))
	out.append({"goal": "the goal", "start": "the start"}.get(role, ("a marked tile, step %d" % int(d.get("num", 0)))
			if marked else "a floor tile"))
	out.append("open" if bool(d.on) else "shut")
	var s := PuzzleSites.site_of(w, c)
	if not s.is_empty() and s.data.has("at") and _q(s.data.at) != NONE:
		out.append("you stand on %s" % str(s.data.at))
	return out


# --- the look --------------------------------------------------------------------

## A collider while shut. The leaves are laid by `show` (the tile's role is
## set after the device is placed).
static func build(w, root: Node3D, box: AABB) -> void:
	var body := StaticBody3D.new()
	body.name = "Body"
	body.collision_layer = Layers.WORLD
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(box.size.x, w._plate, box.size.z)
	shape.shape = bs
	shape.position = Vector3(0, w._plate * 0.5, 0)
	body.add_child(shape)
	root.add_child(body)
	root.set_meta("side", box.size.x)


## Two leaves hinged at the tile's left and right edges (they swing down into
## the pit), the role's mark on top: a gold ring (the start), gold studs (the
## goal); a tile of the way while the marks show is pale gold, its number
## over it.
static func _leaves(w, root: Node3D, role: String, marked: bool, num: int) -> void:
	for k in 2:
		var old := root.get_node_or_null("Leaf%d" % k)
		if old != null:
			root.remove_child(old)
			old.queue_free()
	var old_n := root.get_node_or_null("Num")
	if old_n != null:
		root.remove_child(old_n)
		old_n.queue_free()
	var stud: float = w._stud
	var plate: float = w._plate
	var side := float(root.get_meta("side", stud * SQ))
	var half := side * 0.5
	var colour: Color = PuzzleSites.GOLD if role == "goal" else (MARKED if marked and role == "path" else STONE)
	var mat = w._mat(colour, 0.85)
	var mark = w._mat(PuzzleSites.GOLD, 0.5)
	for k in 2:
		var sg := -1.0 if k == 0 else 1.0
		var hinge := Node3D.new()
		hinge.name = "Leaf%d" % k
		hinge.position = Vector3(sg * half, plate * 0.5, 0)
		root.add_child(hinge)
		w._add_box(hinge, Vector3(half * 0.985, plate * 0.96, side * 0.985), Vector3(-sg * half * 0.5, 0, 0), mat)
		match role:
			"start":
				var r := half * 0.9
				w._add_box(hinge, Vector3(stud * 0.2, plate * 0.2, r * 2.0), Vector3(sg * r - sg * half, plate * 0.55, 0), mark)
				for zs in [-1.0, 1.0]:
					w._add_box(hinge, Vector3(r, plate * 0.2, stud * 0.2), Vector3(sg * r * 0.5 - sg * half, plate * 0.55, zs * r), mark)
			"goal":
				for zs in [-1.0, 1.0]:
					var cyl := CylinderMesh.new()
					cyl.top_radius = stud * 0.3
					cyl.bottom_radius = stud * 0.3
					cyl.height = plate * 0.5
					var mi := MeshInstance3D.new()
					mi.mesh = cyl
					mi.material_override = mat
					mi.position = Vector3(-sg * half * 0.5, plate * 0.7, zs * stud)
					hinge.add_child(mi)
	if marked and role == "path":
		var lab := Label3D.new()
		lab.name = "Num"
		lab.text = str(num - 1)
		lab.font_size = 96
		lab.pixel_size = 0.006
		lab.outline_size = 10
		lab.modulate = Color(0.35, 0.22, 0.05)
		lab.outline_modulate = Color(1.0, 0.95, 0.8)
		lab.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lab.position = Vector3(0, plate + 0.18, 0)
		root.add_child(lab)
	root.set_meta("look", "%s|%s|%d" % [role, marked, num])


static func show(w, d: Dictionary, node: Node3D) -> void:
	var role := str(d.get("piece", "plain"))
	var marked := bool(d.get("lit", false))
	var num := int(d.get("num", 0))
	if str(node.get_meta("look", "")) != "%s|%s|%d" % [role, marked, num]:
		_leaves(w, node, role, marked, num)
	var open := bool(d.on)
	var lab := node.get_node_or_null("Num") as Label3D
	if lab != null:
		lab.visible = not open
	for k in 2:
		var leaf := node.get_node_or_null("Leaf%d" % k) as Node3D
		if leaf != null:
			leaf.rotation.z = (PI * 0.5 if k == 1 else -PI * 0.5) if open else 0.0
	var body := node.get_node_or_null("Body") as StaticBody3D
	if body != null:
		body.collision_layer = 0 if open else Layers.WORLD
