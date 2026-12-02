shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled;
// Lane vfx (wave 5): every flat toon shape of every effect (ToonFX), in one MultiMesh and one draw call. A shape is
// drawn from a field f (0 at its edge, -1 at its middle): an ink rim, then the rim colour, then the core colour. No
// glow, no gradient. No per-instance shader variable (the web renderer has none): all a shape needs is in its instance data.
//   COLOR         x how it faces (0 the camera, 1 along its X axis, 2 flat in its own plane), y ink width (pixels at
//                 a 1080-pixel-high view), z 1 = the player's own (it stays out of the crosshair's circle), w how deep the
//                 core starts (f < -w)
//   INSTANCE_CUSTOM x shape, y age 0..1, z seed 0..1, w palette row (RAW = the sheet's own colours) + 32 * cell

uniform sampler2D atlas : source_color, filter_linear_mipmap, hint_default_white;
uniform vec4 pal[24] : source_color; // 3 a row: core, rim, ink
uniform vec2 clear_at = vec2(0.5); // the crosshair, as a share of the view

const float RAW = 31.0;
const float HOT = 1.5; // a core is drawn this bright, over the tone curve's knee: cream, not grey
const float HOT_ROWS = 4.5; // of the guns' and the hits' palette rows (0-4); smoke, dust and heals are not light
const float INK_CAP = 0.4; // the ink ends here, however small the shape is: the colour is what is seen far off

varying flat float shape;
varying flat float age;
varying flat float seed;
varying flat float row;
varying flat float cell;
varying flat float ink_px;
varying flat float own;
varying flat float core_at;

void vertex() {
	shape = INSTANCE_CUSTOM.x;
	age = INSTANCE_CUSTOM.y;
	seed = INSTANCE_CUSTOM.z;
	row = mod(INSTANCE_CUSTOM.w, 32.0);
	cell = floor(INSTANCE_CUSTOM.w / 32.0);
	ink_px = COLOR.y;
	own = COLOR.z;
	core_at = COLOR.w;
	vec3 at = (VIEW_MATRIX * MODEL_MATRIX[3]).xyz;
	float w = length(MODEL_MATRIX[0].xyz);
	float h = length(MODEL_MATRIX[1].xyz);
	if (COLOR.x < 0.5) {
		float turn = seed * 6.2832;
		vec2 p = VERTEX.xy * vec2(w, h);
		VERTEX = at + vec3(p.x * cos(turn) - p.y * sin(turn), p.x * sin(turn) + p.y * cos(turn), 0.0);
		MODELVIEW_MATRIX = mat4(1.0);
	} else if (COLOR.x < 1.5) {
		vec3 along = mat3(VIEW_MATRIX) * MODEL_MATRIX[0].xyz;
		vec3 side = cross(along, normalize(at));
		side = length(side) > 0.0001 ? normalize(side) : vec3(1.0, 0.0, 0.0);
		VERTEX = at + along * VERTEX.x + side * VERTEX.y * h;
		MODELVIEW_MATRIX = mat4(1.0);
	}
	NORMAL = vec3(0.0, 0.0, 1.0);
}

float hash(float n) {
	return fract(sin(n * 127.1 + seed * 311.7) * 43758.5453);
}

// A star of n points, inner = how deep the valleys are; each point its own length
float star(vec2 p, float n, float inner) {
	float turn = atan(p.y, p.x) / 6.2832 + 0.5;
	float k = floor(turn * n);
	float off = abs(fract(turn * n) - 0.5) * 2.0;
	float reach = mix(0.72, 1.0, hash(mod(k, n)));
	float edge = mix(reach, inner, pow(off, 0.62));
	return length(p) / edge - 1.0;
}

// A spindle along x from -1 to 1, thickest at `mid`
float spindle(vec2 p, float mid) {
	float x = p.x;
	float wide = x < mid ? (x + 1.0) / (mid + 1.0) : (1.0 - x) / (1.0 - mid);
	wide = max(wide, 0.0001);
	return abs(p.y) / wide - 1.0;
}

void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	p.y = -p.y;
	float f = 1.0;
	bool sheet = false;
	float fade = smoothstep(0.45, 1.0, age); // the last stage: a star opens up, a shard thins, a ring breaks
	if (shape < 0.5) { // star, 5 to 7 points
		f = star(p, 5.0 + floor(seed * 2.99), 0.4);
		f = max(f, fade > 0.0 ? 1.0 - length(p) / max(0.001, fade * 0.6) : -1.0);
	} else if (shape < 1.5) { // tongue of fire: along x, with two side licks
		float t = clamp(p.x * 0.5 + 0.5, 0.0, 1.0);
		float wide = (0.95 * sqrt(t) * pow(1.0 - t, 0.75) * 1.55 + 0.10 * sin(t * 19.0 + seed * 9.0) * (1.0 - t)) * (1.0 - 0.75 * fade);
		f = abs(p.y) / max(wide, 0.02) - 1.0;
	} else if (shape < 2.5) { // ring, breaking into arcs
		float thick = mix(0.16, 0.05, age);
		float arc = fract(atan(p.y, p.x) / 6.2832 * 6.0 + seed);
		f = abs(length(p) - (1.0 - thick)) / thick - 1.0;
		f = max(f, age > 0.4 ? abs(arc - 0.5) / max(0.02, 0.5 * (1.0 - fade)) - 1.0 : -1.0);
	} else if (shape < 3.5) { // shard: a wedge, its head forward
		f = spindle(vec2(p.x, p.y / max(0.08, 1.0 - fade)), 0.45);
	} else if (shape < 4.5) { // streak: a long taper, the tail goes first
		float x = (p.x - (-1.0 + 2.0 * age)) / max(0.02, 2.0 - 2.0 * age) * 2.0 - 1.0;
		f = x < -1.0 ? 1.0 : spindle(vec2(x, p.y), 0.8);
	} else if (shape < 5.5) { // one cell of the atlas
		sheet = true;
	} else if (shape < 6.5) { // bullet hole
		f = star(p, 7.0, 0.5);
	} else if (shape < 7.5) { // plus sign
		vec2 q = abs(p);
		f = min(max(q.x / 0.95, q.y / 0.36), max(q.y / 0.95, q.x / 0.36)) - 1.0;
	} else { // arcs: three of uneven length, thin at their ends
		float turn = (atan(p.y, p.x) / 6.2832 + 0.5) * 3.0;
		float k = floor(turn);
		float reach = mix(0.16, 0.36, hash(mod(k, 3.0))) * (1.0 - 0.7 * fade);
		float along = abs(fract(turn) - 0.5 + (hash(mod(k, 3.0) + 7.0) - 0.5) * 0.2) / reach;
		float thick = 0.17 * sqrt(max(0.0, 1.0 - along)) * (1.0 - 0.5 * age);
		f = along < 1.0 ? abs(length(p) - 0.8) / max(thick, 0.0005) - 1.0 : 1.0;
	}
	float px = max(fwidth(f), 0.0001);
	float ink_w = ink_px * max(0.5, VIEWPORT_SIZE.y / 1080.0);
	int base = int(row + 0.5) * 3;
	vec3 colour;
	float alpha;
	if (sheet) {
		vec2 grid = vec2(8.0, 6.0);
		vec2 at = vec2(mod(cell, 8.0), floor(cell / 8.0));
		vec2 uv = (at + clamp(UV, 0.02, 0.98)) / grid;
		vec4 tex = texture(atlas, uv);
		alpha = smoothstep(0.35, 0.6, tex.a);
		colour = tex.rgb;
		if (row < RAW - 0.5) { // two flat steps of this palette, and an ink rim grown from the sprite's own edge
			vec2 step_uv = fwidth(UV) * ink_w;
			float grown = tex.a;
			for (int i = 0; i < 8; i++) {
				float a = float(i) * 0.7854;
				vec2 q = clamp(UV + vec2(cos(a), sin(a)) * step_uv, 0.02, 0.98);
				grown = max(grown, texture(atlas, (at + q) / grid).a);
			}
			colour = tex.b > 0.55 ? pal[base].rgb : pal[base + 1].rgb;
			colour = mix(pal[base + 2].rgb, colour, alpha);
			alpha = smoothstep(0.35, 0.6, grown);
		}
	} else {
		float inside = -f / px; // pixels in from the edge
		alpha = clamp(inside + 0.5, 0.0, 1.0) * step(f, 0.35); // where f jumps (a tip, a seam) fwidth is no distance
		alpha *= clamp(2.0 / px, 0.0, 1.0); // thinner than a pixel: its share of that pixel, not a full line
		float ink = max(1.0 - smoothstep(ink_w - 0.5, ink_w + 0.5, inside), 0.0);
		ink *= step(-INK_CAP, f);
		colour = f < -core_at ? pal[base].rgb * (row < HOT_ROWS ? HOT : 1.0) : pal[base + 1].rgb;
		colour = mix(colour, pal[base + 2].rgb, ink);
	}
	if (own > 0.5 && distance(SCREEN_UV * vec2(VIEWPORT_SIZE.x / VIEWPORT_SIZE.y, 1.0), clear_at * vec2(VIEWPORT_SIZE.x / VIEWPORT_SIZE.y, 1.0)) < 0.03) {
		alpha = 0.0;
	}
	if (alpha < 0.02) {
		discard;
	}
	ALBEDO = colour;
	ALPHA = alpha;
}
