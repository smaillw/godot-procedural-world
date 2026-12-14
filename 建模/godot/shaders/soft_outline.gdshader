// 柔和化 A 变体：描边软化（与 shaders/outline_edge.gdshader 同一算法，只改判据与墨色）
// 与基线版的差别：
//   1) edge_px 收细到 0.9 px（基线 1.35）；
//   2) 阈值由脚本按资产尺寸给（小件抬高、大件保持），见 soft_sample.gd；
//   3) 墨色不再是一个常量：读 screen_tex 的亮度，暗部的墨线跟着变暗
//      （ink_k → 0.30），亮部略提（ink_k → 1.20）—— 阴影侧的线会自己融进暗面，
//      不再是一圈均匀的黑边。
//
// 与基线 shader 的两处实现差异（都是为了让它在 SubViewport 里能跑）：
//   * 不写 ALPHA：写 ALPHA 会进透明队列，那里读不到深度纹理。改成不透明材质 +
//     discard，并把节点摆到极远处 —— opaque 队列按「近→远」画，最远的最后画，
//     再配合 depth_test_disabled 就是一层盖在画面上的墨线。
//   * 相机是反向 Z + 无限远平面，深度缓冲里存的是 near/z，不是 NDC 深度，
//     所以这里直接用它反算视距（拿 inv_proj 反算会得到 ~1 cm 的假距离）。
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, depth_test_disabled, fog_disabled;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D screen_tex : hint_screen_texture, filter_nearest;

uniform float edge_px = 0.9;
uniform float threshold = 0.06;
uniform float strength = 0.62;
uniform vec3 edge_color = vec3(0.085, 0.066, 0.052);
uniform float max_dist = 220.0;
uniform float cam_near = 0.006;
// 暗部墨色下探到 edge_color * ink_floor；亮部最多到 ink_hi
uniform float ink_floor = 0.30;
uniform float ink_hi = 1.20;

float lin_depth(vec2 uv) {
	float d = texture(depth_tex, uv).x;
	if (d < 1e-7) {
		return 1e4;   // 天空/背景：反向 Z 的 0 就是无穷远
	}
	return cam_near / d;
}

void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 0.0, 1.0);
}

void fragment() {
	vec2 px = vec2(edge_px) / VIEWPORT_SIZE;
	vec2 uv = SCREEN_UV;

	float d0 = lin_depth(uv + vec2(px.x, px.y));
	float d1 = lin_depth(uv + vec2(-px.x, -px.y));
	float d2 = lin_depth(uv + vec2(px.x, -px.y));
	float d3 = lin_depth(uv + vec2(-px.x, px.y));

	float g = abs(d2 - d3) + abs(d0 - d1);
	float dmin = min(min(d0, d1), min(d2, d3));
	if (dmin > max_dist) {
		discard;   // 近处才是要描的景，地面远端/天空边不画线
	}
	float rel = min(g / max(dmin, 0.01), 200.0);

	float e = smoothstep(threshold, threshold * 2.2, rel);
	e *= 1.0 - smoothstep(max_dist * 0.72, max_dist, dmin);

	float cov = e * strength;
	if (cov < 0.20) {
		discard;
	}

	// 墨色随局部亮度：暗面几乎不留线，亮面线略深一档
	vec3 sc = texture(screen_tex, uv).rgb;
	float lp = pow(clamp(dot(sc, vec3(0.2126, 0.7152, 0.0722)), 0.0, 1.0), 0.4545);
	float ink_k = mix(ink_floor, ink_hi, lp);

	ALBEDO = edge_color * ink_k;
}
