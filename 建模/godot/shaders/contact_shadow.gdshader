shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;

uniform vec3 shade_color : source_color = vec3(0.055, 0.048, 0.040);
uniform float base_opacity = 0.42;
uniform float core = 0.55;       // 中心实心半径（0~1）：阴影片大部分被物体本体挡住，
                                 // 露在外面的只有 rr 0.5~1 那一圈，核心不收进来就等于没画
uniform float softness = 1.6;    // 外缘软化指数，越大过渡越柔
uniform float shift_mul = 0.30;  // 沿背光方向的偏移（相对半径）
uniform float sun_alpha = 1.0;   // 由日光强度合成：夜里归零，正午最实
uniform vec3 sun_flat = vec3(0.0, 0.0, 1.0);  // 指向太阳的水平方向
uniform float fade_near = 20.0;
uniform float fade_far = 42.0;
// 接触暗接强度乘子（2026-11-12）：1.0 = 现状；只乘 ALPHA，不改半径/偏移/日光。
uniform float strength = 1.0;
// ---- 雪线门（2026-12-06）----
// 雪面上「接地暗盘」不能是暖黑墨片：实拍山脊两侧 34 块 cliff_slab 的暗盘连成两条
// V≈0.45 的暖褐带（暗 4~5 档），把雪线读成两条脏带。雪面改成冷灰蓝的「雪窝」，
// 只暗一档（规格：接地最多暗 1 档）。窗口与地面 shader 的 snow_line_gate 同为 76~102 m。
uniform vec3 snow_shade : source_color = vec3(0.34, 0.39, 0.48);
uniform float snow_opacity = 0.62;
// ---- 实验档：把软圆盘改成「贴地墨环」（接触线方案 3，生产默认关）----
// ring_on = 1 时同一张 MultiMesh 不再铺软影，只在圆盘外缘画一圈墨线。
uniform float ring_on = 0.0;
uniform float ring_in = 0.80;      // 内圈（0~1，相对实例半径）
uniform float ring_out = 0.99;     // 外圈
uniform float ring_shrink = 1.0;   // 整圈半径缩放（树冠尺度的圆盘要收进来才贴树干）
uniform float ring_alpha = 0.86;
uniform vec3 ring_ink = vec3(0.068, 0.052, 0.040);

varying float rr;
varying float sn_k;

void vertex() {
	rr = clamp(length(VERTEX.xz), 0.0, 1.0);
	float r = length(MODEL_MATRIX[0].xyz);
	vec3 vv = VERTEX;
	vv.xz *= mix(1.0, ring_shrink, ring_on);
	vec3 wp = (MODEL_MATRIX * vec4(vv, 1.0)).xyz;
	sn_k = smoothstep(76.0, 102.0, wp.y);
	// 影子往背光侧偏一点：太阳低时偏得多，正午几乎居中。墨环必须同心，所以不偏。
	wp.xz -= sun_flat.xz * (r * shift_mul * (1.0 - ring_on));
	// 远处地形是 LOD 网格（2~4 m 三角），插值面比解析高度高出十几厘米，
	// 阴影片会大半埋进土里。按相机距离补一点抬升（22 m 外 +0.45 m）：
	// 这个距离上的视差不到 3 px，但能把「整片只露一道边」救回来。
	// 8~30 m 那版在 14~20 m 只补 0.02~0.21 m，实测树脚石脚仍是窄弧，所以提前到 6 m 起补。
	float camd = length(wp - INV_VIEW_MATRIX[3].xyz);
	wp += normalize(MODEL_MATRIX[1].xyz) * smoothstep(6.0, 22.0, camd) * 0.45;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(wp, 1.0);
}

void fragment() {
	if (ring_on > 0.5) {
		// 墨环：外缘一圈实线，内外各 1.5% 的软过渡；内圈透明。
		float a = smoothstep(ring_in, ring_in + 0.02, rr)
				* (1.0 - smoothstep(ring_out - 0.02, ring_out, rr));
		ALBEDO = ring_ink;
		ALPHA = clamp(a * ring_alpha, 0.0, 1.0);
		if (ALPHA < 0.05) {
			discard;
		}
	} else {
		float a = pow(1.0 - smoothstep(core, 1.0, rr), softness);
		a *= 1.0 - smoothstep(fade_near, fade_far, length(VERTEX));
		ALBEDO = mix(shade_color, snow_shade, sn_k);
		ALPHA = clamp(a * base_opacity * sun_alpha * strength
			* mix(1.0, snow_opacity, sn_k), 0.0, 1.0);
	}
}
