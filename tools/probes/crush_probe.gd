extends SceneTree

## Two pieces that come to rest inside each other break where they do
## (IslandManager._crush_overlap; Docs/CollapseNext.md item 31).
##
##     godot --headless --path . --script res://tools/probes/crush_probe.gd
##
## Pieces in the air pass through each other, and two hollow ones whose walls
## cross cannot be pushed apart once they are down. Whether a collapse makes such
## a pair is chance (stuck_probe counts them); here the pairs are set up by hand:
## one through the other's wall, one against it, and one that falls and comes to
## rest in it by itself. And the furniture a wreck's rooms are given at rest.

var _pass := 0
var _fail := 0
var _w: BrickWorld
var _palette: Dictionary
var _started := false
var _log: Array[DamageLog.Entry] = []


func _init() -> void:
	print("a piece comes to rest inside another")
	_w = BrickWorld.new()
	_palette = TowerRecipe.bake_palette(_w)
	physics_frame.connect(_run)


func _ok(what: String, cond: bool, detail := "") -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
	print("  %s %s%s" % ["ok  " if cond else "FAIL", what, ("  " + detail) if detail else ""])


func _build(w: BrickWorld, palette: Dictionary, fx: int, fz: int, courses: int) -> Array:
	var c := w.create_chunk(Vector3i.ZERO, TowerRecipe.chunk_dims(fx, fz, courses))
	TowerRecipe.build(w, c, palette, fx, fz, courses)
	var ids := PackedInt32Array()
	for id in w.get_block_count(c):
		ids.append(id)
	return [c, ids]


func _piece(m: IslandManager, fx: int, fz: int, courses: int, at: Vector3, id: int) -> BrickIsland:
	var made := _build(_w, _palette, fx, fz, courses)
	_w.set_chunk_transform(made[0], Transform3D(Basis(), at))
	return m.spawn(made[0], made[1], Vector3.ZERO, Vector3.ZERO, id, 1)


func _in(a: BrickIsland, b: BrickIsland) -> int:
	return _w.overlapping_blocks(a.chunk, a.chunk_transform(), b.chunk, b.chunk_transform(),
			IslandManager.CRUSH_SHARE).size()


func _run() -> void:
	if _started:
		return
	_started = true
	var ground := StaticBody3D.new()
	ground.collision_layer = Layers.WORLD
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400.0, 1.0, 400.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	ground.add_child(shape)
	root.add_child(ground)
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.look_at_from_position(Vector3(0.0, 6.0, -25.0), Vector3.ZERO)
	var m := IslandManager.new()
	root.add_child(m)
	m.setup(_w, null, camera)
	m.on_command = func(e: DamageLog.Entry) -> int:
		e.seq = _log.size()
		_log.append(e)
		return e.seq
	await physics_frame

	# Set down by hand, the small one through the big one's wall.
	var big := _piece(m, 20, 20, 18, Vector3(-4.0, 0.0, 0.0), 1001)
	var small := _piece(m, 8, 8, 9, Vector3(-5.1, 0.05, 1.1), 1002)
	_ok("nothing is crushed while the other is still moving", not m._crush_overlap(small))
	m.settle_now(big)
	_log.clear()
	var n := _in(small, big)
	var had := _w.get_alive_block_count(small.chunk)
	var big_had := _w.get_alive_block_count(big.chunk)
	var pieces := m.islands.size()
	_ok("the small one is through the big one's wall", n > 0, "%d of its %d bricks" % [n, had])
	_ok("about to be frozen, it breaks there", m._crush_overlap(small))
	_ok("and nothing of it is in the other", _in(small, big) == 0, "%d left in it" % _in(small, big))
	_ok("only the bricks that were in it went, the bigger keeps all of its",
			_w.get_alive_block_count(small.chunk) >= had - n and _w.get_alive_block_count(small.chunk) < had
			and _w.get_alive_block_count(big.chunk) == big_had,
			"%d -> %d, the big one %d -> %d" % [had, _w.get_alive_block_count(small.chunk), big_had,
			_w.get_alive_block_count(big.chunk)])
	_ok("as crumbs, not as more pieces", m.islands.size() == pieces, "%d -> %d" % [pieces, m.islands.size()])

	# Another machine, and a loaded save, from the log alone.
	var w2 := BrickWorld.new()
	var palette2 := TowerRecipe.bake_palette(w2)
	var made := _build(w2, palette2, 8, 8, 9)
	var cut: Dictionary = w2.split_island(made[0], made[1])
	var rep := StructureReplayer.new(w2)
	rep.pieces[1002] = int(cut.chunk)
	for e in _log:
		if e.is_piece():
			rep.apply(e)
	_ok("a replay of the log loses the same bricks", rep.missed == 0 and not _log.is_empty()
			and w2.get_alive_block_count(int(cut.chunk)) == _w.get_alive_block_count(small.chunk)
			and w2.get_chunk_content_hash(int(cut.chunk)) == _w.get_chunk_content_hash(small.chunk),
			"%d command(s), %d missed, %d bricks against %d %s" % [_log.size(), rep.missed,
			w2.get_alive_block_count(int(cut.chunk)), _w.get_alive_block_count(small.chunk), rep.miss_log])
	m.settle_now(small)

	# Its rooms are furnished once somebody is near (CityScene._stream_pieces): a
	# plate on every free cell of a layer of it, the big one's wall across them.
	_log.clear()
	var before := _w.get_alive_block_count(small.chunk)
	var plate := -1
	for k: Variant in _palette.values():
		if k is int and _w.get_archetype_size(k) == Vector3i(1, 1, 1):
			plate = k
	var laid := 0
	for x in 8:
		for z in 8:
			if _w.place_block(small.chunk, _w.get_chunk_origin(small.chunk) + Vector3i(x, 14, z), plate, 4, true) >= 0:
				laid += 1
	var bad := _in(small, big)
	var cleared := m.clear_laid(small)
	_ok("furniture is not laid where the other lies, and is everywhere else",
			bad > 0 and cleared == bad and _in(small, big) == 0
			and _w.get_alive_block_count(small.chunk) == before + laid - cleared and cleared < laid,
			"%d laid, %d of them in it, %d taken out" % [laid, bad, cleared])
	_ok("and that is no command", _log.is_empty())

	# Leaning on it, a centimetre into it as the solver leaves two that touch.
	var by := _piece(m, 8, 8, 9, Vector3(-4.0 - 8 * 0.35 + 0.01, 0.0, 4.0), 1003)
	_ok("one that lies against it loses nothing", not m._crush_overlap(by), "%d in it" % _in(by, big))
	m.settle_now(by)

	# And by itself: it falls, comes to rest in the big one, and is not frozen so.
	var falls := _piece(m, 8, 8, 9, Vector3(2.0, 0.6, 1.1), 1004)
	falls.body.add_collision_exception_with(big.body)
	var in_it := 0
	for t in 600:
		await physics_frame
		m.tick()
		if falls.is_valid() and not falls.settled:
			in_it = maxi(in_it, _in(falls, big))
		else:
			break
	_ok("one that comes down in it is frozen outside it", falls.is_valid() and falls.settled
			and in_it > 0 and _in(falls, big) == 0, "%d in it on the way, %d at rest, settled %s" % [
			in_it, _in(falls, big) if falls.is_valid() else -1, falls.settled])
	# In a building that stands (IslandManager.standing_in): the piece breaks, the
	# building does not.
	var stump: int = _build(_w, _palette, 12, 12, 6)[0]
	_w.set_chunk_transform(stump, Transform3D(Basis(), Vector3(40.0, 0.0, 0.0)))
	var on := _piece(m, 8, 8, 9, Vector3(38.9, 0.05, 1.1), 1005)
	var in_stump := func() -> int:
		return _w.overlapping_blocks(on.chunk, on.chunk_transform(), stump, _w.get_chunk_transform(stump),
				IslandManager.CRUSH_SHARE).size()
	var were: int = in_stump.call()
	var stood := _w.get_alive_block_count(stump)
	_ok("with no word of buildings it is not asked", not m._crush_overlap(on))
	m.standing_in = func(at: AABB) -> PackedInt32Array:
		return PackedInt32Array([stump]) if at.intersects(AABB(Vector3(40.0, 0.0, 0.0), Vector3(4.2, 3.0, 4.2))) \
				else PackedInt32Array()
	_ok("one lying through a standing building's wall breaks there", were > 0 and m._crush_overlap(on)
			and in_stump.call() == 0 and _w.get_alive_block_count(stump) == stood,
			"%d in it, then %d; the building %d -> %d" % [were, in_stump.call(), stood, _w.get_alive_block_count(stump)])

	# Every try used: still not frozen with bricks in the other.
	var tired := _piece(m, 8, 8, 9, Vector3(-5.1, 0.05, -1.0), 1006)
	tired.body.add_collision_exception_with(big.body)
	tired.crushes = IslandManager.CRUSH_TRIES
	var had_in := _in(tired, big)
	for t in 300:
		await physics_frame
		m.tick()
		if not tired.is_valid() or tired.settled:
			break
	_ok("one past its tries is frozen, with none of it in the other", had_in > 0 and tired.is_valid()
			and tired.settled and _in(tired, big) == 0, "%d in it, then %d" % [had_in, _in(tired, big)])
	print("\n%d passed, %d failed" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
