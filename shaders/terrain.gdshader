shader_type spatial;
#include "world.gdshaderinc"

uniform sampler2D splat : filter_linear;
uniform sampler2D grass_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sand_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D cobble_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
// How far each point is from the middle of the nearest lane, as a share of `lane_reach` metres.
uniform sampler2D lanes : filter_linear;
uniform float lane_reach = 4.0;
uniform vec2 map_size = vec2(104.0);
uniform float tile_metres = 6.0;
uniform float relief = 1.6;

const vec3 LUMA = vec3(0.299, 0.587, 0.114);

vec3 grass_at(vec2 uv) {
	return mix(texture(grass_tex, uv).rgb, texture(grass_tex, uv * 0.37 + vec2(0.31, 0.17)).rgb, 0.35);
}

vec3 ground(vec2 uv, vec3 share) {
	return grass_at(uv) * share.x + texture(sand_tex, uv).rgb * share.y + texture(cobble_tex, uv * 1.3).rgb * share.z;
}

void fragment() {
	vec2 world = UV * map_size;
	// Noise at two scales breaks the straight edges of the map's tiles.
	vec2 wander = vec2(noise(world * 0.9), noise(world * 0.9 + 31.0)) - 0.5;
	wander += (vec2(noise(world * 3.1 + 5.0), noise(world * 3.1 + 47.0)) - 0.5) * 0.45;
	vec4 s = texture(splat, UV + wander * 1.5 / map_size);
	vec2 tuv = world / tile_metres;
	float grit = noise(world * 7.0) * 0.16 - 0.08;
	float off = texture(lanes, UV + wander * 0.55 / map_size).r * lane_reach;
	float worn = 1.0 - smoothstep(1.45, 2.0, off + (noise(world * 0.55 + 13.0) - 0.5) * 1.1 + grit * 2.0);
	float path = max(min(smoothstep(0.36, 0.64, s.r + grit), worn), smoothstep(0.6, 0.8, s.r) * worn);
	// Grass holds on between the wheels where fewer feet fall.
	path *= 1.0 - smoothstep(0.62, 0.8, noise(world * 0.42 + 71.0) + grit) * smoothstep(0.34, 0.12, off) * 0.75;
	float plaza = smoothstep(0.4, 0.6, s.g + grit);
	vec3 share = vec3((1.0 - path) * (1.0 - plaza), path * (1.0 - plaza), plaza);
	vec3 col = ground(tuv, share);
	float e = 0.004;
	float height = dot(col, LUMA);
	vec2 slope = vec2(dot(ground(tuv + vec2(e, 0.0), share), LUMA), dot(ground(tuv + vec2(0.0, e), share), LUMA)) - height;
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(vec3(-slope.x * relief * 3.0, 1.0, -slope.y * relief * 3.0)), 0.0)).xyz);

	// Broad patches of drier and lusher ground, and worn earth where grass meets path.
	float patches = noise(world * 0.12) * 0.6 + noise(world * 0.4) * 0.4;
	col = mix(col, col * mix(vec3(0.78, 0.86, 0.66), vec3(1.16, 1.06, 0.8), patches), 0.75 * share.x + 0.25);
	float verge = path * (1.0 - path) * 4.0 + plaza * (1.0 - plaza) * 3.0;
	col = mix(col, col * vec3(0.68, 0.58, 0.44), clamp(verge, 0.0, 1.0) * 0.6);
	// Two wheel ruts, deep in places and trodden out in others.
	float depth = smoothstep(0.3, 0.6, noise(world * 0.33 + 23.0)) * path * (1.0 - plaza);
	float rut = smoothstep(0.17, 0.03, abs(off - 0.72 + (noise(world * 1.7) - 0.5) * 0.14)) * depth;
	float lip = smoothstep(0.13, 0.02, abs(off - 0.95)) * depth;
	col *= mix(vec3(1.0), vec3(0.6, 0.53, 0.46), rut * 0.85);
	col *= 1.0 + lip * 0.14;
	// Stones pressed into the earth, each with a lit and a shaded side.
	vec2 cell = floor(world * 2.6);
	vec2 where = vec2(hash(cell + 1.3), hash(cell + 8.7)) * 0.6 + 0.2;
	float size = mix(0.07, 0.2, hash(cell + 4.1)) * step(0.72, hash(cell + 2.9));
	vec2 to = fract(world * 2.6) - where;
	float stone = smoothstep(size, size * 0.72, length(to * vec2(1.0, 1.25))) * path;
	col = mix(col, vec3(0.47, 0.44, 0.4) * (0.95 - dot(to, vec2(0.6, 0.8)) / max(size, 0.01) * 0.35), stone * 0.9);
	col *= mix(1.0, 0.82, smoothstep(0.35, 0.75, noise(world * 0.21 + 5.0)) * path);
	col *= mix(1.0, 0.6, s.b);
	ALBEDO = mix(vec3(dot(col, LUMA)), col, 1.12) * 0.82 * clouds(world, TIME);
	ROUGHNESS = mix(1.0, 0.72, plaza);
	SPECULAR = 0.25;
}
