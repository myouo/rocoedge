shader_type canvas_item;
render_mode unshaded;

uniform bool grayscale = false;
varying vec4 vertex_tint;

void vertex() {
	vertex_tint = COLOR;
}

void fragment() {
	vec4 source = texture(TEXTURE, UV);
	// H5 builtin ui-sprite: IS_GRAY converts sampled RGB before vertex tint.
	if (grayscale) {
		float gray = dot(source.rgb, vec3(0.2126, 0.7152, 0.0722));
		source.rgb = vec3(gray);
	}
	COLOR = source * vertex_tint;
}
