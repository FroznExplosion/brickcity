class_name WiringDungeon
extends RefCounted
## GENERATED TRAPS (Docs/MineWiring.md 46): rooms of traps laid by code from a
## KIND and a SEED, set up with the wiring's own parts (5c, 5d, rails). Never
## names MineWiring (two class_name scripts typing each other leak at exit):
## `w` is the wiring, untyped -- the WiringLinks / PuzzleSites way.
##
##   room        a record in `w.rooms` (id -> record): kind, seed, where its
##               inside starts (`origin`, plate cell of the first stud of its
##               floor), its facing (the way through it), its box, what it
##               laid. A room cuts its own shell -- a box of dark stone with
##               its inside cleared, a door gap front and back on the facing
##               line -- so a kit works in a cave, under a hill or on the
##               surface alike. Same kind and seed: the same room.
##   kit         `_make_<kind>`: the parts, wire and wire bricks of one kind
##               of trap. Every part it places is in the room's `stock`
##               (where, what, facing, setting, slots), so the room knows what
##               it had (re-arming, 46.2: step D2).
##   re-arming   (46.2, step D2) a part that uses itself up says so
##               (`spend`: a crumble tile falling, a charge going off, a
##               boulder let go) and is `spent`; any other way a stocked part
##               goes (LMB, a shot, a blast: the player's doing) it is
##               `broken`. A room with something spent, or a shooter short of
##               its stock, re-arms once no player has been within
##               PuzzleSites.AWAY_M of it for AWAY_TICKS, while one is within
##               LOADED_M (its ground loaded): the spent parts are placed
##               again where nothing stands in their way, the shooters filled
##               to their stock. Broken parts stay gone: disarming sticks.
##   trap stone  a creative part (2 x 2, as the solve brick): placed, a room
##               is laid in front of it, its door two studs ahead. RMB: the
##               next kind, laid again in the same place. Shift + RMB: a
##               whole dungeon instead.
##   dungeon     (46.9, step D6) a chain planned from one seed (`plan`): an
##               entry, 2-5 trap rooms drawn from TIERS (harder deeper in),
##               the vault. Each room starts past the last one's way out, as
##               much higher as it climbs (RISE). Laid a piece a tick
##               (`_tend_dungeons`), never all in one frame. Kept in
##               `w.dungeons`; its rooms are rooms as any other.
##   vault       the dungeon's end: a puzzle site (PuzzleSites.make_site) on
##               a channel of its own, a vault wall whose door a receiver on
##               that channel opens, and past it a locked chest (opened by a
##               second receiver) of loot from dungeon_vault.json. The
##               chamber is sealed with the site (its `guard`) until solved.
##   tracks      (46.11, step D7) rails and carts: a MINE TRACK between some
##               rooms of a dungeon (a cart at a stop rail, a button, boosters,
##               a hump in its bed, a station at the far end), and two trap
##               tracks, THE LAST RIDE and THE WRONG TURN, whose rails end on
##               a deck that drops (release bricks) into a spike pit. A
##               room's carts are in its `carts`; a cart the trap took (its
##               rail fell with the deck) comes back when the room re-arms, one
##               the player took does not.
##
## Coordinates inside a room are (i, y, k): i studs to the right of its
## facing from its left inside wall, y plates over its floor, k studs along
## its facing from its entrance. Its inside is WIDE x LONG(kind) studs,
## TALL plates; the walls are the studs round that.

const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
const COURSE := 3
## The kinds, in the order the trap stone steps them.
const KINDS := ["spike_corridor", "arrow_wall", "crumbling_bridge", "third_step", "slide",
		"collapsing_bridge", "crusher_hall", "temple_run", "cave_in", "laser_hall", "smoke_and_spikes", "guard_post",
		"last_ride", "wrong_turn", "mine_track"]
const NAMES := {"spike_corridor": "Spike corridor", "arrow_wall": "Arrow wall",
		"crumbling_bridge": "Crumbling bridge", "third_step": "The third step", "slide": "The slide",
		"collapsing_bridge": "Collapsing bridge", "crusher_hall": "Crusher hall", "temple_run": "The temple run",
		"cave_in": "Cave-in", "laser_hall": "Laser hall", "smoke_and_spikes": "Smoke and spikes",
		"guard_post": "Guard post", "entry": "Dungeon entry", "vault": "The vault",
		"last_ride": "The last ride", "wrong_turn": "The wrong turn", "mine_track": "Mine track"}
## Studs along the facing, inside.
const LONG := {"spike_corridor": 19, "arrow_wall": 14, "crumbling_bridge": 16, "third_step": 14, "slide": 20,
		"collapsing_bridge": 18, "crusher_hall": 18, "temple_run": 20, "cave_in": 14,
		"laser_hall": 15, "smoke_and_spikes": 16, "guard_post": 14, "entry": 8, "vault": 31,
		"last_ride": 24, "wrong_turn": 26, "mine_track": 30}
## How far a room's way out stands over its way in, plates (a dungeon's chain
## lays the next room there): the temple run climbs.
const RISE := {"temple_run": 9}
## Studs across, inside, where a kind is not WIDE: the vault holds a puzzle
## site (PuzzleSites.SIZE) with an aisle either side.
const WIDE_OF := {"vault": 24}
## The crusher hall's slabs: courses a winch lets one down.
const CRUSH_TRAVEL := 4
## The turrets' arrows (the smoke room's, the guard post's).
const TURRET_ARROWS := 12
## The smoke vents' linger: 6 s (WiringSmoke.LINGER).
const SMOKE_LINGER := 1
## A pit's depth under a room's floor, plates (4 courses: deeper than a jump).
const PIT := 12
## Studs across, inside; plates high, inside (6 courses: 2.5 m).
const WIDE := 6
const TALL := 18
## A roof's thickness, plates: two courses. One course alone joins nothing
## sideways, so where no ground lay over it (a stone set in the open, a cave
## crossing over) its middle bricks fell into the room (46.12).
const ROOF := 2 * COURSE
## The door gaps front and back: studs across (in the middle), plates high.
const DOOR_WIDE := 4
const DOOR_TALL := 15
## The spike corridor's clock: a NOT gate fed back through a delay of
## CLOCK_DELAY ticks flips every CLOCK_DELAY + 1 ticks; the far half of the
## corridor gets it CLOCK_DELAY + 1 ticks later, so its spikes are up while
## the near half's are down.
const CLOCK_DELAY := 10
## Arrows in each shooter of the arrow wall.
const ARROWS := 8
## Rooms laid, parts that would not go where their kit put them (the probe).
## No trap stone (a room laid by the world or a probe).
const NO_STONE := Vector3i(0, -1073741824, 0)
static var made := 0
static var misses: Array = []
## Rooms re-armed (the probe, the gate).
static var rearmed := 0
## Set while a room takes its own parts away (not the player's doing).
static var _taking := false


## A kind's inside width, studs.
static func wide_of(kind: String) -> int:
	return int(WIDE_OF.get(kind, WIDE))


static func is_stone(item: StringName) -> bool:
	return item == &"trap_stone"


static func kind_name(kind: String) -> String:
	return str(NAMES.get(kind, kind))


static func _mat(name: String, fallback: int) -> int:
	var i := Array(BrickTerrain.material_names()).find(name)
	return i if i > 0 else fallback


static func wall_material() -> int:
	return _mat("dark stone", 4)


static func floor_material() -> int:
	return _mat("stone", 4)


static func _right_of(f: int) -> int:
	var s := SIDES[f]
	return SIDES.find(Vector3i(-s.z, 0, s.x))


## A world facing from a room's own: "fwd", "back", "right", "left".
static func face(r: Dictionary, way: String) -> int:
	var f := int(r.facing)
	match way:
		"back":
			return SIDES.find(-SIDES[f])
		"right":
			return _right_of(f)
		"left":
			return SIDES.find(-SIDES[_right_of(f)])
	return f


## Plate cell of room `r` at (i, y, k).
static func at(r: Dictionary, i: int, y: int, k: int) -> Vector3i:
	var fwd: Vector3i = SIDES[int(r.facing)]
	var right: Vector3i = SIDES[_right_of(int(r.facing))]
	return (r.origin as Vector3i) + right * i + fwd * k + Vector3i(0, y, 0)


## The world box of a room's (i0..i1, y0..y1, k0..k1).
static func box(r: Dictionary, i0: int, i1: int, y0: int, y1: int, k0: int, k1: int) -> Array:
	var a := at(r, i0, y0, k0)
	var b := at(r, i1, y1, k1)
	return [Vector3i(mini(a.x, b.x), mini(a.y, b.y), mini(a.z, b.z)), Vector3i(maxi(a.x, b.x), maxi(a.y, b.y), maxi(a.z, b.z))]


# ---------------------------------------------------------------------------
# Making a room

## Lay a room of `kind` with its inside starting at plate cell `origin` (its
## floor's top, a course line), facing `facing`. Returns its id (0: no such
## kind).
static func make_room(w, origin: Vector3i, facing: int, kind: String, sd: int, stone := NO_STONE, extra := {}) -> int:
	if not LONG.has(kind):
		return 0
	var id := 1
	while w.rooms.has(id):
		id += 1
	var r := {"id": id, "kind": kind, "seed": sd, "facing": clampi(facing, 0, 3), "origin": origin,
			"long": int(LONG[kind]), "stock": [], "cables": [], "made": [], "relay": [], "spent": {}, "broken": {},
			"sprung": false, "away": 0, "stone": stone, "wide": wide_of(kind), "carts": [], "cart_spent": false}
	r.merge(extra, true)
	_bounds(r)
	w.rooms[id] = r
	_lay_room(w, r)
	made += 1
	return id


## A room's box (`lo`, `hi`): its shell, and what a climbing room lays over it.
static func _bounds(r: Dictionary) -> void:
	var up := int(RISE.get(str(r.kind), 0))
	var bx := box(r, -4, int(r.wide) + 3, -COURSE, TALL + ROOF - 1 + up, -1, int(r.long))
	r["lo"] = bx[0]
	r["hi"] = bx[1]


## The room's shell and its kit, from its kind and seed.
static func _lay_room(w, r: Dictionary) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([str(r.kind), int(r.seed)])
	_shell(w, r)
	match str(r.kind):
		"spike_corridor":
			_make_spike_corridor(w, r, rng)
		"arrow_wall":
			_make_arrow_wall(w, r, rng)
		"crumbling_bridge":
			_make_crumbling_bridge(w, r, rng)
		"third_step":
			_make_third_step(w, r, rng)
		"slide":
			_make_slide(w, r, rng)
		"collapsing_bridge":
			_make_collapsing_bridge(w, r, rng)
		"crusher_hall":
			_make_crusher_hall(w, r, rng)
		"temple_run":
			_make_temple_run(w, r, rng)
		"cave_in":
			_make_cave_in(w, r, rng)
		"laser_hall":
			_make_laser_hall(w, r, rng)
		"smoke_and_spikes":
			_make_smoke_and_spikes(w, r, rng)
		"guard_post":
			_make_guard_post(w, r, rng)
		"entry":
			_make_entry(w, r, rng)
		"vault":
			_make_vault(w, r, rng)
		"mine_track":
			_make_mine_track(w, r, rng)
		"last_ride":
			_make_last_ride(w, r, rng)
		"wrong_turn":
			_make_wrong_turn(w, r, rng)
	w._logic_dirty = true
	w._changed()


## A solid box of dark stone round the room (its service lanes either side
## included), its inside cleared, a stone floor, the door gaps.
static func _shell(w, r: Dictionary) -> void:
	var lng := int(r.long)
	var wd := int(r.wide)
	var wall := wall_material()
	_fill(w, r, -4, wd + 3, -COURSE, TALL + ROOF - 1, -1, lng, wall)
	_fill(w, r, 0, wd - 1, -COURSE, -1, 0, lng - 1, floor_material())
	_fill(w, r, 0, wd - 1, 0, TALL - 1, 0, lng - 1, 0)
	# A cave's water taken from the inside (a room the world lays may cut one).
	if w.host != null:
		var bx := box(r, 0, wd - 1, 0, TALL - 1, 0, lng - 1)
		BrickFluid.drain_box(Vector3i(bx[0].x, floori(bx[0].y / 3.0), bx[0].z), Vector3i(bx[1].x, floori(bx[1].y / 3.0), bx[1].z))
	@warning_ignore("integer_division")
	var d0 := wd / 2 - DOOR_WIDE / 2
	# The vault is a dungeon's end: no way on.
	for k in ([-1] if str(r.kind) == "vault" else [-1, lng]):
		_fill(w, r, d0, d0 + DOOR_WIDE - 1, 0, DOOR_TALL - 1, k, k, 0)


## Ground laid (or cleared, `mat` 0) over a room's (i, y, k) box.
static func _fill(w, r: Dictionary, i0: int, i1: int, y0: int, y1: int, k0: int, k1: int, mat: int) -> void:
	var bx := box(r, i0, i1, y0, y1, k0, k1)
	var res: Dictionary = w.lay_fn.call(bx[0], bx[1], mat) if mat != 0 else w.clear_fn.call(bx[0], bx[1])
	w._edited(res)


## A part of the kit: placed and stocked. False (and counted in `misses`) if
## it would not go.
static func _put(w, r: Dictionary, i: int, y: int, k: int, item: StringName, way := "fwd", setting := -1,
		force := false) -> bool:
	return _put_at(w, r, at(r, i, y, k), item, face(r, way), setting, force)


## A part of the kit at plate cell `c`, facing world facing `f`.
static func _put_at(w, r: Dictionary, c: Vector3i, item: StringName, f: int, setting := -1, force := false) -> bool:
	if not w.place_device(c, item, false, force, f, setting):
		misses.append([int(r.id), String(item), c])
		return false
	var d: Dictionary = w.devices[c]
	r.stock.append({"at": c, "item": String(item), "facing": int(d.facing), "setting": int(d.setting)})
	w.room_parts[c] = int(r.id)
	return true


## A wire tile on the floor at (i, y, k).
static func _wire(w, r: Dictionary, i: int, y: int, k: int) -> bool:
	var c := at(r, i, y, k)
	if not w.place_cable(c):
		misses.append([int(r.id), "cable", c])
		return false
	r.cables.append(c)
	return true


## Shooter slots filled with `n` of `id`, and the stock told what it holds.
static func _load(w, r: Dictionary, i: int, y: int, k: int, id: StringName, n: int) -> void:
	var c := at(r, i, y, k)
	if not w.devices.has(c):
		return
	w.devices[c].slots[0] = ItemStack.make(id, n)
	for e: Dictionary in r.stock:
		if e.at == c:
			e["slots"] = [[String(id), n]]


# ---------------------------------------------------------------------------
# Kits

## SPIKE CORRIDOR: rows of spike strips across the corridor, each pair of rows
## either side of a row of wire tiles. The near half's rows are up while the
## far half's are down, then the other way, a second each: cross a half while
## it is down, wait on a copper line. The clock is in a service lane behind
## the left wall (a NOT gate fed back through a delay); the wire reaches the
## rows through wire bricks in that wall -- shoot one and its rows stay down.
static func _make_spike_corridor(w, r: Dictionary, _rng: RandomNumberGenerator) -> void:
	var lng := int(r.long)
	var wire := WiringLinks.wire_material()
	# The service lane: i = -2 all along, i = -3 beside the clock.
	_fill(w, r, -2, -2, 0, COURSE - 1, 0, lng - 2, 0)
	_fill(w, r, -3, -3, 0, COURSE - 1, 0, 2, 0)
	# The rows: k = 2 S, 3 wire, 4 S, 6 S, 7 wire, 8 S (near half);
	# 11 S, 12 wire, 13 S, 15 S, 16 wire, 17 S (far half).
	var near_lines := [3, 7]
	var far_lines := [12, 16]
	for k in near_lines + far_lines:
		_fill(w, r, -1, -1, 0, COURSE - 1, k, k, wire)   # the wire brick in the wall
		for i in WIDE:
			_wire(w, r, i, 0, k)
		for s in [-1, 1]:
			for i in WIDE:
				_put(w, r, i, 0, k + s, &"spike_strip")
	# The clock: X = (-2, 0) (-3, 0); NOT at (-2, 1) facing on; the delay at
	# (-3, 1) facing back, from Y to X; Y = (-3, 2) and the lane 2..9.
	_wire(w, r, -2, 0, 0)
	_wire(w, r, -3, 0, 0)
	_put(w, r, -2, 0, 1, &"not_gate", "fwd")
	_put(w, r, -3, 0, 1, &"delay", "back", CLOCK_DELAY)
	_wire(w, r, -3, 0, 2)
	for k in range(2, 10):
		_wire(w, r, -2, 0, k)
	# The far half: the near half's wire through a delay of a half beat.
	_put(w, r, -2, 0, 10, &"delay", "fwd", CLOCK_DELAY + 1)
	for k in range(11, lng - 1):
		_wire(w, r, -2, 0, k)


## ARROW WALL: a trip string across the corridor at shin height; crossing it
## fires the shooters behind arrow slits in the right wall, at chest height,
## either side of where the string is. The string's right hook stands on a
## column of wire bricks in the wall that carries the trip up to the
## shooters' wire. Cut the string (shoot a hook) or a wire brick and it is
## safe; walk round the string you cannot.
static func _make_arrow_wall(w, r: Dictionary, _rng: RandomNumberGenerator) -> void:
	var wire := WiringLinks.wire_material()
	var trip := 6
	var shots := [4, 5, 7, 8]
	var up := 2 * COURSE   # the slits' and shooters' floor
	# The shooters' lane (i = WIDE + 1) and their wire's lane (WIDE + 2).
	_fill(w, r, WIDE + 2, WIDE + 2, up, up + COURSE - 1, shots[0], shots[-1], 0)
	_fill(w, r, WIDE + 1, WIDE + 1, up, up + COURSE - 1, trip, trip, 0)
	for k in shots:
		_fill(w, r, WIDE + 1, WIDE + 1, up, up + COURSE - 1, k, k, 0)
		_fill(w, r, WIDE, WIDE, up, up + COURSE - 1, k, k, 0)   # the slit
	# The column of wire bricks in the right wall at the string.
	_fill(w, r, WIDE, WIDE, 0, up + COURSE - 1, trip, trip, wire)
	_put(w, r, 0, 0, trip, &"trip_hook", "right")
	_put(w, r, WIDE - 1, 0, trip, &"trip_hook", "left")
	_wire(w, r, WIDE + 1, up, trip)
	for k in range(shots[0], shots[-1] + 1):
		_wire(w, r, WIDE + 2, up, k)
	for k in shots:
		if _put(w, r, WIDE + 1, up, k, &"dispenser", "left"):
			_load(w, r, WIDE + 1, up, k, &"arrow", ARROWS)


## A pit `depth` plates deep under the floor over (i0..i1, k0..k1): a box of
## wall round and under it (the shell reaches only a course down), then
## cleared.
static func _pit(w, r: Dictionary, i0: int, i1: int, k0: int, k1: int, depth: int) -> void:
	_fill(w, r, i0 - 1, i1 + 1, -depth - COURSE, -COURSE - 1, k0 - 1, k1 + 1, wall_material())
	_fill(w, r, i0, i1, -depth, -1, k0, k1, 0)


## CRUMBLING BRIDGE: a pit four courses deep across the room, spike strips
## on its floor (always up: a NOT gate with nothing at its back drives them),
## steps up out of it at its far end. Over it a walkway two studs wide of
## crumble tiles, held from the floor at both ends: each tile cracks when
## stepped on and falls a second later. Run.
static func _make_crumbling_bridge(w, r: Dictionary, _rng: RandomNumberGenerator) -> void:
	var lng := int(r.long)
	var bottom := -PIT
	_pit(w, r, 0, WIDE - 1, 4, lng - 5, PIT)
	# Steps out at the far end: a course a stud.
	_fill(w, r, 0, WIDE - 1, bottom, bottom + COURSE - 1, lng - 7, lng - 5, floor_material())
	_fill(w, r, 0, WIDE - 1, bottom + COURSE, bottom + 2 * COURSE - 1, lng - 6, lng - 5, floor_material())
	_fill(w, r, 0, WIDE - 1, bottom + 2 * COURSE, bottom + 3 * COURSE - 1, lng - 5, lng - 5, floor_material())
	# The spikes: NOT gate at (0, 4) facing on, a wire at (0, 5), a wire row
	# at k = 6, strips either side of it.
	_put(w, r, 0, bottom, 4, &"not_gate", "fwd")
	_wire(w, r, 0, bottom, 5)
	for i in WIDE:
		_wire(w, r, i, bottom, 6)
		_put(w, r, i, bottom, 7, &"spike_strip")
	for i in range(1, WIDE):
		_put(w, r, i, bottom, 5, &"spike_strip")
	# The walkway, laid from the near floor outward (each held by the last),
	# onto the far floor.
	for k in range(3, lng - 3):
		for i in [2, 3]:
			_put(w, r, i, 0, k, &"crumble_tile")


## THE THIRD STEP: the room narrows to a passage two studs wide between
## pillars. A trip string across it (its hooks in niches in the pillars)
## counts the passings: the third one opens a trapdoor four studs past it,
## for two seconds (a counter of 3, then a pulse of 20 ticks). Under it a
## pit three courses deep, with steps up out of its far end. The wiring is
## in a lane inside the left pillar; a wire brick in the pillar's face drives
## the trapdoor.
static func _make_third_step(w, r: Dictionary, _rng: RandomNumberGenerator) -> void:
	var lng := int(r.long)
	var wall := wall_material()
	var wire := WiringLinks.wire_material()
	var trip := 4
	var drop := 8
	var deep := 3 * COURSE
	_fill(w, r, 0, 1, 0, TALL - 1, 3, lng - 3, wall)
	_fill(w, r, WIDE - 2, WIDE - 1, 0, TALL - 1, 3, lng - 3, wall)
	# The left pillar's lane, the hooks' niches.
	_fill(w, r, 0, 0, 0, COURSE - 1, trip, drop, 0)
	_fill(w, r, 1, 1, 0, COURSE - 1, trip, trip, 0)
	_fill(w, r, WIDE - 2, WIDE - 2, 0, COURSE - 1, trip, trip, 0)
	_fill(w, r, 1, 1, 0, COURSE - 1, drop, drop, wire)
	# The pit under the trapdoor and on past it, steps up at its end.
	_pit(w, r, 2, 3, drop, drop + 3, deep)
	_fill(w, r, 2, 3, -deep, -deep + COURSE - 1, drop + 2, drop + 3, floor_material())
	_fill(w, r, 2, 3, -deep + COURSE, -deep + 2 * COURSE - 1, drop + 3, drop + 3, floor_material())
	_put(w, r, 1, 0, trip, &"trip_hook", "right")
	_put(w, r, WIDE - 2, 0, trip, &"trip_hook", "left")
	_wire(w, r, 0, 0, trip)
	_put(w, r, 0, 0, trip + 1, &"counter", "fwd", 3)
	_wire(w, r, 0, 0, trip + 2)
	_put(w, r, 0, 0, trip + 3, &"pulse", "fwd", 20)
	_wire(w, r, 0, 0, drop)
	_put(w, r, 2, 0, drop, &"trapdoor", "fwd")


## THE SLIDE: crumble tiles at the way in (the floor under the middle two rows
## gone: no going back once they fall), a long run of ice, then three rows of
## spike strips always up (a NOT gate in a lane behind the left wall, the
## wire through a wire brick) before the way out. Jump them -- off ice.
static func _make_slide(w, r: Dictionary, _rng: RandomNumberGenerator) -> void:
	var lng := int(r.long)
	var wire := WiringLinks.wire_material()
	var spikes := lng - 6   # S, wire, S at spikes .. spikes + 2
	_pit(w, r, 0, WIDE - 1, 1, 2, 2 * COURSE)
	for k in range(0, 4):
		for i in WIDE:
			_put(w, r, i, 0, k, &"crumble_tile")
	for k in range(5, spikes):
		for i in WIDE:
			_put(w, r, i, 0, k, &"ice_tile")
	_fill(w, r, -2, -2, 0, COURSE - 1, spikes - 1, spikes + 1, 0)
	_fill(w, r, -1, -1, 0, COURSE - 1, spikes + 1, spikes + 1, wire)
	_put(w, r, -2, 0, spikes - 1, &"not_gate", "fwd")
	_wire(w, r, -2, 0, spikes)
	_wire(w, r, -2, 0, spikes + 1)
	for i in WIDE:
		_wire(w, r, i, 0, spikes + 1)
		_put(w, r, i, 0, spikes, &"spike_strip")
		_put(w, r, i, 0, spikes + 2, &"spike_strip")


## Bricks the trap itself drops (a bridge's deck, a roof's block): laid now
## and remembered, so re-arming lays them again where they are gone.
## `placed`: the box is one placed brick (a course high), laid and marked
## whole, and laid again only when all of it is gone.
static func _relay(w, r: Dictionary, i0: int, i1: int, y0: int, y1: int, k0: int, k1: int, mat: int,
		placed := false) -> void:
	var bx := box(r, i0, i1, y0, y1, k0, k1)
	if placed:
		var res: Dictionary = w.lay_fn.call(bx[0], bx[1], mat)
		w.mark_fn.call(bx[0], bx[1], mat)
		w._edited(res)
	else:
		_fill(w, r, i0, i1, y0, y1, k0, k1, mat)
	r.relay.append([bx[0], bx[1], mat, placed])


## A part's level as laid: an always-on NOT gate starts on, so what it holds
## (a winch's slab) does not move the first tick; a weight plate starts at
## what stands on it.
static func _set_out(w, r: Dictionary, i: int, y: int, k: int, level: int) -> void:
	var c := at(r, i, y, k)
	if w.devices.has(c):
		w.devices[c].out = level


## COLLAPSING BRIDGE: a pit across the room (steps out at its far end) and
## over it a deck: ONE placed brick, 2 x 10 studs, resting at its ends on
## four release bricks that stand on the pit's rim under the floor's course.
## (The bond holds a course only by what is over or under it, never by what
## is beside it, and a placed brick is a brick of its own: the deck rests on
## the release bricks and nothing else.) A row of pressure tiles a stud
## before it (not next to wire: a part finds wire a course under its side)
## -> a delay of 5 -> a row of wire brick under the floor at each end,
## against the release bricks, the far one reached by a wire round the gap
## (a lane behind the left wall, a stripe down the wall at each end).
## Whoever crosses the tiles is half a second onto the deck when it drops.
## Disarm: shoot the stripe in the wall, or jump the tiles and run.
static func _make_collapsing_bridge(w, r: Dictionary, _rng: RandomNumberGenerator) -> void:
	var lng := int(r.long)
	var wire := WiringLinks.wire_material()
	var k0 := 5
	var k1 := lng - 6
	var bottom := -PIT
	var seat := -2 * COURSE    # the release bricks' course, under the floor's
	_pit(w, r, 0, WIDE - 1, k0, k1, PIT)
	_fill(w, r, 0, WIDE - 1, bottom, bottom + COURSE - 1, k1 - 2, k1, floor_material())
	_fill(w, r, 0, WIDE - 1, bottom + COURSE, bottom + 2 * COURSE - 1, k1 - 1, k1, floor_material())
	# The top step either side of the deck only: under it, the deck would
	# rest on it as well as on the release bricks (and never fall).
	_fill(w, r, 0, 1, bottom + 2 * COURSE, bottom + 3 * COURSE - 1, k1, k1, floor_material())
	_fill(w, r, 4, WIDE - 1, bottom + 2 * COURSE, bottom + 3 * COURSE - 1, k1, k1, floor_material())
	# The deck's place (the floor's course at its ends too), the seats.
	_fill(w, r, 2, 3, seat, -1, k0 - 1, k0 - 1, 0)
	_fill(w, r, 2, 3, seat, -1, k1 + 1, k1 + 1, 0)
	for k in [k0 - 2, k1 + 2]:
		_fill(w, r, 0, WIDE - 1, seat, seat + COURSE - 1, k, k, wire)
		_fill(w, r, -1, -1, seat, COURSE - 1, k, k, wire)
	_fill(w, r, -2, -2, 0, COURSE - 1, 0, k1 + 2, 0)
	_fill(w, r, -1, -1, 0, COURSE - 1, 0, 0, wire)
	_fill(w, r, -2, -2, 0, COURSE - 1, 2, 2, wire)
	for i in [2, 3]:
		_put(w, r, i, seat, k0 - 1, &"release_brick")
		_put(w, r, i, seat, k1 + 1, &"release_brick")
	# Laid now (not at the tick's end), so the deck has them to rest on.
	WiringTraps.flush(w)
	_relay(w, r, 2, 3, -COURSE, -1, k0 - 1, k1 + 1, floor_material(), true)
	for i in WIDE:
		_wire(w, r, i, 0, 0)
		_put(w, r, i, 0, 1, &"pressure_tile")
	_wire(w, r, -2, 0, 0)
	_put(w, r, -2, 0, 1, &"delay", "fwd", 5)
	for k in range(k0 - 2, k1 + 3):
		_wire(w, r, -2, 0, k)


## CRUSHER HALL: two slabs of placed bricks (a course of three 2 x 3 bricks
## under a course of two bridging them: one clutched group) hang in pockets
## of the ceiling on winches standing in niches of the side walls. A NOT
## gate keeps each winch powered (up); a row of pressure tiles under a slab
## -> a delay of 6 -> its NOT: whoever stops under it, the slab comes down
## four courses on them, and goes up again once they are off. Near the way
## out two blades swing in the walls, always (left, then right: zigzag).
static func _make_crusher_hall(w, r: Dictionary, _rng: RandomNumberGenerator) -> void:
	var wall := wall_material()
	var wire := WiringLinks.wire_material()
	var top := TALL + COURSE    # the pockets' roof
	_fill(w, r, -1, WIDE, top, top + ROOF - 1, 2, 12, wall)
	for s in [[3, -1, -2, "right"], [9, WIDE, WIDE + 1, "left"]]:
		var k: int = s[0]
		var niche: int = s[1]
		var lane: int = s[2]
		var tile_k := k + 2
		_fill(w, r, 0, WIDE - 1, TALL, top - 1, k, k + 2, 0)      # the pocket
		_fill(w, r, niche, niche, TALL, top - 1, k, k, 0)            # the winch's niche
		_fill(w, r, lane, lane, 0, top - 1, k, k, wire)               # up to the winch
		_fill(w, r, lane, lane, 0, COURSE - 1, k + 1, k + 3, 0)       # NOT, delay, wire
		_fill(w, r, niche, niche, 0, COURSE - 1, k + 3, k + 3, wire)  # through the wall
		_put(w, r, niche, TALL, k, &"winch", str(s[3]), CRUSH_TRAVEL)
		var wc := at(r, niche, TALL, k)
		if w.devices.has(wc):
			w.devices[wc]["raised"] = CRUSH_TRAVEL
		_slab(w, r, k, wall)
		_put(w, r, lane, 0, k + 1, &"not_gate", "back")
		_set_out(w, r, lane, 0, k + 1, 15)
		_put(w, r, lane, 0, k + 2, &"delay", "back", 6)
		_wire(w, r, lane, 0, k + 3)
		for i in WIDE:
			_put(w, r, i, 0, tile_k, &"pressure_tile")
			_wire(w, r, i, 0, k + 3)
	# The blades: in niches, each driven by a NOT gate behind it.
	for b in [[13, -1, -2, "right", "left"], [16, WIDE, WIDE + 1, "left", "right"]]:
		var k: int = b[0]
		_fill(w, r, b[1], b[1], 0, COURSE - 1, k, k, 0)
		_fill(w, r, b[2], b[2], 0, COURSE - 1, k, k, 0)
		_put(w, r, b[1], 0, k, &"blade", str(b[3]))
		_put(w, r, b[2], 0, k, &"not_gate", str(b[3]))
		_set_out(w, r, b[2], 0, k, 15)


## A crusher slab at k0..k0+2, laid up (its bottom course at TALL - COURSE,
## its top in the pocket), every brick laid and marked as a placed brick
## before the world hears of any (held by its winch, not by the walls).
static func _slab(w, r: Dictionary, k0: int, mat: int) -> void:
	var y0 := TALL - COURSE
	var out := {}
	for b in [[0, 1, y0], [2, 3, y0], [4, 5, y0], [1, 2, TALL], [3, 4, TALL]]:
		var bx := box(r, b[0], b[1], b[2], b[2] + COURSE - 1, k0, k0 + 2)
		out = w._merge(out, w.lay_fn.call(bx[0], bx[1], mat))
		w.mark_fn.call(bx[0], bx[1], mat)
	w._edited(out)


## THE TEMPLE RUN: from a hall at the way in, a passage three studs wide
## climbs a ramp (a plate a stud) to a landing where a boulder fills the
## passage; the way on (a door at the landing's height) is past it. Near
## the ramp's top the idol (an urn: a jug, which weighs even empty -- a
## statue may not stand on a plate) on a weight plate -> wire bricks in the
## passage's wall -> the back of a NOT gate in a niche against the boulder.
## Take the idol and the boulder is let go down the ramp, out through the
## hall; dodge into the alcove beside the way in. Leave it, and the boulder
## blocks the way on.
static func _make_temple_run(w, r: Dictionary, _rng: RandomNumberGenerator) -> void:
	var lng := int(r.long)
	var wall := wall_material()
	var wire := WiringLinks.wire_material()
	var up: int = RISE.temple_run
	var hi := TALL + up - 1      # the ceiling over the passage
	var land := lng - 3          # the landing: land .. lng - 1
	var foot := land - up        # the ramp: foot .. land - 1, a plate a stud
	_fill(w, r, -4, WIDE + 3, TALL + COURSE, hi + ROOF, -1, lng, wall)
	_fill(w, r, 0, 0, 0, hi, foot, lng - 1, wall)
	_fill(w, r, 4, WIDE - 1, 0, hi, foot, lng - 1, wall)
	_fill(w, r, 1, 3, TALL, hi, foot, lng - 1, 0)
	for k in range(foot, land):
		_fill(w, r, 1, 3, 0, k - foot, k, k, floor_material())
	_fill(w, r, 1, 3, 0, up - 1, land, lng - 1, floor_material())
	# The way out at the landing's height; the alcove.
	_fill(w, r, 1, 4, 0, hi, lng, lng, wall)
	_fill(w, r, 1, 3, up, up + DOOR_TALL - 1, lng, lng, 0)
	_fill(w, r, -2, -1, 0, DOOR_TALL - 1, 1, 2, 0)
	# The idol two studs down the ramp, its wire round to the NOT's back.
	var ik := land - 2
	var iy := ik - foot + 1          # the ramp's top there
	var cy := floori(iy / float(COURSE)) * COURSE   # its wire's course
	_put(w, r, 1, iy, ik, &"weight_plate")
	_put(w, r, 1, iy + 1, ik, &"jug")
	# The plate starts at the urn's weight: its first tick's level reaches the
	# wire only after the gates have read it, and the boulder must not go.
	_set_out(w, r, 1, iy, ik, PuzzleWeights.JUG_EMPTY)
	_fill(w, r, 0, 0, cy, cy + COURSE - 1, ik, ik + 1, wire)
	_fill(w, r, -1, -1, cy, up + COURSE - 1, ik + 1, land, wire)
	_fill(w, r, 0, 0, up, up + COURSE - 1, land, land, 0)
	_put(w, r, 0, up, land, &"not_gate", "right")
	_set_out(w, r, 0, up, land, 0)
	_put(w, r, 2, up, land + 1, &"boulder", "back")


## CAVE-IN: by the way in, a block of rock (4 x 3 studs, two courses) in a
## shaft over the corridor, an air gap round its sides, HANGING from four
## release bricks between its top and the rock over the shaft (the bond holds
## by what is over and under, never beside). Rows of wire brick across the
## shaft's top course, front and back, touch the release bricks; a ring in the
## rock joins them and comes down the left wall as a stripe. A trip string
## near the way out -> a delay of 5 -> the stripe: the release bricks let go
## and the real collapse drops the block, burying the way back.
static func _make_cave_in(w, r: Dictionary, _rng: RandomNumberGenerator) -> void:
	var wall := wall_material()
	var wire := WiringLinks.wire_material()
	var t := TALL
	var hang := t + 2 * COURSE    # the release bricks' course, over the block
	_fill(w, r, -1, WIDE, t + COURSE, t + 3 * COURSE + ROOF - 1, 0, 6, wall)
	_fill(w, r, 0, WIDE - 1, t, t + 3 * COURSE - 1, 1, 5, 0)
	_fill(w, r, 0, WIDE - 1, hang, hang + COURSE - 1, 1, 1, wire)
	_fill(w, r, 0, WIDE - 1, hang, hang + COURSE - 1, 5, 5, wire)
	_fill(w, r, -1, -1, hang, hang + COURSE - 1, 1, 6, wire)
	_fill(w, r, -1, -1, 0, hang - 1, 6, 6, wire)
	for p in [[1, 2], [WIDE - 2, 2], [1, 4], [WIDE - 2, 4]]:
		_put(w, r, p[0], hang, p[1], &"release_brick")
	WiringTraps.flush(w)
	_relay(w, r, 1, WIDE - 2, t, t + 2 * COURSE - 1, 2, 4, wall)
	# The trip, its wire back to the stripe.
	var trip := int(r.long) - 4
	_fill(w, r, -2, -2, 0, COURSE - 1, 6, trip, 0)
	_fill(w, r, -2, -2, 0, COURSE - 1, 6, 6, wire)
	_fill(w, r, -1, -1, 0, COURSE - 1, trip, trip, wire)
	_put(w, r, 0, 0, trip, &"trip_hook", "right")
	_put(w, r, WIDE - 1, 0, trip, &"trip_hook", "left")
	_put(w, r, -2, 0, 7, &"delay", "back", 5)
	for k in range(8, trip + 1):
		_wire(w, r, -2, 0, k)


## A mirror's setting ("/" 0, "\" 1, seen from above) that turns a beam going
## the room's way `from_way` to `to_way`.
static func _mirror(r: Dictionary, from_way: String, to_way: String) -> int:
	var a: Vector3i = SIDES[face(r, from_way)]
	var b: Vector3i = SIDES[face(r, to_way)]
	return 0 if WiringLaser.reflect(a, 0) == b else 1


## A turret at (i, y, k) facing `way`: players only, loaded with arrows.
static func _turret(w, r: Dictionary, i: int, y: int, k: int, way: String) -> void:
	if not _put(w, r, i, y, k, &"turret", way):
		return
	w.devices[at(r, i, y, k)]["who"] = 1
	_load(w, r, i, y, k, &"arrow", TURRET_ARROWS)


## LASER HALL: three beams across the corridor -- at shin height at k 3 and
## 12, and at chest height a beam from the left wall that a mirror in the
## right wall turns along a slot in it and a second mirror sends back across
## at k 9 (it crosses the room twice). Lasers and mirrors in niches; every
## receiver in a niche of the left wall, each into the back of a NOT gate in
## the lane behind it. The NOT gates' fronts share one wire (a wire is an OR:
## its level is the most any part gives it): a beam cut, the wire comes on --
## the alarm at the far end sounds, and four shooters behind arrow slits in
## the left wall fire across at chest height. The chest receiver's NOT is
## brought down by a column of wire brick. Disarm: shoot the shooters
## through their slits; breaking a laser or a receiver sets the trap off (its
## NOT gate comes on).
static func _make_laser_hall(w, r: Dictionary, _rng: RandomNumberGenerator) -> void:
	var wire := WiringLinks.wire_material()
	var chest := 3 * COURSE    # the high beam's lasers, mirrors, receiver
	var slit := 2 * COURSE     # the shooters' course
	var shots := [4, 7, 10, 13]
	# Niches: the shin lasers (right wall), the chest laser (left wall), the
	# mirrors and the slot between them (right wall), the receivers.
	for k in [3, 12]:
		_fill(w, r, WIDE, WIDE, 0, COURSE - 1, k, k, 0)
		_fill(w, r, -1, -2, 0, COURSE - 1, k, k, 0)
	_fill(w, r, -1, -1, chest, chest + COURSE - 1, 6, 6, 0)
	_fill(w, r, WIDE, WIDE, chest, chest + COURSE - 1, 6, 9, 0)
	_fill(w, r, -1, -2, chest, chest + COURSE - 1, 9, 9, 0)
	# The lane: its floor run (k 3 .. 13), the shooters' run, the alarm.
	_fill(w, r, -3, -3, 0, COURSE - 1, 3, 13, 0)
	_fill(w, r, -3, -3, slit, slit + COURSE - 1, shots[0], shots[-1], 0)
	for k in shots:
		_fill(w, r, -1, -2, slit, slit + COURSE - 1, k, k, 0)
	# The column of wire brick that joins the lane's runs and the chest NOT.
	_fill(w, r, -3, -3, 0, chest + COURSE - 1, 9, 9, wire)
	_put(w, r, WIDE, 0, 3, &"laser", "left")
	_put(w, r, WIDE, 0, 12, &"laser", "left")
	_put(w, r, -1, chest, 6, &"laser", "right")
	_put(w, r, WIDE, chest, 6, &"mirror", "fwd", _mirror(r, "right", "fwd"))
	_put(w, r, WIDE, chest, 9, &"mirror", "fwd", _mirror(r, "fwd", "left"))
	for p in [[0, 3], [chest, 9], [0, 12]]:
		var y: int = p[0]
		var k: int = p[1]
		_put(w, r, -1, y, k, &"laser_receiver")
		_set_out(w, r, -1, y, k, WiringLaser.LEVEL)   # lit as laid: no volley on the first tick
		_put(w, r, -2, y, k, &"not_gate", "left")
	for k in range(3, 14):
		if k != 9:
			_wire(w, r, -3, 0, k)
	for k in range(shots[0], shots[-1] + 1):
		if k != 9:
			_wire(w, r, -3, slit, k)
	for k in shots:
		if _put(w, r, -2, slit, k, &"dispenser", "right"):
			_load(w, r, -2, slit, k, &"arrow", ARROWS)
	_fill(w, r, -3, -3, 0, COURSE - 1, 14, 14, 0)
	_put(w, r, -3, 0, 14, &"alarm")


## SMOKE AND SPIKES: a row of pressure tiles at the way in. A column of wire
## brick in the left wall takes it to two lanes behind the wall: the upper
## one to two smoke vents in the wall at head height (k 3 and 9: a grey
## cloud over the corridor's first twelve studs, lingering 6 s), the lower
## one through a delay of 8 and a pulse of 20 to two pairs of spike-strip
## rows (k 6-8, 10-12) by wire bricks in the wall. On a stone pillar by the
## way out stands a turret (players only), powered always by a NOT gate in
## the wall: it cannot see through the smoke, and shoots once it thins.
## Whoever steps in is blind on the spikes for two seconds, then in the
## turret's sight. Disarm: shoot the turret, or the wire bricks.
static func _make_smoke_and_spikes(w, r: Dictionary, _rng: RandomNumberGenerator) -> void:
	var lng := int(r.long)
	var wire := WiringLinks.wire_material()
	var head := 2 * COURSE    # the vents and their lane
	_fill(w, r, -2, -2, 0, COURSE - 1, 0, 11, 0)
	_fill(w, r, -2, -2, head, head + COURSE - 1, 0, 9, 0)
	_fill(w, r, -1, -1, 0, head + COURSE - 1, 0, 0, wire)
	for i in WIDE:
		_wire(w, r, i, 0, 0)
		_put(w, r, i, 0, 1, &"pressure_tile")
	# The vents.
	for k in [3, 9]:
		_fill(w, r, -1, -1, head, head + COURSE - 1, k, k, 0)
		_put(w, r, -1, head, k, &"smoke_vent", "right", SMOKE_LINGER)
	for k in range(0, 10):
		_wire(w, r, -2, head, k)
	# The spikes: a delay, a pulse, the wire bricks, the rows.
	_wire(w, r, -2, 0, 0)
	_put(w, r, -2, 0, 1, &"delay", "fwd", 8)
	_wire(w, r, -2, 0, 2)
	_put(w, r, -2, 0, 3, &"pulse", "fwd", 20)
	for k in range(4, 12):
		_wire(w, r, -2, 0, k)
	for k in [7, 11]:
		_fill(w, r, -1, -1, 0, COURSE - 1, k, k, wire)
		for i in WIDE:
			_wire(w, r, i, 0, k)
			_put(w, r, i, 0, k - 1, &"spike_strip")
			_put(w, r, i, 0, k + 1, &"spike_strip")
	# The turret on its pillar, its NOT in a niche of the right wall.
	_fill(w, r, WIDE - 1, WIDE - 1, 0, head - 1, lng - 1, lng - 1, floor_material())
	_fill(w, r, WIDE, WIDE, head, head + COURSE - 1, lng - 1, lng - 1, 0)
	_turret(w, r, WIDE - 1, head, lng - 1, "back")
	_put(w, r, WIDE, head, lng - 1, &"not_gate", "left")
	_set_out(w, r, WIDE, head, lng - 1, 15)


## GUARD POST: a stone pillar in the middle of the room (2 x 2 studs, three
## courses), a turret on it (players only) standing on a column of wire brick
## that runs down its corner to a wire on the floor (a part finds a wire
## brick right under it; one beside it, over the pillar, would blind it that
## way). It sleeps until
## someone is inside: a row of pressure tiles at the way in -> a delay of 10
## -> the set side of a latch in the lane behind the left wall; a row at the
## way out -> its reset side. The latch's front reaches the floor's wire by
## wire bricks over it and through the wall. Run for the far door, or hide
## behind the pillar and shoot the copper.
static func _make_guard_post(w, r: Dictionary, _rng: RandomNumberGenerator) -> void:
	var lng := int(r.long)
	var wire := WiringLinks.wire_material()
	var top := 3 * COURSE   # the pillar's top: the turret's course
	var out_k := lng - 1    # the way out's wire row; its tiles a stud before
	var post := 6           # the pillar: i 2..3, k post..post + 1
	_fill(w, r, 2, 3, 0, top - 1, post, post + 1, floor_material())
	_fill(w, r, 2, 2, 0, top - 1, post, post, wire)
	_turret(w, r, 2, top, post, "back")
	_wire(w, r, 0, 0, post)
	_wire(w, r, 1, 0, post)
	# The tiles, their rows of wire, the wire bricks into the lane.
	for p in [[0, 1], [out_k, out_k - 1]]:
		var wk: int = p[0]
		_fill(w, r, -1, -1, 0, COURSE - 1, wk, wk, wire)
		for i in WIDE:
			_wire(w, r, i, 0, wk)
			_put(w, r, i, 0, int(p[1]), &"pressure_tile")
	# The lane: set from the way in (k 0 .. post - 1), reset from the way out
	# (post + 1 .. out_k), the latch between, its front over the wall.
	_fill(w, r, -2, -2, 0, COURSE - 1, 0, out_k, 0)
	_wire(w, r, -2, 0, 0)
	_put(w, r, -2, 0, 1, &"delay", "fwd", 10)
	for k in range(2, post):
		_wire(w, r, -2, 0, k)
	_put(w, r, -2, 0, post, &"latch", "left")
	for k in range(post + 1, out_k + 1):
		_wire(w, r, -2, 0, k)
	_fill(w, r, -3, -3, 0, 2 * COURSE - 1, post, post, wire)
	_fill(w, r, -2, -2, COURSE, 2 * COURSE - 1, post, post, wire)
	_fill(w, r, -1, -1, 0, 2 * COURSE - 1, post, post, wire)


# ---------------------------------------------------------------------------
# Taking a room away (the trap stone laying another kind)

# ---------------------------------------------------------------------------
# Tracks (step D7)

## A deck that drops lets go this many ticks after a cart crosses its detector
## (about a second and a half: a cart pushed in has rolled onto it, most often
## to its rails' end).
const DECK_DELAY := 15
## How long (ticks) the release bricks are let go, whatever the cart's speed:
## a cart crossing the detector fast gave a tick or two, the bricks came back
## two seconds later, and the terrain's collapse (which may wait up to 2 s to
## let a piece go) never dropped the deck (the gate, 2026-12-21).
const DECK_HOLD := 40
## The wrong turn's line (and its deck's first column): on an even stud, as
## the last ride's (2): a deck at 3..4 never fell in the real ground.
const TURN_I := 4


## A cart on the room's rail at (i, y, k), going `way`; kept in its `carts`.
static func _cart(w, r: Dictionary, i: int, y: int, k: int, way := "fwd") -> void:
	var c := at(r, i, y, k)
	var d: Vector3i = SIDES[face(r, way)]
	if w.place_cart(c, d) == null:
		misses.append([int(r.id), "cart", c])
		return
	r.carts.append({"at": c, "dir": d})


## Rails (parts of the stock) from (i, y, k0) to (i, y, k1).
static func _rails(w, r: Dictionary, i: int, y: int, k0: int, k1: int, item := &"rail") -> void:
	for k in range(k0, k1 + 1):
		_put(w, r, i, y, k, item)


## Steps up out of a pit's far end (k1): a course a stud, the top one only
## at the columns `tops` (under a deck it would hold the deck up).
static func _pit_steps(w, r: Dictionary, k1: int, tops: Array) -> void:
	var bottom := -PIT
	_fill(w, r, 0, WIDE - 1, bottom, bottom + COURSE - 1, k1 - 2, k1, floor_material())
	_fill(w, r, 0, WIDE - 1, bottom + COURSE, bottom + 2 * COURSE - 1, k1 - 1, k1, floor_material())
	for i in tops:
		_fill(w, r, int(i), int(i), bottom + 2 * COURSE, bottom + 3 * COURSE - 1, k1, k1, floor_material())


## Spike strips on a pit's floor, always up (a NOT gate with nothing at its
## back, as the crumbling bridge's): rows at k a + 1 and a + 3.
static func _pit_spikes(w, r: Dictionary, a: int) -> void:
	var bottom := -PIT
	_put(w, r, 0, bottom, a, &"not_gate", "fwd")
	_wire(w, r, 0, bottom, a + 1)
	for i in WIDE:
		_wire(w, r, i, bottom, a + 2)
		_put(w, r, i, bottom, a + 3, &"spike_strip")
	for i in range(1, WIDE):
		_put(w, r, i, bottom, a + 1, &"spike_strip")


## A DECK THAT DROPS (the collapsing bridge's way): ONE placed brick
## (i0..i1, the floor's course, k0 - 1..k1 + 1) over the pit k0..k1, resting
## at its ends on release bricks under the floor's course. A detector rail at
## (det_i, 0, kd) lets them go DECK_DELAY ticks after a cart crosses it, for
## DECK_HOLD ticks: wire tiles from it to the wall `wall_i`, a wire brick
## through the wall, in the lane `lane_i` behind it a pulse, a delay and wire
## tiles to the far end, down a wire
## brick column there to a strip of wire brick in the wall at the release
## bricks' course along the pit's side, and rows across under each end
## against the release bricks. Shoot the strip in the pit's side to disarm it.
static func _drop_deck(w, r: Dictionary, i0: int, i1: int, k0: int, k1: int, wall_i: int, lane_i: int, kd: int,
		det_i: int) -> void:
	var wire := WiringLinks.wire_material()
	var seat := -2 * COURSE
	var lo_i := mini(i0, wall_i)
	var hi_i := maxi(i1, wall_i)
	# The release bricks' seats (the floor's course over them too).
	_fill(w, r, i0, i1, seat, -1, k0 - 1, k0 - 1, 0)
	_fill(w, r, i0, i1, seat, -1, k1 + 1, k1 + 1, 0)
	for k in [k0 - 2, k1 + 2]:
		_fill(w, r, lo_i, hi_i, seat, seat + COURSE - 1, k, k, wire)
	_fill(w, r, wall_i, wall_i, seat, seat + COURSE - 1, k0 - 2, k1 + 2, wire)
	_fill(w, r, wall_i, wall_i, seat, COURSE - 1, k1 + 2, k1 + 2, wire)
	# From the detector to the lane, the lane to the far end.
	var step := 1 if wall_i > det_i else -1
	var i := det_i + step
	while i != wall_i:
		_wire(w, r, i, 0, kd)
		i += step
	_fill(w, r, wall_i, wall_i, 0, COURSE - 1, kd, kd, wire)
	_fill(w, r, lane_i, lane_i, 0, COURSE - 1, kd, k1 + 2, 0)
	_wire(w, r, lane_i, 0, kd)
	_put(w, r, lane_i, 0, kd + 1, &"pulse", "fwd", DECK_HOLD)
	_put(w, r, lane_i, 0, kd + 2, &"delay", "fwd", DECK_DELAY)
	_fill(w, r, lane_i, lane_i, 0, COURSE - 1, kd + 3, kd + 3, wire)
	for k in range(kd + 4, k1 + 3):
		_wire(w, r, lane_i, 0, k)
	for c in range(i0, i1 + 1):
		_put(w, r, c, seat, k0 - 1, &"release_brick")
		_put(w, r, c, seat, k1 + 1, &"release_brick")
	# Laid now (not at the tick's end), so the deck has them to rest on.
	WiringTraps.flush(w)
	_relay(w, r, i0, i1, -COURSE, -1, k0 - 1, k1 + 1, floor_material(), true)


## MINE TRACK (not a trap: a dungeon's way between two trap rooms). Rails
## along the room on its floor and over a HUMP in their bed (a course up, two,
## then down again: slopes); a cart waits at a STOP rail by the way in, a
## BUTTON beside it (reached from the seat), five BOOSTERS after it kept
## powered (a NOT gate with nothing at its back), and a stop rail at the far
## end, a station. Get in, press the button: out at 1.5 m/s, the boosters
## take it to 6, over the hump, held at the far end.
static func _make_mine_track(w, r: Dictionary, _rng: RandomNumberGenerator) -> void:
	var lng := int(r.long)
	var bed := floor_material()
	_fill(w, r, 2, 2, 0, COURSE - 1, 9, 20, bed)
	_fill(w, r, 2, 2, COURSE, 2 * COURSE - 1, 10, 19, bed)
	_put(w, r, 1, 0, 2, &"not_gate", "fwd")
	for k in range(3, 8):
		_wire(w, r, 1, 0, k)
	_put(w, r, 2, 0, 1, &"rail")
	_put(w, r, 2, 0, 2, &"stop_rail")
	_rails(w, r, 2, 0, 3, 7, &"booster_rail")
	_put(w, r, 2, 0, 8, &"rail")
	_put(w, r, 2, COURSE, 9, &"rail")
	_rails(w, r, 2, 2 * COURSE, 10, 19)
	_put(w, r, 2, COURSE, 20, &"rail")
	_rails(w, r, 2, 0, 21, lng - 4)
	_put(w, r, 2, 0, lng - 3, &"stop_rail")
	_put(w, r, 2, 0, lng - 2, &"rail")
	_put(w, r, 3, 0, 2, &"button")
	_cart(w, r, 2, 0, 2)


## THE LAST RIDE: rails along a dark hall onto a deck over a pit, ending
## halfway across it. A cart pushed in (or ridden, W) rolls on to the rails'
## end and stops there, over the spikes -- and a detector rail it crossed
## lets the deck go (_drop_deck): deck, rails, cart and rider into the pit.
## Walking, the deck is safe (a detector feels carts only); steps up out of
## the pit's far end.
static func _make_last_ride(w, r: Dictionary, _rng: RandomNumberGenerator) -> void:
	var lng := int(r.long)
	var k0 := 9
	var k1 := lng - 5
	var kd := k0 - 4
	var stop := k0 + 4
	_pit(w, r, 0, WIDE - 1, k0, k1, PIT)
	_pit_steps(w, r, k1, [0, 1, 4, 5])
	_pit_spikes(w, r, stop - 3)
	_drop_deck(w, r, 2, 3, k0, k1, -1, -2, kd, 2)
	_rails(w, r, 2, 0, 1, kd - 1)
	_put(w, r, 2, 0, kd, &"detector_rail")
	_rails(w, r, 2, 0, kd + 1, stop)
	_cart(w, r, 2, 0, 1)


## THE WRONG TURN: a cart at a stop rail (a button beside it, a booster
## after), a DETECTOR rail, then a SWITCH rail at a fork. Straight on, the
## line crosses a pit on a deck that holds (one placed brick on the rims) to a
## station at the far end; the turn goes over to the right and onto a deck
## that drops (_drop_deck, its own detector), its line at i = TURN_I. The first detector counts the
## carts (a counter of 3 -> a pulse of 20 -> the switch): two go straight on,
## the third takes the turn. Walk over on the left deck.
static func _make_wrong_turn(w, r: Dictionary, _rng: RandomNumberGenerator) -> void:
	var lng := int(r.long)
	var k0 := 12
	var k1 := lng - 5
	var sw := 9
	var stop := k0 + 4
	_pit(w, r, 0, WIDE - 1, k0, k1, PIT)
	_pit_steps(w, r, k1, [2, 3])
	_pit_spikes(w, r, k0 + 1)
	# The deck that holds: one placed brick resting on the pit's rims.
	_relay(w, r, 0, 1, -COURSE, -1, k0 - 1, k1 + 1, floor_material(), true)
	_drop_deck(w, r, TURN_I, TURN_I + 1, k0, k1, WIDE, WIDE + 1, sw + 1, TURN_I)
	# The start: a booster kept powered, the button.
	_put(w, r, 2, 0, 2, &"not_gate", "fwd")
	_wire(w, r, 2, 0, 3)
	# The count: detector -> counter 3 -> pulse 20 -> the switch's side.
	_wire(w, r, 0, 0, 5)
	_put(w, r, 0, 0, 6, &"counter", "fwd", 3)
	_wire(w, r, 0, 0, 7)
	_put(w, r, 0, 0, 8, &"pulse", "fwd", 20)
	_wire(w, r, 0, 0, sw)
	_put(w, r, 1, 0, 1, &"rail")
	_put(w, r, 1, 0, 2, &"stop_rail")
	_put(w, r, 1, 0, 3, &"booster_rail")
	_put(w, r, 1, 0, 4, &"rail")
	_put(w, r, 1, 0, 5, &"detector_rail")
	_rails(w, r, 1, 0, 6, sw - 1)
	_put(w, r, 1, 0, sw, &"switch_rail")
	_rails(w, r, 1, 0, sw + 1, lng - 4)
	_put(w, r, 1, 0, lng - 3, &"stop_rail")
	_put(w, r, 1, 0, lng - 2, &"rail")
	# The turn: across to the right, on along it onto the dropping deck.
	for i in range(2, TURN_I + 1):
		_rails(w, r, i, 0, sw, sw)
	_put(w, r, TURN_I, 0, sw + 1, &"detector_rail")
	_rails(w, r, TURN_I, 0, sw + 2, stop)
	_put(w, r, 0, 0, 2, &"button")
	_cart(w, r, 1, 0, 2)


## THE ENTRY: a plain hall, the dungeon's way in (its trap stone in front).
## Two pillars either side of the way through, a course short of the roof.
static func _make_entry(w, r: Dictionary, _rng: RandomNumberGenerator) -> void:
	var wall := wall_material()
	var lng := int(r.long)
	for k in [2, lng - 3]:
		_fill(w, r, 0, 0, 0, TALL - COURSE - 1, k, k, wall)
		_fill(w, r, WIDE - 1, WIDE - 1, 0, TALL - COURSE - 1, k, k, wall)


## The vault's plan (Docs/MineWiring.md 46.9): the solve brick at (VB, 1) in
## the middle of the near aisle, its puzzle site (PuzzleSites.SIZE square)
## from k 3, the vault wall across at VK with its door (2 studs, a receiver
## on the site's channel in a niche beside it), the chamber past it with the
## locked chest and a second receiver touching it.
const VAULT_WALL := 24
const DOOR_PLATES := 14
## A dungeon's vault: what the trap rooms guard. Its record's `vault`:
## {puzzle, difficulty, rooms (trap rooms before it), site, chest}.
static func _make_vault(w, r: Dictionary, rng: RandomNumberGenerator) -> void:
	var v: Dictionary = r.get("vault", {})
	r["vault"] = v
	var wd := int(r.wide)
	var wall := wall_material()
	@warning_ignore("integer_division")
	var vb := wd / 2 - 1
	var vk := VAULT_WALL
	# The vault wall, its door gap and the receiver's niche.
	_fill(w, r, 0, wd - 1, 0, TALL - 1, vk, vk, wall)
	_fill(w, r, vb, vb + 1, 0, DOOR_PLATES - 1, vk, vk, 0)
	_fill(w, r, vb - 1, vb - 1, 0, COURSE - 1, vk, vk, 0)
	var ch := free_channel(w)
	_put(w, r, vb, 0, vk, &"door", "fwd")
	_put(w, r, vb - 1, 0, vk, &"wire_receiver", "fwd", ch)
	# The chest in the chamber's middle (a chest stands on its own 2-stud
	# grid), a receiver on the channel touching it on its door side.
	var cell := at(r, vb, 0, vk + 3)
	var block := MineChests.block_of(cell)
	var lo := Vector3i(block.x * MineChests.STUDS, block.y, block.z * MineChests.STUDS)
	var back: Vector3i = SIDES[face(r, "back")]
	var recv := lo + Vector3i(-1 if back.x < 0 else (MineChests.STUDS if back.x > 0 else 0), 0,
			-1 if back.z < 0 else (MineChests.STUDS if back.z > 0 else 0))
	_put_at(w, r, recv, &"wire_receiver", face(r, "fwd"), ch)
	var chests = w._chests() if w.has_method("_chests") else null
	v["chest"] = ""
	if chests != null:
		var key := MineChests.key_of(block)
		if chests.chests.has(key):
			chests.remove(key)
		if chests.place(block, roll_loot(int(r.seed), int(v.get("rooms", 2))), true, &"locked_chest"):
			v["chest"] = key
		else:
			misses.append([int(r.id), "locked_chest", lo])
	# The puzzle: a solve brick on its channel, the site laid by its kind.
	var kind := str(v.get("puzzle", ""))
	if not VAULT_PUZZLES.has(kind):
		kind = str(VAULT_PUZZLES[rng.randi_range(0, VAULT_PUZZLES.size() - 1)])
	v["puzzle"] = kind
	v["site"] = 0
	if _put(w, r, vb, 0, 1, &"solve_brick", "fwd", ch, true):
		var sid: int = PuzzleSites.make_site(w, at(r, vb, 0, 1), face(r, "fwd"), kind, int(r.seed),
				int(v.get("difficulty", 1)))
		v["site"] = sid
		_guard(w, r)
		w.sites[sid]["dungeon"] = true
	# The chamber held by the seal with the site (wall, door's wall, floor,
	# roof): the way in is the puzzle, not a pickaxe round the door.
	PuzzleSites.reseal(w)


## The vault's chamber as a box the seal holds while its site is unsolved
## (PuzzleSites.reseal reads a site's `guard`).
static func _guard(w, r: Dictionary) -> void:
	var v: Dictionary = r.get("vault", {})
	var sid := int(v.get("site", 0))
	if not w.sites.has(sid):
		return
	var b := box(r, -1, int(r.wide), -COURSE, TALL + ROOF - 1, VAULT_WALL, int(r.long))
	w.sites[sid]["guard"] = [[b[0], b[1]]]


## The puzzle kinds a vault may hold: the small sites that lay on a plain
## floor (no water, not the rooms).
const VAULT_PUZZLES := ["combination", "lights_out", "light_once", "order", "simon", "sliding", "hold_down",
		"sum", "shape", "knight", "queens", "point", "mirrors", "weights", "circuit_read", "circuit_fix", "sokoban"]


## A channel no solve brick, transmitter or site uses (as a solve brick a
## player places gets: PuzzleSites.on_place).
static func free_channel(w) -> int:
	var used := {}
	for k in w.devices:
		var e: Dictionary = w.devices[k]
		if e.item == &"wire_transmitter" or e.item == &"solve_brick":
			used[int(e.setting)] = true
	for id in w.sites:
		used[int(w.sites[id].channel)] = true
	var ch := 9
	while used.has(ch) and ch < 63:
		ch += 1
	return ch


## THE VAULT'S LOOT (content/base/data/loot/dungeon_vault.json; a pack's own
## file of that name replaces it): `always` and `rolls` draws from `pool` by
## weight, more for a longer dungeon (`per_room` a trap room). Same seed, same
## loot. No guns: those are the weapons area's (LootRoller). Returns the
## chest's slots.
const LOOT_FILE := "data/loot/dungeon_vault.json"
static func roll_loot(sd: int, rooms: int) -> Array:
	var slots := Inventory._empty(Inventory.CHEST_SIZE)
	var t := loot_table()
	if t.is_empty():
		return slots
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(["vault_loot", sd])
	var got: Array = []
	for e in t.get("always", []):
		got.append(_draw(e, rng))
	var pool: Array = t.get("pool", [])
	var sum := 0.0
	for e in pool:
		sum += maxf(float(e.get("weight", 1)), 0.0)
	var roll: Dictionary = t.get("rolls", {})
	var n := int(roll.get("base", 3)) + int(roll.get("per_room", 1)) * rooms
	for i in n:
		if sum <= 0.0:
			break
		var x := rng.randf() * sum
		for e in pool:
			x -= maxf(float(e.get("weight", 1)), 0.0)
			if x < 0.0:
				got.append(_draw(e, rng))
				break
	var at_slot := 0
	for st in got:
		if st == null or at_slot >= slots.size():
			continue
		slots[at_slot] = st
		at_slot += 1
	return slots


## One entry of the table drawn: an ItemStack, or null for an unknown item.
static func _draw(e, rng: RandomNumberGenerator):
	if not e is Dictionary or not ItemCatalog.has(StringName(str(e.get("item", "")))):
		return null
	var id := StringName(str(e.item))
	var cap := maxi(int(ItemCatalog.get_def(id).get("max_stack", 64)), 1)
	var n := clampi(rng.randi_range(int(e.get("min", 1)), maxi(int(e.get("max", 1)), int(e.get("min", 1)))), 1, cap)
	return ItemStack.make(id, n)


static var _loot := {}
static func loot_table() -> Dictionary:
	if _loot.is_empty():
		var path := ContentPacks.resolve(LOOT_FILE)
		if path != "":
			var d = JSON.parse_string(FileAccess.get_file_as_string(path))
			if d is Dictionary:
				_loot = d
	return _loot


# ---------------------------------------------------------------------------
# Dungeons (Docs/MineWiring.md 46.2, 46.9, step D6)

## The trap kinds by how hard they are: a dungeon draws its rooms from these,
## harder deeper in.
const TIERS := [["spike_corridor", "arrow_wall", "third_step", "guard_post"],
		["crumbling_bridge", "slide", "laser_hall", "smoke_and_spikes", "cave_in", "last_ride"],
		["collapsing_bridge", "crusher_hall", "temple_run", "wrong_turn"]]
## A mine track between two trap rooms: this share of the gaps, at most
## MAX_TRACKS a dungeon (step D7).
const TRACK_CHANCE := 0.35
const MAX_TRACKS := 2
const MIN_TRAPS := 2
const MAX_TRAPS := 5
## Dungeons laid, and pieces laid (the probe, the gate).
static var dungeons_made := 0
static var pieces_laid := 0


## A dungeon's plan from its seed: its kinds in order (the entry, 2-5 trap
## rooms, the vault), its vault's puzzle and difficulty.
static func plan(sd: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(["dungeon", sd])
	var n := rng.randi_range(MIN_TRAPS, MAX_TRAPS)
	var kinds := ["entry"]
	for j in n:
		# The tier by how deep: the first room of the easy ones, the last of
		# the hardest a dungeon this long reaches.
		@warning_ignore("integer_division")
		var tier := clampi(j * TIERS.size() / n + (1 if n <= 2 and j == n - 1 else 0), 0, TIERS.size() - 1)
		var pool: Array = (TIERS[tier] as Array).filter(func(k): return not kinds.has(k))
		if pool.is_empty():
			pool = TIERS[tier]
		kinds.append(str(pool[rng.randi_range(0, pool.size() - 1)]))
	kinds.append("vault")
	var puzzle := str(VAULT_PUZZLES[rng.randi_range(0, VAULT_PUZZLES.size() - 1)])
	# Mine tracks between some trap rooms (step D7), drawn last: trap room m
	# is kinds[m + 1], so one before it goes in at m + 1 (from the deepest
	# gap back, the earlier indices unmoved).
	var tracks := 0
	var m := n - 1
	while m >= 1:
		if tracks < MAX_TRACKS and rng.randf() < TRACK_CHANCE:
			kinds.insert(m + 1, "mine_track")
			tracks += 1
		m -= 1
	return {"kinds": kinds, "traps": n, "tracks": tracks, "puzzle": puzzle,
			"difficulty": 0 if n <= 2 else (1 if n <= 4 else 2)}


## Where the room after a `prev` room (at `o`, facing `f`) starts for a
## `next` kind: past its way out, its door on the same line, as much higher
## as the room climbs (RISE).
static func next_origin(o: Vector3i, f: int, prev: String, next: String) -> Vector3i:
	var r := {"origin": o, "facing": f}
	@warning_ignore("integer_division")
	var di := (wide_of(prev) - wide_of(next)) / 2
	return at(r, di, int(RISE.get(prev, 0)), int(LONG[prev]) + 1)


## A dungeon planned from `sd`, its entry at `origin` facing `f`, its pieces
## laid one a tend (`_tend_dungeons`), never all in one frame. Returns its id.
static func make_dungeon(w, origin: Vector3i, f: int, sd: int, stone := NO_STONE) -> int:
	var id := 1
	while w.dungeons.has(id):
		id += 1
	var p := plan(sd)
	var pieces := []
	var o := origin
	var kinds: Array = p.kinds
	for j in kinds.size():
		if j > 0:
			o = next_origin(o, f, str(kinds[j - 1]), str(kinds[j]))
		pieces.append([str(kinds[j]), o])
	w.dungeons[id] = {"id": id, "seed": sd, "facing": clampi(f, 0, 3), "stone": stone, "pieces": pieces,
			"next": 0, "rooms": [], "puzzle": str(p.puzzle), "difficulty": int(p.difficulty), "traps": int(p.traps)}
	dungeons_made += 1
	w._logic_dirty = true
	w._changed()
	return id


## Is a dungeon still being laid?
static func laying(w) -> bool:
	for id in w.dungeons:
		var g: Dictionary = w.dungeons[id]
		if int(g.next) < (g.pieces as Array).size():
			return true
	return false


## One piece of one dungeon laid (the tick's tend). True if one was.
static func _tend_dungeons(w) -> bool:
	for id in w.dungeons:
		var g: Dictionary = w.dungeons[id]
		var j := int(g.next)
		if j >= (g.pieces as Array).size():
			continue
		var pc: Array = g.pieces[j]
		var kind := str(pc[0])
		var extra := {"dungeon": int(id), "depth": j}
		if kind == "vault":
			extra["vault"] = {"puzzle": str(g.puzzle), "difficulty": int(g.difficulty), "rooms": int(g.traps)}
		var rid := make_room(w, pc[1], int(g.facing), kind, absi(hash([int(g.seed), j])) % 100000, NO_STONE, extra)
		g.rooms.append(rid)
		g.next = j + 1
		pieces_laid += 1
		if int(g.next) >= (g.pieces as Array).size():
			say(w, "[the dungeon is laid: %d trap rooms, then the vault]" % int(g.traps))
		return true
	return false


## A dungeon taken: its rooms (and so its vault's site and chest) and the
## record. Its ground stays.
static func take_dungeon(w, id: int) -> void:
	var g: Dictionary = w.dungeons.get(id, {})
	if g.is_empty():
		return
	for rid in g.rooms:
		take_room(w, int(rid))
	w.dungeons.erase(id)


## The dungeon laid from the trap stone at `c`, or 0.
static func dungeon_of_stone(w, c: Vector3i) -> int:
	for id in w.dungeons:
		if w.dungeons[id].stone == c:
			return int(id)
	return 0


## Its parts and wire taken (nothing dropped) and the record gone. Its
## ground stays: the next room laid there cuts its own.
static func take_room(w, id: int) -> void:
	var r: Dictionary = w.rooms.get(id, {})
	if r.is_empty():
		return
	# A vault's site and chest first: the site's seal holds its parts.
	var v: Dictionary = r.get("vault", {})
	if w.sites.has(int(v.get("site", 0))):
		PuzzleSites.remove_site(w, int(v.site))
	var chests = w._chests() if w.has_method("_chests") else null
	if chests != null and str(v.get("chest", "")) != "":
		chests.remove(str(v.chest))
	# Its carts, wherever on its rails they stand (nothing dropped).
	for k in w.carts.duplicate():
		if is_instance_valid(k) and (w.room_parts.get(k.cell, 0) == id or _inside(k.cell, r.lo, r.hi)):
			w.remove_cart(k, false)
	_taking = true
	for e: Dictionary in r.stock:
		if w.devices.has(e.at) and String(w.devices[e.at].item) == str(e.item):
			w.remove_device(e.at, false)
		w.room_parts.erase(e.at)
	_taking = false
	for c: Vector3i in r.cables:
		if w.cables.has(c):
			w.remove_cable(c, false)
	w.rooms.erase(id)


# ---------------------------------------------------------------------------
# Re-arming (Docs/MineWiring.md 46.2, step D2)

static func _inside(c: Vector3i, lo: Vector3i, hi: Vector3i) -> bool:
	return c.x >= lo.x and c.x <= hi.x and c.y >= lo.y and c.y <= hi.y and c.z >= lo.z and c.z <= hi.z


## The room a part at `c` belongs to (as laid), or 0.
static func room_at(w, c: Vector3i) -> int:
	return int(w.room_parts.get(c, 0))


## A room's part at `c` used itself up (a crumble tile fell, a charge went
## off, a boulder was let go): it comes back when the room re-arms. Called
## by the part's own code just before it takes itself away.
static func spend(w, c: Vector3i) -> void:
	var id := room_at(w, c)
	if id == 0 or not w.rooms.has(id):
		return
	w.rooms[id].spent[c] = true
	w.rooms[id].broken.erase(c)


## A device is taken away (MineWiring.remove_device): a room's part that did
## not spend itself was broken by someone -- it never comes back.
static func on_remove(w, c: Vector3i, _d: Dictionary) -> void:
	if _taking:
		return
	var id := room_at(w, c)
	if id == 0 or not w.rooms.has(id):
		return
	var r: Dictionary = w.rooms[id]
	if r.spent.has(c):
		return
	# A part resting on what the trap drops (a rail on a deck) fell with it:
	# the trap's doing, it comes back.
	if _on_relay(r, c):
		r.spent[c] = true
	else:
		r.broken[c] = true


## Does plate cell `c` stand on one of room `r`'s relay boxes (what its trap
## drops and lays again)?
static func _on_relay(r: Dictionary, c: Vector3i) -> bool:
	var d := c + Vector3i.DOWN
	for e: Array in r.get("relay", []):
		var lo: Vector3i = e[0]
		var hi: Vector3i = e[1]
		if d.x >= lo.x and d.x <= hi.x and d.y >= lo.y and d.y <= hi.y and d.z >= lo.z and d.z <= hi.z:
			return true
	return false


## A room's release brick at `c` lets go: what its trap drops (its relay
## boxes: a deck, a roof's block) is handed to the terrain's collapse whole,
## with the release brick's own edit. Left to the edits alone, a deck's two
## ends were surveyed apart (more than the collapse's merge gap between them)
## and each survey held what reached past it: the wrong turn's deck never
## fell (the gate, 2026-12-21).
static func dropping(w, c: Vector3i) -> void:
	var id := room_at(w, c)
	if id == 0 or not w.rooms.has(id) or w.host == null:
		return
	var col = w.host.get("collapse")
	if col == null or not col.has_method("queue"):
		return
	for e: Array in w.rooms[id].get("relay", []):
		col.queue({"box_lo": e[0], "box_hi": e[1]})


## A cart whose rail is gone is being taken off (MineWiring.step_carts): if
## its rail was a room's and the trap took it (spent: it fell with a deck),
## the room has it back when it re-arms. True then (no item is dropped).
static func cart_gone(w, cart) -> bool:
	var id := room_at(w, cart.cell)
	if id == 0 or not w.rooms.has(id):
		return false
	var r: Dictionary = w.rooms[id]
	if not r.spent.has(cart.cell) or (r.get("carts", []) as Array).is_empty():
		return false
	r["cart_spent"] = true
	return true


## Does room `r` want re-arming: a part spent, a stocked shooter short?
static func needs(w, r: Dictionary) -> bool:
	if not (r.spent as Dictionary).is_empty() or bool(r.get("cart_spent", false)):
		return true
	if not _gone(w, r).is_empty():
		return true
	for e: Dictionary in r.stock:
		if not e.has("slots") or not w.devices.has(e.at):
			continue
		var d: Dictionary = w.devices[e.at]
		if String(d.item) != str(e.item):
			continue
		var want: Array = e.slots[0]
		var slots: Array = d.get("slots", [])
		var s = slots[0] if not slots.is_empty() else null
		if s == null or (s as ItemStack).is_empty() or String(s.id) != str(want[0]) or int(s.count) < int(want[1]):
			return true
	return false


## Any room waiting to re-arm (the wiring keeps ticking: MineWiring._live).
static func waiting(w) -> bool:
	if laying(w):
		return true
	for id in w.rooms:
		if needs(w, w.rooms[id]):
			return true
	return false


## Each tick: a room that wants re-arming, with no player within AWAY_M for
## AWAY_TICKS, re-arms -- while a player is within LOADED_M (its ground
## loaded; with no player known, at once).
static func tend(w) -> void:
	if not w.dungeons.is_empty():
		_tend_dungeons(w)
	if w.rooms.is_empty():
		return
	var player := Vector3.INF
	var asked := false
	for id in w.rooms.keys():
		var r: Dictionary = w.rooms[id]
		if not needs(w, r):
			r.away = 0
			continue
		if not asked:
			player = PuzzleBlocks._player(w)
			asked = true
		var dist := INF
		if player != Vector3.INF:
			var mid := (Vector3(r.lo) + Vector3(r.hi) + Vector3.ONE) * 0.5
			dist = Vector2(mid.x * float(w._stud) - player.x, mid.z * float(w._stud) - player.z).length()
		if dist < PuzzleSites.AWAY_M:
			r.away = 0
			continue
		r.away = int(r.away) + 1
		if int(r.away) >= PuzzleSites.AWAY_TICKS and (player == Vector3.INF or dist <= PuzzleSites.LOADED_M):
			rearm(w, int(id))


## The cells of a room's relay boxes that are air with no part in them: what
## the trap dropped (a bridge's deck, a roof's block) and nothing stands in.
static func _gone(w, r: Dictionary) -> Array:
	var out := []
	for e: Array in r.get("relay", []):
		var lo: Vector3i = e[0]
		var hi: Vector3i = e[1]
		var cells := []
		var whole := true
		for x in range(lo.x, hi.x + 1):
			for z in range(lo.z, hi.z + 1):
				for y in range(lo.y, hi.y + 1):
					var c := Vector3i(x, y, z)
					if not w._solid(c) and w._device_at(c) == null:
						cells.append([c, int(e[2])])
					else:
						whole = false
		if e.size() > 3 and bool(e[3]):
			# One placed brick: back only when all of it is gone (whole), as
			# one brick again.
			if whole and not cells.is_empty():
				out.append([lo, int(e[2]), hi])
		else:
			out.append_array(cells)
	return out


## Is one of the room's release bricks let go (or not yet laid)? Its relay
## waits for them: they hold what it lays.
static func _released(w, r: Dictionary) -> bool:
	for e: Dictionary in r.stock:
		if str(e.item) == "release_brick" and w.devices.has(e.at):
			var d: Dictionary = w.devices[e.at]
			if bool(d.on) or bool(d.get("pending", false)):
				return true
	return false


## Would part `item` placed at `c` go off at once (a boulder powered or with
## nothing under it: the idol it guarded is gone)?
static func _would_go(w, c: Vector3i, item: String) -> bool:
	if item == "boulder":
		return w.power_in(c) > 0 or WiringBoulder.loose(w, c)
	return false


## The room as its trap left it put back: its spent parts placed again where
## nothing stands in their way (a part that cannot go stays spent), its
## shooters filled to their stock. Broken parts stay gone.
static func rearm(w, id: int) -> void:
	var r: Dictionary = w.rooms.get(id, {})
	if r.is_empty():
		return
	_place_spent(w, r, id)
	# What the trap dropped, laid again where it is air -- once its release
	# bricks hold again.
	var gone := _gone(w, r)
	if not gone.is_empty() and not _released(w, r):
		var res := {}
		for g: Array in gone:
			var hi: Vector3i = g[2] if g.size() > 2 else g[0]
			res = w._merge(res, w.lay_fn.call(g[0], hi, int(g[1])))
			if g.size() > 2:
				w.mark_fn.call(g[0], hi, int(g[1]))
		w._edited(res)
		# What rests on it (a deck's rails), now that it is there.
		_place_spent(w, r, id)
	# Its carts the trap took, back on their rails (D7).
	if bool(r.get("cart_spent", false)):
		var all := true
		for e: Dictionary in r.carts:
			var here := false
			for k in w.carts:
				if is_instance_valid(k) and k.cell == e.at:
					here = true
			if not here and w.place_cart(e.at, e.dir) == null:
				all = false
		if all:
			r.cart_spent = false
	for e: Dictionary in r.stock:
		var c: Vector3i = e.at
		if e.has("slots") and w.devices.has(c) and String(w.devices[c].item) == str(e.item) and not r.broken.has(c):
			var want: Array = e.slots[0]
			w.devices[c].slots[0] = ItemStack.make(StringName(str(want[0])), int(want[1]))
	r.away = 0
	r.sprung = false
	rearmed += 1
	w._logic_dirty = true
	w._changed()


## The room's spent parts placed again where nothing stands in their way (a
## part that cannot go stays spent). Passes until nothing more comes back: a
## crumble walkway is held tile by tile, from whichever end still stands.
static func _place_spent(w, r: Dictionary, id: int) -> void:
	var placed := true
	while placed:
		placed = false
		for e: Dictionary in r.stock:
			var c: Vector3i = e.at
			if r.spent.has(c) and not w.devices.has(c):
				if w.place_device(c, StringName(str(e.item)), false, false, int(e.facing), int(e.setting)):
					if _would_go(w, c, str(e.item)):
						# Its trigger is gone for good (the idol taken): the
						# trap is spent for good, as if broken.
						_taking = true
						w.remove_device(c, false)
						_taking = false
						r.spent.erase(c)
						r.broken[c] = true
						continue
					w.room_parts[c] = id
					r.spent.erase(c)
					placed = true
			elif r.spent.has(c) and w.devices.has(c) and String(w.devices[c].item) == str(e.item):
				r.spent.erase(c)


## The room laid from the trap stone at `c` (its record's `stone`), or 0.
static func room_of_stone(w, c: Vector3i) -> int:
	for id in w.rooms:
		if w.rooms[id].stone == c:
			return int(id)
	return 0


# ---------------------------------------------------------------------------
# The trap stone

## Where the room of a trap stone at `c` facing `f` starts: its entrance two
## studs past the stone, the door's middle on the stone's middle, its floor
## on the course line nearest the stone's foot.
static func origin_for(c: Vector3i, f: int) -> Vector3i:
	var fwd := SIDES[f]
	var right := SIDES[_right_of(f)]
	@warning_ignore("integer_division")
	var o: Vector3i = c + fwd * 4 - right * (WIDE / 2 - 1)
	o.y = roundi(c.y / float(COURSE)) * COURSE
	return o


## Placed by a player (not a restore): its room, the first kind (or the one
## `setting` names).
static func on_place(w, c: Vector3i, d: Dictionary, force: bool) -> void:
	if not is_stone(d.item) or force:
		return
	var k := clampi(int(d.setting), 0, KINDS.size() - 1)
	d.setting = k
	make_room(w, origin_for(c, int(d.facing)), int(d.facing), str(KINDS[k]), _seed_at(c), c)


static func _seed_at(c: Vector3i) -> int:
	return absi(hash([c.x, c.y, c.z])) % 100000


## RMB: the next kind, laid again in the same place. Shift + RMB: a whole
## dungeon instead (an entry, 2-5 trap rooms, the vault), a new one each time.
static func use(w, c: Vector3i, d: Dictionary, how: String) -> bool:
	var old := room_of_stone(w, c)
	if old != 0:
		take_room(w, old)
	var od := dungeon_of_stone(w, c)
	if od != 0:
		take_dungeon(w, od)
	if how == "use2":
		var n := int(d.get("dungeons", 0)) + 1
		d["dungeons"] = n
		var did := make_dungeon(w, origin_for(c, int(d.facing)), int(d.facing), absi(hash([_seed_at(c), n])) % 100000, c)
		say(w, "[a dungeon: %d trap rooms, then the vault]" % int(w.dungeons[did].traps))
		return true
	var k := (int(d.setting) + 1) % KINDS.size()
	d.setting = k
	make_room(w, origin_for(c, int(d.facing)), int(d.facing), str(KINDS[k]), _seed_at(c), c)
	say(w, "[%s]" % kind_name(str(KINDS[k])))
	return true


## Said as a subtitle (the wiring's `say`, as the puzzles' lines are).
static var last_said := ""


static func say(w, text: String) -> void:
	last_said = text
	if w.has_method("say"):
		w.say(text)


static func build(w, root: Node3D, bx: AABB, _facing: int) -> void:
	var body := StaticBody3D.new()
	body.name = "Body"
	body.collision_layer = Layers.WORLD
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = bx.size
	shape.shape = bs
	shape.position = Vector3(0, bx.size.y * 0.5, 0)
	body.add_child(shape)
	root.add_child(body)
	w._add_box(root, Vector3(bx.size.x * 0.98, bx.size.y * 0.98, bx.size.z * 0.98), Vector3(0, bx.size.y * 0.49, 0),
			w._mat(Color(0.26, 0.25, 0.27), 0.8))
	# A red skull-ish mark on top: a warning, not a puzzle's gold.
	w._add_box(root, Vector3(bx.size.x * 0.5, w._plate * 0.08, bx.size.z * 0.5), Vector3(0, bx.size.y, 0),
			w._mat(Color(0.72, 0.14, 0.1), 0.5))


static func readout(w, c: Vector3i, d: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if not is_stone(d.item):
		return out
	var id := room_of_stone(w, c)
	var did := dungeon_of_stone(w, c)
	if did != 0:
		var g: Dictionary = w.dungeons[did]
		out.append("Dungeon, seed %d: %d trap rooms, the vault a %s (RMB: one room again)" % [int(g.seed), int(g.traps),
				str(g.puzzle).replace("_", " ")])
		if int(g.next) < (g.pieces as Array).size():
			out.append("laying: %d of %d" % [int(g.next), (g.pieces as Array).size()])
		return out
	out.append("%s (RMB: the next kind; shift + RMB: a dungeon)" % kind_name(str(KINDS[clampi(int(d.setting), 0, KINDS.size() - 1)])))
	if id != 0:
		out.append("room %d, seed %d" % [id, int(w.rooms[id].seed)])
	return out


# ---------------------------------------------------------------------------
# Saved with the wiring

static func to_save(w) -> Array:
	var out := []
	for id in w.rooms:
		var r: Dictionary = w.rooms[id]
		var stock := []
		for e: Dictionary in r.stock:
			var c: Vector3i = e.at
			var s := {"at": [c.x, c.y, c.z], "item": str(e.item), "facing": int(e.facing), "setting": int(e.setting)}
			if e.has("slots"):
				s["slots"] = (e.slots as Array).duplicate(true)
			stock.append(s)
		var cables := []
		for c: Vector3i in r.cables:
			cables.append_array([c.x, c.y, c.z])
		var o: Vector3i = r.origin
		var st: Vector3i = r.stone
		out.append({"id": int(id), "kind": str(r.kind), "seed": int(r.seed), "facing": int(r.facing),
				"origin": [o.x, o.y, o.z], "stone": [st.x, st.y, st.z], "stock": stock, "cables": cables,
				"sprung": bool(r.sprung), "spent": _flat(r.spent), "broken": _flat(r.broken),
				"relay": _relay_save(r.get("relay", [])), "dungeon": int(r.get("dungeon", 0)),
				"vault": (r.get("vault", {}) as Dictionary).duplicate(true),
				"carts": (r.get("carts", []) as Array).map(func(c): return [c.at.x, c.at.y, c.at.z, c.dir.x, c.dir.y, c.dir.z]),
				"cart_spent": bool(r.get("cart_spent", false))})
	return out


## The dungeons: their plans and how far they are laid (the rooms saved as
## rooms).
static func dungeons_save(w) -> Array:
	var out := []
	for id in w.dungeons:
		var g: Dictionary = w.dungeons[id]
		var pieces := []
		for pc: Array in g.pieces:
			var o: Vector3i = pc[1]
			pieces.append([str(pc[0]), o.x, o.y, o.z])
		var st: Vector3i = g.stone
		out.append({"id": int(id), "seed": int(g.seed), "facing": int(g.facing), "stone": [st.x, st.y, st.z],
				"pieces": pieces, "next": int(g.next), "rooms": (g.rooms as Array).duplicate(),
				"puzzle": str(g.puzzle), "difficulty": int(g.difficulty), "traps": int(g.traps)})
		if g.has("depth"):
			out[-1]["depth"] = int(g.depth)   # its stair's (DungeonWorld.begin)
	return out


static func dungeons_restore(w, data) -> void:
	w.dungeons.clear()
	if not data is Array:
		return
	for e in data:
		if not e is Dictionary:
			continue
		var pieces := []
		for pc in e.get("pieces", []):
			if pc is Array and pc.size() >= 4 and LONG.has(str(pc[0])):
				pieces.append([str(pc[0]), Vector3i(int(pc[1]), int(pc[2]), int(pc[3]))])
		var st: Array = e.get("stone", [0, NO_STONE.y, 0])
		var rooms := []
		for rid in e.get("rooms", []):
			rooms.append(int(rid))
		var id := int(e.get("id", 0))
		w.dungeons[id] = {"id": id, "seed": int(e.get("seed", 0)), "facing": clampi(int(e.get("facing", 0)), 0, 3),
				"stone": Vector3i(int(st[0]), int(st[1]), int(st[2])), "pieces": pieces,
				"next": clampi(int(e.get("next", 0)), 0, pieces.size()), "rooms": rooms,
				"puzzle": str(e.get("puzzle", "combination")), "difficulty": int(e.get("difficulty", 1)),
				"traps": int(e.get("traps", 2))}
		if e.has("depth"):
			w.dungeons[id]["depth"] = int(e.depth)


static func _relay_save(boxes: Array) -> Array:
	var out := []
	for e: Array in boxes:
		var lo: Vector3i = e[0]
		var hi: Vector3i = e[1]
		out.append([lo.x, lo.y, lo.z, hi.x, hi.y, hi.z, int(e[2]), 1 if e.size() > 3 and bool(e[3]) else 0])
	return out


static func _flat(cells: Dictionary) -> Array:
	var out := []
	for c: Vector3i in cells:
		out.append_array([c.x, c.y, c.z])
	return out


static func _unflat(a) -> Dictionary:
	var out := {}
	if a is Array:
		for i in range(0, a.size() - 2, 3):
			out[Vector3i(int(a[i]), int(a[i + 1]), int(a[i + 2]))] = true
	return out


static func restore(w, data) -> void:
	w.rooms.clear()
	w.room_parts.clear()
	if not data is Array:
		return
	for e in data:
		if not e is Dictionary or not LONG.has(str(e.get("kind", ""))):
			continue
		var o: Array = e.get("origin", [0, 0, 0])
		var st: Array = e.get("stone", [0, NO_STONE.y, 0])
		var r := {"id": int(e.get("id", 0)), "kind": str(e.kind), "seed": int(e.get("seed", 0)),
				"facing": clampi(int(e.get("facing", 0)), 0, 3), "origin": Vector3i(int(o[0]), int(o[1]), int(o[2])),
				"long": int(LONG[str(e.kind)]), "stock": [], "cables": [], "made": [], "relay": [], "spent": {}, "broken": {},
				"sprung": bool(e.get("sprung", false)), "away": 0, "stone": Vector3i(int(st[0]), int(st[1]), int(st[2])),
				"wide": wide_of(str(e.kind)), "dungeon": int(e.get("dungeon", 0)), "carts": [],
				"cart_spent": bool(e.get("cart_spent", false))}
		for c in e.get("carts", []):
			if c is Array and c.size() >= 6:
				r.carts.append({"at": Vector3i(int(c[0]), int(c[1]), int(c[2])), "dir": Vector3i(int(c[3]), int(c[4]), int(c[5]))})
		if e.get("vault") is Dictionary:
			var v: Dictionary = (e.vault as Dictionary).duplicate(true)
			for key in ["site", "difficulty", "rooms"]:
				if v.has(key):
					v[key] = int(v[key])
			r["vault"] = v
		for s in e.get("stock", []):
			var a: Array = s.get("at", [0, 0, 0])
			var en := {"at": Vector3i(int(a[0]), int(a[1]), int(a[2])), "item": str(s.get("item", "")),
					"facing": int(s.get("facing", 0)), "setting": int(s.get("setting", 0))}
			if s.get("slots") is Array:
				en["slots"] = (s.slots as Array).duplicate(true)
			r.stock.append(en)
			w.room_parts[en.at] = int(r.id)
		r.spent = _unflat(e.get("spent", []))
		r.broken = _unflat(e.get("broken", []))
		for b in e.get("relay", []):
			if b is Array and b.size() >= 7:
				r.relay.append([Vector3i(int(b[0]), int(b[1]), int(b[2])), Vector3i(int(b[3]), int(b[4]), int(b[5])), int(b[6]),
						b.size() > 7 and int(b[7]) != 0])
		var cf: Array = e.get("cables", [])
		for i in range(0, cf.size() - 2, 3):
			r.cables.append(Vector3i(int(cf[i]), int(cf[i + 1]), int(cf[i + 2])))
		_bounds(r)
		w.rooms[r.id] = r
		# A vault's chamber: its site's guard (the sites are restored first).
		if r.has("vault"):
			_guard(w, r)
