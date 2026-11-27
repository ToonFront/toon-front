shader_type spatial;
render_mode unshaded, cull_front;
// Inverted-hull outline with a constant width on screen. Used as a material overlay on the characters in their
// team colour: it tells Bluejacket from Crimson at any range without repainting the model underneath.

uniform vec4 outline_color : source_color = vec4(0.1, 0.3, 1.0, 1.0);
uniform float width_px : hint_range(0.0, 8.0) = 2.5;
uniform float energy = 1.0;

void vertex() {
	vec4 clip = PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0));
	vec3 n_view = MODELVIEW_NORMAL_MATRIX * NORMAL;
	vec2 n_clip = (PROJECTION_MATRIX * vec4(n_view, 0.0)).xy;
	float len = length(n_clip);
	if (len > 0.00001) {
		clip.xy += (n_clip / len) * (width_px * 2.0 / VIEWPORT_SIZE) * clip.w;
	}
	POSITION = clip;
}

void fragment() {
	ALBEDO = outline_color.rgb * energy;
}
