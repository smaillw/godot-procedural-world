shader_type spatial;
// 曾经用 diffuse_toon：卡通色阶在大的平缓坡面上会量成等值带，而分块地形给的
// 解析法线过于干净，带边界就是一条笔直的长线（整图模式的顶点法线带噪声，把
// 带边界打碎了所以看不见）。换成 diffuse_lambert 后光照连续，两模式表现一致，
// 也与场景里其它 lambert 材质（草/石/角色）统一。
render_mode cull_disabled, diffuse_lambert, depth_draw_opaque;

uniform float albedo_scale = 0.84;
uniform float ground_lum = 1.0;      // 地形反照率总倍率（2026-11-21 地面压暗试拍用）
uniform float ground_sat = 1.0;      // 地形饱和度（以自身明度为轴收色，不改色相）
uniform float palette_snap = 0.0;    // 0..1 = 反照率向生存色板吸附的权重（1 = 旧硬吸附，0 = 连续）
// 32 m 手排花纹层独立门控（2026-12-02）：与 palette_snap 解耦，降吸附权重时花纹仍保留。
// 仍要求 palette_snap > 0，避免默认连续色场凭空长出花纹。
uniform float pattern_on = 1.0;
// 地表分层（2026-12-02）：覆盖度高的地貌，中高频纹理退场，由覆盖模块（草/落叶/
// 碎石/雪壳/泥壳）承担中频；覆盖稀薄的地貌保留纹理。权重按语义族查表，
// 表在 scripts/play/cover_rules.gd（zone_texture_lut），本 shader 只做乘算。
uniform float cover_tex_on = 1.0;
uniform float cover_tex_lut[4];
// 温带生存色板 F（sRGB，与 GROUND_PALETTES[5] 同值）。吸附权重会向这些色混合，
// 不在插值中间色里产生新的脏色；颗粒/噪声在吸附之后乘，不破坏块内的手绘质感。
const vec3 GP[11] = vec3[11](
	vec3(0.226, 0.300, 0.162), vec3(0.345, 0.450, 0.225),
	vec3(0.522, 0.498, 0.353), vec3(0.451, 0.420, 0.290),
	vec3(0.147, 0.200, 0.120), vec3(0.404, 0.341, 0.263),
	vec3(0.181, 0.240, 0.139), vec3(0.227, 0.176, 0.137),
	vec3(0.329, 0.263, 0.200), vec3(0.424, 0.349, 0.271),
	vec3(0.165, 0.224, 0.216));
// 吸附偏向：暖土/枯草/泥色故意加距离，避免缓坡草甸被吸成孤立褐色圆斑；
// 只有确实远离绿色、明显偏暖的像素才落到土色。1 = 不偏向。
const float GB[11] = float[11](1.0, 1.0, 1.25, 1.35, 1.0, 1.45,
	1.0, 1.35, 1.35, 1.35, 1.20);
uniform float tint_amp = 0.030;     // 绿↔枯黄 色相扰动
// 诊断/预览用倍率，默认 1.0/0.0 与生产行为逐像素一致（2026-11-09 地面迷彩诊断）。
uniform float md_mul = 1.0;         // 中频 2.38 m 层倍率
// 档界黑缝宽（屏幕像素）：0 = 生产原口径（世界宽 2–10 cm，近处粗、远处细）；
// >0 = 屏幕恒定宽（候选 1.2–1.5 px）。2026-11-12 第七轮：地面缝比物体线粗的根因在这里。
// 屏幕恒宽口径下缝心的压暗量。1.5 px 在 720p 已到采样极限：亚像素覆盖率在
// 0.3~0.6 之间逐像素跳，缝心不够黑时会读成串珠。0.70(默认) / 0.88 两档对比过。
uniform float seam_gk = 0.70;
uniform float detail_mul = 1.0;     // 1.75 m / 0.45 m 两层倍率（--no-ground-noise 时归 0）
uniform float scale_md = 0.42;      // 中频每米重复次数（1/波长）
uniform float season_f = 1.0;       // 0 春 / 1 夏 / 2 秋 / 3 冬，可带小数做两季插值
// 绿色地面抬升（2026-11-09 色度审计第一批）：只看「这一像素是不是草」
// （顶点色 r<g 的比值，沙地≈0.073 判 0、泥/岩判 0），
// 乘算在 sRGB 空间三通道同倍 → 色相、饱和度、阴影 R/B 全部严格不变。
// 只作用于高地的绿草面：alpine 因子见下方使用处（低地林内/水岸本来与草丛齐平，抬了反而离群）。
uniform float grass_lift = 0.28;
// 地面细节贴图（2026-11-09 三图对比实验）：512 可平铺 BC1，世界 XZ 单次投影。
// 只做颜色微对比（土块/草根/碎石），不做凹凸。mul=0 时整段不参与，生产默认关。
// 采样不开 source_color：贴图是按「中性 0.5」烘的，直接当线性乘算量用，0.5 才是零变化。
uniform sampler2D detail_tex : filter_linear_mipmap_anisotropic, repeat_enable;
// 手排地面花纹遮罩（2026-11-22）：1024 px = 32 m，R 亮草 / G 暗草 / B 薄土。
// 不用 source_color：它是遮罩不是颜色图，直接按 0~1 读。
uniform sampler2D ground_pat_tex : filter_linear_mipmap_anisotropic, repeat_enable;
// 手排平涂色图（2026-11-22）：1024 px = 32 m，直接出 albedo 色块；色块边界由这张图
// 决定，不经过 6 m 直角拼块，所以平涂也没有块界台阶。source_color：贴图按 sRGB 存。
uniform sampler2D flat_ground_tex : source_color, filter_linear, repeat_enable;
uniform float flat_ground_on = 0.0;
uniform float flat_ground_tile = 32.0;
uniform vec2 flat_ground_ofs = vec2(0.05, 0.10);
// 矿区岩地（2026-11-23 用户：矿区地面是岩地，不是草地）。
// 两个 vec4 = (中心 x, 中心 z, 半径, 矿种 1=铁 2=煤)；mine_n 控制实际有几处。
// 这一层必须放在 shader 最后：手排平涂贴图会直接换掉 albedo，只改顶点色在平涂档里看不见。
uniform vec4 mine_a = vec4(0.0, 0.0, -1.0, 0.0);
uniform vec4 mine_b = vec4(0.0, 0.0, -1.0, 0.0);
uniform int mine_n = 0;
// ---- 矿区地面纹理层（2026-12-06）----
// 掩膜由 GDScript 的 _mine_field 烘（与碎屑簇落位同源）：
//   R = 矿渣场权重  G = 凹度（0.5 平地 / >0.5 洼地 / <0.5 脊线）  B = 坡度/45°
uniform sampler2D mine_mask_a : filter_linear, repeat_disable;
uniform sampler2D mine_mask_b : filter_linear, repeat_disable;
uniform vec4 mine_mask_rect_a = vec4(0.0, 0.0, 1.0, 1.0);   // xy = 世界 xz 原点, zw = 1/边长
uniform vec4 mine_mask_rect_b = vec4(0.0, 0.0, 1.0, 1.0);
uniform float mine_ground_on = 0.0;   // 0 = 改前的浅灰裸岩（--mine-ground=0）
uniform float mine_field_dbg = 0.0;   // --mine-field-dbg=1：掩膜/凹度刷到颜色上
uniform vec3 mine_fines_col = vec3(0.060, 0.036, 0.020);  // 矿尘底色（线性）
uniform vec2 mine_grain = vec2(0.14, 0.10);               // 碎屑颗粒幅度（4 cm / 13 cm）
// 全局纹理尺度倍率（1 = 现状）：所有地面纹理的平铺米数同乘它，等于「用大纹理替代小纹理」。
// 法线细节（2026-11-09 第二步）：同一张图的法线版，世界 XZ 单次投影、同一套淡出。
// 只给脚边地面一点逐粒受光，不参与颜色；strength 是可控强度，默认保守。
// 平涂专用装饰图（2026-11-23）：512 透明底，白 alpha 画草簇/碎石/枯草点。
// 只在 zone_flat 路径叠一层，给平色块补「手画花纹」，不参与连续色场。
uniform sampler2D flat_decor_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform float flat_decor_on = 1.0;
uniform float flat_decor_tile = 4.0;
// 手绘颗粒贴图（2026-11-10 F 项）：以贴图为主、程序噪声退居次要。
// 内容不是「更细的噪声」，而是有限调色板 + 硬色阶 + 抖点/点阵 + 方向性笔触，
// 目标是《饥荒》那种「画上去的」颗粒。值为 0.5 时零变化，乘算在地面反照率上。
// 平铺 8 m；第二尺度旋转 34°、2.7× 频率混合，破 8 m 重复。
// 混合档专用：按屏幕足迹衰减颗粒（0 = 纯重档，不衰减，保持原对照基线）。
// 混和贴图是「0.5 底 + 稀疏硬点」，mip 本身就会把点平均掉；这一层只是在
// 点已经小于 1 屏像素之后再加一道保险，避免远景残留闪点。纯数学，不采样。
// 反照率阶段色阶量化（2026-11-10 H 项）：只压「明度的连续过渡」，保色相/饱和度。
// 位置在 albc 成形之后、ALBEDO 输出之前——即光照模型之外，光照不会把台阶重新插值糊掉；
// 也不是后期 posterize（那种做法会把天空/角色/草一起加脏滤镜，这里只动地面反照率）。
// 0 = 关（生产默认）；4/6/8 = 明度档数。
uniform float albedo_quant = 0.0;
// 量化窗口（sRGB 明度）：窗口内等分 N-1 段、硬跳变；窗口外夹到两端档位。
// 窗口按反照率直视实测标定（albedo_debug=1，地面像素 p2~p98）：
//   near2 0.42~0.47 / close 0.37~0.47 / wide 0.36~0.50
// 取 0.34~0.52 覆盖整条带且两端只留少量夹断。0.14~0.56 / 0.26~0.50 两版都偏了
// （前者过宽，近景 4/6/8 阶退化成 2 级；后者下限过高，大部分像素被夹到顶档）。
uniform vec2 quant_range = vec2(0.34, 0.52);
// 反照率直视（仅校准量化窗口用，默认 0 = 关，画面与生产一致）：
// 1 = 把 albc 直接当自发光输出，绕开光照，量出的就是反照率本身的 sRGB 明度分布。
uniform float albedo_debug = 0.0;
// 调试位掩码（T-004 消融用，默认 0 = 生产路径逐像素不变）：
// 1 = sfa 不衰减、2 = sbf 不衰减、4 = gcf 不衰减、8 = farw 归零。
uniform float dbg_tex_fade = 0.0;
// ---- Toon 平涂（2026-11-12 风格化实验，生产默认关）----
// 与建模的语言对齐：建模是「平涂色块 + 粗黑描边」，地面反照率原是连续噪声渐变，
// 两边语言不一致（用户感知的"地面不像一套"）。gstyle=1 时 GDScript 侧把田块/分区
// 整块替换关掉（zone_rect_on 置 0），本段把基座连续色场的 sRGB 明度量化成
// gstyle_bands 档平涂色阶（量化窗沿用 quant_range），档界加两层 Perlin 抖动
// （手绘边界），色相/饱和度完全保留（三通道同倍缩放，同 H 项）。
// 与 H 项 albedo_quant 的区别：H 是无抖动的硬量化（档界是直线，读成格子）；
// 本档把 12/5/2.2 m 三层噪声加进带宽坐标，档界围成有机色斑而非等高线条纹。
// 抖动按加层统一判据淡出（fp>0.15λ 起退、0.22λ 熄灭），远处退化为平滑 AA 档界，
// 不产生摩尔纹/直边块。gstyle=0 时整段跳过，逐像素与生产一致。
uniform float gstyle = 0.0;       // 0 = 关（生产默认）；1 = Toon 平涂
uniform float gstyle_bands = 4.0; // 参考档数（实际档宽由 gstyle_step 定，见下）
// 档宽（sRGB 明度）。第三轮改：原先把 quant_range 的 0.18 窄窗摊成 4 档，
// 一档只有 0.045 ≈ 4.5% 亮度差，实拍地面读成一片纯色（用户「噪声在哪」即此）。
// 现在档格从 gstyle_l0 起按 gstyle_step 等距铺开、不夹窗口，一档 6% 才看得出阶梯。
uniform float gstyle_step = 0.060;
uniform float gstyle_l0 = 0.300;  // 档位原点（不是窗口上界）
uniform float gstyle_wob = 0.95;  // 档界噪声幅度（单位 = 一档宽；12/5/2.2 m 三层）
uniform float gstyle_mix = 1.0;   // 1 = 全量平涂；<1 保留一部分原渐变
// 分族色调（2026-11-12 第三轮「不同地形配色不一样」+「为什么不绿」）：
// 亮度量化结果整体保留（原色场的湿绿/旱黄/泥褐就是地形信息），再乘两级色调：
//   ① gtint_all 全局绿移——出生点基座色场偏旱沙，田块版的绿是手工绿板换色
//     （不看基座），平涂走基座原色就露出旱沙本色；压 R 提 G 与田块同一手法，
//     旱沙 ×(0.82,1.03,0.86) 翻成橄榄绿，绿区变更深，色相信息仍保留。
//   ② 按像素色相分两族微调：绿优势区（g>r）→ gtint_g，暖优势区（r>g）→ gtint_w。
// 教训（前两轮实测）：用语义通道判族会把树荫下的沙地判进湿绿族，色调乘算直接把
// khaki 翻成绿——族判据必须来自像素色相本身；暖区「往橙推」的系数（1.10,1,0.80）
// 与「要绿」诉求相反，已撤。
// gstyle_pal=0 时系数不被读取，行为与上一版逐位一致。
uniform float gstyle_pal = 0.0;   // 0 = 关（亮度缩放原样）；1/2 = 分族色调
uniform vec3 gtint_all = vec3(1.0); // 全局绿移（主刀，分族之前乘）
uniform vec3 gtint_g = vec3(1.0);   // 绿优势区色调
uniform vec3 gtint_w = vec3(1.0);   // 暖优势区色调
// 近景手绘颗粒（2026-11-12）：平涂把色场压成几档匀色后近景会「太干净」，
// 低模资产近看有笔触/斑驳/碎石点，地面什么都没有。1 = 满额，0 = 关（档内纯色）。
uniform float gstyle_tex = 1.0;
// 近景三层总开关（2026-11-13 T-007「向下统一」）：0 = 生产默认，A/B/C 三层一行都不执行；
// 1 = 三层按原样执行（含 C 层与 sfa/sbf/gcf 三门控），画面与改动前逐像素一致。
// 目的只是"一条命令回到改前画面"，不是可调效果——生产不许用 1。
uniform float ground_legacy = 0.0;
// 场景装饰（2026-11-12，gstyle=1 且 gstyle_deco>0 时生效）：阈值化噪声在 albedo
// 上「长」出符合场景的小东西，不加几何不加采样——
//   ① 野花点簇——白/黄小花 0.22 m，2.2 m 簇门控（花只成片出现），只在绿优势区
//   ② 碎石点——浅灰小砾 0.16 m，1.6 m 簇，只在暖优势区（沙地/坡地）
//   ③ 三叶草深斑——比基色深一档的小圆斑 0.45 m，绿区，读成草长势差异
//   ④ 枯草点——黄褐细点 0.2 m，撒在绿区（枯草茎），量少
// 全部按 fp 淡出（点层 ~1.5 m 外熄灭），防远处闪烁；gstyle_deco=2 是过密上限。
uniform float gstyle_deco = 1.0;
// 远景纯档色（2026-11-12 第六轮）：fp 0.022→0.060 之间把地面收进单色系，只留档明度差。
// gfar_g / gfar_b 直接取 ZONE_PALETTE_QUILT 里美术定过的「绿 B / 褐 2」（sRGB albedo 值）。
uniform float gstyle_far = 1.0;
uniform vec3 gfar_g = vec3(0.316, 0.353, 0.291);
uniform vec3 gfar_b = vec3(0.318, 0.300, 0.253);
// 中远景皱褶（2026-11-12 远处发平专项）：λ 1.3 / 2.4 / 4.3 m 三层低频明度起伏。
// 手绘层 A/B/C 在 fp 0.020~0.050 就整层退净（≈5~11 m），此后地面只剩平涂档色，
// 远看就是「一片平」。这里补一档**只动明度、只在绿系**的大尺度起伏接棒。
// 三个倍频各自按 0.15λ / 0.22λ 退场，退场那一刻该层仍有 ≈6.7 px，不是闪点：
//   λ=1.3 m：80 m（fp≈0.195）≈6.7 px，到 fp 0.25 退净（≈100 m）；
//   λ=2.4 m：80 m ≈12 px，到 fp 0.53 退净（≈200 m）；
//   λ=4.3 m：fp 0.95 才退净，掠射的最远处只剩它撑着。
// 它加在平涂/远景收色/装饰点**之后**，所以不会把
//   (a) 已收掉的色相拉回来（不产生迷彩），(b) 已退场的点重新点亮（不产生椒盐）。
// 0 = 关（生产默认，本版只做验收，未改默认）。
uniform float mfar_mul = 0.0;
// 2026-11-12 第一人称专项：上面那套 λ 是按俯视判据定的，第一人称掠射下
// 纵深方向一个像素覆盖的米数远大于横向（60 m 处 ≈4.3 : 0.12 m/px，比 37:1），
// 各向同性尺度会被纵深采样压没。下面三个 uniform 只做诊断，默认值与改动前逐位一致：
//   mfar_mode 1 = 各向同性（1.3/2.4/4.3 m，现状）；2 = 各向异性（纵横分别缩放）
//   mfar_scale 各向同性整体尺度倍率（1 = 现状）
//   mfar_lat / mfar_dep 各向异性下横向 / 纵深尺度倍率
uniform float mfar_mode = 1.0;
uniform float mfar_scale = 1.0;
uniform float mfar_lat = 1.0;
uniform float mfar_dep = 1.0;
// 宏观色差（2026-11-12「远处也要看得见」专项，默认关）：
// 8 / 16 / 32 m 三级低频明度+色差，不做距离退场——它远大于任何距离下的像素足迹，
// 所以采样极限对它无效，60~80 m 也稳定存在。只在 12 m 外升起，近景观感不变。
uniform float dbg_flat_albedo = 0.0;  // 1 = 输出纯反照率（自发光），用于分离反照率与光照
// 宏观贴图（2026-11-12）：运行时烘的 256×256 灰阶地表色图，覆盖 macro_world 米
// （默认 1024 m → 4 m/texel）。4 m/texel 在 80 m 处还有 4.4 px，是唯一能真正被采样到的尺度。
uniform float macro_world = 1024.0;
// 档界墨缝总开关（2026-11-12）：0 = 只留亮度阶梯、不画墨缝；1 = 缝 + 内侧亮唇。
// 单独成档是为了回退清单能逐项关——它是「无块地貌」里唯一由平涂自己画的线。
uniform float gstyle_seam = 1.0;
// 缝宽（像素，外缘）。2026-11-12 单因子扫描裁决：2.4 / 1.8 / 1.2 / 0.8 四档里
//   0.8 在 30 m 断成虚线、1.2 转角有缺口、1.8 连续且比 2.4 细一档、2.4 = 原 hardcode。
// 生产默认取 1.8（更接近规格 1.2 px 的地面缝，同时保住 30 m 可读性）。
// 回退：--gstyle-seam-w=2.4（原始粗细）。
uniform float gstyle_seam_w = 1.8;
// 分区纯色（2026-11-10 I 项）：不再对连续明度取整，改成「划区 + 每区一个固定色」。
// 划区用世界 XZ 上的 Voronoi（抖动格点 + 低频域扭曲），块尺度几米级。
// 判据只吃水平坐标、完全不看海拔 ⇒ 不会沿等高线绕圈；格点被抖动过 ⇒ 不是网格方块。
// 每个块的颜色由块 id 的稳定哈希从 8 色板里取，块内是常量：零渐变、零插值，
// 块界是两种颜色的直接跳变，不做抗锯齿。
// 受光仍然跟着坡走——这里只替换 ALBEDO，NORMAL / ROUGHNESS 一个字都没动。
uniform float zone_on = 0.0;     // 0 = 关（生产默认）；1 = 开
uniform float zone_ink = 0.0;    // 1 = 在块界勾一道墨线
uniform float zone_cell = 5.0;   // 团块尺度（米）：平均面积 ≈ zone_cell²
uniform float zone_warp = 0.45;  // 域扭曲幅度（× 团块尺度）
uniform float zone_id_debug = 0.0; // 1 = 把块 id 编成颜色输出（只给俯视统计切块用）
// T-008 v3 容量：平色要 6 族 × 13 阶梯 = 78 槽（旧版 9 色 / 田块 10 色都 < 78，不截断）。
// T-032（2026-11-17）：每族向下扩 9 档暗阶，阶梯变 22 档 / 族 → 132 槽。
//   槽 9..21 = 主阶（槽 9 是本族 k_lo 的色）；槽 8..0 = 暗阶 d=1..9。
//   图案不再用固定补色，而是「本块槽 − 4 / − 9」，与块色共用这一条阶梯。
uniform vec3 zone_pal[132];      // 色板（线性空间，GDScript 侧填 sRGB→线性）
// 2026-11-10 J 项：块分布 / 色板组合。
// 尺寸分层：乘性加权 Voronoi（d = |r|² / w²）。加权不改变「平均面积 = 格宽²」，
// 只把面积分布拉成重尾——少数 w 大的点吃掉大片，w 小的退成小块点缀。
// 权重随 zone_size 从 1.0 线性放开，zone_size=0 时与旧版逐像素一致（A/B 基线）。
uniform float zone_size = 0.0;
// 格点抖动跨度（格宽单位）。1.0 = 每个格一个点、点落在格内（旧版基线）；
// 1.5 = 点可越出本格 ±0.25 格 ⇒ 块形从「近似等边多边形」变成不规则多边形，
// 且不会像坐标域扭曲那样把一块折成两条窄缝（那条 56 个碎块的路子）。
uniform float zone_jit = 1.0;
// 各向异性：沿一个低频方向场把相对向量压扁（长宽比 = zone_elong）。
// 方向来自 35 m 级角噪声 ⇒ 条带走向会随区域转，不是整片垄沟。
uniform float zone_elong = 1.0;
// 语义绑色族：1 = 每块先按「块心所在位置的高度/湿度/坡度/树冠」选色族，再在族内取色。
// 语义场是建材质时烘的一张 256² 小图（见 _bake_zone_sem），块内恒定。
uniform float zone_sem = 0.0;
uniform float zone_pal_n = 8.0;  // 有效色数（6 / 8 / 10）
// 着色算法：0 = 旧版两遍贪心（8 邻、先到先得，I 项基线）；
// 1 = 24 邻（±2 格）冲突计数（宽抖动/加权后真实邻块会落到 ±2 格，旧版会漏看）。
uniform float zone_cmode = 0.0;
// 四个色族的色数（按色板顺序排布，和 = zone_pal_n；均质时只填第一项 = zone_pal_n）
uniform vec4 zone_fam = vec4(8.0, 0.0, 0.0, 0.0);
uniform sampler2D zone_sem_tex : filter_linear, repeat_disable;
uniform vec4 zone_sem_rect = vec4(0.0, 0.0, 1.0, 1.0); // xy = 世界 xz 原点, zw = 1/边长
// T-022 f3 湿沼掩膜（256² / R8，与 zone_sem_tex 同 rect）：1 = 湿沼块。
// 用 nearest：CPU 侧按 floor(uv*n) 取同一个 texel，取族口径与 GPU 逐位一致。
uniform sampler2D zone_marsh_tex : filter_nearest, repeat_disable;
uniform float zone_marsh_on = 0.0;       // 0 = 未烘掩膜，f3 不参与
// T-023 步3 f4 雪原：同 rect 的 R8 掩膜（1 = 雪）。判定顺序 marsh → snow → 基族。
uniform sampler2D zone_snow_tex : filter_nearest, repeat_disable;
uniform float zone_snow_on = 0.0;        // 0 = 未烘掩膜 / --snowline=999，f4 不参与
// T-023 步4 f5 沙原（同 rect 的 R8，nearest）
uniform sampler2D zone_dry_tex : filter_nearest, repeat_disable;
uniform float zone_dry_on = 0.0;         // 0 = 未烘掩膜 / --desert=0，f5 不参与
// ---- 沙漠盆心美术（2026-12-06，DESERT_ART_SPEC_20261206.md）----
// 颜色只挂地貌线：沙纹/粗砂带的相位 = 世界高度 ⇒ 纹线就是等高线，跨坡折线自动换向；
// 背风面按坡向压一档。不引入 hash 格 / tile / 噪声层。
uniform float desert_art_on = 0.0;      // 0 = 改前沙面（--desert-art=0）
uniform float desert_ripple_on = 1.0;   // 风成沙纹（--desert-ripple=0）
uniform float desert_band_on = 1.0;     // 粗砂色带（--desert-band=0）
uniform float desert_base_mul = 1.0;    // 沙面基色明度倍率（--desert-base=）
uniform vec3 desert_tint = vec3(1.0, 0.92, 0.78);  // 压暗时往暖偏，免得沙面压成橄榄绿
uniform float desert_lee_amt = 1.0;     // 背风面压暗量 0..1（--desert-lee=）
uniform float desert_line_amt = 0.25;   // 粗砂带尾线强度（沙纹暗槽恒为 D 档）
uniform float desert_dbg = 0.0;         // --desert-dbg=1：把 dcore / 坡度 / 像素足迹打到颜色上
uniform vec2 desert_wind = vec2(0.82, 0.57);   // 盛行风（与 DESERT_WIND 同源）
uniform float desert_ripple_dy = 0.070;        // 沙纹相位高度步长（米）：7° 坡上间距 ≈ 0.57 m
uniform float desert_band_dy = 0.270;          // 粗砂带相位高度步长（米）：7° 坡上间距 ≈ 2.2 m
uniform float desert_line_fine = 0.048;        // 沙纹暗线世界宽（米）= 地面细表面线口径
uniform float desert_line_bold = 0.098;        // 粗砂带暗线世界宽（米）= 地面粗表面线口径
// 去油（--desert-matte=0）：① 色相收拢 ② 砂粒哑光。两者都不是颜色母题 ——
// 前者只压顶点色的色相方差（明度不变），后者是乘在基色上的表面颗粒，
// 与「纹理层」同性质（desert.texture_min = 1.00，纹理层本来就是沙漠主力）。
uniform float desert_matte_on = 1.0;
uniform float desert_hue_amt = 0.62;          // 往单一沙色相拉多少（明度不动）
uniform vec3 desert_hue = vec3(1.124, 0.989, 0.742);  // 亮度归一的沙色相（H≈42°/S≈0.30）
uniform float desert_grain_fine = 0.085;      // 2.6 cm 砂粒幅度
uniform float desert_grain_coarse = 0.060;    // 11 cm 粗粒幅度
// 盆心掩膜独立一份（不挂在 zone_sem / zone_dry_on 上）：生产默认 zone_sem=0、
// zone_flat=0，那条链上的掩膜一个都不会下发，沙纹就永远画不出来。
uniform sampler2D desert_mask_tex : filter_nearest, repeat_disable;
uniform vec4 desert_mask_rect = vec4(0.0, 0.0, 1.0, 1.0);  // xy = 世界 xz 原点, zw = 1/边长
// 掩膜双线性（2 m/texel 的 nearest 图直接单点取会留下直角台阶）
float desert_mask(vec2 sw) {
	vec2 uv = clamp((sw - desert_mask_rect.xy) * desert_mask_rect.zw, vec2(0.002), vec2(0.998));
	vec2 ts = vec2(textureSize(desert_mask_tex, 0));
	vec2 p = uv * ts - 0.5;
	vec2 i = floor(p);
	vec2 f = p - i;
	vec2 a = (i + 0.5) / ts;
	vec2 b = (i + 1.5) / ts;
	float t00 = texture(desert_mask_tex, vec2(a.x, a.y)).r;
	float t10 = texture(desert_mask_tex, vec2(b.x, a.y)).r;
	float t01 = texture(desert_mask_tex, vec2(a.x, b.y)).r;
	float t11 = texture(desert_mask_tex, vec2(b.x, b.y)).r;
	return mix(mix(t00, t10, f.x), mix(t01, t11, f.x), f.y);
}
// K 项（田块拼贴）：全部默认关，生产/旧档行为逐像素不变。
uniform float zone_pnorm = 0.0;          // 0/2 = 欧氏；4~8 = p-范数（块界轴对齐）
uniform float zone_rad = 0.0;            // 块内径向明度幅度（0 = 纯色）
uniform float zone_soil = 0.0;           // 1 = 启用裸土色族（族 3）
uniform float zone_soil_frac = 0.42;     // 裸土合格块里真正转成土块的比例
// K5 项（按块取图集的笔触层）：16 格 4x4 图集，每块按 id 稳定哈希取一格 + 90° 旋转。
// 图集是 1024x1024 的 R8（1 MiB），格内可平铺；跨格不可平铺，靠 1.5 texel 内缩避开。
uniform sampler2D zone_atlas : filter_linear, repeat_disable;
uniform float zone_atlas_on = 0.0;       // 0 = 关（生产默认）
uniform float zone_atlas_amt = 0.35;     // 笔触强度（0 = 不动，1 = 全量）
uniform float zone_atlas_texel = 0.00097656; // 1/1024，用于格内内缩
// K6 直角递归拼块（2026-11-11）：2026-11-11 定稿为生产默认（见 GDScript 侧同名变量）。
// 几何：zone_rect_cell 格 → 每格按稳定哈希决定一级切轴（横/竖）与切点 30~70%，
// 两半再各自决定是否二级切（切轴强制垂直于一级，避免 1:4 细条）。
// 所有边轴对齐、角 90°，交点天然是 T 形三岔；没有 p-范数、没有权重（加权会把边弯成弧）。
uniform float zone_rect_on = 1.0;      // 0 = 关（整段退回 Voronoi 拼贴，kill switch）
uniform float zone_rect_cell = 6.0;    // 基底格宽（米），平均块面积 ≈ cell²/(2+2·p2)
uniform float zone_rect_split2 = 0.90; // 二级切概率（0 = 只切一层）
// 手绘手感（K7）：把求值坐标沿两层 vnoise 轻微揉弯，块边不再是机器直线。
// 幅度单位是「米」，典型 0.10~0.20：长边出现 1~2 cm 级起伏、局部倾斜 5~15°、直角磨出小折点。
// 台阶 / 断点 / 三岔仍由递归单刀切本身给出，噪声只负责「不像 CAD」，不伪造结构。
// 2026-11-11 定稿：生产默认 0——揉弯与「直线 + 锯齿」互斥，已停用（保留参数供回退）。
uniform float zone_rect_warp = 0.0;    // 揉弯幅度（米，0 = 纯直线）
// K8 台阶挖边（2026-11-11）：判块坐标先量化到一格，块界成为横竖台阶（像素锯齿），
// 不引曲线、不做域扭曲。台阶步长是「世界米」，所以近看是台阶、远看会退化成噪点——
// 用 zone_rect_step_px 按像素足迹淡出：台阶在屏幕上不足这个像素数时逐步退回未量化坐标。
uniform float zone_rect_step = 0.04;     // 台阶步长（米，0 = 关）；定稿 4 cm
uniform float zone_rect_step_px = 2.0;   // 淡出中点（像素）：spx < 0.7×它 → 全关，> 1.3×它 → 全开
// 台阶要「横竖」，块界就不能同时是横竖——轴对齐的边量化到世界格点之后还是同一条直线。
// 所以加一个整体旋转（弧度，刚体旋转，不是揉弯）：块界的走向与量化格错开几度，
// 量化才会把这条斜边咬成台阶。0 = 不转（台阶等于没开）。
uniform float zone_rect_rot = 0.2443461;  // 14°
// 相邻同色避让（第十轮默认关）：1 = 旧行为（每块探 8 条边、最多顺移 4 次躲同色）。
uniform float zone_rect_avoid = 0.0;
// T-008 几何级纯色块（2026-11-13）：1 = 取色改成「大块定族、档按块定 + 邻接约束分配」。
// 只吃块 id / 块包围盒 / 语义族，不含 fp / fwidth，块色与距离无关。0 = 旧行为（逐位不变）。
uniform float zone_flat = 0.0;
// v13 块界曲线化（2026-11-18，用户：块状地面改圆滑曲线）：flat/rect 取块坐标的
// 两层正弦域扭曲，波长 18/7 m、幅度 1.2/0.5 m。只弯「取块坐标」——块界从直线变
// 缓和曲线，块内仍同块同色；T-032 图案层用自己的 6 m 网格（wpos），不受影响。
// CPU 侧 _fix_key_at 用同一条函数，草簇色/团族等查块与画面曲线边界一致。0 = 关（直边）。
uniform float zone_bnd_warp = 1.0;
// 岸线四带（2026-11-18 方向 2）：平色板把 _ground_color 烘焙的岸带盖掉了，
// 这里按世界高度把「水下 → 湿泥 → 干泥 → 泥草过渡」补回上屏。shores 色值取旧
// pal 四色整体提亮约 22%，与 v14 提亮后的平色板同亮度带。--shore=0 一键回退。
uniform float shore_on = 1.0;
uniform float water_y = -0.42;
// 冷地：地形 shader 在近景/远景环上都会跑；顶点色刷雪会被 shader 的草/苔层再染绿，
// 所以这里用世界坐标硬盖一层雪，保证碗壁和霜脂脚下不会出现绿三角。
uniform vec2 cold_center = vec2(0.0);
uniform float cold_snow_r = 0.0;
// 泉口湿砾石：和 GDScript 的 _cold_rim_wobble 用同一组系数，让暗环跟着水线走。
// 画在地形 shader 里而不是铺一层 mesh——薄片盖在 1 m 网格上会被地形三角戳穿，
// 就是「白纸屑」的来源（第三版实拍）。
uniform float cold_pool_r = 0.0;
uniform float cold_wet_w = 0.95;
// 玻璃原：只改地形材质，不生成任何构件。中心/半径从 world_gen 传入。
uniform vec2 glass_center = vec2(0.0);
uniform float glass_r = 0.0;
// 玻璃壳 9 个节点的半径（= 1 + 0.160·sin(2θ+0.7) + 0.070·sin(3θ−1.1) 在 θ=2πi/9 的采样）。
// 由 GDScript 一次性传入，片元侧只做查表 + 线性插值 —— 与地形切口的 _glass_r_eff 同源，
// 边缘不会错开；同时省掉每像素 4 次 sin（2026-12-11 性能优化）。
uniform float glass_node_r[10];
// 裂纹细节开关：0 = 只留玻璃底色与灰烬环（远景/低画质），1 = 全细节。
uniform float glass_detail = 1.0;
// 裂纹档位：0 = 两层碎块 + 断层（正式），1 = 只留主碎块层（省一层 Voronoi），2 = 只留断层。
uniform float glass_lod = 0.0;
// 平方距离早退开关：1 = 开（正式），0 = 退回改动前的逐像素全算（只用于对比测量）。
uniform float glass_early = 1.0;
uniform vec3 shore_under : source_color = vec3(0.300, 0.260, 0.190);
uniform vec3 shore_wet : source_color = vec3(0.239, 0.177, 0.124);
uniform vec3 shore_dry : source_color = vec3(0.327, 0.239, 0.161);
uniform vec3 shore_trans : source_color = vec3(0.378, 0.287, 0.195);
// T-031 / T-032 地面纹理补充（2026-11-17 / v9 2026-11-18）：轴对齐 6 m 超格 × 0.09375 m 格 × 64×64 模板。
// 细格每格 2 bit：0 不变 / 1 深一档 / 2 深两档（v9：2 只占斑芯，1 是外圈渐变晕）；
// 颜色 = 本块阶梯槽 − off1 / − off2，再乘 patch_cool 往冷色偏；只加深不抬亮。
// v8 起 off1 按超格哈希抖动为 2/3/4（30%/40%/30%），off2 = off1 + 3。
// patch_bits = 9 模板 × 256 个 int32（行优先、每字 16 格）+ 9 模板 × 64 个 int32 的
// 16×16 远景版（每格 = 4×4 细格 = 0.375 m；v9 值 3 = 浅一档），启动时一次性上传。
// 模板 0..4 = 散布斑（主池，2 大 3 小），5..8 = 碎点（点池）。
uniform float patch_on = 1.0;
// 土斑（2026-12-02）：世界空间贴花层。旧实现是 9000 个平圆盘模型，
// 俯视一眼就是「地上摆了圆片」；现在只在片元里算不规则 alpha，边缘 1–2 m 溶解，
// 颜色乘当地地面色，再叠一点点土色，避免整片变成同一块棕贴纸。
uniform float dirt_decal_on = 1.0;
uniform float dirt_decal_amt = 0.80;
uniform vec3 dirt_decal_tint = vec3(0.70, 0.575, 0.44);
// 泥滩（2026-12-02）：water_eye 前景那块褐色大斑以前只是底子泥地 + 顶点色，
// 起伏和绿地斑直接混在一起。这里单独一层：沿水线 0–3.6 m 的湿泥台，
// 自带细泥纹/干湿色阶，不再依赖顶点色是否恰好刷成棕色。
uniform float mudflat_on = 1.0;
uniform float mudflat_amt = 0.90;
// 兽径/踩实土带（2026-12-02）：不用贴图。把 64 段世界空间折线传进片元，
// 每个像素算到最近线段的距离，再做 1.2–2.5 m 宽 + 边缘噪声抖动的压实土带。
uniform float trail_on = 1.0;
// 低多边形方向：兽径压淡到只留一条浅色踩踏痕（默认 0.90 → clean 档 0.28）。
uniform float trail_amt = 0.90;
uniform vec4 trail_seg[64];
uniform float trail_w[64];
uniform int trail_n = 0;
// 陡坡/崖壁岩层色带（2026-12-02）：以前陡坡和缓坡吃同一套绿色顶点色，
// 整面崖壁就是一块均匀绿渐变。这里按世界 Y 做水平色带（层理），
// 用世界噪声把层线推弯，再压一条层间裂缝暗线。只在坡度大的地方出现。
uniform float strata_on = 1.0;
uniform float strata_band = 1.35;
uniform float strata_amt = 0.92;
uniform int patch_bits[2880];
// T-023 第二层（2026-11-15）：块级 k 疏密。0 = 关（默认）；16 m 粗格 ±1 档，不碰块表。
uniform float blockjit_on = 0.0;
// T-023 v8（2026-11-15）：容器坐标超椭圆芯。fc_mode 1 = v8、0 = v7 多芯折线（可回退）。
// 半径 = 容器面积比反算；深层与中层严格同心，线性比 √(面积比)；角向扰动 r·(1+A·cos(kθ+φ))。
uniform float fc_mode = 1.0;
uniform float fc_r1 = 3646.0;      // 中层基准半径（FIX）
uniform float fc_r2q = 4486.0;     // 深层/中层线性比 ×8192（√0.30）
uniform float fc_n = 3.0;          // 超椭圆阶数 2/3/4
uniform float fc_ampq = 983.0;     // 扰动幅度 A ×8192（0.12）
uniform float fc_k = 2.0;          // 角向频率 2/3
uniform float fc_guard = 0.0;      // 1 = 32 m 格界 1 块内不带层次（v7 守卫带口径）
uniform float fc_jit = 1.0;        // 层内基准 k 抖动：1=现状 0=关（层内固定档）2=只到格级
uniform float fc_jitcell = 6.0;    // 格级档的方格边长（米）
uniform float fc_jitclamp = 0.0;   // 1 = 跨格线把 base k 档差钳到 ≤1
uniform float fc_jitsmooth = 0.0;  // 1 = 格间平滑（四格心双线性插值后量化）
// T-008 v5（2026-11-14）：查表开关。1 = 查烘焙表（生产）；0 = 整数域纯哈希初值（只作对照）。
uniform float flat_bake_on = 1.0;
uniform float ground_noise_on = 0.0;
// T-024 中尺度插层：gn_mid_lam > 0 时在 190/70 m 之间再叠一层（波长米、权重），盐 104。
// 与 CPU 同式：分子加权和、分母 Σw（整体归一）。
uniform float gn_mid_lam = 0.0;
uniform float gn_mid_w = 0.0;
uniform float gn_mid_mode = 0.0;   // 0 = 整体归一（分母 +w）；1 = 保原比例（分母恒 3.7）
// 烘焙表（§2.7）：keys = RGBA8（32 位整数键按 4 字节原样拆开），vals = R8（fam<<4 | k）。
// 两张表槽位一一对应，开放寻址 4 探针双散列；slot = idx%W / idx/W。
uniform sampler2D flat_tbl_keys : filter_nearest, repeat_disable;
uniform sampler2D flat_tbl_vals : filter_nearest, repeat_disable;
uniform vec2 flat_tbl_size = vec2(512.0, 256.0);
// 整数旋转锚点（§2.4 方案 b）：xy = 锚点世界坐标（FIX 单位，int32 可精确表示），
// zw = 该锚点旋转后的商/余（base_q / base_r，r ∈ [0,4096)）。三者由 GDScript 逐区块写入。
uniform vec4 flat_anchor = vec4(0.0, 0.0, 0.0, 0.0);
uniform vec2 flat_anchor_o = vec2(0.0);
// T-008 v3 三族色带常量（索引 = zone_family_of：0 泥/湿、1 草甸、2 裸土/旱）。
// T-022 扩到 6 族（3 湿沼、4 雪原、5 沙原）。
// x = H（度），y = S；V = FLAT_O[f] + 0.018·(k − k_lo)，O 由 GDScript 侧色板同源。
uniform float flat_k_lo[6];      // 该族最小 k（泥 0 / 草 6 / 土 3 / 沼 0 / 雪 0 / 沙 0）
uniform float flat_k_hi[6];      // 该族最大 k（泥 6 / 草 12 / 土 9 / 沼 4 / 雪 4 / 沙 4）
// T-027：高程等高线兜底（只在 --ground-elev=1 时开）。近景块表已含同一条规则；
// 这一段负责表未命中的远景块（>150 m），让远处也按同一海拔档上色。
uniform float flat_elev_on = 0.0;
uniform sampler2D flat_elev_tex : filter_linear, repeat_disable;
uniform vec4 flat_elev_rect = vec4(0.0, 0.0, 0.0, 0.0);   // xy 原点，z/w = 1/size
uniform float flat_elev_cut[4];
uniform float flat_elev_off[6];
// 接缝倒角（K9，实验档，默认关）：只掰 NORMAL，不画任何颜色。
uniform float zone_bevel_w = 0.0;        // 倒角带宽（米）：0 = 关；试 0.04 / 0.08
uniform float zone_bevel_deg = 20.0;     // 倒角倾角（度）：试 20 / 35
uniform float zone_bevel_amt = 1.0;
// 缝渗染带（K11，实验档，默认关）：以草-草缝为中心向两侧各渗一段，带内叠斑驳图案。
// 与缝草互补——渗染带直接改块色（片元级，0 实例 / 0 贴图 / 0 生成时间），缝草是可选几何层。
//   0 = 关（kill switch）；1 = 深绿渗染；2 = 墨色渗染
uniform float zone_bleed = 0.0;
uniform float zone_bleed_w = 0.5;       // 总带宽（米）：0.5 / 0.9
uniform float zone_bleed_var = 0.40;    // 带宽沿缝方向扰动（±40%）
uniform float zone_bleed_amt = 0.85;    // 带心强度
uniform float zone_bleed_dbg = 0.0;     // 0 = 正常；1 = 带 mask；2 = A 侧；3 = B 侧（测量口径）
// 层叠板（K12，实验档，默认关）：把每块地当微微隆起的板，缝是两块板之间的浅槽。
// 只改 NORMAL——明暗全由光照算出来，不加暗线/亮边/颜色压深。
//   0 = 关（kill switch）；1 = 开
uniform float zone_slab = 0.0;
uniform float zone_slab_w = 0.5;        // 总带宽（米），与渗染带同宽
uniform float zone_slab_deg = 10.0;     // 坡面倾角（度）：10 / 16
uniform float zone_slab_sun = 1.0;      // 太阳高度衰减（正午 1，傍晚按 sin(elev) 降，留底）
uniform float zone_slab_dbg = 0.0;      // 1 = 带 mask（测量口径）
// 注意：这里没有接缝着色。块界只由相邻块的色差读出（用户明确否掉暗带/亮带/阴影）。
// 地形轮廓线（2026-11-10 B 项）：
// 判据是「几何法线的屏幕空间变化率 / 世界足迹」——单位是 1/m，叫曲率代理。
// 平地上法线恒定 ⇒ 恒为 0，一个像素都不画；只有坡面转折（台地边、崖脚、脊线）才非零。
// 明确不用高度等高带：那会变成等高线地图。
// 阈值实测标定（2026-11-10，probe_curv_stats.gd，单位 1/m）：
//   平地 p50=0.017 / p90=0.026 / p99=0.035；坡面折断处 p99=0.18、max=0.30
// 取 0.045：平地 p99=0.035 仍在阈值下，折断处（p99=0.18）才越线。
// 0.07 那版实测只在最陡的台地边给出一两条 3 px 的线（slope_b 变更像素 0.8%），
// 0.55 那版一个像素都不画（0.04%）。
// 地表四层（2026-11-10 C 项）：泥地 / 苔藓 / 小坑洼+压痕 / 草皮块。
// （原第五层「落叶」已退役：实测读成「土偏暖」而不是落叶，2026-11-10 砍掉，
//   bit 2 随之空出，不再有任何噪声或颜色成本。）
// 不新增贴图：颜色与凹凸全部来自程序化梯度噪声，共用一张 40~60 m 低频遮罩。
// 逐顶点辅助场（湿 / 树冠 / 石根）走 UV 与 UV2（见 _build_chunk_terrain）。
//   ground_layers = 0 一键回退到「只有 8 m 颗粒 + 两层法线」的旧画面
//   layer_bits 位掩码：1 泥地 4 苔藓 8 坑洼+压痕 16 草皮块（出图单选；默认 29）
uniform float ground_layers = 1.0;
uniform float layer_bits = 29.0;
// 三层（坑洼/压痕、草皮块、苔藓）的整体强度倍率（2026-11-10 E 项）。
// 1.0 = 收一档后的默认；--ground-gain=1.45 可退回上一轮的强纹理观感（泥地不受影响）。
uniform float layer_gain = 1.0;
uniform vec2 spawn_xz = vec2(2049.0, 1274.0);

// 云影（2026-12-05）：与草/植被 shader 里的 cloud_shadow **逐字相同**，
// 两边必须同步改，否则云影会在草和地面的交界处断开。
uniform float cloud_shadow_str = 0.36;
const float CLOUD_WAVELEN = 20.0;
float cloud_shadow(vec3 wp) {
	if (cloud_shadow_str < 0.001) { return 1.0; }
	vec2 p = wp.xz / CLOUD_WAVELEN;   // 2026-12-08：云影时间项已钉死（缺陷 3）
	vec2 q = p + 0.35 * vec2(sin(p.y * 2.3 + 1.7), sin(p.x * 1.9 - 0.6));
	float n = sin(q.x * 2.1 + 0.4) * cos(q.y * 1.7 - 1.1);
	n += 0.55 * sin(q.x * 4.3 - q.y * 3.1 + 2.2);
	n = n * 0.5 + 0.5;
	// n 集中在 0.5±0.2（两个 sin 的和，std≈0.2）。阈值定在 0.62 起、0.90 满：
	// 实测阈值 0.30 时 69% 地面都在云影里、画面发闷；0.62 时暗区约四成。
	return 1.0 - cloud_shadow_str * smoothstep(0.62, 0.90, n);
}
varying vec3 wpos;
varying vec3 wnorm;    // 世界法线：地形语义配色（坡向）用
// 地形语义配色（2026-12-05 方案第 2 条）：地面颜色跟着**地形语义**走，不跟噪声。
//   坡向：阳坡暖黄绿、背阴坡冷青绿 —— 玩家读得出"这块地朝阳、那块地背阴"；
//   海拔：高处干燥偏黄、低处润泽偏绿。
// 湿度维度已经在 vaux.x（顶点色烘焙）里，不重复做。
uniform float sem_aspect = 0.55;
uniform float sem_alt = 0.45;
uniform vec2 alt_range = vec2(0.0, 80.0);
uniform vec3 sun_dir_w = vec3(0.55, 0.62, 0.56);
void terrain_semantic(inout vec3 c, vec3 wp, vec3 nw) {
	vec3 n = normalize(nw);
	// 坡度门槛 0.015→0.14：平地不参与（否则整片平地的坡向是噪声）
	float slope = smoothstep(0.015, 0.14, 1.0 - n.y);
	float asp = dot(n.xz, normalize(sun_dir_w.xz));   // >0 朝阳
	float k = slope * asp;
	// 雪线以上（2026-12-06）：阳坡不染暖黄 —— 雪面染暖会读成苔绿/沙黄；
	// 只留一档亮，背阴坡照旧压冷蓝（雪在阴影里本来就是蓝的）。
	float sn = smoothstep(76.0, 102.0, wp.y);
	c *= mix(vec3(1.0), mix(vec3(1.12, 1.02, 0.78), vec3(1.10, 1.08, 1.04), sn),
			max(k, 0.0) * sem_aspect);
	c *= mix(vec3(1.0), vec3(0.86, 0.98, 1.12), max(-k, 0.0) * sem_aspect);
	float a = smoothstep(alt_range.x, alt_range.y, wp.y);
	c *= mix(vec3(1.0), mix(vec3(1.08, 0.99, 0.84), vec3(1.0), sn), a * sem_alt);
	c *= mix(vec3(1.0), vec3(0.93, 1.00, 1.06), (1.0 - a) * sem_alt * 0.6);
}
varying float vcrev;   // 逐顶点曲率代理（1/m，烘焙在 UV2.x）：见 _build_chunk_terrain
varying vec4 vaux;     // x=湿 y=树冠 z=石根（烘焙在 UV2.y / UV.xy）
varying float vshore;  // 离水距离 / 10 m（烘焙在顶点色 alpha）：0=贴水，1=离水 ≥10 m

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// 分区纯色（I 项）用：格点抖动。同一个格点永远得到同一偏移 ⇒ 同帧 A/B、回放、存档都稳定。
vec2 hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

// ---------------- 直角递归拼块（K6，2026-11-11） ----------------
// 输入：q = 基底格坐标（整数格），f = 格内归一坐标 [0,1)。
// 输出：返回块 id（稳定哈希）；de = 到块边距离（米）；bb0/bb1 = 块的世界 xz 包围盒。
// 一级切：哈希定切轴（横切 = 沿 y 切、竖切 = 沿 x 切）与切点 0.30~0.70。
// 二级切：两半各自按哈希决定切/不切，切轴强制垂直于一级（同向连切会出 1:4 细条）。
// 最小边长 = 0.30 × cell（cm=6 时 1.8 m），长宽比上限 0.7/0.3 = 2.33，天然没有细条。
float rect_core(vec2 q, vec2 f, out float de, out vec2 bb0, out vec2 bb1, out float lvl) {
	float cm = max(zone_rect_cell, 2.0);
	float p2 = clamp(zone_rect_split2, 0.0, 1.0);
	float s1 = 0.30 + 0.40 * hash12(q + vec2(71.0, 137.0));
	bool xax = hash12(q + vec2(13.0, 29.0)) < 0.5;
	float u = xax ? f.x : f.y;
	float v = xax ? f.y : f.x;
	float hi1 = u > s1 ? 1.0 : 0.0;
	float hs = hash12(q + vec2(211.0, 59.0) + vec2(hi1 * 0.5, hi1 * 0.25));
	float s2 = 0.30 + 0.40 * hash12(q + vec2(307.0, 173.0) + vec2(hi1 * 0.5, hi1 * 0.25));
	float cut2 = hs < p2 ? 1.0 : 0.0;
	float si2 = v > s2 ? 1.0 : 0.0;
	// 只在不切的一半里，si2 不参与块 id —— 否则「没切」的那半会被染成两块不同颜色，
	// 但几何上并没有缝（de 仍按整半算），读成「颜色变了却没有缝」。
	float sid = si2 * cut2;
	float ulo = hi1 > 0.5 ? s1 : 0.0;
	float uhi = hi1 > 0.5 ? 1.0 : s1;
	float vlo = (cut2 > 0.5 && si2 > 0.5) ? s2 : 0.0;
	float vhi = (cut2 > 0.5 && si2 < 0.5) ? s2 : 1.0;
	// 块 id：格号 + 一级半区 + 二级半区（偏移都在 (0,1) 内，不会和邻格撞键）。
	float bid = hash12(vec2(q.x + hi1 * 0.5 + sid * 0.25, q.y + hi1 * 0.75 + sid * 0.125));
	de = min(min(u - ulo, uhi - u), min(v - vlo, vhi - v)) * cm;
	vec2 lo = xax ? vec2(ulo, vlo) : vec2(vlo, ulo);
	vec2 hi = xax ? vec2(uhi, vhi) : vec2(vhi, uhi);
	bb0 = (q + lo) * cm;
	bb1 = (q + hi) * cm;
	lvl = cut2;   // T-008：0 = 大块（未二级切），1 = 小块
	return bid;
}

// ==================== T-008 v5：纯整数域分块与键 ====================
// 规格 §2.3–§2.5：块身份只由 (qx,qy,hi1,sid) 四个整数决定；键只走 ^ + * << >>。
// 坐标换算唯一入口 = flat_key_at 里的 IX = int(floor(w32 * 256.0))；
// 边界按 floor 语义裁定，等号归坐标较大一侧。除此之外整条键路径没有任何浮点。
const int IFIX = 256;        // 1 m = 256 单位（3.906 mm）
const int ICELL = 1536;      // 基底格 = 6 m
const int ICELL_LO = 461;    // 0.30 × 1536 = 460.8 → 461（最小边 1.8008 m ≥ 1.8）
const int ICELL_HI = 1075;   // 0.70 × 1536 = 1075.2 → 1075（1075/461 = 2.332 ≤ 2.33）
const int IROT_C = 3974;     // round(cos14° × 2^12)
const int IROT_S = 991;      // round(sin14° × 2^12)

// 整数混合器（任务单 §2.3 参考实现，全 uint32）。GDScript 侧逐行同式。
uint ihash(uint x) {
	x ^= x >> 16u; x *= 0x7FEB352Du;
	x ^= x >> 15u; x *= 0x846CA68Bu;
	x ^= x >> 16u;
	return x;
}

// 整数 floor 除法：GLSL 的 / 对负数向零截断，块划分要向下取整。
int iflr(int a, int b) {
	return a >= 0 ? a / b : -(((-a) + b - 1) / b);
}

// 世界 → 旋转后整数坐标。锚点由 GDScript 逐区块写入，公式恒等：
//   base_q + floor((base_r + local) / 4096) == floor(global / 4096)
// 结果与锚点选取无关（分片只是为了 int32 不溢出）。
void irot(int ix, int iy, out int rx, out int ry) {
	int lx = ix - int(flat_anchor_o.x);
	int ly = iy - int(flat_anchor_o.y);
	rx = int(flat_anchor.x) + iflr(int(flat_anchor.y) + lx * IROT_C - ly * IROT_S, 4096);
	ry = int(flat_anchor.z) + iflr(int(flat_anchor.w) + lx * IROT_S + ly * IROT_C, 4096);
}

// 整数域两级切分（§2.4）：一级切轴 = hc 最低位，切点 = 461 + (hc>>8)%614；
// 二级切概率 90%，切轴强制垂直一级。q = 基底格，hi1/sid = 两级半区，
// b0/b1 = 旋转坐标下的块矩形（FIX 单位）。返回 32 位整数键（0 映射到 1，空槽哨兵是 0）。
uint iblock(int rx, int ry, out ivec2 q, out int hi1, out int sid,
		out ivec2 b0, out ivec2 b1) {
	q = ivec2(iflr(rx, ICELL), iflr(ry, ICELL));
	int ux = rx - q.x * ICELL;
	int uy = ry - q.y * ICELL;
	uint hc = ihash(uint(q.x) * 0x9E3779B1u ^ uint(q.y));
	bool xax = (hc & 1u) == 0u;          // 0 = 竖切（沿 u=x 切）
	int u = xax ? ux : uy;
	int v = xax ? uy : ux;
	int s1 = ICELL_LO + int((hc >> 8u) % 614u);
	hi1 = u >= s1 ? 1 : 0;               // 等号归高档一侧
	uint h1 = ihash(hc + uint(hi1));
	bool cut2 = true;                    // v5.1：生产 split2 = 1.00，每个一级半区必切
	int s2 = ICELL_LO + int((h1 >> 9u) % 614u);
	int si2 = v >= s2 ? 1 : 0;
	sid = cut2 ? si2 : 0;
	int ulo = hi1 == 1 ? s1 : 0;
	int uhi = hi1 == 1 ? ICELL : s1;
	int vlo = (cut2 && si2 == 1) ? s2 : 0;
	int vhi = (cut2 && si2 == 0) ? s2 : ICELL;
	b0 = ivec2(q.x * ICELL + (xax ? ulo : vlo), q.y * ICELL + (xax ? vlo : ulo));
	b1 = ivec2(q.x * ICELL + (xax ? uhi : vhi), q.y * ICELL + (xax ? vhi : uhi));
	uint k = ihash(ihash(hc + uint(hi1)) + uint(sid));
	return k == 0u ? 1u : k;
}

// 世界坐标 → 整数键（唯一换算入口）。b0/b1 只给下游几何用，不参与键。
uint flat_key_at(vec2 wxz, out ivec2 b0, out ivec2 b1) {
	int ix = int(floor(wxz.x * 256.0));
	int iy = int(floor(wxz.y * 256.0));
	int rx;
	int ry;
	irot(ix, iy, rx, ry);
	ivec2 q;
	int hi1;
	int sid;
	return iblock(rx, ry, q, hi1, sid, b0, b1);
}

// 表取（§2.7）：开放寻址 4 探针双散列。返回 1 = 命中（val = fam<<4 | k），0 = 未命中。
// 空槽（四字节全 0）即终止——插入用同一探针序列，且从不删除，所以停在这里是安全的。
int flat_tbl_fetch(uint key, out int val) {
	int w = int(flat_tbl_size.x);
	int cap = w * int(flat_tbl_size.y);
	uint h1 = key % uint(cap);
	uint h2 = (ihash(key ^ 0x27D4EB2Fu) % uint(cap)) | 1u;
	uint b0 = key & 255u;
	uint b1 = (key >> 8u) & 255u;
	uint b2 = (key >> 16u) & 255u;
	uint b3 = (key >> 24u) & 255u;
	for (int i = 0; i < 4; i++) {
		int slot = int((h1 + uint(i) * h2) % uint(cap));
		ivec2 ip = ivec2(slot % w, slot / w);
		vec4 c = texelFetch(flat_tbl_keys, ip, 0);
		uint c0 = uint(c.r * 255.0 + 0.5);
		uint c1 = uint(c.g * 255.0 + 0.5);
		uint c2 = uint(c.b * 255.0 + 0.5);
		uint c3 = uint(c.a * 255.0 + 0.5);
		if (c0 == 0u && c1 == 0u && c2 == 0u && c3 == 0u) {
			return 0;
		}
		if (c0 == b0 && c1 == b1 && c2 == b2 && c3 == b3) {
			val = int(texelFetch(flat_tbl_vals, ip, 0).r * 255.0 + 0.5);
			return 1;
		}
	}
	return 0;
}

// 邻块采样用的「只求 id」版本（不关心距离/包围盒）。
// K8：台阶档在邻块采样里也要走同一套「量化 + 旋转」，否则邻块会按「没台阶的边界」判，
// 取色压制与实际可见的台阶边不一致。揉弯不在这里做（8 次采样 × 4 次 vnoise 太贵），
// 与揉弯档的历史口径一致。
float rect_bid_at(vec2 wxz, float step_m, float rca, float rsa) {
	float cm = max(zone_rect_cell, 2.0);
	vec2 ws = wxz;
	if (step_m > 0.001) {
		ws = floor(ws / step_m) * step_m;
	}
	if (abs(rca) < 0.9999 || abs(rsa) > 0.0001) {
		ws = vec2(ws.x * rca - ws.y * rsa, ws.x * rsa + ws.y * rca);
	}
	vec2 q = floor(ws / cm);
	float de;
	vec2 b0;
	vec2 b1;
	float lv;
	return rect_core(q, ws / cm - q, de, b0, b1, lv);
}

// 块 id → 色号。「相邻同色避让」保留但默认关（zone_rect_avoid=0）：
// 开启时才探 4 条边外侧各 2 个采样点（覆盖 T 形三岔）的邻块基色，撞色时只让
// 「优先级低」的一方顺移一位。关掉后每块只付 1 次 hash（省 8 次 rect_bid_at）。
int rect_pick(float bid, vec2 bb0, vec2 bb1, float step_m, float rca, float rsa) {
	int n = max(int(zone_pal_n), 2);
	float prio = hash12(vec2(bid * 5.71, 2.33));
	int ci = int(floor(hash12(vec2(bid * 17.0, 3.0) + vec2(41.0, 7.0))
			* float(n) - 1e-4)) % n;
	if (zone_rect_avoid < 0.5) {
		return ci;
	}
	int nb[8];
	float nbp[8];
	for (int i = 0; i < 8; i++) {
		nb[i] = -1;
		nbp[i] = 0.0;
	}
	float eps = max(0.02, zone_rect_step * 1.05);   // 出边：默认 2 cm；台阶档要跨过一整格
	for (int e = 0; e < 4; e++) {
		for (int t = 0; t < 2; t++) {
			float s = t == 0 ? 0.30 : 0.70;
			vec2 sp;
			if (e == 0) {
				sp = vec2(mix(bb0.x, bb1.x, s), bb0.y - eps);
			} else if (e == 1) {
				sp = vec2(mix(bb0.x, bb1.x, s), bb1.y + eps);
			} else if (e == 2) {
				sp = vec2(bb0.x - eps, mix(bb0.y, bb1.y, s));
			} else {
				sp = vec2(bb1.x + eps, mix(bb0.y, bb1.y, s));
			}
			float nbid = rect_bid_at(sp, step_m, rca, rsa);
			if (abs(nbid - bid) > 1e-6) {
				int k = e * 2 + t;
				nb[k] = int(floor(hash12(vec2(nbid * 17.0, 3.0) + vec2(41.0, 7.0))
						* float(n) - 1e-4)) % n;
				nbp[k] = hash12(vec2(nbid * 5.71, 2.33));
			}
		}
	}
	for (int k = 0; k < 4; k++) {
		bool hit = false;
		for (int i = 0; i < 8; i++) {
			if (nb[i] == ci && prio < nbp[i] - 1e-6) {
				hit = true;
			}
		}
		if (!hit) {
			break;
		}
		ci = (ci + 1) % n;
	}
	return ci;
}

// 分区纯色的「偏好色」与「着色优先级」：都只吃格子 id，所以块内恒定。
// J 项改成「族内偏好」：给定色族 f（-1 = 均质，整块色板），在该族的连续色段里
// 用同一个哈希取一个起点。均质时 st=0 / ln=zone_pal_n，与旧版 8 色逐位一致。
int zone_fam_start(int f) {
	if (f <= 0) {
		return 0;
	}
	if (f == 1) {
		return int(zone_fam.x);
	}
	if (f == 2) {
		return int(zone_fam.x + zone_fam.y);
	}
	// T-008：zone_fam.w = 0 时 f=3（裸土）与 f=2（旱）共用同一段色板。
	if (zone_fam.w < 0.5) {
		return int(zone_fam.x + zone_fam.y);
	}
	return int(zone_fam.x + zone_fam.y + zone_fam.z);
}

int zone_fam_len(int f) {
	// 只有 f < 0（未启用语义，均质色板）才返回整板；f == 0 是合法族。
	// 旧版写 f <= 0，导致 fam0（湿/林下，视场里占 42%）退化成「8 色随便取」，
	// 语义档的色族绑定对它完全没生效——土黄/灰褐会落到湿地块上。
	if (f < 0) {
		return int(zone_pal_n);
	}
	if (f == 0) {
		return int(zone_fam.x);
	}
	if (f == 1) {
		return int(zone_fam.y);
	}
	if (f == 2) {
		return int(zone_fam.z);
	}
	// T-008：f=3 与 f=2 共用一段（zone_fam.w = 0）。
	if (zone_fam.w < 0.5) {
		return int(zone_fam.z);
	}
	return int(zone_fam.w);
}

int zone_pref_f(vec2 id, int f) {
	int st = zone_fam_start(f);
	int ln = zone_fam_len(f);
	ln = ln < 1 ? 1 : ln;
	return st + int(floor(hash12(id + vec2(17.0, 91.0)) * float(ln) - 1e-4));
}

// 尺寸分层权重：t^1.5 ⇒ 多数点接近 0.6~1.0，少数点被推到 1.7。
// 权重是「乘性」的（d / w²），所以面积 ≈ w² × 格宽²；zone_size 从 0 放开。
float zone_weight(vec2 id) {
	float t = hash12(id + vec2(53.0, 71.0));
	float w = 0.60 + 1.10 * pow(t, 1.5);
	return mix(1.0, w, zone_size);
}

// 语义色族（3 族）：只吃块心（site）位置，因此块内恒定。
// 语义场烘焙口径（GDScript _bake_zone_sem）：
//   R = 归一化高度 (h + 6) / 90   G = 湿度 _quick_wet   B = 坡度 tan/60°   A = 树冠密度
// 规则从「干/高/陡」往「湿/林下」判定，最后一个分支是草甸。
// 3 族而不是 4 族：色族太少会连片，太多会让每族只剩 1 个色（相邻必撞）。
int zone_family_of(vec2 id) {
	if (zone_sem < 0.5) {
		return -1;
	}
	// 采样点必须与主循环里的站点公式完全一致（J 项修正）：
	// 旧版写的是 (id + hash22(id))，少了 +0.5，也没乘 zone_jit，和真实站点最多差
	// 0.5+0.75 格（7.5 m 格时约 9 m）——等于按「隔壁块」的地形选色族，
	// 干坡上的块会拿到草甸色。warp 项不追（幅度 ≤0.45 格，且只影响块界形状）。
	vec2 sw = (id + 0.5 + (hash22(id) - 0.5) * zone_jit) * max(zone_cell, 0.5);
	vec2 uv = (sw - zone_sem_rect.xy) * zone_sem_rect.zw;
	vec4 s = texture(zone_sem_tex, clamp(uv, vec2(0.002), vec2(0.998)));
	// 裸土族（K 项，默认关）：判据只用已有的语义通道，不新增贴图/噪声——
	// 「干 + 无树荫」的块按块 id 哈希抽一部分转成土块。参考图的褐色块恰好
	// 出现在开阔无荫处，而林下与湿处始终是绿的；这样能在零额外采样成本下
	// 复现「土块跟着地表覆盖走」的关系（代价：这是视觉抽签，不是真裸土场）。
	if (zone_soil > 0.5 && s.g < 0.47 && s.a < 0.36) {
		if (fract(hash12(id + vec2(29.0, 113.0)) + 0.37) < zone_soil_frac) {
			return 3;   // 裸土：红褐 / 深褐
		}
	}
	if (s.b > 0.52 || s.r > 0.56 || s.g < 0.34) {
		return 2;   // 陡坡 / 高地 / 旱：土黄、赭、灰褐
	}
	if (s.g > 0.78) {
		return 0;   // 湿 / 林下：只留真湿沼级；0.60~0.78 的低地草甸走草族，别烘成泥褐
	}
	return 1;       // 草甸：草绿、橄榄、浅灰绿
}

// T-022 f3 湿沼：先查 marsh 掩膜（CPU 逐像素算 wet/水位/河内三条件烘成 R8），
// 命中直接 f3；否则回落 zone_family_of。与 CPU `_flat_over_cpu` 同式同采样点。
// T-023 步1-A：窗边缘权重，与 GDScript 的 _sem_edge_w 同式（r ≤0.80 → 1，≥0.96 → 0）。
// f4/f5 掩膜必须乘它：窗外 uv 被钳到边缘 texel，否则远坡会被整片染成雪/沙。
float sem_edge_w(vec2 sw) {
	vec2 c = zone_sem_rect.xy + 0.5 / zone_sem_rect.zw;
	vec2 d = abs(sw - c);
	float r = max(d.x, d.y) * zone_sem_rect.z * 2.0;
	if (r <= 0.80) { return 1.0; }
	if (r >= 0.96) { return 0.0; }
	float t = (r - 0.80) / 0.16;
	return 1.0 - t * t * (3.0 - 2.0 * t);
}

// 覆盖族（f3 湿沼 / f4 雪原 / f5 沙原）：按**块心**判一次。
// 旧版按 6 m 基底格心判，一个格里的 4 个 1.5~3 m 块共用一族 ⇒ 雪缘/沙缘被量化到 6 m 网格
// （30 m 机位下齿宽 60+ px，读起来像贴了一张低分辨率贴图）。
// 现在基族仍按基底格心（f0/f1/f2 的分布一个块都不动），三个覆盖族按块心采样掩膜；
// 结果随族写进块表（fam << 4 | k），块内恒定 ⇒ 族界线必然落在块界上。
// T-023 步4b（2026-11-15 裁定）：f4/f5 用**块心 ±0.5 m 双采样一致**才认族，
// 清掉掩膜等值线上「块心恰在雪/沙侧」的孤立单块。off = 采样臂（世界坐标，块长轴方向）。
// f3 marsh 仍单点：T-022 已验收口径，不并入本单。
float sem_texel(sampler2D tex, vec2 sw) {
	vec2 uv = clamp((sw - zone_sem_rect.xy) * zone_sem_rect.zw, vec2(0.002), vec2(0.998));
	return texture(tex, uv).r;
}

// 双线性版：zone_dry_tex 是 nearest 的 256² 掩膜，直接单点取会在 4~6 m 的 texel
// 边界上留下直角台阶。平涂色图已经把块色去掉，剩下这一层干地掩膜必须自己变连续：
// 四个 texel 手动做双线性，干/草交界变成 4 m 内的渐变，而不是一排台阶。
float sem_texel_lin(sampler2D tex, vec2 sw) {
	vec2 uv = clamp((sw - zone_sem_rect.xy) * zone_sem_rect.zw, vec2(0.002), vec2(0.998));
	vec2 ts = vec2(textureSize(tex, 0));
	vec2 p = uv * ts - 0.5;
	vec2 i = floor(p);
	vec2 f = p - i;
	vec2 a = (i + 0.5) / ts;
	vec2 b = (i + 1.5) / ts;
	float t00 = texture(tex, vec2(a.x, a.y)).r;
	float t10 = texture(tex, vec2(b.x, a.y)).r;
	float t01 = texture(tex, vec2(a.x, b.y)).r;
	float t11 = texture(tex, vec2(b.x, b.y)).r;
	return mix(mix(t00, t10, f.x), mix(t01, t11, f.x), f.y);
}

bool sem_dup(sampler2D tex, vec2 sw, vec2 off) {
	if (dot(off, off) < 1e-6) {
		return sem_texel(tex, sw) > 0.5;
	}
	return sem_texel(tex, sw - off) > 0.5 && sem_texel(tex, sw + off) > 0.5;
}

int zone_over_family(vec2 sw, vec2 off) {
	if (zone_marsh_on > 0.5) {
		if (sem_texel(zone_marsh_tex, sw) > 0.5) {
			return 3;
		}
	}
	// T-023 步3 f4 雪原：marsh 之后、沙原之前（与 CPU 同序）。
	if (zone_snow_on > 0.5) {
		if (sem_dup(zone_snow_tex, sw, off) && sem_edge_w(sw) > 0.5) {
			return 4;
		}
	}
	// T-023 步4 f5 沙原。
	if (zone_dry_on > 0.5) {
		if (sem_dup(zone_dry_tex, sw, off) && sem_edge_w(sw) > 0.5) {
			return 5;
		}
	}
	return -1;
}

// ============ T-008 v5.7：三族色带 + 方案 C 纯函数场（C3b） ============
// 规则（单子 §0.5）：
//   族只决定 H/S 与 k 段；V = 0.316 + 0.012·k_lo + 0.018·(k − k_lo)，k ∈ k_lo..k_lo+4。
//   块色只由块心位置与族决定：无初值场、无轮数、不看邻居、不看区块边界 ⇒ 同 key 同值。
//   生成期已把 k 写进烘焙表，shader 只查表；未命中兜底用同一支场（下面四个函数）。
// v5.7：未命中时用块心（rb0 与 rb1 的中点）取场，与生成期同一点，颜色不跳。
float flat_hsh(int ix, int iz, uint sc) {
	uint n = uint(ix) * 374761393u + uint(iz) * 668265263u + sc;
	n = (n ^ (n >> 13u)) * 1274126177u;
	return float((n ^ (n >> 16u)) & 0xFFFFFFu) / 16777215.0;
}

float flat_vnoise(vec2 p, float lam, uint sc) {
	vec2 g = p / lam;
	vec2 fl = floor(g);
	ivec2 i = ivec2(fl);
	vec2 f = g - fl;
	vec2 s = f * f * (3.0 - 2.0 * f);
	float a = flat_hsh(i.x, i.y, sc);
	float b = flat_hsh(i.x + 1, i.y, sc);
	float c = flat_hsh(i.x, i.y + 1, sc);
	float d = flat_hsh(i.x + 1, i.y + 1, sc);
	return (a + (b - a) * s.x) * (1.0 - s.y) + (c + (d - c) * s.x) * s.y;
}

float flat_field_u(vec2 p) {
	vec2 w = p + vec2(flat_vnoise(p, 70.0, 2708639333u) - 0.5,
			flat_vnoise(p, 70.0, 978099737u) - 0.5) * 16.0;
	return flat_vnoise(w, 22.0, 3862332397u);
}

int flat_step_cell(vec2 q) {
	return clamp(int(floor(flat_field_u(q) * 4.0 + 0.5)), 0, 4);
}

// 6 m 格点（cell 边长的整数倍，非格心）→ raw 档（与 CPU _flat_step_pt 同式）
int flat_step_pt(int ix, int iz) {
	vec2 q = vec2(float(ix), float(iz)) * fc_jitcell;
	return flat_step_cell(q);
}

// 格间平滑：对周围 6 m 格点四角双线性插值后再量化（与 CPU _flat_step_bilin 同式）
int flat_step_bilin(vec2 p) {
	vec2 g = p / fc_jitcell;
	vec2 fi = floor(g);
	vec2 f = g - fi;
	int ix = int(fi.x);
	int iz = int(fi.y);
	float a = float(flat_step_pt(ix, iz));
	float b = float(flat_step_pt(ix + 1, iz));
	float c = float(flat_step_pt(ix, iz + 1));
	float d = float(flat_step_pt(ix + 1, iz + 1));
	float u = (a + (b - a) * f.x) * (1.0 - f.y) + (c + (d - c) * f.x) * f.y;
	return clamp(int(floor(u + 0.5)), 0, 4);
}

int flat_k_field(vec2 p, int kl) {
	if (fc_jit < 0.5) {
		return kl;
	}
	if (fc_jitsmooth > 0.5) {
		return kl + flat_step_bilin(p);
	}
	int st;
	if (fc_jit > 1.5) {
		vec2 q = floor(p / fc_jitcell) * fc_jitcell + vec2(fc_jitcell * 0.5);
		st = flat_step_cell(q);
		if (fc_jitclamp > 0.5) {
			int a = flat_step_cell(q - vec2(fc_jitcell, 0.0));
			int b = flat_step_cell(q + vec2(fc_jitcell, 0.0));
			int c = flat_step_cell(q - vec2(0.0, fc_jitcell));
			int d = flat_step_cell(q + vec2(0.0, fc_jitcell));
			int lo = max(max(a, b), max(c, d)) - 1;
			int hi = min(min(a, b), min(c, d)) + 1;
			if (lo <= hi) {
				st = clamp(st, lo, hi);
			} else {
				// 邻格自身已越 2 档（场有断崖）：取五格中位（CPU 同式）
				int t;
				if (a > b) { t = a; a = b; b = t; }
				if (c > d) { t = c; c = d; d = t; }
				if (a > c) { t = a; a = c; c = t; }
				if (b > d) { t = b; b = d; d = t; }
				if (b > c) { t = b; b = c; c = t; }
				st = clamp(st, b, c);
			}
		}
	} else {
		st = flat_step_cell(p);
	}
	return kl + clamp(st, 0, 4);
}

// v5.7：未命中兜底用块心（rb0 与 rb1 的中点）取场，与生成期同一点，颜色不跳。
int flat_k_block(vec2 b0, vec2 b1, int kl) {
	return flat_k_field((b0 + b1) * 0.5, kl);
}

// T-024：多尺度值噪声分档（与 CPU _flat_noise_st 同式：2.2/1.0/0.5、λ 190/70/22、盐 101/102/103，
// 中尺度可选 gn_mid_lam / gn_mid_w、盐 104，整体归一；5–95 分位 0.1919/0.6778 拉伸）。
// 未命中兜底与生成期同点同式，同 key 同值。
int flat_noise_st(vec2 p) {
	float v = (2.2 * flat_vnoise(p, 190.0, 101u)
			+ 1.0 * flat_vnoise(p, 70.0, 102u)
			+ 0.5 * flat_vnoise(p, 22.0, 103u));
	float ws = 3.7;
	if (gn_mid_lam > 0.0 && gn_mid_w > 0.0) {
		v += gn_mid_w * flat_vnoise(p, gn_mid_lam, 104u);
		if (gn_mid_mode < 0.5) {
			ws += gn_mid_w;
		}
	}
	v /= ws;
	float c = clamp((v - 0.1919) * 2.058, 0.0, 1.0);
	return clamp(int(floor(c * 5.0)), 0, 4);
}

// 色板下标：族 × 22 档（9 暗阶 + 13 主阶，T-032 起）。
// 主档 k 落在槽 9..21，槽 9 = 本族 k_lo 的色；暗阶 d 落在 槽 9−d（0..8）。
// 整条阶梯 V 均匀按 FLAT_STEP_V 递减，所以「槽 − 4 / − 9」就是稳定的深一档 / 深两档。
int flat_pal_idx(int fam, int k) {
	return fam * 22 + 9 + (k - int(flat_k_lo[fam]));
}

// D-1（2026-11-18）：图案色往冷色偏（hue-shift 画法）——暗部少红多蓝，越深偏得越多。
// 只乘通道不做真色相旋转：绿族 max 通道是 G，V 不变；土/沙族红通道略降，
// 等于多暗 3%，与「暗部偏冷」同一方向。amt：浅档 0.45 / 深档 0.85 / 远景浅 0.30。
vec3 patch_cool(vec3 c, float amt) {
	return mix(c, c * vec3(0.90, 1.00, 1.14), amt);
}

// T-031（2026-11-17）/ v7（2026-11-18）：深色块模板取值。模板 64×64 格（0.09375 m），
// 每格 2 bit，行优先；rot = 0..3 为顺时针 90° 旋转，mir = 1 左右镜像。只返回 0/1/2。
int patch_level(ivec2 lc, int tpl, int rot, int mir) {
	ivec2 p = lc;
	if (mir > 0) {
		p.x = 63 - p.x;
	}
	if (rot == 1) {
		p = ivec2(p.y, 63 - p.x);
	} else if (rot == 2) {
		p = ivec2(63 - p.x, 63 - p.y);
	} else if (rot == 3) {
		p = ivec2(63 - p.y, p.x);
	}
	int idx = p.y * 64 + p.x;
	uint wv = uint(patch_bits[tpl * 256 + (idx >> 4)]);
	return int((wv >> uint((idx & 15) * 2)) & 3u);
}

// T-031 远景版：同一模板的 16×16 均值（每格 = 4×4 细格 = 0.375 m），数据在 patch_bits[n*256..]。
// fp 越过细格门槛后改用它；16×16 比早先的 8×8 更能保住小斑的轮廓。
// v9（2026-11-18）返回 0..3：3 = 浅一档（C-1，斑缘半深），消远格直角台阶。
int patch_level_lo(ivec2 lc, int tpl, int rot, int mir) {
	ivec2 p = lc;
	if (mir > 0) {
		p.x = 15 - p.x;
	}
	if (rot == 1) {
		p = ivec2(p.y, 15 - p.x);
	} else if (rot == 2) {
		p = ivec2(15 - p.x, 15 - p.y);
	} else if (rot == 3) {
		p = ivec2(15 - p.y, p.x);
	}
	int idx = p.y * 16 + p.x;
	// 远景基址 = 9 模板 × 256 字 = 2304，每模板 64 字（TPL_N / LO_WORDS 变了这里必须跟着改）。
	uint wv = uint(patch_bits[2304 + tpl * 64 + (idx >> 4)]);
	return int((wv >> uint((idx & 15) * 2)) & 3u);
}


// ============ T-023 v7 内芯形状：多芯 · 偏心 · 6 边近凸折线（2026-11-15）============
// L0 容器基调与 v5/v6 完全相同（32 m 格、d0 哈希 50/50）；v7 相对 v6 收紧三处：
//   1) 每格 1–2 个芯（去掉 3 芯，边界长度减半 ⇒ 孤岛块减少）；
//   2) 边数固定 6（方向表每 5–6 档取一个顶点）；
//   3) 顶点半径 80–100%（v6 是 70–100%，去掉深凹口 ⇒ 近凸）。
//   L2 仍嵌 1 个同构小芯；因为 6 边内切圆 ≥0.80·cos30° = 0.693·r，L2 外接圆上限放宽到
//   0.693·r1 − 1024（4 m 环不变），但只在大芯（n=1）里成立，n=2 的 r_in 扣环后不足 420。
// 判定只用块心 ⇒ 逐块常量（① = 0、块内 σ = 0）；格界守卫带内 L1/L2 不加深。
// 颜色 = 基色 k + d2，clamp 本族 [klo, klo+4]；不跨族、不动块表/族判定。
const ivec2 FLAT_DIR32[32] = ivec2[32](
	ivec2(4096, 0), ivec2(4017, 799), ivec2(3784, 1567), ivec2(3406, 2276),
	ivec2(2896, 2896), ivec2(2276, 3406), ivec2(1567, 3784), ivec2(799, 4017),
	ivec2(0, 4096), ivec2(-799, 4017), ivec2(-1567, 3784), ivec2(-2276, 3406),
	ivec2(-2896, 2896), ivec2(-3406, 2276), ivec2(-3784, 1567), ivec2(-4017, 799),
	ivec2(-4096, 0), ivec2(-4017, -799), ivec2(-3784, -1567), ivec2(-3406, -2276),
	ivec2(-2896, -2896), ivec2(-2276, -3406), ivec2(-1567, -3784), ivec2(-799, -4017),
	ivec2(0, -4096), ivec2(799, -4017), ivec2(1567, -3784), ivec2(2276, -3406),
	ivec2(2896, -2896), ivec2(3406, -2276), ivec2(3784, -1567), ivec2(4017, -799)
);

uint flat_lvl_hash(uint x) {
	x ^= x >> 15u;
	x *= 3266489917u;
	x ^= x >> 13u;
	return x;
}

// L0：块心所在的 32 m 容器（8192 FIX）→ 0/1
int flat_lvl_d0(ivec2 ctr) {
	ivec2 c = ctr >> 13;
	uint h = uint(c.x) * 2654435761u ^ uint(c.y) * 2246822519u;
	return int(flat_lvl_hash(h) & 1u);
}

// 格哈希：v6 的 L1/L2 所有参数都从它派生（同格恒定 ⇒ 芯是整片连续形状）
uint flat_cell_hash(ivec2 cell) {
	uint h = uint(cell.x) * 2654435761u ^ uint(cell.y) * 2246822519u;
	return flat_lvl_hash(h);
}

// 第 j 个芯的哈希（j 是该格内的序号）
uint flat_core_hash(uint hc, int j) {
	return flat_lvl_hash(hc * 747796405u + uint(j) * 2891336453u + 0x9e3779b9u);
}

// 基准半径（FIX）。6 边近凸多边形的面积因子 ≈ 2.105（E[ρiρj]=0.81、sin60°），
// 故 r = 705.6·√f（f = 占格面积比）：n=1 → 26/30/34/38%，n=2 → 10/11/12%
int flat_core_r(uint hj, int ncore) {
	if (ncore == 1) {
		int k = int(hj % 4u);
		return k == 0 ? 2880 : (k == 1 ? 3092 : (k == 2 ? 3293 : 3480));
	}
	int k2 = int(hj % 3u);
	return k2 == 0 ? 1786 : (k2 == 1 ? 1874 : 1957);
}

// 第 j 个芯的中心（相对格心）：n=1 随机方向 + 819–1638 FIX 偏心；
// n=2 对置 16 m（2048 FIX × 2）。半径已按包含性夹紧。
ivec2 flat_core_ctr(uint hc, int ncore, int j, int r) {
	int bi = int((hc >> 8u) % 32u);
	uint hj = flat_core_hash(hc, j);
	int ai;
	int m;
	if (ncore == 1) {
		ai = int((hj >> 8u) % 32u);
		m = min(819 + int((hj >> 13u) % 820u), 4096 - r - 96);
	} else {
		ai = (bi + 16 * j + int((hj >> 9u) % 3u) - 1 + 32) % 32;
		m = 2048;
	}
	ivec2 d = FLAT_DIR32[ai];
	return ivec2((d.x * m) >> 12, (d.y * m) >> 12);
}

// 顶点半径档位：一个芯只哈希一次，6 个顶点各取 5 bit（0–31 → 80–100%）
int flat_vtx_rad(uint hv, int i) {
	return 80 + int((((hv >> uint(i * 5)) & 31u) * 21u) / 32u);
}

// 折线多边形的第 i 个顶点（相对芯心）：6 边固定，方向 = 32 方向表每 5–6 档一个
ivec2 flat_poly_v(uint hv, int i, int r, int rot) {
	int idx = (rot + (i * 32 + 3) / 6) % 32;
	int rad = (r * flat_vtx_rad(hv, i)) / 100;
	ivec2 d = FLAT_DIR32[idx];
	return ivec2((d.x * rad) >> 12, (d.y * rad) >> 12);
}

// 交点法（crossing number）判点是否在折线多边形内；全整数，6 边
bool flat_poly_in(ivec2 q, int r, int rot, uint hv) {
	if (abs(q.x) > r || abs(q.y) > r) {
		return false;
	}
	bool inside = false;
	ivec2 a = flat_poly_v(hv, 0, r, rot);
	for (int i = 1; i <= 6; i++) {
		ivec2 b = flat_poly_v(hv, i == 6 ? 0 : i, r, rot);
		int dy = b.y - a.y;
		if ((a.y > q.y) != (b.y > q.y)) {
			int lhs = (q.x - a.x) * dy;
			int rhs = (q.y - a.y) * (b.x - a.x);
			if (dy > 0 ? lhs < rhs : lhs > rhs) {
				inside = !inside;
			}
		}
		a = b;
	}
	return inside;
}

// 格界守卫带：把块自身尺寸再外扩一份仍跨 32 m 容器线 ⇒ 这块贴着格界
bool flat_cell_guard(ivec2 b0, ivec2 b1) {
	ivec2 e = b1 - b0;
	return ((b0.x - e.x) >> 13) != ((b1.x + e.x) >> 13)
		|| ((b0.y - e.y) >> 13) != ((b1.y + e.y) >> 13);
}

// ---- v8：32 m 容器内 1 个超椭圆芯（中层占容器 70% 面积 / 深层 = 中层 30%），块级取整 ----
// 形状定义在容器局部坐标，跨块连续；判定只吃块心 ⇒ 边界沿块边呈阶梯状，不做抗锯齿。
// 全整数（方向量化 1 m + 整数牛顿开方 + 128 步长归一化）⇒ 与 CPU 孪生逐位一致。
const int FC_COS32[32] = int[32](
	8192, 8034, 7569, 6812, 5793, 4551, 3135, 1598,
	0, -1598, -3135, -4551, -5793, -6812, -7569, -8034,
	-8192, -8034, -7569, -6812, -5793, -4551, -3135, -1598,
	0, 1598, 3135, 4551, 5793, 6812, 7569, 8034
);

int fc_isqrt(int v) {
	if (v <= 0) {
		return 1;
	}
	int x = v;
	int y = (x + 1) / 2;
	for (int i = 0; i < 12; i++) {
		if (y >= x) {
			break;
		}
		x = y;
		y = (x + v / x) / 2;
	}
	return x;
}

int fc_rad(ivec2 q, int r1, uint hc) {
	ivec2 q4 = q >> 4;
	int s = q4.x * q4.x + q4.y * q4.y;
	if (s == 0) {
		return r1;
	}
	int ph = int(flat_lvl_hash(hc ^ 0x9e3779b9u) % 32u);
	int cph = FC_COS32[ph];
	int sph = FC_COS32[(ph + 24) % 32];
	int g;
	if (fc_k < 2.5) {
		// k=2：cos2θ = (x²−y²)/ρ²、sin2θ = 2xy/ρ² 都是有理式 ⇒ 一次除法，不用开方
		int num = (q4.x * q4.x - q4.y * q4.y) * cph - (q4.x * q4.y * 2) * sph;
		int an = abs(num);
		int gn = an / s;
		g = num < 0 ? -gn : gn;
	} else {
		int rho = fc_isqrt(s);
		int cn = (abs(q4.x) * 8192) / rho;
		int snn = (abs(q4.y) * 8192) / rho;
		int c = q4.x < 0 ? -cn : cn;
		int sn = q4.y < 0 ? -snn : snn;
		int c2 = (c * c) >> 13;
		int s2 = (sn * sn) >> 13;
		int c3 = ((4 * c2 * c) >> 13) - 3 * c;
		int s3 = 3 * sn - ((4 * s2 * sn) >> 13);
		g = (c3 * cph - s3 * sph) >> 13;
	}
	return r1 + (((r1 * g) >> 13) * int(fc_ampq) >> 13);
}

bool fc_in(ivec2 q, int r) {
	int ax = abs(q.x);
	int ay = abs(q.y);
	if (ax > r || ay > r) {
		return false;
	}
	int n = int(fc_n + 0.5);
	if (n <= 2) {
		return ax * ax + ay * ay <= r * r;
	}
	// n=3/4：坐标降到 1/8 m 的整数格（四舍五入）再比幂，免掉两次归一化除法。
	// 量化误差 ±1/16 m ≈ 0.06 m，对 ≥1.8 m 的块边足够；1/8 m 格下 r⁴ 也在 int32 内。
	int axs = (ax + 16) >> 5;
	int ays = (ay + 16) >> 5;
	int rs = (r + 16) >> 5;
	if (n == 3) {
		return axs * axs * axs + ays * ays * ays <= rs * rs * rs;
	}
	return axs * axs * axs * axs + ays * ays * ays * ays <= rs * rs * rs * rs;
}

int flat_nest_k(ivec2 b0, ivec2 b1, int k, int klo) {
	ivec2 bc = (b0 + b1) >> 1;
	ivec2 cell = bc >> 13;
	int d = flat_lvl_d0(bc);
	if (fc_mode > 0.5) {
		// fc_guard=1 时恢复 v7 口径：32 m 格界一块内不带层次，否则格界的 L0 翻档
		// 会与中层边沿 + 基准 k 的 1 档差叠成 3 档（同族硬违约）。
		if (fc_guard < 0.5 || !flat_cell_guard(b0, b1)) {
			uint hc8 = flat_cell_hash(cell);
			ivec2 q8 = bc - (cell * 8192 + ivec2(4096));
			int r8 = fc_rad(q8, int(fc_r1), hc8);
			if (fc_in(q8, r8)) {
				d += 1;
				if (fc_in(q8, (r8 * int(fc_r2q)) >> 13)) {
					d += 1;
				}
			}
		}
		return clamp(k + d, klo, klo + 4);
	}
	if (!flat_cell_guard(b0, b1)) {
		uint hc = flat_cell_hash(cell);
		uint r0 = flat_lvl_hash(hc ^ 0x68bc21ebu);
		int ncore = int(r0 % 10u) < 7 ? 1 : 2;
		ivec2 q = bc - (cell * 8192 + ivec2(4096));
		int hit_r = 0;
		ivec2 hit_c = ivec2(0);
		uint hit_h = 0u;
		bool hit = false;
		for (int j = 0; j < 2; j++) {
			if (j >= ncore) {
				break;
			}
			uint hj = flat_core_hash(hc, j);
			int r = flat_core_r(hj, ncore);
			ivec2 cj = flat_core_ctr(hc, ncore, j, r);
			ivec2 qq = q - cj;
			if (abs(qq.x) > r || abs(qq.y) > r) {
				continue;
			}
			uint hr = flat_lvl_hash(hj ^ 0x51ed270bu);
			if (flat_poly_in(qq, r, int(hr % 32u), hj)) {
				hit = true;
				hit_r = r;
				hit_c = cj;
				hit_h = hj;
				break;
			}
		}
		if (hit) {
			d += 1;
			// L2：同构小芯（≤30% 基准半径）。6 边、顶点半径 ≥0.80 ⇒ 内切圆 ≥0.693·r1，
			// 故 L2 外接圆必须落在 0.693·r1−1024 以内 —— 既保证「完整包含在父层内」，
			// 又保证 L2 边界到 L1 边界 ≥1024 FIX（4 m），挡住 v4 的 ④-1 直跳。
			int r_in = (hit_r * 693) / 1000;
			int r2 = min((hit_r * 30) / 100, r_in - 1024);
			if (r2 >= 420) {
				int room = r_in - r2 - 1024;
				uint h2 = flat_lvl_hash(hit_h ^ 0x2545f491u);
				ivec2 off = ivec2(0);
				if (room > 0) {
					int m2 = min(room, int((h2 >> 12u) % 241u));
					ivec2 d2v = FLAT_DIR32[int((h2 >> 6u) % 32u)];
					off = ivec2((d2v.x * m2) >> 12, (d2v.y * m2) >> 12);
				}
				uint hr2 = flat_lvl_hash(h2 ^ 0x51ed270bu);
				if (flat_poly_in(q - hit_c - off, r2, int(hr2 % 32u), h2)) {
					d += 1;
				}
			}
		}
	}
	return clamp(k + d, klo, klo + 4);
}

// 族：基族取该块所属大块格中心（与 v1/v2 同口径）；覆盖族 f3/f4/f5 取**块心**。
// b0 只用作「块属于哪个基底格」，b1 用来拿块心（rb1 = 块原点 + 块尺寸）。
int flat_fam(vec2 b0, vec2 b1) {
	float cm = max(zone_rect_cell, 2.0);
	vec2 q = floor(b0 / cm + 1e-4);
	vec2 cc = (q + 0.5) * cm;
	float ca = cos(zone_rect_rot);
	float sa = sin(zone_rect_rot);
	vec2 wc = vec2(cc.x * ca + cc.y * sa, -cc.x * sa + cc.y * ca);
	vec2 rc = (b0 + b1) * 0.5;
	vec2 sw = vec2(rc.x * ca + rc.y * sa, -rc.x * sa + rc.y * ca);
	// 采样臂沿块长轴（与 CPU _flat_fam_cpu 同一条规则）
	vec2 off = (abs(b1.x - b0.x) >= abs(b1.y - b0.y)) ? vec2(0.5, 0.0) : vec2(0.0, 0.5);
	vec2 offw = vec2(off.x * ca + off.y * sa, -off.x * sa + off.y * ca);
	int o = zone_over_family(sw, offw);
	if (o >= 0) {
		return o;
	}
	int f = zone_family_of(floor(wc / max(zone_cell, 0.5)));
	return f < 0 ? 1 : f;
}

float zone_prio(vec2 id) {
	return fract(dot(id, vec2(0.6180339887, 0.4142135624)) + 0.5);
}

// 一阶色：本块让位给「优先级更高的 8 邻块」后得到的颜色，只依赖 id ⇒ 块内恒定。
// 旧版把这段逻辑写在片元里逐邻块重算；cmode=1 要按真实邻块（最近 8 个站点）
// 取一阶色，抽成函数避免再抄一遍。
int zone_first(vec2 id) {
	int id_f = zone_family_of(id);
	float prio = zone_prio(id);
	int m1 = 0;
	for (int my = -1; my <= 1; my++) {
		for (int mx = -1; mx <= 1; mx++) {
			if (mx == 0 && my == 0) {
				continue;
			}
			vec2 nn = id + vec2(float(mx), float(my));
			if (zone_prio(nn) <= prio) {
				continue;
			}
			m1 |= 1 << zone_pref_f(nn, zone_family_of(nn));
		}
	}
	int st = zone_fam_start(id_f);
	int ln = max(zone_fam_len(id_f), 1);
	int p0 = zone_pref_f(id, id_f);
	for (int k = 0; k < 10; k++) {
		if (k >= ln) {
			break;
		}
		int cc = st + (p0 - st + k) % ln;
		if ((m1 & (1 << cc)) == 0) {
			return cc;
		}
	}
	// 族内色全被占：允许向全色板借（与片元里的 fallback 同一规则）。
	int ntot = int(zone_pal_n);
	for (int k = 0; k < 10; k++) {
		if (k >= ntot) {
			break;
		}
		int cc = (p0 + k) % ntot;
		if ((m1 & (1 << cc)) == 0) {
			return cc;
		}
	}
	return p0;
}

// 2026-11-09 「地面矩形拼接格」修正：
// 原来这里是值噪声（四角 hash + smoothstep 插值）。smoothstep 在格点上导数为 0，
// 每个格子内部只剩「平台 + 陡坡」，于是 0.16/m（6.25 m 格）与 0.42/m（2.38 m 格）
// 两层在俯视机位被读成一块块边界笔直、互相正交的矩形，相邻格明暗差实测 ~10 级 V。
// 换成梯度噪声（Perlin + quintic）：格点值为 0、由梯度决定走向，没有平台段，
// 晶格线不可见；输出仍映射到 [0,1]、均值 0.5，配色方向与色阶分布不变。
vec2 vgrad(vec2 i) {
	float a = hash12(i) * 6.28318530718;
	return vec2(cos(a), sin(a));
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	float a = dot(vgrad(i), f);
	float b = dot(vgrad(i + vec2(1.0, 0.0)), f - vec2(1.0, 0.0));
	float c = dot(vgrad(i + vec2(0.0, 1.0)), f - vec2(0.0, 1.0));
	float d = dot(vgrad(i + vec2(1.0, 1.0)), f - vec2(1.0, 1.0));
	float g = mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
	return clamp(g * 0.98 + 0.5, 0.0, 1.0);
}

// 玻璃原的碎块边界：F2-F1 的 Voronoi 边。只拿来画裂纹，
// 不参与取色；裂纹因此是直折线围出的多边形，不是水面那种圆滑等值线。
// 玻璃原专用廉价值噪声：这里只要平滑随机场（域扭曲 / 断层掩膜 / 断口掩膜），
// 不需要梯度噪声的走向。4 次 hash + 双三次插值，替掉 vnoise 的 4×(hash+cos+sin)。
float glass_vn(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash12(i);
	float b = hash12(i + vec2(1.0, 0.0));
	float c = hash12(i + vec2(0.0, 1.0));
	float d = hash12(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

vec2 glass_cell_off(vec2 c) {
	return vec2(hash12(c + vec2(1.37, 7.19)),
		hash12(c + vec2(9.23, 3.71)));
}

float glass_shard(vec2 p) {
	vec2 ip = floor(p);
	vec2 fp = fract(p);
	float d1 = 9.0;
	float d2 = 9.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 g = vec2(float(x), float(y));
			vec2 r = g + glass_cell_off(ip + g) - fp;
			float dd = dot(r, r);
			if (dd < d1) {
				d2 = d1;
				d1 = dd;
			} else if (dd < d2) {
				d2 = dd;
			}
		}
	}
	return sqrt(d2) - sqrt(d1);
}

// 位掩码取第 d 位（1/2/4/8/16）：出图时逐层单选，生产默认 31 全开。
float lbit(float v, float d) {
	return step(0.5, mod(floor(v / d + 0.001), 2.0));
}

// 小坑洼高度场（0~1，越大越凹）：6.5 m + 2.4 m 两层梯度噪声错相位，
// 再按 37° 旋转 → 碗形不规则、不成圆斑，也不会和 8 m 细节法线同拍。
float poth(vec2 p) {
	vec2 q = mat2(vec2(0.799, -0.602), vec2(0.602, 0.799)) * p;
	float a = vnoise(q * 0.155 + vec2(401.0, 17.0));    // 6.5 m
	float b = vnoise(q * 0.42 + vec2(97.0, 353.0));     // 2.4 m
	return smoothstep(0.40, 0.78, a * 0.72 + b * 0.28);
}

// ---- 季节分级（与 GDScript 的 _season_grade_idx() 一一对应） ----
// 为什么改到这里算：顶点色是按区块烘的，区块是随玩家一块块后建的，
// 烘焙时的 season_f 各不相同 → 块与块之间出现一条笔直的色差竖线。
// 顶点色现在只存「夏基色」（与季节无关），季节在片元里用 uniform 上屏。
vec3 lin_to_srgb(vec3 c) {
	c = clamp(c, 0.0, 1.0);
	return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055,
			step(vec3(0.0031308), c));
}

vec3 srgb_to_lin(vec3 c) {
	c = clamp(c, 0.0, 1.0);
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)),
			step(vec3(0.04045), c));
}

vec3 grade_idx(int idx, vec3 c, float h) {
	if (idx == 0) {
		// 春：嫩绿。橄榄往黄绿推、整体抬亮、略降饱和
		c = mix(c, vec3(0.470, 0.588, 0.262), 0.34);
		c = mix(c, vec3(1.0), 0.055);
		c = mix(c, vec3(0.560, 0.640, 0.318), 0.10);
	} else if (idx == 2) {
		// 秋：琥珀。高处更黄（枯草先黄），低处只微黄
		float t = clamp(0.30 + h * 0.055, 0.30, 0.86);
		c = mix(c, vec3(0.622, 0.424, 0.168), 0.30 + t * 0.34);
		c = mix(c, vec3(0.702, 0.512, 0.208),
				smoothstep(4.0, 11.0, h) * 0.30);
		c = c * 0.97;
	} else if (idx == 3) {
		// 冬：高处积雪、低处冻土
		float snow = smoothstep(2.6, 7.2, h);
		c = mix(c, vec3(0.428, 0.412, 0.378), 0.62);
		c = mix(c, vec3(0.842, 0.868, 0.902), snow * 0.86);
	}
	return c;
}

vec3 season_grade(vec3 c, float h) {
	int ia = int(floor(season_f));
	float f = season_f - floor(season_f);
	vec3 ca = grade_idx(ia, c, h);
	if (f <= 0.001) {
		return ca;
	}
	return mix(ca, grade_idx(ia + 1, c, h), f);
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnorm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vcrev = UV2.x;
	vaux = vec4(UV2.y, UV.x, UV.y, 1.0);
	vshore = COLOR.a;
}

void fragment() {
	// 两层世界坐标噪声（2026-11-09 分工）：只保留 2.4 m 以下的细节。
	//   中频 2.38 m —— 色斑；顶点色负责的 4 m 以上起伏之外，靠它把顶点插值抹平的空白补回质感
	// 6.25 m 那层已删除：近距俯视下它半周期 ~450~900 px，读成大片直边软色块。
	// 0.38 m 高频层（noise_hi 0.260）也于 2026-11-09 整层删除，原因不是「不够细」而是
	// **在掠射角下欠采样**：它的波长在 4 m 外就小于像素足迹，被 1 m 三角网格的采样相位
	// 锁成几米宽、边界笔直的块——用户看到的「地面是一块块拼出来的」就是它。
	// 近景颗粒并不靠它（关掉后近景高频 std 7.80 → 7.85，肉眼无差），要补中间尺度
	// 应当换成 1.5~2 m 的一层，而不是把 0.38 m 这层留着降权。
	//
	// 2026-11-09 补两层（1.75 m 起伏 + 0.45 m 颗粒），判据是**淡出按波长定、不按固定米数**：
	//   fp   = 该像素的世界足迹（米/像素；fwidth(wpos.xz) 取 xz 两轴最大，掠射角下由视向轴主导）
	//   fade = 1 - smoothstep(λ × 0.15, λ × 0.22, fp)
	// 即 fp 超过波长的 0.15 倍时，该层在屏幕上已不足一个周期 2~3 个像素，继续画只会被
	// 采样锁成直边块（0.38 m 层的死因）。阈值写成 λ 的倍数而不是写死米数，以后再加层时
	// 换波长，安全距离会自动跟着变——这是加层的唯一判据。
	// 2026-11-17：中频 2.38 m 的亮度幅度整条退出生产（原 k = 1 + md*0.38*md_amp*md_mul）。
	// md 仍保留一次采样，只作为下方暖冷扰动（warm）的输入；平色默认下 gstyle=0，不采样。
	float md = 0.0;
	if (gstyle > 0.5) {
		md = (vnoise(wpos.xz * scale_md + vec2(71.0, 13.0)) - 0.5) * 2.0;
	}
	float k = 1.0;
	// 覆盖度 → 纹理权重（逐语义族）：草甸/林下覆盖高，中高频纹理退场；
	// 碎石坡、崖壁、沙滩、干泥滩的 weight 仍接近 1，纹理保留。
	// 纹理只是乘在基色上的细节，淡出后自动回到底层色板 —— 覆盖边缘/过渡带
	// 因而自带底层色兜底，不需要额外兜底色。
	float cover_tex = 1.0;
	if (cover_tex_on > 0.5 && zone_sem > 0.5) {
		int zf = zone_family_of(floor(wpos.xz / max(zone_cell, 0.5)));
		if (zf >= 0) {
			cover_tex = cover_tex_lut[clamp(zf, 0, 3)];
		}
	}
	// 1.75 m 与 0.45 m 两层；淡出阈值见上方「按波长定」的规则。
	vec2 fpv = fwidth(wpos.xz);
	float fp = max(fpv.x, fpv.y);
	float lo = (vnoise(wpos.xz * 0.5714 + vec2(311.0, 97.0)) - 0.5) * 2.0;
	float f_lo = 1.0 - smoothstep(1.75 * 0.15, 1.75 * 0.22, fp);
	float dt = (vnoise(wpos.xz * 2.2222 + vec2(503.0, 271.0)) - 0.5) * 2.0;
	float f_dt = 1.0 - smoothstep(0.45 * 0.15, 0.45 * 0.22, fp);
	// 2026-12-04 用户口径「优化地面纹理」：幅度从 0.30/0.24 提到 0.44/0.36
	// （±16.7% / ±13.7%，原 ±11.4% / ±9.1%）—— 原来的地面在中景是一整块平涂色块，
	// 暗档只占 2.4%；提到这一档后 1.75 m 层给中远景成片的明暗起伏。
	k += (lo * 0.38 * 0.44 * f_lo + dt * 0.38 * 0.36 * f_dt) * detail_mul * cover_tex;

	// 法线与颜色细节贴图层已删除（生产口径：贴图幅度 0、法线乘数 0，整层零贡献）。
	// detail_tex 仍保留给矿区裸岩采样，见下方「矿区地面」段。
	vec3 ngw = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	// ---------------- 地表四层（2026-11-10 C 项） ----------------
	// 一张 40~60 m 低频遮罩派生 4 个权重：54 m + 32 m 两层梯度噪声 + 域扭曲。
	// 用梯度噪声而不是值噪声，是为了不出现「平台 + 陡坡」那种格块边界；
	// 阈值取在 [0.4,0.8] 的软斜坡上，过渡跨十几米，近景/远景都看不出圆斑。
	// 分布不是随机撒，每层再乘一个逐顶点约束（湿/树冠/石根，见 _ground_color）：
	//   泥地=低洼近水；苔藓=树冠阴+石根；压痕=营地平地条带；
	//   草皮块=开阔干草面（避开树冠与湿泥）。
	// 四层只在开着时计算：关掉时整段跳过（一次 vnoise 都不跑），成本回到改前。
	// 权重先声明在分支外并给 0，后面的颜色/法线统一读这几个量。
	float w_mud = 0.0;
	float w_moss = 0.0;
	float w_tramp = 0.0;
	float w_turf = 0.0;
	float strip = 0.5;
	float pot_zone = 0.0;
	vec3 n_pot = vec3(0.0);
	vec3 npert = vec3(0.0);   // 坑洼实际加到法线上的横向扰动（颜色段按它做亮度反除）
	float f_pot = 0.0;
	float pit_h = 0.0;
	vec2 mp = wpos.xz;
	if (ground_layers > 0.5) {
		vec4 aux = vaux;
		// 湿：实测 _quick_wet 的分布极窄（p25=0.392 / p50=0.420 / p75=0.444 / p95=0.644），
		// 阈值必须卡在这条窄带上，否则「湿」这一维几乎不区分任何地方。
		// 水线 6 m 内直接算湿（低洼/河滩），「泥地和水边/低洼相关」不靠运气。
		float lowq = 1.0 - smoothstep(0.6, 6.0, wpos.y + 0.42);
		float wetq = clamp(max(smoothstep(0.40, 0.50, aux.x), lowq), 0.0, 1.0);
		float canq = clamp(aux.y, 0.0, 1.0);
		float rckq = clamp(aux.z, 0.0, 1.0);
		float upy = clamp(ngw.y, 0.0, 1.0);

		vec2 mwarp = vec2(vnoise(mp * 0.013 + vec2(19.0, 7.0)),
		                  vnoise(mp * 0.013 + vec2(83.0, 41.0))) - 0.5;
		float mf1 = vnoise(mp * 0.0185 + mwarp * 1.15 + vec2(211.0, 97.0));   // 54 m
		float mf2 = vnoise(mp * 0.0310 + mwarp * 0.70 + vec2(503.0, 311.0));  // 32 m
		float mf = mf1 * 0.66 + mf2 * 0.34;

		// 阈值一律取「窄过渡」：宽过渡（0.2 以上）会把每层的权重摊成 0.1~0.3，
		// 四层全开就只剩一层均匀薄雾——上一轮逐项图几乎看不出差别就是这个原因。
		// 0.08 的过渡在 32~54 m 噪声上约等于 3~5 m 的软边，仍然看不出格子或圆斑。
		// 泥地：形状交给 54 m 噪声，湿度（aux.x，离水远近）当门槛把总量压住。
		// 试过把湿只当强度（mix 0.30~1.0）：没人挡总量，覆盖冲到 58~73%，
		// 整片地面发暗，所以退回「双门槛」。湿这一档从 0.40~0.50 放到 0.38~0.52，
		// 过渡更软，避免慢变场上切出锐利的等高线边。
		w_mud = smoothstep(0.52, 0.60, mf) * smoothstep(0.38, 0.52, wetq);
		// 苔藓：阴面 + 石根（rock 实测 p25=0 / p50=0.23 / p75=0.76，判别力最强）
		w_moss = smoothstep(0.56, 0.66, (1.0 - mf2) * 0.62 + mf1 * 0.38)
				* smoothstep(0.34, 0.58, canq * 0.55 + rckq * 0.80)
				* (0.80 + 0.20 * (1.0 - upy));
		// 压痕：沿 29° 方向拉长的浅沟（2.4 m 宽 / 12 m 长），只在营地 55 m 内的平地；
		// 坑洼区用同一层（第 4 层）承载，形状交给 poth()，两者都不成圆斑。
		// 走向必须会弯：上一版纵向频率 0.085（≈74 m 才一轮起伏），一屏之内侧缘就是
		// 一条笔直的线，1:1 放大读成「地上画了条线」。改 0.15（≈42 m 一轮）再叠 ±4 m
		// 横向摆动，条带才像被踩出来的路；camp 仍是 55 m 内才出现。
		vec2 trp = mat2(vec2(0.875, -0.484), vec2(0.484, 0.875)) * mp;
		float wob = (vnoise(mp * 0.017 + vec2(613.0, 89.0)) - 0.5) * 8.0;
		strip = vnoise(vec2((trp.x + wob) * 0.42, trp.y * 0.15) + vec2(37.0, 11.0));
		float camp = 1.0 - smoothstep(20.0, 55.0, length(mp - spawn_xz));
		float strip_shape = smoothstep(0.50, 0.76, strip) * camp * smoothstep(0.62, 0.93, upy);
		pot_zone = smoothstep(0.36, 0.60, (1.0 - mf1) * 0.55 + mf2 * 0.45);
		w_tramp = max(strip_shape, pot_zone * 0.95);
		// 草皮块：两层噪声咬合出的软边（0.9 m + 2.4 m），阈值窄 ⇒ 边缘不整齐，
		// 边缘处权重 0~1 连续过渡，和土面互相咬合而不是贴一块绿纸。
		float turf_n = vnoise(mp * 0.37 + vec2(57.0, 131.0)) * 0.62
				+ vnoise(mp * 0.93 + vec2(211.0, 7.0)) * 0.38;
		w_turf = smoothstep(0.50, 0.58, turf_n)
				* (1.0 - smoothstep(0.30, 0.78, canq)) * (1.0 - wetq * 0.60);

		// 逐层开关（位掩码）：关掉的层权重归 0，其它逻辑完全不变
		w_mud *= lbit(layer_bits, 1.0);
		w_moss *= lbit(layer_bits, 4.0);
		w_tramp *= lbit(layer_bits, 8.0);
		w_turf *= lbit(layer_bits, 16.0);

		// 雪线门（2026-12-06 取证）：76~102 m 以上是雪面，泥/苔/草皮块不该长在雪上——
		// 实拍山脊中部被苔藓层染成橄榄黄绿。压痕/坑洼不关：雪面需要起伏。
		float snow_line_gate = 1.0 - smoothstep(76.0, 102.0, wpos.y);
		w_mud *= snow_line_gate;
		w_moss *= snow_line_gate;
		w_turf *= snow_line_gate;

		// 竞争而不是叠加：最强的一样占主导，其余在它强的位置退让，
		// 再按总和封顶 0.90 ⇒ 同一处最多两样各露一点，不会四样叠满。
		float wtop = max(max(w_mud, w_moss), max(w_tramp, w_turf));
		w_mud *= 1.0 - 0.55 * (wtop - w_mud);
		w_moss *= 1.0 - 0.55 * (wtop - w_moss);
		w_tramp *= 1.0 - 0.55 * (wtop - w_tramp);
		w_turf *= 1.0 - 0.55 * (wtop - w_turf);
		float wsum = w_mud + w_moss + w_tramp + w_turf;
		float wcap = min(1.0, 0.90 / max(wsum, 1e-4));
		w_mud *= wcap; w_moss *= wcap; w_tramp *= wcap; w_turf *= wcap;

		// 坑洼凹凸：只改法线不改几何，波长 6.5/2.4 m、旋转 37°，与 8 m 细节法线错开；
		// 按波长淡出（2.4 m 那层在 fp≈0.36~0.53 m 归零），远景不会闪成砂砾。
		f_pot = 1.0 - smoothstep(2.4 * 0.15, 2.4 * 0.22, fp);
		pit_h = poth(mp);
		float bx = poth(mp + vec2(0.30, 0.0));
		float bz = poth(mp + vec2(0.0, 0.30));
		n_pot = vec3((bx - pit_h) / 0.30, 0.0, (bz - pit_h) / 0.30);
		// 1.38 = 2.20 / 1.594：三层（坑洼 2.20→1.38、苔藓 0.72→0.452、草皮块 0.64→0.402）
		// 统一收成旧强度的 0.627×，于是 --ground-gain=1.59 能把三层一起精确退回旧值。
		npert = n_pot * (1.38 * layer_gain * f_pot * clamp(w_tramp * 1.5, 0.0, 1.0));
	}

	// 地形轮廓线（B 项）：用「尚未被法线贴图扰动」的几何法线求屏幕空间梯度。
	// 必须先算——下面一行就把 NORMAL 换成了扰动后的值，那时再求导会把颗粒画成满屏线。
	//   curv = 法线变化量 / 该像素世界足迹（1/m）：平地 0，转折处大，与距离无关
	//   cw   = 曲率自身的屏幕导数：|curv - 阈值| < cw 处画线 ⇒ 线宽恒定 1~2 像素
	// 阈值取的是「曲率等值线」而不是高度等值线：它出现在坡面折断处，不会套成等高线地图。
	// 地形轮廓线（B 项）：曲率代理来自逐顶点烘焙的 UV2.x（见 _build_chunk_terrain）。
	// 为什么不在这里用 dFdx(NORMAL)：1 m 网格上屏幕导数受三角相位影响，等值线会断成
	// 虚线/点线（实测 slope_b 里就是一段段散点，读起来像噪点而不是墨）。顶点烘焙的
	// 二阶差分是连续场，插值后等值线连续，线宽仍由 fwidth 定 ⇒ 恒定 1~2 像素。
	//   curv = |d²h/dx²| + |d²h/dz²| 的一半（1/m）：平地 0，坡面折断处大，与距离无关
	float curv = vcrev;
	float cw = max(fwidth(curv), 1e-4);
	// 坑洼振幅 1.80 → 2.20：实测 poth 梯度中位 0.24/m、p95 0.74/m，
	// 1.8 时倾斜中位只有 18°（近景几乎看不出来），2.2 抬到 23°/p95 60°，
	// 刚好读成「地不平」而不是「地上贴了张洞的图」。
	// clamp(1.5×) 让坑洼区在权重过 0.67 后就吃满振幅，不再被权重摊薄成「浅浅一层」。
	vec3 nw = normalize(ngw + npert);
	NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);

	// 雪线门（世界高度 76~102 m）：本轮所有雪线改动共用这一条，声明在第一次用到的地方。
	float sn_gate_px = smoothstep(76.0, 102.0, wpos.y);
	// 中频处偏枯黄/偏深绿（同族色相内摆动，不引入外来色）
	// 雪线以上不吃这层（2026-12-07）：2.38 m 的值噪声在 30° 的雪坡上被透视拉成
	// 一条条沿脊方向的暖/冷条纹（俯视是迷彩斑块），读成「雪面上有油膜」。
	// 规格只允许颜色挂三条地貌线，噪声层不能当母题 —— 雪面的冷暖交给光去给。
	float warm = clamp(md, -1.0, 1.0) * tint_amp * (1.0 - sn_gate_px);
	// COLOR 是线性空间的「夏基色」；季节分级是在 sRGB 空间定义的分段 lerp，
	// 所以换算回去做，最后再转线性交给光照。
	vec3 base = lin_to_srgb(COLOR.rgb);
	// 河岸泥地保护：春季分级是「往嫩绿拉 34%」，它会把所有颜色一起拉绿，
	// 泥土（r>g 的褐）拉完也变成 r<g——于是不管河岸配色调多褐，上屏都是一片绿。
	// 这里按「自己有多褐」决定吃多少分级：草拿满额，泥地几乎原样。
	// 用**比值**而不是绝对差：泥土本身很暗（rgb 0.075/0.047/0.020），绝对差只有 0.03，
	// 任何绝对阈值都会把泥判成草。实测泥滩 (r-g)/r ≈ 0.35~0.40，草地中位 -0.47，
	// 沙地 (0.755-0.700)/0.755 ≈ 0.073（黄褐但不饱和），山脚土黄碎石坡 ≈ 0.074。
	// 0.03~0.10 的斜坡能把「草」和「沙/碎石/泥」分开：草地 r<g 直接判 0，
	// 沙地拿到约 0.6 的保护——否则春季分级会把整片沙漠拉成黄绿色（上一版的「发绿沙丘」）。
	// 用顶点色判而不是用高度判，是为了不污染其它低洼地形（沟底仍然要跟着换季）。
	float mud = smoothstep(0.03, 0.10, (base.r - base.g) / max(base.r, 0.001));
	// 草地权重（色度审计第一批）：与 mud 同源但阈值更紧——沙地 (r-g)/r≈0.073 判 0，
	// 泥 (≈0.35) / 岩 / 坡面碎石判 0，只有真正的草（r<g，比值为负）拿满额。
	// 用它而不是「海拔/mud」组合，是为了让抬升范围锁在草地像素上，裸土与沙丘不受影响。
	float ggrass = 1.0 - smoothstep(0.010, 0.070, (base.r - base.g) / max(base.r, 0.001));
	// 2026-12-06：这里**不能**按雪线把 ggrass 关掉。实测雪面 r<g 拿满额后，
	// 后面两条「草面算法」正是雪面亮度的来源：grass_lift（×1.25）与 gcon 的
	// ground_lum 1.30。关掉后雪脊两翼从 V0.90 掉到 V0.54（读成苔绿草坡），
	// 反而更糟。雪面发绿的真凶是林冠压暗（已单独按雪线门关掉），不是这里。
	// 高山保护：14 m 以上开始脱离季节染色——岩石是冷灰的，不能春天变绿、秋天变琥珀。
	// 阈值与山体配色的 rock 混合起点（8→26 m）对齐，山脚仍带一点季节色，过渡才不硬。
	// 复用泥地的同一套「按自己颜色决定吃多少分级」机制，只是这里按海拔判。
	float alpine = smoothstep(14.0, 30.0, wpos.y);
	base = mix(season_grade(base, wpos.y), base, max(mud * 0.88, alpine));
	vec3 tinted = vec3(base.r * (1.0 + warm * 2.4),
	                   base.g * (1.0 - warm * 0.4),
	                   base.b * (1.0 - warm * 2.8));
	// 只抬绿色地面：草地群系「地面 V 86 vs 草丛 V 109」差 22 级，是「地面 vs 植被」
	// 割裂的主因；这里补回 15~20 级。裸土/沙/岩/干草（ggrass=0）一个像素都不动。
	// 为什么再乘 alpine：同一 lift 在低地会把地面顶到草丛之上——实测水岸地面 103→115
	// （草丛 110）、林内地面 110→120（草丛 105），那是把「地面偏暗」换成「地面偏亮」。
	// 落差只出现在高地取样点（草地 35 m / 建筑取样台 36 m），林内 0.5 m、水岸 0.7 m 本来齐平，
	// 所以用与季节旁路同一条 14→30 m 斜坡做空间门控，低地完全不参与。
	tinted *= 1.0 + grass_lift * ggrass * alpine;

	// ---- 四层的颜色：幅度都压得小，且带补偿（草皮抬亮），不做整片压暗 ----
	// 关层时整段跳过：不跑 mn/tn 这几组噪声，也就不付任何代价。
	if (ground_layers > 0.5) {
		// 湿泥：暗 + 略冷（水膜），只在泥地遮罩内。
		// 2026-11-10 收尾：强度 0.85 → 0.51（≈ 原来的 60%）——0.85 那版在泥地遮罩里
		// 把地面压得太狠，和坑洼叠在一起就成了「整片阴天」。0.51 仍能读出湿冷，
		// 但不参与「把画面拉暗」。
		tinted *= mix(vec3(1.0), vec3(0.66, 0.70, 0.80), w_mud * 0.51);
		// 苔藓：阴面/石根的绿斑，同样是三层（9 m 团 + 1.8 m + 0.74 m），不画圆。
		// 苔藓和草皮块都是绿的，必须拉开：苔藓更暗更灰（老苔），草皮更亮更黄绿（嫩草）。
		// 上一版苔藓是 (0.64,1.04,0.54) 纯绿，和草皮同色系，两者在画面里互相抵消。
		float mn = vnoise(mp * 0.11 + vec2(151.0, 71.0)) * 0.45
				+ vnoise(mp * 0.55 + vec2(151.0, 71.0)) * 0.35
				+ vnoise(mp * 1.35 + vec2(23.0, 191.0)) * 0.20;
		float moss_a = w_moss * smoothstep(0.40, 0.56, mn)
				* (1.0 - smoothstep(0.9 * 0.15, 0.9 * 0.22, fp));
		tinted = mix(tinted, tinted * vec3(0.70, 0.96, 0.56), moss_a * 0.452 * layer_gain);
		// 压痕/坑洼的亮度（2026-11-10 收尾）：这两项原本是「整片暗 18.6 级」的来源。
		//   ① 原压痕颜色项 mix(vec3(1), vec3(0.80,0.78,0.75), w_tramp*…) 乘掉了最多
		//      11% 亮度，且和形状无关 —— 那是「把地面调暗冒充压痕」，已整个删掉，
		//      压痕改用下面的 AO + 法线表达。
		//   ② 法线扰动本身会让 N·L 的均值系统性下降：n = normalize(n0 + p) 时
		//      E[N·L] = (n0·L)/sqrt(1+|p|²)（Jensen 效应）。这不是形状信息，是统计压暗，
		//      所以按同一个形状逐像素反除（系数实测标定，见下），均值守恒、起伏原样保留。
		//   ③ AO 是有形状的，保留；减去它的均值（实测 poth 分布下约 0.20）再除回，
		//      只留起伏不留整片暗。
		float wt = clamp(w_tramp * 1.5, 0.0, 1.0);
		float pit_ao = smoothstep(0.35, 0.85, pit_h) * wt;
		// 系数 0.50 是实测定的：先按理论 1.0 跑，t=0.46 实测近景 +8.9 / 大范围 +11.3 级（补过头），
		// 说明实际损失的均值只有 sqrt 模型的四到六成（天光/环境光不跟着 N·L 掉）。
		tinted *= sqrt(1.0 + 0.50 * dot(npert, npert));
		tinted *= (1.0 - 0.055 * layer_gain * pit_ao) / (1.0 - 0.011 * layer_gain * wt);
		// 草皮块：不规则软边，比周围更亮更黄绿（嫩草/短草），和苔藓的暗灰绿分工。
		// 注：这里的抬亮原本是为了抵消湿泥/压痕的压暗；那两项都收到均值守恒后，
		// 这一项就成了净抬亮（只在草皮块遮罩内，不覆盖整片）。
		float tn = vnoise(mp * 0.16 + vec2(77.0, 199.0)) * 0.40
				+ vnoise(mp * 0.42 + vec2(77.0, 199.0)) * 0.36
				+ vnoise(mp * 1.10 + vec2(5.0, 133.0)) * 0.24;
		float turf_a = w_turf * smoothstep(0.44, 0.54, tn);
		tinted = mix(tinted, tinted * vec3(1.06, 1.18, 0.82), turf_a * 0.402 * layer_gain);
		tinted *= 1.0 + 0.063 * layer_gain * turf_a;
	}

	// 色板吸附（2026-11-22 候选；2026-12-02 改带权）：把连续色场的中间插值色向 11 个
	// 生存色混合，palette_snap=1 才是旧硬吸附；0.4/0.6/0.8 让色界散开、保留部分连续
	// 过渡。采样色仍用两层世界噪声轻微扰动，避免色界是一条数学等值线。颗粒在此之后
	// 乘，块内仍有细节。
	if (palette_snap > 0.001) {
		float pn1 = (vnoise(wpos.xz * 0.350 + vec2(611.0, 29.0)) - 0.5) * 2.0;
		float pn2 = (vnoise(wpos.xz * 1.100 + vec2(733.0, 487.0)) - 0.5) * 2.0;
		vec3 ps = tinted + vec3(pn1 * 0.090 + pn2 * 0.030,
				pn1 * 0.072 - pn2 * 0.024,
				pn1 * 0.060 - pn2 * 0.028);
		float pbest = 1e9;
		vec3 pcol = ps;
		bool green_only = ggrass > 0.20;
		for (int pi = 0; pi < 11; pi++) {
			// 草面只允许苔绿/草甸/林下三档：避免少量暖插值把整片绿草吸出褐色圆斑。
			// 真正旱/土面（ggrass 低）仍可用枯草、冷土、泥色，边界由色度场而不是噪声决定。
			if (green_only && (pi == 2 || pi == 3 || pi == 5 || pi == 7
					|| pi == 8 || pi == 9 || pi == 10)) {
				continue;
			}
			vec3 pd = ps - GP[pi];
			float pdist = dot(pd, pd) * GB[pi];
			if (pdist < pbest) {
				pbest = pdist;
				pcol = GP[pi];
			}
		}
		tinted = mix(tinted, pcol, clamp(palette_snap, 0.0, 1.0));
	}
	// 钳掉噪声可能碰到的纯白/纯黑端（地面线性反照率实际只在 0.02~0.30，这层是兜底）
	// ---- 雪线坡折线露岩（2026-12-06）----
	// 颜色母题只挂地貌线：这里挂「坡折线」——14°~31° 以上的陡坡雪积不住，露出冷灰岩。
	// 必须逐像素用**插值后的世界法线**算坡度，不能交给顶点色：顶点色在 1 m 网格上
	// 按坡度阈值翻面，斜穿网格时是一条锯齿带（实拍山脊两侧两条脏带的锯齿边来源）。
	// 露岩比雪面暗一档（规格：母题最多暗 1 档 = ×0.58），读成「露岩」而不是墨线；
	// 2026-12-06 二轮：窗口从 25°~46° 放宽到 14°~31°、强度 0.85 → 0.92 ——
	// 实拍雪脊两翼是 30°~35°，旧窗口只给到 13%~35% 的露岩，两翼仍整片落在亮档。
	// sn_gate_px 已在上面（warm 那一行）声明，这里直接用。
	if (sn_gate_px > 0.001) {
		float slp_px = 1.0 - clamp(ngw.y, 0.0, 1.0);        // 0 平地 … 1 竖壁
		// 2026-12-07：窗口下限 14° → 7°。实测这条山脊的脊顶是 4.3° 的平台、两翼 30°，
		// 坡度在 2 m 内从 4° 跳到 30° —— 14°~31° 的窗口在这 2 m 里几乎是阶跃，斜穿 1 m
		// 网格就是一条白色锯齿带（俯视实拍）。下限放到 7° 只能把过渡摊到 2 m（两个顶点），
		// 换来的是档界从硬台阶变成软坡；上限保持 33°，两翼仍是满额露岩。
		float bare_px = smoothstep(0.008, 0.16, slp_px) * sn_gate_px;   // 7°~33°
		// 2026-12-06 三轮：露岩只做**相对**压暗（×0.72，不到一档），不再给绝对冷色。
		// 取证：雪线上的光把反照率放大 4.4/3.3/2.2（阳坡）/ 1.6/1.4/0.3（背阴坡），
		// 蓝色通道在背阴坡被压到 0.3 —— 任何「冷灰」绝对色上屏都是苔绿/沙黄。
		// 明度母题必须跟着底色走，才不会被光色带偏。
		tinted = mix(tinted, tinted * 0.80, bare_px * 0.92);
	}
	vec3 albc = clamp(srgb_to_lin(tinted) * albedo_scale * k,
			vec3(0.010), vec3(0.900));
	// ---- Toon 平涂（2026-11-12，gstyle=0 时整段跳过，零成本）----
	// 位置与 H 项同理：插在「地面反照率」与「墨线/线稿」之间——墨是标签不是地面色，
	// 不能被量化抬亮。色相/饱和度不动，只把 sRGB 明度阶梯化：
	//   tq  = 明度线性映射进量化窗 quant_range（0.34~0.52，H 项按直方图标定的地面明度带）
	//   wob = 档界抖动，1.1 m 粗段 + 0.45 m 细段两层 Perlin，单位是「一档宽」；
	//         按加层统一判据按足迹淡出（fp > 0.15λ 起退、0.22λ 熄灭）——
	//         远处档界退化为平滑曲线，不产生摩尔纹/直边块。
	//   AA  = 档界过渡宽取屏幕导数 fwidth(seg)，档界不足 1 px 时平滑跨档，远处不闪。
	// gstyle_mix < 1 时在「量化档位」与「原明度」之间插值，保留一部分连续渐变。
	if (gstyle > 0.5) {
		vec3 st = lin_to_srgb(albc);
		float lt = dot(st, vec3(0.2126, 0.7152, 0.0722));
		// 2026-11-17：明度档量化整条退出生产（原 seg 抖动 + floor + AA + mix(gstyle_mix)）。
		// qc 即原色；seg / lq2 只保留给下面默认关闭的远景收色与墨缝两段用。
		// 档宽（sRGB 明度），只用于明度量化；gstyle_mix=0 时仍保持原色（当前生产默认）。
		float bw = max(gstyle_step, 1e-4);
		float seg = (lt - gstyle_l0) / bw;
		float lq2 = lt;
		vec3 qc = st;
		// 2026-11-22 明度档量化候选。默认 gstyle_mix=0：三次档界噪声一次都不采样，
		// 逐像素仍走连续色场；只有显式 --gstyle-mix=1 才走硬档平涂。
		if (gstyle_mix > 0.001) {
			float f1 = (vnoise(wpos.xz * 0.0833 + vec2(37.0, 271.0)) - 0.5) * 2.0;   // 12 m
			float f2 = (vnoise(wpos.xz * 0.2000 + vec2(511.0, 89.0)) - 0.5) * 2.0;   // 5 m
			float f3 = (vnoise(wpos.xz * 0.4545 + vec2(163.0, 607.0)) - 0.5) * 2.0;  // 2.2 m
			float wf = 1.0 - smoothstep(1.1 * 0.15, 1.1 * 0.22, fp);
			// 雪线以上不抖档界（2026-12-07）：三层 Perlin 抖动是「噪声当颜色母题」，
			// 规格只允许颜色挂脊线/谷线/岸线。雪面的档界由顶点色的脊线/谷线母题
			// （连续拉普拉斯场）自己给出，这里只把抖动权重按雪线门收掉。
			wf *= 1.0 - sn_gate_px;
			seg += (f1 * 0.55 + f2 * 0.31 + f3 * 0.16) * gstyle_wob * wf;
			float si = floor(seg);
			float aa = clamp(fwidth(seg) * 0.80, 0.002, 0.300);
			float sq2 = mix(si, si + 1.0,
					smoothstep(0.5 - aa, 0.5 + aa, seg - si));
			float lqt = clamp(gstyle_l0 + sq2 * bw, 0.05, 0.95);
			// 雪线以上不量化（2026-12-07）：0.06 一档的硬档界落在 1 m 顶点网格上就是
			// 一条锯齿（山脊斜穿网格，档界跟着三角形走），实拍是一排锯齿状的「V」形色块。
			// 雪面的 D/F/L 三档已经由顶点色的拉普拉斯母题给出（连续场 + 两端平台），
			// 不需要再叠一层屏幕空间的硬档；这里整条按雪线门退回连续色场。
			lq2 = mix(lt, lqt, clamp(gstyle_mix, 0.0, 1.0) * (1.0 - sn_gate_px));
			qc = st * (lq2 / max(lt, 1e-4));
		}
		// 远景纯档色（2026-11-12 第六轮）：迷彩的真正来源不是纹理层，是「原色相整片保留」——
		// 量化只动明度，橄榄/黄绿/深绿的随机斑块原样留在远景。这里按 fp 把颜色收进
		// 「一个绿 + 一个褐」的单色系，只留档明度差，24 m 大区域噪声决定那 20% 的褐。
		// 规格：`fp > 0.045` 的地面只允许「纯档色 + 墨缝」。
		// 远景权重提前算：远景收色和墨缝加重都要用（scope 别困在 if 里）。
		// 2026-11-13 T-007 裁决：远景收色整条退出生产（距离门控版与常量 gfar 版都不参与），
		// 生产 albc 里不再出现这一项；仅 --ground-legacy=1 时按第 0 步结束态原样执行。
		float farw = 0.0;
		if (ground_legacy > 0.5 && gstyle_far > 0.5) {
			farw = smoothstep(0.022, 0.060, fp);
		}
		farw *= ((int(dbg_tex_fade + 0.5) & 8) == 0) ? 1.0 : 0.0;
		if (farw > 0.001) {
			float rb = vnoise(wpos.xz * 0.0417 + vec2(941.0, 337.0));   // 24 m 区域
			// 褐只做「极少数地块」（阈值 0.80 以上，覆盖率 ≈5%）：0.70 时是 40 m 的一块巨斑。
			vec3 fbase = mix(gfar_g, gfar_b, smoothstep(0.80, 0.86, rb));
			float fl = dot(gfar_g, vec3(0.2126, 0.7152, 0.0722));
			// 不再压缩档差（0.75→1.0）：30 m 处一档本来只有 6%，压缩后就撑不起「块」。
			vec3 fcol = fbase * (lq2 / max(fl, 1e-4));
			qc = mix(qc, fcol, farw);
		}
		// 档界墨缝 + 内侧亮唇（2026-11-12 第五轮「噪声太丑」重设计）：
		// 参考图的手绘语言是「块界暗缝 + 内侧亮边」。一条 1~2 px 的压暗缝比任何
		// 噪点都更提「画感」，同时把量化档界从纯色阶跳变成有墨量的分界。
		// 缝宽跟 fwidth(seg) 走（恒定像素宽，不随距离摊薄）；远景 fsg 变大时整条
		// 压淡，防止缝摊平成整屏灰雾。gstyle_tex=0 也生效——缝属于平涂本体。
		float dbn = abs(fract(seg + 0.5) - 0.5);
		float fsg = max(fwidth(seg), 1e-4);
		// 必须先除成像素再比阈值：直接拿 dbn 比 fsg*2.4，掠射角 fsg 一大
		// （>0.21）就整片满足条件 → 全屏压暗成一条宽带（实测踩过）。
		float dpx = dbn / fsg;
		float sw = max(gstyle_seam_w, 0.4);
		float seam = (1.0 - smoothstep(0.33 * sw, 1.00 * sw, dpx))
				* (1.0 - smoothstep(0.08, 0.20, fsg)) * gstyle_seam;
		// 墨量固定 0.15，不再乘 farw：0.30 的远景加重正是「近处看不见、远处
		// 满屏蜿蜒线」的来源（2026-11-12 三距离实测）。要开缝也只允许等强度。
		qc *= 1.0 - seam * 0.15;
		float lipw = smoothstep(0.25 * sw, 0.67 * sw, dpx)
				* (1.0 - smoothstep(0.67 * sw, 1.33 * sw, dpx))
				* (1.0 - smoothstep(0.08, 0.20, fsg)) * gstyle_seam;
		qc *= 1.0 + lipw * 0.045;
		// 色相族权重提到本层作用域：色调块和装饰块都要用（第一版把声明写进
		// gstyle_pal 分支里，装饰块编译报 Unknown identifier 'gw'）。
		float gw = smoothstep(0.0, 0.05, st.g - st.r);
		float ww = smoothstep(0.0, 0.05, st.r - st.g);
		if (gstyle_pal > 0.5) {
			// 两级色调：① 全局绿移（主刀）；② 像素色相分族微调（绿优势/暖优势）。
			// 族判据来自本像素的 r/g 关系（不用语义图——语义 4 通道太粗，会把
			// 沙地判进草甸族再染绿，前几轮实测）。r≈g 过渡带权重自然归零。
			vec3 tf = gtint_all;
			tf = mix(tf, gtint_all * gtint_g, gw);
			tf = mix(tf, gtint_all * gtint_w, ww);
			// 雪线以上不吃全局绿移（2026-12-07 取证）：gtint_all = (0.90,1.01,0.92) 把
			// 中性偏冷的雪色推成 g>r 的黄绿，再被下面的色域守卫锁死在 H110° ——
			// 这就是「雪面压暗就变苔绿」的真凶（与光照无关，反照率图里已经是绿的）。
			qc *= mix(vec3(1.0), tf, clamp(gstyle_mix, 0.0, 1.0) * (1.0 - sn_gate_px));
		}
		// ---- 场景装饰（2026-11-12）：阈值化噪声长出的小东西，全画在 albedo 上 ----
		// 颜色一律 sRGB 直接写（qc 是 sRGB 空间，最后统一 srgb_to_lin，勿预转）。
		if (gstyle_deco > 0.001) {
			float dkw = clamp(gstyle_deco, 0.0, 2.0);
			// 点边同样跟像素足迹：近景 1 px 硬边（真正读成「点」），远处自动放软防闪。
			float daw = clamp(fp * 2.0 + 0.004, 0.004, 0.200);
			// ① 野花点簇：白/黄小花，绿优势区 + 2.2 m 簇门控；草密处（ggrass）少长
			// 2026-11-12 无块地貌修正：vnoise 的值域集中在 0.5 附近，把「点阈值」写在中位
			// （0.55）等于让近一半面积点亮——实拍就是成片黄白斑（用户读到的是「迷彩」）。
			// 点阈值抬到 0.80/0.82（值噪声上尾），簇门控保持 0.50/0.60，覆盖率约 5~8%。
			float fcl = vnoise(mp * 0.4545 + vec2(97.0, 311.0));
			// 0.36 m 的点在 1:1 下是「黄色油漆块」（2026-11-12 无块版实拍）；抬到 0.09 m
			// 才是花。远处由 ffade（fp 0.045 ≈ 28 m 外熄灭）兜住，不会闪。
			float fdot = vnoise(mp * 11.1111 + vec2(151.0, 89.0));
			float ffade = 1.0 - smoothstep(0.030, 0.045, fp);
			float fw2 = smoothstep(0.50, 0.60, fcl) * smoothstep(0.800 - daw, 0.800 + daw, fdot)
					* gw * ffade * (1.0 - ggrass * 0.25) * dkw;
			float fh = vnoise(mp * 0.9091 + vec2(13.0, 401.0));
			vec3 fcol = mix(vec3(0.93, 0.92, 0.86), vec3(0.89, 0.84, 0.44),
					smoothstep(0.45, 0.55, fh));
			qc = mix(qc, fcol, clamp(fw2, 0.0, 1.0) * 0.55);
			// ② 碎石点：浅灰小砾，暖优势区 + 1.6 m 簇门控（阈值同步放宽到 0.50/0.60、0.44/0.64）
			float scl = vnoise(mp * 0.6250 + vec2(41.0, 517.0));
			float sdot = vnoise(mp * 8.0000 + vec2(211.0, 7.0));
			float sfade = 1.0 - smoothstep(0.030, 0.045, fp);
			float sw2 = smoothstep(0.50, 0.60, scl) * smoothstep(0.820 - daw, 0.820 + daw, sdot)
					* ww * sfade * dkw;
			qc = mix(qc, qc * 0.45 + vec3(0.36, 0.35, 0.32),
					clamp(sw2, 0.0, 1.0) * 0.85);
			// ③ 三叶草深斑：比基色深一档的小圆斑，绿区，草长势差异
			float cvv = vnoise(mp * 2.2222 + vec2(307.0, 149.0));
			float cvfade = 1.0 - smoothstep(0.030, 0.045, fp);
			qc *= 1.0 - smoothstep(0.56, 0.70, cvv) * gw * cvfade * 0.20 * dkw;
			// ④ 枯草点：黄褐细点，撒在绿区
			float dvv = vnoise(mp * 5.0000 + vec2(509.0, 277.0));
			float dvfade = 1.0 - smoothstep(0.030, 0.045, fp);
			float dw2 = smoothstep(0.60, 0.72, dvv) * gw * dvfade * dkw;
			qc = mix(qc, qc * vec3(1.25, 1.10, 0.70), clamp(dw2, 0.0, 1.0) * 0.8);
		}
		// 规格色域守卫（距离无关）：把 H/S 夹回 STYLE_SPEC §2 的地面带。
		// 2026-11-13 T-007 裁决：改双向——草/苔 H 70–110°、S≤0.34；土 H 28–48°、S≤0.42。
		// 出带时把色相往带内收（两端都收），超饱和按比例收；带内 wgt=0，qc 原样。
		// 只在生产（legacy=0）生效：legacy=1 跳过，才能逐像素对齐第 0 步结束态。
		if (ground_legacy < 0.5) {
			float mx = max(qc.r, max(qc.g, qc.b));
			float mn = min(qc.r, min(qc.g, qc.b));
			float dl = max(mx - mn, 1e-5);
			float hh = 0.0;
			if (mx == qc.r)      hh = 60.0 * mod((qc.g - qc.b) / dl, 6.0);
			else if (mx == qc.g) hh = 60.0 * ((qc.b - qc.r) / dl + 2.0);
			else                 hh = 60.0 * ((qc.r - qc.g) / dl + 4.0);
			float dg = abs(mod(hh - 90.0 + 180.0, 360.0) - 180.0);
			float dw = abs(mod(hh - 38.0 + 180.0, 360.0) - 180.0);
			bool green = dg <= dw;
			float hlo = green ? 70.0 : 28.0;
			float hhi = green ? 110.0 : 48.0;
			float smax = green ? 0.34 : 0.42;
			float hc = clamp(hh, hlo, hhi);
			float dh = abs(mod(hh - hc + 180.0, 360.0) - 180.0);
			float s0 = dl / max(mx, 1e-5);
			float sc = min(s0, smax);
			// 色相每偏 1° 收 1/15（≥15° 全收）；超饱和按超出比例收。
			float wgt = max(clamp(dh / 15.0, 0.0, 1.0),
					clamp((s0 - smax) / max(smax, 1e-5), 0.0, 1.0));
			// HSV(S=sc, V=mx) → RGB，再与 qc 混合。
			vec3 tgt = clamp(abs(mod(hc / 60.0 + vec3(0.0, 4.0, 2.0), 6.0) - 3.0) - 1.0,
					vec3(0.0), vec3(1.0));
			tgt = ((tgt - vec3(1.0)) * sc + vec3(1.0)) * mx;
			// 雪线以上不收色域（2026-12-07）：守卫只有「草带 70~110° / 土带 28~48°」两条，
			// 雪色（偏冷灰，H≈200~240°）离草带更近 → 被判成草，wgt=1 整像素换成 H110° 绿。
			// 雪面必须能保留自己的蓝灰，否则任何底色标定都在跟一条绿带打架。
			qc = mix(qc, tgt, wgt * (1.0 - sn_gate_px));
		}
		albc = srgb_to_lin(clamp(qc, vec3(0.0), vec3(1.0)));
	}
	// ---- 近景手绘质感 v2（2026-11-12 第五轮「噪声太丑」重设计，gstyle=1 且 tex>0）----
	// 放在平涂**之后**：档内叠加纹理，纹理不会被量化抹掉；档界有墨缝兜住（见上）。
	// 旧版五层全是「亮度随机调制」均匀撒满全屏，读成脏斑/迷彩（用户原话「太丑」）。
	// v2 按手绘板实际画法分三层，每层都有明确的结构语义：
	//   A 大色斑 —— ~9.5 m 有机硬边形状，把每个平涂档再劈成亮/暗两个子调（±4.5%）。
	//     手绘地面的主结构是「形状」不是「噪点」；形状要大、边要干脆。
	//   B 草叶笔触 —— 方向由 15 m 流场缓慢转动（旧版 33° 固定角全屏同向，读成斜纹）；
	//     两级 2.2 m × 0.55 m / 0.8 m × 0.2 m 各向异性，只取阈值以上的**暗**笔触
	//     + 一档更淡的亮笔触。稀疏 + 有向 = 笔触；均匀 + 全向 = 噪声。
	//   C 近距砂点 —— 0.16 m 双向 ±，只在 2 m 内活（蹲下才看得见的颗粒）。
	// 笔触按 fp 提前退场（>5 m 消失），30 m 俯视只剩大色斑——不会排线。
	// 整体亮度包络收紧到 ±15%（旧 clamp ±45% 是脏感来源之一）。
	if (ground_legacy > 0.5 && gstyle > 0.5) {
		float ktx = clamp(gstyle_tex, 0.0, 2.0);
		vec3 gx = lin_to_srgb(albc);
		// A 大色斑（两档硬边劈分）
		// 边宽必须按「屏幕像素」定，不能按值域定（2026-11-12 第六轮实测）：
		// 值域宽度 × 场梯度 = 屏幕宽度，掠射角下梯度大 → 一条 60 px 宽的深色斜带。
		// 这里先把差值除以 fwidth 换算成像素，再在 ±1 px 上做 smoothstep，边宽恒定。
		// 同时按足迹退净：30 m 俯视 fp≈0.048 时这层会把档界整个盖住 → 迷彩斑。
		float pa = vnoise(wpos.xz * 0.1050 + vec2(231.0, 613.0));
		float fpa = max(fwidth(pa), 1e-5);
		float sfa = ((int(dbg_tex_fade + 0.5) & 1) == 1) ? 1.0 : (1.0 - smoothstep(0.020, 0.045, fp));
		float pt = smoothstep(-1.0, 1.0, (pa - 0.5) / fpa) * sfa - 0.5 * sfa;
		// B 笔触（流场方向）：同样换算成像素阈值
		float ang = (vnoise(wpos.xz * 0.0667 + vec2(713.0, 97.0)) - 0.5) * 2.4;
		float ca = cos(ang);
		float sa = sin(ang);
		vec2 spt = mat2(vec2(ca, sa), vec2(-sa, ca)) * mp;
		float st1 = vnoise(vec2(spt.x * 0.4545, spt.y * 1.8182) + vec2(613.0, 37.0));
		float st2 = vnoise(vec2(spt.x * 1.2500, spt.y * 5.0000) + vec2(37.0, 511.0));
		float fs1 = max(fwidth(st1), 1e-5);
		float fs2 = max(fwidth(st2), 1e-5);
		float sbf = ((int(dbg_tex_fade + 0.5) & 2) == 2) ? 1.0 : (1.0 - smoothstep(0.030, 0.050, fp));
		float sk1 = smoothstep(-1.0, 1.0, (st1 - 0.640) / fs1) * sbf;
		float sk2 = smoothstep(-1.0, 1.0, (st2 - 0.700) / fs2) * sbf
				* (1.0 - ggrass * 0.5);
		float lk1 = (1.0 - smoothstep(-1.0, 1.0, (st1 - 0.300) / fs1)) * sbf;
		// C 近距砂点（0.16 m，双向 ±）
		float gd = vnoise(mp * 6.2500 + vec2(71.0, 691.0));
		float fgd = max(fwidth(gd), 1e-5);
		float gcf = ((int(dbg_tex_fade + 0.5) & 4) == 4) ? 1.0 : (1.0 - smoothstep(0.006, 0.014, fp));
		float grain = (smoothstep(-1.0, 1.0, (gd - 0.600) / fgd) - 0.5) * 2.0 * gcf;
		float tx = pt * 0.090                // A ±4.5%
				- sk1 * 0.045                  // B1 暗笔触（36% 覆盖）
				- sk2 * 0.030                  // B2 细暗笔触（草密处减半）
				+ lk1 * 0.025                  // B1 亮笔触（更淡）
				+ grain * 0.035;               // C ±3.5%
		float gtex = tx * ktx;
		albc = srgb_to_lin(clamp(gx * clamp(1.0 + gtex, 0.85, 1.15),
				vec3(0.0), vec3(1.0)));
	}
	// ---- 中远景皱褶（2026-11-12 远处发平专项，默认关）----
	// 手绘 A/B/C 层在 fp 0.020~0.050（≈5~11 m）整层归零后，30 m 外只剩平涂档色。
	// 这一档用 2.4 m + 4.3 m 两层低频接棒，按 λ 的统一判据退场
	// （0.15λ=0.36、0.22λ=0.53 m/px，≈120~200 m），因此 30/60/80 m 都在窗内。
	// 只乘明度：色相/饱和度由 sRGB 三通道同倍缩放保持，绿系不会被拉成迷彩。
	if (mfar_mul > 0.0001) {
		// 接棒窗：手绘 A/B/C 在 fp 0.020~0.050 退净，这一档从 0.014 起升到 0.030 满，
		// 两段重叠一档，避免「近处两套纹理叠加、5 m 处断层」。
		float mf_on = smoothstep(0.014, 0.030, fp);
		// 足迹：默认各向同性（f_lat = f_dep = fp，行为与 2026-11-12 版逐位一致）。
		// mfar_mode=2 时拆成「沿视线纵深 / 垂直视线横向」两个方向，各自按自己的 λ 判退场——
		// 第一人称掠射下两者差 12~50 倍，用一个 max 会把横向还能分辨的尺度也一起砍掉。
		float f_dep = fp;
		float f_lat = fp;
		vec2 ac = wpos.xz;
		if (mfar_mode > 1.5) {
			vec3 cd = CAMERA_DIRECTION_WORLD;
			vec2 fwd2 = normalize(vec2(cd.x, cd.z) + vec2(1e-5, 0.0));
			vec2 rgt2 = vec2(-fwd2.y, fwd2.x);
			vec2 ddx = dFdx(wpos.xz);
			vec2 ddy = dFdy(wpos.xz);
			f_dep = max(abs(dot(ddx, fwd2)), abs(dot(ddy, fwd2)));
			f_lat = max(abs(dot(ddx, rgt2)), abs(dot(ddy, rgt2)));
			ac = vec2(dot(wpos.xz, fwd2), dot(wpos.xz, rgt2));
		}
		if (mfar_mode > 2.5) {
			// 连续尺度梯（2026-11-12「远近纹理不一致」专项，默认关）：
			// 手感问题是 12~35 m 出现一条「干净的带」——手绘 A/B/C 在 fp 0.020~0.050 退净，
			// 而 1.3/2.4/4.3 三层又在 fp 0.29/0.53/0.95 先后归零，中间没有任何一层满强度。
			// 改成 0.9→10.5 m 六个倍频（×1.6 递增），窗口两两重叠两倍：
			// 任何一个足迹下都有 2~3 层在 0.5 以上，颗粒尺度随距离连续变大，而不是突然换材质。
			float mfu = 0.0;
			mfu += (vnoise(ac / 0.9 + vec2(311.0, 97.0)) - 0.5) * 2.0
					* smoothstep(0.030, 0.070, fp) * (1.0 - smoothstep(0.16, 0.25, fp)) * 0.34;
			mfu += (vnoise(ac / 1.5 + vec2(83.0, 419.0)) - 0.5) * 2.0
					* smoothstep(0.070, 0.130, fp) * (1.0 - smoothstep(0.27, 0.42, fp)) * 0.32;
			mfu += (vnoise(ac / 2.5 + vec2(571.0, 233.0)) - 0.5) * 2.0
					* smoothstep(0.120, 0.240, fp) * (1.0 - smoothstep(0.45, 0.70, fp)) * 0.28;
			mfu += (vnoise(ac / 4.0 + vec2(197.0, 43.0)) - 0.5) * 2.0
					* smoothstep(0.200, 0.380, fp) * (1.0 - smoothstep(0.72, 1.12, fp)) * 0.26;
			mfu += (vnoise(ac / 6.5 + vec2(733.0, 311.0)) - 0.5) * 2.0
					* smoothstep(0.330, 0.620, fp) * (1.0 - smoothstep(1.17, 1.82, fp)) * 0.23;
			mfu += (vnoise(ac / 10.5 + vec2(29.0, 887.0)) - 0.5) * 2.0
					* smoothstep(0.530, 1.000, fp) * (1.0 - smoothstep(1.89, 2.94, fp)) * 0.20;
			if (mfar_mode > 3.5) {
				// 对马岛尺度顶层（2026-11-13）：他们的地形是 512 texel / 200 m ≈ 39 cm/texel，
				// 我们的细节层是 1.56 cm——于是 40 m 外就归零。这里补 16 / 25 / 40 m 三层，
				// 窗口按「绝对足迹」而不是 λ 比例定：60~80 m（fp 0.9~1.5）正好全开，
				// 45 m 内基本不进来，所以近中景不会被大色块污染。
				mfu += (vnoise(ac / 16.0 + vec2(151.0, 733.0)) - 0.5) * 2.0
						* smoothstep(0.60, 1.20, fp) * (1.0 - smoothstep(4.0, 7.0, fp)) * 0.16;
				mfu += (vnoise(ac / 25.0 + vec2(617.0, 89.0)) - 0.5) * 2.0
						* smoothstep(0.60, 1.20, fp) * (1.0 - smoothstep(4.5, 8.0, fp)) * 0.13;
				mfu += (vnoise(ac / 40.0 + vec2(43.0, 419.0)) - 0.5) * 2.0
						* smoothstep(0.60, 1.20, fp) * (1.0 - smoothstep(5.0, 9.0, fp)) * 0.10;
			}
			float mfq = mfu * mfar_mul * mf_on;
			albc *= 1.0 + mfq;
			albc.g *= 1.0 + mfq * 0.20;
		} else {
		// 每一层的横向/纵深波长各自带倍率；各向同性下 l = d，两个窗相同，min 等价于原来那一个窗。
		float l1 = 1.3 * mfar_scale * mfar_lat;
		float d1 = 1.3 * mfar_scale * mfar_dep;
		float l2 = 2.4 * mfar_scale * mfar_lat;
		float d2 = 2.4 * mfar_scale * mfar_dep;
		float l3 = 4.3 * mfar_scale * mfar_lat;
		float d3 = 4.3 * mfar_scale * mfar_dep;
		float mw1 = min(1.0 - smoothstep(d1 * 0.15, d1 * 0.22, f_dep),
				1.0 - smoothstep(l1 * 0.15, l1 * 0.22, f_lat));
		float mw2 = min(1.0 - smoothstep(d2 * 0.15, d2 * 0.22, f_dep),
				1.0 - smoothstep(l2 * 0.15, l2 * 0.22, f_lat));
		float mw3 = min(1.0 - smoothstep(d3 * 0.15, d3 * 0.22, f_dep),
				1.0 - smoothstep(l3 * 0.15, l3 * 0.22, f_lat));
		float mf1 = (vnoise(vec2(ac.x / d1, ac.y / l1) + vec2(311.0, 97.0)) - 0.5) * 2.0;
		float mf2 = (vnoise(vec2(ac.x / d2, ac.y / l2) + vec2(83.0, 419.0)) - 0.5) * 2.0;
		float mf3 = (vnoise(vec2(ac.x / d3, ac.y / l3) + vec2(571.0, 233.0)) - 0.5) * 2.0;
		float mfu = mf1 * 0.40 * mw1 + mf2 * 0.36 * mw2 + mf3 * 0.24 * mw3;
		float mfq = mfu * mfar_mul * mf_on;
		albc *= 1.0 + mfq;
		// 亮处偏嫩绿、暗处偏深绿：只加 0.20 倍的绿通道偏移，饱和度变化 <1%
		albc.g *= 1.0 + mfq * 0.20;
		}
	}
	// ---- 连续色场专用花纹（2026-12-02 v2）----
	// 32 m 手排花纹：R 亮草 / G 暗草 / B 薄土，1024 px = 32 m，可平铺。
	// 2026-12-02 诊断（实拍 pattern=1/0 对照）：旧版 R 40% / G 27% 覆盖、单块最大 20 m、
	// 贴图不接缝且按世界轴 32 m 精确重复；上屏是“田野迷彩/墙纸”，泥滩上也会铺土斑，
	// 花纹压过地貌边界。底子（连续色场 + 吸附 0.6）本身没有这些问题，故只改花纹层。
	// 本版四条口径：
	//   ① 密度：R ~11% / G ~11% / B ~3%，其余 71% 保持连续色场；
	//   ② 尺度/方向：斜向草甸带切成 4~9 m 段并留缺口，暗团 5~8 m，土点 1~2 m；
	//   ③ 绑定地貌：只在草地（ggrass）、缓坡（ngw.y）、岸线以上、非湿泥处出现；
	//   ④ 破重复：低频域弯曲 ±4 m 揉掉 32 m 方格，150 m 外整层退场。
	if (zone_flat < 0.5 && pattern_on > 0.5 && palette_snap > 0.001) {
		float dryp = 0.0;
		if (zone_dry_on > 0.5) {
			dryp = sem_texel(zone_dry_tex, wpos.xz);
		}
		float drp = smoothstep(0.08, 0.28, dryp);
		// 地貌绑定：草面拿满额；泥/沙/岩（ggrass=0）、陡坎、岸带、湿泥直接不收花纹。
		// 这样花纹的边界永远落在已有的地貌线里，而不是横切整片地形的一张贴纸。
		float pat_ok = smoothstep(0.10, 0.40, ggrass);
		pat_ok *= smoothstep(0.78, 0.94, ngw.y);
		pat_ok *= smoothstep(1.5, 5.0, wpos.y - water_y);
		pat_ok *= 1.0 - smoothstep(0.70, 0.92, vaux.x);
		pat_ok *= 1.0 - smoothstep(90.0, 150.0, distance(wpos, CAMERA_POSITION_WORLD));
		// 低频弯曲：只弯采样坐标、不改纹理，把 32 m 方格揉成 48 m 尺度的起伏。
		float pw = vnoise(wpos.xz * 0.021 + vec2(431.0, 733.0)) - 0.5;
		vec2 pwp = wpos.xz + vec2(pw, -pw * 0.7) * 8.0;
		vec3 gp = texture(ground_pat_tex, pwp / 32.0 + vec2(0.18, 0.30)).rgb;
		// mipmap 之后 gp 是“覆盖率”；用像素足迹给 0.5 阈值加抗锯齿，远处不闪也不锁硬边。
		float pe = max(max(fwidth(gp.r), fwidth(gp.g)), fwidth(gp.b));
		pe = clamp(pe, 0.004, 0.090);
		float la2 = smoothstep(0.50 - pe, 0.50 + pe, gp.r);
		float lb2 = smoothstep(0.50 - pe, 0.50 + pe, gp.g);
		float lc2 = smoothstep(0.50 - pe, 0.50 + pe, gp.b);
		// 2026-12-04 用户口径「降低密度，靠地面本身配色」：草降到 3 株/格后地面露出
		// 七成，草地观感要由地面自己撑起来 —— 暗草块从 ×0.80 压到 ×0.62（实测地面
		// 最暗 p10 V 0.592 → 目标 ≤0.45），亮草块同时收掉偏黄（蓝通道 1.00 → 1.04）。
		vec3 lac2 = mix(vec3(1.20, 1.22, 1.04), vec3(1.16, 1.11, 0.94), drp);
		vec3 lbc2 = mix(vec3(0.62, 0.76, 0.68), vec3(0.87, 0.80, 0.72), drp);
		vec3 lcc2 = mix(vec3(0.98, 0.90, 0.76), vec3(0.96, 0.88, 0.74), drp);
		albc = mix(albc, albc * lac2, la2 * 0.85 * pat_ok);
		albc = mix(albc, albc * lbc2, lb2 * 0.76 * pat_ok);
		albc = mix(albc, albc * lcc2, lc2 * 0.45 * pat_ok);
	}
	// ---- 分区纯色（I 项）：整块替换反照率 ----
	// 放在所有颜色项（季节分级 / 四层 / 线稿 / 轮廓墨）之后：它要的是「一块地一个颜色」，
	// 不是「在已有颜色上再叠一层」。开着的档位里前面那些颜色计算都白算，但那是出图的代价，
	// 生产默认 zone_on=0 时这一整段一个像素都不进（uniform 分支不产生像素级发散）。
	// 成本（J 项最重档＝尺寸分层 + 拉长 + 语义绑色）：
	//   2 次 vnoise（域扭曲）+ 1 次 vnoise（方向场）+ 25 格 Voronoi + 73 次语义贴图采样。
	// 生产默认 zone_on=0 时这一整段一个像素都不进（uniform 分支不产生像素级发散）。
	// ---- 直角递归拼块（K6/K7，2026-11-11）：整块替换反照率，无接缝着色 ----
	// 成本：0 次贴图、4 次 vnoise（坐标揉弯）；约 57 次 hash12（块求值 + 8 个邻块取色采样）。
	// 颗粒层沿用前面的 3 m paint（那 1 次采样 + 1 次 vnoise 在 paint 档本来就要付）。
	if (zone_rect_on > 0.5) {
		float rc = max(zone_rect_cell, 2.0);
		// 揉弯求值坐标：两段波长——粗段 ≈ 7 m（整条边轻微弓起）、细段 ≈ 0.9 m（边上小豁口）。
		// 只弯坐标、不改拓扑：台阶 / 断点 / 三岔仍来自递归单刀切，块界仍贴着地形起伏。
		vec2 rwp = wpos.xz;
		// v13 块界曲线化：块界主扭曲（波长 18/7 m），见 zone_bnd_warp 注释。
		if (zone_bnd_warp > 0.001) {
			rwp += vec2(
				sin(wpos.z * 0.349 + 1.7) * 1.2 + sin(wpos.z * 0.897 + wpos.x * 0.31 + 4.2) * 0.5,
				sin(wpos.x * 0.327 + 3.1) * 1.2 + sin(wpos.x * 0.861 + wpos.z * 0.29 + 2.8) * 0.5) * 2.4;
		}
		if (zone_rect_warp > 0.001) {
			vec2 wv = vec2(
				vnoise(rwp * 0.14 + vec2(913.0, 137.0)) - 0.5
					+ 0.55 * (vnoise(rwp * 1.10 + vec2(53.0, 611.0)) - 0.5),
				vnoise(rwp * 0.14 + vec2(317.0, 631.0)) - 0.5
					+ 0.55 * (vnoise(rwp * 1.10 + vec2(719.0, 401.0)) - 0.5));
			rwp += wv * (zone_rect_warp / 0.775);
		}
		// flat 键专用坐标：扭曲后、量化/旋转前（flat 格自带 irot 内旋，不吃外面的量化/旋转）。
		vec2 bwp = rwp;
		// 台阶挖边（K8）：判块坐标先量化到 zone_rect_step 的格点。
		// 量化必须在世界轴向上做（台阶才是横竖的），所以顺序是「揉弯 → 量化 → 旋转」：
		// 轴对齐的块边量化之后仍是同一条直线，只有先把它转到与格点成几度，
		// 量化才会把这条斜边咬成横竖台阶。
		// 淡出：台阶在屏幕上的步长 = zone_rect_step / 像素足迹，小于 step_px 时按比例退回
		// 未量化坐标（否则 30 m 处 1 px 级的台阶会随相机移动闪）。
		float rstep = 0.0;
		float rca = 1.0;
		float rsa = 0.0;
		if (zone_rect_step > 0.001) {
			float fw = max(length(dFdx(rwp)), length(dFdy(rwp)));
			float spx = zone_rect_step / max(fw, 1e-6);
			float sk = smoothstep(zone_rect_step_px * 0.7, zone_rect_step_px * 1.3, spx);
			rwp = mix(rwp, floor(rwp / zone_rect_step) * zone_rect_step, sk);
			rstep = zone_rect_step * sk;
		}
		if (abs(zone_rect_rot) > 0.0001) {
			rca = cos(zone_rect_rot);
			rsa = sin(zone_rect_rot);
			rwp = vec2(rwp.x * rca - rwp.y * rsa, rwp.x * rsa + rwp.y * rca);
		}
		vec2 rq = floor(rwp / rc);
		vec2 rf = rwp / rc - rq;
		float rde;
		vec2 rb0;
		vec2 rb1;
		float rlvl;
		float rbid = 0.0;
		uint fkey = 0u;
		// 提到分支外：兜底取 k0 与调试通道都要用整数格坐标（v5.4）。
		ivec2 ib0 = ivec2(0);
		ivec2 ib1 = ivec2(0);
		if (zone_flat > 0.5) {
			// T-008 v5：整数域分块。键与划分只吃整数；浮点只用来把整数包围盒换成米。
			// v13：键坐标用扭曲后的 bwp——块界变曲线；rb0/rb1 随之落在扭曲坐标系，
			// rwp 也指回 bwp，K11/K12 的缝距离带自动贴着曲线走。
			fkey = flat_key_at(bwp, ib0, ib1);
			rb0 = vec2(ib0) * (1.0 / 256.0);
			rb1 = vec2(ib1) * (1.0 / 256.0);
			rwp = bwp;
			rde = 1.0;
			rlvl = 0.0;
		} else {
			rbid = rect_core(rq, rf, rde, rb0, rb1, rlvl);
		}
		// 测量：这一像素是否真的吃到渗染/层叠板（供 zone_id_debug=6 同帧出「色族+生效带」）。
		float seam_hit = 0.0;
		// 接缝倒角（K9）：把块界两侧 bw 米内的法线朝缝里掰，做成一圈浅倒角/浅凹槽。
		// 立体感只来自光照（太阳或视角一动，亮暗会换边），不加任何暗带/亮带/阴影。
		// 方向的取法：块是轴对齐矩形，四条边里最近的那条就是缝；法线往里掰。
		if (zone_bevel_w > 0.001) {
			vec2 bd0 = rwp - rb0;
			vec2 bd1 = rb1 - rwp;
			float beL = bd0.x;
			float beR = bd1.x;
			float beB = bd0.y;
			float beT = bd1.y;
			float bde = min(min(beL, beR), min(beB, beT));
			vec2 bed = vec2(0.0, 1.0);
			if (bde == beL) {
				bed = vec2(-1.0, 0.0);
			} else if (bde == beR) {
				bed = vec2(1.0, 0.0);
			} else if (bde == beB) {
				bed = vec2(0.0, -1.0);
			}
			// 反旋转回世界（rwp 是旋转后的坐标）
			vec2 bwd = vec2(bed.x * rca + bed.y * rsa, -bed.x * rsa + bed.y * rca);
			float bt = clamp(1.0 - bde / zone_bevel_w, 0.0, 1.0);
			// 斜率从带边 0 单调升到缝上最大：整条带是一面坡，两条坡在缝上对成 V 形浅槽。
			// 带边用 smoothstep 收零，不留硬折线；缝上留 15% 平台，V 底不抖。
			float bpr = smoothstep(0.0, 0.85, bt);
			// 带宽不足 ~1.5 px 时淡出：远处倒角会变噪点；近处（带宽几十 px）全量。
			float bwpx = zone_bevel_w / max(fp, 1e-6);
			float bfade = smoothstep(1.2, 2.4, bwpx);
			float bsl = tan(radians(clamp(zone_bevel_deg, 0.0, 60.0))) * bpr * bfade
					* zone_bevel_amt;
			if (bsl > 0.001) {
				vec3 bnw = normalize(nw - vec3(bwd.x, 0.0, bwd.y) * bsl);
				NORMAL = normalize((VIEW_MATRIX * vec4(bnw, 0.0)).xyz);
			}
		}
		int rci;
		int fk = 0;
		int ffam = 0;
		if (zone_flat > 0.5) {
			// §2.7：一次键 + ≤4 次表取 + 一次取色。未命中才走兜底（单独计数，见 GDScript 报表）。
			int fval = 0;
			bool fhit = flat_bake_on > 0.5 && flat_tbl_fetch(fkey, fval) == 1;
			if (fhit) {
				// T-022：族占 3 bit（原 &3 会把 f4/f5 截断成 f0/f1），k 仍占低 4 bit。
				ffam = (fval >> 4) & 7;
				fk = fval & 15;
			} else {
				ffam = flat_fam(rb0, rb1);
				if (flat_elev_on > 0.5) {
					// T-027：远景兜底也按海拔分档（与 _flat_elev_k 同式：4 条界线 = 5 档，
					// 族内错开 ELEV_OFF 米；f4 雪原反号，越高越亮）。
					vec2 euv = (wpos.xz - flat_elev_rect.xy) * flat_elev_rect.zw;
					float eh = texture(flat_elev_tex, clamp(euv, vec2(0.002), vec2(0.998))).r
							+ flat_elev_off[ffam];
					int band = 0;
					if (eh >= flat_elev_cut[0]) { band++; }
					if (eh >= flat_elev_cut[1]) { band++; }
					if (eh >= flat_elev_cut[2]) { band++; }
					if (eh >= flat_elev_cut[3]) { band++; }
					int rel = (ffam == 4) ? band : 4 - band;
					fk = min(int(flat_k_lo[ffam]) + rel, int(flat_k_hi[ffam]));
				} else {
					fk = ground_noise_on > 0.5
							? int(flat_k_lo[ffam]) + flat_noise_st((rb0 + rb1) * 0.5)
							: flat_k_block(rb0, rb1, int(flat_k_lo[ffam]));
				}
			}
			// T-023 v5 连续内芯·放大容器：
			// L0 32 m 容器 → L1 容器内芯（半宽 8–10 m）→ L2 芯内小芯（半宽 3–4 m），
			// 每层只 +0/+1，颜色 = 基色 k + d2。
			// 块内小片层已于 2026-11-17 删除：一块只有一个 k，只有容器套层会再叠层。
			if (ground_noise_on > 0.5 || flat_elev_on > 0.5) {
				// T-024：档位在烘焙期已按块由三尺度噪声定死，块内不叠套层。
				// T-027：海拔分档必须「同高同色」，块内 ±1 会把等高线打碎成格子，一并跳过。
			} else if (blockjit_on > 0.5) {
				fk = flat_nest_k(ib0, ib1, fk, int(flat_k_lo[ffam]));
			}
			rci = flat_pal_idx(ffam, fk);
		} else {
			rci = rect_pick(rbid, rb0, rb1, rstep, rca, rsa);
		}
		albc = zone_pal[rci];
		// 平涂块间明度差：同一块内保持一致，块界清晰；幅度约 ±8%，不靠花纹撑对比。
		if (zone_flat > 0.5) {
			float bh = hash12(vec2(float(fkey) * 0.37, float(fkey) * 0.91));
			albc *= 0.92 + 0.16 * bh;
			// 块界 1.2 m 羽化：只混邻块色，不改块形；远看不会变成 10 m 软渐变，
			// 近看把 90° 直角台阶磨成一段可读的过渡。
			vec2 bd0 = bwp - rb0;
			vec2 bd1 = rb1 - bwp;
			float beL = bd0.x;
			float beR = bd1.x;
			float beB = bd0.y;
			float beT = bd1.y;
			float bde = min(min(beL, beR), min(beB, beT));
			if (bde < 1.2) {
				vec2 nrm = vec2(0.0, 1.0);
				if (bde == beL) {
					nrm = vec2(-1.0, 0.0);
				} else if (bde == beR) {
					nrm = vec2(1.0, 0.0);
				} else if (bde == beB) {
					nrm = vec2(0.0, -1.0);
				}
				ivec2 nb0 = ivec2(0);
				ivec2 nb1 = ivec2(0);
				uint nkey = flat_key_at(bwp + nrm * 0.35, nb0, nb1);
				int nval = 0;
				if (flat_tbl_fetch(nkey, nval) == 1) {
					int nfam = (nval >> 4) & 7;
					int nk = nval & 15;
					vec3 ncol = zone_pal[flat_pal_idx(nfam, nk)];
					float nbh = hash12(vec2(float(nkey) * 0.37, float(nkey) * 0.91));
					ncol *= 0.92 + 0.16 * nbh;
					float ew = 0.90 * (1.0 - smoothstep(0.0, 1.20, bde));
					albc = mix(albc, ncol, ew);
				}
			}
		}
		// ---- 手排平涂色图（2026-11-22）----
		// 这一刀把平涂的「块色」换成世界坐标的一张手排色图：色块位置、形状、边界都由
		// 1024 贴图预先画好，不再由 6 m 直角拼块的块 id 决定。平涂的硬边和清晰度保留，
		// 但块界台阶从根上消失。放在块色/块间明度差/1.2 m 羽化之后，保证这些块级变化
		// 一个像素都不留在画面上；后面的岸线、干地、颗粒照旧。
		if (zone_flat > 0.5 && flat_ground_on > 0.5) {
			vec2 fuv = wpos.xz / max(flat_ground_tile, 1.0) + flat_ground_ofs;
			albc = texture(flat_ground_tex, fuv).rgb;
			// B 项：坡面等高线。世界 Y 每 0.5 m 一条，只在坡面画（平地法线 y≈1 时 mask=0）。
			// 线宽用 fwidth(wpos.y) 保持 1~2 像素；不依赖 UV2 曲率场，流式区块同样生效。
			float cstep = 1.0;
			float cdist = abs(fract(wpos.y / cstep) - 0.5) * cstep;
			float cwid = max(fwidth(wpos.y), 0.004);
			float cline = 1.0 - smoothstep(0.0, cwid * 1.6, cdist);
			float slope_mask = 1.0 - smoothstep(0.90, 0.97, ngw.y);
		}
		// 干盆掩膜一次取样，供「沙面免黑斑」「旱原底色」两段共用（2 m/texel，一次即可）。
		float dryv0 = 0.0;
		if (zone_dry_on > 0.5) {
			dryv0 = (zone_flat > 0.5 && flat_ground_on > 0.5)
					? sem_texel_lin(zone_dry_tex, wpos.xz)
					: sem_texel(zone_dry_tex, wpos.xz);
		}
		// 沙面没有深色地斑（patch 模板已跳过），用 1.1 m 颗粒补一点粗砂的明暗，
		// 否则整片沙只剩大色块，近看像一张塑料布。
		if (ffam == 5 && zone_flat > 0.5) {
			float sg = vnoise(wpos.xz * 0.90 + vec2(211.0, 47.0));
			albc *= 0.95 + 0.10 * sg;
		}
		// 旱原底色必须先于花纹（否则花纹被枯草覆盖）
		if (zone_flat > 0.5 && zone_dry_on > 0.5
				&& (flat_ground_on < 0.5 || ffam == 5)) {
			float steppe_w = smoothstep(0.08, 0.20, dryv0)
					* (1.0 - smoothstep(0.42, 0.54, dryv0));
			if (steppe_w > 0.001) {
				vec3 straw = vec3(0.340, 0.355, 0.200);
				straw *= 0.92 + 0.16 * vnoise(wpos.xz * 0.080 + vec2(71.0, 19.0));
				albc = mix(albc, straw, steppe_w * 0.80);
			}
			// 干地连续底色：旱/草原交界按 dryv0 连续混，而不是按 6 m 块心切换，
			// 这样坡上不会出现一排 6 m 直角台阶。
			float dryw = smoothstep(0.30, 0.50, dryv0);
			if (dryw > 0.001) {
				vec3 dryc = vec3(0.470, 0.435, 0.270);
				dryc *= 0.94 + 0.12 * vnoise(wpos.xz * 0.120 + vec2(317.0, 71.0));
				albc = mix(albc, dryc, dryw * 0.90);
			}
		}
		// ---- T-032 地面纹理补充（2026-11-17 / v9 2026-11-18）----
		// v6（用户：像纹理一样普遍）：取消 26 m 疏密闸门 —— 每个 6 m 超格都出图案，
		// 两成超格用碎点池（模板 5..8），其余用散布池（0..4，2 大 3 小多尺度）。
		// 颜色 = 本块阶梯槽 − off1 / − off2（v8 深度抖动：30% −2/−5、40% −3/−6、30% −4/−7）。
		// v9（用户：不够美观）三处：
		//   D-1 patch_cool——图案色往冷色偏（少红多蓝），越深偏越多，读成「湿草偏蓝」
		//       而不是灰绿墨点；
		//   D-2 模板重生成——深二档只占斑芯（55% 半径），外圈全是一档渐变晕；
		//   C-1 远景值 3 = 浅一档——0.375 m 格只扫到斑缘时用半深，消直角台阶。
		if (zone_flat > 0.5 && patch_on > 0.5 && ffam != 4 && ffam != 5) {
			vec2 pq = wpos.xz / 0.046875;
			ivec2 q = ivec2(floor(pq));
			ivec2 sc = ivec2(floor(vec2(q) / 64.0));
			ivec2 lc = q - sc * 64;
			vec2 scf = vec2(sc);
			bool is_spec = true;   // 平涂只用碎点池，避免大块斑在平色上读成污渍
			int tpl = 5 + int(hash12(scf + vec2(17.3, 4.1)) * 3.999);
			int rot = int(hash12(scf + vec2(91.3, 29.1)) * 3.999);
			int mir = hash12(scf + vec2(57.7, 73.9)) > 0.5 ? 1 : 0;
			int lv = patch_level(lc, tpl, rot, mir);
			float lf = smoothstep(0.035, 0.060, fp);   // 0 = 近（0.09375 m 细格），1 = 远（0.375 m）
			if (lv > 0 && lf < 1.0) {
				vec3 pc = lv == 1 ? albc * vec3(0.92, 0.95, 0.88) : albc * vec3(0.78, 0.86, 0.82);
				albc = mix(albc, pc, 1.0 - lf);
			}
			if (lf > 0.0) {
				// 细格已不足 2 px：改用 16×16 均值（0.375 m 格），小斑轮廓在远处仍能保住。
				ivec2 lc8 = ivec2(floor(wpos.xz / 0.1875)) - sc * 16;
				int lv2 = patch_level_lo(lc8, tpl, rot, mir);
				// 0.375 m 格在 fp > 0.30（约 1.25 px）后才彻底退掉。
				float cf = 1.0 - smoothstep(0.18, 0.30, fp);
				if (lv2 > 0 && cf > 0.0) {
					// 远景同一套模板只做明度差，避免细格色阶在远处变噪点。
					float pd = lv2 == 3 ? 0.07 : (lv2 == 1 ? 0.10 : 0.20);
					albc = mix(albc, albc * (1.0 - pd), lf * cf);
				}
			}
		}
		// ---- 平涂装饰图（2026-11-23）：一张透明草簇图，只做深色轮廓 ----
		if (zone_flat > 0.5 && flat_decor_on > 0.5 && ffam != 4 && ffam != 5) {
			vec4 dec = texture(flat_decor_tex, wpos.xz / flat_decor_tile);
			float dm = smoothstep(0.25, 0.75, dec.a);
			float dfade = 1.0 - smoothstep(0.11, 0.24, fp);
			if (dm > 0.001 && dfade > 0.001) {
				vec3 dc = (dryv0 > 0.20)
						? albc * vec3(0.74, 0.66, 0.46)
						: albc * vec3(0.52, 0.70, 0.48);
				albc = mix(albc, dc, dm * dfade * 0.90);
			}
		}
		// 平涂多色层：硬边色斑层（亮草 / 暗草 / 薄土），边缘干脆，远处也能读出来。
		// 连续色场 + 色板吸附也叠同一套层：底子无 6 m 块界，花纹负责清晰度。
		// 平涂色图模式不再叠这套噪声层：色图本身已经画好色块，再叠一层会变成随机软斑。
		// 2026-12-02：连续路径改由 pattern_on 门控，不再要求 palette_snap>0.5；
		// 这样吸附权重降到 0.4 时硬边色斑仍在。palette_snap=0 时不长花纹，保持默认连续底。
		bool hand_col_layer = ((zone_flat > 0.5
				|| (pattern_on > 0.5 && palette_snap > 0.001)) && flat_ground_on < 0.5);
		if (hand_col_layer && ffam != 4 && ffam != 5) {
			float nA = vnoise(wpos.xz * 0.22 + vec2(3.0, 9.0));
			float nB = vnoise(wpos.xz * 0.38 + vec2(21.0, 5.0));
			float nC = vnoise(wpos.xz * 0.72 + vec2(13.0, 33.0));
			float aaA = clamp(fwidth(nA) * 0.55, 0.0006, 0.020);
			float aaB = clamp(fwidth(nB) * 0.55, 0.0006, 0.020);
			float aaC = clamp(fwidth(nC) * 0.55, 0.0006, 0.020);
			float la = smoothstep(0.575 - aaA, 0.575 + aaA, nA);
			float lb = smoothstep(0.620 - aaB, 0.620 + aaB, nB);
			float lc = smoothstep(0.700 - aaC, 0.700 + aaC, nC);
			float drm = smoothstep(0.08, 0.28, dryv0);
			vec3 lac = mix(vec3(1.08, 1.07, 0.92), vec3(1.05, 1.02, 0.86), drm);
			vec3 lbc = mix(vec3(0.82, 0.90, 0.84), vec3(0.88, 0.82, 0.70), drm);
			vec3 lcc = mix(vec3(0.97, 0.88, 0.70), vec3(0.94, 0.84, 0.68), drm);
			albc *= mix(vec3(1.0), lac, la * 0.70);
			albc *= mix(vec3(1.0), lbc, lb * 0.60);
			albc = mix(albc, albc * lcc, lc * 0.36);
			// 1.2 m 细斑：大斑给调子，小斑给「花纹」密度。
			float nD = vnoise(wpos.xz * 0.82 + vec2(41.0, 17.0));
			float aaD = clamp(fwidth(nD) * 0.55, 0.0006, 0.016);
			float ld = smoothstep(0.585 - aaD, 0.585 + aaD, nD);
			albc *= mix(vec3(0.945), vec3(1.055), ld * 0.75);
		}
		// ---- 岸线四带（2026-11-18，方向 2 水岸衔接）----
		// 平色板在 6862 行整块替换了 albc，_ground_color 烘焙的岸带因此不上屏，
		// 水面直接撞任意色族的块色，岸线是一条硬边。这里按世界高度补回四带，
		// 阈值/过渡宽/lerp 强度与 CPU 版 _ground_color 完全同式（连续权重，
		// 不会在 1 m 网格上出现台阶）。只认全局水位 WATER_Y；景点局部水面
		// （潭 / 山肩悬湖）水位更高，本轮不覆盖。
		if (shore_on > 0.5) {
			float sh_h = wpos.y;
			float sh_b1 = water_y + 0.6;
			float sh_b2 = water_y + 2.6;
			float sh_b3 = water_y + 5.0;
			float sh_k0 = smoothstep(water_y - 0.9, water_y + 0.9, sh_h);
			float sh_k1 = smoothstep(sh_b1 - 0.6, sh_b1 + 0.6, sh_h);
			float sh_k2 = smoothstep(sh_b2 - 0.6, sh_b2 + 0.6, sh_h);
			float sh_tr = sh_k2 * (1.0 - smoothstep(sh_b2, sh_b3, sh_h));
			// 2026-11-21 四轮：四带再乘「离水距离」衰减。旧版只按绝对高度铺，
			// 全图 5 m 以下的低地（低处草原/林缘）都会被染成滩涂；现在 10 m 外归零。
			float sh_amt = clamp(1.0 - vshore, 0.0, 1.0);
			albc = mix(albc, shore_under, 0.65 * (1.0 - sh_k0) * sh_amt);
			albc = mix(albc, shore_wet, 0.92 * sh_k0 * (1.0 - sh_k1) * sh_amt);
			albc = mix(albc, shore_dry, 0.86 * sh_k1 * (1.0 - sh_k2) * sh_amt);
			albc = mix(albc, shore_trans, 0.72 * sh_tr * sh_amt);
		}
		// T-008 测量口径：块 id 编码成颜色（配 albedo_debug 核「四距离块 id 一致」）。
		// 生产 zone_id_debug=0，不进这段。v5 的整数键版本挪到 rect 分支 debug 覆盖链的末尾：
		// flat 路径的 rbid 恒 0，写在这里会被下游 rbid 公式整屏刷成同一个常数。
		if (zone_id_debug > 0.5 && zone_flat < 0.5) {
			albc = vec3(0.02 + 0.90 * fract(rbid * 17.31),
					0.02 + 0.90 * fract(rbid * 7.77),
					0.02 + 0.90 * fract(rbid * 3.13));
		}
		// 块内明暗（允许 std≠0）：块心略亮、块缘略暗，幅度按 zone_rad。
		if (zone_rad > 0.001) {
			float rhalf = max(0.5 * min(rb1.x - rb0.x, rb1.y - rb0.y), 0.05);
			float tr = 1.0 - clamp(rde / rhalf, 0.0, 1.0);
			albc *= clamp(1.0 + zone_rad * (0.5 - tr) * 2.0, 0.55, 1.30);
		}
		// K11 缝渗染带 + K12 层叠板：共用一套「最近块边 = 缝 / 邻块也是草」判定。
		// 两侧的像素各按自己的块处理，缝两边天然对称（带宽只依赖沿缝方向坐标）。
		// 只作用于草-草缝：色板最后两槽是土褐，任一侧为褐即整体跳过（泥-草缝不做）。
		// 成本门槛：距离超过最大带宽的像素只付一次比较，不取邻块、不跑噪声。
		if (zone_bleed > 0.5 || zone_slab > 0.5) {
			vec2 ed0 = rwp - rb0;
			vec2 ed1 = rb1 - rwp;
			float eL = ed0.x;
			float eR = ed1.x;
			float eB = ed0.y;
			float eT = ed1.y;
			float ede = min(min(eL, eR), min(eB, eT));
			float hw_max = 0.5 * zone_bleed_w * (1.0 + zone_bleed_var);
			float shw = 0.5 * zone_slab_w;
			// 两条通道各有自己的最大带宽，门槛取大的那个；两条都关时这里根本不会进来。
			float ede_max = max(zone_bleed > 0.5 ? hw_max : 0.0, zone_slab > 0.5 ? shw : 0.0);
			float bleed_band = 0.0;
			float slab_band = 0.0;
			if (ede < ede_max) {
				vec2 edn = vec2(0.0, 1.0);
				float tan_c = rwp.x;
				if (ede == eL) {
					edn = vec2(-1.0, 0.0);
					tan_c = rwp.y;
				} else if (ede == eR) {
					edn = vec2(1.0, 0.0);
					tan_c = rwp.y;
				} else if (ede == eB) {
					edn = vec2(0.0, -1.0);
				}
				// 出边：必须跨过「当前像素到缝的距离」再加一格台阶，否则邻块会取到自己。
				// 只偏移 4 cm 时，`abs(nbid-rbid)` 只在缝边几厘米内成立，渗染带会缩成一条细线。
				float beps = ede + max(0.03, zone_rect_step * 1.05);
				vec2 nws = rwp + edn * beps;
				vec2 nq = floor(nws / rc);
				float nde;
				vec2 nb0;
				vec2 nb1;
				float nlv;
				float nbid = rect_core(nq, nws / rc - nq, nde, nb0, nb1, nlv);
				if (abs(nbid - rbid) > 1e-6) {
					int npal = max(int(zone_pal_n), 2);
					int nci = int(floor(hash12(vec2(nbid * 17.0, 3.0) + vec2(41.0, 7.0))
							* float(npal) - 1e-4)) % npal;
					if (rci < npal - 2 && nci < npal - 2) {
						// ---- K11 颜色：带内改块色反照率（关掉不影响层叠板） ----
						if (zone_bleed > 0.5) {
							// 带宽沿缝扰动 ±var：低频管「有宽有窄」，高频管「边缘毛糙」。
							// 两侧读同一个 tan_c，缝两边宽度一致。
							float wn = vnoise(vec2(tan_c * 0.30, 3.7)) * 0.70
									+ vnoise(vec2(tan_c * 1.70, 8.1)) * 0.30;
							float hw = 0.5 * zone_bleed_w * (1.0 - zone_bleed_var
									+ 2.0 * zone_bleed_var * wn);
							if (ede < hw) {
								float bt = 1.0 - ede / max(hw, 1e-3);
								// 带内图案：两层斑驳（约 0.55 m / 0.16 m），靠近缝更浓，
								// 边缘 smoothstep 收零。暗部留 30% 底色，避免读成均匀刷黑。
								float bp = vnoise(wpos.xz * 1.8 + vec2(17.0, 91.0)) * 0.62
										+ vnoise(wpos.xz * 6.2 + vec2(203.0, 47.0)) * 0.38;
								float bst = clamp(smoothstep(0.0, 1.0, bt)
										* mix(0.30, 1.0, smoothstep(0.20, 0.80, bp))
										* zone_bleed_amt, 0.0, 1.0);
								bleed_band = 1.0;
								seam_hit = 1.0;
								if (zone_bleed > 1.5) {
									// 墨色渗染：复用轮廓线的墨色，留 20% 底色 → 不是纯黑。
									albc = mix(albc, vec3(0.012, 0.010, 0.008), bst * 0.80);
								} else {
									// 深绿渗染：线性反照率约 (0.021, 0.040, 0.015)。
									albc = mix(albc, vec3(0.021, 0.040, 0.015), bst * 0.85);
								}
							}
						}
						// ---- K12 层叠板 / K13 缝沟：只掰 NORMAL，不改颜色 ----
						// 每块地是一块平板，只有紧贴缝的一段向下斜，两条斜边在缝上对成 V 形窄沟。
						// K13（2026-11-11）：原来 0→0.15 的 smoothstep 让整条带都在缓坡上，读成
						// 「接缝附近渐变」；改成肩部（st<0.62）完全水平，坡度只集中在靠缝的 38%，
						// 平地与沟壁有明确折线。缝宽由 zone_slab_w 定，角度由 zone_slab_deg 定。
						if (zone_slab > 0.5 && ede < shw) {
							float st = clamp(1.0 - ede / max(shw, 1e-3), 0.0, 1.0);
							// 肩部（st<0.45）完全水平，坡度只集中在靠缝的 55%：平地 → 折线 → 沟壁。
							float spr = smoothstep(0.45, 1.0, st);
							// 生产口径：缝底 2→10 cm 渐隐，近粗远细。
							float gaph = 1.0 - smoothstep(0.02, 0.10, ede);
							if (gaph > 0.001) {
								// 缝心压暗：近处用 seam_gk 保连续（1.8 px 不加黑会断）；
								// 远处宽度已撞 10 cm 上限，压暗回落到生产 0.55，
								// 否则 30 m 俯视 ΔV 0.122（生产 0.069）读成瓷砖勾缝。
								float gk = 0.55;
								albc = mix(albc, vec3(0.010, 0.009, 0.007), gaph * gk);
							}
							// 带宽不足 ~1.5 px 时淡出：远处会变噪点，近处全量。
							float swpx = zone_slab_w / max(fp, 1e-6);
							float sfade = smoothstep(1.2, 2.4, swpx);
							// 太阳压低时按比例收倾角（zone_slab_sun 每帧按 sin(elev) 更新）：
							// 背光侧不会跟着压成黑沟。
							float ss = tan(radians(clamp(zone_slab_deg, 0.0, 60.0)))
									* spr * sfade * zone_slab_sun;
							if (ss > 0.0005) {
								// edn 在旋转坐标里，掰法线要回世界空间。
								vec2 sdw = vec2(edn.x * rca + edn.y * rsa,
										-edn.x * rsa + edn.y * rca);
								vec3 snw = normalize(nw + vec3(sdw.x, 0.0, sdw.y) * ss);
								NORMAL = normalize((VIEW_MATRIX * vec4(snw, 0.0)).xyz);
							}
							slab_band = 1.0;
							seam_hit = 1.0;
						}
					}
					// 测量口径（配 albedo_debug 俯视）：白 = 生效像素。1 = 带 mask；
					// 2/3 = 按 bid 大小把缝两侧拆开，分别数像素量。
					if (zone_bleed_dbg > 0.5 || zone_slab_dbg > 0.5) {
						float mk = zone_slab_dbg > 0.5 ? slab_band : bleed_band;
						float side_ok = 1.0;
						if (zone_bleed_dbg > 2.5) {
							side_ok = rbid > nbid ? 1.0 : 0.0;
						} else if (zone_bleed_dbg > 1.5) {
							side_ok = rbid < nbid ? 1.0 : 0.0;
						}
						albc = vec3(0.9) * (mk * side_ok) + vec3(0.01);
					}
				}
			}
		}
		if (zone_id_debug > 5.5) {
			// 测量专用（6）：**同一帧**输出「色族 + 生效带」，避开两张图分开渲染时的
			// 1 px 对齐误差（30 m 斜视下 1 px ≠ 固定地面距离，环统计会串到草-草带）。
			// R = 色族（草 0.80 / 泥 0.20）、G = 这个像素是否真的吃到渗染/层叠板（0.90 / 0.02）。
			int npf = max(int(zone_pal_n), 2);
			albc = vec3(rci < npf - 2 ? 0.80 : 0.20, seam_hit > 0.5 ? 0.90 : 0.02, 0.02);
		} else if (zone_id_debug > 4.5) {
			// 测量专用（5）：按色号上平涂（第十轮，量各档面积占比与逐档渲染色）。
			// 0.010 + 0.012×ci：10 档落在 0.010~0.118，全程在 tonemap 线性段，不会糊成一档。
			albc = vec3(0.010 + 0.012 * float(rci), 0.010, 0.010);
		} else if (zone_id_debug > 1.5) {
			// 测量专用（2）：按**色族**上平涂，与 Voronoi 分支同口径（蓝=草族、绿=泥族）。
			// 这个分支之前只写在 Voronoi 路径里，rect 路径的 debug=2 会落到下面的随机块色，
			// 拿它当色族图会把草-草缝误判成泥-草缝（K12c 生产验证踩过）。
			// rect 没有第三族：色板前 npal-2 槽是草族，最后 2 槽是泥族。
			int npf = max(int(zone_pal_n), 2);
			albc = rci < npf - 2 ? vec3(0.05, 0.10, 0.90) : vec3(0.05, 0.80, 0.10);
		} else if (zone_id_debug > 0.5) {
			albc = vec3(0.05 + 0.80 * fract(rbid * 4373.0 + 0.137),
					0.05 + 0.80 * fract(rbid * 9271.0 + 0.371),
					0.05 + 0.80 * fract(rbid * 3121.0 + 0.713));
		}
		// flat 档的块 id 只能放在这一串 debug 覆盖之后：上面的 rbid 公式在 flat 路径里
		// rbid 恒 0（整数域不走 rect_core），否则会把 fkey 输出整屏刷成同一个常数。
		if (zone_id_debug > 0.5 && zone_id_debug < 1.5 && zone_flat > 0.5) {
			albc = vec3(float(fkey & 255u) / 255.0,
					float((fkey >> 8u) & 255u) / 255.0,
					float((fkey >> 16u) & 255u) / 255.0);
		}
	} else if (zone_on > 0.5) {
		float zcell = max(zone_cell, 0.5);
		// 域扭曲：把 Voronoi 的格点坐标整体揉弯，块界就从「直线多边形」变成不规则团块。
		// 频率按团块尺度定（一个团块宽度里约 1.6 个波长），幅度按格宽给。
		float zfq = 1.6 / zcell;
		vec2 zw = vec2(
			vnoise(wpos.xz * zfq + vec2(913.0, 137.0)) - 0.5,
			vnoise(wpos.xz * zfq + vec2(317.0, 631.0)) - 0.5) * zone_warp;
		vec2 zp = wpos.xz / zcell + zw;
		vec2 zc = floor(zp);
		vec2 zf = fract(zp);
		// 各向异性（J 项）：把相对向量沿一个低频角场压扁。
		// 角场波长约 36 m ⇒ 条带走向随区域缓慢转动，不会读成整片垄沟；
		// zone_elong=1 时这一段整体跳过（不产生方向噪声成本）。
		float zca = 1.0;
		float zsa = 0.0;
		if (zone_elong > 1.001) {
			float za = (vnoise(wpos.xz * 0.028 + vec2(517.0, 271.0)) - 0.5) * 2.4;
			zca = cos(za);
			zsa = sin(za);
		}
		// 搜索半径：均质 Voronoi 只用 3×3；加权 / 宽抖动后，一个点的势力范围可达 2 格，
		// 必须扩到 5×5，否则会在远处「突然漏出」不属于最近点的块。
		int zR = (zone_size > 0.001 || zone_jit > 1.01) ? 2 : 1;
		float zd1 = 8.0;
		float zd2 = 8.0;
		vec2 zid1 = zc;
		for (int y = -2; y <= 2; y++) {
			for (int x = -2; x <= 2; x++) {
				if (x > zR || x < -zR || y > zR || y < -zR) {
					continue;
				}
				vec2 g = vec2(float(x), float(y));
				// 格点位置：zone_jit=1.0 时退化成 g + hash22（旧版）。加宽抖动让点
				// 越出本格，块形变成不规则多边形——这是「手绘分区」与「拼图碎块」
				// 的分界，且不会产生域扭曲那种折叠窄条。
				vec2 site = g + 0.5 + (hash22(zc + g) - 0.5) * zone_jit;
				vec2 r = site - zf;
				vec2 rr = r;
				if (zone_elong > 1.001) {
					rr = vec2(dot(r, vec2(zca, zsa)) / zone_elong,
							dot(r, vec2(-zsa, zca)));
				}
				float d = dot(rr, rr);
				// K 项：p-范数度量。p=2 与上一行逐位一致（生产/旧档不受影响）；
				// p 越大，等距线越方，块界越接近轴对齐直线 + 90° 折角 —— 这正是
				// 参考图「田块」的形状语言（欧氏 Voronoi 只会给等边多边形 + Y 形三岔）。
				// 仍然开平方回 d=dist²，好让后面的墨线/接缝宽度继续以「格宽」为单位。
				if (zone_pnorm > 2.001) {
					float pp = zone_pnorm;
					float dn = pow(pow(abs(rr.x), pp) + pow(abs(rr.y), pp), 1.0 / pp);
					d = dn * dn;
				}
				if (zone_size > 0.001) {
					float w = zone_weight(zc + g);
					d /= max(w * w, 1e-3);
				}
				if (d < zd1) {
					zd2 = zd1;
					zd1 = d; zid1 = zc + g;
				} else if (d < zd2) {
					zd2 = d;
				}
			}
		}
		// 色号：两遍贪心着色。判据只能是「本块 id + 周围格子的 id」——
		// 次近块 F2 在一个块内部是变的（靠近哪条边就换成哪个邻居），掺进去会把同一块
		// 劈成一条条贴边的窄条（第一版就是这么错的：连通域中位面积只有理论值的六成）。
		// 第一遍：每个邻块先按「偏好色 + 优先级」让位给优先级更高的邻块，得到一阶色；
		// 第二遍：本块在邻块的一阶色里挑一个没人用的。
		// 结果只依赖 id ⇒ 块内恒定；同色相邻只剩极少数「二阶改色」链。
		// J 项：色号搜索被限制在「本块所属色族」的连续色段内（zone_fam_*），
		// 不同族的块天然不会撞色；同族内部再靠贪心分配。
		int own_f = zone_family_of(zid1);
		if (zone_cmode < 0.5) {
			int used = 0;
			for (int ny = -1; ny <= 1; ny++) {
				for (int nx = -1; nx <= 1; nx++) {
					if (nx == 0 && ny == 0) {
						continue;
					}
					vec2 nb = zid1 + vec2(float(nx), float(ny));
					float nb_prio = zone_prio(nb);
					int nb_f = zone_family_of(nb);
					int m1 = 0;
					for (int my = -1; my <= 1; my++) {
						for (int mx = -1; mx <= 1; mx++) {
							if (mx == 0 && my == 0) {
								continue;
							}
							vec2 nn = nb + vec2(float(mx), float(my));
							if (zone_prio(nn) <= nb_prio) {
								continue;
							}
							m1 |= 1 << zone_pref_f(nn, zone_family_of(nn));
						}
					}
					int nb_st = zone_fam_start(nb_f);
					int nb_ln = max(zone_fam_len(nb_f), 1);
					int pn = zone_pref_f(nb, nb_f);
					bool ok = false;
					for (int k = 0; k < 10; k++) {
						if (k >= nb_ln) {
							break;
						}
						int cc = nb_st + (pn - nb_st + k) % nb_ln;
						if ((m1 & (1 << cc)) == 0) {
							pn = cc;
							ok = true;
							break;
						}
					}
					// 族内色全被占：允许向全色板借一个色。不借的话，2 色族在一个
					// 五边形邻接环上必然撞色（奇环不能二着色），相邻同色会飙到 20~37%。
					if (!ok) {
						int ntot = int(zone_pal_n);
						for (int k = 0; k < 10; k++) {
							if (k >= ntot) {
								break;
							}
							int cc = (pn + k) % ntot;
							if ((m1 & (1 << cc)) == 0) {
								pn = cc;
								break;
							}
						}
					}
					used |= 1 << pn;
				}
			}
			int own_st = zone_fam_start(own_f);
			int own_ln = max(zone_fam_len(own_f), 1);
			int own = zone_pref_f(zid1, own_f);
			int pick = own;
			bool own_ok = false;
			for (int k = 0; k < 10; k++) {
				if (k >= own_ln) {
					break;
				}
				int cc = own_st + (own - own_st + k) % own_ln;
				if ((used & (1 << cc)) == 0) {
					pick = cc;
					own_ok = true;
					break;
				}
			}
			if (!own_ok) {
				int ntot = int(zone_pal_n);
				for (int k = 0; k < 10; k++) {
					if (k >= ntot) {
						break;
					}
					int cc = (own + k) % ntot;
					if ((used & (1 << cc)) == 0) {
						pick = cc;
						break;
					}
				}
			}
			albc = zone_pal[pick];
		} else {
			// cmode=1（J 项第二版）：按「真实邻块」着色，而不是 3×3 格。
			// 上一版按 ±2 格（24 格）统计冲突数，实测反而更差（G1 同色 7.8% → 23.3%）：
			// 24 格里大部分不是真邻块，冲突数处处相近 ⇒ 退化成「族内随机取色」。
			// 这里改成：在 5×5 的 24 个候选站点里取最近 8 个，它们才是本块的 Voronoi
			// 邻居；然后沿用「避开邻块一阶色」的贪心——判据没变，只是邻块选对了。
			vec2 nid[8];
			float nd[8];
			for (int i = 0; i < 8; i++) {
				nid[i] = zid1;
				nd[i] = 1e9;
			}
			// 参照点必须是本块自己的站点（常量），不能是当前像素 zf：
			// 「离像素最近的 8 个站点」在块内会变（越靠近块角，能挤进来的站点越不同），
			// 于是 used 变、颜色变，同一块被劈成多色（实测块内 std 2.4~6.4）。
			vec2 own_site = zid1 + 0.5 + (hash22(zid1) - 0.5) * zone_jit;
			for (int y3 = -2; y3 <= 2; y3++) {
				for (int x3 = -2; x3 <= 2; x3++) {
					if (x3 > zR || x3 < -zR || y3 > zR || y3 < -zR) {
						continue;
					}
					// 候选窗口必须绕「本块 id」而不是当前像素的 zc：宽抖动下站点可以离
					// 自己的格子很远，同一块里的像素可能落在不同 zc，窗口一变颜色就劈。
					vec2 gid = zid1 + vec2(float(x3), float(y3));
					if (gid == zid1) {
						continue;
					}
					vec2 s2 = gid + 0.5 + (hash22(gid) - 0.5) * zone_jit;
					// 排序只用「站点间原始距离」：按 d/w² 排序会把小块的站点推到很远的
					// 名次（w=0.6 时距离被放大 2.8 倍），真正贴着本块的小邻块反而落选；
					// 按 |sA−sB|/(wA+wB) 排序则会把远处的大块排到前面。两者都实测过，
					// 同色相邻分别是 11.4% / 13.6%，原始距离是 7.8% / 7.7%（本轮最低）。
					vec2 r2 = s2 - own_site;
					float d2 = dot(r2, r2);
					// 插入排序维护最近 8 个站点（Voronoi 邻居数通常 5~7）。
					for (int k = 0; k < 8; k++) {
						if (d2 < nd[k]) {
							for (int m = 7; m > k; m--) {
								nd[m] = nd[m - 1];
								nid[m] = nid[m - 1];
							}
							nd[k] = d2;
							nid[k] = gid;
							break;
						}
					}
				}
			}
			// 邻块一阶色 → 占用表（used）与出现次数（cnt）。
			int used = 0;
			int cnt[10];
			for (int i = 0; i < 10; i++) {
				cnt[i] = 0;
			}
			for (int i = 0; i < 8; i++) {
				if (nd[i] >= 1e8) {
					continue;
				}
				int fc = zone_first(nid[i]);
				used |= 1 << fc;
				cnt[fc] += 1;
			}
			int st2 = zone_fam_start(own_f);
			int ln2 = max(zone_fam_len(own_f), 1);
			int p0 = zone_pref_f(zid1, own_f);
			int pick = p0;
			bool ok2 = false;
			for (int k = 0; k < 10; k++) {
				if (k >= ln2) {
					break;
				}
				int cc = st2 + (p0 - st2 + k) % ln2;
				if ((used & (1 << cc)) == 0) {
					pick = cc;
					ok2 = true;
					break;
				}
			}
			// 族内色全被真邻块占了：cmode=1 先向全板借（宁可串族，也不要同色相邻），
			// 全板也占满才退回「真邻块里出现最少」的族内色。
			// cmode=2 不借：直接选族内冲突最少的色——语义绑族优先，接受同色相邻。
			if (!ok2 && zone_cmode < 1.5) {
				int ntot = int(zone_pal_n);
				for (int k = 0; k < 10; k++) {
					if (k >= ntot) {
						break;
					}
					int cc = (p0 + k) % ntot;
					if ((used & (1 << cc)) == 0) {
						pick = cc;
						ok2 = true;
						break;
					}
				}
			}
			if (!ok2) {
				int best_cost = 1 << 20;
				for (int k = 0; k < 10; k++) {
					if (k >= ln2) {
						break;
					}
					int cc = st2 + (p0 - st2 + k) % ln2;
					int cost = cnt[cc] * 16 + k;
					if (cost < best_cost) {
						best_cost = cost;
						pick = cc;
					}
				}
			}
			albc = zone_pal[pick];
			// K5：按块取图集笔触。用「相对本站点的局部坐标」铺满一格，fract 保证
			// 块比格大时是多次平铺而不是拉伸；格内 1.5 texel 内缩，避免采到邻格。
			if (zone_atlas_on > 0.5) {
				vec2 zg = zid1 - zc;
				vec2 zsite = zg + 0.5 + (hash22(zid1) - 0.5) * zone_jit;
				vec2 zuv = fract(zf - zsite + 0.5);
				int ci = int(hash12(zid1 + vec2(19.0, 77.0)) * 15.999);
				int cr = ci / 4;
				int cc = ci - cr * 4;
				int rt = int(hash12(zid1 + vec2(133.0, 41.0)) * 3.999);
				vec2 u = zuv;
				if (rt == 1) {
					u = vec2(u.y, 1.0 - u.x);
				} else if (rt == 2) {
					u = 1.0 - u;
				} else if (rt == 3) {
					u = vec2(1.0 - u.y, u.x);
				}
				float ins = 1.5 * zone_atlas_texel * 4.0;
				vec2 auv = (vec2(float(cc), float(cr)) + ins + u * (1.0 - 2.0 * ins)) * 0.25;
				float bt = textureLod(zone_atlas, auv, 0.0).r;
				albc *= mix(1.0, 0.55 + 0.90 * bt, zone_atlas_amt);
			}
		}
		// 块内径向明度（K 项，默认关）：t = 0 块心、1 块缘。
		// 用 zd1/zd2 的比值而不是绝对距离，块大小/权重变了也不需要重标定。
		// 注意：这一层会让块内不再是数学纯色（std 从 0 变成几级），
		// 出图统计里「块内 std = 0」那条口径随之作废。
		if (zone_rad > 0.001) {
			float tr = clamp(sqrt(zd1 / max(zd2, 1e-6)), 0.0, 1.0);
			albc *= clamp(1.0 + zone_rad * (0.5 - tr) * 2.0, 0.55, 1.30);
		}
		// 块界墨线：F2-F1 的距离（格宽单位）。fp 是世界米/像素，fp/zone_cell 就是
		// 「一个像素等于多少格宽」⇒ 线宽锁在屏幕像素上，与远近无关。
		if (zone_ink > 0.5) {
			float ze = sqrt(zd2) - sqrt(zd1);
			float lw = 1.6 * fp / max(zone_cell, 0.5);
			// 线本身也按足迹退场：>0.14 m/px（约 90 m）时它已不足一个像素，留着只会闪。
			float zif = 1.0 - smoothstep(0.14, 0.30, fp);
			// 第一版是 smoothstep(0, lw)：峰值只在 ze 恰好 0 的那一个采样点出现，
			// 实测俯视 1.6 px 线的最深像素只有 ~0.4 不透明度（读成淡绿而不是墨），
			// 相邻块因此还能从线底下漏过去（连通域把两个异色块并成一块）。
			// 改成「内 35% 满墨、到 lw 归零」：线心约 1.1 px 是实墨，外缘 1.6 px 收干净。
			albc = mix(albc, vec3(0.012, 0.010, 0.008),
					(1.0 - smoothstep(0.35 * lw, lw, ze)) * zif);
		}
		// 测量专用：把块 id 编码成颜色（配 albedo_debug 在俯视图上切块）。
		// 墨线会把块面积吃掉一圈、也会在暗处漏一两个像素，用它数「块数 / 相邻同色」
		// 会同时低估面积、又偶尔把两个异色块并成一块；id 图没有这个问题。
		// 生产默认 zone_id_debug=0，不进这段。
		// 测量专用（2）：按块心所属色族上平涂，直接量「每族的块面积占比」。
		// 与色板无关，所以能绕开「渲染后的 sRGB 十六进制 ↔ 色板索引」对不上的问题。
		if (zone_id_debug > 3.5) {
			// 测量专用（4）：图集格号 + 旋转档上色（K5 重复率取证）。
			// R = 格号/15（16 档）、G = 旋转/3（4 档）、B 常量。
			// 只靠「颜色相同」判同格，不需要精确解码，tonemap 怎么压都不影响。
			int ai4 = int(hash12(zid1 + vec2(19.0, 77.0)) * 15.999);
			int ar4 = int(hash12(zid1 + vec2(133.0, 41.0)) * 3.999);
			// 编码必须留在 tonemap 的线性段：上一版用 0~1 全幅，R=1.0 附近被 ACES
			// 压成同一个 255，14/15 与 15/15 解不开（81 种「格档」> 理论上限 64）。
			albc = vec3(0.02 + 0.90 * float(ai4) / 15.0, 0.02 + 0.90 * float(ar4) / 3.0, 0.02);
		} else if (zone_id_debug > 2.5) {
			// 测量专用（3）：语义采样的三个判据逐个上色（R=坡 B>0.52 / G=高 R>0.56 /
			// B=旱 G<0.34）。三通道都是 0.02 / 0.90 的二值，tonemap 也压不掉，
			// 用来核对 shader 采到的语义值到底和 zone_sem.png 对不对得上。
			vec2 sw3 = (zid1 + 0.5 + (hash22(zid1) - 0.5) * zone_jit) * max(zone_cell, 0.5);
			vec2 uv3 = (sw3 - zone_sem_rect.xy) * zone_sem_rect.zw;
			vec4 s3 = texture(zone_sem_tex, clamp(uv3, vec2(0.002), vec2(0.998)));
			albc = vec3(s3.b > 0.52 ? 0.90 : 0.02, s3.r > 0.56 ? 0.90 : 0.02,
					s3.g < 0.34 ? 0.90 : 0.02);
		} else if (zone_id_debug > 1.5) {
			albc = own_f == 0 ? vec3(0.05, 0.10, 0.90)
					: (own_f == 1 ? vec3(0.05, 0.80, 0.10) : vec3(0.90, 0.06, 0.05));
		} else if (zone_id_debug > 0.5) {
			albc = vec3(fract(zid1.x * 0.7548776662 + 0.137),
					fract(zid1.y * 0.5698402910 + 0.371),
					fract(zid1.x * 0.4385790 + zid1.y * 0.6819700 + 0.713));
		}
	}
	// 2026-11-21：地面明度/饱和度总调，放在所有色板替换/岸线/分区着色之后，否则会被 zone_pal 覆盖。
	// 只对「草地面」生效（ggrass：r<g 的绿面拿满额，泥/沙/岩判 0），避免把沙漠和裸土一起压暗。
	float glum = dot(albc, vec3(0.2126, 0.7152, 0.0722));
	vec3 gcon = mix(vec3(glum), albc, ground_sat) * ground_lum;
	albc = mix(albc, gcon, ggrass);
	// ---- 矿区地面（2026-12-06 重做：矿渣场底色 + 明度挂地貌线）----
	// 改前：整片浅灰裸岩（实拍 V≈0.78），矿渣床读成一块块散在白地上的铁板。
	// 现在：
	//   ① 裸岩压到中档暖灰，并删掉 5.7 m 的 Voronoi 碎石板 —— 那是 hash 格母题，
	//      和矿渣床的方片一起把地面读成「铺了一地铁板」；
	//   ② 矿渣场掩膜（_mine_field 烘，与碎屑簇落位同源）内换成矿尘底色，
	//      明度三档只挂地貌线：洼地/集水线 D(0.58)、平地 F(1.00)、脊线 L(1.24)；
	//   ③ 矿尘上叠两档世界空间碎屑颗粒（表面质感，按像素足迹淡出，不进闪烁）。
	if (mine_n > 0) {
		float mw = 0.0;
		vec4 md = mine_a;
		float msel = 0.0;
		float d0 = distance(wpos.xz, mine_a.xy);
		if (d0 < mine_a.z) {
			mw = 1.0 - smoothstep(mine_a.z * 0.86, mine_a.z, d0);
		}
		if (mine_n > 1) {
			float d1 = distance(wpos.xz, mine_b.xy);
			if (d1 < mine_b.z) {
				float w1 = 1.0 - smoothstep(mine_b.z * 0.86, mine_b.z, d1);
				if (w1 > mw) { mw = w1; md = mine_b; msel = 1.0; }
			}
		}
		if (mw > 0.002) {
			// 石材本色是中性偏暖的灰（日光下 qt_rock_a 就是灰石块），不是棕土。
			// 明度压到中档：改前 0.248~0.312 的浅灰白在实拍里读成一张白纸。
			float mn = vnoise(wpos.xz * 0.26 + vec2(73.0, 19.0));
			float mn2 = vnoise(wpos.xz * 0.72 - vec2(41.0, 87.0));
			float mg = vnoise(wpos.xz * 3.10 + vec2(113.0, 59.0));
			vec3 rockc = mix(vec3(0.150, 0.142, 0.128), vec3(0.196, 0.186, 0.166), mn);
			rockc = mix(rockc, vec3(0.122, 0.118, 0.110),
					smoothstep(0.60, 0.92, mn2) * 0.26);
			rockc *= 0.94 + 0.10 * mg;
			// 近景石粒：复用地面既有的灰度颗粒图，0.9 m 一档做 gritty 表面，
			// 0.3 m 档抽稀疏深色小砾；远景走 mip，不会变成噪点。
			float gtex = texture(detail_tex, wpos.xz * 1.10 + vec2(0.17, 0.31)).r;
			rockc *= 0.90 + 0.20 * gtex;
			float peb = smoothstep(0.72, 0.94,
					texture(detail_tex, wpos.xz * 3.30 + vec2(0.61, 0.07)).r);
			rockc = mix(rockc, rockc * 0.70, peb * 0.10);
			// 矿种按当地石材色温微调：煤矿偏冷板岩，铁矿偏暖铁锈岩，两边一眼能分。
			if (md.w > 1.5) {
				rockc = mix(rockc, vec3(0.138, 0.142, 0.148), 0.65);
			} else {
				rockc = mix(rockc, vec3(0.128, 0.110, 0.092), 0.66);
			}
			// 采场配色分层：中心扰动带略深、外圈碎石略浅；再加 26 m 一档的层理。
			float mdist = distance(wpos.xz, md.xy);
			float mrel = clamp(mdist / max(md.z, 1.0), 0.0, 1.0);
			float core = 1.0 - smoothstep(0.10, 0.78, mrel);
			float strata = sin(dot(wpos.xz, vec2(0.22, 0.09))
					+ vnoise(wpos.xz * 0.06 + vec2(19.0, 37.0)) * 5.0);
			rockc *= 1.0 - 0.055 * smoothstep(0.15, 0.90, strata);
			rockc *= 1.0 - 0.040 * core;
			// 浅色花岗岩团 + 深色铁镁岩团：低频、低对比，只做石材品种差。
			float pale = smoothstep(0.64, 0.93, vnoise(wpos.xz * 0.44 + vec2(17.0, 91.0)));
			rockc = mix(rockc, vec3(0.200, 0.192, 0.178), pale * 0.24);
			float darkstone = smoothstep(0.66, 0.94, vnoise(wpos.xz * 0.33 + vec2(131.0, 7.0)));
			rockc = mix(rockc, vec3(0.116, 0.112, 0.106), darkstone * 0.18);
			// 外圈碎石坡：越靠边界越浅、越散，和草地的过渡不再是硬切边。
			float rim = smoothstep(0.54, 0.90, mrel);
			float scrn = vnoise(wpos.xz * 0.86 + vec2(51.0, 211.0));
			rockc = mix(rockc, rockc * 1.08 + vec3(0.006),
					rim * (0.18 + 0.16 * scrn));
			// 矿粉只作局部脏化：煤区黑灰、铁区锈褐，不铺满整片地。
			if (md.w > 1.5) {
				float soot = smoothstep(0.56, 0.90, vnoise(wpos.xz * 0.92 + vec2(221.0, 43.0)));
				float fleck = smoothstep(0.82, 0.97, vnoise(wpos.xz * 4.6 + vec2(61.0, 7.0)));
				rockc = mix(rockc, vec3(0.062, 0.064, 0.062), soot * 0.20);
				rockc = mix(rockc, vec3(0.046, 0.047, 0.046), fleck * 0.14 * core);
			} else {
				float rust = smoothstep(0.52, 0.88,
						vnoise(wpos.xz * 0.30 + vec2(87.0, 167.0)) * 0.62
						+ vnoise(wpos.xz * 0.88 + vec2(13.0, 59.0)) * 0.38);
				float fleck = smoothstep(0.82, 0.97, vnoise(wpos.xz * 4.6 + vec2(61.0, 7.0)));
				// 顺层理的锈带：不是随机污斑，而是沿同一组 26 m 层理走的氧化带。
				float feband = smoothstep(0.50, 0.86,
						sin(dot(wpos.xz, vec2(0.16, 0.11))
						+ vnoise(wpos.xz * 0.05 + vec2(7.0, 29.0)) * 4.6) * 0.5 + 0.5);
				rockc = mix(rockc, vec3(0.158, 0.090, 0.050), rust * 0.28);
				rockc = mix(rockc, vec3(0.148, 0.082, 0.046), feband * core * 0.18);
				rockc = mix(rockc, vec3(0.170, 0.098, 0.056), fleck * 0.14 * core);
			}
			// ---- 矿渣场：掩膜内换成矿尘底色（与碎屑簇同色）----
			vec4 mk = vec4(0.0);
			if (mine_ground_on > 0.5) {
				vec4 mrect = msel < 0.5 ? mine_mask_rect_a : mine_mask_rect_b;
				vec2 muv = clamp((wpos.xz - mrect.xy) * mrect.zw,
						vec2(0.002), vec2(0.998));
				mk = msel < 0.5 ? texture(mine_mask_a, muv) : texture(mine_mask_b, muv);
				float slagw = mk.r;
				if (slagw > 0.002) {
					vec3 fines = mine_fines_col;
					// 矿种：煤区偏黑灰，铁区偏锈
					if (md.w > 1.5) {
						fines = mix(fines, vec3(0.040, 0.038, 0.036), 0.55);
					} else {
						fines = mix(fines, vec3(0.072, 0.038, 0.018), 0.45);
					}
					// 明度三档挂地貌线：洼地/集水线 D、平地 F、脊线 L
					float mlow = smoothstep(0.54, 0.76, mk.g);
					float mhigh = 1.0 - smoothstep(0.24, 0.46, mk.g);
					fines *= mix(1.0, 0.58, mlow);
					fines *= mix(1.0, 1.24, mhigh);
					// 色相也跟着地貌线走：洼地积煤泥（偏黑灰），脊线被踩干露出锈色
					fines = mix(fines, fines * vec3(0.80, 0.84, 0.92), mlow * 0.55);
					fines = mix(fines, fines * vec3(1.20, 0.96, 0.80), mhigh * 0.50);
					// 碎屑颗粒：两档世界空间，按像素足迹淡出（表面质感，不是颜色母题）
					float mgf2 = 1.0 - smoothstep(0.030, 0.060, fp);
					if (mgf2 > 0.001) {
						float mgf1 = 1.0 - smoothstep(0.008, 0.018, fp);
						float mg1 = vnoise(wpos.xz * 26.0 + vec2(211.0, 97.0)) - 0.5;
						float mg2 = vnoise(wpos.xz * 7.5 + vec2(77.0, 31.0)) - 0.5;
						fines *= 1.0 + (mg1 * mine_grain.x * mgf1
								+ mg2 * mine_grain.y * mgf2);
						// 渣屑：9 cm 一档的硬边小碎块（暗铁/煤屑 + 亮锈屑），
						// 近景补上碎屑簇之间的空隙；足迹一大就整档退场，不进闪烁。
						float mchip = vnoise(wpos.xz * 11.0 + vec2(43.0, 179.0));
						float mchip2 = vnoise(wpos.xz * 11.0 + vec2(311.0, 67.0));
						float dk = smoothstep(0.66, 0.72, mchip) * mgf2;
						float lt = smoothstep(0.70, 0.76, mchip2) * mgf2;
						fines = mix(fines, fines * 0.58, dk * 0.65);
						fines = mix(fines, fines * vec3(1.55, 1.20, 0.85), lt * 0.55);
					}
					// 掩膜边缘：矿尘被踩薄，裸岩透出来（不是硬切边）
					rockc = mix(rockc, fines, smoothstep(0.02, 0.40, slagw));
				}
				if (mine_field_dbg > 0.5) {
					rockc = vec3(slagw, mk.g, mk.b);
				}
			}
			albc = mix(albc, rockc, mw * 0.96);
		}
	}
	// ---- 土斑：世界空间贴花（2026-12-02）----
	// 几何坡度（ngw 是法线扰动前的世界法线）：0 = 平地，越陡越大。
	float slp_geo = 1.0 - clamp(ngw.y, 0.0, 1.0);
	if (dirt_decal_on > 0.5) {
		float dn1 = vnoise(wpos.xz * 0.19 + vec2(7.0, 43.0));
		float dn2 = vnoise(wpos.xz * 0.52 + vec2(91.0, 13.0));
		float dn3 = vnoise(wpos.xz * 1.65 - vec2(33.0, 71.0));
		float blob = dn1 * 0.58 + dn2 * 0.30 + dn3 * 0.12;
		// 稀疏门：只在大尺度噪声的高位长土斑，避免整张草地变迷彩。
		float gate = smoothstep(0.54, 0.70, vnoise(wpos.xz * 0.085 + vec2(203.0, 17.0)));
		// 边缘 1–2 m：0.19/m 的尺度上 0.11 的阈值宽度约 1 m，再叠一层高频碎边。
		float dk = smoothstep(0.495, 0.605, blob) * gate;
		dk *= smoothstep(1.1, 2.2, wpos.y - water_y);
		dk *= 1.0 - smoothstep(0.30, 0.56, slp_geo);
		// 雪线以上不长土斑（2026-12-06）：雪面里一块块土色斑读成污渍。
		dk *= 1.0 - smoothstep(76.0, 102.0, wpos.y);
		vec3 dirtc = albc * dirt_decal_tint + vec3(0.028, 0.019, 0.010);
		dirtc *= 0.90 + 0.18 * vnoise(wpos.xz * 2.6 + vec2(5.0, 9.0));
		albc = mix(albc, dirtc, clamp(dk * dirt_decal_amt, 0.0, 0.85));
	}
	// ---- 兽径：世界空间折线压实土带（2026-12-02）----
	// 不用贴图：片元里对 64 段折线求最近距离，带宽 1.2–2.5 m 由每条兽径的
	// trail_w 给，边缘再叠一层 2 m 尺度的噪声抖动，避免两条平行直边。
	if (trail_on > 0.5 && trail_n > 0) {
		float td = 1e9;
		float tw = 2.0;
		for (int ti = 0; ti < 64; ti++) {
			if (ti >= trail_n) { break; }
			vec4 sg = trail_seg[ti];
			vec2 ab = sg.zw - sg.xy;
			vec2 rel = wpos.xz - sg.xy;
			float tt = clamp(dot(rel, ab) / max(dot(ab, ab), 1e-4), 0.0, 1.0);
			float d = length(rel - ab * tt);
			if (d < td) {
				td = d;
				tw = trail_w[ti];
			}
		}
		float wob = (vnoise(wpos.xz * 2.1 + vec2(17.0, 5.0)) - 0.5) * 0.55;
		float halfw = tw * 0.5 + wob;
		float band = 1.0 - smoothstep(halfw - 0.10, halfw + 0.12, td);
		band *= smoothstep(0.9, 1.6, wpos.y - water_y);
		band *= 1.0 - smoothstep(0.40, 0.65, slp_geo);
		vec3 tc = albc * vec3(0.66, 0.55, 0.43) + vec3(0.020, 0.014, 0.008);
		tc *= 0.90 + 0.16 * vnoise(wpos.xz * 3.0 + vec2(2.0, 8.0));
		// 中间踩得更实、更深；两侧留一圈浅色路肩。
		tc *= 0.88 + 0.16 * smoothstep(halfw, 0.0, td);
		// 雪线以上：兽径是「踩实的雪」，不是土路（2026-12-06 取证：雪面上那两条
		// 平行于山脊的暖褐带 V≈0.45 就是它——雪白 × (0.66,0.55,0.43)）。
		tc = mix(tc, albc * vec3(0.84, 0.88, 0.95), smoothstep(76.0, 102.0, wpos.y));
		albc = mix(albc, tc, clamp(band * trail_amt, 0.0, 0.92));
	}
	// ---- 泥滩：水线附近的独立湿泥层（2026-12-02）----
	// 不再让「底子泥地 + 顶点色」直接当前景：这层沿水线 0–3.6 m 铺开，
	// 边缘用两层世界噪声打碎，颜色是湿泥暗褐→干泥灰褐，并叠平行水线的细泥纹。
	if (mudflat_on > 0.5) {
		float hrel = wpos.y - water_y;
		float band = 1.0 - smoothstep(0.6, 3.6, hrel);
		float flatk = 1.0 - smoothstep(0.13, 0.40, slp_geo);
		float mn1 = vnoise(wpos.xz * 0.85 + vec2(31.0, 57.0));
		float mn2 = vnoise(wpos.xz * 2.30 - vec2(11.0, 83.0));
		float mk = band * flatk * smoothstep(0.28, 0.62, mn1 * 0.70 + mn2 * 0.30);
		mk *= smoothstep(water_y - 0.35, water_y + 0.25, wpos.y);
		vec3 mudc = mix(vec3(0.105, 0.078, 0.054), vec3(0.205, 0.155, 0.105),
				smoothstep(0.0, 2.6, hrel));
		// 和当地地面色混 45%，避免整条岸线变成同一个「泥色贴条」。
		mudc = mix(albc * 0.55 + mudc * 0.45, mudc, 0.55);
		float rip = sin(dot(wpos.xz, vec2(0.55, 0.84)) * 7.0 + mn1 * 5.0) * 0.5 + 0.5;
		mudc *= 0.90 + 0.13 * rip;
		mudc *= 0.92 + 0.16 * mn2;
		albc = mix(albc, mudc, clamp(mk * mudflat_amt, 0.0, 0.92));
	}
	// ---- 陡坡 / 崖壁：水平岩层色带（2026-12-02）----
	// 缓坡保持草/土色；坡度超过 ~35° 后按世界高度切层，层线用世界噪声推弯，
	// 层底压一条裂缝暗线，层间再混一点苔色，避免整面崖壁读成一块均匀绿渐变。
	float wallk = smoothstep(0.30, 0.60, slp_geo);
	wallk *= smoothstep(0.9, 1.8, wpos.y - water_y);
	if (strata_on > 0.5 && wallk > 0.001) {
		float warp = (vnoise(wpos.xz * 0.21 + vec2(3.0, 7.0)) - 0.5) * 0.85;
		float yb = wpos.y / max(strata_band, 0.20) + warp;
		float fb = fract(yb);
		float hi = smoothstep(0.54, 0.94, fb);
		float lo = 1.0 - smoothstep(0.06, 0.22, fb);
		vec3 sc = mix(vec3(0.150, 0.142, 0.130), vec3(0.300, 0.282, 0.252), hi);
		sc = mix(sc, vec3(0.095, 0.092, 0.088), lo * 0.55);
		// 层底裂缝：一条随层线走的暗线
		float crack = 1.0 - smoothstep(0.0, 0.07, min(fb, 1.0 - fb));
		sc *= 1.0 - 0.28 * crack;
		// 层理方向的细碎噪声 + 少量苔色
		sc *= 0.92 + 0.16 * vnoise(wpos.xz * 2.2 + vec2(13.0, 29.0));
		float moss = smoothstep(0.55, 0.95, vnoise(wpos.xz * 0.9 + vec2(51.0, 77.0)));
		sc = mix(sc, albc * 0.80, moss * 0.18);
		albc = mix(albc, sc, clamp(wallk * strata_amt, 0.0, 0.94));
	}
	// 冷地雪盖放在所有色板/草层/矿区替换之后、写 ALBEDO 之前。
	float glass_k = 0.0;
	float glass_edge = 0.0;
	if (cold_snow_r > 0.5) {
		float cdist = distance(wpos.xz, cold_center);
		float ck = 1.0 - smoothstep(cold_snow_r * 0.72, cold_snow_r, cdist);
		albc = mix(albc, vec3(0.93, 0.96, 1.0), ck);
		// 湿砾石岸：水线以外 0.05~0.95 m 由浅到深的一圈暗色，wobble 与水线同相。
		if (cold_pool_r > 0.5) {
			float ca = atan(wpos.z - cold_center.y, wpos.x - cold_center.x);
			float cwr = cold_pool_r * (1.0 + 0.055 * sin(ca * 3.0 + 0.65)
				+ 0.030 * sin(ca * 5.0 - 1.15) + 0.018 * sin(ca * 9.0 + 2.30));
			float wet = 1.0 - smoothstep(cwr + 0.05, cwr + cold_wet_w, cdist);
			vec3 wetc = vec3(0.070, 0.078, 0.084) * (0.92 + 0.16 * sin(ca * 21.0 + cdist * 3.0));
			albc = mix(albc, wetc, wet * 0.96);
		}
	}
	// 玻璃原：黑玻璃壳 + 噪声等值线裂缝 + 蓝黑边缘。没有贴花、没有 mesh。
	// 低粗糙度/高镜面只压在盆底，盆外仍按原来的沙/草/岩走。
	// 2026-12-11 性能：先用平方距离卡在灰烬环外缘以内 —— 世界上绝大多数地面像素
	// 只付一次 dot，不再为 atan / 4×sin 买单；壳半径改为查表（glass_node_r），与地形切口同源。
	if (glass_r > 0.5) {
		vec2 gdv = wpos.xz - glass_center;
		float gd2 = dot(gdv, gdv);
		float gmax = glass_r * 1.16 * 1.14 * 1.86;
		if (glass_early < 0.5 || gd2 < gmax * gmax) {
			float gdist = sqrt(gd2);
			float ga = atan(gdv.y, gdv.x);
			float at = (ga + 3.14159265) / 6.28318530 * 9.0;
			float af0 = floor(at);
			int i0 = int(af0) % 9;
			float af = at - af0;
			float gr = glass_r * mix(glass_node_r[i0], glass_node_r[(i0 + 1) % 9], af) * 1.14;
			float gn = gdist / max(gr, 1.0);
			glass_k = 1.0 - smoothstep(0.975, 1.0, gn);
			glass_edge = smoothstep(0.82, 0.985, gn);
			float grim = smoothstep(0.86, 0.97, gn) * (1.0 - smoothstep(0.99, 1.02, gn));
			// 玻璃场外一圈烧成灰的裸地：把绿草和仙人掌从玻璃边上推开，
			// 同时给黑玻璃一个不靠模型也能成立的过渡带。
			float ash = 1.0 - smoothstep(gr * 1.02, gr * 1.82, gdist);
			albc = mix(albc, vec3(0.048, 0.043, 0.036), ash * 0.95);
			// 底色（黑玻璃 + 断层灰）永远画；裂纹只在 detail 开时算，
			// 关掉裂纹也还是一片黑玻璃，不会连盘一起消失。
			vec3 glass_col = vec3(0.010, 0.012, 0.014);
			glass_col = mix(glass_col, vec3(0.018, 0.020, 0.022), grim * 0.16);
			// 裂纹：两层 Voronoi 碎块 + 一条被噪声打断的直断层。
			// 只在玻璃盘内算，盘外整块地形不为这 2×9 次哈希买单。
			if (gn < 1.02 && glass_detail > 0.5) {
				vec2 gp = wpos.xz + (vec2(glass_vn(wpos.xz * 0.13 + 3.0),
					glass_vn(wpos.xz * 0.13 + 71.0)) - 0.5) * 1.1;
				float crack = 0.0;
				float crack2 = 0.0;
				if (glass_lod < 1.5) {
					float shard_a = glass_shard(gp * 0.15);
					crack = 1.0 - smoothstep(0.0, 0.014, shard_a);
					if (glass_lod < 0.5) {
						float shard_b = glass_shard(gp * 0.42 + vec2(19.0, 7.0));
						crack2 = 1.0 - smoothstep(0.0, 0.009, shard_b);
					}
				}
				float fault = abs(fract(dot(gp, vec2(0.92, 0.39)) * 0.18
					+ glass_vn(gp * 0.24 + 13.0) * 0.10) - 0.5);
				float fk = 1.0 - smoothstep(0.0, 0.013, fault);
				fk *= smoothstep(0.34, 0.62, glass_vn(gp * 0.30 - 29.0));
				glass_col = mix(glass_col, vec3(0.105, 0.120, 0.126),
					crack * 0.24 + crack2 * 0.08 + fk * 0.16);
			}
			albc = mix(albc, glass_col, glass_k);
		}
	}
	// ---- 沙漠盆心美术（2026-12-06，DESERT_ART_SPEC）----
	// 改前：整片沙面一个色，V50 0.98（过曝），亮档占 96.9%。
	// 生产默认 zone_sem=0 / zone_flat=0，沙色来自顶点色，所以这段必须挂在 fragment 末尾
	// （所有色层之后、ALBEDO 之前），并且用自己那份盆心掩膜。
	// 三件事，全部挂在地貌线上，不进 hash 格 / tile / 噪声层：
	//   ① 基色压到中档（desert_base_mul），把过曝的沙面拉回 V50 0.60~0.78；
	//   ② 背风面（落沙坡）按坡向压一档 D，迎风面留一档 L —— 沙丘的明暗结构
	//      来自坡向与盛行风的夹角，不是噪声；
	//   ③ 风成沙纹 + 粗砂色带：相位 = 世界高度 / dy ⇒ 纹线**就是等高线**，
	//      跨坡折线自动换向；坡度窗口外（平地 / 陡坡）不画。
	// 玻璃原（GLASS_R + 6 m 内）淡出，交给玻璃过渡带。
	if (desert_art_on > 0.5) {
		float dcore = smoothstep(0.30, 0.50, desert_mask(wpos.xz));
		if (dcore > 0.001) {
			float gfree = 1.0;
			if (glass_r > 0.5) {
				gfree = smoothstep(glass_r * 1.14 + 4.0, glass_r * 1.14 + 6.0,
						distance(wpos.xz, glass_center));
			}
			// 高度梯度（水平面内）：法线 = (-dy/dx, 1, -dy/dz) 归一化
			float dny = clamp(ngw.y, 0.05, 1.0);
			vec2 dgy = -ngw.xz / dny;
			float dtan = max(length(dgy), 1e-3);
			float ddeg = degrees(atan(dtan));
			// 坡向与盛行风：+1 = 顺风下坡（落沙坡/背风面），-1 = 迎风面
			float dlee = -dot(dgy, desert_wind) / dtan;
			float dslope = smoothstep(0.018, 0.085, dtan);
			float dokr = 0.0;
			float dokb = 0.0;
			float drp = 0.0;
			// ① 基色（压暗 + 往暖偏：直接乘 0.62 会把沙面压成橄榄绿）
			albc *= mix(vec3(1.0), desert_tint * desert_base_mul, dcore);
			// ④ 去油（--desert-matte=0）：色相收拢 + 砂粒哑光。
			// 油感来自两件事：顶点色的色相斑块（黄/橄榄/粉灰）在沙面上读成油膜，
			// 以及整片沙面没有颗粒、只有光滑渐变。两者都不动地貌明暗结构。
			if (desert_matte_on > 0.5) {
				// 色相收拢：只动色相、明度不动（desert_hue 亮度归一）
				float dl = dot(albc, vec3(0.2126, 0.7152, 0.0722));
				albc = mix(albc, dl * desert_hue, desert_hue_amt * dcore);
				// 砂粒：两档世界空间颗粒，按像素足迹淡出（不足 2 px 就退场，不进闪烁）
				float gf2 = 1.0 - smoothstep(0.030, 0.060, fp);
				if (gf2 > 0.001) {
					float gf1 = 1.0 - smoothstep(0.006, 0.014, fp);
					float g1 = vnoise(wpos.xz * 38.0 + vec2(211.0, 97.0)) - 0.5;
					float g2 = vnoise(wpos.xz * 9.0 + vec2(77.0, 31.0)) - 0.5;
					albc *= 1.0 + (g1 * desert_grain_fine * gf1
							+ g2 * desert_grain_coarse * gf2) * dcore;
				}
			}
			// 相位揉弯：只弯「线在哪」，不改颜色场（与线稿层的 48 m 揉弯同做法）。
			// 幅度按相位步长给：沙纹 ±0.45 周期（读成波纹），粗砂带 ±0.12 周期（仍贴等高线）。
			float dw1 = vnoise(wpos.xz * 0.16 + vec2(613.0, 271.0)) - 0.5;
			float dw2 = vnoise(wpos.xz * 0.62 + vec2(157.0, 839.0)) - 0.5;
			float dw3 = vnoise(wpos.xz * 1.45 + vec2(911.0, 433.0)) - 0.5;
			float dwarp = dw1 * 0.55 + dw2 * 0.30;
			float dwarp_f = dwarp + dw3 * 0.22;
			// ② 背风面压 D 档（0.58），迎风面抬 L 档（1.24 的 60%）
			float dslip = dslope * smoothstep(0.12, 0.72, dlee);
			float dstoss = dslope * smoothstep(0.12, 0.72, -dlee);
			albc *= mix(1.0, 0.58, dslip * desert_lee_amt * dcore);
			albc *= mix(1.0, 1.144, dstoss * desert_lee_amt * dcore * gfree);
			// ③-a 粗砂色带（2.2 m 级，中远景可读）
			if (desert_band_on > 0.5) {
				float spb = desert_band_dy / dtan;
				float pxb = fp / max(spb, 1e-3);
				float okb = smoothstep(1.5, 2.2, ddeg)
						* (1.0 - smoothstep(16.0, 18.0, ddeg))
						* (1.0 - smoothstep(0.30, 0.55, pxb))
						* gfree * dcore;
				dokb = okb;
				if (okb > 0.001) {
					float fb = fract(wpos.y / desert_band_dy + dwarp * 0.45);
					float bandv = smoothstep(0.40, 0.86, fb)
							* (1.0 - smoothstep(0.90, 1.0, fb));
					vec3 cs = albc * vec3(0.800, 0.770, 0.720);
					albc = mix(albc, cs, bandv * okb * 0.80);
					// 带尾一条粗表面线（9.8 cm），与地面粗线同口径
					float hb = 0.5 * desert_line_bold / max(spb, 1e-3);
					float aab = max(pxb, 1e-4);
					float db = abs(fb - 0.955);
					float bline = (1.0 - smoothstep(hb - aab, hb + aab, db))
							* clamp(hb / aab, 0.0, 1.0);
					albc *= 1.0 - (1.0 - 0.58) * desert_line_amt * bline * okb;
				}
			}
			// ③-b 风成沙纹（0.3~2.0 m 间距，近景可读；间距不足 2 px 整层退场）
			if (desert_ripple_on > 0.5) {
				float spr = desert_ripple_dy / dtan;
				float pxr = fp / max(spr, 1e-3);
				// 沙纹成片出现、片间留白：整片均匀铺满会读成「等高线地图」
				float rpatch = smoothstep(0.30, 0.50,
						vnoise(wpos.xz * 0.12 + vec2(41.0, 517.0)));
				float okr = smoothstep(2.0, 2.6, ddeg)
						* (1.0 - smoothstep(12.5, 13.5, ddeg))
						* (1.0 - smoothstep(0.30, 0.55, pxr))
						* gfree * dcore * rpatch;
				dokr = okr;
				drp = rpatch;
				if (okr > 0.001) {
					float fr = fract(wpos.y / desert_ripple_dy + dwarp_f * 1.10);
					float hr = 0.5 * desert_line_fine / max(spr, 1e-3);
					float aar = max(pxr, 1e-4);
					float dr = abs(fr - 0.5);
					float trough = (1.0 - smoothstep(hr - aar, hr + aar, dr))
							* clamp(hr / aar, 0.0, 1.0);
					// 亮唇：紧贴暗槽的迎风侧，+4.5%（与档界墨缝同做法）
					float dl = abs(fr - (0.5 - hr * 2.4));
					float lip = (1.0 - smoothstep(0.0, max(hr * 0.9, aar), dl))
							* clamp(hr * 0.9 / aar, 0.0, 1.0);
					albc *= 1.0 - (1.0 - 0.58) * trough * okr;
					albc *= 1.0 + 0.045 * lip * okr;
				}
			}
			if (desert_dbg > 0.5) {
				albc = vec3(dokr, dokb, drp);
			}
		}
	}
	terrain_semantic(albc, wpos, wnorm);
	ALBEDO = albc * cloud_shadow(wpos);
	if (dbg_flat_albedo > 0.5) {
		ALBEDO = vec3(0.0);
		EMISSION = albc;
		ROUGHNESS = 1.0;
	}
	// 黑玻璃不是水：中性炭黑、低粗糙，靠斜看时的一道天空反光成立。
	// 高光压到 0.22/粗糙 0.30：低机位掠过时不再把整圈天空反光读成水膜。
	float glass_gloss = glass_k * (1.0 - glass_edge);
	ROUGHNESS = mix(1.0, 0.30, glass_gloss);
	SPECULAR = mix(0.0, 0.22, glass_gloss);
	METALLIC = mix(0.0, 0.02, glass_gloss);
}
