class_name MineChests
extends Node3D
## Chests in the mine world (Docs/Inventory.md 4, stage 5), the store of
## zylanntest's chest_store.gd: each placed chest owns CHEST_SIZE slots, keyed
## by its block. A chest is not a terrain material (the field's C++ is not
## touched): a node 2 x 2 studs on the stud lattice, one brick (3 plates)
## tall standing at any plate height -- ground tops are at any plate, so a
## 3-plate lattice would leave most chests half in the ground. The chest
## item's model fitted to that box, and a box collider on Layers.WORLD so the
## pawn stands on it and bullets hit it. Its `block` is (x / 2 studs, bottom
## plate, z / 2 studs).
##
##   place   the chest item's RMB: on the face looked at, into air, on ground
##   open    RMB on a chest: its slots borrowed by the inventory screen
##   break   LMB, a shot (`shot`), or what holds it gone (`check`: the ground
##           under it all air, or a block put into it) -- its contents fall
##           out as dropped items, and in survival the chest itself
##
## A child of the mine world with no transform of its own: positions are the
## terrain frame. Saved with the world (`to_save` / `restore`).

const STUDS := 2
const PLATES := 3

var host: Node = null
var drops: DroppedItems = null
var inv: Inventory = null
## The mine world's sky light on things (Docs/MineWorld.md 19), or null.
var sky: MineSkyLit = null
## key "x,y,z" (block) -> {"block": Vector3i, "slots": Array, "node": Node3D,
## "item": the item it is}. Not only chests: a crafting STATION (a workbench,
## a furnace; Docs/Inventory.md 12) is placed, kept, saved and broken the same
## way, with no slots; `stations_near` says which are in reach. A SMELTER (the
## furnace; Docs/Inventory.md 15) has Smelting.SLOTS slots and a "furnace"
## state, settled to the world time here every SETTLE_EVERY seconds.
var chests := {}
const SETTLE_EVERY := 0.25
## Chests riding a piston's move (Docs/MineWiring.md 18): `check` leaves them
## be while the ground under them is cleared and they slide.
var riding := {}
var _settle_in := 0.0
## LOCKED CHESTS (Docs/MinePuzzles.md 3): `lock_fn(key)` -> still locked?
## (the mine world: nothing powered beside it). Without one a locked chest
## stays locked. Once open it is open for good (the record's "unlocked").
var lock_fn := Callable()
var _stud := 0.35
var _plate := 0.14


func setup(p_host: Node, p_inv: Inventory, p_drops: DroppedItems) -> void:
	host = p_host
	inv = p_inv
	drops = p_drops
	_stud = BrickWorld.get_stud_metres()
	_plate = BrickWorld.get_plate_metres()


func count() -> int:
	return chests.size()


static func key_of(block: Vector3i) -> String:
	return "%d,%d,%d" % [block.x, block.y, block.z]


## The chest standing on plate cell `cell` (its bottom plate is that cell's).
static func block_of(cell: Vector3i) -> Vector3i:
	return Vector3i(floori(float(cell.x) / STUDS), cell.y, floori(float(cell.z) / STUDS))


func lo_cell(block: Vector3i) -> Vector3i:
	return Vector3i(block.x * STUDS, block.y, block.z * STUDS)


func box_of(block: Vector3i) -> AABB:
	return AABB(Vector3(block.x * STUDS * _stud, block.y * _plate, block.z * STUDS * _stud),
			Vector3(STUDS * _stud, PLATES * _plate, STUDS * _stud))


## Does any chest stand in `box` (terrain frame)? A block is not put there.
func overlaps(box: AABB) -> bool:
	for key in chests:
		if box_of(chests[key].block).grow(-0.01).intersects(box):
			return true
	return false


## Is any plate cell of the block solid ground?
func _any_solid(block: Vector3i) -> bool:
	var lo := lo_cell(block)
	for x in STUDS:
		for y in PLATES:
			for z in STUDS:
				if BrickTerrain.solid_at(lo.x + x, lo.y + y, lo.z + z) != 0:
					return true
	return false


## Does anything solid hold it from under (any cell under its footprint)?
func _supported(block: Vector3i) -> bool:
	var lo := lo_cell(block)
	for x in STUDS:
		for z in STUDS:
			if BrickTerrain.solid_at(lo.x + x, lo.y - 1, lo.z + z) != 0:
				return true
	return false


## Would a chest fit at `block`: air, held from under, no chest in the way.
func can_place(block: Vector3i) -> bool:
	return not overlaps(box_of(block)) and not _any_solid(block) and _supported(block)


## A chest at `block`, empty (or holding `slots`). False if it does not fit.
func place(block: Vector3i, slots: Array = [], force := false, item: StringName = &"chest") -> bool:
	if not force and not can_place(block):
		return false
	var key := key_of(block)
	if chests.has(key):
		return false
	var s := slots
	if not is_container(item) and not is_smelter(item):
		s = []
	elif s.size() != slot_count(item):
		# A backpack keeps the very array it carried (its contents go with it).
		if ItemCatalog.kind(item) == "backpack" and not s.is_empty():
			s.resize(maxi(s.size(), slot_count(item)))
		else:
			s = Inventory._empty(slot_count(item))
	var node := _node(block, item)
	add_child(node)
	if sky != null:
		sky.sky_lit_model(node)
		sky.track(node)
	chests[key] = {"block": block, "slots": s, "node": node, "item": item}
	if is_smelter(item):
		chests[key]["furnace"] = Smelting.new_state(_now())
	_changed()
	return true


## A furnace (Docs/Inventory.md 15): holds input, fuel and output and smelts.
static func is_smelter(item: StringName) -> bool:
	return bool(ItemCatalog.get_def(item).get("smelter", false))


## A furnace's fire and smelt ({burn, burn_max, cook, t}), or {}.
func furnace_state(key: String) -> Dictionary:
	return chests[key].get("furnace", {}) if chests.has(key) else {}


func _now() -> float:
	if host != null and host.get("world_time") != null:
		return float(host.get("world_time"))
	return Time.get_ticks_msec() / 1000.0


## Every furnace brought up to the world time: the one open in the screen
## redraws it (its slots are the screen's), a change is saved.
func settle_furnaces() -> void:
	var now := _now()
	var any := false
	for key in chests:
		var c: Dictionary = chests[key]
		if not c.has("furnace"):
			continue
		if Smelting.settle(c.furnace, c.slots, now):
			any = true
			if inv != null and inv.chest_key == key:
				inv.changed.emit()
	if any:
		_changed()


func _process(delta: float) -> void:
	_settle_in -= delta
	if _settle_in > 0.0:
		return
	_settle_in = SETTLE_EVERY
	settle_furnaces()


func slots_of(key: String) -> Array:
	return chests[key].slots if chests.has(key) else []


## A chest, or a BACKPACK put down (zylanntest's): both hold slots; a backpack's
## are its own contents, so it can be picked up again with them, or swapped
## for the one worn (mine_world.take_backpack).
static func is_container(item: StringName) -> bool:
	var k := ItemCatalog.kind(item)
	return k == "chest" or k == "backpack"


static func slot_count(item: StringName) -> int:
	if is_smelter(item):
		return Smelting.SLOTS
	if ItemCatalog.kind(item) == "backpack":
		return maxi(int(ItemCatalog.get_def(item).get("slots", 9)), 1)
	return Inventory.CHEST_SIZE


## Take a placed thing away without dropping anything (a backpack picked up).
func remove(key: String) -> void:
	if not chests.has(key):
		return
	var c: Dictionary = chests[key]
	chests.erase(key)
	if inv != null and inv.chest_key == key:
		if host != null and host.has_method("inventory_open") and host.inventory_open():
			host.toggle_inventory()
		inv.close_chest()
	if is_instance_valid(c.node):
		(c.node as Node).queue_free()
	_changed()


## Will this chest not open (and not break)? A locked chest with nothing
## powered beside it. The first time it is found open it stays open.
func locked(key: String) -> bool:
	if not chests.has(key):
		return false
	var c: Dictionary = chests[key]
	if not bool(ItemCatalog.get_def(c.get("item", &"chest")).get("locked", false)) or bool(c.get("unlocked", false)):
		return false
	if lock_fn.is_valid() and not bool(lock_fn.call(key)):
		c["unlocked"] = true
		_changed()
		return false
	return true


func item_of(key: String) -> StringName:
	return chests[key].get("item", &"chest") if chests.has(key) else &""


## The stations (item ids) standing within `reach` metres of `p` (terrain
## frame): what the crafting list may use (Docs/Inventory.md 12).
func stations_near(p: Vector3, reach := 4.0) -> Array:
	var out: Array = []
	for key in chests:
		var it: StringName = chests[key].get("item", &"chest")
		if ItemCatalog.kind(it) == "station" and not out.has(it) \
				and box_of(chests[key].block).get_center().distance_to(p) <= reach:
			out.append(it)
			# A workshop table is a workbench too (its 4x4 grid takes 3x3 recipes).
			var also := StringName(str(ItemCatalog.get_def(it).get("counts_as", "")))
			if also != &"" and not out.has(also):
				out.append(also)
	return out


## The nearest chest along a ray (terrain frame) within `reach`:
## {key, dist, normal} or {}.
func ray(from: Vector3, dir: Vector3, reach: float) -> Dictionary:
	var best := {}
	for key in chests:
		var box := box_of(chests[key].block)
		var hit = box.intersects_ray(from, dir)
		if hit == null:
			continue
		var d := from.distance_to(hit)
		if d <= reach and (best.is_empty() or d < best.dist):
			best = {"key": key, "dist": d, "point": hit}
	return best


## The chest a point (terrain frame) is in or on, or "".
func at_point(p: Vector3) -> String:
	for key in chests:
		if box_of(chests[key].block).grow(0.08).has_point(p):
			return key
	return ""


## A bullet reached `p` (terrain frame): a chest there breaks. True if one did.
func shot(p: Vector3) -> bool:
	var key := at_point(p)
	if key.is_empty():
		return false
	break_chest(key, inv != null and not inv.creative)
	return true


## The chest goes; what it held falls out (and the chest itself, `drop_self`).
func break_chest(key: String, drop_self: bool) -> void:
	if not chests.has(key):
		return
	if locked(key):
		PuzzleSites.refuse()   # a locked chest holds until it is opened
		return
	var c: Dictionary = chests[key]
	chests.erase(key)
	if inv != null and inv.chest_key == key and host != null and host.has_method("inventory_open") \
			and host.inventory_open():
		host.toggle_inventory()
	if inv != null and inv.chest_key == key:
		inv.close_chest()
	if is_instance_valid(c.node):
		(c.node as Node).queue_free()
	var mid := box_of(c.block).get_center()
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(key)
	var all: Array = (c.slots as Array).filter(func(s): return s != null)
	if drop_self:
		all.append(ItemStack.make(c.get("item", &"chest"), 1))
	if ItemCatalog.kind(c.get("item", &"chest")) == "backpack":
		# A backpack falls as itself, its contents still in it (never lost,
		# creative or not).
		var bp := ItemStack.make(c.item, 1)
		bp.contents = c.slots
		all = [bp]
	for s in all:
		if drops != null:
			var v := Vector3(rng.randf_range(-1.2, 1.2), rng.randf_range(2.0, 3.5), rng.randf_range(-1.2, 1.2))
			drops.spawn(s, mid, v)
	_changed()


## The ground changed: a chest with nothing under it, or with ground put into
## it, breaks (its contents drop). Few chests, a few cells each: cheap.
func check() -> void:
	var gone: Array[String] = []
	for key in chests:
		if riding.has(key):
			continue
		var b: Vector3i = chests[key].block
		if not _supported(b) or _any_solid(b):
			gone.append(key)
	for key in gone:
		break_chest(key, inv != null and not inv.creative)


## Move a chest `dy` plates up or down (a piston lifting the brick it stands
## on, Docs/MineWiring.md 18). Its new key, or "" if there is no such chest.
func move(key: String, dy: int) -> String:
	if not chests.has(key):
		return ""
	var e: Dictionary = chests[key]
	chests.erase(key)
	var b: Vector3i = e.block + Vector3i(0, dy, 0)
	e.block = b
	var nk := key_of(b)
	chests[nk] = e
	if is_instance_valid(e.node):
		(e.node as Node3D).position = box_of(b).get_center()
	_changed()
	return nk


func clear() -> void:
	riding.clear()
	for key in chests:
		var n = chests[key].node
		if is_instance_valid(n):
			(n as Node).queue_free()
	chests.clear()


func _changed() -> void:
	if host != null and host.has_method("world_items_changed"):
		host.world_items_changed()


func _node(block: Vector3i, item: StringName = &"chest") -> Node3D:
	var box := box_of(block)
	var root := StaticBody3D.new()
	root.name = "Chest_%s" % key_of(block).replace(",", "_").replace("-", "m")
	root.collision_layer = Layers.WORLD
	root.collision_mask = 0
	root.position = box.get_center()
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = box.size
	shape.shape = bs
	root.add_child(shape)
	var m := ItemIcons._model(ItemCatalog.get_def(item))
	# The model is fitted to 1.0 on its longest side: fit it inside the block.
	var aabb := _model_aabb(m)
	var k := minf(box.size.x / maxf(aabb.size.x, 0.001), minf(box.size.y / maxf(aabb.size.y, 0.001),
			box.size.z / maxf(aabb.size.z, 0.001))) * 0.96
	m.scale = Vector3.ONE * k
	m.position = Vector3(0, -box.size.y * 0.5 - aabb.position.y * k, 0)
	root.add_child(m)
	return root


static func _model_aabb(m: Node3D) -> AABB:
	var out := AABB()
	var first := true
	for c in m.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		var t := Transform3D()
		var n: Node = mi
		while n != null and n != m:
			t = (n as Node3D).transform * t
			n = n.get_parent()
		var b := t * mi.mesh.get_aabb()
		out = b if first else out.merge(b)
		first = false
	return out


func to_save() -> Dictionary:
	var out := {}
	for key in chests:
		out[key] = {"item": String(chests[key].get("item", &"chest")),
				"slots": Inventory._save_array(chests[key].slots)}
		if chests[key].has("furnace"):
			out[key]["furnace"] = (chests[key].furnace as Dictionary).duplicate()
		if bool(chests[key].get("unlocked", false)):
			out[key]["unlocked"] = true
	return out


func restore(saved) -> void:
	clear()
	if not (saved is Dictionary):
		return
	for key in saved:
		var parts := str(key).split(",")
		if parts.size() != 3:
			continue
		# A chest from before stations was its slots alone.
		var e = saved[key]
		var item := &"chest"
		var raw = e
		if e is Dictionary:
			item = StringName(str(e.get("item", "chest")))
			raw = e.get("slots", [])
		if not ItemCatalog.has(item):
			continue
		var slots := Inventory._empty(slot_count(item))
		Inventory._load_array(slots, raw)
		place(Vector3i(int(parts[0]), int(parts[1]), int(parts[2])), slots, true, item)
		if e is Dictionary and bool(e.get("unlocked", false)) and chests.has(str(key)):
			chests[str(key)]["unlocked"] = true
		# A furnace's fire as it was: settling catches it up to the world time.
		if is_smelter(item) and e is Dictionary and e.get("furnace") is Dictionary and chests.has(str(key)):
			var f: Dictionary = chests[str(key)].furnace
			for k in ["burn", "burn_max", "cook", "t"]:
				f[k] = float(e.furnace.get(k, f[k]))
