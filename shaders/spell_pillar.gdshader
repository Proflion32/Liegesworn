shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, shadows_disabled, depth_draw_never;
#include "world.gdshaderinc"

// Light standing on the ground: streams that climb a cylinder and thin out towards the top.
instance uniform vec4 tint : source_color = vec4(1.0);
instance uniform vec4 second : source_color = vec4(1.0);
instance uniform float age = 0.0;

void fragment() {
	float up = 1.0 - UV.y;
	float turn = UV.x * TAU;
	float stream = noise(vec2(sin(turn) * 3.0 + cos(turn) * 2.0, up * 3.0 - TIME * 3.4)) * 0.6 + noise(vec2(cos(turn) * 7.0, up * 7.0 - TIME * 5.0)) * 0.4;
	float facing = abs(dot(normalize(NORMAL), VIEW));
	float strength = smoothstep(1.0, 0.0, up) * smoothstep(0.25, 0.75, stream + (1.0 - up) * 0.35) * mix(0.35, 1.0, facing);
	float alive = min(age * 9.0, 1.0) * smoothstep(1.0, 0.45, age);
	ALBEDO = mix(tint.rgb, second.rgb, stream) * strength * alive * 1.3;
	ALPHA = strength * alive * tint.a;
}
