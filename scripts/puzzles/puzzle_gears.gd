class_name PuzzleGears
extends RefCounted
## THE GEAR LOCK (Docs/MineKinetics.md 6 K4, 10): make the last shaft turn at
## exactly the speed the tablet asks, with the site's own cogs. Laid with the
## kinetics' parts (Kinetics), turned by them for real.
##
##   columns  N upright columns (SIZES: 3 / 5 / 6 by difficulty) in a zigzag: each a
##            diagonal from the one before, so a LARGE COG on one meshes with
##            a COG on the next at the same height (the cog twice as fast),
##            and nothing else does (two cogs a diagonal apart, two large
##            ones, a shaft: no mesh). Each column is a part on the floor
##            (the MOTOR under the first, the SPEEDOMETER under the last, a
##            shaft under the rest) and two PEGS over it, a lower and an upper
##            layer, all one axle.
##   pegs     sockets on the kinetics' parts (`slot`): RMB turns a peg from a
##            shaft to a cog to a large cog (PuzzleSites.relay_item). At
##            difficulty 2 two of them are fixed, from an answer.
##   motor    sealed, its speed held, powered by a held lever beside it;
##            shift + RMB turns its WAY ROUND (K6, MineKinetics.md 12).
##   goal     the speedometer's shaft at T rpm (the motor's times 2^e) and
##            the WAY the tablet names (clockwise or anticlockwise seen from
##            above), held a second. Every gap is one mesh and turns the next
##            column the other way, so the last column turns the motor's way
##            when N is odd and against it when N is even: the player works
##            out which way the motor must go. A number display beside it shows the meter's level;
##            its own readout gives the rpm. Between two columns the gear on
##            each layer that meshes passes the turn on (x2 large to cog,
##            x1/2 cog to large); two layers meshing different ways JAM the
##            train, none leaves the rest standing.
##   check    the site's own model of the pegs (never the meter: a player's
##            own cogs do not cheat it), which the real kinetics match
##            (kinetic_probe / puzzle_probe check it).
##   generate a target the pegs can reach (every setting counted, 9^N),
##            never the motor's own speed; all pegs start as shafts.
##
## Reaches the world only through `w` (MinePuzzles.md 11).

const KINDS := ["gear_lock"]
const STATES := [&"shaft", &"cog", &"large_cog"]
const HOLD := 10
## Motor speeds (Kinetics.MOTOR_RPM); the target stays within these rpm.
const T_MIN := 8
const T_MAX := 256
## Where the train stands: the middle of the site, the meter's column nearest.
const V0 := 9
const CLUE_V := 15
## By difficulty: columns, and how many doublings (or halvings) the target is
## from the motor. A column driven on one layer drives on the other, so no
## more than two doublings run in a row: 2 columns a doubling, give or take.
const SIZES := [[3, 2], [5, 2], [6, 3]]


static func is_kind(kind: String) -> bool:
	return KINDS.has(kind)


static func is_peg(d: Dictionary) -> bool:
	return bool(d.get("slot", false)) and Kinetics.is_kinetic(d.item)


# --- the model ---------------------------------------------------------------------
# A setting: 2N states (column i's layer L at i * 2 + L), 0 shaft, 1 cog, 2 large.

## The ratio a layer gives across the gap after column i (the next column's
## speed over this one's), or 0.0: no mesh.
static func layer_ratio(a: int, b: int) -> float:
	if a == 2 and b == 1:
		return -2.0
	if a == 1 and b == 2:
		return -0.5
	return 0.0


## The last column's speed (signed) for a motor of `m` rpm (signed; 0:
## unjoined or jammed).
static func out_rpm(st: Array, n: int, m: float) -> float:
	var s := m
	for i in n - 1:
		var r := 0.0
		for l in 2:
			var q := layer_ratio(int(st[i * 2 + l]), int(st[(i + 1) * 2 + l]))
			if q == 0.0:
				continue
			if r != 0.0 and absf(r - q) > 1e-6:
				return 0.0   # jammed: two layers mesh two ways
			r = q
		if r == 0.0:
			return 0.0
		s *= r
	return s


## Every setting (fixed: {k: state}) that turns the last column at |t| rpm.
static func answers(n: int, m: float, t: float, fixed := {}) -> Array:
	var out: Array = []
	_dfs([], n, m, t, fixed, out)
	return out


## Column by column; a gap that meshes nothing, or jams, cuts the branch.
static func _dfs(st: Array, n: int, s: float, t: float, fixed: Dictionary, out: Array) -> void:
	var i := st.size() >> 1
	if i == n:
		if absf(absf(s) - t) < 0.01:
			out.append(st.duplicate())
		return
	for a in 3:
		if fixed.has(i * 2) and int(fixed[i * 2]) != a:
			continue
		for b in 3:
			if fixed.has(i * 2 + 1) and int(fixed[i * 2 + 1]) != b:
				continue
			var s2 := s
			if i > 0:
				var r := 0.0
				var jam := false
				for l in 2:
					var q := layer_ratio(int(st[(i - 1) * 2 + l]), [a, b][l])
					if q == 0.0:
						continue
					if r != 0.0 and absf(r - q) > 1e-6:
						jam = true
					r = q
				if jam or r == 0.0:
					continue
				s2 = s * r
			st.append(a)
			st.append(b)
			_dfs(st, n, s2, t, fixed, out)
			st.resize(st.size() - 2)


# --- the site ------------------------------------------------------------------------

static func _col(n: int, i: int) -> Vector2i:
	@warning_ignore("integer_division")
	var u0 := 10 - n / 2
	return Vector2i(u0 + i, V0 + posmod(n - 1 - i, 2))


## The lock worked out, {} if there is none (any thread: PuzzleSites.prepare).
static func deal(_kind: String, _sd: int, difficulty: int, rng: RandomNumberGenerator) -> Dictionary:
	var dif := clampi(difficulty, 0, 2)
	var n: int = SIZES[dif][0]
	var e: int = SIZES[dif][1]
	if rng.randf() < 0.5:
		e = -e
	var ms: Array = []
	for mi in Kinetics.MOTOR_RPM.size():
		var t0 := float(Kinetics.MOTOR_RPM[mi]) * pow(2.0, e)
		if t0 >= T_MIN and t0 <= T_MAX:
			ms.append(mi)
	var mi: int = ms[rng.randi_range(0, ms.size() - 1)]
	var m := float(Kinetics.MOTOR_RPM[mi])
	var t := m * pow(2.0, e)
	var found := answers(n, m, t)
	while found.is_empty() and absi(e) > 1:
		e -= signi(e)   # never: SIZES are all reachable (puzzle_probe)
		t = m * pow(2.0, e)
		found = answers(n, m, t)
	if found.is_empty():
		push_warning("PuzzleGears: no answer for %d columns, 2^%d" % [n, e])
		return {}
	var fixed := {}
	if dif >= 2:
		# Two pegs fixed from one answer (a gear or a large one, never a shaft).
		var pick: Array = found[rng.randi_range(0, found.size() - 1)]
		var ks: Array = []
		for k in n * 2:
			if int(pick[k]) != 0:
				ks.append(k)
		PuzzleSites._shuffle(ks, rng)
		for k in ks.slice(0, 2):
			fixed[int(k)] = int(pick[k])
		found = answers(n, m, t, fixed)
	# The answer kept (the probes' and the gate's): the fewest gears.
	var best: Array = found[0]
	for st in found:
		if _gears_in(st) < _gears_in(best):
			best = st
	return {"n": n, "mi": mi, "m": m, "t": t, "fixed": fixed, "best": best, "found": found.size(), "e": e}


static func make(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var d := PuzzleSites.dealt(s, rng, deal)
	if d.is_empty():
		return
	var n: int = d.n
	var mi: int = d.mi
	var m: float = d.m
	var t: float = d.t
	var fixed: Dictionary = d.fixed
	var best: Array = d.best
	# The way round (K6): the tablet's (+1 anticlockwise from above, the
	# kinetics' + about up), and the motor's to start (half the time wrong).
	var way := 1 if rng.randf() < 0.5 else -1
	var mdir := 1 if rng.randf() < 0.5 else -1
	var need := way * (1 if n % 2 == 1 else -1)
	var f := int(s.facing)
	var back_f := PuzzleSites.SIDES.find(-PuzzleSites.SIDES[f])
	var cells: Array = []
	for i in n:
		var p := _col(n, i)
		var base: Vector3i = PuzzleSites.at(w, s, p.x, p.y)
		var under: StringName = &"motor" if i == 0 else (&"speedometer" if i == n - 1 else &"shaft")
		PuzzleSites._put(w, s, base, under, Kinetics.FACE_UP, mi if i == 0 else 0, {"held": true, "dir": mdir} if i == 0 else {})
		for l in 2:
			var k := i * 2 + l
			var st := int(fixed.get(k, 0))
			var c := base + Vector3i(0, 3 * (l + 1), 0)
			var extra := {"k": k}
			if not fixed.has(k):
				extra["slot"] = true
			PuzzleSites._put(w, s, c, STATES[st], Kinetics.FACE_UP, 0, extra)
			cells.append(PuzzleSites._v(c))
	var p0 := _col(n, 0)
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, p0.x - 1, p0.y), &"lever", 0, 0, {"held": true, "on": true})
	var pl := _col(n, n - 1)
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, pl.x, pl.y - 1), &"number_display", back_f, 0, {})
	s.data = {"n": n, "m": int(m), "t": int(t), "e": int(d.e), "fixed": fixed.keys(), "cells": cells,
			"answer": best, "answers": int(d.found), "held": 0, "way": way, "need": need}
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, 9, CLUE_V), &"clue_tile", back_f, 0, {"text":
			"TURN THE LAST SHAFT AT %d RPM, %s SEEN FROM ABOVE.\nTHE MOTOR GIVES %d (SHIFT + RMB: ITS WAY ROUND).\nRMB A PEG: SHAFT, COG, LARGE COG.\nA LARGE COG TURNS A COG A DIAGONAL AWAY\nTWICE AS FAST, THE OTHER WAY. TWO THAT DISAGREE JAM." % [
			int(t), way_name(way), int(m)]})


## +1 (anticlockwise seen from above: + about up) or -1, in words.
static func way_name(way: int) -> String:
	return "ANTICLOCKWISE" if way > 0 else "CLOCKWISE"


static func _gears_in(st: Array) -> int:
	return st.filter(func(v): return int(v) != 0).size()


## The pegs' states now, from the parts at the site's cells.
static func states_now(w, s: Dictionary) -> Array:
	var out: Array = []
	for a in s.data.get("cells", []):
		var c := PuzzleSites._vi(a)
		out.append(STATES.find(w.devices[c].item) if w.devices.has(c) else 0)
	return out


static func meter_of(w, s: Dictionary) -> Vector3i:
	var n := int(s.data.get("n", 0))
	if n == 0:
		return Vector3i.ZERO
	var p := _col(n, n - 1)
	return PuzzleSites.at(w, s, p.x, p.y)


## The motor's way round now (+1 / -1).
static func motor_dir(w, s: Dictionary) -> int:
	var n := int(s.data.get("n", 0))
	if n == 0:
		return 1
	var p := _col(n, 0)
	var c: Vector3i = PuzzleSites.at(w, s, p.x, p.y)
	return int(w.devices[c].get("dir", 1)) if w.devices.has(c) else 1


static func motor_of(w, s: Dictionary) -> Vector3i:
	var p := _col(int(s.data.get("n", 1)), 0)
	return PuzzleSites.at(w, s, p.x, p.y)


static func met(w, s: Dictionary) -> bool:
	if not s.data.has("cells"):
		return false
	var r := out_rpm(states_now(w, s), int(s.data.n), float(s.data.m) * motor_dir(w, s))
	# The speed and (K6) the way round; a site laid before K6 has no way.
	return absf(r - float(s.data.t) * float(s.data.get("way", signf(r) if r != 0.0 else 1.0))) < 0.01


static func tend(w, s: Dictionary) -> void:
	if not s.data.has("cells"):
		return
	s.data.held = int(s.data.get("held", 0)) + 1 if met(w, s) else 0
	if int(s.data.held) >= HOLD:
		s.dirty = true


static func check(_w, s: Dictionary) -> bool:
	return int(s.data.get("held", 0)) >= HOLD


## RMB on a peg: the next part (shift: the one before).
static func cycle(w, c: Vector3i, d: Dictionary, how: String) -> bool:
	var i := STATES.find(d.item)
	var next: StringName = STATES[posmod(i + (-1 if how == "use2" else 1), STATES.size())]
	var nc := PuzzleSites.relay_item(w, c, next)
	PuzzleSites.say(w, "[clunk] the peg is now %s" % ["a shaft", "a cog", "a large cog"][STATES.find(next)])
	PuzzleSites.touched(w, nc)
	return true


## The pegs to set: [[k, item], ...] (the ones not a shaft), and first
## [-1, dir] when the motor must be turned round (shift + RMB) to `dir`.
static func solution(s: Dictionary) -> Array:
	var out: Array = []
	if s.data.has("need"):
		out.append([-1, int(s.data.need)])
	var ans: Array = s.data.get("answer", [])
	var fixed: Array = s.data.get("fixed", [])
	for k in ans.size():
		if int(ans[k]) != 0 and not fixed.has(k):
			out.append([k, STATES[int(ans[k])]])
	return out
