## td_flow_field.gd — a grid of "how far is it from here to the goal", and which way is downhill.
##
## Part of the portable tower-defense module (res://scripts/td/README.md). Pure math over a
## rectangle of the world: no scene, no node, no engine tick — the same shape as [LaneWalker],
## and for the same reason. It is used for two different jobs and is deliberately unaware of
## which one it is doing:
##
##   · **movement** — the open approach, where bodies walk downhill toward the defense and
##     there is no authored route to follow ([TDFlowAgent]).
##   · **routing** — [TDFunnel] solves on one of these to work out where the wave WILL walk
##     once the player has finished putting walls down, and turns the answer into lanes.
##
## ─── Two kinds of obstacle, and why that distinction is the whole design ────────────────
##
## [method add_solid_box] is level geometry: a cliff, a building, the edge of a platform.
## Nothing crosses it, ever.
##
## [method add_cost_box] is a player's barricade, and it is **passable at a price**. Set the
## price high (see [member TDFunnel.wall_cost]) and the solver routes around a wall whenever
## any way around exists — which is what makes barricades *shape* a path instead of ending it.
## But when the player seals the objective off completely, the cheapest remaining route runs
## straight through the weakest part of their wall, the lane is generated through it, and the
## ordinary [method TDField.blocker_ahead] machinery has the wave stop and chew on it.
##
## Modelling a barricade as solid instead would need a separate "is anything reachable at all"
## pass, a separate rule for what to attack when it is not, and those two answers would drift
## apart. One number covers both cases and cannot disagree with itself.
class_name TDFlowField
extends RefCounted

const UNREACHABLE := INF
const SQRT2 := 1.4142135623730951

## Neighbour offsets: four orthogonal, then four diagonal.
##
## Hoisted out of the loops because they are read inside the Dijkstra relaxation, which runs
## tens of thousands of times per placement — an array literal in there allocates a fresh Array
## on every single step. `static var` rather than `const`, because a packed array is not a
## constant expression in GDScript; one copy is shared by every field either way.
static var NX := PackedInt32Array([1, -1, 0, 0, 1, 1, -1, -1])
static var NZ := PackedInt32Array([0, 0, 1, -1, 1, -1, 1, -1])

## World-space minimum corner of the rectangle, and the height everything is measured at.
var origin: Vector3 = Vector3.ZERO
var cell: float = 0.6
var cols: int = 0
var rows: int = 0

## Level geometry. Never crossed.
var _solid: PackedByteArray = PackedByteArray()
## Extra metres-equivalent charged for entering a cell. Barricades live here.
var _extra: PackedFloat32Array = PackedFloat32Array()
## Metres to the nearest goal, counting [member _extra]. [constant UNREACHABLE] where there is
## no way through at all.
var _cost: PackedFloat32Array = PackedFloat32Array()
var _goals: PackedInt32Array = PackedInt32Array()
var _solved: bool = false
## Reused across solves — see [method solve].
var _heap_cost: PackedFloat32Array = PackedFloat32Array()
var _heap_idx: PackedInt32Array = PackedInt32Array()
var _snap_solid: PackedByteArray = PackedByteArray()
var _snap_extra: PackedFloat32Array = PackedFloat32Array()


## `extents` is the full width/depth in metres; `at` is the minimum corner, and its Y is the
## plane the whole field lives on.
func configure(at: Vector3, extents: Vector2, cell_size: float = 0.6) -> void:
	origin = at
	cell = maxf(cell_size, 0.05)
	cols = maxi(int(ceil(extents.x / cell)), 1)
	rows = maxi(int(ceil(extents.y / cell)), 1)
	var n := cols * rows
	_solid.resize(n)
	_extra.resize(n)
	_cost.resize(n)
	clear_obstacles()


func size() -> Vector2:
	return Vector2(cols * cell, rows * cell)


func contains(world: Vector3) -> bool:
	var x := world.x - origin.x
	var z := world.z - origin.z
	return x >= 0.0 and z >= 0.0 and x < cols * cell and z < rows * cell


func index_of(world: Vector3) -> int:
	var cx := int((world.x - origin.x) / cell)
	var cz := int((world.z - origin.z) / cell)
	if cx < 0 or cz < 0 or cx >= cols or cz >= rows:
		return -1
	return cz * cols + cx


func cell_center(i: int) -> Vector3:
	if i < 0 or i >= cols * rows:
		return origin
	var cx := i % cols
	@warning_ignore("integer_division")
	var cz := i / cols
	return Vector3(origin.x + (cx + 0.5) * cell, origin.y, origin.z + (cz + 0.5) * cell)


# ----------------------------------------------------------------------------- obstacles

func clear_obstacles() -> void:
	_solid.fill(0)
	_extra.fill(0.0)
	_solved = false


## Only the priced layer, so a rebuild after the player moves one barricade does not have to
## re-rasterise the level's own geometry.
func clear_costs() -> void:
	_extra.fill(0.0)
	_solved = false


func add_solid_box(center: Vector3, half: Vector2, yaw: float = 0.0,
		inflate: float = 0.0) -> void:
	_stamp(center, half, yaw, inflate, -1.0)


## `cost` is charged in metres-equivalent for stepping into any covered cell. Additive, so two
## overlapping walls really are harder to get through than one.
func add_cost_box(center: Vector3, half: Vector2, yaw: float, cost: float,
		inflate: float = 0.0) -> void:
	if cost > 0.0:
		_stamp(center, half, yaw, inflate, cost)


func add_solid_disc(center: Vector3, radius: float) -> void:
	_stamp_disc(center, radius, -1.0)


func add_cost_disc(center: Vector3, radius: float, cost: float) -> void:
	if cost > 0.0:
		_stamp_disc(center, radius, cost)


## `cost` below zero means solid. One rasteriser for both, so the two can never disagree about
## which cells a given box covers — which would show up as a wave clipping the corner of a wall.
func _stamp(center: Vector3, half: Vector2, yaw: float, inflate: float, cost: float) -> void:
	var hx := half.x + inflate
	var hz := half.y + inflate
	var reach := sqrt(hx * hx + hz * hz)
	var min_x := int(floor((center.x - reach - origin.x) / cell))
	var max_x := int(ceil((center.x + reach - origin.x) / cell))
	var min_z := int(floor((center.z - reach - origin.z) / cell))
	var max_z := int(ceil((center.z + reach - origin.z) / cell))
	var cs := cos(-yaw)
	var sn := sin(-yaw)
	for cz in range(maxi(min_z, 0), mini(max_z + 1, rows)):
		for cx in range(maxi(min_x, 0), mini(max_x + 1, cols)):
			var p := Vector3(origin.x + (cx + 0.5) * cell, center.y,
				origin.z + (cz + 0.5) * cell)
			var dx := p.x - center.x
			var dz := p.z - center.z
			# Into the box's own frame. Yaw is negated above: rotating the POINT back is the
			# inverse of rotating the box.
			var lx := dx * cs - dz * sn
			var lz := dx * sn + dz * cs
			if absf(lx) <= hx and absf(lz) <= hz:
				_write(cz * cols + cx, cost)
	_solved = false


func _stamp_disc(center: Vector3, radius: float, cost: float) -> void:
	var r2 := radius * radius
	var min_x := int(floor((center.x - radius - origin.x) / cell))
	var max_x := int(ceil((center.x + radius - origin.x) / cell))
	var min_z := int(floor((center.z - radius - origin.z) / cell))
	var max_z := int(ceil((center.z + radius - origin.z) / cell))
	for cz in range(maxi(min_z, 0), mini(max_z + 1, rows)):
		for cx in range(maxi(min_x, 0), mini(max_x + 1, cols)):
			var dx := origin.x + (cx + 0.5) * cell - center.x
			var dz := origin.z + (cz + 0.5) * cell - center.z
			if dx * dx + dz * dz <= r2:
				_write(cz * cols + cx, cost)
	_solved = false


func _write(i: int, cost: float) -> void:
	if cost < 0.0:
		_solid[i] = 1
	else:
		_extra[i] += cost


## Keep the obstacle layers as they stand, so they can be put back without being rebuilt.
##
## The branch search re-solves the same grid several times, differing only by which corridor is
## banned. Re-rasterising every wall in the zone before each attempt was most of the cost of a
## placement — and it is pure repetition, because what it produces is identical every time.
func snapshot() -> void:
	_snap_solid = _solid.duplicate()
	_snap_extra = _extra.duplicate()


## Back to the snapshot, dropping whatever was stamped since. A memcpy of two packed arrays
## against re-walking every obstacle's footprint.
func restore() -> void:
	if _snap_solid.is_empty():
		return
	_solid = _snap_solid.duplicate()
	_extra = _snap_extra.duplicate()
	_solved = false


func is_solid_at(world: Vector3) -> bool:
	var i := index_of(world)
	return i < 0 or _solid[i] != 0


func extra_at(world: Vector3) -> float:
	var i := index_of(world)
	return _extra[i] if i >= 0 else 0.0


# -------------------------------------------------------------------------------- solving

func set_goals(points: PackedVector3Array) -> void:
	_goals = PackedInt32Array()
	for p in points:
		var i := index_of(p)
		if i >= 0:
			_goals.append(i)
	_solved = false


## Dijkstra out from every goal at once. Eight-connected, with the diagonals priced at √2 and
## refused when either orthogonal neighbour is solid — otherwise a route slips diagonally
## between the corners of two walls that are touching, and the wave walks through a seam the
## player believed they had closed.
## The C++ relaxation, when the extension is present. One instance shared by every field: it
## holds only scratch buffers, and a level's zones solve one after another, never at once.
static var _native: Object = null
static var _native_checked: bool = false


static func _native_solver() -> Object:
	if not _native_checked:
		_native_checked = true
		if ClassDB.class_exists(&"FlowGrid"):
			_native = ClassDB.instantiate(&"FlowGrid")
	return _native


func solve() -> void:
	# The hot path, and the only part of this file that is worth moving out of GDScript: the
	# relaxation touches every cell several times and runs a few times per barricade placed.
	# Rasterising and tracing stay here, because neither shows up in a profile — and because
	# this file staying the source of truth for what the grid MEANS is what lets the module run
	# with no extension at all.
	var solver := _native_solver()
	if solver != null:
		var answer: PackedFloat32Array = solver.solve(cols, rows, cell, _solid, _extra, _goals)
		if answer.size() == cols * rows:
			_cost = answer
			_solved = true
			return

	var n := cols * rows
	# `fill` is native; the same loop written in GDScript is a whole pass over the grid per
	# solve, and a branch search runs several solves per placement.
	_cost.fill(UNREACHABLE)
	_solved = true
	if _goals.is_empty():
		return

	# Binary min-heap over two packed arrays, with push and pop INLINED.
	#
	# Not a style choice: each is called once per relaxation, which on a real zone is tens of
	# thousands of times per solve, and a GDScript function call costs more than the handful of
	# comparisons inside it. Everything the loop touches is aliased to a local for the same
	# reason — member lookups are the other half of the bill.
	# Capacity is allocated ONCE and never shrinks. `append` on a push and `resize` on a pop are
	# two engine calls each, paid tens of thousands of times per solve — they were costing more
	# than the search itself. `count` is the real length; the arrays are only ever a buffer.
	var cap := maxi(n * 2, 64)
	if _heap_cost.size() < cap:
		_heap_cost.resize(cap)
		_heap_idx.resize(cap)
	var heap_cost := _heap_cost
	var heap_idx := _heap_idx
	var cost := _cost
	var solid := _solid
	var extra := _extra
	var nx := NX
	var nz := NZ
	var diag := cell * SQRT2

	var count := 0
	for g in _goals:
		if solid[g] != 0 or cost[g] == 0.0:
			continue
		cost[g] = 0.0
		heap_cost[count] = 0.0
		heap_idx[count] = g
		count += 1

	while count > 0:
		# ---- pop ----
		var c := heap_cost[0]
		var here := heap_idx[0]
		count -= 1
		heap_cost[0] = heap_cost[count]
		heap_idx[0] = heap_idx[count]
		var k := 0
		while true:
			var l := k * 2 + 1
			if l >= count:
				break
			var small := l
			var r := l + 1
			if r < count and heap_cost[r] < heap_cost[l]:
				small = r
			if heap_cost[small] >= heap_cost[k]:
				break
			var tc := heap_cost[small]
			heap_cost[small] = heap_cost[k]
			heap_cost[k] = tc
			var ti := heap_idx[small]
			heap_idx[small] = heap_idx[k]
			heap_idx[k] = ti
			k = small

		if c > cost[here]:
			continue                      # stale entry, already improved
		@warning_ignore("integer_division")
		var cz := here / cols
		var cx := here - cz * cols
		var row := cz * cols
		for d in 8:
			var ax := cx + nx[d]
			var az := cz + nz[d]
			if ax < 0 or az < 0 or ax >= cols or az >= rows:
				continue
			var ni := az * cols + ax
			if solid[ni] != 0:
				continue
			var step := cell
			if d >= 4:
				# No cutting the corner between two solids — otherwise a route slips
				# diagonally through the seam where two walls touch, which the player
				# believed they had closed.
				if solid[row + ax] != 0 or solid[az * cols + cx] != 0:
					continue
				step = diag
			var nc := c + step + extra[ni]
			if nc < cost[ni]:
				cost[ni] = nc
				# ---- push ----
				if count >= cap:
					cap *= 2
					heap_cost.resize(cap)
					heap_idx.resize(cap)
				heap_cost[count] = nc
				heap_idx[count] = ni
				count += 1
				var j := count - 1
				while j > 0:
					var parent := (j - 1) >> 1
					if heap_cost[parent] <= heap_cost[j]:
						break
					var pc := heap_cost[parent]
					heap_cost[parent] = heap_cost[j]
					heap_cost[j] = pc
					var pi := heap_idx[parent]
					heap_idx[parent] = heap_idx[j]
					heap_idx[j] = pi
					j = parent
	_cost = cost
	_heap_cost = heap_cost
	_heap_idx = heap_idx


func _push(hc: PackedFloat32Array, hi: PackedInt32Array, c: float, i: int) -> void:
	hc.append(c)
	hi.append(i)
	var k := hi.size() - 1
	while k > 0:
		var parent := (k - 1) >> 1
		if hc[parent] <= hc[k]:
			break
		var tc := hc[parent]; hc[parent] = hc[k]; hc[k] = tc
		var ti := hi[parent]; hi[parent] = hi[k]; hi[k] = ti
		k = parent


func _pop(hc: PackedFloat32Array, hi: PackedInt32Array) -> Array:
	var out := [hc[0], hi[0]]
	var last := hi.size() - 1
	hc[0] = hc[last]
	hi[0] = hi[last]
	hc.resize(last)
	hi.resize(last)
	var k := 0
	while true:
		var l := k * 2 + 1
		var r := l + 1
		var small := k
		if l < last and hc[l] < hc[small]:
			small = l
		if r < last and hc[r] < hc[small]:
			small = r
		if small == k:
			break
		var tc := hc[small]; hc[small] = hc[k]; hc[k] = tc
		var ti := hi[small]; hi[small] = hi[k]; hi[k] = ti
		k = small
	return out


func is_solved() -> bool:
	return _solved


# -------------------------------------------------------------------------------- reading

## Metres to the goal from here, [constant UNREACHABLE] when there is no way, and -1 when the
## point is off the grid entirely — two different answers, because "outside the funnel" and
## "walled in" want different handling by the caller.
func cost_at(world: Vector3) -> float:
	var i := index_of(world)
	if i < 0:
		return -1.0
	return _cost[i]


func cost_at_index(i: int) -> float:
	return _cost[i] if i >= 0 and i < _cost.size() else -1.0


func reachable_at(world: Vector3) -> bool:
	var c := cost_at(world)
	return c >= 0.0 and c < UNREACHABLE


## Unit XZ vector pointing downhill, or zero at the goal / on unreachable ground.
##
## Interpolated across the four cells around the sample rather than snapped to the cell centre:
## a stepped direction makes a body visibly zig-zag along the grid, and at walking speed that
## reads as the pathing being confused rather than as a resolution limit.
func direction_at(world: Vector3) -> Vector3:
	var here := cost_at(world)
	if here < 0.0 or here == UNREACHABLE:
		return Vector3.ZERO
	var best := here
	var dir := Vector3.ZERO
	var cx := int((world.x - origin.x) / cell)
	var cz := int((world.z - origin.z) / cell)
	for d in 8:
		var nx := cx + NX[d]
		var nz := cz + NZ[d]
		if nx < 0 or nz < 0 or nx >= cols or nz >= rows:
			continue
		var ni := nz * cols + nx
		if _solid[ni] != 0 or _cost[ni] == UNREACHABLE:
			continue
		if _cost[ni] < best:
			best = _cost[ni]
			dir = Vector3(NX[d], 0.0, NZ[d])
	return dir.normalized()


## Walk downhill from `from` and hand back the points passed through. This is the raw route a
## [TDFunnel] turns into a lane.
##
## Stops on arriving at the goal, on running out of downhill, or on `max_steps` — the last one
## matters: a flow field with a plateau in it (equal-cost cells, which happens wherever two
## goals meet) can send a naive descent back and forth between two cells forever.
func trace(from: Vector3, max_steps: int = 4000) -> PackedVector3Array:
	var out := PackedVector3Array()
	var i := index_of(from)
	if i < 0 or _cost[i] == UNREACHABLE:
		return out
	var seen := {}
	out.append(Vector3(from.x, origin.y, from.z))
	var steps := 0
	while steps < max_steps:
		steps += 1
		if _cost[i] <= 0.0:
			break
		if seen.has(i):
			break
		seen[i] = true
		var next := _downhill(i)
		if next < 0:
			break
		i = next
		out.append(cell_center(i))
	return out


func _downhill(i: int) -> int:
	var cx := i % cols
	@warning_ignore("integer_division")
	var cz := i / cols
	var best := _cost[i]
	var pick := -1
	for d in 8:
		var nx := cx + NX[d]
		var nz := cz + NZ[d]
		if nx < 0 or nz < 0 or nx >= cols or nz >= rows:
			continue
		var ni := nz * cols + nx
		if _solid[ni] != 0 or _cost[ni] == UNREACHABLE:
			continue
		if d >= 4 and (_solid[cz * cols + nx] != 0 or _solid[nz * cols + cx] != 0):
			continue
		if _cost[ni] < best:
			best = _cost[ni]
			pick = ni
	return pick


## Straight-line length of a polyline, measured flat. What a [TDFunnel] compares two candidate
## routes on — the grid cost includes wall penalties, and "which of these is longer to WALK" is
## a different question from "which of these was cheaper to search".
static func polyline_length(points: PackedVector3Array) -> float:
	var total := 0.0
	for i in range(1, points.size()):
		var a := points[i - 1]
		var b := points[i]
		total += Vector2(b.x - a.x, b.z - a.z).length()
	return total


## Distance from a point to a polyline, measured flat and on SEGMENTS rather than on vertices.
##
## Two simplified routes share a straight run with completely different vertex spacing — one
## may cross ten metres in a single segment — so a vertex-only test reads that shared run as a
## divergence, and every caller that asks "how far apart are these two routes" gets a wrong
## answer in the one place it matters.
static func distance_to_polyline(route: PackedVector3Array, p: Vector3) -> float:
	var best := INF
	var pp := Vector2(p.x, p.z)
	for i in range(1, route.size()):
		var a := Vector2(route[i - 1].x, route[i - 1].z)
		var b := Vector2(route[i].x, route[i].z)
		var ab := b - a
		var l2 := ab.length_squared()
		var t := 0.0 if l2 < 0.000001 else clampf((pp - a).dot(ab) / l2, 0.0, 1.0)
		best = minf(best, pp.distance_to(a + ab * t))
	return best


## Drop points that sit on a straight run, keeping the shape within `tolerance` metres.
##
## A traced route has a point every cell — a 40 m funnel is 70 markers, and every one of them
## becomes a Catmull-Rom control point in the generated lane, so the curve wobbles at grid
## resolution and the ribbon looks like a saw blade. Ramer-Douglas-Peucker keeps the corners
## that mean something and throws away the rest.
static func simplify(points: PackedVector3Array, tolerance: float = 0.35) -> PackedVector3Array:
	if points.size() < 3:
		return points
	var keep := PackedByteArray()
	keep.resize(points.size())
	keep.fill(0)
	keep[0] = 1
	keep[points.size() - 1] = 1
	_rdp(points, 0, points.size() - 1, tolerance, keep)
	var out := PackedVector3Array()
	for i in points.size():
		if keep[i] != 0:
			out.append(points[i])
	return out


static func _rdp(points: PackedVector3Array, first: int, last: int, tol: float,
		keep: PackedByteArray) -> void:
	if last <= first + 1:
		return
	var a := points[first]
	var b := points[last]
	var ab := Vector2(b.x - a.x, b.z - a.z)
	var len_ab := ab.length()
	var worst := 0.0
	var at := -1
	for i in range(first + 1, last):
		var p := Vector2(points[i].x - a.x, points[i].z - a.z)
		var d: float
		if len_ab < 0.0001:
			d = p.length()
		else:
			d = absf(p.cross(ab) / len_ab)
		if d > worst:
			worst = d
			at = i
	if worst > tol and at > 0:
		keep[at] = 1
		_rdp(points, first, at, tol, keep)
		_rdp(points, at, last, tol, keep)
