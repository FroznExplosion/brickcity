class_name MultiMeshCopies
extends RefCounted

## A MULTIMESH'S CPU COPIES, DROPPED (Docs/TerrainRegions.md 2.3).
##
## Godot 4.6 keeps three CPU arrays per MultiMesh for physics interpolation
## (current, previous, interpolated: 3 x the buffer, 192 B an instance with
## a 3D transform and a colour), allocated every time `instance_count` is set,
## whether or not anything is interpolated -- the node being
## PHYSICS_INTERPOLATION_MODE_OFF does not stop it. They are freed only when
## the MultiMesh's interpolation goes from on to off. Measured
## (2026-11-29, 1M instances): +192 MB static, +320 MB private; after `drop`
## 64 MB static (one copy stays), the GPU buffer unchanged.
##
## So, for a MultiMesh that is never interpolated: call `drop` after each
## `instance_count` change and fill. The mine world's tile studs and tufts
## held ~57 MB of these (and the pool ~14 MB). A no-op if an engine version
## stops keeping them. Do not use it on a MultiMesh whose instances move with
## physics interpolation.
static func drop(mm: MultiMesh) -> void:
	if mm == null:
		return
	var rid := mm.get_rid()
	RenderingServer.multimesh_set_physics_interpolated(rid, true)
	RenderingServer.multimesh_set_physics_interpolated(rid, false)
