shader_type canvas_item;

uniform bool desaturated = false;

void fragment() {
	vec4 source = texture(TEXTURE, UV);
	// SpiritCell.iconLoader: cc.Mask ELLIPSE, 120 x 120. Rectangular
	// clip_contents alone leaves the portrait's corners outside the round frame.
	if (distance(UV, vec2(0.5)) > 0.5) {
		discard;
	}
	if (desaturated) {
		float value = dot(source.rgb, vec3(0.299, 0.587, 0.114));
		source.rgb = vec3(value);
	}
	COLOR = source;
}
