shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, depth_draw_never;

// The arc a weapon leaves: UV.x runs from its oldest end to the blade, UV.y from hilt to tip.
instance uniform vec4 tint : source_color = vec4(1.0);
instance uniform float strength = 1.0;

void fragment() {
	float fresh = pow(max(UV.x, 0.0), 1.8);
	float body = fresh * pow(UV.y, 2.5);
	float lip = smoothstep(0.8, 0.97, UV.y) * fresh;
	ALBEDO = tint.rgb * (1.0 + lip * 0.9) * strength;
	ALPHA = clamp((body * 0.32 + lip * 0.6) * strength, 0.0, 1.0);
}
