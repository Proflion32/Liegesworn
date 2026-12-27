shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
#include "world.gdshaderinc"

// A blast running out over the ground: a bright front, a haze behind it and cracks that glow and fade.
instance uniform vec4 tint : source_color = vec4(1.0, 0.75, 0.3, 1.0);
instance uniform float age = 0.0;
instance uniform float cracks = 0.0;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float a = atan(p.y, p.x);
	float front = 1.0 - pow(1.0 - age, 3.0);
	float left = 1.0 - age;
	float edge = r - front * 0.94 + (noise(vec2(a * 6.0, 3.0)) - 0.5) * 0.06;
	float ring = smoothstep(-0.2, 0.0, edge) * smoothstep(0.04, 0.0, edge) * left;
	float haze = smoothstep(front, 0.0, r) * 0.28 * left;
	// Eleven jagged cracks, each kinked its own way and narrowing outwards.
	float kink = r * 7.0;
	float spoke = floor(a * 11.0 / 6.28319);
	float turn = a * 11.0 / 6.28319 + (mix(hash(vec2(floor(kink), spoke)), hash(vec2(floor(kink) + 1.0, spoke)), fract(kink)) - 0.5) * 0.5;
	float width = 0.09 * (1.0 - r * 1.25) / (0.25 + r);
	float split = smoothstep(width, width * 0.35, abs(turn - spoke - 0.5)) * step(r, min(front, 0.8)) * cracks;
	ALBEDO = mix(tint.rgb * 1.9, tint.rgb * mix(0.08, 3.2, left * left), split);
	ALPHA = clamp(max(ring + haze, split * smoothstep(1.0, 0.6, age)), 0.0, 1.0) * tint.a;
}
