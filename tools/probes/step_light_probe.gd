extends SceneTree

## NO BLACK CORNERS ON OPEN STEPS (Docs/TerrainGen2.md 33; the user,
## 2027-01-01: "something about the terrain just feels off").
##
##     godot --headless --path . --script res://tools/probes/step_light_probe.gd
##
## The side of a brick beside open sky is lit by the sky, all of it that can be
## seen. A side drawn on into the next brick read no light there, and the black
## ran out over the part you see. For the Smooth world's tiles: no corner of a
## side face whose own front cell is open to the sky (nothing solid over it) is
## dark -- in the mesh, and in the near bricks' list (their face corners).
## Nor by a cave under ground one brick thick beside it (corner_cells_seen).

const Presets := preload("res://scripts/terrain/worldgen_presets.gd")
const TILE := 32
const STRIDE := 17


func _initialize() -> void:
	var s: Dictionary = Presets.load_settings("res://content/base/worldgen/smooth.json")
	BrickTerrain.set_flat_mode(false)
	BrickTerrain.set_smooth_terrain(false)
	BrickTerrain.set_plate_steps(false)
	BrickTerrain.set_slope_pieces(false)
	BrickTerrain.set_bond_top(true)
	BrickTerrain.set_coarse_smooth_step(0)
	BrickTerrain.set_sky_light(true)
	BrickTerrain.clear_terrain_edits()
	BrickTerrain.configure(int(s.seed))
	BrickTerrain.set_generator(1)
	BrickTerrain.reset_gen_params()
	BrickTerrain.set_gen_params(s.gen)
	TerrainFit.configure(s.bricks)
	TerrainFit.set_enabled(true)
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var faces := 0
	var dark := 0
	var near := 0
	var near_dark := 0
	for t: Vector2i in [Vector2i(0, 0), Vector2i(-1, -1), Vector2i(1, 0), Vector2i(0, -2), Vector2i(24, -18), Vector2i(-31, 12)]:
		var d: Dictionary = BrickTerrain.build_tile(t.x, t.y)
		var m: Array = d.mesh
		var v: PackedVector3Array = m[Mesh.ARRAY_VERTEX]
		var n: PackedVector3Array = m[Mesh.ARRAY_NORMAL]
		var ix: PackedInt32Array = m[Mesh.ARRAY_INDEX]
		var c0: PackedByteArray = m[Mesh.ARRAY_CUSTOM0]
		for k in range(0, ix.size(), 3):
			var nn := n[ix[k]]
			if absf(nn.y) > 0.1:
				continue
			var lo := v[ix[k]].min(v[ix[k + 1]]).min(v[ix[k + 2]])
			var hi := v[ix[k]].max(v[ix[k + 1]]).max(v[ix[k + 2]])
			if not _open_front(t, lo, hi, nn, stud, plate):
				continue
			faces += 1
			var worst := 255
			for q in 3:
				worst = mini(worst, c0[ix[k + q] * 4 + 3])
			if worst < 200:
				dark += 1
				if dark <= 8:
					print("[steps]   mesh: tile %s %s..%s n %s light %d" % [t, lo, hi, nn, worst])
		# The near bricks: a face's four corners, 4 bits each (TerrainBricks).
		var b: PackedFloat32Array = d.overlay_bricks
		for i in range(0, b.size(), STRIDE):
			var lo := Vector3(b[i] - t.x * TILE * stud, b[i + 1], b[i + 2] - t.y * TILE * stud)
			var hi := Vector3(b[i + 3] - t.x * TILE * stud, b[i + 4], b[i + 5] - t.y * TILE * stud)
			for f in [0, 1, 4, 5]:
				var nn: Vector3 = {0: Vector3.RIGHT, 1: Vector3.LEFT, 4: Vector3.BACK, 5: Vector3.FORWARD}[f]
				var flo := lo
				var fhi := hi
				if nn.x != 0.0:
					flo.x = hi.x if nn.x > 0.0 else lo.x
					fhi.x = flo.x
				else:
					flo.z = hi.z if nn.z > 0.0 else lo.z
					fhi.z = flo.z
				if flo.x < 0.01 or flo.z < 0.01 or fhi.x > TILE * stud - 0.01 or fhi.z > TILE * stud - 0.01:
					continue
				if not _open_front(t, flo, fhi, nn, stud, plate):
					continue
				near += 1
				var worst := 15
				for c in 4:
					var at: int = f * 4 + c
					worst = mini(worst, (int(b[i + 11 + at / 6]) >> (4 * (at % 6))) & 15)
				if worst < 12:
					near_dark += 1
					if near_dark <= 8:
						print("[steps]   near: tile %s %s..%s face %d light %d" % [t, lo, hi, f, worst])
	var ok := dark == 0 and near_dark == 0 and faces > 1000 and near > 1000
	print("[steps] %s  mesh: %d of %d open side triangles have a dark corner; near bricks: %d of %d open faces" % [
			"ok  " if ok else "FAIL", dark, faces, near_dark, near])
	TerrainFit.set_enabled(false)
	print("[steps] %s" % ("PASS" if ok else "FAIL"))
	quit(0 if ok else 1)


## Some of the face looks into a cell under open sky: its column's top is under
## the face's own top course, and nowhere deeper than two courses (a slit's
## foot is honestly dark).
func _open_front(t: Vector2i, lo: Vector3, hi: Vector3, n: Vector3, stud: float, plate: float) -> bool:
	var along := Vector3(0, 0, 1) if n.x != 0.0 else Vector3(1, 0, 0)
	var span := (hi - lo).dot(along)
	var yp := roundi(lo.y / plate)
	for k in maxi(roundi(span / stud), 1):
		var p := lo + along * (k + 0.5) * stud + n * 0.5 * stud
		var c := Vector2i(floori(p.x / stud) + t.x * TILE, floori(p.z / stud) + t.y * TILE)
		if BrickTerrain.surface_plate(c.x, c.y) < yp:
			return true
	return false
