class_name PuzzleTemple
extends RefCounted
## TEMPLES (Docs/MinePuzzles.md 5, 21.11; step 10; the user, 2026-12-18:
## both -- a shrine on the surface, its rooms underground; a wrong answer
## only a wiring signal for now, for traps later).
##
##   shrine      a stone portico on the surface (10 x 6 studs inside, a
##               doorway 4 wide at its front), its floor on the highest ground
##               under it, stone laid down to the lowest.
##   stair       4 studs wide, a course down every 2 studs, DEPTH courses (5 m),
##               roofed and walled in temple stone, out of the shrine's back.
##   halls       2-4 in a row along the stair's line, underground (the stair's
##               foot's floor). Each a puzzle site (PuzzleSites.make_site,
##               harder deeper in; one room kind at most, last) with an aisle
##               round it, walls 2 studs, a roof, and in its far wall a DOOR
##               a receiver on the site's channel opens (the dungeon vault's
##               way, MineWiring.md 46.9). Solved, the door opens.
##   chamber     past the last hall: the LOCKED CHEST, a receiver on the last
##               site's channel touching it; the loot is the temple's own
##               table (`roll_loot`, content data/loot/temple_chest.json,
##               21.20), more and better for more halls. Each hint step taken
##               in a hall (PuzzleHints) takes its last stack (`hint_cost`).
##   the seal    each site guards what lies past it (`guard`): the next hall's
##               shell, or the chamber. Nothing past the first unsolved hall
##               can be dug into until it is solved (MinePuzzles.md 2.6).
##   wrong       each site has a TRAP CHANNEL of its own (`trap`): on for a
##               moment when a wrong move is made there (PuzzleSites.wrong).
##               A receiver on it with a lamp stands in each hall's far
##               corner, and the hall's TRAPS fire on it (21.12, the user's
##               "decide on your own", 2026-12-21), harder deeper in:
##               difficulty 0 two SMOKE VENTS (blinding, harmless), 1 two
##               ARROW SHOOTERS, 2 four shooters and an ALARM (it calls the
##               hostile creatures near). Each set in a side wall facing in,
##               a receiver on the trap channel behind it.
##   light       LAMPS in the side walls (four a hall, two in the chamber),
##               each kept lit by a NOT gate behind it in the wall.
##
## Laid a PIECE A CALL (the shrine and the stair, each hall, the chamber),
## never all in one frame, from a queue (`queue`, saved). The world places
## them as it places towns (`tend_world`, MineBuildings.tend_towns): at most
## one in a REGION, by the seed, when the player comes within NEAR.
##
## Coordinates in a temple: (c, k, y): c studs to the right of the line, k
## studs along its facing from the first hall's inside near edge, y plates
## over the halls' floor top (y0). The line runs through the solve bricks'
## first column and the doors' first.
##
## Reaches the world only through `w` (MinePuzzles.md 11).

const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
const COURSE := 3
## Courses from the shrine's floor down to the halls' (a room's 30 plates of air and
## its roof stay under the ground).
const DEPTH := 12
## The stair: studs long (a course every 2), its half-width's columns c -1..2.
const STAIR := DEPTH * 2
## A small hall's air (plates); the door is DOOR_PLATES.
const TALL := 18
const DOOR_PLATES := 14
const WALL := 2
## The shrine's inside: k from -STAIR - 2 - SHRINE_D to -STAIR - 3, c -4..5.
const SHRINE_D := 6
const SHRINE_TALL := 15
## The chamber's inside: 8 x 8 studs.
const CHAMBER := 8
## Kinds a hall may hold: the small sites that lay on a plain floor (no
## water: the aqueducts; not weights, whose well is water too), and the
## rooms that fit (the knight room's pit is its own).
const SMALL := ["combination", "lights_out", "light_once", "order", "simon", "sliding", "hold_down", "sum",
		"shape", "knight", "queens", "point", "mirrors", "circuit_read", "circuit_fix", "sokoban",
		"timing_pulse", "weigh_compare", "gear_lock", "stones", "rolling_ball"]
const ROOMS := ["knight_room", "crate_jam", "timing_run"]
## World placement: studs a side of a region, the share of regions with one,
## how near (studs) the player comes before it is laid. 21.14 (the user could
## not find one): was 1024 / 0.35 / 200 -- one every ~600 m, the nearest to
## the Default world's start 210 m off, seen only from 70 m; now one every
## ~380 m, laid from 112 m (the shrine on the horizon).
const REGION := 768
const CHANCE := 0.5
const NEAR := 320
## Most the shrine's ground may climb (plates) and still be built on.
const SLOPE := 15
## ... and this much more for one the design put there: its map has not every
## little stream and brick edge, and where it says a temple will stand one does.
const SLACK := 6
## Arrows a temple's shooter holds.
const ARROWS := 16

## Regions whose temple is queued or laid (or found to have none).
static var done := {}
## Pieces to lay: {"plan": plan, "piece": i}; and the temples laid so far.
static var queue: Array = []
static var laid := 0
## The stone every temple laid (plate boxes, [lo, hi]): the collapse leaves
## standing what touches it (`holds`; MineWiring.holds). Saved. Without it a
## hall's roof fell in once its seal lifted (the first hall's never had one):
## the user, 2026-12-21, "the roofs of the temples collapse nearly all the
## time" (MinePuzzles.md 21.17).
static var stone: Array = []
## Each temple started: id -> {"chest": its chest's key ("" until laid),
## "halls": n}. Saved. The hints' price (`hint_cost`), the waypoints' hall
## count (`status`).
static var records := {}
const LOOT_FILE := "data/loot/temple_chest.json"
static var _loot := {}
## Probes and gates: ms by step while laying (`prof_on`), MinePuzzles.md 21.13.
static var prof_on := false
static var prof := {}


static func _prof(what: String, t0: int) -> void:
	if prof_on:
		prof[what] = snappedf(float(prof.get(what, 0.0)) + (Time.get_ticks_usec() - t0) / 1000.0, 0.1)
## A probe's or gate's kinds instead of the plan's (each hall in turn).
static var kinds_override: Array = []


# --- the plan --------------------------------------------------------------------

## A temple from its seed, at stud (x, z) on the surface with its shrine's
## floor top at plate `ground`, facing `f`: {seed, at: [x, ground, z], f,
## halls: [{kind, difficulty, seed}], id}.
static func plan(sd: int, x: int, z: int, ground: int, f: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(["temple", sd])
	var n := rng.randi_range(2, 4)
	var halls: Array = []
	var smalls: Array = SMALL.duplicate()
	PuzzleSites._shuffle(smalls, rng)
	var room := rng.randf() < 0.4
	for j in n:
		var kind: String = smalls[j]
		if room and j == n - 1:
			kind = ROOMS[rng.randi_range(0, ROOMS.size() - 1)]
		if not kinds_override.is_empty():
			kind = str(kinds_override[j % kinds_override.size()])
		halls.append({"kind": kind, "difficulty": clampi(floori(3.0 * j / n), 0, 2), "seed": rng.randi_range(0, 99999)})
	return {"seed": sd, "at": [x, ground, z], "f": f, "halls": halls, "id": sd}


static func y0_of(p: Dictionary) -> int:
	return int(p.at[1]) - DEPTH * COURSE


## The hall's side (studs), its air (plates), its inside's length.
static func hall_n(h: Dictionary) -> int:
	return PuzzleSites.size_of(str(h.kind))


static func hall_tall(h: Dictionary) -> int:
	return maxi(TALL, PuzzleSites.clear_of(str(h.kind)))


static func hall_len(h: Dictionary) -> int:
	return hall_n(h) + 6


## The inside's first and last c of hall `h`.
static func hall_c(h: Dictionary) -> Vector2i:
	var n := hall_n(h)
	@warning_ignore("integer_division")
	return Vector2i(-(n / 2 - 1) - 2, n / 2 + 2)


## The first k of hall j's inside (the chamber's: j = halls).
static func hall_k(p: Dictionary, j: int) -> int:
	var k := 0
	for i in j:
		k += hall_len(p.halls[i]) + WALL
	return k


## Plate cell of temple point (c, k, y).
static func cell(p: Dictionary, c: int, k: int, y: int) -> Vector3i:
	var f := int(p.f)
	var fwd: Vector3i = SIDES[f]
	var right: Vector3i = _right(f)
	var o := Vector3i(int(p.at[0]), y0_of(p), int(p.at[2]))
	# The line starts STAIR + SHRINE_D + 4 studs in front of the shrine's
	# middle: `at` is the shrine's doorway.
	var k0 := k + STAIR + 2 + SHRINE_D + WALL
	return o + right * c + fwd * k0 + Vector3i(0, y, 0)


static func _right(f: int) -> Vector3i:
	var fwd: Vector3i = SIDES[f]
	return Vector3i(-fwd.z, 0, fwd.x)


## The world facing of a temple's "right": SIDES index.
static func right_f(p: Dictionary) -> int:
	return SIDES.find(_right(int(p.f)))


## The box of temple points (c0..c1, k0..k1, y0..y1), plate cells, lo..hi.
static func box(p: Dictionary, c0: int, c1: int, k0: int, k1: int, ya: int, yb: int) -> Array:
	var a := cell(p, c0, k0, ya)
	var b := cell(p, c1, k1, yb)
	return [PuzzleSites._min(a, b), PuzzleSites._max(a, b)]


static func _fill(w, p: Dictionary, c0: int, c1: int, k0: int, k1: int, ya: int, yb: int, mat: int) -> void:
	var b := box(p, c0, c1, k0, k1, ya, yb)
	if mat != 0:
		stone.append([b[0], b[1]])
	var t0 := Time.get_ticks_usec()
	var res: Dictionary = w.clear_fn.call(b[0], b[1]) if mat == 0 else w.lay_fn.call(b[0], b[1], mat)
	_prof("fill: the grid", t0)
	t0 = Time.get_ticks_usec()
	w._edited(res)
	_prof("fill: terrain_edited", t0)


## A shell: stone from c0 - WALL .. c1 + WALL, k0 - WALL .. k1 + WALL, a
## course under the floor to a course over `tall`; the inside cleared (and
## dried, a cave's water). Its walls' doorways are cut by the caller.
## Laid a SLAB of SLAB studs along the line a call (`part`): a whole shell
## in one frame cost up to 140 ms where the ground's tiles were cold (the
## gate, 2026-12-21; MinePuzzles.md 21.13). True when the last is laid
## (then dried).
## 3, not 5, since 2026-12-31 (Docs/FrameHunt.md 12); calls come twice as often.
const SLAB := 3


static func _shell(w, p: Dictionary, c0: int, c1: int, k0: int, k1: int, tall: int, part := 0) -> bool:
	var mat := PuzzleSites.temple_material()
	var ka := k0 - WALL + part * SLAB
	var kb := mini(ka + SLAB - 1, k1 + WALL)
	_fill(w, p, c0 - WALL, c1 + WALL, ka, kb, -COURSE, tall + COURSE - 1, mat)
	if maxi(ka, k0) <= mini(kb, k1):
		_fill(w, p, c0, c1, maxi(ka, k0), mini(kb, k1), 0, tall - 1, 0)
	if kb < k1 + WALL:
		return false
	_dry(w, p, c0, c1, k0, k1, 0, tall - 1)
	return true


## The water in a cleared box taken (a cave's, a spring's): one command
## (BrickFluid.drain_box, MinePuzzles.md 21.8).
static func _dry(w, p: Dictionary, c0: int, c1: int, k0: int, k1: int, ya: int, yb: int) -> void:
	if w.host == null:
		return
	var b := box(p, c0, c1, k0, k1, ya, yb)
	var t0 := Time.get_ticks_usec()
	BrickFluid.drain_box(Vector3i(b[0].x, floori(b[0].y / 3.0), b[0].z), Vector3i(b[1].x, floori(b[1].y / 3.0), b[1].z))
	_prof("dry", t0)


# --- laying ------------------------------------------------------------------------

## Queue a temple to be laid a piece a call (`tend`).
static func start(p: Dictionary) -> void:
	if not records.has(int(p.id)):
		records[int(p.id)] = {"chest": "", "halls": (p.halls as Array).size()}
	for i in pieces(p):
		queue.append({"plan": p, "piece": i})


## Two a hall (its shell, then what is in it), the shrine and its stair,
## the chamber's shell and its chest, then each hall's traps and lamps
## (21.12; last, so a queue saved before them keeps its numbers): each
## piece one frame's work.
static func pieces(p: Dictionary) -> int:
	return (p.halls as Array).size() * 3 + 4


## Lay the next queued piece. True if one was laid.
static func tend(w) -> bool:
	if queue.is_empty():
		return false
	var q: Dictionary = queue.pop_front()
	if not lay_piece(w, q.plan, int(q.piece), int(q.get("part", 0))):
		q["part"] = int(q.get("part", 0)) + 1
		queue.push_front(q)   # the next slab next call
	return true


## Lay a whole temple now (probes; the gate uses the queue).
static func lay(w, p: Dictionary) -> void:
	for i in pieces(p):
		var part := 0
		while not lay_piece(w, p, i, part):
			part += 1


## Lay piece i (or its `part`: a shell is laid a slab a call). True when
## the piece is done.
static func lay_piece(w, p: Dictionary, i: int, part := 0) -> bool:
	var n := (p.halls as Array).size()
	var finished := true
	# Parts laid now are lit over the next frames (MineWiring.defer_light).
	var was_defer: bool = w.defer_light
	w.defer_light = true
	if i == 0:
		_lay_shrine(w, p)
	elif i == 1:
		_lay_stair(w, p)
	elif i < 2 + 2 * n:
		var j := (i - 2) >> 1
		if (i - 2) % 2 == 0:
			finished = _hall_shell(w, p, j, part)
		else:
			finished = _lay_hall(w, p, j, part)
	elif i == 2 + 2 * n:
		finished = _chamber_shell(w, p, part)
	elif i == 3 + 2 * n:
		_lay_chamber(w, p)
	else:
		_fit_out(w, p, i - 4 - 2 * n)
	w.defer_light = was_defer
	if finished and i == pieces(p) - 1:
		laid += 1
	return finished


static func _lay_shrine(w, p: Dictionary) -> void:
	var mat := PuzzleSites.temple_material()
	var top := DEPTH * COURSE   # the shrine's floor top over y0
	var ks0 := -STAIR - 2 - SHRINE_D
	var ks1 := -STAIR - 3
	# Foundation: stone from the halls' level up to the shrine's floor (the
	# ground may be lower at one side), then the shrine's walls and roof.
	# Down to the halls' level, not a few courses: where the ground falls away
	# under it a shrine on stilts of nothing is a bridge, and the terrain's
	# collapse takes what is not held (the gate's spot, 2026-12-18).
	_fill(w, p, -4 - WALL, 5 + WALL, ks0 - WALL, ks1, -COURSE, top - 1, mat)
	_fill(w, p, -4 - WALL, 5 + WALL, ks0 - WALL, ks1, top, top + SHRINE_TALL + COURSE - 1, mat)
	_fill(w, p, -4, 5, ks0, ks1, top, top + SHRINE_TALL - 1, 0)
	# Its doorway, 4 wide, and the pillars' look: the front wall's middle open.
	_fill(w, p, -1, 2, ks0 - WALL, ks0 - 1, top, top + 11, 0)
	# Air in front of the doorway (a hill may stand there), and two steps
	# up to it: the floor stands a course over the ground.
	_fill(w, p, -2, 3, ks0 - WALL - 5, ks0 - WALL - 1, top - COURSE, top + 11, 0)
	_fill(w, p, -2, 3, ks0 - WALL - 3, ks0 - WALL - 1, -COURSE, top - 1, mat)
	_fill(w, p, -2, 3, ks0 - WALL - 5, ks0 - WALL - 4, -COURSE, top - COURSE - 1, mat)
	_dry(w, p, -4, 5, ks0, ks1, top, top + SHRINE_TALL - 1)
	# Its back wall (the stair cuts its way through it).
	_fill(w, p, -4 - WALL, 5 + WALL, ks1 + 1, ks1 + WALL, top, top + SHRINE_TALL + COURSE - 1, mat)


## The stair: a course down every 2 studs, out of the shrine's back, cut
## out of one block of stone as wide as the shrine and as high as its roof.
## Laid as thin walls and a roof a course thick it was a bridge over the
## ground's dips, and the terrain's collapse (its stress rules, TerrainCollapse.md)
## took the roof and walls (the gate, 2026-12-18): a block holds.
static func _lay_stair(w, p: Dictionary) -> void:
	var mat := PuzzleSites.temple_material()
	var top := DEPTH * COURSE
	var k_end := -STAIR - 2 + DEPTH * 2 - 1
	_fill(w, p, -4 - WALL, 5 + WALL, -STAIR - 2, k_end, -COURSE, top + SHRINE_TALL + COURSE - 1, mat)
	for s in DEPTH:
		var k0 := -STAIR - 2 + s * 2
		var fl := top - COURSE * (s + 1)   # this step's floor top
		_fill(w, p, -1, 2, k0, k0 + 1, fl, fl + SHRINE_TALL - 1, 0)
		_dry(w, p, -1, 2, k0, k0 + 1, fl, fl + SHRINE_TALL - 1)


static func _hall_shell(w, p: Dictionary, j: int, part := 0) -> bool:
	var h: Dictionary = p.halls[j]
	var cc := hall_c(h)
	var k0 := hall_k(p, j)
	return _shell(w, p, cc.x, cc.y, k0, k0 + hall_len(h) - 1, hall_tall(h), part)


## A knight room's tiles a row and a half a call after the rest. True when done.
const TILES := 12


static func _lay_hall(w, p: Dictionary, j: int, part := 0) -> bool:
	var h: Dictionary = p.halls[j]
	if part > 0:
		var was: Dictionary = w.sites.get(int(h.get("site", -1)), {})
		if was.is_empty():
			return true
		var all := PuzzleKnightRoom.lay_tiles(w, was, (part - 1) * TILES, part * TILES)
		PuzzleSites.reseal(w)
		return all
	var cc := hall_c(h)
	var k0 := hall_k(p, j)
	var k1 := k0 + hall_len(h) - 1
	var f := int(p.f)
	if j == 0:
		# The way in from the stair's foot: 4 wide, through the near wall.
		_fill(w, p, -1, 2, k0 - WALL, k0 - 1, 0, SHRINE_TALL - 1, 0)
	else:
		_door(w, p, k0, int(w.sites.get(int(p.halls[j - 1].get("site", -1)), {}).get("channel", 0)))
	var ch := free_channel(w)
	var sb := cell(p, 0, k0 + 1, 0)
	if not w.place_device(sb, &"solve_brick", false, true, f, ch):
		push_warning("PuzzleTemple: no solve brick at %s" % sb)
		return true
	var t0 := Time.get_ticks_usec()
	PuzzleKnightRoom.spread = true
	var sid: int = PuzzleSites.make_site(w, sb, f, str(h.kind), int(h.seed), int(h.difficulty))
	PuzzleKnightRoom.spread = false
	_prof("site: make_site", t0)
	var s: Dictionary = w.sites[sid]
	s["temple"] = int(p.id)
	s["hall"] = j
	h["site"] = sid
	# The trap channel's receiver and lamp in the far corner (left).
	s["trap"] = free_channel(w, [ch])
	w.place_device(cell(p, cc.x, k1, 0), &"wire_receiver", false, true, f, int(s.trap))
	w.place_device(cell(p, cc.x + 1, k1, 0), &"lamp", false, true, f, 0)
	s["guard"] = [_next_box(p, j)]
	t0 = Time.get_ticks_usec()
	PuzzleSites.reseal(w)
	_prof("site: reseal", t0)
	return str(h.kind) != "knight_room"


## The wall cells cut for devices, one edit for the lot (`_cut_done`):
## an edit each made a hall's piece 70 ms dearer (the gate, 2026-12-21).
static var _cut := {}


static func _cut_done(w) -> void:
	if not _cut.is_empty():
		w._edited(_cut)
	_cut = {}


## Hall j's traps on its trap channel and its lamps (a piece of its own:
## a dozen devices, ~70 ms).
static func _fit_out(w, p: Dictionary, j: int) -> void:
	var h: Dictionary = p.halls[j]
	var s: Dictionary = w.sites.get(int(h.get("site", -1)), {})
	if s.is_empty() or not s.has("trap"):
		return
	var cc := hall_c(h)
	var k0 := hall_k(p, j)
	var k1 := k0 + hall_len(h) - 1
	_traps(w, p, j, cc, k0, k1, int(s.trap))
	@warning_ignore("integer_division")
	_lamps(w, p, cc, [k0 + hall_len(h) / 4, k1 - hall_len(h) / 4])
	_cut_done(w)
	PuzzleSites.reseal(w)


## A device set into the wall at temple point (c, k, y): its cells cut out
## of the stone first (the edit sent by `_cut_done`).
static func _in_wall(w, p: Dictionary, c: int, k: int, y: int, item: StringName, facing: int, setting := 0) -> Vector3i:
	var q := cell(p, c, k, y)
	_cut = w._merge(_cut, w.clear_fn.call(q, q + Vector3i(0, w.plates_of(item) - 1, 0)))
	if not w.place_device(q, item, false, true, facing, setting):
		push_warning("PuzzleTemple: no %s at %s" % [item, q])
	return q


## Hall j's traps on its trap channel `trap` (the header's table): in the
## side walls at a course over the floor, facing in, a receiver behind.
static func _traps(w, p: Dictionary, j: int, cc: Vector2i, k0: int, k1: int, trap: int) -> void:
	var dif := int(p.halls[j].difficulty)
	var item: StringName = &"smoke_vent" if dif == 0 else &"dispenser"
	@warning_ignore("integer_division")
	var mid := (k0 + k1) / 2
	var ks: Array = [mid] if dif < 2 else [k0 + 3, k1 - 3]
	var in_r := right_f(p)
	var in_l := SIDES.find(-_right(int(p.f)))
	for k in ks:
		for side in [[cc.x - 1, cc.x - 2, in_r], [cc.y + 1, cc.y + 2, in_l]]:
			var at := _in_wall(w, p, side[0], k, COURSE, item, side[2])
			_in_wall(w, p, side[1], k, COURSE, &"wire_receiver", side[2], trap)
			if item == &"dispenser" and w.devices.has(at) and w.devices[at].has("slots"):
				w.devices[at].slots[0] = ItemStack.make(&"arrow", ARROWS)
	if dif >= 2:
		# Behind the corner's trap receiver, in the far wall.
		_in_wall(w, p, cc.x, k1 + 1, 0, &"alarm", int(p.f))


## Lamps in both side walls at each k of `ks`, high up, each lit by a NOT
## gate behind it (a NOT gate with nothing at its back is always on).
static func _lamps(w, p: Dictionary, cc: Vector2i, ks: Array) -> void:
	var in_r := right_f(p)
	var in_l := SIDES.find(-_right(int(p.f)))
	for k in ks:
		for side in [[cc.x - 1, cc.x - 2, in_r], [cc.y + 1, cc.y + 2, in_l]]:
			_in_wall(w, p, side[0], k, COURSE * 3, &"lamp", side[2])
			_in_wall(w, p, side[1], k, COURSE * 3, &"not_gate", side[2])


## What site j guards: the next hall's shell, or the chamber's.
static func _next_box(p: Dictionary, j: int) -> Array:
	var n := (p.halls as Array).size()
	if j + 1 < n:
		var h: Dictionary = p.halls[j + 1]
		var cc := hall_c(h)
		var k0 := hall_k(p, j + 1)
		return box(p, cc.x - WALL, cc.y + WALL, k0, k0 + hall_len(h) + WALL - 1, -COURSE, hall_tall(h) + COURSE - 1)
	var kc := hall_k(p, n)
	return box(p, -3 - WALL, 4 + WALL, kc, kc + CHAMBER + WALL - 1, -COURSE, TALL + COURSE - 1)


## The door into the room whose inside starts at k0, in the wall before it
## (the last room's far wall): its gap, the door, and a receiver on
## `ch` (the site before's channel) in a niche beside it, which opens it.
## Laid with the room after the wall, so no shell lays stone over a door.
static func _door(w, p: Dictionary, k0: int, ch: int) -> void:
	_fill(w, p, 0, 1, k0 - WALL, k0 - 1, 0, DOOR_PLATES - 1, 0)
	_fill(w, p, -1, -1, k0 - WALL, k0 - WALL, 0, COURSE - 1, 0)
	w.place_device(cell(p, 0, k0 - WALL, 0), &"door", false, true, int(p.f), 0)
	w.place_device(cell(p, -1, k0 - WALL, 0), &"wire_receiver", false, true, int(p.f), ch)


static func _chamber_shell(w, p: Dictionary, part := 0) -> bool:
	var k0 := hall_k(p, (p.halls as Array).size())
	return _shell(w, p, -3, 4, k0, k0 + CHAMBER - 1, TALL, part)


static func _lay_chamber(w, p: Dictionary) -> void:
	var n := (p.halls as Array).size()
	var k0 := hall_k(p, n)
	var last: Dictionary = w.sites.get(int(p.halls[n - 1].get("site", -1)), {})
	var ch := int(last.get("channel", 0))
	_door(w, p, k0, ch)
	# The chest in the middle (a chest stands on its own 2-stud grid), a
	# receiver on the last site's channel touching it on its door side.
	var c := cell(p, 0, k0 + 3, 0)
	var block := MineChests.block_of(c)
	var lo := Vector3i(block.x * MineChests.STUDS, block.y, block.z * MineChests.STUDS)
	var back: Vector3i = -SIDES[int(p.f)]
	var recv := lo + Vector3i(-1 if back.x < 0 else (MineChests.STUDS if back.x > 0 else 0), 0,
			-1 if back.z < 0 else (MineChests.STUDS if back.z > 0 else 0))
	w.place_device(recv, &"wire_receiver", false, true, int(p.f), ch)
	@warning_ignore("integer_division")
	_lamps(w, p, Vector2i(-3, 4), [k0 + CHAMBER / 2])
	_cut_done(w)
	p["chest"] = ""
	var chests = w._chests() if w.has_method("_chests") else null
	if chests != null:
		var key := MineChests.key_of(block)
		if chests.chests.has(key):
			chests.remove(key)
		if chests.place(block, roll_loot(int(p.seed), n), true, &"locked_chest"):
			p["chest"] = key
			records[int(p.id)] = {"chest": key, "halls": n}
	PuzzleSites.reseal(w)


## The chest's slots for a temple of `halls` halls (temple_chest.json; the
## dungeon vault's table when the file is missing). Same seed, same loot.
static func roll_loot(sd: int, halls: int) -> Array:
	if _loot.is_empty():
		var path := ContentPacks.resolve(LOOT_FILE)
		if path != "":
			var d = JSON.parse_string(FileAccess.get_file_as_string(path))
			if d is Dictionary:
				_loot = d
	if _loot.is_empty():
		return WiringDungeon.roll_loot(sd, halls + 1)
	var slots := Inventory._empty(Inventory.CHEST_SIZE)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(["temple_loot", sd])
	var got: Array = []
	for e in _loot.get("always", []):
		got.append(WiringDungeon._draw(e, rng))
	var pool: Array = (_loot.get("pool", []) as Array).filter(
			func(e): return e is Dictionary and int(e.get("min_halls", 0)) <= halls)
	var sum := 0.0
	for e in pool:
		sum += maxf(float(e.get("weight", 1)), 0.0)
	var roll: Dictionary = _loot.get("rolls", {})
	var n := int(roll.get("base", 3)) + int(roll.get("per_hall", 2)) * halls
	for i in n:
		if sum <= 0.0:
			break
		var x := rng.randf() * sum
		for e in pool:
			x -= maxf(float(e.get("weight", 1)), 0.0)
			if x < 0.0:
				got.append(WiringDungeon._draw(e, rng))
				break
	var at := 0
	for st in got:
		if st == null or at >= slots.size():
			continue
		slots[at] = st
		at += 1
	return slots


## A hint step taken at site `s` (PuzzleHints): in a temple, its chest's last
## stack taken away. The words to add to the hint ("" outside a temple).
static func hint_cost(w, s: Dictionary) -> String:
	if not s.has("temple"):
		return ""
	var r: Dictionary = records.get(int(s.temple), {})
	var chests = w._chests() if w.has_method("_chests") else null
	var key := str(r.get("chest", ""))
	if chests == null or key == "" or not chests.chests.has(key):
		return "(the temple remembers -- its chest will be lighter)" if key == "" else ""
	var slots: Array = chests.slots_of(key)
	for i in range(slots.size() - 1, -1, -1):
		if slots[i] != null:
			slots[i] = null
			if chests.has_method("_changed"):
				chests._changed()
			return "(the temple's chest grows lighter)"
	return "(the temple's chest is empty already)"


## A laid temple's halls: [solved, of] (of 0: not laid, or unknown).
static func status(w, id: int) -> Vector2i:
	var r: Dictionary = records.get(id, {})
	if r.is_empty() or w == null:
		return Vector2i.ZERO
	var solved := 0
	for sid in w.sites:
		var s: Dictionary = w.sites[sid]
		if int(s.get("temple", -1)) == id and bool(s.solved):
			solved += 1
	return Vector2i(solved, int(r.get("halls", 0)))


## A channel no solve brick, transmitter, site (its own or its trap's) uses,
## nor any in `also`.
static func free_channel(w, also := []) -> int:
	var used := {}
	for k in w.devices:
		var e: Dictionary = w.devices[k]
		if e.item == &"wire_transmitter" or e.item == &"solve_brick":
			used[int(e.setting)] = true
	for id in w.sites:
		used[int(w.sites[id].channel)] = true
		if w.sites[id].has("trap"):
			used[int(w.sites[id].trap)] = true
	for a in also:
		used[int(a)] = true
	var ch := 9
	while used.has(ch) and ch < 63:
		ch += 1
	return ch


# --- the world ----------------------------------------------------------------------

## The temple of region `r` from the world's seed, or {}: {x, z, f, seed}
## (its doorway's stud, its facing). A region's spot is near its middle.
static func site_at(sd: int, r: Vector2i) -> Dictionary:
	var s := sd & 0x3FFFFFFF
	if BrickTerrain.hashf(r.x, r.y, s ^ 0x7E3B) >= CHANCE:
		return {}
	var half := REGION >> 1
	var x := r.x * REGION + half + int((BrickTerrain.hashf(r.x, r.y, s ^ 0x7E31) - 0.5) * half)
	var z := r.y * REGION + half + int((BrickTerrain.hashf(r.x, r.y, s ^ 0x7E32) - 0.5) * half)
	var f := int(BrickTerrain.hashf(r.x, r.y, s ^ 0x7E33) * 4.0) % 4
	return {"x": x, "z": z, "f": f, "seed": int(BrickTerrain.hashf(r.x, r.y, s ^ 0x7E34) * 100000.0)}


## What the world's design (Docs/WorldDesigner.md 15) says of the temples: the
## generator's switched off, by region key, and its own ([{id, x, z, f, seed}]).
static var off := {}
static var extra: Array = []


static func set_design(e) -> void:
	off = (e.get("off", {}) as Dictionary).duplicate() if e is Dictionary else {}
	extra = (e.get("extra", []) as Array).duplicate(true) if e is Dictionary else []
	_sites.clear()   # (the ground may be another too)
	_looking = ""
	_look_no += 1


## Every temple spot of the regions `rings` round stud `at`, the design's too:
## [{"key" (as `done` has it), "id", "x", "z", "f", "seed"}].
static func spots_near(sd: int, at: Vector2i, rings: int, p_off: Dictionary = off, p_extra: Array = extra) -> Array:
	var out: Array = []
	var r0 := Vector2i(floori(float(at.x) / REGION), floori(float(at.y) / REGION))
	for dz in range(-rings, rings + 1):
		for dx in range(-rings, rings + 1):
			var r := r0 + Vector2i(dx, dz)
			var key := "%d,%d" % [r.x, r.y]
			if p_off.has(key):
				continue
			var t := site_at(sd, r)
			if not t.is_empty():
				t["key"] = key
				t["id"] = int(t.seed)
				out.append(t)
	var area := Rect2i((r0 - Vector2i(rings, rings)) * REGION, Vector2i.ONE * (2 * rings + 1) * REGION)
	for e: Dictionary in p_extra:
		if area.has_point(Vector2i(int(e.x), int(e.z))):
			out.append({"key": "x%s" % str(e.id), "id": int(e.id), "x": int(e.x), "z": int(e.z), "f": int(e.f), "seed": int(e.seed), "slack": SLACK})
	return out


## The world (MineWorld, every half second): the temples near stud `at` not
## queued yet are planned and queued, on dry land that is not too steep (a
## spot over the sea or up a slope gets none); then the next piece is laid.
## True if something was laid. The ground is warmed and a hall's puzzle worked
## out on workers first (Docs/FrameHunt.md 12): till then a call lays nothing.
static func tend_world(w, sd: int, at: Vector2i, sea_plate: int) -> bool:
	if queue.is_empty():
		for t: Dictionary in spots_near(sd, at, 1):
			if done.has(t.key) or Vector2(int(t.x), int(t.z)).distance_to(Vector2(at)) > NEAR:
				continue
			if not GenWarm.ready(ground_rect(int(t.x), int(t.z), int(t.f))):
				continue
			done[t.key] = true
			var g := ground_of(int(t.x), int(t.z), int(t.f))
			if g.y - g.x > SLOPE + int(t.get("slack", 0)) or g.x <= sea_plate + 2:
				continue
			if built_on(int(t.x), int(t.z), int(t.f), g, 90 if t.has("slack") else 0):
				continue   # never over what a player built (21.12)
			var p := plan(int(t.seed), int(t.x), int(t.z), floor_top(g), int(t.f))
			p["id"] = int(t.id)
			start(p)
	if queue.is_empty() or not _next_ready():
		return false
	return tend(w)


## The studs round a whole temple at stud (x, z) facing `f`, the longest there is.
static func ground_rect(x: int, z: int, f: int) -> Rect2i:
	var p := {"at": [x, 0, z], "f": f}
	var a := cell(p, -20, -STAIR - 8 - SHRINE_D - WALL, 0)
	# Three small halls and a room.
	var b := cell(p, 20, 3 * (PuzzleSites.SIZE + 6 + WALL) + PuzzleSites.ROOM_SIZE + 6 + WALL + CHAMBER + WALL, 0)
	var lo := Vector2i(mini(a.x, b.x), mini(a.z, b.z))
	return Rect2i(lo, Vector2i(maxi(a.x, b.x), maxi(a.z, b.z)) - lo + Vector2i.ONE)


## May the queue's next piece be laid in a frame: its ground warm (a saved
## queue's is not), its puzzle worked out?
static func _next_ready() -> bool:
	var p: Dictionary = queue[0].plan
	var ok := GenWarm.ready(ground_rect(int(p.at[0]), int(p.at[2]), int(p.f)))
	# Every hall's asked for at once: ready by the time its piece comes.
	var i := int(queue[0].piece)
	for j in (p.halls as Array).size():
		var h: Dictionary = p.halls[j]
		if i <= 3 + 2 * j and not PuzzleSites.prepare(str(h.kind), int(h.seed), int(h.difficulty)) and i == 3 + 2 * j:
			ok = false
	return ok


## The temple the world would lay nearest stud `at` (regions RINGS out):
## {"x", "z" (studs), "d" (studs away), "laid" (its region done)} or {}. A
## region's answer is kept (`_sites`): the ground is looked at once.
static var _sites := {}


## The spot a worker is looking at (`sites_near` with `soon`), or "", and
## which design it was asked under: an older one's answer is never taken.
static var _looking := ""
static var _look_no := 0


static func nearest(sd: int, at: Vector2i, sea_plate: int, rings := 2, soon := false) -> Dictionary:
	var best := {}
	for t in sites_near(sd, at, sea_plate, rings, soon):
		if best.is_empty() or float(t.d) < float(best.d):
			best = t
	return best


## Every temple the world would lay within `rings` regions of stud `at`:
## [{"x", "z", "d", "laid"}, ...] (the waypoints, WorldWaypoints).
## `soon` (the readout, every fifth of a second): never looks at a spot's ground
## out here -- a worker does, one spot at a time, the nearest first -- and
## leaves out the spots not looked at yet. Five new ones at a region's edge
## were a 40-80 ms frame (Docs/FrameHunt.md).
static func sites_near(sd: int, at: Vector2i, sea_plate: int, rings := 2, soon := false) -> Array:
	var out: Array = []
	var next := {}      # the nearest spot not looked at yet
	var next_d := INF
	if soon and _looking != "":
		var got = GenWarm.take(_look_key())
		if got != null:
			_sites[_looking] = got
		if not GenWarm.asking(_look_key()):
			_looking = ""
	for t: Dictionary in spots_near(sd, at, rings):
		var sk := "%d:%s" % [sd, t.key]   # the seed too: another world, other spots
		var d := Vector2(Vector2i(int(t.x), int(t.z)) - at).length()
		if not _sites.has(sk):
			if soon:
				if d < next_d:
					next_d = d
					next = {"sk": sk, "t": t}
				continue
			_sites[sk] = _fits(t, sea_plate)
		if bool(_sites[sk]):
			out.append({"x": int(t.x), "z": int(t.z), "id": int(t.id), "d": d, "laid": done.has(t.key)})
	if _looking == "" and not next.is_empty():
		_looking = str(next.sk)
		var spot: Dictionary = next.t
		GenWarm.ask(_look_key(), func() -> bool: return _fits(spot, sea_plate))
	return out


static func _look_key() -> String:
	return "temple %d %s" % [_look_no, _looking]


## Is spot `t` (spots_near) on dry land that is not too steep? Worker-safe.
static func _fits(t: Dictionary, sea_plate: int) -> bool:
	var g := ground_of(int(t.x), int(t.z), int(t.f))
	return g.y - g.x <= SLOPE + int(t.get("slack", 0)) and g.x > sea_plate + 2


## The readout's line (MineWorld's F3): the nearest temple, metres, which way.
## `soon`: see sites_near.
static func readout(sd: int, at: Vector2i, sea_plate: int, stud: float, soon := false) -> String:
	var t := nearest(sd, at, sea_plate, 2, soon)
	if t.is_empty() and _looking != "":
		return "temple  looking"
	if t.is_empty():
		return "temple  none within %d m" % roundi(REGION * 2.5 * stud)
	var v := Vector2(int(t.x) - at.x, int(t.z) - at.y)
	var names := ["east", "south-east", "south", "south-west", "west", "north-west", "north", "north-east"]
	var way: String = names[posmod(roundi(v.angle() / (PI / 4.0)), 8)]
	return "temple  %.0f m %s (-z north), at X %.0f Z %.0f m%s" % [float(t.d) * stud, way, int(t.x) * stud, int(t.z) * stud,
			"  laid" if bool(t.laid) else ""]


## The lowest and highest ground top (plates) under a shrine at stud (x, z)
## facing f: Vector2i(low, high).
## `ground`: a top plate at (x, z), the live world's without one.
static func ground_of(x: int, z: int, f: int, ground := Callable()) -> Vector2i:
	var p := {"at": [x, 0, z], "f": f}
	var lo := 1 << 30
	var hi := -(1 << 30)
	for c in range(-6, 8, 2):
		for k in range(-STAIR - 2 - SHRINE_D - WALL, -STAIR - 2, 2):
			var q := cell(p, c, k, 0)
			var sp: int = int(ground.call(q.x, q.z)) if ground.is_valid() else BrickTerrain.surface_plate(q.x, q.z)
			lo = mini(lo, sp)
			hi = maxi(hi, sp)
	return Vector2i(lo, hi)


## Has a player (or a town) changed the ground where a temple at stud (x,
## z) facing f would stand: a brick placed, or a cellar or tunnel dug? Any
## edit (BrickTerrain.get_region_edits: every cell the world's edits hold,
## placed or dug) inside the temple's whole box, from under its halls' floor
## to over the shrine's roof (`g`: ground_of). Temples are on in new worlds
## by default (21.12); a world played before has its player's own work.
## `spare`: changed cells it may have (one the design put there: bits of ground
## that fell, not somebody's work).
static func built_on(x: int, z: int, f: int, g: Vector2i, spare := 0) -> bool:
	var p := {"at": [x, floor_top(g), z], "f": f}
	var k_end := 4 * (26 + WALL) + CHAMBER + WALL
	var a := cell(p, -14, -STAIR - 4 - SHRINE_D - WALL, 0)
	var b := cell(p, 14, k_end, 0)
	var lo := Vector3i(mini(a.x, b.x), y0_of(p) - 2 * COURSE, mini(a.z, b.z))
	var hi := Vector3i(maxi(a.x, b.x), int(p.at[1]) + SHRINE_TALL + 2 * COURSE, maxi(a.z, b.z))
	var r := BrickTerrain.get_region_studs()
	for rx in range(floori(float(lo.x) / r), floori(float(hi.x) / r) + 1):
		for rz in range(floori(float(lo.z) / r), floori(float(hi.z) / r) + 1):
			var e: PackedByteArray = BrickTerrain.get_region_edits(rx, rz)
			for i in range(0, e.size() - 12, 13):
				var ex := e.decode_s32(i)
				var ey := e.decode_s32(i + 4)
				var ez := e.decode_s32(i + 8)
				if ex >= lo.x and ex <= hi.x and ez >= lo.z and ez <= hi.z and ey >= lo.y and ey <= hi.y:
					spare -= 1
					if spare < 0:
						return true
	return false


## A floor top on a course's line, over plate `top`.
static func _course_top(top: int) -> int:
	return (floori(top / float(COURSE)) + 1) * COURSE


## The shrine's floor top over its ground (low, high): a course over the
## highest, behind steps, so water running on the ground never runs in and
## down the stair (the gate's spot by a waterfall, 2026-12-18).
static func floor_top(g: Vector2i) -> int:
	return _course_top(g.y) + COURSE


static func to_save() -> Dictionary:
	var flat: Array = []
	for b in stone:
		flat.append_array([b[0].x, b[0].y, b[0].z, b[1].x, b[1].y, b[1].z])
	var recs := {}
	for id in records:
		recs[str(id)] = records[id].duplicate()
	return {"done": done.keys(), "queue": queue.duplicate(true), "laid": laid, "stone": flat, "records": recs}


## Does a loose group the collapse found (6 ints a brick: x, bottom plate,
## z, sx, sz, mat) touch a temple's stone? Then it stays (a roof, the ground
## over it).
static func holds(g: PackedInt32Array) -> bool:
	if stone.is_empty():
		return false
	for i in range(0, g.size() - 5, 6):
		var lo := Vector3i(g[i], g[i + 1], g[i + 2])
		var hi := lo + Vector3i(g[i + 3] - 1, COURSE - 1, g[i + 4] - 1)
		for b in stone:
			var blo: Vector3i = b[0]
			var bhi: Vector3i = b[1]
			# Touching: overlapping, or one cell beside it.
			if lo.x <= bhi.x + 1 and hi.x >= blo.x - 1 and lo.y <= bhi.y + 1 and hi.y >= blo.y - 1 \
					and lo.z <= bhi.z + 1 and hi.z >= blo.z - 1:
				return true
	return false


static func from_save(data) -> void:
	records.clear()
	done.clear()
	queue.clear()
	stone.clear()
	laid = 0
	if data is Dictionary:
		for k in data.get("done", []):
			done[str(k)] = true
		for q in data.get("queue", []):
			if q is Dictionary:
				queue.append(PuzzleSites._ints(q))
		laid = int(data.get("laid", 0))
		var recs = data.get("records", {})
		if recs is Dictionary:
			for k in recs:
				if recs[k] is Dictionary:
					records[int(k)] = {"chest": str(recs[k].get("chest", "")), "halls": int(recs[k].get("halls", 0))}
		var flat: Array = data.get("stone", [])
		for i in range(0, flat.size() - 5, 6):
			stone.append([Vector3i(int(flat[i]), int(flat[i + 1]), int(flat[i + 2])),
					Vector3i(int(flat[i + 3]), int(flat[i + 4]), int(flat[i + 5]))])
