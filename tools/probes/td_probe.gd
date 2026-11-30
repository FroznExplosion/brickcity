extends SceneTree

## The tower-defense module (scripts/td/, from BoomerBorder) in this project's build.
##
##     godot --headless --path . --script res://tools/probes/td_probe.gd [-- --only=td]
##
## Runs BoomerBorder's own headless checks, unchanged but for paths: the lane graph
## (LaneGraph, the C++ class in the brick extension), the lane walker, the defense
## layer (fields, blockers, turrets, builder, waves, threat, stasis, repair, level
## files, the wave menu) and the open layer (funnels, flow fields, snapping).
## They are what says the module still behaves as its README promises once it lives
## here. Each check file is a Node in tools/probes/td_checks/; `--only=<name>` runs one
## (lane_graph, lane_walk, td_system, outskirts_system, ghost). `ghost` is the
## possessed-prop ghost system (scripts/ghosts/, Docs/Defense.md 7).

const CHECKS := ["lane_graph", "lane_walk", "td_system", "outskirts_system", "ghost"]

var _failed := 0


func _initialize() -> void:
	# Loading UserPaths makes user://dev/, where the checks write their files.
	print("td probe (files in %s)" % UserPaths.DEV)
	var only := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--only="):
			only = a.substr(7)
	_run.call_deferred(only)


func _run(only: String) -> void:
	var ran := 0
	for c in CHECKS:
		if not only.is_empty() and c != only:
			continue
		var node: Node = load("res://tools/probes/td_checks/%s_checks.gd" % c).new()
		node.name = c
		var done := [false, 0]
		node.checks_done.connect(func(fails: int) -> void:
			done[0] = true
			done[1] = fails)
		root.add_child(node)
		while not done[0]:
			await process_frame
		print("[td] %s: %s" % [c, "pass" if done[1] == 0 else "%d FAILED" % done[1]])
		_failed += done[1]
		ran += 1
		node.queue_free()
		await process_frame
	if ran == 0:
		print("[td] no check called '%s'" % only)
		_failed = 1
	print("td probe: %s" % ("ALL PASS" if _failed == 0 else "%d FAILURE(S)" % _failed))
	quit(1 if _failed > 0 else 0)
