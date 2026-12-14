shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;
uniform vec3 shade_color : source_color = vec3(0.055, 0.048, 0.040);
uniform float base_opacity : hint_range(0.0, 1.0) = 0.40;
varying float rr;
void vertex() {
	rr = clamp(length(VERTEX.xy), 0.0, 1.0);
}
void fragment() {
	float a = pow(1.0 - smoothstep(0.28, 1.0, rr), 1.6);
	ALBEDO = shade_color;
	ALPHA = clamp(a * base_opacity, 0.0, 1.0);
}
