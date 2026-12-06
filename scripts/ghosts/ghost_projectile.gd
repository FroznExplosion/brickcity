## ghost_projectile.gd — one thing a ghost threw at you.
##
## Two shots wear this same script, because they are the same act in the two phases the whole
## ghost system is built around ([BaseGhost]'s POSSESSED / EXPOSED split):
##   POSSESSED  a piece of the thrower's own clutter, flung on an arc. Physical, so it is
##              kinetic and it falls.
##   EXPOSED    a ball of ecto-plasma out of the spirit's middle. Flat, fast, energy.
## Nothing else differs, so nothing else is duplicated: [method launch] takes a visual, a
## gravity and an element, and the flight code never asks which one it is carrying.
##
## Deliberately NOT a physics body. Debris, shatter chunks and capture animations in this
## system are all tweened or hand-integrated for the same reason — a room full of possessed
## clutter can be throwing dozens of these, and none of them need to collide with each other,
## roll, or come to rest. This integrates one position and tests one distance.
##
## Hit detection is proximity to the NAMED victims it was launched at, not a world sweep. That
## is what makes it dodgeable in the way the GDD wants: the throw is aimed where the target was
## (plus lead), and if the target is not near that point when the object arrives, it sails past
## and nothing has to be simulated for that to happen.
class_name GhostProjectile
extends Node3D

## Landed on `target`. `dealt` is what the sink reported actually applying.
signal struck(target: Node3D, dealt: float)
## Ran out of life without hitting anything.
signal missed

@export var damage: float = 12.0
@export var element_id: StringName = &""
## Metres/second down. 9.0 gives a readable lob for a thrown object; 0 is the plasma ball,
## which should look like it was fired rather than tossed.
@export var gravity: float = 9.0
## How close to a victim's aim point counts as a hit. Generous, because the projectile is a
## point and the thing it is trying to hit is a person-sized volume.
@export var hit_radius: float = 0.85
@export var lifetime: float = 4.0
## Radians/second the visual tumbles. A thrown crate that does not rotate reads as a bullet.
@export var spin: float = 6.0

## Who this may hit. Anything not in here is scenery as far as the projectile is concerned —
## including the ghost that threw it and every other ghost in the room, so a swarm never
## friendly-fires itself into a pile.
var victims: Array[Node3D] = []
## `func(target: Node3D, amount: float, element_id: StringName) -> float` returning damage
## actually dealt. Unset, this duck-types `hit()` / `take_damage()` exactly like [TDTurret] —
## the module cannot know how the host applies damage, and neither can a flying soda can.
var damage_sink: Callable
## Where to aim on a victim that cannot say for itself. A body's origin is at its feet, so a
## projectile testing against the origin has to hit the floor in front of someone to count.
var victim_offset: Vector3 = Vector3(0.0, 0.9, 0.0)

var _velocity: Vector3 = Vector3.ZERO
var _age: float = 0.0
var _visual: Node3D
var _done: bool = false


## Build and launch one. `visual` is the node it wears (a copy of the thrower's clutter);
## null builds the ecto-plasma ball instead.
##
## Parented to `parent` rather than to the ghost on purpose: the thrower can be shattered,
## drained, captured or freed a frame later, and a shot already in the air belongs to the
## world, not to whatever fired it.
static func launch(parent: Node, from: Vector3, velocity: Vector3,
		visual: Node3D = null) -> GhostProjectile:
	if parent == null:
		return null
	var p := GhostProjectile.new()
	p.name = "GhostProjectile"
	p._velocity = velocity
	p._visual = visual if visual != null else _make_plasma()
	parent.add_child(p)
	p.global_position = from
	p.add_child(p._visual)
	return p


## Aim solution for a target at `to` moving at `target_velocity`, thrown at `speed`.
##
## First-order lead plus the gravity correction, because a lobbed object aimed straight at
## someone lands in front of them — which is the single thing that makes a thrower feel broken
## rather than dodgeable. Not an iterative solve: one pass is plenty at these ranges, and a
## perfect solution would remove the dodge the design is asking for.
static func aim_at(from: Vector3, to: Vector3, speed: float, gravity_up: float = 9.0,
		target_velocity: Vector3 = Vector3.ZERO) -> Vector3:
	var flat_speed: float = maxf(speed, 0.01)
	var travel: float = from.distance_to(to) / flat_speed
	var lead := to + target_velocity * travel
	var dir := lead - from
	# Half g t² put back on the vertical, so the arc peaks and comes down ON the target.
	dir.y += 0.5 * gravity_up * travel * travel
	if dir.length_squared() < 1e-6:
		return Vector3.FORWARD * flat_speed
	return dir.normalized() * flat_speed


static func _make_plasma() -> Node3D:
	var mi := MeshInstance3D.new()
	var m := SphereMesh.new()
	m.radius = 0.18
	m.height = 0.36
	mi.mesh = m
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.6, 1.0, 0.85, 0.75)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.emission_enabled = true
	mat.emission = Color(0.45, 1.0, 0.7)
	mat.emission_energy_multiplier = 3.0
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	# Additive, same rule as the trap field: an alpha blob paints over whatever is behind it,
	# and a stream of them crossing a room would hide the room.
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mi.material_override = mat
	return mi


func _process(delta: float) -> void:
	if _done:
		return
	# The world's clock (EntityTime.world_scale): a slow-motion emergency build
	# or fast forward slows or speeds what is in the air too.
	step(delta * EntityTime.world_scale)


## One integration step. Public so a headless test can drive flight without waiting on frames.
func step(delta: float) -> void:
	if _done:
		return
	_age += delta
	_velocity.y -= gravity * delta
	global_position += _velocity * delta
	if _visual != null and is_instance_valid(_visual):
		_visual.rotation += Vector3(spin, spin * 0.6, spin * 0.3) * delta

	var target := _overlapped()
	if target != null:
		_impact(target)
		return
	if _age >= lifetime:
		_done = true
		missed.emit()
		queue_free()


## First victim within [member hit_radius]. Nearest is not worth computing: at these speeds
## two victims are never both in a 0.85 m sphere in a way a player could tell apart.
func _overlapped() -> Node3D:
	for v in victims:
		if not is_instance_valid(v):
			continue
		if global_position.distance_to(point_of(v)) <= hit_radius:
			return v
	return null


## Where on a victim to aim and test. `aim_center()` when it has one — that is the ghost
## system's single source of truth for "where is this thing", and it already accounts for a
## hovering prop and for the shrink to spirit size.
func point_of(v: Node3D) -> Vector3:
	if v.has_method("aim_center"):
		return v.aim_center()
	return v.global_position + victim_offset


func _impact(target: Node3D) -> void:
	_done = true
	var dealt := 0.0
	if damage_sink.is_valid():
		dealt = float(damage_sink.call(target, damage, element_id))
	elif target.has_method("hit"):
		dealt = float(target.hit(damage, self, element_id))
	elif target.has_method("take_damage"):
		dealt = float(target.take_damage(damage))
	else:
		dealt = damage          # nothing to apply it to; report the intent, like TDTurret
	struck.emit(target, dealt)
	_splash()


## Flash out rather than vanishing. One tween on the visual it already has — a hit the player
## cannot see landing is indistinguishable from taking damage for no reason.
func _splash() -> void:
	if _visual == null or not is_instance_valid(_visual):
		queue_free()
		return
	set_process(false)
	# Scale, not `transparency`: the visual may be an instanced prop scene whose root is a
	# plain Node3D, and tweening a property that node does not have is a runtime error rather
	# than a missing effect.
	var tw := create_tween()
	tw.tween_property(_visual, "scale", _visual.scale * 2.2, 0.09)
	tw.tween_property(_visual, "scale", Vector3.ZERO, 0.09)
	tw.tween_callback(queue_free)
