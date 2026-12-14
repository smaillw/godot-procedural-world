// P1.7 草簇（混合版）：与 P1.5 的 grass_card.gdshader 同构，
// 区别只在不用 ALPHA_SCISSOR_THRESHOLD —— 草毯已经是不透明的底层，
// 草簇改为普通 alpha 混合后，叶缘和根部渐隐是软的，不再出现硬边浅色片。
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform sampler2D albedo_tex : source_color, filter_linear, repeat_disable;
uniform vec3 tint : source_color = vec3(1.0);
uniform float wind_strength = 0.018;
uniform float root_fade = 0.18;

varying vec2 v_uv;
varying vec3 v_wpos;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void vertex() {
	v_uv = UV;
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float uy = 1.0 - UV.y;
	float k = uy * uy;
	float t = TIME * 1.55 + v_wpos.x * 0.65 + v_wpos.z * 0.45;
	VERTEX.x += sin(t) * wind_strength * k;
	VERTEX.z += cos(t * 0.83 + 1.7) * wind_strength * 0.7 * k;
}

void fragment() {
	vec4 tex = texture(albedo_tex, v_uv);
	float uy = 1.0 - v_uv.y;
	float fade = smoothstep(0.0, root_fade, uy);
	float d = hash21(floor(v_uv * 512.0) + floor(v_wpos.xz * 17.0));
	float a = tex.a * step(d, fade);
	ALBEDO = tex.rgb * tint;
	ALPHA = a;
}
