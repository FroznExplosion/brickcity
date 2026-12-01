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
	_w = _wiring()
	_site()
	_clues()
	_seal_and_solve()
	_subtitles()
	_new_seed()
	_save()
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
	var before := PuzzleSites.solution(w, w.sites[id])
	var n0 := (w.sites[id].devs as Array).size()
	var changed := false
	for i in 5:
		w.devices[Vector3i.ZERO].site = id
		_ok("the wrench's turn lays a new puzzle (%d)" % i, w.use_device(Vector3i.ZERO, "turn"))
		changed = changed or PuzzleSites.solution(w, w.sites[id]) != before
	_ok("a different answer", changed)
	_ok("the same number of parts", (w.sites[id].devs as Array).size() == n0)
	_ok("no part of the old puzzle left", _parts(w, &"dial").size() + _parts(w, &"clue_tile").size() == n0)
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


func _chest() -> void:
	print("chest")
	var w := _wiring()
	_cells.clear()
	var lo := Vector3i(4, 0, 4)
	var hi := Vector3i(5, 2, 5)
	_ok("nothing powered beside a box", not PuzzleSites.powered_beside(w, lo, hi))
	w.place_device(Vector3i(3, 0, 4), &"lever", false, false)
	_ticks(w, 2)
	_ok("a lever off beside it: still nothing", not PuzzleSites.powered_beside(w, lo, hi))
	w.use_device(Vector3i(3, 0, 4), "use")
	_ticks(w, 2)
	_ok("the lever on: powered", PuzzleSites.powered_beside(w, lo, hi))
	w.place_device(Vector3i(8, 0, 4), &"lever", true, false)
	w.place_cable(Vector3i(7, 0, 4))
	_ticks(w, 2)
	_ok("a powered wire beside it: powered", PuzzleSites.powered_beside(w, Vector3i(6, 0, 4), Vector3i(6, 2, 5)))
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
	for id in [&"solve_brick", &"dial", &"clue_tile", &"locked_chest"]:
		_ok("%s is an item" % id, ItemCatalog.has(id))
	for id in [&"solve_brick", &"dial", &"clue_tile"]:
		_ok("%s is a device" % id, MineWiring.is_device(id) and ItemCatalog.kind(id) == "device")
	_ok("the locked chest is a chest", ItemCatalog.kind(&"locked_chest") == "chest")
	var listed := WiringGuide.part_ids()
	for id in [&"solve_brick", &"dial", &"clue_tile", &"locked_chest"]:
		_ok("%s is in the wiring guide" % id, listed.has(id))
