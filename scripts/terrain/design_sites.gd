extends RefCounted

## TEMPLES AND DUNGEONS in the world designer (Docs/WorldDesigner.md 15): where
## the generator puts them and where the design does, what of them will be laid
## over the ground as designed, and what a built one leaves behind when it goes.
## Preloaded by path.

const KINDS := ["temples", "dungeons"]
const NAMES := {"temples": "Temple", "dungeons": "Dungeon"}
const COLOURS := {"temples": Color(1.0, 0.78, 0.25), "dungeons": Color(0.9, 0.35, 0.95)}


## Both kinds' spots near stud `at`, `rings` towns' regions round, of world `s`
## (the menu's settings) under design `d`: PuzzleTemple.spots_near's entries with
## their "kind".
static func near(s: Dictionary, d: Dictionary, at: Vector2i, studs: int) -> Array:
	var out: Array = []
	for kind: String in KINDS:
		if not bool(s.get(kind, false)):
			continue
		var g: Dictionary = d[kind]
		var some: Array = PuzzleTemple.spots_near(int(s.seed), at, ceili(studs / float(PuzzleTemple.REGION)) + 1, g.off, g.extra) if kind == "temples" \
				else DungeonWorld.spots_near(int(s.seed), at, ceili(studs / float(DungeonWorld.REGION)) + 1, g.off, g.extra, d.towns)
		for t: Dictionary in some:
			t["kind"] = kind
			out.append(t)
	return out


static func _flat(boxes: Array) -> Array:
	var out: Array = []
	for b: Array in boxes:
		out.append(Rect2i(b[0].x, b[0].z, b[1].x - b[0].x + 1, b[1].z - b[0].z + 1))
	return out


## A temple's boxes, plate cells: [the shrine, the stair, the halls].
static func temple_boxes(p: Dictionary) -> Array:
	var T := PuzzleTemple
	var top := T.DEPTH * T.COURSE
	var ks := -T.STAIR - 2 - T.SHRINE_D - T.WALL
	var out := [T.box(p, -4 - T.WALL, 5 + T.WALL, ks - 5, -T.STAIR - 3, -T.COURSE, top + T.SHRINE_TALL + T.COURSE),
			T.box(p, -4 - T.WALL, 5 + T.WALL, -T.STAIR - 2, -1, -T.COURSE, top + T.SHRINE_TALL + T.COURSE)]
	for j in (p.halls as Array).size():
		var c := T.hall_c(p.halls[j])
		var k := T.hall_k(p, j)
		out.append(T.box(p, c.x - T.WALL, c.y + T.WALL, k - T.WALL, k + T.hall_len(p.halls[j]) + 1, -T.COURSE, T.hall_tall(p.halls[j]) + T.COURSE))
	var k1 := T.hall_k(p, (p.halls as Array).size())
	out.append(T.box(p, -3 - T.WALL, 4 + T.WALL, k1 - T.WALL, k1 + T.CHAMBER + 1, -T.COURSE, T.TALL + T.COURSE))
	return out


## A dungeon's: [its mouth and stair, its rooms].
static func dungeon_boxes(sd: int, o: Vector3i, f: int, depth: int) -> Array:
	var D := DungeonWorld
	var r := {"origin": o, "facing": f}
	var k0 := -2 - 2 * depth - D.LANDING - D.WALL - 5
	var out := [WiringDungeon.box(r, -D.WALL, 5 + D.WALL, -D.COURSE, depth * D.COURSE + D.TALL + D.ROOF, k0, -2)]
	for pc: Array in D.pieces(sd, o, f):
		var up := int(WiringDungeon.RISE.get(str(pc[0]), 0))
		out.append(WiringDungeon.box({"origin": pc[1], "facing": f}, -4, WiringDungeon.wide_of(str(pc[0])) + 3, -D.COURSE,
				WiringDungeon.TALL + WiringDungeon.ROOF + up, -1, int(WiringDungeon.LONG[str(pc[0])])))
	return out


## Would the world lay site `t` over the ground `ground(x, z)` (a top plate), and
## where: {"ok", "why", "f", "rects" (across, the first the one at the surface),
## "deep" (metres up: the floor of what is under the ground), "boxes"}.
static func look(t: Dictionary, sea_plate: int, ground: Callable) -> Dictionary:
	var out := {"ok": true, "why": "", "f": int(t.f)}
	if t.kind == "temples":
		var g := PuzzleTemple.ground_of(int(t.x), int(t.z), int(t.f), ground)
		if g.x <= sea_plate + 2:
			out.merge({"ok": false, "why": "its shrine would stand in water"}, true)
		elif g.y - g.x > PuzzleTemple.SLOPE:
			out.merge({"ok": false, "why": "the ground under its shrine is too steep"}, true)
		out["boxes"] = temple_boxes(PuzzleTemple.plan(int(t.seed), int(t.x), int(t.z), PuzzleTemple.floor_top(g), int(t.f)))
		out["deep"] = (PuzzleTemple.floor_top(g) - PuzzleTemple.DEPTH * 3) * 0.14
	else:
		var p := DungeonWorld.place(t.merged({"slack": 0}, true), sea_plate, ground)
		if p.is_empty():
			out.merge({"ok": false, "why": "the land over it is too steep, too uneven or too near the sea"}, true)
			var y := int(ground.call(int(t.x), int(t.z))) - 60
			p = {"origin": [t.x, y, t.z], "f": t.f, "depth": 20}
		out["f"] = int(p.f)
		var o := DungeonWorld.origin_of(p)
		out["boxes"] = dungeon_boxes(int(t.seed), o, int(p.f), int(p.depth))
		out["deep"] = o.y * 0.14
	out["rects"] = _flat(out.boxes)
	return out


## The ground round a site made such that it can be laid: the design's features for
## it, a flat over all of it to the level most of it has, and, where a river cuts
## its valley through (it does through a flat too), no river.
static func flat_for(pv: WorldPreview, t: Dictionary, l: Dictionary) -> Array:
	var all: Rect2i = l.rects[0]
	if t.kind == "dungeons":
		for r: Rect2i in l.rects:
			all = all.merge(r)
	var c := all.get_center()
	var hs: Array = []
	for i in 25:
		@warning_ignore("integer_division")
		hs.append(float(pv.column(all.position.x + all.size.x * (i % 5) / 4, all.position.y + all.size.y * (i / 5) / 4).height_m))
	hs.sort()
	var r := Vector2(all.size).length() * 0.5 * 0.35 / 0.7 + 5.0
	var out: Array = [{"kind": "flatten", "x": c.x, "z": c.y, "r": r, "soft": 0.3, "amount": maxf(hs[12], 4.0), "rough": 0.0}]
	# (A valley's sides reach some 25 m from its water.)
	var far := ceili((r + 25.0) / 0.35)
	for i in 441:
		@warning_ignore("integer_division")
		var q := c + Vector2i(i % 21 - 10, i / 21 - 10) * far / 10
		if bool(pv.column(q.x, q.y).river):
			out.append({"kind": "no_river", "x": c.x, "z": c.y, "r": r + 40.0, "soft": 0.5, "amount": 0.0, "rough": 0.0})
			break
	return out


## THE BUILT ONES a design took away (`now`: the new settings), of the world as it
## is: [{"kind", "key", "id", "boxes": PackedInt32Array (6 a box)}]. `w`: its
## wiring, `sd` its seed.
static func built(w, sd: int, now: Dictionary, sea_plate: int) -> Array:
	var out: Array = []
	for kind: String in KINDS:
		var C = PuzzleTemple if kind == "temples" else DungeonWorld
		var want: Dictionary = now.get(kind, {"off": {}, "extra": []})
		var kept := {}
		for e: Dictionary in want.extra:
			kept["x%s" % str(e.id)] = true
		for key: String in C.done:
			var t := {}
			if key.begins_with("x"):
				if not kept.has(key):
					for e: Dictionary in C.extra:
						if "x%s" % str(e.id) == key:
							t = {"x": int(e.x), "z": int(e.z), "f": int(e.f), "seed": int(e.seed), "id": int(e.id), "fixed": bool(e.get("fixed", false)), "slack": PuzzleTemple.SLACK}
			elif want.off.has(key) and not C.off.has(key):
				var p := key.split(",")
				t = C.site_at(sd, Vector2i(int(p[0]), int(p[1])))
				if not t.is_empty():
					t["id"] = int(t.seed)
			if t.is_empty():
				continue
			var boxes := _built_temple(t) if kind == "temples" else _built_dungeon(w, t, sea_plate)
			if not boxes.is_empty():
				out.append({"kind": kind, "key": key, "id": int(t.id), "boxes": boxes})
	return out


static func _grown(boxes: Array, up: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	for b: Array in boxes:
		out.append_array([b[0].x - 1, b[0].y - 1, b[0].z - 1, b[1].x + 1, b[1].y + up, b[1].z + 1])
	return out


static func _built_temple(t: Dictionary) -> PackedInt32Array:
	if not PuzzleTemple.records.has(int(t.id)):
		return PackedInt32Array()   # its spot was looked at and nothing laid
	# Its stone says how high it stands: the ground may have been another then.
	var p := PuzzleTemple.plan(int(t.seed), int(t.x), int(t.z), 0, int(t.f))
	var rects := _flat(temple_boxes(p))
	var low := 1 << 30
	for b: Array in PuzzleTemple.stone:
		for r: Rect2i in rects:
			if r.has_point(Vector2i(b[0].x, b[0].z)) and r.has_point(Vector2i(b[1].x, b[1].z)):
				low = mini(low, b[0].y)
	if low == 1 << 30:
		return PackedInt32Array()
	p.at[1] = low + PuzzleTemple.COURSE + PuzzleTemple.DEPTH * PuzzleTemple.COURSE
	return _grown(temple_boxes(p), 2)


static func _built_dungeon(w, t: Dictionary, sea_plate: int) -> PackedInt32Array:
	if w == null:
		return PackedInt32Array()
	for id in w.dungeons:
		var g: Dictionary = w.dungeons[id]
		if int(g.seed) != int(t.seed) or (g.pieces as Array).is_empty():
			continue
		var o: Vector3i = g.pieces[0][1]
		if o.x != int(t.x) or o.z != int(t.z):
			continue
		var depth := int(g.get("depth", 0))
		if depth == 0:
			var p := DungeonWorld.place(t, sea_plate, BrickTerrain.generated_plate)
			depth = int(p.depth) if not p.is_empty() and DungeonWorld.origin_of(p) == o else DungeonWorld.MAX_DEPTH
		# (Nine plates up: a room may have its works, and ground put back, over its roof.)
		var out := _grown(dungeon_boxes(int(g.seed), o, int(g.facing), depth), 9)
		# And what its rooms laid outside their shells: cables in the ground over
		# a roof, and the bricks they lie in.
		for rid in g.rooms:
			var r: Dictionary = w.rooms.get(rid, {})
			for b: Array in r.get("relay", []):
				out.append_array(_grown([[b[0], b[1]]], 1))
			for c: Vector3i in r.get("cables", []):
				out.append_array(_grown([[c, c]], 2))
		return out
	return PackedInt32Array()
