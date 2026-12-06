extends SceneTree

## Estate co-op (Docs/EstateNet.md 7). Headless, host and clients in one
## process.
##
##     godot --headless --path . --fixed-fps 60 --script tools/probes/estate_net_probe.gd [-- --clients=N]
##
## What each part is for:
##   the link      EstateNet alone, over a loopback wire that delays, reorders
##                 and drops what is unreliable: commands arrive whole and in
##                 the host's order on every machine; a client may only ask, and
##                 only for what the host lets it; a joiner's welcome is the
##                 host's state (late join = save = checkpoint); movement
##                 arrives smooth through lost samples; a leaver is gone
##                 everywhere. Then the same over real ENet on 127.0.0.1.
##   split screen  a machine holding two local players (Estate.md 8.5): each has
##                 its own player id, wallet and puppet elsewhere; a hit on one
##                 reaches that one; the wallets' two pools, the chest and the
##                 shared lives (8.2-8.4) behave and agree on every machine.
##   merged asks   a request made every tick (a beam's hits, its pull on a
##                 guard: EstateNet.md 8.3) leaves a client as one packet about
##                 every 0.1 s, the summed parts adding up to what was asked.
##   the room      scenes/estate/haunt_room.tscn as a host and N clients (1-3,
##                 default 2), each in its own world: the haunt gate's story
##                 told across machines -- a client's player wakes the room,
##                 the doors lock and the lights stutter on every machine, the
##                 ghosts are drawn where the host has them, a client's hits
##                 break furniture (a request), a client's beam burns a spirit
##                 and their own plasma, a ghost hurts a remote player, a
##                 player going down costs the shared pool a life, a late
##                 joiner gets the room as it is, the room clears everywhere.

var _ok_n := 0
var _fail_n := 0
var _clients := 2


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--clients="):
			_clients = clampi(int(a.get_slice("=", 1)), 1, 3)
	_run.call_deferred()


func _ok(label: String, cond: bool, detail := "") -> void:
	if cond:
		_ok_n += 1
		print("  ok    %s%s" % [label, ("  " + detail) if detail != "" else ""])
	else:
		_fail_n += 1
		print("  FAIL  %s%s" % [label, ("  " + detail) if detail != "" else ""])


func _frames(n: int) -> void:
	for i in n:
		await physics_frame


func _run() -> void:
	await _link_part()
	await _enet_part()
	await _split_part()
	await _panel_part()
	await _merge_part()
	if not "--link" in OS.get_cmdline_user_args():
		await _room_part()
	print("[estate-net] %d ok, %d FAIL" % [_ok_n, _fail_n])
	quit(1 if _fail_n > 0 else 0)


# --------------------------------------------------------------------------- the link

## A net with a counter command and a log of what it applied.
func _net(label: String) -> EstateNet:
	var n := EstateNet.new()
	n.name = label
	n.set_meta(&"log", [])
	n.handle(&"add", func(args: Array, _from: int) -> void:
		n.state.set_value(String(args[0]), int(n.state.get_value(String(args[0]), 0)) + int(args[1])))
	n.handle(&"say", func(args: Array, from: int) -> void:
		n.state.set_value("said/%d" % from, String(args[0])), true)
	n.on_request(&"ping", func(args: Array, from: int) -> void:
		n.act(&"add", ["pings", 1])
		n.act(&"add", ["ping_from_%d" % from, int(args[0])]))
	n.applied.connect(func(name: StringName, args: Array, _from: int) -> void:
		(n.get_meta(&"log") as Array).append([name, args]))
	root.add_child(n)
	return n


func _link_part() -> void:
	print("the link (loopback, 30 tps: reliable 2 frames late; unreliable up to 2 more, 15% lost)")
	var wire := EstateLoopLink.Wire.new(2, 2, 0.15, 7)
	var h := _net("Host")
	_ok("solo is a host with no clients", h.decides() and h.peers() == [1])
	h.act(&"add", ["score", 5])
	_ok("solo applies its own command at once", int(h.state.get_value("score")) == 5)
	var c1 := _net("C1")
	var c2 := _net("C2")
	var id1 := EstateNet.loopback(h, c1, wire)
	var id2 := EstateNet.loopback(h, c2, wire)
	_ok("a client does not decide", not c1.decides() and not c1.is_ready())
	await _frames(8)
	_ok("both are welcomed with the host's state", c1.is_ready() and c2.is_ready()
			and c1.state.digest() == h.state.digest() and c2.state.digest() == h.state.digest(),
			"score %s / %s" % [c1.state.get_value("score"), c2.state.get_value("score")])
	_ok("every machine knows all three players", h.peers() == [1, id1, id2]
			and c1.peers() == h.peers() and c2.peers() == h.peers(), str(c1.peers()))

	# A burst of commands, clients asking in the middle of it.
	var start1: int = (c1.get_meta(&"log") as Array).size()
	var start_h: int = (h.get_meta(&"log") as Array).size()
	for i in 30:
		h.act(&"add", ["n%d" % (i % 4), i])
		if i == 10:
			c1.act(&"say", ["hello from one"])
			c2.ask(&"ping", [7])
		if i % 7 == 0:
			await physics_frame
	print("  (the next line is an expected warning: a client acting a host-only command)")
	c1.act(&"add", ["score", 1000])
	await _frames(12)
	_ok("every command arrived, in the host's order", _same_tail(h, c1, start_h, start1)
			and c1.state.digest() == h.state.digest() and c2.state.digest() == h.state.digest(),
			"%d applied on the host, %d gaps waited for" % [h.commands_applied, c1.gaps_seen + c2.gaps_seen])
	_ok("a client's command came back as the host's", String(h.state.get_value("said/%d" % id1, "")) == "hello from one"
			and String(c2.state.get_value("said/%d" % id1, "")) == "hello from one")
	_ok("a client's request ran on the host", int(c1.state.get_value("pings", 0)) == 1
			and int(c1.state.get_value("ping_from_%d" % id2, 0)) == 7)
	_ok("a client cannot act a host-only command", int(h.state.get_value("score")) == 5
			and h.requests_refused == 0 and c1.requests_sent == 1)

	# Late join: the welcome is the state; nothing before it is replayed.
	var c3 := _net("C3")
	var id3 := EstateNet.loopback(h, c3, wire)
	await _frames(6)
	_ok("a late joiner starts from the host's state", c3.is_ready()
			and c3.state.digest() == h.state.digest() and c3.peers().size() == 4,
			"%d commands applied by it (only the peers after it)" % c3.commands_applied)
	_ok("...and the others saw it join", c1.peers().size() == 4 and c2.peers().has(id3))

	# Movement: a client streams a walk; the host relays it; a track smooths it.
	var got := {"h": EstateTrack.new(), "c2": EstateTrack.new(), "n_h": 0, "n_c2": 0}
	h.on_stream(&"walk", func(from: int, d: Variant) -> void:
		if from == id1:
			got.n_h += 1
			(got.h as EstateTrack).push(float(d[0]), d[1], 0.0, EstateNet.clock()), true)
	c2.on_stream(&"walk", func(from: int, d: Variant) -> void:
		if from == id1:
			got.n_c2 += 1
			(got.c2 as EstateTrack).push(float(d[0]), d[1], 0.0, EstateNet.clock()))
	var worst := 0.0
	var sent := 0
	for f in 120:
		var t := EstateNet.clock()
		if f % 2 == 0:
			c1.stream(&"walk", [t, Vector3(t * 3.0, 0.0, 0.0)])
			sent += 1
		await physics_frame
		if f > 30:
			var drawn: Vector3 = (got.c2 as EstateTrack).at(EstateNet.clock())[0]
			# Drawn DELAY behind, plus the shortest trip (two hops of 2 frames):
			# where the walker was then.
			var trip := 4.0 / Engine.physics_ticks_per_second
			var truth := (EstateNet.clock() - EstateTrack.DELAY - trip) * 3.0
			worst = maxf(worst, absf(drawn.x - truth))
	_ok("movement is relayed through lost samples (%d sent, host got %d, other client %d)" % [sent, got.n_h, got.n_c2],
			got.n_h > sent * 0.6 and got.n_h < sent and got.n_c2 > sent * 0.4)
	_ok("...and drawn smooth, ~0.1 s behind", worst < 0.25, "worst %.3f m off" % worst)

	# Leaving.
	c2.leave()
	await _frames(6)
	_ok("a leaver is gone on every machine", h.peers().size() == 3 and not c1.peers().has(id2)
			and not c3.peers().has(id2))
	h.leave()
	await _frames(6)
	_ok("the host ending it drops everyone", h.mode == EstateNet.Mode.SOLO and not c1.is_ready())
	for n in [h, c1, c2, c3]:
		(n as Node).queue_free()
	await _frames(2)


func _same_tail(a: EstateNet, b: EstateNet, from_a: int, from_b: int) -> bool:
	var la: Array = (a.get_meta(&"log") as Array).slice(from_a)
	var lb: Array = (b.get_meta(&"log") as Array).slice(from_b)
	return la.size() == lb.size() and var_to_str(la) == var_to_str(lb)


# --------------------------------------------------------------------------- ENet

func _enet_part() -> void:
	print("the link over ENet (127.0.0.1)")
	var h := _net("EHost")
	var c := _net("EClient")
	var port := 24690 + randi() % 200
	var e1 := h.host(port)
	var e2 := c.join("127.0.0.1", port)
	_ok("a host listens and a client dials", e1 == OK and e2 == OK, "%s / %s" % [error_string(e1), error_string(e2)])
	var t0 := Time.get_ticks_msec()
	while not c.is_ready() and Time.get_ticks_msec() - t0 < 5000:
		await physics_frame
	_ok("the client is welcomed", c.is_ready(), "%d ms" % (Time.get_ticks_msec() - t0))
	if c.is_ready():
		for i in 10:
			h.act(&"add", ["e", i])
		c.act(&"say", ["over enet"])
		c.ask(&"ping", [3])
		t0 = Time.get_ticks_msec()
		while (c.state.digest() != h.state.digest() or not h.state.has("pings")) \
				and Time.get_ticks_msec() - t0 < 3000:
			await physics_frame
		_ok("commands, a client's act and a request cross ENet", c.state.digest() == h.state.digest()
				and int(c.state.get_value("e", 0)) == 45 and int(h.state.get_value("pings", 0)) == 1
				and String(h.state.get_value("said/%d" % c.peer_id, "")) == "over enet")
	c.leave()
	t0 = Time.get_ticks_msec()
	while h.peers().size() > 1 and Time.get_ticks_msec() - t0 < 3000:
		await physics_frame
	_ok("the host sees the client leave", h.peers().size() == 1)
	h.leave()
	h.queue_free()
	c.queue_free()
	await _frames(2)


# --------------------------------------------------------------------------- split screen

func _split_part() -> void:
	print("split screen: a client holding two local players")
	var h := _net("SHost")
	var c := _net("SClient")
	var parts := []
	var made := {}
	for pair in [["h", h], ["c", c]]:
		var pl := EstatePlayers.new()
		pl.net = pair[1]
		var root3 := Node3D.new()
		root.add_child(root3)
		pl.puppet_parent = root3
		root3.add_child(pl)
		var wl := EstateWallets.new()
		wl.net = pair[1]
		wl.players = pl
		root3.add_child(wl)
		made[pair[0]] = {"players": pl, "wallets": wl, "root": root3}
	var got := {0: 0.0, 1: 0.0}
	var body := func(slot: int, where: Vector3) -> Node3D:
		var b := Node3D.new()
		(made.c.root as Node3D).add_child(b)
		b.global_position = where
		return b
	var hb := Node3D.new()
	(made.h.root as Node3D).add_child(hb)
	var hp: EstatePlayers = made.h.players
	var cp: EstatePlayers = made.c.players
	var hw: EstateWallets = made.h.wallets
	var cw: EstateWallets = made.c.wallets
	hp.add_local(0, hb, Callable(), Callable(), Callable())
	hw.flashback_start("clock", 5.0, 40.0, 3)
	EstateNet.loopback(h, c)
	for slot in 2:
		cp.add_local(slot, body.call(slot, Vector3(slot * 2.0, 0.0, 0.0)), Callable(),
				func() -> int: return 0,
				func(amount: float, _el: StringName) -> float:
					got[slot] += amount
					return amount)
	await _frames(20)
	var c0 := EstatePlayers.pid_of(c.peer_id, 0)
	var c1 := EstatePlayers.pid_of(c.peer_id, 1)
	_ok("one machine, two players, each with its own id", hp.all_pids().size() == 3
			and hp.has_player(c0) and hp.has_player(c1) and cp.all_pids() == hp.all_pids(), str(hp.all_pids()))
	_ok("the host draws both as puppets, where they stand", hp.puppets.size() == 2
			and (hp.puppets[c1] as Node3D).global_position.distance_to(Vector3(2.0, 0.0, 0.0)) < 0.05
			and cp.puppets.size() == 1)
	_ok("each has a wallet with fresh flashback pools", [c0, c1].all(func(pid: int) -> bool:
			return cw.get_value(pid, "fb_bricks") == 5.0 and cw.get_value(pid, "fb_plasma") == 40.0))
	hp.hurt(hp.puppets[c1], 7.0)
	await _frames(6)
	_ok("a hit on the second reaches the second only", got[1] == 7.0 and got[0] == 0.0, str(got))
	hw.add(c1, "fb_bricks", 3.0)
	hw.earn_gold(c1, 9.0)
	hw.add(c0, "house_plasma", 2.0)
	_ok("spending more than you have is refused", not hw.spend(c0, "fb_plasma", 41.0)
			and hw.spend(c0, "fb_plasma", 10.0))
	await _frames(12)
	_ok("wallets change per player and agree", cw.get_value(c1, "fb_bricks") == 8.0
			and cw.get_value(c1, "score") == 9.0 and cw.get_value(c0, "fb_plasma") == 30.0
			and cw.get_value(c0, "fb_bricks") == 5.0 and h.state.digest() == c.state.digest())
	hw.flashback_end()
	await _frames(6)
	_ok("the flashback's end empties its pools and puts each score in the chest",
			cw.get_value(c1, "fb_bricks") == 0.0 and cw.get_value(c1, "score") == 0.0
			and cw.chest("clock", c1) == 9.0 and cw.get_value(c0, "house_plasma") == 2.0
			and not cw.in_flashback())
	cw.take_chest(c1, "clock")
	await _frames(6)
	_ok("in the house, a player takes their gold from the chest", cw.get_value(c1, "gold") == 9.0
			and cw.chest("clock", c1) == 0.0 and cw.get_value(c0, "gold") == 0.0)
	_ok("lives are one pool", hw.lose_life() and hw.lose_life() and hw.lose_life() and not hw.lose_life())
	await _frames(6)
	_ok("...the same everywhere", cw.lives() == 0 and h.state.digest() == c.state.digest())
	c.leave()
	await _frames(6)
	_ok("a machine leaving takes both its players", hp.all_pids().size() == 1 and hp.puppets.is_empty())
	h.leave()
	for k in made:
		(made[k].root as Node).queue_free()
	h.queue_free()
	c.queue_free()
	await _frames(2)


# --------------------------------------------------------------------------- panels

## House's panels with the look only recorded (no shell needed).
class FakePanels extends EstatePanels:
	var shown: Array = []

	func show_state(id: String, state: String) -> void:
		shown.append([id, state])


func _panel_part() -> void:
	print("panels: panel_set with the state word, shown on every machine")
	var h := _net("PHost")
	var c := _net("PClient")
	var hs := EstatePanelState.new(h)
	var cs := EstatePanelState.new(c)
	for st in [hs, cs]:
		(st as EstatePanelState).add("w1", "window")
		(st as EstatePanelState).add("wall", "weak_wall")
	var hp := FakePanels.new()
	var cp := FakePanels.new()
	hs.attach(hp)
	cs.attach(cp)
	EstateNet.loopback(h, c, EstateLoopLink.Wire.new(2, 0, 0.0, 3))
	await _frames(6)
	_ok("glass cannot be boarded before it breaks", not hs.panel_set("w1", "boarded"))
	_ok("a window breaks (host)", hs.panel_set("w1", "broken") and hs.state_of("w1") == "broken")
	cp.panel_board("w1")    # House's request on the client: boards in
	await _frames(8)
	_ok("a client's boards come back as the host's command", hs.state_of("w1") == "boarded"
			and cs.state_of("w1") == "boarded", "%s / %s" % [hs.state_of("w1"), cs.state_of("w1")])
	_ok("the command carries the word, not a bool", h.get_meta(&"log").any(func(e: Array) -> bool:
			return e[0] == &"panel_set" and e[1] == ["w1", "boarded"]))
	_ok("a weak wall cannot be boarded, only rebuilt", not hs.panel_set("wall", "boarded")
			and hs.panel_set("wall", "broken") and hs.panel_set("wall", "intact"))
	_ok("nothing undefined", not hs.panel_set("w1", "shattered") and not hs.panel_set("nope", "broken"))
	await _frames(6)
	var want := [["w1", "broken"], ["w1", "boarded"], ["wall", "broken"], ["wall", "intact"]]
	_ok("show_state runs on every machine, in order", hp.shown.slice(-4) == want and cp.shown.slice(-4) == want,
			str(cp.shown))
	var l := _net("PLate")
	var ls := EstatePanelState.new(l)
	ls.add("w1", "window")
	ls.add("wall", "weak_wall")
	var lp := FakePanels.new()
	EstateNet.loopback(h, l)
	await _frames(6)
	ls.attach(lp)
	_ok("a late joiner shows the panels as they are", lp.shown.has(["w1", "boarded"])
			and lp.shown.has(["wall", "intact"]) and l.state.digest() == h.state.digest())
	h.leave()
	for n in [h, c, l]:
		(n as Node).queue_free()
	for f in [hp, cp, lp]:
		(f as Node).free()
	await _frames(2)


# --------------------------------------------------------------------------- merged asks

func _merge_part() -> void:
	print("merged asks: a beam's every-tick requests, summed")
	var h := _net("MHost")
	var c := _net("MClient")
	var rows: Array = []
	h.on_request(&"drain", func(args: Array, from: int) -> void:
		rows.append([args, from]))
	var id := EstateNet.loopback(h, c, EstateLoopLink.Wire.new(2, 0, 0.0, 5))
	await _frames(6)
	var sent0 := c.requests_sent
	var bytes0 := int(c.bytes_out.get(&"merged", 0))
	# Two ghosts drained for 30 ticks (1 s); one gun shot in the middle, not merged.
	for i in 30:
		c.ask_merged(&"drain", [3, 2.0, "plasma", 0.5, i], 3, [1, 3])
		c.ask_merged(&"drain", [4, 1.0, "plasma", 0.25, i], 4, [1, 3])
		if i == 15:
			c.ask(&"ping", [1])
		await physics_frame
	await _frames(12)
	var by3 := rows.filter(func(r: Array) -> bool: return int(r[0][0]) == 3)
	var by4 := rows.filter(func(r: Array) -> bool: return int(r[0][0]) == 4)
	var sum := func(list: Array, i: int) -> float:
		var t := 0.0
		for r in list:
			t += float(r[0][i])
		return t
	_ok("summed parts add up to everything asked (ghost 3: %.0f and %.1f, ghost 4: %.0f and %.1f)" % [
			sum.call(by3, 1), sum.call(by3, 3), sum.call(by4, 1), sum.call(by4, 3)],
			is_equal_approx(sum.call(by3, 1), 60.0) and is_equal_approx(sum.call(by3, 3), 15.0)
			and is_equal_approx(sum.call(by4, 1), 30.0) and is_equal_approx(sum.call(by4, 3), 7.5))
	var packets := c.requests_sent - sent0 - 1
	_ok("60 asks left as %d packets, both ghosts in each (about 10 a second)" % packets,
			packets >= 8 and packets <= 12 and by3.size() == packets and by4.size() == packets,
			"%d B" % (int(c.bytes_out.get(&"merged", 0)) - bytes0))
	_ok("the newest of the other args is kept, and who asked", by3.size() > 0
			and int(by3[-1][0][4]) == 29 and rows.all(func(r: Array) -> bool: return int(r[1]) == id))
	_ok("a plain ask is not held back", int(h.state.get_value("pings", 0)) == 1)
	rows.clear()
	h.ask_merged(&"drain", [9, 1.0, "", 0.0, 0], 9, [1, 3])
	_ok("on the host it runs at once", rows.size() == 1)
	h.leave()
	for n in [h, c]:
		(n as Node).queue_free()
	await _frames(2)


# --------------------------------------------------------------------------- the room

var _machines: Array = []    # [{scene, net, view}]


func _machine(net: EstateNet) -> HauntRoomScene:
	var vp := SubViewport.new()
	vp.own_world_3d = true
	vp.size = Vector2i(320, 180)
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	root.add_child(vp)
	var s: HauntRoomScene = (load("res://scenes/estate/haunt_room.tscn") as PackedScene).instantiate()
	s.net = net
	s.scripted = true
	vp.add_child(s)
	for c in s.pawn.health.layer_configs:
		c.max_value = 5000.0
	s.pawn.health.reset()
	_machines.append({"scene": s, "net": net, "view": vp})
	return s


func _scenes() -> Array:
	return _machines.map(func(m: Dictionary) -> HauntRoomScene: return m.scene)


func _every(pred: Callable) -> bool:
	for s in _scenes():
		if not pred.call(s):
			return false
	return true


func _digests_equal() -> bool:
	var d: int = (_machines[0].net as EstateNet).state.digest()
	return _machines.all(func(m: Dictionary) -> bool: return (m.net as EstateNet).state.digest() == d)


func _room_part() -> void:
	print("the haunt room, a host and %d client(s)" % _clients)
	var wire := EstateLoopLink.Wire.new(2, 3, 0.1, 11)
	var hn := EstateNet.new()
	var host := _machine(hn)
	var f0 := Engine.get_physics_frames()
	var clients: Array = []
	for i in _clients:
		var cn := EstateNet.new()
		EstateNet.loopback(hn, cn, wire)
		clients.append(_machine(cn))
	await _frames(30)
	var c1: HauntRoomScene = clients[0]
	var c_last: HauntRoomScene = clients[clients.size() - 1]
	_ok("every client is in", clients.all(func(s: HauntRoomScene) -> bool: return s.net.is_ready()))
	_ok("every machine has %d players" % (_clients + 1),
			_every(func(s: HauntRoomScene) -> bool: return s.players.bodies().size() == _clients + 1))
	_ok("every machine starts dormant, dark and open", _every(func(s: HauntRoomScene) -> bool:
			return (s.room.is_dormant() and not s.room.is_locked() and not s._door_shut()
			and s.room.lights.all(func(l: OmniLight3D) -> bool: return not l.visible))))

	# A client walks into the hall: everyone sees it there.
	c1.pawn.place(Vector3(0.6, 0.05, 6.0))
	await _frames(40)
	var at: Vector3 = c1.pawn.body.global_position
	var seen: Node3D = host.players.puppets.get(c1.my_pid)
	_ok("a client's player is drawn where it is on the host", seen != null
			and seen.global_position.distance_to(at) < 0.3,
			"%.2f m" % (seen.global_position.distance_to(at) if seen else -1.0))

	# The client wakes the room.
	c1.pawn.place(Vector3(1.5, 0.05, -7.4))
	await _frames(40)
	_ok("a client's player at the piano wakes the room on every machine (%s)" % host.room.why_woke,
			_every(func(s: HauntRoomScene) -> bool: return (s.room.is_awake()
			and s.room.why_woke.contains("piano"))))
	_ok("...the doors lock with bricks on every machine",
			_every(func(s: HauntRoomScene) -> bool: return s.room.is_locked() and s._door_shut()))
	var thinks := func(g: BaseGhost) -> bool:
		return not g.is_dormant() and (g.get_node(^"GhostBehavior") as Node).can_process()
	var drawn := func(g: BaseGhost) -> bool:
		return not g.is_dormant() and not (g.get_node(^"GhostBehavior") as Node).can_process()
	_ok("...and only the host's ghosts think", host.room.residents.all(thinks)
			and c1.room.residents.all(drawn))
	for s in _scenes():
		(s as HauntRoomScene).pawn.place(Vector3(-3.5, 0.05, -8.0) if s == host else Vector3(-3.0, 0.05, -6.5))
	await _frames(60)
	var worst := 0.0
	var moved := 0.0
	var start := {}
	for id in host.ghost_by_id.size():
		var g := host.ghost(id)
		if g != null:
			start[id] = g.global_position
	await _frames(30)
	for id in host.ghost_by_id.size():
		var g := host.ghost(id)
		if g == null:
			continue
		moved = maxf(moved, g.global_position.distance_to(start.get(id, g.global_position)))
		for s in clients:
			var cg: BaseGhost = (s as HauntRoomScene).ghost(id)
			if cg != null:
				worst = maxf(worst, cg.global_position.distance_to(g.global_position))
	_ok("the ghosts are drawn where the host has them", moved > 0.05 and worst < 1.5,
			"host's moved %.2f m in 0.5 s; clients %.2f m off at worst" % [moved, worst])

	# A client's kinetic hits on the table: requests the host applies.
	var table_id := _id_named(host, "table")
	var hits := 0
	while host.ghost(table_id) != null and not host.ghost(table_id).is_exposed() and hits < 200:
		var ct := c1.ghost(table_id)
		if ct != null:
			var p := DamagePacket.new()
			p.amount = 8.0
			DamageSystem.resolve(p, ct)
			hits += 1
		await _frames(2)
	await _frames(20)
	_ok("a client's gun breaks the table on the host (%d hits)" % hits,
			host.ghost(table_id) != null and host.ghost(table_id).is_exposed())
	_ok("...and it falls apart into its bricks on every machine",
			_every(func(s: HauntRoomScene) -> bool:
				var g := s.ghost(table_id)
				return g != null and g.is_exposed() and (s.worn.get(g) as WornBuild).standing() == 0))
	var p1 := c1.my_pid
	var b1 := host.wallets.get_value(p1, "fb_bricks")
	_ok("...which paid its breaker's bricks, the same on every machine",
			b1 > 0.0 and _every(func(s: HauntRoomScene) -> bool:
				return s.wallets.get_value(p1, "fb_bricks") == b1), "%d" % roundi(b1))

	# Another client's beam burns the spirit.
	var pl := c_last.my_pid
	var plasma_before := host.wallets.get_value(pl, "fb_plasma")
	var merged_before := host.net.merged_rows
	c_last.beam_forced = true
	var t := 0
	while host.ghost(table_id) != null and t < 60 * 6:
		var sp := c_last.ghost(table_id)
		if sp != null:
			c_last.pawn.place(sp.global_position + Vector3(0.0, -sp.global_position.y + 0.05, 2.5))
			c_last._aim_at(sp.aim_center())
		await physics_frame
		t += 1
	c_last.beam_forced = false
	await _frames(30)
	_ok("a client's beam burns the spirit out (%.1f s), its hits summed (%d rows)" % [
			t / 60.0, host.net.merged_rows - merged_before],
			host.net.merged_rows > merged_before and
			host.ghost(table_id) == null and _every(func(s: HauntRoomScene) -> bool:
				return s.ghost(table_id) == null or s.ghost(table_id).phase == BaseGhost.Phase.GONE))
	var pl_after := host.wallets.get_value(pl, "fb_plasma")
	_ok("...burning its own plasma and paying it plasma and score, the same everywhere (%d -> %d, score %d)" % [
			roundi(plasma_before), roundi(pl_after), roundi(host.wallets.get_value(pl, "score"))],
			pl_after < plasma_before + HauntRoomScene.PLASMA_PER_BURN
			and host.wallets.get_value(pl, "score") == HauntRoomScene.GOLD_PER_SPIRIT
			and _every(func(s: HauntRoomScene) -> bool:
				return s.wallets.wallet(pl) == host.wallets.wallet(pl)))

	# A player goes down: one life from the shared pool.
	c1.pawn.health.apply_impact(1e9, &"")
	await _frames(10)
	_ok("a client's player going down costs the shared pool a life everywhere",
			_every(func(s: HauntRoomScene) -> bool: return s.wallets.lives() == HauntRoomScene.START_LIVES - 1),
			"%d" % host.wallets.lives())
	c1.pawn.health.reset()     # back up at once (the scene's own respawn waits 4 s)
	await _frames(10)

	# A ghost hits a remote player: the host sends it to them.
	# (The ghosts are fighting too and health regenerates: the number moves by more
	# or a little less than this one hit; the command is what is checked.)
	var hp_before := c1.pawn.health.total_current()
	var landed := [false]
	var on_c1 := func(name: StringName, args: Array, _from: int) -> void:
		if name == EstatePlayers.HURT and int(args[0]) == c1.my_pid and is_equal_approx(float(args[1]), 25.0):
			landed[0] = true
	c1.net.applied.connect(on_c1)
	host._ghost_damage(host.players.puppets[c1.my_pid], 25.0, &"")
	await _frames(10)
	c1.net.applied.disconnect(on_c1)
	_ok("a ghost's hit on a remote player lands on their machine",
			landed[0] and hp_before - c1.pawn.health.total_current() >= 20.0,  # less regen
			"%.0f -> %.0f" % [hp_before, c1.pawn.health.total_current()])

	# A late joiner: the room as it is now.
	if _clients < 3:
		var ln := EstateNet.new()
		EstateNet.loopback(hn, ln, wire)
		var late := _machine(ln)
		await _frames(30)
		_ok("a late joiner gets the room as it is", late.net.is_ready() and late.room.is_awake()
				and late.room.is_locked() and late._door_shut() and late.ghost(table_id) == null
				and late.wallets.wallet(p1) == host.wallets.wallet(p1)
				and late.purse_plasma == HauntRoomScene.START_PLASMA and late.wallets.lives() == host.wallets.lives(),
				"room %d, table %s" % [late.room.state, late.ghost(table_id)])
		_ok("...and everyone sees one more player", _every(func(s: HauntRoomScene) -> bool:
				return s.players.bodies().size() == _clients + 2))
		clients.append(late)

	# The host puts the rest down: the room clears everywhere.
	for id in host.ghost_by_id.size():
		var g := host.ghost(id)
		if g != null and g.phase != BaseGhost.Phase.GONE:
			host._hit(g, 100000.0, false)
	await _frames(3)
	for id in host.ghost_by_id.size():
		var g := host.ghost(id)
		if g != null and g.phase != BaseGhost.Phase.GONE:
			host._hit(g, 100000.0, true)
	await _frames(60)
	_ok("the last one down clears the room on every machine",
			_every(func(s: HauntRoomScene) -> bool: return (s.room.is_cleared()
			and s.room.alive_residents().is_empty())))
	_ok("...the doors open and the lights come on everywhere",
			_every(func(s: HauntRoomScene) -> bool: return (not s.room.is_locked() and not s._door_shut()
			and s.room.lights.all(func(l: OmniLight3D) -> bool: return l.visible))))
	_ok("every machine holds the same state", _digests_equal(),
			str(_machines.map(func(m: Dictionary) -> int: return (m.net as EstateNet).state.digest())))

	# What crossed the wire.
	var secs := float(Engine.get_physics_frames() - f0) / Engine.physics_ticks_per_second
	print("  what crossed the wire in %.1f s of play (bytes a second):" % secs)
	for pair in [["host", hn.bytes_out], ["client 1", c1.net.bytes_out]]:
		var parts: Array = []
		var total := 0
		for k in pair[1]:
			total += int(pair[1][k])
			parts.append("%s %d" % [k, roundi(int(pair[1][k]) / secs)])
		print("    %s sent %d B/s: %s" % [pair[0], roundi(total / secs), ", ".join(parts)])

	# A client leaves.
	var gone_id := c1.my_pid
	c1.net.leave()
	await _frames(10)
	_ok("a client leaving is gone from every other machine", _every(func(s: HauntRoomScene) -> bool:
			return (s == c1 or not s.players.puppets.has(gone_id))))
	for m in _machines:
		(m.view as Node).queue_free()
	await _frames(3)


func _id_named(s: HauntRoomScene, word: String) -> int:
	for id in s.ghost_by_id.size():
		var g := s.ghost(id)
		if g != null and String(g.name).to_lower().contains(word):
			return id
	return -1
