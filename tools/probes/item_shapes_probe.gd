extends SceneTree
## Headless. PIECE AND FENCE ITEMS ARE DRAWN AS WHAT THEY LAY (Docs/Inventory.md 17).
##
##     godot --headless --path . --script res://tools/probes/item_shapes_probe.gd
##
##   * every piece item's model holds the mesh its detail layer draws, not
##     mirrored (a mirrored turn draws it inside out);
##   * no piece is seen into, from any side or from under (its mesh is open
##     where it stands in the world);
##   * every fence item's model is as long, high and thick as its panel;
##   * each fits the icon's cell, and can be held (HeldItem.make).

var _fails := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(what: String, ok: bool) -> void:
	print("[shapes] %s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		_fails += 1


## The model looked at from 8 sides, a little over and a little under it: the
## biggest share of the rays that meet the inside of a face first.
func _open_share(inner: Node3D) -> float:
	const RAYS := 12
	var tris := PackedVector3Array()
	for mi: MeshInstance3D in inner.get_children():
		for v in mi.mesh.get_faces():
			tris.append(inner.transform * (mi.transform * v))
	var worst := 0.0
	for pitch in [-28.0, 28.0]:
		for y in 8:
			var eye := Basis.from_euler(Vector3(deg_to_rad(pitch), TAU * (y + 0.4) / 8.0, 0.0))
			var ahead := -eye.z
			var hits := 0
			var inside := 0
			for i in RAYS * RAYS:
				var from := eye * Vector3((i % RAYS + 0.5) / RAYS * 1.6 - 0.8, (i / RAYS + 0.5) / RAYS * 1.6 - 0.8, 3.0)
				var best := INF
				var back := false
				for t in range(0, tris.size(), 3):
					var at = Geometry3D.ray_intersects_triangle(from, ahead, tris[t], tris[t + 1], tris[t + 2])
					if at != null and from.distance_to(at) < best:
						best = from.distance_to(at)
						# Godot's front faces wind clockwise.
						back = (tris[t + 1] - tris[t]).cross(tris[t + 2] - tris[t]).dot(ahead) < 0.0
				if best < INF:
					hits += 1
					inside += int(back)
			worst = maxf(worst, float(inside) / maxi(hits, 1))
	return worst


func _run() -> void:
	var pieces := 0
	var fences := 0
	for id in ItemCatalog.ids():
		var d := ItemCatalog.get_def(id)
		if d.kind != "piece" and d.kind != "fence":
			continue
		var model := ItemIcons._model(d)
		var inner := model.get_child(0) as Node3D
		var box := AABB()
		var has_mesh := false
		var mirrored := false
		for i in inner.get_child_count():
			var mi := inner.get_child(i) as MeshInstance3D
			var b := mi.transform * mi.mesh.get_aabb()
			box = b if i == 0 else box.merge(b)
			mirrored = mirrored or mi.transform.basis.determinant() < 0.0
			if d.kind == "piece" and mi.mesh == TerrainTile.detail_mesh(TerrainTile.DETAIL_KINDS[d.detail][1]):
				has_mesh = true
		if d.kind == "piece":
			pieces += 1
			_check("%s is drawn as %s" % [id, d.detail], has_mesh and not mirrored)
			var worst := _open_share(inner)
			_check("%s is closed all round (%.1f %% seen into at worst)" % [id, worst * 100.0], worst < 0.05)
		else:
			fences += 1
			var want := Vector3((MineFences.SPAN + 1) * BrickWorld.get_stud_metres(),
					int(d.plates) * BrickWorld.get_plate_metres(), BrickWorld.get_stud_metres())
			# The studs stand over the top.
			var over := box.size.y - want.y
			_check("%s is its panel's size" % id, is_equal_approx(box.size.x, want.x) and is_equal_approx(box.size.z, want.z)
					and over > 0.0 and over < BrickWorld.get_plate_metres())
		var fit := inner.transform * box
		_check("%s fits its cell" % id, is_equal_approx(fit.get_longest_axis_size(), 1.0)
				and fit.get_center().length() < 0.001)
		var held := HeldItem.make(d)
		_check("%s can be held" % id, held.has_meta(&"view_holds"))
		held.free()
		model.free()
	_check("every piece kind but the shore's tile has an item (%d)" % pieces, pieces == TerrainTile.DETAIL_KINDS.size() - 1)
	_check("the fences, the tall one and the gate (%d)" % fences, fences >= 3)
	print("[shapes] %s" % ("passed" if _fails == 0 else "%d FAILED" % _fails))
	quit(1 if _fails > 0 else 0)
