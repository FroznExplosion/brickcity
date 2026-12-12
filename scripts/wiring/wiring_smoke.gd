class_name WiringSmoke
extends RefCounted
## Smoke (Docs/MineWiring.md 40.3, 42.6). Never names MineWiring: `w` is the
## wiring, untyped. `w.smokes`: [{"box": AABB (terrain frame), "until": tick}].


## Does smoke stand across the line from `from` to `to` (terrain frame)?
static func blocks(w, from: Vector3, to: Vector3) -> bool:
	for s in w.smokes:
		if (s.box as AABB).intersects_segment(from, to):
			return true
	return false
