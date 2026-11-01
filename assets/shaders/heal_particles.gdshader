shader_type particles;

// Rising heal motes (Frisk heal pulse).
// Distribution is set by ParticleProcessMaterial; CUSTOM seeds the per-particle
// look. Godot 4.x has no randf() in particle shaders - use RANDOM_SEED.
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

uniform vec4 color : source_color = vec4(0.3, 1.0, 0.4, 1.0);

void start() {
	vec3 r = hash31(RANDOM_SEED);
	// CUSTOM.x = fade offset, CUSTOM.y = twinkle phase
	CUSTOM.x = r.x;
	CUSTOM.y = r.y * TAU;
	COLOR = color;
}

void process() {
	float t = TIME / LIFETIME;
	// Rise, twisting slightly as it goes.
	TRANSFORM[3].y += DELTA * 1.6;
	TRANSFORM[3].x += sin(TIME * 3.0 + CUSTOM.y) * 0.004;
	// Twinkle, then fade out.
	float twinkle = 0.75 + 0.25 * sin(TIME * 12.0 + CUSTOM.y);
	COLOR.a = (1.0 - t) * twinkle * 0.9;
}