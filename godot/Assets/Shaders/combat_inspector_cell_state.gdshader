shader_type canvas_item;
render_mode unshaded;

uniform bool grayscale = false;
uniform float corner_radius : hint_range(0.0, 0.5) = 0.0;

void fragment() {
	if (grayscale) {
		float gray = dot(COLOR.rgb, vec3(0.299, 0.587, 0.114));
		COLOR.rgb = vec3(gray);
	}
	if (corner_radius > 0.0) {
		vec2 point = abs(UV - vec2(0.5)) - vec2(0.5 - corner_radius);
		float distance = length(max(point, vec2(0.0))) + min(max(point.x, point.y), 0.0) - corner_radius;
		float edge = max(fwidth(distance), 0.001);
		COLOR.a *= 1.0 - smoothstep(-edge, edge, distance);
	}
}
