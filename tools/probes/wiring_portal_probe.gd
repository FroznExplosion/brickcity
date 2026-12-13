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
	_items()
	WiringPortal.movers_fn = Callable()
	WiringPortal.send_fn = Callable()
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


func _items() -> void:
	print("items")
	for id in [&"portal", &"teleport_pad"]:
		var def := ItemCatalog.get_def(id)
		_ok("%s: a device item, in the wiring guide" % id, str(def.get("kind", "")) == "device"
				and WiringGuide.part_text(id).contains(str(def.name).to_upper()))
