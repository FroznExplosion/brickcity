extends SceneTree

## CAVE SIGHT (Docs/TerrainVisibility.md 7): how many deep sections a search
## through air hides, and that it never hides one the eye can see. Headless;
## timings only with the editor closed (CLAUDE.md).
##
##     godot --headless --path . --script res://tools/probes/cave_sight_probe.gd
##
## What each part is for:
##
##   * counts: from a few eyes in deep caves at Cave view 8 (and 4), every
##     section of the box sampled, then the search looking six ways: the
##     sections that own ground, those the view cone takes (what Godot's own
##     frustum culling leaves), and those the search draws -- the draws saved.
##     Also with the cone off (every way at once: what a search that ignored
##     turning would keep) and the search's time (it runs on a worker).
##   * rays: the CHECK. From each eye, rays through the cone (and every way),
##     stepped through the generator's cells; the section of each ray's first
##     solid cell, and of the air before it, must be drawn. A miss is a hole
##     the player would see: the probe fails on any. The same for the ray
##     pass (cave_rays), with probe rays inside the camera's view.

var failures := 0
var last_misses := 0
var last_hits := 0
## The view the game's rays cover: the camera's (fov 90 at 16:9: 60.6 x 45
## degrees) and RAY_MARGIN more each way, on a RAY_STEP grid.
const VIEW := Vector2(60.6, 45.0)
const RAY_MARGIN := 10.0
const RAY_STEP := 1.0
const RAYS := 6000
const HALF_DEG := 75.0
## The all-around rays' spacings measured (CaveSight casts them every way).
const SPHERE_STEPS := [1.0, 1.5, 2.0]


func _initialize() -> void:
	preload("res://scripts/terrain/worldgen_presets.gd").apply_fitted_flag()
	BrickTerrain.configure(424242)
	BrickTerrain.set_generator(1)
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_smooth_terrain(false)
	BrickTerrain.set_plate_steps(false)
	BrickTerrain.set_bond_top(true)
	BrickTerrain.set_deep_tier(true)
	BrickTerrain.set_sky_light(true)
	BrickTerrain.set_skin_depth(5.0)

	var eyes := _eyes()
	_expect(eyes.size() >= 3, "found eyes in deep caves (%d)" % eyes.size())
	var dirs: Array[Vector3] = []
	for i in 6:
		var a := TAU * i / 6.0
		dirs.append(Vector3(cos(a), -0.15 if i % 2 == 0 else 0.1, sin(a)).normalized())
	var cvs := [8, 4]
	if "--quick" in OS.get_cmdline_user_args():
		cvs = [4]
	for cv in cvs:
		var updown := clampi(ceili(cv / 2.0), 1, 4)
		var sum := {"known": 0, "in_cone": 0, "drawn": 0, "every": 0, "n": 0, "truth": 0, "rays": 0,
				"view_truth": 0, "ray_misses": 0, "ray_hits": 0}
		var ray_worst := 0.0
		var sphere_sum := []
		for st in SPHERE_STEPS:
			sphere_sum.append([0, 0, 0, 0.0, 0, 0])
		var worst_ms := 0.0
		for e in eyes:
			var t0 := Time.get_ticks_msec()
			var owned := BrickTerrain.cave_sight_sample_box(e, cv, updown, updown)
			var sample_ms := Time.get_ticks_msec() - t0
			var every := BrickTerrain.cave_sight(e, Vector3.FORWARD, 180.0, cv, updown, updown, 1)
			var line := "[sight] eye %s, Cave view %d: %d sections own ground (sampled in %d ms); every way: %d drawn (%.1f ms)" % [
					_v(e), cv, owned, sample_ms, int(every.drawn_known), float(every.ms)]
			_check_rays(e, Vector3.FORWARD, 180.0, cv, updown, every)
			for sti in SPHERE_STEPS.size():
				var rs := BrickTerrain.cave_rays(e, Vector3.FORWARD, 180.0, 180.0, SPHERE_STEPS[sti], cv, updown, updown)
				_check_rays(e, Vector3.FORWARD, 180.0, cv, updown, rs, Vector2.ZERO, true)
				var acc: Array = sphere_sum[sti]
				acc[0] += last_misses
				acc[1] += last_hits
				acc[2] += int(rs.drawn)
				acc[3] = maxf(acc[3], float(rs.ms))
				acc[4] += int(rs.rays)
				acc[5] += 1
			for d in dirs:
				var r := BrickTerrain.cave_sight(e, d, HALF_DEG, cv, updown, updown, 1, true)
				worst_ms = maxf(worst_ms, float(r.ms))
				sum.known += int(r.known)
				sum.in_cone += int(r.in_cone)
				sum.drawn += int(r.drawn_known)
				sum.every += int(every.drawn_known)
				sum.n += 1
				var truth := _check_rays(e, d, HALF_DEG, cv, updown, r)
				sum.truth += truth
				var rr := BrickTerrain.cave_rays(e, d, VIEW.x + RAY_MARGIN, VIEW.y + RAY_MARGIN, RAY_STEP, cv, updown, updown)
				var in_view := _check_rays(e, d, 180.0, cv, updown, rr, VIEW, true)
				sum.rays += int(rr.drawn)
				sum.view_truth += in_view
				sum.ray_misses += last_misses
				sum.ray_hits += last_hits
				ray_worst = maxf(ray_worst, float(rr.ms))
				line += "\n[sight]     rays: %d drawn (%d rays, %.1f ms); in the camera's view rays hit %d, %d of %d probe rays hit a section they hid" % [
						int(rr.drawn), int(rr.rays), float(rr.ms), in_view, last_misses, last_hits]
				line += "\n[sight]   looking %s: cone %d, drawn %d, hit by rays %d (%d cells, %.1f ms)" % [
						_v(d), int(r.in_cone), int(r.drawn_known), truth, int(r.cells_reached), float(r.ms)]
			print(line)
		if sum.n > 0:
			print("[sight] Cave view %d, mean of %d views: own ground %.0f, in the cone %.0f, drawn %.0f (%.0f %% of the cone's), hit by rays %.0f, every way %.0f; worst search %.1f ms" % [
					cv, sum.n, float(sum.known) / sum.n, float(sum.in_cone) / sum.n, float(sum.drawn) / sum.n,
					100.0 * float(sum.drawn) / maxf(1.0, float(sum.in_cone)), float(sum.truth) / sum.n,
					float(sum.every) / sum.n, worst_ms])
			print("[sight] Cave view %d, the ray pass: %.0f drawn a view (%.0f sections hit in the camera's view), worst %.1f ms; %d of %d probe rays hit a section it hid" % [
					cv, float(sum.rays) / sum.n, float(sum.view_truth) / sum.n, ray_worst, sum.ray_misses, sum.ray_hits])
			for sti in SPHERE_STEPS.size():
				var acc: Array = sphere_sum[sti]
				print("[sight] Cave view %d, rays every way %.1f deg apart: %d rays, %.0f drawn (every-way search %.0f), worst %.1f ms on one thread; %d of %d probe rays (every way) hit a section they hid" % [
						cv, SPHERE_STEPS[sti], acc[4] / maxi(1, acc[5]), float(acc[2]) / maxi(1, acc[5]),
						float(sum.every) / sum.n, acc[3], acc[0], acc[1]])
				if is_equal_approx(SPHERE_STEPS[sti], CaveSight.AROUND_STEP_DEG):
					_expect(acc[0] == 0, "Cave view %d: the game's all-around rays (%.1f deg) hid no section a probe ray hits (%d of %d)" % [
							cv, SPHERE_STEPS[sti], acc[0], acc[1]])
			# The ray pass is sampled (one ray a degree), not conservative, but
			# no probe ray in the camera's view has ever hit a section it hid:
			# any miss is a hole the player would see while the rays are in use.
			_expect(sum.ray_misses == 0, "Cave view %d: the ray pass hid no section a probe ray in view hits (%d of %d)" % [
					cv, sum.ray_misses, sum.ray_hits])

	for cv in cvs:
		_check_bands(eyes[0], dirs[0], cv)
		_check_tasks(eyes[0], dirs[0], cv)

	BrickTerrain.set_deep_tier(false)
	BrickTerrain.set_generator(0)
	BrickTerrain.set_bond_top(false)
	print("[sight] %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures > 0 else 0)


## Eyes in deep caves: as terrain_vis_probe finds them, in metres.
func _eyes() -> Array[Vector3]:
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var ts := BrickTerrain.get_tile_studs()
	var eyes: Array[Vector3] = []
	for i in 60:
		if eyes.size() >= 5:
			break
		var x := i * 211 - 3000
		var z := 1500 - i * 157
		var top := BrickTerrain.surface_plate(x, z)
		var fl := BrickTerrain.deep_top(floori(float(x) / ts), floori(float(z) / ts))
		var yp := mini(fl - 3, top - int(15.0 / plate))
		var lo := top - int(60.0 / plate)
		var run := 0
		while yp > lo:
			if BrickTerrain.solid_at(x, yp, z) == 0:
				run += 1
				if run >= 12:
					eyes.append(Vector3((x + 0.5) * stud, (yp + 6.5) * plate, (z + 0.5) * stud))
					break
			else:
				run = 0
			yp -= 1
	return eyes


## Rays from the eye through the cone: each one's first solid cell, and the
## air cell before it, must be in a drawn section (or not the deep tier's).
## Returns how many sections the rays hit (what is really seen: the floor
## for any search).
func _check_rays(eye: Vector3, dir: Vector3, half_deg: float, cv: int, updown: int, r: Dictionary,
		frustum := Vector2.ZERO, quiet := false) -> int:
	var drawn := {}
	var secs: PackedInt32Array = r.sections
	for i in range(0, secs.size(), 3):
		drawn[Vector3i(secs[i], secs[i + 1], secs[i + 2])] = true
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var tile_m := float(BrickTerrain.get_tile_studs()) * stud
	var centre := TerrainDeep.section_of(eye)
	var reach := (cv + 0.5) * tile_m
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(eye) ^ hash(dir)
	var cos_half := cos(deg_to_rad(minf(half_deg, 180.0)))
	var fr := dir.cross(Vector3.UP).normalized()
	var fu := fr.cross(dir)
	var tfx := tan(deg_to_rad(frustum.x))
	var tfy := tan(deg_to_rad(frustum.y))
	var misses := 0
	var hits := 0
	var first_miss := ""
	var tops := {}
	var seen := {}
	for n in RAYS:
		var v := Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
		if frustum != Vector2.ZERO:
			var vz := v.dot(dir)
			if vz <= 0.0 or absf(v.dot(fr)) > tfx * vz or absf(v.dot(fu)) > tfy * vz:
				continue
		elif half_deg < 180.0 and v.dot(dir) < cos_half:
			continue
		var prev := eye
		var t := 0.0
		while t < reach:
			t += 0.1
			var p := eye + v * t
			var cx := floori(p.x / stud)
			var cz := floori(p.z / stud)
			var cp := floori(p.y / plate)
			if BrickTerrain.solid_at(cx, cp, cz) == 0:
				prev = p
				continue
			var k := TerrainDeep.section_of(p)
			if absi(k.x - centre.x) > cv or absi(k.z - centre.z) > cv or absi(k.y - centre.y) > updown:
				break
			var tk := Vector2i(k.x, k.z)
			if not tops.has(tk):
				tops[tk] = BrickTerrain.deep_top(k.x, k.z)
			if cp >= int(tops[tk]):
				break   # the surface tile's ground, not the deep tier's
			hits += 1
			var kp := TerrainDeep.section_of(prev)
			seen[k] = true
			if not drawn.has(k) or not drawn.has(kp):
				misses += 1
				if first_miss == "":
					first_miss = "ray %s hit %s at %.1f m (section %s, air before in %s)" % [_v(v), _v(p), t, k, kp]
			break
	last_misses = misses
	last_hits = hits
	if misses > 0 and not quiet:
		_fail("eye %s looking %s (%s): %d of %d rays hit a hidden section; first: %s" % [
				_v(eye), _v(dir), "every way" if half_deg >= 180.0 else "cone", misses, hits, first_miss])
	return seen.size()


## The rays in bands (CaveSight runs them on RAY_BANDS workers): together
## exactly the whole view's answer, sections and fluid cells alike.
func _check_bands(eye: Vector3, dir: Vector3, cv: int) -> void:
	var ud := clampi(ceili(cv / 2.0), 1, 4)
	BrickTerrain.cave_sight_sample_box(eye, cv, ud, ud)
	var hx := VIEW.x + RAY_MARGIN
	var hy := VIEW.y + RAY_MARGIN
	var whole := BrickTerrain.cave_rays(eye, dir, hx, hy, RAY_STEP, cv, ud, ud)
	var n := CaveSight.RAY_BANDS
	var secs := {}
	var cols := PackedInt64Array()
	var rays := 0
	for b in n:
		var r := BrickTerrain.cave_rays(eye, dir, hx, hy, RAY_STEP, cv, ud, ud, b, n)
		rays += int(r.rays)
		var ps: PackedInt32Array = r.sections
		for i in range(0, ps.size(), 3):
			secs[Vector3i(ps[i], ps[i + 1], ps[i + 2])] = true
		var pc: PackedInt64Array = r.cols
		if cols.is_empty():
			cols = pc.duplicate()
		else:
			for i in pc.size():
				cols[i] |= pc[i]
	var want := {}
	var ws: PackedInt32Array = whole.sections
	for i in range(0, ws.size(), 3):
		want[Vector3i(ws[i], ws[i + 1], ws[i + 2])] = true
	_expect(rays == int(whole.rays), "Cave view %d: %d bands cast the whole view's rays (%d of %d)" % [cv, n, rays, int(whole.rays)])
	_expect(secs.size() == want.size() and want.keys().all(func(k) -> bool: return secs.has(k)),
			"Cave view %d: %d bands draw the whole view's sections (%d, whole %d)" % [cv, n, secs.size(), want.size()])
	_expect(cols == whole.cols, "Cave view %d: %d bands cross the whole view's fluid cells" % [cv, n])


## CaveSight end to end: its tasks land a rays answer (merged bands) and an
## every-way answer, and the main thread never waits (step only polls).
func _check_tasks(eye: Vector3, dir: Vector3, cv: int) -> void:
	var ud := clampi(ceili(cv / 2.0), 1, 4)
	var sight := CaveSight.new()
	var view := Basis.looking_at(dir, Vector3.UP)
	var t0 := Time.get_ticks_msec()
	var step_worst := 0.0
	while sight.mode != 2 and Time.get_ticks_msec() - t0 < 5000:
		var s0 := Time.get_ticks_usec()
		sight.step(eye, view, Vector2(VIEW.x, VIEW.y), cv, ud, ud)
		step_worst = maxf(step_worst, (Time.get_ticks_usec() - s0) / 1000.0)
		OS.delay_msec(2)
	print("[sight] Cave view %d, %s" % [cv, sight.report()])
	# in_view (what TerrainDeep changes at once, the rest a few a frame).
	var tile_m := float(BrickTerrain.get_tile_studs()) * BrickWorld.get_stud_metres()
	var ahead := TerrainDeep.section_of(eye + dir.normalized() * tile_m * 3.0)
	var behind := TerrainDeep.section_of(eye - dir.normalized() * tile_m * 3.0)
	_expect(sight.in_view(ahead) and not sight.in_view(behind) and sight.in_view(TerrainDeep.section_of(eye)),
			"Cave view %d: in_view takes the eye's section and one 3 ahead, not one 3 behind" % cv)
	_expect(sight.mode == 2, "Cave view %d: CaveSight's tasks landed the rays' answer (mode %d after %d ms)" % [
			cv, sight.mode, Time.get_ticks_msec() - t0])
	_expect(sight.drawn_rays > 0 and (not CaveSight.EVERY_WAY or sight.drawn_every >= sight.drawn_rays / 2),
			"Cave view %d: both answers drew sections (rays %d, every way %d)" % [cv, sight.drawn_rays, sight.drawn_every])
	print("[sight] Cave view %d: CaveSight.step on the main thread: worst %.2f ms" % [cv, step_worst])
	sight.finish()


func _v(v: Vector3) -> String:
	return "(%.1f, %.1f, %.1f)" % [v.x, v.y, v.z]


func _expect(ok: bool, what: String) -> void:
	if ok:
		print("[sight] ok: " + what)
	else:
		_fail(what)


func _fail(what: String) -> void:
	failures += 1
	print("[sight] FAIL: " + what)
