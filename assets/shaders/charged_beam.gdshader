shader_type particles;

// Motes streaming down the length of Sans' Megalovania beam.
// The emitter node is scaled along Z to match the beam length, so motes simply
// travel backwards relative to the beam. No vertex() in Godot 4.x particle
// shaders; randomness comes from RANDOM_SEED.
float hash01(uint s) {
	return fract(sin(float(s) * 12.9898) * 43758.5453);
}

uniform vec4 color : source_color = vec4(0.3, 0.7, 1.0, 1.0);

void start() {
	CUSTOM.x = hash01(RANDOM_SEED);
	CUSTOM.y = hash01(RANDOM_SEED + 13u);
	COLOR = color;
}

void process() {
	float t = TIME / LIFETIME;
	// Drift toward the beam origin and widen slightly as they fade.
	VELOCITY.z -= DELTA * 2.0;
	COLOR.a = (1.0 - t) * (0.5 + CUSTOM.x * 0.4);
}