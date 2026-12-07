shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
#include "res://Assets/Shaders/gaf_composite.gdshaderinc"
void fragment() {
 vec4 src = composite_source(texture(TEXTURE, UV));
 COLOR = vec4(src.rgb * src.a, src.a);
}
