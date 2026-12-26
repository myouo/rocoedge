shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform sampler2D source_backdrop : hint_screen_texture, filter_nearest, repeat_disable;
uniform vec4 tint_mult = vec4(1.0);
uniform vec4 tint_offset = vec4(0.0);
uniform float hit_flash_strength : hint_range(0.0, 1.0) = 0.0;
uniform vec4 row0 = vec4(1.0,0.0,0.0,0.0);
uniform vec4 row1 = vec4(0.0,1.0,0.0,0.0);
uniform vec4 row2 = vec4(0.0,0.0,1.0,0.0);
uniform vec4 row3 = vec4(0.0,0.0,0.0,1.0);
uniform vec4 matrix_offset = vec4(0.0);
uniform int mask_count = 0;
varying vec2 local_position;
varying vec4 vertex_color;
uniform sampler2D mask0 : filter_linear, repeat_disable;
uniform vec3 mask_x0;
uniform vec3 mask_y0;
uniform vec4 mask_rect0;
uniform vec2 mask_pivot0;
uniform sampler2D mask1 : filter_linear, repeat_disable;
uniform vec3 mask_x1;
uniform vec3 mask_y1;
uniform vec4 mask_rect1;
uniform vec2 mask_pivot1;
uniform sampler2D mask2 : filter_linear, repeat_disable;
uniform vec3 mask_x2;
uniform vec3 mask_y2;
uniform vec4 mask_rect2;
uniform vec2 mask_pivot2;
uniform sampler2D mask3 : filter_linear, repeat_disable;
uniform vec3 mask_x3;
uniform vec3 mask_y3;
uniform vec4 mask_rect3;
uniform vec2 mask_pivot3;
void vertex() { local_position = VERTEX; vertex_color = COLOR; }
void fragment() {
 vec4 sample_color = texture(TEXTURE, UV);
 vec4 ctx = sample_color * tint_mult + tint_offset;
 vec4 adjusted = vec4(dot(row0,ctx),dot(row1,ctx),dot(row2,ctx),dot(row3,ctx)) + matrix_offset;
 if (sample_color.a <= 0.00000001) adjusted = vec4(0.0);
 if (mask_count > 0) {
  vec2 p = vec2(dot(mask_x0,vec3(local_position,1.0)),dot(mask_y0,vec3(local_position,1.0))) + mask_pivot0;
  if (any(lessThan(p,vec2(0.0))) || any(greaterThanEqual(p,mask_rect0.zw))) discard;
  if (texture(mask0,(p+mask_rect0.xy)/vec2(textureSize(mask0,0))).a < 0.5) discard;
 }
 if (mask_count > 1) {
  vec2 p = vec2(dot(mask_x1,vec3(local_position,1.0)),dot(mask_y1,vec3(local_position,1.0))) + mask_pivot1;
  if (any(lessThan(p,vec2(0.0))) || any(greaterThanEqual(p,mask_rect1.zw))) discard;
  if (texture(mask1,(p+mask_rect1.xy)/vec2(textureSize(mask1,0))).a < 0.5) discard;
 }
 if (mask_count > 2) {
  vec2 p = vec2(dot(mask_x2,vec3(local_position,1.0)),dot(mask_y2,vec3(local_position,1.0))) + mask_pivot2;
  if (any(lessThan(p,vec2(0.0))) || any(greaterThanEqual(p,mask_rect2.zw))) discard;
  if (texture(mask2,(p+mask_rect2.xy)/vec2(textureSize(mask2,0))).a < 0.5) discard;
 }
 if (mask_count > 3) {
  vec2 p = vec2(dot(mask_x3,vec3(local_position,1.0)),dot(mask_y3,vec3(local_position,1.0))) + mask_pivot3;
  if (any(lessThan(p,vec2(0.0))) || any(greaterThanEqual(p,mask_rect3.zw))) discard;
  if (texture(mask3,(p+mask_rect3.xy)/vec2(textureSize(mask3,0))).a < 0.5) discard;
 }
 COLOR = adjusted * vertex_color;
 COLOR.rgb = mix(COLOR.rgb, vec3(1.0, 0.08, 0.08), hit_flash_strength);
 // Canvas render targets store premultiplied backdrop RGB. Keep zero-alpha
 // and partial-alpha backdrops, rather than assuming an opaque battle screen.
 // Unpremultiply above the same epsilon as gaf_composite_source.gdshader, and
 // clamp the straight color so float noise cannot reach NaN or out-of-range.
 vec4 base = texture(source_backdrop, SCREEN_UV);
 vec4 src = clamp(COLOR, vec4(0.0), vec4(1.0));
 vec3 base_rgb = base.a > 0.00000001 ? clamp(base.rgb / base.a, vec3(0.0), vec3(1.0)) : vec3(0.0);
 vec3 mixed = mix(2.0 * src.rgb * base_rgb, 1.0 - 2.0 * (1.0 - src.rgb) * (1.0 - base_rgb), step(vec3(0.5), base_rgb));
 vec3 premultiplied = (1.0 - src.a) * base.rgb
   + (1.0 - base.a) * src.rgb * src.a
   + src.a * base.a * mixed;
 COLOR = vec4(premultiplied, src.a + base.a * (1.0 - src.a));
}
