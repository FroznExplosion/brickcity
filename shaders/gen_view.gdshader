shader_type canvas_item;
render_mode unshaded;

// THE 3D VIEW OF A WORLD NOT BUILT (scripts/terrain/gen_view_3d.gd,
// Docs/WorldDesigner.md): a block of the generator's cells in a 3D texture,
// marched cell by cell in the rectangle's own pixels. No mesh and no scene: a
// turn, a cut or a biome switched off is a uniform.
//
// A texel is a cell: rgb its colour, a its kind (terrain_biomes.h PreviewKind).
// x is east, y DOWN from the block's top, z south.

uniform sampler3D cells : filter_nearest, repeat_disable;
uniform vec3 dims = vec3(128.0, 96.0, 128.0);   // cells
uniform vec3 cell_m = vec3(2.8, 1.68, 2.8);     // metres a cell
uniform vec2 turn = vec2(0.785, 0.55);          // yaw, pitch
uniform float zoom_m = 300.0;                   // metres down the view's height
uniform vec2 shift_m = vec2(0.0);
uniform float aspect = 1.0;
uniform bool xray = false;
uniform vec3 clip_lo = vec3(0.0);               // cells sliced off each side
uniform vec3 clip_hi = vec3(0.0);
uniform vec4 brush = vec4(0.0);                 // the brush: middle (metres in the block), radius
uniform int brush_kind = 0;                     // 0 none, 1 a ball, 2 straight down
uniform vec3 brush_rgb = vec3(0.3, 0.9, 1.0);
uniform int shown = 0xFFFF;                     // bit i: cave kind 16 + i
uniform bool show_ores = false;
uniform vec3 cave_rgb[12];
uniform vec4 back : source_color = vec4(0.07, 0.08, 0.1, 1.0);

bool wanted(int kind) {
	return kind >= 16 && ((shown >> (kind - 16)) & 1) == 1;
}

void fragment() {
	float cy = cos(turn.x), sy = sin(turn.x), cp = cos(turn.y), sp = sin(turn.y);
	// The eye looks along d; y is DOWN here, as the cells are.
	vec3 d = vec3(-sy * cp, sp, -cy * cp);
	vec3 r = vec3(cy, 0.0, -sy);
	vec3 u = vec3(sy * sp, cp, cy * sp);        // down the screen
	vec3 size = dims * cell_m;
	vec2 q = (UV - vec2(0.5)) * zoom_m * vec2(aspect, 1.0) + shift_m;
	// Just outside the block: from far off, rounding lost the cut faces.
	vec3 o = size * 0.5 + r * q.x + u * q.y - d * length(size) * 1.5;
	vec3 lo = clip_lo * cell_m, hi = size - clip_hi * cell_m;
	vec3 id = 1.0 / (abs(d) + 1e-6) * sign(d + 1e-9);
	vec3 a = (lo - o) * id, b = (hi - o) * id;
	vec3 mn = min(a, b), mx = max(a, b);
	float t0 = max(mn.x, max(mn.y, mn.z)), t1 = min(mx.x, min(mx.y, mx.z));
	vec3 col = back.rgb;
	if (t0 < t1) {
		vec3 p = o + d * (t0 + 0.002);
		ivec3 clo = ivec3(floor(lo / cell_m + 0.001)), chi = ivec3(ceil(hi / cell_m - 0.001));
		ivec3 c = clamp(ivec3(floor(p / cell_m)), clo, chi - 1);
		ivec3 st = ivec3(sign(id));
		vec3 td = abs(id) * cell_m;
		vec3 tm = ((vec3(c) + max(vec3(st), 0.0)) * cell_m - o) * id;
		int axis = mn.x > mn.y ? (mn.x > mn.z ? 0 : 2) : (mn.y > mn.z ? 1 : 2);
		int cave = 0;
		float inside = 0.0;
		vec3 ghost = vec3(0.0);
		float ghost_a = 0.0;
		float walked = max(t0, 0.0);
		for (int i = 0; i < 480; i++) {
			if (any(lessThan(c, clo)) || any(greaterThanEqual(c, chi))) {
				break;
			}
			vec4 v = texelFetch(cells, c, 0);
			int kind = int(v.a * 255.0 + 0.5);
			float face = axis == 1 ? 1.0 : (axis == 0 ? 0.74 : 0.88);
			bool hit = false;
			vec3 h = v.rgb;
			if (xray) {
				if (wanted(kind)) {
					h = cave_rgb[kind - 16];
					hit = true;
				} else if (kind == 8 || kind == 5 || (kind == 3 && show_ores)) {
					hit = true;
				} else if (ghost_a == 0.0 && kind != 0 && kind < 16) {
					ghost = v.rgb * face;   // the ground's skin, faint over what is under it
					ghost_a = 0.16;
				}
			} else if (kind != 0 && kind < 16) {
				hit = true;
				if (cave > 0 && kind != 8 && kind != 7) {
					h = mix(v.rgb, cave_rgb[cave - 16], cave == 16 ? 0.35 : 0.72);
				} else if (kind == 3 && !show_ores) {
					h = vec3(0.45, 0.43, 0.41);
				}
			} else if (kind >= 16) {
				if (wanted(kind)) {
					cave = kind;
				} else if (cave == 0 && inside == 0.0) {
					h = vec3(0.36, 0.35, 0.34);   // a cave switched off: filled in
					hit = true;
				}
			}
			if (hit) {
				float dark = xray ? clamp(1.08 - float(i) * 0.0035, 0.35, 1.0) : (inside > 0.0 ? clamp(0.72 - inside * 0.018, 0.3, 0.72) : 1.0);   // a hole is darker than the cut round it
				float deep = xray ? 1.0 : 1.0 - 0.35 * float(c.y) / dims.y;
				col = h * face * dark * deep;
				if (kind == 7) {
					col = mix(col, vec3(1.0, 0.86, 0.45), 0.55);
				}
				if (brush_kind > 0) {
					// Where the brush will work: what is inside it, and its edge.
					vec3 away = o + d * walked - brush.xyz;
					if (brush_kind == 2) { away.y = 0.0; }
					float far = length(away) / max(brush.w, 0.01);
					if (far < 1.0) {
						col = mix(col, brush_rgb, far > 0.92 ? 0.85 : 0.38);
					}
				}
				break;
			}
			if (cave > 0) {
				inside += 1.0;
			}
			walked = min(tm.x, min(tm.y, tm.z));
			if (tm.x < tm.y && tm.x < tm.z) { c.x += st.x; tm.x += td.x; axis = 0; }
			else if (tm.y < tm.z) { c.y += st.y; tm.y += td.y; axis = 1; }
			else { c.z += st.z; tm.z += td.z; axis = 2; }
		}
		col = mix(col, ghost, ghost_a);
	}
	COLOR = vec4(col, 1.0);
}
