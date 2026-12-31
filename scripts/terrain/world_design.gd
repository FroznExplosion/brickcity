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
##     springs   [{x, z, y}]   boats [{x, z, yaw}]
##               (things put down together share a `g`)
##     reroute   the rivers' courses follow the designed ground
##     towns     {off {region key: true}, extra [{id, mid, n, seed, floors}]}
##     tiles     {Vector2i: PackedByteArray}              the brushes'
##
## THREE LAYERS: generator -> design -> the player's edits. A chunk only the
## design changed is made fresh each visit; only the design is saved, beside the
## world's edits (`<world>.world`), and the edits as they always were.
##
## Preloaded by path, not named (as worldgen_presets.gd).

const LISTS := ["features", "rivers", "trails", "tunnels", "spans", "springs", "boats"]


static func blank() -> Dictionary:
	return {"features": [], "rivers": [], "trails": [], "tunnels": [], "spans": [], "springs": [], "boats": [], "reroute": false,
			"towns": {"off": {}, "extra": []}, "tiles": {}}


## `d` with every key there, its own copy.
static func complete(d) -> Dictionary:
	var out := blank()
	if d is Dictionary:
		for k in d:
			out[k] = d[k].duplicate(true) if (d[k] is Dictionary or d[k] is Array) else d[k]
	if not (out.towns is Dictionary):
		out.towns = {}
	if not out.towns.has("off"):
		out.towns["off"] = {}
	if not out.towns.has("extra"):
		out.towns["extra"] = []
	return out


static func is_blank(d) -> bool:
	if not (d is Dictionary):
		return true
	for k in LISTS:
		if not (d.get(k, []) as Array).is_empty():
			return false
	var t: Dictionary = d.get("towns", {})
	return (d.get("tiles", {}) as Dictionary).is_empty() and (t.get("off", {}) as Dictionary).is_empty() \
			and (t.get("extra", []) as Array).is_empty() and not bool(d.get("reroute", false))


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
static func clear_saved(stem: String, rects: Array) -> int:
	var n := 0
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
			if not rects.any(func(r: Rect2i) -> bool: return r.intersects(box)):
				continue
			n += _clear_region(rdir.path_join(file), rects)
	_clear_placed(stem + ".placed", rects)
	_clear_things(stem + ".inv", rects)
	return n


static func _clear_region(path: String, rects: Array) -> int:
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return 0
	var head := f.get_buffer(20)   # magic, format, field, rx, rz
	var count := f.get_32()
	var rec := f.get_buffer(count * 13)
	f.close()
	var kept: PackedByteArray = WorldPreview.drop_columns(rec, 13, rects)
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


static func _clear_placed(path: String, rects: Array) -> void:
	if not FileAccess.file_exists(path):
		return
	var f := FileAccess.open_compressed(path, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return
	var head := f.get_buffer(8)
	var rec := f.get_buffer(f.get_32())
	f.close()
	var kept: PackedByteArray = WorldPreview.drop_columns(rec, 16, rects)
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
