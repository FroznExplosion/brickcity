class_name WiringBore
extends RefCounted
## THE PLACER AND THE BREAKER (Docs/MineWiring.md 12, 39): stage 5b, Create's
## deployer and drill. Both are a brick facing a way, powered at their back
## or sides (not the front: what they work on), as the shooter is; each power
## turning on does ONE thing to the stud in front, at the course of their
## middle plate:
##
##   placer   9 slots (RMB, the chest screen, as a shooter's). Lays one 1x1
##            brick (a course, 3 plates) of the first block in its slots
##            into the stud in front -- a placed brick, as the builder lays
##            one (Docs/TerrainBond.md 1) -- using 3 of the stack, as the
##            builder does. Only into air with no body, part or chest in it.
##   breaker  breaks the brick in front as a pickaxe does: a placed brick
##            whole (all of its rectangle), loose sand or gravel a course of
##            its stud, the world's own ground the brick the pickaxe would
##            take (find_brick_cell). Never bedrock, a sealed puzzle's brick or
##            a part. In survival what it breaks drops as pickups; in creative
##            nothing, as the pickaxe gives nothing. RMB: its reach, 1 course
##            (its own) or 2 (its own and the one under it: on a brick a
##            piston pushes, it clears the way for that brick too).
##
## Both ride a piston's group, a turntable or a winch as any part does (the
## whole device -- slots and all -- goes along): a placer on a piston lays a
## wall behind you, a breaker on one bites the next brick at each step.
##
## The power edge arms the device; the act waits while a move is under way
## (its group's bricks are in no cell while they slide) and is made at the
## end of the tick (WiringTraps.flush), never while the tick or a check walks
## the devices. Never names MineWiring: `w` is the wiring, untyped.

const COURSE := 3
## A placer uses this much of a block's stack for a brick (the plate cells it
## fills, as the builder counts them).
const PLATES := 3
const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]

## A probe's break of the world's own ground: (cell) -> {"removed", "box_lo",
## "box_hi", "tiles"} instead of BrickTerrain's find_brick_cell + clear_runs.
static var pick_fn := Callable()


static func is_bore(item: StringName) -> bool:
	return item == &"placer" or item == &"breaker"


## The stud in front, the course of the device's middle plate (`down`
## courses lower): [lo, hi] plate cells (inclusive), one course of one stud.
static func front(c: Vector3i, d: Dictionary, down := 0) -> Array[Vector3i]:
	var n: Vector3i = c + SIDES[clampi(int(d.facing), 0, 3)]
	var y := (floori((c.y + 1) / float(COURSE)) - down) * COURSE
	return [Vector3i(n.x, y, n.z), Vector3i(n.x, y + COURSE - 1, n.z)]


## How many courses a breaker bites: 1, or 2 (its setting 1).
static func reach(d: Dictionary) -> int:
	return 2 if int(d.setting) == 1 else 1


## RMB on a breaker: its reach, 1 or 2 courses.
static func use(w, c: Vector3i, d: Dictionary) -> bool:
	if d.item != &"breaker":
		return false
	d.setting = 1 - clampi(int(d.setting), 0, 1)
	w._show_device(c)
	return true


# ---------------------------------------------------------------------------
# The tick (WiringTraps.evaluate: the power edge; WiringTraps.flush: the act)

## The power at its back or sides (`p`): turning on arms it. An armed one is
## queued for the end of the tick once no move is under way (timer 1 keeps
## the wiring ticking meanwhile).
static func evaluate(w, c: Vector3i, d: Dictionary, p: bool) -> void:
	if p and int(d.prev) == 0:
		d["armed"] = true
	if bool(d.get("armed", false)):
		if w._moves.is_empty():
			d.erase("armed")
			d.timer = 0
			w.trap_edits.append(["bore", c])
		else:
			d.timer = 1


## The queued act (WiringTraps.flush): the device may have gone since.
static func act(w, c: Vector3i) -> void:
	if not w.devices.has(c):
		return
	var d: Dictionary = w.devices[c]
	if d.item == &"placer":
		place(w, c, d)
	elif d.item == &"breaker":
		dig(w, c, d)
	elif Kinetics.is_kinetic(d.item):
		KineticMachines.act(w, c, d)     # a mechanical drill or saw (MineKinetics.md 8)
	d["acts"] = int(d.get("acts", 0)) + 1
	if w.devices.has(c):
		w._show_device(c)


# ---------------------------------------------------------------------------
# The placer

## The terrain material a block item lays: its own colour (the first).
static func block_material(id: StringName) -> int:
	var def := ItemCatalog.get_def(id)
	if str(def.get("kind", "")) != "block":
		return 0
	var cols: PackedInt32Array = def.get("colours", PackedInt32Array())
	if not cols.is_empty():
		return cols[0]
	return maxi(int(def.get("material", 0)), 0)


## The first slot with a block it can lay (PLATES of it at least), or -1.
static func first_block(d: Dictionary) -> int:
	var slots: Array = d.get("slots", [])
	for i in slots.size():
		var s: ItemStack = slots[i]
		if s != null and not s.is_empty() and s.count >= PLATES and block_material(s.id) > 0:
			return i
	return -1


## Why the stud in front cannot take a brick, or "" when it can.
static func blocked(w, lo: Vector3i, hi: Vector3i) -> String:
	for y in range(lo.y, hi.y + 1):
		var k := Vector3i(lo.x, y, lo.z)
		if w._solid(k):
			return "no room in front"
		if w._device_at(k) != null:
			return "a part in front"
	var box := AABB(Vector3(lo.x * w._stud, lo.y * w._plate, lo.z * w._stud),
			Vector3(w._stud, COURSE * w._plate, w._stud)).grow(-0.01)
	var ch = w._chests()
	if ch != null and ch.has_method("overlaps") and ch.overlaps(box):
		return "a chest in front"
	var bodies: Array = w.bodies_fn.call() if w.bodies_fn.is_valid() else []
	for p in bodies:
		var q: Vector3 = p
		if AABB(q - Vector3(0.3, 0.0, 0.3), Vector3(0.6, 1.8, 0.6)).intersects(box):
			return "someone in front"
	return ""


static func place(w, c: Vector3i, d: Dictionary) -> bool:
	var i := first_block(d)
	if i < 0:
		d["last"] = "nothing to lay (a block, %d at least)" % PLATES
		return false
	var f := front(c, d)
	var why := blocked(w, f[0], f[1])
	if why != "":
		d["last"] = why
		return false
	var s: ItemStack = d.slots[i]
	var mat := block_material(s.id)
	var res: Dictionary = w.lay_fn.call(f[0], f[1], mat)
	# One brick, as a laid block is (Docs/TerrainBond.md 1).
	w.mark_fn.call(f[0], f[1], mat)
	res["box_lo"] = f[0]
	res["box_hi"] = f[1]
	s.count -= PLATES
	if s.count <= 0:
		d.slots[i] = null
	d["laid"] = int(d.get("laid", 0)) + 1
	d["last"] = "laid %s" % String(s.id)
	w._edited(res)
	if w.host != null and w.host.has_method("world_items_changed"):
		w.host.world_items_changed()
	return true


# ---------------------------------------------------------------------------
# The breaker

## The plate cell it bites in the course `down` under its own: the first
## solid one of the course in front, middle plate first. null when that
## course in front is air.
static func bite(w, c: Vector3i, d: Dictionary, down := 0):
	var f := front(c, d, down)
	for p in [1, 0, 2]:
		var k: Vector3i = f[0] + Vector3i(0, p, 0)
		if w._solid(k):
			return k
	return null


## Power on: the brick in front broken, and with a reach of 2 the one in
## front of the course under it too. `d.last` says what happened.
static func dig(w, c: Vector3i, d: Dictionary) -> bool:
	var said: Array[String] = []
	var any := false
	for down in reach(d):
		var at = bite(w, c, d, down)
		if at == null:
			said.append("nothing in front" if down == 0 else "nothing under that")
			continue
		var why := _break(w, at, d)
		any = any or why.begins_with("broke")
		said.append(why)
	d["last"] = ", ".join(said)
	return any


## One brick broken at plate cell `k`: what happened, "broke ..." when it did.
static func _break(w, k: Vector3i, d: Dictionary) -> String:
	if w._device_at(k) != null:
		return "a part in front"     # a release brick is ground and a part: left
	var mat := int(w.solid_fn.call(k.x, k.y, k.z))
	var res := {}
	var removed := 0
	var b: Dictionary = w.brick_at(k)
	if not b.is_empty():
		# A placed brick (all of it) or a course of loose sand or gravel.
		var boxes: Array = w._boxes_of(b, Vector3i.ZERO)
		for bx in boxes:
			if PuzzleSites.box_sealed(bx[0], bx[1]):
				return "sealed by its puzzle"
		for bx in boxes:
			var one: Dictionary = w.clear_fn.call(bx[0], bx[1])
			one["box_lo"] = bx[0]
			one["box_hi"] = bx[1]
			res = w._merge(res, one)
		removed = int(res.get("changed", 0))
		mat = int(b.mat)
	else:
		res = _pick(k)
		removed = int(res.get("removed", 0))
	if removed <= 0:
		return "too hard"     # bedrock, or a sealed puzzle's brick
	if not res.has("box_lo"):
		res["box_lo"] = k
		res["box_hi"] = k
	d["broke"] = int(d.get("broke", 0)) + 1
	var id := ItemCatalog.block_item(mat)
	w._edited(res)
	if w.host != null:
		MineRain.melt(mat, res.box_lo, res.box_hi)
	if _survival(w) and w.drops != null and id != &"":
		var where := Vector3((k.x + 0.5) * w._stud, (k.y + 0.5) * w._plate, (k.z + 0.5) * w._stud)
		w.drops.spawn(ItemStack.make(id, removed), where, Vector3(randf_range(-0.6, 0.6), 1.5, randf_range(-0.6, 0.6)))
	return "broke %s x%d" % [String(id) if id != &"" else "brick", removed]


## The world's own ground: the brick the pickaxe takes from that cell, found
## from the live cells on the main thread (as MineBuilder does with
## find_on_main), cleared, a sealed puzzle's runs left.
static func _pick(k: Vector3i) -> Dictionary:
	if pick_fn.is_valid():
		return pick_fn.call(k)
	var found: Dictionary = BrickTerrain.find_brick_cell(k)
	var runs: PackedInt32Array = PuzzleSites.filter_runs(found.get("runs", PackedInt32Array()))
	if runs.is_empty():
		return {}
	return BrickTerrain.clear_runs(runs)


static func _survival(w) -> bool:
	if w.host != null and "survival" in w.host:
		return bool(w.host.survival)
	return bool(w.survival)


# ---------------------------------------------------------------------------
# Looks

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
	var turn := Node3D.new()
	turn.name = "Turn"
	turn.rotation.y = _yaw(facing)
	root.add_child(turn)
	# The front is +x in the turned frame (as the shooter's).
	if k == "placer":
		# A green-grey block, a square mouth with a brick half out of it.
		_box(turn, Vector3(stud * 0.97, plate * 2.95, stud * 0.97), Vector3(0, plate * 1.475, 0),
				w._mat(Color(0.38, 0.45, 0.4), 0.65))
		_box(turn, Vector3(0.04, plate * 2.1, stud * 0.7), Vector3(stud * 0.49, plate * 1.5, 0),
				w._mat(Color(0.06, 0.06, 0.07), 0.8))
		var g := _box(turn, Vector3(stud * 0.16, plate * 1.6, stud * 0.56), Vector3(stud * 0.5, plate * 1.5, 0),
				w._mat(Color(0.85, 0.62, 0.2), 0.5))
		g.name = "Glow"
	else:
		# A dark block, a steel bit (a four-sided point) out of its front.
		_box(turn, Vector3(stud * 0.97, plate * 2.95, stud * 0.97), Vector3(0, plate * 1.475, 0),
				w._mat(Color(0.3, 0.29, 0.3), 0.6))
		var bit := MeshInstance3D.new()
		bit.name = "Glow"
		var cone := CylinderMesh.new()
		cone.top_radius = 0.0
		cone.bottom_radius = stud * 0.3
		cone.height = stud * 0.42
		cone.radial_segments = 4
		cone.rings = 1
		bit.mesh = cone
		bit.material_override = w._mat(Color(0.7, 0.72, 0.76), 0.25)
		bit.rotation = Vector3(0, 0, -PI * 0.5)
		bit.position = Vector3(stud * 0.5 + stud * 0.18, plate * 1.5, 0)
		turn.add_child(bit)


static func show(w, d: Dictionary, node: Node3D) -> void:
	var turn := node.get_node_or_null("Turn") as Node3D
	if turn != null:
		turn.rotation.y = _yaw(int(d.facing))
	var g := node.get_node_or_null("Turn/Glow") as MeshInstance3D
	if g != null:
		w.set_glow(g, 2.5 if int(d.prev) > 0 else 0.0)


static func readout(w, c: Vector3i, d: Dictionary, power: int) -> Array[String]:
	var out: Array[String] = []
	out.append("power %d" % power)
	if d.item == &"placer":
		var n := 0
		for s in d.get("slots", []):
			if s != null and block_material((s as ItemStack).id) > 0:
				n += (s as ItemStack).count
		@warning_ignore("integer_division")
		out.append("%d bricks to lay (RMB)" % (n / PLATES))
		var f := front(c, d)
		var why := blocked(w, f[0], f[1])
		if why != "":
			out.append(why)
	else:
		out.append("reach %d course%s (RMB)" % [reach(d), "" if reach(d) == 1 else "s"])
		out.append("bites %s" % ("nothing" if bite(w, c, d) == null else "the brick in front"))
	if d.has("last"):
		out.append("last: %s" % d.last)
	return out


static func _box(parent: Node3D, size: Vector3, at: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = at
	parent.add_child(mi)
	return mi


static func _yaw(f: int) -> float:
	return WiringTraps._yaw(f)
