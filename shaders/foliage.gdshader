shader_type spatial;
#include "world.gdshaderinc"

// Scenery painted with vertex colours. Trees sway, more the higher up they go.
uniform float sway = 0.05;
uniform float height = 3.5;
uniform float gamma = 1.7;

varying vec2 ground;

void vertex() {
	vec3 at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	ground = at.xz;
	float lift = clamp(at.y / height, 0.0, 1.5);
	float flutter = sin(TIME * 4.3 + at.x * 3.1 + at.z * 2.3 + at.y * 2.0) * 0.25;
	vec3 push = vec3(0.8, 0.0, 0.5) * (gust(at.xz, TIME) + flutter) * sway * lift * lift;
	VERTEX += (inverse(MODEL_MATRIX) * vec4(push, 0.0)).xyz;
}

void fragment() {
	vec3 col = pow(max(COLOR.rgb, 0.0), vec3(gamma));
	float leaf = smoothstep(0.02, 0.12, col.g - col.r);
	col = mix(vec3(dot(col, vec3(0.299, 0.587, 0.114))), col, 0.86);
	col = mix(col, col * vec3(1.05, 0.96, 0.75), leaf);
	ALBEDO = col * mix(0.86, 1.14, noise(ground * 0.5)) * clouds(ground, TIME);
	BACKLIGHT = col * vec3(0.35, 0.38, 0.15) * leaf;
	ROUGHNESS = 0.9;
	SPECULAR = 0.2;
}
