class_name HubState
extends RefCounted
## Everything the estate hub remembers (Docs/EstateHub.md 2), kept in the Net
## chat's EstateState (`net.state`) under the prefix "hub/", and changed only by
## EstateNet commands, so save, late join and every machine's copy are one
## thing (Docs/EstateNet.md 3 and 8).
##
##   host     commit(op, args): checked against the hub's rules, then acted as
##            the command "hub_<op>" (net.act): numbered, sent to every client,
##            applied on every machine by the handler here. Solo is a host with
##            no clients, so this is the path.
##   client   request(op, args) asks the host (net.ask "hub_ask"); the host
##            judges it like its own and the command comes back.
##
## Panels: the state is the hub's, the look House's, the command the Net's:
## EstatePanelState's `panel_set [id, state]`, state "intact" | "broken" |
## "boarded" in "panel/<id>" (Docs/EstateNet.md 8.2), which shows each
## committed change on every machine (EstatePanels.show_state). The hub's ops
## may still say it as a bool (the story file, the director): true breaks,
## false mends -- boards for a window, intact for anything else.
##
## Keys: hub/format, hub/visits, hub/relic/<id> ("sealed" | "stabilised"),
## hub/wing/<id> ("dark" | "lit"), hub/fuse/<id> ("ok" | "blown"),
## hub/rot/<id> (0..1), hub/decay/<wing> (0..1, only ever rises: the
## ghost's decay, Docs/EstateStory.md 2.2; the house cannot be restored,
## user 2026-12-08), hub/furniture/<id> ("broken"; absent = intact:
## House's EstateRooms furniture, its look shown by the hub scene),
## hub/mission ({} or {relic, since_seq, tier}),
## hub/said/<key> (hints said), hub/beat/<id> (story beat run, at visit n).

## A hub command (or a hub panel's panel_set) was applied on this machine, in
## the host's order. `seq` is EstateNet's, the same on every machine.
signal committed(seq: int, op: String, args: Array)

const FORMAT := 1
const P := "hub/"
const OPS := ["panel_set", "fuse_set", "relic_set", "wing_set", "rot_set", "rattle",
		"mission_start", "mission_end", "visit", "say", "beat", "furniture_set", "decay_set"]
const FURNITURE_STATES := ["intact", "broken"]
const FUSE_STATES := ["ok", "blown"]

var net: EstateNet
var layout: Dictionary
## Panel id -> kind ("window", "rot", "bars", ...), from the layout.
var kinds := {}
## Panel id -> its wing id, from the layout ("" if none).
var panel_wing := {}
## House's panels in the scene, once attached: they draw what is committed.
var panels: EstatePanels = null
## The panels' command and state (the Net's).
var panel_state: EstatePanelState
var rejected := 0


func _init(estate_net: EstateNet, hub_layout: Dictionary) -> void:
	net = estate_net
	layout = hub_layout
	panel_state = EstatePanelState.new(net)
	for p in layout.get("panels", []):
		kinds[p.id] = p.get("kind", "window")
		panel_wing[p.id] = str(p.get("wing", ""))
		panel_state.add(p.id, kinds[p.id], p.get("start", "intact"))
	# The hub's own panel rules, on top of EstatePanelState's: checked for the
	# hub's ops and for a client's panel_ask alike.
	panel_state.check = panel_rule
	panel_state.changed.connect(_on_panel_changed)
	listen()
	net.applied.connect(_on_applied)


## Register (again) the hub's commands and requests, and its panels', on the
## net. A mission on the same net registers its own (its EstatePanelState
## takes panel_set over); the hub scene calls this when it comes back.
func listen() -> void:
	for op in OPS:
		if op != "panel_set":
			net.handle(StringName("hub_" + op), _on_command.bind(op))
	net.handle(&"hub_load", _on_load)
	net.on_request(&"hub_ask", _on_ask)
	panel_state.listen()


# --------------------------------------------------------------------------- reads

func value(key: String, default: Variant = null) -> Variant:
	return net.state.get_value(P + key, default)


## Has a hub been started or loaded into this state?
func is_started() -> bool:
	return net.state.has(P + "format")


func visits() -> int:
	return int(value("visits", 0))


func relic(id: String) -> String:
	return value("relic/" + id, "")


func wing(id: String) -> String:
	return value("wing/" + id, "")


## A piece of the hub's furniture: "intact" or "broken".
func furniture(id: String) -> String:
	return value("furniture/" + id, "intact")


## Every piece the state has broken.
func broken_furniture() -> Array:
	var out := []
	for k in net.state.keys_under(P + "furniture/"):
		out.append(String(k).trim_prefix(P + "furniture/"))
	return out


func fuse(id: String) -> String:
	return value("fuse/" + id, "")


func rot(id: String) -> float:
	return float(value("rot/" + id, 0.0))


## How far the ghost's decay has taken a wing: 0 (as the couple kept it) to 1.
func decay(wing_id: String) -> float:
	return float(value("decay/" + wing_id, 0.0))


## Relics back on their pedestals ("stabilised"), in any order.
func relics_back() -> int:
	var n := 0
	for r in layout.get("relics", []):
		if relic(String(r.id)) == "stabilised":
			n += 1
	return n


func said(key: String) -> int:
	return int(value("said/" + key, 0))


func beat_done(id: String) -> bool:
	return net.state.has(P + "beat/" + id)


func mission() -> Dictionary:
	return value("mission", {})


func in_mission() -> bool:
	return not mission().is_empty()


func panel_broken(id: String) -> bool:
	return panel(id) == "broken"


## Ever broken: a window broken or boarded.
func panel_was(id: String) -> bool:
	return panel(id) == "broken" or panel(id) == "boarded"


## The panel as the hub thinks of it. A window: "intact" (glass), "broken",
## "boarded" (mended after a break: House shows boards). A rot panel: "intact"
## while rot stands over its door, "broken" once burnt off (the door clear).
func panel(id: String) -> String:
	return panel_state.state_of(id)


## The hub's rules for a panel change, beyond EstatePanelState's. Bars on a
## wing door (House's kind "bars": no hit opens them) come off only when
## their wing is lit, and never go back (progress is never undone).
func panel_rule(id: String, state: String) -> bool:
	if kinds.get(id, "") == "bars":
		return state == "broken" and wing(panel_wing.get(id, "")) == "lit"
	return true


## The bars panels of a wing (the director takes them off when it is lit).
func bars_of(wing_id: String) -> Array:
	var out: Array = []
	for id in kinds:
		if kinds[id] == "bars" and panel_wing.get(id, "") == wing_id:
			out.append(id)
	return out


## Is a fuse's circuit lit? Its fuse ok and its wing lit (or always lit).
## The circuit's id is the fuse's (House's lamps by circuit). The hub scene
## shows it with EstateLevel.set_circuit.
func circuit_on(fuse_id: String) -> bool:
	if fuse(fuse_id) != "ok":
		return false
	for f in layout.get("fuses", []):
		if str(f.id) == fuse_id:
			var w := str(f.get("wing", ""))
			for wd in layout.get("wings", []):
				if str(wd.id) == w and bool(wd.get("always_lit", false)):
					return true
			return wing(w) == "lit"
	return false


## A hub op's panel state: the string, or the bool form (true breaks, false
## mends: boards for a window, intact for anything else). "" if neither.
func panel_word(id: String, v: Variant) -> String:
	if v is bool:
		if v:
			return "broken"
		return "boarded" if kinds.get(id, "") == "window" else "intact"
	if v is String or v is StringName:
		return String(v)
	return ""


# --------------------------------------------------------------------------- changes

## A local actor wants a change. Host: committed now (true if legal). Client:
## asked of the host; nothing changes here until its command comes back.
func request(op: String, args: Array = []) -> bool:
	if net.decides():
		return commit(op, args)
	net.ask(&"hub_ask", [op, args])
	return false


## Host only: check the hub's rules, then act the command. False (and nothing
## changes) when the op is not legal now.
func commit(op: String, args: Array = []) -> bool:
	assert(net.decides(), "HubState.commit on a client: use request()")
	if not legal(op, args):
		rejected += 1
		return false
	if op == "panel_set":
		panel_state.panel_set(String(args[0]), panel_word(String(args[0]), args[1]))
	else:
		net.act(StringName("hub_" + op), args)
	return true


## House's panels in the hub scene: their requests come here (the host
## judges, with the hub's rules), and every committed panel_set, a load or a
## late join shows on them.
func attach_panels(p: EstatePanels) -> void:
	panels = p
	panel_state.attach(p)
	p.commit = func(op: String, args: Array) -> void:
		if op == "panel_set" and args.size() == 2:
			request("panel_set", [String(args[0]), String(args[1])])


## The hub scene is going (a mission starts): its panels are no longer drawn.
func detach_panels() -> void:
	if panels != null and is_instance_valid(panels):
		panels.commit = Callable()
	panels = null
	panel_state.panels = null


## Show every hub panel as the state has it (after a load or a welcome).
func show_panels() -> void:
	panel_state.show_all()


## Is this op allowed in the state as it is? Only the host asks.
func legal(op: String, args: Array) -> bool:
	match op:
		"panel_set":
			# Break what stands, mend what is broken (glass gets boards).
			return args.size() == 2 and kinds.has(args[0]) \
					and panel_state.legal(String(args[0]), panel_word(String(args[0]), args[1]))
		"fuse_set":
			return args.size() == 2 and net.state.has(P + "fuse/" + str(args[0])) \
					and args[1] in FUSE_STATES and fuse(str(args[0])) != args[1]
		# Progress is never undone (user, 2026-12-04): a relic only ever becomes
		# stabilised, a wing only ever lit.
		"relic_set":
			return args.size() == 2 and relic(str(args[0])) == "sealed" and args[1] == "stabilised"
		"wing_set":
			return args.size() == 2 and wing(str(args[0])) == "dark" and args[1] == "lit"
		"rot_set":
			return args.size() == 2 and kinds.has(args[0]) and (args[1] is float or args[1] is int)
		"decay_set":
			# Decay only ever grows (the house cannot be restored, user 2026-12-08).
			return args.size() == 2 and wing(str(args[0])) != "" \
					and (args[1] is float or args[1] is int) \
					and clampf(float(args[1]), 0.0, 1.0) > decay(str(args[0]))
		"furniture_set":
			# Broken by a hit; mended (between missions) back to intact.
			return args.size() == 2 and str(args[0]) != "" and args[1] in FURNITURE_STATES \
					and furniture(str(args[0])) != args[1]
		"rattle":
			return args.size() == 1 and relic(str(args[0])) == "stabilised"
		"mission_start":
			# [relic] or [relic, tier] (Docs/HauntRun.md 13.1; medium when left out).
			return args.size() in [1, 2] and relic(str(args[0])) != "" and not in_mission() \
					and (args.size() == 1 or (args[1] is int or args[1] is float))
		"mission_end":
			return args.size() == 2 and in_mission() and mission().relic == args[0] and args[1] is bool
		"visit":
			return args.is_empty() and not in_mission()
		"say":
			return args.size() == 1 and args[0] is String
		"beat":
			return args.size() == 1 and args[0] is String and not beat_done(args[0])
	return false


## Host: a new estate from the layout (relics sealed, wings dark, windows
## whole, fuses ok, rot doors clear), replacing whatever hub state there was.
func start_new() -> void:
	net.act(&"hub_load", [fresh_data(layout)])


## The hub's part of the state as plain data: what is saved.
func to_data() -> Dictionary:
	var out := {}
	for k in net.state.keys_under(P):
		out[k] = net.state.get_value(k)
	for id in kinds:
		if net.state.has("panel/" + id):
			out["panel/" + id] = net.state.get_value("panel/" + id)
	return out.duplicate(true)


## The state of a new estate from a layout, as hub_load takes it.
static func fresh_data(hub_layout: Dictionary) -> Dictionary:
	var d := {P + "format": FORMAT, P + "visits": 0, P + "mission": {}}
	for r in hub_layout.get("relics", []):
		d[P + "relic/" + r.id] = "sealed"
	for w in hub_layout.get("wings", []):
		d[P + "wing/" + w.id] = "dark"
	for f in hub_layout.get("fuses", []):
		d[P + "fuse/" + f.id] = "ok"
	for p in hub_layout.get("panels", []):
		d["panel/" + p.id] = p.get("start", "intact")
	return d


## A save from before the string form: "panel/<id>" a bool, "panel/<id>/was"
## beside it. Turned into the state word.
static func _panels_fixed(d: Dictionary, hub_layout: Dictionary) -> Dictionary:
	var kind := {}
	for p in hub_layout.get("panels", []):
		kind["panel/" + p.id] = p.get("kind", "window")
	for k in d.keys():
		var s := String(k)
		if s.begins_with("panel/") and s.ends_with("/was"):
			continue
		if s.begins_with("panel/") and d[k] is bool:
			var was := bool(d.get(s + "/was", false))
			if d[k]:
				d[k] = "broken"
			else:
				d[k] = "boarded" if was and kind.get(s, "window") == "window" else "intact"
	for k in d.keys():
		if String(k).begins_with("panel/") and String(k).ends_with("/was"):
			d.erase(k)
	return d


# --------------------------------------------------------------------------- save

## EstateHub.md 3. Only the host saves. Default slot: user://saves/estate/slot1.json.
static func save_path(slot := "slot1") -> String:
	return UserPaths.SAVES + "estate/%s.json" % slot


func save(path: String) -> Error:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	var out := to_data()
	out["saved_at"] = Time.get_datetime_string_from_system(true)
	f.store_string(JSON.stringify(out, "\t"))
	return OK


## Host: load the save at `path` into the hub (one hub_load command, so every
## machine gets it), or start a new estate when there is none or it does not
## read. Returns "" | "missing" | "broken" | "newer". On "newer" the caller must
## not save over the file: the estate plays in memory only.
func load_or_new(path: String) -> String:
	var why := ""
	var d := {}
	if not FileAccess.file_exists(path):
		why = "missing"
	else:
		var json := JSON.new()
		if json.parse(FileAccess.get_file_as_string(path)) != OK or not json.data is Dictionary \
				or not (json.data as Dictionary).has(P + "format"):
			why = "broken"
		elif int(json.data[P + "format"]) > FORMAT:
			why = "newer"
		else:
			d = _fit(_panels_fixed(_numbers_fixed(json.data), layout), layout)
	if why != "":
		d = fresh_data(layout)
	net.act(&"hub_load", [d])
	return why


## JSON reads every number back as a float; these are ints.
static func _numbers_fixed(d: Dictionary) -> Dictionary:
	d.erase("saved_at")
	for k in d.keys():
		var s := String(k)
		if s == P + "format" or s == P + "visits" or s.begins_with(P + "said/") or s.begins_with(P + "beat/"):
			d[k] = int(d[k])
	var m: Dictionary = d.get(P + "mission", {})
	if m.has("since_seq"):
		m.since_seq = int(m.since_seq)
	if m.has("tier"):
		m.tier = int(m.tier)
	return d


## A layout grown since the save (a new window, a new relic): add what is
## missing with its starting state; drop what the layout no longer has.
static func _fit(d: Dictionary, hub_layout: Dictionary) -> Dictionary:
	var want := fresh_data(hub_layout)
	for k in want:
		if not d.has(k):
			d[k] = want[k]
	for k in d.keys():
		var s := String(k)
		var grouped := s.begins_with(P + "relic/") or s.begins_with(P + "wing/") \
				or s.begins_with(P + "fuse/") or s.begins_with("panel/")
		if grouped and not want.has(k):
			d.erase(k)
	return d


# --------------------------------------------------------------------------- handlers (every machine)

func _on_command(args: Array, _from: int, op: String) -> void:
	var st := net.state
	match op:
		"fuse_set":
			st.set_value(P + "fuse/" + str(args[0]), args[1])
		"relic_set":
			st.set_value(P + "relic/" + str(args[0]), args[1])
		"wing_set":
			st.set_value(P + "wing/" + str(args[0]), args[1])
		"rot_set":
			var v := clampf(float(args[1]), 0.0, 1.0)
			if v <= 0.0:
				st.erase(P + "rot/" + str(args[0]))
			else:
				st.set_value(P + "rot/" + str(args[0]), v)
		"decay_set":
			st.set_value(P + "decay/" + str(args[0]), clampf(float(args[1]), 0.0, 1.0))
		"rattle":
			pass
		"mission_start":
			st.set_value(P + "mission", {"relic": args[0], "since_seq": net.seq,
					"tier": clampi(int(args[1]), 0, 3) if args.size() > 1 else 1})
		"mission_end":
			st.set_value(P + "mission", {})
		"visit":
			st.set_value(P + "visits", visits() + 1)
		"say":
			st.set_value(P + "said/" + str(args[0]), said(str(args[0])) + 1)
		"beat":
			st.set_value(P + "beat/" + str(args[0]), visits())
		"furniture_set":
			if args[1] == "broken":
				st.set_value(P + "furniture/" + str(args[0]), "broken")
			else:
				st.erase(P + "furniture/" + str(args[0]))


## Every machine, in the panel_set command (EstatePanelState has set the
## state and shown the look): a window boarded grows no more rot.
func _on_panel_changed(id: String, state: String) -> void:
	if state != "broken" and kinds.get(id, "") == "window":
		net.state.erase(P + "rot/" + id)


func _on_load(args: Array, _from: int) -> void:
	var st := net.state
	for k in st.keys_under(P):
		st.erase(k)
	for id in kinds:
		st.erase("panel/" + id)
	var d: Dictionary = _panels_fixed((args[0] as Dictionary).duplicate(true), layout)
	for k in d:
		st.set_value(k, d[k])
	show_panels()


## Host: a client asked for a hub change; judged exactly like the host's own.
func _on_ask(args: Array, _from: int) -> void:
	if args.size() == 2 and args[0] is String and args[1] is Array:
		commit(args[0], args[1])


func _on_applied(name: StringName, args: Array, _from: int) -> void:
	var s := String(name)
	if s == "panel_set":
		if kinds.has(String(args[0])):
			committed.emit(net.seq, "panel_set", args)
	elif s.begins_with("hub_") and s != "hub_load":
		committed.emit(net.seq, s.substr(4), args)
