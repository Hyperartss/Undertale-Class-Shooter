shader_type canvas_item;
render_mode unshaded;

// The Undertale look, drawn over the whole frame (scripts/UndertaleFilter.gd
// puts this on a ColorRect in its own CanvasLayer, under the HUD).
//
// Three things make the rips' rooms read the way they do:
//   * every solid edge has a fat, warm-black outline (furniture, brick corners,
//     the wall against the cream background);
//   * fills are flat - a handful of value bands, no smooth gradients;
//   * the whole picture is warm, as if lit by a fireplace.
//
// So: band the luminance, ink the colour and band edges, warm the grade, add a
// breath of paper grain. The palette and the band count come from the biome
// (BiomeLook -> "post"), so Snowdin is cold blue paper and the Judgement Hall
// is gold.
//
// The ink is found in the screen texture itself: Godot 4 does not expose the
// depth buffer to canvas_item shaders ('hint_depth_texture' is spatial only),
// so an edge is where two neighbouring pixels differ in colour, or where one
// side sits in a different value band. Silhouettes against the sky, lit walls
// against shadowed ones, and every texture border all come out inked.

uniform sampler2D screen_tex : hint_screen_texture, repeat_disable, filter_nearest;

// One screen pixel in UV units (1 / viewport size), kept up to date by the script.
uniform vec2 pixel_size = vec2(0.000781, 0.001389);

uniform vec3 ink : source_color = vec3(0.10, 0.07, 0.06);
uniform vec3 paper : source_color = vec3(1.0, 0.94, 0.82);
uniform float warmth : hint_range(0.0, 1.0) = 0.18;
uniform float steps : hint_range(2.0, 24.0) = 7.0;
uniform float dither : hint_range(0.0, 1.0) = 0.05;
uniform float saturation : hint_range(0.0, 2.0) = 1.06;
uniform float contrast : hint_range(0.0, 2.0) = 1.0;
// How far the darkest pixels are pulled up toward the paper (0 = crushed
// blacks, 0.15 = a warm brown floor). Readability first: nobody should lose
// a corridor, a fighter or a cart in the shadows.
uniform float lift : hint_range(0.0, 0.5) = 0.12;
uniform float outline : hint_range(0.0, 1.0) = 1.0;
uniform float outline_width : hint_range(0.5, 4.0) = 1.0;
uniform float outline_sensitivity : hint_range(0.01, 0.5) = 0.20;
// 1 = ink only the darker side of a border, so each shape gets a rim on its own
// edge; 0 = ink both sides, which reads as a line straddling the border.
uniform float rim_only : hint_range(0.0, 1.0) = 1.0;
// How far out (in outline widths) the darker side of a border is judged from.
// One pixel is too close: on an antialiased silhouette the shape's own edge
// pixel is itself a blend, so the comparison needs to reach past the edge.
uniform float rim_radius : hint_range(1.0, 6.0) = 3.0;
uniform float band_ink : hint_range(0.0, 1.0) = 0.12;
uniform float grain : hint_range(0.0, 0.2) = 0.005;
uniform float vignette : hint_range(0.0, 1.0) = 0.12;
uniform float strength : hint_range(0.0, 1.0) = 1.0;

float luma(vec3 c) {
	return dot(c, vec3(0.299, 0.587, 0.114));
}

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(41.3, 289.1))) * 43758.5453);
}

// A 2x2 ordered pattern tiled into 4x4, roughened a little so it reads as
// pixel-art dithering instead of a screen-door grid.
float bayer4(vec2 p) {
	vec2 q = floor(mod(p, 4.0));
	float t = mod(q.x + 2.0 * q.y, 4.0) * 0.25;
	return mix(t, hash(q + vec2(13.0, 7.0)), 0.35);
}

// The value band a colour lands in, after the same grade the frame gets.
float band_of(vec3 c) {
	float l = luma(c);
	c = mix(vec3(l), c, saturation);
	c = (c - 0.5) * contrast + 0.5;
	return floor(luma(c) * steps) / steps;
}

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 px = FRAGCOORD.xy;
	vec3 orig = textureLod(screen_tex, uv, 0.0).rgb;
	vec3 c = orig;

	// ---- 1. warm paper grade ------------------------------------------
	float l = luma(c);
	c = mix(vec3(l), c, saturation);
	c = (c - 0.5) * contrast + 0.5;
	c = mix(c, c * paper * 1.05, warmth);
	// Lift the shadows toward the paper, the way a lit room's darks are brown
	// rather than black, so detail in a corner stays visible.
	c = max(c, paper * lift * (1.0 - smoothstep(0.0, 0.45, l)));

	// ---- 2. flat fills -------------------------------------------------
	// Quantise the value, keep the hue: this is what turns a smooth 3D
	// gradient into a few painted bands.
	float lg = max(luma(c), 1e-4);
	// The darkest band is floored at half a step: without that, every pixel
	// darker than one step quantises to pure black and shadowed rooms (the
	// Ruins, the CORE pit) lose their texture.
	float band = max(floor(luma(c) * steps + bayer4(px) * dither) / steps, 0.5 / steps);
	c *= band / lg;
	c = max(c, vec3(0.012));

	// ---- 3. ink outlines ----------------------------------------------
	if (outline > 0.0) {
		vec2 o = pixel_size * outline_width;
		vec3 e1 = textureLod(screen_tex, uv + vec2(o.x, 0.0), 0.0).rgb;
		vec3 e2 = textureLod(screen_tex, uv - vec2(o.x, 0.0), 0.0).rgb;
		vec3 e3 = textureLod(screen_tex, uv + vec2(0.0, o.y), 0.0).rgb;
		vec3 e4 = textureLod(screen_tex, uv - vec2(0.0, o.y), 0.0).rgb;

		// Colour edge: a hard border between two materials, or a silhouette
		// against the sky.
		float diff = max(max(distance(e1, orig), distance(e2, orig)),
				max(distance(e3, orig), distance(e4, orig)));
		// Luminance edge: catches light borders on the same colour.
		float lum_diff = max(max(abs(luma(e1) - l), abs(luma(e2) - l)),
				max(abs(luma(e3) - l), abs(luma(e4) - l)));
		float edge = max(diff, lum_diff * 1.35);
		edge = smoothstep(outline_sensitivity, outline_sensitivity * 2.2, edge);

		// Rim: of the two sides of a border only the darker one is inked, so the
		// stroke lands on the shape's own edge instead of splitting into a band
		// that runs half into the background. Width and rim side are measured
		// separately: the ink is thin, the "which side is outside" test looks
		// further out so antialiased edges cannot fool it.
		vec2 ro = o * rim_radius;
		float far_l = (luma(textureLod(screen_tex, uv + vec2(ro.x, 0.0), 0.0).rgb)
				+ luma(textureLod(screen_tex, uv - vec2(ro.x, 0.0), 0.0).rgb)
				+ luma(textureLod(screen_tex, uv + vec2(0.0, ro.y), 0.0).rgb)
				+ luma(textureLod(screen_tex, uv - vec2(0.0, ro.y), 0.0).rgb)) * 0.25;
		float rim_side = mix(1.0, smoothstep(-0.01, 0.07, far_l - l), rim_only);

		// Band edge: where the value steps from one band to the next, so
		// graded surfaces get a drawn contour instead of a smooth falloff.
		float b0 = band_of(orig);
		float band_jump = max(max(abs(band_of(e1) - b0), abs(band_of(e2) - b0)),
				max(abs(band_of(e3) - b0), abs(band_of(e4) - b0)));
		edge = max(edge, smoothstep(0.5 / steps, 1.5 / steps, band_jump) * band_ink);

		// Both terms are rim-limited, so surfaces keep their texture and only
		// the border between two different things is drawn.
		edge *= rim_side;

		c = mix(c, ink, clamp(edge, 0.0, 1.0) * outline * 0.95);
	}

	// ---- 4. paper grain and a soft vignette ----------------------------
	float g = hash(px + vec2(3.1, 7.7)) - 0.5;
	c += g * grain * (0.65 + 0.35 * (1.0 - l));
	float vig = length(uv - vec2(0.5)) / 0.7071;
	c *= 1.0 - vignette * smoothstep(0.45, 1.0, vig);

	COLOR = vec4(mix(orig, clamp(c, 0.0, 1.0), strength), 1.0);
}
