shader_type canvas_item;

// 官方「对战」三张标题图的金色渐变：顶部 #FAFF9A，中部 #FFCC00，底部 #CC6600。
// 回忆挑战赛没有官方标题图，用同一个渐变给作者文字上色：填充是亮色、描边是深棕
// #381416，所以按像素亮度区分两者，描边和抗锯齿过渡保留作者颜色。
uniform vec4 top_color : source_color = vec4(0.980, 1.000, 0.604, 1.0);
uniform vec4 middle_color : source_color = vec4(1.000, 0.800, 0.000, 1.0);
uniform vec4 bottom_color : source_color = vec4(0.800, 0.400, 0.000, 1.0);
// 字形在标签局部坐标里的上下沿；两端之间线性插值，不随标签留白拉伸。
uniform float glyph_top = 0.0;
uniform float glyph_bottom = 32.0;

varying float glyph_y;

void vertex() {
	glyph_y = VERTEX.y;
}

void fragment() {
	float t = clamp((glyph_y - glyph_top) / max(glyph_bottom - glyph_top, 1.0), 0.0, 1.0);
	vec3 gold = t < 0.5
			? mix(top_color.rgb, middle_color.rgb, t * 2.0)
			: mix(middle_color.rgb, bottom_color.rgb, t * 2.0 - 1.0);
	float ink = smoothstep(0.30, 0.55, max(COLOR.r, max(COLOR.g, COLOR.b)));
	COLOR.rgb = mix(COLOR.rgb, gold, ink);
}
