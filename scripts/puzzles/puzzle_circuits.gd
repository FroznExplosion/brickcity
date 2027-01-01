class_name PuzzleCircuits
extends RefCounted
## CIRCUITS (Docs/MinePuzzles.md 4.12, 20; the user, 2026-12-13: "read the
## circuit" first, then "fix the circuit"). Laid with the wiring's own parts:
## levers, cables, AND / OR / XOR / NOT gates and a lamp.
##
##   the circuit  a tree: lettered levers (A, B, C ...) on the near row, gates
##                above them, the lamp at the top. A gate faces the far end;
##                a two-input gate reads its left and right sides, a NOT its
##                back. Wires run up from each output and across to the input
##                they feed, never touching another wire (one net each).
##   read         "switch the levers so the lamp lights": every gate shown,
##                work the logic out. Solved when the levers' settings make
##                the circuit's function true.
##   fix          the same, with 1 (2 at difficulty 2) of its two-input gates
##                a SOCKET on gold: RMB changes the gate there (AND -> OR ->
##                XOR). A tablet says for which levers the lamp must light;
##                solved when the circuit does exactly that, for every
##                setting of the levers.
##
## The check reads the site's own model (the levers' settings, the sockets'
## gates), so a wire cut or a player's own wire does not cheat it; the lamp
## shows the circuit working. Generated: random trees over distinct levers,
## the lamp off with every lever off, lit by 1 to a quarter of the settings
## (read), the sockets wrong to start with (fix); laid only if they fit the
## site (solvable by construction, 2.4).
##
## Reaches the world only through `w` (MinePuzzles.md 11).

const KINDS := ["circuit_read", "circuit_fix"]
const OPS := ["and", "or", "xor"]
const ITEM_OF := {"and": &"and_gate", "or": &"or_gate", "xor": &"xor_gate", "not": &"not_gate"}
const LETTERS := "ABCDEFGH"
const LEAF_V := 3


static func is_kind(kind: String) -> bool:
	return KINDS.has(kind)


static func op_of(item: StringName) -> String:
	for k in ITEM_OF:
		if ITEM_OF[k] == item:
			return k
	return ""


# --- the model ---------------------------------------------------------------------
# A node: {"op": "lever", "var": i} | {"op": "not", "kids": [n]} |
# {"op": and/or/xor, "kids": [l, r]}; laid nodes also get "id" (their gate's
# number) and "u", "v".

static func eval_node(n: Dictionary, on: Array, ops := {}) -> bool:
	match str(n.op):
		"lever":
			return bool(on[int(n["var"])])
		"not":
			return not eval_node(n.kids[0], on, ops)
	var a := eval_node(n.kids[0], on, ops)
	var b := eval_node(n.kids[1], on, ops)
	var op := str(ops.get(int(n.get("id", -1)), n.op))
	match op:
		"and":
			return a and b
		"or":
			return a or b
	return a != b


static func settings(k: int) -> Array:
	var out: Array = []
	for m in 1 << k:
		var on: Array = []
		for i in k:
			on.append(bool((m >> i) & 1))
		out.append(on)
	return out


static func _width(n: Dictionary) -> int:
	match str(n.op):
		"lever":
			return 1
		"not":
			return _width(n.kids[0])
	return _width(n.kids[0]) + _width(n.kids[1]) + 3


static func _height(n: Dictionary) -> int:
	match str(n.op):
		"lever":
			return 0
		"not":
			return 2 + _height(n.kids[0])
	return 3 + maxi(_height(n.kids[0]), _height(n.kids[1]))


## A random tree over levers 0..k-1, each once.
static func _tree(k: int, rng: RandomNumberGenerator) -> Dictionary:
	var nodes: Array = []
	for i in k:
		nodes.append({"op": "lever", "var": i})
	while nodes.size() > 1:
		var a: Dictionary = nodes.pop_at(rng.randi_range(0, nodes.size() - 1))
		var b: Dictionary = nodes.pop_at(rng.randi_range(0, nodes.size() - 1))
		var n := {"op": OPS[rng.randi_range(0, 2)], "kids": [a, b]}
		if rng.randf() < 0.25:
			n = {"op": "not", "kids": [n]}
		nodes.append(n)
	return nodes[0]


## Every gate node of the tree, in order (their "id"s).
static func _gates(n: Dictionary, out: Array) -> Array:
	if str(n.op) != "lever":
		for kid in n.kids:
			_gates(kid, out)
		out.append(n)
	return out


# --- laying out --------------------------------------------------------------------

## Node `n` laid with its subtree's left edge at site stud u0, its own row v:
## sets n.u, n.v; adds cables (site (u, v)) to `cables`. Returns n.u.
static func _lay(n: Dictionary, u0: int, v: int, cables: Array) -> int:
	match str(n.op):
		"lever":
			n.u = u0
			n.v = v
			return u0
		"not":
			var ku := _lay(n.kids[0], u0, v - 2, cables)
			n.u = ku
			n.v = v
			cables.append(Vector2i(ku, v - 1))   # into its back
			return ku
	var wl := _width(n.kids[0])
	var lu := _lay(n.kids[0], u0, v - 3, cables)
	var ru := _lay(n.kids[1], u0 + wl + 3, v - 3, cables)
	var u := u0 + wl + 1
	n.u = u
	n.v = v
	for side in [[lu, u - 1], [ru, u + 1]]:
		var cu: int = side[0]
		var to: int = side[1]
		for dv in [-2, -1, 0]:
			cables.append(Vector2i(cu, v + dv))
		var step := 1 if to > cu else -1
		var x := cu + step
		while (x - to) * step <= 0:
			cables.append(Vector2i(x, v))
			x += step
	return u


## The circuit worked out, {} if there is none (any thread: PuzzleSites.prepare).
static func deal(kind: String, _sd: int, dif: int, rng: RandomNumberGenerator) -> Dictionary:
	var k: int = [3, 4, 5][clampi(dif, 0, 2)]
	var fix := kind == "circuit_fix"
	for attempt in 300:
		var tree := _tree(k, rng)
		if _width(tree) > PuzzleSites.SIZE - 2 or _height(tree) > 12:
			continue
		var gates := _gates(tree, [])
		for i in gates.size():
			gates[i]["id"] = i
		var sat := 0
		for on in settings(k):
			if eval_node(tree, on):
				sat += 1
		var none: Array = []
		for i in k:
			none.append(false)
		if eval_node(tree, none) or sat == 0 or sat > maxi(1, floori((1 << k) / 4.0)):
			continue
		var sockets: Array = []
		var start_ops := {}
		if fix:
			var bins: Array = gates.filter(func(g): return str(g.op) != "not")
			PuzzleSites._shuffle(bins, rng)
			var want_n := 2 if dif >= 2 else 1
			if bins.size() < want_n:
				continue
			for g in bins.slice(0, want_n):
				sockets.append(int(g.id))
			# Wrong to start with: some setting where it differs.
			var ok := false
			for t in 20:
				start_ops = {}
				for id in sockets:
					var right := str(gates[id].op)
					var others := OPS.filter(func(o): return o != right)
					start_ops[id] = others[rng.randi_range(0, others.size() - 1)]
				if not _same(tree, k, start_ops):
					ok = true
					break
			if not ok:
				continue
		return {"tree": tree, "k": k, "sockets": sockets, "start_ops": start_ops}
	push_warning("PuzzleCircuits: no circuit in 300 tries")
	return {}


static func make(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var d := PuzzleSites.dealt(s, rng, deal)
	if not d.is_empty():
		_lay_out(w, s, d.tree, d.k, d.sockets, d.start_ops)


## Does the circuit with `ops` for its sockets light the lamp exactly as the
## tree does?
static func _same(tree: Dictionary, k: int, ops: Dictionary) -> bool:
	for on in settings(k):
		if eval_node(tree, on) != eval_node(tree, on, ops):
			return false
	return true


static func _lay_out(w, s: Dictionary, tree: Dictionary, k: int, sockets: Array, start_ops: Dictionary) -> void:
	var width := _width(tree)
	@warning_ignore("integer_division")
	var u0: int = (PuzzleSites.SIZE - width) / 2
	var root_v := LEAF_V + _height(tree)
	var cables: Array = []
	_lay(tree, u0, root_v, cables)
	var f := int(s.facing)
	var back := PuzzleSites.SIDES.find(-PuzzleSites.SIDES[f])
	var gold := Array(BrickTerrain.material_names()).find("gold ore")
	var nodes: Array = []
	_all(tree, nodes)
	for n in nodes:
		var c: Vector3i = PuzzleSites.at(w, s, int(n.u), int(n.v))
		if str(n.op) == "lever":
			PuzzleSites._put(w, s, c, &"lever", 0, 0, {"k": int(n["var"])})
			PuzzleSites._put(w, s, PuzzleSites.at(w, s, int(n.u), 1), &"clue_tile", back, 0,
					{"text": LETTERS[int(n["var"])]})
			continue
		var id := int(n.id)
		var op := str(start_ops.get(id, n.op))
		var extra := {"k": id}
		if sockets.has(id):
			extra["slot"] = true
			if gold > 0:
				w._edited(w.lay_fn.call(c + Vector3i(0, -1, 0), c + Vector3i(0, -1, 0), gold))
		PuzzleSites._put(w, s, c, ITEM_OF[op], f, 0, extra)
	# The wires, kept on the site so a reset or a new puzzle takes them
	# (PuzzleSites._take_parts); the lamp's wire out of the top gate's front.
	var laid: Array = []
	cables.append(Vector2i(int(tree.u), root_v + 1))
	for q in cables:
		var cc: Vector3i = PuzzleSites.at(w, s, q.x, q.y)
		if w.place_cable(cc, true):
			laid.append(PuzzleSites._v(cc))
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, int(tree.u), root_v + 2), &"lamp", 0, 0, {"k": -1})
	var lamp_on: Array = []
	for on in settings(k):
		if eval_node(tree, on):
			var names := ""
			for i in k:
				if bool(on[i]):
					names += LETTERS[i]
			lamp_on.append(names)
	s.data = {"tree": tree, "k": k, "sockets": sockets, "lamp_on": lamp_on, "cables": laid}
	var legend := "BLUE: AND -- ALL ON\nGREEN: OR -- ANY ON\nPURPLE: XOR -- ODD ON\nRED: NOT -- ON WHEN OFF"
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, 1, PuzzleSites.SIZE - 2), &"clue_tile", back, 0, {"text": legend})
	var rule := "SWITCH THE LEVERS\nSO THE LAMP LIGHTS."
	if not sockets.is_empty():
		rule = "THE LAMP MUST LIGHT\nFOR %s ONLY.\nRIGHT-CLICK A GATE ON GOLD\nTO CHANGE IT." % " / ".join(lamp_on)
	PuzzleSites._put(w, s, PuzzleSites.at(w, s, PuzzleSites.SIZE - 2, PuzzleSites.SIZE - 2), &"clue_tile", back, 0,
			{"text": rule})


static func _all(n: Dictionary, out: Array) -> void:
	out.append(n)
	if str(n.op) != "lever":
		for kid in n.kids:
			_all(kid, out)


# --- playing -----------------------------------------------------------------------

## RMB on a socket's gate: the next gate there (AND -> OR -> XOR).
static func cycle(w, c: Vector3i, d: Dictionary) -> bool:
	var op := op_of(d.item)
	var next: String = OPS[(OPS.find(op) + 1) % OPS.size()]
	var nc := PuzzleSites.relay_item(w, c, ITEM_OF[next])
	PuzzleSites.say(w, "[click] the gate is now %s" % next.to_upper())
	PuzzleSites.touched(w, nc)
	return true


## The sockets' gates now: {id: op}.
static func socket_ops(w, s: Dictionary) -> Dictionary:
	var out := {}
	for c in s.devs:
		if w.devices.has(c) and bool(w.devices[c].get("slot", false)):
			out[int(w.devices[c].k)] = op_of(w.devices[c].item)
	return out


static func lever_states(w, s: Dictionary) -> Array:
	var on: Array = []
	for i in int(s.data.k):
		on.append(false)
	for c in s.devs:
		if w.devices.has(c) and w.devices[c].item == &"lever":
			on[int(w.devices[c].k)] = bool(w.devices[c].on)
	return on


## Each tick: a lever or a socket may have changed (the wiring's own RMB).
static func tend(_w, s: Dictionary) -> void:
	s.dirty = true


static func check(w, s: Dictionary) -> bool:
	if not s.data.has("tree"):
		return false
	if (s.data.sockets as Array).is_empty():
		return eval_node(s.data.tree, lever_states(w, s))
	return _same(s.data.tree, int(s.data.k), socket_ops(w, s))


## read: the lever settings that light it ("A+C" ...); fix: {socket: gate}.
static func solution(s: Dictionary) -> Array:
	if not s.data.has("tree"):
		return []
	if (s.data.sockets as Array).is_empty():
		return (s.data.lamp_on as Array).duplicate()
	var gates := _gates(s.data.tree, [])
	return (s.data.sockets as Array).map(func(id): return [int(id), str(gates[int(id)].op)])


static func lever_of(w, s: Dictionary, i: int) -> Vector3i:
	for c in s.devs:
		if w.devices.has(c) and w.devices[c].item == &"lever" and int(w.devices[c].k) == i:
			return c
	return Vector3i(1 << 30, 0, 0)


static func gate_of(w, s: Dictionary, id: int) -> Vector3i:
	for c in s.devs:
		if w.devices.has(c) and int(w.devices[c].get("k", -99)) == id and op_of(w.devices[c].item) != "":
			return c
	return Vector3i(1 << 30, 0, 0)


static func lamp_of(w, s: Dictionary) -> Vector3i:
	for c in s.devs:
		if w.devices.has(c) and w.devices[c].item == &"lamp":
			return c
	return Vector3i(1 << 30, 0, 0)
