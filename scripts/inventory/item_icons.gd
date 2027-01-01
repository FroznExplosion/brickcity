class_name ItemIcons
extends RefCounted
## Item icons, and the frames that spin them (Docs/Inventory.md 4, stage 4).
##
## Rendered ONCE, at load (`build`, the mine world awaits it as it starts):
## every catalog item is a small 3D model, laid out FRAMES times in a row --
## each copy turned a further 1/FRAMES of a circle about its up -- one row an
## item, COLUMNS rows side by side (one column was 14280 px tall at 255 items,
## and a texture ends at 16384), each part's FRAMES copies one MultiMesh (28k
## nodes before, half of the frame it froze), in one SubViewport with an orthographic camera at a 3/4 view. One
## render draws every icon and every spin frame. The picture is then copied
## ONCE into an ImageTexture (a read-back at load, which CLAUDE.md allows;
## none during play) and the viewport freed: kept alive, its 3D buffers at
## MSAA 4x over 1792x2408 px held ~300 MB of video memory for a picture of
## ~17 MB (Docs/TerrainRegions.md 2.1). Slots draw their frame from it.
##
## A slot spins its icon by choosing the frame (`draw_icon(.., angle)`):
## zylanntest's SlotHoverFx spins only the hovered slot and eases it home
## when the mouse leaves; InvSlot does that, and the HUD spins the hand's
## slot. The models: a 2x2 brick of the block's colour; a translucent block
## for a fluid; a bucket; a pickaxe; a chest; a piece's, a fence's and a
## placed wiring part's own shape; a box for anything else.
## Headless (no renderer) there are no icons and slots draw swatches.

const SIZE := 56
const FRAMES := 32
const COLUMNS := 2
## World size of one cell; the models are fitted to 1.0.
const CELL := 1.8
const PITCH := -28.0
const YAW := 35.0

static var texture: Texture2D = null
static var ready := false
## The last build, ms: the models made and the sheet drawn and read back (the
## main thread's), then the wait for the worker's compression (nobody's).
static var made_ms := 0.0
static var read_ms := 0.0
static var worker_ms := 0.0
static var _rows := {}
static var _viewport: SubViewport = null


## Render every catalog item's frames under `host` (any node in the tree).
## Await it; `ready` says it worked.
static func build(host: Node) -> void:
	ready = false
	texture = null
	_rows.clear()
	if DisplayServer.get_name() == "headless" or host == null or not host.is_inside_tree():
		return
	if _viewport != null and is_instance_valid(_viewport):
		_viewport.queue_free()
	var t0 := Time.get_ticks_usec()
	var ids := ItemCatalog.ids()
	var n := ids.size()
	var vp := SubViewport.new()
	vp.name = "ItemIcons"
	var rows := ceili(float(n) / COLUMNS)
	vp.size = Vector2i(COLUMNS * FRAMES * SIZE, rows * SIZE)
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.msaa_3d = Viewport.MSAA_4X
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var basis := Basis.from_euler(Vector3(deg_to_rad(PITCH), deg_to_rad(YAW), 0.0))
	var w := COLUMNS * FRAMES * CELL
	var h := rows * CELL
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = h
	cam.near = 0.1
	cam.far = 200.0
	cam.transform = Transform3D(basis, basis * Vector3(w * 0.5, -h * 0.5, 60.0))
	cam.current = true
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.background_color = Color(0, 0, 0, 0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.72, 0.72, 0.76)
	env.ambient_light_energy = 0.9
	cam.environment = env
	vp.add_child(cam)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(deg_to_rad(-55.0), deg_to_rad(-25.0), 0.0)
	sun.light_energy = 1.25
	vp.add_child(sun)
	var models := Node3D.new()
	vp.add_child(models)
	for i in n:
		_rows[ids[i]] = i
		var model := _model(ItemCatalog.get_def(ids[i]))
		var inner := model.get_child(0) as Node3D
		var spots: Array[Transform3D] = []
		for f in FRAMES:
			@warning_ignore("integer_division")
			var at := basis * Vector3((f + (i % COLUMNS) * FRAMES + 0.5) * CELL, -(i / COLUMNS + 0.5) * CELL, 0.0)
			spots.append(Transform3D(Basis(Vector3.UP, TAU * f / FRAMES), at) * inner.transform)
		for part: MeshInstance3D in inner.get_children():
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = part.mesh
			mm.instance_count = FRAMES
			for f in FRAMES:
				mm.set_instance_transform(f, spots[f] * part.transform)
			var mi := MultiMeshInstance3D.new()
			mi.multimesh = mm
			mi.material_override = part.material_override
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			models.add_child(mi)
		model.free()
	host.add_child(vp)
	_viewport = vp
	made_ms = (Time.get_ticks_usec() - t0) / 1000.0
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	if not is_instance_valid(vp):
		return
	models.queue_free()
	t0 = Time.get_ticks_usec()
	var img := vp.get_texture().get_image()
	read_ms = (Time.get_ticks_usec() - t0) / 1000.0
	vp.queue_free()
	_viewport = null
	if img == null or img.is_empty():
		return
	# Compressed to DXT5 on a worker before the texture is made: 54.6 -> 13.6
	# MB of video (and of RAM: the Z1 shares it; a texture made and freed
	# again gives none back), pictures the same to the eye (mean error 2.6 of
	# 255, tools/probes/icon_mem_probe.gd; Docs/TerrainRegions.md 2.4). ~1.3 s
	# of a worker; the slots draw swatches until then, as before the render.
	t0 = Time.get_ticks_usec()
	var task := WorkerThreadPool.add_task(_compress.bind(img), true, "item icons compress")
	while not WorkerThreadPool.is_task_completed(task):
		if host == null or not is_instance_valid(host) or not host.is_inside_tree():
			WorkerThreadPool.wait_for_task_completion(task)   # leaving: let it end
			return
		await host.get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)   # done: returns at once
	worker_ms = (Time.get_ticks_usec() - t0) / 1000.0
	texture = ImageTexture.create_from_image(img)
	ready = true


## On the worker: the sheet to DXT5 in place (left as it was if that fails).
static func _compress(img: Image) -> void:
	img.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_SRGB)


static func has_icon(id: StringName) -> bool:
	return ready and _rows.has(id)


## Draw item `id` into `r`, turned `angle` radians (the nearest of FRAMES).
## False when there is no icon for it (then draw a swatch instead).
static func draw_icon(ci: CanvasItem, r: Rect2, id: StringName, angle := 0.0,
		tint := Color.WHITE) -> bool:
	if not has_icon(id):
		return false
	var frame := posmod(roundi(angle / TAU * FRAMES), FRAMES)
	ci.draw_texture_rect_region(texture, r, region(id, frame), tint)
	return true


## Where item `id`'s frame is on the sheet, pixels.
static func region(id: StringName, frame := 0) -> Rect2:
	var i := int(_rows[id])
	@warning_ignore("integer_division")
	return Rect2((frame + (i % COLUMNS) * FRAMES) * SIZE, (i / COLUMNS) * SIZE, SIZE, SIZE)


# ---------------------------------------------------------------------------
# The models, fitted to 1.0 and centred on their middle

static func _mat(c: Color, rough := 0.4, alpha := 1.0, glow := false) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(c.r, c.g, c.b, alpha)
	m.roughness = rough
	if alpha < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if glow:
		m.emission_enabled = true
		m.emission = c
		m.emission_energy_multiplier = 0.8
	return m


static func _part(root: Node3D, mesh: Mesh, mat: Material, at: Vector3, rot := Basis()) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.transform = Transform3D(rot, at)
	root.add_child(mi)


static func _box(sz: Vector3) -> BoxMesh:
	var b := BoxMesh.new()
	b.size = sz
	return b


static func _cyl(top: float, bottom: float, h: float, seg := 20) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.top_radius = top
	c.bottom_radius = bottom
	c.height = h
	c.radial_segments = seg
	return c


## Every mesh under `n` as a plain child of `into`, where it stands (`xf`).
static func _flatten(into: Node3D, n: Node, xf: Transform3D) -> void:
	for c in n.get_children():
		if not (c is Node3D):
			continue
		var t := xf * (c as Node3D).transform
		if c is MeshInstance3D and (c as MeshInstance3D).mesh != null:
			var mi := MeshInstance3D.new()
			mi.mesh = (c as MeshInstance3D).mesh
			mi.material_override = (c as MeshInstance3D).material_override
			mi.transform = t
			into.add_child(mi)
		_flatten(into, c, t)


## A brick shield, fitted to about 1.0 tall, its face toward -Z, its handle
## behind (+Z) at `SHIELD_GRIP`: a board of the item's colour, a grey rim and
## a boss -- the icon's model and the one the off-hand holds (MineHands).
const SHIELD_GRIP := Vector3(0.0, 0.0, 0.16)
static func make_shield(col: Color) -> Node3D:
	var n := Node3D.new()
	n.name = "Shield"
	_shield_parts(n, col)
	return n


## The shield's parts, each a MeshInstance3D straight under `n` (the icon fit
## measures direct children).
static func _shield_parts(n: Node3D, col: Color) -> void:
	var rim := _mat(Color(0.55, 0.56, 0.6), 0.3)
	_part(n, _box(Vector3(0.72, 0.96, 0.1)), _mat(col, 0.6), Vector3.ZERO)
	_part(n, _box(Vector3(0.8, 0.08, 0.14)), rim, Vector3(0, 0.48, 0))
	_part(n, _box(Vector3(0.8, 0.08, 0.14)), rim, Vector3(0, -0.48, 0))
	_part(n, _box(Vector3(0.08, 1.04, 0.14)), rim, Vector3(0.38, 0, 0))
	_part(n, _box(Vector3(0.08, 1.04, 0.14)), rim, Vector3(-0.38, 0, 0))
	_part(n, _cyl(0.12, 0.16, 0.08), rim, Vector3(0, 0, -0.08), Basis(Vector3.RIGHT, PI / 2))
	_part(n, _box(Vector3(0.06, 0.3, 0.06)), rim, SHIELD_GRIP)


## A PIECE item (a slope, a corner, a bracket...): the very mesh it is laid as
## (TerrainTile.detail_mesh), its high back away from the icon's eye, turned as
## it is laid -- a bracket hung by its plate, an inverted corner upside down.
## The meshes have no face where they stand (or lean: an inside corner); here
## those sides are seen (spinning, in the hand, dropped, upside down), so thin
## sheets close them.
static func _piece_parts(n: Node3D, detail: String, m: Material) -> void:
	var id: String = TerrainTile.DETAIL_KINDS[detail][1]
	var mesh := TerrainTile.detail_mesh(id)
	var turn := Basis()
	if detail == "Brackets":
		turn = Basis(Vector3.LEFT, Vector3.BACK, Vector3.UP)
	elif detail == "SlopeCornersInvIn" or detail == "SlopeCornersInvOut":
		turn = Basis(Vector3.BACK, Vector3.DOWN, Vector3.RIGHT)
	_part(n, mesh, m, Vector3.ZERO, turn)
	if id == "shore_plate":
		return   # closed already: it stands out over the water
	var b := mesh.get_aabb()
	var thin := b.size.y * 0.01
	var at := Vector3(b.get_center().x, thin * 0.5, b.get_center().z)
	var sheet: Mesh
	if id == "spike" or id == "side_stud" or id == "round_plate":
		sheet = _cyl(b.size.x * 0.49, b.size.x * 0.49, thin, 8 if id != "side_stud" else 20)
	else:
		var deep := b.size.z
		if id == "bracket":
			# Its plate only: the studs on the shelf stand over it.
			deep = BrickWorld.get_plate_metres() * 3.0 - b.position.z
			at.z = b.position.z + deep * 0.5
		sheet = _box(Vector3(b.size.x, thin, deep))
	_part(n, sheet, m, turn * at, turn)
	if id == "corner_in":
		# Its two high backs stand against the steps: no faces there either.
		var mid := b.get_center()
		_part(n, _box(Vector3(thin, b.size.y, b.size.z)), m,
				turn * Vector3(b.position.x + thin * 0.5, mid.y, mid.z), turn)
		_part(n, _box(Vector3(b.size.x, b.size.y, thin)), m,
				turn * Vector3(mid.x, mid.y, b.position.z + thin * 0.5), turn)


## A FENCE item: the panel it lays (MineFences.panel_boxes), studs on its
## tops. A gate is laid as the same panel, so its rails are drawn paler than
## its posts to tell the two apart.
static func _fence_parts(n: Node3D, plates: int, gate: bool, col: Color) -> void:
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var post := _mat(col.darkened(0.35) if gate else col, 0.7)
	var rail := _mat(col.lightened(0.15), 0.7) if gate else post
	var boxes := MineFences.panel_boxes(Vector3i.ZERO, true, plates)
	for i in boxes.size():
		var lo: Vector3i = boxes[i][0]
		var size := Vector3(boxes[i][1] - lo + Vector3i.ONE) * Vector3(stud, plate, stud)
		var m := post if i < 2 else rail
		_part(n, _box(size), m, Vector3(lo) * Vector3(stud, plate, stud) + size * 0.5)
		if int(boxes[i][1].y) == plates - 1:
			for x in range(lo.x, int(boxes[i][1].x) + 1):
				_part(n, PieceMeshes.stud(), m, Vector3((x + 0.5) * stud, plates * plate, 0.5 * stud))


static func _model(d: Dictionary) -> Node3D:
	var inner := Node3D.new()
	var col: Color = d.get("colour", Color(0.8, 0.8, 0.8))
	var kind := str(d.get("kind", ""))
	# Produce (a carrot, a pumpkin): a round brick with a leafy top.
	if str(d.get("model", "")) == "produce":
		kind = "produce"
	elif str(d.get("model", "")) == "sapling":
		kind = "sapling"
	elif str(d.get("model", "")) == "collector":
		kind = "collector"
	elif str(d.get("model", "")) == "ingot":
		kind = "ingot"
	elif str(d.get("model", "")) in ["meat", "hide", "dust"]:
		kind = str(d.model)
	match kind:
		"device" when WiringLooks.has_part_model(d.id):
			WiringLooks.part_model(inner, d.id)
		"meat":
			# A cut of meat: a thick slab, a strip of fat along it, a bone's end.
			_part(inner, _box(Vector3(0.8, 0.26, 0.56)), _mat(col, 0.45), Vector3(0, 0.13, 0))
			_part(inner, _box(Vector3(0.82, 0.18, 0.1)), _mat(Color(0.95, 0.88, 0.8), 0.6), Vector3(0, 0.15, -0.27))
			_part(inner, _box(Vector3(0.44, 0.04, 0.08)), _mat(Color(0.95, 0.88, 0.8), 0.6), Vector3(-0.08, 0.27, 0.05))
			_part(inner, _cyl(0.08, 0.08, 0.3, 10), _mat(Color(0.93, 0.9, 0.82), 0.6), Vector3(0.5, 0.14, 0.05),
					Basis(Vector3.BACK, PI * 0.5))
		"hide":
			# A skin laid flat: a body, four legs, a neck.
			var fur := _mat(col, 0.9)
			_part(inner, _box(Vector3(0.62, 0.07, 0.56)), fur, Vector3(0, 0.035, 0))
			_part(inner, _box(Vector3(0.36, 0.09, 0.2)), _mat(col.darkened(0.3), 0.9), Vector3(0, 0.045, 0))
			_part(inner, _box(Vector3(0.2, 0.07, 0.24)), fur, Vector3(0.4, 0.035, 0))
			for x in [-0.24, 0.24]:
				for z in [-0.36, 0.36]:
					_part(inner, _box(Vector3(0.16, 0.07, 0.2)), fur, Vector3(x, 0.035, z))
		"dust":
			# A heap, grains round it.
			var grain := _mat(col, 0.8)
			_part(inner, _cyl(0.06, 0.42, 0.34, 14), grain, Vector3(0, 0.17, 0))
			for i in 6:
				var a := TAU * i / 6.0 + 0.3
				_part(inner, _box(Vector3.ONE * 0.09), _mat(col.lightened(0.2 if i % 2 == 0 else 0.0), 0.7),
						Vector3(cos(a) * 0.46, 0.045, sin(a) * 0.46), Basis(Vector3.UP, a))
		"shield":
			_shield_parts(inner, col)
		"ingot":
			# A bar, narrower on top (Minecraft's ingot, in bricks).
			_part(inner, _box(Vector3(1.0, 0.24, 0.5)), _mat(col, 0.25), Vector3(0, 0.12, 0))
			_part(inner, _box(Vector3(0.8, 0.16, 0.36)), _mat(col.lightened(0.15), 0.25), Vector3(0, 0.32, 0))
		"produce":
			_part(inner, _cyl(0.45, 0.45, 0.6, 18), _mat(col, 0.4), Vector3(0, 0.3, 0))
			_part(inner, _cyl(0.16, 0.16, 0.12), _mat(col, 0.4), Vector3(0, 0.66, 0))
			_part(inner, _box(Vector3(0.1, 0.3, 0.1)), _mat(Color(0.3, 0.6, 0.25), 0.6), Vector3(0, 0.85, 0))
		"block":
			var m := _mat(col, 0.35)
			_part(inner, _box(Vector3(1.0, 0.6, 1.0)), m, Vector3(0, 0.3, 0))
			var stud := _cyl(0.16, 0.16, 0.18)
			for x in [-0.25, 0.25]:
				for z in [-0.25, 0.25]:
					_part(inner, stud, m, Vector3(x, 0.69, z))
		"fluid":
			var lava := int(d.get("fluid", 1)) == 2
			_part(inner, _box(Vector3(1.0, 0.75, 1.0)), _mat(col, 0.1, 1.0 if lava else 0.78, lava),
					Vector3(0, 0.375, 0))
		"bucket", "source_bucket":
			var m := _mat(col, 0.3)
			_part(inner, _cyl(0.44, 0.33, 0.75), m, Vector3(0, 0.375, 0))
			_part(inner, _cyl(0.39, 0.39, 0.02), _mat(col.darkened(0.6), 0.6), Vector3(0, 0.751, 0))
			var handle := TorusMesh.new()
			handle.inner_radius = 0.4
			handle.outer_radius = 0.45
			_part(inner, handle, m, Vector3(0, 0.75, 0), Basis(Vector3.RIGHT, PI * 0.5))
		"tool":
			var wood := _mat(Color(0.45, 0.3, 0.16), 0.7)
			var tilt := Basis(Vector3.BACK, deg_to_rad(-35.0))
			_part(inner, _box(Vector3(0.1, 1.2, 0.1)), wood, Vector3.ZERO, tilt)
			# A pickaxe's head: a block on the handle, an arm each side bent
			# down to a point.
			var steel := _mat(col, 0.25)
			_part(inner, _box(Vector3(0.24, 0.17, 0.18)), steel, tilt * Vector3(0, 0.55, 0), tilt)
			for side in [-1.0, 1.0]:
				var inn := tilt * Basis(Vector3.BACK, -side * 0.3)
				_part(inner, _box(Vector3(0.28, 0.14, 0.15)), steel, tilt * Vector3(side * 0.23, 0.525, 0), inn)
				var out := tilt * Basis(Vector3.BACK, -side * 0.75)
				_part(inner, _box(Vector3(0.26, 0.1, 0.11)), steel, tilt * Vector3(side * 0.43, 0.41, 0), out)
		"gun":
			# A body, a barrel, a grip, a magazine.
			var m := _mat(col, 0.35)
			var dark := _mat(col.darkened(0.5), 0.5)
			_part(inner, _box(Vector3(0.7, 0.3, 0.2)), m, Vector3(0.0, 0.55, 0))
			_part(inner, _box(Vector3(0.3, 0.12, 0.12)), dark, Vector3(0.48, 0.6, 0))
			_part(inner, _box(Vector3(0.18, 0.4, 0.16)), dark, Vector3(-0.2, 0.28, 0), Basis(Vector3.BACK, 0.25))
			_part(inner, _box(Vector3(0.16, 0.3, 0.14)), m, Vector3(0.12, 0.3, 0))
		"backpack":
			# A pack: body, a lid flap over its top front, a front pocket, two straps.
			var m := _mat(col, 0.7)
			var dark := _mat(col.darkened(0.3), 0.7)
			_part(inner, _box(Vector3(0.7, 0.9, 0.42)), m, Vector3(0, 0.45, 0))
			_part(inner, _box(Vector3(0.74, 0.2, 0.46)), dark, Vector3(0, 0.86, 0.01))
			_part(inner, _box(Vector3(0.46, 0.32, 0.12)), dark, Vector3(0, 0.3, 0.26))
			for x in [-0.2, 0.2]:
				_part(inner, _box(Vector3(0.08, 0.8, 0.06)), dark, Vector3(x, 0.45, -0.24))
		"arrow":
			# A shaft on the diagonal, a steel head, two fletchings.
			var tilt := Basis(Vector3.BACK, deg_to_rad(-45.0))
			_part(inner, _box(Vector3(0.06, 1.0, 0.06)), _mat(col, 0.7), Vector3.ZERO, tilt)
			_part(inner, _box(Vector3(0.14, 0.16, 0.08)), _mat(Color(0.72, 0.74, 0.78), 0.3), tilt * Vector3(0, 0.55, 0), tilt)
			for z in [-0.05, 0.05]:
				_part(inner, _box(Vector3(0.18, 0.2, 0.02)), _mat(Color(0.85, 0.85, 0.82), 0.8), tilt * Vector3(0, -0.42, z), tilt)
		"grenade":
			_part(inner, _cyl(0.36, 0.36, 0.62), _mat(col, 0.5), Vector3(0, 0.31, 0))
			_part(inner, _cyl(0.16, 0.16, 0.16), _mat(Color(0.75, 0.75, 0.78), 0.3), Vector3(0, 0.7, 0))
			_part(inner, _box(Vector3(0.08, 0.45, 0.12)), _mat(Color(0.75, 0.75, 0.78), 0.3), Vector3(0.24, 0.55, 0))
		"station":
			if str(d.get("model", "")) == "sprinkler":
				# A pipe up from a base, a spinning head with four arms.
				var m := _mat(col, 0.3)
				_part(inner, _cyl(0.3, 0.36, 0.16), m, Vector3(0, 0.08, 0))
				_part(inner, _cyl(0.06, 0.06, 0.8), m, Vector3(0, 0.55, 0))
				_part(inner, _cyl(0.14, 0.14, 0.12), m, Vector3(0, 0.98, 0))
				for i in 4:
					var a := TAU * float(i) / 4.0
					_part(inner, _box(Vector3(0.5, 0.05, 0.06)), m, Vector3(cos(a) * 0.26, 1.0, sin(a) * 0.26),
							Basis(Vector3.UP, -a))
				_part(inner, _cyl(0.05, 0.05, 0.05), _mat(Color(0.4, 0.65, 0.95), 0.1, 0.8), Vector3(0, 1.06, 0))
			elif str(d.get("model", "")) == "scarecrow":
				# A pole, a cross bar with a shirt on it, a straw head and hat.
				var wood := _mat(Color(0.45, 0.3, 0.16), 0.7)
				_part(inner, _box(Vector3(0.1, 1.4, 0.1)), wood, Vector3(0, 0.7, 0))
				_part(inner, _box(Vector3(1.0, 0.1, 0.1)), wood, Vector3(0, 1.05, 0))
				_part(inner, _box(Vector3(0.5, 0.45, 0.22)), _mat(Color(0.55, 0.25, 0.2), 0.8), Vector3(0, 0.9, 0))
				_part(inner, _box(Vector3(0.3, 0.3, 0.3)), _mat(col, 0.8), Vector3(0, 1.32, 0))
				_part(inner, _cyl(0.3, 0.3, 0.05), _mat(col.darkened(0.3), 0.8), Vector3(0, 1.49, 0))
			elif str(d.get("model", "")) == "auto_farmer":
				# A little brick robot (HandoffFarming.md 7.3): tracks, a body, a
				# head with a visor and an antenna, one arm holding a hoe.
				var m := _mat(col, 0.4)
				var dark := _mat(col.darkened(0.55), 0.6)
				var steel := _mat(Color(0.66, 0.68, 0.72), 0.3)
				for x in [-0.3, 0.3]:
					_part(inner, _box(Vector3(0.22, 0.2, 0.8)), dark, Vector3(x, 0.1, 0))
				_part(inner, _box(Vector3(0.7, 0.5, 0.55)), m, Vector3(0, 0.45, 0))
				_part(inner, _box(Vector3(0.4, 0.3, 0.4)), m, Vector3(0, 0.85, 0))
				_part(inner, _box(Vector3(0.32, 0.1, 0.04)), _mat(Color(0.35, 0.85, 1.0), 0.1, 1.0, true),
						Vector3(0, 0.88, 0.21))
				_part(inner, _cyl(0.02, 0.02, 0.22), steel, Vector3(0.1, 1.11, 0))
				_part(inner, _cyl(0.05, 0.05, 0.05), _mat(Color(1.0, 0.35, 0.2), 0.2, 1.0, true), Vector3(0.1, 1.24, 0))
				_part(inner, _box(Vector3(0.1, 0.4, 0.1)), steel, Vector3(0.42, 0.5, 0.1), Basis(Vector3.RIGHT, -0.5))
				_part(inner, _box(Vector3(0.05, 0.7, 0.05)), _mat(Color(0.45, 0.3, 0.16), 0.7), Vector3(0.45, 0.45, 0.36))
				_part(inner, _box(Vector3(0.2, 0.05, 0.14)), steel, Vector3(0.45, 0.1, 0.42))
			elif str(d.get("model", "")) == "bin":
				# A slatted wooden box, open at the top, dark compost in it.
				var m := _mat(col, 0.8)
				for i in 4:
					_part(inner, _box(Vector3(1.0, 0.16, 1.0)), m, Vector3(0, 0.1 + i * 0.22, 0))
				_part(inner, _box(Vector3(0.86, 0.04, 0.86)), _mat(Color(0.22, 0.15, 0.1), 0.9), Vector3(0, 0.84, 0))
			elif str(d.get("model", "")) == "furnace":
				# A stone box, a dark mouth with a glow in it, a chimney.
				_part(inner, _box(Vector3(1.0, 0.9, 0.8)), _mat(col, 0.8), Vector3(0, 0.45, 0))
				_part(inner, _box(Vector3(0.5, 0.32, 0.04)), _mat(Color(1.0, 0.45, 0.1), 0.3, 1.0, true),
						Vector3(0, 0.3, 0.41))
				_part(inner, _box(Vector3(0.22, 0.3, 0.22)), _mat(col.darkened(0.3), 0.8), Vector3(0.3, 1.05, -0.2))
			else:
				# A table: a thick top, four legs, a tool on it.
				var m := _mat(col, 0.7)
				_part(inner, _box(Vector3(1.0, 0.16, 0.7)), m, Vector3(0, 0.72, 0))
				for x in [-0.42, 0.42]:
					for z in [-0.27, 0.27]:
						_part(inner, _box(Vector3(0.1, 0.64, 0.1)), m, Vector3(x, 0.32, z))
				_part(inner, _box(Vector3(0.4, 0.06, 0.12)), _mat(Color(0.7, 0.72, 0.76), 0.3), Vector3(0.1, 0.83, 0))
		"hoe":
			# A handle and a flat blade at right angles to it (Docs/MineFarming.md).
			var wood := _mat(Color(0.45, 0.3, 0.16), 0.7)
			var tilt := Basis(Vector3.BACK, deg_to_rad(-35.0))
			_part(inner, _box(Vector3(0.1, 1.2, 0.1)), wood, Vector3.ZERO, tilt)
			_part(inner, _box(Vector3(0.42, 0.08, 0.3)), _mat(col, 0.25), tilt * Vector3(-0.17, 0.58, 0), tilt)
		"scythe":
			# A long handle, a grip, and a long blade off its top.
			var wood := _mat(Color(0.45, 0.3, 0.16), 0.7)
			var tilt := Basis(Vector3.BACK, deg_to_rad(-20.0))
			_part(inner, _box(Vector3(0.08, 1.3, 0.08)), wood, Vector3.ZERO, tilt)
			_part(inner, _box(Vector3(0.22, 0.06, 0.06)), wood, tilt * Vector3(0.08, 0.05, 0), tilt)
			_part(inner, _box(Vector3(0.75, 0.06, 0.12)), _mat(col, 0.2),
					tilt * Vector3(-0.36, 0.62, 0), tilt * Basis(Vector3.BACK, deg_to_rad(-12.0)))
		"can":
			# A can, a spout up and out of its side, a handle over it.
			var m := _mat(col, 0.35)
			_part(inner, _cyl(0.32, 0.36, 0.6), m, Vector3(0, 0.3, 0))
			_part(inner, _cyl(0.05, 0.07, 0.6), m, Vector3(0.42, 0.42, 0), Basis(Vector3.BACK, deg_to_rad(-55.0)))
			_part(inner, _box(Vector3(0.08, 0.08, 0.5)), m, Vector3(-0.1, 0.72, 0), Basis(Vector3.UP, PI * 0.5))
		"collector":
			# A wooden bin with a metal hopper on top and a little scoop arm
			# (Docs/MineFarming.md 21).
			_part(inner, _box(Vector3(1.0, 0.55, 0.8)), _mat(col, 0.6), Vector3(0, 0.28, 0))
			_part(inner, _cyl(0.3, 0.42, 0.3, 4), _mat(Color(0.62, 0.64, 0.68), 0.3), Vector3(0, 0.7, 0),
					Basis(Vector3.UP, PI * 0.25))
			_part(inner, _box(Vector3(0.08, 0.5, 0.08)), _mat(Color(0.62, 0.64, 0.68), 0.3), Vector3(0.42, 0.8, 0),
					Basis(Vector3.BACK, deg_to_rad(-30.0)))
		"sapling":
			# A short trunk and a leafy block on it (Docs/MineFarming.md 17).
			_part(inner, _cyl(0.1, 0.12, 0.6), _mat(Color(0.45, 0.3, 0.16), 0.7), Vector3(0, 0.3, 0))
			_part(inner, _box(Vector3(0.6, 0.45, 0.6)), _mat(col, 0.6), Vector3(0, 0.75, 0))
			_part(inner, _box(Vector3(0.36, 0.2, 0.36)), _mat(col.lightened(0.1), 0.6), Vector3(0, 1.05, 0))
			if d.has("fruit"):
				# A fruit tree's: its fruit on the leaves (its leaves are a wood tree's).
				var ripe := _mat(Color.html(str(d.fruit)), 0.35)
				for at: Vector3 in [Vector3(0.3, 0.82, 0.12), Vector3(-0.12, 0.66, 0.3), Vector3(0.14, 0.92, 0.3),
						Vector3(-0.3, 0.8, -0.1), Vector3(0.1, 0.7, -0.3)]:
					_part(inner, _box(Vector3.ONE * 0.15), ripe, at)
		"seed", "fertiliser":
			# A little heap of seeds (or compost).
			var m := _mat(col, 0.5)
			for i in 7:
				var a := TAU * float(i) / 7.0
				var r := 0.0 if i == 0 else 0.3
				_part(inner, _cyl(0.12, 0.12, 0.16, 10), m, Vector3(cos(a) * r, 0.08 + (0.14 if i == 0 else 0.0), sin(a) * r))
		"chest":
			_part(inner, _box(Vector3(1.0, 0.6, 0.72)), _mat(col, 0.6), Vector3(0, 0.3, 0))
			_part(inner, _box(Vector3(1.04, 0.24, 0.76)), _mat(col.darkened(0.25), 0.6), Vector3(0, 0.72, 0))
			_part(inner, _box(Vector3(0.14, 0.18, 0.06)), _mat(Color(0.95, 0.78, 0.3), 0.2),
					Vector3(0, 0.6, 0.39))
			if bool(d.get("locked", false)):
				# A padlock and iron bands (Docs/MinePuzzles.md 3).
				for x in [-0.32, 0.32]:
					_part(inner, _box(Vector3(0.1, 0.86, 0.78)), _mat(Color(0.3, 0.3, 0.32), 0.4), Vector3(x, 0.43, 0))
				_part(inner, _box(Vector3(0.26, 0.24, 0.1)), _mat(Color(0.45, 0.45, 0.48), 0.3), Vector3(0, 0.42, 0.42))
		"wire":
			# A smooth grey tile with a cable along it (Docs/MineWiring.md 3.3).
			_part(inner, _box(Vector3(1.0, 0.3, 1.0)), _mat(Color(0.24, 0.25, 0.27), 0.5), Vector3(0, 0.15, 0))
			_part(inner, _box(Vector3(1.0, 0.12, 0.26)), _mat(col, 0.35), Vector3(0, 0.36, 0))
			_part(inner, _box(Vector3(0.26, 0.12, 0.5)), _mat(col, 0.35), Vector3(0, 0.36, 0.25))
		"cart":
			# An open iron box on four wheels.
			var iron := _mat(col, 0.4)
			_part(inner, _box(Vector3(1.0, 0.1, 0.8)), iron, Vector3(0, 0.2, 0))
			for z in [-0.38, 0.38]:
				_part(inner, _box(Vector3(1.0, 0.5, 0.06)), iron, Vector3(0, 0.45, z))
			for x in [-0.47, 0.47]:
				_part(inner, _box(Vector3(0.06, 0.5, 0.8)), iron, Vector3(x, 0.45, 0))
				for z in [-0.3, 0.3]:
					_part(inner, _cyl(0.12, 0.12, 0.06), _mat(Color(0.12, 0.12, 0.13), 0.7), Vector3(x * 0.6, 0.1, z), Basis(Vector3.RIGHT, PI * 0.5))
		"boat" when str(d.get("boat", "")) == "small":
			# A short open hull with two benches.
			var side := _mat(col, 0.6)
			var wood := _mat(Color(0.8, 0.68, 0.45), 0.7)
			_part(inner, _box(Vector3(0.6, 0.1, 0.44)), side, Vector3(-0.1, 0.05, 0))
			_part(inner, _box(Vector3(0.34, 0.3, 0.34)), side, Vector3(0.24, 0.15, 0), Basis(Vector3.UP, PI * 0.25))
			for z in [-0.23, 0.23]:
				_part(inner, _box(Vector3(0.64, 0.3, 0.06)), side, Vector3(-0.1, 0.15, z))
			_part(inner, _box(Vector3(0.06, 0.3, 0.44)), side, Vector3(-0.4, 0.15, 0))
			for x in [-0.28, 0.06]:
				_part(inner, _box(Vector3(0.12, 0.05, 0.42)), wood, Vector3(x, 0.25, 0))
		"boat":
			# A hull with a pointed bow, its deck and a bulwark.
			var hull := _mat(col, 0.6)
			_part(inner, _box(Vector3(0.9, 0.26, 0.5)), hull, Vector3(-0.1, 0.13, 0))
			_part(inner, _box(Vector3(0.36, 0.26, 0.36)), hull, Vector3(0.35, 0.13, 0), Basis(Vector3.UP, PI * 0.25))
			_part(inner, _box(Vector3(0.84, 0.05, 0.42)), _mat(Color(0.8, 0.68, 0.45), 0.7), Vector3(-0.1, 0.28, 0))
			for z in [-0.23, 0.23]:
				_part(inner, _box(Vector3(0.9, 0.12, 0.05)), _mat(Color(0.92, 0.9, 0.85), 0.6), Vector3(-0.1, 0.32, z))
		"bow":
			# A bent stave and its string.
			var wood := _mat(col, 0.7)
			for i in 5:
				var t := (i - 2) / 2.0
				_part(inner, _box(Vector3(0.1, 0.24, 0.1)), wood, Vector3(-0.18 * (1.0 - t * t), t * 0.45, 0),
						Basis(Vector3.BACK, -t * 0.6))
			_part(inner, _box(Vector3(0.02, 0.92, 0.02)), _mat(Color(0.9, 0.88, 0.8), 0.6), Vector3(0.0, 0.0, 0))
		"key":
			# A ring, a shaft and two teeth, in the key's colour.
			var metal := _mat(col, 0.3)
			_part(inner, _box(Vector3(0.36, 0.36, 0.08)), metal, Vector3(-0.32, 0.0, 0))
			_part(inner, _box(Vector3(0.18, 0.18, 0.1)), _mat(Color(0.05, 0.05, 0.05), 0.8), Vector3(-0.32, 0.0, 0))
			_part(inner, _box(Vector3(0.62, 0.1, 0.08)), metal, Vector3(0.15, 0.0, 0))
			_part(inner, _box(Vector3(0.08, 0.18, 0.08)), metal, Vector3(0.36, -0.12, 0))
			_part(inner, _box(Vector3(0.08, 0.14, 0.08)), metal, Vector3(0.22, -0.1, 0))
		"wrench":
			var steel := _mat(col, 0.25)
			var tilt := Basis(Vector3.BACK, deg_to_rad(-40.0))
			_part(inner, _box(Vector3(0.14, 1.0, 0.08)), steel, Vector3.ZERO, tilt)
			_part(inner, _box(Vector3(0.36, 0.14, 0.1)), steel, tilt * Vector3(-0.08, 0.55, 0), tilt)
			_part(inner, _box(Vector3(0.1, 0.22, 0.1)), steel, tilt * Vector3(-0.22, 0.66, 0), tilt)
		"device":
			var dm := str(d.get("model", ""))
			if dm == "dispenser" or dm == "dropper":
				# A stone block, its mouth at the front (+x): round or square.
				_part(inner, _box(Vector3(0.9, 0.9, 0.9)), _mat(col, 0.65), Vector3(0, 0.45, 0))
				var dark := _mat(Color(0.06, 0.06, 0.07), 0.8)
				if dm == "dispenser":
					_part(inner, _cyl(0.24, 0.24, 0.06), _mat(Color(0.25, 0.25, 0.27), 0.4), Vector3(0.46, 0.45, 0),
							Basis(Vector3.BACK, PI * 0.5))
					_part(inner, _cyl(0.15, 0.15, 0.08), dark, Vector3(0.47, 0.45, 0), Basis(Vector3.BACK, PI * 0.5))
				else:
					_part(inner, _box(Vector3(0.06, 0.45, 0.5)), _mat(Color(0.25, 0.25, 0.27), 0.4), Vector3(0.46, 0.45, 0))
					_part(inner, _box(Vector3(0.08, 0.28, 0.3)), dark, Vector3(0.47, 0.45, 0))
			elif dm == "keyhole" or dm == "detector":
				# A keyhole: a ring on top, a dark slot; a detector: a lens on its front.
				_part(inner, _box(Vector3(0.9, 0.9, 0.9)), _mat(col, 0.6), Vector3(0, 0.45, 0))
				if dm == "keyhole":
					_part(inner, _box(Vector3(0.94, 0.14, 0.94)), _mat(Color(0.72, 0.13, 0.13), 0.4), Vector3(0, 0.68, 0))
					_part(inner, _box(Vector3(0.04, 0.3, 0.12)), _mat(Color(0.05, 0.05, 0.05), 0.8), Vector3(0.46, 0.36, 0))
				else:
					_part(inner, _box(Vector3(0.05, 0.42, 0.55)), _mat(Color(0.35, 0.8, 0.9), 0.3), Vector3(0.47, 0.45, 0))
			elif dm == "blade":
				# A dark brick, a long steel blade over it.
				_part(inner, _box(Vector3(0.7, 0.7, 0.7)), _mat(col, 0.6), Vector3(0, 0.35, 0))
				_part(inner, _box(Vector3(1.4, 0.06, 0.24)), _mat(Color(0.8, 0.82, 0.86), 0.2), Vector3(0.5, 0.8, 0))
			elif dm == "weight" or dm == "sound":
				if dm == "weight":
					_part(inner, _box(Vector3(1.0, 0.2, 1.0)), _mat(Color(0.35, 0.36, 0.38), 0.6), Vector3(0, 0.1, 0))
					_part(inner, _box(Vector3(0.86, 0.16, 0.86)), _mat(col, 0.35), Vector3(0, 0.28, 0))
				else:
					_part(inner, _box(Vector3(0.8, 0.8, 0.8)), _mat(Color(0.38, 0.36, 0.42), 0.6), Vector3(0, 0.4, 0))
					_part(inner, _cyl(0.36, 0.1, 0.4), _mat(col, 0.4), Vector3(0, 1.0, 0))
			elif dm == "laser" or dm == "mirror" or dm == "lreceiver":
				if dm == "mirror":
					_part(inner, _box(Vector3(0.9, 0.2, 0.9)), _mat(Color(0.3, 0.3, 0.32), 0.6), Vector3(0, 0.1, 0))
					_part(inner, _box(Vector3(1.2, 0.7, 0.05)), _mat(col, 0.05), Vector3(0, 0.55, 0), Basis(Vector3.UP, -PI * 0.25))
				else:
					_part(inner, _box(Vector3(0.9, 0.9, 0.9)), _mat(Color(0.25, 0.26, 0.3), 0.5), Vector3(0, 0.45, 0))
					_part(inner, _box(Vector3(0.08, 0.2, 0.3) if dm == "laser" else Vector3(0.94, 0.24, 0.94)), _mat(Color(1.0, 0.2, 0.15), 0.2), Vector3(0.46 if dm == "laser" else 0.0, 0.45, 0))
			elif dm == "float":
				_part(inner, _box(Vector3(0.9, 0.9, 0.9)), _mat(col, 0.5), Vector3(0, 0.45, 0))
				_part(inner, _box(Vector3(0.94, 0.16, 0.94)), _mat(Color(0.95, 0.95, 0.92), 0.5), Vector3(0, 0.5, 0))
			elif dm == "smoke":
				_part(inner, _box(Vector3(0.9, 0.9, 0.9)), _mat(col, 0.7), Vector3(0, 0.45, 0))
				for i in 3:
					_part(inner, _box(Vector3(0.04, 0.08, 0.66)), _mat(Color(0.12, 0.12, 0.12), 0.8), Vector3(0.46, 0.25 + i * 0.22, 0))
			elif dm == "boulder":
				_part(inner, _cyl(0.5, 0.5, 0.9), _mat(col, 0.85), Vector3(0, 0.45, 0))
				_part(inner, _cyl(0.32, 0.5, 0.12), _mat(col.lightened(0.1), 0.85), Vector3(0, 0.96, 0))
			elif dm == "glue" or dm == "ice":
				_part(inner, _box(Vector3(1.0, 0.25, 1.0)), _mat(col, 0.85 if dm == "glue" else 0.05), Vector3(0, 0.125, 0))
			elif dm == "pipepiece":
				_part(inner, _box(Vector3(1.0, 0.2, 1.0)), _mat(Color(0.35, 0.36, 0.38), 0.6), Vector3(0, 0.1, 0))
				_part(inner, _box(Vector3(1.0, 0.35, 0.35)), _mat(col, 0.35), Vector3(0, 0.4, 0))
				_part(inner, _box(Vector3(0.35, 0.36, 0.5)), _mat(col, 0.35), Vector3(0, 0.4, 0.25))
			elif dm == "portal" or dm == "tpad":
				if dm == "portal":
					for z in [-0.4, 0.4]:
						_part(inner, _box(Vector3(0.25, 1.0, 0.2)), _mat(Color(0.28, 0.26, 0.32), 0.6), Vector3(0, 0.5, z))
					_part(inner, _box(Vector3(0.25, 0.15, 1.0)), _mat(Color(0.28, 0.26, 0.32), 0.6), Vector3(0, 1.0, 0))
					_part(inner, _box(Vector3(0.05, 0.85, 0.6)), _mat(col, 0.3), Vector3(0, 0.47, 0))
				else:
					_part(inner, _box(Vector3(1.0, 0.2, 1.0)), _mat(Color(0.28, 0.26, 0.32), 0.6), Vector3(0, 0.1, 0))
					_part(inner, _box(Vector3(0.7, 0.06, 0.7)), _mat(col, 0.3), Vector3(0, 0.23, 0))
			elif dm == "rail":
				for x in [-0.33, 0.0, 0.33]:
					_part(inner, _box(Vector3(0.18, 0.12, 0.95)), _mat(Color(0.45, 0.32, 0.2), 0.8), Vector3(x, 0.06, 0))
				for z in [-0.28, 0.28]:
					_part(inner, _box(Vector3(1.0, 0.1, 0.08)), _mat(col, 0.3), Vector3(0, 0.17, z))
			elif dm == "falsewall":
				# A grey brick with a faint outline drawn round it.
				_part(inner, _box(Vector3(0.9, 0.9, 0.9)), _mat(col, 0.8, 0.6), Vector3(0, 0.45, 0))
				_part(inner, _box(Vector3(0.94, 0.06, 0.94)), _mat(Color(0.95, 0.85, 0.4), 0.4), Vector3(0, 0.9, 0))
			elif dm == "charge":
				# A red brick, two dark bands, a yellow cap.
				_part(inner, _box(Vector3(0.7, 0.95, 0.7)), _mat(col, 0.7), Vector3(0, 0.475, 0))
				for y in [0.22, 0.72]:
					_part(inner, _box(Vector3(0.74, 0.1, 0.74)), _mat(Color(0.12, 0.11, 0.1), 0.8), Vector3(0, y, 0))
				_part(inner, _box(Vector3(0.2, 0.14, 0.2)), _mat(Color(0.95, 0.8, 0.3), 0.4), Vector3(0, 1.02, 0))
			elif dm == "spikes" or dm == "crumble" or dm == "spring":
				# A thin tile: spikes on it, a crack across it, or a green pad.
				_part(inner, _box(Vector3(1.0, 0.25, 1.0)), _mat(col, 0.6), Vector3(0, 0.125, 0))
				if dm == "spikes":
					for ix in 3:
						for iz in 3:
							_part(inner, _cyl(0.0, 0.1, 0.5, 4), _mat(Color(0.8, 0.8, 0.84), 0.25),
									Vector3((ix - 1) * 0.3, 0.5, (iz - 1) * 0.3))
				elif dm == "crumble":
					_part(inner, _box(Vector3(0.9, 0.04, 0.08)), _mat(Color(0.12, 0.1, 0.08), 0.9), Vector3(0, 0.27, 0),
							Basis(Vector3.UP, 0.6))
				else:
					_part(inner, _box(Vector3(0.8, 0.2, 0.8)), _mat(Color(0.25, 0.65, 0.3), 0.5), Vector3(0, 0.35, 0))
			elif dm == "placer" or dm == "breaker":
				# A block facing +x: a placer's mouth with a brick half out of it,
				# a breaker's steel bit.
				_part(inner, _box(Vector3(0.9, 0.9, 0.9)), _mat(col, 0.6), Vector3(0, 0.45, 0))
				if dm == "placer":
					_part(inner, _box(Vector3(0.04, 0.6, 0.66)), _mat(Color(0.06, 0.06, 0.07), 0.8), Vector3(0.46, 0.45, 0))
					_part(inner, _box(Vector3(0.18, 0.46, 0.52)), _mat(Color(0.85, 0.62, 0.2), 0.5), Vector3(0.5, 0.45, 0))
				else:
					_part(inner, _cyl(0.0, 0.28, 0.4), _mat(Color(0.7, 0.72, 0.76), 0.25), Vector3(0.64, 0.45, 0),
							Basis(Vector3.BACK, -PI * 0.5))
			elif dm == "release":
				# A yellow brick with a stud, a dark band and its copper stripe.
				_part(inner, _box(Vector3(0.6, 0.9, 0.6)), _mat(col, 0.5), Vector3(0, 0.45, 0))
				_part(inner, _cyl(0.18, 0.18, 0.15), _mat(col, 0.5), Vector3(0, 0.97, 0))
				_part(inner, _box(Vector3(0.63, 0.22, 0.63)), _mat(Color(0.1, 0.1, 0.11), 0.6), Vector3(0, 0.45, 0))
				_part(inner, _box(Vector3(0.65, 0.06, 0.65)), _mat(Color(1.0, 0.4, 0.15), 0.4, 1.0, true), Vector3(0, 0.45, 0))
			elif dm == "motion" or dm == "fluidsense":
				# A block with a lens (motion) or a window (fluid) on its front (+x).
				_part(inner, _box(Vector3(0.8, 0.8, 0.8)), _mat(col, 0.6), Vector3(0, 0.4, 0))
				if dm == "motion":
					_part(inner, _cyl(0.22, 0.22, 0.04), _mat(Color(0.05, 0.05, 0.06), 0.15), Vector3(0.41, 0.45, 0),
							Basis(Vector3.BACK, PI * 0.5))
					_part(inner, _box(Vector3(0.04, 0.1, 0.1)), _mat(Color(0.95, 0.15, 0.1), 0.2, 1.0, true), Vector3(0.43, 0.45, 0))
				else:
					_part(inner, _box(Vector3(0.04, 0.3, 0.5)), _mat(Color(0.2, 0.5, 1.0), 0.2, 1.0, true), Vector3(0.41, 0.3, 0))
			elif dm == "lightsense":
				_part(inner, _box(Vector3(1.0, 0.22, 1.0)), _mat(Color(0.22, 0.2, 0.18), 0.6), Vector3(0, 0.11, 0))
				_part(inner, _box(Vector3(0.8, 0.06, 0.8)), _mat(col, 0.2, 1.0, true), Vector3(0, 0.25, 0))
			elif dm == "alarm":
				_part(inner, _box(Vector3(0.9, 0.5, 0.9)), _mat(Color(0.2, 0.2, 0.22), 0.6), Vector3(0, 0.25, 0))
				_part(inner, _cyl(0.3, 0.36, 0.45), _mat(col, 0.25, 1.0, true), Vector3(0, 0.72, 0))
			elif dm == "lamp":
				_part(inner, _box(Vector3(0.6, 0.85, 0.6)), _mat(col, 0.2, 1.0, true), Vector3(0, 0.425, 0))
				_part(inner, _cyl(0.18, 0.18, 0.12), _mat(col, 0.2, 1.0, true), Vector3(0, 0.91, 0))
			elif dm == "gate":
				# A slab, a coloured brick, a white arrow at the front.
				_part(inner, _box(Vector3(1.0, 0.3, 1.0)), _mat(Color(0.5, 0.5, 0.52), 0.6), Vector3(0, 0.15, 0))
				_part(inner, _box(Vector3(0.8, 0.5, 0.8)), _mat(col, 0.45), Vector3(0, 0.55, 0))
				_part(inner, _box(Vector3(0.16, 0.3, 0.36)), _mat(Color(0.95, 0.95, 0.9), 0.4), Vector3(0.48, 0.5, 0))
			elif dm == "door":
				_part(inner, _box(Vector3(0.6, 1.2, 0.12)), _mat(col, 0.7), Vector3(0, 0.6, 0))
				_part(inner, _box(Vector3(0.4, 0.3, 0.14)), _mat(Color(0.75, 0.88, 0.95), 0.1), Vector3(0, 0.85, 0))
				_part(inner, _box(Vector3(0.08, 0.06, 0.2)), _mat(Color(0.8, 0.75, 0.4), 0.3), Vector3(0.2, 0.55, 0))
			elif dm == "trapdoor":
				_part(inner, _box(Vector3(1.0, 0.16, 1.0)), _mat(col, 0.7), Vector3(0, 0.08, 0))
				for z in [-0.25, 0.25]:
					_part(inner, _box(Vector3(0.95, 0.18, 0.08)), _mat(col.darkened(0.3), 0.7), Vector3(0, 0.09, z))
			elif dm == "observer":
				_part(inner, _box(Vector3(0.8, 0.8, 0.8)), _mat(col, 0.6), Vector3(0, 0.4, 0))
				_part(inner, _box(Vector3(0.04, 0.4, 0.55)), _mat(Color(0.1, 0.1, 0.12), 0.4), Vector3(0.41, 0.42, 0))
				for z in [-0.13, 0.13]:
					_part(inner, _box(Vector3(0.05, 0.1, 0.1)), _mat(Color(0.9, 0.9, 0.85), 0.3), Vector3(0.44, 0.5, z))
			elif dm == "gatetile":
				_part(inner, _box(Vector3(0.6, 0.9, 0.6)), _mat(col, 0.5), Vector3(0, 0.45, 0))
				_part(inner, _cyl(0.18, 0.18, 0.15), _mat(col, 0.5), Vector3(0, 0.97, 0))
				_part(inner, _box(Vector3(0.62, 0.9, 0.08)), _mat(col.lightened(0.4), 0.3, 0.5), Vector3(0, 0.45, 0.33))
			elif dm == "display":
				_part(inner, _box(Vector3(0.35, 0.8, 1.0)), _mat(Color(0.12, 0.13, 0.15), 0.5), Vector3(0, 0.4, 0))
				_part(inner, _box(Vector3(0.04, 0.4, 0.14)), _mat(col, 0.3, 1.0, true), Vector3(0.18, 0.4, -0.12))
				_part(inner, _box(Vector3(0.04, 0.4, 0.14)), _mat(col, 0.3, 1.0, true), Vector3(0.18, 0.4, 0.12))
			elif dm == "solve":
				# A gold brick, a dark band, a lit seal on top (Docs/MinePuzzles.md 2.2).
				_part(inner, _box(Vector3(1.0, 0.7, 1.0)), _mat(col, 0.3), Vector3(0, 0.35, 0))
				_part(inner, _box(Vector3(1.02, 0.14, 1.02)), _mat(Color(0.15, 0.12, 0.08), 0.6), Vector3(0, 0.27, 0))
				_part(inner, _box(Vector3(0.4, 0.1, 0.4)), _mat(Color(1.0, 0.85, 0.4), 0.2, 1.0, true), Vector3(0, 0.75, 0))
			elif dm == "trapstone":
				# A dark 2x2 stone, a red warning mark on top (Docs/MineWiring.md 46).
				_part(inner, _box(Vector3(1.0, 0.7, 1.0)), _mat(col, 0.8), Vector3(0, 0.35, 0))
				_part(inner, _box(Vector3(0.5, 0.08, 0.5)), _mat(Color(0.72, 0.14, 0.1), 0.5), Vector3(0, 0.74, 0))
			elif dm == "slide":
				# A long brick lying flat (the item's colour), a pale arrow on top (+x).
				_part(inner, _box(Vector3(1.1, 0.4, 0.55)), _mat(col, 0.6), Vector3(0, 0.2, 0))
				_part(inner, _box(Vector3(0.5, 0.06, 0.1)), _mat(Color(0.95, 0.93, 0.86), 0.5), Vector3(-0.05, 0.43, 0))
				_part(inner, _cyl(0.16, 0.16, 0.06, 3), _mat(Color(0.95, 0.93, 0.86), 0.5), Vector3(0.28, 0.43, 0),
						Basis(Vector3.UP, PI * 0.5))
			elif dm == "jug":
				_part(inner, _cyl(0.3, 0.42, 0.7), _mat(col, 0.7), Vector3(0, 0.35, 0))
				_part(inner, _cyl(0.22, 0.26, 0.2), _mat(col.darkened(0.2), 0.7), Vector3(0, 0.8, 0))
			elif dm == "note":
				_part(inner, _box(Vector3(0.85, 0.7, 0.85)), _mat(col, 0.6), Vector3(0, 0.35, 0))
				_part(inner, _box(Vector3(0.6, 0.12, 0.6)), _mat(Color(0.95, 0.85, 0.5), 0.3, 1.0, true), Vector3(0, 0.76, 0))
			elif dm == "statue":
				# A plinth and a knight's figure.
				_part(inner, _box(Vector3(0.9, 0.2, 0.9)), _mat(col.darkened(0.3), 0.8), Vector3(0, 0.1, 0))
				_part(inner, _box(Vector3(0.45, 0.6, 0.45)), _mat(col, 0.6), Vector3(0, 0.5, 0))
				_part(inner, _box(Vector3(0.5, 0.3, 0.3)), _mat(col, 0.6), Vector3(0.12, 0.92, 0), Basis(Vector3.BACK, -0.5))
			elif dm == "resetlever":
				# A stone post, a handle leaning back, a red knob.
				_part(inner, _box(Vector3(0.45, 0.7, 0.45)), _mat(Color(0.62, 0.58, 0.5), 0.75), Vector3(0, 0.35, 0))
				_part(inner, _box(Vector3(0.08, 0.6, 0.08)), _mat(Color(0.3, 0.3, 0.32), 0.5), Vector3(-0.12, 0.95, 0),
						Basis(Vector3.BACK, 0.5))
				_part(inner, _box(Vector3(0.2, 0.2, 0.2)), _mat(col, 0.4), Vector3(-0.27, 1.22, 0))
			elif dm == "block":
				# A stone block, a dark band, four studs.
				_part(inner, _box(Vector3(0.9, 0.9, 0.9)), _mat(col, 0.8), Vector3(0, 0.45, 0))
				_part(inner, _box(Vector3(0.92, 0.14, 0.92)), _mat(col.darkened(0.35), 0.8), Vector3(0, 0.3, 0))
				for sx in [-0.22, 0.22]:
					for sz in [-0.22, 0.22]:
						_part(inner, _cyl(0.13, 0.13, 0.12), _mat(col, 0.8), Vector3(sx, 0.96, sz))
			elif dm == "pplate":
				# A stone slab, a lit clear top.
				_part(inner, _box(Vector3(1.0, 0.2, 1.0)), _mat(col, 0.75), Vector3(0, 0.1, 0))
				_part(inner, _box(Vector3(0.8, 0.1, 0.8)), _mat(Color(1.0, 0.82, 0.45), 0.2, 1.0, true), Vector3(0, 0.24, 0))
			elif dm == "dial":
				# A stone block, a red circle on top, a number face at the front (+x).
				_part(inner, _box(Vector3(0.8, 0.8, 0.8)), _mat(col, 0.7), Vector3(0, 0.4, 0))
				_part(inner, _cyl(0.22, 0.22, 0.08), _mat(Color(0.78, 0.14, 0.12), 0.4), Vector3(0, 0.84, 0))
				_part(inner, _box(Vector3(0.04, 0.36, 0.2)), _mat(Color(0.98, 0.95, 0.85), 0.4), Vector3(0.41, 0.42, 0))
			elif dm == "clue":
				# A tall stone tablet, lines cut into its face (+x).
				_part(inner, _box(Vector3(0.3, 1.0, 0.8)), _mat(col, 0.8), Vector3(0, 0.5, 0))
				for y in [0.35, 0.55, 0.75]:
					_part(inner, _box(Vector3(0.04, 0.05, 0.56)), _mat(Color(0.95, 0.92, 0.8), 0.5), Vector3(0.16, y, 0))
			elif dm == "link":
				# A brick (the item's colour), two round antennas, red and blue.
				_part(inner, _box(Vector3(0.8, 0.8, 0.8)), _mat(col, 0.5), Vector3(0, 0.4, 0))
				_part(inner, _cyl(0.1, 0.1, 0.45), _mat(Color(0.72, 0.13, 0.13), 0.4), Vector3(-0.17, 1.02, 0))
				_part(inner, _cyl(0.1, 0.1, 0.3), _mat(Color(0.13, 0.35, 0.68), 0.4), Vector3(0.17, 0.95, 0))
			elif dm == "piston":
				# A grey body, the head plate (the item's colour) at the front.
				_part(inner, _box(Vector3(0.65, 0.9, 0.9)), _mat(Color(0.33, 0.34, 0.37), 0.6), Vector3(-0.17, 0.45, 0))
				_part(inner, _box(Vector3(0.22, 0.95, 0.95)), _mat(col, 0.55), Vector3(0.3, 0.45, 0))
			elif dm == "button":
				_part(inner, _box(Vector3(0.9, 0.4, 0.9)), _mat(Color(0.5, 0.5, 0.52), 0.6), Vector3(0, 0.2, 0))
				_part(inner, _box(Vector3(0.5, 0.2, 0.5)), _mat(col, 0.35), Vector3(0, 0.5, 0))
			elif dm == "pressure":
				_part(inner, _box(Vector3(1.0, 0.18, 1.0)), _mat(col, 0.55), Vector3(0, 0.09, 0))
				_part(inner, _box(Vector3(0.6, 0.06, 0.6)), _mat(col.darkened(0.2), 0.55), Vector3(0, 0.2, 0))
			elif dm == "trip":
				_part(inner, _box(Vector3(0.12, 0.9, 0.12)), _mat(col, 0.7), Vector3(0, 0.45, 0))
				_part(inner, _box(Vector3(0.4, 0.08, 0.08)), _mat(Color(0.7, 0.7, 0.72), 0.3), Vector3(0.2, 0.8, 0))
				_part(inner, _box(Vector3(0.7, 0.02, 0.02)), _mat(Color(0.9, 0.88, 0.8), 0.6), Vector3(0.6, 0.8, 0))
			else:
				# A lever: a stone plate, a stick leaning, a red knob.
				_part(inner, _box(Vector3(0.8, 0.25, 0.8)), _mat(col, 0.6), Vector3(0, 0.125, 0))
				var lean := Basis(Vector3.BACK, deg_to_rad(-30.0))
				_part(inner, _box(Vector3(0.12, 0.7, 0.12)), _mat(Color(0.45, 0.3, 0.16), 0.7), Vector3(0.15, 0.55, 0), lean)
				_part(inner, _box(Vector3(0.22, 0.22, 0.22)), _mat(Color(0.75, 0.1, 0.08), 0.4), Vector3(0.33, 0.86, 0))
		"piece" when TerrainTile.DETAIL_KINDS.has(str(d.get("detail", ""))):
			_piece_parts(inner, str(d.detail), _mat(col, 0.5))
		"fence":
			_fence_parts(inner, int(d.get("plates", 6)), bool(d.get("gate", false)), col)
		"spawner":
			# The creature itself, its block-out (Docs/MineCreatures.md 12),
			# turned a little to show its side; flattened into plain meshes.
			var cr := StringName(str(d.get("creature", "")))
			var look := MobLooks.make(cr, CreatureBook.get_def(cr))
			_flatten(inner, look, Transform3D(Basis(Vector3.UP, deg_to_rad(-60.0)), Vector3.ZERO))
			look.free()
		_:
			_part(inner, _box(Vector3(0.8, 0.8, 0.8)), _mat(col, 0.5), Vector3.ZERO)
	# Fit: the biggest extent 1.0, the middle on the origin.
	var box := AABB()
	var first := true
	for c in inner.get_children():
		var mi := c as MeshInstance3D
		var b := mi.transform * mi.mesh.get_aabb()
		box = b if first else box.merge(b)
		first = false
	var k := 1.0 / maxf(box.get_longest_axis_size(), 0.001)
	inner.transform = Transform3D(Basis.from_scale(Vector3.ONE * k), -box.get_center() * k)
	var root := Node3D.new()
	root.add_child(inner)
	return root
