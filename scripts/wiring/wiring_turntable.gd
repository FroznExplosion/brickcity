class_name WiringTurns
extends RefCounted
## THE TURNTABLE (Docs/MineWiring.md 12, 37): stage 4b. A 2 x 2 device a
## brick tall that turns the placed bricks clutched on its top (and what is
## clutched on those, and the wires and devices standing on them) a quarter
## about its middle. MineWiring keeps it in DEVICES and moves the group with
## its mover (`_move` with a turn); this file gathers the group, checks where
## it would go, runs the device and draws it. Never names MineWiring: `w` is
## the wiring, untyped (two class_name scripts typing each other leak).
##
## Modes (RMB): 0 step right, 1 step left -- a quarter each time its power
## comes on; 2 swing right, 3 swing left -- a quarter while powered, back when
## the power goes. "Right" is clockwise seen from above (MineWiring.right_of).

const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
const COURSE := 3
const TURN_LIMIT := 12
## MineWiring's PUSHES_PER_TICK and MOVE_TIME (kept in step by hand).
const PUSHES_PER_TICK := 4
const MOVE_TIME := 0.2
const MODES := ["step right", "step left", "swing right", "swing left"]
const COL_BASE := Color(0.34, 0.35, 0.38)
const COL_TOP := Color(0.62, 0.64, 0.68)


static func is_turntable(item: StringName) -> bool:
	return item == &"turntable"


# ---------------------------------------------------------------------------
# The geometry of a quarter turn (t = +1 right/clockwise from above, -1 left)

## A plate cell turned a quarter about the stud corner `p` (x, z).
static func turn_cell(k: Vector3i, p: Vector2i, t: int) -> Vector3i:
	if t > 0:
		return Vector3i(p.x + p.y - k.z - 1, k.y, p.y + k.x - p.x)
	return Vector3i(p.x - p.y + k.z, k.y, p.y + p.x - k.x - 1)


## A brick's rectangle (x, z, sx, sz) turned a quarter about `p`.
static func turn_rect(r: Vector4i, p: Vector2i, t: int) -> Vector4i:
	if t > 0:
		return Vector4i(p.x + p.y - r.y - r.w, p.y + r.x - p.x, r.w, r.z)
	return Vector4i(p.x - p.y + r.y, p.y + p.x - r.x - r.z, r.w, r.z)


## A facing turned a quarter (up stays up).
static func turn_facing(f: int, t: int) -> int:
	if f < 0 or f >= SIDES.size():
		return f
	var s := SIDES[f]
	var n := Vector3i(-s.z, 0, s.x) if t > 0 else Vector3i(s.z, 0, -s.x)
	return SIDES.find(n)


## The corner a turntable at `c` turns about: the middle of its 2 x 2.
static func pivot(w, c: Vector3i) -> Vector2i:
	var d: Dictionary = w.devices[c]
	var lo := Vector2i(1 << 30, 1 << 30)
	for k: Vector3i in w.footprint(c, d.item, int(d.facing)):
		lo = Vector2i(mini(lo.x, k.x), mini(lo.y, k.z))
	return lo + Vector2i(1, 1)


## The cells over its top (where what it turns stands).
static func top_cells(w, c: Vector3i) -> Array[Vector3i]:
	var d: Dictionary = w.devices[c]
	var out: Array[Vector3i] = []
	for k: Vector3i in w.footprint(c, d.item, int(d.facing)):
		out.append(k + Vector3i(0, COURSE, 0))
	return out


# ---------------------------------------------------------------------------
# The group and where it would go

## What a turn `t` of the turntable at `c` moves: {"bricks", "cables",
## "devices"} (empty bricks: nothing on it), or {"stall": why}.
static func group(w, c: Vector3i, t: int) -> Dictionary:
	var seeds: Array = []
	var seen := {}
	for k in top_cells(w, c):
		if w._solid(k):
			var b: Dictionary = w.brick_at(k)
			if not b.is_empty() and int(b.course) * COURSE == k.y and not seen.has(b.key):
				seen[b.key] = true
				seeds.append(b)
	if seeds.is_empty():
		return {"bricks": [], "cables": [], "devices": []}
	var g: Dictionary = w.piston_group(seeds, Vector3i.ZERO, false, c, TURN_LIMIT)
	if g.has("stall"):
		return g
	var p := pivot(w, c)
	var src := {}
	for b in g.bricks:
		for k in w.brick_cells(b):
			src[k] = true
	var riding := {}
	for rc in g.cables:
		riding[rc] = true
	for dc in g.devices:
		for k in w.cells_of(dc, w.devices[dc].item, int(w.devices[dc].facing)):
			riding[k] = true
	for k in src.keys() + riding.keys():
		var to := turn_cell(k, p, t)
		if src.has(to) or riding.has(to):
			continue
		if w._solid(to):
			return {"stall": "ground in the way at %s" % w.key_of(to)}
		if w.cables.has(to) or (w._device_at(to) != null and w._device_at(to) != c) or w._in_head(to):
			return {"stall": "a device in the way at %s" % w.key_of(to)}
		if w._reserved(to):
			return {"stall": "a move under way"}
	return g


# ---------------------------------------------------------------------------
# The tick (MineWiring._evaluate, after the pistons)

static func evaluate(w) -> void:
	for c in w.devices.keys():
		if not w.devices.has(c) or not is_turntable(w.devices[c].item):
			continue
		var d: Dictionary = w.devices[c]
		var mode := clampi(int(d.setting), 0, MODES.size() - 1)
		var dir := 1 if mode % 2 == 0 else -1
		var p: bool = w.power_in(c) > 0
		var was := int(d.prev) > 0
		d.prev = 1 if p else 0
		if mode < 2:
			if p and not was:
				d["pending"] = int(d.get("pending", 0)) + dir   # one more quarter to make
		else:
			# Swing: out (one quarter `dir`) while powered, home when not.
			var want := dir if p else 0
			d["pending"] = want - int(d.get("swung", 0))
		var pend := int(d.get("pending", 0))
		if pend == 0 or w._pushes >= PUSHES_PER_TICK:
			continue
		var t := 1 if pend > 0 else -1
		var g := group(w, c, t)
		if g.has("stall"):
			d.stall = str(g.stall)
			w.last_stall = d.stall
			continue
		d.stall = ""
		if not (g.bricks as Array).is_empty():
			w._move(g, Vector3i.ZERO, t, pivot(w, c))
		d["pending"] = pend - t
		d["turns"] = posmod(int(d.get("turns", 0)) + t, 4)
		if mode >= 2:
			d["swung"] = int(d.get("swung", 0)) + t
		d.on = int(d.get("swung", 0)) != 0
		if w.devices.has(c):
			w._show_device(c)


## Still turning (a quarter to make): the wiring keeps ticking.
static func live(d: Dictionary) -> bool:
	return int(d.get("pending", 0)) != 0


## RMB: the next mode (its turning state starts again from home).
static func use(w, c: Vector3i, d: Dictionary) -> bool:
	d.setting = (int(d.setting) + 1) % MODES.size()
	d["pending"] = 0
	d["swung"] = 0
	w._show_device(c)
	return true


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
	w._add_box(root, Vector3(box.size.x * 0.98, plate * 2.2, box.size.z * 0.98), Vector3(0, plate * 1.1, 0),
			w._mat(COL_BASE, 0.55))
	var top := Node3D.new()
	top.name = "Top"
	top.position = Vector3(0, plate * 2.2, 0)
	root.add_child(top)
	var disc := CylinderMesh.new()
	disc.top_radius = stud * 0.95
	disc.bottom_radius = stud * 0.95
	disc.height = plate * 0.78
	disc.radial_segments = 24
	var dmi := MeshInstance3D.new()
	dmi.mesh = disc
	dmi.material_override = w._mat(COL_TOP, 0.4)
	dmi.position = Vector3(0, plate * 0.39, 0)
	top.add_child(dmi)
	# An arrow on the disc: which way it last turned to.
	w._add_box(top, Vector3(stud * 0.9, plate * 0.12, stud * 0.14), Vector3(stud * 0.3, plate * 0.82, 0),
			w._mat(Color(0.85, 0.2, 0.15), 0.4))


static func show(_w, _c: Vector3i, d: Dictionary, node: Node3D) -> void:
	var top := node.get_node_or_null("Top") as Node3D
	if top == null:
		return
	var to := -float(int(d.get("turns", 0))) * PI * 0.5
	if node.is_inside_tree() and not is_equal_approx(fposmod(top.rotation.y - to, TAU), 0.0):
		var tw := node.create_tween()
		tw.tween_property(top, "rotation:y", to, MOVE_TIME)
	else:
		top.rotation.y = to


static func readout(_w, _c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	out.append("mode %s (RMB)" % MODES[clampi(int(d.setting), 0, MODES.size() - 1)])
	out.append("turned %d quarter%s" % [int(d.get("turns", 0)), "" if int(d.get("turns", 0)) == 1 else "s"])
	if str(d.get("stall", "")) != "":
		out.append("stalled: %s" % d.stall)
	return out
