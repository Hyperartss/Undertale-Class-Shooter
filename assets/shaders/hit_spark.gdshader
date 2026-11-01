shader_type particles;

// One-shot spark burst played on a confirmed hit.
// No vertex() in Godot 4.x particle shaders; randomness comes from RANDOM_SEED.
float hash01(uint s) {
	return fract(sin(float(s) * 12.9898) * 43758.5453);
}

vec3 hash31(uint s) {
	return vec3(
		fract(sin(float(s) * 12.9898) * 43758.5453),
		fract(sin(float(s) * 78.233) * 43758.5453),
		fract(sin(float(s) * 37.719) * 43758.5453)
	);
}

uniform vec4 color : source_color = vec4(1.0, 0.3, 0.1, 1.0);

void start() {
	vec3 r = hash31(RANDOM_SEED);
	CUSTOM.x = r.x;
	CUSTOM.y = r.y;
	// Launch outward in a random direction at a random speed.
	VELOCITY = vec3(r.x * 2.0 - 1.0, r.y, r.z * 2.0 - 1.0) * (3.0 + r.z * 6.0);
	COLOR = color;
}

void process() {
	float t = TIME / LIFETIME;
	// Ballistic arc, fading to nothing.
	VELOCITY.y -= DELTA * 12.0;
	COLOR.a = (1.0 - t) * (0.7 + CUSTOM.x * 0.3);
}