shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;
// Feature slapstick: the kill gag's flat shapes (KillGags), all in one MultiMesh and one draw call. A quad faces the
// camera at its instance's place and scale; INSTANCE_CUSTOM.x picks the shape (0 a toon dust blob, 1 the four-point
// "ping" star), INSTANCE_CUSTOM.y rolls it, INSTANCE_CUSTOM.z is the blob's cell of the atlas's puff row (the
// outlined toon puff SentPacking's puffs wear, 2026-11-25). The instance colour is the tint and the fade.

uniform sampler2D atlas : source_color, filter_linear_mipmap, hint_default_white;
uniform bool use_atlas = false;
uniform ivec2 grid = ivec2(8, 6);
uniform int puff_row = 1;
// The star's ink rim (main's reviewed note, 2026-11-25: every toon shape has an outline; the bone star faded into a pale
// wall at 40 m): the starch puff's own ink (KillGags.INK), rim_px wide at a 720-pixel-high view, scaled with the view
uniform vec4 ink : source_color = vec4(0.082, 0.161, 0.192, 1.0);
uniform float rim_px = 2.0;

varying float shape;
varying float cell;

void vertex() {
	float size = length(MODEL_MATRIX[0].xyz);
	float c = cos(INSTANCE_CUSTOM.y);
	float s = sin(INSTANCE_CUSTOM.y);
	vec2 p = vec2(VERTEX.x * c - VERTEX.y * s, VERTEX.x * s + VERTEX.y * c) * size;
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	VERTEX = vec3(p, 0.0);
	shape = INSTANCE_CUSTOM.x;
	cell = INSTANCE_CUSTOM.z;
}

void fragment() {
	vec2 q = abs(UV * 2.0 - 1.0);
	float blob = 1.0 - smoothstep(0.86, 1.0, length(q));
	float f = sqrt(q.x) + sqrt(q.y);
	float px = max(fwidth(f), 1e-4); // f per screen pixel
	float star = 1.0 - smoothstep(0.96 - px, 0.96 + px, f);
	float rim = smoothstep(0.96 - (rim_px * VIEWPORT_SIZE.y / 720.0 + 1.0) * px, 0.96 - rim_px * VIEWPORT_SIZE.y / 720.0 * px, f);
	vec4 puff = vec4(1.0, 1.0, 1.0, blob);
	if (use_atlas) {
		vec2 at = (vec2(floor(cell + 0.5), float(puff_row)) + UV) / vec2(grid);
		puff = texture(atlas, at);
	}
	float is_star = step(0.5, shape);
	ALBEDO = mix(COLOR.rgb * mix(puff.rgb, vec3(1.0), is_star), ink.rgb, rim * is_star);
	ALPHA = COLOR.a * mix(puff.a, star, is_star);
}
