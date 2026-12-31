#include "world.gdshaderinc"

// Hand-painted scenery. Vertex colours of plants hold how leafy a point is (red) and the daylight that reaches it (green);
// instances carry their own tint.
uniform sampler2D paint : source_color, filter_linear_mipmap_anisotropic;
// How deep the painted light and shade is carved into the surface.
uniform float relief = 0.0;
uniform float sway = 0.0;
uniform float height = 4.0;
uniform float planted = 0.0;
#ifdef VEILED
// How far a plant or building that hides someone has faded, and what is left of its stem and of its leaves when it has.
instance uniform float faded = 0.0;
instance uniform vec4 own_tint : source_color = vec4(1.0);
uniform float stem_left = 0.5;
uniform float leaf_left = 0.3;
#endif

varying vec2 ground;
varying vec3 tint;

void vertex() {
	vec3 at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	ground = at.xz;
	// A plant standing on its own has no tint of its own and reads as black here.
#ifdef VEILED
	tint = own_tint.rgb;
#else
	tint = dot(INSTANCE_CUSTOM.rgb, vec3(1.0)) > 0.0 ? INSTANCE_CUSTOM.rgb : vec3(1.0);
#endif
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
	// Fading smooths away the brushwork, so that what is left reads as one soft shape.
#ifdef VEILED
	float soft = faded;
#else
	float soft = 0.0;
#endif
	vec3 col = texture(paint, UV, soft * 3.0).rgb;
	// Pale parts would still catch the eye.
	col *= mix(1.0, min(1.0, 0.3 / max(dot(col, vec3(0.3, 0.59, 0.11)), 0.01)), soft);
	float leaf = COLOR.r * planted;
	float daylight = mix(1.0, mix(COLOR.g, 1.0, soft * 0.8), planted);
	col *= mix(vec3(1.0), tint, max(leaf, 0.35)) * mix(vec3(0.62, 0.7, 0.86), vec3(1.0), daylight) * mix(0.7, 1.0, daylight);
	ALBEDO = col * clouds(ground, TIME);
	AO = daylight;
	AO_LIGHT_AFFECT = 0.45;
	BACKLIGHT = col * vec3(0.3, 0.34, 0.12) * leaf;
	vec3 up = (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz;
	NORMAL = normalize(mix(carved(NORMAL, VERTEX, UV), up, soft * 0.6));
	ROUGHNESS = 0.92;
	SPECULAR = mix(0.25, 0.12, leaf) * (1.0 - soft);
#ifdef VEILED
	ALPHA = mix(1.0, mix(stem_left, leaf_left, leaf), faded);
#endif
}
