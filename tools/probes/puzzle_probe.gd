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
##   sliding    (step 3, MinePuzzles.md 13) the board table: every board's
##              answer, played with the game's move (each piece as far as it
##              goes), brings the key out, in as many moves as it is graded,
##              and a search finds none shorter; laid in the world over many
##              seeds and every difficulty, unsolved, the frame open only at
##              the key's row, each piece's device where the board says;
##              played by RMB (shift + RMB to turn an arrow) the answer solves
##              it; a blocked piece does not move; someone standing in its
##              way stops it; aiming at its back end slides it the other way;
##              a piece is sealed; saved and loaded; a piece alone slides over
##              open ground to the first thing in its way.
##   blocks     the pushable block: RMB pushes it a step away from the one
##              using it, shift + RMB pulls it (not onto them), it steps up
##              onto a plate and presses it (a pressure tile too), never
##              into ground.
##   reset      (MinePuzzles.md 14) every kind has a reset lever by its solve
##              brick; RMB on it lays the puzzle again as it started (a played
##              board, pushed blocks, turned dials back), free, again and
##              again, not once solved; a played site with no player near
##              resets itself after AWAY_TICKS, not before, not while someone
##              is near, not when never played; saved, the countdown resumes.
##   aqueduct   (MinePuzzles.md 15) over many seeds, both fluids, every
##              difficulty: laid unsolved, every tile's walls in the ground
##              where the model says; turned by RMB on its cells (the walls,
##              the channel's floor) by its answer: the walls follow each
##              turn, solved; the water (sources) is in exactly the cells
##              joined to the spout, before and after; right then left is
##              where it was; a tile with someone in it, or a brick of the
##              player's in its channel, will not turn; reset and a new
##              puzzle take its water; lava pours lava; a floor off the
##              course is raised to it; saved and loaded.
##   shape      (MinePuzzles.md 16) over many seeds and difficulties: laid
##              unsolved, the frame's ring of dark stone in the floor, the
##              mural carrying the shape; its studs built a course high in the
##              frame solve it (the ground's change wakes the check), moved
##              anywhere in the frame too; turned: yes at 0-1, no at 2; a stud
##              more or less does not; a second course on top does not
##              matter; the frame's studs are the player's (not sealed);
##              the reset lever clears a half-built shape; saved.
##   statues    (MinePuzzles.md 17) knight's path, queens, point the statues
##              over many seeds and difficulties: laid unsolved; solved the
##              player's way (RMB a statue to pick it up, RMB a square of the
##              floor; RMB an idol to turn it); a knight's path is the fewest
##              moves over safe squares; a non-L move refused, a sunk square
##              sends the knight back to its start; a fixed queen will not
##              lift, a taken square is refused; an idol turned right then
##              left is as it was; saved and loaded (the pieces' kinds).
##   mirrors    (MinePuzzles.md 18, on the wiring's laser parts) over many
##              seeds and difficulties: laid unsolved (a beam ends on no
##              receiver or not on all); the mirrors flipped by RMB to their
##              answer: every receiver lit, solved; a body in a beam cuts it
##              (not solved while it stands there); a flip counts as playing
##              it; the parts are sealed; saved and loaded.
##   weights    (MinePuzzles.md 19) the weight plate's level: nothing 0, a
##              body 7, a jug by its filling (1 / 5 / 9 / 8 / 15), a block
##              15, at most 15, given out as power; the jug filled from a
##              bucket (three tiles a half, the bucket left with less) and
##              with sand (one used), never both, full is full, tipped out;
##              over many seeds the site's plan (jugs filled the player's way,
##              the player standing where it says) solves it once held, not
##              before; its well is real water, taken away by a reset.
##   note       a note brick: power on plays its note once (subtitle,
##              lit), held on it buzzes every second after the first, off is
##              quiet, on again a note again.
##   circuits   (MinePuzzles.md 20) read and fix, over many seeds and
##              difficulties: the circuit laid so the REAL lamp (the wiring's
##              gates, ticked) lights for exactly the lever settings the model
##              says, every setting flipped by RMB; read: off with every lever
##              off, solved by its lit setting; fix: wrong to start, the
##              sockets set by RMB to the answer solve it; a sealed gate is
##              not turned by the wrench; saved and loaded.
##   sokoban    (MinePuzzles.md 21) the level table (every answer, pushed by
##              the game's rules, solves its level in its graded pushes; a
##              search finds none shorter; mirrored still solves); the rules
##              (a push refused when it would shut the player in, into a wall,
##              or with nowhere behind to stand); laid in the world over many
##              seeds and difficulties, walls and crates where the model says,
##              solved by RMB from right behind and only by the last push; not
##              from a diagonal, never pulled; sealed; saved part way and
##              loaded; the reset lever; a crate alone pushed, not pulled.
##   knight room (MinePuzzles.md 21.4) a room site: 36 studs, its walls
##              and entrance, the pit and its floor, all sealed; a placed
##              solve brick never lays a room; the wrench into a room and out
##              (its walls cleared, its pit filled); over many seeds, landed
##              along the answer by feet: every tile but the knight's moves
##              opens, the gold tile solves it; a cross or a non-L landing
##              gives way, the pit keeps the board open until the entrance,
##              then it shuts; saved and loaded part way; the reset lever.
##   crate jam  (MinePuzzles.md 21.5) the board table (every answer, pushed by
##              the game's rules, opens the exit in its graded pushes, none
##              shorter, none open at the start, mirrored too; every grade
##              filled); the rules (shut, behind, blocked, a square a push);
##              laid in the world: the room's walls, margin, entrance and exit
##              gaps, the step outside the exit, the marks, the tablet, the
##              crates where the model says, sealed; refused from beside it,
##              from on top, a pull; the exit stood on while shut (climbed
##              over) does nothing; saved part way and loaded, the rest of the
##              answer opens the way and the exit square solves it; the reset
##              lever; 12 seeds by RMB from behind, solved only on the exit
##              after the last push; a shutting push refused; a crate alone.
##   water levels (MinePuzzles.md 21.6) the model's rules (levelling with a
##              course left, the sill, full, falling in below the sill, the
##              pump); 36 rooms over every difficulty: each answer the fewest,
##              in its grade, not at the goal to start, the water conserved;
##              laid in the world (a stand-in fluid counting tiles): the tanks,
##              glass fronts, gold marks, the cistern dug, sealed, the water as
##              the model says, the wheels, gauges and tablet; the answer by
##              RMB, each run's tiles moved and conserved, solved only by the
##              last; a wheel while water runs, a wheel that moves nothing; the
##              tanks closed to a block and a bucket until solved; saved part
##              way and loaded; the reset lever.
##   timing     (MinePuzzles.md 21.9) meet the pulse, over many seeds and
##              difficulties: the buttons pressed by RMB at the plan's ticks:
##              the REAL AND lamp lights and it is solved; one press late by
##              a pulse's length: never lit, not solved; a held delay is not
##              stepped by RMB. Beat the timer: a room; the button starts
##              the timer (its own seconds), every lever by RMB solves it and
##              stops it; one short at 0: the levers fall back, not solved,
##              again from the button solves it; levers thrown before the
##              start fall back on it; the slower setting doubles the
##              seconds; a held timer is not stepped; saved and loaded.
##   compare    (MinePuzzles.md 21.10) chain: over many seeds, its relations
##              met by a handful of fillings at most, none with the jugs
##              empty; the REAL lamps light exactly as the model for random
##              fillings; its answer filled by RMB solves it once held, not
##              before; a held comparator is not stepped. Balance: the two
##              lamps of a pair as the scale says, the sealed jug refuses a
##              bucket, its answer (or standing on the bare plate) solves it.
##   temple     (MinePuzzles.md 21.11) the plan: same seed same temple, 2-4
##              halls, never easier deeper, a room only last; laid (three
##              combination halls): the shrine's floor, the stair a course
##              down every 2 studs to the halls' floor, each hall's site in
##              its hall, a door shut and bound in each wall after a hall,
##              every hall past the first sealed (a guard) and the chamber
##              too; a wrong move puts the hall's trap channel on (its
##              receiver 15) and off again; the first hall solved: its door
##              opens, the next hall's seal lifts, the one after stays; saved
##              and loaded, the same; the queue lays a piece a call and is
##              saved.
##   weigh      hold them down and sum, over many seeds: laid unsolved, their
##              plan of pushes (and the plate to stand on) solves them, the
##              plan short of its last push does not, a sum must be held.

var _pass := 0
var _fail := 0
var _cells := {}   # Vector3i -> material (0 air); absent: solid under y 0
var _bodies: Array = []
var _w: MineWiring = null


func _ok(what: String, cond: bool, detail: String = "") -> void:
	# The parts' index (MineWiring._index) right after every step, pushes and turns too.
	for n in root.get_children():
		if n is MineWiring and (n as MineWiring).index_wrong() != "":
			_fail += 1
			print("  FAIL the parts' index, at: %s -- %s" % [what, (n as MineWiring).index_wrong()])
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
	w.mark_fn = func(_lo: Vector3i, _hi: Vector3i, _mat: int) -> int: return 0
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
	_sliding()
	_blocks()
	_weigh()
	_aqueduct()
	_shape()
	_statues()
	_mirrors()
	_weights()
	_note()
	_circuits()
	_circuit_wires()
	_timing()
	_compare()
	_gears()
	_temple()
	_sokoban()
	_knight_room()
	_crate_jam()
	_water_levels()
	_stones()
	_roll()
	_hints()
	_temple_loot()
	_fixed_channel()
	_reset()
	_items()
	_w.queue_free()
	PuzzleSites.boxes = []
	print("PUZZLE-PROBE %s (%d ok, %d fail)" % ["PASS" if _fail == 0 else "FAIL", _pass, _fail])
	quit(0 if _fail == 0 else 1)


## A temple's or dungeon's site keeps its channel (the door's receiver was
## laid on it): RMB on its solve brick is refused, and one retuned before
## that rule (the user's temple, 2026-12-22) gets its channel back.
func _fixed_channel() -> void:
	print("fixed channel")
	_cells.clear()
	var w := _wiring()
	w.place_device(Vector3i(0, 0, 0), &"solve_brick", false, true, 2, 5)
	var id := PuzzleSites.make_site(w, Vector3i(0, 0, 0), 2, "combination", 3, 1)
	var s: Dictionary = w.sites[id]
	_ticks(w, 2)
	var door := Vector3i(-20, 0, -20)
	w.place_device(door, &"wire_receiver", false, true, 0, int(s.channel))
	s["guard"] = []
	PuzzleSites.reseal(w)
	_ok("the door's receiver is bound to the site", int(w.devices[door].get("bound", -1)) == id)
	var ch := int(s.channel)
	_ok("RMB on its solve brick is refused", not w.use_device(Vector3i(0, 0, 0), "use")
			and int(w.devices[Vector3i(0, 0, 0)].setting) == ch)
	# As the old rule left it: the brick and the site on another channel.
	w.devices[Vector3i(0, 0, 0)].setting = (ch + 9) % 64
	s.channel = (ch + 9) % 64
	s.erase("chan_ok")
	PuzzleSites.reseal(w)
	_ticks(w, 2)
	_ok("a retuned site gets its door's channel back (%d, was %d)" % [int(s.channel), ch], int(s.channel) == ch
			and int(w.devices[Vector3i(0, 0, 0)].setting) == ch)
	s.solved = true
	w._logic_dirty = true
	_ticks(w, 3)
	_ok("solved, its door's channel is on", int((w.puzzle_chan as Dictionary).get(ch, 0)) > 0)
	w.free()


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
			if lines[1].begins_with("= "):   # "= 6"
				known[name] = int(lines[1].substr(2))
				todo.erase(t)
				continue
			# "is 3 LESS" / "than WHITE CROSS"
			var p := lines[1].split(" ")
			var other := lines[2].trim_prefix("than ") if lines.size() > 2 else ""
			if p.size() == 3 and known.has(other):
				known[name] = int(known[other]) + (int(p[1]) if p[2] == "MORE" else -int(p[1]))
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
				any_relative = any_relative or str(w.devices[c].text).contains(" MORE") or str(w.devices[c].text).contains(" LESS")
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
		var all := 0
		for it in [&"dial", &"clue_tile", &"puzzle_plate", &"push_block", &"sokoban_crate", &"knight_tile", &"jam_crate", &"jam_crate_long", &"sluice_wheel", &"water_gauge", &"slide_piece", &"slide_piece_long", &"slide_key", &"reset_lever", &"statue", &"laser", &"mirror", &"laser_receiver", &"weight_plate", &"jug", &"number_display", &"lever", &"lamp", &"and_gate",
				&"or_gate", &"xor_gate", &"not_gate", &"button", &"timer_brick", &"pulse", &"delay", &"comparator",
				&"motor", &"speedometer", &"shaft", &"cog", &"large_cog", &"water_wheel", &"hint_stone", &"stone_plinth", &"roll_ball"]:
			all += _parts(w, it).size()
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
	for id in [&"solve_brick", &"dial", &"clue_tile", &"puzzle_plate", &"locked_chest", &"slide_piece",
			&"slide_piece_long", &"slide_key", &"push_block", &"sokoban_crate", &"reset_lever", &"statue", &"jug", &"note_brick",
			&"hint_stone", &"stone_plinth", &"roll_ball"]:
		_ok("%s is an item" % id, ItemCatalog.has(id))
	for id in [&"solve_brick", &"dial", &"clue_tile", &"puzzle_plate", &"slide_piece", &"slide_piece_long",
			&"slide_key", &"push_block", &"sokoban_crate", &"reset_lever", &"statue", &"jug", &"note_brick",
			&"hint_stone", &"stone_plinth", &"roll_ball"]:
		_ok("%s is a device" % id, MineWiring.is_device(id) and ItemCatalog.kind(id) == "device")
	_ok("the locked chest is a chest", ItemCatalog.kind(&"locked_chest") == "chest")
	var listed := WiringGuide.part_ids()
	for id in [&"solve_brick", &"dial", &"clue_tile", &"puzzle_plate", &"locked_chest", &"slide_piece",
			&"slide_piece_long", &"slide_key", &"push_block", &"sokoban_crate", &"reset_lever", &"statue", &"jug", &"note_brick",
			&"hint_stone", &"stone_plinth", &"roll_ball"]:
		_ok("%s is in the wiring guide" % id, listed.has(id))


# --- step 3 (Docs/MinePuzzles.md 13) ------------------------------------------

## A piece's cells as the board says, and as its device lies.
func _piece_cells_ok(w: MineWiring, s: Dictionary) -> String:
	var pieces: Array = s.data.pieces
	for n in pieces.size():
		var c := PuzzleSlide.device_of(w, s, n)
		if not w.devices.has(c):
			return "piece %d has no device" % n
		var rect := PuzzleSlide._rect(w, s, pieces[n])
		var lo: Vector3i = rect[0]
		var hi: Vector3i = rect[1]
		var want := (hi.x - lo.x + 1) * (hi.y - lo.y + 1) * (hi.z - lo.z + 1)
		var cells := w.cells_of(c, w.devices[c].item, int(w.devices[c].facing))
		if cells.size() != want:
			return "piece %d: %d cells, the board says %d" % [n, cells.size(), want]
		for k in cells:
			if k.x < lo.x or k.y < lo.y or k.z < lo.z or k.x > hi.x or k.y > hi.y or k.z > hi.z:
				return "piece %d: cell %s outside %s..%s" % [n, k, lo, hi]
	return ""


## Play board move [n, way] the player's way: shift + RMB first when its arrow
## points the other way, then RMB.
func _play_move(w: MineWiring, s: Dictionary, m: Array) -> bool:
	var n := int(m[0])
	var c := PuzzleSlide.device_of(w, s, n)
	var axis := int(s.data.pieces[n][3])
	if PuzzleSlide._way(w, s, axis, int(w.devices[c].facing)) != int(m[1]):
		w.use_device(c, "use2")
		c = PuzzleSlide.device_of(w, s, n)
	return w.use_device(c, "use")


func _sliding() -> void:
	print("sliding")
	var table := PuzzleSlide.table()
	var by_grade := [0, 0, 0]
	var ok_all := true
	var bad := ""
	for b in table:
		var end := PuzzleSlide.play(b.pieces, b.solution)
		if not PuzzleSlide.at_exit(end, 1) or (b.solution as Array).size() != int(b.moves) \
				or PuzzleSlide.at_exit(b.pieces, 1):
			ok_all = false
			bad = "board %s" % str(b.pieces)
		for gi in 3:
			if int(b.moves) >= int(PuzzleSlide.GRADES[gi][0]) and int(b.moves) <= int(PuzzleSlide.GRADES[gi][1]):
				by_grade[gi] += 1
	_ok("the board table: %d boards, every grade has some %s" % [table.size(), str(by_grade)],
			table.size() >= 60 and by_grade.all(func(n): return n >= 5))
	_ok("every board's answer, played with the game's move, brings the key out in its graded moves", ok_all, bad)
	# The fewest: a search over the game's move finds none shorter (a sample).
	ok_all = true
	for i in range(0, table.size(), maxi(1, table.size() / 12)):
		var b: Dictionary = table[i]
		var found := PuzzleSlide.solve(b.pieces)
		if found.size() != int(b.moves):
			ok_all = false
			bad = "board %d: graded %d, search %d" % [i, int(b.moves), found.size()]
	_ok("a search finds no shorter answer (every 12th board)", ok_all, bad)
	# Mirrored and flipped, the answer still solves.
	var b0: Dictionary = table[table.size() - 1]
	ok_all = true
	for mx in [false, true]:
		for fy in [false, true]:
			var t := PuzzleSlide.transform(b0.pieces, b0.solution, mx, fy)
			ok_all = ok_all and PuzzleSlide.at_exit(PuzzleSlide.play(t[0], t[1]), int(t[2])) \
					and not PuzzleSlide.at_exit(t[0], int(t[2]))
	_ok("mirrored or flipped, a board's answer still solves it", ok_all)
	# In the world, every difficulty, many seeds, solved by RMB.
	ok_all = true
	var laid := 0
	for diff in [0, 1, 2]:
		for sd in 8:
			var ws := _plate_site("sliding", sd * 7 + diff, diff)
			var w: MineWiring = ws[0]
			var sl: Dictionary = ws[1]
			laid += 1
			var why := _piece_cells_ok(w, sl)
			if why == "" and (bool(sl.solved) or PuzzleSlide.check(w, sl)):
				why = "starts solved"
			var g: Array = PuzzleSlide.GRADES[diff]
			if why == "" and (int(sl.data.moves) < int(g[0]) or int(sl.data.moves) > int(g[1])):
				why = "graded %d for difficulty %d" % [int(sl.data.moves), diff]
			if why == "":
				for m in PuzzleSites.solution(w, sl):
					if not _play_move(w, sl, m):
						why = "move %s did not go" % str(m)
						break
				_ticks(w, 2)
				if why == "" and not bool(sl.solved):
					why = "not solved by its answer"
				if why == "":
					why = _piece_cells_ok(w, sl)
			if why != "":
				ok_all = false
				bad = "seed %d diff %d: %s" % [sd * 7 + diff, diff, why]
			w.free()
	_ok("laid in the world (%d boards): unsolved, devices where the board says; RMB plays its answer, solved" % laid,
			ok_all, bad)
	# One board looked at closely.
	var one := _plate_site("sliding", 5, 1)
	var w: MineWiring = one[0]
	var s: Dictionary = one[1]
	var key: Array = s.data.pieces[0]
	var exit := int(s.data.exit)
	var gap_u := PuzzleSites.SIZE - 1 if exit > 0 else 0
	var gap := PuzzleSites.at(w, s, gap_u, 1 + int(key[1]) * PuzzleSlide.SQ + 1)
	var wall := PuzzleSites.at(w, s, gap_u, 1 + ((int(key[1]) + 3) % 6) * PuzzleSlide.SQ + 1)
	var back := PuzzleSites.at(w, s, PuzzleSites.SIZE - 1 - gap_u, 1 + int(key[1]) * PuzzleSlide.SQ + 1)
	_ok("the frame: open at the key's row on the exit side, closed elsewhere and opposite",
			not w._solid(gap) and w._solid(wall) and w._solid(back), "%s %s %s" % [gap, wall, back])
	var c0 := PuzzleSlide.device_of(w, s, 0)
	_ok("a piece is sealed: it cannot be taken", not w.remove_device(c0, false) and w.devices.has(c0))
	# Turn an arrow: the same cells, the other facing.
	var f0 := int(w.devices[c0].facing)
	var cells0 := w.cells_of(c0, w.devices[c0].item, f0)
	cells0.sort()
	w.use_device(c0, "use2")
	var c1 := PuzzleSlide.device_of(w, s, 0)
	var cells1 := w.cells_of(c1, w.devices[c1].item, int(w.devices[c1].facing))
	cells1.sort()
	_ok("shift + RMB turns the arrow round: the same cells, facing the other way",
			cells0 == cells1 and int(w.devices[c1].facing) == PuzzleSites.SIDES.find(-PuzzleSites.SIDES[f0]))
	# A piece that cannot go: nothing moves, a subtitle says so.
	var stuck := -1
	var stuck_way := 0
	var free_n := -1
	var free_way := 0
	for n in (s.data.pieces as Array).size():
		for sg in [1, -1]:
			var k := PuzzleSlide.reach(s.data.pieces, n, sg)
			if k == 0 and stuck < 0:
				stuck = n
				stuck_way = sg
			if k > 0 and free_n < 0:
				free_n = n
				free_way = sg
	var before := str(s.data.pieces)
	_play_move(w, s, [stuck, stuck_way])
	_ok("a piece that cannot go that way stays, '[thunk ...]'",
			str(s.data.pieces) == before and PuzzleSites.last_said.begins_with("[thunk"), PuzzleSites.last_said)
	# Someone standing in the way stops it.
	var nxt := PuzzleSlide.moved(s.data.pieces, free_n, free_way, 1)
	var r := PuzzleSlide._rect(w, s, nxt[free_n])
	var lo: Vector3i = r[0]
	var hi: Vector3i = r[1]
	var p: Array = s.data.pieces[free_n]
	# The square it would enter first: the far end of its next place.
	var sq := PuzzleSlide.squares(nxt[free_n])
	var enter: Vector2i = sq[sq.size() - 1] if free_way > 0 else sq[0]
	var ec := PuzzleSites.at(w, s, 1 + enter.x * 3 + 1, 1 + enter.y * 3 + 1)
	_bodies = [Vector3((ec.x + 0.5) * 0.35, ec.y * 0.14, (ec.z + 0.5) * 0.35)]
	before = str(s.data.pieces)
	_play_move(w, s, [free_n, free_way])
	_ok("someone standing in its way: it does not slide into them", str(s.data.pieces) == before,
			"%s -> %s (%s..%s)" % [before, str(s.data.pieces), lo, hi])
	_bodies = []
	# Aimed at its back end: the arrow turns round and it slides that way.
	var cf := PuzzleSlide.device_of(w, s, free_n)
	if PuzzleSlide._way(w, s, int(p[3]), int(w.devices[cf].facing)) == free_way:
		w.use_device(cf, "use2")   # its arrow away from where it can go
		cf = PuzzleSlide.device_of(w, s, free_n)
	var box := w.device_box(cf)
	var fr: Vector3i = PuzzleSites.SIDES[int(w.devices[cf].facing)]
	PuzzleSites.use_at = box.get_center() - Vector3(fr) * (box.size.x if fr.x != 0 else box.size.z) * 0.4
	var at0 := int(p[int(p[3])])
	w.use_device(cf, "use")
	PuzzleSites.use_at = Vector3.INF
	var at1 := int(s.data.pieces[free_n][int(p[3])])
	_ok("RMB on a piece's back end: it slides the other way (the way it can)",
			signi(at1 - at0) == free_way and _piece_cells_ok(w, s) == "", "%d -> %d, way %d" % [at0, at1, free_way])
	# Saved and loaded: the board, the pieces' devices.
	var saved: Variant = JSON.parse_string(JSON.stringify(w.to_save()))
	var wb := _wiring()
	wb.restore(saved)
	var sb: Dictionary = wb.sites.values()[0]
	_ok("saved and loaded: the board and its pieces", str(sb.kind) == "sliding"
			and str(sb.data.pieces) == str(s.data.pieces) and _piece_cells_ok(wb, sb) == ""
			and int(sb.data.exit) == exit, _piece_cells_ok(wb, sb))
	var ws2 := []
	for m in PuzzleSlide.solve(sb.data.pieces, int(sb.data.exit)):
		ws2.append(_play_move(wb, sb, m))
	_ticks(wb, 2)
	_ok("and still solves (a search from where it was left, played by RMB)", bool(sb.solved) and not ws2.has(false))
	wb.free()
	w.free()
	# A piece alone slides over open ground to the first thing in its way.
	var w2 := _wiring()
	_cells.clear()
	_bodies = []
	w2.place_device(Vector3i(0, 0, 0), &"slide_piece", false, false, 0)
	var moved_to := Vector3i(1 << 30, 0, 0)
	w2.use_device(Vector3i(0, 0, 0), "use")
	for c in w2.devices:
		moved_to = c
	_ok("a piece alone slides along its arrow, as far as it reaches on open ground",
			moved_to == Vector3i(PuzzleSlide.LONE_REACH, 0, 0), str(moved_to))
	w2.place_device(moved_to + Vector3i(6 + 4, 0, 0), &"lever", false, false)
	w2.use_device(moved_to, "use")
	_ok("and stops at the first thing in its way", w2.devices.has(moved_to + Vector3i(4, 0, 0)))
	w2.free()


func _blocks() -> void:
	print("blocks")
	var w := _wiring()
	_cells.clear()
	w.bodies_fn = func() -> Array: return _bodies
	_ok("a block placed on the ground", w.place_device(Vector3i(0, 0, 0), &"push_block", false, false))
	var zc := w.device_box(Vector3i(0, 0, 0)).get_center().z
	# The player at -x of it: RMB pushes it +x a step.
	_bodies = [Vector3(-1.0, 0.0, zc)]
	w.use_device(Vector3i(0, 0, 0), "use")
	_ok("RMB pushes it a step away from the player", w.devices.has(Vector3i(PuzzleBlocks.STEP, 0, 0)))
	_bodies = [Vector3(0.2, 0.0, zc)]
	w.use_device(Vector3i(PuzzleBlocks.STEP, 0, 0), "use2")
	_ok("shift + RMB will not pull it onto the player", w.devices.has(Vector3i(PuzzleBlocks.STEP, 0, 0))
			and PuzzleSites.last_said == "[step back to pull it]", PuzzleSites.last_said)
	_bodies = [Vector3(-1.2, 0.0, zc)]
	w.use_device(Vector3i(PuzzleBlocks.STEP, 0, 0), "use2")
	_ok("stepped back: it pulls a step towards them", w.devices.has(Vector3i(0, 0, 0)))
	# Up onto a plate: it presses it.
	w.place_device(Vector3i(PuzzleBlocks.STEP, 0, 0), &"puzzle_plate", false, false)
	_bodies = [Vector3(-1.2, 0.0, zc)]
	w.use_device(Vector3i(0, 0, 0), "use")
	_ok("it steps up onto a plate", w.devices.has(Vector3i(PuzzleBlocks.STEP, 1, 0)))
	_bodies = []
	_ticks(w, 2)
	var pl := Vector3i(PuzzleBlocks.STEP, 0, 0)
	_ok("its weight presses the plate: lit, 15", bool(w.devices[pl].lit) and w.output_of(pl) == 15)
	# And down off it again, the plate let go.
	_bodies = [Vector3(-0.2, 0.0, zc)]
	w.use_device(Vector3i(PuzzleBlocks.STEP, 1, 0), "use")
	_bodies = []
	_ticks(w, 2)
	_ok("pushed off: down to the ground, the plate dark", w.devices.has(Vector3i(2 * PuzzleBlocks.STEP, 0, 0))
			and not bool(w.devices[pl].lit))
	# A pressure tile is pressed too.
	w.place_device(Vector3i(0, 0, 6), &"pressure_tile", false, false)
	w.place_device(Vector3i(0, 1, 6), &"push_block", false, true)
	_ticks(w, 2)
	_ok("a block on a pressure tile presses it", w.output_of(Vector3i(0, 0, 6)) == 15)
	# Not into ground.
	for y in 3:
		_cells[Vector3i(3 * PuzzleBlocks.STEP, y, 0)] = 1
	_bodies = [Vector3(1.0, 0.0, zc)]
	w.use_device(Vector3i(2 * PuzzleBlocks.STEP, 0, 0), "use")
	_ok("never into ground: it will not budge", w.devices.has(Vector3i(2 * PuzzleBlocks.STEP, 0, 0))
			and PuzzleSites.last_said == "[it will not budge]", PuzzleSites.last_said)
	_bodies = []
	w.free()


## Push block i of a weighing site by a grid step (dx, dy).
func _push_plan(w: MineWiring, s: Dictionary, m: Array) -> bool:
	var c := PuzzlePlates.block_of(w, s, int(m[0]))
	var f := int(s.facing)
	var dir: Vector3i = PuzzleSites.SIDES[w.right_of(f)] * int(m[1]) + PuzzleSites.SIDES[f] * int(m[2])
	return PuzzleBlocks.push(w, c, dir)


func _weigh() -> void:
	print("weigh")
	for kind in ["hold_down", "sum"]:
		var ok_all := true
		var bad := ""
		var n := 0
		for diff in [0, 1, 2]:
			for sd in 8:
				var ws := _plate_site(kind, sd * 11 + diff, diff)
				var w: MineWiring = ws[0]
				var s: Dictionary = ws[1]
				n += 1
				var why := ""
				var sol: Array = PuzzleSites.solution(w, s)
				var stand: Array = []
				var plan: Array = []
				for m in sol:
					if str(m[0]) == "stand":
						stand = [int(m[1]), int(m[2])]
					else:
						plan.append(m)
				if bool(s.solved):
					why = "starts solved"
				if kind == "hold_down" and plan.is_empty():
					why = "no pushes to do"
				for i in plan.size():
					if why != "":
						break
					if not _push_plan(w, s, plan[i]):
						why = "push %s did not go (%s)" % [str(plan[i]), PuzzleSites.last_said]
					if i == plan.size() - 2 and kind == "hold_down":
						_ticks(w, PuzzlePlates.HOLD + 2)
						if bool(s.solved):
							why = "solved before the last push"
				if why == "" and not stand.is_empty():
					var pc := _plate_at(w, s, stand)
					var bx := w.device_box(pc)
					_bodies = [Vector3(bx.get_center().x, bx.end.y, bx.get_center().z)]
					_ticks(w, PuzzlePlates.HOLD - 4)
					if bool(s.solved):
						why = "a sum solved before it was held"
				if why == "":
					_ticks(w, PuzzlePlates.HOLD + 2)
					if not bool(s.solved):
						why = "not solved by its plan"
				_bodies = []
				if why != "":
					ok_all = false
					bad = "%s seed %d diff %d: %s" % [kind, sd * 11 + diff, diff, why]
				w.free()
		_ok("%s (%d puzzles): laid unsolved, the plan of pushes solves it, not before its last push%s"
				% [kind, n, " (and held)" if kind == "sum" else ""], ok_all, bad)
	# A sum: its plates show numbers; the tablet names the target.
	var ws := _plate_site("sum", 3, 1)
	var w: MineWiring = ws[0]
	var s: Dictionary = ws[1]
	var nums := PuzzlePlates.plates(w, s).all(func(c): return w.devices[c].has("num"))
	var tab := ""
	for c in s.devs:
		if w.devices[c].item == &"clue_tile":
			tab = str(w.devices[c].text)
	_ok("sum: every plate has a number, the tablet the target", nums and tab.contains(str(int(s.data.target))), tab)
	w.free()


func _lever_of(w: MineWiring, s: Dictionary) -> Vector3i:
	for c in s.devs:
		if w.devices.has(c) and w.devices[c].item == &"reset_lever":
			return c
	return Vector3i(1 << 30, 0, 0)


func _reset() -> void:
	print("reset")
	var ok_all := true
	for kind in PuzzleSites.KINDS:
		var ws := _plate_site(kind, 4, 1)
		var w: MineWiring = ws[0]
		var lv := _lever_of(w, ws[1])
		ok_all = ok_all and w.devices.has(lv) and PuzzleSites.device_sealed(w, lv)
		w.free()
	_ok("every kind lays a reset lever by its solve brick, sealed with it", ok_all)
	# A board played, then reset by RMB: back as it started, still solvable.
	var ws := _plate_site("sliding", 12, 1)
	var w: MineWiring = ws[0]
	var s: Dictionary = ws[1]
	var start := str(s.data.pieces)
	var sol: Array = PuzzleSites.solution(w, s)
	for i in mini(3, sol.size() - 1):
		_play_move(w, s, sol[i])
	_ok("played: the board has moved", str(s.data.pieces) != start and bool(s.moved))
	var r0 := PuzzleSites.resets
	_ok("RMB on the reset lever", w.use_device(_lever_of(w, s), "use"))
	_ok("the board is back as it started, every piece where it says", str(s.data.pieces) == start
			and _piece_cells_ok(w, s) == "" and PuzzleSites.resets == r0 + 1 and not bool(s.moved))
	_ok("the subtitle says so", PuzzleSites.last_said.contains("sets itself back"), PuzzleSites.last_said)
	_ok("free, and again", w.use_device(_lever_of(w, s), "use") and PuzzleSites.resets == r0 + 2)
	for m in sol:
		_play_move(w, s, m)
	_ticks(w, 2)
	_ok("after a reset its answer still solves it", bool(s.solved))
	w.use_device(_lever_of(w, s), "use")
	_ok("solved: the lever resets nothing", bool(s.solved) and PuzzleSites.resets == r0 + 2
			and PuzzleSites.last_said.contains("stays solved"))
	w.free()
	# Blocks pushed, dials turned: back too.
	var wb := _plate_site("hold_down", 7, 1)
	var bw: MineWiring = wb[0]
	var bs: Dictionary = wb[1]
	var plan: Array = PuzzleSites.solution(bw, bs)
	var bi := int(plan[0][0])
	var b0 := PuzzlePlates.block_of(bw, bs, bi)
	_push_plan(bw, bs, plan[0])
	var moved_away: bool = not bw.devices.has(b0) or bw.devices[b0].item != &"push_block"
	bw.use_device(_lever_of(bw, bs), "use")
	_ok("hold down: a pushed block is back where it started", moved_away and PuzzlePlates.block_of(bw, bs, bi) == b0,
			"pushed %s, at %s, was %s, plan %s" % [moved_away, PuzzlePlates.block_of(bw, bs, bi), b0, str(plan[0])])
	bw.free()
	var wc := _plate_site("combination", 7, 1)
	var cw: MineWiring = wc[0]
	var cs: Dictionary = wc[1]
	var dial := _parts(cw, &"dial")[0] as Vector3i
	var d0 := int(cw.devices[dial].setting)
	cw.use_device(dial, "use")
	cw.use_device(_lever_of(cw, cs), "use")
	_ok("combination: a turned dial is back", int(cw.devices[dial].setting) == d0)
	cw.free()
	# Left alone: resets itself after AWAY_TICKS with no player near.
	var wa := _plate_site("sliding", 12, 1)
	var aw: MineWiring = wa[0]
	var a_s: Dictionary = wa[1]
	var a_start := str(a_s.data.pieces)
	var r1 := PuzzleSites.resets
	var mid := (Vector3(a_s.lo) + Vector3(a_s.hi)) * 0.5 * 0.35
	_ticks(aw, PuzzleSites.AWAY_TICKS + 5)
	_ok("never played: no reset however long", PuzzleSites.resets == r1)
	_play_move(aw, a_s, PuzzleSites.solution(aw, a_s)[0])
	var played := str(a_s.data.pieces)
	_bodies = [Vector3(mid.x, 0.0, mid.z)]   # the player on the board
	_ticks(aw, PuzzleSites.AWAY_TICKS + 5)
	_ok("played, a player near: it waits", str(a_s.data.pieces) == played)
	_bodies = [Vector3(mid.x + 40.0, 0.0, mid.z)]   # gone, still in loaded range
	_ticks(aw, PuzzleSites.AWAY_TICKS - 10)
	_ok("gone a while: not yet", str(a_s.data.pieces) == played)
	# Saved part way: the countdown starts again after a load, the board kept.
	var saved: Variant = JSON.parse_string(JSON.stringify(aw.to_save()))
	_ticks(aw, 20)
	_ok("gone long enough: it set itself back", str(a_s.data.pieces) == a_start and not bool(a_s.moved))
	var lb := _wiring()
	lb.bodies_fn = func() -> Array: return _bodies
	lb.restore(saved)
	var ls: Dictionary = lb.sites.values()[0]
	_ok("saved played: still played after a load", bool(ls.moved) and str(ls.data.pieces) == played)
	_bodies = [Vector3(mid.x + 200.0, 0.0, mid.z)]   # far past the loaded range
	_ticks(lb, PuzzleSites.AWAY_TICKS + 5)
	_ok("too far for its ground to be loaded: it waits", str(ls.data.pieces) == played)
	_bodies = [Vector3(mid.x + 60.0, 0.0, mid.z)]
	_ticks(lb, 2)
	_ok("back within range: it resets", str(ls.data.pieces) == a_start)
	_bodies = []
	lb.free()
	aw.free()


# --- step 4: the aqueduct (Docs/MinePuzzles.md 15) ----------------------------

var _wet := {}   # course cell -> fluid (the probe's water)


func _aq_site(kind: String, sd: int, diff := 1, y := 0) -> Array:
	_wet.clear()
	PuzzleAqueduct.place_fn = func(c: Vector3i, fl: int) -> void: _wet[c] = fl
	PuzzleAqueduct.remove_fn = func(c: Vector3i) -> void: _wet.erase(c)
	var w := _wiring()
	_cells.clear()
	_bodies = []
	w.bodies_fn = func() -> Array: return _bodies
	if y > 0:
		_fill(Vector3i(-40, 0, -40), Vector3i(40, y - 1, 40), 1)
	w.place_device(Vector3i(0, y, 0), &"solve_brick", false, true, 0)
	var id := PuzzleSites.make_site(w, Vector3i(0, y, 0), 0, kind, sd, diff)
	_ticks(w, 2)
	return [w, w.sites[id]]


## "" when every tile's walls in the ground are the model's.
func _aq_walls_ok(w: MineWiring, s: Dictionary) -> String:
	for j in PuzzleAqueduct.N:
		for i in PuzzleAqueduct.N:
			var o := PuzzleAqueduct._tile_uv(i, j)
			var shut := {}
			for r in PuzzleAqueduct.walls(PuzzleAqueduct.open_of(s, i, j)):
				for a in range(int(r[0]), int(r[2]) + 1):
					for b in range(int(r[1]), int(r[3]) + 1):
						shut[Vector2i(a, b)] = true
			for a in PuzzleAqueduct.T:
				for b in PuzzleAqueduct.T:
					var c := PuzzleAqueduct._at(w, s, o.x + a, o.y + b, 1)
					if w._solid(c) != shut.has(Vector2i(a, b)):
						return "tile %d,%d cell %d,%d: ground %s, model %s" % [i, j, a, b, w._solid(c), shut.has(Vector2i(a, b))]
	return ""


func _aq_wet_ok(w: MineWiring, s: Dictionary) -> String:
	var want := {}
	for c in PuzzleAqueduct.wet_cells(w, s):
		want[c] = true
	if want.size() != _wet.size():
		return "%d wet, %d want" % [_wet.size(), want.size()]
	for c in want:
		if not _wet.has(c):
			return "%s dry" % c
	return ""


## A cell of tile (i, j) to RMB: its corner wall (always a wall).
func _aq_cell(w: MineWiring, s: Dictionary, i: int, j: int) -> Vector3i:
	var o := PuzzleAqueduct._tile_uv(i, j)
	return PuzzleAqueduct._at(w, s, o.x, o.y, 1)


func _aqueduct() -> void:
	print("aqueduct")
	var ok_all := true
	var bad := ""
	var n := 0
	for kind in ["aqueduct", "lava_aqueduct", "wheel_aqueduct"]:
		for diff in [0, 1, 2]:
			for sd in 6:
				var ws := _aq_site(kind, sd * 13 + diff, diff)
				var w: MineWiring = ws[0]
				var s: Dictionary = ws[1]
				n += 1
				var why := _aq_walls_ok(w, s)
				if why == "" and (bool(s.solved) or PuzzleAqueduct.check(w, s)):
					why = "starts solved"
				if why == "":
					why = _aq_wet_ok(w, s)
				var fl := BrickFluid.LAVA if kind == "lava_aqueduct" else BrickFluid.WATER
				if why == "" and _wet.values().any(func(f): return int(f) != fl):
					why = "the wrong fluid"
				var sol: Array = PuzzleSites.solution(w, s)
				if why == "" and sol.is_empty():
					why = "nothing to turn"
				for m in sol:
					if why != "":
						break
					for k in int(m[2]):
						if not PuzzleSites.use_cell(w, _aq_cell(w, s, int(m[0]), int(m[1])), "use"):
							why = "tile %s did not turn (%s)" % [str(m), PuzzleSites.last_said]
							break
					if why == "":
						why = _aq_walls_ok(w, s)
					if why == "":
						why = _aq_wet_ok(w, s)
				_ticks(w, 2)
				if why == "" and not bool(s.solved):
					why = "not solved by its turns"
				if why == "" and kind == "wheel_aqueduct":
					var sl0: Vector3i = PuzzleAqueduct.sluice_box(w, s)[0]
					if w._solid(sl0):
						why = "solved, its sluice still shut"
				if why != "":
					ok_all = false
					bad = "%s seed %d diff %d: %s" % [kind, sd * 13 + diff, diff, why]
				w.free()
	_ok("aqueducts (%d, water and lava): unsolved, walls as the model, water where joined; RMB by its answer solves it, walls and water following each turn" % n,
			ok_all, bad)
	# The wheel aqueduct (MineKinetics.md 10): the wheel in the first basin's
	# pit, its meter in the rim on its axle, both the site's and sealed; dry,
	# still; water falling past its side (a probe's flow) turns it and the meter.
	var why_w := ""
	for sd in 6:
		var wws := _aq_site("wheel_aqueduct", sd * 5 + 2, sd % 3)
		var ww: MineWiring = wws[0]
		var wsite: Dictionary = wws[1]
		var wcs := PuzzleAqueduct.wheel_cells(ww, wsite)
		var wc: Vector3i = wcs[0]
		var mc: Vector3i = wcs[1]
		if not ww.devices.has(wc) or ww.devices[wc].item != &"water_wheel" or not ww.devices.has(mc) \
				or ww.devices[mc].item != &"speedometer":
			why_w = "seed %d: wheel %s, meter %s" % [sd, ww.devices.has(wc), ww.devices.has(mc)]
		elif not PuzzleSites.device_sealed(ww, wc) or not PuzzleSites.device_sealed(ww, mc):
			why_w = "seed %d: not sealed" % sd
		elif not ww._solid(PuzzleAqueduct.sluice_box(ww, wsite)[0]) or not ww._solid(PuzzleAqueduct.sluice_box(ww, wsite)[1]):
			why_w = "seed %d: the sluice is open before it is solved" % sd
		elif Kinetics.axis_of(ww.devices[wc]) == 1 or Kinetics.axis_of(ww.devices[wc]) != Kinetics.axis_of(ww.devices[mc]):
			why_w = "seed %d: axes %d / %d" % [sd, Kinetics.axis_of(ww.devices[wc]), Kinetics.axis_of(ww.devices[mc])]
		else:
			_ticks(ww, 3)
			var dry := Kinetics.rpm_of(ww.devices[mc])
			# The pit's other stud: water falling there.
			var r := PuzzleAqueduct._basin_rect(wsite.data.basins[0])
			var bc := PuzzleAqueduct._at(ww, wsite, int(r[2]), int(r[3]), -3)
			var bb := ww.device_box(wc)
			var ball := Vector3((bc.x + 0.5) * ww._stud, bb.get_center().y, (bc.z + 0.5) * ww._stud)
			KineticMachines.flow_fn = func(q: Vector3) -> Vector3:
				return Vector3(0, -2, 0) if q.distance_to(ball) < 0.2 else Vector3.ZERO
			_ticks(ww, 3)
			var wet_w := Kinetics.rpm_of(ww.devices[wc])
			var wet_m := Kinetics.rpm_of(ww.devices[mc])
			KineticMachines.flow_fn = Callable()
			if dry != 0.0 or absf(wet_w) != 16.0 or wet_m != wet_w or int(ww.devices[mc].out) < 1:
				why_w = "seed %d: dry %.0f, wet %.0f / meter %.0f out %d" % [sd, dry, wet_w, wet_m, int(ww.devices[mc].out)]
		ww.free()
		if why_w != "":
			break
	_ok("wheel aqueducts (6): the wheel in a basin pit behind a shut sluice, its meter on its axle in the rim, sealed; still dry, 16 rpm with water falling past it", why_w == "", why_w)
	# One closely.
	var ws := _aq_site("aqueduct", 21, 1)
	var w: MineWiring = ws[0]
	var s: Dictionary = ws[1]
	_ok("its tiles and floor are sealed", PuzzleSites.cell_sealed(_aq_cell(w, s, 1, 1)))
	_ok("and the ground under its solve brick", PuzzleSites.cell_sealed(Vector3i(s.solve) + Vector3i(0, -1, 0))
			and PuzzleSites.cell_sealed(Vector3i(s.solve) + Vector3i(0, -3, 0))
			and not PuzzleSites.cell_sealed(Vector3i(s.solve) + Vector3i(0, -4, 0)))
	var before := str(s.data.tiles)
	PuzzleSites.use_cell(w, _aq_cell(w, s, 2, 2), "use")
	PuzzleSites.use_cell(w, _aq_cell(w, s, 2, 2), "use2")
	_ok("a turn right then left: as it was, walls too", str(s.data.tiles) == before and _aq_walls_ok(w, s) == "")
	# The channel's floor turns it too.
	var o := PuzzleAqueduct._tile_uv(1, 2)
	var floor_cell := PuzzleAqueduct._at(w, s, o.x + 1, o.y + 1, -1)
	var t0 := int(s.data.tiles[2 * 4 + 1][1])
	PuzzleSites.use_cell(w, floor_cell, "use")
	_ok("RMB on a tile's channel floor turns it", int(s.data.tiles[2 * 4 + 1][1]) != t0 and _aq_walls_ok(w, s) == "")
	# Someone standing in it.
	var mid := PuzzleAqueduct._at(w, s, o.x + 2, o.y + 2)
	_bodies = [Vector3(mid.x * 0.35, mid.y * 0.14, mid.z * 0.35)]
	var t1 := str(s.data.tiles)
	PuzzleSites.use_cell(w, floor_cell, "use")
	_ok("someone in the tile: it will not turn", str(s.data.tiles) == t1 and PuzzleSites.last_said.contains("step off"),
			PuzzleSites.last_said)
	_bodies = []
	# A brick of the player's in the channel.
	var oc: Vector2i = PuzzleAqueduct.open_cells(PuzzleAqueduct.open_of(s, 1, 2))[0]
	var pc := PuzzleAqueduct._at(w, s, o.x + oc.x, o.y + oc.y, 0)
	_fill(pc, pc + Vector3i(0, 2, 0), 1)
	PuzzleSites.use_cell(w, floor_cell, "use")
	_ok("a brick of the player's in it: it will not turn", str(s.data.tiles) == t1
			and PuzzleSites.last_said.contains("in the way"), PuzzleSites.last_said)
	_fill(pc, pc + Vector3i(0, 2, 0), 0)
	# Saved and loaded.
	var saved: Variant = JSON.parse_string(JSON.stringify(w.to_save()))
	var wb := _wiring()
	wb.restore(saved)
	var sb: Dictionary = wb.sites.values()[0]
	_ok("saved and loaded: the tiles, the water's cells", str(sb.data.tiles) == str(s.data.tiles)
			and (sb.data.wet as Array).size() == (s.data.wet as Array).size() and str(sb.kind) == "aqueduct")
	wb.free()
	# Reset: the water taken, laid again as it started.
	var lever := _lever_of(w, s)
	w.use_device(lever, "use")
	_ok("reset: as it started, the water only where that joins", _aq_walls_ok(w, s) == "" and _aq_wet_ok(w, s) == "")
	# The wrench's next kind takes the water.
	w.use_device(s.solve, "turn")
	_ok("the next kind (lava): its water gone, only lava", str(s.kind) == "lava_aqueduct" and not _wet.is_empty()
			and _wet.values().all(func(f): return int(f) == BrickFluid.LAVA), "%d cells, kind %s" % [_wet.size(), str(s.kind)])
	w.use_device(s.solve, "turn")
	_ok("and the next: none left", _wet.is_empty(), str(_wet.size()))
	w.free()
	# A floor off the course: raised to it.
	var wy := _aq_site("aqueduct", 4, 1, 1)
	var yw: MineWiring = wy[0]
	var ys: Dictionary = wy[1]
	_ok("a solve brick on a floor a plate off the course: the channels on the next course",
			PuzzleAqueduct.base_y(ys) == 3 and _aq_walls_ok(yw, ys) == "" and yw._solid(PuzzleAqueduct._at(yw, ys, 5, 5, -1)))
	yw.free()
	PuzzleAqueduct.place_fn = Callable()
	PuzzleAqueduct.remove_fn = Callable()


# --- step 5: shape / mould (Docs/MinePuzzles.md 16) -----------------------------

## Build cells (the frame's own (u, v)) a course high, as a player would: the
## ground changes, the wiring is told.
func _sh_build(w: MineWiring, s: Dictionary, cells: Array, fill := 1) -> void:
	var fr := PuzzleShape.frame(s)
	for c in cells:
		var k := PuzzleSites.at(w, s, int(fr[0]) + int(c.x), int(fr[1]) + int(c.y))
		_fill(k, k + Vector3i(0, 2, 0), fill)
		w.check(k, k + Vector3i(0, 2, 0))


func _sh_cells(s: Dictionary) -> Array:
	return (s.data.cells as Array).map(func(a): return Vector2i(int(a[0]), int(a[1])))


func _shape() -> void:
	print("shape")
	var ok_all := true
	var bad := ""
	var n := 0
	for diff in [0, 1, 2]:
		for sd in 8:
			var ws := _plate_site("shape", sd * 17 + diff, diff)
			var w: MineWiring = ws[0]
			var s: Dictionary = ws[1]
			n += 1
			var why := ""
			var cells := _sh_cells(s)
			var g: Array = PuzzleShape.SIZES[diff]
			if cells.size() < int(g[1]) or cells.size() > int(g[2]):
				why = "%d studs" % cells.size()
			var mural := _first_item(w, s, &"clue_tile")
			if why == "" and (not w.devices.has(mural) or str(w.devices[mural].get("shape", [])) != str(s.data.cells)):
				why = "the mural does not carry the shape"
			if why == "" and bool(s.solved):
				why = "starts solved"
			_sh_build(w, s, cells.slice(0, cells.size() - 1))
			_ticks(w, 2)
			if why == "" and bool(s.solved):
				why = "solved a stud short"
			_sh_build(w, s, cells.slice(cells.size() - 1))
			_ticks(w, 2)
			if why == "" and not bool(s.solved):
				why = "not solved by its shape"
			if why != "":
				ok_all = false
				bad = "seed %d diff %d: %s" % [sd * 17 + diff, diff, why]
			w.free()
	_ok("shapes (%d): the mural carries it, unsolved, not a stud short, solved built in the frame" % n, ok_all, bad)
	# Moved, turned, a stud more, a second course.
	ok_all = true
	bad = ""
	for diff in [0, 1, 2]:
		for sd in 6:
			var ws := _plate_site("shape", sd * 5 + 300 + diff, diff)
			var w: MineWiring = ws[0]
			var s: Dictionary = ws[1]
			var want := _sh_cells(s)
			var nf := int(PuzzleShape.frame(s)[2])
			# Turned a quarter, then moved to the frame's corner.
			var t := PuzzleShape.normal(PuzzleShape.turned(want))
			var fits: bool = t.all(func(c): return c.x < nf and c.y < nf)
			var chiral_turn: bool = not PuzzleShape.same(t, want, false)
			if fits:
				_sh_build(w, s, t)
				_ticks(w, 2)
				var expect: bool = diff < 2 or not chiral_turn
				if bool(s.solved) != expect:
					ok_all = false
					bad = "diff %d seed %d: turned -> solved %s, want %s" % [diff, sd, bool(s.solved), expect]
			w.free()
	_ok("turned a quarter: solves at difficulty 0-1, not at 2 (unless the turn is the same shape)", ok_all, bad)
	var ws := _plate_site("shape", 77, 1)
	var w: MineWiring = ws[0]
	var s: Dictionary = ws[1]
	var want := PuzzleShape.normal(_sh_cells(s))
	var nf := int(PuzzleShape.frame(s)[2])
	var span := Vector2i(0, 0)
	for c in want:
		span = Vector2i(maxi(span.x, c.x), maxi(span.y, c.y))
	var off := Vector2i(nf - 1 - span.x, nf - 1 - span.y)
	var moved: Array = want.map(func(c): return c + off)
	_sh_build(w, s, moved)
	var fr := PuzzleShape.frame(s)
	var top := PuzzleSites.at(w, s, int(fr[0]) + moved[0].x, int(fr[1]) + moved[0].y, 3)
	_fill(top, top + Vector3i(0, 2, 0), 1)   # a second course on top: does not count
	# A stud more first: not yet.
	var extra := Vector2i(-1, -1)
	for u in nf:
		for v in nf:
			if extra.x < 0 and not moved.has(Vector2i(u, v)):
				extra = Vector2i(u, v)
	_sh_build(w, s, [extra])
	_ticks(w, 2)
	_ok("a stud more than the shape: not solved", not bool(s.solved))
	var floor_free := not PuzzleSites.cell_sealed(PuzzleSites.at(w, s, int(fr[0]) + extra.x, int(fr[1]) + extra.y))
	_ok("the frame's studs are the player's: not sealed (the floor under them is)", floor_free
			and PuzzleSites.cell_sealed(PuzzleSites.at(w, s, int(fr[0]) + extra.x, int(fr[1]) + extra.y, -1)))
	_ok("building in it counts as playing it (the self-reset)", bool(s.moved))
	# Saved before it is solved: the mural's shape comes back.
	var saved: Variant = JSON.parse_string(JSON.stringify(w.to_save()))
	var wb := _wiring()
	wb.restore(saved)
	var sb: Dictionary = wb.sites.values()[0]
	var mb := _first_item(wb, sb, &"clue_tile")
	_ok("saved and loaded: the shape, its mural", str(sb.kind) == "shape" and wb.devices.has(mb)
			and str(PuzzleShape.normal((wb.devices[mb].shape as Array).map(func(a): return Vector2i(int(a[0]), int(a[1]))))) == str(want))
	wb.free()
	# Reset clears the half-built shape.
	w.use_device(_lever_of(w, s), "use")
	_ok("the reset lever clears what was built in the frame", PuzzleShape.built(w, s).is_empty() and not bool(s.solved))
	# Built again, moved to the far corner, a second course on top: solved.
	_sh_build(w, s, moved)
	_fill(top, top + Vector3i(0, 2, 0), 1)
	w.check(top, top + Vector3i(0, 2, 0))
	_ticks(w, 2)
	_ok("built anywhere in the frame (moved to its far corner), a second course on top: solved", bool(s.solved))
	w.free()


func _first_item(w: MineWiring, s: Dictionary, item: StringName) -> Vector3i:
	for c in s.devs:
		if w.devices.has(c) and w.devices[c].item == item:
			return c
	return Vector3i(1 << 30, 0, 0)


# --- step 6: statues (Docs/MinePuzzles.md 17) -----------------------------------

## A floor cell of square q to RMB.
func _st_cell(w: MineWiring, s: Dictionary, q: Vector2i) -> Vector3i:
	return PuzzleStatues.square_box(w, s, q, -1, -1)[0]


## Pick statue k up and put it on square q, by RMB.
func _st_move(w: MineWiring, s: Dictionary, k: int, q: Vector2i) -> bool:
	if int(s.data.get("held", -1)) != k and not w.use_device(PuzzleStatues.statue_of(w, s, k), "use"):
		return false
	return PuzzleSites.use_cell(w, _st_cell(w, s, q), "use")


func _st_at(w: MineWiring, s: Dictionary, k: int) -> Vector2i:
	var a: Array = w.devices[PuzzleStatues.statue_of(w, s, k)].get("at", [])
	return Vector2i(int(a[0]), int(a[1])) if a.size() == 2 else Vector2i(-99, -99)


func _statues() -> void:
	print("statues")
	var ok_all := true
	var bad := ""
	var n := 0
	for kind in ["knight", "queens", "point"]:
		for diff in [0, 1, 2]:
			for sd in 6:
				var ws := _plate_site(kind, sd * 19 + diff, diff)
				var w: MineWiring = ws[0]
				var s: Dictionary = ws[1]
				n += 1
				var why := ""
				if bool(s.solved) or PuzzleStatues.check(w, s):
					why = "starts solved"
				var sol: Array = PuzzleSites.solution(w, s)
				match kind:
					"knight":
						var safe := {}
						for a in s.data.safe:
							safe[Vector2i(int(a[0]), int(a[1]))] = true
						var st := Vector2i(int(s.data.start[0]), int(s.data.start[1]))
						var goal := Vector2i(int(s.data.goal[0]), int(s.data.goal[1]))
						var best := PuzzleStatues.knight_path(int(s.data.n), safe, st, goal)
						if why == "" and best.size() != sol.size():
							why = "the answer is not the fewest moves"
						for i in range(1, sol.size()):
							if why == "" and not _st_move(w, s, 0, Vector2i(int(sol[i][0]), int(sol[i][1]))):
								why = "move %d refused (%s)" % [i, PuzzleSites.last_said]
					"queens":
						for m in sol:
							if why == "" and not _st_move(w, s, int(m[0]), Vector2i(int(m[1]), int(m[2]))):
								why = "queen %s refused (%s)" % [str(m), PuzzleSites.last_said]
					"point":
						for k in sol.size():
							var guard := 0
							while why == "" and int(w.devices[PuzzleStatues.statue_of(w, s, k)].facing) != int(sol[k]) and guard < 4:
								w.use_device(PuzzleStatues.statue_of(w, s, k), "use")
								guard += 1
							if guard >= 4:
								why = "idol %d never faced its way" % k
				_ticks(w, 2)
				if why == "" and not bool(s.solved):
					why = "not solved by its answer"
				if why != "":
					ok_all = false
					bad = "%s seed %d diff %d: %s" % [kind, sd * 19 + diff, diff, why]
				w.free()
	_ok("statue puzzles (%d: knight, queens, point): unsolved; solved by RMB the player's way" % n, ok_all, bad)
	# The knight closely.
	var ws := _plate_site("knight", 3, 1)
	var w: MineWiring = ws[0]
	var s: Dictionary = ws[1]
	var st := Vector2i(int(s.data.start[0]), int(s.data.start[1]))
	var nb := int(s.data.n)
	var not_l := Vector2i(clampi(st.x + 1, 0, nb - 1), st.y)
	if not_l == st:
		not_l = Vector2i(st.x - 1, st.y)
	w.use_device(PuzzleStatues.statue_of(w, s, 0), "use")
	_ok("RMB on the knight lifts it (held, glowing)", int(s.data.held) == 0)
	PuzzleSites.use_cell(w, _st_cell(w, s, not_l), "use")
	_ok("a square not an L away: refused", _st_at(w, s, 0) == st and PuzzleSites.last_said.contains("L"), PuzzleSites.last_said)
	var safe := {}
	for a in s.data.safe:
		safe[Vector2i(int(a[0]), int(a[1]))] = true
	var trap := Vector2i(-1, -1)
	for d in PuzzleStatues.KNIGHT_JUMPS:
		var q: Vector2i = st + d
		if q.x >= 0 and q.y >= 0 and q.x < nb and q.y < nb and not safe.has(q) and trap.x < 0:
			trap = q
	if trap.x >= 0:
		PuzzleSites.use_cell(w, _st_cell(w, s, trap), "use")
		_ok("a sunk square: the floor gives, the knight is back at its start", _st_at(w, s, 0) == st
				and PuzzleSites.last_said.contains("floor gives"), PuzzleSites.last_said)
	_ok("its unsafe squares are sunk a plate (height, not only colour)", trap.x < 0
			or not w._solid(PuzzleStatues.square_box(w, s, trap, -1, -1)[0]))
	var c0 := PuzzleStatues.statue_of(w, s, 0)
	_ok("a statue is sealed", not w.remove_device(c0, false) and w.devices.has(c0))
	w.free()
	# Queens: fixed ones, a taken square.
	var wq := _plate_site("queens", 5, 1)
	var qw: MineWiring = wq[0]
	var qs: Dictionary = wq[1]
	var fixed := -1
	var loose := -1
	for c in qs.devs:
		if qw.devices.has(c) and qw.devices[c].item == &"statue":
			if bool(qw.devices[c].get("fixed", false)) and fixed < 0:
				fixed = int(qw.devices[c].k)
			elif not bool(qw.devices[c].get("fixed", false)) and loose < 0:
				loose = int(qw.devices[c].k)
	qw.use_device(PuzzleStatues.statue_of(qw, qs, fixed), "use")
	_ok("a fixed queen will not lift", int(qs.data.held) == -1 and PuzzleSites.last_said.contains("fixed"))
	_st_move(qw, qs, loose, _st_at(qw, qs, fixed))
	_ok("a square a statue stands on: refused", _st_at(qw, qs, loose) == Vector2i(-99, -99)
			and PuzzleSites.last_said.contains("stands there"), PuzzleSites.last_said)
	var saved: Variant = JSON.parse_string(JSON.stringify(qw.to_save()))
	var qb := _wiring()
	qb.restore(saved)
	var qbs: Dictionary = qb.sites.values()[0]
	var kinds_ok := true
	for c in qbs.devs:
		if qb.devices.has(c) and qb.devices[c].item == &"statue":
			kinds_ok = kinds_ok and str(qb.devices[c].piece) == "queen"
	_ok("a refused square leaves it held (try another), and a load keeps it held", int(qs.data.held) == loose
			and int(qb.sites.values()[0].data.held) == loose)
	_ok("saved and loaded: the statues are still queens, the fixed one fixed",
			kinds_ok and bool(qb.devices[PuzzleStatues.statue_of(qb, qbs, fixed)].get("fixed", false)))
	for m in PuzzleSites.solution(qb, qbs):
		_st_move(qb, qbs, int(m[0]), Vector2i(int(m[1]), int(m[2])))
	_ticks(qb, 2)
	_ok("and solved after the load", bool(qbs.solved))
	qb.free()
	qw.free()
	# An idol: right then left.
	var wp := _plate_site("point", 8, 1)
	var pw: MineWiring = wp[0]
	var ps: Dictionary = wp[1]
	var i0 := PuzzleStatues.statue_of(pw, ps, 0)
	var f0 := int(pw.devices[i0].facing)
	var cells0 := pw.cells_of(i0, &"statue", f0)
	cells0.sort()
	pw.use_device(i0, "use")
	var i1 := PuzzleStatues.statue_of(pw, ps, 0)
	_ok("RMB turns an idol a quarter right, on its square", int(pw.devices[i1].facing) == pw.right_of(f0))
	pw.use_device(i1, "use2")
	var i2 := PuzzleStatues.statue_of(pw, ps, 0)
	var cells2 := pw.cells_of(i2, &"statue", int(pw.devices[i2].facing))
	cells2.sort()
	_ok("shift + RMB back: as it was, the same studs", int(pw.devices[i2].facing) == f0 and cells2 == cells0)
	var tabs := (ps.devs as Array).filter(func(c): return pw.devices.has(c) and pw.devices[c].item == &"clue_tile")
	_ok("a tablet with a symbol on each of the four sides", tabs.size() == 4
			and tabs.all(func(c): return int(pw.devices[c].get("sym", -1)) >= 0))
	pw.free()


# --- step 7: mirrors (Docs/MinePuzzles.md 18) ------------------------------------

func _mi_solve(w: MineWiring, s: Dictionary, upto := -1) -> void:
	var want: Array = PuzzleSites.solution(w, s)
	for k in want.size():
		if upto >= 0 and k >= upto:
			break
		var c := PuzzleMirrors.mirror_of(w, s, k)
		if int(w.devices[c].setting) != int(want[k]):
			w.use_device(c, "use")


func _mirrors() -> void:
	print("mirrors")
	var ok_all := true
	var bad := ""
	var n := 0
	for diff in [0, 1, 2]:
		for sd in 8:
			var ws := _plate_site("mirrors", sd * 23 + diff, diff)
			var w: MineWiring = ws[0]
			var s: Dictionary = ws[1]
			n += 1
			var why := ""
			var recv := _parts(w, &"laser_receiver").size()
			var lasers := _parts(w, &"laser").size()
			if recv != (2 if diff >= 2 else 1) or lasers != recv:
				why = "%d lasers, %d receivers" % [lasers, recv]
			_ticks(w, 3)
			if why == "" and bool(s.solved):
				why = "starts solved"
			_mi_solve(w, s)
			_ticks(w, 3)
			if why == "" and not bool(s.solved):
				var stops := []
				for c in _parts(w, &"laser"):
					stops.append(str(w.devices[c].get("stop", "?")))
				why = "not solved by its mirrors (beams stopped by %s)" % str(stops)
			if why != "":
				ok_all = false
				bad = "seed %d diff %d: %s" % [sd * 23 + diff, diff, why]
			w.free()
	_ok("mirror puzzles (%d): laid unsolved, the right flips by RMB light every receiver" % n, ok_all, bad)
	var ws := _plate_site("mirrors", 40, 1)
	var w: MineWiring = ws[0]
	var s: Dictionary = ws[1]
	_ticks(w, 2)
	_ok("not played yet", not bool(s.moved))
	var want: Array = PuzzleSites.solution(w, s)
	_mi_solve(w, s, want.size() - 1)
	_ticks(w, 2)
	_ok("a flip counts as playing it (the self-reset)", bool(s.moved) or want.size() <= 1)
	_ok("all but the last mirror right: not solved", not bool(s.solved)
			or int(w.devices[PuzzleMirrors.mirror_of(w, s, want.size() - 1)].setting) == int(want[-1]))
	# A body standing in the beam: no light at the receiver.
	var las: Vector3i = _parts(w, &"laser")[0]
	var lb := w.device_box(las)
	var fr: Vector3i = PuzzleSites.SIDES[int(w.devices[las].facing)]
	_bodies = [lb.get_center() + Vector3(fr) * 0.7 - Vector3(0, lb.size.y * 0.5, 0)]
	_mi_solve(w, s)
	_ticks(w, 3)
	_ok("someone standing in the beam: not solved", not bool(s.solved), str(w.devices[las].get("stop", "")))
	_bodies = []
	_ticks(w, 3)
	_ok("stepped out: the beam reaches, solved", bool(s.solved))
	var m0 := PuzzleMirrors.mirror_of(w, s, 0)
	_ok("its parts are sealed until solved (now solved: free)", not PuzzleSites.device_sealed(w, m0))
	w.free()
	var w2s := _plate_site("mirrors", 41, 2)
	var w2: MineWiring = w2s[0]
	var s2: Dictionary = w2s[1]
	_ok("unsolved: a mirror is sealed", PuzzleSites.device_sealed(w2, PuzzleMirrors.mirror_of(w2, s2, 0))
			and not w2.remove_device(PuzzleMirrors.mirror_of(w2, s2, 0), false))
	var saved: Variant = JSON.parse_string(JSON.stringify(w2.to_save()))
	var wb := _wiring()
	wb.bodies_fn = func() -> Array: return _bodies
	wb.restore(saved)
	var sb: Dictionary = wb.sites.values()[0]
	_mi_solve(wb, sb)
	_ticks(wb, 3)
	_ok("saved and loaded: its mirrors numbered, solved after", str(sb.kind) == "mirrors" and bool(sb.solved))
	wb.free()
	w2.free()


# --- step 8: weights, jugs, the note brick (Docs/MinePuzzles.md 19) -------------

## RMB on a jug holding `id` (a bucket with `tiles`, or sand).
func _jug_use(w: MineWiring, c: Vector3i, id: StringName, tiles := 0, how := "use") -> bool:
	PuzzleSites.use_hand = {"id": id, "kind": "bucket" if id == &"bucket" else "", "tiles": tiles}
	PuzzleSites.hand_result = {}
	var ok := w.use_device(c, how)
	PuzzleSites.use_hand = {}
	return ok


func _weights() -> void:
	print("weights")
	var w := _wiring()
	_cells.clear()
	_bodies = []
	w.bodies_fn = func() -> Array: return _bodies
	var pl := Vector3i(0, 0, 0)
	w.place_device(pl, &"weight_plate", false, false)
	_ticks(w, 2)
	_ok("a weight plate with nothing on it: 0", w.output_of(pl) == 0)
	var top := w.device_box(pl)
	_bodies = [Vector3(top.get_center().x, top.end.y, top.get_center().z)]
	_ticks(w, 2)
	_ok("a player on it: 7 (half)", w.output_of(pl) == PuzzleWeights.WEIGHT_BODY, str(w.output_of(pl)))
	_bodies = []
	_ok("a jug put on a weight plate", w.place_device(pl + Vector3i(0, 1, 0), &"jug", false, false))
	_ok("the wiring's and the jug's weight of a body agree", PuzzleWeights.WEIGHT_BODY == WiringSense.WEIGHT_BODY)
	var jug := pl + Vector3i(0, 1, 0)
	_ticks(w, 2)
	_ok("an empty jug: 1", w.output_of(pl) == 1)
	_ok("a bucket with too little: refused", not _jug_use(w, jug, &"bucket", 2))
	_ok("a bucket of water: half (5), the bucket left with 3 tiles less", _jug_use(w, jug, &"bucket", 9)
			and int(PuzzleSites.hand_result.get("tiles", -1)) == 6)
	_ticks(w, 2)
	_ok("  the plate reads 5", w.output_of(pl) == 5, str(w.output_of(pl)))
	_ok("sand into water: refused", not _jug_use(w, jug, &"sand"))
	_jug_use(w, jug, &"bucket", 6)
	_ticks(w, 2)
	_ok("full of water: 9", w.output_of(pl) == 9, str(w.output_of(pl)))
	_ok("full is full", not _jug_use(w, jug, &"bucket", 9))
	_ok("shift + RMB tips it out: 1", _jug_use(w, jug, &"", 0, "use2") and int(w.devices[jug].parts) == 0)
	_ok("sand: one used, half (8)", _jug_use(w, jug, &"sand") and int(PuzzleSites.hand_result.get("consume", 0)) == 1)
	_jug_use(w, jug, &"sand")
	_ticks(w, 2)
	_ok("full of sand: 15", w.output_of(pl) == 15)
	_bodies = [Vector3(top.get_center().x, top.end.y, top.get_center().z)]
	_ticks(w, 2)
	_ok("full sand and a player: still 15 (at most)", w.output_of(pl) == 15)
	_bodies = []
	var pl2 := Vector3i(6, 0, 0)
	w.place_device(pl2, &"weight_plate", false, false)
	w.place_device(pl2 + Vector3i(0, 1, 0), &"push_block", false, true)
	_ticks(w, 2)
	_ok("a pushable block: as a body (7)", w.output_of(pl2) == PuzzleWeights.WEIGHT_BODY, str(w.output_of(pl2)))
	var saved: Variant = JSON.parse_string(JSON.stringify(w.to_save()))
	var wb := _wiring()
	wb.restore(saved)
	_ok("saved and loaded: the jug's sand", str(wb.devices[jug].stuff) == "sand" and int(wb.devices[jug].parts) == 2)
	wb.free()
	w.free()
	# The site.
	_wet.clear()
	PuzzleAqueduct.place_fn = func(c: Vector3i, fl: int) -> void: _wet[c] = fl
	PuzzleAqueduct.remove_fn = func(c: Vector3i) -> void: _wet.erase(c)
	var ok_all := true
	var bad := ""
	var n := 0
	for diff in [0, 1, 2]:
		for sd in 8:
			_wet.clear()
			var ws := _plate_site("weights", sd * 29 + diff, diff)
			var sw: MineWiring = ws[0]
			var s: Dictionary = ws[1]
			n += 1
			var why := ""
			var plan: Array = PuzzleSites.solution(sw, s)
			if plan.size() != [2, 3, 4][diff]:
				why = "%d plates" % plan.size()
			if why == "" and _wet.is_empty():
				why = "no well"
			var stand := -1
			for i in plan.size():
				var p: Array = plan[i]
				var jc := PuzzleWeights.jug_of(sw, s, i)
				for k in int(p[1]):
					if why == "" and not _jug_use(sw, jc, &"bucket" if str(p[0]) == "water" else &"sand", 9):
						why = "jug %d would not take %s (%s)" % [i, str(p[0]), PuzzleSites.last_said]
				if bool(p[2]):
					stand = i
			if stand >= 0:
				var bx := sw.device_box(PuzzleWeights.plate_of(sw, s, stand))
				_bodies = [Vector3(bx.get_center().x, bx.end.y, bx.get_center().z)]
			_ticks(sw, PuzzleWeights.HOLD - 3)
			if why == "" and bool(s.solved):
				why = "solved before it was held"
			_ticks(sw, 6)
			if why == "" and not bool(s.solved):
				var got: Array = []
				for i in plan.size():
					got.append(sw.output_of(PuzzleWeights.plate_of(sw, s, i)))
				why = "not solved: plates %s, wanted %s" % [str(got), str(s.data.targets)]
			_bodies = []
			if why != "":
				ok_all = false
				bad = "seed %d diff %d: %s" % [sd * 29 + diff, diff, why]
			sw.free()
	_ok("weights sites (%d): the plan, filled the player's way, solves it once held a second" % n, ok_all, bad)
	_wet.clear()
	var wr := _plate_site("weights", 5, 1)
	var rw: MineWiring = wr[0]
	var rs: Dictionary = wr[1]
	var well := _wet.size()
	rw.use_device(_lever_of(rw, rs), "use")
	_ok("its well is water (sources), laid again by a reset, none left over", well > 0 and _wet.size() == well)
	rw.free()
	PuzzleAqueduct.place_fn = Callable()
	PuzzleAqueduct.remove_fn = Callable()


func _note() -> void:
	print("note")
	var w := _wiring()
	_cells.clear()
	w.place_device(Vector3i(0, 0, 0), &"note_brick", false, false)
	w.place_device(Vector3i(1, 0, 0), &"lever", false, false)
	_ticks(w, 3)
	var n0 := PuzzleNote.notes
	var b0 := PuzzleNote.buzzes
	_ok("unpowered: quiet", PuzzleNote.notes == n0 and not bool(w.devices[Vector3i.ZERO].lit))
	w.use_device(Vector3i(1, 0, 0), "use")
	_ticks(w, 3)
	_ok("power comes on: one note, lit, '[note]'", PuzzleNote.notes == n0 + 1 and bool(w.devices[Vector3i.ZERO].lit)
			and PuzzleSites.last_said == "[note]", PuzzleSites.last_said)
	_ok("  no buzz yet", PuzzleNote.buzzes == b0)
	_ticks(w, PuzzleNote.BUZZ_AFTER + 2 * PuzzleNote.BUZZ_EVERY)
	_ok("held on: it buzzes every second after the first ('[buzz]')", PuzzleNote.buzzes - b0 >= 2
			and PuzzleNote.notes == n0 + 1 and PuzzleSites.last_said == "[buzz]", "%d buzzes" % (PuzzleNote.buzzes - b0))
	w.use_device(Vector3i(1, 0, 0), "use")
	var b1 := PuzzleNote.buzzes
	_ticks(w, 30)
	_ok("power off: quiet", PuzzleNote.buzzes == b1 and PuzzleNote.notes == n0 + 1)
	w.use_device(Vector3i(1, 0, 0), "use")
	_ticks(w, 3)
	_ok("on again: a note again", PuzzleNote.notes == n0 + 2)
	_ok("its sounds are made in code (a note, a buzz)", PuzzleNote._note() != null and PuzzleNote._buzz() != null
			and PuzzleNote._note().data.size() > 1000)
	w.free()


# --- circuits (Docs/MinePuzzles.md 20) --------------------------------------------

## Levers set to `on` by RMB, the wiring ticked through every gate layer.
func _ci_set(w: MineWiring, s: Dictionary, on: Array) -> void:
	for i in on.size():
		var c := PuzzleCircuits.lever_of(w, s, i)
		if bool(w.devices[c].on) != bool(on[i]):
			w.use_device(c, "use")
	_ticks(w, 16)


func _circuits() -> void:
	print("circuits")
	var ok_all := true
	var bad := ""
	var n := 0
	for kind in ["circuit_read", "circuit_fix"]:
		for diff in [0, 1, 2]:
			for sd in 5:
				var ws := _plate_site(kind, sd * 31 + diff, diff)
				var w: MineWiring = ws[0]
				var s: Dictionary = ws[1]
				n += 1
				var why := ""
				if not s.data.has("tree"):
					why = "no circuit laid"
				var k := int(s.data.get("k", 0))
				var ops: Dictionary = PuzzleCircuits.socket_ops(w, s) if why == "" else {}
				# The real lamp against the model, every setting.
				if why == "":
					for on in PuzzleCircuits.settings(k):
						_ci_set(w, s, on)
						var want := PuzzleCircuits.eval_node(s.data.tree, on, ops)
						var lit := bool(w.devices[PuzzleCircuits.lamp_of(w, s)].lit)
						if lit != want:
							why = "levers %s: lamp %s, the model %s" % [str(on), lit, want]
							break
				if why == "" and kind == "circuit_read":
					var none: Array = []
					for i in k:
						none.append(false)
					if PuzzleCircuits.eval_node(s.data.tree, none):
						why = "lit with every lever off"
				if why == "" and kind == "circuit_fix":
					_ci_set(w, s, PuzzleCircuits.settings(k)[0])
					_ticks(w, 2)
					if bool(s.solved):
						why = "starts solved"
					for m in PuzzleSites.solution(w, s):
						var g := PuzzleCircuits.gate_of(w, s, int(m[0]))
						var guard := 0
						while why == "" and PuzzleCircuits.op_of(w.devices[g].item) != str(m[1]) and guard < 3:
							w.use_device(g, "use")
							g = PuzzleCircuits.gate_of(w, s, int(m[0]))
							guard += 1
					_ticks(w, 2)
					if why == "" and not bool(s.solved):
						why = "not solved by its sockets"
				if why != "":
					ok_all = false
					bad = "%s seed %d diff %d: %s" % [kind, sd * 31 + diff, diff, why]
				w.free()
	_ok("circuits (%d): the real lamp lights exactly as the model, every lever setting; fix solved by its sockets" % n,
			ok_all, bad)
	# Read: solved by the lit setting (a fresh site: testing others first
	# would have solved it already).
	var wr := _plate_site("circuit_read", 77, 1)
	var rw: MineWiring = wr[0]
	var rs: Dictionary = wr[1]
	var first: String = PuzzleSites.solution(rw, rs)[0]
	var on: Array = []
	for i in int(rs.data.k):
		on.append(first.contains(PuzzleCircuits.LETTERS[i]))
	_ok("read: not solved with the levers off", not bool(rs.solved))
	_ci_set(rw, rs, on)
	_ok("read: the lever setting %s lights the lamp and solves it" % first, bool(rs.solved)
			and bool(rw.devices[PuzzleCircuits.lamp_of(rw, rs)].lit))
	rw.free()
	var wf := _plate_site("circuit_fix", 78, 2)
	var fw: MineWiring = wf[0]
	var fs: Dictionary = wf[1]
	var sock := PuzzleCircuits.gate_of(fw, fs, int(fs.data.sockets[0]))
	var any_gate := Vector3i(1 << 30, 0, 0)
	for c in fs.devs:
		if fw.devices.has(c) and PuzzleCircuits.op_of(fw.devices[c].item) != "" and not fw.devices[c].has("slot"):
			any_gate = c
	var f0 := int(fw.devices[any_gate].facing) if fw.devices.has(any_gate) else -1
	if fw.devices.has(any_gate):
		fw.use_device(any_gate, "turn")
	_ok("a sealed gate is not turned by the wrench", not fw.devices.has(any_gate) or int(fw.devices[any_gate].facing) == f0)
	var op0 := PuzzleCircuits.op_of(fw.devices[sock].item)
	fw.use_device(sock, "use")
	_ok("RMB on a socket changes its gate", PuzzleCircuits.op_of(fw.devices[sock].item) != op0
			and bool(fw.devices[sock].get("slot", false)))
	var saved: Variant = JSON.parse_string(JSON.stringify(fw.to_save()))
	var fb := _wiring()
	fb.bodies_fn = func() -> Array: return []
	fb.restore(saved)
	var fbs: Dictionary = fb.sites.values()[0]
	for m in PuzzleSites.solution(fb, fbs):
		var g := PuzzleCircuits.gate_of(fb, fbs, int(m[0]))
		var guard := 0
		while PuzzleCircuits.op_of(fb.devices[g].item) != str(m[1]) and guard < 3:
			fb.use_device(g, "use")
			guard += 1
	_ticks(fb, 2)
	_ok("saved and loaded: the circuit, its sockets; solved after", bool(fbs.solved))
	fb.free()
	fw.free()


# --- Sokoban (Docs/MinePuzzles.md 4.9, 21) ----------------------------------------

## A body standing in board cell `c` of a Sokoban site (its middle stud).
func _sk_stand(w: MineWiring, s: Dictionary, c: int) -> void:
	var u := 1 + (c % PuzzleSokoban.N) * PuzzleSokoban.SQ + 1
	var v := 1 + (c / PuzzleSokoban.N) * PuzzleSokoban.SQ + 1
	var k := PuzzleSites.at(w, s, u, v)
	_bodies = [Vector3((k.x + 0.5) * w._stud, k.y * w._plate, (k.z + 0.5) * w._stud)]


## Push [crate, way] the player's way: stand in the cell behind it, RMB.
func _sk_push(w: MineWiring, s: Dictionary, m: Array) -> bool:
	var k := int(m[0])
	var c := int(s.data.crates[k])
	_sk_stand(w, s, PuzzleSokoban.step(c, int(m[1]) ^ 1))
	var ok := w.use_device(PuzzleSokoban.device_of(w, s, k), "use")
	_bodies = []
	return ok


## "" if every crate's device lies where the model says, else why not.
func _sk_crates_ok(w: MineWiring, s: Dictionary) -> String:
	for k in (s.data.crates as Array).size():
		var dc := PuzzleSokoban.device_of(w, s, k)
		if not w.devices.has(dc):
			return "crate %d has no device" % k
		var r := PuzzleSokoban._rect(w, s, int(s.data.crates[k]))
		var lo: Vector3i = r[0]
		var hi: Vector3i = r[1]
		for q in w.cells_of(dc, w.devices[dc].item, int(w.devices[dc].facing)):
			if q.x < lo.x or q.y < lo.y or q.z < lo.z or q.x > hi.x or q.y > hi.y or q.z > hi.z:
				return "crate %d: cell %s outside %s..%s" % [k, q, lo, hi]
	return ""


func _sokoban() -> void:
	print("sokoban")
	var table := PuzzleSokoban.table()
	var by_grade := [0, 0, 0]
	var ok_all := true
	var bad := ""
	for lv in table:
		var u := PuzzleSokoban.unpack(lv)
		var end := PuzzleSokoban.play(u.walls, u.crates, u.entrance, u.solution)
		if end.is_empty() or not PuzzleSokoban.solved(end, u.targets) or (u.solution as Array).size() != int(u.pushes) \
				or PuzzleSokoban.solved(u.crates, u.targets):
			ok_all = false
			bad = "level %s" % str(lv.crates)
		for gi in 3:
			if int(lv.pushes) >= int(PuzzleSokoban.GRADES[gi][0]) and int(lv.pushes) <= int(PuzzleSokoban.GRADES[gi][1]):
				by_grade[gi] += 1
	_ok("the level table: %d levels, every grade has some %s" % [table.size(), str(by_grade)],
			table.size() >= 60 and by_grade.all(func(n): return n >= 5))
	_ok("every level's answer, pushed by the game's rules, solves it in its graded pushes", ok_all, bad)
	ok_all = true
	for i in range(0, table.size(), maxi(1, table.size() / 12)):
		var u := PuzzleSokoban.unpack(table[i])
		var found := PuzzleSokoban.solve(u.walls, u.crates, u.targets, u.entrance)
		if found.size() != int(u.pushes):
			ok_all = false
			bad = "level %d: graded %d, search %d" % [i, int(u.pushes), found.size()]
	_ok("a search finds no shorter answer (every 12th level)", ok_all, bad)
	var mu := PuzzleSokoban.unpack(PuzzleSokoban.mirrored(table[table.size() - 1]))
	var mend := PuzzleSokoban.play(mu.walls, mu.crates, mu.entrance, mu.solution)
	_ok("mirrored, a level's answer still solves it", not mend.is_empty() and PuzzleSokoban.solved(mend, mu.targets))
	# The rules: pushed only from behind, never into a wall or a crate, and
	# never so that the player is cut off from the entrance. A ring: the
	# entrance (0,0), up column 0 to (0,3), round by column 1.
	var open := [PuzzleSokoban.cell(0, 0), PuzzleSokoban.cell(0, 1), PuzzleSokoban.cell(0, 2), PuzzleSokoban.cell(0, 3),
			PuzzleSokoban.cell(1, 1), PuzzleSokoban.cell(1, 2), PuzzleSokoban.cell(1, 3)]
	var walls := ((1 << 36) - 1) & ~PuzzleSokoban.mask(open)
	var ent := PuzzleSokoban.cell(0, 0)
	var crate := [PuzzleSokoban.cell(0, 2)]
	_ok("a push that would cut the player off from the entrance is refused ('shut')",
			PuzzleSokoban.why_not(walls, crate, ent, 0, 3) == "shut", PuzzleSokoban.why_not(walls, crate, ent, 0, 3))
	_ok("a push into a wall is refused ('blocked')", PuzzleSokoban.why_not(walls, [PuzzleSokoban.cell(1, 2)], ent, 0, 0) == "blocked")
	_ok("a push with no cell behind it to stand in is refused ('behind')",
			PuzzleSokoban.why_not(walls, [PuzzleSokoban.cell(0, 1)], ent, 0, 0) == "behind")
	_ok("and one from a cell the player can reach goes ('')",
			PuzzleSokoban.why_not(walls, [PuzzleSokoban.cell(1, 2)], ent, 0, 2) == "")
	# In the world, every difficulty, many seeds, solved by RMB from behind.
	ok_all = true
	var laid := 0
	for diff in [0, 1, 2]:
		for sd in 8:
			var ws := _plate_site("sokoban", sd * 11 + diff, diff)
			var w: MineWiring = ws[0]
			var sk: Dictionary = ws[1]
			laid += 1
			var why := _sk_crates_ok(w, sk)
			if why == "" and (bool(sk.solved) or PuzzleSokoban.check(w, sk)):
				why = "starts solved"
			var g: Array = PuzzleSokoban.GRADES[diff]
			if why == "" and (int(sk.data.pushes) < int(g[0]) or int(sk.data.pushes) > int(g[1])):
				why = "graded %d for difficulty %d" % [int(sk.data.pushes), diff]
			if why == "":
				# The walls stand where the model says, three bricks tall; the
				# entrance is open.
				for c in 36:
					var wc := PuzzleSites.at(w, sk, 1 + (c % 6) * 3 + 2, 1 + (c / 6) * 3 + 2, PuzzleSokoban.TALL - 1)
					if w._solid(wc) != bool((int(sk.data.walls) >> c) & 1):
						why = "cell %d: wall %s" % [c, w._solid(wc)]
				var e := int(sk.data.entrance)
				if w._solid(PuzzleSites.at(w, sk, 1 + e * 3 + 1, 0)) or not w._solid(PuzzleSites.at(w, sk, 0, 0, PuzzleSokoban.TALL - 1)):
					why = "the ring: entrance shut or corner open"
			if why == "":
				var sol: Array = PuzzleSites.solution(w, sk)
				for i in sol.size():
					if not _sk_push(w, sk, sol[i]):
						why = "push %s did not go (%s)" % [str(sol[i]), PuzzleSites.last_said]
						break
					_ticks(w, 2)
					if i < sol.size() - 1 and bool(sk.solved):
						why = "solved before its last push"
						break
				if why == "" and not bool(sk.solved):
					why = "not solved by its answer"
				if why == "":
					why = _sk_crates_ok(w, sk)
			if why != "":
				ok_all = false
				bad = "seed %d diff %d: %s" % [sd * 11 + diff, diff, why]
			w.free()
	_ok("laid in the world (%d levels): unsolved, walls and crates where the model says; pushed from behind by RMB, solved only by the last push" % laid,
			ok_all, bad)
	# One level looked at closely.
	var one := _plate_site("sokoban", 4, 1)
	var w: MineWiring = one[0]
	var s: Dictionary = one[1]
	var sol0: Array = PuzzleSites.solution(w, s)
	var m0: Array = sol0[0]
	var c0 := PuzzleSokoban.device_of(w, s, int(m0[0]))
	_ok("a crate is sealed: it cannot be taken", not w.remove_device(c0, false) and w.devices.has(c0))
	var wall_cell := PuzzleSites.at(w, s, 0, 5, 4)
	_ok("its walls are sealed", PuzzleSites.cell_sealed(wall_cell))
	var before := str(s.data.crates)
	var at0 := int(s.data.crates[int(m0[0])])
	# From a cell off its lines (a diagonal), or two cells away: refused.
	var side := -1
	for a in [0, 1]:
		for b in [2, 3]:
			var q := PuzzleSokoban.step(at0, a)
			if side < 0 and q >= 0 and PuzzleSokoban.step(q, b) >= 0:
				side = PuzzleSokoban.step(q, b)
	_sk_stand(w, s, side)
	w.use_device(c0, "use")
	_bodies = []
	_ok("RMB from a diagonal cell, not right behind: it stays, '[push it from right behind]'",
			str(s.data.crates) == before and PuzzleSites.last_said == "[push it from right behind]", PuzzleSites.last_said)
	_sk_stand(w, s, PuzzleSokoban.step(at0, int(m0[1]) ^ 1))
	w.use_device(c0, "use2")
	_bodies = []
	_ok("shift + RMB never pulls it", str(s.data.crates) == before and PuzzleSites.last_said == "[it is too heavy to pull]")
	_ok("RMB from right behind pushes it a cell", _sk_push(w, s, m0) and _sk_crates_ok(w, s) == ""
			and int(s.data.crates[int(m0[0])]) == PuzzleSokoban.step(at0, int(m0[1])))
	# Saved part way, loaded: the crates, and the rest of the answer solves it.
	var saved: Variant = JSON.parse_string(JSON.stringify(w.to_save()))
	var wb := _wiring()
	wb.bodies_fn = func() -> Array: return _bodies
	wb.restore(saved)
	var sb: Dictionary = wb.sites.values()[0]
	_ok("saved and loaded: the level and its crates", str(sb.kind) == "sokoban"
			and str(sb.data.crates) == str(s.data.crates) and _sk_crates_ok(wb, sb) == "", _sk_crates_ok(wb, sb))
	var went := true
	for i in range(1, sol0.size()):
		went = _sk_push(wb, sb, sol0[i]) and went
	_ticks(wb, 2)
	_ok("and the rest of its answer solves it", went and bool(sb.solved))
	wb.free()
	# The reset lever: the crates back where they started.
	var lever := _lever_of(w, s)
	w.use_device(lever, "use")
	_ok("the reset lever puts the crates back as they started", str(s.data.crates) == before and _sk_crates_ok(w, s) == ""
			and not bool(s.solved), "%s -> %s" % [before, str(s.data.crates)])
	w.free()
	# A crate alone: pushed a step away, never pulled.
	var w2 := _wiring()
	_cells.clear()
	w2.bodies_fn = func() -> Array: return _bodies
	_ok("a crate placed alone on the ground", w2.place_device(Vector3i(0, 0, 0), &"sokoban_crate", false, false))
	var zc := w2.device_box(Vector3i(0, 0, 0)).get_center().z
	_bodies = [Vector3(-1.0, 0.0, zc)]
	w2.use_device(Vector3i(0, 0, 0), "use")
	_ok("alone, RMB pushes it a step away", w2.devices.has(Vector3i(PuzzleBlocks.STEP, 0, 0)))
	_bodies = [Vector3(-1.5, 0.0, zc)]
	w2.use_device(Vector3i(PuzzleBlocks.STEP, 0, 0), "use2")
	_ok("alone, shift + RMB does not pull it", w2.devices.has(Vector3i(PuzzleBlocks.STEP, 0, 0)))
	_bodies = []
	w2.free()


## A circuit's wires belong to its site: a reset lays them again (no more,
## no fewer), the next kind takes them all (none left on the new floor).
func _circuit_wires() -> void:
	print("circuit wires")
	var ws := _plate_site("circuit_fix", 7, 1)
	var w: MineWiring = ws[0]
	var s: Dictionary = ws[1]
	var n0 := (w.cables as Dictionary).size()
	_ok("a circuit's wires are kept on its site (%d)" % n0, n0 > 0 and (s.data.cables as Array).size() == n0)
	PuzzleSites.reset(w, int(s.id))
	_ok("reset: the same wires again, no more (%d)" % (w.cables as Dictionary).size(), (w.cables as Dictionary).size() == n0)
	PuzzleSites.reroll(w, int(s.id), 3, true)
	_ok("the next kind (%s): no wire of the circuit's left, only its own" % str(s.kind),
			(w.cables as Dictionary).size() == (s.data.get("cables", []) as Array).size())
	w.free()


# --- be the knight (MinePuzzles.md 21.4) ---------------------------------------

## Feet on tile q (its middle, on its top); NONE: at the entrance, outside.
func _kr_feet(w: MineWiring, s: Dictionary, q: Vector2i, dy := 0.0) -> Vector3:
	var top := float(Vector3i(s.solve).y) * w._plate + dy
	if q == PuzzleKnightRoom.NONE:
		var g := PuzzleKnightRoom.gap(s)
		var e := PuzzleSites.at(w, s, g.x + 1, 0, 0)
		return Vector3((e.x + 0.5) * w._stud, top, (e.z + 0.5) * w._stud)
	var bx := PuzzleKnightRoom.tile_box(w, s, q)
	var mid := (Vector3(bx[0]) + Vector3(bx[1]) + Vector3.ONE) * 0.5
	return Vector3(mid.x * w._stud, top, mid.z * w._stud)


func _kr_go(w: MineWiring, s: Dictionary, q: Vector2i, dy := 0.0) -> void:
	_bodies = [_kr_feet(w, s, q, dy)]
	_ticks(w, 1)


## The tiles open now, as "i,j" keys.
func _kr_open(w: MineWiring, s: Dictionary) -> Dictionary:
	var out := {}
	for c in s.devs:
		if w.devices.has(c) and w.devices[c].item == &"knight_tile" and bool(w.devices[c].on):
			var a: Array = PuzzleSites._ints(w.devices[c].at)
			out[Vector2i(int(a[0]), int(a[1]))] = true
	return out


## The way's tiles whose marks show now.
func _kr_marked(w: MineWiring, s: Dictionary) -> int:
	var n := 0
	for c in s.devs:
		if w.devices.has(c) and w.devices[c].item == &"knight_tile" and str(w.devices[c].get("piece", "")) == "path" \
				and bool(w.devices[c].get("lit", false)):
			n += 1
	return n


func _kr_q(a) -> Vector2i:
	return Vector2i(int(a[0]), int(a[1]))


## A tile beside `q`, on the board, not on the way (or NONE).
func _kr_off_way(s: Dictionary, q: Vector2i) -> Vector2i:
	for d in PuzzleKnightRoom.STEPS:
		var r: Vector2i = q + d
		if r.x >= 0 and r.y >= 0 and r.x < 8 and r.y < 8 and PuzzleKnightRoom.index_of(s, r) < 0:
			return r
	return PuzzleKnightRoom.NONE


func _knight_room() -> void:
	print("remember the way (the knight room, 21.16)")
	var ws := _plate_site("knight_room", 11, 1)
	var w: MineWiring = ws[0]
	var s: Dictionary = ws[1]
	var mat := PuzzleSites.temple_material()
	_ok("a room site: 36 studs, 30 plates of air", Vector3i(s.lo).x == 2 and Vector3i(s.hi).x == 37
			and Vector3i(s.hi).z - Vector3i(s.lo).z == 35 and Vector3i(s.hi).y == 29, "%s..%s" % [s.lo, s.hi])
	_ok("64 floor tiles, all shut, sealed", _parts(w, &"knight_tile").size() == 64 and _kr_open(w, s).is_empty()
			and _parts(w, &"knight_tile").all(func(c): return PuzzleSites.device_sealed(w, c)))
	var g := PuzzleKnightRoom.gap(s)
	var wall := PuzzleSites.at(w, s, 35, 20, 11)
	var gapc := PuzzleSites.at(w, s, g.x + 1, 1, 5)
	_ok("walls 4 bricks tall round it, none over", _solid(wall.x, wall.y, wall.z) == mat
			and _solid(wall.x, wall.y + 1, wall.z) == 0 and PuzzleSites.cell_sealed(wall))
	_ok("the entrance in front of the start tile, its floor stone", _solid(gapc.x, gapc.y, gapc.z) == 0
			and _solid(gapc.x, -1, gapc.z) == mat and int(s.data.start[1]) == 0)
	var step0 := PuzzleSites.at(w, s, g.x, -2, -1)
	var step1 := PuzzleSites.at(w, s, g.y, -1, 4)
	_ok("a step in front of the entrance at the floor's height, clear over it", _solid(step0.x, step0.y, step0.z) == mat
			and _solid(step1.x, step1.y, step1.z) == 0 and not PuzzleSites.cell_sealed(step0))
	var under := PuzzleSites.at(w, s, 10, 10, -2)
	var pfloor := PuzzleSites.at(w, s, 10, 10, -7)
	_ok("the pit two bricks deep under the board, its floor stone, sealed", _solid(under.x, under.y, under.z) == 0
			and _solid(pfloor.x, pfloor.y, pfloor.z) == mat and PuzzleSites.cell_sealed(pfloor))
	var tab := _parts(w, &"clue_tile")
	_ok("the rule tablet in its niche by the entrance", tab.size() == 1 and str(w.devices[tab[0]].text).begins_with("REMEMBER THE WAY"))
	var path: Array = PuzzleSites.solution(w, s)
	_ok("the way's tiles marked before you step on, numbered (%d), no crosses" % _kr_marked(w, s),
			_kr_marked(w, s) == path.size() - 2 and _parts(w, &"knight_tile").all(func(c): return ["start", "goal", "path", "plain"].has(str(w.devices[c].piece))))
	# Walked along the way: the marks fade off the start; back along it is safe.
	_kr_go(w, s, PuzzleKnightRoom.NONE)
	var q0 := _kr_q(path[0])
	_kr_go(w, s, q0)
	var shown_on_start := _kr_marked(w, s) == path.size() - 2
	_kr_go(w, s, _kr_q(path[1]), 1.0)    # in the air over it: nothing
	_kr_go(w, s, _kr_q(path[1]))
	_ok("on the start the marks still show; off it onto the next, every mark fades", shown_on_start and _kr_marked(w, s) == 0
			and PuzzleKnightRoom._q(s.data.at) == _kr_q(path[1]))
	_kr_go(w, s, _kr_q(path[2]))
	_kr_go(w, s, _kr_q(path[1]))
	_ok("back along the way is safe", _kr_open(w, s).is_empty() and PuzzleKnightRoom._q(s.data.at) == _kr_q(path[1]))
	for k in range(2, path.size()):
		_kr_go(w, s, _kr_q(path[k]))
		if k < path.size() - 1 and bool(s.solved):
			break
	_ticks(w, 1)
	_ok("walked to the gold along the way (%d steps): solved, the board shut for good" % (path.size() - 1),
			bool(s.solved) and _kr_open(w, s).is_empty())
	w.free()
	# Over many seeds and difficulties: a way of plain steps, never touching
	# itself, its length the difficulty's; walked, it solves the room.
	var all_ok := true
	var detail := ""
	for sd in 12:
		ws = _plate_site("knight_room", 100 + sd, sd % 3)
		w = ws[0]
		s = ws[1]
		var pa: Array = PuzzleSites.solution(w, s)
		var good: bool = pa.size() == int(PuzzleKnightRoom.LENGTHS[sd % 3]) + 1 and _kr_q(pa[0]) == PuzzleKnightRoom._q(s.data.start)
		for i in pa.size():
			var q := _kr_q(pa[i])
			if i > 0:
				good = good and PuzzleKnightRoom.STEPS.has(q - _kr_q(pa[i - 1]))
			for k in range(0, i - 1):
				good = good and not PuzzleKnightRoom.STEPS.has(q - _kr_q(pa[k]))
		_kr_go(w, s, PuzzleKnightRoom.NONE)
		for i in pa.size():
			_kr_go(w, s, _kr_q(pa[i]))
		_ticks(w, 1)
		if not (good and bool(s.solved)):
			all_ok = false
			detail = "seed %d: %s" % [100 + sd, str(pa)]
		w.free()
	_ok("12 seeds, 3 difficulties: each way plain steps, never touching itself, 6 / 9 / 12 long; walked it solves", all_ok, detail)
	# Wrong tiles, the pit, starting again.
	ws = _plate_site("knight_room", 23, 2)
	w = ws[0]
	s = ws[1]
	var pb0: Array = PuzzleSites.solution(w, s)
	var st := PuzzleKnightRoom._q(s.data.start)
	_kr_go(w, s, PuzzleKnightRoom.NONE)
	var side := _kr_off_way(s, st)
	_kr_go(w, s, side)
	_ok("from the entrance only the start holds: a tile beside it off the way gives way", _kr_open(w, s).has(side)
			and PuzzleKnightRoom._q(s.data.at) == PuzzleKnightRoom.NONE)
	_kr_go(w, s, side, -0.8)
	_ok("fallen in: every tile opens", bool(s.data.fallen) and _kr_open(w, s).size() == 64)
	_kr_go(w, s, Vector2i(5, 5), -0.8)
	_kr_go(w, s, st, 0.0)
	_ok("the pit keeps the board open (feet at the tiles' height over an open tile)", _kr_open(w, s).size() == 64)
	_kr_go(w, s, PuzzleKnightRoom.NONE)
	_ok("out at the entrance: the tiles shut, start again", not bool(s.data.fallen) and _kr_open(w, s).is_empty())
	# Off the way, but caught by the hands on the wall's top: the feet hang at
	# the tiles' height and never go down. It counts as the fall.
	_kr_go(w, s, st)
	var hung := _kr_off_way(s, st)
	_kr_go(w, s, hung)
	_kr_go(w, s, hung, -0.1)
	_ok("hanging over the open tile: a moment to step back first", not bool(s.data.fallen))
	for i in PuzzleKnightRoom.CATCH_TICKS:
		_kr_go(w, s, hung, -0.1)
	_ok("hanging on over it: fallen, every tile opens", bool(s.data.fallen) and _kr_open(w, s).size() == 64)
	_kr_go(w, s, PuzzleKnightRoom.NONE)
	_ok("and out by the entrance it starts again", not bool(s.data.fallen) and _kr_open(w, s).is_empty())
	_kr_go(w, s, st)
	_kr_go(w, s, _kr_q(pb0[1]))
	_kr_go(w, s, _kr_q(pb0[2]))
	var wrongs0 := int(s.get("wrongs", 0))
	var off := _kr_off_way(s, _kr_q(pb0[2]))
	_kr_go(w, s, off)
	_ok("marks faded, a tile off the way gives way under you (a wrong move)", _kr_open(w, s).has(off) and not bool(s.solved)
			and _kr_marked(w, s) == 0 and int(s.get("wrongs", 0)) == wrongs0 + 1)
	_kr_go(w, s, off, -0.8)
	_kr_go(w, s, PuzzleKnightRoom.NONE)
	_ok("fallen and out again: the marks show again", not bool(s.data.fallen) and _kr_marked(w, s) == pb0.size() - 2
			and bool(s.data.shown))
	# Saved part way (marks faded), loaded: the same, and the rest solves it.
	_kr_go(w, s, st)
	_kr_go(w, s, _kr_q(pb0[1]))
	var saved: Variant = JSON.parse_string(JSON.stringify(w.to_save()))
	var wb := _wiring()
	wb.bodies_fn = func() -> Array: return _bodies
	wb.restore(saved)
	var sb: Dictionary = wb.sites.values()[0]
	_ok("saved and loaded part way: on the way's second tile, the marks faded", str(sb.kind) == "knight_room"
			and PuzzleKnightRoom._q(sb.data.at) == _kr_q(pb0[1]) and _kr_marked(wb, sb) == 0 and not bool(sb.data.shown))
	var pb: Array = PuzzleSites.solution(wb, sb)
	for i in range(2, pb.size()):
		_kr_go(wb, sb, _kr_q(pb[i]))
	_ticks(wb, 1)
	_ok("  and the rest of the way solves it", bool(sb.solved))
	wb.free()
	# The reset lever: the board as it started.
	_kr_go(w, s, st)
	PuzzleSites.reset(w, int(s.id))
	_ok("the reset lever: every tile shut, off the board, the marks shown", _kr_open(w, s).is_empty()
			and PuzzleKnightRoom._q(s.data.at) == PuzzleKnightRoom.NONE and _parts(w, &"knight_tile").size() == 64
			and _kr_marked(w, s) == (PuzzleSites.solution(w, s) as Array).size() - 2)
	w.free()
	# Rooms only by the wrench; the wrench in and out of one.
	PuzzleSites.place_kind = ""
	var rooms := 0
	for i in 40:
		var wr := _wiring()
		_cells.clear()
		wr.place_device(Vector3i(0, 0, 0), &"solve_brick", false, false, 0)
		for id in wr.sites:
			rooms += 1 if PuzzleSites.is_room(str(wr.sites[id].kind)) else 0
		wr.free()
	PuzzleSites.place_kind = "combination"
	_ok("40 solve bricks placed: no room among them", rooms == 0)
	ws = _plate_site("sokoban", 3, 1)
	w = ws[0]
	s = ws[1]
	w.use_device(Vector3i.ZERO, "turn")
	var far := PuzzleSites.at(w, s, 35, 20, 5)
	_ok("the wrench from sokoban: a knight room, 36 studs", str(s.kind) == "knight_room"
			and Vector3i(s.hi).x == 37 and _solid(far.x, far.y, far.z) == mat)
	var pit := PuzzleSites.at(w, s, 10, 10, -2)
	w.use_device(Vector3i.ZERO, "turn")
	_ok("on: a crate jam in the same room, the knight's pit filled, its tiles gone", str(s.kind) == "crate_jam"
			and Vector3i(s.hi).x == 37 and _solid(far.x, far.y, far.z) == mat and _solid(pit.x, pit.y, pit.z) == mat
			and _parts(w, &"knight_tile").is_empty() and _parts(w, &"jam_crate").size() + _parts(w, &"jam_crate_long").size() > 0)
	_water.clear()
	PuzzleWaterLevels.fluid_fn = _wl_fluid
	w.use_device(Vector3i.ZERO, "turn")
	var cis := PuzzleSites.at(w, s, 26, 26, -12)
	var had_water := not _water.is_empty()
	_ok("on: water levels in the same room, its crates gone, its cistern dug", str(s.kind) == "water_levels"
			and Vector3i(s.hi).x == 37 and _parts(w, &"jam_crate").is_empty() and _parts(w, &"jam_crate_long").is_empty()
			and _parts(w, &"sluice_wheel").size() == 5 and _solid(cis.x, cis.y, cis.z) == 0)
	w.use_device(Vector3i.ZERO, "turn")
	_ok("on: beat the timer in the same room, the wheels gone, its cistern filled", str(s.kind) == "timing_run"
			and Vector3i(s.hi).x == 37 and _parts(w, &"sluice_wheel").is_empty() and _solid(cis.x, cis.y, cis.z) == mat
			and _parts(w, &"timer_brick").size() == 1)
	w.use_device(Vector3i.ZERO, "turn")
	_ok("and on: back to 20 studs, the room's walls gone, its cistern filled", str(s.kind) == PuzzleSites.KINDS[0]
			and Vector3i(s.hi).x == 21 and _solid(far.x, far.y, far.z) == 0 and _solid(pit.x, pit.y, pit.z) == mat
			and _solid(cis.x, cis.y, cis.z) == mat and _parts(w, &"sluice_wheel").is_empty())
	_ok("  its water taken with it (none left to spill)", had_water and _water.is_empty(), str(_water.size()))
	PuzzleWaterLevels.fluid_fn = Callable()
	w.free()
	PuzzleSites.reseal(_w)


# --- timing locks (MinePuzzles.md 21.9) -------------------------------------------

func _timing() -> void:
	print("timing")
	var ok_all := true
	var bad := ""
	var n := 0
	for diff in [0, 1, 2]:
		for sd in 5:
			var ws := _plate_site("timing_pulse", sd * 13 + diff, diff)
			var w: MineWiring = ws[0]
			var s: Dictionary = ws[1]
			n += 1
			var why := ""
			var m := int(s.data.get("m", 0))
			if m != (3 if diff == 2 else 2) or _parts(w, &"delay").size() != m * PuzzleTiming.DELAYS:
				why = "%d chains, %d delays" % [m, _parts(w, &"delay").size()]
			var plan: Array = PuzzleTiming.pulse_plan(s)
			if why == "" and _tp_play(w, s, plan, -1) != [true, true]:
				why = "the plan %s: lamp / solved %s" % [str(plan), str(_tp_play(w, s, plan, -1))]
			w.free()
			if why == "":
				# One press late by a pulse: the pulses miss.
				var ws2 := _plate_site("timing_pulse", sd * 13 + diff, diff)
				var w2: MineWiring = ws2[0]
				var s2: Dictionary = ws2[1]
				var late := plan.duplicate()
				late[0] = int(late[0]) + int(s2.data.pulse)
				var got := _tp_play(w2, s2, late, -1)
				if got != [false, false]:
					why = "late by a pulse %s: lamp / solved %s" % [str(late), str(got)]
				w2.free()
			if why != "":
				ok_all = false
				bad = "pulse seed %d diff %d: %s" % [sd * 13 + diff, diff, why]
	_ok("meet the pulse (%d): pressed at the plan's ticks the REAL gate lights, solved; late by a pulse, neither" % n,
			ok_all, bad)
	var hw := _plate_site("timing_pulse", 4, 1)
	var dl: Vector3i = _parts(hw[0], &"delay")[0]
	var st := int(hw[0].devices[dl].setting)
	hw[0].use_device(dl, "use")
	_ok("a held delay is not stepped by RMB", int(hw[0].devices[dl].setting) == st)
	hw[0].free()
	# Beat the timer.
	ok_all = true
	bad = ""
	n = 0
	for diff in [0, 1, 2]:
		for sd in 4:
			var ws := _plate_site("timing_run", sd * 17 + diff, diff)
			var w: MineWiring = ws[0]
			var s: Dictionary = ws[1]
			n += 1
			var why := ""
			var levers := _parts(w, &"lever")
			var t := PuzzleTiming.part_of(w, s, &"timer_brick", -99)
			if levers.size() != [3, 4, 5][diff] or not w.devices.has(t):
				why = "%d levers" % levers.size()
			elif Vector3i(s.hi).x - Vector3i(s.lo).x != PuzzleSites.ROOM_SIZE - 1:
				why = "not a room"
			elif WiringLogic.seconds(w.devices[t]) != int(s.data.secs) or int(s.data.secs) < 5:
				why = "the timer's seconds %d, the site's %d" % [WiringLogic.seconds(w.devices[t]), int(s.data.secs)]
			if why == "":
				w.use_device(levers[0], "use")
				_ticks(w, 2)
				w.use_device(PuzzleTiming.part_of(w, s, &"button", -1), "use")
				_ticks(w, 3)
				if bool(w.devices[levers[0]].on):
					why = "a lever thrown before the start stayed on"
				for c in levers:
					w.use_device(c, "use")
					_ticks(w, 2)
				_ticks(w, 3)
				if why == "" and not bool(s.solved):
					why = "every lever in time: not solved"
				if why == "" and int(w.devices[t].get("left", 0)) != 0:
					why = "the timer still runs"
			if why != "":
				ok_all = false
				bad = "run seed %d diff %d: %s" % [sd * 17 + diff, diff, why]
			w.free()
	_ok("beat the timer (%d): a room; the button starts it, every lever in time solves it and stops it" % n, ok_all, bad)
	var rw := _plate_site("timing_run", 9, 1)
	var w3: MineWiring = rw[0]
	var s3: Dictionary = rw[1]
	var levers3 := _parts(w3, &"lever")
	w3.use_device(PuzzleTiming.part_of(w3, s3, &"button", -1), "use")
	_ticks(w3, 3)
	for c in levers3.slice(0, levers3.size() - 1):
		w3.use_device(c, "use")
	_ticks(w3, int(s3.data.secs) * 10 + 8)
	_ok("one lever short at 0: the levers fall back, not solved", not bool(s3.solved)
			and levers3.all(func(c): return not bool(w3.devices[c].on)), PuzzleSites.last_said)
	_ok("  the bell is said", PuzzleSites.last_said.contains("time is up"), PuzzleSites.last_said)
	var tt := PuzzleTiming.part_of(w3, s3, &"timer_brick", -99)
	var tsec := WiringLogic.seconds(w3.devices[tt])
	w3.use_device(tt, "use")
	_ok("a held timer is not stepped by RMB", WiringLogic.seconds(w3.devices[tt]) == tsec)
	var saved: Variant = JSON.parse_string(JSON.stringify(w3.to_save()))
	var w4 := _wiring()
	w4.restore(saved)
	var s4: Dictionary = w4.sites.values()[0]
	var t4 := PuzzleTiming.part_of(w4, s4, &"timer_brick", -99)
	_ok("saved and loaded: the timer's own seconds, held", w4.devices.has(t4) and WiringLogic.seconds(w4.devices[t4]) == tsec
			and bool(w4.devices[t4].get("held", false)))
	w4.use_device(PuzzleTiming.part_of(w4, s4, &"button", -1), "use")
	_ticks(w4, 3)
	for c in _parts(w4, &"lever"):
		w4.use_device(c, "use")
	_ticks(w4, 3)
	_ok("  again from the button, every lever: solved", bool(s4.solved))
	w4.free()
	w3.free()
	PuzzlePlates.slow = true
	var sw := _plate_site("timing_run", 9, 1)
	var slow_secs := int(sw[1].data.secs)
	sw[0].free()
	PuzzlePlates.slow = false
	_ok("the slower setting: about twice the seconds (%d, %d)" % [slow_secs, tsec], slow_secs >= tsec * 2 - 1 and slow_secs <= tsec * 2 + 1)


## Press each button by RMB at its plan's tick (-1 none); then tick on.
## [the AND's lamp lit at any tick, solved].
func _tp_play(w: MineWiring, s: Dictionary, plan: Array, _skip: int) -> Array:
	var lamp := PuzzleTiming.part_of(w, s, &"lamp", 401)
	var hi := 0
	for v in plan:
		hi = maxi(hi, int(v))
	var lit := false
	for t in hi + 80:
		for i in plan.size():
			if int(plan[i]) == t:
				w.use_device(PuzzleTiming.part_of(w, s, &"button", i), "use")
		w.tick()
		lit = lit or bool(w.devices[lamp].get("lit", false))
	return [lit, bool(s.solved)]


# --- weigh and compare (MinePuzzles.md 21.10) ---------------------------------------

func _cmp_fill(w: MineWiring, jug: Vector3i, stuff: String, halves: int) -> bool:
	_jug_use(w, jug, &"", 0, "use2")
	for k in halves:
		if not _jug_use(w, jug, &"bucket" if stuff == "water" else &"sand", 9):
			return false
	return true


func _compare() -> void:
	print("compare")
	var ok_all := true
	var bad := ""
	var n := 0
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for diff in [0, 1, 2]:
		for sd in 6:
			var ws := _plate_site("weigh_compare", sd * 2 * 7 + diff * 2, diff)   # even: chain
			var w: MineWiring = ws[0]
			var s: Dictionary = ws[1]
			n += 1
			var why := ""
			if str(s.data.get("layout", "")) != "chain":
				why = "not a chain"
			elif int(s.data.answers) < 1 or int(s.data.answers) > [6, 3, 2][diff]:
				why = "%d answers" % int(s.data.answers)
			elif bool(s.solved):
				why = "starts solved"
			var nn := int(s.data.get("n", 0))
			# Random fillings: every lamp as the model says.
			for trial in 6:
				if why != "":
					break
				for i in nn:
					var f: Array = PuzzleWeights.FILLINGS[rng.randi_range(0, PuzzleWeights.FILLINGS.size() - 1)]
					_cmp_fill(w, PuzzleCompare.jug_of(w, s, i), str(f[0]), int(f[1]))
				_ticks(w, 4)
				var wts := PuzzleCompare.weights_now(w, s)
				var ri := 0
				for r in s.data.rels:
					var lit := bool(w.devices[PuzzleCompare.lamp_of(w, s, 300 + ri)].get("lit", false))
					if lit != PuzzleCompare.rel_on(r, wts):
						why = "weights %s, relation %s: lamp %s" % [str(wts), str(r), lit]
						break
					ri += 1
			if why == "":
				var w2 := _plate_site("weigh_compare", sd * 2 * 7 + diff * 2, diff)
				var mw: MineWiring = w2[0]
				var ms: Dictionary = w2[1]
				for p in PuzzleSites.solution(mw, ms):
					_cmp_fill(mw, PuzzleCompare.jug_of(mw, ms, int(p[0])), str(p[1]), int(p[2]))
				_ticks(mw, PuzzleCompare.HOLD - 3)
				if bool(ms.solved):
					why = "solved before it was held"
				_ticks(mw, 8)
				if why == "" and not bool(ms.solved):
					why = "its answer did not solve it: %s" % str(PuzzleCompare.weights_now(mw, ms))
				mw.free()
			if why != "":
				ok_all = false
				bad = "chain seed %d diff %d: %s" % [sd * 2 * 7 + diff * 2, diff, why]
			w.free()
	_ok("weigh and compare, chain (%d): few answers, none empty; the REAL lamps as the model; its answer solves it held" % n,
			ok_all, bad)
	var hw := _plate_site("weigh_compare", 4, 1)
	var cm: Vector3i = _parts(hw[0], &"comparator")[0]
	var th := int(hw[0].devices[cm].setting)
	hw[0].use_device(cm, "use")
	_ok("a held comparator is not stepped by RMB", int(hw[0].devices[cm].setting) == th)
	hw[0].free()
	# Balance.
	ok_all = true
	bad = ""
	n = 0
	for diff in [0, 1, 2]:
		for sd in 5:
			var seed: int = sd * 2 * 7 + diff * 2 + 1   # odd: balance
			var ws := _plate_site("weigh_compare", seed, diff)
			var w: MineWiring = ws[0]
			var s: Dictionary = ws[1]
			n += 1
			var why := ""
			var pairs: Array = s.data.get("pairs", [])
			if str(s.data.get("layout", "")) != "balance" or pairs.size() != diff + 1:
				why = "%d pairs" % pairs.size()
			for j in pairs.size():
				if why != "":
					break
				if bool(pairs[j].bare):
					continue
				var hid := PuzzleCompare.jug_of(w, s, j * 2)
				if _jug_use(w, hid, &"bucket", 9):
					why = "the sealed jug took water"
				# Try each filling: the lamps as the scale says.
				for f in PuzzleWeights.FILLINGS:
					_cmp_fill(w, PuzzleCompare.jug_of(w, s, j * 2 + 1), str(f[0]), int(f[1]))
					_ticks(w, 4)
					var mine := PuzzleWeights.jug_weight(str(f[0]), int(f[1]))
					var back_lit := bool(w.devices[PuzzleCompare.lamp_of(w, s, 300 + j * 2)].get("lit", false))
					var front_lit := bool(w.devices[PuzzleCompare.lamp_of(w, s, 301 + j * 2)].get("lit", false))
					if back_lit != (int(pairs[j].hidden) >= mine) or front_lit != (mine >= int(pairs[j].hidden)):
						why = "pair %d hidden %d, mine %d: lamps %s / %s" % [j, int(pairs[j].hidden), mine, back_lit, front_lit]
						break
			if why == "":
				var w2 := _plate_site("weigh_compare", seed, diff)
				var mw: MineWiring = w2[0]
				var ms: Dictionary = w2[1]
				for p in PuzzleSites.solution(mw, ms):
					if bool(p[3]):
						var bx := mw.device_box(PuzzleCompare.plate_of(mw, ms, int(p[0])))
						_bodies = [Vector3(bx.get_center().x, bx.end.y, bx.get_center().z)]
					else:
						_cmp_fill(mw, PuzzleCompare.jug_of(mw, ms, int(p[0])), str(p[1]), int(p[2]))
				_ticks(mw, PuzzleCompare.HOLD + 6)
				if not bool(ms.solved):
					why = "its answer did not solve it: %s" % str(PuzzleCompare.weights_now(mw, ms))
				_bodies = []
				mw.free()
			if why != "":
				ok_all = false
				bad = "balance seed %d diff %d: %s" % [seed, diff, why]
			w.free()
	_ok("weigh and compare, balance (%d): the lamps as the scale says, the sealed jug shut, its answer solves it" % n,
			ok_all, bad)


# --- the gear lock (MineKinetics.md 10) ------------------------------------------------

## RMB on peg k until it is `want` (a state index).
func _peg_to(w: MineWiring, s: Dictionary, k: int, want: int) -> void:
	var c := PuzzleSites._vi(s.data.cells[k])
	for i in 3:
		if PuzzleGears.STATES.find(w.devices[c].item) == want:
			return
		w.use_device(c, "use")


## A gear lock's solution laid: the motor turned round if it must be (K6),
## then the pegs. `way_too`: false leaves the motor as it is.
func _gear_solve(w: MineWiring, s: Dictionary, way_too := true) -> void:
	for p in PuzzleSites.solution(w, s):
		if int(p[0]) < 0:
			if way_too and PuzzleGears.motor_dir(w, s) != int(p[1]):
				w.use_device(PuzzleGears.motor_of(w, s), "use2")
			continue
		_peg_to(w, s, int(p[0]), PuzzleGears.STATES.find(p[1]))


func _gears() -> void:
	print("gears")
	# The search against every setting, counted the slow way.
	var brute := 0
	for code in int(pow(3, 6)):
		var st: Array = []
		var x := code
		for k in 6:
			st.append(x % 3)
			x = int(x / 3.0)
		if absf(absf(PuzzleGears.out_rpm(st, 3, 32.0)) - 128.0) < 0.01:
			brute += 1
	_ok("the answers searched as every setting counts them (3 columns, x4)",
			PuzzleGears.answers(3, 32.0, 128.0).size() == brute and brute > 0, "%d vs %d" % [PuzzleGears.answers(3, 32.0, 128.0).size(), brute])
	_ok("a jam: two layers meshing two ways turn nothing", PuzzleGears.out_rpm([2, 1, 1, 2], 2, 32.0) == 0.0
			and absf(PuzzleGears.out_rpm([2, 0, 1, 0], 2, 32.0)) == 64.0 and PuzzleGears.out_rpm([1, 1, 1, 1], 2, 32.0) == 0.0)
	var reach := ""
	for sz in PuzzleGears.SIZES:
		for sg in [1, -1]:
			var cnt := PuzzleGears.answers(int(sz[0]), 32.0, 32.0 * pow(2.0, int(sz[1]) * sg)).size()
			reach += "%d cols 2^%d: %d; " % [int(sz[0]), int(sz[1]) * sg, cnt]
			if cnt == 0:
				reach = "UNREACHED " + reach
	_ok("every difficulty's target can be reached", not reach.begins_with("UNREACHED") and not reach.contains("UNREACHED"), reach)
	print("  answers by size: ", reach)
	var ok_all := true
	var bad := ""
	var n := 0
	var wrong_way := 0
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	for diff in [0, 1, 2]:
		for sd in 5:
			var ws := _plate_site("gear_lock", sd * 7 + diff, diff)
			var w: MineWiring = ws[0]
			var s: Dictionary = ws[1]
			n += 1
			var why := ""
			var meter := PuzzleGears.meter_of(w, s)
			if not s.data.has("cells"):
				why = "not laid"
			elif int(s.data.answers) < 1:
				why = "no answer"
			elif int(s.data.t) == int(s.data.m):
				why = "the motor's own speed"
			elif bool(s.solved) or float(w.devices[meter].get("rpm", 0.0)) != 0.0:
				why = "starts turning or solved"
			elif (s.data.cells as Array).size() != int(s.data.n) * 2:
				why = "%d pegs" % (s.data.cells as Array).size()
			elif diff == 2 and (s.data.fixed as Array).size() != 2:
				why = "%d fixed" % (s.data.fixed as Array).size()
			# Random pegs: the REAL meter as the model says.
			for trial in 8:
				if why != "":
					break
				for k in (s.data.cells as Array).size():
					if not (s.data.fixed as Array).has(k):
						_peg_to(w, s, k, rng.randi_range(0, 2))
				_ticks(w, 3)
				var st := PuzzleGears.states_now(w, s)
				var want := PuzzleGears.out_rpm(st, int(s.data.n), float(s.data.m) * PuzzleGears.motor_dir(w, s))
				var got := float(w.devices[meter].get("rpm", 0.0))
				if absf(want - got) > 0.01:
					why = "pegs %s: the meter %.1f, the model %.1f" % [str(st), got, want]
			if why == "" and diff == 2:
				var fc := PuzzleSites._vi(s.data.cells[int(s.data.fixed[0])])
				var it: StringName = w.devices[fc].item
				w.use_device(fc, "use")
				if w.devices[fc].item != it:
					why = "a fixed peg changed"
			if why == "":
				var w2 := _plate_site("gear_lock", sd * 7 + diff, diff)
				var mw: MineWiring = w2[0]
				var ms: Dictionary = w2[1]
				# K6: the pegs right and the motor the wrong way round do not
				# solve it; turned round, they do.
				_gear_solve(mw, ms, false)
				if PuzzleGears.motor_dir(mw, ms) != int(ms.data.need):
					_ticks(mw, PuzzleGears.HOLD + 3)
					if bool(ms.solved):
						why = "solved turning the wrong way"
					wrong_way += 1
				_gear_solve(mw, ms)
				_ticks(mw, PuzzleGears.HOLD - 3)
				if bool(ms.solved):
					why = "solved before it was held"
				_ticks(mw, 8)
				var mr := float(mw.devices[PuzzleGears.meter_of(mw, ms)].get("rpm", 0.0))
				if why == "" and not bool(ms.solved):
					why = "its answer did not solve it (meter %.1f, want %d)" % [mr, int(ms.data.t)]
				elif why == "" and absf(mr - float(ms.data.t) * float(ms.data.way)) > 0.01:
					why = "solved, the meter at %.1f, not %d %s" % [mr, int(ms.data.t), PuzzleGears.way_name(int(ms.data.way))]
				mw.free()
			if why != "":
				ok_all = false
				bad = "seed %d diff %d: %s" % [sd * 7 + diff, diff, why]
			w.free()
	_ok("gear lock (%d): an answer, not the motor's speed; the REAL meter as the model, signed; its answer solves it held, the right way round only (%d started wrong)" % [n, wrong_way],
			ok_all and wrong_way > 0, bad)
	var hw := _plate_site("gear_lock", 3, 1)
	var hs: Dictionary = hw[1]
	var mo: Vector3i = _parts(hw[0], &"motor")[0]
	var lv: Vector3i = _parts(hw[0], &"lever")[0]
	var set0 := int(hw[0].devices[mo].setting)
	hw[0].use_device(mo, "use")
	hw[0].use_device(lv, "use")
	_ok("the held motor and lever are not changed by RMB", int(hw[0].devices[mo].setting) == set0 and bool(hw[0].devices[lv].on))
	var dir0 := int(hw[0].devices[mo].get("dir", 1))
	hw[0].use_device(mo, "use2")
	_ok("K6: shift + RMB turns the held motor round, its speed kept", int(hw[0].devices[mo].get("dir", 1)) == -dir0
			and int(hw[0].devices[mo].setting) == set0)
	_ok("K6: the tablet names the way round", (hs.devs as Array).any(func(c): return hw[0].devices.has(c) and hw[0].devices[c].item == &"clue_tile" and str(hw[0].devices[c].get("text", "")).contains("WISE SEEN FROM ABOVE")))
	var pc := PuzzleSites._vi(hs.data.cells[1])
	_peg_to(hw[0], hs, 1, 2)
	hw[0].use_device(pc, "use2")
	_ok("shift + RMB steps a peg back (large cog -> cog)", hw[0].devices[pc].item == &"cog")
	_ok("a peg is not turned by the wrench", not hw[0].use_device(pc, "turn") and int(hw[0].devices[pc].facing) == Kinetics.FACE_UP)
	_ok("a peg keeps its place in the site (sealed, its number)", PuzzleSites.device_sealed(hw[0], pc) and int(hw[0].devices[pc].k) == 1)
	hw[0].free()


# --- temples (MinePuzzles.md 21.11) ------------------------------------------------

func _temple() -> void:
	print("temple")
	var same := true
	var shape_ok := true
	var bad := ""
	for sd in 40:
		var p := PuzzleTemple.plan(sd, 0, 18, 0, sd % 4)
		if str(p) != str(PuzzleTemple.plan(sd, 0, 18, 0, sd % 4)):
			same = false
		var hs: Array = p.halls
		if hs.size() < 2 or hs.size() > 4:
			shape_ok = false
			bad = "seed %d: %d halls" % [sd, hs.size()]
		for j in hs.size():
			if j > 0 and int(hs[j].difficulty) < int(hs[j - 1].difficulty):
				shape_ok = false
				bad = "seed %d: easier deeper" % sd
			if PuzzleTemple.ROOMS.has(str(hs[j].kind)) and j != hs.size() - 1:
				shape_ok = false
				bad = "seed %d: a room not last" % sd
	_ok("temple plans (40): the same seed the same temple", same)
	_ok("  2-4 halls, never easier deeper, a room only last", shape_ok, bad)
	var w := _wiring()
	_cells.clear()
	PuzzleTemple.kinds_override = ["combination"]
	var p := PuzzleTemple.plan(3, 0, 18, 0, 0)
	PuzzleTemple.kinds_override = []
	var n := (p.halls as Array).size()
	PuzzleTemple.lay(w, p)
	_ticks(w, 3)
	var mat := PuzzleSites.temple_material()
	var top := PuzzleTemple.DEPTH * PuzzleTemple.COURSE
	var sh := PuzzleTemple.cell(p, 0, -PuzzleTemple.STAIR - 4, top - 1)
	_ok("the shrine's floor is stone at the ground's top, air over it", _solid(sh.x, sh.y, sh.z) == mat
			and _solid(sh.x, sh.y + 1, sh.z) == 0)
	var stair_ok := true
	for st in PuzzleTemple.DEPTH:
		var k0 := -PuzzleTemple.STAIR - 2 + st * 2
		var fl := top - PuzzleTemple.COURSE * (st + 1)
		var a := PuzzleTemple.cell(p, 0, k0, fl)
		var rf := PuzzleTemple.cell(p, 0, k0, fl + PuzzleTemple.SHRINE_TALL + 1)
		var wl := PuzzleTemple.cell(p, -2, k0, fl + 4)
		if _solid(a.x, a.y, a.z) != 0 or _solid(a.x, a.y - 1, a.z) != mat or _solid(rf.x, rf.y, rf.z) != mat \
				or _solid(wl.x, wl.y, wl.z) != mat:
			stair_ok = false
			bad = "step %d at %s" % [st, a]
	_ok("the stair: a course down every 2 studs to the halls' floor, walled and roofed", stair_ok, bad)
	var sites_ok := w.sites.size() == n
	for id in w.sites:
		var s: Dictionary = w.sites[id]
		var j := int(s.get("hall", -1))
		var h: Dictionary = p.halls[j]
		var hb := PuzzleTemple.box(p, PuzzleTemple.hall_c(h).x, PuzzleTemple.hall_c(h).y, PuzzleTemple.hall_k(p, j),
				PuzzleTemple.hall_k(p, j) + PuzzleTemple.hall_len(h) - 1, 0, 0)
		var lo: Vector3i = s.lo
		var hi: Vector3i = s.hi
		if lo.x < hb[0].x or lo.z < hb[0].z or hi.x > hb[1].x or hi.z > hb[1].z or str(s.kind) != "combination":
			sites_ok = false
			bad = "hall %d: site %s..%s, hall %s..%s" % [j, lo, hi, hb[0], hb[1]]
		if not s.has("trap") or int(s.trap) == int(s.channel):
			sites_ok = false
	_ok("a site in each hall (%d), inside it, each with a trap channel of its own" % n, sites_ok, bad)
	var doors := _parts(w, &"door")
	_ok("a door after each hall (%d), shut and bound" % doors.size(), doors.size() == n
			and doors.all(func(c): return not w.is_open(c) and w.devices[c].has("bound")))
	var hall_mid := func(j: int) -> Vector3i:
		var hh: Dictionary = p.halls[j]
		return PuzzleTemple.cell(p, 0, PuzzleTemple.hall_k(p, j) + PuzzleTemple.hall_len(hh) - 2, 2)
	var chamber := PuzzleTemple.cell(p, 0, PuzzleTemple.hall_k(p, n) + 4, 2)
	var sealed_ok := not PuzzleSites.cell_sealed(hall_mid.call(0)) and PuzzleSites.cell_sealed(chamber)
	for j in range(1, n):
		sealed_ok = sealed_ok and PuzzleSites.cell_sealed(hall_mid.call(j))
	_ok("the first hall open, every hall past it and the chamber sealed", sealed_ok)
	var s0: Dictionary = {}
	var s1: Dictionary = {}
	for id in w.sites:
		if int(w.sites[id].hall) == 0:
			s0 = w.sites[id]
		if int(w.sites[id].hall) == 1:
			s1 = w.sites[id]
	var trap_rx := Vector3i(1 << 30, 0, 0)
	for c in w.devices:
		if w.devices[c].item == &"wire_receiver" and int(w.devices[c].setting) == int(s0.trap):
			trap_rx = c
	PuzzleSites.wrong(w, s0)
	_ticks(w, 3)
	var on_now := w.devices.has(trap_rx) and w.output_of(trap_rx) > 0
	_ticks(w, PuzzleSites.WRONG_TICKS + 4)
	_ok("a wrong move: the hall's trap receiver on, then off again", on_now and w.output_of(trap_rx) == 0,
			"%s, then %d" % [on_now, w.output_of(trap_rx) if w.devices.has(trap_rx) else -1])
	# 21.12: the traps by depth, the shooters loaded, the lamps lit.
	var want := {&"smoke_vent": 0, &"dispenser": 0, &"alarm": 0}
	for hh in p.halls:
		match int(hh.difficulty):
			0:
				want[&"smoke_vent"] += 2
			1:
				want[&"dispenser"] += 2
			_:
				want[&"dispenser"] += 4
				want[&"alarm"] += 1
	var got := {}
	for it in want:
		got[it] = _parts(w, it).size()
	var loaded := true
	for c in _parts(w, &"dispenser"):
		var st0 = w.devices[c].slots[0]
		loaded = loaded and st0 != null and (st0 as ItemStack).id == &"arrow" and (st0 as ItemStack).count == PuzzleTemple.ARROWS
	var difs: Array = []
	for hh in p.halls:
		difs.append(int(hh.difficulty))
	_ok("the traps by depth (difficulties %s): %s, the shooters holding %d arrows" % [str(difs), str(got), PuzzleTemple.ARROWS],
			str(got) == str(want) and loaded, str(want))
	var lamps := _parts(w, &"lamp")
	var lit := 0
	for c in lamps:
		if bool(w.devices[c].get("lit", false)):
			lit += 1
	_ok("the halls and chamber lit: %d of %d lamps lit (4 a hall, 2 in the chamber; the trap lamps dark)" % [lit, lamps.size()],
			lit == 4 * n + 2 and lamps.size() == 5 * n + 2)
	var sh_hall: Dictionary = s1 if int(p.halls[1].difficulty) >= 1 else {}
	if not sh_hall.is_empty():
		var near: Array = []
		var slo: Vector3i = sh_hall.lo
		for c in _parts(w, &"dispenser"):
			if absi(c.x - slo.x) < 30 and absi(c.z - slo.z) < 30:
				near.append(c)
		var before := 0
		for c in near:
			before += (w.devices[c].slots[0] as ItemStack).count if w.devices[c].slots[0] != null else 0
		PuzzleSites.wrong(w, sh_hall)
		_ticks(w, 3)
		var after := 0
		for c in near:
			after += (w.devices[c].slots[0] as ItemStack).count if w.devices[c].slots[0] != null else 0
		_ok("a wrong move in a shooters' hall: each fires an arrow (%d -> %d)" % [before, after], near.size() >= 2 and after == before - near.size())
		_ticks(w, PuzzleSites.WRONG_TICKS + 4)
	var code: Array = PuzzleSites.solution(w, s0)
	var i := 0
	for c in s0.devs:
		if w.devices.has(c) and w.devices[c].item == &"dial":
			w.devices[c].setting = int(code[i])
			i += 1
	s0.dirty = true
	w._logic_dirty = true
	_ticks(w, 4)
	var door0 := Vector3i(1 << 30, 0, 0)
	for c in doors:
		if int(w.devices[c].bound) == int(s0.id):
			door0 = c
	_ok("the first hall solved: its door opens", bool(s0.solved) and w.is_open(door0), "solved %s, door %s %s, bound %s" % [s0.solved, door0, w.is_open(door0) if w.devices.has(door0) else "none", str(doors.map(func(c): return w.devices[c].get("bound", -1)))])
	_ok("  the second hall's seal lifts%s" % ("; the third's stays" if n > 2 else ", the chamber's stays"),
			not PuzzleSites.cell_sealed(hall_mid.call(1)) and PuzzleSites.cell_sealed(hall_mid.call(2) if n > 2 else chamber))
	var saved: Variant = JSON.parse_string(JSON.stringify(w.to_save()))
	var w2 := _wiring()
	w2.restore(saved)
	_ticks(w2, 3)
	var t2 := 0
	for id in w2.sites:
		if w2.sites[id].has("trap") and w2.sites[id].has("guard"):
			t2 += 1
	_ok("saved and loaded: the trap channels and guards, the same seal", t2 == n
			and not PuzzleSites.cell_sealed(hall_mid.call(1)) and PuzzleSites.cell_sealed(chamber))
	w2.free()
	w.free()
	PuzzleSites.reseal(_w)
	# The queue: a piece a call, saved.
	var w3 := _wiring()
	_cells.clear()
	PuzzleTemple.queue.clear()
	PuzzleTemple.start(p)
	var calls := 0
	PuzzleTemple.tend(w3)
	calls += 1
	var mid_q: Variant = JSON.parse_string(JSON.stringify(PuzzleTemple.to_save()))
	PuzzleTemple.from_save(mid_q)
	while PuzzleTemple.tend(w3):
		calls += 1
	_ok("the queue lays a piece (or a shell's slab, 21.13) a call (%d calls for %d pieces), saved part way and on" % [calls, n * 3 + 4], calls > n * 3 + 4 and w3.sites.size() == n
			and _parts(w3, &"door").size() == n and _parts(w3, &"not_gate").size() == 4 * n + 2)
	w3.free()
	PuzzleSites.reseal(_w)


# --- crate jam (MinePuzzles.md 21.5) -------------------------------------------

## Feet in the middle of square `sq` (j * 6 + i), `dy` over the floor's top.
func _cj_feet(w: MineWiring, s: Dictionary, sq: int, dy := 0.0) -> Vector3:
	var i := sq % PuzzleCrateJam.N
	var j := sq / PuzzleCrateJam.N
	var a := PuzzleSites.at(w, s, PuzzleCrateJam.OFF + i * PuzzleCrateJam.SQ + 2, PuzzleCrateJam.OFF + j * PuzzleCrateJam.SQ + 2)
	return Vector3((a.x + 0.5) * w._stud, float(Vector3i(s.solve).y) * w._plate + dy, (a.z + 0.5) * w._stud)


## Push [crate, way] the player's way: stand behind its end, RMB.
func _cj_push(w: MineWiring, s: Dictionary, m: Array) -> bool:
	var n := int(m[0])
	_bodies = [_cj_feet(w, s, PuzzleCrateJam.behind(s.data.pieces[n], int(m[1])))]
	var ok := w.use_device(PuzzleCrateJam.device_of(w, s, n), "use")
	_bodies = []
	return ok


## "" if every crate's device lies where the model says, else why not.
func _cj_ok(w: MineWiring, s: Dictionary) -> String:
	for n in (s.data.pieces as Array).size():
		var dc := PuzzleCrateJam.device_of(w, s, n)
		if not w.devices.has(dc):
			return "crate %d has no device" % n
		var r := PuzzleCrateJam.rect(w, s, s.data.pieces[n])
		var lo: Vector3i = r[0]
		var hi: Vector3i = r[1]
		var cells: Array = w.cells_of(dc, w.devices[dc].item, int(w.devices[dc].facing))
		var want := (hi.x - lo.x + 1) * (hi.y - lo.y + 1) * (hi.z - lo.z + 1)
		if cells.size() != want:
			return "crate %d: %d cells, its rectangle %d" % [n, cells.size(), want]
		for q in cells:
			if q.x < lo.x or q.y < lo.y or q.z < lo.z or q.x > hi.x or q.y > hi.y or q.z > hi.z:
				return "crate %d: cell %s outside %s..%s" % [n, q, lo, hi]
	return ""


## Stand on the exit square (on the floor, or `dy` up) and tick.
func _cj_exit(w: MineWiring, s: Dictionary, dy := 0.0) -> void:
	_bodies = [_cj_feet(w, s, PuzzleCrateJam.cell(int(s.data.exit), PuzzleCrateJam.N - 1), dy)]
	_ticks(w, 2)
	_bodies = []


func _crate_jam() -> void:
	print("crate jam")
	# The table: every answer, pushed by the game's rules, opens the exit in
	# exactly its graded pushes; a search finds none shorter; none starts open;
	# mirrored it still works.
	var table := PuzzleCrateJam.table()
	var t_ok := true
	var detail := ""
	var per := [0, 0, 0]
	for k in table.size():
		var b: Dictionary = table[k]
		var e := int(b.entrance)
		var x := int(b.exit)
		var end := PuzzleCrateJam.play(b.pieces, e, b.solution)
		var good: bool = not PuzzleCrateJam.is_open(b.pieces, e, x) and not end.is_empty() \
				and PuzzleCrateJam.is_open(end, e, x) and (b.solution as Array).size() == int(b.moves) \
				and e <= 1 and PuzzleCrateJam.region(b.pieces, e) != 0
		if good and k % 4 == 0:
			good = PuzzleCrateJam.solve(b.pieces, e, x).size() == int(b.moves)
		if good and k % 4 == 1:
			var mb := PuzzleCrateJam.mirrored(b)
			var me := PuzzleCrateJam.play(mb.pieces, int(mb.entrance), mb.solution)
			good = not me.is_empty() and PuzzleCrateJam.is_open(me, int(mb.entrance), int(mb.exit))
		if not good:
			t_ok = false
			detail = "board %d" % k
		for gi in 3:
			var g: Array = PuzzleCrateJam.GRADES[gi]
			if int(b.moves) >= int(g[0]) and int(b.moves) <= int(g[1]):
				per[gi] += 1
	_ok("the board table (%d): each answer opens the exit in its graded pushes, none shorter, none open at the start, mirrored too"
			% table.size(), t_ok and table.size() >= 60, detail)
	_ok("every grade has boards %s" % str(per), per.all(func(c): return c >= 15))
	# The rules on boards of the probe's own.
	_ok("a push that would cover the entrance: 'shut'", PuzzleCrateJam.why_not([[1, 1, 2, 1]], 1, 0, -1) == "shut")
	_ok("from its other end it goes", PuzzleCrateJam.why_not([[1, 1, 2, 1]], 1, 0, 1) == "")
	_ok("nowhere to stand behind its end (the board's edge): 'behind'", PuzzleCrateJam.why_not([[0, 2, 2, 0]], 1, 0, 1) == "behind")
	_ok("a square behind it walled off from the entrance: 'behind'",
			PuzzleCrateJam.why_not([[0, 1, 2, 0], [2, 0, 2, 1], [1, 3, 2, 0], [3, 2, 2, 0]], 0, 1, -1) == "behind")
	_ok("against the board's edge: 'blocked'", PuzzleCrateJam.why_not([[4, 5, 2, 0]], 1, 0, 1) == "blocked")
	_ok("a push moves it one square", PuzzleCrateJam.pushed([[1, 1, 2, 1]], 0, 1) == [[1, 2, 2, 1]])
	# Laid in the world.
	var ws := _plate_site("crate_jam", 7, 1)
	var w: MineWiring = ws[0]
	var s: Dictionary = ws[1]
	var mat := PuzzleSites.temple_material()
	var en := PuzzleCrateJam.span(int(s.data.entrance))
	var ex := PuzzleCrateJam.span(int(s.data.exit))
	_ok("a room site: 36 studs, its entrance clear of the solve brick and the lever",
			Vector3i(s.hi).x - Vector3i(s.lo).x == 35 and (en.y < 15 or en.x > 20), "%s" % en)
	var crates := _parts(w, &"jam_crate").size() + _parts(w, &"jam_crate_long").size()
	_ok("its crates laid where the model says, sealed", crates == (s.data.pieces as Array).size() and _cj_ok(w, s) == ""
			and _parts(w, &"jam_crate").all(func(c): return PuzzleSites.device_sealed(w, c)), _cj_ok(w, s))
	var wall := PuzzleSites.at(w, s, 35, 20, 11)
	var margin := PuzzleSites.at(w, s, 2, 20, 5)
	_ok("walls 4 bricks tall, a stud of wall inside round the board, sealed", _solid(wall.x, wall.y, wall.z) == mat
			and _solid(wall.x, wall.y + 1, wall.z) == 0 and _solid(margin.x, margin.y, margin.z) == mat and PuzzleSites.cell_sealed(margin))
	var gin := PuzzleSites.at(w, s, en.x + 2, 1, 5)
	var gin2 := PuzzleSites.at(w, s, en.x + 2, 2, 0)
	var gout := PuzzleSites.at(w, s, ex.x + 2, 34, 5)
	var gout2 := PuzzleSites.at(w, s, ex.x + 2, 33, 0)
	var ostep := PuzzleSites.at(w, s, ex.x + 2, 36, -1)
	var oair := PuzzleSites.at(w, s, ex.x + 2, 37, 6)
	_ok("the entrance and the exit open through the wall and its margin", _solid(gin.x, gin.y, gin.z) == 0
			and _solid(gin2.x, gin2.y, gin2.z) == 0 and _solid(gout.x, gout.y, gout.z) == 0 and _solid(gout2.x, gout2.y, gout2.z) == 0)
	_ok("a step outside the exit at the floor's height, clear over it", _solid(ostep.x, ostep.y, ostep.z) == mat
			and _solid(oair.x, oair.y, oair.z) == 0)
	var ein := PuzzleSites.at(w, s, en.x + 2, PuzzleCrateJam.OFF + 2, -1)
	var xin := PuzzleSites.at(w, s, ex.x + 2, PuzzleCrateJam.OFF + 5 * PuzzleCrateJam.SQ + 2, -1)
	_ok("the entrance square inlaid dark, the exit's gold", _solid(ein.x, ein.y, ein.z) == PuzzleStatues._mat_named("dark stone")
			and _solid(xin.x, xin.y, xin.z) == PuzzleStatues._mat_named("gold ore"))
	var tab := _parts(w, &"clue_tile")
	_ok("the rule tablet by the entrance", tab.size() == 1 and str(w.devices[tab[0]].text).begins_with("YOU ARE THE KEY"))
	# Refusals: from the side, from on top, a pull; the exit before it is open.
	var sol: Array = PuzzleSites.solution(w, s)
	var before := str(s.data.pieces)
	var n0 := int(sol[0][0])
	var c0 := PuzzleCrateJam.device_of(w, s, n0)
	var p0: Array = s.data.pieces[n0]
	var bh := PuzzleCrateJam.behind(p0, int(sol[0][1]))
	var side := -1
	for q in PuzzleSlide.squares(p0):
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var r: Vector2i = q + d
			if r.x >= 0 and r.y >= 0 and r.x < 6 and r.y < 6 and (PuzzleCrateJam.region(s.data.pieces, int(s.data.entrance)) >> (r.y * 6 + r.x)) & 1 \
					and PuzzleCrateJam.cell(r.x, r.y) != PuzzleCrateJam.behind(p0, 1) and PuzzleCrateJam.cell(r.x, r.y) != PuzzleCrateJam.behind(p0, -1):
				side = PuzzleCrateJam.cell(r.x, r.y)
	if side >= 0:
		_bodies = [_cj_feet(w, s, side)]
		w.use_device(c0, "use")
		_ok("RMB from beside it, not behind an end: it stays, '[push it from its end]'",
				str(s.data.pieces) == before and PuzzleSites.last_said == "[push it from its end]", PuzzleSites.last_said)
	else:
		_ok("(no square beside the first crate in this seed)", true)
	_bodies = [_cj_feet(w, s, bh, 1.68)]
	w.use_device(c0, "use")
	_ok("RMB from over the square behind it (on a crate, in the air): it stays", str(s.data.pieces) == before)
	_bodies = [_cj_feet(w, s, bh)]
	w.use_device(c0, "use2")
	_ok("shift + RMB never pulls it", str(s.data.pieces) == before and PuzzleSites.last_said == "[it is too heavy to pull]")
	_cj_exit(w, s)
	_ok("feet on the exit square while the way is shut (climbed over): not solved, and it says why",
			not bool(s.solved) and PuzzleSites.last_said.begins_with("[nothing"), PuzzleSites.last_said)
	_ok("RMB from right behind its end pushes it a square", _cj_push(w, s, sol[0]) and _cj_ok(w, s) == ""
			and str(s.data.pieces[n0]) == str(PuzzleCrateJam.pushed(str_to_var(before), n0, int(sol[0][1]))[n0]), _cj_ok(w, s))
	# Saved part way, loaded: the crates, and the rest of the answer solves it.
	var saved: Variant = JSON.parse_string(JSON.stringify(w.to_save()))
	var wb := _wiring()
	wb.bodies_fn = func() -> Array: return _bodies
	wb.restore(saved)
	var sb: Dictionary = wb.sites.values()[0]
	_ok("saved and loaded: the board and its crates", str(sb.kind) == "crate_jam"
			and str(sb.data.pieces) == str(s.data.pieces) and _cj_ok(wb, sb) == "", _cj_ok(wb, sb))
	var went := true
	for i in range(1, sol.size()):
		went = _cj_push(wb, sb, sol[i]) and went
	_ticks(wb, 2)
	_ok("  the rest of the answer pushed: the way open, not solved till you stand there", went and _cj_ok(wb, sb) == ""
			and PuzzleCrateJam.is_open(sb.data.pieces, int(sb.data.entrance), int(sb.data.exit)) and not bool(sb.solved))
	_cj_exit(wb, sb, 1.0)
	_ok("  in the air over the exit: not yet", not bool(sb.solved))
	_cj_exit(wb, sb)
	_ok("  on the exit square: solved", bool(sb.solved))
	wb.free()
	# The reset lever: the crates back where they started.
	w.use_device(_lever_of(w, s), "use")
	_ok("the reset lever puts the crates back as they started", str(s.data.pieces) == before and _cj_ok(w, s) == ""
			and not bool(s.solved))
	w.free()
	# Over many seeds and difficulties: the answer pushed by RMB from behind,
	# the exit stood on after the last push solves it, and not before.
	var all_ok := true
	detail = ""
	for sd in 12:
		ws = _plate_site("crate_jam", 200 + sd, sd % 3)
		w = ws[0]
		s = ws[1]
		var sl: Array = PuzzleSites.solution(w, s)
		var g: Array = PuzzleCrateJam.GRADES[sd % 3]
		var good: bool = sl.size() >= int(g[0]) and sl.size() <= int(g[1]) and _cj_ok(w, s) == ""
		for i in sl.size():
			if i == sl.size() - 1:
				_cj_exit(w, s)
				good = good and not bool(s.solved)
			good = _cj_push(w, s, sl[i]) and good
		good = good and _cj_ok(w, s) == ""
		_cj_exit(w, s)
		if not (good and bool(s.solved)):
			all_ok = false
			detail = "seed %d: %s" % [200 + sd, _cj_ok(w, s)]
		w.free()
	_ok("12 seeds, 3 difficulties: pushed by RMB along the answer, the exit solves it, not a push sooner", all_ok, detail)
	# A push that would shut you away from the entrance: refused in the world
	# (legal pushes made at random by RMB until one would shut).
	var found := false
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for sd in 30:
		ws = _plate_site("crate_jam", 300 + sd, sd % 3)
		w = ws[0]
		s = ws[1]
		for step in 30:
			var ps: Array = s.data.pieces
			var legal := []
			for n in ps.size():
				for sg in [1, -1]:
					var why := PuzzleCrateJam.why_not(ps, int(s.data.entrance), n, sg)
					if why == "shut" and not found:
						found = true
						var was := str(ps)
						_cj_push(w, s, [n, sg])
						_ok("a push that would shut you away from the entrance: refused, it says so (seed %d, %d pushes in)" % [300 + sd, step],
								str(s.data.pieces) == was and _cj_ok(w, s) == ""
								and PuzzleSites.last_said == "[it would shut you away from the entrance]", PuzzleSites.last_said)
					elif why == "":
						legal.append([n, sg])
			if found or legal.is_empty():
				break
			_cj_push(w, s, legal[rng.randi_range(0, legal.size() - 1)])
		w.free()
		if found:
			break
	_ok("a shutting push was found to try", found)
	# A crate alone: from behind its end it slides along, not from its side.
	var w2 := _wiring()
	_cells.clear()
	w2.bodies_fn = func() -> Array: return _bodies
	_ok("a jam crate placed alone on the ground", w2.place_device(Vector3i(0, 0, 0), &"jam_crate", false, false, 0))
	var box := w2.device_box(Vector3i(0, 0, 0))
	_bodies = [Vector3(box.get_center().x, 0.0, box.get_center().z + box.size.z * 0.5 + 0.5)]
	w2.use_device(Vector3i(0, 0, 0), "use")
	_ok("alone, RMB from its side: it stays", w2.devices.has(Vector3i(0, 0, 0)))
	_bodies = [Vector3(box.position.x - 0.5, 0.0, box.get_center().z)]
	w2.use_device(Vector3i(0, 0, 0), "use")
	var moved := not w2.devices.has(Vector3i(0, 0, 0)) and w2.devices.size() == 1 \
			and w2.device_box(w2.devices.keys()[0]).position.x > box.position.x
	_ok("alone, RMB from behind its end: it slides away along its length", moved)
	_bodies = []
	w2.free()
	PuzzleSites.reseal(_w)


# --- water levels (MinePuzzles.md 21.6) -----------------------------------------

## The stand-in fluid: tiles per water cell (x, course, z).
var _water := {}


func _wl_fluid(op: String, cell: Vector3i, tiles: int) -> void:
	var have := int(_water.get(cell, 0))
	if op == "place":
		_water[cell] = have + tiles
	elif tiles < 0 or have - tiles <= 0:
		_water.erase(cell)
	else:
		_water[cell] = have - tiles


## Each vessel's water as laid, in courses (-1: not a whole, flat course
## count: a cell off its neighbours, or more than a cell holds).
func _wl_laid(w: MineWiring, s: Dictionary) -> Array:
	var out := []
	var b := PuzzleWaterLevels.base(s)
	for v in 4:
		var per := -2
		for x0 in PuzzleWaterLevels.INNER:
			for z0 in PuzzleWaterLevels.INNER:
				var c := PuzzleSites.at(w, s, int(PuzzleWaterLevels.U0[v]) + x0, PuzzleWaterLevels.V0 + z0)
				var t := 0
				for k in int(PuzzleWaterLevels.CAP[v]) + 1:
					var n := int(_water.get(Vector3i(c.x, b + int(PuzzleWaterLevels.FLOOR[v]) + k, c.z), 0))
					if n > 3:
						t = -1000
					t += n
				if per == -2:
					per = t
				elif per != t:
					per = -1
		out.append(per / 3 if per >= 0 and per % 3 == 0 else -1)
	return out


func _wl_total() -> int:
	var t := 0
	for c in _water:
		t += int(_water[c])
	return t


func _wl_wheel(w: MineWiring, s: Dictionary, k: int) -> Vector3i:
	for c in s.devs:
		if w.devices.has(c) and w.devices[c].item == &"sluice_wheel" and int(w.devices[c].n) == k:
			return c
	return Vector3i(1 << 30, 0, 0)


## Turn wheel k by RMB and tick till its run ends. True if it ran.
func _wl_turn(w: MineWiring, s: Dictionary, k: int) -> bool:
	var ok := w.use_device(_wl_wheel(w, s, k), "use")
	for i in 200:
		if (s.data.run as Dictionary).is_empty():
			break
		_ticks(w, 1)
	_ticks(w, 2)
	return ok


func _water_levels() -> void:
	print("water levels")
	var WL := PuzzleWaterLevels
	# The rules.
	var sl := [WL.HIGH, WL.MID, 4]
	_ok("levelling: high 3 over middle 0 -> a course of difference stays", WL.run([3, 0, 0, 0], sl) == [1, 2, 0, 0])
	_ok("the sill: the higher one stops at it", WL.run([3, 0, 0, 0], [WL.HIGH, WL.MID, 6]) == [2, 1, 0, 0])
	_ok("full: the lower one stops it", WL.run([3, 3, 0, 0], [WL.HIGH, WL.LOW, 4]) == [0, 3, 3, 0]
			and WL.run([3, 0, 4, 0], [WL.HIGH, WL.LOW, 4]) == [])
	_ok("below the sill the water falls in: the low tank drains whole to the cistern",
			WL.run([0, 0, 3, 0], [WL.LOW, WL.CIST, 0]) == [0, 0, 0, 3])
	_ok("level already, or a course apart over the sill: nothing moves", WL.run([0, 2, 0, 0], sl) == []
			and WL.run([1, 2, 0, 0], sl) == [])
	_ok("the pump: a course from the cistern to the high tank, not into a full one",
			WL.pump([0, 0, 0, 2]) == [1, 0, 0, 1] and WL.pump([3, 0, 0, 2]) == [] and WL.pump([0, 0, 0, 0]) == [])
	# Generated rooms: every answer the fewest, in its grade, conserving.
	var g_ok := true
	var detail := ""
	var sizes := [{}, {}, {}]
	for sd in 36:
		var rng := RandomNumberGenerator.new()
		rng.seed = 7000 + sd
		var dif := sd % 3
		var p := WL.generate(rng, dif)
		if p.is_empty():
			g_ok = false
			detail = "seed %d: none" % sd
			continue
		var d: Array = p.start
		var total := 0
		for x in d:
			total += int(x)
		var good: bool = not WL.at_goal(d, p.goal) and (p.goal as Dictionary).size() == (2 if dif == 2 else 1)
		for k in p.solution:
			d = WL.move(d, p.sluices, int(k))
			var t := 0
			for x in d:
				t += int(x)
			good = good and not d.is_empty() and t == total
			if d.is_empty():
				break
		var g: Array = WL.GRADES[dif]
		good = good and WL.at_goal(d, p.goal) and (p.solution as Array).size() >= int(g[0]) and (p.solution as Array).size() <= int(g[1]) \
				and WL.solve(p.start, p.sluices, p.goal).size() == (p.solution as Array).size()
		sizes[dif][(p.solution as Array).size()] = true
		if not good:
			g_ok = false
			detail = "seed %d, difficulty %d" % [sd, dif]
	_ok("36 rooms over 3 difficulties: each answer reaches the gold, the fewest, in its grade, the water conserved %s"
			% str(sizes.map(func(m): return m.keys())), g_ok, detail)
	# Laid in the world, with a fluid of the probe's own.
	_water.clear()
	WL.fluid_fn = _wl_fluid
	var ws := _plate_site("water_levels", 31, 1)
	var w: MineWiring = ws[0]
	var s: Dictionary = ws[1]
	var mat := PuzzleSites.temple_material()
	_ok("a room site: 36 studs, 5 wheels, 4 gauges, the tablet", Vector3i(s.hi).x - Vector3i(s.lo).x == 35
			and _parts(w, &"sluice_wheel").size() == 5 and _parts(w, &"water_gauge").size() == 4
			and _parts(w, &"clue_tile").size() == 1 and str(w.devices[_parts(w, &"clue_tile")[0]].text).begins_with("WATER LEVELS"))
	_ok("the water laid as the model says, flat (%s)" % str(_wl_laid(w, s)), _wl_laid(w, s) == s.data.depth, str(s.data.depth))
	var b := WL.base(s)
	var hi := PuzzleSites.at(w, s, 8, 26, 3 * (b + 4) + 1)
	var under := PuzzleSites.at(w, s, 8, 26, 3 * (b + 4) - 1)
	var glass := PuzzleSites.at(w, s, 8, 22, 3 * (b + 4) + 1)
	var cis := PuzzleSites.at(w, s, 26, 26, 3 * (b - 4))
	_ok("the high tank: open inside 4 courses up, a stone plinth under it, a glass front", _solid(hi.x, hi.y, hi.z) == 0
			and _solid(under.x, under.y, under.z) == mat and _solid(glass.x, glass.y, glass.z) == PuzzleStatues._mat_named("glass"))
	_ok("the cistern dug under the low tank, its walls sealed", _solid(cis.x, cis.y, cis.z) == 0
			and PuzzleSites.cell_sealed(PuzzleSites.at(w, s, 22, 26, 3 * (b - 4))))
	var goal := WL.goal_of(s)
	var gm := PuzzleSites.at(w, s, WL.U0[WL.LOW], 22, 3 * (b + int(goal[WL.LOW])) - 1)
	_ok("the gold mark in the low tank's glass at the goal's top", _solid(gm.x, gm.y, gm.z) == PuzzleStatues._mat_named("gold ore"))
	var inside := PuzzleSites.at(w, s, 26, 26, 3 * b + 1)
	_ok("the tanks are closed to a block and a bucket while unsolved", PuzzleSites.water_sealed(inside, inside)
			and not PuzzleSites.water_sealed(PuzzleSites.at(w, s, 10, 10, 1), PuzzleSites.at(w, s, 10, 10, 1)))
	# The answer by RMB, run by run.
	var sol: Array = PuzzleSites.solution(w, s)
	var total := _wl_total()
	var start := (s.data.depth as Array).duplicate()
	var runs_ok := true
	detail = ""
	for i in sol.size():
		if i == 1:
			# A wheel while the water runs: refused.
			w.use_device(_wl_wheel(w, s, int(sol[i])), "use")
			_ticks(w, 1)
			var other := (int(sol[i]) + 1) % 5
			var said_before := PuzzleSites.last_said
			w.use_device(_wl_wheel(w, s, other), "use")
			_ok("a wheel turned while the water runs: '[the water is still running]'",
					PuzzleSites.last_said == "[the water is still running]", PuzzleSites.last_said + " / " + said_before)
			for t in 200:
				if (s.data.run as Dictionary).is_empty():
					break
				_ticks(w, 1)
			_ticks(w, 2)
		elif not _wl_turn(w, s, int(sol[i])):
			runs_ok = false
			detail = "move %d (wheel %d) did not run: %s" % [i, int(sol[i]), PuzzleSites.last_said]
		if _wl_laid(w, s) != s.data.depth or _wl_total() != total:
			runs_ok = false
			detail = "move %d: laid %s, model %s, tiles %d of %d" % [i, _wl_laid(w, s), s.data.depth, _wl_total(), total]
		if i < sol.size() - 1 and bool(s.solved):
			runs_ok = false
			detail = "solved after move %d of %d" % [i + 1, sol.size()]
		if i == 1:
			# Saved part way, loaded: the depths, and the rest solves it.
			var saved: Variant = JSON.parse_string(JSON.stringify(w.to_save()))
			var wb := _wiring()
			wb.restore(saved)
			var sb: Dictionary = wb.sites.values()[0]
			_ok("saved and loaded part way: the depths and the marks", sb.data.depth == s.data.depth
					and WL.goal_of(sb) == WL.goal_of(s) and _parts(wb, &"sluice_wheel").size() == 5)
			wb.free()
			PuzzleSites.reseal(w)
	_ok("the answer (%d moves) by RMB on the wheels: each run moves the water the model says, none lost, solved only by the last"
			% sol.size(), runs_ok and bool(s.solved), detail)
	_ok("solved: the tanks open to blocks and buckets again", not PuzzleSites.water_sealed(inside, inside))
	w.free()
	# A wheel that moves nothing; the reset lever.
	_water.clear()
	ws = _plate_site("water_levels", 32, 0)
	w = ws[0]
	s = ws[1]
	var start2 := (s.data.depth as Array).duplicate()
	var still := -1
	for k in 5:
		if WL.move(start2, s.data.sluices, k).is_empty():
			still = k
	if still >= 0:
		w.use_device(_wl_wheel(w, s, still), "use")
		_ok("a wheel that would move nothing: nothing runs, it says so", (s.data.run as Dictionary).is_empty()
				and PuzzleSites.last_said.contains("nothing"), PuzzleSites.last_said)
	else:
		_ok("(every wheel moves water at the start of this room)", true)
	var first := int(PuzzleSites.solution(w, s)[0])
	_wl_turn(w, s, first)
	_ok("a run played", s.data.depth != start2)
	w.use_device(_lever_of(w, s), "use")
	_ticks(w, 2)
	_ok("the reset lever: the water as it started, laid again", s.data.depth == start2 and _wl_laid(w, s) == start2
			and (s.data.run as Dictionary).is_empty(), "%s %s" % [s.data.depth, _wl_laid(w, s)])
	PuzzleSites.remove_site(w, int(s.id))
	_ok("the site taken away: its water gone", _water.is_empty(), str(_water.size()))
	w.free()
	WL.fluid_fn = Callable()
	_water.clear()
	PuzzleSites.reseal(_w)


# --- 21.18-21.20 (2026-12-22): stacking stones, the rolling ball, hints, temple loot

class FakeHost extends Node:
	var chests: MineChests = null


func _stones() -> void:
	print("stones")
	var same := true
	var band_ok := true
	var played_ok := true
	var bad := ""
	for diff in 3:
		for sd in 6:
			var ws := _plate_site("stones", sd * 7 + diff, diff)
			var w: MineWiring = ws[0]
			var s: Dictionary = ws[1]
			var sol: Array = PuzzleSites.solution(w, s)
			var band: Vector2i = PuzzleStones.BAND[diff]
			if (s.data.spread as Array).size() != 3 + diff or sol.size() < band.x or sol.size() > band.y \
					or sol.size() != int(s.data.best):
				band_ok = false
				bad = "diff %d seed %d: %d stones, %d moves" % [diff, sd, (s.data.spread as Array).size(), sol.size()]
			var ws2 := _plate_site("stones", sd * 7 + diff, diff)
			if str(ws2[1].data) != str(s.data):
				same = false
			(ws2[0] as MineWiring).free()
			for m in sol:
				w.use_device(PuzzleStones.plinth_of(w, s, int(m[0])), "use")
				w.use_device(PuzzleStones.plinth_of(w, s, int(m[1])), "use")
			_ticks(w, 2)
			if not bool(s.solved):
				played_ok = false
				bad = "diff %d seed %d: not solved after its answer" % [diff, sd]
			w.free()
	_ok("stacking stones (18): 3/4/5 stones, a start BAND moves from the goal", band_ok, bad)
	_ok("  the same seed the same stones", same)
	_ok("  its answer, played by RMB on the plinths, solves it", played_ok, bad)
	var ws3 := _plate_site("stones", 5, 1)
	var w3: MineWiring = ws3[0]
	var s3: Dictionary = ws3[1]
	_ok("three plinths, one gold", _parts(w3, &"stone_plinth").size() == 3
			and _parts(w3, &"stone_plinth").filter(func(c): return bool(w3.devices[c].get("goal", false))).size() == 1)
	var ps := PuzzleStones.piles(s3.data.spread)
	var stacks_ok := true
	for k in 3:
		var c := PuzzleStones.plinth_of(w3, s3, k)
		stacks_ok = stacks_ok and str(w3.devices[c].get("stack", [])) == str(ps[k])
	_ok("each plinth's record shows its pile", stacks_ok)
	# A wrong move: the smallest down, a bigger on top of it.
	var small := PuzzleStones.top(s3.data.spread, 0)
	var a := -1
	var b := -1
	for x in 3:
		for y in 3:
			var tx := PuzzleStones.top(s3.data.spread, x)
			var ty := PuzzleStones.top(s3.data.spread, y)
			if x != y and tx >= 0 and ty >= 0 and tx > ty:
				a = x
				b = y
	if a >= 0:
		var before := str(s3.data.spread)
		var wr := int(s3.get("wrongs", 0))
		w3.use_device(PuzzleStones.plinth_of(w3, s3, a), "use")
		_ok("RMB a plinth lifts its top stone", int(s3.data.hand) == a
				and bool(w3.devices[PuzzleStones.plinth_of(w3, s3, a)].get("lifted", false)))
		w3.use_device(PuzzleStones.plinth_of(w3, s3, b), "use")
		_ok("a bigger stone on a smaller: refused, a wrong move", str(s3.data.spread) == before
				and int(s3.get("wrongs", 0)) == wr + 1, "%s %d" % [s3.data.spread, int(s3.get("wrongs", 0))])
		w3.use_device(PuzzleStones.plinth_of(w3, s3, b), "use2")
		_ok("shift+RMB puts it back", int(s3.data.hand) == -1)
	else:
		_ok("a spread with two piles to try a wrong move on", false, str(s3.data.spread) + str(small))
	var e := {}
	PuzzleSites.save_extra(w3.devices[PuzzleStones.plinth_of(w3, s3, 0)], e)
	var c0 := PuzzleStones.plinth_of(w3, s3, 0)
	var d2: Dictionary = w3.devices[c0]
	d2.erase("stack")
	d2.erase("goal")
	PuzzleSites.restore_extra(w3, c0, d2, JSON.parse_string(JSON.stringify(e)))
	_ok("a plinth's pile and gold are saved", str(d2.get("stack", [])) == str(ps[0]) and d2.has("goal"))
	w3.free()
	PuzzleSites.reseal(_w)


func _roll() -> void:
	print("rolling ball")
	var band_ok := true
	var played_ok := true
	var same := true
	var bad := ""
	for diff in 3:
		for sd in 6:
			var ws := _plate_site("rolling_ball", sd * 13 + diff, diff)
			var w: MineWiring = ws[0]
			var s: Dictionary = ws[1]
			var sol: Array = PuzzleSites.solution(w, s)
			var band: Vector2i = PuzzleRoll.BAND[diff]
			if not s.data.has("ball") or sol.size() < band.x or sol.size() > band.y:
				band_ok = false
				bad = "diff %d seed %d: %d rolls" % [diff, sd, sol.size()]
			var ws2 := _plate_site("rolling_ball", sd * 13 + diff, diff)
			if str(ws2[1].data) != str(s.data):
				same = false
			(ws2[0] as MineWiring).free()
			var n := int(s.data.n)
			var cells_ok := true
			for d in sol:
				PuzzleRoll.push(w, s, int(d))
				var bb := PuzzleRoll.square_box(w, s, n, PuzzleRoll._q(s.data.ball), 0, 0)
				var want := PuzzleSlide.anchor(w, bb[0], bb[1], 0)
				cells_ok = cells_ok and w.devices.has(want) and w.devices[want].item == &"roll_ball"
			_ticks(w, 2)
			if not bool(s.solved) or not cells_ok:
				played_ok = false
				bad = "diff %d seed %d: solved %s, ball where the model says %s" % [diff, sd, s.solved, cells_ok]
			w.free()
	_ok("rolling ball (18): a hole BAND rolls from the ball", band_ok, bad)
	_ok("  the same seed the same board", same)
	_ok("  its answer rolled solves it, the ball's device where the model says", played_ok, bad)
	# RMB from a side: it rolls away from the player.
	var ws3 := _plate_site("rolling_ball", 21, 1)
	var w3: MineWiring = ws3[0]
	var s3: Dictionary = ws3[1]
	var n3 := int(s3.data.n)
	var walls := PuzzleRoll._walls(s3)
	var at := PuzzleRoll._q(s3.data.ball)
	var tried := false
	for d in 4:
		var to := PuzzleRoll.roll(n3, walls, PuzzleRoll._q(s3.data.hole), at, d)
		if to == at:
			continue
		var c := PuzzleRoll.ball_of(w3, s3)
		var stand := PuzzleRoll.square_box(w3, s3, n3, at - PuzzleRoll.DIRS[d] * 2, 0, 0)
		var lo: Vector3i = stand[0]
		_bodies = [Vector3((lo.x + 1.0) * w3._stud, lo.y * w3._plate, (lo.z + 1.0) * w3._stud)]
		w3.use_device(c, "use")
		_bodies = []
		_ok("RMB from behind (way %d): it rolls away to where the model says" % d, PuzzleRoll._q(s3.data.ball) == to,
				"%s vs %s" % [s3.data.ball, to])
		tried = true
		break
	_ok("a way the ball can roll from its start", tried)
	w3.free()
	# A roll that leaves the hole out of reach: a wrong move.
	var found := false
	for sd in 60:
		var ws4 := _plate_site("rolling_ball", 300 + sd, 2)
		var w4: MineWiring = ws4[0]
		var s4: Dictionary = ws4[1]
		var n4 := int(s4.data.n)
		var wl := PuzzleRoll._walls(s4)
		var hole := PuzzleRoll._q(s4.data.hole)
		var b := PuzzleRoll._q(s4.data.ball)
		for d in 4:
			var to := PuzzleRoll.roll(n4, wl, hole, b, d)
			if to != b and to != hole and PuzzleRoll.solve(n4, wl, hole, to).is_empty():
				var wr := int(s4.get("wrongs", 0))
				PuzzleRoll.push(w4, s4, d)
				_ok("a roll that strands the ball: a wrong move, said", int(s4.get("wrongs", 0)) == wr + 1
						and PuzzleSites.last_said.contains("reset"), PuzzleSites.last_said)
				found = true
				break
		w4.free()
		if found:
			break
	if not found:
		print("  (no stranding roll in 60 boards: not checked)")
	PuzzleSites.reseal(_w)


func _hints() -> void:
	print("hints")
	var placed_ok := true
	var words_ok := true
	var steps_ok := true
	var bad := ""
	var no_marks := ["simon", "knight_room"]
	for kind in PuzzleSites.KINDS:
		var ws := _plate_site(str(kind), 11, 1)
		var w: MineWiring = ws[0]
		var s: Dictionary = ws[1]
		var c := PuzzleHints.stone_of(w, s)
		if not w.devices.has(c) or (c - Vector3i(s.solve)).length() > 6:
			placed_ok = false
			bad = "%s: no hint stone beside its solve brick" % kind
			w.free()
			continue
		w.use_device(c, "use")
		var t1 := PuzzleSites.last_said
		w.use_device(c, "use")
		var t1b := PuzzleSites.last_said
		s.hint.t = PuzzleHints.WAIT
		w.use_device(c, "use")
		var t2 := PuzzleSites.last_said
		s.hint.t = PuzzleHints.WAIT_MORE
		w.use_device(c, "use")
		var t3 := PuzzleSites.last_said
		if not t1.contains("HOW IT WORKS") or t1.contains("Solve the puzzle to open") or not t1b.contains("dim") \
				or not t2.contains("A TIP") or t2.contains("Look at the tablet again"):
			words_ok = false
			bad = "%s: %s | %s | %s" % [kind, t1, t1b, t2]
		if not t3.contains("THE NEXT STEP") or t3.contains("Use the reset lever and try again") \
				or (not no_marks.has(str(kind)) and PuzzleHints.last_marks.is_empty()):
			steps_ok = false
			bad = "%s: %s (%d marks)" % [kind, t3, PuzzleHints.last_marks.size()]
		PuzzleHints.clear_marks()
		w.free()
	_ok("every kind (%d): a hint stone beside its solve brick" % PuzzleSites.KINDS.size(), placed_ok, bad)
	_ok("  hint 1 its rule, then dim, then (waited) hint 2 its tip", words_ok, bad)
	_ok("  hint 3: the next step, marked on the puzzle", steps_ok, bad)
	# Wrong moves bring the next hint sooner; the count outlives a reset.
	var ws2 := _plate_site("combination", 4, 1)
	var w2: MineWiring = ws2[0]
	var s2: Dictionary = ws2[1]
	var c2 := PuzzleHints.stone_of(w2, s2)
	w2.use_device(c2, "use")
	_ok("hint 2 not ready at once", not PuzzleHints.ready(s2))
	for i in PuzzleHints.WRONGS:
		PuzzleSites.wrong(w2, s2)
	_ok("  ready after %d wrong moves" % PuzzleHints.WRONGS, PuzzleHints.ready(s2))
	PuzzleSites.reset(w2, int(s2.id))
	_ok("  a reset keeps the count (hint 2 next)", int(PuzzleHints.state(s2).n) == 1
			and w2.devices.has(PuzzleHints.stone_of(w2, s2)))
	# The near clock: the player near the site, ticks count.
	s2.wrongs = int(s2.hint.w)
	var mid := PuzzleSites.at(w2, s2, 10, 10)
	_bodies = [Vector3((mid.x + 0.5) * w2._stud, mid.y * w2._plate, (mid.z + 0.5) * w2._stud)]
	w2.bodies_fn = func() -> Array: return _bodies
	var t0 := int(s2.hint.t)
	_ticks(w2, 20)
	_ok("  time near the puzzle counts", int(s2.hint.t) >= t0 + 8, "%d -> %d" % [t0, int(s2.hint.t)])
	_bodies = [Vector3(1000, 0, 1000)]
	t0 = int(s2.hint.t)
	_ticks(w2, 20)
	_ok("  away from it, it does not", int(s2.hint.t) == t0)
	_bodies = []
	# The step for a combination names a dial's digit, and is right.
	s2.hint.t = PuzzleHints.WAIT
	w2.use_device(c2, "use")
	s2.hint.t = PuzzleHints.WAIT_MORE
	w2.use_device(c2, "use")
	var code: Array = s2.data.code
	var said := PuzzleSites.last_said
	var right := false
	for i in code.size():
		if said.contains("%s dial is %d" % [PuzzleSites.symbol_name(int(s2.data.syms[i])), int(code[i])]):
			right = true
	_ok("  the combination's step names a dial and its digit, rightly", right, said)
	_ok("  the stone's readout says what comes", " ".join(PuzzleSites.readout(w2, c2, w2.devices[c2])).contains("hint"))
	var saved := PuzzleSites.to_save(w2)
	PuzzleSites.restore(w2, JSON.parse_string(JSON.stringify(saved)))
	_ok("  the count is saved", int(PuzzleHints.state(w2.sites[int(s2.id)]).n) == 3)
	w2.free()
	# Following the steps solves a stacking stones and a sokoban.
	for kind2 in ["stones", "sokoban", "rolling_ball", "mirrors"]:
		var ws3 := _plate_site(kind2, 9, 1)
		var w3: MineWiring = ws3[0]
		var s3: Dictionary = ws3[1]
		var steps := 0
		while not bool(s3.solved) and steps < 60:
			steps += 1
			var st := PuzzleHints.step(w3, s3)
			match kind2:
				"stones":
					var m: Array = PuzzleStones.solution(s3)[0]
					w3.use_device(PuzzleStones.plinth_of(w3, s3, int(m[0])), "use")
					w3.use_device(PuzzleStones.plinth_of(w3, s3, int(m[1])), "use")
				"sokoban":
					var sol := PuzzleSokoban.solve(int(s3.data.walls), s3.data.crates, s3.data.targets, int(s3.data.entrance))
					_sk_push(w3, s3, sol[0])
				"rolling_ball":
					PuzzleRoll.push(w3, s3, int(PuzzleRoll.solution(s3)[0]))
				"mirrors":
					var want: Array = s3.data.want
					for k in want.size():
						var mc := PuzzleMirrors.mirror_of(w3, s3, k)
						if int(w3.devices[mc].setting) != int(want[k]):
							w3.use_device(mc, "use")
							break
			if (st.marks as Array).is_empty():
				break
			_ticks(w3, 2)
		_ok("  %s: the steps, followed, solve it (%d steps)" % [kind2, steps], bool(s3.solved))
		w3.free()
	PuzzleSites.reseal(_w)


func _temple_loot() -> void:
	print("temple loot")
	var more := true
	var deep_ok := true
	var same := true
	var bad := ""
	for sd in 20:
		var a := PuzzleTemple.roll_loot(sd, 2)
		var b := PuzzleTemple.roll_loot(sd, 4)
		var na := a.filter(func(x): return x != null).size()
		var nb := b.filter(func(x): return x != null).size()
		if nb <= na:
			more = false
			bad = "seed %d: %d vs %d" % [sd, na, nb]
		for st in a:
			if st != null and (st.id == &"mega_pickaxe" or st.id == &"portal"):
				deep_ok = false
		var flat := func(a3: Array) -> String: return str(a3.map(func(x): return [] if x == null else [x.id, x.count]))
		if flat.call(PuzzleTemple.roll_loot(sd, 3)) != flat.call(PuzzleTemple.roll_loot(sd, 3)):
			same = false
	_ok("temple loot (20 seeds): more for more halls", more, bad)
	_ok("  the deepest finds only in deep temples", deep_ok)
	_ok("  the same temple the same loot", same)
	var a2 := PuzzleTemple.roll_loot(7, 3)
	var has_gold := a2.any(func(x): return x != null and x.id == &"gold_ingot")
	_ok("  gold always", has_gold)
	# A hint step in a temple's hall takes its chest's last stack.
	var ws := _plate_site("mirrors", 3, 1)
	var w: MineWiring = ws[0]
	var s: Dictionary = ws[1]
	var host := FakeHost.new()
	root.add_child(host)
	host.chests = MineChests.new()
	host.add_child(host.chests)
	w.host = host
	host.chests.place(Vector3i(50, 0, 50), PuzzleTemple.roll_loot(7, 3), true, &"locked_chest")
	var key := MineChests.key_of(Vector3i(50, 0, 50))
	s["temple"] = 7777
	PuzzleTemple.records[7777] = {"chest": key, "halls": 3}
	var before: int = host.chests.slots_of(key).filter(func(x): return x != null).size()
	var c := PuzzleHints.stone_of(w, s)
	w.use_device(c, "use")
	s.hint.t = PuzzleHints.WAIT
	w.use_device(c, "use")
	var after1: int = host.chests.slots_of(key).filter(func(x): return x != null).size()
	s.hint.t = PuzzleHints.WAIT_MORE
	w.use_device(c, "use")
	var after2: int = host.chests.slots_of(key).filter(func(x): return x != null).size()
	_ok("  the free hints take nothing", after1 == before, "%d -> %d" % [before, after1])
	_ok("  a step takes a stack, and says so", after2 == before - 1 and PuzzleSites.last_said.contains("lighter"),
			"%d -> %d: %s" % [before, after2, PuzzleSites.last_said])
	_ok("  the temple's status counts its solved halls", PuzzleTemple.status(w, 7777) == Vector2i(0, 3))
	s.solved = true
	_ok("  (one solved: 1 of 3)", PuzzleTemple.status(w, 7777) == Vector2i(1, 3))
	var sv := PuzzleTemple.to_save()
	PuzzleTemple.from_save(JSON.parse_string(JSON.stringify(sv)))
	_ok("  the records are saved", str(PuzzleTemple.records.get(7777, {}).get("chest", "")) == key)
	PuzzleTemple.records.erase(7777)
	w.host = null
	host.queue_free()
	w.free()
	PuzzleSites.reseal(_w)
