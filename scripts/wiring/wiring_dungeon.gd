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
##               next kind, laid again in the same place.
##
## Coordinates inside a room are (i, y, k): i studs to the right of its
## facing from its left inside wall, y plates over its floor, k studs along
## its facing from its entrance. Its inside is WIDE x LONG(kind) studs,
## TALL plates; the walls are the studs round that.

const SIDES: Array[Vector3i] = [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
const COURSE := 3
## The kinds, in the order the trap stone steps them.
const KINDS := ["spike_corridor", "arrow_wall", "crumbling_bridge", "third_step", "slide"]
const NAMES := {"spike_corridor": "Spike corridor", "arrow_wall": "Arrow wall",
		"crumbling_bridge": "Crumbling bridge", "third_step": "The third step", "slide": "The slide"}
## Studs along the facing, inside.
const LONG := {"spike_corridor": 19, "arrow_wall": 14, "crumbling_bridge": 16, "third_step": 14, "slide": 20}
## A pit's depth under a room's floor, plates (4 courses: deeper than a jump).
const PIT := 12
## Studs across, inside; plates high, inside (6 courses: 2.5 m).
const WIDE := 6
const TALL := 18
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
static func make_room(w, origin: Vector3i, facing: int, kind: String, sd: int, stone := NO_STONE) -> int:
	if not LONG.has(kind):
		return 0
	var id := 1
	while w.rooms.has(id):
		id += 1
	var r := {"id": id, "kind": kind, "seed": sd, "facing": clampi(facing, 0, 3), "origin": origin,
			"long": int(LONG[kind]), "stock": [], "cables": [], "made": [], "spent": {}, "broken": {},
			"sprung": false, "away": 0, "stone": stone}
	var bx := box(r, -4, WIDE + 3, -COURSE, TALL + COURSE - 1, -1, int(r.long))
	r["lo"] = bx[0]
	r["hi"] = bx[1]
	w.rooms[id] = r
	_lay_room(w, r)
	made += 1
	return id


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
	w._logic_dirty = true
	w._changed()


## A solid box of dark stone round the room (its service lanes either side
## included), its inside cleared, a stone floor, the door gaps.
static func _shell(w, r: Dictionary) -> void:
	var lng := int(r.long)
	var wall := wall_material()
	_fill(w, r, -4, WIDE + 3, -COURSE, TALL + COURSE - 1, -1, lng, wall)
	_fill(w, r, 0, WIDE - 1, -COURSE, -1, 0, lng - 1, floor_material())
	_fill(w, r, 0, WIDE - 1, 0, TALL - 1, 0, lng - 1, 0)
	@warning_ignore("integer_division")
	var d0 := WIDE / 2 - DOOR_WIDE / 2
	for k in [-1, lng]:
		_fill(w, r, d0, d0 + DOOR_WIDE - 1, 0, DOOR_TALL - 1, k, k, 0)


## Ground laid (or cleared, `mat` 0) over a room's (i, y, k) box.
static func _fill(w, r: Dictionary, i0: int, i1: int, y0: int, y1: int, k0: int, k1: int, mat: int) -> void:
	var bx := box(r, i0, i1, y0, y1, k0, k1)
	var res: Dictionary = w.lay_fn.call(bx[0], bx[1], mat) if mat != 0 else w.clear_fn.call(bx[0], bx[1])
	w._edited(res)


## A part of the kit: placed and stocked. False (and counted in `misses`) if
## it would not go.
static func _put(w, r: Dictionary, i: int, y: int, k: int, item: StringName, way := "fwd", setting := -1) -> bool:
	var c := at(r, i, y, k)
	var f := face(r, way)
	if not w.place_device(c, item, false, false, f, setting):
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


# ---------------------------------------------------------------------------
# Taking a room away (the trap stone laying another kind)

## Its parts and wire taken (nothing dropped) and the record gone. Its
## ground stays: the next room laid there cuts its own.
static func take_room(w, id: int) -> void:
	var r: Dictionary = w.rooms.get(id, {})
	if r.is_empty():
		return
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
	if not r.spent.has(c):
		r.broken[c] = true


## Does room `r` want re-arming: a part spent, a stocked shooter short?
static func needs(w, r: Dictionary) -> bool:
	if not (r.spent as Dictionary).is_empty():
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
	for id in w.rooms:
		if needs(w, w.rooms[id]):
			return true
	return false


## Each tick: a room that wants re-arming, with no player within AWAY_M for
## AWAY_TICKS, re-arms -- while a player is within LOADED_M (its ground
## loaded; with no player known, at once).
static func tend(w) -> void:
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


## The room as its trap left it put back: its spent parts placed again where
## nothing stands in their way (a part that cannot go stays spent), its
## shooters filled to their stock. Broken parts stay gone.
static func rearm(w, id: int) -> void:
	var r: Dictionary = w.rooms.get(id, {})
	if r.is_empty():
		return
	# Passes until nothing more comes back: a crumble walkway is held tile by
	# tile, from whichever end still stands.
	var placed := true
	while placed:
		placed = false
		for e: Dictionary in r.stock:
			var c: Vector3i = e.at
			if r.spent.has(c) and not w.devices.has(c):
				if w.place_device(c, StringName(str(e.item)), false, false, int(e.facing), int(e.setting)):
					w.room_parts[c] = id
					r.spent.erase(c)
					placed = true
			elif r.spent.has(c) and w.devices.has(c) and String(w.devices[c].item) == str(e.item):
				r.spent.erase(c)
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


## RMB: the next kind, laid again in the same place.
static func use(w, c: Vector3i, d: Dictionary, _how: String) -> bool:
	var k := (int(d.setting) + 1) % KINDS.size()
	d.setting = k
	var old := room_of_stone(w, c)
	if old != 0:
		take_room(w, old)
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
	out.append("%s (RMB: the next kind)" % kind_name(str(KINDS[clampi(int(d.setting), 0, KINDS.size() - 1)])))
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
				"sprung": bool(r.sprung), "spent": _flat(r.spent), "broken": _flat(r.broken)})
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
				"long": int(LONG[str(e.kind)]), "stock": [], "cables": [], "made": [], "spent": {}, "broken": {},
				"sprung": bool(e.get("sprung", false)), "away": 0, "stone": Vector3i(int(st[0]), int(st[1]), int(st[2]))}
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
		var cf: Array = e.get("cables", [])
		for i in range(0, cf.size() - 2, 3):
			r.cables.append(Vector3i(int(cf[i]), int(cf[i + 1]), int(cf[i + 2])))
		var bx := box(r, -4, WIDE + 3, -COURSE, TALL + COURSE - 1, -1, int(r.long))
		r["lo"] = bx[0]
		r["hi"] = bx[1]
		w.rooms[r.id] = r
