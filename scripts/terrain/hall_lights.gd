extends Node3D

## A glow in the design's big halls (Docs/WorldDesigner.md 9): daylight reaches
## some five metres into a cave, so a hall a ship sails into was black past its
## opening. A room of the design with `light` over 0 gets a few soft lights under
## its roof, on while the eye is near. Made when the world is, nothing a frame.
##
## Preloaded by path.

const REACH := 150.0        ## metres: on within this of the eye
const MOST := 14

var _lights: Array[OmniLight3D] = []
var _in := 0.0


func open(design: Dictionary) -> void:
	for o: OmniLight3D in _lights:
		o.queue_free()
	_lights.clear()
	for t: Dictionary in design.get("tunnels", []):
		var k := float(t.get("light", 0.0))
		if str(t.get("op", "")) != "room" or k <= 0.0:
			continue
		var n := floori(t.pts.size() / 3.0)
		for i in range(1, n):
			var a := Vector3(float(t.pts[i * 3 - 3]) * 0.35, float(t.pts[i * 3 - 1]), float(t.pts[i * 3 - 2]) * 0.35)
			var b := Vector3(float(t.pts[i * 3]) * 0.35, float(t.pts[i * 3 + 2]), float(t.pts[i * 3 + 1]) * 0.35)
			if i == 1 and n > 2:
				continue   # out in front of the opening
			var r := maxf(float(t.rs[i - 1]), float(t.rs[i]))
			var h := minf(float(t.hs[i - 1]), float(t.hs[i]))
			var many := clampi(ceili(a.distance_to(b) / (r * 1.6)), 1, 4)
			for j in many:
				if _lights.size() >= 60:
					return
				var o := OmniLight3D.new()
				o.position = a.lerp(b, (j + 0.5) / many) + Vector3.UP * h * 0.62
				o.omni_range = maxf(r, h) * 2.1
				o.omni_attenuation = 0.8
				o.shadow_enabled = false
				o.light_specular = 0.15
				o.light_color = Color(0.62, 0.86, 1.0) if bool(t.get("sea", false)) else Color(1.0, 0.88, 0.72)
				o.light_energy = k * 1.3
				o.visible = false
				add_child(o)
				_lights.append(o)


func follow(eye: Vector3, delta: float) -> void:
	_in -= delta
	if _in > 0.0 or _lights.is_empty():
		return
	_in = 0.3
	var near: Array = []
	for o: OmniLight3D in _lights:
		var d := o.position.distance_to(eye) - o.omni_range
		if d < REACH:
			near.append([d, o])
	near.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var on := {}
	for e: Array in near.slice(0, MOST):
		on[e[1]] = true
	for o: OmniLight3D in _lights:
		o.visible = on.has(o)
