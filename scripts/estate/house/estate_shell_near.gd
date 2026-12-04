class_name EstateShellNear
extends Node
## The shell's near tier (Docs/EstateHouse.md 9.2, step 2): real bevelled
## bricks up close.
##
## A tile within `BrickNear.radius` of the camera and in view (or within
## ALWAYS_M, in view or not, so turning round shows no swap) is drawn as
## bevelled boxes -- BrickNear.bevel_box_mesh, one instance a brick, from
## BrickWorld.get_instance_buffers -- and its parts that are not boxes
## (slopes, round bricks) by their own faces; its flat mesh is hidden. The
## whole tile swaps, and every tile is baked closed (EstateShell), so the
## swap never opens a slit. Nearest tiles first, under BrickNear.max_tris
## (the menu's Near Detail Cap), the same cap the city's near tier keeps.
##
## A brick gets a box only when a face its tile's bake draws is turned to the
## eye (EstateShell faces / facing_bits): inside a wall none is drawn; under
## a tiled floor only the underside is, so from above the floor's bricks get
## no box, and from the room below (the ceiling) they do. A near tile's
## boxes are worked out again when the eye has moved REFRESH_M.
##
## Every few frames, from the camera's position and frustum; `choose` and
## `apply` take them as arguments, for probes.

## Inside this, a tile is near whether it is in view or not.
const ALWAYS_M := 2.5
## A tile leaves the near tier this much further out than it enters.
const HYSTERESIS_M := 1.0
const EVERY_FRAMES := 4
## A near tile's boxes are chosen again once the eye has moved this far.
const REFRESH_M := 0.5
## Floats an instance (BrickBoxes.STRIDE): a 3x4 transform, colour, centre.
const STRIDE := 20

var shell: EstateShell
## Tile keys drawn near now.
var near := {}
## For the HUD and probes.
var boxes_drawn := 0
var boxes_hidden := 0
var swaps := 0

var _frame := 0


func _init(s: EstateShell = null) -> void:
	name = "Near"
	shell = s


func _process(_dt: float) -> void:
	_frame += 1
	if shell == null or _frame % EVERY_FRAMES != 0:
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	apply(choose(cam.global_position, cam.get_frustum()), cam.global_position)


## A tile's box in world space.
func tile_aabb(t: Dictionary) -> AABB:
	var node: Node3D = t.node
	var box := AABB(Vector3.ZERO, t.size)
	return node.global_transform * box if node.is_inside_tree() else node.transform * box


static func _in_view(box: AABB, planes: Array) -> bool:
	for p: Plane in planes:
		var outside := true
		for i in 8:
			if not p.is_point_over(box.get_endpoint(i)):
				outside = false
				break
		if outside:
			return false
	return true


static func _distance(box: AABB, eye: Vector3) -> float:
	return eye.distance_to(eye.clamp(box.position, box.end))


## Which tiles should be near for an eye at `eye` with frustum `planes`
## (Camera3D.get_frustum; empty: every direction is in view).
func choose(eye: Vector3, planes: Array) -> Dictionary:
	var cands := []
	for key: Vector3i in shell.tiles:
		var t: Dictionary = shell.tiles[key]
		var box := tile_aabb(t)
		var d := _distance(box, eye)
		var lim := BrickNear.radius + (HYSTERESIS_M if near.has(key) else 0.0)
		if d > lim:
			continue
		if d > ALWAYS_M and not planes.is_empty() and not _in_view(box, planes):
			continue
		cands.append([d, key])
	cands.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var want := {}
	var tris := 0
	for c: Array in cands:
		var t: Dictionary = shell.tiles[c[1]]
		var cost := int(t.get("box_live", _seen_upper(t))) * BrickNear.BOX_BEVEL_TRIS
		if BrickNear.cap_enabled and tris + cost > BrickNear.max_tris and not want.is_empty():
			break
		tris += cost
		want[c[1]] = true
	return want


## Bricks with any face drawn: what a tile's boxes cost at most.
static func _seen_upper(t: Dictionary) -> int:
	var n := 0
	for m: int in (t.faces as Dictionary).values():
		n += 1 if m != 0 else 0
	return n


## Swap tiles to and from the near tier so exactly `want` is near, their boxes
## chosen for an eye at `eye` (world space).
func apply(want: Dictionary, eye: Vector3) -> void:
	for key: Vector3i in near.keys():
		if not want.has(key):
			_set_near(key, false, eye)
	for key: Vector3i in want:
		if not near.has(key):
			_set_near(key, true, eye)
		else:
			var t: Dictionary = shell.tiles[key]
			if (t.eye as Vector3).distance_to(eye) > REFRESH_M:
				boxes_drawn -= int(t.box_live)
				_refresh(t, eye)
				boxes_drawn += int(t.box_live)


func _set_near(key: Vector3i, on: bool, eye: Vector3) -> void:
	var t: Dictionary = shell.tiles.get(key, {})
	if t.is_empty():
		near.erase(key)
		return
	if on and not t.has("boxes"):
		_fill(t)
	if on:
		_refresh(t, eye)
	(t.mesh as MeshInstance3D).visible = not on
	(t.boxes as MultiMeshInstance3D).visible = on
	if t.special != null:
		(t.special as MeshInstance3D).visible = on
	if on:
		near[key] = true
		boxes_drawn += int(t.box_live)
	else:
		near.erase(key)
		boxes_drawn -= int(t.box_live)
	swaps += 1


## A tile's boxes and its non-box parts' faces, made the first time it is near
## and kept (80 B a brick on the GPU).
func _fill(t: Dictionary) -> void:
	var world := shell.world
	var entries: Array = world.get_instance_buffers(int(t.chunk), PackedInt32Array(), PackedInt64Array())
	var buf := PackedFloat32Array()
	var special: Array = []
	var box := AABB()
	for e: Dictionary in entries:
		buf.append_array(e.buffer)
		if not (e.get("special", []) as Array).is_empty():
			special = e.special    # one section a tile
		box = e.aabb if box.size == Vector3.ZERO else box.merge(e.aabb)
	@warning_ignore("integer_division")
	var n := buf.size() / STRIDE
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Boxes"
	mmi.material_override = shell.material
	mmi.set_instance_shader_parameter(&"geo_bevel", 1.0)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = BrickNear.bevel_box_mesh()
	mm.instance_count = n
	mm.custom_aabb = box
	mmi.multimesh = mm
	mmi.visible = false
	(t.node as Node3D).add_child(mmi)
	t["boxes"] = mmi
	t["base"] = buf
	t["box_live"] = 0
	t["eye"] = Vector3(INF, INF, INF)
	t["special"] = null
	if not special.is_empty():
		var sm := ArrayMesh.new()
		sm.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, special)
		var smi := MeshInstance3D.new()
		smi.name = "Special"
		smi.mesh = sm
		smi.material_override = shell.material
		smi.set_instance_shader_parameter(&"geo_bevel", 1.0)
		smi.visible = false
		(t.node as Node3D).add_child(smi)
		t["special"] = smi


## The tile's boxes for an eye at `eye` (world): a brick's instance kept when
## a face its bake draws is turned to the eye, a zero matrix otherwise.
func _refresh(t: Dictionary, eye: Vector3) -> void:
	t["eye"] = eye
	var local := (t.node as Node3D).global_transform.affine_inverse() * eye 			if (t.node as Node3D).is_inside_tree() else (t.node as Node3D).transform.affine_inverse() * eye
	var buf: PackedFloat32Array = (t.base as PackedFloat32Array).duplicate()
	var faces: Dictionary = t.faces
	var live := 0
	var hidden := 0
	@warning_ignore("integer_division")
	var n := buf.size() / STRIDE
	for i in n:
		var o := i * STRIDE
		if buf[o] == 0.0 and buf[o + 5] == 0.0 and buf[o + 10] == 0.0:
			continue
		var c := Vector3(buf[o + 16], buf[o + 17], buf[o + 18])
		var mask: int = faces.get(EstateShell.centre_key(c), 63)
		if mask & EstateShell.facing_bits(c, local) == 0:
			for k in 12:
				buf[o + k] = 0.0
			hidden += 1
			continue
		live += 1
	var mm := (t.boxes as MultiMeshInstance3D).multimesh
	if n > 0:
		mm.buffer = buf
	t["box_live"] = live
	t["box_hidden"] = hidden
