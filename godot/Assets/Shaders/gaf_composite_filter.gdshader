shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
#include "res://Assets/Shaders/gaf_composite.gdshaderinc"
uniform int filter_kind = 0;
uniform vec2 input_size;
uniform float blur_width = 1.0;
uniform vec2 blur_direction = vec2(1,0);
uniform sampler2D original_image : filter_linear, repeat_disable;
uniform vec2 original_size;
uniform vec2 original_offset;
uniform vec2 displacement;
uniform vec4 glow_color;
uniform float glow_strength;
uniform bool inner;
uniform bool knockout;

vec4 source_at(sampler2D image, vec2 p) {
 if (any(lessThan(p,vec2(0.0))) || any(greaterThanEqual(p,input_size))) return vec4(0.0);
 return texture(image,p/input_size);
}

void fragment() {
 vec4 filtered;
 if (filter_kind == 1) {
  float radius = (blur_width - 1.0) * 0.5;
  filtered = source_at(TEXTURE,local_position);
  for (int i=1; i<=32; i++) {
   float weight = clamp(radius - float(i) + 1.0,0.0,1.0);
   if (weight <= 0.0) break;
   vec2 offset = blur_direction * float(i);
   filtered += (source_at(TEXTURE,local_position+offset)+source_at(TEXTURE,local_position-offset))*weight;
  }
  filtered /= blur_width;
 } else {
  float blur = source_at(TEXTURE,local_position-displacement).a;
  vec2 original_p = local_position-original_offset;
  vec4 dest = vec4(0.0);
  if (all(greaterThanEqual(original_p,vec2(0.0))) && all(lessThan(original_p,original_size))) {
   dest = texture(original_image,original_p/original_size);
  }
  vec4 glow = vec4(glow_color.rgb,1.0);
  if (inner) {
   float alpha = glow_color.a * clamp((1.0-blur)*glow_strength,0.0,1.0);
   filtered = glow*alpha*dest.a;
   if (!knockout) filtered += dest*(1.0-alpha);
  } else {
   float alpha = glow_color.a * clamp(blur*glow_strength,0.0,1.0);
   filtered = glow*alpha*(1.0-dest.a);
   if (!knockout) filtered += dest;
  }
 }
 vec4 src = composite_source(filtered);
 COLOR = vec4(src.rgb*src.a,src.a);
}
