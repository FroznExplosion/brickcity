extends SceneTree

## What House gives the hub (Docs/EstateHub.md 8, EstateHouse.md 9.11), headless:
##
##     godot --headless --path . --script res://tools/probes/estate_house_hub_probe.gd
##
## The level with the hub's layout (layouts/hub.json, the build house/hub):
##   - every panel of the hub's layout (content/estate/data/estate_hub.json) is
##     in the build, of the same kind, starting as the layout says;
##   - the bars on the wing door: no hit opens them, a request does;
##   - lamps by circuit: "foyer" and "east", switched off and on;
##   - the points the hub needs: the relic, the fuse boxes, the spawn.

var _pass := 0
var _fail := 0


func check(ok: bool, what: String) -> void:
	if ok:
		_pass += 1
		print("  ok   ", what)
	else:
		_fail += 1
		print("  FAIL ", what)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	print("estate_house_hub_probe")
	var level := (load("res://scenes/estate/estate_level.tscn") as PackedScene).instantiate() as EstateLevel
	level.layout_name = "hub"
	level.play = true
	root.add_child(level)
	await process_frame
	check(level.wings.size() == 1 and level.wings[0].build == "house/hub", "the hub's build laid")
	var hub = JSON.parse_string(FileAccess.get_file_as_string("res://content/estate/data/estate_hub.json"))
	for p: Dictionary in hub.get("panels", []):
		var id := str(p.id)
		var panels := level.panels_with(id)
		check(panels != null and panels.kind(id) == str(p.kind), "hub panel %s (%s) is in the build" % [id, p.kind])
		if panels != null:
			check(panels.look(id) == str(p.get("start", "intact")), "  starts %s" % panels.look(id))
	var bars := level.panels_with("east_door_bars")
	check(bars != null and bars.kind("east_door_bars") == "bars" and bars.look("east_door_bars") == "intact",
			"bars on the wing door, standing")
	if bars != null:
		bars.panel_hit("east_door_bars", 99999.0)
		bars.panel_hit("east_door_bars", 99999.0, "energy")
		check(bars.look("east_door_bars") == "intact", "no hit opens the bars")
		bars.panel_set("east_door_bars", true)
		check(bars.look("east_door_bars") == "broken", "a request (the hub's wing_set) takes them off")
		check(bars.room("east_door_bars") == "foyer" and bars.room("east_w1") == "east", "panels know their room")
	var lamps: EstateLamps = level.wings[0].lamps
	var circuits := lamps.circuits()
	check(circuits.has("foyer") and circuits.has("east"), "lamps on circuits %s" % str(circuits))
	check(level.set_circuit("east", false) == 2 and not lamps.is_on("east_l1") and lamps.is_on("foyer_l1"),
			"the east circuit off, the foyer's still on")
	check(not (lamps.lamps["east_l1"].light as OmniLight3D).visible, "its lights are out")
	level.set_circuit("east", true)
	check(lamps.is_on("east_l2"), "and on again")
	for id in ["relic_brickwell", "fuse_foyer", "fuse_east", "spawn"]:
		check(level.point(id) != Vector3.INF, "point %s at %s" % [id, str(level.point(id))])
	print("\n%d ok, %d failed" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
