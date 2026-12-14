shader_type spatial;
render_mode cull_disabled, diffuse_lambert;

uniform float sway_amp = 0.055;
// 树冠摆频（2026-12-07，两轮）：0.30 → 0.16。大树本来就是 6 s 级缓摆；
// 同时把高频抖（w2）降权，逐帧位移压到 0.1 px 量级。
uniform float sway_freq = 0.16;
uniform float tree_h = 9.0;
uniform vec3 grade = vec3(1.0);
// 树冠色相分化（2026-11-18 美观指导 2）：只乘叶片像素（bark=0），树皮保持原色。
// 由 TREE_CANOPY_HUE 按资源键下发，让针叶偏蓝绿、阔叶偏暖绿、桦树偏黄绿……
uniform vec3 canopy_hue = vec3(1.0);
// 树皮暖补偿：只乘在树皮像素上（判据见 fragment），树冠/草不受影响
uniform vec3 bark_warm = vec3(1.0);
uniform float canopy_lum = 1.0;   // 叶片明度乘子（树冠比地面深一档），树皮不吃
// T-009 V-C 着色离散：树冠 3 档 / 树干 2 档。
// 2026-11-14 修正：树冠档位改由**顶点在树冠包围盒内的相对高度**决定（世界 y 的纯函数），
// 不再按世界法线分面 —— 法线分面会随 LOD 换网格/远距离一面 1 px 而换档，是 V①/V③③ 的真根因。
uniform float shade_c_lo = 0.80;
uniform float shade_c_mid = 0.90;
uniform float shade_b_lo = 0.80;
// crown_y0/crown_y1 是**树冠包围盒**在树高里的归一化上下界，按模型实测后由材质下发
// （TREE_CROWN_Y0，例如阔叶 0.54、棕榈 0.79）；不是整树 0.45，否则阔叶可见冠面全落高段。
uniform float crown_y0 = 0.45;
uniform float crown_y1 = 1.00;
// 本树模型在模型空间的总高（米，取自 Mesh AABB，10 个树模型各一个常数）。
// 树 GLB 都是单节点单网格、无节点变换，所以 vmy 就是树空间 y；相对高度 = vmy / crown_h。
uniform float crown_h = 9.0;
uniform float veg_id = 0.0;       // 验收诊断掩码（生产恒 0）
// 验收诊断（生产恒 0）：V① 要「关光照只看反照率」，否则阴影级联/直射变化会被误记成距离项。
//   0 = 正常；1 = ALBEDO 直出 EMISSION（albedo 层，含顶点色）；
//   2 = 色档诊断（低=红 / 中=绿 / 高=蓝 / 树皮=白，全为饱和端点）
uniform float veg_albedo = 0.0;
// 叶背透光的昼夜系数（2026-11-20）：由 world_gen 每帧按太阳高度下发，夜里收到底值，
// 免得树冠像自发光。默认 1 = 白天。
uniform float fill_day = 1.0;
// 叶背透光的「保底」项（2026-11-20）：针叶树的锥裙侧面几乎全是 dn≈0 的竖直面，
// 背光时只剩环境光 × 9% 反照率 → 渲染成近黑。这一项按树种给（针叶高、阔叶低），
// 让竖直叶面也带一点「叶内透光」，但不至于吃掉受光/背光的明暗对比。
uniform float fill_side = 0.05;
// 雪线以上的树冠顶面积雪（2026-11-21）：雪原树不能只有黑剪影。
// 只按世界高度 + 朝上程度混，树皮不吃；默认 88/106 m 与岩石同一档。
uniform float snow_h0 = 88.0;
uniform float snow_h1 = 106.0;
// 雪原树种（trees/snowpine）专用的叶片色适应（2026-11-21）：
// 新 qt_tree_conifer 的原始顶点色是明亮黄绿，直接搬进雪原会读成热带植物。
// 这一项只作用在叶片（bark=0），把树冠压暗、降饱和并往冷蓝绿偏；
// 树皮保持原暖棕，不跟着变蓝。其他树种 snow_adapt=0，完全不受影响。
uniform float snow_adapt = 0.0;
uniform vec3 snow_grade = vec3(0.62, 0.74, 0.86);
uniform float snow_desat = 0.40;
uniform vec3 snow_fill = vec3(0.52, 0.68, 0.82);
varying float vny;   // 模型空间法线 y：树皮判据要排除朝上/朝下的叶面
varying float vmy;   // 模型空间顶点 y：树冠色档按相对高度分（fragment 拿不到模型空间 VERTEX）
varying float vwy;   // 世界 y：雪线以上给树冠顶面挂雪

__DETAIL_GLSL__
__DETAIL_DECL__

void vertex() {
	vny = NORMAL.y;
	vmy = VERTEX.y;
	vwy = (MODEL_MATRIX * vec4(VERTEX, 1.0)).y;
	vec3 worg = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float ph = fract(sin(dot(worg.xz, vec2(12.9898, 78.233))) * 43758.5453) * 6.2831;
	float t = TIME * sway_freq + ph;
	float w1 = sin(t) + sin(t * 0.37 + 1.3) * 0.35;
	float w2 = sin(t * 2.4 + ph * 2.0) * 0.15;
	float w = w1 + w2;
	float k = clamp(VERTEX.y / max(tree_h, 0.05), 0.0, 1.0);
	k = k * k;
	float lum = dot(COLOR.rgb, vec3(0.333));
	float rim = smoothstep(0.30, 0.62, lum);
__DETAIL_VERT__
	// 远处不摆（2026-12-06）：树冠的细叶逐帧位移在屏幕上只有 1~2 px 宽，
	// 摆动会把叶片反复推进/推出同一像素，读成整片「一直闪」的噪点。
	// 实测闪烁集中在 15~45 m 的树冠，所以 10 m 内正常摆、32 m 外完全静止。
	vec3 camw = (INV_VIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float cam_dist = length((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz - camw);
	float sway_fade = 1.0 - smoothstep(10.0, 32.0, cam_dist);
	// 近景收敛（2026-12-07，同草丛）：贴着镜头的树冠每帧位移最大，细叶剪影互换像素。
	float near_fade = clamp(cam_dist / 18.0, 0.0, 1.0);
	float amp = sway_amp * k * near_fade;
	VERTEX.x += w * amp * (0.55 + 0.45 * rim) * sway_fade;
	VERTEX.z += w * amp * 0.42 * (0.55 + 0.45 * rim) * sway_fade;
}

void fragment() {
	// 叶背透光：树冠是封闭实心团，仰视时朝下的面 N·L <= 0，收不到任何直射光，
	// 只剩环境光 × 很暗的顶点色 → 渲染成一片纯黑棱面（用户看到的就是这个）。
	// 试过 BACKLIGHT（透射项）无效：这些面在树冠自己的阴影里，光照贡献为 0，
	// 乘任何系数都还是 0。所以改成往 ALBEDO 里加一层「叶背环境色」——
	// ALBEDO 会乘环境光，因此夜里没有环境光时依然会暗下去，不会自己发亮。
	// 朝下越明显补得越多，朝上的面不补，保持原本的受光层次。
	// 2026-11-20 修正：判据原来用 fragment 的 NORMAL.y —— 那是**视空间**法线，
	// 抬头仰视时朝下的叶面在视空间里 y 反而是正的，fill 恒取最小值 0.10，
	// 于是「越仰视越黑」，正好把这条路要救的场景漏掉。改用顶点传来的模型空间 vny
	//（树模型只有绕 y 的偏航，模型 y 与世界 y 同向）。
	float dn = clamp(-vny, 0.0, 1.0);
	// 补光强度用幂次而不是 smoothstep：smoothstep 在 dn>0.9 就饱和，背光面全被推到同一档，
	// 一整团树冠读成一片死平的绿。幂次让「斜朝下」和「正朝下」分开，面上才有层次。
	float fill = 0.06 + 0.78 * pow(dn, 1.7) + fill_side;
	// 补光色 2026-11-20：原来是 (0.78,0.95,0.56) —— 绿多蓝也多，乘上偏蓝的天空环境光
	// （AMBIENT_DAY 0.35/0.55/0.82）后，背光叶面落在 H150~160 的青绿，
	// 与受光面 H90 的黄绿断成两族色。改成「r≈g、几乎不给蓝」的暖色，
	// 乘完蓝环境光后仍是 H110 左右的暗橄榄绿，阴影不再发青。
	// 2026-11-20 第四轮（配色）实测：改成 (1.00,0.93,0.34) 试过一版 —— 亮部完全没变
	// （最亮 10% 仍是 H66，因为那些面是太阳直射，补光本来就不参与），
	// 但被补光照亮的暗部反而变灰（补光抬蓝 → 黄味变淡，针叶下段读成薄荷绿）。
	// 所以蓝通道退回 0.24：这盏「补光」的职责是把叶背染暖，不是调亮部。
	vec3 fill_col = vec3(1.00, 0.94, 0.24);
	// 测量层（veg_albedo=1）：ALBEDO 要直出「色板色」。叶背补光按法线连续取值，属于照明项——
	// 留在 albedo 里会让同一棵树在不同距离的可见面组合下给出连续色，色档集合永远不可能逐字节相等。
	if (veg_albedo > 0.5 && veg_albedo < 2.5) { fill = 0.0; }
	// 树皮判据：不是绿色（g <= r*1.15）且面朝侧向（|ny|<0.62）。
	// 关键修正是「灰色/白色树皮」——桦树主干顶点色接近中性灰，只按 r>g 判会漏掉整根主干。
	// 树冠里朝下的暗绿叶面 g 远大于 r，朝上的叶板 |ny| 接近 1，两条都排掉。
	// （bark 必须先于 bcol 声明——GLSL 不允许先用后声明，否则整个 shader 编译失败。）
	float bark = step(COLOR.g, COLOR.r * 1.15) * (1.0 - step(0.62, abs(vny)));
	vec3 bcol = mix(COLOR.rgb * grade * canopy_hue, COLOR.rgb * grade, bark)
			+ fill_col * fill * canopy_hue * (1.0 - bark) * 1.25;
	bcol *= mix(canopy_lum, 1.0, bark);
	// 雪原适应：只压叶片。降饱和 → 再乘冷暗的雪原色域；树皮用 bark 掩码排除。
	// 不这样做，新针叶树的黄绿高光在雪面上会读成荧光热带植物。
	float snow_k = snow_adapt * (1.0 - bark);
	if (snow_k > 0.001) {
		float bl = dot(bcol, vec3(0.333));
		bcol = mix(bcol, vec3(bl), snow_desat * snow_k);
		bcol *= mix(vec3(1.0), snow_grade, snow_k);
	}
	ALBEDO = bcol * mix(vec3(1.0), bark_warm, bark);
	// 雪线以上树冠顶面挂雪：世界高度门 + 朝上程度 + 非树皮。
	// 不做到纯白，0.92 上限让雪盖有实体，底面仍读得出绿色。
	float snow_up = clamp(vny * 1.55, 0.0, 1.0);
	float snow_h = smoothstep(snow_h0, snow_h1, vwy);
	// 新针叶树是细长条针叶片：只有朝天的枝面挂雪，侧面保持绿色。
	// 指数 2.2 把侧面压掉，避免整根叶片被刷成白纸条。
	// 2026-12-06 雪线修：实拍雪线山脊上的雪松被刷成整根白锥（vny>0.645 就满覆盖），
	// 排成一列时读成「一道带锯齿的白色竖墙」而不是树。挂雪窗口收到 vny 0.45~0.90，
	// 上限从 0.92 降到 0.74 —— 侧面留出深绿剪影，远处一排树才读得出「树」。
	float snow_up2 = clamp((vny - 0.45) * 2.25, 0.0, 1.0);
	float snow_cap = clamp(pow(snow_up2, 1.6) * snow_h * (1.0 - bark) * 0.74,
			0.0, 0.74);
	ALBEDO = mix(ALBEDO, vec3(0.88, 0.92, 0.97), snow_cap);
	// 2026-12-08 缺陷 1：叶背补光不再走 EMISSION。EMISSION 不受光照影响，夜里等于
	// 给树冠挂了一层永不熄灭的底色（树冠比地面亮一档以上）。补光只留在 ALBEDO
	// （见 8246-8248 的 fill 项），亮度重新由 Sun/Moon 平行光 + 环境光决定；
	// 夜间地面由月光抬亮，树冠不再自己发光。
	// 树皮的暖底同理：删掉自发光，树皮只靠光照。
__DETAIL_FRAG__
	// 着色离散（T-009 §4）：树冠按**模型空间高度**分 3 档（=世界 y 的相对高度），
	// 与法线、面索引、LOD 全无关；同一世界高度在 4 个距离必然同档。
	float hrel = clamp(vmy / max(crown_h, 0.05), 0.0, 1.0);
	float hc = clamp((hrel - crown_y0) / max(crown_y1 - crown_y0, 0.001), 0.0, 1.0);
	float qc = hc < 0.3333 ? shade_c_lo : (hc < 0.6667 ? shade_c_mid : 1.0);
	// 树干仍按世界法线 2 档（本单只改树冠）
	vec3 wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float nl = dot(wn, normalize(vec3(0.42, 0.86, 0.30)));
	float qb = nl > 0.0 ? 1.0 : shade_b_lo;
	ALBEDO *= mix(qc, qb, bark);
	ROUGHNESS = 0.9;
	SPECULAR = 0.0;
	if (veg_albedo > 1.5 && veg_albedo < 2.5) {
		// 色档诊断（albedo 层）：每档一个**饱和纯色**、各占一个通道，树皮纯白。
		// 不能再用「档位索引×0.5」：中间值 0.5 经过 tone/sRGB/调色后端会被曲线化成
		// 206~215 的一段连续值（实测），集合里就永远没有「逐字节恒等」；
		// 而端点 0/1 是这些变换的不动点（实测 (255,255,0)/(0,0,255) 逐字节保留）。
		//   低档 = 红 (1,0,0) / 中档 = 绿 (0,1,0) / 高档 = 蓝 (0,0,1) / 树皮 = 白 (1,1,1)
		vec3 tc = hc < 0.3333 ? vec3(1.0, 0.0, 0.0)
				: (hc < 0.6667 ? vec3(0.0, 1.0, 0.0) : vec3(0.0, 0.0, 1.0));
		ALBEDO = mix(tc, vec3(1.0), bark);
	} else if (veg_albedo > 2.5) {
		// 诊断 3（2026-11-20）：直出补光后的 ALBEDO（不再写 EMISSION）。
		ALBEDO = bcol;
	} else if (veg_albedo > 0.5) {
		ALBEDO = ALBEDO;
	}
	if (veg_id > 0.5) {
		ALBEDO = vec3(1.0, 0.0, 1.0);
	}
}
