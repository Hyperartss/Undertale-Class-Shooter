shader_type particles;

// Spawn-point marker motes. No vertex() in Godot 4.x particle shaders;
// randomness comes from RANDOM_SEED.
float hash01(uint s) {
	return fract(sin(float(s) * 12.9898) * 43758.5453);
}

void start() {
	CUSTOM.x = hash01(RANDOM_SEED);
	CUSTOM.y = hash01(RANDOM_SEED + 3u);
	COLOR = vec4(0.3, 1.0, 0.3, 0.6);
}

void process() {
	float t = TIME / LIFETIME;
	// Float upward, fading as they climb.
	VELOCITY.y += DELTA * 0.6;
	COLOR.a = (1.0 - t) * (0.35 + CUSTOM.x * 0.25);
}