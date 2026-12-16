extends SceneTree

## Stage 8, generated traps (Docs/MineWiring.md 46): the rooms the kits lay,
## on a ground of the probe's own (flat, solid under plate 0; the wiring's
## solid_fn / lay_fn / clear_fn / mark_fn, as wiring_parts_probe's). What the
## real terrain does is --gate=wiring's (--dungeon).
##
##     godot --headless --path . --script res://tools/probes/wiring_dungeon_probe.gd
##
## What each group is for:
##   spikes    a spike corridor laid facing +x: every part and wire went where
##             its kit put it (no misses); 8 rows of 6 spike strips, a wire row
##             between each pair; laid again from its kind and seed it is the
##             same room, part for part (taken away first).
##   clock     ticked 160 times with nobody in it: the near half's spikes and
##             the far half's both come up, and almost never at once (a tick
##             or two as they swap) -- one half is always crossable.
##   hurt      a body standing on a near strip is hurt while its spikes are
##             up (the probe's hurt_fn), and not while they are down.
##   wall      a shot wire brick (its cells turned to air) leaves its rows
##             down for good: disarming works.
##   arrows    an arrow wall facing -z: no misses; nobody at the string, no
##             shot; a body crossing it: all four shooters fire one arrow
##             (7 left each); still on it, no more (a turn-on fires).
##   save      the rooms come back from the wiring's save (kind, seed,
##             facing, origin, stock with its slots, wire), and the parts with
##             them (the wiring's own save).
##   rearm     (step D2) the arrow wall's shooters, one arrow short each:
##             with a body inside the room, no re-arm however long; the body
##             60 m off (still within LOADED_M), after AWAY_TICKS they are
##             full again, once. In the spike corridor: a strip that spent
##             itself (`spend`, as a crumble tile does) comes back; one taken
##             as the player takes it (broken) does not; a spent one whose
##             cell has a brick in it now stays spent (nothing laid over the
##             player's brick). Spent and broken are saved.
##   bridge    (D3) a crumbling bridge: no misses; a walkway of 20 crumble
##             tiles; the pit's spikes up with nobody near (a NOT gate);
##             stepped on, a tile cracks and falls (spent), the tiles beside
##             it still hang; everyone away, it comes back.
##   third     the third step: its string strung; crossed once, twice: the
##             trapdoor stays shut; the third time it opens, then shuts again
##             (a pulse of 20 ticks).
##   slide     the slide: no misses; 24 crumble tiles, 54 ice tiles; the spike
##             rows at its end up; a crumble tile over the hole stepped on
##             falls.
##   stone     a trap stone placed facing +z lays a spike corridor in front
##             of it (its door two studs ahead); RMB: an arrow wall in its
##             place, the corridor's parts gone, one room.

var _pass := 0
var _fail := 0
var _extra := {}
var _holes := {}
var _placed := {}
var _bodies: Array = []
var _w: MineWiring = null
var _stone := 1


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


func _new_wiring() -> MineWiring:
	var w := MineWiring.new()
	w.solid_fn = _solid
	w.bodies_fn = func() -> Array: return _bodies
	w.players_fn = func() -> Array: return _bodies
	w.rect_fn = func(x: int, course: int, z: int) -> Vector4i: return _placed.get(Vector3i(x, course, z), Vector4i())
	w.clear_fn = func(lo: Vector3i, hi: Vector3i) -> Dictionary: return _box_edit(lo, hi, 0)
	w.lay_fn = _box_edit
	w.mark_fn = _mark
	w.animate = false
	root.add_child(w)
	return w


func _init() -> void:
	ItemCatalog.load_all(true)
	var names := Array(BrickTerrain.material_names())
	_stone = maxi(names.find("stone"), 1)
	_w = _new_wiring()
	WiringTraps.edit_fn = func(lo: Vector3i, hi: Vector3i, mat: int) -> void: _box_edit(lo, hi, mat)
	var hurt := [0]
	WiringFloor.hurt_fn = func(_w2, box: AABB, _m: float, _whole := false, _skip := INF) -> int:
		var n := 0
		for f: Vector3 in _bodies:
			if box.grow(0.1).has_point(f + Vector3(0, 0.05, 0)):
				n += 1
		hurt[0] += n
		return n
	print("spikes")
	var id := _spikes()
	print("clock")
	_clock(id)
	print("hurt")
	_hurt(id, hurt)
	print("wall")
	_wall(id)
	print("arrows")
	var aid := _arrows()
	print("save")
	_save(id, aid)
	print("rearm")
	_rearm(id, aid)
	print("bridge")
	_bridge()
	print("third")
	_third()
	print("slide")
	_slide()
	print("stone")
	_stone_part()
	WiringFloor.hurt_fn = Callable()
	WiringTraps.edit_fn = Callable()
	print("wiring_dungeon_probe: %d ok, %d failed" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _ticks(n: int) -> void:
	for i in n:
		_w.tick()


func _stock_items(w: MineWiring, id: int) -> Array:
	var out := []
	var r: Dictionary = w.rooms[id]
	for e: Dictionary in r.stock:
		out.append([e.item, (e.at as Vector3i) - (r.origin as Vector3i), int(e.facing), int(e.setting)])
	return out


func _count(w: MineWiring, id: int, item: String) -> int:
	var n := 0
	for e: Dictionary in w.rooms[id].stock:
		if str(e.item) == item and w.devices.has(e.at):
			n += 1
	return n


func _spikes() -> int:
	WiringDungeon.misses.clear()
	var id := WiringDungeon.make_room(_w, Vector3i(0, 0, 0), 0, "spike_corridor", 7)
	_ok("a spike corridor is laid (room %d)" % id, id > 0 and _w.rooms.has(id))
	_ok("every part and wire went where its kit put it (misses %s)" % [WiringDungeon.misses],
			WiringDungeon.misses.is_empty())
	var r: Dictionary = _w.rooms[id]
	_ok("8 rows of 6 spike strips (%d)" % _count(_w, id, "spike_strip"), _count(_w, id, "spike_strip") == 48)
	var lines := 0
	for c: Vector3i in r.cables:
		if c.z >= 0 and c.z < WiringDungeon.WIDE:
			lines += 1
	_ok("a wire row between each pair of rows (%d wire tiles in the corridor)" % lines, lines == 24)
	var first := _stock_items(_w, id)
	WiringDungeon.take_room(_w, id)
	_ok("taken away: its parts and wire are gone", _count_devices() == 0 and _w.cables.is_empty() and _w.rooms.is_empty())
	id = WiringDungeon.make_room(_w, Vector3i(0, 0, 0), 0, "spike_corridor", 7)
	_ok("laid again from its kind and seed: the same room, part for part", _stock_items(_w, id) == first)
	return id


func _count_devices() -> int:
	return _w.devices.size()


func _strip(id: int, i: int, k: int) -> Dictionary:
	var c := WiringDungeon.at(_w.rooms[id], i, 0, k)
	return _w.devices.get(c, {})


func _clock(id: int) -> void:
	_bodies = []
	var near_up := 0
	var far_up := 0
	var both := 0
	for t in 160:
		_w.tick()
		var a := bool(_strip(id, 2, 2).get("on", false))
		var b := bool(_strip(id, 2, 11).get("on", false))
		near_up += 1 if a else 0
		far_up += 1 if b else 0
		both += 1 if a and b else 0
	_ok("the near half's spikes come up (%d of 160 ticks)" % near_up, near_up >= 40)
	_ok("the far half's spikes come up (%d of 160 ticks)" % far_up, far_up >= 40)
	_ok("almost never both at once (%d ticks)" % both, both <= 16)


func _hurt(id: int, hurt: Array) -> void:
	var r: Dictionary = _w.rooms[id]
	var c := WiringDungeon.at(r, 2, 0, 2)
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var feet := Vector3((c.x + 0.5) * stud, (c.y + 1) * plate, (c.z + 0.5) * stud)
	_bodies = [feet]
	var up_hurt := 0
	var down_hurt := 0
	for t in 120:
		var before: int = hurt[0]
		_w.tick()
		var got: int = hurt[0] - before
		if bool(_strip(id, 2, 2).get("on", false)):
			up_hurt += got
		else:
			down_hurt += got
	_bodies = []
	_ok("a body on a near strip is hurt while its spikes are up (%d hits)" % up_hurt, up_hurt >= 2)
	_ok("and never while they are down (%d)" % down_hurt, down_hurt == 0)


func _wall(id: int) -> void:
	var r: Dictionary = _w.rooms[id]
	# The wire brick in the left wall at the first near line (k = 3).
	var b := WiringDungeon.at(r, -1, 0, 3)
	_w._edited(_box_edit(b, b + Vector3i(0, 2, 0), 0))
	var up := 0
	for t in 80:
		_w.tick()
		if bool(_strip(id, 2, 2).get("on", false)) or bool(_strip(id, 2, 4).get("on", false)):
			up += 1
	var other := 0
	for t in 40:
		_w.tick()
		if bool(_strip(id, 2, 6).get("on", false)):
			other += 1
	_ok("its wire brick shot: the rows either side of that line stay down (%d ticks up)" % up, up == 0)
	_ok("the next line's rows still work (%d ticks up)" % other, other > 0)


func _arrows() -> int:
	WiringDungeon.misses.clear()
	var id := WiringDungeon.make_room(_w, Vector3i(60, 0, 0), 3, "arrow_wall", 11)
	_ok("an arrow wall is laid facing -z (room %d)" % id, id > 0)
	_ok("no misses (%s)" % [WiringDungeon.misses], WiringDungeon.misses.is_empty())
	var r: Dictionary = _w.rooms[id]
	var shooters := []
	for e: Dictionary in r.stock:
		if str(e.item) == "dispenser" and _w.devices.has(e.at):
			shooters.append(e.at)
	_ok("four shooters, loaded (%d)" % shooters.size(), shooters.size() == 4)
	var hooks := 0
	for e: Dictionary in r.stock:
		if str(e.item) == "trip_hook" and _w.pairs.has(e.at):
			hooks += 1
	_ticks(3)
	for e: Dictionary in r.stock:
		if str(e.item) == "trip_hook" and _w.pairs.has(e.at):
			hooks += 1
	_ok("the string is strung between its hooks (%d hook ends)" % hooks, hooks >= 2)
	_ticks(10)
	var fired := 0
	for c: Vector3i in shooters:
		fired += int(_w.devices[c].get("fired", 0))
	_ok("nobody at the string: no shot (%d)" % fired, fired == 0)
	var mid := WiringDungeon.at(r, 3, 0, 6)
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	_bodies = [Vector3((mid.x + 0.5) * stud, mid.y * plate, (mid.z + 0.5) * stud)]
	_ticks(6)
	fired = 0
	var left := []
	for c: Vector3i in shooters:
		fired += int(_w.devices[c].get("fired", 0))
		var s = _w.devices[c].slots[0]
		left.append(s.count if s != null else 0)
	_ok("a body crossing it: all four shooters fire (%d shots, %s left)" % [fired, left],
			fired == 4 and left == [7, 7, 7, 7])
	_ticks(10)
	var again := 0
	for c: Vector3i in shooters:
		again += int(_w.devices[c].get("fired", 0))
	_ok("still on it: no more (%d shots)" % again, again == 4)
	_bodies = []
	_ticks(10)
	return id


func _save(id: int, aid: int) -> void:
	var saved := _w.to_save()
	var w2 := _new_wiring()
	w2.restore(saved)
	_ok("both rooms come back (%d)" % w2.rooms.size(), w2.rooms.size() == 2)
	if w2.rooms.size() != 2:
		return
	var a: Dictionary = _w.rooms[id]
	var b: Dictionary = w2.rooms[id]
	_ok("kind, seed, facing and origin kept", a.kind == b.kind and int(a.seed) == int(b.seed)
			and int(a.facing) == int(b.facing) and a.origin == b.origin and a.lo == b.lo and a.hi == b.hi)
	_ok("its stock and wire kept (%d, %d)" % [b.stock.size(), b.cables.size()],
			_stock_items(_w, id) == _stock_items(w2, id) and a.cables == b.cables)
	var slots := false
	for e: Dictionary in w2.rooms[aid].stock:
		if str(e.item) == "dispenser":
			slots = e.get("slots", []) == [["arrow", WiringDungeon.ARROWS]]
	_ok("a shooter's stock remembers its arrows", slots)
	var parts := 0
	for e: Dictionary in w2.rooms[id].stock:
		if w2.devices.has(e.at) and String(w2.devices[e.at].item) == str(e.item):
			parts += 1
	_ok("its parts are back as devices (%d of %d)" % [parts, w2.rooms[id].stock.size()], parts == w2.rooms[id].stock.size())
	w2.queue_free()


func _shots_left(aid: int) -> Array:
	var out := []
	for e: Dictionary in _w.rooms[aid].stock:
		if str(e.item) == "dispenser" and _w.devices.has(e.at):
			var s = _w.devices[e.at].slots[0]
			out.append(s.count if s != null else 0)
	return out


func _rearm(id: int, aid: int) -> void:
	var stud := BrickWorld.get_stud_metres()
	var r: Dictionary = _w.rooms[aid]
	_ok("the arrow wall wants re-arming (%s left)" % [_shots_left(aid)], WiringDungeon.needs(_w, r))
	WiringDungeon.rearmed = 0
	var inside := WiringDungeon.at(r, 3, 0, 1)   # inside its door, off the string
	_bodies = [Vector3((inside.x + 0.5) * stud, 0.0, (inside.z + 0.5) * stud)]
	_ticks(PuzzleSites.AWAY_TICKS + 20)
	_ok("someone inside: not re-armed however long (%s left, %d re-armed)" % [_shots_left(aid), WiringDungeon.rearmed],
			_shots_left(aid) == [7, 7, 7, 7] and WiringDungeon.rearmed == 0)
	_bodies = [Vector3(10.0, 0.0, 60.0)]
	_ticks(PuzzleSites.AWAY_TICKS - 20)
	_ok("everyone 60 m off: not yet before AWAY_TICKS (%s)" % [_shots_left(aid)], _shots_left(aid) == [7, 7, 7, 7])
	_ticks(30)
	_ok("after AWAY_TICKS: the shooters are full again, once (%s, %d re-armed)" % [_shots_left(aid), WiringDungeon.rearmed],
			_shots_left(aid) == [8, 8, 8, 8] and WiringDungeon.rearmed == 1)
	# The spike corridor: one spent, one broken, one spent and built over.
	var s: Dictionary = _w.rooms[id]
	var c1 := WiringDungeon.at(s, 0, 0, 2)
	var c2 := WiringDungeon.at(s, 1, 0, 2)
	var c3 := WiringDungeon.at(s, 2, 0, 2)
	WiringDungeon.spend(_w, c1)
	_w.remove_device(c1, false)
	_w.remove_device(c2, true)
	WiringDungeon.spend(_w, c3)
	_w.remove_device(c3, false)
	_w._edited(_box_edit(c3, c3, _stone))   # the player's brick where it stood
	_ok("spent and broken told apart (spent %s, broken %s)" % [s.spent.keys(), s.broken.keys()],
			s.spent.has(c1) and s.spent.has(c3) and s.broken.has(c2) and not s.spent.has(c2))
	var saved := _w.to_save()
	var w2 := _new_wiring()
	w2.restore(saved)
	var s2: Dictionary = w2.rooms.get(id, {})
	_ok("spent and broken are saved", not s2.is_empty() and s2.spent.has(c1) and s2.spent.has(c3) and s2.broken.has(c2))
	w2.queue_free()
	_ticks(PuzzleSites.AWAY_TICKS + 10)
	_ok("re-armed: the spent strip is back", _w.devices.has(c1) and _w.devices[c1].item == &"spike_strip")
	_ok("the broken one is not", not _w.devices.has(c2) and s.broken.has(c2))
	_ok("nothing is laid over the player's brick: that one stays spent", not _w.devices.has(c3) and s.spent.has(c3))
	_bodies = []


func _feet_on(r: Dictionary, i: int, y: int, k: int) -> Vector3:
	var c := WiringDungeon.at(r, i, y, k)
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	return Vector3((c.x + 0.5) * stud, c.y * plate, (c.z + 0.5) * stud)


func _dev(r: Dictionary, i: int, y: int, k: int) -> Dictionary:
	return _w.devices.get(WiringDungeon.at(r, i, y, k), {})


func _bridge() -> void:
	WiringDungeon.misses.clear()
	var id := WiringDungeon.make_room(_w, Vector3i(120, 0, 0), 0, "crumbling_bridge", 3)
	_ok("a crumbling bridge is laid, nothing missed (%s)" % [WiringDungeon.misses], id > 0 and WiringDungeon.misses.is_empty())
	if id == 0:
		return
	var r: Dictionary = _w.rooms[id]
	_ok("a walkway of 20 crumble tiles (%d)" % _count(_w, id, "crumble_tile"), _count(_w, id, "crumble_tile") == 20)
	_bodies = []
	_ticks(4)
	_ok("the pit's spikes are up with nobody near", bool(_dev(r, 2, -WiringDungeon.PIT, 7).get("on", false))
			and bool(_dev(r, 2, -WiringDungeon.PIT, 5).get("on", false)))
	var tile := WiringDungeon.at(r, 2, 0, 6)
	_bodies = [_feet_on(r, 2, 1, 6)]
	_ticks(3)
	var cracked := bool(_dev(r, 2, 0, 6).get("cracked", false))
	_ticks(12)
	_bodies = []
	_ok("stepped on, a tile cracks and falls (%s, gone %s, spent %s)" % [cracked, not _w.devices.has(tile), r.spent.has(tile)],
			cracked and not _w.devices.has(tile) and r.spent.has(tile))
	_ok("the tiles beside it still hang", _w.devices.has(WiringDungeon.at(r, 2, 0, 7)) and _w.devices.has(WiringDungeon.at(r, 3, 0, 6)))
	_bodies = [Vector3(10.0, 0.0, 60.0)]
	_ticks(PuzzleSites.AWAY_TICKS + 10)
	_bodies = []
	_ok("everyone away: it comes back", _w.devices.has(tile) and _w.devices[tile].item == &"crumble_tile" and not r.spent.has(tile))


func _third() -> void:
	WiringDungeon.misses.clear()
	var id := WiringDungeon.make_room(_w, Vector3i(180, 0, 0), 0, "third_step", 5)
	_ok("the third step is laid, nothing missed (%s)" % [WiringDungeon.misses], id > 0 and WiringDungeon.misses.is_empty())
	if id == 0:
		return
	var r: Dictionary = _w.rooms[id]
	_bodies = []
	_ticks(4)
	var hook := WiringDungeon.at(r, 1, 0, 4)
	_ok("its string is strung", _w.pairs.has(hook))
	var door := WiringDungeon.at(r, 2, 0, 8)
	var opened := []
	for n in 3:
		var was := false
		_bodies = [_feet_on(r, 2, 0, 4)]
		for t in 6:
			_w.tick()
			was = was or bool(_w.devices.get(door, {}).get("on", false))
		_bodies = []
		for t in 30:
			_w.tick()
			was = was or bool(_w.devices.get(door, {}).get("on", false))
		opened.append(was)
	_ok("crossed once, twice: the trapdoor stays shut; the third time it opens (%s)" % [opened], opened == [false, false, true])
	_ticks(10)
	_ok("and shuts again", _w.devices.has(door) and not bool(_w.devices[door].on))


func _slide() -> void:
	WiringDungeon.misses.clear()
	var id := WiringDungeon.make_room(_w, Vector3i(240, 0, 0), 0, "slide", 9)
	_ok("the slide is laid, nothing missed (%s)" % [WiringDungeon.misses], id > 0 and WiringDungeon.misses.is_empty())
	if id == 0:
		return
	var r: Dictionary = _w.rooms[id]
	_ok("24 crumble tiles, 54 ice tiles (%d, %d)" % [_count(_w, id, "crumble_tile"), _count(_w, id, "ice_tile")],
			_count(_w, id, "crumble_tile") == 24 and _count(_w, id, "ice_tile") == 54)
	_bodies = []
	_ticks(4)
	var sp := int(r.long) - 6
	_ok("the spike rows at its end are up", bool(_dev(r, 3, 0, sp).get("on", false)) and bool(_dev(r, 3, 0, sp + 2).get("on", false)))
	var tile := WiringDungeon.at(r, 2, 0, 1)
	_bodies = [_feet_on(r, 2, 1, 1)]
	_ticks(15)
	_bodies = []
	_ok("a crumble tile over the hole, stepped on, falls (spent)", not _w.devices.has(tile) and r.spent.has(tile))


func _stone_part() -> void:
	_w.clear()
	var c := Vector3i(0, 0, 80)
	WiringDungeon.misses.clear()
	var ok := _w.place_device(c, &"trap_stone", false, false, 2)
	_ok("a trap stone is placed facing +z", ok)
	var id := WiringDungeon.room_of_stone(_w, c)
	_ok("it lays a spike corridor in front of it (room %d)" % id, id > 0 and _w.rooms[id].kind == "spike_corridor")
	if id == 0:
		return
	var r: Dictionary = _w.rooms[id]
	var door := WiringDungeon.at(r, WiringDungeon.WIDE / 2 - 1, 0, -1)
	_ok("its door is two studs past the stone, on its middle (%s)" % [door], door == c + Vector3i(0, 0, 3) and not _w._solid(door))
	_ok("no misses (%s)" % [WiringDungeon.misses], WiringDungeon.misses.is_empty())
	var strips := _count(_w, id, "spike_strip")
	_w.use_device(c)
	var id2 := WiringDungeon.room_of_stone(_w, c)
	var left := 0
	for k in _w.devices:
		if _w.devices[k].item == &"spike_strip":
			left += 1
	_ok("RMB: an arrow wall in its place, the corridor's %d strips gone (%d left), one room" % [strips, left],
			id2 > 0 and _w.rooms[id2].kind == "arrow_wall" and left == 0 and _w.rooms.size() == 1)
