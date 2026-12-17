extends SceneTree

## Stage 5c, the cheap parts (Docs/MineWiring.md 40.2, 41-): the rules, on a
## ground of the probe's own (flat, solid under plate 0) with placed bricks
## of its own (the wiring's rect_fn / clear_fn / lay_fn / mark_fn, as
## wiring_bore_probe's). What the real terrain does is --gate=wiring's
## (--parts).
##
##     godot --headless --path . --script res://tools/probes/wiring_parts_probe.gd
##
## What each group is for:
##   toggle    a gate facing +x, a lever at its back: each turn-on flips its
##             front (on, off, on); held on, nothing more; RMB flips it.
##   dice      level mode: each turn-on a roll of 1-15 (the probe's roll_fn),
##             held until the next; coin mode (RMB): on or off.
##   timer     30 s (setting 3): the back on starts it, seconds left shown,
##             nothing out until 0, then a pulse; a turn-on while it runs is
##             ignored; the right side turning on stops it (no pulse).
##   counter   its count out of its left side as a level, as a wire there
##             reads it (1, 2, then 0 at N).
##   save      a toggle on, a dice roll and a running timer come back; loading
##             a powered toggle is no turn-on (it does not flip).
##   keys      a red keyhole: an empty hand or a blue key does nothing (said
##             why); the red key goes in (taken from the hand) and it powers a
##             lamp beside it; RMB again gives the key back and the lamp goes
##             out; shift + RMB steps its colour (not while a key is in);
##             taken, its key falls out (a drop asked for); saved with its key.
##   detector  facing a shooter: no item set, a level by how full (1 stack of
##             9 slots: 2); set to arrows (RMB with arrows in hand): 0, then
##             15 once arrows are in a slot; empty hand clears; a chest in front
##             (the probe's chest_fn); nothing in front: 0; saved with its item.
##   spikes    a body on a spike strip: unpowered nothing; powered, hurt at
##             once and again 10 ticks later (the probe's hurt_fn); off, no
##             more; someone beside it is never hurt.
##   crumble   stepped on: cracked, gone 10 ticks later (nothing dropped);
##             a tile out over a hole held by it crumbles next; one over a
##             hole with nothing beside it cannot be laid.
##   spring    stepped on: thrown up (the probe's push_fn: 9 m/s up), not
##             again until it rests; RMB: up and forward (+x); a power edge
##             throws too.
##   charge    a charge brick on a lever: unpowered safe; on, it goes off at
##             the end of the tick (gone, the probe's blast_fn at its middle);
##             the blast (the probe's: MineWiring.blast) arms a second charge
##             2 studs off, which goes off a tick later, and a third out of
##             reach stays; a shot arms one instead of breaking it.
##   secret    a false wall beside a brick of another material takes its
##             look (material), has no collider; one over nothing but beside
##             a wall holds, one in the open air with nothing on any face is
##             refused; a second stacked on the first holds. A hidden button
##             in the wall looks the same, is solid, and RMB powers a lamp
##             beside it for a moment. Both saved with their look.
##   alarm     MineMobs.alarm calls a wolf pack and boars in reach (their home
##             moved to the alarm, wary), not a penned boar herd nor a pack
##             out of reach.

var _pass := 0
var _fail := 0
var _extra := {}
var _holes := {}
var _placed := {}
var _bodies: Array = []
var _w: MineWiring = null
var _stone := 1
var _rolls: Array = []


func _ok(what: String, cond: bool, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  ok   %s" % what)
	else:
		_fail += 1
		print("  FAIL %s%s" % [what, (" -- " + detail) if detail else ""])


func _solid(x: int, y: int, z: int) -> int:
	var c := Vector3i(x, y, z)
	if _holes.has(c):
		return 0
	if _extra.has(c):
		return int(_extra[c])
	return _stone if y < 0 else 0


func _box_edit(lo: Vector3i, hi: Vector3i, mat: int) -> Dictionary:
	var n := 0
	for x in range(lo.x, hi.x + 1):
		for y in range(lo.y, hi.y + 1):
			for z in range(lo.z, hi.z + 1):
				var c := Vector3i(x, y, z)
				_placed.erase(Vector3i(x, floori(y / 3.0), z))
				if mat == 0:
					_extra.erase(c)
					_holes[c] = true
				else:
					_holes.erase(c)
					_extra[c] = mat
				n += 1
	return {"tiles": PackedInt32Array(), "changed": n, "box_lo": lo, "box_hi": hi}


func _mark(lo: Vector3i, hi: Vector3i, mat: int) -> int:
	var n := 0
	for course in range(floori(lo.y / 3.0), floori(hi.y / 3.0) + 1):
		for x in range(lo.x, hi.x + 1):
			for z in range(lo.z, hi.z + 1):
				var all := true
				for p in 3:
					all = all and _solid(x, course * 3 + p, z) == mat
				if all:
					_placed[Vector3i(x, course, z)] = Vector4i(lo.x, lo.z, hi.x - lo.x + 1, hi.z - lo.z + 1)
					n += 1
	return n


func _init() -> void:
	ItemCatalog.load_all(true)
	var names := Array(BrickTerrain.material_names())
	_stone = maxi(names.find("stone"), 1)
	_w = MineWiring.new()
	_w.solid_fn = _solid
	_w.bodies_fn = func() -> Array: return _bodies
	_w.rect_fn = func(x: int, course: int, z: int) -> Vector4i: return _placed.get(Vector3i(x, course, z), Vector4i())
	_w.clear_fn = func(lo: Vector3i, hi: Vector3i) -> Dictionary: return _box_edit(lo, hi, 0)
	_w.lay_fn = _box_edit
	_w.mark_fn = _mark
	WiringTraps.edit_fn = func(lo: Vector3i, hi: Vector3i, mat: int) -> void: _box_edit(lo, hi, mat)
	WiringLogic.roll_fn = func() -> int: return int(_rolls.pop_front()) if not _rolls.is_empty() else 0
	root.add_child(_w)
	_toggle(_w)
	_dice(_w)
	_timer(_w)
	_counter(_w)
	_logic_save(_w)
	_keys(_w)
	_detector(_w)
	_spikes(_w)
	_crumble(_w)
	_spring(_w)
	_charge(_w)
	_secret(_w)
	_alarm_beasts()
	_items()
	WiringTraps.edit_fn = Callable()
	WiringLogic.roll_fn = Callable()
	WiringKeys.chest_fn = Callable()
	WiringFloor.hurt_fn = Callable()
	WiringPipes.push_fn = Callable()
	WiringCharge.blast_fn = Callable()
	_w.queue_free()
	print("WIRING-PARTS-PROBE %s (%d ok, %d fail)" % ["PASS" if _fail == 0 else "FAIL", _pass, _fail])
	quit(0 if _fail == 0 else 1)


func _fresh(w: MineWiring) -> void:
	w.clear()
	_extra.clear()
	_holes.clear()
	_placed.clear()
	_bodies.clear()
	w.tick()


func _ticks(w: MineWiring, n: int) -> void:
	for i in n:
		w.tick()


func _flip(w: MineWiring, lever: Vector3i) -> void:
	w.use_device(lever)
	_ticks(w, 3)


const G := Vector3i(0, 0, 0)
const BACK := Vector3i(-1, 0, 0)
## Facing +x: its right is +z, its left -z.
const RIGHT := Vector3i(0, 0, 1)
const LEFT := Vector3i(0, 0, -1)


func _gate(w: MineWiring, id: StringName) -> Dictionary:
	_fresh(w)
	w.place_device(G, id, false, false, 0)
	w.place_device(BACK, &"lever")
	_ticks(w, 2)
	return w.devices[G]


# --- logic ------------------------------------------------------------------

func _toggle(w: MineWiring) -> void:
	print("toggle")
	var d := _gate(w, &"toggle")
	_ok("a toggle: off at first", int(d.out) == 0)
	_flip(w, BACK)
	_ok("its back on: on", int(d.out) == 15)
	_ticks(w, 4)
	_ok("held on: still on, nothing more", int(d.out) == 15)
	_flip(w, BACK)
	_ok("its back off: stays on", int(d.out) == 15)
	_flip(w, BACK)
	_ok("its back on again: off", int(d.out) == 0)
	_flip(w, BACK)
	_flip(w, BACK)
	_ok("and again: on", int(d.out) == 15)
	w.use_device(G)
	_ticks(w, 2)
	_ok("RMB flips it by hand: off (%s)" % w.readout({"device": G}), int(d.out) == 0 and w.readout({"device": G}).contains("off"))


func _dice(w: MineWiring) -> void:
	print("dice")
	var d := _gate(w, &"dice_brick")
	_ok("a dice brick: nothing before its first roll", int(d.out) == 0)
	_rolls = [6]
	_flip(w, BACK)
	_ok("its back on: rolls 7 (the probe's 6 + 1)", int(d.out) == 7 and int(d.rolls) == 1)
	_rolls = [13]
	_ticks(w, 4)
	_ok("held on: no new roll", int(d.out) == 7 and int(d.rolls) == 1)
	_flip(w, BACK)
	_ok("off: the roll holds", int(d.out) == 7)
	_flip(w, BACK)
	_ok("on again: a new roll, 14", int(d.out) == 14)
	w.use_device(G)
	_ok("RMB: coin mode", int(d.setting) == 1 and w.readout({"device": G}).contains("coin"))
	_rolls = [3]
	_flip(w, BACK)
	_flip(w, BACK)
	_ok("coin: an odd roll is off", int(d.out) == 0)
	_rolls = [8]
	_flip(w, BACK)
	_flip(w, BACK)
	_ok("an even one on", int(d.out) == 15)
	# Real rolls stay in 1..15.
	WiringLogic.roll_fn = Callable()
	w.use_device(G)
	var inside := true
	for i in 20:
		_flip(w, BACK)
		_flip(w, BACK)
		inside = inside and int(d.out) >= 1 and int(d.out) <= 15
	_ok("twenty real rolls all 1..15", inside)
	WiringLogic.roll_fn = func() -> int: return int(_rolls.pop_front()) if not _rolls.is_empty() else 0


func _timer(w: MineWiring) -> void:
	print("timer")
	var d := _gate(w, &"timer_brick")
	_ok("a timer brick: 5 s at first", WiringLogic.seconds(d) == 5)
	w.use_device(G)
	w.use_device(G)
	w.use_device(G)
	_ok("RMB three times: 30 s", WiringLogic.seconds(d) == 30)
	w.use_device(G, "use2")
	_ok("shift + RMB: back to 15 s", WiringLogic.seconds(d) == 15)
	w.use_device(G)
	_flip(w, BACK)
	_ok("its back on: counting, 30 s left shown, nothing out", int(d.get("left", 0)) > 290 and int(d.out) == 0
			and w.readout({"device": G}).contains("30 s left"))
	_flip(w, BACK)
	_flip(w, BACK)
	_ok("a turn-on while it runs is ignored", int(d.left) > 280 and int(d.left) < 296)
	var fired := false
	var n := 0
	while n < 400 and not fired:
		w.tick()
		n += 1
		fired = int(d.out) == 15
	_ok("at 0 a pulse (after %d more ticks)" % n, fired and n > 270 and n < 300 and int(d.get("rang", 0)) == 1)
	_ticks(w, 8)
	_ok("the pulse ends", int(d.out) == 0)
	# Stopped by its right side.
	w.place_device(Vector3i(0, 0, 1), &"lever")
	_flip(w, BACK)
	_flip(w, BACK)
	_ok("started again", int(d.get("left", 0)) > 0)
	_flip(w, Vector3i(0, 0, 1))
	_ok("its right side on: stopped", int(d.left) == 0 and int(d.get("stopped", 0)) == 1)
	_ticks(w, 320)
	_ok("and no pulse ever came", int(d.get("rang", 0)) == 1)


func _counter(w: MineWiring) -> void:
	print("counter level")
	_fresh(w)
	w.place_device(G, &"counter", false, false, 0)
	w.place_device(BACK, &"lever")
	w.place_cable(LEFT)
	_ticks(w, 2)
	var d: Dictionary = w.devices[G]
	_ok("a counter (N 3), a wire at its left: level 0", w.level_at(LEFT) == 0)
	_flip(w, BACK)
	_flip(w, BACK)
	_ok("one count: the wire at its left 1", w.level_at(LEFT) == 1)
	_flip(w, BACK)
	_flip(w, BACK)
	_ok("two: 2", w.level_at(LEFT) == 2)
	_flip(w, BACK)
	_ok("three: it pulses out of its front and starts again (left 0)", int(d.out) == 15 and w.level_at(LEFT) == 0)
	_ok("its readout names the level", w.readout({"device": G}).contains("out of its left side"))


func _logic_save(w: MineWiring) -> void:
	print("logic save")
	_fresh(w)
	var tg := Vector3i(0, 0, 10)
	var dc := Vector3i(0, 0, 14)
	var tm := Vector3i(0, 0, 18)
	for c in [tg, dc, tm]:
		w.place_device(c, [&"toggle", &"dice_brick", &"timer_brick"][[tg, dc, tm].find(c)], false, false, 0)
		w.place_device(c + BACK, &"lever")
	_ticks(w, 2)
	_rolls = [10]
	for c in [tg, dc, tm]:
		w.use_device(c + BACK)
	_ticks(w, 3)
	_ok("before: toggle on, dice 11, timer running", int(w.devices[tg].out) == 15 and int(w.devices[dc].out) == 11
			and int(w.devices[tm].get("left", 0)) > 0)
	var saved := w.to_save()
	w.clear()
	w.restore(JSON.parse_string(JSON.stringify(saved)))
	_ticks(w, 3)
	_ok("the toggle still on: loading its powered back was no turn-on", int(w.devices[tg].out) == 15)
	_ok("the dice's roll held (11)", int(w.devices[dc].out) == 11 and int(w.devices[dc].rolls) == 1)
	_ok("the timer still running", int(w.devices[tm].get("left", 0)) > 0 and int(w.devices[tm].get("rang", 0)) == 0)


# --- keys -------------------------------------------------------------------

func _keys(w: MineWiring) -> void:
	print("keys")
	_fresh(w)
	var k := Vector3i(0, 0, 0)
	var lamp := Vector3i(1, 0, 0)
	_ok("a keyhole and a lamp beside it", w.place_device(k, &"keyhole") and w.place_device(lamp, &"lamp"))
	_ticks(w, 2)
	var d: Dictionary = w.devices[k]
	_ok("red at first, empty, the lamp dark", int(d.setting) == 0 and int(d.key) == -1 and not bool(w.devices[lamp].lit))
	var r := WiringKeys.use_hand(w, k, null)
	_ok("an empty hand: nothing, and it says what it wants (%s)" % r.get("say", ""), not bool(r.used) and str(r.get("say", "")).contains("red key"))
	r = WiringKeys.use_hand(w, k, ItemStack.make(&"key_blue", 1))
	_ok("a blue key does not fit (%s)" % r.get("say", ""), not bool(r.used) and str(r.get("say", "")).contains("does not fit"))
	r = WiringKeys.use_hand(w, k, ItemStack.make(&"key_red", 1))
	_ticks(w, 3)
	_ok("the red key goes in: one taken from the hand, the lamp lit", bool(r.used) and int(r.get("take", 0)) == 1
			and int(d.key) == 0 and int(d.out) == 15 and bool(w.devices[lamp].lit))
	_ok("shift + RMB does not change its colour while a key is in", not w.use_device(k, "use2") and int(d.setting) == 0)
	r = WiringKeys.use_hand(w, k, null)
	_ticks(w, 3)
	_ok("RMB again: the red key back, the lamp dark", bool(r.used) and r.has("give") and (r.give as ItemStack).id == &"key_red"
			and int(d.key) == -1 and not bool(w.devices[lamp].lit))
	_ok("shift + RMB: blue", w.use_device(k, "use2") and int(d.setting) == 1 and w.readout({"device": k}).contains("blue keyhole"))
	r = WiringKeys.use_hand(w, k, ItemStack.make(&"key_blue", 1))
	_ticks(w, 2)
	var saved := w.to_save()
	w.clear()
	w.restore(JSON.parse_string(JSON.stringify(saved)))
	_ticks(w, 3)
	_ok("saved: blue, its key in, the lamp lit", w.devices.has(k) and int(w.devices[k].setting) == 1 and int(w.devices[k].key) == 1
			and bool(w.devices[lamp].lit))
	_ok("key items name their colour", WiringKeys.key_colour(&"key_purple") == 7 and WiringKeys.key_id(3) == &"key_green"
			and WiringKeys.key_colour(&"stone") == -1)


func _detector(w: MineWiring) -> void:
	print("detector")
	_fresh(w)
	var dt := Vector3i(0, 0, 0)
	var sh := Vector3i(1, 0, 0)
	_ok("an item detector facing a shooter", w.place_device(dt, &"item_detector", false, false, 0)
			and w.place_device(sh, &"dispenser", false, false, 1))   # facing back at it: never fired
	_ticks(w, 6)
	var d: Dictionary = w.devices[dt]
	_ok("the shooter empty: 0", int(d.out) == 0)
	w.devices[sh].slots[4] = ItemStack.make(&"stone", 5)
	_ticks(w, 6)
	_ok("one stack of 9 slots: level 2", int(d.out) == 2)
	WiringKeys.use_hand(w, dt, ItemStack.make(&"arrow", 3))
	_ticks(w, 6)
	_ok("set to arrows (RMB with arrows): 0 (%s)" % w.readout({"device": dt}), int(d.out) == 0 and w.readout({"device": dt}).contains("watches for"))
	w.devices[sh].slots[0] = ItemStack.make(&"arrow", 2)
	_ticks(w, 6)
	_ok("arrows in the shooter: 15", int(d.out) == 15)
	var saved := w.to_save()
	w.clear()
	w.restore(JSON.parse_string(JSON.stringify(saved)))
	_ticks(w, 6)
	_ok("saved: still set to arrows, still 15 (%s, %s, slots %s)" % [w.devices[dt].get("want", ""), w.devices[dt].out,
			w.devices[sh].get("slots", []).slice(0, 5) if w.devices.has(sh) else "no shooter"], str(w.devices[dt].get("want", "")) == "arrow" and int(w.devices[dt].out) == 15)
	d = w.devices[dt]
	WiringKeys.use_hand(w, dt, null)
	_ticks(w, 6)
	_ok("an empty hand clears it: how full again (2 stacks: 4)", str(d.want) == "" and int(d.out) == 4)
	w.remove_device(sh, false)
	_ticks(w, 6)
	_ok("nothing in front: 0", int(d.out) == 0)
	var chest: Array = Inventory._empty(27)
	chest[0] = ItemStack.make(&"gold_ingot", 1)
	WiringKeys.chest_fn = func(_p: Vector3) -> Array: return chest
	WiringKeys.use_hand(w, dt, ItemStack.make(&"gold_ingot", 1))
	_ticks(w, 6)
	_ok("a chest in front holding the gold it is set to: 15", int(d.out) == 15)
	chest[0] = null
	_ticks(w, 6)
	_ok("the gold taken: 0", int(d.out) == 0)
	WiringKeys.chest_fn = Callable()


# --- floor traps ------------------------------------------------------------

## A body standing on the tile at `c` (its feet on the tile's top).
func _feet_on(w: MineWiring, c: Vector3i) -> Vector3:
	var box := w.device_box(c)
	return Vector3(box.get_center().x, box.end.y, box.get_center().z)


var _hurts: Array = []
var _pushes: Array = []


func _spikes(w: MineWiring) -> void:
	print("spikes")
	_fresh(w)
	WiringFloor.hurt_fn = func(_ww, box: AABB, melees: float) -> int:
		var n := 0
		for b in _bodies:
			if box.grow(0.1).has_point(b + Vector3(0, 0.05, 0)):
				n += 1
		if n > 0:
			_hurts.append(melees)
		return n
	var sp := Vector3i(0, 0, 0)
	var lev := Vector3i(-1, 0, 0)
	_ok("a spike strip and a lever", w.place_device(sp, &"spike_strip") and w.place_device(lev, &"lever"))
	_bodies.append(_feet_on(w, sp))
	_bodies.append(_feet_on(w, Vector3i(0, 0, 2)) + Vector3(0, -w._plate, 0))   # beside it, on the ground
	_hurts.clear()
	_ticks(w, 5)
	_ok("unpowered: down, nobody hurt", not bool(w.devices[sp].on) and _hurts.is_empty())
	w.use_device(lev)
	_ticks(w, 2)
	_ok("powered: up, the one on it hurt at once (%s)" % [_hurts], bool(w.devices[sp].on) and _hurts.size() == 1
			and int(w.devices[sp].get("hurt", 0)) == 1)
	_ticks(w, 11)
	_ok("again 10 ticks later", _hurts.size() == 2)
	w.use_device(lev)
	_ticks(w, 25)
	_ok("off: down, no more", not bool(w.devices[sp].on) and _hurts.size() == 2)
	_ok("its readout", w.readout({"device": sp}).contains("spikes down"))


func _crumble(w: MineWiring) -> void:
	print("crumble")
	_fresh(w)
	var a := Vector3i(0, 0, 3)
	var b := Vector3i(1, 0, 3)
	for x in [1, 2, 5]:
		_holes[Vector3i(x, -1, 3)] = true
	_ok("a crumble tile on the ground, one out over a hole beside it", w.place_device(a, &"crumble_tile")
			and w.place_device(b, &"crumble_tile"))
	_ok("one over a hole with nothing beside it cannot be laid", not w.place_device(Vector3i(5, 0, 3), &"crumble_tile"))
	_ticks(w, 5)
	_ok("nobody on them: whole", w.devices.has(a) and w.devices.has(b) and not bool(w.devices[a].get("cracked", false)))
	# On a's far side from b: a body's footprint (WiringFloor.BODY_REACH)
	# reaches b from a's middle and would crack it itself.
	_bodies.append(_feet_on(w, a) - Vector3(0.12, 0, 0))
	_ticks(w, 2)
	_ok("stepped on: cracked, not the one beside it", bool(w.devices[a].get("cracked", false))
			and not bool(w.devices[b].get("cracked", false)))
	_bodies.clear()
	_ticks(w, 6)
	_ok("still there before its second", w.devices.has(a))
	_ticks(w, 6)
	_ok("a second later: gone", not w.devices.has(a))
	_ticks(w, 2)
	_ok("the one it held cracks", w.devices.has(b) and bool(w.devices[b].get("cracked", false)))
	_ticks(w, 12)
	_ok("and falls too", not w.devices.has(b))


func _spring(w: MineWiring) -> void:
	print("spring")
	_fresh(w)
	WiringPipes.push_fn = func(_ww, box: AABB, v: Vector3) -> int:
		var n := 0
		for bb in _bodies:
			if box.grow(0.1).has_point(bb + Vector3(0, 0.1, 0)):
				n += 1
		if n > 0:
			_pushes.append(v)
		return n
	var sg := Vector3i(0, 0, 6)
	_ok("a spring tile facing +x", w.place_device(sg, &"spring_tile", false, false, 0))
	_pushes.clear()
	_ticks(w, 3)
	_ok("nobody on it: nothing", _pushes.is_empty())
	_bodies.append(_feet_on(w, sg))
	_ticks(w, 2)
	_ok("stepped on: thrown straight up (%s)" % [_pushes], _pushes.size() == 1 and is_equal_approx((_pushes[0] as Vector3).y, 9.0)
			and is_zero_approx((_pushes[0] as Vector3).x))
	_ticks(w, 5)
	_ok("still on it: not again while it rests", _pushes.size() == 1)
	_ticks(w, 8)
	_ok("rested: again", _pushes.size() == 2)
	_bodies.clear()
	w.use_device(sg)
	_ok("RMB: up and forward (%s)" % w.readout({"device": sg}), w.readout({"device": sg}).contains("forward"))
	_ticks(w, 12)
	_bodies.append(_feet_on(w, sg))
	_ticks(w, 2)
	_ok("thrown up and +x", _pushes.size() == 3 and (_pushes[2] as Vector3).x > 6.0 and (_pushes[2] as Vector3).y > 8.0)
	_bodies.clear()
	_ticks(w, 12)
	w.place_device(Vector3i(-1, 0, 6), &"lever")
	_ticks(w, 2)
	var n0 := _pushes.size()
	w.use_device(Vector3i(-1, 0, 6))
	w.tick()
	_ok("a power edge fires it with nobody on it (the pad up, resting)", bool(w.devices[sg].on)
			and int(w.devices[sg].timer) > 0 and _pushes.size() == n0)


var _blasts: Array = []


func _charge(w: MineWiring) -> void:
	print("charge")
	_fresh(w)
	WiringCharge.blast_fn = func(ww, at: Vector3) -> void:
		_blasts.append(at)
		ww.blast(at, 1.0)
	var a := Vector3i(0, 0, 0)
	var b := Vector3i(2, 0, 0)
	var far := Vector3i(12, 0, 0)
	var lev := Vector3i(-1, 0, 0)
	_ok("three charge bricks and a lever by the first", w.place_device(a, &"charge_brick") and w.place_device(b, &"charge_brick")
			and w.place_device(far, &"charge_brick") and w.place_device(lev, &"lever"))
	_blasts.clear()
	_ticks(w, 4)
	_ok("unpowered: safe (%s)" % w.readout({"device": a}), _blasts.is_empty() and w.readout({"device": a}).contains("safe"))
	w.use_device(lev)
	w.tick()
	_ok("on: it goes off at the end of that tick, at its middle", not w.devices.has(a) and _blasts.size() == 1
			and (_blasts[0] as Vector3).distance_to(w.device_box(b).get_center() - Vector3(2 * w._stud, 0, 0)) < 0.01)
	_ok("the blast armed the one 2 studs off, not yet gone", w.devices.has(b) and bool(w.devices[b].get("armed", false)))
	w.tick()
	_ok("a tick later it goes off too", not w.devices.has(b) and _blasts.size() == 2 and w.charges_gone == 2)
	_ticks(w, 4)
	_ok("the third, out of reach, stays", w.devices.has(far) and not bool(w.devices[far].get("armed", false)))
	_ok("a shot arms it instead of breaking it", w.shot(w.device_box(far).get_center()) and w.devices.has(far)
			and bool(w.devices[far].armed))
	_ticks(w, 2)
	_ok("and it goes off", not w.devices.has(far) and _blasts.size() == 3)
	var dug := Vector3i(20, 0, 0)
	w.place_device(dug, &"charge_brick")
	_ticks(w, 2)
	_box_edit(Vector3i(20, -1, 0), Vector3i(20, -1, 0), 0)
	w.check(Vector3i(19, -2, -1), Vector3i(21, 3, 1))
	_ok("its ground dug away: set off, not broken", w.devices.has(dug) and bool(w.devices[dug].get("armed", false)))
	_ticks(w, 2)
	_ok("and it goes off", not w.devices.has(dug) and _blasts.size() == 4)
	WiringCharge.blast_fn = Callable()


func _secret(w: MineWiring) -> void:
	print("secret")
	_fresh(w)
	var other := _stone + 1
	for y in 6:
		_extra[Vector3i(1, y, 0)] = other   # a wall of another material at +x
		_extra[Vector3i(1, y, 2)] = other
	var fw := Vector3i(0, 0, 0)
	_ok("a false wall by the wall", w.place_device(fw, &"false_wall"))
	_ok("it takes the wall's material, not the floor's", int(w.devices[fw].get("mat", 0)) == other)
	_ok("it has no collider", w.devices[fw].node.get_node_or_null("Body") == null
			and w.devices[fw].node.get_node_or_null("Disguise") != null)
	_ok("a second stacked on it holds", w.place_device(Vector3i(0, 3, 0), &"false_wall"))
	_ok("one in the open air with nothing on any face is refused", not w.place_device(Vector3i(6, 9, 6), &"false_wall"))
	_ok("its readout says what it is", w.readout({"device": fw}).contains("false wall"))
	var hb := Vector3i(0, 0, 2)
	var lamp := Vector3i(-1, 0, 2)
	_ok("a hidden button in the wall, a lamp beside it", w.place_device(hb, &"hidden_button") and w.place_device(lamp, &"lamp"))
	_ok("it looks like the wall and is solid", int(w.devices[hb].get("mat", 0)) == other
			and w.devices[hb].node.get_node_or_null("Body") != null and w.devices[hb].node.get_node_or_null("Push") == null)
	_ticks(w, 2)
	_ok("unpressed: the lamp dark", not bool(w.devices[lamp].lit))
	w.use_device(hb)
	_ticks(w, 2)
	_ok("RMB presses it: the lamp lit", bool(w.devices[lamp].lit))
	_ticks(w, 14)
	_ok("a moment later dark again", not bool(w.devices[lamp].lit))
	var saved := w.to_save()
	w.clear()
	w.restore(JSON.parse_string(JSON.stringify(saved)))
	_ok("saved with their look", w.devices.has(fw) and int(w.devices[fw].mat) == other and int(w.devices[hb].mat) == other)


func _alarm_beasts() -> void:
	print("alarm")
	var mm := MineMobs.new()
	var at := Vector3(10, 0, 10)
	var wolves := Herd.new(mm, &"wolf", Vector3(30, 0, 10))
	var boars := Herd.new(mm, &"boar", Vector3(10, 0, 40))
	var penned := Herd.new(mm, &"boar", Vector3(0, 0, 0))
	penned.penned = true
	var far := Herd.new(mm, &"wolf", Vector3(200, 0, 10))
	mm.herds = [wolves, boars, penned, far]
	mm.alarm(at, 48.0)
	_ok("a wolf pack in reach is called: its home the alarm, wary", wolves.home == at and wolves.called == 1
			and wolves.notice >= Herd.WARY_AT)
	_ok("boars in reach too", boars.home == at and boars.called == 1)
	_ok("a penned herd stays home", penned.home == Vector3.ZERO and penned.called == 0)
	_ok("a pack out of reach stays home", far.home == Vector3(200, 0, 10) and far.called == 0)
	mm.free()


func _items() -> void:
	print("items")
	for id in [&"toggle", &"dice_brick", &"timer_brick", &"keyhole", &"item_detector", &"spike_strip", &"crumble_tile", &"spring_tile", &"charge_brick", &"false_wall", &"hidden_button"]:
		var def := ItemCatalog.get_def(id)
		_ok("%s: a device item, in the wiring guide" % id, str(def.get("kind", "")) == "device"
				and WiringGuide.part_text(id).contains(str(def.name).to_upper()))
	var keys := 0
	for n in WiringKeys.colour_names():
		if str(ItemCatalog.get_def(WiringKeys.key_id(WiringKeys.colour_names().find(n))).get("kind", "")) == "key":
			keys += 1
	_ok("eight key items", keys == 8)
