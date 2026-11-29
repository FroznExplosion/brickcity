## td_objective.gd — a thing the waves are trying to destroy, standing at a lane end.
##
## Part of the portable tower-defense module (res://scripts/td/README.md). In this project
## these are the Main Ecto-Rig and its Sub-Anchors (Docs/Ghosts/GeminiDoc2.txt §1); in
## another they are a crystal, a gate, or a spawn pool.
##
## Bound to the lane graph by [member lane_node_id], NOT by index or by position. Node
## indices shift whenever a graph is edited, and matching by position silently rebinds to
## the wrong objective the moment a designer nudges a marker. The id is authored once and
## survives everything.
##
## Health lives in [TDDamageable], which delegates to a sibling health pool when the host
## project has one.
class_name TDObjective
extends TDDamageable

## Fires while under attack, once per hit, for lighting flickers and HUD pings.
signal attacked(by: Node, amount: float)

## Must match a NODE_OBJECTIVE node's id in the LaneGraph, e.g. &"rig_main".
@export var lane_node_id: StringName = &""
## Sub-Anchors shield and speed up the main rig; losing them is a setback, not a loss.
## Only objectives flagged critical end the mission when destroyed.
@export var critical: bool = true
## How close an agent must get before it can start hitting this.
@export var attack_radius: float = 2.2

var field: TDField
## Resolved lane node index. -1 when the id matches nothing — which is a level bug, and
## [method TDField.rebind] is what re-resolves it after an edit.
var lane_node: int = -1


func _ready() -> void:
	super._ready()
	if is_preview():
		return
	# Register with the field above us if there is one, so a level can just park objectives
	# under the field node and be done.
	var f := _find_field()
	if f != null:
		f.register_objective(self)


func _find_field() -> TDField:
	var n := get_parent()
	while n != null:
		if n is TDField:
			return n
		n = n.get_parent()
	return null


func bind(f: TDField) -> void:
	field = f
	lane_node = -1
	if f != null and f.graph != null and not lane_node_id.is_empty():
		lane_node = f.graph.find_node_by_id(lane_node_id)


func _exit_tree() -> void:
	if field != null:
		field.unregister_objective(self)


## Called by whatever is hitting it. Returns damage actually applied.
func hit(amount: float, by: Node = null, element_id: StringName = &"") -> float:
	var taken := take_damage(amount, element_id)
	if taken > 0.0:
		attacked.emit(by, taken)
	return taken


func in_attack_range(from: Vector3) -> bool:
	var d := global_position - from
	d.y = 0.0
	return d.length() <= attack_radius
