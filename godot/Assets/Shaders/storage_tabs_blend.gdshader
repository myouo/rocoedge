shader_type canvas_item;

uniform float opacity : hint_range(0.0, 1.0) = 0.78;
uniform float feather : hint_range(0.01, 0.5) = 0.18;
uniform vec4 uv_region = vec4(0.0, 0.0, 1.0, 1.0);

void fragment() {
    vec2 local_uv = (UV - uv_region.xy) / uv_region.zw;
    float edge = smoothstep(0.0, feather, local_uv.x);
    edge *= smoothstep(0.0, 0.055, local_uv.y) * (1.0 - smoothstep(0.945, 1.0, local_uv.y));
    // Fragment COLOR already contains the modulated texture color.
    COLOR.a *= edge * opacity;
}
