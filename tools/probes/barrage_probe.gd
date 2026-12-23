extends "res://tools/probes/collapse_probe.gd"

## Wreckage under fire (Docs/CollapseNext.md 1.10): four towers brought down in
## a city of their own, each with four blasts a tick into and round where it
## falls, in three bursts of BURST_TICKS with QUIET_TICKS after each --
## and what the pieces did about it.
##
##     godot --headless --path . --script tools/probes/barrage_probe.gd
##     ... -- --stud=1      the same at another stud strength (BrickStrength.
##                          times), to see what that number moves: read the
##                          "studs at" line
##     ... -- --push=N      a blast's push at N times (IslandManager.push_times)
##     ... -- --bounce=F    a crumb's bounce (IslandManager.crumb_bounce)
##     ... -- --tree=0      landings broken by the seam and crack rules only,
##                          not the strength tree (IslandManager.snap_by_tree)
##
## A loose piece is a rigid chunk: it parts where a hit disconnects it and
## where a landing snaps it, and is never stress-solved. And one at rest that
## is shot stays at rest unless the shot cut it in two or took what it stood on.
##
## And what the blasts kill is thrown out, all but the middle of each
## (IslandManager.BLAST_CORE; the cases are tools/probes/blast_ring_probe.gd): here it
## is counted over a collapse, with what throwing it costs.
##
## These are counts over a collapse, not one case: no single piece could be
## built that the old stress solve failed (float_probe has the cases, and they
## pass either way), yet over a barrage it made a body of a hit on a piece that
## was down 14-18 % of the time, where cutting alone makes one 2-3 % (two runs
## of this each way, 2026-10-13). The lines are drawn between the two.
##
## And what comes off a piece is found from what changed in it, not by
## walking it end to end (BrickWorld.get_components_near; CollapseNext item
## 23): every one of those searches here is checked against a whole walk.


## Ticks of firing, then of quiet, then firing again. The quiet is long enough
## for what was shoved to settle (IslandManager.SETTLE_SLOW_NEAR_MS and _MIN_MS).
const BURST_TICKS := 40
const QUIET_TICKS := 80


func _only(_name: String) -> bool:
	return false


func _run() -> void:
	print("barrage probe: wreckage under fire")
	var by_tree := true
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--tree="):
			by_tree = a.split("=", true, 1)[1] != "0"
		if a.begins_with("--stud="):
			BrickStrength.times = float(a.split("=", true, 1)[1])
		if a.begins_with("--push="):
			IslandManager.push_times = float(a.split("=", true, 1)[1])
		if a.begins_with("--bounce="):
			IslandManager.crumb_bounce = float(a.split("=", true, 1)[1])
	city = load("res://scenes/city.tscn").instantiate()
	root.add_child(city)
	city.islands.snap_by_tree = by_tree
	await _ticks(30)
	_ok("the crumbs' shader is built at load, not in the first blast",
			city.islands.crumbler.is_warm())
	city.world.set_components_check(true)
	city.world.set_index_check(true)
	var rng := RandomNumberGenerator.new()
	rng.seed = 12345
	var towers := 0
	for round_i in 4:
		var id := _tower(5)
		if id < 0:
			break
		towers += 1
		var box := _box(id)
		city.camera.global_position = box.get_center() + Vector3(-28.0, 10.0, -28.0)
		city.camera.look_at(box.get_center())
		city._promote(id)
		await _ticks(20)
		_undercut(id)
		# And keep firing into what comes down: low, in and round the footprint,
		# in bursts. Without a pause nothing under fire gets to rest at all --
		# a blast pushes what it reaches (IslandManager.push_near) -- and what
		# happens to wreckage at rest when it is shot is half of what this asks.
		for t in 3 * (BURST_TICKS + QUIET_TICKS):
			if t % (BURST_TICKS + QUIET_TICKS) < BURST_TICKS:
				for k in 4:
					city._blast(Vector3(rng.randf_range(box.position.x - 6.0, box.end.x + 6.0),
							rng.randf_range(0.3, 7.0),
							rng.randf_range(box.position.z - 6.0, box.end.z + 6.0)), 1.3)
			await physics_frame
		await _ticks(90)
	var isl: IslandManager = city.islands
	print("  --   %s" % isl.hit_census_line())
	print("  --   %s" % city.stud_census_line())
	print("  --   %s" % isl.blast_census_line())
	print("  --   %s" % isl.crumbler.crumb_cost_line())
	print("  --   %s" % isl.snap_census_line())
	print("  --   %s" % isl.push_census_line())
	print("  --   %s" % isl.shed_census_line())
	print("  --   %s" % isl.heap.census_line())
	print("  --   %s" % isl.standins.census_line())
	var sp: Dictionary = isl.spawn_prof
	var bi: Dictionary = isl.report()
	print("  --   spawns: %.0f ms all told, meshing %.0f of it; %d meshed on this thread (%.1f ms, worst %.2f), %d sent to a worker; the queue's main-thread part %d (%.1f ms), the slowest %s; %d went blind, worst %d tick(s), mean %.2f, biggest %d bricks" % [
			sp.total, sp.mesh, isl.sync_meshed, isl.sync_mesh_ms, isl.sync_mesh_worst, isl.queued_meshed,
			isl.drain_count, isl.drain_ms, str(isl.mesh_drain_worst), bi.blind_count, bi.blind_worst, bi.blind_mean, bi.meshless_worst_blocks])
	var down: Array = isl.hit_census[1]
	var rest: Array = isl.hit_census[2]
	_ok("four towers came down under fire, and their wreckage was hit", towers == 4 and int(down[0]) > 100,
			"%d tower(s); %d hit(s) on pieces that were down" % [towers, int(down[0])])
	var share := float(down[1]) / maxf(float(down[0]), 1.0)
	_ok("a hit on a piece that is down makes a new body less than one time in twelve",
			share < 0.08, "%d of %d, %.1f %%" % [int(down[1]), int(down[0]), share * 100.0])
	_ok("some hits found wreckage at rest, and none woke it but by cutting it in two",
			int(rest[0]) > 0 and isl.rest_hits_woke == 0
			and isl.rest_hits_kept + isl.rest_hits_cut == int(rest[0]),
			"%d at rest: %d left at rest, %d cut in two, %d woken with nothing cut" % [
				int(rest[0]), isl.rest_hits_kept, isl.rest_hits_cut, isl.rest_hits_woke])
	# What the blasts killed: the middle of each gone, the ring round it thrown
	# out as crumbs where this machine could see it (IslandManager.BLAST_CORE).
	var bc: Array = isl.blast_census
	var undrawn := int(bc[3]) + int(bc[4]) + int(bc[5]) + int(bc[6])
	_ok("the bricks the blasts killed are all accounted for, and most were thrown out, not gone in a core",
			int(bc[0]) > 500 and int(bc[1]) + int(bc[2]) + undrawn == int(bc[0])
			and int(bc[2]) * 2 > int(bc[0]),
			"%d killed: %d in a core, %d thrown, %d not drawn" % [bc[0], bc[1], bc[2], undrawn])
	# About 0.02 ms a brick (2026-12-23), the line well clear of it for a machine
	# with other work on. How many blasts are slow, not how slow the worst one
	# is: on a busy machine a blast of one brick is stopped for 5-60 ms by
	# whatever else runs, anywhere in it, a few times in a run.
	var thrown: Array = isl.blast_throw_ms
	_ok("and throwing them is a small part of a blast",
			float(thrown[0]) < float(bc[2]) * 0.08 and int(thrown[3]) * 50 <= int(thrown[2]),
			"%.1f ms for %d bricks; %d of %d blasts over %.0f ms, %.2f ms the worst" % [thrown[0],
				int(bc[2]), thrown[3], thrown[2], IslandManager.BLAST_THROW_SLOW_MS, thrown[1]])
	# And when the firing stops, nothing is left moving or hanging: everything
	# settles (the watchdog and support_gone are what say so, not this probe).
	var moving := 0
	for t in 30 * 20:
		await physics_frame
		moving = 0
		for p in isl.islands:
			if p.is_valid() and not p.settled and not p.disposable:
				moving += 1
		if moving == 0:
			break
	_ok("once the firing stops, every piece comes to rest", moving == 0, "%d still moving" % moving)
	# Hundreds of searches from what changed (377 of 442, 78 bricks walked
	# each, 2026-10-16), each walked whole beside it: the same groups every
	# time, and no chunk that had changed without saying so.
	var st: PackedInt64Array = city.world.get_components_near_stats()
	_ok("what comes off a piece is found from what changed, and is what walking all of it finds",
			st[2] > 100 and st[5] == 0 and st[6] == 0,
			"%d of %d searches from what changed, %d bricks walked; %d differing from a whole walk, %d chunks not as said" % [
				st[2], st[0], st[3], st[5], st[6]])
	# A piece's mesh patched from what changed (BrickWorld.refill_changed,
	# 2026-10-20), each patch checked against a fill of every face beside it.
	var ix: PackedInt64Array = city.world.get_index_patch_stats()
	_ok("a piece's mesh is patched from what changed, and is what filling all of it gives",
			ix[0] > 50 and ix[3] == 0,
			"%d patch(es) from what changed (%d faces written), %d full fill(s); %d differing" % [
				ix[0], ix[2], ix[1], ix[3]])
	# The alive count is a counter kept at every write (Chunk::alive_count,
	# 2026-11-11 audit item 1), not a walk: after all of the above -- blasts,
	# splits, crumbs, fire, bands laid and lifted -- every chunk's counter is
	# what walking its blocks finds.
	var chunks_seen := 0
	var off := 0
	var off_at := ""
	for cid in city.world.get_chunk_count():
		if not city.world.is_chunk_alive(cid):
			continue
		chunks_seen += 1
		var kept: int = city.world.get_alive_block_count(cid)
		var walked: int = city.world.debug_alive_walk(cid)
		if kept != walked:
			off += 1
			if off_at.is_empty():
				off_at = " (chunk %d: %d kept, %d walked)" % [cid, kept, walked]
	_ok("every chunk's alive counter is what walking its blocks finds",
			chunks_seen > 10 and off == 0,
			"%d chunks, %d off%s" % [chunks_seen, off, off_at])
	print("\n%d passed, %d failed" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
