shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;
// Additive glow for tracers, muzzle flashes and impact flashes. `tint.a` is the fade; values above 1 in
// `energy` push the core past the glow threshold. UV.x runs tail (0) to head (1) on a tracer.

uniform sampler2D shape_tex : hint_default_white, filter_linear_mipmap;
uniform float energy = 3.0;
uniform bool taper = false;
uniform bool billboard = false;
// A plain uniform, not an instance uniform: the Compatibility renderer (the web build) has none. Each node that
// glows owns a copy of the material (FxKit.own_glow) and sets its colour there.
uniform vec4 tint : source_color = vec4(1.0, 0.86, 0.35, 1.0);

void vertex() {
	if (billboard) {
		// face the camera, keep the node's scale
		mat4 facing = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
		facing = facing * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0), vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0), vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0), vec4(0.0, 0.0, 0.0, 1.0));
		MODELVIEW_MATRIX = facing;
		MODELVIEW_NORMAL_MATRIX = mat3(facing);
	}
}

void fragment() {
	float shape = texture(shape_tex, UV).r;
	float along = taper ? smoothstep(0.0, 0.85, UV.x) * (1.0 - smoothstep(0.5, 1.0, abs(UV.y - 0.5) * 2.0)) : 1.0;
	ALBEDO = tint.rgb * energy;
	ALPHA = clamp(tint.a * shape * along, 0.0, 1.0);
}
