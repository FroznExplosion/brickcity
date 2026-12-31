class_name TerrainOccluder
## HILLS HIDE WHAT IS BEHIND THEM (Docs/TerrainVisibility.md 8: step 6, B3).
## A surface tile's occluder for Godot's occlusion culling: its ground as
## boxes on a CELL-stud grid, each cell's top at its columns' lowest top,
## and walls between cells. Never in front of anything that can be seen:
##   * a cell's top only where every one of its columns is solid at that
##     height (an overhang with air under it, an island over open ground: no
##     top there);
##   * a wall only where the higher cell's edge columns are solid all the
##     way down it (a cave mouth in a cliff is not walled over).
## Tile-local, like the tile's mesh. Worker-safe (reads the world only).

const CELL := 4
## How far down a column's solid run is followed (plates).
const DEPTH := 120


## {"vertices": PackedVector3Array, "indices": PackedInt32Array}; empty
## arrays when the tile holds no usable cell.
static func arrays(tx: int, tz: int) -> Dictionary:
	var ts := BrickTerrain.get_tile_studs()
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	@warning_ignore("integer_division")
	var n := ts / CELL
	var x0 := tx * ts
	var z0 := tz * ts
	# Each column: its top plate and the lowest plate of the solid run under
	# it (down to DEPTH).
	var top := PackedInt32Array()
	var low := PackedInt32Array()
	top.resize(ts * ts)
	low.resize(ts * ts)
	var tmin := 1 << 30
	for lz in ts:
		for lx in ts:
			var t := BrickTerrain.surface_plate(x0 + lx, z0 + lz)
			top[lx + ts * lz] = t
			tmin = mini(tmin, t)
	# Down no further than the tile's lowest top: no cell's height or wall
	# goes under it.
	for lz in ts:
		for lx in ts:
			var t := top[lx + ts * lz]
			var b := t
			var floor_p := maxi(tmin, t - DEPTH)
			while b > floor_p and BrickTerrain.solid_at(x0 + lx, b - 1, z0 + lz) != 0:
				b -= 1
			low[lx + ts * lz] = b
	# Each cell's height: its lowest top, if all of its columns are solid
	# there; else none (-1 << 30).
	var h := PackedInt32Array()
	h.resize(n * n)
	for cz in n:
		for cx in n:
			var m := 1 << 30
			for dz in CELL:
				for dx in CELL:
					m = mini(m, top[cx * CELL + dx + ts * (cz * CELL + dz)])
			var ok := true
			for dz in CELL:
				for dx in CELL:
					if low[cx * CELL + dx + ts * (cz * CELL + dz)] > m:
						ok = false
			h[cx + n * cz] = m if ok else -(1 << 30)
	var v := PackedVector3Array()
	var idx := PackedInt32Array()
	var cs := CELL * stud
	for cz in n:
		for cx in n:
			var hc := h[cx + n * cz]
			if hc == -(1 << 30):
				continue
			var y := (hc + 1) * plate
			var xa := cx * cs
			var za := cz * cs
			_quad(v, idx, Vector3(xa, y, za), Vector3(xa + cs, y, za), Vector3(xa + cs, y, za + cs), Vector3(xa, y, za + cs))
			# Walls down to each lower neighbour (inside the tile), where this
			# cell's edge columns are solid all that way.
			for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var nx: int = cx + d.x
				var nz: int = cz + d.y
				if nx < 0 or nz < 0 or nx >= n or nz >= n:
					continue
				var hn := h[nx + n * nz]
				if hn == -(1 << 30) or hn >= hc:
					continue
				var solid := true
				for i in CELL:
					var lx: int = cx * CELL + (CELL - 1 if d.x > 0 else (0 if d.x < 0 else i))
					var lz: int = cz * CELL + (CELL - 1 if d.y > 0 else (0 if d.y < 0 else i))
					if low[lx + ts * lz] > hn:
						solid = false
						break
				if not solid:
					continue
				var yb := (hn + 1) * plate
				var ex := xa + (cs if d.x > 0 else 0.0)
				var ez := za + (cs if d.y > 0 else 0.0)
				if d.x != 0:
					_quad(v, idx, Vector3(ex, yb, za), Vector3(ex, yb, za + cs), Vector3(ex, y, za + cs), Vector3(ex, y, za))
				else:
					_quad(v, idx, Vector3(xa, yb, ez), Vector3(xa + cs, yb, ez), Vector3(xa + cs, y, ez), Vector3(xa, y, ez))
	return {"vertices": v, "indices": idx}


static func _quad(v: PackedVector3Array, idx: PackedInt32Array, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	var i := v.size()
	v.append(a)
	v.append(b)
	v.append(c)
	v.append(d)
	# Both windings: an occluder hides from either side.
	idx.append_array([i, i + 1, i + 2, i, i + 2, i + 3, i, i + 2, i + 1, i, i + 3, i + 2])
