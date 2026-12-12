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
	_items()
	WiringTraps.edit_fn = Callable()
	WiringLogic.roll_fn = Callable()
	WiringKeys.chest_fn = Callable()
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


func _items() -> void:
	print("items")
	for id in [&"toggle", &"dice_brick", &"timer_brick", &"keyhole", &"item_detector"]:
		var def := ItemCatalog.get_def(id)
		_ok("%s: a device item, in the wiring guide" % id, str(def.get("kind", "")) == "device"
				and WiringGuide.part_text(id).contains(str(def.name).to_upper()))
	var keys := 0
	for n in WiringKeys.colour_names():
		if str(ItemCatalog.get_def(WiringKeys.key_id(WiringKeys.colour_names().find(n))).get("kind", "")) == "key":
			keys += 1
	_ok("eight key items", keys == 8)
