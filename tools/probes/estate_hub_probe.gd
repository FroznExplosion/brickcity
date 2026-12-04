extends SceneTree

## The estate hub's state, save, director, caretaker and scaling table
## (Docs/EstateHub.md 2-6 and 9), headless, no scene.
##
##     godot --headless --path . --script tools/probes/estate_hub_probe.gd
##
## What each check is for:
##   fresh      a new estate starts as section 2 says: relics sealed, wings dark,
##              windows whole, fuses ok, the rot door clear.
##   ops        each op does what the table says, and an op that makes no sense
##              now (board glass, rattle a sealed relic, end no mission) is
##              refused and changes nothing: the host is the one judge.
##   decay      a return runs the house down, a fix brings it back, never < 0;
##              rot growing over a door is not a fix.
##   save       the state round-trips through the file exactly; a missing, broken
##              or newer file starts fresh without overwriting; a layout grown
##              since the save gets its new pieces (section 3).
##   co-op      a client and the host wired by Callables (loopback_probe's way)
##              end with the same state after requests, director events and
##              ops delivered out of order (section 7).
##   director   rolls repeat from the seed (a reload rolls the same), a dark
##              wing waits, rot only at an open window and at 1.0 seals its
##              door, relics rattle only when stabilised and in danger, the
##              caretaker hints after a while with nothing fixed (section 4).
##   mission    a relic's mission starts once, the hub holds still while it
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
	_decay()
	_save()
	_coop()
	_director()
	_mission()
	_scaling()
	_caretaker()
	_end()


func _end() -> void:
	print("[estate-hub] %d ok, %d FAIL" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _fresh() -> void:
	var s := HubState.fresh(layout, 7)
	var d := s.data
	_ok("fresh: relics sealed, wings dark, windows whole, fuses ok, rot door clear",
			d.relics.values().all(func(v) -> bool: return v == "sealed")
			and d.wings.values().all(func(v) -> bool: return v == "dark")
			and s.panel("foyer_w1") == "intact" and s.panel("east_w1") == "intact"
			and d.fuses.values().all(func(v) -> bool: return v == "ok")
			and s.panel("east_door_rot") == "broken"
			and s.seq() == 0 and float(d.decay) == 0.0 and not s.in_mission())


func _ops() -> void:
	var s := HubState.fresh(layout, 7)
	var seen: Array = []
	s.committed.connect(func(q: int, op: String, a: Array) -> void: seen.append([q, op, a]))
	_ok("ops: glass cannot be boarded", not s.commit("panel_set", ["foyer_w1", "boarded"]))
	_ok("ops: a window breaks", s.commit("panel_set", ["foyer_w1", "broken"])
			and s.panel("foyer_w1") == "broken" and s.seq() == 1)
	_ok("ops: ...but not twice", not s.commit("panel_set", ["foyer_w1", "broken"]))
	_ok("ops: a broken window is boarded", s.commit("panel_set", ["foyer_w1", "boarded"])
			and s.panel("foyer_w1") == "boarded")
	_ok("ops: a boarded window can break again", s.commit("panel_set", ["foyer_w1", "broken"]))
	_ok("ops: a fuse blows and is fixed, once each",
			s.commit("fuse_set", ["foyer", "blown"]) and not s.commit("fuse_set", ["foyer", "blown"])
			and s.commit("fuse_set", ["foyer", "ok"]) and s.fuse("foyer") == "ok")
	var before := s.data.duplicate(true)
	var refused := [
		["rattle", ["brickwell"]], ["mission_end", ["brickwell", true]],
		["panel_set", ["no_such_window", "broken"]], ["panel_set", ["foyer_w2", "shattered"]],
		["relic_set", ["brickwell", "sealed"]], ["fly_away", []], ["visit", ["extra"]],
	]
	var all_refused := true
	for r in refused:
		if s.commit(r[0], r[1]):
			all_refused = false
			print("    accepted: ", r)
	_ok("ops: senseless ops are refused and change nothing (%d tried)" % refused.size(),
			all_refused and s.data == before and s.rejected >= refused.size())
	_ok("ops: each committed op was emitted once, numbered in order",
			seen.size() == s.seq() and seen.map(func(e) -> int: return e[0]) == range(1, s.seq() + 1))


func _decay() -> void:
	var s := HubState.fresh(layout, 7)
	s.commit("visit")
	s.commit("visit")
	var after_two := float(s.data.decay)
	s.commit("panel_set", ["foyer_w1", "broken"])
	s.commit("panel_set", ["foyer_w1", "boarded"])
	var after_fix := float(s.data.decay)
	for i in 6:
		s.commit("fuse_set", ["foyer", "blown"])
		s.commit("fuse_set", ["foyer", "ok"])
	_ok("decay: +1 a return, -0.5 a fix, never below 0 (%.1f, %.1f, %.1f)" % [
			after_two, after_fix, float(s.data.decay)],
			after_two == 2.0 and after_fix == 1.5 and float(s.data.decay) == 0.0)
	s.commit("visit")
	s.commit("panel_set", ["east_door_rot", "intact"])
	_ok("decay: rot growing over a door is no fix (%.1f)" % float(s.data.decay),
			float(s.data.decay) == 1.0)
	s.commit("panel_set", ["east_door_rot", "broken"])
	_ok("decay: ...and burning it off is (%.1f)" % float(s.data.decay), float(s.data.decay) == 0.5)


func _save() -> void:
	var s := HubState.fresh(layout, 1234)
	s.commit("visit")
	s.commit("panel_set", ["foyer_w2", "broken"])
	s.commit("rot_set", ["foyer_w2", 0.5])
	s.commit("fuse_set", ["east", "blown"])
	s.commit("say", ["hint_window"])
	s.commit("mission_start", ["brickwell"])
	_ok("save: written", s.save(DEV_SAVE) == OK and FileAccess.file_exists(DEV_SAVE))
	var back := HubState.load_or_fresh(DEV_SAVE, layout)
	var b: HubState = back.state
	_ok("save: read back exactly (seq %d, %d visits, mission %s)" % [b.seq(), int(b.data.visits), b.data.mission],
			back.why == "" and b.data == s.data,
			"%s\n    vs %s" % [JSON.stringify(b.data), JSON.stringify(s.data)])
	_ok("save: a missing file starts a new estate",
			HubState.load_or_fresh("user://dev/estate_hub_probe_none.json", layout).why == "missing")
	_write("user://dev/estate_hub_probe_bad.json", "{ not json")
	_ok("save: a broken file starts a new estate",
			HubState.load_or_fresh("user://dev/estate_hub_probe_bad.json", layout).why == "broken")
	var newer := s.data.duplicate(true)
	newer.format = HubState.FORMAT + 1
	_write("user://dev/estate_hub_probe_new.json", JSON.stringify(newer))
	_ok("save: a newer format is not read (and so not overwritten)",
			HubState.load_or_fresh("user://dev/estate_hub_probe_new.json", layout).why == "newer")
	var small := layout.duplicate(true)
	small.panels = (small.panels as Array).filter(func(p) -> bool: return p.id != "east_w1")
	var old := HubState.fresh(small, 1)
	old.commit("panel_set", ["foyer_w1", "broken"])
	old.save("user://dev/estate_hub_probe_old.json")
	var grown: HubState = HubState.load_or_fresh("user://dev/estate_hub_probe_old.json", layout).state
	_ok("save: a layout grown since gets its new window, the rest kept",
			grown.panel("east_w1") == "intact" and grown.panel("foyer_w1") == "broken")
	_ok("save: the real slot is under saves/estate/ (not written here)",
			HubState.save_path() == "user://saves/estate/slot1.json")


func _write(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)


func _coop() -> void:
	var host := HubState.fresh(layout, 99)
	var client := HubState.from_data(host.data, layout)
	client.is_host = false
	var wire: Array = []        # committed ops on their way to the client
	host.committed.connect(func(q: int, op: String, a: Array) -> void: wire.append([q, op, a.duplicate()]))
	client.send_to_host = func(op: String, a: Array) -> void: host.request(op, a)
	var flush := func(shuffle: bool) -> void:
		if shuffle:
			wire.reverse()
		for m in wire:
			client.apply(m[0], m[1], m[2])
		wire.clear()
	var dir := HubDirector.new(host, layout)
	dir.arrive()
	host.commit("panel_set", ["foyer_w1", "broken"])
	flush.call(false)
	var asked := client.request("panel_set", ["foyer_w1", "boarded"])
	_ok("co-op: a client's request changes nothing until the host says",
			not asked and client.seq() == host.seq() - 1)
	flush.call(false)
	_ok("co-op: ...then arrives as the host's op", client.panel("foyer_w1") == "boarded"
			and client.data == host.data)
	for i in 12:
		dir.roll_event()
	var gaps := client.gaps_seen
	flush.call(true)
	_ok("co-op: director events delivered backwards end the same (%d ops, %d held)" % [
			host.seq(), client.gaps_seen - gaps],
			client.data == host.data and client.gaps_seen > gaps)
	client.apply(3, "panel_set", ["foyer_w2", "broken"])
	_ok("co-op: an op seen twice is dropped", client.data == host.data)
	var late := HubState.from_data(host.data, layout)
	_ok("co-op: a late joiner from the dictionary is the same estate", late.data == host.data)


func _director() -> void:
	var a := _run_director(42)
	var b := _run_director(42)
	var c := _run_director(43)
	_ok("director: the same seed rolls the same (%d ops)" % a.size(), a == b and a.size() > 10)
	_ok("director: another seed rolls otherwise", a != c)

	var s := HubState.fresh(layout, 5)
	var dir := HubDirector.new(s, layout)
	dir.arrive()
	for i in 40:
		dir.roll_event()
	_ok("director: a dark wing waits (east_w1 %s, east fuse %s)" % [s.panel("east_w1"), s.fuse("east")],
			s.panel("east_w1") == "intact" and s.fuse("east") == "ok")
	var rot_ok := true
	for id in s.data.rot:
		if s.panel(id) != "broken":
			rot_ok = false
	_ok("director: rot sits only at windows left open", rot_ok)
	var full: Array = s.data.rot.keys().filter(func(id) -> bool: return s.rot(id) >= 1.0)
	_ok("director: rot at 1.0 grows over its door (%d windows full, door %s)" % [
			full.size(), s.panel("east_door_rot")],
			full.is_empty() or s.panel("east_door_rot") == "intact")

	var s2 := HubState.fresh(layout, 6)
	var d2 := HubDirector.new(s2, layout)
	var rattles := [0]
	s2.committed.connect(func(_q: int, op: String, _a: Array) -> void:
		if op == "rattle":
			rattles[0] += 1)
	for i in 30:
		d2.roll_event()
	var sealed_rattles: int = rattles[0]
	s2.commit("mission_start", ["brickwell"])
	d2.end_mission("brickwell", true)
	var calm_before: int = rattles[0]
	# A window of the east wing broken: the wing is in danger, the relic may rattle.
	if s2.panel("east_w1") != "broken":
		s2.commit("panel_set", ["east_w1", "broken"])
	for i in 30:
		d2.roll_event()
	_ok("director: a relic rattles only once stabilised and in danger (%d sealed, %d after)" % [
			sealed_rattles, rattles[0] - calm_before],
			sealed_rattles == 0 and rattles[0] > calm_before)

	var s3 := HubState.fresh(layout, 8)
	var d3 := HubDirector.new(s3, layout)
	var said: Array = []
	s3.committed.connect(func(_q: int, op: String, args: Array) -> void:
		if op == "say":
			said.append(args[0]))
	s3.commit("panel_set", ["foyer_w2", "broken"])
	d3._until_event = 1.0e9     # no events in the way
	for i in 59:
		d3.tick(1.0)
	var early := said.size()
	for i in 3:
		d3.tick(1.0)
	_ok("director: the caretaker hints after a minute with a window open (%s)" % [said],
			early == 0 and said == ["hint_window"])
	s3.commit("panel_set", ["foyer_w2", "boarded"])
	for i in 70:
		d3.tick(1.0)
	_ok("director: ...and not when all is fixed", said.size() == 1)
	_ok("director: more decay, sooner events (%.0f s fresh, %.0f s at decay 6)" % [
			_interval(0.0), _interval(6.0)], _interval(6.0) < _interval(0.0))


func _interval(decay: float) -> float:
	var s := HubState.fresh(layout, 3)
	s.data.decay = decay
	return HubDirector.new(s, layout).next_interval()


func _run_director(seed: int) -> Array:
	var s := HubState.fresh(layout, seed)
	var ops: Array = []
	s.committed.connect(func(q: int, op: String, a: Array) -> void: ops.append([q, op, a]))
	var dir := HubDirector.new(s, layout)
	dir.arrive()
	s.commit("mission_start", ["brickwell"])
	dir.end_mission("brickwell", true)
	dir.arrive()
	for i in 20:
		dir.roll_event()
	return ops


func _mission() -> void:
	var s := HubState.fresh(layout, 11)
	var dir := HubDirector.new(s, layout)
	dir.arrive()
	_ok("mission: starts from its relic", dir.start_mission("brickwell") and s.in_mission())
	_ok("mission: not twice at once", not dir.start_mission("brickwell"))
	var seq := s.seq()
	for i in 600:
		dir.tick(1.0)
	_ok("mission: the hub holds still while it runs (no visit, no events)",
			not s.commit("visit") and s.seq() == seq)
	_ok("mission: a loss stabilises nothing",
			dir.end_mission("brickwell", false) and s.relic("brickwell") == "sealed" and s.wing("east") == "dark")
	dir.start_mission("brickwell")
	_ok("mission: a win stabilises the relic and lights its wing",
			dir.end_mission("brickwell", true) and s.relic("brickwell") == "stabilised"
			and s.wing("east") == "lit" and not s.in_mission())
	var back := dir.arrive()
	_ok("mission: coming back runs the decay (%d events, visit %d)" % [back, int(s.data.visits)],
			back >= EstateScaling.ivalue("events_on_return", 1) and int(s.data.visits) == 2)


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
	var keys := ["arrive_first", "arrive", "window_broke", "window_boarded", "window_mended",
			"rot_grew", "door_sealed", "rot_burnt", "fuse_blew", "fuse_fixed", "relic_rattled",
			"wing_lit", "mission_won", "mission_lost", "hint_window", "hint_fuse", "hint_rot"]
	var missing := keys.filter(func(k) -> bool: return (c.lines.get(k, []) as Array).is_empty())
	_ok("caretaker: every key an op speaks under has lines (%d keys)" % keys.size(),
			missing.is_empty(), str(missing))
	var no_brief: Array = (layout.relics as Array).map(func(r) -> String: return r.id) \
			.filter(func(id) -> bool: return c.briefing(id).is_empty())
	_ok("caretaker: every relic has a briefing", no_brief.is_empty(), str(no_brief))
	var host := HubState.fresh(layout, 21)
	var client := HubState.from_data(host.data, layout)
	client.is_host = false
	var host_lines: Array = []
	var client_lines: Array = []
	host.committed.connect(func(q: int, op: String, a: Array) -> void:
		host_lines.append(c.line_for(q, op, a, host))
		client.apply(q, op, a))
	client.committed.connect(func(q: int, op: String, a: Array) -> void:
		client_lines.append(c.line_for(q, op, a, client)))
	var dir := HubDirector.new(host, layout)
	dir.arrive()
	for i in 10:
		dir.roll_event()
	host.commit("say", ["hint_window"])
	host.commit("say", ["hint_window"])
	var spoken := host_lines.filter(func(l: String) -> bool: return l != "")
	_ok("caretaker: host and client say the same lines (%d of %d ops spoke)" % [spoken.size(), host_lines.size()],
			host_lines == client_lines and spoken.size() >= 5)
	_ok("caretaker: a hint said twice moves on to its next line",
			host_lines[-1] != host_lines[-2] and host_lines[-1] != "")
	# The lambdas above hold host and client in a ring: undo it, or they leak.
	for st in [host, client]:
		for con in (st as HubState).committed.get_connections():
			(st as HubState).committed.disconnect(con.callable)
