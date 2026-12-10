class_name StoryScene
extends MissionScene
## A played story scene (Docs/EstateStory.md 4-5): the relic mission's scene
## with its own start, in the mission's placeholder box house until the real
## house exists. PrologueScene (the night it happened) and RobbersScene (years
## later) are built on it.
##
## A story scene is a list of STAGES. The host moves from one to the next
## (`set_stage`): on a timer (`timed`), or when its check says the players did
## the thing (`_host_check`). Every machine shows the host's stage from the
## command `story_stage` [story id, stage] (state `story/<id>/stage`, so a
## friend joining late is put where the story is, without its lines).
##
## Lines are banners from a content file (`lines_rel`, a later pack's key
## replacing this one's), queued one after another: [speaker, text], speaker
## a role ("" for a stage line). Players take the roles in player order.
##
## The last stage is "gone": black, then the host ends the scene (the
## flashback pools go, `finished`, and MissionRun.story_done moves the team
## on to the next story scene or the hub).
##
## What a subclass gives: `story_id`, `stages`, `timed`, `lines_rel`,
## `frozen` (stages where nobody walks), `title`; `_build_set`, `_look`
## (every machine), `_host_enters`, `_host_check` (host), `objective`.

signal finished

const STAGE := &"story_stage"
## A thing taken (E): [what, pid]. State `story/<id>/taken/<what>` = the pid.
const TAKE := &"story_take"
const LINE_SECONDS := 2.6
## The living room (the foyer, for now): the fireplace, the side table where
## the mug stood (EstateStory.md 4, 5.1).
const FIREPLACE := Vector3(7.4, 0.0, 4.0)
const MUG_AT := Vector3(6.3, 0.0, 4.0)
const REACH := 2.4

var story_id := ""
var stages: Array = []
## Stage -> seconds before the host moves on by itself (a probe shortens them).
var timed := {}
var lines_rel := ""
var title := ""
## Stages where nobody walks.
var frozen: Array = []
var roles: Array = []
var role_names := {}
var lines := {}
## For the probes: stages shown here, in order; whether the end was reached.
var shown: Array[String] = []
var ended := false

var _stage := ""
var _stage_at := 0.0
var _queue: Array = []
var _line_next := 0.0
var _said := {}
var _fade: ColorRect
var _fire_light: OmniLight3D
var _mug: Node3D
var _spill: Node3D
var _ended_host := false


# --------------------------------------------------------------------------- start

## No rooms that wake: the story's ghosts are its own.
func _build_rooms() -> void:
	pass


## A story scene is easy unless asked otherwise (`--tier=`).
func _tier_wanted() -> int:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--tier="):
			return EstateDifficulty.parse(a.substr(7))
	return EstateDifficulty.EASY


func _begin() -> void:
	_load_lines()
	_build_set()
	net.handle(STAGE, func(args: Array, _from: int) -> void:
		if String(args[0]) != story_id:
			return
		net.state.set_value(stage_key(), String(args[1]))
		_show_stage(String(args[1]), true))
	net.handle(TAKE, func(args: Array, _from: int) -> void:
		net.state.set_value(taken_key(String(args[0])), int(args[1]))
		_on_taken(String(args[0]), int(args[1])))
	net.state.changed.connect(func(k: String, _v: Variant) -> void:
		if k == "players":
			_on_cast())
	# A scene made before its machine joined: where the host's story is.
	net.joined.connect(func() -> void:
		var now := String(net.state.get_value(stage_key(), ""))
		if _stage == "" and now != "":
			_show_stage(now, false))
	_on_cast()
	var st := String(net.state.get_value(stage_key(), ""))
	if st != "":
		_show_stage(st, false)      # a friend joining late: where it is, no lines
	elif director.is_host:
		_host_start()
		set_stage(String(stages[0]))


func stage_key() -> String:
	return "story/%s/stage" % story_id


func taken_key(what: String) -> String:
	return "story/%s/taken/%s" % [story_id, what]


## Who took `what` (-1: nobody yet).
func taken_by(what: String) -> int:
	return int(net.state.get_value(taken_key(what), -1))


func taken(what: String) -> bool:
	return taken_by(what) >= 0


## Host: player `pid` takes `what`, every machine sees it.
func take(what: String, pid: int) -> void:
	if director.is_host and not taken(what):
		net.act(TAKE, [what, pid])


func _load_lines() -> void:
	for path in ContentPacks.every(lines_rel):
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not (parsed is Dictionary):
			continue
		if parsed.get("roles") is Array and not (parsed.roles as Array).is_empty():
			roles = parsed.roles
		for k in parsed.get("names", {}):
			role_names[k] = String(parsed.names[k])
		for k in parsed.get("lines", {}):
			lines[k] = parsed.lines[k]


## The scene's set. The base makes the fade; a subclass calls it first.
func _build_set() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 5
	add_child(layer)
	_fade = ColorRect.new()
	_fade.color = Color(0, 0, 0, 0)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(_fade)


## The living room's fireplace, side table and mug (on the table, or spilled
## on the floor by it).
func _living_room() -> void:
	_box(FIREPLACE + Vector3(0.0, 0.7, 0.0), Vector3(0.6, 1.4, 1.6), Color(0.35, 0.2, 0.15), "Fireplace")
	_fire_light = OmniLight3D.new()
	_fire_light.light_color = Color(1.0, 0.55, 0.25)
	_fire_light.light_energy = 0.0
	_fire_light.omni_range = 7.0
	add_child(_fire_light)
	_fire_light.position = FIREPLACE + Vector3(-0.6, 0.6, 0.0)
	_box(MUG_AT + Vector3(0.0, 0.35, 0.0), Vector3(0.5, 0.7, 0.5), Color(0.4, 0.28, 0.18), "SideTable")
	var mug := CylinderMesh.new()
	mug.top_radius = 0.06
	mug.bottom_radius = 0.06
	mug.height = 0.12
	_mug = _shape(mug, Color(0.9, 0.9, 0.85), "Mug")
	_mug.position = MUG_AT + Vector3(0.0, 0.76, 0.0)
	var spill := CylinderMesh.new()
	spill.top_radius = 0.35
	spill.bottom_radius = 0.35
	spill.height = 0.01
	_spill = _shape(spill, Color(0.25, 0.15, 0.08), "Spill")
	_spill.position = MUG_AT + Vector3(-0.6, 0.01, 0.2)


func _mug_spilled(yes: bool) -> void:
	_mug.visible = not yes
	_spill.visible = yes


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


## A capsule figure with a name tag (a role nobody plays, a cut's stand-in).
func _figure(label: String, col: Color, tag_text: String) -> Node3D:
	var fig := Node3D.new()
	fig.name = label
	add_child(fig)
	var body := MeshInstance3D.new()
	var cap := CapsuleMesh.new()
	cap.height = 1.75
	cap.radius = 0.3
	body.mesh = cap
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	body.material_override = m
	body.position.y = 0.875
	fig.add_child(body)
	if tag_text != "":
		var tag := Label3D.new()
		tag.text = tag_text
		tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		tag.font_size = 40
		tag.position.y = 2.05
		fig.add_child(tag)
	return fig


func _lights_out() -> void:
	for id in house.lights:
		for l in house.lights[id]:
			(l as OmniLight3D).light_energy = 0.04


# --------------------------------------------------------------------------- the cast

## The players in order: role i is played by cast()[i].
func cast() -> Array:
	var pids: Array = players.all_pids().duplicate()
	pids.sort()
	return pids


func role_of(pid: int) -> int:
	var i := cast().find(pid)
	return i if i < roles.size() else -1


func role_name(i: int) -> String:
	return role_names.get(String(roles[i]), String(roles[i])) if i >= 0 and i < roles.size() else ""


## The team changed (a player joined or left).
func _on_cast() -> void:
	pass


# --------------------------------------------------------------------------- stages

func stage() -> String:
	return _stage


func stage_index(st: String) -> int:
	return stages.find(st)


## Has the story reached stage `st`?
func reached(st: String) -> bool:
	return stage_index(_stage) >= stage_index(st) and stage_index(st) >= 0


## Host: on to stage `st`, every machine together.
func set_stage(st: String) -> void:
	if not director.is_host or st == _stage or st == "":
		return
	net.act(STAGE, [story_id, st])
	_host_enters(st)


func next_stage(st: String) -> String:
	var i := stages.find(st)
	return String(stages[i + 1]) if i >= 0 and i + 1 < stages.size() else ""


## Every machine: what stage `st` looks like; `fresh` when it has just
## happened (its lines, its moves), not when a late joiner catches up.
func _show_stage(st: String, fresh: bool) -> void:
	_stage = st
	_stage_at = EstateNet.clock()
	shown.append(st)
	_look(st, fresh)
	_lines(st, fresh)


## Queue the lines of `key` (only when `fresh`).
func _lines(key: String, fresh: bool) -> void:
	if not fresh:
		return
	for l in lines.get(key, []):
		if l is Array and l.size() >= 2:
			_queue.append([String(l[0]), String(l[1])])


# Subclass hooks.
func _host_start() -> void:
	director.checkpoint_reached("cp1")


func _look(_st: String, _fresh: bool) -> void:
	pass


func _host_enters(_st: String) -> void:
	pass


## Host: true when it moved the story on.
func _host_check(_st: String) -> bool:
	return false


func _on_taken(_what: String, _pid: int) -> void:
	pass


func objective() -> String:
	return ""


## The black over the screen now (`since` seconds into the stage).
func _fade_alpha(st: String, since: float) -> float:
	return clampf(since / 1.5, 0.0, 1.0) if st == "gone" else 0.0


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


func _check_players() -> void:
	if _restoring or not director.is_host or _stage == "":
		return
	if _host_check(_stage):
		return
	if timed.has(_stage) and EstateNet.clock() - _stage_at >= float(timed[_stage]):
		if _stage == "gone":
			_end()
		else:
			set_stage(next_stage(_stage))


## Host: the end. The flashback pools go (the score lands in a chest named for
## the story, which no room shows); MissionRun moves the team on (story_done).
## Played on its own, it stays black.
func _end() -> void:
	if _ended_host:
		return
	_ended_host = true
	ended = true
	wallets.flashback_end()
	finished.emit()
	var run = get_tree().root.get_node_or_null(NodePath(MissionRun.NAME))
	if run != null and run.has_method("story_done"):
		run.story_done(story_id)


## No ghosts by pacing: a story's ghosts are its own.
func _on_wants(_kind: StringName, _count: int) -> void:
	pass


## A cut, a pull: no walking.
func _legs() -> void:
	if _stage == "" or _stage in frozen:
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
	if _fire_light != null and _fire_light.light_energy > 0.0:
		_fire_light.light_energy = 1.2 + 0.25 * sin(now * 9.0) * sin(now * 3.7)
	_fade.color.a = _fade_alpha(_stage, now - _stage_at)


func _update_hud() -> void:
	var out := PackedStringArray()
	out.append(title)
	var mine := role_of(my_pid)
	if mine >= 0:
		out.append("You are %s" % role_name(mine).to_lower())
	var goal := objective()
	if goal != "":
		out.append(goal)
	_hud_extra(out)
	var aimed := tower_hint()
	if aimed != "":
		out.append(aimed)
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


func _hud_extra(_out: PackedStringArray) -> void:
	pass
