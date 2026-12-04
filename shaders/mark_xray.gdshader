shader_type spatial;
render_mode unshaded, cull_front, depth_test_disabled, blend_mix;
// Lane deadeye: a marked foe seen THROUGH cover (scripts/roles/mark_cue.gd). The same inverted hull as outline.gdshader
// with the depth test off: two passes, a wide bright hull first and a hull of width 0 in a dim tone over it, leave a
// bright outline round a dim shape. MarkCue puts the pair on a unit only while cover hides it from the camera.

uniform vec4 mark_color : source_color = vec4(1.0, 0.85, 0.54, 1.0);
uniform float width_px : hint_range(0.0, 8.0) = 3.0;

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
	ALBEDO = mark_color.rgb;
	ALPHA = mark_color.a;
}
