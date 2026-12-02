shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled;
// Lane vfx (wave 5): the heal zone's ground disc and its low fence (HealZoneFX). UV.x = round the disc 0..1, UV.y =
// metres from the middle / the rule's radius (the fence: height 0..1). COLOR.r = 1 on the fence. The disc's edge is an
// ink line: it stands against sand and grass alike, and is never thinner than a pixel or two on the screen.

uniform float radius = 4.0;
uniform float opened : hint_range(0.0, 1.0) = 1.0; // start beat: how much of the radius is drawn
uniform float closed : hint_range(0.0, 1.0) = 0.0; // end beat
uniform float pulse : hint_range(-1.0, 1.0) = -1.0; // a heal tick's ring runs out; < 0: none
uniform float clock = 0.0;
uniform float edge_px = 1.6; // the least width of the edge's ink line, pixels
uniform vec4 band : source_color = vec4(0.2, 0.5, 1.0, 1.0);
uniform vec4 core : source_color = vec4(0.95, 1.0, 0.9, 1.0);
uniform vec4 leaf : source_color = vec4(0.31, 0.82, 0.35, 1.0);
uniform vec4 ink : source_color = vec4(0.047, 0.1, 0.07, 1.0);

varying float fence;

void vertex() {
	fence = COLOR.r;
	vec3 v = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	VERTEX = v * (1.0 - 0.06 / max(0.5, length(v))); // 6 cm nearer the lens: uneven ground does not eat it
	MODELVIEW_MATRIX = mat4(1.0);
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	float a = UV.x;
	vec4 c = vec4(0.0);
	if (fence > 0.5) { // a flat faint ribbon in the team's colour, two steps, no humps and no ink
		c = vec4(band.rgb, (UV.y < 0.5 ? 0.26 : 0.12) * step(0.99, opened) * (1.0 - closed));
	} else {
		float shown = radius * opened;
		float rm = UV.y * radius;
		float px = max(fwidth(rm), 0.0005);
		float from_edge = shown - rm;
		float line = max(0.08, edge_px * px);
		float wide = max(0.26, 2.4 * px);
		float keep = 1.0;
		if (closed > 0.0) { // the edge breaks into shorter and shorter dashes
			keep = step(abs(fract(a * 16.0) - 0.5), 0.5 * (1.0 - closed));
		}
		if (from_edge > 0.0) {
			c = vec4(leaf.rgb, 0.2 * (1.0 - closed)); // the floor, two flat steps
			if (fract(a * 16.0 + clock * 0.05) < 0.5) {
				c.a *= 0.45;
			}
			float spin = fract(a * 9.0 + clock * 0.06) - 0.5; // nine plus signs walk round
			vec2 q = abs(vec2(spin / 9.0 * 6.2832 * rm, rm - radius * 0.62));
			float plus = min(max(q.x / 0.15, q.y / 0.055), max(q.y / 0.15, q.x / 0.055));
			if (closed < 0.5 && plus < 1.0) {
				c = vec4(core.rgb, 1.0);
			} else if (closed < 0.5 && plus < 1.0 + clamp(8.0 * px, 0.4, 1.2)) {
				c = vec4(ink.rgb, 1.0);
			}
			if (pulse >= 0.0) { // a heal tick: an inked band runs from the pot to the edge
				float at = abs(rm - radius * pulse);
				float w = max(0.2 * (1.0 - 0.5 * pulse), 1.5 * px);
				if (at < w) {
					c = vec4(core.rgb, 1.0);
				} else if (at < w + line) {
					c = vec4(leaf.rgb, 1.0);
				}
			}
			float e = from_edge;
			if (keep > 0.5) {
				if (e < line) {
					c = vec4(ink.rgb, 1.0);
				} else if (e < line + wide) {
					c = vec4(band.rgb, 1.0);
				} else if (e < line + wide * 1.5) {
					c = vec4(core.rgb, 1.0);
				} else if (e < line * 1.6 + wide * 1.5) {
					c = vec4(ink.rgb, 1.0);
				}
			}
		}
	}
	if (c.a < 0.02) {
		discard;
	}
	ALBEDO = c.rgb;
	ALPHA = c.a;
}
