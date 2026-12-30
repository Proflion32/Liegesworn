shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, depth_draw_never;
#include "world.gdshaderinc"

// The arc a wide blow leaves in the air, sweeping across the quad's +x side.
instance uniform vec4 tint : source_color = vec4(1.0);
instance uniform vec4 second : source_color = vec4(1.0);
instance uniform float age = 0.0;
instance uniform float spread = 1.0;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float a = atan(p.y, p.x) / spread;
	float head = mix(-1.1, 1.25, 1.0 - pow(1.0 - min(age * 1.8, 1.0), 2.0));
	float trail = smoothstep(head - 1.5, head, a) * smoothstep(head + 0.02, head - 0.03, a) * smoothstep(-1.05, -0.9, a) * smoothstep(1.05, 0.9, a);
	float width = 0.34 * (1.0 - a * a * 0.55);
	float blade = smoothstep(0.96 - width, 0.93, r) * smoothstep(0.98, 0.95, r);
	float torn = 0.65 + 0.35 * noise(vec2(a * 9.0, r * 26.0));
	float fade = smoothstep(1.0, 0.6, age);
	ALBEDO = mix(tint.rgb, vec3(1.0), smoothstep(0.86, 0.95, r) * 0.7) * 1.5 + second.rgb * 0.15;
	ALPHA = blade * trail * torn * fade * tint.a;
}
