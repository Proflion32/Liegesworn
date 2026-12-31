shader_type spatial;
render_mode unshaded, depth_draw_always, shadows_disabled, fog_disabled;
#include "world.gdshaderinc"

// Drawn before VEILED scenery: lays down only its depth, so that nothing but its nearest surface is seen, however much of it overlaps.
uniform float sway = 0.0;
uniform float height = 4.0;

void vertex() {
	vec3 at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 push = normalize(at - CAMERA_POSITION_WORLD) * 0.04;
	if (sway > 0.0) {
		float lift = clamp(at.y / height, 0.0, 1.3);
		float flutter = sin(TIME * 3.7 + dot(at, vec3(2.3, 1.7, 1.9))) * 0.3 * COLOR.r;
		push += vec3(0.8, 0.0, 0.5) * (gust(at.xz, TIME) + flutter) * sway * lift * lift;
	}
	VERTEX += (inverse(MODEL_MATRIX) * vec4(push, 0.0)).xyz;
}

void fragment() {
	ALPHA = 0.0;
}
