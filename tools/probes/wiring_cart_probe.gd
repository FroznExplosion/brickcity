extends SceneTree

## Minecarts (Docs/MineWiring.md 45), stage M1: rails and the cart, on a
## ground of the probe's own (flat, solid under plate 0). Riding with the
## real player and pushing by walking are --gate=wiring --carts'.
##
##     godot --headless --path . --script res://tools/probes/wiring_cart_probe.gd
##
## What each group is for:
##   shape     a rail alone lies along x; two in a row: straight; at a corner
##             one rail of each run: the corner rail is a curve.
##   run       a cart at 3 m/s on six rails in a row rolls to the last and
##             stops there (counted an end); friction slows it on the way.
##   corner    on a run that turns a corner it follows the turn.
##   push      a cart standing still, pushed along it: rolls that way at the
##             push's speed; pushed the other way: turns round.
##   ride      ridden with W held (the probe's ride_fn): it speeds up; S: it
##             brakes to a stop.
##   gone      a cart whose rail is taken is taken off (step_carts).
##   save      a cart comes back on its rail, its way and speed.
##   slope     two rails, then a brick and two rails on it a course up: the
##             rail before the brick joins the one on it (a step up); a cart
##             at 5 m/s climbs to the top end, slower than on the flat; one at
##             1 m/s cannot and rolls back to the bottom end; from the top,
##             going down speeds it up.
##   booster   a cart standing on a booster: unpowered, nothing (and a moving
##             one braked); the lever on: it starts and is pushed to 6 m/s.
##   switch    a T of rails, a switch at the fork: unpowered, straight on;
##             powered, it takes the turn.
##   detector  15 out of its sides while a cart is on it, 0 after it passed.
##   stop      a cart reaching a stop is held there; the lever on lets it go.
##   chest     a chest cart has 27 slots, saved with what is in them; an item
##             detector facing its rail reads them.
##   bump      a cart running into a standing one: it slows, the other goes;
##             head on: both turn round.
##   hurt      a cart at 4 m/s running into a body hurts it (the probe's
##             hurt_fn); a body riding on top is not hurt.
var _pass := 0
var _fail := 0
var _extra := {}
var _holes := {}
var _placed := {}
var _bodies: Array = []
var _w: MineWiring = null
var _stone := 1
var _rolls: Array = []


func _ok(what: String, cond: bool, detail: String = "") -> void:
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




func _init() -> void:
	ItemCatalog.load_all(true)
	var names := Array(BrickTerrain.material_names())
	_stone = maxi(names.find("stone"), 1)
	_w = MineWiring.new()
	_w.solid_fn = _solid
	_w.bodies_fn = func() -> Array: return []
	root.add_child(_w)
	_shape(_w)
	_run(_w)
	_corner(_w)
	_push(_w)
	_ride(_w)
	_gone(_w)
	_save(_w)
	_slope(_w)
	_wired(_w)
	_m4(_w)
	_items()
	WiringCart.ride_fn = Callable()
	WiringFloor.hurt_fn = Callable()
	_w.queue_free()
	print("WIRING-CART-PROBE %s (%d ok, %d fail)" % ["PASS" if _fail == 0 else "FAIL", _pass, _fail])
	quit(0 if _fail == 0 else 1)


func _fresh(w: MineWiring) -> void:
	w.clear()
	w.tick()


func _line(w: MineWiring, from: Vector3i, step: Vector3i, n: int) -> void:
	for i in n:
		w.place_device(from + step * i, &"rail")


func _roll(cart: WiringCart, seconds: float) -> void:
	var n := int(seconds / 0.05)
	for i in n:
		_w.step_carts(0.05)


func _shape(w: MineWiring) -> void:
	print("shape")
	_fresh(w)
	w.place_device(Vector3i(0, 0, 0), &"rail")
	var alone := WiringRails.shape(w, Vector3i(0, 0, 0))
	_ok("a rail alone lies along x", alone[0] == Vector3i(1, 0, 0) and alone[1] == Vector3i(-1, 0, 0))
	_line(w, Vector3i(1, 0, 0), Vector3i(1, 0, 0), 2)
	_ok("in a row: straight", WiringRails.shape(w, Vector3i(1, 0, 0))[0] == -WiringRails.shape(w, Vector3i(1, 0, 0))[1])
	w.place_device(Vector3i(2, 0, 1), &"rail")
	var sh := WiringRails.shape(w, Vector3i(2, 0, 0))
	_ok("the corner rail is a curve (%s)" % [sh], sh[0] != -sh[1] and sh.has(Vector3i(-1, 0, 0)) and sh.has(Vector3i(0, 0, 1)))


func _run(w: MineWiring) -> void:
	print("run")
	_fresh(w)
	_line(w, Vector3i(0, 0, 0), Vector3i(1, 0, 0), 6)
	var cart := w.place_cart(Vector3i(0, 0, 0), Vector3i(1, 0, 0))
	_ok("a cart set on the first rail", cart != null and w.carts.size() == 1)
	cart.speed = 3.0
	_roll(cart, 0.2)
	_ok("friction slows it", cart.speed < 3.0 and cart.speed > 2.8)
	_roll(cart, 4.0)
	_ok("it rolls to the last rail and stops there (cell %s)" % cart.cell, cart.cell == Vector3i(5, 0, 0)
			and is_zero_approx(cart.speed) and cart.ended == 1)


func _corner(w: MineWiring) -> void:
	print("corner")
	_fresh(w)
	_line(w, Vector3i(0, 0, 0), Vector3i(1, 0, 0), 4)
	_line(w, Vector3i(3, 0, 1), Vector3i(0, 0, 1), 3)
	var cart := w.place_cart(Vector3i(0, 0, 0), Vector3i(1, 0, 0))
	cart.speed = 4.0
	_roll(cart, 4.0)
	_ok("round the corner to the end of the other run (cell %s)" % cart.cell, cart.cell == Vector3i(3, 0, 3)
			and cart.dir == Vector3i(0, 0, 1))


func _push(w: MineWiring) -> void:
	print("push")
	_fresh(w)
	_line(w, Vector3i(0, 0, 0), Vector3i(1, 0, 0), 10)
	var cart := w.place_cart(Vector3i(4, 0, 0), Vector3i(1, 0, 0))
	cart.step(0.05, Vector3(2, 0, 0))
	_ok("pushed along it: it rolls that way at the push's speed", cart.speed > 1.9 and cart.dir == Vector3i(1, 0, 0))
	cart.speed = 0.0
	cart.step(0.05, Vector3(-2, 0, 0))
	_ok("pushed the other way when still: it turns round", cart.dir == Vector3i(-1, 0, 0) and cart.speed > 1.9)


func _ride(w: MineWiring) -> void:
	print("ride")
	_fresh(w)
	_line(w, Vector3i(0, 0, 0), Vector3i(1, 0, 0), 40)
	var cart := w.place_cart(Vector3i(0, 0, 0), Vector3i(1, 0, 0))
	cart.rider = true
	WiringCart.ride_fn = func() -> int: return 1
	_roll(cart, 1.5)
	_ok("ridden with W held: it speeds up (%.2f m/s)" % cart.speed, cart.speed > 1.5)
	WiringCart.ride_fn = func() -> int: return -1
	_roll(cart, 1.5)
	_ok("S: it brakes to a stop", is_zero_approx(cart.speed))
	WiringCart.ride_fn = Callable()


func _gone(w: MineWiring) -> void:
	print("gone")
	_fresh(w)
	_line(w, Vector3i(0, 0, 0), Vector3i(1, 0, 0), 3)
	var cart := w.place_cart(Vector3i(1, 0, 0))
	w.remove_device(Vector3i(1, 0, 0), false)
	w.step_carts(0.05)
	_ok("its rail taken: the cart is taken off", w.carts.is_empty())


func _save(w: MineWiring) -> void:
	print("save")
	_fresh(w)
	_line(w, Vector3i(0, 0, 0), Vector3i(1, 0, 0), 6)
	var cart := w.place_cart(Vector3i(2, 0, 0), Vector3i(-1, 0, 0))
	cart.speed = 1.5
	var saved := w.to_save()
	w.clear()
	w.restore(JSON.parse_string(JSON.stringify(saved)))
	w._process(0.016)
	var k = w.carts[0] if not w.carts.is_empty() else null
	_ok("the cart comes back on its rail, its way and speed", k != null and k.cell == Vector3i(2, 0, 0)
			and k.dir == Vector3i(-1, 0, 0) and is_equal_approx(k.speed, 1.5))


func _slope(w: MineWiring) -> void:
	print("slope")
	_fresh(w)
	_extra.clear()
	for x in [2, 3]:
		for y in 3:
			_extra[Vector3i(x, y, 0)] = _stone
	_line(w, Vector3i(0, 0, 0), Vector3i(1, 0, 0), 2)
	w.place_device(Vector3i(2, 3, 0), &"rail")
	w.place_device(Vector3i(3, 3, 0), &"rail")
	_ok("the rail before the brick joins the one on it, a course up (%s)" % [WiringRails.links(w, Vector3i(1, 0, 0))],
			WiringRails.links(w, Vector3i(1, 0, 0)).has(Vector3i(1, 3, 0)))
	var cart := w.place_cart(Vector3i(0, 0, 0), Vector3i(1, 0, 0))
	cart.speed = 5.0
	_roll(cart, 3.0)
	_ok("at 5 m/s it climbs to the top end (cell %s, %.2f m/s left)" % [cart.cell, cart.speed],
			cart.cell == Vector3i(3, 3, 0))
	w.remove_cart(cart, false)
	cart = w.place_cart(Vector3i(0, 0, 0), Vector3i(1, 0, 0))
	cart.speed = 1.0
	_roll(cart, 4.0)
	_ok("at 1 m/s it cannot: it rolls back to the bottom end (cell %s)" % cart.cell, cart.cell == Vector3i(0, 0, 0))
	w.remove_cart(cart, false)
	cart = w.place_cart(Vector3i(3, 3, 0), Vector3i(-1, 0, 0))
	cart.speed = 1.0
	var top_speed := 0.0
	for i in 40:
		w.step_carts(0.05)
		top_speed = maxf(top_speed, cart.speed)
	_ok("from the top, going down speeds it up (%.2f m/s at most)" % top_speed, top_speed > 1.3 and cart.cell.y == 0)
	_extra.clear()


func _wired(w: MineWiring) -> void:
	print("wired rails")
	# Booster
	_fresh(w)
	_line(w, Vector3i(0, 0, 0), Vector3i(1, 0, 0), 30)
	w.remove_device(Vector3i(2, 0, 0), false)
	w.place_device(Vector3i(2, 0, 0), &"booster_rail")
	w.place_device(Vector3i(2, 0, 1), &"lever")
	var cart := w.place_cart(Vector3i(2, 0, 0), Vector3i(1, 0, 0))
	w.tick()
	_roll(cart, 0.5)
	_ok("a cart on an unpowered booster: it stays", is_zero_approx(cart.speed) and cart.cell == Vector3i(2, 0, 0))
	w.use_device(Vector3i(2, 0, 1))
	w.tick()
	w.tick()
	var top := 0.0
	for i in 40:
		w.step_carts(0.05)
		top = maxf(top, cart.speed)
	_ok("the lever on: it starts and is pushed on (%.2f m/s at most)" % top, top > 1.0 and cart.cell.x > 2)
	# Switch
	_fresh(w)
	_line(w, Vector3i(0, 0, 0), Vector3i(1, 0, 0), 8)
	_line(w, Vector3i(4, 0, 1), Vector3i(0, 0, 1), 4)
	w.remove_device(Vector3i(4, 0, 0), false)
	w.place_device(Vector3i(4, 0, 0), &"switch_rail")
	w.place_device(Vector3i(4, 0, -1), &"lever")
	w.tick()
	cart = w.place_cart(Vector3i(0, 0, 0), Vector3i(1, 0, 0))
	cart.speed = 4.0
	_roll(cart, 4.0)
	_ok("a switch unpowered: straight on to the end (cell %s)" % cart.cell, cart.cell == Vector3i(7, 0, 0))
	w.remove_cart(cart, false)
	w.use_device(Vector3i(4, 0, -1))
	w.tick()
	w.tick()
	cart = w.place_cart(Vector3i(0, 0, 0), Vector3i(1, 0, 0))
	cart.speed = 4.0
	_roll(cart, 4.0)
	_ok("powered: it takes the turn (cell %s)" % cart.cell, cart.cell == Vector3i(4, 0, 4))
	# Detector
	_fresh(w)
	_line(w, Vector3i(0, 0, 0), Vector3i(1, 0, 0), 12)
	w.remove_device(Vector3i(5, 0, 0), false)
	w.place_device(Vector3i(5, 0, 0), &"detector_rail")
	cart = w.place_cart(Vector3i(0, 0, 0), Vector3i(1, 0, 0))
	cart.speed = 2.0
	var seen := false
	for i in 80:
		w.step_carts(0.05)
		w.tick()
		if int(w.devices[Vector3i(5, 0, 0)].out) == 15:
			seen = true
		if cart.cell.x >= 9:
			break
	_ok("a detector gives 15 while the cart is on it", seen)
	_ok("and 0 once it has passed", int(w.devices[Vector3i(5, 0, 0)].out) == 0)
	# Stop
	_fresh(w)
	_line(w, Vector3i(0, 0, 0), Vector3i(1, 0, 0), 12)
	w.remove_device(Vector3i(5, 0, 0), false)
	w.place_device(Vector3i(5, 0, 0), &"stop_rail")
	w.place_device(Vector3i(5, 0, 1), &"lever")
	cart = w.place_cart(Vector3i(0, 0, 0), Vector3i(1, 0, 0))
	cart.speed = 3.0
	_roll(cart, 3.0)
	_ok("a cart reaching a stop is held there (cell %s)" % cart.cell, cart.cell == Vector3i(5, 0, 0) and cart.held
			and is_zero_approx(cart.speed))
	w.use_device(Vector3i(5, 0, 1))
	w.tick()
	w.tick()
	_roll(cart, 3.0)
	_ok("the lever on: it goes on (cell %s)" % cart.cell, cart.cell.x > 5 and not cart.held)


var _hurt_bodies: Array = []
var _hurts: Array = []


func _m4(w: MineWiring) -> void:
	print("chest, bump, hurt")
	_fresh(w)
	_line(w, Vector3i(0, 0, 0), Vector3i(1, 0, 0), 14)
	var ch := w.place_cart(Vector3i(3, 0, 0), Vector3i(1, 0, 0), "chest")
	_ok("a chest cart has 27 slots", ch != null and ch.kind == "chest" and ch.slots.size() == 27)
	ch.slots[4] = ItemStack.make(&"arrow", 7)
	w.place_device(Vector3i(3, 0, 1), &"item_detector", false, false, 3)   # facing -z: the rail
	WiringKeys.use_hand(w, Vector3i(3, 0, 1), ItemStack.make(&"arrow", 1))
	_ticks_w(w, 8)
	_ok("an item detector facing its rail reads it (arrows: 15)", int(w.devices[Vector3i(3, 0, 1)].out) == 15)
	var saved := w.to_save()
	w.clear()
	w.restore(JSON.parse_string(JSON.stringify(saved)))
	w._process(0.016)
	var k = w.carts[0] if not w.carts.is_empty() else null
	_ok("saved with what is in it", k != null and k.kind == "chest" and k.slots[4] != null and k.slots[4].count == 7)
	# Bump: into a standing cart
	_fresh(w)
	_line(w, Vector3i(0, 0, 0), Vector3i(1, 0, 0), 14)
	var a := w.place_cart(Vector3i(0, 0, 0), Vector3i(1, 0, 0))
	var b := w.place_cart(Vector3i(4, 0, 0), Vector3i(1, 0, 0))
	a.speed = 4.0
	_roll(a, 1.2)
	_ok("into a standing cart: it stops by it, the other goes on (a at %s, b at %s)" % [a.cell, b.cell],
			a.bumps >= 1 and a.cell.x <= 4 and b.cell.x >= 8)
	# Head on
	_fresh(w)
	_line(w, Vector3i(0, 0, 0), Vector3i(1, 0, 0), 14)
	a = w.place_cart(Vector3i(1, 0, 0), Vector3i(1, 0, 0))
	b = w.place_cart(Vector3i(9, 0, 0), Vector3i(-1, 0, 0))
	a.speed = 3.0
	b.speed = 3.0
	_roll(a, 1.5)
	_ok("head on: both turn round (%s, %s)" % [a.dir, b.dir], a.dir == Vector3i(-1, 0, 0) and b.dir == Vector3i(1, 0, 0))
	# Hurt
	_fresh(w)
	_line(w, Vector3i(0, 0, 0), Vector3i(1, 0, 0), 14)
	_hurts.clear()
	WiringFloor.hurt_fn = func(_ww, box: AABB, melees: float, whole := false, skip_above := INF) -> int:
		var n := 0
		for q in _hurt_bodies:
			var f: Vector3 = q
			if f.y < skip_above - 0.05 and AABB(f - Vector3(0.3, 0, 0.3), Vector3(0.6, 1.8, 0.6)).intersects(box):
				n += 1
		if n > 0:
			_hurts.append(melees)
		return n
	a = w.place_cart(Vector3i(0, 0, 0), Vector3i(1, 0, 0))
	_hurt_bodies = [WiringRails.middle(w, Vector3i(6, 0, 0))]
	a.speed = 4.5
	_roll(a, 0.6)
	_ok("at 4 m/s into a body: hurt (%s)" % [_hurts], not _hurts.is_empty())
	_hurts.clear()
	_fresh(w)
	_line(w, Vector3i(0, 0, 0), Vector3i(1, 0, 0), 14)
	a = w.place_cart(Vector3i(0, 0, 0), Vector3i(1, 0, 0))
	a.speed = 4.5
	a.rider = true
	WiringCart.ride_fn = func() -> int: return 0
	for i in 12:
		_hurt_bodies = [a.position + Vector3(0, w._plate * 2.2, 0)]
		w.step_carts(0.05)
	_ok("its rider on top is not hurt", _hurts.is_empty())
	_hurt_bodies = []
	WiringCart.ride_fn = Callable()
	WiringFloor.hurt_fn = Callable()


func _ticks_w(w: MineWiring, n: int) -> void:
	for i in n:
		w.tick()


func _items() -> void:
	print("items")
	_ok("a rail is a device item, the minecart of kind cart; both in the guide",
			ItemCatalog.kind(&"rail") == "device" and ItemCatalog.kind(&"minecart") == "cart"
			and WiringGuide.part_text(&"rail").contains("RAIL") and WiringGuide.part_text(&"minecart").contains("MINECART"))
