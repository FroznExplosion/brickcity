## td_field.gd — the one node the whole defense layer finds each other through.
##
## Part of the portable tower-defense module (see res://scripts/td/README.md). Holds the
## [LaneGraph] and the live registries: objectives being defended, blockers standing on the
## lanes, and the agents walking them.
##
## Deliberately has no idea what an "agent" is made of. It stores whatever registers, and
## answers three questions:
##   which objective is at this lane node · is anything blocking this stretch of lane ·
##   who else is standing near me
##
## Registration is push, not scan: nothing here searches the scene tree, so this module
## drops into a project with any node layout. Everything registers in [code]_ready[/code]
## and unregisters on [code]tree_exiting[/code].
class_name TDField
extends Node3D

signal objective_destroyed(objective: TDObjective)
## Every objective is down — the mission-failed hook. Fires once.
signal all_objectives_destroyed
signal blocker_destroyed(blocker: TDBlocker)
signal agent_arrived(agent: LaneAgent, objective: TDObjective)
## Re-emitted from [TDThreat] when a lane that was shut becomes walkable. Lives here rather
## than being wired between the two nodes directly because registration order is not fixed —
## a builder is often ready before the threat scanner is, and a signal on the field is
## available to both whatever order they arrive in. Never fires when no [TDThreat] is present.
signal lane_breached(blocker: TDBlocker)

## The routes. Set before anything registers, or reassign and call [method rebind].
@export var graph: LaneGraph

## Optional `func(body: Node3D, delta: float) -> float` — per-entity time dilation.
##
## Every [LaneAgent] ticks through this, so a stasis field stops a horde ADVANCING on the
## objective rather than merely slowing its wobble. A Callable because the module must not
## name any one project's time system; unset, agents run on plain frame delta.
##
##     field.time_source = func(b, d): return EntityTime.delta_for(b, d)
var time_source: Callable

## The scanner, when the level has one. Optional: everything here works without it, and a
## HUD or a builder reads it through null checks rather than requiring it in the scene.
var threat: TDThreat

## Live time bubbles. Registered rather than chained onto [member time_source] one at a time,
## because unhooking a middle link out of a chain of Callables is a bug waiting to happen and
## because overlapping bubbles have to combine by a rule, not by whatever order they wired
## themselves up in.
var _stasis: Array[TDStasis] = []

var _objectives: Array[TDObjective] = []
var _blockers: Array[TDBlocker] = []
var _agents: Array[LaneAgent] = []
var _failed: bool = false

## Lane nodes from which a LIVE objective is still reachable. Rebuilt lazily, invalidated
## whenever an objective dies or the graph is rebound.
var _live_reach: Dictionary = {}
var _reach_dirty: bool = true


func set_graph(g: LaneGraph) -> void:
	graph = g
	rebind()


# --------------------------------------------------------------------------------- time

## The one place anything in this module converts a frame delta into the delta it should
## actually tick on. Both [LaneAgent] and [TDTurret] run through it, which is what makes a
## stasis bubble stop a tower firing as well as a wave advancing — a bubble that froze only
## the enemies would be thirty seconds of free tower DPS, and players would fire it while
## WINNING rather than when they are in trouble.
##
## Host dilation first, then bubbles, so a project's own time system still owns the entity
## and this module only ever scales what that system handed back.
func delta_for(node: Node3D, delta: float) -> float:
	var d := delta
	if time_source.is_valid() and is_instance_valid(node):
		d = float(time_source.call(node, d))
	return d * stasis_scale_at(node)


## Overlapping bubbles take the STRONGEST slow, never the product — they are places, not
## stacking effects, and this is the same rule `SwarmCore`'s spatial time fields use. Two
## overlapping half-speed zones must not silently become a quarter.
func stasis_scale_at(node: Node3D) -> float:
	if _stasis.is_empty() or not is_instance_valid(node):
		return 1.0
	var lowest := 1.0
	for s in _stasis:
		if is_instance_valid(s):
			lowest = minf(lowest, s.scale_for(node))
	return lowest


func register_stasis(s: TDStasis) -> void:
	if not _stasis.has(s):
		_stasis.append(s)


func unregister_stasis(s: TDStasis) -> void:
	_stasis.erase(s)


## Is anything freezing the level right now? What a HUD asks to draw the overlay.
func stasis_active() -> bool:
	for s in _stasis:
		if is_instance_valid(s) and s.is_active():
			return true
	return false


## Re-resolve everything against the current graph. Call after loading a different lane
## file, or after the author tool edits one — objectives are bound to lane NODE IDS, and
## node indices shift when a graph is edited.
func rebind() -> void:
	for o in _objectives:
		if is_instance_valid(o):
			o.bind(self)
	for b in _blockers:
		if is_instance_valid(b):
			b.recompute_coverage(graph)
	_reach_dirty = true


# -------------------------------------------------------------- live routes (the filter)

## Does walking this edge still lead to something worth attacking?
##
## Handed to [member LaneWalker.edge_filter] by every agent. Without it a wave routes to a
## Sub-Anchor a turret already destroyed, finds nothing there, rejoins the NEAREST lane —
## the one it just walked — and ping-pongs on that dead end forever.
func edge_leads_to_live(edge: int) -> bool:
	if graph == null:
		return true
	if _reach_dirty:
		_rebuild_reach()
	if _live_reach.is_empty():
		return true      # nothing left alive: filter nothing, let the walkers wander
	return _live_reach.has(graph.edge_to(edge))


## Backward flood from every live objective over incoming edges.
func _rebuild_reach() -> void:
	_reach_dirty = false
	_live_reach.clear()
	if graph == null:
		return
	var stack: Array[int] = []
	for o in _objectives:
		if not is_instance_valid(o) or o.is_destroyed() or o.lane_node < 0:
			continue
		if not _live_reach.has(o.lane_node):
			_live_reach[o.lane_node] = true
			stack.append(o.lane_node)
	while not stack.is_empty():
		var n: int = stack.pop_back()
		for e in graph.incoming(n):
			var from := graph.edge_from(e)
			if not _live_reach.has(from):
				_live_reach[from] = true
				stack.append(from)


# ------------------------------------------------------------------------- objectives

func register_objective(o: TDObjective) -> void:
	if _objectives.has(o):
		return
	_objectives.append(o)
	o.destroyed.connect(_on_objective_destroyed.bind(o))
	o.bind(self)
	_reach_dirty = true


func unregister_objective(o: TDObjective) -> void:
	_objectives.erase(o)
	_reach_dirty = true


func objectives() -> Array[TDObjective]:
	return _objectives


## Which objective sits at this lane node, if any. This is the lookup an agent does the
## moment its route ends.
func objective_at_node(node_index: int) -> TDObjective:
	if graph == null or node_index < 0:
		return null
	var id := graph.node_id(node_index)
	for o in _objectives:
		if is_instance_valid(o) and not o.is_destroyed() and o.lane_node_id == id:
			return o
	return null


func objective_by_id(id: StringName) -> TDObjective:
	for o in _objectives:
		if is_instance_valid(o) and o.lane_node_id == id:
			return o
	return null


func live_objective_count() -> int:
	var n := 0
	for o in _objectives:
		if is_instance_valid(o) and not o.is_destroyed():
			n += 1
	return n


func _on_objective_destroyed(o: TDObjective) -> void:
	_reach_dirty = true
	objective_destroyed.emit(o)
	if not _failed and live_objective_count() == 0:
		_failed = true
		all_objectives_destroyed.emit()


# --------------------------------------------------------------------------- blockers

func register_blocker(b: TDBlocker) -> void:
	if _blockers.has(b):
		return
	_blockers.append(b)
	# The back-reference has to be set HERE, not in the blocker's _ready: a turret's own
	# _process is gated on having a field, and manual registration must work the same way
	# as auto-registration by parenting.
	b.field = self
	b.destroyed.connect(_on_blocker_destroyed.bind(b))
	b.recompute_coverage(graph)


func unregister_blocker(b: TDBlocker) -> void:
	_blockers.erase(b)


func blockers() -> Array[TDBlocker]:
	return _blockers


## The first ACTIVE blocker standing on `edge` between `from_dist` and `from_dist + reach`.
## Lane-relative rather than a physics query on purpose: a barricade's job is to be a
## predictable wall on a known route, which is the whole reason lanes are authored.
##
## "Active" rather than "not destroyed" because a blocker that was just relocated is still
## spinning up and does not stop anything yet — that inert window is the entire price of
## moving towers for free, and it has to be visible to the wave to be a price at all.
## `channel` is what is travelling — a wall that does not stop that channel is not there as far
## as this query is concerned, and the body walks straight through it without stopping to attack
## something it cannot hurt and that cannot hurt it. Empty asks about anything, which is what
## every caller before channels existed meant.
func blocker_ahead(edge: int, from_dist: float, reach: float,
		channel: StringName = &"") -> TDBlocker:
	var best: TDBlocker = null
	var best_at := INF
	for b in _blockers:
		if not is_instance_valid(b) or not b.is_active():
			continue
		if not b.stops_channel(channel):
			continue
		var at := b.stop_distance_on(edge)
		if at < 0.0:
			continue
		if at < from_dist or at > from_dist + reach:
			continue
		if at < best_at:
			best_at = at
			best = b
	return best


func _on_blocker_destroyed(b: TDBlocker) -> void:
	blocker_destroyed.emit(b)


# ------------------------------------------------------------------------------- threat

## Push-registered like everything else. Only the last one registered is kept: two scanners
## would pay a breach bounty twice, and there is nothing a second one could see that the
## first cannot.
func register_threat(t: TDThreat) -> void:
	if threat == t:
		return
	if threat != null and is_instance_valid(threat) \
			and threat.breached.is_connected(_on_threat_breached):
		threat.breached.disconnect(_on_threat_breached)
	threat = t
	if t != null and not t.breached.is_connected(_on_threat_breached):
		t.breached.connect(_on_threat_breached)


func _on_threat_breached(blocker: TDBlocker, _opened: PackedInt32Array) -> void:
	lane_breached.emit(blocker)


# ----------------------------------------------------------------------------- agents

func register_agent(a: LaneAgent) -> void:
	if not _agents.has(a):
		_agents.append(a)


func unregister_agent(a: LaneAgent) -> void:
	_agents.erase(a)


func agents() -> Array[LaneAgent]:
	return _agents


func live_agent_count() -> int:
	var n := 0
	for a in _agents:
		if is_instance_valid(a):
			n += 1
	return n


## Agents within `radius` of a point. The targeting query every turret runs.
##
## Linear scan for the same reason [method separation] is — see the README's "when NOT to
## use this". A level's worth of node entities is tens; a horde belongs in SwarmCore.
## Agents within `radius` of a point, optionally inside a vertical band.
##
## `height` is a HALF-BAND in metres, or -1 for no limit. It exists because plain range is a
## SPHERE, and "within eight metres" includes eight metres straight up — so a tower standing in
## the street shoots the wave crossing the bridge above it, through the bridge. On a level with
## one floor the two answers are identical, which is why -1 is the default.
func agents_near(pos: Vector3, radius: float, height: float = -1.0) -> Array[LaneAgent]:
	var out: Array[LaneAgent] = []
	var r2 := radius * radius
	for a in _agents:
		if not is_instance_valid(a):
			continue
		var p := a.body_position()
		if height >= 0.0 and absf(p.y - pos.y) > height:
			continue
		if p.distance_squared_to(pos) <= r2:
			out.append(a)
	return out


## Closest agent within `radius`, or null. Separate from [method agents_near] so the common
## case allocates nothing. `height` is the same vertical half-band.
## `channels` filters by [member LaneAgent.channel] — empty takes anything. A tower whose damage
## type is useless against half the wave must not point at that half: it would sit there firing
## blanks at a target it cannot hurt while the one it can walks past.
func nearest_agent(pos: Vector3, radius: float, height: float = -1.0,
		channels: Array[StringName] = []) -> LaneAgent:
	var best: LaneAgent = null
	var best_d := radius * radius
	for a in _agents:
		if not is_instance_valid(a):
			continue
		if not channels.is_empty() and not channels.has(a.channel):
			continue
		var p := a.body_position()
		if height >= 0.0 and absf(p.y - pos.y) > height:
			continue
		var d := p.distance_squared_to(pos)
		if d <= best_d:
			best_d = d
			best = a
	return best


## Crowd push-apart. Linear scan: this module drives NODE entities, of which a level holds
## tens, not thousands. A horde belongs in SwarmCore, which has its own spatial hash — see
## the README's "when NOT to use this" note.
func separation(from: LaneAgent, radius: float) -> Vector3:
	var push := Vector3.ZERO
	if radius <= 0.0:
		return push
	var here := from.body_position()
	for a in _agents:
		if a == from or not is_instance_valid(a):
			continue
		var d := here - a.body_position()
		d.y = 0.0
		var gap := d.length()
		if gap > 0.001 and gap < radius:
			push += d / gap * (radius - gap)
	return push


func report_arrival(a: LaneAgent, o: TDObjective) -> void:
	agent_arrived.emit(a, o)
