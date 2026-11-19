shader_type sky;

// A static procedural sky, one instance per biome (see scripts/BiomeLook.gd).
//
// It is deliberately cheap: no TIME, so Godot bakes it once for the sky light
// and only redraws the visible dome. Everything a map needs is a uniform, so
// swapping in a hand-painted panorama later is a one-line change in BiomeLook.
//
// Written in world space. Up is +Y, the horizon is y = 0.

// --- base gradient -------------------------------------------------------
uniform vec3 zenith_color : source_color = vec3(0.05, 0.03, 0.09);
uniform vec3 horizon_color : source_color = vec3(0.16, 0.09, 0.24);
uniform vec3 ground_color : source_color = vec3(0.02, 0.01, 0.03);
uniform float gradient_power = 0.6;
uniform float energy = 1.0;

// --- horizon haze --------------------------------------------------------
uniform vec3 haze_color : source_color = vec3(0.12, 0.07, 0.18);
uniform float haze = 0.3;
uniform float haze_height = 0.16;
// A brighter band sitting exactly on the horizon line.
uniform float glow = 0.0;

// --- sun -----------------------------------------------------------------
// Direction *towards* the sun, in world space.
uniform vec3 sun_dir = vec3(0.35, 0.6, 0.7);
uniform vec3 sun_color : source_color = vec3(1.0);
uniform float sun_size = 0.02;
uniform float sun_glow = 0.35;
uniform float sun_energy = 1.0;

// --- stars ---------------------------------------------------------------
uniform float star_strength = 0.0;
uniform float star_density = 0.5;
uniform float star_scale = 140.0;

// --- clouds --------------------------------------------------------------
uniform float cloud_amount = 0.0;
uniform vec3 cloud_color : source_color = vec3(0.72, 0.76, 0.85);
uniform vec3 cloud_shade : source_color = vec3(0.28, 0.32, 0.42);
uniform float cloud_scale = 2.0;
uniform float cloud_height = 0.16;

// --- cave roof mottling --------------------------------------------------
uniform float mottle = 0.0;
uniform vec3 mottle_color : source_color = vec3(0.0);
uniform float mottle_scale = 3.0;

float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash13(vec3(i, 0.0));
	float b = hash13(vec3(i + vec2(1.0, 0.0), 0.0));
	float c = hash13(vec3(i + vec2(0.0, 1.0), 0.0));
	float d = hash13(vec3(i + vec2(1.0, 1.0), 0.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p) {
	float sum = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 4; i++) {
		sum += vnoise(p) * amp;
		p = p * 2.03 + vec2(7.7, 3.1);
		amp *= 0.5;
	}
	return sum;
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	float up = dir.y;

	// Base gradient: horizon to zenith, then a darker floor below the horizon
	// so the wall line of the map still reads.
	vec3 col = mix(horizon_color, zenith_color, pow(clamp(up, 0.0, 1.0), gradient_power));
	col = mix(col, ground_color, 1.0 - smoothstep(-0.30, 0.0, up));

	// Rock ceiling for the caves: breaks up the flat dome overhead.
	if (mottle > 0.0) {
		float n = fbm(dir.xz * mottle_scale + dir.y * 1.7);
		vec3 ceiling = col * (0.45 + n * 1.1) + mottle_color * n * 0.4;
		col = mix(col, ceiling, mottle * smoothstep(0.02, 0.5, up));
	}

	// Haze hugging the horizon, plus an optional brighter band on it.
	float band = exp(-max(up, 0.0) / max(haze_height, 0.001));
	col = mix(col, haze_color, clamp(band * haze, 0.0, 1.0));
	col += haze_color * glow * exp(-max(up, 0.0) / 0.06);

	// Clouds projected on a plane above the camera. Static, so they cost
	// nothing after the sky is baked.
	if (cloud_amount > 0.0) {
		vec2 uv = dir.xz / (max(up, 0.0) + cloud_height) * cloud_scale;
		float n = fbm(uv);
		float threshold = mix(0.88, 0.40, clamp(cloud_amount, 0.0, 1.0));
		float cover = smoothstep(threshold, threshold + 0.28, n);
		float lit = fbm(uv + vec2(0.6, 0.4));
		vec3 cloud = mix(cloud_shade, cloud_color, clamp(0.3 + lit * 1.0, 0.0, 1.0));
		col = mix(col, cloud, cover * smoothstep(0.0, cloud_height, up) * 0.92);
	}

	// Stars: one candidate per cell of a direction grid, faded near the
	// horizon so none sit on the wall line.
	if (star_strength > 0.0 && up > 0.0) {
		vec3 sp = dir * star_scale;
		vec3 cell = floor(sp);
		vec3 f = fract(sp) - 0.5;
		float pick = hash13(cell);
		float bright = hash13(cell + vec3(17.0, 5.0, 9.0));
		float star = step(1.0 - star_density * 0.02, pick) * (1.0 - smoothstep(0.0, 0.32, length(f)));
		star *= 0.35 + bright * 0.9;
		col += vec3(0.85, 0.9, 1.0) * star * star_strength * smoothstep(0.0, 0.12, up);
	}

	// Sun disc and halo, aligned with the map's DirectionalLight3D.
	float ang = acos(clamp(dot(dir, normalize(sun_dir)), -1.0, 1.0));
	float disc = 1.0 - smoothstep(sun_size * 0.5, sun_size, ang);
	float halo = exp(-ang / max(sun_size * 9.0, 0.0005)) * sun_glow;
	col += sun_color * (disc * 8.0 + halo * 0.55) * sun_energy;

	COLOR = col * energy;
}
