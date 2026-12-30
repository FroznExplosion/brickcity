extends RefCounted

## THE DESIGNER'S CHECKS (Docs/WorldDesigner.md), all safe on a worker: they
## read a WorldPreview, or the live terrain field through TerrainNav, and
## hand back plain data.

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
		@warning_ignore("integer_division")
		for b in pv.tops(c.x, c.y, 4, int(pl[1].x) / 4, int(pl[1].z) / 4):
			lo = mini(lo, b * 3 + 2)
			hi = maxi(hi, b * 3 + 2)
		@warning_ignore("integer_division")
		if hi - lo <= MineBuildings.PLOT_SLOPE and lo > sea_plate + 2 \
				and not pv.wet(c.x, c.y, 4, int(pl[1].x) / 4, int(pl[1].z) / 4):
			n += 1
	return n


## Every trail measured again over the ground as it is now: [profile, ...].
static func settle(pv: WorldPreview, trails: Array) -> Array:
	var out: Array = []
	for t: Dictionary in trails:
		out.append(pv.trail_profile(PackedInt32Array(t.pts)))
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
