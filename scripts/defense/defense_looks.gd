class_name DefenseLooks
extends RefCounted
## Block-out looks for the defense scene (Docs/Defense.md): boxes measured in
## studs and plates with studs on top, like MobLooks does for the creatures.
## What is not real bricks: the placing previews, the turrets' turning guns and
## the gates (the towers themselves are brick builds, Docs/Defense.md 6). Their
## colours are filament colours, drawn as bricks draw them (as_brick).
## Every look has its base at its origin, facing -Z.

const STUD := 0.35
const PLATE := 0.14
const BRICK := PLATE * 3.0
const STUD_R := 0.105
const STUD_H := 0.06

## The filament palette's own numbers (brick_grid.h FILAMENT_PALETTE), so a
## block-out piece is the colour of the brick beside it.
const RED := Color(0.72, 0.13, 0.13)
const BLUE := Color(0.13, 0.35, 0.68)
const YELLOW := Color(0.93, 0.75, 0.10)
const GREY := Color(0.55, 0.56, 0.58)
const DARK := Color(0.30, 0.31, 0.33)
const WHITE := Color(0.92, 0.92, 0.90)
const BLACK := Color(0.10, 0.10, 0.11)
const ORANGE := Color(0.87, 0.42, 0.09)
const GREEN := Color(0.20, 0.55, 0.24)
const LIGHT_GREY := Color(0.74, 0.75, 0.77)
const WARM_GREY := Color(0.55, 0.51, 0.47)
const PURPLE := Color(0.45, 0.20, 0.62)

static var _stud_mesh: CylinderMesh
static var _mats := {}


## A filament colour as a StandardMaterial3D albedo that draws the same as a
## brick of it. brick.gdshader writes the filament number straight to ALBEDO
## (linear); a StandardMaterial3D takes its albedo as sRGB and converts it. So
## the number goes in converted the other way, and the two match.
static func as_brick(c: Color) -> Color:
	var out := c.linear_to_srgb()
	out.a = c.a
	return out


## Every StandardMaterial3D under `root` turned to draw like bricks: each one's
## albedo taken as a filament colour (as_brick). Copies; the originals are
## left as they were (MobLooks' are shared with the mine world).
static func match_bricks(root: Node) -> void:
	for c in root.get_children():
		match_bricks(c)
	var mi := root as MeshInstance3D
	if mi != null and mi.material_override is StandardMaterial3D:
		var m := (mi.material_override as StandardMaterial3D).duplicate() as StandardMaterial3D
		m.albedo_color = as_brick(m.albedo_color)
		mi.material_override = m


## A material for a filament colour `c`, drawing as a brick of it does.
static func mat(c: Color, preview := false, glow := 0.0) -> StandardMaterial3D:
	var key := "%s|%s|%s" % [c.to_html(), preview, glow]
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = as_brick(c)
	m.roughness = 0.45
	if glow > 0.0:
		m.emission_enabled = true
		m.emission = as_brick(c)
		m.emission_energy_multiplier = glow
	if preview:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.albedo_color.a = 0.4
		m.no_depth_test = false
	_mats[key] = m
	return m


## A brick `studs.x` by `studs.y` studs and `plates` plates tall, its base centre
## at `base`, studs on top unless `smooth`.
static func brick(parent: Node3D, studs: Vector2i, plates: int, base: Vector3, c: Color,
		preview := false, smooth := false, glow := 0.0) -> MeshInstance3D:
	var size := Vector3(studs.x * STUD, plates * PLATE, studs.y * STUD)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size - Vector3(0.008, 0.0, 0.008)
	mi.mesh = bm
	mi.material_override = mat(c, preview, glow)
	mi.position = base + Vector3.UP * size.y * 0.5
	parent.add_child(mi)
	if smooth:
		return mi
	if _stud_mesh == null:
		_stud_mesh = CylinderMesh.new()
		_stud_mesh.top_radius = STUD_R
		_stud_mesh.bottom_radius = STUD_R
		_stud_mesh.height = STUD_H
		_stud_mesh.radial_segments = 12
		_stud_mesh.rings = 1
	for x in studs.x:
		for z in studs.y:
			var s := MeshInstance3D.new()
			s.mesh = _stud_mesh
			s.material_override = mi.material_override
			s.position = Vector3((x - (studs.x - 1) * 0.5) * STUD, size.y * 0.5 + STUD_H * 0.5,
					(z - (studs.y - 1) * 0.5) * STUD)
			mi.add_child(s)
	return mi


## A wall of bricks in running bond: `length` studs long, `courses` bricks
## high, 2 studs deep, along X.
static func wall(parent: Node3D, length: int, courses: int, c: Color, preview := false) -> void:
	for row in courses:
		var x := -length * 0.5
		var first := 2 if row % 2 == 1 else 4
		var lens: Array[int] = []
		var left := length
		var w := first
		while left > 0:
			lens.append(mini(w, left))
			left -= mini(w, left)
			w = 4
		for i in lens.size():
			var n := lens[i]
			var tint := c.darkened(0.08) if (i + row) % 2 == 0 else c
			brick(parent, Vector2i(n, 2), 3, Vector3((x + n * 0.5) * STUD, row * BRICK, 0.0),
					tint, preview, row < courses - 1)
			x += n


static func barricade(preview := false) -> Node3D:
	var root := Node3D.new()
	root.name = "Look"
	wall(root, 8, 3, RED, preview)
	return root


## The Stud Blaster: a grey base, a column, and a blue head that turns.
## Returns [look, head].
static func blaster(preview := false) -> Array:
	var root := Node3D.new()
	root.name = "Look"
	brick(root, Vector2i(4, 4), 3, Vector3.ZERO, DARK, preview)
	brick(root, Vector2i(2, 2), 6, Vector3.UP * PLATE * 3, GREY, preview, true)
	var head := Node3D.new()
	head.name = "Head"
	head.position = Vector3.UP * PLATE * 9
	root.add_child(head)
	brick(head, Vector2i(2, 3), 3, Vector3.ZERO, BLUE, preview, false, 0.15 if not preview else 0.0)
	var barrel := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.06
	cm.bottom_radius = 0.06
	cm.height = STUD * 2.0
	barrel.mesh = cm
	barrel.material_override = mat(BLACK, preview)
	barrel.rotation.x = PI * 0.5
	barrel.position = Vector3(0.0, PLATE * 1.5, -STUD * 2.0)
	head.add_child(barrel)
	return [root, head]


## The Brick Cannon: wider and lower, a fat barrel.
static func cannon(preview := false) -> Array:
	var root := Node3D.new()
	root.name = "Look"
	brick(root, Vector2i(6, 6), 3, Vector3.ZERO, DARK, preview)
	brick(root, Vector2i(4, 4), 3, Vector3.UP * PLATE * 3, GREY, preview, true)
	var head := Node3D.new()
	head.name = "Head"
	head.position = Vector3.UP * PLATE * 6
	root.add_child(head)
	brick(head, Vector2i(4, 4), 6, Vector3.ZERO, ORANGE, preview, false, 0.1 if not preview else 0.0)
	var barrel := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.16
	cm.bottom_radius = 0.2
	cm.height = STUD * 3.0
	barrel.mesh = cm
	barrel.material_override = mat(BLACK, preview)
	barrel.rotation.x = PI * 0.5
	barrel.position = Vector3(0.0, PLATE * 3.0, -STUD * 3.0)
	head.add_child(barrel)
	return [root, head]


## The core the waves come for: a stepped tower with a glowing top.
static func core() -> Node3D:
	var root := Node3D.new()
	root.name = "Look"
	brick(root, Vector2i(10, 10), 3, Vector3.ZERO, DARK)
	brick(root, Vector2i(8, 8), 6, Vector3.UP * BRICK, WHITE, false, true)
	brick(root, Vector2i(6, 6), 9, Vector3.UP * BRICK * 3, WHITE, false, true)
	brick(root, Vector2i(4, 4), 6, Vector3.UP * BRICK * 6, YELLOW, false, false, 1.4)
	return root


## Where a wave comes in: two black pillars and a lintel.
static func gate() -> Node3D:
	var root := Node3D.new()
	root.name = "Gate"
	for sx in [-1.0, 1.0]:
		for row in 7:
			brick(root, Vector2i(2, 2), 3, Vector3(sx * STUD * 5.0, row * BRICK, 0.0), BLACK,
					false, true)
	brick(root, Vector2i(12, 2), 3, Vector3.UP * BRICK * 7, PURPLE, false, false, 0.6)
	return root
