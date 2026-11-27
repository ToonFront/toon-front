shader_type spatial;
// The soft dark blob under a kit piece or a unit: a flat quad just above the ground, darkest in the middle and
// gone at its rim. Unshaded, never in the depth buffer, casts nothing.
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;

uniform vec4 tone : source_color = vec4(0.05, 0.08, 0.16, 1.0);
uniform float strength : hint_range(0.0, 1.0) = 0.5;
// How much of the quad's middle is at full strength (the rest fades out)
uniform float core : hint_range(0.0, 0.9) = 0.45;

void fragment() {
	vec2 from_centre = abs(UV - 0.5) * 2.0;
	float out_of_core = length(max(from_centre - vec2(core), vec2(0.0))) / (1.0 - core);
	float fade = 1.0 - smoothstep(0.0, 1.0, out_of_core);
	ALBEDO = tone.rgb;
	ALPHA = strength * fade;
}
