class_name PuzzleHints
extends RefCounted
## HINTS (Docs/MinePuzzles.md 21.18; the user, 2026-12-22: "would we have a
## system to give hints?"). Every site has a HINT STONE beside its solve
## brick (laid with the reset lever, `place`). RMB reads the next hint:
##
##   1  HOW IT WORKS: the rule in plain words. Ready at once, free.
##   2  A TIP: how to think about it. Ready after WAIT ticks spent near the
##      unsolved site, or WRONGS wrong moves there, since hint 1. Free.
##   3+ THE NEXT STEP: worked out from the puzzle AS IT STANDS (a crate puzzle
##      solved from where the crates are now, a dial's digit, the mirror to
##      flip), said, and shown in the world by gold MARKS over the parts for
##      MARK_S seconds. Each after WAIT_MORE ticks near, or WRONGS more wrong
##      moves. In a temple each costs a stack from its chamber's chest
##      (PuzzleTemple.hint_cost): the loot is the price of being told.
##
## The stone glows while a hint is ready. Its count is the site's (`s.hint`,
## saved), kept through a reset: resetting does not make the tips free again.
## Hints are said whatever the subtitles switch says (a hint asked for is
## never lost). Reaches the world only through `w` (MinePuzzles.md 11).

const ITEM := &"hint_stone"
## Ticks (10 a second) spent near the site before hint 2, and between later ones.
const WAIT := 1200
const WAIT_MORE := 600
## Or this many wrong moves since the last hint.
const WRONGS := 3
## Near: the player within this of the site's box (m).
const NEAR_M := 10.0
## How long a step's marks stay (s).
const MARK_S := 40.0
const MARK := Color(1.0, 0.82, 0.3)

## Hints read (probes, the gate); the last hint's marks (Node3D each).
static var read := 0
static var marks: Array = []
## The last step's marks as [where (terrain frame, m), text] (probes, the gate).
static var last_marks: Array = []


# --- state ---------------------------------------------------------------------

static func state(s: Dictionary) -> Dictionary:
	if not s.has("hint") or not (s.hint is Dictionary):
		s["hint"] = {"n": 0, "t": 0, "w": int(s.get("wrongs", 0))}
	return s.hint


## Is the next hint ready?
static func ready(s: Dictionary) -> bool:
	if bool(s.get("solved", false)):
		return false
	var h := state(s)
	var n := int(h.n)
	if n == 0:
		return true
	if int(s.get("wrongs", 0)) - int(h.w) >= WRONGS:
		return true
	return int(h.t) >= (WAIT if n == 1 else WAIT_MORE)


## Seconds until the next hint by waiting (0: ready).
static func wait_left(s: Dictionary) -> int:
	if ready(s):
		return 0
	var h := state(s)
	@warning_ignore("integer_division")
	return maxi(((WAIT if int(h.n) == 1 else WAIT_MORE) - int(h.t)) / 10, 1)


## Each tick (PuzzleSites.evaluate), an unsolved site: time counted while the
## player is near; its stone lit when a hint is ready.
static func tend(w, s: Dictionary, player: Vector3) -> void:
	var h := state(s)
	if player != Vector3.INF and int(h.n) > 0 and not ready(s):
		var lo := Vector3(Vector3i(s.lo)) * Vector3(w._stud, w._plate, w._stud)
		var hi := Vector3(Vector3i(s.hi) + Vector3i.ONE) * Vector3(w._stud, w._plate, w._stud)
		var q := player.clamp(lo, hi)
		if q.distance_to(player) <= NEAR_M:
			h.t = int(h.t) + 1
	var lit := ready(s)
	if bool(h.get("lit", false)) != lit:
		h["lit"] = lit
		var c := stone_of(w, s)
		if w.devices.has(c):
			w.devices[c]["lit"] = lit
			w._show_device(c)


static func stone_of(w, s: Dictionary) -> Vector3i:
	for c in s.devs:
		if w.devices.has(c) and w.devices[c].item == ITEM:
			return c
	return Vector3i(1 << 30, 0, 0)


## The stone beside the solve brick: the first free spot of `spots`.
static func place(w, s: Dictionary, spots: Array) -> void:
	for spot in spots:
		var free := true
		for dy in w.plates_of(ITEM):
			var k: Vector3i = spot + Vector3i(0, dy, 0)
			if w._solid(k) or w._device_at(k) != null:
				free = false
		if free and PuzzleSites._put(w, s, spot, ITEM, int(s.facing), 0, {"lit": ready(s)}):
			state(s)["lit"] = ready(s)
			return


# --- asking --------------------------------------------------------------------

## RMB on the stone.
static func use(w, c: Vector3i, _d: Dictionary, how: String) -> bool:
	if how == "turn":
		return false
	var s := PuzzleSites.site_of(w, c)
	if s.is_empty():
		_say(w, "[the stone is silent -- no puzzle here]")
		return true
	if bool(s.solved):
		_say(w, "[the stone is quiet -- solved]")
		return true
	if not ready(s):
		_say(w, "[the stone is dim -- the next hint in about %d s near the puzzle, or after %d more wrong moves]" % [
				wait_left(s), maxi(WRONGS - (int(s.get("wrongs", 0)) - int(state(s).w)), 1)])
		return true
	give(w, s)
	return true


## The next hint of site `s`, said (and shown); returns its text.
static func give(w, s: Dictionary) -> String:
	var h := state(s)
	var n := int(h.n)
	var text := ""
	clear_marks()
	last_marks = []
	if n == 0:
		text = "HOW IT WORKS: " + rule(str(s.kind))
	elif n == 1:
		text = "A TIP: " + tip(str(s.kind))
	else:
		var st := step(w, s)
		text = "THE NEXT STEP: " + str(st.text)
		last_marks = st.marks
		for m in st.marks:
			_mark(w, m[0], str(m[1]))
		var cost := PuzzleTemple.hint_cost(w, s)
		if cost != "":
			text += " " + cost
	h.n = n + 1
	h.t = 0
	h.w = int(s.get("wrongs", 0))
	read += 1
	tend(w, s, Vector3.INF)
	_say(w, "[hint %d] %s" % [n + 1, text])
	return text


static func _say(w, text: String) -> void:
	PuzzleSites.last_said = text
	if w.has_method("say"):
		w.say(text)


# --- the marks -----------------------------------------------------------------

## A gold label and a glowing pin over `at` (terrain frame, m) for MARK_S.
static func _mark(w, at: Vector3, text: String) -> void:
	if not (w is Node3D):
		return
	var root := Node3D.new()
	root.name = "HintMark"
	root.position = at
	var pin := MeshInstance3D.new()
	var cone := CylinderMesh.new()
	cone.top_radius = 0.12
	cone.bottom_radius = 0.0
	cone.height = 0.3
	cone.radial_segments = 8
	cone.rings = 1
	pin.mesh = cone
	pin.position = Vector3(0, 0.2, 0)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = MARK
	mat.no_depth_test = true
	mat.render_priority = 9
	pin.material_override = mat
	pin.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(pin)
	var lab := Label3D.new()
	lab.text = text
	lab.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lab.no_depth_test = true
	lab.font_size = 56
	lab.pixel_size = 0.004
	lab.outline_size = 10
	lab.modulate = MARK
	lab.render_priority = 10
	lab.position = Vector3(0, 0.55, 0)
	root.add_child(lab)
	(w as Node3D).add_child(root)
	marks.append(root)
	if root.is_inside_tree():
		root.get_tree().create_timer(MARK_S).timeout.connect(func():
			if is_instance_valid(root):
				root.queue_free())


static func clear_marks() -> void:
	for m in marks:
		if is_instance_valid(m):
			(m as Node).queue_free()
	marks.clear()


## Over device `c`'s top.
static func over(w, c: Vector3i) -> Vector3:
	if not w.devices.has(c):
		return Vector3.INF
	var b: AABB = w.device_box(c)
	return Vector3(b.get_center().x, b.end.y + 0.1, b.get_center().z)


## Over plate cell `c` (a floor cell: its top).
static func over_cell(w, c: Vector3i) -> Vector3:
	return Vector3((c.x + 0.5) * float(w._stud), c.y * float(w._plate) + 0.1, (c.z + 0.5) * float(w._stud))


## Over the middle of a box of plate cells [lo, hi].
static func over_box(w, bx: Array) -> Vector3:
	var lo: Vector3i = bx[0]
	var hi: Vector3i = bx[1]
	return Vector3((lo.x + hi.x + 1) * 0.5 * float(w._stud), (hi.y + 1) * float(w._plate) + 0.1,
			(lo.z + hi.z + 1) * 0.5 * float(w._stud))


static func _dev(w, s: Dictionary, item: StringName, key: String, val) -> Vector3i:
	for c in s.devs:
		if w.devices.has(c) and (item == &"" or w.devices[c].item == item) and w.devices[c].get(key, null) == val:
			return c
	return Vector3i(1 << 30, 0, 0)


# --- the words -------------------------------------------------------------------

## Hint 1: the rule.
static func rule(kind: String) -> String:
	match kind:
		"combination":
			return "Each dial has a symbol. The tablets round the room say what each symbol's dial must show -- some only as a few MORE or LESS than another dial's number (that dial keeps its own number). Set every dial (RMB up, shift+RMB down)."
		"lights_out":
			return "Stepping on a plate flips it and the plates beside it (not corners). Light every plate at once."
		"light_once":
			return "Step on every plate exactly once, each next to the last. A plate stepped on twice starts it over."
		"order":
			return "Step on the plates in the order the tablet gives, by their symbols. A wrong plate starts it over."
		"simon":
			return "Watch the plates light up, then step on them in the same order. Each round adds one more."
		"sliding":
			return "Slide the bricks along their arrows (RMB; shift+RMB turns the arrow) to get the gold key brick out through the gap in the frame."
		"hold_down":
			return "Every plate must be pressed at the same time. Push blocks onto them (RMB pushes, shift+RMB pulls)."
		"sum":
			return "The plates carry numbers. Make the pressed plates add up to the tablet's number -- you stand on one, blocks hold the rest -- and stay there."
		"aqueduct", "lava_aqueduct", "wheel_aqueduct":
			return "RMB a channel tile to turn it a quarter. Join the spout to every basin so the flow reaches them all."
		"shape":
			return "Build the shape on the mural with bricks on the site's floor. The tablet says whether any turn will do or only the mural's own."
		"knight":
			return "Move the knight statue like a chess knight (an L: two one way, one across) from square to square to the gold one. The sunk black squares give way."
		"queens":
			return "Place the queen statues so that no two share a row, a column or a diagonal."
		"point":
			return "Each idol has a symbol. Turn each (RMB a quarter) to face the tablet with its symbol."
		"mirrors":
			return "RMB a mirror to flip it between / and \\. A beam turns a quarter at each mirror. Every receiver must be lit at once."
		"weights":
			return "Each weight plate shows the weight it wants. Fill its jug with water or sand by halves (bucket RMB; shift+RMB tips it out), or stand on it yourself (you weigh 7)."
		"circuit_read":
			return "Read the gates from the levers to the lamp and set the levers so the lamp lights."
		"circuit_fix":
			return "The gates on gold can be changed (RMB). Make the circuit light the lamp exactly when the tablet says."
		"timing_pulse":
			return "The pulses from the buttons must reach the lamp together. A button's pulse is slowed by the delays on its way: press the slow ones first."
		"timing_run":
			return "Press the button, then throw every lever before the timer runs out. At 0 they all fall back."
		"weigh_compare":
			return "Lamps light when the comparators are satisfied. Fill the jugs (or stand on a plate) so every lamp is lit at once."
		"gear_lock":
			return "RMB a peg: shaft, cog, large cog. A large cog drives a cog on the next column twice as fast the other way; a cog drives a large one half as fast. Make the last shaft turn at the tablet's speed and way."
		"sokoban":
			return "Push every crate onto a gold square. You push from right behind it; you can never pull."
		"knight_room":
			return "The marked tiles are the safe way, 1 to the end. Step off the start and the marks fade -- remember them. Any other tile gives way."
		"crate_jam":
			return "Push the crates (from right behind an end) to open a walking way from the entrance to the gold square."
		"water_levels":
			return "Each wheel opens a sluice between two vessels (water runs down until level) or works the pump. Bring each vessel to the level its gauge asks."
		"stones":
			return "Move the stones between the plinths one at a time (RMB lifts the top stone, RMB another plinth puts it down). Never a bigger stone on a smaller one. Stack them all on the gold plinth."
		"rolling_ball":
			return "RMB the ball from one side: it rolls away from you until it hits a wall. Get it into the gold hole."
	return "Solve the puzzle to open the seal."


## Hint 2: a way to think about it.
static func tip(kind: String) -> String:
	match kind:
		"combination":
			return "Start with the tablets that give a plain number, then the ones that lean on a dial you know: if the cross is 6, a dial 3 LESS than the cross is 3."
		"lights_out":
			return "Work row by row: light the first row any way, then for each dark plate step on the plate just past it. What is left on the last row tells you how to start the first."
		"light_once":
			return "Start from a corner or a plate with few neighbours, and leave no plate cut off with only one way in."
		"order":
			return "Read the tablet again: it names the symbols in order."
		"simon":
			return "Say the symbols' names to yourself as they light; the subtitles name each one too."
		"sliding":
			return "Work backwards: what blocks the key? What blocks that brick? Clear the deepest blocker first."
		"hold_down", "sum":
			return "Plan where each block ends before pushing: a block pushed against a wall or into a corner cannot be pulled back out from there."
		"aqueduct", "lava_aqueduct", "wheel_aqueduct":
			return "Trace back from each basin: its tile must open towards it. Tiles on the edge can only face inwards."
		"shape":
			return "Count the studs in the mural first and lay that many; check each row against the mural."
		"knight":
			return "Work backwards from the gold square: which squares are one knight's move from it?"
		"queens":
			return "One queen per row. Place row by row and step back when a row has no safe square left."
		"point":
			return "Find each idol's tablet by its symbol, then turn the idol until its face points straight at it."
		"mirrors":
			return "Follow each beam from its laser. At the first point where it goes wrong, flip that mirror."
		"weights":
			return "Empty 1, half water 5, full water 9, half sand 8, full sand 15, you 7. Find the mix for each plate's number."
		"circuit_read":
			return "Start at the lamp and work back: what must each gate's inputs be for it to give power?"
		"circuit_fix":
			return "Try each setting of the levers in your head and see which gate gives the wrong answer."
		"timing_pulse":
			return "Count the delays on each button's way. Press the one with most delay first, then the others as their head start runs out."
		"timing_run":
			return "Walk the route once without pressing, find the shortest order, then run it."
		"weigh_compare":
			return "Each comparator compares two plates. Write the weights down and solve the inequalities one at a time."
		"gear_lock":
			return "Each mesh doubles or halves the speed and turns the way round. Count how many times you must double, and whether the last shaft must turn the motor's way or against it (shift+RMB the motor)."
		"sokoban":
			return "Never push a crate into a corner that is not gold -- it is stuck there. Think about the last crate's route first."
		"knight_room":
			return "Say the path as you look at it: 'forward, forward, right, ...' Going back over the path is safe."
		"crate_jam":
			return "Find which crates stand across the way, then what blocks each of them from moving aside."
		"water_levels":
			return "Water only runs down until the two are level. To lift water, use the pump; to lower a vessel, open it into a lower one."
		"stones":
			return "To move a pile of stones, first move all but the bottom one out of the way, onto the plinth that is neither start nor goal. The smallest stone moves every other turn, always round the same way."
		"rolling_ball":
			return "Work backwards from the hole: which wall could stop the ball right in line with it?"
	return "Look at the tablet again."


# --- the next step -------------------------------------------------------------

## The next step from the site as it stands: {"text", "marks": [[at, label], ...]}.
static func step(w, s: Dictionary) -> Dictionary:
	var out := {"text": "", "marks": []}
	var kind := str(s.kind)
	var mk := func(at: Vector3, label: String) -> void:
		if at != Vector3.INF:
			out.marks.append([at, label])
	match kind:
		"combination":
			var code: Array = s.data.get("code", [])
			var syms: Array = s.data.get("syms", [])
			for i in code.size():
				var c := _dev(w, s, &"dial", "sym", int(syms[i]))
				if w.devices.has(c) and int(w.devices[c].setting) != int(code[i]):
					out.text = "The %s dial is %d." % [PuzzleSites.symbol_name(int(syms[i])), int(code[i])]
					mk.call(over(w, c), "SET TO %d" % int(code[i]))
					return out
			out.text = "Every dial is right already -- check them all show their number."
		"lights_out":
			var n := int(s.data.get("n", 3))
			var lit := {}
			for c in PuzzlePlates.plates(w, s):
				lit[Vector2i(int(w.devices[c].gx), int(w.devices[c].gy))] = bool(w.devices[c].lit)
			var press := lights_out_presses(n, lit)
			if press.is_empty():
				out.text = "Use the reset lever and ask again."
			else:
				out.text = "Step on the marked plate%s (one step each, any order)." % ("s" if press.size() > 1 else "")
				for g in press.slice(0, 3):
					mk.call(over_cell(w, PuzzlePlates.grid_cell(w, s, n, g)), "STEP")
		"light_once":
			var n := int(s.data.get("n", 3))
			var path: Array = s.data.get("path", [])
			var done := 0
			for c in PuzzlePlates.plates(w, s):
				if bool(w.devices[c].lit):
					done += 1
			var i := done
			if done > 0:
				var lastq = s.data.get("last", null)
				var ok := false
				if done <= path.size():
					var pq: Array = path[done - 1]
					var pc := PuzzlePlates.grid_cell(w, s, n, Vector2i(int(pq[0]), int(pq[1])))
					ok = lastq is Array and PuzzleSites._vi(lastq) == pc
				if not ok:
					i = 0
					out.text = "Your walk has left the way: step off, start again on the marked plate."
			if i < path.size():
				var q: Array = path[i]
				if out.text == "":
					out.text = "Step %d of %d: the marked plate." % [i + 1, path.size()]
				mk.call(over_cell(w, PuzzlePlates.grid_cell(w, s, n, Vector2i(int(q[0]), int(q[1])))), "STEP %d" % (i + 1))
		"order":
			var seq: Array = s.data.get("seq", [])
			var pos := int(s.data.get("pos", 0))
			if pos < seq.size():
				out.text = "Next: the %s plate." % PuzzleSites.symbol_name(int(seq[pos]))
				mk.call(over(w, PuzzlePlates._plate_of(w, s, int(seq[pos]))), "STEP %d" % (pos + 1))
		"simon":
			var seq2: Array = s.data.get("seq", [])
			var names: Array = seq2.map(func(x): return PuzzleSites.symbol_name(int(x)))
			out.text = "The whole order: %s." % ", ".join(names)
		"hold_down", "sum":
			var n3 := int(s.data.get("n", 4))
			var blocks: Array = s.data.get("blocks", [])
			var ends := {}
			for i3 in blocks.size():
				ends[i3] = Vector2i(int(blocks[i3][0]), int(blocks[i3][1]))
			for m in s.data.get("plan", []):
				ends[int(m[0])] = ends[int(m[0])] + Vector2i(int(m[1]), int(m[2]))
			var stand: Array = s.data.get("stand", [])
			if not stand.is_empty():
				mk.call(over_cell(w, PuzzlePlates.grid_cell(w, s, n3, Vector2i(int(stand[0]), int(stand[1])))), "STAND HERE")
			var moved := false
			for i3 in ends:
				var want: Vector3i = PuzzlePlates.grid_cell(w, s, n3, ends[i3])
				var bc := PuzzlePlates.block_of(w, s, int(i3))
				if w.devices.has(bc) and bc != want:
					out.text = "Bring the marked block to the marked plate."
					mk.call(over(w, bc), "THIS BLOCK")
					mk.call(over_cell(w, want), "TO HERE")
					moved = true
					break
			if not moved:
				out.text = "The blocks are in place." + (" Stand on the marked plate and wait." if not stand.is_empty() else "")
		"aqueduct", "lava_aqueduct", "wheel_aqueduct":
			var sol: Array = PuzzleAqueduct.solution(s)
			if sol.is_empty():
				out.text = "Every tile is right; wait for the flow to arrive."
			else:
				var m2: Array = sol[0]
				var uv := PuzzleAqueduct._tile_uv(int(m2[0]), int(m2[1])) + Vector2i(PuzzleAqueduct.T >> 1, PuzzleAqueduct.T >> 1)
				out.text = "Turn the marked tile %d time%s. %d tile%s still wrong." % [int(m2[2]), "s" if int(m2[2]) > 1 else "",
						sol.size(), "s" if sol.size() > 1 else ""]
				mk.call(over_cell(w, PuzzleAqueduct._at(w, s, uv.x, uv.y, 3)), "RMB x%d" % int(m2[2]))
		"shape":
			var miss: Array = []
			for uv2 in PuzzleShape.solution(s):
				var c2 := PuzzleSites.at(w, s, int(uv2[0]), int(uv2[1]))
				if not w._solid(c2):
					miss.append(c2)
			if miss.is_empty():
				out.text = "The shape is all there: take away any brick that is not part of it."
			else:
				out.text = "A brick goes on each marked stud (%d still empty)." % miss.size()
				for c2 in miss.slice(0, 4):
					mk.call(over_cell(w, c2), "+")
		"knight":
			var n4 := int(s.data.get("n", 8))
			var safe := {}
			for q in s.data.get("safe", []):
				safe[Vector2i(int(q[0]), int(q[1]))] = true
			var kc := PuzzleStatues.statue_of(w, s, 0)
			var at_q: Array = w.devices[kc].get("at", s.data.start) if w.devices.has(kc) else s.data.start
			var goal: Array = s.data.get("goal", [0, 0])
			var path2 := PuzzleStatues.knight_path(n4, safe, Vector2i(int(at_q[0]), int(at_q[1])), Vector2i(int(goal[0]), int(goal[1])))
			if path2.size() < 2:
				out.text = "Use the reset lever and ask again."
			else:
				out.text = "Jump the knight to the marked square (%d jump%s to go)." % [path2.size() - 1, "s" if path2.size() > 2 else ""]
				mk.call(over_box(w, PuzzleStatues.square_box(w, s, path2[1], 0, 0)), "JUMP HERE")
		"queens":
			for e in PuzzleStatues.solution(w, s):
				var qc := PuzzleStatues.statue_of(w, s, int(e[0]))
				var want_q := Vector2i(int(e[1]), int(e[2]))
				var now: Array = w.devices[qc].get("at", []) if w.devices.has(qc) else []
				if now.size() < 2 or Vector2i(int(now[0]), int(now[1])) != want_q:
					out.text = "A queen belongs on the marked square."
					mk.call(over_box(w, PuzzleStatues.square_box(w, s, want_q, 0, 0)), "QUEEN HERE")
					return out
			out.text = "The queens are placed right."
		"point":
			var want2: Array = s.data.get("want", [])
			for k in want2.size():
				var ic := PuzzleStatues.statue_of(w, s, k)
				if w.devices.has(ic) and int(w.devices[ic].facing) != int(want2[k]):
					out.text = "Turn the marked idol until it faces its tablet."
					mk.call(over(w, ic), "TURN ME")
					return out
			out.text = "Every idol faces the right way."
		"mirrors":
			var want3: Array = s.data.get("want", [])
			for k in want3.size():
				var mc := PuzzleMirrors.mirror_of(w, s, k)
				if w.devices.has(mc) and int(w.devices[mc].setting) != int(want3[k]):
					out.text = "Flip the marked mirror."
					mk.call(over(w, mc), "FLIP ME")
					return out
			out.text = "The mirrors are right; nothing may stand in a beam's way."
		"weights":
			var sol2: Array = PuzzleWeights.solution(s)
			for i5 in sol2.size():
				var e2: Array = sol2[i5]
				if bool(e2[2]):
					mk.call(over(w, PuzzleWeights.plate_of(w, s, i5)), "STAND HERE")
					continue
				var jc := PuzzleWeights.jug_of(w, s, i5)
				if w.devices.has(jc) and (str(w.devices[jc].get("stuff", "")) != str(e2[0]) or int(w.devices[jc].get("parts", 0)) != int(e2[1])):
					out.text = "The marked jug wants %s." % PuzzleWeights.describe(str(e2[0]), int(e2[1]))
					mk.call(over(w, jc), PuzzleWeights.describe(str(e2[0]), int(e2[1])).to_upper())
					return out
			out.text = "The jugs are right" + (": stand on the marked plate." if not out.marks.is_empty() else ".")
		"weigh_compare":
			for e3 in PuzzleCompare.solution(s):
				var k3 := int(e3[0])
				if bool(e3[3]):
					mk.call(over(w, PuzzleCompare.plate_of(w, s, k3)), "STAND HERE")
					continue
				var jc2 := PuzzleCompare.jug_of(w, s, k3)
				if w.devices.has(jc2) and (str(w.devices[jc2].get("stuff", "")) != str(e3[1]) or int(w.devices[jc2].get("parts", 0)) != int(e3[2])):
					var what := PuzzleWeights.describe(str(e3[1]), int(e3[2]))
					out.text = "The marked jug wants %s." % what
					mk.call(over(w, jc2), what.to_upper())
					return out
			out.text = "The jugs are right" + (": stand on the marked plate." if not out.marks.is_empty() else ".")
		"circuit_read":
			var on: Array = s.data.get("lamp_on", [])
			if on.is_empty():
				out.text = "Use the reset lever and ask again."
			else:
				var names2 := str(on[0])
				out.text = "Throw %s, the rest off." % ("lever " + names2 if names2.length() == 1 else "levers " + " and ".join(Array(names2.split("")))) \
						if names2 != "" else "Every lever off."
				for i6 in int(s.data.get("k", 0)):
					var lc := PuzzleCircuits.lever_of(w, s, i6)
					var want_on := names2.contains(PuzzleCircuits.LETTERS[i6])
					mk.call(over(w, lc), "ON" if want_on else "OFF")
		"circuit_fix":
			for e4 in PuzzleCircuits.solution(s):
				var gc := PuzzleCircuits.gate_of(w, s, int(e4[0]))
				if w.devices.has(gc) and PuzzleCircuits.op_of(w.devices[gc].item) != str(e4[1]):
					out.text = "The marked gate should be %s." % str(e4[1]).to_upper()
					mk.call(over(w, gc), "MAKE IT %s" % str(e4[1]).to_upper())
					return out
			out.text = "The gates are right."
		"timing_pulse":
			var plan: Array = PuzzleTiming.pulse_plan(s)
			var parts: Array = []
			for i7 in plan.size():
				parts.append("button %d at +%.1f s" % [i7 + 1, float(plan[i7]) / 10.0])
				mk.call(over(w, PuzzleTiming.part_of(w, s, &"button", i7)), "+%.1f s" % (float(plan[i7]) / 10.0))
			out.text = "Press them this many seconds after the first: %s." % ", ".join(parts)
		"timing_run":
			var spots: Array = s.data.get("spots", [])
			var at2 := Vector2(PuzzleSites.SIZE * 0.5, 0)
			var left := range(spots.size())
			var order: Array = []
			while not left.is_empty():
				var best := 0
				for j in left.size():
					var sp: Array = spots[left[j]]
					var bp: Array = spots[left[best]]
					if Vector2(int(sp[0]), int(sp[1])).distance_to(at2) < Vector2(int(bp[0]), int(bp[1])).distance_to(at2):
						best = j
				var k4: int = left[best]
				order.append(k4)
				at2 = Vector2(int(spots[k4][0]), int(spots[k4][1]))
				left.remove_at(best)
			for i8 in order.size():
				mk.call(over(w, PuzzleTiming.part_of(w, s, &"lever", int(order[i8]))), "%d" % (i8 + 1))
			out.text = "A quick route: the levers in the marked order. You have %d s." % int(s.data.get("secs", 0))
		"gear_lock":
			var mc2 := _dev(w, s, &"motor", "held", true)
			if s.data.has("need") and w.devices.has(mc2) and int(w.devices[mc2].get("dir", 1)) != int(s.data.need):
				out.text = "Turn the motor round (shift+RMB it)."
				mk.call(over(w, mc2), "SHIFT+RMB")
				return out
			var ans: Array = s.data.get("answer", [])
			var cells: Array = s.data.get("cells", [])
			for k5 in ans.size():
				var pc2 := PuzzleSites._vi(cells[k5]) if k5 < cells.size() else Vector3i(1 << 30, 0, 0)
				var want_item: StringName = PuzzleGears.STATES[int(ans[k5])]
				if w.devices.has(pc2) and w.devices[pc2].item != want_item:
					out.text = "The marked peg should be a %s." % String(want_item).replace("_", " ")
					mk.call(over(w, pc2), String(want_item).replace("_", " ").to_upper())
					return out
			out.text = "The gears are right; keep the motor running and wait."
		"sokoban":
			var sol3 := PuzzleSokoban.solve(int(s.data.walls), s.data.crates, s.data.targets, int(s.data.entrance))
			if sol3.is_empty():
				out.text = "This cannot be solved from here: use the reset lever."
			else:
				var mv: Array = sol3[0]
				var to := PuzzleSokoban.step(int(s.data.crates[int(mv[0])]), int(mv[1]))
				out.text = "Push the marked crate to the marked cell (%d push%s to go)." % [sol3.size(), "es" if sol3.size() > 1 else ""]
				mk.call(over(w, PuzzleSokoban.device_of(w, s, int(mv[0]))), "PUSH")
				var r := PuzzleSokoban._rect(w, s, to)
				mk.call(over_cell(w, Vector3i((r[0].x + r[1].x) >> 1, r[0].y, (r[0].z + r[1].z) >> 1)), "TO HERE")
		"crate_jam":
			var sol4 := PuzzleCrateJam.solve(s.data.pieces, int(s.data.entrance), int(s.data.exit))
			if sol4.is_empty():
				out.text = "The way is open, or it cannot be from here: walk to the gold square, or use the reset lever."
			else:
				var mv2: Array = sol4[0]
				var after := PuzzleCrateJam.pushed(s.data.pieces, int(mv2[0]), int(mv2[1]))
				out.text = "Push the marked crate one square (%d push%s to go)." % [sol4.size(), "es" if sol4.size() > 1 else ""]
				mk.call(over(w, PuzzleCrateJam.device_of(w, s, int(mv2[0]))), "PUSH")
				var r2 := PuzzleCrateJam.rect(w, s, after[int(mv2[0])])
				mk.call(over_cell(w, Vector3i((r2[0].x + r2[1].x) >> 1, r2[0].y, (r2[0].z + r2[1].z) >> 1)), "TO HERE")
		"sliding":
			var sol5 := PuzzleSlide.solve(s.data.pieces, int(s.data.get("exit", 1)))
			if sol5.is_empty():
				out.text = "Use the reset lever and ask again."
			else:
				var mv3: Array = sol5[0]
				var n5 := int(mv3[0])
				var after2 := PuzzleSlide.moved(s.data.pieces, n5, int(mv3[1]), PuzzleSlide.reach(s.data.pieces, n5, int(mv3[1])))
				out.text = "Slide the marked brick as far as it goes (%d move%s to go)." % [sol5.size(), "s" if sol5.size() > 1 else ""]
				mk.call(over(w, PuzzleSlide.device_of(w, s, n5)), "SLIDE")
				var r3 := PuzzleSlide._rect(w, s, after2[n5])
				mk.call(over_cell(w, Vector3i((r3[0].x + r3[1].x) >> 1, r3[1].y + 1, (r3[0].z + r3[1].z) >> 1)), "TO HERE")
		"water_levels":
			var sol6 := PuzzleWaterLevels.solve(s.data.depth, s.data.sluices, PuzzleWaterLevels.goal_of(s))
			if sol6.is_empty():
				out.text = "Wait for the water to settle, or use the reset lever."
			else:
				var k6 := int(sol6[0])
				out.text = "Turn the marked wheel (%d turn%s to go)." % [sol6.size(), "s" if sol6.size() > 1 else ""]
				mk.call(over(w, _dev(w, s, &"sluice_wheel", "n", k6)), "TURN")
		"knight_room":
			PuzzleKnightRoom.show_marks(w, s)
			out.text = "The marks are lit again. Learn them before you step off the start."
		"stones":
			var st := PuzzleStones.step_hint(w, s)
			out.text = str(st.text)
			for m3 in st.marks:
				mk.call(m3[0], str(m3[1]))
		"rolling_ball":
			var st2 := PuzzleRoll.step_hint(w, s)
			out.text = str(st2.text)
			for m4 in st2.marks:
				mk.call(m4[0], str(m4[1]))
	if out.text == "":
		out.text = "Use the reset lever and try again."
	return out


## Lights out: the plates to step on to light every plate from `lit`
## ({Vector2i: bool}), the fewest found by trying every first row and chasing
## the rest; [] if none (or all are lit).
static func lights_out_presses(n: int, lit: Dictionary) -> Array:
	var best: Array = []
	var found := false
	for first in 1 << n:
		var on := lit.duplicate()
		var press: Array = []
		for j in n:
			for i in n:
				var q := Vector2i(i, j)
				var p := false
				if j == 0:
					p = (first >> i) & 1 == 1
				else:
					p = not bool(on.get(Vector2i(i, j - 1), true))
				if p:
					press.append(q)
					for t in PuzzlePlates._flips(q, n):
						on[t] = not bool(on.get(t, false))
		var all := true
		for q in on:
			all = all and bool(on[q])
		if all and (not found or press.size() < best.size()):
			best = press
			found = true
	return best
