class_name PuzzleWaterLevels
extends RefCounted
## WATER LEVELS (Docs/MinePuzzles.md 4.16, 21.6): a room puzzle of real,
## still water. Three glass tanks along the far wall -- HIGH (its floor 4
## courses up), MIDDLE (2 up) and LOW (on the floor, 4 courses deep: swum
## in) -- and a CISTERN under the low tank. All four are 8 x 8 studs inside,
## so each one's water is a depth, in courses.
##
##   sluices  four, each a wheel on the walkway (`sluice_wheel`): high-middle,
##            middle-low, high-low, low-cistern, each at a SILL height. A turn
##            RUNS it: water goes from the vessel whose top is higher to the
##            other until the tops are level (a course of difference stays),
##            the higher one is down to the sill, or the lower one is full;
##            then it shuts by itself. A run cannot be stopped: each turn is
##            one whole move, as a jug's pour (19).
##   pump     a fifth wheel: a course from the cistern up into the high tank.
##   goal     the low tank's water at its gold mark (at difficulty 2 the middle
##            tank's at its mark too). Read from the site's model.
##   gauges   a tablet per vessel (`water_gauge`) reads its depth and mark in
##            numbers; the marks are gold bands in the glass.
##
## REAL WATER, CONSERVED. The model holds the four depths; their sum never
## changes. A run moves the water itself, a tile at a time over the whole
## footprint (BrickFluid's queued `place` / `remove`: the main thread never
## waits on the fluid's worker), so the tops stay flat and the fluid's own
## still-water rules have nothing to move. Play never reads the water back
## (`cell_info` waits on the worker): the model is the truth. Depths are whole
## courses -- still water one tile deep dries (MineWater.md 4.2.3).
##
## NOTHING IN A ROOM CAN BE GATED BY HEIGHT (the grapple reaches 32 m, a jump
## and a ledge grab about 4.1 m), so swimming is how the room feels, not a
## gate: the puzzle is judged on the water. While unsolved the tanks are
## sealed: no bucket in or out, no block laid in one (`PuzzleSites.water_boxes`).
##
## Generated when it is laid (2.4): a breadth-first search over the four
## depths from a start fill, by the room's moves; the goal is a depth (or two)
## first reached at the search depth the difficulty wants. Reaches the world
## only through `w` (the wiring, untyped: MinePuzzles.md 11) and the fluid
## (a probe's `fluid_fn`, else BrickFluid).

const KINDS := ["water_levels"]
const HIGH := 0
const MID := 1
const LOW := 2
const CIST := 3
const NAMES := ["HIGH", "MIDDLE", "LOW", "CISTERN"]
## Each vessel's floor (courses over the base course B) and depth it holds.
const FLOOR := [4, 2, 0, -6]
const CAP := [3, 3, 4, 5]
## Studs inside a tank, its first stud across (u) and forward (v).
const INNER := 8
const U0 := [5, 14, 23, 23]
const V0 := 23
## The room's walls (plates) and the entrance (u) in the near wall.
const TALL := 12
const GAP := Vector2i(5, 9)
## The pump's wheel number (the sluices are 0..3).
const PUMP := 4
## Where the wheels (sluices 0..3, the pump) and the gauges stand (studs).
const WHEEL_U := [12, 21, 17, 27, 6]
const WHEEL_V := 16
const GAUGE_U := [8, 16, 25, 28]
const GAUGE_V := 20
## Ticks a tile of a run (10 Hz: a course in 1.8 s).
const RUN_TICKS := 6
## Difficulty -> the fewest moves: [least, most]; difficulty 2 has two marks.
const GRADES := [[3, 4], [5, 7], [8, 99]]
const GLASS_NAME := "glass"

## A probe's fluid: fluid_fn.call(op, course_cell, tiles) with op "place" /
## "remove" (tiles -1: all). Else BrickFluid, with a host.
static var fluid_fn := Callable()


static func is_kind(kind: String) -> bool:
	return KINDS.has(kind)


static func is_part(item: StringName) -> bool:
	return item == &"sluice_wheel" or item == &"water_gauge"


# --- the model (shared with the probe) ------------------------------------------

## A run of sluice `sl` = [a, b, sill] from depths `d` (courses): the depths
## after, or [] if nothing moves. `floor`, `cap` per vessel.
static func run(d: Array, sl: Array, floors: Array = FLOOR, cap: Array = CAP) -> Array:
	var a := int(sl[0])
	var b := int(sl[1])
	var sill := int(sl[2])
	var ta := int(floors[a]) + int(d[a])
	var tb := int(floors[b]) + int(d[b])
	if ta == tb:
		return []
	var g := a if ta > tb else b
	var r := b if g == a else a
	var out := d.duplicate()
	var moved := 0
	while int(out[g]) > 0 and int(floors[g]) + int(out[g]) > sill and int(out[r]) < int(cap[r]):
		var tg := int(floors[g]) + int(out[g])
		var to_level := int(floors[r]) + int(out[r])
		if to_level >= sill and tg - to_level < 2:
			break
		out[g] = int(out[g]) - 1
		out[r] = int(out[r]) + 1
		moved += 1
	return out if moved > 0 else []


## The pump: a course from the cistern into the high tank, or [].
static func pump(d: Array, cap: Array = CAP) -> Array:
	if int(d[CIST]) <= 0 or int(d[HIGH]) >= int(cap[HIGH]):
		return []
	var out := d.duplicate()
	out[CIST] = int(out[CIST]) - 1
	out[HIGH] = int(out[HIGH]) + 1
	return out


## Move `k` (a sluice 0..3, PUMP) from `d`; [] if nothing moves.
static func move(d: Array, sluices: Array, k: int) -> Array:
	return pump(d) if k == PUMP else run(d, sluices[k])


## Is `d` at the goal ({vessel: depth})?
static func at_goal(d: Array, goal: Dictionary) -> bool:
	for v in goal:
		if int(d[int(v)]) != int(goal[v]):
			return false
	return true


## Every depth set reached from `start`, with its fewest moves and the move
## that got there: {code: [moves, prev code, move]}.
static func search(start: Array, sluices: Array) -> Dictionary:
	var seen := {_code(start): [0, -1, -1]}
	var queue: Array = [start]
	var head := 0
	while head < queue.size():
		var d: Array = queue[head]
		head += 1
		var c := _code(d)
		for k in PUMP + 1:
			var n := move(d, sluices, k)
			if n.is_empty() or seen.has(_code(n)):
				continue
			seen[_code(n)] = [int(seen[c][0]) + 1, c, k]
			queue.append(n)
	return seen


static func _code(d: Array) -> int:
	return int(d[0]) | (int(d[1]) << 4) | (int(d[2]) << 8) | (int(d[3]) << 12)


static func _decode(c: int) -> Array:
	return [c & 15, (c >> 4) & 15, (c >> 8) & 15, (c >> 12) & 15]


## The fewest moves from `start` to `goal`, as wheel numbers; [] if none (or
## there already).
static func solve(start: Array, sluices: Array, goal: Dictionary) -> Array:
	var seen := search(start, sluices)
	var best := -1
	for c in seen:
		if at_goal(_decode(c), goal) and (best < 0 or int(seen[c][0]) < int(seen[best][0])):
			best = c
	if best < 0:
		return []
	var out := []
	var at: int = best
	while int(seen[at][1]) >= 0:
		out.push_front(int(seen[at][2]))
		at = int(seen[at][1])
	return out


## A puzzle for difficulty `dif`: {sluices, start, goal, solution}, or {}.
static func generate(rng: RandomNumberGenerator, dif: int) -> Dictionary:
	var g: Array = GRADES[clampi(dif, 0, 2)]
	for attempt in 400:
		var sluices := [[HIGH, MID, FLOOR[HIGH] + rng.randi_range(0, 1)],
				[MID, LOW, FLOOR[MID] + rng.randi_range(0, 1)],
				[HIGH, LOW, FLOOR[HIGH] + rng.randi_range(0, 2)],
				[LOW, CIST, FLOOR[LOW]]]
		var start := [rng.randi_range(0, CAP[HIGH]), rng.randi_range(0, CAP[MID]), rng.randi_range(0, CAP[LOW]),
				rng.randi_range(0, CAP[CIST])]
		var seen := search(start, sluices)
		# The goal's fewest moves: the least over the depth sets that meet it.
		var first := {}
		for c in seen:
			var d := _decode(c)
			var key: Variant = d[LOW] if dif < 2 else Vector2i(d[LOW], d[MID])
			if not first.has(key) or int(seen[c][0]) < int(first[key]):
				first[key] = int(seen[c][0])
		var picks := first.keys().filter(func(k): return int(first[k]) >= int(g[0]) and int(first[k]) <= int(g[1]))
		if picks.is_empty():
			continue
		var key2: Variant = picks[rng.randi_range(0, picks.size() - 1)]
		var goal := {LOW: key2} if dif < 2 else {LOW: (key2 as Vector2i).x, MID: (key2 as Vector2i).y}
		var sol := solve(start, sluices, goal)
		if sol.size() != int(first[key2]):
			continue
		return {"sluices": sluices, "start": start, "goal": goal, "solution": sol}
	return {}


# --- the room -------------------------------------------------------------------

## The base course: the first whole course over the floor's top.
static func base(s: Dictionary) -> int:
	return ceili(float(Vector3i(s.solve).y) / 3.0)


## Vessel `v`'s inner plate box: [lo, hi], its CAP courses of water room.
static func inner(w, s: Dictionary, v: int) -> Array:
	var b := base(s)
	var y0 := 3 * (b + int(FLOOR[v]))
	var a := _at_y(w, s, int(U0[v]), V0, y0)
	var z := _at_y(w, s, int(U0[v]) + INNER - 1, V0 + INNER - 1, y0 + 3 * int(CAP[v]) - 1)
	return [PuzzleSites._min(a, z), PuzzleSites._max(a, z)]


## The site's cell at stud (u, v) and absolute plate `y`.
static func _at_y(w, s: Dictionary, u: int, v: int, y: int) -> Vector3i:
	var c := PuzzleSites.at(w, s, u, v)
	return Vector3i(c.x, y, c.z)


static func make(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var p := generate(rng, int(s.difficulty))
	if p.is_empty():
		push_warning("PuzzleWaterLevels: no puzzle in 400 tries")
		return
	s.data = {"sluices": p.sluices, "start": (p.start as Array).duplicate(), "depth": (p.start as Array).duplicate(),
			"goal": _goal_save(p.goal), "solution": p.solution, "moves": (p.solution as Array).size(), "run": {}}
	_lay(w, s)
	_fill_water(w, s)
	_parts(w, s)


static func _goal_save(goal: Dictionary) -> Array:
	var out := []
	for v in goal:
		out.append([int(v), int(goal[v])])
	return out


static func goal_of(s: Dictionary) -> Dictionary:
	var out := {}
	for e in s.data.get("goal", []):
		out[int(e[0])] = int(e[1])
	return out


## The ground: the room's walls, the tanks on their plinths (stone, the fronts
## glass with the gold marks), the cistern dug under the low tank. Sealed; the
## tanks' and cistern's insides are the water boxes (no block, no bucket).
static func _lay(w, s: Dictionary) -> void:
	var stone := PuzzleSites.temple_material()
	var glass := PuzzleStatues._mat_named(GLASS_NAME)
	var gold := PuzzleStatues._mat_named("gold ore")
	var b := base(s)
	var y0 := int(Vector3i(s.solve).y)
	PuzzleSites.room_shell(w, s, -PuzzleSites.COURSE, TALL, GAP.x, GAP.y)
	var top := y0 + PuzzleSites.ROOM_CLEAR - 1
	var water := []
	# The cistern: a stone box under the low tank, dug out inside, its roof
	# the course under the low tank's floor. Filled again when the site goes.
	var c0 := _at_y(w, s, int(U0[CIST]) - 1, V0 - 1, 3 * (b + int(FLOOR[CIST]) - 1))
	var c1 := _at_y(w, s, int(U0[CIST]) + INNER, V0 + INNER, 3 * b - 1)
	_lay_box(w, s, c0, c1, stone)
	var ci := inner(w, s, CIST)
	w._edited(w.clear_fn.call(ci[0], ci[1]))
	s.data["fill"] = [PuzzleSites._v(ci[0]), PuzzleSites._v(ci[1])]
	water.append([PuzzleSites._v(ci[0]), PuzzleSites._v(ci[1])])
	# The tanks: an outer stone box from the floor to a course over the water,
	# the inside cleared to the room's top, the front's water courses glass.
	for v in [HIGH, MID, LOW]:
		var ib := inner(w, s, v)
		var o0 := _at_y(w, s, int(U0[v]) - 1, V0 - 1, y0)
		var o1 := _at_y(w, s, int(U0[v]) + INNER, V0 + INNER, int(ib[1].y) + 3)
		_lay_box(w, s, o0, o1, stone)
		var i1 := _at_y(w, s, int(U0[v]) + INNER - 1, V0 + INNER - 1, top)
		w._edited(w.clear_fn.call(ib[0], PuzzleSites._max(ib[0], i1)))
		var g0 := _at_y(w, s, int(U0[v]), V0 - 1, int(ib[0].y))
		var g1 := _at_y(w, s, int(U0[v]) + INNER - 1, V0 - 1, int(ib[1].y) + 3)
		w._edited(w.lay_fn.call(PuzzleSites._min(g0, g1), PuzzleSites._max(g0, g1), glass))
		water.append([PuzzleSites._v(ib[0]), PuzzleSites._v(PuzzleSites._max(ib[0], i1))])
	# The gold marks: a gold plate at each end of the glass, at the mark's top.
	var goal := goal_of(s)
	for v in goal:
		var y := 3 * (b + int(FLOOR[int(v)]) + int(goal[v])) - 1
		for u in [int(U0[int(v)]), int(U0[int(v)]) + INNER - 1]:
			var m := _at_y(w, s, u, V0 - 1, y)
			w._edited(w.lay_fn.call(m, m, gold))
	s.data["water"] = water
	# A niche for the rule tablet in the front wall, right of the entrance.
	var n0 := PuzzleSites.at(w, s, GAP.y + 1, 0, 0)
	var n1 := PuzzleSites.at(w, s, GAP.y + 2, 0, 6)
	w._edited(w.clear_fn.call(PuzzleSites._min(n0, n1), PuzzleSites._max(n0, n1)))


static func _lay_box(w, s: Dictionary, a: Vector3i, b: Vector3i, mat: int) -> void:
	var lo := PuzzleSites._min(a, b)
	var hi := PuzzleSites._max(a, b)
	s.made.append([lo, hi])
	w._edited(w.lay_fn.call(lo, hi, mat))


## The wheels on the walkway in front of the tanks, a gauge per vessel, the
## rule tablet.
static func _parts(w, s: Dictionary) -> void:
	var f := int(s.facing)
	var back := PuzzleSites.SIDES.find(-PuzzleSites.SIDES[f])
	# Wheel k at stud u on the walkway, facing it (the player in front);
	# the gauges in a row nearer the tanks.
	for k in PUMP + 1:
		var r := _foot(w, s, int(WHEEL_U[k]), WHEEL_V)
		PuzzleSites._put(w, s, PuzzleSlide.anchor(w, r[0], r[1], back), &"sluice_wheel", back, 0, {"n": k})
	for v in 4:
		var r := _foot(w, s, int(GAUGE_U[v]), GAUGE_V)
		PuzzleSites._put(w, s, PuzzleSlide.anchor(w, r[0], r[1], back), &"water_gauge", back, 0, {"k": v})
	var t0 := PuzzleSites.at(w, s, GAP.y + 1, 0, 0)
	var t1 := PuzzleSites.at(w, s, GAP.y + 2, 0, 0)
	PuzzleSites._put(w, s, PuzzleSlide.anchor(w, PuzzleSites._min(t0, t1), PuzzleSites._max(t0, t1), back), &"clue_tile", back, 0,
			{"text": "WATER LEVELS.\nA WHEEL'S TURN RUNS ITS SLUICE\nTILL THE WATER STOPS.\nBRING THE WATER TO THE GOLD."})


## The 2 x 2 studs from (u, v) on the floor: [lo, hi].
static func _foot(w, s: Dictionary, u: int, v: int) -> Array:
	var a := PuzzleSites.at(w, s, u, v)
	var b := PuzzleSites.at(w, s, u + 1, v + 1)
	return [PuzzleSites._min(a, b), PuzzleSites._max(a, b)]


# --- the water --------------------------------------------------------------------

static func _fluid(w, op: String, cell: Vector3i, tiles: int) -> void:
	if fluid_fn.is_valid():
		fluid_fn.call(op, cell, tiles)
	elif w.host != null:
		if op == "place":
			BrickFluid.place(cell, BrickFluid.WATER, BrickFluid.STILL, tiles)
		else:
			BrickFluid.remove(cell, tiles)


## The water cells (x, course, z) of vessel `v`'s footprint at `course`.
static func _cells(w, s: Dictionary, v: int, course: int) -> Array:
	var ib := inner(w, s, v)
	var out := []
	for x in range(int(ib[0].x), int(ib[1].x) + 1):
		for z in range(int(ib[0].z), int(ib[1].z) + 1):
			out.append(Vector3i(x, course, z))
	return out


## Every vessel laid as the model says (what was there taken first).
static func _fill_water(w, s: Dictionary) -> void:
	drain(w, s)
	var b := base(s)
	for v in 4:
		var tiles := 3 * int(s.data.depth[v])
		for k in int(CAP[v]):
			var n := clampi(tiles - 3 * k, 0, 3)
			if n <= 0:
				break
			for c in _cells(w, s, v, b + int(FLOOR[v]) + k):
				_fluid(w, "place", c, n)


## The water of every vessel taken (the site laid anew, taken away, or the
## wrench's next kind: by then the kind has changed, so it goes by the data).
static func drain(w, s: Dictionary) -> void:
	var data: Dictionary = s.get("data", {})
	if not data.has("depth") or not data.has("sluices"):
		return
	var b := base(s)
	for v in 4:
		for k in int(CAP[v]) + 1:
			for c in _cells(w, s, v, b + int(FLOOR[v]) + k):
				_fluid(w, "remove", c, -1)


## The tanks' insides while unsolved (no block laid in one, no bucket).
static func water_boxes(s: Dictionary) -> Array:
	var out := []
	for e in (s.get("data", {}) as Dictionary).get("water", []):
		out.append([PuzzleSites._vi(e[0]), PuzzleSites._vi(e[1])])
	return out


# --- the wheels and the runs -----------------------------------------------------

## RMB on a wheel: its sluice runs (or the pump lifts) unless water is already
## running here or nothing would move.
static func use(w, c: Vector3i, d: Dictionary, how: String) -> bool:
	if how == "turn":
		return false
	var s := PuzzleSites.site_of(w, c)
	if s.is_empty() or not s.data.has("depth"):
		PuzzleSites.say(w, "[the wheel turns -- it works no sluice]")
		return true
	if bool(s.solved):
		PuzzleSites.say(w, "[the wheel is locked -- the water is set]")
		return false
	return turn(w, s, int(d.get("n", 0)))


## Wheel `k` of site `s` turned. True if water moves.
static func turn(w, s: Dictionary, k: int) -> bool:
	if not (s.data.get("run", {}) as Dictionary).is_empty():
		PuzzleSites.say(w, "[the water is still running]")
		return false
	var d: Array = s.data.depth
	var after := move(d, s.data.sluices, k)
	if after.is_empty():
		PuzzleSites.say(w, "[the wheel turns -- nothing moves]" if k != PUMP else "[the pump wheel turns -- nothing to lift]")
		return false
	var from := -1
	var to := -1
	for v in 4:
		if int(after[v]) < int(d[v]):
			from = v
		elif int(after[v]) > int(d[v]):
			to = v
	s.data.run = {"from": from, "to": to, "tiles": 3 * absi(int(after[to]) - int(d[to])), "done": 0, "t": 0, "after": after}
	s.moved = true
	PuzzleSites.say(w, "[a sluice opens -- water rushes from %s to %s]" % [NAMES[from], NAMES[to]] if k != PUMP
			else "[the pump clanks -- water lifts from the CISTERN to HIGH]")
	w._logic_dirty = true
	return true


## Each tick of a water-levels site: a run moves its next tile every
## RUN_TICKS; at its end the model takes the new depths and the site checks.
static func tend(w, s: Dictionary) -> void:
	var r: Dictionary = s.data.get("run", {})
	if r.is_empty():
		return
	r.t = int(r.t) + 1
	if int(r.t) % RUN_TICKS != 0:
		return
	var b := base(s)
	var from := int(r.from)
	var to := int(r.to)
	var have_from := 3 * int(s.data.depth[from]) - int(r.done)
	var have_to := 3 * int(s.data.depth[to]) + int(r.done)
	var top_course := b + int(FLOOR[from]) + floori((have_from - 1) / 3.0)
	var next_course := b + int(FLOOR[to]) + floori(have_to / 3.0)
	for c in _cells(w, s, from, top_course):
		_fluid(w, "remove", c, 1)
	for c in _cells(w, s, to, next_course):
		_fluid(w, "place", c, 1)
	r.done = int(r.done) + 1
	if int(r.done) >= int(r.tiles):
		s.data.depth = (r.after as Array).duplicate()
		s.data.run = {}
		s.dirty = true
		PuzzleSites.say(w, "[the sluice thuds shut]")
		for c in s.devs:
			if w.devices.has(c) and w.devices[c].item == &"water_gauge":
				w._show_device(c)


## Is water running in any site (the wiring keeps ticking)?
static func running(w) -> bool:
	for id in w.sites:
		var s: Dictionary = w.sites[id]
		if is_kind(str(s.kind)) and not (s.data.get("run", {}) as Dictionary).is_empty():
			return true
	return false


static func check(_w, s: Dictionary) -> bool:
	if not s.data.has("depth") or not (s.data.get("run", {}) as Dictionary).is_empty():
		return false
	return at_goal(s.data.depth, goal_of(s))


## The answer: the wheels to turn in order (0..3 the sluices, 4 the pump).
static func solution(s: Dictionary) -> Array:
	return (s.data.get("solution", []) as Array).duplicate()


# --- the look --------------------------------------------------------------------

## The wheel's name: which vessels it joins.
static func wheel_name(s: Dictionary, k: int) -> String:
	if k == PUMP:
		return "PUMP\nCISTERN > HIGH"
	if s.is_empty() or not s.data.has("sluices"):
		return "SLUICE"
	var sl: Array = s.data.sluices[k]
	return "%s - %s\nsill %d" % [NAMES[int(sl[0])], NAMES[int(sl[1])], int(sl[2]) - int(FLOOR[LOW])]


static func readout(w, c: Vector3i, d: Dictionary) -> Array[String]:
	var s := PuzzleSites.site_of(w, c)
	var out: Array[String] = []
	if d.item == &"sluice_wheel":
		out.append(wheel_name(s, int(d.get("n", 0))).replace("\n", ", "))
		out.append("RMB: runs till the water stops (the tops level, down to the sill, or full)")
	else:
		out.append(_gauge_text(s, int(d.get("k", 0))).replace("\n", ", "))
	if not s.is_empty() and s.data.has("moves"):
		out.append("%d moves" % int(s.data.moves))
	return out


static func _gauge_text(s: Dictionary, v: int) -> String:
	if s.is_empty() or not s.data.has("depth"):
		return NAMES[v]
	var t := "%s\n%d of %d" % [NAMES[v], int(s.data.depth[v]), int(CAP[v])]
	var goal := goal_of(s)
	if goal.has(v):
		t += "\nGOLD %d" % int(goal[v])
	return t


## A wheel: a stone post, a spoked iron wheel on its front, a plate with its
## name. A gauge: a stone tablet whose numbers are set by `show`.
static func build(w, root: Node3D, turner: Node3D, item: StringName, box: AABB) -> void:
	var stud: float = w._stud
	var stone = w._mat(PuzzleSites.TEMPLE.darkened(0.1), 0.8)
	if item == &"sluice_wheel":
		w._add_box(root, Vector3(box.size.x * 0.5, box.size.y * 0.8, box.size.z * 0.5), Vector3(0, box.size.y * 0.4, 0), stone)
		var iron = w._mat(Color(0.25, 0.26, 0.28), 0.45)
		var hub := Node3D.new()
		hub.name = "Wheel"
		hub.position = Vector3(stud * 0.55, box.size.y * 0.65, 0)
		turner.add_child(hub)
		var rim := TorusMesh.new()
		rim.inner_radius = stud * 0.62
		rim.outer_radius = stud * 0.75
		var mi := MeshInstance3D.new()
		mi.mesh = rim
		mi.material_override = iron
		mi.rotation.z = PI * 0.5
		hub.add_child(mi)
		for a in 3:
			var spoke: MeshInstance3D = w._add_box(hub, Vector3(stud * 0.1, stud * 1.3, stud * 0.1), Vector3.ZERO, iron)
			spoke.rotation.x = PI * a / 3.0
	else:
		w._add_box(turner, Vector3(stud * 0.5, box.size.y * 0.97, stud * 1.9), Vector3(-stud * 0.2, box.size.y * 0.485, 0), stone)
	var lab := Label3D.new()
	lab.name = "Text"
	lab.font_size = 40 if item == &"sluice_wheel" else 48
	lab.pixel_size = 0.0028
	lab.outline_size = 6
	lab.modulate = Color(0.96, 0.93, 0.82)
	lab.position = Vector3(stud * 0.07 if item == &"water_gauge" else stud * 0.52, box.size.y * (0.6 if item == &"water_gauge" else 0.25), 0)
	lab.rotation.y = PI * 0.5
	turner.add_child(lab)


static func show(w, d: Dictionary, node: Node3D) -> void:
	var lab := node.get_node_or_null("Turn/Text") as Label3D
	if lab == null:
		return
	var s: Dictionary = w.sites.get(int(d.get("site", -1)), {})
	lab.text = wheel_name(s, int(d.get("n", 0))) if d.item == &"sluice_wheel" else _gauge_text(s, int(d.get("k", 0)))
