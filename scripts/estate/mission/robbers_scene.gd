class_name RobbersScene
extends StoryScene
## Years later: the robbers (Docs/EstateStory.md 5, 5.1), a story scene
## (StoryScene) in the box house, abandoned (scenes/estate/robbers.tscn).
## One robber per player; no figures for empty slots.
##
##     godot --path . res://scenes/estate/robbers.tscn
##
##   black    thunder in the dark ("dun dun... dun dun")
##   hop      one shared camera: the robbers run up the side and hop the fence
##   breakin  cut: they climb in through the coal chute, where the ghost broke
##            in -- the decay scar on the wall (shared camera)
##   loot     control in the portal room: take what looks valuable (E), the
##            dusty gear first; the chute crumbles, the way out is up. Every
##            player with the gear, at the top of the cellar corridor: on
##   spook    a chair slides by itself; something comes out of the hall
##   run      to the front door
##   trapped  it will not open (rusted, the wards turned inward)
##   watch    cornered in the living room, the spilled mug still there: take
##            the pocket watch off the side table (E)
##   catch    the watch wakes the husband: "Point it. Pull the trigger." The
##            gear works now; one possessed chair to put down, the first catch
##   explain  "The wards keep ghosts in. You're in. Congratulations."
##   gone     black; the team goes to the hub (MissionRun.story_done)
##
## Not yet: the menu's abandoned exterior behind the fence hop, real cameras,
## voices. The lines are content/estate/data/robbers.json.

const STAGES := ["black", "hop", "breakin", "loot", "spook", "run", "trapped", "watch", "catch",
		"explain", "gone"]
## "loot", "run", "watch" and "catch" wait for the players ("catch" at most
## CATCH_MAX s, in case the chair is lost).
const TIMED := {"black": 3.5, "hop": 6.0, "breakin": 4.0, "spook": 4.0, "trapped": 5.0,
		"catch": 120.0, "explain": 9.0, "gone": 3.0}
## The coal chute in the portal room's corner, the scar round it, where the
## robbers stand once in.
const CHUTE := Vector3(-51.2, 2.6, 14.5)
const SPOTS := [Vector3(-48.0, 0.05, 12.0), Vector3(-46.5, 0.05, 13.5),
		Vector3(-45.0, 0.05, 12.0), Vector3(-43.5, 0.05, 13.5)]
## Where the players wait, out of sight, during the cuts (the attic).
const HOLD_AT := Vector3(-8.0, MissionHouse.ATTIC_FLOOR + 0.05, -28.0)
## What looks valuable: the dusty gear on its rack (one each), and the rest.
const GEAR_AT := Vector3(-33.0, 0.0, 12.0)
const LOOT := {"candlesticks": Vector3(-36.0, 0.0, -6.0), "toolbox": Vector3(-48.0, 0.0, -4.0),
		"copper_pipes": Vector3(-40.0, 0.0, 16.0)}
## The top of the cellar corridor, by the foyer.
const CELLAR_TOP := Vector3(-10.0, 0.0, 4.0)
const DOOR_REACH := 3.0
## The chair that moves by itself, and the one the first catch is.
const CHAIR_FROM := Vector3(-3.0, 0.45, 1.0)
const CHAIR_TO := Vector3(2.5, 0.45, 7.0)
const CATCH_AT := Vector3(-2.0, 0.0, 0.0)
const CREW_COLOURS := [Color(0.2, 0.2, 0.22), Color(0.3, 0.25, 0.2), Color(0.22, 0.28, 0.3), Color(0.3, 0.22, 0.28)]

## Host: the first catch's ghost id (-1 before).
var catch_gid := -1
var _shot: Camera3D
var _crew: Array[Node3D] = []
var _rack: MeshInstance3D
var _loot_nodes := {}          # loot id -> node
var _chair: Node3D
var _ghost_fig: Node3D
var _watch: Node3D
var _glint: OmniLight3D


func _init() -> void:
	story_id = "robbers"
	stages = STAGES
	timed = TIMED.duplicate()
	lines_rel = "data/robbers.json"
	title = "YEARS LATER"
	frozen = ["black", "hop", "breakin", "gone"]
	roles = ["robber", "robber", "robber", "robber"]
	role_names = {"robber": "A Robber", "husband": "A Voice in the Watch"}
	relic = "robbers"
	start_bricks = 0.0
	start_plasma = 100.0


## The abandoned house: dark, the front door barred (rusted), the scar, the
## chute, the loot, the living room with the spill, the watch.
func _build_set() -> void:
	super._build_set()
	_living_room()
	_mug_spilled(true)
	_lights_out()
	_ambient(Color(0.35, 0.4, 0.35), 0.16)
	_bar("front", true)
	_box(Vector3(-51.85, 1.6, 14.5), Vector3(0.08, 3.0, 3.4), Color(0.42, 0.47, 0.4), "DecayScar")
	_box(CHUTE + Vector3(-0.1, 0.0, 0.0), Vector3(0.12, 0.9, 1.0), Color(0.05, 0.05, 0.05), "CoalChute")
	_rack = _box(GEAR_AT + Vector3(0.0, 0.9, 0.0), Vector3(1.6, 1.8, 0.4), Color(0.45, 0.42, 0.38), "DustyGearRack")
	for id in LOOT:
		_loot_nodes[id] = _box((LOOT[id] as Vector3) + Vector3(0.0, 0.3, 0.0), Vector3(0.6, 0.6, 0.4),
				Color(0.75, 0.55, 0.25), "Loot_%s" % id)
	_chair = _box(CHAIR_FROM, Vector3(0.6, 0.9, 0.6), Color(0.4, 0.3, 0.22), "MovingChair")
	_ghost_fig = _shape(CapsuleMesh.new(), Color(0.55, 0.7, 0.55, 0.55), "AGhost", true)
	_ghost_fig.visible = false
	var w := CylinderMesh.new()
	w.top_radius = 0.05
	w.bottom_radius = 0.05
	w.height = 0.02
	_watch = _shape(w, Color(0.95, 0.8, 0.3), "PocketWatch", true)
	_watch.position = MUG_AT + Vector3(0.0, 0.72, 0.12)
	_glint = _light(_watch.position + Vector3(0.0, 0.3, 0.0), Color(1.0, 0.85, 0.5), 2.0)
	_shot = Camera3D.new()
	_shot.name = "SharedCamera"
	add_child(_shot)


func _host_start() -> void:
	# The front door is shut from the start (the act past the approach keeps its
	# bar through a checkpoint load); the cellar is open (the way up).
	director.enter_act(MissionState.Act.ENTRY)
	director.door_set("cellar", true)
	director.checkpoint_reached("cp5")


## The act changes say nothing here: the story says it.
func _cue_act(act: int) -> void:
	cues.append(MissionState.act_name(act))
	music.cue_act(act)


# --------------------------------------------------------------------------- the crew

func has_gear(pid: int) -> bool:
	return taken("gear/%d" % pid)


## The gear is copper and dust until the watch wakes the husband.
func _armed() -> bool:
	return has_gear(my_pid) and reached("catch")


## The cut's stand-ins: one robber per player.
func _make_crew() -> void:
	for f in _crew:
		f.queue_free()
	_crew.clear()
	for i in maxi(cast().size(), 1):
		_crew.append(_figure("Robber_%d" % i, CREW_COLOURS[i % CREW_COLOURS.size()], ""))


func _hide_crew() -> void:
	for f in _crew:
		f.visible = false


## This machine's player: out of sight during the cuts, then in the portal
## room by the chute; a late joiner after the cellar starts in the foyer.
func _place_me(st: String) -> void:
	var mine := maxi(role_of(my_pid), 0)
	if st in ["", "black", "hop", "breakin"]:
		pawn.place(HOLD_AT + Vector3(mine * 0.8, 0.0, 0.0))
	elif st == "loot":
		pawn.place(SPOTS[mine % SPOTS.size()])
		FpsRig.face(cam, pawn, Vector3(1.0, 0.0, -0.3))


# --------------------------------------------------------------------------- stages

func _look(st: String, fresh: bool) -> void:
	var cut := st in ["black", "hop", "breakin"]
	if cut:
		_shot.current = true
	elif _shot.current:
		cam.current = true
	_ghost_fig.visible = reached("spook") and not reached("catch")
	_chair.position = CHAIR_TO if reached("spook") else CHAIR_FROM
	_watch.visible = not taken("watch")
	_glint.light_energy = 1.2 if st == "watch" else 0.0
	if fresh or st in ["", "black", "hop", "breakin", "loot"]:
		_place_me(st)
	match st:
		"hop":
			_shot.position = Vector3(16.0, 3.0, 22.0)
			_shot.look_at(Vector3(4.0, 1.0, 40.0))
			_make_crew()
			for i in _crew.size():
				var f := _crew[i]
				var z := 32.0 + i * 1.3
				f.position = Vector3(16.0, 0.05, 58.0 + i * 1.5)
				if fresh:
					var t := create_tween()
					t.tween_property(f, "position", Vector3(6.0, 0.05, z), 3.2)
					t.tween_property(f, "position", Vector3(4.0, 1.3, z), 0.3)
					t.tween_property(f, "position", Vector3(2.0, 0.05, z), 0.3)
				else:
					f.position = Vector3(2.0, 0.05, z)
		"breakin":
			_shot.position = Vector3(-40.0, 2.6, 6.0)
			_shot.look_at(Vector3(-50.0, 1.2, 14.0))
			if _crew.is_empty():
				_make_crew()
			for i in _crew.size():
				var f := _crew[i]
				f.visible = true
				f.position = CHUTE + Vector3(0.3, -1.0, 0.0)
				var to: Vector3 = SPOTS[i % SPOTS.size()]
				if fresh:
					var t := create_tween()
					t.tween_interval(i * 0.5)
					t.tween_property(f, "position", to, 1.0)
				else:
					f.position = to
		"loot":
			_hide_crew()
		"spook":
			if fresh:
				_chair.position = CHAIR_FROM
				create_tween().tween_property(_chair, "position", CHAIR_TO, 1.5)
				_ghost_fig.position = Vector3(0.0, 1.0, -6.0)
				var t := create_tween()
				t.tween_interval(1.6)
				t.tween_property(_ghost_fig, "position", Vector3(-4.0, 1.0, 2.0), 2.0)
			else:
				_ghost_fig.position = Vector3(-4.0, 1.0, 2.0)
		"run", "trapped", "watch":
			# It drifts after them, between them and the way they came.
			create_tween().tween_property(_ghost_fig, "position", Vector3(-3.0, 1.0, 6.0), 2.0)
	if not cut:
		_hide_crew()


func _host_enters(st: String) -> void:
	match st:
		"watch":
			director.checkpoint_reached("cp1")
		"catch":
			var g := _free_ghost(&"chair", CATCH_AT)
			catch_gid = int(g.get_meta(&"gid", -1)) if g != null else -1


func _host_check(st: String) -> bool:
	match st:
		"loot":
			if _all_geared() and _any_near(CELLAR_TOP, DOOR_REACH):
				set_stage("spook")
				return true
		"run":
			if _any_near(Vector3(0.0, 0.0, 11.0), DOOR_REACH):
				set_stage("trapped")
				return true
		"watch":
			if taken("watch"):
				set_stage("catch")
				return true
		"catch":
			var g := ghost(catch_gid)
			if g == null or g.phase == BaseGhost.Phase.GONE:
				set_stage("explain")
				return true
	return false


func _all_geared() -> bool:
	if players.all_pids().is_empty():
		return false
	for pid in players.all_pids():
		if not has_gear(pid):
			return false
	return true


## Host: E. A teammate's revive first; then the gear, the loot, the watch.
func interact(pid: int) -> bool:
	if super.interact(pid):
		return true
	var body := body_of(pid)
	if body == null or bool(director.state.players.get(str(pid), {}).get("down", false)):
		return false
	var p := body.global_position
	if _stage == "loot":
		if not has_gear(pid) and _flat(p, GEAR_AT) <= REACH:
			take("gear/%d" % pid, pid)
			return true
		for id in LOOT:
			if not taken(id) and _flat(p, LOOT[id]) <= REACH:
				take(id, pid)
				return true
	if _stage == "watch" and _flat(p, MUG_AT) <= REACH:
		take("watch", pid)
		return true
	return false


func _on_taken(what: String, _pid: int) -> void:
	if _loot_nodes.has(what):
		(_loot_nodes[what] as Node3D).visible = false
	elif what == "watch":
		_watch.visible = false
		_glint.light_energy = 0.0


## Black over the first stage, a fade in on the hop, black at the end.
func _fade_alpha(st: String, since: float) -> float:
	match st:
		"", "black":
			return 1.0
		"hop":
			return clampf(1.0 - since / 1.0, 0.0, 1.0)
	return super._fade_alpha(st, since)


# --------------------------------------------------------------------------- HUD

func objective() -> String:
	match _stage:
		"loot":
			if not has_gear(my_pid):
				return "Take what looks valuable [E] -- that copper thing on the rack"
			var left := 0
			for id in LOOT:
				if not taken(id):
					left += 1
			return "The chute is gone: out the top of the cellar%s" % (
					(" (%d more things worth taking)" % left) if left > 0 else "")
		"run":
			return "Run! The front door"
		"watch":
			return "Grab the watch off the side table [E]"
		"catch":
			return "Point the copper thing at it and pull the trigger"
	return ""
