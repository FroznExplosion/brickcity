extends RefCounted

## A WORLD'S DESIGN as the game keeps it (Docs/WorldDesigner.md): one Dictionary
## in the world's settings ("design"), read by the generator
## (BrickTerrain.set_design, gdextension world_design.h) and by the towns
## (MineBuildings.set_design). What is in it:
##
##     features  [{kind, x, z (studs), r (m), soft, amount, rough, biome, salt}]
##     rivers    [{pts [x, z, ...], width (m)}]          source to mouth
##     trails    [{pts, h [absolute m], width, material, from, to}]
##     tunnels   [{op, pts [x, z, y (absolute m), ...], r (m)}], a "room" with
##               rs, hs (a point), rough, sea, floor (design_shapes.gd)
##     spans     [{kind, pts (two ends), width, rise, thick, gap}]   bridges
##     springs   [{x, z, y}]   boats [{x, z, yaw}] + model ("small"), y (the water's top, off the sea)
##               (things put down together share a `g`)
##     reroute   the rivers' courses follow the designed ground
##     towns     {off {region key: true}, extra [{id, mid, n, seed, floors}]}
##     temples, dungeons  {off {region key: true}, extra [{id, x, z (studs), f, seed}]}
##     tiles     {Vector2i: PackedByteArray}              the brushes'
##
## THREE LAYERS: generator -> design -> the player's edits. A chunk only the
## design changed is made fresh each visit; only the design is saved, beside the
## world's edits (`<world>.world`), and the edits as they always were.
##
## Preloaded by path, not named (as worldgen_presets.gd).

## Places the generator puts: each {off, extra}.
const PLACES := ["towns", "temples", "dungeons"]
const LISTS := ["features", "rivers", "trails", "tunnels", "spans", "springs", "boats"]


static func blank() -> Dictionary:
	return {"features": [], "rivers": [], "trails": [], "tunnels": [], "spans": [], "springs": [], "boats": [], "reroute": false,
			"towns": {"off": {}, "extra": []}, "temples": {"off": {}, "extra": []}, "dungeons": {"off": {}, "extra": []}, "tiles": {}}


## `d` with every key there, its own copy.
static func complete(d) -> Dictionary:
	var out := blank()
	if d is Dictionary:
		for k in d:
			out[k] = d[k].duplicate(true) if (d[k] is Dictionary or d[k] is Array) else d[k]
	for k: String in PLACES:
		if not (out[k] is Dictionary):
			out[k] = {}
		if not out[k].has("off"):
			out[k]["off"] = {}
		if not out[k].has("extra"):
			out[k]["extra"] = []
	return out


static func is_blank(d) -> bool:
	if not (d is Dictionary):
		return true
	for k in LISTS:
		if not (d.get(k, []) as Array).is_empty():
			return false
	for k: String in PLACES:
		var t: Dictionary = d.get(k, {})
		if not (t.get("off", {}) as Dictionary).is_empty() or not (t.get("extra", []) as Array).is_empty():
			return false
	return (d.get("tiles", {}) as Dictionary).is_empty() and not bool(d.get("reroute", false))


# ---------------------------------------------------------------------------
# A world's file: its settings and design, by its id (the stem of its saves).

const MAGIC := "BCWD"
const FORMAT := 1


static func save_world(path: String, settings: Dictionary) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open_compressed(path + ".tmp", FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return false
	f.store_buffer(MAGIC.to_ascii_buffer())
	f.store_32(FORMAT)
	f.store_var(settings)
	f.close()
	return DirAccess.rename_absolute(path + ".tmp", path) == OK


static func load_world(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null or f.get_buffer(4).get_string_from_ascii() != MAGIC or f.get_32() != FORMAT:
		push_warning("[design] %s is from another format; not loaded" % path)
		return {}
	var v = f.get_var()
	return v if v is Dictionary else {}


## The designed worlds in `dir`: [{"id", "name", "seed", "path"}], newest first.
static func worlds(dir: String) -> Array:
	var out: Array = []
	var d := DirAccess.open(dir)
	if d == null:
		return out
	for file in d.get_files():
		if file.ends_with(".world"):
			var s := load_world(dir + file)
			if not s.is_empty():
				out.append({"id": file.get_basename(), "name": str(s.get("name", "World")), "seed": int(s.get("seed", 0)),
						"path": dir + file, "time": FileAccess.get_modified_time(dir + file)})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.time) > int(b.time))
	return out


# ---------------------------------------------------------------------------
# Towns a design moved or took away, already built: their blocks taken back.

## Take the saved edits inside `rects` (studs, whole columns) out of the world
## saved at `stem` (its files' path without an ending), so the ground there is
## the generator's again. Its bricks, the buildings' records and the devices
## in it (doors, lamps, cables) go; chests stay, with what is in them. The
## world must not be loaded. Returns the cells taken out.
##
## `sites`: temples and dungeons that went (DesignSites.built): only their own
## boxes, with their puzzles, traps and locked chests.
static func clear_saved(stem: String, rects: Array, sites: Array = []) -> int:
	var n := 0
	var boxes := PackedInt32Array()
	for t: Dictionary in sites:
		boxes.append_array(t.boxes)
	var size := BrickTerrain.get_region_studs()
	var rdir := stem + ".regions"
	var dir := DirAccess.open(rdir)
	if dir != null:
		for file in dir.get_files():
			if not file.ends_with(".edits"):
				continue
			var parts := file.get_basename().split("_")
			if parts.size() != 3:
				continue
			var box := Rect2i(int(parts[1]) * size, int(parts[2]) * size, size, size)
			var near := rects.any(func(r: Rect2i) -> bool: return r.intersects(box))
			for i in range(0, boxes.size(), 6):
				near = near or box.intersects(Rect2i(boxes[i], boxes[i + 2], boxes[i + 3] - boxes[i] + 1, boxes[i + 5] - boxes[i + 2] + 1))
			if near:
				n += _clear_region(rdir.path_join(file), rects, boxes)
	_clear_placed(stem + ".placed", rects, boxes)
	_clear_things(stem + ".inv", rects)
	if not sites.is_empty():
		_clear_sites(stem + ".inv", sites, boxes)
	return n


static func _clear_region(path: String, rects: Array, boxes: PackedInt32Array) -> int:
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return 0
	var head := f.get_buffer(20)   # magic, format, field, rx, rz
	var count := f.get_32()
	var rec := f.get_buffer(count * 13)
	f.close()
	var kept: PackedByteArray = WorldPreview.drop_boxes(WorldPreview.drop_columns(rec, 13, rects), 13, boxes)
	if kept.size() == rec.size():
		return 0
	f = FileAccess.open_compressed(path + ".tmp", FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return 0
	f.store_buffer(head)
	@warning_ignore("integer_division")
	f.store_32(kept.size() / 13)
	f.store_buffer(kept)
	f.close()
	DirAccess.rename_absolute(path + ".tmp", path)
	@warning_ignore("integer_division")
	return (rec.size() - kept.size()) / 13


static func _clear_placed(path: String, rects: Array, boxes: PackedInt32Array) -> void:
	if not FileAccess.file_exists(path):
		return
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return
	var head := f.get_buffer(8)
	var rec := f.get_buffer(f.get_32())
	f.close()
	var kept: PackedByteArray = WorldPreview.drop_boxes(WorldPreview.drop_columns(rec, 16, rects), 16, boxes)
	f = FileAccess.open_compressed(path + ".tmp", FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return
	f.store_buffer(head)
	f.store_32(kept.size())
	f.store_buffer(kept)
	f.close()
	DirAccess.rename_absolute(path + ".tmp", path)


static func _in(rects: Array, x: int, z: int) -> bool:
	for r: Rect2i in rects:
		if r.has_point(Vector2i(x, z)):
			return true
	return false


static func _clear_things(path: String, rects: Array) -> void:
	if not FileAccess.file_exists(path):
		return
	var w = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (w is Dictionary):
		return
	var keep: Array = []
	for b in w.get("buildings", []):
		var lo: Array = b.get("lo", [0, 0, 0])
		var hi: Array = b.get("hi", [0, 0, 0])
		if not _in(rects, int((int(lo[0]) + int(hi[0])) / 2.0), int((int(lo[2]) + int(hi[2])) / 2.0)):
			keep.append(b)
	w["buildings"] = keep
	if w.get("wiring") is Dictionary:
		var wr: Dictionary = w.wiring
		for k in ["cables", "wires", "pipes", "pipe_bricks", "leaks"]:
			if wr.get(k) is Array:
				var flat: Array = []
				var a: Array = wr[k]
				for i in range(0, a.size() - 2, 3):
					if not _in(rects, int(a[i]), int(a[i + 2])):
						flat.append_array([a[i], a[i + 1], a[i + 2]])
				wr[k] = flat
		if wr.get("devices") is Dictionary:
			for key in (wr.devices as Dictionary).keys():
				var p := str(key).split(",")
				if p.size() == 3 and _in(rects, int(p[0]), int(p[2])):
					wr.devices.erase(key)
	var f := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(w, "\t"))
		f.close()
		DirAccess.rename_absolute(path + ".tmp", path)


## What a temple or a dungeon that went left in the world's file: its devices,
## cables, puzzles, trap rooms, stone and records, and its locked chest unless
## it was opened (what is in an opened one is the player's).
static func _clear_sites(path: String, sites: Array, boxes: PackedInt32Array) -> void:
	if not FileAccess.file_exists(path):
		return
	var w = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (w is Dictionary):
		return
	var inside := func(x: int, y: int, z: int) -> bool:
		for i in range(0, boxes.size(), 6):
			if x >= boxes[i] and y >= boxes[i + 1] and z >= boxes[i + 2] and x <= boxes[i + 3] and y <= boxes[i + 4] and z <= boxes[i + 5]:
				return true
		return false
	var keys := {"temples": {}, "dungeons": {}}
	var ids := {}
	for t: Dictionary in sites:
		keys[t.kind][str(t.key)] = true
		if t.kind == "temples":
			ids[int(t.id)] = true
	for e: Array in [["temples", "temples"], ["dungeon_world", "dungeons"]]:
		if w.get(e[0]) is Dictionary:
			var s: Dictionary = w[e[0]]
			s["done"] = (s.get("done", []) as Array).filter(func(k) -> bool: return not keys[e[1]].has(str(k)))
			s["queue"] = (s.get("queue", []) as Array).filter(func(q) -> bool:
				return not keys[e[1]].has(str(q.get("region", ""))) and not (q.get("plan") is Dictionary and ids.has(int(q.plan.get("id", -1)))))
	if w.get("temples") is Dictionary:
		for id in ids:
			(w.temples.get("records", {}) as Dictionary).erase(str(id))
		var stone: Array = []
		var was: Array = w.temples.get("stone", [])
		for i in range(0, was.size() - 5, 6):
			if not (inside.call(int(was[i]), int(was[i + 1]), int(was[i + 2])) and inside.call(int(was[i + 3]), int(was[i + 4]), int(was[i + 5]))):
				stone.append_array(was.slice(i, i + 6))
		w.temples["stone"] = stone
	if w.get("chests") is Dictionary:
		for key: String in (w.chests as Dictionary).keys():
			var p := key.split(",")
			var c = w.chests[key]
			if p.size() == 3 and c is Dictionary and str(c.get("item", "")) == "locked_chest" and not bool(c.get("unlocked", false)) \
					and inside.call(int(p[0]) * MineChests.STUDS, int(p[1]), int(p[2]) * MineChests.STUDS):
				w.chests.erase(key)
	if w.get("wiring") is Dictionary:
		var wr: Dictionary = w.wiring
		for k in ["cables", "wires", "pipes", "pipe_bricks", "leaks"]:
			if wr.get(k) is Array:
				var flat: Array = []
				var a: Array = wr[k]
				for i in range(0, a.size() - 2, 3):
					if not inside.call(int(a[i]), int(a[i + 1]), int(a[i + 2])):
						flat.append_array([a[i], a[i + 1], a[i + 2]])
				wr[k] = flat
		if wr.get("devices") is Dictionary:
			for key: String in (wr.devices as Dictionary).keys():
				var p := key.split(",")
				if p.size() == 3 and inside.call(int(p[0]), int(p[1]), int(p[2])):
					wr.devices.erase(key)
		if wr.get("puzzles") is Array:
			wr.puzzles = wr.puzzles.filter(func(s) -> bool:
				return not ids.has(int(s.get("temple", -1))) and not inside.call(int(s.solve[0]), int(s.solve[1]), int(s.solve[2])))
		if wr.get("rooms") is Array:
			wr.rooms = wr.rooms.filter(func(r) -> bool: return not inside.call(int(r.origin[0]), int(r.origin[1]), int(r.origin[2])))
		if wr.get("dungeons") is Array:
			wr.dungeons = wr.dungeons.filter(func(g) -> bool:
				return (g.pieces as Array).is_empty() or not inside.call(int(g.pieces[0][1]), int(g.pieces[0][2]), int(g.pieces[0][3])))
		if wr.get("carts") is Array:
			wr.carts = wr.carts.filter(func(c) -> bool: return not inside.call(int(c[0]), int(c[1]), int(c[2])))
	var f := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(w, "\t"))
		f.close()
		DirAccess.rename_absolute(path + ".tmp", path)


## The regions with saved edits of the world at `stem`: Array of Vector2i.
static func edited_regions(stem: String) -> Array:
	var out: Array = []
	var d := DirAccess.open(stem + ".regions")
	if d != null:
		for file in d.get_files():
			var p := file.get_basename().split("_")
			if file.ends_with(".edits") and p.size() == 3:
				out.append(Vector2i(int(p[1]), int(p[2])))
	return out
