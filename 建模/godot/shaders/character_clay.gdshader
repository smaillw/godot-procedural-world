// 圆角黏土风：不用光照贴图，自己算柔和三阶光 + 边缘透光 + 手捏颗粒。
// 与 character_body.gdshader 共用 tint_color / albedo_tex / use_tex / alpha_cut 四个 uniform，
// 方便在运行时直接换 shader 而不丢参数。
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque;

uniform vec4 tint_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float use_tex = 0.0;
uniform float alpha_cut = 0.5;

// 主光方向（世界空间）——比 world 的太阳略偏左，让脸右侧有过渡
uniform vec3 key_dir = vec3(0.30, 0.72, 0.60);
// 手捏颗粒强度：0 = 光滑塑料，0.16 ≈ 陶土
uniform float grain_amt = 0.06;
// 边缘透光（clay 的次表面感）
uniform float rim_amt = 0.16;

varying vec3 v_wn;
varying vec3 v_wp;

float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

void vertex() {
	v_wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	// mip 0.9：把像素图块边缘糊开半级，读成「上了色的黏土」而不是像素贴纸
	vec4 tex = textureLod(albedo_tex, UV, 0.9);
	if (use_tex > 0.5 && tex.a < alpha_cut) {
		discard;
	}
	vec3 base = mix(tint_color.rgb, tex.rgb * tint_color.rgb, step(0.5, use_tex));

	vec3 n = normalize(v_wn);
	float ndl = dot(n, normalize(key_dir));
	// 两段 smoothstep 拼出软三阶：暗 / 中 / 亮，过渡带宽 0.28 rad 左右
	float hi = smoothstep(0.10, 0.42, ndl);
	float mi = smoothstep(-0.34, -0.02, ndl);
	float lit = mix(0.62, mix(0.84, 1.05, hi), mi);
	// 天光补：朝上的面再加一点，底面的暗部不至于死黑
	lit += 0.10 * clamp(n.y, 0.0, 1.0);

	// 边缘透光：视线与法线接近垂直的轮廓带
	vec3 nv = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	float rim = pow(1.0 - clamp(abs(dot(nv, normalize(VIEW))), 0.0, 1.0), 2.8);
	lit += rim * rim_amt;

	// 手捏颗粒：按世界坐标 5 mm 一格，只改亮度不改色相
	if (grain_amt > 0.0001) {
		float g = hash13(floor(v_wp * 200.0));
		base *= 1.0 + (g - 0.5) * grain_amt;
	}

	ALBEDO = base * lit;
}
