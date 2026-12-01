class_name PuzzlePlates
extends RefCounted
## PLATE PUZZLES (Docs/MinePuzzles.md 4.5, 4.15, 10): a site's grid of puzzle
## plates, read and driven by the site itself -- 25 plates are not 25 wires.
## PuzzleSites lays them (`make`), steps them every tick (`tick`) and asks
## whether they are solved (`check`). `w` is the wiring, untyped (the
## WiringLinks way).
##
##   puzzle plate  a 2x2-stud stone plate, one plate tall, a clear top that
##                 lights. Pressed by anyone standing on it -- the player or a
##                 creature (MineWiring._pressed). A plate of a site does what
##                 its puzzle says; one a player lays alone is a lit pressure
##                 plate (15 out of every side while pressed).
##
## Kinds:
##   lights_out  stepping a plate flips it and the four beside it; light them
##               all. Laid by pressing a few plates of an all-lit grid, so the
##               same presses undo it.
##   light_once  light every plate once: each step must be beside the last;
##               stepping a lit plate, or one not beside the last, starts
##               again from that plate. The plates are where a random walk
##               went (the gaps are holes in the grid), so the walk solves it.
##   order       six plates, one per symbol; a tablet lists an order; step
##               them in it. A wrong step puts every plate out.
##   simon       four plates with symbols; step on one and the floor plays a
##               tune -- each plate lights, and a subtitle names it, in turn
##               (2.7: solvable deaf or with the sound off) -- then play it
##               back. Each round adds a note; the last round solves it.

const KINDS := ["lights_out", "light_once", "order", "simon"]
## Studs from one plate's corner to the next (2-stud plates, a stud of gap).
const PITCH := 3
## Simon: ticks per note shown (10 ticks = 1 s), the slower setting's, and the
## pause between rounds.
const SHOW := 7
const SHOW_SLOW := 14
const PAUSE := 10
## Accessibility: slower tunes (Docs/MinePuzzles.md 2.7).
static var slow := false


static func is_kind(kind: String) -> bool:
	return KINDS.has(kind)


# --- laying out ---------------------------------------------------------------

static func make(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	match str(s.kind):
		"lights_out":
			_make_lights_out(w, s, rng)
		"light_once":
			_make_light_once(w, s, rng)
		"order":
			_make_order(w, s, rng)
		"simon":
			_make_simon(w, s, rng)


## A plate at grid square (gx, gy) of an n x n grid centred across the site,
## from 6 studs in.
static func _plate(w, s: Dictionary, n: int, g: Vector2i, extra := {}) -> Vector3i:
	@warning_ignore("integer_division")
	var u0: int = (PuzzleSites.SIZE - (PITCH * (n - 1) + 2)) / 2
	var c: Vector3i = PuzzleSites.at(w, s, u0 + g.x * PITCH, 6 + g.y * PITCH)
	var e := {"gx": g.x, "gy": g.y, "lit": false, "down": false}
	e.merge(extra, true)
	if not PuzzleSites._put(w, s, c, &"puzzle_plate", 0, 0, e):
		return Vector3i(1 << 30, 0, 0)
	return c


static func plates(w, s: Dictionary) -> Array:
	return (s.devs as Array).filter(func(c): return w.devices.has(c) and w.devices[c].item == &"puzzle_plate")


static func _grid(w, s: Dictionary) -> Dictionary:
	var out := {}
	for c in plates(w, s):
		out[Vector2i(int(w.devices[c].gx), int(w.devices[c].gy))] = c
	return out


static func _make_lights_out(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var n := clampi(3 + int(s.difficulty), 3, 5)
	var k := clampi(2 + 2 * int(s.difficulty), 2, n * n - 1)
	var lit := {}
	var press: Array = []
	for attempt in 30:
		lit.clear()
		for x in n:
			for y in n:
				lit[Vector2i(x, y)] = true
		var all: Array = []
		for x in n:
			for y in n:
				all.append(Vector2i(x, y))
		PuzzleSites._shuffle(all, rng)
		press = all.slice(0, k)
		for g in press:
			for t in _flips(g, n):
				lit[t] = not bool(lit[t])
		if lit.values().has(false):
			break
	for x in n:
		for y in n:
			_plate(w, s, n, Vector2i(x, y), {"lit": bool(lit[Vector2i(x, y)])})
	s.data = {"n": n, "press": press.map(func(g): return [g.x, g.y])}


## A plate and the four beside it, inside an n x n grid.
static func _flips(g: Vector2i, n: int) -> Array:
	var out := [g]
	for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var t: Vector2i = g + d
		if t.x >= 0 and t.y >= 0 and t.x < n and t.y < n:
			out.append(t)
	return out


static func _make_light_once(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var n := 4 if int(s.difficulty) <= 0 else 5
	var want := ceili(n * n * (0.6 if int(s.difficulty) <= 0 else 0.75))
	var best: Array = []
	for attempt in 200:
		var walk := _walk(n, rng)
		if walk.size() > best.size():
			best = walk
		if best.size() >= want:
			break
	for g in best:
		_plate(w, s, n, g)
	s.data = {"n": n, "path": best.map(func(g): return [g.x, g.y])}


## A random walk over an n x n grid, never on a square twice: each step to
## the square beside it with the fewest ways on (Warnsdorff's rule), ties at
## random -- long walks, so few holes.
static func _walk(n: int, rng: RandomNumberGenerator) -> Array:
	var at := Vector2i(rng.randi_range(0, n - 1), rng.randi_range(0, n - 1))
	var seen := {at: true}
	var out := [at]
	while true:
		var best: Array = []
		var fewest := 99
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var t: Vector2i = at + d
			if t.x < 0 or t.y < 0 or t.x >= n or t.y >= n or seen.has(t):
				continue
			var ways := 0
			for e in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var u: Vector2i = t + e
				if u.x >= 0 and u.y >= 0 and u.x < n and u.y < n and not seen.has(u):
					ways += 1
			if ways < fewest:
				fewest = ways
				best = [t]
			elif ways == fewest:
				best.append(t)
		if best.is_empty():
			break
		at = best[rng.randi_range(0, best.size() - 1)]
		seen[at] = true
		out.append(at)
	return out


static func _make_order(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var n := 4
	var spots: Array = []
	for x in n:
		for y in n:
			spots.append(Vector2i(x, y))
	PuzzleSites._shuffle(spots, rng)
	for i in PuzzleSites.SYMBOLS.size():
		_plate(w, s, n, spots[i], {"sym": i})
	var length := clampi(4 + int(s.difficulty), 4, 7)
	var seq: Array = []
	while seq.size() < length:
		var sym := rng.randi_range(0, PuzzleSites.SYMBOLS.size() - 1)
		if seq.is_empty() or int(seq[-1]) != sym:
			seq.append(sym)
	var lines := PackedStringArray(["STEP IN THIS ORDER"])
	for i in seq.size():
		lines.append("%d %s" % [i + 1, PuzzleSites.symbol_name(int(seq[i]))])
	var back := PuzzleSites.SIDES.find(-PuzzleSites.SIDES[int(s.facing)])
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, 1, 1), &"clue_tile", back, 0, {"text": "\n".join(lines)})
	s.data = {"seq": seq, "pos": 0}


static func _make_simon(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var syms := range(PuzzleSites.SYMBOLS.size())
	PuzzleSites._shuffle(syms, rng)
	var i := 0
	for g in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)]:
		_plate(w, s, 2, g, {"sym": int(syms[i])})
		i += 1
	var length := clampi(4 + int(s.difficulty), 4, 7)
	var seq: Array = []
	for k in length:
		seq.append(int(syms[rng.randi_range(0, 3)]))
	var back := PuzzleSites.SIDES.find(-PuzzleSites.SIDES[int(s.facing)])
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, 1, 1), &"clue_tile", back, 0,
			{"text": "STEP ON A PLATE:\nTHE FLOOR PLAYS A TUNE.\nPLAY IT BACK.\nEACH ROUND ONE NOTE MORE."})
	s.data = {"seq": seq, "round": mini(3, length), "phase": "idle", "t": 0, "pos": 0, "done": false}


# --- the tick -----------------------------------------------------------------

## Every tick for an unsolved plate site: who stands where, the steps (a plate
## newly pressed) given to the kind, Simon's tune played.
static func tick(w, s: Dictionary, bodies: Array) -> void:
	var stepped: Array = []
	for c in plates(w, s):
		var d: Dictionary = w.devices[c]
		var down: bool = w._pressed(c, bodies)
		if down and not bool(d.down):
			stepped.append(c)
		d.down = down
		if int(d.get("flash", 0)) > 0:
			d.flash = int(d.flash) - 1
			if int(d.flash) == 0:
				_light(w, c, false)
	match str(s.kind):
		"lights_out":
			for c in stepped:
				var g := Vector2i(int(w.devices[c].gx), int(w.devices[c].gy))
				var grid := _grid(w, s)
				for t in _flips(g, int(s.data.n)):
					if grid.has(t):
						_light(w, grid[t], not bool(w.devices[grid[t]].lit))
				PuzzleSites.say(w, "[stone grinds]")
		"light_once":
			for c in stepped:
				_step_once(w, s, c)
		"order":
			for c in stepped:
				_step_order(w, s, c)
		"simon":
			_tick_simon(w, s, stepped)
	if not stepped.is_empty():
		s.dirty = true


static func _light(w, c: Vector3i, on: bool) -> void:
	var d: Dictionary = w.devices[c]
	if bool(d.lit) != on:
		d.lit = on
		w._show_device(c)


static func _all_out(w, s: Dictionary) -> void:
	for c in plates(w, s):
		_light(w, c, false)
		w.devices[c].erase("flash")


static func _step_once(w, s: Dictionary, c: Vector3i) -> void:
	var d: Dictionary = w.devices[c]
	var last := Vector3i(1 << 30, 0, 0)
	if s.data.has("last"):
		last = PuzzleSites._vi(s.data.last)
	var beside := false
	if w.devices.has(last) and bool(w.devices[last].lit):
		var a := Vector2i(int(d.gx), int(d.gy))
		var b := Vector2i(int(w.devices[last].gx), int(w.devices[last].gy))
		beside = absi(a.x - b.x) + absi(a.y - b.y) == 1
	var any_lit := plates(w, s).any(func(p): return bool(w.devices[p].lit))
	if bool(d.lit) or (any_lit and not beside):
		_all_out(w, s)
		PuzzleSites.say(w, "[the plates go dark]")
	_light(w, c, true)
	s.data["last"] = PuzzleSites._v(c)


static func _step_order(w, s: Dictionary, c: Vector3i) -> void:
	var seq: Array = s.data.seq
	var pos := int(s.data.pos)
	if pos >= seq.size():
		return
	var sym := int(w.devices[c].get("sym", -1))
	if sym == int(seq[pos]):
		pos += 1
		s.data.pos = pos
		_light(w, c, true)
		PuzzleSites.say(w, "[chime] %s (%d of %d)" % [PuzzleSites.symbol_name(sym), pos, seq.size()])
	else:
		s.data.pos = 0
		_all_out(w, s)
		PuzzleSites.say(w, "[wrong -- the plates go dark]")


static func _show_ticks() -> int:
	return SHOW_SLOW if slow else SHOW


static func _plate_of(w, s: Dictionary, sym: int) -> Vector3i:
	for c in plates(w, s):
		if int(w.devices[c].get("sym", -1)) == sym:
			return c
	return Vector3i(1 << 30, 0, 0)


static func _flash(w, c: Vector3i, ticks: int) -> void:
	if not w.devices.has(c):
		return
	w.devices[c]["flash"] = ticks
	_light(w, c, true)


static func _tick_simon(w, s: Dictionary, stepped: Array) -> void:
	var data: Dictionary = s.data
	var seq: Array = data.seq
	var rnd := int(data.round)
	match str(data.phase):
		"idle":
			if not stepped.is_empty():
				data.phase = "show"
				data.t = 0
		"pause":
			data.t = int(data.t) + 1
			if int(data.t) >= PAUSE:
				data.phase = "show"
				data.t = 0
		"show":
			var per := _show_ticks()
			var t := int(data.t)
			@warning_ignore("integer_division")
			var i := t / per
			if t % per == 0 and i < rnd:
				var sym := int(seq[i])
				_flash(w, _plate_of(w, s, sym), per - 2)
				PuzzleSites.say(w, "[tone %d of %d] %s" % [i + 1, rnd, PuzzleSites.symbol_name(sym)])
			data.t = t + 1
			if i >= rnd:
				data.phase = "input"
				data.pos = 0
		"input":
			for c in stepped:
				var sym := int(w.devices[c].get("sym", -1))
				var pos := int(data.pos)
				if sym == int(seq[pos]):
					_flash(w, c, 4)
					PuzzleSites.say(w, "[tone] %s" % PuzzleSites.symbol_name(sym))
					data.pos = pos + 1
					if int(data.pos) >= rnd:
						if rnd >= seq.size():
							data.done = true
						else:
							data.round = rnd + 1
							data.phase = "pause"
							data.t = 0
						return
				else:
					_all_out(w, s)
					PuzzleSites.say(w, "[buzz -- wrong; listen again]")
					data.phase = "pause"
					data.t = 0
					return


static func check(w, s: Dictionary) -> bool:
	match str(s.kind):
		"lights_out", "light_once":
			var ps := plates(w, s)
			return not ps.is_empty() and ps.all(func(c): return bool(w.devices[c].lit))
		"order":
			return int(s.data.pos) >= (s.data.seq as Array).size()
		"simon":
			return bool(s.data.get("done", false))
	return false


## Solved: every plate lit for good.
static func on_solved(w, s: Dictionary) -> void:
	for c in plates(w, s):
		w.devices[c].erase("flash")
		_light(w, c, true)


static func solution(s: Dictionary) -> Array:
	match str(s.kind):
		"lights_out":
			return (s.data.get("press", []) as Array).duplicate()
		"light_once":
			return (s.data.get("path", []) as Array).duplicate()
		"order", "simon":
			return (s.data.get("seq", []) as Array).map(func(x): return PuzzleSites.symbol_name(int(x)))
	return []


# --- the look -----------------------------------------------------------------

static func build(w, root: Node3D, box: AABB) -> void:
	var plate: float = w._plate
	w._add_box(root, Vector3(box.size.x * 0.96, plate * 0.6, box.size.z * 0.96), Vector3(0, plate * 0.3, 0),
			w._mat(PuzzleSites.TEMPLE.darkened(0.1), 0.75))
	var glow: StandardMaterial3D = w._mat(Color(0.95, 0.85, 0.55), 0.15)
	glow.emission_enabled = true
	glow.emission = Color(1.0, 0.8, 0.35)
	glow.emission_energy_multiplier = 0.0
	var top: MeshInstance3D = w._add_box(root, Vector3(box.size.x * 0.78, plate * 0.35, box.size.z * 0.78),
			Vector3(0, plate * 0.75, 0), glow)
	top.name = "Glass"
	var sym := Node3D.new()
	sym.name = "Symbol"
	sym.position = Vector3(0, plate * 0.92, 0)
	root.add_child(sym)


static func show(w, d: Dictionary, node: Node3D) -> void:
	var on := bool(d.get("lit", false))
	var g := node.get_node_or_null("Glass") as MeshInstance3D
	if g != null:
		w.set_glow(g, 3.0 if on else 0.0)
	var pl := node.get_node_or_null("Symbol") as Node3D
	PuzzleSites._show_symbol(w, pl, int(d.get("sym", -1)))
