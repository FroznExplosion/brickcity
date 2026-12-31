class_name WiringLaser
extends RefCounted
## Laser and mirrors (Docs/MineWiring.md 40.3, 42.4). Never names MineWiring:
## `w` is the wiring, untyped.
##
##   laser          a brick facing a way: its beam goes out of its front along
##                  the stud grid, at its middle plate, up to REACH studs. On
##                  always (RMB: or only while powered at its back or sides).
##   mirror         a brick with a mirror across it, "/" or "\" seen from above
##                  (RMB flips it): a beam that reaches it turns a quarter.
##   laser receiver a brick: 15 out of every side while a beam ends on it.
##
## The beam passes air, glass (MineBuildings.glass_material) and nothing
## else: any other solid stud, any other part, or a body (the player's or a
## creature's box) stops it -- a tripwire of light. It is worked out every
## tick (REACH steps at most an emitter) and drawn as thin glowing boxes,
## rebuilt only when its path changes.

const REACH := 64
const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
const LEVEL := 15


static func is_laser_part(item: StringName) -> bool:
	return item == &"laser" or item == &"mirror" or item == &"laser_receiver"


## A beam going `dir` turned by a mirror of `kind` (0 "/", 1 "\").
static func reflect(dir: Vector3i, kind: int) -> Vector3i:
	if kind == 0:
		return Vector3i(dir.z, 0, dir.x)
	return Vector3i(-dir.z, 0, -dir.x)


## The path of the beam of laser `c`: {"points": [Vector3 terrain frame...],
## "hit": the receiver's cell or null, "stop": why it ended}.
static func trace(w, c: Vector3i, d: Dictionary, bodies: Array) -> Dictionary:
	var dir: Vector3i = SIDES[clampi(int(d.facing), 0, 3)]
	var k: Vector3i = c + Vector3i(0, 1, 0)
	var stud: float = w._stud
	var plate: float = w._plate
	var mid := func(q: Vector3i) -> Vector3: return Vector3((q.x + 0.5) * stud, (q.y + 0.5) * plate, (q.z + 0.5) * stud)
	var from: Vector3 = mid.call(k) + Vector3(dir) * stud * 0.5
	var points: Array = [from]
	var glass := MineBuildings.glass_material()
	for i in REACH:
		var n: Vector3i = k + dir
		var at: Vector3 = mid.call(n)
		# A body between here and the next stud's middle cuts it.
		var seg_from: Vector3 = points[points.size() - 1]
		for b in bodies:
			var q: Vector3 = b
			if AABB(q - Vector3(0.3, 0.0, 0.3), Vector3(0.6, 1.8, 0.6)).intersects_segment(seg_from, at):
				points.append(at - Vector3(dir) * stud * 0.5)
				return {"points": points, "hit": null, "stop": "a body"}
		var o = w._device_at(n)
		if o != null and w.devices.has(o):
			var od: Dictionary = w.devices[o]
			if od.item == &"mirror":
				points.append(at)
				dir = reflect(dir, int(od.setting))
				k = n
				continue
			points.append(at - Vector3(dir) * stud * 0.5)
			if od.item == &"laser_receiver":
				return {"points": points, "hit": o, "stop": "a receiver"}
			return {"points": points, "hit": null, "stop": "a part"}
		var m := int(w.solid_fn.call(n.x, n.y, n.z))
		if m != 0 and m != glass:
			points.append(at - Vector3(dir) * stud * 0.5)
			return {"points": points, "hit": null, "stop": "a wall"}
		k = n
	points.append(mid.call(k))
	return {"points": points, "hit": null, "stop": "its reach"}


static func evaluate(w, bodies: Array) -> void:
	var lit := {}
	for c in w.devices.keys():
		if not w.devices.has(c) or w.devices[c].item != &"laser":
			continue
		var d: Dictionary = w.devices[c]
		var on := int(d.setting) == 0 or WiringTraps._power_not_front(w, c, d) > 0
		if not on:
			if d.has("path"):
				d.erase("path")
				_draw(w, c, d, [])
			d.on = false
			continue
		d.on = true
		var t := trace(w, c, d, bodies)
		d["stop"] = t.stop
		if t.hit != null:
			lit[t.hit] = true
		if d.get("path", []) != t.points:
			d["path"] = t.points
			_draw(w, c, d, t.points)
	for c in w.devices.keys():
		if not w.devices.has(c) or w.devices[c].item != &"laser_receiver":
			continue
		var d: Dictionary = w.devices[c]
		var o := LEVEL if lit.has(c) else 0
		if o != int(d.out):
			d.out = o
			w._show_device(c)


## The beam drawn: a thin glowing box a segment, under the wiring node.
static func _draw(w, _c: Vector3i, d: Dictionary, points: Array) -> void:
	var old = d.get("beam")
	if old != null and is_instance_valid(old):
		(old as Node).queue_free()
	d.erase("beam")
	if points.size() < 2 or not (w as Node).is_inside_tree():
		return
	var beam := Node3D.new()
	beam.name = "Beam"
	var mat: StandardMaterial3D = w._mat(Color(1.0, 0.15, 0.1), 0.3)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.1, 0.05)
	mat.emission_energy_multiplier = 3.0
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var thick: float = w._stud * 0.06
	for i in points.size() - 1:
		var a: Vector3 = points[i]
		var b: Vector3 = points[i + 1]
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		var length := a.distance_to(b)
		bm.size = Vector3(thick if absf(b.x - a.x) < 0.001 else length, thick, thick if absf(b.z - a.z) < 0.001 else length)
		mi.mesh = bm
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.position = (a + b) * 0.5
		beam.add_child(mi)
	(w as Node).add_child(beam)
	d["beam"] = beam


static func on_remove(_w, _c: Vector3i, d: Dictionary) -> void:
	var b = d.get("beam")
	if b != null and is_instance_valid(b):
		(b as Node).queue_free()


static func use(w, c: Vector3i, d: Dictionary) -> bool:
	if d.item == &"mirror" or d.item == &"laser":
		d.setting = 1 - clampi(int(d.setting), 0, 1)
		w._show_device(c)
		return true
	return false


static func build(w, root: Node3D, k: String, box: AABB, facing: int) -> void:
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
	match k:
		"laser":
			var turn := Node3D.new()
			turn.name = "Turn"
			turn.rotation.y = WiringTraps._yaw(facing)
			root.add_child(turn)
			w._add_box(turn, Vector3(stud * 0.97, plate * 2.95, stud * 0.97), Vector3(0, plate * 1.475, 0),
					w._mat(Color(0.25, 0.26, 0.3), 0.5))
			var lens: MeshInstance3D = w._add_box(turn, Vector3(stud * 0.1, plate * 0.6, stud * 0.3), Vector3(stud * 0.49, plate * 1.5, 0),
					w._mat(Color(1.0, 0.2, 0.15), 0.2))
			lens.name = "Glow"
		"mirror":
			w._add_box(root, Vector3(stud * 0.97, plate * 0.6, stud * 0.97), Vector3(0, plate * 0.3, 0),
					w._mat(Color(0.3, 0.3, 0.32), 0.6))
			var pane: MeshInstance3D = w._add_box(root, Vector3(stud * 1.3, plate * 2.2, stud * 0.06), Vector3(0, plate * 1.7, 0),
					w._mat(Color(0.85, 0.9, 0.95), 0.05))
			pane.name = "Pane"
		_:
			w._add_box(root, Vector3(stud * 0.97, plate * 2.95, stud * 0.97), Vector3(0, plate * 1.475, 0),
					w._mat(Color(0.25, 0.26, 0.3), 0.5))
			var eye: MeshInstance3D = w._add_box(root, Vector3(stud * 1.0, plate * 0.7, stud * 1.0), Vector3(0, plate * 1.5, 0),
					w._mat(Color(0.6, 0.1, 0.08), 0.3))
			eye.name = "Glow"


static func show(w, d: Dictionary, node: Node3D) -> void:
	match d.item:
		&"laser":
			var turn := node.get_node_or_null("Turn") as Node3D
			if turn != null:
				turn.rotation.y = WiringTraps._yaw(int(d.facing))
			var g := node.get_node_or_null("Turn/Glow") as MeshInstance3D
			if g != null:
				w.set_glow(g, 3.0 if bool(d.on) else 0.0)
		&"mirror":
			var p := node.get_node_or_null("Pane") as Node3D
			if p != null:
				# "/": from -x-z to +x+z seen from above.
				p.rotation.y = -PI * 0.25 if int(d.setting) == 0 else PI * 0.25
		_:
			var g2 := node.get_node_or_null("Glow") as MeshInstance3D
			if g2 != null:
				w.set_glow(g2, 3.0 if int(d.out) > 0 else 0.0)


static func readout(_w, _c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	match d.item:
		&"laser":
			out.append("always on (RMB)" if int(d.setting) == 0 else "on while powered (RMB)")
			if d.has("stop"):
				out.append("its beam ends at %s" % d.stop)
		&"mirror":
			out.append("turned %s (RMB flips)" % ("/" if int(d.setting) == 0 else "\\"))
		&"laser_receiver":
			out.append("lit by a beam" if int(d.out) > 0 else "no beam on it")
	return out
