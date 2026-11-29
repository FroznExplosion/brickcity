## lane_agent.gd — attaches to any body and walks it down the lanes to an objective.
##
## Part of the portable tower-defense module (res://scripts/td/README.md). This is the
## bridge between the pure follow rule ([LaneWalker]) and a real scene node.
##
## It is a COMPONENT, not a base class. Nothing in this project's ghost code knows the lane
## system exists: a spawner adds one of these as a child of a [code]BaseGhost[/code], wires
## two optional callables, and the ghost walks. That is what keeps possessed props, a plain
## capsule, and whatever the next project spawns on exactly the same code path — and what
## lets the ghost keep being shot, drained, shattered and dragged with none of it mentioned
## here.
##
## Two seams cover the awkward cases:
##   [member suspend_when] — return true while something else owns the body (this project:
##       the vacuum beam has it tethered). The agent stops steering and rejoins the nearest
##       lane the moment it is released.
##   [member drive_body]   — false makes the agent purely advisory: it publishes
##       [member desired_velocity] and the owner does the moving, which is what a
##       CharacterBody3D with its own [code]move_and_slide[/code] needs.
class_name LaneAgent
extends Node3D

## Reached the end of a route and started hitting the thing at the end of it.
signal arrived(objective: TDObjective)
## Ran into a barricade and stopped to break it.
signal blocked(blocker: TDBlocker)
signal attacked(target: Node, amount: float)
## Nowhere left to walk — no lane, or every objective is gone.
signal route_lost

enum State {
	TRAVEL,     ## walking the lane
	BLOCKED,    ## stopped at a barricade, hitting it
	ATTACKING,  ## at the objective, hitting it
	SUSPENDED,  ## something else owns the body (tethered, ragdolled, carried)
	IDLE,       ## no route
}

@export var speed: float = 2.6
@export var separation_radius: float = 0.9
@export var separation_strength: float = 1.4
@export var attack_damage: float = 14.0
@export var attack_interval: float = 0.9
## How far ahead to look for a barricade. Wider than a stride, so a blocker is noticed
## before the walker is already inside it.
@export var block_lookahead: float = 3.0
## False = advisory only; read [member desired_velocity] and move the body yourself.
@export var drive_body: bool = true
## Pins the body vertically instead of letting steering drift it. Off for anything that flies,
## or for a body with its own gravity.
@export var lock_to_ground: bool = true
## Pin to the LANE's own height rather than to [member ground_height].
##
## The lane is the walkable surface, so a ramp, a bridge or a gantry is expressed by where its
## markers were placed and the body simply stands on it. This is what makes overlapping routes
## work at all: without it every walker is flattened to one plane, so a body on the bridge and
## a body on the road under it occupy the same point and neither the rejoin test nor a tower's
## targeting can tell them apart.
##
## Falls back to [member ground_height] whenever there is no live route — a body that has just
## been dropped by the beam, or one whose objective died.
@export var follow_lane_height: bool = true
@export var ground_height: float = 0.0
@export var face_travel: bool = true
@export var turn_rate: float = 9.0

var field: TDField
var walker: LaneWalker
## What actually moves. Defaults to the parent, so the component just works as a child.
var body: Node3D
## Optional: return true while some other system owns the body.
var suspend_when: Callable
## Optional: damage element id passed to whatever this hits.
var element_id: StringName = &""

## WHAT this body is, as an opaque host id — see [member TDBlocker.stops].
##
## A wall that does not stop this channel is not a wall to this body: it walks through without
## stopping and without attacking, because a barricade it cannot hurt and that cannot hold it is
## not an obstacle, it is scenery. Empty (the default) is stopped by everything, which is the
## right answer for a project with one kind of enemy.
##
## Assignable mid-walk, and this project does exactly that: shatter the furniture a ghost is
## wearing and the spirit that steps out is a different channel from the wardrobe that arrived.
var channel: StringName = &""

var state: State = State.IDLE
var desired_velocity: Vector3 = Vector3.ZERO
var target_objective: TDObjective
var target_blocker: TDBlocker

var _attack_timer: float = 0.0
var _was_suspended: bool = false


func _ready() -> void:
	if body == null:
		var p := get_parent()
		body = p as Node3D if p is Node3D else self
	if field == null:
		field = _find_field()
	if field != null:
		field.register_agent(self)


func _find_field() -> TDField:
	var n := get_parent()
	while n != null:
		if n is TDField:
			return n
		n = n.get_parent()
	return null


func _exit_tree() -> void:
	if field != null:
		field.unregister_agent(self)


## Set up and start walking. `door` is a lane node index; -1 picks a random doorway.
func launch(p_field: TDField, door: int = -1, rng: RandomNumberGenerator = null) -> bool:
	field = p_field
	if field == null or field.graph == null:
		return false
	field.register_agent(self)
	walker = LaneWalker.new(field.graph, rng)
	walker.speed = speed
	# Junction picks and rejoins skip branches whose objectives are already wrecked.
	walker.edge_filter = field.edge_leads_to_live
	if not walker.start_at_door(door):
		state = State.IDLE
		route_lost.emit()
		return false
	state = State.TRAVEL
	return true


## Join whatever lane is nearest — for bodies that appear off-route (a ghost that phased
## through a wall, or one the beam dropped somewhere odd).
func launch_nearest(p_field: TDField, rng: RandomNumberGenerator = null) -> bool:
	field = p_field
	if field == null or field.graph == null:
		return false
	field.register_agent(self)
	walker = LaneWalker.new(field.graph, rng)
	walker.speed = speed
	# Junction picks and rejoins skip branches whose objectives are already wrecked.
	walker.edge_filter = field.edge_leads_to_live
	if not walker.start_nearest(body_position()):
		state = State.IDLE
		route_lost.emit()
		return false
	state = State.TRAVEL
	return true


func body_position() -> Vector3:
	return body.global_position if is_instance_valid(body) else global_position


func is_walking() -> bool:
	return state == State.TRAVEL


# ------------------------------------------------------------------------------- tick

func _process(delta: float) -> void:
	if walker == null or field == null:
		return

	# Host time, not engine time. A stasis bubble has to stop a horde ADVANCING on the
	# objective, not merely slow its wobble — and `Engine.time_scale` is global, which in a
	# co-op game would freeze the other three players too. The field folds together the
	# project's own dilation (a Callable, so the module never names this project's
	# `EntityTime`) and any live [TDStasis]; unset and with no bubbles it is a plain delta.
	delta = field.delta_for(body, delta)

	if _check_suspended():
		return

	match state:
		State.TRAVEL: _tick_travel(delta)
		State.BLOCKED: _tick_blocked(delta)
		State.ATTACKING: _tick_attacking(delta)
		State.IDLE: desired_velocity = Vector3.ZERO


## While something else owns the body, steer nothing and let it be moved. On release,
## rejoin the nearest lane: after being dragged across a room by the vacuum beam, the edge
## the agent was on is no longer the one it is standing next to.
func _check_suspended() -> bool:
	var now := suspend_when.is_valid() and bool(suspend_when.call())
	if now:
		desired_velocity = Vector3.ZERO
		state = State.SUSPENDED
		_was_suspended = true
		return true
	if _was_suspended:
		_was_suspended = false
		walker.rejoin(body_position())
		state = State.TRAVEL if walker.is_active() else State.IDLE
	return false


func _tick_travel(delta: float) -> void:
	var pos := body_position()

	# Stop short of a barricade rather than steering through it.
	var cap := INF
	target_blocker = field.blocker_ahead(walker.edge, walker.dist, block_lookahead, channel)
	if target_blocker != null:
		var stop_at := target_blocker.stop_distance_on(walker.edge)
		cap = stop_at
		if walker.dist >= stop_at - 0.15:
			desired_velocity = Vector3.ZERO
			state = State.BLOCKED
			_attack_timer = 0.0
			blocked.emit(target_blocker)
			return

	var vel := walker.desired_velocity(pos, cap)
	vel += field.separation(self, separation_radius) * separation_strength
	_move(vel, delta)

	walker.rejoin(body_position())
	if walker.advance(body_position(), delta):
		_on_route_end()


func _tick_blocked(delta: float) -> void:
	desired_velocity = Vector3.ZERO
	# `is_active` rather than `is_destroyed`: a barricade that was picked up and set down
	# again is spinning up and holds nothing, so the crowd on it must walk on rather than
	# stand there hitting a wall that is no longer in their way.
	# `stops_channel` is re-tested every frame, not only when the barricade was picked: this
	# project changes an agent's channel MID-WALK — shatter the furniture and the spirit that
	# steps out is no longer something a masonry wall can hold — and a body left BLOCKED on a
	# wall it can now walk through would stand there hitting it forever.
	if target_blocker == null or not is_instance_valid(target_blocker) \
			or not target_blocker.is_active() \
			or not target_blocker.stops_channel(channel) \
			or not target_blocker.covers_edge(walker.edge):
		target_blocker = null
		state = State.TRAVEL
		return
	# Still crowd sideways against the barricade, so a queue spreads along it rather than
	# stacking into one column.
	_move(field.separation(self, separation_radius) * separation_strength, delta)
	_swing(delta, target_blocker)


func _tick_attacking(delta: float) -> void:
	if target_objective == null or not is_instance_valid(target_objective) \
			or target_objective.is_destroyed():
		_retarget()
		return
	var pos := body_position()
	if not target_objective.in_attack_range(pos):
		var to := target_objective.global_position - pos
		to.y = 0.0
		_move(to.normalized() * speed
			+ field.separation(self, separation_radius) * separation_strength, delta)
		return
	desired_velocity = Vector3.ZERO
	_move(field.separation(self, separation_radius) * separation_strength, delta)
	_swing(delta, target_objective)


## One damage application per [member attack_interval]. Timer, not a tween, so pausing the
## tree or scaling delta scales the attack rate with it.
func _swing(delta: float, target: Node) -> void:
	_attack_timer -= delta
	if _attack_timer > 0.0:
		return
	_attack_timer = attack_interval
	var dealt: float = target.hit(attack_damage, self, element_id)
	if dealt > 0.0:
		attacked.emit(target, dealt)


func _on_route_end() -> void:
	target_objective = field.objective_at_node(walker.arrived_at)
	if target_objective == null:
		# The lane ended somewhere with nothing to attack. Try any other route before
		# giving up — an authored dead end should have been caught by validate().
		_retarget()
		return
	state = State.ATTACKING
	_attack_timer = 0.0
	arrived.emit(target_objective)
	field.report_arrival(self, target_objective)


## Objective gone: walk on to whatever is still standing. Losing a Sub-Anchor should push
## the wave onward to the Main Rig, not leave a crowd milling around a wreck.
func _retarget() -> void:
	target_objective = null
	if field.live_objective_count() > 0 and walker.start_nearest(body_position()):
		state = State.TRAVEL
		return
	desired_velocity = Vector3.ZERO
	state = State.IDLE
	route_lost.emit()


## The height the body should be standing at. The lane's, when it is on one.
func _surface_height() -> float:
	if follow_lane_height and walker != null and walker.is_active():
		return walker.lane_height()
	return ground_height


func _move(vel: Vector3, delta: float) -> void:
	desired_velocity = vel
	if not drive_body or not is_instance_valid(body):
		return
	body.global_position += vel * delta
	if lock_to_ground:
		body.global_position.y = _surface_height()
	if face_travel and vel.length_squared() > 0.04:
		var want := atan2(vel.x, vel.z)
		body.rotation.y = rotate_toward(body.rotation.y, want, turn_rate * delta)
