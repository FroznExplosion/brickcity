class_name HeldItem
extends RefCounted
## An item as it is held in first person (Docs/Inventory.md 17): the icon's own
## model (ItemIcons._model), at a size to hold, turned and moved so the hand's
## C is at the node's origin, -Y down through the C and -Z ahead -- a gun's
## grip frame, so PlayerView holds it the way it holds a gun (`view_holds`).
##
## A tool is held by its handle, its head ahead; anything else stands on the
## hand by its underside, turned to show two sides.

## kind -> [size of its longest side in metres, where the hand takes it (the
## model's own units, before the icon's fit), how the model was tilted for its
## icon (degrees about Z; undone here), its turn about the handle (degrees: 90
## is edge-on to the eye, the head straight ahead; less shows its side)].
const HANDLED := {
	"tool": [0.42, Vector3(0, -0.3, 0), -35.0, 55.0],
	"hoe": [0.42, Vector3(0, -0.3, 0), -35.0, -45.0],
	"scythe": [0.5, Vector3(0, -0.3, 0), -20.0, -45.0],
	"wrench": [0.3, Vector3(0, -0.3, 0), -40.0, -45.0],
	"arrow": [0.4, Vector3(0, -0.15, 0), -45.0, 0.0],
	"bow": [0.5, Vector3(-0.18, 0, 0), 0.0, -45.0],
	"shield": [0.34, ItemIcons.SHIELD_GRIP, 0.0, 0.0],
}
## How far a handle's top leans ahead, radians.
const LEAN := 0.35
## What stands on the hand: its size by kind, and its turn.
const SIZE := 0.14
const SIZES := {"grenade": 0.11, "seed": 0.1, "fertiliser": 0.1, "key": 0.13, "misc": 0.13,
	"bucket": 0.15, "source_bucket": 0.15, "can": 0.2, "spawner": 0.18, "fence": 0.22}
const TURN := 35.0
const TURNS := {"can": 75.0, "key": 60.0}
## A corner piece's: its slopes toward the eye, not its square backs.
const CORNER_TURN := -60.0
## A placed part's: its front and a side toward the eye; a gate's sign.
const PART_TURN := -50.0
const GATE_TURN := -20.0


static func make(d: Dictionary) -> Node3D:
	var root := Node3D.new()
	root.name = "HeldItem"
	var model := ItemIcons._model(d)
	var inner := model.get_child(0) as Node3D
	var kind := str(d.get("kind", ""))
	var b: Basis
	var grip: Vector3
	if HANDLED.has(kind):
		var h: Array = HANDLED[kind]
		var tilt := Basis(Vector3.BACK, deg_to_rad(float(h[2])))
		b = Basis(Vector3.RIGHT, -LEAN if kind != "shield" else 0.0) \
				* Basis(Vector3.UP, deg_to_rad(float(h[3]))) * tilt.inverse()
		b = b.scaled(Vector3.ONE * float(h[0]))
		grip = inner.transform * (tilt * (h[1] as Vector3))
	else:
		var turn := float(TURNS.get(kind, TURN))
		if str(d.get("detail", "")).begins_with("SlopeCorners"):
			turn = CORNER_TURN
		elif kind == "device" and WiringLooks.has_part_model(d.id):
			turn = GATE_TURN if WiringLooks.is_gate(d.id) else PART_TURN
		b = Basis(Vector3.UP, deg_to_rad(turn)).scaled(Vector3.ONE * float(SIZES.get(kind, SIZE)))
		var low := INF
		for c in inner.get_children():
			var mi := c as MeshInstance3D
			low = minf(low, (inner.transform * mi.transform * mi.mesh.get_aabb()).position.y)
		grip = Vector3(0, low, 0)
		if str(d.get("detail", "")).begins_with("SlopeCornersInv"):
			# Upside down it ends in a point at its own origin, not under its
			# middle: held by that, a little up it.
			grip = Vector3(inner.transform.origin.x, low + 0.15, inner.transform.origin.z)
	model.transform = Transform3D(b, -(b * grip))
	for c in inner.get_children():
		# In the view only: no shadow on the world.
		(c as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(model)
	root.set_meta(&"view_holds", {"grip": Vector3.ZERO})
	return root
