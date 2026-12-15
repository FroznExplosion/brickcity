extends SceneTree

## Writes content/base/puzzles/sokoban_levels.json: graded levels for the
## crate puzzle (Docs/MinePuzzles.md 4.9, 21), so the game never runs a solver
## while it is played.
##
##     godot --headless --path . --script res://tools/make/make_sokoban.gd [-- --seconds=300]
##
## The game's rules are PuzzleSokoban's: a crate is pushed a cell from the cell
## behind it (the player walks anywhere in the entrance's region), never pulled,
## and never so that the player is cut off from the entrance. Per try:
##   1. a random 6 x 6 board: the entrance on row 0 (column 0 or 1; the game
##      mirrors it), 3-10 inner walls with every free cell joined, 2 or 3
##      targets;
##   2. from the solved board (a crate on every target), every board reachable
##      by PULLS -- each the exact undoing of a legal push -- with its fewest
##      pushes back (a breadth-first search over the crates; the player's
##      place is the entrance's region, so it is no part of the state);
##   3. kept: the farthest board (at most one crate starting on a target), with
##      its answer: each push to a board one push nearer. Solvable by
##      construction (2.4).
## Kept per grade (PuzzleSokoban.GRADES) until PER_GRADE each, or the time is up.

const PER_GRADE := 40
const OUT := "res://content/base/puzzles/sokoban_levels.json"
const N := PuzzleSokoban.N

var _rng := RandomNumberGenerator.new()


func _init() -> void:
	var seconds := 300.0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seconds="):
			seconds = float(a.get_slice("=", 1))
	_rng.seed = 90127
	var grades: Array = []
	for g in PuzzleSokoban.GRADES:
		grades.append([])
	var seen := {}
	var t0 := Time.get_ticks_msec()
	var tries := 0
	while (Time.get_ticks_msec() - t0) < seconds * 1000.0:
		if grades.all(func(g): return g.size() >= PER_GRADE):
			break
		tries += 1
		# Two crates fill the easy grade; three the others.
		var want := 0
		for gi in grades.size():
			if (grades[gi] as Array).size() < PER_GRADE:
				want = gi
				break
		var crates := 2 if want == 0 or _rng.randf() < 0.2 else 3
		var lv := _farthest(_random_board(crates))
		if lv.is_empty():
			continue
		var key := JSON.stringify([lv.walls, lv.crates, lv.targets, lv.entrance])
		if seen.has(key):
			continue
		seen[key] = true
		var pushes := int(lv.pushes)
		for gi in PuzzleSokoban.GRADES.size():
			var g: Array = PuzzleSokoban.GRADES[gi]
			if pushes >= int(g[0]) and pushes <= int(g[1]) and (grades[gi] as Array).size() < PER_GRADE:
				# Checked again by playing the answer with the game's own rules.
				var u := PuzzleSokoban.unpack(lv)
				var end := PuzzleSokoban.play(u.walls, u.crates, u.entrance, u.solution)
				if not end.is_empty() and PuzzleSokoban.solved(end, u.targets) and (lv.solution as Array).size() == pushes:
					grades[gi].append(lv)
		if tries % 100 == 0:
			print("  %d tries, %.0f s: %s" % [tries, (Time.get_ticks_msec() - t0) / 1000.0,
					str(grades.map(func(g): return g.size()))])
	var lines := PackedStringArray()
	for g in grades:
		g.sort_custom(func(a, b): return int(a.pushes) < int(b.pushes))
		for b in g:
			lines.append("\t\t" + JSON.stringify({"pushes": b.pushes, "entrance": b.entrance, "walls": b.walls,
					"targets": b.targets, "crates": b.crates, "solution": b.solution}))
	var text := "{\n\t\"about\": \"Crate (Sokoban) levels (Docs/MinePuzzles.md 4.9, 21): 6 x 6 cells [i across, j forward], " \
			+ "the entrance at [entrance, 0] on the near side; solution = [crate, way 0 +i / 1 -i / 2 +j / 3 -j], " \
			+ "each a push from the cell behind. Written by tools/make/make_sokoban.gd.\",\n" \
			+ "\t\"levels\": [\n" + ",\n".join(lines) + "\n\t]\n}\n"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT.get_base_dir()))
	var f := FileAccess.open(OUT, FileAccess.WRITE)
	f.store_string(text)
	f.close()
	print("SOKOBAN-LEVELS %s: %s levels by grade, %d tries" % [OUT, str(grades.map(func(g): return g.size())), tries])
	quit(0)


## {walls (mask), targets (cells), entrance (cell)}, or {} if the walls cut
## the board in two.
func _random_board(crates: int) -> Dictionary:
	var entrance := PuzzleSokoban.cell(_rng.randi_range(0, 1), 0)
	var walls := 0
	var nwalls := _rng.randi_range(3, 10)
	for t in 60:
		if nwalls <= 0:
			break
		var c := _rng.randi_range(0, N * N - 1)
		if c == entrance or (walls >> c) & 1:
			continue
		walls |= 1 << c
		nwalls -= 1
	var free := PuzzleSokoban.free_of(walls, 0)
	if PuzzleSokoban.region(free, entrance) != free:
		return {}
	var targets: Array = []
	while targets.size() < crates:
		var c := _rng.randi_range(0, N * N - 1)
		if c == entrance or (walls >> c) & 1 or targets.has(c):
			continue
		targets.append(c)
	targets.sort()
	return {"walls": walls, "targets": targets, "entrance": entrance}


## The farthest board from the solved one, as a table level, or {}.
func _farthest(board: Dictionary) -> Dictionary:
	if board.is_empty():
		return {}
	var walls: int = board.walls
	var entrance: int = board.entrance
	var targets: Array = board.targets
	var goal := PuzzleSokoban.mask(targets)
	var dist := {goal: 0}
	var queue := PackedInt64Array([goal])
	var head := 0
	while head < queue.size():
		var cm: int = queue[head]
		head += 1
		var reach := PuzzleSokoban.region(PuzzleSokoban.free_of(walls, cm), entrance)
		for c in N * N:
			if not (cm >> c) & 1:
				continue
			for d in 4:
				# A pull: the player at p beside the crate steps back to q, the
				# crate follows to p. Its undoing is a legal push from q.
				var p := PuzzleSokoban.step(c, d)
				if p < 0 or p == entrance or not (reach >> p) & 1:
					continue
				var q := PuzzleSokoban.step(p, d)
				if q < 0 or (walls >> q) & 1 or (cm >> q) & 1:
					continue
				var nm := (cm & ~(1 << c)) | (1 << p)
				if dist.has(nm):
					continue
				if not (PuzzleSokoban.region(PuzzleSokoban.free_of(walls, nm), entrance) >> q) & 1:
					continue
				dist[nm] = int(dist[cm]) + 1
				queue.append(nm)
	# The farthest, with at most one crate starting on a target.
	var best := -1
	var best_d := 0
	for m in dist:
		var dm := int(dist[m])
		if dm > best_d and _bits(m & goal) <= 1:
			best = m
			best_d = dm
	if best < 0 or best_d < int(PuzzleSokoban.GRADES[0][0]):
		return {}
	# The answer: each push to a board one push nearer.
	var crates: Array = []
	for c in N * N:
		if (best >> c) & 1:
			crates.append(c)
	var start := crates.duplicate()
	var sol: Array = []
	while not PuzzleSokoban.solved(crates, targets):
		var went := false
		for k in crates.size():
			for d in 4:
				if went or PuzzleSokoban.why_not(walls, crates, entrance, k, d) != "":
					continue
				var nb := PuzzleSokoban.pushed(crates, k, d)
				if int(dist.get(PuzzleSokoban.mask(nb), -1)) == int(dist[PuzzleSokoban.mask(crates)]) - 1:
					sol.append([k, d])
					crates = nb
					went = true
		if not went:
			return {}   # never: every pull undoes a legal push
	var ij := func(cells: Array) -> Array: return cells.map(func(c): return [int(c) % N, int(c) / N])
	var wl: Array = []
	for c in N * N:
		if (walls >> c) & 1:
			wl.append(c)
	return {"pushes": best_d, "entrance": entrance % N, "walls": ij.call(wl), "targets": ij.call(targets),
			"crates": ij.call(start), "solution": sol}


func _bits(m: int) -> int:
	var n := 0
	while m:
		m &= m - 1
		n += 1
	return n
