shader_type spatial;
// The quay floor of Smuggler's Cove: sand on the west shore, turf in the middle, packed earth and stone toward
// the eastern battery, blended by world position with a noise-broken border. Paths between the three flags
// and stone aprons under them are drawn from the same data, so the floor tells a new player where to go.
#include "res://shaders/toon_light.gdshaderinc"

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec4 sand : source_color = vec4(0.88, 0.74, 0.47, 1.0);
uniform vec4 sand_dark : source_color = vec4(0.8, 0.65, 0.4, 1.0);
uniform vec4 grass : source_color = vec4(0.42, 0.66, 0.26, 1.0);
uniform vec4 grass_dark : source_color = vec4(0.33, 0.56, 0.23, 1.0);
uniform vec4 earth : source_color = vec4(0.74, 0.56, 0.38, 1.0);
uniform vec4 stone : source_color = vec4(0.70, 0.66, 0.58, 1.0);
uniform vec4 path : source_color = vec4(0.80, 0.71, 0.52, 1.0);
// xz of flags A, B, C and the two bases
uniform vec2 flag_a = vec2(-28.0, -8.0);
uniform vec2 flag_b = vec2(0.0, 6.0);
uniform vec2 flag_c = vec2(28.0, -8.0);
uniform vec2 base_blue = vec2(-48.0, 0.0);
uniform vec2 base_red = vec2(48.0, 0.0);
uniform float apron_radius = 7.5;
// Where the floor changes, west to east (world x, start and end of each blend): sand to turf, turf to earth.
// And where the north and south rims turn to sand again (|z|), and the z of the north lane's path.
uniform vec2 sand_to_turf = vec2(-39.0, -35.5);
uniform vec2 turf_to_earth = vec2(33.0, 37.5);
uniform vec2 rim_sand = vec2(27.0, 31.5);
uniform float north_lane_z = -25.0;
// Steep ground (a cliff) shows rock, not sand or turf
uniform vec4 cliff : source_color = vec4(0.21, 0.155, 0.125, 1.0);
// The cliff's strata: darker bands this far apart (metres of height), and a pale weathered band near the top
uniform float strata_m = 1.35;
uniform vec4 cliff_pale : source_color = vec4(0.36, 0.29, 0.235, 1.0);
// --- The painted layer. Everything below is off by default (the live map looks as it did); a map switches it on
// with numbers, not with positions written into this file.
// Soft tone variation over the whole floor
uniform float variation : hint_range(0.0, 1.0) = 0.0;
// Worn ground where feet go: up to 8 segments (walk_a[i] to walk_b[i], world xz), each `walk_width` wide
uniform int walk_count = 0;
uniform vec2 walk_a[8];
uniform vec2 walk_b[8];
uniform float walk_width = 1.2;
uniform vec4 worn : source_color = vec4(0.64, 0.53, 0.37, 1.0);
// A darker, wet band along the shore: the land is the rectangle +-shore_half around the origin (the sea shader's
// quay_half), the band is `wet_width` deep. 0 = none.
uniform vec2 shore_half = vec2(60.0, 35.0);
uniform float wet_width = 0.0;
// Wet sand by height: ground below this level (a beach running into the sea) darkens. Off far below any map.
uniform float wet_level = -1000.0;
// Tufts of grass at the foot of walls: up to 8 segments, each `tuft_width` deep
uniform int tuft_count = 0;
uniform vec2 tuft_a[8];
uniform vec2 tuft_b[8];
uniform float tuft_width = 0.9;

varying vec3 world_pos;
varying vec3 world_normal;

float seg_dist(vec2 p, vec2 a, vec2 b) {
	vec2 pa = p - a;
	vec2 ba = b - a;
	float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
	return length(pa - ba * h);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	vec2 p = world_pos.xz;
	float n_big = texture(noise_tex, p * 0.012).r;
	float n_mid = texture(noise_tex, p * 0.05 + vec2(0.37, 0.11)).r;
	float n_fine = texture(noise_tex, p * 0.23 + vec2(0.71, 0.53)).r;
	float wobble = (n_big - 0.5) * 14.0 + (n_mid - 0.5) * 5.0;

	// west to east: sand -> turf -> earth
	float to_grass = smoothstep(sand_to_turf.x, sand_to_turf.y, p.x + wobble);
	float to_earth = smoothstep(turf_to_earth.x, turf_to_earth.y, p.x + wobble);
	vec3 sand_c = mix(sand_dark.rgb, sand.rgb, step(0.47, n_mid));
	vec3 grass_c = mix(grass_dark.rgb, grass.rgb, step(0.5, n_mid * 0.7 + n_fine * 0.3));
	vec3 col = mix(sand_c, grass_c, to_grass);
	col = mix(col, earth.rgb * mix(0.93, 1.0, step(0.5, n_mid)), to_earth);
	// the north and south rims are sand as well: the quay meets the water there
	float rim = smoothstep(rim_sand.x, rim_sand.y, abs(p.y) + (n_mid - 0.5) * 6.0);
	col = mix(col, sand_c, rim * (1.0 - to_earth));

	// trodden paths: base -> A -> B -> C -> base, and the flanks A -> C along the north lane
	float d = seg_dist(p, base_blue, flag_a);
	d = min(d, seg_dist(p, flag_a, flag_b));
	d = min(d, seg_dist(p, flag_b, flag_c));
	d = min(d, seg_dist(p, flag_c, base_red));
	d = min(d, seg_dist(p, vec2(flag_a.x, north_lane_z), vec2(flag_c.x, north_lane_z)));
	float on_path = 1.0 - smoothstep(1.4, 2.6, d + (n_fine - 0.5) * 1.6);
	col = mix(col, path.rgb * mix(0.94, 1.0, step(0.5, n_fine)), on_path * 0.85);

	// stone aprons under the flags
	float da = min(length(p - flag_a), min(length(p - flag_b), length(p - flag_c)));
	float apron = 1.0 - smoothstep(apron_radius - 0.25, apron_radius + 0.1, da + (n_fine - 0.5) * 0.5);
	float joint = step(0.92, fract(da * 0.5)) * 0.07;
	col = mix(col, stone.rgb * (1.0 - joint) * mix(0.95, 1.0, step(0.45, n_mid)), apron * 0.9);

	if (variation > 0.0) {
		float n_soft = texture(noise_tex, p * 0.031 + vec2(0.13, 0.77)).r;
		col *= 1.0 + variation * ((n_soft - 0.5) * 0.34 + (n_fine - 0.5) * 0.10);
	}
	if (walk_count > 0) {
		float dw = 1000.0;
		for (int i = 0; i < walk_count; i++) {
			dw = min(dw, seg_dist(p, walk_a[i], walk_b[i]));
		}
		float trodden = 1.0 - smoothstep(walk_width * 0.45, walk_width, dw + (n_fine - 0.5) * 1.1 + (n_mid - 0.5) * 0.8);
		col = mix(col, worn.rgb * mix(0.93, 1.0, step(0.5, n_fine)), trodden * 0.8);
	}
	if (tuft_count > 0) {
		float dt = 1000.0;
		for (int i = 0; i < tuft_count; i++) {
			dt = min(dt, seg_dist(p, tuft_a[i], tuft_b[i]));
		}
		float n_tuft = texture(noise_tex, p * 0.37 + vec2(0.29, 0.61)).r;
		float tufts = (1.0 - smoothstep(tuft_width * 0.3, tuft_width, dt + (n_tuft - 0.5) * 0.9)) * step(0.44, n_mid * 0.5 + n_tuft * 0.5);
		col = mix(col, mix(grass_dark.rgb, grass.rgb, step(0.55, n_tuft)), tufts * 0.85);
	}
	if (wet_width > 0.0) {
		float inland = min(shore_half.x - abs(p.x), shore_half.y - abs(p.y));
		float wet = 1.0 - smoothstep(wet_width * 0.45, wet_width, inland + (n_mid - 0.5) * 1.6 + (n_fine - 0.5) * 0.5);
		col = mix(col, col * vec3(0.60, 0.65, 0.70), wet * 0.9);
	}

	if (wet_level > -999.0) {
		float soaked = 1.0 - smoothstep(wet_level - 0.05, wet_level + 0.3, world_pos.y + (n_mid - 0.5) * 0.25);
		col = mix(col, col * vec3(0.60, 0.65, 0.70), soaked * 0.9);
	}
	// rock on steep ground (a level floor and a walkable slope keep their own colour)
	float steep = 1.0 - smoothstep(0.62, 0.8, world_normal.y);
	// strata: the rock is laid in beds that tilt and wander a little, every other bed darker, a dark joint between
	// two beds, and a pale weathered band under the turf on top
	float bed = (world_pos.y + (n_mid - 0.5) * 0.7 + (p.x + p.y) * 0.02) / strata_m;
	vec3 rock = cliff.rgb * mix(0.80, 1.0, step(0.5, fract(bed * 0.5))) * mix(0.82, 1.0, smoothstep(0.0, 0.12, fract(bed))) * mix(0.93, 1.03, n_fine);
	rock = mix(rock, cliff_pale.rgb * mix(0.94, 1.0, step(0.5, n_fine)), smoothstep(7.4, 8.4, world_pos.y + (n_mid - 0.5) * 1.0));
	col = mix(col, rock, steep);

	ALBEDO = col;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}

void light() {
	DIFFUSE_LIGHT += LIGHT_IS_DIRECTIONAL ? toon_diffuse(NORMAL, LIGHT, ATTENUATION, LIGHT_COLOR) : toon_point(NORMAL, LIGHT, ATTENUATION, LIGHT_COLOR, ALBEDO); // lane lamps: point/spot
	DIFFUSE_LIGHT -= sky_cloud_cut(world_pos, NORMAL, LIGHT, ATTENUATION, LIGHT_COLOR, LIGHT_IS_DIRECTIONAL, INV_VIEW_MATRIX); // lane sky: cloud shade
}
