extends RefCounted

## WHERE THE MINE WORLD'S MEMORY GOES (Docs/TerrainRegions.md 2, stage A0).
## A report, not checks: it decides what stage A and B cut first.
##
##     godot --path . res://scenes/terrain_test.tscn -- --gate=mem
##
## Windowed (video memory is only real with a renderer); the gate's own save
## folder, so the player's world is never touched. Run by MineWorld's
## --gate=mem: the spawn settled, then a flight of ~480 m along X and a
## settle, then a few shots so the edit table is not empty; a second 480 m
## for the water's sections (they must level off).
##
## For each part of the world (the scene's children: Streamer = the near
## tiles, Deep = the cave sections, Far = the coarse rings, Trees, Bricks =
## the overlay, Water ...):
##   * GPU mesh bytes: RenderingServer.mesh_get_surface's vertex, attribute
##     and index data of every distinct mesh drawn (a read-back: probe only).
##   * MultiMesh bytes: instances allocated x their floats (studs, tufts,
##     the overlay's boxes, tree parts).
##   * CPU arrays kept by GDScript (a tile's `_data`, `overlay`, `buffer`).
##   * physics shapes (the tiles' boxes), counted; ~bytes estimated.
## Then the C++ stores (packed tiles, edit table, water sections), a sample
## of every kept tile and drawn deep section counted as runs (what stage A's
## store would hold), and Godot's own totals plus the process's private bytes.

const BOX_SHAPE_BYTES := 400   ## a Jolt box + Godot's shape object, estimated

var _world: Node3D
var _seen_meshes := {}


func run(world: Node3D) -> void:
	_world = world
	# -- --mem-user-settings: the player's own video settings (in memory, never
	# saved), so the shadow maps and screen targets are theirs.
	if "--mem-user-settings" in OS.get_cmdline_user_args():
		print("[mem] the player's video settings: %s" % ", ".join(world.use_user_video_settings()))
	await _settle(240)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--mem-legs="):
			await _leak_run(int(arg.get_slice("=", 1)))
			world.get_tree().quit()
			return
	_report("spawn")
	_shader_census("spawn")
	await _panel_text()
	# What ONE visible ReflectionProbe costs: the renderer makes its whole
	# reflection atlas for the first one (the held-item light box under ground,
	# MineWorld._held_light, is such a probe). It stays made, so the later
	# underground stop shows no jump if this is the cause.
	var v0 := Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED)
	var probe := ReflectionProbe.new()
	probe.interior = true
	probe.cull_mask = 0
	probe.update_mode = ReflectionProbe.UPDATE_ONCE
	probe.ambient_mode = ReflectionProbe.AMBIENT_COLOR
	probe.size = Vector3(4, 4, 4)
	world.get_viewport().get_camera_3d().add_child(probe)
	for i in 20:
		await world.get_tree().process_frame
	print("[mem] one visible ReflectionProbe: textures %.1f -> %.1f MB (reflection atlas %s px x %s)" % [v0 / 1e6,
			Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1e6,
			ProjectSettings.get_setting("rendering/reflections/reflection_atlas/reflection_size"),
			ProjectSettings.get_setting("rendering/reflections/reflection_atlas/reflection_count")])
	probe.queue_free()
	await _renderer_own(world)
	world.set_on_foot(false)
	var w: Node3D = world.walker
	w.place(w.global_position + Vector3(0, 40, 0), Vector3(1, -0.35, 0.2).normalized())
	await _settle(60)
	var from := w.global_position
	for i in 600:
		w.global_position = from + Vector3(1.0, 0.0, 0.2) * float(i) * 0.8
		await world.get_tree().process_frame
	await _settle(300)
	# A few cells edited, so the edit table has entries (shots' cost aside).
	var at: Vector3 = w.global_position
	var stud := BrickWorld.get_stud_metres()
	for k in 40:
		var c := Vector3i(floori(at.x / stud) + k * 3, 0, floori(at.z / stud) + 5)
		c.y = BrickTerrain.surface_plate(c.x, c.z) - 1
		BrickTerrain.carve(Vector3(c.x + 0.5, c.y + 0.5, c.z + 0.5) * Vector3(stud, BrickWorld.get_plate_metres(), stud), 0.5 * stud)
	await _settle(120)
	_report("after a 480 m flight")
	_runs_report()
	_textures()
	# Twice as far: the water's sections must level off, not grow with the
	# distance flown (W3, Docs/MineWaterNext.md 6: wet sections far away are
	# let go or parked).
	var from2 := w.global_position
	for i in 600:
		w.global_position = from2 + Vector3(1.0, 0.0, 0.2) * float(i) * 0.8
		await world.get_tree().process_frame
	await _settle(420)
	var f2: Dictionary = BrickFluid.memory_stats()
	print("[mem] after a second 480 m: C++ water %d sections, %.2f MB (%d parked, %.3f MB; %d far meshes kept, %.3f MB)" % [f2.sections,
			f2.bytes / 1e6, int(f2.get("parked", 0)), int(f2.get("parked_bytes", 0)) / 1e6,
			int(f2.get("far_kept", 0)), int(f2.get("far_kept_bytes", 0)) / 1e6])
	# Underground, so the deep tier (cave sections) is drawn and counted.
	var e: Vector3 = w.global_position
	var top := BrickTerrain.surface_plate(floori(e.x / stud), floori(e.z / stud)) * BrickWorld.get_plate_metres()
	w.place(Vector3(e.x, top - 25.0, e.z), Vector3(1, 0, 0.3).normalized())
	await _settle(120)
	for i in 900:
		if i > 60 and world._deep._tasks.is_empty():
			break
		await world.get_tree().process_frame
	_report("25 m underground")
	_runs_report()
	_shader_census("25 m underground")
	var tree := world.get_tree()
	var keep_alive: RefCounted = self   # the world holds this probe in a meta; the teardown frees the world
	await _teardown()
	keep_alive = null
	tree.quit()


## The metrics panel (F4) shown for 5 s and its text printed: what a player
## sees, and that its worker sample came back.
func _panel_text() -> void:
	var panel: MetricsPanel = _world.get("_metrics")
	if panel == null:
		print("[mem] panel: none")
		return
	panel.set_shown(true)
	for i in 300:
		await _world.get_tree().process_frame
	for line in panel._label.text.split("\n"):
		print("[mem] panel | " + line)
	var out := []
	var a := float(_now()[2]) / 1.048576
	OS.execute("powershell", ["-NoProfile", "-Command",
			"(Get-Process -Id %d).PrivateMemorySize64" % OS.get_process_id()], out)
	var b := float(_now()[2]) / 1.048576
	print("[mem] private now (MiB): ProcessMemory %.0f / %.0f, PowerShell %.0f" % [a, b,
			float(str(out[0]).strip_edges()) / 1048576.0 if not out.is_empty() else -1.0])
	panel.set_shown(false)


## WHO HOLDS GODOT'S STATIC MEMORY, VIDEO AND PRIVATE BYTES (Docs/TerrainRegions.md
## 2.3): the world stopped, then each part freed in turn, and what each free
## gave back. Then the project-wide PBR texture arrays (shader globals, loaded
## at boot for every scene) swapped for a 1x1 array: what they hold.
func _teardown() -> void:
	var tree := _world.get_tree()
	_world.process_mode = Node.PROCESS_MODE_DISABLED
	for i in 10:
		await tree.process_frame
	# Which of the game's class scripts the mine world has loaded: listed to
	# user://dev/mine_loaded_scripts.txt, for static_probe -- --list= to cost
	# them alone (headless).
	var loaded := PackedStringArray()
	for c in ProjectSettings.get_global_class_list():
		if ResourceLoader.has_cached(c.path):
			loaded.append(c.path)
	DirAccess.make_dir_recursive_absolute(UserPaths.DEV)
	var lf := FileAccess.open(UserPaths.DEV + "mine_loaded_scripts.txt", FileAccess.WRITE)
	if lf != null:
		lf.store_string("\n".join(loaded))
		lf.close()
	print("[mem] class scripts loaded: %d of %d (list: %smine_loaded_scripts.txt)" % [loaded.size(),
			ProjectSettings.get_global_class_list().size(), UserPaths.DEV])
	var order := ["Trees", "Water", "Far", "Deep", "Bricks", "Streamer", "Wiring", "Farming",
			"Collapse", "Builder", "Camera", "PlayerKit", "Hands", "PawnBody", "Walker"]
	var last := _now()
	print("[mem] ==== teardown: what each part held ====")
	print("[mem] at the start: static %.1f MB, video %.1f MB, private %.0f MB, objects %d" % [last[0], last[1], last[2], last[3]])
	print("[mem] %-14s %9s %9s %9s %8s" % ["freed", "static", "video", "private", "objects"])
	for name in order:
		var n := _world.get_node_or_null(NodePath(name))
		if n == null:
			continue
		if name == "Streamer":
			last = await _streamer_parts(n, last)
		n.queue_free()
		for i in 20:
			await tree.process_frame
		var now := _now()
		print("[mem] %-14s %+8.1f %+8.1f %+8.0f %+8d" % [name, now[0] - last[0], now[1] - last[1], now[2] - last[2], now[3] - last[3]])
		last = now
	# Every other child, one by one (the panel last: it is not the world's).
	for c in _world.get_children():
		if c is MetricsPanel:
			continue
		var label := "%s (%d)" % [c.name, c.find_children("*", "", true, false).size() + 1]
		c.queue_free()
		for i in 10:
			await tree.process_frame
		var now := _now()
		if absf(now[0] - last[0]) >= 0.5 or absf(now[1] - last[1]) >= 0.5:
			print("[mem] %-14s %+8.1f %+8.1f %+8.0f %+8d" % [label.left(14), now[0] - last[0], now[1] - last[1], now[2] - last[2], now[3] - last[3]])
		last = now
	ItemIcons.texture = null
	for i in 10:
		await tree.process_frame
	var now0 := _now()
	print("[mem] %-14s %+8.1f %+8.1f %+8.0f %+8d" % ["ItemIcons", now0[0] - last[0], now0[1] - last[1], now0[2] - last[2], now0[3] - last[3]])
	last = now0
	print("[mem] left with the world's own node: static %.1f MB, video %.1f MB, private %.0f MB, objects %d" % [last[0], last[1], last[2], last[3]])
	# The world's own variables (settings, edits, tables): its script's
	# members cleared by freeing the node (the panel goes with it). Class
	# statics, the scripts and the renderer stay.
	var root := _world.get_tree().root
	_world.queue_free()
	for i in 10:
		await tree.process_frame
	var now1 := _now()
	print("[mem] %-14s %+8.1f %+8.1f %+8.0f %+8d" % ["the world node", now1[0] - last[0], now1[1] - last[1], now1[2] - last[2], now1[3] - last[3]])
	last = now1
	print("[mem] left: static %.1f MB, video %.1f MB, private %.0f MB, objects %d, root children %d" % [last[0], last[1], last[2], last[3], root.get_child_count()])
	await _class_statics(tree)
	# Nodes out of the tree that nobody freed (pools, kept-for-later nodes):
	# their count, and what kind, by class.
	print("[mem] orphan nodes now: %d (objects %d)" % [int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)),
			int(Performance.get_monitor(Performance.OBJECT_COUNT))])
	if "--mem-orphans" in OS.get_cmdline_user_args():
		Node.print_orphan_nodes()
	# The PBR arrays: replaced in the renderer's globals by a 1x1 array each;
	# nothing else holds them, so they are freed.
	var tiny := Texture2DArray.new()
	var img := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	tiny.create_from_images([img])
	var names := []
	var file_mb := 0.0
	for prop in ProjectSettings.get_property_list():
		var pn: String = prop.name
		if not pn.begins_with("shader_globals/"):
			continue
		var g: Dictionary = ProjectSettings.get_setting(pn)
		if str(g.get("type", "")) != "sampler2DArray":
			continue
		names.append(pn.get_slice("/", 1))
		var path := str(g.get("value", ""))
		file_mb += _imported_mb(path)
	for g in names:
		RenderingServer.global_shader_parameter_set(StringName(g), tiny)
	for i in 30:
		await tree.process_frame
	var now := _now()
	print("[mem] PBR arrays (%d globals, %.1f MB imported files) swapped for 1x1: static %+.1f, video %+.1f, private %+.0f MB" % [
			names.size(), file_mb, now[0] - last[0], now[1] - last[1], now[2] - last[2]])


## The streamer's share by kind, each taken from every tile in turn: the
## collider bodies and their boxes (Jolt), the tiles' kept bake (GDScript
## arrays), the MultiMeshes (studs, tufts), the meshes. Returns the new reading.
func _streamer_parts(streamer: Node, last: Array) -> Array:
	var tree := _world.get_tree()
	var tiles: Array = streamer.tiles()
	var steps := ["bodies", "kept bake", "multimeshes", "meshes", "pools", "tile nodes"]
	for step in steps:
		var shapes := 0
		var shape_set := {}
		var pooled := 0
		if step == "pools":
			for k in TerrainTile._mm_pool:
				pooled += (TerrainTile._mm_pool[k] as Array).size()
			for k in TerrainTile._mmi_pool:
				pooled += (TerrainTile._mmi_pool[k] as Array).size()
			TerrainTile.clear_pool()
		for t in tiles:
			if not is_instance_valid(t):
				continue
			match step:
				"bodies":
					# The bodies only. Their box shapes are shared by size
					# (TerrainTile._box_shapes, BrickTerrain's own) and freed
					# by their owners when the last tile goes; freeing them
					# here freed one shape many times (345 "no owner" errors
					# a run) and read past bodies whose shape list shrank.
					for b in t._bodies:
						for i in PhysicsServer3D.body_get_shape_count(b):
							shape_set[PhysicsServer3D.body_get_shape(b, i)] = true
							shapes += 1
						PhysicsServer3D.free_rid(b)
					t._bodies.clear()
				"kept bake":
					t._data = {}
					t.overlay = PackedFloat32Array()
				"multimeshes":
					for pair in t._mms:
						(pair[1] as MultiMesh).instance_count = 0
				"meshes":
					for mi in t.find_children("*", "MeshInstance3D", true, false):
						mi.mesh = null
				"tile nodes":
					t.queue_free()
		for i in 20:
			await tree.process_frame
		var now := _now()
		print("[mem] %-14s %+8.1f %+8.1f %+8.0f %+8d" % [("  " + step).left(14), now[0] - last[0], now[1] - last[1], now[2] - last[2], now[3] - last[3]])
		if step == "bodies":
			print("[mem]     (%d tiles, %d shape uses, %d distinct shapes, freed with the tiles)" % [
					tiles.size(), shapes, shape_set.size()])
		if step == "pools":
			print("[mem]     (%d pooled MultiMeshes and nodes)" % pooled)
		last = now
	return last


## The class scripts' `static var`s that outlive the world (caches, pools,
## tables, kept meshes): every Dictionary, Array and packed array of every
## loaded class emptied, one class at a time, and what static memory each
## class's emptying gave back (what its statics held, objects they alone kept
## included). The world is gone by now, so nothing reads them again.
func _class_statics(tree: SceneTree) -> void:
	var rows := []
	var t0 := _now()
	for c in ProjectSettings.get_global_class_list():
		if not ResourceLoader.has_cached(c.path):
			continue
		var scr: Script = load(c.path)
		if scr == null:
			continue
		var n := 0
		# A script's own property list holds its static vars (usage
		# SCRIPT_VARIABLE); get_script_property_list is the members'.
		for prop in scr.get_property_list():
			var pn: String = prop.name
			if pn.is_empty() or not (int(prop.usage) & PROPERTY_USAGE_SCRIPT_VARIABLE):
				continue
			var v = scr.get(pn)
			var t := typeof(v)
			var before := float(_now()[0])
			if t == TYPE_DICTIONARY:
				scr.set(pn, {})
			elif t == TYPE_ARRAY:
				(v as Array).clear()
			elif t >= TYPE_PACKED_BYTE_ARRAY:
				scr.set(pn, type_convert(null, t))
			elif t == TYPE_OBJECT and v is Resource:
				scr.set(pn, null)
			else:
				continue
			v = null
			n += 1
			var freed := before - float(_now()[0])
			if freed >= 0.3:
				rows.append([freed, "%s.%s" % [c["class"], pn], n])
	rows.sort_custom(func(x, y): return x[0] > y[0])
	var t1 := _now()
	print("[mem] class statics emptied: static %+.1f MB, private %+.0f MB in all; the statics that held the most:" % [
			t1[0] - t0[0], t1[2] - t0[2]])
	for r in rows.slice(0, 20):
		print("[mem]   %7.2f MB  %s" % [r[0], r[1]])



## An imported texture's file size (its .ctexarray under .godot/imported).
func _imported_mb(path: String) -> float:
	var cfg := ConfigFile.new()
	if cfg.load(path + ".import") != OK:
		return 0.0
	var dest := ""
	for k in cfg.get_section_keys("remap"):
		if str(k).begins_with("path"):
			dest = str(cfg.get_value("remap", k))
	var f := FileAccess.open(dest, FileAccess.READ)
	return f.get_length() / 1048576.0 if f != null else 0.0


## [static MB, video MB, private MB, objects], MB of 10^6 bytes as the reports.
func _now() -> Array:
	var priv := -1.0
	if ClassDB.class_exists(&"ProcessMemory"):
		priv = float(ClassDB.class_call_static(&"ProcessMemory", &"private_mb")) * 1.048576
	return [Performance.get_monitor(Performance.MEMORY_STATIC) / 1e6,
			Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1e6, priv,
			int(Performance.get_monitor(Performance.OBJECT_COUNT))]


## The textures the scene's materials use (mesh surfaces, overrides,
## MultiMeshes, ShaderMaterial uniforms, StandardMaterial3D slots), each once,
## biggest first, sized from its image (mips included). Probe only. What the
## renderer holds beyond them is its own buffers (shadow maps, the screen's
## targets, the sky).
func _textures() -> void:
	var seen := {}
	var mats := {}
	_collect_mats(_world.get_tree().root, mats)
	for m in mats:
		_mat_textures(m, seen)
	for g in RenderingServer.global_shader_parameter_get_list():
		var v = RenderingServer.global_shader_parameter_get(g)
		if v is Texture and not seen.has(v.get_rid()):
			seen[v.get_rid()] = [_tex_bytes(v), "global %s (%s)" % [g, v.get_class()]]
	var keys := seen.keys()
	keys.sort_custom(func(a, b): return seen[a][0] > seen[b][0])
	var total := 0
	for k in keys:
		total += seen[k][0]
	print("[mem] textures the materials use: %d, %.1f MB; the biggest:" % [keys.size(), total / 1e6])
	for k in keys.slice(0, 16):
		print("[mem]   %7.1f MB  %s" % [seen[k][0] / 1e6, seen[k][1]])


func _collect_mats(n: Node, mats: Dictionary) -> void:
	if n is GeometryInstance3D:
		var g := n as GeometryInstance3D
		if g.material_override != null:
			mats[g.material_override] = true
		var mesh: Mesh = null
		if n is MeshInstance3D:
			mesh = (n as MeshInstance3D).mesh
			for i in (n as MeshInstance3D).get_surface_override_material_count():
				var o := (n as MeshInstance3D).get_surface_override_material(i)
				if o != null:
					mats[o] = true
		elif n is MultiMeshInstance3D and (n as MultiMeshInstance3D).multimesh != null:
			mesh = (n as MultiMeshInstance3D).multimesh.mesh
		if mesh != null:
			for i in mesh.get_surface_count():
				var sm := mesh.surface_get_material(i)
				if sm != null:
					mats[sm] = true
	if n is WorldEnvironment and (n as WorldEnvironment).environment != null:
		var env := (n as WorldEnvironment).environment
		if env.sky != null and env.sky.sky_material != null:
			mats[env.sky.sky_material] = true
	for c in n.get_children():
		_collect_mats(c, mats)


## THE SHADERS DRAWN, AND THE PIPELINES COMPILED (Docs/TerrainRegions.md
## 2.3: the game's shaders hold ~620 MB of private bytes in the driver, their
## compiled pipelines). Every material on a drawn thing, by its Shader: a
## file's path, or a variant made at run time (the file's code with a
## `#define` put in) shown by its defines and grouped with the others of the
## same code. Then the renderer's pipeline compilations so far, by source.
func _shader_census(when: String) -> void:
	var mats := {}
	_collect_mats(_world.get_tree().root, mats)
	for m in mats.keys():
		var nx: Material = (m as Material).next_pass
		while nx != null and not mats.has(nx):
			mats[nx] = true
			nx = nx.next_pass
	var shaders := {}    # Shader -> materials using it
	var base_mats := {}  # BaseMaterial3D signature -> count
	for m in mats.keys():
		if m is ShaderMaterial and (m as ShaderMaterial).shader != null:
			var sh: Shader = (m as ShaderMaterial).shader
			shaders[sh] = int(shaders.get(sh, 0)) + 1
		elif m is BaseMaterial3D:
			var b := m as BaseMaterial3D
			var sig := "%s shading %d transparency %d cull %d vcolor %s tex %s" % [b.get_class(), b.shading_mode,
					b.transparency, b.cull_mode, b.vertex_color_use_as_albedo, b.albedo_texture != null]
			base_mats[sig] = int(base_mats.get(sig, 0)) + 1
	var families := {}   # code without defines -> [labels]
	for sh in shaders.keys():
		var code: String = (sh as Shader).code
		var defs := PackedStringArray()
		var body := PackedStringArray()
		for line in code.split("\n"):
			if line.strip_edges().begins_with("#define"):
				defs.append(line.strip_edges().trim_prefix("#define").strip_edges())
			else:
				body.append(line)
		var key := "\n".join(body).hash()
		var label: String = (sh as Shader).resource_path.get_file()
		if label == "":
			label = "(run time) " + (" ".join(defs) if not defs.is_empty() else "no defines")
		if not families.has(key):
			families[key] = []
		(families[key] as Array).append("%s x%d" % [label, int(shaders[sh])])
	print("[shaders] %s: %d materials, %d distinct shaders (%d code families), %d built-in material kinds" % [when,
			mats.size(), shaders.size(), families.size(), base_mats.size()])
	var fam_list := families.values()
	fam_list.sort_custom(func(x: Array, y: Array) -> bool: return x.size() > y.size())
	for f in fam_list:
		print("[shaders]   %d: %s" % [(f as Array).size(), ", ".join(f as Array)])
	for sig in base_mats:
		print("[shaders]   built-in: %s x%d" % [sig, int(base_mats[sig])])
	var names := ["canvas", "mesh", "surface", "draw", "specialization"]
	var parts := PackedStringArray()
	for i in names.size():
		parts.append("%s %d" % [names[i], RenderingServer.get_rendering_info(
				RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_CANVAS + i)])
	print("[shaders] pipelines compiled so far: %s" % ", ".join(parts))


func _mat_textures(m: Material, seen: Dictionary) -> void:
	var vals := []
	if m is ShaderMaterial and (m as ShaderMaterial).shader != null:
		for u in (m as ShaderMaterial).shader.get_shader_uniform_list(true):
			vals.append((m as ShaderMaterial).get_shader_parameter(u.name))
	else:
		for p in m.get_property_list():
			if p.type == TYPE_OBJECT:
				vals.append(m.get(p.name))
	if m.next_pass != null:
		_mat_textures(m.next_pass, seen)
	for v in vals:
		if v is Texture and not seen.has(v.get_rid()):
			seen[v.get_rid()] = [_tex_bytes(v), "%s %s" % [v.get_class(), v.resource_path if v.resource_path != "" else v.resource_name]]


func _tex_bytes(t: Texture) -> int:
	if t is Texture2D:
		var img := (t as Texture2D).get_image()
		return img.get_data_size() if img != null else 0
	if t is TextureLayered:
		var tl := t as TextureLayered
		var img := tl.get_layer_data(0)
		return img.get_data_size() * tl.get_layers() if img != null else 0
	if t is Texture3D:
		var n := 0
		for img in (t as Texture3D).get_data():
			n += (img as Image).get_data_size()
		return n
	return 0


func _settle(frames: int) -> void:
	for i in frames:
		await _world.get_tree().process_frame
	var s = _world._streamer
	for i in 600:
		if s == null or s.bare_near_tiles() == 0:
			break
		await _world.get_tree().process_frame


## -- --mem-legs=N: A LEAK RUN (the user, 2026-11-29: "have you noticed any
## memory leaks, such as the water streams that never unloaded"). Flies N
## legs of ~480 m out at 40 m, then straight back to the start, with one
## line after each leg of everything that could grow. What the world drops
## behind it must come back down; a count that only climbs is a leak.
func _leak_run(legs: int) -> void:
	_world.set_on_foot(false)
	var w: Node3D = _world.walker
	var start: Vector3 = w.global_position + Vector3(0, 40, 0)
	w.place(start, Vector3(1, -0.35, 0.2).normalized())
	await _settle(60)
	_leak_line("start")
	_report("leak: start")
	var dir := Vector3(1.0, 0.0, 0.2).normalized()
	var at := start
	for leg in legs:
		at = await _fly(at, at + dir * 480.0)
		await _settle(180)
		_leak_line("out %d (%.0f m)" % [leg + 1, (at - start).length()])
	at = await _fly(at, start)
	await _settle(300)
	_leak_line("back at start")
	await _settle(600)
	_leak_line("back, 10 s later")
	_report("leak: back at start")


func _fly(from: Vector3, to: Vector3) -> Vector3:
	var w: Node3D = _world.walker
	var n := maxi(1, ceili(from.distance_to(to) / 0.8))
	for i in n:
		w.global_position = from.lerp(to, float(i + 1) / float(n))
		await _world.get_tree().process_frame
	return to


func _leak_line(when: String) -> void:
	var m: Dictionary = BrickTerrain.memory_stats()
	var f: Dictionary = BrickFluid.memory_stats()
	var priv := 0.0
	var out := []
	OS.execute("powershell", ["-NoProfile", "-Command",
			"(Get-Process -Id %d).PrivateMemorySize64" % OS.get_process_id()], out)
	if not out.is_empty():
		priv = float(str(out[0]).strip_edges()) / 1e6
	var trees: Node = _world._trees
	var tree_mmis: int = trees.find_children("*", "MultiMeshInstance3D", true, false).size() if trees != null else 0
	var far_n: int = _world._far.find_children("*", "MeshInstance3D", true, false).size() if _world._far != null else 0
	print("[leak] %-18s private %5.0f MB, static %4.0f, video %4.0f | nodes %5d objects %6d resources %5d | tiles %3d deep %3d far meshes %3d | packs %3d %.1f MB | water %4d sect %.0f MB (%d wet) | tree MMIs %4d trees %5d | far dying %d graveyard %d" % [
			when, priv, Performance.get_monitor(Performance.MEMORY_STATIC) / 1e6,
			Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1e6,
			Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
			Performance.get_monitor(Performance.OBJECT_COUNT),
			Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT),
			_world._streamer.tile_count(), _world._deep._secs.size(), far_n,
			m.packs_kept, m.packs_bytes / 1e6, f.sections, f.bytes / 1e6, f.wet,
			tree_mmis, int(trees.get("count")) if trees != null else 0,
			_world._far_dying.size(), TerrainCoarse._graveyard.size()])


func _report(when: String) -> void:
	_seen_meshes.clear()
	print("[mem] ==== %s ====" % when)
	print("[mem] %-14s %6s %8s %9s %8s %9s %9s %7s" % ["part", "nodes", "meshes", "mesh MB", "mm inst", "mm MB", "cpu MB", "shapes"])
	var tot := {}
	for c in _world.get_children():
		var r := {"nodes": 0, "meshes": 0, "mesh_b": 0, "mm_inst": 0, "mm_b": 0, "cpu_b": 0, "shapes": 0}
		_walk(c, r)
		if r.nodes <= 1 and r.mesh_b == 0 and r.mm_b == 0 and r.cpu_b == 0:
			continue
		print("[mem] %-14s %6d %8d %9.2f %8d %9.2f %9.2f %7d" % [str(c.name).left(14), r.nodes, r.meshes,
				r.mesh_b / 1e6, r.mm_inst, r.mm_b / 1e6, r.cpu_b / 1e6, r.shapes])
		for k in r:
			tot[k] = tot.get(k, 0) + r[k]
	print("[mem] %-14s %6d %8d %9.2f %8d %9.2f %9.2f %7d" % ["TOTAL", tot.nodes, tot.meshes,
			tot.mesh_b / 1e6, tot.mm_inst, tot.mm_b / 1e6, tot.cpu_b / 1e6, tot.shapes])
	print("[mem] shapes ~%.2f MB (at ~%d B a box, estimated)" % [tot.shapes * BOX_SHAPE_BYTES / 1e6, BOX_SHAPE_BYTES])
	_tile_keys()
	var s = _world._streamer
	if s != null:
		print("[mem] streamer: %d tiles resident (near_radius %d, keep_radius %d)" % [s.tile_count(), s.near_radius, s.keep_radius])
	var d = _world._deep
	if d != null:
		print("[mem] deep: %d sections resident (radius %d, up %d, down %d)" % [d._secs.size(), d.radius, d.up, d.down])
	var m: Dictionary = BrickTerrain.memory_stats()
	print("[mem] C++ packed tiles: %d kept, %.2f MB (%d pieces, %d B a piece)" % [m.packs_kept,
			m.packs_bytes / 1e6, m.packs_pieces, m.piece_bytes])
	print("[mem] C++ edit table: %d edits, %.3f MB (tables kept for readers included)" % [m.edits, m.edits_bytes / 1e6])
	# The live cells (Docs/HandoffEditCells.md step 2): tiles' and deep
	# sections' cells with the edits written in, 64 of each at most.
	var lv: Dictionary = BrickTerrain.get_tile_pack_stats(false)
	print("[mem] C++ live cells: %d tiles %.2f MB, %d sections %.2f MB" % [int(lv.get("live_kept", 0)),
			float(lv.get("live_bytes", 0)) / 1e6, int(lv.get("live_sec_kept", 0)), float(lv.get("live_sec_bytes", 0)) / 1e6])
	# The bake by region's kept regions (Docs/HandoffEditCells.md 5a): Godot
	# PackedArrays, so in the static count; let go at the world's exit.
	print("[mem] C++ region cache: %d tiles, %d regions, %.2f MB (static)" % [int(lv.get("region_tiles", 0)),
			int(lv.get("region_kept_regions", 0)), float(lv.get("region_bytes", 0)) / 1e6])
	var f: Dictionary = BrickFluid.memory_stats()
	print("[mem] C++ water: %d sections, %.2f MB (%d ever written, %d wet; %d evicted so far; %d parked, %.3f MB; %d far meshes kept, %.3f MB)" % [f.sections,
			f.bytes / 1e6, f.written, f.wet, int(BrickFluid.stats().get("evicted", 0)), int(f.get("parked", 0)),
			int(f.get("parked_bytes", 0)) / 1e6, int(f.get("far_kept", 0)), int(f.get("far_kept_bytes", 0)) / 1e6])
	print("[mem] Godot static %.1f MB; video %.1f MB (textures %.1f, buffers %.1f); objects %d, nodes %d, resources %d" % [
			Performance.get_monitor(Performance.MEMORY_STATIC) / 1e6,
			Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1e6,
			Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1e6,
			Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / 1e6,
			Performance.get_monitor(Performance.OBJECT_COUNT),
			Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
			Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)])
	var out := []
	OS.execute("powershell", ["-NoProfile", "-Command",
			"$p = Get-Process -Id %d; '{0} {1}' -f $p.PrivateMemorySize64, $p.WorkingSet64" % OS.get_process_id()], out)
	if not out.is_empty():
		var parts: PackedStringArray = str(out[0]).strip_edges().split(" ")
		if parts.size() == 2:
			print("[mem] process: private %.0f MB, working set %.0f MB" % [int(parts[0]) / 1e6, int(parts[1]) / 1e6])


## What the near tiles keep of their bake on the CPU (TerrainTile._data), by
## key, biggest first: the keys left after upload are what each tile needs
## again (studs for the ring switch, scatter, boxes for the next collider).
func _tile_keys() -> void:
	var per := {}
	var tiles := 0
	for t in _world.find_children("*", "", true, false):
		if not t is TerrainTile:
			continue
		tiles += 1
		var d: Dictionary = t.get("_data")
		for k in d:
			per[k] = int(per.get(k, 0)) + _bytes(d[k])
		# The overlay's brick list, kept beside _data (the teardown's "kept
		# bake" step frees both): every resident tile has one, the overlay
		# reads those within its 12 m.
		per["(overlay)"] = int(per.get("(overlay)", 0)) + _bytes(t.get("overlay"))
	var keys := per.keys()
	keys.sort_custom(func(a, b): return per[a] > per[b])
	var parts := PackedStringArray()
	for k in keys:
		if per[k] >= 100000:
			parts.append("%s %.1f" % [k, per[k] / 1e6])
	print("[mem] tiles' kept bake (%d tiles), MB by key: %s" % [tiles, ", ".join(parts)])


func _walk(n: Node, r: Dictionary) -> void:
	r.nodes += 1
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		_add_mesh((n as MeshInstance3D).mesh, r)
	elif n is MultiMeshInstance3D and (n as MultiMeshInstance3D).multimesh != null:
		var mm: MultiMesh = (n as MultiMeshInstance3D).multimesh
		var floats := 12 if mm.transform_format == MultiMesh.TRANSFORM_3D else 8
		if mm.use_colors:
			floats += 4
		if mm.use_custom_data:
			floats += 4
		r.mm_inst += mm.instance_count
		r.mm_b += mm.instance_count * floats * 4
		if mm.mesh != null:
			_add_mesh(mm.mesh, r)
	for p in ["_data", "overlay", "buffer"]:
		if p in n:
			r.cpu_b += _bytes(n.get(p))
	if "_body" in n:
		var b = n.get("_body")
		if b is RID and (b as RID).is_valid():
			r.shapes += PhysicsServer3D.body_get_shape_count(b)
	for c in n.get_children():
		_walk(c, r)


func _add_mesh(mesh: Mesh, r: Dictionary) -> void:
	var rid := mesh.get_rid()
	if _seen_meshes.has(rid):
		return
	_seen_meshes[rid] = true
	r.meshes += 1
	for i in mesh.get_surface_count():
		var s: Dictionary = RenderingServer.mesh_get_surface(rid, i)
		for k in ["vertex_data", "attribute_data", "skin_data", "index_data"]:
			if s.has(k):
				r.mesh_b += (s[k] as PackedByteArray).size()


func _bytes(v) -> int:
	if v is Dictionary:
		var n := 0
		for k in v:
			n += _bytes(v[k])
		return n
	if v is Array:
		var n := 0
		for e in v:
			n += _bytes(e)
		return n
	if v is PackedByteArray:
		return v.size()
	if v is PackedInt32Array or v is PackedFloat32Array:
		return v.size() * 4
	if v is PackedInt64Array or v is PackedFloat64Array or v is PackedVector2Array:
		return v.size() * 8
	if v is PackedVector3Array:
		return v.size() * 12
	if v is PackedColorArray or v is PackedVector4Array:
		return v.size() * 16
	return 0


## Stage A's store, estimated from the real cells: every resident tile and
## drawn deep section sampled as a bake samples it, its columns' material
## runs counted. Kept as (top plate u16, material u8) per run, twice (now and
## as generated), plus a u16 run count a column.
func _runs_report() -> void:
	var s = _world._streamer
	var tiles: Array = s.tiles_at()
	var tot := {"ms": 0.0, "bytes": 0, "runs": 0, "columns": 0, "solid": 0, "plates": 0, "n": 0}
	for c in tiles:
		var r: Dictionary = BrickTerrain.sample_stats(c.x, c.y)
		_sum(tot, r)
	_print_runs("surface band", tot)
	var sec := {"ms": 0.0, "bytes": 0, "runs": 0, "columns": 0, "solid": 0, "plates": 0, "n": 0}
	for k in _world._deep._secs.keys():
		var r: Dictionary = BrickTerrain.section_sample_stats(k.x, k.y, k.z)
		if not r.is_empty():
			_sum(sec, r)
	_print_runs("deep sections", sec)


func _sum(tot: Dictionary, r: Dictionary) -> void:
	tot.ms += r.ms
	tot.bytes += r.bytes
	tot.runs += r.runs
	tot.columns += r.columns
	tot.solid += r.solid_cells
	tot.plates += r.plates
	tot.n += 1


func _print_runs(what: String, t: Dictionary) -> void:
	if t.n == 0:
		print("[mem] runs %s: none" % what)
		return
	var store: int = t.runs * 3 * 2 + t.columns * 2
	print("[mem] runs %s: %d sampled, %.1f plates tall, %.2f ms each; a sample %.0f KB (transient); %.1f runs a column -> store %.1f KB each, %.2f MB for all %d; solid %.0f %%" % [
			what, t.n, float(t.plates) / t.n, t.ms / t.n, t.bytes / 1024.0 / t.n, float(t.runs) / t.columns,
			store / 1024.0 / t.n, store / 1e6, t.n, 100.0 * t.solid / maxf(1.0, float(t.columns) * t.plates / t.n)])


## THE RENDERER'S OWN VIDEO MEMORY (Docs/TerrainRegions.md 2.1): what is
## left of the textures once the asset textures are counted, taken apart by
## changing one thing at a time and reading the total (each change put back).
func _renderer_own(world: Node3D) -> void:
	var vp := world.get_viewport()
	var tex_mb := func() -> float:
		return Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1e6
	var base: float = tex_mb.call()
	print("[mem] renderer: textures %.1f MB before the steps" % base)
	var rig = world.get("_rig")
	var env: Environment = rig.env if rig != null else null
	var steps := []
	steps.append(["directional shadow atlas 2048 -> 512", func(): RenderingServer.directional_shadow_atlas_set_size(512, false),
			func(): RenderingServer.directional_shadow_atlas_set_size(2048, false)])
	steps.append(["positional shadow atlas %d -> 0" % vp.positional_shadow_atlas_size,
			func(): vp.set_meta(&"pos", vp.positional_shadow_atlas_size); vp.positional_shadow_atlas_size = 0,
			func(): vp.positional_shadow_atlas_size = int(vp.get_meta(&"pos"))])
	if env != null:
		steps.append(["glow off", func(): vp.set_meta(&"glow", env.glow_enabled); env.glow_enabled = false,
				func(): env.glow_enabled = bool(vp.get_meta(&"glow"))])
		steps.append(["SSAO/SSIL/SSR/SDFGI/fog off", func():
				vp.set_meta(&"fx", [env.ssao_enabled, env.ssil_enabled, env.ssr_enabled, env.sdfgi_enabled, env.volumetric_fog_enabled])
				env.ssao_enabled = false; env.ssil_enabled = false; env.ssr_enabled = false
				env.sdfgi_enabled = false; env.volumetric_fog_enabled = false,
				func():
				var f: Array = vp.get_meta(&"fx")
				env.ssao_enabled = f[0]; env.ssil_enabled = f[1]; env.ssr_enabled = f[2]
				env.sdfgi_enabled = f[3]; env.volumetric_fog_enabled = f[4]])
		if env.sky != null:
			steps.append(["sky radiance %d -> 32" % env.sky.radiance_size, func():
					vp.set_meta(&"rad", env.sky.radiance_size); env.sky.radiance_size = Sky.RADIANCE_SIZE_32,
					func(): env.sky.radiance_size = int(vp.get_meta(&"rad"))])
	steps.append(["render scale %.2f -> 0.25" % vp.scaling_3d_scale, func():
			vp.set_meta(&"scale", vp.scaling_3d_scale); vp.scaling_3d_scale = 0.25,
			func(): vp.scaling_3d_scale = float(vp.get_meta(&"scale"))])
	steps.append(["msaa %d, screen AA %d, TAA %s -> off" % [vp.msaa_3d, vp.screen_space_aa, vp.use_taa], func():
			vp.set_meta(&"aa", [vp.msaa_3d, vp.screen_space_aa, vp.use_taa])
			vp.msaa_3d = Viewport.MSAA_DISABLED; vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED; vp.use_taa = false,
			func():
			var a: Array = vp.get_meta(&"aa")
			vp.msaa_3d = a[0]; vp.screen_space_aa = a[1]; vp.use_taa = a[2]])
	for st: Array in steps:
		var before: float = tex_mb.call()
		(st[1] as Callable).call()
		for i in 10:
			await world.get_tree().process_frame
		var after: float = tex_mb.call()
		(st[2] as Callable).call()
		for i in 10:
			await world.get_tree().process_frame
		print("[mem]   %-44s %+8.1f MB" % [st[0], after - before])
	print("[mem] renderer: textures back to %.1f MB" % tex_mb.call())
	# Every SubViewport alive (each holds render buffers of its own while it
	# is in the tree): icons, impostor bakers, previews.
	var vps := world.get_tree().root.find_children("*", "SubViewport", true, false)
	var px := 0
	for v in vps:
		var sv := v as SubViewport
		px += sv.size.x * sv.size.y
	print("[mem] renderer: %d SubViewports alive, %.1f Mpx in all" % [vps.size(), px / 1e6])
	var shown := 0
	for v in vps:
		var sv := v as SubViewport
		if shown < 12:
			print("[mem]   %s %dx%d update %d 3d %s own_world %s" % [sv.get_path(), sv.size.x, sv.size.y,
					sv.render_target_update_mode, not sv.disable_3d, sv.own_world_3d])
			shown += 1
