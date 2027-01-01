extends RefCounted

## STAMPS (Docs/WorldDesigner.md 12): a round piece of a design -- its land, caves,
## bridges, rivers, towns, boats -- kept in the player's library under a name and
## put down again, in this world or another, turned and flipped.
##
## A file is one Dictionary (store_var): {name, r (m), sea, land (WorldPreview.grab),
## lists}. Its places are studs from its middle; its heights metres from the
## ground there, or, for a piece with a sea cave (`sea`), from the sea's line, so
## the cave still meets the sea. Preloaded by path.

const Shapes := preload("res://scripts/terrain/design_shapes.gd")
const DIR := UserPaths.LIBRARY + "stamps/"
const LISTS := ["tunnels", "spans", "springs", "boats", "rivers", "features", "trails"]


static func all() -> Array:
	var out: Array = []
	var d := DirAccess.open(DIR)
	if d != null:
		for f in d.get_files():
			if f.ends_with(".stamp"):
				out.append(f.get_basename())
	out.sort()
	return out


static func path(name: String) -> String:
	return DIR + name.validate_filename() + ".stamp"


static func keep(p: Dictionary) -> bool:
	DirAccess.make_dir_recursive_absolute(DIR)
	var f := FileAccess.open_compressed(path(p.name), FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return false
	f.store_var(p)
	f.close()
	return true


static func read(name: String) -> Dictionary:
	var f := FileAccess.open_compressed(path(name), FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return {}
	var v = f.get_var()
	return v if v is Dictionary and v.get("lists") is Dictionary and v.get("land") is Dictionary else {}


static func drop(name: String) -> void:
	DirAccess.remove_absolute(path(name))


## Where an entry of a list is: its points across, in studs.
static func points(kind: String, e: Dictionary) -> Array:
	var out: Array = []
	if e.has("pts"):
		var n := 3 if kind in ["tunnels", "spans"] else 2
		for i in range(0, e.pts.size() - n + 1, n):
			out.append(Vector2(e.pts[i], e.pts[i + 1]))
	else:
		out.append(Vector2(e.x, e.z))
	return out


## The piece round `at` (studs), `r` metres. `towns`: those near (towns_near's).
static func take(pv: WorldPreview, gen: Dictionary, d: Dictionary, at: Vector2i, r: float, towns: Array, name: String, sites := [], looks := {}) -> Dictionary:
	var land: Dictionary = pv.grab(at.x, at.y, r)
	var c := Vector2(int(land.x), int(land.z))
	var lists := {}
	var sea := false
	for kind: String in LISTS:
		lists[kind] = (d.get(kind, []) as Array).filter(func(e: Dictionary) -> bool:
			var pts := points(kind, e)
			var n := 0
			for p: Vector2 in pts:
				n += int(p.distance_to(c) * 0.35 <= r)
			return n * 2 > pts.size()).duplicate(true)
		for e: Dictionary in lists[kind]:
			sea = sea or bool(e.get("sea", false)) or (kind == "boats" and not e.has("y"))
	lists["towns"] = []
	for t: Dictionary in towns:
		if Vector2(t.mid).distance_to(c) * 0.35 <= r:
			var own := {}
			for e: Dictionary in d.towns.extra:
				if "x%s" % str(e.id) == str(t.key):
					own = e
			lists.towns.append({"mid": [int(t.mid.x), int(t.mid.y)], "n": int(t.n), "floors": int(own.get("floors", 0)),
					"seed": int(own.get("seed", absi(str(t.key).hash()) % 100000000))})
	lists["temples"] = []
	lists["dungeons"] = []
	for t: Dictionary in sites:
		if Vector2(t.x, t.z).distance_to(c) * 0.35 <= r:
			lists[t.kind].append({"x": int(t.x), "z": int(t.z), "seed": int(t.seed), "f": int(looks.get("%s|%s" % [t.kind, t.key], t).f)})
	for t: Dictionary in lists.trails:   # its ends are other towns' now
		t.erase("from")
		t.erase("to")
	var base := Shapes.sea_m(gen) if sea else float(land.y) + float(gen.get("sea_m", 20.0))
	Shapes.place(lists, c, Vector2.ZERO, 0, false, -base)
	return {"name": name, "r": r, "sea": sea, "land": land, "lists": lists}


## Its lists as they go into a design at `at` (studs), and how far its land goes
## up: {"lists", "dy"}. Nothing of the piece is changed.
static func put(pv: WorldPreview, gen: Dictionary, p: Dictionary, at: Vector2i, turns: int, flip: bool, land: bool) -> Dictionary:
	var lists: Dictionary = p.lists.duplicate(true)
	var c := Vector2(floori((at.x + 4) / 8.0) * 8, floori((at.y + 4) / 8.0) * 8)   # the brush's own grid (grab, stamp)
	var here := Shapes.ground(pv, gen, c.x, c.y)
	Shapes.place(lists, Vector2.ZERO, c, turns, flip, Shapes.sea_m(gen) if p.sea else here)
	if land:   # its hills are in its land
		lists.features = lists.features.filter(func(f: Dictionary) -> bool: return not str(f.kind) in ["raise", "flatten"])
	return {"lists": lists, "dy": 0.0 if p.sea else here - float(gen.get("sea_m", 20.0)) - float(p.land.y)}
