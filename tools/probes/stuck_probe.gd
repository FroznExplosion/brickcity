extends SceneTree

## Does a collapse come all the way down, and does no piece end up inside another?
##
##     godot --headless --path . --script res://tools/probes/stuck_probe.gd -- --big --pick=2
##     ... -- --shots      (windowed, not --headless) shots/stuck_*.png of the worst
##
## One building is brought down and left until nothing moves; then every piece
## is looked at, settled or not. `city.tscn -- --jam` asks only about pieces that
## have not settled, and the stuck ones had: settling is what froze them there
## (user, 2026-12-30: near every other collapse of a large building).
##
##   * INSIDE: its bricks and another piece's (or a building's) fill the same
##     space, INSIDE_M3 of it or more, counted EDGE in from the surface so that
##     two pieces pressed together are not. Walls are a stud thick: two that
##     cross share a fifth of a cubic metre.
##   * STILL TO FALL: every piece is let go at once, kept from being frozen
##     again, for LET_GO_TICKS. One that goes FELL or is still going then was
##     held up only by the freeze, its own or that of what it stood on. All at
##     once: let go by itself, a tower stays on the frozen scrap that pins it.
##     A heap that shifts a little and lies still again was down ("eased").
##
## What was tried and does not tell: whether anything is under a piece's weight.
## A section leaning on its neighbour has nothing there, and one cut from a wall
## of staggered bricks stands on its teeth.
##
## A run is one collapse, half a minute; collapses differ run to run, so judge by
## a couple of dozen, eight at a time (410 MB each).
##
## --pick=N   which building, tallest first (0); --how=ring blows the ground
##            storey out all round (the --jam blast), --how=side six blasts into
##            one side of it; --how=rake (the default) that, and then a hit
##            every RAKE_EVERY ticks on the biggest thing still falling, which is
##            how a player does it. --seed=N for where those land.

const INSIDE_M3 := 0.05
const EDGE := 0.08
const FELL := 3.0               ## m
const EASED := 0.4              ## m
const GOING := 0.4              ## m/s
const LET_GO_TICKS := 150       ## a 100 m tower takes seconds to begin to go over
const SCRAP := 48               ## bricks; under this it is not a section (IslandManager.LANDMARK_COUNT)
const RAKE_EVERY := 12
const RAKES := 12
const MIN_BRICKS := 9           ## smaller is crumbs and rubble
const WATCH_TICKS := 900
const STEP_POINTS := 24000      ## samples a pair may cost

var _pass := 0
var _fail := 0
var city: Node3D
var _froze := {}   ## BrickIsland -> [where it was last frozen, the tick, its bricks then]
var im: IslandManager
var w: BrickWorld


func _initialize() -> void:
	_run.call_deferred()


func _ok(what: String, cond: bool, detail: String = "") -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
	print("  %s %s%s" % ["ok  " if cond else "FAIL", what, ("  " + detail) if detail else ""])


func _arg(key: String, other: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % key):
			return a.split("=", true, 1)[1]
	return other


func _ticks(n: int) -> void:
	for i in n:
		await physics_frame


func _run() -> void:
	var big := "--big" in OS.get_cmdline_user_args()
	city = load("res://scenes/city.tscn").instantiate()
	root.add_child(city)
	await _ticks(20)
	im = city.islands
	w = city.world
	city.respawn_buildings = false
	im.piece_settled.connect(func(isl: BrickIsland) -> void:
		_froze[isl] = [isl.chunk_transform(), Engine.get_physics_frames(), w.get_alive_block_count(isl.chunk)])
	var picks: Array = []
	for b in city.registry.buildings:
		if not b.is_build() and not b.toppled and not city._wide_ids.has(b.id):
			picks.append(b)
	picks.sort_custom(func(a, c) -> bool:
		return a.recipe.courses > c.recipe.courses or (a.recipe.courses == c.recipe.courses and a.id < c.id))
	var b: BuildingRegistry.Building = picks[int(_arg("pick", "0")) % picks.size()]
	var how := _arg("how", "rake")
	var fx: float = b.recipe.footprint_x * city.STUD
	var fz: float = b.recipe.footprint_z * city.STUD
	print("stuck probe: %s city, building %d (%d x %d, %d courses), %s" % ["big" if big else "small",
			b.id, b.recipe.footprint_x, b.recipe.footprint_z, b.recipe.courses, how])
	var centre: Vector3 = b.xform * Vector3(fx * 0.5, 0.0, fz * 0.5)
	city.camera.global_position = centre + (b.xform.basis * Vector3(0.0, 0.0, -1.0)).normalized() \
			* (fz * 0.5 + 30.0) + Vector3(0.0, 15.0, 0.0)
	city.camera.look_at(centre + Vector3(0.0, 8.0, 0.0), Vector3.UP)
	city._promote(b.id)
	await _ticks(20)
	var y: float = 1.2 + TowerRecipe.STOREY_PLATES * city.PLATE
	if how == "ring":
		var x := 0.0
		while x <= fx + 0.01:
			var z := 0.0
			while z <= fz + 0.01:
				city._blast(b.xform * Vector3(x, y, z), 2.0)
				z += 2.5
			x += 2.5
	else:
		for k in 6:
			city._blast(b.xform * Vector3(fx * (0.1 + 0.16 * k), y, 0.6 + (k % 2) * 2.5), 3.5)
			await _ticks(6)
	if how == "rake":
		var rng := RandomNumberGenerator.new()
		rng.seed = hash([int(_arg("seed", "1")), b.id])
		for k in RAKES:
			await _ticks(RAKE_EVERY)
			_rake(rng)
	var quiet := -1
	var still := 0
	for t in WATCH_TICKS:
		await physics_frame
		var moving := 0
		for isl in im.islands:
			if isl.is_valid() and not isl.settled and not isl.disposable:
				moving += 1
		for p in city._shell_pieces:
			if is_instance_valid(p) and p.linear_velocity.length() > 0.3:
				moving += 1
		still = still + 1 if moving == 0 and t > 90 else 0
		if still >= 45:
			quiet = t
			break
	var found := _survey()
	var r := im.report()
	print("  %d piece(s) of %d+ bricks, %d asleep, still after %s tick(s); undone %d (%d over), crushed %s, by rule %d, by age %d, tipped %d, audit %d" % [
			found.pieces, MIN_BRICKS, im.dormant.size(), str(quiet) if quiet >= 0 else "never",
			int(r.get("launches_undone", 0)), int(r.get("passings_ended", 0)), str(r.get("crushed", 0)), int(r.settled_by_rule), int(r.settled_by_age),
			im.perched_tipped, im.audit_woken])
	var shells := ""
	for p in city._shell_pieces:
		if is_instance_valid(p):
			shells += " storeys %d-%d at y %.1f, %.1f m/s, up %.2f;" % [p.lo, p.hi - 1, p.world_box(city.registry).position.y,
					p.linear_velocity.length(), p.global_basis.y.y]
	print("  building: %d of %d bricks left in it, cut at %d, toppled %s; shell pieces:%s" % [
			w.get_alive_block_count(b.chunk) if b.chunk >= 0 else -1, b.blocks, b.cut_storey, b.toppled,
			shells if shells != "" else " none"])
	for l in found.lines:
		print(l)
	if "--shots" in OS.get_cmdline_user_args() and DisplayServer.get_name() != "headless":
		await _shots(found.worst)
	var left: Array = await _all_go()
	print("STUCK %s pick %s %s: %d pieces, still after %d ticks; %d inside (%.2f m3); %d still to fall, %d bricks; %d eased" % [
			"big" if big else "small", _arg("pick", "0"), how, found.pieces, quiet,
			found.inside, found.volume, left[0], left[1], left[2]])
	_ok("the collapse came all the way down", left[0] == 0, "%d section(s) of %d bricks still to fall" % [left[0], left[1]])
	_ok("nothing came to rest inside something else", found.inside == 0, "%d of %d" % [found.inside, found.pieces])
	print("%d ok, %d FAIL" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)


func _survey() -> Dictionary:
	var out := {"pieces": 0, "inside": 0, "volume": 0.0, "lines": [], "worst": []}
	var ps: Array[BrickIsland] = []
	var boxes: Array[AABB] = []
	for isl in im.islands:
		if isl.is_valid() and not isl.disposable and w.get_alive_block_count(isl.chunk) >= MIN_BRICKS:
			ps.append(isl)
			boxes.append(im.world_aabb(isl))
	out.pieces = ps.size()
	var inside := {}
	for i in ps.size():
		for j in range(i + 1, ps.size()):
			if not boxes[i].intersects(boxes[j]):
				continue
			var v := _shared(ps[i].chunk, ps[i].chunk_transform(), ps[j].chunk, ps[j].chunk_transform(),
					boxes[i].intersection(boxes[j]))
			if v < INSIDE_M3:
				continue
			inside[i] = true
			inside[j] = true
			out.volume += v
			out.worst.append([v, boxes[i].intersection(boxes[j]), "inside"])
			out.lines.append("    inside: %.2f m3 shared by %s and %s%s" % [v, _say(ps[i]), _say(ps[j]),
					", never to collide" if ps[i].body in ps[j].body.get_collision_exceptions()
					or ps[j].body in ps[i].body.get_collision_exceptions() else ""])
			var small: BrickIsland = ps[i] if w.get_alive_block_count(ps[i].chunk) <= w.get_alive_block_count(ps[j].chunk) else ps[j]
			var other: BrickIsland = ps[j] if small == ps[i] else ps[i]
			out.lines.append("      crushed out of them before %d and %d time(s); %d brick(s) of the smaller would go; %.1f m apart, radii %.1f and %.1f" % [
					ps[i].crushes, ps[j].crushes, w.overlapping_blocks(small.chunk, small.chunk_transform(), other.chunk,
					other.chunk_transform(), IslandManager.CRUSH_SHARE).size(),
					small.body.global_position.distance_to(other.body.global_position), small.radius, other.radius])
			for isl: BrickIsland in [small, other]:
				var f: Array = _froze.get(isl, [])
				out.lines.append("      p%d frozen %s" % [isl.piece_id, "never by the tick" if f.is_empty() else
						"at tick %d of %d, %.3f m and %.3f rad from where it is, %d bricks then" % [f[1], Engine.get_physics_frames(),
						(f[0] as Transform3D).origin.distance_to(isl.chunk_transform().origin),
						(f[0] as Transform3D).basis.get_rotation_quaternion().angle_to(isl.chunk_transform().basis.get_rotation_quaternion()), f[2]]])
	for i in ps.size():
		for b in city.registry.buildings:
			if b.chunk < 0 or b.toppled or not city._world_box(b).intersects(boxes[i]):
				continue
			var v := _shared(ps[i].chunk, ps[i].chunk_transform(), b.chunk, w.get_chunk_transform(b.chunk),
					city._world_box(b).intersection(boxes[i]))
			if v >= INSIDE_M3:
				inside[i] = true
				out.volume += v
				out.worst.append([v, city._world_box(b).intersection(boxes[i]), "building"])
				out.lines.append("    in building %d: %.2f m3 of %s" % [b.id, v, _say(ps[i])])
	out.inside = inside.size()
	return out


## One blast into the biggest thing still in the air: a shell piece or a brick one.
func _rake(rng: RandomNumberGenerator) -> void:
	var box := AABB()
	for p in city._shell_pieces:
		if is_instance_valid(p) and p.world_box(city.registry).get_volume() > box.get_volume():
			box = p.world_box(city.registry)
	for isl in im.islands:
		if isl.is_valid() and not isl.settled and im.world_aabb(isl).get_volume() > box.get_volume():
			box = im.world_aabb(isl)
	if box.size == Vector3.ZERO:
		return
	# From the camera, as a rocket flies: the first thing on the way.
	var eye: Vector3 = city.camera.global_position
	var to := box.position + box.size * Vector3(rng.randf_range(0.2, 0.8), rng.randf_range(0.05, 0.6), rng.randf_range(0.2, 0.8))
	var q := PhysicsRayQueryParameters3D.create(eye, eye + (to - eye) * 1.5, Layers.HITSCAN_MASK)
	var hit := city.get_world_3d().direct_space_state.intersect_ray(q)
	if not hit.is_empty():
		city._blast(hit.position, 2.5)


## Everything let go at once and not frozen again: [sections still to fall, their
## bricks, sections that only eased].
func _all_go() -> Array:
	im.audit_enabled = false
	var at := {}
	for isl in im.islands:
		if isl.is_valid() and not isl.disposable:
			at[isl] = [isl.body.global_position, _say(isl), w.get_alive_block_count(isl.chunk)]
	for isl: BrickIsland in at:
		isl.body.can_sleep = false
		im.hold_awake(isl, 60000)
	await _ticks(LET_GO_TICKS)
	var n := 0
	var bricks := 0
	var eased := 0
	for isl: BrickIsland in at:
		if not isl.is_valid():
			continue
		var d: float = isl.body.global_position.distance_to(at[isl][0])
		var v := isl.body.linear_velocity.length()
		if d < EASED or int(at[isl][2]) < SCRAP:
			continue
		if d < FELL and v < GOING:
			eased += 1
			continue
		n += 1
		bricks += int(at[isl][2])
		print("    still to fall: went %.1f m, %.1f m/s at the end: %s" % [d, v, at[isl][1]])
	return [n, bricks, eased]


## How far a piece is from where it came loose.
func _gone(isl: BrickIsland) -> float:
	return (isl.body.position - (isl.body.get_meta("spawn_pos", isl.body.position) as Vector3)).length()


func _say(isl: BrickIsland) -> String:
	return "p%d (%d bricks, %s, %.1f s old%s)" % [isl.piece_id, w.get_alive_block_count(isl.chunk),
			("settled" if isl.settled else ("landed" if isl.landed else "in the air")) + ", %.1f m from where it came loose" % _gone(isl),
			(Time.get_ticks_msec() - isl.born_ms) / 1000.0,
			", from %s" % isl.census_from if isl.census_from != "" else ""]


## The space two chunks' bricks both fill inside `box` (world), m3, EDGE in from
## the second's surface.
func _shared(a: int, ax: Transform3D, b: int, bx: Transform3D, box: AABB) -> float:
	var step := maxf(0.17, pow(box.get_volume() / STEP_POINTS, 1.0 / 3.0))
	var ai := ax.affine_inverse()
	var bi := bx.affine_inverse()
	var n := 0
	var p := box.position + Vector3.ONE * step * 0.5
	var start := p
	while p.x < box.end.x:
		p.y = start.y
		while p.y < box.end.y:
			p.z = start.z
			while p.z < box.end.z:
				if _solid(a, ai * p) and _solid(b, bi * p):
					var deep := true
					for d: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.FORWARD, Vector3.BACK]:
						if not _solid(b, bi * p + d * EDGE):
							deep = false
							break
					if deep:
						n += 1
				p.z += step
			p.y += step
		p.x += step
	return n * step * step * step


func _solid(chunk: int, local: Vector3) -> bool:
	var cs := BrickWorld.get_cell_size()
	return w.is_solid(chunk, w.get_chunk_origin(chunk)
			+ Vector3i(floori(local.x / cs.x), floori(local.y / cs.y), floori(local.z / cs.z)))


func _shots(worst: Array) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://shots"))
	worst.sort_custom(func(a, c) -> bool: return a[0] > c[0])
	for k in mini(3, worst.size()):
		var box: AABB = worst[k][1]
		var at := box.get_center()
		for side in 2:
			var from := (Vector3(1.0, 0.35, 0.8) if side == 0 else Vector3(-0.8, 0.25, -1.0)).normalized()
			city.camera.look_at_from_position(at + from * maxf(10.0, box.size.length() * 1.1), at)
			for i in 60:
				await process_frame
			await RenderingServer.frame_post_draw
			var path := "res://shots/stuck_%s_%s_%s_%d_%d.png" % [_arg("pick", "0"), _arg("how", "ring"), worst[k][2], k, side]
			root.get_texture().get_image().save_png(ProjectSettings.globalize_path(path))
			print("  --   saved %s" % path)
