shader_type canvas_item;
render_mode unshaded;

// PlayerInfoUILogic trailOverlay/healOverlay filters (sprite 98/100 child
// shape 97). Each source ColorMatrixFilter row maps the fill's sampled RGB
// and adds the 8-bit offset normalized to 0..1.
uniform vec3 row_r = vec3(1.0, 0.0, 0.0);
uniform vec3 row_g = vec3(0.0, 1.0, 0.0);
uniform vec3 row_b = vec3(0.0, 0.0, 1.0);
uniform vec3 bias = vec3(0.0);
varying vec4 vertex_tint;

void vertex() {
	vertex_tint = COLOR;
}

void fragment() {
	vec4 source = texture(TEXTURE, UV);
	source.rgb = clamp(vec3(
		dot(source.rgb, row_r),
		dot(source.rgb, row_g),
		dot(source.rgb, row_b)
	) + bias, vec3(0.0), vec3(1.0));
	COLOR = source * vertex_tint;
}
