extends SceneTree

## Writes content/base/puzzles/sliding_boards.json: graded boards for the
## parking-app puzzle (Docs/MinePuzzles.md 4.14, 13), so the game never runs a
## solver while it is played.
##
##     godot --headless --path . --script res://tools/make/make_sliding_boards.gd [-- --seconds=300]
##
## The game's move is not the classic one: a piece always slides AS FAR AS IT
## GOES (either way: its arrow turns round for free). So boards are searched
## with that move (PuzzleSlide.reach / moved):
##   1. a random board: the key (piece 0, 1 x 2, across) on row KEY_ROW, 7-12
##      more pieces of 2 or 3 squares, either way round;
##   2. every board reachable from it (forward, capped);
##   3. from the boards with the key at the exit, back along the moves (moves
##      do not undo themselves, so backwards on the reversed edges): each
##      board's fewest moves to solve;
##   4. kept: the reachable board that needs the most, with its answer (each
##      step to a board one move nearer). Solvable by construction (2.4).
## Kept per grade (PuzzleSlide.GRADES) until PER_GRADE each, or the time is up.

const PER_GRADE := 40
const CAP := 40000
const OUT := "res://content/base/puzzles/sliding_boards.json"

var _rng := RandomNumberGenerator.new()


func _init() -> void:
	var seconds := 300.0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seconds="):
			seconds = float(a.get_slice("=", 1))
	_rng.seed = 41413
	var grades: Array = []
	for g in PuzzleSlide.GRADES:
		grades.append([])
	var seen := {}
	var t0 := Time.get_ticks_msec()
	var tries := 0
	while (Time.get_ticks_msec() - t0) < seconds * 1000.0:
		if grades.all(func(g): return g.size() >= PER_GRADE):
			break
		tries += 1
		var start := _random_board()
		var best := _hardest(start)
		if best.is_empty():
			continue
		var code := PuzzleSlide.encode(best.pieces)
		if seen.has(code):
			continue
		seen[code] = true
		var moves := int(best.moves)
		for gi in PuzzleSlide.GRADES.size():
			var g: Array = PuzzleSlide.GRADES[gi]
			if moves >= int(g[0]) and moves <= int(g[1]) and (grades[gi] as Array).size() < PER_GRADE:
				# Checked again by playing the answer with the game's own move.
				var end := PuzzleSlide.play(best.pieces, best.solution)
				if PuzzleSlide.at_exit(end, 1) and (best.solution as Array).size() == moves:
					grades[gi].append(best)
		if tries % 50 == 0:
			print("  %d tries, %.0f s: %s" % [tries, (Time.get_ticks_msec() - t0) / 1000.0,
					str(grades.map(func(g): return g.size()))])
	var lines := PackedStringArray()
	for g in grades:
		g.sort_custom(func(a, b): return int(a.moves) < int(b.moves))
		for b in g:
			lines.append("\t\t" + JSON.stringify({"moves": b.moves, "pieces": b.pieces, "solution": b.solution}))
	var text := "{\n\t\"about\": \"Parking-app boards (Docs/MinePuzzles.md 4.14, 13): 6 x 6 squares, " \
			+ "piece = [i, j, length, axis 0 across / 1 forward], piece 0 the key on row %d, its exit at i = 5; " % PuzzleSlide.KEY_ROW \
			+ "solution = [piece, +1/-1], each sliding as far as it goes. Written by tools/make/make_sliding_boards.gd.\",\n" \
			+ "\t\"boards\": [\n" + ",\n".join(lines) + "\n\t]\n}\n"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT.get_base_dir()))
	var f := FileAccess.open(OUT, FileAccess.WRITE)
	f.store_string(text)
	f.close()
	print("SLIDING-BOARDS %s: %s boards by grade, %d tries" % [OUT, str(grades.map(func(g): return g.size())), tries])
	quit(0)


func _random_board() -> Array:
	var key := [_rng.randi_range(0, 2), PuzzleSlide.KEY_ROW, 2, 0]
	var pieces: Array = [key]
	var want := _rng.randi_range(7, 12)
	var occ := PuzzleSlide.occupancy(pieces)
	for attempt in 80:
		if pieces.size() > want:
			break
		var length := 3 if _rng.randf() < 0.3 else 2
		var axis := _rng.randi_range(0, 1)
		var i := _rng.randi_range(0, PuzzleSlide.N - (length if axis == 0 else 1))
		var j := _rng.randi_range(0, PuzzleSlide.N - (length if axis == 1 else 1))
		if axis == 0 and j == PuzzleSlide.KEY_ROW:
			continue   # a piece across the key's row never gets out of its way
		var p := [i, j, length, axis]
		var mask := PuzzleSlide.occupancy([p])
		if occ & mask:
			continue
		occ |= mask
		pieces.append(p)
	return pieces


## The board reachable from `start` that needs the most moves, with its
## answer: {pieces, moves, solution}; {} if none solves or the search is cut.
## Boards are ints here: piece n's place along its axis in bits 3n..3n+2;
## `masks[n][place]` the squares it covers there.
func _hardest(start: Array) -> Dictionary:
	var count := start.size()
	var masks: Array = []
	var room: Array = []   # the furthest place along its axis
	for p in start:
		var m: Array = []
		var last := PuzzleSlide.N - int(p[2])
		for at in last + 1:
			var q: Array = (p as Array).duplicate()
			q[int(p[3])] = at
			m.append(PuzzleSlide.occupancy([q]))
		masks.append(m)
		room.append(last)
	var goal_at := PuzzleSlide.N - int(start[0][2])
	var code0 := 0
	for n in count:
		code0 |= int(start[n][int(start[n][3])]) << (3 * n)
	var index := {code0: 0}
	var codes := PackedInt64Array([code0])
	var edges: Array = [PackedInt64Array()]   # per board: (child index << 8) | (n << 1) | (sg < 0)
	var head := 0
	while head < codes.size():
		if codes.size() > CAP:
			return {}
		var code := codes[head]
		var out := PackedInt64Array()
		if (code & 7) != goal_at:
			var occ := 0
			for n in count:
				occ |= int(masks[n][(code >> (3 * n)) & 7])
			for n in count:
				var at := (code >> (3 * n)) & 7
				var mn: Array = masks[n]
				var other: int = occ & ~int(mn[at])
				var lo := at
				while lo > 0 and (other & int(mn[lo - 1])) == 0:
					lo -= 1
				var hi := at
				while hi < int(room[n]) and (other & int(mn[hi + 1])) == 0:
					hi += 1
				for to in [hi, lo]:
					if to == at:
						continue
					var nc: int = (code & ~(7 << (3 * n))) | (to << (3 * n))
					var ni: int = index.get(nc, -1)
					if ni < 0:
						ni = codes.size()
						index[nc] = ni
						codes.append(nc)
						edges.append(PackedInt64Array())
					out.append((ni << 8) | (n << 1) | (1 if to < at else 0))
		edges[head] = out
		head += 1
	# Fewest moves to the exit, backwards over the reversed edges.
	var back: Array = []
	back.resize(codes.size())
	for i in codes.size():
		back[i] = PackedInt32Array()
	for i in codes.size():
		for e in edges[i]:
			back[e >> 8].append(i)
	var dist := PackedInt32Array()
	dist.resize(codes.size())
	dist.fill(-1)
	var q2 := PackedInt32Array()
	for i in codes.size():
		if (codes[i] & 7) == goal_at:
			dist[i] = 0
			q2.append(i)
	if q2.is_empty():
		return {}
	var h2 := 0
	var far := -1
	while h2 < q2.size():
		var c := q2[h2]
		h2 += 1
		if far < 0 or dist[c] > dist[far]:
			far = c
		for p in back[c]:
			if dist[p] < 0:
				dist[p] = dist[c] + 1
				q2.append(p)
	if dist[far] < int(PuzzleSlide.GRADES[0][0]):
		return {}
	var sol: Array = []
	var at := far
	while dist[at] > 0:
		for e in edges[at]:
			var ci: int = e >> 8
			if dist[ci] == dist[at] - 1:
				sol.append([(e >> 1) & 127, -1 if (e & 1) else 1])
				at = ci
				break
	var pieces: Array = []
	for n in count:
		var q: Array = (start[n] as Array).duplicate()
		q[int(q[3])] = (codes[far] >> (3 * n)) & 7
		pieces.append(q)
	return {"pieces": pieces, "moves": int(dist[far]), "solution": sol}
