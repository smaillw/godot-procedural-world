// P0 成像层：把 3D 画面压成一张“纸面插画”。
// 只做四件事：降饱和、冷暖分离、明度色阶、纸纹/纤维。
// 不画描边（描边由 OutlinePass 负责），不碰 UI（CanvasLayer 放在 HUD 之下）。
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, repeat_disable, filter_linear;

// 明度色阶数。8 = 轻微块面；6 = 更像手绘；10+ 接近连续。
// 2026-12-12：24 → 64。24 级步长 1/24≈0.042 比云面的明度梯度还粗，只能靠抖动去糊，
// 而抖动静下来就是满屏颗粒（用户实拍指认的「屏幕噪声」）。抬到 64 级后台阶细到看不见，
// 抖动需求随之降到 0.20，颗粒与色带一起消失（实测天空高频 −71%、低频色带 −64%）。
uniform float levels = 64.0;
// 色阶量化前的抖动强度（0 = 旧行为，1 = 满幅抖动）。用来打散闭合等高线。
// 64 级下 0.20 足够打断残余台阶，又不会自己变成可见颗粒。
uniform float dither = 0.20;
// 细纸纹强度（逐像素）与尺度（1 = 1 像素）。
// 2026-12-12：归零。逐像素白噪声没有结构价值，是「屏幕上像蒙了一层砂」的主因。
uniform float paper_strength = 0.0;
uniform float paper_scale = 1.0;
// 低频纸纤维/水渍强度，用来打破大块纯色。
// 2026-12-12：归零。它和历史 dither 叠在一起才构成满屏细颗粒；要留纸感请单独调回 0.02 左右。
uniform float fiber_strength = 0.0;
// 对比与饱和度。规格目标：地面 S 0.32~0.50，当前偏艳，先降到 0.90 左右。
uniform float contrast = 1.03;
uniform float saturation = 0.90;
// 只把绿色系往黄绿推，不动天空/树干/角色肤色。
// 当前草地 H≈75°，基准 H≈61°，-0.025（约 -9°）先落回 66° 附近。
uniform float green_hue_shift = -0.025;
// >1 提亮中间调。当前地面 V 0.54，目标 0.55~0.85，先轻抬。
uniform float gamma = 1.10;
// 冷暖分离：阴影偏橄榄，高光偏暖纸色。
uniform vec3 shadow_tint = vec3(0.95, 1.01, 0.91);
uniform vec3 highlight_tint = vec3(1.05, 1.02, 0.97);
uniform float vignette = 0.03;

vec3 rgb2hsv(vec3 c) {
	vec4 K = vec4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
	vec4 p = mix(vec4(c.bg, K.wz), vec4(c.gb, K.xy), step(c.b, c.g));
	vec4 q = mix(vec4(p.xyw, c.r), vec4(c.r, p.yzx), step(p.x, c.r));
	float d = q.x - min(q.w, q.y);
	float e = 1.0e-10;
	return vec3(abs(q.z + (q.w - q.y) / (6.0 * d + e)), d / (q.x + e), q.x);
}

vec3 hsv2rgb(vec3 c) {
	vec3 p = abs(fract(c.xxx + vec3(0.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0);
	return c.z * mix(vec3(1.0), clamp(p - 1.0, 0.0, 1.0), c.y);
}

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash12(i);
	float b = hash12(i + vec2(1.0, 0.0));
	float c = hash12(i + vec2(0.0, 1.0));
	float d = hash12(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		v += a * vnoise(p);
		p = p * 2.03 + vec2(17.1, 9.7);
		a *= 0.5;
	}
	return v;
}

void fragment() {
	vec3 c = texture(screen_tex, SCREEN_UV).rgb;

	// 1) 饱和度
	float l = dot(c, vec3(0.2126, 0.7152, 0.0722));
	c = mix(vec3(l), c, saturation);

	// 2) 对比（围绕中灰）
	c = (c - 0.5) * contrast + 0.5;

	// 3) 冷暖分离：阴影收进橄榄，高光留暖纸色
	float lum = clamp(dot(c, vec3(0.2126, 0.7152, 0.0722)), 0.0, 1.0);
	c *= mix(shadow_tint, highlight_tint, smoothstep(0.10, 0.90, lum));

	// 4) 中间调提亮
	c = pow(max(c, vec3(0.0)), vec3(1.0 / max(gamma, 0.01)));

	// 5) 绿色系色相校正 + 明度色阶：只量化 V，保色相和饱和度，避免 RGB 分道量化把颜色带偏
	vec3 hsv = rgb2hsv(clamp(c, 0.0, 1.0));
	if (hsv.x > 0.14 && hsv.x < 0.42 && hsv.y > 0.10) {
		hsv.x = fract(hsv.x + green_hue_shift);
	}
	float lv = max(levels, 2.0);
	vec2 px = SCREEN_UV / max(SCREEN_PIXEL_SIZE, vec2(1.0e-6));
	// 量化前抖动：把量化台阶打散，避免出现闭合等高线。
	// 抖动幅值与台阶高度同量级，台阶越细需要的抖动越小 —— 这就是 levels 抬到 64 后
	// dither 可以从 0.85 降到 0.20 的原因：色带靠「台阶细」解决，不靠「抖得狠」。
	float dth_n = hash12(floor(px * 0.5)) * 0.62 + hash12(floor(px * 0.25) + vec2(11.0, 7.0)) * 0.38;
	float dth = mix(0.5, dth_n, dither);
	hsv.z = floor(hsv.z * lv + dth) / lv;
	c = hsv2rgb(hsv);

	// 6) 纸面：细颗粒 + 低频纤维/水渍
	// 2026-12-12：两项默认强度为 0，代码保留以便需要纸感时调回。
	float fine = hash12(floor(px / max(paper_scale, 0.5)));
	float fiber = fbm(SCREEN_UV * vec2(26.0, 13.0) / max(paper_scale, 0.5));
	c += (fine - 0.5) * paper_strength;
	c += (fiber - 0.5) * fiber_strength;

	// 7) 极轻暗角，把视线收回中景
	vec2 d = SCREEN_UV - 0.5;
	c *= 1.0 - vignette * dot(d, d);

	COLOR = vec4(clamp(c, vec3(0.0), vec3(1.0)), 1.0);
}
