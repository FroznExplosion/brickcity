extends SceneTree

## Puzzle sites, step 1 (Docs/MinePuzzles.md 9): the site, the solve brick,
## the seal, the combination lock, the locked chest -- the rules, on a ground
## of the probe's own (flat, solid under plate 0; no terrain baked). What the
## real world does with them (shots, blasts, the builder) is the mine world's.
##
##     godot --headless --path . --script res://tools/probes/puzzle_probe.gd
##
## What each group is for:
##   site       a solve brick placed by a player makes a site in front of it:
##              a levelled box with a stone floor, 4 dials (difficulty 1) in a
##              row facing the brick, a clue tablet per dial; a channel no
##              other transmitter uses; the dials start wrong (not solved).
##   clues      over many seeds and every difficulty, the clue texts alone
##              work out to the answer (the puzzle can always be solved), and
##              the same seed gives the same puzzle.
##   seal       while unsolved: the floor's cells are sealed (a run through
##              them is filtered out, one beside it is kept), a dial, the
##              solve brick, a receiver on its channel and the door beside it
##              cannot be taken, shot or blasted; a part of another channel can.
##   solve      dials set to the answer: solved next ticks, the solve brick
##              gives 15, the receiver on its channel too, the door opens, the
##              subtitle says so, the seal is gone (a dial can be taken now).
##   for good   after solving: a dial turned, the solve brick broken: the
##              receiver still gets 15, the door stays open.
##   subtitles  a dial's click names its symbol and number; a tablet read out
##              is its text; with subtitles off nothing is shown but the line
##              is still kept.
##   new seed   the wrench's turn on an unsolved solve brick lays a new puzzle
##              in the same box (the same number of parts, unsolved); not on a
##              solved one.
##   save       sites, their parts' symbols and texts, solved or not, and the
##              seal come back from the wiring's save.
##   chest      a locked chest is locked with nothing powered beside it, cannot
##              be broken; a lever beside it on: open, and open for good.
##   items      the parts are items with recipes, in the wiring guide.

var _pass := 0
var _fail := 0
var _cells := {}   # Vector3i -> material (0 air); absent: solid under y 0
var _bodies: Array = []
var _w: MineWiring = null


func _ok(what: String, cond: bool, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  ok   %s" % what)
	else:
		_fail += 1
		print("  FAIL %s%s" % [what, (" -- " + detail) if detail else ""])


func _solid(x: int, y: int, z: int) -> int:
	var c := Vector3i(x, y, z)
	if _cells.has(c):
		return int(_cells[c])
	return 1 if y < 0 else 0


func _fill(lo: Vector3i, hi: Vector3i, mat: int) -> Dictionary:
	for x in range(lo.x, hi.x + 1):
		for y in range(lo.y, hi.y + 1):
			for z in range(lo.z, hi.z + 1):
				_cells[Vector3i(x, y, z)] = mat
	return {"changed": 1, "box_lo": lo, "box_hi": hi}


func _wiring() -> MineWiring:
	var w := MineWiring.new()
	w.solid_fn = _solid
	w.clear_fn = func(lo: Vector3i, hi: Vector3i) -> Dictionary: return _fill(lo, hi, 0)
	w.lay_fn = func(lo: Vector3i, hi: Vector3i, mat: int) -> Dictionary: return _fill(lo, hi, mat)
	w.bodies_fn = func() -> Array: return []
	root.add_child(w)
	return w


func _init() -> void:
	ItemCatalog.load_all(true)
	PuzzleSites.place_kind = "combination"
	_w = _wiring()
	_site()
	_clues()
	_seal_and_solve()
	_subtitles()
	_new_seed()
	_save()
	_plates()
	_chest()
	_items()
	_w.queue_free()
	PuzzleSites.boxes = []
	print("PUZZLE-PROBE %s (%d ok, %d fail)" % ["PASS" if _fail == 0 else "FAIL", _pass, _fail])
	quit(0 if _fail == 0 else 1)


func _ticks(w: MineWiring, n: int) -> void:
	for i in n:
		w.tick()


func _parts(w: MineWiring, item: StringName) -> Array:
	var out := []
	for c in w.devices:
		if w.devices[c].item == item:
			out.append(c)
	return out


func _site() -> void:
	print("site")
	var w := _w
	_ok("a solve brick is placed by a player", w.place_device(Vector3i(0, 0, 0), &"solve_brick", false, false, 0))
	_ok("it made a site", w.sites.size() == 1)
	var s: Dictionary = w.sites.values()[0]
	_ok("the site is in front of it (+x)", Vector3i(s.lo).x == 2 and Vector3i(s.hi).x == 2 + PuzzleSites.SIZE - 1,
			"%s..%s" % [s.lo, s.hi])
	_ok("its floor is stone, a course under the brick's base", _solid(5, -1, 0) == PuzzleSites.temple_material()
			and _solid(5, -3, 0) == PuzzleSites.temple_material())
	_ok("4 dials and 4 clue tablets", _parts(w, &"dial").size() == 4 and _parts(w, &"clue_tile").size() == 4,
			"%d, %d" % [_parts(w, &"dial").size(), _parts(w, &"clue_tile").size()])
	var dial: Vector3i = _parts(w, &"dial")[0]
	_ok("the dials face the brick (-x)", int(w.devices[dial].facing) == 1)
	_ok("the dials stand 4 studs in", dial.x == 2 + 4, str(dial))
	_ok("each dial has a symbol", _parts(w, &"dial").all(func(c): return int(w.devices[c].get("sym", -1)) >= 0))
	_ok("its channel is not the links' default", int(w.devices[Vector3i.ZERO].setting) != 0)
	_ticks(w, 3)
	_ok("it starts unsolved", not bool(s.solved))
	_ok("the solve brick gives nothing yet", w.output_of(Vector3i.ZERO) == 0)


## Work the answer out from the clue texts alone.
func _solve_texts(texts: Array) -> Dictionary:
	var known := {}
	var todo := texts.duplicate()
	var guard := 0
	while not todo.is_empty() and guard < 50:
		guard += 1
		for t in todo.duplicate():
			var lines: PackedStringArray = str(t).split("\n")
			var name := lines[0]
			var rhs := lines[1].substr(2)   # after "= "
			if rhs.is_valid_int():
				known[name] = int(rhs)
				todo.erase(t)
				continue
			var p := rhs.rsplit(" ", true, 2)   # NAME, op, n
			if p.size() == 3 and known.has(p[0]):
				known[name] = int(known[p[0]]) + (int(p[2]) if p[1] == "+" else -int(p[2]))
				todo.erase(t)
	return known


func _clues() -> void:
	print("clues")
	var all_ok := true
	var any_relative := false
	var bad := ""
	for diff in [0, 1, 2]:
		for seed in 40:
			var w := _wiring()
			_cells.clear()
			w.place_device(Vector3i(0, 0, 0), &"solve_brick", false, true, 2)
			var id := PuzzleSites.make_site(w, Vector3i(0, 0, 0), 2, "combination", seed, diff)
			var s: Dictionary = w.sites[id]
			var texts := []
			for c in _parts(w, &"clue_tile"):
				texts.append(str(w.devices[c].text))
				any_relative = any_relative or str(w.devices[c].text).contains("+") or str(w.devices[c].text).contains(" - ")
			var known := _solve_texts(texts)
			var code: Array = PuzzleSites.solution(w, s)
			var syms: Array = s.data.syms
			for i in code.size():
				if int(known.get(PuzzleSites.symbol_name(int(syms[i])), -99)) != int(code[i]):
					all_ok = false
					bad = "seed %d diff %d: %s vs %s" % [seed, diff, known, code]
			w.free()
	_ok("the clues alone give the answer (120 puzzles)", all_ok, bad)
	_ok("harder puzzles have clues leaning on others", any_relative)
	_cells.clear()
	var a := _wiring()
	a.place_device(Vector3i(0, 0, 0), &"solve_brick", false, true, 0)
	var ia := PuzzleSites.make_site(a, Vector3i(0, 0, 0), 0, "combination", 1234, 1)
	var b := _wiring()
	b.place_device(Vector3i(0, 0, 0), &"solve_brick", false, true, 0)
	var ib := PuzzleSites.make_site(b, Vector3i(0, 0, 0), 0, "combination", 1234, 1)
	_ok("the same seed, the same puzzle", PuzzleSites.solution(a, a.sites[ia]) == PuzzleSites.solution(b, b.sites[ib]))
	a.free()
	b.free()
	# The probe's main ground again (the site of _site is in _w).
	_cells.clear()
	PuzzleSites.reseal(_w)
	_w.clear_fn.call(Vector3i(-30, 0, -30), Vector3i(30, 12, 30))
	PuzzleSites._level(_w, _w.sites.values()[0])


func _seal_and_solve() -> void:
	print("seal")
	var w := _w
	var s: Dictionary = w.sites.values()[0]
	var ch := int(s.channel)
	# A receiver on its channel with a door beside it, away from the site;
	# another receiver on another channel.
	_ok("a receiver on its channel", w.place_device(Vector3i(-6, 0, 0), &"wire_receiver", false, false, 0, ch))
	_ok("a door beside it", w.place_device(Vector3i(-6, 0, 1), &"door", false, false, 0))
	_ok("a receiver on another channel", w.place_device(Vector3i(-6, 0, -6), &"wire_receiver", false, false, 0, (ch + 1) % 64))
	_ticks(w, 3)
	var floor_cell := Vector3i(8, -1, 3)
	_ok("the floor is sealed", PuzzleSites.cell_sealed(floor_cell))
	_ok("air over it is not (a player's own bricks break)", not PuzzleSites.cell_sealed(Vector3i(8, 0, 3)))
	var runs := PackedInt32Array([8, 3, -3, -1, -20, 3, -3, -1])
	var r0 := PuzzleSites.refused
	var kept := PuzzleSites.filter_runs(runs)
	_ok("a run through the floor is filtered, one outside kept", kept == PackedInt32Array([-20, 3, -3, -1]), str(kept))
	_ok("and counted as refused", PuzzleSites.refused == r0 + 1)
	_ok("runs_sealed sees it", PuzzleSites.runs_sealed(runs) and not PuzzleSites.runs_sealed(kept))
	var dial: Vector3i = _parts(w, &"dial")[0]
	_ok("a dial cannot be taken", not w.remove_device(dial, false) and w.devices.has(dial))
	_ok("nor the solve brick", not w.remove_device(Vector3i.ZERO, false) and w.devices.has(Vector3i.ZERO))
	_ok("nor the receiver on its channel", not w.remove_device(Vector3i(-6, 0, 0), false))
	_ok("nor the door beside it", not w.remove_device(Vector3i(-6, 0, 1), false))
	_ok("the door's frame is sealed", PuzzleSites.cell_sealed(Vector3i(-7, 2, 1)))
	_ok("a shot at a dial: it stays", w.shot(w.device_box(dial).get_center()) and w.devices.has(dial))
	_ok("a blast over the dials takes none", w.blast(w.device_box(dial).get_center(), 2.0) == 0 and w.devices.has(dial))
	_ok("another channel's receiver can be taken", w.remove_device(Vector3i(-6, 0, -6), false))
	_ok("the door is shut", not w.is_open(Vector3i(-6, 0, 1)))
	print("bypass")
	_ok("the receiver and door are bound to the site", PuzzleSites.is_bound(w, Vector3i(-6, 0, 0))
			and PuzzleSites.is_bound(w, Vector3i(-6, 0, 1)))
	_ok("a lever of the player's beside the door, on", w.place_device(Vector3i(-7, 0, 1), &"lever", true, false))
	_ok("a wire from a lever up to the door, on", w.place_device(Vector3i(-6, 0, 4), &"lever", true, false)
			and w.place_cable(Vector3i(-6, 0, 3)))
	_ok("a transmitter of the player's on the site's channel, powered",
			w.place_device(Vector3i(-12, 0, 0), &"wire_transmitter", false, false, 0, ch)
			and w.place_device(Vector3i(-13, 0, 0), &"lever", true, false))
	_ticks(w, 5)
	_ok("the door stays shut", not w.is_open(Vector3i(-6, 0, 1)) and w.power_in(Vector3i(-6, 0, 1)) == 0)
	_ok("the receiver gets nothing", w.output_of(Vector3i(-6, 0, 0)) == 0)
	_ok("RMB on the door does not open it", not w.use_device(Vector3i(-6, 0, 1), "use") and not w.is_open(Vector3i(-6, 0, 1)))
	_ok("RMB on the receiver does not change its channel", not w.use_device(Vector3i(-6, 0, 0), "use")
			and int(w.devices[Vector3i(-6, 0, 0)].setting) == ch)
	_ok("an unbound receiver on another channel still works for the player",
			w.place_device(Vector3i(-14, 0, 6), &"wire_receiver", false, false, 0, 33)
			and w.place_device(Vector3i(-14, 0, 9), &"wire_transmitter", false, false, 0, 33)
			and w.place_device(Vector3i(-15, 0, 9), &"lever", true, false))
	# A bridge of gate tiles beside a second receiver on the channel: bound
	# as one; a player's gate tile joined to it with a lever does not open it.
	_ok("a second receiver on the channel", w.place_device(Vector3i(-6, 0, -12), &"wire_receiver", false, false, 0, ch))
	for x in [-5, -4, -3]:
		w.place_device(Vector3i(x, 0, -12), &"gate_tile", false, false)
	_ok("a player's gate tile joined to the bridge, a lever on it",
			w.place_device(Vector3i(-3, 0, -13), &"gate_tile", false, false)
			and w.place_device(Vector3i(-3, 0, -14), &"lever", true, false))
	_ticks(w, 5)
	_ok("the player's receiver lights", w.output_of(Vector3i(-14, 0, 6)) == 15)
	_ok("the whole bridge is bound", [-5, -4, -3].all(func(x): return PuzzleSites.is_bound(w, Vector3i(x, 0, -12))))
	_ok("the bridge stays shut", [-5, -4, -3].all(func(x): return not w.is_open(Vector3i(x, 0, -12))))
	_ok("a player's tile joined to the bridge is bound with it, shut", PuzzleSites.is_bound(w, Vector3i(-3, 0, -13))
			and not w.is_open(Vector3i(-3, 0, -13)))
	print("solve")
	var code: Array = PuzzleSites.solution(w, s)
	var dials := (s.devs as Array).filter(func(c): return w.devices.has(c) and w.devices[c].item == &"dial")
	for i in dials.size():
		var guard := 0
		while int(w.devices[dials[i]].setting) != int(code[i]) and guard < 12:
			w.use_device(dials[i], "use")
			guard += 1
	_ticks(w, 4)
	_ok("solved", bool(s.solved))
	_ok("the solve brick gives 15", w.output_of(Vector3i.ZERO) == 15)
	_ok("the receiver on its channel gets 15", w.output_of(Vector3i(-6, 0, 0)) == 15)
	_ok("the door opens", w.is_open(Vector3i(-6, 0, 1)))
	_ok("the bridge opens", [-5, -4, -3].all(func(x): return w.is_open(Vector3i(x, 0, -12))))
	_ok("the subtitle says so", PuzzleSites.last_said.contains("seal opens"), PuzzleSites.last_said)
	_ok("the seal is gone", not PuzzleSites.cell_sealed(floor_cell) and PuzzleSites.boxes.is_empty())
	print("for good")
	w.use_device(dials[0], "use")
	_ticks(w, 3)
	_ok("a dial turned: still solved", bool(s.solved) and w.is_open(Vector3i(-6, 0, 1)))
	_ok("the solve brick can be broken now", w.remove_device(Vector3i.ZERO, false))
	_ticks(w, 4)
	_ok("its channel still sends", w.output_of(Vector3i(-6, 0, 0)) == 15)
	_ok("the door stays open", w.is_open(Vector3i(-6, 0, 1)))
	_ok("a dial can be taken now", w.remove_device(dials[1], false))
	w.use_device(Vector3i(-7, 0, 1), "use")
	w.use_device(Vector3i(-6, 0, 4), "use")
	_ticks(w, 4)
	_ok("the player's levers turned off: the door stays open", w.is_open(Vector3i(-6, 0, 1)))


func _subtitles() -> void:
	print("subtitles")
	var w := _wiring()
	_cells.clear()
	w.place_device(Vector3i(0, 0, 0), &"solve_brick", false, true, 0)
	PuzzleSites.make_site(w, Vector3i(0, 0, 0), 0, "combination", 77, 1)
	var dial: Vector3i = _parts(w, &"dial")[0]
	var sym := PuzzleSites.symbol_name(int(w.devices[dial].sym))
	w.use_device(dial, "use")
	_ok("a dial's click names its symbol and number", PuzzleSites.last_said == "[click] %s dial: %d" % [sym,
			int(w.devices[dial].setting)], PuzzleSites.last_said)
	w.use_device(dial, "use2")
	_ok("shift + RMB turns it back", PuzzleSites.last_said.ends_with(": %d" % int(w.devices[dial].setting)))
	var tab: Vector3i = _parts(w, &"clue_tile")[0]
	w.use_device(tab, "use")
	_ok("a tablet read out is its text", PuzzleSites.last_said == "[tablet] %s" % str(w.devices[tab].text).replace("\n", " "),
			PuzzleSites.last_said)
	PuzzleSites.subtitles = false
	w.use_device(dial, "use")
	_ok("with subtitles off the line is still kept", PuzzleSites.last_said.begins_with("[click]"))
	PuzzleSites.subtitles = true
	var shown := w.readout({"device": dial})
	_ok("the wrench reads a dial as sealed", shown.contains("sealed") and shown.contains("shows"), shown)
	w.free()
	PuzzleSites.reseal(_w)


func _new_seed() -> void:
	print("new seed")
	var w := _wiring()
	_cells.clear()
	w.place_device(Vector3i(0, 0, 0), &"solve_brick", false, true, 0)
	var id := PuzzleSites.make_site(w, Vector3i(0, 0, 0), 0, "combination", 5, 2)
	var seen := [str(w.sites[id].kind)]
	for i in PuzzleSites.KINDS.size() - 1:
		_ok("the wrench's turn lays the next kind (%d)" % i, w.use_device(Vector3i.ZERO, "turn"))
		seen.append(str(w.sites[id].kind))
		var n := (w.sites[id].devs as Array).size()
		var all := _parts(w, &"dial").size() + _parts(w, &"clue_tile").size() + _parts(w, &"puzzle_plate").size()
		_ok("  %s: its parts only, none of the old one's" % seen[-1], n > 0 and all == n, "%d vs %d" % [all, n])
	seen.sort()
	var kinds: Array = PuzzleSites.KINDS.duplicate()
	kinds.sort()
	_ok("every kind in turn", seen == kinds, str(seen))
	w.use_device(Vector3i.ZERO, "turn")
	_ok("and round to the first", str(w.sites[id].kind) == "combination")
	PuzzleSites.reroll(w, id, 999)
	var a1 := PuzzleSites.solution(w, w.sites[id])
	PuzzleSites.reroll(w, id, 999)
	_ok("a seed again: the same puzzle", PuzzleSites.solution(w, w.sites[id]) == a1)
	w.sites[id].solved = true
	_ok("not once solved", not w.use_device(Vector3i.ZERO, "turn"))
	w.free()
	PuzzleSites.reseal(_w)


func _save() -> void:
	print("save")
	var w := _wiring()
	_cells.clear()
	w.place_device(Vector3i(0, 0, 0), &"solve_brick", false, false, 3)
	var s: Dictionary = w.sites.values()[0]
	var texts := []
	for c in _parts(w, &"clue_tile"):
		texts.append(str(w.devices[c].text))
	texts.sort()
	var saved: Variant = JSON.parse_string(JSON.stringify(w.to_save()))
	var b := _wiring()
	b.restore(saved)
	_ok("the site comes back", b.sites.size() == 1)
	var s2: Dictionary = b.sites.values()[0]
	_ok("its answer, kind, seed", PuzzleSites.solution(b, s2) == PuzzleSites.solution(w, s)
			and str(s2.kind) == str(s.kind) and int(s2.seed) == int(s.seed))
	var texts2 := []
	for c in _parts(b, &"clue_tile"):
		texts2.append(str(b.devices[c].text))
	texts2.sort()
	_ok("the tablets' texts", texts2 == texts)
	var d0: Vector3i = _parts(b, &"dial")[0]
	_ok("the dials' symbols", int(b.devices[d0].get("sym", -1)) == int(w.devices[d0].get("sym", -2)))
	_ok("the solve brick knows its site", int(b.devices[Vector3i.ZERO].get("site", -1)) == int(s2.id))
	_ok("sealed again", PuzzleSites.cell_sealed(Vector3i(-5, -1, -5)) and not b.remove_device(d0, false))
	_ticks(b, 3)
	_ok("still unsolved", not bool(s2.solved))
	s2.solved = true
	var again: Variant = JSON.parse_string(JSON.stringify(b.to_save()))
	var c3 := _wiring()
	c3.restore(again)
	_ticks(c3, 3)
	_ok("a solved site comes back solved, unsealed", bool(c3.sites.values()[0].solved) and PuzzleSites.boxes.is_empty())
	_ok("its solve brick gives 15", c3.output_of(Vector3i.ZERO) == 15)
	w.free()
	b.free()
	c3.free()


## Stand on plate `c` for a tick, then step off for a tick.
func _step(w: MineWiring, c: Vector3i) -> void:
	var box := w.device_box(c)
	_bodies = [Vector3(box.get_center().x, box.end.y, box.get_center().z)]
	w.tick()
	_bodies = []
	w.tick()


func _plate_at(w: MineWiring, s: Dictionary, g) -> Vector3i:
	for c in PuzzlePlates.plates(w, s):
		if int(w.devices[c].gx) == int(g[0]) and int(w.devices[c].gy) == int(g[1]):
			return c
	return Vector3i(1 << 30, 0, 0)


func _plate_sym(w: MineWiring, s: Dictionary, name: String) -> Vector3i:
	for c in PuzzlePlates.plates(w, s):
		if PuzzleSites.symbol_name(int(w.devices[c].get("sym", -1))) == name:
			return c
	return Vector3i(1 << 30, 0, 0)


func _plate_site(kind: String, seed: int, diff := 1) -> Array:
	var w := _wiring()
	_cells.clear()
	_bodies = []
	w.bodies_fn = func() -> Array: return _bodies
	w.place_device(Vector3i(0, 0, 0), &"solve_brick", false, true, 0)
	var id := PuzzleSites.make_site(w, Vector3i(0, 0, 0), 0, kind, seed, diff)
	_ticks(w, 2)
	return [w, w.sites[id]]


func _plates() -> void:
	print("plates")
	# Lights out: every seed's presses solve it; a wrong press un-solves the count.
	var ok_all := true
	var bad := ""
	for diff in [0, 1, 2]:
		for seed in 6:
			var ws := _plate_site("lights_out", seed, diff)
			var w: MineWiring = ws[0]
			var s: Dictionary = ws[1]
			if bool(s.solved) or PuzzlePlates.check(w, s):
				ok_all = false
				bad = "lights_out %d/%d starts solved" % [seed, diff]
			for g in PuzzleSites.solution(w, s):
				_step(w, _plate_at(w, s, g))
			_ticks(w, 2)
			if not bool(s.solved):
				ok_all = false
				bad = "lights_out %d/%d not solved by its presses" % [seed, diff]
			w.free()
	_ok("lights out: laid unsolved, its presses solve it (18 puzzles)", ok_all, bad)
	var lo := _plate_site("lights_out", 4, 1)
	var lw: MineWiring = lo[0]
	var ls: Dictionary = lo[1]
	var p0: Vector3i = _plate_at(lw, ls, [1, 1])
	var ps := PuzzlePlates.plates(lw, ls)
	var lit0: Array = ps.map(func(c): return bool(lw.devices[c].lit))
	# Stand on it for half a second: one step.
	_bodies = [Vector3(lw.device_box(p0).get_center().x, lw.device_box(p0).end.y, lw.device_box(p0).get_center().z)]
	_ticks(lw, 5)
	_bodies = []
	_ticks(lw, 1)
	var flipped := 0
	for i in ps.size():
		if bool(lw.devices[ps[i]].lit) != bool(lit0[i]):
			flipped += 1
	_ok("lights out: standing on a middle plate flips five, once", flipped == 5, str(flipped))
	lw.free()
	# Light each once: the walk solves it; a jump starts again.
	ok_all = true
	for diff in [0, 1]:
		for seed in 6:
			var ws := _plate_site("light_once", seed, diff)
			var w: MineWiring = ws[0]
			var s: Dictionary = ws[1]
			var path: Array = PuzzleSites.solution(w, s)
			if path.size() != PuzzlePlates.plates(w, s).size() or path.size() < 9:
				ok_all = false
				bad = "light_once %d/%d: %d plates, path %d" % [seed, diff, PuzzlePlates.plates(w, s).size(), path.size()]
			for g in path:
				_step(w, _plate_at(w, s, g))
			_ticks(w, 2)
			if not bool(s.solved):
				ok_all = false
				bad = "light_once %d/%d not solved by its walk" % [seed, diff]
			w.free()
	_ok("light each once: a plate on every square of the walk, the walk solves it (12)", ok_all, bad)
	var o := _plate_site("light_once", 2, 1)
	var ow: MineWiring = o[0]
	var os: Dictionary = o[1]
	var path2: Array = PuzzleSites.solution(ow, os)
	_step(ow, _plate_at(ow, os, path2[0]))
	_step(ow, _plate_at(ow, os, path2[1]))
	_ok("two steps along the walk: two lit", PuzzlePlates.plates(ow, os).filter(func(c): return bool(ow.devices[c].lit)).size() == 2)
	_step(ow, _plate_at(ow, os, path2[0]))
	_ok("a lit plate stepped on again: only it lit, the rest dark",
			PuzzlePlates.plates(ow, os).filter(func(c): return bool(ow.devices[c].lit)).size() == 1
			and PuzzleSites.last_said.contains("dark"))
	_step(ow, _plate_at(ow, os, path2[1]))
	var far: Array = []
	for g in path2:
		if absi(int(g[0]) - int(path2[1][0])) + absi(int(g[1]) - int(path2[1][1])) > 1:
			far = g
			break
	_step(ow, _plate_at(ow, os, far))
	_ok("a jump to a plate not beside the last: starts again from it",
			PuzzlePlates.plates(ow, os).filter(func(c): return bool(ow.devices[c].lit)).size() == 1
			and bool(ow.devices[_plate_at(ow, os, far)].lit))
	ow.free()
	# Order: the tablet's order solves it; a wrong step puts them out.
	var od := _plate_site("order", 8, 1)
	var dw: MineWiring = od[0]
	var ds: Dictionary = od[1]
	var seq: Array = PuzzleSites.solution(dw, ds)
	var tab: Vector3i = _parts(dw, &"clue_tile")[0]
	var text := str(dw.devices[tab].text)
	_ok("order: six plates, one per symbol", PuzzlePlates.plates(dw, ds).size() == 6)
	_ok("order: the tablet lists the order", seq.all(func(n): return text.contains(str(n))) and text.contains("1 " + str(seq[0])), text)
	_step(dw, _plate_sym(dw, ds, seq[0]))
	_ok("a right step lights and says which", PuzzleSites.last_said.contains(str(seq[0])) and PuzzleSites.last_said.contains("1 of"))
	var wrong := ""
	for i in PuzzleSites.SYMBOLS.size():
		if PuzzleSites.symbol_name(i) != str(seq[1]):
			wrong = PuzzleSites.symbol_name(i)
			break
	_step(dw, _plate_sym(dw, ds, wrong))
	_ok("a wrong step: all dark, from the start", int(ds.data.pos) == 0
			and PuzzlePlates.plates(dw, ds).all(func(c): return not bool(dw.devices[c].lit)))
	for n in seq:
		_step(dw, _plate_sym(dw, ds, n))
	_ticks(dw, 2)
	_ok("order: solved in the tablet's order", bool(ds.solved))
	_ok("solved: every plate lit", PuzzlePlates.plates(dw, ds).all(func(c): return bool(dw.devices[c].lit)))
	_step(dw, _plate_sym(dw, ds, wrong))
	_ok("a step after: still solved, still lit", bool(ds.solved) and PuzzlePlates.plates(dw, ds).all(func(c): return bool(dw.devices[c].lit)))
	dw.free()
	# Simon: step to hear it; the subtitles name every note; play it back.
	var sm := _plate_site("simon", 5, 1)
	var sw: MineWiring = sm[0]
	var ss: Dictionary = sm[1]
	var tune: Array = PuzzleSites.solution(sw, ss)
	_ok("simon: four plates, a tune of five (difficulty 1)", PuzzlePlates.plates(sw, ss).size() == 4 and tune.size() == 5)
	var heard: Array = []
	_step(sw, PuzzlePlates.plates(sw, ss)[0])
	for t in 40:
		sw.tick()
		if PuzzleSites.last_said.begins_with("[tone") and (heard.is_empty() or heard[-1] != PuzzleSites.last_said):
			heard.append(PuzzleSites.last_said)
		if str(ss.data.phase) == "input":
			break
	_ok("the first round is three notes, each named in a subtitle", heard.size() == 3
			and heard[0].ends_with(str(tune[0])) and heard[2].contains("3 of 3"), str(heard))
	_ok("then it waits for the player", str(ss.data.phase) == "input")
	var lit_seen := false
	for r in range(3, tune.size() + 1):
		for t in 60:
			if str(ss.data.phase) == "input":
				break
			sw.tick()
			lit_seen = lit_seen or PuzzlePlates.plates(sw, ss).any(func(c): return bool(sw.devices[c].lit))
		for i in r:
			_step(sw, _plate_sym(sw, ss, tune[i]))
	_ticks(sw, 2)
	_ok("each note lights its plate as it plays", lit_seen)
	_ok("simon: played back round by round, solved", bool(ss.solved), "round %d phase %s" % [int(ss.data.round), ss.data.phase])
	sw.free()
	var sm2 := _plate_site("simon", 5, 1)
	var sw2: MineWiring = sm2[0]
	var ss2: Dictionary = sm2[1]
	var tune2: Array = PuzzleSites.solution(sw2, ss2)
	_step(sw2, PuzzlePlates.plates(sw2, ss2)[0])
	for t in 60:
		if str(ss2.data.phase) == "input":
			break
		sw2.tick()
	var other := ""
	for c in PuzzlePlates.plates(sw2, ss2):
		var nm := PuzzleSites.symbol_name(int(sw2.devices[c].sym))
		if nm != str(tune2[0]):
			other = nm
	_step(sw2, _plate_sym(sw2, ss2, other))
	_ok("a wrong note: a buzz, the round plays again", PuzzleSites.last_said.contains("wrong")
			and int(ss2.data.round) == 3 and not bool(ss2.solved))
	PuzzlePlates.slow = true
	var t0 := 0
	for t in 120:
		if str(ss2.data.phase) == "input":
			break
		sw2.tick()
		t0 += 1
	PuzzlePlates.slow = false
	_ok("the slower setting plays it slower", t0 >= 3 * PuzzlePlates.SHOW_SLOW, str(t0))
	sw2.free()
	# A plate on its own is a lit pressure plate.
	var w3 := _wiring()
	_cells.clear()
	w3.bodies_fn = func() -> Array: return _bodies
	w3.place_device(Vector3i(0, 0, 0), &"puzzle_plate", false, false)
	_bodies = [Vector3(0.35, 0.14, 0.35)]
	_ticks(w3, 2)
	_ok("a plate alone, stood on: lit, gives 15", bool(w3.devices[Vector3i.ZERO].lit) and w3.output_of(Vector3i.ZERO) == 15)
	_bodies = []
	_ticks(w3, 2)
	_ok("stepped off: dark, nothing", not bool(w3.devices[Vector3i.ZERO].lit) and w3.output_of(Vector3i.ZERO) == 0)
	w3.free()
	# Saved: plates' grid and lit come back.
	var sv := _plate_site("lights_out", 9, 1)
	var vw: MineWiring = sv[0]
	var saved: Variant = JSON.parse_string(JSON.stringify(vw.to_save()))
	var vb := _wiring()
	vb.restore(saved)
	var vs: Dictionary = vb.sites.values()[0]
	var same := true
	for c in PuzzlePlates.plates(vw, sv[1]):
		same = same and vb.devices.has(c) and int(vb.devices[c].gx) == int(vw.devices[c].gx) \
				and bool(vb.devices[c].lit) == bool(vw.devices[c].lit)
	_ok("a plate puzzle saved: its plates, lit or dark, come back", same and PuzzlePlates.plates(vb, vs).size() == PuzzlePlates.plates(vw, sv[1]).size())
	vw.free()
	vb.free()


func _chest() -> void:
	print("chest")
	var w := _wiring()
	_cells.clear()
	var lo := Vector3i(4, 0, 4)
	var hi := Vector3i(5, 2, 5)
	_ok("nothing powered beside a box", not PuzzleSites.powered_beside(w, lo, hi))
	w.place_device(Vector3i(4, 0, 6), &"lever", true, false)
	w.place_device(Vector3i(8, 0, 4), &"lever", true, false)
	w.place_cable(Vector3i(7, 0, 4))
	_ticks(w, 2)
	_ok("a player's lever on beside it: not a puzzle's power", not PuzzleSites.powered_beside(w, lo, hi))
	_ok("nor a powered wire", not PuzzleSites.powered_beside(w, Vector3i(6, 0, 4), Vector3i(6, 2, 5)))
	# A solve brick beside the box at (4..5, 0..2, 4..5): facing -x, its 2x2
	# at x 2..3, z 4..5.
	w.place_device(Vector3i(3, 0, 5), &"solve_brick", false, true, 1)
	var id := PuzzleSites.make_site(w, Vector3i(3, 0, 5), 1, "combination", 3, 0)
	_ticks(w, 2)
	_ok("an unsolved solve brick beside it: not yet", not PuzzleSites.powered_beside(w, lo, hi))
	w.sites[id].solved = true
	w._logic_dirty = true
	_ticks(w, 2)
	_ok("solved: the puzzle's power opens it", PuzzleSites.powered_beside(w, lo, hi))
	var ch := MineChests.new()
	root.add_child(ch)
	var on := [false]
	ch.lock_fn = func(_key: String) -> bool: return not on[0]
	ch.place(Vector3i(10, 0, 10), [], true, &"locked_chest")
	var key := MineChests.key_of(Vector3i(10, 0, 10))
	_ok("a locked chest is locked", ch.locked(key))
	ch.break_chest(key, false)
	_ok("it cannot be broken", ch.chests.has(key))
	ch.place(Vector3i(0, 0, 10), [], true, &"chest")
	_ok("a plain chest is never locked", not ch.locked(MineChests.key_of(Vector3i(0, 0, 10))))
	on[0] = true
	_ok("powered: open", not ch.locked(key))
	on[0] = false
	_ok("and open for good", not ch.locked(key))
	var saved := ch.to_save()
	_ok("saved open", bool(saved[key].get("unlocked", false)))
	ch.restore(saved)
	_ok("open after a load", not ch.locked(key))
	ch.queue_free()
	w.free()


func _items() -> void:
	print("items")
	for id in [&"solve_brick", &"dial", &"clue_tile", &"puzzle_plate", &"locked_chest"]:
		_ok("%s is an item" % id, ItemCatalog.has(id))
	for id in [&"solve_brick", &"dial", &"clue_tile", &"puzzle_plate"]:
		_ok("%s is a device" % id, MineWiring.is_device(id) and ItemCatalog.kind(id) == "device")
	_ok("the locked chest is a chest", ItemCatalog.kind(&"locked_chest") == "chest")
	var listed := WiringGuide.part_ids()
	for id in [&"solve_brick", &"dial", &"clue_tile", &"puzzle_plate", &"locked_chest"]:
		_ok("%s is in the wiring guide" % id, listed.has(id))
