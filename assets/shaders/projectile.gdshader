shader_type particles;

// In-flight projectile motion trail.
// No vertex() in Godot 4.x particle shaders; randomness comes from RANDOM_SEED.
float hash01(uint s) {
	return fract(sin(float(s) * 12.9898) * 43758.5453);
}

uniform vec4 color : source_color = vec4(1.0, 0.8, 0.2, 1.0);

void start() {
	CUSTOM.x = hash01(RANDOM_SEED);
	CUSTOM.y = hash01(RANDOM_SEED + 7u);
	COLOR = color;
}

void process() {
	float t = TIME / LIFETIME;
	// Drift backwards and shrink as the mote dies.
	VELOCITY.y += DELTA * 0.4;
	COLOR.a = (1.0 - t) * (0.35 + CUSTOM.x * 0.3);
}