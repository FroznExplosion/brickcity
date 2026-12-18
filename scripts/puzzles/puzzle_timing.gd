class_name PuzzleTiming
extends RefCounted
## TIMING LOCKS (Docs/MinePuzzles.md 21.9; the user, 2026-12-18: both, as
## two kinds). Laid with the wiring's own parts.
##
##   timing_run    BEAT THE TIMER, a room (36 studs: the builder's RMB reaches
##                 6 m, so a 20-stud site could be played from one spot). A
##                 start button by the entrance runs a timer brick, its
##                 seconds over it; levers stand round the room, low walls to
##                 hurdle between them at difficulty 1 and 2. Throw every
##                 lever before the timer reaches 0: then it stops and the
##                 site is solved. At 0 the levers fall back off; pressing the
##                 button again starts afresh (the levers off again). The
##                 seconds are the walk round them (the best order) at a
##                 walk, a second a lever and a hurdle, and two to start;
##                 twice that with the slower setting (2.7).
##   timing_pulse  MEET THE PULSE, a 20-stud site. Two buttons (three at
##                 difficulty 2), each feeding a pulse gate and a chain of
##                 four delay gates up to one AND gate, a lamp beside every
##                 link of the chains (the pulse is seen running up them), a
##                 lamp on the AND. The chains hold a pulse back by different
##                 times: press the buttons so their pulses meet at the AND
##                 (within the pulse's length, PULSE ticks; twice that with
##                 the slower setting).
##
## The checks read the model (the timer's count and the levers; the buttons'
## presses and the chains' delays), not a lamp: a player's wire into a chain
## does not cheat it. The timer, the delays and the pulse gates are HELD: RMB
## does not change their settings while the site is sealed (MineWiring).
##
## Reaches the world only through `w` (MinePuzzles.md 11).

const KINDS := ["timing_run", "timing_pulse"]
## The room's walls, plates (four bricks).
const TALL := 12
## The entrance, studs across the near wall.
const ENTRANCE := Vector2i(16, 19)
## The run's sums: a walk (Pawn.WALK_SPEED, m/s), seconds a lever, a hurdle,
## the start.
const WALK_MPS := 2.8
const PER_LEVER := 1.0
const PER_HURDLE := 1.0
const START_S := 2.0
## A hurdle: a low wall two bricks tall (the pawn jumps 0.89 m).
const HURDLE := 6
## Meet the pulse: each chain's delays, each 1..DELAY_MAX ticks; a pulse's
## ticks (the wiring's pulse lengths: 5, and 10 slower).
const DELAYS := 4
const DELAY_MAX := 10
const PULSE := 5
const PULSE_SLOW := 10
## Columns of the chains (studs across the 20-stud site), A, B, C.
const COLS := [3, 16, 10]
const AND_V := 15
const LETTERS := "ABC"


static func is_kind(kind: String) -> bool:
	return KINDS.has(kind)


static func slow() -> bool:
	return PuzzlePlates.slow


# --- beat the timer -----------------------------------------------------------------

static func _make_run(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var dif := clampi(int(s.difficulty), 0, 2)
	var k: int = [3, 4, 5][dif]
	PuzzleSites.room_shell(w, s, -PuzzleSites.COURSE, TALL, ENTRANCE.x, ENTRANCE.y)
	var start := Vector2i(17, 3)
	# The levers' spots: far from the start and from each other.
	var spots: Array = []
	for attempt in 200:
		spots = []
		var cands: Array = []
		for v in range(9, 33, 3):
			for u in range(4, 32, 3):
				cands.append(Vector2i(u, v))
		PuzzleSites._shuffle(cands, rng)
		for c in cands:
			if spots.size() >= k:
				break
			if (c - start).length() < 10.0:
				continue
			if spots.any(func(o): return (c - o).length() < 12.0):
				continue
			spots.append(c)
		if spots.size() == k:
			break
	# Hurdles: low walls across the room between the start and the levers.
	var hurdles: Array = []
	for i in dif:
		var v := 8 + i * 12
		var u0 := rng.randi_range(4, 12)
		var u1 := rng.randi_range(22, 31)
		hurdles.append([u0, v, u1])
		var a := PuzzleSites.at(w, s, u0, v, 0)
		var b := PuzzleSites.at(w, s, u1, v, HURDLE - 1)
		w._edited(w.lay_fn.call(PuzzleSites._min(a, b), PuzzleSites._max(a, b), PuzzleSites.temple_material()))
		s.made.append([PuzzleSites._min(a, b), PuzzleSites._max(a, b)])
	var secs := run_seconds(spots, start, hurdles.size(), w._stud)
	var f := int(s.facing)
	var back := PuzzleSites.SIDES.find(-PuzzleSites.SIDES[f])
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, start.x, start.y), &"button", 0, 0, {"k": -1})
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, start.x, start.y + 1), &"timer_brick", f, 0, {"secs": secs, "held": true})
	var cc: Vector3i = PuzzleSites.at(w, s, start.x, start.y + 2)
	var laid: Array = []
	if w.place_cable(cc, true):
		laid.append(PuzzleSites._v(cc))
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, start.x, start.y + 3), &"lamp", 0, 0, {"k": -2})
	for i in spots.size():
		PuzzleSites._put(w, s, PuzzleSites.at(w, s, spots[i].x, spots[i].y), &"lever", 0, 0, {"k": i})
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, 13, 3), &"clue_tile", back, 0, {"text":
			"PRESS THE BUTTON, THEN THROW\nALL %d LEVERS IN %d SECONDS.\nAT 0 THEY FALL BACK." % [k, secs]})
	s.data = {"k": k, "secs": secs, "run": false, "won": false, "spots": spots.map(func(p): return [p.x, p.y]),
			"hurdles": hurdles, "cables": laid}


## The run's seconds: the shortest walk from the start round every spot
## (studs, `stud` metres each), at WALK_MPS, plus a second a lever and a
## hurdle, and START_S; twice that with the slower setting.
static func run_seconds(spots: Array, start: Vector2i, hurdles: int, stud: float) -> int:
	var best := INF
	for order in _orders(spots.size()):
		var at := Vector2(start)
		var d := 0.0
		for i in order:
			d += at.distance_to(Vector2(spots[i]))
			at = Vector2(spots[i])
		best = minf(best, d)
	var t := best * stud / WALK_MPS + PER_LEVER * spots.size() + PER_HURDLE * hurdles + START_S
	return ceili(t * (2.0 if slow() else 1.0))


static func _orders(n: int) -> Array:
	if n <= 1:
		return [range(n)]
	var out: Array = []
	for rest in _orders(n - 1):
		for at in n:
			var o: Array = (rest as Array).duplicate()
			o.insert(at, n - 1)
			out.append(o)
	return out


static func _tend_run(w, s: Dictionary) -> void:
	var t := part_of(w, s, &"timer_brick", -99)
	if not w.devices.has(t):
		return
	var d: Dictionary = w.devices[t]
	var left := int(d.get("left", 0))
	if left > 0 and not bool(s.data.run):
		s.data.run = true
		s.moved = true
		_levers_off(w, s)
		PuzzleSites.say(w, "[tick, tick -- %d seconds]" % int(s.data.secs))
	elif left == 0 and bool(s.data.run):
		s.data.run = false
		if not bool(s.data.won):
			_levers_off(w, s)
			PuzzleSites.say(w, "[a bell -- time is up; the levers fall back]")
			PuzzleSites.wrong(w, s)
	if bool(s.data.run) and _levers_all(w, s):
		s.data.won = true
		s.data.run = false
		d["left"] = 0
		w._show_device(t)
		s.dirty = true


static func _levers_off(w, s: Dictionary) -> void:
	for c in s.devs:
		if w.devices.has(c) and w.devices[c].item == &"lever" and bool(w.devices[c].on):
			w.devices[c].on = false
			w.devices[c].out = 0
			w._show_device(c)
			w._logic_dirty = true


static func _levers_all(w, s: Dictionary) -> bool:
	var n := 0
	for c in s.devs:
		if w.devices.has(c) and w.devices[c].item == &"lever":
			if not bool(w.devices[c].on):
				return false
			n += 1
	return n == int(s.data.k)


# --- meet the pulse -------------------------------------------------------------------

static func _make_pulse(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var dif := clampi(int(s.difficulty), 0, 2)
	var m := 3 if dif >= 2 else 2
	var delays: Array = []
	for attempt in 400:
		delays = []
		var sums: Array = []
		for i in m:
			var ch: Array = []
			for j in DELAYS:
				ch.append(rng.randi_range(1, DELAY_MAX))
			delays.append(ch)
			sums.append(ch.reduce(func(a, b): return a + b, 0))
		var ok := true
		for i in m:
			for j in range(i + 1, m):
				var gap := absi(int(sums[i]) - int(sums[j]))
				if gap < [8, 10, 6][dif] or gap > 30:
					ok = false
		if ok:
			break
	var pulse := PULSE_SLOW if slow() else PULSE
	var f := int(s.facing)
	var back := PuzzleSites.SIDES.find(-PuzzleSites.SIDES[f])
	var cables: Array = []
	for i in m:
		var u: int = COLS[i]
		var side := 1 if i == 1 else -1   # the lamps' side of the chain
		PuzzleSites._put(w, s, PuzzleSites.at(w, s, u, 2), &"button", 0, 0, {"k": i})
		PuzzleSites._put(w, s, PuzzleSites.at(w, s, u, 0), &"clue_tile", back, 0, {"text": LETTERS[i]})
		PuzzleSites._put(w, s, PuzzleSites.at(w, s, u, 3), &"pulse", f, pulse, {"k": 100 + i, "held": true})
		for j in DELAYS:
			PuzzleSites._put(w, s, PuzzleSites.at(w, s, u, 5 + 2 * j), &"delay", f, int(delays[i][j]),
					{"k": 200 + i * 10 + j, "held": true})
		for v in [4, 6, 8, 10, 12]:
			cables.append(Vector2i(u, v))
			PuzzleSites._put(w, s, PuzzleSites.at(w, s, u + side, v), &"lamp", 0, 0, {"k": 300 + i * 10 + v})
		var top := AND_V if i < 2 else AND_V - 1
		for v in range(13, top + 1):
			cables.append(Vector2i(u, v))
		if i < 2:
			var step := 1 if u < 10 else -1
			var x := u + step
			while x != 10:
				cables.append(Vector2i(x, AND_V))
				x += step
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, 10, AND_V), &"and_gate", f, 0, {"k": 400})
	cables.append(Vector2i(10, AND_V + 1))
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, 10, AND_V + 2), &"lamp", 0, 0, {"k": 401})
	var laid: Array = []
	for q in cables:
		var cc: Vector3i = PuzzleSites.at(w, s, q.x, q.y)
		if w.place_cable(cc, true):
			laid.append(PuzzleSites._v(cc))
	var sums2: Array = delays.map(func(ch): return (ch as Array).reduce(func(a, b): return a + b, 0))
	s.data = {"m": m, "delays": delays, "sums": sums2, "pulse": pulse, "press": [], "prev": [], "at": -1,
			"won": false, "cables": laid}
	for i in m:
		s.data.press.append(-100000)
		s.data.prev.append(false)
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, 1, PuzzleSites.SIZE - 2), &"clue_tile", back, 0, {"text":
			"PRESS THE BUTTONS SO THEIR\nPULSES MEET AT THE BLUE GATE.\nEACH GREY DELAY HOLDS ONE BACK;\nTHE LAMPS SHOW IT RUN."})


static func _tend_pulse(w, s: Dictionary) -> void:
	var now: int = w.ticks
	var m := int(s.data.m)
	var pressed := false
	for i in m:
		var b := part_of(w, s, &"button", i)
		var on: bool = w.devices.has(b) and int(w.devices[b].out) > 0
		if on and not bool(s.data.prev[i]):
			s.data.press[i] = now
			pressed = true
		s.data.prev[i] = on
	if pressed:
		s.moved = true
		var lo := 1 << 30
		var hi := -(1 << 30)
		for i in m:
			var a := int(s.data.press[i]) + int(s.data.sums[i])
			lo = mini(lo, a)
			hi = maxi(hi, a)
		s.data.at = hi if hi - lo < int(s.data.pulse) else -1
		# Every button pressed lately and still they missed: a wrong move.
		if int(s.data.at) < 0 and lo > now - 100:
			PuzzleSites.wrong(w, s)
	if int(s.data.at) >= 0 and now >= int(s.data.at):
		s.data.won = true
		s.data.at = -1
		s.dirty = true


## The ticks after the first press to press each button (the latest at 0).
static func pulse_plan(s: Dictionary) -> Array:
	var sums: Array = s.data.get("sums", [])
	var hi := 0
	for v in sums:
		hi = maxi(hi, int(v))
	return sums.map(func(v): return hi - int(v))


# --- the site ------------------------------------------------------------------------

static func make(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	if str(s.kind) == "timing_run":
		_make_run(w, s, rng)
	else:
		_make_pulse(w, s, rng)


static func tend(w, s: Dictionary) -> void:
	if not s.data.has("won"):
		return
	if str(s.kind) == "timing_run":
		_tend_run(w, s)
	else:
		_tend_pulse(w, s)


static func check(_w, s: Dictionary) -> bool:
	return bool(s.data.get("won", false))


## run: the levers' spots and the seconds; pulse: the ticks after the first
## press to press each button.
static func solution(s: Dictionary) -> Array:
	if str(s.kind) == "timing_run":
		return [s.data.get("spots", []), int(s.data.get("secs", 0))]
	return pulse_plan(s)


static func part_of(w, s: Dictionary, item: StringName, k: int) -> Vector3i:
	for c in s.devs:
		if w.devices.has(c) and w.devices[c].item == item and (k == -99 or int(w.devices[c].get("k", -98)) == k):
			return c
	return Vector3i(1 << 30, 0, 0)
