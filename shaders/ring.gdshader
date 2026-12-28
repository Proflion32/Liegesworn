shader_type spatial;
render_mode unshaded, shadows_disabled, depth_draw_never, cull_disabled;

// The mark under a unit's feet: a fine line that is stronger towards the camera, over a faint wash.
instance uniform vec4 tint : source_color = vec4(1.0);
instance uniform float strength = 1.0;
// Notches cut into the line, for the units under your own orders.
instance uniform float notches = 0.0;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float soft = fwidth(r) * 1.2;
	float line = smoothstep(0.80 - soft, 0.80, r) * (1.0 - smoothstep(0.90, 0.90 + soft, r));
	float cut = notches > 0.0 ? smoothstep(0.1, 0.16, abs(fract(atan(p.y, p.x) / TAU * notches + TIME * 0.06) - 0.5)) : 1.0;
	float wash = smoothstep(0.35, 0.85, r) * (1.0 - step(0.86, r)) * 0.22;
	float glow = smoothstep(1.0, 0.86, r) * step(0.86, r) * 0.25;
	ALBEDO = tint.rgb * mix(1.0, 1.5, line * strength);
	ALPHA = max(line * cut, wash + glow) * strength * mix(0.55, 1.0, smoothstep(-0.6, 0.7, p.y));
}
