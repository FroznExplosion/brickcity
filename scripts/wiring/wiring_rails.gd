class_name WiringRails
extends RefCounted
## Rails (Docs/MineWiring.md 43.3, 45): stage M1. A rail is a part a plate
## thick on top of a brick (the device `rail`), one brick wide. It joins the
## rails beside it (the four sides, its own level): its shape -- straight or a
## curve -- comes from them. The cart (WiringCart) runs on them from rail to
## rail. Never names MineWiring: `w` is the wiring, untyped.

const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]


## M3's rails (section 45.3), each a rail as well: a booster pushes a cart
## on while powered and brakes it while not; a switch turns a cart at its
## junction while powered (straight on while not); a detector gives 15 out
## of every side while a cart is on it; a stop holds a cart until powered.
const KINDS := [&"rail", &"booster_rail", &"switch_rail", &"detector_rail", &"stop_rail"]
const BOOST_SPEED := 6.0
const BOOST_ACCEL := 6.0
const BOOST_BRAKE := 4.0
const STOP_RELEASE := 1.5
const TINTS := {&"rail": Color(0.45, 0.32, 0.2), &"booster_rail": Color(0.85, 0.65, 0.15),
		&"switch_rail": Color(0.25, 0.6, 0.3), &"detector_rail": Color(0.25, 0.45, 0.8), &"stop_rail": Color(0.75, 0.15, 0.12)}


static func is_rail(item: StringName) -> bool:
	return KINDS.has(item)


## Which rail is at `c` (its item), or &"".
static func kind_at(w, c: Vector3i) -> StringName:
	return w.devices[c].item if rail_at(w, c) else &""


static func powered(w, c: Vector3i) -> bool:
	return w.power_in(c) > 0


static func rail_at(w, c: Vector3i) -> bool:
	var o = w._device_at(c)
	return o != null and o == c and w.devices.has(o) and is_rail(w.devices[o].item)


const UP := Vector3i(0, 3, 0)


## The steps from `c` to the rails it joins: a side (a rail beside it at its
## level), or a side a course up or down (a slope, M2: the rail on the next
## stud's brick one course higher or lower).
static func links(w, c: Vector3i) -> Array[Vector3i]:
	var out: Array[Vector3i] = []
	for s in SIDES:
		if rail_at(w, c + s):
			out.append(s)
		elif rail_at(w, c + s + UP):
			out.append(s + UP)
		elif rail_at(w, c + s - UP):
			out.append(s - UP)
	return out


static func flat(v: Vector3i) -> Vector3i:
	return Vector3i(v.x, 0, v.z)


## Its shape's two ends (for the look): two opposite sides (straight), two
## at right angles (a curve); one link: straight through it; none: along x.
static func shape(w, c: Vector3i) -> Array[Vector3i]:
	var l := links(w, c)
	if l.size() >= 2:
		# Straight through when it can be (a junction prefers going on).
		for a in l:
			for b in l:
				if flat(b) == -flat(a):
					return [a, b]
		return [l[0], l[1]]
	if l.size() == 1:
		return [l[0], -flat(l[0])]
	return [SIDES[0], SIDES[1]]


## Where a cart on rail `c` going `dir` goes next (a step: a side, maybe a
## course up or down): straight on if a rail is ahead (level or a slope),
## else round the curve (a rail at one side, not behind), else ZERO (the end).
static func next_dir(w, c: Vector3i, dir: Vector3i) -> Vector3i:
	var h := flat(dir)
	var l := links(w, c)
	if kind_at(w, c) == &"switch_rail" and powered(w, c):
		# A powered switch: the turn first.
		for s in l:
			if flat(s) != h and flat(s) != -h:
				return s
	for s in l:
		if flat(s) == h:
			return s
	for s in l:
		if flat(s) != -h:
			return s
	return Vector3i.ZERO


## The middle of a rail's top (terrain frame): where a cart's wheels are.
static func middle(w, c: Vector3i) -> Vector3:
	return Vector3((c.x + 0.5) * w._stud, (c.y + 1) * w._plate, (c.z + 0.5) * w._stud)


static func build(w, root: Node3D, _box: AABB) -> void:
	var stud: float = w._stud
	var plate: float = w._plate
	var r := Node3D.new()
	r.name = "Rail"
	root.add_child(r)
	# Sleepers under, two steel bars along x (turned by `show`).
	var wood: StandardMaterial3D = w._mat(Color(0.45, 0.32, 0.2), 0.8)
	var steel: StandardMaterial3D = w._mat(Color(0.62, 0.63, 0.66), 0.3)
	for i in 3:
		var sl: MeshInstance3D = w._add_box(r, Vector3(stud * 0.2, plate * 0.4, stud * 0.95), Vector3((i - 1) * stud * 0.33, plate * 0.2, 0),
				w._mat(Color(0.45, 0.32, 0.2), 0.8))
		sl.name = "S%d" % i
	var bars := Node3D.new()
	bars.name = "Bars"
	r.add_child(bars)
	for sz in [-1, 1]:
		w._add_box(bars, Vector3(stud * 1.0, plate * 0.3, stud * 0.08), Vector3(0, plate * 0.55, sz * stud * 0.28), steel)
	# A ramp: bars rising a course over the stud toward +x (turned by `show`).
	var ramp := Node3D.new()
	ramp.name = "Ramp"
	r.add_child(ramp)
	var rise := plate * 3.0
	var tilt := Node3D.new()
	tilt.rotation.z = atan2(rise, stud)
	tilt.position = Vector3(0, plate * 0.55 + rise * 0.5, 0)
	ramp.add_child(tilt)
	for sz in [-1, 1]:
		w._add_box(tilt, Vector3(sqrt(stud * stud + rise * rise), plate * 0.3, stud * 0.08), Vector3(0, 0, sz * stud * 0.28), steel)
	var curve := Node3D.new()
	curve.name = "Curve"
	r.add_child(curve)
	# A curve: two half bars meeting at the middle (from +x and from +z).
	for sz in [-1, 1]:
		w._add_box(curve, Vector3(stud * 0.55, plate * 0.3, stud * 0.08), Vector3(stud * 0.22, plate * 0.55, sz * stud * 0.28), steel)
		w._add_box(curve, Vector3(stud * 0.08, plate * 0.3, stud * 0.55), Vector3(sz * stud * 0.28, plate * 0.55, stud * 0.22), steel)


## Its look from its neighbours: straight along x or z, or a curve turned to
## join its two ends. M3's rails are told by their sleepers' colour, which
## glows while powered (a detector: while a cart is on it).
static func show(w, c: Vector3i, node: Node3D) -> void:
	var r := node.get_node_or_null("Rail") as Node3D
	if r == null:
		return
	var it: StringName = w.devices[c].item if w.devices.has(c) else &"rail"
	var lit: bool = bool(w.devices[c].on) if w.devices.has(c) else false
	for i in 3:
		var sl := r.get_node_or_null("S%d" % i) as MeshInstance3D
		if sl != null:
			w.set_colour(sl, TINTS.get(it, TINTS[&"rail"]))
			w.set_glow(sl, 2.0 if lit and it != &"rail" else 0.0)
	var sh := shape(w, c)
	var up_to := Vector3i.ZERO
	for e in sh:
		if e.y > 0:
			up_to = flat(e)
	var straight: bool = flat(sh[0]) == -flat(sh[1])
	(r.get_node("Ramp") as Node3D).visible = up_to != Vector3i.ZERO
	(r.get_node("Bars") as Node3D).visible = straight and up_to == Vector3i.ZERO
	(r.get_node("Curve") as Node3D).visible = not straight
	if up_to != Vector3i.ZERO:
		r.rotation.y = atan2(-float(up_to.z), float(up_to.x))
	elif straight:
		r.rotation.y = 0.0 if sh[0].x != 0 else PI * 0.5
	else:
		# The curve's look joins +x and +z: turn it so it joins sh[0] and sh[1].
		var a: Vector3i = flat(sh[0])
		var b: Vector3i = flat(sh[1])
		var sx := a.x if a.x != 0 else b.x
		var sz := a.z if a.z != 0 else b.z
		r.rotation.y = 0.0 if sx > 0 and sz > 0 else (PI * 0.5 if sx > 0 and sz < 0 else (PI if sx < 0 and sz < 0 else -PI * 0.5))


## A rail laid or taken: the rails beside it (and a course up or down)
## change their shape.
static func reshape_round(w, c: Vector3i) -> void:
	for s in SIDES:
		for k in [c + s, c + s + UP, c + s - UP]:
			if rail_at(w, k):
				w._show_device(k)


static func readout(w, c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if not is_rail(d.item):
		return out
	var l := links(w, c)
	out.append("joined %d way%s" % [l.size(), "" if l.size() == 1 else "s"])
	match d.item:
		&"booster_rail":
			out.append("pushing carts on" if powered(w, c) else "braking carts (unpowered)")
		&"switch_rail":
			out.append("turning carts" if powered(w, c) else "straight on (unpowered)")
		&"detector_rail":
			out.append("a cart on it" if int(d.out) > 0 else "no cart on it")
		&"stop_rail":
			out.append("letting carts go" if powered(w, c) else "holding carts")
	return out


## The tick (MineWiring._evaluate): the powered look of M3's rails; detectors
## give 15 while a cart is on them (its rail, or the next once past halfway).
static func evaluate(w) -> void:
	var on_rails := {}
	for k in w.carts:
		if is_instance_valid(k):
			on_rails[k.cell if k.t < 0.5 else k.cell + k.dir] = true
	for c in w.devices.keys():
		if not w.devices.has(c):
			continue
		var d: Dictionary = w.devices[c]
		if not is_rail(d.item) or d.item == &"rail":
			continue
		var lit := on_rails.has(c) if d.item == &"detector_rail" else powered(w, c)
		if d.item == &"detector_rail":
			var o := 15 if lit else 0
			if o != int(d.out):
				d.out = o
		if lit != bool(d.on):
			d.on = lit
			w._show_device(c)
