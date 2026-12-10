class_name EstateShell
extends Node3D
## The house that never breaks (Docs/EstateHouse.md 4.1 and 9.2, option C).
##
## A build is cut into TILES (TILE_STUDS across, TILE_PLATES up). Each tile
## is laid in its own BrickWorld chunk and baked CLOSED: faces are culled
## only against bricks of the same tile, so a tile drawn one way never shows
## a slit where its neighbour is drawn another way (the near tier swaps whole
## tiles to bevelled boxes). A tile is:
##   - one flat mesh (build_chunk_mesh: faces between bricks culled), drawn
##     with the brick shader the furniture and panels use;
##   - its studs: every uncovered stud as a 22-triangle stud, collapsed past
##     the near stud distance in the vertex shader, and the OPEN ones (nothing
##     over them) as cards further out. A stud under a tile or a brick is not
##     there at all (get_chunk_studs);
##   - one static body of merged boxes.
## The tile's chunk is kept (no bake: ~400 B a brick) for the near tier's
## instances and the grid light. Panels' bricks are left out (5.2) and handed
## back as recipes for EstatePanels to lay as breakable chunks.
##
## Only frame 0 of a recipe is a shell; a sideways frame is skipped (warned).

const TILE_STUDS := 24
const TILE_PLATES := 24

## The world every tile lives in, and its palette.
var world: BrickWorld
var palette: Dictionary
var material: ShaderMaterial
## Tile key (Vector3i, in tiles) -> {chunk, node, mesh, stud_nodes, body, lo (cells),
## bricks, tris, verts, studs, open_studs, shapes}.
var tiles := {}
## Panel id -> {mark, recipe (its bricks, in the build's cells), lo, hi}.
var panels := {}
## The build's min corner (cells): the shell's origin is that corner.
var origin := Vector3i.ZERO
## For probes and the builder's preview: totals after `build_from`.
var stats := {}


func _init() -> void:
	name = "Shell"
	world = BrickWorld.new()
	world.set_seed(1)
	palette = TowerRecipe.bake_palette(world)
	material = ShaderMaterial.new()
	material.shader = load("res://shaders/brick.gdshader")
	material.set_shader_parameter("seams_enabled", true)
	# PETG (glass) bricks drawn see-through by a second pass.
	BrickMaterials.add_glass(material)


func _exit_tree() -> void:
	clear()


func clear() -> void:
	for t: Dictionary in tiles.values():
		if (t.body as RID).is_valid():
			PhysicsServer3D.free_rid(t.body)
		world.release_chunk(int(t.chunk))
		if is_instance_valid(t.node):
			t.node.queue_free()
	tiles.clear()
	panels.clear()
	stats = {}


## The panel marks of a build (Docs/EstateHouse.md 5.1, 9.8): kept in
## recipe.meta["estate"]["panels"], apart from the rooms tool's marks (other
## code reads those as connectors, stair links and facade spots), each
## {id, panel (kind), lo, hi (cells, inclusive), starts, tool}.
static func panel_marks(r: BuildRecipe) -> Array:
	var out := []
	var est: Dictionary = r.meta.get("estate", {})
	for m in est.get("panels", []):
		if m is Dictionary and str(m.get("id", "")) != "":
			out.append(m)
	return out


## Add or replace (same id) a panel mark on `r`.
static func set_panel_mark(r: BuildRecipe, m: Dictionary) -> void:
	if not r.meta.has("estate"):
		r.meta["estate"] = {}
	var est: Dictionary = r.meta["estate"]
	var list: Array = est.get("panels", [])
	list = list.filter(func(x) -> bool: return str(x.get("id", "")) != str(m.get("id", "")))
	list.append(m)
	est["panels"] = list


## Take panel `id` off `r`. True if it was there.
static func remove_panel_mark(r: BuildRecipe, id: String) -> bool:
	var est: Dictionary = r.meta.get("estate", {})
	var list: Array = est.get("panels", [])
	var kept := list.filter(func(x) -> bool: return str(x.get("id", "")) != id)
	est["panels"] = kept
	return kept.size() != list.size()


static func _in_box(c: Vector3i, lo: Vector3i, hi: Vector3i) -> bool:
	return c.x >= lo.x and c.y >= lo.y and c.z >= lo.z \
			and c.x <= hi.x and c.y <= hi.y and c.z <= hi.z


## Which tile a cell (relative to the build's origin) is in.
static func tile_of(rel: Vector3i) -> Vector3i:
	return Vector3i(floori(float(rel.x) / TILE_STUDS), floori(float(rel.y) / TILE_PLATES),
			floori(float(rel.z) / TILE_STUDS))


## Cut `r` into tiles and panels: {tiles: {key: Array of block ids},
## panels: {id: Array of block ids}, skipped: n}. A brick goes where its cell
## (its lowest corner) is. `marks`: panel marks (panel_marks), in r's cells.
static func split(r: BuildRecipe, marks: Array) -> Dictionary:
	var lo := r.origin()
	var by_tile := {}
	var by_panel := {}
	var skipped := 0
	for i in r.size():
		if r.frame_of(i) != 0:
			skipped += 1
			continue
		var c := r.cell_of(i)
		var in_panel := ""
		for m: Dictionary in marks:
			if _in_box(c, BuildRecipe.cell_from(m.get("lo")), BuildRecipe.cell_from(m.get("hi"))):
				in_panel = str(m.get("id", ""))
				break
		if in_panel != "":
			if not by_panel.has(in_panel):
				by_panel[in_panel] = []
			(by_panel[in_panel] as Array).append(i)
			continue
		var key := tile_of(c - lo)
		if not by_tile.has(key):
			by_tile[key] = []
		(by_tile[key] as Array).append(i)
	return {"tiles": by_tile, "panels": by_panel, "skipped": skipped}


## Build the shell of `r`: every tile laid, baked, drawn and collided.
func build_from(r: BuildRecipe) -> Dictionary:
	clear()
	var t0 := Time.get_ticks_usec()
	origin = r.origin()
	var marks := panel_marks(r)
	var cut := split(r, marks)
	if int(cut.skipped) > 0:
		push_warning("EstateShell: %d bricks in sideways frames are not part of the shell" % cut.skipped)
	var s := {"tiles": 0, "bricks": 0, "tris": 0, "verts": 0, "studs": 0, "open_studs": 0,
			"shapes": 0, "panels": 0, "panel_bricks": 0, "skipped": int(cut.skipped)}
	for key: Vector3i in cut.tiles:
		var t := _lay_tile(r, key, cut.tiles[key])
		if t.is_empty():
			continue
		tiles[key] = t
		s.tiles += 1
		s.bricks += int(t.bricks)
		s.tris += int(t.tris)
		s.verts += int(t.verts)
		s.studs += int(t.studs)
		s.open_studs += int(t.open_studs)
		s.shapes += int(t.shapes)
	for m: Dictionary in marks:
		var id := str(m.get("id", ""))
		var ids: Array = cut.panels.get(id, [])
		var pr := BuildRecipe.new()
		pr.name = id
		for i in ids:
			pr.add(r.part_of(i), r.cell_of(i), r.colour_of(i), 0, r.role_of(i), r.material_of(i))
		panels[id] = {"mark": m, "recipe": pr, "lo": BuildRecipe.cell_from(m.get("lo")),
				"hi": BuildRecipe.cell_from(m.get("hi"))}
		s.panels += 1
		s.panel_bricks += ids.size()
	s["ms"] = float(Time.get_ticks_usec() - t0) / 1000.0
	stats = s
	return s


## Where cell `c` of the build is, in this node's space (metres).
func cell_position(c: Vector3i) -> Vector3:
	var cell := BrickWorld.get_cell_size()
	var rel := c - origin
	return Vector3(rel.x * cell.x, rel.y * cell.y, rel.z * cell.z)


func _lay_tile(r: BuildRecipe, key: Vector3i, ids: Array) -> Dictionary:
	var lo := origin + Vector3i(key.x * TILE_STUDS, key.y * TILE_PLATES, key.z * TILE_STUDS)
	# The chunk holds the tile's bricks however far past the tile they reach.
	var hi := lo
	for i in ids:
		var c := r.cell_of(i)
		hi = hi.max(c + BuildRecipe.part_size(r.part_of(i)))
	var dims := hi - lo + Vector3i.ONE
	var chunk := world.create_chunk(Vector3i.ZERO, dims)
	var placed := 0
	for i in ids:
		var pn := r.part_of(i)
		if not palette.has(pn):
			continue
		var at_block := world.place_block(chunk, r.cell_of(i) - lo, palette[pn], r.colour_of(i))
		if at_block >= 0:
			placed += 1
			if r.material_of(i) != 0:
				world.set_block_material(chunk, at_block, r.material_of(i))
	if placed == 0:
		world.release_chunk(chunk)
		return {}
	var at := Transform3D(Basis(), cell_position(lo))
	world.set_chunk_transform(chunk, at)
	var node := Node3D.new()
	node.name = "Tile_%d_%d_%d" % [key.x, key.y, key.z]
	add_child(node)
	node.transform = at
	# The flat mesh: baked once, the bake dropped after.
	world.bake_chunk_async(chunk)
	while not world.bake_ready(chunk):
		OS.delay_usec(50)
	var baked: Array = world.build_chunk_mesh(chunk)
	var drawn := int(world.get_mesh_stats(chunk).get("triangles", 0))
	var faces := _face_masks(chunk, baked)
	world.drop_chunk_bake(chunk)
	# The bake keeps a slot for every face so a hit is an index patch; nothing
	# hits the shell, so the culled slots and their vertices go (MeshMerge
	# drops degenerate triangles).
	var arrays: Array = []
	if not baked.is_empty():
		var merge := MeshMerge.new()
		merge.add_surface(baked, Transform3D(), Color(-1, 0, 0))
		arrays = _compact(merge.commit())
	var mi := MeshInstance3D.new()
	mi.name = "Flat"
	mi.material_override = material
	var tris := 0
	var verts := 0
	if not arrays.is_empty():
		var am := ArrayMesh.new()
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mi.mesh = am
		verts = (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		tris = drawn
	node.add_child(mi)
	# Studs: all uncovered as geometry (collapsed far by the shader), open ones as cards.
	var got: Array = world.get_chunk_studs_and_open(chunk, -1)
	var buf: PackedFloat32Array = got[0]
	var open: PackedFloat32Array = BrickWorld.split_studs(buf, Vector3.ZERO,
			PackedFloat32Array([INF]), got[1], 0)[0]
	var studs := []
	for k in 2:
		var part: PackedFloat32Array = buf if k == 0 else open
		@warning_ignore("integer_division")
		var n := part.size() / 16
		if n == 0:
			continue
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "Studs" if k == 0 else "StudCards"
		mmi.material_override = BrickNear.grid_stud_material() if k == 0 \
				else PieceMeshes.stud_card_material()
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = PieceMeshes.stud_plain() if k == 0 else PieceMeshes.stud_card()
		mm.instance_count = n
		mm.set_buffer(part)
		mmi.multimesh = mm
		node.add_child(mmi)
		studs.append(mmi)
	# Collision: merged boxes, one static body.
	var body := PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(body, PhysicsServer3D.BODY_MODE_STATIC)
	PhysicsServer3D.body_set_collision_layer(body, Layers.WORLD)
	PhysicsServer3D.body_set_collision_mask(body, 0)
	world.add_chunk_shapes(body, chunk, Vector3.ZERO, true, true, -1, true)
	var shapes := PhysicsServer3D.body_get_shape_count(body)
	PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM, global_transform * at
			if is_inside_tree() else at)
	if is_inside_tree():
		PhysicsServer3D.body_set_space(body, get_world_3d().space)
	@warning_ignore("integer_division")
	return {"chunk": chunk, "node": node, "mesh": mi, "stud_nodes": studs, "body": body, "lo": lo,
			"bricks": placed, "tris": tris, "verts": verts, "studs": buf.size() / 16,
			"faces": faces, "size": Vector3(dims) * BrickWorld.get_cell_size(), "open_studs": open.size() / 16, "shapes": shapes}


## Which faces of each block of `chunk` its bake draws: centre key
## (centre_key) -> six bits, FACE_BITS order (+x -x +y -y +z -z); 0 when no
## face is drawn at all (a brick inside a wall). The near tier draws a box
## only for a brick with a drawn face turned to the eye: from above a tiled
## floor its bricks show only their undersides, so they get none.
func _face_masks(chunk: int, baked: Array) -> Dictionary:
	var out := {}
	if baked.is_empty():
		return out
	var idx: PackedInt32Array = baked[Mesh.ARRAY_INDEX]
	var pos: PackedVector3Array = baked[Mesh.ARRAY_VERTEX]
	# The face's own normal from the mesh: the winding's cross product is not
	# a safe guide to which way a face looks.
	var nrm: PackedVector3Array = baked[Mesh.ARRAY_NORMAL]
	var ts := BrickWorld.ticks_per_stud()
	var tp := BrickWorld.ticks_per_plate()
	var cell := BrickWorld.get_cell_size()
	var tick := Vector3(cell.x / ts, cell.y / tp, cell.z / ts)
	for id in world.get_block_count(chunk):
		var box: Array = world.get_block_ticks(chunk, id)
		if box.is_empty():
			continue
		var r := world.get_block_index_range(chunk, id)
		var mask := 0
		var k := r.x
		while k + 2 < r.x + r.y:
			var a := pos[idx[k]]
			var area := (pos[idx[k + 1]] - a).cross(pos[idx[k + 2]] - a)
			var n := nrm[idx[k]]
			k += 3
			if area.length_squared() <= 1e-12:
				continue
			mask |= face_bit(n)
		var c := (Vector3(box[0]) + Vector3(box[1]) * 0.5) * tick
		out[centre_key(c)] = mask
	return out


## The FACE_BITS bit of the axis a normal points along most.
static func face_bit(n: Vector3) -> int:
	var a := n.abs()
	if a.x >= a.y and a.x >= a.z:
		return 1 if n.x > 0.0 else 2
	if a.y >= a.z:
		return 4 if n.y > 0.0 else 8
	return 16 if n.z > 0.0 else 32


## The faces of a brick centred at `c` that an eye at `eye` (same space)
## could see: the side of each axis the eye is on.
static func facing_bits(c: Vector3, eye: Vector3) -> int:
	var b := 0
	b |= 1 if eye.x > c.x else 2
	b |= 4 if eye.y > c.y else 8
	b |= 16 if eye.z > c.z else 32
	return b


## A brick's centre (chunk metres) as a key, to the millimetre.
static func centre_key(c: Vector3) -> Vector3i:
	return Vector3i(roundi(c.x * 1000.0), roundi(c.y * 1000.0), roundi(c.z * 1000.0))


## Only the vertices some triangle uses (MeshMerge keeps every vertex of the
## bake's slots): the tiled floor's tiles hide most of the bricks' faces.
static func _compact(a: Array) -> Array:
	if a.is_empty():
		return a
	var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX]
	var vin: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var remapped := PackedInt32Array()
	remapped.resize(vin.size())
	remapped.fill(-1)
	var keep := PackedInt32Array()
	for k in idx.size():
		var v := idx[k]
		if remapped[v] < 0:
			remapped[v] = keep.size()
			keep.append(v)
		idx[k] = remapped[v]
	if keep.size() == vin.size():
		return a
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_INDEX] = idx
	for slot in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_COLOR, Mesh.ARRAY_TEX_UV,
			Mesh.ARRAY_TEX_UV2, Mesh.ARRAY_TANGENT, Mesh.ARRAY_CUSTOM0]:
		var src = a[slot]
		if src == null:
			continue
		var per := 1
		if slot == Mesh.ARRAY_TANGENT or slot == Mesh.ARRAY_CUSTOM0:
			per = 4
		var dst = src.duplicate()
		dst.resize(keep.size() * per)
		for n in keep.size():
			for e in per:
				dst[n * per + e] = src[keep[n] * per + e]
		out[slot] = dst
	return out


## Bodies made before the shell entered the tree join its space now.
func _enter_tree() -> void:
	for t: Dictionary in tiles.values():
		var body: RID = t.body
		PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM,
				global_transform * (t.node as Node3D).transform)
		PhysicsServer3D.body_set_space(body, get_world_3d().space)
