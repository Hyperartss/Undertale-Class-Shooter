shader_type particles;

// Per-particle pseudo-random float in [0, 1) derived from RANDOM_SEED.
// Godot 4.x particle shaders do NOT expose randf()/rand_from_seed(); the
// per-particle RANDOM_SEED uint is the only randomness source, so we hash it.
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

// Orbiting buff aura (Chara damage_boost / Frisk protective_shield).
// CUSTOM = (orbit_angle, orbit_radius, bob_phase, unused)
uniform vec4 color : source_color = vec4(1.0, 0.3, 0.2, 1.0);
uniform float orbit_speed = 2.5;
uniform float orbit_radius = 1.2;

void start() {
	vec3 r = hash31(RANDOM_SEED);
	CUSTOM = vec4(r.x * TAU, orbit_radius * (0.7 + r.y * 0.6), r.z * TAU, 0.0);
	VELOCITY = vec3(0.0);
	COLOR = color;
}

void process() {
	// Orbit around the caster's Y axis, bobbing gently.
	float a = CUSTOM.x + TIME * orbit_speed;
	float rad = CUSTOM.y + sin(TIME * 2.0 + CUSTOM.z) * 0.15;
	TRANSFORM[3].x += cos(a) * rad;
	TRANSFORM[3].y += sin(TIME * 3.0 + CUSTOM.z) * 0.15;
	TRANSFORM[3].z += sin(a) * rad;

	float t = TIME / LIFETIME;
	// Fade in, hold, fade out.
	COLOR.a = clamp(t * 5.0, 0.0, 1.0) * clamp((1.0 - t) * 5.0, 0.0, 1.0) * 0.7;
}