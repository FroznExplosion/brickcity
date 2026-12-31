extends SceneTree

## Floating wreckage: a settled piece is frozen, and one that settled resting on
## something that later went -- a piece deleted, a piece that woke and slid
## off, a chunk a collapse let go -- used to stay where it was, in mid-air, and
## whatever fell next landed on it and stuck.
##
##     godot --headless --path . --script tools/probes/float_probe.gd
##
## IslandManager.support_gone and the ripple: what rested on a piece that is
## removed, or that starts to move, is woken; a piece put to sleep for distance
## keeps what rests on it asleep too; a falling piece that lands on a frozen one
## wakes it; and a piece with no mesh still has a box to be found by.
## A lighter piece frozen first is let go once when a heavier comes to rest on it,
## and a piece that is slow but getting somewhere is not frozen on the way.
## A piece touching nothing is never frozen, however many support tries it has
## used; the watchdog wakes one frozen in mid-air; hold_awake keeps a piece in
## the wind from settling until it is let go.

var _pass := 0
var _fail := 0
var _started := false
var _w: BrickWorld
var _palette: Dictionary
var _m: IslandManager


func _init() -> void:
	print("floating wreckage wakes when what held it goes")
	_w = BrickWorld.new()
	_palette = TowerRecipe.bake_palette(_w)
	var ground := StaticBody3D.new()
	ground.collision_layer = Layers.WORLD
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400.0, 1.0, 400.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	ground.add_child(shape)
	root.add_child(ground)
	_m = IslandManager.new()
	root.add_child(_m)
	_m.setup(_w, null, null)
	_m.interest = func() -> PackedVector3Array: return PackedVector3Array([Vector3(0, 1, 0)])
	physics_frame.connect(_run)


func _ok(what: String, cond: bool, detail := "") -> void:
	if cond:
		_pass += 1
		print("  ok   %s" % what)
	else:
		_fail += 1
		print("  FAIL %s%s" % [what, (" -- " + detail) if detail else ""])


## A slab of brick as a piece, its grid's corner at `at`.
func _piece(at: Vector3, fx := 8, fz := 8, courses := 2) -> BrickIsland:
	var c := _w.create_chunk(Vector3i.ZERO, TowerRecipe.chunk_dims(fx, fz, courses))
	TowerRecipe.build(_w, c, _palette, fx, fz, courses)
	_w.set_chunk_transform(c, Transform3D(Basis(), at))
	var ids := PackedInt32Array()
	for id in _w.get_block_count(c):
		ids.append(id)
	return _m.spawn(c, ids, Vector3.ZERO, Vector3.ZERO, -1, -1)


func _ticks(n: int) -> void:
	for k in n:
		await physics_frame
		_m.tick()


func _y(isl: BrickIsland) -> float:
	return isl.body.global_position.y if isl.is_valid() else -INF


## Two slabs, one dropped onto the other, both settled where they came to rest.
func _stack(x: float) -> Array:
	var b := _piece(Vector3(x, 0.05, 0.0))
	var a := _piece(Vector3(x + 0.3, 1.5, 0.3))
	await _ticks(90)
	_m.settle_now(b)
	_m.settle_now(a)
	return [a, b]


func _run() -> void:
	if _started:
		return
	_started = true

	# --- the piece under it is deleted -----------------------------------------
	print("\nthe piece under it is deleted")
	var s1: Array = await _stack(0.0)
	var a1: BrickIsland = s1[0]
	var b1: BrickIsland = s1[1]
	var beside := _piece(Vector3(6.0, 0.05, 0.0))
	await _ticks(60)
	_m.settle_now(beside)
	_ok("the top slab came to rest on the bottom one", _y(a1) > _y(b1) + 0.2,
			"%.2f over %.2f" % [_y(a1), _y(b1)])
	var y0 := _y(a1)
	_m._retire(b1, _m.islands.find(b1), &"cap")
	await _ticks(3)
	_ok("taking the bottom one away wakes the top one", a1.is_valid() and not a1.settled)
	_ok("and a piece beside it, not on it, sleeps on", beside.settled)
	await _ticks(45)
	_ok("which falls to the ground", _y(a1) < y0 - 0.2, "%.2f from %.2f" % [_y(a1), y0])

	# --- the piece under it goes to sleep for distance --------------------------
	print("\nthe piece under it goes to sleep for distance")
	var s2: Array = await _stack(20.0)
	var a2: BrickIsland = s2[0]
	var b2: BrickIsland = s2[1]
	_m._retire(b2, _m.islands.find(b2), &"slept")
	await _ticks(5)
	_ok("what rests on a piece put to sleep sleeps on (both come back together)", a2.settled)

	# --- the piece under it is woken and slides away -----------------------------
	print("\nthe piece under it wakes")
	var s3: Array = await _stack(40.0)
	var a3: BrickIsland = s3[0]
	var b3: BrickIsland = s3[1]
	_m.wake(b3)
	await _ticks(5)
	_ok("woken and staying put, it wakes nothing", a3.settled)
	_m.wake(b3)
	b3.body.linear_velocity = Vector3(4.0, 0.0, 0.0)
	await _ticks(5)
	_ok("once it moves off, what rested on it is woken", not a3.settled)
	# By the ripple, or first by the link to what it was frozen on (3.1 below).
	_ok("counted", _m.ripple_woken + _m.holder_woken >= 2, "%d by ripple, %d by holder" % [
			_m.ripple_woken, _m.holder_woken])

	# --- frozen on a piece that never froze, which then falls away ----------------
	# Docs/DestructionLod.md 3.1: no ripple comes from a piece that was never
	# frozen, so this is the link from what a piece was frozen on.
	print("\nfrozen on a piece still moving, which then goes")
	var b4 := _piece(Vector3(80.0, 0.05, 0.0))
	_m.hold_awake(b4, 1000000)
	var a4 := _piece(Vector3(80.3, 1.5, 0.3))
	await _ticks(90)
	b4.body.linear_velocity = Vector3(2.0, 0.0, 0.0)
	_ok("resting on a piece that moves, it waits", _m._resting_on_moving(a4))
	b4.body.linear_velocity = Vector3.ZERO
	_ok("on one that is still, it does not", not _m._resting_on_moving(a4))
	_m.settle_now(a4)
	_ok("frozen, it is known to rest on the one under it",
			_m._holders.has(b4.body.get_instance_id()) and not b4.settled)
	var ripples4 := _m.ripple_woken
	var held4 := _m.holder_woken
	b4.body.linear_velocity = Vector3(4.0, 0.0, 0.0)
	await _ticks(8)
	_ok("that one moving off wakes it, with no ripple to do it",
			not a4.settled and _m.holder_woken > held4 and _m.ripple_woken == ripples4,
			"settled %s, %d woken by holder, %d by ripple" % [a4.settled,
				_m.holder_woken - held4, _m.ripple_woken - ripples4])
	b4.hold_until_ms = 0

	# --- a frozen piece in mid-air, landed on ------------------------------------
	print("\na floater is landed on")
	# The watchdog would find this floater on its own; off here, so it is the
	# landing that has to wake it.
	_m.audit_enabled = false
	var floater := _piece(Vector3(60.0, 3.0, 0.0))
	_m.settle_now(floater)
	var fy := _y(floater)
	var dropped := _piece(Vector3(60.3, 6.0, 0.3))
	var guard := 0
	while floater.settled and guard < 120:
		await _ticks(1)
		guard += 1
	_ok("what lands on it wakes it", not floater.settled, "%d ticks" % guard)
	await _ticks(60)
	_ok("and it falls under the load instead of holding it up", _y(floater) < fy - 1.0,
			"%.2f from %.2f" % [_y(floater), fy])
	_ok("counted", _m.touch_woken >= 1, "%d" % _m.touch_woken)
	_m.audit_enabled = true

	# --- a piece on the ground, landed on -------------------------------------------
	print("
wreckage on the ground is landed on")
	var pile := _piece(Vector3(160.0, 0.05, 0.0))
	await _ticks(30)
	_m.settle_now(pile)
	var touched_before := _m.touch_woken
	var onto := _piece(Vector3(160.3, 3.0, 0.3))
	var g3 := 0
	while not onto.settled and g3 < 150:
		await _ticks(1)
		g3 += 1
	_ok("what lands on wreckage that is held up does not wake it",
			pile.settled and _m.touch_woken == touched_before,
			"settled %s, woken %d" % [pile.settled, _m.touch_woken - touched_before])

	# --- a box for a piece with no mesh --------------------------------------------
	print("\na piece with its mesh dropped can still be found")
	var far := _piece(Vector3(80.0, 0.05, 0.0))
	await _ticks(30)
	if far.mesh != null:
		far.mesh.mesh = null
	var box := _m.world_aabb(far)
	_ok("its box is its grid's, not nothing", box.size.length() > 1.0, "%s" % box)
	_m.settle_now(far)
	_m.wake_near(box.get_center(), 0.5)
	_ok("and a blast at its middle wakes it", not far.settled)

	# --- held in mid-air by nothing under it ------------------------------------
	print("\na piece with nothing under it does not settle there")
	var wall := _piece(Vector3(120.0, 0.05, 0.0), 8, 8, 12)
	await _ticks(2)
	_m.settle_now(wall)
	var wbox := _m.world_aabb(wall)
	var stuck := _piece(Vector3(wbox.end.x, 2.5, 0.0))
	_ok("the wall is solid beside it", wall.settled)
	# Held where it is -- as friction against the bricks it came from holds one.
	stuck.body.gravity_scale = 0.0
	stuck.body.linear_velocity = Vector3.ZERO
	stuck.born_ms -= 5000
	var sy := _y(stuck)
	var g2 := 0
	while stuck.unsupported_tries == 0 and g2 < 150:
		await _ticks(1)
		g2 += 1
	_ok("it is not frozen where it hangs", not stuck.settled and stuck.unsupported_tries >= 1,
			"%d tries, settled %s" % [stuck.unsupported_tries, stuck.settled])
	stuck.body.gravity_scale = 1.0
	await _ticks(45)
	_ok("and, let go, it falls", _y(stuck) < sy - 0.5, "%.2f from %.2f" % [_y(stuck), sy])
	var rest := _piece(Vector3(140.0, 0.05, 0.0))
	await _ticks(2)
	_ok("a piece on the ground is supported", _m._supported_below(rest))

	# --- held up by nothing at all, past every try -----------------------------------
	print("\na piece touching nothing is never frozen, however long it hangs")
	var hung := _piece(Vector3(0.0, 20.0, 60.0))
	await _ticks(2)
	_ok("nothing touches it", not _m._touching_anything(hung))
	hung.born_ms -= 20000
	hung.restless_since -= 20000
	var refused0 := _m.floating_refused
	var tries_seen := 0
	for k in 30 * 6:
		# Held still, as the wind holds a piece at the top of its climb.
		hung.body.gravity_scale = 0.0
		hung.body.linear_velocity = Vector3.ZERO
		hung.body.angular_velocity = Vector3.ZERO
		await _ticks(1)
		tries_seen = maxi(tries_seen, hung.unsupported_tries)
	_ok("past its SUPPORT_TRIES it is still not frozen", not hung.settled
			and tries_seen > IslandManager.SUPPORT_TRIES and _m.floating_refused > refused0,
			"%d tries, %d refused, settled %s" % [tries_seen, _m.floating_refused - refused0, hung.settled])
	hung.body.gravity_scale = 1.0
	var g4 := 0
	while not hung.settled and g4 < 300:
		await _ticks(1)
		g4 += 1
	_ok("let go, it falls and settles on the ground", hung.settled and _y(hung) < 3.0,
			"y %.2f, settled %s after %d ticks" % [_y(hung), hung.settled, g4])

	# --- frozen in mid-air: the watchdog ------------------------------------------------
	print("\nthe watchdog wakes a piece frozen in mid-air")
	var frozen := _piece(Vector3(20.0, 15.0, 60.0))
	await _ticks(1)
	_m.settle_now(frozen)
	var woken0 := _m.audit_woken
	var fz := _y(frozen)
	var g5 := 0
	while frozen.settled and g5 < 300:
		await _ticks(1)
		g5 += 1
	_ok("it is found and woken", not frozen.settled and _m.audit_woken > woken0, "%d ticks" % g5)
	await _ticks(60)
	_ok("and falls", _y(frozen) < fz - 3.0, "%.2f from %.2f" % [_y(frozen), fz])
	var ground_piece := _piece(Vector3(40.0, 0.05, 60.0))
	await _ticks(30)
	_m.settle_now(ground_piece)
	await _ticks(90)
	_ok("while a piece resting on the ground is left asleep", ground_piece.settled)

	# --- held awake by wind --------------------------------------------------------------
	print("\na piece held awake does not settle until let go")
	var windy := _piece(Vector3(60.0, 0.05, 60.0))
	await _ticks(30)
	_m.hold_awake(windy, 2500)
	await _ticks(45)
	_ok("resting, but held: not settled", not windy.settled)
	var g6 := 0
	while not windy.settled and g6 < 180:
		await _ticks(1)
		g6 += 1
	_ok("and settles once the hold runs out", windy.settled, "%d more ticks" % g6)
	_m.settle_now(windy)
	_m.hold_awake(windy, 500)
	_ok("holding a settled piece wakes it", not windy.settled)

	# --- frozen first, and lighter ----------------------------------------------------------
	print("\na lighter piece frozen first is let go when a heavier comes to rest on it")
	var post := _piece(Vector3(0.0, 0.05, 120.0), 8, 8, 4)
	var by_it := _piece(Vector3(12.0, 0.05, 120.0), 8, 8, 4)
	await _ticks(45)
	_m.settle_now(post)
	_m.settle_now(by_it)
	var load := _piece(Vector3(-0.7, 2.2, 119.3), 12, 12, 4)
	var let_go := false
	var order_ok := true
	var g7 := 0
	while not (load.settled and post.settled) and g7 < 400:
		await _ticks(1)
		g7 += 1
		let_go = let_go or not post.settled
		if post.settled and post.was_post and not load.settled:
			order_ok = false
	_ok("it is let go", let_go and post.was_post and _m.posts_freed >= 1, "%d freed" % _m.posts_freed)
	_ok("the heavier is frozen first, then it", load.settled and post.settled and order_ok, "%d ticks" % g7)
	_ok("one beside it that carries nothing is not", by_it.settled and not by_it.was_post)
	_ok("once in its life", _m._free_posts(load) == 0 and post.settled)

	# --- slow, and going somewhere -------------------------------------------------------------
	print("\nslow is not at rest while it is getting somewhere")
	for age: int in [0, IslandManager.SETTLE_MAX_MS]:
		var fast: float = 0.8 if age == 0 else 1.8
		var slid := _piece(Vector3(40.0 + age * 0.001, 0.05, 120.0))
		var shook := _piece(Vector3(80.0 + age * 0.001, 0.05, 120.0))
		for isl: BrickIsland in [slid, shook]:
			isl.body.gravity_scale = 0.0
			isl.born_ms -= age
			isl.restless_since -= age
			isl.landed = true
		var shook_at := -1
		for k in 60:
			# Straight on, and to and fro, both at the one speed.
			if not slid.settled:
				slid.body.linear_velocity = Vector3(0.0, 0.0, fast)
			if not shook.settled:
				shook.body.linear_velocity = Vector3(0.0, 0.0, fast if k % 2 else -fast)
			elif shook_at < 0:
				shook_at = k
			await _ticks(1)
		var name := "young" if age == 0 else "older than SETTLE_MAX_MS"
		_ok("%s, sliding at %.1f m/s: not frozen" % [name, fast], not slid.settled)
		_ok("%s, shaking at it: frozen" % name, shook.settled, "slow %d, now %d" % [shook.jitter_since, IslandManager.clock_ms()])
		slid.body.gravity_scale = 1.0
		await _ticks(60)
		_ok("%s, stopped: frozen" % name, slid.settled)
	# Woken by its neighbours again and again, it is as old as when they began.
	var kept := _piece(Vector3(100.0, 0.05, 140.0))
	await _ticks(2)
	_m.settle_now(kept)
	var since := kept.restless_since
	await _ticks(15)
	_m.wake(kept, true)
	_ok("stirred by another, a piece is no younger", kept.restless_since == since)
	_m.settle_now(kept)
	_m.wake(kept)
	_ok("woken by anything else, it is", kept.restless_since > since)
	_m.settle_now(kept)

	# What is left of a piece is the size of what is left.
	var whittled := _piece(Vector3(120.0, 0.05, 140.0), 8, 8, 30)
	await _ticks(2)
	var was_reach := whittled.reach
	var top := PackedInt32Array()
	var live := _w.get_alive_box(whittled.chunk)
	for id in _w.get_block_count(whittled.chunk):
		if _w.is_block_alive(whittled.chunk, id) and _w.get_blocks_box(whittled.chunk,
				PackedInt32Array([id])).position.y > live.position.y + 1.0:
			top.append(id)
	var cut: Dictionary = _w.split_island(whittled.chunk, top)
	_w.release_chunk(int(cut.chunk))
	whittled.changed = true
	await _ticks(1)
	_ok("a piece cut down to its foot is measured again", was_reach > 5.0 and whittled.reach < was_reach * 0.6,
			"%.1f -> %.1f m" % [was_reach, whittled.reach])
	_ok("and one too big to be let sleep may, once it is small", whittled.body.can_sleep)

	var t0 := IslandManager.clock_ms()
	OS.delay_msec(120)
	_ok("the wall's clock alone makes nothing older", IslandManager.clock_ms() == t0)

	# --- a piece that is only furniture ----------------------------------------------
	print("
a piece that is only furniture has nothing to draw")
	_ok("an empty mesh has an index width", IslandManager.index_width([]) == 4)
	var chairs := _piece(Vector3(180.0, 0.05, 0.0))
	var all := PackedInt32Array()
	for id in _w.get_block_count(chairs.chunk):
		all.append(id)
	_w.set_blocks_decorative(chairs.chunk, all, true)
	# Its faces were baked as bricks; furniture is not in the bake.
	_w.drop_chunk_bake(chairs.chunk)
	_m.rebuild_mesh(chairs, true, true)
	_ok("and builds as nothing, not as an error", chairs.array_mesh == null
			and chairs.index_width == 4)

	# --- support_gone on its own ----------------------------------------------------
	print("\nsupport_gone wakes what is on the box, not what is under it")
	var under := _piece(Vector3(100.0, 0.05, 0.0))
	var over := _piece(Vector3(100.0, 3.0, 0.0))
	await _ticks(2)
	_m.settle_now(under)
	_m.settle_now(over)
	var gone := _m.world_aabb(under)
	gone.position.y += gone.size.y   # a box just above the lower slab...
	gone.size.y = 2.0                # ...up to the upper one
	_m.support_gone(gone)
	await _ticks(2)
	_ok("the piece on top of the box wakes", not over.settled)
	_ok("the piece under the box does not", under.settled)

	# A loose piece is a rigid chunk: a hit cuts it where it DISCONNECTS it and
	# nowhere else (IslandManager.solve_island; Docs/CollapseNext.md 1.4 for a
	# piece in the air, 1.10 for every piece). Stood on its lowest bricks and
	# stress-solved, a falling section failed all the way across for one shot:
	# 174 bodies off 262 hits in the air in a --big --shot.
	print("\na hit on a piece in the air cuts it only where it disconnects it")
	var tall := _piece(Vector3(160.0, 80.0, 0.0), 20, 20, 36)
	await _ticks(2)
	var tall_box := _m.world_aabb(tall)
	var bodies := _m.islands.size()
	_m.damage(tall, Vector3(tall_box.position.x + 0.2, tall_box.get_center().y, tall_box.get_center().z), 1.2)
	await _ticks(3)
	_ok("a hole blown in a falling section's wall leaves it one piece",
			tall.is_valid() and not tall.landed and _m.islands.size() == bodies,
			"%d bodies before, %d after; landed %s" % [bodies, _m.islands.size(), tall.landed])
	# Cut clean through, it is two.
	var dims: Vector3i = _w.get_chunk_dims(tall.chunk)
	var origin: Vector3i = _w.get_chunk_origin(tall.chunk)
	var band := PackedInt32Array()
	@warning_ignore("integer_division")
	var cut_y := dims.y / 2
	for y in range(cut_y, cut_y + 6):
		for x in dims.x:
			for z in dims.z:
				var blk: int = _w.block_at(tall.chunk, origin + Vector3i(x, y, z))
				if blk >= 0 and not band.has(blk):
					band.push_back(blk)
	_w.kill_blocks(tall.chunk, band)
	tall.disable_blocks(band)
	bodies = _m.islands.size()
	_m.solve_island(tall)
	_ok("cut clean through in the air, it is two pieces", _m.islands.size() == bodies + 1
			and not tall.landed,
			"%d brick(s) cut; %d bodies before, %d after" % [band.size(), bodies, _m.islands.size()])
	# And a solve still queued for a piece -- a landing's, or what one pass
	# could not finish shedding -- is made before the piece is put to sleep,
	# not lost with it. (A hit's own solve is made in the call, and queues
	# nothing: asked first.)
	var other := _piece(Vector3(200.0, 80.0, 0.0), 20, 20, 36)
	await _ticks(2)
	var ob := _m.world_aabb(other)
	_m.damage(other, Vector3(ob.position.x + 0.2, ob.get_center().y, ob.get_center().z), 1.2)
	_ok("a hit on a piece is solved in the call: nothing is left queued for it",
			not _m._resolve_queue.has(other))
	_m._resolve_queue.append(other)
	var owed: bool = (_m.pending_state().resolve as PackedInt32Array).size() > 0 \
			or _m._resolve_queue.has(other)
	_m._decide_owed(other)
	_ok("a decision queued for a piece is made before it sleeps", owed and not _m._resolve_queue.has(other))

	await _check_at_rest()

	print("\n%d passed, %d failed" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


## A 20 x 20 tower of 36 courses lying on its side on the ground, its grid's
## corner at `at`: it runs fifteen metres back along -X from there, seven high.
func _lying(at: Vector3) -> BrickIsland:
	var c := _w.create_chunk(Vector3i.ZERO, TowerRecipe.chunk_dims(20, 20, 36))
	TowerRecipe.build(_w, c, _palette, 20, 20, 36)
	# A stud as weak as the city's (CityScene: 9.3). A chunk made bare has the
	# engine's default, forty times that, and nothing hung on it would fail
	# however it was solved.
	_w.set_tension_per_stud(c, 9.3)
	_w.set_chunk_transform(c, Transform3D(Basis(Vector3(0.0, 0.0, 1.0), PI * 0.5), at))
	var ids := PackedInt32Array()
	for id in _w.get_block_count(c):
		ids.append(id)
	return _m.spawn(c, ids, Vector3.ZERO, Vector3.ZERO, -1, -1)


## Docs/CollapseNext.md 1.10: a loose piece is a rigid chunk, and one at rest
## that is shot stays at rest -- it wakes only if the shot cut it in two or
## took the bricks it stood on. (The user, 2026-10-13: real LEGO. A model lying
## on a table does not come apart under its own weight for losing a brick, and
## the heap round it does not start to move.)
func _check_at_rest() -> void:
	print("\na piece at rest that is shot stays one piece, and stays at rest")
	# Only what a cut DISCONNECTS leaves a piece. A tower lying at rest on its
	# side, its roof -- the wall that is uppermost now -- slotted from end to
	# end: each half of that wall hangs sideways off the wall beside it, across
	# the studs. Stood on its lowest bricks along the grid axis nearest to down
	# and asked what the studs could hold (the city's studs, 9.3), as a piece on
	# the ground was, the halves were failed and came off. They are still
	# clicked on; on a piece they stay.
	var slotted := _lying(Vector3(-40.0, 0.02, -150.0))
	await _ticks(25)
	_m.settle_now(slotted)
	slotted.landed = true
	var sxf := slotted.chunk_transform()
	_w.set_chunk_transform(slotted.chunk, sxf)
	var cut := 0
	var sy := 1.0
	while sy <= 36.0 * 0.42 - 1.0:
		cut += _w.apply_hit(slotted.chunk, sxf * Vector3(20.0 * 0.35 - 0.2, sy, 20.0 * 0.35 * 0.5), 1.0).size()
		sy += 0.8
	var parts: Array = _w.get_components(slotted.chunk)
	var joined: int = (parts[0] as PackedInt32Array).size() if not parts.is_empty() else 0
	for round_i in 8:
		_m.solve_island(slotted)
	_ok("a roof slotted from end to end: only what the cut disconnected leaves the piece",
			cut > 0 and slotted.is_valid() and _w.get_alive_block_count(slotted.chunk) == joined,
			"%d brick(s) cut, %d part(s) by its studs, the biggest %d; %d left on the piece after the solve" % [
				cut, parts.size(), joined,
				_w.get_alive_block_count(slotted.chunk) if slotted.is_valid() else -1])
	# Lying on its side, everything above its lowest wall hangs ACROSS its
	# studs. Stress-solved along the grid axis nearest to down, as a piece on
	# the ground was, one hole in it let most of it go.
	var lying := _lying(Vector3(-40.0, 0.02, -100.0))
	# And a slab on the ground beside it: inside the six metres a hit used to
	# wake everything within, and touching nothing the hit takes.
	var beside := _piece(Vector3(-50.0, 0.05, -91.0))
	await _ticks(25)
	_m.settle_now(lying)
	_m.settle_now(beside)
	var lb := _m.world_aabb(lying)
	var bodies := _m.islands.size()
	var alive := _w.get_alive_block_count(lying.chunk)
	var at_y := lying.body.global_position.y
	# Through the wall that is its roof now, half way along.
	_m.damage(lying, Vector3(lb.get_center().x, lb.end.y - 0.2, lb.get_center().z), 1.2)
	await _ticks(3)
	_ok("a hole in a piece lying on its side leaves it one piece: it is not solved for what it can hold",
			lying.is_valid() and _m.islands.size() == bodies
			and _w.get_alive_block_count(lying.chunk) < alive,
			"%d bodies before, %d after; %d bricks, then %d" % [bodies, _m.islands.size(), alive,
				_w.get_alive_block_count(lying.chunk) if lying.is_valid() else -1])
	_ok("and it has not been woken: frozen, where it lay",
			lying.is_valid() and lying.settled and lying.body.freeze
			and absf(lying.body.global_position.y - at_y) < 0.001 and _m.rest_hits_kept == 1,
			"settled %s, %d hit(s) left it at rest, %d woke it" % [lying.settled,
				_m.rest_hits_kept, _m.rest_hits_woke])
	_ok("nor the piece lying beside it", beside.is_valid() and beside.settled)
	await _ticks(IslandManager.MOVING_RESHAPE_TICKS + 2)
	_ok("its boxes are rebuilt round the hole while it lies frozen",
			lying.merged and not lying.reshape_due and lying.settled)
	# A blast that reaches it and takes nothing: nothing happens.
	alive = _w.get_alive_block_count(lying.chunk)
	_m.damage(lying, Vector3(lb.get_center().x, lb.end.y + 3.0, lb.get_center().z), 1.2)
	await _ticks(2)
	_ok("a blast that takes nothing from it changes nothing",
			lying.settled and not lying.reshape_due
			and _w.get_alive_block_count(lying.chunk) == alive)
	# The bricks it stands on: now it has to move.
	_m.damage(lying, Vector3(lb.get_center().x, lb.position.y + 0.2, lb.get_center().z), 1.2)
	await _ticks(3)
	_ok("a shot that takes the bricks it stands on wakes it",
			lying.is_valid() and not lying.settled and _m.rest_hits_woke + _m.ripple_woken > 0,
			"settled %s" % lying.settled)

	# What rested on the bricks a shot took is woken, and what they were taken
	# from is not.
	var under := _lying(Vector3(-100.0, 0.02, -100.0))
	await _ticks(25)
	_m.settle_now(under)
	var ub := _m.world_aabb(under)
	var rider := _piece(Vector3(ub.get_center().x - 1.4, ub.end.y + 0.05, ub.get_center().z - 1.4))
	await _ticks(25)
	_m.settle_now(rider)
	_m.settle_now(under)   # the slab coming down on it woke it
	var rb := _m.world_aabb(rider)
	_m.damage(under, Vector3(rb.get_center().x, ub.end.y - 0.2, rb.get_center().z), 1.2)
	_ok("a shot through the roof under a slab leaves the piece it is the roof of at rest", under.settled)
	await _ticks(2)
	_ok("and wakes the slab that stood on those bricks", rider.is_valid() and not rider.settled)

	# Cut clean through where it lies: two pieces, and what is left wakes --
	# it may have been standing on what left.
	var whole := _piece(Vector3(-160.0, 0.05, -100.0), 20, 20, 36)
	await _ticks(25)
	_m.settle_now(whole)
	var dims: Vector3i = _w.get_chunk_dims(whole.chunk)
	var origin: Vector3i = _w.get_chunk_origin(whole.chunk)
	var band := PackedInt32Array()
	@warning_ignore("integer_division")
	var cut_y := dims.y / 2
	for y in range(cut_y, cut_y + 6):
		for x in dims.x:
			for z in dims.z:
				var blk: int = _w.block_at(whole.chunk, origin + Vector3i(x, y, z))
				if blk >= 0 and not band.has(blk):
					band.push_back(blk)
	_w.kill_blocks(whole.chunk, band)
	bodies = _m.islands.size()
	_m.solve_island(whole)
	_ok("cut clean through where it stands at rest, it is two pieces, and awake",
			_m.islands.size() == bodies + 1 and not whole.settled,
			"%d bodies before, %d after; settled %s" % [bodies, _m.islands.size(), whole.settled])
	_ok("and its boxes no longer hold what left it",
			whole.merged and not whole.reshape_due)
