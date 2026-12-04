extends SceneTree

## What a house that never breaks costs in each way of drawing and colliding it
## (Docs/EstateHouse.md 2). Prints; checks nothing.
##
##     godot --headless --path . --script res://tools/probes/estate_house_cost_probe.gd
##
## The house stand-ins are the city's generated buildings (BuildingRegistry:
## walls, storey slabs, windows, stairs, rooms) at the size of a manor's wings.
## For each:
##   (a) a BrickWorld chunk drawn a box a brick (CityDrawing's boxed bands),
##       its bricks kept for hits;
##   (b) a bake: build_chunk_mesh (hidden faces culled) + open studs merged
##       into ONE mesh (MeshMerge drops the culled slots), chunk released;
##   (c) the coarse mesh (faces merged across bricks where the colour agrees,
##       the seams drawn by the shader) + studs, chunk released;
##   collision a box a brick against merged boxes (add_chunk_shapes).

const SIZES := [[40, 30, 24], [30, 30, 36], [60, 40, 36], [24, 24, 12]]
const VERT_BYTES := 56   # pos 12, normal 12, colour 16, uv 8, uv2 8 (uncompressed)
const BOX_INSTANCE_BYTES := 80


func _ms(t: int) -> float:
	return float(Time.get_ticks_usec() - t) / 1000.0


func _verts(arrays: Array) -> int:
	return 0 if arrays.is_empty() else (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()


func _tris(arrays: Array) -> int:
	if arrays.is_empty():
		return 0
	if arrays[Mesh.ARRAY_INDEX] == null:
		return _verts(arrays) / 3
	return (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3


func _mb(bytes: float) -> float:
	return bytes / 1048576.0


func _init() -> void:
	var w := BrickWorld.new()
	w.set_seed(4)
	var palette := TowerRecipe.bake_palette(w)
	var reg := BuildingRegistry.new(w, palette)
	for size in SIZES:
		reg.register(int(size[0]), int(size[1]), int(size[2]),
				Transform3D(Basis(), Vector3(0.0, 0.0, -200.0)))
	reg.prepare_templates()
	var stud_arrays := PieceMeshes.stud_plain().surface_get_arrays(0)
	var stud_tris := _tris(stud_arrays)
	var space := PhysicsServer3D.space_create()
	var n := 0
	var totals := {}
	for size in SIZES:
		n += 1
		var id := reg.register(int(size[0]), int(size[1]), int(size[2]),
				Transform3D(Basis(), Vector3(n * 80.0, 0.0, 0.0)))
		var chunk := reg.materialise(id)
		var bricks := w.get_alive_block_count(chunk)
		var sections: int = maxi(w.get_chunk_sections(chunk), 1)
		var mem_before: Dictionary = w.get_memory_report()

		# (a) boxes
		var t := Time.get_ticks_usec()
		var bufs: Array = w.get_instance_buffers(chunk, PackedInt32Array(), PackedInt64Array())
		var box_ms := _ms(t)
		var inst := 0
		var special_v := 0
		var special_t := 0
		for e in bufs:
			inst += ((e as Dictionary).buffer as PackedFloat32Array).size() / 20
			special_v += _verts((e as Dictionary).special)
			special_t += _tris((e as Dictionary).special)

		# studs, open (nothing over them) and under a ceiling
		var sa: Array = w.get_chunk_studs_and_open(chunk, -1)
		var studs: PackedFloat32Array = sa[0]
		var open: PackedByteArray = sa[1]
		var n_studs := studs.size() / 16
		var n_open := 0
		for b in open:
			n_open += 1 if b != 0 else 0

		# (b) bake + studs merged
		t = Time.get_ticks_usec()
		w.bake_chunk_async(chunk)
		while not w.bake_ready(chunk):
			OS.delay_usec(100)
		var baked: Array = w.build_chunk_mesh(chunk)
		var merge := MeshMerge.new()
		merge.add_surface(baked, Transform3D(), Color(-1, 0, 0))
		var bake_only: Array = merge.commit()
		merge.add_instances(stud_arrays, Transform3D(), studs)
		var bake_all: Array = merge.commit()
		var bake_ms := _ms(t)

		# (c) coarse + studs
		t = Time.get_ticks_usec()
		var coarse: Array = w.build_chunk_coarse_mesh(chunk)
		var cm := MeshMerge.new()
		cm.add_surface(coarse, Transform3D(), Color(-1, 0, 0))
		cm.add_instances(stud_arrays, Transform3D(), studs)
		var coarse_all: Array = cm.commit()
		var coarse_ms := _ms(t)

		# collision
		var body_a := PhysicsServer3D.body_create()
		PhysicsServer3D.body_set_mode(body_a, PhysicsServer3D.BODY_MODE_STATIC)
		t = Time.get_ticks_usec()
		w.add_chunk_shapes(body_a, chunk, Vector3.ZERO, true, false, -1, true)
		var col_a_ms := _ms(t)
		var col_a := PhysicsServer3D.body_get_shape_count(body_a)
		var body_b := PhysicsServer3D.body_create()
		PhysicsServer3D.body_set_mode(body_b, PhysicsServer3D.BODY_MODE_STATIC)
		t = Time.get_ticks_usec()
		w.add_chunk_shapes(body_b, chunk, Vector3.ZERO, true, true, -1, true)
		var col_b_ms := _ms(t)
		var col_b := PhysicsServer3D.body_get_shape_count(body_b)
		PhysicsServer3D.free_rid(body_a)

		var mem_after: Dictionary = w.get_memory_report()
		print("\n%dx%d, %d courses: %d bricks, %d bands" % [size[0], size[1], size[2], bricks, sections])
		print("  (a) boxes   : %d instances, GPU %.2f MB; %d tris far / %d bevelled near; non-box parts %d tris; fill %.2f ms" % [
				inst, _mb(inst * BOX_INSTANCE_BYTES), inst * 12, inst * 36, special_t, box_ms])
		print("      studs   : %d (%d open, %d under a ceiling), %d tris each -> %d tris all, %d open only" % [
				n_studs, n_open, n_studs - n_open, stud_tris, n_studs * stud_tris, n_open * stud_tris])
		print("  (b) bake    : %d verts, %d tris drawn (studs: +%d tris, %d verts); GPU %.2f MB; %.1f ms" % [
				_verts(bake_only), _tris(bake_only), _tris(bake_all) - _tris(bake_only),
				_verts(bake_all) - _verts(bake_only),
				_mb(_verts(bake_all) * VERT_BYTES + _tris(bake_all) * 12), bake_ms])
		print("  (c) coarse  : %d verts, %d tris (+ studs %d tris); GPU %.2f MB; %.1f ms" % [
				_verts(coarse), _tris(coarse), _tris(coarse_all) - _tris(coarse),
				_mb(_verts(coarse_all) * VERT_BYTES + _tris(coarse_all) * 12), coarse_ms])
		print("  collision   : %d boxes a brick (%.2f ms), %d merged (%.2f ms)" % [
				col_a, col_a_ms, col_b, col_b_ms])
		print("  CPU memory  : report before %s" % [str(mem_before)])
		print("                after bake   %s" % [str(mem_after)])
		for k in ["bricks", "inst", "bake_t", "coarse_t", "studs_t", "open_t", "col_a", "col_b"]:
			if not totals.has(k):
				totals[k] = 0
		totals.bricks += bricks
		totals.inst += inst
		totals.bake_t += _tris(bake_only)
		totals.coarse_t += _tris(coarse)
		totals.studs_t += n_studs * stud_tris
		totals.open_t += n_open * stud_tris
		totals.col_a += col_a
		totals.col_b += col_b
		PhysicsServer3D.free_rid(body_b)
	print("\nTOTAL %s" % str(totals))
	# Hand-built content builds: bricks a square metre as the workshop makes them.
	for rel in ["builds/cottage.json", "builds/watchtower.json", "builds/kiosk.json"]:
		var r := BuildRecipe.load_from("res://content/base/" + rel)
		var dims := r.chunk_dims()
		var chunk := w.create_chunk(Vector3i.ZERO, dims)
		r.build(w, chunk, palette)
		var bricks := w.get_alive_block_count(chunk)
		var sa: Array = w.get_chunk_studs_and_open(chunk, -1)
		var studs: PackedFloat32Array = sa[0]
		w.bake_chunk_async(chunk)
		while not w.bake_ready(chunk):
			OS.delay_usec(100)
		var baked: Array = w.build_chunk_mesh(chunk)
		var merge := MeshMerge.new()
		merge.add_surface(baked, Transform3D(), Color(-1, 0, 0))
		var bake_only: Array = merge.commit()
		var body_b := PhysicsServer3D.body_create()
		w.add_chunk_shapes(body_b, chunk, Vector3.ZERO, true, true, -1, true)
		var cell := BrickWorld.get_cell_size()
		print("%s: %s cells, %.0f m2 footprint, %d bricks, %d studs (%d tris plain), bake %d tris (%.1f a brick), boxes %d tris, merged collision %d" % [
				rel, str(dims), dims.x * cell.x * dims.z * cell.z, bricks, studs.size() / 16,
				studs.size() / 16 * stud_tris, _tris(bake_only),
				float(_tris(bake_only)) / maxi(bricks, 1), bricks * 12,
				PhysicsServer3D.body_get_shape_count(body_b)])
		PhysicsServer3D.free_rid(body_b)
		w.release_chunk(chunk)
	PhysicsServer3D.free_rid(space)
	quit(0)
