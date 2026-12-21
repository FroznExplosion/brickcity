class_name PuzzleAqueduct
extends RefCounted
## THE AQUEDUCT (Docs/MinePuzzles.md 4.1, 15): a 4 x 4 grid of 4-stud trough
## tiles inside a rim of stone two studs wide. A channel two studs wide runs
## through each tile (straight, bend, T or cross), walled a brick high. A
## SPOUT in the rim's left side, two or three BASINS (a notch in the rim, a
## pit a course deep) in the others. Turn the tiles so the water reaches every
## basin.
##
##   turning   RMB on any brick of a tile (its walls, the channel's floor):
##             the tile turns a quarter right; shift + RMB left. Its walls are
##             placed bricks turned by the wiring's mover (`w._move` with a
##             turn, MineWiring.md 37: the turntable's move, its stand-in
##             swinging). Not while someone stands in it or something that is
##             not its own is in it.
##   water     real water (BrickFluid). A single spout's water runs only five
##             studs (MineWater.md 4.1), so the site keeps a SOURCE in every
##             channel cell joined to the spout: as tiles turn, the channel
##             fills or runs dry as far as it is joined, and spills on into
##             the basins it reaches. The lava variant pours lava.
##   check     every basin joined to the spout through the tiles' channels
##             (the site's own model, CPU only).
##   generate  a random spanning tree of the grid from the spout's tile; the
##             paths from it to each basin's tile give those tiles their
##             pieces; the rest get decoys; every tile turned at random
##             (solvable by construction, 2.4). The answer: the turns each
##             tile on the paths needs.
##
##   wheel     (`wheel_aqueduct`, Docs/MineKinetics.md 10) the water one with a
##             WATER WHEEL standing in the first basin's pit, beside the water
##             that pours in, its axle out through the rim to a SPEEDOMETER
##             set in it. That basin's notch is shut by a SLUICE (a brick of
##             the tiles' sandstone) until the aqueduct is solved: the water
##             reaching it stands against it. Solved, the sluice is cut away
##             (`on_solved`), the water pours in past the wheel and it turns
##             for good (16 rpm, 512 SU); once the seal lifts the meter's
##             cell is where a player takes the power on.
##
## Reaches the world only through `w` (the wiring, untyped: MinePuzzles.md
## 11) and the fluid callables (a probe's own, else BrickFluid).

const KINDS := ["aqueduct", "lava_aqueduct", "wheel_aqueduct"]
const N := 4
const T := 4      ## studs a tile
const RIM := 2    ## studs of rim round the grid
## Sides, clockwise from above: +v (forward), +u (right), -v, -u. A turn
## right moves side k to k + 1.
const SIDE_UV := [Vector2i(0, 1), Vector2i(1, 0), Vector2i(0, -1), Vector2i(-1, 0)]
## Decoy pieces (masks over the sides): straight, bend, T.
const DECOYS := [0b0101, 0b0011, 0b0111]

## A probe's fluid: (course cell, fluid) places a source; (course cell) takes
## it. Else BrickFluid (only with a host: a world to put it in).
static var place_fn := Callable()
static var remove_fn := Callable()


static func is_kind(kind: String) -> bool:
	return KINDS.has(kind)


static func _fluid(s: Dictionary) -> int:
	return BrickFluid.LAVA if str(s.kind) == "lava_aqueduct" else BrickFluid.WATER


# --- the model ----------------------------------------------------------------

static func rotl(m: int, r: int) -> int:
	var k := posmod(r, 4)
	return ((m << k) | (m >> (4 - k))) & 0xF


## Tile (i, j)'s open sides now.
static func open_of(s: Dictionary, i: int, j: int) -> int:
	var t: Array = s.data.tiles[j * N + i]
	return rotl(int(t[0]), int(t[1]))


## The tiles the spout's water reaches, and the basins it reaches: [tiles
## (Vector2i -> true), basins reached (indices)].
static func reach(s: Dictionary) -> Array:
	var seen := {}
	var js := int(s.data.spout)
	var queue: Array = []
	if open_of(s, 0, js) & (1 << 3):
		seen[Vector2i(0, js)] = true
		queue.append(Vector2i(0, js))
	var h := 0
	while h < queue.size():
		var p: Vector2i = queue[h]
		h += 1
		var m := open_of(s, p.x, p.y)
		for k in 4:
			if not (m & (1 << k)):
				continue
			var q: Vector2i = p + SIDE_UV[k]
			if q.x < 0 or q.y < 0 or q.x >= N or q.y >= N or seen.has(q):
				continue
			if open_of(s, q.x, q.y) & (1 << ((k + 2) % 4)):
				seen[q] = true
				queue.append(q)
	var got: Array = []
	var basins: Array = s.data.basins
	for b in basins.size():
		var tile := Vector2i(int(basins[b][0]), int(basins[b][1]))
		if seen.has(tile) and open_of(s, tile.x, tile.y) & (1 << int(basins[b][2])):
			got.append(b)
	return [seen, got]


static func check(_w, s: Dictionary) -> bool:
	if not s.data.has("tiles"):
		return false
	return (reach(s)[1] as Array).size() == (s.data.basins as Array).size()


## The turns right each tile needs: [[i, j, turns], ...].
static func solution(s: Dictionary) -> Array:
	var out: Array = []
	var want: Dictionary = s.data.get("want", {})
	for key in want:
		var i := int(str(key).get_slice(",", 0))
		var j := int(str(key).get_slice(",", 1))
		var t: Array = s.data.tiles[j * N + i]
		for k in 4:
			if rotl(int(t[0]), int(t[1]) + k) == int(want[key]):
				if k > 0:
					out.append([i, j, k])
				break
	return out


# --- the site -------------------------------------------------------------------

## The base of the channels: the floor's top, raised to a whole course (water
## lives in courses) -- a plate cell y.
static func base_y(s: Dictionary) -> int:
	return ceili(Vector3i(s.solve).y / 3.0) * 3


## Site cell (u, v) at the channels' base + dy.
static func _at(w, s: Dictionary, u: int, v: int, dy := 0) -> Vector3i:
	var c: Vector3i = PuzzleSites.at(w, s, u, v)
	return Vector3i(c.x, base_y(s) + dy, c.z)


static func _box(w, s: Dictionary, u0: int, v0: int, u1: int, v1: int, dy0: int, dy1: int) -> Array:
	var a := _at(w, s, u0, v0, dy0)
	var b := _at(w, s, u1, v1, dy1)
	return [PuzzleSites._min(a, b), PuzzleSites._max(a, b)]


static func make(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var y0: int = Vector3i(s.solve).y
	var mat := PuzzleSites.temple_material()
	var last := PuzzleSites.SIZE - 1
	# The floor raised to a whole course where it is not one.
	var by := base_y(s)
	if by > y0:
		var fb := _box(w, s, 0, 0, last, last, y0 - by, -1)
		w._edited(w.lay_fn.call(fb[0], fb[1], mat))
	# Sealed: everything of the site from the pits' bottom to the walls' top.
	s.made.append(_box(w, s, 0, 0, last, last, -6, 2))
	# The layout.
	var basins_n := 2 if int(s.difficulty) < 2 else 3
	var spout := rng.randi_range(0, N - 1)
	var spots: Array = []
	for k in N:
		spots.append([N - 1, k, 1])   # +u side
		spots.append([k, N - 1, 0])   # +v side
		spots.append([k, 0, 2])       # -v side
	PuzzleSites._shuffle(spots, rng)
	var basins: Array = spots.slice(0, basins_n)
	var want := _paths(spout, basins, rng)
	var tiles: Array = []
	for j in N:
		for i in N:
			var key := "%d,%d" % [i, j]
			var m := int(want.get(key, DECOYS[rng.randi_range(0, DECOYS.size() - 1)]))
			tiles.append([m, 0])
	s.data = {"tiles": tiles, "spout": spout, "basins": basins, "want": want, "wet": []}
	# Turned at random, never already solved.
	for attempt in 40:
		for t in tiles:
			t[1] = rng.randi_range(0, 3)
		if not check(w, s):
			break
	_rim(w, s, mat)
	for j in N:
		for i in N:
			_lay_tile(w, s, i, j)
	if str(s.kind) == "wheel_aqueduct":
		_wheel(w, s)
	s.data.turns = solution(s).reduce(func(a, m): return a + int(m[2]), 0)
	refresh(w, s)


## Paths from the spout's tile to each basin's tile, on a random spanning
## tree of the grid: {"i,j": mask of the sides each tile on them needs}.
static func _paths(spout: int, basins: Array, rng: RandomNumberGenerator) -> Dictionary:
	# A random tree: Prim's from the spout's tile, edges in random order.
	var parent := {Vector2i(0, spout): Vector2i(-1, -1)}
	var frontier: Array = []
	for k in 4:
		frontier.append([Vector2i(0, spout), k])
	while not frontier.is_empty():
		var e: Array = frontier.pop_at(rng.randi_range(0, frontier.size() - 1))
		var q: Vector2i = (e[0] as Vector2i) + SIDE_UV[int(e[1])]
		if q.x < 0 or q.y < 0 or q.x >= N or q.y >= N or parent.has(q):
			continue
		parent[q] = e[0]
		for k in 4:
			frontier.append([q, k])
	var want := {}
	var _add := func(p: Vector2i, side: int) -> void:
		var key := "%d,%d" % [p.x, p.y]
		want[key] = int(want.get(key, 0)) | (1 << side)
	_add.call(Vector2i(0, spout), 3)   # the spout's side (-u)
	for b in basins:
		var p := Vector2i(int(b[0]), int(b[1]))
		_add.call(p, int(b[2]))
		while parent[p] != Vector2i(-1, -1):
			var up: Vector2i = parent[p]
			var side := SIDE_UV.find(up - p)
			_add.call(p, side)
			_add.call(up, (side + 2) % 4)
			p = up
	return want


## The rim: a course of stone two studs wide round the grid, with the
## spout's notch (and its water) and each basin's notch and pit.
static func _rim(w, s: Dictionary, mat: int) -> void:
	var last := PuzzleSites.SIZE - 1
	var e := RIM + N * T   # first stud past the grid
	for b in [[0, 0, last, RIM - 1], [0, e, last, last], [0, RIM, RIM - 1, e - 1], [e, RIM, last, e - 1]]:
		var bx := _box(w, s, b[0], b[1], b[2], b[3], 0, 2)
		w._edited(w.lay_fn.call(bx[0], bx[1], mat))
	# The spout's notch: the inner rim stud open at the spout's channel.
	var sv := RIM + int(s.data.spout) * T + 1
	var nb := _box(w, s, 1, sv, 1, sv + 1, 0, 2)
	w._edited(w.clear_fn.call(nb[0], nb[1]))
	# Each basin: its notch through the rim, a pit a course deep under it.
	for b in s.data.basins:
		var r := _basin_rect(b)
		var cut := _box(w, s, r[0], r[1], r[2], r[3], -3, 2)
		w._edited(w.clear_fn.call(cut[0], cut[1]))
		var under := _box(w, s, r[0], r[1], r[2], r[3], -6, -4)
		w._edited(w.lay_fn.call(under[0], under[1], mat))


## The wheel basin's parts: [wheel cell, meter cell, facing] (the first basin;
## the wheel in its pit's first stud, its axle out through the rim).
static func wheel_cells(w, s: Dictionary) -> Array:
	var b: Array = s.data.basins[0]
	var r := _basin_rect(b)
	var out_uv: Vector2i = [Vector2i(0, 1), Vector2i(1, 0), Vector2i(0, -1)][int(b[2])]
	var wc := _at(w, s, int(r[0]), int(r[1]), -3)
	var mc := _at(w, s, int(r[0]) + out_uv.x, int(r[1]) + out_uv.y, -3)
	var f: int = PuzzleSites.SIDES.find(mc - wc)
	return [wc, mc, f]


static func _wheel(w, s: Dictionary) -> void:
	var wcs := wheel_cells(w, s)
	var wc: Vector3i = wcs[0]
	var mc: Vector3i = wcs[1]
	w._edited(w.clear_fn.call(mc, mc + Vector3i(0, 2, 0)))
	PuzzleSites._put(w, s, wc, &"water_wheel", int(wcs[2]), 0, {"k": 0})
	PuzzleSites._put(w, s, mc, &"speedometer", int(wcs[2]), 0, {"k": 1})
	var sl := sluice_box(w, s)
	w._edited(w.lay_fn.call(sl[0], sl[1], wall_material()))


## The wheel basin's sluice: its notch through the inner rim, the channels'
## course.
static func sluice_box(w, s: Dictionary) -> Array:
	var r := _basin_rect(s.data.basins[0])
	return _box(w, s, int(r[0]), int(r[1]), int(r[2]), int(r[3]), 0, 2)


## Solved: a wheel aqueduct's sluice cut away (PuzzleSites.evaluate).
static func on_solved(w, s: Dictionary) -> void:
	if str(s.kind) != "wheel_aqueduct" or not s.data.has("basins"):
		return
	var sl := sluice_box(w, s)
	w._edited(w.clear_fn.call(sl[0], sl[1]))


## A basin's notch: the rim's inner stud at the tile's channel ([u0, v0, u1,
## v1]); the outer stud stays, so the water stays in the site.
static func _basin_rect(b: Array) -> Array:
	var i := int(b[0])
	var j := int(b[1])
	var e := RIM + N * T
	match int(b[2]):
		1:   # +u
			var v := RIM + j * T + 1
			return [e, v, e, v + 1]
		0:   # +v
			var u := RIM + i * T + 1
			return [u, e, u + 1, e]
		_:   # -v
			var u2 := RIM + i * T + 1
			return [u2, RIM - 1, u2 + 1, RIM - 1]


## A tile's walls for its open sides `m`: [a0, b0, a1, b1] local rectangles.
static func walls(m: int) -> Array:
	var out: Array = []
	for row in [[2, 0], [0, 3]]:   # -v at b 0, +v at b 3
		var b: int = row[1]
		if m & (1 << int(row[0])):
			out.append([0, b, 0, b])
			out.append([3, b, 3, b])
		else:
			out.append([0, b, 3, b])
	if not (m & (1 << 3)):
		out.append([0, 1, 0, 2])
	if not (m & (1 << 1)):
		out.append([3, 1, 3, 2])
	return out


## A tile's local open cells (where its water stands).
static func open_cells(m: int) -> Array:
	var shut := {}
	for r in walls(m):
		for a in range(int(r[0]), int(r[2]) + 1):
			for b in range(int(r[1]), int(r[3]) + 1):
				shut[Vector2i(a, b)] = true
	var out: Array = []
	for a in T:
		for b in T:
			if not shut.has(Vector2i(a, b)):
				out.append(Vector2i(a, b))
	return out


## The tiles' walls: sandstone on the stone floor and rim, so the channels
## read from above (a colour, but the walls' height says it too: 2.7).
static func wall_material() -> int:
	var m := Array(BrickTerrain.material_names()).find("sandstone")
	return m if m > 0 else PuzzleSites.temple_material()


static func _tile_uv(i: int, j: int) -> Vector2i:
	return Vector2i(RIM + i * T, RIM + j * T)


## Tile (i, j)'s walls as the mover's bricks.
static func _bricks(w, s: Dictionary, i: int, j: int) -> Array:
	var o := _tile_uv(i, j)
	var course := floori(base_y(s) / 3.0)
	var out: Array = []
	for r in walls(open_of(s, i, j)):
		var bx := _box(w, s, o.x + int(r[0]), o.y + int(r[1]), o.x + int(r[2]), o.y + int(r[3]), 0, 2)
		var lo: Vector3i = bx[0]
		var hi: Vector3i = bx[1]
		var cols: Array[Vector2i] = []
		for x in range(lo.x, hi.x + 1):
			for z in range(lo.z, hi.z + 1):
				cols.append(Vector2i(x, z))
		out.append({"key": Vector3i(lo.x, course, lo.z), "rect": Vector4i(lo.x, lo.z, hi.x - lo.x + 1, hi.z - lo.z + 1),
				"course": course, "cols": cols, "mat": wall_material()})
	return out


static func _lay_tile(w, s: Dictionary, i: int, j: int) -> void:
	var o := _tile_uv(i, j)
	var all := _box(w, s, o.x, o.y, o.x + T - 1, o.y + T - 1, 0, 2)
	w._edited(w.clear_fn.call(all[0], all[1]))
	for b in _bricks(w, s, i, j):
		var r: Vector4i = b.rect
		var lo := Vector3i(r.x, int(b.course) * 3, r.y)
		var hi := lo + Vector3i(r.z - 1, 2, r.w - 1)
		w._edited(w.lay_fn.call(lo, hi, int(b.mat)))
		w.mark_fn.call(lo, hi, int(b.mat))


## The tile holding plate cell `c` of site `s`, or (-1, -1).
static func tile_at(w, s: Dictionary, c: Vector3i) -> Vector2i:
	var by := base_y(s)
	if c.y < by - 3 or c.y > by + 2:
		return Vector2i(-1, -1)
	for j in N:
		for i in N:
			var o := _tile_uv(i, j)
			var bx := _box(w, s, o.x, o.y, o.x + T - 1, o.y + T - 1, -3, 2)
			var lo: Vector3i = bx[0]
			var hi: Vector3i = bx[1]
			if c.x >= lo.x and c.x <= hi.x and c.z >= lo.z and c.z <= hi.z:
				return Vector2i(i, j)
	return Vector2i(-1, -1)


## RMB on a cell of the site: the tile there turns (right; "use2" left).
static func use_cell(w, s: Dictionary, c: Vector3i, how: String) -> bool:
	var t := tile_at(w, s, c)
	if t.x < 0:
		return false
	turn(w, s, t.x, t.y, -1 if how == "use2" else 1)
	return true


## Tile (i, j) turns a quarter (`dir` +1 right, -1 left). False (and a
## subtitle) when someone stands in it or something not its own is there.
static func turn(w, s: Dictionary, i: int, j: int, dir: int) -> bool:
	var o := _tile_uv(i, j)
	var bx := _box(w, s, o.x, o.y, o.x + T - 1, o.y + T - 1, 0, 2)
	var lo: Vector3i = bx[0]
	var hi: Vector3i = bx[1]
	# Still swinging from the last turn (a quick second click): landed now,
	# so the walls are where the model says before this turn reads them.
	var swinging := false
	for x in range(lo.x, hi.x + 1):
		for z in range(lo.z, hi.z + 1):
			swinging = swinging or w._reserved(Vector3i(x, lo.y, z))
	if swinging:
		w.finish_moves()
	# Its own walls, cell by cell.
	var own := {}
	for b in _bricks(w, s, i, j):
		for col: Vector2i in b.cols:
			own[Vector2i(col.x, col.y)] = true
	for x in range(lo.x, hi.x + 1):
		for z in range(lo.z, hi.z + 1):
			for y in range(lo.y, hi.y + 1):
				var k := Vector3i(x, y, z)
				if w._solid(k) != own.has(Vector2i(x, z)) or w._device_at(k) != null:
					PuzzleSites.say(w, "[it will not turn -- something is in the way]")
					return false
	var bodies: Array = w.bodies_fn.call() if w.bodies_fn.is_valid() else []
	var stud: float = w._stud
	var plate: float = w._plate
	for p in bodies:
		var q: Vector3 = p
		if q.x > lo.x * stud and q.x < (hi.x + 1) * stud and q.z > lo.z * stud and q.z < (hi.z + 1) * stud \
				and q.y > lo.y * plate - 0.5 and q.y < (hi.y + 1) * plate + 0.3:
			PuzzleSites.say(w, "[step off it to turn it]")
			return false
	var pivot := Vector2i(lo.x + 2, lo.z + 2)   # the tile's middle (T = 4)
	w._move({"bricks": _bricks(w, s, i, j)}, Vector3i.ZERO, dir, pivot)
	var t: Array = s.data.tiles[j * N + i]
	t[1] = posmod(int(t[1]) + _model_dir(w, s, dir), 4)
	PuzzleSites.say(w, "[stone grinds]")
	s.dirty = true
	s.moved = true
	refresh(w, s)
	return true


## The model's quarter for the mover's turn `dir`: the mover turns right
## clockwise from above; the site's sides are clockwise from forward when
## its right is clockwise from its forward (MineWiring.right_of), so the two
## agree -- kept as one place to change if a site's frame ever mirrors.
static func _model_dir(w, s: Dictionary, dir: int) -> int:
	var f := int(s.facing)
	var fwd: Vector3i = PuzzleSites.SIDES[f]
	var right: Vector3i = PuzzleSites.SIDES[w.right_of(f)]
	# Clockwise from above takes +x to +z (WiringTurns.turn_facing): forward
	# turned that way is right when the site's frame is the same hand.
	var turned := Vector3i(-fwd.z, 0, fwd.x)
	return dir if turned == right else -dir


# --- the water ------------------------------------------------------------------

## The course cells that should hold water now: the spout's notch and every
## open cell of every tile joined to it.
static func wet_cells(w, s: Dictionary) -> Array:
	var course := floori(base_y(s) / 3.0)
	var out: Array = []
	var sv := RIM + int(s.data.spout) * T + 1
	for v in [sv, sv + 1]:
		var c := _at(w, s, 1, v)
		out.append(Vector3i(c.x, course, c.z))
	var seen: Dictionary = reach(s)[0]
	for p in seen:
		var o := _tile_uv(p.x, p.y)
		for oc in open_cells(open_of(s, p.x, p.y)):
			var c2 := _at(w, s, o.x + oc.x, o.y + oc.y)
			out.append(Vector3i(c2.x, course, c2.z))
	return out


## The sources laid again: taken from cells no longer joined, put in the new.
static func refresh(w, s: Dictionary) -> void:
	var now := {}
	for c in wet_cells(w, s):
		now[c] = true
	var was := {}
	for a in s.data.get("wet", []):
		was[PuzzleSites._vi(a)] = true
	for c in was:
		if not now.has(c):
			_take(w, c)
	for c in now:
		if not was.has(c):
			_pour(w, c, _fluid(s))
	# The water still running in tiles cut off goes with its sources (cut-off
	# flowing water turns still and would stand there: MineWater.md 4.1.6).
	var seen: Dictionary = reach(s)[0]
	var course := floori(base_y(s) / 3.0)
	for j in N:
		for i in N:
			if seen.has(Vector2i(i, j)):
				continue
			var o := _tile_uv(i, j)
			for oc in open_cells(open_of(s, i, j)):
				var c2 := _at(w, s, o.x + oc.x, o.y + oc.y)
				var cell := Vector3i(c2.x, course, c2.z)
				if not now.has(cell):
					_take(w, cell)
	s.data.wet = now.keys().map(func(c): return PuzzleSites._v(c))


## Every source the site put down taken away (a reset, a new puzzle).
static func drain(w, s: Dictionary) -> void:
	if not s.data.has("wet"):
		return
	for a in s.data.wet:
		_take(w, PuzzleSites._vi(a))
	# And whatever ran from them: every cell of the site in the channels'
	# course and the pits' (water left running turns still and would spread
	# over whatever is laid there next).
	var course := floori(base_y(s) / 3.0)
	if not remove_fn.is_valid() and w.host != null:
		# One box drain on the fluid's worker, touching only the wet cells
		# (MinePuzzles.md 21.8): a remove a cell was 800 commands a reset,
		# thousands for a gate re-laying a site, and the fluid fell behind.
		var a := _at(w, s, 0, 0)
		var b := _at(w, s, PuzzleSites.SIZE - 1, PuzzleSites.SIZE - 1)
		BrickFluid.drain_box(Vector3i(mini(a.x, b.x), course - 1, mini(a.z, b.z)),
				Vector3i(maxi(a.x, b.x), course, maxi(a.z, b.z)), 0)
	else:
		for u in PuzzleSites.SIZE:
			for v in PuzzleSites.SIZE:
				var c := _at(w, s, u, v)
				for b in [course - 1, course]:
					_take(w, Vector3i(c.x, b, c.z))
	s.data.wet = []


static func _pour(w, c: Vector3i, fluid: int) -> void:
	if place_fn.is_valid():
		place_fn.call(c, fluid)
	elif w.host != null:
		BrickFluid.place(c, fluid, BrickFluid.SOURCE, 3)


static func _take(w, c: Vector3i) -> void:
	if remove_fn.is_valid():
		remove_fn.call(c)
	elif w.host != null:
		BrickFluid.remove(c, -1)
