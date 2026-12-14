// 屏幕空间接触线（实验档，未接入生产）
//
// 目标：物体与地面相接的那一圈画一条墨线，语言与角色 2.4 px / 世界 0.9 px 描边一致。
//
// 判据（三条同时成立才落墨，缺一不画）：
//   1) 本像素比邻域里某个像素「略远」——即本像素站在地面一侧、被物体微微挡住。
//      抬高上限 band_rel：物体压在远景上的轮廓（树干两侧）深度差很大，排除。
//   2) 深度差不为 0：纯同面（木纹、法线噪声）不算接触。
//   3) 同一邻域存在颜色跳变：接触线两侧一边是物体材质、一边是地面。
//      只靠深度不行——物体底面与地面在深度上几乎是连续的（真实接触处深度差≈0），
//      颜色才是把两者分开的那一路信号。
//
// 成本：全屏 1 个 quad、每像素 8 次深度采样 + 8 次屏幕色采样，无额外 buffer、无额外 pass。
//
// 关键坑（沿用 outline_edge.gdshader 的结论）：写 ALPHA 会进透明队列，那里读不到
// 深度纹理。这里保持 opaque + discard，节点摆到相机背后最远处，最后画。
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, depth_test_disabled, fog_disabled;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D screen_tex : hint_screen_texture, filter_nearest;

uniform float cam_near = 0.08;
// 采样环半径（像素）：决定线宽。1.6 时落地约 1.5~2 px。
uniform float reach_px = 1.6;
// 深度差下限（相对本像素深度）：低于它当作同一张面（木纹、软阴影边缘）。
uniform float min_rel = 0.0008;
// 深度差上限：高于它是在跟远景轮廓打交道（树干两侧、树冠边缘），不是接触。
uniform float band_rel = 0.10;
// 颜色跳变下限（sRGB 亮度差）。太低会把地面颗粒/软阴影边缘也勾出来。
uniform float color_step = 0.14;
uniform float strength = 0.80;
uniform vec3 ink_color = vec3(0.070, 0.052, 0.040);
uniform float fade_start = 8.0;
uniform float fade_end = 20.0;

float lin_depth(vec2 uv) {
	float d = texture(depth_tex, uv).x;
	if (d < 1e-7) {
		return 1e4;   // 反向 Z：0 = 无穷远
	}
	return cam_near / d;
}

float luma_at(vec2 uv) {
	vec3 c = texture(screen_tex, uv).rgb;
	return dot(c, vec3(0.2126, 0.7152, 0.0722));
}

void probe(vec2 q, float lc, inout float dmin, inout float lstep) {
	dmin = min(dmin, lin_depth(q));
	lstep = max(lstep, abs(lc - luma_at(q)));
}

void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 0.0, 1.0);
}

void fragment() {
	vec2 uv = SCREEN_UV;
	float d = lin_depth(uv);
	if (d > fade_end || d >= 1e3) {
		discard;
	}

	vec2 px = vec2(reach_px) / VIEWPORT_SIZE;
	float lc = luma_at(uv);
	float dmin = d;
	float lstep = 0.0;
	probe(uv + vec2(px.x, 0.0), lc, dmin, lstep);
	probe(uv + vec2(-px.x, 0.0), lc, dmin, lstep);
	probe(uv + vec2(0.0, px.y), lc, dmin, lstep);
	probe(uv + vec2(0.0, -px.y), lc, dmin, lstep);
	probe(uv + vec2(px.x, px.y), lc, dmin, lstep);
	probe(uv + vec2(-px.x, px.y), lc, dmin, lstep);
	probe(uv + vec2(px.x, -px.y), lc, dmin, lstep);
	probe(uv + vec2(-px.x, -px.y), lc, dmin, lstep);

	float rel = (d - dmin) / max(d, 0.01);
	if (rel < min_rel || rel > band_rel) {
		discard;
	}
	if (lstep < color_step) {
		discard;
	}

	float e = smoothstep(min_rel, min_rel * 3.0, rel);
	e *= 1.0 - smoothstep(band_rel * 0.55, band_rel, rel);
	e *= 1.0 - smoothstep(fade_start, fade_end, d);

	float cov = e * strength;
	if (cov < 0.22) {
		discard;
	}
	ALBEDO = ink_color;
}
