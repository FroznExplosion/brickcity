class_name HubDirector
extends RefCounted
## The host's hub decisions (Docs/EstateHub.md 4 and 5): the house's story
## beats, a mission's start and end, the caretaker's hints. Host only: a client
## never makes one of these; it sees their ops arrive.
##
## The house never gets worse by itself (user, 2026-12-04): no clock, no dice.
## It changes only by STORY BEATS we write (content data/estate_story.json):
## "on the second return, a foyer window is broken and its fuse blown". And
## progress is never undone: a stabilised relic stays stabilised, a lit wing
## lit (HubState refuses the op).
##
## A beat:
##     {"id": "first_return",
##      "when": {"visit": 2, "won": "brickwell"},   # every condition named must hold
##      "after": 20,                                # optional: seconds into the visit
##      "ops": [["panel_set", ["foyer_w1", true]], ["fuse_set", ["foyer", "blown"]]]}
##
## Panels take the agreed bool form (Docs/EstateHouse.md 9.4): true breaks,
## false mends (a window gets boards; a rot panel false is rot grown back over
## its door). Each beat runs once (the `beat` op marks it in the state, so a
## save reloaded does not run it again). An op that makes no sense by then (the window is
## already broken) is refused and skipped. After a beat, every stabilised
## relic whose wing is now in danger rattles.

const STORY_REL := "data/estate_story.json"
## Rot over this, or a broken window, puts a wing (and its relic) in danger.
const DANGER_ROT := 0.5
## Seconds with something broken and nothing fixed before the caretaker hints.
const HINT_AFTER := 60.0

## A relic's flashback starts with this much of each player's flashback
## bricks and plasma unless its layout entry says otherwise (Estate.md 8.3).
const FLASHBACK_BRICKS := 0.0
const FLASHBACK_PLASMA := 60.0

var state: HubState
var layout: Dictionary
var beats: Array = []
## The Net chat's wallets (Estate.md 8.2-8.4) when the scene has them: a
## mission is a flashback there (fresh flashback pools, the lives pool set,
## scores into the relic's chest at its end).
var wallets: EstateWallets = null

var _in_hub := 0.0
var _since_fix := 0.0
var _hinted := false
var _window_wing := {}     # window id -> wing id
var _rot_doors := {}       # rot panel id -> true
var _fuse_wing := {}
var _relic_wing := {}


func _init(s: HubState, hub_layout: Dictionary, story: Array = []) -> void:
	state = s
	layout = hub_layout
	beats = story
	for p in layout.get("panels", []):
		match p.get("kind", "window"):
			"window":
				_window_wing[p.id] = p.get("wing", "")
			"rot":
				_rot_doors[p.id] = true
	for f in layout.get("fuses", []):
		_fuse_wing[f.id] = f.get("wing", "")
	for r in layout.get("relics", []):
		_relic_wing[r.id] = r.get("wing", "")
	state.committed.connect(_on_committed)


## Every pack's story beats, in reading order.
static func load_story() -> Array:
	var out: Array = []
	for path in ContentPacks.every(STORY_REL):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
		if parsed is Dictionary:
			out.append_array(parsed.get("beats", []))
	return out


# --------------------------------------------------------------------------- host-run

## The team is back in the hub (or there for the first time): count the visit,
## run the beats that are due now. Returns how many beats ran.
func arrive() -> int:
	if not state.commit("visit"):
		return 0
	_in_hub = 0.0
	return _run_due(false)


## Any player at the relic: the whole team goes. False if a mission is on.
## With wallets, the flashback starts too, the lives pool from the scaling
## table for the team as it is now.
func start_mission(relic: String) -> bool:
	if not state.commit("mission_start", [relic]):
		return false
	if wallets != null:
		var r: Dictionary = _relic(relic)
		wallets.flashback_start(relic, float(r.get("bricks", FLASHBACK_BRICKS)),
				float(r.get("plasma", FLASHBACK_PLASMA)), EstateScaling.ivalue("lives", team_size()))
	return true


## Players in the team: player ids (a machine may hold several, split
## screen), else machines.
func team_size() -> int:
	var pl: Dictionary = state.net.state.get_value("players", {})
	return maxi(1, pl.size() if not pl.is_empty() else state.net.peers().size())


func _relic(id: String) -> Dictionary:
	for r in layout.get("relics", []):
		if r.id == id:
			return r
	return {}


## The host's MissionRun saw the mission end. A win stabilises the relic and
## lights its wing. Nothing is taken away by a loss.
func end_mission(relic: String, won: bool) -> bool:
	if not state.commit("mission_end", [relic, won]):
		return false
	if wallets != null:
		wallets.flashback_end()
	if won:
		state.commit("relic_set", [relic, "stabilised"])
		var w: String = _relic_wing.get(relic, "")
		if w != "":
			state.commit("wing_set", [w, "lit"])
	return true


## Time in the hub (host, each frame or tick): beats with an `after`, and the
## caretaker's hint. Nothing gets worse here that a beat does not say.
func tick(delta: float) -> void:
	if state.in_mission():
		return
	_in_hub += delta
	_run_due(true)
	_since_fix += delta
	if not _hinted and _since_fix >= HINT_AFTER:
		var key := hint_key()
		if key != "":
			_hinted = true
			state.commit("say", [key])


## Is this beat's `when` true now? (Not whether it ran; not its `after`.)
func beat_due(b: Dictionary) -> bool:
	var when: Dictionary = b.get("when", {})
	if when.has("visit") and state.visits() < int(when.visit):
		return false
	if when.has("won") and state.relic(when.won) != "stabilised":
		return false
	return true


## The caretaker's hint for what has stayed broken, "" when nothing is.
func hint_key() -> String:
	for id in _window_wing:
		if state.panel(id) == "broken":
			return "hint_window"
	for id in _fuse_wing:
		if state.fuse(id) == "blown":
			return "hint_fuse"
	for id in _rot_doors:
		if state.panel(id) == "intact":
			return "hint_rot"
	return ""


## Does this wing have a broken window, or rot past DANGER_ROT?
func wing_in_danger(wing: String) -> bool:
	for id in _window_wing:
		if _window_wing[id] == wing and (state.panel(id) == "broken" or state.rot(id) > DANGER_ROT):
			return true
	return false


# --------------------------------------------------------------------------- beats

## Run every beat due and not yet run. `timed`: only those with an `after`
## that has passed; otherwise only those without one.
func _run_due(timed: bool) -> int:
	if state.in_mission():
		return 0
	var ran := 0
	for b in beats:
		var id: String = b.get("id", "")
		if id == "" or state.beat_done(id) or not beat_due(b):
			continue
		if b.has("after") != timed:
			continue
		if timed and _in_hub < float(b.after):
			continue
		if not state.commit("beat", [id]):
			continue
		for op in b.get("ops", []):
			state.commit(op[0], op[1] if op.size() > 1 else [])
		ran += 1
	if ran > 0:
		_rattle()
	return ran


func _rattle() -> void:
	for id in _relic_wing:
		if state.relic(id) == "stabilised" and wing_in_danger(_relic_wing[id]):
			state.commit("rattle", [id])


func _on_committed(_seq: int, op: String, args: Array) -> void:
	# A window mended (boarded), a rot door burnt clear (broken), a fuse fixed.
	var broke: bool = op == "panel_set" and state.panel_word(str(args[0]), args[1]) == "broken"
	var fixed: bool = (op == "panel_set" and not broke and _window_wing.has(args[0])) \
			or (broke and _rot_doors.has(args[0])) \
			or (op == "fuse_set" and args[1] == "ok")
	if fixed:
		_since_fix = 0.0
		_hinted = false
