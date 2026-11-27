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
