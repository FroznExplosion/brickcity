class_name WiringBlade
extends RefCounted
## The swinging blade (Docs/MineWiring.md 40.3, 42.1). Never names
## MineWiring: `w` is the wiring, untyped.
##
## A brick facing a way, a long blade on a pivot over it. Powered (any side),
## the blade swings back and forth across its front, and every BLADE_EVERY
## ticks whoever's body is in its sweep -- SWEEP studs out, as wide, from its
## foot to two courses up -- is hurt BLADE_MELEES of a melee hit (a
## placeholder, as the spikes'). Unpowered it stops, folded back.

const BLADE_EVERY := 5
const BLADE_MELEES := 0.4
const SWEEP := 3
const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]


static func is_blade(item: StringName) -> bool:
	return item == &"blade"


## The sweep's box (terrain frame).
static func sweep_box(w, c: Vector3i, d: Dictionary) -> AABB:
	var f: Vector3i = SIDES[clampi(int(d.facing), 0, 3)]
	var side := Vector3i(absi(f.z), 0, absi(f.x))
	@warning_ignore("integer_division")
	var a: Vector3i = c + f - side * (SWEEP / 2)
	@warning_ignore("integer_division")
	var b: Vector3i = c + f * SWEEP + side * (SWEEP / 2)
	var lo := Vector3i(mini(a.x, b.x), c.y, mini(a.z, b.z))
	var hi := Vector3i(maxi(a.x, b.x), c.y + 5, maxi(a.z, b.z))
	var stud: float = w._stud
	var plate: float = w._plate
	return AABB(Vector3(lo.x * stud, lo.y * plate, lo.z * stud),
			Vector3((hi.x - lo.x + 1) * stud, (hi.y - lo.y + 1) * plate, (hi.z - lo.z + 1) * stud))


static func evaluate(w) -> void:
	for c in w.devices.keys():
		if not w.devices.has(c) or not is_blade(w.devices[c].item):
			continue
		var d: Dictionary = w.devices[c]
		var on: bool = w.power_in(c) > 0
		if on != bool(d.on):
			d.on = on
			d.timer = 0
			w._show_device(c)
		if not on:
			continue
		if int(d.timer) <= 0:
			var n := WiringFloor.hurt(w, sweep_box(w, c, d), BLADE_MELEES, true)
			d["hurt"] = int(d.get("hurt", 0)) + n
			d.timer = BLADE_EVERY
		else:
			d.timer = int(d.timer) - 1


static func build(w, root: Node3D, box: AABB, facing: int) -> void:
	var stud: float = w._stud
	var plate: float = w._plate
	var body := StaticBody3D.new()
	body.name = "Body"
	body.collision_layer = Layers.WORLD
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = box.size
	shape.shape = bs
	shape.position = Vector3(0, box.size.y * 0.5, 0)
	body.add_child(shape)
	root.add_child(body)
	var turn := Node3D.new()
	turn.name = "Turn"
	turn.rotation.y = WiringTraps._yaw(facing)
	root.add_child(turn)
	w._add_box(turn, Vector3(stud * 0.97, plate * 2.95, stud * 0.97), Vector3(0, plate * 1.475, 0),
			w._mat(Color(0.32, 0.3, 0.3), 0.6))
	var arm := Node3D.new()
	arm.name = "Arm"
	arm.position = Vector3(stud * 0.3, plate * 3.2, 0)
	turn.add_child(arm)
	w._add_box(arm, Vector3(stud * 0.2, plate * 0.4, stud * 0.2), Vector3.ZERO, w._mat(Color(0.2, 0.2, 0.22), 0.5))
	var blade: MeshInstance3D = w._add_box(arm, Vector3(stud * float(SWEEP), plate * 0.1, stud * 0.3),
			Vector3(stud * float(SWEEP) * 0.5, 0, 0), w._mat(Color(0.8, 0.82, 0.86), 0.2))
	blade.name = "Glow"
	arm.rotation.y = PI * 0.5   # folded back along its side


static func show(_w, d: Dictionary, node: Node3D) -> void:
	var turn := node.get_node_or_null("Turn") as Node3D
	if turn != null:
		turn.rotation.y = WiringTraps._yaw(int(d.facing))
	var arm := node.get_node_or_null("Turn/Arm") as Node3D
	if arm == null:
		return
	if d.has("tween"):
		var tw: Tween = d.tween
		if tw != null and tw.is_valid():
			tw.kill()
		d.erase("tween")
	if bool(d.on) and arm.is_inside_tree():
		var t := arm.create_tween().set_loops()
		t.tween_property(arm, "rotation:y", -1.0, 0.25).from(1.0)
		t.tween_property(arm, "rotation:y", 1.0, 0.25)
		d["tween"] = t
	else:
		arm.rotation.y = PI * 0.5


static func readout(w, c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if not is_blade(d.item):
		return out
	out.append("swinging" if bool(d.on) else "still")
	out.append("power %d" % w.power_in(c))
	return out
