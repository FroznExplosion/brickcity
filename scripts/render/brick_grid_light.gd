class_name BrickGridLight
extends RefCounted

## The light on the brick grid (Docs/Lighting.md 6.1): how open each cell of a
## building is to the sky, and how much lamp light (Glow and Lamp bricks, in
## their colours) reaches it,
## flood-filled in the engine (BrickWorld.chunk_light_tiles) and read by the
## brick shader. A hole blown in a wall lets daylight in; a sealed room goes
## dark; nothing extra each frame on the GPU.
##
## One texture array for every building: a layer (slot) each, its grid's y
## layers laid out as tiles. Each band of a building is told its slot by an
## instance uniform (`grid_light`: slot, cells x, y, z), so every building
## keeps the one shared brick material. A building is lit again when its count
## of live bricks changes, at most one building a frame.

## Plates per cell up (a brick); one stud across.
const CELL_PLATES := 3
## A layer's size in texels, and how many buildings at once.
const SIZE := 512
const SLOTS := 16
## How much sky (of 255) a cell loses a step in from the open; three times
## through glass. 16: about 5.6 m into a room from a wide hole.
const SKY_STEP := 16
## The same for a lamp's light: about 3.7 m.
const LAMP_STEP := 24
## The render layer of bricks lit by the grid: the ambient boxes leave them
## alone (ReflectionProbe.reflection_mask), the grid has them.
const RENDER_LAYER := 1 << 10

var texture: Texture2DArray
## Put the lit bricks on RENDER_LAYER (where ambient boxes stand, so the box
## leaves them to the grid). The city has no boxes, and its near tier hides a
## band by its layers: it leaves layers alone.
var use_layer := true
## Every material bound to a grid, and whether the grid's sky shades it (off
## under SDFGI, which shades rooms itself: LightRig.apply_gi).
static var _materials: Array = []
static var _sky_shade := true
## Bound for lamp light only: a ship's or station's bricks (their cabin box
## stands for the ship's own lights; a sealed hull is not a dark room).
static var _skyless: Array = []
const SKY_FLOOR := 0.1
## Real lights at the lamps (Docs/Lighting.md 6.3): unshadowed lights for
## what moves -- figures, the gun, pieces -- which the grid does not reach;
## the grid's own lamp term lights the bricks (it stops at walls, an
## unshadowed light would not), so the lights leave RENDER_LAYER out. Only
## with `use_layer`: without it bricks would be lit twice. A lamp shining all
## round (a Glow brick, a Lamp brick) hangs an omni light; one shining one
## way (a light bar: a Lamp tile; an under-tile on a ceiling) a spot light
## that way, in the lamp's own colour.
const LAMP_RANGE := 4.0
const LAMP_ENERGY := 1.2
## A one-way lamp's cone: its half angle and its reach.
const SPOT_ANGLE := 65.0
const SPOT_RANGE := 6.0
## Lamps closer than this (shining the same way) share a light; at most so
## many a building.
const LAMP_MERGE := 1.2
const LAMPS_MAX := 8
## Near lamps (Docs/Lighting.md 6.5): the lamps nearest the camera, over every
## building, also hang a REAL light on the bricks -- per pixel, fading with
## distance, shining on what faces it, with a shine -- where the grid's own
## lamp term is flat (one value a stud cell, lit whichever way a face looks).
## A one-way lamp's (a light bar's) casts shadows, so it stops at the floor
## and the walls as the grid does; an all-round one (a Glow brick) cannot (it
## would sit in its own brick's shadow), so it stays small. How many: the
## Video setting (BrickcityMenuHost), 0 for none.
static var near_max := 4
## Of those, how many (the nearest) cast shadows: a shadow is most of a near
## lamp's cost. The rest are cut short at the floor (or ceiling) they shine
## at, so they cannot light the storey past it; sideways they can reach
## through a wall, dimly, at their cone's edge.
static var near_shadowed := 1
const NEAR_SPOT_ANGLE := 70.0
const NEAR_SPOT_RANGE := 7.0
const NEAR_OMNI_RANGE := 3.0
const NEAR_ENERGY := 1.6
## Frames between choosing them again (they follow the player).
const NEAR_EVERY := 12
## A building whose bricks changed is lit again once they have stayed as they
## are this long (ms) -- a collapse changes them tick after tick, and each
## light is a flood fill and a 512x512 layer upload, about 1 ms and a renderer
## call -- or once they have kept changing for LIGHT_BUSY_MS, so a long
## barrage still lets the daylight in as it goes. A hole blown in a wall is
## lit within half a second (2026-11-11 audit item 3).
const LIGHT_QUIET_MS := 350
const LIGHT_BUSY_MS := 2000
## Last one lit, for gates and the HUD (ms).
var last_ms := 0.0
var updates := 0

class Entry:
	var bricks: BrickWorld
	var chunk := -1
	var node: Node3D
	var slot := -1
	var dims := Vector3i.ZERO
	## The chunk version it was lit from (BrickWorld.get_chunk_version), the
	## last one step() saw, when that one was first seen, and when the first
	## change since the light was.
	var version := -1
	var seen := -1
	var changed_at := 0
	var first_change := 0
	var bytes := PackedByteArray()
	var param := Vector4(-1.0, 0.0, 0.0, 0.0)
	var lamps: Array = []
	## Every merged lamp ([position sum, count, dir, colour sum, power
	## sum]); the LAMPS_MAX nearest the camera are hung (_place_lamps).
	var groups: Array = []

var _entries := {}
var _free: Array[int] = []
var _turn := -1
## The near lamps' lights, by what they are (place_near's key).
var _near := {}
var _near_clock := 0
## Their count now, for gates.
var near_count := 0


func _init() -> void:
	var images: Array[Image] = []
	for i in SLOTS:
		var img := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_RGBA8)
		img.fill(Color(1, 0, 0, 0))
		images.append(img)
		_free.append(SLOTS - 1 - i)
	texture = Texture2DArray.new()
	texture.create_from_images(images)


## A material drawing bricks reads this grid; `sky` false: its lamps only.
func bind(mat: ShaderMaterial, sky := true) -> void:
	if not _materials.has(mat):
		_materials.append(mat)
	if not sky and not _skyless.has(mat):
		_skyless.append(mat)
	mat.set_shader_parameter("grid_sky_floor", SKY_FLOOR if _sky_shade and sky else 1.0)
	mat.set_shader_parameter("grid_light_tex", texture)
	mat.set_shader_parameter("grid_light_size", float(SIZE))
	mat.set_shader_parameter("grid_cell", Vector3(BrickWorld.get_stud_metres(), BrickWorld.get_plate_metres() * CELL_PLATES,
			BrickWorld.get_stud_metres()))


static func set_sky_shade(on: bool) -> void:
	_sky_shade = on
	for i in range(_materials.size() - 1, -1, -1):
		var m = _materials[i]
		if not is_instance_valid(m):
			_materials.remove_at(i)
			continue
		(m as ShaderMaterial).set_shader_parameter("grid_sky_floor",
				SKY_FLOOR if on and not _skyless.has(m) else 1.0)


## Light `chunk` of `bricks`, whose bands hang under `node` (chunk-local).
func track(key, bricks: BrickWorld, chunk: int, node: Node3D) -> void:
	if _entries.has(key):
		return
	var e := Entry.new()
	e.bricks = bricks
	e.chunk = chunk
	e.node = node
	_entries[key] = e
	node.child_entered_tree.connect(_on_child.bind(e))
	_light(e)


## Light `key` again now, not when its bricks are quiet: for a change that
## leaves the chunk's version as it was (a brick's material).
func relight(key) -> void:
	var e: Entry = _entries.get(key)
	if e != null:
		_light(e)


func tracked(key) -> bool:
	return _entries.has(key)


func release(key) -> void:
	var e: Entry = _entries.get(key)
	if e == null:
		return
	_entries.erase(key)
	if e.slot >= 0:
		_free.append(e.slot)
	if is_instance_valid(e.node):
		if e.node.child_entered_tree.is_connected(_on_child):
			e.node.child_entered_tree.disconnect(_on_child)
		e.param = Vector4(-1.0, 0.0, 0.0, 0.0)
		_apply_all(e)
	_hang_lamps(e, PackedFloat32Array())


## Once a frame: drop what has gone; ask every building whether its bricks
## changed (a version: one read each), and light again the one that has
## waited longest of those whose bricks are quiet now (LIGHT_QUIET_MS) or have
## kept changing for LIGHT_BUSY_MS. One a frame at most, as before. And move
## one building's lamps in turn.
func step() -> void:
	for key in _entries.keys():
		var ent: Entry = _entries[key]
		if not is_instance_valid(ent.node) or not ent.node.is_inside_tree():
			release(key)
	if _entries.is_empty():
		return
	var now := Time.get_ticks_msec()
	var due: Entry = null
	for key in _entries:
		var c: Entry = _entries[key]
		var v := c.bricks.get_chunk_version(c.chunk)
		if v == c.version:
			continue
		if v != c.seen:
			if c.seen == c.version:
				c.first_change = now
			c.seen = v
			c.changed_at = now
		if (now - c.changed_at >= LIGHT_QUIET_MS or now - c.first_change >= LIGHT_BUSY_MS) \
				and (due == null or c.first_change < due.first_change):
			due = c
	if due != null:
		_light(due)
	var keys := _entries.keys()
	_turn = (_turn + 1) % keys.size()
	var e: Entry = _entries[keys[_turn]]
	if e != due and use_layer and e.groups.size() > LAMPS_MAX:
		_place_lamps(e)
	_near_clock -= 1
	if _near_clock <= 0:
		_near_clock = NEAR_EVERY
		place_near()


## From chunk-local `p` straight along `dir` (+1 up, -1 down): metres to
## the first brick, times 1.5 and a bit (a light fades to nothing at its range,
## so the floor needs it well past; the storey under is still out of reach),
## at most `most`.
func _reach(e: Entry, p: Vector3, dir: int, most: float) -> float:
	var stud := BrickWorld.get_stud_metres()
	var plate := BrickWorld.get_plate_metres()
	var org := e.bricks.get_chunk_origin(e.chunk)
	var cx := int(floor(p.x / stud))
	var cz := int(floor(p.z / stud))
	var y := int(floor(p.y / plate))
	var steps := int(most / plate)
	for k in range(1, steps):
		var cy := y + k * dir
		if e.bricks.block_at(e.chunk, org + Vector3i(cx, cy, cz)) >= 0:
			var face := (cy + (1 if dir < 0 else 0)) * plate
			return minf(absf(p.y - face) * 1.5 + 0.6, most)
	return most


## Hang the near lamps' lights now (step() does, every NEAR_EVERY frames).
func place_near() -> void:
	var cam := (Engine.get_main_loop() as SceneTree).root.get_viewport().get_camera_3d()
	var picks: Array = []   # [distance squared, entry, group]
	if cam != null and near_max > 0:
		var eye := cam.global_position
		for key in _entries:
			var e: Entry = _entries[key]
			if not is_instance_valid(e.node) or not e.node.is_inside_tree():
				continue
			var xf := e.node.global_transform
			for g in e.groups:
				var pos: Vector3 = xf * (g[0] / g[1])
				var d2 := pos.distance_squared_to(eye)
				if d2 < 40.0 * 40.0:
					picks.append([d2, e, g])
		picks.sort_custom(func(a, b): return a[0] < b[0])
		picks = picks.slice(0, near_max)
	# A light in the tree is never changed in range, shadow, place or parent:
	# Godot (4.6) then kept stale light-geometry pairs ("BUG, indexing did not
	# unpair geometries from light" on freeing it) and crashed on quit
	# (signal 11). So each is made whole before it enters the tree and kept
	# while the lamp it stands for stays the same; otherwise freed and made
	# again. Only its colour and energy are set on a live one.
	var want := {}   # key -> [entry, group, shadowed, range]
	for i in picks.size():
		var e: Entry = picks[i][1]
		var g: Array = picks[i][2]
		var dir: int = g[2]
		var pos: Vector3 = g[0] / g[1] + Vector3(0.0, 0.03 * dir, 0.0)
		var shadowed := dir != 0 and i < near_shadowed
		var reach := NEAR_OMNI_RANGE
		if dir != 0:
			reach = NEAR_SPOT_RANGE if shadowed else snappedf(_reach(e, pos, dir, NEAR_SPOT_RANGE), 0.05)
		var key := "%d|%s|%d|%d|%.2f" % [e.node.get_instance_id(), pos.snappedf(0.01), dir, int(shadowed), reach]
		want[key] = [e, g, shadowed, reach, pos]
	for key in _near.keys():
		if not want.has(key) or not is_instance_valid(_near[key]):
			if is_instance_valid(_near[key]):
				(_near[key] as Node).queue_free()
			_near.erase(key)
	for key in want:
		var e: Entry = want[key][0]
		var g: Array = want[key][1]
		var dir: int = g[2]
		var l: Light3D = _near.get(key)
		if l == null:
			if dir != 0:
				var sp := SpotLight3D.new()
				sp.name = "NearLampSpot"
				sp.spot_angle = NEAR_SPOT_ANGLE
				sp.spot_range = want[key][3]
				sp.spot_attenuation = 1.2
				sp.spot_angle_attenuation = 0.5
				sp.shadow_enabled = want[key][2]
				sp.shadow_blur = 2.0
				sp.shadow_bias = 0.03
				sp.shadow_normal_bias = 1.0
				sp.rotation = Vector3(-PI / 2.0 if dir < 0 else PI / 2.0, 0.0, 0.0)
				l = sp
			else:
				var o := OmniLight3D.new()
				o.name = "NearLampGlow"
				o.omni_range = want[key][3]
				o.omni_attenuation = 1.4
				o.shadow_enabled = false
				l = o
			l.position = want[key][4]
			l.light_specular = 0.4
			l.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
			_near[key] = l
		var n: int = g[1]
		l.light_color = g[3] / n
		l.light_energy = NEAR_ENERGY * (g[4] / n) * minf(1.0 + 0.2 * (n - 1), 2.5)
		if l.get_parent() == null:
			e.node.add_child(l)
	near_count = picks.size()


## Sky and lamp (0..1 each; the lamp's brightest channel) at world point
## `at`, from the nearest cell of the building it is in; Vector2(-1, 0)
## outside them all.
func at(pos: Vector3) -> Vector2:
	var c := at_colour(pos)
	return Vector2(c.r, maxf(c.g, maxf(c.b, c.a)) if c.r >= 0.0 else 0.0)


## The grid's cell at `pos` as it is stored: sky in r, the lamps' light (its
## colour times how much) in g, b, a; r -1 outside every building.
func at_colour(pos: Vector3) -> Color:
	for key in _entries:
		var e: Entry = _entries[key]
		if e.slot < 0 or e.bytes.is_empty() or not is_instance_valid(e.node):
			continue
		var l := e.node.global_transform.affine_inverse() * pos
		var c := Vector3i(floori(l.x / BrickWorld.get_stud_metres()) + 1,
				floori(l.y / (BrickWorld.get_plate_metres() * CELL_PLATES)) + 1,
				floori(l.z / BrickWorld.get_stud_metres()) + 1)
		if c.x < 1 or c.z < 1 or c.y < 1 or c.x >= e.dims.x - 1 or c.z >= e.dims.z - 1 or c.y >= e.dims.y - 1:
			continue
		@warning_ignore("integer_division")
		var per_row := SIZE / e.dims.x
		var px := (c.y % per_row) * e.dims.x + c.x
		@warning_ignore("integer_division")
		var py := (c.y / per_row) * e.dims.z + c.z
		var i := (py * SIZE + px) * 4
		return Color(e.bytes[i] / 255.0, e.bytes[i + 1] / 255.0, e.bytes[i + 2] / 255.0,
				e.bytes[i + 3] / 255.0)
	return Color(-1.0, 0.0, 0.0, 0.0)


func _light(e: Entry) -> void:
	var t0 := Time.get_ticks_usec()
	e.version = e.bricks.get_chunk_version(e.chunk)
	e.seen = e.version
	if e.slot < 0:
		if _free.is_empty():
			return
		e.slot = _free.pop_back()
	e.dims = e.bricks.chunk_light_dims(e.chunk, CELL_PLATES)
	e.bytes = e.bricks.chunk_light_tiles(e.chunk, CELL_PLATES, SIZE, SIZE, SKY_STEP, LAMP_STEP)
	if e.bytes.is_empty():
		# Too big for a layer: drawn as before, the sky everywhere.
		_free.append(e.slot)
		e.slot = -1
		e.param = Vector4(-1.0, 0.0, 0.0, 0.0)
	else:
		var img := Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_RGBA8, e.bytes)
		RenderingServer.texture_2d_update(texture.get_rid(), img, e.slot)
		e.param = Vector4(e.slot, e.dims.x, e.dims.y, e.dims.z)
	_apply_all(e)
	# Every grid keeps its lamps (the near lamps choose from them); only a
	# layered one hangs the per-building lights for what moves.
	_hang_lamps(e, e.bricks.chunk_lamps(e.chunk))
	updates += 1
	last_ms = (Time.get_ticks_usec() - t0) / 1000.0


## The lamps' lights: `lamps` (BrickWorld.chunk_lamps, eight floats each)
## merged within LAMP_MERGE when they shine the same way, the biggest groups
## first, at most LAMPS_MAX; children of the building's node, so they ride
## with a ship.
func _hang_lamps(e: Entry, lamps: PackedFloat32Array) -> void:
	var groups: Array = []   # [position sum, count, dir, colour sum, power sum]
	for k in range(0, lamps.size() - 7, 8):
		var p := Vector3(lamps[k], lamps[k + 1], lamps[k + 2])
		var dir := int(lamps[k + 3])
		var col := Color(lamps[k + 4], lamps[k + 5], lamps[k + 6])
		var best := -1
		for i in groups.size():
			if groups[i][2] == dir and (groups[i][0] / groups[i][1]).distance_to(p) < LAMP_MERGE:
				best = i
				break
		if best < 0:
			groups.append([p, 1, dir, col, lamps[k + 7]])
		else:
			groups[best][0] += p
			groups[best][1] += 1
			groups[best][3] += col
			groups[best][4] += lamps[k + 7]
	e.groups = groups
	_place_lamps(e)


## Hang the LAMPS_MAX of `e`'s lamps nearest the camera (the biggest first
## without one): a building with a light in every room lights what moves
## near the player, not wherever its first eight are. Again each turn of
## step(), so they follow the player through it.
func _place_lamps(e: Entry) -> void:
	var groups: Array = e.groups
	var valid := is_instance_valid(e.node)
	if groups.size() > LAMPS_MAX and valid:
		var cam := (Engine.get_main_loop() as SceneTree).root.get_viewport().get_camera_3d()
		if cam != null and e.node.is_inside_tree():
			var eye := e.node.global_transform.affine_inverse() * cam.global_position
			groups = groups.duplicate()
			groups.sort_custom(func(a, b): return (a[0] / a[1]).distance_squared_to(eye) < (b[0] / b[1]).distance_squared_to(eye))
		else:
			groups = groups.duplicate()
			groups.sort_custom(func(a, b): return a[1] > b[1])
	groups = groups.slice(0, LAMPS_MAX if use_layer else 0)
	while e.lamps.size() > groups.size() or (not valid and not e.lamps.is_empty()):
		# Untyped: freed with the building's node, it cannot be held as one.
		var l: Variant = e.lamps.pop_back()
		if is_instance_valid(l):
			(l as Node).queue_free()
	if not valid:
		return
	for i in groups.size():
		var dir: int = groups[i][2]
		var want_spot := dir != 0
		if i < e.lamps.size() and (e.lamps[i] is SpotLight3D) != want_spot:
			(e.lamps[i] as Node).queue_free()
			e.lamps[i] = null
		if i >= e.lamps.size() or e.lamps[i] == null:
			var l: Light3D
			if want_spot:
				var s := SpotLight3D.new()
				s.name = "LampSpot"
				s.spot_angle = SPOT_ANGLE
				s.spot_range = SPOT_RANGE
				s.spot_attenuation = 1.0
				l = s
			else:
				var o := OmniLight3D.new()
				o.name = "GlowLamp"
				o.omni_range = LAMP_RANGE
				o.omni_attenuation = 1.0
				l = o
			l.shadow_enabled = false
			l.light_cull_mask = 0xFFFFF & ~RENDER_LAYER
			e.node.add_child(l)
			if i < e.lamps.size():
				e.lamps[i] = l
			else:
				e.lamps.append(l)
		var lamp := e.lamps[i] as Light3D
		var n: int = groups[i][1]
		lamp.position = groups[i][0] / n
		if want_spot:
			# A spot looks down its -Z: turned to face the lamp's way, and a
			# hair out of its face.
			lamp.rotation = Vector3(-PI / 2.0 if dir < 0 else PI / 2.0, 0.0, 0.0)
			lamp.position.y += 0.03 * dir
		lamp.light_color = groups[i][3] / n
		# A lone brick a glow; a wall of them a lamp. A Lamp brick is
		# brighter than a Glow one (its power).
		lamp.light_energy = LAMP_ENERGY * (groups[i][4] / n) \
				* minf(1.0 + 0.25 * (n - 1), 3.0)


func lamp_count() -> int:
	var n := 0
	for key in _entries:
		n += (_entries[key] as Entry).lamps.size()
	return n


func _apply_all(e: Entry) -> void:
	_apply(e, e.node)
	for c in e.node.get_children():
		_apply(e, c)


func _on_child(c: Node, e: Entry) -> void:
	_apply(e, c)


func _apply(e: Entry, c: Node) -> void:
	var g := c as GeometryInstance3D
	if g == null:
		return
	if g is MultiMeshInstance3D:
		# A band's studs (BrickNear), when the band is the node itself.
		BrickNear.grid_studs(g, e.param, g.get_parent() as Node3D)
		return
	# Only what draws with a grid's material: an instance parameter set on
	# anything else (a ladder) costs it 16 slots of the renderer's buffer
	# for nothing (Godot's InstanceUniforms keeps it).
	if not _materials.has(g.material_override):
		return
	InstanceParams.put(g, &"grid_light", e.param)
	if use_layer:
		RenderLayers.set_layers(g, RENDER_LAYER if e.param.x >= 0.0 else 1)
	# What stands in for a band close up (BrickNear's chamfered mesh) is its
	# child, with the band's material.
	if g != e.node:
		for k in g.get_children():
			var n := k as GeometryInstance3D
			if n != null and n.material_override == g.material_override:
				InstanceParams.put(n, &"grid_light", e.param)
			elif n is MultiMeshInstance3D:
				BrickNear.grid_studs(n, e.param, g)
