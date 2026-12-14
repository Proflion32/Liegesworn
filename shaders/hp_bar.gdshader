shader_type spatial;
render_mode unshaded, depth_test_disabled, cull_disabled, shadows_disabled;

instance uniform float fill = 1.0;
instance uniform vec4 tint : source_color = vec4(0.29, 0.87, 0.5, 1.0);

void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
}

void fragment() {
	vec2 edge = fwidth(UV) * 1.6;
	bool border = UV.x < edge.x || UV.x > 1.0 - edge.x || UV.y < edge.y || UV.y > 1.0 - edge.y;
	vec3 bar = UV.x < fill ? tint.rgb * mix(1.2, 0.7, UV.y) : vec3(0.1, 0.09, 0.08);
	ALBEDO = border ? vec3(0.02) : bar;
	ALPHA = 0.95;
}
