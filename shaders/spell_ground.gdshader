shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, depth_draw_never;
#include "world.gdshaderinc"

// Everything a spell draws on the ground. The quad covers the spell's reach; `form` cuts it to a circle, a line along +x
// or a cone opening along +x, and `style` chooses what fills it.
instance uniform vec4 tint : source_color = vec4(1.0);
instance uniform vec4 second : source_color = vec4(1.0);
// 0 to 1 over its life; warnings fill up with it.
instance uniform float age = 0.0;
// 0 circle, 1 line, 2 cone.
instance uniform float form = 0.0;
// Half the opening of a cone, in radians.
instance uniform float spread = 0.5;
// 0 ring, 1 quake, 2 roots, 3 star, 4 wave, 5 moon and lantern light, 6 a warning, 7 a lasting patch.
instance uniform float style = 0.0;
instance uniform float reach = 2.0;

float crack(float r, float a, float count, float bend) {
	float kink = r * 6.0;
	float spoke = floor(a * count / TAU);
	float turn = a * count / TAU + (mix(hash(vec2(floor(kink), spoke)), hash(vec2(floor(kink) + 1.0, spoke)), smoothstep(0.0, 1.0, fract(kink))) - 0.5) * bend;
	float width = 0.1 * (1.0 - r) / (0.22 + r);
	return smoothstep(width, width * 0.3, abs(turn - spoke - 0.5));
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float a = atan(p.y, p.x);
	float inside;
	float along;
	if (form < 0.5) {
		inside = 1.0 - r;
		along = r;
	} else if (form < 1.5) {
		inside = min(1.0 - abs(p.y), 1.0 - abs(p.x));
		along = UV.x;
	} else {
		inside = min(1.0 - r, (spread - abs(a)) * max(r, 0.05) * 1.4);
		along = r;
	}
	float edge = 0.09 / max(reach, 0.8);
	float body = smoothstep(0.0, edge, inside);
	float rim = body * (1.0 - smoothstep(edge, edge * 3.0, inside));
	float left = 1.0 - age;
	float front = 1.0 - pow(1.0 - age, 3.0);
	float mist = noise(p * reach * 1.7 + TIME * 0.6) * 0.6 + noise(p * reach * 4.3 - TIME * 0.8) * 0.4;
	float glow = 0.0;
	float mixed = 0.0;
	if (style < 0.5) {
		float ring = smoothstep(front - clamp(0.55 / reach, 0.1, 0.32), front, along) * smoothstep(front + 0.03, front, along);
		glow = (ring * 1.3 + step(along, front) * (0.05 + 0.2 * mist) + rim * 0.35) * smoothstep(1.0, 0.35, age);
		mixed = ring;
	} else if (style < 1.5) {
		float open = step(along, front) * crack(r, a + PI, 11.0, 0.55);
		float ring = smoothstep(front - 0.18, front, along) * smoothstep(front + 0.03, front, along);
		glow = max(open * smoothstep(1.0, 0.6, age) * 1.6, max(ring, rim * 0.3) * smoothstep(1.0, 0.3, age));
		glow = max(glow, step(along, front) * 0.1 * smoothstep(1.0, 0.5, age));
		mixed = open * left;
	} else if (style < 2.5) {
		float open = step(along, front) * max(crack(r, a + PI, 7.0, 1.5), crack(r, a + PI + 0.4, 9.0, 1.9) * 0.7);
		glow = open * smoothstep(1.0, 0.7, age) + rim * 0.3 * left;
		mixed = 1.0 - along;
	} else if (style < 3.5) {
		vec2 q = p * reach * 1.5;
		vec2 cell = floor(q);
		vec2 off = fract(q) - 0.5 - (vec2(hash(cell), hash(cell + 9.0)) - 0.5) * 0.5;
		float spark = max(0.0, 1.0 - (abs(off.x) * abs(off.y)) * 260.0 - length(off) * 2.1);
		float born = hash(cell + 3.0) * 0.45;
		glow = spark * step(born, age) * smoothstep(1.0, 0.6, age) * 1.5 * body + rim * left * 0.35;
		mixed = spark;
	} else if (style < 4.5) {
		float crest = smoothstep(front - 0.3, front, along) * smoothstep(front + 0.05, front, along);
		float torn = noise(vec2(p.y * reach * 5.0, along * 5.0 - age * 6.0));
		glow = (crest * (0.8 + torn * 0.9) + step(along, front) * (0.05 + torn * 0.3) + rim * 0.35) * smoothstep(1.0, 0.35, age);
		mixed = crest * torn;
	} else if (style < 5.5) {
		float moon = smoothstep(0.62, 0.58, r) * smoothstep(0.5, 0.54, length(p - vec2(0.2, -0.08)));
		float rays = pow(0.5 + 0.5 * cos(a * 12.0 + age * 2.0), 8.0) * smoothstep(0.62, 0.7, r);
		glow = (moon + rays * 0.5 + rim * 0.4) * min(age * 6.0, 1.0) * smoothstep(1.0, 0.5, age);
		mixed = moon;
	} else if (style < 6.5) {
		float filled = step(form > 0.5 && form < 1.5 ? UV.x : along, age);
		glow = rim * 1.1 + (0.12 + 0.2 * filled) * body + filled * mist * 0.16;
		mixed = rim * 0.4;
	} else {
		glow = (rim * (0.55 + 0.25 * sin(TIME * 3.0 + a * 3.0)) + pow(mist, 2.0) * 0.75 * body) * min(age * 8.0, 1.0);
		mixed = mist * mist;
	}
	// Bright light over bright grass needs a darker bed to stand out from.
	vec3 lit = mix(tint.rgb, second.rgb, clamp(mixed, 0.0, 1.0));
	float strong = clamp(glow, 0.0, 1.0);
	ALBEDO = mix(lit * lit * 0.55, lit * 1.15, smoothstep(0.15, 0.75, strong));
	ALPHA = pow(strong, 0.7) * 0.82 * body * tint.a;
}
