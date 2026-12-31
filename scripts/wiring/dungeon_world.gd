class_name DungeonWorld
extends RefCounted
## DUNGEONS IN THE WORLD (Docs/MineWiring.md 46.10, step D8). Where: decided
## 2026-12-21 from what the world already has (towns on the surface, puzzle
## temples a shrine over halls) and what other games do (Minecraft's trap
## temples and trial chambers are entered and explored, not seen from afar;
## its dungeons are found where a cave runs into them):
##
##   underground  the chain (WiringDungeon.make_dungeon: an entry, 2-5 trap
##                rooms, the vault) runs level through the rock, deep enough
##                that every room keeps COVER plates of ground over its roof
##                (the lowest ground over the whole chain). A cave that
##                crosses a room is a way in of its own, as in Minecraft.
##   the mouth    all that shows on the surface: a squat hut of the dungeons'
##                dark stone, a doorway in its back, and from it a STAIR down
##                (a course every 2 studs) to the entry's door. The stair is
##                cut out of a solid sloped block (the temple's lesson: thin
##                walls over the ground's dips are taken by the terrain's
##                collapse), so where the ground falls away it shows as a
##                ramp of stone.
##   facing       of the four, the one whose chain needs the shallowest stair
##                (a chain under a valley sinks deep); none at most MAX_DEPTH
##                courses down, or the chain or the mouth over the sea, or the
##                mouth's ground too steep: no dungeon in that region.
##   regions      at most one in a REGION, CHANCE of them, near the middle;
##                none within KEEP of a temple's or a town's spot (either may
##                be on). Laid when the player comes within NEAR (as towns and
##                temples are): the mouth in one call, the chain a piece a
##                wiring tick (WiringDungeon._tend_dungeons).
##   the world    a world setting, "dungeons" (off for a world from before, as
##                towns and temples). The regions done and the queue are saved
##                with the world; the dungeons themselves with the wiring.
##
## Coordinates: the entry room's (i, y, k) (WiringDungeon.at): i studs to the
## right, k along the facing from the entry's inside near edge, y plates over
## its floor top. The stair climbs back from the entry's door (k -1) along -k.

const COURSE := 3
const REGION := 1024
const CHANCE := 0.3
const NEAR := 240
## Studs kept from a temple's spot or a town's middle.
const KEEP := 300
## Plates of ground kept over every room's roof.
const COVER := 6
## Deepest stair (courses); a chain needing more is not laid there. A probe
## may lower `depth_cap`.
const MAX_DEPTH := 32
static var depth_cap := MAX_DEPTH
## Shallowest: the mouth's floor over the entry's roof and its cover (a mouth
## down in a valley behind the chain would stand under the entry).
@warning_ignore("integer_division")
const MIN_DEPTH := (WiringDungeon.TALL + COVER) / COURSE
## The mouth: its inside 6 studs across (i 0..5) and LANDING long, its air
## TALL plates; walls WALL studs; the stair's columns are the entry door's.
const LANDING := 6
const TALL := 15
const WALL := 2
const STAIR_I := Vector2i(1, 4)
## The roofs' and treads' thickness (plates): two courses. One course alone
## joins nothing (TerrainCollapse.md 8: a one-brick bridge with nothing over
## it falls), and where the stair comes out of the ground nothing is over it:
## the gate's real ground took a one-course roof off 7 of 18 steps (2026-12-21).
const ROOF := 2 * COURSE
## Most the mouth's ground may climb (plates).
const SLOPE := 15

## Regions done ("x,z" -> true: laid, queued, or found to have none).
static var done := {}
## Dungeons placed but not yet begun: their placements (`place`).
static var queue: Array = []
## Dungeons begun from the world.
static var laid := 0
## The ground's top plate at stud (x, z): BrickTerrain's ground under any
## floating island, unless a probe gives its own.
static var ground_fn := Callable()


static func _ground(x: int, z: int, ground := Callable()) -> int:
	if ground.is_valid():
		return int(ground.call(x, z))
	if ground_fn.is_valid():
		return int(ground_fn.call(x, z))
	return BrickTerrain.ground_surface_plate(x, z)


# --- the plan -------------------------------------------------------------------

## The dungeon of region `r` from the world's seed, or {}: {x, z, seed, f}
## (the entry's origin stud, the facing tried first).
## `t_off`, `t_extra`: the towns of a design (MineBuildings.towns_near).
static func site_at(sd: int, r: Vector2i, t_off: Dictionary = MineBuildings.town_off, t_extra: Array = MineBuildings.town_extra) -> Dictionary:
	var s := sd & 0x3FFFFFFF
	if BrickTerrain.hashf(r.x, r.y, s ^ 0xD6E1) >= CHANCE:
		return {}
	var half := REGION >> 1
	var x := r.x * REGION + half + int((BrickTerrain.hashf(r.x, r.y, s ^ 0xD6E2) - 0.5) * half)
	var z := r.y * REGION + half + int((BrickTerrain.hashf(r.x, r.y, s ^ 0xD6E3) - 0.5) * half)
	var spot := Vector2i(x, z)
	if near_other(sd, spot, t_off, t_extra):
		return {}
	return {"x": x, "z": z, "f": int(BrickTerrain.hashf(r.x, r.y, s ^ 0xD6E4) * 4.0) % 4,
			"seed": int(BrickTerrain.hashf(r.x, r.y, s ^ 0xD6E5) * 100000.0)}


## Is stud `spot` within KEEP of a temple's spot or a town's middle?
static func near_other(sd: int, spot: Vector2i, t_off: Dictionary = MineBuildings.town_off, t_extra: Array = MineBuildings.town_extra) -> bool:
	var rt := Vector2i(floori(float(spot.x) / PuzzleTemple.REGION), floori(float(spot.y) / PuzzleTemple.REGION))
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var t := PuzzleTemple.site_at(sd, rt + Vector2i(dx, dz))
			if not t.is_empty() and Vector2(int(t.x), int(t.z)).distance_to(Vector2(spot)) < KEEP:
				return true
	for t: Dictionary in MineBuildings.towns_near(sd, spot, 1, t_off, t_extra):
		if Vector2(t.mid).distance_to(Vector2(spot)) < KEEP:
			return true
	return false


## The chain's pieces from `sd` with its entry at `o` facing `f`: [[kind,
## origin], ...] (WiringDungeon.make_dungeon's own).
static func pieces(sd: int, o: Vector3i, f: int) -> Array:
	var kinds: Array = WiringDungeon.plan(sd).kinds
	var out := []
	var at := o
	for j in kinds.size():
		if j > 0:
			at = WiringDungeon.next_origin(at, f, str(kinds[j - 1]), str(kinds[j]))
		out.append([str(kinds[j]), at])
	return out


## The lowest ground over the chain (every room's shell, sampled every 3
## studs and at its edges), and its highest roof plate over the entry's floor.
static func chain_ground(sd: int, x: int, z: int, f: int, ground := Callable()) -> Vector2i:
	var low := 1 << 30
	var roof := -(1 << 30)
	for pc: Array in pieces(sd, Vector3i(x, 0, z), f):
		var kind := str(pc[0])
		var r := {"origin": pc[1], "facing": f}
		var wd := WiringDungeon.wide_of(kind)
		var lng := int(WiringDungeon.LONG[kind])
		roof = maxi(roof, (pc[1] as Vector3i).y + WiringDungeon.TALL + COURSE - 1 + int(WiringDungeon.RISE.get(kind, 0)))
		for i in _steps(-4, wd + 3):
			for k in _steps(-1, lng):
				var c := WiringDungeon.at(r, i, 0, k)
				low = mini(low, _ground(c.x, c.z, ground))
	return Vector2i(low, roof)


static func _steps(a: int, b: int) -> Array:
	var out := []
	var v := a
	while v < b:
		out.append(v)
		v += 3
	out.append(b)
	return out


## The lowest and highest ground under the mouth of a dungeon at `o` facing
## `f` whose stair is `depth` courses: Vector2i(low, high).
static func mouth_ground(o: Vector3i, f: int, depth: int, ground := Callable()) -> Vector2i:
	var r := {"origin": o, "facing": f}
	var k1 := -2 - 2 * depth
	var lo := 1 << 30
	var hi := -(1 << 30)
	for i in _steps(-WALL, 5 + WALL):
		for k in _steps(k1 - LANDING - WALL - 5, k1):
			var c := WiringDungeon.at(r, i, 0, k)
			var g := _ground(c.x, c.z, ground)
			lo = mini(lo, g)
			hi = maxi(hi, g)
	return Vector2i(lo, hi)


## Where the dungeon of site `t` goes, or {} if nowhere: {seed, origin (the
## entry's: its floor top's plate), f, depth (the stair's courses), top (the
## mouth's floor top plate)}. Of the four facings the one with the
## shallowest stair (a site `fixed`: its own facing
## where that can be, as the designer drew it). `ground`: a top
## plate at (x, z), the live world's without one.
static func place(t: Dictionary, sea_plate: int, ground := Callable()) -> Dictionary:
	var best := {}
	for n in 4:
		if n > 0 and bool(t.get("fixed", false)) and not best.is_empty():
			break
		var f := (int(t.get("f", 0)) + n) % 4
		var cg := chain_ground(int(t.seed), int(t.x), int(t.z), f, ground)
		if cg.x <= sea_plate + 2:
			continue
		# The entry's floor top on a course line, the highest roof COVER
		# plates under the lowest ground.
		var y0 := floori(float(cg.x - COVER - 1 - cg.y) / COURSE) * COURSE
		var o := Vector3i(int(t.x), y0, int(t.z))
		# The mouth's floor a course over its highest ground; the stair as
		# long as that is deep; the mouth's ground again where that puts it.
		var depth := 1
		var mg := Vector2i.ZERO
		var top := 0
		for it in 4:
			mg = mouth_ground(o, f, depth, ground)
			top = (floori(float(mg.y) / COURSE) + 1) * COURSE + COURSE
			@warning_ignore("integer_division")
			var d2 := (top - y0) / COURSE
			if d2 == depth:
				break
			depth = d2
		mg = mouth_ground(o, f, depth, ground)
		@warning_ignore("integer_division")
		if depth > depth_cap + int(t.get("slack", 0)) / COURSE or depth < MIN_DEPTH or mg.y - mg.x > SLOPE + int(t.get("slack", 0)) or mg.x <= sea_plate + 2 or top - y0 != depth * COURSE:
			continue
		if best.is_empty() or depth < int(best.depth):
			best = {"seed": int(t.seed), "origin": [o.x, o.y, o.z], "f": f, "depth": depth, "top": top}
	return best


static func origin_of(p: Dictionary) -> Vector3i:
	return Vector3i(int(p.origin[0]), int(p.origin[1]), int(p.origin[2]))


## What the world's design (Docs/WorldDesigner.md 15) says of the dungeons, as
## PuzzleTemple's: `off` by region key, `extra` [{id, x, z, f, seed, fixed}].
static var off := {}
static var extra: Array = []


static func set_design(e) -> void:
	off = (e.get("off", {}) as Dictionary).duplicate() if e is Dictionary else {}
	extra = (e.get("extra", []) as Array).duplicate(true) if e is Dictionary else []


## Every dungeon spot of the regions `rings` round stud `at`, the design's too:
## [{"key", "id", "x", "z", "f", "seed", "fixed"}]. `towns`: a design's, {off,
## extra}, the world's own without one.
static func spots_near(sd: int, at: Vector2i, rings: int, p_off: Dictionary = off, p_extra: Array = extra, towns := {}) -> Array:
	var out: Array = []
	var t_off: Dictionary = towns.get("off", MineBuildings.town_off)
	var t_extra: Array = towns.get("extra", MineBuildings.town_extra)
	var r0 := Vector2i(floori(float(at.x) / REGION), floori(float(at.y) / REGION))
	for dz in range(-rings, rings + 1):
		for dx in range(-rings, rings + 1):
			var r := r0 + Vector2i(dx, dz)
			var key := "%d,%d" % [r.x, r.y]
			if p_off.has(key):
				continue
			var t := site_at(sd, r, t_off, t_extra)
			if not t.is_empty():
				t["key"] = key
				t["id"] = int(t.seed)
				out.append(t)
	var box := Rect2i((r0 - Vector2i(rings, rings)) * REGION, Vector2i.ONE * (2 * rings + 1) * REGION)
	for e: Dictionary in p_extra:
		if box.has_point(Vector2i(int(e.x), int(e.z))):
			out.append({"key": "x%s" % str(e.id), "id": int(e.id), "x": int(e.x), "z": int(e.z), "f": int(e.f), "seed": int(e.seed),
					"fixed": bool(e.get("fixed", false)), "slack": PuzzleTemple.SLACK})
	return out


# --- laying -------------------------------------------------------------------------

## The world (MineWorld, every half second): the dungeons near stud `at` not
## placed yet are placed and queued; then the next one queued is begun (its
## mouth laid now, its chain a piece a wiring tick). True if one was begun.
static func tend_world(w, sd: int, at: Vector2i, sea_plate: int) -> bool:
	if queue.is_empty():
		for t: Dictionary in spots_near(sd, at, 1):
			if done.has(t.key) or Vector2(int(t.x), int(t.z)).distance_to(Vector2(at)) > NEAR:
				continue
			done[t.key] = true
			var p := place(t, sea_plate)
			if not p.is_empty():
				p["region"] = t.key
				queue.append(p)
	if queue.is_empty():
		return false
	begin(w, queue.pop_front())
	return true


## A placed dungeon begun: its mouth and stair laid, its chain planned (laid a
## piece a wiring tick). Returns the dungeon's id.
static func begin(w, p: Dictionary) -> int:
	lay_mouth(w, p)
	var id: int = WiringDungeon.make_dungeon(w, origin_of(p), int(p.f), int(p.seed))
	w.dungeons[id]["world"] = str(p.get("region", ""))
	w.dungeons[id]["depth"] = int(p.depth)   # how far its stair goes, for whoever takes it away
	laid += 1
	return id


## The mouth: the stair from the entry's door up to the hut, the hut, its
## doorway and the steps up to it.
static func lay_mouth(w, p: Dictionary) -> void:
	var r := {"origin": origin_of(p), "facing": int(p.f)}
	var mat := WiringDungeon.wall_material()
	var depth := int(p.depth)
	var top := depth * COURSE   # the mouth's floor top over the entry's
	var k1 := -2 - 2 * depth    # the landing's near end
	var k0 := k1 - LANDING + 1  # its far end
	# The hut and its foundation, solid down to the entry's level (where the
	# ground falls away under it a hut on nothing is a bridge).
	_fill(w, r, -WALL, 5 + WALL, k0 - WALL, k1, -COURSE, top + TALL + ROOF - 1, mat)
	# The stair: each step's slice of a solid sloped block (a tread and a roof
	# ROOF thick), then its air.
	for s in depth:
		var ka := -3 - 2 * s
		var fl := (s + 1) * COURSE
		_fill(w, r, -WALL, 5 + WALL, ka, ka + 1, fl - ROOF, fl + TALL + ROOF - 1, mat)
	for s in depth:
		var ka := -3 - 2 * s
		var fl := (s + 1) * COURSE
		_fill(w, r, STAIR_I.x, STAIR_I.y, ka, ka + 1, fl, fl + TALL - 1, 0)
		_dry(w, r, STAIR_I.x, STAIR_I.y, ka, ka + 1, fl, fl + TALL - 1)
	# Each step's ceiling one placed brick from wall to wall: in the ground's own
	# bond two bricks a stud wide may lie one on the other, held by nothing else.
	for s in depth:
		var ka := -3 - 2 * s
		var y0 := (s + 1) * COURSE + TALL
		var b := WiringDungeon.box(r, STAIR_I.x - 1, STAIR_I.y + 1, y0, y0 + COURSE - 1, ka, ka + 1)
		w.mark_fn.call(b[0], b[1], mat)
	# The hut's inside, the way down out of it, its doorway at the back.
	_fill(w, r, 0, 5, k0, k1, top, top + TALL - 1, 0)
	_dry(w, r, 0, 5, k0, k1, top, top + TALL - 1)
	_fill(w, r, STAIR_I.x, STAIR_I.y, k0 - WALL, k0 - 1, top, top + 11, 0)
	# Air in front of the doorway (a hill may stand there), and two steps
	# down from it to the ground.
	_fill(w, r, 0, 5, k0 - WALL - 5, k0 - WALL - 1, top - COURSE, top + 11, 0)
	_fill(w, r, 0, 5, k0 - WALL - 3, k0 - WALL - 1, -COURSE, top - 1, mat)
	_fill(w, r, 0, 5, k0 - WALL - 5, k0 - WALL - 4, -COURSE, top - COURSE - 1, mat)


static func _fill(w, r: Dictionary, i0: int, i1: int, k0: int, k1: int, y0: int, y1: int, mat: int) -> void:
	var b := WiringDungeon.box(r, i0, i1, y0, y1, k0, k1)
	if mat == 0:
		w._edited(w.clear_fn.call(b[0], b[1]))
	else:
		w._edited(w.lay_fn.call(b[0], b[1], mat))


## The water in a cleared box taken (a cave's, a spring's), as the temple does.
static func _dry(w, r: Dictionary, i0: int, i1: int, k0: int, k1: int, y0: int, y1: int) -> void:
	if w.host == null:
		return
	var b := WiringDungeon.box(r, i0, i1, y0, y1, k0, k1)
	BrickFluid.drain_box(Vector3i(b[0].x, floori(b[0].y / 3.0), b[0].z), Vector3i(b[1].x, floori(b[1].y / 3.0), b[1].z))


# --- saving -------------------------------------------------------------------------

static func to_save() -> Dictionary:
	return {"done": done.keys(), "queue": queue.duplicate(true), "laid": laid}


static func from_save(data) -> void:
	done.clear()
	queue.clear()
	laid = 0
	if data is Dictionary:
		for k in data.get("done", []):
			done[str(k)] = true
		for q in data.get("queue", []):
			if q is Dictionary:
				queue.append(q)
		laid = int(data.get("laid", 0))
