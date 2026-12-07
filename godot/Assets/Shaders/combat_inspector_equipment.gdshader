shader_type canvas_item;
render_mode unshaded;

uniform bool desaturated = false;
uniform float corner_radius : hint_range(0.0, 0.5) = 0.14;

void fragment() {
	vec2 point = abs(UV - vec2(0.5)) - vec2(0.5 - corner_radius);
	float distance = length(max(point, vec2(0.0))) + min(max(point.x, point.y), 0.0) - corner_radius;
	vec4 source = texture(TEXTURE, UV);
	if (desaturated) {
		source.rgb = vec3(dot(source.rgb, vec3(0.299, 0.587, 0.114)));
	}
	float edge = max(fwidth(distance), 0.0008);
	source.a *= 1.0 - smoothstep(-edge, edge, distance);
	COLOR = source;
}
