class_name InstanceCensus
extends RefCounted

## How much of the engine's shader-instance buffer the scene holds
## (project setting rendering/limits/global_shader_variables/buffer_size).
## Every GeometryInstance3D whose material has an `instance uniform` takes
## 16 slots of it (Godot's MAX_INSTANCE_UNIFORM_INDICES), however many
## uniforms it really uses; a MultiMesh node takes 16 for all its instances.
## Nodes out of the tree still hold theirs (TerrainTile's node pool).
## Run it from a gate or a probe: it walks the whole tree.

const SLOTS_PER_INSTANCE := 16

static var _uses := {}


## Slots used, by node name with digits dropped, the biggest first; and
## the total against the buffer.
static func report(root: Node, pooled: Dictionary = {}) -> String:
	var by := {}
	var total := 0
	for n in root.find_children("*", "GeometryInstance3D", true, false):
		if not (n as Node3D).is_inside_tree() or not _holds(n):
			continue
		var key := _key(n)
		by[key] = int(by.get(key, 0)) + 1
		total += 1
	var pool := 0
	for kind in pooled:
		for mi in pooled[kind]:
			if is_instance_valid(mi) and _holds(mi):
				pool += 1
	var keys := by.keys()
	keys.sort_custom(func(a, b): return int(by[a]) > int(by[b]))
	var cap := int(ProjectSettings.get_setting("rendering/limits/global_shader_variables/buffer_size", 65536))
	var lines := PackedStringArray()
	lines.append("[census] %d nodes + %d pooled hold %d of %d slots (%.0f%%), %d orphan nodes" % [
			total, pool, (total + pool) * SLOTS_PER_INSTANCE, cap,
			100.0 * float((total + pool) * SLOTS_PER_INSTANCE) / float(cap),
			int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))])
	for i in mini(keys.size(), 14):
		lines.append("[census]   %-26s %6d" % [keys[i], int(by[keys[i]])])
	return "\n".join(lines)


static func _key(n: Node) -> String:
	var s := String(n.name)
	var out := ""
	for c in s:
		if not (c >= "0" and c <= "9") and c != "@":
			out += c
	return out


static func _holds(n: Node) -> bool:
	var gi := n as GeometryInstance3D
	if _uses_instance(gi.material_override):
		return true
	var mesh: Mesh = null
	if gi is MeshInstance3D:
		mesh = (gi as MeshInstance3D).mesh
	elif gi is MultiMeshInstance3D and (gi as MultiMeshInstance3D).multimesh != null:
		mesh = (gi as MultiMeshInstance3D).multimesh.mesh
	if mesh == null:
		return false
	for s in mesh.get_surface_count():
		if _uses_instance(mesh.surface_get_material(s)):
			return true
	return false


static func _uses_instance(m: Material) -> bool:
	var sm := m as ShaderMaterial
	if sm == null or sm.shader == null:
		return false
	var sh := sm.shader
	if _uses.has(sh):
		return _uses[sh]
	var code := sh.code
	var yes := code.contains("instance uniform")
	if not yes:
		for inc in ["grid_light.gdshaderinc", "printed_core.gdshaderinc", "sky_lit.gdshaderinc",
				"weather.gdshaderinc"]:
			if code.contains(inc):
				yes = true
				break
	_uses[sh] = yes
	return yes
