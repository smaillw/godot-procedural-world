// 版画 / 木刻风：三阶色块 + 纸纹 + 中间调斜排线，颜色向墨色收敛。
// 与 character_body.gdshader 共用 tint_color / albedo_tex / use_tex / alpha_cut。
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque;

uniform vec4 tint_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform sampler2D albedo_tex : source_color, filter_nearest, repeat_disable;
uniform float use_tex = 0.0;
uniform float alpha_cut = 0.5;

uniform vec3 ink_color : source_color = vec3(0.105, 0.082, 0.070);
uniform vec3 paper_color : source_color = vec3(0.905, 0.870, 0.800);
// 排线强度 / 排线间距（屏幕像素）
uniform float hatch_amt = 0.16;
uniform float hatch_px = 4.0;

varying vec3 v_wn;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void vertex() {
	v_wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec4 tex = texture(albedo_tex, UV);
	if (use_tex > 0.5 && tex.a < alpha_cut) {
		discard;
	}
	vec3 base = mix(tint_color.rgb, tex.rgb * tint_color.rgb, step(0.5, use_tex));

	vec3 n = normalize(v_wn);
	float ndl = dot(n, normalize(vec3(0.34, 0.70, 0.62)));
	// 只有两档明暗（亮 / 暗），阶跃硬切 —— 版画不承认渐变
	float shade = ndl > 0.04 ? 1.0 : 0.58;
	// 图集采样是线性色，亮度判定要换回显示空间，否则深色皮肤全被当成「墨」
	vec3 disp = pow(base, vec3(1.0 / 2.2));
	float lum = dot(disp, vec3(0.299, 0.587, 0.114)) * shade;

	// 三阶：墨 / 暖中间调 / 亮
	vec3 col = ink_color;
	col = mix(col, base * 0.62 + paper_color * 0.38, step(0.33, lum));
	col = mix(col, base * 0.92 + paper_color * 0.08, step(0.60, lum));

	// 纸纹：屏幕 2 px 颗粒，正负 6%
	float grain = hash21(floor(FRAGCOORD.xy * 0.5));
	col *= mix(0.94, 1.05, grain);

	// 排线：只落在中间调（0.33 ~ 0.60），45° 斜线，每 hatch_px 一条
	if (lum > 0.33 && lum < 0.60) {
		float s = fract((FRAGCOORD.x + FRAGCOORD.y) / hatch_px);
		float line = step(0.62, s);
		col *= 1.0 - hatch_amt * line;
	}

	ALBEDO = col;
}
