shader_type canvas_item;
render_mode unshaded, blend_disabled;
#include "res://Assets/Shaders/gaf_composite.gdshaderinc"
uniform sampler2D source_backdrop : hint_screen_texture, filter_nearest, repeat_disable;
uniform int source_mode = 1;
void fragment() {
 vec4 src = composite_source(texture(TEXTURE, UV));
 vec4 base = texture(source_backdrop, SCREEN_UV);
 vec3 straight_base = base.a > 0.00000001 ? base.rgb / base.a : vec3(0.0);
 vec3 mixed = max(src.rgb, straight_base);
 if (source_mode == 3) {
  mixed = mix(2.0 * src.rgb * straight_base, 1.0 - 2.0 * (1.0 - src.rgb) * (1.0 - straight_base), step(vec3(0.5), src.rgb));
 } else if (source_mode == 4) {
  mixed = src.rgb * straight_base;
 } else if (source_mode == 5) {
  mixed = src.rgb + straight_base - src.rgb * straight_base;
 } else if (source_mode == 6) {
  mixed = mix(2.0 * src.rgb * straight_base, 1.0 - 2.0 * (1.0 - src.rgb) * (1.0 - straight_base), step(vec3(0.5), straight_base));
 }
 vec3 rgb = base.rgb * (1.0 - src.a) + src.rgb * src.a * (1.0 - base.a) + mixed * src.a * base.a;
 if (source_mode == 1) rgb = base.rgb + src.rgb * src.a;
 COLOR = vec4(clamp(rgb, vec3(0.0), vec3(1.0)), src.a + base.a * (1.0 - src.a));
}
