shader_type spatial;
// The small animals (scripts/wildlife.gd): the model's own texture under the game's toon light, and a wing flap
// done here, in the vertex stage, so a flying gull needs no skeleton. A plain MultiMesh draws each kind;
// INSTANCE_CUSTOM.x is each animal's own phase (0..1). No instance uniforms: the web renderer has none.
#include "res://shaders/toon_light.gdshaderinc"

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
// How far the wing tips swing, as a share of their distance from the body (0 = no flap)
uniform float flap = 0.0;
uniform float flap_speed = 9.0;
uniform float shade_fill : hint_range(0.0, 1.0) = 0.25;
varying vec3 sky_world; // lane sky: where the cloud shade is read

void vertex() {
	if (flap > 0.0) {
		VERTEX.y += abs(VERTEX.x) * sin(TIME * flap_speed + INSTANCE_CUSTOM.x * 6.2832) * flap;
	}
	sky_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 base = texture(albedo_tex, UV).rgb;
	ALBEDO = base;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	EMISSION = base * shade_fill;
}

void light() {
	DIFFUSE_LIGHT += LIGHT_IS_DIRECTIONAL ? toon_diffuse(NORMAL, LIGHT, ATTENUATION, LIGHT_COLOR) : toon_point(NORMAL, LIGHT, ATTENUATION, LIGHT_COLOR, ALBEDO); // lane lamps: point/spot
	DIFFUSE_LIGHT -= sky_cloud_cut(sky_world, NORMAL, LIGHT, ATTENUATION, LIGHT_COLOR, LIGHT_IS_DIRECTIONAL, INV_VIEW_MATRIX); // lane sky: cloud shade
}
