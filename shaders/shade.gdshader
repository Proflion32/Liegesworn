shader_type spatial;
#include "world.gdshaderinc"

// Only ever drawn into shadow maps: a plant's simplest mesh, swaying with the one on screen.
uniform float sway = 0.0;
uniform float height = 4.0;

void vertex() {
	vec3 at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float lift = clamp(at.y / height, 0.0, 1.3);
	VERTEX += (inverse(MODEL_MATRIX) * vec4(vec3(0.8, 0.0, 0.5) * gust(at.xz, TIME) * sway * lift * lift, 0.0)).xyz;
}
