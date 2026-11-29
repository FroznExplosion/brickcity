## td_flow_agent.gd — walks a body downhill across open ground, then hands it to a lane.
##
## Part of the portable tower-defense module (res://scripts/td/README.md).
##
## The counterpart to [LaneAgent], and a COMPONENT for the same reason: a spawner adds one of
## these beside a body it did not write, wires a flow field, and the body walks. It never
## touches the body's health, its animation or its combat.
##
## ─── Why an approach with no route is a different node from one with a route ─────────────
##
## Half of this game's map has no authored lanes at all — a wave crosses open ground toward
## the defense, spreading out, going round whatever the level has standing in it. That is a
## flow field's job, and it is the opposite of [LaneAgent]'s contract: no edge, no distance
## along it, no barricade to stop at, no junction to roll for.
##
## Folding both into one node would mean every field on [LaneAgent] carrying "unless it is in
## open mode", and the follow rule this module is built on — progress is a PROJECTION onto the
## curve — has no meaning without a curve. Two nodes, one handover.
##
## ─── The handover ────────────────────────────────────────────────────────────────────────
##
## When the body reaches a [TDFunnel], this stands down and [method LaneAgent.launch_nearest]
## takes over on the generated lane. From there the body is an ordinary lane walker: it stops
## at barricades, attacks them, splits at junctions and is counted by [TDThreat] like anything
## that came out of an authored doorway.
class_name TDFlowAgent
extends Node3D

## Crossed into a build zone; [member lane_agent] has it from here.
signal handed_over(funnel: TDFunnel)
## Nowhere downhill to go — walled in, or standing off the grid.
signal stalled

@export var speed: float = 2.6
@export var turn_rate: float = 7.0
@export var face_travel: bool = true
@export var lock_to_ground: bool = true
@export var ground_height: float = 0.0
## False = advisory only: read [member desired_velocity] and move the body yourself, which is
## what a [CharacterBody3D] with its own `move_and_slide` wants. Same seam as [LaneAgent].
@export var drive_body: bool = true

## Steer toward the downhill direction rather than snapping onto it. A flow field's answer
## changes by a whole grid step when a body crosses a cell boundary, and taken raw that is a
## visible flick of the shoulders on a straight walk.
@export var steer_rate: float = 4.0

var flow: TDFlowField
var field: TDField
## Attached but not launched. This node launches it at the handover.
var lane_agent: LaneAgent
## Build zones that end this component's job. Checked in order.
var funnels: Array[TDFunnel] = []
## What actually moves. Defaults to the parent.
var body: Node3D
## Optional `func() -> bool` — true while something else owns the body (a beam, a ragdoll).
var suspend_when: Callable
## Optional `func(agent: TDFlowAgent) -> Vector3` crowd push-apart. Left unset because the
## module's own [method TDField.separation] answers for lane agents only, and the open half of
## a map is usually a C++ horde that separates itself.
var separation_source: Callable

var desired_velocity: Vector3 = Vector3.ZERO
var active: bool = true

var _heading: Vector3 = Vector3.ZERO


func _ready() -> void:
	if body == null:
		var p := get_parent()
		body = p as Node3D if p is Node3D else self
	if field == null:
		field = _find_field()


func _find_field() -> TDField:
	var n := get_parent()
	while n != null:
		if n is TDField:
			return n
		n = n.get_parent()
	return null


func body_position() -> Vector3:
	return body.global_position if is_instance_valid(body) else global_position


func _process(delta: float) -> void:
	if not active or flow == null or not is_instance_valid(body):
		return
	# Same time path as every other ticking thing in the module, so a stasis bubble stops an
	# open-ground wave advancing and not merely wobbling.
	if field != null:
		delta = field.delta_for(body, delta)
	if suspend_when.is_valid() and bool(suspend_when.call()):
		desired_velocity = Vector3.ZERO
		return

	var here := body_position()
	for f in funnels:
		if is_instance_valid(f) and f.contains_point(here):
			_hand_over(f)
			return

	var want := flow.direction_at(here)
	if want == Vector3.ZERO:
		desired_velocity = Vector3.ZERO
		stalled.emit()
		return
	if _heading == Vector3.ZERO:
		_heading = want
	else:
		_heading = _heading.lerp(want, clampf(steer_rate * delta, 0.0, 1.0)).normalized()

	var vel := _heading * speed
	if separation_source.is_valid():
		var push: Vector3 = separation_source.call(self)
		vel += push
	_move(vel, delta)


func _move(vel: Vector3, delta: float) -> void:
	desired_velocity = vel
	if not drive_body:
		return
	body.global_position += vel * delta
	if lock_to_ground:
		body.global_position.y = ground_height
	if face_travel and vel.length_squared() > 0.04:
		var want := atan2(vel.x, vel.z)
		body.rotation.y = rotate_toward(body.rotation.y, want, turn_rate * delta)


## Stand down and put the body on a lane.
##
## The lane agent is LAUNCHED here rather than at spawn, and that ordering is the point: the
## generated lanes inside a funnel do not exist until the player has built something, and a
## body launched onto them at the far side of the map would bind to whatever the routes looked
## like when it set off.
func _hand_over(f: TDFunnel) -> void:
	active = false
	desired_velocity = Vector3.ZERO
	if lane_agent != null and is_instance_valid(lane_agent) and field != null:
		lane_agent.launch_nearest(field)
	handed_over.emit(f)
