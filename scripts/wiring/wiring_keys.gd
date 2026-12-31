class_name WiringKeys
extends RefCounted
## Keys, the keyhole brick and the item detector: stage 5c step 2
## (Docs/MineWiring.md 40.2, 41.2). Never names MineWiring: `w` is the
## wiring, untyped.
##
##   keys           eight items, `key_red` .. `key_purple`: the antenna
##                  colours of the wireless (WiringLinks.COLOUR_NAMES).
##   keyhole brick  a brick with a coloured ring (its colour: shift + RMB
##                  steps it). RMB with a key of its colour in hand puts the
##                  key in: 15 out of every side while it is there; RMB again
##                  takes it back out. A key of another colour does not fit.
##                  Taken or broken, its key falls out.
##   item detector  faces a chest, shooter, dropper or placer: 15 out of every
##                  side while that holds the item it is set to (RMB with the
##                  item in hand sets it, RMB with an empty hand clears it);
##                  with no item set, a level by how full it is (0-15). It
##                  looks again every LOOK_EVERY ticks.

const LEVEL := 15
const LOOK_EVERY := 5
const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]

## A probe's chests: (point) -> Array of slots ([] when no chest is there).
static var chest_fn := Callable()


static func colour_names() -> Array:
	return WiringLinks.COLOUR_NAMES


static func key_id(colour: int) -> StringName:
	return StringName("key_" + str(colour_names()[clampi(colour, 0, colour_names().size() - 1)]))


## The colour of key item `id`, or -1 when it is no key.
static func key_colour(id: StringName) -> int:
	var s := String(id)
	if not s.begins_with("key_"):
		return -1
	return colour_names().find(s.substr(4))


static func is_keyhole(item: StringName) -> bool:
	return item == &"keyhole"


static func is_detector(item: StringName) -> bool:
	return item == &"item_detector"


## Parts the builder's RMB hands the held item to (MineBuilder).
static func takes_hand(item: StringName) -> bool:
	return is_keyhole(item) or is_detector(item)


static func on_place(_w, _c: Vector3i, d: Dictionary) -> void:
	if is_keyhole(d.item):
		d["key"] = -1
	if is_detector(d.item):
		d["want"] = ""
		d.timer = 1


static func on_remove(w, c: Vector3i, d: Dictionary) -> void:
	if is_keyhole(d.item) and int(d.get("key", -1)) >= 0 and w.drops != null:
		w.drops.spawn(ItemStack.make(key_id(int(d.key)), 1), w.device_box(c).get_center(), Vector3(0, 2.0, 0))
		d.key = -1


# ---------------------------------------------------------------------------
# RMB

## RMB with `hand` (an ItemStack or null): {"used": bool, "take": n from the
## hand, "give": an ItemStack for the player, "say": why not}.
static func use_hand(w, c: Vector3i, hand: ItemStack) -> Dictionary:
	if not w.devices.has(c):
		return {"used": false}
	var d: Dictionary = w.devices[c]
	var out := {"used": false}
	if is_keyhole(d.item):
		if int(d.get("key", -1)) >= 0:
			out["give"] = ItemStack.make(key_id(int(d.key)), 1)
			d.key = -1
			out.used = true
		elif hand != null and not hand.is_empty() and key_colour(hand.id) >= 0:
			if key_colour(hand.id) != int(d.setting):
				out["say"] = "[the key does not fit -- this keyhole is %s]" % colour_names()[clampi(int(d.setting), 0, 7)]
				return out
			d.key = key_colour(hand.id)
			out["take"] = 1
			out.used = true
		else:
			out["say"] = "[a %s keyhole: it wants a %s key]" % [colour_names()[clampi(int(d.setting), 0, 7)],
					colour_names()[clampi(int(d.setting), 0, 7)]]
			return out
		d.out = LEVEL if int(d.key) >= 0 else 0
	elif is_detector(d.item):
		d.want = "" if hand == null or hand.is_empty() else String(hand.id)
		d.timer = 1
		out.used = true
	if out.used:
		w._show_device(c)
		w._logic_dirty = true
		w._changed()
	return out


## Shift + RMB ("use2") on a keyhole steps its colour (not while a key is in).
static func use(w, c: Vector3i, d: Dictionary, how: String) -> bool:
	if not is_keyhole(d.item) or how != "use2" or int(d.get("key", -1)) >= 0:
		return false
	d.setting = (int(d.setting) + 1) % colour_names().size()
	w._show_device(c)
	return true


# ---------------------------------------------------------------------------
# The tick (MineWiring._evaluate, after the traps kit)

static func evaluate(w) -> void:
	for c in w.devices.keys():
		if not w.devices.has(c):
			continue
		var d: Dictionary = w.devices[c]
		if is_keyhole(d.item):
			var o := LEVEL if int(d.get("key", -1)) >= 0 else 0
			if o != int(d.out):
				d.out = o
				w._show_device(c)
		elif is_detector(d.item):
			d.timer = int(d.timer) - 1
			if int(d.timer) > 0:
				continue
			d.timer = LOOK_EVERY
			var o := level(w, c, d)
			if o != int(d.out):
				d.out = o
				w._show_device(c)


## The slots in front of a detector: a chest's, or a part's with slots; null
## when there is nothing that holds items.
static func slots_in_front(w, c: Vector3i, d: Dictionary):
	var n: Vector3i = c + SIDES[clampi(int(d.facing), 0, 3)]
	# A chest cart standing (or passing) on the rail in front (section 45.4).
	for k in w.carts:
		if is_instance_valid(k) and k.kind == "chest" and k.cell == n:
			return k.slots
	for dy in 3:
		var o = w._device_at(n + Vector3i(0, dy, 0))
		if o != null and w.devices.has(o) and w.devices[o].has("slots"):
			return w.devices[o].slots
	var at: Vector3 = w.device_box(c).get_center() + Vector3(SIDES[clampi(int(d.facing), 0, 3)]) * w._stud
	if chest_fn.is_valid():
		var s: Array = chest_fn.call(at)
		@warning_ignore("incompatible_ternary")
		return s if not s.is_empty() else null
	var ch = w._chests()
	if ch != null:
		var key: String = ch.at_point(at)
		if key != "":
			return ch.slots_of(key)
	return null


static func level(w, c: Vector3i, d: Dictionary) -> int:
	var slots = slots_in_front(w, c, d)
	if slots == null:
		return 0
	var want := str(d.get("want", ""))
	var full := 0
	for s in slots:
		if s == null or (s as ItemStack).is_empty():
			continue
		full += 1
		if want != "" and String((s as ItemStack).id) == want:
			return LEVEL
	if want != "":
		return 0
	if full == 0:
		return 0
	return clampi(ceili(LEVEL * full / float(maxi((slots as Array).size(), 1))), 1, LEVEL)


# ---------------------------------------------------------------------------
# Looks, readout, saving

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
	if k == "keyhole":
		w._add_box(root, Vector3(stud * 0.97, plate * 2.95, stud * 0.97), Vector3(0, plate * 1.475, 0),
				w._mat(Color(0.36, 0.33, 0.3), 0.6))
		var ring: MeshInstance3D = w._add_box(root, Vector3(stud * 1.0, plate * 0.4, stud * 1.0), Vector3(0, plate * 2.2, 0),
				w._mat(WiringLinks.COLOURS[0], 0.4))
		ring.name = "Ring"
		var hole: MeshInstance3D = w._add_box(root, Vector3(stud * 0.14, plate * 0.9, stud * 1.01), Vector3(0, plate * 1.2, 0),
				w._mat(Color(0.05, 0.05, 0.05), 0.8))
		hole.name = "Hole"
		var key: MeshInstance3D = w._add_box(root, Vector3(stud * 0.3, plate * 0.3, stud * 1.2), Vector3(0, plate * 1.4, 0),
				w._mat(Color(0.85, 0.7, 0.25), 0.3))
		key.name = "Key"
		key.visible = false
	else:
		var turn := Node3D.new()
		turn.name = "Turn"
		turn.rotation.y = WiringTraps._yaw(facing)
		root.add_child(turn)
		w._add_box(turn, Vector3(stud * 0.97, plate * 2.95, stud * 0.97), Vector3(0, plate * 1.475, 0),
				w._mat(Color(0.4, 0.42, 0.46), 0.6))
		var eye: MeshInstance3D = w._add_box(turn, Vector3(stud * 0.08, plate * 1.4, stud * 0.6), Vector3(stud * 0.48, plate * 1.5, 0),
				w._mat(Color(0.35, 0.8, 0.9), 0.3))
		eye.name = "Glow"


static func show(w, d: Dictionary, node: Node3D) -> void:
	if is_keyhole(d.item):
		var ring := node.get_node_or_null("Ring") as MeshInstance3D
		if ring != null:
			w.set_colour(ring, WiringLinks.COLOURS[clampi(int(d.setting), 0, 7)])
			w.set_glow(ring, 2.0 if int(d.get("key", -1)) >= 0 else 0.0)
		var key := node.get_node_or_null("Key") as MeshInstance3D
		if key != null:
			key.visible = int(d.get("key", -1)) >= 0
			if key.visible:
				w.set_colour(key, WiringLinks.COLOURS[clampi(int(d.key), 0, 7)])
	else:
		var turn := node.get_node_or_null("Turn") as Node3D
		if turn != null:
			turn.rotation.y = WiringTraps._yaw(int(d.facing))
		var g := node.get_node_or_null("Turn/Glow") as MeshInstance3D
		if g != null:
			w.set_glow(g, 3.0 * int(d.out) / float(LEVEL))


static func readout(w, c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if is_keyhole(d.item):
		var col: String = colour_names()[clampi(int(d.setting), 0, 7)]
		out.append("%s keyhole (shift + RMB)" % col)
		out.append("its key is in" if int(d.get("key", -1)) >= 0 else "empty: RMB with a %s key" % col)
	elif is_detector(d.item):
		var want := str(d.get("want", ""))
		out.append(("watches for %s (RMB with an item sets it, empty hand clears)" % ItemCatalog.get_def(StringName(want)).get("name", want))
				if want != "" else "how full it is (RMB with an item: watch for that)")
		out.append("nothing in front that holds items" if slots_in_front(w, c, d) == null else "level %d" % int(d.out))
	return out


static func save_extra(d: Dictionary, e: Dictionary) -> void:
	if is_keyhole(d.item):
		e["key"] = int(d.get("key", -1))
	if is_detector(d.item):
		e["want"] = str(d.get("want", ""))


static func restore_extra(d: Dictionary, e: Dictionary) -> void:
	if is_keyhole(d.item):
		d["key"] = int(e.get("key", -1))
		d.out = LEVEL if int(d.key) >= 0 else 0
	if is_detector(d.item):
		d["want"] = str(e.get("want", ""))
		d.timer = 1
