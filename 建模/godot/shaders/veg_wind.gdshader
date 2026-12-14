shader_type spatial;
render_mode cull_back, diffuse_lambert;

uniform vec4 base_tint = vec4(1.0);
uniform vec3 grade = vec3(1.0);
uniform float sway_amp = 0.032;
// 风摆频率（2026-12-07 降速，两轮）：1.1 Hz 时叶片每帧在屏幕上走 ~1.2 px（5 m 处），
// 逐帧把细叶的剪影推过同一像素 → 读成「一直抖/闪」而不是「被风吹」。0.34 Hz 后
// 每帧 ~0.22 px，剪影几乎不跨像素；摆感仍在（周期 3 s 的缓风），只丢掉高频抖。
uniform float sway_freq = 0.34;
uniform float plant_h = 0.5;
// 冠层高度（2026-12-02）：根部墨化 / 叶尖提亮用的归一化高度。必须按资产实际高度给，
// 不能沿用 plant_h（0.5）——草毯只有 0.26 m，用 0.5 归一会把叶尖提亮压到 2%，
// 等于白改。只影响配色，不参与风摆（风摆仍用 plant_h）。
uniform float canopy_h = 0.5;
// 风向 + 阵风（2026-12-02）：旧版只有 x 方向摆动、所有草丛同相位，风看起来是
// 「原地抖」而不是「扫过草地」。现在沿 wind_dir 推进一条行波（gust_len 米一个周期），
// 振幅再由一条更慢的正弦压出阵风；只用世界坐标与 TIME，不含相机距离项。
uniform vec2 wind_dir = vec2(0.94, 0.34);
uniform float gust_amp = 0.28;
uniform float gust_len = 24.0;
// 近景摆幅收敛（2026-12-07）：每帧屏幕位移 ∝ 摆幅 / 距离，所以越近的丛抖得越狠。
// near_ref 处给满幅，1 m 处压到 near_min。远景由 sway_fade 单独收到 0。
uniform float near_ref = 8.0;
uniform float near_min = 0.0;
// 诊断：低矮植被配色档（默认 no-op，只给验收出图用，不参与生产）
uniform float dbg_lum = 1.0;    // 反照率线性倍率
uniform float dbg_sat = -1.0;   // sRGB 口径饱和度上限（<0 = 不动），按 luma 去饱和、色相不变
// 草的生产配色档（2026-11-10 D 项）：只挂到 qt_grass 族上，其它植被保持 1.0 / -1.0（no-op）。
// 和 dbg_* 分开，是为了让诊断出图随时能覆盖，而生产档有独立开关（--grass-look=0）。
uniform float grass_lum = 1.0;
uniform float grass_sat = -1.0;
// T-009 V⑥：草叶反照率直接取「地面同族色板块色上移 1 档」的绝对色，
// 由逐实例 INSTANCE_CUSTOM.rgb 传入（线性）。abs_pal=1 时跳过季节色相/去饱和/
// 高光压缩/亮度系数——这些乘法正是「草比地面暗」的来源，不能再叠在色板色上。
uniform float abs_pal = 0.0;
// 地面实测平均反照率（线性，2026-12-04 标定：纯地面 p50 H86 S0.479 V0.549）。
// v_pal 取的是色板色，没过花纹层（偏黄）和 11 色吸附，所以草比地面更绿；
// 混合 pal_ref_mix 把它拉回地面色相 —— 「解决建模与地面割裂」的核心一条。
// **改地面色板后必须重新标定这里**，否则草会被旧色相拉偏（实测草丛变枯黄）。
uniform vec3 ground_ref = vec3(0.208, 0.262, 0.137);
uniform float pal_ref_mix = 0.0;
// 色板档的额外亮度倍率（默认 1.0 = 不改）：连续草毯砖用 0.86，让砖面比地面
// 略深一档，草簇的亮叶尖才会从砖面上「浮」出来。
uniform float pal_mul = 1.0;
// 连续草毯砖（2026-12-02 三轮）：砖面低频明暗 + 去塑料绿。
// 只注入 qt_lawn 的着色器；普通草簇的代码与之前逐字节一致（不付 varying 成本）。
uniform float lawn_var = 0.0;      // 低频明暗幅度（0 = 关）
uniform float lawn_desat = 1.0;    // 保饱和比例（0.865 ≈ 去饱和 13.5%）
// 草毯立叶的法线朝上混合（0 = 几何法线；1 = 完全朝上）。立叶法线偏侧时，
// 背光面在 Lambert 下会压成近黑「焦茬」，混向地面向上后只留一点点朝向差。
uniform float lawn_norm_up = 0.0;
// 同向细底纹（2026-12-02 五轮）：沿草叶主方向铺 18 cm 一组的平行细线，
// 补草茬之间的空档。世界坐标求值，跨砖连续；不增加任何三角/实例。
uniform float lawn_stripe = 0.0;
uniform vec2 lawn_dir = vec2(1.0, 0.0);
// 草叶描边（2026-12-02 七轮）：草簇网格把叶缘写进 COLOR.a（外缘 0 / 中缝 1），
// 片元按 alpha 把叶缘压暗，叶与地面、叶与叶之间就有清晰轮廓。
uniform float blade_edge = 0.0;
// 草叶细节层（2026-12-05）：三层低频细节，都只在叶片足够宽（屏幕上 ≥3 px）时出现，
// 用来把「一整块纯色」拆成叶片：逐叶明度抖动 / 中脉折痕 / 叶缘柔压暗。
// 不加纹理采样，保持低多边形平涂。
uniform float blade_rand = 0.0;        // 逐叶明度抖动幅度（顶点色 alpha 存 0.82~1.18）
uniform float blade_hue = 0.0;         // 逐叶冷暖偏移（与 blade_rand 共用顶点色 alpha）
uniform float blade_base = 0.0;        // 叶片下段压暗（根暗尖亮的第二层）
uniform float blade_midrib = 0.0;      // 叶中脉压暗强度
uniform float blade_soft_edge = 0.0;   // 叶缘柔压暗强度
// 草叶轮廓线（2026-12-04）：UV.x = 跨叶宽坐标（0 左缘 → 1 右缘）。用 fwidth 把
// 「到叶缘的距离」换算成屏幕像素，线宽恒定 = blade_ink_px 像素，不随叶片世界宽度变。
// 轮廓由着色器画，不靠建模（不烘反壳、不烘顶点色）。
// 0 = 关。规格：近景小件墨线 3 px 量级；草叶本身只有 2~4 px，线宽取 1.5 px
// （两侧合起来约 3 px）才不会把整根叶吞成墨条。
uniform float blade_ink_px = 0.0;
uniform float blade_ink_str = 1.0;
uniform vec3 blade_ink_col = vec3(0.0028, 0.0030, 0.0011);   // 规格唯一墨色：渲染 V 0.05~0.07 / H 55~65
// 线宽占叶宽的上限（UV 空间）：0.30 = 两条边线合计最多吃掉叶宽的 60%。
uniform float ink_cap = 0.30;
// 草的季节色 + 逐实例色相（2026-11-10 E 项）：
//   grass_hue = 1 时启用「色相锁」——把每片叶子的色相拉到一个季节基色，再按实例散开；
//   grass_dry = 1 表示干草资产（qt_grass_dry），只有它秋季才金黄；
//   season_f 由 DayNight → WorldGen.set_season_f() 推进（0 春 / 1 夏 / 2 秋 / 3 冬）。
// 关掉（--grass-color=0）时整段跳过，回到「干草常驻金色、无抖动」的旧观感。
uniform float grass_hue = 0.0;
uniform float grass_dry = 0.0;
// 逐株色相抖动：2026-12-02 用户口径 ±13° → ±5°，并且从「株」改到「丛」（3 m 格）。
uniform float hue_jit = 5.0;
uniform float clump_m = 3.0;    // 色相抖动的丛格边长（= _grass_cluster_m）
// 草叶法线统一对齐地面（2026-12-02）：1 = 所有叶片按「地面向上」着色，不再让
// 每片叶/每个折面的朝向参与光照。草毯铺开后叶片几乎平铺，逐面法线会把一丛草
// 拆成一堆明暗三角，在地面上读成杂乱线条；统一后整片只有一种受光，明暗只跟
// 太阳/环境光走。只挂在草族材质上，树/石/蕨不共用。
uniform float flat_normal = 0.0;
uniform float season_f = 1.0;
// T-009 V-C 块化着色：世界法线 → 两档常量色，几何不动（不看相机/屏幕）。
uniform float shade_lo = 0.70;
// 连续草毯砖（2026-12-02）：块化着色从「两档 step」切成「软过渡」。
// 草簇的两档是刻意的硬边风格；整片草砖用两档会是一整块死色（砖面坡度只有
// 几度，step 判据全落在 1.0 侧），看不出起伏。软过渡只挂在 qt_lawn 上。
uniform float shade_smooth = 0.0;
// 验收诊断：>0.5 时整株输出品红掩码（生产恒为 0）。
uniform float veg_id = 0.0;
// 高光端压缩（2026-11-09 色度审计第一批）：只压 sRGB 明度膝点以上的部分，
// 膝点以下完全不动；三通道同倍缩放，色相与饱和度严格不变。press=0 时整段跳过。
uniform float hl_knee = 0.55;   // 膝点（sRGB 明度 0..1）
uniform float hl_press = 0.0;   // 肩部压缩量（0 = 关闭；1 = 纯白端压掉 (1-knee)）
// 诊断：只给 K13 缝草材质用，把整簇染成品红，确认几何/覆盖（生产恒为 0）。
uniform float seam_dbg = 0.0;
// ---- 草根墨化（2026-11-12）：草与地面的接缝 ----
// 草是 3.8 万实例的 MultiMesh，给每根草加几何描边 = 几何翻倍，直接爆。
// 所以接缝靠「叶根按顶点高度压到墨色」做：根部 1，向上在 root_h 处收干净；
// root_hard 控过渡陡度（1 = 硬边，线感强；0 = 线性渐变）。
// T-009 V-C：距离淡出已删除 —— 墨化只由局部高度决定，远近同一套。
uniform float root_ink = 0.0;          // 0 = 关，1 = 满额（只挂 qt_grass 族）
uniform float root_h = 0.30;           // 墨化高度（占 plant_h 比例）
uniform float root_hard = 0.55;
uniform float root_mul = 0.40;         // 叶根目标亮度 = 草反照率 × 该值（色相不变）
// abs_pal 档的叶根目标 = 当地地面色 v_pal × 该值（2026-12-04）。
// <1 留一点暗读成软阴影；1.0 = 根部与地面完全同色。
uniform float root_ground = 0.90;
// 冠层梯度（2026-12-02）：法线统一后靠这两条给层次，不再靠逐面法线。
uniform float tip_lift = 0.0;          // 叶尖提亮比例（上 65% 线性渐入）
uniform float clump_lum = 0.0;         // 丛级明度抖动幅度（±clump_lum/2）

// 逐实例随机数（同一丛草的所有顶点相同），从顶点里算好传给片元。
varying float i_seed;
// 逐丛随机数（2026-12-02）：同一 3 m 格内的所有草实例共享，色相/明度/饱和度
// 抖动都从它派生 —— 丛内一致、丛间才散，不再一株一个色相。
varying float i_clump;
// 低矮贴地层标记（2026-12-02）：压扁实例（sy < 0.75 × sxz）由变换自动识别，
// 不需要额外的逐实例通道；低层关 tip_lift、根部墨化降档。
varying float v_low;
varying float vroot;      // 顶点高度比 0..1（0 = 叶根）
varying vec3 v_pal;       // 逐实例色板色（INSTANCE_CUSTOM.rgb；本版 fragment 不能直读）
__LAWN_DECL__

// 季节 → 色相基色（度）。干草与绿草各一条：只有干草在秋季变金黄。
float grass_season_hue(int i, float dryv) {
	// 2026-12-04：规格要求草地 H 58~66（黄绿）。原春夏锁在 88~96°（偏绿），
	// 与地面色板一起改到 62° 附近；秋冬原本就在区间内，只把春收一点保持季相递进。
	if (i == 0) return mix(74.0, 68.0, dryv);   // 春：略绿
	if (i == 1) return mix(66.0, 60.0, dryv);   // 夏：规格区间
	if (i == 2) return mix(60.0, 45.0, dryv);   // 秋：干草金黄
	return mix(58.0, 52.0, dryv);               // 冬：偏枯的黄绿
}

vec3 hsv2rgb(vec3 c) {
	vec3 p = abs(fract(c.xxx + vec3(1.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0);
	return c.z * mix(vec3(1.0), clamp(p - 1.0, 0.0, 1.0), c.y);
}

vec3 lin2srgb(vec3 c) {
	c = clamp(c, 0.0, 1.0);
	return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c));
}

vec3 srgb2lin(vec3 c) {
	c = clamp(c, 0.0, 1.0);
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}

__DETAIL_GLSL__
__DETAIL_DECL__

void vertex() {
	vec3 worg = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float ph = fract(sin(dot(worg.xz, vec2(12.9898, 78.233))) * 43758.5453) * 6.2831;
	// 逐实例随机数（风相位等仍需逐株差异）。
	i_seed = fract(ph * 0.1591549 + 0.37);
	// 逐丛随机数：按 3 m 世界格取一次，供颜色抖动使用（株级 → 丛级）。
	float cid = dot(floor(worg.xz / max(clump_m, 0.5) + 0.5), vec2(37.0, 17.0));
	i_clump = fract(sin(cid) * 43758.5453);
	// 压扁实例（y 缩放 < 0.75 × 水平缩放）= 低矮贴地层
	v_low = step(length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[0].xyz) * 0.75);
	// 风：沿 wind_dir 推进的行波 + 慢速阵风包络；w2 是垂直风向的细碎抖。
	vec2 wd = normalize(wind_dir);
	float travel = dot(worg.xz, wd) * (6.2831 / max(gust_len, 1.0));
	float t = TIME * sway_freq + ph + travel;
	float gust = 1.0 + gust_amp * sin(TIME * 0.27 - travel * 0.6);
	float w = (sin(t) * 0.8 + sin(t * 2.7 + ph) * 0.2) * gust;
	float w2 = sin(t * 0.73 + ph * 1.7) * gust;
	float k = clamp(VERTEX.y / max(plant_h, 0.05), 0.0, 1.0);
	// 根部墨化/叶尖提亮要的是「原始高度比」（不含下面 k*k 的摆动权重平方），
	// 且按资产实际高度归一（canopy_h），否则矮草毯的叶尖永远到不了 1。
	vroot = clamp(VERTEX.y / max(canopy_h, 0.02), 0.0, 1.0);
	v_pal = INSTANCE_CUSTOM.rgb;
__LAWN_VERT__
	// 草族：所有叶片法线统一为「地面向上」——叶片朝向不再参与光照，
	// 整片草毯只有一种受光面，明暗只跟太阳/环境光走（见 flat_normal 声明）。
	if (flat_normal > 0.5) {
		NORMAL = vec3(0.0, 1.0, 0.0);
	}
	// 草毯立叶：几何法线向「地面向上」混 60%，保留一点朝向差但不再烧成黑茬。
	if (lawn_norm_up > 0.001) {
		NORMAL = normalize(mix(NORMAL, vec3(0.0, 1.0, 0.0), lawn_norm_up));
	}
	k = k * k;
	__DETAIL_VERT__
	// 远处不摆（2026-12-06 用户反馈「远处一直闪」）：叶片/草卡在 30 m 外只有
	// 几个像素，逐帧风摆会被光栅化成闪烁噪点。10 m 内正常摆，42 m 外完全静止。
	vec3 camw = (INV_VIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float cam_dist = length(worg - camw);
	float sway_fade = 1.0 - smoothstep(10.0, 42.0, cam_dist);
	// 近景收敛（2026-12-07）：screen 位移 ∝ 摆幅/距离，脚边 2 m 的丛每帧要走
	// 好几个像素，细叶剪影互相推挤 → 「红色热像素」全落在这里。near_ref 内线性压到 near_min。
	float near_fade = clamp(cam_dist / near_ref, near_min, 1.0);
	float amp = sway_amp * k * sway_fade * near_fade;
	// 高频抖（w2）再降一档：它不产生整体摆感，只贡献逐帧细碎位移。
	VERTEX.x += (wd.x * w - wd.y * w2 * 0.12) * amp;
	VERTEX.z += (wd.y * w + wd.x * w2 * 0.12) * amp;
}

void fragment() {
	// 2026-12-03 十一轮：草簇改双面后，引擎会把背面法线翻成朝下 → 背对太阳的
	// 叶片整片发黑（实拍一丛里一半黑一半绿）。草簇的法线本来就统一朝上，
	// 这里在片元里再钉一次，保证正反面吃同一份光。
	if (flat_normal > 0.5) {
		NORMAL = vec3(0.0, 1.0, 0.0);
	}
	vec3 alb = COLOR.rgb * base_tint.rgb * grade;
	// 色板档：直接用该块地面族色（V+1 档）当反照率，后面的季节/去饱和/亮度全部让位。
	// 草原的块色由 _cluster_col 给；密林/高山/旱原/雪线由 `gb` 给固定群落色，
	// 避免深棕地面族把短草压成黑签。
	if (abs_pal > 0.5) {
		// 2026-12-04「解决建模与地面割裂」：先向地面实测平均色靠拢（v_pal 只过了
		// 色板 + ground_sat，缺花纹层的偏黄，草因此比地面绿一截），再压一档明度。
		alb = mix(v_pal, ground_ref, pal_ref_mix);
		alb *= 0.65;
		alb *= pal_mul;
	}
	// 草的季节色 + 逐实例色相（2026-11-10 E 项）：只在 grass_hue=1 的草材质上跑。
	// HSV 里「锁色相、留明度」：春夏/秋冬由 season_f 给目标色相，再把每丛的色相在
	// 该基色上散开 ±hue_jit，明度/饱和度各给几个点的小抖动 —— 整片有统一季相，
	// 又不是一模一样的一片绿；饱和度仍走下面的 0.32 封顶。
	if (grass_hue > 0.5 && abs_pal < 0.5) {
		vec3 sc = lin2srgb(alb);
		float mx = max(sc.r, max(sc.g, sc.b));
		float mn = min(sc.r, min(sc.g, sc.b));
		float d = mx - mn;
		float h = 0.0;
		if (d > 1e-5) {
			if (mx == sc.r) h = mod((sc.g - sc.b) / d, 6.0);
			else if (mx == sc.g) h = (sc.b - sc.r) / d + 2.0;
			else h = (sc.r - sc.g) / d + 4.0;
			h /= 6.0;
		}
		float s = d / max(mx, 1e-4);
		float v = mx;
		float sf = mod(season_f, 4.0);
		float seg = floor(sf);
		float fr = sf - seg;
		int i0 = int(seg);
		int i1 = int(mod(seg + 1.0, 4.0));
		float hd = mix(grass_season_hue(i0, grass_dry), grass_season_hue(i1, grass_dry), fr);
		// 抖动全部取丛级随机数：同一 3 m 格的草完全同色，只有相邻丛之间才有差异。
		// 幅度：色相 ±hue_jit（默认 5°）、饱和 ±4%、明度 ±3%。
		float j1 = fract(i_clump * 17.31 + 0.113);
		float j2 = fract(i_clump * 41.77 + 0.571);
		hd += (i_clump - 0.5) * 2.0 * hue_jit;
		h = fract(hd / 360.0);
		s *= 0.96 + 0.08 * j1;
		v *= 0.97 + 0.06 * j2;
		alb = srgb2lin(hsv2rgb(vec3(h, clamp(s, 0.0, 1.0), clamp(v, 0.0, 1.0))));
	}
	// 诊断档与生产档取更严的那个上限（都按 sRGB luma 去饱和，色相不变）
	float sat_cap = dbg_sat;
	if (grass_sat >= 0.0) {
		sat_cap = (sat_cap >= 0.0) ? min(sat_cap, grass_sat) : grass_sat;
	}
	if (sat_cap >= 0.0 && abs_pal < 0.5) {
		// 把饱和度压到上限：色相不动，按 luma 拉近中性灰
		vec3 sc = lin2srgb(alb);
		float mx = max(sc.r, max(sc.g, sc.b));
		float mn = min(sc.r, min(sc.g, sc.b));
		float s = (mx - mn) / max(mx, 1e-4);
		sc = mix(vec3(dot(sc, vec3(0.299, 0.587, 0.114))), sc,
				clamp(sat_cap / max(s, 1e-4), 0.0, 1.0));
		alb = srgb2lin(sc);
	}
	// 高光端压缩：肩部 = over² /(1-knee) × press，over = V - knee。
	// 每条叶片的暗端（V<knee）逐像素保持原值，所以阴影里的那一丛不会被整体压暗；
	// 亮端按二次曲线收，p90 掉得比均值多。缩放三通道同一倍率 → H、S 不变。
	if (hl_press > 0.0 && abs_pal < 0.5) {
		vec3 sc = lin2srgb(alb);
		float v = max(sc.r, max(sc.g, sc.b));
		float over = max(v - hl_knee, 0.0);
		float red = over * over / max(1.0 - hl_knee, 1e-3) * hl_press;
		red = min(red, v * 0.85);
		sc *= 1.0 - red / max(v, 1e-4);
		alb = srgb2lin(sc);
	}
	alb *= dbg_lum * mix(grass_lum, 1.0, abs_pal);
__LAWN_FRAG__
	// 冠层梯度（2026-12-02）：法线统一后，层次全部由这里给 ——
	//   丛级 ±4% 明度 → 40 m 俯视仍有大尺度斑驳，不塌成一块死色；
	//   叶尖 +12% 渐入 → 近景「根部暗、叶尖亮」，叶片有厚度感。
	// 只挂草族（flat_normal=1）；非草植被保持 0 = no-op。
	if (flat_normal > 0.5 || abs_pal > 0.5) {
		alb *= 1.0 + (i_clump - 0.5) * clump_lum;
		if (flat_normal > 0.5 || abs_pal > 0.5) {
			alb *= 1.0 + tip_lift * smoothstep(0.35, 1.0, vroot) * (1.0 - v_low);
			// 叶片下段压暗（2026-12-05）：和叶尖提亮一起构成「根暗尖亮」的第二层，
			// 不依赖 1 px 线，中近景也能看出叶片的上下明度差。
			alb *= 1.0 - blade_base * (1.0 - smoothstep(0.05, 0.55, vroot));
		}
	}
	// 块化着色（T-009 §4）：世界法线落两档常量色。纯世界空间函数，无距离项。
	// 草族统一用「地面向上」：两档判定对每片叶都是同一结果，不再出现逐面明暗噪点。
	vec3 wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	if (flat_normal > 0.5) {
		wn = normalize((MODEL_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	}
	float nl = dot(wn, normalize(vec3(0.42, 0.86, 0.30)));
	float sh_k = step(0.0, nl);
	if (shade_smooth > 0.5) {
		sh_k = smoothstep(-0.20, 0.75, nl);
	}
	alb *= mix(shade_lo, 1.0, sh_k);
	// 草根融进地面（2026-12-04）：叶根按高度混向**当地地面色** v_pal，而不是把草
	// 自己压暗 —— 压暗只会让根比地面更黑、更割裂；混向地面色后根部与地面同色，
	// 连接处自然消失（root_ground < 1 留一点暗读成软阴影）。
	// 独立配色档（abs_pal = 0）保持旧行为：alb × root_mul。
	// 只用局部高度比，0 次额外纹理采样；不看相机距离（T-009 V-C 清距离项）。
	float root_a = 0.0;
	if (root_ink > 0.001) {
		float kk = 1.0 - smoothstep(root_h * (1.0 - root_hard * 0.85), root_h, vroot);
		root_a = clamp(root_ink * kk, 0.0, 1.0);
		vec3 root_c = (abs_pal > 0.5) ? mix(v_pal, ground_ref, pal_ref_mix) * root_ground : alb * root_mul;
		alb = mix(alb, root_c, root_a);
	}
	// 草叶细节层（2026-12-05）：把「一根叶」从纯色块拆成有层次的叶片。
		// 逐叶明度来自顶点色 alpha（草簇网格写 0.86~1.14；远景 LOD 无此通道 = 1.0 不变）。
		if (blade_rand > 0.001) {
			float rj = clamp(COLOR.a, 0.0, 2.0);
			alb *= mix(1.0, rj, blade_rand);
			// 同一逐叶通道做一点冷暖偏移：暖叶偏黄、冷叶偏绿，叶片之间不再是同一块色。
			float hj = (rj - 1.0) * blade_hue;
			alb.r *= 1.0 + hj;
			alb.g *= 1.0 + hj * 0.35;
			alb.b *= 1.0 - hj * 0.80;
		}
		// 中脉 + 叶缘：用 UV.x 到中/边的屏幕像素距离画，线宽恒定、叶窄自动退场。
		if (blade_midrib > 0.001 || blade_soft_edge > 0.001) {
			float fw = max(fwidth(UV.x), 1e-5);
			float vis = smoothstep(2.5, 6.0, 1.0 / fw);
			float dcen = abs(UV.x - 0.5) / fw;
			float mid = 1.0 - smoothstep(0.8, 2.0, dcen);
			alb *= 1.0 - mid * blade_midrib * vis;
			float dedge = min(UV.x, 1.0 - UV.x) / fw;
			float ew = min(1.4, 0.30 / fw);
			float erim = 1.0 - smoothstep(ew * 0.45, ew, dedge);
			alb *= 1.0 - erim * blade_soft_edge * vis;
		}
		// 草叶轮廓线（2026-12-04）：屏幕空间恒定像素宽，不看叶片世界宽度。
	// 线宽按叶宽封顶（最多占叶宽的 ink_cap）：远景叶片窄于线宽时若不封顶，
	// 整根叶会变成一道墨 → 30 m 外的草地读成一条黑带。封顶后远处只剩细线，
	// 叶片本身仍然露出草色。
	if (blade_ink_px > 0.01) {
		float d_edge = min(UV.x, 1.0 - UV.x);
		float fw = max(fwidth(UV.x), 1e-5);
		float px = d_edge / fw;
		float iw = min(blade_ink_px, ink_cap / fw);
		float ink = 1.0 - smoothstep(iw * 0.55, iw, px);
		alb = mix(alb, blade_ink_col, ink * blade_ink_str);
	}
	// 草叶描边（2026-12-03 十一轮）：描边只属于「上半段」——
	// 基部（vroot < 0.30）完全不压，几片叶并成一团草；0.30~0.60 淡入，
	// 只有叶尖部分靠边缘压暗分出叶片。强度 0.40，叶尖再收 30%。
	if (blade_edge > 0.001) {
		float base_fade = smoothstep(0.30, 0.60, vroot);
		float edge_k = smoothstep(0.0, 0.26, COLOR.a);
		alb *= mix(1.0 - blade_edge * base_fade, 1.0, edge_k);
		alb *= mix(1.0, 1.0 - blade_edge * 0.30, smoothstep(0.90, 1.0, vroot));
	}
	// 调试覆盖放在所有配色/季节处理之后，否则会被色相锁改回绿色。
	if (seam_dbg > 0.5) {
		alb = vec3(1.0, 0.02, 0.55);
	}
	ALBEDO = alb;
__DETAIL_FRAG__
	ROUGHNESS = 0.9;
	SPECULAR = 0.0;
	// 叶片透光（2026-11-03）：树冠是实心球，站在树下仰视时朝下的面 N·L<=0，
	// 只剩 ambient_light_energy 0.22 那点儿光，而顶点色本来就暗（线性亮度
	// 中位 0.042）→ 乘出来接近纯黑，看上去像一堆黑棱面。
	// BACKLIGHT 走的是「光透过薄叶片」那一项（Godot spatial 内建，按 -N·L 计算），
	// 正好补的就是背光面 / 从下方看到的那半面；而且它随光源走，夜里没太阳就自动
	// 不亮，不像 EMISSION 那样会在晚上发光。
	// 2026-11-08 配色统一：这里原来乘 2.1，草叶背光面直接被顶成荧光绿
	// （S 0.58 的基色再乘 2.1，filmic 后读作 #79CE24），与低饱和树冠不在同一色域。
	// 基色压到 S0.28 后，背光收到 1.50：既不再发光，叶片也不会因为只剩直射光
	// 而读成一丛黑草（0.70 时实测近景叶片偏黑）。
	BACKLIGHT = alb * 1.50 + vec3(0.030, 0.044, 0.026) * (1.0 - root_a);
	// 草叶（abs_pal=1）单独把背光补光压下去：1.50 的补光会让每片叶子在背光面都比
	// 地面亮一截，整片草就成了屏幕里最亮的东西。压到 0.62 → 背光面落在 alb 以下，
	// 草才有「长在地上」的重量；蕨/灌木/花毯不共用这段，不受影响。
	if (abs_pal > 0.5) {
		BACKLIGHT *= 0.62;
	}
	if (veg_id > 0.5) {
		ALBEDO = vec3(0.0);
		BACKLIGHT = vec3(0.0);
		EMISSION = vec3(1.0, 0.0, 1.0);
	}
}
