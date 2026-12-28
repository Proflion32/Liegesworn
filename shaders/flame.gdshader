shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, depth_draw_never;
#include "world.gdshaderinc"

// A painted flame on an upright card that turns to the camera: tongues that lick upwards, from a pale heart to a dark tip.
instance uniform vec4 heart : source_color = vec4(1.0, 0.93, 0.62, 1.0);
instance uniform vec4 body : source_color = vec4(1.0, 0.55, 0.12, 1.0);
instance uniform vec4 tip : source_color = vec4(0.72, 0.13, 0.03, 1.0);
instance uniform float seed = 0.0;
instance uniform float pace = 1.0;

void vertex() {
	vec3 side = normalize(vec3(INV_VIEW_MATRIX[0].x, 0.0, INV_VIEW_MATRIX[0].z));
	vec3 at = MODEL_MATRIX[3].xyz + side * VERTEX.x * length(MODEL_MATRIX[0].xyz) + vec3(0.0, 1.0, 0.0) * VERTEX.y * length(MODEL_MATRIX[1].xyz)
		- normalize(vec3(INV_VIEW_MATRIX[2].x, 0.0, INV_VIEW_MATRIX[2].z)) * VERTEX.y * 0.25 * length(MODEL_MATRIX[1].xyz);
	VERTEX = (inverse(MODEL_MATRIX) * vec4(at, 1.0)).xyz;
}

void fragment() {
	float up = 1.0 - UV.y;
	float x = UV.x * 2.0 - 1.0;
	float t = TIME * pace + seed;
	float sway = (noise(vec2(up * 2.2 - t * 1.9, seed)) - 0.5) * up * 1.1;
	float lick = noise(vec2(x * 3.2 + seed, up * 2.6 - t * 2.6)) * 0.62 + noise(vec2(x * 7.0 - seed, up * 5.5 - t * 4.1)) * 0.38;
	float width = 0.78 * sqrt(max(1.0 - up, 0.0)) * smoothstep(-0.08, 0.24, up);
	float shape = 1.0 - abs(x + sway) / max(width, 0.001);
	float heat = shape * 0.95 + (lick - 0.52) * (0.5 + up * 1.9) - up * 0.28;
	float edge = smoothstep(0.08, 0.16, heat);
	vec3 col = mix(tip.rgb, body.rgb, smoothstep(0.1, 0.34, heat));
	col = mix(col, heart.rgb * 1.5, smoothstep(0.42, 0.74, heat));
	ALBEDO = col * 1.35;
	ALPHA = edge * 0.95;
}
