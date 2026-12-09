class_name MissionRun
extends Node
## The relic loop (Docs/EstateHub.md 5): hub -> a relic's mission -> hub, for
## the whole team, with one EstateNet throughout.
##
## It lives under the tree's root, not in a scene, so it survives the change
## of scene, and it holds what must: the EstateNet (reparented here), the hub's
## HubState and HubDirector. The hub scene takes them from here (`of(tree)`).
##
## Every machine runs one. The scene changes follow the hub's commands, so all
## machines change together:
##
##   mission_start(relic)  -> the relic's mission scene (the layout's `scene`)
##                            is made, given this net BEFORE it enters the tree
##                            (MissionScene and HauntRoomScene take an injected
##                            `net`), and replaces the current scene.
##   mission_end(relic, w) -> the hub scene comes back; the host's director
##                            counts the visit and runs the beats due.
##   estate_enter(where)   -> the main menu's Start / Resume (EstateMenu,
##                            Docs/EstateHub.md 12): a story scene's id
##                            ("prologue", "robbers": STORY_SCENES, played in
##                            STORY's order, Docs/EstateStory.md 4-5) plays
##                            it, given the net as a mission is; else the hub
##                            scene, as above. A story scene's end
##                            (story_done) marks its beat in the hub and sends
##                            estate_enter(the next story scene, or "hub").
##
## Only the host decides the end. A mission says it is won by its director's
## `act_changed` reaching WON (MissionScene), or, for the haunt room, its
## `room` emitting `cleared`. `give_up()` ends it lost (nothing is taken away).
##
## The mission starts and ends its own flashback (EstateWallets): not done here.
##
## The SAVE is here too, since this is what lives through every scene: the
## host writes the hub's state to `save_path` (EstateHub.md 3) on
## mission_start and mission_end and at most once a second after any other
## change. "" saves nothing (probes; a save from a newer format).

const NAME := "MissionRun"
## Seconds between a win and the way back, so the team sees it.
const RETURN_AFTER := 6.0
## MissionState.Act.WON (MissionScene's director). Read by number so the hub
## does not name the mission's classes.
const ACT_WON := 6
const SAVE_EVERY := 1.0
## The menu's command into the hub, and the state key it leaves.
const ENTER := &"estate_enter"
const IN_GAME := "estate/in_game"
## The story scene the team is in ("" = none).
const IN_STORY := "estate/in_story"
## The story scenes before the hub, in order; each one's end marks the hub's
## beat of its id (HubState "beat").
const STORY := ["prologue", "robbers"]
const STORY_SCENES := {"prologue": "res://scenes/estate/prologue.tscn",
		"robbers": "res://scenes/estate/robbers.tscn"}

var net: EstateNet
var hub: HubState
var director: HubDirector
## What the hub is when it comes back.
var hub_scene: PackedScene
var return_after := RETURN_AFTER
## The mission scene while one runs.
var mission: Node = null
var relic := ""
## Where the host saves the hub ("" = nowhere). Set by the hub scene.
var save_path := ""
var saves := 0

var _won_at := -1.0
var _save_in := -1.0


## The run of this tree (made the first time).
static func of(tree: SceneTree) -> MissionRun:
	var r := tree.root.get_node_or_null(NAME) as MissionRun
	if r == null:
		r = MissionRun.new()
		r.name = NAME
		tree.root.add_child(r)
	return r


## The hub hands over what has to survive a change of scene. Once only: a hub
## scene made again (after a mission) takes them from here instead.
func adopt(p_net: EstateNet, p_hub: HubState, p_director: HubDirector, p_hub_scene: PackedScene) -> void:
	if net != null:
		return
	net = p_net
	hub = p_hub
	director = p_director
	hub_scene = p_hub_scene
	if net.get_parent() != null:
		net.reparent(self, false)
	else:
		add_child(net)
	hub.committed.connect(_on_committed)
	# The main menu's Start / Resume, a story scene's end: every machine goes
	# into the story scene or the hub together.
	net.handle(ENTER, func(args: Array, _from: int) -> void:
		var where := String(args[0]) if not args.is_empty() else ""
		if not STORY_SCENES.has(where):
			where = ""
		net.state.set_value(IN_GAME, true)
		net.state.set_value(IN_STORY, where)
		if where != "":
			_go_story(where)
		else:
			_go_hub())


## Host, from the main menu (Docs/EstateHub.md 12): the team leaves the menu
## for a story scene (`where` its id) or the hub, every machine at once.
## The hub's state is already loaded or started new. The host's director
## counts the visit when the team arrives in the hub.
func enter(where := "") -> void:
	if net != null and net.decides():
		net.act(ENTER, [where])


## The story scene the team is in ("" for none).
func in_story() -> String:
	return String(net.state.get_value(IN_STORY, "")) if net != null else ""


## The first story scene this estate has not played to its end ("" when all
## are done).
func next_story() -> String:
	for id in STORY:
		if not hub.beat_done(id):
			return id
	return ""


## Host: story scene `id` is over (StoryScene): its beat is marked in the hub
## (saved) and the team goes on to the next one, or the hub.
func story_done(id: String) -> void:
	if net == null or not net.decides():
		return
	if not hub.beat_done(id):
		hub.commit("beat", [id])
	save_now()
	var next := next_story()
	net.act(ENTER, [next if next != "" else "hub"])


## Has the team left the menu? (A friend joining late goes straight in.)
func in_game() -> bool:
	return net != null and bool(net.state.get_value(IN_GAME, false))


## A client that joined a team already playing: into the scene they are in
## (the hub, or the mission that runs), no command needed.
func catch_up() -> void:
	if net == null or net.decides() or not in_game():
		return
	if hub.in_mission():
		_go_mission(String(hub.mission().relic))
	elif in_story() != "":
		_go_story(in_story())
	else:
		_go_hub()


func in_mission() -> bool:
	return mission != null


## Host: end the mission lost (a menu choice later; a key in testing).
func give_up() -> void:
	if net.decides() and hub.in_mission():
		director.end_mission(hub.mission().relic, false)


func _process(delta: float) -> void:
	if _save_in >= 0.0:
		_save_in -= delta
		if _save_in < 0.0:
			save_now()
	if _won_at < 0.0:
		return
	_won_at -= delta
	if _won_at < 0.0 and net.decides() and hub.in_mission():
		director.end_mission(relic, true)


## Host: write the hub now (nothing if there is no save path).
func save_now() -> void:
	_save_in = -1.0
	if save_path == "" or net == null or not net.decides():
		return
	if hub.save(save_path) == OK:
		saves += 1


func _on_committed(_seq: int, op: String, args: Array) -> void:
	match op:
		"mission_start":
			save_now()
			_go_mission(String(args[0]))
		"mission_end":
			save_now()
			_go_hub()
		_:
			if _save_in < 0.0:
				_save_in = SAVE_EVERY


func _go_mission(id: String) -> void:
	var path := _scene_of(id)
	var packed := load(path) as PackedScene if path != "" else null
	if packed == null:
		push_error("MissionRun: relic '%s' has no mission scene (%s)" % [id, path])
		return
	relic = id
	_won_at = -1.0
	var m := packed.instantiate()
	if "net" in m:
		m.set("net", net)
	_swap(m)
	mission = m
	if net.decides():
		_watch(m)


## A story scene, given this net (it is a MissionScene). It is not a relic's
## mission: the hub has no mission running, and it ends by story_done.
func _go_story(id: String) -> void:
	var path := String(STORY_SCENES.get(id, ""))
	var packed := load(path) as PackedScene if path != "" else null
	if packed == null:
		push_error("MissionRun: no story scene '%s' (%s)" % [id, path])
		return
	relic = ""
	_won_at = -1.0
	var m := packed.instantiate()
	if "net" in m:
		m.set("net", net)
	_swap(m)
	mission = m


func _go_hub() -> void:
	mission = null
	relic = ""
	_won_at = -1.0
	if hub_scene != null:
		_swap(hub_scene.instantiate())
	if net.decides():
		director.arrive()


## The mission says it is won: the director's act (MissionScene), or the haunt
## room's room cleared. Read by duck typing: the hub names no mission class.
## Called once the scene is in the tree (and so ready: its director and room
## are made in _ready).
func _watch(m: Node) -> void:
	var d: Variant = m.get("director")
	if d is Node and (d as Node).has_signal("act_changed"):
		(d as Node).connect("act_changed", func(_old: int, act: int) -> void:
			if act == ACT_WON:
				_won())
	var room: Variant = m.get("room")
	if room is Node and (room as Node).has_signal("cleared"):
		(room as Node).connect("cleared", _won)


func _won() -> void:
	if _won_at < 0.0:
		_won_at = return_after


func _swap(next: Node) -> void:
	var tree := get_tree()
	var old := tree.current_scene
	tree.root.add_child(next)
	tree.current_scene = next
	if old != null and old != next:
		old.queue_free()


func _scene_of(id: String) -> String:
	for r in hub.layout.get("relics", []):
		if r.id == id:
			return String(r.get("scene", ""))
	return ""
