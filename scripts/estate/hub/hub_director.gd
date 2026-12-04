class_name HubDirector
extends RefCounted
## The estate running down between missions (Docs/EstateHub.md 4), and the
## host's other hub decisions (a mission's start and end, 5). Host only: a
## client never makes one of these; it sees their ops arrive.
##
## Every roll comes from the state's seed and the op count (`seq`), never from
## a clock or a shared generator, so a save reloaded rolls the same and the
## director keeps nothing the save would lose.
##
## Events: a window breaks, rot grows at a window left open (and at 1.0 seals
## the door it leads to), a fuse blows, a stabilised relic rattles when its
## wing is in danger. A hint from the caretaker when something has stayed
## broken a while with nothing fixed.

## How the events are picked (to tune): weight, and whether it can happen now.
const WEIGHTS := {"window": 4.0, "fuse": 3.0, "rot": 3.0, "rattle": 2.0}
## A boarded window is a candidate to break again, but less likely than glass.
const BOARDED_WEIGHT := 0.35
const ROT_STEP := 0.25
## Rot over this, or a broken window, puts a wing (and its relic) in danger.
const DANGER_ROT := 0.5
## Seconds with something broken and nothing fixed before the caretaker hints.
const HINT_AFTER := 60.0
## The decay makes events come sooner (down to this fraction of the table's
## interval) and adds one event on return per this much decay.
const DECAY_FASTEST := 0.6
const DECAY_PER_EXTRA_EVENT := 3.0
const MAX_ON_RETURN := 6

var state: HubState
var layout: Dictionary
## Players in the team, for the scaling table. Set by the hub (Net's count).
var players := 1

var _until_event := -1.0
var _since_fix := 0.0
var _hinted := false
var _window_wing := {}     # window id -> wing id
var _rot_door := {}        # window id -> rot panel id
var _fuse_wing := {}
var _relic_wing := {}
var _always_lit := {}


func _init(s: HubState, hub_layout: Dictionary) -> void:
	state = s
	layout = hub_layout
	for p in layout.get("panels", []):
		if p.get("kind", "window") == "window":
			_window_wing[p.id] = p.get("wing", "")
			if p.has("rot_door"):
				_rot_door[p.id] = p.rot_door
	for f in layout.get("fuses", []):
		_fuse_wing[f.id] = f.get("wing", "")
	for r in layout.get("relics", []):
		_relic_wing[r.id] = r.get("wing", "")
	for w in layout.get("wings", []):
		if w.get("always_lit", false):
			_always_lit[w.id] = true
	state.committed.connect(_on_committed)


# --------------------------------------------------------------------------- host-run

## The team is back in the hub (or there for the first time): count the visit,
## run the decay. Returns how many events happened.
func arrive() -> int:
	if not state.commit("visit"):
		return 0
	_until_event = -1.0
	if int(state.data.visits) == 1:
		return 0             # the first time in, the house waits
	var n := EstateScaling.ivalue("events_on_return", players) \
			+ int(float(state.data.decay) / DECAY_PER_EXTRA_EVENT)
	var done := 0
	for i in mini(n, MAX_ON_RETURN):
		if roll_event() != "":
			done += 1
	return done


## Any player at the relic: the whole team goes. False if a mission is on.
func start_mission(relic: String) -> bool:
	return state.commit("mission_start", [relic])


## The host's MissionRun saw the mission end. A win stabilises the relic and
## lights its wing.
func end_mission(relic: String, won: bool) -> bool:
	if not state.commit("mission_end", [relic, won]):
		return false
	if won:
		state.commit("relic_set", [relic, "stabilised"])
		var w: String = _relic_wing.get(relic, "")
		if w != "":
			state.commit("wing_set", [w, "lit"])
	return true


## Time in the hub (host, each frame or tick). Rolls an event when its time
## comes, and the caretaker's hint.
func tick(delta: float) -> void:
	if state.in_mission():
		return
	if _until_event < 0.0:
		_until_event = next_interval()
	_until_event -= delta
	if _until_event <= 0.0:
		roll_event()
		_until_event = next_interval()
	_since_fix += delta
	if not _hinted and _since_fix >= HINT_AFTER:
		var key := hint_key()
		if key != "":
			_hinted = true
			state.commit("say", [key])


## Seconds to the next event: the table's interval, shortened by the decay,
## ±30 % from the roll.
func next_interval() -> float:
	var base := EstateScaling.value("hub_event_every", players)
	var faster := maxf(DECAY_FASTEST, 1.0 - 0.08 * float(state.data.decay))
	return base * faster * _rng(0x7110).randf_range(0.7, 1.3)


## Pick and commit one event. Returns its name, "" if nothing could happen.
## An event with nothing to pick is not offered; three tries at most.
func roll_event() -> String:
	for attempt in 3:
		var offers := {}
		for kind in WEIGHTS:
			if not _targets(kind).is_empty():
				offers[kind] = WEIGHTS[kind]
		if offers.is_empty():
			return ""
		var rng := _rng(attempt)
		var kind := _pick(offers, rng)
		if _do(kind, rng):
			return kind
	return ""


## The caretaker's hint for what has stayed broken, "" when nothing is.
func hint_key() -> String:
	for id in _window_wing:
		if state.panel(id) == "broken":
			return "hint_window"
	for id in _fuse_wing:
		if state.fuse(id) == "blown":
			return "hint_fuse"
	for id in _rot_door.values():
		if state.panel(id) == "intact":
			return "hint_rot"
	return ""


## Does this wing have a broken window, or rot past DANGER_ROT?
func wing_in_danger(wing: String) -> bool:
	for id in _window_wing:
		if _window_wing[id] == wing and (state.panel(id) == "broken" or state.rot(id) > DANGER_ROT):
			return true
	return false


# --------------------------------------------------------------------------- events

## What each event could pick now, with a weight each.
func _targets(kind: String) -> Dictionary:
	var out := {}
	match kind:
		"window":
			for id in _window_wing:
				if not _wing_open(_window_wing[id]):
					continue
				var p := state.panel(id)
				if p == "intact":
					out[id] = 1.0
				elif p == "boarded":
					out[id] = BOARDED_WEIGHT
		"rot":
			for id in _window_wing:
				if state.panel(id) == "broken" and state.rot(id) < 1.0:
					out[id] = 1.0
		"fuse":
			for id in _fuse_wing:
				if state.fuse(id) == "ok" and _wing_open(_fuse_wing[id]):
					out[id] = 1.0
		"rattle":
			for id in _relic_wing:
				if state.relic(id) == "stabilised" and wing_in_danger(_relic_wing[id]):
					out[id] = 1.0
	return out


func _do(kind: String, rng: RandomNumberGenerator) -> bool:
	var id := _pick(_targets(kind), rng)
	if id == "":
		return false
	match kind:
		"window":
			return state.commit("panel_set", [id, "broken"])
		"fuse":
			return state.commit("fuse_set", [id, "blown"])
		"rattle":
			return state.commit("rattle", [id])
		"rot":
			var grown := minf(1.0, state.rot(id) + ROT_STEP * (1.0 + 0.1 * float(state.data.decay)))
			if not state.commit("rot_set", [id, grown]):
				return false
			var door: String = _rot_door.get(id, "")
			if grown >= 1.0 and door != "" and state.panel(door) == "broken":
				state.commit("panel_set", [door, "intact"])     # rot over the door
			return true
	return false


## Lit wings (and the foyer) fall apart; a sealed, dark wing waits.
func _wing_open(wing: String) -> bool:
	return wing == "" or _always_lit.has(wing) or state.wing(wing) == "lit"


func _pick(weights: Dictionary, rng: RandomNumberGenerator) -> String:
	var total := 0.0
	for k in weights:
		total += float(weights[k])
	if total <= 0.0:
		return ""
	var r := rng.randf() * total
	var keys := weights.keys()
	keys.sort()                      # same order on every machine and every load
	for k in keys:
		r -= float(weights[k])
		if r <= 0.0:
			return k
	return keys[-1]


## A generator for this roll: the estate's seed, the op count, the try.
func _rng(salt: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([int(state.data.rng), state.seq(), salt])
	return rng


func _on_committed(_seq: int, op: String, args: Array) -> void:
	var fixed: bool = (op == "panel_set" and args[1] == "boarded") \
			or (op == "fuse_set" and args[1] == "ok") \
			or (op == "panel_set" and args[1] == "broken" and _rot_door.values().has(args[0]))
	if fixed:
		_since_fix = 0.0
		_hinted = false
