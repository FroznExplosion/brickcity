extends RefCounted
## -- --gate=wiring, teleporters (Docs/MineWiring.md 44), in the real mine
## world. Run after the medium parts, or alone with `-- --gate=wiring
## --portals`.
##
## What each check is for:
##   near      two pads 12 studs apart (both loaded): the player on foot
##             stepping on the first stands on the second; a dropped item
##             and a held zombie on the first go too.
##   far       a portal here and one FAR_M away (its ground not loaded): the
##             player walking into the first waits behind the veil (a jump
##             counted as a wait), then stands in front of the far one, on
##             its ground; the view's radii are back as they were.
##   inbox     an item tossed into the near portal while the far side is not
##             loaded waits in the far portal's inbox (gone from here), and
##             comes out in front of it once the player's arrival loads it.
##   biome     at the far side (its sender back home not loaded), an arrival
##             made due now: the test slab is an island with cliffs all round,
##             so the creatures' real pen check finds it shut in and nothing
##             comes (counted); with the pen check answered "free", a creature
##             of home's biome walks out of it.
##   prewarm   at the far side, a portal leading another FAR_M on: standing
##             near it with "Pre-load portal destinations" on, its far side is
##             pinned and built ahead; walking in is then no wait at all.
##             (The far test above runs with it off: in memory only, never
##             saved.)
##   picture   user://dev/wiring_portal.png (the far side).

const FAR_M := 600.0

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
	var z0 := floori(eye.z / stud) + 30
	var s0 := BrickTerrain.surface_plate(x0, z0)
	var ground := floori(float(s0 + 1) / 3.0) * 3 - 1
	var top := ground + 24
	for res in [BrickTerrain.fill_box(Vector3i(x0 - 2, top + 1, z0 - 2), Vector3i(x0 + 21, top + 60, z0 + 13), 0, false),
			BrickTerrain.fill_box(Vector3i(x0 - 2, ground - 15, z0 - 2), Vector3i(x0 + 21, top, z0 + 13), BrickTerrain.MAT_STONE, false)]:
		w.terrain_edited(res)
	await w._frames(30)
	wr.clear()
	await w._frames(2)
	var y := top + 1
	if w.mobs != null:
		w.mobs.auto = false
	# --- near: two pads
	var a := Vector3i(x0 + 2, y, z0 + 2)
	var b := Vector3i(x0 + 14, y, z0 + 2)
	var ok_p: bool = wr.place_device(a, &"teleport_pad") and wr.place_device(b, &"teleport_pad")
	await w._frames(10)
	var on_a: Vector3 = wr.device_box(a).get_center() + Vector3(0, 0.2, 0)
	var on_b: Vector3 = wr.device_box(b).get_center()
	w.set_on_foot(true, on_a)
	await w._frames(30)
	var feet: Vector3 = w.player_feet_local()
	var top_b: float = wr.device_box(b).end.y
	g.check("near: the player on the first pad stands on the second (feet %s, pad top %.2f; %s)" % [feet, top_b, ok_p],
			ok_p and Vector2(feet.x - on_b.x, feet.z - on_b.z).length() < 0.8 and absf(feet.y - top_b) < 0.4)
	# Step off it (in the air: flying) and drop an item on the first.
	w.set_on_foot(false)
	w._fly_to(Vector3((x0 + 8.5) * stud, y * plate + 2.0, (z0 - 4.0) * stud), Vector3(0, 0, 1))
	await w._frames(10)
	var stack := ItemStack.make(&"stone", 3)
	w.drops.spawn(stack, on_a + Vector3(0, 0.3, 0))
	await w._frames(30)
	var moved := false
	for e in w.drops.drops:
		if e.stack == stack and Vector2(e.pos.x - on_b.x, e.pos.z - on_b.z).length() < 0.8:
			moved = true
	g.check("near: a dropped item on the first goes to the second", moved)
	var z = null
	if w.mobs != null:
		z = w.mobs.spawn_zombie(on_a + Vector3(0, 0.05, 0))
		if z != null:
			z.held = true
	await w._frames(30)
	var zf: Vector3 = z.feet() if z != null and is_instance_valid(z) else Vector3.INF
	g.check("near: a zombie on the first goes to the second, on its top (%s, top %.2f)" % [zf, top_b],
			z != null and Vector2(zf.x - on_b.x, zf.z - on_b.z).length() < 1.0 and absf(zf.y - top_b) < 0.5)
	if z != null and is_instance_valid(z) and z.pawn != null:
		z.pawn.health.apply_impact(1000.0, &"")
	# --- far: a portal here, one FAR_M away on its own ground (pre-warm off)
	WorldView.values["portal_prewarm"] = false
	var p1 := Vector3i(x0 + 4, y, z0 + 8)
	var fx := x0 + int(FAR_M / stud)
	var fz := z0 + 8
	var fs := BrickTerrain.surface_plate(fx, fz)
	var fy := floori(float(fs + 1) / 3.0) * 3 + 24
	BrickTerrain.fill_box(Vector3i(fx - 4, fy - 6, fz - 4), Vector3i(fx + 6, fy - 1, fz + 6), BrickTerrain.MAT_STONE, false)
	BrickTerrain.fill_box(Vector3i(fx - 4, fy, fz - 4), Vector3i(fx + 6, fy + 20, fz + 6), 0, false)
	var p2 := Vector3i(fx, fy, fz)
	var ok_far: bool = wr.place_device(p1, &"portal", false, false, 0) and wr.place_device(p2, &"portal", false, false, 0)
	var loaded_before: bool = w.portal_loaded(WiringPortal.exit_of(wr, p2, wr.devices[p2]).feet) if ok_far else true
	var near0: int = w._streamer.near_radius
	var waits0: int = w.portal_waits
	var box1: AABB = wr.device_box(p1)
	# --- inbox: an item tossed into it now waits at the unloaded far end
	var toss := ItemStack.make(&"stone", 5)
	w.drops.spawn(toss, Vector3(box1.get_center().x, box1.position.y + 0.6, box1.get_center().z), Vector3(-1.5, 0.5, 0))
	await w._frames(20)
	var gone := true
	for e in w.drops.drops:
		if e.stack == toss:
			gone = false
	var waiting: int = (wr.devices[p2].get("inbox", []) as Array).size() if ok_far else 0
	g.check("inbox: an item tossed into the portal waits in the far one's inbox (%d waiting, gone here %s)" % [waiting, gone],
			gone and waiting == 1)
	# Walk into it: on foot in its opening, moving -x (into its +x front).
	w.set_on_foot(true, Vector3(box1.get_center().x, box1.position.y + 0.05, box1.get_center().z))
	if w.pawn != null:
		w.pawn.body.velocity = w.global_transform.basis * Vector3(-2, 0, 0)
	var t0 := Time.get_ticks_msec()
	var landed := false
	var ex: Dictionary = WiringPortal.exit_of(wr, p2, wr.devices[p2]) if ok_far else {"feet": Vector3.ZERO}
	for i in 600:
		await w._frames(4)
		if not w.portal_busy and w.portal_waits > waits0:
			var f2: Vector3 = w.player_feet_local()
			if f2 != Vector3.INF and f2.distance_to(ex.feet) < 2.0:
				landed = true
				break
	var secs := (Time.get_ticks_msec() - t0) / 1000.0
	var f3: Vector3 = w.player_feet_local()
	g.check("far: the far side not loaded at first (%s), the jump waited behind the veil (%d waits, %.1f s)"
			% [not loaded_before, w.portal_waits - waits0, w.portal_wait_s], ok_far and not loaded_before and w.portal_waits > waits0)
	g.check("far: the player stands in front of the far portal, on its ground (feet %s, exit %s, %.1f s)" % [f3, ex.feet, secs],
			landed and w.on_foot)
	await w._frames(60)
	var f4: Vector3 = w.player_feet_local()
	g.check("far: a second later still there (did not fall: %.2f m)" % [f4.distance_to(f3)], landed and f4.distance_to(f3) < 1.0)
	g.check("far: the view's radius back (%d, was %d)" % [w._streamer.near_radius, near0], w._streamer.near_radius == near0)
	# (It comes out where the player lands: the player may pick it up at once,
	# so the portal's own count says it came out.)
	g.check("inbox: the far side loaded, the tossed item came out of it (%d delivered)" % int(wr.devices[p2].get("delivered", 0)),
			int(wr.devices[p2].get("delivered", 0)) >= 1 and (wr.devices[p2].get("inbox", []) as Array).is_empty())
	await g._picture(Vector3((fx + 1.5) * stud, fy * plate + 1.0, (fz + 0.5) * stud), Vector3(3.5, 1.6, 2.5), "wiring_portal.png")
	# --- biome: an arrival made due now at the far portal
	var n0: int = w.mobs.mobs.size() if w.mobs != null else 0
	var a0 := int(wr.devices[p2].get("arrivals", 0))
	var home: String = WiringPortal.biome_name(wr, WiringPortal.exit_of(wr, p1, wr.devices[p1]).feet)
	var shut0 := int(wr.devices[p2].get("shut_out", 0))
	wr.devices[p2]["next_arrival"] = 0
	await w._frames(30)
	g.check("biome: on the walled-off test slab the pen check shuts it out (shut out %d, arrivals %d)"
			% [int(wr.devices[p2].get("shut_out", 0)) - shut0, int(wr.devices[p2].get("arrivals", 0)) - a0],
			int(wr.devices[p2].get("shut_out", 0)) == shut0 + 1 and int(wr.devices[p2].get("arrivals", 0)) == a0)
	WiringPortal.free_fn = func(_p: Vector3) -> bool: return true
	wr.devices[p2]["next_arrival"] = 0
	await w._frames(30)
	WiringPortal.free_fn = Callable()
	var n1: int = w.mobs.mobs.size() if w.mobs != null else 0
	g.check("biome: a creature of home's biome (%s: %s) walked out of the far portal (%d arrivals, creatures %d -> %d)"
			% [home, WiringPortal.biome_table().get(home, {}), int(wr.devices[p2].get("arrivals", 0)) - a0, n0, n1],
			int(wr.devices[p2].get("arrivals", 0)) == a0 + 1 and n1 > n0)
	# --- prewarm: a pair from here another FAR_M on, pre-warm on
	WorldView.values["portal_prewarm"] = true
	var p3 := Vector3i(fx, fy, fz + 4)
	var gx := fx + int(FAR_M / stud)
	var gs := BrickTerrain.surface_plate(gx, fz + 4)
	var gy := floori(float(gs + 1) / 3.0) * 3 + 24
	BrickTerrain.fill_box(Vector3i(gx - 4, gy - 6, fz), Vector3i(gx + 6, gy - 1, fz + 10), BrickTerrain.MAT_STONE, false)
	BrickTerrain.fill_box(Vector3i(gx - 4, gy, fz), Vector3i(gx + 6, gy + 20, fz + 10), 0, false)
	var p4 := Vector3i(gx, gy, fz + 4)
	# Beside the new portal, nearer it than the one just come through (the
	# nearest is the one warmed).
	w.set_on_foot(true, Vector3((fx - 1.5) * stud, fy * plate + 0.05, (fz + 5.5) * stud))
	await w._frames(10)
	var ok_w: bool = wr.place_device(p3, &"portal", false, false, 0) and wr.place_device(p4, &"portal", false, false, 0)
	wr.use_device(p3)
	wr.use_device(p4)      # their own channel, apart from the first pair's
	var ex4: Dictionary = WiringPortal.exit_of(wr, p4, wr.devices[p4]) if ok_w else {"feet": Vector3.ZERO}
	var cold: bool = not w.portal_loaded(ex4.feet)
	# Stand near it (not in it) until its far side is built.
	var warm := false
	for i in 300:
		await w._frames(4)
		if w.portal_loaded(ex4.feet):
			warm = true
			break
	g.check("prewarm: standing near a portal, its far side %d studs off is built ahead (cold at first %s, warming %s)"
			% [int(FAR_M / stud), cold, w.portal_warming], ok_w and cold and warm and w.portal_warming == p4)
	var waits1: int = w.portal_waits
	var box3: AABB = wr.device_box(p3)
	w.set_on_foot(true, Vector3(box3.get_center().x, box3.position.y + 0.05, box3.get_center().z))
	var at_far := false
	for i in 100:
		await w._frames(2)
		var f5: Vector3 = w.player_feet_local()
		if f5 != Vector3.INF and f5.distance_to(ex4.feet) < 2.0:
			at_far = true
			break
	g.check("prewarm: walking in, the jump is instant -- no wait (%d waits)" % (w.portal_waits - waits1),
			at_far and w.portal_waits == waits1)
	WorldView.values["portal_prewarm"] = WorldView.DEFAULTS["portal_prewarm"]
