// KINETIC PARTS TURNING (Docs/MineKinetics.md 3): a part's turning meshes
// are turned here, about their local +Y (the part's axis), by
// a0 + rpm * (kinetic_time - t0). The CPU sets the three instance uniforms
// only when a part's speed changes (the angle carried over, so it never
// jumps) and the one global time once a frame (Kinetics). No part costs
// the CPU a frame.
shader_type spatial;

global uniform float kinetic_time;
instance uniform float spin_rpm = 0.0;
instance uniform float spin_a0 = 0.0;
instance uniform float spin_t0 = 0.0;
uniform vec4 albedo : source_color = vec4(0.6, 0.6, 0.62, 1.0);
uniform float roughness : hint_range(0.0, 1.0) = 0.5;
uniform float metallic : hint_range(0.0, 1.0) = 0.3;

void vertex() {
	float a = spin_a0 + spin_rpm * (kinetic_time - spin_t0) * 0.10471975512;   // TAU / 60
	float c = cos(a);
	float s = sin(a);
	VERTEX = vec3(c * VERTEX.x + s * VERTEX.z, VERTEX.y, -s * VERTEX.x + c * VERTEX.z);
	NORMAL = vec3(c * NORMAL.x + s * NORMAL.z, NORMAL.y, -s * NORMAL.x + c * NORMAL.z);
}

void fragment() {
	ALBEDO = albedo.rgb;
	ROUGHNESS = roughness;
	METALLIC = metallic;
}
