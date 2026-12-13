class_name PuzzleMirrors
extends RefCounted
## MIRRORS (Docs/MinePuzzles.md 4.4, 18): the light-beam puzzle, laid with the
## wiring's own laser parts (WiringLaser, MineWiring.md 42.4: a laser, mirrors
## "/" or "\" that RMB flips, a laser receiver lit while a beam ends on it).
##
##   board     an 8 x 8 grid of points two studs apart on the site's floor. A
##             laser before its near row shines in; its beam runs straight
##             along the points and turns a quarter at each mirror on its way;
##             a receiver stands where the path ends. Two lasers and two
##             receivers at difficulty 2.
##   check     every receiver of the site lit at once (each laser's beam ends
##             on one). The wiring works the beams out every tick, so the
##             site is checked every tick too.
##   generate  a path from each laser: straight runs of 1-3 points and 2-4
##             quarter turns, never a point twice; a mirror at each turn set
##             to turn the beam the path's way; decoy mirrors off the paths;
##             then every mirror flipped at random, never already solved
##             (solvable by construction, 2.4). The answer: each mirror's
##             setting.
##
## Players can cut a beam with their own body or bricks, and pass it through
## their own glass (WiringLaser). Reaches the world only through `w`.

const N := 8
const STEP := 2   ## studs between points


static func is_kind(kind: String) -> bool:
	return kind == "mirrors"


## Point (i, j)'s site studs.
static func _uv(i: int, j: int) -> Vector2i:
	return Vector2i(2 + STEP * i, 3 + STEP * j)


static func _world(w, s: Dictionary, d: Vector2i) -> Vector3i:
	var f := int(s.facing)
	return PuzzleSites.SIDES[w.right_of(f)] * d.x + PuzzleSites.SIDES[f] * d.y


static func make(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var dif := int(s.difficulty)
	var lasers := 2 if dif >= 2 else 1
	var turns: int = [2, 3, 4][clampi(dif, 0, 2)]
	var decoys: int = [2, 3, 5][clampi(dif, 0, 2)]
	for attempt in 400:
		var used := {}
		var plans: Array = []
		var ok := true
		for l in lasers:
			var p := _plan(turns, used, rng)
			if p.is_empty():
				ok = false
				break
			plans.append(p)
		if not ok:
			continue
		_lay(w, s, plans, used, decoys, rng)
		return
	push_warning("PuzzleMirrors: no beam paths in 400 tries")


## One laser's path: {"start": column, "turns": [[point, dir in, dir out]],
## "end": the receiver's point}; marks its points in `used`. {} on failure.
static func _plan(turns: int, used: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var dirs := [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)]
	var col := rng.randi_range(0, N - 1)
	var at := Vector2i(col, -1)
	var dir := Vector2i(0, 1)
	var mine := {}
	var bends: Array = []
	for t in turns + 1:
		var run := rng.randi_range(1, 3)
		for k in run:
			var q: Vector2i = at + dir
			if q.x < 0 or q.y < 0 or q.x >= N or q.y >= N or used.has(q) or mine.has(q):
				return {}
			mine[q] = true
			at = q
		if t == turns:
			break
		var out: Vector2i = dirs[(dirs.find(dir) + (1 if rng.randf() < 0.5 else 3)) % 4]
		bends.append([at, dir, out])
		dir = out
	# The column in front of the laser is its own (another laser's beam would
	# cross it there).
	for q in mine:
		used[q] = true
	used[Vector2i(col, -1)] = true
	return {"start": col, "bends": bends, "end": at}


## The mirror setting (0 "/", 1 "\") that turns a beam going `din` to `dout`.
static func _setting(w, s: Dictionary, din: Vector2i, dout: Vector2i) -> int:
	var a := _world(w, s, din)
	var b := _world(w, s, dout)
	for st in 2:
		if WiringLaser.reflect(a, st) == b:
			return st
	return 0


static func _lay(w, s: Dictionary, plans: Array, used: Dictionary, decoys: int, rng: RandomNumberGenerator) -> void:
	var want: Array = []
	var k := 0
	var fwd := PuzzleSites.SIDES.find(_world(w, s, Vector2i(0, 1)))
	for p in plans:
		var a := _uv(int(p.start), -1)
		PuzzleSites._put(w, s, PuzzleSites.at(w, s, a.x, a.y), &"laser", fwd, 0)
		for b in p.bends:
			var q: Vector2i = b[0]
			var st := _setting(w, s, b[1], b[2])
			want.append(st)
			var uv := _uv(q.x, q.y)
			PuzzleSites._put(w, s, PuzzleSites.at(w, s, uv.x, uv.y), &"mirror", 0, rng.randi_range(0, 1), {"k": k})
			k += 1
		var e: Vector2i = p.end
		var euv := _uv(e.x, e.y)
		PuzzleSites._put(w, s, PuzzleSites.at(w, s, euv.x, euv.y), &"laser_receiver", 0, 0)
	var placed := 0
	for t in 80:
		if placed >= decoys:
			break
		var q := Vector2i(rng.randi_range(0, N - 1), rng.randi_range(0, N - 1))
		if used.has(q):
			continue
		used[q] = true
		var uv := _uv(q.x, q.y)
		PuzzleSites._put(w, s, PuzzleSites.at(w, s, uv.x, uv.y), &"mirror", 0, rng.randi_range(0, 1), {"k": k, "decoy": true})
		k += 1
		placed += 1
	# Never laid solved: one wrong mirror at least.
	var right := true
	for i in want.size():
		right = right and int(w.devices[mirror_of(w, s, i)].setting) == int(want[i])
	if right and not want.is_empty():
		var c := mirror_of(w, s, 0)
		w.devices[c].setting = 1 - int(w.devices[c].setting)
		w._show_device(c)
	s.data = {"want": want}
	var back := PuzzleSites.SIDES.find(-PuzzleSites.SIDES[int(s.facing)])
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, 1, 0), &"clue_tile", back, 0,
			{"text": "FLIP THE MIRRORS\nSO EVERY BEAM ENDS\nON ITS RECEIVER.\nRIGHT-CLICK A MIRROR."})


static func mirror_of(w, s: Dictionary, k: int) -> Vector3i:
	for c in s.devs:
		if w.devices.has(c) and w.devices[c].item == &"mirror" and int(w.devices[c].get("k", -1)) == k:
			return c
	return Vector3i(1 << 30, 0, 0)


## Each tick: the mirrors' settings compared with the last tick's -- one
## flipped (the wiring's own RMB) means the site was played (14).
static func tend(w, s: Dictionary) -> void:
	var key := ""
	for c in s.devs:
		if w.devices.has(c) and w.devices[c].item == &"mirror":
			key += str(int(w.devices[c].setting))
	if s.data.has("mkey") and str(s.data.mkey) != key:
		s.moved = true
	s.data["mkey"] = key
	s.dirty = true   # the beams are the wiring's, worked out every tick


static func check(w, s: Dictionary) -> bool:
	var n := 0
	for c in s.devs:
		if w.devices.has(c) and w.devices[c].item == &"laser_receiver":
			n += 1
			if int(w.devices[c].out) <= 0:
				return false
	return n > 0


## Each path mirror's setting, by its number.
static func solution(s: Dictionary) -> Array:
	return (s.data.get("want", []) as Array).duplicate()
