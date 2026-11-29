## lane_walker.gd — the follow rule, as one reusable object.
##
## Owned by anything that walks a [LaneGraph]: the preview walker in the lane test bed, and
## [BaseGhost] once possessed props route to the Ecto-Rig. The C++ horde runs the identical
## rule inside SwarmCore rather than calling this — GDScript per agent per tick is exactly
## what the swarm plan forbids — so any change here has to be mirrored there.
##
## Soft steering, not a rail. It returns a DESIRED VELOCITY and asks the caller where the
## body actually ended up; progress along the lane is the body's position PROJECTED onto the
## curve, clamped so it never rewinds. That is what makes the vacuum beam work: a ghost
## dragged sideways or held against a barricade projects to the same offset and makes no
## progress without any special case, and [method rejoin] puts it back on the nearest lane
## when the beam lets go.
##
## Progress was originally integrated from travelled distance, which does not work: soft
## steering cuts every corner, so the distance a walker actually travels is SHORTER than
## the curve it is following. On a bent lane the integral falls permanently behind, the
## lookahead target ends up behind the walker, and it turns around and oscillates in place.
## Measured: ~11% of walkers never arrived. Projection asks where the body IS, so a cut
## corner reads as progress, which is what it is.
class_name LaneWalker
extends RefCounted

## Seconds of travel to aim ahead by. Too small and the walker saws across the centreline
## on curves; too large and it cuts corners off the lane entirely.
const LOOKAHEAD_TIME := 0.55
const LOOKAHEAD_MIN := 1.2
const LOOKAHEAD_MAX := 4.0
## Drifted this far off the centreline (beyond its own lateral offset) and the walker
## re-queries the graph instead of steering at a target it has been dragged away from.
const REJOIN_DIST := 2.5
## The last steering target on a lane sits at the walker's lateral offset BESIDE the end
## node, so a crowd fans out around the Ecto-Rig instead of stacking on one point. It
## therefore never quite projects to the full curve length — arrival is proximity to the
## end node, not offset equality.
##
## The threshold MUST include that lateral offset (see [method _arrive_radius]). A walker
## converges on a point exactly |lateral| metres from the end node, so a fixed radius
## smaller than the widest offset leaves it orbiting the node forever: ~20% of a crowd
## silently never arrived, and the ones that did were simply the ones with small offsets.
const ARRIVE_RADIUS := 1.1

var graph: LaneGraph

## Current edge, metres travelled along it, and this walker's fixed offset across the lane.
var edge: int = -1
var dist: float = 0.0
var lateral: float = 0.0

var speed: float = 2.6
## Node index reached when the lane ends at an objective; -1 while still travelling.
var arrived_at: int = -1

## Optional `func(edge: int) -> bool`. Edges it rejects are skipped at junctions and when
## rejoining. The defense layer sets this to "this edge still leads to something alive", and
## without it a wave walks to a wrecked Sub-Anchor, finds nothing, rejoins the nearest lane
## — which is the lane it just walked — and loops there forever.
##
## Deliberately a Callable rather than a flag: liveness is a game-layer idea, and the follow
## rule must not learn what an objective is.
var edge_filter: Callable

var _rng: RandomNumberGenerator


func _init(p_graph: LaneGraph = null, p_rng: RandomNumberGenerator = null) -> void:
	graph = p_graph
	_rng = p_rng if p_rng != null else RandomNumberGenerator.new()


## Spawn at a doorway. `door` is a node index; pass -1 to pick a random DOOR node.
## Returns false when the graph has no doorway to leave from.
func start_at_door(door: int = -1) -> bool:
	if graph == null:
		return false
	if door < 0:
		var ds := graph.doors()
		if ds.is_empty():
			return false
		door = ds[_rng.randi_range(0, ds.size() - 1)]
	var e := pick_edge(door)
	if e < 0:
		return false          # a doorway wired to nothing; LaneGraph.validate() flags these
	_enter(e, 0.0)
	return true


## Drop onto whatever lane is closest — how a ghost that was never spawned on a lane
## (or one released by the vacuum beam) joins the flow.
func start_nearest(pos: Vector3) -> bool:
	if graph == null:
		return false
	var e := nearest_edge(pos)
	if e < 0:
		return false
	_enter(e, graph.edge_offset_of(e, pos))
	return true


## Nearest edge to a point, honouring [member edge_filter]. Falls back to the unfiltered
## answer when the filter rejects everything, so a walker is never left with no lane at all.
func nearest_edge(pos: Vector3) -> int:
	if not edge_filter.is_valid():
		return int(graph.nearest(pos)["edge"])
	var best := -1
	var best_d := INF
	for e in graph.edge_count():
		if graph.edge_length(e) <= 0.0 or not bool(edge_filter.call(e)):
			continue
		var d := graph.edge_closest_point(e, pos).distance_squared_to(pos)
		if d < best_d:
			best_d = d
			best = e
	return best if best >= 0 else int(graph.nearest(pos)["edge"])


## Weighted branch pick at a junction, honouring [member edge_filter]. With no filter this
## is the C++ [method LaneGraph.next_edge] straight through.
func pick_edge(node: int) -> int:
	if not edge_filter.is_valid():
		return graph.next_edge(node, _rng.randf())
	var es := graph.outgoing(node)
	var ok := PackedInt32Array()
	var total := 0.0
	for e in es:
		if bool(edge_filter.call(e)):
			ok.push_back(e)
			total += graph.edge_weight(e)
	if ok.is_empty():
		return graph.next_edge(node, _rng.randf())   # nothing alive down any branch
	if total <= 0.0:
		return ok[_rng.randi_range(0, ok.size() - 1)]
	var pick := _rng.randf() * total
	var acc := 0.0
	for e in ok:
		acc += graph.edge_weight(e)
		if pick <= acc:
			return e
	return ok[ok.size() - 1]


func _enter(e: int, at: float) -> void:
	edge = e
	dist = at
	arrived_at = -1
	# Fixed per walker for the whole run, so a crowd walks abreast across the lane instead
	# of conga-lining down the centreline. Re-rolled per edge because lanes differ in width.
	var w := graph.edge_width(e)
	lateral = _rng.randf_range(-w, w) * 0.85


func is_active() -> bool:
	return graph != null and edge >= 0 and arrived_at < 0


## Where this walker is steering, in world space. Also what a debug draw should show.
##
## `max_dist` caps how far along the lane the aim point may sit. A barricade uses it to stop
## the crowd short: without a cap the lookahead target sits BEYOND the blocker, so a walker
## halted at the barricade still leans through it and the wall reads as porous.
func target_point(max_dist: float = INF) -> Vector3:
	if graph == null or edge < 0:
		return Vector3.ZERO
	var ahead := clampf(speed * LOOKAHEAD_TIME, LOOKAHEAD_MIN, LOOKAHEAD_MAX)
	var d := minf(dist + ahead, max_dist)
	return graph.sample_dist(edge, d) + graph.right_dist(edge, d) * lateral


## Desired velocity for this frame. Caller adds separation/avoidance and moves the body.
func desired_velocity(from: Vector3, max_dist: float = INF) -> Vector3:
	if not is_active():
		return Vector3.ZERO
	var to := target_point(max_dist) - from
	to.y = 0.0
	if to.length_squared() < 1e-6:
		return Vector3.ZERO
	# Ease off over the last stride so a walker settles against a barricade instead of
	# jittering back and forth across its stop line.
	var reach := to.length()
	return to.normalized() * (speed * minf(reach / 0.6, 1.0))


## Call AFTER moving the body, with where it ended up. Returns true when it has just
## reached the end of the route.
##
## `dist` only ever climbs. A lane that doubles back near itself can project a body onto a
## later part of the same curve, and taking the max means that reads as a shortcut rather
## than as the walker teleporting backwards mid-route — which is the failure that actually
## looks broken on screen.
func advance(pos: Vector3, _delta: float) -> bool:
	if not is_active():
		return false
	var proj := graph.edge_offset_of(edge, pos)
	if proj > dist:
		dist = proj

	var guard := 0
	while true:
		var node := graph.edge_to(edge)
		var end := graph.node_position(node)
		# FULL 3D, not the horizontal distance. A bridge and the road under it are the same
		# point in plan view, so a flat test arrives a walker at a node one storey away from
		# the one it is actually walking to.
		var to_end := pos.distance_to(end)
		if to_end > _arrive_radius() and dist < graph.edge_length(edge) - 0.05:
			break
		if graph.node_kind(node) == LaneGraph.NODE_OBJECTIVE:
			arrived_at = node
			return true
		var nxt := pick_edge(node)
		if nxt < 0:
			# A dead end that is not an objective. Stop here rather than teleport; the
			# tool's validate() pass is what should have caught this at author time.
			arrived_at = node
			return true
		_enter(nxt, graph.edge_offset_of(nxt, pos))
		# Zero-length or stacked edges could otherwise chain forever in one call.
		guard += 1
		if guard > 8:
			break
	# `_delta` is unused by the projection rule — progress comes from position, not time.
	# Kept in the signature because the SwarmCore mirror needs it for its fixed-tick variant
	# and the two must not drift apart.
	return false


## A walker walking its lane's full width comes to rest |lateral| from the end node, so the
## arrival ring has to clear its own offset or it never closes.
func _arrive_radius() -> float:
	return ARRIVE_RADIUS + absf(lateral)


## Height of the lane at the walker's current offset — the surface it should be standing on.
##
## Steering stays horizontal on purpose ([method desired_velocity] flattens it): the lane IS
## the walkable surface, so its height is something to be PLACED at rather than steered toward.
## Steering at it as well would fight the placement and make a walker bob on every slope.
func lane_height() -> float:
	if graph == null or edge < 0:
		return 0.0
	return graph.sample_dist(edge, dist).y


## Snap back onto the nearest lane if the body has been dragged clear of this one. Cheap
## enough to call every frame for node ghosts; the horde does it on a stagger.
func rejoin(pos: Vector3) -> void:
	if graph == null or edge < 0:
		return
	var on_lane := graph.sample_dist(edge, dist)
	# 3D for the same reason arrival is: without it a walker on a bridge reads as being exactly
	# on the road below and never rejoins the lane it is actually on. This is only safe because
	# the body follows the lane's own height — see [member LaneAgent.follow_lane_height]; with a
	# body pinned flat under a raised lane the height difference alone would trip a rejoin every
	# single frame.
	var off := pos.distance_to(on_lane)
	if off <= REJOIN_DIST + absf(lateral):
		return
	var e := nearest_edge(pos)
	if e < 0:
		return
	_enter(e, graph.edge_offset_of(e, pos))
