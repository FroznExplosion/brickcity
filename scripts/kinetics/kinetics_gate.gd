extends RefCounted
## KINETICS GATE (Docs/MineKinetics.md 7): `--path . res://scenes/terrain_test.tscn
## -- --gate=kinetic`. Needs a window. In the real world:
##   - a motor under an upright large cog, a lever thrown by the builder's
##     RMB: the cog turns (16 rpm), a cog a diagonal away at 32 the other
##     way, a speedometer on a level line gives its level;
##   - the player on foot on the large cog's disc is carried round its
##     middle at its speed (the angle about the middle after a second, the
##     same distance from it) and turned with it (the view's yaw);
##   - the lever off: it stops, and the player stands still.
## Pictures: kinetic_gears.png, kinetic_gears_later.png (the same view
## 0.4 s apart: the teeth moved), kinetic_ride.png (the player's eyes).

var w
var fails: Array = []
var stud := 0.0
var plate := 0.0


func check(what: String, ok: bool) -> void:
	print("[kinetic-gate] %s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		fails.append(what)


func run(host: Node) -> void:
	w = host
	var wr: MineWiring = w.wiring
	stud = BrickWorld.get_stud_metres()
	plate = BrickWorld.get_plate_metres()
	w._time = 0.5
	w.set_on_foot(false)
	await w._frames(30)
	w.builder.aim_trees = false
	# A flat patch by the spawn: stone under, air over.
	var eye: Vector3 = w._eye()
	var x0 := floori(eye.x / stud) + 6
	var z0 := floori(eye.z / stud)
	var s0 := BrickTerrain.surface_plate(x0, z0)
	var top := floori(float(s0 + 1) / 3.0) * 3 - 1
	for res in [BrickTerrain.fill_box(Vector3i(x0 - 12, top + 1, z0 - 12), Vector3i(x0 + 20, top + 60, z0 + 12), 0, false),
			BrickTerrain.fill_box(Vector3i(x0 - 12, top - 9, z0 - 12), Vector3i(x0 + 20, top, z0 + 12), BrickTerrain.MAT_STONE, false)]:
		w.terrain_edited(res)
	await w._frames(30)
	var y := top + 1
	var motor := Vector3i(x0, y, z0)
	var big := Vector3i(x0, y + 3, z0)
	var small := Vector3i(x0 + 1, y + 3, z0 + 1)
	var lever := Vector3i(x0 - 1, y, z0)
	var ok := wr.place_device(motor, &"motor", false, true, Kinetics.FACE_UP, 0) \
			and wr.place_device(big, &"large_cog", false, true, Kinetics.FACE_UP) \
			and wr.place_device(small, &"cog", false, true, Kinetics.FACE_UP) \
			and wr.place_device(lever, &"lever", false, true)
	# A level line with a speedometer and a lamp, on a motor of its own.
	var m2 := Vector3i(x0 + 8, y, z0)
	var meter := Vector3i(x0 + 10, y, z0)
	ok = ok and wr.place_device(m2, &"motor", false, true, 0, 3) \
			and wr.place_device(Vector3i(x0 + 9, y, z0), &"shaft", false, true, 0) \
			and wr.place_device(meter, &"speedometer", false, true, 0) \
			and wr.place_device(Vector3i(x0 + 11, y, z0), &"cog", false, true, 0) \
			and wr.place_device(Vector3i(x0 + 10, y, z0 + 1), &"lamp", false, true) \
			and wr.place_device(Vector3i(x0 + 8, y, z0 - 1), &"lever", false, true)
	check("the parts placed in the world", ok)
	await w._frames(10)
	_hold(&"stone")
	await _rmb(wr, lever)
	await _rmb(wr, Vector3i(x0 + 8, y, z0 - 1))
	await w._frames(30)
	check("a lever by RMB: the large cog turns at 16 rpm (%.0f)" % Kinetics.rpm_of(wr.devices[big]),
			is_equal_approx(Kinetics.rpm_of(wr.devices[big]), 16.0))
	check("the cog a diagonal away at 32 the other way (%.0f)" % Kinetics.rpm_of(wr.devices[small]),
			is_equal_approx(Kinetics.rpm_of(wr.devices[small]), -32.0))
	check("the speedometer at 128 rpm gives 8 (%d), the lamp beside it lit" % int(wr.devices[meter].out),
			int(wr.devices[meter].out) == 8 and bool(wr.devices[Vector3i(x0 + 10, y, z0 + 1)].get("lit", false)))
	var mid: Vector3 = wr.device_box(big).get_center()
	var look := Vector3(mid.x + 2.6, mid.y + 1.6, mid.z + 2.6)
	await _picture(mid, look - mid, "kinetic_gears.png")
	await _shot_again("kinetic_gears_later.png", 0.4)
	# On foot on the disc, a stud and a bit from its middle.
	var disc_top: float = mid.y + float(wr.device_box(big).size.y) * 0.2
	var feet := Vector3(mid.x + stud * 1.1, disc_top + 0.02, mid.z)
	w.set_on_foot(true, feet)
	w.player.drive_uncaptured = true
	await w._frames(20)
	var f0: Vector3 = w.player_feet_local()
	var yaw0: float = w.pawn.intents.look_yaw
	var t0 := Time.get_ticks_msec()
	await w._frames(60)
	var f1: Vector3 = w.player_feet_local()
	var yaw1: float = w.pawn.intents.look_yaw
	var dt := (Time.get_ticks_msec() - t0) / 1000.0
	var a0 := atan2(-(f0.z - mid.z), f0.x - mid.x)
	var a1 := atan2(-(f1.z - mid.z), f1.x - mid.x)
	var turned := wrapf(a1 - a0, -PI, PI)
	var want := 16.0 * TAU / 60.0 * dt
	var r0 := Vector2(f0.x - mid.x, f0.z - mid.z).length()
	var r1 := Vector2(f1.x - mid.x, f1.z - mid.z).length()
	print("[kinetic-gate] ride: %.2f s, carried %.0f deg about the middle (the cog %.0f), radius %.2f -> %.2f m, view turned %.0f deg" % [
			dt, rad_to_deg(turned), rad_to_deg(want), r0, r1, rad_to_deg(wrapf(yaw1 - yaw0, -PI, PI))])
	check("standing on it: carried round its middle at its speed (within a third)",
			absf(turned - want) < want / 3.0 and absf(r1 - r0) < 0.15)
	check("  and turned with it (the view's yaw, within a third)", absf(wrapf(yaw1 - yaw0, -PI, PI) - want) < want / 3.0)
	await w._shot(UserPaths.DEV + "kinetic_ride.png")
	await _rmb(wr, lever)
	await w._frames(30)
	var g0: Vector3 = w.player_feet_local()
	await w._frames(40)
	var g1: Vector3 = w.player_feet_local()
	check("the lever off: it stops, the player stands still", Kinetics.rpm_of(wr.devices[big]) == 0.0
			and Vector2(g1.x - g0.x, g1.z - g0.z).length() < 0.03)
	w.set_on_foot(false)
	print("[kinetic-gate] %s" % ("KINETIC-GATE PASS" if fails.is_empty() else "KINETIC-GATE FAIL: " + "; ".join(fails)))
	w.get_tree().quit(0 if fails.is_empty() else 1)


func _hold(id: StringName) -> void:
	var inv: Inventory = w.builder.inv
	if not inv.select_item(id):
		inv.pick(id)


func _rmb(wr: MineWiring, c: Vector3i) -> void:
	w.builder.target = {"device": c, "position": wr.device_box(c).get_center()}
	w.builder.place_target()
	await w._frames(10)


func _picture(mid: Vector3, off: Vector3, file: String) -> void:
	var cam_at := mid + off
	var d := (mid - cam_at).normalized()
	w._fly_to(cam_at - Vector3(0, 1.6, 0), Vector3(d.x, 0, d.z))
	w.walker.pitch = asin(clampf(d.y, -1.0, 1.0))
	if w._hud_layer != null:
		w._hud_layer.visible = false
	await w._frames(40)
	await w._shot(UserPaths.DEV + file)


func _shot_again(file: String, seconds: float) -> void:
	await w.get_tree().create_timer(seconds).timeout
	await w._shot(UserPaths.DEV + file)
	if w._hud_layer != null:
		w._hud_layer.visible = true
