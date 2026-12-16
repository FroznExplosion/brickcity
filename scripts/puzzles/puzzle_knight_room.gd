class_name PuzzleKnightRoom
extends RefCounted
## BE THE KNIGHT (Docs/MinePuzzles.md 4.16, 21.4): a room puzzle where the
## player is the knight. An 8 x 8 board of KNIGHT TILES (4 x 4 studs, a
## plate thick) over a pit two bricks deep, inside the room's walls.
##
##   the tiles   stone: safe; dark with a red cross: they give way; gold: the
##               goal; the start (by the entrance) ringed in gold.
##   a landing   standing on a closed tile you were not on. Legal: the start
##               from the entrance, or a SAFE tile a knight's move from the
##               last one. Then every tile but your own and the knight's moves
##               from it opens (two leaves swing down): the only way on is a
##               run-jump over the open tile (about 1.4 m) onto the next.
##               Not legal: that tile opens under you.
##   the pit     fallen in, the whole board stays open until you are out of
##               it, back at floor level off the board (the entrance); then
##               every tile shuts and you start again.
##   solved      a legal landing on the gold tile. The board shuts for good.
##
## Generated as the statue knight's path (17) at 8 x 8 from a start on the
## front row (column 1 or 6): a random knight's walk of 3 / 5 / 7 moves made safe, decoys
## added, laid again if they give a short cut. Reaches the world only
## through `w` (MinePuzzles.md 11).

const KINDS := ["knight_room"]
const ITEM := &"knight_tile"
## Tiles a side, studs a tile, the wall's studs.
const N := 8
const SQ := 4
const WALL := 2
## The pit's plates under the floor top, and its floor's.
const PIT := 6
const DEEP := 9
## The wall's plates over the floor.
const TALL := 12
const JUMPS := PuzzleStatues.KNIGHT_JUMPS
const STONE := Color(0.8, 0.78, 0.72)
const DARK := Color(0.24, 0.23, 0.23)
const CROSS := Color(0.78, 0.14, 0.12)
## A landing: the feet within this of the tiles' top (m); below it by FALLEN: in the pit.
const LAND_M := 0.12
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
	var dif := int(s.difficulty)
	var want: int = [3, 5, 7][clampi(dif, 0, 2)]
	for attempt in 200:
		# The start on the front row, off the middle: the entrance is clear
		# of the solve brick and its reset lever.
		var start := Vector2i(1 if rng.randi() % 2 == 0 else 6, 0)
		var walk: Array = [start]
		var seen := {start: true}
		for k in want:
			var nexts: Array = []
			for d in JUMPS:
				var q: Vector2i = walk[-1] + d
				if q.x >= 0 and q.y >= 0 and q.x < N and q.y < N and not seen.has(q):
					nexts.append(q)
			if nexts.is_empty():
				break
			var q2: Vector2i = nexts[rng.randi_range(0, nexts.size() - 1)]
			walk.append(q2)
			seen[q2] = true
		if walk.size() < want + 1:
			continue
		var safe := seen.duplicate()
		var extra := N * N / 4
		for k in extra * 3:
			if safe.size() >= walk.size() + extra:
				break
			safe[Vector2i(rng.randi_range(0, N - 1), rng.randi_range(0, N - 1))] = true
		var path := PuzzleStatues.knight_path(N, safe, start, walk[-1])
		if path.size() - 1 < want - 1:
			continue   # a short cut through the decoys: lay another
		var goal: Vector2i = walk[-1]
		s.data = {"n": N, "start": [start.x, start.y], "goal": [goal.x, goal.y],
				"safe": safe.keys().map(func(q): return [q.x, q.y]),
				"path": path.map(func(q): return [q.x, q.y]),
				"at": [NONE.x, NONE.y], "fallen": false, "reached": false}
		_lay(w, s)
		for j in N:
			for i in N:
				var q := Vector2i(i, j)
				var role := "goal" if q == goal else ("start" if q == start else ("safe" if safe.has(q) else "bad"))
				var bx := tile_box(w, s, q)
				var c := PuzzleSlide.anchor(w, bx[0], bx[1], int(s.facing))
				PuzzleSites._put(w, s, c, ITEM, int(s.facing), 0, {"piece": role, "at": [i, j]})
		_tablet(w, s)
		return
	push_warning("PuzzleKnightRoom: no knight's walk in 200 tries")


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
			{"text": "BE THE KNIGHT.\nLAND ONLY A KNIGHT'S MOVE AWAY,\nNEVER ON A CROSS. REACH THE GOLD."})


# --- the tick ------------------------------------------------------------------

## Is there an unsolved knight room with the player near (the wiring keeps
## ticking for it)?
static func live(w) -> bool:
	var p := Vector3.INF
	for id in w.sites:
		var s: Dictionary = w.sites[id]
		if bool(s.solved) or not is_kind(str(s.kind)):
			continue
		if p == Vector3.INF:
			p = PuzzleBlocks._player(w)
			if p == Vector3.INF:
				return false
		var lo: Vector3i = s.lo
		var hi: Vector3i = s.hi
		var x := p.x / float(w._stud)
		var z := p.z / float(w._stud)
		if x >= lo.x - 8 and x <= hi.x + 9 and z >= lo.z - 8 and z <= hi.z + 9:
			return true
	return false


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
			s.data.fallen = false
			s.data.at = [NONE.x, NONE.y]
			_set_open(w, s, func(_q2): return false)
			PuzzleSites.say(w, "[stone grinds -- the tiles close]")
		return
	if q == NONE:
		if at != NONE and p.y >= top - FALLEN_M:
			# Off the board at floor level (back at the entrance, on the wall):
			# the board shuts, start again.
			s.data.at = [NONE.x, NONE.y]
			_set_open(w, s, func(_q2): return false)
			PuzzleSites.say(w, "[stone grinds -- the tiles close]")
		return
	if p.y < top - FALLEN_M:
		s.data.fallen = true
		s.data.at = [NONE.x, NONE.y]
		_set_open(w, s, func(_q2): return true)
		PuzzleSites.say(w, "[you fall -- climb out by the entrance to try again]")
		return
	if absf(p.y - top) > LAND_M or q == at:
		return
	var c := tile_dev(w, s, q)
	if not w.devices.has(c) or bool(w.devices[c].on):
		return   # an open tile: falling through it
	var safe := _safe(s)
	var start := _q(s.data.start)
	var legal := (at == NONE and q == start) or (at != NONE and is_jump(at, q) and safe.has(q))
	s.moved = true
	if not legal:
		w.devices[c].on = true
		w._show_device(c)
		PuzzleSites.say(w, "[crack -- the tile gives way]" if not safe.has(q) else "[crack -- not a knight's move]")
		return
	s.data.at = [q.x, q.y]
	if q == _q(s.data.goal):
		s.data.reached = true
		s.dirty = true
		_set_open(w, s, func(_q2): return false)
		return
	_set_open(w, s, func(q2): return q2 != q and not is_jump(q, q2))
	PuzzleSites.say(w, "[thud -- the tiles around you drop open]")


static func _safe(s: Dictionary) -> Dictionary:
	var out := {}
	for a in s.data.get("safe", []):
		out[_q(a)] = true
	return out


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
	out.append({"safe": "a safe tile", "bad": "a tile that gives way", "goal": "the goal",
			"start": "the start"}.get(role, "a knight tile"))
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
## the pit), the role's mark on top: a red cross, a gold ring, gold studs.
static func _leaves(w, root: Node3D, role: String) -> void:
	for k in 2:
		var old := root.get_node_or_null("Leaf%d" % k)
		if old != null:
			root.remove_child(old)
			old.queue_free()
	var stud: float = w._stud
	var plate: float = w._plate
	var side := float(root.get_meta("side", stud * SQ))
	var half := side * 0.5
	var colour: Color = {"bad": DARK, "goal": PuzzleSites.GOLD}.get(role, STONE)
	var mat = w._mat(colour, 0.85)
	var mark = w._mat(CROSS if role == "bad" else PuzzleSites.GOLD, 0.5)
	for k in 2:
		var sg := -1.0 if k == 0 else 1.0
		var hinge := Node3D.new()
		hinge.name = "Leaf%d" % k
		hinge.position = Vector3(sg * half, plate * 0.5, 0)
		root.add_child(hinge)
		w._add_box(hinge, Vector3(half * 0.985, plate * 0.96, side * 0.985), Vector3(-sg * half * 0.5, 0, 0), mat)
		match role:
			"bad":
				# A cross, each leaf its half: in the root's frame bars from the
				# middle to (sg a, +-a); the leaf's frame is less the hinge.
				var a := half * 0.62
				for zs in [-1.0, 1.0]:
					var bar: MeshInstance3D = w._add_box(hinge, Vector3(a * 1.414, plate * 0.2, stud * 0.24),
							Vector3(sg * a * 0.5 - sg * half, plate * 0.55, zs * a * 0.5), mark)
					bar.rotation.y = atan2(-zs, sg)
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
	root.set_meta("role", role)


static func show(w, d: Dictionary, node: Node3D) -> void:
	var role := str(d.get("piece", "safe"))
	if str(node.get_meta("role", "")) != role:
		_leaves(w, node, role)
	var open := bool(d.on)
	for k in 2:
		var leaf := node.get_node_or_null("Leaf%d" % k) as Node3D
		if leaf != null:
			leaf.rotation.z = (PI * 0.5 if k == 1 else -PI * 0.5) if open else 0.0
	var body := node.get_node_or_null("Body") as StaticBody3D
	if body != null:
		body.collision_layer = 0 if open else Layers.WORLD
