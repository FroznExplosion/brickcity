class_name WiringPipes
extends RefCounted
## HYDRAULICS, part a (Docs/MineWiring.md 11, 32): the pipe nets' pressure
## and the parts that make, join and read it. Static, called from small hooks
## in MineWiring (`w`, untyped, as the traps kit does).
##
##   pipe             a cable cell that is also in `w.pipes`: a hose tile that
##                    joins only pipes. Its net's level is PRESSURE, 0-15.
##   intake           a brick: the still water standing over it, in whole
##                    bricks (15 at most). Sources, running and falling water
##                    give 0 -- only finite water has pressure (11.2).
##   valve            a brick: open while powered (or by hand, RMB), it joins
##                    the pipe nets at its sides; shut, they are apart.
##   pressure sensor  a brick: the pressure at its sides as a wire level, out
##                    of every side (hydraulic to electric).
## Part b (Docs/MineWiring.md 33):
##   pump             a brick: powered by a wire, with STILL water touching
##                    it, it gives full pressure (15) to the pipes beside it,
##                    whatever the head (electric to hydraulic). Next to a
##                    source it does nothing.
##   hydraulic piston a piston (MineWiring's) driven by the pipe pressure at
##                    its sides but the front; it pushes a brick a level.

const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
const LEVEL := 15
const COURSE := 3
## BrickFluid's units are half tiles: a course of water is 6.
const COURSE_UNITS := 6
## How often an intake reads the water again (ticks).
const READ_EVERY := 5

const KINDS := {&"intake": "intake", &"valve": "valve", &"pressure_sensor": "psensor", &"pump": "pump"}

const COL_BODY := Color(0.36, 0.4, 0.46)
const COL_WATER := Color(0.25, 0.6, 1.0)

## A probe's water: (course cell) -> BrickFluid.cell_info's shape.
static var fluid_fn := Callable()


static func kind(item: StringName) -> String:
	return str(KINDS.get(item, ""))


static func is_part(item: StringName) -> bool:
	return KINDS.has(item)


# ---------------------------------------------------------------------------
# Reading the water

static func _info(w, cell: Vector3i) -> Dictionary:
	if fluid_fn.is_valid():
		return fluid_fn.call(cell)
	if w.host == null:
		return {}
	return BrickFluid.cell_info(cell)


## The pressure at an intake standing at plate cell `c`: the still water over
## it in whole bricks, from its own course up to the first course that is not
## full (that one's water counts too), at most LEVEL. 0 if the water in its
## course is a source, running or falling: only finite water has pressure.
static func head(w, c: Vector3i) -> int:
	var cell := Vector3i(c.x, floori(c.y / float(COURSE)), c.z)
	var units := 0
	for i in LEVEL + 1:
		var info := _info(w, cell + Vector3i(0, i, 0))
		if int(info.get("fluid", 0)) != BrickFluid.WATER or int(info.get("kind", -1)) != BrickFluid.STILL:
			break
		var u := int(info.get("units", 0))
		units += u
		if u < int(info.get("capacity", COURSE)) * 2:
			break   # the surface
	@warning_ignore("integer_division")
	return mini(units / COURSE_UNITS, LEVEL)


# ---------------------------------------------------------------------------
# The tick (MineWiring._evaluate, after the sensors, before the wire nets)

## Intakes read, valves turn from their power, the pipe nets' pressures over
## the open valves, then the pressure sensors.
static func evaluate(w) -> void:
	var intakes: Array[Vector3i] = []
	var valves: Array[Vector3i] = []
	var sensors: Array[Vector3i] = []
	for c in w.devices:
		match kind(w.devices[c].item):
			"intake", "pump": intakes.append(c)   # both make pressure
			"valve": valves.append(c)
			"psensor": sensors.append(c)
	var lv := {}
	for id in w.nets:
		if bool(w.nets[id].get("pipe", false)):
			lv[id] = 0
	if intakes.is_empty() and valves.is_empty() and sensors.is_empty() and lv.is_empty():
		return
	# 1. Intakes: the water read again every READ_EVERY ticks (their timer
	# never reaches 0 between, so the wiring keeps ticking while one is there).
	for c in intakes:
		var d: Dictionary = w.devices[c]
		var pump := kind(d.item) == "pump"
		d.timer = int(d.timer) - 1
		if int(d.timer) <= 0:
			d.timer = READ_EVERY
			if pump:
				d["wet"] = touches_still(w, c)
			else:
				var p := head(w, c)
				if p != int(d.out):
					d.out = p
					w._show_device(c)
		if pump:
			# Powered (the tick before's wires, as a valve) and wet: 15.
			var on: bool = w.power_in(c) > 0
			var p := LEVEL if on and bool(d.get("wet", false)) else 0
			if on != bool(d.on) or p != int(d.out):
				d.on = on
				d.out = p
				w._show_device(c)
		for s in SIDES:
			for id in w.side_nets(c, s, true):
				lv[id] = maxi(int(lv.get(id, 0)), int(d.out))
	# 2. Valves: power turning on opens, turning off shuts; RMB in between.
	for c in valves:
		var d: Dictionary = w.devices[c]
		var p: bool = w.power_in(c) > 0
		if p != (int(d.prev) > 0):
			d.prev = 1 if p else 0
			if bool(d.on) != p:
				d.on = p
				w._show_device(c)
	# 3. Open valves join the nets at their sides (and intakes beside them):
	# each joined set takes its highest pressure.
	var parent := {}
	var extra := {}
	for c in valves:
		var d: Dictionary = w.devices[c]
		if not bool(d.on):
			continue
		var ids := []
		for s in SIDES:
			for id in w.side_nets(c, s, true):
				if not ids.has(id):
					ids.append(id)
		if ids.is_empty():
			continue
		var r0: int = _find(parent, ids[0])
		for k in range(1, ids.size()):
			var rk: int = _find(parent, ids[k])
			if rk != r0:
				parent[rk] = r0
				extra[r0] = maxi(int(extra.get(r0, 0)), int(extra.get(rk, 0)))
		extra[r0] = maxi(int(extra.get(r0, 0)), intake_beside(w, c))
	if not parent.is_empty() or not extra.is_empty():
		var top := {}
		for id in lv:
			var r: int = _find(parent, id)
			top[r] = maxi(int(top.get(r, 0)), int(lv[id]))
		for r in extra:
			var rr: int = _find(parent, r)
			top[rr] = maxi(int(top.get(rr, 0)), int(extra[r]))
		for id in lv:
			lv[id] = int(top.get(_find(parent, id), 0))
	var moved := false
	for id in lv:
		if int(w.nets[id].level) != int(lv[id]):
			w.nets[id].level = lv[id]
			w._draw_dirty = true
			moved = true
	if moved:
		for c in valves:
			w._show_device(c)   # its window glows with the pressure through it
	# 4. Pressure sensors: the highest pressure at their sides.
	for c in sensors:
		var d: Dictionary = w.devices[c]
		var p := intake_beside(w, c)
		for s in SIDES:
			for id in w.side_nets(c, s, true):
				p = maxi(p, int(lv.get(id, 0)))
		if p != int(d.out):
			d.out = p
			w._show_device(c)


static func _find(parent: Dictionary, id: int) -> int:
	var r := id
	while parent.has(r):
		r = parent[r]
	return r


## The highest pressure of an intake or a pump standing right beside device
## `c` (not at its side `skip`).
static func intake_beside(w, c: Vector3i, skip := Vector3i.ZERO) -> int:
	var p := 0
	for s in SIDES:
		if s == skip:
			continue
		for n in w.side_devices(c, s):
			var k := kind(w.devices[n].item)
			if k == "intake" or k == "pump":
				p = maxi(p, int(w.devices[n].out))
	return p


## Is STILL water touching a pump at plate cell `c`: in its own course, the
## courses beside it or the one over it? Source, running or falling water
## does not count (only finite water has pressure).
static func touches_still(w, c: Vector3i) -> bool:
	var cell := Vector3i(c.x, floori(c.y / float(COURSE)), c.z)
	for o in [Vector3i.ZERO, Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1), Vector3i(0, 1, 0)]:
		var info := _info(w, cell + o)
		if int(info.get("fluid", 0)) == BrickFluid.WATER and int(info.get("kind", -1)) == BrickFluid.STILL \
				and int(info.get("units", 0)) > 0:
			return true
	return false


## A hydraulic piston's pressure: the pipe nets at its sides but its front
## (its head's), and an intake or a pump right beside it there.
static func piston_pressure(w, c: Vector3i, f: int) -> int:
	var front: Vector3i = SIDES[f] if f < 4 else Vector3i(0, 1, 0)
	var p := intake_beside(w, c, front)
	for s in SIDES:
		if s == front:
			continue
		for id in w.side_nets(c, s, true):
			p = maxi(p, int(w.nets[id].level))
	return p


## The pressure a part sits in: the highest of the pipe nets at its sides.
static func pressure_at(w, c: Vector3i) -> int:
	var p := 0
	for s in SIDES:
		for id in w.side_nets(c, s, true):
			p = maxi(p, int(w.nets[id].level))
	return p


# ---------------------------------------------------------------------------
# Looks

static func build(w, root: Node3D, k: String, _box: AABB) -> void:
	var stud: float = w._stud
	var plate: float = w._plate
	var body := StaticBody3D.new()
	body.collision_layer = Layers.WORLD
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(stud, plate * COURSE, stud)
	shape.shape = bs
	shape.position = Vector3(0, plate * COURSE * 0.5, 0)
	body.add_child(shape)
	root.add_child(body)
	var metal: StandardMaterial3D = w._mat(COL_BODY, 0.45)
	var water: StandardMaterial3D = w._mat(COL_WATER, 0.2)
	water.emission_enabled = true
	water.emission = COL_WATER
	water.emission_energy_multiplier = 0.0
	match k:
		"intake":
			# A grate box: a dark body, a grille on top that lets the water in.
			w._add_box(root, Vector3(stud * 0.96, plate * 2.6, stud * 0.96), Vector3(0, plate * 1.3, 0), metal)
			for i in 3:
				w._add_box(root, Vector3(stud * 0.9, plate * 0.3, stud * 0.12),
						Vector3(0, plate * 2.75, (i - 1) * stud * 0.3), w._mat(Color(0.2, 0.22, 0.25), 0.5))
			var g: MeshInstance3D = w._add_box(root, Vector3(stud * 0.7, plate * 0.12, stud * 0.7), Vector3(0, plate * 2.62, 0), water)
			g.name = "Glow"
		"valve":
			# A pipe body with a wheel on top that turns a quarter open.
			w._add_box(root, Vector3(stud * 0.96, plate * 2.2, stud * 0.96), Vector3(0, plate * 1.1, 0), metal)
			var g: MeshInstance3D = w._add_box(root, Vector3(stud * 1.0, plate * 0.5, stud * 0.3), Vector3(0, plate * 1.1, 0), water)
			g.name = "Glow"
			var pivot := Node3D.new()
			pivot.name = "Wheel"
			pivot.position = Vector3(0, plate * 2.2, 0)
			root.add_child(pivot)
			var red: StandardMaterial3D = w._mat(Color(0.75, 0.12, 0.1), 0.4)
			w._add_box(pivot, Vector3(stud * 0.12, plate * 0.6, stud * 0.12), Vector3(0, plate * 0.3, 0), red)
			w._add_box(pivot, Vector3(stud * 0.8, plate * 0.18, stud * 0.14), Vector3(0, plate * 0.65, 0), red)
		"pump":
			# A body, a motor drum on top that turns while it pumps, a window.
			w._add_box(root, Vector3(stud * 0.96, plate * 2.0, stud * 0.96), Vector3(0, plate * 1.0, 0), metal)
			var g: MeshInstance3D = w._add_box(root, Vector3(stud * 1.0, plate * 0.4, stud * 0.5), Vector3(0, plate * 1.0, 0), water)
			g.name = "Glow"
			var drum := Node3D.new()
			drum.name = "Drum"
			drum.position = Vector3(0, plate * 2.0, 0)
			root.add_child(drum)
			w._add_box(drum, Vector3(stud * 0.7, plate * 0.9, stud * 0.7), Vector3(0, plate * 0.45, 0), w._mat(Color(0.55, 0.42, 0.22), 0.5))
			w._add_box(drum, Vector3(stud * 0.78, plate * 0.25, stud * 0.12), Vector3(0, plate * 0.95, 0), w._mat(Color(0.2, 0.2, 0.22), 0.5))
		"psensor":
			# A gauge: a body with a dial face and a needle.
			w._add_box(root, Vector3(stud * 0.96, plate * 2.9, stud * 0.96), Vector3(0, plate * 1.45, 0), metal)
			var g: MeshInstance3D = w._add_box(root, Vector3(stud * 0.62, plate * 0.1, stud * 0.62), Vector3(0, plate * 2.92, 0), water)
			g.name = "Glow"
			var pivot := Node3D.new()
			pivot.name = "Needle"
			pivot.position = Vector3(0, plate * 3.0, 0)
			root.add_child(pivot)
			w._add_box(pivot, Vector3(stud * 0.05, plate * 0.08, stud * 0.26), Vector3(0, 0, stud * 0.12),
					w._mat(Color(0.9, 0.9, 0.9), 0.4))


static func show(w, c: Vector3i, d: Dictionary, node: Node3D) -> void:
	var k := kind(d.item)
	var p := int(d.out)
	if k == "valve":
		p = pressure_at(w, c) if bool(d.on) else 0
		var wheel := node.get_node_or_null("Wheel") as Node3D
		if wheel != null:
			wheel.rotation = Vector3(0, PI * 0.5 if bool(d.on) else 0.0, 0)
	if k == "pump":
		var drum := node.get_node_or_null("Drum") as Node3D
		if drum != null:
			drum.rotation = Vector3(0, PI * 0.25 if p > 0 else 0.0, 0)
	if k == "psensor":
		var needle := node.get_node_or_null("Needle") as Node3D
		if needle != null:
			needle.rotation = Vector3(0, -PI * 0.75 + PI * 1.5 * float(p) / LEVEL, 0)
	var g := node.get_node_or_null("Glow") as MeshInstance3D
	if g != null:
		w.set_glow(g, 3.0 * float(p) / LEVEL)


static func readout(w, c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	match kind(d.item):
		"intake":
			out.append("pressure %d (still water over it, in bricks)" % int(d.out))
		"valve":
			out.append("open" if bool(d.on) else "shut")
			out.append("power %d" % w.power_in(c))
			out.append("pressure %d" % pressure_at(w, c))
		"psensor":
			out.append("reads pressure %d" % int(d.out))
		"pump":
			out.append("powered" if bool(d.on) else "no power")
			out.append("still water touching it" if bool(d.get("wet", false)) else "no still water touching it")
			out.append("gives %d" % int(d.out))
	return out
