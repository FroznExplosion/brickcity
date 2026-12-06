extends SceneTree

## The relic loop (Docs/EstateHub.md 5): MissionRun takes the team from the
## hub to a relic's mission and back, with one EstateNet throughout. Headless;
## loads the real mission scene (scenes/estate/mission_test.tscn) and the haunt
## room, without their gates.
##
##     godot --headless --path . --script tools/probes/estate_hub_run_probe.gd
##
## What each check is for:
##   adopt      the net, hub state and director live under the root, so a
##              change of scene cannot free them.
##   go         mission_start makes the relic's scene current, handed the hub's
##              own net before it is ready (no second connection), and the old
##              scene goes; the mission starts its own flashback on that net.
##   win        the mission's director reaching WON brings everyone back after
##              a pause: relic stabilised, wing lit, the visit counted, the
##              mission scene gone, the net still alive.
##   give up    a mission given up comes back with nothing taken away.
##   fallback   the haunt room (no director) is won by its room clearing.
##   act        the act number MissionRun reads is MissionState's WON.
##
## Writes nothing.

const LAYOUT_REL := "data/estate_hub.json"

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


func _run() -> void:
	var layout: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(ContentPacks.resolve(LAYOUT_REL)))
	# A second relic for the haunt room, so its fallback is tried too.
	(layout.relics as Array).append({"id": "parlour", "name": "The Parlour", "wing": "",
			"scene": "res://scenes/estate/haunt_room.tscn"})
	var net := EstateNet.new()
	var hub := HubState.new(net, layout)
	hub.start_new()
	var dir := HubDirector.new(hub, layout)
	var stub := Node3D.new()
	stub.name = "HubStub"
	var hub_scene := PackedScene.new()
	hub_scene.pack(stub)
	stub.free()
	var first := hub_scene.instantiate()
	root.add_child(first)
	current_scene = first

	var run := MissionRun.of(self)
	run.return_after = 0.5
	run.adopt(net, hub, dir, hub_scene)
	_ok("adopt: the net lives under the root's MissionRun",
			net.get_parent() == run and run.get_parent() == root and MissionRun.of(self) == run)
	_ok("act: MissionRun's WON is MissionState's", MissionRun.ACT_WON == MissionState.Act.WON)

	dir.arrive()
	dir.start_mission("brickwell")
	await _wait(0.3)
	var m := current_scene
	_ok("go: the relic's mission is the current scene (%s)" % (m.name if m else "none"),
			m is MissionScene and run.mission == m and hub.in_mission())
	_ok("go: ...handed the hub's own net", m is MissionScene and (m as MissionScene).net == net
			and net.get_parent() == run)
	_ok("go: ...and the hub scene is gone", not is_instance_valid(first))
	_ok("go: the mission started its flashback on that net", net.state.has("flashback"))

	if m is MissionScene:
		var d := (m as MissionScene).director
		d.act_changed.emit(int(MissionState.Act.DEFENSE), int(MissionState.Act.WON))
	await _wait(0.2)
	var still := current_scene == m
	await _wait(0.8)
	var back := current_scene
	_ok("win: a pause, then back to the hub (%s)" % (back.name if back else "none"),
			still and back != null and back.name.begins_with("HubStub") and not run.in_mission())
	_ok("win: relic stabilised, wing lit, visit counted (%s, %s, %d)" % [
			hub.relic("brickwell"), hub.wing("east"), hub.visits()],
			hub.relic("brickwell") == "stabilised" and hub.wing("east") == "lit" and hub.visits() == 2)
	_ok("win: the mission scene is gone, the net is not",
			not is_instance_valid(m) and is_instance_valid(net) and net.get_parent() == run)

	dir.start_mission("brickwell")
	await _wait(0.3)
	var m2 := current_scene
	var m2_mission := m2 is MissionScene
	run.give_up()
	await _wait(0.3)
	_ok("give up: back to the hub, nothing taken away (%s, visit %d)" % [hub.relic("brickwell"), hub.visits()],
			m2_mission and not is_instance_valid(m2) and current_scene.name.begins_with("HubStub")
			and hub.relic("brickwell") == "stabilised" and hub.visits() == 3)

	dir.start_mission("parlour")
	await _wait(0.3)
	var h := current_scene
	var is_haunt := h != null and h.get("room") is Node
	if is_haunt:
		(h.get("room") as Node).emit_signal("cleared")
	await _wait(1.0)
	_ok("fallback: the haunt room is won by its room clearing (%s)" % hub.relic("parlour"),
			is_haunt and not is_instance_valid(h) and hub.relic("parlour") == "stabilised"
			and current_scene.name.begins_with("HubStub"))

	print("[estate-hub-run] %d ok, %d FAIL" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
