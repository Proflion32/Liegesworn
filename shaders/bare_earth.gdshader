shader_type spatial;
render_mode depth_draw_never;
#include "world.gdshaderinc"

// Grass trodden down to soil, fading out at a ragged edge.
uniform sampler2D soil : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
instance uniform vec3 tint : source_color = vec3(0.62, 0.52, 0.4);

varying vec2 ground;

void vertex() {
	ground = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
}

void fragment() {
	float r = length(UV * 2.0 - 1.0) + (noise(ground * 1.3) - 0.5) * 0.5 + (noise(ground * 4.0) - 0.5) * 0.25;
	ALBEDO = texture(soil, ground / 4.0).rgb * tint * mix(0.85, 1.1, noise(ground * 0.8)) * clouds(ground, TIME);
	ALPHA = (1.0 - smoothstep(0.55, 0.9, r)) * 0.85;
	ROUGHNESS = 1.0;
	SPECULAR = 0.1;
}
