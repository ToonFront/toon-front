// The toon read every surface in the game shares: two flat bands of direct light with a narrow soft edge,
// shadows cut in at full strength, and the sky's ambient filling the dark side (the engine adds that).
// Include it and call toon_diffuse() from light().

uniform float band_soft : hint_range(0.005, 0.5) = 0.05;
uniform float band_split : hint_range(0.0, 1.0) = 0.55;
uniform float highlight : hint_range(0.0, 1.0) = 0.22;

vec3 toon_diffuse(vec3 n, vec3 l, float attenuation, vec3 light_color) {
	float ndl = dot(n, l);
	// the terminator sits a little inside the lit side: faces the sun only grazes go to the shade band, where
	// the shadow map's stair-steps cannot show
	float lit = smoothstep(0.06, 0.06 + band_soft * 2.0, ndl);
	float top = smoothstep(band_split - band_soft, band_split + band_soft, ndl);
	float bands = lit * (1.0 - highlight) + top * highlight;
	return light_color * (bands * attenuation / PI);
}

// Cloud shade (lane sky, 2026-12-01): soft, slow shade drifting over ground, kit and units alike. One global set
// (project.godot [shader_globals]; scripts/sky/sky_driver.gd sets it from the match clock):
// sky_cloud = (drift x, drift z in metres, 1 / tile size in metres, how much of the sun a cloud takes; 0 = no clouds).
// It takes from the sun's toon term only: light() subtracts sky_cloud_cut() after toon_diffuse(). Never the ambient,
// the outline or a glow, and a surface already in the sun's shadow loses nothing (ATTENUATION holds the shadow).
global uniform vec4 sky_cloud;
global uniform sampler2D sky_cloud_tex : filter_linear, repeat_enable;

// How much cloud stands between this point and the sun (0 clear, 1 under a cloud's middle). The shade falls along
// the sun's way, so a wall and the ground at its foot share one cloud.
float sky_cloud_cover(vec3 world, vec3 to_sun) {
	vec2 p = world.xz - to_sun.xz * (world.y / max(to_sun.y, 0.2));
	return smoothstep(0.44, 0.7, textureLod(sky_cloud_tex, (p + sky_cloud.xy) * sky_cloud.z, 0.0).r);
}

// The part of the sun's toon term a cloud takes away (light(): DIFFUSE_LIGHT -= sky_cloud_cut(...))
vec3 sky_cloud_cut(vec3 world, vec3 n, vec3 l, float attenuation, vec3 light_color, bool directional, mat4 inv_view) {
	if (!directional || sky_cloud.w <= 0.0) {
		return vec3(0.0);
	}
	return toon_diffuse(n, l, attenuation, light_color) * (sky_cloud.w * sky_cloud_cover(world, mat3(inv_view) * l));
}

// Point and spot lights (blasts, gun flashes, lanterns; lane lamps). light() calls it when !LIGHT_IS_DIRECTIONAL, so
// the sun's path above stays as it was. The reach is drawn as flat discs, not a smooth falloff that greys colours: the
// engine's attenuation (the game's lights set omni_attenuation 0: 1 at the light, 0 at its range) is cut into a full
// band above LAMP_INNER and a half band above LAMP_OUTER, each with a narrow edge; the face's turn to the light uses
// the sun's lit band without its highlight; a light base colour takes less of it (LAMP_BRIGHT_CUT; the parameter is base_col, not albedo: in toon.gdshader that name is a uniform, and Forward+ fails the shader on the clash). LampLook (scripts/lamps/lamp_look.gd) keeps the same two numbers.
const float LAMP_INNER = 0.62;
const float LAMP_OUTER = 0.18;
const float LAMP_EDGE = 0.04;
const float LAMP_HALF = 0.45;
const float LAMP_BRIGHT_CUT = 0.7;

vec3 toon_point(vec3 n, vec3 l, float attenuation, vec3 light_color, vec3 base_col) {
	float face = smoothstep(0.0, 0.12, dot(n, l));
	float outer = smoothstep(LAMP_OUTER - LAMP_EDGE, LAMP_OUTER + LAMP_EDGE, attenuation);
	float inner = smoothstep(LAMP_INNER - LAMP_EDGE, LAMP_INNER + LAMP_EDGE, attenuation);
	// a light colour adds less: skin and sand in the sun must not bleach past the KO ring's gold
	float keep = 1.0 - LAMP_BRIGHT_CUT * smoothstep(0.3, 0.8, dot(base_col, vec3(0.2126, 0.7152, 0.0722)));
	return light_color * (face * keep * mix(LAMP_HALF * outer, 1.0, inner) / PI);
}
