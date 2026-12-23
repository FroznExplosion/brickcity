extends SceneTree
## MineBuildings without a world (Docs/TerrainBuildings.md): a tower's bricks
## read back with glass and furniture, a workshop build's, the town plan from
## a seed, the registry's save round trip, the plastic-bricks item family.
## Headless: --headless --path . --script res://tools/probes/mine_buildings_probe.gd

var fails := 0


func check(ok: bool, what: String) -> void:
	print("[mine-buildings-probe] %s  %s" % ["ok  " if ok else "FAIL", what])
	fails += 0 if ok else 1


func _init() -> void:
	var glass := MineBuildings.glass_material()
	# terrain.gdshader's TERRAIN_GLASS.
	check(glass == 41, "glass is material %d (the shader's 41)" % glass)
	var p := {"x": 20, "z": 20, "courses": 2 * TowerRecipe.COURSES_PER_FLOOR, "rooms": true,
			"windows": true, "stairs": true}
	var plain := MineBuildings.tower_cells(p.merged({"furnish": false}))
	var full := MineBuildings.tower_cells(p)
	var g := 0
	for c: Array in full:
		if int(c[2]) == glass:
			g += 1
	check(g > 0, "a tower's windows are glass bricks (%d of %d)" % [g, full.size()])
	check(full.size() > plain.size(), "its rooms furnished: %d bricks, %d without" % [full.size(), plain.size()])
	var cot := MineBuildings.recipe_cells(BuildRecipe.load_from(BuildRecipe.shipped("cottage")))
	check(cot.size() > 20, "the cottage build read back (%d bricks)" % cot.size())
	var t1 := JSON.stringify(MineBuildings.town_at(1234, Vector2i(2, 3)))
	var t2 := JSON.stringify(MineBuildings.town_at(1234, Vector2i(2, 3)))
	var towns := 0
	var floors_ok := true
	for z in 10:
		for x in 10:
			var t := MineBuildings.town_at(1234, Vector2i(x, z))
			if t.is_empty():
				continue
			towns += 1
			for pl: Array in t.plots:
				var f: int = int(pl[1].courses) / TowerRecipe.COURSES_PER_FLOOR
				floors_ok = floors_ok and f >= 2 and f <= 10
	check(t1 == t2, "a town is the same from the same seed")
	check(towns > 10 and towns < 80 and floors_ok, "%d towns in 100 regions, 2..10 floors" % towns)
	MineBuildings.registry = [{"lo": Vector3i(1, 2, 3), "hi": Vector3i(4, 5, 6), "base": 2,
			"weight": {Vector2i(1, 3): 7}, "bricks": [[Vector3i(1, 2, 3), Vector3i(2, 4, 3), 70]], "fallen": false}]
	var saved: Variant = JSON.parse_string(JSON.stringify(MineBuildings.to_save()))
	MineBuildings.from_save(saved)
	var b: Dictionary = MineBuildings.registry[0]
	check(b.hi == Vector3i(4, 5, 6) and int(b.weight[Vector2i(1, 3)]) == 7 and int(b.bricks[0][2]) == 70,
			"the registry saves and loads")
	MineBuildings.registry.clear()
	var m := MineBuildings.BUILDING_MATERIAL_BASE + 5
	check(ItemCatalog.block_item(m) == &"plastic_bricks", "a building brick's item: %s" % ItemCatalog.block_item(m))
	check(ItemCatalog.block_item(glass) == &"glass", "glass's item: %s" % ItemCatalog.block_item(glass))
	_glass_split(glass)
	_face_materials()
	print("[mine-buildings-probe] %s" % ["PASS" if fails == 0 else "%d FAILED" % fails])
	quit(1 if fails > 0 else 0)


## 5b: a tile's glass faces come out of the opaque mesh into "glass_mesh"
## (TerrainTile draws them blended), none left behind.
func _glass_split(glass: int) -> void:
	BrickTerrain.configure(424242)
	BrickTerrain.clear_terrain_edits()
	var x0 := 10
	var z0 := 10
	var h := BrickTerrain.surface_plate(x0 + 2, z0 + 2)
	var filled := BrickTerrain.fill_box(Vector3i(x0, h + 1, z0), Vector3i(x0 + 4, h + 9, z0 + 4), glass, false)
	var data := BrickTerrain.build_tile(0, 0)
	var gm: Array = data.get("glass_mesh", [])
	var g_verts := 0 if gm.is_empty() else (gm[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	var left := 0
	var main: Array = data.mesh
	if not main.is_empty():
		var cu: PackedByteArray = main[Mesh.ARRAY_CUSTOM0]
		for i in range(0, cu.size(), 4):
			if cu[i] == glass:
				left += 1
	print("[mine-buildings-probe] ground plate %d, filled %d cells" % [h, int(filled.get("changed", 0))])
	check(g_verts > 0 and left == 0, "a tile's glass is split out to be drawn blended (%d glass vertices, %d left in the opaque mesh)" % [g_verts, left])
	BrickTerrain.clear_terrain_edits()


## Every flat brick face carries its OWN material's byte (CUSTOM0.r): the shader
## draws wood, leaves and glass by it. Until 2026-12-23 the faces under a tile's
## top kept the byte of the last piece laid: a leaf brick with one on top drew as
## printed plastic (--gate=pbrwood), and rock could take a wood floor's grain.
func _face_materials() -> void:
	BrickTerrain.configure(424242)
	BrickTerrain.clear_terrain_edits()
	var names := Array(BrickTerrain.material_names())
	var h := 0
	for x in range(8, 24):
		h = maxi(h, BrickTerrain.surface_plate(x, 10))
	h = (floori(h / 3.0) + 1) * 3
	var i := 0
	for n: String in ["wood", "birch wood", "leaves", "red leaves", "stone"]:
		BrickTerrain.fill_box(Vector3i(8 + i * 3, h, 10), Vector3i(9 + i * 3, h + 8, 11), names.find(n), false)
		i += 1
	var data := BrickTerrain.build_tile(0, 0)
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var m: Array = data.mesh
	var vs: PackedVector3Array = m[Mesh.ARRAY_VERTEX]
	var ns: PackedVector3Array = m[Mesh.ARRAY_NORMAL]
	var cu: PackedByteArray = m[Mesh.ARRAY_CUSTOM0]
	var idx: PackedInt32Array = m[Mesh.ARRAY_INDEX]
	var faces := 0
	var wrong := 0
	var said := ""
	for t in range(0, idx.size(), 3):
		var a := idx[t]
		if cu[a * 4 + 2] != 64:   # BOXED_FACE: a brick's flat face
			continue
		var at := (vs[a] + vs[idx[t + 1]] + vs[idx[t + 2]]) / 3.0 - ns[a] * 0.05
		var c := Vector3i(floori(at.x / stud), floori(at.y / plate), floori(at.z / stud))
		var is_mat := BrickTerrain.solid_at(c.x, c.y, c.z)
		if is_mat == 0:   # ground detail, loose on the surface: no cell of its own
			continue
		faces += 1
		if is_mat != cu[a * 4]:
			wrong += 1
			if said.is_empty():
				said = "; first at %s: %d drawn as %d" % [c, is_mat, cu[a * 4]]
	check(faces > 100 and wrong == 0, "every brick face carries its own material (%d triangles, %d wrong%s)" % [faces, wrong, said])
	BrickTerrain.clear_terrain_edits()
