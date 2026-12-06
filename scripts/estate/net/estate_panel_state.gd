class_name EstatePanelState
extends RefCounted
## The panels' state over the net (Docs/EstateNet.md 8.2), the same in the
## hub and in a mission: one command, `panel_set [id, state]`, state one of
## "intact", "broken", "boarded" (HubState's and EstatePanels' words). The
## host checks it (`legal`) and acts it; every machine applies it -- the state
## key "panel/<id>" set to the string -- and then House's look,
## `EstatePanels.show_state(id, state)`. Bricks flying are each machine's own.
##
##   host     panel_set(id, state) -> true if legal, and acted
##   client   request(id, state): asked of the host ("panel_ask"); the command
##            comes back if the host takes it
##   House    attach(panels): EstatePanels' requests (break, board, hit) come
##            here, and every committed panel_set is shown on them
##
## Rules (a panel's kind, from `add`): broken from anything not broken;
## boarded only a broken window; intact (mended, rebuilt, rot grown back)
## from anything not intact. A caller with rules of its own (the hub: glass is
## never mended, it gets boards) passes `check` to add to these.

## A panel_set was applied on this machine (after the look was shown).
signal changed(id: String, state: String)

const STATES := ["intact", "broken", "boarded"]
const SET := &"panel_set"
const ASK := &"panel_ask"

var net: EstateNet
## id -> kind ("window", "weak_wall", "rebuild_gap", "rot", "tool_lock")
var kinds := {}
## House's panels in the scene, once attached.
var panels: EstatePanels = null
## Optional func(id: String, state: String) -> bool: more rules (host).
var check := Callable()
var rejected := 0


func _init(estate_net: EstateNet) -> void:
	net = estate_net
	listen()


## Register (again) this state's command and request on the net. Another
## EstatePanelState on the same net (a mission's, while the hub's waits) takes
## them over; the hub calls this when its scene comes back (EstateHub.md 5).
func listen() -> void:
	net.handle(SET, _on_set)
	net.on_request(ASK, func(args: Array, _from: int) -> void:
		if args.size() == 2:
			panel_set(str(args[0]), str(args[1])))


## A panel this state knows, with its kind and the state it starts in (set
## directly: part of the starting state, not a change).
func add(id: String, kind: String, start := "intact") -> void:
	kinds[id] = kind
	if not net.state.has("panel/" + id):
		net.state.data["panel/" + id] = start if start in STATES else "intact"


func state_of(id: String) -> String:
	return str(net.state.get_value("panel/" + id, "")) if kinds.has(id) else ""


func legal(id: String, state: String) -> bool:
	if not kinds.has(id) or not state in STATES:
		return false
	var now := state_of(id)
	var ok := false
	match state:
		"broken":
			ok = now != "broken"
		"boarded":
			ok = now == "broken" and kinds[id] == "window"
		"intact":
			ok = now != "intact"
	if ok and check.is_valid():
		ok = bool(check.call(id, state))
	return ok


## Host-run (Estate.md 9). False, and nothing changes, if not legal now.
func panel_set(id: String, state: String) -> bool:
	if not net.decides():
		request(id, state)
		return false
	if not legal(id, state):
		rejected += 1
		return false
	net.act(SET, [id, state])
	return true


## Any machine: ask for a change (the host judges it like its own).
func request(id: String, state: String) -> void:
	if net.decides():
		panel_set(id, state)
	else:
		net.ask(ASK, [id, state])


## House's panels: their requests come here, and they show what is committed.
func attach(p: EstatePanels) -> void:
	panels = p
	p.commit = func(op: String, args: Array) -> void:
		if op == "panel_set" and args.size() == 2:
			request(str(args[0]), str(args[1]))
	show_all()


## Show every panel as the state has it (after a load or a welcome).
func show_all() -> void:
	if panels == null:
		return
	for id in kinds:
		panels.show_state(id, state_of(id))


func _on_set(args: Array, _from: int) -> void:
	var id := str(args[0])
	var state := str(args[1])
	net.state.set_value("panel/" + id, state)
	if panels != null and kinds.has(id):
		panels.show_state(id, state)
	changed.emit(id, state)
