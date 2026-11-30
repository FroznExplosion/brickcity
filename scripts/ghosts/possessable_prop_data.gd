## possessable_prop_data.gd
## One possessable object: the mesh a ghost hides inside, plus how that object behaves
## while it is possessed.
##
## This is the `PossessablePropData` from the ghost GDD §7. The point of it being a
## Resource rather than a scene per enemy: ONE generic [BaseGhost] scene reads these at
## spawn, so adding a new enemy is adding a .tres, not authoring a prefab. It is also
## what makes the "Oops! All Lawn Mowers" mutator a one-line filter instead of a feature.
##
## Nothing here animates the prop by hand. Motion is procedural — float, wobble, squash,
## spin — so ANY imported mesh becomes an animated enemy with no animation tracks
## (GDD §7 "Procedural Transforms").
class_name PossessablePropData
extends Resource

## Heavier props take more kinetic damage to crack, hover lower, and wobble slower.
## Weight is the single knob a designer sets; the feel defaults fall out of it.
enum Weight { LIGHT, MEDIUM, HEAVY }

@export var prop_id: StringName = &""
@export var display_name: String = ""

@export_group("Mesh")
## Either is fine. `mesh` covers primitives and simple props; `mesh_scene` covers
## imported props that need their own node structure. `mesh_scene` wins if both are set.
@export var mesh: Mesh
@export var mesh_scene: PackedScene
## Uniform scale applied to whichever of the two is used.
@export var mesh_scale: float = 1.0

@export_group("Class")
@export var weight: Weight = Weight.MEDIUM
## Which ghost archetypes may possess this. Empty = any.
## (GDD roster: the Swarm wants small clutter, the Batter-ram wants fridges and vending
## machines, the Roller wants tires and drums.)
@export var allowed_ghost_types: Array[StringName] = []
## Which districts this prop is native to — supermarket, arcade, graveyard, suburb.
## Empty = spawns anywhere. The "Multiverse Leak" mutator ignores these entirely.
@export var level_tags: PackedStringArray = []

@export_group("Durability")
## Kinetic hit points of the OBJECT shell — not the ghost inside it. 0 = derive from
## weight. Breaking this is what exposes the ghost; the ghost's own health is separate.
@export var object_hp: float = 0.0

@export_group("Feel (0 = derive from weight)")
@export var hover_height: float = 0.0
@export var bob_amount: float = 0.0
@export var bob_speed: float = 0.0
@export var wobble_degrees: float = 0.0
@export var spin_speed: float = 0.0
## How far the prop squashes on the beat of its bob. Sells "something alive is in there".
@export var squash_amount: float = 0.0

@export_group("Shatter")
## Pieces flung out when the shell breaks. 0 = derive from weight.
@export var debris_count: int = 0
@export var debris_scene: PackedScene

@export_group("Economy")
## Scrap paid out when this prop is smashed (GDD2 §1). 0 = derive from weight, so a
## designer only sets this for a prop that should pay against its size — a cardboard
## display that is secretly full of copper.
@export var scrap_value: float = 0.0


# --- Derived defaults -------------------------------------------------------------
# A designer should be able to set mesh + weight and get something that already reads
# correctly. Every getter below falls back to a weight-appropriate value, so the
# per-prop overrides above are for tuning, not for filling in blanks.

func get_object_hp() -> float:
	if object_hp > 0.0:
		return object_hp
	match weight:
		Weight.LIGHT: return 40.0
		Weight.HEAVY: return 260.0
		_: return 110.0


func get_hover_height() -> float:
	if hover_height > 0.0:
		return hover_height
	# Heavy things barely leave the floor — a possessed fridge should read as dragged,
	# not levitating. Light clutter genuinely floats.
	match weight:
		Weight.LIGHT: return 1.1
		Weight.HEAVY: return 0.12
		_: return 0.5


func get_bob_amount() -> float:
	if bob_amount > 0.0:
		return bob_amount
	match weight:
		Weight.LIGHT: return 0.18
		Weight.HEAVY: return 0.04
		_: return 0.10


func get_bob_speed() -> float:
	if bob_speed > 0.0:
		return bob_speed
	match weight:
		Weight.LIGHT: return 3.2
		Weight.HEAVY: return 1.1
		_: return 2.0


func get_wobble_degrees() -> float:
	if wobble_degrees > 0.0:
		return wobble_degrees
	match weight:
		Weight.LIGHT: return 22.0
		Weight.HEAVY: return 5.0
		_: return 12.0


func get_spin_speed() -> float:
	if spin_speed > 0.0:
		return spin_speed
	match weight:
		Weight.LIGHT: return 1.4
		Weight.HEAVY: return 0.25
		_: return 0.7


func get_squash_amount() -> float:
	if squash_amount > 0.0:
		return squash_amount
	match weight:
		Weight.LIGHT: return 0.12
		Weight.HEAVY: return 0.03
		_: return 0.07


func get_debris_count() -> int:
	if debris_count > 0:
		return debris_count
	match weight:
		Weight.LIGHT: return 5
		Weight.HEAVY: return 12
		_: return 8


## Mass-ish factor used for knockback and hit-reaction amplitude: a light can gets
## visibly slapped around, a safe barely flinches.
func get_recoil_factor() -> float:
	match weight:
		Weight.LIGHT: return 1.0
		Weight.HEAVY: return 0.18
		_: return 0.5


## Does this prop accept `ghost_type`? Empty allow-list means any.
func accepts_ghost(ghost_type: StringName) -> bool:
	return allowed_ghost_types.is_empty() or allowed_ghost_types.has(ghost_type)


## Is this prop native to `tag`? Empty tag list means it spawns anywhere.
func fits_level(tag: StringName) -> bool:
	return level_tags.is_empty() or String(tag) in level_tags


## Build the visual node for this prop. Callers own the returned node.
func build_visual() -> Node3D:
	var node: Node3D
	if mesh_scene != null:
		node = mesh_scene.instantiate() as Node3D
	elif mesh != null:
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		node = mi
	if node == null:
		return null
	node.scale = Vector3.ONE * maxf(mesh_scale, 0.001)
	return node
