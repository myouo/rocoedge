shader_type canvas_item;
render_mode unshaded;

// Circular portrait badge mask with a theme-colored outer ring for corner healer avatars.
uniform vec4 ring_color : source_color = vec4(0.145, 0.388, 0.922, 1.0);
uniform vec4 backdrop_color : source_color = vec4(1.0, 1.0, 1.0, 0.96);
uniform float ring_ratio : hint_range(0.0, 0.3) = 0.04;

void fragment() {
	vec2 centered = UV - vec2(0.5);
	float dist = length(centered);
	float aa = max(fwidth(dist), 0.012);
	float outer = 1.0 - smoothstep(0.5 - aa, 0.5, dist);
	float inner_radius = max(0.5 - ring_ratio, 0.1);
	float inner = 1.0 - smoothstep(inner_radius - aa, inner_radius, dist);

	vec4 tex = texture(TEXTURE, UV);
	vec3 fill_rgb = mix(backdrop_color.rgb, tex.rgb, tex.a);
	vec3 rgb = mix(ring_color.rgb, fill_rgb, inner);
	COLOR = vec4(rgb, outer * ring_color.a);
}
