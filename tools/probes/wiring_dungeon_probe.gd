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
##   collapse  (D4) a collapsing bridge: no misses; four release bricks
##             holding a deck (one placed brick, 2 x 10); the tiles before it
##             -> after the delay all four
##             let go; the deck gone (the collapse's part, done here by hand):
##             everyone away, it is laid again and they hold.
##   crusher   the crusher hall: no misses; both slabs hang up; someone on
##             the first slab's tiles: it comes down on them (hurt -- the
##             probe's hurt_fn takes the body's whole box for a crush), the
##             second stays up; off: it goes up again. The left blade hurts
##             one in its sweep, not one on the far side.
##   temple    the temple run: no misses; the idol (a jug) weighs on its plate, the
##             boulder waits; the idol taken, the boulder is let go (spent);
##             re-armed without its idol it does not come back (broken: the
##             room wants nothing more).
##   cavein    the cave-in: no misses; the block hangs on four release
##             bricks; crossing the string, after the delay, they let go;
##             the block gone: re-armed, laid again and held.
##   laser     (D5) the laser hall: no misses; three receivers lit (the chest
##             one round two mirrors), no shot; a body in the shin beam: its
##             receiver dark, the four shooters fire, the alarm sounds; the
##             chest beam cut on its first crossing: they fire again; nobody
##             in the beams: all lit; everyone away: the shooters full.
##   smoke     smoke and spikes: no misses; the turret shoots someone in the
##             clear; the tiles at the way in: both vents smoke, the spikes
##             after a delay, the turret blind in the smoke; the spikes' pulse
##             over; the smoke thins and the turret sees again.
##   guard     the guard post: no misses; someone inside who came round the
##             tiles: the turret sleeps; across the way in's tiles it wakes
##             after the delay and shoots, stays awake deeper in; across the
##             way out's tiles it sleeps; everyone away: its arrows filled.
##   stone     a trap stone placed facing +z lays a spike corridor in front
##             of it (its door two studs ahead); RMB: an arrow wall in its
##             place, the corridor's parts gone, one room.
##   plan      (D6) a dungeon's plan: same seed, same plan; an entry, 2-5
##             trap rooms, the vault; no room of an easier tier after a
##             harder one; after the temple run the next room is RISE higher.
##   loot      the vault's table (content/base/data/loot/dungeon_vault.json)
##             is read; a roll is known items only, the same for the same
##             seed, more for a longer dungeon; no guns or shields.
##   dungeon   a dungeon with the temple run: nothing laid in the frame it
##             was planned in, then one piece a tick, nothing missed; each
##             way out is air on the next way in, a floor under it; the vault
##             holds its site, its door shut and bound, the locked chest locked
##             with the table's loot, the chamber sealed; solved: the door
##             opens, the chest opens, the seal lets go. Saved half laid, the
##             load lays the rest; a vault saved and loaded is sealed again.
##   vaults    each puzzle kind a vault may hold lays on a plain floor; a
##             vault taken leaves no site, part or chest.
##   stone_dungeon  shift + RMB on the trap stone: its room taken, a dungeon
##             laid in front of it; again: another one (a new seed); RMB: the
##             dungeon taken (rooms, sites, chests), one room in its place.
##   world     (D8, DungeonWorld, MineWiring.md 46.10) on a made-up ground:
##             a region's site the same for the same seed, about CHANCE of
##             regions with one, none within KEEP of a temple or a town; on
##             level ground every roof COVER plates under it, the entry's
##             floor on a course line, the mouth's floor a course over the
##             ground; a valley in +x: neither the chain under it nor the
##             mouth down in it (MIN_DEPTH), another facing; over the sea, or
##             a stair deeper than the cap: none;
##             the world's tend: the mouth laid at once (each step's air over
##             a solid tread), the chain a piece a tick from the entry at the
##             stair's foot, nothing missed; the region done, nothing more
##             there; saved and loaded, the regions done kept.
##   tracks    (D7, MineWiring.md 46.11) a dungeon's plan puts mine tracks
##             between some trap rooms (never after the entry or before the
##             vault, never two together, at most two). The MINE TRACK: its
##             cart held at the stop rail until the button, then the
##             boosters take it over the hump to the far station and it is
##             held there. THE LAST RIDE: someone on the deck: it holds; a cart
##             pushed in: the deck drops after the delay, the cart, its rails
##             and the deck gone -- spent, not broken; re-armed: deck, rails and
##             cart back. THE WRONG TURN: two carts go straight on to the far
##             station, the third takes the turn and drops with the deck.
##             Saved: a room's carts; taken: its carts gone.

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
	WiringFloor.hurt_fn = func(_w2, box: AABB, _m: float, whole := false, _skip := INF) -> int:
		var n := 0
		for f: Vector3 in _bodies:
			if whole:
				if AABB(f - Vector3(0.3, 0.0, 0.3), Vector3(0.6, 1.8, 0.6)).intersects(box):
					n += 1
			elif box.grow(0.1).has_point(f + Vector3(0, 0.05, 0)):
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
	print("collapse")
	_collapse()
	print("crusher")
	_crusher(hurt)
	print("temple")
	_temple()
	print("cavein")
	_cave_in()
	print("laser")
	_laser_hall()
	print("smoke")
	_smoke()
	print("guard")
	_guard()
	print("stone")
	_stone_part()
	print("plan")
	_plan()
	print("loot")
	_loot()
	print("dungeon")
	_dungeon()
	print("vaults")
	_vault_kinds()
	print("stone_dungeon")
	_stone_dungeon()
	print("world")
	_world()
	print("tracks")
	_tracks()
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
	# Near the tile's corner away from the two checked beside it: from its
	# middle a body's footprint (WiringFloor.BODY_REACH) reaches them too.
	var on := _feet_on(r, 2, 1, 6)
	var sh := (on - _feet_on(r, 3, 1, 7)).sign() * 0.12
	sh.y = 0.0
	_bodies = [on + sh]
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


func _laid(kind: String, at: Vector3i, sd: int) -> Dictionary:
	WiringDungeon.misses.clear()
	var id := WiringDungeon.make_room(_w, at, 0, kind, sd)
	_ok("%s is laid, nothing missed (%s)" % [kind, WiringDungeon.misses], id > 0 and WiringDungeon.misses.is_empty())
	return _w.rooms.get(id, {})


func _all_on(cells: Array) -> bool:
	for c: Vector3i in cells:
		if not _w.devices.has(c) or not bool(_w.devices[c].on):
			return false
	return true


func _none_on(cells: Array) -> bool:
	for c: Vector3i in cells:
		if not _w.devices.has(c) or bool(_w.devices[c].on) or not _w._solid(c):
			return false
	return true


func _drop_relay(r: Dictionary) -> void:
	for e: Array in r.relay:
		_w._edited(_box_edit(e[0], e[1], 0))


## Everyone 40 m off room `r` (out of AWAY_M, within LOADED_M) for AWAY_TICKS.
func _away_rearm(r: Dictionary) -> void:
	var stud := BrickWorld.get_stud_metres()
	var mid := (Vector3(r.lo) + Vector3(r.hi) + Vector3.ONE) * 0.5 * stud
	_bodies = [Vector3(mid.x, 0.0, mid.z + 40.0)]
	_ticks(PuzzleSites.AWAY_TICKS + 40)
	_bodies = []


func _collapse() -> void:
	var r := _laid("collapsing_bridge", Vector3i(300, 0, 0), 11)
	if r.is_empty():
		return
	_bodies = []
	_ticks(4)
	var rel := [WiringDungeon.at(r, 2, -6, 4), WiringDungeon.at(r, 3, -6, 4), WiringDungeon.at(r, 2, -6, 13), WiringDungeon.at(r, 3, -6, 13)]
	var deck := WiringDungeon.at(r, 2, -2, 8)
	var dc := Vector3i(deck.x, -1, deck.z)
	_ok("four release bricks laid and holding, the deck on them (one placed brick: %s)" % [_placed.get(dc, Vector4i())],
			_none_on(rel) and _w._solid(deck) and _placed.has(dc) and _placed[dc].z * _placed[dc].w == 20)
	_bodies = [_feet_on(r, 3, 1, 1)]
	_ticks(2)
	_bodies = []
	var early := _all_on(rel)
	var went := false
	for i in 14:
		_w.tick()
		went = went or _all_on(rel)
	_ok("the tiles -> after the delay, all four let go (not at once: %s)" % (not early), went and not early)
	_drop_relay(r)
	_ok("the deck gone: the room wants re-arming", WiringDungeon.needs(_w, r))
	_away_rearm(r)
	_ok("everyone away: the deck is laid again as one brick, the release bricks hold", _w._solid(deck) and _none_on(rel)
			and _placed.has(dc) and not WiringDungeon.needs(_w, r))


func _crusher(hurt: Array) -> void:
	var r := _laid("crusher_hall", Vector3i(360, 0, 0), 13)
	if r.is_empty():
		return
	_bodies = []
	_ticks(6)
	var up1 := WiringDungeon.at(r, 2, WiringDungeon.TALL - 3, 4)
	var dn1 := WiringDungeon.at(r, 2, 3, 4)
	var up2 := WiringDungeon.at(r, 2, WiringDungeon.TALL - 3, 10)
	_ok("both slabs hang up", _w._solid(up1) and _w._solid(up2) and not _w._solid(dn1))
	var h0: int = hurt[0]
	_bodies = [_feet_on(r, 2, 1, 5)]
	_ticks(24)
	_ok("someone stopping on the first slab's tiles: it comes down on them (hurt %d), the second stays up"
			% (int(hurt[0]) - h0), _w._solid(dn1) and not _w._solid(up1) and int(hurt[0]) > h0 and _w._solid(up2))
	_bodies = []
	_ticks(24)
	_ok("off the tiles: it goes up again", _w._solid(up1) and not _w._solid(dn1))
	h0 = hurt[0]
	_bodies = [_feet_on(r, 4, 0, 13)]
	_ticks(12)
	var far: int = int(hurt[0]) - h0
	h0 = hurt[0]
	_bodies = [_feet_on(r, 1, 0, 13)]
	_ticks(12)
	_ok("the left blade hurts one in its sweep (%d), not one on the far side (%d)" % [int(hurt[0]) - h0, far],
			int(hurt[0]) > h0 and far == 0)
	_bodies = []


func _temple() -> void:
	var r := _laid("temple_run", Vector3i(420, 0, 0), 17)
	if r.is_empty():
		return
	_bodies = []
	_ticks(6)
	var up: int = WiringDungeon.RISE.temple_run
	var land := int(r.long) - 3
	var bc := WiringDungeon.at(r, 2, up, land + 1)
	var sc := WiringDungeon.at(r, 1, up, land - 2)
	var pc := WiringDungeon.at(r, 1, up - 1, land - 2)
	_ok("the idol weighs on its plate (%d), the boulder waits" % int(_w.devices.get(pc, {}).get("out", -1)),
			_w.devices.has(sc) and _w.devices.has(bc) and int(_w.devices.get(pc, {}).get("out", 0)) > 0)
	var rolled0: int = _w.boulders_rolled
	_w.remove_device(sc, true)
	_ticks(4)
	_ok("the idol taken: the boulder is let go (spent)", not _w.devices.has(bc) and _w.boulders_rolled > rolled0
			and r.spent.has(bc))
	_away_rearm(r)
	_ok("re-armed without its idol: the boulder stays gone, the room wants nothing more",
			not _w.devices.has(bc) and r.broken.has(bc) and not r.spent.has(bc) and not WiringDungeon.needs(_w, r))


func _cave_in() -> void:
	var r := _laid("cave_in", Vector3i(480, 0, 0), 19)
	if r.is_empty():
		return
	_bodies = []
	_ticks(4)
	var t := WiringDungeon.TALL + 6
	var rel := [WiringDungeon.at(r, 1, t, 2), WiringDungeon.at(r, WiringDungeon.WIDE - 2, t, 2),
			WiringDungeon.at(r, 1, t, 4), WiringDungeon.at(r, WiringDungeon.WIDE - 2, t, 4)]
	var block := WiringDungeon.at(r, 2, WiringDungeon.TALL + 1, 3)
	_ok("the block hangs on four release bricks; the string is strung", _none_on(rel) and _w._solid(block)
			and _w.pairs.has(WiringDungeon.at(r, 0, 0, 10)))
	_bodies = [_feet_on(r, 2, 0, 10)]
	_ticks(2)
	_bodies = []
	var went := false
	for i in 14:
		_w.tick()
		went = went or _all_on(rel)
	_ok("crossing the string: after the delay, all four let go", went)
	_drop_relay(r)
	_away_rearm(r)
	_ok("the block gone, everyone away: laid again and held", _w._solid(block) and _none_on(rel))


func _fired(cells: Array) -> int:
	var n := 0
	for c: Vector3i in cells:
		n += int(_w.devices.get(c, {}).get("fired", 0))
	return n


func _out(c: Vector3i) -> int:
	return int(_w.devices.get(c, {}).get("out", -1))


func _laser_hall() -> void:
	var r := _laid("laser_hall", Vector3i(540, 0, 0), 23)
	if r.is_empty():
		return
	_bodies = []
	_ticks(4)
	var chest := 3 * WiringDungeon.COURSE
	var rec := [WiringDungeon.at(r, -1, 0, 3), WiringDungeon.at(r, -1, chest, 9), WiringDungeon.at(r, -1, 0, 12)]
	var shooters := []
	for k in [4, 7, 10, 13]:
		shooters.append(WiringDungeon.at(r, -2, 2 * WiringDungeon.COURSE, k))
	var alarm := WiringDungeon.at(r, -3, 0, 14)
	_ok("three beams, every receiver lit (the chest one by two mirrors), no shot (%s, %d)" % [rec.map(_out), _fired(shooters)],
			rec.map(_out) == [15, 15, 15] and _fired(shooters) == 0 and not bool(_w.devices.get(alarm, {}).get("on", true)))
	_bodies = [_feet_on(r, 2, 0, 3)]
	_ticks(3)
	_ok("a body in the shin beam: its receiver dark, the four shooters fire once each, the alarm sounds (%s, %d shots)"
			% [rec.map(_out), _fired(shooters)], _out(rec[0]) == 0 and _fired(shooters) == 4
			and bool(_w.devices.get(alarm, {}).get("on", false)))
	_bodies = []
	_ticks(6)
	_bodies = [_feet_on(r, 2, 0, 6)]
	_ticks(3)
	_ok("the chest beam's first crossing cut (after the mirrors, its receiver at k 9 dark): they fire again (%s, %d shots)"
			% [rec.map(_out), _fired(shooters)], _out(rec[1]) == 0 and _out(rec[0]) == 15 and _fired(shooters) == 8)
	_bodies = []
	_ticks(4)
	_ok("nobody in the beams: all lit, the alarm quiet", rec.map(_out) == [15, 15, 15]
			and not bool(_w.devices.get(alarm, {}).get("on", true)))
	_away_rearm(r)
	var full := true
	for c: Vector3i in shooters:
		var s = _w.devices[c].slots[0]
		full = full and s != null and (s as ItemStack).count == WiringDungeon.ARROWS
	_ok("everyone away: the shooters are full again", full)


func _smoke() -> void:
	var r := _laid("smoke_and_spikes", Vector3i(600, 0, 0), 29)
	if r.is_empty():
		return
	_bodies = []
	_ticks(4)
	var lng := int(r.long)
	var head := 2 * WiringDungeon.COURSE
	var tur := WiringDungeon.at(r, WiringDungeon.WIDE - 1, head, lng - 1)
	var vents := [WiringDungeon.at(r, -1, head, 3), WiringDungeon.at(r, -1, head, 9)]
	var strip := WiringDungeon.at(r, 2, 0, 8)
	var mine := func() -> int:
		var n := 0
		for s in _w.smokes:
			if vents.has(s.src):
				n += 1
		return n
	_bodies = [_feet_on(r, 2, 0, 4)]
	_ticks(12)
	var f0 := _fired([tur])
	_ok("the turret on its pillar is on and shoots someone in the clear corridor (%d shots)" % f0,
			bool(_w.devices.get(tur, {}).get("sees", false)) and f0 > 0)
	_bodies = [_feet_on(r, 2, 0, 1)]
	_ticks(3)
	var strip_early := bool(_w.devices.get(strip, {}).get("on", false))
	_ok("on the tiles at the way in: both vents smoke, the spikes not up yet (%d clouds)" % mine.call(),
			mine.call() == 2 and not strip_early)
	_bodies = [_feet_on(r, 2, 0, 4)]
	var up := false
	var seen := false
	var f1 := _fired([tur])
	for i in 30:
		_w.tick()
		up = up or bool(_w.devices.get(strip, {}).get("on", false))
		# Its last look (every WiringTurret.FIRE_EVERY ticks) was before the smoke.
		if i >= WiringTurret.FIRE_EVERY:
			seen = seen or bool(_w.devices.get(tur, {}).get("sees", false))
	_ok("after the delay the spikes come up, and in the smoke the turret sees nobody (spikes %s, seen %s, %d shots)"
			% [up, seen, _fired([tur]) - f1], up and not seen and _fired([tur]) == f1)
	_ok("the spikes' pulse is over: down again", not bool(_w.devices.get(strip, {}).get("on", true)))
	var thin := false
	for i in 80:
		_w.tick()
		if mine.call() == 0 and bool(_w.devices.get(tur, {}).get("sees", false)):
			thin = true
			break
	_ok("the smoke thins: the turret sees them again (%d clouds)" % mine.call(), thin)
	_bodies = []


func _guard() -> void:
	var r := _laid("guard_post", Vector3i(660, 0, 0), 31)
	if r.is_empty():
		return
	_bodies = []
	_ticks(4)
	var tur := WiringDungeon.at(r, 2, 3 * WiringDungeon.COURSE, 6)
	_bodies = [_feet_on(r, 4, 0, 3)]
	_ticks(15)
	_ok("someone inside who came round the tiles: the turret sleeps (%d shots)" % _fired([tur]), _fired([tur]) == 0)
	_bodies = [_feet_on(r, 4, 0, 1)]
	_ticks(2)
	_bodies = [_feet_on(r, 4, 0, 3)]
	_ticks(5)
	var early := _fired([tur])
	_ticks(20)
	_ok("across the way in's tiles: it wakes after the delay and shoots (%d then %d shots)" % [early, _fired([tur])],
			early == 0 and _fired([tur]) > 0)
	_bodies = [_feet_on(r, 4, 0, 10)]
	_ticks(12)
	_ok("still awake off the tiles, deeper in", int(_w.devices[tur].prev) > 0)
	_bodies = [_feet_on(r, 4, 0, int(r.long) - 2)]
	_ticks(3)
	_bodies = [_feet_on(r, 4, 0, 10)]
	_ticks(3)
	var f := _fired([tur])
	_ticks(25)
	_ok("across the way out's tiles: it sleeps again (%d more shots)" % (_fired([tur]) - f),
			int(_w.devices[tur].prev) == 0 and _fired([tur]) == f)
	_bodies = []
	_away_rearm(r)
	var s = _w.devices[tur].slots[0]
	_ok("everyone away: its arrows filled again (%s)" % [s], s != null and (s as ItemStack).count == WiringDungeon.TURRET_ARROWS)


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


# ---------------------------------------------------------------------------
# D6: the dungeon chain and the vault

## A wiring of its own with a chest store behind it (the mine world's
## `chests`, its lock: a puzzle's power beside the chest).
func _dungeon_wiring() -> MineWiring:
	var w := _new_wiring()
	var src := GDScript.new()
	src.source_code = "extends Node\nvar chests = null\nvar on_foot = false\nvar pawn = null\nvar mobs = null\n"
	src.reload()
	var holder := Node.new()
	holder.set_script(src)
	root.add_child(holder)
	var ch := MineChests.new()
	holder.add_child(ch)
	holder.set("chests", ch)
	w.host = holder
	ch.lock_fn = func(key: String) -> bool:
		var lo := ch.lo_cell(ch.chests[key].block)
		return not PuzzleSites.powered_beside(w, lo, lo + Vector3i(MineChests.STUDS - 1, MineChests.PLATES - 1, MineChests.STUDS - 1))
	return w


func _tier(kind: String) -> int:
	for t in WiringDungeon.TIERS.size():
		if (WiringDungeon.TIERS[t] as Array).has(kind):
			return t
	return -1


func _vault_room(w: MineWiring) -> Dictionary:
	for id in w.rooms:
		if str(w.rooms[id].kind) == "vault":
			return w.rooms[id]
	return {}


## The dungeon's pieces laid, a tick each. Returns the rooms laid per tick.
func _lay_out(w: MineWiring, gid: int) -> Array:
	var per: Array = []
	var n: int = (w.dungeons[gid].pieces as Array).size()
	for i in n + 3:
		var before := w.rooms.size()
		w.tick()
		per.append(w.rooms.size() - before)
	return per


func _plan() -> void:
	var same := true
	var tiers_ok := true
	var ends_ok := true
	var counts := {}
	for sd in range(1, 80):
		var p := WiringDungeon.plan(sd)
		same = same and str(p) == str(WiringDungeon.plan(sd))
		# The trap rooms: the mine tracks between them (D7) left out.
		var kinds: Array = (p.kinds as Array).filter(func(k): return k != "mine_track")
		counts[int(p.traps)] = true
		ends_ok = ends_ok and kinds[0] == "entry" and kinds[-1] == "vault" and kinds.size() == int(p.traps) + 2 \
				and int(p.traps) >= 2 and int(p.traps) <= 5 and WiringDungeon.VAULT_PUZZLES.has(str(p.puzzle))
		var last := -1
		for j in range(1, kinds.size() - 1):
			var t := _tier(str(kinds[j]))
			tiers_ok = tiers_ok and t >= last and t >= 0
			last = t
	_ok("same seed, same plan", same)
	_ok("an entry, 2-5 trap rooms, the vault (seen %s)" % [counts.keys()], ends_ok and counts.size() >= 3)
	_ok("harder deeper in: no room of an easier tier after a harder one", tiers_ok)
	var o := Vector3i(10, 3, 20)
	_ok("after the temple run the next room starts RISE plates higher",
			WiringDungeon.next_origin(o, 2, "temple_run", "slide").y == o.y + int(WiringDungeon.RISE.temple_run)
			and WiringDungeon.next_origin(o, 2, "slide", "arrow_wall").y == o.y)


func _loot() -> void:
	var a := WiringDungeon.roll_loot(4242, 3)
	var b := WiringDungeon.roll_loot(4242, 3)
	var ids := []
	var n := 0
	var known := true
	for s in a:
		if s != null:
			n += 1
			ids.append(str(s.id))
			known = known and ItemCatalog.has(s.id) and int(s.count) >= 1
	_ok("the vault table is read (%s)" % WiringDungeon.LOOT_FILE, not WiringDungeon.loot_table().is_empty())
	_ok("loot: %d stacks %s, all known items" % [n, ids], n >= 4 and known)
	_ok("same seed, same loot", str(a.map(func(s): return [s.id, s.count] if s != null else null))
			== str(b.map(func(s): return [s.id, s.count] if s != null else null)))
	var many := 0
	for s in WiringDungeon.roll_loot(4242, 5):
		if s != null:
			many += 1
	_ok("a longer dungeon, more loot (%d > %d)" % [many, n], many > n)
	var guns := false
	for sd in 40:
		for s in WiringDungeon.roll_loot(sd, 5):
			if s != null and ItemCatalog.kind(s.id) in ["gun", "weapon", "shield"]:
				guns = true
	_ok("no guns or shields in a vault (the weapons area's)", not guns)


func _dungeon() -> void:
	var w := _dungeon_wiring()
	WiringDungeon.misses.clear()
	var sd := 0
	for t in range(1, 200):
		var p := WiringDungeon.plan(t)
		if (p.kinds as Array).has("temple_run"):
			sd = t
			break
	_ok("a seed with the temple run (the vault after it climbs) (%d)" % sd, sd > 0)
	var gid := WiringDungeon.make_dungeon(w, Vector3i(300, 0, 0), 2, sd)
	var g: Dictionary = w.dungeons[gid]
	_ok("planned, nothing laid in the same frame (%s)" % [WiringDungeon.plan(sd).kinds], w.rooms.is_empty())
	var per := _lay_out(w, gid)
	_ok("one piece a tick (%s)" % [per], per.max() == 1 and w.rooms.size() == (g.pieces as Array).size())
	_ok("every piece laid with nothing missed (%s)" % [WiringDungeon.misses], WiringDungeon.misses.is_empty())
	# The chain: each room's way out is air where the next's way in is.
	var through := true
	var why := ""
	for j in range(0, (g.rooms as Array).size() - 1):
		var r: Dictionary = w.rooms[g.rooms[j]]
		var nx: Dictionary = w.rooms[g.rooms[j + 1]]
		var up := int(WiringDungeon.RISE.get(str(r.kind), 0))
		@warning_ignore("integer_division")
		var mid := WiringDungeon.WIDE / 2 - 1
		var out := WiringDungeon.at(r, mid, up + 1, int(r.long))
		@warning_ignore("integer_division")
		var inn := WiringDungeon.at(nx, int(nx.wide) / 2 - 1, 1, -1)
		var floor_ok := _solid(inn.x, inn.y - 2, inn.z) != 0
		if out != inn or _solid(out.x, out.y, out.z) != 0 or not floor_ok:
			through = false
			why += " %s->%s %s/%s solid %d floor %s" % [r.kind, nx.kind, out, inn, _solid(out.x, out.y, out.z), floor_ok]
		# Walked in a step: the next room's floor is under its door, inside.
		var step := WiringDungeon.at(nx, int(nx.wide) / 2 - 1, -1, 0)
		if _solid(step.x, step.y, step.z) == 0:
			through = false
			why += " %s no floor" % nx.kind
	_ok("the rooms chain: each way out opens on the next way in%s" % why, through)
	var v := _vault_room(w)
	var vd: Dictionary = v.get("vault", {})
	var sid := int(vd.get("site", 0))
	_ok("the vault holds a puzzle site (%s, site %d)" % [vd.get("puzzle", ""), sid], w.sites.has(sid)
			and str(w.sites[sid].kind) == str(g.puzzle) and not (w.sites[sid].devs as Array).is_empty())
	var ch = w.host.chests
	var key := str(vd.get("chest", ""))
	_ok("a locked chest in the chamber (%s), locked" % key, ch.chests.has(key) and ch.locked(key))
	var slots: Array = ch.slots_of(key)
	_ok("its loot is the table's for the vault's seed",
			str(slots.map(func(s): return [s.id, s.count] if s != null else null))
			== str(WiringDungeon.roll_loot(int(v.seed), int(g.traps)).map(func(s): return [s.id, s.count] if s != null else null)))
	@warning_ignore("integer_division")
	var vb := int(v.wide) / 2 - 1
	var door := WiringDungeon.at(v, vb, 0, WiringDungeon.VAULT_WALL)
	_ok("the vault door shut, bound to the site", w.devices.has(door) and not w.is_open(door) and PuzzleSites.is_bound(w, door))
	var wallc := WiringDungeon.at(v, 3, 3, WiringDungeon.VAULT_WALL)
	var sidec := WiringDungeon.at(v, -1, 3, WiringDungeon.VAULT_WALL + 3)
	_ok("the chamber's walls are sealed with the site", PuzzleSites.cell_sealed(wallc) and PuzzleSites.cell_sealed(sidec))
	# Solved: the door opens, the chest unlocks, the seal lets go.
	# (Solved by hand: the wiring's evaluate reseals as a site comes solved;
	# set here, the probe reseals.)
	w.sites[sid].solved = true
	PuzzleSites.reseal(w)
	w._logic_dirty = true
	for i in 4:
		w.tick()
	_ok("solved: the vault door opens", w.is_open(door))
	_ok("and the locked chest opens", not ch.locked(key))
	_ok("and the chamber is no longer sealed", not PuzzleSites.cell_sealed(wallc))
	# Saved half laid, restored, finished.
	var w2 := _dungeon_wiring()
	var g2 := WiringDungeon.make_dungeon(w2, Vector3i(600, 0, 0), 0, sd + 1)
	w2.tick()
	w2.tick()
	var saved := w2.to_save()
	var w3 := _dungeon_wiring()
	w3.restore(saved)
	# (The load ticks once itself: it may lay the third piece already.)
	_ok("saved half laid: the plan and its 2 rooms come back, laying goes on (next %s, rooms %d)" % [
			w3.dungeons[g2].next if w3.dungeons.has(g2) else "-", w3.rooms.size()],
			w3.dungeons.has(g2) and int(w3.dungeons[g2].next) in [2, 3] and w3.rooms.size() == int(w3.dungeons[g2].next)
			and str(w3.dungeons[g2].pieces) == str(w2.dungeons[g2].pieces))
	_lay_out(w3, g2)
	_ok("and the rest is laid after the load (%d rooms)" % w3.rooms.size(),
			w3.rooms.size() == (w3.dungeons[g2].pieces as Array).size() and not _vault_room(w3).is_empty())
	var v3 := _vault_room(w3)
	var s3 := int(v3.vault.site)
	var saved3 := w3.to_save()
	var w4 := _dungeon_wiring()
	w4.restore(saved3)
	var wc3 := WiringDungeon.at(v3, 3, 3, WiringDungeon.VAULT_WALL)
	_ok("a vault saved and loaded: its site, its chamber sealed again", w4.sites.has(s3)
			and w4.sites[s3].has("guard") and PuzzleSites.cell_sealed(wc3))
	for x in [w2, w3, w4]:
		x.clear()
	PuzzleSites.reseal(w)


## Every puzzle kind a vault may hold lays on a plain floor, and a vault
## taken leaves no part, site or chest.
func _vault_kinds() -> void:
	var w := _dungeon_wiring()
	var bad := []
	var left := []
	for kind in WiringDungeon.VAULT_PUZZLES:
		WiringDungeon.misses.clear()
		var id := WiringDungeon.make_room(w, Vector3i(900, 0, 0), 0, "vault", 31, WiringDungeon.NO_STONE,
				{"vault": {"puzzle": kind, "difficulty": 1, "rooms": 3}})
		var v: Dictionary = w.rooms[id].vault
		var sid := int(v.site)
		if not WiringDungeon.misses.is_empty() or not w.sites.has(sid) or str(w.sites[sid].kind) != kind \
				or (w.sites[sid].devs as Array).is_empty() or not w.host.chests.chests.has(str(v.chest)):
			bad.append("%s %s" % [kind, WiringDungeon.misses])
		var key := str(v.chest)
		WiringDungeon.take_room(w, id)
		if not w.sites.is_empty() or not w.devices.is_empty() or w.host.chests.chests.has(key):
			left.append("%s sites %d devices %d" % [kind, w.sites.size(), w.devices.size()])
			w.clear()
	_ok("each of the %d vault puzzles lays (%s)" % [WiringDungeon.VAULT_PUZZLES.size(), bad], bad.is_empty())
	_ok("a vault taken leaves no site, part or chest (%s)" % [left], left.is_empty())
	w.clear()
	PuzzleSites.reseal(w)


## Shift + RMB on the trap stone: a dungeon in place of its room; RMB again:
## the dungeon taken, one room.
func _stone_dungeon() -> void:
	var w := _dungeon_wiring()
	var s := Vector3i(1200, 0, 0)
	w.place_device(s, &"trap_stone", false, false, 2)
	_ok("a trap stone with its room", WiringDungeon.room_of_stone(w, s) != 0)
	w.use_device(s, "use2")
	var gid := WiringDungeon.dungeon_of_stone(w, s)
	_ok("shift + RMB: its room taken, a dungeon planned (%d)" % gid, gid != 0 and w.rooms.is_empty())
	_lay_out(w, gid)
	var n: int = (w.dungeons[gid].pieces as Array).size()
	_ok("laid in front of it (%d rooms, the first at the stone's room)" % w.rooms.size(), w.rooms.size() == n
			and w.rooms[w.dungeons[gid].rooms[0]].origin == WiringDungeon.origin_for(s, 2))
	var first_seed := int(w.dungeons[gid].seed)
	w.use_device(s, "use2")
	var g2 := WiringDungeon.dungeon_of_stone(w, s)
	_ok("shift + RMB again: another dungeon (seed %d, was %d)" % [int(w.dungeons[g2].seed), first_seed],
			g2 != 0 and int(w.dungeons[g2].seed) != first_seed and w.rooms.is_empty() and w.sites.is_empty())
	_lay_out(w, g2)
	w.use_device(s, "use")
	_ok("RMB: the dungeon taken, one room in its place (rooms %d, sites %d, chests %d)" % [w.rooms.size(), w.sites.size(),
			w.host.chests.chests.size()], WiringDungeon.dungeon_of_stone(w, s) == 0 and w.rooms.size() == 1
			and w.sites.is_empty() and w.host.chests.chests.is_empty())
	w.clear()
	PuzzleSites.reseal(w)


## A made-up ground for DungeonWorld: level at `level`, but `valley` plates
## past stud x `valley_x` (when set).
var _gw := {"level": 90, "valley_x": 1 << 30, "valley": 20}


func _gw_ground(x: int, z: int) -> int:
	if x > int(_gw.valley_x):
		return int(_gw.valley)
	return int(_gw.level)


func _world() -> void:
	DungeonWorld.ground_fn = _gw_ground
	DungeonWorld.from_save({})
	var sd := 4242
	# --- regions
	var same := true
	var with := 0
	var close := 0
	var first := Vector2i(1 << 30, 0)
	for rz in range(10, 30):
		for rx in range(10, 30):
			var r := Vector2i(rx, rz)
			var t := DungeonWorld.site_at(sd, r)
			same = same and t == DungeonWorld.site_at(sd, r)
			if t.is_empty():
				continue
			with += 1
			if first.x == 1 << 30:
				first = r
			if DungeonWorld.near_other(sd, Vector2i(int(t.x), int(t.z))):
				close += 1
	var share := with / 400.0
	_ok("world: a region's site from the seed, the same each time; %.0f %% of regions (CHANCE %.0f %%, less those near a temple or town); none near one (%d)"
			% [share * 100.0, DungeonWorld.CHANCE * 100.0, close], same and share > 0.12 and share <= DungeonWorld.CHANCE + 0.05 and close == 0)
	var t0 := DungeonWorld.site_at(sd, first)
	# --- level ground
	var p := DungeonWorld.place(t0, 10)
	var o := DungeonWorld.origin_of(p) if not p.is_empty() else Vector3i.ZERO
	var roof := -(1 << 30)
	for pc: Array in DungeonWorld.pieces(int(t0.seed), o, int(p.get("f", 0))):
		roof = maxi(roof, (pc[1] as Vector3i).y + WiringDungeon.TALL + WiringDungeon.COURSE - 1
				+ int(WiringDungeon.RISE.get(str(pc[0]), 0)))
	_ok("world: on level ground (plate 90) every roof (top %d) is under %d plates of it, the entry's floor (%d) on a course, the mouth's floor (%d) a course over it, %d courses of stair"
			% [roof, DungeonWorld.COVER, o.y, int(p.get("top", 0)), int(p.get("depth", 0))],
			not p.is_empty() and roof <= 90 - DungeonWorld.COVER - 1 and roof >= 90 - DungeonWorld.COVER - 1 - 3 and o.y % 3 == 0
			and int(p.top) == 93 + 3 and int(p.top) - o.y == int(p.depth) * 3 and int(p.depth) <= DungeonWorld.MAX_DEPTH)
	# --- a valley ahead in +x: another way
	_gw.valley_x = int(t0.x) + 20
	var tx := t0.duplicate()
	tx.f = 0
	var pv := DungeonWorld.place(tx, 10)
	_gw.valley_x = 1 << 30
	_ok("world: a valley 70 plates down in +x: the chain not under it (facing +x), nor its mouth down in it (facing -x): another way (facing %d, %d courses)"
			% [int(pv.get("f", -1)), int(pv.get("depth", -1))], not pv.is_empty() and int(pv.f) >= 2 and int(pv.depth) == int(p.depth)
			and int(pv.depth) >= DungeonWorld.MIN_DEPTH)
	# --- the sea, too deep
	var none_sea := DungeonWorld.place(t0, 95).is_empty()
	DungeonWorld.depth_cap = int(p.get("depth", 0)) - 1
	var none_deep := DungeonWorld.place(t0, 10).is_empty()
	DungeonWorld.depth_cap = DungeonWorld.MAX_DEPTH
	_ok("world: none over the sea (%s); none deeper than the cap (%s)" % [none_sea, none_deep], none_sea and none_deep)
	# --- the world's tend
	var w := _dungeon_wiring()
	WiringDungeon.misses.clear()
	var at := Vector2i(int(t0.x), int(t0.z))
	var begun := DungeonWorld.tend_world(w, sd, at, 10)
	var gid := 0
	for id in w.dungeons:
		gid = int(id)
	var g: Dictionary = w.dungeons.get(gid, {})
	var key := "%d,%d" % [first.x, first.y]
	_ok("world: the tend near the spot begins its dungeon (%s, region %s), no room laid yet" % [begun, g.get("world", "-")],
			begun and str(g.get("world", "")) == key and w.rooms.is_empty() and DungeonWorld.done.has(key))
	var r := {"origin": DungeonWorld.origin_of(p), "facing": int(p.f)}
	var bad := ""
	for st in int(p.depth):
		var ka := -3 - 2 * st
		var fl := (st + 1) * 3
		for i in range(DungeonWorld.STAIR_I.x, DungeonWorld.STAIR_I.y + 1):
			var a := WiringDungeon.at(r, i, fl, ka)
			var b := WiringDungeon.at(r, i, fl - 1, ka)
			var c := WiringDungeon.at(r, i, fl + DungeonWorld.TALL - 1, ka)
			var d := WiringDungeon.at(r, i, fl + DungeonWorld.TALL, ka)
			if _solid(a.x, a.y, a.z) != 0 or _solid(c.x, c.y, c.z) != 0 or _solid(b.x, b.y, b.z) == 0 \
					or _solid(d.x, d.y, d.z) == 0:
				bad += " %d" % st
				break
	var top := int(p.depth) * 3
	var hut := WiringDungeon.at(r, 2, top + 2, -2 - 2 * int(p.depth) - 2)
	var roof_c := WiringDungeon.at(r, 2, top + DungeonWorld.TALL, -2 - 2 * int(p.depth) - 2)
	var door := WiringDungeon.at(r, 2, top + 2, -2 - 2 * int(p.depth) - DungeonWorld.LANDING - 1)
	_ok("world: the mouth laid at once: each step's air over a solid tread (bad:%s), the hut's inside clear under its roof, its doorway open"
			% bad, bad == "" and _solid(hut.x, hut.y, hut.z) == 0 and _solid(roof_c.x, roof_c.y, roof_c.z) != 0
			and _solid(door.x, door.y, door.z) == 0)
	_lay_out(w, gid)
	var n: int = (g.pieces as Array).size()
	var entry: Dictionary = w.rooms.get(g.rooms[0], {}) if not (g.rooms as Array).is_empty() else {}
	var foot := WiringDungeon.at(r, 2, 0, -1)
	var step0 := WiringDungeon.at(r, 2, 3, -3)
	_ok("world: then the chain, a piece a tick (%d rooms of %d), nothing missed (%s), the entry at the stair's foot, its door open onto the first step"
			% [w.rooms.size(), n, WiringDungeon.misses], w.rooms.size() == n and WiringDungeon.misses.is_empty()
			and entry.get("origin", Vector3i.ZERO) == DungeonWorld.origin_of(p) and _solid(foot.x, foot.y, foot.z) == 0
			and _solid(step0.x, step0.y, step0.z) == 0)
	var again := DungeonWorld.tend_world(w, sd, at, 10)
	_ok("world: the region done, the tend there again begins nothing (%s, %d dungeons)" % [again, w.dungeons.size()],
			not again and w.dungeons.size() == 1)
	var data := DungeonWorld.to_save()
	var json = JSON.parse_string(JSON.stringify(data))
	DungeonWorld.from_save({})
	DungeonWorld.from_save(json)
	_ok("world: saved and loaded, the regions done kept (%d), the count (%d)" % [DungeonWorld.done.size(), DungeonWorld.laid],
			DungeonWorld.done.has(key) and DungeonWorld.done.size() == (data.done as Array).size() and DungeonWorld.laid == 1
			and not DungeonWorld.tend_world(w, sd, at, 10))
	w.clear()
	PuzzleSites.reseal(w)
	DungeonWorld.from_save({})
	DungeonWorld.ground_fn = Callable()


## Carts and the wiring together for `seconds`: carts every 0.05 s, the tick
## every 0.1 s (as the world runs them).
var _steps := 0


func _drive(seconds: float) -> void:
	var n := maxi(int(round(seconds / 0.05)), 1)
	for i in n:
		_w.step_carts(0.05)
		_steps += 1
		if _steps % 2 == 0:
			_w.tick()


func _cart_in(r: Dictionary):
	for k in _w.carts:
		if is_instance_valid(k) and WiringDungeon._inside(k.cell, r.lo, r.hi):
			return k
	return null


func _tracks() -> void:
	# --- the plan
	var with := 0
	var bad := ""
	for sd in 200:
		var kinds: Array = WiringDungeon.plan(sd).kinds
		var t := kinds.count("mine_track")
		with += 1 if t > 0 else 0
		if t > WiringDungeon.MAX_TRACKS or kinds[1] == "mine_track" or kinds[kinds.size() - 2] == "mine_track":
			bad += " %d" % sd
		for j in range(1, kinds.size()):
			if kinds[j] == "mine_track" and kinds[j - 1] == "mine_track":
				bad += " %d" % sd
	_ok("tracks: mine tracks between trap rooms in %d of 200 dungeons, never after the entry, before the vault, two together, more than %d (bad:%s)"
			% [with, WiringDungeon.MAX_TRACKS, bad], with > 30 and bad == "")
	_w.clear()
	# --- the mine track
	var r := _laid("mine_track", Vector3i(4000, 0, 0), 5)
	if r.is_empty():
		return
	var cart = _cart_in(r)
	var start := WiringDungeon.at(r, 2, 0, 2)
	var station := WiringDungeon.at(r, 2, 0, int(r.long) - 3)
	_drive(1.0)
	var held: bool = cart != null and cart.cell == start and cart.held
	_w.use_device(WiringDungeon.at(r, 3, 0, 2))
	var top := -100
	var fast := 0.0
	for i in 160:
		_drive(0.05)
		if cart != null and is_instance_valid(cart):
			top = maxi(top, cart.cell.y)
			fast = maxf(fast, cart.speed)
	_ok("tracks: the mine track's cart held at its stop rail (%s); the button: the boosters take it (%.1f m/s), over the hump (%d plates up), held at the far station (%s)"
			% [held, fast, top, cart.cell if cart != null else "-"],
			held and fast > 4.5 and top == 2 * WiringDungeon.COURSE and cart.cell == station and cart.held)
	_w.clear()
	# --- the last ride
	r = _laid("last_ride", Vector3i(4100, 0, 0), 5)
	if r.is_empty():
		return
	var id := int(r.id)
	var deck := WiringDungeon.at(r, 3, -1, 12)
	var end := WiringDungeon.at(r, 2, 0, 13)
	_bodies = [_feet_on(r, 3, 0, 12)]
	_drive(3.0)
	_bodies = []
	var walked := _w._solid(deck)
	cart = _cart_in(r)
	if cart != null:
		cart.speed = 2.5
	var reached := false
	var dropped_with := false
	for i in 100:
		_drive(0.05)
		if cart != null and is_instance_valid(cart) and cart.cell == end:
			reached = true
		var rel := [WiringDungeon.at(r, 2, -6, 8), WiringDungeon.at(r, 3, -6, 8)]
		if _all_on(rel) and not dropped_with:
			# The terrain's collapse takes the deck off its released bricks.
			dropped_with = cart != null and is_instance_valid(cart)
			_drop_relay(r)
		if dropped_with and _cart_in(r) == null:
			break
	_drive(0.2)
	var deck_rails := 0
	for e: Dictionary in r.stock:
		if str(e.item).ends_with("rail") and r.spent.has(e.at):
			deck_rails += 1
	_ok("tracks: the last ride: walked over, the deck holds (%s); a cart pushed in rolls to the rails' end (%s), the deck drops under it, the cart gone (%s), its %d deck rails spent, none broken (%d), the cart the room's (%s)"
			% [walked, reached, _cart_in(r) == null, deck_rails, r.broken.size(), r.cart_spent],
			walked and reached and dropped_with and _cart_in(r) == null and deck_rails >= 6 and r.broken.is_empty() and r.cart_spent)
	_drive(3.0)
	_away_rearm(r)
	cart = _cart_in(r)
	var back := 0
	for e: Dictionary in r.stock:
		if _w.devices.has(e.at) and String(_w.devices[e.at].item) == str(e.item):
			back += 1
	_ok("tracks: re-armed: the deck (%s), every part (%d of %d) and the cart at the start (%s)"
			% [_w._solid(deck), back, r.stock.size(), cart.cell if cart != null else "-"],
			_w._solid(deck) and back == r.stock.size() and cart != null and cart.cell == WiringDungeon.at(r, 2, 0, 1)
			and not WiringDungeon.needs(_w, r))
	var saved := WiringDungeon.to_save(_w)
	var json = JSON.parse_string(JSON.stringify(saved))
	WiringDungeon.restore(_w, json)
	var r2: Dictionary = _w.rooms.get(id, {})
	_ok("tracks: saved and restored, the room's cart (%s)" % [r2.get("carts", [])],
			(r2.get("carts", []) as Array).size() == 1 and r2.carts[0].at == WiringDungeon.at(r, 2, 0, 1))
	_w.clear()
	# --- the wrong turn
	r = _laid("wrong_turn", Vector3i(4200, 0, 0), 5)
	if r.is_empty():
		return
	var lng := int(r.long)
	var stn := WiringDungeon.at(r, 1, 0, lng - 3)
	var wrong_end := WiringDungeon.at(r, WiringDungeon.TURN_I, 0, 16)
	var stops := []
	for n in 3:
		cart = _cart_in(r)
		if n > 0:
			for k in _w.carts.duplicate():
				_w.remove_cart(k, false)
			cart = _w.place_cart(WiringDungeon.at(r, 1, 0, 2), WiringDungeon.SIDES[int(r.facing)])
		_drive(0.5)
		_w.use_device(WiringDungeon.at(r, 0, 0, 2))
		var went_wrong := false
		var dropped := false
		for i in 120:
			_drive(0.05)
			# The turn's line: the column of the rails' i = TURN_I (world z here).
			if cart != null and is_instance_valid(cart) and cart.cell.z == wrong_end.z:
				went_wrong = true
			var rel := [WiringDungeon.at(r, WiringDungeon.TURN_I, -6, 11), WiringDungeon.at(r, WiringDungeon.TURN_I + 1, -6, 11)]
			if _all_on(rel) and not dropped:
				dropped = true
				_drop_relay(r)
		_drive(0.3)
		stops.append("gone" if not is_instance_valid(cart) or not _w.carts.has(cart) else ("station" if cart.cell == stn else str(cart.cell)))
		if went_wrong:
			stops[n] += " (turned)"
	_ok("tracks: the wrong turn: two carts to the far station, the third takes the turn and drops (%s)" % [stops],
			stops[0] == "station" and stops[1] == "station" and str(stops[2]).begins_with("gone") and str(stops[2]).ends_with("(turned)"))
	WiringDungeon.take_room(_w, int(r.id))
	_ok("tracks: the room taken, its carts with it (%d left)" % _w.carts.size(), _w.carts.is_empty())
	_w.clear()

