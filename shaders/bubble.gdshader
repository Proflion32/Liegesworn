shader_type spatial;
render_mode unshaded, blend_add, shadows_disabled, depth_draw_never;
#include "world.gdshaderinc"

// A shell of light around a shielded unit, brightest where it curves away.
instance uniform vec4 tint : source_color = vec4(0.6, 0.8, 1.0, 1.0);

void fragment() {
	float rim = pow(1.0 - abs(dot(normalize(NORMAL), VIEW)), 2.4);
	float bands = 0.7 + 0.3 * sin(UV.y * 40.0 - TIME * 4.0);
	float shine = rim * (0.75 + 0.35 * noise(UV * vec2(14.0, 8.0) + TIME * 0.7)) * bands;
	ALBEDO = tint.rgb * shine * 0.9;
	ALPHA = shine;
}
