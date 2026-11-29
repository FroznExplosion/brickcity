## td_horde_bridge.gd — keeps a C++ lane horde and this module's game state in agreement.
##
## Part of the portable tower-defense module (res://scripts/td/README.md).
##
## The core walks bodies down a [LaneGraph] and counts what is hitting what. It has no idea
## what a barricade is, which objectives are still standing, or what damage means — those are
## game ideas, and the whole reason the horde is fast is that it does not carry them. So
## something has to sit between the two, and doing it by hand in every host is exactly the
## kind of bookkeeping that goes quietly wrong: a barricade gets relocated and the wave keeps
## queueing at where it used to be.
##
## Three jobs, and nothing else:
##   PUSH the barricade list down     (which edge, how far along, in a stable id order)
##   PUSH which edges still lead to something alive
##   PULL the per-tick attacker census back and apply damage through the ordinary paths
##
## ─── The core is DUCK-TYPED, never named ────────────────────────────────────────────────
##
## [member core] is an `Object`, and every call is guarded by `has_method`. Naming the C++
## class here would drag a specific GDExtension into every reuse of this module, which is the
## same reason [TDDamageable] duck-types its health delegate rather than naming `HealthPool`.
## Anything answering to the five calls below works, including a test double.
##
##     set_lane_blockers(edges: PackedInt32Array, dists: PackedFloat32Array)
##     set_lane_live(per_edge: PackedByteArray)
##     get_lane_blocker_attackers() -> PackedInt32Array
##     get_lane_objective_attackers() -> PackedInt32Array
##     spawn_lane_batch(positions: PackedVector3Array, hp: float, door_node: int)
##
## ─── Why the census is polled rather than pushed ────────────────────────────────────────
##
## The core reports how many walkers are hitting each thing THIS TICK, not how much damage to
## deal. It cannot know: this project's objectives run a layered health pool with elements and
## the next one has a float. Multiplying a count by a rate is the smallest possible seam that
## keeps every damage rule on the game side.
class_name TDHordeBridge
extends Node

## A horde body reached an objective's ring and is hitting it.
signal horde_at_objective(objective: TDObjective, attackers: int, damage: float)
## A horde body is hitting a barricade.
signal horde_at_blocker(blocker: TDBlocker, attackers: int, damage: float)

## Damage one walker does per second, to a barricade or an objective alike. Per second rather
## than per swing because the census is a rate, not an event — there is no individual body on
## this side to own a swing timer.
@export var damage_per_second: float = 16.0
## Element id handed to whatever is hit, for projects that have elements.
@export var element_id: StringName = &""
## Seconds between rebuilds of the pushed-down state. This is not a physics step — a barricade
## being registered, destroyed or relocated is a human-speed event.
@export var push_interval: float = 0.25
## Health a released body spawns with.
@export var body_health: float = 100.0

var field: TDField
## Duck-typed; see the class comment. Unset, this node does nothing at all.
var core: Object

## Rebuilt on the push cadence: parallel to what the core was handed, so index i in the
## returned census is `_blk_by_id[i]`. A wide barricade covering three lanes appears three
## times, because "which wall" and "which stretch of which lane" are different questions.
var _blk_by_id: Array[TDBlocker] = []
var _timer: float = 0.0


func _ready() -> void:
	if field == null:
		field = _find_field()
	_push()


func _find_field() -> TDField:
	var n := get_parent()
	while n != null:
		if n is TDField:
			return n
		n = n.get_parent()
	return null


func has_core() -> bool:
	return core != null and is_instance_valid(core)


## Release one body onto a route. The [member TDSpawner.release] seam in one line:
##
##     spawner.release = func(at): return bridge.release(at, door_node)
func release(at: Vector3, door: int = -1) -> bool:
	if not has_core() or not core.has_method("spawn_lane_batch"):
		return false
	core.spawn_lane_batch(PackedVector3Array([at]), body_health, door)
	return true


## Put every horde body standing inside `funnel` onto the lanes. Returns how many changed over.
##
## The other half of an open-approach defense: out in the field the horde walks a flow field of
## its own, and at the mouth of a build zone it has to become a lane walker or the barricades
## the player snapped together are scenery it wanders past.
##
## Duck-typed like everything else here, so a core without the call simply converts nothing and
## a project with no GDExtension at all still runs — the node bodies handed over by
## [TDFlowAgent] are unaffected either way.
##
## Cheap enough to call every frame (it is one pass over the pool, inside C++), and it SHOULD
## be: a body that reached the mouth on a frame this was not called keeps walking into the
## defense as a free agent, which is the one failure the whole handover exists to prevent.
func convert_in_funnel(funnel: TDFunnel, door_node_index: int = -1) -> int:
	if not has_core() or funnel == null or not core.has_method("lane_convert_in_box"):
		return 0
	var half := Vector3(funnel.size.x * 0.5,
		funnel.height_band if funnel.height_band >= 0.0 else 1000.0,
		funnel.size.y * 0.5)
	return int(core.lane_convert_in_box(funnel.global_position, half, door_node_index))


## Lane node index of a doorway id, for [method release]. -1 is "join the nearest lane from
## wherever it landed", which is the Outbreak case.
func door_node(id: StringName) -> int:
	if field == null or field.graph == null or id.is_empty():
		return -1
	return field.graph.find_node_by_id(id)


func _process(delta: float) -> void:
	if not has_core():
		return
	_timer -= delta
	if _timer <= 0.0:
		_timer = push_interval
		_push()
	_pull(delta)


# ---------------------------------------------------------------------------------- push

## Hand the core the current walls and the current live routes.
##
## Rebuilt wholesale on a cadence rather than diffed on events. There is no single signal that
## covers every way the answer changes — registration, destruction, a relocation, a graph
## rebind, an objective dying — and a diff that misses one of them leaves a wave queueing at a
## barricade that is no longer there, which is the worst kind of wrong because it looks like
## the pathing is broken.
func _push() -> void:
	if field == null or not has_core():
		return
	var edges := PackedInt32Array()
	var dists := PackedFloat32Array()
	_blk_by_id.clear()
	for b in field.blockers():
		# `is_active` and not `is_destroyed`: a wall still spinning up after a relocation holds
		# nothing, and the horde has to agree with TDField.blocker_ahead about that or the two
		# halves of the same wave behave differently at the same wall.
		if not is_instance_valid(b) or not b.is_active() or b.is_preview():
			continue
		for e in b.covered_edges():
			var at := b.stop_distance_on(e)
			if at < 0.0:
				continue
			edges.push_back(e)
			dists.push_back(at)
			_blk_by_id.append(b)
	if core.has_method("set_lane_blockers"):
		core.set_lane_blockers(edges, dists)

	if core.has_method("set_lane_live") and field.graph != null:
		var live := PackedByteArray()
		live.resize(field.graph.edge_count())
		for e in field.graph.edge_count():
			live[e] = 1 if field.edge_leads_to_live(e) else 0
		core.set_lane_live(live)


# ---------------------------------------------------------------------------------- pull

## Read the per-tick census and turn it into damage.
##
## Scaled by `delta`, because the census is "how many are hitting this right now" and the host
## frame rate is not the sim's tick rate. Multiplying a count by a per-second rate by the
## frame's own delta is the only version that gives the same damage at 30 fps and 144.
func _pull(delta: float) -> void:
	if field == null:
		return

	if core.has_method("get_lane_blocker_attackers"):
		var hits: PackedInt32Array = core.get_lane_blocker_attackers()
		for i in mini(hits.size(), _blk_by_id.size()):
			var n := hits[i]
			if n <= 0:
				continue
			var b := _blk_by_id[i]
			if not is_instance_valid(b) or b.is_destroyed():
				continue
			var dmg := float(n) * damage_per_second * delta
			var dealt := b.take_damage(dmg, element_id)
			horde_at_blocker.emit(b, n, dealt)

	if core.has_method("get_lane_objective_attackers") and field.graph != null:
		var hits2: PackedInt32Array = core.get_lane_objective_attackers()
		for node in hits2.size():
			var n := hits2[node]
			if n <= 0:
				continue
			var o := field.objective_at_node(node)
			if o == null or o.is_destroyed():
				continue
			var dmg := float(n) * damage_per_second * delta
			var dealt := o.hit(dmg, self, element_id)
			horde_at_objective.emit(o, n, dealt)
