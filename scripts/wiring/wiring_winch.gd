class_name WiringWinch
extends RefCounted
## THE WINCH (Docs/MineWiring.md 12, 38): stage 4b, Create's rope pulley. A
## brick facing a way; its rope goes down the stud column in front to the
## first solid course and hooks the placed brick there. Powered, it winches
## that brick -- and everything clutched to it, above and below -- up one
## course at a time to its travel (RMB: 1-8 courses); unpowered, it lets it
## down again. MineWiring moves the group with its mover (`_move`, a step of
## a course); this file finds the hook and the group, runs the device and
## draws the rope. Never names MineWiring: `w` is the wiring, untyped.

const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
const COURSE := 3
const WINCH_LIMIT := 12
const ROPE_COURSES := 16
const TRAVEL_MAX := 8
const TRAVEL_DEFAULT := 3
## MineWiring's PUSHES_PER_TICK (kept in step by hand).
const PUSHES_PER_TICK := 4


static func is_winch(item: StringName) -> bool:
	return item == &"winch"


## The course cell the rope ends at, and what is there: {"course": end
## course, "brick": the hooked brick or {}} -- or {} when the stud in front is
## solid at its own course (no room for the rope).
static func hook(w, c: Vector3i) -> Dictionary:
	var d: Dictionary = w.devices[c]
	var n: Vector3i = c + SIDES[clampi(int(d.facing), 0, 3)]
	var course := floori(c.y / float(COURSE))
	for i in ROPE_COURSES + 1:
		var k := Vector3i(n.x, (course - i) * COURSE + COURSE - 1, n.z)
		if w._solid(k):
			var b: Dictionary = w.brick_at(k)
			return {"course": course - i, "brick": b, "top": k + Vector3i.UP}
	return {"course": course - ROPE_COURSES, "brick": {}, "top": Vector3i(n.x, (course - ROPE_COURSES) * COURSE, n.z)}


## Every brick clutched to `seed`, above and below (real clutch both ways),
## WINCH_LIMIT + 1 at most (one more is a stall).
static func clutched(w, first: Dictionary) -> Array:
	var joined := {}
	var order: Array = []
	var queue: Array = [first]
	while not queue.is_empty() and order.size() <= WINCH_LIMIT:
		var b: Dictionary = queue.pop_back()
		if joined.has(b.key):
			continue
		joined[b.key] = true
		order.append(b)
		for col: Vector2i in b.cols:
			for k in [Vector3i(col.x, (int(b.course) + 1) * COURSE, col.y), Vector3i(col.x, int(b.course) * COURSE - 1, col.y)]:
				if w._solid(k):
					var nb: Dictionary = w.brick_at(k)
					if not nb.is_empty() and not joined.has(nb.key):
						queue.append(nb)
	return order


## What one step of `dir` courses (+1 up, -1 down) moves: the piston's group
## made of the clutched set (with its riders and every check of where it
## goes), or {"stall": why}, or {} when nothing is hooked.
static func group(w, c: Vector3i, dir: int) -> Dictionary:
	var h := hook(w, c)
	if h.is_empty() or (h.brick as Dictionary).is_empty():
		return {}
	var linked := clutched(w, h.brick)
	if linked.size() > WINCH_LIMIT:
		return {"stall": "more than %d bricks" % WINCH_LIMIT}
	var step := Vector3i(0, COURSE * dir, 0)
	if dir > 0:
		# Not up past the winch's own course: the rope is wound in.
		if int((h.brick as Dictionary).course) + 1 > floori(c.y / float(COURSE)):
			return {"stall": "wound in"}
	return w.piston_group(linked, step, false, c, WINCH_LIMIT)


# ---------------------------------------------------------------------------
# The tick (MineWiring._evaluate, after the turntables)

static func evaluate(w) -> void:
	for c in w.devices.keys():
		if not w.devices.has(c) or not is_winch(w.devices[c].item):
			continue
		var d: Dictionary = w.devices[c]
		var p: bool = w.power_in(c) > 0
		d.prev = 1 if p else 0
		var travel := clampi(int(d.setting), 1, TRAVEL_MAX)
		var want := travel if p else 0
		var raised := int(d.get("raised", 0))
		d.on = raised > 0
		if raised == want or not w._moves.is_empty() or w._pushes >= PUSHES_PER_TICK:
			continue
		var dir := 1 if want > raised else -1
		var g := group(w, c, dir)
		if g.is_empty():
			d.stall = "nothing hooked"
			continue
		if g.has("stall"):
			d.stall = str(g.stall)
			w.last_stall = d.stall
			continue
		d.stall = ""
		w._move(g, Vector3i(0, COURSE * dir, 0))
		d["raised"] = raised + dir
		d.on = int(d.raised) > 0
		if w.devices.has(c):
			w._show_device(c)


## Still winching (not where its power wants it): the wiring keeps ticking.
static func live(w, c: Vector3i, d: Dictionary) -> bool:
	var want := clampi(int(d.setting), 1, TRAVEL_MAX) if w.power_in(c) > 0 else 0
	return int(d.get("raised", 0)) != want


## RMB: the travel, 1..8 courses, round.
static func use(w, c: Vector3i, d: Dictionary) -> bool:
	d.setting = clampi(int(d.setting), 1, TRAVEL_MAX) % TRAVEL_MAX + 1
	w._show_device(c)
	return true


## The bottom cells of every brick a winch holds up (the collapse leaves
## them): what is clutched to its hooked brick, both ways.
static func held_cells(w, out: Dictionary) -> void:
	for c in w.devices:
		if not is_winch(w.devices[c].item):
			continue
		var h := hook(w, c)
		if h.is_empty() or (h.brick as Dictionary).is_empty():
			continue
		for b in clutched(w, h.brick):
			for col: Vector2i in b.cols:
				out[Vector3i(col.x, int(b.course) * COURSE, col.y)] = true


# ---------------------------------------------------------------------------
# Looks

static func build(w, root: Node3D, box: AABB) -> void:
	var stud: float = w._stud
	var plate: float = w._plate
	var body := StaticBody3D.new()
	body.collision_layer = Layers.WORLD
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = box.size
	shape.shape = bs
	shape.position = Vector3(0, box.size.y * 0.5, 0)
	body.add_child(shape)
	root.add_child(body)
	var frame: StandardMaterial3D = w._mat(Color(0.42, 0.3, 0.18), 0.7)
	w._add_box(root, Vector3(stud * 0.96, plate * 0.8, stud * 0.96), Vector3(0, plate * 0.4, 0), frame)
	for sx in [-1, 1]:
		w._add_box(root, Vector3(stud * 0.12, plate * 2.2, stud * 0.7), Vector3(sx * stud * 0.4, plate * 1.9, 0), frame)
	var drum := CylinderMesh.new()
	drum.top_radius = plate * 0.8
	drum.bottom_radius = plate * 0.8
	drum.height = stud * 0.66
	var dmi := MeshInstance3D.new()
	dmi.mesh = drum
	dmi.material_override = w._mat(Color(0.3, 0.31, 0.34), 0.5)
	dmi.rotation = Vector3(0, 0, PI * 0.5)
	dmi.position = Vector3(0, plate * 1.9, 0)
	root.add_child(dmi)
	var rope: MeshInstance3D = w._add_box(root, Vector3(stud * 0.06, 1.0, stud * 0.06), Vector3.ZERO,
			w._mat(Color(0.72, 0.62, 0.42), 0.8))
	rope.name = "Rope"
	rope.visible = false


static func show(w, c: Vector3i, d: Dictionary, node: Node3D) -> void:
	var rope := node.get_node_or_null("Rope") as MeshInstance3D
	if rope == null:
		return
	var h := hook(w, c)
	rope.visible = not h.is_empty()
	if not rope.visible:
		return
	# From the drum's top over the front edge down to the hook's top (node
	# frame: the device's foot centre).
	var plate: float = w._plate
	var s: Vector3i = SIDES[clampi(int(d.facing), 0, 3)]
	var top := plate * 2.7
	var bottom := float((h.top as Vector3i).y - c.y) * plate
	rope.scale = Vector3(1, maxf(top - bottom, 0.05), 1)
	rope.position = Vector3(float(s.x) * w._stud * 0.55, (top + bottom) * 0.5, float(s.z) * w._stud * 0.55)


static func readout(w, c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	out.append("travel %d course%s (RMB)" % [int(d.setting), "" if int(d.setting) == 1 else "s"])
	out.append("up %d" % int(d.get("raised", 0)))
	var h := hook(w, c)
	if h.is_empty():
		out.append("no room for its rope in front")
	elif (h.brick as Dictionary).is_empty():
		out.append("its rope rests on the ground: nothing to lift")
	else:
		out.append("hooked %d bricks" % mini(clutched(w, h.brick).size(), WINCH_LIMIT + 1))
	if str(d.get("stall", "")) != "" and str(d.stall) != "nothing hooked":
		out.append("stalled: %s" % d.stall)
	return out
