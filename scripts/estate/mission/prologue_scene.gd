class_name PrologueScene
extends MissionScene
## The prologue: the night it happened (Docs/EstateStory.md 4), played in the
## mission's placeholder box house (scenes/estate/prologue.tscn) until the
## real house exists.
##
##     godot --path . res://scenes/estate/prologue.tscn
##
## The four are always there: the husband, the wife and two friends. Players
## take the roles in player order (one player is the husband, two are the
## couple ...); an empty role is a figure that never fights, stays at the
## back, and is grabbed with the rest.
##
## Stages, every machine shows them from the host's `prologue_stage` command
## (the state key `prologue/stage`, so a friend joining late sees where it is):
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
##   gone    black; the host marks the hub's beat "prologue" and the team goes
##           to the hub (MissionRun.prologue_done)
##
## Not yet: the menu exterior's lock and gate, the cameras pulling back in the
## grab, voices. The lines are content/estate/data/prologue.json.

signal finished

const STAGE := &"prologue_stage"
const GEAR := &"prologue_gear"
const K_STAGE := "prologue/stage"
const K_GEAR := "prologue/gear/"
const STAGES := ["fire", "storm", "cellar", "ghost", "gear", "fight", "grab", "pull", "gone"]
## Seconds a stage lasts before the host moves on. "gear" and "grab" also end
## early (every player has the gear; a player near the portal); "cellar" and
## "fight" wait for the players.
const TIMED := {"fire": 7.0, "storm": 5.0, "ghost": 5.0, "gear": 25.0, "grab": 10.0,
		"pull": 3.5, "gone": 3.0}
const LINES_REL := "data/prologue.json"
const LINE_SECONDS := 2.6
## The living room's fireplace (the foyer's east wall) and the four around it.
const FIREPLACE := Vector3(7.4, 0.0, 4.0)
const SLOTS := [Vector3(5.2, 0.05, 2.8), Vector3(5.2, 0.05, 5.2),
		Vector3(3.4, 0.05, 2.4), Vector3(3.4, 0.05, 5.6)]
const MUG_AT := Vector3(6.3, 0.0, 4.0)
## The portal room: the gear rack, the brick pile, where the roles nobody plays
## wait during the fight, the wrecked towers on their pedestals.
const GEAR_AT := Vector3(-33.0, 0.0, 12.0)
const PILE_AT := Vector3(-33.0, 0.0, -4.0)
const BACK := [Vector3(-34.0, 0.05, 15.5), Vector3(-35.6, 0.05, 16.2),
		Vector3(-37.2, 0.05, 15.5), Vector3(-38.8, 0.05, 16.2)]
const WRECKED := [["blaster", Vector3(-41.0, 0.0, 0.0)], ["blaster", Vector3(-47.0, 0.0, 0.0)]]
## How much of a wrecked tower is left.
const WRECKED_LEFT := 0.3
const REACH := 2.4
const DOOR_REACH := 3.0
const GRAB_REACH := 7.0
## The pile: bricks a press, up to a full purse.
const PILE_TAKE := 15.0
const PILE_CAP := 90.0
const ROLE_COLOURS := [Color(0.25, 0.35, 0.6), Color(0.6, 0.25, 0.3), Color(0.3, 0.5, 0.3), Color(0.55, 0.45, 0.25)]

var roles: Array = ["husband", "wife", "friend", "friend"]
var role_names := {"husband": "The Husband", "wife": "The Wife", "friend": "A Friend", "ghost": "???"}
var lines := {}
## The stages' lengths (a probe shortens them).
var timed: Dictionary = TIMED.duplicate()
## For the probes: stages shown here, in order; whether the end was reached.
var shown: Array[String] = []
var ended := false

var _stage := ""
var _stage_at := 0.0
var _queue: Array = []
var _line_next := 0.0
var _said := {}
var _npcs := {}               # role index -> Node3D
var _fire_light: OmniLight3D
var _cellar_light: OmniLight3D
var _portal_light: OmniLight3D
var _mug: Node3D
var _spill: Node3D
var _ghost_fig: Node3D
var _rack: MeshInstance3D
var _hands: Array[MeshInstance3D] = []
var _pull_from := {}          # node -> where its pull started
var _fade: ColorRect
var _ended_host := false


func _init() -> void:
	relic = "prologue"
	rounds_file = "data/prologue_rounds.json"
	start_bricks = 30.0
	start_plasma = 80.0


# --------------------------------------------------------------------------- start

## No rooms that wake: the house is the couple's home tonight.
func _build_rooms() -> void:
	pass


## The prologue is easy unless asked otherwise (`--tier=`).
func _tier_wanted() -> int:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--tier="):
			return EstateDifficulty.parse(a.substr(7))
	return EstateDifficulty.EASY


func _begin() -> void:
	_load_lines()
	director.defense_rounds = 2
	director.win_on_full_seal = false
	_build_set()
	net.handle(STAGE, func(args: Array, _from: int) -> void:
		net.state.set_value(K_STAGE, String(args[0]))
		_show_stage(String(args[0]), true))
	net.handle(GEAR, func(args: Array, _from: int) -> void:
		net.state.set_value(K_GEAR + str(int(args[0])), true))
	net.state.changed.connect(func(k: String, _v: Variant) -> void:
		if k == "players":
			_refresh_cast())
	# A scene made before its machine joined: where the host's prologue is.
	net.joined.connect(func() -> void:
		var now := String(net.state.get_value(K_STAGE, ""))
		if _stage == "" and now != "":
			_show_stage(now, false))
	_refresh_cast()
	var st := String(net.state.get_value(K_STAGE, ""))
	if st != "":
		_show_stage(st, false)      # a friend joining late: where it is, no lines
	elif director.is_host:
		director.checkpoint_reached("cp1")
		set_stage("fire")


func _load_lines() -> void:
	for path in ContentPacks.every(LINES_REL):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not (parsed is Dictionary):
			continue
		if parsed.get("roles") is Array and (parsed.roles as Array).size() == 4:
			roles = parsed.roles
		for k in parsed.get("names", {}):
			role_names[k] = String(parsed.names[k])
		for k in parsed.get("lines", {}):
			lines[k] = parsed.lines[k]


## The fireplace, the mug, the lights, the gear rack, the pile, the ghost, the
## fade: placeholders in the box house.
func _build_set() -> void:
	_box(FIREPLACE + Vector3(0.0, 0.7, 0.0), Vector3(0.6, 1.4, 1.6), Color(0.35, 0.2, 0.15), "Fireplace")
	_fire_light = OmniLight3D.new()
	_fire_light.light_color = Color(1.0, 0.55, 0.25)
	_fire_light.light_energy = 1.4
	_fire_light.omni_range = 7.0
	add_child(_fire_light)
	_fire_light.position = FIREPLACE + Vector3(-0.6, 0.6, 0.0)
	_box(MUG_AT + Vector3(0.0, 0.35, 0.0), Vector3(0.5, 0.7, 0.5), Color(0.4, 0.28, 0.18), "SideTable")
	_mug = _shape(CylinderMesh.new(), Color(0.9, 0.9, 0.85), "Mug")
	(_mug as MeshInstance3D).mesh.top_radius = 0.06
	(_mug as MeshInstance3D).mesh.bottom_radius = 0.06
	(_mug as MeshInstance3D).mesh.height = 0.12
	_mug.position = MUG_AT + Vector3(0.0, 0.76, 0.0)
	_spill = _shape(CylinderMesh.new(), Color(0.25, 0.15, 0.08), "Spill")
	(_spill as MeshInstance3D).mesh.top_radius = 0.35
	(_spill as MeshInstance3D).mesh.bottom_radius = 0.35
	(_spill as MeshInstance3D).mesh.height = 0.01
	_spill.position = MUG_AT + Vector3(-0.6, 0.01, 0.2)
	_spill.visible = false
	_cellar_light = _light(Vector3(-8.0, 0.4, 4.0), Color(0.6, 0.25, 1.0), 4.0)
	_portal_light = _light(MissionHouse.PORTAL + Vector3(0.0, 1.5, 0.0), Color(0.6, 0.25, 1.0), 10.0)
	_rack = _box(GEAR_AT + Vector3(0.0, 0.9, 0.0), Vector3(1.6, 1.8, 0.4), Color(0.6, 0.45, 0.2), "GearRack")
	_box(PILE_AT + Vector3(0.0, 0.3, 0.0), Vector3(1.4, 0.6, 1.0), DefenseLooks.RED, "BrickPile")
	_ghost_fig = _shape(CapsuleMesh.new(), Color(0.7, 0.5, 1.0, 0.6), "TheGhost", true)
	_ghost_fig.visible = false
	var layer := CanvasLayer.new()
	layer.layer = 5
	add_child(layer)
	_fade = ColorRect.new()
	_fade.color = Color(0, 0, 0, 0)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(_fade)


func _box(centre: Vector3, size: Vector3, col: Color, label: String) -> MeshInstance3D:
	var b := BoxMesh.new()
	b.size = size
	var mi := _shape(b, col, label)
	mi.position = centre
	return mi


func _shape(mesh: PrimitiveMesh, col: Color, label: String, glow := false) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = label
	mi.mesh = mesh
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	if col.a < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if glow:
		m.emission_enabled = true
		m.emission = Color(col.r, col.g, col.b)
		m.emission_energy_multiplier = 1.2
	mi.material_override = m
	add_child(mi)
	return mi


func _light(at: Vector3, col: Color, reach: float) -> OmniLight3D:
	var l := OmniLight3D.new()
	l.light_color = col
	l.light_energy = 0.0
	l.omni_range = reach
	add_child(l)
	l.position = at
	return l


# --------------------------------------------------------------------------- the four

## The players in order: role i is played by cast()[i]; a role past the end is
## a figure.
func cast() -> Array:
	var pids: Array = players.all_pids().duplicate()
	pids.sort()
	return pids


func role_of(pid: int) -> int:
	var i := cast().find(pid)
	return i if i < roles.size() else -1


func role_name(i: int) -> String:
	return role_names.get(String(roles[i]), String(roles[i])) if i >= 0 and i < roles.size() else ""


## Figures for the roles nobody plays (made, or freed when a player takes one).
func _refresh_cast() -> void:
	var n := mini(cast().size(), roles.size())
	for i in roles.size():
		var want := i >= n
		if want and not _npcs.has(i):
			var fig := Node3D.new()
			fig.name = "Figure_%s_%d" % [roles[i], i]
			add_child(fig)
			var body := MeshInstance3D.new()
			body.mesh = CapsuleMesh.new()
			(body.mesh as CapsuleMesh).height = 1.75
			(body.mesh as CapsuleMesh).radius = 0.3
			var m := StandardMaterial3D.new()
			m.albedo_color = ROLE_COLOURS[i]
			body.material_override = m
			body.position.y = 0.875
			fig.add_child(body)
			var tag := Label3D.new()
			tag.text = role_name(i)
			tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			tag.font_size = 40
			tag.position.y = 2.05
			fig.add_child(tag)
			_npcs[i] = fig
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

func stage() -> String:
	return _stage


## Host: on to stage `st`, every machine together. What only the host does
## (the door, the stand) happens here.
func set_stage(st: String) -> void:
	if not director.is_host or st == _stage:
		return
	net.act(STAGE, [st])
	match st:
		"cellar":
			director.door_set("cellar", true)
		"fight":
			_start_fight()
		"gone":
			pass


func next_stage(st: String) -> String:
	var i := STAGES.find(st)
	return STAGES[i + 1] if i >= 0 and i + 1 < STAGES.size() else ""


## Every machine: what stage `st` looks like. `fresh` when it has just
## happened (its lines, the lightning, the walk); a late joiner gets the look.
func _show_stage(st: String, fresh: bool) -> void:
	_stage = st
	_stage_at = EstateNet.clock()
	shown.append(st)
	var past := STAGES.find(st)
	_mug.visible = past < STAGES.find("storm")
	_spill.visible = not _mug.visible
	_cellar_light.light_energy = 1.6 if st in ["cellar", "ghost"] else 0.0
	_portal_light.light_energy = 2.5 if past >= STAGES.find("ghost") and past < STAGES.find("gone") else 0.0
	if past >= STAGES.find("storm"):
		_lights_out()
	match st:
		"fire":
			_ambient(Color(0.9, 0.7, 0.5), 0.45)
			_lines("fire", fresh)
		"storm":
			if fresh:
				_lightning()
			_lines("storm", fresh)
		"cellar":
			_ambient(Color(0.35, 0.35, 0.55), 0.18)
			if fresh:
				var mine := role_of(my_pid)
				var c: Dictionary = lines.get("control", {})
				if mine >= 0 and c.has(String(roles[mine])):
					_queue.append([String(roles[mine]), String(c[String(roles[mine])])])
			_lines("cellar", fresh)
		"ghost":
			if fresh:
				_ghost_walks()
			_lines("ghost", fresh)
		"gear":
			_lines("gear", fresh)
		"fight":
			_lines("fight", fresh)
		"grab":
			# The stand is over on every machine: its ghosts burst.
			stand.finish()
			for g in ghost_by_id:
				if g != null and is_instance_valid(g) and (g as BaseGhost).phase != BaseGhost.Phase.GONE:
					(g as BaseGhost).queue_free()
			_tracks.clear()
			_ambient(Color(0.6, 0.3, 0.9), 0.35)
			_lines("grab", fresh)
		"pull":
			_pull_from.clear()
			for t in _grabbed():
				_pull_from[t] = (t as Node3D).global_position
			_lines("pull", fresh)
	_place_cast(fresh and st in ["grab"])


func _lines(key: String, fresh: bool) -> void:
	if not fresh:
		return
	for l in lines.get(key, []):
		if l is Array and l.size() >= 2:
			_queue.append([String(l[0]), String(l[1])])


func _lights_out() -> void:
	for id in house.lights:
		for l in house.lights[id]:
			(l as OmniLight3D).light_energy = 0.04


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

## Players in the scene and heard from (a remote one not heard from yet stands
## at the origin).
func _present_bodies() -> Array:
	var out: Array = []
	for b in _alive_bodies():
		var trk: Variant = (b as Node).get("track")
		if trk is EstateTrack and (not (trk as EstateTrack).has_samples()
				or (b as Node3D).global_position.length() < 0.01):
			continue
		out.append(b)
	return out


func _any_near(at: Vector3, reach: float) -> bool:
	for b in _present_bodies():
		if _flat((b as Node3D).global_position, at) <= reach:
			return true
	return false


func has_gear(pid: int) -> bool:
	return bool(net.state.get_value(K_GEAR + str(pid), false))


func _armed() -> bool:
	return has_gear(my_pid)


func _check_players() -> void:
	if _restoring or not director.is_host or _stage == "":
		return
	match _stage:
		"cellar":
			if _any_near(MissionHouse.PORTAL_DOOR, DOOR_REACH):
				set_stage("ghost")
				return
		"gear":
			var all := not players.all_pids().is_empty()
			for pid in players.all_pids():
				if not has_gear(pid):
					all = false
			if all:
				set_stage("fight")
				return
		"grab":
			if _any_near(MissionHouse.PORTAL, GRAB_REACH):
				set_stage("pull")
				return
	if timed.has(_stage) and EstateNet.clock() - _stage_at >= float(timed[_stage]):
		if _stage == "gone":
			_end()
		else:
			set_stage(next_stage(_stage))


## Host: the end. The flashback pools go (the score lands in a "prologue"
## chest no room shows), the hub's beat is marked and the team goes to the hub
## (MissionRun.prologue_done); played on its own, it stays black.
func _end() -> void:
	if _ended_host:
		return
	_ended_host = true
	ended = true
	wallets.flashback_end()
	finished.emit()
	var run = get_tree().root.get_node_or_null(NodePath(MissionRun.NAME))
	if run != null and run.has_method("prologue_done"):
		run.prologue_done()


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
		net.act(GEAR, [pid])
		return true
	if _stage == "fight" and _flat(p, PILE_AT) <= REACH:
		var have := wallets.get_value(pid, wallets.bricks_field())
		if have >= PILE_CAP:
			return false
		wallets.add(pid, wallets.bricks_field(), minf(PILE_TAKE, PILE_CAP - have))
		return true
	return false


## No ghosts by pacing: the prologue's are the stand's.
func _on_wants(_kind: StringName, _count: int) -> void:
	pass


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


## Still by the fire, and being pulled: no walking.
func _legs() -> void:
	if _stage in ["", "fire", "storm", "pull", "gone"]:
		pawn.speed_mult = 0.0
		_slowed = true
		return
	super._legs()


# --------------------------------------------------------------------------- frame

func _process(delta: float) -> void:
	super._process(delta)
	var now := EstateNet.clock()
	if not _queue.is_empty() and now >= _line_next:
		var l: Array = _queue.pop_front()
		var who := String(l[0])
		_say("%s: %s" % [role_names.get(who, who), l[1]] if who != "" else "-- %s --" % l[1], LINE_SECONDS)
		_line_next = now + LINE_SECONDS
	var since := now - _stage_at
	if _fire_light != null:
		_fire_light.light_energy = 1.2 + 0.25 * sin(now * 9.0) * sin(now * 3.7)
	if _stage == "grab":
		_portal_light.light_energy = 1.0 + 2.5 * absf(sin(now * 11.0) * sin(now * 4.3))
	(_rack.material_override as StandardMaterial3D).emission_enabled = _stage in ["gear", "fight"] and not has_gear(my_pid)
	(_rack.material_override as StandardMaterial3D).emission = Color(0.9, 0.7, 0.3)
	_show_pull(since)
	var fade := 0.0
	if _stage == "gone":
		fade = clampf(since / 1.5, 0.0, 1.0)
		_portal_light.light_energy = 0.0
	_fade.color.a = fade


## The pull: a hand from the portal to each of the four; each machine pulls its
## own player (the others' arrive by their snapshots) and the figures.
func _show_pull(since: float) -> void:
	var on := _stage == "pull"
	var who := _grabbed() if on else []
	while _hands.size() < who.size():
		var h := _shape(BoxMesh.new(), Color(0.65, 0.4, 1.0, 0.7), "Hand", true)
		_hands.append(h)
	var k := clampf(since / float(timed.pull), 0.0, 1.0)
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

func _update_hud() -> void:
	var s := director.state
	var out := PackedStringArray()
	out.append("THE NIGHT IT HAPPENED")
	var mine := role_of(my_pid)
	if mine >= 0:
		out.append("You are %s" % role_name(mine).to_lower())
	var goal := objective()
	if goal != "":
		out.append(goal)
	if _stage == "fight" and String(s.stand.kind) == "defense":
		var charge := director.fill_now("charge") if director.is_host else float(s.seal.charge)
		out.append("Round %d/%d %s   Console %d%%   Seal %d" % [int(s.stand.round) + 1,
				int(s.stand.get("rounds", 2)), String(s.stand.phase), roundi(charge * 100.0),
				roundi(float(s.seal.health))])
	if _armed():
		out.append("Bricks %d    Plasma %d" % [roundi(wallets.get_value(my_pid, wallets.bricks_field())),
				roundi(wallets.get_value(my_pid, wallets.plasma_field()))])
	var keys := "[E] take / help up"
	if _armed():
		keys += "   [F] beam   [LMB] fire"
	if stand.is_running():
		keys += "   [B] build   [H] mend a tower   [Enter] send the wave"
	out.append(keys)
	_hud.text = "\n".join(out)
	_banner.text = _event if Time.get_ticks_msec() / 1000.0 < _event_until else ""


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
				return "Mend the towers: bricks from the pile [E], hold [H] on a tower"
			return "Shut the portal: hold them off until the console is charged"
		"grab":
			return "Go near the portal"
	return ""
