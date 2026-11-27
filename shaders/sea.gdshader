shader_type spatial;
render_mode unshaded, cull_back;
// The water around the quay. Opaque and unshaded on purpose (one cheap pass on an integrated GPU):
// depth is faked from the distance to the quay's rectangle, foam is drawn as moving bands along that same
// distance, and the sun glints are a thresholded highlight on two scrolling noise layers.

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec4 shallow : source_color = vec4(0.22, 0.74, 0.76, 1.0);
uniform vec4 mid : source_color = vec4(0.10, 0.52, 0.72, 1.0);
uniform vec4 deep : source_color = vec4(0.05, 0.30, 0.58, 1.0);
uniform vec4 horizon : source_color = vec4(0.62, 0.80, 0.92, 1.0);
uniform vec4 foam : source_color = vec4(0.97, 0.99, 1.0, 1.0);
uniform vec4 glint : source_color = vec4(1.0, 0.97, 0.86, 1.0);
uniform vec2 quay_half = vec2(60.0, 35.0);
// the land's rectangle is centred here (a headland with sea on every side is not centred on the origin)
uniform vec2 quay_centre = vec2(0.0, 0.0);
uniform vec3 sun_dir = vec3(0.4, 0.6, 0.5);
uniform float glint_energy = 2.6;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float box_dist(vec2 p, vec2 extent) {
	vec2 q = abs(p) - extent;
	return length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0);
}

void fragment() {
	vec2 p = world_pos.xz;
	float d = box_dist(p - quay_centre, quay_half);
	vec2 flow = vec2(TIME * 0.018, TIME * 0.011);
	float n1 = texture(noise_tex, p * 0.035 + flow).r;
	float n2 = texture(noise_tex, p * 0.09 - flow * 1.7 + vec2(0.31, 0.62)).r;
	float chop = n1 * 0.6 + n2 * 0.4;

	// colour by faked depth, in three flat steps with soft joins
	vec3 col = mix(shallow.rgb, mid.rgb, smoothstep(3.0, 9.0, d + (chop - 0.5) * 5.0));
	col = mix(col, deep.rgb, smoothstep(18.0, 42.0, d + (chop - 0.5) * 10.0));
	// lighter patches that drift: reads as swell without moving a vertex
	col += vec3(0.035) * step(0.56, chop);

	// toward the horizon the sea takes the sky's colour (also hides the far edge of the plane)
	float view_dist = length(world_pos - CAMERA_POSITION_WORLD);
	vec3 view_dir = normalize(CAMERA_POSITION_WORLD - world_pos);
	float grazing = pow(1.0 - clamp(view_dir.y, 0.0, 1.0), 5.0);
	col = mix(col, horizon.rgb, clamp(grazing * 0.75 + smoothstep(250.0, 700.0, view_dist) * 0.6, 0.0, 0.92));

	// sun glints: mirror the view about a noise-tilted normal and threshold
	vec3 n = normalize(vec3((n1 - 0.5) * 0.9, 1.0, (n2 - 0.5) * 0.9));
	float spec = pow(max(dot(reflect(-view_dir, n), normalize(sun_dir)), 0.0), 90.0);
	col += glint.rgb * step(0.5, spec) * glint_energy * (1.0 - smoothstep(120.0, 400.0, view_dist));

	// foam: a solid line where the water meets the wall, then two bands that roll in and thin out
	float roll = sin(d * 1.7 - TIME * 1.3 + chop * 5.0);
	float bands = smoothstep(0.78, 0.9, roll) * (1.0 - smoothstep(0.5, 6.5, d));
	float edge = 1.0 - smoothstep(0.25, 0.55, d + (n2 - 0.5) * 0.5);
	// water inside the land's rectangle (a river arm, a moat) is calm: the shore's foam stays at the shore
	col = mix(col, foam.rgb, clamp(edge + bands * 0.85, 0.0, 1.0) * smoothstep(-3.0, -1.5, d));

	ALBEDO = col;
}
