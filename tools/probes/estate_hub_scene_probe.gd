extends SceneTree

## The hub scene (Docs/EstateHub.md 1, step 3): House's level in play mode
## with the hub's build, the hub's state drawn on it, E at things, and the trip
## to a relic's mission and back. Headless; saves only to user://dev/.
##
##     godot --headless --path . --script res://tools/probes/estate_hub_scene_probe.gd
##
## What each check is for:
##   boot      the first hub makes the net, state and director and hands them
##             to MissionRun; a new estate (no save) counts its first visit.
##   level     House's level, play mode, the hub's build; the player stands at
##             its spawn; the hub's panels are attached and drawn as the state.
##   lamps     a circuit is lit only with its fuse ok and its wing lit: the
##             foyer (always lit) on, the east (dark) off; a fuse blown puts
##             its lamps out; E at the fuse box mends it.
##   planks    a window broken (a story beat's panel_set) is drawn broken; E
##             next to it boards it (planks are free).
##   bars      the wing door's bars: no request takes them off while the wing
##             is dark, not the hub's op and not a bare panel_ask.
##   relic     E at the relic takes the team on its mission (the scene
##             changes); giving up brings a new hub scene, its panels drawn
##             and the panel command the hub's again.
##   win       a won mission comes back with the wing lit: its bars off, its
##             lamps on, the caretaker speaking.
##   save      the host saved the hub to the given path.

const SAVE := "user://dev/estate_hub_scene.json"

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


func _wait(seconds: float) -> void:
	await create_timer(seconds).timeout


func _hub_scene() -> HubScene:
	return current_scene as HubScene


func _run() -> void:
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(SAVE)
	var s := (load("res://scenes/estate/hub.tscn") as PackedScene).instantiate() as HubScene
	s.scripted = true
	s.save_path = SAVE
	root.add_child(s)
	current_scene = s
	await process_frame
	await process_frame
	var run := root.get_node_or_null(MissionRun.NAME) as MissionRun
	_ok("boot: MissionRun holds the net, state and director",
			run != null and run.net == s.net and run.hub == s.hub and run.director == s.director
			and s.net.get_parent() == run)
	_ok("boot: a new estate, first visit counted (%s, %d)" % [s.loaded, s.hub.visits() if s.hub else -1],
			s.loaded == "missing" and s.hub.visits() == 1)
	_ok("level: House's level in play mode with the hub's build",
			s.level.play and s.level.wings.size() == 1 and s.level.wings[0].build == "house/hub")
	_ok("level: the player at the spawn",
			s.pawn.body.global_position.distance_to(s.level.spawn_point()) < 1.5)
	var p := s.level.panels_with("foyer_w1")
	_ok("level: the hub's panels attached", p != null and s.hub.panels == p)
	var drawn := true
	for id in s.hub.kinds:
		if p.panels.has(id) and p.look(id) != s.hub.panel(id):
			drawn = false
	_ok("level: every panel drawn as the state", drawn)

	var lamps: EstateLamps = s.level.wings[0].lamps
	_ok("lamps: foyer on (always lit), east off (dark)",
			lamps.is_on("foyer_l1") and not lamps.is_on("east_l1"))
	s.hub.commit("fuse_set", ["foyer", "blown"])
	_ok("lamps: a blown fuse puts its circuit out", not lamps.is_on("foyer_l1"))
	s.pawn.body.global_position = s.level.point("fuse_foyer")
	var o := s.what_is_near()
	_ok("lamps: at the fuse box E offers to mend it (%s)" % str(o.get("op", "")), o.get("op", "") == "fuse_set")
	s.interact()
	_ok("lamps: E mends it, the foyer lit again",
			s.hub.fuse("foyer") == "ok" and lamps.is_on("foyer_l1"))

	s.hub.commit("panel_set", ["foyer_w2", true])
	_ok("planks: a window broken is drawn broken", p.look("foyer_w2") == "broken")
	s.pawn.body.global_position = p.centre("foyer_w2") + p.outward("foyer_w2") * 1.0
	o = s.what_is_near()
	_ok("planks: next to it E offers boards (%s)" % str(o.get("text", "")),
			o.get("op", "") == "panel_set" and o.args[0] == "foyer_w2")
	s.interact()
	_ok("planks: boarded, and drawn so", s.hub.panel("foyer_w2") == "boarded" and p.look("foyer_w2") == "boarded")

	var rej := s.hub.rejected
	s.hub.request("panel_set", ["east_door_bars", "broken"])
	s.hub.panel_state.panel_set("east_door_bars", "broken")
	_ok("bars: nothing takes them off while the wing is dark",
			s.hub.panel("east_door_bars") == "intact" and p.look("east_door_bars") == "intact"
			and s.hub.rejected == rej + 1)

	# Furniture: a hit piece asks the hub; its furniture_set breaks it on every
	# machine and in the state (so a save and the next hub scene keep it).
	var rooms: EstateRooms = s.level.wings[0].rooms
	var eye := s.level.point("relic_brickwell") + Vector3(0, 0.5, 2.0)
	rooms.apply(rooms.choose(eye, [], 1000000), 1000000)
	var table := rooms.find_furniture("foyer_table")
	var laid_ok := not (table.laid as Dictionary).is_empty()
	if laid_ok:
		var bw := s.level.bricks.world
		var tx := bw.get_chunk_transform(int(table.laid.chunk))
		bw.apply_hit(int(table.laid.chunk), tx * Vector3(0.5, 0.3, 0.5), 0.4)
		rooms.check_hits()
	_ok("furniture: a hit table is broken through the hub (%s, %s)" % [s.hub.furniture("foyer_table"),
			rooms.furniture_look("foyer_table")],
			laid_ok and s.hub.furniture("foyer_table") == "broken" and rooms.furniture_look("foyer_table") == "broken")

	run.return_after = 0.5
	s.pawn.body.global_position = s.level.point("relic_brickwell")
	o = s.what_is_near()
	_ok("relic: at the pedestal E offers the mission (%s)" % str(o.get("text", "")),
			o.get("op", "") == "mission_start")
	# T steps the tier (Docs/HauntRun.md 13.1): medium -> hard, carried by mission_start.
	s.step_tier()
	o = s.what_is_near()
	_ok("relic: T picks the tier (%s), the offer carries it" % EstateDifficulty.tier_name(s.tier),
			s.tier == EstateDifficulty.HARD and int((o.get("args", []) as Array)[1]) == EstateDifficulty.HARD
			and String(o.text).contains("hard"))
	var hub := s.hub
	s.interact()
	await _wait(0.3)
	var m := current_scene
	_ok("relic: E takes the team on the mission", m is MissionScene and hub.in_mission()
			and not is_instance_valid(s))
	_ok("relic: ...at the tier picked (the mission reads %s)" % (
			EstateDifficulty.tier_name((m as MissionScene).tier) if m is MissionScene else "-"),
			int(hub.mission().get("tier", -1)) == EstateDifficulty.HARD
			and m is MissionScene and (m as MissionScene).tier == EstateDifficulty.HARD)
	run.give_up()
	await _wait(0.3)
	var s2 := _hub_scene()
	_ok("relic: given up, a new hub scene", s2 != null and s2.hub == run.hub and not is_instance_valid(m))
	if s2 == null:
		_finish()
		return
	var p2 := s2.level.panels_with("foyer_w1")
	_ok("relic: ...its panels drawn as the state",
			p2 != null and s2.hub.panels == p2 and p2.look("foyer_w2") == "boarded")
	_ok("furniture: the new hub scene shows the table broken",
			s2.level.furniture_with("foyer_table") != null
			and s2.level.furniture_with("foyer_table").furniture_look("foyer_table") == "broken")
	s2.hub.commit("panel_set", ["foyer_w1", true])
	_ok("relic: ...and the panel command the hub's again", p2.look("foyer_w1") == "broken")

	s2.hub.commit("mission_start", ["brickwell"])
	await _wait(0.3)
	var m2 := current_scene
	var m2_mission := m2 is MissionScene
	if m2_mission:
		(m2 as MissionScene).director.act_changed.emit(int(MissionState.Act.DEFENSE), int(MissionState.Act.WON))
	await _wait(1.2)
	var s3 := _hub_scene()
	_ok("win: back to a hub scene", s3 != null and m2_mission and not is_instance_valid(m2))
	if s3 == null:
		_finish()
		return
	var p3 := s3.level.panels_with("east_door_bars")
	var lamps3: EstateLamps = s3.level.wings[0].lamps
	_ok("win: the wing lit, its bars off (%s, %s)" % [s3.hub.wing("east"), s3.hub.panel("east_door_bars")],
			s3.hub.wing("east") == "lit" and s3.hub.panel("east_door_bars") == "broken"
			and p3.look("east_door_bars") == "broken")
	_ok("win: the east lamps on", lamps3.is_on("east_l1"))
	_ok("win: the caretaker speaks (%s)" % s3.line, s3.line != "")

	await _wait(1.2)
	var saved := FileAccess.file_exists(SAVE)
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(SAVE)) if saved else null
	_ok("save: the host saved the hub (%d saves)" % run.saves, saved and d is Dictionary and run.saves > 0)
	_finish()


func _finish() -> void:
	print("[estate-hub-scene] %d ok, %d FAIL" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
