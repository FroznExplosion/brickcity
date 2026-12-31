class_name WiringFloat
extends RefCounted
## The float brick (Docs/MineWiring.md 40.3, 42.5). Never names MineWiring:
## `w` is the wiring, untyped.
##
## A pontoon a brick tall and a stud square. It rides the water round it: when
## the water beside it reaches the course over its own (it is under water) it
## rises a course; when the water beside its own course is gone and nothing is
## under it, it sinks a course -- one course every FLOAT_EVERY ticks, through
## the piston's mover, carrying everything clutched on its top (WiringWinch's
## clutch, both ways, WINCH_LIMIT bricks) with the wires and parts on them.
## Fill a room and the platform comes up; drain it and it goes down. Held by
## ground under it or the water round it; what stands on it is held up for
## the collapse. Any water lifts it (still, a lake, the sea).

const FLOAT_EVERY := 5
const COURSE := 3
const LIMIT := 12
const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]


static func is_float(item: StringName) -> bool:
	return item == &"float_brick"


## Water in the fluid cell (x, course, z)?
static func _wet(w, x: int, course: int, z: int) -> bool:
	var info: Dictionary = {}
	if WiringTraps.fluid_fn.is_valid():
		info = WiringTraps.fluid_fn.call(Vector3i(x, course, z))
	elif w.host != null:
		info = BrickFluid.cell_info(Vector3i(x, course, z))
	return int(info.get("fluid", 0)) == BrickFluid.WATER and int(info.get("amount", 0)) > 0


## Water beside the float's column at `course`, or under it there.
static func wet_beside(w, c: Vector3i, course: int) -> bool:
	for s in SIDES:
		if _wet(w, c.x + s.x, course, c.z + s.z):
			return true
	return false


## Held: ground under it, or water round it or under it.
static func held(w, c: Vector3i) -> bool:
	var course := floori(c.y / float(COURSE))
	return w._solid(c + Vector3i.DOWN) or wet_beside(w, c, course) or _wet(w, c.x, course - 1, c.z)


## Which way the water wants it: +1 up, -1 down, 0 stay.
static func want(w, c: Vector3i) -> int:
	var course := floori(c.y / float(COURSE))
	if wet_beside(w, c, course + 1):
		return 1
	if not wet_beside(w, c, course) and not w._solid(c + Vector3i.DOWN) and w._device_at(c + Vector3i.DOWN) == null:
		return -1
	return 0


## A step of `dir` courses: the clutched set on its top as the piston's group,
## the float itself riding along; or {"stall": why}.
static func group(w, c: Vector3i, dir: int) -> Dictionary:
	var step := Vector3i(0, COURSE * dir, 0)
	var top: Dictionary = w.brick_at(c + Vector3i(0, COURSE, 0))
	var g := {}
	if top.is_empty():
		g = {"bricks": [], "cables": [], "devices": [], "chests": []}
		# Riders straight on it (a lamp, a wire): ride along.
		var o = w._device_at(c + Vector3i(0, COURSE, 0))
		if o != null and o != c:
			g.devices.append(o)
	else:
		var linked: Array = WiringWinch.clutched(w, top)
		if linked.size() > LIMIT:
			return {"stall": "more than %d bricks" % LIMIT}
		# Going down, the bricks go into the float's own cells: they are left
		# out of the check while it is asked (the float moves with them).
		var hid := []
		if dir < 0:
			for k in w.cells_of(c, &"float_brick", 0):
				if w._occupied.get(k, null) == c:
					hid.append(k)
					w._occupied.erase(k)
		g = w.piston_group(linked, step, false, c, LIMIT)
		for k in hid:
			w._occupied[k] = c
		if g.has("stall"):
			return g
	if not (g.devices as Array).has(c):
		g.devices.append(c)
	# Its own new cells: free going down (going up they are the group's old).
	if dir < 0:
		for p in COURSE:
			var k: Vector3i = c + step + Vector3i(0, p, 0)
			if w._solid(k) or (w._device_at(k) != null and w._device_at(k) != c):
				return {"stall": "something under it"}
	return g


static func evaluate(w) -> void:
	for c in w.devices.keys():
		if not w.devices.has(c) or not is_float(w.devices[c].item):
			continue
		var d: Dictionary = w.devices[c]
		d.timer = int(d.timer) - 1
		if int(d.timer) > 0:
			continue
		d.timer = FLOAT_EVERY
		var dir := want(w, c)
		if dir == 0 or not w._moves.is_empty():
			d.stall = ""
			continue
		var g := group(w, c, dir)
		if g.has("stall"):
			d.stall = str(g.stall)
			continue
		d.stall = ""
		d["moved"] = int(d.get("moved", 0)) + dir
		var step := Vector3i(0, COURSE * dir, 0)
		if (g.bricks as Array).is_empty():
			# Nothing built on it: the float (and a part on it) simply moves.
			w._shift_riders({"step": step, "turn": 0, "pivot": Vector2i.ZERO,
					"devices": g.devices, "cables": g.get("cables", []), "chests": []})
		else:
			w._move(g, step)


static func on_place(_w, _c: Vector3i, d: Dictionary) -> void:
	if is_float(d.item):
		d.timer = 1


## Its top for the collapse's held cells.
static func tops(w) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	for c in w.devices:
		if is_float(w.devices[c].item):
			out.append(c + Vector3i(0, COURSE, 0))
	return out


static func build(w, root: Node3D, box: AABB) -> void:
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
	w._add_box(root, Vector3(stud * 0.98, plate * 2.98, stud * 0.98), Vector3(0, plate * 1.49, 0),
			w._mat(Color(0.95, 0.55, 0.15), 0.5))
	w._add_box(root, Vector3(stud * 1.0, plate * 0.5, stud * 1.0), Vector3(0, plate * 1.6, 0),
			w._mat(Color(0.95, 0.95, 0.92), 0.5))


static func readout(w, c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if not is_float(d.item):
		return out
	var dir := want(w, c)
	out.append("rising" if dir > 0 else ("sinking" if dir < 0 else "afloat or resting"))
	if str(d.get("stall", "")) != "":
		out.append("stalled: %s" % d.stall)
	return out
