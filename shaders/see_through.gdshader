shader_type spatial;
render_mode unshaded, depth_test_disabled, shadows_disabled, fog_disabled;
stencil_mode read, compare_not_equal, 1;

// A friend behind scenery: bright along the edges, and just enough of the painting inside to tell who it is.
uniform vec4 tint : source_color;
uniform sampler2D painting : source_color, hint_default_white;

void fragment() {
	float edge = pow(1.0 - clamp(dot(normalize(NORMAL), VIEW), 0.0, 1.0), 1.6);
	float light = dot(texture(painting, UV).rgb, vec3(0.3, 0.59, 0.11));
	ALBEDO = mix(tint.rgb * (0.06 + 0.6 * light), tint.rgb * 1.15, edge);
	ALPHA = mix(0.5, 0.9, edge);
}
