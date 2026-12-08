extends SceneTree

## The estate hub's state, save, story beats, caretaker and scaling table
## (Docs/EstateHub.md 2-6 and 9) on the Net chat's EstateNet, headless, no
## scene.
##
##     godot --headless --path . --script tools/probes/estate_hub_probe.gd
##
## What each check is for:
##   fresh      a new estate starts as section 2 says: relics sealed, wings dark,
##              windows whole, fuses ok, the rot door clear.
##   ops        each op does what the table says, panels in the bool form agreed
##              with House (true breaks, false mends: a window mended shows
##              boards), and an op that makes no sense now (mend glass, rattle a
##              sealed relic, end no mission) is refused and changes nothing:
##              the host is the one judge.
##   progress   what a mission won is never undone: a stabilised relic cannot
##              be sealed again, a lit wing cannot go dark (user, 2026-12-04).
##   save       the hub's part of the state round-trips through the file
##              exactly; a missing, broken or newer file starts fresh; a layout
##              grown since the save gets its new pieces (section 3).
##   co-op      host and client on EstateNet's loopback: a client's request
##              changes nothing until the host's command comes back, a refused
##              one never does, a mission and story beats leave both machines'
##              states equal (EstateState.digest), and a late joiner's welcome
##              is the same estate (section 7, Docs/EstateNet.md 8).
##   story      the house gets worse only by story beats, never by time: each
##              runs once when its conditions hold (also after a reload),
##              timed ones only that far into a visit, ops that no longer make
##              sense skipped; relics rattle only when stabilised and in
##              danger; the caretaker hints after a while with nothing fixed (4).
##   decay      the ghost's decay (Docs/EstateStory.md 2.2) only ever grows,
##              since the house cannot be restored (user, 2026-12-08); it
##              survives a save; a beat keyed by "relics_back" waits for that
##              many relics, any of them; the shipped decay beats run on this
##              layout without one refused op (a beat naming a window or a
##              wing the hub does not have would be skipped silently).
##   mission   a relic's mission starts once, the hub holds still while it
##              runs, a win stabilises the relic and lights its wing (5).
##   scaling    the table reads by player count, clamps past 4 and under 1, and
##              the shipped file agrees with the doc's defaults (6).
##   caretaker  every key an op can speak under has lines, every relic has a
##              briefing, and host and client pick the same line (9).
##
## Writes only user://dev/estate_hub_probe*.json.

const LAYOUT_REL := "data/estate_hub.json"
const DEV_SAVE := "user://dev/estate_hub_probe.json"

var _pass := 0
var _fail := 0
var layout := {}
var _nets: Array[EstateNet] = []
var _hubs: Array[HubState] = []


func _ok(what: String, cond: bool, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  ok   ", what)
	else:
		_fail += 1
		print("  FAIL ", what, ("  -- " + detail) if detail != "" else "")


func _init() -> void:
	var path := ContentPacks.resolve(LAYOUT_REL)
	layout = JSON.parse_string(FileAccess.get_file_as_string(path)) if path != "" else {}
	_ok("the hub layout reads (%s)" % path, layout is Dictionary and not layout.is_empty())
	if layout.is_empty():
		_end()
		return
	_fresh()
	_ops()
	_house_panels()
	_progress()
	_save()
	_coop()
	_story()
	_decay()
	_mission()
	_scaling()
	_caretaker()
	_end()


func _end() -> void:
	# The checks' lambdas hold the states they listen to: undo the rings, or they leak.
	for h in _hubs:
		for con in h.committed.get_connections():
			h.committed.disconnect(con.callable)
	_hubs.clear()
	for n in _nets:
		n.leave()          # closes the loopback links, which hold each other
	for n in _nets:
		n.free()
	print("[estate-hub] %d ok, %d FAIL" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


## A solo estate (a host with no clients), started fresh.
func _solo() -> HubState:
	var n := EstateNet.new()
	_nets.append(n)
	var s := HubState.new(n, layout)
	_hubs.append(s)
	s.start_new()
	return s


## A host and a client on the loopback; the client welcomed. [host, client].
func _pair() -> Array:
	var hn := EstateNet.new()
	var cn := EstateNet.new()
	_nets.append_array([hn, cn])
	var host := HubState.new(hn, layout)
	var client := HubState.new(cn, layout)
	_hubs.append_array([host, client])
	host.start_new()
	EstateNet.loopback(hn, cn)
	_pump([hn, cn])
	return [host, client]


func _pump(nets: Array) -> void:
	for i in 6:
		for n in nets:
			(n as EstateNet).poll()


func _fresh() -> void:
	var s := _solo()
	_ok("fresh: relics sealed, wings dark, windows whole, fuses ok, rot door clear",
			s.is_started() and s.relic("brickwell") == "sealed" and s.wing("east") == "dark"
			and s.wing("foyer") == "dark"
			and s.panel("foyer_w1") == "intact" and s.panel("east_w1") == "intact"
			and s.fuse("foyer") == "ok" and s.fuse("east") == "ok"
			and s.panel("east_door_rot") == "broken" and s.visits() == 0 and not s.in_mission())


func _ops() -> void:
	var s := _solo()
	var seen: Array = []
	s.committed.connect(func(q: int, op: String, a: Array) -> void: seen.append([q, op, a]))
	_ok("ops: glass cannot be mended", not s.commit("panel_set", ["foyer_w1", false]))
	_ok("ops: a window breaks", s.commit("panel_set", ["foyer_w1", true])
			and s.panel("foyer_w1") == "broken")
	_ok("ops: ...but not twice", not s.commit("panel_set", ["foyer_w1", true]))
	_ok("ops: a broken window mended shows boards", s.commit("panel_set", ["foyer_w1", false])
			and s.panel("foyer_w1") == "boarded" and s.panel_was("foyer_w1"))
	_ok("ops: a boarded window can break again", s.commit("panel_set", ["foyer_w1", true]))
	_ok("ops: rot grows back over its door, and is burnt off",
			s.commit("panel_set", ["east_door_rot", false]) and s.panel("east_door_rot") == "intact"
			and s.commit("panel_set", ["east_door_rot", true]) and s.panel("east_door_rot") == "broken")
	_ok("ops: a fuse blows and is fixed, once each",
			s.commit("fuse_set", ["foyer", "blown"]) and not s.commit("fuse_set", ["foyer", "blown"])
			and s.commit("fuse_set", ["foyer", "ok"]) and s.fuse("foyer") == "ok")
	var before := s.to_data()
	var refused := [
		["rattle", ["brickwell"]], ["mission_end", ["brickwell", true]],
		["panel_set", ["no_such_window", true]], ["panel_set", ["foyer_w2", "shattered"]],
		["fuse_set", ["attic", "blown"]], ["fly_away", []], ["visit", ["extra"]],
	]
	var all_refused := true
	for r in refused:
		if s.commit(r[0], r[1]):
			all_refused = false
			print("    accepted: ", r)
	_ok("ops: senseless ops are refused and change nothing (%d tried)" % refused.size(),
			all_refused and s.to_data() == before and s.rejected >= refused.size())
	var seqs: Array = seen.map(func(e) -> int: return e[0])
	var ordered := true
	for i in range(1, seqs.size()):
		ordered = ordered and seqs[i] > seqs[i - 1]
	_ok("ops: each committed op was emitted once, in the net's order (%d)" % seen.size(),
			seen.size() == 7 and ordered)


func _house_panels() -> void:
	# House's EstatePanels keeps no state; attached, its requests go through the
	# hub (the host judges) and committed panels show on it. No shell here: the
	# looks themselves are House's probe's; this checks the wiring.
	var s := _solo()
	var hp := EstatePanels.new()
	s.attach_panels(hp)
	hp.panel_set("foyer_w1", true)
	var broke := s.panel("foyer_w1")
	hp.panel_board("foyer_w1")
	var boarded := s.panel("foyer_w1")
	hp.panel_board("foyer_w2")      # glass cannot be boarded: refused by the hub
	_ok("house panels: their requests go through the hub (%s, then %s; glass refused)" % [broke, boarded],
			broke == "broken" and boarded == "boarded" and s.panel("foyer_w2") == "intact")
	hp.free()
	s.panels = null


func _progress() -> void:
	var s := _solo()
	var dir := HubDirector.new(s, layout)
	s.commit("mission_start", ["brickwell"])
	dir.end_mission("brickwell", true)
	_ok("progress: a stabilised relic is never sealed again",
			not s.commit("relic_set", ["brickwell", "sealed"]) and s.relic("brickwell") == "stabilised")
	_ok("progress: a lit wing never goes dark",
			not s.commit("wing_set", ["east", "dark"]) and s.wing("east") == "lit")
	s.commit("mission_start", ["brickwell"])
	dir.end_mission("brickwell", false)
	_ok("progress: losing a replay takes nothing away",
			s.relic("brickwell") == "stabilised" and s.wing("east") == "lit")


func _save() -> void:
	var s := _solo()
	s.commit("visit")
	s.commit("panel_set", ["foyer_w2", true])
	s.commit("rot_set", ["foyer_w2", 0.5])
	s.commit("fuse_set", ["east", "blown"])
	s.commit("say", ["hint_window"])
	s.commit("beat", ["probe_beat"])
	s.commit("mission_start", ["brickwell"])
	_ok("save: written", s.save(DEV_SAVE) == OK and FileAccess.file_exists(DEV_SAVE))
	var b := _loaded(DEV_SAVE)
	_ok("save: read back exactly (%d keys, mission %s)" % [b.to_data().size(), b.mission()],
			b.to_data() == s.to_data(),
			"%s\n    vs %s" % [JSON.stringify(b.to_data()), JSON.stringify(s.to_data())])
	# The difficulty the team went in at (Docs/HauntRun.md 13.1): medium when
	# mission_start names none, an int after a load.
	_ok("save: the mission's tier kept (%s)" % str(b.mission().get("tier")),
			typeof(b.mission().get("tier")) == TYPE_INT and int(b.mission().tier) == 1)
	_ok("save: a missing file starts a new estate",
			_loaded_why("user://dev/estate_hub_probe_none.json") == "missing")
	_write("user://dev/estate_hub_probe_bad.json", "{ not json")
	_ok("save: a broken file starts a new estate", _loaded_why("user://dev/estate_hub_probe_bad.json") == "broken")
	var newer := s.to_data()
	newer["hub/format"] = HubState.FORMAT + 1
	_write("user://dev/estate_hub_probe_new.json", JSON.stringify(newer))
	_ok("save: a newer format is not read (and so not overwritten)",
			_loaded_why("user://dev/estate_hub_probe_new.json") == "newer")
	var old := s.to_data()
	old.erase("panel/east_w1")
	old.erase("panel/east_w1/was")
	_write("user://dev/estate_hub_probe_old.json", JSON.stringify(old))
	var grown := _loaded("user://dev/estate_hub_probe_old.json")
	_ok("save: a layout grown since gets its new window, the rest kept",
			grown.panel("east_w1") == "intact" and grown.panel("foyer_w2") == "broken")
	_ok("save: the real slot is under saves/estate/ (not written here)",
			HubState.save_path() == "user://saves/estate/slot1.json")


func _loaded(path: String) -> HubState:
	var n := EstateNet.new()
	_nets.append(n)
	var s := HubState.new(n, layout)
	_hubs.append(s)
	s.load_or_new(path)
	return s


func _loaded_why(path: String) -> String:
	var n := EstateNet.new()
	_nets.append(n)
	return HubState.new(n, layout).load_or_new(path)


func _write(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)


func _coop() -> void:
	var pair := _pair()
	var host: HubState = pair[0]
	var client: HubState = pair[1]
	_ok("co-op: the client's welcome carries the estate",
			client.is_started() and client.net.state.digest() == host.net.state.digest())
	host.commit("panel_set", ["foyer_w1", true])
	_pump([host.net, client.net])
	var asked := client.request("panel_set", ["foyer_w1", false])
	_ok("co-op: a client's request changes nothing until the host says",
			not asked and client.panel("foyer_w1") == "broken")
	_pump([host.net, client.net])
	_ok("co-op: ...then arrives as the host's command", client.panel("foyer_w1") == "boarded"
			and host.panel("foyer_w1") == "boarded")
	client.request("relic_set", ["brickwell", "sealed"])
	client.request("panel_set", ["foyer_w2", false])
	_pump([host.net, client.net])
	_ok("co-op: a request the host refuses never happens",
			client.panel("foyer_w2") == "intact" and host.rejected >= 2)
	var dir := HubDirector.new(host, layout, HubDirector.load_story())
	dir.arrive()
	host.commit("mission_start", ["brickwell"])
	dir.end_mission("brickwell", true)
	dir.arrive()
	dir.arrive()
	dir.tick(30.0)
	_pump([host.net, client.net])
	_ok("co-op: a mission and story beats leave both states equal (%d commands)" % host.net.seq,
			client.net.state.digest() == host.net.state.digest() and client.wing("east") == "lit")
	var ln := EstateNet.new()
	_nets.append(ln)
	var late := HubState.new(ln, layout)
	EstateNet.loopback(host.net, ln)
	_pump([host.net, client.net, ln])
	_ok("co-op: a late joiner's welcome is the same estate",
			late.to_data() == host.to_data() and late.relic("brickwell") == "stabilised")


func _decay() -> void:
	var s := _solo()
	_ok("decay: a new estate has none", s.decay("foyer") == 0.0 and s.decay("east") == 0.0)
	var up := s.commit("decay_set", ["foyer", 0.4])
	var down := s.commit("decay_set", ["foyer", 0.2])
	var same := s.commit("decay_set", ["foyer", 0.4])
	var nowing := s.commit("decay_set", ["attic", 0.5])
	_ok("decay: it grows, never shrinks (the house cannot be restored), only on a wing it has",
			up and not down and not same and not nowing and is_equal_approx(s.decay("foyer"), 0.4))
	s.commit("decay_set", ["east", 3.0])
	_ok("decay: past 1 is 1", s.decay("east") == 1.0)
	s.save(DEV_SAVE)
	var back := _loaded(DEV_SAVE)
	_ok("decay: it survives a save", is_equal_approx(back.decay("foyer"), 0.4) and back.decay("east") == 1.0)

	# relics_back: any n relics, whichever.
	var s2 := _solo()
	var d2 := HubDirector.new(s2, layout, [
		{"id": "b_one", "when": {"relics_back": 1}, "ops": [["decay_set", ["foyer", 0.5]]]}])
	d2.arrive()
	var before := s2.beat_done("b_one")
	s2.commit("mission_start", ["brickwell"])
	d2.end_mission("brickwell", true)
	d2.arrive()
	_ok("decay: a relics_back beat waits for its relics (%d back)" % s2.relics_back(),
			not before and s2.beat_done("b_one") and s2.relics_back() == 1
			and is_equal_approx(s2.decay("foyer"), 0.5))

	# The shipped story on this layout: one relic home, an hour in the hub.
	var s3 := _solo()
	var d3 := HubDirector.new(s3, layout, HubDirector.load_story())
	d3.arrive()
	var first := s3.decay("east")
	s3.commit("mission_start", ["brickwell"])
	d3.end_mission("brickwell", true)
	d3.arrive()
	for i in 60:
		d3.tick(1.0)
	var ran := s3.net.state.keys_under(HubState.P + "beat/").size()
	_ok("decay: the shipped beats decay the house on arrival and after a relic (east %.2f -> %.2f, %d beats ran)" % [
			first, s3.decay("east"), ran],
			first > 0.0 and s3.decay("east") > first and s3.panel("east_w1") == "broken"
			and s3.fuse("foyer") == "blown")
	_ok("decay: ...with no op refused (%d refused)" % s3.rejected, s3.rejected == 0)


func _story() -> void:
	var story := HubDirector.load_story()
	_ok("story: the shipped beats read (%d)" % story.size(), story.size() >= 2)
	# Our own beats, so the checks do not hang on what the story file says.
	var beats := [
		{"id": "b_return", "when": {"visit": 2},
			"ops": [["panel_set", ["foyer_w1", true]], ["fuse_set", ["foyer", "blown"]]]},
		{"id": "b_won", "when": {"won": "brickwell"}, "after": 20,
			"ops": [["panel_set", ["east_w1", true]]]},
		{"id": "b_stale", "when": {"visit": 3},
			"ops": [["fuse_set", ["foyer", "ok"]], ["fuse_set", ["east", "blown"]]]},
	]
	var s := _solo()
	var dir := HubDirector.new(s, layout, beats)
	var rattles := [0]
	s.committed.connect(func(_q: int, op: String, _a: Array) -> void:
		if op == "rattle":
			rattles[0] += 1)
	dir.arrive()
	var seq := s.net.seq
	for i in 3600:
		dir.tick(1.0)
	_ok("story: an hour in the hub, nothing gets worse by itself",
			s.net.seq == seq and s.panel("foyer_w1") == "intact" and s.fuse("foyer") == "ok")
	var ran := dir.arrive()
	_ok("story: a beat runs when its visit comes (window %s, fuse %s)" % [
			s.panel("foyer_w1"), s.fuse("foyer")],
			ran == 1 and s.panel("foyer_w1") == "broken" and s.fuse("foyer") == "blown"
			and s.beat_done("b_return"))
	s.commit("panel_set", ["foyer_w1", false])
	s.commit("fuse_set", ["foyer", "ok"])
	s.commit("mission_start", ["brickwell"])
	dir.end_mission("brickwell", true)
	_ok("story: ...and only once (the window stays boarded)", s.panel("foyer_w1") == "boarded")
	dir.arrive()   # visit 3: b_stale; b_won waits for its seconds
	_ok("story: an op that no longer makes sense is skipped, the rest runs",
			s.fuse("foyer") == "ok" and s.fuse("east") == "blown" and s.beat_done("b_stale"))
	dir.tick(10.0)
	var early := s.panel("east_w1")
	dir.tick(11.0)
	_ok("story: a timed beat waits its seconds into the visit (%s at 10 s, %s at 21 s)" % [
			early, s.panel("east_w1")], early == "intact" and s.panel("east_w1") == "broken")
	_ok("story: the stabilised relic rattles when its wing is broken into (%d)" % rattles[0],
			rattles[0] == 1)

	# A reload runs nothing twice.
	s.save(DEV_SAVE)
	var back := _loaded(DEV_SAVE)
	var d2 := HubDirector.new(back, layout, beats)
	var seq2 := back.net.seq
	d2.arrive()
	d2.tick(30.0)
	_ok("story: after a reload no beat runs again (%d commands: the visit only)" % (back.net.seq - seq2),
			back.net.seq - seq2 == 1)

	# A sealed relic never rattles.
	var s2 := _solo()
	var r2 := [0]
	s2.committed.connect(func(_q: int, op: String, _a: Array) -> void:
		if op == "rattle":
			r2[0] += 1)
	var d3 := HubDirector.new(s2, layout, beats)
	d3.arrive()
	d3.arrive()
	_ok("story: a sealed relic does not rattle", r2[0] == 0 and s2.panel("foyer_w1") == "broken")

	var s3 := _solo()
	var d4 := HubDirector.new(s3, layout)
	var said: Array = []
	s3.committed.connect(func(_q: int, op: String, args: Array) -> void:
		if op == "say":
			said.append(args[0]))
	s3.commit("panel_set", ["foyer_w2", true])
	for i in 59:
		d4.tick(1.0)
	var none_yet := said.size()
	for i in 3:
		d4.tick(1.0)
	_ok("story: the caretaker hints after a minute with a window open (%s)" % [said],
			none_yet == 0 and said == ["hint_window"])
	s3.commit("panel_set", ["foyer_w2", false])
	for i in 70:
		d4.tick(1.0)
	_ok("story: ...and not when all is fixed", said.size() == 1)


func _mission() -> void:
	var s := _solo()
	var dir := HubDirector.new(s, layout)
	dir.arrive()
	_ok("mission: starts from its relic", dir.start_mission("brickwell") and s.in_mission())
	_ok("mission: not twice at once", not dir.start_mission("brickwell"))
	var seq := s.net.seq
	for i in 600:
		dir.tick(1.0)
	_ok("mission: the hub holds still while it runs (no visit, no beats)",
			not s.commit("visit") and s.net.seq == seq)
	_ok("mission: a loss stabilises nothing",
			dir.end_mission("brickwell", false) and s.relic("brickwell") == "sealed" and s.wing("east") == "dark")
	dir.start_mission("brickwell")
	_ok("mission: a win stabilises the relic and lights its wing",
			dir.end_mission("brickwell", true) and s.relic("brickwell") == "stabilised"
			and s.wing("east") == "lit" and not s.in_mission())
	dir.arrive()
	_ok("mission: coming back counts the visit (%d)" % s.visits(), s.visits() == 2)



func _scaling() -> void:
	EstateScaling.reload()
	_ok("scaling: by player count (waves %.1f / %.1f, lives %d / %d)" % [
			EstateScaling.value("wave_size", 1), EstateScaling.value("wave_size", 4),
			EstateScaling.ivalue("lives", 1), EstateScaling.ivalue("lives", 4)],
			EstateScaling.value("wave_size", 1) == 1.0 and EstateScaling.value("wave_size", 4) > 2.0
			and EstateScaling.ivalue("lives", 2) == 4)
	_ok("scaling: past 4 reads 4, under 1 reads 1",
			EstateScaling.value("ghost_count", 9) == EstateScaling.value("ghost_count", 4)
			and EstateScaling.value("ghost_count", 0) == EstateScaling.value("ghost_count", 1))
	var path := ContentPacks.resolve(EstateScaling.REL)
	var file: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path)).players
	var differ: Array = []
	for k in EstateScaling.DEFAULTS:
		if not file.has(k) or (file[k] as Array).map(func(v) -> float: return float(v)) \
				!= (EstateScaling.DEFAULTS[k] as Array).map(func(v) -> float: return float(v)):
			differ.append(k)
	_ok("scaling: the shipped table and the doc's defaults agree", differ.is_empty(), str(differ))
	_ok("scaling: the files name no key nobody reads", EstateScaling.unknown_keys.is_empty(),
			str(EstateScaling.unknown_keys))


func _caretaker() -> void:
	var c := HubCaretaker.load_lines()
	var keys := ["arrive_first", "arrive", "window_broke", "window_boarded",
			"rot_grew", "door_sealed", "rot_burnt", "fuse_blew", "fuse_fixed", "relic_rattled",
			"wing_lit", "mission_won", "mission_lost", "hint_window", "hint_fuse", "hint_rot"]
	var missing := keys.filter(func(k) -> bool: return (c.lines.get(k, []) as Array).is_empty())
	_ok("caretaker: every key an op speaks under has lines (%d keys)" % keys.size(),
			missing.is_empty(), str(missing))
	var no_brief: Array = (layout.relics as Array).map(func(r) -> String: return r.id) \
			.filter(func(id) -> bool: return c.briefing(id).is_empty())
	_ok("caretaker: every relic has a briefing", no_brief.is_empty(), str(no_brief))
	var pair := _pair()
	var host: HubState = pair[0]
	var client: HubState = pair[1]
	var host_lines: Array = []
	var client_lines: Array = []
	host.committed.connect(func(q: int, op: String, a: Array) -> void:
		host_lines.append(c.line_for(q, op, a, host)))
	client.committed.connect(func(q: int, op: String, a: Array) -> void:
		client_lines.append(c.line_for(q, op, a, client)))
	var dir := HubDirector.new(host, layout, HubDirector.load_story())
	dir.arrive()
	dir.arrive()
	host.commit("panel_set", ["foyer_w1", false])
	host.commit("mission_start", ["brickwell"])
	dir.end_mission("brickwell", true)
	dir.arrive()
	host.commit("say", ["hint_window"])
	host.commit("say", ["hint_window"])
	_pump([host.net, client.net])
	var spoken := host_lines.filter(func(l: String) -> bool: return l != "")
	_ok("caretaker: host and client say the same lines (%d of %d commands spoke)" % [
			spoken.size(), host_lines.size()],
			host_lines == client_lines and spoken.size() >= 5)
	_ok("caretaker: a hint said twice moves on to its next line",
			host_lines[-1] != host_lines[-2] and host_lines[-1] != "")
