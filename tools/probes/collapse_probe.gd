extends SceneTree

## Gate for Docs/Collapse.md: collapse, LOD and the AI.
##
##     godot --headless --path . --script res://tools/probes/collapse_probe.gd
##     ... -- --only=shell,interior,...   run just those sections
##
## shell  (1) the coarse box tier is for undamaged buildings only.
## interior (2) a building's interior drawing follows its structure: a floor
##        taken out while nobody was near, the building given back and
##        rebuilt, and nothing drawn in it is left standing on air.
## stairs (4) a tower whose ground storey is gone but for its staircase does not
##        stand on the staircase: nothing above is grounded through it.
## handover (3) sections cut off buildings -- some just promoted, bands still
##        building; some long built -- and no tick where a piece that left
##        draws nothing while its building has stopped (gap), nor where it
##        draws and its building still draws the same bricks (double).
## farcut (3) the same for a building first hit from past SHELL_RANGE, where
##        it has no shell: nothing leaves it while its bands are still being
##        built from the bricks before the cut (a standing copy of the section
##        that fell), and something draws it all that time; and one given
##        back mid-bands is drawn as it is now, not as before the shot.
## storeys what is left of a storey carries what is above it, or does not:
##        one corner left, the top tips off; one column left, it is crushed;
##        and no undamaged building is near either.
## shellhit (CollapseNext 1.1) a damaged shell is solid where it is drawn and
##        nowhere else: no invisible walls where storeys have gone.
## crushdrawn (CollapseNext 1.2) a piece landing on drawn furniture crushes
##        what it lands on, rather than standing in it.

var _pass := 0
var _fail := 0
var city: Node3D
## Building id -> its staircase's box in its chunk, taken before the cut.
var _shafts := {}
## Buildings a section has used: later sections want untouched ones, or they
## meet the rubble of earlier ones (a trapped soldier found a way down through
## the last section's wreckage).
var _touched: Array = []


func _initialize() -> void:
	_run.call_deferred()


func _ok(what: String, cond: bool, detail: String = "") -> void:
	if cond:
		_pass += 1
		print("  ok   %s%s" % [what, ("  " + detail) if detail else ""])
	else:
		_fail += 1
		print("  FAIL %s%s" % [what, (" -- " + detail) if detail else ""])


func _ticks(n: int) -> void:
	for i in n:
		await physics_frame


func _drain(limit := 30 * 30) -> void:
	var n := 0
	while (not city._damage_queue.is_empty() or not city._dirty.is_empty()) and n < limit:
		await physics_frame
		n += 1


## Sections that run in a probe of their own, with a city of their own
## (tools/probes/storey_probe.gd): this probe takes some twenty untouched towers of the
## city's twenty-two, and "storeys", last in line, was left none -- it threw
## and three of its four checks never ran, with the probe still passing.
## "shellhit" (tools/probes/shellhit_probe.gd) the same way, 2026-10-20: the one
## section that needs six storeys, and the last, it found none about one run in
## two -- "inside"'s tower hits the one beside it, and each section after takes
## the next tower along (_tower is first fit), the last tall one with them.
## "farcut" (tools/probes/farcut_probe.gd) too, 2026-10-21: it takes two towers, the
## second late, and with buildings laid a storey at a time (Docs/Space.md
## 5.3a) a top leaving as a shell piece can land on a neighbour -- one run in
## three it found none.
const OWN_PROBE := ["storeys", "farrules", "shellhit", "farcut"]


func _only(name: String) -> bool:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--only="):
			return name in a.split("=", true, 1)[1].split(",")
	return not OWN_PROBE.has(name)


func _run() -> void:
	print("collapse probe")
	if _only("stairs"):
		_check_stairs()
	city = load("res://scenes/city.tscn").instantiate()
	# As this was written, whatever the scene is set to play with
	# (scenes/city.tscn: the user's respawn_buildings = false, 2026-11-22).
	city.respawn_buildings = true
	city.brick_budget = 150000
	root.add_child(city)
	await _ticks(30)
	if _only("shell"):
		await _check_shell()
	if _only("interior"):
		await _check_interior()
	if _only("handover"):
		await _check_handover()
	if _only("crush"):
		await _check_crush()
	if _only("far"):
		await _check_far()
	if _only("shelter"):
		await _check_shelter()
	if _only("tops"):
		await _check_tops()
	if _only("inside"):
		await _check_inside_topple()
	if _only("weather"):
		await _check_weather()
	if _only("carried"):
		await _check_carried()
	if _only("fall"):
		await _check_fall()
	if _only("trapped"):
		await _check_trapped()
	# Last, so the sections before them pick the buildings they always have.
	if _only("farcut"):
		await _check_farcut()
	if _only("crushdrawn"):
		await _check_crushdrawn()
	if _only("shellhit"):
		await _check_shellhit()
	if _only("farrules"):
		await _check_far_rules()
	if _only("storeys"):
		await _check_storeys()
	print("\n%d passed, %d failed" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


# --- (5) ------------------------------------------------------------------------

## A slab of brick as a falling piece in the city's world, its corner at `at`.
func _drop(at: Vector3, fx: int, fz: int, courses: int) -> BrickIsland:
	var w: BrickWorld = city.world
	var c := w.create_chunk(Vector3i.ZERO, TowerRecipe.chunk_dims(fx, fz, courses))
	TowerRecipe.build(w, c, city.palette, fx, fz, courses)
	w.set_chunk_transform(c, Transform3D(Basis(), at))
	var ids := PackedInt32Array()
	for id in w.get_block_count(c):
		ids.append(id)
	return city.islands.spawn(c, ids, Vector3.ZERO, Vector3.ZERO, -1, -1)


func _soldier_at(p: Vector3, hp := 500.0) -> Soldier:
	var so: Soldier = city._spawn_soldier(city.ai_nav.snap(p))
	if hp > 0.0:
		so.pawn.health.layer_configs[0].max_value = hp
		so.pawn.health.reset()
	return so


func _check_crush() -> void:
	print("crush: what falls on a soldier hurts it, and nobody is left inside a piece")
	var open := Vector3(-80.0, 0.0, -80.0)
	city.camera.global_position = open + Vector3(10.0, 8.0, 10.0)

	var so := _soldier_at(open)
	await _ticks(20)
	# Held still, as the big one's is below: nine bricks and up is a piece the
	# soldier sees coming and steps out from under (danger.gd), and what this
	# asks is what it does to one that does not.
	so.brain.active = false
	so.stop()
	var hp0: float = so.pawn.health.total_current()
	var f := so.pawn.feet()
	# Watched: a small piece nobody can see is deleted where it would spawn.
	# Four courses, not two: two was eight bricks, and a piece that size is
	# crumbs now (IslandManager._crumble), not a body that can fall on anyone.
	city.camera.look_at_from_position(f + Vector3(10.0, 6.0, 10.0), f)
	var piece := _drop(f + Vector3(-0.7, 5.0, -0.7), 4, 4, 4)
	await _ticks(60)
	var hp1: float = so.pawn.health.total_current()
	_ok("a small piece dropped on a soldier hurts it", hp1 < hp0 and not so.pawn.health.is_dead(),
			"%.0f -> %.0f hp, %d bricks" % [hp0, hp1,
				city.world.get_alive_block_count(piece.chunk) if piece != null and piece.is_valid() else -1])

	var big := _soldier_at(open + Vector3(30.0, 0.0, 0.0), -1.0)
	await _ticks(20)
	# Held still: a thinking soldier walks out from under a falling piece (it
	# did, even from 2 m) -- this is about what happens when one cannot.
	big.brain.active = false
	big.stop()
	var bf := big.pawn.feet()
	city.camera.look_at_from_position(bf + Vector3(16.0, 8.0, 16.0), bf)
	var hp_big: float = big.pawn.health.total_current()
	# A wall of it straight down on the soldier (a hollow slab's middle is air),
	# from low enough that it cannot get out from under it: soldiers evade a
	# piece they see falling, which is the AI doing its job.
	var slab := _drop(bf + Vector3(-3.0, 2.2, -0.35), 18, 18, 6)
	await _ticks(90)
	print("  --   big piece %s, %d bricks; soldier %.0f -> %.0f hp; crush hits %d kills %d" % [slab,
			city.world.get_alive_block_count(slab.chunk) if slab != null and slab.is_valid() else -1,
			hp_big, big.pawn.health.total_current(), city.crush.hits, city.crush.kills])
	_ok("a big one kills it", big.pawn.health.is_dead(), "%d kill(s)" % city.crush.kills)

	var stuck := _soldier_at(open + Vector3(0.0, 0.0, 30.0))
	await _ticks(20)
	stuck.stop()
	var sf := stuck.pawn.feet()
	city.camera.look_at_from_position(sf + Vector3(10.0, 6.0, 10.0), sf)
	# Around it, at rest: a piece born where it stands.
	# One of its walls through the soldier: the corner just behind it, the
	# wall along x (a hollow slab's middle is air).
	var pushes0: int = city.crush.pushes
	var ring := _drop(sf + Vector3(-1.4, 0.05, -0.35), 8, 8, 2)
	await _ticks(60)
	var was_inside: bool = city.crush.pushes > pushes0
	var still: bool = city.crush._inside(ring, [stuck.pawn.feet() + Vector3.UP * 0.3,
			stuck.pawn.chest(), stuck.pawn.feet() + Vector3.UP * 1.55])
	_ok("a soldier inside a piece is pushed out of it", was_inside and not still,
			"inside at first %s, after 2 s %s; %d push tick(s)" % [was_inside, still, city.crush.pushes])


## Buildings no section used that something has damaged, said once each: which
## section's wreckage reached a neighbour, when a later one finds no tower.
var _collateral: Array = []


func _storeys(b) -> int:
	@warning_ignore("integer_division")
	return int(b.recipe.courses) / TowerRecipe.COURSES_PER_FLOOR


## A generated building, not a player build, not toppled, of at least `storeys`.
func _tower(storeys := 4, skip: Array = []) -> int:
	for b in city.registry.buildings:
		if not b.is_build() and not _touched.has(b.id) and not _collateral.has(b.id) \
				and (b.toppled or b.is_damaged()):
			_collateral.append(b.id)
			print("  --   building %d (%d storeys) hit by an earlier section's wreckage" % [b.id,
					_storeys(b)])
	for b in city.registry.buildings:
		if b.is_build() or b.toppled or skip.has(b.id) or _touched.has(b.id) or b.is_damaged():
			continue
		if _storeys(b) >= storeys:
			_touched.append(b.id)
			print("  --   tower %d, %d storeys (asked %d)" % [b.id, _storeys(b), storeys])
			return b.id
	# Said, not passed over: a section with no tower to test on tests nothing.
	# Why each tall enough one was passed over, too: used by a section, or hit by
	# another's wreckage.
	var why := PackedStringArray()
	for b in city.registry.buildings:
		if b.is_build() or _storeys(b) < storeys:
			continue
		why.append("%d:%s" % [b.id, "used" if _touched.has(b.id) else "toppled" if b.toppled
				else "damaged" if b.is_damaged() else "skipped"])
	_ok("an untouched tower of %d storeys to test on" % storeys, false,
			"%d of %d buildings used already; tall enough: %s" % [_touched.size(),
			city.registry.buildings.size(), " ".join(why)])
	return -1


func _box(id: int) -> AABB:
	return CityPlacer.box_of(city.registry.get_building(id))


# --- (1) ------------------------------------------------------------------------

func _check_shell() -> void:
	print("shell: the box tier only for undamaged buildings")
	var hit := _tower(3)
	var whole := _tower(3, [hit])
	var box := _box(hit)
	city._blast(box.get_center() + Vector3(0, box.size.y * 0.3, 0), 2.5)
	await _drain()
	var b = city.registry.get_building(hit)
	_ok("the hit building is damaged", b.is_damaged())
	city._free_shell(hit)
	city._make_shell(hit, true)
	_ok("asked for the box tier, a damaged building gets the banded shell",
			not bool(city._shell_coarse.get(hit, true)))
	city._free_shell(whole)
	city._make_shell(whole, true)
	_ok("an undamaged one gets the box", bool(city._shell_coarse.get(whole, false)))
	city._free_shell(hit)
	city._free_shell(whole)


# --- (2) ------------------------------------------------------------------------


## How many of building `id`'s storey groups are on screen.
func _groups_shown(id: int) -> int:
	var n := 0
	for g in city.interior_groups.known(id):
		if g.shown:
			n += 1
	return n


func _check_interior() -> void:
	print("interior: a building's interior drawing follows its structure")
	var id := _tower(4)
	var b = city.registry.get_building(id)
	var box := _box(id)
	var c := box.get_center()
	var cam: Camera3D = city.camera
	# 12 m off its face: within RoomStreaming.NEAR_RANGE, so its own rooms are
	# the near ones. From 50 m (the distance rule's "in range") the rooms of
	# the buildings nearer the camera took every slot.
	var near_at := Vector3(c.x - box.size.x * 0.5 - 12.0, 12.0, c.z)
	# Near enough for its interior to be drawn; its bricks, as a hit would bring them.
	# Looking at it: rooms are drawn where the player looks (RoomStreaming).
	cam.global_position = near_at
	cam.look_at(Vector3(c.x, near_at.y, c.z), Vector3.UP)
	city._promote(id)
	await _ticks(20)
	await city._pass_runner()._groups_settle(b)
	_ok("its storeys are drawn", _groups_shown(id) > 0, "%d group(s)" % _groups_shown(id))

	# Away, out of range; then a floor goes, with nobody there.
	cam.global_position = near_at + Vector3(-400.0, 0.0, 0.0)
	await _ticks(20)
	_ok("far off, its drawing is let go", city.interior_groups.known(id).is_empty(),
			"%d group(s) kept" % city.interior_groups.known(id).size())
	var v0: int = b.structure_version
	var slab_y := box.position.y + (TowerRecipe.SLAB_PLATES + 2 * TowerRecipe.STOREY_PLATES) * BrickPalette.PLATE_M
	var x := box.position.x + 0.8
	while x < box.end.x:
		var z := box.position.z + 0.8
		while z < box.end.z:
			city._blast(Vector3(x, slab_y, z), 1.0)
			z += 1.6
		x += 1.6
	await _drain()
	await _ticks(30)
	_ok("its structure moved on", b.structure_version > v0,
			"version %d -> %d" % [v0, b.structure_version])

	# Given back -- trimmed as a quiet far building is -- and rebuilt on return.
	if b.is_materialised() and not b.toppled:
		city._demote(id, 0.0)
		city._materialised.erase(id)
	cam.global_position = near_at
	if not b.toppled:
		city._promote(id)
	await _ticks(20)
	var took: int = await city._pass_runner()._groups_settle(b)
	var standing: bool = b.is_materialised() and not b.toppled
	var hanging: int = city._pass_runner()._groups_hanging(b, -1.0e9) if standing else 0
	_ok("back in range, its storeys are drawn again",
			not standing or (_groups_shown(id) > 0 and took < 600),
			"standing %s; %d group(s) after %d tick(s)" % [standing, _groups_shown(id), took])
	_ok("and nothing in them stands on air", hanging == 0, "%d piece(s) on nothing" % hanging)


# --- (3) ------------------------------------------------------------------------

## Cut building `id` through its second storey, all round and through the
## middle: everything above comes away.
## Blasts 1.6 m apart, so their 1.3 m reaches overlap: 2 m apart left a pier
## at the middle of every four, and with two-layer floors a tower stood on them.
func _undercut(id: int, spare_stairs := true) -> void:
	var box := _box(id)
	var y := box.position.y + (TowerRecipe.SLAB_PLATES + 1 * TowerRecipe.STOREY_PLATES) * BrickPalette.PLATE_M + 1.2
	# Round the stairwell, not through it: a cut that spares the staircase is the
	# one that left a section hanging on it (Docs/Collapse.md 2.1).
	var shaft := AABB()
	var b = city.registry.get_building(id)
	if b.is_materialised() and spare_stairs:
		var ids := PackedInt32Array()
		for f in b.fixtures:
			ids.append_array(f.blocks)
		if not ids.is_empty():
			shaft = city.world.get_chunk_transform(b.chunk) * city.world.get_blocks_box(b.chunk, ids)
			_shafts[id] = city.world.get_blocks_box(b.chunk, ids)
			shaft = shaft.grow(1.6)
	var x := box.position.x + 0.6
	while x < box.end.x:
		var z := box.position.z + 0.6
		while z < box.end.z:
			var p := Vector3(x, y, z)
			if shaft.size == Vector3.ZERO or not (p.x > shaft.position.x and p.x < shaft.end.x
					and p.z > shaft.position.z and p.z < shaft.end.z):
				city._blast(p, 1.3)
			z += 1.6
		x += 1.6


func _check_handover() -> void:
	print("handover: a piece leaving a building, drawn exactly once")
	var used: Array = []
	var fresh: Array = []
	var built: Array = []
	for i in 3:
		var id := _tower(4, used)
		if id < 0:
			break
		used.append(id)
		built.append(id)
		city._promote(id)
	await _ticks(30 * 4)
	for i in 3:
		var id := _tower(4, used)
		if id < 0:
			break
		used.append(id)
		fresh.append(id)
	# Stand where it can all be seen, as a player would.
	var c := _box(used[0]).get_center()
	city.camera.global_position = c + Vector3(-40.0, 20.0, -40.0)
	for id in built:
		_undercut(id)
	for id in fresh:
		city._promote(id)
		_undercut(id)
	await _ticks(30 * 12)
	# (4) in the city: no stair block is left standing above an undercut.
	var stairs_left := 0
	var stairless := 0
	for id in used:
		var b = city.registry.get_building(id)
		if b.toppled or not b.is_materialised():
			continue
		var cut_y := (TowerRecipe.SLAB_PLATES + 1 * TowerRecipe.STOREY_PLATES) * BrickPalette.PLATE_M + 2.5
		var dead := {}
		for bid in city.world.get_dead_blocks(b.chunk):
			dead[bid] = true
		# Cut out into a piece: gone from here, though it still has a box.
		for bid in city.world.get_detached_blocks(b.chunk):
			dead[bid] = true
		var stair := {}
		var here := 0
		for f in b.fixtures:
			for bid in f.blocks:
				stair[bid] = true
				var sb: AABB = city.world.get_blocks_box(b.chunk, PackedInt32Array([bid]))
				if not dead.has(bid) and sb.size != Vector3.ZERO and sb.get_center().y > cut_y:
					here += 1
		# And the floors round the stairwell: anything but stairs still standing
		# above the cut next to the shaft? (Floors on the far side of the
		# building do not make a flight in an empty shaft usable.)
		var near: AABB = (_shafts.get(id, AABB()) as AABB).grow(1.2)
		var floors := 0
		for bx in city.world.get_block_boxes(b.chunk):
			var d: Dictionary = bx
			var p: Vector3 = d.pos
			if bool(d.alive) and not stair.has(int(d.block)) and p.y > cut_y and near.has_point(p):
				floors += 1
		print("  --   building %d: %d stair block(s), %d other box(es) round the stairwell above the cut" % [id, here, floors])
		# Stairs above floors still standing are where they belong; stairs with
		# nothing left round them are the column a section hung on.
		if floors == 0:
			stairs_left += here
		elif here == 0:
			stairless += 1
	_ok("no staircase left standing alone where its floors fell", stairs_left == 0,
			"%d stair block(s) above the cut" % stairs_left)
	_ok("and floors still standing keep their stairs", stairless == 0,
			"%d building(s) with floors and no stairs above the cut" % stairless)
	var hs: Dictionary = city.handover_stats
	print("  --   %s" % [hs])
	_ok("pieces left buildings", int(hs.count) > 0, "%d hand-over(s)" % hs.count)
	_ok("no gap: a piece that left always drawn once its building stopped", int(hs.gap_worst) == 0,
			"worst %d tick(s), %d of %d hand-overs" % [hs.gap_worst, hs.gap_handovers, hs.count])
	_ok("no double: a building stops drawing what it shed", int(hs.double_worst) <= 1,
			"worst %d tick(s), %d of %d hand-overs" % [hs.double_worst, hs.double_handovers, hs.count])
	# A building coming back from its coarse mesh (one path for a far
	# building, PerfCaps.md 5) has no bands to patch until they are built
	# again under it: the coarse mesh draws what it shed until then. A few
	# ticks by design; this bounds it.
	_ok("coming back from its coarse mesh, it draws what it shed for a few ticks at most",
			int(hs.coarse_worst) <= 8,
			"worst %d tick(s), %d of %d hand-overs" % [hs.coarse_worst, hs.coarse_handovers, hs.count])


## Storey by storey (CityScene._gravity_fail): what is left of a storey has to
## carry what is above it. The second storey of a tower is shot away but for
## `keep` (a box in the world); returns how many bricks are still above it
## after, and the gravity failures it caused.
func _storey_left(id: int, keep: Array) -> Dictionary:
	var b = city.registry.get_building(id)
	var box := _box(id)
	city.camera.look_at_from_position(box.get_center() + Vector3(-40.0, 15.0, -40.0), box.get_center())
	var chunk: int = city._promote(id)
	var w := 0
	while (city.drawing.bands_building(id) or w < 30) and w < 30 * 20:
		await physics_frame
		w += 1
	var y := box.position.y + (TowerRecipe.SLAB_PLATES + TowerRecipe.STOREY_PLATES) * BrickPalette.PLATE_M + 1.2
	var f0: Dictionary = city.gravity_fails.duplicate()
	for pass_i in 2:
		var x := box.position.x + 0.6
		while x < box.end.x:
			var z := box.position.z + 0.6
			while z < box.end.z:
				var kept := false
				for k in keep:
					var kb: AABB = k
					if kb.has_point(Vector3(x, kb.get_center().y, z)):
						kept = true
				if not kept:
					city._blast(Vector3(x, y, z), 1.3)
				z += 1.5
			x += 1.5
		await _ticks(30 * 2)
	await _ticks(30 * 3)
	var above := 0
	if b.is_materialised():
		var xf: Transform3D = city.world.get_chunk_transform(chunk)
		for bx in city.world.get_block_boxes(chunk):
			var d: Dictionary = bx
			if bool(d.alive) and (xf * (d.pos as Vector3)).y > y + 1.5:
				above += 1
	return {"id": id, "left": city.world.get_alive_block_count(chunk) if b.is_materialised() else -1,
			"toppled": b.toppled, "above": above, "tip": int(city.gravity_fails.tip) - int(f0.tip),
			"crush": int(city.gravity_fails.crush) - int(f0.crush)}


func _check_storeys() -> void:
	print("storeys: what is left of a storey has to carry what is above it")
	var worst := 0.0
	for ob in city.registry.buildings:
		if ob.is_build() or ob.toppled or ob.is_damaged():
			continue
		# As CityScene._gravity_fail asks: the crush load is the same whatever a
		# stud holds in tension (BrickStrength).
		var oc: int = city._promote(ob.id)
		var r: Dictionary = city.world.gravity_check(oc,
				city.CRUSH_PER_STUD * BrickStrength.SCALED / city.world.get_tension_per_stud(oc))
		worst = maxf(worst, float(r.ratio))
	_ok("no undamaged building is near failing a storey", worst < 0.8, "worst %.2f of what it can" % worst)
	# Two thin corners, diagonally: balanced, so it cannot tip -- and far too
	# little to carry five storeys.
	var id := _tower(5)
	var box := _box(id)
	var thin := 1.4
	var r2 := await _storey_left(id, [
			AABB(Vector3(box.end.x - thin, box.position.y, box.end.z - thin), Vector3(thin, box.size.y, thin)),
			AABB(Vector3(box.position.x, box.position.y, box.position.z), Vector3(thin, box.size.y, thin))])
	# Asked of the outcome, not the route. It was "and the storey check did it":
	# true while a building was solved several times a tick, when the check ran
	# between two of them on a half-blasted storey and tipped it. Solved once a
	# tick (2026-10-06), the stress solve's own cascade takes the top off first
	# -- 57, 93, then 699 bricks as the blasts land -- and there is nothing left
	# above for the check to find. Either is the building coming down; what must
	# not happen is five storeys standing on two thin corners. The check itself
	# is asked by the two cases below, which only it can bring down.
	_ok("two thin corners left: what is above comes down", int(r2.above) == 0,
			"%s%s" % [r2, "" if int(r2.crush) + int(r2.tip) > 0 else " -- by the stress solve"])
	# Crushed: an intact tower made weak enough that its ground storey cannot
	# carry the rest. It comes down a storey and nothing is left standing on air.
	id = _tower(4)
	var cb = city.registry.get_building(id)
	var cchunk: int = city._promote(id)
	await _ticks(30 * 3)
	var cbox := _box(id)
	var alive0: int = city.world.get_alive_block_count(cchunk)
	var crushed0: int = int(city.gravity_fails.crush)
	city.crush_per_stud = 0.5
	city._mark_dirty(id)
	await _ticks(30 * 5)
	city.crush_per_stud = city.CRUSH_PER_STUD
	var left: int = city.world.get_alive_block_count(cchunk) if cb.is_materialised() else 0
	_ok("a storey that cannot carry what is above it is crushed, and it comes down",
			int(city.gravity_fails.crush) > crushed0 and left < alive0 / 2,
			"%d crush(es), %d of %d bricks left standing" % [int(city.gravity_fails.crush) - crushed0,
			left, alive0])
	# One corner: what is above is off its edge.
	id = _tower(5)
	box = _box(id)
	var r1 := await _storey_left(id, [AABB(Vector3(box.end.x - 2.6, box.position.y, box.end.z - 2.6),
			Vector3(2.6, box.size.y, 2.6))])
	_ok("one corner left: what is above tips off it", int(r1.above) == 0 and int(r1.tip) > 0, str(r1))


## Docs/CollapseNext.md 1.1: a building handed back with its top gone is solid
## where its shell is drawn and nowhere else -- not four full-height walls
## that wreckage comes to rest on in mid-air.
func _check_shellhit() -> void:
	print("shellhit: a damaged shell's collision follows its damage")
	var id := _tower(6)
	var b = city.registry.get_building(id)
	var box := _box(id)
	var c := box.get_center()
	# Off to one side and looking away: aim promotion would make it bricks.
	city.camera.global_position = c + Vector3(-60.0, 20.0, 0.0)
	city.camera.look_at(c + Vector3(-120.0, 20.0, 0.0))
	# The top three storeys cut off, and given time to go.
	var storeys := int(b.recipe.courses) / TowerRecipe.COURSES_PER_FLOOR
	var alive0: int = city.world.get_alive_block_count(city._promote(id))
	var cut_y := _sever(id, storeys - 3)
	await _ticks(30 * 6)
	await _drain()
	print("  --   %d storeys, alive %d -> %d, toppled %s" % [storeys, alive0,
			city.world.get_alive_block_count(b.chunk), b.toppled])
	city._demote(id, 60.0)
	await _ticks(30 * 2)
	_ok("it is a shell with a body again", not b.is_materialised() and city._shell_bodies.has(id)
			and not b.damage_profile.is_empty(),
			"bricks %s, body %s, %d damaged band(s)" % [b.is_materialised(),
			city._shell_bodies.has(id), b.damage_profile.size()])
	# Straight down onto the middle of its front wall.
	var top := box.end.y
	var front: Vector3 = b.xform * Vector3(float(b.recipe.footprint_x) * BrickPalette.STUD_M * 0.5,
			0.0, TowerRecipe.WALL_THICK * BrickPalette.STUD_M * 0.5)
	var q := PhysicsRayQueryParameters3D.create(Vector3(front.x, top + 10.0, front.z),
			Vector3(front.x, box.position.y - 1.0, front.z), Layers.STRUCTURE)
	var hit := city.get_world_3d().direct_space_state.intersect_ray(q)
	var at: float = (hit.position as Vector3).y if not hit.is_empty() else -INF
	_ok("something dropped on it stops where it was cut, not at its old roofline",
			not hit.is_empty() and at < cut_y + 1.0,
			"hit at %.1f m; cut at %.1f, the roof was %.1f" % [at, cut_y, top])


## Docs/CollapseNext.md 1.2: a piece that lands on drawn furniture takes what
## it lands on with it, rather than standing in it.
func _check_crushdrawn() -> void:
	print("crushdrawn: a piece landing on drawn furniture crushes what it lands on")
	var id := _tower(3)
	var b = city.registry.get_building(id)
	var box := _box(id)
	city._promote(id)
	# Standing in a furnished room big enough to drop a piece into: the
	# player's own room is always drawn (RoomStreaming). From outside at the
	# foot only the nearest few facing rooms are, and in a narrow tower those
	# were all too small.
	var rooms: Array = city.registry.rooms_of(id)
	var stand: Room = null
	for r in rooms:
		var size: Vector3 = (r as Room).local_box().size
		if size.x < 2.4 or size.z < 2.4:
			continue
		if (r as Room).items.is_empty():
			(r as Room).items = RoomManifest.items_for(r)
		if not (r as Room).items.is_empty():
			stand = r
			break
	if stand != null:
		var lb: AABB = stand.local_box()
		city.camera.global_position = b.xform * (lb.get_center() - Vector3(0.0, lb.size.y * 0.5 - 1.6, 0.0))
		city.camera.look_at(b.xform * (lb.get_center() + Vector3(1.0, 0.0, 0.0)), Vector3.UP)
	else:
		city.camera.global_position = Vector3(box.get_center().x, box.position.y + 1.6, box.position.z - 6.0)
		city.camera.look_at(box.get_center())
	await _ticks(20)
	await city._pass_runner()._groups_settle(b)
	# A room with a piece drawn in it, and that piece's box.
	var room: Room = null
	var group_index := -1
	var item := AABB()
	for g in city.interior_groups.known(id):
		if not g.shown or room != null:
			continue
		for k in g.boxes.size():
			var r: Room = rooms[g.first_room + k]
			var rs: Vector3 = r.local_box().size
			if not (g.boxes[k] as Array).is_empty() and rs.x >= 2.4 and rs.z >= 2.4:
				room = r
				group_index = g.index
				item = g.boxes[k][0]
				break
	_ok("there is a room with furniture drawn in it", room != null,
			"%d group(s) drawn" % _groups_shown(id))
	if room == null:
		return
	var xf: Transform3D = city.world.get_chunk_transform(b.chunk)
	var at: Vector3 = xf * item.get_center()
	var gone0 := room.gone.size()
	var crushed0: int = city.crushed_by_wreckage
	var broken0: int = city.islands.furniture_broken[0]
	# Four studs square and four courses (fewer is crumbs, no body), under
	# the ceiling, over the item.
	# Kept inside the room's walls: wedged in one, it never comes down.
	var rb: AABB = room.world_box(b.xform)
	var px := clampf(at.x - 0.7, rb.position.x + 0.2, rb.end.x - 2.0)
	var pz := clampf(at.z - 0.7, rb.position.z + 0.2, rb.end.z - 1.6)
	# Three courses with the slab the helper adds is about two metres: low,
	# so it clears the ceiling, and through the item from the start. Five
	# studs by four: a tower's cornice is gone (2026-11-16), and four by four
	# by three without its two buttresses is crumbs, not a body.
	var piece := _drop(Vector3(px, rb.position.y + 0.3, pz), 5, 4, 3)
	# Down, and settled: a piece that slid in slowly counts as much.
	for t in 30 * 4:
		await physics_frame
		if piece != null and piece.is_valid() and piece.settled:
			break
	await _ticks(2)
	await city._pass_runner()._groups_settle(b)
	print("  --   piece %s, room %.1f m tall, item top %.2f, piece bottom %.2f" % [
		piece != null, room.local_box().size.y, (xf * item.end).y, rb.position.y + 0.3])
	if piece != null and piece.is_valid():
		print("  --   settled %s, box %s, item at %s, room box %s" % [piece.settled,
				city.islands.world_aabb(piece), at, room.world_box(b.xform)])
	var still := false
	var shown := false
	for g in city.interior_groups.known(id):
		if g.index != group_index:
			continue
		shown = g.shown and not g.dirty
		for bx in g.boxes[room.id - g.first_room]:
			if (bx as AABB).grow(0.05).has_point(item.get_center()):
				still = true
	_ok("the item it landed on is crushed", room.gone.size() > gone0 and not still,
			"gone %d -> %d, still drawn %s, crushed rooms %d" % [gone0, room.gone.size(), still,
			city.crushed_by_wreckage - crushed0])
	_ok("and the rest of its storeys are still drawn", shown)
	# Broken into its parts, not gone between one frame and the next
	# (CityScene._break_items).
	_ok("what was crushed broke into its parts", int(city.islands.furniture_broken[0]) > broken0,
			"%d item(s) broken" % (int(city.islands.furniture_broken[0]) - broken0))


func _check_farcut() -> void:
	print("farcut: a building cut from past the shell range is drawn once")
	var id := _tower(4)
	var c := _box(id).get_center()
	city.camera.global_position = c + Vector3(-1.0, 0.6, -1.0).normalized() * (city.SHELL_RANGE + 60.0)
	city.camera.look_at(c)
	await _ticks(30 * 3)
	var b = city.registry.get_building(id)
	_ok("it starts as no shell, only its far box", not city._shells.has(id) and city.drawing._far_on.has(id))
	_undercut(id)
	var double := 0
	var blind := 0
	var left := false
	for t in 30 * 8:
		await physics_frame
		if not b.is_materialised() or b.toppled:
			continue
		var building: bool = city.drawing.bands_building(id)
		# Bricks that left as pieces, or -- laid a storey at a time -- the
		# storeys over one that gave way, leaving as one shell piece
		# (Docs/Space.md 5.3a).
		if city._handovers.has(id) or b.cut_storey >= 0:
			left = true
		# A piece has left while bands built from the bricks before it are up:
		# they draw the section standing while it falls.
		if building and city._handovers.has(id):
			double += 1
		# Bands going up and nothing standing in for the rest.
		if building and not city.drawing._far_on.has(id) and not city._shells.has(id):
			blind += 1
	_ok("pieces left it", left)
	_ok("none while its bands were still being built", double == 0, "%d tick(s)" % double)
	_ok("and its far box drew it until they were", blind == 0, "%d tick(s) half drawn" % blind)


# --- (4) ------------------------------------------------------------------------

## A tower of `courses` with its staircase, alone in a world of its own, built.
func _stair_tower(courses: int) -> Array:
	var w := BrickWorld.new()
	var palette := TowerRecipe.bake_palette(w)
	var reg := BuildingRegistry.new(w, palette)
	var fx := 30
	var fz := 30
	var id := reg.register(fx, fz, courses, Transform3D())
	var sx := TowerRecipe.stair_line(fx)
	var sz := TowerRecipe.stair_line(fz)
	reg.add_fixture(id, "staircase", {"steps": StaircaseRecipe.steps_for_courses(courses),
			"colour": 11}, Vector3i(sx, TowerRecipe.SLAB_PLATES, sz))
	var chunk := reg.materialise(id)
	return [w, reg, id, chunk]


func _check_stairs() -> void:
	print("stairs: a staircase does not hold a building up")
	var t := _stair_tower(30)
	var w: BrickWorld = t[0]
	var reg: BuildingRegistry = t[1]
	var chunk: int = t[3]
	var stair := {}
	for f in reg.get_building(t[2]).fixtures:
		for bid in f.blocks:
			stair[bid] = true
	_ok("the tower has a staircase", stair.size() > 0, "%d stair blocks" % stair.size())
	# Everything in the ground storey but the stairs, gone.
	var storey := (1 + TowerRecipe.COURSES_PER_FLOOR * 3) * BrickPalette.PLATE_M
	var kill := PackedInt32Array()
	var above := 0
	for bx in w.get_block_boxes(chunk):
		var d: Dictionary = bx
		if not bool(d.alive):
			continue
		var bid := int(d.block)
		var y: float = (d.pos as Vector3).y
		if y < storey - 0.2 and y > 0.2 and not stair.has(bid):
			kill.append(bid)
		elif y > storey + 0.5 and not stair.has(bid):
			above += 1
	w.kill_blocks(chunk, kill)
	var grounded := w.solve_grounded(chunk)
	var held := 0
	for bx in w.get_block_boxes(chunk):
		var d: Dictionary = bx
		var bid := int(d.block)
		if bool(d.alive) and not stair.has(bid) and (d.pos as Vector3).y > storey + 0.5 				and bid < grounded.size() and grounded[bid] != 0:
			held += 1
	_ok("with the ground storey gone but for the stairs, nothing above is grounded through them",
			held == 0, "%d of %d block(s) above still grounded" % [held, above])
	var stair_left := 0
	for bx in w.get_block_boxes(chunk):
		var d: Dictionary = bx
		var bid := int(d.block)
		if bool(d.alive) and stair.has(bid) and bid < grounded.size() and grounded[bid] != 0:
			stair_left += 1
	print("  --   stair blocks still grounded: %d of %d" % [stair_left, stair.size()])


# --- (6) ------------------------------------------------------------------------

func _check_fall() -> void:
	print("fall: a drop past 1.5 m hurts; being put somewhere does not")
	var so := _soldier_at(Vector3(-80.0, 0.0, -110.0))
	await _ticks(30)
	so.stop()
	var hp0: float = so.pawn.health.total_current()
	# Lifted 5 m without place(): it falls, as off a ledge.
	so.pawn.body.global_position += Vector3.UP * 5.0
	await _ticks(60)
	var hp1: float = so.pawn.health.total_current()
	_ok("a 5 m fall hurts", hp1 < hp0 and so.pawn.last_fall > 4.0,
			"fell %.1f m, %.0f -> %.0f hp" % [so.pawn.last_fall, hp0, hp1])
	var hp2 := hp1
	so.pawn.place(so.pawn.feet() + Vector3.UP * 5.0)
	await _ticks(60)
	_ok("being placed 5 m up does not", absf(so.pawn.health.total_current() - hp2) < 0.01,
			"%.0f -> %.0f hp" % [hp2, so.pawn.health.total_current()])


## Stairs gone: cut off, then a hole in the wall and a storey's drop out.
func _check_trapped() -> void:
	print("trapped: stairs gone, a soldier is cut off -- until a drop opens")
	var id := _tower(4, [])
	var box := _box(id)
	city.camera.global_position = box.get_center() + Vector3(-40.0, 10.0, 0.0)
	var chunk: int = city._promote(id)
	await _ticks(30)
	var b = city.registry.get_building(id)
	var ids := PackedInt32Array()
	for f in b.fixtures:
		ids.append_array(f.blocks)
	city.world.kill_blocks(chunk, ids)
	city._mark_dirty(id)
	await _drain()
	await _ticks(30)
	var storey_h := TowerRecipe.STOREY_PLATES * BrickPalette.PLATE_M
	# The SECOND floor: with the stairs dead the shaft is an open drop, but from
	# here it is two storeys -- further than anyone drops.
	var floor_y := box.position.y + (TowerRecipe.SLAB_PLATES + 2 * TowerRecipe.STOREY_PLATES) * BrickPalette.PLATE_M
	var cz := box.get_center().z
	var inside: Vector3 = city.ai_nav.snap(Vector3(box.position.x + 2.2, floor_y + 0.2, cz))
	var below: Vector3 = city.ai_nav.snap(Vector3(box.position.x + 2.2, box.position.y + 0.4, cz + 2.0))
	_ok("the soldier's spot is on the second floor, the goal on the ground floor",
			absf(inside.y - floor_y) < 0.6 and below.y < 1.0,
			"%.2f against %.2f; below at %.2f" % [inside.y, floor_y, below.y])
	var none: PackedVector3Array = city.ai_nav.find_path(inside, below, 60000)
	_ok("stairs gone, from the second floor there is no way down (the shaft is two storeys)",
			none.is_empty(), "%d waypoints" % none.size())
	var so: Soldier = city._spawn_soldier(inside)
	await _ticks(10)
	so.brain.active = false
	var n := 0
	while not so.trapped and n < 30 * 20:
		so.move_to(below)
		await physics_frame
		n += 1
	_ok("it asks, finds no way, and is trapped", so.trapped, "%.1f s" % (n / 30.0))

	# A hole in its floor a few metres off -- to the side, clear of the stairwell
	# in the middle of the building, which is open all the way down: a storey to
	# the first floor, then the open shaft.
	city._blast(Vector3(box.position.x + 2.2, floor_y, cz + 3.5), 1.0)
	await _drain()
	await _ticks(30)
	var way: PackedVector3Array = city.ai_nav.find_path(so.pawn.feet(), below, 60000)
	var drops := 0
	for i in range(1, way.size()):
		if way[i - 1].y - way[i].y > AINav.SAFE_DROP * BrickPalette.PLATE_M:
			drops += 1
	_ok("a hole in the floor, and there is a way down, a storey's drop at a time",
			not way.is_empty() and drops >= 1, "%d drop(s) over %d waypoints" % [drops, way.size()])
	var hp0: float = so.pawn.health.total_current()
	n = 0
	var r := 0
	while n < 30 * 30:
		r = so.move_to(below)
		await physics_frame
		n += 1
		if r == 1:
			break
	if r != 1:
		var sp: Vector3 = so.pawn.feet()
		print("  --   stuck at %v, wp %d of %s" % [sp, so._wp, so._path])
		if so._wp < so._path.size():
			var nxt: Vector3 = so._path[so._wp]
			var flat := Vector3(nxt.x - sp.x, 0.0, nxt.z - sp.z)
			for hgt in [0.2, 0.9, 1.5]:
				var q := PhysicsRayQueryParameters3D.create(sp + Vector3.UP * hgt,
						sp + Vector3.UP * hgt + flat.normalized() * (flat.length() + 0.6))
				q.exclude = [so.pawn.body.get_rid()]
				var hit := city.get_world_3d().direct_space_state.intersect_ray(q)
				print("  --     toward it at +%.1f m: %s" % [hgt, hit.get("position", "clear")])
	_ok("it looks again, follows it down, and lands hurt", r == 1 and so.pawn.feet().y < 1.0
			and so.pawn.health.total_current() < hp0 and not so.trapped,
			"move_to %d after %.1f s; feet %.2f; %.0f -> %.0f hp" % [r, n / 30.0,
			so.pawn.feet().y, hp0, so.pawn.health.total_current()])

	# Trapped: somewhere there is no way to at all -- another tower's sealed
	# ground floor -- asked for again and again.
	var other := _tower(3, [id])
	var ob := _box(other)
	city._promote(other)
	await _ticks(20)
	var sealed: Vector3 = city.ai_nav.snap(Vector3(ob.get_center().x, ob.position.y + 0.4, ob.get_center().z))
	# On open ground well away from every earlier section's rubble.
	var cut := _soldier_at(Vector3(-110.0, 0.0, -150.0))
	await _ticks(10)
	cut.brain.active = false
	# Trapped is Soldier.TRAP_FAILS failed answers in a row. The FIRST answer
	# is the slow one -- a whole search for a far goal (a 20,000-node cap),
	# served from the nav's half-millisecond a frame -- and the rest come at
	# once: 12.7-15.6 s for the first, the other two the same tick
	# (2026-11-14), so a 20 s bound failed one run in three with nothing
	# wrong. What this asks is that the failures add up to trapped, not how
	# fast the nav says no: bounded at 45 s, and the failures' times printed,
	# so a slow nav reads as that.
	n = 0
	var fail_at: Array = []
	var fails_seen := 0
	while not cut.trapped and n < 30 * 45:
		cut.move_to(sealed)
		await physics_frame
		n += 1
		if cut._fails.size() != fails_seen:
			fails_seen = cut._fails.size()
			if fails_seen > 0:
				fail_at.append("%.1f" % (n / 30.0))
	_ok("asked again and again for a way there is not, it is trapped", cut.trapped,
			"%.1f s; failed answers at %s s" % [n / 30.0, ", ".join(fail_at)])
	# A few steps from where it stands: there is surely a way there.
	var free: Vector3 = city.ai_nav.snap(cut.pawn.feet() + Vector3(-3.0, 0.0, 0.0))
	n = 0
	var found := false
	while n < 30 * 12:
		cut.move_to(free)
		await physics_frame
		n += 1
		if not cut.trapped and cut._path.size() > 0:
			found = true
			break
	_ok("and when it looks again with a way to go, it is not", found, "%.1f s" % (n / 30.0))


# --- (7) ------------------------------------------------------------------------

## Every piece that came off where somebody could see it: as a body, or as
## crumbs (IslandManager._crumble) -- a small piece is no longer a body, and it
## is still a piece the collapse made.
func _spawned() -> int:
	var c: Dictionary = city.islands.spawn_census
	return int(c.landmark[0]) + int(c.small[0]) + int(c.crumbled[0])


## Bring building `id` down (cut through its second storey) with the camera at
## `eye`, and count the pieces it became.
##
## Stairwell and all: with two-layer floors (TowerRecipe._lay_slab) a 30 x 30
## tower cut round its shaft stood on the core left there, and nothing came
## down to count.
func _bring_down(id: int, eye: Vector3) -> Dictionary:
	city.camera.global_position = eye
	city.camera.look_at(_box(id).get_center())
	city._promote(id)
	await _ticks(20)
	var s0 := _spawned()
	var f0: int = city.director.far_collapses
	_undercut(id, false)
	await _ticks(30 * 10)
	return {"pieces": _spawned() - s0, "far": city.director.far_collapses - f0}


func _check_far() -> void:
	print("far: a building coming down where nobody is near comes down coarse")
	var near_id := _tower(5, [])
	var far_id := _tower(5, [])
	var nb := _box(near_id)
	var near := await _bring_down(near_id, nb.get_center() + Vector3(-30.0, 15.0, -30.0))
	var fb := _box(far_id)
	var away := (fb.get_center() - nb.get_center())
	away.y = 0.0
	var far := await _bring_down(far_id, fb.get_center() + away.normalized() * 260.0 + Vector3.UP * 40.0)
	print("  --   near: %s   far: %s" % [near, far])
	_ok("the far one takes the coarse path", int(far.far) > 0 and int(near.far) == 0)
	_ok("and comes down in a few big pieces, far fewer than close by",
			int(far.pieces) <= 4 and int(far.pieces) < int(near.pieces),
			"%d piece(s) far, %d near" % [far.pieces, near.pieces])


# --- far rules (Docs/CollapseNext.md 1.8) ---------------------------------------

## The top `n` live structural bricks of a building's chunk.
func _top_bricks(chunk: int, n: int) -> PackedInt32Array:
	var w: BrickWorld = city.world
	var dead := {}
	for d in w.get_dead_blocks(chunk):
		dead[d] = true
	for d in w.get_detached_blocks(chunk):
		dead[d] = true
	var out := PackedInt32Array()
	var id := w.get_block_count(chunk) - 1
	while id >= 0 and out.size() < n:
		if not dead.has(id) and not w.is_block_decorative(chunk, id):
			out.append(id)
		id -= 1
	out.sort()
	return out


## Pieces of a building (rubble aside) that have not come to rest.
func _moving_pieces(id: int) -> int:
	var n := 0
	for isl in city.islands.islands:
		if isl.is_valid() and isl.owner == id and not isl.settled and not isl.disposable:
			n += 1
	return n


## A far collapse is still physics, and cheap by rule (user, 2026-10-06):
## a piece under ten bricks is deleted where it breaks off, on every machine;
## and no interior is made in a building that is coming apart, or on wreckage
## that has not come to rest.
func _check_far_rules() -> void:
	print("far rules: small pieces go, and no interior is made in what is still falling")
	var w: BrickWorld = city.world
	var isl_m: IslandManager = city.islands

	# (a) Nine bricks, far from everybody: gone, and the command says so.
	var far_id := _tower(5)
	var fb := _box(far_id)
	city.camera.global_position = fb.get_center() + Vector3(-260.0, 40.0, 0.0)
	city.camera.look_at(fb.get_center())
	var fchunk: int = city._promote(far_id)
	await _ticks(20)
	var nine := _top_bricks(fchunk, 9)
	var gone0: int = int(isl_m.far_small_deleted[0])
	city._disable(far_id, nine)
	var pid: int = isl_m.record_detach(far_id, null, fchunk, nine)
	var cmds = city.authority.commands.entries
	var e: DamageLog.Entry = cmds[cmds.size() - 1]
	var body = isl_m.spawn(fchunk, nine, Vector3.ZERO, Vector3.ZERO, pid, far_id)
	_ok("nine bricks coming loose far from everybody are not made a piece",
			nine.size() == 9 and body == null and int(isl_m.far_small_deleted[0]) == gone0 + 1,
			"%d bricks, body %s, %d deleted far" % [nine.size(), body != null,
			int(isl_m.far_small_deleted[0]) - gone0])
	_ok("and the host says so in the command, so no machine keeps it",
			e.kind == DamageLog.Kind.DETACH and (e.flags & DamageLog.FLAG_GONE) != 0)
	var ten := _top_bricks(fchunk, 10)
	city._disable(far_id, ten)
	var pid10: int = isl_m.record_detach(far_id, null, fchunk, ten)
	var body10 = isl_m.spawn(fchunk, ten, Vector3.ZERO, Vector3.ZERO, pid10, far_id)
	_ok("ten bricks, as far off, still fall", body10 != null)

	# The same nine with somebody close: a piece, as it always was.
	var near_id := _tower(5)
	var nb := _box(near_id)
	city.camera.global_position = nb.get_center() + Vector3(-25.0, 6.0, 0.0)
	city.camera.look_at(nb.get_center())
	var nchunk: int = city._promote(near_id)
	await _ticks(20)
	var nine_near := _top_bricks(nchunk, 9)
	city._disable(near_id, nine_near)
	var pid_n: int = isl_m.record_detach(near_id, null, nchunk, nine_near)
	cmds = city.authority.commands.entries
	var en: DamageLog.Entry = cmds[cmds.size() - 1]
	var body_n = isl_m.spawn(nchunk, nine_near, Vector3.ZERO, Vector3.ZERO, pid_n, near_id)
	_ok("with somebody close, nine bricks are a piece", body_n != null
			and (en.flags & DamageLog.FLAG_GONE) == 0)
	await _ticks(30 * 4)

	# (b) A building coming apart gets no interior until it is still -- with
	# the rule, and (the same case) without it. Laid whole: laid a storey at a
	# time its top leaves as a shell piece, which draws no interior at all
	# (Docs/Space.md 5.3a), and the case without the rule has nothing to show.
	var units: bool = city.registry.storey_units
	city.registry.storey_units = false
	for with_rule in [true, false]:
		city.hold_interiors_mid_collapse = with_rule
		var id := _tower(6)
		var b = city.registry.get_building(id)
		var box := _box(id)
		# Out of interior range while it is cut.
		city.camera.global_position = box.get_center() + Vector3(-150.0, 30.0, 0.0)
		city.camera.look_at(box.get_center())
		city._promote(id)
		await _ticks(30)
		var shown0 := _groups_shown(id)
		_undercut(id)
		# The blasts land eight a tick; then pieces are in the air.
		var t := 0
		while t < 30 * 6 and _moving_pieces(id) == 0:
			await physics_frame
			t += 1
		# The upgrade: somebody arrives while it falls.
		city.camera.global_position = Vector3(box.get_center().x, box.position.y + 2.0,
				box.position.z - 12.0)
		city.camera.look_at(box.get_center())
		var falling := _moving_pieces(id)
		var shown_falling := 0
		t = 0
		while t < 30 * 25 and _moving_pieces(id) > 0:
			await physics_frame
			t += 1
			shown_falling = maxi(shown_falling, _groups_shown(id) - shown0)
		var fell_ticks := t
		# Then still: its interior comes, in what is left standing.
		await _ticks(30 * 5)
		var after: int = _groups_shown(id) - shown0
		var standing: bool = b.is_materialised() and not b.toppled
		if with_rule:
			_ok("somebody arriving while a building falls: no interior is drawn in it",
					falling > 0 and shown0 == 0 and shown_falling == 0,
					"%d piece(s) falling for %d tick(s); %d storey group(s) drawn meanwhile" % [
					falling, fell_ticks, shown_falling])
			_ok("and once it is still, what is left standing gets its interior",
					not standing or after > 0,
					"standing %s, %d storey group(s) drawn" % [standing, after])
		else:
			_ok("(without the rule the same case draws its interior while it falls)",
					falling > 0 and shown_falling > 0,
					"%d piece(s) falling for %d tick(s); %d storey group(s) drawn meanwhile" % [
					falling, fell_ticks, shown_falling])
	city.hold_interiors_mid_collapse = true
	city.registry.storey_units = units
	print("  --   interior passes put off: %d" % city.interior_waits)

	# (c) Nothing new is drawn on wreckage that is still moving; once it is
	# still, with somebody near, what stood on its floors is drawn on it
	# (CityScene._stream_pieces). Not a rule that can be switched off: there
	# is one arm.
	var tid := _tower(4)
	var tbox := _box(tid)
	city.camera.global_position = Vector3(tbox.get_center().x, tbox.position.y + 3.0,
			tbox.position.z - 14.0)
	city.camera.look_at(tbox.get_center())
	city._promote(tid)
	await _ticks(30)
	city._topple(tid)
	var had := {}
	var early := 0
	var moved := 0
	var quiet := 0
	var t3 := 0
	while t3 < 30 * 30 and quiet < 90:
		await physics_frame
		t3 += 1
		var moving := 0
		for isl in isl_m.islands:
			if not isl.is_valid() or isl.owner != tid:
				continue
			if not isl.settled and not isl.disposable:
				moving += 1
			var have: bool = city.interior_groups.piece(isl.chunk) != null
			# New this tick, on a piece that is plainly on its way down.
			if have and not had.has(isl.chunk) and not isl.settled \
					and isl.body.linear_velocity.length() > 1.0:
				early += 1
			if have:
				had[isl.chunk] = true
		if moving > 0:
			moved += 1
			quiet = 0
		else:
			quiet += 1
	_ok("a toppled building's interior is not drawn on its wreckage while that moves",
			moved > 0 and early == 0,
			"it moved for %d tick(s); %d piece(s) given a drawing while falling" % [moved, early])
	_ok("and once it is still, the wreckage near the player has what stood on its floors",
			not had.is_empty(), "%d piece(s) with a drawing" % had.size())


# --- (8) ------------------------------------------------------------------------

func _check_shelter() -> void:
	print("shelter: in a storm, soldiers get under a roof and duck the strokes")
	var s: AIServices = city.ai_services
	# The city fills this in with its first soldier; none has been made yet.
	if s.world3d == null:
		s.world3d = city.get_world_3d()
	var id := _tower(4, [])
	var box := _box(id)
	city.camera.global_position = box.get_center() + Vector3(-35.0, 12.0, 0.0)
	city._promote(id)
	# Its brick collision up, every band of it: the top bands come last.
	var w := 0
	while (city.drawing.bands_building(id) or w < 30) and w < 30 * 20:
		await physics_frame
		w += 1
	# The TOP storey: only its roof is over it. (Lower down, any slab above
	# counts, and rightly -- a floor two up still keeps the lightning off.)
	var storeys := ceili(float(city.registry.get_building(id).recipe.courses) / TowerRecipe.COURSES_PER_FLOOR)
	var storey_h := TowerRecipe.STOREY_PLATES * BrickPalette.PLATE_M
	var floor_y := box.position.y + (TowerRecipe.SLAB_PLATES + (storeys - 1) * TowerRecipe.STOREY_PLATES) * BrickPalette.PLATE_M
	var cz := box.get_center().z
	# A top-storey spot with its roof over it: the first of a few that has one
	# (the roof has openings -- the shaft, a light well -- so do not assume).
	var spot := Vector3.INF
	for off in [Vector2(2.2, 3.0), Vector2(2.2, -3.0), Vector2(3.5, 0.0), Vector2(2.2, 1.5),
			Vector2(4.5, 3.0), Vector2(4.5, -3.0)]:
		var p: Vector3 = city.ai_nav.snap(Vector3(box.position.x + off.x, floor_y + 0.2, cz + off.y))
		if absf(p.y - floor_y) < 0.5 and BTShelter.covered(s, p):
			spot = p
			break
	var street: Vector3 = city.ai_nav.snap(Vector3(box.position.x - 6.0, 0.0, cz))
	_ok("a top-storey room has a roof over it; the street has none",
			spot != Vector3.INF and not BTShelter.covered(s, street), "spot %s" % [spot])
	if spot == Vector3.INF:
		return
	# Its roof blown open over the soldier.
	city._blast(Vector3(spot.x, floor_y + storey_h, spot.z), 1.6)
	await _drain()
	await _ticks(60)
	_ok("with its roof blown open, the spot is under the sky", not BTShelter.covered(s, spot))
	var so: Soldier = city._spawn_soldier(spot)
	await _ticks(30)
	s.storm = true
	var n := 0
	while n < 30 * 15 and not BTShelter.covered(s, so.pawn.feet()):
		await physics_frame
		n += 1
	_ok("in a storm, a soldier under the sky moves under a roof", BTShelter.covered(s, so.pawn.feet()),
			"%.1f s, state '%s', moved %.1f m" % [n / 30.0, so.state, so.pawn.feet().distance_to(spot)])
	s.storm = false
	# Ducking: a stroke about to land beside it.
	var ducked: int = city.disasters.ctx.duck_near(so.pawn.feet() + Vector3(3.0, 0.0, 0.0), 12.0, 1.5)
	await _ticks(6)
	_ok("a stroke's leader beside it: it gets low", ducked == 1 and so.pawn.is_crouched(),
			"%d ducked, crouched %s" % [ducked, so.pawn.is_crouched()])
	await _ticks(60)
	_ok("and stands again after", not so.pawn.is_crouched())


# --- Weather and riding ---------------------------------------------------------

func _check_weather() -> void:
	print("weather: eyes a little, hands a lot")
	var s: AIServices = city.ai_services
	var ctx: DisasterContext = city.disasters.ctx
	var a := _soldier_at(Vector3(-100.0, 0.0, -180.0))
	var b := _soldier_at(Vector3(-100.0, 0.0, -125.0))
	await _ticks(20)
	a.brain.active = false
	b.brain.active = false
	a.stop()
	b.stop()
	var to := b.pawn.chest() - a.eye_pos()
	a.pawn.intents.look_yaw = atan2(-to.x, -to.z)
	await _ticks(5)
	var d := a.eye_pos().distance_to(b.pawn.chest())
	var clear_sees: bool = a.can_see(b.pawn)
	ctx.set_weather(1.0, 0.85, 2.2)
	var storm_sees: bool = a.can_see(b.pawn)
	_ok("at %.0f m it sees in clear weather, not in a storm (%.0f m sight)" % [d, 60.0 * s.sight_mul],
			clear_sees and not storm_sees)
	var aim := AimModel.new(RandomNumberGenerator.new())
	aim.track(b.pawn, 0.0)
	var clear_cone := aim.cone_deg(0.5)
	aim.weather = s.aim_mul
	_ok("its aim is much worse", absf(aim.cone_deg(0.5) - clear_cone * 2.2) < 0.01,
			"cone %.1f -> %.1f deg" % [clear_cone, aim.cone_deg(0.5)])
	ctx.set_weather(0.0, 1.0, 1.0)
	_ok("and clear again, all as it was", s.sight_mul == 1.0 and s.aim_mul == 1.0)
	# A real storm sets it, and leaves it clear.
	city.disasters.start("lightning")
	var st: Disaster = city.disasters.current
	var n := 0
	while st.phase != Disaster.Phase.ACTIVE and n < 30 * 10:
		await physics_frame
		n += 1
	await _ticks(10)
	var mid := [s.sight_mul, s.aim_mul]
	city.disasters.stop()
	n = 0
	while city.disasters.is_running() and n < 30 * 15:
		await physics_frame
		n += 1
	_ok("a lightning storm: sight %.2f, aim x%.1f while it rages; clear when it is over" % mid,
			float(mid[0]) < 0.9 and float(mid[1]) > 2.0 and s.sight_mul == 1.0 and s.aim_mul == 1.0)
	await _until_quiet()
	# Meteors and the tornado send soldiers under a roof too.
	for kind in ["meteor", "tornado"]:
		city.disasters.start(kind)
		var dd: Disaster = city.disasters.current
		n = 0
		while dd.phase != Disaster.Phase.ACTIVE and n < 30 * 12:
			await physics_frame
			n += 1
		await _ticks(5)
		var during: bool = s.storm
		city.disasters.stop()
		n = 0
		while city.disasters.is_running() and n < 30 * 15:
			await physics_frame
			n += 1
		_ok("%s: soldiers take shelter while it lasts, and not after" % kind, during and not s.storm)
		await _until_quiet()


func _until_quiet() -> void:
	if city.disasters.fire.is_burning():
		city.disasters.fire.douse()
	var n := 0
	while city.disasters.fire.is_burning() and n < 30 * 20:
		await physics_frame
		n += 1


func _check_carried() -> void:
	print("carried: a soldier on something moving goes with it, and is thrown when it stops")
	var at := Vector3(-140.0, 0.0, -200.0)
	city.camera.look_at_from_position(at + Vector3(12.0, 8.0, 12.0), at)
	var slab := _drop(at + Vector3(-2.1, 0.02, -2.1), 12, 12, 1)
	await _ticks(40)
	var top: float = city.islands.world_aabb(slab).end.y
	var so := _soldier_at(Vector3(at.x, 0.0, at.z))
	so.pawn.place(Vector3(at.x, top + 0.05, at.z))
	await _ticks(20)
	so.brain.active = false
	so.stop()
	# Awake, and kept from settling while it is pushed (it had frozen at rest).
	city.islands.hold_awake(slab, 5000)
	await _ticks(2)
	var p0: Vector3 = slab.body.global_position
	var s0: Vector3 = so.pawn.feet()
	for i in 45:
		slab.body.linear_velocity = Vector3(4.0, 0.0, 0.0)
		slab.body.sleeping = false
		await physics_frame
	var moved: float = slab.body.global_position.x - p0.x
	var carried: float = so.pawn.feet().x - s0.x
	_ok("it moves with the slab under it", moved > 3.0 and carried > moved * 0.6,
			"slab %.1f m, soldier %.1f m, %d ride tick(s)" % [moved, carried, city.crush.rides])
	# Stopped dead: the soldier is not.
	var throws0: int = city.crush.throws
	slab.body.linear_velocity = Vector3.ZERO
	await _ticks(1)
	var kept: Vector3 = so.pawn.shove
	var s1: Vector3 = so.pawn.feet()
	await _ticks(10)
	# (How far it then goes is up to what is in the way -- this slab has a rim.)
	_ok("stopped dead, it keeps going: thrown with what it was carried at",
			city.crush.throws > throws0 and kept.x > 3.0,
			"shove %.1f m/s after the stop; %.1f m on" % [kept.x, so.pawn.feet().x - s1.x])


# --- Cut-free tops ------------------------------------------------------------------

## Cut tower `id` through at the joint over storey `storey`, as a SEVER.
func _sever(id: int, storey: int) -> float:
	var b = city.registry.get_building(id)
	var chunk: int = city._promote(id)
	var fx := float(b.recipe.footprint_x) * BrickPalette.STUD_M
	var fz := float(b.recipe.footprint_z) * BrickPalette.STUD_M
	var y := (TowerRecipe.SLAB_PLATES + storey * TowerRecipe.STOREY_PLATES) * BrickPalette.PLATE_M
	var cut: Vector3 = b.xform * Vector3(fx * 0.5, y, fz * 0.5)
	city.world.separate_plane(chunk, cut, Vector3.UP, 0.14)
	city.authority.commit(Engine.get_physics_frames(), DamageLog.Kind.SEVER, id, cut, 0.14, Vector3.UP)
	city._mark_dirty(id)
	return cut.y


## The biggest piece above `cut_y` inside `box`.
func _top_piece(box: AABB, cut_y: float) -> BrickIsland:
	var best: BrickIsland = null
	var most := 0
	for isl in city.islands.islands:
		if not isl.is_valid() or not is_instance_valid(isl.body):
			continue
		var p: Vector3 = isl.body.global_position
		if p.y < cut_y or not box.grow(1.0).has_point(p):
			continue
		var n: int = city.world.get_alive_block_count(isl.chunk)
		if n > most:
			most = n
			best = isl
	return best


## How many of a piece's bricks are inside some OTHER static body.
func _overlaps(isl: BrickIsland) -> Dictionary:
	var xf: Transform3D = city.world.get_chunk_transform(isl.chunk)
	var q := PhysicsPointQueryParameters3D.new()
	q.collision_mask = 0xFFFFFFFF
	q.exclude = [isl.body.get_rid()]
	var sp := city.get_world_3d().direct_space_state
	var n := 0
	var hit := 0
	var what := {}
	for bx in city.world.get_block_boxes(isl.chunk):
		var d: Dictionary = bx
		if not bool(d.alive):
			continue
		n += 1
		if n % 7 != 0:
			continue
		q.position = xf * (d.pos as Vector3)
		for h in sp.intersect_point(q, 4):
			hit += 1
			var c = h.collider
			var name := str(c.name) if c is Node else "rid"
			what[name] = int(what.get(name, 0)) + 1
			break
	return {"sampled": n / 7, "inside_other": hit, "what": what}


func _check_tops() -> void:
	print("tops: a tower cut through at a slab -- does the freed top move?")
	for storeys in [5, 7]:
		var id := _tower(storeys, [])
		if id < 0:
			continue
		var box := _box(id)
		city.camera.look_at_from_position(box.get_center() + Vector3(-40.0, 15.0, -40.0), box.get_center())
		city._promote(id)
		var w := 0
		while (city.drawing.bands_building(id) or w < 30) and w < 30 * 20:
			await physics_frame
			w += 1
		var cut_y := _sever(id, 1)
		var top: BrickIsland = null
		var n := 0
		while top == null and n < 30 * 3:
			await physics_frame
			n += 1
			top = _top_piece(box, cut_y)
		if top == null:
			_ok("building %d: a top came free" % id, false)
			continue
		await _ticks(5)
		var ov := _overlaps(top)
		var bricks: int = city.world.get_alive_block_count(top.chunk)
		print("  --   building %d (%d storeys): top %d bricks, merged %s, settled %s, inside other bodies: %s" % [
				id, storeys, bricks, top.merged, top.settled, ov])
		# Stairs of the building below reaching up into the freed top's shaft?
		var b_now = city.registry.get_building(id)
		var gone := {}
		for bid in city.world.get_dead_blocks(b_now.chunk):
			gone[bid] = true
		for bid in city.world.get_detached_blocks(b_now.chunk):
			gone[bid] = true
		var up_into := 0
		var up_top := -INF
		var bxf: Transform3D = city.world.get_chunk_transform(b_now.chunk)
		for f in b_now.fixtures:
			for bid in f.blocks:
				if gone.has(bid):
					continue
				var sb: AABB = bxf * city.world.get_blocks_box(b_now.chunk, PackedInt32Array([bid]))
				if sb.end.y > cut_y + 0.3:
					up_into += 1
					up_top = maxf(up_top, sb.end.y)
		_ok("building %d: none of the staircase below reaches up into the freed top" % id, up_into == 0,
				"%d stair block(s) up to %.1f m, cut at %.1f" % [up_into, up_top, cut_y])
		# What would be OUR bug: the top overlapping the building it came off
		# (stale collision), frozen, or its rotation locked. None of these.
		var bd: RigidBody3D = top.body
		_ok("building %d: its %d-brick top is free -- overlaps nothing, not frozen, no locked axis" % [
				id, bricks], int(ov.inside_other) == 0 and not bd.freeze and not bd.lock_rotation
				and not (bd.axis_lock_angular_x or bd.axis_lock_angular_y or bd.axis_lock_angular_z),
				"%s" % [ov])
		# And pushed, it turns. It did not, at all, for as long as the staircase
		# of the building below ran up through its stairwell -- a rod through a
		# bead (Docs/Collapse.md 6).
		#
		# Turned about the bottom edge it tips over, as a push does: the spin and
		# its centre's velocity round that edge. Spun about its own centre, a top
		# lying flat on its stump has to drive one side down into it, and the
		# contacts there held the 5-storey one to 0.0-0.4 degrees (2026-10-25)
		# with nothing wrong with it. A rod through it stops this just the same.
		# Pushed one way and, if that does not take it, the next: the 5-storey
		# one's +x side is often blocked by what this probe's earlier checks left
		# lying there (1.0-1.1 degrees that way in 3 runs of 4, 19-21 the other).
		# Both x sides blocked failed it about one run in ten (0.0 and 1.6-1.7
		# degrees each way, 2026-11-17): the push stopped dead in one step, 6
		# contacts, nothing frozen or asleep. So all four sides, +-z too. A rod
		# stops all four; rubble against two sides does not. Failing, it names
		# what it was touching.
		var tilt := 0.0
		var tried := []
		var touching := {}
		city.islands.hold_awake(top, 3000)
		for way in [Vector3.RIGHT, Vector3.LEFT, Vector3.BACK, Vector3.FORWARD]:
			# Turned about the bottom edge on the side it goes: the spin carries
			# its top towards `way` (spin x UP = way).
			var spin: Vector3 = Vector3.UP.cross(way) * 0.6
			var wb: AABB = city.islands.world_aabb(top)
			var edge := Vector3(wb.end.x if way.x > 0.0 else wb.position.x, wb.position.y,
					wb.end.z if way.z > 0.0 else wb.position.z)
			var turned := 0.0
			for k in 30:
				var st := PhysicsServer3D.body_get_direct_state(bd.get_rid())
				var com := st.transform.origin + st.center_of_mass
				# The edge on that side, level with the centre along it.
				var pivot := Vector3(edge.x if way.x != 0.0 else com.x, edge.y,
						edge.z if way.z != 0.0 else com.z)
				bd.angular_velocity = spin
				bd.linear_velocity = spin.cross(com - pivot)
				bd.sleeping = false
				await physics_frame
				turned = maxf(turned, rad_to_deg(acos(clampf(bd.global_basis.y.dot(Vector3.UP), -1.0, 1.0))))
				if k == 1:
					var st2 := PhysicsServer3D.body_get_direct_state(bd.get_rid())
					for ci in st2.get_contact_count():
						var o: Object = st2.get_contact_collider_object(ci)
						touching[str(o.name) if o is Node else "a body with no node"] = true
			tried.append("%s%s %.1f" % ["+" if way.x + way.z > 0.0 else "-", "x" if way.x != 0.0 else "z",
					turned])
			tilt = maxf(tilt, turned)
			if tilt > 10.0:
				break
		_ok("building %d: pushed over, it turns" % id, tilt > 10.0,
				"%s deg in a second; touching %s" % [", ".join(tried), touching.keys()])


# --- A soldier inside a building that topples --------------------------------------

func _check_inside_topple() -> void:
	print("inside: a soldier in a building that topples is carried, thrown, hurt -- never left in it")
	var id := _tower(5, [])
	var box := _box(id)
	var c := box.get_center()
	city.camera.look_at_from_position(c + Vector3(-45.0, 20.0, -45.0), c)
	city._promote(id)
	var w := 0
	while (city.drawing.bands_building(id) or w < 30) and w < 30 * 20:
		await physics_frame
		w += 1
	var floor_y := box.position.y + (TowerRecipe.SLAB_PLATES + 2 * TowerRecipe.STOREY_PLATES) * BrickPalette.PLATE_M
	# Off the middle: the stairwell is there, open to the ground.
	var at: Vector3 = city.ai_nav.snap(Vector3(c.x - box.size.x * 0.3, floor_y + 0.2, c.z + box.size.z * 0.3))
	_ok("the soldier stands on the second floor", absf(at.y - floor_y) < 0.5, "%.2f / %.2f" % [at.y, floor_y])
	var so: Soldier = city._spawn_soldier(at)
	await _ticks(10)
	so.brain.active = false
	so.stop()
	var start: Vector3 = so.pawn.feet()
	var hp0: float = so.pawn.health.total_current()
	var rides0: int = city.crush.rides
	# The earthquake's soft storey: the ground storey blasted out on one side,
	# most of the way across -- the city's own topple does the rest.
	var y := box.position.y + 0.7
	var dd := 0.0
	while dd <= box.size.x * 0.85:
		var zz := -box.size.z * 0.5 + 0.4
		while zz <= box.size.z * 0.5 - 0.4:
			city._blast(Vector3(box.end.x - 0.3 - dd, y, c.z + zz), 1.1)
			zz += 1.5
		dd += 1.5
	var b = city.registry.get_building(id)
	var n := 0
	while not b.toppled and n < 30 * 10:
		await physics_frame
		n += 1
	_ok("the building topples", b.toppled, "%.1f s" % (n / 30.0))
	# Over its undermined (+x) edge, as the earthquake helps it (Earthquake.tip).
	var piece: BrickIsland = null
	var most := 0
	for isl in city.islands.islands:
		if isl.is_valid() and is_instance_valid(isl.body) and box.grow(4.0).has_point(isl.body.global_position):
			var k: int = city.world.get_alive_block_count(isl.chunk)
			if k > most:
				most = k
				piece = isl
	var pushed := 0.0
	for k in 30 * 4:
		if piece == null or not piece.is_valid():
			break
		pushed = maxf(pushed, rad_to_deg(acos(clampf(piece.body.global_basis.y.dot(Vector3.UP), -1.0, 1.0))))
		if rad_to_deg(acos(clampf(piece.body.global_basis.y.dot(Vector3.UP), -1.0, 1.0))) > Earthquake.TIP_ANGLE:
			break
		city.islands.hold_awake(piece, 500)
		Earthquake.tip(piece, Vector3.RIGHT, box)
		await physics_frame
	await _ticks(30 * 6)
	var tilt := 0.0
	for isl in city.islands.islands:
		if isl.is_valid() and is_instance_valid(isl.body) and city.world.get_alive_block_count(isl.chunk) > 500 				and box.grow(12.0).has_point(isl.body.global_position):
			tilt = maxf(tilt, rad_to_deg(acos(clampf(isl.body.global_basis.y.dot(Vector3.UP), -1.0, 1.0))))
	print("  --   pushed to %.0f deg; soldier now at %v (started %v)" % [pushed, so.pawn.feet(), start])
	var moved: float = so.pawn.feet().distance_to(start)
	var embedded := false
	for isl in city.islands.islands:
		if isl.is_valid() and is_instance_valid(isl.body) and not so.is_dead() 				and city.crush._inside(isl, [so.pawn.feet() + Vector3.UP * 0.3, so.pawn.chest()]):
			embedded = true
	_ok("the soldier rode it as it went over", city.crush.rides > rides0 and moved > 1.0,
			"moved %.1f m, %d ride tick(s)" % [moved, city.crush.rides - rides0])
	var fell := start.y - so.pawn.feet().y
	var should_hurt := so.pawn.last_fall > Pawn.SAFE_FALL + 0.3
	_ok("and was not left inside it; hurt if it fell far enough to be",
			not embedded and (not should_hurt or so.is_dead() or so.pawn.health.total_current() < hp0),
			"dropped %.1f m (last fall %.1f m), %.0f -> %.0f hp, dead %s, inside %s" % [fell,
			so.pawn.last_fall, hp0, so.pawn.health.total_current(), so.is_dead(), embedded])
