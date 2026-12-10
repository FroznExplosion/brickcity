class_name PrologueScene
extends StoryScene
## The prologue: the night it happened (Docs/EstateStory.md 4, 4.1), a story
## scene (StoryScene) in the box house (scenes/estate/prologue.tscn).
##
##     godot --path . res://scenes/estate/prologue.tscn
##
## The four are always there: the husband, the wife and two friends. Players
## take the roles in player order (one player is the husband, two are the
## couple ...); a role nobody plays is a figure that never fights, stays at
## the back, and is grabbed with the rest.
##
##   fire    the four by the fireplace, talking (no control)
##   storm   lightning, the lights die, the husband's mug hits the floor
##   cellar  control: get to the basement (the cellar door opens, purple light)
##   ghost   at the portal room's door: the ghost walks into the portal
##   gear    take the gear from the rack (E): until then no gun, no beam
##   fight   the Seal (the "console") on the portal and a short stand
##           (content/estate/data/prologue_rounds.json): round 1 teaches the
##           beam; round 2's build phase mends the wrecked towers with bricks
##           from the pile (E) and H; then the hold. The Seal full does NOT win
##           (HauntDirector.win_on_full_seal): it is the grab.
##   grab    the portal reaches: go near it (or it waits a while)
##   pull    one hand for each of the four, pulled in
##   gone    black; then the robbers, years later (MissionRun.story_done)
##
## Not yet: the menu exterior's lock and gate, the cameras pulling back in the
## grab, voices. The lines are content/estate/data/prologue.json.

const STAGES := ["fire", "storm", "cellar", "ghost", "gear", "fight", "grab", "pull", "gone"]
## Seconds a stage lasts before the host moves on. "gear" and "grab" also end
## early (every player has the gear; a player near the portal); "cellar" and
## "fight" wait for the players.
const TIMED := {"fire": 7.0, "storm": 5.0, "ghost": 5.0, "gear": 25.0, "grab": 10.0,
		"pull": 3.5, "gone": 3.0}
## The four around the fireplace.
const SLOTS := [Vector3(5.2, 0.05, 2.8), Vector3(5.2, 0.05, 5.2),
		Vector3(3.4, 0.05, 2.4), Vector3(3.4, 0.05, 5.6)]
## The portal room: the gear rack, the brick pile, where the roles nobody plays
## wait during the fight, the wrecked towers on their pedestals.
const GEAR_AT := Vector3(-33.0, 0.0, 12.0)
const PILE_AT := Vector3(-33.0, 0.0, -4.0)
const BACK := [Vector3(-34.0, 0.05, 15.5), Vector3(-35.6, 0.05, 16.2),
		Vector3(-37.2, 0.05, 15.5), Vector3(-38.8, 0.05, 16.2)]
const WRECKED := [["blaster", Vector3(-41.0, 0.0, 0.0)], ["blaster", Vector3(-47.0, 0.0, 0.0)]]
## How much of a wrecked tower is left.
const WRECKED_LEFT := 0.3
const DOOR_REACH := 3.0
const GRAB_REACH := 7.0
## The pile: bricks a press, up to a full purse.
const PILE_TAKE := 15.0
const PILE_CAP := 90.0
const ROLE_COLOURS := [Color(0.25, 0.35, 0.6), Color(0.6, 0.25, 0.3), Color(0.3, 0.5, 0.3), Color(0.55, 0.45, 0.25)]

var _npcs := {}               # role index -> Node3D
var _cellar_light: OmniLight3D
var _portal_light: OmniLight3D
var _ghost_fig: Node3D
var _rack: MeshInstance3D
var _hands: Array[MeshInstance3D] = []
var _pull_from := {}          # node -> where its pull started
var _said := {}               # lines said once (the mend)


func _init() -> void:
	story_id = "prologue"
	stages = STAGES
	timed = TIMED.duplicate()
	lines_rel = "data/prologue.json"
	title = "THE NIGHT IT HAPPENED"
	frozen = ["fire", "storm", "pull", "gone"]
	roles = ["husband", "wife", "friend", "friend"]
	role_names = {"husband": "The Husband", "wife": "The Wife", "friend": "A Friend", "ghost": "???"}
	relic = "prologue"
	rounds_file = "data/prologue_rounds.json"
	start_bricks = 30.0
	start_plasma = 80.0


func _begin() -> void:
	director.defense_rounds = 2
	director.win_on_full_seal = false
	super._begin()


## The fireplace, the mug, the lights, the gear rack, the pile, the ghost.
func _build_set() -> void:
	super._build_set()
	_living_room()
	_fire_light.light_energy = 1.4
	_mug_spilled(false)
	_cellar_light = _light(Vector3(-8.0, 0.4, 4.0), Color(0.6, 0.25, 1.0), 4.0)
	_portal_light = _light(MissionHouse.PORTAL + Vector3(0.0, 1.5, 0.0), Color(0.6, 0.25, 1.0), 10.0)
	_rack = _box(GEAR_AT + Vector3(0.0, 0.9, 0.0), Vector3(1.6, 1.8, 0.4), Color(0.6, 0.45, 0.2), "GearRack")
	_box(PILE_AT + Vector3(0.0, 0.3, 0.0), Vector3(1.4, 0.6, 1.0), DefenseLooks.RED, "BrickPile")
	_ghost_fig = _shape(CapsuleMesh.new(), Color(0.7, 0.5, 1.0, 0.6), "TheGhost", true)
	_ghost_fig.visible = false


# --------------------------------------------------------------------------- the four

## Figures for the roles nobody plays (made, or freed when a player takes one).
func _on_cast() -> void:
	var n := mini(cast().size(), roles.size())
	for i in roles.size():
		var want := i >= n
		if want and not _npcs.has(i):
			_npcs[i] = _figure("Figure_%s_%d" % [roles[i], i], ROLE_COLOURS[i], role_name(i))
		elif not want and _npcs.has(i):
			(_npcs[i] as Node3D).queue_free()
			_npcs.erase(i)
	_place_cast(false)


## The figures (and, by the fire, this machine's player) where the stage
## has them.
func _place_cast(walk: bool) -> void:
	var st := _stage
	for i in _npcs:
		var fig: Node3D = _npcs[i]
		var to: Vector3 = SLOTS[i]
		if st in ["ghost", "gear", "fight"]:
			to = BACK[i]
		elif st == "grab":
			to = MissionHouse.PORTAL + Vector3(4.0 + i * 0.8, 0.05, 6.0 - i * 1.5)
		elif st in ["pull", "gone"]:
			continue
		if walk:
			create_tween().tween_property(fig, "position", to, 3.0)
		else:
			fig.position = to
		fig.look_at(Vector3(FIREPLACE.x, fig.position.y, FIREPLACE.z) if st in ["", "fire", "storm"]
				else Vector3(MissionHouse.PORTAL.x, fig.position.y, MissionHouse.PORTAL.z), Vector3.UP, true)
	var mine := role_of(my_pid)
	if st in ["", "fire", "storm"] and mine >= 0:
		pawn.place(SLOTS[mine])
		FpsRig.face(cam, pawn, (FIREPLACE - (SLOTS[mine] as Vector3)) * Vector3(1, 0, 1))


# --------------------------------------------------------------------------- stages

func _host_enters(st: String) -> void:
	match st:
		"cellar":
			director.door_set("cellar", true)
		"fight":
			_start_fight()


func _look(st: String, fresh: bool) -> void:
	var past := stage_index(st)
	_mug_spilled(past >= stage_index("storm"))
	_cellar_light.light_energy = 1.6 if st in ["cellar", "ghost"] else 0.0
	_portal_light.light_energy = 2.5 if past >= stage_index("ghost") and past < stage_index("gone") else 0.0
	if past >= stage_index("storm"):
		_lights_out()
	match st:
		"fire":
			_ambient(Color(0.9, 0.7, 0.5), 0.45)
		"storm":
			if fresh:
				_lightning()
		"cellar":
			_ambient(Color(0.35, 0.35, 0.55), 0.18)
			if fresh:
				# Each player's character first: "It's happening." / "It's here."
				var mine := role_of(my_pid)
				var c: Dictionary = lines.get("control", {})
				if mine >= 0 and c.has(String(roles[mine])):
					_queue.append([String(roles[mine]), String(c[String(roles[mine])])])
		"ghost":
			if fresh:
				_ghost_walks()
		"grab":
			# The stand is over on every machine: its ghosts burst.
			stand.finish()
			for g in ghost_by_id:
				if g != null and is_instance_valid(g) and (g as BaseGhost).phase != BaseGhost.Phase.GONE:
					(g as BaseGhost).queue_free()
			_tracks.clear()
			_ambient(Color(0.6, 0.3, 0.9), 0.35)
		"pull":
			_pull_from.clear()
			for t in _grabbed():
				_pull_from[t] = (t as Node3D).global_position
	_place_cast(fresh and st == "grab")


func _lightning() -> void:
	var was := env.ambient_light_energy
	env.ambient_light_energy = 5.0
	var t := create_tween()
	t.tween_property(env, "ambient_light_energy", was, 0.5)
	t.tween_property(env, "ambient_light_energy", 3.0, 0.05)
	t.tween_property(env, "ambient_light_energy", 0.18, 0.6)


func _ghost_walks() -> void:
	_ghost_fig.visible = true
	_ghost_fig.position = MissionHouse.PORTAL_DOOR + Vector3(-4.0, 1.0, 0.0)
	_ghost_fig.scale = Vector3.ONE
	var t := create_tween()
	t.tween_property(_ghost_fig, "position", MissionHouse.PORTAL + Vector3(0.0, 1.0, 0.0), 3.5)
	t.tween_property(_ghost_fig, "scale", Vector3(0.05, 1.4, 0.05), 0.5)
	t.tween_callback(func() -> void: _ghost_fig.visible = false)


## Host: the fight. The Seal is the console on the portal; the defense starts
## (its stand from the prologue's rounds), the wrecked towers on their
## pedestals; the checkpoint is here.
func _start_fight() -> void:
	director.apply({"do": "seal", "assembly": 1.0, "whole": true})
	director.enter_act(MissionState.Act.DEFENSE)
	for w in WRECKED:
		_place_free(StringName(w[0]), w[1], PI, "")
	for t in stand.field.blockers():
		if is_instance_valid(t) and t is TDDamageable:
			(t as TDDamageable).take_damage((t as TDDamageable).max_health * (1.0 - WRECKED_LEFT))
	director.checkpoint_reached("cp4")


## A tower placed for free (the wrecked ones; a checkpoint's): the tower id is
## the builder's when the host places it (tower_add), else the state's.
func _place_free(kind: StringName, at: Vector3, yaw: float, tid: String) -> void:
	if tid != "":
		super._place_free(kind, at, yaw, tid)
		return
	var b := stand.builder
	for k in b.catalog().size():
		if b.entry(k).get("id") == kind:
			b.select(k)
	b.grant_free(kind)
	var item := b.place(at)
	if item == null and b.is_aiming():
		b.aim_pending(Vector3(sin(yaw), 0.0, cos(yaw)))
		item = b.confirm()


## Everyone the portal takes: the players' bodies and the figures.
func _grabbed() -> Array:
	var out: Array = players.bodies().duplicate()
	for i in _npcs:
		out.append(_npcs[i])
	return out


# --------------------------------------------------------------------------- the host's checks

func has_gear(pid: int) -> bool:
	return taken("gear/%d" % pid)


func _armed() -> bool:
	return has_gear(my_pid)


func _host_check(st: String) -> bool:
	match st:
		"cellar":
			if _any_near(MissionHouse.PORTAL_DOOR, DOOR_REACH):
				set_stage("ghost")
				return true
		"gear":
			var all := not players.all_pids().is_empty()
			for pid in players.all_pids():
				if not has_gear(pid):
					all = false
			if all:
				set_stage("fight")
				return true
		"grab":
			if _any_near(MissionHouse.PORTAL, GRAB_REACH):
				set_stage("pull")
				return true
	return false


## Host: E. A teammate's revive first (MissionScene's); then the gear rack and
## the brick pile.
func interact(pid: int) -> bool:
	if super.interact(pid):
		return true
	var body := body_of(pid)
	if body == null or bool(director.state.players.get(str(pid), {}).get("down", false)):
		return false
	var p := body.global_position
	if _stage in ["gear", "fight"] and not has_gear(pid) and _flat(p, GEAR_AT) <= REACH:
		take("gear/%d" % pid, pid)
		return true
	if _stage == "fight" and _flat(p, PILE_AT) <= REACH:
		var have := wallets.get_value(pid, wallets.bricks_field())
		if have >= PILE_CAP:
			return false
		wallets.add(pid, wallets.bricks_field(), minf(PILE_TAKE, PILE_CAP - have))
		if pid == my_pid:
			_say("+%d bricks" % roundi(minf(PILE_TAKE, PILE_CAP - have)), 1.5)
		return true
	return false


func _cue_act(act: int) -> void:
	cues.append(MissionState.act_name(act))
	music.cue_act(act)
	if act == MissionState.Act.DEFENSE:
		_ambient(Color(0.55, 0.3, 0.8), 0.3)
		_start_stand()


func _on_committed(c: Dictionary) -> void:
	super._on_committed(c)
	var s := director.state
	match String(c.do):
		"stand":
			if String(s.stand.kind) == "defense" and int(s.stand.round) == 1 \
					and String(s.stand.phase) == "build" and not _said.has("mend"):
				_said["mend"] = true
				_lines("mend", true)
		"seal":
			if director.is_host and _stage == "fight" and float(s.seal.charge) >= 1.0:
				set_stage("grab")


# --------------------------------------------------------------------------- frame

func _process(delta: float) -> void:
	super._process(delta)
	var now := EstateNet.clock()
	if _stage == "grab":
		_portal_light.light_energy = 1.0 + 2.5 * absf(sin(now * 11.0) * sin(now * 3.3))
	elif _stage == "gone":
		_portal_light.light_energy = 0.0
	var m := _rack.material_override as StandardMaterial3D
	m.emission_enabled = _stage in ["gear", "fight"] and not has_gear(my_pid)
	m.emission = Color(0.9, 0.7, 0.3)
	_show_pull(now - _stage_at)


## The pull: a hand from the portal to each of the four; each machine pulls its
## own player (the others' arrive by their snapshots) and the figures.
func _show_pull(since: float) -> void:
	var on := _stage == "pull"
	var who := _grabbed() if on else []
	while _hands.size() < who.size():
		_hands.append(_shape(BoxMesh.new(), Color(0.65, 0.4, 1.0, 0.7), "Hand", true))
	var k := clampf(since / float(timed.get("pull", 3.5)), 0.0, 1.0)
	var mouth := MissionHouse.PORTAL + Vector3(0.0, 1.2, 0.0)
	for i in _hands.size():
		var h := _hands[i]
		h.visible = on and i < who.size()
		if not h.visible:
			continue
		var t: Node3D = who[i]
		var from: Vector3 = _pull_from.get(t, t.global_position)
		var at := from.lerp(MissionHouse.PORTAL, k * k)
		if t == pawn.body:
			pawn.place(at)
		elif _npcs.values().has(t):
			t.position = at
			t.scale = Vector3.ONE * maxf(1.0 - k * 0.8, 0.2)
		var grip := t.global_position + Vector3(0.0, 1.1, 0.0)
		var span := grip - mouth
		h.position = mouth + span * 0.5
		if span.length() > 0.05:
			h.look_at(grip, Vector3.UP if absf(span.normalized().y) < 0.99 else Vector3.RIGHT)
		h.scale = Vector3(0.25, 0.25, maxf(span.length(), 0.05))


# --------------------------------------------------------------------------- HUD

func _hud_extra(out: PackedStringArray) -> void:
	var s := director.state
	if _stage == "fight" and String(s.stand.kind) == "defense":
		var charge := director.fill_now("charge") if director.is_host else float(s.seal.charge)
		out.append("Round %d/%d %s   Console %d%%   Seal %d" % [int(s.stand.round) + 1,
				int(s.stand.get("rounds", 2)), String(s.stand.phase), roundi(charge * 100.0),
				roundi(float(s.seal.health))])


## What the players are to do now.
func objective() -> String:
	match _stage:
		"cellar":
			return "Get to the basement"
		"gear":
			return "Take the gear from the rack [E]" if not has_gear(my_pid) else "Wait for the others to take theirs"
		"fight":
			if not has_gear(my_pid):
				return "Take the gear from the rack [E]"
			var st: Dictionary = director.state.stand
			if int(st.get("round", 0)) == 1 and String(st.get("phase", "")) == "build":
				return "Mend the wrecked towers: take bricks from the red pile [E], then look at a tower and hold [H]"
			return "Shut the portal: hold them off until the console is charged"
		"grab":
			return "Go near the portal"
	return ""
