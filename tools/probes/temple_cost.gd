extends SceneTree
## What a temple's pieces cost (Docs/FrameHunt.md 12), on the Default world's
## ground, no world node: ms a call of PuzzleTemple.tend, the worst of each kind of piece.
##   --headless --path . --script res://tools/probes/temple_cost.gd
## Also a fingerprint of every cell, device and site laid: the same before and
## after a change that should only be faster.

const Presets := preload("res://scripts/terrain/worldgen_presets.gd")


## The wiring, its parts timed: devices placed, cells written, the check after.
class W extends MineWiring:
	static var us := {}
	var deep := false
	func _t(what: String, t: int) -> void:
		us[what] = int(us.get(what, 0)) + Time.get_ticks_usec() - t
		us[what + " n"] = int(us.get(what + " n", 0)) + 1
	func place_device(c0: Vector3i, item: StringName, on := false, force := false, facing := 0, setting := -1) -> bool:
		var t := Time.get_ticks_usec()
		var r := super(c0, item, on, force, facing, setting)
		_t("place", t)
		return r
	func _device_node(c: Vector3i, item: StringName, facing := 0) -> Node3D:
		var t := Time.get_ticks_usec()
		var r := super(c, item, facing)
		_t("node", t)
		return r
	func _poke_cells(c: Vector3i) -> void:
		var t := Time.get_ticks_usec()
		super(c)
		_t("poke", t)
	func _show_device(c: Vector3i) -> void:
		var t := Time.get_ticks_usec()
		super(c)
		_t("show", t)
	func _edited(res: Dictionary) -> void:
		var t := Time.get_ticks_usec()
		super(res)
		_t("edited", t)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	ItemCatalog.load_all(true)
	var s: Dictionary = Presets.load_settings("res://content/base/worldgen/default.json")
	BrickTerrain.set_flat_mode(false)
	BrickTerrain.set_smooth_terrain(false)
	BrickTerrain.set_plate_steps(false)
	BrickTerrain.clear_terrain_edits()
	BrickTerrain.configure(int(s.seed))
	BrickTerrain.set_generator(1)
	BrickTerrain.set_deep_tier(true)
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_gen_params(s.gen)
	var sea := floori(float(s.gen.get("sea_m", 20.0)) / BrickWorld.get_plate_metres())
	var w := W.new()
	w.clear_fn = func(lo: Vector3i, hi: Vector3i) -> Dictionary:
		var t := Time.get_ticks_usec()
		var r := BrickTerrain.fill_box(lo, hi, BrickTerrain.MAT_AIR, false)
		w._t("write", t)
		return r
	w.lay_fn = func(lo: Vector3i, hi: Vector3i, mat: int) -> Dictionary:
		var t := Time.get_ticks_usec()
		var r := BrickTerrain.fill_box(lo, hi, mat, false)
		w._t("write", t)
		return r
	root.add_child(w)
	PuzzleTemple.prof_on = true
	var all: Array = PuzzleTemple.SMALL + PuzzleTemple.ROOMS
	var near: Array = []
	for r in 49:
		@warning_ignore("integer_division")
		var t := PuzzleTemple.site_at(int(s.seed), Vector2i(r % 7 - 3, r / 7 - 3))
		if t.is_empty():
			continue
		var g := PuzzleTemple.ground_of(int(t.x), int(t.z), int(t.f))
		if g.x > sea + 2 and g.y - g.x <= PuzzleTemple.SLOPE:
			near.append(t)
	var worst := {}
	var over := 0
	var slow: Array = []
	var waits := 0
	var calls := 0
	var k := 0
	for t: Dictionary in near.slice(0, 7):
		var g := PuzzleTemple.ground_of(int(t.x), int(t.z), int(t.f))
		var p := PuzzleTemple.plan(int(t.seed), int(t.x), int(t.z), PuzzleTemple.floor_top(g), int(t.f))
		for h: Dictionary in p.halls:
			h.kind = all[k % all.size()]
			k += 1
		PuzzleTemple.start(p)
		var n: int = (p.halls as Array).size()
		while not PuzzleTemple.queue.is_empty():
			var i := int(PuzzleTemple.queue[0].piece)
			var what := "shrine" if i == 0 else ("stair" if i == 1 else ("chamber shell" if i == 2 + 2 * n else ("chamber" if i == 3 + 2 * n else "fit out")))
			if i >= 2 and i < 2 + 2 * n:
				what = "hall shell" if i % 2 == 0 else "hall " + str(p.halls[(i - 2) >> 1].kind)
			while not PuzzleTemple._next_ready():
				waits += 1
				await process_frame
			PuzzleTemple.prof = {}
			W.us = {}
			BrickTerrain.gen_stalls()
			var t0 := Time.get_ticks_usec()
			PuzzleTemple.tend(w)
			var ms := (Time.get_ticks_usec() - t0) / 1000.0
			calls += 1
			over += int(ms > 4.0)
			if ms > 9.0:
				slow.append("%.0f %s %d.%d %s" % [ms, what, near.find(t), i, BrickTerrain.gen_stalls() if what.ends_with("shell") else ""])
			if ms > float(worst.get(what, [0.0])[0]):
				worst[what] = [ms, W.us.duplicate()]
			await process_frame
	for what: String in worst:
		var line := ""
		for part: String in worst[what][1]:
			if not part.ends_with(" n"):
				line += "%s %.1f (%d)  " % [part, int(worst[what][1][part]) / 1000.0, int(worst[what][1][part + " n"])]
		print("%-20s %6.1f ms  %s" % [what, worst[what][0], line])
	print("%d calls, %d over 4 ms; over 9: %s" % [calls, over, ", ".join(slow)])
	var sites: Array = []
	for id in w.sites:
		var parts: Array = w.sites[id].devs.duplicate()
		parts.sort()
		sites.append([id, w.sites[id].kind, w.sites[id].data, parts, w.sites[id].made])
	var devs: Array = []
	for c in w.devices:
		var d: Dictionary = w.devices[c]
		devs.append([c, d.item, d.facing, d.setting, str(d.get("text", "")), d.get("sym", -1)])
	devs.sort_custom(func(a, b): return a[0] < b[0])
	print("fingerprint: ground %s  devices %d %s  sites %d %s" % [_ground_hash(), devs.size(), str(devs).md5_text().left(8),
			sites.size(), str(sites).md5_text().left(8)])
	GenWarm.finish()
	quit()


## Every edited cell, whatever order they were written in.
func _ground_hash() -> String:
	var b: PackedByteArray = BrickTerrain.get_edits()
	var cells: PackedStringArray = []
	for i in range(0, b.size() - 12, 13):
		cells.append(b.slice(i, i + 13).hex_encode())
	cells.sort()
	return "%d %s" % [cells.size(), "".join(cells).md5_text().left(8)]
