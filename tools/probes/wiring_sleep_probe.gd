extends SceneTree

## Temples far from the player sleep (Docs/MineWiring.md 48, WiringSleep), on
## a ground of the probe's own.
##
##     godot --headless --path . --script res://tools/probes/wiring_sleep_probe.gd
##
##   sleeps     a laid temple: awake with no player known and with one near;
##              asleep with one far, all its parts out of `awake`; between the
##              two distances it stays as it is; the tick costs less.
##   outside    a player's own lever and lamp work on, near a sleeping temple's
##              far player or not; they never sleep.
##   wakes      come back: awake, its lamps still lit; a wrong move springs the
##              trap, the dials solve it, the door opens; asleep and awake
##              again the door is still open, and a receiver a player tuned to
##              the solved hall's channel stays on while it sleeps.
##   save       the same parts saved asleep as awake; loaded, it sleeps again.
##   wired out  a cable from a part of it to outside, a transmitter in it:
##              awake for good; taken away, it sleeps.
##   touched    a part laid in a sleeping temple wakes it; one taken leaves no
##              trace in `awake`.
##   kinds      every kind of hall a temple may hold: a temple that slept 200
##              ticks and woke has the same parts, outputs and lamps as its twin
##              that never slept.

var _pass := 0
var _fail := 0
var _cells := {}
var _at := Vector3.INF


func _ok(what: String, cond: bool, detail := "") -> void:
	if cond:
		_pass += 1
		print("  ok   %s" % what)
	else:
		_fail += 1
		print("  FAIL %s%s" % [what, (" -- " + detail) if detail != "" else ""])


func _solid(x: int, y: int, z: int) -> int:
	var c := Vector3i(x, y, z)
	return int(_cells[c]) if _cells.has(c) else (1 if y < 0 else 0)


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
	w.bodies_fn = _players
	w.players_fn = _players
	root.add_child(w)
	return w


func _players() -> Array:
	return [] if _at == Vector3.INF else [_at]


func _ticks(w: MineWiring, n: int) -> void:
	for i in n:
		w.tick()


## Microseconds a tick, the middle of 60.
func _cost(w: MineWiring) -> int:
	var all: Array = []
	for i in 60:
		var t := Time.get_ticks_usec()
		w.tick()
		all.append(Time.get_ticks_usec() - t)
	all.sort()
	return all[30]


func _temple(w: MineWiring, kinds: Array) -> Dictionary:
	_cells.clear()
	PuzzleTemple.from_save({})
	PuzzleTemple.kinds_override = kinds
	var p := PuzzleTemple.plan(3, 0, 18, 0, 0)
	PuzzleTemple.kinds_override = []
	PuzzleTemple.lay(w, p)
	return p


## What a player would see of the parts.
func _state(w: MineWiring) -> Dictionary:
	var out := {}
	for c in w.devices:
		var d: Dictionary = w.devices[c]
		out[c] = [d.item, d.on, d.out, d.lit, d.setting]
	return out


func _init() -> void:
	ItemCatalog.load_all(true)
	var w := _wiring()
	var p := _temple(w, ["combination"])
	_ticks(w, 40)
	_ok("no player known: all %d parts awake" % w.devices.size(), w.awake.size() == w.devices.size() and w.asleep.is_empty())
	_ok("one temple found", w.sleep_units.size() == 1, str(w.sleep_units.size()))
	var u: Dictionary = w.sleep_units[0]
	var out_n: int = w.devices.size() - (u.parts as Dictionary).size()
	_ok("every part of it inside its stone", out_n == 0, str(out_n))
	var st: float = w._stud
	var z1 := float(u.hi.z + 1) * st
	var mid := Vector3((u.lo.x + u.hi.x) * 0.5 * st, 0, z1)
	var lever := Vector3i(int(mid.x / st), 0, u.hi.z + 40)
	w.place_device(lever, &"lever", false, true, 0)
	w.place_device(lever + Vector3i(1, 0, 0), &"lamp", false, true, 0)
	_at = mid
	_ticks(w, 40)
	_ok("player near: awake", w.asleep.is_empty() and w.awake.size() == w.devices.size())
	var near_cost := _cost(w)
	_at = mid + Vector3(0, 0, WiringSleep.SLEEP_M - 5.0)
	_ticks(w, 12)
	_ok("on the way out, under %d m: still awake" % int(WiringSleep.SLEEP_M), w.asleep.is_empty())
	var before := _state(w)
	var saved_awake := JSON.stringify(w.to_save())
	_at = mid + Vector3(0, 0, WiringSleep.SLEEP_M + 5.0)
	_ticks(w, 12)
	_ok("past it: its %d parts asleep, the player's 2 awake" % w.asleep.size(),
			w.asleep.size() == (u.parts as Dictionary).size() and w.awake.size() == 2 and w.awake.has(lever))
	var far_cost := _cost(w)
	_ok("a tick: %d us near, %d us far" % [near_cost, far_cost], far_cost * 5 < near_cost)
	_ok("asleep, its parts as they were", str(_state(w)) == str(before))
	_ok("saved asleep as awake", JSON.stringify(w.to_save()) == saved_awake)
	w.use_device(lever)
	_ticks(w, 3)
	_ok("the player's own lever lights the lamp while it sleeps", w.is_lit(lever + Vector3i(1, 0, 0)))
	_at = mid + Vector3(0, 0, WiringSleep.WAKE_M + 5.0)
	_ticks(w, 12)
	_ok("on the way back, over %d m: still asleep" % int(WiringSleep.WAKE_M), not w.asleep.is_empty())
	_ok("awake again wherever an away puzzle may reset", WiringSleep.WAKE_M >= PuzzleSites.LOADED_M)
	_at = mid + Vector3(0, 0, WiringSleep.WAKE_M - 5.0)
	_ticks(w, 12)
	_ok("under it: awake", w.asleep.is_empty() and w.awake.size() == w.devices.size())
	_ok("in the order of its parts", str(w.awake.keys()) == str(w.devices.keys()))
	# Played after waking.
	_at = mid
	var s0: Dictionary = {}
	for id in w.sites:
		if int(w.sites[id].hall) == 0:
			s0 = w.sites[id]
	PuzzleSites.wrong(w, s0)
	_ticks(w, 3)
	_ok("a wrong move springs its trap (smoke)", not w.smokes.is_empty())
	var code: Array = PuzzleSites.solution(w, s0)
	var i := 0
	for c in s0.devs:
		if w.devices.has(c) and w.devices[c].item == &"dial":
			w.devices[c].setting = int(code[i])
			i += 1
	s0.dirty = true
	w._logic_dirty = true
	_ticks(w, 6)
	var door := Vector3i.ZERO
	for c in w.devices:
		if w.devices[c].item == &"door" and int(w.devices[c].get("bound", -1)) == int(s0.id):
			door = c
	_ok("solved by its dials, its door open", bool(s0.solved) and w.is_open(door))
	var ear := lever + Vector3i(4, 0, 0)
	w.place_device(ear, &"wire_receiver", false, true, 0, int(s0.channel))
	_at = mid + Vector3(0, 0, 500.0)
	_ticks(w, 30)
	_ok("asleep: the door still open, a receiver outside on its channel on",
			w.asleep.has(door) and w.is_open(door) and w.output_of(ear) > 0,
			"%s %s %d" % [w.asleep.has(door), w.is_open(door), w.output_of(ear)])
	# Saved asleep, loaded far off.
	var data: Variant = JSON.parse_string(JSON.stringify(w.to_save()))
	var w2 := _wiring()
	w2.restore(data)
	_ticks(w2, 30)
	_ok("loaded far off: asleep, the door open", w2.asleep.size() == w.asleep.size() and w2.is_open(door),
			"%d of %d, door %s" % [w2.asleep.size(), w.asleep.size(), w2.is_open(door)])
	w2.free()
	# A part laid in it, one taken.
	var inside: Vector3i = door + Vector3i(0, 30, 0)
	for c in w.asleep:
		if w.devices[c].item == &"lamp":
			inside = c + Vector3i(0, 6, 0)
	w.place_device(inside, &"lever", false, true, 0)
	_ticks(w, 1)
	_ok("a part laid in it wakes it", w.asleep.is_empty())
	_ticks(w, 30)
	_ok("  and it settles back to sleep, the new part too", w.asleep.has(inside))
	w.remove_device(inside, false)
	_ok("  taken: gone from both", not w.asleep.has(inside) and not w.awake.has(inside))
	w.place_device(inside, &"wire_transmitter", false, true, 0, 60)
	_ticks(w, 40)
	_ok("a transmitter in it: awake for good", w.asleep.is_empty())
	w.remove_device(inside, false)
	_ticks(w, 40)
	_ok("  taken: asleep", not w.asleep.is_empty())
	# A cable out through its wall.
	var edge := inside   # the first stud past its stone, along x
	while WiringSleep._index_at(w, edge) >= 0:
		edge.x += 1
	for k in range(-3, 3):
		w.place_cable(edge + Vector3i(k, 0, 0), true)
	_ticks(w, 40)
	_ok("a cable from inside to outside: awake for good", w.asleep.is_empty())
	for k in range(-3, 3):
		w.remove_cable(edge + Vector3i(k, 0, 0), false)
	_ticks(w, 40)
	_ok("  cut: asleep", not w.asleep.is_empty())
	w.free()
	# Every kind: slept and woke against never slept.
	var kinds: Array = PuzzleTemple.SMALL.duplicate()
	kinds.append_array(PuzzleTemple.ROOMS)
	for kind in kinds:
		var got: Array = []
		var slept := 0
		var why := ""
		for turn in 2:
			var wk := _wiring()
			_at = Vector3(0, 0, 0)
			_temple(wk, [kind])
			_ticks(wk, 30)
			_at = Vector3(5000, 0, 5000)
			WiringSleep.enabled = turn == 0
			_ticks(wk, 200)
			if turn == 0:
				slept = wk.asleep.size()
				why = "%d units, can %s" % [wk.sleep_units.size(), str(wk.sleep_units.map(func(x): return x.can))]
			WiringSleep.enabled = true
			_at = Vector3(0, 0, 0)
			_ticks(wk, 30)
			got.append(str(_state(wk)))
			wk.free()
		_ok("%s: %d parts slept, woke as its twin" % [kind, slept], slept > 0 and got[0] == got[1],
				why if slept == 0 else "differs")
	print("wiring_sleep_probe: %d ok, %d FAILED" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
