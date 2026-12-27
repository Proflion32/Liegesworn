shader_type spatial;
render_mode unshaded, blend_add, shadows_disabled, depth_draw_never;

// A soft glow that always faces the camera.
instance uniform vec4 tint : source_color = vec4(1.0);

void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}

void fragment() {
	float r = length(UV * 2.0 - 1.0);
	float glow = pow(max(0.0, 1.0 - r), 2.2);
	ALBEDO = tint.rgb * glow * 1.7;
	ALPHA = glow;
}
