// Shared by everything that grows from or covers the ground.

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

// How much sunlight drifting clouds let through at a point on the map.
float clouds(vec2 at, float time) {
	vec2 p = at * 0.045 + vec2(time * 0.016, time * 0.009);
	float cover = noise(p) * 0.65 + noise(p * 2.3 + 7.0) * 0.35;
	return mix(1.0, 0.68, smoothstep(0.5, 0.72, cover));
}

// A gust rolling over the map, about -1 to 1.
float gust(vec2 at, float time) {
	return sin(at.x * 0.35 + at.y * 0.22 + time * 1.4) * 0.6 + sin(at.x * 0.9 - at.y * 0.7 + time * 2.9) * 0.4;
}
