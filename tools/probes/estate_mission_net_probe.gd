extends SceneTree

## The relic mission as a host and a client (Docs/HauntRun.md 12.0): two
## MissionScenes in one process, each in its own world, wired by EstateNet's
## loopback (delays, reorders, drops unreliable packets), as estate_net_probe
## does for the haunt room.
##
##     godot --headless --path . --script res://tools/probes/estate_mission_net_probe.gd
##
## What each check is for:
##   joined     the client is welcomed into the mission: it is a player of it
##              (its own wallet, the shared lives) and has the host's state.
##   ghosts     a ghost the host makes later (a RUSH horde) is made on the
##              client too, by id; the host's snapshots move it there; a
##              ghost put down on the host is gone on the client.
##   hits       a client's hit goes to the host, is credited to the client's
##              player (pid_of_source), and the payout lands in their wallet.
##   host only  a client cannot ask for a host-only mission command.
##   builds     a client's build is a request: the host checks their bricks
##              and the cap, builds, charges them; the client draws the tower.
##   difficulty (HauntRun.md 13.10) the client shows the host's rolled wave
##              preview; its call early, emergency build and fast forward are
##              requests the host decides: call early pays the client, the
##              emergency puts the client in build mode with its weapons held,
##              fast forward waits until every player asks.
##   lives      a client going down costs the shared pool a life on both; a
##              host player's E beside their body revives them.
##   same       both machines end with the same mission state.
##   leaving    a scene leaving the tree with a room awake: its ghosts going
##              with it do not clear the room (no act change out of the tree).

var _pass := 0
var _fail := 0
var _views: Array[SubViewport] = []


func _ok(what: String, cond: bool, detail := "") -> void:
	if cond:
		_pass += 1
		print("  ok   ", what)
	else:
		_fail += 1
		print("  FAIL ", what, ("  -- " + detail) if detail != "" else "")


func _frames(n: int) -> void:
	for i in n:
		await physics_frame


func _until(cond: Callable, frames: int) -> bool:
	for i in frames:
		if cond.call():
			return true
		await physics_frame
	return bool(cond.call())


func _machine(net: EstateNet) -> MissionScene:
	var vp := SubViewport.new()
	vp.own_world_3d = true
	vp.size = Vector2i(320, 180)
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	root.add_child(vp)
	_views.append(vp)
	var s: MissionScene = (load("res://scenes/estate/mission_test.tscn") as PackedScene).instantiate()
	s.net = net
	s.scripted = true
	vp.add_child(s)
	for c in s.pawn.health.layer_configs:
		c.max_value = 5000.0
	s.pawn.health.reset()
	return s


static func _same_state(a: MissionScene, b: MissionScene) -> bool:
	return JSON.stringify(JSON.parse_string(JSON.stringify(a.director.state)), "", true) \
			== JSON.stringify(JSON.parse_string(JSON.stringify(b.director.state)), "", true)


## The difficulty's tools over the net (HauntRun.md 13.10), in the holdout.
func _difficulty(host: MissionScene, client: MissionScene) -> void:
	var preview := String(host.director.state.stand.get("preview", ""))
	_ok("the client shows the host's rolled preview (%s)" % client.wave_preview(),
			preview != "" and client.wave_preview() == preview)
	host.stand.waves.begin()
	var fight := await _until(func() -> bool: return String(client.director.state.stand.phase) == "combat", 60)
	var w := host.wallets
	var b0 := w.get_value(client.my_pid, w.bricks_field())
	client.ask_call_early(client.my_pid)
	var called := await _until(func() -> bool: return host.calls_early == 1, 60)
	_ok("a client's call early: the host sends the wave, the client is paid (%d -> %d)" % [
			roundi(b0), roundi(w.get_value(client.my_pid, w.bricks_field()))],
			fight and called and w.get_value(client.my_pid, w.bricks_field()) > b0)
	client.ask_fast(client.my_pid, true)
	await _until(func() -> bool: return host.fast_votes.has(client.my_pid), 60)
	await _frames(5)
	var half := float(client.director.state.stand.get("speed", 1.0))
	host.ask_fast(host.my_pid, true)
	var fast := await _until(func() -> bool:
		return float(client.director.state.stand.get("speed", 1.0)) > 1.0, 60)
	_ok("fast forward only when every player asks (one: x%.1f, both: x%.1f)" % [
			half, float(client.director.state.stand.get("speed", 1.0))], is_equal_approx(half, 1.0) and fast)
	client.ask_fast(client.my_pid, false)
	await _until(func() -> bool: return float(client.director.state.stand.get("speed", 1.0)) <= 1.0, 60)
	host.ask_fast(host.my_pid, false)
	client.ask_emergency(client.my_pid)
	var on := await _until(func() -> bool: return client.in_emergency(), 60)
	await _frames(3)
	_ok("a client's emergency build: on for both, the client in build mode, weapons held",
			on and host.in_emergency() and client._section >= 0 and client.player.hold_fire
			and int(client.director.state.stand.get("emergency", -1)) == 0)
	host.emergency_left = 0.01
	var off := await _until(func() -> bool: return not client.in_emergency(), 60)
	_ok("...and off on both when its time is up", off and not host.in_emergency()
			and is_equal_approx(EntityTime.world_scale, 1.0))


func _init() -> void:
	_run.call_deferred()


## A scene leaving the tree with a room awake (R reloads it, a game leaves
## it): its ghosts go with it, which must not clear the room -- the act change
## that would follow ran in a scene out of the tree (play test 2026-12-09).
func _leaving(host: MissionScene) -> void:
	var awake: HauntRoom = null
	for id in host.rooms:
		var r: HauntRoom = host.rooms[id]
		if r.is_dormant() and not r.alive_residents().is_empty():
			awake = r
			break
	if awake == null:
		_ok("leaving: a dormant room with residents to wake", false)
		return
	awake.wake("probe")
	await _frames(2)
	var was := host.director.history.size()
	var vp := host.get_parent()
	vp.remove_child(host)
	for g in awake.alive_residents():
		g.queue_free()
	await _frames(4)
	_ok("leaving: a room awake when its scene leaves is not cleared by its ghosts going (%s)" % awake.name,
			not awake.is_cleared() and host.director.history.size() == was)
	host.queue_free()


func _run() -> void:
	print("[estate-mission-net] a host and a client")
	var wire := EstateLoopLink.Wire.new(2, 3, 0.1, 7)
	var hn := EstateNet.new()
	var host := _machine(hn)
	var cn := EstateNet.new()
	EstateNet.loopback(hn, cn, wire)
	var client := _machine(cn)
	host.director.auto_tick = false      # no pacing spawns behind the probe's back
	var joined := await _until(func() -> bool:
		return host.director.state.players.has(client.me) and _same_state(host, client), 120)
	_ok("the client is a player of the mission (%s and %s) with the host's state" % [host.me, client.me],
			joined and client.me != host.me and not client.director.is_host)
	_ok("...its own wallet, the one lives pool", host.wallets.get_value(client.my_pid,
			host.wallets.bricks_field()) == MissionScene.START_BRICKS
			and client.wallets.lives() == int(host.director.state.lives))

	# Ghosts the host makes later.
	var before := host.ghost_by_id.size()
	host.pawn.place(Vector3(0, 0.05, 30))
	await _frames(3)
	host._on_wants(&"horde", 3)
	var copied := await _until(func() -> bool: return client.ghost_by_id.size() == host.ghost_by_id.size(), 60)
	_ok("a horde the host makes is made on the client, by id (%d -> %d ghosts, %d copies)" % [
			before, host.ghost_by_id.size(), client.copies_made],
			copied and host.ghost_by_id.size() == before + 3 and client.copies_made == 3,
			"client has %d, its mghost keys %d, host's %d" % [client.ghost_by_id.size(),
			client.net.state.keys_under("mghost/").size(), host.net.state.keys_under("mghost/").size()])
	var gid := before
	var hg := host.ghost(gid)
	var cg := client.ghost(gid)
	hg.global_position = Vector3(2.0, hg.global_position.y, 26.0)
	var moved := await _until(func() -> bool:
		return cg != null and cg.global_position.distance_to(hg.global_position) < 0.6, 90)
	_ok("the host's snapshots move it on the client (%d in)" % client.snapshots_in, moved and client.snapshots_in > 0)

	# A client's hit.
	var bricks0 := host.wallets.get_value(client.my_pid, host.wallets.bricks_field())
	var p := DamagePacket.new()
	p.amount = 1.0e6
	p.source = client.gun
	DamageSystem.resolve(p, cg)
	var broke := await _until(func() -> bool: return hg.is_exposed(), 30)
	await _frames(15)
	_ok("a client's hit goes to the host, breaks it there and on the client",
			broke and cg.is_exposed())
	_ok("...credited to the client's player: their bricks %d -> %d" % [roundi(bricks0),
			roundi(host.wallets.get_value(client.my_pid, host.wallets.bricks_field()))],
			int(host._hitter.get(gid, -1)) == client.my_pid
			and host.wallets.get_value(client.my_pid, host.wallets.bricks_field()) > bricks0)
	var p2 := DamagePacket.new()
	p2.amount = 1.0e6
	p2.element = host.plasma
	p2.element_ratio = 1.0
	hg.take_packet(p2)
	var gone := await _until(func() -> bool: return not is_instance_valid(cg) or cg.phase == BaseGhost.Phase.GONE, 30)
	_ok("put down on the host, it is gone on the client", gone)

	# A client's beam on a guard: its pull goes to the host's tug (guard_pull).
	var hguard: GuardianSpirit = null
	for g in host.guards:
		if is_instance_valid(g) and g is GuardianSpirit:
			hguard = g
			break
	var ggid := int(hguard.get_meta(&"gid", -1)) if hguard != null else -1
	var cguard := client.ghost(ggid) as GuardianSpirit
	if hguard != null:
		hguard.break_shell()
	var exposed := await _until(func() -> bool:
		return cguard != null and cguard.phase == BaseGhost.Phase.EXPOSED, 60)
	var rows0 := hn.merged_rows
	var bar_top := hguard.tug.bar if hguard != null else 0.0
	for i in 45:
		if cguard != null:
			# What the client's VacuumBeam does each tick it holds the guard.
			cguard.apply_pull(cguard.global_position + Vector3(0, 0, 3), 1.0 / 30.0, 1.0)
		await physics_frame
		if hguard != null:
			bar_top = maxf(bar_top, hguard.tug.bar)
	await _frames(10)
	_ok("a client's beam on a guard pulls the host's tug (bar %.2f -> %.2f, %d summed pulls)" % [
			CaptureTug.START, bar_top, hn.merged_rows - rows0],
			exposed and bar_top > CaptureTug.START + 0.02 and hn.merged_rows > rows0
			and hn.merged_rows - rows0 <= 17)    # 1.5 s at ~10 sends a second, not 45
	_ok("...and not the client's copy (it has no tug of its own)",
			cguard != null and cguard.tug.pending_pull() == 0.0)

	# Host-only asks.
	var cp := String(host.director.state.checkpoint)
	client.director.request({"do": "checkpoint", "id": "cp9"})
	client.director.request({"do": "act", "act": MissionState.Act.WON})
	await _frames(20)
	_ok("a client cannot ask for a checkpoint or an act", host.director.state.checkpoint == cp
			and host.director.act() == MissionState.Act.APPROACH,
			"cp %s act %d" % [host.director.state.checkpoint, host.director.act()])

	# The holdout, so there is a stand to build in.
	var d := host.director
	d.enter_act(MissionState.Act.ENTRY)
	d.enter_act(MissionState.Act.EXPLORE)
	for id in MissionState.PIECES:
		d.seal_piece_found(id, Vector3.ZERO)
		d.seal_piece_taken(id, host.me)
		d.seal_piece_set(id)
	await _frames(10)
	var b1 := host.wallets.get_value(client.my_pid, host.wallets.bricks_field())
	client._ask_build(&"wall", Vector3(0, 0, -45.5), PI * 0.5)
	var built := await _until(func() -> bool:
		return client.stand.field.blockers().size() == 1 and host.stand.field.blockers().size() == 1, 60)
	_ok("a client's build: the host builds it from their bricks (%d -> %d), the client draws it" % [
			roundi(b1), roundi(host.wallets.get_value(client.my_pid, host.wallets.bricks_field()))],
			built and d.act() == MissionState.Act.HOLDOUT
			and host.wallets.get_value(client.my_pid, host.wallets.bricks_field()) < b1)
	_ok("the holdout's broken windows are broken on the client too (EstatePanelState)",
			client.panel_state.state_of("window_w") == "broken" and client.panels.look("window_w") == "broken")
	await _difficulty(host, client)
	host.stand.finish()

	# Lives and revive.
	var lives := int(d.state.lives)
	client.pawn.place(Vector3(3, 0.05, -38))
	host.pawn.place(Vector3(3.5, 0.05, -38))
	await _frames(20)
	client.pawn.health.apply_impact(1.0e7, &"")
	var down := await _until(func() -> bool:
		return bool(d.state.players.get(client.me, {}).get("down", false)), 60)
	await _frames(10)
	_ok("the client down: one life from the shared pool on both (%d -> %d)" % [lives, int(client.director.state.lives)],
			down and int(client.director.state.lives) == lives - 1)
	var revived := host.interact(host.my_pid)
	var up := await _until(func() -> bool: return not client.pawn.health.is_dead(), 60)
	_ok("the host's E beside them revives them where they lie", revived and up
			and client.pawn.body.global_position.distance_to(Vector3(3, 0, -38)) < 1.5)

	await _frames(20)
	_ok("both machines end with the same mission state (%d commands)" % host.director.history.size(),
			_same_state(host, client))
	await _leaving(host)
	print("[estate-mission-net] %d ok, %d FAIL" % [_pass, _fail])
	for vp in _views:
		vp.queue_free()
	await _frames(3)
	quit(1 if _fail > 0 else 0)
