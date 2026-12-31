class_name WiringSmoke
extends RefCounted
## Smoke (Docs/MineWiring.md 40.3, 42.6). Never names MineWiring: `w` is the
## wiring, untyped. `w.smokes`: [{"box": AABB (terrain frame), "until": tick,
## "src": the vent's cell, "node": its look}].
##
##   smoke vent   a brick facing a way. Powered (any side), it fills the space
##                in front -- SMOKE_OUT studs out, SMOKE_WIDE across, SMOKE_UP
##                plates up from its foot -- with smoke, which stays while it is
##                powered and LINGER (RMB: 3 / 6 / 12 s) after. Smoke is drawn
##                as a grey cloud the player sees little through; motion
##                sensors and turrets do not see through it (`blocks`). A
##                laser's beam is not stopped by it.

const SMOKE_OUT := 7
const SMOKE_WIDE := 7
const SMOKE_UP := 12
const LINGER := [30, 60, 120]
const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]


static func is_vent(item: StringName) -> bool:
	return item == &"smoke_vent"


## Does smoke stand across the line from `from` to `to` (terrain frame)?
static func blocks(w, from: Vector3, to: Vector3) -> bool:
	for s in w.smokes:
		if (s.box as AABB).intersects_segment(from, to):
			return true
	return false


static func cloud_box(w, c: Vector3i, d: Dictionary) -> AABB:
	var f: Vector3i = SIDES[clampi(int(d.facing), 0, 3)]
	var side := Vector3i(absi(f.z), 0, absi(f.x))
	@warning_ignore("integer_division")
	var a: Vector3i = c + f - side * (SMOKE_WIDE / 2)
	@warning_ignore("integer_division")
	var b: Vector3i = c + f * SMOKE_OUT + side * (SMOKE_WIDE / 2)
	var lo := Vector3i(mini(a.x, b.x), c.y, mini(a.z, b.z))
	var hi := Vector3i(maxi(a.x, b.x), c.y + SMOKE_UP - 1, maxi(a.z, b.z))
	var stud: float = w._stud
	var plate: float = w._plate
	return AABB(Vector3(lo.x * stud, lo.y * plate, lo.z * stud),
			Vector3((hi.x - lo.x + 1) * stud, (hi.y - lo.y + 1) * plate, (hi.z - lo.z + 1) * stud))


static func evaluate(w) -> void:
	var now: int = w.ticks
	for c in w.devices.keys():
		if not w.devices.has(c) or not is_vent(w.devices[c].item):
			continue
		var d: Dictionary = w.devices[c]
		var on: bool = w.power_in(c) > 0
		if on != bool(d.on):
			d.on = on
			w._show_device(c)
		if not on:
			continue
		var linger := int(LINGER[clampi(int(d.setting), 0, LINGER.size() - 1)])
		var found := false
		for s in w.smokes:
			if s.src == c:
				s.until = now + linger
				found = true
		if not found:
			var box := cloud_box(w, c, d)
			w.smokes.append({"box": box, "until": now + linger, "src": c, "node": _cloud(w, box)})
			d["puffs"] = int(d.get("puffs", 0)) + 1
	var keep: Array = []
	for s in w.smokes:
		if int(s.until) > now and w.devices.has(s.src):
			keep.append(s)
		elif s.node != null and is_instance_valid(s.node):
			(s.node as Node).queue_free()
	w.smokes = keep


## The cloud's look: a grey box seen from inside too.
static func _cloud(w, box: AABB) -> Node3D:
	if not (w as Node).is_inside_tree():
		return null
	var root := Node3D.new()
	root.name = "Smoke"
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.62, 0.62, 0.64, 0.82)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = box.size
	mi.mesh = bm
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = box.get_center()
	root.add_child(mi)
	(w as Node).add_child(root)
	return root


static func clear(w) -> void:
	for s in w.smokes:
		if s.node != null and is_instance_valid(s.node):
			(s.node as Node).queue_free()
	w.smokes.clear()


static func use(w, c: Vector3i, d: Dictionary) -> bool:
	if not is_vent(d.item):
		return false
	d.setting = (int(d.setting) + 1) % LINGER.size()
	w._show_device(c)
	return true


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
			w._mat(Color(0.3, 0.3, 0.3), 0.7))
	for i in 3:
		w._add_box(turn, Vector3(stud * 0.06, plate * 0.25, stud * 0.7),
				Vector3(stud * 0.49, plate * (0.8 + i * 0.7), 0), w._mat(Color(0.12, 0.12, 0.12), 0.8))


static func show(_w, d: Dictionary, node: Node3D) -> void:
	var turn := node.get_node_or_null("Turn") as Node3D
	if turn != null:
		turn.rotation.y = WiringTraps._yaw(int(d.facing))


static func readout(w, c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if not is_vent(d.item):
		return out
	out.append("smoking" if bool(d.on) else "idle")
	@warning_ignore("integer_division")
	out.append("lingers %d s (RMB)" % (int(LINGER[clampi(int(d.setting), 0, 2)]) / 10))
	for s in w.smokes:
		if s.src == c:
			out.append("smoke for %d more ticks" % (int(s.until) - int(w.ticks)))
	return out
