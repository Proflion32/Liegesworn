shader_type spatial;
#include "world.gdshaderinc"

// A forest pool: dark in the middle, pale at its ragged rim, with slow ripples and a glint of sky.
uniform vec3 deep : source_color = vec3(0.03, 0.17, 0.2);
uniform vec3 shallow : source_color = vec3(0.2, 0.5, 0.44);

varying vec2 ground;

void vertex() {
	ground = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p) + (noise(ground * 1.6) - 0.5) * 0.28;
	vec2 drift = vec2(TIME * 0.12, TIME * 0.07);
	float wave = noise(ground * 3.2 + drift) + noise(ground * 5.7 - drift * 1.7) * 0.5;
	vec2 slope = vec2(noise(ground * 3.2 + drift + vec2(0.15, 0.0)), noise(ground * 3.2 + drift + vec2(0.0, 0.15))) - noise(ground * 3.2 + drift);
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(vec3(-slope.x * 1.4, 1.0, -slope.y * 1.4)), 0.0)).xyz);
	float rim = smoothstep(0.62, 0.86, r);
	ALBEDO = mix(deep, shallow, rim * 0.8 + wave * 0.12) + smoothstep(1.12, 1.2, wave) * 0.35 * (1.0 - rim);
	ALBEDO = mix(ALBEDO, vec3(0.62, 0.78, 0.66), smoothstep(0.8, 0.88, r + wave * 0.03) * 0.6) * clouds(ground, TIME);
	ALPHA = 1.0 - smoothstep(0.88, 0.97, r);
	ROUGHNESS = 0.12;
	SPECULAR = 0.6;
}
