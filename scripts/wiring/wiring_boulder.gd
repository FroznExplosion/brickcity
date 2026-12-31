class_name WiringBoulder
extends RigidBody3D
## The rolling boulder (Docs/MineWiring.md 40.3, 42.7). The part is a round
## brick standing on something (`boulder`, 2 x 2 studs, 6 plates). Powered
## (any side), or left with nothing under it (a release brick let go, the
## ground dug out), it is LET GO: the part is taken away and this ball rolls
## in its place -- a physics body nudged along its facing, down any slope.
## Rolling, it hurts a body it meets by its speed (`hit_melees`), breaks the
## brick it hits hard (BREAK_SPEED, BREAKS a roll at most), and once it has
## been still a while (or after LIFE s) it stops as an item to pick up.
## The part's side lives in the static functions (`w` is the wiring,
## untyped: never names MineWiring).

const RADIUS := 0.38
const MASS := 120.0
const NUDGE := 1.6
const HURT_SPEED := 1.5
const BREAK_SPEED := 4.5
const BREAKS := 4
const STILL_SPEED := 0.15
const STILL_SECONDS := 1.5
const LIFE := 25.0
const HURT_EVERY := 0.5

var wiring = null    # the MineWiring (untyped)
var age := 0.0
var still := 0.0
var broke := 0
var hurts := 0
var _next_hurt := 0.0


static func is_boulder(item: StringName) -> bool:
	return item == &"boulder"


## Damage (melee hits) for a hit at `speed` m/s: none under HURT_SPEED.
static func hit_melees(speed: float) -> float:
	if speed < HURT_SPEED:
		return 0.0
	return clampf(speed * 0.15, 0.2, 1.5)


## Is it let go: powered, or nothing under its middle.
static func loose(w, c: Vector3i) -> bool:
	if w.power_in(c) > 0:
		return true
	for b in w.footprint(c, &"boulder", 0):
		if w._solid(b + Vector3i.DOWN):
			return false
		var o = w._device_at(b + Vector3i.DOWN)
		if o != null and o != c:
			return false
	return true


static func evaluate(w) -> void:
	for c in w.devices.keys():
		if not w.devices.has(c) or not is_boulder(w.devices[c].item):
			continue
		if loose(w, c):
			let_go(w, c)


## The part taken away, the ball rolling from where it stood.
static func let_go(w, c: Vector3i) -> void:
	var d: Dictionary = w.devices[c]
	var box: AABB = w.device_box(c)
	var dir := Vector3(WiringTraps.SIDES[clampi(int(d.facing), 0, 3)])
	WiringDungeon.spend(w, c)   # a trap room's boulder comes back (section 46)
	w.remove_device(c, false)
	w.boulders_rolled += 1
	if not (w as Node).is_inside_tree() or w.host == null:
		return     # a probe: the part's rules only
	var b := WiringBoulder.new()
	b.wiring = w
	b.mass = MASS
	b.collision_layer = Layers.WORLD
	b.collision_mask = Layers.WORLD | Layers.STRUCTURE
	b.contact_monitor = true
	b.max_contacts_reported = 4
	var shape := CollisionShape3D.new()
	var sp := SphereShape3D.new()
	sp.radius = RADIUS
	shape.shape = sp
	b.add_child(shape)
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = RADIUS
	sm.height = RADIUS * 2.0
	mi.mesh = sm
	mi.material_override = w._mat(Color(0.5, 0.47, 0.43), 0.85)
	b.add_child(mi)
	(w as Node).add_child(b)
	b.position = box.get_center()
	b.linear_velocity = (w as Node3D).global_transform.basis * (dir * NUDGE)


func _physics_process(delta: float) -> void:
	age += delta
	var v := linear_velocity.length()
	still = still + delta if v < STILL_SPEED else 0.0
	if still > STILL_SECONDS or age > LIFE or wiring == null or not is_instance_valid(wiring):
		_settle()
		return
	# Hurting: bodies within its reach, by its speed.
	var m := hit_melees(v)
	if m > 0.0 and age >= _next_hurt:
		var at: Vector3 = position
		var box := AABB(at - Vector3.ONE * (RADIUS + 0.1), Vector3.ONE * (RADIUS + 0.1) * 2.0)
		var n := WiringFloor.hurt(wiring, box, m, true)
		if n > 0:
			hurts += n
			_next_hurt = age + HURT_EVERY
	# Breaking: a brick hit hard.
	if v >= BREAK_SPEED and broke < BREAKS and get_contact_count() > 0:
		var host = wiring.host
		if host != null and host.has_method("terrain_edited"):
			var ldir: Vector3 = ((wiring as Node3D).global_transform.basis.inverse() * linear_velocity).normalized()
			var p: Vector3 = position + ldir * (RADIUS + 0.05)
			var res: Dictionary = BrickTerrain.break_brick(p, -ldir)
			if not (res.get("tiles", PackedInt32Array()) as PackedInt32Array).is_empty():
				broke += 1
				host.terrain_edited(res)


## Still (or old): an item where it lies, the ball gone.
func _settle() -> void:
	if wiring != null and is_instance_valid(wiring) and wiring.drops != null:
		wiring.drops.spawn(ItemStack.make(&"boulder", 1), position)
	queue_free()


static func build(w, root: Node3D, box: AABB) -> void:
	var body := StaticBody3D.new()
	body.name = "Body"
	body.collision_layer = Layers.WORLD
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var sp := SphereShape3D.new()
	sp.radius = RADIUS
	shape.shape = sp
	shape.position = Vector3(0, box.size.y * 0.5, 0)
	body.add_child(shape)
	root.add_child(body)
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = RADIUS
	sm.height = RADIUS * 2.0
	mi.mesh = sm
	mi.material_override = w._mat(Color(0.5, 0.47, 0.43), 0.85)
	mi.position = Vector3(0, box.size.y * 0.5, 0)
	root.add_child(mi)


static func readout(w, _c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if not is_boulder(d.item):
		return out
	out.append("waiting -- power it, or take what holds it up, and it rolls %s" % w.facing_name(int(d.facing)))
	return out
