class_name WiringCharge
extends RefCounted
## The charge brick: stage 5c step 4 (Docs/MineWiring.md 40.2, 41.4). Never
## names MineWiring: `w` is the wiring, untyped.
##
## A brick of explosive (1 stud, a brick tall). Powered (any side), it goes
## off at the end of the tick: the grenade's blast (`Grenade.blast`: bodies
## hurt by distance, a bang the creatures hear, guns lying near thrown) and a
## hole in the bricks BRICKS_RADIUS round it (the mine world's `blast`, which
## also takes the chests and parts in reach). Shot, or caught in another
## blast, it is ARMED instead of broken and goes off CHAIN_TICKS later -- so a
## row of charges goes off one after another, a tick apart.

const CHAIN_TICKS := 1
const DAMAGE_MELEES := 3.0
const BRICKS_RADIUS := 1.6

## A probe's blast: (w, at Vector3 terrain frame) -> void, instead of the
## grenade's and the mine world's.
static var blast_fn := Callable()


static func is_charge(item: StringName) -> bool:
	return item == &"charge_brick"


## Shot or blasted: armed, goes off CHAIN_TICKS later (already armed: left).
static func arm(w, c: Vector3i) -> void:
	if not w.devices.has(c):
		return
	var d: Dictionary = w.devices[c]
	if bool(d.get("armed", false)):
		return
	d["armed"] = true
	d.timer = CHAIN_TICKS
	w._show_device(c)
	w._logic_dirty = true


## The tick (MineWiring._evaluate): powered or its fuse burnt down, it is
## queued to go off at the end of the tick (WiringTraps.flush).
static func evaluate(w) -> void:
	for c in w.devices.keys():
		if not w.devices.has(c) or not is_charge(w.devices[c].item):
			continue
		var d: Dictionary = w.devices[c]
		if bool(d.get("going", false)):
			continue
		var go := false
		if bool(d.get("armed", false)):
			d.timer = int(d.timer) - 1
			go = int(d.timer) <= 0
		elif w.power_in(c) > 0:
			go = true
		if go:
			d["going"] = true
			w.trap_edits.append(["charge", c])


## It goes off (WiringTraps.flush): taken away first, then the blast at its
## middle.
static func go_off(w, c: Vector3i) -> void:
	if not w.devices.has(c):
		return
	var at: Vector3 = w.device_box(c).get_center()
	WiringDungeon.spend(w, c)   # a trap room's charge comes back (section 46)
	w.remove_device(c, false)
	w.charges_gone += 1
	if blast_fn.is_valid():
		blast_fn.call(w, at)
		return
	var host = w.host
	if host == null:
		return
	var g: Vector3 = w.to_global(at)
	if host.get("kit") != null and host.kit.services != null:
		Grenade.blast(host.kit.services, g, null, CombatScale.melee(1) * DAMAGE_MELEES, Grenade.RADIUS)
	if host.has_method("blast"):
		host.blast(g, BRICKS_RADIUS)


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
	w._add_box(root, Vector3(stud * 0.97, plate * 2.95, stud * 0.97), Vector3(0, plate * 1.475, 0),
			w._mat(Color(0.7, 0.16, 0.12), 0.7))
	for y in [0.7, 2.25]:
		w._add_box(root, Vector3(stud * 1.0, plate * 0.3, stud * 1.0), Vector3(0, plate * y, 0),
				w._mat(Color(0.12, 0.11, 0.1), 0.8))
	var cap: MeshInstance3D = w._add_box(root, Vector3(stud * 0.3, plate * 0.4, stud * 0.3), Vector3(0, plate * 3.15, 0),
			w._mat(Color(0.95, 0.8, 0.3), 0.4))
	cap.name = "Glow"


static func show(w, d: Dictionary, node: Node3D) -> void:
	var g := node.get_node_or_null("Glow") as MeshInstance3D
	if g != null:
		w.set_glow(g, 4.0 if bool(d.get("armed", false)) else 0.0)


static func readout(w, c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if not is_charge(d.item):
		return out
	out.append("ARMED" if bool(d.get("armed", false)) else "safe until powered, shot or blasted")
	out.append("power %d" % w.power_in(c))
	return out
