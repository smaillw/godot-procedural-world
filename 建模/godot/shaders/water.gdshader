shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_lambert, specular_schlick_ggx;

uniform vec3 shallow_color : source_color = vec3(0.190, 0.330, 0.345);
uniform vec3 deep_color : source_color = vec3(0.040, 0.110, 0.125);
uniform float wave_scale = 0.45;
uniform float wave_speed = 0.55;
uniform float wave_height : hint_range(0.0, 0.4) = 0.055;
uniform float normal_strength : hint_range(0.0, 2.0) = 0.12;
uniform float base_alpha : hint_range(0.0, 1.0) = 0.80;
// 2026-12-02：岸带/浅水新算法开关（验收 stage<2 时退回旧的固定水深泡沫）。
uniform float shore2_on = 1.0;
uniform float river_zc = -21.0;   // 河心基准 z（由 RIVER_Z0/RIVER_Z1 注入）
uniform float river_half = 5.6;   // 河半宽
uniform float mez_a = 9.5;        // 大摆彅
uniform float mez_b = 3.2;        // 小摆彅
uniform float mez_f1 = 0.0235;
uniform float mez_f2 = 0.0710;

varying vec3 wpos;
varying float vdepth;     // 该点水深（米，烘焙在顶点色 r 通道里）
varying float vshore_slope; // 岸坡 0–1（顶点色 g：坡度/55°）
varying float vshore_wet;   // 岸带湿度 0–1（顶点色 b）

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	float a = hash12(i);
	float b = hash12(i + vec2(1.0, 0.0));
	float c = hash12(i + vec2(0.0, 1.0));
	float d = hash12(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

void vertex() {
	wpos = VERTEX;
	vdepth = COLOR.r;
	vshore_slope = COLOR.g;
	vshore_wet = COLOR.b;
	float t = TIME * wave_speed;
	float w = sin(VERTEX.x * wave_scale + t * 1.8) * 0.6
		+ sin(VERTEX.z * wave_scale * 1.35 - t * 1.3) * 0.4
		+ sin((VERTEX.x + VERTEX.z) * wave_scale * 0.62 + t * 2.3) * 0.3;
	// 岸边波纹收小：浅水处不该有整幅起伏，否则水线会随波上下跳
	VERTEX.y += w * wave_height * smoothstep(0.0, 0.5, vdepth);
}

void fragment() {
	float t = TIME * wave_speed;
	float dx = cos(wpos.x * wave_scale + t * 1.8) * 0.6 * wave_scale
		+ cos((wpos.x + wpos.z) * wave_scale * 0.62 + t * 2.3) * 0.3 * wave_scale * 0.62;
	float dz = cos(wpos.z * wave_scale * 1.35 - t * 1.3) * 0.4 * wave_scale * 1.35
		+ cos((wpos.x + wpos.z) * wave_scale * 0.62 + t * 2.3) * 0.3 * wave_scale * 0.62;
	NORMAL = normalize(NORMAL + vec3(-dx, 0.0, -dz) * normal_strength * 1.4);
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
	// 深浅、岸边白沫全部按【水深】算。
	// 旧做法按「离河心线的距离」推岸边，等于把白沫画在了河道正中间，
	// 再乘一个 sin(x*2.6) 就成了水面上那条等距白色虚线；而且远离河流的
	// 湖面一律被当成「最深处」处理，颜色和泡沫都不对。
	float dmix = clamp(vdepth / 1.10, 0.0, 1.0);
	// 水面流纹：沿 -x 缓慢漂移的两层噪声。
	// 旧写法是 sin(wpos.x * 0.55) 这类「只随 x 变」的正弦 → 在等距俯视下就是
	// 一排平行直条纹（画面里那些长条）。噪声没有方向性，看着才像水面。
	float drift = TIME * 0.18;
	float fl1 = vnoise(vec2(wpos.x * 0.55 + drift, wpos.z * 0.85));
	float fl2 = vnoise(vec2(wpos.x * 1.35 + drift * 1.7, wpos.z * 2.10 + 5.3));
	float flow = (fl1 - 0.5) * 0.8 + (fl2 - 0.5) * 0.45;
	// 泡沫只出现在浅水带，形状由两层噪声决定（不再是等宽条纹）。
	// 2026-12-02：泡沫带宽度改由「岸坡 + 湿度 + 水深」决定，目标水平宽 0.4–0.6 m：
	// 水深 = 水平宽 × 坡度，陡岸同样的水平宽度对应更深的水，缓岸则更浅。
	float slope_eff = clamp(vshore_slope, 0.10, 1.0);
	float foam_w = mix(0.40, 0.62, clamp(vshore_wet, 0.0, 1.0)) * slope_eff;
	float shore;
	if (shore2_on > 0.5) {
		shore = 1.0 - smoothstep(foam_w * 0.30, foam_w * 1.55, vdepth);
	} else {
		shore = 1.0 - smoothstep(0.020, 0.85, vdepth);
	}
	float foam_n = vnoise(vec2(wpos.x * 0.85 - TIME * 0.22, wpos.z * 1.9));
	foam_n = foam_n * 0.62 + vnoise(vec2(wpos.x * 2.3, wpos.z * 3.1 - TIME * 0.35)) * 0.38;
	float foam = smoothstep(0.16, 0.78, shore) * smoothstep(0.30, 0.70, foam_n);
	vec3 alb = mix(shallow_color, deep_color, dmix * 0.7);
	// 浅水提亮：近岸最多 +18%，湿度越高越亮；深水不变。
	if (shore2_on > 0.5) {
		alb *= 1.0 + 0.18 * (1.0 - dmix) * mix(0.65, 1.0, clamp(vshore_wet, 0.0, 1.0));
	}
	alb += vec3(0.10, 0.11, 0.09) * flow * dmix;
	// 2026-11-08 配色统一：泡沫原来是 vec3(0.62,0.66,0.60)*0.55，等比接近白且
	// 叠加 glow（阈值 1.08）后在远景读成一块过曝白斑。压到 0.54 灰、权重 0.42。
	alb = mix(alb, vec3(0.58, 0.60, 0.56), clamp(foam, 0.0, 1.0) * 0.52);
	ALBEDO = alb;
	// 浅水更透：水陆交界不再是「一条硬边 + 一整块 alpha 0.8 的板子」，
	// 而是渐变到透明，岸线在像素级融进河床（这也是水面锯齿的最后一道保险）。
	ALPHA = clamp(base_alpha * mix(0.30, 1.0, dmix) + fres * 0.16, 0.0, 1.0);
	// 2026-11-08 配色统一：原 ROUGHNESS mix(0.22,0.10) + SPECULAR 0.65 等于镜面，
	// 太阳直射时在远景水面糊成一块白斑（再被 glow 放大）。抬高粗糙度、压低高光权重，
	// 保留菲涅尔的方向感但不出现镜面爆点。
	ROUGHNESS = mix(0.40, 0.26, fres);
	SPECULAR = 0.18;
}
