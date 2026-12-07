shader_type canvas_item;
render_mode unshaded;

// A light PP-remaining backdrop behind a desktop inspector skill row. Each row
// is one flat tint: blue at full PP, red when the skill is empty, so rows with
// different remaining PP stay distinguishable from one another.
uniform float ratio : hint_range(0.0, 1.0) = 0.0;
uniform vec2 rect_size = vec2(218.0, 48.0);
uniform float corner_radius = 8.0;
uniform vec4 full_color : source_color = vec4(0.28, 0.60, 1.0, 0.24);
uniform vec4 empty_color : source_color = vec4(1.0, 0.36, 0.38, 0.24);
uniform bool grayscale = false;

void fragment() {
	vec2 pixel = UV * rect_size;
	float amount = clamp(ratio, 0.0, 1.0);
	vec3 color = mix(empty_color.rgb, full_color.rgb, amount);
	float alpha = mix(empty_color.a, full_color.a, amount);
	vec2 half_size = rect_size * 0.5;
	vec2 corner = abs(pixel - half_size) - (half_size - vec2(corner_radius));
	float distance = length(max(corner, vec2(0.0))) + min(max(corner.x, corner.y), 0.0) - corner_radius;
	float edge = max(fwidth(distance), 0.001);
	alpha *= 1.0 - smoothstep(-edge, edge, distance);
	if (grayscale) {
		color = vec3(dot(color, vec3(0.299, 0.587, 0.114)));
	}
	COLOR = vec4(color, alpha);
}
