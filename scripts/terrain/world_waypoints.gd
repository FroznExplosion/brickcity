class_name WorldWaypoints
extends Node3D
## WAYPOINTS (Docs/MinePuzzles.md 21.15; the user, 2026-12-21: "how could we
## find structures, maybe a button that marks with waypoints the
## structures"). The `waypoints` action (N) turns them on and off. On, the
## structures the world will lay near the player are marked, laid yet or
## not: a beam of light standing on the spot, and over it a label seen
## through the ground (its name, how far). Looked at again every REFRESH
## seconds, the nearest MAX_SHOWN within REACH_M.
##
##   temples   PuzzleTemple.sites_near (the world's own tests: dry, not too
##             steep), when the world's "temples" is on
##   towns     MineBuildings.town_at's middle, when "towns" is on
##   dungeons  DungeonWorld.site_at where DungeonWorld.place finds room,
##             when "dungeons" is on
##
## A child of the mine world: its frame is the terrain's (the eye's,
## player_feet_local's). The spots are worked out from the seed alone; a
## region's answer is kept (each kind keeps its own), so a refresh only
## looks at regions not seen before.

const REFRESH := 1.0
const REACH_M := 1500.0
const MAX_SHOWN := 10
const BEAM_M := 90.0
const KINDS := {
	"temple": {"name": "Temple", "colour": Color(1.0, 0.78, 0.25)},
	"town": {"name": "Town", "colour": Color(0.45, 0.8, 1.0)},
	"dungeon": {"name": "Dungeon", "colour": Color(0.9, 0.35, 0.95)},
}

var world: Node = null
var on := false
var _left := 0.0
## Shown markers: "kind:x,z" -> Node3D.
var _marks := {}
## Dungeon regions looked at: key -> Vector2i spot or null.
var _dungeons := {}
static var _beam_mesh: CylinderMesh = null


func setup(p_world: Node) -> void:
	world = p_world
	name = "Waypoints"


## On / off; returns a line for the player.
func toggle() -> String:
	on = not on
	_left = 0.0
	if not on:
		for k in _marks:
			if is_instance_valid(_marks[k]):
				(_marks[k] as Node).queue_free()
		_marks.clear()
		return "Waypoints off"
	var found := refresh()
	if found.is_empty():
		return "Waypoints on: nothing within %d m (the world's Towns settings: M)" % roundi(REACH_M)
	var n := {}
	for s in found:
		n[s.kind] = int(n.get(s.kind, 0)) + 1
	var parts: Array = []
	for k in KINDS:
		if n.has(k):
			parts.append("%d %s%s" % [n[k], String(KINDS[k].name).to_lower(), "s" if int(n[k]) > 1 else ""])
	return "Waypoints on: %s (N: off)" % ", ".join(parts)


func tick(delta: float) -> void:
	if not on:
		return
	_left -= delta
	if _left > 0.0:
		return
	_left = REFRESH
	refresh()


## The structures near the eye, nearest first, and their markers laid,
## moved and labelled; those no longer among them taken away.
func refresh() -> Array:
	if world == null:
		return []
	var eye: Vector3 = world._eye()
	var stud := BrickWorld.get_stud_metres()
	var at := Vector2i(floori(eye.x / stud), floori(eye.z / stud))
	var found := sites(at)
	var keep := {}
	for s in found.slice(0, MAX_SHOWN):
		var key := "%s:%d,%d" % [s.kind, int(s.x), int(s.z)]
		keep[key] = true
		var m: Node3D = _marks.get(key)
		if m == null or not is_instance_valid(m):
			m = _mark(str(s.kind), int(s.x), int(s.z))
			_marks[key] = m
		var lab := m.get_node("Label") as Label3D
		lab.text = "%s %d m%s" % [KINDS[s.kind].name, roundi(float(s.d) * stud), progress(s)]
		var done := lab.text.ends_with("solved")
		if bool(m.get_meta("done", false)) != done:
			m.set_meta("done", done)
			var col: Color = Color(0.7, 0.7, 0.7) if done else KINDS[s.kind].colour
			lab.modulate = col
			var beam := m.get_node("Beam") as MeshInstance3D
			(beam.material_override as StandardMaterial3D).albedo_color = Color(col.r, col.g, col.b, 0.2 if done else 0.45)
	for key in _marks.keys():
		if not keep.has(key):
			if is_instance_valid(_marks[key]):
				(_marks[key] as Node).queue_free()
			_marks.erase(key)
	return found.slice(0, MAX_SHOWN)


## A laid temple's halls after its distance (21.20): " - 1 of 3 halls",
## " - solved" (greyed); "" for anything else.
func progress(s: Dictionary) -> String:
	if str(s.kind) != "temple" or not bool(s.get("laid", false)) or not s.has("id"):
		return ""
	var wr = world.get("wiring") if world != null else null
	var st := PuzzleTemple.status(wr, int(s.id))
	if st.y <= 0:
		return ""
	if st.x >= st.y:
		return " - solved"
	return " - %d of %d halls" % [st.x, st.y]


## Every structure within REACH_M of stud `at`: [{kind, x, z, d (studs),
## laid}], nearest first.
func sites(at: Vector2i) -> Array:
	var st: Dictionary = world.settings
	var sd := int(st.seed)
	var stud := BrickWorld.get_stud_metres()
	var reach := REACH_M / stud
	var sea := floori(float(st.gen.get("sea_m", 20.0)) / BrickWorld.get_plate_metres())
	var out: Array = []
	if bool(st.get("temples", false)):
		var rings := ceili(reach / PuzzleTemple.REGION)
		for t in PuzzleTemple.sites_near(sd, at, sea, rings):
			t["kind"] = "temple"
			out.append(t)
	if bool(st.get("towns", false)):
		var rt := ceili(reach / MineBuildings.TOWN_REGION)
		var r0 := Vector2i(floori(float(at.x) / MineBuildings.TOWN_REGION), floori(float(at.y) / MineBuildings.TOWN_REGION))
		for dz in range(-rt, rt + 1):
			for dx in range(-rt, rt + 1):
				var r := r0 + Vector2i(dx, dz)
				var t := MineBuildings.town_at(sd, r)
				if t.is_empty() or (t.plots as Array).is_empty():
					continue
				var mid: Vector2i = t.mid
				out.append({"kind": "town", "x": mid.x, "z": mid.y, "d": Vector2(mid - at).length(),
						"laid": MineBuildings.towns_done.has("%d,%d" % [r.x, r.y])})
	if bool(st.get("dungeons", false)):
		var rd := ceili(reach / DungeonWorld.REGION)
		var r0 := Vector2i(floori(float(at.x) / DungeonWorld.REGION), floori(float(at.y) / DungeonWorld.REGION))
		for dz in range(-rd, rd + 1):
			for dx in range(-rd, rd + 1):
				var r := r0 + Vector2i(dx, dz)
				var key := "%d,%d" % [r.x, r.y]
				var sk := "%d:%s" % [sd, key]
				if not _dungeons.has(sk):
					var t := DungeonWorld.site_at(sd, r)
					_dungeons[sk] = Vector2i(int(t.x), int(t.z)) if not t.is_empty() \
							and not DungeonWorld.place(t, sea).is_empty() else null
				var v = _dungeons[sk]
				if v != null:
					out.append({"kind": "dungeon", "x": v.x, "z": v.y, "d": Vector2(v - at).length(),
							"laid": DungeonWorld.done.has(key)})
	out = out.filter(func(s): return float(s.d) <= reach)
	out.sort_custom(func(a, b): return float(a.d) < float(b.d))
	return out


## A marker at stud (x, z): a beam from the ground up, a label over it.
func _mark(kind: String, x: int, z: int) -> Node3D:
	var stud := BrickWorld.get_stud_metres()
	var col: Color = KINDS[kind].colour
	var root := Node3D.new()
	var ground := float(BrickTerrain.surface_plate(x, z) + 1) * BrickWorld.get_plate_metres()
	root.position = Vector3((x + 0.5) * stud, ground, (z + 0.5) * stud)
	if _beam_mesh == null:
		_beam_mesh = CylinderMesh.new()
		_beam_mesh.top_radius = 0.5
		_beam_mesh.bottom_radius = 0.8
		_beam_mesh.height = BEAM_M
		_beam_mesh.radial_segments = 8
		_beam_mesh.rings = 1
	var beam := MeshInstance3D.new()
	beam.name = "Beam"
	beam.mesh = _beam_mesh
	beam.position = Vector3(0, BEAM_M * 0.5, 0)
	beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(col.r, col.g, col.b, 0.45)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	beam.material_override = mat
	root.add_child(beam)
	var lab := Label3D.new()
	lab.name = "Label"
	lab.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lab.no_depth_test = true
	lab.fixed_size = true
	lab.pixel_size = 0.0016
	lab.font_size = 32
	lab.outline_size = 8
	lab.modulate = col
	lab.render_priority = 10
	lab.position = Vector3(0, 6.0, 0)
	root.add_child(lab)
	add_child(root)
	return root
