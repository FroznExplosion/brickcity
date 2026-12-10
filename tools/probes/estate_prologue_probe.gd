extends SceneTree

## The prologue (Docs/EstateStory.md 4, PrologueScene) as a host and a friend:
## two PrologueScenes in one process, each in its own world, wired by
## EstateNet's loopback, walked through every stage with the stages' lengths
## shortened. Headless.
##
##     godot --headless --path . --script res://tools/probes/estate_prologue_probe.gd
##
## What each check is for:
##   roles     the players take the roles in order (host the husband, the
##             friend the wife); the two roles nobody plays are figures, on
##             both machines; by the fire nobody walks.
##   storm     the timed stages move on by themselves; the mug is down, the
##             lights out, on both machines.
##   cellar    control; the cellar door opens; nobody can fire or beam yet.
##   ghost     a player at the portal room's door: the ghost walks in.
##   gear      E at the rack gives the gear (the friend's E is a request the
##             host judges); every player with it starts the fight.
##   fight     the Seal (the console) on the portal, the defense with the
##             prologue's two rounds, the two wrecked towers (worn) on both
##             machines; E at the pile gives bricks; looking at a tower (its
##             body, not only its foot) finds it for H, and H mends it.
##   grab      the Seal full does NOT win (no WON act, no payout): the portal
##             grabs instead, the stand is over.
##   end       near the portal: the pull, then black and the end (the
##             flashback over); same stage on both machines.

var _pass := 0
var _fail := 0


func _ok(what: String, cond: bool, detail := "") -> void:
	if cond:
		_pass += 1
		print("  ok   ", what)
	else:
		_fail += 1
		print("  FAIL ", what, ("  -- " + detail) if detail != "" else "")


func _until(cond: Callable, frames: int) -> bool:
	for i in frames:
		if cond.call():
			return true
		await physics_frame
	return bool(cond.call())


func _machine(net: EstateNet) -> PrologueScene:
	var vp := SubViewport.new()
	vp.own_world_3d = true
	vp.size = Vector2i(320, 180)
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	root.add_child(vp)
	var s: PrologueScene = (load("res://scenes/estate/prologue.tscn") as PackedScene).instantiate()
	s.net = net
	s.scripted = true
	for k in s.timed:
		s.timed[k] = 0.3
	s.timed["gear"] = 30.0      # the gear stage must end by the players, not the clock
	vp.add_child(s)
	for c in s.pawn.health.layer_configs:
		c.max_value = 5000.0
	s.pawn.health.reset()
	return s


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	print("[estate-prologue] a host and a friend")
	var hn := EstateNet.new()
	var host := _machine(hn)
	var cn := EstateNet.new()
	EstateNet.loopback(hn, cn, EstateLoopLink.Wire.new(1, 2, 0.0, 5))
	var client := _machine(cn)
	for s in [host, client]:
		s.timed["fire"] = 1.0      # time for the friend to join by the fire

	# --- roles ---
	var cast_ok := await _until(func() -> bool:
		return client.stage() == "fire" and host.cast().size() == 2 and client.cast().size() == 2, 120)
	_ok("roles: both machines by the fire with two players", cast_ok,
			"host %s %s, client %s %s" % [host.stage(), host.cast(), client.stage(), client.cast()])
	_ok("roles: host is the husband, the friend the wife (%s, %s)" % [
			host.role_name(host.role_of(host.my_pid)), client.role_name(client.role_of(client.my_pid))],
			host.role_of(host.my_pid) == 0 and client.role_of(client.my_pid) == 1)
	_ok("roles: the two friends nobody plays are figures on both machines",
			host._npcs.keys() == [2, 3] and client._npcs.keys() == [2, 3])
	_ok("roles: by the fire nobody walks", host.pawn.speed_mult == 0.0
			and MissionScene._flat(host.pawn.body.global_position, PrologueScene.SLOTS[0]) < 0.6,
			"speed %.2f at %s" % [host.pawn.speed_mult, host.pawn.body.global_position])

	# --- storm, cellar ---
	var to_cellar := await _until(func() -> bool:
		return host.stage() == "cellar" and client.stage() == "cellar", 240)
	_ok("storm: the timed stages move on (%s)" % ", ".join(host.shown), to_cellar
			and host.shown.slice(0, 3) == ["fire", "storm", "cellar"])
	_ok("storm: the mug is down, the lights out, on both", not host._mug.visible and host._spill.visible
			and not client._mug.visible
			and (host.house.lights["foyer"][0] as OmniLight3D).light_energy < 0.1)
	var opened := await _until(func() -> bool:
		return not host.door_shut("cellar") and not client.door_shut("cellar"), 60)
	_ok("cellar: the cellar door opens on both", opened)
	host.pawn.body.global_position = MissionHouse.PORTAL_DOOR + Vector3(4.0, 0.05, 0.0)
	await _until(func() -> bool: return false, 5)
	_ok("cellar: control, but no gun and no beam yet", host.pawn.speed_mult > 0.0
			and not host._armed() and host.player.hold_fire)

	# --- ghost, gear ---
	host.pawn.place(MissionHouse.PORTAL_DOOR + Vector3(-1.0, 0.05, 0.0))
	var ghost := await _until(func() -> bool: return client.stage() == "ghost" or client.stage() == "gear", 120)
	_ok("ghost: at the portal room's door the ghost walks in", ghost and "ghost" in host.shown)
	await _until(func() -> bool: return host.stage() == "gear", 120)
	host.pawn.place(PrologueScene.GEAR_AT + Vector3(0.5, 0.05, 0.0))
	await _until(func() -> bool: return false, 3)
	_ok("gear: E at the rack gives the host the gear", host.interact(host.my_pid) and host.has_gear(host.my_pid))
	_ok("gear: the fight waits for every player", host.stage() == "gear")
	client.pawn.place(PrologueScene.GEAR_AT + Vector3(-0.5, 0.05, 0.0))
	var near := await _until(func() -> bool:
		var b := host.body_of(client.my_pid)
		return b != null and MissionScene._flat(b.global_position, PrologueScene.GEAR_AT) < StoryScene.REACH, 240)
	client.press_interact()
	var fight := await _until(func() -> bool:
		return client.has_gear(client.my_pid) and host.stage() == "fight" and client.stage() == "fight", 240)
	_ok("gear: the friend's E (a request) gives them theirs; the fight starts", near and fight
			and client._armed())

	# --- fight ---
	var s := host.director.state
	_ok("fight: the Seal on the portal, the defense with two rounds, a stand running",
			host.director.act() == MissionState.Act.DEFENSE and bool(s.seal.on_portal)
			and int(s.stand.get("rounds", 0)) == 2 and host.stand.is_running(), str(s.stand))
	var towers: Array = host.stand.field.blockers().filter(func(t) -> bool: return is_instance_valid(t))
	_ok("fight: two wrecked towers (%s)" % ", ".join(towers.map(func(t) -> String:
			return "%d%%" % roundi((t as TDDamageable).health_fraction() * 100.0))),
			towers.size() == 2 and towers.all(func(t) -> bool: return (t as TDDamageable).health_fraction() < 0.5))
	var drawn := await _until(func() -> bool: return client.stand.field.blockers().size() == 2, 120)
	_ok("fight: the friend sees the two towers", drawn)
	host.pawn.place(PrologueScene.PILE_AT + Vector3(0.5, 0.05, 0.0))
	await _until(func() -> bool: return false, 3)
	var before := host.wallets.get_value(host.my_pid, host.wallets.bricks_field())
	host.interact(host.my_pid)
	var after := host.wallets.get_value(host.my_pid, host.wallets.bricks_field())
	_ok("fight: E at the pile gives bricks (%d -> %d)" % [roundi(before), roundi(after)],
			after > before)
	host.wallets.add(host.my_pid, host.wallets.bricks_field(), 500.0)
	var t0 := towers[0] as TDDamageable
	# H finds the tower the player looks at, body or foot (by the floor alone,
	# looking at its body found nothing: the play test of 2026-12-09).
	host.pawn.place(t0.global_position + Vector3(0.0, 0.05, 4.0))
	await _until(func() -> bool: return false, 3)
	var seen := []
	for h in [0.2, 0.9, 1.6, 2.3]:
		host.cam.global_transform = host.cam.global_transform.looking_at(t0.global_position + Vector3(0.0, h, 0.0))
		seen.append(host.aimed_tower() == t0)
	_ok("fight: looking at a wrecked tower, foot to top, finds it (%s); the HUD says so" % str(seen),
			not false in seen and host.tower_hint().contains("[H]"))
	host.cam.global_transform = host.cam.global_transform.looking_at(t0.global_position + Vector3(6.0, 1.0, 0.0))
	_ok("fight: looking away finds none", host.aimed_tower() == null)
	var mended := host.repair_for(host.my_pid, String(t0.get_meta(&"tower_id", "")))
	await _until(func() -> bool: return false, 3)
	_ok("fight: H mends a wrecked tower (%d%%)" % roundi(t0.health_fraction() * 100.0),
			mended and is_instance_valid(t0) and t0.health_fraction() > 0.99)

	# --- grab ---
	host.pawn.place(PrologueScene.PILE_AT + Vector3(0.5, 0.05, 0.0))      # away from the portal
	await _until(func() -> bool: return false, 3)
	host.director.apply({"do": "seal", "charge": 1.0})
	var grab := await _until(func() -> bool: return host.stage() == "grab" and client.stage() == "grab", 120)
	_ok("grab: the Seal full does not win, the portal grabs instead", grab
			and host.director.act() == MissionState.Act.DEFENSE and not bool(host.director.state.paid)
			and not host.stand.is_running(), "stage %s/%s act %d charge %s paid %s running %s checkpoint %s" % [
			host.stage(), client.stage(), host.director.act(), host.director.state.seal.charge,
			host.director.state.paid, host.stand.is_running(), host.director.state.checkpoint])

	# --- end ---
	var done := [false]
	host.finished.connect(func() -> void: done[0] = true)
	host.pawn.place(MissionHouse.PORTAL + Vector3(3.0, 0.05, 0.0))
	var pulled := await _until(func() -> bool: return host.stage() == "pull", 120)
	_ok("end: near the portal, the pull", pulled)
	var ended := await _until(func() -> bool: return done[0], 300)
	_ok("end: black, then the end; the flashback over", ended and host.ended
			and host.stage() == "gone" and not host.wallets.in_flashback())
	await _until(func() -> bool: return client.stage() == "gone", 60)
	_ok("end: the same stages on both machines (%s / %s)" % [", ".join(host.shown), ", ".join(client.shown)],
			host.shown == client.shown)

	print("[estate-prologue] %d ok, %d FAIL" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
