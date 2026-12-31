shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, shadows_disabled, depth_draw_never;

// The bright cut a weapon leaves on what it strikes, turned to the camera.
instance uniform vec4 tint : source_color = vec4(1.0);
instance uniform float age = 0.0;
instance uniform float roll = 0.0;

void vertex() {
	vec3 across = INV_VIEW_MATRIX[0].xyz * cos(roll) + INV_VIEW_MATRIX[1].xyz * sin(roll);
	vec3 up = INV_VIEW_MATRIX[1].xyz * cos(roll) - INV_VIEW_MATRIX[0].xyz * sin(roll);
	vec3 at = MODEL_MATRIX[3].xyz + INV_VIEW_MATRIX[2].xyz * 0.7;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(at + across * VERTEX.x + up * VERTEX.y, 1.0);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float drawn = smoothstep(p.x - 0.5, p.x + 0.1, age * 6.0 - 1.0);
	float width = 0.34 * (1.0 - p.x * p.x) * (1.0 - age);
	float off = abs(p.y + p.x * p.x * 0.45 + 0.1);
	float body = 1.0 - smoothstep(0.0, max(width, 0.001), off);
	ALBEDO = mix(tint.rgb, vec3(1.0), body * body) * 1.6;
	ALPHA = body * drawn * (1.0 - age * age);
}
