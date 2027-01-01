extends RefCounted

## READY-MADE SHAPES for the world designer (Docs/WorldDesigner.md 9): big caves
## with an opening, sea caves a boat sails into, overhangs, arches, shafts,
## spirals, cave networks, bridges. Each returns plain entries for the design's
## lists -- {"tunnels": [...], "springs": [...], "spans": [...]} -- the same things
## the brushes make, so all of it is generated, never saved with the world.
##
## Places are Vector3(studs across, metres up, studs across). Preloaded by path.

const STUD := 0.35
const SAND := 3                  ## brick_terrain.h MAT_SAND
## A boat of the game's (BoatBuild), with room round it: metres across, over
## the water, under it.
const BOAT_WIDTH := 6.4
const BOAT_HIGH := 4.2
const BOAT_DEEP := 1.7
## ... and the small one's.
const SMALL_ROOM := [4.2, 3.2, 1.0]


## A facing (PuzzleTemple.SIDES: +x, -x, +z, -z) a quarter on, as `place` turns.
const QUARTER: Array[int] = [2, 3, 1, 0]


static func sea_m(gen: Dictionary) -> float:
	return roundf(float(gen.get("sea_m", 20.0)) / 0.42) * 0.42


static func ground(pv: WorldPreview, gen: Dictionary, x: float, z: float) -> float:
	return float(pv.column(floori(x), floori(z)).height_m) + float(gen.get("sea_m", 20.0))


## Where a boat of the design's, `b` {x, z, yaw, model}, lies as the world is now:
## {"berth": it has room, "ok": and a way to the open sea (on a lake or river: as
## berth), "sea", "y" (metres: the top of the water it is on), "yaw" (on a river:
## turned along it if it has no room as it was), "at", "text": what is wrong}.
static func boat_at(pv: WorldPreview, gen: Dictionary, b: Dictionary) -> Dictionary:
	var small: bool = str(b.get("model", "")) == "small"
	var out := _inland(pv, gen, b)
	if out.is_empty():
		var w := pv.boat_way(int(b.x), int(b.z), SMALL_ROOM[0], SMALL_ROOM[1], SMALL_ROOM[2]) if small \
				else pv.boat_way(int(b.x), int(b.z), BOAT_WIDTH, BOAT_HIGH, BOAT_DEEP)
		out = {"berth": bool(w.berth), "ok": bool(w.ok), "sea": true, "y": sea_m(gen), "yaw": float(b.yaw), "at": w.at, "text": ""}
		if not out.berth:
			out.text = "A small boat has no room where it lies: it needs water 1 m deep, 4 m wide and 3 m of air." if small \
					else "A boat has no room where it lies: it needs water 2 m deep, 7 m wide and 4 m of air."
		elif not out.ok:
			out.text = "A boat cannot get out to the open sea."
	elif not out.berth:
		out.text = "A small boat has no room here: it needs 7 m of water to lie along." if small \
				else "The big boat has no room here: it needs 15 m of water to lie along. The small one may fit."
	return out


## ... on a lake or river over the sea; {} if (x, z) is not in one.
static func _inland(pv: WorldPreview, gen: Dictionary, b: Dictionary) -> Dictionary:
	const WATER := 4   # terrain_biomes.h PV_WATER; 0 sky, 16 on cave air
	const NY := 54
	var x := int(b.x)
	var z := int(b.z)
	var top := int(pv.column(x, z).top_b) + 36
	var mid := pv.block(x, z, 1, 1, top, 1, NY, 0, 1)
	var k0 := -1
	for k in range(1, NY):
		var over: int = mid[k * 4 - 1]
		if mid[k * 4 + 3] == WATER and (over == 0 or over >= 16):
			k0 = k
			break
	var level := top - k0   # its top course
	if k0 < 0 or level < roundi(sea_m(gen) / 0.42):
		return {}
	var size := BoatBuild.size_of(str(b.get("model", "")))
	var up := ceili((3.2 if size.x < 10.0 else BOAT_HIGH) / 0.42)
	# Every second column round it, from the air it needs down to its water.
	var half := ceili((size.length() * 0.5 + 0.3) / STUD / 2.0)
	var n := half * 2 + 1
	var cells := pv.block(x - half * 2, z - half * 2, 2, n, level + up, 1, up + 1, 0, n)
	var free := PackedByteArray()
	for j in n:
		for i in n:
			var good := cells[((j * (up + 1) + up) * n + i) * 4 + 3] == WATER
			for k in up:
				var c := cells[((j * (up + 1) + k) * n + i) * 4 + 3]
				good = good and (c == 0 or c >= 16)
			free.append(int(good))
	var share := func(turn: float) -> float:
		var f := Vector2(cos(turn), -sin(turn))
		var got := 0
		for a in range(-6, 7):
			for s in range(-2, 3):
				var p := f * (a / 6.0 * (size.x * 0.5 + 0.1)) + Vector2(-f.y, f.x) * (s / 2.0 * (size.y * 0.5 + 0.1))
				got += free[(roundi(p.y / STUD / 2.0) + half) * n + roundi(p.x / STUD / 2.0) + half]
		return got / 65.0
	var yaw := float(b.yaw)
	var best: float = share.call(yaw)
	if best < 0.97:
		for t in range(1, 24):
			var y := float(b.yaw) + t * PI / 24.0
			var s: float = share.call(y)
			if s > best + 0.01:
				best = s
				yaw = y
	return {"berth": best >= 0.97, "ok": best >= 0.97, "sea": false, "y": (level + 1) * 0.42, "yaw": fposmod(yaw, TAU) if best >= 0.97 else float(b.yaw),
			"at": Vector2i(x, z), "text": ""}


## It put on the water where it is: `y` if that is not the sea. What boat_at says.
static func float_boat(pv: WorldPreview, gen: Dictionary, b: Dictionary) -> Dictionary:
	var w := boat_at(pv, gen, b)
	b.erase("y")
	if not w.sea:
		b["y"] = snappedf(float(w.y), 0.01)
		b.yaw = w.yaw
	return w


static func _pt(p: Array, at: Vector3) -> void:
	p.append_array([snappedf(at.x, 0.1), snappedf(at.z, 0.1), snappedf(at.y, 0.01)])


static func room(points: Array, rs: Array, hs: Array, more := {}) -> Dictionary:
	var pts: Array = []
	for p: Vector3 in points:
		_pt(pts, p)
	return {"op": "room", "pts": pts, "rs": rs, "hs": hs, "r": rs.max(), "h": hs.max(), "rough": 0.7}.merged(more, true)


static func ball_run(op: String, points: Array, r: float) -> Dictionary:
	var pts: Array = []
	for p: Vector3 in points:
		_pt(pts, p)
	return {"op": op, "pts": pts, "r": r}


## A BIG CAVE: from its opening at `mouth` to a hall at `inside` (studs). Where
## the opening is in or by the sea it is a sea cave (`o.sea`).
## `o`: mouth_w, mouth_h, hall_w, hall_h (metres, whole widths), depth (of water),
## rough, pillars, hanging, beach, ledge, skylight, side, fall, sea.
static func big_cave(pv: WorldPreview, gen: Dictionary, mouth: Vector2i, inside: Vector2i, o: Dictionary, sd: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = sd
	var out := {"tunnels": [], "springs": [], "features": []}
	var sea := bool(o.get("sea", false))
	var m := Vector2(mouth)
	var c := Vector2(inside)
	var to := (c - m).normalized() if c != m else Vector2.RIGHT
	var side := Vector2(-to.y, to.x)
	var hw := float(o.mouth_w) * 0.5
	var hr := float(o.hall_w) * 0.5
	var depth := float(o.get("depth", 3.0)) if sea else 0.0
	var line := sea_m(gen)
	var y_mouth := line - depth if sea else ground(pv, gen, m.x, m.y) + 0.05
	var y_hall := y_mouth if sea else y_mouth + float(o.get("drop", 0.0))
	var more := {"rough": float(o.get("rough", 0.7)), "light": float(o.get("light", 0.5)), "hold": bool(o.get("hold", true))}
	if sea:
		more["sea"] = true
		more["floor"] = SAND
	var v := func(p: Vector2, y: float) -> Vector3: return Vector3(p.x, y, p.y)
	# Out past the opening, until the sea bed (or the slope) is under its floor.
	# (A shelf goes on for hundreds of metres, with pits in it: a channel a boat
	# floats in is dug through to the last shallow place, as far as it takes.)
	var far := 6.0
	var reach := 6.0
	while reach < (220.0 if sea else 30.0):
		var q := m - to * reach / STUD
		if ground(pv, gen, q.x, q.y) > (line - BOAT_DEEP - 1.0 if sea else y_mouth + 0.3):
			far = reach + 4.0
		reach += 3.0
	if not sea:
		far = minf(far, 12.0)
	var h_mouth := float(o.mouth_h) + depth
	var h_hall := float(o.hall_h) + depth
	if bool(o.get("hill", true)):
		var hill := headland(pv, gen, m, c, hr, y_hall + h_hall, c + to * (hr * (2.6 if sea and bool(o.get("beach", true)) else 1.0) / STUD))
		if not hill.is_empty():
			out.features.append(hill)
	var hall_in := c - to * (hr * 0.45 / STUD)
	var hall_out := c + to * (hr * 0.45 / STUD)
	out.tunnels.append(room([v.call(m - to * far / STUD, y_mouth), v.call(m, y_mouth), v.call(hall_in, y_hall)],
			[hw * 1.15, hw, hw * 1.1], [h_mouth, h_mouth, minf(h_mouth * 1.15, h_hall)], more))
	out.tunnels.append(room([v.call(hall_in, y_hall), v.call(hall_out, y_hall)], [hr, hr], [h_hall, h_hall * 0.92], more))
	if sea and bool(o.get("beach", true)):
		out.tunnels.append(room([v.call(c + to * (hr * 1.1 / STUD), y_hall), v.call(c + to * (hr * 2.0 / STUD), line + 1.3)],
				[hr * 0.85, hr * 0.6], [h_hall * 0.8, maxf(float(o.hall_h) * 0.55, 3.0)], more))
	if bool(o.get("ledge", false)):
		# A flat ledge along one wall, dry: for a dock.
		var y := (line if sea else y_hall) + 0.85
		var off := side * ((hr + 0.6) / STUD)
		var l := room([v.call(hall_in + off, y), v.call(hall_out + off, y)], [2.4, 2.4], [3.4, 3.4], {"rough": 0.15, "hold": more.hold})
		out.tunnels.append(l)
	if bool(o.get("side", false)):
		var a := v.call(c + to * (hr * 0.4 / STUD) - side * (hr * 0.8 / STUD), (line if sea else y_hall) + 2.2) as Vector3
		var b := v.call(c + to * ((hr + 20.0) / STUD) - side * ((hr + 14.0) / STUD), (line if sea else y_hall) + 5.0) as Vector3
		out.tunnels.append(winding(a, b, 1.7, 0.5, sd + 7))
	# What stands in it: never in the boat's lane.
	var lane := (BOAT_WIDTH * 0.5 + 1.5) if sea else 1.5
	var n := int(o.get("pillars", 0))
	for i in n:
		var s := 1.0 if i % 2 == 0 else -1.0
		var across := lerpf(maxf(lane, hr * 0.45), hr * 0.8, rng.randf())
		var along := lerpf(-0.75, 0.75, (i + 0.5) / n) * hr * 1.2
		if across > hr - 0.6:
			continue
		var q := c + to * (along / STUD) + side * (s * across / STUD)
		var r := rng.randf_range(0.9, 1.7)
		out.tunnels.append(ball_run("fill", [v.call(q, y_hall - 1.0), v.call(q, y_hall + h_hall * 0.5)], r))
		out.tunnels.append(ball_run("fill", [v.call(q, y_hall + h_hall * 0.45), v.call(q, y_hall + h_hall + 1.0)], r * 1.5))
	for i in int(o.get("hanging", 0)):
		var a := rng.randf() * TAU
		var q01 := sqrt(rng.randf()) * 0.75
		var q := c + (to * cos(a) * 1.3 + side * sin(a)) * (q01 * hr / STUD)
		var roof := y_hall + h_hall * sqrt(1.0 - pow(q01, 2.5))
		var long := minf(rng.randf_range(1.0, 0.35 * h_hall), maxf(roof - line - BOAT_HIGH if sea else h_hall * 0.5, 0.8))
		var r := clampf(long * 0.35, 0.6, 1.6)
		out.tunnels.append(ball_run("fill", [v.call(q, roof + 0.5), v.call(q, roof - long * 0.5)], r))
		out.tunnels.append(ball_run("fill", [v.call(q, roof - long * 0.5), v.call(q, roof - long)], r * 0.55))
	if bool(o.get("skylight", false)):
		var q := c + side * (hr * 0.35 / STUD)
		var top := ground(pv, gen, q.x, q.y)
		out.tunnels.append(ball_run("carve", [v.call(q, y_hall + h_hall * 0.7), v.call(q, top + 1.0)], clampf(hr * 0.28, 1.6, 6.0)))
	return out


## Rock enough over a cave: the hill to raise when the ground over its hall is too
## low for a roof ({} when it is not). Its foot is at the opening, so the opening
## is in its face.
static func headland(pv: WorldPreview, gen: Dictionary, m: Vector2, c: Vector2, hr: float, roof: float, back: Vector2) -> Dictionary:
	var want := roof + maxf(4.0, hr * 0.45)
	var low := 1e9
	for e in [Vector2.ZERO, Vector2(hr, 0), Vector2(-hr, 0), Vector2(0, hr), Vector2(0, -hr), (back - c) * STUD]:
		low = minf(low, ground(pv, gen, c.x + e.x / STUD, c.y + e.y / STUD))
	if low >= want:
		return {}
	# Its middle so far in that the back wall and the hall's sides are under its
	# full height, its rim just before the opening.
	var to := (back - m).normalized()
	var deep := m.distance_to(back) * STUD / 1.62
	var at := c.distance_to(m) * STUD
	while maxf(Vector2(at - deep, hr + 2.0).length(), Vector2(at - hr * 0.7 - deep, hr * 0.95).length()) > deep * 0.7:
		deep += 2.0
	var mid := m + to * (deep / STUD)
	return {"kind": "raise", "x": roundi(mid.x), "z": roundi(mid.y), "r": deep + maxf(hr * 0.12, 2.0),
			"soft": 0.3, "amount": want - low + 1.5, "rough": 0.0, "salt": 1}


## A spring on the face over an opening (its hill raised already: `pv` has it):
## where the ground comes down to a little over the opening's roof. {} for none.
static func fall_over(pv: WorldPreview, gen: Dictionary, mouth: Vector2i, inside: Vector2i, roof: float) -> Dictionary:
	var m := Vector2(mouth)
	var to := (Vector2(inside) - m).normalized()
	var s := 24.0
	var high := false
	while s > -12.0:
		var q := m + to * (s / STUD)
		var h := ground(pv, gen, q.x, q.y)
		high = high or h > roof + 2.0
		if high and h < roof + 2.0:
			return {"x": floori(q.x), "z": floori(q.y), "y": h + 0.15}   # the course on top of it
		s -= STUD
	return {}


## Under the edge of a cliff: a long flat hollow whose open side is the cliff's
## face. `line`: along the foot, places on the ground.
static func overhang(line: Array, deep: float, high: float, rough: float) -> Dictionary:
	var rs: Array = []
	var hs: Array = []
	for i in line.size():
		var end := i == 0 or i == line.size() - 1
		rs.append(deep * (0.7 if end else 1.0))
		hs.append(high * (0.75 if end else 1.0))
	return {"tunnels": [room(line, rs, hs, {"rough": rough})]}


## Straight through a ridge or a headland, from one side to the other.
static func arch(pv: WorldPreview, gen: Dictionary, a: Vector2i, b: Vector2i, wide: float, high: float, rough: float) -> Dictionary:
	var to := (Vector2(b) - Vector2(a)).normalized()
	var sea := sea_m(gen)
	var ends: Array = []
	var wet := false
	for e: Vector2 in [Vector2(a) - to * (5.0 / STUD), Vector2(b) + to * (5.0 / STUD)]:
		var y := ground(pv, gen, e.x, e.y) + 0.05
		wet = wet or y < sea
		ends.append(Vector3(e.x, y, e.y))
	var more := {"rough": rough}
	var h := high
	if wet:   # through a headland: the sea goes through too
		for i in 2:
			ends[i].y = minf(ends[i].y, sea - 2.0)
		h += sea - minf(ends[0].y, ends[1].y)
		more["sea"] = true
		more["floor"] = SAND
	return {"tunnels": [room(ends, [wide * 0.5, wide * 0.5], [h, h], more)]}


## A tunnel that wanders between two places.
static func winding(a: Vector3, b: Vector3, r: float, wild: float, sd: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = sd
	var flat := Vector2(b.x - a.x, b.z - a.z)
	var side := Vector2(-flat.y, flat.x).normalized()
	var m := flat.length() * STUD
	var n := clampi(roundi(m / 7.0), 2, 60)
	var pts: Array = [a]
	var at := 0.0
	for i in range(1, n):
		var k := float(i) / n
		at = clampf(at + rng.randf_range(-1.0, 1.0) * 5.0 * wild, -9.0 * wild, 9.0 * wild)
		var fade := minf(1.0, minf(k, 1.0 - k) * 4.0)
		var p := a.lerp(b, k)
		pts.append(Vector3(p.x + side.x * at * fade / STUD, p.y + rng.randf_range(-0.6, 0.6) * wild, p.z + side.y * at * fade / STUD))
	pts.append(b)
	return ball_run("tunnel", pts, r)


## A tunnel between two halls (their half widths `ra`, `rb`): level until it is
## out of each, so it leaves at its floor and not half way up its wall.
static func joined(a: Vector3, ra: float, b: Vector3, rb: float, r: float, wild: float, sd: int) -> Dictionary:
	var flat := Vector3(b.x - a.x, 0, b.z - a.z)
	var m := flat.length() * STUD
	if m < ra + rb + 3.0:
		return winding(a, b, r, 0.0, sd)
	var to := flat.normalized() / STUD
	var mid := winding(a + to * (ra + 0.5), b - to * (rb + 0.5) if rb > 0.0 else b, r, wild, sd)
	var pts: Array = []
	_pt(pts, a)
	pts.append_array(mid.pts)
	if rb > 0.0:
		_pt(pts, b)
	mid.pts = pts
	return mid


## Straight down from the ground.
static func shaft(at: Vector3, deep: float, r: float) -> Dictionary:
	return {"tunnels": [ball_run("carve", [at + Vector3(0, r * 0.4, 0), at - Vector3(0, deep, 0)], r)]}


## A ramp winding down from the ground, to walk.
static func spiral(at: Vector3, deep: float, r: float, sd: int) -> Dictionary:
	var turn := maxf(r * 2.6, 5.0)          # its half width: a turn drops two bores
	var drop := maxf(r * 2.7, 4.5)
	var grade := drop / (TAU * turn)
	if grade > 0.42:
		turn = drop / (TAU * 0.42)
	var pts: Array = []
	var n := ceili(deep / drop * 10.0)
	var from := (absi(sd) % 628) / 100.0
	for i in n + 1:
		var y := at.y + 0.9 - minf(i * drop / 10.0, deep)
		var a := from + i * TAU / 10.0
		pts.append(Vector3(at.x + cos(a) * turn / STUD, y, at.z + sin(a) * turn / STUD))
	pts.append(Vector3(at.x, at.y + 0.9 - deep, at.z))
	return {"tunnels": [ball_run("tunnel", pts, r)]}


## Halls joined by tunnels, and a ramp up to the ground. `at`: its middle.
static func network(pv: WorldPreview, at: Vector3, across: float, r: float, sd: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = sd
	var halls: Array = [at]
	var wide: Array = []
	var out: Array = []
	var n := clampi(roundi(across / 14.0), 3, 9)
	for i in n - 1:
		var a := (i + rng.randf_range(-0.3, 0.3)) * TAU / (n - 1)
		var d := rng.randf_range(0.6, 1.0) * across * 0.5 / STUD
		halls.append(Vector3(at.x + cos(a) * d, at.y + rng.randf_range(-0.09, 0.09) * across, at.z + sin(a) * d))
	for i in halls.size():
		var w := r * rng.randf_range(1.6, 3.2)
		wide.append(w * 1.3)
		out.append(room([halls[i], halls[i] + Vector3(rng.randf_range(-2, 2) * w, 0, rng.randf_range(-2, 2) * w)],
				[w, w * 0.8], [w * 1.25, w], {"rough": 0.9}))
		if i > 0:
			out.append(joined(halls[0] + Vector3(0, r * 0.75, 0), wide[0], halls[i] + Vector3(0, r * 0.75, 0), wide[i], r, 0.7, sd + i))
		if i > 1 and rng.randf() < 0.5:
			out.append(joined(halls[i - 1] + Vector3(0, r * 0.75, 0), wide[i - 1], halls[i] + Vector3(0, r * 0.75, 0), wide[i], r * 0.9, 0.6, sd + 40 + i))
	var up := ramp(pv, at + Vector3(0, r * 0.75, 0), wide[0], r, sd + 90)
	if not up.is_empty():
		out.append(up)
	return {"tunnels": out}


## The shortest ramp from a cave (`wide`: its half width there) up to the open
## ground, {} when there is none within 200 m.
static func ramp(pv: WorldPreview, at: Vector3, wide: float, r: float, sd: int) -> Dictionary:
	var way := pv.way_out(at)
	if way.size() != 6:
		return {}
	var to := Vector2(way[3] - way[0], way[4] - way[1]).normalized() * (wide / STUD)
	var end := Vector3(way[3], way[5], way[4])
	# (It starts out of the hall: the ground may be a little further there.)
	return joined(at, wide, end + Vector3(to.x, 0, to.y) * 0.35, 0.0, r, 0.25, sd)


## A bridge between two places on the ground.
static func bridge(kind: String, a: Vector3, b: Vector3, o: Dictionary, sd: int) -> Dictionary:
	var pts: Array = []
	_pt(pts, a)
	_pt(pts, b)
	return {"spans": [{"kind": kind, "pts": pts, "width": float(o.get("width", 3.0)), "rise": float(o.get("rise", 1.0)),
			"thick": float(o.get("thick", 2.0)), "gap": float(o.get("gap", 8.0)), "salt": sd & 0xFFFF}]}


## Everything of a shape moved, turned by quarters and flipped about `at`
## (studs), and up by `dy`, in place. `lists`: a design's lists.
static func place(lists: Dictionary, at: Vector2, to: Vector2, turns: int, flip: bool, dy: float) -> void:
	var f := func(x: float, z: float) -> Vector2:
		var p := Vector2(x, z) - at
		if flip:
			p.x = -p.x
		for i in posmod(turns, 4):
			p = Vector2(-p.y, p.x)
		return p + to
	for name: String in ["tunnels", "spans"]:
		for t: Dictionary in lists.get(name, []):
			for i in range(0, t.pts.size() - 2, 3):
				var p: Vector2 = f.call(t.pts[i], t.pts[i + 1])
				t.pts[i] = p.x
				t.pts[i + 1] = p.y
				t.pts[i + 2] = float(t.pts[i + 2]) + dy
	for name: String in ["rivers", "trails"]:
		for t: Dictionary in lists.get(name, []):
			for i in range(0, t.pts.size() - 1, 2):
				var p: Vector2 = f.call(t.pts[i], t.pts[i + 1])
				t.pts[i] = roundi(p.x)
				t.pts[i + 1] = roundi(p.y)
	for name: String in ["springs", "features", "boats"]:
		for t: Dictionary in lists.get(name, []):
			var p: Vector2 = f.call(t.x, t.z)
			t.x = roundi(p.x)
			t.z = roundi(p.y)
			if name == "springs" or (name == "boats" and t.has("y")):
				t.y = float(t.y) + dy
			if t.has("yaw"):
				t.yaw = float(t.yaw) * (-1.0 if flip else 1.0) + (PI if flip else 0.0) - posmod(turns, 4) * PI * 0.5
	for name: String in ["temples", "dungeons"]:
		for t: Dictionary in lists.get(name, []):
			var p: Vector2 = f.call(t.x, t.z)
			t.x = roundi(p.x)
			t.z = roundi(p.y)
			if flip and int(t.f) < 2:
				t.f = 1 - int(t.f)
			for i in posmod(turns, 4):
				t.f = QUARTER[int(t.f)]
	for t: Dictionary in lists.get("towns", []):
		var p: Vector2 = f.call(t.mid[0], t.mid[1])
		t.mid = [roundi(p.x), roundi(p.y)]
