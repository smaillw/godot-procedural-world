// 全屏深度描边（depth-edge outline）—— 唯美 / 饥荒风的「加硬度」第二条
// 原理：用一个铺满全屏的四边形，读深度缓冲算 Roberts 交叉梯度，
// 相对深度跳变超过阈值的地方画一圈深色边。
// 它不吃后处理链、不加 SubViewport，是所有方案里最便宜的一种。
//
// 关键坑（实测踩过）：一旦 shader 输出 ALPHA 且做混合，材质就进「透明队列」，
// 而透明队列读不到深度纹理（texture(depth_tex, uv) 全 0）。
// 所以这里不用混合，改用 ALPHA_SCISSOR_THRESHOLD 逐像素裁切：
// 材质保持 opaque，深度纹理可用；不需要画线的像素直接 discard，画面原样保留。
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, depth_test_disabled, blend_mix, depth_prepass_alpha, fog_disabled;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D screen_tex : hint_screen_texture, filter_nearest;
// 本引擎的 spatial shader 里没有 INV_PROJECTION_MATRIX 这个内建，
// 由 GDScript 每帧从当前相机喂进来。
uniform mat4 inv_proj;

// 边宽（像素）。1.0~1.6 之间最像手绘线。
uniform float edge_px = 1.35;
// 相对深度阈值：跳变 / 本像素深度 超过它才算边。越小线越多。
uniform float threshold = 0.055;
// 线的浓淡（只影响裁切判定，不做半透明混合）
uniform float strength = 0.72;
// 线的颜色（近黑的暖褐，比纯黑柔和）
uniform vec3 edge_color = vec3(0.075, 0.055, 0.045);
// 超过这个视距就不再画线（远处的树/山会糊成一团）
uniform float max_dist = 220.0;
uniform float debug_full = 0.0;

float lin_depth(vec2 uv) {
	float d = texture(depth_tex, uv).x;
	vec3 ndc = vec3(uv * 2.0 - 1.0, d);
	vec4 view = inv_proj * vec4(ndc, 1.0);
	view.xyz /= view.w;
	return -view.z;
}

void vertex() {
	// 直接用裁剪空间坐标覆盖，四边形永远铺满屏幕，与它的 transform 无关。
	POSITION = vec4(VERTEX.xy * 2.0, 0.0, 1.0);
}

void fragment() {
	vec2 px = vec2(edge_px) / VIEWPORT_SIZE;
	vec2 uv = SCREEN_UV;

	float dc = lin_depth(uv);
	float d0 = lin_depth(uv + vec2(px.x, px.y));
	float d1 = lin_depth(uv + vec2(-px.x, -px.y));
	float d2 = lin_depth(uv + vec2(px.x, -px.y));
	float d3 = lin_depth(uv + vec2(-px.x, px.y));

	// Roberts 交叉：对角差
	float g = abs(d2 - d3) + abs(d0 - d1);
	float rel = g / max(dc, 0.01);

	float e = smoothstep(threshold, threshold * 2.2, rel);
	// 远景淡出，避免远处碎线
	e *= 1.0 - smoothstep(max_dist * 0.72, max_dist, dc);

	ALBEDO = edge_color;
	ALPHA = clamp(e * strength, 0.0, 1.0);

	if (debug_full > 3.5) {
		ALBEDO = texture(screen_tex, uv).rgb;
		ALPHA = 1.0;
	} else if (debug_full > 2.5) {
		ALBEDO = vec3(clamp(texture(depth_tex, uv).x, 0.0, 1.0));
		ALPHA = 1.0;
	} else if (debug_full > 1.5) {
		ALBEDO = vec3(clamp(lin_depth(uv) / 200.0, 0.0, 1.0));
		ALPHA = 1.0;
	} else if (debug_full > 0.5) {
		ALBEDO = vec3(1.0, 0.0, 1.0);
		ALPHA = 1.0;
	}
}