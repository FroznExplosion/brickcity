extends SceneTree

## The robbers' intro (Docs/EstateStory.md 5, 5.1; RobbersScene) as a host
## and a friend: two RobbersScenes in one process, each in its own world,
## wired by EstateNet's loopback, walked through every stage with the timed
## stages shortened. Headless.
##
##     godot --headless --path . --script res://tools/probes/estate_robbers_probe.gd
##
## What each check is for:
##   cuts      black, the fence hop and the break-in play by themselves on the
##             shared camera, one robber figure per player, nobody walking.
##   loot      control in the portal room; the gear taken is copper and dust
##             (no gun, no beam); loot taken on the host is gone on the
##             friend's screen; the way up waits for every player's gear.
##   trapped   the front door is barred on both machines (rusted shut); at it,
##             the story says so.
##   watch     E at the side table takes the watch (gone on both screens).
##   catch     the watch wakes the husband: the gear works now, on both
##             machines; one possessed chair to put down, made on both; put
##             down, the husband explains.
##   end       black, then the end (the flashback over); the same stages on
##             both machines.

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


func _wait(frames: int) -> void:
	for i in frames:
		await physics_frame


func _machine(net: EstateNet) -> RobbersScene:
	var vp := SubViewport.new()
	vp.own_world_3d = true
	vp.size = Vector2i(320, 180)
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	root.add_child(vp)
	var s: RobbersScene = (load("res://scenes/estate/robbers.tscn") as PackedScene).instantiate()
	s.net = net
	s.scripted = true
	for k in s.timed:
		if k != "catch":
			s.timed[k] = 0.4
	s.timed["black"] = 1.5      # time for the friend to join in the dark
	vp.add_child(s)
	for c in s.pawn.health.layer_configs:
		c.max_value = 5000.0
	s.pawn.health.reset()
	return s


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	print("[estate-robbers] a host and a friend")
	var hn := EstateNet.new()
	var host := _machine(hn)
	var cn := EstateNet.new()
	EstateNet.loopback(hn, cn, EstateLoopLink.Wire.new(1, 2, 0.0, 5))
	var client := _machine(cn)

	# --- cuts ---
	var joined := await _until(func() -> bool:
		return client.stage() != "" and host.cast().size() == 2, 120)
	_ok("cuts: the friend is in the dark with the host", joined and host.stage() == "black")
	var hop := await _until(func() -> bool: return host.stage() == "hop" and client.stage() == "hop", 120)
	_ok("cuts: the hop on the shared camera, one robber each, nobody walking", hop
			and host._shot.current and client._shot.current and host._crew.size() == 2
			and host.pawn.speed_mult == 0.0)
	var loot := await _until(func() -> bool: return host.stage() == "loot" and client.stage() == "loot", 240)
	_ok("cuts: black, hop, break-in, then control (%s)" % ", ".join(host.shown), loot
			and host.shown.slice(0, 4) == ["black", "hop", "breakin", "loot"]
			and not host._shot.current and host.pawn.speed_mult > 0.0)
	_ok("cuts: in the portal room by the chute",
			MissionScene._flat(host.pawn.body.global_position, RobbersScene.SPOTS[0]) < 0.6)

	# --- loot ---
	_ok("trapped: the front door barred on both machines", host.door_shut("front") and client.door_shut("front"))
	host.pawn.place(RobbersScene.GEAR_AT + Vector3(0.5, 0.05, 0.0))
	await _wait(3)
	_ok("loot: E at the rack takes the gear", host.interact(host.my_pid) and host.has_gear(host.my_pid))
	await _wait(3)
	_ok("loot: the gear is copper and dust (no gun, no beam)", not host._armed() and host.player.hold_fire)
	host.pawn.place(RobbersScene.LOOT.candlesticks + Vector3(0.5, 0.05, 0.0))
	await _wait(3)
	host.interact(host.my_pid)
	var gone := await _until(func() -> bool: return not client._loot_nodes.candlesticks.visible, 60)
	_ok("loot: the candlesticks taken on the host are gone on the friend's screen",
			host.taken("candlesticks") and gone)
	host.pawn.place(RobbersScene.CELLAR_TOP + Vector3(0.0, 0.05, 0.0))
	await _wait(20)
	_ok("loot: the way up waits for every player's gear", host.stage() == "loot")
	client.pawn.place(RobbersScene.GEAR_AT + Vector3(-0.5, 0.05, 0.0))
	await _until(func() -> bool:
		var b := host.body_of(client.my_pid)
		return b != null and MissionScene._flat(b.global_position, RobbersScene.GEAR_AT) < StoryScene.REACH, 240)
	client.press_interact()
	var spook := await _until(func() -> bool: return host.stage() == "spook" and client.stage() == "spook", 240)
	_ok("loot: the friend's gear, then up the cellar: the chair moves by itself", spook
			and client.has_gear(client.my_pid))

	# --- run, trapped, watch ---
	await _until(func() -> bool: return host.stage() == "run", 120)
	host.pawn.place(Vector3(0.0, 0.05, 10.0))
	var trapped := await _until(func() -> bool: return "trapped" in host.shown, 120)
	_ok("trapped: at the front door, it will not open", trapped and host.door_shut("front"))
	await _until(func() -> bool: return host.stage() == "watch", 120)
	host.pawn.place(StoryScene.MUG_AT + Vector3(-0.8, 0.05, 0.0))
	await _wait(3)
	_ok("watch: E at the side table takes the watch", host.interact(host.my_pid) and host.taken("watch"))
	var hidden := await _until(func() -> bool: return not client._watch.visible and client.stage() == "catch", 120)
	_ok("watch: gone from the table on both screens", hidden and not host._watch.visible)

	# --- catch ---
	_ok("catch: the gear works now, on both machines", host._armed() and client._armed())
	var made := await _until(func() -> bool: return host.catch_gid >= 0 and client.ghost(host.catch_gid) != null, 120)
	_ok("catch: one possessed chair, made on both machines", made and host.ghost(host.catch_gid) != null)
	host.ghost(host.catch_gid).banish()
	var explain := await _until(func() -> bool: return host.stage() == "explain", 120)
	_ok("catch: put down, the husband explains", explain)

	# --- end ---
	var done := [false]
	host.finished.connect(func() -> void: done[0] = true)
	var ended := await _until(func() -> bool: return done[0], 300)
	_ok("end: black, then the end; the flashback over", ended and host.ended
			and host.stage() == "gone" and not host.wallets.in_flashback())
	await _until(func() -> bool: return client.stage() == "gone", 60)
	_ok("end: the same stages on both machines (%s / %s)" % [", ".join(host.shown), ", ".join(client.shown)],
			host.shown == client.shown)

	print("[estate-robbers] %d ok, %d FAIL" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
