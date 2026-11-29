## td_route_net.gd — keeps a [LaneGraph] equal to what the player has actually built.
##
## Part of the portable tower-defense module (res://scripts/td/README.md).
##
## A level here is half authored and half generated. The authored half is a skeleton: the
## doorways, the objectives, the mouths of each build zone, and the fixed legs between them
## (the elevated approach, the ramp down to the plaza). The generated half is whatever route
## the wave will take through each [TDFunnel] now that the player has put walls in it.
##
## This node owns both and rebuilds the whole graph in one pass whenever something changes.
##
## ─── Why the WHOLE graph, every time ────────────────────────────────────────────────────
##
## [method LaneGraph.remove_edge] renumbers everything after it, and edge indices are held by
## every walking body, every blocker's coverage list and [TDThreat]'s forecast. Patching one
## funnel's edges in place would mean fixing up all three from the outside, and one missed
## fixup leaves a wave following an edge that is now somebody else's. A rebuild costs a few
## hundred microseconds and happens when a wall is placed, not per frame.
##
## Everything downstream already copes, because it had to for the authoring tool: bodies
## re-project onto the nearest edge rather than remembering an index, and [method
## TDField.rebind] recomputes every blocker's coverage. That is called here, so a host that
## builds through [TDBuilder] needs no extra wiring.
##
## ─── Separate networks are separate funnels, not a mode ─────────────────────────────────
##
## Three approaches that must never merge — two on raised platforms, one on the ground — are
## three [TDFunnel]s with their own rectangles and their own floor heights. They land in one
## graph as three disconnected components, which is a shape [LaneGraph] already supports and
## nothing in the module has to be told about.
class_name TDRouteNet
extends Node

## The graph now says something different. `branches` counts generated edges beyond the first
## for each entrance — the number a HUD would report as "the wave has found two ways in".
signal rebuilt(edge_count: int, branches: int)

## Two traced routes are treated as the same line while they stay within this of each other.
## What decides where the split junction goes.
@export var weld_distance: float = 2.0

## Rebuild by itself when a [TDBuilder] under the same field builds, refunds, relocates or
## loses something. Off, the host calls [method request_rebuild].
@export var auto_rebuild: bool = true

## Seconds to wait after the last change before re-planning.
##
## Not politeness — it is what stops a run of walls costing one full solve each. A player laying
## a line drops five barricades in about a second, and without this every one of them pays for a
## re-plan that the next one immediately invalidates. Zero re-plans on the next idle frame, which
## is the old behaviour.
@export var rebuild_delay: float = 0.12

var field: TDField
var graph: LaneGraph

var _funnels: Array[TDFunnel] = []
## Authored skeleton: `{id, pos, kind}` and `{from, to, points}`.
var _nodes: Array = []
var _legs: Array = []
var _index: Dictionary = {}          # StringName -> lane node index, valid after a rebuild
var _pending: bool = false
var _wait: float = 0.0
## Funnels whose contents changed since the last rebuild. Everything else relays the routes it
## already has — see [method _build_funnel].
var _dirty: Dictionary = {}
var _all_dirty: bool = true
var _last_rebuild_usec: int = 0


func _ready() -> void:
	if field == null:
		field = _find_field()
	if graph == null and field != null:
		graph = field.graph
	if auto_rebuild and field != null:
		field.blocker_destroyed.connect(func(b):
			request_rebuild(b.global_position if is_instance_valid(b) else Vector3.INF))
	set_process(true)


func _find_field() -> TDField:
	var n := get_parent()
	while n != null:
		if n is TDField:
			return n
		n = n.get_parent()
	return null


## Wire a [TDBuilder] up so every placement re-plans the routes. Separate from [method _ready]
## because a builder is often readied after this node, and because a host may want the
## rebuild to happen on its own schedule (once at the end of a build phase, say).
## Where the change happened is passed on wherever a signal carries it, because that is what
## decides how much has to be re-solved. `refunded` and `scuttled` do not carry a position, so
## they fall back to re-planning everything — they are deliberate one-off acts, not something a
## player does five times a second.
func watch(builder: TDBuilder) -> void:
	builder.built.connect(func(item, _e):
		request_rebuild(item.global_position if is_instance_valid(item) else Vector3.INF))
	builder.refunded.connect(func(_e, _a): request_rebuild())
	builder.relocated.connect(func(_i, from, to):
		request_rebuild(from)
		request_rebuild(to))
	builder.scuttled.connect(func(_e, _a): request_rebuild())


# -------------------------------------------------------------------------- the skeleton

func add_node(id: StringName, pos: Vector3, kind: int = LaneGraph.NODE_WAY) -> void:
	_nodes.append({"id": id, "pos": pos, "kind": kind})


## A fixed leg of route between two authored nodes — the elevated walk in, the ramp down.
## `interior` are the markers between them; the endpoints come from the nodes themselves.
func add_leg(from_id: StringName, to_id: StringName,
		interior: PackedVector3Array = PackedVector3Array()) -> void:
	_legs.append({"from": from_id, "to": to_id, "points": interior})


func add_funnel(f: TDFunnel) -> void:
	if not _funnels.has(f):
		_funnels.append(f)


func funnels() -> Array[TDFunnel]:
	return _funnels


func node_position(id: StringName) -> Vector3:
	for n in _nodes:
		if n["id"] == id:
			return n["pos"]
	return Vector3.ZERO


# --------------------------------------------------------------------------- rebuilding

## Something changed at `at`. Coalesced and debounced, and — this is the expensive part —
## only the ZONE the change happened in is re-solved.
##
## A defense here has several build zones that share nothing. Dropping a wall in the middle of
## the map cannot alter the route across a platform on the far side of the level, so re-solving
## that platform is pure waste, and it was most of the cost of a placement.
##
## `Vector3.INF` (the default) means "somewhere, or everywhere" and re-plans the lot. Use it for
## anything that does not know where it happened.
func request_rebuild(at: Vector3 = Vector3.INF) -> void:
	if at == Vector3.INF:
		_all_dirty = true
	else:
		var hit := false
		for f in _funnels:
			if is_instance_valid(f) and f.contains_point(at):
				_dirty[f] = true
				hit = true
		# Outside every zone — a tower on open ground shapes nothing, but a host may have zones
		# this node does not know about, so re-planning is the safe answer and it is rare.
		if not hit:
			_all_dirty = true
	_pending = true
	_wait = rebuild_delay


func _process(delta: float) -> void:
	if not _pending:
		return
	_wait -= delta
	if _wait > 0.0:
		return
	_pending = false
	rebuild()


## How long the last full re-plan took, solves included.
func last_rebuild_msec() -> float:
	return _last_rebuild_usec / 1000.0


## Re-lay the graph now.
##
## Honours the dirty set by default — that is what makes a placement cost one zone instead of
## the level. `force` re-solves every zone regardless, for a level load, a graph swap, or
## anything else that invalidates work this node cannot see.
func rebuild(force: bool = false) -> void:
	if graph == null:
		return
	if force:
		_all_dirty = true
	var started := Time.get_ticks_usec()
	graph.clear()
	_index.clear()

	for n in _nodes:
		_index[n["id"]] = graph.add_node(n["pos"], int(n["kind"]), String(n["id"]))

	for leg in _legs:
		var a: int = _index.get(leg["from"], -1)
		var b: int = _index.get(leg["to"], -1)
		if a < 0 or b < 0:
			push_warning("TDRouteNet: leg %s -> %s names a node that does not exist"
				% [leg["from"], leg["to"]])
			continue
		var e := graph.add_edge(a, b)
		graph.set_edge_marker_list(e, leg["points"])

	var branches := 0
	for f in _funnels:
		branches += _build_funnel(f)

	_dirty.clear()
	_all_dirty = false
	_pending = false
	if field != null:
		field.rebind()
	_last_rebuild_usec = Time.get_ticks_usec() - started
	rebuilt.emit(graph.edge_count(), branches)


## Resolve the funnel's mouths, solve it, and lay its answer into the graph. Returns how many
## EXTRA routes it found beyond one per entrance.
func _build_funnel(f: TDFunnel) -> int:
	var exit_i: int = _index.get(f.exit_id, -1)
	if exit_i < 0:
		push_warning("TDRouteNet: funnel exit '%s' is not an authored node" % f.exit_id)
		return 0

	var entries := PackedVector3Array()
	var entry_nodes := PackedInt32Array()
	for id in f.entry_ids:
		var i: int = _index.get(id, -1)
		if i < 0:
			push_warning("TDRouteNet: funnel entry '%s' is not an authored node" % id)
			continue
		entry_nodes.append(i)
		entries.append(graph.node_position(i))
	if entries.is_empty():
		return 0

	f.entry_points = entries
	f.exit_point = graph.node_position(exit_i)

	# Solve only if something in THIS zone moved. The routes a funnel already worked out are
	# world-space points, so relaying them into a freshly cleared graph is exact — the graph is
	# rebuilt wholesale for index reasons, which is not a reason to redo the pathfinding.
	var answer: Array = f.routes()
	if _all_dirty or _dirty.has(f) or answer.is_empty():
		answer = f.solve()

	# Routes come back tagged with which entrance they belong to; group them so the split /
	# merge structure is worked out per entrance rather than across the whole funnel.
	var by_entry: Dictionary = {}
	for r in answer:
		var k := int(r["entry"])
		if not by_entry.has(k):
			by_entry[k] = []
		by_entry[k].append(r["points"])

	var extra := 0
	for k: int in by_entry.keys():
		if k < 0 or k >= entry_nodes.size():
			continue
		var group: Array = by_entry[k]
		extra += maxi(group.size() - 1, 0)
		_lay_routes(entry_nodes[k], exit_i, group)
	return extra


## One entrance, one exit, and however many ways the solver found between them.
##
## A single route is one edge. Several become the shape the module documents a split as: a
## shared run into a JUNCTION, one edge per branch, and a JUNCTION back into the shared run
## out. Both junctions are dropped when there is nothing shared to put in front of or behind
## them, which is the ordinary case for two corridors that part company at the door.
func _lay_routes(from_node: int, to_node: int, group: Array) -> void:
	if group.is_empty():
		return
	if group.size() == 1:
		_edge_with(from_node, to_node, group[0])
		return

	var lead: PackedVector3Array = group[0]
	var split := _last_common(group, lead, false)
	var merge := _last_common(group, lead, true)
	# Nothing left in the middle to be different about: treat them as parallel edges rather
	# than manufacturing two junctions a hair apart.
	if merge <= split + 1:
		split = 0
		merge = lead.size() - 1

	var start := from_node
	if split > 0:
		start = graph.add_node(lead[split], LaneGraph.NODE_JUNCTION, "")
		_edge_with(from_node, start, _slice(lead, 0, split))
	var finish := to_node
	if merge < lead.size() - 1:
		finish = graph.add_node(lead[merge], LaneGraph.NODE_JUNCTION, "")
		_edge_with(finish, to_node, _slice(lead, merge, lead.size() - 1))

	var split_p := graph.node_position(start)
	var merge_p := graph.node_position(finish)
	for r: PackedVector3Array in group:
		var a := _nearest_index(r, split_p)
		var b := _nearest_index(r, merge_p)
		if b <= a:
			b = r.size() - 1
		_edge_with(start, finish, _slice(r, a, b))


## The furthest point along `lead` that every route in the group still agrees with, walking
## from the start (or from the end, with `reverse`). That is where they part company, and it
## is where the junction goes.
func _last_common(group: Array, lead: PackedVector3Array, reverse: bool) -> int:
	var last := lead.size() - 1
	var n := lead.size()
	for step in n:
		var i := last - step if reverse else step
		var p := lead[i]
		for j in range(1, group.size()):
			if TDFlowField.distance_to_polyline(group[j], p) > weld_distance:
				return maxi(i - 1, 0) if not reverse else mini(i + 1, last)
	# Never parted company at all — identical routes. Forward that means "shared to the very
	# end", backward it means "shared from the very start", and the caller's `merge <= split`
	# guard then collapses them to parallel edges, which is what identical routes are.
	return 0 if reverse else last


static func _nearest_index(route: PackedVector3Array, p: Vector3) -> int:
	var best := INF
	var at := 0
	for i in route.size():
		var d := Vector2(route[i].x - p.x, route[i].z - p.z).length_squared()
		if d < best:
			best = d
			at = i
	return at


static func _slice(points: PackedVector3Array, from: int, to: int) -> PackedVector3Array:
	var out := PackedVector3Array()
	for i in range(from, to + 1):
		out.append(points[i])
	return out


## An edge whose interior markers are `points` with its two endpoints stripped — the graph
## takes those from the nodes, and repeating them puts a duplicate control point on top of the
## node, which the smoothing turns into a visible hook.
func _edge_with(a: int, b: int, points: PackedVector3Array) -> void:
	var e := graph.add_edge(a, b)
	var interior := PackedVector3Array()
	for i in range(1, points.size() - 1):
		interior.append(points[i])
	graph.set_edge_marker_list(e, interior)


## Where the wave is walking right now, for a HUD or a map view: one entry per generated
## route, `{funnel, entry, points, cost}`.
func generated_routes() -> Array:
	var out: Array = []
	for f in _funnels:
		for r in f.routes():
			out.append({"funnel": f.name, "entry": r["entry"], "points": r["points"],
				"cost": r["cost"]})
	return out
