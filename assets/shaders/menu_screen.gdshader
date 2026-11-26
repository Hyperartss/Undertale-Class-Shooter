shader_type canvas_item;
render_mode unshaded;

// The menus' screen: an old CRT showing the Undertale title. Drawn over every
// menu by scripts/MenuScreenFX.gd (a ColorRect in its own CanvasLayer above
// the UI) and switched off while a match runs, which has its own look
// (undertale_look.gdshader) and a HUD that must stay crisp.
//
//   * white text and the red SOUL bloom softly, like phosphor;
//   * fine scanlines, and a slow bright band rolling down the glass;
//   * a hair of colour fringing and a gentle barrel curve at the edges;
//   * vignette, faint grain and a barely-there flicker.
// Everything is subtle on purpose: the menus must stay easy to read.

uniform sampler2D screen_tex : hint_screen_texture, repeat_disable, filter_linear;

// One screen pixel in UV units (1 / viewport size), kept up to date by the script.
uniform vec2 pixel_size = vec2(0.000781, 0.001389);

uniform float strength : hint_range(0.0, 1.0) = 1.0;
uniform float curvature : hint_range(0.0, 0.3) = 0.05;
uniform float scanlines : hint_range(0.0, 1.0) = 0.22;
// Scanline spacing in screen pixels (3 keeps them visible at 1080p).
uniform float scanline_px : hint_range(1.0, 8.0) = 3.0;
uniform float bloom : hint_range(0.0, 2.0) = 0.55;
uniform float bloom_radius : hint_range(0.5, 8.0) = 3.0;
uniform float fringe : hint_range(0.0, 3.0) = 0.8;
uniform float roll : hint_range(0.0, 0.3) = 0.05;
uniform float vignette : hint_range(0.0, 1.0) = 0.45;
uniform float grain : hint_range(0.0, 0.2) = 0.03;
uniform float flicker : hint_range(0.0, 0.1) = 0.012;
uniform vec3 tint : source_color = vec3(1.0, 0.97, 0.93);

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(41.3, 289.1))) * 43758.5453);
}

vec2 barrel(vec2 uv, float k) {
	vec2 c = uv * 2.0 - 1.0;
	c *= 1.0 + k * dot(c, c) * vec2(0.6, 0.9);
	return c * 0.5 + 0.5;
}

vec3 sample_fringed(vec2 uv, float px) {
	vec2 off = vec2(px * pixel_size.x, 0.0);
	return vec3(texture(screen_tex, uv + off).r, texture(screen_tex, uv).g, texture(screen_tex, uv - off).b);
}

void fragment() {
	vec2 suv = SCREEN_UV;
	vec2 uv = barrel(suv, curvature * strength);
	// Outside the curved glass: the bezel.
	if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
		COLOR = vec4(0.0, 0.0, 0.0, 1.0);
	} else {
		vec3 base = texture(screen_tex, suv).rgb;
		vec3 col = sample_fringed(uv, fringe * strength);

		// Phosphor bloom: a soft ring of taps, only the bright parts spill.
		vec3 glow = vec3(0.0);
		float r = bloom_radius;
		for (int i = 0; i < 8; i++) {
			float a = float(i) * 0.785398;
			vec2 o = vec2(cos(a), sin(a)) * pixel_size * r;
			vec3 s1 = texture(screen_tex, uv + o).rgb;
			vec3 s2 = texture(screen_tex, uv + o * 2.2).rgb;
			glow += max(s1 - 0.35, 0.0) + 0.6 * max(s2 - 0.35, 0.0);
		}
		col += glow / 12.8 * bloom;

		// Scanlines, in screen pixels so they stay even at any window size.
		float line = sin(FRAGCOORD.y / scanline_px * 3.14159);
		col *= 1.0 - scanlines * (0.5 - 0.5 * line);

		// A slow brighter band rolling down the screen.
		float band = fract(uv.y * 0.9 - TIME * 0.07);
		col *= 1.0 + roll * smoothstep(0.0, 0.08, band) * smoothstep(0.2, 0.08, band);

		// Vignette, darker toward the curved corners.
		vec2 d = uv - 0.5;
		col *= 1.0 - vignette * smoothstep(0.18, 0.75, dot(d, d) * 2.0);

		col += (hash(FRAGCOORD.xy + fract(TIME) * 91.7) - 0.5) * grain;
		col *= 1.0 - flicker * (0.5 + 0.5 * sin(TIME * 60.0));
		col *= tint;
		COLOR = vec4(mix(base, col, strength), 1.0);
	}
}
