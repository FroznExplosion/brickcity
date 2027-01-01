class_name PuzzleCompare
extends RefCounted
## WEIGH AND COMPARE (Docs/MinePuzzles.md 21.10; the user, 2026-12-18: both
## layouts). Weight plates, jugs (PuzzleWeights), and the wiring's
## comparators: the circuit is the clue. One kind, `weigh_compare`; its
## layout by the seed (even: chain, odd: balance).
##
##   chain    3 weight plates (4 at difficulty 2) in a row, an empty jug on
##            each, the wiring's number display in front of each showing its
##            weight. From each plate a wire runs up to comparators: one
##            between each two neighbours (on while the plate at its back is
##            at least as heavy as the one at its side), one or two alone
##            (on while their plate weighs at least the number over them),
##            some through a NOT. A lamp at the end of each. Fill the jugs
##            (water or sand by halves, PuzzleWeights) so every lamp lights,
##            and hold it a second. Generated: relations that a few fillings
##            meet (1 to a handful), none with every jug empty.
##   balance  1-3 pairs of plates side by side: on one a SEALED jug, its
##            weight hidden ("?"); on the other an empty jug of the player's
##            (or, once at most, nothing: you weigh 7). Two comparators per
##            pair, back to back: the lamp behind lights while the sealed
##            side is at least as heavy, the lamp in front while yours is.
##            Both lit: balanced. Balance every pair and hold it a second.
##
## The well and the sand heap are the weights site's (PuzzleWeights.supplies).
## The check reads the plates' weights (the wiring's own sensors) against the
## model, never a lamp. The comparators are HELD: RMB does not change their
## numbers while the site is sealed.
##
## Reaches the world only through `w` (MinePuzzles.md 11).

const KINDS := ["weigh_compare"]
## What a jug can weigh (PuzzleWeights.FILLINGS): empty, half / full water,
## half / full sand.
const WEIGHTS := [1, 5, 9, 8, 15]
const LAMP_V := 15
const HOLD := PuzzleWeights.HOLD


static func is_kind(kind: String) -> bool:
	return KINDS.has(kind)


static func layout_of(sd: int) -> String:
	return "balance" if posmod(sd, 2) == 1 else "chain"


## A filling for a weight: [stuff, halves].
static func filling(weight: int) -> Array:
	for f in PuzzleWeights.FILLINGS:
		if PuzzleWeights.jug_weight(str(f[0]), int(f[1])) == weight:
			return [str(f[0]), int(f[1])]
	return ["", 0]


# --- the model -------------------------------------------------------------------
# A relation: {"back": i, "side": j (-1: alone), "t": threshold, "not": bool,
# "x": its lamp's column}.

static func rel_on(r: Dictionary, ws: Array) -> bool:
	var b := int(ws[int(r.back)])
	var on := false
	if int(r.side) < 0:
		on = b >= int(r.t)
	else:
		on = b > 0 and b >= int(ws[int(r.side)])
	return on != bool(r["not"])


static func all_on(rels: Array, ws: Array) -> bool:
	for r in rels:
		if not rel_on(r, ws):
			return false
	return true


## Every assignment of WEIGHTS to n plates that lights every lamp.
static func answers(rels: Array, n: int) -> Array:
	var out: Array = []
	var total := int(pow(WEIGHTS.size(), n))
	for m in total:
		var ws: Array = []
		var x := m
		for i in n:
			ws.append(WEIGHTS[x % WEIGHTS.size()])
			@warning_ignore("integer_division")
			x = x / WEIGHTS.size()
		if all_on(rels, ws):
			out.append(ws)
	return out


# --- chain ---------------------------------------------------------------------

static func _cols(n: int) -> Array:
	return [4, 9, 14] if n == 3 else [2, 7, 12, 17]


## A chain worked out, {} if there is none or it is a balance (any thread:
## PuzzleSites.prepare).
static func deal(_kind: String, sd: int, difficulty: int, rng: RandomNumberGenerator) -> Dictionary:
	if layout_of(sd) == "balance":
		return {}
	var dif := clampi(difficulty, 0, 2)
	var n := 4 if dif >= 2 else 3
	var cap: int = [6, 3, 2][dif]
	var limits: int = [1, 1, 2][dif]
	var rels: Array = []
	var found: Array = []
	for attempt in 3000:
		rels = []
		for i in n - 1:
			var back := i if rng.randf() < 0.5 else i + 1
			rels.append({"back": back, "side": (i + 1) if back == i else i, "t": 0, "not": rng.randf() < 0.4})
		var on_plates := range(n)
		PuzzleSites._shuffle(on_plates, rng)
		for k in limits:
			rels.append({"back": int(on_plates[k]), "side": -1, "t": rng.randi_range(2, 15), "not": rng.randf() < 0.4})
		var empty: Array = []
		for i in n:
			empty.append(WEIGHTS[0])
		if all_on(rels, empty):
			continue
		found = answers(rels, n)
		if found.size() >= 1 and found.size() <= cap:
			break
		found = []
	if found.is_empty():
		push_warning("PuzzleCompare: no chain in 3000 tries")
		return {}
	return {"n": n, "rels": rels, "found": found}


static func _make_chain(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var d := PuzzleSites.dealt(s, rng, deal)
	if d.is_empty():
		return
	var n: int = d.n
	var rels: Array = d.rels
	var found: Array = d.found
	var cols := _cols(n)
	var f := int(s.facing)
	var back_f := PuzzleSites.SIDES.find(-PuzzleSites.SIDES[f])
	var cables: Array = []
	var limited := {}
	for r in rels:
		if int(r.side) < 0:
			limited[int(r.back)] = true
	for i in n:
		var u: int = cols[i]
		PuzzleSites._put(w, s, PuzzleSites.at(w, s, u, 2), &"weight_plate", 0, 0, {"k": i})
		PuzzleSites._put(w, s, PuzzleSites.at(w, s, u, 2) + Vector3i(0, 1, 0), &"jug", 0, 0, {"k": i, "stuff": "", "parts": 0})
		PuzzleSites._put(w, s, PuzzleSites.at(w, s, u, 1), &"number_display", back_f, 0, {"k": 10 + i})
		for v in range(3, (9 if limited.has(i) else 6) + 1):
			cables.append(Vector2i(u, v))
	var ri := 0
	for r in rels:
		var x := 0
		var r0 := 7
		if int(r.side) < 0:
			var u: int = cols[int(r.back)]
			x = u
			r0 = 11
			PuzzleSites._put(w, s, PuzzleSites.at(w, s, u, 10), &"comparator", f, int(r.t), {"k": 100 + ri, "held": true})
		else:
			var i := mini(int(r.back), int(r.side))
			var ui: int = cols[i]
			if int(r.back) == i:
				# Back on plate i: its wire across under it, plate i + 1's stub at its side.
				for u in range(ui + 1, ui + 4):
					cables.append(Vector2i(u, 5))
				cables.append(Vector2i(ui + 4, 6))
				x = ui + 3
			else:
				cables.append(Vector2i(ui + 1, 6))
				for u in range(ui + 2, ui + 5):
					cables.append(Vector2i(u, 5))
				x = ui + 2
			# Alone, a comparator reads its number; against a side it compares
			# with it (its number unused).
			PuzzleSites._put(w, s, PuzzleSites.at(w, s, x, 6), &"comparator", f, 8, {"k": 100 + ri, "held": true})
		r.x = x
		var v0 := r0
		if bool(r["not"]):
			cables.append(Vector2i(x, r0))
			PuzzleSites._put(w, s, PuzzleSites.at(w, s, x, r0 + 1), &"not_gate", f, 0, {"k": 200 + ri})
			v0 = r0 + 2
		for v in range(v0, LAMP_V):
			cables.append(Vector2i(x, v))
		PuzzleSites._put(w, s, PuzzleSites.at(w, s, x, LAMP_V), &"lamp", 0, 0, {"k": 300 + ri})
		ri += 1
	var laid: Array = []
	for q in cables:
		var cc: Vector3i = PuzzleSites.at(w, s, q.x, q.y)
		if w.place_cable(cc, true):
			laid.append(PuzzleSites._v(cc))
	s.data = {"layout": "chain", "n": n, "rels": rels, "answer": found[0], "answers": found.size(), "held": 0,
			"cables": laid, "wet": []}
	PuzzleWeights.supplies(w, s, Vector2i(0, 17), Vector2i(16, 17))
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, 8, 18), &"clue_tile", back_f, 0, {"text":
			"LIGHT EVERY LAMP AND HOLD IT.\nYELLOW: ON WHILE ITS BACK WEIGHS AT LEAST\nITS NUMBER, OR WHAT IS AT ITS SIDE.\nRED: NOT. A JUG HOLDS WATER OR SAND BY HALVES."})


# --- balance --------------------------------------------------------------------

static func _pair_cols(p: int) -> Array:
	return [[9], [5, 12], [3, 9, 15]][clampi(p - 1, 0, 2)]


static func _make_balance(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var dif := clampi(int(s.difficulty), 0, 2)
	var p := dif + 1
	var cols := _pair_cols(p)
	var f := int(s.facing)
	var back_f := PuzzleSites.SIDES.find(-PuzzleSites.SIDES[f])
	var pairs: Array = []
	var bare := rng.randi_range(0, p - 1) if rng.randf() < 0.4 else -1
	for j in p:
		var hidden: int = PuzzleWeights.WEIGHT_BODY if j == bare else [5, 9, 8, 15][rng.randi_range(0, 3)]
		pairs.append({"hidden": hidden, "bare": j == bare})
	var cables: Array = []
	for j in p:
		var u: int = cols[j]
		PuzzleSites._put(w, s, PuzzleSites.at(w, s, u, 2), &"weight_plate", 0, 0, {"k": j * 2})
		PuzzleSites._put(w, s, PuzzleSites.at(w, s, u, 2) + Vector3i(0, 1, 0), &"jug", 0, 0,
				{"k": j * 2, "w": int(pairs[j].hidden)})
		PuzzleSites._put(w, s, PuzzleSites.at(w, s, u + 1, 3), &"weight_plate", 0, 0, {"k": j * 2 + 1})
		if not bool(pairs[j].bare):
			PuzzleSites._put(w, s, PuzzleSites.at(w, s, u + 1, 3) + Vector3i(0, 1, 0), &"jug", 0, 0,
					{"k": j * 2 + 1, "stuff": "", "parts": 0})
		# Sealed side's comparator: its back on the sealed plate, its side on
		# yours; facing the far end, its lamp behind. Yours: back to back.
		PuzzleSites._put(w, s, PuzzleSites.at(w, s, u, 3), &"comparator", f, 8, {"k": 100 + j * 2, "held": true})
		cables.append(Vector2i(u, 4))
		PuzzleSites._put(w, s, PuzzleSites.at(w, s, u, 5), &"lamp", 0, 0, {"k": 300 + j * 2})
		PuzzleSites._put(w, s, PuzzleSites.at(w, s, u + 1, 2), &"comparator", back_f, 8, {"k": 101 + j * 2, "held": true})
		cables.append(Vector2i(u + 1, 1))
		PuzzleSites._put(w, s, PuzzleSites.at(w, s, u + 1, 0), &"lamp", 0, 0, {"k": 301 + j * 2})
		if bool(pairs[j].bare):
			PuzzleSites._put(w, s, PuzzleSites.at(w, s, u + 1, 7), &"clue_tile", back_f, 0, {"text": "NO JUG HERE"})
	var laid: Array = []
	for q in cables:
		var cc: Vector3i = PuzzleSites.at(w, s, q.x, q.y)
		if w.place_cable(cc, true):
			laid.append(PuzzleSites._v(cc))
	s.data = {"layout": "balance", "n": p * 2, "pairs": pairs, "held": 0, "cables": laid, "wet": []}
	PuzzleWeights.supplies(w, s, Vector2i(2, 15), Vector2i(15, 15))
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, 7, 18), &"clue_tile", back_f, 0, {"text":
			"BALANCE EVERY SEALED JUG.\nLAMP BEHIND IT: IT WEIGHS AT LEAST YOURS.\nLAMP IN FRONT: YOURS AT LEAST IT. BOTH: EVEN.\nYOU WEIGH %d." % PuzzleWeights.WEIGHT_BODY})


# --- the site ----------------------------------------------------------------------

static func make(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	if layout_of(int(s.seed)) == "balance":
		_make_balance(w, s, rng)
	else:
		_make_chain(w, s, rng)


static func plate_of(w, s: Dictionary, k: int) -> Vector3i:
	return PuzzleWeights._part(w, s, &"weight_plate", k)


static func jug_of(w, s: Dictionary, k: int) -> Vector3i:
	return PuzzleWeights._part(w, s, &"jug", k)


static func lamp_of(w, s: Dictionary, k: int) -> Vector3i:
	return PuzzleWeights._part(w, s, &"lamp", k)


## The plates' weights now (the wiring's sensors), by k.
static func weights_now(w, s: Dictionary) -> Array:
	var out: Array = []
	for k in int(s.data.get("n", 0)):
		var c := plate_of(w, s, k)
		out.append(int(w.devices[c].out) if w.devices.has(c) else 0)
	return out


static func met(w, s: Dictionary) -> bool:
	if not s.data.has("layout"):
		return false
	var ws := weights_now(w, s)
	if str(s.data.layout) == "chain":
		return all_on(s.data.rels, ws)
	for j in (s.data.pairs as Array).size():
		if int(ws[j * 2]) != int(ws[j * 2 + 1]):
			return false
	return true


## Each tick (the plates are the wiring's sensors): met for HOLD ticks solves it.
static func tend(w, s: Dictionary) -> void:
	if not s.data.has("layout"):
		return
	s.data.held = int(s.data.get("held", 0)) + 1 if met(w, s) else 0
	if int(s.data.held) >= HOLD:
		s.dirty = true


static func check(_w, s: Dictionary) -> bool:
	return int(s.data.get("held", 0)) >= HOLD


## Per plate the player fills: [k, stuff, halves, stand here].
static func solution(s: Dictionary) -> Array:
	var out: Array = []
	if str(s.data.get("layout", "")) == "chain":
		var ans: Array = s.data.get("answer", [])
		for i in ans.size():
			var fl := filling(int(ans[i]))
			out.append([i, fl[0], fl[1], false])
	else:
		var pairs: Array = s.data.get("pairs", [])
		for j in pairs.size():
			if bool(pairs[j].bare):
				out.append([j * 2 + 1, "", 0, true])
			else:
				var fl := filling(int(pairs[j].hidden))
				out.append([j * 2 + 1, fl[0], fl[1], false])
	return out
