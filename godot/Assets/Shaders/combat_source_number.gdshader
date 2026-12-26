shader_type canvas_item;
render_mode blend_premul_alpha;

// GetLifeNumber in CombatPluginLib 339937. Scene tracks own the 24 Hz clock;
// this only transforms the existing official font geometry.
uniform bool original_flash = false;
uniform bool bitmap_premultiplied = false;
uniform bool source_jitter = true;
uniform bool source_fast_paths = true;
uniform sampler2D source_mask_texture : filter_linear, repeat_disable;
uniform int source_tone = 1;
uniform float source_tick = 0.0;
uniform float visual_seed = 0.0;
uniform vec2 label_center = vec2(190.0, 28.0);
uniform vec2 source_canvas_scale = vec2(1.666666667, 1.607142857);
uniform float source_glow_ratio = 0.3125;
uniform float source_glow_strength = 6.0;
uniform float source_glow_blur = 0.0;
uniform int source_glow_max_radius = 16;
varying vec4 glyph_modulate;

// Compile-time upper bound for mobile GLES 3.0 drivers that reject or stall on
// runtime-bounded blur loops (production blur is 2..3px -> bound <= 4 even at 4K).
const int MAX_GLOW_RADIUS = 16;

float source_alpha(vec2 at, vec2 tex_size, vec2 origin, vec2 extent, vec2 footprint) {
	vec2 local = at * tex_size - origin - vec2(8.0);
	vec2 lower = clamp(local / footprint + vec2(0.5), vec2(0.0), vec2(1.0));
	vec2 upper = clamp((extent - local) / footprint + vec2(0.5), vec2(0.0), vec2(1.0));
	float coverage = lower.x * lower.y * upper.x * upper.y;
	if (coverage <= 0.0) { return 0.0; }
	return floor(textureLod(source_mask_texture, at, 0.0).r * coverage * 255.0 + 0.5) / 255.0;
}

float horizontal_blur(vec2 at, vec2 dx, vec2 tex_size, vec2 origin, vec2 extent, vec2 footprint, float full_size) {
	if (full_size <= 1.0) { return source_alpha(at, tex_size, origin, extent, footprint); }
	int effective_max = clamp(source_glow_max_radius, 0, MAX_GLOW_RADIUS);
	float clamped_size = min(full_size, float(effective_max * 2 + 1));
	float radius = (clamped_size - 1.0) * 0.5;
	int bound = min(int(ceil(radius)), effective_max);
	float edge = floor((radius - float(bound - 1)) * 255.0) / 255.0;
	float total = source_alpha(at, tex_size, origin, extent, footprint);
	for (int step = 1; step <= MAX_GLOW_RADIUS; step++) {
		if (step > bound) { break; }
		float weight = step == bound ? edge : 1.0;
		vec2 offset = dx * float(step);
		total += (source_alpha(at + offset, tex_size, origin, extent, footprint)
			+ source_alpha(at - offset, tex_size, origin, extent, footprint)) * weight;
	}
	return floor(total * 255.0 / clamped_size) / 255.0;
}

float source_glow(vec2 at, vec2 dx, vec2 dy, vec2 tex_size) {
	vec2 origin = floor(at * tex_size / 80.0) * 80.0;
	vec2 metadata = textureLod(source_mask_texture, (origin + vec2(40.0)) / tex_size, 0.0).gb;
	vec2 extent = floor(round(metadata * 255.0) * source_glow_ratio * 20.0) / (20.0 * source_glow_ratio);
	vec2 footprint = max(vec2(abs(dx.x) * tex_size.x, abs(dy.y) * tex_size.y), vec2(0.00001));
	// Ruffle applies filter scale from the stage view matrix only. The pulse and
	// parent transform are already baked into the cached source raster.
	vec2 scale = floor(source_canvas_scale * 65536.0) / 65536.0;
	float blur = source_glow_blur > 0.0 ? source_glow_blur : (source_tone == 4 ? 3.0 : 2.0);
	int effective_max = clamp(source_glow_max_radius, 0, MAX_GLOW_RADIUS);
	vec2 full_size = min(vec2(1.0) + (blur - 1.0) * scale, vec2(float(effective_max * 2 + 1)));
	vec2 local = at * tex_size - origin - vec2(8.0);
	vec2 reach = (ceil((full_size - vec2(1.0)) * 0.5) + vec2(0.5)) * footprint;
	if (source_fast_paths && (any(lessThan(local, -reach)) || any(greaterThan(local, extent + reach)))) { return 0.0; }
	// The later body pass completely covers opaque interior pixels. Omitting
	// the hidden glow there preserves source-over, including translucent hosts.
	if (source_fast_paths && glyph_modulate.a == 1.0 && all(greaterThan(local, footprint * 0.5)) && all(lessThan(local, extent - footprint * 0.5)) && textureLod(source_mask_texture, at, 0.0).r == 1.0) { return 0.0; }
	if (full_size.y <= 1.0) { return horizontal_blur(at, dx, tex_size, origin, extent, footprint, full_size.x); }
	float radius = (full_size.y - 1.0) * 0.5;
	int bound = min(int(ceil(radius)), effective_max);
	float edge = floor((radius - float(bound - 1)) * 255.0) / 255.0;
	float total = horizontal_blur(at, dx, tex_size, origin, extent, footprint, full_size.x);
	for (int step = 1; step <= MAX_GLOW_RADIUS; step++) {
		if (step > bound) { break; }
		float weight = step == bound ? edge : 1.0;
		vec2 offset = dy * float(step);
		total += (horizontal_blur(at + offset, dx, tex_size, origin, extent, footprint, full_size.x)
			+ horizontal_blur(at - offset, dx, tex_size, origin, extent, footprint, full_size.x)) * weight;
	}
	return floor(total * 255.0 / full_size.y) / 255.0;
}

float sample(float index) {
	return fract(sin(visual_seed * 0.173 + index * 12.9898) * 43758.5453);
}

void vertex() {
	glyph_modulate = COLOR;
	if (original_flash) {
		float ticks = clamp(floor(source_tick), 0.0, 20.0);
		float early = min(ticks, 3.0);
		float pulse = source_tone == 4 ? 1.2 : 1.0;
		if (source_tone == 1 || source_tone == 4) pulse += early * 0.4;
		if (source_tone == 2) pulse += early * 0.3;
		float travel = -5.0 * ticks;
		if (source_tone == 2) travel = -8.0 * ticks;
		if (source_tone == 1 || source_tone == 4) {
			travel = -10.0 * ticks;
			for (int index = 0; index < 20; index++) {
				if (float(index) < ticks) travel += sample(float(index) + 3.0) * 12.0;
			}
		}
		vec2 spawn = vec2((sample(1.0) - 0.5) * 40.0, (sample(2.0) - 0.5) * 40.0);
		if (!source_jitter) { spawn = vec2(0.0); travel = 0.0; }
		VERTEX = (VERTEX - label_center) * pulse * source_canvas_scale + label_center;
		VERTEX += (spawn + vec2(0.0, travel)) * source_canvas_scale;
	}
}

void fragment() {
	// Evaluate screen-space derivatives in uniform control flow for GLSL ES 3.00.
	vec2 uv_dx = dFdx(UV);
	vec2 uv_dy = dFdy(UV);
	if (bitmap_premultiplied) {
		vec4 glyph = texture(TEXTURE, UV);
		vec2 tex_size = vec2(textureSize(TEXTURE, 0));
		if (tex_size == vec2(800.0)) {
			float alpha = min(source_glow(UV, uv_dx, uv_dy, tex_size) * source_glow_strength, 1.0) * glyph_modulate.a;
			COLOR = vec4(glyph_modulate.rgb * alpha, alpha);
		} else {
			COLOR = vec4(glyph.rgb * glyph_modulate.rgb * glyph_modulate.a, glyph.a * glyph_modulate.a);
		}
	} else {
		COLOR.rgb *= COLOR.a;
	}
}
