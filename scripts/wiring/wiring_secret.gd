class_name WiringSecret
extends RefCounted
## The secret parts of stage 5c step 5 (Docs/MineWiring.md 40.2, 41.5). Never
## names MineWiring: `w` is the wiring, untyped.
##
##   false wall     drawn as a brick of the wall it is laid against (the
##                  material of the first solid brick beside, under or over
##                  it), but with no collider: walk straight through it. A
##                  secret room's door. The wrench's x-ray shows it as a part.
##   hidden button  a button (powers its sides for BUTTON_TICKS when pressed
##                  with RMB) drawn the same way: a brick of the wall you have
##                  to know to press. Solid, as a brick is.
##
## Both are held as a release brick is: by ground on any face, or another
## false wall under or over them, so they sit in a wall, a doorway or a
## ceiling.

const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]


static func is_secret(item: StringName) -> bool:
	return item == &"false_wall" or item == &"hidden_button"


static func _cells(c: Vector3i) -> Array[Vector3i]:
	return [c, c + Vector3i(0, 1, 0), c + Vector3i(0, 2, 0)]


static func _is_false(w, k: Vector3i) -> bool:
	var o = w._device_at(k)
	return o != null and w.devices.has(o) and is_secret(w.devices[o].item)


## Held by ground on any face, or another secret part under or over it.
static func held(w, c: Vector3i) -> bool:
	for k in [c + Vector3i.DOWN, c + Vector3i(0, 3, 0)]:
		if w._solid(k) or _is_false(w, k):
			return true
	for k in _cells(c):
		for s in SIDES:
			if w._solid(k + s):
				return true
	return false


## The material it looks like: the first solid brick beside it (its middle
## plate first), else under, else over; 0 when there is none.
static func disguise(w, c: Vector3i) -> int:
	for p in [1, 0, 2]:
		for s in SIDES:
			var k: Vector3i = c + Vector3i(0, p, 0) + s
			var m := int(w.solid_fn.call(k.x, k.y, k.z))
			if m != 0:
				return m
	for k in [c + Vector3i.DOWN, c + Vector3i(0, 3, 0)]:
		var m := int(w.solid_fn.call(k.x, k.y, k.z))
		if m != 0:
			return m
	return 0


static func on_place(w, c: Vector3i, d: Dictionary) -> void:
	if is_secret(d.item) and not d.has("mat"):
		d["mat"] = disguise(w, c)


static func colour(m: int) -> Color:
	if m <= 0:
		return Color(0.5, 0.5, 0.52)
	return BrickWorld.get_filament_colour(BrickTerrain.material_filament_index(m))


static func build(w, root: Node3D, item: StringName, box: AABB) -> void:
	var stud: float = w._stud
	var plate: float = w._plate
	if item == &"hidden_button":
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
	# No body for a false wall: that is the point.
	var brick: MeshInstance3D = w._add_box(root, Vector3(stud * 0.995, plate * 2.99, stud * 0.995), Vector3(0, plate * 1.5, 0),
			w._mat(Color(0.5, 0.5, 0.52), 0.8))
	brick.name = "Disguise"


static func show(w, d: Dictionary, node: Node3D) -> void:
	var b := node.get_node_or_null("Disguise") as MeshInstance3D
	if b == null:
		return
	var col := colour(int(d.get("mat", 0)))
	if d.item == &"hidden_button" and (int(d.out) > 0 or int(d.timer) > 0):
		col = col.darkened(0.15)   # pressed in, just
	w.set_colour(b, col)


static func readout(_w, _c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if d.item == &"false_wall":
		out.append("a false wall: no collider, walk through it")
	elif d.item == &"hidden_button":
		out.append("a hidden button (RMB presses it)")
	return out


static func save_extra(d: Dictionary, e: Dictionary) -> void:
	if is_secret(d.item):
		e["mat"] = int(d.get("mat", 0))


static func restore_extra(d: Dictionary, e: Dictionary) -> void:
	if is_secret(d.item) and e.has("mat"):
		d["mat"] = int(e.mat)
