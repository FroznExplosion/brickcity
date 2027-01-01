extends SceneTree

## Stage 5b, the placer and the breaker (Docs/MineWiring.md 39): the rules,
## on a ground of the probe's own (flat, solid under plate 0) with placed
## bricks of its own (the wiring's rect_fn / clear_fn / lay_fn / mark_fn, as
## wiring_turn_probe's), and WiringBore.pick_fn for the world's own ground.
## What the real terrain and the builder do is --gate=wiring's (--bore).
##
##     godot --headless --path . --script res://tools/probes/wiring_bore_probe.gd
##
## What each group is for:
##   placer    facing +x, a lever at its back, 7 stone in a slot: on lays ONE
##             placed 1x1 brick (a course) in front, using 3; held on, no
##             more; again with the brick there: "no room", nothing used;
##             the brick gone, again: laid, 1 stone left -- too few for a
##             brick, so the next turn-on lays nothing; an arrow only: nothing
##             laid, the arrow stays; a body in front, or a part: nothing laid.
##             Its slots fall out when it is taken (has_slots), RMB opens them.
##   breaker   a placed brick in front: broken, all of it (a 2x1 whole); held
##             on, nothing more; the world's own ground: the pickaxe's brick
##             (pick_fn); air: nothing; a release brick (a part) in front:
##             left; reach 2 (RMB):
##             its course and the one under both broken, one turn-on.
##   ride      a breaker of reach 2 on a brick in front of a piston: on, then
##             the piston out -- the way was cleared, the brick and the
##             breaker stepped into it; a placer riding the same way lays at
##             its new front (its slots went with it).
##   save      slots, reach and last power come back; loading a powered one
##             is no turn-on.

var _pass := 0
var _fail := 0
var _extra := {}
var _holes := {}
var _placed := {}
var _bodies: Array = []
var _picks := 0
var _w: MineWiring = null
var _stone := 1


func _ok(what: String, cond: bool, detail: String = "") -> void:
	# The parts' index (MineWiring._index) right after every step, pushes and turns too.
	for n in root.get_children():
		if n is MineWiring and (n as MineWiring).index_wrong() != "":
			_fail += 1
			print("  FAIL the parts' index, at: %s -- %s" % [what, (n as MineWiring).index_wrong()])
	if cond:
		_pass += 1
		print("  ok   %s" % what)
	else:
		_fail += 1
		print("  FAIL %s%s" % [what, (" -- " + detail) if detail else ""])


func _solid(x: int, y: int, z: int) -> int:
	var c := Vector3i(x, y, z)
	if _holes.has(c):
		return 0
	if _extra.has(c):
		return int(_extra[c])
	return _stone if y < 0 else 0


func _box_edit(lo: Vector3i, hi: Vector3i, mat: int) -> Dictionary:
	var n := 0
	for x in range(lo.x, hi.x + 1):
		for y in range(lo.y, hi.y + 1):
			for z in range(lo.z, hi.z + 1):
				var c := Vector3i(x, y, z)
				_placed.erase(Vector3i(x, floori(y / 3.0), z))
				if mat == 0:
					_extra.erase(c)
					_holes[c] = true
				else:
					_holes.erase(c)
					_extra[c] = mat
				n += 1
	return {"tiles": PackedInt32Array(), "changed": n, "box_lo": lo, "box_hi": hi}


func _mark(lo: Vector3i, hi: Vector3i, mat: int) -> int:
	var n := 0
	for course in range(floori(lo.y / 3.0), floori(hi.y / 3.0) + 1):
		for x in range(lo.x, hi.x + 1):
			for z in range(lo.z, hi.z + 1):
				var all := true
				for p in 3:
					all = all and _solid(x, course * 3 + p, z) == mat
				if all:
					_placed[Vector3i(x, course, z)] = Vector4i(lo.x, lo.z, hi.x - lo.x + 1, hi.z - lo.z + 1)
					n += 1
	return n


## A placed brick sx x sz at course `course`, its low corner (x, z).
func _brick(x: int, course: int, z: int, sx := 1, sz := 1, mat := 5) -> void:
	var lo := Vector3i(x, course * 3, z)
	var hi := Vector3i(x + sx - 1, course * 3 + 2, z + sz - 1)
	_box_edit(lo, hi, mat)
	_mark(lo, hi, mat)


## The world's own ground (not placed): a column of plates.
func _ground(x: int, y0: int, y1: int, z: int) -> void:
	for y in range(y0, y1 + 1):
		_holes.erase(Vector3i(x, y, z))
		_extra[Vector3i(x, y, z)] = _stone


func _is_brick(x: int, course: int, z: int, sx := 1, sz := 1) -> bool:
	for bx in range(x, x + sx):
		for bz in range(z, z + sz):
			if _placed.get(Vector3i(bx, course, bz), Vector4i()) != Vector4i(x, z, sx, sz):
				return false
			for p in 3:
				if _solid(bx, course * 3 + p, bz) == 0:
					return false
	return true


func _air(x: int, course: int, z: int) -> bool:
	for p in 3:
		if _solid(x, course * 3 + p, z) != 0:
			return false
	return true


func _init() -> void:
	ItemCatalog.load_all(true)
	var names := Array(BrickTerrain.material_names())
	_stone = maxi(names.find("stone"), 1)
	_w = MineWiring.new()
	_w.solid_fn = _solid
	_w.bodies_fn = func() -> Array: return _bodies
	_w.rect_fn = func(x: int, course: int, z: int) -> Vector4i: return _placed.get(Vector3i(x, course, z), Vector4i())
	_w.clear_fn = func(lo: Vector3i, hi: Vector3i) -> Dictionary: return _box_edit(lo, hi, 0)
	_w.lay_fn = _box_edit
	_w.mark_fn = _mark
	WiringBore.pick_fn = func(k: Vector3i) -> Dictionary:
		# The pickaxe's brick of the probe's ground: the course of that stud.
		if k.y < -60:
			return {}       # "bedrock"
		_picks += 1
		var y0 := floori(k.y / 3.0) * 3
		var r := _box_edit(Vector3i(k.x, y0, k.z), Vector3i(k.x, y0 + 2, k.z), 0)
		r["removed"] = r.changed
		return r
	root.add_child(_w)
	_placer(_w)
	_breaker(_w)
	_ride(_w)
	_save(_w)
	_items()
	WiringBore.pick_fn = Callable()
	_w.queue_free()
	print("WIRING-BORE-PROBE %s (%d ok, %d fail)" % ["PASS" if _fail == 0 else "FAIL", _pass, _fail])
	quit(0 if _fail == 0 else 1)


func _fresh(w: MineWiring) -> void:
	w.clear()
	_extra.clear()
	_holes.clear()
	_placed.clear()
	_bodies.clear()
	w.tick()


func _flip(w: MineWiring, lever: Vector3i) -> void:
	w.use_device(lever)
	w.tick()
	w.tick()
	w.tick()


const P := Vector3i(0, 0, 0)
const PL := Vector3i(-1, 0, 0)


func _placer(w: MineWiring) -> void:
	print("placer")
	_fresh(w)
	_ok("a placer is placed facing +x, with 9 slots", w.place_device(P, &"placer", false, false, 0)
			and (w.devices[P].slots as Array).size() == WiringTraps.SLOTS)
	w.place_device(PL, &"lever")
	var d: Dictionary = w.devices[P]
	d.slots[2] = ItemStack.make(&"stone", 7)
	w.tick()
	_ok("unpowered: nothing laid", _air(1, 0, 0))
	_flip(w, PL)
	_ok("on: one placed 1x1 brick in front (%s)" % d.get("last", ""), _is_brick(1, 0, 0) and _solid(1, 0, 0) == WiringBore.block_material(&"stone"))
	_ok("it used 3 of the stack", d.slots[2] != null and d.slots[2].count == 4)
	w.tick()
	w.tick()
	_ok("held on: nothing more", d.slots[2].count == 4 and int(d.get("laid", 0)) == 1)
	_flip(w, PL)
	_flip(w, PL)
	_ok("again with the brick there: no room, nothing used (%s)" % d.get("last", ""),
			str(d.get("last", "")) == "no room in front" and d.slots[2].count == 4)
	_box_edit(Vector3i(1, 0, 0), Vector3i(1, 2, 0), 0)
	_flip(w, PL)
	_flip(w, PL)
	_ok("the brick gone, again: laid, 1 stone left", _is_brick(1, 0, 0) and d.slots[2].count == 1)
	_box_edit(Vector3i(1, 0, 0), Vector3i(1, 2, 0), 0)
	_flip(w, PL)
	_flip(w, PL)
	_ok("1 stone is too few for a brick: nothing laid (%s)" % d.get("last", ""), _air(1, 0, 0)
			and str(d.get("last", "")).begins_with("nothing to lay"))
	d.slots[2] = null
	d.slots[5] = ItemStack.make(&"arrow", 4)
	_flip(w, PL)
	_flip(w, PL)
	_ok("an arrow is no block: nothing laid, the arrow stays", _air(1, 0, 0) and d.slots[5].count == 4)
	d.slots[0] = ItemStack.make(&"stone", 9)
	_bodies.append(Vector3(1.5 * w._stud, 0.0, 0.5 * w._stud))
	_flip(w, PL)
	_flip(w, PL)
	_ok("someone in front: nothing laid (%s)" % d.get("last", ""), _air(1, 0, 0) and str(d.get("last", "")) == "someone in front")
	_bodies.clear()
	w.place_device(Vector3i(1, 0, 0), &"lamp")
	_flip(w, PL)
	_flip(w, PL)
	_ok("a part in front: nothing laid (%s)" % d.get("last", ""), w.devices.has(Vector3i(1, 0, 0))
			and str(d.get("last", "")) == "a part in front" and d.slots[0].count == 9)
	_ok("its readout: power, bricks to lay (%s)" % w.readout({"device": P}),
			w.readout({"device": P}).contains("3 bricks to lay"))
	_ok("RMB opens its slots (as a shooter's)", w.use_device(P) and int(d.get("opened", 0)) == 1)


const B := Vector3i(0, 0, 5)
const BL := Vector3i(-1, 0, 5)


func _breaker(w: MineWiring) -> void:
	print("breaker")
	_fresh(w)
	_ok("a breaker is placed facing +x", w.place_device(B, &"breaker", false, false, 0))
	w.place_device(BL, &"lever")
	var d: Dictionary = w.devices[B]
	_brick(1, 0, 5)
	w.tick()
	_ok("unpowered: the brick in front stays", _is_brick(1, 0, 5))
	_flip(w, BL)
	_ok("on: the placed brick broken (%s)" % d.get("last", ""), _air(1, 0, 5) and str(d.get("last", "")).begins_with("broke"))
	_brick(1, 0, 5, 1, 2)
	w.tick()
	w.tick()
	_ok("held on: nothing more", _is_brick(1, 0, 5, 1, 2) and int(d.get("broke", 0)) == 1)
	_flip(w, BL)
	_flip(w, BL)
	_ok("a 1x2 brick: broken whole", _air(1, 0, 5) and _air(1, 0, 6))
	_ground(1, 0, 2, 5)
	var picks := _picks
	_flip(w, BL)
	_flip(w, BL)
	_ok("the world's own ground: the pickaxe's brick", _air(1, 0, 5) and _picks == picks + 1)
	_flip(w, BL)
	_flip(w, BL)
	_ok("air in front: nothing (%s)" % d.get("last", ""), str(d.get("last", "")) == "nothing in front")
	# A release brick is ground AND a part: left (a lamp is no brick at all).
	WiringTraps.edit_fn = func(lo: Vector3i, hi: Vector3i, mat: int) -> void: _box_edit(lo, hi, mat)
	w.place_device(Vector3i(1, 0, 5), &"release_brick")
	w.tick()
	_flip(w, BL)
	_flip(w, BL)
	_ok("a release brick in front: left (%s)" % d.get("last", ""), w.devices.has(Vector3i(1, 0, 5))
			and _solid(1, 1, 5) != 0 and str(d.last) == "a part in front")
	w.remove_device(Vector3i(1, 0, 5), false)
	w.tick()
	WiringTraps.edit_fn = Callable()
	# Reach 2, standing a course up on ground: both courses in front go.
	_fresh(w)
	var hb := Vector3i(0, 3, 5)
	_ground(0, 0, 2, 5)
	_ground(-1, 0, 2, 5)
	_ok("a breaker a course up", w.place_device(hb, &"breaker", false, false, 0))
	w.place_device(Vector3i(-1, 3, 5), &"lever")
	d = w.devices[hb]
	_ok("RMB: reach 2", w.use_device(hb) and WiringBore.reach(d) == 2 and w.readout({"device": hb}).contains("reach 2 courses"))
	_ground(1, 0, 5, 5)
	_brick(1, 1, 5)
	_flip(w, Vector3i(-1, 3, 5))
	_ok("on: its course and the one under both broken (%s)" % d.get("last", ""), _air(1, 1, 5) and _air(1, 0, 5))


const PI_ := Vector3i(0, 0, 10)
const PIL := Vector3i(-1, 0, 10)


func _ride(w: MineWiring) -> void:
	print("ride")
	_fresh(w)
	w.place_device(PI_, &"piston", false, false, 0)
	w.place_device(PIL, &"lever")
	_brick(1, 0, 10)
	var br := Vector3i(1, 3, 10)
	_ok("a breaker on the brick in front of the piston", w.place_device(br, &"breaker", false, false, 0, 1))
	_ground(1, 0, 2, 9)
	w.place_device(Vector3i(1, 3, 9), &"lever")
	# Rock two courses tall in front of the brick and the breaker.
	_ground(2, 0, 5, 10)
	w.tick()
	_flip(w, PIL)
	_ok("the piston alone stalls on the rock", _is_brick(1, 0, 10) and w.devices.has(br))
	_flip(w, PIL)
	_flip(w, Vector3i(1, 3, 9))
	_ok("the breaker on (reach 2): both courses in front gone", _air(2, 0, 10) and _air(2, 1, 10))
	_flip(w, PIL)
	var to := Vector3i(2, 3, 10)
	_ok("the piston out: the brick and the breaker stepped into the hole",
			_is_brick(2, 0, 10) and w.devices.has(to) and not w.devices.has(br) and w.devices[to].item == &"breaker")
	# A placer riding: its slots go with it, it lays at its new front.
	_fresh(w)
	w.place_device(PI_, &"piston", false, false, 0)
	w.place_device(PIL, &"lever")
	_brick(1, 0, 10)
	var pc := Vector3i(1, 3, 10)
	w.place_device(pc, &"placer", false, false, 0)
	w.devices[pc].slots[0] = ItemStack.make(&"stone", 6)
	w.tick()
	_flip(w, PIL)
	var np := Vector3i(2, 3, 10)
	_ok("a placer rode the push, its slots with it", w.devices.has(np) and w.devices[np].slots[0] != null
			and w.devices[np].slots[0].count == 6)
	_ground(2, 0, 2, 9)
	w.place_device(Vector3i(2, 3, 9), &"lever")
	_flip(w, Vector3i(2, 3, 9))
	_ok("powered there, it lays at its new front (%s)" % w.devices[np].get("last", ""), _is_brick(3, 1, 10))


func _save(w: MineWiring) -> void:
	print("save")
	_fresh(w)
	w.place_device(P, &"placer", false, false, 0)
	w.place_device(PL, &"lever")
	w.place_device(B, &"breaker", false, false, 0)
	w.place_device(BL, &"lever")
	w.use_device(B)
	w.devices[P].slots[3] = ItemStack.make(&"stone", 9)
	_flip(w, BL)
	_flip(w, PL)
	_ok("laid one before saving", _is_brick(1, 0, 0) and w.devices[P].slots[3].count == 6)
	_box_edit(Vector3i(1, 0, 0), Vector3i(1, 2, 0), 0)
	_brick(1, 0, 5)
	var saved := w.to_save()
	w.clear()
	w.restore(JSON.parse_string(JSON.stringify(saved)))
	w.tick()
	w.tick()
	w.tick()
	_ok("slots come back", w.devices.has(P) and w.devices[P].slots[3] != null and w.devices[P].slots[3].count == 6)
	_ok("the breaker's reach comes back", w.devices.has(B) and WiringBore.reach(w.devices[B]) == 2)
	_ok("loading them powered is no turn-on: nothing laid, nothing broken", _air(1, 0, 0) and _is_brick(1, 0, 5))


func _items() -> void:
	print("items")
	for id in [&"placer", &"breaker"]:
		var def := ItemCatalog.get_def(id)
		_ok("%s: a device item with a model" % id, str(def.get("kind", "")) == "device" and str(def.get("model", "")) == String(id))
		_ok("%s: in the wiring guide" % id, WiringGuide.part_text(id).contains(str(def.name).to_upper()))
