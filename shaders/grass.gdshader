shader_type spatial;
render_mode cull_disabled;
#include "world.gdshaderinc"

// Tufts take their colour from the painted ground beneath them, so they read as part of it.
uniform sampler2D grass_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform float tile_metres = 6.0;

varying vec3 root;

void vertex() {
	vec3 at = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec2 uv = at.xz / tile_metres;
	root = textureLod(grass_tex, uv, 3.0).rgb;
	float bend = gust(at.xz, TIME) * 0.09 + sin(TIME * 5.0 + at.x * 4.0) * 0.02;
	VERTEX += (inverse(MODEL_MATRIX) * vec4(vec3(0.8, 0.0, 0.5) * bend * UV.y * UV.y, 0.0)).xyz;
	NORMAL = vec3(0.0, 1.0, 0.0);
	root *= clouds(at.xz, TIME);
}

void fragment() {
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	vec3 blade = root * mix(vec3(0.5, 0.56, 0.4), vec3(1.2, 1.18, 0.72), UV.y);
	ALBEDO = mix(blade, COLOR.rgb, COLOR.a * smoothstep(0.75, 0.8, UV.y));
	ROUGHNESS = 1.0;
	SPECULAR = 0.1;
}
