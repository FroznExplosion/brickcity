extends SceneTree

## Teleporters (Docs/MineWiring.md 43, 44): the rules, on a ground of the
## probe's own. Movers come from the probe (WiringPortal.movers_fn) and the
## sends are recorded (send_fn), not made; the real moves, the far jump's wait
## and the veil are --gate=wiring --portals'.
##
##     godot --headless --path . --script res://tools/probes/wiring_portal_probe.gd
##
## What each group is for:
##   pads      two pads on one channel: a mover on the first goes to the
##             second's top; arrived, it does not bounce back until it has left
##             the pad; back on it later: home again. A pad of another channel
##             takes nothing. The far one pulses out of its sides.
##   ring      three on one channel: A -> B -> C -> A, in laying order.
##   doorway   a portal facing +x, one facing +z: walking into the first
##             (moving -x) comes out of the second's front moving +z.
##   power     a wired pad (a lever beside it, off): shut; the lever on: open.
##   save      the laying order (the ring) comes back.
##   inbox     the far pad's ground not loaded (the probe's loaded_fn): a
##             dropped item sent there waits in its inbox (its speed kept) and
##             comes out once the ground is (the probe's deliver_fn); a wild
##             creature left near a pad is kept by it on a high roll, goes to
##             the far pad's inbox on a low one, and one 10 m off is not kept;
##             an inbox is saved.
##   biome     the biome table loads; an end whose sender is not loaded lets
##             out a creature of the sender's biome when its time comes (the
##             probe's biome_fn: Taiga, roll 0: its first creature); shut in
##             (the probe's free_fn): nothing, counted; the sender loaded too:
##             nothing.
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


var _movers: Array = []
var _sends: Array = []


func _init() -> void:
	ItemCatalog.load_all(true)
	var names := Array(BrickTerrain.material_names())
	_stone = maxi(names.find("stone"), 1)
	_w = MineWiring.new()
	_w.solid_fn = _solid
	_w.bodies_fn = func() -> Array: return _bodies
	WiringPortal.movers_fn = func() -> Array: return _movers
	WiringPortal.send_fn = func(m: Dictionary, feet: Vector3, vel: Vector3, dir: Vector3) -> void:
		_sends.append({"id": m.id, "feet": feet, "vel": vel, "dir": dir})
	root.add_child(_w)
	_pads(_w)
	_ring(_w)
	_doorway(_w)
	_power(_w)
	_save(_w)
	_inboxes(_w)
	_biomes(_w)
	_items()
	WiringPortal.movers_fn = Callable()
	WiringPortal.send_fn = Callable()
	WiringPortal.loaded_fn = Callable()
	WiringPortal.deliver_fn = Callable()
	WiringPortal.roll_fn = Callable()
	WiringPortal.biome_fn = Callable()
	WiringPortal.free_fn = Callable()
	WiringPortal.arrive_fn = Callable()
	_w.queue_free()
	print("WIRING-PORTAL-PROBE %s (%d ok, %d fail)" % ["PASS" if _fail == 0 else "FAIL", _pass, _fail])
	quit(0 if _fail == 0 else 1)


func _fresh(w: MineWiring) -> void:
	w.clear()
	_movers.clear()
	_sends.clear()
	w.tick()


func _ticks(w: MineWiring, n: int) -> void:
	for i in n:
		w.tick()


## A mover standing on (in) the part at `c`.
func _on(w: MineWiring, c: Vector3i, id = "p", vel := Vector3.ZERO) -> Dictionary:
	var box := w.device_box(c)
	return {"id": id, "kind": "player", "pos": Vector3(box.get_center().x, box.position.y + box.size.y * 0.5 + 0.1, box.get_center().z),
			"vel": vel, "ref": null}


func _pads(w: MineWiring) -> void:
	print("pads")
	_fresh(w)
	var a := Vector3i(0, 0, 0)
	var b := Vector3i(10, 0, 0)
	_ok("two pads on one channel", w.place_device(a, &"teleport_pad") and w.place_device(b, &"teleport_pad"))
	_ticks(w, 2)
	_movers = [_on(w, a)]
	w.tick()
	_ok("on the first: sent to the second's top (%s)" % [_sends], _sends.size() == 1
			and absf((_sends[0].feet as Vector3).x - w.device_box(b).get_center().x) < 0.01)
	_ok("the far one pulses", int(w.devices[b].out) == 15)
	_movers = [_on(w, b)]
	_ticks(w, 3)
	_ok("arrived on the second: no bounce back", _sends.size() == 1)
	_movers = []
	_ticks(w, 2)
	_movers = [_on(w, b)]
	w.tick()
	_ok("off it, then on again: home to the first", _sends.size() == 2
			and absf((_sends[1].feet as Vector3).x - w.device_box(a).get_center().x) < 0.01)
	var c := Vector3i(20, 0, 0)
	w.place_device(c, &"teleport_pad")
	w.use_device(c)
	_movers = [_on(w, c, "q")]
	_ticks(w, 2)
	_ok("a pad alone on another channel takes nothing (%s)" % w.readout({"device": c}), _sends.size() == 2
			and w.readout({"device": c}).contains("alone"))


func _ring(w: MineWiring) -> void:
	print("ring")
	_fresh(w)
	var cs := [Vector3i(0, 0, 0), Vector3i(10, 0, 0), Vector3i(20, 0, 0)]
	for c in cs:
		w.place_device(c, &"teleport_pad")
	_ok("three on one channel go round in laying order", WiringPortal.next_of(w, cs[0]) == cs[1]
			and WiringPortal.next_of(w, cs[1]) == cs[2] and WiringPortal.next_of(w, cs[2]) == cs[0])


func _doorway(w: MineWiring) -> void:
	print("doorway")
	_fresh(w)
	var p1 := Vector3i(0, 0, 10)
	var p2 := Vector3i(20, 0, 10)
	_ok("a portal facing +x and one facing +z", w.place_device(p1, &"portal", false, false, 0)
			and w.place_device(p2, &"portal", false, false, 2))
	_ticks(w, 2)
	var m := _on(w, p1, "p", Vector3(-3, 0, 0))
	m.pos = Vector3(w.device_box(p1).get_center().x, 0.5, w.device_box(p1).get_center().z)
	_movers = [m]
	w.tick()
	_ok("walking into the first (moving -x): out of the second's front moving +z (%s)" % [_sends],
			_sends.size() == 1 and (_sends[0].vel as Vector3).z > 2.9 and (_sends[0].dir as Vector3).z > 0.9
			and (_sends[0].feet as Vector3).z > w.device_box(p2).end.z)


func _power(w: MineWiring) -> void:
	print("power")
	_fresh(w)
	var a := Vector3i(0, 0, 0)
	var b := Vector3i(10, 0, 0)
	var lev := Vector3i(-1, 0, 0)
	w.place_device(a, &"teleport_pad")
	w.place_device(b, &"teleport_pad")
	w.place_device(lev, &"lever")
	_ticks(w, 2)
	_movers = [_on(w, a)]
	_ticks(w, 2)
	_ok("wired, the lever off: shut (%s)" % w.readout({"device": a}), _sends.is_empty() and not bool(w.devices[a].on))
	_movers = []
	w.use_device(lev)
	_ticks(w, 2)
	_movers = [_on(w, a)]
	w.tick()
	_ok("the lever on: open, sent", _sends.size() == 1)


func _save(w: MineWiring) -> void:
	print("save")
	_fresh(w)
	var cs := [Vector3i(20, 0, 0), Vector3i(0, 0, 0), Vector3i(10, 0, 0)]
	for c in cs:
		w.place_device(c, &"teleport_pad")
	var saved := w.to_save()
	w.clear()
	w.restore(JSON.parse_string(JSON.stringify(saved)))
	_ok("the laying order comes back", WiringPortal.next_of(w, cs[0]) == cs[1] and WiringPortal.next_of(w, cs[2]) == cs[0])


var _loaded := true
var _delivered: Array = []
var _roll := 0.5


func _inboxes(w: MineWiring) -> void:
	print("inbox")
	_fresh(w)
	var a := Vector3i(0, 0, 0)
	var b := Vector3i(10, 0, 0)
	w.place_device(a, &"teleport_pad")
	w.place_device(b, &"teleport_pad")
	WiringPortal.send_fn = Callable()      # the real send, to see the inbox
	WiringPortal.loaded_fn = func(_p: Vector3) -> bool: return _loaded
	WiringPortal.deliver_fn = func(c: Vector3i, e: Dictionary, feet: Vector3, vel: Vector3) -> void:
		_delivered.append([c, e, feet, vel])
	WiringPortal.roll_fn = func() -> float: return _roll
	_loaded = false
	var drop := {"stack": ItemStack.make(&"stone", 3), "pos": Vector3.ZERO, "vel": Vector3(2, 1, 0), "node": null, "rest": false}
	var m := _on(w, a, "drop1")
	m.kind = "drop"
	m.vel = Vector3(2, 1, 0)
	m.ref = drop
	_movers = [m]
	w.tick()
	var box: Array = w.devices[b].get("inbox", [])
	_ok("an item sent to an unloaded pad waits in its inbox, its speed kept (%s)" % w.readout({"device": b}),
			box.size() == 1 and str(box[0].kind) == "drop" and is_equal_approx(float(box[0].vel[0]), 2.0)
			and w.readout({"device": b}).contains("1 items"))
	_movers = []
	_ticks(w, 3)
	_ok("still waiting while unloaded", _delivered.is_empty())
	_loaded = true
	w.tick()
	_ok("loaded: it comes out at the pad, still moving", _delivered.size() == 1 and _delivered[0][0] == b
			and (_delivered[0][3] as Vector3).x > 1.9 and (w.devices[b].get("inbox", []) as Array).is_empty())
	var near := w.device_box(a).get_center() + Vector3(1.0, 0, 0)
	_roll = 0.9
	_ok("a creature left by a pad, a high roll: kept by it", WiringPortal.keep_mob(w, &"deer", near, 30.0)
			and (w.devices[a].inbox as Array).size() == 1)
	_roll = 0.1
	_ok("a low roll: gone through, in the far pad's inbox", WiringPortal.keep_mob(w, &"wolf", near, 20.0)
			and (w.devices[b].get("inbox", []) as Array).size() == 1)
	_ok("one 10 m off: not kept", not WiringPortal.keep_mob(w, &"pig", near + Vector3(10, 0, 0), 10.0))
	_loaded = false
	var saved := w.to_save()
	w.clear()
	w.restore(JSON.parse_string(JSON.stringify(saved)))
	_ok("inboxes saved", (w.devices[a].get("inbox", []) as Array).size() == 1
			and str((w.devices[b].get("inbox", []) as Array)[0].creature) == "wolf")
	WiringPortal.send_fn = func(mm: Dictionary, feet: Vector3, vel: Vector3, dir: Vector3) -> void:
		_sends.append({"id": mm.id, "feet": feet, "vel": vel, "dir": dir})
	WiringPortal.loaded_fn = Callable()
	WiringPortal.deliver_fn = Callable()


var _arrived: Array = []
var _free := true


func _biomes(w: MineWiring) -> void:
	print("biome")
	_fresh(w)
	var table := WiringPortal.biome_table()
	_ok("the biome table loads (%d biomes; Taiga %s)" % [table.size(), table.get("Taiga", {})], table.size() >= 10
			and (table.get("Taiga", {}) as Dictionary).has("wolf"))
	var a := Vector3i(0, 0, 0)
	var b := Vector3i(40, 0, 0)
	w.place_device(a, &"teleport_pad")
	w.place_device(b, &"teleport_pad")
	var bx: float = w.device_box(b).get_center().x
	WiringPortal.loaded_fn = func(p: Vector3) -> bool: return absf(p.x - bx) > 1.0   # b's side not loaded
	WiringPortal.biome_fn = func(_p: Vector3) -> String: return "Taiga"
	WiringPortal.free_fn = func(_p: Vector3) -> bool: return _free
	WiringPortal.arrive_fn = func(c: Vector3i, kind: String) -> void: _arrived.append([c, kind])
	WiringPortal.roll_fn = func() -> float: return 0.0
	_movers = []
	w.devices[a].next_arrival = 0
	w.devices[b].next_arrival = 1 << 30
	w.tick()
	var first: String = str(WiringPortal.pick(table.Taiga, 0.0))
	_ok("its time come, a %s of the far side's biome walks out of it (%s)" % [first, _arrived], _arrived.size() == 1
			and _arrived[0][0] == a and _arrived[0][1] == first)
	_ok("and its next is minutes off", int(w.devices[a].next_arrival) >= w.ticks + WiringPortal.ARRIVE_MIN - 1)
	_free = false
	w.devices[a].next_arrival = 0
	w.tick()
	_ok("shut in: nothing comes, counted", _arrived.size() == 1 and int(w.devices[a].get("shut_out", 0)) == 1)
	_free = true
	WiringPortal.loaded_fn = func(_p: Vector3) -> bool: return true
	w.devices[a].next_arrival = 0
	w.tick()
	_ok("the sender loaded too: nothing (it would walk through itself)", _arrived.size() == 1)
	WiringPortal.loaded_fn = Callable()


func _items() -> void:
	print("items")
	for id in [&"portal", &"teleport_pad"]:
		var def := ItemCatalog.get_def(id)
		_ok("%s: a device item, in the wiring guide" % id, str(def.get("kind", "")) == "device"
				and WiringGuide.part_text(id).contains(str(def.name).to_upper()))
