## td_funnel.gd — the stretch of ground where the player builds the path, and the thing that
## works out what path they just built.
##
## Part of the portable tower-defense module (res://scripts/td/README.md).
##
## A funnel is one rectangle of the level with a mouth the wave arrives at and a mouth it must
## reach. Inside it there are no authored lanes: the player drops barricades wherever they like,
## and after every placement this re-solves a [TDFlowField] and hands back the route — or
## routes — the wave will actually take. [TDRouteNet] turns those into [LaneGraph] edges, so
## everything downstream (blocker coverage, turret targeting, [TDThreat]'s forecast, the C++
## horde's `ST_LANE`) keeps working against ordinary lanes and never learns that these ones were
## generated a frame ago.
##
## ─── One rule decides whether a wave SPLITS ─────────────────────────────────────────────
##
## Solve, trace the cheapest way through, then FORBID that corridor and solve again. If the
## second answer is within [member split_tolerance] of the first, the level genuinely offers two
## ways in and the wave uses both. If it comes back much longer — or does not come back at all —
## there was only ever one way and a second lane would be a lie about where to put a turret.
##
## The ban is lifted near both mouths ([member endpoint_free]). Every route into a funnel
## converges on the same exit by definition, so banning the first route's cells right up to the
## mouth would wall the second route out of the only door and report "one path" for a level with
## four.
##
## ─── A barricade is expensive, not impassable ────────────────────────────────────────────
##
## See [TDFlowField]. Walls are priced at [member wall_cost] rather than made solid, so sealing
## the objective off completely does not produce "no route" — it produces a route straight
## through the cheapest wall, which is exactly the lane the wave should chew through. The
## no-path case needs no special handling anywhere, because it never arises.
class_name TDFunnel
extends Node3D

## Routes changed. [TDRouteNet] listens; a HUD can too.
signal solved(route_count: int)

## Full width (X) and depth (Z) of the buildable rectangle, centred on this node. Its Y is the
## floor the whole funnel lives on — an elevated approach is simply a funnel higher up, which is
## what makes three separate networks three of these rather than a special case.
@export var size: Vector2 = Vector2(40.0, 30.0)
@export var cell: float = 0.6

## How far a body's shoulders reach past its centre. Obstacles are inflated by it so a route is
## never traced through a gap the wave physically cannot fit down.
@export var agent_radius: float = 0.45

## Metres-equivalent charged for walking through a player's barricade. High enough that any way
## around wins, low enough that a sealed defense still produces a lane instead of nothing.
@export var wall_cost: float = 90.0

## A second route is kept only while it costs no more than this multiple of the first.
@export var split_tolerance: float = 1.30
## Ceiling on how many ways in one entrance can produce.
##
## Two, not three, and the reason is cost rather than taste: every branch past the first is a
## whole extra Dijkstra over the grid, and this runs while the player is placing a wall. Three
## ways into one zone is also more than a defender can meaningfully cover — the interesting
## decision is "did my maze split", not "did it split three times".
@export var max_branches: int = 2
## How far apart two routes must be to count as two routes.
@export var corridor_radius: float = 2.2
## The ban that separates branches is lifted within this distance of either mouth — see the
## class docs.
@export var endpoint_free: float = 5.0
## Ramer-Douglas-Peucker tolerance on the traced route. A cell-resolution polyline makes a
## Catmull-Rom lane wobble like a saw blade.
@export var simplify_tolerance: float = 0.45

## Vertical half-band. A funnel on a platform must not rasterise the barricades standing in the
## street below it — in plan view they are the same rectangle.
@export var height_band: float = 3.0

## Lane node ids this funnel is wired between. [TDRouteNet] resolves them against the graph and
## writes [member entry_points] / [member exit_point]; nothing in this file touches a
## [LaneGraph], which is what keeps it testable with no graph at all.
@export var entry_ids: Array[StringName] = []
@export var exit_id: StringName = &""

## Where the wave comes in, and where it is trying to get to. World space.
var entry_points: PackedVector3Array = PackedVector3Array()
var exit_point: Vector3 = Vector3.ZERO

var field: TDField
## Optional `func() -> Array` of blockers, when the host keeps them somewhere other than the
## field's registry.
var blocker_source: Callable

var _flow: TDFlowField = TDFlowField.new()
## Level geometry, kept apart from the barricades so a placement re-stamps only the cheap half.
var _static: Array = []
var _routes: Array = []
var _built: bool = false
## What the grid was last built for. A funnel is normally parented and THEN moved into place —
## `global_position` is not available until it is in the tree — so a grid built once in `_ready`
## sits at the origin while the node stands somewhere else, and every route comes back empty
## with nothing to say why.
var _grid_at: Vector3 = Vector3.INF
var _grid_size: Vector2 = Vector2.ZERO
var _grid_cell: float = 0.0
var _last_solve_usec: int = 0


func _ready() -> void:
	if field == null:
		field = _find_field()
	_rebuild_grid()


func _find_field() -> TDField:
	var n := get_parent()
	while n != null:
		if n is TDField:
			return n
		n = n.get_parent()
	return null


func _rebuild_grid() -> void:
	var at := global_position - Vector3(size.x * 0.5, 0.0, size.y * 0.5)
	_flow.configure(at, size, cell)
	_grid_at = global_position
	_grid_size = size
	_grid_cell = cell
	_built = true
	_restamp_static()


## Rebuild the grid if the funnel has been moved or resized since it was last built. Cheap to
## ask and it is asked before every solve, so a level editor dragging a build zone around gets
## re-planned routes with no extra call.
func _ensure_grid() -> void:
	if _built and size == _grid_size and cell == _grid_cell 			and _grid_at.distance_squared_to(global_position) <= 0.0001:
		return
	_rebuild_grid()


func flow() -> TDFlowField:
	return _flow


func routes() -> Array:
	return _routes


# ------------------------------------------------------------------------ level geometry

## A wall, a rock, the drop off the side of a platform. Never crossed, and stamped once —
## re-solving after a placement does not touch it.
func add_static_box(center: Vector3, half: Vector2, yaw: float = 0.0) -> void:
	_static.append({"center": center, "half": half, "yaw": yaw})
	if _built:
		_flow.add_solid_box(center, half, yaw, agent_radius)


## Everything the level itself puts in this zone, re-read. Call after moving a funnel.
func rebuild_grid() -> void:
	_rebuild_grid()


func clear_static() -> void:
	_static.clear()
	if _built:
		_flow.clear_obstacles()


func _restamp_static() -> void:
	_flow.clear_obstacles()
	for s in _static:
		_flow.add_solid_box(s["center"], s["half"], s["yaw"], agent_radius)


# ------------------------------------------------------------------------------- geometry

## Is this point inside the buildable rectangle? The vertical band is what keeps a funnel on a
## platform from claiming the street underneath it.
func contains_point(p: Vector3) -> bool:
	if height_band >= 0.0 and absf(p.y - global_position.y) > height_band:
		return false
	var d := p - global_position
	return absf(d.x) <= size.x * 0.5 and absf(d.z) <= size.y * 0.5


# -------------------------------------------------------------------------------- solving

## Re-solve and hand back `[{entry: int, points: PackedVector3Array, cost: float}]`.
##
## Called after every placement, so it is written to be re-runnable rather than incremental:
## the grid is cheap (a 40x30 m funnel at 0.6 m is 3,300 cells) and an incremental version would
## need to know which cells one moved barricade used to cover, which is the kind of bookkeeping
## that silently goes stale and leaves a route running through a wall.
func solve() -> Array:
	var started := Time.get_ticks_usec()
	_routes = []
	_ensure_grid()
	if entry_points.is_empty():
		_last_solve_usec = 0
		solved.emit(0)
		return _routes

	# ONE base solve for the whole funnel. The field measures distance to the EXIT, and the exit
	# is the same for every entrance — so re-solving it per entrance was doing identical work N
	# times, which on a two-mouthed zone was half of the total cost of a placement.
	_reset_field()
	# Every attempt below differs only by which corridor is banned, so the walls are stamped
	# ONCE and put back with a memcpy instead of being re-rasterised each time.
	_flow.snapshot()
	_flow.set_goals(PackedVector3Array([exit_point]))
	_flow.solve()

	var bases: Array = []
	for i in entry_points.size():
		var first := _trace(entry_points[i])
		if first.is_empty():
			bases.append([])
			continue
		bases.append([first, _flow.cost_at(entry_points[i])])
		_routes.append({"entry": i, "points": first, "cost": _flow.cost_at(entry_points[i])})

	# Branches DO have to be searched per entrance: the ban that separates two ways in is a ban
	# on one entrance's corridor, and applying it to the others would report a split that only
	# exists because somebody else's route was forbidden.
	if max_branches > 1:
		for i in entry_points.size():
			var base: Array = bases[i]
			if base.is_empty():
				continue
			for extra in _branches_from(entry_points[i], base):
				_routes.append({"entry": i, "points": extra[0], "cost": extra[1]})

	_last_solve_usec = Time.get_ticks_usec() - started
	solved.emit(_routes.size())
	return _routes


## How long the last [method solve] took. A defense re-plans on every placement, so this is the
## number that decides whether building feels instant or like a stall, and a host that cannot see
## it will tune everything else first.
func last_solve_msec() -> float:
	return _last_solve_usec / 1000.0


func _branches_from(entry: Vector3, base: Array) -> Array:
	var out: Array = []
	var accepted: Array = [base]
	var base_cost: float = base[1]

	# Every route found so far, accepted or not. A REJECTED candidate still has to be banned
	# and the search carried on rather than abandoned: on open ground beside a divider, the
	# cheapest "second" route is usually a line two metres further out on the SAME side, and
	# stopping there would never find the genuinely different way round the other end.
	#
	# The budget is deliberately tight. Each attempt is a full Dijkstra, and the answer this is
	# hunting for is almost always found on the first or second — spending ten on a zone that has
	# only one way through is paying the worst case every time the player builds.
	var banned: Array = [base[0]]
	# One spare attempt, not several. The genuinely different way through is found on the first
	# or second try or it is not there, and every extra is a whole Dijkstra charged to a zone
	# that usually has one way through.
	var attempts := max_branches
	while accepted.size() < max_branches and attempts > 0:
		attempts -= 1
		_flow.restore()
		for r in banned:
			_ban_corridor(r, entry)
		_flow.solve()
		var alt := _trace(entry)
		if alt.size() < 2:
			break
		# Compared on grid COST, never on how long the line looks. A branch that is short
		# because it punches through the player's wall is not an alternative route, and its
		# geometry cannot say so — only the price can.
		var alt_cost := _flow.cost_at(entry)
		if alt_cost < 0.0 or alt_cost == TDFlowField.UNREACHABLE:
			break
		if alt_cost > base_cost * split_tolerance:
			break
		banned.append(alt)
		if _is_a_separate_way(alt, accepted):
			accepted.append([alt, alt_cost])
			out.append([alt, alt_cost])
	return out


## Is this candidate a genuinely different WAY THROUGH, or just a parallel line?
##
## ─── The rule the whole split feature turns on ───────────────────────────────────────────
##
## Forbidding the first corridor and searching again always finds something. On open ground it
## finds the same walk shifted two metres sideways, at the same length — so a cost comparison
## alone reports a split for every empty field, and the player is told to defend three lanes
## that are one crowd.
##
## What makes two routes two routes is that SOMETHING STANDS BETWEEN THEM. So: take the point
## where the candidate is furthest from every route already accepted, walk straight back toward
## the nearest of them, and see whether that line crosses anything — a wall of the level's, or a
## barricade the player built. Crosses something: two ways round an obstacle, which is precisely
## what a split is. Crosses nothing: one corridor, and the wave should be one lane through it.
##
## Asked of the OBSTACLES THEMSELVES rather than of the grid, because the search bans corridors
## by writing them into the grid's solid layer — so mid-search the grid describes a level with
## walls in it that nobody built, and this is exactly the question that would get a wrong answer.
## Tested at EVERY point along the candidate that is far enough out to be a different corridor,
## not merely at the widest one. Two routes round a long wall are furthest apart where they wrap
## its ends — which is exactly where there is nothing between them — so a single-point test says
## "same corridor" about the clearest split there is.
func _is_a_separate_way(candidate: PackedVector3Array, accepted: Array) -> bool:
	var samples := _resample(candidate, 1.0)
	for a in accepted:
		var other: PackedVector3Array = a[0]
		var apart := false
		for p in samples:
			if TDFlowField.distance_to_polyline(other, p) < corridor_radius:
				continue
			if _crosses_something(p, _closest_on(other, p)):
				apart = true
				break
		if not apart:
			return false
	return true


## Points along a polyline at roughly `step` metres. A simplified route can cross thirty metres
## in one segment, and anything that walks "the points of a route" has to walk the line instead.
static func _resample(points: PackedVector3Array, step: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	if points.size() < 2:
		return points
	for i in range(1, points.size()):
		var a := points[i - 1]
		var b := points[i]
		var n := maxi(int(_flat_distance(a, b) / step), 1)
		for k in n:
			out.append(a.lerp(b, float(k) / float(n)))
	out.append(points[points.size() - 1])
	return out


static func _closest_on(route: PackedVector3Array, p: Vector3) -> Vector3:
	var best := INF
	var out := p
	for i in range(1, route.size()):
		var a := Vector2(route[i - 1].x, route[i - 1].z)
		var b := Vector2(route[i].x, route[i].z)
		var ab := b - a
		var l2 := ab.length_squared()
		var pp := Vector2(p.x, p.z)
		var t := 0.0 if l2 < 0.000001 else clampf((pp - a).dot(ab) / l2, 0.0, 1.0)
		var q := a + ab * t
		var d := pp.distance_to(q)
		if d < best:
			best = d
			out = Vector3(q.x, p.y, q.y)
	return out


## Anything the level or the player has put on the straight line between two points. Sampled at
## half a cell, so a wall one cell thick cannot be stepped over.
func _crosses_something(from: Vector3, to: Vector3) -> bool:
	var span := _flat_distance(from, to)
	if span < 0.01:
		return false
	var steps := maxi(int(span / (cell * 0.5)), 2)
	for i in range(1, steps):
		if _occupied_at(from.lerp(to, float(i) / float(steps))):
			return true
	return false


func _occupied_at(p: Vector3) -> bool:
	for s in _static:
		if _in_box(p, s["center"], s["half"], s["yaw"]):
			return true
	for b in _blockers():
		if not is_instance_valid(b) or not b.is_active() or not b.obstructs():
			continue
		if not contains_point(b.global_position):
			continue
		if _in_box(p, b.global_position, b.obstruct_half(), b.global_rotation.y):
			return true
	return false


## Point inside a yaw-rotated box, inflated by the agent's own width — the same inflation the
## rasteriser uses, so what counts as "between two routes" agrees with what counts as blocked.
func _in_box(p: Vector3, center: Vector3, half: Vector2, yaw: float) -> bool:
	var dx := p.x - center.x
	var dz := p.z - center.z
	var cs := cos(-yaw)
	var sn := sin(-yaw)
	if absf(dx * cs - dz * sn) > half.x + agent_radius:
		return false
	return absf(dx * sn + dz * cs) <= half.y + agent_radius


## The whole grid, from scratch: level geometry solid, barricades priced.
##
## A full reset rather than clearing only the priced layer, because the branch search BANS
## corridors by writing them into the SOLID layer — clearing costs alone would leave last
## iteration's bans standing, and they would accumulate until the funnel reported itself walled
## shut by walls nobody built.
func _reset_field() -> void:
	_restamp_static()
	for b in _blockers():
		if not is_instance_valid(b) or not b.is_active() or not b.obstructs():
			continue
		var p := b.global_position
		if not contains_point(p):
			continue
		_flow.add_cost_box(p, b.obstruct_half(), b.global_rotation.y, wall_cost, agent_radius)


func _blockers() -> Array[TDBlocker]:
	if blocker_source.is_valid():
		var got: Array[TDBlocker] = []
		for x in blocker_source.call():
			var b := x as TDBlocker
			if b != null:
				got.append(b)
		return got
	if field != null:
		return field.blockers()
	var none: Array[TDBlocker] = []
	return none


## Forbid a corridor so the next solve has to find a genuinely different way through, EXCEPT
## near the two mouths — every route through a funnel shares those by definition.
##
## ⚠ Walked at cell spacing, NOT vertex by vertex. A route has been through
## [method TDFlowField.simplify] by the time it gets here, so a thirty-metre walk round a wall
## can be four points — and banning only those leaves the straight runs between them wide open.
## The next solve then returns the same route again, the split test sees two identical lines,
## and a level with two genuine ways through reports one. It looked exactly like the split rule
## being too strict.
func _ban_corridor(route: PackedVector3Array, entry: Vector3) -> void:
	for i in range(1, route.size()):
		var a := route[i - 1]
		var b := route[i]
		var span := _flat_distance(a, b)
		var steps := maxi(int(span / cell), 1)
		for k in range(steps + 1):
			var p := a.lerp(b, float(k) / float(steps))
			if _flat_distance(p, entry) < endpoint_free:
				continue
			if _flat_distance(p, exit_point) < endpoint_free:
				continue
			_flow.add_solid_disc(p, corridor_radius)


static func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


## Trace, simplify, and pin both ends to the mouths.
##
## Pinning matters: a traced route starts at whichever cell centre the entry landed in and ends
## at the goal cell, and [TDRouteNet] joins these to lane NODES that sit at the mouths. Half a
## cell of slack at each end is a visible kink where a generated lane meets an authored one.
func _trace(from: Vector3) -> PackedVector3Array:
	var raw := _flow.trace(from)
	if raw.size() < 2:
		return PackedVector3Array()
	var pts := TDFlowField.simplify(raw, simplify_tolerance)
	var y := global_position.y
	pts[0] = Vector3(from.x, y, from.z)
	pts[pts.size() - 1] = Vector3(exit_point.x, y, exit_point.z)
	return pts
