// 全屏深度描边 —— A 档「柔和描边」（管线默认）
//
// 与 shaders/outline_edge.gdshader（旧硬档）同一套 Roberts 交叉判据，只改三处：
//   1) 线宽按资产尺寸收细（0.85~0.95 px，旧档固定 1.35）；
//   2) 阈值由资产尺寸给（小件抬到只留外轮廓，大件保持），旧档固定 0.055；
//   3) 墨色不再是一个常量：读 screen_tex 的亮度，暗部融进暗面、亮部略深。
//
// 与旧档的两处实现差异（SubViewport / 主视口都能跑）：
//   * 不写 ALPHA：写 ALPHA 会进透明队列，那里读不到深度纹理。改成不透明材质 +
//     discard，节点由 scripts/outline_pass.gd 每帧摆到相机背后，
//     opaque 队列里它距离最远 → 最后画，再配合 depth_test_disabled 盖在画面上。
//   * 相机是反向 Z + 无限远平面，深度缓冲里存的是 near/z，所以直接用它反算视距。
//     拿 inv_proj 反算会得到 ~1 cm 的假距离。
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, depth_test_disabled, fog_disabled;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D screen_tex : hint_screen_texture, filter_nearest;

// 线宽（像素）。由 OutlinePreset 按尺寸给，0.85~0.95 之间。
uniform float edge_px = 0.9;
// 相对深度阈值：跳变 / 最近邻深度 超过它才算边。越大线越少（只留外轮廓）。
uniform float threshold = 0.07;
// 线的最浓不透明度。低于 0.20 的覆盖直接丢弃（细线不要半透明灰边）。
uniform float strength = 0.62;
// 线的基本色（近黑暖褐，比纯黑柔和）
uniform vec3 edge_color = vec3(0.085, 0.066, 0.052);
// 超过这个视距不再画线（远景糊成一团）
uniform float max_dist = 80.0;
// 由脚本每帧喂当前相机的 near（反向 Z 反算视距用）
uniform float cam_near = 0.1;
// 暗部墨色下探到 edge_color * ink_floor；亮部最多到 edge_color * ink_hi
uniform float ink_floor = 0.28;
uniform float ink_hi = 0.95;
// 0 = 软档：覆盖够浓就画不透明墨线（线细、边缘硬一点，读作手绘线）
// 1 = 旧硬档：按 strength 与画面混合（等价旧 shader 的 ALPHA 混合，但不用透明队列）
uniform float ink_blend = 0.0;

// ---- 雪线门（2026-12-06）----------------------------------------------------
// 雪线以上不画地面墨线（规格：地面表面线只给裸地裂缝/石缝）。
// 深度缓冲里存的是 near/z（反向 Z），而对**平面**来说 1/z 在屏幕空间是线性的：
//   · 斜面被掠射（雪脊两侧的陡坡）→ 一阶差分很大、**二阶差分≈0**；
//   · 真断口（石头/树的轮廓）→ 二阶差分 ≈ 一阶差分。
// 所以雪线以上按「台阶度 k = 二阶/一阶」过滤：陡坡整片涂黑没了，物体轮廓照旧。
uniform float snow_y0 = 76.0;   // 与地面 shader 的 snow_line_gate 同一个窗口
uniform float snow_y1 = 102.0;
// 0 = 关（改前行为）  1 = 雪线以上全关  2 = 雪线以上只留台阶边（默认）
uniform int snow_mode = 2;
uniform float snow_step_lo = 0.55;
uniform float snow_step_hi = 0.90;

// ---- 小叶不描线（2026-12-09）------------------------------------------------
// 叶片是密集的小面片，片与片之间的深度落差只有零点几米，Roberts 判据照样判成边，
// 于是每片叶子都被描一圈黑边，密林读成「碎玻璃」。纯靠深度/颜色判据分不开
// 「小叶的边」和「石头的边」（两者都是短小的真断口），所以改成**材质语义掩膜**：
// scripts/veg_mask.gd 用一份独立的 1/4 分辨率视口，把树模型按树 shader 同一套
// bark 判据（COLOR.g < COLOR.r*1.15 且 |NORMAL.y| < 0.62）渲染成「叶=白 / 树皮=黑」，
// 这里按屏幕 UV 采样该掩膜；掩膜是叶片的地方整条线不画（含叶对天空的剪影），
// 树皮/岩石/地面/生物不受影响。veg_gate=0 一键回改前（掩膜未接时也恒为 0）。
uniform sampler2D veg_tex : filter_linear;
uniform float veg_gate = 0.0;
uniform float veg_lo = 0.10;
uniform float veg_hi = 0.32;

varying vec3 v_wdir;

float lin_raw(float d) {
	if (d < 1e-7) {
		return 1e4;   // 天空/背景：反向 Z 的 0 就是无穷远
	}
	return cam_near / d;
}

void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 0.0, 1.0);
	// 全屏 quad 的四个角就是 NDC 四个角：把「视空间视线方向」线性插值给 fragment，
	// fragment 里乘上视距就是世界坐标（比在 fragment 里反投影稳，不吃 SCREEN_UV 朝向）。
	vec2 ndc = VERTEX.xy * 2.0;
	vec3 vdir = vec3(ndc.x / PROJECTION_MATRIX[0][0], ndc.y / PROJECTION_MATRIX[1][1], -1.0);
	v_wdir = (INV_VIEW_MATRIX * vec4(vdir, 0.0)).xyz;
}

void fragment() {
	vec2 px = vec2(edge_px) / VIEWPORT_SIZE;
	vec2 uv = SCREEN_UV;

	float rc = texture(depth_tex, uv).x;
	float r0 = texture(depth_tex, uv + vec2(px.x, px.y)).x;
	float r1 = texture(depth_tex, uv + vec2(-px.x, -px.y)).x;
	float r2 = texture(depth_tex, uv + vec2(px.x, -px.y)).x;
	float r3 = texture(depth_tex, uv + vec2(-px.x, px.y)).x;

	float dc = lin_raw(rc);
	float d0 = lin_raw(r0);
	float d1 = lin_raw(r1);
	float d2 = lin_raw(r2);
	float d3 = lin_raw(r3);

	float g = abs(d2 - d3) + abs(d0 - d1);
	float dmin = min(min(d0, d1), min(d2, d3));
	if (dmin > max_dist) {
		discard;   // 近处才是要描的景，地面远端/天空边不画线
	}
	float rel = min(g / max(dmin, 0.01), 200.0);

	float e = smoothstep(threshold, threshold * 2.2, rel);
	e *= 1.0 - smoothstep(max_dist * 0.72, max_dist, dmin);

	// 小叶不描线：叶片掩膜（1/4 分辨率，线性过滤）覆盖的地方整条线不画
	float vg = max(max(texture(veg_tex, uv).r, texture(veg_tex, uv + vec2(px.x, px.y)).r),
		max(texture(veg_tex, uv - vec2(px.x, px.y)).r, texture(veg_tex, uv + vec2(px.x, -px.y)).r));
	vg = max(vg, texture(veg_tex, uv + vec2(-px.x, px.y)).r);
	// 掩膜是 1/4 分辨率，叶尖处会缩一圈；再取 2 px 外圈，叶片边缘不留残线。
	vec2 px2 = px * 2.0;
	float vg2 = max(max(texture(veg_tex, uv + px2).r, texture(veg_tex, uv - px2).r),
		max(texture(veg_tex, uv + vec2(px2.x, -px2.y)).r, texture(veg_tex, uv + vec2(-px2.x, px2.y)).r));
	vg = max(vg, vg2);
	e *= 1.0 - veg_gate * smoothstep(veg_lo, veg_hi, vg);

	// 雪线门：雪线以上不画地面墨线（判据见 uniform 处）
	if (snow_mode > 0) {
		float wy = CAMERA_POSITION_WORLD.y + v_wdir.y * dc;
		float sn = smoothstep(snow_y0, snow_y1, wy);
		if (sn > 0.001) {
			if (snow_mode == 1) {
				e *= 1.0 - sn;
			} else {
				float lap = abs(r0 + r1 - 2.0 * rc) + abs(r2 + r3 - 2.0 * rc);
				float gr = abs(r2 - r3) + abs(r0 - r1);
				float k = lap / max(gr, 1e-7);
				e *= mix(1.0, smoothstep(snow_step_lo, snow_step_hi, k), sn);
			}
		}
	}

	// 边缘四邻里最暗的一侧：线的亮度上限以它为准（暗部压墨用）
	float lum_edge = min(min(
		dot(texture(screen_tex, uv + vec2(px.x, px.y)).rgb, vec3(0.2126, 0.7152, 0.0722)),
		dot(texture(screen_tex, uv - vec2(px.x, px.y)).rgb, vec3(0.2126, 0.7152, 0.0722))),
		min(dot(texture(screen_tex, uv + vec2(px.x, -px.y)).rgb, vec3(0.2126, 0.7152, 0.0722)),
			dot(texture(screen_tex, uv - vec2(px.x, -px.y)).rgb, vec3(0.2126, 0.7152, 0.0722))));

	float cov = e * strength;
	// 软档：低于 0.20 的覆盖直接丢弃（细线不要半透明灰边）
	if (ink_blend < 0.5 && cov < 0.20) {
		discard;
	}
	if (cov < 0.003) {
		discard;
	}

	// 墨色随局部亮度：暗面几乎不留线，亮面线略深一档
	vec3 sc = texture(screen_tex, uv).rgb;
	float lum = dot(sc, vec3(0.2126, 0.7152, 0.0722));
	float lp = pow(clamp(lum, 0.0, 1.0), 0.4545);
	float ink_k = mix(ink_floor, ink_hi, lp);
	vec3 ink = edge_color * ink_k;

	// 夜晚 / 暗部防「墨线发光」：曾试过删掉下面那段 30% 混背景；实测白天阴影
	// 外观会整体改变（昼间 >12/255 的像素 20 万+），已回退。发光边只出现在
	// 叶缘，因此改由叶片掩膜整条不画（见上方 veg_tex 段），非叶物体保持原样。
	float ink_lum = dot(ink, vec3(0.2126, 0.7152, 0.0722));
	float dark = 1.0 - smoothstep(0.06, 0.22, lum_edge);
	ink *= mix(1.0, min(1.0, lum_edge * 0.90 / max(ink_lum, 1e-4)), dark);

	// 软档：ink_mix 恒为 1.0（不透明墨线）；旧硬档才按 strength 混。
	// 暗部按 30% 墨量 + 70% 背景色混合：这是验收过的「暗部融进暗面」写法，
	// 白天/阴影外观靠它保持不变。叶缘「发光边」不再在这里修 —— 叶片由
	// veg_gate 掩膜整条不画（见上方 veg_tex 段），非叶物体的暗部墨线保持原样。
	float ink_mix = ink_blend > 0.5 ? cov : 1.0;
	ink_mix *= mix(0.30, 1.0, smoothstep(0.03, 0.18, lum_edge));

	ALBEDO = mix(sc, ink, ink_mix);
}
