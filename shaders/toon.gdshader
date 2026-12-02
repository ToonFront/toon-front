shader_type spatial;
// Flat-ish toon material for props, walls, weapons and characters: colour (and an optional texture),
// banded light, no specular, an optional fresnel rim that lifts a shape off the background.
#include "res://shaders/toon_light.gdshaderinc"

uniform vec4 albedo : source_color = vec4(1.0);
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable, hint_default_white;
// Lifts a dark texture without washing out its light parts: colour = texture ^ albedo_gamma (below 1 lifts)
uniform float albedo_gamma : hint_range(0.3, 1.5) = 1.0;
// A raised shade band: this share of the surface colour shows even where no light reaches (characters use it, so
// a unit in shadow still reads as a unit)
uniform float shade_fill : hint_range(0.0, 1.0) = 0.0;
// World-kit models only (KitPiece sets it): the kit's palette texture has two rows, and a face whose UV sits in the
// top one (UV.y < 0.5: lantern glass, lit windows) glows with this much of its own colour. Leave it at 0 for any
// other model: a character's or a weapon's UVs use the whole texture.
uniform float palette_glow : hint_range(0.0, 4.0) = 0.0;
// The painted layer (the world kit wears it, so flat palette colour and a hero prop's baked texture read as one
// hand): a low-contrast brush noise in world space, faces that look up a little lighter than faces that look down,
// and the foot of the model a little darker than its top. 0 is off; nothing here needs a texture.
uniform float paint : hint_range(0.0, 1.0) = 0.0;
// Hero props (a baked texture): pulls the texture toward a blurred copy of itself (less busy detail) and toward
// grey (less saturation), so it sits beside the palette pieces. 0 and 1 leave it as baked.
uniform float tex_soften : hint_range(0.0, 1.0) = 0.0;
uniform float tex_saturation : hint_range(0.0, 1.5) = 1.0;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform float normal_strength : hint_range(0.0, 2.0) = 0.0;
uniform vec4 rim_color : source_color = vec4(1.0, 0.96, 0.86, 1.0);
uniform float rim_amount : hint_range(0.0, 1.0) = 0.0;
uniform float rim_power : hint_range(0.5, 8.0) = 3.0;
// Darkens the lowest part of a tall prop a little, so it sits on the ground instead of floating
uniform float ground_shade : hint_range(0.0, 1.0) = 0.0;
uniform float ground_shade_height = 1.0;
// Course lines in world space: planks on a deck, courses on a wall. `stripe_period` is their spacing in metres
// along `stripe_axis`; 0 switches them off.
uniform float stripe_period = 0.0;
uniform vec3 stripe_axis = vec3(0.0, 1.0, 0.0);
uniform float stripe_dark : hint_range(0.0, 1.0) = 0.14;
// Joints across the courses (paving stones, a net): their spacing along `stripe_cross_axis`, 0 off; `stripe_bond`
// shifts every other course by that share of a stone
uniform float stripe_cross_period = 0.0;
uniform vec3 stripe_cross_axis = vec3(0.0, 0.0, 1.0);
uniform float stripe_bond : hint_range(0.0, 1.0) = 0.0;

varying vec3 world_pos;
varying vec3 world_normal;
varying float local_y;

float paint_hash(vec3 p) {
	p = fract(p * 0.3183099 + 0.1);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

// value noise, 0..1
float paint_noise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(paint_hash(i), paint_hash(i + vec3(1.0, 0.0, 0.0)), f.x), mix(paint_hash(i + vec3(0.0, 1.0, 0.0)), paint_hash(i + vec3(1.0, 1.0, 0.0)), f.x), f.y),
		mix(mix(paint_hash(i + vec3(0.0, 0.0, 1.0)), paint_hash(i + vec3(1.0, 0.0, 1.0)), f.x), mix(paint_hash(i + vec3(0.0, 1.0, 1.0)), paint_hash(i + vec3(1.0, 1.0, 1.0)), f.x), f.y), f.z);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
	local_y = VERTEX.y;
}

void fragment() {
	vec3 tex = texture(albedo_tex, UV).rgb;
	if (tex_soften > 0.0) {
		tex = mix(tex, textureLod(albedo_tex, UV, 4.0).rgb, tex_soften);
	}
	tex = mix(vec3(dot(tex, vec3(0.299, 0.587, 0.114))), tex, tex_saturation);
	vec3 base = albedo.rgb * pow(tex, vec3(albedo_gamma));
	if (paint > 0.0) {
		// broad strokes (stretched along the ground plane) under a finer grain
		float strokes = paint_noise(world_pos * vec3(1.6, 0.8, 1.6)) * 0.65 + paint_noise(world_pos * 4.7) * 0.35;
		base *= 1.0 + paint * (strokes - 0.5) * 0.42;
		base *= 1.0 + paint * world_normal.y * 0.10;
		base *= mix(1.0 - 0.26 * paint, 1.0, smoothstep(0.0, 1.1, local_y));
	}
	base *= mix(1.0 - ground_shade, 1.0, clamp(world_pos.y / max(0.01, ground_shade_height), 0.0, 1.0));
	if (stripe_period > 0.0) {
		float along = dot(world_pos, stripe_axis) / stripe_period;
		// a dark joint between courses, and every course a slightly different tone
		base *= 1.0 - stripe_dark * step(0.9, fract(along));
		base *= 0.94 + 0.06 * step(0.5, fract(floor(along) * 0.618));
		if (stripe_cross_period > 0.0) {
			float across = dot(world_pos, stripe_cross_axis) / stripe_cross_period + stripe_bond * floor(along);
			base *= 1.0 - stripe_dark * step(0.9, fract(across));
			base *= 0.95 + 0.05 * step(0.5, fract(floor(across) * 0.618 + floor(along) * 0.382));
		}
	}
	ALBEDO = base;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	METALLIC = 0.0;
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	NORMAL_MAP_DEPTH = normal_strength;
	float fresnel = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), rim_power);
	// half the rim is the surface's own colour, half the rim light's: a dark uniform still gets an edge
	EMISSION = rim_color.rgb * mix(vec3(0.35), base, 0.5) * fresnel * rim_amount + base * (shade_fill + palette_glow * step(UV.y, 0.5));
}

void light() {
	DIFFUSE_LIGHT += LIGHT_IS_DIRECTIONAL ? toon_diffuse(NORMAL, LIGHT, ATTENUATION, LIGHT_COLOR) : toon_point(NORMAL, LIGHT, ATTENUATION, LIGHT_COLOR, ALBEDO); // lane lamps: point/spot
	DIFFUSE_LIGHT -= sky_cloud_cut(world_pos, NORMAL, LIGHT, ATTENUATION, LIGHT_COLOR, LIGHT_IS_DIRECTIONAL, INV_VIEW_MATRIX); // lane sky: cloud shade
}
