// 卡通角色专用着色（cartoon_survivor，2026-12-01 第二版）
// 目标：保留去饱和平色和 DS 纸片色阶，但让角色吃世界的主光/环境光，
// 不再像一张贴在实机里的平涂贴纸。
//
// 做法：不再 unshaded，而是在 light() 里把 N·L 压成 3 阶 ramp，
// 乘世界 DirectionalLight 的颜色/能量与 ATTENUATION（含阴影），
// 环境光由 WorldEnvironment 正常叠加；再给一点自发光保证背光面不脏黑。
shader_type spatial;
render_mode diffuse_toon, specular_disabled, cull_disabled, depth_draw_opaque, shadows_disabled;

uniform vec4 tint_color : source_color = vec4(0.74, 0.57, 0.43, 1.0);
// 背光面保底（很小，只防死黑；主要形体仍由主光决定）
uniform float ambient_floor : hint_range(0.0, 0.3) = 0.06;
// 3 阶卡通 ramp：阴影 / 中间调 / 受光
uniform float band_shadow : hint_range(0.0, 1.0) = 0.52;
uniform float band_mid : hint_range(0.0, 1.0) = 0.78;
uniform float light_gain : hint_range(0.0, 2.0) = 1.0;

// ---- 饥荒式平涂 + 排线（2026-12-06，与 creature_body.gdshader 同一套参数）----
// cel = 1：明暗在片元里按「假想主光」画成硬边色阶 + 暗部排线，light() 只带主光颜色/阴影。
// cel = 0：回到改前的 3 阶 N·L ramp。
uniform float cel = 1.0;
uniform vec3 key_dir = vec3(-0.58, 0.60, 0.25);
uniform float key_bias = 0.13;
uniform float shade_tone = 0.70;
uniform float deep_tone = 0.52;
// 主角的排线比生物收一档：脸上挂太重的线会读成「胡子茬」，头发/衣服上则是加分项。
uniform float hatch_amt = 0.26;
uniform float hatch_scale = 62.0;
uniform float flat_gain = 0.78;
// 主角的配色本来就是去饱和大地色，这两项缺省不再二次处理（生物那边才开）
uniform float desat = 0.0;
uniform vec3 dirt = vec3(1.0);

varying vec3 v_mpos;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash12(i);
	float b = hash12(i + vec2(1.0, 0.0));
	float c = hash12(i + vec2(0.0, 1.0));
	float d = hash12(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

void vertex() {
	// 排线锚在模型空间：线跟着部件走，不随镜头游动
	v_mpos = VERTEX;
}

void fragment() {
	vec3 alb = tint_color.rgb;
	float lum = dot(alb, vec3(0.2126, 0.7152, 0.0722));
	alb = mix(vec3(lum), alb, clamp(1.0 - desat, 0.0, 1.0)) * dirt;
	if (cel > 0.5) {
		vec3 nv = normalize(NORMAL);
		float kd = dot(nv, normalize(key_dir)) + key_bias;
		float lit = smoothstep(0.10, 0.16, kd);
		float deep = smoothstep(-0.45, -0.40, kd);
		float tone = mix(deep_tone, mix(shade_tone, 1.0, lit), deep);
		float hn = vnoise(v_mpos.xz * 9.0 + v_mpos.y * 4.0) - 0.5;
		float hf = dot(v_mpos, vec3(0.62, 0.70, 0.35)) * hatch_scale + hn * 1.6;
		float hw = fwidth(hf);
		float aa = clamp(hw, 0.04, 0.30);
		float hl = abs(fract(hf) - 0.5) * 2.0;
		float line1 = (1.0 - smoothstep(0.22 - aa, 0.22 + aa, hl)) * (1.0 - smoothstep(0.45, 0.95, hw));
		float hf2 = dot(v_mpos, vec3(-0.55, 0.68, 0.48)) * hatch_scale - hn * 1.6;
		float hw2 = fwidth(hf2);
		float aa2 = clamp(hw2, 0.04, 0.30);
		float hl2 = abs(fract(hf2) - 0.5) * 2.0;
		float line2 = (1.0 - smoothstep(0.22 - aa2, 0.22 + aa2, hl2)) * (1.0 - smoothstep(0.45, 0.95, hw2));
		alb *= tone;
		alb *= mix(1.0, 1.0 - hatch_amt, line1 * (1.0 - lit));
		alb *= mix(1.0, 1.0 - hatch_amt * 0.8, line2 * (1.0 - deep));
	}
	ALBEDO = alb;
	ROUGHNESS = 1.0;
	METALLIC = 0.0;
	EMISSION = alb * ambient_floor;
}

void light() {
	float ndl = dot(normalize(NORMAL), normalize(LIGHT));
	// wrap：背光面也留一点过渡，避免硬剪影；正面仍按卡通阶走
	float w = clamp(ndl * 0.5 + 0.5, 0.0, 1.0);
	float b0 = smoothstep(0.46, 0.54, w);
	float b1 = smoothstep(0.70, 0.78, w);
	float ramp = band_shadow
			+ (band_mid - band_shadow) * b0
			+ (1.0 - band_mid) * b1;
	float k = mix(ramp, flat_gain, clamp(cel, 0.0, 1.0));
	DIFFUSE_LIGHT += k * LIGHT_COLOR * ATTENUATION * light_gain / PI;
}
