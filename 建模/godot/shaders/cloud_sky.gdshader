// 天空盒：渐变天幕 + FBM 云层 + 程序化星空（引擎内自绘，零外部素材依赖）。
// 相比原先用图元球堆的云：云铺满整个天幕（不再稀疏、不再只在几处成团）、
// 边缘柔和、随太阳方位自动染暖、夜里随环境压暗，且无透明面片排序问题。
// 噪声用「五次平滑值噪声 + 每层八度旋转 + 域扭曲」，避免出现噪声格点的直边（碎玻璃感）。
// 云与星的动画时间由 day_night.gd 以 cloud_time 累加写入（不依赖 TIME，保证一定在动）。
shader_type sky;

uniform vec3 sky_top_color : source_color = vec3(0.30, 0.52, 0.90);
uniform vec3 sky_horizon_color : source_color = vec3(0.76, 0.85, 0.96);
uniform float sky_curve : hint_range(0.05, 2.0) = 0.42;

uniform vec3 cloud_color : source_color = vec3(0.98, 0.98, 1.00);
uniform vec3 cloud_shadow_color : source_color = vec3(0.68, 0.72, 0.80);
uniform float cloud_coverage : hint_range(0.0, 1.0) = 0.52;
uniform float cloud_softness : hint_range(0.02, 0.6) = 0.12;
uniform float cloud_scale : hint_range(0.2, 6.0) = 1.70;
uniform float cloud_drift : hint_range(0.0, 0.6) = 0.070;   // 每秒漂移（云平面坐标单位）
// 域扭曲强度（C 项，2026-12-12）：0 = 退回圆角多边形云形；建议 0.45–0.60，>0.8 边缘出现撕扯。
uniform float cloud_warp : hint_range(0.0, 1.2) = 0.55;
// 自阴影增益：lit = (f - f_sun) * gain + 0.5。
// 2026-12-12 定稿：平面投影下 f 的差值只有 ±0.03 量级，gain 3.0 时 lit 只摆 ±0.09，
// 云内明暗读不出来；默认提到 6.0（实测约 ±0.18，配合内阴影刚好）。
uniform float cloud_lit_gain : hint_range(0.0, 24.0) = 6.0;
// 自阴影采样偏移（噪声域单位）：0.22 约 1/5 格，配合 gain 6.0 使用。
uniform float cloud_lit_offset : hint_range(0.0, 2.0) = 0.22;
// 已废弃（保留字段避免 world.tscn 写值时报未知 uniform）：全身自阴影，定稿改用内阴影。
uniform float cloud_lit_body : hint_range(0.0, 1.0) = 0.0;
// 太阳方向（指向太阳的单位向量，由 day_night.gd 每帧写入）。
// 2026-12-12 关键发现：Sun 节点的 sky_mode = LIGHT_ONLY，引擎**不会**把 LIGHT0_* 传给 sky shader
// —— LIGHT0_DIRECTION / COLOR / ENERGY 在这里全是 0。所以旧代码里的 `normalize(LIGHT0_DIRECTION)`
// 得到的是零向量：太阳圆盘（sun_glow）、云的太阳染暖、以及 B 项自阴影的偏移全部是死代码。
// 实测：sun_glow 0 与 4 出图逐像素相同；cloud_lit_gain 0/3/16 出图逐像素相同。
// 改用显式 uniform 后方向才有值；圆盘/染暖仍乘 LIGHT0_COLOR*LIGHT0_ENERGY（=0），保持原样不改动观感。
uniform vec3 cloud_sun_dir = vec3(0.0, 1.0, 0.0);
uniform float cloud_time : hint_range(0.0, 100000.0) = 0.0;  // 由 day_night.gd 累加
// 调试：1 = 直接把云场 f 画成灰度（用于标定阈值），0 = 正常渲染。
uniform float dbg_cloud_f : hint_range(0.0, 1.0) = 0.0;
uniform float sun_glow : hint_range(0.0, 4.0) = 1.10;
// 2026-12-12：云改为两层各自成场、各自过阈值再依次压进天幕（原来的 cloud_layers 旧双层门控已删除）。
// 两层都只用 2 阶八度：第 3/4 阶在原版里仅占 0.11/0.05 权重，却把最高频推到
// 37 格/天幕，在纸面风格里除了「一层碎斑」读不出任何形体，已整体删掉。
// 层 1 频率 1.9×（偏灰、定大团块）、层 2 频率 3.1×（更白、阈值 +0.04，只在最厚处出现）。
// 远山剪影（2026-12-02）：3 层低仰角山脊，远浅近深，形成 2–3 级明度阶跃。
uniform float mountain_amount : hint_range(0.0, 1.0) = 1.0;
// 地平线以下的填充色（2026-12-04）：远景环只铺到 FAR_HALF（480 m），从高处看
// 环外缘到地平线之间会露出一条「地平线亮色 + 太阳辉光」的亮带。填成远景雾色，
// 与远景地面的雾色接上；平地视角下这块被地形挡住，看不到变化。
uniform vec3 ground_haze_color : source_color = vec3(0.630, 0.640, 0.610);

// 星空（仅夜间参与；由 day_night.gd 写入 night 程度）
uniform float star_amount : hint_range(0.0, 1.0) = 0.0;
uniform float star_density : hint_range(20.0, 300.0) = 95.0;
uniform float star_brightness : hint_range(0.0, 3.0) = 1.45;

float hash21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
}

float hash31(vec3 p) {
	return fract(sin(dot(p, vec3(127.1, 311.7, 74.7))) * 43758.5453123);
}

// 2026-12-08 缺陷 2 复诊：sin 哈希在大坐标下会「塌」成大片同值区，
// 值噪声于是退化成一块块直边平板（实测 dbg 单层噪声就是这种硬折面）。
// 云噪改用无 sin 的乘法哈希，格点值全域均匀、不随坐标增大而退化。
float hash33(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

// 值噪声：五次平滑插值（比 smoothstep 更平顺，格点痕迹更弱）
float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// 3D 值噪声（2026-12-08 缺陷 2 重写）：云改在**方向球面**上采 3D 噪声，
// 不再把方向投到无限高云平面。旧做法 cuv = d.xz/d.y 在地平线附近被拉伸几十倍，
// 噪声格在屏幕上压成 1~2 px 的硬边，读起来就是「碎块/贴片/锯齿」。
// 3D 噪声在球面上各向同性、无接缝、无透视拉伸，边缘天然是软的。
float vnoise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	float n000 = hash33(i + vec3(0.0, 0.0, 0.0));
	float n100 = hash33(i + vec3(1.0, 0.0, 0.0));
	float n010 = hash33(i + vec3(0.0, 1.0, 0.0));
	float n110 = hash33(i + vec3(1.0, 1.0, 0.0));
	float n001 = hash33(i + vec3(0.0, 0.0, 1.0));
	float n101 = hash33(i + vec3(1.0, 0.0, 1.0));
	float n011 = hash33(i + vec3(0.0, 1.0, 1.0));
	float n111 = hash33(i + vec3(1.0, 1.0, 1.0));
	return mix(mix(mix(n000, n100, u.x), mix(n010, n110, u.x), u.y),
		mix(mix(n001, n101, u.x), mix(n011, n111, u.x), u.y), u.z);
}

// 2 阶 3D 值噪声 FBM：只留「大团 + 卷边」两级八度。
// 原 4 阶版的 3/4 阶权重只有 0.11/0.05，却把最高频推到 37 格/天幕——
// 在纸面风格里那部分只读成一层碎斑，故整体删除。
float fbm3_low(vec3 p) {
	float a = vnoise3(p);
	float b = vnoise3(p * 2.03 + vec3(11.7, 5.3, 7.1));
	return a * 0.68 + b * 0.32;
}

// 星点：方向落在三维格子里，格心放星、按距离衰减（球面分布均匀，无极点堆积）；
// 只有 3.5% 的格子有星并带随机星等，配合缓慢明暗做出「眨眼」
float starfield(vec3 dir) {
	vec3 p = dir * star_density;
	vec3 cell = floor(p);
	vec3 f = fract(p) - 0.5;
	float h = hash31(cell);
	if (h < 0.965) {
		return 0.0;
	}
	float mag = 0.35 + 0.65 * hash31(cell + 17.3);
	float twinkle = 0.78 + 0.22 * sin(cloud_time * 2.7 + h * 300.0);
	return smoothstep(0.34, 0.02, length(f)) * mag * twinkle;
}

// 远山山脊：沿方位角在单位圆上采样（天然接缝），三层不同频率/基高。
float mountain_ridge(vec2 mdir, float freq, float seed, float base) {
	float n = vnoise(mdir * freq + vec2(seed, seed * 1.7)) * 0.62
		+ vnoise(mdir * freq * 2.45 + vec2(seed * 2.3, seed)) * 0.27
		+ vnoise(mdir * freq * 5.10 + vec2(seed, seed * 3.1)) * 0.11;
	return base + n * 0.055;
}

void sky() {
	vec3 d = normalize(EYEDIR);
	float up = clamp(d.y, 0.0, 1.0);
	vec3 col = mix(sky_horizon_color, sky_top_color, pow(up, sky_curve));

	// 太阳方向走显式 uniform：Sun 的 sky_mode=LIGHT_ONLY，LIGHT0_DIRECTION 在 sky shader 里恒为 0。
	vec3 sun_dir = normalize(cloud_sun_dir);
	float sd = max(dot(d, sun_dir), 0.0);
	// 太阳/月亮本体的柔光：贴地时染出一条暖光带
	col += LIGHT0_COLOR * LIGHT0_ENERGY * sun_glow * (pow(sd, 300.0) * 1.3 + pow(sd, 16.0) * 0.07);

	// 星空：只在天黑后出现（star_amount=0 时完全不参与），随后被云层遮挡
	if (star_amount > 0.001) {
		float sw = smoothstep(-0.02, 0.18, d.y);
		col += vec3(0.90, 0.94, 1.00) * starfield(d) * star_brightness * star_amount * sw;
	}


	// 云层：两层，各自成场、各自过阈值，再依次压进天幕（不是混成一个 f）。
	// 只有「先画一层、再往上盖一层」才会读成两层云；两个场加权平均成一个 f，
	// 无论权重怎么调，视觉上都只是一片形状更复杂的云。
	//
	// ---- 云：单轮廓 + 三段明暗（2026-12-12 清晰化重写）----
	// 旧结构的两个毛病：
	//   ① 两层各自成场、各自 mix 进天幕 → 两条独立轮廓互穿，白片浮在灰雾上；
	//   ② soft 兜底 0.12 → 过渡带跨 0.24 的噪声值，占满整片云的外围，边缘全是半透明灰雾。
	// 现结构：一个场同时决定「哪里是云」和「有多厚」，只 mix 一次 → 一条边；
	// 明暗靠「边缘内侧内阴影 + 太阳方位差分」，云心永远纯白。
	// ---- 云层平面投影（2026-12-12 第四轮：方向球面 → 高度层平面）----
	// 球面采样的问题：云块各向同性、近远同大，地平线附近不压扁 —— 读起来是一堆
	// 悬在空中的棉花糖，不是天。改成把视线和 y=CLOUD_H 的平面求交，再把落点投影到
	// 水面上采噪声：远处自动压扁、变密（透视），云块尺度随距离递变。
	float CLOUD_H = 320.0;
	float dyv = max(d.y, 0.022);                 // 地平线以下不参与（fade 会盖掉）
	float tdist = min((CLOUD_H - 18.0) / dyv, 15000.0);
	vec2 cpl = d.xz * tdist;                      // 云层平面上的落点（米）
	// 米 → 噪声单位：0.0042*cloud_scale 让头顶一个云块约 70 m。
	vec3 q = vec3(cpl.x, 0.0, cpl.y) * (0.0042 * cloud_scale);
	vec3 drift = vec3(cloud_time * cloud_drift, 0.0, cloud_time * cloud_drift * 0.34);
	q += drift;

	// C 域扭曲：2 阶值噪声的等值线天然是「圆角多边形」。采样前把坐标按低频场揉皱，
	// 只改形状、不加高频。振幅 0.55*cloud_warp ≈ 0.3 个云块，扭曲梯度 <1 不会自交。
	vec3 warp = vec3(vnoise3(q * 0.55 + 3.1), vnoise3(q * 0.55 + 7.7), vnoise3(q * 0.55 + 11.3)) - 0.5;
	vec3 wq = q + warp * cloud_warp * 0.55;

	// 主轮廓场（低频）：决定云的边界与主体厚度。
	float f1 = fbm3_low(wq);
	// 次级场（2.0×）：权重只 0.14，另有一份用来「揉边缘」（见 thr_mod）。
	float f2 = fbm3_low(wq * 2.0 + vec3(5.2, 3.1, 7.7));
	float f = f1 * 0.86 + f2 * 0.14;

	// 云体光照：沿太阳方位偏一小步再采一次，f > f_sun = 朝太阳那侧云更薄 = 这一面迎光。
	// （梯度法线做过一版，边缘会出硬锯齿 + 极点黑斑，已放弃；这条差分虽然弱，但没有伪影。）
	vec3 sd_xz = normalize(vec3(sun_dir.x, 0.0001, sun_dir.z));
	float f_sun = fbm3_low(wq + sd_xz * cloud_lit_offset * 0.8);
	float lit = clamp((f - f_sun) * cloud_lit_gain + 0.5, 0.0, 1.0);

	// 阈值：cloud_coverage 由外部给（world.tscn / day_night.gd），这里只做轻微下移让
	// 「核心云」占比对上旧口径的观感量，不改外部任何值。
	float thr = 1.0 - cloud_coverage - 0.06;
	// 软边：只由这一次 smoothstep 的宽度决定。0.006 在 1080p 上约 14 px 过渡（实测），
	// 已经是一条「清楚但不锯齿」的边；再宽就回到灰晕。外部 cloud_softness 只作旋钮。
	float soft = max(cloud_softness * 0.05, 0.006);

	// 边缘细节（2026-12-12）：轮廓用主场 f1 定，次场 f2 只去「揉」阈值本身 ——
	// 边界因此带上一层细碎起伏（绒边），云体内部不受影响，也不会退回第 3 阶那种碎斑。
	float thr_mod = thr + (f2 - 0.5) * 0.075;

	// 轮廓：这是唯一一条边，也只过一次 smoothstep。
	// 2026-12-12 修正：之前这里还叠了 smoothstep(0,1,den) 和 den²(3-2den) 两道「锐化」，
	// 实际效果相反 —— 三次平滑等于一个强低通，把 soft 已经收窄的边重新摊成 40 px 的灰晕。
	float den = smoothstep(thr_mod - soft, thr_mod + soft, f1);
	// 归一化深度 u：云边 0 → 云心 1。
	// 2026-12-12 标定（probe_cloud_fdist）：fbm3_low 2 阶的实际值域不是 [0,1] 均匀分布，
	// 而是压在 0.72–1.00（linear），p50≈0.81。之前 t1/t2 用 thr 的绝对偏移去切，
	// 一圈就顶到天花板 → 整朵云一片纯白。改成按 u 分级，层次才能铺满整个云体。
	float u = clamp((f - thr) / max(1.0 - thr, 0.001), 0.0, 1.0);

	// 云体明暗：主体纯白，背光侧压一档浅灰。
	// 2026-12-12 第二轮：不再用 f 的绝对值分三档（fbm 值域压在 0.72–1.0，怎么切都是同心环
	// 和一片白），改用「沿太阳方向偏移采样的差分」做方向性明暗 —— 迎光面纯白、背光面浅灰，
	// 这是一朵云读起来有体积的最省成本做法，而且不会在云里留下等高线。
	// 暗部：取天空亮度脱色后压到 0.90。脱色是为了不带出蓝天味（否则暗部读成「云上有个洞」），
	// 压到 0.90 是为了暗部真的暗于天空 —— 只比天亮一点点的话，屏幕动态范围被压在 0.93–0.99，
	// 整朵云就是一张白纸。
	vec3 sky_lum = vec3(dot(col, vec3(0.299, 0.587, 0.114)));
	vec3 c_dim = sky_lum * 0.90;
	// 内阴影（2026-12-12 定稿）：越靠边、越背光 → 越灰；云心永远是纯白。
	// 之前把整片云按 lit 分块明暗，暗部会随云漂移变成一块「污渍」；内阴影只在
	// 边缘内侧压暗，读起来是云的厚度，不会脏。
	float shade = (1.0 - smoothstep(0.02, 0.62, u)) * (1.0 - smoothstep(0.22, 0.78, lit));
	vec3 cc = mix(cloud_color, c_dim, shade * 0.60);
	// 边缘不再单独回落一档浅色（v8 实测那会在云外圈出一层灰描边，正是「不干净」的来源）。
	// 最厚处再往纯白推一点（幅度只 0.35，不会在云里留下等高线）。
	cc = mix(cc, cloud_color, smoothstep(0.55, 0.95, u) * 0.35);

	// 地平线附近淡出（云海下缘不硬切）。平面投影下低仰角的云被压成密集条带，
	// fade 收得太狠会把平视视角的云全切掉（v7 实测 up60 0.210 / horiz 0.079），
	// 所以下限放到 -0.004、上限 0.055。
	float fade = smoothstep(-0.004, 0.14, d.y);
	// 距离雾化（2026-12-12）：平面投影把远处云压成一条密不透风的云海，
	// 和地面雾色之间出现一条硬边。按云层落点的距离把云淡进天空 —— 远处只剩一层薄雾，
	// 这也是真实大气的做法（远处云被散射洗成天色）。
	float haze = 1.0 / (1.0 + tdist * 0.00040);
	col = mix(col, cc, clamp(den * fade * haze, 0.0, 1.0));

	// 太阳染暖项已删除（2026-12-12）：sky shader 里 LIGHT0_ENERGY 恒为 0（Sun.sky_mode=LIGHT_ONLY），
	// 这行以前从未生效。

	// 远山剪影：画在云层之后（山在云前），三层山脊在低仰角形成
	// 远浅/中/近深的明度阶跃，不再是「天直接贴到地形」。
	if (mountain_amount > 0.001 && d.y > -0.01) {
		vec2 mdir = normalize(d.xz + vec2(0.0001, 0.0));
		float h2 = mountain_ridge(mdir, 2.2, 13.0, 0.150);
		float h1 = mountain_ridge(mdir, 3.1, 41.0, 0.105);
		float h0 = mountain_ridge(mdir, 4.4, 77.0, 0.062);
		float vis = smoothstep(-0.004, 0.007, d.y);
		float m2 = (1.0 - smoothstep(h2 - 0.002, h2 + 0.003, d.y)) * vis;
		float m1 = (1.0 - smoothstep(h1 - 0.002, h1 + 0.003, d.y)) * vis;
		float m0 = (1.0 - smoothstep(h0 - 0.002, h0 + 0.003, d.y)) * vis;
		col = mix(col, vec3(0.500, 0.560, 0.545), m2 * 1.00 * mountain_amount);
		col = mix(col, vec3(0.360, 0.425, 0.410), m1 * 1.00 * mountain_amount);
		col = mix(col, vec3(0.240, 0.300, 0.290), m0 * 1.00 * mountain_amount);
	}

	// 地平线以下填远景雾色（见 ground_haze_color 注释）：-0.02（约 1.1°）以下完全接管，
	// 远山从雾里长出来，不再在环外缘露出一条亮带。
	// 只在可见背景里填：环境光/反射用的立方体贴图通道保持原样，否则整场会跟着变暗。
	if (!AT_CUBEMAP_PASS && !AT_HALF_RES_PASS && !AT_QUARTER_RES_PASS) {
		col = mix(col, ground_haze_color, smoothstep(0.0, -0.02, d.y));
	}

	COLOR = mix(col, vec3(f), dbg_cloud_f);
}
