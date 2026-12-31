class_name WiringSleep
extends RefCounted
## TEMPLES FAR FROM EVERY PLAYER SLEEP (Docs/MineWiring.md 48). A temple lays
## a hundred parts or more, some of them always live (pressure plates, the NOT
## gates behind its lamps), so every temple the player had passed kept costing
## the whole tick, ten times a second, for the rest of the game. Never names
## MineWiring: `w` is the wiring, untyped.
##
##   unit     one temple: its stone boxes (PuzzleTemple.stone, saved) that
##            touch, and the parts inside them.
##   asleep   its parts are left out of `w.awake`, which the tick's passes walk
##            in place of `w.devices`; its wire nets keep their levels. Nothing
##            is lost: a part's state is the same dictionary, picked up where
##            it was on waking. `w.devices` still holds every part.
##   when     no player within SLEEP_M of its boxes; awake again within WAKE_M
##            (not under PuzzleSites.LOADED_M, or an away puzzle's reset would
##            run on sleeping parts). No player known (a probe): all awake.
##   never    a temple a player wired into something else: a net or a turning
##            part that leaves its boxes, a pipe, a rail, a transmitter in it.
##            A player's own machines outside temples never sleep.

const WAKE_M := 96.0
const SLEEP_M := 112.0
## Ticks between looks at where the players are.
const EVERY := 5
## Ticks a temple stays awake after a part or wire of it changed (it settles).
const SETTLE := 10
## Studs apart two stone boxes may be and still be one temple's.
const JOIN := 4

static var enabled := not OS.get_cmdline_user_args().has("--no-wiring-sleep")


## After the tick's rebuild: which temples sleep.
static func tend(w) -> void:
	var fresh: bool = w.sleep_dirty or int(w.sleep_stone) != PuzzleTemple.stone.size()
	if not fresh and int(w.ticks) % EVERY != 0:
		return
	if fresh:
		_regroup(w)
	if w.sleep_units.is_empty():
		if not w.asleep.is_empty():
			_apply(w)
		return
	var players: Array = w.players_fn.call() if enabled and w.players_fn.is_valid() else []
	var turned := fresh
	for u: Dictionary in w.sleep_units:
		var sleep := not players.is_empty() and bool(u.can) and int(w.ticks) >= int(u.until)
		if sleep:
			var reach := WAKE_M if bool(u.asleep) else SLEEP_M
			for p: Vector3 in players:
				if _away(w, u, p) <= reach:
					sleep = false
					break
		if sleep != bool(u.asleep):
			u.asleep = sleep
			turned = true
			if not sleep:
				w._logic_dirty = true
	if turned:
		_apply(w)


## Metres on the level from `p` to a temple's box (0 over it).
static func _away(w, u: Dictionary, p: Vector3) -> float:
	var st: float = w._stud
	var dx := maxf(maxf(u.lo.x * st - p.x, p.x - (u.hi.x + 1) * st), 0.0)
	var dz := maxf(maxf(u.lo.z * st - p.z, p.z - (u.hi.z + 1) * st), 0.0)
	return Vector2(dx, dz).length()


## The temples from their stone (when it changed), the parts in each, and
## which of them may sleep.
static func _regroup(w) -> void:
	w.sleep_dirty = false
	var stone: Array = PuzzleTemple.stone
	if int(w.sleep_stone) != stone.size():
		# More stone: the temple being laid. Less: another world.
		if int(w.sleep_stone) > stone.size() or int(w.sleep_stone) < 0:
			w.sleep_units = []
			w.sleep_stone = 0
		for i in range(int(w.sleep_stone), stone.size()):
			_add_box(w, stone[i][0], stone[i][1])
		w.sleep_stone = stone.size()
	for u: Dictionary in w.sleep_units:
		u.parts = {}
		u.nets = {}
		u.can = true
	if w.sleep_units.is_empty():
		w.sleep_touched.clear()
		return
	for c: Vector3i in w.devices:
		var u := unit_at(w, c)
		if u.is_empty():
			continue
		u.parts[c] = true
		var item: StringName = w.devices[c].item
		if item == &"wire_transmitter" or WiringRails.is_rail(item):
			u.can = false
	for u: Dictionary in w.sleep_units:
		for c: Vector3i in u.parts:
			if Kinetics.is_kinetic(w.devices[c].item):
				for ax in 3:
					for s in [Kinetics.STEP[ax], -Kinetics.STEP[ax]]:
						var o = w._device_at(c + s)
						if o != null and not u.parts.has(o):
							u.can = false
	for id in w.nets:
		var net: Dictionary = w.nets[id]
		var inside := {}   # the temple -> how many of the net's cells
		for c: Vector3i in net.cells:
			var k := _index_at(w, c)
			inside[k] = int(inside.get(k, 0)) + 1
		for k: int in inside:
			if k < 0:
				continue
			w.sleep_units[k].nets[id] = true
			if inside.size() > 1 or bool(net.get("pipe", false)):
				w.sleep_units[k].can = false
	for c: Vector3i in w.sleep_touched:
		var u := unit_at(w, c)
		if not u.is_empty():
			u.until = int(w.ticks) + SETTLE
	w.sleep_touched.clear()


static func _add_box(w, lo: Vector3i, hi: Vector3i) -> void:
	var into := {}
	for u: Dictionary in w.sleep_units.duplicate():
		if lo.x > u.hi.x + JOIN or hi.x < u.lo.x - JOIN or lo.z > u.hi.z + JOIN or hi.z < u.lo.z - JOIN:
			continue
		if into.is_empty():
			into = u
		else:   # the box joins two
			into.boxes.append_array(u.boxes)
			into.lo = PuzzleSites._min(into.lo, u.lo)
			into.hi = PuzzleSites._max(into.hi, u.hi)
			w.sleep_units.erase(u)
	if into.is_empty():
		w.sleep_units.append({"lo": lo, "hi": hi, "boxes": [[lo, hi]], "parts": {}, "nets": {},
				"can": true, "asleep": false, "until": int(w.ticks) + SETTLE})
		return
	into.boxes.append([lo, hi])
	into.lo = PuzzleSites._min(into.lo, lo)
	into.hi = PuzzleSites._max(into.hi, hi)
	into.until = int(w.ticks) + SETTLE


static func _index_at(w, c: Vector3i) -> int:
	for i in w.sleep_units.size():
		var u: Dictionary = w.sleep_units[i]
		if not _in(c, u.lo, u.hi):
			continue
		for b in u.boxes:
			if _in(c, b[0], b[1]):
				return i
	return -1


## The temple whose stone holds cell `c`, or {}.
static func unit_at(w, c: Vector3i) -> Dictionary:
	var i := _index_at(w, c)
	return w.sleep_units[i] if i >= 0 else {}


static func _in(c: Vector3i, lo: Vector3i, hi: Vector3i) -> bool:
	return c.x >= lo.x and c.x <= hi.x and c.y >= lo.y and c.y <= hi.y and c.z >= lo.z and c.z <= hi.z


## `awake` in the order of `devices`, as the passes always went.
static func _apply(w) -> void:
	var asleep := {}
	var nets := {}
	for u: Dictionary in w.sleep_units:
		if bool(u.asleep):
			asleep.merge(u.parts)
			nets.merge(u.nets)
	var awake := {}
	for c in w.devices:
		if not asleep.has(c):
			awake[c] = w.devices[c]
	w.awake = awake
	w.asleep = asleep
	w.asleep_nets = nets
