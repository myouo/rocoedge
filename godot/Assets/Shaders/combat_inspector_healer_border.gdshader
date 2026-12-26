shader_type canvas_item;
render_mode unshaded;

// Rounded rectangular dashed border for combat inspector healer target cards.
// Uses perimeter arc-length parameterization so dashes stay uniform along all
// four straight edges and rounded corners, with an optional inset (`inset_px`)
// for the active-pet inner dashed frame ("外实内虚双框").
uniform vec2 rect_size = vec2(284.0, 240.0);
uniform float inset_px = 0.0;
uniform float corner_radius = 12.0;
uniform float border_width = 2.4;
uniform float dash_length = 8.0;
uniform float gap_length = 5.0;
uniform vec4 border_color : source_color = vec4(0.145, 0.388, 0.922, 1.0);
uniform bool emphasized = false;

const float HALF_PI = 1.57079632679;

float perimeter_distance(vec2 p, vec2 half_size, float r) {
	vec2 inner = max(half_size - vec2(r), vec2(0.0));
	float top_w = 2.0 * inner.x;
	float side_h = 2.0 * inner.y;
	float arc = HALF_PI * r;

	// Quadrant-based perimeter progress starting from top-left straight edge, clockwise.
	if (p.y <= -inner.y && p.x >= -inner.x && p.x <= inner.x) {
		return p.x + inner.x;
	}
	float acc = top_w;
	if (p.x > inner.x && p.y < -inner.y) {
		vec2 d = p - vec2(inner.x, -inner.y);
		float angle = atan(d.x, -d.y);
		return acc + clamp(angle, 0.0, HALF_PI) * r;
	}
	acc += arc;
	if (p.x >= inner.x && p.y >= -inner.y && p.y <= inner.y) {
		return acc + (p.y + inner.y);
	}
	acc += side_h;
	if (p.x > inner.x && p.y > inner.y) {
		vec2 d = p - vec2(inner.x, inner.y);
		float angle = atan(d.y, d.x);
		return acc + clamp(angle, 0.0, HALF_PI) * r;
	}
	acc += arc;
	if (p.y >= inner.y && p.x >= -inner.x && p.x <= inner.x) {
		return acc + (inner.x - p.x);
	}
	acc += top_w;
	if (p.x < -inner.x && p.y > inner.y) {
		vec2 d = p - vec2(-inner.x, inner.y);
		float angle = atan(-d.x, d.y);
		return acc + clamp(angle, 0.0, HALF_PI) * r;
	}
	acc += arc;
	if (p.x <= -inner.x && p.y >= -inner.y && p.y <= inner.y) {
		return acc + (inner.y - p.y);
	}
	acc += side_h;
	vec2 d = p - vec2(-inner.x, -inner.y);
	float angle = atan(-d.y, -d.x);
	return acc + clamp(angle, 0.0, HALF_PI) * r;
}

void fragment() {
	vec2 pixel = UV * rect_size;
	vec2 center = rect_size * 0.5;
	vec2 p = pixel - center;
	vec2 box_half = max(center - vec2(inset_px), vec2(4.0));
	float r = clamp(corner_radius - inset_px * 0.5, 2.0, min(box_half.x, box_half.y));
	float stroke = emphasized ? (border_width + 0.8) : border_width;

	vec2 q = abs(p) - (box_half - vec2(r));
	float sd = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - r;

	// Stroke band lies inside the rounded box: [-stroke, 0.0].
	float aa = max(fwidth(sd), 0.75);
	float outer_mask = 1.0 - smoothstep(-aa * 0.5, aa * 0.5, sd);
	float inner_mask = smoothstep(-stroke - aa * 0.5, -stroke + aa * 0.5, sd);
	float band = outer_mask * inner_mask;

	// Dash pattern along the rounded-rectangle perimeter.
	float period = max(dash_length + gap_length, 1.0);
	float along = perimeter_distance(p, box_half - vec2(stroke * 0.5), max(r - stroke * 0.5, 1.0));
	float phase = mod(along, period);
	float dash_edge = 0.75;
	float dash_mask = smoothstep(0.0, dash_edge, phase) * (1.0 - smoothstep(dash_length - dash_edge, dash_length, phase));

	float alpha = border_color.a * band * dash_mask * (emphasized ? 1.0 : 0.92);
	vec3 rgb = emphasized ? mix(border_color.rgb, vec3(1.0), 0.14) : border_color.rgb;
	COLOR = vec4(rgb, alpha);
}
