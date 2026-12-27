shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, depth_draw_never;

// The arc a weapon leaves: UV.x runs from its oldest end to the blade, UV.y from hilt to tip.
instance uniform vec4 tint : source_color = vec4(1.0);

void fragment() {
	float body = pow(max(UV.x, 0.0), 1.6) * smoothstep(0.0, 0.85, UV.y);
	float lip = smoothstep(0.82, 0.97, UV.y) * UV.x;
	ALBEDO = tint.rgb * (1.1 + lip * 0.9);
	ALPHA = clamp(body * 0.65 + lip * 0.6, 0.0, 1.0);
}
