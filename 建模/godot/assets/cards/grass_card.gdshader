// P1.5 真 alpha 草簇：512 手绘贴图，不靠全屏描边。
// depth_draw_never = 不写深度 → outline_soft 的 depth_tex 看不到草，
// 草只保留贴图自带的墨边；代价是草不写深度，远景/遮挡由地形承担。
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform sampler2D albedo_tex : source_color, filter_linear, repeat_disable;
uniform vec3 tint : source_color = vec3(1.0);
uniform float wind_strength = 0.018;  // 世界米；只作用于卡片顶部
uniform float root_fade = 0.18;       // UV 高度内做抖动渐隐，配合下沉 0.12m
uniform float alpha_cutoff = 0.42;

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
	float uy = 1.0 - UV.y;      // 0 = 根
	float k = uy * uy;
	float t = TIME * 1.55 + v_wpos.x * 0.65 + v_wpos.z * 0.45;
	VERTEX.x += sin(t) * wind_strength * k;
	VERTEX.z += cos(t * 0.83 + 1.7) * wind_strength * 0.7 * k;
}

void fragment() {
	vec4 tex = texture(albedo_tex, v_uv);
	float uy = 1.0 - v_uv.y;    // 0 = 根，1 = 尖
	// 根部抖动渐隐：贴图 alpha × 随机阈值。卡片下沉 0.12m 后，
	// 可见部分基本在 fade≈1 的区域，只有坡地露出的根会读成碎草。
	float fade = smoothstep(0.0, root_fade, uy);
	float d = hash21(floor(v_uv * 512.0) + floor(v_wpos.xz * 17.0));
	float a = tex.a * step(d, fade);
	ALBEDO = tex.rgb * tint;
	ALPHA = a;
	ALPHA_SCISSOR_THRESHOLD = alpha_cutoff;
}
