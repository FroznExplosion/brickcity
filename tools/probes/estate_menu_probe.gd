extends SceneTree

## The Estate's main menu (Docs/EstateHub.md 12; Docs/EstateStory.md 3):
## the live estate behind the buttons, the session made in the menu, and the
## way into the hub. Headless; saves only to user://dev/.
##
##     godot --headless --path . --script res://tools/probes/estate_menu_probe.gd
##
## What each check is for:
##   boot      the menu makes the session (net, state, director) and hands it
##             to MissionRun at once, so friends can join before Start.
##   no save   the KEPT house (lamps lit, windows whole, no decay) and Start,
##             Invite Players, Options, Quit (EstateStory.md 3's table).
##   start     Start takes the menu into the prologue on the same session (a
##             new estate, saved, no visit yet: EstateStory.md 4); the
##             prologue's end marks the hub's "prologue" beat and takes the
##             team on to the robbers (EstateStory.md 5).
##   mid-story Resume of a save that ended the prologue but not the robbers
##             plays the robbers; their end marks their beat and takes the
##             team into the hub scene, its first visit counted.
##   a save    the ABANDONED house (lamps dark, windows boarded, decayed) and
##             Resume, New Game, Invite Players, Options, Quit; the host's
##             estate is loaded in the menu already.
##   resume    Resume plays the saved estate (its visits go on), in the hub:
##             it is past the prologue.
##   new game  New Game starts over: the house shows kept again, the estate
##             is new (from the prologue), the old save is written over.
##   lobby     a friend joining in the menu is on the team list, gets the
##             host's house look, and the host's Start reaches them; a friend
##             joining after Start is told the team is already in the game
##             (so they go straight in, MissionRun.catch_up).

const SAVE := "user://dev/estate_menu_probe.json"

var _pass := 0
var _fail := 0


func _ok(what: String, cond: bool, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  ok   ", what)
	else:
		_fail += 1
		print("  FAIL ", what, ("  -- " + detail) if detail != "" else "")


func _initialize() -> void:
	_run.call_deferred()


func _frames(n := 2) -> void:
	for i in n:
		await process_frame


## A menu scene, scripted, as the current scene.
func _menu() -> EstateMenu:
	var m := (load("res://scenes/estate/menu.tscn") as PackedScene).instantiate() as EstateMenu
	m.scripted = true
	m.save_path = SAVE
	root.add_child(m)
	current_scene = m
	await _frames()
	return m


## End the session: MissionRun (with the net) and the scene, as a restart.
func _teardown() -> void:
	var run := root.get_node_or_null(MissionRun.NAME)
	if run != null:
		(run as MissionRun).net.leave()
		run.queue_free()
	if current_scene != null:
		current_scene.queue_free()
	await _frames(3)


func _pump(nets: Array) -> void:
	for i in 6:
		for n in nets:
			(n as EstateNet).poll()


func _lamp(m: EstateMenu, id: String) -> Dictionary:
	return (m.level.wings[0].lamps as EstateLamps).lamps.get(id, {})


func _run() -> void:
	DirAccess.make_dir_recursive_absolute("user://dev")
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(SAVE)

	# --- no save: the kept house, Start ---
	var m := await _menu()
	var run := root.get_node_or_null(MissionRun.NAME) as MissionRun
	_ok("boot: MissionRun holds the menu's net, state and director",
			run != null and run.net == m.net and run.hub == m.hub and m.net.get_parent() == run)
	_ok("no save: Start, Invite Players, Options, Quit (%s)" % ",".join(m.shown),
			m.shown == PackedStringArray(["start", "invite", "options", "quit"]))
	var p := m.level.panels_with("foyer_w1")
	_ok("no save: the kept house: lamps lit, windows whole, no decay",
			m.look == "kept" and bool(_lamp(m, "foyer_l1").get("on")) and bool(_lamp(m, "east_l1").get("on"))
			and float(_lamp(m, "east_l1").get("decay", -1.0)) == 0.0 and p.look("foyer_w1") == "intact")
	_ok("lobby: the host alone (%s)" % ", ".join(m.team()), m.team().size() == 1)
	m.press("start")
	await _frames()
	var pro := current_scene as PrologueScene
	_ok("start: into the prologue on the menu's session",
			pro != null and pro.net == run.net and run.in_game() and run.in_story() == "prologue"
			and not is_instance_valid(m))
	_ok("start: a new estate, saved, no visit yet (%d)" % run.hub.visits(),
			run.hub.visits() == 0 and run.hub.relic("brickwell") == "sealed" and FileAccess.file_exists(SAVE))
	run.story_done("prologue")
	await _frames()
	_ok("start: the prologue's end marks its beat and goes on to the robbers",
			current_scene is RobbersScene and run.in_story() == "robbers"
			and run.hub.beat_done("prologue") and run.hub.visits() == 0 and not is_instance_valid(pro))
	run.save_now()
	await _teardown()

	# --- mid-story: Resume plays the robbers, then the hub ---
	m = await _menu()
	run = root.get_node_or_null(MissionRun.NAME) as MissionRun
	m.press("resume")
	await _frames()
	_ok("mid-story: Resume after the prologue plays the robbers", current_scene is RobbersScene)
	run.story_done("robbers")
	await _frames()
	var h := current_scene as HubScene
	_ok("mid-story: the robbers' end takes the team into the hub scene",
			h != null and h.net == run.net and run.in_story() == "")
	_ok("mid-story: both beats marked, the first visit counted (%d)" % run.hub.visits(),
			run.hub.beat_done("prologue") and run.hub.beat_done("robbers") and run.hub.visits() == 1
			and run.next_story() == "")
	_ok("mid-story: the hub drawn (panels attached)", h != null and run.hub.panels != null)
	run.save_now()
	_ok("mid-story: the save written", FileAccess.file_exists(SAVE))
	await _teardown()

	# --- a save: the abandoned house, Resume ---
	m = await _menu()
	run = root.get_node_or_null(MissionRun.NAME) as MissionRun
	p = m.level.panels_with("foyer_w1")
	_ok("a save: Resume, New Game, Invite Players, Options, Quit (%s)" % ",".join(m.shown),
			m.shown == PackedStringArray(["resume", "new_game", "invite", "options", "quit"]))
	_ok("a save: the abandoned house: lamps dark, windows boarded, decayed",
			m.look == "abandoned" and not bool(_lamp(m, "foyer_l1").get("on"))
			and float(_lamp(m, "foyer_l1").get("decay", 0.0)) == 1.0 and p.look("foyer_w1") == "boarded")
	_ok("a save: the host's estate loaded in the menu (%s, visits %d)" % [m.loaded, m.hub.visits()],
			m.loaded == "" and m.hub.visits() == 1)
	m.press("resume")
	await _frames()
	_ok("resume: the saved estate goes on (visit %d)" % run.hub.visits(),
			current_scene is HubScene and run.hub.visits() == 2)
	run.save_now()
	await _teardown()

	# --- New Game over a save ---
	m = await _menu()
	run = root.get_node_or_null(MissionRun.NAME) as MissionRun
	var was := m.hub.visits()
	m.press("new_game")
	await _frames()
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(SAVE))
	_ok("new game: the house shown kept, then a new estate (visits %d -> %d)" % [was, run.hub.visits()],
			was == 2 and current_scene is PrologueScene and run.hub.visits() == 0
			and run.net.state.get_value(EstateMenu.LOOK_KEY) == "kept")
	_ok("new game: the old save written over",
			d is Dictionary and int((d as Dictionary).get("hub/visits", 0)) == 0)
	await _teardown()

	# --- the lobby: a friend in the menu, a friend after Start ---
	m = await _menu()
	run = root.get_node_or_null(MissionRun.NAME) as MissionRun
	var friend := EstateNet.new()
	EstateNet.loopback(run.net, friend)
	_pump([run.net, friend])
	await _frames()
	_ok("lobby: a friend on the team list (%s)" % ", ".join(m.team()), m.team().size() == 2)
	_ok("lobby: the friend sees the host's house (%s)" % str(friend.state.get_value(EstateMenu.LOOK_KEY)),
			friend.state.get_value(EstateMenu.LOOK_KEY) == m.look)
	var entered := [false]
	friend.applied.connect(func(n: StringName, _a: Array, _f: int) -> void:
		if n == MissionRun.ENTER:
			entered[0] = true)
	m.press("resume")
	await _frames()
	_pump([run.net, friend])
	_ok("lobby: the host's Start reaches the friend", entered[0] and run.in_game())
	var late := EstateNet.new()
	EstateNet.loopback(run.net, late)
	_pump([run.net, friend, late])
	_ok("lobby: a friend joining after Start is told the team is in the game",
			bool(late.state.get_value(MissionRun.IN_GAME, false)))
	friend.free()
	late.free()
	await _teardown()

	print("[estate-menu] %d ok, %d FAIL" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
