shader_type canvas_item;
render_mode unshaded;
uniform float radius = 12.0;
void fragment() {
	vec2 dimensions = 1.0 / TEXTURE_PIXEL_SIZE;
	vec2 q = abs((UV - vec2(0.5)) * dimensions) - (dimensions * 0.5 - vec2(radius));
	float distance = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - radius;
	COLOR.a *= 1.0 - smoothstep(-0.5, 0.5, distance);
}
