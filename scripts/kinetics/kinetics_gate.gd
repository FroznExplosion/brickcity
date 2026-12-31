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
##
## K2 (section 8):
##   - a water source over one side of a water wheel: the falling water (and
##     the stream it makes under the wheel) turns it, and the shaft after it;
##   - a fan stood up on a motor at 128 rpm, the player on foot on it: lifted
##     (2 m at least in a second and a half); the motor off, down again;
##   - a millstone turning, a brick of stone dropped on its top: taken in and
##     ground to gravel;
##   - a mechanical drill facing a stone pillar of the world's ground: the
##     brick in front gone.
## Pictures: kinetic_wheel.png, kinetic_machines.png.
##
## K3 (section 9), in a row on the patch's -z side:
##   - a windmill on a stone tower, clear round: 16 rpm through the shaft
##     hanging on its axle;
##   - a line of belts on a motor (32 rpm): the player on foot on it carried
##     along +z; a brick of stone dropped on its start ridden into a
##     millstone at its end;
##   - a mechanical bearing on a motor, a real placed 2x1 on it: turned a
##     quarter left, still one placed brick;
##   - a rope pulley on a ledge turned by a hand crank on its axle: the
##     placed brick under its rope wound up off the ground, then let down.
## Picture: kinetic_k3.png.
##
## K6 (section 12), on a stone platform two courses up on the +x, +z side
## (out of the K2 water's way):
##   - a flat belt, three sloped belts a course up and a flat one at the
##     top on a motor: the player on foot on a slope carried up it, a brick
##     of stone dropped on the bottom ridden up to the top;
##   - a drawbridge: a deck of three lapped bricks over a pit on a hinge
##     bearing, a motor and a gearshift behind it, each on a lever: the
##     gearshift's lever on and the motor's: the deck rises a quarter turn,
##     off the grid; the gearshift's off: down, laid as the same bricks;
##   - a windmill on a tower with a cross of bricks on its front: its sails,
##     lifted and turning at the wind's speed; a brick put in their sweep: it
##     stops, they turn on to a half turn and are laid there.
## Pictures: kinetic_slope.png, kinetic_drawbridge.png (raised),
## kinetic_sails.png, kinetic_sails_later.png.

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
	await _k2(wr, x0, y, z0)
	await _k3(wr, x0, y, z0)
	await _k6(wr, x0, y, z0)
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


## A picture of the world only: every HUD layer hidden, and the pawn's gun and
## arms hidden just before each frame is drawn (the player's view shows them
## again every frame). `_clean(false)` puts it all back.
var _hidden: Array = []
var _hide_gun := Callable()


func _clean(on: bool, hud := false) -> void:
	if on:
		_clean(false)
		if not hud:
			for n in w.get_tree().root.find_children("*", "CanvasLayer", true, false):
				if (n as CanvasLayer).visible:
					_hidden.append(n)
					(n as CanvasLayer).visible = false
		_hide_gun = func() -> void:
			if w.view != null:
				for r in [w.view.rig, w.view.arms]:
					if r != null and is_instance_valid(r):
						(r as Node3D).visible = false
		RenderingServer.frame_pre_draw.connect(_hide_gun)
		return
	for n in _hidden:
		if is_instance_valid(n):
			(n as CanvasLayer).visible = true
	_hidden = []
	if _hide_gun.is_valid() and RenderingServer.frame_pre_draw.is_connected(_hide_gun):
		RenderingServer.frame_pre_draw.disconnect(_hide_gun)
	_hide_gun = Callable()


func _picture(mid: Vector3, off: Vector3, file: String) -> void:
	var cam_at := mid + off
	var d := (mid - cam_at).normalized()
	w._fly_to(cam_at - Vector3(0, 1.6, 0), Vector3(d.x, 0, d.z))
	# After a ride on foot the pawn's camera follows the flight (keep_view):
	# the picture is the walker's own.
	w.walker.camera.current = true
	w.walker.pitch = asin(clampf(d.y, -1.0, 1.0))
	_clean(true)
	await w._frames(40)
	await w._shot(UserPaths.DEV + file)
	_clean(false)


func _shot_again(file: String, seconds: float) -> void:
	await w.get_tree().create_timer(seconds).timeout
	_clean(true)
	await w._frames(2)
	await w._shot(UserPaths.DEV + file)
	_clean(false)


# --- K2 ------------------------------------------------------------------------------

func _k2(wr: MineWiring, x0: int, y: int, z0: int) -> void:
	# A water wheel (axis x), a shaft after it; a source two courses over the
	# cell on its +z side: the water falls past that side.
	var wheel := Vector3i(x0 + 2, y + 3, z0 + 8)
	var shaft := Vector3i(x0 + 3, y + 3, z0 + 8)
	var ok := wr.place_device(wheel, &"water_wheel", false, true, 0) and wr.place_device(shaft, &"shaft", false, true, 0)
	# An upright fan on a motor (128 rpm), its lever.
	var fmotor := Vector3i(x0 - 6, y, z0 - 6)
	var fan := Vector3i(x0 - 6, y + 3, z0 - 6)
	var flever := Vector3i(x0 - 7, y, z0 - 6)
	ok = ok and wr.place_device(fmotor, &"motor", false, true, Kinetics.FACE_UP, 3) \
			and wr.place_device(fan, &"fan", false, true, Kinetics.FACE_UP) \
			and wr.place_device(flever, &"lever", false, true)
	# A millstone on a motor (32 rpm), and a drill on one facing a stone pillar.
	var mmotor := Vector3i(x0 + 4, y, z0 - 6)
	var mill := Vector3i(x0 + 4, y + 3, z0 - 6)
	var dmotor := Vector3i(x0 + 11, y, z0 - 6)
	var drill := Vector3i(x0 + 12, y, z0 - 6)
	ok = ok and wr.place_device(mmotor, &"motor", false, true, Kinetics.FACE_UP, 1) \
			and wr.place_device(mill, &"millstone", false, true, Kinetics.FACE_UP) \
			and wr.place_device(Vector3i(x0 + 5, y, z0 - 6), &"lever", false, true) \
			and wr.place_device(dmotor, &"motor", false, true, 0, 1) \
			and wr.place_device(drill, &"mechanical_drill", false, true, 0) \
			and wr.place_device(Vector3i(x0 + 10, y, z0 - 6), &"lever", false, true)
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(x0 + 13, y, z0 - 6), Vector3i(x0 + 13, y + 5, z0 - 6), BrickTerrain.MAT_STONE, false))
	check("K2: the wheel, fan, millstone and drill placed", ok)
	await w._frames(10)
	# The water.
	@warning_ignore("integer_division")
	var course := (y + 3) / 3
	BrickFluid.place(Vector3i(x0 + 2, course + 2, z0 + 9), 1, BrickFluid.SOURCE, 3)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 12000 and absf(Kinetics.rpm_of(wr.devices[wheel])) < 1.0:
		await w._frames(10)
	var wr_rpm := Kinetics.rpm_of(wr.devices[wheel])
	print("[kinetic-gate] the wheel: %.0f rpm after %.1f s" % [wr_rpm, (Time.get_ticks_msec() - t0) / 1000.0])
	check("water falling past a water wheel turns it (%.0f rpm), and the shaft after it" % wr_rpm,
			wr_rpm > 0.0 and is_equal_approx(Kinetics.rpm_of(wr.devices[shaft]), wr_rpm))
	await w._frames(180)    # the water's mesh catches up
	var wmid: Vector3 = wr.device_box(wheel).get_center()
	await _picture(wmid, Vector3(2.6, 1.6, 2.4), "kinetic_wheel.png")
	if w._hud_layer != null:
		w._hud_layer.visible = true
	# The fan lift.
	var ftop: Vector3 = wr.device_box(fan).get_center() + Vector3(0, wr.device_box(fan).size.y * 0.5 + 0.02, 0)
	w.set_on_foot(true, ftop)
	w.player.drive_uncaptured = true
	await w._frames(30)
	var h0: float = w.player_feet_local().y
	await _rmb(wr, flever)
	var hi := h0
	var t1 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t1 < 1500:
		await w._frames(5)
		hi = maxf(hi, w.player_feet_local().y)
	print("[kinetic-gate] the fan lift: up %.2f m in 1.5 s" % (hi - h0))
	check("an upright fan at 128 rpm lifts the player on it (%.1f m)" % (hi - h0), hi - h0 > 2.0)
	await _rmb(wr, flever)
	await w._frames(120)
	var h2: float = w.player_feet_local().y
	check("the motor off: the player comes down (%.1f m over the fan)" % (h2 - h0), h2 - h0 < 0.5)
	w.set_on_foot(false)
	# The millstone: a brick of stone dropped on its top.
	await _rmb(wr, Vector3i(x0 + 5, y, z0 - 6))
	await _rmb(wr, Vector3i(x0 + 10, y, z0 - 6))
	var mtop: Vector3 = wr.device_box(mill).get_center() + Vector3(0, 0.6, 0)
	w.drops.spawn(ItemStack.make(&"stone", 12), mtop)
	var gravel := 0
	var t2 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t2 < 5000 and gravel == 0:
		await w._frames(10)
		for st in wr.devices[mill].get("slots", []):
			if st != null and (st as ItemStack).id == &"gravel":
				gravel += (st as ItemStack).count
	check("a brick of stone dropped on a turning millstone: taken in, ground to gravel (%d)" % gravel, gravel == 12)
	var bit := Vector3i(x0 + 13, y + 1, z0 - 6)
	var t3 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t3 < 4000 and BrickTerrain.solid_at(bit.x, bit.y, bit.z) != 0:
		await w._frames(10)
	check("a mechanical drill at 32 rpm breaks the world's stone in front (%s)" % str(wr.devices[drill].get("last", "")),
			BrickTerrain.solid_at(bit.x, bit.y, bit.z) == 0)
	var mmid: Vector3 = wr.device_box(mill).get_center()
	await _picture(mmid, Vector3(-2.5, 2.0, 3.5), "kinetic_machines.png")
	if w._hud_layer != null:
		w._hud_layer.visible = true


# --- K3 ------------------------------------------------------------------------------

func _lay_brick(lo: Vector3i, sx: int, sz: int, mat: int) -> void:
	var res: Dictionary = BrickTerrain.fill_box(lo, lo + Vector3i(sx - 1, 2, sz - 1), mat, false)
	BrickTerrain.mark_placed(lo, lo + Vector3i(sx - 1, 2, sz - 1), mat)
	w.terrain_edited(res)


func _is_brick(lo: Vector3i, sx: int, sz: int) -> bool:
	for x in range(lo.x, lo.x + sx):
		for z in range(lo.z, lo.z + sz):
			if BrickTerrain.placed_rect(x, floori(lo.y / 3.0), z) != Vector4i(lo.x, lo.z, sx, sz):
				return false
			for p in 3:
				if BrickTerrain.solid_at(x, lo.y + p, z) == 0:
					return false
	return true


func _k3(wr: MineWiring, x0: int, y: int, z0: int) -> void:
	var zr := z0 - 10
	var stone := BrickTerrain.MAT_STONE
	var dark := BrickTerrain.MAT_DARK_STONE
	# The windmill on a tower three courses tall.
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(x0 - 8, y, zr), Vector3i(x0 - 8, y + 8, zr), stone, false))
	var mill_w := Vector3i(x0 - 8, y + 9, zr)
	var wshaft := Vector3i(x0 - 7, y + 9, zr)
	var ok := wr.place_device(mill_w, &"windmill", false, true, 1) and wr.place_device(wshaft, &"shaft", false, true, 0)
	# Belts on a motor, running +z into a millstone.
	var bmotor := Vector3i(x0 - 2, y, zr)
	var blever := Vector3i(x0 - 2, y, zr - 1)
	ok = ok and wr.place_device(bmotor, &"motor", false, true, 0, 1) and wr.place_device(blever, &"lever", false, true)
	for i in 4:
		ok = ok and wr.place_device(Vector3i(x0 - 1, y, zr + i), &"belt", false, true, 2)
	var bmill := Vector3i(x0 - 1, y, zr + 4)
	ok = ok and wr.place_device(bmill, &"millstone", false, true, Kinetics.FACE_UP)
	# K5: belts on their own motor running +z into a chest (2 x 2 studs on its
	# lattice: the belts reach its near edge).
	var cblock := Vector3i(floori((x0 - 4) / 2.0), y, ceili((zr + 4) / 2.0))
	var cz := cblock.z * 2
	ok = ok and wr.place_device(Vector3i(x0 - 5, y, zr), &"motor", false, true, 0, 1) \
			and wr.place_device(Vector3i(x0 - 5, y, zr - 1), &"lever", false, true)
	for z in range(zr, cz):
		ok = ok and wr.place_device(Vector3i(x0 - 4, y, z), &"belt", false, true, 2)
	ok = ok and w.chests.place(cblock)
	var ckey := MineChests.key_of(cblock)
	# A bearing on a motor, a real 2x1 on it.
	var amotor := Vector3i(x0 + 6, y, zr)
	var bearing := Vector3i(x0 + 6, y + 3, zr)
	var alever := Vector3i(x0 + 5, y, zr)
	ok = ok and wr.place_device(amotor, &"motor", false, true, Kinetics.FACE_UP, 0) \
			and wr.place_device(bearing, &"mechanical_bearing", false, true, 0) \
			and wr.place_device(alever, &"lever", false, true)
	# A rope pulley on a ledge, a hand crank on its axle, a brick under its rope.
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(x0 + 12, y, zr), Vector3i(x0 + 12, y + 8, zr + 1), stone, false))
	var pulley := Vector3i(x0 + 12, y + 9, zr)
	var crank := Vector3i(x0 + 12, y + 9, zr + 1)
	ok = ok and wr.place_device(pulley, &"rope_pulley", false, true, 0) \
			and wr.place_device(crank, &"hand_crank", false, true, 2)
	check("K3: the windmill, belts, bearing and pulley placed", ok)
	await w._frames(10)
	_lay_brick(Vector3i(x0 + 6, y + 6, zr), 2, 1, dark)
	_lay_brick(Vector3i(x0 + 13, y, zr), 1, 1, dark)
	await w._frames(30)
	# The windmill.
	var wind := KineticMachines.wind_rpm_at(wr, mill_w)
	check("a windmill on a tower, clear round: %.0f rpm for its height through its shaft (%.0f; %s)" % [wind,
			Kinetics.rpm_of(wr.devices[wshaft]), wr.readout({"device": mill_w})],
			is_equal_approx(absf(Kinetics.rpm_of(wr.devices[wshaft])), wind) and wind >= 16.0)
	# The belt: the player on foot on it.
	await _rmb(wr, blever)
	await w._frames(10)
	var btop: Vector3 = wr.device_box(Vector3i(x0 - 1, y, zr)).get_center() + Vector3(0, plate * 0.5 + 0.02, 0)
	w.set_on_foot(true, btop)
	w.player.drive_uncaptured = true
	await w._frames(20)
	var f0: Vector3 = w.player_feet_local()
	var t0 := Time.get_ticks_msec()
	await w._frames(45)
	var f1: Vector3 = w.player_feet_local()
	var dt := (Time.get_ticks_msec() - t0) / 1000.0
	var want := 32.0 * TAU / 60.0 * float(Kinetics.RADIUS.belt) * stud * dt
	print("[kinetic-gate] the belt: carried %.2f m along z, %.2f across in %.2f s (its top %.2f m)" % [f1.z - f0.z, f1.x - f0.x, dt, want])
	check("on foot on a belt: carried the way it runs (%.2f m of %.2f)" % [f1.z - f0.z, want],
			f1.z - f0.z > want * 0.6 and absf(f1.x - f0.x) < 0.1)
	w.set_on_foot(false)
	# Away from the belt: the player would pick the drop up.
	w._fly_to(btop + Vector3(0, 6.0, 8.0), Vector3(0, 0, -1))
	await w._frames(10)
	w.drops.spawn(ItemStack.make(&"stone", 12), wr.device_box(Vector3i(x0 - 1, y, zr)).get_center() + Vector3(0, 0.3, 0))
	var fed := 0
	var t1 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t1 < 8000 and fed == 0:
		await w._frames(10)
		for st in wr.devices[bmill].get("slots", []):
			if st != null and (st as ItemStack).id == &"stone":
				fed += (st as ItemStack).count
	print("[kinetic-gate] the belt fed the millstone after %.1f s" % ((Time.get_ticks_msec() - t1) / 1000.0))
	check("a brick of stone dropped on the belt rides into the millstone at its end (%d)" % fed, fed == 12)
	# K5: the chest's belts.
	await _rmb(wr, Vector3i(x0 - 5, y, zr - 1))
	await w._frames(10)
	w.drops.spawn(ItemStack.make(&"stone", 7), wr.device_box(Vector3i(x0 - 4, y, zr)).get_center() + Vector3(0, 0.3, 0))
	var in_chest := 0
	var tc := Time.get_ticks_msec()
	while Time.get_ticks_msec() - tc < 10000 and in_chest == 0:
		await w._frames(10)
		for st in w.chests.slots_of(ckey):
			if st != null and (st as ItemStack).id == &"stone":
				in_chest += (st as ItemStack).count
	print("[kinetic-gate] the belt filled the chest after %.1f s" % ((Time.get_ticks_msec() - tc) / 1000.0))
	check("K5: a drop on a belt rides into the chest at its end (%d of 7)" % in_chest, in_chest == 7)
	await _rmb(wr, Vector3i(x0 - 5, y, zr - 1))
	# The bearing.
	check("a real 2x1 stands on the bearing", _is_brick(Vector3i(x0 + 6, y + 6, zr), 2, 1))
	await _rmb(wr, alever)
	var t2 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t2 < 4000 and int(wr.devices[bearing].get("turns", 0)) == 0:
		await w._frames(2)
	await _rmb(wr, alever)
	await w._frames(20)
	var turns := int(wr.devices[bearing].get("turns", 0))
	var r1 := WiringTurns.turn_rect(Vector4i(x0 + 6, zr, 2, 1), WiringTurns.pivot(wr, bearing), -1)
	check("the bearing turned it a quarter left, still one placed brick (turns %d, now %s)" % [turns, r1],
			turns == 3 and _is_brick(Vector3i(r1.x, y + 6, r1.y), r1.z, r1.w))
	# The pulley.
	wr.use_device(crank, "use")
	var t3 := Time.get_ticks_msec()
	var up := 0
	while Time.get_ticks_msec() - t3 < 3000:
		await w._frames(5)
		for k in range(1, 4):
			if _is_brick(Vector3i(x0 + 13, y + 3 * k, zr), 1, 1):
				up = maxi(up, k)
	await w._frames(30)
	check("a hand crank on the pulley's axle: the brick wound up off the ground, still placed (%d courses)" % up,
			up >= 1 and not _is_brick(Vector3i(x0 + 13, y, zr), 1, 1))
	var pmid: Vector3 = wr.device_box(bearing).get_center()
	await _picture(Vector3(pmid.x - 5.0 * stud, pmid.y + 0.4, pmid.z), Vector3(0.0, 2.4, 4.6), "kinetic_k3.png")
	if w._hud_layer != null:
		w._hud_layer.visible = true
	wr.use_device(crank, "use2")
	var t4 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t4 < 4000 and not _is_brick(Vector3i(x0 + 13, y, zr), 1, 1):
		await w._frames(5)
	check("shift + RMB on the crank: let back down to the ground", _is_brick(Vector3i(x0 + 13, y, zr), 1, 1))


# --- K6 (Docs/MineKinetics.md 12) ----------------------------------------------------------

func _k6(wr: MineWiring, x0: int, y: int, z0: int) -> void:
	var stone := BrickTerrain.MAT_STONE
	var dark := BrickTerrain.MAT_DARK_STONE
	var py := y + 6
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(x0 + 9, y, z0 + 1), Vector3i(x0 + 20, py - 1, z0 + 12), stone, false))
	await w._frames(10)
	# The sloped belts: +z, up three plates, a wall at the top's end.
	var xs := x0 + 18
	var zb := z0 + 3
	var ok := wr.place_device(Vector3i(xs - 1, py, zb), &"motor", false, true, 0, 1) \
			and wr.place_device(Vector3i(xs - 2, py, zb), &"lever", false, true) \
			and wr.place_device(Vector3i(xs, py, zb), &"belt", false, true, 2)
	for i in 3:
		if i > 0:
			w.terrain_edited(BrickTerrain.fill_box(Vector3i(xs, py, zb + 1 + i), Vector3i(xs, py + i - 1, zb + 1 + i), stone, false))
		ok = ok and wr.place_device(Vector3i(xs, py + i, zb + 1 + i), &"belt_slope", false, true, 2)
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(xs, py, zb + 4), Vector3i(xs, py + 2, zb + 4), stone, false))
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(xs, py + 3, zb + 5), Vector3i(xs, py + 8, zb + 5), stone, false))
	ok = ok and wr.place_device(Vector3i(xs, py + 3, zb + 4), &"belt", false, true, 2)
	# The drawbridge: motor, gearshift, hinge facing +x; the deck out along +z
	# over a pit, two 2x3 bricks and a 2x4 lapping them.
	var xh := x0 + 12
	var zh := z0 + 3
	var hinge := Vector3i(xh, py, zh)
	var mlever := Vector3i(xh - 3, py, zh)
	var slever := Vector3i(xh - 1, py, zh - 1)
	ok = ok and wr.place_device(Vector3i(xh - 2, py, zh), &"motor", false, true, 0, 0) \
			and wr.place_device(Vector3i(xh - 1, py, zh), &"gearshift", false, true, 0) \
			and wr.place_device(hinge, &"hinge_bearing", false, true, 0) \
			and wr.place_device(mlever, &"lever", false, true) \
			and wr.place_device(slever, &"lever", false, true)
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(xh + 1, py - 6, zh + 1), Vector3i(xh + 2, py - 1, zh + 4), 0, false))
	var deck := [[Vector3i(xh + 1, py, zh), 2, 3], [Vector3i(xh + 1, py, zh + 3), 2, 3], [Vector3i(xh + 1, py + 3, zh + 1), 2, 4]]
	for b in deck:
		_lay_brick(b[0], b[1], b[2], dark)
	# The windmill on a tower, a cross of bricks on its front (x = xw - 1).
	var xw := x0 + 15
	var zw := z0 + 9
	var wy := py + 12
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(xw, py, zw), Vector3i(xw, wy - 1, zw), stone, false))
	var mill_w := Vector3i(xw, wy, zw)
	var wshaft := Vector3i(xw + 1, wy, zw)
	ok = ok and wr.place_device(mill_w, &"windmill", false, true, 1) and wr.place_device(wshaft, &"shaft", false, true, 0)
	var sails := [[Vector3i(xw - 1, wy, zw - 3), 1, 7], [Vector3i(xw - 1, wy + 3, zw), 1, 1], [Vector3i(xw - 1, wy + 6, zw), 1, 1],
			[Vector3i(xw - 1, wy - 3, zw), 1, 1], [Vector3i(xw - 1, wy - 6, zw), 1, 1]]
	for b in sails:
		_lay_brick(b[0], b[1], b[2], BrickTerrain.MAT_STONE)
	check("K6: the sloped belts, the drawbridge and the windmill's sails placed", ok)
	await w._frames(30)

	# The sloped belts: on foot on the lowest slope.
	await _rmb(wr, Vector3i(xs - 2, py, zb))
	await w._frames(10)
	var sb: AABB = wr.device_box(Vector3i(xs, py, zb + 1))
	w.set_on_foot(true, Vector3(sb.get_center().x, sb.position.y + plate * 1.5 + 0.05, sb.position.z + stud * 0.4))
	w.player.drive_uncaptured = true
	await w._frames(15)
	var f0: Vector3 = w.player_feet_local()
	await w._frames(40)
	var f1: Vector3 = w.player_feet_local()
	print("[kinetic-gate] the sloped belt: carried %.2f m along z and %.2f m up" % [f1.z - f0.z, f1.y - f0.y])
	check("K6: on foot on a sloped belt: carried up it (%.2f m along, %.2f m up)" % [f1.z - f0.z, f1.y - f0.y],
			f1.z - f0.z > 0.15 and f1.y - f0.y > 0.04)
	w.set_on_foot(false)
	w._fly_to(sb.get_center() + Vector3(3.0, 3.0, 0.0), Vector3(-1, 0, 0))
	await w._frames(10)
	w.drops.spawn(ItemStack.make(&"stone", 3), wr.device_box(Vector3i(xs, py, zb)).get_center() + Vector3(0, 0.2, 0))
	var top_y := float(py + 4) * plate
	var got_up := false
	var tu := Time.get_ticks_msec()
	var dpos := Vector3.ZERO
	while Time.get_ticks_msec() - tu < 9000 and not got_up:
		await w._frames(10)
		for dr in w.drops.drops:
			if (dr.stack as ItemStack).id == &"stone" and absf(dr.pos.x - sb.get_center().x) < stud:
				dpos = dr.pos
				got_up = got_up or (dr.pos.z > (zb + 4) * stud and dr.pos.y > top_y - plate * 1.5)
	print("[kinetic-gate] the drop up the slope: at %s after %.1f s (the top belt %.2f m)" % [dpos, (Time.get_ticks_msec() - tu) / 1000.0, top_y])
	check("K6: a brick of stone dropped on the bottom belt rides up the slope to the top", got_up)
	await _picture(sb.get_center() + Vector3(0, 0.2, stud * 1.5), Vector3(2.6, 1.4, -0.6), "kinetic_slope.png")
	await _rmb(wr, Vector3i(xs - 2, py, zb))

	# The drawbridge.
	check("K6: the deck down is three placed bricks", deck.all(func(b): return _is_brick(b[0], b[1], b[2])))
	await _rmb(wr, slever)
	# 13: on foot on the deck, three studs out from the hinge, as it rises.
	var on_deck := Vector3((xh + 2) * stud, (py + 6) * plate + 0.05, (zh + 3.5) * stud)
	var f_deck := Vector3.INF
	for attempt in 3:
		w.set_on_foot(true, on_deck)
		w.player.drive_uncaptured = true
		await w._frames(30)
		f_deck = w.player_feet_local()
		if absf(f_deck.y - on_deck.y) < 0.2:
			break
		print("[kinetic-gate] put on the deck, landed at %s: again" % f_deck)
		w.set_on_foot(false)
		await w._frames(5)
	print("[kinetic-gate] on the deck: feet %s (the deck's middle %s)" % [f_deck, on_deck])
	check("13: the player stands on the deck before it rises", absf(f_deck.x - on_deck.x) < stud and absf(f_deck.z - on_deck.z) < stud * 1.5
			and absf(f_deck.y - on_deck.y) < 0.2)
	var rise0: float = f_deck.y
	var carried0 := KineticSwing.carried
	var rise_max := rise0
	await _rmb(wr, mlever)
	var hd: Dictionary = wr.devices[hinge]
	var th := Time.get_ticks_msec()
	while Time.get_ticks_msec() - th < 4000 and not is_equal_approx(float(hd.get("ang", 0.0)), -PI * 0.5):
		await w.get_tree().process_frame
		rise_max = maxf(rise_max, w.player_feet_local().y)
	print("[kinetic-gate] on the rising deck: the feet up %.2f m at most, carried %d frames" % [rise_max - rise0, KineticSwing.carried - carried0])
	check("13: standing on the deck as it rises: carried up with it (%.2f m)" % (rise_max - rise0),
			rise_max - rise0 > 0.3 and KineticSwing.carried - carried0 > 5)
	w.set_on_foot(false)
	print("[kinetic-gate] the drawbridge: %.0f degrees after %.1f s (%s)" % [rad_to_deg(float(hd.get("ang", 0.0))),
			(Time.get_ticks_msec() - th) / 1000.0, wr.readout({"device": hinge})])
	check("K6: the gearshift's lever and the motor's: the deck rises a quarter turn, off the grid",
			hd.has("swing") and is_equal_approx(float(hd.ang), -PI * 0.5) and not _is_brick(deck[0][0], 2, 3)
			and BrickTerrain.solid_at(xh + 1, py, zh + 2) == 0)
	var hm: Vector3 = wr.device_box(hinge).get_center()
	await _picture(hm + Vector3(stud * 1.5, plate * 7, 0.0), Vector3(0.8, 0.6, -3.0), "kinetic_drawbridge.png")
	await _rmb(wr, slever)
	var tdn := Time.get_ticks_msec()
	while Time.get_ticks_msec() - tdn < 4000 and hd.has("swing"):
		await w._frames(5)
	await w._frames(10)
	check("K6: the gearshift's lever off: down, laid again as the same three bricks",
			not hd.has("swing") and deck.all(func(b): return _is_brick(b[0], b[1], b[2])))
	await _rmb(wr, mlever)

	# The windmill's sails of bricks.
	var md: Dictionary = wr.devices[mill_w]
	var tw := Time.get_ticks_msec()
	while Time.get_ticks_msec() - tw < 3000 and not md.has("swing"):
		await w._frames(5)
	await w._frames(30)
	var wind := KineticMachines.wind_rpm_at(wr, mill_w)
	print("[kinetic-gate] the sails: %s" % wr.readout({"device": mill_w}))
	check("K6: bricks on the windmill's front are its sails: lifted and turning at %.0f rpm, %d SU" % [wind, int(Kinetics.capacity_of(md))],
			md.has("swing") and is_equal_approx(absf(Kinetics.rpm_of(wr.devices[wshaft])), wind)
			and absf(float(md.get("ang", 0.0))) > 0.3 and BrickTerrain.solid_at(xw - 1, wy, zw) == 0)
	var smid: Vector3 = wr.device_box(Vector3i(xw - 1, wy, zw)).get_center()
	await _picture(smid, Vector3(-3.6, 0.6, 1.4), "kinetic_sails.png")
	await _shot_again("kinetic_sails_later.png", 0.5)
	# 13: close up, a quarter turn apart: the print lines turn with the bricks.
	await _picture(smid, Vector3(-1.4, 0.1, 0.25), "kinetic_sails_close.png")
	await _shot_again("kinetic_sails_close_later.png", 0.45)
	# A stone column up from the platform into the lower half of their sweep
	# (a brick alone in the air would fall), not into a cell they lie in.
	w.terrain_edited(BrickTerrain.fill_box(Vector3i(xw - 1, py, zw + 2), Vector3i(xw - 1, wy - 4, zw + 2), stone, false))
	var ts := Time.get_ticks_msec()
	while Time.get_ticks_msec() - ts < 6000 and md.has("swing"):
		await w._frames(5)
	await w._frames(10)
	var home := sails.all(func(b): return _is_brick(b[0], b[1], b[2]))
	var mir := sails.all(func(b): return _is_brick(Vector3i(b[0].x, 2 * wy - b[0].y, 2 * zw - b[0].z - b[2] + 1), b[1], b[2]))
	print("[kinetic-gate] the sails stopped after %.1f s: %s (%s)" % [(Time.get_ticks_msec() - ts) / 1000.0,
			"as built" if home else ("half a turn round" if mir else "neither"), str(md.get("blocked", ""))])
	check("K6: a brick in their sweep: the windmill stops, its sails laid again at a half turn",
			not md.has("swing") and (home or mir) and absf(Kinetics.rpm_of(wr.devices[wshaft])) < 0.01)
