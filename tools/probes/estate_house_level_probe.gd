extends SceneTree

## EstateLevel (Docs/EstateHouse.md 9.9; step 5a), headless:
##
##     godot --headless --path . --script res://tools/probes/estate_house_level_probe.gd
##
##   - the grounds open the layout's world from the estate pack (so the terrain
##     editor's Ctrl+S writes there), not the heightfield test's;
##   - every wing of the layout is laid, standing on the ground under its middle;
##   - its panels are laid intact, its tool lock is there;
##   - the shell's collision is in the physics space: a ray down onto the floor hits it;
##   - PLAY mode: no terrain editor, the free camera off (never current, no
##     mouse), and the terrain follows the view handed over (set_view).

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
	print("estate_house_level_probe")
	var level := (load("res://scenes/estate/estate_level.tscn") as PackedScene).instantiate() as EstateLevel
	root.add_child(level)
	for i in 10:
		await physics_frame
	var wp := str(level.grounds.get("_world_path"))
	check(wp.contains("content/estate/worlds/estate_grounds"), "grounds open the estate's world (%s)" % wp)
	check(level.wings.size() == (level.layout.get("wings", []) as Array).size() and level.wings.size() > 0,
			"every wing laid (%d)" % level.wings.size())
	var far_want := int(level.layout.get("far_tiles", 50))
	var far_got := int(load("res://scripts/terrain/heightfield_scene.gd").get("FAR_TILES"))
	check(far_got == far_want, "the far ground reaches the layout's far_tiles (%d)" % far_got)
	if level.wings.is_empty():
		_end()
		return
	var shell: EstateShell = level.wings[0].shell
	var r: BuildRecipe = BuildRecipe.load_from(ContentPacks.resolve("builds/%s.json" % level.wings[0].build))
	var cell := BrickWorld.get_cell_size()
	var size: Vector3i = r.bounds()[1]
	var mid := Vector2(shell.position.x + size.x * cell.x * 0.5, shell.position.z + size.z * cell.z * 0.5)
	var ground := EstateLevel.ground_height(mid)
	check(absf(shell.position.y - ground) < 0.01, "the wing stands on the ground under its middle (%.2f / %.2f m)" % [shell.position.y, ground])
	var panels: EstatePanels = level.wings[0].panels
	var intact := 0
	for id in panels.panels:
		intact += 1 if panels.look(id) == "intact" else 0
	check(intact == panels.panels.size() and intact > 0, "panels laid intact (%d)" % intact)
	var has_lock := false
	for id in panels.panels:
		has_lock = has_lock or panels.panels[id].lock != null
	check(has_lock, "the tool lock is there")
	# A ray down onto the middle of the floor.
	var space := level.get_world_3d().direct_space_state
	# A clear patch of floor (tiled, no furniture): cell (4, 4).
	var top := shell.global_position + Vector3(4.5 * cell.x, 1.5, 4.5 * cell.z)
	var q := PhysicsRayQueryParameters3D.create(top, top + Vector3.DOWN * 10.0)
	var hit := space.intersect_ray(q)
	check(not hit.is_empty() and absf(float(hit.position.y) - (shell.global_position.y + 4 * cell.y)) < 0.2,
			"the floor collides (hit at %s)" % str(hit.get("position", "nothing")))
	level.queue_free()
	await process_frame
	await _play()
	_end()


func _play() -> void:
	var level := (load("res://scenes/estate/estate_level.tscn") as PackedScene).instantiate() as EstateLevel
	level.play = true
	root.add_child(level)
	var g := level.grounds
	check(g.get("_editor") == null, "play: no terrain editor")
	var free_cam: Camera3D = g.get("_camera")
	check(free_cam != null and not free_cam.current and not bool(free_cam.get("capture_mouse")),
			"play: the free camera is off (not current, no mouse)")
	var view := Camera3D.new()
	root.add_child(view)
	view.current = true
	var stud := BrickWorld.get_stud_metres()
	var tile_m := BrickTerrain.get_tile_studs() * stud
	view.global_position = Vector3(tile_m * 3.5, 30.0, tile_m * 2.5)
	level.set_view(view)
	for i in 20:
		await process_frame
	var centre: Vector2i = g.get("_streamer").get("_centre")
	check(centre.x >= 2 and centre.y >= 1,
			"play: the terrain streams round the view, not the free camera (centre tile %s)" % str(centre))
	var sp := level.spawn_point()
	check(sp.y > EstateLevel.ground_height(Vector2(sp.x, sp.z)), "spawn point above the ground (%s)" % str(sp))
	level.queue_free()
	view.queue_free()


func _end() -> void:
	print("\n%d ok, %d failed" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
