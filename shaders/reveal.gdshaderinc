// Scenery between the camera and a unit thins out, so that nobody is lost behind it.
const int REVEALED = 24;
uniform vec4 revealed[REVEALED];
uniform int revealed_count = 0;

// How much of the scenery at `at` gives way, 0 to 1. Each entry of `revealed` is a unit's middle and its size.
float giving_way(vec3 at, vec3 eye) {
	float most = 0.0;
	for (int i = 0; i < revealed_count; i++) {
		vec3 line = revealed[i].xyz - eye;
		float along = dot(at - eye, line) / dot(line, line);
		float off = distance(at, eye + line * along);
		float size = revealed[i].w;
		most = max(most, (1.0 - smoothstep(size * 0.55, size * 1.25, off)) * step(along, 1.0 - size * 0.3 / length(line)));
	}
	return most;
}

bool thinned(vec2 pixel, float amount) {
	const mat4 bayer = mat4(vec4(0.0, 8.0, 2.0, 10.0), vec4(12.0, 4.0, 14.0, 6.0), vec4(3.0, 11.0, 1.0, 9.0), vec4(15.0, 7.0, 13.0, 5.0));
	ivec2 cell = ivec2(pixel) % 4;
	return (bayer[cell.x][cell.y] + 0.5) / 16.0 < amount * 0.9;
}
