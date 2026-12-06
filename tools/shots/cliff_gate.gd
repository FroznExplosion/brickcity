extends RefCounted
## -- --gate=cliff (Docs/TerrainRegions.md 15.10): a picture of a cliff face,
## to see what the jagged surface makes of the overhang band. Run it with
## and without the setting and compare:
##
##   godot --path . scenes/terrain_test.tscn -- --gate=cliff [--jagged-surface] [--cliff-tile=x,z]
##
## Finds the biggest drop between two neighbouring columns within 300 studs
## of the spawn (every 2 studs; or in the tile `--cliff-tile=` names) that
## is a cliff (_is_cliff), or the spot `--cliff-at=x,z,dx,dz` names, flies
## out in front of it on the low side, and shoots it near and far:
## user://dev/cliff_<near|far>[_jagged].png. Prints the face's columns
## course by course (# solid, . air), the face side first.

var _w: Node


func run(w: Node) -> void:
	_w = w
	_run.call_deferred()


func _run() -> void:
	var w := _w
	var tile := Vector2i.ZERO
	var has_tile := false
	const R := 300
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--cliff-tile="):
			var p := a.trim_prefix("--cliff-tile=").split(",")
			tile = Vector2i(int(p[0]), int(p[1]))
			has_tile = true
	var ts := BrickTerrain.get_tile_studs()
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var DIRS := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	var best_drop := 0
	var best := Vector2i.ZERO
	var best_dir := Vector2i.ZERO
	var e: Vector3 = w._eye()
	var c0 := Vector2i(floori(e.x / stud), floori(e.z / stud))
	var lo := c0 - Vector2i(R, R)
	var hi := c0 + Vector2i(R, R)
	if has_tile:
		lo = tile * ts
		hi = lo + Vector2i(ts, ts)
	# Cliffs found with the jagged surface OFF; then the one whose face the
	# setting changes most (cells solid off and air on), so the pictures
	# show what it does. The setting is then put back as the run asked.
	var conf: Dictionary = TerrainFit.get_configured()
	var want_jagged := "--jagged-surface" in OS.get_cmdline_user_args()
	TerrainFit.configure(conf.merged({"jagged_surface": false}, true))
	var found: Array = []   # [drop, x, z, d, top]
	for z in range(lo.y, hi.y, 2):
		for x in range(lo.x, hi.x, 2):
			var top := BrickTerrain.surface_plate(x, z)
			for d: Vector2i in DIRS:
				var drop := top - BrickTerrain.surface_plate(x + d.x, z + d.y)
				if drop <= 90 and _is_cliff(x, z, d, top, drop):
					found.append([drop, x, z, d, top])
	var faces := {}
	for f in found:
		faces[f.slice(1, 4)] = _face(f[1], f[2], f[3], f[4], f[0])
	TerrainFit.configure(conf.merged({"jagged_surface": true}, true))
	var best_lost := -1
	for f in found:
		var off: String = faces[f.slice(1, 4)]
		var on := _face(f[1], f[2], f[3], f[4], f[0])
		var lost := 0
		for i in mini(off.length(), on.length()):
			lost += 1 if off[i] == "#" and on[i] == "." else 0
		if lost > best_lost:
			best_lost = lost
			best_drop = f[0]
			best = Vector2i(f[1], f[2])
			best_dir = f[3]
	print("[cliff] %d cliffs; the most changed by the jagged surface: %d face cells solid off, air on" % [found.size(), best_lost])
	TerrainFit.configure(conf.merged({"jagged_surface": want_jagged}, true))
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--cliff-at="):
			var q := a.trim_prefix("--cliff-at=").split(",")
			best = Vector2i(int(q[0]), int(q[1]))
			best_dir = Vector2i(int(q[2]), int(q[3]))
			best_drop = BrickTerrain.surface_plate(best.x, best.y) 					- BrickTerrain.surface_plate(best.x + best_dir.x, best.y + best_dir.y)
	print("[cliff] the spot: --cliff-at=%d,%d,%d,%d" % [best.x, best.y, best_dir.x, best_dir.y])
	var top_p := BrickTerrain.surface_plate(best.x, best.y)
	var low_p := top_p - best_drop
	print("[cliff] %s: the biggest drop %d plates at %s toward %s (top %d, foot %d)%s" % [
			"tile %s" % tile if has_tile else "round %s" % c0, best_drop, best, best_dir, top_p, low_p,
			", jagged surface" if "--jagged-surface" in OS.get_cmdline_user_args() else ""])
	# The face's columns: the high column and the 6 beside it along the face.
	var along := Vector2i(best_dir.y, best_dir.x)
	for k in range(-3, 4):
		var c := best + along * k
		var line := ""
		for yp in range(top_p + 3, low_p - 4, -3):
			line += "#" if BrickTerrain.solid_at(c.x, yp + 1, c.y) != 0 else "."
		print("[cliff]   column %s, top down: %s" % [c, line])
	var vp := w.get_viewport()
	vp.scaling_3d_scale = 1.0
	vp.use_taa = false
	w._time = 0.42
	w.set_on_foot(false)
	if w._hud_layer != null:
		w._hud_layer.visible = false
	var face := Vector3((best.x + 0.5 + 0.5 * best_dir.x) * stud,
			(float(top_p + low_p) * 0.5) * plate, (best.y + 0.5 + 0.5 * best_dir.y) * stud)
	var out := Vector3(best_dir.x, 0, best_dir.y)
	var tag := "_jagged" if "--jagged-surface" in OS.get_cmdline_user_args() else ""
	for shot in [["near", 5.0], ["far", 14.0]]:
		var dist: float = shot[1]
		var side := Vector3(along.x, 0, along.y) * dist * 0.35
		var eye: Vector3 = face + out * dist + side + Vector3(0, dist * 0.3, 0)
		var ec := Vector3i(floori(eye.x / stud), floori(eye.y / plate), floori(eye.z / stud))
		while BrickTerrain.solid_at(ec.x, ec.y, ec.z) != 0 or BrickTerrain.solid_at(ec.x, ec.y - 2, ec.z) != 0:
			ec.y += 3
			eye.y += 3.0 * plate
		w._streamer.settle(Vector2(eye.x, eye.z))
		w._fly_to(eye - Vector3(0, 1.6, 0), -out)
		await w._frames(3)
		var dir: Vector3 = (face - w._eye()).normalized()
		w._fly_to(eye - Vector3(0, 1.6, 0), Vector3(dir.x, 0, dir.z))
		w.walker.pitch = asin(clampf(dir.y, -1.0, 1.0))
		await w._frames(90)
		await w._shot(UserPaths.DEV + "cliff_%s%s.png" % [shot[0], tag])
	w.get_tree().quit()


## A cliff, not a cave or ravine mouth: the high column solid for most of the
## drop under its top (the face), and the foot open to the sky (nothing
## solid over it for 30 courses).
func _is_cliff(x: int, z: int, d: Vector2i, top: int, drop: int) -> bool:
	if drop < 12:
		return false
	var solid := 0
	var n := 0
	for yp in range(top - 1, top - drop, -3):
		n += 1
		solid += 1 if BrickTerrain.solid_at(x, yp, z) != 0 else 0
	if solid * 10 < n * 7:
		return false
	var fx := x + d.x * 2
	var fz := z + d.y * 2
	var foot := BrickTerrain.surface_plate(fx, fz)
	for yp in range(foot + 3, foot + 90, 3):
		if BrickTerrain.solid_at(fx, yp, fz) != 0:
			return false
	return true


## The face behind (x, z): 7 columns along it, each its courses from the top
## down the drop (# solid, . air), one string.
func _face(x: int, z: int, d: Vector2i, top: int, drop: int) -> String:
	var along := Vector2i(d.y, d.x)
	var out := ""
	for k in range(-3, 4):
		for yp in range(top - 1, top - drop, -3):
			out += "#" if BrickTerrain.solid_at(x + along.x * k, yp, z + along.y * k) != 0 else "."
	return out
