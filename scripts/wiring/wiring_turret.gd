class_name WiringTurret
extends RefCounted
## The turret (Docs/MineWiring.md 40.3, 42.3): the shooter that aims. Never
## names MineWiring: `w` is the wiring, untyped.
##
## A shooter's 9 slots (RMB) on a turning head. While powered (any side),
## every FIRE_EVERY ticks it looks for the nearest body within REACH m that it
## can see -- a straight line from its head to the body's chest with no solid
## stud on it (and no smoke, section 42.6) -- turns to it and fires one thing
## out of its slots as the shooter does (arrows, a gun's round, a grenade
## thrown at the target's stud, anything else launched), along its aim.
## Shift + RMB: who it shoots (anyone / players only / creatures only).

const FIRE_EVERY := 10
const REACH := 12.0
const CHEST := 1.2


static func is_turret(item: StringName) -> bool:
	return item == &"turret"


## The nearest body it sees: [feet, chest] or [] (terrain frame).
static func target(w, c: Vector3i, d: Dictionary, bodies: Array) -> Array:
	var eye: Vector3 = w.device_box(c).get_center() + Vector3(0, w._plate * 0.5, 0)
	var best := []
	var best_d := REACH
	for b in WiringSense.bodies_for(w, int(d.get("who", 0)), bodies):
		var q: Vector3 = b
		var chest := q + Vector3(0, CHEST, 0)
		var dist := eye.distance_to(chest)
		if dist > best_d or dist < 0.2:
			continue
		if not clear(w, c, eye, chest):
			continue
		best = [q, chest]
		best_d = dist
	return best


## A straight line with no solid stud (nor the turret's own) on it, and no
## smoke across it.
static func clear(w, c: Vector3i, from: Vector3, to: Vector3) -> bool:
	var stud: float = w._stud
	var plate: float = w._plate
	var n := maxi(ceili(from.distance_to(to) / (stud * 0.4)), 1)
	for i in range(1, n):
		var p := from.lerp(to, float(i) / n)
		var k := Vector3i(floori(p.x / stud), floori(p.y / plate), floori(p.z / stud))
		if w._device_at(k) == c:
			continue
		if w._solid(k):
			return false
	return not WiringSmoke.blocks(w, from, to)


static func evaluate(w, bodies: Array) -> void:
	for c in w.devices.keys():
		if not w.devices.has(c) or not is_turret(w.devices[c].item):
			continue
		var d: Dictionary = w.devices[c]
		var on: bool = w.power_in(c) > 0
		if on != (int(d.prev) > 0):
			d.prev = 1 if on else 0
			d.timer = 0
			w._show_device(c)
		if not on:
			continue
		if int(d.timer) > 0:
			d.timer = int(d.timer) - 1
			continue
		d.timer = FIRE_EVERY
		var t := target(w, c, d, bodies)
		if t.is_empty():
			d["sees"] = false
			continue
		d["sees"] = true
		var eye: Vector3 = w.device_box(c).get_center()
		var dir: Vector3 = ((t[1] as Vector3) - eye).normalized()
		d["aim"] = dir
		var feet: Vector3 = t[0]
		d["aim_at"] = Vector3i(floori(feet.x / w._stud), floori(feet.y / w._plate), floori(feet.z / w._stud))
		# Its facing: the side nearest the aim (the front point, the looks).
		var flat := Vector2(dir.x, dir.z)
		d.facing = (0 if flat.x >= 0 else 1) if absf(flat.x) >= absf(flat.y) else (2 if flat.y >= 0 else 3)
		WiringTraps.fire(w, c, d)
		w._show_device(c)


static func show(w, d: Dictionary, node: Node3D) -> void:
	var turn := node.get_node_or_null("Turn") as Node3D
	if turn != null:
		var a: Vector3 = WiringTraps.aim_of(d)
		turn.rotation.y = atan2(-a.z, a.x)
	var g := node.get_node_or_null("Turn/Glow") as MeshInstance3D
	if g != null:
		w.set_glow(g, 3.0 if int(d.prev) > 0 else 0.0)


static func readout(w, c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if not is_turret(d.item):
		return out
	var n := 0
	for s in d.get("slots", []):
		if s != null:
			n += (s as ItemStack).count
	out.append("power %d" % w.power_in(c))
	out.append("%d items (RMB)" % n)
	out.append("shoots %s (shift + RMB)" % WiringSense.WHO_NAMES[clampi(int(d.get("who", 0)), 0, 2)])
	out.append("sees a target" if bool(d.get("sees", false)) else "sees nobody")
	if d.has("last"):
		out.append("last: %s" % d.last)
	return out
