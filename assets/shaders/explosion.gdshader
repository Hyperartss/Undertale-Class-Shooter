shader_type particles;

// Expanding blast (Papyrus Special Attack / high-damage projectile explosion).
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

uniform vec4 color : source_color = vec4(1.0, 0.5, 0.1, 1.0);

void start() {
	vec3 r = hash31(RANDOM_SEED);
	CUSTOM.x = r.x;
	CUSTOM.y = r.y;
	// Blast outward in a random direction, biased upward.
	VELOCITY = vec3(r.x * 2.0 - 1.0, r.y * 0.6 + 0.4, r.z * 2.0 - 1.0) * (5.0 + r.z * 7.0);
	COLOR = color;
}

void process() {
	float t = TIME / LIFETIME;
	// Fast expansion, then a ballistic fall.
	VELOCITY *= (1.0 - DELTA * 1.5);
	VELOCITY.y -= DELTA * 9.8;
	COLOR.a = (1.0 - t) * (0.8 + CUSTOM.y * 0.2);
}