uniform bool input_premultiplied = false;
uniform vec4 tint_mult = vec4(1.0);
uniform vec4 tint_offset = vec4(0.0);
uniform float hit_flash_strength = 0.0;
uniform vec4 row0 = vec4(1, 0, 0, 0);
uniform vec4 row1 = vec4(0, 1, 0, 0);
uniform vec4 row2 = vec4(0, 0, 1, 0);
uniform vec4 row3 = vec4(0, 0, 0, 1);
uniform vec4 matrix_offset = vec4(0.0);
uniform int mask_count = 0;
uniform bool mask_clip0 = false;
uniform bool mask_clip1 = false;
uniform bool mask_clip2 = false;
uniform bool mask_clip3 = false;
uniform sampler2D mask0 : filter_linear, repeat_disable;
uniform sampler2D mask1 : filter_linear, repeat_disable;
uniform sampler2D mask2 : filter_linear, repeat_disable;
uniform sampler2D mask3 : filter_linear, repeat_disable;
uniform vec3 mask_x0;
uniform vec3 mask_y0;
uniform vec3 mask_x1;
uniform vec3 mask_y1;
uniform vec3 mask_x2;
uniform vec3 mask_y2;
uniform vec3 mask_x3;
uniform vec3 mask_y3;
uniform vec4 mask_rect0;
uniform vec4 mask_rect1;
uniform vec4 mask_rect2;
uniform vec4 mask_rect3;
uniform vec2 mask_pivot0;
uniform vec2 mask_pivot1;
uniform vec2 mask_pivot2;
uniform vec2 mask_pivot3;
varying vec2 local_position;
varying vec4 vertex_color;

void vertex() {
 local_position = VERTEX;
 vertex_color = COLOR;
}

float mask_alpha(sampler2D image, vec3 mx, vec3 my, vec4 region, vec2 pivot, bool clip) {
 vec2 p = vec2(dot(mx, vec3(local_position, 1.0)), dot(my, vec3(local_position, 1.0))) + pivot;
 if (any(lessThan(p, vec2(0.0))) || any(greaterThanEqual(p, region.zw))) return 0.0;
 float alpha = texture(image, (p + region.xy) / vec2(textureSize(image, 0))).a;
 return clip ? step(0.5,alpha) : alpha;
}

vec4 composite_source(vec4 sampled) {
 if (input_premultiplied && sampled.a > 0.00000001) sampled.rgb /= sampled.a;
 vec4 ctx = sampled * tint_mult + tint_offset;
 vec4 adjusted = vec4(dot(row0, ctx), dot(row1, ctx), dot(row2, ctx), dot(row3, ctx)) + matrix_offset;
 if (sampled.a <= 0.00000001) adjusted = vec4(0.0);
 if (mask_count > 0) adjusted.a *= mask_alpha(mask0, mask_x0, mask_y0, mask_rect0, mask_pivot0, mask_clip0);
 if (mask_count > 1) adjusted.a *= mask_alpha(mask1, mask_x1, mask_y1, mask_rect1, mask_pivot1, mask_clip1);
 if (mask_count > 2) adjusted.a *= mask_alpha(mask2, mask_x2, mask_y2, mask_rect2, mask_pivot2, mask_clip2);
 if (mask_count > 3) adjusted.a *= mask_alpha(mask3, mask_x3, mask_y3, mask_rect3, mask_pivot3, mask_clip3);
 adjusted *= vertex_color;
 adjusted.rgb = mix(adjusted.rgb, vec3(1.0, 0.08, 0.08), hit_flash_strength);
 return clamp(adjusted, vec4(0.0), vec4(1.0));
}
