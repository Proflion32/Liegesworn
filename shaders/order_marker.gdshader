shader_type spatial;
render_mode unshaded, depth_test_disabled, cull_disabled, shadows_disabled;

instance uniform vec4 tint : source_color = vec4(0.29, 0.87, 0.5, 1.0);
instance uniform float age = 0.0;
instance uniform float arrows = 1.0;
instance uniform float width = 0.06;

float shape(vec2 p, float r, float w) {
	float ring = smoothstep(w, w * 0.6, abs(length(p) - r));
	vec2 a = abs(p);
	vec2 q = a.x > a.y ? vec2(a.x, a.y) : vec2(a.y, a.x);
	float tip = r + 0.12;
	float chevron = smoothstep(w, w * 0.6, abs(q.x - tip - q.y * 0.9)) * step(q.y, 0.17);
	return max(ring, chevron * arrows);
}

void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	float settle = 1.0 - pow(1.0 - clamp(age * 3.5, 0.0, 1.0), 3.0);
	float r = mix(0.82, 0.5, settle);
	float core = shape(p, r, width);
	float outline = shape(p, r, width * 1.8);
	float fade = 1.0 - smoothstep(0.6, 1.0, age);
	ALBEDO = mix(vec3(0.03), tint.rgb * 1.3, core);
	ALPHA = max(core, outline * 0.7) * fade;
}
