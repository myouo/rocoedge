shader_type canvas_item;
render_mode unshaded;

uniform bool desaturated = false;

void fragment() {
	// CanvasItem fragment COLOR already includes the texture and node modulation.
	vec4 source = COLOR;
	if (desaturated) {
		float gray = dot(source.rgb, vec3(0.2126, 0.7152, 0.0722));
		source.rgb = vec3(gray);
	}
	COLOR = source;
}
