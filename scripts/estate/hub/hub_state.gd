class_name HubState
extends RefCounted
## Everything the estate hub remembers (Docs/EstateHub.md 2): one plain
## dictionary the host owns, changed only by ops.
##
## Every change is an op -- a name and a few plain values -- and goes through
## one place:
##
##   host     commit(op, args): checked, applied, numbered (`seq`), emitted as
##            `committed`. Solo is a host with no clients, so this is the path.
##   client   request(op, args) hands the op to `send_to_host` and changes
##            nothing; the host's committed op comes back through apply().
##
## The scene draws from `data` after each op and never keeps a second copy.
## `data` is also the save (EstateHub.md 3) and the hub's part of the Net
## chat's EstateState (late join gets it whole, then the ops after its seq).

## An op was committed (host) or received and applied (client), in order.
signal committed(seq: int, op: String, args: Array)

const FORMAT := 1
const OPS := ["panel_set", "fuse_set", "relic_set", "wing_set", "rot_set", "rattle",
		"mission_start", "mission_end", "visit", "say"]
const PANEL_STATES := ["intact", "broken", "boarded"]
const FUSE_STATES := ["ok", "blown"]
const RELIC_STATES := ["sealed", "stabilised"]
const WING_STATES := ["dark", "lit"]
## How much one fix takes off the decay, and one return puts on (4).
const DECAY_PER_VISIT := 1.0
const DECAY_PER_FIX := 0.5

var data := {}
## Panel id -> kind ("window", "rot", ...), from the layout; not saved.
var kinds := {}
var is_host := true
## Client: how a request reaches the host. Called with (op, args).
var send_to_host := Callable()
## Client: ops that arrived ahead of one still missing, keyed by seq.
var _held := {}
var rejected := 0
var gaps_seen := 0


## A new estate from the hub's layout (content data/estate_hub.json): every
## relic sealed, every wing dark, every panel intact, every fuse ok.
static func fresh(layout: Dictionary, seed: int = 1) -> HubState:
	var s := HubState.new()
	s.set_layout(layout)
	var panels := {}
	for p in layout.get("panels", []):
		panels[p.id] = p.get("start", "intact")
	var fuses := {}
	for f in layout.get("fuses", []):
		fuses[f.id] = "ok"
	var relics := {}
	for r in layout.get("relics", []):
		relics[r.id] = "sealed"
	var wings := {}
	for w in layout.get("wings", []):
		wings[w.id] = "dark"
	s.data = {
		"format": FORMAT, "visits": 0, "seq": 0, "rng": seed, "decay": 0.0,
		"relics": relics, "wings": wings, "panels": panels, "fuses": fuses,
		"rot": {}, "mission": {}, "said": {},
	}
	return s


static func from_data(d: Dictionary, layout: Dictionary) -> HubState:
	var s := HubState.new()
	s.set_layout(layout)
	s.data = d.duplicate(true)
	return s


func set_layout(layout: Dictionary) -> void:
	kinds.clear()
	for p in layout.get("panels", []):
		kinds[p.id] = p.get("kind", "window")


func seq() -> int:
	return int(data.get("seq", 0))


func panel(id: String) -> String:
	return data.panels.get(id, "")


func fuse(id: String) -> String:
	return data.fuses.get(id, "")


func relic(id: String) -> String:
	return data.relics.get(id, "")


func wing(id: String) -> String:
	return data.wings.get(id, "")


func rot(id: String) -> float:
	return float(data.rot.get(id, 0.0))


func in_mission() -> bool:
	return not (data.mission as Dictionary).is_empty()


## A local actor wants a change. Host: committed now (true if legal). Client:
## sent to the host, nothing changes here; returns false.
func request(op: String, args: Array = []) -> bool:
	if is_host:
		return commit(op, args)
	if send_to_host.is_valid():
		send_to_host.call(op, args)
	return false


## Host only: check, apply, number, emit. False (and nothing changes) when the
## op is not legal now.
func commit(op: String, args: Array = []) -> bool:
	assert(is_host, "HubState.commit on a client: use request()")
	if not legal(op, args):
		rejected += 1
		return false
	data.seq = seq() + 1
	_apply(op, args)
	committed.emit(seq(), op, args)
	return true


## Client: a committed op from the host. Applied in seq order; one that comes
## early is held until the gap fills. A repeat (seq already seen) is dropped.
func apply(at_seq: int, op: String, args: Array) -> void:
	if at_seq <= seq():
		return
	if at_seq > seq() + 1:
		gaps_seen += 1
		_held[at_seq] = [op, args]
		return
	data.seq = at_seq
	_apply(op, args)
	committed.emit(at_seq, op, args)
	while _held.has(seq() + 1):
		var next: Array = _held[seq() + 1]
		_held.erase(seq() + 1)
		data.seq = seq() + 1
		_apply(next[0], next[1])
		committed.emit(seq(), next[0], next[1])


## Is this op allowed in the state as it is? Only the host asks.
func legal(op: String, args: Array) -> bool:
	match op:
		"panel_set":
			if args.size() != 2 or not data.panels.has(args[0]) or not args[1] in PANEL_STATES:
				return false
			var now: String = data.panels[args[0]]
			# Boarding needs a hole; breaking needs something standing.
			if args[1] == "boarded":
				return now == "broken"
			if args[1] == "broken":
				return now != "broken"
			return now != "intact"
		"fuse_set":
			return args.size() == 2 and data.fuses.has(args[0]) and args[1] in FUSE_STATES \
					and data.fuses[args[0]] != args[1]
		"relic_set":
			return args.size() == 2 and data.relics.has(args[0]) and args[1] in RELIC_STATES \
					and data.relics[args[0]] != args[1]
		"wing_set":
			return args.size() == 2 and data.wings.has(args[0]) and args[1] in WING_STATES \
					and data.wings[args[0]] != args[1]
		"rot_set":
			return args.size() == 2 and data.panels.has(args[0]) and (args[1] is float or args[1] is int)
		"rattle":
			return args.size() == 1 and data.relics.get(args[0], "") == "stabilised"
		"mission_start":
			return args.size() == 1 and data.relics.has(args[0]) and not in_mission()
		"mission_end":
			return args.size() == 2 and in_mission() and data.mission.relic == args[0] and args[1] is bool
		"visit":
			return args.is_empty() and not in_mission()
		"say":
			return args.size() == 1 and args[0] is String
	return false


func _apply(op: String, args: Array) -> void:
	match op:
		"panel_set":
			var before: String = data.panels[args[0]]
			data.panels[args[0]] = args[1]
			if args[1] == "boarded":
				data.rot.erase(args[0])
				_ease()
			elif args[1] == "broken":
				if kinds.get(args[0], "") == "rot":
					_ease()                       # rot burnt off its door
			elif args[1] == "intact" and before != "intact" and kinds.get(args[0], "") != "rot":
				# A window or wall mended. (A rot panel turning intact is rot
				# growing over its door: no fix.)
				data.rot.erase(args[0])
				_ease()
		"fuse_set":
			data.fuses[args[0]] = args[1]
			if args[1] == "ok":
				_ease()
		"relic_set":
			data.relics[args[0]] = args[1]
		"wing_set":
			data.wings[args[0]] = args[1]
		"rot_set":
			var v := clampf(float(args[1]), 0.0, 1.0)
			if v <= 0.0:
				data.rot.erase(args[0])
			else:
				data.rot[args[0]] = v
		"rattle":
			pass
		"mission_start":
			data.mission = {"relic": args[0], "since_seq": seq()}
		"mission_end":
			data.mission = {}
		"visit":
			data.visits = int(data.visits) + 1
			data.decay = float(data.decay) + DECAY_PER_VISIT
		"say":
			data.said[args[0]] = int(data.said.get(args[0], 0)) + 1


func _ease() -> void:
	data.decay = maxf(0.0, float(data.decay) - DECAY_PER_FIX)


# --------------------------------------------------------------------------- save

## EstateHub.md 3. Only the host saves. Default slot: user://saves/estate/slot1.json.
static func save_path(slot := "slot1") -> String:
	return UserPaths.SAVES + "estate/%s.json" % slot


func save(path: String) -> Error:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	var out := data.duplicate(true)
	out["saved_at"] = Time.get_datetime_string_from_system(true)
	f.store_string(JSON.stringify(out, "\t"))
	return OK


## The save at `path`, or a fresh estate when there is none or it does not
## read. {"state": HubState, "why": "" | "missing" | "broken" | "newer"}.
## A newer format is not overwritten: the caller plays it in memory only.
static func load_or_fresh(path: String, layout: Dictionary, seed: int = 1) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"state": fresh(layout, seed), "why": "missing"}
	var json := JSON.new()
	var parsed = json.data if json.parse(FileAccess.get_file_as_string(path)) == OK else null
	if not parsed is Dictionary or not (parsed as Dictionary).has("panels"):
		return {"state": fresh(layout, seed), "why": "broken"}
	if int(parsed.get("format", 0)) > FORMAT:
		return {"state": fresh(layout, seed), "why": "newer"}
	parsed.erase("saved_at")
	var s := from_data(_numbers_fixed(parsed), layout)
	s._fit(layout)
	return {"state": s, "why": ""}


## JSON reads every number back as a float; seq, visits and rng are ints.
static func _numbers_fixed(d: Dictionary) -> Dictionary:
	for k in ["format", "visits", "seq", "rng"]:
		if d.has(k):
			d[k] = int(d[k])
	for k in d.get("said", {}):
		d.said[k] = int(d.said[k])
	if (d.get("mission", {}) as Dictionary).has("since_seq"):
		d.mission.since_seq = int(d.mission.since_seq)
	return d


## A layout grown since the save (a new window, a new relic): add what is
## missing with its starting state; drop what the layout no longer has.
func _fit(layout: Dictionary) -> void:
	var fresh_one := HubState.fresh(layout).data
	for group in ["panels", "fuses", "relics", "wings"]:
		var have: Dictionary = data.get(group, {})
		var want: Dictionary = fresh_one[group]
		for id in want:
			if not have.has(id):
				have[id] = want[id]
		for id in have.keys():
			if not want.has(id):
				have.erase(id)
		data[group] = have
	for group in ["rot", "said", "mission"]:
		if not data.has(group):
			data[group] = {}
