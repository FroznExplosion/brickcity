extends SceneTree

## Writes content/base/puzzles/crate_jam_boards.json: graded boards for the
## crate jam room (Docs/MinePuzzles.md 4.16, 21.5), so the game never runs a
## solver while it is played.
##
##     godot --headless --path . --script res://tools/make/make_crate_jam.gd [-- --seconds=300]
##
## The game's rules are PuzzleCrateJam's: a crate is pushed from the square
## right behind one of its ends and moves a square; never so that
## the player is cut off from the entrance. The player is the key: the goal is
## the exit square in the entrance's region. Per try:
##   1. a random OPEN board: the entrance on row 0 (column 0 or 1; the game
##      mirrors it), the exit on row 5 (any column), a random walk between
##      them kept free, 9-13 crates of 2 or 3 squares round it;
##   2. every board some pushes before it, by PULLS -- each the exact undoing
##      of a legal push (a breadth-first search over the crates; the player's
##      place is the entrance's region, so it is no part of the state);
##   3. the farthest few that are not open, each solved forward for its true
##      fewest pushes (another open board may be nearer than the one it came
##      from); kept: the hardest, with that answer. Solvable by construction
##      (2.4); one that starts open is never kept;
##   4. one of CLIMB_FROM pushes or more CLIMBED: a crate added, taken away or
##      moved a square at a time, each change kept if the board is still
##      solvable and no easier (solved forward again); every new best kept.
## Kept per grade (PuzzleCrateJam.GRADES) until PER_GRADE each, or the time is up.

const PER_GRADE := 40
const OUT := "res://content/base/puzzles/crate_jam_boards.json"
const N := PuzzleCrateJam.N
## Boards seen from one open board, at most; the farthest checked forward.
const LIMIT := 40000
const CHECKED := 6
## Boards of at least this many pushes are climbed, so many changes tried.
const CLIMB_FROM := 5
const CLIMB_STEPS := 250

var _rng := RandomNumberGenerator.new()


func _init() -> void:
	var seconds := 300.0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seconds="):
			seconds = float(a.get_slice("=", 1))
	_rng.seed = 51723
	var grades: Array = []
	for g in PuzzleCrateJam.GRADES:
		grades.append([])
	var seen := {}
	var hist := {}
	var t0 := Time.get_ticks_msec()
	var tries := 0
	while (Time.get_ticks_msec() - t0) < seconds * 1000.0:
		if grades.all(func(g): return g.size() >= PER_GRADE):
			break
		tries += 1
		var b := _farthest(_random_board())
		if b.is_empty():
			continue
		var boards: Array = [b]
		# A good start is climbed: harder boards made from it.
		if int(b.moves) >= CLIMB_FROM and (grades[-1] as Array).size() < PER_GRADE:
			boards.append_array(_climb(b))
		for bb in boards:
			_keep(bb, grades, seen, hist)
		if tries % 20 == 0:
			var ks := hist.keys()
			ks.sort()
			print("  %d tries, %.0f s: %s  pushes %s" % [tries, (Time.get_ticks_msec() - t0) / 1000.0,
					str(grades.map(func(g): return g.size())), str(ks.map(func(k): return "%d:%d" % [k, hist[k]]))])
	var lines := PackedStringArray()
	for g in grades:
		g.sort_custom(func(a, b): return int(a.moves) < int(b.moves))
		for b in g:
			lines.append("\t\t" + JSON.stringify({"moves": b.moves, "entrance": b.entrance, "exit": b.exit,
					"pieces": b.pieces, "solution": b.solution}))
	var text := "{\n\t\"about\": \"Crate jam boards (Docs/MinePuzzles.md 4.16, 21.5): 6 x 6 squares [i across, j forward], " \
			+ "the entrance at [entrance, 0], the exit at [exit, 5]; pieces = [i, j, length, axis 0 across / 1 forward]; " \
			+ "solution = [crate, way +1 / -1 along its axis], each a push of a square from behind its end. " \
			+ "Written by tools/make/make_crate_jam.gd.\",\n" \
			+ "\t\"boards\": [\n" + ",\n".join(lines) + "\n\t]\n}\n"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT.get_base_dir()))
	var f := FileAccess.open(OUT, FileAccess.WRITE)
	f.store_string(text)
	f.close()
	print("CRATE-JAM-BOARDS %s: %s boards by grade, %d tries" % [OUT, str(grades.map(func(g): return g.size())), tries])
	quit(0)


func _keep(b: Dictionary, grades: Array, seen: Dictionary, hist: Dictionary) -> void:
	var key := JSON.stringify([b.entrance, b.exit, b.pieces])
	if seen.has(key):
		return
	seen[key] = true
	var moves := int(b.moves)
	hist[moves] = int(hist.get(moves, 0)) + 1
	for gi in PuzzleCrateJam.GRADES.size():
		var g: Array = PuzzleCrateJam.GRADES[gi]
		if moves >= int(g[0]) and moves <= int(g[1]) and (grades[gi] as Array).size() < PER_GRADE:
			# Checked again by playing the answer with the game's own rules.
			var end := PuzzleCrateJam.play(b.pieces, int(b.entrance), b.solution)
			if not end.is_empty() and PuzzleCrateJam.is_open(end, int(b.entrance), int(b.exit)) \
					and (b.solution as Array).size() == moves:
				grades[gi].append(b)


## A board made harder by small changes -- a crate added, taken away or moved
## a square -- each kept if the board still cannot be walked through at the
## start, is still solvable, and needs no fewer pushes (its answer solved
## forward again). Every board that set a new best, in order.
func _climb(start: Dictionary) -> Array:
	var cur := start
	var out: Array = []
	var e := int(start.entrance)
	var x := int(start.exit)
	var entrance := PuzzleCrateJam.cell(e, 0)
	for it in CLIMB_STEPS:
		var ps: Array = (cur.pieces as Array).duplicate(true)
		var r := _rng.randf()
		if r < 0.4 or ps.size() < 6:
			var length := 3 if _rng.randf() < 0.35 else 2
			var axis := _rng.randi_range(0, 1)
			ps.append([_rng.randi_range(0, N - (length if axis == 0 else 1)),
					_rng.randi_range(0, N - (length if axis == 1 else 1)), length, axis])
		elif r < 0.6:
			ps.remove_at(_rng.randi_range(0, ps.size() - 1))
		else:
			var k := _rng.randi_range(0, ps.size() - 1)
			var p: Array = ps[k]
			p[_rng.randi_range(0, 1)] += 1 if _rng.randf() < 0.5 else -1
		if not _fits(ps, entrance):
			continue
		if PuzzleCrateJam.is_open(ps, e, x):
			continue
		var sol := PuzzleCrateJam.solve(ps, e, x, LIMIT)
		if sol.is_empty() or sol.size() < int(cur.moves):
			continue
		var better := sol.size() > int(cur.moves)
		cur = {"moves": sol.size(), "entrance": e, "exit": x, "pieces": ps, "solution": sol}
		if better:
			out.append(cur)
	return out


## Every piece on the board, none overlapping, the entrance's square free.
func _fits(ps: Array, entrance: int) -> bool:
	var occ := 1 << entrance
	for p in ps:
		var last_i := int(p[0]) + (int(p[2]) - 1 if int(p[3]) == 0 else 0)
		var last_j := int(p[1]) + (int(p[2]) - 1 if int(p[3]) == 1 else 0)
		if int(p[0]) < 0 or int(p[1]) < 0 or last_i >= N or last_j >= N:
			return false
		for q in PuzzleSlide.squares(p):
			var bit: int = 1 << (q.y * N + q.x)
			if occ & bit:
				return false
			occ |= bit
	return true


## {pieces, entrance, exit}: an OPEN board -- a random walk from the entrance
## to the exit kept free, 9-13 crates of 2 or 3 squares laid round it.
func _random_board() -> Dictionary:
	var entrance := _rng.randi_range(0, 1)
	var exit := _rng.randi_range(0, N - 1)
	var at := Vector2i(entrance, 0)
	var occ := 1 << PuzzleCrateJam.cell(at.x, at.y)
	for t in 60:
		if at == Vector2i(exit, N - 1):
			break
		var step := Vector2i(0, 1)
		var r := _rng.randf()
		if r < 0.3:
			step = Vector2i(signi(exit - at.x) if exit != at.x else (1 if _rng.randf() < 0.5 else -1), 0)
		elif r < 0.45:
			step = Vector2i(1 if _rng.randf() < 0.5 else -1, 0)
		var nx := at + step
		if nx.x < 0 or nx.x >= N or nx.y >= N:
			continue
		at = nx
		occ |= 1 << PuzzleCrateJam.cell(at.x, at.y)
	if at != Vector2i(exit, N - 1):
		return {}
	var want := _rng.randi_range(9, 13)
	var pieces: Array = []
	for t in 400:
		if pieces.size() >= want:
			break
		var length := 3 if _rng.randf() < 0.35 else 2
		var axis := _rng.randi_range(0, 1)
		var i := _rng.randi_range(0, N - (length if axis == 0 else 1))
		var j := _rng.randi_range(0, N - (length if axis == 1 else 1))
		var p := [i, j, length, axis]
		var m := 0
		for q in PuzzleSlide.squares(p):
			m |= 1 << (q.y * N + q.x)
		if m & occ:
			continue
		occ |= m
		pieces.append(p)
	if not PuzzleCrateJam.is_open(pieces, entrance, exit):
		return {}
	return {"pieces": pieces, "entrance": entrance, "exit": exit}


## The boards one push BEFORE `b`: piece n a square back the way -sg, where
## from there a push the way sg brings it to where it is now: its end's
## square was the entrance's then and still is.
func _pulls(b: Array, e: int) -> Array:
	var out := []
	for n in b.size():
		for sg in [1, -1]:
			if PuzzleSlide.reach(b, n, -sg) < 1:
				continue
			var a := PuzzleSlide.moved(b, n, -sg, 1)
			var bh := PuzzleCrateJam.behind(a[n], sg)
			if bh < 0:
				continue
			if (PuzzleCrateJam.region(a, e) >> bh) & 1 and (PuzzleCrateJam.region(b, e) >> bh) & 1:
				out.append(a)
	return out


## From an open board, every board some pushes before it (pulls, backwards);
## the farthest few checked forward for their true fewest pushes (another
## open board may be nearer). The hardest as a table board, or {}.
func _farthest(board: Dictionary) -> Dictionary:
	if board.is_empty():
		return {}
	var e := int(board.entrance)
	var x := int(board.exit)
	var goal: Array = board.pieces
	var dist := {PuzzleSlide.encode(goal): 0}
	var boards: Array = [goal]
	var head := 0
	while head < boards.size() and boards.size() < LIMIT:
		var b: Array = boards[head]
		head += 1
		var d := int(dist[PuzzleSlide.encode(b)])
		for a in _pulls(b, e):
			var ac := PuzzleSlide.encode(a)
			if dist.has(ac):
				continue
			dist[ac] = d + 1
			boards.append(a)
	var far: Array = boards.filter(func(b): return not PuzzleCrateJam.is_open(b, e, x))
	far.sort_custom(func(a, b): return int(dist[PuzzleSlide.encode(a)]) > int(dist[PuzzleSlide.encode(b)]))
	var best: Array = []
	var best_sol: Array = []
	for k in mini(CHECKED, far.size()):
		if int(dist[PuzzleSlide.encode(far[k])]) <= best_sol.size():
			break
		var sol := PuzzleCrateJam.solve(far[k], e, x, LIMIT)
		if sol.size() > best_sol.size():
			best = far[k]
			best_sol = sol
	if best_sol.size() < int(PuzzleCrateJam.GRADES[0][0]):
		return {}
	return {"moves": best_sol.size(), "entrance": e, "exit": x, "pieces": best, "solution": best_sol}
