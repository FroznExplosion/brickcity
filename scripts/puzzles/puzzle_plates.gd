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
##   hold_down   a few plates and as many pushable blocks (PuzzleBlocks) on a
##               4x4 grid: every plate pressed at once (blocks, the player).
##   sum         plates with numbers, a few blocks, a tablet with a target:
##               the pressed plates add up to it, held a moment (the player
##               on one, the blocks on the rest).
## The blocks start on squares of the grid with no plate; a plan of pushes
## (one square each, from the free square behind) brings them on, worked out
## on the grid when it is laid, so it always can be done (2.4).

const KINDS := ["lights_out", "light_once", "order", "simon", "hold_down", "sum"]
## The weighing kinds: plates pressed by blocks too.
const WEIGH := ["hold_down", "sum"]
## Ticks the sum must hold (a walk across the plates is not an answer).
const HOLD := 10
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
		"hold_down", "sum":
			_make_weigh(w, s, rng)


## The cell of grid square (gx, gy) of an n x n grid centred across the site,
## from 6 studs in: a plate's, or a block's standing on the floor there.
static func grid_cell(w, s: Dictionary, n: int, g: Vector2i) -> Vector3i:
	@warning_ignore("integer_division")
	var u0: int = (PuzzleSites.SIZE - (PITCH * (n - 1) + 2)) / 2
	return PuzzleSites.at(w, s, u0 + g.x * PITCH, 6 + g.y * PITCH)


## A plate at grid square (gx, gy) of an n x n grid.
static func _plate(w, s: Dictionary, n: int, g: Vector2i, extra := {}) -> Vector3i:
	var c := grid_cell(w, s, n, g)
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


## Hold them down / sum: plates on a 4x4 grid, pushable blocks on others, a
## plan of pushes that brings blocks onto the plates that need them.
static func _make_weigh(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var n := 4
	var dif := int(s.difficulty)
	var sum := str(s.kind) == "sum"
	var n_plates := (5 + dif) if sum else clampi(2 + dif, 2, 4)
	var n_blocks := (2 if dif < 2 else 3) if sum else n_plates
	for attempt in 60:
		var squares: Array = []
		for x in n:
			for y in n:
				squares.append(Vector2i(x, y))
		PuzzleSites._shuffle(squares, rng)
		var ps: Array = squares.slice(0, n_plates)
		var bs: Array = squares.slice(n_plates, n_plates + n_blocks)
		var nums: Array = []
		var want: Array = ps.duplicate()   # the plates that must be pressed
		var stand = null
		var target := 0
		if sum:
			for i in n_plates:
				nums.append(rng.randi_range(1, 9))
			# A few plates (the player on one, a block on each of the rest).
			var idx := range(n_plates)
			PuzzleSites._shuffle(idx, rng)
			var k := rng.randi_range(2, n_blocks + 1)
			want = []
			for i in k:
				want.append(ps[idx[i]])
				target += int(nums[idx[i]])
			# A plate alone giving the target, or the whole lot, is no puzzle.
			if nums.has(target) or nums.reduce(func(a, b): return a + b, 0) == target:
				continue
			stand = want[0]
			want = want.slice(1)
		var plan := plan_pushes(n, bs, want)
		if plan.is_empty() and not want.is_empty():
			continue
		for i in n_plates:
			var e := {}
			if sum:
				e["num"] = int(nums[i])
			_plate(w, s, n, ps[i], e)
		for i in bs.size():
			PuzzleSites._put(w, s, grid_cell(w, s, n, bs[i]), PuzzleBlocks.ITEM, 0, 0, {"blk": i})
		var back := PuzzleSites.SIDES.find(-PuzzleSites.SIDES[int(s.facing)])
		var text := "PRESS EVERY PLATE AT ONCE.\nRIGHT-CLICK A BLOCK: PUSH IT.\nSHIFT + RIGHT-CLICK: PULL IT."
		if sum:
			text = "WEIGH THE PLATES TO %d.\nSTAND ON ONE, PUSH THE BLOCKS\nONTO THE REST, AND HOLD." % target
		PuzzleSites._put(w, s, PuzzleSites.at(w, s, 1, 1), &"clue_tile", back, 0, {"text": text})
		s.data = {"n": n, "blocks": bs.map(func(g): return [g.x, g.y]), "plan": plan, "target": target,
				"stand": [stand.x, stand.y] if stand != null else [], "held": 0}
		return
	push_warning("PuzzlePlates: no %s layout in 60 tries" % str(s.kind))


## Pushes that bring blocks (`blocks`, grid squares) onto `targets` on an n x n
## grid, a square each: [[block, dx, dy], ...], or [] when no plan was found.
## A push needs the square behind the block free (or off the grid: open
## floor round it) for the one pushing, and the square ahead free of blocks.
## Each target gets the nearest block left; each block goes along one axis
## then the other, whichever way is clear, again until all are on.
static func plan_pushes(n: int, blocks: Array, targets: Array) -> Array:
	var at: Array = blocks.duplicate()
	var goal := {}   # block -> its target
	var left: Array = targets.duplicate()
	while not left.is_empty():
		var t: Vector2i = left.pop_back()
		var best := -1
		for i in at.size():
			if goal.has(i):
				continue
			if best < 0 or _dist(at[i], t) < _dist(at[best], t):
				best = i
		if best < 0:
			return []
		goal[best] = t
	var plan: Array = []
	for _pass in 8:
		var moved := false
		for i in goal:
			if at[i] == goal[i]:
				continue
			for first_x in [true, false]:
				var route := _route(n, at, i, goal[i], first_x)
				if route.is_empty():
					continue
				for st in route:
					plan.append([i, st.x, st.y])
				at[i] = goal[i]
				moved = true
				break
		if goal.keys().all(func(i): return at[i] == goal[i]):
			return plan
		if not moved:
			return []
	return []


static func _dist(a: Vector2i, b: Vector2i) -> int:
	return absi(a.x - b.x) + absi(a.y - b.y)


## Block `i`'s steps to `to`, along x then y (or y then x), each square ahead
## and the one behind free of the other blocks; [] if not.
static func _route(n: int, at: Array, i: int, to: Vector2i, first_x: bool) -> Array:
	var p: Vector2i = at[i]
	var out: Array = []
	var axes := [0, 1] if first_x else [1, 0]
	for ax in axes:
		while (p.x if ax == 0 else p.y) != (to.x if ax == 0 else to.y):
			var d := Vector2i(signi(to.x - p.x), 0) if ax == 0 else Vector2i(0, signi(to.y - p.y))
			var ahead := p + d
			var behind := p - d
			for j in at.size():
				if j != i and (at[j] == ahead or at[j] == behind):
					return []
			if ahead.x < 0 or ahead.y < 0 or ahead.x >= n or ahead.y >= n:
				return []
			out.append(d)
			p = ahead
	return out


## The block of a weighing site numbered `i` (its cell), or far away.
static func block_of(w, s: Dictionary, i: int) -> Vector3i:
	for c in s.devs:
		if w.devices.has(c) and w.devices[c].item == PuzzleBlocks.ITEM and int(w.devices[c].get("blk", -1)) == i:
			return c
	return Vector3i(1 << 30, 0, 0)


# --- the tick -----------------------------------------------------------------

## Every tick for an unsolved plate site: who stands where, the steps (a plate
## newly pressed) given to the kind, Simon's tune played.
static func tick(w, s: Dictionary, bodies: Array) -> void:
	var stepped: Array = []
	var changed := false
	for c in plates(w, s):
		var d: Dictionary = w.devices[c]
		var down: bool = w._pressed(c, bodies)
		var was := bool(d.get("down", false))   # a plate loaded from a save has none yet
		if down and not was:
			stepped.append(c)
		if down != was:
			changed = true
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
		"hold_down", "sum":
			_tick_weigh(w, s, changed)
	if not stepped.is_empty() or changed:
		s.dirty = true
		s.moved = true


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
		PuzzleSites.wrong(w, s)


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
					PuzzleSites.wrong(w, s)
					data.phase = "pause"
					data.t = 0
					return


## Hold down / sum: a plate is lit while pressed; the sum is counted and
## must hold HOLD ticks.
static func _tick_weigh(w, s: Dictionary, changed: bool) -> void:
	var total := 0
	var pressed := 0
	var ps := plates(w, s)
	for c in ps:
		var d: Dictionary = w.devices[c]
		_light(w, c, bool(d.get("down", false)))
		if bool(d.get("down", false)):
			pressed += 1
			total += int(d.get("num", 0))
	if str(s.kind) == "sum":
		var t := int(s.data.get("target", -1))
		s.data.held = int(s.data.get("held", 0)) + 1 if total == t else 0
		if int(s.data.held) == HOLD:
			s.dirty = true
		if changed:
			PuzzleSites.say(w, "[stone settles] %d of %d" % [total, t])
	elif changed:
		PuzzleSites.say(w, "[stone settles] %d of %d plates" % [pressed, ps.size()])


static func check(w, s: Dictionary) -> bool:
	match str(s.kind):
		"hold_down":
			var ps := plates(w, s)
			return not ps.is_empty() and ps.all(func(c): return bool(w.devices[c].get("down", false)))
		"sum":
			return int(s.data.get("held", 0)) >= HOLD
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
		"hold_down", "sum":
			# Stand on `stand` (sum), push block i by (dx, dy) grid squares.
			var out: Array = []
			if not (s.data.get("stand", []) as Array).is_empty():
				out.append(["stand"] + (s.data.stand as Array))
			out.append_array((s.data.get("plan", []) as Array).duplicate(true))
			return out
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
	if d.has("num") and node.get_node_or_null("Number") == null:
		# A sum plate's number, cut into its top (a number, not a colour).
		var lab := Label3D.new()
		lab.name = "Number"
		# 6 and 9 read alike upside down: a dot after them.
		lab.text = str(int(d.num)) + ("." if int(d.num) in [6, 9] else "")
		lab.font_size = 96
		lab.pixel_size = 0.004
		lab.outline_size = 10
		lab.modulate = Color(0.2, 0.15, 0.08)
		lab.outline_modulate = Color(0.98, 0.94, 0.8)
		lab.rotation = Vector3(-PI * 0.5, 0, 0)
		lab.position = Vector3(0, float(w._plate) * 0.95, 0)
		node.add_child(lab)
