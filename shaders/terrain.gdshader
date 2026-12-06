shader_type spatial;

uniform sampler2D splat : filter_linear;
uniform sampler2D grass_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D sand_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D cobble_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec2 map_size = vec2(104.0);
uniform float tile_metres = 6.0;

void fragment() {
	vec2 world = UV * map_size;
	vec4 s = texture(splat, UV);
	vec2 tuv = world / tile_metres;
	vec3 grass = texture(grass_tex, tuv).rgb;
	vec3 grass2 = texture(grass_tex, tuv * 0.37 + vec2(0.31, 0.17)).rgb;
	grass = mix(grass, grass2, 0.35);
	vec3 col = mix(grass, texture(sand_tex, tuv).rgb, smoothstep(0.25, 0.75, s.r));
	col = mix(col, texture(cobble_tex, tuv * 1.3).rgb, smoothstep(0.3, 0.7, s.g));
	col *= mix(1.0, 0.72, s.b);
	float luma = dot(col, vec3(0.299, 0.587, 0.114));
	col = mix(vec3(luma), col, 1.15) * 0.85;
	ALBEDO = col;
	ROUGHNESS = 1.0;
}
