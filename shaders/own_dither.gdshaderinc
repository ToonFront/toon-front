// Own-view lens (scripts/own_view.gd, feature ownview 2026-11-24). Only the local player's own meshes get own_lens > 0, and
// only while their own camera is current and framing cannot keep them off the crosshair (the gun tip, the role prop,
// the body while it crouches, rolls, mantles or is in the air). Round the crosshair the lensed meshes thin out with
// distance: nothing is kept inside the aim ring (OWN_LENS_IN screen heights), everything from own_lens_out on, a smooth
// ramp between. The pattern is interleaved gradient noise on the pixel grid: screen-stable and without the grid look of
// an ordered dither. The lens is round, so a backend that flips the screen's Y draws the same mask.
// tests/lib/own_view_probe.gd weights each lensed pixel by own_lens_keep(). own_lens = 0 (the default) changes nothing.
uniform float own_lens = 0.0;
uniform float own_alpha_floor = 0.0; // the gun outline's floor (OwnView.GUN_OUTLINE_FLOOR); the alpha variant only
uniform float own_lens_out = 0.12; // OWN_LENS_OUT; wider while crouched (OwnView.CROUCH_LENS_OUT)

const float OWN_LENS_IN = 0.04;

float own_lens_keep(float r) {
	return smoothstep(OWN_LENS_IN, own_lens_out, r);
}

// The gun's alpha copy (OwnView.ALPHA_CALL, item 7): the same kept share, drawn as a soft fade instead of the noise.
float own_alpha(vec2 screen_uv, vec2 viewport, float ortho) {
	if (own_lens <= 0.0 || ortho > 0.5) {
		return 1.0;
	}
	vec2 d = screen_uv - vec2(0.5);
	float r = length(vec2(d.x * viewport.x / viewport.y, d.y));
	return mix(1.0, own_lens_keep(r), own_lens);
}

// The gun's outline copy (OwnView.ALPHA_CALL_OUTLINE, item 7): it draws where the fill fades, up to own_alpha_floor, and
// never inside the aim ring (OWN_LENS_IN, eased over OWN_RING_EASE): the faded gun is a line drawing round the crosshair.
const float OWN_RING_EASE = 0.02;
float own_outline_alpha(vec2 screen_uv, vec2 viewport, float ortho) {
	if (own_lens <= 0.0 || ortho > 0.5) {
		return 0.0;
	}
	vec2 d = screen_uv - vec2(0.5);
	float r = length(vec2(d.x * viewport.x / viewport.y, d.y));
	return own_alpha_floor * (1.0 - own_alpha(screen_uv, viewport, ortho)) * smoothstep(OWN_LENS_IN, OWN_LENS_IN + OWN_RING_EASE, r);
}

// ortho = PROJECTION_MATRIX[3][3]: 1 in an orthographic pass (the sun's shadow map), where the screen lens means
// nothing: the own unit keeps its full shadow.
bool own_dropped(vec2 screen_uv, vec2 frag, vec2 viewport, float ortho) {
	if (own_lens <= 0.0 || ortho > 0.5) {
		return false;
	}
	vec2 d = screen_uv - vec2(0.5);
	float r = length(vec2(d.x * viewport.x / viewport.y, d.y));
	if (r >= own_lens_out) {
		return false;
	}
	float keep = mix(1.0, own_lens_keep(r), own_lens);
	float noise = fract(52.9829189 * fract(dot(floor(frag), vec2(0.06711056, 0.00583715))));
	return noise >= keep;
}
