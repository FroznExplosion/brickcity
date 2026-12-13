extends RefCounted
## -- --gate=wiring, minecarts (Docs/MineWiring.md 45), in the real mine
## world. Run after the teleporters, or alone with `-- --gate=wiring --carts`.
##
## What each check is for:
##   lay       rails in an L laid on the plateau take their shapes (a curve at
##             the corner); RMB with a minecart on the first rail sets one.
##   ride      RMB on the cart: the player gets in; W held (WiringCart.ride_fn,
##             no real keys in a gate): it rolls round the corner with the
##             player on it -- the player's feet stay with the cart.
##   out       out (what jump does): the player stands beside the cart.
##   take      LMB on the cart: it is taken back.
##   picture   user://dev/wiring_cart.png.

var g = null
var w: Node = null


func run(gate) -> void:
	g = gate
	w = gate.w
	var wr: MineWiring = w.wiring
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	w.set_on_foot(false)
	await w._frames(10)
	var eye: Vector3 = w._eye()
	var x0 := floori(eye.x / stud) - 30
	var z0 := floori(eye.z / stud) + 50
	var s0 := BrickTerrain.surface_plate(x0, z0)
	var ground := floori(float(s0 + 1) / 3.0) * 3 - 1
	var top := ground + 24
	for res in [BrickTerrain.fill_box(Vector3i(x0 - 2, top + 1, z0 - 2), Vector3i(x0 + 21, top + 60, z0 + 21), 0, false),
			BrickTerrain.fill_box(Vector3i(x0 - 2, ground - 15, z0 - 2), Vector3i(x0 + 21, top, z0 + 21), BrickTerrain.MAT_STONE, false)]:
		w.terrain_edited(res)
	await w._frames(30)
	wr.clear()
	await w._frames(2)
	var y := top + 1
	# --- an L of rails: 12 along +x, then 10 along +z
	for i in 12:
		wr.place_device(Vector3i(x0 + 2 + i, y, z0 + 2), &"rail")
	for i in 10:
		wr.place_device(Vector3i(x0 + 13, y, z0 + 3 + i), &"rail")
	await w._frames(6)
	var corner := WiringRails.shape(wr, Vector3i(x0 + 13, y, z0 + 2))
	g.check("lay: an L of rails, the corner a curve (%s)" % [corner], corner[0] != -corner[1])
	var first := Vector3i(x0 + 2, y, z0 + 2)
	w._fly_to(Vector3((x0 + 2.5) * stud, y * plate + 1.2, (z0 - 2.0) * stud), Vector3(0, 0, 1))
	await w._frames(6)
	g._hold(&"minecart")
	w.builder.target = {"device": first, "position": WiringRails.middle(wr, first)}
	var set_ok: bool = w.builder.place_target()
	g.check("lay: RMB with a minecart on the first rail sets one there (%s, %d carts)" % [set_ok, wr.carts.size()],
			set_ok and wr.carts.size() == 1)
	if wr.carts.is_empty():
		return
	var cart: WiringCart = wr.carts[0]
	# --- ride: in, W held, round the corner
	w.set_on_foot(true, WiringRails.middle(wr, first) + Vector3(-stud, 0.05, 0))
	await w._frames(10)
	w.builder.target = {"cart": cart, "position": cart.position}
	var in_ok: bool = w.builder.place_target()
	g.check("ride: RMB on the cart gets the player in", in_ok and w.riding_cart == cart and cart.rider)
	WiringCart.ride_fn = func() -> int: return 1
	var with_it := true
	for i in 180:
		await w._frames(2)
		var f: Vector3 = w.player_feet_local()
		if f.distance_to(cart.position) > 1.0:
			with_it = false
		if cart.dir == Vector3i(0, 0, 1) and cart.cell.z >= z0 + 8:
			break
	WiringCart.ride_fn = Callable()
	g.check("ride: W held, it rolls round the corner with the player on it (cell %s, speed %.1f, feet stayed with it %s)"
			% [cart.cell, cart.speed, with_it], cart.dir == Vector3i(0, 0, 1) and cart.cell.z >= z0 + 4 and with_it)
	await g._picture(cart.position + Vector3(0, 0.4, 0), Vector3(-2.5, 1.8, -2.0), "wiring_cart.png")
	# --- out
	w._leave_cart()
	await w._frames(10)
	var f2: Vector3 = w.player_feet_local()
	g.check("out: the player stands beside the cart (%.2f m off)" % Vector2(f2.x - cart.position.x, f2.z - cart.position.z).length(),
			w.riding_cart == null and not cart.rider and Vector2(f2.x - cart.position.x, f2.z - cart.position.z).length() < 1.2)
	# --- take
	w.builder.target = {"cart": cart, "position": cart.position}
	w.builder.break_target()
	await w._frames(4)
	g.check("take: LMB takes the cart back", wr.carts.is_empty())
