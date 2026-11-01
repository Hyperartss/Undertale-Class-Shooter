shader_type particles;

// Ground-hugging bone field (Papyrus Bone Zone).
//
// Godot 4.x particle shader notes:
//  - No vertex() function; move particles via the inout TRANSFORM matrix.
//  - No randf()/rand_from_seed(); hash RANDOM_SEED for per-particle variation.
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

uniform vec4 color : source_color = vec4(1.0, 0.9, 0.7, 0.6);
uniform float spin_speed = 0.8;

void start() {
	vec3 r = hash31(RANDOM_SEED);
	// CUSTOM = (orbit angle, orbit radius, bob phase, bone variant 0/1/2)
	CUSTOM = vec4(r.x * TAU, 0.6 + r.y * 0.8, r.z * TAU, floor(r.z * 3.0));
	// Orient the bone mesh: vertical / horizontal / diagonal.
	float variant = CUSTOM.w;
	if (variant < 1.0) {
		TRANSFORM = TRANSFORM * mat4(
			vec4(1.0, 0.0, 0.0, 0.0),
			vec4(0.0, 0.0, -1.0, 0.0),
			vec4(0.0, 1.0, 0.0, 0.0),
			vec4(0.0, 0.0, 0.0, 1.0)
		);
	} else if (variant < 2.0) {
		TRANSFORM = TRANSFORM * mat4(
			vec4(0.0, 0.0, 1.0, 0.0),
			vec4(0.0, 1.0, 0.0, 0.0),
			vec4(-1.0, 0.0, 0.0, 0.0),
			vec4(0.0, 0.0, 0.0, 1.0)
		);
	} else {
		TRANSFORM = TRANSFORM * mat4(
			vec4(0.7071, 0.7071, 0.0, 0.0),
			vec4(-0.7071, 0.7071, 0.0, 0.0),
			vec4(0.0, 0.0, 1.0, 0.0),
			vec4(0.0, 0.0, 0.0, 1.0)
		);
	}
	VELOCITY = vec3(0.0);
	COLOR = color;
}

void process() {
	float t = TIME / LIFETIME;
	float spin = CUSTOM.x + TIME * spin_speed;
	// Circle around the zone centre at ground level, bobbing up and down.
	TRANSFORM[3].x += cos(spin) * CUSTOM.y * DELTA * spin_speed;
	TRANSFORM[3].z += sin(spin) * CUSTOM.y * DELTA * spin_speed;
	TRANSFORM[3].y += sin(TIME * 2.5 + CUSTOM.z) * 0.25 * DELTA;
	COLOR.a = clamp(t * 5.0, 0.0, 1.0) * clamp((1.0 - t) * 5.0, 0.0, 1.0) * 0.5;
}