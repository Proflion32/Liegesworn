shader_type spatial;
#include "world.gdshaderinc"
#include "reveal.gdshaderinc"

// Hand-painted scenery. Vertex colours of plants hold how leafy a point is (red) and the daylight that reaches it (green);
// instances carry their own tint.
uniform sampler2D paint : source_color, filter_linear_mipmap_anisotropic;
// How deep the painted light and shade is carved into the surface.
uniform float relief = 0.0;
uniform float sway = 0.0;
uniform float height = 4.0;
uniform float planted = 0.0;

varying vec2 ground;
varying float hidden;
varying vec3 tint;

void vertex() {
	vec3 at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	ground = at.xz;
	hidden = giving_way(at, CAMERA_POSITION_WORLD);
	// A plant standing on its own has no tint of its own and reads as black here.
	tint = dot(INSTANCE_CUSTOM.rgb, vec3(1.0)) > 0.0 ? INSTANCE_CUSTOM.rgb : vec3(1.0);
	if (sway > 0.0) {
		float lift = clamp(at.y / height, 0.0, 1.3);
		float flutter = sin(TIME * 3.7 + dot(at, vec3(2.3, 1.7, 1.9))) * 0.3 * COLOR.r;
		vec3 push = vec3(0.8, 0.0, 0.5) * (gust(at.xz, TIME) + flutter) * sway * lift * lift;
		VERTEX += (inverse(MODEL_MATRIX) * vec4(push, 0.0)).xyz;
	}
}

vec3 carved(vec3 normal, vec3 at, vec2 uv) {
	vec2 texel = 1.5 / vec2(textureSize(paint, 0));
	const vec3 LUMA = vec3(0.3, 0.59, 0.11);
	float here = dot(texture(paint, uv).rgb, LUMA);
	float across = dot(texture(paint, uv + vec2(texel.x, 0.0)).rgb, LUMA) - here;
	float down = dot(texture(paint, uv + vec2(0.0, texel.y)).rgb, LUMA) - here;
	vec3 dx = dFdx(at);
	vec3 dy = dFdy(at);
	vec2 du = dFdx(uv);
	vec2 dv = dFdy(uv);
	vec3 along_u = cross(dy, normal) * du.x + cross(normal, dx) * dv.x;
	vec3 along_v = cross(dy, normal) * du.y + cross(normal, dx) * dv.y;
	float size = max(max(dot(along_u, along_u), dot(along_v, along_v)), 1e-20);
	return normalize(normal - (along_u * across + along_v * down) * inversesqrt(size) * relief);
}

void fragment() {
	if (thinned(FRAGCOORD.xy, hidden)) {
		discard;
	}
	vec3 col = texture(paint, UV).rgb;
	float leaf = COLOR.r * planted;
	// Cut open, a plant shows its lit side rather than the dark within.
	float daylight = mix(1.0, mix(COLOR.g, 1.0, smoothstep(0.1, 0.4, hidden)), planted);
	col *= mix(vec3(1.0), tint, max(leaf, 0.35)) * mix(vec3(0.62, 0.7, 0.86), vec3(1.0), daylight) * mix(0.7, 1.0, daylight);
	ALBEDO = col * clouds(ground, TIME);
	EMISSION = col * hidden * 0.42;
	AO = daylight;
	AO_LIGHT_AFFECT = 0.45;
	BACKLIGHT = col * vec3(0.3, 0.34, 0.12) * leaf;
	NORMAL = carved(NORMAL, VERTEX, UV);
	ROUGHNESS = 0.92;
	SPECULAR = mix(0.25, 0.12, leaf);
}
