class_name PuzzleSites
extends RefCounted
## PUZZLE SITES in the mine world (Docs/MinePuzzles.md 2, 9): a box of ground
## holding one puzzle, its SOLVE BRICK, and the seal that keeps it whole until
## it is solved. MineWiring keeps the puzzle parts in its DEVICES table and the
## sites in `sites`, and calls these at a few hooks (place, use, remove, the
## tick, the look, the readout, saving), the WiringLinks way. Never names
## MineWiring (two class_name scripts typing each other leak at exit): `w` is
## the wiring, untyped.
##
##   site         a record: kind, seed, its box (plate cells), the solve brick,
##                what it made (terrain boxes, devices), solved or not. One
##                kind's generator lays it out (`_make_*`), its checker says
##                when it is solved (`_check_*`), only when something in it
##                changed (`dirty`). Same seed, same puzzle.
##   solve brick  a gold 2x2 brick. Placed by a builder it makes a site in
##                front of it (SIZE studs square, levelled, a stone floor).
##                It gives 15 out of every side while its site is solved, and
##                sends on its CHANNEL (two antenna colours, as a wire
##                transmitter; RMB / shift+RMB step them). Solved is for good
##                (the user, 2026-12-01): nothing done to the puzzle after
##                shuts the door, not even the brick broken -- a solved site's
##                channel keeps sending (`w.puzzle_chan`).
##   dial         RMB +1, shift+RMB -1, 0-9 round. Gives its digit out of every
##                side (a builder's own lock can read it with a comparator).
##   clue tablet  a 2-stud stone tablet with a line of text and a symbol on
##                top. RMB reads it out as a subtitle.
##   locked chest a chest that will not open, and cannot be broken, until a
##                puzzle's power touches it (a solved solve brick, or a
##                receiver on a solved site's channel); open once, open for
##                good. A player's lever or wire never opens it.
##
## THE SEAL (2.6, decided): an unsolved site's own cells (its floor) and parts,
## the solve brick, and what its channel opens (the receivers on the channel
## and the doors, gate tiles and droppers beside them, with a stud of frame
## round a door) cannot be shot, dug, blasted, pushed or dropped by the
## collapse. Bricks a player lays in the site are theirs and break as usual.
## The edit paths ask the static `boxes` (`cell_sealed`, `box_sealed`,
## `filter_runs`) and the wiring asks `device_sealed`.
##
## Every sound a puzzle makes that carries meaning is also a SUBTITLE (2.7,
## on by default: `subtitles`, the Options menu's Puzzle Subtitles) and every
## colour has a shape (SYMBOLS).

const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
const COURSE := 3
## A site's side, studs (Docs/MinePuzzles.md 7: a few fixed sizes).
const SIZE := 20
## Plates of air cleared over a site's floor.
const CLEAR := 12
## ROOMS (Docs/MinePuzzles.md 4.16, 21.4): one fixed room size, its side in
## studs and the air over it. A room is laid only by the wrench (and later a
## temple), never by a solve brick a player places.
const ROOM_SIZE := 36
const ROOM_CLEAR := 30
const ROOM_KINDS := ["knight_room", "crate_jam", "water_levels", "timing_run"]
## Every kind; a solve brick placed by a player gets one at random
## (`place_kind` set: that one), and the wrench's RMB steps to the next.
const KINDS := ["combination", "lights_out", "light_once", "order", "simon", "sliding", "hold_down", "sum",
		"aqueduct", "lava_aqueduct", "shape", "knight", "queens", "point", "mirrors", "weights",
		"circuit_read", "circuit_fix", "timing_pulse", "weigh_compare", "gear_lock", "wheel_aqueduct", "stones", "rolling_ball", "sokoban", "knight_room",
		"crate_jam", "water_levels", "timing_run"]
## Colour + shape + name: a colour is never the only way to tell two apart.
const SYMBOLS := [
	{"name": "RED CIRCLE", "colour": Color(0.78, 0.14, 0.12), "shape": "circle"},
	{"name": "BLUE TRIANGLE", "colour": Color(0.16, 0.36, 0.78), "shape": "triangle"},
	{"name": "YELLOW SQUARE", "colour": Color(0.95, 0.78, 0.12), "shape": "square"},
	{"name": "GREEN DIAMOND", "colour": Color(0.2, 0.6, 0.26), "shape": "diamond"},
	{"name": "WHITE CROSS", "colour": Color(0.93, 0.93, 0.9), "shape": "cross"},
	{"name": "PURPLE HEXAGON", "colour": Color(0.56, 0.26, 0.7), "shape": "hexagon"},
]
const GOLD := Color(0.86, 0.66, 0.2)
const TEMPLE := Color(0.62, 0.58, 0.5)

## Puzzle subtitles: on by default, their own switch (the user, 2026-12-01).
static var subtitles := true
## Sealed terrain: [lo, hi] plate-cell boxes of every unsolved site.
static var boxes: Array = []
## Unsolved water-levels rooms' tanks and cistern ([lo, hi] plate boxes): no
## block laid in them, no bucket in or out (MinePuzzles.md 21.6).
static var water_boxes: Array = []
## Shots, digs and blasts the seal turned away (probes, the gate).
static var refused := 0
## Told when the seal turns something away (the mine world: a subtitle).
static var on_refuse := Callable()
## The kind the next placed solve brick lays ("" : one at random).
static var place_kind := ""
## Set while a site removes its own parts (a new seed, the site taken away),
## or moves one (`relay`).
static var _unsealing := false
## Where the player's RMB hit the part being used (terrain frame), set by the
## builder around `use_device`: a sliding brick's end (PuzzleSlide). INF: not
## known (a probe, a pad).
static var use_at := Vector3.INF
## The item in the player's hand while a part is used (set by the builder
## around `use_device`): {"id", "kind", "tiles"}; {} when not known. What the
## part took from it comes back in `hand_result` ({"tiles": n} a bucket left
## with n, {"consume": n}).
static var use_hand := {}
static var hand_result := {}
## How long a moved part takes to glide to its new place (s).
const GLIDE := 0.25
## RESET (Docs/MinePuzzles.md 7 q4, decided 2026-12-11: b + d). Every site has
## a free RESET LEVER beside its solve brick: the same puzzle laid again, as
## it started. And an unsolved site that was played resets itself once no
## player has been within AWAY_M of it for AWAY_TICKS (10 a second) -- done
## while the player is still within LOADED_M, so its ground is loaded.
const AWAY_M := 24.0
const AWAY_TICKS := 600
const LOADED_M := 96.0
## Resets done (probes, the gate).
static var resets := 0
## WRONG MOVES (Docs/MinePuzzles.md 21.11; the user, 2026-12-18: nothing
## for now, a wiring signal for traps later). A wrong move puts the site's
## TRAP CHANNEL (`trap`, a temple hall's) on for WRONG_TICKS: a receiver on
## it is where a trap is wired. Counted on the site (`wrongs`) and here.
const WRONG_TICKS := 10
static var wrongs := 0


## What a site's channel or solve brick opens, and binds to the site.
const BINDS := [&"door", &"trapdoor", &"gate_tile", &"dropper", &"dispenser", &"wire_receiver"]


## The level a BOUND device gets: its site's, never a player's wiring.
static func bound_level(w, c: Vector3i) -> int:
	var s: Dictionary = w.sites.get(int(w.devices[c].get("bound", -1)), {})
	return 15 if not s.is_empty() and bool(s.solved) else 0


static func is_bound(w, c: Vector3i) -> bool:
	return w.devices.has(c) and w.devices[c].has("bound")


static func is_part(item: StringName) -> bool:
	return item in [&"solve_brick", &"dial", &"clue_tile", &"puzzle_plate", &"push_block", &"reset_lever", &"statue", &"jug", &"note_brick", &"sokoban_crate", &"knight_tile",
			PuzzleStones.ITEM, PuzzleRoll.ITEM, PuzzleHints.ITEM] \
			or PuzzleSlide.is_piece(item) or PuzzleCrateJam.is_crate(item) or PuzzleWaterLevels.is_part(item)


static func symbol_name(i: int) -> String:
	return str(SYMBOLS[posmod(i, SYMBOLS.size())].name)


# --- the seal --------------------------------------------------------------

## Is plate cell `c` sealed by an unsolved site?
static func cell_sealed(c: Vector3i) -> bool:
	for b in boxes:
		var lo: Vector3i = b[0]
		var hi: Vector3i = b[1]
		if c.x >= lo.x and c.y >= lo.y and c.z >= lo.z and c.x <= hi.x and c.y <= hi.y and c.z <= hi.z:
			return true
	return false


## Does the box lo..hi touch an unsolved water-levels room's water? (A
## block, a bucket: refused.)
static func water_sealed(lo: Vector3i, hi: Vector3i) -> bool:
	for b in water_boxes:
		var a: Vector3i = b[0]
		var z: Vector3i = b[1]
		if lo.x <= z.x and hi.x >= a.x and lo.y <= z.y and hi.y >= a.y and lo.z <= z.z and hi.z >= a.z:
			return true
	return false


## Does the box lo..hi touch a sealed cell?
static func box_sealed(lo: Vector3i, hi: Vector3i) -> bool:
	for b in boxes:
		var a: Vector3i = b[0]
		var z: Vector3i = b[1]
		if lo.x <= z.x and hi.x >= a.x and lo.y <= z.y and hi.y >= a.y and lo.z <= z.z and hi.z >= a.z:
			return true
	return false


## clear_runs' runs (x, z, first plate, last plate) without those that touch a
## sealed cell (a run is a brick's column: the brick stays whole). Counts a
## refusal when any went.
static func filter_runs(runs: PackedInt32Array) -> PackedInt32Array:
	if boxes.is_empty():
		return runs
	var out := PackedInt32Array()
	for i in range(0, runs.size() - 3, 4):
		var x := runs[i]
		var z := runs[i + 1]
		if box_sealed(Vector3i(x, runs[i + 2], z), Vector3i(x, runs[i + 3], z)):
			continue
		out.append_array([x, z, runs[i + 2], runs[i + 3]])
	if out.size() != runs.size():
		refuse()
	return out


## Do any of these runs touch the seal? (A falling group with a sealed brick
## in it is held whole.)
static func runs_sealed(runs: PackedInt32Array) -> bool:
	if boxes.is_empty():
		return false
	for i in range(0, runs.size() - 3, 4):
		if box_sealed(Vector3i(runs[i], runs[i + 2], runs[i + 1]), Vector3i(runs[i], runs[i + 3], runs[i + 1])):
			return true
	return false


## The seal turned something away: counted, and the world told (a subtitle).
static func refuse() -> void:
	refused += 1
	if on_refuse.is_valid():
		on_refuse.call()


## Is device `c` sealed (a part of an unsolved site, or what its channel opens)?
static func device_sealed(w, c: Vector3i) -> bool:
	if _unsealing:
		return false
	return (w.sealed_devices as Dictionary).has(c)


## The sealed boxes and devices again, from every unsolved site. Asked when a
## site is made, solved or taken, and when devices come or go (a receiver put
## on a site's channel is sealed with it).
static func reseal(w) -> void:
	boxes = []
	water_boxes = []
	var devs := {}
	# The receivers by channel, looked through once: a look at every device for
	# each site cost 4 ms at 25 sites, three times a temple's hall.
	var on_channel := {}
	for c in w.devices:
		var d: Dictionary = w.devices[c]
		if d.item == &"wire_receiver":
			var ch := int(d.setting)
			if on_channel.has(ch):
				on_channel[ch].append(c)
			else:
				on_channel[ch] = [c]
	for id in w.sites:
		var s: Dictionary = w.sites[id]
		if bool(s.solved):
			continue
		for b in s.made:
			boxes.append([b[0], b[1]])
		# What a site guards beside its own ground (a dungeon vault's chamber,
		# WiringDungeon._guard): sealed with it, open once it is solved.
		for b in s.get("guard", []):
			boxes.append([b[0], b[1]])
		water_boxes.append_array(PuzzleWaterLevels.water_boxes(s))
		# The course the solve brick stands on: blasting it out from under the
		# brick is breaking the brick (2.6).
		if w.devices.has(s.solve):
			var sd: Dictionary = w.devices[s.solve]
			var blo: Vector3i = s.solve
			var bhi: Vector3i = s.solve
			for k in w.footprint(s.solve, sd.item, int(sd.facing)):
				blo = _min(blo, k)
				bhi = _max(bhi, k)
			boxes.append([blo - Vector3i(0, COURSE, 0), bhi - Vector3i(0, 1, 0)])
		for c in s.devs:
			devs[c] = true
		if w.devices.has(s.solve):
			devs[s.solve] = true
		# What its channel opens: the receivers on it, the parts beside them
		# and beside the solve brick, and a door's frame. `mine`: this site's
		# alone (bound to it; `devs` is every site's).
		var mine := {}
		var near: Array = []
		if w.devices.has(s.solve):
			near.append(s.solve)
		for c in on_channel.get(int(s.channel), []):
			devs[c] = true
			mine[c] = true
			near.append(c)
		# A gate tile bound brings the gate tiles touching it (a bridge opens
		# as one): `near` grows while it is walked.
		var i := 0
		while i < near.size():
			for k in _touching(w, near[i]):
				var it: StringName = w.devices[k].item
				if it in BINDS and not mine.has(k):
					devs[k] = true
					mine[k] = true
					if it == &"gate_tile":
						near.append(k)
					if it == &"door" or it == &"trapdoor":
						_frame(w, k, boxes)
			i += 1
		# BOUND (Docs/MinePuzzles.md 2.8): what the site opens listens to the
		# site alone from now on -- no lever, wire or transmitter of a player's
		# opens it, before or after it is solved.
		for c in near:
			if c != s.solve and w.devices.has(c):
				w.devices[c]["bound"] = int(id)
		for k in mine:
			if w.devices.has(k) and BINDS.has(w.devices[k].item):
				w.devices[k]["bound"] = int(id)
	w.sealed_devices = devs


## The devices whose cells touch device `c`'s cells at a side, over or under.
static func _touching(w, c: Vector3i) -> Array:
	var out := []
	var d: Dictionary = w.devices[c]
	for k in w.cells_of(c, d.item, int(d.facing)):
		for s in [SIDES[0], SIDES[1], SIDES[2], SIDES[3], Vector3i.UP, Vector3i.DOWN]:
			var n = w._device_at(k + s)
			if n != null and n != c and not out.has(n):
				out.append(n)
	return out


## A door's frame: a stud round it and a course over it, sealed (no digging
## round the door).
static func _frame(w, c: Vector3i, out: Array) -> void:
	var d: Dictionary = w.devices[c]
	var lo := c
	var hi := c
	for k in w.cells_of(c, d.item, int(d.facing)):
		lo = Vector3i(mini(lo.x, k.x), mini(lo.y, k.y), mini(lo.z, k.z))
		hi = Vector3i(maxi(hi.x, k.x), maxi(hi.y, k.y), maxi(hi.z, k.z))
	out.append([lo - Vector3i(1, 1, 1), hi + Vector3i(1, COURSE, 1)])


# --- sites -----------------------------------------------------------------

## A solve brick was placed. By a player (not `force`, a restore): a new site
## in front of it, on a channel no other solve brick or transmitter uses.
static func on_place(w, c: Vector3i, d: Dictionary, force: bool) -> void:
	if d.item != &"solve_brick" or force:
		return
	var used := {}
	for k in w.devices:
		var e: Dictionary = w.devices[k]
		if e.item == &"wire_transmitter" or e.item == &"solve_brick":
			used[int(e.setting)] = true
	for id in w.sites:
		used[int(w.sites[id].channel)] = true
	var ch := 9   # red + blue: not the links' default red + red
	while used.has(ch) and ch < 64:
		ch += 1
	d.setting = ch % 64
	var small := KINDS.filter(func(k): return not is_room(k))
	var kind := place_kind if place_kind != "" else str(small[randi() % small.size()])
	make_site(w, c, int(d.facing), kind, randi() % 100000, 1)


## Make a site for the solve brick at `c` facing `f`: its box in front of the
## brick, levelled, its puzzle laid. Returns its id.
static func make_site(w, c: Vector3i, f: int, kind: String, sd: int, difficulty := 1) -> int:
	var id := 1
	while w.sites.has(id):
		id += 1
	var s := {"id": id, "kind": kind, "seed": sd, "difficulty": difficulty, "facing": f,
			"solve": c, "solved": false, "latch": true, "made": [], "devs": [], "data": {},
			"channel": int(w.devices[c].setting) if w.devices.has(c) else 0, "dirty": true}
	_box(w, s)
	w.sites[id] = s
	if w.devices.has(c):
		w.devices[c]["site"] = id
	_generate(w, s)
	reseal(w)
	w._logic_dirty = true
	w._changed()
	return id


static func is_room(kind: String) -> bool:
	return ROOM_KINDS.has(kind)


## A kind's site side (studs) and the air over its floor (plates).
static func size_of(kind: String) -> int:
	return ROOM_SIZE if is_room(kind) else SIZE


static func clear_of(kind: String) -> int:
	return ROOM_CLEAR if is_room(kind) else CLEAR


## Is there an unsolved room with the player near (within 8 studs of its
## box)? The wiring keeps ticking for it: a knight room's landings, a crate
## jam's exit.
static func room_live(w) -> bool:
	if PuzzleWaterLevels.running(w):
		return true   # a sluice's run moves its water on, whoever is near
	var p := Vector3.INF
	for id in w.sites:
		var s: Dictionary = w.sites[id]
		if bool(s.solved) or not is_room(str(s.kind)):
			continue
		if p == Vector3.INF:
			p = PuzzleBlocks._player(w)
			if p == Vector3.INF:
				return false
		var lo: Vector3i = s.lo
		var hi: Vector3i = s.hi
		var x := p.x / float(w._stud)
		var z := p.z / float(w._stud)
		if x >= lo.x - 8 and x <= hi.x + 9 and z >= lo.z - 8 and z <= hi.z + 9:
			return true
	return false


## The site's box from its solve brick, facing and kind: in front of the
## brick, the brick in the middle of its near side.
static func _box(w, s: Dictionary) -> void:
	var f := int(s.facing)
	var n := size_of(str(s.kind))
	var fwd := SIDES[f]
	var right := SIDES[w.right_of(f)]
	@warning_ignore("integer_division")
	var start: Vector3i = Vector3i(s.solve) + fwd * 2 - right * (n / 2 - 1)
	var far: Vector3i = start + fwd * (n - 1) + right * (n - 1)
	s.start = start
	s.lo = _min(start, far)
	s.hi = _max(start, far) + Vector3i(0, clear_of(str(s.kind)) - 1, 0)


## A room's walls (2 studs thick, round the site's edge), from `dy0` under
## the floor's top to `tall` plates over it, with an entrance in the near
## wall from u0 to u1, and a step in front of it. Sealed with the floor.
static func room_shell(w, s: Dictionary, dy0: int, tall: int, u0: int, u1: int) -> void:
	var n := size_of(str(s.kind))
	var rects := [[0, 0, n - 1, 1], [0, n - 2, n - 1, n - 1], [0, 2, 1, n - 3], [n - 2, 2, n - 1, n - 3]]
	for r in rects:
		var a := at(w, s, int(r[0]), int(r[1]), dy0)
		var b := at(w, s, int(r[2]), int(r[3]), tall - 1)
		w._edited(w.lay_fn.call(_min(a, b), _max(a, b), temple_material()))
		s.made.append([_min(a, b), _max(a, b)])
	var g0 := at(w, s, u0, 0, 0)
	var g1 := at(w, s, u1, 1, tall - 1)
	w._edited(w.clear_fn.call(_min(g0, g1), _max(g0, g1)))
	# A step outside the entrance, 2 studs deep, at the floor's height: the
	# ground there may be anything (a crater, a drop). Not the site's: not
	# sealed, not cleared again.
	var a0 := at(w, s, u0, -2, -COURSE)
	var a1 := at(w, s, u1, -1, -1)
	w._edited(w.lay_fn.call(_min(a0, a1), _max(a0, a1), temple_material()))
	var c0 := at(w, s, u0, -2, 0)
	var c1 := at(w, s, u1, -1, tall - 1)
	w._edited(w.clear_fn.call(_min(c0, c1), _max(c0, c1)))


## What a kind dug out under its floor (a knight room's pit), filled with
## stone again before the site is laid anew or taken away.
static func _fill(w, s: Dictionary) -> void:
	var f = (s.get("data", {}) as Dictionary).get("fill", [])
	if f is Array and f.size() == 2:
		w._edited(w.lay_fn.call(_vi(f[0]), _vi(f[1]), temple_material()))


## PUZZLES WORKED OUT BEFORE THEY ARE LAID (Docs/FrameHunt.md 12): some kinds
## search for theirs (gears up to 21 ms, scales, circuits, the ball), some read
## a table of boards the first time (11-19 ms). `prepare` does that on a worker;
## the kind's `make` then takes it (`dealt`) -- the same puzzle the seed gives
## without, the random numbers after it too. Asked for by who lays sites ahead
## of the player (PuzzleTemple.tend_world); anyone else's are worked out in `make`.
static var _dealt := {}


static func _deal_key(kind: String, sd: int, dif: int) -> String:
	return "puzzle %s %d %d" % [kind, sd, dif]


static func _rng_of(kind: String, sd: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([kind, sd])
	return rng


## Is the puzzle worked out (or of a kind quick enough)? If not, a worker is at it.
static func prepare(kind: String, sd: int, dif: int) -> bool:
	match kind:
		"sliding":
			return PuzzleSlide.table_ready()
		"sokoban":
			return PuzzleSokoban.table_ready()
		"crate_jam":
			return PuzzleCrateJam.table_ready()
	var deal := Callable()
	match kind:
		"gear_lock":
			deal = PuzzleGears.deal
		"weigh_compare":
			if PuzzleCompare.layout_of(sd) == "balance":
				return true
			deal = PuzzleCompare.deal
		"circuit_read", "circuit_fix":
			deal = PuzzleCircuits.deal
		"rolling_ball":
			deal = PuzzleRoll.deal
		_:
			return true
	var key := _deal_key(kind, sd, dif)
	if _dealt.has(key):
		return true
	var got = GenWarm.take(key)
	if got != null:
		_dealt[key] = got
		return true
	GenWarm.ask(key, func() -> Array:
		var rng := _rng_of(kind, sd)
		var d: Dictionary = deal.call(kind, sd, dif, rng)
		return [d, rng.state])
	return false


## Site `s`'s puzzle from `deal`: worked out already, or now.
static func dealt(s: Dictionary, rng: RandomNumberGenerator, deal: Callable) -> Dictionary:
	var key := _deal_key(str(s.kind), int(s.seed), int(s.difficulty))
	if _dealt.has(key):
		var got: Array = _dealt[key]
		_dealt.erase(key)
		rng.state = got[1]
		return got[0]
	return deal.call(str(s.kind), int(s.seed), int(s.difficulty), rng)


## Lay the site's puzzle from its kind and seed (the old one taken first).
static var _generating := false


static func _generate(w, s: Dictionary) -> void:
	_generating = true
	_take_parts(w, s)
	PuzzleAqueduct.drain(w, s)   # its water (an aqueduct's), before the new layout
	PuzzleWaterLevels.drain(w, s)   # a water-levels room's
	_fill(w, s)
	var rng := _rng_of(str(s.kind), int(s.seed))
	_level(w, s)
	s.data = {}
	match str(s.kind):
		"combination":
			_make_combination(w, s, rng)
		"sliding":
			PuzzleSlide.make(w, s, rng)
		"aqueduct", "lava_aqueduct", "wheel_aqueduct":
			PuzzleAqueduct.make(w, s, rng)
		"shape":
			PuzzleShape.make(w, s, rng)
		"knight", "queens", "point":
			PuzzleStatues.make(w, s, rng)
		"mirrors":
			PuzzleMirrors.make(w, s, rng)
		"weights":
			PuzzleWeights.make(w, s, rng)
		"circuit_read", "circuit_fix":
			PuzzleCircuits.make(w, s, rng)
		"timing_run", "timing_pulse":
			PuzzleTiming.make(w, s, rng)
		"weigh_compare":
			PuzzleCompare.make(w, s, rng)
		"gear_lock":
			PuzzleGears.make(w, s, rng)
		"sokoban":
			PuzzleSokoban.make(w, s, rng)
		"knight_room":
			PuzzleKnightRoom.make(w, s, rng)
		"crate_jam":
			PuzzleCrateJam.make(w, s, rng)
		"water_levels":
			PuzzleWaterLevels.make(w, s, rng)
		"stones":
			PuzzleStones.make(w, s, rng)
		"rolling_ball":
			PuzzleRoll.make(w, s, rng)
		_:
			if PuzzlePlates.is_kind(str(s.kind)):
				PuzzlePlates.make(w, s, rng)
	_reset_lever(w, s)
	s.solved = false
	s.dirty = true
	s.moved = false
	s.away = 0
	_generating = false


## The reset lever: beside the solve brick, on its left (or its right when
## the left is taken), facing the site.
static func _reset_lever(w, s: Dictionary) -> void:
	var c: Vector3i = s.solve
	var f := int(s.facing)
	var right: Vector3i = SIDES[w.right_of(f)]
	for spot in [c - right * 2, c + right * 3]:
		var free := true
		for dy in w.plates_of(&"reset_lever"):
			var k: Vector3i = spot + Vector3i(0, dy, 0)
			if w._solid(k) or w._device_at(k) != null:
				free = false
		if free and _put(w, s, spot, &"reset_lever", f):
			break
	# The hint stone (PuzzleHints) on the other side, or further out.
	PuzzleHints.place(w, s, [c + right * 3, c - right * 2, c - right * 4, c + right * 5])


## The site laid again as it started (same kind, same seed): the reset lever,
## or the site left alone. Not once solved. True if it was reset.
static func reset(w, id: int) -> bool:
	var s: Dictionary = w.sites.get(id, {})
	if s.is_empty():
		return false
	if bool(s.solved):
		say(w, "[click -- it stays solved]")
		return false
	_generate(w, s)
	reseal(w)
	resets += 1
	w._logic_dirty = true
	w._changed()
	say(w, "[a deep rumble -- the puzzle sets itself back]")
	return true


## RMB on a plate cell of the ground (not a device): a site's own cell may
## do something -- an aqueduct's tile turns. True if it did.
static func use_cell(w, c: Vector3i, how: String) -> bool:
	for id in w.sites:
		var s: Dictionary = w.sites[id]
		if bool(s.solved) or not (PuzzleAqueduct.is_kind(str(s.kind)) or PuzzleStatues.is_kind(str(s.kind))):
			continue
		var lo: Vector3i = s.lo
		var hi: Vector3i = s.hi
		if c.x < lo.x or c.x > hi.x or c.z < lo.z or c.z > hi.z:
			continue
		var used: bool = PuzzleStatues.use_cell(w, s, c, how) if PuzzleStatues.is_kind(str(s.kind)) \
				else PuzzleAqueduct.use_cell(w, s, c, how)
		if used:
			w._logic_dirty = true
			return true
	return false


## The ground changed in plate cells lo..hi (MineWiring.check, every edit):
## the sites it touches check again; a shape site's builder has played it.
static func ground_changed(w, lo: Vector3i, hi: Vector3i) -> void:
	for id in w.sites:
		var s: Dictionary = w.sites[id]
		if bool(s.solved):
			continue
		var a: Vector3i = s.lo
		var b: Vector3i = s.hi
		if lo.x <= b.x and hi.x >= a.x and lo.z <= b.z and hi.z >= a.z and lo.y <= b.y + 3 and hi.y >= a.y - 3:
			s.dirty = true
			if PuzzleShape.is_kind(str(s.kind)) and not _generating:
				s.moved = true


## Is any site waiting to reset itself (played, unsolved), or giving its
## trap signal? Keeps the wiring ticking (MineWiring._live).
static func waiting(w) -> bool:
	for id in w.sites:
		var s: Dictionary = w.sites[id]
		if not bool(s.solved) and bool(s.get("moved", false)):
			return true
		if int(s.get("wrong", 0)) > 0:
			return true
	return false


## Each tick: a played, unsolved site with no player near for AWAY_TICKS
## resets itself. A site whose ground may not be loaded waits for the player
## to come back within LOADED_M.
static func _tend_reset(w, s: Dictionary, player: Vector3) -> void:
	if bool(s.solved) or not bool(s.get("moved", false)):
		return
	var dist := INF
	if player != Vector3.INF:
		var mid := (Vector3(s.lo) + Vector3(s.hi) + Vector3.ONE) * 0.5
		dist = Vector2(mid.x * float(w._stud) - player.x, mid.z * float(w._stud) - player.z).length()
	if dist < AWAY_M:
		s.away = 0
		return
	s.away = int(s.get("away", 0)) + 1
	if int(s.away) >= AWAY_TICKS and (player == Vector3.INF or dist <= LOADED_M):
		reset(w, int(s.id))


## The floor: air cleared over the box, a course of temple stone laid as its
## floor, the floor sealed (`made`).
static func _level(w, s: Dictionary) -> void:
	var lo: Vector3i = s.lo
	var hi: Vector3i = s.hi
	var y0: int = Vector3i(s.solve).y
	var flo := Vector3i(lo.x, y0 - COURSE, lo.z)
	var fhi := Vector3i(hi.x, y0 - 1, hi.z)
	# Sealed before the edits land, so the collapse holds the new floor.
	# (Only the floor: whoever generates seals the whole site when it is laid.)
	s.made = [[flo, fhi]]
	boxes.append([flo, fhi])
	# The floor's course is cleared too, then laid: every floor cell an edit,
	# even where the ground was stone at that height already, so the terrain
	# grows no rocks or tufts on it (ground as generated only; MinePuzzles.md
	# 12). Both land before the world hears of either: it never sees the hole.
	var cleared: Dictionary = w.clear_fn.call(flo, Vector3i(hi.x, y0 + clear_of(str(s.kind)) - 1, hi.z))
	var laid: Dictionary = w.lay_fn.call(flo, fhi, temple_material())
	w._edited(cleared)
	w._edited(laid)
	# The water standing in the cleared box goes too (a lake's, a spill's):
	# one command, the fluid's own worker touching only the wet cells
	# (MinePuzzles.md 21.8). Queued before the kind lays its own water.
	if w.host != null:
		var top := y0 + clear_of(str(s.kind)) - 1
		BrickFluid.drain_box(Vector3i(lo.x, floori(flo.y / float(COURSE)), lo.z),
				Vector3i(hi.x, floori(top / float(COURSE)), hi.z))


## Stone, as the floor's material (the terrain's own stone).
static func temple_material() -> int:
	return BrickTerrain.MAT_STONE


## The site's parts taken away (a new seed; the site removed).
static func _take_parts(w, s: Dictionary) -> void:
	_unsealing = true
	for c in s.devs:
		if w.devices.has(c):
			w.remove_device(c, false)
	# Wires a kind laid (a circuit's): taken too, not dropped.
	for k in (s.get("data", {}) as Dictionary).get("cables", []):
		w.remove_cable(_vi(k), false)
	_unsealing = false
	s.devs = []


## Device `c` laid again at `nc` facing `nf` (a slide, a push, an arrow turned
## round): the same record and puzzle extras, the same place in its site's
## parts. With `glide` its look slides there from where it was. The new cell.
## The caller has checked `nc` is free.
static func relay(w, c: Vector3i, nc: Vector3i, nf: int, glide: bool) -> Vector3i:
	if not w.devices.has(c) or (nc == c and nf == int(w.devices[c].facing)):
		return c
	var d: Dictionary = w.devices[c]
	var keep := {}
	for k in d:
		if k != "node" and k != "facing":
			keep[k] = d[k]
	var was := Vector3.INF
	if is_instance_valid(d.node):
		was = (d.node as Node3D).position
	_unsealing = true
	w.remove_device(c, false)
	var ok: bool = w.place_device(nc, d.item, bool(d.on), true, nf, int(d.setting))
	_unsealing = false
	if not ok:
		return c
	for k in keep:
		w.devices[nc][k] = keep[k]
	var s: Dictionary = w.sites.get(int(keep.get("site", -1)), {})
	if not s.is_empty():
		var i := (s.devs as Array).find(c)
		if i >= 0:
			s.devs[i] = nc
	w._show_device(nc)
	if not w.sites.is_empty():
		reseal(w)
	var node = w.devices[nc].node
	if glide and was != Vector3.INF and is_instance_valid(node) and w.animate and w.is_inside_tree():
		var to: Vector3 = (node as Node3D).position
		(node as Node3D).position = was
		var tw: Tween = (node as Node3D).create_tween()
		tw.tween_property(node, "position", to, GLIDE).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	return nc


## Device `c` laid again as `item` (a circuit's socket changing its gate):
## the same cell, facing and puzzle extras. The new cell.
static func relay_item(w, c: Vector3i, item: StringName) -> Vector3i:
	var d: Dictionary = w.devices[c]
	var keep := {}
	for k in d:
		if not (k in ["node", "item", "out", "prev", "queue", "timer"]):
			keep[k] = d[k]
	_unsealing = true
	w.remove_device(c, false)
	var ok: bool = w.place_device(c, item, false, true, int(keep.facing), int(keep.setting))
	_unsealing = false
	if not ok:
		return c
	for k in keep:
		w.devices[c][k] = keep[k]
	w._show_device(c)
	if not w.sites.is_empty():
		reseal(w)
	w._logic_dirty = true
	return c


## Cell (u across, v forward, dy up) of the site's floor top.
static func at(w, s: Dictionary, u: int, v: int, dy := 0) -> Vector3i:
	var f := int(s.facing)
	return Vector3i(s.start) + SIDES[w.right_of(f)] * u + SIDES[f] * v + Vector3i(0, dy, 0)


static func _put(w, s: Dictionary, c: Vector3i, item: StringName, facing: int, setting := 0, extra := {}) -> bool:
	w.show_after = true   # once, with its extras
	var placed: bool = w.place_device(c, item, false, true, facing, setting)
	w.show_after = false
	if not placed:
		return false
	for k in extra:
		w.devices[c][k] = extra[k]
	w.devices[c]["site"] = int(s.id)
	s.devs.append(c)
	w._show_device(c)
	return true


## A new seed for the site of the solve brick at `c` (creative: the wrench's
## RMB on it), or the same puzzle again. Not once solved.
static func reroll(w, id: int, sd := -1, next_kind := false) -> bool:
	if not w.sites.has(id):
		return false
	var s: Dictionary = w.sites[id]
	if bool(s.solved):
		return false
	if next_kind:
		var was := str(s.kind)
		s.kind = KINDS[(KINDS.find(was) + 1) % KINDS.size()]
		if size_of(was) != size_of(str(s.kind)) or clear_of(was) != clear_of(str(s.kind)):
			# Another size: what the old one stood over its floor is cleared
			# (a room's walls), its pit filled, then the new box.
			_take_parts(w, s)
			PuzzleAqueduct.drain(w, s)
			PuzzleWaterLevels.drain(w, s)   # before its data goes
			_fill(w, s)
			s.data = {}
			var lo: Vector3i = s.lo
			var hi: Vector3i = s.hi
			s.made = []
			reseal(w)
			w._edited(w.clear_fn.call(Vector3i(lo.x, Vector3i(s.solve).y, lo.z), hi))
			_box(w, s)
	s.seed = sd if sd >= 0 else randi() % 100000
	_generate(w, s)
	reseal(w)
	w._logic_dirty = true
	w._changed()
	return true


## The site taken away: its parts gone, its seal lifted. Its floor stays.
static func remove_site(w, id: int) -> void:
	if not w.sites.has(id):
		return
	var s: Dictionary = w.sites[id]
	_take_parts(w, s)
	PuzzleAqueduct.drain(w, s)
	PuzzleWaterLevels.drain(w, s)
	_fill(w, s)
	w.sites.erase(id)
	for c in w.devices:
		if int(w.devices[c].get("bound", -1)) == id:
			w.devices[c].erase("bound")
	reseal(w)
	w._changed()


static func site_of(w, c: Vector3i) -> Dictionary:
	if not w.devices.has(c):
		return {}
	var id := int(w.devices[c].get("site", -1))
	return w.sites.get(id, {})


# --- the tick --------------------------------------------------------------

## Each dirty unsolved site checked; one solved is solved for good (`latch`)
## and its seal lifts. The solve bricks' outputs, and every solved site's
## channel for the links (`w.puzzle_chan`).
static func evaluate(w) -> void:
	if w.sites.is_empty():
		if not (w.puzzle_chan as Dictionary).is_empty():
			w.puzzle_chan = {}
		return
	var opened := false
	var chan := {}
	var bodies = null   # asked once, the first time a plate site wants them
	var player := PuzzleBlocks._player(w) if waiting(w) else Vector3.INF
	var here := PuzzleBlocks._player(w)   # the hints' clock (PuzzleHints)
	for id in w.sites.keys():
		var s: Dictionary = w.sites[id]
		_tend_reset(w, s, player)
		# Its temple asleep (WiringSleep): its parts stand still, so does it.
		var live: bool = not bool(s.solved) and not w.asleep.has(s.solve)
		if live:
			PuzzleHints.tend(w, s, here)
		if live and PuzzleMirrors.is_kind(str(s.kind)):
			PuzzleMirrors.tend(w, s)
		if live and PuzzleWeights.is_kind(str(s.kind)):
			PuzzleWeights.tend(w, s)
		if live and PuzzleCircuits.is_kind(str(s.kind)):
			PuzzleCircuits.tend(w, s)
		if live and PuzzleTiming.is_kind(str(s.kind)):
			PuzzleTiming.tend(w, s)
		if live and PuzzleCompare.is_kind(str(s.kind)):
			PuzzleCompare.tend(w, s)
		if live and PuzzleGears.is_kind(str(s.kind)):
			PuzzleGears.tend(w, s)
		if live and PuzzleKnightRoom.is_kind(str(s.kind)):
			PuzzleKnightRoom.tend(w, s)
		if live and PuzzleCrateJam.is_kind(str(s.kind)):
			PuzzleCrateJam.tend(w, s)
		if live and PuzzleWaterLevels.is_kind(str(s.kind)):
			PuzzleWaterLevels.tend(w, s)
		if live and PuzzlePlates.is_kind(str(s.kind)):
			if bodies == null:
				bodies = w.bodies_fn.call() if w.bodies_fn.is_valid() else []
			PuzzlePlates.tick(w, s, bodies)
		if not bool(s.solved) and bool(s.dirty):
			s.dirty = false
			if check(w, s):
				s.solved = true
				opened = true
				if PuzzlePlates.is_kind(str(s.kind)):
					PuzzlePlates.on_solved(w, s)
				PuzzleAqueduct.on_solved(w, s)   # a wheel aqueduct's sluice
				say(w, "[a heavy click -- the seal opens]")
		if bool(s.solved):
			chan[int(s.channel)] = 15
		if int(s.get("wrong", 0)) > 0:
			s.wrong = int(s.wrong) - 1
			if s.has("trap"):
				chan[int(s.trap)] = 15
	w.puzzle_chan = chan
	for c in w.awake:
		var d: Dictionary = w.devices[c]
		if d.item != &"solve_brick":
			continue
		var s2: Dictionary = w.sites.get(int(d.get("site", -1)), {})
		var out := 15 if not s2.is_empty() and bool(s2.solved) else 0
		if out != int(d.out):
			d.out = out
			w._show_device(c)
			w._logic_dirty = true
		if not s2.is_empty() and fixed_channel(s2):
			# A temple's or dungeon's: its channel is the door's, never the
			# brick's setting. One retuned before that was so (RMB on the
			# solve brick: the door never opened, the user 2026-12-22) gets
			# its channel back from the receiver it was bound to.
			if not s2.has("chan_ok"):
				s2["chan_ok"] = true
				if _mend_channel(w, s2):
					opened = true
			if int(d.setting) != int(s2.channel):
				d.setting = int(s2.channel)
				w._show_device(c)
		elif not s2.is_empty() and int(s2.channel) != int(d.setting):
			s2.channel = int(d.setting)
			opened = true   # the receivers sealed with it change
	if opened:
		reseal(w)
		w._changed()


## A site the world laid (a temple's hall, a dungeon's vault): what it opens
## was laid on its channel, so the channel is fixed.
static func fixed_channel(s: Dictionary) -> bool:
	return s.has("temple") or s.has("guard")


## A fixed site whose channel was changed (before fixed_channel): back to the
## channel of the receiver first bound to it. True if it changed.
static func _mend_channel(w, s: Dictionary) -> bool:
	var id := int(s.id)
	var now := int(s.channel)
	var was := -1
	for c in w.devices:
		var d: Dictionary = w.devices[c]
		if d.item == &"wire_receiver" and int(d.get("bound", -1)) == id \
				and int(d.setting) != now and int(d.setting) != int(s.get("trap", -1)):
			was = int(d.setting)
			break
	if was < 0:
		return false
	# Receivers bound only because they were on the wrong channel go free.
	for c in w.devices:
		var d: Dictionary = w.devices[c]
		if int(d.get("bound", -1)) == id and d.item == &"wire_receiver" and int(d.setting) == now:
			d.erase("bound")
	s.channel = was
	return true


## Is the site solved now?
static func check(w, s: Dictionary) -> bool:
	match str(s.kind):
		"combination":
			return _check_combination(w, s)
		"sliding":
			return PuzzleSlide.check(w, s)
		"aqueduct", "lava_aqueduct", "wheel_aqueduct":
			return PuzzleAqueduct.check(w, s)
		"shape":
			return PuzzleShape.check(w, s)
		"knight", "queens", "point":
			return PuzzleStatues.check(w, s)
		"mirrors":
			return PuzzleMirrors.check(w, s)
		"weights":
			return PuzzleWeights.check(w, s)
		"circuit_read", "circuit_fix":
			return PuzzleCircuits.check(w, s)
		"timing_run", "timing_pulse":
			return PuzzleTiming.check(w, s)
		"weigh_compare":
			return PuzzleCompare.check(w, s)
		"gear_lock":
			return PuzzleGears.check(w, s)
		"sokoban":
			return PuzzleSokoban.check(w, s)
		"knight_room":
			return PuzzleKnightRoom.check(w, s)
		"crate_jam":
			return PuzzleCrateJam.check(w, s)
		"water_levels":
			return PuzzleWaterLevels.check(w, s)
		"stones":
			return PuzzleStones.check(w, s)
		"rolling_ball":
			return PuzzleRoll.check(w, s)
	if PuzzlePlates.is_kind(str(s.kind)):
		return PuzzlePlates.check(w, s)
	return false


## A wrong move at site `s` (a plate out of order, a tile that gives way, the
## knight back to its start, the timer at 0, pulses that missed): its trap
## channel on for WRONG_TICKS.
static func wrong(w, s: Dictionary) -> void:
	if s.is_empty() or bool(s.get("solved", false)):
		return
	wrongs += 1
	s["wrongs"] = int(s.get("wrongs", 0)) + 1
	s["wrong"] = WRONG_TICKS
	w._logic_dirty = true


## A part of a site was used: its site checks again next tick.
static func touched(w, c: Vector3i) -> void:
	var s := site_of(w, c)
	if not s.is_empty():
		s.dirty = true
		s.moved = true


# --- use, look, readout -----------------------------------------------------

## RMB on a puzzle part: "use", "use2" (shift), "turn" (the wrench).
static func use(w, c: Vector3i, d: Dictionary, how: String) -> bool:
	if PuzzleSlide.is_piece(d.item):
		var moved := PuzzleSlide.use(w, c, d, how)
		if moved:
			w._logic_dirty = true
		return moved
	if PuzzleCrateJam.is_crate(d.item):
		var pushed := PuzzleCrateJam.use(w, c, d, how)
		if pushed:
			w._logic_dirty = true
		return pushed
	match d.item:
		&"push_block":
			return PuzzleBlocks.use(w, c, d, how)
		&"sokoban_crate":
			return PuzzleSokoban.use(w, c, d, how)
		&"statue":
			return PuzzleStatues.use(w, c, d, how)
		&"jug":
			return PuzzleWeights.use(w, c, d, how)
		&"note_brick", &"knight_tile", &"water_gauge":
			return false
		&"sluice_wheel":
			return PuzzleWaterLevels.use(w, c, d, how)
		&"stone_plinth":
			return PuzzleStones.use(w, c, d, how)
		&"roll_ball":
			return PuzzleRoll.use(w, c, d, how)
		&"hint_stone":
			return PuzzleHints.use(w, c, d, how)
		&"reset_lever":
			if how == "turn":
				return false
			var site := site_of(w, c)
			if site.is_empty():
				say(w, "[click -- it resets no puzzle]")
				return true
			reset(w, int(site.id))
			return true
		&"dial":
			if how == "turn":
				return false
			d.setting = posmod(int(d.setting) + (-1 if how == "use2" else 1), 10)
			var sym := int(d.get("sym", -1))
			say(w, "[click] %s%s" % ["%s dial: " % symbol_name(sym) if sym >= 0 else "dial: ", int(d.setting)])
			touched(w, c)
			w._show_device(c)
			return true
		&"clue_tile":
			if how == "turn":
				return false
			var text := str(d.get("text", ""))
			if text == "":
				# A builder's own tablet: RMB steps its symbol.
				d.sym = posmod(int(d.get("sym", -1)) + 1, SYMBOLS.size())
				w._show_device(c)
				say(w, "[tablet] %s" % symbol_name(int(d.sym)))
			else:
				say(w, "[tablet] %s" % text.replace("\n", " "))
			return true
		&"solve_brick":
			if how == "turn":
				# The wrench: the next kind of puzzle here, new (a builder's tool).
				return reroll(w, int(d.get("site", -1)), -1, true)
			if fixed_channel(site_of(w, c)):
				say(w, "[it will not turn -- its channel is the door's; solve the puzzle and it opens]")
				return false
			@warning_ignore("integer_division")
			var a := int(d.setting) / 8
			var b := posmod(int(d.setting), 8)
			if how == "use2":
				b = (b + 1) % 8
			else:
				a = (a + 1) % 8
			d.setting = a * 8 + b
			w._show_device(c)
			return true
	return false


## The look: built once (`build`), then set to the state (`show`).
static func build(w, root: Node3D, item: StringName, box: AABB, facing: int) -> void:
	if item == &"puzzle_plate":
		PuzzlePlates.build(w, root, box)   # walked on: no collider, as a pressure tile
		return
	if item == PuzzleStones.ITEM:
		PuzzleStones.build(w, root, box)   # its collider only as tall as the plinth
		return
	if item == PuzzleRoll.ITEM:
		PuzzleRoll.build(w, root, box)   # a ball's
		return
	var stud: float = w._stud
	var plate: float = w._plate
	var body := StaticBody3D.new()
	body.collision_layer = Layers.WORLD
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = box.size
	shape.shape = bs
	shape.position = Vector3(0, box.size.y * 0.5, 0)
	body.add_child(shape)
	root.add_child(body)
	var turn := Node3D.new()
	turn.name = "Turn"
	turn.rotation.y = [0.0, PI, -PI * 0.5, PI * 0.5][clampi(facing, 0, 3)]
	root.add_child(turn)
	if PuzzleSlide.is_piece(item):
		PuzzleSlide.build(w, turn, item)
		return
	if PuzzleCrateJam.is_crate(item):
		PuzzleCrateJam.build(w, turn, item)
		return
	if PuzzleWaterLevels.is_part(item):
		PuzzleWaterLevels.build(w, root, turn, item, box)
		return
	match item:
		&"push_block":
			PuzzleBlocks.build(w, root, box)
		&"sokoban_crate":
			PuzzleBlocks.build(w, root, box, PuzzleSokoban.COLOUR)
		&"statue":
			PuzzleStatues.build(w, root, turn, box)
		&"jug":
			PuzzleWeights.build(w, root, item, box)
		&"note_brick":
			PuzzleNote.build(w, root, box)
		&"hint_stone":
			# A stone post, a gold "?" on both faces, a gem on top lit while a
			# hint is ready.
			w._add_box(root, Vector3(stud * 0.7, plate * 5.0, stud * 0.7), Vector3(0, plate * 2.5, 0), w._mat(TEMPLE.darkened(0.1), 0.75))
			var gem_mat: StandardMaterial3D = w._mat(Color(1.0, 0.85, 0.4), 0.2)
			gem_mat.emission_enabled = true
			gem_mat.emission = gem_mat.albedo_color
			gem_mat.emission_energy_multiplier = 0.0
			var gem: MeshInstance3D = w._add_box(root, Vector3(stud * 0.4, stud * 0.4, stud * 0.4), Vector3(0, plate * 5.0 + stud * 0.25, 0), gem_mat)
			gem.rotation = Vector3(PI * 0.25, PI * 0.25, 0)
			gem.name = "Glow"
			for side in [1.0, -1.0]:
				var q := Label3D.new()
				q.text = "?\nHINT"
				q.font_size = 44
				q.pixel_size = 0.003
				q.outline_size = 6
				q.modulate = GOLD
				q.position = Vector3(stud * 0.36 * side, plate * 3.0, 0)
				q.rotation.y = PI * 0.5 * side
				turn.add_child(q)
		&"reset_lever":
			# A stone post, a red-knobbed handle leaning back, RESET cut in.
			w._add_box(root, Vector3(stud * 0.6, plate * 2.2, stud * 0.6), Vector3(0, plate * 1.1, 0), w._mat(TEMPLE, 0.75))
			var arm := Node3D.new()
			arm.position = Vector3(0, plate * 2.2, 0)
			arm.rotation.z = 0.5
			turn.add_child(arm)
			w._add_box(arm, Vector3(stud * 0.12, plate * 2.0, stud * 0.12), Vector3(0, plate * 1.0, 0), w._mat(Color(0.3, 0.3, 0.32), 0.5))
			w._add_box(arm, Vector3(stud * 0.3, stud * 0.3, stud * 0.3), Vector3(0, plate * 2.0, 0), w._mat(Color(0.8, 0.15, 0.1), 0.4))
			for side in [1.0, -1.0]:   # on both faces: read from the site and from behind
				var lab := Label3D.new()
				lab.text = "RESET"
				lab.font_size = 40
				lab.pixel_size = 0.003
				lab.outline_size = 6
				lab.modulate = Color(0.96, 0.93, 0.82)
				lab.position = Vector3(stud * 0.31 * side, plate * 1.2, 0)
				lab.rotation.y = PI * 0.5 * side
				turn.add_child(lab)
		&"solve_brick":
			w._add_box(root, Vector3(box.size.x * 0.97, plate * 2.9, box.size.z * 0.97), Vector3(0, plate * 1.45, 0),
					w._mat(GOLD, 0.3))
			w._add_box(root, Vector3(box.size.x * 0.99, plate * 0.5, box.size.z * 0.99), Vector3(0, plate * 1.1, 0),
					w._mat(Color(0.15, 0.12, 0.08), 0.6))
			var glow: StandardMaterial3D = w._mat(Color(1.0, 0.85, 0.4), 0.2)
			glow.emission_enabled = true
			glow.emission = glow.albedo_color
			glow.emission_energy_multiplier = 0.0
			var seal: MeshInstance3D = w._add_box(root, Vector3(stud * 0.8, plate * 0.4, stud * 0.8),
					Vector3(0, plate * 3.1, 0), glow)
			seal.name = "Glow"
			for i in 2:
				var cyl := CylinderMesh.new()
				cyl.top_radius = stud * 0.13
				cyl.bottom_radius = stud * 0.13
				cyl.height = plate * (1.6 if i == 0 else 1.1)
				var ant := MeshInstance3D.new()
				ant.name = "Ant%d" % i
				ant.mesh = cyl
				ant.material_override = w._mat(WiringLinks.COLOURS[0], 0.4)
				ant.position = Vector3((i - 0.5) * stud * 1.1, plate * 2.9 + cyl.height * 0.5, -stud * 0.6)
				root.add_child(ant)
		&"dial":
			w._add_box(root, Vector3(stud * 0.94, plate * 2.9, stud * 0.94), Vector3(0, plate * 1.45, 0), w._mat(TEMPLE, 0.7))
			var lab := Label3D.new()
			lab.name = "Number"
			lab.font_size = 64
			lab.pixel_size = 0.004
			lab.outline_size = 8
			lab.modulate = Color(0.98, 0.95, 0.85)
			lab.position = Vector3(stud * 0.48, plate * 1.5, 0)
			lab.rotation.y = PI * 0.5
			turn.add_child(lab)
			var sym := Node3D.new()
			sym.name = "Symbol"
			sym.position = Vector3(0, plate * 2.9, 0)
			turn.add_child(sym)
		&"clue_tile":
			w._add_box(turn, Vector3(stud * 0.5, box.size.y * 0.97, stud * 1.9), Vector3(-stud * 0.2, box.size.y * 0.485, 0),
					w._mat(TEMPLE.darkened(0.15), 0.8))
			var t := Label3D.new()
			t.name = "Text"
			t.font_size = 28
			t.pixel_size = 0.0016
			t.outline_size = 6
			t.modulate = Color(0.96, 0.93, 0.82)
			t.position = Vector3(stud * 0.07, box.size.y * 0.55, 0)
			t.rotation.y = PI * 0.5
			turn.add_child(t)
			var sym2 := Node3D.new()
			sym2.name = "Symbol"
			sym2.position = Vector3(-stud * 0.2, box.size.y * 0.97, 0)
			turn.add_child(sym2)


static func show(w, d: Dictionary, node: Node3D) -> void:
	if PuzzleSlide.is_piece(d.item):
		PuzzleSlide.show(w, d, node)
		return
	if PuzzleCrateJam.is_crate(d.item):
		PuzzleCrateJam.show(w, d, node)
		return
	if PuzzleWaterLevels.is_part(d.item):
		PuzzleWaterLevels.show(w, d, node)
		return
	if d.item == &"statue":
		PuzzleStatues.show(w, d, node)
		return
	if d.item == &"jug":
		PuzzleWeights.show(w, d, node)
		return
	if d.item == &"note_brick":
		PuzzleNote.show(w, d, node)
		return
	if d.item == PuzzleStones.ITEM:
		PuzzleStones.show(w, d, node)
		return
	match d.item:
		&"hint_stone":
			var hg := node.get_node_or_null("Glow") as MeshInstance3D
			if hg != null:
				w.set_glow(hg, 3.0 if bool(d.get("lit", false)) else 0.0)
		&"puzzle_plate":
			PuzzlePlates.show(w, d, node)
		&"solve_brick":
			@warning_ignore("integer_division")
			var a := clampi(int(d.setting) / 8, 0, 7)
			var b := posmod(int(d.setting), 8)
			for i in 2:
				var ant := node.get_node_or_null("Ant%d" % i) as MeshInstance3D
				if ant != null:
					w.set_colour(ant, WiringLinks.COLOURS[a if i == 0 else b])
			var g := node.get_node_or_null("Glow") as MeshInstance3D
			if g != null:
				w.set_glow(g, 4.0 if int(d.out) > 0 else 0.0)
		&"dial":
			var lab := node.get_node_or_null("Turn/Number") as Label3D
			if lab != null:
				lab.text = str(int(d.setting))
			_show_symbol(w, node.get_node_or_null("Turn/Symbol") as Node3D, int(d.get("sym", -1)))
		&"clue_tile":
			var t := node.get_node_or_null("Turn/Text") as Label3D
			if t != null:
				# A mural (a shape puzzle's) shows its picture; RMB reads the text.
				t.text = "" if d.has("shape") else str(d.get("text", ""))
			if d.has("shape"):
				PuzzleShape.draw(w, d, node)
			_show_symbol(w, node.get_node_or_null("Turn/Symbol") as Node3D, int(d.get("sym", -1)))


## A symbol's shape in its colour on top of a part (none: -1).
static func _show_symbol(w, node: Node3D, sym: int) -> void:
	if node == null:
		return
	if int(node.get_meta("sym", -2)) == sym:
		return
	node.set_meta("sym", sym)
	for ch in node.get_children():
		ch.queue_free()
	if sym < 0:
		return
	var e: Dictionary = SYMBOLS[posmod(sym, SYMBOLS.size())]
	var stud: float = w._stud
	var mat: StandardMaterial3D = w._mat(e.colour, 0.4)
	var h := stud * 0.12
	match str(e.shape):
		"circle", "triangle", "hexagon":
			var cyl := CylinderMesh.new()
			cyl.top_radius = stud * 0.3
			cyl.bottom_radius = stud * 0.3
			cyl.height = h
			cyl.radial_segments = {"circle": 24, "triangle": 3, "hexagon": 6}[str(e.shape)]
			var mi := MeshInstance3D.new()
			mi.mesh = cyl
			mi.material_override = mat
			mi.position.y = h * 0.5
			node.add_child(mi)
		"square":
			w._add_box(node, Vector3(stud * 0.5, h, stud * 0.5), Vector3(0, h * 0.5, 0), mat)
		"diamond":
			var dm: MeshInstance3D = w._add_box(node, Vector3(stud * 0.42, h, stud * 0.42), Vector3(0, h * 0.5, 0), mat)
			dm.rotation.y = PI * 0.25
		"cross":
			w._add_box(node, Vector3(stud * 0.6, h, stud * 0.18), Vector3(0, h * 0.5, 0), mat)
			w._add_box(node, Vector3(stud * 0.18, h, stud * 0.6), Vector3(0, h * 0.5, 0), mat)


static func readout(w, c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	match d.item:
		&"solve_brick":
			out.append("channel %s (RMB first, shift+RMB second)" % WiringLinks.channel_name(int(d.setting)))
			var s := site_of(w, c)
			if s.is_empty():
				out.append("no puzzle")
			else:
				out.append("%s, seed %d: %s" % [str(s.kind), int(s.seed), "SOLVED" if bool(s.solved) else "sealed"])
				out.append("answer %s (wrench RMB: a new puzzle)" % str(solution(w, s)))
		&"dial":
			out.append("shows %d (RMB +1, shift+RMB -1)" % int(d.setting))
		&"clue_tile":
			out.append(str(d.get("text", "")).replace("\n", " "))
		&"puzzle_plate":
			out.append("lit" if bool(d.get("lit", false)) else "dark")
			if d.has("sym"):
				out.append(symbol_name(int(d.sym)))
			if d.has("num"):
				out.append("weighs %d" % int(d.num))
		&"push_block":
			out.append_array(PuzzleBlocks.readout())
		&"sokoban_crate":
			out.append_array(PuzzleSokoban.readout(site_of(w, c)))
		&"knight_tile":
			out.append_array(PuzzleKnightRoom.readout(w, c, d))
		&"jam_crate", &"jam_crate_long":
			out.append_array(PuzzleCrateJam.readout(site_of(w, c)))
		&"sluice_wheel", &"water_gauge":
			out.append_array(PuzzleWaterLevels.readout(w, c, d))
		&"statue":
			out.append_array(PuzzleStatues.readout(d))
		&"jug":
			out.append_array(PuzzleWeights.readout(d))
		&"note_brick":
			out.append_array(PuzzleNote.readout(d))
		&"reset_lever":
			out.append("RMB: its puzzle laid again as it started (free; not once solved)")
			var rs := site_of(w, c)
			if not rs.is_empty() and bool(rs.get("moved", false)) and not bool(rs.solved):
				@warning_ignore("integer_division")
				out.append("resets itself after %d s with no one near" % (AWAY_TICKS / 10))
		&"slide_piece", &"slide_piece_long", &"slide_key":
			out.append_array(PuzzleSlide.readout(site_of(w, c), d))
		&"stone_plinth":
			out.append_array(PuzzleStones.readout(w, c, d))
		&"roll_ball":
			out.append_array(PuzzleRoll.readout(w, c))
		&"hint_stone":
			var hs := site_of(w, c)
			if hs.is_empty() or bool(hs.solved):
				out.append("quiet: its puzzle is solved")
			else:
				out.append("RMB: hint %d -- %s" % [int(PuzzleHints.state(hs).n) + 1,
						"ready" if PuzzleHints.ready(hs) else "in about %d s near the puzzle" % PuzzleHints.wait_left(hs)])
				out.append("1 how it works, 2 a tip, then the next step marked%s" % (
						" (each step costs the temple's chest a stack)" if hs.has("temple") else ""))
	if is_bound(w, c):
		out.append("opened by its puzzle only")
	if device_sealed(w, c):
		out.append("sealed")
	return out


## The answer, for the wrench and the probes.
static func solution(_w, s: Dictionary) -> Array:
	match str(s.kind):
		"combination":
			return (s.data.get("code", []) as Array).duplicate()
		"sliding":
			return PuzzleSlide.solution(s)
		"aqueduct", "lava_aqueduct", "wheel_aqueduct":
			return PuzzleAqueduct.solution(s)
		"shape":
			return PuzzleShape.solution(s)
		"knight", "queens", "point":
			return PuzzleStatues.solution(_w, s)
		"mirrors":
			return PuzzleMirrors.solution(s)
		"weights":
			return PuzzleWeights.solution(s)
		"circuit_read", "circuit_fix":
			return PuzzleCircuits.solution(s)
		"timing_run", "timing_pulse":
			return PuzzleTiming.solution(s)
		"weigh_compare":
			return PuzzleCompare.solution(s)
		"gear_lock":
			return PuzzleGears.solution(s)
		"sokoban":
			return PuzzleSokoban.solution(s)
		"knight_room":
			return PuzzleKnightRoom.solution(s)
		"crate_jam":
			return PuzzleCrateJam.solution(s)
		"water_levels":
			return PuzzleWaterLevels.solution(s)
		"stones":
			return PuzzleStones.solution(s)
		"rolling_ball":
			return PuzzleRoll.solution(s)
	if PuzzlePlates.is_kind(str(s.kind)):
		return PuzzlePlates.solution(s)
	return []


# --- subtitles -------------------------------------------------------------

## A puzzle's sound as text (2.7). The last line is kept for the probes.
static var last_said := ""


static func say(w, text: String) -> void:
	last_said = text
	if subtitles and w.has_method("say"):
		w.say(text)


# --- the combination lock (Docs/MinePuzzles.md 4.6) -------------------------

## 3-5 dials in a row near the solve brick, facing it, each with its symbol;
## a clue tablet for each dial somewhere in the site. The first clue is a
## number; the others a number, or another dial's number plus or minus a few
## -- always one already given, so the clues solve in some order. The dials
## start wrong.
static func _make_combination(w, s: Dictionary, rng: RandomNumberGenerator) -> void:
	var n := clampi(3 + int(s.difficulty), 3, 5)
	var syms := range(SYMBOLS.size())
	_shuffle(syms, rng)
	syms = syms.slice(0, n)
	var code: Array = []
	for i in n:
		code.append(rng.randi_range(0, 9))
	var f := int(s.facing)
	var back := SIDES.find(-SIDES[f])
	# The dials: a row across, 4 studs in.
	@warning_ignore("integer_division")
	var u0 := SIZE / 2 - (n - 1) * 3 / 2
	for i in n:
		var start := posmod(int(code[i]) + rng.randi_range(1, 9), 10)
		_put(w, s, at(w, s, u0 + i * 3, 4), &"dial", back, start, {"sym": int(syms[i])})
	# The clues: the order they can be worked out in; each after the first
	# may lean on one before it.
	var order := range(n)
	_shuffle(order, rng)
	var texts := {}
	for k in n:
		var i: int = order[k]
		var name := symbol_name(int(syms[i]))
		if k > 0 and rng.randf() < 0.35 * float(int(s.difficulty)):
			var j: int = order[rng.randi_range(0, k - 1)]
			var diff := int(code[i]) - int(code[j])
			if diff != 0:
				# Said in words: "= WHITE CROSS - 3" was read as 3 taken
				# off the cross's own dial (the user, 2026-12-22).
				texts[i] = "%s\nis %d %s\nthan %s" % [name, absi(diff), "MORE" if diff > 0 else "LESS",
						symbol_name(int(syms[j]))]
				continue
		texts[i] = "%s\n= %d" % [name, int(code[i])]
	# Their places: on a grid of spots in the far part of the site, shuffled.
	var spots: Array = []
	for v in range(8, SIZE - 3, 4):
		for u in range(1, SIZE - 3, 4):
			spots.append(Vector2i(u, v))
	_shuffle(spots, rng)
	var put := 0
	for p in spots:
		if put >= n:
			break
		var face := rng.randi_range(0, 3)
		if _put(w, s, at(w, s, p.x, p.y), &"clue_tile", face, 0,
				{"text": texts[put], "sym": int(syms[put])}):
			put += 1
	s.data = {"code": code, "syms": syms}


static func _check_combination(w, s: Dictionary) -> bool:
	var code: Array = s.data.get("code", [])
	var i := 0
	for c in s.devs:
		if not w.devices.has(c) or w.devices[c].item != &"dial":
			continue
		if i >= code.size() or int(w.devices[c].setting) != int(code[i]):
			return false
		i += 1
	return i == code.size() and i > 0


static func _shuffle(a: Array, rng: RandomNumberGenerator) -> void:
	for i in range(a.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var t = a[i]
		a[i] = a[j]
		a[j] = t


static func _min(a: Vector3i, b: Vector3i) -> Vector3i:
	return Vector3i(mini(a.x, b.x), mini(a.y, b.y), mini(a.z, b.z))


static func _max(a: Vector3i, b: Vector3i) -> Vector3i:
	return Vector3i(maxi(a.x, b.x), maxi(a.y, b.y), maxi(a.z, b.z))


# --- the locked chest ------------------------------------------------------

## Is a PUZZLE's power touching the box lo..hi (plate cells)? A solved solve
## brick, or a part bound to a solved site (a receiver on its channel), beside
## it. A player's lever, wire or transmitter never counts (2.8).
static func powered_beside(w, lo: Vector3i, hi: Vector3i) -> bool:
	for x in range(lo.x - 1, hi.x + 2):
		for z in range(lo.z - 1, hi.z + 2):
			var edge_x := x < lo.x or x > hi.x
			var edge_z := z < lo.z or z > hi.z
			if edge_x == edge_z:
				continue   # inside, or a corner
			var dir := Vector3i(signi(x - clampi(x, lo.x, hi.x)), 0, signi(z - clampi(z, lo.z, hi.z)))
			for y in range(lo.y, hi.y + 1):
				var n = w._device_at(Vector3i(x, y, z))
				if n == null or not w.devices.has(n):
					continue
				var e: Dictionary = w.devices[n]
				if (e.item == &"solve_brick" or e.has("bound")) and int(w.output_toward(n, -dir)) > 0:
					return true
	return false


# --- saving ----------------------------------------------------------------

static func to_save(w) -> Array:
	var out := []
	for id in w.sites:
		var s: Dictionary = w.sites[id]
		var made := []
		for b in s.made:
			made.append([_v(b[0]), _v(b[1])])
		var devs := []
		for c in s.devs:
			devs.append(_v(c))
		out.append({"id": int(id), "kind": str(s.kind), "seed": int(s.seed), "difficulty": int(s.difficulty),
				"facing": int(s.facing), "start": _v(s.start), "lo": _v(s.lo), "hi": _v(s.hi),
				"solve": _v(s.solve), "solved": bool(s.solved), "latch": bool(s.latch), "made": made,
				"devs": devs, "channel": int(s.channel), "data": s.data.duplicate(true),
				"moved": bool(s.get("moved", false))})
		for k in ["trap", "temple", "hall", "wrongs"]:
			if s.has(k):
				out[-1][k] = int(s[k])
		if s.has("guard"):
			out[-1]["guard"] = (s.guard as Array).map(func(b): return [_v(b[0]), _v(b[1])])
		if s.has("hint"):
			out[-1]["hint"] = {"n": int(s.hint.n), "t": int(s.hint.t), "w": int(s.hint.w)}
	return out


## The sites as saved. Their parts come back as devices (MineWiring.restore).
static func restore(w, saved) -> void:
	w.sites.clear()
	if saved is Array:
		for e in saved:
			if not (e is Dictionary):
				continue
			var made := []
			for b in e.get("made", []):
				made.append([_vi(b[0]), _vi(b[1])])
			var devs := []
			for c in e.get("devs", []):
				devs.append(_vi(c))
			var id := int(e.get("id", 0))
			w.sites[id] = {"id": id, "kind": str(e.get("kind", "combination")), "seed": int(e.get("seed", 0)),
					"difficulty": int(e.get("difficulty", 1)), "facing": int(e.get("facing", 0)),
					"start": _vi(e.get("start", [0, 0, 0])), "lo": _vi(e.get("lo", [0, 0, 0])),
					"hi": _vi(e.get("hi", [0, 0, 0])), "solve": _vi(e.get("solve", [0, 0, 0])),
					"solved": bool(e.get("solved", false)), "latch": bool(e.get("latch", true)),
					"made": made, "devs": devs, "channel": int(e.get("channel", 0)),
					"data": _ints(e.get("data", {})) if e.get("data", {}) is Dictionary else {}, "dirty": true,
					"moved": bool(e.get("moved", false)), "away": 0}
			for k in ["trap", "temple", "hall", "wrongs"]:
				if e.has(k):
					w.sites[id][k] = int(e[k])
			if e.get("guard", null) is Array:
				w.sites[id]["guard"] = (e.guard as Array).map(func(b): return [_vi(b[0]), _vi(b[1])])
			if e.get("hint", null) is Dictionary:
				w.sites[id]["hint"] = _ints(e.hint)
	reseal(w)


static func save_extra(d: Dictionary, e: Dictionary) -> void:
	for k in ["site", "sym", "text", "bound", "gx", "gy", "lit", "piece", "tint", "blk", "num", "shape", "n", "k", "at", "fixed",
			"decoy", "stuff", "parts", "slot", "crate", "secs", "held", "w", "stack", "goal", "lifted"]:
		if d.has(k):
			e[k] = d[k]


static func restore_extra(w, c: Vector3i, d: Dictionary, e: Dictionary) -> void:
	if e.has("site"):
		d["site"] = int(e.site)
	if e.has("sym"):
		d["sym"] = int(e.sym)
	if e.has("text"):
		d["text"] = str(e.text)
	if e.has("bound"):
		d["bound"] = int(e.bound)
	for k in ["gx", "gy", "tint", "blk", "num", "n", "parts", "crate", "secs", "w"]:
		if e.has(k):
			d[k] = int(e[k])
	if e.has("shape"):
		d["shape"] = _ints(e.shape)
	if e.has("k"):
		d["k"] = int(e.k)
	if e.has("at"):
		d["at"] = _ints(e.at)
	if e.has("fixed"):
		d["fixed"] = bool(e.fixed)
	if e.has("stuff"):
		d["stuff"] = str(e.stuff)
	if e.has("slot"):
		d["slot"] = bool(e.slot)
	if e.has("held"):
		d["held"] = bool(e.held)
	if e.has("piece"):
		# A sliding piece's number, or a statue's kind of piece.
		@warning_ignore("incompatible_ternary")
		d["piece"] = str(e.piece) if e.piece is String else int(e.piece)
	if e.has("lit"):
		d["lit"] = bool(e.lit)
	if e.has("stack"):
		d["stack"] = _ints(e.stack)
	for k in ["goal", "lifted"]:
		if e.has(k):
			d[k] = bool(e[k])
	if is_part(d.item):
		w._show_device(c)


## A kind's data as saved: JSON gives whole numbers back as floats.
static func _ints(v):
	if v is float and is_equal_approx(v, roundf(v)):
		return int(v)
	if v is Array:
		return (v as Array).map(func(x): return _ints(x))
	if v is Dictionary:
		var out := {}
		for k in v:
			out[k] = _ints(v[k])
		return out
	return v


static func _v(c: Vector3i) -> Array:
	return [c.x, c.y, c.z]


static func _vi(a) -> Vector3i:
	if a is Array and a.size() >= 3:
		return Vector3i(int(a[0]), int(a[1]), int(a[2]))
	return Vector3i.ZERO
