shader_type spatial;
render_mode cull_disabled, unshaded;
// A flag's cloth for the story shorts: fixed at the pole (UV.x = 0), waving more towards its free edge. The wave
// runs on `clock` (the scene's own time, set by the director), not on TIME: a frame is a pure function of time.

uniform vec4 albedo : source_color = vec4(0.15, 0.35, 0.85, 1.0);
uniform float clock = 0.0;
uniform float wave = 0.16;
uniform float trim = 1.0; // 0: plain cloth, 1: white border and star
uniform float emblem = 1.0;

varying float slope;

void vertex() {
	float w = UV.x;
	float a = UV.x * 6.5 - clock * 7.0 + UV.y * 1.3;
	VERTEX.z += sin(a) * wave * w + sin(a * 0.43 + 1.7) * wave * 0.5 * w;
	VERTEX.y += sin(UV.x * 3.0 - clock * 4.0) * 0.05 * w - 0.06 * w * w;
	slope = cos(a) * w;
}

// 1 inside a five-pointed star of outer radius r around the origin (p.y up); rf sets how deep the notches are
float star(vec2 p, float r, float rf) {
	const vec2 k1 = vec2(0.809016994375, -0.587785252292);
	const vec2 k2 = vec2(-0.809016994375, -0.587785252292);
	p.x = abs(p.x);
	p -= 2.0 * max(dot(k1, p), 0.0) * k1;
	p -= 2.0 * max(dot(k2, p), 0.0) * k2;
	p.x = abs(p.x);
	p.y -= r;
	vec2 ba = rf * vec2(-k1.y, k1.x) - vec2(0.0, 1.0);
	float h = clamp(dot(p, ba) / dot(ba, ba), 0.0, r);
	float d = length(p - ba * h) * sign(p.y * ba.x - p.x * ba.y);
	return 1.0 - smoothstep(-0.008, 0.008, d);
}

void fragment() {
	// two flat tones, as the toon light bands do: the folds that turn away are darker
	float band = smoothstep(-0.12, 0.12, slope);
	// a white border and a white star: the cloth reads against a blue sky as well as against a wall
	vec2 uv = UV;
	float border = 1.0 - step(0.07, uv.y) * step(uv.y, 0.93) * step(0.045, uv.x) * step(uv.x, 0.955);
	float mark = max(border, star((uv - vec2(0.5)) * vec2(1.5, -1.0), 0.34, 0.42) * emblem);
	vec3 colour = mix(albedo.rgb, vec3(0.96, 0.96, 0.93), mark * trim);
	ALBEDO = colour * mix(0.62, 1.08, band);
}
