extends Node

## The planet scene's gates: `res://scenes/planet.tscn -- --gate=<name>` (the
## flags are read in planet_scene.gd, which calls in here from its _ready).
##
## Moved out of planet_scene.gd so the scene's own code is the game: nothing in
## this file runs in a plain game. Each gate drives the scene through `host` --
## its pawn, ship, system, AI -- exactly as it did from inside it, and quits
## when it is done. Typed against the scene's script, so a name the scene no
## longer has is a parse error here.

const Host := preload("res://scripts/planet/planet_scene.gd")

var host: Host

var _ok := 0

var _fail := 0

const GATE_NOTES := UniverseSave.TEST_ROOT + "gate_notes.dat"

static var _save_stage := 0

## Stage 3's ok and FAIL counts, across the reload into stage 4.
static var _save_ok := 0

static var _save_fail := 0

## Waits for every piece born since `pieces0` to be still (or gone), `ms` at
## most and 2 s at least. Of every piece of BIG_PIECE bricks or more, from when
## it is first seen: the most it tilted from its first up, the most it dropped
## along it, and the most bricks one had.
const BIG_PIECE := 100


func _init(h: Node3D) -> void:
	host = h
	name = "PlanetGates"


func _check(what: String, cond: bool, detail := "") -> void:
	if cond:
		_ok += 1
	else:
		_fail += 1
	print("  %s %s%s" % ["ok  " if cond else "FAIL", what, (" -- " + detail) if detail else ""])


## The mean luminance of the picture on screen now (windowed only).
func _screen_mean() -> float:
	await RenderingServer.frame_post_draw
	var img := host.get_viewport().get_texture().get_image()
	img.resize(64, 36, Image.INTERPOLATE_BILINEAR)
	var sum := 0.0
	for y in 36:
		for x in 64:
			sum += img.get_pixel(x, y).get_luminance()
	return sum / (64.0 * 36.0)


func _shot(name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	host.get_viewport().get_texture().get_image().save_png("res://shots/%s.png" % name)
	print("[planet] shot written: %s.png" % name)


func _run_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.walker.frozen and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	var wait_s := (Time.get_ticks_msec() - t0) / 1000.0
	_check("the ground under the spawn streams in (< 20 s)", not host.walker.frozen and wait_s < 20.0, "%.1f s" % wait_s)
	await host.get_tree().create_timer(2.0).timeout
	await _shot("planet_gate_ground")
	# The town, from 90 m up behind the spawn.
	if DisplayServer.get_name() != "headless":
		var town: Vector3 = host.planet.global_position + host.data.surface_point(host.town_dirs[0])
		var up0 := Gravity.up_at(town)
		var over := Camera3D.new()
		over.far = 20000.0
		host.add_child(over)
		var back := (host.walker.global_position - town)
		back = (back - up0 * back.dot(up0)).normalized()
		over.look_at_from_position(town + back * 260.0 + up0 * 90.0, town + up0 * 10.0, up0)
		over.current = true
		await host._frames(30)
		await _shot("planet_gate_town")
		host.view_camera().current = true
		over.queue_free()
	# Walk 30 s forward.
	var start := host.walker.global_position - host.planet.global_position
	var air_ticks := 0
	var ticks := 0
	host.walker.wish = Vector2(0, 1)
	var t1 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t1 < 30000:
		await host.get_tree().physics_frame
		ticks += 1
		if not host.walker.is_on_floor():
			air_ticks += 1
	host.walker.wish = Vector2.ZERO
	var walked := (host.walker.global_position - host.planet.global_position).normalized().angle_to(start.normalized()) * host.data.radius
	_check("walks on the voxel ground (feet down > 97% of ticks)", air_ticks < ticks * 0.03, "%d of %d off, %.0f m walked" % [air_ticks, ticks, walked])
	var h := host.planet.altitude_of(host.walker.global_position) - host.data.height(host.planet.dir_of(host.walker.global_position))
	_check("stands ON the ground the CPU says is there (within 0.3 m)", absf(h) < 0.3, "%.2f m" % h)
	# A low cruise toward the first landmark, 2.6 km off: it and the town's
	# towers come up over the horizon ahead.
	host.walker.flying = true
	host.walker.pitch = 0.0
	var lm: Vector3 = host.planet.global_position + host.data.surface_point(host.landmark_dirs[0])
	var to_lm := lm - host.walker.global_position
	host.walker.place(host.walker.global_position, to_lm)
	var near_seen := 0
	var t_c := Time.get_ticks_msec()
	var shot_mid := false
	while Time.get_ticks_msec() - t_c < 32000:
		var over := host.planet.altitude_of(host.walker.global_position) - host.data.height(host.planet.dir_of(host.walker.global_position))
		host.walker.fly_speed = 70.0
		host.walker.wish = Vector2(0, 1)
		host.walker.rise = clampf((25.0 - over) * 0.1, -1.0, 1.0)
		await host.get_tree().physics_frame
		near_seen = maxi(near_seen, host.buildings.near_count)
		if not shot_mid and Time.get_ticks_msec() - t_c > 9000:
			shot_mid = true
			await _shot("planet_gate_cruise")
	host.walker.wish = Vector2.ZERO
	host.walker.rise = 0.0
	await _shot("planet_gate_landmark")
	_check("the near tier: shells were built near the town", near_seen > 0, "%d at most" % near_seen)
	# Fly up to 30 km, looking down at the ground ahead.
	host.walker.flying = true
	host.walker.pitch = -0.9
	var marks := {300.0: "planet_gate_300m", 1200.0: "planet_gate_1200m", 5000.0: "planet_gate_5km", 30000.0: "planet_gate_30km"}
	var reached := 0.0
	var t2 := Time.get_ticks_msec()
	while reached < 30000.0 and Time.get_ticks_msec() - t2 < 120000:
		var alt := host.planet.altitude_of(host.walker.global_position)
		host.walker.fly_speed = clampf(alt * 0.6, 20.0, 3000.0)
		host.walker.rise = 1.0
		await host._frames(1)
		alt = host.planet.altitude_of(host.walker.global_position)
		for m in marks.keys():
			if reached < m and alt >= m:
				host.walker.rise = 0.0
				await host._frames(20)
				await _shot(marks[m])
				print("[planet] at %.0f m: impostor %s (fade %.2f), ground %s, view %d; buildings %d far, %d near" % [
						alt, host.planet.impostor.visible, float(host.planet._impostor_mat.get_shader_parameter("fade")),
						host.planet.terrain.visible, host.walker.viewer.view_distance, host.buildings.far_count, host.buildings.near_count])
		reached = alt
	host.walker.rise = 0.0
	_check("flew to 30 km", reached >= 30000.0, "%.0f m" % reached)
	_check("from orbit the impostor alone draws", host.planet.impostor.visible and not host.planet.terrain.visible)
	_check("the origin followed (shifts > 3)", PlanetFrame.shifts > 3, "%d, the last %.1f ms" % [PlanetFrame.shifts, PlanetFrame.last_us / 1000.0])
	# And back down, near where it left.
	host.walker.pitch = 0.0
	var t3 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t3 < 120000:
		var alt := host.planet.altitude_of(host.walker.global_position) - host.data.height(host.planet.dir_of(host.walker.global_position))
		if alt < 3.0:
			break
		host.walker.fly_speed = clampf(alt * 0.6, 5.0, 3000.0)
		host.walker.rise = -1.0
		await host._frames(1)
	host.walker.rise = 0.0
	host.walker.flying = false
	await host.get_tree().create_timer(4.0).timeout
	_check("lands and stands on the ground again", host.walker.is_on_floor(), "%.2f m over it" % (
			host.planet.altitude_of(host.walker.global_position) - host.data.height(host.planet.dir_of(host.walker.global_position))))
	await _shot("planet_gate_landed")
	_check("no building popped in plain sight (fade jumped > 1/3 over the horizon)", host.buildings.pops == 0,
			"%d; the biggest one-frame step %.2f" % [host.buildings.pops, host.buildings.max_step])
	print("[planet] frames: worst %.1f ms; over 40 ms: %s; of them in play (after the walker is let go): %d %s" % [
			host._worst_ms, host._hitches, host._play_hitches.size(), host._play_hitches])
	print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(1 if _fail > 0 else 0)


func _hold(action: StringName, seconds: float) -> void:
	Input.action_press(action)
	await host.get_tree().create_timer(seconds).timeout
	Input.action_release(action)


func _over_ground(p: Vector3) -> float:
	return host.planet.altitude_of(p) - host.data.height(host.planet.dir_of(p))


func _run_pawn_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	_check("the pawn stands on the planet once the ground streams in", host.pawn != null,
			"%.1f s" % ((Time.get_ticks_msec() - t0) / 1000.0))
	if host.pawn == null:
		host.get_tree().quit(1)
		return
	await host.get_tree().create_timer(2.0).timeout
	_check("standing on its feet", host.pawn.is_on_floor(), "%.2f m over the ground" % _over_ground(host.pawn.feet()))
	await _shot("planet_pawn_stand")
	# Walk forward 15 s.
	var c := host.planet.global_position
	var p0 := host.pawn.feet() - c
	var air := 0
	var ticks := 0
	Input.action_press(&"move_forward")
	var t1 := Time.get_ticks_msec()
	var lift := 0.0
	var runs := 0
	var was_air := false
	var states := {}
	while Time.get_ticks_msec() - t1 < 15000:
		await host.get_tree().physics_frame
		ticks += 1
		var st: int = host.pawn.moves.state
		if host.pawn.is_auto_crouched():
			states["crouched"] = int(states.get("crouched", 0)) + 1
		if host.pawn.body.get_slide_collision_count() == 0:
			states["no_contact"] = int(states.get("no_contact", 0)) + 1
		states[st] = int(states.get(st, 0)) + 1
		if not host.pawn.is_on_floor():
			air += 1
			lift = maxf(lift, _over_ground(host.pawn.feet()))
			if not was_air:
				runs += 1
		was_air = not host.pawn.is_on_floor()
	Input.action_release(&"move_forward")
	print("[planet] walk: off the floor %d ticks in %d runs, the feet at most %.3f m over the ground; move states %s; on_wall %s" % [
			air, runs, lift, states, host.pawn.body.is_on_wall()])
	var walked := (host.pawn.feet() - host.planet.global_position).normalized().angle_to(p0.normalized()) * host.data.radius
	_check("walks on the voxel ground (feet down > 95% of ticks)", air < ticks * 0.05, "%d of %d off, %.0f m" % [air, ticks, walked])
	_check("at a walk's speed (15 s, 30-55 m)", walked > 30.0 and walked < 55.0, "%.1f m" % walked)
	_check("stands ON the ground the CPU says is there (within 0.3 m)", absf(_over_ground(host.pawn.feet())) < 0.3,
			"%.2f m" % _over_ground(host.pawn.feet()))
	var up := host.pawn.up
	var roll := rad_to_deg(asin(clampf(absf(host.cam.global_transform.basis.x.dot(up)), 0.0, 1.0)))
	_check("the camera's horizon is the local one (roll < 0.5 deg)", roll < 0.5, "%.3f deg" % roll)
	_check("the body stands along the local up (< 0.5 deg)", rad_to_deg(host.pawn.body.global_transform.basis.y.angle_to(up)) < 0.5)
	# Strafe 12 s: no drift off the great circle it set off along.
	var s0 := host.pawn.feet() - host.planet.global_position
	var side := host.cam.global_transform.basis.x
	var n := s0.normalized().cross(Gravity.flat(side, host.pawn.up).normalized()).normalized()
	var off := 0.0
	Input.action_press(&"move_right")
	var t2 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t2 < 12000:
		await host.get_tree().physics_frame
		off = maxf(off, absf((host.pawn.feet() - host.planet.global_position).dot(n)))
	Input.action_release(&"move_right")
	var strafed := (host.pawn.feet() - host.planet.global_position).normalized().angle_to(s0.normalized()) * host.data.radius
	_check("strafes without drift (< 0.3 m off over the strafe)", off < 0.3 and strafed > 20.0,
			"%.3f m off over %.0f m" % [off, strafed])
	await host.get_tree().create_timer(0.5).timeout
	# A standing jump: up and back down where it left.
	var j0 := host.pawn.feet()
	var left := false
	var peak := 0.0
	host.pawn.intents.jump = true
	var t3 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t3 < 3000:
		await host.get_tree().physics_frame
		peak = maxf(peak, _over_ground(host.pawn.feet()))
		if not host.pawn.is_on_floor():
			left = true
		elif left:
			break
	var drift := Gravity.flat(host.pawn.feet() - j0, host.pawn.up).length()
	_check("jumps along the local up and lands where it left (< 0.15 m)", left and drift < 0.15,
			"peak %.2f m, %.3f m off" % [peak, drift])
	# A mantle: a ledge a metre high, 1.6 m ahead, square to the ground.
	await host.get_tree().create_timer(0.5).timeout
	var f := Gravity.flat(-host.cam.global_transform.basis.z, host.pawn.up).normalized()
	var base := host.pawn.feet()
	var gup := host.pawn.up
	var ledge := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(3.0, 1.0, 1.5)
	cs.shape = box
	ledge.add_child(cs)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = box.size
	mi.mesh = bm
	ledge.add_child(mi)
	host.add_child(ledge)
	var lb := Basis(f.cross(gup), gup, -f)
	ledge.global_transform = Transform3D(lb, base + f * 2.3 + gup * 0.4)
	await host._frames(5)
	Input.action_press(&"move_forward")
	var climbed := 0.0
	var t4 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t4 < 3500:
		await host.get_tree().physics_frame
		if (Time.get_ticks_msec() - t4) > 300 and (Time.get_ticks_msec() - t4) < 1500:
			host.pawn.intents.jump = true
			host.pawn.intents.jump_held = true
		climbed = maxf(climbed, Gravity.vert(host.pawn.feet() - base, gup))
	Input.action_release(&"move_forward")
	host.pawn.intents.jump_held = false
	await _shot("planet_pawn_ledge")
	_check("gets up onto a metre-high ledge (feet > 0.8 m up)", climbed > 0.8, "%.2f m" % climbed)
	ledge.queue_free()
	# Fire: rounds go out of the gun.
	var shots := [0]
	host.gun.fired.connect(func(_i) -> void: shots[0] += 1)
	await _hold(&"fire", 0.8)
	await host.get_tree().create_timer(0.3).timeout
	_check("the gun fires on the planet", shots[0] > 0, "%d rounds" % shots[0])
	# Fly up 1 km, look round, land on foot again.
	host._set_on_foot(false)
	host.walker.scripted = true
	host.walker.pitch = -0.4
	var t5 := Time.get_ticks_msec()
	while host.planet.altitude_of(host.walker.global_position) < 1000.0 and Time.get_ticks_msec() - t5 < 30000:
		host.walker.fly_speed = 120.0
		host.walker.rise = 1.0
		await host._frames(1)
	host.walker.rise = 0.0
	# Flying keeps the pawn's camera drawn, with the arms and gun, where the
	# walker's camera is (FpsRig keep_view, Docs/MineWorld.md 10). Compared
	# once the climb's speed has died away: at 120 m/s a frame's timing alone
	# is metres between the two.
	host.walker.fly_speed = 5.0
	await host._frames(30)
	_check("flying keeps the arms and gun with the camera", host.cam.current and host.view.rig.visible
			and host.cam.global_position.distance_to(host.walker.camera.get_global_transform_interpolated().origin) < 0.5,
			"pawn camera drawn %s, arms %s, %.2f m from the flight camera" % [host.cam.current,
			host.view.rig.visible, host.cam.global_position.distance_to(host.walker.camera.get_global_transform_interpolated().origin)])
	await _shot("planet_pawn_flying")
	var t6 := Time.get_ticks_msec()
	while _over_ground(host.walker.global_position) > 3.0 and Time.get_ticks_msec() - t6 < 40000:
		host.walker.fly_speed = clampf(_over_ground(host.walker.global_position) * 0.8, 5.0, 300.0)
		host.walker.rise = -1.0
		await host._frames(1)
	host.walker.rise = 0.0
	host._set_on_foot(true)
	await host.get_tree().create_timer(2.0).timeout
	_check("lands on foot again and stands", host.on_foot and host.pawn.is_on_floor(), "%.2f m over the ground" % _over_ground(host.pawn.feet()))
	await _shot("planet_pawn_landed")
	print("[planet] frames: worst %.1f ms; over 40 ms: %s" % [host._worst_ms, host._hitches])
	print("[planet] pawn gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(1 if _fail > 0 else 0)


func _arc(a: Vector3, b: Vector3) -> float:
	var c := host.planet.global_position
	return (a - c).normalized().angle_to((b - c).normalized()) * host.data.radius


func _run_mech_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	var fwd := Gravity.flat(-host.cam.global_transform.basis.z, host.pawn.up).normalized()
	var spot := host.pawn.feet() + fwd * 25.0
	var ground := host._ground_hit(spot + Gravity.up_at(spot) * 20.0)
	if ground == Vector3.INF:
		ground = spot
	var mech := Mech.spawn(host, ground + Gravity.up_at(ground) * 0.2, 0.0)
	PlanetBody.track(mech.body)
	await host.get_tree().create_timer(3.0).timeout
	var up := mech.motor.up
	var tilt := rad_to_deg(mech.body.global_transform.basis.y.angle_to(up))
	_check("the mech stands upright on the planet (< 0.5 deg)", tilt < 0.5, "%.3f deg" % tilt)
	_check("on the voxel ground", mech.body.is_on_floor(), "%.2f m over it" % _over_ground(mech.feet()))
	# Look at it from the pawn.
	host._face(Gravity.flat(mech.body.global_position - host.pawn.body.global_position, host.pawn.up).normalized())
	await host._frames(10)
	await _shot("planet_mech_stand")
	# Forward 15 s along the torso.
	var p0 := mech.feet()
	var n := (p0 - host.planet.global_position).normalized().cross(-mech.motor.torso_basis().z).normalized()
	var air := 0
	var ticks := 0
	var off := 0.0
	mech.intents.move_dir = Vector2(0.0, 1.0)
	var t1 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t1 < 15000:
		await host.get_tree().physics_frame
		ticks += 1
		if not mech.body.is_on_floor():
			air += 1
		off = maxf(off, absf((mech.feet() - host.planet.global_position).dot(n)))
	mech.intents.move_dir = Vector2.ZERO
	var walked := _arc(p0, mech.feet())
	_check("walks on the voxel ground (feet down > 95% of ticks)", air < ticks * 0.05, "%d of %d off" % [air, ticks])
	_check("covers ground at a walk (15 s, > 40 m)", walked > 40.0, "%.1f m" % walked)
	_check("straight along its great circle (< 1% off)", off < walked * 0.01, "%.2f m off over %.0f m" % [off, walked])
	_check("still upright after the walk (< 0.5 deg)",
			rad_to_deg(mech.body.global_transform.basis.y.angle_to(mech.motor.up)) < 0.5)
	await _shot("planet_mech_walked")
	# Strafe 8 s.
	await host.get_tree().create_timer(1.5).timeout
	var s0 := mech.feet()
	var n2 := (s0 - host.planet.global_position).normalized().cross(mech.motor.torso_basis().x).normalized()
	var off2 := 0.0
	mech.intents.move_dir = Vector2(1.0, 0.0)
	var t2 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t2 < 8000:
		await host.get_tree().physics_frame
		off2 = maxf(off2, absf((mech.feet() - host.planet.global_position).dot(n2)))
	mech.intents.move_dir = Vector2.ZERO
	var strafed := _arc(s0, mech.feet())
	_check("strafes along its great circle (< 1% off)", strafed > 10.0 and off2 < strafed * 0.01,
			"%.2f m off over %.0f m" % [off2, strafed])
	# A dash: the speed jumps and comes back.
	await host.get_tree().create_timer(1.5).timeout
	var peak := 0.0
	mech.intents.move_dir = Vector2(0.0, 1.0)
	await host.get_tree().physics_frame
	mech.intents.dash = true
	for i in 30:
		await host.get_tree().physics_frame
		mech.intents.dash = false
		peak = maxf(peak, mech.motor.planar_speed())
	mech.intents.move_dir = Vector2.ZERO
	_check("dashes along the ground", peak > mech.motor.max_speed * 1.5, "peak %.1f m/s (walk %.1f)" % [peak, mech.motor.max_speed])
	# The torso turns about the local up.
	await host.get_tree().create_timer(2.0).timeout
	var f0 := -mech.motor.torso_basis().z
	mech.intents.aim_yaw = mech.motor.torso_yaw + 1.0
	await host.get_tree().create_timer(3.0).timeout
	var f1 := -mech.motor.torso_basis().z
	var turned := rad_to_deg(Gravity.flat(f0, mech.motor.up).signed_angle_to(Gravity.flat(f1, mech.motor.up), mech.motor.up))
	_check("the torso turns about the local up (57 deg asked)", absf(turned - 57.3) < 3.0, "%.1f deg" % turned)
	_check("and stays square to the ground (forward level, < 1 deg)",
			absf(90.0 - rad_to_deg(f1.angle_to(mech.motor.up))) < 1.0)
	# Dropped from 15 m: lands standing.
	var drop_at := mech.feet() + mech.motor.up * 15.0
	mech.body.global_position = drop_at + mech.motor.up * Mech.HEIGHT * 0.5
	mech.body.velocity = Vector3.ZERO
	mech.body.reset_physics_interpolation()
	var landed := [false]
	mech.motor.landed.connect(func(_f) -> void: landed[0] = true)
	await host.get_tree().create_timer(4.0).timeout
	_check("dropped 15 m, it lands and stands", landed[0] and mech.body.is_on_floor(),
			"%.2f m over the ground" % _over_ground(mech.feet()))
	print("[planet] frames: worst %.1f ms; over 40 ms: %s" % [host._worst_ms, host._hitches])
	print("[planet] mech gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(1 if _fail > 0 else 0)


## A spot `metres` ahead of the pawn's camera, on the ground.
func _ahead_on_ground(metres: float) -> Vector3:
	var fwd := Gravity.flat(-host.cam.global_transform.basis.z, host.pawn.up).normalized()
	var spot := host.pawn.feet() + fwd * metres
	var ground := host._ground_hit(spot + Gravity.up_at(spot) * 20.0)
	return spot if ground == Vector3.INF else ground


func _run_tank_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	var at := _ahead_on_ground(20.0)
	var tk := Tank.make(null, host, at + Gravity.up_at(at) * 0.3, 0.0, 0, null, null, Callable(),
			RandomNumberGenerator.new())
	PlanetBody.track(tk)
	await host.get_tree().create_timer(3.0).timeout
	var tilt := rad_to_deg(tk.global_transform.basis.y.angle_to(tk.up))
	_check("the tank stands square to local up (< 0.5 deg)", tilt < 0.5, "%.3f deg" % tilt)
	_check("on the voxel ground", tk.is_on_floor(), "%.2f m over it" % _over_ground(tk.feet()))
	host._face(Gravity.flat(tk.global_position - host.pawn.body.global_position, host.pawn.up).normalized())
	await host._frames(10)
	await _shot("planet_tank_stand")
	_check("the player takes the wheel", tk.take_player(0, Tank.Seat.DRIVER) and tk.driven())
	# Full ahead 12 s: along the great circle its nose points down.
	var p0 := tk.feet()
	var n := (p0 - host.planet.global_position).normalized().cross(tk.forward()).normalized()
	var air := 0
	var ticks := 0
	var off := 0.0
	tk.throttle = 1.0
	var t1 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t1 < 12000:
		await host.get_tree().physics_frame
		ticks += 1
		if not tk.is_on_floor():
			air += 1
		off = maxf(off, absf((tk.feet() - host.planet.global_position).dot(n)))
	var driven := _arc(p0, tk.feet())
	_check("drives on the voxel ground (on it > 95% of ticks)", air < ticks * 0.05, "%d of %d off" % [air, ticks])
	_check("covers ground at its speed (12 s, > 45 m)", driven > 45.0, "%.1f m" % driven)
	_check("straight along its great circle (< 1% off)", off < driven * 0.01, "%.2f m off over %.0f m" % [off, driven])
	_check("still square to local up (< 0.5 deg)",
			rad_to_deg(tk.global_transform.basis.y.angle_to(tk.up)) < 0.5)
	await _shot("planet_tank_driven")
	# Steer left 2 s at speed: it turns about the local up.
	var f0 := tk.forward()
	tk.steer = 1.0
	await host.get_tree().create_timer(2.0).timeout
	tk.steer = 0.0
	var f1 := tk.forward()
	var turned := rad_to_deg(Gravity.flat(f0, tk.up).signed_angle_to(Gravity.flat(f1, tk.up), tk.up))
	var asked := rad_to_deg(Tank.TURN * 2.0)
	_check("turns left about the local up (~%.0f deg asked)" % asked,
			turned > asked * 0.7 and turned < asked * 1.1, "%.1f deg" % turned)
	_check("its nose level along the ground (< 1 deg)", absf(90.0 - rad_to_deg(f1.angle_to(tk.up))) < 1.0)
	# Off the throttle: it rolls to a stop.
	tk.throttle = 0.0
	await host.get_tree().create_timer(3.0).timeout
	var sp := Gravity.flat(tk.velocity, tk.up).length()
	_check("off the throttle it stops (< 0.3 m/s)", sp < 0.3, "%.2f m/s" % sp)
	# Back up 3 s: the other way along its nose.
	var b0 := tk.feet()
	tk.throttle = -1.0
	await host.get_tree().create_timer(3.0).timeout
	tk.throttle = 0.0
	var back := (tk.feet() - b0).dot(-tk.forward())
	_check("reverses along its nose (> 5 m)", back > 5.0, "%.1f m" % back)
	# Dropped from 6 m: down on its tracks.
	await host.get_tree().create_timer(2.0).timeout
	tk.global_position = tk.feet() + tk.up * (6.0 + Tank.HEIGHT * 0.5)
	tk.velocity = Vector3.ZERO
	tk.reset_physics_interpolation()
	await host.get_tree().create_timer(4.0).timeout
	_check("dropped 6 m, it lands on the ground", tk.is_on_floor(), "%.2f m over it" % _over_ground(tk.feet()))
	print("[planet] frames: worst %.1f ms; over 40 ms: %s" % [host._worst_ms, host._hitches])
	print("[planet] tank gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(0 if _fail == 0 else 1)


func _run_soldier_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	var at := _ahead_on_ground(10.0)
	var so := Pawn.spawn(host, at + Gravity.up_at(at) * 0.2, 1)
	so.moves = PawnMoves.new(so)
	PlanetBody.track(so.body)
	await host.get_tree().create_timer(2.5).timeout
	_check("the soldier stands upright (< 0.5 deg)",
			rad_to_deg(so.body.global_transform.basis.y.angle_to(so.up)) < 0.5)
	_check("on the voxel ground", so.body.is_on_floor(), "%.2f m over it" % _over_ground(so.feet()))
	# Walk to a point 40 m round the planet, steering as walk_toward does.
	var c := host.planet.global_position
	var radial := (so.feet() - c).normalized()
	var side := Gravity.flat(so.feet() - host.pawn.feet(), so.up).normalized()
	var goal := c + host._round_dir(radial, radial + side, 40.0) * (so.feet() - c).length()
	var ticks := 0
	var air := 0
	var left := INF
	var t1 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t1 < 20000:
		await host.get_tree().physics_frame
		ticks += 1
		if not so.body.is_on_floor():
			air += 1
		var d := Gravity.flat(goal - so.feet(), so.up)
		left = d.length()
		if left <= 0.6:
			break
		so.intents.move = d.normalized()
		so.intents.run = true
	so.intents.move = Vector3.ZERO
	_check("walks 40 m round the curve to its goal (< 0.6 m)", left <= 0.6, "%.2f m short" % left)
	_check("feet on the ground on the way (> 95% of ticks)", air < ticks * 0.05, "%d of %d off" % [air, ticks])
	host._face(Gravity.flat(so.body.global_position - host.pawn.body.global_position, host.pawn.up).normalized())
	await host._frames(10)
	await _shot("planet_soldier_walked")
	await host.get_tree().create_timer(1.0).timeout
	# Aim at the player: AimModel's world yaw and pitch, through frame_look.
	var eye := so.eye.global_position
	var to := host.pawn.chest() - eye
	var wyaw := atan2(-to.x, -to.z)
	var wpitch := atan2(to.y, Vector2(to.x, to.z).length())
	var la := so.frame_look(wyaw, wpitch)
	so.intents.look_yaw = la.x
	so.intents.look_pitch = la.y
	var miss := rad_to_deg(so.look_dir().angle_to(Gravity.flat(to, so.up).normalized()))
	_check("its look turns to the player along the ground (< 0.5 deg)", miss < 0.5, "%.2f deg" % miss)
	var tl := so.body.global_transform.basis.orthonormalized().inverse() * to
	var want_pitch := atan2(tl.y, Vector2(tl.x, tl.z).length())
	_check("and its pitch is the pitch in its own frame (< 0.5 deg)", absf(rad_to_deg(la.y - want_pitch)) < 0.5,
			"%.2f vs %.2f deg" % [rad_to_deg(la.y), rad_to_deg(want_pitch)])
	var la2 := so.look_angles_to(to)
	_check("look_angles_to agrees with frame_look",
			absf(wrapf(la2.x - la.x, -PI, PI)) < 0.002 and absf(la2.y - la.y) < 0.002)
	# Its body fits where it stands, upright to local up; sunk half a metre into
	# the ground it does not. (The voxel collider is one-sided: a capsule with
	# its middle under the surface meets only back faces, which Jolt ignores --
	# never a spot body_fits is asked about, as they are snapped to the ground.)
	_check("body_fits: room where it stands", Soldier.body_fits(host.get_world_3d(), so.feet(), so.body.get_rid()))
	_check("body_fits: no room half a metre into the ground",
			not Soldier.body_fits(host.get_world_3d(), so.feet() - so.up * 0.5, so.body.get_rid()))
	print("[planet] frames: worst %.1f ms; over 40 ms: %s" % [host._worst_ms, host._hitches])
	print("[planet] soldier gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(0 if _fail == 0 else 1)


func _surface(dir: Vector3) -> Vector3:
	return host.planet.global_transform * host.data.surface_point(dir)


func _run_squad_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	var town: Vector3 = host.town_dirs[0]
	# The player at the town's edge on the spawn's side, the squad inside it.
	var p_feet := _surface(host._round_dir(town, host.spawn_dir, 88.0))
	var q_spot := _surface(host._round_dir(town, host.spawn_dir, 28.0))
	host.pawn.place(p_feet + Gravity.up_at(p_feet) * 0.3)
	host.pawn.health.layer_configs[0].max_value = 1e7
	host.pawn.health.reset()
	host._face(Gravity.flat(q_spot - p_feet, Gravity.up_at(p_feet)).normalized())
	t0 = Time.get_ticks_msec()
	while host._ground_hit(p_feet) == Vector3.INF and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	await host.get_tree().create_timer(1.5).timeout
	host.setup_ai(town)
	# The cover mechanics, not the engage decision's dice (as soldier_probe).
	host.ai.policy = CombatPolicy.new()
	var plate := BrickWorld.get_plate_metres()
	_check("the region builds off the fight's path (< 2 s)", host.nav_region.build_ms < 2000.0,
			"%.0f ms" % host.nav_region.build_ms)
	host.pawn.set_meta(&"player", 0)
	host.ai.add_pawn(host.pawn)
	# The nav's own path from the squad to the player first: on the ground.
	var path := (host.ai.nav_net as PlanetNavNet).find_path(q_spot, host.pawn.feet(), 200000)
	var worst := 0.0
	for p in path:
		worst = maxf(worst, absf(_over_ground(p)))
	_check("a path from the squad to the player round the curve", path.size() > 2
			and path[path.size() - 1].distance_to(host.pawn.feet()) < 1.5, "%d points" % path.size())
	_check("the path is on the ground (within a plate, %.3f m)" % plate, path.size() > 2 and worst <= plate,
			"worst %.3f m" % worst)
	# The ground's colliders where the squad is set down, before it is: a body
	# dropped on ground not streamed yet falls into the planet.
	var marker := Node3D.new()
	host.add_child(marker)
	marker.global_position = q_spot
	PlanetBody.track(marker)
	t0 = Time.get_ticks_msec()
	while host._ground_hit(q_spot) == Vector3.INF and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	await host.get_tree().create_timer(0.5).timeout
	_check("the ground streams in where the squad is set down", host._ground_hit(q_spot) != Vector3.INF)
	var lib := GunPlaceholderParts.build_library()
	var up_q := Gravity.up_at(q_spot)
	var side := Gravity.flat(p_feet - q_spot, up_q).normalized().cross(up_q)
	var members: Array[Soldier] = []
	for i in 4:
		var at := host.ai.ai_nav.snap(q_spot + side * (i - 1.5) * 1.4 + up_q * 0.3)
		var gun := GunInstance.from_result(GunGenerator.generate(lib, 50 + i, WeaponClass.builtin(&"rifle"), 1))
		var so := Soldier.spawn(host.ai, host, at + Gravity.up_at(at) * 0.1, 1, gun)
		PlanetBody.track(so.pawn.body)
		members.append(so)
	var q := Squad.make(host.ai, host, members, 1)
	var start := INF
	for m in members:
		start = minf(start, m.pawn.feet().distance_to(host.pawn.feet()))
	var nearest := start
	var ordered := false
	var ticks := 0
	var floor_ticks := 0
	var body_ticks := 0
	var sunk := 0.0
	var covered := 0
	var fired_at := -1.0
	var t1 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t1 < 60000:
		await host.get_tree().physics_frame
		ticks += 1
		if not ordered and q.contact() != null:
			var o := SquadMsg.Order.make(SquadMsg.OrderKind.ADVANCE)
			o.point = host.pawn.feet()
			q.give(o)
			ordered = true
		var shots := 0
		for m in q.alive():
			var f := m.pawn.feet()
			nearest = minf(nearest, f.distance_to(host.pawn.feet()))
			body_ticks += 1
			if m.pawn.body.is_on_floor():
				floor_ticks += 1
			sunk = minf(sunk, _over_ground(f))
			shots += m.shots
			# In cover: still, with bricks between the player's eye and its chest
			# (a bound ends on a CoverSearch spot; a soldier's own cover tactic too).
			var still := Gravity.flat(m.pawn.body.velocity, m.pawn.up).length() < 0.3
			if still and host.ai.ai_world.bricks_between(host.pawn.eye.global_position, f + m.pawn.up * 1.1) > 0:
				covered += 1
		if shots > 0 and fired_at < 0.0:
			fired_at = (Time.get_ticks_msec() - t1) / 1000.0
		if start - nearest >= 15.0 and fired_at >= 0.0 and covered >= 60:
			break
	var states := {}
	for m in members:
		states[m.state] = int(states.get(m.state, 0)) + 1
	print("[planet] squad: %s; play %s; %d of %d alive" % [states, q.play, q.alive().size(), members.size()])
	_check("the squad sees the player and is ordered on", ordered)
	_check("it walks to the player round the curve (closes >= 15 m)", start - nearest >= 15.0,
			"%.1f m -> %.1f m" % [start, nearest])
	_check("its feet on the ground on the way (> 90% of body-ticks)", floor_ticks > body_ticks * 0.9,
			"%d of %d" % [floor_ticks, body_ticks])
	_check("nobody falls through the planet (never > 0.5 m under the ground)", sunk > -0.5, "%.2f m" % sunk)
	_check("it takes cover (still, hidden from the player)", covered >= 60, "%d member-ticks" % covered)
	_check("it fires at the player", fired_at >= 0.0, "first at %.1f s" % fired_at)
	await _shot("planet_squad")
	print("[planet] frames: worst %.1f ms; over 40 ms: %s" % [host._worst_ms, host._hitches])
	print("[planet] squad gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(0 if _fail == 0 else 1)


func _run_travel_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	var town: Vector3 = host.town_dirs[0]
	var p_feet := _surface(host._round_dir(town, host.spawn_dir, 88.0))
	var q_spot := _surface(host._round_dir(town, host.spawn_dir, 80.0))
	var goal := _surface(host._round_dir(town, host.spawn_dir, 280.0))
	host.pawn.place(p_feet + Gravity.up_at(p_feet) * 0.3)
	host.pawn.health.layer_configs[0].max_value = 1e7
	host.pawn.health.reset()
	var marker := Node3D.new()
	host.add_child(marker)
	marker.global_position = q_spot
	PlanetBody.track(marker)
	t0 = Time.get_ticks_msec()
	while (host._ground_hit(p_feet) == Vector3.INF or host._ground_hit(q_spot) == Vector3.INF) \
			and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	host.setup_ai(town)
	var net := host.ai.nav_net as PlanetNavNet
	host.pawn.set_meta(&"player", 0)
	host.ai.add_pawn(host.pawn)
	var plate := BrickWorld.get_plate_metres()
	# The net's own path first.
	var path := net.find_path(q_spot, goal, 200000)
	var worst := 0.0
	var crossed := 0
	var last := net.key_at(q_spot)
	for p in path:
		worst = maxf(worst, absf(_over_ground(p)))
		var k := net.key_at(p)
		if k != last:
			crossed += 1
			last = k
	var worst_join := 0.0
	for j in net.last_joins:
		worst_join = maxf(worst_join, j)
	_check("a path 200 m out of the town on the nav net", path.size() > 2
			and path[path.size() - 1].distance_to(goal) < 1.5, "%d points" % path.size())
	_check("across the regions' borders (>= 2)", crossed >= 2, "%d" % crossed)
	_check("its stretches meet at the borders (<= 0.36 m)", worst_join <= 0.36, "%.3f m" % worst_join)
	_check("on the ground (within 1.5 plates)", path.size() > 2 and worst <= plate * 1.5, "worst %.3f m" % worst)
	var lib := GunPlaceholderParts.build_library()
	var up_q := Gravity.up_at(q_spot)
	var side := Gravity.flat(goal - q_spot, up_q).normalized().cross(up_q)
	var members: Array[Soldier] = []
	for i in 4:
		var at := host.ai.ai_nav.snap(q_spot + side * (i - 1.5) * 1.4 + up_q * 0.3)
		var gun := GunInstance.from_result(GunGenerator.generate(lib, 70 + i, WeaponClass.builtin(&"rifle"), 1))
		var so := Soldier.spawn(host.ai, host, at + Gravity.up_at(at) * 0.1, 0, gun)
		PlanetBody.track(so.pawn.body)
		members.append(so)
	var q := Squad.make(host.ai, host, members, 0)
	await host.get_tree().create_timer(0.5).timeout
	var o := SquadMsg.Order.make(SquadMsg.OrderKind.MOVE)
	o.point = goal
	var order_id := q.give(o)
	var made0 := net.regions_made
	var ticks := 0
	var floor_ticks := 0
	var body_ticks := 0
	var sunk := 0.0
	var report: Variant = null
	var keys := {}
	var t1 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t1 < 150000:
		await host.get_tree().physics_frame
		ticks += 1
		for m in q.alive():
			body_ticks += 1
			if m.pawn.body.is_on_floor():
				floor_ticks += 1
			sunk = minf(sunk, _over_ground(m.pawn.feet()))
			keys[net.key_at(m.pawn.feet())] = true
		for r in q.reports:
			if r.order_id == order_id and r.kind != SquadMsg.ReportKind.ACCEPTED:
				report = r
		if report != null:
			break
	var secs := (Time.get_ticks_msec() - t1) / 1000.0
	var near := 0
	var nearest := INF
	for m in q.alive():
		var d := Gravity.flat(m.pawn.feet() - goal, Gravity.up_at(goal)).length()
		nearest = minf(nearest, d)
		if d < 12.0:
			near += 1
	print("[planet] travel: %s after %.0f s; %d of %d within 12 m (nearest %.1f m); %d cell(s) walked, %d region(s) made on the way, %d dropped" % [
			report, secs, near, members.size(), nearest, keys.size(), net.regions_made - made0, net.regions_dropped])
	_check("the squad gets there: MOVE reported DONE", report != null and report.kind == SquadMsg.ReportKind.DONE,
			str(report))
	_check("all of it (>= 3 of 4 within 12 m)", near >= 3, "%d" % near)
	_check("through several regions (>= 3 cells walked)", keys.size() >= 3, "%d" % keys.size())
	_check("regions made round it as it went", net.regions_made > made0, "%d" % (net.regions_made - made0))
	_check("its feet on the ground on the way (> 90% of body-ticks)", floor_ticks > body_ticks * 0.9,
			"%d of %d" % [floor_ticks, body_ticks])
	_check("nobody falls through the planet (never > 0.5 m under the ground)", sunk > -0.5, "%.2f m" % sunk)
	print("[planet] frames: worst %.1f ms; over 40 ms: %s" % [host._worst_ms, host._hitches])
	print("[planet] nav net service: worst %.1f ms %s (builds, region queues, routes, legs; us)" % [
			net.worst_service_us / 1000.0, net.worst_service_parts])
	print("[planet] AI tick: worst %.1f ms (keep_around %.1f, net %.1f, scheduler and services %.1f)" % [
			host.ai_worst_us / 1000.0, host.ai_worst_parts[0] / 1000.0, host.ai_worst_parts[1] / 1000.0, host.ai_worst_parts[2] / 1000.0])
	print("[planet] travel gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(0 if _fail == 0 else 1)


func _run_far_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	var town: Vector3 = host.town_dirs[0]
	var e := Gravity.flat(host.spawn_dir - town, town).normalized()
	var p_feet := _surface(host._round_dir(town, host.spawn_dir, 88.0))
	var a_spot := _surface(host._round_dir(town, town - e, 80.0))
	var b_spot := _surface(host._round_dir(town, town - e, 112.0))
	host.pawn.place(p_feet + Gravity.up_at(p_feet) * 0.3)
	host.pawn.health.layer_configs[0].max_value = 1e7
	host.pawn.health.reset()
	for at in [a_spot, b_spot]:
		var marker := Node3D.new()
		host.add_child(marker)
		marker.global_position = at
		PlanetBody.track(marker)
	t0 = Time.get_ticks_msec()
	while (host._ground_hit(p_feet) == Vector3.INF or host._ground_hit(a_spot) == Vector3.INF
			or host._ground_hit(b_spot) == Vector3.INF) and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	host.setup_ai(town)
	host.ai.policy = CombatPolicy.new()
	var net := host.ai.nav_net as PlanetNavNet
	host.pawn.set_meta(&"player", 0)
	host.ai.add_pawn(host.pawn)
	net.keep_around([a_spot, b_spot], Host.AI_KEEP_M, 99)
	var kp := net.key_at(p_feet)
	var ka := net.key_at(a_spot)
	var kb := net.key_at(b_spot)
	print("[planet] far: player in %s, the squads in %s and %s, %.0f m off" % [kp, ka, kb, p_feet.distance_to(a_spot)])
	_check("the fight is in another region than the player's", ka != kp and kb != kp)
	var here: AINav = net.regions[kp].nav
	_check("where the player's region has no ground to stand on", not here.can_stand(a_spot)
			and net.nav_at(a_spot).can_stand(net.nav_at(a_spot).snap(a_spot)))
	var lib := GunPlaceholderParts.build_library()
	var sides: Array = []
	for team in [0, 1]:
		var at: Vector3 = a_spot if team == 0 else b_spot
		var other: Vector3 = b_spot if team == 0 else a_spot
		var up := Gravity.up_at(at)
		var side := Gravity.flat(other - at, up).normalized().cross(up)
		var members: Array[Soldier] = []
		for i in 4:
			var feet := net.snap(at + side * (i - 1.5) * 1.4 + up * 0.3)
			var gun := GunInstance.from_result(GunGenerator.generate(lib, 90 + team * 10 + i,
					WeaponClass.builtin(&"rifle"), 1))
			var so := Soldier.spawn(host.ai, host, feet + Gravity.up_at(feet) * 0.1, team, gun)
			PlanetBody.track(so.pawn.body)
			members.append(so)
		sides.append({"squad": Squad.make(host.ai, host, members, team), "members": members,
				"ordered": false, "covered": 0, "seen": false})
	var ticks := 0
	var floor_ticks := 0
	var body_ticks := 0
	var sunk := 0.0
	var t1 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t1 < 60000:
		await host.get_tree().physics_frame
		ticks += 1
		var all_done := true
		for k in 2:
			var sd: Dictionary = sides[k]
			var q: Squad = sd.squad
			var c := q.contact()
			if c != null:
				sd.seen = true
				if not sd.ordered:
					var o := SquadMsg.Order.make(SquadMsg.OrderKind.ADVANCE)
					o.point = c.pos
					q.give(o)
					sd.ordered = true
			var foe: Dictionary = sides[1 - k]
			for m in q.alive():
				var f := m.pawn.feet()
				body_ticks += 1
				if m.pawn.body.is_on_floor():
					floor_ticks += 1
				sunk = minf(sunk, _over_ground(f))
				var still := Gravity.flat(m.pawn.body.velocity, m.pawn.up).length() < 0.3
				var w := net.world_at(f)
				if still and w != null:
					for fm in (foe.squad as Squad).alive():
						if fm.pawn.eye.global_position.distance_to(f) < 60.0 								and w.bricks_between(fm.pawn.eye.global_position, f + m.pawn.up * 1.1) > 0:
							sd.covered += 1
							break
			var shots := 0
			for m in (sd.members as Array):
				if is_instance_valid(m):
					shots += (m as Soldier).shots
			sd["shots"] = shots
			if not (sd.seen and shots > 0 and int(sd.covered) >= 60):
				all_done = false
		if all_done:
			break
	var hurt := 0
	for k in 2:
		for m in (sides[k].members as Array):
			if not is_instance_valid(m) or (m as Soldier).is_dead() 					or (m as Soldier).pawn.health.total_current() < (m as Soldier).max_health:
				hurt += 1
	for k in 2:
		var sd: Dictionary = sides[k]
		var who := "ours" if k == 0 else "theirs"
		print("[planet] far: %s -- seen %s, %d round(s), %d member-ticks in cover, %d of 4 alive" % [
				who, sd.seen, int(sd.get("shots", 0)), int(sd.covered), (sd.squad as Squad).alive().size()])
		_check("%s see the other side" % who, bool(sd.seen))
		_check("%s fire on it" % who, int(sd.get("shots", 0)) > 0, "%d round(s)" % int(sd.get("shots", 0)))
		_check("%s take cover (still, bricks between them and the other side's eyes)" % who,
				int(sd.covered) >= 60, "%d member-ticks" % int(sd.covered))
	_check("rounds land: somebody is hurt", hurt > 0, "%d" % hurt)
	_check("feet on the ground (> 90% of body-ticks)", floor_ticks > body_ticks * 0.9,
			"%d of %d" % [floor_ticks, body_ticks])
	_check("nobody falls through the planet (never > 0.5 m under the ground)", sunk > -0.5, "%.2f m" % sunk)
	print("[planet] frames: worst %.1f ms; over 40 ms: %s" % [host._worst_ms, host._hitches])
	print("[planet] AI tick: worst %.1f ms" % (host.ai_worst_us / 1000.0))
	print("[planet] far gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(0 if _fail == 0 else 1)


func _run_light_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while (host.walker.frozen or host.pawn == null) and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	# 1. Colour: no world's air paints the ambient; the ground's tint small.
	var worst := 0.0
	var worst_tint := 0.0
	for b in host.system.bodies:
		var c := LightRig.sky_cast(b.data.atmosphere_color)
		worst = maxf(worst, maxf(absf(c.r - 1.0), maxf(absf(c.g - 1.0), absf(c.b - 1.0))))
		var t := b.data.tint
		worst_tint = maxf(worst_tint, maxf(1.0 - t.r, maxf(1.0 - t.g, 1.0 - t.b)))
	_check("every body's sky cast within %.2f of none" % LightRig.SKY_CAST_DEV, worst <= LightRig.SKY_CAST_DEV + 0.001, "worst %.3f" % worst)
	var red := LightRig.sky_cast(Color(1.0, 0.3, 0.3))
	_check("a red air's cast held (was 2.2, 0.46, 0.3)", red.r <= 1.0 + LightRig.SKY_CAST_DEV + 0.001 and red.b >= 1.0 - LightRig.SKY_CAST_DEV - 0.001,
			"%.2f %.2f %.2f" % [red.r, red.g, red.b])
	_check("every body's ground tint small (under 0.09 a channel)", worst_tint < 0.09, "worst %.3f" % worst_tint)
	_check("the ambient mostly neutral", host.env.ambient_light_sky_contribution <= LightRig.AMBIENT_SKY + 0.001 and host.env.ambient_light_color.s < 0.05,
			"sky %.2f, neutral's saturation %.3f" % [host.env.ambient_light_sky_contribution, host.env.ambient_light_color.s])
	_check("AgX; daylight's exposure as is", host.env.tonemap_mode == Environment.TONE_MAPPER_AGX and absf(host.light.exposure - 1.0) < 0.05,
			"exposure %.2f, light %.2f" % [host.light.exposure, host.light.light_here])
	_check("the noon sun near white (saturation < 0.2)", host.sun.light_color.s < 0.2, "%s" % host.sun.light_color)
	# 2. Distance: the sun's size and brightness from where the camera is.
	var ds := (host.system.star.global_position - host._eye()).length()
	var want := minf(rad_to_deg(2.0 * asin(host.system.sys.star_radius / ds)), LightRig.SUN_ANGLE_MAX)
	_check("the sun's size is the star's from here", absf(host.light.sun_angle - want) < LightRig.ANGLE_STEP + 0.001
			and is_equal_approx(host.sun.light_angular_distance, host.light.sun_angle), "%.2f deg against %.2f" % [host.light.sun_angle, want])
	_check("home's brightness is home's", absf(host.light.gain - 1.0) < 0.05, "gain %.3f" % host.light.gain)
	_check("brighter near a star, dimmer far, held", LightRig.sun_gain(4.0) > 1.4 and LightRig.sun_gain(0.25) < 0.7
			and LightRig.sun_gain(100.0) == LightRig.GAIN_MAX and LightRig.sun_gain(0.0001) == LightRig.GAIN_MIN)
	var low := LightRig.sunlight_colour(host.system.sys.star_color, 0.03, 1.0)
	var high := LightRig.sunlight_colour(host.system.sys.star_color, 1.0, 1.0)
	_check("a low sun through air is redder", low.b / low.r < 0.6 * high.b / high.r, "b/r %.2f against %.2f" % [low.b / low.r, high.b / high.r])
	_check("no air, no sunset", LightRig.sunlight_colour(host.system.sys.star_color, 0.03, 0.0) == LightRig.sunlight_colour(host.system.sys.star_color, 1.0, 0.0))
	# 2a. A ring's shadow (Lighting.md 2a): a point a km sunward-under the
	# ring's thickest band loses most of the sun; one off its plane's shadow
	# none; the far look and the disc are told.
	# A ring of its own here, 20-60 km round a point 100 km off.
	var rg := RockField.new()
	rg.setup(20000.0, 60000.0, 7, Color(0.6, 0.55, 0.5))
	host.add_child(rg)
	rg.global_position = host._eye() + Vector3(100000.0, 0.0, 0.0)
	var disc_parent := Node3D.new()
	host.add_child(disc_parent)
	rg.build_far(disc_parent)
	var sdw := Vector3(0.3, 0.8, 0.2).normalized()
	var best_r := 0.0
	var best_a := 0.0
	for k in 200:
		var rr := lerpf(rg.inner / rg.outer, 1.0, k / 200.0)
		var a := RockField.alpha_at(rr, rg.inner / rg.outer, rg.far_density, rg.grain())
		if a > best_a:
			best_a = a
			best_r = rr
	var on_ring := rg.global_position + Vector3.RIGHT * best_r * rg.outer
	var l_under := rg.light_at(on_ring - sdw * 1000.0, sdw)
	var l_over := rg.light_at(on_ring + sdw * 1000.0, sdw)
	var l_hole := rg.light_at(rg.global_position - sdw * 1000.0, sdw)
	_check("a ring's shadow: under its thickest band the sun mostly gone; over it, and through its middle, all there",
			l_under < 1.0 - 0.6 * best_a * RockField.SHADE and is_equal_approx(l_over, 1.0) and is_equal_approx(l_hole, 1.0),
			"%.2f under (cover %.2f), %.2f over, %.2f through the middle" % [l_under, best_a, l_over, l_hole])
	rg.queue_free()
	disc_parent.queue_free()
	await _shot("light_gate_noon")
	if DisplayServer.get_name() != "headless" and host.clouds != null:
		# The clouds (Lighting.md 2b), seen: up at them from the ground, and
		# down from 400 m on the ground their shadows lie on.
		var was_cam := host.get_viewport().get_camera_3d()
		var up := Gravity.up_at(was_cam.global_position)
		var side := up.cross(Vector3.FORWARD if absf(up.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT).normalized()
		var look := Camera3D.new()
		look.far = 40000.0
		host.add_child(look)
		look.global_position = was_cam.global_position + up * 2.0
		look.look_at(look.global_position + (side + up * 0.6).normalized() * 100.0, up)
		look.make_current()
		await host._frames(6)
		await _shot("light_gate_clouds_up")
		look.global_position = was_cam.global_position + up * 400.0
		look.look_at(was_cam.global_position + side * 900.0, up)
		await host._frames(6)
		await _shot("light_gate_clouds_down")
		# And from space: the far look's clouds and their shadows.
		var bd := host._body()
		look.global_position = bd.global_position + up * bd.data.radius * 2.4 + side * bd.data.radius * 0.6
		look.look_at(bd.global_position, up.cross(side).normalized())
		await host.get_tree().create_timer(1.0).timeout
		await _shot("light_gate_clouds_space")
		was_cam.make_current()
		look.queue_free()
		await host._frames(2)
	# 3. Night: the fill from the brightest body over the horizon.
	var day := host.data.day
	host.system.t += day * 0.5
	await host.get_tree().create_timer(2.5).timeout
	_check("midnight: the sun off", host.sun.light_energy < 0.01)
	_check("the night opens the eye, but only so far", host.light.exposure > 1.3 and host.light.exposure <= LightRig.EXPOSE_MAX,
			"exposure %.2f, light %.3f" % [host.light.exposure, host.light.light_here])
	print("[light] night fill: %s, energy %.3f, shadows %s" % [host.light.fill_from.data.planet_name if host.light.fill_from != null else "none",
			host.light.fill_energy, host.light.fill.shadow_enabled])
	if host.light.fill.visible:
		_check("a fill this bright with the sun gone casts shadows", host.light.fill.shadow_enabled == (host.light.fill_energy > LightRig.FILL_SHADOW_AT))
	await _shot("light_gate_night")
	host.system.t += day * 0.25
	await host.get_tree().create_timer(2.5).timeout
	_check("dawn: the sunlight redder than noon's", host.sun.light_color.b / host.sun.light_color.r < high.b / high.r * 0.9,
			"b/r %.2f" % (host.sun.light_color.b / host.sun.light_color.r))
	await _shot("light_gate_dawn")
	host.system.t += day * 0.25
	await host._frames(4)
	# A body between a planet and the star shadows its far look.
	var moon_i := -1
	for i in host.system.sys.bodies.size():
		if host.system.sys.bodies[i].parent >= 0 and moon_i < 0:
			moon_i = i
	if moon_i >= 0:
		var m := host.system.bodies[moon_i]
		var pl := host.system.bodies[host.system.sys.bodies[moon_i].parent]
		var to_s := (host.system.star.global_position - pl.global_position).normalized()
		m.global_position = pl.global_position + to_s * pl.data.radius * 3.0
		host.system._shadows_on(pl)
		_check("a moon between its planet and the star shadows the planet's far look", pl.shadows_now > 0, "%d" % pl.shadows_now)
		m.global_position = pl.global_position - to_s * pl.data.radius * 3.0
		host.system._shadows_on(pl)
		_check("behind it, none", pl.shadows_now == 0, "%d" % pl.shadows_now)
		var found := -1.0
		var tt := host.system.t
		for k in 800:
			host.system.t = tt + host.system.sys.bodies[moon_i].orbit_period * k / 800.0
			host.system._place()
			if pl.shadows_now > 0:
				found = host.system.t - tt
				break
		host.system.t = tt
		host.system._place()
		print("[light] %s's shadow first on %s %.0f s on (of an orbit of %.0f s)" % [m.data.planet_name, pl.data.planet_name,
				found, host.system.sys.bodies[moon_i].orbit_period])
	# 4. Ambient boxes in the town's buildings.
	var pb := host._buildings_here()
	t0 = Time.get_ticks_msec()
	while pb.bricked_count == 0 and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	_check("a box in every building laid in bricks", host.light.box_count() >= pb.bricked_count and pb.bricked_count > 0,
			"%d boxes, %d bricked" % [host.light.box_count(), pb.bricked_count])
	var near := -1
	var best := INF
	for i in pb.sites.size():
		var s = pb.sites[i]
		if s.bricked and s.brick_node != null:
			var d: float = (s.brick_node.global_position - host._eye()).length()
			if d < best:
				best = d
				near = i
	if near >= 0:
		var s = pb.sites[near]
		var stud := BrickPalette.STUD_M
		var probe: ReflectionProbe = null
		for c in s.brick_node.get_children():
			if c is ReflectionProbe:
				probe = c
		# Inside: the darkest air at eye height the grid knows (6.1) -- a
		# tower's open windows light the rooms along its walls.
		var inside: Vector3 = s.brick_node.global_transform * Vector3(s.fx * stud * 0.5, 1.6, s.fz * stud * 0.5)
		var darkest := 2.0
		var wt0 := TowerRecipe.WALL_THICK
		var py0 := int(1.0 / BrickWorld.get_plate_metres())
		var py1 := int(2.0 / BrickWorld.get_plate_metres())
		for x in range(wt0 + 1, s.fx - wt0 - 1):
			for z in range(wt0 + 1, s.fz - wt0 - 1):
				var air := true
				for y in range(py0, py1 + 1):
					if pb.bricks.block_at(s.chunk, Vector3i(x, y, z)) >= 0:
						air = false
						break
				if not air:
					continue
				var w: Vector3 = s.brick_node.global_transform * Vector3((x + 0.5) * stud, 1.6, (z + 0.5) * stud)
				var g := host.grid_light.at(w).x
				if g >= 0.0 and g < darkest:
					darkest = g
					inside = w
		var outside: Vector3 = s.brick_node.global_transform * Vector3(-1.0, 1.6, s.fz * stud * 0.5)
		var wall: Vector3 = s.brick_node.global_transform * Vector3(0.0, 1.6, s.fz * stud * 0.5)
		var holds := func(pt: Vector3) -> bool:
			var l := probe.global_transform.affine_inverse() * pt
			return absf(l.x) <= probe.size.x * 0.5 and absf(l.y) <= probe.size.y * 0.5 and absf(l.z) <= probe.size.z * 0.5
		_check("its box holds the inside, not the outside or the wall's face", probe != null and holds.call(inside)
				and not holds.call(outside) and not holds.call(wall))
		_check("inside darker than outside by day", probe != null and probe.ambient_color_energy * probe.ambient_color.get_luminance()
				< host.env.ambient_light_energy * host.env.ambient_light_color.get_luminance() * 0.7, "%.3f against %.3f" % [
				probe.ambient_color_energy * probe.ambient_color.get_luminance(), host.env.ambient_light_energy * host.env.ambient_light_color.get_luminance()])
		var c := Camera3D.new()
		c.far = PlanetSystem.SEE_FAR
		c.fov = 70.0
		host.add_child(c)
		var up := Gravity.up_at(inside)
		c.look_at_from_position(inside, s.brick_node.global_transform * Vector3(s.fx * stud, 1.4, s.fz * stud * 0.5), up)
		c.current = true
		await host.get_tree().create_timer(2.5).timeout
		_check("inside, the eye opens", host.light.inside and host.light.exposure > 1.2, "exposure %.2f, light %.3f" % [host.light.exposure, host.light.light_here])
		await _shot("light_gate_inside")
		if DisplayServer.get_name() != "headless":
			# What the picture shows: the box and the eye, each against without.
			host.light.hold_exposure = true
			var with_all := await _screen_mean()
			# What the grid takes is SKY, so its two pictures are without the
			# room's lamps (2026-11-04, a day after the check's first numbers):
			# they light the same with the grid's sky or not, and under them
			# it read 0.524 against 0.563.
			var lamps := BrickGridLight.near_max
			var glow: Variant = pb.brick_material.get_shader_parameter("grid_lamp_energy")
			BrickGridLight.near_max = 0
			pb.brick_material.set_shader_parameter("grid_lamp_energy", 0.0)
			await host._frames(30)
			var with_grid := await _screen_mean()
			await _shot("light_gate_inside_no_lamps")
			pb.brick_material.set_shader_parameter("grid_sky_floor", 1.0)
			await host._frames(3)
			var no_box := await _screen_mean()
			pb.brick_material.set_shader_parameter("grid_sky_floor", BrickGridLight.SKY_FLOOR)
			BrickGridLight.near_max = lamps
			pb.brick_material.set_shader_parameter("grid_lamp_energy", glow)
			await host._frames(30)
			host.light.attributes.exposure_multiplier = 1.0
			await host._frames(3)
			var no_eye := await _screen_mean()
			host.light.attributes.exposure_multiplier = host.light.exposure
			host.light.hold_exposure = false
			print("[light] inside, mean of the picture: %.3f; the eye shut %.3f; without lamps %.3f, the grid off too %.3f" % [with_all, no_eye, with_grid, no_box])
			_check("the grid darkens the inside", with_grid < no_box * 0.9, "%.3f against %.3f" % [with_grid, no_box])
			_check("the eye brightens it again (AgX squeezes it)", with_all > no_eye * 1.1, "%.3f against %.3f" % [with_all, no_eye])
		var from: Vector3 = outside + (outside - inside).normalized() * 12.0 + up * 4.0
		c.look_at_from_position(from, inside, up)
		await host.get_tree().create_timer(2.5).timeout
		_check("out again, daylight's", not host.light.inside and host.light.exposure < 1.1, "exposure %.2f" % host.light.exposure)
		await _shot("light_gate_outside")
		# 6.1: the grid. Its bricks are lit by it, not by the box; inside is
		# shut off from the sky, outside is open; a hole in the wall lets the
		# sky in.
		var key := "%d:%d" % [pb.get_instance_id(), near]
		host.grid_light.step()
		var band: GeometryInstance3D = null
		for ch in s.brick_node.get_children():
			if ch is MeshInstance3D:
				band = ch
		_check("the grid lights its bricks, the box does not", host.grid_light.tracked(key) and band != null
				and band.layers == BrickGridLight.RENDER_LAYER and (band.get_instance_shader_parameter(&"grid_light") as Vector4).x >= 0.0
				and probe.reflection_mask & BrickGridLight.RENDER_LAYER == 0)
		var in_sky := host.grid_light.at(inside).x
		_check("inside, the grid's sky is low; outside there is no grid", in_sky >= 0.0 and in_sky < 0.3
				and host.grid_light.at(outside).x < 0.0, "inside %.2f" % in_sky)
		print("[light] grid: %d update(s), the last %.2f ms" % [host.grid_light.updates, host.grid_light.last_ms])
		_check("lighting a building takes under 8 ms", host.grid_light.last_ms < 8.0, "%.2f ms" % host.grid_light.last_ms)
		# A hole through the +X wall, three courses tall and four studs wide,
		# at eye height, where a room is right behind it: the air just in from
		# it is three steps from the open (two of wall, one in).
		var wt := TowerRecipe.WALL_THICK
		var y0 := int(1.0 / BrickWorld.get_plate_metres())
		var ids := {}
		var hz := -1
		var eye_plate := int(1.6 / BrickWorld.get_plate_metres())
		# Where the wall is whole and a room is right behind it.
		for z0 in range(wt + 1, s.fz - wt - 5):
			var solid := true
			for z in range(z0, z0 + 4):
				for y in range(y0, y0 + 9):
					if pb.bricks.block_at(s.chunk, Vector3i(s.fx - 1, y, z)) < 0:
						solid = false
				if pb.bricks.block_at(s.chunk, Vector3i(s.fx - wt - 1, eye_plate, z)) >= 0:
					solid = false
			if solid:
				hz = z0
				break
		for x in range(s.fx - wt, s.fx):
			for z in range(hz, hz + 4):
				for y in range(y0, y0 + 9):
					var b := pb.bricks.block_at(s.chunk, Vector3i(x, y, z))
					if b >= 0:
						ids[b] = true
		var hx: int = s.fx - wt - 1
		var by_hole: Vector3 = s.brick_node.global_transform * Vector3((hx + 0.5) * stud, 1.6, (hz + 2.5) * stud)
		var before := host.grid_light.at(by_hole).x
		pb.bricks.kill_blocks(s.chunk, PackedInt32Array(ids.keys()))
		var n0 := host.grid_light.updates
		host.grid_light.relight(key)
		var after := host.grid_light.at(by_hole).x
		_check("a hole in the wall lets the sky in", hz >= 0 and host.grid_light.updates > n0 and after > before + 0.05
				and after >= 1.0 - 3.0 * BrickGridLight.SKY_STEP / 255.0 - 0.01,
				"%d bricks out at z %d; %.2f -> %.2f" % [ids.size(), hz, before, after])
		# A lamp: the floor under `inside` made Glow lights the room round it.
		var il: Vector3 = s.brick_node.global_transform.affine_inverse() * inside
		var floor_b := -1
		for y in range(int(il.y / BrickWorld.get_plate_metres()), -1, -1):
			floor_b = pb.bricks.block_at(s.chunk, Vector3i(int(il.x / stud), y, int(il.z / stud)))
			if floor_b >= 0:
				break
		# The real lights hung are the ones nearest the camera
		# (BrickGridLight._place_lamps): the eye in the room for these.
		var was_eye := host.get_viewport().get_camera_3d()
		var eye := Camera3D.new()
		host.add_child(eye)
		eye.global_position = inside
		eye.make_current()
		# Its own lights (CeilingLights, under every ceiling over a room).
		var own: int = (host.grid_light._entries[key] as BrickGridLight.Entry).groups.size()
		_check("the tower has lights under its ceilings", own >= 3, "%d" % own)
		var lamp0 := host.grid_light.at(inside).y
		var glow := -1
		for m in BrickWorld.get_material_count():
			if BrickWorld.get_material_name(m) == "Glow PLA":
				glow = m
		if floor_b >= 0 and glow >= 0:
			pb.bricks.set_block_material(s.chunk, floor_b, glow)
			host.grid_light.relight(key)
		var lamp1 := host.grid_light.at(inside).y
		_check("a Glow brick lights the room round it", floor_b >= 0 and glow >= 0 and lamp0 < 0.05 and lamp1 > 0.4,
				"lamp %.2f -> %.2f" % [lamp0, lamp1])
		# And a real light there (Lighting.md 6.3) for what moves, leaving the
		# bricks to the grid.
		var lamp_near := false
		var lamp_mask_ok := true
		for kid in s.brick_node.get_children():
			var l := kid as OmniLight3D
			if l != null and l.name.begins_with("GlowLamp"):
				lamp_mask_ok = lamp_mask_ok and (l.light_cull_mask & BrickGridLight.RENDER_LAYER) == 0 						and not l.shadow_enabled
				if l.global_position.distance_to(inside) < BrickGridLight.LAMP_RANGE * 0.75:
					lamp_near = true
		_check("the Glow brick hangs an unshadowed light for what moves", lamp_near and lamp_mask_ok,
				"%d lamp(s) in all" % host.grid_light.lamp_count())
		# A light bar under the ceiling over `inside` (Lighting.md 6.3): a red
		# Lamp under-tile, clipped on by its studs, shining down -- red on the
		# grid under it, and a spot light down for what moves. In the inside
		# picture.
		var under_a: int = pb._palette.get("undertile_1x4_z", -1)
		var lamp_m := -1
		var bar_red := 0
		for m in BrickWorld.get_material_count():
			if BrickWorld.get_material_name(m) == "Lamp":
				lamp_m = m
		for cc in BrickWorld.get_material_colour_count(maxi(lamp_m, 0)):
			if BrickWorld.get_material_colour_name(maxi(lamp_m, 0), cc) == "red":
				bar_red = cc
		var ceil_y := -1
		for y in range(int(il.y / BrickWorld.get_plate_metres()), int(il.y / BrickWorld.get_plate_metres()) + 60):
			if pb.bricks.block_at(s.chunk, Vector3i(int(il.x / stud), y, int(il.z / stud))) >= 0:
				ceil_y = y
				break
		var bar := -1
		var bar_cell := Vector3i.ZERO
		if under_a >= 0 and lamp_m >= 0 and ceil_y > 0:
			# Where it fits, near over `inside` (furniture, a wall may be there).
			for d in [Vector2i(0, -1), Vector2i(0, 0), Vector2i(0, -3), Vector2i(1, -1), Vector2i(-1, -1),
					Vector2i(1, -3), Vector2i(-1, -3), Vector2i(0, -2)]:
				bar_cell = Vector3i(int(il.x / stud) + d.x, ceil_y - 1, int(il.z / stud) + d.y)
				bar = pb.bricks.place_block(s.chunk, bar_cell, under_a, bar_red)
				if bar >= 0:
					break
			if bar >= 0:
				pb.bricks.set_block_material(s.chunk, bar, lamp_m)
				host.grid_light.relight(key)
				# Drawn: its band made again from the chunk's bake (as a hit's).
				for band_i in s.collision.bands_of(PackedInt32Array([bar])):
					if not s.remesh.has(band_i):
						s.remesh.append(band_i)
				pb.bricks.bake_chunk_async(s.chunk)
		var under_bar: Vector3 = s.brick_node.global_transform * Vector3((bar_cell.x + 0.5) * stud,
				(ceil_y - 4) * BrickWorld.get_plate_metres(), (bar_cell.z + 2.0) * stud)
		var lit := host.grid_light.at_colour(under_bar)
		var spot_down := false
		for kid in s.brick_node.get_children():
			var sp := kid as SpotLight3D
			if sp != null and (-sp.global_basis.z).dot(s.brick_node.global_basis.y.normalized()) < -0.95 and sp.light_color.r > 0.9 and sp.light_color.g < 0.4:
				spot_down = true
		_check("a red light bar under the ceiling lights red under it, and hangs a spot light down",
				bar >= 0 and lit.g > 0.5 and lit.g > 2.5 * lit.b and spot_down,
				"bar %d (part %d, Lamp %d) at plate %d; under it %.2f %.2f %.2f" % [bar, under_a, lamp_m, ceil_y - 1, lit.g, lit.b, lit.a])
		if DisplayServer.get_name() != "headless" and bar >= 0:
			var bar_at: Vector3 = s.brick_node.global_transform * Vector3((bar_cell.x + 0.5) * stud,
					(ceil_y - 1) * BrickWorld.get_plate_metres(), (bar_cell.z + 2.0) * stud)
			# From under it, a step to one side, looking up at it.
			c.look_at_from_position(bar_at - up * 1.5 + s.brick_node.global_basis.x.normalized() * 0.9
					- s.brick_node.global_basis.z.normalized() * 1.2, bar_at, up)
			await host.get_tree().create_timer(1.5).timeout
			await _shot("light_gate_lamp")
		if was_eye != null:
			was_eye.make_current()
		eye.queue_free()
		# Clouds (Lighting.md 2b): the world's layer is there, and its shadow
		# takes the sun where it stands -- overcast, a full cloud's share; clear,
		# none. The shader's sum is CloudLayer.shade_at's.
		var had := host.clouds.cover if host.clouds != null else 0.0
		var sun_up := 0.0
		var dark := 1.0
		var clear := 0.0
		if host.clouds != null:
			host.clouds.cover = 1.0
			host.clouds._push()
			dark = host.clouds.shade_at(inside)
			sun_up = host.clouds._strength()
			host.clouds.cover = 0.0
			host.clouds._push()
			clear = host.clouds.shade_at(inside)
			host.clouds.cover = had
			host.clouds._push()
		_check("the world's clouds shade the sun where they stand", host.clouds != null
				and is_equal_approx(clear, 1.0) and absf(dark - (1.0 - sun_up)) < 0.02
				and (sun_up <= 0.0 or dark < 0.7),
				"cover %.2f; overcast %.2f (a cloud takes %.2f), clear %.2f" % [had, dark, sun_up, clear])
		if host.clouds != null:
			# Weather: rain brings overcast, and it clears again after.
			var was_rain := WeatherFx.rain
			WeatherFx.rain = 1.0
			host.clouds._process(30.0)
			var wet_cover := host.clouds.now_cover()
			WeatherFx.rain = 0.0
			host.clouds._process(30.0)
			var dry_cover := host.clouds.now_cover()
			WeatherFx.rain = was_rain
			_check("rain thickens the clouds to overcast, and they clear after",
					wet_cover >= CloudLayer.STORM_COVER - 0.01 and is_equal_approx(dry_cover, had),
					"%.2f in rain, %.2f after" % [wet_cover, dry_cover])
			# The sun itself takes what reaches the camera (for what has no
			# shader of its own to darken).
			host.clouds.cover = 1.0
			host.clouds._process(0.0)
			var base_e := host.clouds._base_energy
			var dimmed := host.sun.light_energy
			var here_now := host.clouds.here
			host.clouds.cover = had
			host.clouds._process(0.0)
			_check("under a cloud the sun itself is dimmed by it, and given back",
					here_now < 1.0 - 0.5 * sun_up and absf(dimmed - base_e * here_now) < 0.01
					and absf(host.sun.light_energy - base_e * host.clouds.here) < 0.01,
					"here %.2f: sun %.2f of %.2f" % [here_now, dimmed, base_e])
			# The far look carries the same clouds.
			var imp: ShaderMaterial = host._body()._impostor_mat
			_check("the far look has the world's clouds", imp != null
					and float(imp.get_shader_parameter("cloud_cover")) > 0.0
					and is_equal_approx(float(imp.get_shader_parameter("cloud_r")), host.clouds.radius))
		if DisplayServer.get_name() != "headless":
			# What the soft shadows cost (Lighting.md 2): the GPU's draw time
			# with the sun's size, without, and with again. A report, not a
			# check -- only trustworthy with the editor closed.
			var vp := host.get_viewport().get_viewport_rid()
			RenderingServer.viewport_set_measure_render_time(vp, true)
			var size := host.sun.light_angular_distance
			var ms := []
			for a in [size, 0.0, size, 0.0]:
				host.sun.light_angular_distance = a
				await host._frames(20)
				var sum := 0.0
				for k in 120:
					await host._frames(1)
					sum += RenderingServer.viewport_get_measured_render_time_gpu(vp)
				ms.append(sum / 120.0)
			host.sun.light_angular_distance = size
			print("[light] GPU draw, sun %.2f deg soft: %.2f / %.2f ms; hard: %.2f / %.2f ms" % [size, ms[0], ms[2], ms[1], ms[3]])
			# And the clouds (Lighting.md 2b): their layer and every surface's
			# shade, on and off. A report, as above.
			if host.clouds != null:
				var cover := host.clouds.cover
				var cms := []
				for cv in [cover, 0.0, cover, 0.0]:
					host.clouds.cover = cv
					await host._frames(20)
					var sum := 0.0
					for k in 120:
						await host._frames(1)
						sum += RenderingServer.viewport_get_measured_render_time_gpu(vp)
					cms.append(sum / 120.0)
				host.clouds.cover = cover
				print("[light] GPU draw, clouds on: %.2f / %.2f ms; off: %.2f / %.2f ms" % [cms[0], cms[2], cms[1], cms[3]])
			# 7: what each GI level costs and looks like, outside and in
			# (shots light_gate_gi<level>_out / _in; inside, the Glow floor
			# above is lit). Off again at the end.
			var gi_names := ["off", "screen", "sdfgi"]
			var gi_ms := {}
			for lvl in [LightRig.GI_OFF, LightRig.GI_SCREEN, LightRig.GI_SDFGI, LightRig.GI_OFF]:
				LightRig.set_gi(lvl)
				var floor_now: float = pb.brick_material.get_shader_parameter("grid_sky_floor")
				_check("GI %s set on the environment (the grid's sky off under SDFGI)" % gi_names[lvl], host.env.ssao_enabled == (lvl >= LightRig.GI_SCREEN)
						and host.env.ssil_enabled == (lvl >= LightRig.GI_SCREEN) and host.env.sdfgi_enabled == (lvl == LightRig.GI_SDFGI)
						and is_equal_approx(floor_now, 1.0 if lvl == LightRig.GI_SDFGI else BrickGridLight.SKY_FLOOR))
				for where in ["out", "in"]:
					if where == "out":
						c.look_at_from_position(from, inside, up)
					else:
						c.look_at_from_position(inside, s.brick_node.global_transform * Vector3(s.fx * stud, 1.4, s.fz * stud * 0.5), up)
					# SDFGI gathers its cascades over many frames.
					await host._frames(90)
					var sum := 0.0
					for k in 120:
						await host._frames(1)
						sum += RenderingServer.viewport_get_measured_render_time_gpu(vp)
					var gk := "%s_%s" % [gi_names[lvl], where]
					gi_ms[gk] = ("%.2f" % (sum / 120.0)) if not gi_ms.has(gk) else ("%s / %.2f" % [gi_ms[gk], sum / 120.0])
					await _shot("light_gate_gi%d_%s" % [lvl, where])
			print("[light] GPU draw by GI (ms): %s" % gi_ms)
		c.queue_free()
		host.cam.current = true
	print("[light] frames: worst %.1f ms" % host._worst_ms)
	print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(1 if _fail > 0 else 0)


func _run_system_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.walker.frozen and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	var home_day := host.data.day
	var h := host.system.hour_at(host.walker.global_position)
	_check("the spawn starts at noon, lit", absf(h - 12.0) < 0.5 and host.system.sunlight > 0.99, "%.2f h, sun %.2f" % [h, host.system.sunlight])
	var day_sky := host.sky_mat.sky_top_color.get_luminance()
	await _shot("system_gate_noon")
	# Half a day on: night. (The clock is analytic: set it.)
	host.system.t += home_day * 0.5
	await host._frames(3)
	h = host.system.hour_at(host.walker.global_position)
	_check("half a day later it is midnight, no sun, a dark sky",
			(h < 0.5 or h > 23.5) and host.system.sunlight < 0.01 and host.sky_mat.sky_top_color.get_luminance() < day_sky * 0.2,
			"%.2f h, sun %.2f, sky %.3f of %.3f" % [h, host.system.sunlight, host.sky_mat.sky_top_color.get_luminance(), day_sky])
	_check("and the light is off", host.sun.light_energy < 0.01)
	await _shot("system_gate_night")
	host.system.t += home_day * 0.25
	await host._frames(3)
	h = host.system.hour_at(host.walker.global_position)
	_check("a quarter on, morning: the sun near the horizon", absf(h - 6.0) < 0.5 and absf(host.system.sun_height) < 0.35,
			"%.2f h, height %.2f" % [h, host.system.sun_height])
	await _shot("system_gate_dawn")
	host.system.t += home_day * 0.25
	await host._frames(3)
	# Something left on the home planet's ground.
	var marker := Node3D.new()
	marker.name = "SystemGateMarker"
	host.add_child(marker)
	marker.global_transform = Transform3D(Basis(Gravity.up_at(host.walker.global_position), 0.4), host.walker.global_position)
	var marker_local := host.planet.global_transform.affine_inverse() * marker.global_transform
	# Straight up and out of the shell, flying: the handoff must not jump.
	host.walker.flying = true
	host.walker.pitch = 0.0
	var prev := host.planet.global_transform.affine_inverse() * host.walker.global_position
	var step := 0.0
	var t1 := Time.get_ticks_msec()
	while host.system.anchor == host.planet and Time.get_ticks_msec() - t1 < 120000:
		var alt := host.planet.altitude_of(host.walker.global_position)
		host.walker.fly_speed = clampf(alt * 0.6, 20.0, 3000.0)
		host.walker.rise = 1.0
		await host.get_tree().physics_frame
		var rel := host.planet.global_transform.affine_inverse() * host.walker.global_position
		step = (rel - prev).length()
		prev = rel
	var kick := host.system.last_kick
	# The frame after the handoff: the walker goes on as it was going, seen from the planet.
	await host.get_tree().physics_frame
	var jump := (host.planet.global_transform.affine_inverse() * host.walker.global_position - prev).length()
	host.walker.rise = 0.0
	_check("off the home planet's shell: in space", host.system.anchor == null, "%.0f km up, the kick %.0f m/s" % [
			host.planet.altitude_of(host.walker.global_position) / 1000.0, kick.length()])
	_check("the handoff did not jump (the step after it as the steps before)", jump < step * 1.5 + 2.0,
			"%.1f m against %.1f m" % [jump, step])
	_check("the home planet sleeps: its ground gone, what was on it under it",
			host.planet.terrain == null and marker.get_parent() == host.planet and marker.process_mode == Node.PROCESS_MODE_DISABLED)
	# Across to the nearest other body.
	var target: PlanetBody = null
	for b in host.system.bodies:
		if b != host.planet and (target == null or (b.global_position - host.walker.global_position).length()
				< (target.global_position - host.walker.global_position).length()):
			target = b
	print("[planet] system gate: across to %s, %.0f km" % [target.data.planet_name,
			(target.global_position - host.walker.global_position).length() / 1000.0])
	# Onto its day side, mid-morning.
	var noon := target.global_basis.inverse() * (host.system.star.global_position - target.global_position).normalized()
	var side := noon.cross(Vector3.UP if absf(noon.y) < 0.9 else Vector3.RIGHT).normalized()
	var ok_arrive: bool = await _system_cross(target, noon.rotated(side, 0.5))
	_check("lands in daylight there", host.system.sunlight > 0.99, "%.2f, %.1f h" % [host.system.sunlight, host.system.hour_at(host.walker.global_position)])
	_check("arrived on %s: its anchor, the identity, its ground streamed" % target.data.planet_name,
			ok_arrive and host.system.anchor == target and target.global_basis.is_equal_approx(Basis()) and target.terrain != null)
	var over := target.altitude_of(host.walker.global_position) - target.data.height(target.dir_of(host.walker.global_position))
	_check("stands on its ground", host.walker.is_on_floor() and absf(over) < 0.5, "%.2f m over it, g %.1f" % [over, Gravity.strength()])
	await _shot("system_gate_other")
	# Up to the home planet's station: onto its roof, its bricks laid, its gravity.
	var st: SpaceStation = null
	for o in host.system.stations:
		if o.is_station() and o.data.parent == host.system.index_of(host.planet):
			st = o
	_check("the home planet has a station in orbit", st != null)
	if st != null:
		print("[planet] system gate: to %s, %.0f km up, round in %.1f min" % [st.data.orbital_name,
				(st.data.orbit_radius - host.data.radius) / 1000.0, st.data.orbit_period / 60.0])
		var ok_st: bool = await _station_cross(st)
		_check("on the station: its frame, its bricks laid and solid", ok_st and host.system.station == st and st.bricked,
				"bricks laid in %.1f ms" % st.lay_ms)
		var up := Gravity.up_at(host.walker.global_position)
		_check("standing on its roof, down through its deck", host.walker.is_on_floor() and up.dot(st.global_basis.y) > 0.999,
				"up off the deck's by %.2f deg" % rad_to_deg(acos(clampf(up.dot(st.global_basis.y), -1.0, 1.0))))
		_check("the home planet sleeps under it", host.planet.terrain == null and marker.get_parent() == host.planet)
		await _shot("system_gate_station")
	# Home, over the marker.
	var ok_home: bool = await _system_cross(host.planet, marker_local.origin.normalized())
	_check("home again: its anchor, its ground", ok_home and host.system.anchor == host.planet and host.planet.terrain != null)
	var back := host.planet.global_transform.affine_inverse() * marker.global_transform
	_check("what was left on it is where it was, on the scene again",
			marker.get_parent() == host and back.is_equal_approx(marker_local) and marker.process_mode == Node.PROCESS_MODE_INHERIT,
			"%.3f m off" % (back.origin - marker_local.origin).length())
	over = _over_ground(host.walker.global_position)
	_check("and stands on the home ground", host.walker.is_on_floor() and absf(over) < 0.5, "%.2f m" % over)
	await _shot("system_gate_home")
	print("[planet] system gate: %d handoffs; frames: worst %.1f ms; over 40 ms in play: %d %s" % [
			host.system.handoffs, host._worst_ms, host._play_hitches.size(), host._play_hitches])
	print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(1 if _fail > 0 else 0)


## Carry the (frozen) walker to station `st`'s roof and stand it there once
## its bricks are solid. True when it got there.
func _station_cross(st: SpaceStation) -> bool:
	host.walker.frozen = true
	host.walker.flying = false
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 120000:
		var goal := st.global_transform * Vector3(0.0, st.height + 3.0, 0.0)
		var left := (goal - host.walker.global_position).length()
		if left < 1.0:
			break
		# Round the planet at height, not through it.
		var b := host.system.nearest(host.walker.global_position)
		var here := host.walker.global_position - b.global_position
		var there := goal - b.global_position
		var ang := here.angle_to(there)
		if ang > 0.4:
			goal = b.global_position + here.normalized().slerp(there.normalized(), 0.4 / ang) * maxf(here.length(), b.data.radius + 3000.0)
		var to := goal - host.walker.global_position
		var stride := clampf(left * 0.04, 1.0, 100000.0)
		host.walker.global_position += to.normalized() * minf(stride, to.length())
		await host.get_tree().physics_frame
	if host.system.station != st:
		return false
	t0 = Time.get_ticks_msec()
	while not st.bricked and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	var g := host._ground_hit(host.walker.global_position)
	if g == Vector3.INF:
		return false
	host.walker.place(g + Gravity.up_at(g) * 0.5, st.global_basis.x)
	host.walker.frozen = false
	await host.get_tree().create_timer(3.0).timeout
	return true


## Carry the (frozen) walker to body `b` -- toward its centre, or down onto
## planet-local `dir` of it -- slowing as it nears, then onto its ground once
## that has streamed, and let it stand. True when it got there.
func _system_cross(b: PlanetBody, dir: Vector3) -> bool:
	host.walker.frozen = true
	host.walker.flying = false
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 120000:
		var d := dir if dir != Vector3.ZERO else b.dir_of(host.walker.global_position)
		var goal := b.global_transform * (d * (b.data.radius + b.data.height(d) + 40.0))
		# Round the planet, not through it.
		var here := b.global_transform.affine_inverse() * host.walker.global_position
		var ang := here.normalized().angle_to(d)
		if ang > 0.4 and here.length() < b.data.radius * 6.0:
			goal = b.global_transform * (here.normalized().slerp(d, 0.4 / ang) * maxf(here.length(), b.data.radius + 3000.0))
		var to := goal - host.walker.global_position
		if to.length() < 5.0:
			break
		var stride := clampf(maxf(b.altitude_of(host.walker.global_position), 50.0) * 0.04, 2.0, 100000.0)
		host.walker.global_position += to.normalized() * minf(stride, to.length())
		await host.get_tree().physics_frame
	if host.system.anchor != b:
		return false
	# Down onto the ground once it is there.
	t0 = Time.get_ticks_msec()
	while host._ground_hit(host.walker.global_position) == Vector3.INF and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	var g := host._ground_hit(host.walker.global_position)
	if g == Vector3.INF:
		return false
	host.walker.place(g + Gravity.up_at(g) * 0.5, -host.walker.global_transform.basis.z)
	host.walker.frozen = false
	await host.get_tree().create_timer(3.0).timeout
	return true


func _run_rocks_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.walker.frozen and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	host.board()
	await _ship_out()
	var to := -1
	for k in host.system.universe.nearest(0, 40):
		for d in host.system.universe.system(k).bodies:
			if d.ring_outer > 0.0 and to < 0:
				to = k
	_check("a ringed planet among the 40 nearest systems", to >= 0)
	host.system.jump(to)
	await host._frames(3)
	var world: PlanetBody = null
	for b in host.system.bodies:
		if b.ring != null and world == null:
			world = b
	print("[planet] rocks gate: %s of %s, ring %.0f-%.0f km; belt %s" % [world.data.planet_name, host.system.sys.system_name,
			world.data.ring_inner / 1000.0, world.data.ring_outer / 1000.0, str(host.system.belt != null)])
	var i := host.system.index_of(world)
	# Cruise to its shell, watching it.
	host.ship.boost = true
	t0 = Time.get_ticks_msec()
	var seen := false
	while host.ship.ref != world and Time.get_ticks_msec() - t0 < 60000:
		host.ship.aim(host.system.sys.pos(i, host.system.t) - host.ship.rel.origin, host.ship.rel.basis.y)
		host.ship.thrust = Vector3(0.0, 0.0, 1.0)
		await host._frames(1)
		if not seen and (host.ship.global_position - world.global_position).length() < 300000.0:
			seen = true
			host.ship.thrust = Vector3.ZERO
			await _look_back(world, "rocks_gate_far")
	host.ship.boost = false
	_check("in its shell", host.ship.ref == world and host.system.anchor == world)
	# Into the ring.
	var f := world.ring
	var mid := (f.inner + f.outer) * 0.5
	# Its nearest point, not one round the far side of the planet.
	var in_plane := f.transform.affine_inverse() * host.ship.rel.origin
	in_plane.y = 0.0
	var goal := f.transform * (in_plane.normalized() * mid)
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 60000:
		var to_g := goal - host.ship.rel.origin
		if to_g.length() < 200.0:
			break
		host.ship.aim(to_g, host.ship.rel.basis.y)
		host.ship.thrust = Vector3(0.0, 0.0, clampf(to_g.length() / 8000.0, 0.03, 1.0))
		await host._frames(1)
	host.ship.thrust = Vector3.ZERO
	await host.get_tree().create_timer(2.0).timeout
	f.refresh(f.transform.affine_inverse() * host.ship.rel.origin, 1.0)
	_check("in the ring: its rocks drawn round the ship", f.drawn > 20, "%d rocks" % f.drawn)
	await _shot("rocks_gate_in")
	if f.drawn == 0:
		print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail + 1])
		host.get_tree().quit(1)
		return
	# At the nearest rock.
	var at := f.transform.affine_inverse() * host.ship.rel.origin
	var best := Vector3.INF
	var c := RockField.cell_of(at)
	for x in range(c.x - 3, c.x + 4):
		for y in range(c.y - 2, c.y + 3):
			for z in range(c.z - 3, c.z + 4):
				for e in f.rocks_in(Vector3i(x, y, z)):
					if (e[0] as Vector3).distance_to(at) < best.distance_to(at):
						best = e[0]
	var rams0 := host.ship.rams
	t0 = Time.get_ticks_msec()
	while host.ship.rams == rams0 and Time.get_ticks_msec() - t0 < 40000:
		host.ship.aim(f.transform * best - host.ship.rel.origin, host.ship.rel.basis.y)
		host.ship.thrust = Vector3(0.0, 0.0, 0.02)
		await host._frames(1)
	host.ship.thrust = Vector3.ZERO
	var gap := (f.transform.affine_inverse() * host.ship.rel.origin).distance_to(best)
	_check("a rock stops the ship", host.ship.rams > rams0 and gap > 5.0, "%.1f m from its centre" % gap)
	await _shot("rocks_gate_rock")
	# Back off, then into it hard: a ram, as a wall is.
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 4000:
		host.ship.aim(host.ship.rel.origin - f.transform * best, host.ship.rel.basis.y)
		host.ship.thrust = Vector3(0.0, 0.0, 0.3)
		await host._frames(1)
	var hurt0 := host.ship.bricks_killed
	rams0 = host.ship.rams
	t0 = Time.get_ticks_msec()
	while host.ship.rams == rams0 and Time.get_ticks_msec() - t0 < 30000:
		host.ship.aim(f.transform * best - host.ship.rel.origin, host.ship.rel.basis.y)
		host.ship.thrust = Vector3(0.0, 0.0, 1.0)
		await host._frames(1)
	host.ship.thrust = Vector3.ZERO
	await host._frames(2)
	_check("hit hard, the ship is hurt where it hit", host.ship.rock_rams > 0 and host.ship.bricks_killed > hurt0,
			"%d hard hit(s), %d bricks" % [host.ship.rock_rams, host.ship.bricks_killed - hurt0])
	print("[planet] rocks gate: frames: worst %.1f ms; over 40 ms in play: %d %s" % [host._worst_ms, host._play_hitches.size(), host._play_hitches])
	print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(1 if _fail > 0 else 0)


## Debris plan step 3: a piece near the ground falls to it; near the player a
## body that lands, far off it goes.
func _run_falling_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.walker.frozen and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	var up := Gravity.up_at(host.walker.global_position)
	var side := up.cross(Vector3.RIGHT if absf(up.x) < 0.9 else Vector3.FORWARD).normalized()
	var arrays := BoxMesh.new().get_mesh_arrays()
	var at := host.walker.global_position + side * 12.0 + up * 30.0
	host.system._on_drifted(arrays, Transform3D(Basis(), at), Vector3.ZERO, 30, host.buildings.brick_material, host.ship)
	t0 = Time.get_ticks_msec()
	while host.system.fallen.is_empty() and Time.get_ticks_msec() - t0 < 5000:
		await host._frames(1)
	_check("near the ground and the player, a piece falls: a body under the planet", host.system.fallen.size() == 1
			and host.system.drifts.is_empty() and host.system.fallen[0].get_parent() == host.planet)
	if host.system.fallen.is_empty():
		print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
		host.get_tree().quit(1)
		return
	var body := host.system.fallen[0]
	t0 = Time.get_ticks_msec()
	while not body.freeze and Time.get_ticks_msec() - t0 < 20000:
		await host._frames(1)
	var ground := host._ground_hit(body.global_position)
	var above := body.global_position.distance_to(ground) if ground != Vector3.INF else INF
	_check("it lands and lies still on the ground", body.freeze and above < 3.0,
			"%.1f m over it, %.1f s" % [above, (Time.get_ticks_msec() - t0) / 1000.0])
	# Far from the player: it goes, shrinking.
	var far := host.walker.global_position + side * 3000.0 + up * 30.0
	host.system._on_drifted(arrays, Transform3D(Basis(), far), Vector3.ZERO, 30, host.buildings.brick_material, host.ship)
	t0 = Time.get_ticks_msec()
	while host.system.drifts.is_empty() and Time.get_ticks_msec() - t0 < 5000:
		await host._frames(1)
	var made := not host.system.drifts.is_empty()
	await host.get_tree().create_timer(0.5).timeout
	var going := not host.system.drifts.is_empty() and (host.system.drifts[0] as Drift).dying >= 0.0
	await host.get_tree().create_timer(1.5).timeout
	_check("far from the player it shrinks away instead", made and going and host.system.drifts.is_empty() and host.system.fallen.size() == 1)
	# A station's piece: it comes in at the station's speed over the ground.
	var st: SpaceStation = null
	for o in host.system.stations:
		if o.is_station() and o.data.parent == host.system.index_of(host.planet):
			st = o
	host.system._on_drifted(arrays, Transform3D(Basis(), host.walker.global_position - side * 12.0 + up * 30.0), Vector3.ZERO, 30,
			host.buildings.brick_material, st)
	t0 = Time.get_ticks_msec()
	while host.system.fallen.size() < 2 and Time.get_ticks_msec() - t0 < 5000:
		await host._frames(1)
	var fast: RigidBody3D = host.system.fallen[-1] if host.system.fallen.size() == 2 else null
	var speed := fast.linear_velocity.length() if fast != null else 0.0
	var under := INF
	var went := 0.0
	var start := fast.global_position if fast != null else Vector3.ZERO
	t0 = Time.get_ticks_msec()
	while is_instance_valid(fast) and not fast.freeze and Time.get_ticks_msec() - t0 < 20000:
		await host._frames(1)
		if is_instance_valid(fast):
			var dir := host.planet.to_local(fast.global_position).normalized()
			under = minf(under, host.planet.to_local(fast.global_position).length() - host.data.surface_point(dir).length())
			went = fast.global_position.distance_to(start)
	_check("at a station's speed it lands, not through the ground", is_instance_valid(fast) and fast.freeze and under > -1.0,
			"in at %.0f m/s, %.0f m on, lowest %.1f m over the ground, put back %d time(s)" % [speed, went, under, host.system.under_ground_saves])
	# Twenty bricks off the parked ship's top, by its own way of sending a piece
	# off: they fall, lie still, and are saved and back where they lie.
	t0 = Time.get_ticks_msec()
	while host.ship.chunk < 0 and Time.get_ticks_msec() - t0 < 15000:
		await host._frames(1)
	var n0 := host.system.fallen.size()
	if host.ship.chunk >= 0:
		var tops: Array = host.ship.bricks.get_block_boxes(host.ship.chunk)
		tops.sort_custom(func(a: Dictionary, b2: Dictionary) -> bool: return (a.pos as Vector3).y > (b2.pos as Vector3).y)
		var ids := PackedInt32Array()
		for bx: Dictionary in tops:
			if not ids.has(int(bx.block)):
				ids.append(int(bx.block))
			if ids.size() >= 20:
				break
		host.ship._send_off(host.ship.bricks.split_island(host.ship.chunk, ids), ids.size(), [])
	t0 = Time.get_ticks_msec()
	while (host.system.fallen.size() <= n0 or not host.system.fallen[-1].freeze) and Time.get_ticks_msec() - t0 < 20000:
		await host._frames(1)
	var lying: RigidBody3D = host.system.fallen[-1] if host.system.fallen.size() > n0 else null
	var where := host.planet.to_local(lying.global_position) if lying != null else Vector3.INF
	var saved_fallen: Array = bytes_to_var(var_to_bytes(host.system.fallen_to_save(host.planet)))
	for f in host.system.fallen:
		if is_instance_valid(f):
			f.queue_free()
	host.system.fallen.clear()
	host.system.restore_fallen(host.planet, saved_fallen)
	var near_off := INF
	var drawn := false
	for f in host.system.fallen:
		near_off = minf(near_off, host.planet.to_local(f.global_position).distance_to(where))
		drawn = drawn or not f.find_children("*", "MeshInstance3D", false, false).is_empty()
	_check("a ship's piece lies still, and is saved and back where it lies", lying != null and lying.freeze
			and not saved_fallen.is_empty() and host.system.fallen.size() == saved_fallen.size() and near_off < 0.05 and drawn,
			"%d saved, %d back, %.3f m off" % [saved_fallen.size(), host.system.fallen.size(), near_off])
	body = host.system.fallen[0] if not host.system.fallen.is_empty() else null
	# The first one in the picture, where it lies.
	if is_instance_valid(body):
		var to := body.global_position - host.walker.camera.global_position
		host.walker.place(host.walker.global_position, to)
		host.walker.pitch = asin(clampf(to.normalized().dot(Gravity.up_at(host.walker.global_position)), -1.0, 1.0))
		await host._frames(4)
	await _shot("falling_gate")
	print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(1 if _fail > 0 else 0)


## Someone on a piece that leaves (Docs/RoomModules.md 7.8): the walker on top
## of a generated station's section, its joints shot away; the section leaves
## with the walker on it, a body of its bricks under them. Broken off, it has no
## generator: nothing pulls on it (7.12), and the walker floats, its up its own,
## falling nowhere. Put back in the station's field head over heels, the walker
## comes into its down over a moment (not in a tick) and lands on its feet.
func _run_adrift_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.walker.frozen and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	# A generated station (its sections cut off at their joints, 7.3).
	var st: SpaceStation = null
	for o in host.system.stations:
		if o.is_station() and o.recipe != null and (st == null or o.global_position.distance_to(host.walker.global_position)
				< st.global_position.distance_to(host.walker.global_position)):
			st = o
	if st == null:
		for o in host.system.stations:
			if o.is_station() and o.data.layout == "generated":
				st = o
	if st == null:
		# Home's system has only its tower: home's station grown as any other is.
		for o in host.system.stations:
			if o.is_station() and o.data.parent == host.system.index_of(host.planet):
				st = o
		if st != null:
			if st.chunk >= 0:
				st.deactivate()
			st._template = -1
			st.data.layout = "generated"
			st.prepare()
	if st == null or st.recipe == null:
		_check("a generated station", false, str(host.system.stations.map(func(o) -> String: return "%s %s %s" % [o.data.orbital_name, o.data.kind, o.data.layout])))
		print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
		host.get_tree().quit(1)
		return
	# Its section with the fewest joints (not the keel's), the walker stood on its top.
	var r := st.recipe
	var of := BuildSections.of_build(r)
	var joints := BuildSections._joints(BuildSections._cells(r, of))
	var touch := {}
	for j: Dictionary in joints:
		touch[int(j.a)] = int(touch.get(int(j.a), 0)) + 1
		touch[int(j.b)] = int(touch.get(int(j.b), 0)) + 1
	var size := {}
	for i in of.size():
		size[of[i]] = int(size.get(of[i], 0)) + 1
	var leaf := -1
	for k in touch:
		if int(k) != 0 and (leaf < 0 or int(touch[k]) < int(touch[leaf])
				or int(touch[k]) == int(touch[leaf]) and int(size[k]) > int(size[leaf])):
			leaf = int(k)
	var top := Vector3i(0, -1, 0)
	var n_leaf := 0
	var sum := Vector3.ZERO
	for i in r.size():
		if of[i] == leaf:
			n_leaf += 1
			sum += Vector3(r.cell_of(i))
	var mid := sum / maxf(n_leaf, 1)
	for i in r.size():
		var c := r.cell_of(i)
		if of[i] == leaf and absf(c.x - mid.x) < 2.0 and absf(c.z - mid.z) < 2.0:
			var ty := c.y + BuildRecipe.part_size(r.part_of(i)).y
			if ty > top.y:
				top = Vector3i(c.x, ty, c.z)
	var org := r.origin()
	# Over its top, held there (frozen) until it is the frame and its bricks are in; then down onto it.
	host.walker.frozen = true
	host.walker.flying = false
	var over := st.cell_point(top - org) + Vector3(0.0, 3.0, 0.0)
	t0 = Time.get_ticks_msec()
	while not (host.system.station == st and st.bricked) and Time.get_ticks_msec() - t0 < 60000:
		host.walker.global_position = st.global_transform * over
		await host.get_tree().physics_frame
	var g := host._ground_hit(st.global_transform * over)
	var ok_st := host.system.station == st and st.bricked and g != Vector3.INF
	if ok_st:
		host.walker.place(g + Gravity.up_at(g) * 0.3, st.global_basis.x)
		host.walker.frozen = false
		await host.get_tree().create_timer(2.0).timeout
	_check("on a generated station, its bricks solid", ok_st, st.data.orbital_name)
	_check("standing on top of one of its sections", leaf > 0 and top.y >= 0 and host.walker.is_on_floor(),
			"section %d of %d bricks, %d joint(s), its top %s" % [leaf, n_leaf, int(touch.get(leaf, 0)), str(top)])
	await _shot("adrift_gate_before")
	# Its joints shot away: the section cut off, the walker on it.
	var ids := PackedInt32Array()
	for j: Dictionary in joints:
		if int(j.a) == leaf or int(j.b) == leaf:
			for cell: Vector3i in j.cells:
				var b := st.bricks.block_at(st.chunk, cell - org)
				if b >= 0 and not ids.has(b):
					ids.append(b)
	st.bricks.kill_blocks(st.chunk, ids)
	st._after_kill(ids)
	# Pieces leave over several frames: the one the walker is on.
	var d: Drift = null
	t0 = Time.get_ticks_msec()
	while d == null and Time.get_ticks_msec() - t0 < 15000:
		await host._frames(1)
		for e: Drift in host.system.drifts:
			if e.riders.has(host.walker):
				d = e
	_check("the section leaves whole with the walker aboard, a body of its bricks under them", d != null and d.body.is_valid(),
			"%d piece(s) of %s bricks" % [host.system.drifts.size(), str(host.system.drifts.map(func(e) -> int: return (e as Drift).bricks))])
	if d == null:
		print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
		host.get_tree().quit(1)
		return
	# Broken off, no generator: nothing pulls on it. The walker floats where it
	# was let go, its up its own -- not pulled down after the station's down.
	await host.get_tree().create_timer(0.5).timeout
	var up0 := host.walker.global_transform.basis.y
	var w0 := host.walker.global_position
	var down0 := Gravity.down_at(st.global_position)
	await host.get_tree().create_timer(3.0).timeout
	var fell := (host.walker.global_position - w0).dot(st.global_basis * Vector3.DOWN)
	_check("on it nothing pulls, no generator: the walker floats, its up its own",
			Gravity.pull_at(host.walker.global_position) == 0.0 and host.walker.floating and fell < 1.0
			and host.walker.velocity.length() < 1.5 and host.walker.global_transform.basis.y.angle_to(up0) < 0.05,
			"pull %.1f, floating %s, fell %.2f m in 3 s, %.2f m/s, up turned %.1f deg (down %s)" % [
				Gravity.pull_at(host.walker.global_position), host.walker.floating, fell, host.walker.velocity.length(),
				rad_to_deg(host.walker.global_transform.basis.y.angle_to(up0)), str(down0)])
	await _shot("adrift_gate_aboard")
	# Back in the station's field over its deck, head over heels: its down again,
	# the walker righted over a moment (zylanntest's turn, 4 rad/s), on its feet.
	# Over the top of its first section (the core's: it stays), clear of the piece.
	var top0 := Vector3i(0, -1, 0)
	var sum0 := Vector3.ZERO
	var n0 := 0
	for i in r.size():
		if of[i] == 0:
			n0 += 1
			sum0 += Vector3(r.cell_of(i))
	var mid0 := sum0 / maxf(n0, 1)
	for i in r.size():
		var c := r.cell_of(i)
		if of[i] == 0 and absf(c.x - mid0.x) < 2.0 and absf(c.z - mid0.z) < 2.0:
			var ty := c.y + BuildRecipe.part_size(r.part_of(i)).y
			if ty > top0.y:
				top0 = Vector3i(c.x, ty, c.z)
	# In its field (2 m over its bricks), the walker's head a hair over the roof.
	var deck := st.cell_point(top0 - org) + Vector3(0.0, 1.9, 0.0)
	await host.get_tree().physics_frame
	host.walker.global_position = st.global_transform * deck
	host.walker.global_basis = st.global_basis * Basis(Vector3.RIGHT, PI * 0.9)
	host.walker.velocity = Vector3.ZERO
	host.walker.reset_physics_interpolation()
	await host.get_tree().physics_frame
	await host.get_tree().physics_frame
	var st_up := st.global_basis.y
	var early := rad_to_deg(host.walker.global_transform.basis.y.angle_to(st_up))
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 3000 and not (host.walker.is_on_floor() and host.walker.global_transform.basis.y.angle_to(st_up) < 0.02):
		await host.get_tree().physics_frame
	var late := rad_to_deg(host.walker.global_transform.basis.y.angle_to(st_up))
	_check("back in the station's field head over heels: righted over a moment, not a tick, and on its feet",
			Gravity.pull_at(host.walker.global_position) > 1.0 and not host.walker.floating and early > 120.0
			and late < 2.0 and host.walker.is_on_floor(),
			"%.0f deg off its up two ticks in, %.1f deg at %.1f s, on the floor %s" % [early, late,
				(Time.get_ticks_msec() - t0) / 1000.0, host.walker.is_on_floor()])
	await _shot("adrift_gate_turned")
	print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(1 if _fail > 0 else 0)


func _run_debris_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.walker.frozen and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	var st: SpaceStation = null
	for o in host.system.stations:
		if o.is_station() and o.data.parent == host.system.index_of(host.planet):
			st = o
	var ok_st: bool = await _station_cross(st)
	_check("on the station, its bricks solid", ok_st and st.bricked)
	host.walker.frozen = true
	host.walker.global_position = st.global_transform * Vector3(0.0, st.height + 60.0, 0.0)
	var stud := BrickWorld.get_stud_metres()
	var n0 := st.bricks.get_alive_block_count(st.chunk)
	await _shot("debris_gate_before")
	# A storey blown out all through, its walls and the stairs up the middle.
	var y := st.height * 0.62
	var x := 0.0
	while x <= st.data.fx * stud:
		var z := 0.0
		while z <= st.data.fz * stud:
			host._structure_hit(st.global_transform * (st.frame * Vector3(x, y, z)), Vector3.ZERO, {"blast": true, "radius": 2.5, "hp": 0})
			z += 2.0
		x += 2.0
	t0 = Time.get_ticks_msec()
	while host.system.drifts.is_empty() and Time.get_ticks_msec() - t0 < 15000:
		await host._frames(1)
	_check("what was above leaves whole, a rigid piece with no body", not host.system.drifts.is_empty(), "%d piece(s), the largest %d bricks" % [
			host.system.drifts.size(), 0 if host.system.drifts.is_empty() else (host.system.drifts[0] as Drift).bricks])
	if host.system.drifts.is_empty():
		print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
		host.get_tree().quit(1)
		return
	await host.get_tree().create_timer(0.5).timeout
	var d: Drift = host.system.drifts[0]
	_check("it is drawn, as its bricks", d.node.get_child_count() > 0, "%d" % d.node.get_child_count())
	var p0 := d.node.global_position
	var b0 := d.node.global_basis
	await _shot("debris_gate_cut")
	await host.get_tree().create_timer(3.0).timeout
	var moved := d.node.global_position.distance_to(p0)
	var turned := rad_to_deg(b0.get_rotation_quaternion().angle_to(d.node.global_basis.get_rotation_quaternion()))
	_check("it drifts off and turns", moved > 1.0 and turned > 1.0, "%.1f m, %.1f deg in 3 s" % [moved, turned])
	await _shot("debris_gate_drift")
	var n1 := st.bricks.get_alive_block_count(st.chunk)
	_check("the station keeps the rest", n1 < n0 and n1 > 0, "%d -> %d" % [n0, n1])
	# Away and back: laid as it was left, what went not laid again.
	host.walker.global_position = st.global_transform * Vector3(0.0, st.height + 400.0, 0.0)
	await host._frames(5)
	_check("left: its bricks freed", host.system.station != st and st.chunk < 0)
	_check("and from afar it looks it: what it last drew, not its whole shell", st.wreck != null and not st.shell.visible)
	host.walker.global_position = st.global_transform * Vector3(0.0, st.height + 60.0, 0.0)
	t0 = Time.get_ticks_msec()
	while not st.bricked and Time.get_ticks_msec() - t0 < 20000:
		await host._frames(1)
	var n2 := st.bricks.get_alive_block_count(st.chunk) if st.chunk >= 0 else -1
	_check("back: laid as it was left, what drifted off still gone", n2 == n1, "%d" % n2)
	_check("its far look gone once its bricks are in", st.wreck == null and not st.shell.visible)
	# Saved and back (PlanetSystem.drifts_to_save, through bytes as a file has it).
	var was_at := d.node.global_position
	var was_n := host.system.drifts.size()
	var saved_drifts: Array = bytes_to_var(var_to_bytes(host.system.drifts_to_save()))
	for e: Drift in host.system.drifts:
		host.system._drop_body(e)
		e.node.queue_free()
	host.system.drifts.clear()
	host.system.restore_drifts(saved_drifts)
	await host._frames(4)
	var back_off := INF
	for e: Drift in host.system.drifts:
		back_off = minf(back_off, e.node.global_position.distance_to(was_at))
	_check("saved and back: each piece adrift, drawn, on its way", host.system.drifts.size() == was_n and back_off < 1.0
			and (host.system.drifts[0] as Drift).look != null, "%d of %d, %.2f m off, %d bytes" % [host.system.drifts.size(), was_n, back_off,
			var_to_bytes(saved_drifts).size()])
	d = host.system.drifts[0]
	# Far off it shrinks rather than pops, and grows back the same way.
	var off := d.node.global_position.distance_to(host._anchor())
	var seen := host.system.drift_seen
	var hidden := host.system.drift_hidden
	host.system.drift_seen = off * 0.5
	host.system.drift_hidden = off * 2.0
	await host._frames(3)
	var small := d.look.scale.x
	host.system.drift_seen = seen
	host.system.drift_hidden = hidden
	await host._frames(3)
	_check("far off it shrinks, not pops; near again, its own size", small > 0.0 and small < 1.0 and d.look.scale.x == 1.0,
			"%.2f, then %.2f, %.0f m off" % [small, d.look.scale.x, off])
	# A wreck's pieces stay round it while the player is away.
	host.system.drift_reach = 20.0
	await host._frames(5)
	_check("out of reach, but near where it left: it waits", not host.system.drifts.is_empty())
	# Out of reach, and gone from where it left.
	host.system.drift_home = 0.0
	await host._frames(5)
	_check("out of reach it is gone", host.system.drifts.is_empty())
	# As a save leaves it: damage known, nothing laid this run.
	host.walker.global_position = st.global_transform * Vector3(0.0, st.height + 400.0, 0.0)
	await host._frames(5)
	st.wreck.free()
	st.wreck = null
	st.shell.visible = true
	st.process_mode = Node.PROCESS_MODE_INHERIT
	t0 = Time.get_ticks_msec()
	while st.wreck == null and Time.get_ticks_msec() - t0 < 20000:
		await host._frames(1)
	_check("a save's damage: laid once on the way in, for its far look", st.wreck != null and not st.shell.visible and st.chunk < 0,
			"%.1f s" % ((Time.get_ticks_msec() - t0) / 1000.0))
	print("[planet] debris gate: frames: worst %.1f ms; over 40 ms in play: %d %s" % [host._worst_ms, host._play_hitches.size(), host._play_hitches])
	print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(1 if _fail > 0 else 0)


func _run_jump_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.walker.frozen and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	var marker := Node3D.new()
	marker.name = "JumpGateMarker"
	host.add_child(marker)
	marker.global_transform = Transform3D(Basis(), host.walker.global_position)
	var marker_local := host.planet.global_transform.affine_inverse() * marker.global_transform
	host.board()
	_check("no jump from the ground", not host.system.can_jump() and not host.system.jump(5))
	await _ship_out()
	_check("in open space the drive works", host.system.can_jump())
	host.open_map()
	await host._frames(3)
	await _shot("jump_gate_map")
	_check("the map lists the ten nearest, nearest first", host.map.rows.size() == 10
			and float(host.map.rows[0][5]) <= float(host.map.rows[1][5]) and float(host.map.rows[1][5]) <= float(host.map.rows[9][5]),
			"%s at %.0f ly" % [host.map.rows[0][1], host.map.rows[0][5]])
	# The nearest with a settled world.
	for i in host.map.rows.size():
		if int(host.map.rows[i][3]) > 0:
			host.map.pick = i
			break
	var to := host.map.chosen()
	var was: StarSystem = host.system.sys
	host.map.visible = false
	var ok_jump := host.system.jump(to)
	_check("the jump: another system, home hidden, the ship in open space", ok_jump and host.system.sys != was
			and host.system.system_index == to and not host.planet.visible and host.system.frame_node() == host.ship,
			"%s, %d bodies" % [host.system.sys.system_name, host.system.bodies.size()])
	await host._frames(3)
	await _shot("jump_gate_arrived")
	var target: PlanetBody = null
	for b in host.system.bodies:
		if target == null and not b.data.towns.is_empty():
			target = b
	var off := (host.ship.global_position - target.global_position).length()
	_check("set down short of its first settled world, clear of its shell",
			off > target.data.radius * PlanetSystem.SHELL and off < 400000.0, "%.0f km from %s" % [off / 1000.0, target.data.planet_name])
	var ok_land: bool = await _ship_down_on(target)
	_check("down on it", ok_land and host.ship.landed and host.system.anchor == target, "%s, %.1f m" % [target.data.planet_name, host.ship.altitude])
	await _shot("jump_gate_landed")
	host.unboard()
	await host.get_tree().create_timer(3.0).timeout
	_check("out, standing on a world of another system", host.walker.is_on_floor() and host.system.anchor == target)
	host.board()
	await _ship_out()
	var ok_back := host.system.jump(0)
	_check("back to the home system: home on its own orbit, shown", ok_back and host.system.sys == was and host.planet.visible
			and host.system.bodies.has(host.planet) and host.system.sys.home >= 0)
	await _ship_down_on(host.planet, marker_local.origin.normalized())
	_check("down on home", host.ship.landed and host.system.anchor == host.planet, "%.1f m" % host.ship.altitude)
	host.unboard()
	await host.get_tree().create_timer(3.0).timeout
	var back := host.planet.global_transform.affine_inverse() * marker.global_transform
	_check("what was left there is where it was, on the scene again", marker.get_parent() == host and back.is_equal_approx(marker_local),
			"%.3f m off" % (back.origin - marker_local.origin).length())
	print("[planet] jump gate: %d handoffs; frames: worst %.1f ms; over 40 ms in play: %d %s" % [
			host.system.handoffs, host._worst_ms, host._play_hitches.size(), host._play_hitches])
	print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(1 if _fail > 0 else 0)


## Straight up and out of the planet's shell, the ship then the frame.
func _ship_out() -> void:
	host.ship.thrust = Vector3(0.0, 1.0, 0.0)
	host.ship.boost = true
	var t0 := Time.get_ticks_msec()
	while host.system.frame_node() != host.ship and Time.get_ticks_msec() - t0 < 90000:
		await host._frames(1)
	host.ship.thrust = Vector3.ZERO
	host.ship.boost = false
	await host._frames(2)


## Jump to system `index` once one can be made: _ship_out stops when the ship is
## its own frame, which can come before it is out of the planet's shell
## (can_jump), and a refused jump left the save gate's stage 3 checking home in
## the other system (its "home again" flake; Docs/PlanetCost.md 11). Flies on
## until open space, up to 60 s. True when the jump was made.
func _jump_when_open(index: int) -> bool:
	var t0 := Time.get_ticks_msec()
	host.ship.thrust = Vector3(0.0, 1.0, 0.0)
	host.ship.boost = true
	while not host.system.can_jump() and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	host.ship.thrust = Vector3.ZERO
	host.ship.boost = false
	return host.system.jump(index)


## The ship flown to body `b` and set down on it (near planet-local `dir`, if
## given): cruising in, round it at height, down level. True when down.
func _ship_down_on(b: PlanetBody, dir := Vector3.ZERO) -> bool:
	var i := host.system.index_of(b)
	# Over the point once, it goes down: going round again from low down it climbs
	# back to height.
	var over := dir == Vector3.ZERO
	host.ship.boost = true
	var t0 := Time.get_ticks_msec()
	while host.ship.ref != b and Time.get_ticks_msec() - t0 < 120000:
		if host.ship.ref == null:
			host.ship.aim(host.system.sys.pos(i, host.system.t) - host.ship.rel.origin, host.ship.rel.basis.y)
		host.ship.thrust = Vector3(0.0, 0.0, 1.0)
		await host._frames(1)
	t0 = Time.get_ticks_msec()
	while not host.ship.landed and Time.get_ticks_msec() - t0 < 120000:
		var r := host.ship.rel.origin
		var down := -r.normalized()
		var ang := 0.0 if over else r.normalized().angle_to(dir)
		over = over or ang <= 0.02
		if not over:
			# Round to over `dir`, at height.
			var goal := r.normalized().slerp(dir, minf(0.2 / ang, 1.0)) * maxf(r.length(), b.data.radius + 4000.0)
			host.ship.aim(goal - r, -down)
			# Slowing as it nears: at full speed it goes round the point for good.
			host.ship.thrust = Vector3(0.0, 0.0, clampf(ang * r.length() / 2000.0, 0.05, 1.0))
		elif host.ship.altitude > 3000.0:
			host.ship.aim(down, host.ship.rel.basis.y)
			host.ship.thrust = Vector3(0.0, 0.0, 1.0)
		else:
			# Along the ground from however it points: its tail, or, nose down, its back.
			var along := host.ship.rel.basis.z - down * host.ship.rel.basis.z.dot(down)
			if along.length_squared() < 0.01:
				along = host.ship.rel.basis.y - down * host.ship.rel.basis.y.dot(down)
			host.ship.aim(-along.normalized(), -down)
			host.ship.thrust = Vector3(0.0, -1.0, 0.0)
		host.ship.boost = host.ship.altitude > 20000.0
		await host._frames(1)
	host.ship.thrust = Vector3.ZERO
	host.ship.boost = false
	await host.get_tree().create_timer(1.0).timeout
	return host.ship.landed and host.ship.ref == b


## How unevenly the camera moves past the ground: the change in its speed from one
## drawn frame to the next, over its mean, while the ship cruises level.
func _ship_judder(frames: int) -> float:
	var last := host.ship.camera.get_global_transform_interpolated().origin
	var speeds: Array[float] = []
	var step := host.get_process_delta_time()
	for k in frames:
		await host.get_tree().process_frame
		# This signal comes before the frame's _process: what moved it was the last step.
		var at := host.ship.camera.get_global_transform_interpolated().origin
		speeds.append(at.distance_to(last) / maxf(step, 1e-4))
		last = at
		step = host.get_process_delta_time()
	var mean := 0.0
	for v in speeds:
		mean += v
	mean /= speeds.size()
	# One frame against the next: the speed the cap gives it wanders, slowly, by height.
	var spread := 0.0
	for k in range(1, speeds.size()):
		spread += (speeds[k] - speeds[k - 1]) * (speeds[k] - speeds[k - 1])
	return sqrt(spread / (speeds.size() - 1)) / maxf(mean, 0.001)


func _run_seat_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	var key := func(k: Key) -> void:
		host._ship_key(k)
		await host._frames(2)
	await key.call(KEY_M)
	_check("the map opens on the ground, saying why no jump", host.map.visible and host.map.note.contains("gravity"), host.map.note)
	await key.call(KEY_J)
	_check("and J does not jump from here", host.system.system_index == 0 and host.map.visible)
	await key.call(KEY_M)
	# Out to the ship and into its seat, on foot.
	host.pawn.place(host._ground_hit(host.ship.global_transform * host.ship.seat() + host.ship.global_basis.z * 12.0))
	await host.get_tree().create_timer(0.5).timeout
	host.board()
	host.ship.thrust = Vector3(0.0, 1.0, 0.0)
	await host.get_tree().create_timer(5.0).timeout
	host.ship.thrust = Vector3(0.0, 0.0, 0.5)
	await host.get_tree().create_timer(3.0).timeout
	var judder: float = await _ship_judder(180)
	_check("smooth past the ground (the camera's speed even from frame to frame)", judder < 0.05,
			"%.3f at %.0f m/s, %.0f m up, %.0f fps" % [judder, host.ship.vel.length(), host.ship.altitude, Engine.get_frames_per_second()])
	# Out of the seat in the air: on foot on its floor, not flying, not on its roof.
	var stand_on_deck := func() -> bool:
		var since := Time.get_ticks_msec()
		while (host._stepping_out >= 0 or not host.pawn.is_on_floor()) and Time.get_ticks_msec() - since < 6000:
			await host._frames(1)
		await host.get_tree().create_timer(1.0).timeout
		var y: float = host.ship.to_local(host.pawn.feet()).y
		print("[planet] seat gate: stood at %.2f m in the ship, on the floor %s, on foot %s" % [y, host.pawn.is_on_floor(), host.on_foot])
		return host.on_foot and host.pawn.is_on_floor() and y < host.ship.height * 0.5
	await key.call(KEY_E)
	var ok_air: bool = await stand_on_deck.call()
	_check("out of the seat in the air: on foot, on its floor", ok_air and not host.walker.flying)
	_check("it holds there, level", host.ship.vel.length() < 0.1 and host.ship.global_basis.y.dot(Gravity.up_at(host.ship.global_position)) > 0.9,
			"%.2f m/s" % host.ship.vel.length())
	await key.call(KEY_E)
	_check("and back in the seat", host.piloting)
	await _ship_out()
	_check("open space: the ship is the frame, the jump there to make", host.system.frame_node() == host.ship and host.system.can_jump() and host.system.jump_block() == "")
	# Every other planet marked; turned to one, it is on the screen, turned away, an arrow.
	await host._frames(3)
	var far: Array = []
	for i in host.system.bodies.size():
		if host.system.sys.bodies[i].parent < 0 and host.system.bodies[i] != host.planet:
			far.append(i)
	var named := func(i: int) -> Array:
		for e in host.markers.rows:
			if e[0] == host.system.bodies[i].data.planet_name:
				return e
		return []
	# Windowed only: headless, the viewport has no size to mark.
	if DisplayServer.get_name() != "headless":
		var all_marked := host.markers.visible
		for i in far:
			all_marked = all_marked and not named.call(i).is_empty()
		_check("the other planets marked, by name and distance", all_marked and not far.is_empty(), "%d marked" % host.markers.rows.size())
		host.ship.aim(host.system.sys.pos(far[0], host.system.t) - host.ship.rel.origin, host.ship.rel.basis.y)
		await host._frames(3)
		var ahead: Array = named.call(far[0])
		_check("turned to one, its mark is on the screen", not ahead.is_empty() and ahead[3], str(ahead))
		await _shot("seat_gate_markers")
		host.ship.aim(host.ship.rel.origin - host.system.sys.pos(far[0], host.system.t), host.ship.rel.basis.y)
		await host._frames(3)
		var behind: Array = named.call(far[0])
		_check("turned away, an arrow at the edge of the screen", not behind.is_empty() and not behind[3], str(behind))
		await _shot("seat_gate_markers_behind")
	await key.call(KEY_E)
	var ok_deck: bool = await stand_on_deck.call()
	_check("out of the seat in open space: on foot on its deck, its own gravity", ok_deck and Gravity.strength() > 1.0, "%.1f m/s2" % Gravity.strength())
	# Its generator off (G): nothing pulls on its deck; on again, its gravity and the deck (7.12).
	await key.call(KEY_G)
	await host.get_tree().create_timer(0.5).timeout
	var off_ok := not host.ship.data.gravity_on and Gravity.pull_at(host.pawn.feet()) == 0.0 and host.pawn.floating
	await key.call(KEY_G)
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 4000 and not host.pawn.is_on_floor():
		await host.get_tree().physics_frame
	_check("its generator off, nothing pulls on its deck; on again, its gravity, on its deck",
			off_ok and host.ship.data.gravity_on and Gravity.pull_at(host.pawn.feet()) > 1.0 and host.pawn.is_on_floor(),
			"off: floating %s; on: %.1f m/s2, on the floor %s" % [off_ok, Gravity.pull_at(host.pawn.feet()), host.pawn.is_on_floor()])
	await key.call(KEY_M)
	_check("the map from the deck, nothing against a jump", host.map.visible and host.map.note == "")
	var was := host.system.system_index
	await key.call(KEY_DOWN)
	host._ship_key(KEY_J)
	await host.get_tree().create_timer(1.0).timeout
	_check("the jump from the deck", host.system.system_index != was and host.system.frame_node() == host.ship, host.system.sys.system_name)
	var ok_after: bool = await stand_on_deck.call()
	_check("still standing on it", ok_after)
	# Off the ship: nothing pulls.
	var away := host.ship.global_position + host.ship.global_basis.x * (host.ship.field * 2.0)
	host.pawn.place(away)
	await host.get_tree().create_timer(1.0).timeout
	_check("off the ship in open space, nothing pulls", host.system.frame_node() == null and Gravity.strength() == 0.0, "%.1f m/s2" % Gravity.strength())
	_check("on foot, no marks", not host.markers.visible)
	print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(1 if _fail > 0 else 0)


## Repair, brick by brick (Docs/Hulls.md 9 A), in the parked ship: the nearest wall
## the player faces shot through; aimed at the hole, the ghost of one of its bricks;
## a tap of "restore" lays that one; held, the rest come back.
func _patch_check() -> void:
	var space := host.get_world_3d().direct_space_state
	var eye := host.cam.global_position
	var best := {}
	for dv in [host.ship.global_basis.x, -host.ship.global_basis.x, host.ship.global_basis.z, -host.ship.global_basis.z]:
		var q := PhysicsRayQueryParameters3D.create(eye, eye + (dv as Vector3) * 5.0, Layers.STRUCTURE)
		var h := space.intersect_ray(q)
		if not h.is_empty() and (best.is_empty() or (h.position - eye).length() < (best.position - eye).length()):
			best = h
			best.dir = dv
	if best.is_empty():
		_check("repair: a wall within 5 m to shoot", false)
		return
	host._face(best.dir)
	await host._frames(2)
	var lost0 := host.ship.gone().size()
	host.ship.damage(best.position, {"blast": true, "radius": 0.6, "hp": 0})
	await host.get_tree().create_timer(0.5).timeout
	var lost := host.ship.gone().size() - lost0
	var g := host.restore_tool._ghost
	var aimed := host.restore_tool.aimed
	_check("repair: aimed at a hole shot in a wall, the ghost of one of its bricks", lost > 0
			and not aimed.is_empty() and g != null and g.visible and host.ship.gone().has(int(aimed.id)),
			"%d brick(s) lost, ghost %s" % [lost, str(aimed.get("id", -1))])
	await _shot("hull_gate_patch")
	var r0 := host.ship.bricks_restored
	var want := int(aimed.get("id", -1))
	var pouch0 := host.restore_tool.cost
	var snaps0 := host.restore_tool.fx.played
	Input.action_press(&"restore")
	await host._frames(3)
	Input.action_release(&"restore")
	await host._frames(3)
	_check("repair: a tap lays that brick and no other, one from the pouch, with a snap", host.ship.bricks_restored - r0 == 1
			and not host.ship.gone().has(want) and host.restore_tool.cost == pouch0 - 1 and host.restore_tool.fx.played == snaps0 + 1
			and host.brick_count.visible, "%d laid, pouch %d -> %d" % [host.ship.bricks_restored - r0, pouch0, host.restore_tool.cost])
	await host._frames(4)
	await _shot("hull_gate_pop")
	await _hold(&"restore", 3.0)
	await host._frames(3)
	_check("repair: held, the rest come back", host.ship.gone().size() == lost0,
			"%d still lost" % (host.ship.gone().size() - lost0))
	await _shot("hull_gate_patched")


func _run_hull_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	_check("the parked ship is a generated one, with an airlock", host.ship.recipe != null and host.ship.airlock_cell.x >= 0,
			"%d bricks, grown in %.0f ms" % [host.ship.recipe.size() if host.ship.recipe else 0, host.ship.grow_ms])
	if host.ship.recipe == null or host.ship.airlock_cell.x < 0:
		host.get_tree().quit(1)
		return
	# Its bricks laid with the player by it, its gangway down from the airlock.
	var lock := host.ship.airlock_cell
	var door := host.ship.global_transform * ((host.ship.cell_point(lock) + host.ship.cell_point(lock + Vector3i(0, 0, 1))) * 0.5)
	var inside := host.ship.global_transform * ((host.ship.cell_point(lock + Vector3i(4, 0, 0)) + host.ship.cell_point(lock + Vector3i(4, 0, 1))) * 0.5)
	var outward := (door - inside).normalized()
	host.pawn.place(host._ground_hit(door + outward * 4.0))
	var t1 := Time.get_ticks_msec()
	while (not host.ship.bricked or host.ship.gangway == null) and Time.get_ticks_msec() - t1 < 30000:
		await host._frames(1)
	var loose: Array = host.ship.bricks.find_detached_groups(host.ship.chunk) if host.ship.chunk >= 0 else []
	var laid := host.ship.bricks.get_alive_block_count(host.ship.chunk) if host.ship.chunk >= 0 else 0
	_check("laid in bricks with the player by it, every brick, nothing loose", host.ship.bricked and laid == host.ship.recipe.size() and loose.is_empty(),
			"%d of %d in %.1f s, %d loose group(s)" % [laid, host.ship.recipe.size(), (Time.get_ticks_msec() - t1) / 1000.0, loose.size()])
	var reach := host.ship.gangway_steps * SpaceShip.GANG_TREAD * BrickWorld.get_stud_metres()
	var foot := host._ground_hit(door + outward * (reach + 2.5))
	await host.get_tree().create_timer(BuildDoors.RESYNC + 0.2).timeout
	_check("its doors hung in its doorways (its recipe's)", host.ship.doors != null and host.ship.doors.count() > 0
			and host.ship.doors.count() == BuildDoors.of(host.ship.recipe).size(),
			"%d of %d" % [host.ship.doors.count() if host.ship.doors else 0, BuildDoors.of(host.ship.recipe).size()])
	_check("a gangway of bricks down from its airlock to the ground", host.ship.gangway != null and host.ship.gangway_steps > 0,
			"%d step(s), the sill %.2f m over the ground at its foot" % [host.ship.gangway_steps, (door - foot).dot(Gravity.up_at(door))])
	# On the brick grid for its Glow bricks' light, its sky left alone: the
	# cabin box stands for its own lights (Docs/Lighting.md 6.1).
	host._boxes_at = 0
	host._ambient_boxes()
	var floor_v: Variant = host.ship.brick_material.get_shader_parameter("grid_sky_floor") if host.ship.brick_material else null
	_check("on the brick grid for its lamps, its sky left alone", host.grid_light.tracked("m%d" % host.ship.get_instance_id())
			and floor_v != null and is_equal_approx(float(floor_v), 1.0), "sky floor %s" % str(floor_v))
	# A look at it from off its stern quarter: the housings and the fin on its roof.
	var aside := Gravity.flat(host.ship.global_basis.x, Gravity.up_at(door)).normalized()
	var off := host._ground_hit(door + outward * 28.0 + aside * 18.0)
	if off != Vector3.INF:
		host.pawn.place(off)
		await host.get_tree().create_timer(0.5).timeout
		host._face(Gravity.flat(host.ship.global_position - off, Gravity.up_at(off)).normalized())
		await host.get_tree().create_timer(0.5).timeout
		await _shot("hull_gate_outside")
	# From its foot, up it and in.
	host.pawn.place(foot)
	await host.get_tree().create_timer(0.5).timeout
	host._face(Gravity.flat(inside - foot, Gravity.up_at(foot)).normalized())
	await host.get_tree().create_timer(0.5).timeout
	await _shot("hull_gate_stern")
	Input.action_press(&"move_forward")
	var t2 := Time.get_ticks_msec()
	var c := host.ship.cell_at(host.pawn.feet())
	while Time.get_ticks_msec() - t2 < 10000 and c.x < lock.x + 3.0:
		await host.get_tree().physics_frame
		c = host.ship.cell_at(host.pawn.feet())
	Input.action_release(&"move_forward")
	await host.get_tree().create_timer(1.0).timeout
	c = host.ship.cell_at(host.pawn.feet())
	_check("walked up the gangway and in through the airlock, standing on its deck", c.x > lock.x + 1.0
			and host.pawn.is_on_floor() and absf(c.y - lock.y) < 3.0,
			"at cell %s, the airlock %s, %.1f s" % [str(c.snapped(Vector3(0.1, 0.1, 0.1))), str(lock), (Time.get_ticks_msec() - t2) / 1000.0])
	await _hold(&"move_forward", 2.0)
	await host.get_tree().create_timer(0.5).timeout
	var c2 := host.ship.cell_at(host.pawn.feet())
	_check("and on along its spine", c2.x > c.x + 4.0 and host.pawn.is_on_floor() and absf(c2.y - lock.y) < 3.0,
			"at cell %s" % str(c2.snapped(Vector3(0.1, 0.1, 0.1))))
	# Parked on a world, its generator's gravity inside it over the world's (7.12).
	var gf := host.ship.gravity_field()
	_check("inside it its own gravity, over the world's", gf != null and Gravity.field_at(host.pawn.feet()) == gf
			and Gravity.field_at(host.ship.global_transform * host.ship.seat() + host.ship.global_basis.z * 80.0) == null,
			"%s inside, %.1f m/s2" % ["its field" if gf != null and Gravity.field_at(host.pawn.feet()) == gf else "not its field", Gravity.pull_at(host.pawn.feet())])
	await _shot("hull_gate_inside")
	await _patch_check()
	# The bridge's seat: up and ahead, its bricks drawn as it flies (riding).
	host.pawn.place(host.ship.global_transform * host.ship.seat() + host.ship.global_basis.z * 2.0)
	await host.get_tree().create_timer(0.5).timeout
	host._ship_key(KEY_E)
	_check("into the seat from the bridge's floor", host.piloting)
	await host._frames(2)
	_check("its gangway taken up", host.ship.gangway == null)
	var alt0 := host.ship.altitude
	host.ship.thrust = Vector3(0.0, 1.0, 0.0)
	await host.get_tree().create_timer(5.0).timeout
	host.ship.thrust = Vector3(0.0, 0.0, 0.5)
	await host.get_tree().create_timer(3.0).timeout
	host.ship.thrust = Vector3.ZERO
	_check("flown from the bridge's seat: up and away, its bricks drawn on it", host.ship.altitude > alt0 + 10.0
			and host.ship.riding and host.ship.chunk >= 0 and not host.ship.shell.visible,
			"%.0f m up from %.0f, %.0f m/s, riding %s" % [host.ship.altitude, alt0, host.ship.vel.length(), host.ship.riding])
	await _shot("hull_gate_flying")
	# Its doors are its own: where its frame says, turned and flown with it, each
	# with a twin in its ghost (BuildDoors.follow_parent, Docs/Hulls.md 7b).
	var worst := 0.0
	var twins := 0
	for lf: Dictionary in (host.ship.doors._builds.get(0, {}) as Dictionary).get("leaves", []):
		var want_at: Vector3 = (host.ship.global_transform * host.ship.frame * (lf.at as Transform3D)).origin
		worst = maxf(worst, ((lf.frame as Node3D).global_position - want_at).length())
		if (lf.get("ghost", RID()) as RID).is_valid():
			twins += 1
	_check("its doors fly with it: each where its frame says, a twin in its ghost", worst < 0.05
			and twins == host.ship.doors.count() and twins > 0,
			"%d door(s), worst %.3f m off, %d twin(s)" % [host.ship.doors.count(), worst, twins])
	# Up out of the seat while it still flies (Docs/Hulls.md 7b): onto its ghost, the
	# ship gliding to rest under the pawn, its bricks drawn and riding all the way.
	host.ship.thrust = Vector3(0.0, 0.0, 0.5)
	await host.get_tree().create_timer(1.0).timeout
	host._ship_key(KEY_E)
	await host._frames(3)
	var ghosted: bool = host.pawn.ghost == host.ship
	var glide := host.ship.vel.length()
	var g0 := host.pawn.body.global_position
	var r0 := host.ship.global_position
	await host.get_tree().create_timer(0.4).timeout
	# Along the deck: it was put a little over the floor, and settles onto it.
	var slid := Gravity.flat(host.pawn.body.global_position - g0, host.ship.ghost_up()).length()
	_check("up from the seat in flight: on its ghost, standing still on it as it glides", ghosted
			and glide > 1.0 and host.pawn.ghost == host.ship and slid < 0.05,
			"%.1f m/s, the ship %.1f m on, the pawn %.3f m along its deck" % [glide,
			(host.ship.global_position - r0).length(), slid])
	var glided := Time.get_ticks_msec()
	while (host.ship.riding or host.pawn.ghost != null) and Time.get_ticks_msec() - glided < 8000:
		await host._frames(1)
	_check("at rest: its bricks solid again, the pawn off its ghost onto them", not host.ship.riding
			and host.pawn.ghost == null and not GhostHulls.is_ghosted(host.pawn.body),
			"%.1f s, %d ghost build(s)" % [(Time.get_ticks_msec() - glided) / 1000.0, host.ship.ghost_builds])
	# Out of the seat: on its bridge's floor.
	var since := Time.get_ticks_msec()
	while (host._stepping_out >= 0 or not host.pawn.is_on_floor()) and Time.get_ticks_msec() - since < 6000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	c = host.ship.cell_at(host.pawn.feet())
	var seat := Vector3(host.ship.seat_cell)
	_check("out of the seat: on foot on the bridge's floor", host.on_foot and host.pawn.is_on_floor()
			and Vector2(c.x - seat.x - 0.5, c.z - seat.z - 0.5).length() < 4.0 and absf(c.y - seat.y) < 2.0,
			"at cell %s, the seat %s" % [str(c.snapped(Vector3(0.1, 0.1, 0.1))), str(host.ship.seat_cell)])
	loose = host.ship.bricks.find_detached_groups(host.ship.chunk) if host.ship.chunk >= 0 else []
	_check("its bricks solid again round its pilot in the air, every brick, nothing loose", host.ship.chunk >= 0 and not host.ship.riding
			and host.ship.bricks.get_alive_block_count(host.ship.chunk) == laid and loose.is_empty(),
			"%d loose group(s)" % loose.size())
	# The bridge's consoles (ShipBuild._consoles, Docs/RoomModules.md 7.11): looked at
	# from the seat, fore (the recipe's +X).
	var con: Dictionary = host.ship.recipe.meta.get("consoles", {})
	_check("the bridge's consoles, fore of the seat", int(con.get("bricks", 0)) > 0,
			"%d console brick(s)" % int(con.get("bricks", 0)))
	var s_org := host.ship.recipe.origin()
	var s_at := host.ship.global_transform * host.ship.cell_point(host.ship.seat_cell - s_org)
	var fore := host.ship.global_transform * host.ship.cell_point(host.ship.seat_cell + Vector3i(6, 0, 0) - s_org) - s_at
	host._face(Gravity.flat(fore, Gravity.up_at(s_at)).normalized())
	host.cam.global_transform.basis = host.cam.global_transform.basis * Basis(Vector3.RIGHT, -0.3)
	await host.get_tree().create_timer(0.3).timeout
	await _shot("hull_gate_bridge")
	# Its rooms furnished (KitFurnish): looking aft across the bridge from the seat.
	var from := int((host.ship.recipe.meta.get("furniture", {}) as Dictionary).get("from", host.ship.recipe.size()))
	var furnished := host.ship.recipe.size() - from
	_check("its rooms furnished, in bricks", furnished > 0, "%d furniture brick(s)" % furnished)
	# Stood in the middle of its most furnished room (kept clear), facing its furniture.
	var best := {}
	var best_n := 0
	var toward := Vector3.ZERO
	for sp: Dictionary in host.ship.recipe.meta.structure.spaces:
		var cols := {}
		for cc in sp.get("columns", []):
			cols[Vector2i(int(cc[0]), int(cc[1]))] = true
		var n := 0
		var sum := Vector3.ZERO
		for i in host.ship.recipe.size():
			var at := host.ship.recipe.cell_of(i)
			if i >= from and cols.has(Vector2i(at.x, at.z)) and at.y > int(sp.floor_y) and at.y < int(sp.ceil_y):
				n += 1
				sum += Vector3(at)
		if n > best_n:
			best_n = n
			best = sp
			toward = sum / n
	if best_n > 0:
		var lo := Vector2i(1 << 30, 1 << 30)
		var hi := -lo
		for cc in best.columns:
			lo = Vector2i(mini(lo.x, int(cc[0])), mini(lo.y, int(cc[1])))
			hi = Vector2i(maxi(hi.x, int(cc[0])), maxi(hi.y, int(cc[1])))
		var org := host.ship.recipe.origin()
		var mid := Vector3i((lo.x + hi.x) / 2, int(best.floor_y) + 1, (lo.y + hi.y) / 2)
		var stand := host.ship.global_transform * host.ship.cell_point(mid - org)
		host.pawn.place(stand)
		await host.get_tree().create_timer(0.5).timeout
		var look := host.ship.global_transform * host.ship.cell_point(Vector3i(toward) - org) - stand
		host._face(Gravity.flat(look, Gravity.up_at(stand)).normalized())
		host.cam.global_transform.basis = host.cam.global_transform.basis * Basis(Vector3.RIGHT, -0.6)
		await host.get_tree().create_timer(0.3).timeout
		print("[planet] hull_gate_room: %s, %d furniture brick(s)" % [String(best.kind), best_n])
	await _shot("hull_gate_room")
	# A window in its side (ShipBuild._windows): stood four studs in from a pane, facing it.
	var glass := RoomGrow._glass()
	var panes := 0
	var pane := Vector3i(0, -1, 0)
	# The hull's middle line: the bridge's seat's (the wings widen its bounds).
	var mid_z := float(host.ship.seat_cell.z + host.ship.recipe.origin().z)
	for i in host.ship.recipe.size():
		if host.ship.recipe.material_of(i) == glass:
			panes += 1
			var pc := host.ship.recipe.cell_of(i)
			if pane.y < 0 or pc.y < pane.y or pc.y == pane.y and absf(pc.x - host.ship.seat_cell.x) < absf(pane.x - host.ship.seat_cell.x):
				pane = pc
	_check("windows in its sides, glazed", panes > 0, "%d glass plate(s)" % panes)
	if pane.y >= 0:
		var org2 := host.ship.recipe.origin()
		var inward := 1 if pane.z < mid_z else -1
		# Its lowest row is WINDOW_SILL over the room's floor: stood on that floor.
		var g := host.ship.global_transform * host.ship.cell_point(pane - org2 + Vector3i(0, -ShipBuild.WINDOW_SILL, 4 * inward))
		host.pawn.place(g)
		await host.get_tree().create_timer(0.5).timeout
		var to := host.ship.global_transform * host.ship.cell_point(pane - org2) - g
		host._face(Gravity.flat(to, Gravity.up_at(g)).normalized())
		await host.get_tree().create_timer(0.3).timeout
	await _shot("hull_gate_window")
	# Its gravity generator shot out (GravityGenerator, 7.12): its own gravity gone
	# from inside it, the world's there instead; G cannot bring it back; the HUD
	# says so. Last: it takes bricks out of the ship.
	var gen_ids := GravityGenerator.blocks(host.ship.recipe)
	var own := Gravity.field_at(host.pawn.feet()) == host.ship.gravity_field()
	if host.ship.chunk >= 0:
		host.ship.bricks.kill_blocks(host.ship.chunk, gen_ids)
	await host.get_tree().create_timer(1.0).timeout
	host._ship_key(KEY_G)
	await host.get_tree().create_timer(0.5).timeout
	_check("its gravity generator shot out: the world's gravity inside it, G cannot turn its own on",
			not gen_ids.is_empty() and own and host.ship.generator_out() and not host.ship.pulls()
			and Gravity.field_at(host.pawn.feet()) == null and Gravity.pull_at(host.pawn.feet()) > 1.0
			and host.hud.text.contains("SHOT OUT"),
			"%d generator brick(s); its field before %s, after %s, %.1f m/s2" % [gen_ids.size(), own,
			Gravity.field_at(host.pawn.feet()) != null, Gravity.pull_at(host.pawn.feet())])
	if host._auto_gate:
		await _autopilot_run()
	print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(1 if _fail > 0 else 0)


## The autopilot (Docs/Hulls.md 7b): in the seat, on for the nearest other body;
## out of the seat, standing on its deck, the whole way there -- out of the
## planet's shell, through space, into the other's -- on its ghost or its bricks,
## never off the ship; let go over the other, at rest, the pawn on its bricks.
func _autopilot_run() -> void:
	host.pawn.place(host.ship.global_transform * host.ship.seat() + host.ship.global_basis.z * 2.0)
	await host.get_tree().create_timer(0.5).timeout
	host._ship_key(KEY_E)
	await host._frames(2)
	var best: PlanetBody = null
	var bd := INF
	var here := host.ship.space_xform(host.system).origin
	for b in host.system.bodies:
		if b == host.ship.ref:
			continue
		var d := (host.system.sys.pos(host.system.index_of(b), host.system.t) - here).length() - b.data.radius
		if d < bd:
			bd = d
			best = b
	if best == null:
		_check("another body to fly to", false)
		return
	host.ship.auto_target = best
	host.ship.autopilot = true
	var from := host.ship.ref
	await host.get_tree().create_timer(1.0).timeout
	host._ship_key(KEY_E)
	await host._frames(3)
	var t0 := Time.get_ticks_msec()
	var off_ship := 0
	var frames := 0
	var refs := {}
	var top := 0.0
	while host.ship.autopilot and Time.get_ticks_msec() - t0 < 300000:
		await host._frames(1)
		frames += 1
		refs[host.ship.ref] = true
		top = maxf(top, host.ship.vel.length())
		if not host.ship.holds(host._pawn_real()):
			off_ship += 1
	var secs := (Time.get_ticks_msec() - t0) / 1000.0
	_check("autopilot: from %s to %s, the pawn aboard the whole way" % [PlanetSystem.name_of(from), PlanetSystem.name_of(best)],
			not host.ship.autopilot and host.ship.ref == best and off_ship == 0 and refs.has(null),
			"%.0f s, top %.0f m/s, through space %s, %d frame(s) off the ship of %d" % [secs, top, refs.has(null),
			off_ship, frames])
	var t1 := Time.get_ticks_msec()
	while (host.ship.riding or host.pawn.ghost != null) and Time.get_ticks_msec() - t1 < 10000:
		await host._frames(1)
	_check("arrived: at rest over it, the pawn off its ghost on its bricks", not host.ship.riding and host.pawn.ghost == null
			and host.ship.holds(host._pawn_real()), "%.1f s" % ((Time.get_ticks_msec() - t1) / 1000.0))


func _run_belt_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.walker.frozen and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	host.board()
	await _ship_out()
	var to := -1
	for i in range(1, Universe.SYSTEMS):
		if to < 0 and host.system.universe.system(i).belt_outer > 0.0:
			to = i
	host.system.jump(to)
	await host._frames(3)
	var f := host.system.belt
	_check("a system with a belt", f != null, "%s, %.0f-%.0f km" % [host.system.sys.system_name, f.inner / 1000.0, f.outer / 1000.0])
	var dir := Vector3(0.6, 0.0, 0.8)
	host.ship.rel = Transform3D(Basis(Vector3(1.0, 2.0, 0.5).normalized(), 1.1), dir * (f.inner + f.outer) * 0.5)
	host.ship.vel = Vector3.ZERO
	await host._frames(10)
	_check("out of every shell, in it, its rocks drawn", host.ship.ref == null and host.system.frame_node() == host.ship and f.drawn > 20, "%d rocks" % f.drawn)
	await _shot("belt_gate_in")
	var off := 0.0
	var mm := f._mmi.multimesh
	var s2w := host.system.space_to_world()
	for i in mini(f.drawn, 40):
		var inst := mm.get_instance_transform(i).origin
		off = maxf(off, (f._mmi.global_transform * inst).distance_to(s2w * (inst + f.mid())))
	_check("each rock drawn where it is (the ship turned)", off < 1.0, "%.1f m out" % off)
	var at := host.ship.rel.origin
	await host.get_tree().create_timer(3.0).timeout
	_check("stopped among them is stopped", host.ship.rel.origin.distance_to(at) < 5.0, "%.1f m in 3 s" % host.ship.rel.origin.distance_to(at))
	# Slow, toward the nearest rock: it comes on evenly, and the ship does move.
	var best := Vector3.ZERO
	var best_d := INF
	var c := RockField.cell_of(host.ship.rel.origin)
	for x in range(c.x - 2, c.x + 3):
		for y in range(c.y - 1, c.y + 2):
			for z in range(c.z - 2, c.z + 3):
				for e in f.rocks_in(Vector3i(x, y, z)):
					var d := (e[0] as Vector3).distance_to(host.ship.rel.origin)
					if d < best_d and d > 60.0:
						best_d = d
						best = e[0]
	host.ship.aim(best - host.ship.rel.origin, host.ship.rel.basis.y)
	host.ship.thrust = Vector3(0.0, 0.0, 0.002)
	await host.get_tree().create_timer(2.0).timeout
	var last := -1.0
	var step := host.get_process_delta_time()
	var steps: Array[float] = []
	for k in 120:
		await host.get_tree().process_frame
		var d := (f._mmi.global_transform * (best - f.mid())).distance_to(host.ship.camera.global_position)
		if last >= 0.0:
			steps.append(absf(d - last) / maxf(step, 1e-4))
		last = d
		step = host.get_process_delta_time()
	var mean := 0.0
	for v in steps:
		mean += v
	mean /= steps.size()
	var spread := 0.0
	for k in range(1, steps.size()):
		spread += (steps[k] - steps[k - 1]) * (steps[k] - steps[k - 1])
	spread = sqrt(spread / (steps.size() - 1))
	_check("slow past a rock, even (%.2f m/s, the ship at %.0f km)" % [host.ship.vel.length(), host.ship.rel.origin.length() / 1000.0], mean > 2.0 and spread / mean < 0.1,
			"%.2f m/s seen, spread %.2f m/s" % [mean, spread])
	# Fast at it: stopped by it however big the step.
	host.ship.rel.origin = best - (best - host.ship.rel.origin).normalized() * 900.0
	host.ship.aim(best - host.ship.rel.origin, host.ship.rel.basis.y)
	host.ship.vel = (best - host.ship.rel.origin).normalized() * 1500.0
	host.ship.thrust = Vector3(0.0, 0.0, 1.0)
	var rams := host.ship.rams
	t0 = Time.get_ticks_msec()
	while host.ship.rams == rams and Time.get_ticks_msec() - t0 < 4000:
		await host._frames(1)
	host.ship.thrust = Vector3.ZERO
	var gap := host.ship.rel.origin.distance_to(best)
	_check("at 1,500 m/s a rock still stops it", host.ship.rams > rams and gap < 80.0, "%.1f m from its centre" % gap)
	print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(1 if _fail > 0 else 0)


func _run_save_gate() -> void:
	if _save_stage == 0:
		for a in OS.get_cmdline_user_args():
			if a.begins_with("--stage="):
				_save_stage = int(a.get_slice("=", 1))
	var saved: bool = host.saver.state.get("at") != null
	if saved:
		_check("a saved game opens dark, the spawn never on screen", host._flash.color == Color(0, 0, 0, 1))
	var t0 := Time.get_ticks_msec()
	while (host.pawn == null or host.saver == null or not host.saver.live) and Time.get_ticks_msec() - t0 < 90000:
		await host._frames(1)
	if saved:
		_check("and light once the player is back", host.saver.live and host._flash.color.a == 0.0, "after %.1f s" % ((Time.get_ticks_msec() - t0) / 1000.0))
	await host.get_tree().create_timer(1.0).timeout
	var notes := UniverseSave._read(GATE_NOTES)
	var town: Vector3 = host.town_dirs[0]
	var near := func() -> int:
		for i in host.buildings.sites.size():
			if host.buildings.sites[i].bricked:
				return i
		return -1
	var wall := func(pb: PlanetBuildings, b: PlanetBody, i: int) -> void:
		var site = pb.sites[i]
		host._structure_hit(b.global_transform * (site.frame * Vector3(site.fx * 0.175, 3.0, 0.2)), Vector3.ZERO, {"blast": true, "radius": 3.0, "hp": 0})
	var wait_bricked := func(pb: PlanetBuildings) -> void:
		var since := Time.get_ticks_msec()
		while pb.bricked_count == 0 and Time.get_ticks_msec() - since < 30000:
			await host._frames(1)
	if _save_stage == 1:
		_check("a first start: nothing to come back to", host.saver.state.get("at") == null)
		host.setup_ai(town)
		host.ai.policy = CombatPolicy.new()
		host.kit.use_services(host.ai)
		host._home_garrison()
		var g: PlanetGarrison = host.garrisons[host.planet]
		host.pawn.health.layer_configs[0].max_value = 1e7
		host.pawn.health.reset()
		var feet := _surface(host._round_dir(town, host.spawn_dir, 50.0))
		t0 = Time.get_ticks_msec()
		while host._ground_hit(feet) == Vector3.INF and Time.get_ticks_msec() - t0 < 30000:
			await host._frames(1)
		host.pawn.place(feet + Gravity.up_at(feet) * 0.3)
		t0 = Time.get_ticks_msec()
		while g.squad == null and Time.get_ticks_msec() - t0 < 40000:
			await host._frames(1)
		await wait_bricked.call(host.buildings)
		var i: int = near.call()
		wall.call(host.buildings, host.planet, i)
		await host.get_tree().create_timer(1.0).timeout
		var gone := host.buildings.site_gone(i).size()
		var t_near: Array = host.trees.trees_near(host.spawn_dir, 400.0)
		var tree_cell: Vector3i = t_near[0].key
		var tree_i: int = t_near[0].index
		host._structure_hit(host.planet.global_transform * (t_near[0].at as Vector3), Vector3.ZERO, {"blast": true, "radius": 1.0, "hp": 0})
		if not host.trees.knock(tree_cell, tree_i, Vector3.RIGHT) and host.trees.knocked_count == 0:
			print("[planet] save gate: the tree's cell is not built")
		var q := g.squad
		q.alive()[0].pawn.health.apply_impact(1e6, &"")
		q.alive()[0].pawn.health.apply_impact(60.0, &"")
		# A piece knocked off the top of that building, left where it lands: the
		# rubble a save keeps.
		var s = host.buildings.sites[i]
		var top := PackedInt32Array()
		var dims: Vector3i = host.buildings.bricks.get_chunk_dims(s.chunk)
		for yc in range(dims.y - 1, -1, -1):
			for zc in dims.z:
				for xc in dims.x:
					var bid: int = host.buildings.bricks.block_at(s.chunk, Vector3i(xc, yc, zc))
					if bid >= 0 and not host.buildings.bricks.is_block_absent(s.chunk, bid) and not top.has(bid):
						top.append(bid)
			if top.size() >= 20:
				break
		top = top.slice(0, 20)
		s.collision.disable(top)
		for b in s.collision.bands_of(top):
			if not s.remesh.has(b):
				s.remesh.append(b)
		var pc := host.buildings.pieces
		pc.shed(s.chunk, [top])
		host.buildings.bricks.bake_chunk_async(s.chunk)
		t0 = Time.get_ticks_msec()
		while (pc.pieces.is_empty() or pc.moving() > 0) and Time.get_ticks_msec() - t0 < 20000:
			await host._frames(1)
		var kept := 0
		var kept_bricks := 0
		var piece_at := Vector3.INF
		for p in pc.pieces:
			if is_instance_valid(p.body) and p.fading_since == 0:
				kept += 1
				kept_bricks += host.buildings.bricks.get_alive_block_count(p.chunk)
				piece_at = host.planet.to_local(p.body.global_position)
		_check("rubble lies about, settled", kept > 0 and pc.moving() == 0, "%d piece(s), %d bricks" % [kept, kept_bricks])
		# Its bricks left the wall too: what is gone from it now.
		gone = host.buildings.site_gone(i).size()
		await host.get_tree().create_timer(1.0).timeout
		host.system.t = 777.0
		var hurt: float = q.alive()[0].pawn.health.total_current()
		host.saver.save_now()
		var keep := {"site": i, "gone": gone, "trees": host.trees.knocked_count, "left": q.alive().size(), "hurt": hurt,
				"at": host.planet.to_local(host.pawn.feet()), "ship": host.ship.rel,
				"pieces": kept, "piece_bricks": kept_bricks, "piece_at": piece_at}
		UniverseSave._write(GATE_NOTES, keep)
		_check("the fight written, in place", gone > 0 and FileAccess.file_exists(host.saver.save.dir() + "s0_b%d.dat" % host.system.index_of(host.planet)),
				"%d bricks gone, %d trees, %d soldiers, in %.1f ms" % [gone, host.trees.knocked_count, q.alive().size(), host.saver.write_us / 1000.0])
	elif _save_stage == 2:
		_check("the clock as it was", is_equal_approx(host.system.t, 777.0), "%.0f s" % host.system.t)
		var off := host.planet.to_local(host.pawn.feet()).distance_to(notes.at)
		_check("the player where they were, on foot", host.on_foot and off < 1.0, "%.2f m off" % off)
		_check("the ship where it was", host.ship.rel.is_equal_approx(notes.ship) and host.ship.landed)
		var pc := host.buildings.pieces
		var back := 0
		var back_bricks := 0
		var off_piece := INF
		for p in pc.pieces:
			if is_instance_valid(p.body) and p.settled:
				back += 1
				back_bricks += host.buildings.bricks.get_alive_block_count(p.chunk)
				off_piece = minf(off_piece, host.planet.to_local(p.body.global_position).distance_to(notes.piece_at))
		_check("its rubble back where it lay, settled, brick for brick", back == int(notes.pieces) and back_bricks == int(notes.piece_bricks)
				and off_piece < 0.5, "%d piece(s) of %d, %d bricks of %d, %.2f m off" % [back, int(notes.pieces), back_bricks, int(notes.piece_bricks), off_piece])
		var hit0 := pc.hit_killed
		if not pc.pieces.is_empty():
			# On one of its bricks: its centre of mass may be air.
			var p0 = pc.pieces[0]
			var boxes: Array = host.buildings.bricks.get_block_boxes(p0.chunk)
			var aim: Vector3 = host.buildings.bricks.get_chunk_transform(p0.chunk) * (boxes[0].pos as Vector3) if not boxes.is_empty() else p0.body.global_position
			pc.damage(p0, aim, {"blast": true, "radius": 1.5, "hp": 0})
		_check("and it breaks again", pc.hit_killed > hit0, "%d bricks" % (pc.hit_killed - hit0))
		host.setup_ai(town)
		host.ai.policy = CombatPolicy.new()
		host.kit.use_services(host.ai)
		host._home_garrison()
		host.pawn.health.layer_configs[0].max_value = 1e7
		host.pawn.health.reset()
		var g: PlanetGarrison = host.garrisons[host.planet]
		t0 = Time.get_ticks_msec()
		while g.squad == null and Time.get_ticks_msec() - t0 < 30000:
			await host._frames(1)
		_check("those left of the squad, as they were, the same wave", g.squad != null and g.squad.alive().size() == int(notes.left) and g.wave == 1,
				"%d left" % (g.squad.alive().size() if g.squad != null else 0))
		_check("the hurt one still hurt", g.squad != null and absf(g.squad.alive()[0].pawn.health.total_current() - float(notes.hurt)) < 1.0)
		var i: int = notes.site
		_check("its wall's bricks gone again", host.buildings.site_gone(i).size() == int(notes.gone), "%d" % host.buildings.site_gone(i).size())
		await wait_bricked.call(host.buildings)
		_check("in the bricks laid too", host.buildings.sites[i].chunk >= 0 and bricks_gone(host.buildings, i) >= int(notes.gone), "%d" % bricks_gone(host.buildings, i))
		_check("the tree still down", host.trees.knocked_count == int(notes.trees), "%d" % host.trees.knocked_count)
		host.board()
		await _ship_out()
		host.open_map()
		await host._frames(2)
		for k in host.map.rows.size():
			if int(host.map.rows[k][3]) > 0:
				host.map.pick = k
				break
		var to := host.map.chosen()
		host.map.visible = false
		_check("jumped to the map's pick", await _jump_when_open(to), host.system.jump_block())
		await host._frames(3)
		var world: PlanetBody = null
		for b in host.system.bodies:
			if world == null and not b.data.towns.is_empty():
				world = b
		await _ship_down_on(world)
		host.unboard()
		await host.get_tree().create_timer(2.0).timeout
		var pb: PlanetBuildings = host.system.built[world]
		var side: Vector3 = (world.data.towns[0] as Vector3).cross(Vector3.UP).normalized()
		var spot: Vector3 = world.global_transform * world.data.surface_point((world.data.towns[0] as Vector3).rotated(side, 40.0 / world.data.radius))
		# Its ground first: put down before it is solid, the pawn fell through it
		# and was saved 2 m under the surface, falling (the 2.9 m stage 3 found).
		t0 = Time.get_ticks_msec()
		while host._ground_hit(spot) == Vector3.INF and Time.get_ticks_msec() - t0 < 30000:
			await host._frames(1)
		# On the ground's collider, not the planet's sum (surface_point): the
		# meshed ground stood ~2 m over it here, the pawn was put INSIDE it and
		# saved there, and the load rightly lifted it out (keep_over_ground) --
		# the 2.16-2.52 m stage 3 read (Docs/PlanetCost.md 10).
		# The ground's own layer only, from just over the sum's surface: a ray from
		# 50 m up (_ground_hit) meets a roof, a tree or the ship first.
		var gup := Gravity.up_at(spot)
		var gq := PhysicsRayQueryParameters3D.create(spot + gup * 15.0, spot - gup * 15.0, Layers.WORLD)
		gq.exclude = [host.pawn.body.get_rid()]
		var gh := host.get_world_3d().direct_space_state.intersect_ray(gq)
		var ground: Vector3 = gh.position if not gh.is_empty() else spot
		print("[save] stage 2: the ground %.2f m over the sum's surface there" % (ground - spot).dot(gup))
		host.pawn.place(ground + gup * 0.3)
		await wait_bricked.call(pb)
		var w_site := -1
		for k in pb.sites.size():
			if w_site < 0 and pb.sites[k].bricked:
				w_site = k
		wall.call(pb, world, w_site)
		await host.get_tree().create_timer(1.0).timeout
		# Standing, not still falling, when it is written.
		t0 = Time.get_ticks_msec()
		while not host.pawn.body.is_on_floor() and Time.get_ticks_msec() - t0 < 5000:
			await host._frames(1)
		host.saver.save_now()
		notes["world"] = host.system.index_of(world)
		notes["w_site"] = w_site
		notes["w_gone"] = pb.site_gone(w_site).size()
		notes["system"] = to
		notes["w_at"] = world.to_local(host.pawn.feet())
		UniverseSave._write(GATE_NOTES, notes)
		_check("on a world of another system, a wall blown, written", int(notes.w_gone) > 0, "%s, %d bricks" % [world.data.planet_name, notes.w_gone])
	elif _save_stage == 3:
		_check("back in that system, on that world", host.system.system_index == int(notes.system) and host.system.anchor == host.system.bodies[int(notes.world)],
				"system %d" % host.system.system_index)
		var world: PlanetBody = host.system.anchor
		var off := world.to_local(host.pawn.feet()).distance_to(notes.w_at)
		var want_l: Vector3 = notes.w_at
		var aim_l := world.to_local(host.saver._world_point())
		var now_l := world.to_local(host.pawn.feet())
		var up_l := want_l.normalized()
		print("[save] stage 3: saved %s, resume aimed %s (%.2f m off it, %.2f up), feet now %s (%.2f m off, %.2f up)" % [
				want_l, aim_l, aim_l.distance_to(want_l), (aim_l - want_l).dot(up_l), now_l,
				now_l.distance_to(want_l), (now_l - want_l).dot(up_l)])
		var hit := host._ground_hit(host.pawn.feet() + Gravity.up_at(host.pawn.feet()) * 0.5)
		var sp := host.get_world_3d().direct_space_state
		var q := PhysicsRayQueryParameters3D.create(host.pawn.feet() + Gravity.up_at(host.pawn.feet()) * 0.3,
				host.pawn.feet() - Gravity.up_at(host.pawn.feet()) * 6.0)
		q.exclude = [host.pawn.body.get_rid()]
		var under := sp.intersect_ray(q)
		print("[save] stage 3: analytic ground %.2f m under the feet; ground hit %s; ray down meets %s; ground saves %d; on floor %s" % [
				world.altitude_of(host.pawn.feet()), hit, (str(under.collider) + " at %.2f m" % (under.position as Vector3).distance_to(host.pawn.feet())) if not under.is_empty() else "nothing",
				host.ground_saves, host.pawn.body.is_on_floor()])
		_check("the player where they were, on foot, the ship down", host.on_foot and off < 1.5 and host.ship.landed and host.ship.ref == world, "%.2f m off" % off)
		var pb: PlanetBuildings = host.system.built[world]
		_check("its wall's bricks gone", pb.site_gone(int(notes.w_site)).size() == int(notes.w_gone), "%d" % pb.site_gone(int(notes.w_site)).size())
		host.board()
		await _ship_out()
		_check("jumped home", await _jump_when_open(0), host.system.jump_block())
		await host._frames(3)
		await _ship_down_on(host.planet, host.spawn_dir)
		host.unboard()
		await host.get_tree().create_timer(1.0).timeout
		_check("home again, its wall's bricks still gone", host.buildings.site_gone(int(notes.site)).size() == int(notes.gone), "%d" % host.buildings.site_gone(int(notes.site)).size())
		var n := host.universes
		n.open(host.saver.save.universe_id, host.saver.save.root)
		_save_stage = 4
		# The scene is loaded again for stage 4: its checks so far go with it,
		# or stage 3's never reach the summary and the exit code.
		_save_ok = _ok
		_save_fail = _fail
		host._play_universe(n.new_universe())
		return
	elif _save_stage == 4:
		_check("a new universe: its own seed, nothing come back", host.saver.save.seed_value != 1 and host.saver.state.get("at") == null and host.buildings.site_gone(int(notes.site)).is_empty(),
				"%s, seed %d" % [host.saver.save.display_name, host.saver.save.seed_value])
		_check("and two universes on disk", UniverseSave.list(UniverseSave.TEST_ROOT).size() == 2)
	_ok += _save_ok
	_fail += _save_fail
	print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(1 if _fail > 0 else 0)


func bricks_gone(pb: PlanetBuildings, i: int) -> int:
	return pb.bricks.get_dead_blocks(pb.sites[i].chunk).size() + pb.bricks.get_detached_blocks(pb.sites[i].chunk).size()


## Home's wave 5 (PlanetGarrison.MECH_FROM): a mech comes with the squad and the
## tank, piloted, on the mech map, and fights. Starts at wave 5 rather than
## fighting through four.
func _run_mechwave_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	host.setup_ai(host.town_dirs[0])
	host.ai.policy = CombatPolicy.new()
	host.kit.use_services(host.ai)
	host._home_garrison()
	var g: PlanetGarrison = host.garrisons[host.planet]
	host.pawn.health.layer_configs[0].max_value = 1e7
	host.pawn.health.reset()
	# As if four waves had gone: the town's next is the fifth.
	g.town = 0
	g.wave = PlanetGarrison.MECH_FROM - 1
	var town: Vector3 = host.town_dirs[0]
	var feet := _surface(host._round_dir(town, host.spawn_dir, 50.0))
	t0 = Time.get_ticks_msec()
	while host._ground_hit(feet) == Vector3.INF and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	host.pawn.place(feet + Gravity.up_at(feet) * 0.3)
	host._face(Gravity.flat(_surface(town) - feet, Gravity.up_at(feet)).normalized())
	t0 = Time.get_ticks_msec()
	while (g.squad == null or g.wave != PlanetGarrison.MECH_FROM) and Time.get_ticks_msec() - t0 < 40000:
		await host._frames(1)
	var br := g.mech
	_check("wave 5 brings a mech, piloted, with the tank", is_instance_valid(br) and br.mech.pilot_pawn != null
			and is_instance_valid(g.tank) and g.status().contains("a mech"), g.status())
	if not is_instance_valid(br):
		print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
		host.get_tree().quit(1)
		return
	var from := br.mech.feet().distance_to(host.pawn.feet())
	var low := INF
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 40000 and br.shots == 0:
		await host._frames(1)
		if is_instance_valid(br):
			low = minf(low, _over_ground(br.mech.feet()))
	var to := br.mech.feet().distance_to(host.pawn.feet()) if is_instance_valid(br) else INF
	_check("it comes for the player and fires, on the ground", is_instance_valid(br) and not br.is_dead()
			and (br.shots > 0 or to < from - 10.0) and low > -1.0,
			"%.0f m -> %.0f m, %d shot(s), lowest %.2f m over the ground, %.0f s" % [from, to, br.shots if is_instance_valid(br) else 0,
			low, (Time.get_ticks_msec() - t0) / 1000.0])
	await _shot("mechwave_gate")
	# Saved hurt, and back (PlanetGarrison.to_save through bytes): the tank and the
	# mech where they were, as hurt as they were.
	g.tank.health.apply_impact(g.tank.health.total_current() * 0.3, &"")
	br.mech.health.apply_impact(br.mech.health.total_current() * 0.3, &"")
	var tank_at := host.planet.to_local(g.tank.feet())
	var tank_hp := g.tank.health.total_current()
	var mech_at := host.planet.to_local(br.mech.feet())
	var mech_hp := br.mech.health.total_current()
	var saved: Dictionary = bytes_to_var(var_to_bytes(g.to_save()))
	g._drop()
	g.restore(saved)
	t0 = Time.get_ticks_msec()
	while (not is_instance_valid(g.tank) or not is_instance_valid(g.mech)) and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	var tank_off := host.planet.to_local(g.tank.feet()).distance_to(tank_at) if is_instance_valid(g.tank) else INF
	var mech_off := host.planet.to_local(g.mech.mech.feet()).distance_to(mech_at) if is_instance_valid(g.mech) else INF
	_check("saved and back: its tank and its mech where they were, as hurt", tank_off < 3.0 and mech_off < 3.0
			and absf(g.tank.health.total_current() - tank_hp) < 1.0 and absf(g.mech.mech.health.total_current() - mech_hp) < 1.0
			and g.wave == PlanetGarrison.MECH_FROM,
			"tank %.1f m off, %.0f of %.0f hp; mech %.1f m off, %.0f of %.0f hp; wave %d" % [tank_off,
			g.tank.health.total_current() if is_instance_valid(g.tank) else -1.0, tank_hp, mech_off,
			g.mech.mech.health.total_current() if is_instance_valid(g.mech) else -1.0, mech_hp, g.wave])
	print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(1 if _fail > 0 else 0)


func _run_home_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	host.setup_ai(host.town_dirs[0])
	host.ai.policy = CombatPolicy.new()
	host.kit.use_services(host.ai)
	host._home_garrison()
	var g: PlanetGarrison = host.garrisons[host.planet]
	var home_ai := host.ai
	host.pawn.health.layer_configs[0].max_value = 1e7
	host.pawn.health.reset()
	await host.get_tree().create_timer(2.0).timeout
	_check("quiet at the spawn, 220 m off", g.squad == null and g.wave == 0, "%.0f m" % host.pawn.feet().distance_to(_surface(host.town_dirs[0])))
	var town: Vector3 = host.town_dirs[0]
	var feet := _surface(host._round_dir(town, host.spawn_dir, 50.0))
	t0 = Time.get_ticks_msec()
	while host._ground_hit(feet) == Vector3.INF and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	host.pawn.place(feet + Gravity.up_at(feet) * 0.3)
	host._face(Gravity.flat(_surface(town) - feet, Gravity.up_at(feet)).normalized())
	var raised := func(n: int) -> void:
		var since := Time.get_ticks_msec()
		while (g.squad == null or g.wave != n) and Time.get_ticks_msec() - since < 40000:
			await host._frames(1)
	await raised.call(1)
	_check("walked into, its first squad, four strong", g.squad != null and g.squad.alive().size() == 4)
	_check("on home's own AI, no other made", host.ai == home_ai and host.ai_of[host.planet] == home_ai and host.kit.services == home_ai)
	var q := g.squad
	var fired := false
	t0 = Time.get_ticks_msec()
	while not fired and Time.get_ticks_msec() - t0 < 40000:
		await host._frames(2)
		for m in q.alive():
			fired = fired or m.shots > 0
	_check("it fights", fired, g.status())
	await _shot("home_gate_fight")
	var sizes: Array[int] = []
	var nearest := INF
	var kinds := {}
	for n in range(2, 5):
		for m in g.squad.alive():
			m.pawn.health.apply_impact(1e6, &"")
		t0 = Time.get_ticks_msec()
		while g.squad != null and Time.get_ticks_msec() - t0 < 8000:
			await host._frames(1)
		if n == 2:
			_check("between waves it says when the next is", g.status().contains("wave 2 in"), g.status())
		g.next_wave = 0.0
		await raised.call(n)
		if g.squad == null:
			break
		sizes.append(g.squad.alive().size())
		for m in g.squad.alive():
			nearest = minf(nearest, m.pawn.feet().distance_to(host.pawn.feet()))
			kinds[m.get_meta(&"unit", &"")] = true
	_check("each wave bigger, to the most", str(sizes) == "[6, 8, 8]", str(sizes))
	_check("later waves bring more than rifles", kinds.size() >= 3, ", ".join(kinds.keys()))
	_check("none on the player's head", nearest > 40.0, "%.0f m" % nearest)
	var came := nearest
	t0 = Time.get_ticks_msec()
	while came > nearest - 15.0 and Time.get_ticks_msec() - t0 < 40000:
		await host._frames(2)
		for m in g.squad.alive():
			came = minf(came, m.pawn.feet().distance_to(host.pawn.feet()))
	_check("and it comes for them, unseen", came <= nearest - 15.0, "%.0f m -> %.0f m" % [nearest, came])
	await host.get_tree().create_timer(2.0).timeout
	var low := INF
	for m in g.squad.alive():
		low = minf(low, _over_ground(m.pawn.feet()))
	_check("on the ground where it came in", absf(low) < 1.5, "%.2f m" % low)
	# Wave 4 brought a tank: crewed, and it comes for the player -- at the pace of
	# the squad it screens (TankBrain.escort), as the city's does.
	var tk := g.tank
	var tank_from := tk.feet().distance_to(host.pawn.feet()) if is_instance_valid(tk) else INF
	var tank_low := INF
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 20000:
		await host._frames(1)
		if is_instance_valid(tk):
			tank_low = minf(tank_low, _over_ground(tk.feet()))
	var tank_to := tk.feet().distance_to(host.pawn.feet()) if is_instance_valid(tk) else INF
	_check("wave 4 brings a tank, crewed, and it comes for the player", is_instance_valid(tk) and tk.crew_count() == 2
			and not tk.is_wrecked() and tank_to < tank_from - 3.0 and tank_low > -1.0 and g.status().contains("a tank"),
			"%.0f m -> %.0f m in 20 s, lowest %.2f m over the ground, %s" % [tank_from, tank_to, tank_low, g.status()])
	await _shot("home_gate_tank")
	print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(1 if _fail > 0 else 0)


func _run_garrison_gate() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--size="):
			PlanetGarrison.test_buildings = int(arg.trim_prefix("--size="))
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	host.setup_ai(host.town_dirs[0])
	host.kit.use_services(host.ai)
	var home_ai := host.ai
	host.pawn.health.layer_configs[0].max_value = 1e7
	host.pawn.health.reset()
	host.board()
	await _ship_out()
	host.open_map()
	await host._frames(2)
	for i in host.map.rows.size():
		if int(host.map.rows[i][3]) > 0:
			host.map.pick = i
			break
	var to := host.map.chosen()
	host.map.visible = false
	host.system.jump(to)
	await host._frames(3)
	var world: PlanetBody = null
	for b in host.system.bodies:
		if world == null and not b.data.towns.is_empty():
			world = b
	# Its town nearest the sun.
	var noon := world.global_basis.inverse() * (host.system.star.global_position - world.global_position).normalized()
	var town: Vector3 = world.data.towns[0]
	for d in world.data.towns:
		if (d as Vector3).dot(noon) > town.dot(noon):
			town = d
	var side := town.cross(Vector3.UP if absf(town.y) < 0.9 else Vector3.RIGHT).normalized()
	var land := town.rotated(side, 150.0 / world.data.radius)
	# Inside a soldier's sight (Soldier.SIGHT_RANGE) of the town's middle.
	var edge := town.rotated(side, 50.0 / world.data.radius)
	var ok_land: bool = await _ship_down_on(world, land)
	_check("down by a town of %s" % world.data.planet_name, ok_land and host.system.anchor == world, "%.1f m" % host.ship.altitude)
	_check("no garrison raised from the seat", not host.garrisons.has(world) or (host.garrisons[world] as PlanetGarrison).town < 0)
	var stand := func() -> void:
		host.unboard()
		var feet := world.global_transform * world.data.surface_point(edge)
		var since := Time.get_ticks_msec()
		while host._ground_hit(feet) == Vector3.INF and Time.get_ticks_msec() - since < 30000:
			await host._frames(1)
			feet = world.global_transform * world.data.surface_point(edge)
		await host.get_tree().create_timer(1.0).timeout
		feet = world.global_transform * world.data.surface_point(edge)
		host.pawn.place(feet + Gravity.up_at(feet) * 0.3)
		host._face(Gravity.flat(world.global_transform * world.data.surface_point(town) - feet, Gravity.up_at(feet)).normalized())
	await stand.call()
	var g: PlanetGarrison = host.garrisons.get(world)
	t0 = Time.get_ticks_msec()
	while (g == null or g.squad == null) and Time.get_ticks_msec() - t0 < 40000:
		await host._frames(1)
		g = host.garrisons.get(world)
	# As big as its town: squads of four, its officer holding the middle, a tank and a
	# mech in the biggest (PlanetGarrison.plan_for).
	var plan := PlanetGarrison.plan_for(g.town_buildings(g.town)) if g != null else {}
	var fours := g != null and g.squads.size() == int(plan.get("squads", -1))
	if g != null:
		for gq in g.squads:
			fours = fours and gq.alive().size() == 4
	var lead_holds: bool = g != null and g.officer != null and g.officer.get_meta(&"unit", &"") == &"officer" \
			and g.officer.assignment != null and g.officer.assignment.task == SquadMsg.Task.HOLD
	_check("the town's garrison is raised as big as the town", g != null and g.squad != null and fours and lead_holds
			and g._tank_up() == bool(plan.get("tank", false)) and g._mech_up() == bool(plan.get("mech", false)),
			"%d buildings: %s; %s" % [g.town_buildings(g.town) if g != null else -1, plan, g.status() if g != null else ""])
	if g != null and g.squads.size() > 1:
		var apart := INF
		for k in range(1, g.squads.size()):
			apart = minf(apart, g.squads[k].center().distance_to(g.squad.center()))
		_check("its other squads stand away from the first", apart > 12.0, "nearest %.1f m" % apart)
	if g != null and g.squad != null:
		var mix: Array = PlanetGarrison.WAVE_KINDS[g.mix_index()]
		var theirs: Array = []
		var own := true
		for m in g.squad.alive():
			theirs.append(m.get_meta(&"unit", &""))
			own = own and mix.has(m.get_meta(&"unit", &""))
		var mixes := {}
		for k in 12:
			mixes[g.mix_index(k)] = true
		_check("its first squad drawn from its town's own mix; towns differ", own and mixes.size() >= 2,
				"mix %d: %s; %d mixes over 12 towns" % [g.mix_index(), ", ".join(theirs), mixes.size()])
	_check("on the world's own AI, the player's kit with it", host.ai_of.get(world) == host.ai and host.ai != home_ai and host.kit.services == host.ai
			and host.ai.pawns.has(host.pawn) and not home_ai.pawns.has(host.pawn))
	var q := g.squad
	var start := INF
	for m in q.alive():
		start = minf(start, m.pawn.feet().distance_to(host.pawn.feet()))
	var nearest := start
	var fired_at := -1.0
	var body_ticks := 0
	var floor_ticks := 0
	var sunk := 0.0
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 60000:
		await host.get_tree().physics_frame
		var shots := 0
		for m in q.alive():
			var f := m.pawn.feet()
			nearest = minf(nearest, f.distance_to(host.pawn.feet()))
			body_ticks += 1
			floor_ticks += 1 if m.pawn.body.is_on_floor() else 0
			sunk = minf(sunk, world.altitude_of(f) - world.data.height(world.dir_of(f)))
			shots += m.shots
		if shots > 0 and fired_at < 0.0:
			fired_at = (Time.get_ticks_msec() - t0) / 1000.0
		if start - nearest >= 15.0 and fired_at >= 0.0:
			break
	await _shot("garrison_gate_fight")
	var states := {}
	for m in q.alive():
		states[m.state] = int(states.get(m.state, 0)) + 1
	print("[planet] garrison: %s; play %s; %d alive" % [states, q.play, q.alive().size()])
	_check("it sees the player and closes on them (>= 15 m)", start - nearest >= 15.0, "%.1f m -> %.1f m" % [start, nearest])
	_check("it fires", fired_at >= 0.0, "first at %.1f s" % fired_at)
	if g.squads.size() > 1:
		# The officer's word: the squads that have seen nobody know of the player too.
		t0 = Time.get_ticks_msec()
		while g._hunts.size() < g.squads.size() and Time.get_ticks_msec() - t0 < 10000:
			await host._frames(5)
		_check("on the officer's word every squad hunts the player", g._hunts.size() == g.squads.size(),
				"%d of %d" % [g._hunts.size(), g.squads.size()])
	_check("on the ground, nobody through it", floor_ticks > body_ticks * 0.9 and sunk > -0.5, "%d of %d on the floor, %.2f m" % [floor_ticks, body_ticks, sunk])
	# Left: it sleeps where it was, and is where it was on waking.
	host.board()
	_check("in the seat the player is out of the fight", not host.ai.pawns.has(host.pawn))
	await _ship_out()
	var keep := {}
	for m in q.alive():
		keep[m] = world.to_local(m.pawn.body.global_position)
	var off := [INF]
	host.system.woke.connect(func(b: Node3D, _o: Vector3) -> void:
		if b == world and off[0] == INF:
			off[0] = 0.0
			for m in keep:
				off[0] = maxf(off[0], world.to_local(m.pawn.body.global_position).distance_to(keep[m])))
	_check("left, it sleeps with its world", host.system.anchor != world and g.process_mode == Node.PROCESS_MODE_DISABLED and g.get_parent() == world)
	await _ship_down_on(world, land)
	_check("back, each where it was", off[0] < 0.01 and g.get_parent() == host and host.kit.services == host.ai_of[world], "%.4f m off" % off[0])
	await stand.call()
	t0 = Time.get_ticks_msec()
	while g._held and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	var low := INF
	for m in q.alive():
		low = minf(low, world.altitude_of(m.pawn.feet()) - world.data.height(world.dir_of(m.pawn.feet())))
	_check("held till the ground was there: nobody fell", not g._held and absf(low) < 1.5, "lowest %.2f m" % low)
	var shots0 := 0
	for m in q.alive():
		shots0 += m.shots
	var net := host.ai.nav_net as PlanetNavNet
	var path := PackedVector3Array()
	t0 = Time.get_ticks_msec()
	while path.is_empty() and Time.get_ticks_msec() - t0 < 10000:
		await host.get_tree().create_timer(0.5).timeout
		path = net.find_path(q.alive()[0].pawn.feet(), host.pawn.feet(), 200000)
	var worst := 0.0
	for k in path:
		worst = maxf(worst, absf(world.altitude_of(k) - world.data.height(world.dir_of(k))))
	_check("its paths still lie on the ground (the net followed the world)", path.size() > 2 and worst < 2.0, "%d points, %.2f m" % [path.size(), worst])
	t0 = Time.get_ticks_msec()
	var shots1 := shots0
	while shots1 == shots0 and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(5)
		shots1 = 0
		for m in q.alive():
			shots1 += m.shots
	_check("and it fights on", shots1 > shots0, "a round in %.1f s; %s" % [(Time.get_ticks_msec() - t0) / 1000.0, g.status()])
	if shots1 == shots0:
		var what := {}
		for m in q.alive():
			what[m.state] = int(what.get(m.state, 0)) + 1
		print("[planet] garrison: %s, play %s, order %s, nearest %.1f m" % [what, q.play, q.order != null, q.alive()[0].pawn.feet().distance_to(host.pawn.feet())])
	# Wiped out: every squad, the officer, the tank and the mech.
	var raised := int(plan.get("squads", 1)) * 4 + 1
	for m in g.alive():
		m.pawn.health.apply_impact(1e6, &"")
	if g._tank_up():
		g.tank.health.apply_impact(1e9, &"")
	# A mech is doomed first, and its dooming hit spills no further (MechLayers'
	# block lasts that tick): hit again on the next until it is down.
	var mech_hits := 0
	while g._mech_up() and mech_hits < 20:
		g.mech.mech.health.apply_impact(1e9, &"")
		mech_hits += 1
		await host.get_tree().physics_frame
	t0 = Time.get_ticks_msec()
	while g.squad != null and Time.get_ticks_msec() - t0 < 8000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	_check("wiped out, the town is clear and stays so", g.squad == null and host.cleared.size() == 1 and g.soldiers.size() == raised,
			"%d raised of %d; %d up, tank %s, mech %s, %d cleared" % [g.soldiers.size(), raised, g.alive().size(),
			g.tank.state if is_instance_valid(g.tank) else "-", g._mech_up(), host.cleared.size()])
	# The player down.
	host.pawn.health.layer_configs[0].max_value = 100.0
	host.pawn.health.reset()
	var fell := 0.0
	while not host.pawn.health.is_dead() and fell < 1e8:
		host.pawn.health.apply_impact(1e6, &"")
		fell += 1e6
	var was_dead := host.pawn.health.is_dead()
	await host.get_tree().create_timer(Host.DOWN_FOR + 0.5).timeout
	var to_ship := host.pawn.feet().distance_to(host.ship.global_position)
	_check("down, and up again beside the ship", was_dead and not host.pawn.health.is_dead() and to_ship < Host.BESIDE_SHIP * 2.0, "%.1f m from it; ship landed %s (%.2f m/s, %.2f m up), on this world %s" % [to_ship, host.ship.landed,
			host.ship.vel.length(), host.ship.altitude, host.ship.ref == host.system.anchor])
	# Home.
	host.board()
	await _ship_out()
	var ok_back := host.system.jump(0)
	await host._frames(3)
	await _ship_down_on(host.planet)
	_check("home, on home's AI", ok_back and host.system.anchor == host.planet and host.ai == home_ai and host.kit.services == home_ai, "ai_of %d" % host.ai_of.size())
	host.unboard()
	_check("the player in it", home_ai.pawns.has(host.pawn) and host.garrisons.is_empty())
	print("[planet] garrison gate: put back on the ground %d time(s)" % host.ground_saves)
	print("[planet] garrison gate: frames: worst %.1f ms; over 40 ms in play: %d %s; all: %s" % [host._worst_ms, host._play_hitches.size(), host._play_hitches, host._hitches])
	print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(1 if _fail > 0 else 0)


func _run_worlds_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.walker.frozen and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	var world: PlanetBody = null
	for b in host.system.bodies:
		if b != host.planet and not b.data.towns.is_empty() and world == null:
			world = b
	_check("a generated world with towns in the home system", world != null)
	print("[planet] worlds gate: %s, r %.0f m, %+.0f C, %d towns, %d landmarks, %d pads" % [world.data.planet_name,
			world.data.radius, world.data.t_offset, world.data.towns.size(), world.data.landmarks.size(), world.data.pads.size()])
	# Off home, to its town nearest the sun, 90 m from its middle.
	var noon := world.global_basis.inverse() * (host.system.star.global_position - world.global_position).normalized()
	var town: Vector3 = world.data.towns[0]
	for d in world.data.towns:
		if (d as Vector3).dot(noon) > town.dot(noon):
			town = d
	var side := town.cross(Vector3.UP if absf(town.y) < 0.9 else Vector3.RIGHT).normalized()
	var at := town.rotated(side, 150.0 / world.data.radius)
	host.walker.flying = true
	host.walker.pitch = 0.0
	var ok_there: bool = await _system_cross(world, at)
	_check("down on %s: its anchor, its ground" % world.data.planet_name, ok_there and host.system.anchor == world and world.terrain != null)
	var over := world.altitude_of(host.walker.global_position) - world.data.height(world.dir_of(host.walker.global_position))
	_check("standing on it", host.walker.is_on_floor() and absf(over) < 0.6, "%.2f m, g %.1f" % [over, Gravity.strength()])
	var pb := host.system.buildings_here()
	_check("its buildings are made, its town's shells near", pb != null and pb.sites.size() > 0 and pb != host.buildings and pb.near_count > 0,
			"%d sites, %d near" % [pb.sites.size() if pb != null else 0, pb.near_count if pb != null else 0])
	t0 = Time.get_ticks_msec()
	while pb.bricked_count == 0 and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	_check("the nearest in bricks and solid", pb.bricked_count > 0, "%d bricked" % pb.bricked_count)
	await _shot("worlds_gate_town")
	var near := -1
	for i in pb.sites.size():
		if pb.sites[i].bricked:
			near = i
			break
	var s = pb.sites[near]
	var wall: Vector3 = world.global_transform * (s.frame * Vector3(s.fx * 0.175, 3.0, 0.2))
	host._structure_hit(wall, Vector3.ZERO, {"blast": true, "radius": 3.0, "hp": 0})
	await host.get_tree().create_timer(1.0).timeout
	_check("a blast at a wall of it is taken by that world's bricks", pb.bricks_killed > 0, "%d bricks" % pb.bricks_killed)
	await _shot("worlds_gate_hit")
	_check("its trees are set up (none where its biomes have none)", host.system.trees_of.has(world))
	# Off again: the towns still on the sphere.
	var up := Gravity.up_at(host.walker.global_position)
	host.walker.frozen = true
	t0 = Time.get_ticks_msec()
	while world.altitude_of(host.walker.global_position) < 100000.0 and Time.get_ticks_msec() - t0 < 30000:
		host.walker.global_position += up * maxf(world.altitude_of(host.walker.global_position) * 0.05, 5.0)
		await host.get_tree().physics_frame
	await _look_back(world, "worlds_gate_from_space")
	_check("from 100 km it sleeps", host.system.anchor != world)
	if DisplayServer.get_name() != "headless":
		_check("and its towns are still on it", pb.far_count > 5, "%d drawn" % pb.far_count)
	print("[planet] worlds gate: %d handoffs; frames: worst %.1f ms; over 40 ms in play: %d %s" % [
			host.system.handoffs, host._worst_ms, host._play_hitches.size(), host._play_hitches])
	print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(1 if _fail > 0 else 0)


func _run_dock_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.walker.frozen and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	host.board()
	# Up a little, then at the nearest tower of the town.
	host.ship.thrust = Vector3(0.0, 1.0, 0.0)
	await host.get_tree().create_timer(1.0).timeout
	var best := -1
	var best_d := INF
	for i in host.buildings.sites.size():
		var s = host.buildings.sites[i]
		var d: float = (s.frame.origin + host.planet.global_position).distance_to(host.ship.global_position)
		if not s.landmark and s.courses > 30 and d < best_d:
			best_d = d
			best = i
	var site = host.buildings.sites[best]
	var killed0: int = host.buildings.bricks_killed
	var hurt0: int = host.ship.bricks_killed
	var gone0 := host.ship.gone().size()
	t0 = Time.get_ticks_msec()
	while host.ship.rams == 0 and Time.get_ticks_msec() - t0 < 30000:
		var c: Vector3 = site.frame * Vector3(site.fx * 0.175, 6.0, site.fz * 0.175)
		var to := c - host.ship.rel.origin
		var up := host.ship.rel.origin.normalized()
		host.ship.aim(to, up)
		host.ship.thrust = Vector3(0.0, 0.0, 1.0)
		await host._frames(1)
	host.ship.thrust = Vector3.ZERO
	await host.get_tree().create_timer(1.0).timeout
	var c2: Vector3 = site.frame * Vector3(site.fx * 0.175, 6.0, site.fz * 0.175)
	_check("the ship rams a tower: stopped by it, not through it", host.ship.rams > 0
			and (c2 - host.ship.rel.origin).length() > site.fx * 0.175, "%d rams, %.1f m from its centre" % [host.ship.rams, (c2 - host.ship.rel.origin).length()])
	_check("and the tower is blasted where it hit", host.buildings.bricks_killed > killed0, "%d bricks" % (host.buildings.bricks_killed - killed0))
	_check("and the ship is hurt where it hit, kept for when its bricks are laid", host.ship.bricks_killed > hurt0
			and host.ship.gone().size() > gone0, "%d bricks" % (host.ship.bricks_killed - hurt0))
	t0 = Time.get_ticks_msec()
	while host.ship.wreck == null and Time.get_ticks_msec() - t0 < 10000:
		await host._frames(1)
	_check("and from afar it looks it: its bricks laid once for its far look", host.ship.wreck != null and not host.ship.shell.visible,
			"%.1f s" % ((Time.get_ticks_msec() - t0) / 1000.0))
	await _shot("dock_gate_ram")
	# Up to the home planet's station.
	var st: SpaceStation = null
	var k_st := -1
	for k in host.system.stations.size():
		if host.system.stations[k].is_station() and host.system.stations[k].data.parent == host.system.index_of(host.planet):
			st = host.system.stations[k]
			k_st = k
	var pi := host.system.index_of(host.planet)
	t0 = Time.get_ticks_msec()
	var matched := false
	var worst_rel := 0.0
	while host.system.station != st and Time.get_ticks_msec() - t0 < 120000:
		var at := host.system.sys.xform(pi, host.system.t).affine_inverse() * host.system.sys.orbital_xform(k_st, host.system.t).origin
		# Round the planet at the station's height, not through it.
		var a := host.ship.rel.origin.normalized()
		var b := at.normalized()
		var ang := a.angle_to(b)
		var goal := at if ang < 0.3 else a.slerp(b, 0.3 / ang) * at.length()
		var to := goal - host.ship.rel.origin
		if host.ship.altitude < 400.0:
			host.ship.thrust = Vector3(0.0, 1.0, 0.0)
		else:
			host.ship.aim(to, a)
			host.ship.thrust = Vector3(0.0, 0.0, 1.0)
		await host._frames(1)
		var dock: Array = host.system.ship_match(host.ship)
		if float(dock[1]) >= 0.0:
			matched = true
			worst_rel = maxf(worst_rel, (host.ship.vel - dock[0]).length())
	host.ship.boost = false
	_check("up to the station, on its frame, its speed matched by the ship", host.system.station == st and matched,
			"station at %.0f m/s against the ground frame" % (host.system.ship_match(host.ship)[0] as Vector3).length())
	# On the station's frame the ship is still placed off its planet: it must not
	# shake against the station (through the star's frame it did, by 0.125 m steps).
	host.ship.thrust = Vector3.ZERO
	var near := []
	for n in 90:
		await host._frames(1)
		near.append(st.global_transform.affine_inverse() * host.ship.global_position)
	var shake := 0.0
	for n in range(2, near.size()):
		shake = maxf(shake, ((near[n] as Vector3) - 2.0 * (near[n - 1] as Vector3) + (near[n - 2] as Vector3)).length())
	_check("and steady against it", shake < 0.05, "worst step off by %.3f m" % shake)
	var alive := func() -> int: return st.bricks.get_alive_block_count(st.chunk)
	t0 = Time.get_ticks_msec()
	while not st.bricked and Time.get_ticks_msec() - t0 < 20000:
		await host._frames(1)
	# Into its hull: stopped by it.
	var rams0 := host.ship.rams
	t0 = Time.get_ticks_msec()
	while host.ship.rams == rams0 and Time.get_ticks_msec() - t0 < 40000:
		var to := st.global_position + st.global_basis.y * st.height * 0.5 - host.ship.global_position
		host.ship.aim(host.system.sys.xform(pi, host.system.t).basis.inverse() * host.system.space_to_world().basis.inverse() * to, host.ship.rel.origin.normalized())
		host.ship.thrust = Vector3(0.0, 0.0, 1.0)
		await host._frames(1)
	host.ship.thrust = Vector3.ZERO
	await host.get_tree().create_timer(2.0).timeout
	var gap := st.to_local(host.ship.global_position).length()
	_check("its hull stops the ship, and it holds there beside it", host.ship.rams > rams0 and gap > 5.0 and gap < 40.0,
			"%.1f m from its centre" % gap)
	await _shot("dock_gate_docked")
	# Shots at its wall.
	var n0: int = alive.call()
	var wall := st.global_transform * (st.frame * Vector3(st.data.fx * 0.175, st.height * 0.5, 0.2))
	host._structure_hit(wall, Vector3.ZERO, {"blast": true, "radius": 3.0, "hp": 0})
	await host.get_tree().create_timer(1.5).timeout
	var n1: int = alive.call()
	_check("a blast at the station's wall takes bricks out, what it left loose gone too", n1 < n0 and st.bricks_killed > 0,
			"%d -> %d, %d killed" % [n0, n1, st.bricks_killed])
	await _shot("dock_gate_hole")
	# Away and back: as it was left.
	host.ship.aim(host.ship.rel.origin.normalized(), host.ship.rel.basis.z)
	host.ship.thrust = Vector3(0.0, 0.0, 1.0)
	t0 = Time.get_ticks_msec()
	while host.system.station == st and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	host.ship.thrust = Vector3.ZERO
	_check("left: its bricks are freed", host.system.station == null and st.chunk < 0)
	t0 = Time.get_ticks_msec()
	while host.system.station != st and Time.get_ticks_msec() - t0 < 30000:
		var at := host.system.sys.xform(pi, host.system.t).affine_inverse() * host.system.sys.orbital_xform(k_st, host.system.t).origin
		host.ship.aim(at - host.ship.rel.origin, host.ship.rel.origin.normalized())
		host.ship.thrust = Vector3(0.0, 0.0, 1.0)
		await host._frames(1)
	host.ship.thrust = Vector3.ZERO
	t0 = Time.get_ticks_msec()
	while not st.bricked and Time.get_ticks_msec() - t0 < 20000:
		await host._frames(1)
	var n2: int = alive.call() if st.chunk >= 0 else -1
	_check("back: laid again as it was left", n2 == n1, "%d bricks" % n2)
	print("[planet] dock gate: %d handoffs; frames: worst %.1f ms; over 40 ms in play: %d %s" % [
			host.system.handoffs, host._worst_ms, host._play_hitches.size(), host._play_hitches])
	print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(1 if _fail > 0 else 0)


func _run_ship_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.walker.frozen and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	_check("a ship parked by the spawn, on the home planet", host.ship != null and host.ship.landed and host.ship.ref == host.planet)
	t0 = Time.get_ticks_msec()
	while not host.ship.bricked and Time.get_ticks_msec() - t0 < 20000:
		await host._frames(1)
	_check("parked near the player: its bricks laid and solid", host.ship.bricked, "template %.1f ms, laid %.1f ms" % [host.ship.template_ms, host.ship.lay_ms])
	await _shot("ship_gate_parked")
	host.board()
	host.ship.thrust = Vector3(0.0, 1.0, 0.0)
	await host.get_tree().create_timer(4.0).timeout
	_check("it lifts off", host.ship.altitude > 20.0 and not host.ship.landed, "%.0f m up" % host.ship.altitude)
	await _shot("ship_gate_liftoff")
	# Up and out, cruising, the home planet watched from behind.
	host.ship.boost = true
	var marks := [2000.0, 20000.0]
	t0 = Time.get_ticks_msec()
	while host.system.frame_node() != host.ship and Time.get_ticks_msec() - t0 < 90000:
		await host._frames(1)
		if not marks.is_empty() and host.ship.altitude > marks[0]:
			await _look_back(host.planet, "ship_gate_back_%dkm" % int(marks[0] / 1000.0))
			marks.pop_front()
	host.ship.thrust = Vector3.ZERO
	host.ship.boost = false
	_check("out of the home planet's shell: the ship is the frame", host.system.frame_node() == host.ship and host.ship.ref == null,
			"%.0f km up" % (host.planet.altitude_of(host.ship.global_position) / 1000.0))
	await host.get_tree().create_timer(2.0).timeout
	# A walk on its deck in open space.
	host.unboard()
	await host.get_tree().create_timer(3.0).timeout
	var up := Gravity.up_at(host.walker.global_position)
	_check("out of the seat in open space: standing on its floor, down through its deck",
			host.walker.is_on_floor() and up.dot(host.ship.global_basis.y) > 0.999, "%.2f deg" % rad_to_deg(acos(clampf(up.dot(host.ship.global_basis.y), -1.0, 1.0))))
	await _shot("ship_gate_deck")
	# Across the deck (the seat is by the door, the staircase aft of it).
	host.walker.wish = Vector2(1, 0)
	await host.get_tree().create_timer(1.5).timeout
	host.walker.wish = Vector2.ZERO
	await host.get_tree().create_timer(1.0).timeout
	var moved := (host.ship.global_transform.affine_inverse() * host.walker.global_position - host.ship.seat()).length()
	_check("and walks about on it", host.walker.is_on_floor() and moved > 1.5, "%.1f m from the seat" % moved)
	host.walker.global_position = host.ship.global_transform * host.ship.seat()
	host.board()
	# Across to the nearest other planet, home watched shrinking.
	var target: PlanetBody = null
	for b in host.system.bodies:
		if b != host.planet and (target == null or (b.global_position - host.ship.global_position).length()
				< (target.global_position - host.ship.global_position).length()):
			target = b
	var ti := host.system.index_of(target)
	var far_marks := [100000.0, 300000.0]
	var far_seen := []
	host.ship.boost = true
	t0 = Time.get_ticks_msec()
	while host.ship.ref != target and Time.get_ticks_msec() - t0 < 120000:
		if host.ship.ref == null:
			host.ship.aim(host.system.sys.pos(ti, host.system.t) - host.ship.rel.origin, host.ship.rel.basis.y)
		host.ship.thrust = Vector3(0.0, 0.0, 1.0)
		await host._frames(1)
		var dh := (host.ship.global_position - host.planet.global_position).length()
		if not far_marks.is_empty() and dh > far_marks[0]:
			host.ship.thrust = Vector3.ZERO
			await _look_back(host.planet, "ship_gate_home_%dkm" % int(far_marks[0] / 1000.0))
			far_seen.append(host.buildings.far_count)
			print("[planet] ship gate: home %.0f km off, %d of its buildings drawn" % [dh / 1000.0, host.buildings.far_count])
			far_marks.pop_front()
	await host._frames(2)
	var dh_end := (host.ship.global_position - host.planet.global_position).length()
	await _look_back(host.planet, "ship_gate_home_from_there")
	far_seen.append(host.buildings.far_count)
	# By size on screen: a headless viewport has none to speak of.
	if DisplayServer.get_name() != "headless":
		_check("from space the towns are on the sphere, then gone when really far",
			far_seen.size() == 3 and far_seen[0] > 10 and far_seen[1] > 10 and far_seen[2] == 0,
			"%s drawn at 100 km, 300 km, %.0f km" % [str(far_seen), dh_end / 1000.0])
	_check("into %s's shell: its frame, the planet the anchor" % target.data.planet_name,
			host.ship.ref == target and host.system.anchor == target and target.terrain != null)
	# Down: nose to the centre, then level and settle.
	t0 = Time.get_ticks_msec()
	while not host.ship.landed and Time.get_ticks_msec() - t0 < 120000:
		var r := host.ship.rel.origin
		var down := -r.normalized()
		if host.ship.altitude > 3000.0:
			host.ship.aim(down, host.ship.rel.basis.y)
			host.ship.thrust = Vector3(0.0, 0.0, 1.0)
		else:
			# Along the ground from however it points: its tail, or, nose down, its back.
			var along := host.ship.rel.basis.z - down * host.ship.rel.basis.z.dot(down)
			if along.length_squared() < 0.01:
				along = host.ship.rel.basis.y - down * host.ship.rel.basis.y.dot(down)
			host.ship.aim(-along.normalized(), -down)
			host.ship.thrust = Vector3(0.0, -1.0, 0.0)
		host.ship.boost = host.ship.altitude > 20000.0
		await host._frames(1)
	host.ship.thrust = Vector3.ZERO
	host.ship.boost = false
	_check("it sets down on %s" % target.data.planet_name, host.ship.landed and host.ship.ref == target, "%.1f m over its ground" % host.ship.altitude)
	await host.get_tree().create_timer(2.0).timeout
	await _shot("ship_gate_landed")
	host.unboard()
	t0 = Time.get_ticks_msec()
	while not host.ship.bricked and Time.get_ticks_msec() - t0 < 20000:
		await host._frames(1)
	await host.get_tree().create_timer(2.0).timeout
	_check("out of the seat on the other planet: standing in the landed ship, its bricks solid",
			host.walker.is_on_floor() and host.ship.bricked and host.system.anchor == target)
	await _shot("ship_gate_out")
	print("[planet] ship gate: %d handoffs; frames: worst %.1f ms; over 40 ms in play: %d %s" % [
			host.system.handoffs, host._worst_ms, host._play_hitches.size(), host._play_hitches])
	print("[planet] gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(1 if _fail > 0 else 0)


## A shot from the camera's place looking back at `b`.
func _look_back(b: PlanetBody, name: String) -> void:
	var c := Camera3D.new()
	c.far = PlanetSystem.SEE_FAR
	c.fov = 60.0
	host.add_child(c)
	var from := host._eye()
	c.look_at_from_position(from, b.look.global_position, Gravity.up_at(from) if absf(Gravity.up_at(from).dot((b.look.global_position - from).normalized())) < 0.99 else Vector3.FORWARD)
	c.current = true
	await host._frames(4)
	await _shot(name)
	c.queue_free()
	host.view_camera().current = true


func _run_drive_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	var town: Vector3 = host.town_dirs[0]
	var p_feet := _surface(host._round_dir(town, host.spawn_dir, 88.0))
	var start := _surface(host._round_dir(town, host.spawn_dir, 100.0))
	var goal := _surface(host._round_dir(town, host.spawn_dir, 300.0))
	host.pawn.place(p_feet + Gravity.up_at(p_feet) * 0.3)
	host.pawn.health.layer_configs[0].max_value = 1e7
	host.pawn.health.reset()
	var marker := Node3D.new()
	host.add_child(marker)
	marker.global_position = start
	PlanetBody.track(marker)
	t0 = Time.get_ticks_msec()
	while (host._ground_hit(p_feet) == Vector3.INF or host._ground_hit(start) == Vector3.INF) \
			and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	await host.get_tree().create_timer(1.0).timeout
	host.setup_ai(town)
	var net := host.ai.nav_net as PlanetNavNet
	host.pawn.set_meta(&"player", 0)
	host.ai.add_pawn(host.pawn)
	var vn = host.ai.vehicle_nav(&"tank")
	_check("on a planet the tank's map is the nav net's", vn is PlanetNavMap)
	var at: Vector3 = vn.snap(start)
	var lib := GunPlaceholderParts.build_library()
	var guns := MachineLoadout.tank_guns(lib, 5, 6)
	var face := Gravity.flat(goal - at, Gravity.up_at(at))
	var tk := Tank.make(host.ai, host, at + Gravity.up_at(at) * 0.3, 0.0, 0, guns[0], guns[1], Callable(), host.ai.rng)
	PlanetBody.track(tk)
	host.ai.add_pawn(tk.make_target())
	var br := TankBrain.attach(host.ai, tk)
	MachineLoadout.crew_tank(tk, func(seat: int) -> Pawn:
		var so := Soldier.spawn(host.ai, host, at + Gravity.up_at(at) * 0.3 + face.normalized().cross(Gravity.up_at(at)) * 5.0,
				0, MachineLoadout.roll(lib, 60 + seat, &"rifle"))
		PlanetBody.track(so.pawn.body)
		return so.pawn)
	await host.get_tree().create_timer(2.0).timeout
	br.send(goal)
	var keys := {}
	var sunk := 0.0
	var roads := {}
	var t1 := Time.get_ticks_msec()
	var left := INF
	while Time.get_ticks_msec() - t1 < 150000:
		await host.get_tree().physics_frame
		var f := tk.feet()
		keys[net.key_at(f)] = true
		sunk = minf(sunk, _over_ground(f))
		roads[br.road] = true
		left = Gravity.flat(goal - f, Gravity.up_at(goal)).length()
		if left < 8.0 and br.state in ["hold", "idle"]:
			break
	var secs := (Time.get_ticks_msec() - t1) / 1000.0
	print("[planet] drive: %.1f m short after %.0f s, state %s, roads %s, %d cell(s), %d region(s) now" % [
			left, secs, br.state, roads.keys(), keys.size(), net.regions.size()])
	_check("the tank gets there (< 8 m)", left < 8.0, "%.1f m short, %s" % [left, br.state])
	_check("on the tank's own map (its road the vehicle map)", roads.has("vehicle") and not roads.has("foot"),
			str(roads.keys()))
	_check("across the regions (>= 3 cells driven)", keys.size() >= 3, "%d" % keys.size())
	_check("never under the ground (> -1 m)", sunk > -1.0, "%.2f m" % sunk)
	print("[planet] frames: worst %.1f ms; over 40 ms: %s" % [host._worst_ms, host._hitches])
	print("[planet] AI tick: worst %.1f ms" % (host.ai_worst_us / 1000.0))
	print("[planet] drive gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(0 if _fail == 0 else 1)


func _run_trees_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	await host.get_tree().create_timer(3.0).timeout
	var xf := host.planet.global_transform
	var near: Array = host.trees.nearest(xf.affine_inverse() * host.pawn.feet(), 1)
	_check("trees round the spawn", not near.is_empty())
	if near.is_empty():
		host.get_tree().quit(1)
		return
	# Stand by the tree, so its cell is solid and its ground streamed.
	var w1: Vector3 = xf * (near[0].at as Vector3)
	var up1 := Gravity.up_at(w1)
	var d := Gravity.flat(w1 - host.pawn.feet(), up1)
	d = d.normalized() if d.length() > 0.5 else Gravity.tangent_basis(w1).x
	var stand := host._ground_hit(w1 - d * 18.0 + Gravity.tangent_basis(w1).z * 6.0 + up1 * 20.0)
	host.pawn.place((stand if stand != Vector3.INF else w1 - d * 18.0) + up1 * 0.3)
	t0 = Time.get_ticks_msec()
	while host._ground_hit(w1 - d * 10.0 + up1 * 20.0) == Vector3.INF and Time.get_ticks_msec() - t0 < 20000:
		await host._frames(1)
	await host.get_tree().create_timer(1.5).timeout
	var hit := host.get_world_3d().direct_space_state.intersect_ray(
			PhysicsRayQueryParameters3D.create(w1 - d * 3.0 + up1 * 1.0, w1 + d * 3.0 + up1 * 1.0, Layers.HITSCAN_MASK))
	_check("a round meets the trunk (FIXTURE, as before)", not hit.is_empty() and (hit.collider as Object).has_meta(&"on_vehicle"))
	# The tank: 10 m back from the tree, facing it, driven straight at it.
	var at := host._ground_hit(w1 - d * 10.0 + up1 * 20.0)
	var tk := Tank.make(null, host, at + up1 * 0.3, 0.0, 0, null, null, Callable(), RandomNumberGenerator.new())
	PlanetBody.track(tk)
	await host.get_tree().create_timer(1.5).timeout
	var l := tk._local(d)
	tk.yaw = atan2(-l.x, -l.z)
	_check("the player takes the wheel", tk.take_player(0, Tank.Seat.DRIVER) and tk.driven())
	tk.throttle = 1.0
	var key: Vector3i = near[0].key
	var idx: int = near[0].index
	var t1 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t1 < 8000:
		await host.get_tree().physics_frame
		if host.trees.is_knocked(key, idx) and (tk.feet() - w1).dot(d) > 4.0:
			break
	tk.throttle = 0.0
	var past := (tk.feet() - w1).dot(d)
	_check("the tank knocks the tree down", host.trees.is_knocked(key, idx))
	_check("and drives on past where it stood (> 4 m)", past > 4.0, "%.1f m" % past)
	await host.get_tree().create_timer(PlanetTrees.FALL_S + 0.5).timeout
	var lying: Variant = host.trees.fallen_xf(key, idx)
	var lean := 90.0 if lying == null else rad_to_deg((lying as Transform3D).basis.y.normalized().angle_to(
			xf.affine_inverse().basis * up1))
	var toward := -1.0 if lying == null else (xf.basis * (lying as Transform3D).basis.y).normalized().dot(d)
	_check("it lies on the ground, away from the tank (85-95 deg over, top along its way)",
			lying != null and lean > 85.0 and lean < 95.0 and toward > 0.9, "%.1f deg, %.2f along" % [lean, toward])
	await _shot("planet_tree_knocked")
	# A truck's body: a trunk in its way stops it.
	var others: Array = host.trees.nearest(xf.affine_inverse() * host.pawn.feet(), 6, [[key, idx]])
	var stopped := false
	var tried := 0
	for o in others:
		var w2: Vector3 = xf * (o.at as Vector3)
		var up2 := Gravity.up_at(w2)
		var d2 := Gravity.flat(w2 - host.pawn.feet(), up2).normalized()
		var g2 := host._ground_hit(w2 - d2 * 6.0 + up2 * 20.0)
		if g2 == Vector3.INF:
			continue
		tried += 1
		var body := CharacterBody3D.new()
		body.collision_layer = 0
		body.collision_mask = TransportTruck.BODY_MASK
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(2.3, 1.2, 5.0)
		cs.shape = box
		body.add_child(cs)
		host.add_child(body)
		var basis := Gravity.tangent_basis(w2)
		var start := Transform3D(basis.looking_at(d2, up2), g2 + up2 * 1.4)
		body.global_transform = start
		await host.get_tree().physics_frame
		var col := KinematicCollision3D.new()
		var met := body.test_move(start, d2 * 12.0, col)
		var by_tree := met and col.get_collider() != null and (col.get_collider() as Object).has_meta(&"on_vehicle")
		body.queue_free()
		if by_tree:
			stopped = true
			break
	_check("a truck's body is stopped by a trunk (Layers.TREE)", stopped, "%d tried" % tried)
	print("[planet] trees: %d knocked; frames worst %.1f ms" % [host.trees.knocked_count, host._worst_ms])
	print("[planet] trees gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(0 if _fail == 0 else 1)


func _run_bricks_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	var town: Vector3 = host.town_dirs[0]
	var p_feet := _surface(host._round_dir(town, host.spawn_dir, 88.0))
	host.pawn.place(p_feet + Gravity.up_at(p_feet) * 0.3)
	t0 = Time.get_ticks_msec()
	while host._ground_hit(p_feet) == Vector3.INF and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	host.setup_ai(town)
	var net := host.ai.nav_net as PlanetNavNet
	# Which buildings should be bricks: every one but a landmark within BRICK_M.
	var want: Array[int] = []
	for i in host.buildings.sites.size():
		var st: PlanetBuildings.Site = host.buildings.sites[i]
		if not st.landmark and host.cam.global_position.distance_to(host.planet.global_position + st.frame.origin) < PlanetBuildings.BRICK_M - 10.0:
			want.append(i)
	t0 = Time.get_ticks_msec()
	var all_in := false
	# Frame times over the brick-in, and 3 s after: what walking into town costs.
	# With -- --no-bricks the same 8 s with shells only, for the A/B.
	var frame_ms: Array[float] = []
	var last_us := Time.get_ticks_usec()
	var settle_until := -1
	# The renderer's own clock (a test window's frames are paced): GPU ms a frame,
	# over the settled window (all in, or the shells' last 3 s).
	var vp_rid := host.get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp_rid, true)
	var gpu_ms: Array[float] = []
	var cpu_ms: Array[float] = []
	while Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
		var now_us := Time.get_ticks_usec()
		frame_ms.append((now_us - last_us) / 1000.0)
		last_us = now_us
		if settle_until > 0 or (not host.buildings.bricks_on and Time.get_ticks_msec() - t0 > 5000):
			gpu_ms.append(RenderingServer.viewport_get_measured_render_time_gpu(vp_rid))
			cpu_ms.append(RenderingServer.viewport_get_measured_render_time_cpu(vp_rid))
		if not host.buildings.bricks_on:
			if Time.get_ticks_msec() - t0 > 8000:
				break
			continue
		if settle_until > 0:
			if Time.get_ticks_msec() > settle_until:
				break
			continue
		# Held where it stands: a long frame (an unwatched window's stall) can
		# drop a body through the voxel ground, and the bricks follow the camera.
		if _over_ground(host.pawn.feet()) < -0.5:
			host.pawn.place(p_feet + Gravity.up_at(p_feet) * 0.3)
		all_in = true
		for i in want:
			if not host.buildings.sites[i].bricked:
				all_in = false
				break
		if all_in and settle_until < 0:
			settle_until = Time.get_ticks_msec() + 3000
	var sorted := frame_ms.duplicate()
	sorted.sort()
	var over25 := 0
	var over40 := 0
	var sum := 0.0
	for f in frame_ms:
		sum += f
		if f > 25.0:
			over25 += 1
		if f > 40.0:
			over40 += 1
	print("[planet] frames over the brick-in%s: %d, mean %.1f ms, 95th %.1f, 99th %.1f, worst %.1f; over 25 ms %d, over 40 ms %d" % [
			"" if host.buildings.bricks_on else " (no bricks)", frame_ms.size(), sum / maxf(frame_ms.size(), 1),
			sorted[int(sorted.size() * 0.95)], sorted[int(sorted.size() * 0.99)], sorted[sorted.size() - 1], over25, over40])
	var g_sum := 0.0
	var c_sum := 0.0
	for g in gpu_ms:
		g_sum += g
	for c in cpu_ms:
		c_sum += c
	print("[planet] settled, the renderer: GPU %.1f ms, render CPU %.1f ms a frame (%d frames)" % [
			g_sum / maxf(gpu_ms.size(), 1), c_sum / maxf(cpu_ms.size(), 1), gpu_ms.size()])
	if not host.buildings.bricks_on:
		host.get_tree().quit(0)
		return
	var secs := (Time.get_ticks_msec() - t0) / 1000.0
	print("[planet] bricks: %d of %d buildings near in %.1f s; the worst brick step %.1f ms (%s)" % [
			host.buildings.bricked_count, want.size(), secs, host.buildings.brick_worst_us / 1000.0, host.buildings.brick_worst_what])
	_check("the buildings near the player are bricks", not want.is_empty() and all_in,
			"%d of %d in %.1f s" % [host.buildings.bricked_count, want.size(), secs])
	_check("brick work stays small a frame (< 12 ms)", host.buildings.brick_worst_us < 12000,
			"%.1f ms" % (host.buildings.brick_worst_us / 1000.0))
	if want.is_empty():
		host.get_tree().quit(1)
		return
	# The nearest of them.
	var bi: int = want[0]
	for i in want:
		if host.pawn.feet().distance_to(host.planet.global_position + host.buildings.sites[i].frame.origin) \
				< host.pawn.feet().distance_to(host.planet.global_position + host.buildings.sites[bi].frame.origin):
			bi = i
	var site: PlanetBuildings.Site = host.buildings.sites[bi]
	var bxf := host.planet.global_transform * site.frame
	var stud := BrickWorld.get_stud_metres()
	var w := site.fx * stud
	var dd := site.fz * stud
	_check("its shell is gone (only its shadow drawn, not solid)", site.shell == null
			or (site.shell.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY and site.body.collision_layer == 0))
	# A ray at the building: bricks, not the shell. Through the front door, so
	# it meets the staircase in the middle (or the back wall).
	var space := host.get_world_3d().direct_space_state
	var mid := bxf * Vector3(w * 0.5, 1.2, -3.0)
	var into := bxf * Vector3(w * 0.5, 1.2, dd * 0.9)
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(mid, into, Layers.STRUCTURE))
	_check("a ray at a wall meets its bricks", not hit.is_empty() and site.collision != null
			and site.collision.owns(hit.rid), str(hit.get("rid", "nothing")))
	# The AI: its world has the bricks, and the nav net walks in.
	# Just inside the brick the ray met.
	var wall_pt: Vector3 = (hit.position as Vector3) + (into - mid).normalized() * 0.1 if not hit.is_empty() else mid
	var aw := net.world_at(wall_pt)
	_check("the AI's world has its bricks (where the ray met a wall is solid)", aw != null and aw.solid_at(wall_pt))
	# The room the front door opens into.
	var inside_pt := net.snap(bxf * Vector3(w * 0.5, 0.3, 2.5))
	# Its front door (PlanetBuildings._cut_door): a ray through it at a metre
	# meets nothing; the nav net walks in through it to a ground-floor room.
	var door_out := bxf * Vector3(w * 0.5, 1.0, -1.5)
	var door_in := bxf * Vector3(w * 0.5, 1.0, 2.5)
	_check("a front door: a ray goes through it", space.intersect_ray(
			PhysicsRayQueryParameters3D.create(door_out, door_in, Layers.STRUCTURE)).is_empty())
	var path := net.find_path(host.pawn.feet(), inside_pt, 200000)
	var li := bxf.affine_inverse() * (path[path.size() - 1] if path.size() > 0 else Vector3.INF)
	var by_door := false
	for p in path:
		var lp := bxf.affine_inverse() * p
		if lp.z > -0.5 and lp.z < 1.0 and absf(lp.x - w * 0.5) < 1.5:
			by_door = true
	_check("the nav net walks in, to the room behind the door", path.size() > 2 and li.x > stud and li.x < w - stud
			and li.z > 2.0 * stud and li.z < dd - stud and absf(li.y) < 1.0, "%d points, ends at %s" % [path.size(), li])
	_check("through the door", by_door)
	# Up the stairs: a spot on the first floor beside the stairwell, and the nav
	# net's way to it from outside.
	var plate := BrickWorld.get_plate_metres()
	var floor1 := float(TowerRecipe.SLAB_PLATES + TowerRecipe.STOREY_PLATES) * plate
	var sx := TowerRecipe.stair_line(site.fx)
	var sz := TowerRecipe.stair_line(site.fz)
	var up_pt := Vector3.INF
	var shaft := StaircaseRecipe.DIAMETER
	for off in [Vector2i(-2, shaft / 2), Vector2i(shaft + 1, shaft / 2), Vector2i(shaft / 2, -2), Vector2i(shaft / 2, shaft + 1)]:
		var q := net.snap(bxf * Vector3((sx + off.x + 0.5) * stud, floor1 + 0.3, (sz + off.y + 0.5) * stud))
		var lq := bxf.affine_inverse() * q
		if net.can_stand(q) and absf(lq.y - floor1) < 0.5:
			up_pt = q
			break
	var up_path := net.find_path(host.pawn.feet(), up_pt, 200000) if up_pt != Vector3.INF else PackedVector3Array()
	var lu := bxf.affine_inverse() * (up_path[up_path.size() - 1] if up_path.size() > 0 else Vector3.INF)
	var climbed := 0.0
	for p in up_path:
		climbed = maxf(climbed, (bxf.affine_inverse() * p).y)
	_check("a staircase: the nav net walks up to the first floor", up_pt != Vector3.INF and up_path.size() > 2
			and absf(lu.y - floor1) < 0.5, "%d points, up to %.2f m (the floor %.2f m)" % [up_path.size(), climbed, floor1])
	# Its rooms furnished (11.11, furniture): plain bricks on its floors, solid.
	var bw := host.buildings.bricks
	var cs := BrickWorld.get_cell_size()
	var furn := host.buildings.furniture_of(bi)
	var plain := 0
	var on_slab := 0
	var storeys := {}
	var top_brick := -1
	var top_h := 0.0
	for bid in furn:
		if bw.is_block_absent(site.chunk, bid):
			continue
		if not bw.is_block_decorative(site.chunk, bid):
			plain += 1
		var box := bw.get_blocks_box(site.chunk, PackedInt32Array([bid]))
		var cy := roundi(box.position.y / cs.y)
		storeys[cy / TowerRecipe.STOREY_PLATES] = true
		if cy % TowerRecipe.STOREY_PLATES == TowerRecipe.SLAB_PLATES:
			on_slab += 1
		# The tallest with nothing on it, its top open, for the ray.
		var over := Vector3i(floori((box.position.x + cs.x * 0.5) / cs.x), roundi(box.end.y / cs.y),
				floori((box.position.z + cs.z * 0.5) / cs.z))
		if box.size.y > top_h and bw.block_at(site.chunk, over) < 0:
			top_brick = bid
			top_h = box.size.y
	var ray_ok := false
	var ray_at := ""
	if top_brick >= 0:
		var tb := bw.get_blocks_box(site.chunk, PackedInt32Array([top_brick]))
		var c := Vector3(tb.position.x + cs.x * 0.5, tb.end.y, tb.position.z + cs.z * 0.5)
		var down := space.intersect_ray(PhysicsRayQueryParameters3D.create(bxf * (c + Vector3.UP * 0.6),
				bxf * (c - Vector3.UP * 1.5), Layers.STRUCTURE))
		# Its storey's floor: the top of the slab under it.
		var floor_y := float(roundi(tb.position.y / cs.y) / TowerRecipe.STOREY_PLATES * TowerRecipe.STOREY_PLATES
				+ TowerRecipe.SLAB_PLATES) * cs.y
		if not down.is_empty():
			var ly := (bxf.affine_inverse() * (down.position as Vector3)).y
			ray_at = "stopped %.2f m above the floor, the brick's top %.2f m" % [ly - floor_y, tb.end.y - floor_y]
			ray_ok = absf(ly - tb.end.y) < 0.12 and ly - floor_y > 0.2 and site.collision.owns(down.rid)
	print("[planet] furniture: %d brick(s) in the shape's rooms, %d plain, %d on a floor slab, on %d storey(s); the shapes built at load in %.0f ms" % [
			furn.size(), plain, on_slab, storeys.size(), host.buildings.templates_ms])
	_check("its rooms are furnished, plain bricks, on its floors", furn.size() > 0 and plain == furn.size()
			and on_slab > 0 and storeys.size() >= mini(2, site.courses / TowerRecipe.COURSES_PER_FLOOR),
			"%d bricks, %d storeys" % [furn.size(), storeys.size()])
	_check("and solid: a ray down onto one stops on its top", ray_ok, ray_at if top_brick >= 0 else "none with its top open")
	await _shot("planet_bricks_town")
	# And from the front door, looking in (windowed: a picture of the rooms).
	if DisplayServer.get_name() != "headless":
		var in_door := bxf * Vector3(w * 0.5, 0.3, 0.8)
		host.pawn.place(in_door + Gravity.up_at(in_door) * 0.1)
		host._face(Gravity.flat((bxf.basis * Vector3(0.3, 0.0, 1.0)).normalized(), Gravity.up_at(in_door)).normalized())
		await host.get_tree().create_timer(1.0).timeout
		await _shot("planet_bricks_room")
	print("[planet] frames: worst %.1f ms; over 40 ms: %s" % [host._worst_ms, host._hitches])
	print("[planet] bricks gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(0 if _fail == 0 else 1)


func _run_damage_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	var town: Vector3 = host.town_dirs[0]
	var p_feet := _surface(host._round_dir(town, host.spawn_dir, 88.0))
	host.pawn.place(p_feet + Gravity.up_at(p_feet) * 0.3)
	t0 = Time.get_ticks_msec()
	while host._ground_hit(p_feet) == Vector3.INF and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	host.setup_ai(town)
	var net := host.ai.nav_net as PlanetNavNet
	# The nearest building, once it is bricks.
	var bi := -1
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
		if _over_ground(host.pawn.feet()) < -0.5:
			host.pawn.place(p_feet + Gravity.up_at(p_feet) * 0.3)
		var best := INF
		bi = -1
		for i in host.buildings.sites.size():
			var st: PlanetBuildings.Site = host.buildings.sites[i]
			var d := host.pawn.feet().distance_to(host.planet.global_position + st.frame.origin)
			if not st.landmark and d < best:
				best = d
				bi = i
		if bi >= 0 and host.buildings.sites[bi].bricked and host.buildings.sites[bi].band_jobs.is_empty():
			break
	var site: PlanetBuildings.Site = host.buildings.sites[bi]
	_check("the nearest building is bricks", site.bricked)
	_check("the player's gun and the AI's break the planet's bricks", host.gun.on_structure_hit.is_valid()
			and host.ai.on_structure_hit.is_valid() and host.ai.on_breach.is_valid())
	var bxf := host.planet.global_transform * site.frame
	var stud := BrickWorld.get_stud_metres()
	var w := site.fx * stud
	var dd := site.fz * stud
	var space := host.get_world_3d().direct_space_state
	# Rounds: a rifle's, at the -Z wall a stud right of the door's edge, 1.2 m up.
	# The first spot along the wall where a ray meets a brick in the wall's own
	# plane (not a window: through one it meets the room's far side).
	var from := Vector3.ZERO
	var to := Vector3.ZERO
	var hit := {}
	var tried := []
	for fx in [0.25, 0.2, 0.3, 0.15, 0.35, 0.1]:
		for fy in [0.6, 1.2, 2.0]:
			from = bxf * Vector3(w * fx, fy, -4.0)
			to = bxf * Vector3(w * fx, fy, dd * 0.5)
			hit = space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, Layers.STRUCTURE))
			var lz := 99.0 if hit.is_empty() else (bxf.affine_inverse() * (hit.position as Vector3)).z
			tried.append("%.2f/%.1f:%.2f" % [fx, fy, lz])
			if not hit.is_empty() and lz < stud * 1.5:
				break
			hit = {}
		if not hit.is_empty():
			break
	var dir := (to - from).normalized()
	_check("a ray at the wall meets its bricks", not hit.is_empty() and site.collision.owns(hit.rid),
			"" if not hit.is_empty() else " ".join(tried))
	if hit.is_empty():
		host.get_tree().quit(1)
		return
	var at: Vector3 = hit.position
	var shot := StructuralDamage.for_shot(WeaponClass.builtin(&"rifle"))
	var killed0 := host.buildings.bricks_killed
	var rounds := 0
	var band0 := 0
	var aw := net.world_at(at)
	var solid0 := aw.solid_at(at + dir * 0.1)
	while rounds < 200 and host.buildings.bricks_killed == killed0:
		host._structure_hit(at + dir * 0.05, dir, shot)
		rounds += 1
	_check("a rifle's rounds wear a brick out", host.buildings.bricks_killed > killed0,
			"%d brick(s) after %d round(s), %d hp a round" % [host.buildings.bricks_killed - killed0, rounds, int(shot.hp)])
	var bands: Array = site.remesh.duplicate()
	# A band is boxes filled again in place (Docs/PlanetCost.md 5.4): its stamp
	# (which bricks it was filled from) changes, not its node.
	for b in bands:
		if site.band_nodes.has(b):
			band0 = int((site.band_nodes[b] as Node).get_meta(BrickBoxes.STAMP, 0))
	await host._frames(20)
	_check("the AI's world has lost it (no longer solid there)", solid0 and not aw.solid_at(at + dir * 0.1))
	var hit2 := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, Layers.STRUCTURE))
	var deeper := hit2.is_empty() or (hit2.position as Vector3).distance_to(from) > at.distance_to(from) + 0.1
	_check("and the collision (a ray goes further in)", deeper,
			"from %.2f m to %s" % [at.distance_to(from), "through" if hit2.is_empty() else "%.2f m" % (hit2.position as Vector3).distance_to(from)])
	var redrawn: bool = site.remesh.is_empty() and site.band_jobs.is_empty() and band0 != 0 \
			and site.band_nodes.has(bands[0]) and int((site.band_nodes[bands[0]] as Node).get_meta(BrickBoxes.STAMP, 0)) != band0
	_check("its band is drawn again", redrawn, "bands %s" % [bands])
	# A charge: at the middle of the +X wall, a metre up -- no door there.
	var c_out := bxf * Vector3(w + 3.0, 0.3, dd * 0.5)
	var c_at := bxf * Vector3(w - stud * 0.5, 1.0, dd * 0.5)
	var c_in := net.snap(bxf * Vector3(w - 2.5, 0.3, dd * 0.5))
	var before := net.find_path(net.snap(c_out), c_in, 60000)
	var k1 := host.buildings.bricks_killed
	host.buildings.damage(c_at, {"blast": true, "radius": 1.6, "hp": 0})
	await host._frames(20)
	_check("a charge blows bricks out of the wall", host.buildings.bricks_killed - k1 >= 8, "%d" % (host.buildings.bricks_killed - k1))
	var after := net.find_path(net.snap(c_out), c_in, 200000)
	var through := false
	# A leg of the path that crosses the +X wall's plane by the hole.
	for k in range(1, after.size()):
		var a := bxf.affine_inverse() * after[k - 1]
		var b := bxf.affine_inverse() * after[k]
		if (a.x - w) * (b.x - w) <= 0.0 and absf(a.x - b.x) > 0.001:
			var z := lerpf(a.z, b.z, (w - a.x) / (b.x - a.x))
			if absf(z - dd * 0.5) < 2.0:
				through = true
	_check("and its hole is a way in: the nav net walks through it", after.size() > 2 and through,
			"%d points (before: %d)" % [after.size(), before.size()])
	var hole := space.intersect_ray(PhysicsRayQueryParameters3D.create(c_at + bxf.basis.x.normalized() * 2.0,
			c_at - bxf.basis.x.normalized() * 1.0, Layers.STRUCTURE))
	_check("and the collision has the hole", hole.is_empty())
	# D2: what a hit leaves joined to nothing falls. A ring cut round a panel of
	# the ground storey's -X wall -- two studs each side, the top course under
	# the slab, and the base slab under it -- leaves the panel held by nothing:
	# it must drop, as one piece, to the ground and lie there. Cut by cell, not
	# by blasts: a 2x4 brick is 1.4 m long and a blast's ring left gaps
	# (26 blasts, 30 bricks, the panel still held). Fifteen studs along the
	# wall, off the 30-stud lines where an interior wall would hold it inside.
	var pieces0 := host.buildings.pieces.pieces.size()
	var zc_c := mini(15, site.fz / 2)
	# Wide enough that whole bricks stand inside the ring: the towers are laid in
	# long, staggered bricks, and twelve studs kept three (a group that small is
	# crumbs, not a piece -- D2 step 2).
	var half := mini(12, site.fz / 2 - 2)
	var z0 := zc_c - half
	var z1 := zc_c + half
	var top := TowerRecipe.SLAB_PLATES + TowerRecipe.COURSES_PER_FLOOR * TowerRecipe.PLATES_PER_COURSE
	var ring_ids := {}
	var inside_cells: Array[Vector3i] = []
	for zc in range(z0, z1):
		for yc in range(0, top):
			for xc in TowerRecipe.WALL_THICK:
				var cell := Vector3i(xc, yc, zc)
				if not host.buildings.bricks.is_solid(site.chunk, cell):
					continue
				var edge := zc < z0 + 2 or zc >= z1 - 2 or yc < TowerRecipe.SLAB_PLATES \
						or yc >= top - TowerRecipe.PLATES_PER_COURSE
				if edge:
					ring_ids[host.buildings.bricks.block_at(site.chunk, cell)] = true
				else:
					inside_cells.append(cell)
	var ring := PackedInt32Array(ring_ids.keys())
	var inside := {}
	for cell in inside_cells:
		var bid := host.buildings.bricks.block_at(site.chunk, cell)
		if not ring_ids.has(bid):
			inside[bid] = true
	host.buildings.bricks.kill_blocks(site.chunk, ring)
	host.buildings.after_kill(bi, ring, bxf * AABB(Vector3(-1.0, -0.5, z0 * stud - 1.0),
			Vector3(3.0, top * BrickWorld.get_plate_metres() + 1.0, (z1 - z0) * stud + 2.0)))
	# Everything inside has left the building (its cells no longer the site's)
	# and every piece it went as has come to rest.
	var left := 0
	var fresh: Array = []
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 10000:
		await host._frames(1)
		left = 0
		for cell in inside_cells:
			if not host.buildings.bricks.is_solid(site.chunk, cell):
				left += 1
		fresh = host.buildings.pieces.pieces.slice(pieces0)
		var all_still := not fresh.is_empty()
		for p in fresh:
			all_still = all_still and (p as PlanetPieces.Piece).settled
		if left == inside_cells.size() and all_still:
			break
	var fell := 0
	for p in fresh:
		fell += (p as PlanetPieces.Piece).bricks
	print("[planet] ring: %d bricks cut round studs %d-%d of the -X wall; %d inside, %d piece(s) of %d" % [
			ring.size(), z0, z1 - 1, inside.size(), fresh.size(), fell])
	_check("all a ring cut round a piece of wall held comes loose and falls", not inside.is_empty()
			and left == inside_cells.size() and not fresh.is_empty(),
			"%d of %d cells left, %d piece(s), %d bricks, %d solve(s), the worst %.1f ms" % [left,
			inside_cells.size(), fresh.size(), fell, host.buildings.solves, host.buildings.solve_worst_ms])
	var landed := 0
	var where := []
	for q in fresh:
		var p: PlanetPieces.Piece = q
		var up_here := Gravity.up_at(p.body.global_position)
		var under := space.intersect_ray(PhysicsRayQueryParameters3D.create(
				p.body.global_position, p.body.global_position - up_here * 4.0,
				Layers.WORLD | Layers.STRUCTURE, [p.body.get_rid()]))
		# The terrain is no CollisionObject3D (a VoxelLodTerrain's): ground is
		# whatever the ray met that is not the building's own collision.
		var ground: bool = not under.is_empty() and not site.collision.owns(under.rid)
		if p.settled and ground:
			landed += 1
		else:
			where.append("%d bricks at %s, settled %s, on %s" % [p.bricks,
					str((bxf.affine_inverse() * p.body.global_position).snapped(Vector3.ONE * 0.1)),
					p.settled, "nothing" if under.is_empty() else str(under.collider)])
	_check("and every piece of it comes down to the planet's ground and lies there",
			not fresh.is_empty() and landed == fresh.size(), "%d of %d; %s" % [landed, fresh.size(), "; ".join(where)])
	await _shot("planet_damage")
	print("[planet] damage: %d bricks killed; frames worst %.1f ms" % [host.buildings.bricks_killed, host._worst_ms])
	print("[planet] damage gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(0 if _fail == 0 else 1)


## The nearest building to the pawn but `except` (of `min_courses` or more), once
## it is bricks.
func _bricked_near(except := -1, min_courses := 0) -> int:
	var t0 := Time.get_ticks_msec()
	var bi := -1
	while Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
		var best := INF
		bi = -1
		for i in host.buildings.sites.size():
			var st: PlanetBuildings.Site = host.buildings.sites[i]
			var d := host.pawn.feet().distance_to(host.planet.global_position + st.frame.origin)
			if i != except and not st.landmark and st.courses >= min_courses and d < best:
				best = d
				bi = i
		if bi >= 0 and host.buildings.sites[bi].bricked and host.buildings.sites[bi].band_jobs.is_empty():
			return bi
	return bi


func _run_fall_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	var town: Vector3 = host.town_dirs[0]
	var p_feet := _surface(host._round_dir(town, host.spawn_dir, 88.0))
	host.pawn.place(p_feet + Gravity.up_at(p_feet) * 0.3)
	t0 = Time.get_ticks_msec()
	while host._ground_hit(p_feet) == Vector3.INF and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	host.setup_ai(town)
	var bi: int = await _bricked_near()
	var site: PlanetBuildings.Site = host.buildings.sites[bi]
	_check("the nearest building is bricks", site.bricked)
	var bxf := host.planet.global_transform * site.frame
	var stud := BrickWorld.get_stud_metres()
	var space := host.get_world_3d().direct_space_state
	var pc := host.buildings.pieces
	var storey := TowerRecipe.SLAB_PLATES + TowerRecipe.COURSES_PER_FLOOR * TowerRecipe.PLATES_PER_COURSE
	var zc_c := mini(15, site.fz / 2)
	# Wide enough that whole bricks stand inside the ring: the towers are laid in
	# long, staggered bricks, and twelve studs kept three (a group that small is
	# crumbs, not a piece -- D2 step 2).
	var half := mini(12, site.fz / 2 - 2)
	var z0 := zc_c - half
	var z1 := zc_c + half
	var ring_ids := {}
	for zc in range(z0, z1):
		for yc in range(0, storey):
			for xc in TowerRecipe.WALL_THICK:
				var cell := Vector3i(xc, yc, zc)
				if not host.buildings.bricks.is_solid(site.chunk, cell):
					continue
				var edge := zc < z0 + 2 or zc >= z1 - 2 or yc < TowerRecipe.SLAB_PLATES \
						or yc >= storey - TowerRecipe.PLATES_PER_COURSE
				if edge:
					ring_ids[host.buildings.bricks.block_at(site.chunk, cell)] = true
	var ring := PackedInt32Array(ring_ids.keys())
	var landings0 := pc.landings
	var sheared0 := pc.sheared
	var snaps0 := pc.snaps
	var crumbs0 := pc.crumbs.thrown
	var broke0 := pc.broke_off
	var pieces0 := pc.pieces.size()
	host.buildings.bricks.kill_blocks(site.chunk, ring)
	host.buildings.after_kill(bi, ring, bxf * AABB(Vector3(-1.0, -0.5, z0 * stud - 1.0),
			Vector3(3.0, storey * BrickWorld.get_plate_metres() + 1.0, (z1 - z0) * stud + 2.0)))
	# The panel, the moment it is a piece: lifted 8 m and let go.
	t0 = Time.get_ticks_msec()
	while pc.pieces.size() == pieces0 and Time.get_ticks_msec() - t0 < 5000:
		await host.get_tree().physics_frame
	var panel: PlanetPieces.Piece = null
	for q in pc.pieces.slice(pieces0):
		var pp: PlanetPieces.Piece = q
		if panel == null or pp.bricks > panel.bricks:
			panel = pp
	_check("the ring's panel comes loose as a piece", panel != null and is_instance_valid(panel.body),
			"%d piece(s)" % (pc.pieces.size() - pieces0))
	if panel == null:
		host.get_tree().quit(1)
		return
	var bricks0 := panel.bricks
	var up0 := Gravity.up_at(panel.body.global_position)
	panel.body.global_position += up0 * 8.0
	panel.body.linear_velocity = Vector3.ZERO
	panel.body.angular_velocity = Vector3.ZERO
	panel.body.reset_physics_interpolation()
	panel.prev_speed = 0.0
	panel.fall_ticks = 0
	var fresh: Array = []
	var peak_speed := 0.0
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 15000:
		await host.get_tree().physics_frame
		fresh = pc.pieces.slice(pieces0)
		var all_still := not fresh.is_empty()
		for q in fresh:
			var p: PlanetPieces.Piece = q
			all_still = all_still and p.settled
			if is_instance_valid(p.body):
				peak_speed = maxf(peak_speed, p.body.linear_velocity.length())
		if all_still and Time.get_ticks_msec() - t0 > 1500:
			break
	print("[planet] fall: ring %d bricks round studs %d-%d; the panel %d bricks, dropped 8 m; %d piece(s) now, landings %d, broke off %d, crumbs %d (groups: %d small, %d over the cap); fastest %.1f m/s" % [
			ring.size(), z0, z1 - 1, bricks0, fresh.size(), pc.landings - landings0, pc.broke_off - broke0,
			pc.crumbs.thrown - crumbs0, pc.crumbed_small, pc.crumbed_cap, peak_speed])
	_check("dropped 8 m, it lands hard (a landing by the city's rule)", pc.landings > landings0,
			"fastest %.1f m/s" % peak_speed)
	# What the landing does to it, by the city's rule (D2 step 7): it shears
	# where it touched and snaps or cracks across. It need not come apart: a
	# crack across a panel of long bricks can leave every brick's middle on one
	# side, and then nothing parts -- the band it used to tear was gravel.
	_check("and the landing breaks it: sheared where it touched, snapped or cracked across",
			pc.sheared > sheared0 and pc.snaps > snaps0,
			"sheared %d, snapped %d; broke off %d, crumbs %d; %s" % [pc.sheared - sheared0, pc.snaps - snaps0,
			pc.broke_off - broke0, pc.crumbs.thrown - crumbs0, pc.snap_census_line()])
	var landed := 0
	var where := []
	for q in fresh:
		var p: PlanetPieces.Piece = q
		if not is_instance_valid(p.body):
			continue
		var up_here := Gravity.up_at(p.body.global_position)
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(
				p.body.global_position, p.body.global_position - up_here * 4.0,
				Layers.WORLD | Layers.STRUCTURE | Layers.DEBRIS, [p.body.get_rid()]))
		# Ground is what is not the building's own collision (the terrain is no
		# CollisionObject3D); a piece on a piece is down too.
		var down: bool = not hit.is_empty() and not site.collision.owns(hit.rid)
		if p.settled and down:
			landed += 1
		else:
			where.append("%d bricks at %s, settled %s" % [p.bricks,
					str((bxf.affine_inverse() * p.body.global_position).snapped(Vector3.ONE * 0.1)), p.settled])
	_check("every piece of it ends on the ground and lies there", not fresh.is_empty() and landed == fresh.size(),
			"%d of %d; %s" % [landed, fresh.size(), "; ".join(where)])
	await _shot("planet_fall")
	await host.get_tree().create_timer(2.2).timeout
	_check("its crumbs lie a moment and are gone", pc.crumbs.alive == 0, "%d still" % pc.crumbs.alive)
	# The cap: sixty groups of nine of another building's bricks, shed at once.
	var b2: int = await _bricked_near(bi)
	var s2: PlanetBuildings.Site = host.buildings.sites[b2]
	var ids := PackedInt32Array()
	# Its bricks, all of it (whole bricks are long: a storey is ~200), from the
	# top down, so the building under them is what is left standing.
	var dims := host.buildings.bricks.get_chunk_dims(s2.chunk)
	for yc in range(dims.y - 1, -1, -1):
		for zc in dims.z:
			for xc in dims.x:
				var bid := host.buildings.bricks.block_at(s2.chunk, Vector3i(xc, yc, zc))
				if bid >= 0 and not host.buildings.bricks.is_block_absent(s2.chunk, bid) and not ids.has(bid):
					ids.append(bid)
	var groups: Array = []
	# Nine bricks a group: one over what is crumbs, so each is a piece unless
	# the cap says not.
	var per := PlanetPieces.DEBRIS_MAX_BLOCKS + 1
	for g in 60:
		if (g + 1) * per > ids.size():
			break
		groups.append(ids.slice(g * per, (g + 1) * per))
	var all := PackedInt32Array()
	for g in groups:
		all.append_array(g as PackedInt32Array)
	s2.collision.disable(all)
	for b in s2.collision.bands_of(all):
		if not s2.remesh.has(b):
			s2.remesh.append(b)
	var cap0 := pc.crumbed_cap
	var made := pc.shed(s2.chunk, groups)
	host.buildings.bricks.bake_chunk_async(s2.chunk)
	await host._frames(2)
	_check("sixty groups at once: at most %d move, the rest are crumbs" % PlanetPieces.MAX_MOVING,
			groups.size() == 60 and pc.moving() <= PlanetPieces.MAX_MOVING and pc.crumbed_cap - cap0 >= 60 - PlanetPieces.MAX_MOVING,
			"%d groups, %d pieces made, %d moving, %d to crumbs over the cap" % [groups.size(), made, pc.moving(), pc.crumbed_cap - cap0])
	print("[planet] frames: worst %.1f ms; over 40 ms: %s" % [host._worst_ms, host._hitches])
	print("[planet] fall gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(0 if _fail == 0 else 1)


func _run_hits_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	var town: Vector3 = host.town_dirs[0]
	var p_feet := _surface(host._round_dir(town, host.spawn_dir, 88.0))
	host.pawn.place(p_feet + Gravity.up_at(p_feet) * 0.3)
	t0 = Time.get_ticks_msec()
	while host._ground_hit(p_feet) == Vector3.INF and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	host.setup_ai(town)
	var bi: int = await _bricked_near()
	var site: PlanetBuildings.Site = host.buildings.sites[bi]
	var bxf := host.planet.global_transform * site.frame
	var stud := BrickWorld.get_stud_metres()
	var space := host.get_world_3d().direct_space_state
	var pc := host.buildings.pieces
	var storey := TowerRecipe.SLAB_PLATES + TowerRecipe.COURSES_PER_FLOOR * TowerRecipe.PLATES_PER_COURSE
	var zc_c := mini(15, site.fz / 2)
	var half := mini(12, site.fz / 2 - 2)
	var z0 := zc_c - half
	var z1 := zc_c + half
	var ring_ids := {}
	for zc in range(z0, z1):
		for yc in range(0, storey):
			for xc in TowerRecipe.WALL_THICK:
				var cell := Vector3i(xc, yc, zc)
				if not host.buildings.bricks.is_solid(site.chunk, cell):
					continue
				var edge := zc < z0 + 2 or zc >= z1 - 2 or yc < TowerRecipe.SLAB_PLATES \
						or yc >= storey - TowerRecipe.PLATES_PER_COURSE
				if edge:
					ring_ids[host.buildings.bricks.block_at(site.chunk, cell)] = true
	var ring := PackedInt32Array(ring_ids.keys())
	var pieces0 := pc.pieces.size()
	host.buildings.bricks.kill_blocks(site.chunk, ring)
	host.buildings.after_kill(bi, ring, bxf * AABB(Vector3(-1.0, -0.5, z0 * stud - 1.0),
			Vector3(3.0, storey * BrickWorld.get_plate_metres() + 1.0, (z1 - z0) * stud + 2.0)))
	var panel: PlanetPieces.Piece = null
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 10000:
		await host.get_tree().physics_frame
		for q in pc.pieces.slice(pieces0):
			var pp: PlanetPieces.Piece = q
			if panel == null or pp.bricks > panel.bricks:
				panel = pp
		if panel != null and panel.settled:
			break
	_check("the panel comes down and lies at rest", panel != null and panel.settled,
			"%d piece(s)" % (pc.pieces.size() - pieces0))
	if panel == null or not panel.settled:
		host.get_tree().quit(1)
		return
	# Rounds: a rifle's, straight down onto it from above its middle.
	var up := Gravity.up_at(panel.body.global_position)
	var from := panel.body.global_position + up * 4.0
	var to := panel.body.global_position - up * 1.0
	var mask := Layers.DEBRIS | Layers.FALLING
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, mask))
	_check("a ray from above meets the panel", not hit.is_empty() and hit.collider == panel.body)
	if hit.is_empty():
		host.get_tree().quit(1)
		return
	var at: Vector3 = hit.position
	var dir := (to - from).normalized()
	var shot := StructuralDamage.for_shot(WeaponClass.builtin(&"rifle"))
	var bricks0 := panel.bricks
	var killed0 := pc.hit_killed
	var crumbs0 := pc.crumbs.thrown
	var rounds := 0
	while rounds < 200 and pc.hit_killed == killed0:
		host._structure_hit(at + dir * 0.05, dir, shot)
		rounds += 1
	_check("a rifle's rounds wear a brick out of it", pc.hit_killed > killed0 and panel.bricks < bricks0,
			"%d brick(s) after %d round(s); %d -> %d bricks" % [pc.hit_killed - killed0, rounds, bricks0, panel.bricks])
	_check("the brick it killed is thrown as crumbs", pc.crumbs.thrown > crumbs0,
			"%d crumb(s)" % (pc.crumbs.thrown - crumbs0))
	await host._frames(3)
	var hit2 := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, mask))
	var deeper: bool = hit2.is_empty() or hit2.collider != panel.body \
			or (hit2.position as Vector3).distance_to(from) > at.distance_to(from) + 0.05
	_check("and its shapes have the hole (the ray goes further in)", deeper,
			"from %.2f m to %s" % [at.distance_to(from), "through" if hit2.is_empty() else "%.2f m" % (hit2.position as Vector3).distance_to(from)])
	# A charge on it.
	var k1 := pc.hit_killed
	var made0 := pc.made
	var c0 := pc.crumbs.thrown
	var b1 := panel.bricks
	host.buildings.damage(panel.body.global_position, {"blast": true, "radius": 1.6, "hp": 0})
	_check("a charge blows bricks out of it", pc.hit_killed - k1 >= 3, "%d" % (pc.hit_killed - k1))
	_check("and breaks it up: pieces off, crumbs, or the panel gone",
			pc.made > made0 or pc.crumbs.thrown > c0 or panel.fading_since != 0,
			"%d -> %d bricks, %d new piece(s), %d crumb(s)" % [b1, panel.bricks, pc.made - made0, pc.crumbs.thrown - c0])
	# What is left lies on something.
	await host.get_tree().create_timer(4.0).timeout
	var resting := 0
	var left := 0
	var where := []
	for q in pc.pieces.slice(pieces0):
		var p: PlanetPieces.Piece = q
		if not is_instance_valid(p.body) or p.fading_since != 0:
			continue
		left += 1
		var u := Gravity.up_at(p.body.global_position)
		var under := space.intersect_ray(PhysicsRayQueryParameters3D.create(
				p.body.global_position, p.body.global_position - u * 4.0,
				Layers.WORLD | Layers.STRUCTURE | Layers.DEBRIS, [p.body.get_rid()]))
		if p.settled and not under.is_empty():
			resting += 1
		else:
			where.append("%d bricks, settled %s" % [p.bricks, p.settled])
	_check("and what is left of it lies on something, at rest", resting == left,
			"%d of %d; %s" % [resting, left, "; ".join(where)])
	await _shot("planet_hits")
	print("[planet] hits: %d hit(s) on pieces, %d bricks; %d woken; crumbs %d; frames worst %.1f ms" % [
			pc.hits, pc.hit_killed, pc.woken, pc.crumbs.thrown, host._worst_ms])
	print("[planet] hits gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(0 if _fail == 0 else 1)


func _run_topple_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	var town: Vector3 = host.town_dirs[0]
	var p_feet := _surface(host._round_dir(town, host.spawn_dir, 88.0))
	host.pawn.place(p_feet + Gravity.up_at(p_feet) * 0.3)
	t0 = Time.get_ticks_msec()
	while host._ground_hit(p_feet) == Vector3.INF and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	host.setup_ai(town)
	var bi: int = await _bricked_near()
	var site: PlanetBuildings.Site = host.buildings.sites[bi]
	_check("the nearest building is bricks", site.bricked)
	var bxf := host.planet.global_transform * site.frame
	var pc := host.buildings.pieces
	var storey := TowerRecipe.SLAB_PLATES + TowerRecipe.COURSES_PER_FLOOR * TowerRecipe.PLATES_PER_COURSE
	var alive0 := host.buildings.bricks.get_alive_block_count(site.chunk)
	var cut_ids := {}
	var x_end := int(ceil(site.fx * 0.55))
	for yc in range(0, storey):
		for zc in site.fz:
			for xc in x_end:
				var bid := host.buildings.bricks.block_at(site.chunk, Vector3i(xc, yc, zc))
				if bid >= 0 and not host.buildings.bricks.is_block_absent(site.chunk, bid):
					cut_ids[bid] = true
	var cut := PackedInt32Array(cut_ids.keys())
	var toppled0 := host.buildings.toppled_count
	var pieces0 := pc.pieces.size()
	host.buildings.bricks.kill_blocks(site.chunk, cut)
	host.buildings.after_kill(bi, cut, host.buildings.site_box(bi).grow(1.0))
	t0 = Time.get_ticks_msec()
	while host.buildings.toppled_count == toppled0 and Time.get_ticks_msec() - t0 < 10000:
		await host.get_tree().physics_frame
	var tower: PlanetPieces.Piece = null
	for q in pc.pieces.slice(pieces0):
		var pp: PlanetPieces.Piece = q
		if tower == null or pp.bricks > tower.bricks:
			tower = pp
	print("[planet] topple: %d of %d bricks cut from the ground storey under %d of %d studs" % [
			cut.size(), alive0, x_end, site.fx])
	_check("off balance, it topples whole: one piece of every brick it had",
			host.buildings.toppled_count > toppled0 and tower != null and tower.bricks >= (alive0 - cut.size()) * 0.9,
			"%s" % ("no topple" if tower == null else "%d bricks (%d left standing)" % [tower.bricks, alive0 - cut.size()]))
	_check("and it is no building any more: no collision, no shell, not bricks", site.toppled
			and site.collision == null and site.shell == null and not site.bricked)
	if tower == null:
		host.get_tree().quit(1)
		return
	# It goes over, and comes to rest.
	var up0 := Gravity.up_at(tower.body.global_position)
	var b0: Basis = tower.body.global_transform.basis
	var tilt := 0.0
	var fresh: Array = []
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 25000:
		await host.get_tree().physics_frame
		if is_instance_valid(tower.body):
			var b: Basis = tower.body.global_transform.basis
			tilt = maxf(tilt, rad_to_deg((b * (b0.inverse() * up0)).angle_to(Gravity.up_at(tower.body.global_position))))
		fresh = pc.pieces.slice(pieces0)
		var all_still := not fresh.is_empty()
		for q in fresh:
			all_still = all_still and ((q as PlanetPieces.Piece).settled or (q as PlanetPieces.Piece).fading_since != 0)
		if all_still and Time.get_ticks_msec() - t0 > 2000:
			break
	print("[planet] topple: tilted %.0f deg; %d piece(s), landings %d, snaps %d, crumbs %d; frames worst %.1f ms" % [
			tilt, fresh.size(), pc.landings, pc.snaps, pc.crumbs.thrown, host._worst_ms])
	_check("it falls over (its up more than 30 deg from the ground's)", tilt > 30.0, "%.0f deg" % tilt)
	var space := host.get_world_3d().direct_space_state
	var resting := 0
	var left := 0
	var where := []
	for q in fresh:
		var p: PlanetPieces.Piece = q
		if not is_instance_valid(p.body) or p.fading_since != 0:
			continue
		left += 1
		var u := Gravity.up_at(p.body.global_position)
		var under := space.intersect_ray(PhysicsRayQueryParameters3D.create(
				p.body.global_position, p.body.global_position - u * 12.0,
				Layers.WORLD | Layers.STRUCTURE | Layers.DEBRIS, [p.body.get_rid()]))
		if p.settled and not under.is_empty():
			resting += 1
		else:
			where.append("%d bricks, settled %s" % [p.bricks, p.settled])
	_check("and it comes to rest, every piece of it on something", left > 0 and resting == left,
			"%d of %d; %s" % [resting, left, "; ".join(where)])
	await _shot("planet_topple")
	await host.get_tree().create_timer(1.0).timeout
	_check("no shell and no far box come back where it stood", site.shell == null and site.fade == 0.0
			and site.chunk < 0)
	print("[planet] topple gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(0 if _fail == 0 else 1)


func _run_pieces_ai_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	var town: Vector3 = host.town_dirs[0]
	var p_feet := _surface(host._round_dir(town, host.spawn_dir, 88.0))
	host.pawn.place(p_feet + Gravity.up_at(p_feet) * 0.3)
	t0 = Time.get_ticks_msec()
	while host._ground_hit(p_feet) == Vector3.INF and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	host.setup_ai(town)
	var net := host.ai.nav_net as PlanetNavNet
	var bi: int = await _bricked_near()
	var site: PlanetBuildings.Site = host.buildings.sites[bi]
	var pc := host.buildings.pieces
	var storey := TowerRecipe.SLAB_PLATES + TowerRecipe.COURSES_PER_FLOOR * TowerRecipe.PLATES_PER_COURSE
	var cut_ids := {}
	for yc in range(0, storey):
		for zc in site.fz:
			for xc in int(ceil(site.fx * 0.55)):
				var bid := host.buildings.bricks.block_at(site.chunk, Vector3i(xc, yc, zc))
				if bid >= 0 and not host.buildings.bricks.is_block_absent(site.chunk, bid):
					cut_ids[bid] = true
	var cut := PackedInt32Array(cut_ids.keys())
	var pieces0 := pc.pieces.size()
	# The AI's regions round the building made BEFORE it falls (paths every way
	# across where it stands), so what they know of it afterwards is what they
	# were told, not what a fresh region read.
	var mid := host.buildings.site_box(bi).get_center()
	var u0 := Gravity.up_at(mid)
	var ax := Gravity.flat(Vector3.RIGHT, u0).normalized()
	for k in 8:
		var d := ax.rotated(u0, TAU * k / 8.0)
		net.find_path(net.snap(mid + d * 45.0), net.snap(mid - d * 45.0), 60000)
	# And the town done bricking: a building's bricks coming or going re-syncs
	# every region (PlanetNavNet.set_site_bricks), which would tell them of the
	# pieces whatever this step does.
	t0 = Time.get_ticks_msec()
	while (not host.buildings._brick_queue.is_empty() or host.buildings._brick_site >= 0) \
			and Time.get_ticks_msec() - t0 < 90000:
		await host._frames(1)
	await host._frames(5)
	var regions0 := net.regions.size()
	host.buildings.bricks.kill_blocks(site.chunk, cut)
	host.buildings.after_kill(bi, cut, host.buildings.site_box(bi).grow(1.0))
	# At rest: every piece of it settled.
	var fresh: Array = []
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 30000:
		await host.get_tree().physics_frame
		fresh = pc.pieces.slice(pieces0)
		var all_still := not fresh.is_empty()
		for q in fresh:
			all_still = all_still and ((q as PlanetPieces.Piece).settled or (q as PlanetPieces.Piece).fading_since != 0)
		if all_still and Time.get_ticks_msec() - t0 > 2000:
			break
	var big: PlanetPieces.Piece = null
	for q in fresh:
		var pp: PlanetPieces.Piece = q
		if pp.settled and pp.fading_since == 0 and (big == null or pp.bricks > big.bricks):
			big = pp
	_check("the building toppled and lies at rest", big != null and host.buildings.toppled_count > 0,
			"%d piece(s)" % fresh.size())
	if big == null:
		host.get_tree().quit(1)
		return
	await host._frames(3)
	var bw := host.buildings.bricks
	var xf := bw.get_chunk_transform(big.chunk)
	var dims := bw.get_chunk_dims(big.chunk)
	var cs := BrickWorld.get_cell_size()
	# Its bricks, sampled, and the AI's world at each (the region round it).
	var brick_at := Vector3.INF
	var sampled := 0
	var solid := 0
	# Only bricks still in it: one that broke off stays in its chunk's data
	# (detached), and was sampled where the piece lies, not where it went.
	var left := {}
	for bid in bw.get_detached_blocks(big.chunk):
		left[bid] = true
	for bid in bw.get_dead_blocks(big.chunk):
		left[bid] = true
	for yc in range(0, dims.y, 2):
		for zc in range(0, dims.z, 3):
			for xc in range(0, dims.x, 3):
				var bid := bw.block_at(big.chunk, Vector3i(xc, yc, zc))
				if bid < 0 or bw.is_block_absent(big.chunk, bid) or bw.is_block_decorative(big.chunk, bid) \
						or left.has(bid):
					continue
				var w := xf * ((Vector3(xc, yc, zc) + Vector3.ONE * 0.5) * cs)
				if brick_at == Vector3.INF:
					brick_at = w
				var r := net.world_at(w)
				sampled += 1
				if r != null and r.solid_at(w):
					solid += 1
	var aw := net.world_at(brick_at)
	_check("its bricks are solid in the AI's world where it lies (most of a sample)",
			aw != null and sampled > 0 and solid > sampled * 0.75, "%d of %d" % [solid, sampled])
	# Across it: its long axis lies along the ground; points either side of it.
	var com := big.body.global_position
	var up := Gravity.up_at(com)
	var size := Vector3(dims) * cs
	var long_axis := xf.basis.y.normalized()
	var long := size.y
	if size.x > long:
		long_axis = xf.basis.x.normalized()
		long = size.x
	if size.z > long:
		long_axis = xf.basis.z.normalized()
		long = size.z
	var side := Gravity.flat(long_axis.cross(up), up).normalized()
	var reach := maxf(maxf(size.x, size.y), size.z)
	var a := host._ground_hit(com + side * (reach * 0.5 + 6.0) + up * 20.0)
	var b := host._ground_hit(com - side * (reach * 0.5 + 6.0) + up * 20.0)
	var lift := up * 1.0
	var blocks := aw.bricks_between(a + lift, b + lift) if a != Vector3.INF and b != Vector3.INF else 0
	_check("a line across it, a metre up, meets its bricks (cover)", blocks > 0, "%d brick(s)" % blocks)
	var path := net.find_path(net.snap(a), net.snap(b), 200000)
	var inside := 0
	var inv := xf.affine_inverse()
	for pt in path:
		var l := inv * pt
		if l.x > 0.3 and l.y > 0.3 and l.z > 0.3 and l.x < size.x - 0.3 and l.y < size.y - 0.3 and l.z < size.z - 0.3:
			inside += 1
	var length := 0.0
	for k in range(1, path.size()):
		length += path[k].distance_to(path[k - 1])
	print("[planet] pieces_ai: the biggest piece %d bricks, %.1f m long; across it %.1f m straight, the path %.1f m (%d points, %d inside it)" % [
			big.bricks, long, a.distance_to(b), length, path.size(), inside])
	_check("a path from one side to the other goes round it, none of it inside", path.size() > 2 and inside == 0
			and length > a.distance_to(b) * 1.05, "%d points, %d inside, %.1f m vs %.1f m straight" % [
			path.size(), inside, length, a.distance_to(b)])
	print("[planet] pieces_ai: %d region(s) before it fell, %d after" % [regions0, net.regions.size()])
	print("[planet] pieces_ai gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(0 if _fail == 0 else 1)


## Live bricks of `chunk` whose middle is above `y` (chunk-local metres).
func _bricks_above(chunk: int, y: float) -> int:
	var n := 0
	for bx in host.buildings.bricks.get_block_boxes(chunk):
		var d: Dictionary = bx
		if bool(d.alive) and (d.pos as Vector3).y > y and not host.buildings.bricks.is_block_absent(chunk, int(d.block)):
			n += 1
	return n


func _settle(pieces0: int, ms: int) -> Dictionary:
	var pc := host.buildings.pieces
	var first := {}   # piece -> [basis, up, position]
	var tilt := 0.0
	var drop := 0.0
	var born := 0
	var fresh: Array = []
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < ms:
		await host.get_tree().physics_frame
		fresh = pc.pieces.slice(pieces0)
		var all_still := true
		for q in fresh:
			var p: PlanetPieces.Piece = q
			all_still = all_still and (p.settled or p.fading_since != 0)
			if not is_instance_valid(p.body):
				continue
			if not first.has(p):
				if p.bricks < BIG_PIECE:
					continue
				born = maxi(born, p.bricks)
				first[p] = [p.body.global_transform.basis, Gravity.up_at(p.body.global_position),
						p.body.global_position]
			var f: Array = first[p]
			var b: Basis = p.body.global_transform.basis
			tilt = maxf(tilt, rad_to_deg((b * ((f[0] as Basis).inverse() * (f[1] as Vector3))).angle_to(
					Gravity.up_at(p.body.global_position))))
			drop = maxf(drop, ((f[2] as Vector3) - p.body.global_position).dot(f[1] as Vector3))
		if all_still and Time.get_ticks_msec() - t0 > 2000:
			break
	return {"fresh": fresh, "tilt": tilt, "drop": drop, "born": born}


## Of `fresh`, the pieces left that are settled on something (a ray along down).
func _resting(fresh: Array) -> Dictionary:
	var space := host.get_world_3d().direct_space_state
	var resting := 0
	var left := 0
	var where := []
	for q in fresh:
		var p: PlanetPieces.Piece = q
		if not is_instance_valid(p.body) or p.fading_since != 0:
			continue
		left += 1
		var u := Gravity.up_at(p.body.global_position)
		var under := space.intersect_ray(PhysicsRayQueryParameters3D.create(
				p.body.global_position, p.body.global_position - u * 12.0,
				Layers.WORLD | Layers.STRUCTURE | Layers.DEBRIS, [p.body.get_rid()]))
		if p.settled and not under.is_empty():
			resting += 1
		else:
			where.append("%d bricks, settled %s" % [p.bricks, p.settled])
	return {"resting": resting, "left": left, "where": where}


func _run_storey_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	var town: Vector3 = host.town_dirs[0]
	var p_feet := _surface(host._round_dir(town, host.spawn_dir, 88.0))
	host.pawn.place(p_feet + Gravity.up_at(p_feet) * 0.3)
	t0 = Time.get_ticks_msec()
	while host._ground_hit(p_feet) == Vector3.INF and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	host.setup_ai(town)
	var bw := host.buildings.bricks
	var pc := host.buildings.pieces
	var st := TowerRecipe.STOREY_PLATES
	var plate := BrickWorld.get_plate_metres()
	var tall := 3 * TowerRecipe.COURSES_PER_FLOOR
	var bi: int = await _bricked_near(-1, tall)
	var site: PlanetBuildings.Site = host.buildings.sites[bi]
	_check("a tower of three storeys or more is bricks", site.bricked and site.courses >= tall,
			"%d courses" % site.courses)
	if not site.bricked:
		host.get_tree().quit(1)
		return
	# Untouched, as the city's probe asks it: the crush load is the same whatever
	# a stud holds in tension (BrickStrength).
	var worst := 0.0
	var worst_region := 0.0
	var asked := 0
	for k in host.buildings.sites.size():
		var sk: PlanetBuildings.Site = host.buildings.sites[k]
		if not sk.bricked or sk.chunk < 0 or sk.toppled:
			continue
		var r: Dictionary = bw.gravity_check(sk.chunk,
				host.buildings.crush_per_stud * BrickStrength.SCALED / bw.get_tension_per_stud(sk.chunk))
		worst = maxf(worst, float(r.get("ratio", 0.0)))
		worst_region = maxf(worst_region, float(r.get("region_ratio", 0.0)))
		asked += 1
	_check("no untouched building is near failing a storey", asked > 0 and worst < 0.8 and worst_region < 0.8,
			"%d asked, worst %.2f of what it can (one region %.2f)" % [asked, worst, worst_region])

	# TIP: the first floor's walls cut but for one corner, CORNER studs square
	# (every brick with a cell in it kept, so the corner is whole).
	const CORNER := 7
	var keep := {}
	for yc in range(st + TowerRecipe.SLAB_PLATES, 2 * st):
		for zc in range(site.fz - CORNER, site.fz):
			for xc in range(site.fx - CORNER, site.fx):
				var bid := bw.block_at(site.chunk, Vector3i(xc, yc, zc))
				if bid >= 0:
					keep[bid] = true
	var cut_ids := {}
	for yc in range(st + TowerRecipe.SLAB_PLATES, 2 * st):
		for zc in site.fz:
			for xc in site.fx:
				var bid := bw.block_at(site.chunk, Vector3i(xc, yc, zc))
				if bid >= 0 and not keep.has(bid) and not bw.is_block_absent(site.chunk, bid):
					cut_ids[bid] = true
	var cut := PackedInt32Array(cut_ids.keys())
	var top_y := 2 * st * plate
	var alive0 := bw.get_alive_block_count(site.chunk)
	var tip0 := int(host.buildings.storey_fails.tip)
	var pieces0 := pc.pieces.size()
	bw.kill_blocks(site.chunk, cut)
	host.buildings.after_kill(bi, cut, host.buildings.site_box(bi).grow(1.0))
	# What the building holds once cut (a piece shed later still counts as
	# alive in it: measured from here, not after).
	var alive1 := bw.get_alive_block_count(site.chunk)
	t0 = Time.get_ticks_msec()
	while int(host.buildings.storey_fails.tip) == tip0 and not site.toppled and Time.get_ticks_msec() - t0 < 10000:
		await host.get_tree().physics_frame
	print("[planet] storey: tower %d (%d x %d studs, %d courses), %d of %d bricks cut from its first floor, %d kept in the corner; fails %s" % [
			bi, site.fx, site.fz, site.courses, cut.size(), alive0, keep.size(), str(host.buildings.storey_fails)])
	_check("one corner left: the storey check says TIP", int(host.buildings.storey_fails.tip) > tip0 and not site.toppled,
			"tips %d, toppled whole %s" % [int(host.buildings.storey_fails.tip) - tip0, site.toppled])
	var tipped: Dictionary = await _settle(pieces0, 25000)
	var left_above := _bricks_above(site.chunk, top_y) if site.chunk >= 0 else -1
	var went := alive1 - (bw.get_alive_block_count(site.chunk) if site.chunk >= 0 else 0)
	print("[planet] storey: tip -- the piece above %d bricks (%d left the building), tilted %.0f deg; %d piece(s), landings %d, snaps %d, crumbs %d; storey check worst %.2f ms" % [
			int(tipped.born), went, float(tipped.tilt), (tipped.fresh as Array).size(), pc.landings, pc.snaps,
			pc.crumbs.thrown, host.buildings.storey_worst_ms])
	_check("what is above leaves as one piece", int(tipped.born) >= went * 0.8 and went > 0,
			"%d of the %d that left" % [int(tipped.born), went])
	_check("nothing of it is left above that storey", left_above == 0, "%d brick(s)" % left_above)
	# Over the edge of the corner, onto the first floor's own slab: a storey
	# post under a top three times its width tips it some 15 degrees.
	_check("it goes over the edge (its up more than 10 deg from the ground's) and comes down",
			float(tipped.tilt) > 10.0 and float(tipped.drop) > 1.0,
			"%.0f deg, %.1f m" % [float(tipped.tilt), float(tipped.drop)])
	var rest: Dictionary = _resting(tipped.fresh)
	_check("and every piece of it comes to rest on something", int(rest.left) > 0 and int(rest.resting) == int(rest.left),
			"%d of %d; %s" % [int(rest.resting), int(rest.left), "; ".join(rest.where)])
	_check("the building still stands below it", site.bricked and not site.toppled and site.chunk >= 0
			and bw.get_alive_block_count(site.chunk) > 0)
	await _shot("planet_storey_tip")

	# CRUSH: an untouched tower too weak for its own weight (crush_per_stud 0.5,
	# as the city's collapse probe weakens one) is asked again.
	var ci: int = await _bricked_near(bi, tall)
	var cs: PlanetBuildings.Site = host.buildings.sites[ci]
	if not cs.bricked:
		_check("a second tower is bricks", false)
		host.get_tree().quit(1)
		return
	var c_alive0 := bw.get_alive_block_count(cs.chunk)
	var crush0 := int(host.buildings.storey_fails.crush) + int(host.buildings.storey_fails.region)
	var log0 := host.buildings.damage_log.entries.size()
	pieces0 = pc.pieces.size()
	host.buildings.crush_per_stud = 0.5
	cs.solve_due = true
	t0 = Time.get_ticks_msec()
	while int(host.buildings.storey_fails.crush) + int(host.buildings.storey_fails.region) == crush0 \
			and not cs.toppled and Time.get_ticks_msec() - t0 < 10000:
		await host.get_tree().physics_frame
	host.buildings.crush_per_stud = PlanetBuildings.CRUSH_PER_STUD
	print("[planet] storey: tower %d (%d x %d studs, %d courses, %d bricks) made weak; fails %s" % [
			ci, cs.fx, cs.fz, cs.courses, c_alive0, str(host.buildings.storey_fails)])
	_check("too weak for its weight: the storey check says CRUSH",
			int(host.buildings.storey_fails.crush) + int(host.buildings.storey_fails.region) > crush0 and not cs.toppled)
	# In the log: the SEVER, then its crumbs as a DETACH nobody keeps (D2 step 7).
	var severed := false
	var gone := 0
	for en in host.buildings.damage_log.entries.slice(log0):
		var le: DamageLog.Entry = en
		if le.target != cs.chunk:
			continue
		if le.kind == DamageLog.Kind.SEVER:
			severed = true
		elif severed and le.kind == DamageLog.Kind.DETACH and le.flags & DamageLog.FLAG_GONE:
			gone += le.blocks.size()
	_check("and the log has it: the SEVER, then its crumbs as a DETACH, gone", severed and gone > 0,
			"%d brick(s) gone" % gone)
	var crushed: Dictionary = await _settle(pieces0, 25000)
	var drop := float(crushed.drop)
	var c_left := bw.get_alive_block_count(cs.chunk) if cs.chunk >= 0 else 0
	print("[planet] storey: crushed -- the piece above %d bricks, dropped %.1f m; %d of %d bricks left standing; %d piece(s), crumbs %d" % [
			int(crushed.born), drop, c_left, c_alive0, (crushed.fresh as Array).size(), pc.crumbs.thrown])
	_check("what is above comes down: fewer than half its bricks left standing", int(crushed.born) > 0
			and c_left < c_alive0 / 2, "%d of %d" % [c_left, c_alive0])
	_check("it dropped half a storey or more", drop >= st * plate * 0.5, "%.1f m (a storey %.1f m)" % [drop, st * plate])
	rest = _resting(crushed.fresh)
	_check("and every piece of it comes to rest on something", int(rest.left) > 0 and int(rest.resting) == int(rest.left),
			"%d of %d; %s" % [int(rest.resting), int(rest.left), "; ".join(rest.where)])
	await _shot("planet_storey_crush")
	print("[planet] storey gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(0 if _fail == 0 else 1)


func _run_snap_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	var town: Vector3 = host.town_dirs[0]
	var p_feet := _surface(host._round_dir(town, host.spawn_dir, 88.0))
	host.pawn.place(p_feet + Gravity.up_at(p_feet) * 0.3)
	t0 = Time.get_ticks_msec()
	while host._ground_hit(p_feet) == Vector3.INF and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	host.setup_ai(town)
	var bw := host.buildings.bricks
	var pc := host.buildings.pieces
	var storey := TowerRecipe.STOREY_PLATES
	var stud := BrickWorld.get_stud_metres()

	# A tower toppled (the topple gate's cut, on the building nearest, which
	# falls clear across the open ground): long up its own Y, it snaps there.
	var ti: int = await _bricked_near(-1, 3 * TowerRecipe.COURSES_PER_FLOOR)
	var ts: PlanetBuildings.Site = host.buildings.sites[ti]
	if not ts.bricked:
		_check("a second tower is bricks", false)
		host.get_tree().quit(1)
		return
	var cut_ids := {}
	var x_end := int(ceil(ts.fx * 0.55))
	for yc in range(0, storey):
		for zc in ts.fz:
			for xc in x_end:
				var bid := bw.block_at(ts.chunk, Vector3i(xc, yc, zc))
				if bid >= 0 and not bw.is_block_absent(ts.chunk, bid):
					cut_ids[bid] = true
	var cut := PackedInt32Array(cut_ids.keys())
	var toppled0 := host.buildings.toppled_count
	var snaps0 := pc.snaps
	var landings1 := pc.landings
	var seams0 := pc.seam_breaks
	var floors0 := pc.floor_breaks
	var plain0 := pc.plain_breaks
	var cracks0 := pc.crack_breaks
	var bands0 := pc.band_breaks
	var pieces0 := pc.pieces.size()
	bw.kill_blocks(ts.chunk, cut)
	host.buildings.after_kill(ti, cut, host.buildings.site_box(ti).grow(1.0))
	t0 = Time.get_ticks_msec()
	while host.buildings.toppled_count == toppled0 and Time.get_ticks_msec() - t0 < 10000:
		await host.get_tree().physics_frame
	var fell: Dictionary = await _settle(pieces0, 25000)
	var ys := (pc.snaps - snaps0) - (pc.crack_breaks - cracks0)
	print("[planet] snap: the tower tilted %.0f deg, %d landing(s)" % [float(fell.tilt), pc.landings - landings1])
	print("[planet] snap: tower %d (%d courses) toppled; %d piece(s); along Y %d snap(s): %d at the weakest seam, %d on a storey line, %d at neither; %d cracked, %d banded; storey lines %.2f ms" % [
			ti, ts.courses, (fell.fresh as Array).size(), ys, pc.seam_breaks - seams0, pc.floor_breaks - floors0,
			pc.plain_breaks - plain0, pc.crack_breaks - cracks0, pc.band_breaks - bands0,
			host.buildings.floor_lines_worst_ms])
	_check("toppled, it lands and snaps along its height", host.buildings.toppled_count > toppled0 and ys > 0,
			"%d snap(s)" % ys)
	_check("every snap at the weakest seam in reach or a storey line, none torn as a band",
			pc.plain_breaks == plain0 and pc.band_breaks == bands0,
			"%d at neither, %d banded" % [pc.plain_breaks - plain0, pc.band_breaks - bands0])
	var rest: Dictionary = _resting(fell.fresh)
	_check("and every piece of it comes to rest on something", int(rest.left) > 0 and int(rest.resting) == int(rest.left),
			"%d of %d; %s" % [int(rest.resting), int(rest.left), "; ".join(rest.where)])
	await _shot("planet_snap_tower")

	# A panel of the ground storey's -X wall, cut free by a ring (the fall gate's)
	# and lifted 8 m the moment it is a piece.
	var bi: int = await _bricked_near(ti)
	var site: PlanetBuildings.Site = host.buildings.sites[bi]
	_check("another building is bricks", site.bricked)
	if not site.bricked:
		host.get_tree().quit(1)
		return
	var bxf := host.planet.global_transform * site.frame
	var zc_c := mini(15, site.fz / 2)
	var half := mini(12, site.fz / 2 - 2)
	var z0 := zc_c - half
	var z1 := zc_c + half
	var ring_ids := {}
	for zc in range(z0, z1):
		for yc in range(0, storey):
			for xc in TowerRecipe.WALL_THICK:
				var cell := Vector3i(xc, yc, zc)
				var bid := bw.block_at(site.chunk, cell)
				if bid < 0 or bw.is_block_absent(site.chunk, bid):
					continue
				if zc < z0 + 2 or zc >= z1 - 2 or yc < TowerRecipe.SLAB_PLATES \
						or yc >= storey - TowerRecipe.PLATES_PER_COURSE:
					ring_ids[bid] = true
	var ring := PackedInt32Array(ring_ids.keys())
	cracks0 = pc.crack_breaks
	bands0 = pc.band_breaks
	var landings0 := pc.landings
	pieces0 = pc.pieces.size()
	bw.kill_blocks(site.chunk, ring)
	host.buildings.after_kill(bi, ring, bxf * AABB(Vector3(-1.0, -0.5, z0 * stud - 1.0),
			Vector3(3.0, storey * BrickWorld.get_plate_metres() + 1.0, (z1 - z0) * stud + 2.0)))
	t0 = Time.get_ticks_msec()
	while pc.pieces.size() == pieces0 and Time.get_ticks_msec() - t0 < 5000:
		await host.get_tree().physics_frame
	var panel: PlanetPieces.Piece = null
	for q in pc.pieces.slice(pieces0):
		var pp: PlanetPieces.Piece = q
		if panel == null or pp.bricks > panel.bricks:
			panel = pp
	_check("the ring's panel comes loose as a piece, knowing its storey lines",
			panel != null and is_instance_valid(panel.body) and not panel.lines.is_empty(),
			"none" if panel == null else "%d bricks, lines %s" % [panel.bricks, str(panel.lines)])
	if panel == null:
		host.get_tree().quit(1)
		return
	var dims := Vector3(bw.get_chunk_dims(panel.chunk)) * BrickWorld.get_cell_size()
	var bricks0 := panel.bricks
	var up0 := Gravity.up_at(panel.body.global_position)
	panel.body.global_position += up0 * 8.0
	panel.body.linear_velocity = Vector3.ZERO
	panel.body.angular_velocity = Vector3.ZERO
	panel.body.reset_physics_interpolation()
	panel.prev_speed = 0.0
	panel.fall_ticks = 0
	var dropped: Dictionary = await _settle(pieces0, 15000)
	print("[planet] snap: the panel %d bricks, %.1f x %.1f x %.1f m; landings %d; %s" % [
			bricks0, dims.x, dims.y, dims.z, pc.landings - landings0, pc.snap_census_line()])
	_check("long across, not up: dropped 8 m, it cracks across along the bond",
			pc.landings > landings0 and pc.crack_breaks > cracks0,
			"%d crack(s)" % (pc.crack_breaks - cracks0))
	_check("and no band is torn into gravel", pc.band_breaks == bands0, "%d" % (pc.band_breaks - bands0))
	rest = _resting(dropped.fresh)
	_check("every piece of it comes to rest on something", int(rest.resting) == int(rest.left),
			"%d of %d; %s" % [int(rest.resting), int(rest.left), "; ".join(rest.where)])

	await _shot("planet_snap_panel")
	print("[planet] snap gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(0 if _fail == 0 else 1)


func _run_farfight_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	var town: Vector3 = host.town_dirs[0]
	# Out at 200 m: the town's far side past anything the camera bricks, its near
	# side still bricks.
	var p_feet := _surface(host._round_dir(town, host.spawn_dir, 200.0))
	host.pawn.place(p_feet + Gravity.up_at(p_feet) * 0.3)
	host.pawn.health.layer_configs[0].max_value = 1e7
	host.pawn.health.reset()
	t0 = Time.get_ticks_msec()
	while host._ground_hit(p_feet) == Vector3.INF and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	host.setup_ai(town)
	var net := host.ai.nav_net as PlanetNavNet
	var near_i: int = await _bricked_near()
	var stud := BrickWorld.get_stud_metres()
	var mid_of := func(i: int) -> Vector3:
		var st: PlanetBuildings.Site = host.buildings.sites[i]
		return host.planet.global_transform * (st.frame * Vector3(st.fx * stud * 0.5, 0.0, st.fz * stud * 0.5))
	# Two buildings out of the camera's reach, far enough apart that a fighter by
	# one is no reason to brick the other.
	var eye := host._eye()
	var order: Array = []
	for i in host.buildings.sites.size():
		var st: PlanetBuildings.Site = host.buildings.sites[i]
		var d := eye.distance_to(mid_of.call(i))
		if not st.landmark and d > PlanetBuildings.BRICK_DROP + 30.0 and d < 600.0:
			order.append([d, i])
	order.sort_custom(func(a, b): return a[0] < b[0])
	# The pair furthest apart: the soldier by one must be past FIGHT_DROP from
	# the other (its footprint's reach and the 8 m it stands off besides).
	var ai_i := -1
	var hit_i := -1
	var apart := 0.0
	for o1 in order:
		for o2 in order:
			var dd: float = (mid_of.call(o1[1]) as Vector3).distance_to(mid_of.call(o2[1]))
			if dd > apart:
				apart = dd
				ai_i = o1[1]
				hit_i = o2[1]
	_check("two buildings out of the camera's reach, apart", ai_i >= 0 and apart > PlanetBuildings.FIGHT_DROP + 25.0,
			"%d candidates, the furthest apart %.0f m" % [order.size(), apart])
	if ai_i < 0 or hit_i < 0:
		host.get_tree().quit(1)
		return
	var sa: PlanetBuildings.Site = host.buildings.sites[ai_i]
	var sb: PlanetBuildings.Site = host.buildings.sites[hit_i]
	_check("neither is bricks", sa.chunk < 0 and sb.chunk < 0)
	# A soldier 8 m off the first one's front, its region kept.
	var a_xf := host.planet.global_transform * sa.frame
	var spot := a_xf * Vector3(sa.fx * stud * 0.25, 0.0, -8.0)
	var marker := Node3D.new()
	host.add_child(marker)
	marker.global_position = spot
	PlanetBody.track(marker)
	net.keep_around([spot], Host.AI_KEEP_M, 99)
	t0 = Time.get_ticks_msec()
	while host._ground_hit(spot) == Vector3.INF and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	var ground := host._ground_hit(spot)
	# Just inside its front door, in the lane kept clear: the AI's world has the
	# building's proxy box there while it is a shell, its room once it is bricks.
	var inside := a_xf * Vector3(sa.fx * stud * 0.5, 0.3, 2.5)
	await host._frames(5)
	var stood_before := net.can_stand(net.snap(inside))
	var lib := GunPlaceholderParts.build_library()
	var g := GunInstance.from_result(GunGenerator.generate(lib, 77, WeaponClass.builtin(&"rifle"), 1))
	var so := Soldier.spawn(host.ai, host, ground + Gravity.up_at(ground) * 0.1, 1, g)
	PlanetBody.track(so.pawn.body)
	t0 = Time.get_ticks_msec()
	while not sa.bricked and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	var far_m := host._eye().distance_to(mid_of.call(ai_i))
	print("[planet] farfight: building %d %.0f m from the camera, a soldier by it; bricks in %.1f s (fighters %d)" % [
			ai_i, far_m, (Time.get_ticks_msec() - t0) / 1000.0, host.buildings.fighters])
	_check("a soldier by it: it becomes bricks, the camera %.0f m off" % far_m, sa.bricked and far_m > PlanetBuildings.BRICK_DROP
			and sa.collision != null)
	# Its bricks, where a ray from the soldier's side meets them.
	await host._frames(5)
	# Low, under the windows' sills: at a metre it went in at a window and out at
	# the one behind it.
	var from := a_xf * Vector3(sa.fx * stud * 0.25, 0.45, -6.0)
	var into := a_xf * Vector3(sa.fx * stud * 0.25, 0.45, sa.fz * stud * 0.95)
	var wh := host.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, into, Layers.STRUCTURE))
	var wall_pt: Vector3 = (wh.position as Vector3) + (into - from).normalized() * 0.1 if not wh.is_empty() else Vector3.INF
	# Its region may still be building on a worker (the bricks came in 0.1 s once):
	# waited for, so it is asked of a finished one -- and not quit under a job.
	t0 = Time.get_ticks_msec()
	while not wh.is_empty() and net.world_at(wall_pt) == null and Time.get_ticks_msec() - t0 < 15000:
		await host._frames(1)
	var aw := net.world_at(wall_pt) if not wh.is_empty() else null
	_check("solid: a ray from the soldier's side meets its bricks", not wh.is_empty() and sa.collision.owns(wh.rid))
	var solid := aw != null and aw.solid_at(wall_pt)
	_check("and the AI's world has them (where the ray met it is solid)", solid,
			"" if solid else ("no region there" if aw == null else "not solid"))
	var stands := net.can_stand(net.snap(inside))
	_check("its rooms are the AI's now: inside the front door it can stand (a proxy box before)",
			stands and not stood_before, "before %s, now %s" % [stood_before, stands])
	# A charge at the other: a shell (or nothing) now, no fighter near.
	var b_xf := host.planet.global_transform * sb.frame
	var at := b_xf * Vector3(sb.fx * stud * 0.25, 3.0, 0.2)
	var kept := host.buildings.damage(at, {"blast": true, "radius": 3.0, "hp": 0})
	_check("a charge at the far one, not bricks: kept for it", kept and sb.pending.size() == 1 and not sb.bricked)
	t0 = Time.get_ticks_msec()
	while (not sb.bricked or not sb.pending.is_empty()) and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	var gone := host.buildings.site_gone(hit_i).size() if sb.chunk >= 0 else 0
	print("[planet] farfight: building %d bricks in %.1f s for the charge; %d bricks gone" % [
			hit_i, (Time.get_ticks_msec() - t0) / 1000.0, gone])
	_check("it becomes bricks and the charge lands", sb.bricked and gone > 0, "%d bricks gone" % gone)
	# The soldier gone: both freed, the hit one's damage kept.
	so.pawn.health.apply_impact(1e6, &"")
	t0 = Time.get_ticks_msec()
	while (sa.chunk >= 0 or sb.chunk >= 0) and Time.get_ticks_msec() - t0 < 20000:
		await host._frames(1)
	print("[planet] farfight: freed in %.1f s; fighters %d; the hit one keeps %d gone" % [
			(Time.get_ticks_msec() - t0) / 1000.0, host.buildings.fighters, sb.dead.size()])
	_check("the soldier dead: both are freed", sa.chunk < 0 and sb.chunk < 0 and host.buildings.fighters == 0)
	_check("and the hit one keeps its damage", sb.dead.size() == gone and gone > 0, "%d of %d" % [sb.dead.size(), gone])
	_check("the buildings by the player stay bricks throughout", host.buildings.sites[near_i].bricked)
	print("[planet] farfight gate: %d ok, %d FAIL" % [_ok, _fail])
	host.get_tree().quit(0 if _fail == 0 else 1)



# ---------------------------------------------------------------------------
# The cost gate: where the planet's frame goes (a report, not checks;
# Docs/PlanetCost.md).
#
#     godot --path . res://scenes/planet.tscn -- --gate=cost
#
# The play scene as it is played (the system, the generated ship by the spawn,
# the town in bricks), the player at the town's edge. From four views -- the
# town, the open land, the sky, 250 m up -- every suspect is switched off in
# turn and the frame read with it gone: the GPU's own time and the frame's
# parts by FrameClock, flat out (no vsync, no cap: a vsynced iGPU clocks down
# to fill the frame and reads the same whatever it is given). Each row is read
# against a baseline taken just before it, so the heat's drift is out of it.
# Then the town at a 1080p-sized picture, what each _process costs, the frames
# of a walk round the town and of two flights (low and fast: the streaming's
# hitches), and the town's AI and garrison woken. Only trustworthy with the
# editor closed and no other runs.

var _cost_saved := {}
const COST_FRAMES := 150


## `-- --plain`: frames by the wall clock only -- no FrameClock, whose reads of the
## renderer (GPU time, draw counts) make the main thread wait for a renderer on its
## own thread every frame (the --render-thread separate A/B, Docs/PlanetCost.md 10).
var _plain := "--plain" in OS.get_cmdline_user_args()


func _cost_measure(frames := COST_FRAMES) -> Dictionary:
	await host._frames(20)
	if _plain:
		var t0 := Time.get_ticks_usec()
		await host._frames(frames)
		var mean := float(Time.get_ticks_usec() - t0) / 1000.0 / frames
		return {"frame": mean, "gpu": 0.0, "scripts": 0.0, "step": 0.0, "process": 0.0, "draw": 0.0,
				"sync": 0.0, "draws_k": 0.0, "tris_M": 0.0, "sh_draws_k": 0.0, "sh_tris_M": 0.0, "objects": 0}
	var clock := FrameClock.new()
	host.add_child(clock)
	await host._frames(frames)
	var n := maxf(float(clock.frames), 1.0)
	var out := {"frame": clock.all_ms / n}
	for k in ["scripts", "step", "process", "draw", "sync", "gpu", "draws_k", "tris_M", "sh_draws_k", "sh_tris_M"]:
		out[k] = float(clock.all.get(k, 0.0)) / n
	var vp := host.get_viewport().get_viewport_rid()
	out["objects"] = RenderingServer.viewport_get_render_info(vp, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE,
			RenderingServer.VIEWPORT_RENDER_INFO_OBJECTS_IN_FRAME)
	clock.queue_free()
	return out


func _cost_line(label: String, m: Dictionary, base: Dictionary) -> String:
	var d := ""
	if not base.is_empty():
		d = "  dGPU %+6.2f  dframe %+6.2f  dprocess %+5.2f" % [float(m.gpu) - float(base.gpu),
				float(m.frame) - float(base.frame), float(m.process) - float(base.process)]
	return "[cost] %-30s frame %6.2f  gpu %6.2f  draw(cpu) %5.2f  scripts %5.2f  step %5.2f  process %5.2f  | %5.2fk draws %5.2fM tris, shadow %5.2fk draws %5.2fM tris, %d obj%s" % [
			label, float(m.frame), float(m.gpu), float(m.draw), float(m.scripts), float(m.step), float(m.process),
			float(m.draws_k), float(m.tris_M), float(m.sh_draws_k), float(m.sh_tris_M), int(m.objects), d]


## Every GeometryInstance3D (and voxel ground) under `n`.
func _casters(n: Node, out: Array) -> void:
	if n == null or not is_instance_valid(n):
		return
	if n is GeometryInstance3D or n is VoxelLodTerrain:
		out.append(n)
	for c in n.get_children():
		_casters(c, out)


func _shadows_off(roots: Array) -> void:
	var list: Array = []
	for r in roots:
		_casters(r, list)
	for g in list:
		if "cast_shadow" in g:
			_cost_saved[g] = g.cast_shadow
			g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _shadows_back() -> void:
	for g in _cost_saved:
		if is_instance_valid(g):
			g.cast_shadow = _cost_saved[g]
	_cost_saved.clear()


func _hide(nodes: Array) -> void:
	for n in nodes:
		if n != null and is_instance_valid(n):
			_cost_saved[n] = (n as Node3D).visible
			(n as Node3D).visible = false


func _unhide() -> void:
	for n in _cost_saved:
		if is_instance_valid(n):
			(n as Node3D).visible = _cost_saved[n]
	_cost_saved.clear()


func _stop(nodes: Array) -> void:
	for n in nodes:
		if n != null and is_instance_valid(n):
			_cost_saved[n] = (n as Node).process_mode
			(n as Node).process_mode = Node.PROCESS_MODE_DISABLED


func _restart() -> void:
	for n in _cost_saved:
		if is_instance_valid(n):
			(n as Node).process_mode = _cost_saved[n]
	_cost_saved.clear()


func _other_bodies() -> Array:
	var out: Array = []
	if host.system == null:
		return out
	for b in host.system.bodies:
		if b != host.planet and b.look != null:
			out.append(b.look)
		if b != host.planet and b.ring != null:
			out.append(b.ring)
	if host.system.star != null:
		out.append(host.system.star)
	if host.system.belt != null:
		out.append(host.system.belt)
	for s in host.system.stations:
		out.append(s)
	return out


func _brick_nodes() -> Array:
	var out: Array = []
	for st in host.buildings.sites:
		if st.brick_node != null:
			out.append(st.brick_node)
	return out


func _shell_nodes() -> Array:
	var out: Array = []
	for st in host.buildings.sites:
		if st.shell != null:
			out.append(st.shell)
		if st.shell_look != null:
			out.append(st.shell_look)
	out.append(host.buildings.far)
	out.append(host.buildings.beacons)
	return out


func _occluder_nodes() -> Array:
	var out: Array = []
	for st in host.buildings.sites:
		if st.occluder != null:
			out.append(st.occluder)
	return out


func _cost_toggles(full: bool) -> Array:
	var vp := host.get_viewport()
	var sky: Sky = host.env.sky
	var t: Array = []
	t.append(["sun shadows off", func(): host.sun.shadow_enabled = false, func(): host.sun.shadow_enabled = true])
	if full:
		t.append(["sun shadow 400 -> 150 m", func(): host.sun.directional_shadow_max_distance = 150.0,
				func(): host.sun.directional_shadow_max_distance = 400.0])
		t.append(["sun shadow 4 -> 2 splits", func(): host.sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS,
				func(): host.sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS])
		t.append(["terrain casts no shadow", func(): _shadows_off([host.planet.terrain]), _shadows_back])
		t.append(["trees cast no shadow", func(): _shadows_off([host.trees]), _shadows_back])
		t.append(["buildings cast no shadow", func(): _shadows_off([host.buildings]), _shadows_back])
	t.append(["sky not set each frame", func(): host.sky_hold = true, func(): host.sky_hold = false])
	t.append(["sky radiance 256 -> 32", func(): sky.radiance_size = Sky.RADIANCE_SIZE_32,
			func(): sky.radiance_size = Sky.RADIANCE_SIZE_256])
	t.append(["clouds hidden", func(): _hide([host.clouds]), _unhide])
	t.append(["atmosphere shell hidden", func(): _hide([host.planet.atmosphere]), _unhide])
	t.append(["sea hidden", func(): _hide([host.planet.ocean]), _unhide])
	t.append(["other planets+star hidden", func(): _hide(_other_bodies()), _unhide])
	t.append(["terrain hidden", func(): _hide([host.planet.terrain]), _unhide])
	t.append(["trees hidden", func(): _hide([host.trees]), _unhide])
	t.append(["brick buildings hidden", func(): _hide(_brick_nodes()), _unhide])
	t.append(["shells + far boxes hidden", func(): _hide(_shell_nodes()), _unhide])
	t.append(["ship hidden", func(): _hide([host.ship]), _unhide])
	t.append(["occluders off", func():
			host.buildings.occluders_on = false
			_hide(_occluder_nodes()),
			func():
			_unhide()
			host.buildings.occluders_on = true])
	if full:
		var scale0 := vp.scaling_3d_scale
		t.append(["render scale -> 0.5", func(): vp.scaling_3d_scale = 0.5, func(): vp.scaling_3d_scale = scale0])
		t.append(["SSAO+SSIL on (Options)", func(): LightRig.set_gi(LightRig.GI_SCREEN), func(): LightRig.set_gi(LightRig.GI_OFF)])
		# What each node's _process costs the main thread (the "process" part).
		t.append(["process off: trees", func(): _stop([host.trees]), _restart])
		t.append(["process off: buildings", func(): _stop([host.buildings]), _restart])
		t.append(["process off: star system", func(): _stop([host.system]), _restart])
		t.append(["process off: voxel ground", func(): _stop([host.planet.terrain]), _restart])
		t.append(["process off: clouds", func(): _stop([host.clouds]), _restart])
		t.append(["process off: planet body", func(): _stop([host.planet]), _restart])
		t.append(["process off: ship", func(): _stop([host.ship]), _restart])
	return t


func _cost_view(view_name: String, full: bool) -> void:
	print("[cost] --- view: %s ---" % view_name)
	var first := {}
	for row in _cost_toggles(full):
		var base := await _cost_measure()
		if first.is_empty():
			first = base
			print(_cost_line("baseline", base, {}))
		(row[1] as Callable).call()
		var m := await _cost_measure()
		(row[2] as Callable).call()
		print(_cost_line(row[0], m, base))


## The town at a bigger picture: render scale 1.5 on the 1280 x 720 window is
## 1920 x 1080 drawn (the Legion Go's 2560 x 1600 at its 0.75 default is 1920 x 1200).
func _cost_big() -> void:
	var vp := host.get_viewport()
	var scale0 := vp.scaling_3d_scale
	var mode0 := vp.scaling_3d_mode
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	vp.scaling_3d_scale = 1.5
	print("[cost] --- view: town at 1920x1080 drawn ---")
	var rows: Array = [
		["sun shadows off", func(): host.sun.shadow_enabled = false, func(): host.sun.shadow_enabled = true],
		["sky not set each frame", func(): host.sky_hold = true, func(): host.sky_hold = false],
		["clouds hidden", func(): _hide([host.clouds]), _unhide],
		["atmosphere shell hidden", func(): _hide([host.planet.atmosphere]), _unhide],
		["terrain hidden", func(): _hide([host.planet.terrain]), _unhide],
		["brick buildings hidden", func(): _hide(_brick_nodes()), _unhide],
		["SSAO+SSIL on (Options)", func(): LightRig.set_gi(LightRig.GI_SCREEN), func(): LightRig.set_gi(LightRig.GI_OFF)],
	]
	var first := true
	for row in rows:
		var base := await _cost_measure()
		if first:
			print(_cost_line("baseline (1080p)", base, {}))
			first = false
		(row[1] as Callable).call()
		var m := await _cost_measure()
		(row[2] as Callable).call()
		print(_cost_line(row[0], m, base))
	vp.scaling_3d_scale = scale0
	vp.scaling_3d_mode = mode0


## The walker carried along `path_fn(s)` (s seconds in, a world point) for
## `seconds`, looking along its way and `pitch` down; the frames by the clock.
func _cost_trip(what: String, seconds: float, path_fn: Callable, pitch: float) -> void:
	var clock: FrameClock = null if _plain else FrameClock.new()
	if clock != null:
		host.add_child(clock)
	var frame_ms: Array[float] = []
	var shifts0 := PlanetFrame.shifts
	var t0 := Time.get_ticks_usec()
	var last := path_fn.call(0.0) as Vector3
	var over40 := 0
	var last_us := t0
	host.buildings.brick_worst_us = 0
	host.buildings.process_worst_us = 0
	host.trees.process_worst_us = 0
	host.process_worst_us = 0
	ImpostorLod.worst_apply_us = 0
	ImpostorLod.worst_chunk_us = 0
	if host.system != null:
		host.system.process_worst_us = 0
	while true:
		await host.get_tree().process_frame
		var now := Time.get_ticks_usec()
		if now - last_us > 40000:
			over40 += 1
		frame_ms.append(float(now - last_us) / 1000.0)
		last_us = now
		var s := float(now - t0) / 1.0e6
		if s > seconds:
			break
		var p := path_fn.call(s) as Vector3
		var up := Gravity.up_at(p)
		var along := p - last
		along = along - up * along.dot(up)
		if along.length() > 0.001:
			host.walker.global_transform = Transform3D(Basis.looking_at(along.normalized(), up), p)
			host.walker.pitch = pitch
			host.walker.reset_physics_interpolation()
		last = p
	var lines: Array[String] = []
	if clock != null:
		lines = clock.report_lines()
	if not frame_ms.is_empty():
		var sorted := frame_ms.duplicate()
		sorted.sort()
		var sum := 0.0
		for f in frame_ms:
			sum += f
		lines.append("frames by the wall clock: %d, mean %.2f ms, 99th %.1f, worst %.1f, over 33 ms %d" % [
				frame_ms.size(), sum / frame_ms.size(), sorted[int(sorted.size() * 0.99)], sorted[-1],
				frame_ms.filter(func(f: float) -> bool: return f > 33.3).size()])
	print("[cost] --- %s: %d frames over 40 ms, %d origin shift(s), worst brick step %.1f ms (%s), trees' last build %.1f ms ---" % [
			what, over40, PlanetFrame.shifts - shifts0, host.buildings.brick_worst_us / 1000.0, host.buildings.brick_worst_what, host.trees.last_build_us / 1000.0])
	print("[cost]   worst _process: buildings %.1f ms (%s), trees %.1f ms %s; scene %.1f ms, system %.1f ms; a square refilled at worst %.1f ms (made %.1f)" % [
			host.buildings.process_worst_us / 1000.0, host.buildings.process_worst_what,
			host.trees.process_worst_us / 1000.0, host.trees.process_worst_what,
			host.process_worst_us / 1000.0, host.system.process_worst_us / 1000.0 if host.system != null else 0.0,
			ImpostorLod.worst_apply_us / 1000.0, ImpostorLod.worst_chunk_us / 1000.0])
	for l in lines:
		print("[cost]   " + l)
	if clock != null:
		clock.queue_free()


## What is in the tree to draw: visible GeometryInstance3D nodes by where they
## hang (the host's child, and its child), with MultiMesh instances counted.
func _census() -> Dictionary:
	var out := {}
	var stack: Array = [host]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for ch in n.get_children():
			stack.append(ch)
		var g := n as GeometryInstance3D
		if g == null or not g.is_visible_in_tree():
			continue
		var path := String(host.get_path_to(g)).split("/")
		var key := "/".join(path.slice(0, mini(2, path.size() - 1))) if path.size() > 1 else path[0]
		var e: Array = out.get(key, [0, 0])
		e[0] += 1
		var mmi := g as MultiMeshInstance3D
		if mmi != null and mmi.multimesh != null:
			e[1] += mmi.multimesh.visible_instance_count if mmi.multimesh.visible_instance_count >= 0 else mmi.multimesh.instance_count
		out[key] = e
	return out


func _census_diff(a: Dictionary, b: Dictionary) -> void:
	var keys := {}
	for k in a:
		keys[k] = true
	for k in b:
		keys[k] = true
	var rows: Array = []
	for k in keys:
		var x: Array = a.get(k, [0, 0])
		var y: Array = b.get(k, [0, 0])
		if x[0] != y[0] or absi(int(x[1]) - int(y[1])) > 50:
			rows.append([int(y[0]) - int(x[0]), k, x, y])
	rows.sort_custom(func(p: Array, q: Array) -> bool: return absi(p[0]) > absi(q[0]))
	print("[cost] visible nodes before -> after the trips (nodes, instances), the biggest changes:")
	for r in rows.slice(0, 15):
		print("[cost]   %+5d  %-50s %s -> %s" % [r[0], r[1], r[2], r[3]])


## The player's spot: 88 m from the town's middle (its edge at 6 x 6), or just
## out of a bigger town's (`-- --town-rows=N`).
func _cost_edge() -> float:
	return 88.0 if host.town_rows == 6 else (host.town_rows - 1) * 15.0 + 28.0


func _run_cost_gate() -> void:
	var t0 := Time.get_ticks_msec()
	while host.pawn == null and Time.get_ticks_msec() - t0 < 60000:
		await host._frames(1)
	var town: Vector3 = host.town_dirs[0]
	var p_feet := _surface(host._round_dir(town, host.spawn_dir, _cost_edge()))
	host.pawn.place(p_feet + Gravity.up_at(p_feet) * 0.3)
	t0 = Time.get_ticks_msec()
	while host._ground_hit(p_feet) == Vector3.INF and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	# The town's buildings in bricks, the trees filled round, then 3 s more.
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 40000:
		await host._frames(10)
		var all_in := true
		for st in host.buildings.sites:
			if not st.landmark and not st.bricked and host.cam.global_position.distance_to(
					host.planet.global_position + st.frame.origin) < PlanetBuildings.BRICK_M - 10.0:
				all_in = false
		if _over_ground(host.pawn.feet()) < -0.5:
			host.pawn.place(p_feet + Gravity.up_at(p_feet) * 0.3)
		if all_in and Time.get_ticks_msec() - t0 > 8000:
			break
	await host._frames(90)
	var settings := host.get_node_or_null(^"/root/MenuSettings")
	if settings != null:
		settings.set_value(&"vsync", 0, false)
		settings.set_value(&"max_fps", 0, false)
	var vp := host.get_viewport()
	var size := vp.get_visible_rect().size
	print("[cost] planet scene, %dx%d at render scale %.2f (mode %d), msaa %d, fxaa %s, taa %s; GI %d" % [
			int(size.x), int(size.y), vp.scaling_3d_scale, vp.scaling_3d_mode, vp.msaa_3d,
			vp.screen_space_aa != Viewport.SCREEN_SPACE_AA_DISABLED, vp.use_taa, LightRig.gi_level])
	var bricks := 0
	for st in host.buildings.sites:
		if st.bricked and st.chunk >= 0:
			bricks += host.buildings.bricks.get_alive_block_count(st.chunk)
	print("[cost] bricked %d buildings (%d bricks), %d near, %d far; %d trees, view %d m, %d bodies, bricks drawn to %.0f m" % [
			host.buildings.bricked_count, bricks, host.buildings.near_count, host.buildings.far_count, host.trees.tree_count,
			host.walker.viewer.view_distance, host.system.bodies.size() if host.system != null else 0, PlanetBuildings.BRICK_DRAW_M])
	# A camera of our own at the pawn's eye: the pawn's stays where it is.
	var c := Camera3D.new()
	c.fov = host.cam.fov
	c.near = host.cam.near
	c.far = host.cam.far
	host.add_child(c)
	var eye := host.cam.global_position
	var up := Gravity.up_at(eye)
	var centre: Vector3 = host.planet.global_position + host.data.surface_point(town)
	var to_town := centre - eye
	to_town = (to_town - up * to_town.dot(up)).normalized()
	var side := to_town.cross(up).normalized()
	var views := [
		["town (88 m from its middle, facing it)", eye, eye + to_town * 50.0 - up * 2.0, true],
		["open land (back to the town)", eye, eye - to_town * 50.0 - up * 1.0, false],
		["sky (50 deg up)", eye, eye + side * 30.0 + up * 36.0, false],
		["250 m up, looking down at the town", eye + up * 250.0 - to_town * 150.0, centre, false],
	]
	# `-- --quick`: the town's baseline and the trips only (the views' rows skipped).
	var quick := "--quick" in OS.get_cmdline_user_args()
	for v in views:
		if quick:
			break
		c.current = true
		c.look_at_from_position(v[1], v[2], up)
		await _cost_view(v[0], v[3])
	c.current = true
	c.look_at_from_position(eye, eye + to_town * 50.0 - up * 2.0, up)
	if quick:
		print(_cost_line("town baseline", await _cost_measure(), {}))
		# The occluders on and off, twice in turn, from the town's edge and
		# from a street in it (looking along the town, where most is behind).
		var spots := [["edge", eye, eye + to_town * 50.0 - up * 2.0],
				["along the town", eye + to_town * 30.0 + up * 0.0, eye + to_town * 30.0 + side * 60.0]]
		for sp in spots:
			c.look_at_from_position(sp[1], sp[2], up)
			for k in 2:
				var on := await _cost_measure()
				host.buildings.occluders_on = false
				_hide(_occluder_nodes())
				var off := await _cost_measure()
				_unhide()
				host.buildings.occluders_on = true
				print(_cost_line("occluders on (%s)" % sp[0], on, {}))
				print(_cost_line("occluders off (%s)" % sp[0], off, on))
		c.look_at_from_position(eye, eye + to_town * 50.0 - up * 2.0, up)
	# Pictures of the bricks as they are drawn: the town, a wall 8 m off (its
	# windows), a roof from 6 m over it (its studs).
	await _shot("planet_cost_town")
	var near_i := -1
	var near_d := INF
	for i in host.buildings.sites.size():
		var st: PlanetBuildings.Site = host.buildings.sites[i]
		if st.bricked and st.brick_node != null:
			var d := eye.distance_to(host.planet.global_position + st.frame.origin)
			if d < near_d:
				near_d = d
				near_i = i
	if near_i >= 0:
		var st: PlanetBuildings.Site = host.buildings.sites[near_i]
		var stud := BrickWorld.get_stud_metres()
		var fx := host.planet.global_transform * st.frame
		var w := st.fx * stud
		c.look_at_from_position(fx * Vector3(w * 0.5, 2.5, -8.0), fx * Vector3(w * 0.5, 4.5, 0.0), fx.basis.y.normalized())
		await host._frames(30)
		await _shot("planet_cost_wall")
		c.look_at_from_position(fx * Vector3(w * 0.5, st.height + 6.0, -4.0),
				fx * Vector3(w * 0.5, st.height, st.fz * stud * 0.5), fx.basis.y.normalized())
		await host._frames(30)
		await _shot("planet_cost_roof")
		c.look_at_from_position(eye, eye + to_town * 50.0 - up * 2.0, up)
	else:
		await _cost_big()
	host.cam.current = true
	c.queue_free()
	# What is drawn before the trips, from the player's own camera, and what
	# is in the tree to draw (Docs/PlanetCost.md 2.4: 271 objects before the
	# flights, 977 after).
	print(_cost_line("player's view before the trips", await _cost_measure(), {}))
	var census0 := _census()
	var face0 := -host.cam.global_transform.basis.z
	# Trips: the walker carried, the pawn's camera on it (as flying is played).
	host._set_on_foot(false)
	host.walker.frozen = true
	await host._frames(30)
	var pc: Vector3 = host.planet.global_position
	var r_town := host.data.radius
	var town_l := town
	var start_l := (host.data.surface_point(host._round_dir(town, host.spawn_dir, _cost_edge()))).normalized()
	# Walking pace round the town's edge, 88 m out, 1.7 m up: 30 s.
	var walk := func(s: float) -> Vector3:
		var d := start_l.rotated(town_l, s * 6.0 / _cost_edge())
		var g := host.planet.global_position + host.data.surface_point(d)
		return g + d * 1.7
	await _cost_trip("walking round the town (6 m/s, 30 s)", 30.0, walk, -0.05)
	# Low and quick over the town and on: 40 m/s, 25 m up, 25 s.
	var head := (host.planet.global_position + host.data.surface_point(town) - (host.planet.global_position + host.data.surface_point(start_l)))
	var axis := start_l.cross(head.normalized()).normalized()
	var low := func(s: float) -> Vector3:
		var d := start_l.rotated(axis, s * 40.0 / r_town)
		return host.planet.global_position + host.data.surface_point(d) + d * 25.0
	await _cost_trip("flying low (40 m/s, 25 m up, 25 s)", 25.0, low, -0.15)
	# Fast and high: 300 m/s, 200 m up, 15 s (4.5 km: an origin shift, new ground).
	var high := func(s: float) -> Vector3:
		var d := start_l.rotated(axis, (1000.0 + s * 300.0) / r_town)
		return host.planet.global_position + host.data.surface_point(d) + d * 200.0
	await _cost_trip("flying fast (300 m/s, 200 m up, 15 s)", 15.0, high, -0.3)
	# Back on foot by the town: the soldiers.
	var back := _surface(host._round_dir(town, host.spawn_dir, _cost_edge()))
	host.walker.frozen = false
	host._set_on_foot(true, back)
	t0 = Time.get_ticks_msec()
	while host._ground_hit(back) == Vector3.INF and Time.get_ticks_msec() - t0 < 30000:
		await host._frames(1)
	await host._frames(240)
	# Facing as before the trips: the same picture, so the rows compare.
	host._face(face0)
	await host._frames(30)
	print(_cost_line("player's view after the trips", await _cost_measure(), {}))
	_census_diff(census0, _census())
	if host.ai == null:
		var hitches0 := host._hitches.size()
		var t_ai := Time.get_ticks_usec()
		host.setup_ai(town)
		var ai_ms := float(Time.get_ticks_usec() - t_ai) / 1000.0
		await host._frames(60)
		print("[cost] the AI woke in %.1f ms on the main thread; frames over 40 ms since: %s" % [
				ai_ms, host._hitches.slice(hitches0)])
	var quiet := await _cost_measure(180)
	print(_cost_line("player's view, AI, no garrison", quiet, {}))
	host._home_garrison()
	await host._frames(300)
	var g: PlanetGarrison = host.garrisons.get(host.planet)
	var fight := await _cost_measure(240)
	print(_cost_line("with the garrison up", fight, quiet))
	print("[cost] garrison: %s" % (g.status() if g != null else "none"))
	print("[cost] whole run: worst frame %.1f ms; over 40 ms: %s" % [host._worst_ms, host._hitches])
	if settings != null:
		settings.set_value(&"vsync", settings.default_of(&"vsync"), false)
		settings.set_value(&"max_fps", settings.default_of(&"max_fps"), false)
	print("[planet] cost gate done")
	host.get_tree().quit(0)


# ---------------------------------------------------------------------------
# The load gate: what the planet scene's load costs, part by part (a report;
# Docs/PlanetCost.md 8).
#
#     godot --path . res://scenes/planet.tscn -- --gate=load
#
# The scene as played (system, ship, AI regions started). _ready's parts as
# PlanetScene._lap timed them; then every frame by the clock from the first
# to 3 s after the player stands: the slow ones by part, the trees' and the
# buildings' worst _process by part, when the trees' cards were baked and when
# the player was let go. Windowed: the cards need a renderer.

## How long after the player stands the load gate goes on watching.
const LOAD_WATCH_MS := 12000

func _run_load_gate() -> void:
	var t_ready := Time.get_ticks_msec()
	var clock := FrameClock.new()
	host.add_child(clock)
	host.trees.process_worst_us = 0
	host.buildings.process_worst_us = 0
	host.process_worst_us = 0
	var first_frame := -1
	var baked_at := -1
	var spawned_at := -1
	var frames := 0
	var long: Array = []
	var last := Time.get_ticks_usec()
	while Time.get_ticks_msec() - t_ready < 90000:
		await host.get_tree().process_frame
		frames += 1
		var now := Time.get_ticks_usec()
		var ms := float(now - last) / 1000.0
		last = now
		if first_frame < 0:
			first_frame = Time.get_ticks_msec() - t_ready
		if ms > 40.0 and long.size() < 40:
			long.append([snappedf(ms, 0.1), frames, "spawned" if spawned_at >= 0 else ("cards" if baked_at < 0 else "ground")])
		if ms > 60.0 and spawned_at >= 0:
			print("[load] long frame %d at +%d ms: %.1f ms" % [frames, Time.get_ticks_msec() - t_ready - spawned_at, ms])
		if baked_at < 0 and host.trees.prebaked:
			baked_at = Time.get_ticks_msec() - t_ready
		if spawned_at < 0 and host.pawn != null:
			spawned_at = Time.get_ticks_msec() - t_ready
			# `-- --ship-off`: the parked ship's processing stopped (an A/B).
			if "--ship-off" in OS.get_cmdline_user_args() and host.ship != null:
				host.ship.process_mode = Node.PROCESS_MODE_DISABLED
		if spawned_at >= 0 and Time.get_ticks_msec() - t_ready > spawned_at + LOAD_WATCH_MS:
			break
	var total := 0.0
	for k in host.load_parts:
		if k != "engine up to the scene":
			total += float(host.load_parts[k])
	print("[load] engine up to the scene's _ready: %.0f ms; _ready: %.0f ms" % [
			float(host.load_parts.get("engine up to the scene", 0.0)), total])
	for k in host.load_parts:
		if k != "engine up to the scene":
			print("[load]   %-32s %7.1f ms" % [k, float(host.load_parts[k])])
	print("[load] after _ready: first frame %d ms, the trees' cards baked %d ms, the player let go %d ms; %d frames" % [
			first_frame, baked_at, spawned_at, frames])
	print("[load] frames over 40 ms (ms, frame, phase): %s" % [long])
	print("[load] worst _process: trees %.1f ms %s; buildings %.1f ms (%s); scene %.1f ms %s" % [
			host.trees.process_worst_us / 1000.0, host.trees.process_worst_what,
			host.buildings.process_worst_us / 1000.0, host.buildings.process_worst_what,
			host.process_worst_us / 1000.0, host.process_worst_what])
	# First use against second (shaders and the like made on first use): the gun
	# fired 0.3 s at the ground ahead twice, a building blasted twice.
	if host.gun != null and "--first-use" in OS.get_cmdline_user_args():
		var worst_of := func(work: Callable, frames_n: int) -> float:
			var w := 0.0
			var fc := FrameClock.new()
			host.add_child(fc)
			await host.get_tree().process_frame
			var t := Time.get_ticks_usec()
			work.call()
			for k in frames_n:
				await host.get_tree().process_frame
				var now := Time.get_ticks_usec()
				w = maxf(w, float(now - t) / 1000.0)
				t = now
			var ws: Array = fc.slow.worst
			if not ws.is_empty():
				var parts: Dictionary = ws[0][1]
				print("[load]   its worst frame %.1f ms: process %.1f, draw %.1f, scripts %.1f, step %.1f, sync %.1f" % [
						ws[0][0], parts.process, parts.draw, parts.scripts, parts.step, parts.sync])
			fc.queue_free()
			return w
		var fire := func() -> void:
			host.gun.set_trigger(true)
			await host.get_tree().create_timer(0.3).timeout
			host.gun.set_trigger(false)
		var shots: Array = []
		for k in 2:
			shots.append(await worst_of.call(func() -> void:
					host.gun.set_trigger(true)
					host.get_tree().create_timer(0.3).timeout.connect(func() -> void: host.gun.set_trigger(false)), 30))
			await host.get_tree().create_timer(1.5).timeout
		var blasts: Array = []
		var bi := -1
		for i in host.buildings.sites.size():
			if bi < 0 and host.buildings.sites[i].bricked:
				bi = i
		if bi >= 0:
			var st: PlanetBuildings.Site = host.buildings.sites[bi]
			for k in 2:
				var at := host.planet.global_transform * (st.frame * Vector3(st.fx * 0.2 + k * 3.0, 2.0 + k * 3.0, 0.2))
				blasts.append(await worst_of.call(func() -> void:
						host._structure_hit(at, Vector3.ZERO, {"blast": true, "radius": 2.0, "hp": 0}), 30))
				await host.get_tree().create_timer(1.5).timeout
		print("[load] first use: firing worst frame %s ms (first, second); a blast %s ms" % [shots, blasts])
	if host.ship != null:
		print("[load] the ship: water step worst %.1f ms, drawn worst %.1f ms (%d draws)" % [
				host.ship.water_step_us / 1000.0, host.ship.water_draw_us / 1000.0, host.ship._water_draws])
		print("[load] the ship's own _process at worst %.1f ms (%s); its children: %s" % [
				host.ship.process_worst_us / 1000.0, host.ship.process_worst_what,
				host.ship.get_children().map(func(n: Node) -> String: return "%s:%s" % [n.name, n.get_class()])])
	for l in clock.report_lines():
		print("[load]   " + l)
	host.get_tree().quit(0)
