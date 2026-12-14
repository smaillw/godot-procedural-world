// 版画 / 木刻：限量色 + 排线做灰阶。三种模式共用一个 shader：
//   mode 0：双色平涂（纸白 + 赭石 + 墨）
//   mode 1：双色 + 排线（暗部交叉排线）
//   mode 2：黑白重排线（只有纸与墨，灰阶全靠线密度）
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque;

uniform vec4 tint_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float use_tex = 0.0;
uniform float alpha_cut = 0.42;

uniform int mode = 1;
uniform float hatch_amt = 0.22;
uniform float hatch_freq = 24.0;      // 每米多少根线（24 ≈ 4.2 cm 一道）
uniform float ink_grain = 0.03;
uniform float facet_shade = 0.0;
uniform float facet_strength = 1.0;
uniform float ink_solid = 0.0;   // 1 = 整片实墨，不做分面（内裤/布料专用，避免暗面变成赭色块）

// 显示空间的印版色（不要加 source_color，输出前统一 pow 转线性）
uniform vec3 c_ink = vec3(0.095, 0.078, 0.068);
uniform vec3 c_mid = vec3(0.780, 0.560, 0.360);
uniform vec3 c_brown = vec3(0.380, 0.260, 0.150);
uniform vec3 c_facet = vec3(0.520, 0.350, 0.220);
uniform vec3 c_paper = vec3(0.935, 0.905, 0.825);
// 裸体专用：四阶全是赭石系，不掉进墨里（否则胸/腿的暗面读成衣服）
uniform float skin_mode = 0.0;
uniform vec3 c_skin_hi = vec3(0.840, 0.640, 0.470);
uniform vec3 c_skin_mid = vec3(0.805, 0.595, 0.425);
uniform vec3 c_skin_sh = vec3(0.755, 0.545, 0.385);
uniform vec3 c_skin_deep = vec3(0.675, 0.475, 0.330);
// 白棉布四阶（不走赭石，保持素白的纸感；分面靠 tone 而不是亮度，避免整片糊成一块）
uniform float cloth_mode = 0.0;
uniform vec3 c_cloth_hi = vec3(0.952, 0.938, 0.906);
uniform vec3 c_cloth_mid = vec3(0.905, 0.888, 0.850);
uniform vec3 c_cloth_sh = vec3(0.845, 0.828, 0.788);
uniform vec3 c_cloth_deep = vec3(0.760, 0.744, 0.706);
// 头发：两阶近墨
uniform float hair_mode = 0.0;
uniform vec3 c_hair_hi = vec3(0.180, 0.152, 0.136);
uniform vec3 c_hair_sh = vec3(0.082, 0.070, 0.062);

varying vec3 v_wp;
varying vec3 v_wn;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void vertex() {
	v_wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec4 tex = texture(albedo_tex, UV);
	if (use_tex > 0.5 && tex.a < alpha_cut) {
		discard;
	}
	vec3 base = mix(tint_color.rgb, tex.rgb * tint_color.rgb, step(0.5, use_tex));
	vec3 disp = pow(base, vec3(1.0 / 2.2));
	float lum = dot(disp, vec3(0.299, 0.587, 0.114));

	// 背光面整体压半档：版画的「版」要有一块实暗，不靠光照明暗渐变
	float ndl = dot(normalize(v_wn), normalize(vec3(0.30, 0.62, 0.72)));
	float tone = 1.0;
	if (facet_shade > 0.5) {
		// 多边体：按面法线做三阶压暗，让每个棱面读出不同的「版」
		tone = ndl > 0.78 ? 1.0 : (ndl > 0.50 ? 0.86 : (ndl > 0.22 ? 0.62 : 0.36));
		tone = mix(1.0, tone, facet_strength);
		lum *= tone;
	}
	if (ndl < -0.18) {
		lum *= 0.88;
	}

	vec3 col;
	if (ink_solid > 0.5) {
		// 布料：整片实墨，分面明暗不参与选色（否则中间调会落进 c_facet 变成赭色补丁）
		col = c_ink;
	} else if (cloth_mode > 0.5) {
		// 白棉布四阶：按面朝向（tone）选阶。以 tint 为基色乘系数，
		// 这样上衣/裤子能用两档白，虽然同是白布也能靠色差分出上下装。
		float k = 1.0;
		if (tone < 0.955) k = 0.945;
		if (tone < 0.800) k = 0.885;
		if (tone < 0.660) k = 0.795;
		col = disp * k;
	} else if (hair_mode > 0.5) {
		col = c_hair_hi;
		if (tone < 0.900) col = c_hair_sh;
	} else if (mode == 2) {
		// 黑白：只有实墨（头发/兽皮最深处）和纸，中间调交给排线
		col = (lum < 0.330) ? c_ink : c_paper;
	} else {
		// 双色：赭石做肤色，墨做兽皮/头发
		col = c_paper;
		if (skin_mode > 0.5) {
			// 裸体四阶：高光/中间/暗面/最深，全是赭石，避免暗面读成衣料
			col = c_skin_hi;
			if (lum < 0.86) col = c_skin_mid;
			if (lum < 0.68) col = c_skin_sh;
			if (lum < 0.46) col = c_skin_deep;
		} else if (facet_shade > 0.5) {
			// 多边体专用四阶：多一档暗赭，棱面才不会直接掉进墨里变黑条
			if (lum < 0.330) col = c_ink;
			else if (lum < 0.520) col = c_facet;
			else if (lum < 0.760) col = c_mid;
		} else {
			if (lum < 0.740) col = c_mid;
			if (lum < 0.450) col = c_ink;
		}
	}

	if (mode >= 1) {
		// 只在背光面排线：亮面保持干净，暗面用线密度压下去（不是全身糊一层纹）
		float w = clamp((-0.06 - ndl) * 2.4, 0.0, 1.0);
		vec3 d1 = normalize(vec3(0.92, 1.0, 0.34));
		vec3 d2 = normalize(vec3(-0.92, 1.0, 0.34));
		float l1 = step(fract(dot(v_wp, d1) * hatch_freq), 0.34);
		float l2 = step(fract(dot(v_wp, d2) * hatch_freq), 0.34);
		float hatch = l1;
		if (ndl < -0.55) {
			hatch = max(l1, l2);
		}
		float amt = (mode == 2) ? 0.92 : hatch_amt;
		col = mix(col, c_ink, hatch * amt * w);
	}

	float g = hash21(floor(FRAGCOORD.xy * 0.5));
	col *= mix(1.0 - ink_grain, 1.0, g);

	ALBEDO = pow(col, vec3(2.2));
}






