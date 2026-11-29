## ghost_slime_patch.gd — a patch of acidic ectoplasm on the floor. The Mire's trail.
##
## GDD §4: an exposed Mire "leaves sticky, acidic slime trails across floors and walls that slow
## and damage players". The important word is LEAVES — the possessed Mire is a field that follows
## it around, and the spirit is a hazard that stays where it has been. Killing the ghost does not
## clean the floor, which is what turns a Mire from a slow enemy into a reason to care about
## where the fight happens.
##
## Owns itself. It is dropped by a [SpecialBehavior] and then outlives it — the ghost that laid
## it can be burst, captured or freed a frame later, so the patch cannot hold a reference back to
## it or ask it anything.
##
## Not a physics area. Same reasoning as [GhostProjectile]: this is a distance test against a
## short list of named victims, run a few times a second, and an Area3D would be a collision
## shape, a layer mask and a signal wiring to express one `if`.
class_name GhostSlimePatch
extends Node3D

@export var radius: float = 2.2
@export var lifetime: float = 7.0
## Fraction of normal speed something standing in it keeps.
@export_range(0.05, 1.0, 0.05) var slow_factor: float = 0.5
@export var damage_per_second: float = 5.0
@export var element_id: StringName = &"energy"

## `func() -> Array` of what may be affected. A Callable rather than a stored list because the
## patch outlives whatever dropped it and the world moves on: towers get scrapped, ghosts burst.
var victims: Callable
## `func(target, amount, element) -> float`.
var damage_sink: Callable
## `func(target, factor, seconds) -> void`.
var slow_sink: Callable

var _age: float = 0.0
var _visual: MeshInstance3D
var _material: StandardMaterial3D


## Drop one. `at` is a point on the floor; the patch flattens itself onto it.
static func drop(parent: Node, at: Vector3, r: float = 2.2) -> GhostSlimePatch:
	if parent == null:
		return null
	var p := GhostSlimePatch.new()
	p.name = "GhostSlimePatch"
	p.radius = r
	parent.add_child(p)
	p.global_position = Vector3(at.x, 0.02, at.z)
	return p


func _ready() -> void:
	_visual = MeshInstance3D.new()
	var m := CylinderMesh.new()
	m.top_radius = 1.0
	m.bottom_radius = 1.0
	m.height = 0.04
	_visual.mesh = m
	_material = StandardMaterial3D.new()
	_material.albedo_color = Color(0.45, 0.95, 0.5, 0.45)
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_material.emission_enabled = true
	_material.emission = Color(0.4, 1.0, 0.5)
	_material.emission_energy_multiplier = 1.4
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	# Additive would make a trail of overlapping patches read as one bright smear; a floor hazard
	# has to show its EDGE, because the edge is the thing the player is judging.
	_visual.material_override = _material
	add_child(_visual)
	# Blooms out rather than appearing at full size, so a trail being laid is legible as motion.
	_visual.scale = Vector3(radius * 0.3, 1.0, radius * 0.3)
	var tw := create_tween()
	tw.tween_property(_visual, "scale", Vector3(radius, 1.0, radius), 0.35)


func _process(delta: float) -> void:
	step(delta)


## One step. Public so a headless test can drive it, like every other tick in this system.
func step(delta: float) -> void:
	_age += delta
	if _age >= lifetime:
		_fade()
		return
	# Fade over the last second, so it stops being a hazard visibly rather than all at once.
	var left: float = lifetime - _age
	if left < 1.0 and _material != null:
		_material.albedo_color.a = 0.45 * left

	if not victims.is_valid():
		return
	for v in victims.call():
		if not (v is Node3D) or not is_instance_valid(v):
			continue
		var at: Vector3 = (v as Node3D).global_position
		if Vector2(at.x - global_position.x, at.z - global_position.z).length() > radius:
			continue
		if slow_sink.is_valid():
			# Short life, re-applied every tick they stand in it: a slow that outlasts the patch
			# would leave the player crawling across a clean floor wondering why.
			slow_sink.call(v, slow_factor, 0.35)
		if damage_sink.is_valid():
			damage_sink.call(v, damage_per_second * delta, element_id)


func time_left() -> float:
	return maxf(lifetime - _age, 0.0)


func _fade() -> void:
	set_process(false)
	queue_free()
