shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, fog_disabled;
#include "world.gdshaderinc"

// Far hills and mountains on a ring round the map, each range paler than the one before it.
uniform vec3 near_hill : source_color = vec3(0.23, 0.36, 0.33);
uniform vec3 far_peak : source_color = vec3(0.56, 0.68, 0.80);

float ridge(float x, float seed, float rough) {
	float h = noise(vec2(x * 7.0, seed)) * 0.55 + noise(vec2(x * 17.0, seed + 3.0)) * 0.3 + noise(vec2(x * 41.0, seed + 7.0)) * 0.15 * rough;
	return h;
}

void fragment() {
	float up = 1.0 - UV.y;
	float x = abs(UV.x * 2.0 - 1.0) * 4.0 + UV.x;
	vec3 col = vec3(0.0);
	float seen = 0.0;
	for (int i = 0; i < 4; i++) {
		float k = float(i) / 3.0;
		float top = mix(0.3, 0.95, k) * (0.45 + 0.75 * ridge(x * mix(1.4, 0.7, k), 11.0 * float(i) + 2.0, 0.6 + k));
		float inside = smoothstep(top, top - 0.006, up) * (1.0 - seen);
		vec3 tone = mix(near_hill, far_peak, k) * (0.86 + 0.2 * noise(vec2(x * 24.0, up * 16.0 + float(i) * 9.0)));
		tone = mix(tone, far_peak * 1.12, smoothstep(top, top - 0.4, up) * 0.55);
		tone = mix(tone, vec3(0.93, 0.95, 0.98), step(2.5, float(i)) * smoothstep(top - 0.16, top - 0.03, up + noise(vec2(x * 40.0, 3.0)) * 0.08) * 0.75);
		col += tone * inside;
		seen += inside;
	}
	ALBEDO = col / max(seen, 0.001);
	ALPHA = seen;
}
