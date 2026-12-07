shader_type canvas_item;
render_mode unshaded;

uniform bool active = false;
uniform bool observed = false;
uniform bool fainted = false;
uniform bool hp_known = false;
uniform float hp_ratio : hint_range(0.0, 1.0) = 0.0;
uniform vec2 dimensions = vec2(966.0, 396.0);
uniform vec4 pink_color : source_color = vec4(0.95, 0.59, 0.73, 0.97);
uniform vec4 depleted_color : source_color = vec4(0.82, 0.85, 0.88, 0.97);
uniform vec4 gray_color : source_color = vec4(0.68, 0.70, 0.73, 0.96);
uniform vec4 active_border_color : source_color = vec4(0.06, 0.88, 0.46, 1.0);
uniform vec4 active_edge_color : source_color = vec4(0.02, 0.65, 0.32, 1.0);
uniform vec4 active_glow_color : source_color = vec4(0.20, 1.0, 0.55, 0.85);

void fragment() {
	vec2 position = UV * dimensions;
	vec2 point = abs(position - dimensions * 0.5) - (dimensions * 0.5 - vec2(19.0));
	float distance = length(max(point, vec2(0.0))) + min(max(point.x, point.y), 0.0) - 19.0;
	float edge = max(fwidth(distance), 0.7);
	float inside = 1.0 - smoothstep(-edge, edge, distance);
	// One physical HP span for the entire card. Restarting the coordinate at
	// the skill column creates two pink islands at every partial HP value.
	// Depletion advances left-to-right; remaining HP stays visible at the right.
	float boundary = (1.0 - clamp(hp_ratio, 0.0, 1.0)) * dimensions.x;
	bool known = observed && hp_known && !fainted;
	float filled = step(boundary, position.x);
	vec4 result = known ? mix(depleted_color, pink_color, filled) : gray_color;
	float separator = 1.0 - smoothstep(2.0, 3.0, abs(mod(position.y + 49.5, 99.0) - 49.5));
	result.rgb = mix(result.rgb, vec3(0.98), separator * 0.20);
	if (known && hp_ratio > 0.0 && hp_ratio < 1.0) {
		float guide = 1.0 - smoothstep(1.5, 3.0, abs(position.x - boundary));
		result.rgb = mix(result.rgb, vec3(0.98, 0.96, 0.98), guide * 0.85);
	}
	if (active && !fainted) {
		float pulse = 0.85 + 0.15 * sin(TIME * 3.5);
		float rim = 1.0 - smoothstep(1.5, 3.0, -distance);
		float card_border = 1.0 - smoothstep(3.5, 5.5, -distance);
		float glow_dist = max(-distance - 3.5, 0.0);
		float glow = (1.0 - smoothstep(0.0, 2.5, glow_dist)) * exp(-glow_dist * 0.5) * pulse * 0.50;
		vec3 border_col = mix(active_border_color.rgb, active_edge_color.rgb, rim);
		result.rgb = mix(result.rgb, border_col, card_border * pulse);
		result.rgb = mix(result.rgb, active_glow_color.rgb, glow);
	} else {
		float border = 1.0 - smoothstep(2.0, 4.0, -distance);
		result.rgb = mix(result.rgb, vec3(0.37, 0.36, 0.48), border * 0.35);
	}
	result.a *= inside;
	COLOR = result;
}
