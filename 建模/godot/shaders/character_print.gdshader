// 硬边卡通（cel）：三档明暗 + 侧上方主光 + 纸纹，保留原色相。
// 和「丝网印」的区别：不做 4 色限量，只用明暗把体积切成三块。
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque;

uniform vec4 tint_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float use_tex = 0.0;
uniform float alpha_cut = 0.42;
uniform float paper_grain = 0.03;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

varying vec3 v_wn;

void vertex() {
	v_wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec4 tex = texture(albedo_tex, UV);
	if (use_tex > 0.5 && tex.a < alpha_cut) {
		discard;
	}
	vec3 base = mix(tint_color.rgb, tex.rgb * tint_color.rgb, step(0.5, use_tex));
	vec3 disp = pow(base, vec3(1.0 / 2.2));

	// 主光从左上前方来：正面亮、右侧（画面左）落暗，3/4 视角能读到体积
	vec3 n = normalize(v_wn);
	float ndl = dot(n, normalize(vec3(-0.30, 0.62, 0.72)));
	vec3 col = disp;
	if (ndl < 0.32) {
		col = disp * vec3(0.80, 0.76, 0.78);
	}
	if (ndl < -0.16) {
		col = disp * vec3(0.58, 0.52, 0.56);
	}

	float g = hash21(floor(FRAGCOORD.xy * 0.5));
	col *= mix(1.0 - paper_grain, 1.0 + paper_grain, g);

	ALBEDO = pow(col, vec3(2.2));
}

