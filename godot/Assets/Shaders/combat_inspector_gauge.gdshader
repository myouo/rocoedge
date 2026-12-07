shader_type canvas_item;
render_mode unshaded;

uniform bool active = false;
uniform bool observed = false;
uniform bool pp_known = false;
uniform bool fainted = false;
uniform float pp_ratio : hint_range(0.0, 1.0) = 0.0;
uniform vec4 active_color : source_color = vec4(0.06, 0.88, 0.46, 1.0);
uniform vec4 active_edge_color : source_color = vec4(0.02, 0.65, 0.32, 1.0);
uniform vec4 active_glow_color : source_color = vec4(0.20, 1.0, 0.55, 0.85);
uniform vec4 idle_color : source_color = vec4(0.83, 0.87, 0.89, 0.94);
uniform vec4 pp_color : source_color = vec4(1.0, 0.80, 0.20, 1.0);
uniform vec4 pp_low_color : source_color = vec4(1.0, 0.49, 0.16, 1.0);
uniform vec4 pp_track_color : source_color = vec4(0.18, 0.23, 0.29, 0.95);
uniform vec4 hp_plate_color : source_color = vec4(0.07, 0.10, 0.13, 0.92);

float coverage(float distance, float edge) {
	return 1.0 - smoothstep(-edge, edge, distance);
}

float ring(float radius, float center, float width, float edge) {
	return coverage(abs(radius - center) - width, edge);
}

float arc(vec2 point, float angle, float sweep, float edge) {
	float track = abs(length(point) - 0.416) - 0.026;
	vec2 endpoint = vec2(-cos(sweep), -sin(sweep)) * 0.416;
	float caps = min(length(point - vec2(-0.416, 0.0)), length(point - endpoint)) - 0.026;
	return coverage(angle <= sweep ? min(track, caps) : caps, edge);
}

void fragment() {
	vec2 point = UV - vec2(0.5);
	float radius = length(point);
	float edge = max(fwidth(radius), 0.0008);
	float outline = ring(radius, 0.466, 0.028, edge);
	float rim = max(ring(radius, 0.495, 0.003, edge), ring(radius, 0.437, 0.002, edge));

	vec4 result;
	if (active && !fainted) {
		float pulse = 0.85 + 0.15 * sin(TIME * 3.5);
		float ring_dist = abs(radius - 0.466);
		float glow = exp(-max(ring_dist - 0.024, 0.0) * 45.0) * pulse;
		glow *= coverage(radius - 0.499, edge);

		vec4 glow_col = vec4(active_glow_color.rgb, active_glow_color.a * glow * 0.70);
		vec4 core_col = active_color;
		result = mix(glow_col, core_col, outline);
		result.a = max(outline, glow_col.a);
		result = mix(result, active_edge_color, rim);
	} else {
		result = idle_color;
		result.a *= outline;
		vec4 rim_color = vec4(0.31, 0.38, 0.43, 0.5);
		result = mix(result, rim_color, rim);
	}
	if (observed) {
		// Fade the lower-left scrim into the portrait and follow its circular
		// edge; a hard rectangle leaves a visible step behind the HP digits.
		float inside = coverage(radius - 0.438, edge);
		float vertical_fade = smoothstep(0.55, 0.70, UV.y);
		float side_fade = 1.0 - smoothstep(0.54, 0.66, UV.x);
		float plate_alpha = hp_plate_color.a * vertical_fade * side_fade * inside;
		// Composite straight alpha correctly: transparent blue ring pixels must
		// not add a cyan fringe to the softened shadow.
		float combined_alpha = plate_alpha + result.a * (1.0 - plate_alpha);
		if (combined_alpha > 0.0) {
			result.rgb = (hp_plate_color.rgb * plate_alpha + result.rgb * result.a * (1.0 - plate_alpha)) / combined_alpha;
		}
		result.a = combined_alpha;

		// Use the upper semicircle so neither lower-corner inset can obscure PP.
		// Clockwise from nine to three o'clock; the midpoint is twelve o'clock.
		float angle = mod(atan(point.x, -point.y) + 1.5707963 + 6.2831853, 6.2831853);
		float meter = arc(point, angle, 3.1415927, edge);
		vec4 meter_color = pp_track_color;
		meter_color.a *= meter;
		result = mix(result, meter_color, meter);
		if (pp_known && pp_ratio > 0.0) {
			float fill = arc(point, angle, clamp(pp_ratio, 0.0, 1.0) * 3.1415927, edge);
			vec4 fill_color = pp_ratio <= 0.25 ? pp_low_color : pp_color;
			if (fainted) {
				fill_color.rgb = mix(fill_color.rgb, vec3(0.60), 0.72);
			}
			fill_color.a *= fill;
			result = mix(result, fill_color, fill);
		}
		// A dark halo keeps the half-capacity reference visible on gold and track.
		vec2 midpoint = vec2(0.0, -1.0);
		vec2 tangent = vec2(-midpoint.y, midpoint.x);
		vec2 tick_point = vec2(dot(point, midpoint) - 0.399, dot(point, tangent));
		vec2 tick_box = abs(tick_point) - vec2(0.035, 0.007);
		float tick_distance = length(max(tick_box, vec2(0.0))) + min(max(tick_box.x, tick_box.y), 0.0);
		float halo = coverage(tick_distance - 0.004, edge);
		result = mix(result, vec4(0.05, 0.08, 0.12, 1.0), halo);
		float tick = coverage(tick_distance, edge);
		result = mix(result, vec4(1.0, 0.97, 0.85, 1.0), tick);
	}
	COLOR = result;
}
