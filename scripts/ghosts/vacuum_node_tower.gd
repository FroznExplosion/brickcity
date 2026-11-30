## vacuum_node_tower.gd — a Vacuum Beam Node: the tower that reels ghosts in.
##
## GDD2 §1's Trapper defense ("Vacuum Beam Nodes (target exposed ghosts)"). The anti-ghost
## half of the turret roster, and the answer to why an ordinary [TDTurret] does nothing to
## a special: a turret SHOOTS, and a special cannot be shot to death. `allowed_drain()`
## clamps every energy source at `subdue_floor`, so a tower pouring damage into one bottoms
## it out and then stands there while it walks past. Draining a special was never the win
## condition — moving it was.
##
## ─── It is the player's beam, not a copy of it ────────────────────────────────────
##
## This mounts an actual [VacuumBeam]. Not a reimplementation: the same acquisition, the
## same drain through [DamageSystem], the same `set_hold` claim, the same struggle to fight
## against. A tower and a player pulling on one ghost compose for free, because
## [BaseGhost] tracks holders as a SET rather than a flag — which is exactly what its
## comment about "two Vacuum Node towers" was written for.
##
## The one difference is where the catch ends up, and it is one export:
## [member VacuumBeam.hold_anchor]. The player hauls a ghost to a point in FRONT of their
## aim, so sweeping the view steers it. A tower has no view to steer with — it hauls into
## ITSELF. Sweeping its head changes what it has hold of, never where that thing goes.
##
## ─── Why 360° ────────────────────────────────────────────────────────────────────
##
## The cones are opened all the way (`beam_cone_degrees`, 180 by default) so the node is an
## emplacement rather than a rifle: anything exposed inside `fire_range` is fair game, and
## the head swinging around is cosmetic. A narrow cone on a fixed tower means ghosts stroll
## past its flank, which reads as the tower being broken.
##
## ─── What it will and will not eat ───────────────────────────────────────────────
##
## Same rules as everything else on the vacuum side, because they are the beam's rules and
## the trap's, not this tower's:
##   · FREE SPIRITS ONLY. A ghost inside furniture is an object — kinetic towers handle
##     those. Beam lock-on already refuses them.
##   · Contained only once WORN DOWN ([member capture_threshold], and a friendlier one for
##     commons). A healthy special gets hauled to the mouth and held there, fighting, until
##     the drain wins. That hold IS the tower's contribution to a defense: a special pinned
##     on a node is a special that is not walking at the Ecto-Rig.
class_name VacuumNodeTower
extends TDTurret

## Reeled in and contained. Fires before the ghost frees itself.
signal captured(ghost: BaseGhost)
## Got a grip on something new.
signal seized(ghost: BaseGhost)

@export_group("Vacuum")
## Energy element for the drain. MUST be tuned to the ectoplasm layer, or the node hammers
## prop shells instead of the spirits it exists for.
@export var vacuum_element: Element
## Ectoplasm drained per second. Separate from `fire_damage` because a node does not fire —
## `fire_interval` and `fire_damage` are inherited and unused here.
@export var drain_per_second: float = 60.0
## Acquisition half-angle. 180 = a full sphere, which is what a fixed emplacement wants.
@export_range(0.0, 180.0, 5.0) var beam_cone_degrees: float = 180.0
## Spirits held at once. A node is support, not a player — one or two, not a whole sweep.
@export var max_targets: int = 2
@export var max_specials: int = 1
## Where the mouth sits above the base. Ghosts are hauled to this point.
@export var mouth_height: float = 1.4
## How hard the node holds against a ghost's lunge. See [member VacuumBeam.base_counter] —
## without this a fixed emplacement scores zero counter forever and a healthy special
## simply out-pulls it and walks away, which is a node that visibly does nothing.
@export_range(0.0, 1.0, 0.05) var hold_firmness: float = 0.55

@export_group("Containment")
## False = the node only ever pulls and drains, and something else does the containing.
@export var contains: bool = true
## How close to the mouth a ghost must be before the node can take it.
@export var capture_radius: float = 0.9
## Ghost health a SPECIAL must be under to be contained (GDD §2: below 25%).
@export_range(0.0, 1.0, 0.01) var capture_threshold: float = 0.25
## Ghost health a COMMON must be under. Friendlier, same as [AnchorTrap].
@export_range(0.0, 1.0, 0.01) var common_capture_threshold: float = 0.6
## Ghosts it can take before it stops containing (it keeps pulling and draining). 0 = no
## limit. A node is a fixed emplacement, so unlike a thrown trap it does not implode.
@export var capacity: int = 0

## The beam this node holds. Built in `_ready`; wire signals off it for feedback.
var beam: VacuumBeam
## Where ghosts are hauled to. The beam's `hold_anchor`.
var mouth: Node3D

var _taken: int = 0


func _init() -> void:
	# A vacuum node is fire support, not a barricade. Bodies should walk past it — it is
	# there for the things that come OUT of them, and a node that also walled the lane
	# would be doing the kinetic tower's job for it.
	blocks = false


func _ready() -> void:
	super._ready()
	if is_preview():
		return          # a preview is a picture, not a machine
	_build_mouth()
	_build_beam()


func capture_count() -> int:
	return _taken


func held_ghost() -> BaseGhost:
	return beam.get_target() if beam != null else null


func threshold_for(g: BaseGhost) -> float:
	return capture_threshold if g.is_special() else common_capture_threshold


func _build_mouth() -> void:
	mouth = Node3D.new()
	mouth.name = "Mouth"
	add_child(mouth)
	mouth.position = Vector3(0.0, mouth_height, 0.0)


func _build_beam() -> void:
	beam = VacuumBeam.new()
	beam.name = "VacuumBeam"
	# Aim FROM the mouth: the stream should leave the machine, and with a 180° cone the
	# direction only matters to the visuals anyway.
	beam.aim_source = mouth
	beam.muzzle = mouth
	# The whole difference between this and the player's beam.
	beam.hold_anchor = mouth
	beam.hold_height = 0.0
	beam.element = vacuum_element
	beam.damage_per_second = drain_per_second
	beam.max_range = fire_range
	# Wide open, and both cones equal so everything it can see is in the INNER zone. Leaving
	# a narrow inner cone would mean a node that grabs a ghost and then drains it at the
	# outer-zone penalty forever, having no way to "aim better".
	beam.inner_cone_degrees = beam_cone_degrees
	beam.outer_cone_degrees = beam_cone_degrees
	beam.ghost_retain_degrees = 180.0
	beam.base_counter = hold_firmness
	beam.max_targets = max_targets
	beam.max_specials = max_specials
	# A tower must not take an object grip: that costs the whole stream (see
	# `VacuumBeam._acquire_all`), and boring through furniture is the kinetic side's job.
	beam.max_objects = 0
	add_child(beam)
	beam.set_ghost_source(_candidates)
	beam.tether_changed.connect(_on_tether_changed)
	beam.set_active(true)


## Everything exposed within reach, read off the field's live agent registry.
##
## The registry rather than the `enemy` group: a defense wants the things actually walking
## its lanes, and it is the same list the turret's own targeting uses.
func _candidates() -> Array:
	var out: Array = []
	if field == null:
		return out
	for a in field.agents_near(global_position, fire_range):
		if not is_instance_valid(a) or not is_instance_valid(a.body):
			continue
		var g := a.body as BaseGhost
		if g != null:
			out.append(g)
	return out


func _on_tether_changed(g: BaseGhost) -> void:
	if g != null and is_instance_valid(g):
		seized.emit(g)


## Replaces [TDTurret]'s shoot loop entirely. A node does not fire; the beam it owns runs
## its own drain, hold and struggle every frame, and all this has to do is point the head at
## whatever the beam actually grabbed and take anything that makes it to the mouth.
func _process(delta: float) -> void:
	if is_destroyed():
		if beam != null:
			beam.set_active(false)
		return
	if beam == null:
		return
	beam.set_active(true)
	_aim_at_catch(delta)
	if contains:
		_try_contain()


func _aim_at_catch(delta: float) -> void:
	if head == null:
		return
	var g := beam.get_target()
	if g == null or not is_instance_valid(g):
		return
	var to := g.global_position - global_position
	to.y = 0.0
	if to.length_squared() < 1e-4:
		return
	head.rotation.y = rotate_toward(head.rotation.y, atan2(to.x, to.z),
		deg_to_rad(turn_speed) * delta)


## Anything reeled all the way in and worn down enough goes in the box.
##
## No rejection impulse, unlike [AnchorTrap]: a trap is a thing you throw under a ghost and
## a healthy one has to be thrown clear of it, but a node is actively holding this ghost by
## the beam. Shoving it away would mean the tower fighting its own grip. Too healthy simply
## means "not yet" — it stays pinned at the mouth, draining, which is the tower doing its
## job.
func _try_contain() -> void:
	if capacity > 0 and _taken >= capacity:
		return
	var mouth_at := mouth.global_position
	for g in beam.get_targets():
		if not is_instance_valid(g) or g.phase == BaseGhost.Phase.GONE:
			continue
		if g.global_position.distance_to(mouth_at) > capture_radius:
			continue
		if not g.is_subdued() and g.ghost_fraction() > threshold_for(g):
			continue
		_taken += 1
		captured.emit(g)
		g.capture_into(mouth_at)
		if capacity > 0 and _taken >= capacity:
			return
