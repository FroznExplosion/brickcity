extends SceneTree
## WHAT GODOT'S STATIC MEMORY HOLDS BEFORE A WORLD IS MADE (Docs/TerrainRegions.md
## 2.3). A report, no checks. Headless is enough: scripts, scenes and their
## resources are CPU memory either way (textures there are placeholders, so
## their bytes are not in this count; terrain_mem_probe's teardown has them).
##
##     godot --headless --path . --script res://tools/probes/static_probe.gd [-- --top=N]
##
## 1. The boot: static with the autoloads in.
## 2. Every class_name script loaded, one by one, the static memory each load
##    adds (a script's load pulls in what it preloads -- scenes, shaders,
##    other scripts -- so the first loader of a shared thing pays for it).
## 3. The mine world's scene loaded (not instanced: an instance would save
##    the player's world) -- what is left after the classes.
## 4. ItemCatalog and the content libraries the world reads at start.

var _top := 30


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--top="):
			_top = int(a.get_slice("=", 1))
	_run.call_deferred()


func _static_mb() -> float:
	return Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0


func _run() -> void:
	for i in 5:
		await process_frame
	var boot := _static_mb()
	print("[static] boot (autoloads in): %.1f MB, objects %d, resources %d" % [boot,
			Performance.get_monitor(Performance.OBJECT_COUNT), Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)])
	var rows := []
	var kept := []
	var t0 := _static_mb()
	# -- --list=FILE: only these scripts (one res:// path a line; the mine
	# world's, written by terrain_mem_probe's teardown).
	var only := {}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--list="):
			var f := FileAccess.open(a.get_slice("=", 1), FileAccess.READ)
			if f != null:
				for line in f.get_as_text().split("\n", false):
					only[line.strip_edges()] = true
	if not only.is_empty():
		print("[static] only the %d scripts listed" % only.size())
	for c in ProjectSettings.get_global_class_list():
		var path: String = c.path
		if path.begins_with("res://addons/") or path.begins_with("res://tools/"):
			if not only.has(path):
				continue
		if not only.is_empty() and not only.has(path):
			continue
		var before := _static_mb()
		var r = load(path)
		kept.append(r)
		rows.append([_static_mb() - before, String(c["class"]), path])
	var scripts := _static_mb() - t0
	rows.sort_custom(func(a, b): return a[0] > b[0])
	print("[static] %d class scripts (game's own, not addons or tools) loaded: +%.1f MB; the biggest loads:" % [rows.size(), scripts])
	for r in rows.slice(0, _top):
		print("[static]   %7.2f MB  %-28s %s" % [r[0], r[1], r[2]])
	var before_scene := _static_mb()
	var scene = load("res://scenes/terrain_test.tscn")
	kept.append(scene)
	print("[static] scenes/terrain_test.tscn loaded (not instanced): %+.1f MB" % (_static_mb() - before_scene))
	var deps := ResourceLoader.get_dependencies("res://scenes/terrain_test.tscn")
	print("[static]   its dependencies: %d" % deps.size())
	var b2 := _static_mb()
	if ClassDB.class_exists(&"ItemCatalog") or ResourceLoader.exists("res://scripts/inventory/item_catalog.gd"):
		var cat = load("res://scripts/inventory/item_catalog.gd")
		if cat != null and cat.has_method("ids"):
			var n: int = cat.ids().size()
			print("[static] ItemCatalog: %d items, %+.1f MB" % [n, _static_mb() - b2])
	print("[static] total: %.1f MB (boot %.1f + classes %.1f + scene %.1f + rest %.1f)" % [_static_mb(),
			boot, scripts, b2 - before_scene, _static_mb() - b2])
	kept.clear()
	quit()
