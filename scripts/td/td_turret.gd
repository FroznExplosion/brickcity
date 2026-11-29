## td_turret.gd — a tower. Stands on a lane, blocks it, shoots what walks up to it.
##
## Part of the portable tower-defense module (res://scripts/td/README.md).
##
## Extends [TDBlocker] rather than sitting beside it, because in a lane-based defense a
## tower placed on the route IS a wall — that is what "place towers to block the path"
## means, and splitting the two would mean every tower needed a barricade bolted to it to
## behave the way players expect. Set [member blocks] false for a tower that only shoots
## and lets traffic past (a mortar behind the line).
##
## Damage delivery is a seam, not a hard call: see [member damage_sink]. The module cannot
## know how the host project applies damage — this one has a layered HealthPool and an
## element system, the next may have a single float.
class_name TDTurret
extends TDBlocker

signal fired(target: Node3D, amount: float)
signal target_acquired(target: Node3D)
signal target_lost

@export var fire_range: float = 8.0
## How far above or below itself this can shoot, in metres. -1 removes the limit.
##
## Range on its own is a SPHERE, so a tower in the street engages a wave crossing the bridge
## over it — through the bridge, at a target it cannot see and cannot be threatened by. A tower
## defends the route it was placed to cover, and on a level with stacked routes that is a
## question about height as much as distance.
##
## Generous by default rather than tight: a ramp, a kerb and a hovering spirit are all normal
## variation within one route, and a band that clipped those would read as the tower refusing
## to shoot things standing in front of it.
@export var fire_height: float = 3.0
@export var fire_damage: float = 22.0
@export var fire_interval: float = 0.45
## WHAT this can shoot, as [member LaneAgent.channel] ids. Empty shoots anything.
##
## A tower whose damage type is useless against half the wave must not point at that half. This
## project's rivet gun is kinetic: it shatters the furniture a ghost is wearing and can do
## nothing at all to the spirit inside it, so a rivet tower that kept tracking free spirits would
## stand there firing blanks while the wardrobe it could have broken walked past.
##
## Separate from [member TDBlocker.stops] on purpose — what a tower can HURT and what it can HOLD
## are different questions, and a tower that shoots what it cannot stop (or stops what it cannot
## shoot) is a real and useful thing to build.
@export var targets: Array[StringName] = []
## False = traffic walks past it. True = it is also a wall, and agents stop to break it.
@export var blocks: bool = true
## Degrees per second the head swings. Purely cosmetic; firing does not wait for it.
@export var turn_speed: float = 540.0
## Element id handed to [member damage_sink], for projects that have elements.
@export var element_id: StringName = &""
## Tick through [method TDField.delta_for] rather than on raw frame delta.
##
## On by default because a stasis bubble that froze the wave but not the towers would be a
## stretch of free tower DPS, and players would spend it while winning instead of while
## losing — the exact opposite of what a panic button is for. Turn it off only if the host's
## own [member TDField.time_source] cannot cope with being handed a tower instead of an enemy.
@export var use_time_source: bool = true

## `func(body: Node3D, amount: float, element_id: StringName) -> float` returning damage
## actually dealt. Set this to route shots through the host project's combat system.
##
## Unset, the turret duck-types: it calls `hit(amount)` or `take_damage(amount)` on the body
## if either exists, and otherwise only emits [signal fired] — so a project with no combat
## code at all still gets a working turret it can wire up from the signal.
var damage_sink: Callable

## Head node that swings toward the target. Optional; purely visual.
var head: Node3D

var _cooldown: float = 0.0
var _target: LaneAgent


func _ready() -> void:
	# BEFORE super: the base registers with the field, and registration computes lane
	# coverage from `radius`. Zeroing it afterwards would leave a non-blocking tower walling
	# the lane until something happened to recompute.
	if not blocks:
		radius = 0.0
	super._ready()


func current_target() -> LaneAgent:
	return _target


func _process(delta: float) -> void:
	# The base's spin-up timer, on REAL time. Runs before the early-outs below so a turret set
	# down inside a stasis bubble still finishes bolting itself in while everything is frozen.
	super._process(delta)
	if field == null or is_destroyed() or is_deploying():
		return
	if use_time_source:
		delta = field.delta_for(self, delta)
	# Fully inert rather than merely slow: a frozen turret must not turn its head, retarget or
	# emit acquisition signals either, or a HUD reads a stopped level as a busy one.
	if delta <= 0.0:
		return
	_cooldown -= delta
	_acquire()
	if _target == null:
		return
	_aim(delta)
	if _cooldown <= 0.0:
		_cooldown = fire_interval
		_shoot(_target)


## Nearest first. Deliberately re-checked every frame rather than held: a target that walked
## out of range, got vacuumed away or burst must not keep the turret pointed at a corpse.
func _acquire() -> void:
	var found := field.nearest_agent(global_position, fire_range, fire_height, targets)
	if found == _target:
		if _target != null and not is_instance_valid(_target.body):
			_target = null
			target_lost.emit()
		return
	_target = found
	if _target != null:
		target_acquired.emit(_target.body)
	else:
		target_lost.emit()


func _aim(delta: float) -> void:
	if head == null or _target == null or not is_instance_valid(_target.body):
		return
	var to := _target.body.global_position - global_position
	to.y = 0.0
	if to.length_squared() < 1e-4:
		return
	head.rotation.y = rotate_toward(head.rotation.y, atan2(to.x, to.z),
		deg_to_rad(turn_speed) * delta)


func _shoot(a: LaneAgent) -> void:
	if a == null or not is_instance_valid(a.body):
		return
	var dealt := 0.0
	if damage_sink.is_valid():
		dealt = float(damage_sink.call(a.body, fire_damage, element_id))
	elif a.body.has_method("hit"):
		dealt = float(a.body.hit(fire_damage, self, element_id))
	elif a.body.has_method("take_damage"):
		dealt = float(a.body.take_damage(fire_damage))
	else:
		dealt = fire_damage      # nothing to apply it to; report the intent
	fired.emit(a.body, dealt)
