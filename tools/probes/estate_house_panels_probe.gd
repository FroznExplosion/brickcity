extends SceneTree

## EstatePanels (Docs/EstateHouse.md 5, 9.4; step 3), headless:
##
##     godot --headless --path . --script res://tools/probes/estate_house_panels_probe.gd
##
## A wall with three panels marked: a window, a weak wall, a tool lock (torch).
##   - each is laid intact from its own bricks, out of the shell;
##   - a window broken by hits throws its bricks, is boarded, can be broken again;
##   - a weak wall ignores plasma, breaks to kinetic, is mended to its bricks;
##   - illegal requests do nothing (boarding a weak wall, breaking a broken one);
##   - with a committer set, a request only asks: the look waits for show_state;
##   - the tool lock opens only to its tool, through panel_set, and shows open.

var _pass := 0
var _fail := 0


func check(ok: bool, what: String) -> void:
	if ok:
		_pass += 1
		print("  ok   ", what)
	else:
		_fail += 1
		print("  FAIL ", what)


func _house() -> BuildRecipe:
	var r := BuildRecipe.new()
	for z in range(0, 8, 2):
		for x in range(0, 32, 4):
			r.add("brick_2x4_x", Vector3i(x, 0, z), 4)
	for course in 6:
		for x in range(0, 32, 4):
			r.add("brick_2x4_x", Vector3i(x, 3 + course * 3, 0), 2)
	r.meta["structure"] = {"marks": [
		{"kind": "panel", "panel": "window", "id": "win", "lo": [4, 6, 0], "hi": [7, 11, 1]},
		{"kind": "panel", "panel": "weak_wall", "id": "weak", "lo": [12, 3, 0], "hi": [19, 11, 1]},
		{"kind": "panel", "panel": "tool_lock", "id": "lock", "tool": "torch",
				"lo": [24, 3, 0], "hi": [27, 11, 1]},
	]}
	return r


func _alive(panels: EstatePanels, id: String) -> int:
	var laid: Dictionary = panels.panels[id].laid
	return 0 if laid.is_empty() else panels.bricks.world.get_alive_block_count(int(laid.chunk))


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	print("estate_house_panels_probe")
	var shell := EstateShell.new()
	root.add_child(shell)
	var s := shell.build_from(_house())
	var bricks := DefenseBricks.new()
	root.add_child(bricks)
	var panels := EstatePanels.new()
	shell.add_child(panels)
	panels.setup(shell, bricks)
	print("  shell %d bricks, %d panels holding %d" % [s.bricks, s.panels, s.panel_bricks])
	for id in ["win", "weak", "lock"]:
		var n: int = (panels.panels[id].recipe as BuildRecipe).size()
		check(panels.look(id) == "intact" and _alive(panels, id) == n and n > 0,
				"%s laid intact from its own %d bricks (%d alive)" % [id, n, _alive(panels, id)])

	# The window: hits break it, its bricks fly.
	var made := bricks.pieces_made
	for i in 20:
		panels.panel_hit("win", 10.0)
	await _frames(2)
	check(panels.look("win") == "broken", "the window broke under hits")
	check(bricks.pieces_made > made, "its bricks flew as pieces (%d)" % (bricks.pieces_made - made))
	check(_alive(panels, "win") == 0, "nothing of it left in the wall")
	panels.panel_board("win")
	check(panels.look("win") == "boarded" and _alive(panels, "win") > 0,
			"boarded: %d planks laid" % _alive(panels, "win"))
	panels.panel_set("win", true)
	check(panels.look("win") == "broken", "boards break again")

	# The weak wall.
	panels.panel_hit("weak", 9999.0, "energy")
	check(panels.look("weak") == "intact", "plasma does not break a weak wall")
	panels.panel_board("weak")
	check(panels.look("weak") == "intact", "a weak wall cannot be boarded")
	panels.panel_hit("weak", 9999.0, "kinetic")
	check(panels.look("weak") == "broken", "kinetic breaks it")
	panels.panel_set("weak", true)
	check(panels.look("weak") == "broken", "breaking a broken panel does nothing")
	panels.panel_set("weak", false)
	var wn: int = (panels.panels["weak"].recipe as BuildRecipe).size()
	check(panels.look("weak") == "intact" and _alive(panels, "weak") == wn, "mended to its own bricks")

	# A committer: requests ask, the look waits.
	var asked := []
	panels.commit = func(op: String, args: Array) -> void: asked.append([op, args])
	panels.panel_set("weak", true)
	check(panels.look("weak") == "intact" and asked.size() == 1 and asked[0][1] == ["weak", "broken"],
			"with a committer the request is sent, the look unchanged (%s)" % str(asked))
	panels.show_state("weak", "broken")
	check(panels.look("weak") == "broken", "the committed state shows")
	panels.commit = Callable()

	# The tool lock.
	var lock: ToolLock = panels.panels["lock"].lock
	check(lock != null and not lock.is_open(), "the tool lock has a ToolLock, shut")
	check(not lock.apply_tool(&"freeze", 5.0), "the wrong tool does nothing")
	lock.apply_tool(&"torch", 5.0)
	check(panels.look("lock") == "broken" and lock.is_open(),
			"its tool opens it through panel_set (look %s, open %s)" % [panels.look("lock"), lock.is_open()])
	var c := panels.centre("lock")
	check(absf(c.x - shell.cell_position(Vector3i(26, 0, 0)).x) < 0.5, "aim point at the panel's middle (%s)" % str(c))

	print("\n%d ok, %d failed" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
