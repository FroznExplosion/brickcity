extends RefCounted

## THE DESIGNER'S CHECKS (Docs/WorldDesigner.md), all safe on a worker: they
## read a WorldPreview, or the live terrain field through TerrainNav, and
## hand back plain data.

const Shapes := preload("res://scripts/terrain/design_shapes.gd")
const Sites := preload("res://scripts/terrain/design_sites.gd")
const STUD := 0.35
const PLATE := 0.14
## A walker's body: studs across, plates tall, plates up and down a step
## (MobZombie.BODY).
const BODY := Vector4i(2, 12, 3, 19)


## A town's name, always the same for its key.
static func town_name(key: String) -> String:
	const A := ["Ash", "Brick", "Clay", "Dun", "Elm", "Fern", "Gold", "Hazel", "Iron", "Kings", "Lark", "Mill", "North",
			"Oak", "Port", "Red", "Stone", "Thorn", "Wester", "Wind"]
	const B := ["bridge", "bury", "cross", "dale", "field", "ford", "gate", "ham", "haven", "hill", "holm", "ley",
			"mere", "stead", "ton", "wick"]
	var h := absi(key.hash())
	@warning_ignore("integer_division")
	return A[h % A.size()] + B[(h / A.size()) % B.size()]


## Studs round a town's middle a trail may begin at.
static func town_reach(n: int) -> int:
	return n * 16 + 14


## The top plate at (x, z) of a preview's world: what a temple is laid by, or (its
## ground under any floating island) a dungeon.
static func ground_of(pv: WorldPreview, kind: String) -> Callable:
	var islands := kind == "temples"
	return func(x: int, z: int) -> int: return pv.top_plate(x, z, islands)


static func _boxes_meet(a: Array, b: Array) -> bool:
	for p: Array in a:
		for q: Array in b:
			if p[0].x <= q[1].x and p[1].x >= q[0].x and p[0].y <= q[1].y and p[1].y >= q[0].y and p[0].z <= q[1].z and p[1].z >= q[0].z:
				return true
	return false


static func town_rects(towns: Array) -> Array:
	var out: Array = []
	for t: Dictionary in towns:
		for pl: Array in t.plots:
			out.append(Rect2i(pl[0], Vector2i(int(pl[1].x), int(pl[1].z))))
	return out


## How many of a town's plots MineBuildings would build on (tend_towns' own
## test: dry, and not too steep).
static func plots_standing(pv: WorldPreview, t: Dictionary, sea_plate: int) -> int:
	var n := 0
	for pl: Array in t.plots:
		var c: Vector2i = pl[0]
		var lo := 1 << 30
		var hi := -(1 << 30)
		for z in range(c.y, c.y + int(pl[1].z), 4):
			for x in range(c.x, c.x + int(pl[1].x), 4):
				var top := pv.top_plate(x, z, true)
				lo = mini(lo, top)
				hi = maxi(hi, top)
		@warning_ignore("integer_division")
		if hi - lo <= MineBuildings.PLOT_SLOPE and lo > sea_plate + 2 \
				and not pv.wet(c.x, c.y, 4, int(pl[1].x) / 4, int(pl[1].z) / 4):
			n += 1
	return n


## Every trail measured again over the ground as it is now: [profile, ...].
static func settle(pv: WorldPreview, trails: Array) -> Array:
	var out: Array = []
	for t: Dictionary in trails:
		out.append(pv.trail_profile(PackedInt32Array(t.pts), PackedInt32Array(t.get("bridges", []))))
	return out


## WHAT IS WRONG with a design (Docs/WorldDesigner.md 13), on a worker:
## [{"text", "at": Vector3 (studs, metres up, studs), "fix": what the designer
## can do about it ("" nothing), "i" or "g": of what}]. `s`: {"d", "gen",
## "profiles", "towns" (standing), "gone" (not built)}.
static func problems(pv: WorldPreview, s: Dictionary) -> Array:
	var out: Array = []
	var d: Dictionary = s.d
	var gen: Dictionary = s.gen
	var up := func(x: float, z: float) -> Vector3: return Vector3(x, Shapes.ground(pv, gen, x, z), z)
	for i in d.trails.size():
		var t: Dictionary = d.trails[i]
		var p: Dictionary = s.profiles[i] if i < s.profiles.size() else {}
		if bool(t.get("stopped", false)):
			var n: int = t.pts.size()
			out.append({"text": "A trail does not arrive: %s." % str(t.get("why", "")), "at": up.call(t.pts[n - 2], t.pts[n - 1]), "fix": "route", "i": i})
		elif not (p.get("bad", []) as Array).is_empty():
			var k := int(p.bad[0][0]) * 2
			out.append({"text": "A trail has trouble: %s." % str(p.bad[0][1]), "at": up.call(t.pts[k], t.pts[k + 1]), "fix": "route", "i": i})
	for t: Dictionary in s.gone:
		out.append({"text": "%s will not be built: too steep, or in water." % town_name(t.key), "at": up.call(t.mid.x, t.mid.y), "fix": "", "key": t.key})
	if s.towns.size() > 1 and not d.trails.is_empty():
		var g := groups(s.towns.map(func(x: Dictionary) -> String: return x.key), d.trails, func(i: int) -> bool:
			return bool(d.trails[i].get("stopped", false)) or (i < s.profiles.size() and not (s.profiles[i].bad as Array).is_empty()))
		for i in range(1, g.size()):
			for t: Dictionary in s.towns:
				if str(t.key) == str(g[i][0]):
					out.append({"text": "No trail joins %s to the other towns." % town_name(t.key), "at": up.call(t.mid.x, t.mid.y), "fix": "join"})
	for kind: String in Sites.KINDS:
		for e: Dictionary in d.get(kind, {}).get("extra", []):
			var t: Dictionary = e.merged({"kind": kind})
			var l := Sites.look(t, int(s.sea), ground_of(pv, kind))
			var at: Vector3 = up.call(float(e.x), float(e.z))
			if not bool(l.ok):
				out.append({"text": "A %s will not be built: %s." % [str(Sites.NAMES[kind]).to_lower(), l.why], "at": at, "fix": "level",
						"flat": Sites.flat_for(pv, t, l)})
			for w: Dictionary in s.towns:
				if bool(l.ok) and town_rects([w]).any(func(r: Rect2i) -> bool: return r.intersects(l.rects[0])):
					out.append({"text": "A %s stands where a house of %s goes: move one of them." % [str(Sites.NAMES[kind]).to_lower(), town_name(w.key)],
							"at": at, "fix": ""})
			for key: String in s.get("looks", {}):
				var o: Dictionary = s.looks[key]
				if key != "%s|x%s" % [kind, str(e.id)] and bool(o.ok) and bool(l.ok) and _boxes_meet(l.boxes, o.boxes):
					out.append({"text": "A %s runs into another temple or dungeon: move one of them." % str(Sites.NAMES[kind]).to_lower(), "at": at, "fix": ""})
	# What is dug, a thing put down as one looked at once.
	var seen := {}
	for i in d.tunnels.size():
		var t: Dictionary = d.tunnels[i]
		var op := str(t.get("op", "tunnel"))
		var one := "g%s" % str(t.g) if t.has("g") else "i%d" % i
		if op in ["fill", "biome"]:
			continue
		if op == "room" and float(t.r) >= 5.0 and not bool(t.get("hold", true)):
			var m := Vector3((float(t.pts[0]) + t.pts[t.pts.size() - 3]) * 0.5, float(t.pts[t.pts.size() - 1]) + 1.5,
					(float(t.pts[1]) + t.pts[t.pts.size() - 2]) * 0.5)
			var roof := pv.roof_over(m)
			if roof > 0.0 and roof < maxf(2.5, float(t.r) * 0.35):
				out.append({"text": "The roof of a hall %.0f m wide is only %.1f m thick: one blast could bring it down." % [float(t.r) * 2.0, roof],
						"at": m, "fix": "thicken", "i": i})
		if seen.has(one) or seen.size() > 80:
			continue
		seen[one] = true
		if bool(t.get("sea", false)):
			continue   # (come by boat: below)
		var found := {"ok": false}
		var n: int = t.pts.size() / 3
		for k in [0, n - 1, n >> 1]:
			var at := Vector3(t.pts[k * 3], float(t.pts[k * 3 + 2]) + (0.8 if op == "room" else 0.0), t.pts[k * 3 + 1])
			found = pv.way_in(at)
			if bool(found.ok):
				break
		if not bool(found.ok):
			out.append({"text": "A dug place has no way in on foot.", "at": Vector3(t.pts[0], t.pts[2], t.pts[1]), "fix": "ramp", "i": i})
	for i in d.get("boats", []).size():
		var b: Dictionary = d.boats[i]
		var w := pv.boat_way(int(b.x), int(b.z), Shapes.BOAT_WIDTH, Shapes.BOAT_HIGH, Shapes.BOAT_DEEP)
		var at := Vector3(b.x, Shapes.sea_m(gen) + 1.0, b.z)
		if not bool(w.berth):
			out.append({"text": "A boat has no room where it lies: it needs water 2 m deep, 7 m wide and 4 m of air.", "at": at, "fix": "", "i": i})
		elif not bool(w.ok):
			out.append({"text": "A boat cannot get out to the open sea.", "at": Vector3(w.at.x, at.y, w.at.y), "fix": "", "i": i})
	for i in d.get("spans", []).size():
		var t: Dictionary = d.spans[i]
		for e in [0, 3]:
			var g := Shapes.ground(pv, gen, t.pts[e], t.pts[e + 1])
			var off: float = float(t.pts[e + 2]) + 0.21 - g
			if off > 1.3 and not bool(t.get("inside", false)):
				out.append({"text": "A bridge's end hangs %.1f m over the ground." % off, "at": Vector3(t.pts[e], g, t.pts[e + 1]), "fix": "ends", "i": i})
				break
		var a := Vector3(t.pts[0], t.pts[2], t.pts[1])
		var b := Vector3(t.pts[3], t.pts[5], t.pts[4])
		var m := Vector2(b.x - a.x, b.z - a.z).length() * 0.35
		if (absf(b.y - a.y) + 4.0 * absf(float(t.rise))) / maxf(m, 1.0) > 0.75:
			out.append({"text": "A bridge is too steep to walk.", "at": a, "fix": "flat", "i": i})
		if not bool(t.get("inside", false)):
			for k in range(2, 9):
				var q := a.lerp(b, k / 10.0)
				var over := Shapes.ground(pv, gen, q.x, q.z) - (q.y + 4.0 * (k / 10.0) * (1.0 - k / 10.0) * float(t.rise)) - 0.21
				if over > (0.9 if str(t.get("kind", "rock")) == "rock" else 3.2):   # (a built deck cuts through a low bank)
					out.append({"text": "The ground stands %.1f m over a bridge's deck." % over, "at": q, "fix": "rise", "i": i, "by": over})
					break
	return out


## The towns no trail joins to the others: [[key, ...], ...] groups, the
## biggest first. One group: every town can be walked to from every other.
static func groups(keys: Array, trails: Array, bad: Callable) -> Array:
	var up := {}
	for k: String in keys:
		up[k] = k
	var root := func(k: String) -> String:
		while up[k] != k:
			k = up[k]
		return k
	for i in trails.size():
		var a := str(trails[i].get("from", ""))
		var b := str(trails[i].get("to", ""))
		if up.has(a) and up.has(b) and not bool(bad.call(i)):
			up[root.call(a)] = root.call(b)
	var by := {}
	for k: String in keys:
		var r: String = root.call(k)
		if not by.has(r):
			by[r] = []
		by[r].append(k)
	var out := by.values()
	out.sort_custom(func(a: Array, b: Array) -> bool: return a.size() > b.size())
	return out


## The links that join `towns` with the least trail (Prim), those already in
## `have` ([key, key]) free: [[i, j], ...] still wanted.
static func links(towns: Array, have: Array) -> Array:
	var out: Array = []
	if towns.size() < 2:
		return out
	var joined := {}
	for h: Array in have:
		joined["%s|%s" % [h[0], h[1]]] = true
		joined["%s|%s" % [h[1], h[0]]] = true
	var inside := {0: true}
	while inside.size() < towns.size():
		var best := 1e30
		var pair := []
		for i: int in inside:
			for j in towns.size():
				if inside.has(j):
					continue
				var d := Vector2(towns[i].mid).distance_to(Vector2(towns[j].mid))
				if joined.has("%s|%s" % [towns[i].key, towns[j].key]):
					d = 0.0
				if d < best:
					best = d
					pair = [i, j]
		inside[pair[1]] = true
		if best > 0.0:
			out.append(pair)
	return out


static func _feet(x: int, z: int) -> Vector3:
	return Vector3((x + 0.5) * STUD, (BrickTerrain.surface_plate(x, z) + 1) * PLATE, (z + 0.5) * STUD)


## WALKED FOR REAL: a walker's path-finding along each trail over the live
## world's blocks -- caves, buildings, everything dug and built -- some 20 m at
## a time. For a designed trail this is the proof: the map's check only knows
## the ground. `doors`: town key -> stud before a built house's door.
## Returns [{"ok", "why", "at" (stud), "door" (reached, or null)}].
static func walk(trails: Array, doors: Dictionary, progress: Array) -> Array:
	var nav := TerrainNav.new()
	nav.set_fluid(true)
	var out: Array = []
	for t: Dictionary in trails:
		var p: Array = t.pts
		@warning_ignore("integer_division")
		var n := p.size() / 2
		var r := {"ok": true, "why": "", "at": Vector2i(int(p[0]), int(p[1])), "doors": 0, "doors_of": 0}
		var from := nav.stand_near(_feet(int(p[0]), int(p[1])), BODY, 6)
		var i := 0
		if not from.is_finite():
			r = {"ok": false, "why": "no room to stand at its start", "at": r.at, "doors": 0, "doors_of": 0}
		while r.ok and i < n - 1:
			var j := mini(i + 7, n - 1)
			var at := Vector2i(int(p[j * 2]), int(p[j * 2 + 1]))
			var to := nav.stand_near(_feet(at.x, at.y), BODY, 6)
			if not to.is_finite():
				r.merge({"ok": false, "why": "no room to stand", "at": at}, true)
			elif not bool(nav.find_path(from, to, BODY, 12000).get("reached", false)):
				r.merge({"ok": false, "why": "blocked", "at": at}, true)
			from = to
			i = j
			progress[0] = int(progress[0]) + 1
		if r.ok:
			for end in [["from", Vector2i(int(p[0]), int(p[1]))], ["to", Vector2i(int(p[n * 2 - 2]), int(p[n * 2 - 1]))]]:
				var key := str(t.get(end[0], ""))
				if doors.has(key):
					r.doors_of += 1
					var a := nav.stand_near(_feet(end[1].x, end[1].y), BODY, 6)
					var b := nav.stand_near(_feet(doors[key].x, doors[key].y), BODY, 6)
					if a.is_finite() and b.is_finite() and bool(nav.find_path(a, b, BODY, 40000).get("reached", false)):
						r.doors += 1
		out.append(r)
	return out


## The squares (Rect2i, studs) where the player dug or built and the ground
## stands otherwise in `now` than in `was`: those edits would float or be
## buried. `rdir`: the world's saved regions.
static func moved_squares(was: WorldPreview, now: WorldPreview, rdir: String) -> Array:
	var out: Array = []
	var d := DirAccess.open(rdir)
	if d == null:
		return out
	for file in d.get_files():
		if file.ends_with(".edits"):
			var f := FileAccess.open_compressed(rdir.path_join(file), FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
			if f != null:
				f.get_buffer(20)   # magic, format, field, rx, rz
				out.append_array(now.moved_squares(was, f.get_buffer(f.get_32() * 13), 13))
	return out


## How many separate places `squares` are, near ones as one.
static func places(squares: Array) -> int:
	var seen := {}
	for r: Rect2i in squares:
		@warning_ignore("integer_division")
		seen[r.position / 128] = true
	return seen.size()
