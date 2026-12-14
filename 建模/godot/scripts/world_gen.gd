# -*- coding: utf-8 -*-
"""世界生成五色生· 三层地形 · 规则化散布
地形（沿用 game_terrain.py 的三层设计）
  生活层：中央平坦平原（出生点，周围留空建营地）
  水体：蓝月灵湖（噪声湖 + 沙滩环带 + 水面）
  冒险层：紫晶高台（断崖台地 + 楔形土坡 + 顶部遗迹）
  远景：外围起伏丘陵
植被（2026-11-06 起）没有命名生态：树种 / 密度 / 草灌地被全部由地形属性
（湿 wet、土 soil、岩 rock、坡 slope、海拔 h）+ 150 m 林分噪声现场求值。
遗迹叙事：完整遗迹（拱门/石圈）在绯樱古谷地；残破遗迹散布高台           石墙石阶守高台坡顶"""
extends Node3D

const SIZE := 240.0          # 整图模式（--no-stream / --selftest）的世界边长（米）
# 无限世界（默认流式）下不再有「世界边长」：地形/水/散布全部按区块在世界坐标上
# 现场求值，可以一直往任何方向走。SIZE 只剩下两个用途——
#   1) 整图对照路径（--no-stream、--selftest）的 rect 尺寸；
#   2) 出生营地那批「一次性内容」的散布半径上限（SPAWN_HALF）。
## 默认出生点（设计基准）。出生营地、瀑布、河流的构图都是按它调过的，
## 所以它继续留在代码里当"原点"，随机出生只在它的邻域里挑。
const SPAWN_XZ_DEFAULT := Vector2(2049.0, 1274.0)
## **运行时出生点**（P1b 随机出生，BIOME_DESIGN_V2 §5）。
## 为什么是 var 而不是 const：全文件 50 多处都按 `SPAWN_XZ` 这个名字取点
## （出生保底、生物安全圈、区块原点、玩家落点……）。改名成常量表会引来
## 一大片无意义的重命名，而这条"出生点会变"的事实只需要一个可写变量表达。
## 默认值 = 设计基准，`--spawn-fixed` / `--selftest` 时保持不变（截图与自检要可复现）。
var SPAWN_XZ := Vector2(2049.0, 1274.0)
## 出生点是否已经挑过。只在**第一次**建层时挑（`_phase_layers` 可能被多次调用：
## 流式区块、区域重建都会经过它）。出生点一变，已经围着旧点摆好的保底/篝火/
## 生物安全圈就全部错位——这种错位没有任何报错，只会表现为"资源离出生点很远"。
var _spawn_picked := false
# 出生点选点期间为 true：四轮新增的旱原地形/群落必须在这段时间「隐身」，
# 否则候选集与高度/坡度一变，spawn 就会从 1846,1312 挪走（实测挪了 76 m）。
var _spawn_picking := false
const SPAWN_HALF := 112.0             # 出生区一次性内容（倒木/纤维/黏土/生物）的散布半径

# ---------------------------------------------------------------- 草原垂直切片
# 只在「出生群落最终判定 = plain」时铺这一片，其他群落的生成结果与行为不变。
# 石环是群落内的地标、保底食物点和过夜目标；守环野猪是这一片唯一的专属威胁。
const PLAINS_SLICE_NAME := "风语石环"
const PLAINS_SLICE_MIN_DIST := 44.0
const PLAINS_SLICE_MAX_DIST := 86.0
const PLAINS_SLICE_TARGET_DIST := 62.0
const PLAINS_SLICE_RING_R := 6.5
const PLAINS_SLICE_CLEAR_R := 11.0
## 完成后「风语庇护」的作用半径（米）。与 survival 的棚屋保温同口径。
const PLAINS_SLICE_SHRINE_R := 10.0
var spawn_biome_id := ""
var _spawn_biome_ready := false
var _plains_slice_on := false
var _plains_slice_built := false
var _plains_slice_finished := false
var _plains_site := Vector2.ZERO
# 角色色板（2026-11-12 色板校准，饥荒规格第 3 章）：角色必须比环境亮，但不能是纯白。
# 实测现状角色渲染 V=0.90 / S=0.03（纯白），草地中位 V=0.48 —— 差 7 档，
# 读作「贴纸贴在画上」而不是「奶油色角色 + 墨线」。乘这个暖色把 Albedo 拉到
# V≈0.72 / S≈0.18，落在规格「角色 V 0.55–0.75 / S 0.15–0.35」内。
# 回退：--char-pal=0 或 set_char_pal(0)，不改任何几何。
# 2026-11-19 v5 可爱风角色：几何自带顶点色（皮肤 #E9B88F / 上衣 #4F7A63 等已按
# 「比地面亮一档」配好），再乘 0.74/0.70/0.60 会把上衣压到比草地还暗，
# 实机截图里角色读成灰蓝剪影。这里改成近似中性（只补一点点暖），保留 CLT 口径的
# 明度口径但不再压暗。回退：--char-pal=0 / set_char_pal(0)。
const CHAR_ALBEDO_TINT := Color(1.00, 1.02, 0.96)
# 树冠压深（2026-11-12 色板校准）：规格要求「树冠比地面深一档」（ΔV = 0.06）。
# 实测终版同框图（7 m 广角）草/苔中位 V=0.465、树冠中位 V=0.440，只差 0.025 ——
# 叶背着色（fill 0.10→0.62）把树冠整体抬亮了，上下分离靠色相在撑，不靠明度。
# 这里只对「叶片像素」乘 CANOPY_LUM（树皮走 bark 掩码，不受影响），
# 0.92 → 树冠 V≈0.405，ΔV≈0.06，正好一档；仍在规格区间 0.28–0.45 内。
# 回退：--canopy-lum=1.0（启动期生效，生成前已建树的材质不回溯）。
const CANOPY_LUM := 0.92
const STEP := 1.0            # 地形网格 2m建造网格）
const N := 240               # 每边格子
const SEED := 20261014
const WATER_Y := -0.42          # 河面：河-0.75~-0.95，水面高 0.35~0.5 m
# P0.5：沙漠绿洲 / 矿区水井不再用建模水盘，而是地形挖出的局部水面。
# 这里只保留交互 marker（不可见 Area3D）和占地清单；水面网格由 _build_spot_water 生成。
const WATER_SOURCE_SCRIPT := preload("res://scripts/play/water_source.gd")
var _water_sources_done := false
## 已经放下的水源占地（[Vector2 中心, 半径]）。群落植被落点要避开它，
## 否则沙漠枯木/仙人掌会正好长在池心，实拍像一根横跨水面的木头。
var _water_source_zones: Array = []
## 截图/验收用：--terrain-stage=N 只打开到第 N 项（1 草 / 2 土斑+岸 / 3 泥滩 /
## 4 雾+远山 / 5 兽径 / 6 岩层）。默认 6 = 全部打开。只影响视觉开关，不改地形。
var _terrain_stage := 6
## 固定地形水面（绿洲/水井）：spot 描述走 _spot_at，水面走 _build_spot_water。
var _terrain_spots: Array = []
## 两个矿区都选完后再允许 mine 群落判定，避免矿区选址被自己的分类带偏。
var _mine_zones_ready := false
## 冷地切片：第一次生成时选一处平坦雪原，放地热泉 + 3 个霜脂 + 2 个物证。
## 用独立 rng，绝不动主随机流；选点只读 ground_h/biome，不改地形。
var _cold_site := Vector2.ZERO
var _cold_site_ready := false
var _cold_slice_done := false
## 冷地热泉做成真正的地形碗：中心平地挖到泉底，外圈用 smoothstep 收口。
## 水面是局部平面，不参与全局 WATER_Y（泉在 h≈148 m）。
var _cold_base_y := 0.0
var _cold_cut_on := false
const COLD_SEARCH_R := 680.0
const COLD_MIN_DIST := 170.0
const COLD_SLOPE_MAX := 16.0
const FROST_RESPAWN := 240.0
const HOT_SPRING_RADIUS := 5.0
const COLD_BASIN_R := 8.6          # 碗口外缘，之外完全不动地形
const COLD_POOL_FLAT_R := 5.3      # 泉底平底半径
const COLD_PAD_R := 7.6            # 先把泉周围压成一块平台，避免 14° 坡把水盘切成斜椭圆
const COLD_PAD_OUT := 13.0         # 平台到自然坡的过渡外缘
const COLD_DEPTH := 1.45           # 泉底比原地面低多少
const COLD_WATER_DROP := 0.62      # 水面比原地面低多少（泉要「齐岸」，不是一口井）
## 水岸线不再用固定半径的圆片：等深线（cut=水面深 0.62 m 的那条线）本来就是椭圆，
## 再叠上下面 _cold_rim_wobble 的角向抖动，水/地形交线就是天然湾岸。
const COLD_RIM_BASE_R := 7.112     # 「cut = 0.62」的等深线半径（正圆基准；解 1.45*(1-smoothstep)=0.62）
const COLD_WATER_MARGIN := 0.12    # 水面比等深线多伸 12 cm，藏进地形唇下，接缝由地形自己压住
const COLD_SNOW_INNER_GAP := 0.06  # 雪毯内沿退到湿砾石岸之外：0.35 时雪毯压住了 2/3 的岸带，实拍是一圈白领子
const COLD_SHORE_W := 0.95         # 湿砾石岸带宽度（从水线往外）
const COLD_CLEAR_R := 9.6          # 泉眼净空半径：地热裸地，不长树/草/石

## 雪线以上把地形折痕摊宽（2026-12-07，用户授权动生成结果）。
## 为什么必须动地形：脊顶是 4.3° 的平台、两翼 30°，折痕只有 ~2 m 宽，落在 1 m 网格上
## 就是一条锯齿 —— 反照率里的 V 形色块（母题/坡折线档界跟着三角形走）+ 描边在折痕上
## 画出的墨线。1 m 网格装不下 2 m 的折痕，反照率窗口再宽也摊不开（已试过 7°~33°）。
## 做法：对原始高度 > 76 m 的点，取半径 R 的一圈 8 个采样求平均，按雪线门混入。
## 折痕被摊成 ~2R 宽的缓坡，网格才装得下；雪脊的「脊顶做宽」也是这个副作用。
## 门与雪线颜色门同窗口（76~102 m）：雪线以下逐位不变，其余群落不受影响。
## 代价：雪线以上的落位（雪松/石/冷地选址）会变，生成结果基线要重新取。
## 回退：--snow-soft=0（等价于旧地形）。
const SNOW_SOFT_H0 := 76.0
const SNOW_SOFT_H1 := 102.0
## 半径取 2.5 m（实测）：折痕摊到 ~6 m = 6 个顶点，锯齿消失；4.0 m 会把脊顶摊成
## 24 m 宽的圆穹，画面里背阴坡被挤掉，下半幅中档从 12.6% 掉到 6.0%。
var _snow_soft_r := 2.5

## 泉盆的角向抖动（±15.6%）。三条低频正弦：周期 ≈ 1/3、1/5、1/9 圈，
## 近看是一个个湾，不是齿轮——刻意避开 12/16 这类会和网格对齐的倍频。
func _cold_rim_wobble(ang: float) -> float:
	return 1.0 + 0.085 * sin(ang * 3.0 + 0.65) + 0.045 * sin(ang * 5.0 - 1.15) + 0.026 * sin(ang * 9.0 + 2.30)

func _cold_rim_r(ang: float) -> float:
	return COLD_RIM_BASE_R * _cold_rim_wobble(ang)

## 玻璃原：旧文明只留地质，不摆任何 GLB。一个浅盆 + 黑玻璃壳 + 裂缝色带。
## 与冷地/水源/矿区的选址互斥，避免两个地貌抢同一块地。
var _glass_site := Vector2.ZERO
var _glass_site_ready := false
var _glass_base_y := 0.0
var _glass_cut_on := false
var _glass_res_done := false
const GLASS_SEARCH_R := 900.0
const GLASS_MIN_DIST := 240.0
const GLASS_R := 13.5              # 玻璃壳外缘，之外完全不动地形
const GLASS_FLAT_R := 8.0          # 盆底平底半径
const GLASS_PAD_R := 11.5          # 先把周围压成平台，避免坡地把盆切成斜椭圆
const GLASS_PAD_OUT := 18.0        # 平台回自然坡的外缘
const GLASS_DEPTH := 0.85          # 盆底比原地面低多少
const GLASS_LIP := 0.16            # 玻璃缘比原地面抬多少：一圈薄唇，避免读成水坑
const GLASS_SEGS := 9.0            # 外缘多边形段数（shader 用同一组节点半径）
const GLASS_EDGE_K := 1.14         # 玻璃壳实际止于 1.14×节点半径；再往外才是灰烬环

# 玻璃原黑曜石节点：只放 3 处，沿盆缘外侧的灰烬环分布；不铺进中央镜面。
# 半径 = 玻璃壳外缘（1.14×r_eff）+ 1.15 m，保证整块节点落在壳外，
# 而不是站在黑玻璃唇上。角度挑 r_eff 较小的几段，三块都留在 18 m 平台内。
const OBSIDIAN_ANGLES := [1.40, 2.46, 5.20]
const OBSIDIAN_SCALES := [1.05, 0.92, 1.10]
const OBSIDIAN_GAP := 1.15          # 节点中心到玻璃壳外缘的水平距离
const OBSIDIAN_YIELD := 2           # 每处给 2 块，跑一趟值得
const OBSIDIAN_RESPAWN := 480.0     # 8 分钟回填，比普通矿短一点

# 生态锚点（世界坐标
const TREE_SITES := [
	{"k": "palm", "h": [0.0, 12.0], "w": [0.55, 1.0], "s": [0.0, 10.0]},
	{"k": "glowmoon", "h": [0.0, 20.0], "w": [0.50, 0.95], "s": [0.0, 15.0]},
	{"k": "cherry", "h": [8.0, 40.0], "w": [0.40, 0.85], "s": [0.0, 25.0]},
	{"k": "oak", "h": [0.0, 45.0], "w": [0.25, 0.75], "s": [0.0, 30.0]},
	{"k": "verdant", "h": [0.0, 45.0], "w": [0.20, 0.70], "s": [0.0, 30.0]},
	{"k": "amethyst", "h": [25.0, 60.0], "w": [0.20, 0.60], "s": [0.0, 35.0]},
	{"k": "birch", "h": [0.0, 60.0], "w": [0.20, 0.80], "s": [0.0, 32.0]},
	{"k": "conifer", "h": [35.0, 75.0], "w": [0.15, 0.60], "s": [0.0, 34.0]},
	{"k": "snowpine", "h": [86.0, 100.0], "w": [0.00, 0.50], "s": [0.0, 38.0]},
]
const SITE_FEATHER_H := 8.0
const SITE_FEATHER_W := 0.12
const SITE_FEATHER_S := 10.0

## 群落→乔木白名单（2026-11-21 用户口径补丁：乔木分布也要按群落，不再只按海拔池）。
## TREE_SITES 仍负责「这个树种能不能活」（海拔/湿度/坡度），这里负责「这个群落该不该有它」。
## 两层都过才落树：旱原空表 = 不长树；雪线只认雪松；草原只留阔叶/水边树；
## 密林保留全池（由 520 m 林分优势种决定），高山只留针叶/桦/紫晶。
const TREE_BIOME := {
	"plain": ["oak", "verdant", "birch", "cherry", "glowmoon", "palm"],
	"forest": ["oak", "verdant", "birch", "cherry", "amethyst", "glowmoon",
		"conifer"],
	"lake": ["glowmoon", "palm", "birch", "conifer"],
	"highland": ["oak", "verdant", "birch", "amethyst", "conifer"],
	"snow": ["snowpine"],
	"desert": [],
	"mine": [],
}

## 地表分层规则表（2026-12-02）：每种地貌配哪些覆盖模块、目标覆盖率、纹理下限。
## 草密度、纹理退场都从这张表派生，是唯一数据源；表本身在
## `scripts/play/cover_rules.gd`（改表即改全局分层）。
const COVER_RULES := preload("res://scripts/play/cover_rules.gd")
## 地表覆盖模块（砾石/碎石/落叶/泥壳）。2026-12-06 之前只有 layout、没有任何调用点，
## 所以「砾石带」在世界里根本不存在；沙漠坡脚带（DESERT_ART_SPEC §B）是第一个接线处。
const COVER_GRAVEL := preload("res://scripts/play/cover_gravel.gd")
## 矿区矿渣层（mine · gravel 0.45 + mud 0.10）。2026-12-06 第二个接线处。
const COVER_SCREE := preload("res://scripts/play/cover_scree.gd")

const ROCKS_LOW := {"mossy": 0.44, "cobble": 0.24, "pebble": 0.16, "boulder": 0.16,
	"block": 0.0}
# 高处岩型：24 m 以上不再按生态区挑「苔石/圆砾」——
# 那套是按低地林下配的，搬到山腰就是「草坪上摆了几块河卵石」。
# 2026-11-21 石族 v2：高处彻底移除 boulder（雪盖会把圆顶读成白馒头），
# 新增 crag 承担山脊/雪线的竖高剪影；block（平顶岩台 e）也回到高处，
# 但 e 已改成直壁宽平顶，雪只挂顶面，不再读成圆包。crag 权重从 .32 降到 .18，
# 避免雪线变成一排白色帐篷。shale/rubble 统一低楔 c。
const ROCKS_HIGH := {"shale": 0.24, "rubble": 0.16, "crag": 0.18, "block": 0.14,
	"crystal": 0.06, "cliff_slab": 0.10, "scree_pile": 0.16,
	"snow_patch": 0.08}
# 矿区专用石型：不再让圆钝 boulder 占满视野；用竖高 crag、平顶 block、
# 低楔 rubble/shale、板岩和碎石坡凑出三档体量，近景才不是同一颗石头的复制。
const MINE_ROCK_TYPES := {"boulder": 0.20, "block": 0.20, "crag": 0.18,
	"rubble": 0.14, "shale": 0.12, "cliff_slab": 0.09, "scree_pile": 0.07}
# 石材近似碰撞半径（米）—w2 库实际落到的文件重标（2026-10-22；v2 2026-11-21）
# 换库后同一文件被多个键共用，半径必须等于该文件真实半宽，否则要么浮空要么陷地
#   qt_rock_a 2.52 x 2.64 x 2.30 半宽 1.26（v2 宽平底角砾）
#   qt_rock_b 1.96 x 1.79 x 1.68 半宽 0.98（v2 矮宽斜方块）
#   qt_rock_c 1.66 x 1.38 x 1.74 半宽 0.83（v2 低矮楔形 + 贴地碎块）
#   qt_rock_d 2.20 x 3.00 x 1.80 半宽 1.10（v2 高角砾）
#   qt_rock_e 2.10 x 1.05 x 1.70 半宽 1.05（v2 平顶岩台）
#   qt_iron_ore 1.70 x 1.25 x 1.55 半宽 0.85
#   qt_coal_ore 1.76 x 1.10 x 1.56 半宽 0.88
const ROCK_RADIUS := {
	"boulder": 1.32, "cobble": 0.93, "mossy": 0.87, "shale": 0.87, "crystal": 0.86,
	# 2026-11-21 v2 新增岩型/矿石
	"crag": 1.16, "block": 1.10, "iron_ore": 0.88, "coal_ore": 0.91,
	# rubble 已从 b 改 c：半径 0.93 → 0.87（c 半宽 0.83 + 4 cm 余量）
	"rubble": 0.87,
	# 「cliff」是水岸大石的别名（_build_cliffs 用），落地文件同 qt_rock_a。
	# 2026-11-08 补登：此前该键查不到半径/包围盒，落地只能写死 _min_ground(1.6)-0.26，
	# 水岸两件因此埋到 1.09~1.17 m。
	"cliff": 1.32,
	"pebble": 0.93, "pillar": 0.66, "arch": 1.43, "obelisk": 1.06, "ore": 0.86,
	"broken_pillar": 0.66, "broken_arch": 0.93, "broken_obelisk": 0.93,
	"ruin_base": 0.93, "wall": 1.32, "stairs": 0.90, "stone_circle": 0.93,
	# 遗迹铺地（v19 改八棱台座）：GLB 实测 5.61 x 0.46 x 5.59，半宽 2.81
	"ruin_floor": 2.81,
	# v20 S5 山体两件（重建后 GLB 实测）：崖壁 1.65 x 2.75 x 1.28 半宽 0.83 /
	# 碎石坡 2.10 x 1.87 x 2.35 半宽 1.17 / 残雪 1.76
	"cliff_slab": 0.83, "scree_pile": 1.17, "snow_patch": 1.76,
}
# 石材真实包围盒（glTF 空间，scale=1 时）：[y_min, y_max]，用于精确落地
# 2026-11-21 石族 v2：a/b/c 的 x/z 半宽与 y 范围仍逐轴沿用 v1 表值，
# 只是几何从 cube-sphere 圆瓣换成平底棱带；新件 d/e/矿石的 y 为实测值。
const ROCK_BBOX := {
	"boulder": [-0.520, 2.120],
	# mossy 改 c 后与 rubble/shale 同包围盒
	"mossy": [-0.250, 1.120], "ore": [-0.250, 1.120],
	# 2026-11-21 v2 新增岩型/矿石（GLB 实测）
	"crag": [-0.300, 3.000], "block": [-0.220, 1.050],
	"iron_ore": [-0.180, 1.250], "coal_ore": [-0.180, 1.100],
	# 水岸大石别名（同 qt_rock_a），补齐后 _rock_y 才能做 ymin 补偿
	"cliff": [-0.520, 2.120],
	"pebble": [-0.300, 1.490], "cobble": [-0.300, 1.490],
	# rubble 改 c / shale 改 c 后的实测包围盒
	"rubble": [-0.250, 1.120], "shale": [-0.250, 1.120],
	"crystal": [-0.250, 1.120], "arch": [-0.180, 2.923],
	"obelisk": [-0.101, 3.180], "pillar": [-0.111, 2.307], "wall": [-0.520, 2.120],
	"stairs": [0.00, 1.44], "stone_circle": [-0.300, 1.490], "ruin_base": [-0.300, 1.490],
	"broken_pillar": [-0.111, 2.307], "broken_arch": [-0.300, 1.490],
	"broken_obelisk": [-0.300, 1.490],
	# 遗迹铺地：八棱台座底 -0.16，石板顶面 0.296（GLB 实测总高 0.46）
	"ruin_floor": [-0.160, 0.296],
	# v20 S5 山体两件（重建后 GLB 实测）：崖壁底 -0.152 / 顶 2.595（三层收分崖柱，
	# 总高 2.75）、碎石坡底 -0.080 / 顶 1.789（收窄到 2.1 m、锥尖补高到 1.87）、
	# 残雪 0.02~0.15
	"cliff_slab": [-0.152, 2.595], "scree_pile": [-0.080, 1.789],
	"snow_patch": [0.020, 0.156],
}

# 轴心归零补偿（G7，2026-11-05）：assets/quad 下这批 GLB 的 POSITION 已整体平移，
# 使 bbox.min.y == 0（轴心落在地面，符合 A-1）。本表值 = 改造前 bbox.min.y，
# 由 _spawn_model 按「文件 × 实例缩放」回加，保证贴地结果与改造前逐像素一致。
# 石族不在此表：_rock_y() 已经用 ROCK_BBOX 的 y_min 做过同一笔补偿。
# 房屋三件（qt_hut_long / qt_shed / qt_totem）2026-11-07 AUDIT-01 已删除条目：
# 它们的 GLB 从未烘零（min.y 本身就是设计埋深 -0.16 / -0.101 / -0.16），留着会
# 在补了 houses/* 别名后变成可达、从而多埋 0.16 / 0.10 m。
# 树三件（qt_tree_birch / qt_tree_giant / qt_tree_young）2026-11-07 AUDIT-02 已删除条目：
# 实测这三件 GLB 的 min.y 仍为 -0.40 / -0.45 / -0.45（从未烘零，不属 BAKE_MINY_ZERO），
# 表里再留 -0.42 / -0.45 / -0.45 会在实机里多沉 0.40~0.55 × 缩放（P-02 的前半段）。
# 现在只保留几何自带埋深，与 qt_tree_palm 同一套口径；要恢复「烘零 + 查表」路线须
# 重跑 build_quad_set.py 把这 3 件真正烘零后再把条目加回来。
# 注：qt_tree_young 已于 2026-11-22 退役，cherry/blossom 改挂 qt_tree_broad；以上仅为历史说明。
const PIVOT_OFFSET := {
	"qt_fire": -0.07201,
	"qt_grass": -0.03,
	"qt_grass_tall": -0.03,
	"qt_harvest_shroom_full": -0.04,
	"qt_item_mushroom": -0.04,
	"qt_patch_dirt": -0.05402,
	"qt_patch_gravel": -0.05402,
	"qt_patch_moss": -0.05402,
	"qt_reeds_dry": -0.04846,
	"qt_reeds_green": -0.05,
	"qt_shrub": -0.05965,
	"qt_tree_broad": -0.45,
	"qt_tree_snag": -0.35,
}

# 模型设计地面线（2026-11-08 埋深专项）：值 = 该 GLB 里「应当与地形相接」的局部 y。
# 落地时把这条线压到地面，而不是把轴心（y=0）压到地面。
#
# 为什么需要：桦树 GLB 的轴心并不在可见地面线上——竖向剖面实测
#   y[-0.50,-0.20] 深色根系（vcol≈0.04/0.02/0.01），y[-0.20,+0.20] 浅色根颈
#   （r_max≈0.52、vcol≈0.36/0.32/0.26 起、最亮 0.45/0.41/0.34）。
# 轴心压在「地面 +0.06」时，根颈上沿（+0.20×s）整圈露在地表之上，近景读成
# 「树站在一块白色方基座上」；同时 AABB 最低点又在 -0.40×s，报表把它算成
# 「埋深 0.25~0.90 m」——两个读数都是同一个原因：轴心地面线与可见地面线差了 0.20 m。
# 把 +0.20 这条线压到地面后，根颈整体没入土里、树干从地面自然长出，
# 与其它已烘零（min.y=0）的树族同一套口径。
const TREE_GROUND_Y := {
	"qt_tree_birch": 0.200,
}

# 每个树种的远距 LOD 距离：[近景结束, 近景淡出宽度, 远景消失, 远景淡出宽度]。
# 近景在阈值后 8 m 内 SELF 抖动淡出，远景在阈值处完全不透明接管；
# 过渡只让近景参与 dither，远景不淡入，避免两节点同时 dither 的性能倒挂。
# 2026-11-21：白桦两节点方案扩到巨树、阔叶、针叶、柏、杉、棕榈、幼树、枯木；
# 2026-11-22：雪松不再用独立平台层件，改挂 qt_tree_conifer 连续针叶；旧件仅留工具预览。
const TREE_LOD_RANGE := {
	"qt_tree_birch": [120.0, 12.0, 320.0, 40.0],
	# 巨树冠幅 10.3 m，比白桦宽一倍；150 m 切远景，让近景大叶多留一会儿
	"qt_tree_giant": [150.0, 20.0, 360.0, 40.0],
	"qt_tree_broad": [110.0, 10.0, 300.0, 30.0],
	"qt_tree_conifer": [125.0, 12.0, 320.0, 40.0],
	"qt_tree_palm": [110.0, 10.0, 300.0, 30.0],
	"qt_tree_snag": [90.0, 8.0, 240.0, 30.0],
}
# 基部横移补偿（2026-11-07 AUDIT-03）：GLB 已烘到 min.y=0 的资产，XZ 轴心必须对准树干。
# qt_tree_palm 是「按树冠包围盒居中」的，实测树干基部中心被带到 (-1.059, +0.108)，
# 而碰撞体仍按节点原点放——玩家会撞在离树干 1.06 m 的空气上，岸线摆放也会整体偏。
# 补偿只平移 MeshInstance3D 子节点（局部空间，父级 yaw/scale 自动带上）；
# 不能挪实例本身，否则作为子级的碰撞体会跟着走，等于把错位换个方向再犯一次。
# 把 GLB 的 XZ 轴心重新对到树干基部后，本表应清空。
const PIVOT_XZ := {
	"qt_tree_palm": Vector2(1.059, -0.108),
}
# 树间距（米）：大树稀疏、小树紧凑，避免均质# 数= 0.75 x 该树种映射到w2 资产冠幅（实GLB 包围盒宽度）#   w2_tree_broad  冠宽 7.36 m（oak/verdant/amethyst 用）5.5
#   w2_tree_giant  冠宽 10.11 m（glowmoon 用）              7.9
#   w2_tree_palm   冠宽 6.3 m（palm 用）                    7.2
#   w2_tree_birch  冠宽 3.59 m（birch 用）                  2.85
#   w2_tree_young  冠宽 5.13 m（cherry/blossom 用）         3.9
# 旧值（oak 9.5 / pine 9.0）是按写实库 13-14 m 冠幅算的，对 w2 7.36 m
# 冠会留下 2 m 空档，林冠读不成"连片"，所以这一版按新库重算
const TREE_SPACING := {
	"oak": 5.5, "verdant": 5.2, "amethyst": 5.2,
	"palm": 7.2,
	"glowmoon": 7.9, "cherry": 4.6, "blossom": 4.6,
	"birch": 2.85,
	# v18 高山树种：按 0.75 × 实际冠幅（4.2 / 6.4 / 8.0 m 档）
	"conifer": 5.5, "snowpine": 4.6, "dead": 6.0,
}
const SPREAD_STEP := 2.5      # 散布候选网格（米）
const SPREAD_HALF := 112.0    # 散布半径

# carpet/fungus/shrubs/ferns/deadwood 散布参数（保守概率，控制顶点预算
# 花毯/灌木/蕨的概率已改为按地形属性现算（见 _place_cell），不再按生态查表。
const DEADWOOD_CHANCE := 0.015    # 仅林(grove>0.5)
const DEADWOOD_W := {"stump": 0.28, "log": 0.26, "log_mossy": 0.22,
	"broken_log": 0.09, "branch_pile": 0.05, "snag": 0.10}
const SMALL_ROCK_CHANCE := {"pebble": 0.0085, "cobble": 0.0068,
	"rubble": 0.0060, "shale": 0.0040}

# 聚居点：散布排除+ 手动摆放房屋/道具
const SETTLEMENTS := [
	{"pos": Vector2(2049, 1274), "r": 16.0},   # 出生营地
	{"pos": Vector2(26, 32), "r": 26.0},    # 苍翠村落
]
# 遗迹群净空区：树岩石不散布进遗迹 footprint，防止柱石与树干穿模
const POI_CLEAR := [
	{"pos": Vector2(58, -61), "r": 19.0},   # 对岸台地神殿群（围垣 r=15 + 构件半径	{"pos": Vector2(60, 80), "r": 31.0},    # 近景梯田祭祀大道（大道端d=28 + 构件半径	{"pos": Vector2(44, -18.5), "r": 5.0},  # 北岸河滩石阶
	{"pos": Vector2(30, 52), "r": 7.5},     # 外围聚簇 ×5（十r.4 + 构件半径	{"pos": Vector2(88, 48), "r": 7.5},
	{"pos": Vector2(44, 100), "r": 7.5},
	{"pos": Vector2(-52, 6), "r": 7.5},
	{"pos": Vector2(-38, 30), "r": 7.5},
]

# ================================================================ 文明遗迹（晶格稀有散布）
#
# 为什么用晶格而不是纯概率：纯随机会让「走三个小时一个都没有」和「一屏三座」都出现。
# 晶格给的是「周期 + 格内随机」——周期保证必然性（往任何一个方向走够远一定有），
# 格内哈希保证随机性（同 seed 同一格必然同一处，存档/回放可复现）。
# 做法与区块网格同源：同一个 hash 派生位置，不同盐值派生模板。
#
# 尺度硬约束：单处文明的核心半径必须 < 区块卸载半径（180 m）。
# 否则玩家站在遗迹边缘时中心区块被卸载，巨构会凭空消失。
const CIV_CELL := 600.0          # 文明候选格边长（米）
const CIV_CHANCE := 0.15         # 每格有文明的概率 → 平均间距 ≈ 1550 m（步行约 5 分钟）
const CIV_SPAWN_SAFE := 450.0    # 出生点保护：这个半径内绝无文明（走出营地才进入荒野）
const CIV_CLEAR := 85.0          # 核心净空半径：这圈内不长树石草，遗迹才站得住
const CIV_CLEAR_FOREST := 9.0    # 古林遗址例外：它的全部内容只有 2.4 m 石圈 + 脚下碎石。
                                 # 套 85 m 净空会把「林中的缝隙生活」清成一圈草坪（实测），
                                 # 只剩八个石头孤零零摆在草上——文明的语境被净空吃掉了。
const CIV_MARGIN := 0.40         # 格内位置抖动比例（0.4 → 最多偏离格心 120 m）

# wild2 / B 方案：遗迹建模全部下线。台地、峡谷、沙下城这类“地形自己就是遗迹”
# 的地貌仍然保留；拱门/方尖碑/石圈/铺地/散石等人工构件一个都不再实例化。
const CIV_MODELS := false

# 手工锚点：在纯程序生成之上留一个「必出」的口子。
# 为什么要有：晶格保证「走够远一定有」，但保证不了「玩家第一次遇见的是最好看的那处」。
# 3A 的做法都是混合的——程序铺量，手工钉关键点。这里钉的是坐标与模板，
# 落点不再被地形打分改写，所以能精确控制「出营地后第一眼看到什么」。
# 格式：{"pos": Vector2(x, z), "id": "<CIV_SITES 里的 id>"}，一个格子最多一处。
const CIV_ANCHORS := [
	# 示例（取消注释即生效）：
	# {"pos": Vector2(520, -760), "id": "ring_builders"},
]

# 文明遗址表：模板不再随机抽，而是由落点地形决定（见 _civ_kind_score）。
# 「先有地形，才有文明」——山城凿进山体、湖岸贴着水线、盆地是陷落的城、
# 沙下的门只露半截、平原才有资格立完整的环石。
#   embed     巨构整体埋深（米）：沙漠/盆地埋得深，平原几乎贴地
#   floor_r   遗迹铺地半径（米）：沙漠只露一小片，平原铺满
#   floor_miss 石板缺片率（越高越残）
#   stone/dark 巨构石材主色/暗色；tint 铺地乘色——三者都取自「当地岩层」，
#              文明不是盖在地理上的贴纸，而是从这块地里采出来的石头。
# 下标顺序必须与 _civ_kind_score 里的 tpl 编号一致。
const CIV_SITES := [
	{
		"id": "mountain_city", "kind": "mountain",
		"giants": ["gate_60", "obelisk_40"],
		"embed": 3.4, "floor_r": 30.0, "floor_miss": 0.30, "floor_slope": 34.0,
		"stone": Color(0.46, 0.47, 0.48), "dark": Color(0.33, 0.34, 0.35),
		"tint": Color(0.74, 0.78, 0.84),          # 板岩：冷灰蓝
	},
	{
		"id": "lake_cult", "kind": "lake",
		"giants": ["ring_pillars", "obelisk_40"],
		"embed": 0.5, "floor_r": 34.0, "floor_miss": 0.22,
		"stone": Color(0.68, 0.68, 0.60), "dark": Color(0.46, 0.49, 0.43),
		"tint": Color(0.90, 0.94, 0.84),          # 石灰岩带藻绿
	},
	{
		"id": "sunken_city", "kind": "basin",
		"giants": ["fallen_block", "fallen_block", "obelisk_40", "ring_pillars"],
		"embed": 2.8, "floor_r": 38.0, "floor_miss": 0.25,
		"stone": Color(0.55, 0.43, 0.34), "dark": Color(0.38, 0.29, 0.23),
		"tint": Color(1.06, 0.80, 0.66),          # 红砂岩
	},
	{
		"id": "buried_city", "kind": "desert",
		"giants": ["gate_60", "fallen_block"],
		"embed": 3.8, "floor_r": 22.0, "floor_miss": 0.40,
		"floor_prof_max": 0.35,                   # 只在沙丘间地铺地；沙脊上不铺
		"stone": Color(0.80, 0.75, 0.65), "dark": Color(0.62, 0.565, 0.49),
		"tint": Color(1.08, 0.94, 0.76),          # 晒白的砂岩，比沙深半档
	},
	{
		"id": "ring_builders", "kind": "plain",
		"giants": ["ring_pillars", "obelisk_40", "gate_60"],
		"embed": 0.4, "floor_r": 42.0, "floor_miss": 0.15,
		"stone": Color(0.60, 0.60, 0.56), "dark": Color(0.44, 0.44, 0.42),
		"tint": Color(0.96, 0.96, 0.92),          # 风化青灰
	},
	{
		# 古林：这里没有第一纪元的巨构。
		# 第一纪元把森林做成了世界的「皮肤」，皮肤上没有关节——所以只留下
		# 第二纪元（妖精）的生活痕迹：石圈、土堆、一条被踩实的小径。
		# 尺度是人手的尺度，与山里的四十米巨构形成对比。
		"id": "forest_fey", "kind": "forest",
		"giants": [],
		"embed": 0.0, "floor_r": 0.0, "floor_miss": 0.0,
		"stone": Color(0.55, 0.52, 0.46), "dark": Color(0.38, 0.35, 0.30),
		"tint": Color(1.0, 1.0, 1.0),
	},
	{
		# 台地：唯一「从上往下才读得懂」的地貌。第一纪元的标记是刻给山看的，
		# 所以它只在能俯瞰的地方成立——台顶一圈同心方框刻痕 + 一件矮碑。
		# 不做铺地、不做碎石：台面本身是干净的，任何散件都会破坏「平顶」的读感。
		"id": "mesa_altar", "kind": "mesa",
		"giants": ["mesa_stele"],
		"embed": 0.6, "floor_r": 0.0, "floor_miss": 0.0,
		"stone": Color(0.56, 0.50, 0.42), "dark": Color(0.38, 0.34, 0.28),
		"tint": Color(1.0, 1.0, 1.0),             # 层状砂岩：与台地岩层同色
	},
	{
		# 峡谷：全工程唯一「零模型」的第一纪元遗迹——地形自己就是遗迹。
		# 谷底只放一件半埋的沉钟（钟口朝上），真正的结构在崖壁的竖槽里。
		"id": "ribs", "kind": "canyon",
		"giants": ["sunken_bell"],
		"embed": 2.2, "floor_r": 0.0, "floor_miss": 0.0,
		"stone": Color(0.44, 0.43, 0.41), "dark": Color(0.30, 0.29, 0.27),
		"tint": Color(1.0, 1.0, 1.0),             # 裸岩
	},
]

# 房屋足迹半宽 [hx, hz]（scale=1，取w2 GLB 实测包围/ 2026-10-22 换库后重标）
#   houses/dome|oval w2_hut_round  5.76 x 4.44 x 5.76 [2.88, 4.44, 2.88]
#   houses/tipi      w2_shed       3.80 x 2.42 x 2.70 [1.90, 2.42, 1.35]
#   houses/chief     w2_hut_long   6.04 x 3.75 x 4.18 [3.02, 3.75, 2.09]
# 旧值（dome 2.24 / chief 3.55）是按写实库 4.5 m 小屋量的，w2 圆屋直径 5.76 m# 沿用旧值会让碰撞盒缩在墙里、玩家能穿墙进屋
const HOUSE_BOX := {
	"dome": [2.88, 4.44, 2.88], "tipi": [1.72, 2.43, 1.13],
	"oval": [2.88, 4.44, 2.88], "chief": [1.89, 3.20, 2.52],
}
# 房屋近似碰撞半径（米足迹外接半径，仅用于间距与卡片筛
const HOUSE_RADIUS := {"dome": 2.88, "tipi": 1.90, "oval": 2.88, "chief": 3.02}
# 道具碰撞[x 半宽, 全高, z 半宽]（scale=1，取w2 GLB 实测包围/ 2）# 换库时这里必须同步：旧值是按写实库 props 量的（fence 半宽 1.19 = 全长 2.38 m），
# w2_fence 全长 3.31 m、w2_bridge 4.44 m，沿用旧值会让碰撞盒比模型小一半
const PROP_BOX := {
	"campfire": [0.69, 1.16, 0.72], "fence": [1.66, 1.14, 0.12],
	"rack": [1.12, 1.71, 0.08], "totem": [0.86, 2.78, 0.29],
	"dryrack": [0.94, 2.02, 0.08], "grill": [0.69, 1.16, 0.72],
	"door_panel": [1.66, 1.14, 0.12], "fence_gate": [1.03, 1.49, 0.41],
	"fence_corner": [1.66, 1.14, 0.12], "ladder": [0.22, 2.16, 0.06],
	"bridge": [1.30, 0.88, 0.62], "pot": [0.31, 0.56, 0.31],
	"fall": [4.11, 2.73, 3.73], "terrace_l": [2.24, 1.90, 5.02],
	"terrace_s": [1.47, 1.40, 3.20],
}
const PROP_SHAPE := {
	"campfire": [0.8, 0.7, 0.35], "fence": [1.3, 1.1, 0.55],
	"rack": [0.6, 1.8, 0.9], "totem": [0.45, 2.4, 1.2],
	"dryrack": [1.0, 1.6, 0.8], "grill": [0.8, 1.2, 0.6],
	# 建筑构件（village_props.py）：门扇/栅栏围栏转角/木梯/木桥
	"door_panel": [0.55, 1.6, 0.80], "fence_gate": [1.10, 1.15, 0.55],
	"fence_corner": [1.30, 1.15, 0.55], "ladder": [0.45, 3.0, 1.5],
	"bridge": [1.50, 1.10, 0.60],
}

# 世界生成完成后发出（counts == _counts）：供外部系统订阅，避免硬编码节点路# 生成完成（保持原口径：整图一次调用时即整图完成）
signal world_ready(counts: Dictionary)
# ---- 为「分区生/ 流式加载 / 交互」预留的接口（只留钩子，不含玩法-----------
# 单个区域生成完成：[{ "rect": Rect2, "seed": int, "cells": int, "counts": Dictionary }]
signal world_region_ready(info: Dictionary)
# 一个或多个区域生成完成（整= 1 个区域）：Array[Dictionary]
signal world_regions_ready(regions: Array)
# 世界生成是否还在进行（流式加载期间为 true；整图同步生成不产生此信号）
signal world_progress(stage: String, done: int, total: int)
# 「可交互物」钩子：仅当 _spawn_model 收到非空 meta 时发出，携带 (res, 世界坐标, meta)# 本轮只留接口：不创建交互节点、不接输入、不改变生成结果
signal interactable_spawned(res: String, pos: Vector3, meta: Dictionary)

const REGION_GRID := 4          # 对齐 _scatter 候选网格的整块
var _generated_regions := {}    # 区块 key { "rect", "seed", "cells" }
var _generated_region := {}     # 最近一个完成区域的信息（默认整图）
var _region_rect := Rect2()     # 当前生成覆盖范围（整图或 generate_region 指定
var _region_seed := 0
var _region_cells := 0          # 本区块实际走 _place_cell 的候选点
var _region_mode := false       # true = generate_region() 显式驱动
var _gen_done := false

# ---- 生成状态（供加载遮罩/首页轮询；只读，不参与任何生成判定与 rng 消耗）----
## 当前阶段名（"选址" / "出生区块" / "生物" …）。遮罩直接显示。
var generation_stage: String = "启动"
## 0..1 的粗进度。只在阶段边界推进，不做逐帧插值。
var generation_progress: float = 0.0
## 当前子步骤（来自 _slice_phase，例如"地形 / 水草 / 散布"）。
var generation_detail: String = ""
## 玩家已可操作（_release_player 之后为 true）。遮罩据此隐藏。
var generation_done := false
signal generation_finished()

# ---- 诊断计数器（只读诊断，不参与任何判定，不改变生成结果）
# 用途：量出「一个区块到底调了多少次 ground_h / _site / _can_place」，
# 用来验证「散布成本 = 地形求值次数」这个假设。用完即可整段删除。
var _diag_gh := 0
var _diag_gh_exact := 0
var _diag_site := 0
var _diag_place := 0
var _diag_cp := 0
var _diag_spawn := 0
var _diag_slope := 0        # T-023 步 7：_slope_deg 调用次数（只读诊断）
var _diag_rows: Array = []
# ---- T-023 步 7 分项计时（仅 --chunk-prof 打开；不参与判定，不改生成结果）
# 键：eval=地形高度求值 / mesh=顶点法线色+网格提交 / flat=_flat_solve / veg=植被布置
#     upload=批量上传+表上传 / other=水面+水草+崖壁+文明
var _pf: Dictionary = {}
var _pf_on := ("--chunk-prof" in OS.get_cmdline_user_args())
# 二级分项（--chunk-prof2）：只打首块内部各子步骤的微秒数，用来定位「第一块 17 s」落在哪。
var _p2_on := ("--chunk-prof2" in OS.get_cmdline_user_args())
var _pf_tbl_us := 0         # 表上传累计（_flat_tbl_upload_now），用于 上传/提交 分项
var _pf_unique := ("--pf-unique" in OS.get_cmdline_user_args())
var _pf_keys: Dictionary = {}
var _pf_nkeys := 0
var _pf_sub: Dictionary = {"gh": 0, "slope": 0, "site": 0, "spawn": 0,
		"near": 0, "cp": 0, "place": 0, "yield": 0, "gc": 0,
		"cpms": 0, "mg": 0, "water": 0}
# 生成让帧预算（µs）：每片工作最多连续跑这么久再让一帧。只影响切分节奏，
# 不碰 rng / 任何判定，改它不改变生成结果（逐位）。
# 2026-11-22 平滑流式专项：上限从 80 ms 压到 12 ms。
#   旧自适应按帧耗的一半放大，低帧率时预算反而涨到 50~80 ms，形成「越卡预算越大」的
#   正反馈；实测开局矿脉/草仍出现 60~169 ms 单帧。现在基础 8 ms、上限 12 ms，
#   单帧生成 + 渲染约 12~16 ms，代价是建块总墙钟变长，换玩家走图不卡。
#   显式传 --chunk-slice-us= 时仍按固定值跑，A/B 对照口径不变。
const CHUNK_SLICE_BASE_US := 8000
const CHUNK_SLICE_MAX_US := 12000
var _chunk_slice_us := CHUNK_SLICE_BASE_US
var _chunk_slice_fixed := false   # --chunk-slice-us= 显式指定后不再自适应
var _frame_us_ema := 0.0          # 帧耗指数平滑（µs），只喂让帧预算
# 加载期临时关全屏特效（glow/SSAO/SSR/体积雾）：队列空闲 2 s 后恢复，
# 首屏/建块的画面里没人看得到后处理，省下的正是每一帧最贵的那几层。
const LOAD_BOOST_RESTORE_S := 2.0
var _load_boost_on := false
var _load_idle_t := 0.0
# ---- 建草分项计时（--veg-prof=1 打开；默认关，关时只有一次 bool 判断，不改任何生成结果）
# 口径：cpu = 墙钟 − 让帧等待。让帧是「把成本摊给后续帧」，不是 CPU 成本，必须单列。
var _veg_prof := ("--veg-prof=1" in OS.get_cmdline_user_args())
# ---- 根部楔逐株 / 按团（T-009 收尾 A/B 对照开关）
# 默认按团：每接受格用格心算一次贴地基底（4 次 ground_h），该格所有株广播同一朝向；
# 每株仍用自己的 hc 作位移 y、自己的缩放作半径。--veg-seam-plant=1 强制逐株，
# 用于开/关逐像素对照（两边 RNG 流完全相同，唯一差异就是基底采样中心）。
var _veg_seam_plant := ("--veg-seam-plant=1" in OS.get_cmdline_user_args())
# 团权缓存开关（仅用于同机况 A/B 对照）：--veg-clump-nb=0 走旧的 9 次 _clump_at 查字典。
var _veg_clump_nb := not ("--veg-clump-nb=0" in OS.get_cmdline_user_args())
var _vp := {"clump_us": 0, "clump_n": 0, "col_us": 0, "col_n": 0,
		"spawn_us": 0, "spawn_n": 0, "site_us": 0, "site_n": 0,
		"seam_us": 0, "seam_n": 0, "yield_us": 0, "yield_n": 0, "cpu_us": 0}

# ---- 高度栅格缓存（保守预筛，**默认开启**；--no-grid-cache 为 kill switch）
# 这个默认是有意选的：2026-11-09 零差异验证通过（[veg] 逐行 DIFF=0，含极端岸坎专项），
# 且实测 precise ground_h 少 25.5%、区块墙钟少 25.0%（OFF/ON 背靠背同热态）。
# 代价是每块一次 18,769 个节点的建表（约 0.6 s），已按 6 ms 让帧切分，不产生帧尖峰。
# 要回到纯精确路径（排查散布差异／低端机省内存）加 --no-grid-cache 即可，行为与旧版逐位一致。
# 只在 _place_chunk_cells / _build_chunk_grass 期间生效，其余系统仍走精确 ground_h，
# 所以地形网格、水面、玩家贴地这些都不受影响。
#
# 2026-11-09 改法：缓存**不再参与任何数值计算**（旧版让 ground_h 直接返回双线性值，
# 近似误差会让坡度/水距判定跨阈值，RNG 流分叉，25 块里 16~23 块树数变化 ±1~8）。
# 现在它只做一件事：证明「这一圈采样点上不可能有水」，从而跳过整组 ground_h；
# 只要有一个采样点落在栅格外、或高度不够高，就返回 false 交给精确求值——
# 即「宁漏不误拒」，通过预筛的候选走的仍是原来的逐点精确路径，判定与 RNG 流逐位不变。
const GC_STEP := 1.0
# 2026-11-23 性能：1 m 整数格点高度精确缓存。terrain / _gc_prepare 都在这套格点上
# 反复求 ground_h；跨相邻区块有大量重叠。只缓存 x/z 恰为整数的点（区块网格点），
# 任意抖动点仍走精确函数，所以生成结果逐位不变。上限清空，防止无限世界涨内存。
const GH_CACHE_MAX := 400000
var _gh_exact_cache := {}
# 2026-11-15 提速单：38 → 21。38 是为了覆盖 _site 的 36 m 水距环，而那一圈对结果没有贡献
# （见 _site 的注释），删掉后只剩 20 m 环（_site）与 ≤7 m 环（_near_water）需要覆盖。
# 候选点严格落在块内（|x-cx0| < 30），半径 20 m 的采样点最远到块边 +20 m；
# 四角取 min 要读 k+1 号节点，故 halo 取 21 而非 20（cols 103，10,609 节点，较 38 m 省 43.5%）。
const GC_HALO := 21.0
# 预筛安全裕量（米）：栅格 1 m 的实测最大插值误差 0.084 m（grid_precision.txt，highland），
# 取 6 倍。预筛用的是「四角节点的最小值」而不是插值，再叠这个裕量 ⇒ 只在明显无水时命中。
const GC_MARGIN := 0.5
var _gc_enabled := not ("--no-grid-cache" in OS.get_cmdline_user_args())
var _gc_on := false            # 当前是否处于缓存生效窗口
var _gc_g := PackedFloat32Array()
var _gc_cols := 0
var _gc_step := GC_STEP
var _gc_ox := 0.0
var _gc_oz := 0.0
var _gc_builds := 0
var _gc_build_ms := 0.0
# 1 m 节点缓存（2026-11-15 提速单）：key = 区块坐标，value = PackedFloat32Array(61×61)，
# 存的是该区块地形网格顶点那一批格点的精确高度（NaN = 还没算过）。
# 为什么值与原路径逐位相同：地形顶点与预筛栅格落在同一套 1 m 格点上，两处都是
# ground_h 的 float32 截断（Vector3.y / PackedFloat32Array 同为 float32），截断前的
# double 相同 ⇒ 得到的 float32 相同。区块卸载时随 _free_chunk 一起丢弃。
const GC_NODE_SIDE := 61              # CHUNK/STEP + 1，与 _build_chunk_terrain 的 np 同源
var _gc_nodes := {}
var _gc_node_on := not ("--no-gc-node" in OS.get_cmdline_user_args())

## 岸线距离场（2026-11-21 四轮）：shader 不再按「绝对高度」全图铺岸带，
## 改为「到水线的水平距离」衰减。每个区块烘一张 2 m 栅格（外扩 10 m），
## 距离写进地形顶点色 alpha（0 = 贴水，1 = 离水 ≥10 m），shader 直接读 COLOR.a。
## CPU 端的草/苔石/芦苇门禁查同一张表，避免「shader 绿了、门禁还按高度判」。
const SHORE_FADE_M := 10.0
const SHORE_GRID_M := 2.0
const SHORE_GRID_PAD := 10.0
var _shore_dist_cache := {}

func _diag_begin(kind: String, c: Vector2i) -> Dictionary:
	return {"k": kind, "cx": c.x, "cz": c.y, "gh": _diag_gh, "ghe": _diag_gh_exact,
		"site": _diag_site, "place": _diag_place, "cp": _diag_cp,
		"cells": _region_cells, "spawn": _diag_spawn, "t": Time.get_ticks_usec()}

func _diag_end(d0: Dictionary) -> void:
	_diag_rows.append({
		"k": d0["k"], "cx": d0["cx"], "cz": d0["cz"],
		"gh": _diag_gh - int(d0["gh"]), "ghe": _diag_gh_exact - int(d0["ghe"]),
		"site": _diag_site - int(d0["site"]),
		"place": _diag_place - int(d0["place"]), "cp": _diag_cp - int(d0["cp"]),
		"cells": _region_cells - int(d0["cells"]),
		"spawn": _diag_spawn - int(d0["spawn"]),
		"wall_ms": float(Time.get_ticks_usec() - int(d0["t"])) / 1000.0,
	})

func _gc_prepare(c: Vector2i) -> void:
	if not _gc_enabled:
		return
	# 栅格坐标系必须与 _chunk_rect 同源（出生点 CHUNK_ORIGIN 为网格中心），
	# 不能按世界原点算 c * CHUNK：两者差 2047 m，会让所有查询落在栅格外、
	# 缓存命中率恒为 0（2026-11-09 修复）。
	var cr := _chunk_rect(c)
	var ox := cr.position.x - GC_HALO
	var oz := cr.position.y - GC_HALO
	if _gc_cols > 0 and _gc_ox == ox and _gc_oz == oz:
		_gc_on = true
		return
	var cols := int(roundf((CHUNK + 2.0 * GC_HALO) / GC_STEP)) + 1
	var g := PackedFloat32Array()
	g.resize(cols * cols)
	_gc_on = false                     # 建表必须走精确路径，否则自己喂自己
	var t0 := Time.get_ticks_usec()
	var t_grid := 0                    # 纯栅格 ground_h 求值（不含让帧）
	var t_yield := 0                   # 建表内部让帧
	# 建表按行让帧（2026-11-09）：103×103 = 10,609 次精确 ground_h（38 m halo 时代是 18,769），
	# 同步建会重新造出一个数百毫秒的区块帧尖峰，与「让帧下沉」的目标相悖。
	# 开局整图（_in_async）与流式建块（_chunk_async）两种情形都切。
	# 中途 _gc_on 恒为 false，让出的帧里其它系统仍走精确路径，格点值不受影响。
	var slice := t0
	var xl := CHUNK_ORIGIN.x - CHUNK * 0.5
	var zl := CHUNK_ORIGIN.y - CHUNK * 0.5
	for j in cols:
		var z := oz + float(j) * GC_STEP
		var row0 := Time.get_ticks_usec()
		# 1 m 节点缓存命中时直接拷行段；未命中（含整个邻块还没建）才调 ground_h。
		# 段长 = min(本行剩余, 该区块 x 方向剩余)，逐段只做一次字典查询。
		var czc := floori((z - zl) / CHUNK)
		var lz := int(round(z - (zl + float(czc) * CHUNK)))
		var i := 0
		while i < cols:
			var x := ox + float(i) * GC_STEP
			var cxc := floori((x - xl) / CHUNK)
			var lx := int(round(x - (xl + float(cxc) * CHUNK)))
			var nb := mini(cols - i, GC_NODE_SIDE - lx)
			var base := j * cols + i
			var arr: PackedFloat32Array = _gc_nodes.get(Vector2i(cxc, czc), PackedFloat32Array())
			if arr.is_empty():
				for k in range(nb):
					g[base + k] = ground_h(x + float(k) * GC_STEP, z)
			else:
				var idx := lz * GC_NODE_SIDE + lx
				for k in range(nb):
					g[base + k] = arr[idx + k]
			i += nb
		if _pf_on:
			t_grid += Time.get_ticks_usec() - row0
		if (_in_async or _chunk_async) and (Time.get_ticks_usec() - slice) >= _chunk_slice_us:
			slice = Time.get_ticks_usec()
			var y0 := slice
			await get_tree().process_frame
			if _pf_on:
				t_yield += Time.get_ticks_usec() - y0
			if not is_inside_tree():
				return
	_gc_build_ms += float(Time.get_ticks_usec() - t0) / 1000.0
	_gc_builds += 1
	if _pf_on:
		_pf_sub["gcg"] = int(_pf_sub["gcg"]) + t_grid
		_pf_sub["gcy"] = int(_pf_sub["gcy"]) + t_yield
		_pf_sub["gcn"] = int(_pf_sub["gcn"]) + 1
	_gc_g = g
	_gc_cols = cols
	_gc_step = GC_STEP
	_gc_ox = ox
	_gc_oz = oz
	_gc_on = true

func _gc_pause() -> void:
	_gc_on = false

func _gc_resume() -> void:
	if _gc_enabled and _gc_cols > 0:
		_gc_on = true

func _gc_release() -> void:
	_gc_on = false

## 四角节点的最小高度（NaN = 该点落在栅格覆盖之外）。
## 用最小值而不是双线性插值：预筛要的是「这里最高也就是这么高」的下界，
## 插值只是估中值，会让预筛在节点之间偏乐观。
func _gc_min_node(x: float, z: float) -> float:
	var gx := (x - _gc_ox) / _gc_step
	var gz := (z - _gc_oz) / _gc_step
	if gx < 0.0 or gz < 0.0 or gx >= float(_gc_cols - 1) or gz >= float(_gc_cols - 1):
		return NAN
	var k := int(gz) * _gc_cols + int(gx)
	return minf(minf(_gc_g[k], _gc_g[k + 1]), minf(_gc_g[k + _gc_cols], _gc_g[k + _gc_cols + 1]))

## 预筛：半径 r 的 8 方向采样点是否「明显都不在水里」。
## 缓存命中的前提是每个点都 >= 判水线 + GC_MARGIN；否则返回 false 走精确循环。
func _gc_ring_at_dry(x: float, z: float, r: float) -> bool:
	if _pf_on:
		_pf_sub["grq"] = int(_pf_sub["grq"]) + 1
	var thr := WATER_Y + 0.15 + GC_MARGIN
	for i in range(8):
		var a := TAU * float(i) / 8.0
		var hv := _gc_min_node(x + cos(a) * r, z + sin(a) * r)
		if is_nan(hv) or hv < thr:
			return false
	if _pf_on:
		_pf_sub["grh"] = int(_pf_sub["grh"]) + 1
	return true

## 预筛：_near_water(x,z,dmin,dmax) 的采样图案（0.8 m 步进 × 8 方向）是否明显全干。
## 与 _near_water 的取点逐点对齐，所以命中时返回 false 与精确循环的 false 同义。
func _gc_near_dry(x: float, z: float, dmin: float, dmax: float) -> bool:
	if _pf_on:
		_pf_sub["gnq"] = int(_pf_sub["gnq"]) + 1
	var thr := WATER_Y + 0.15 + GC_MARGIN
	var d := dmin
	while d <= dmax:
		for i in range(8):
			var a := TAU * float(i) / 8.0
			var hv := _gc_min_node(x + cos(a) * d, z + sin(a) * d)
			if is_nan(hv) or hv < thr:
				return false
		d += 0.8
	if _pf_on:
		_pf_sub["gnh"] = int(_pf_sub["gnh"]) + 1
	return true

var rng := RandomNumberGenerator.new()
var seed_value := SEED          # --seed=N 可覆盖；同步用于 6 个噪声实例与地表噪声贴图
var _missing := {}              # 加载失败的资源名 次数（缺资源不再静默
# 文明遗迹：_civ_cache 存「格子 → 判定结果」，_civ_done 存「这处已经生成过」。
# 两者都必须随区块卸载清理：巨构节点挂在区块容器下，区块没了它也跟着 free，
# 若 _civ_done 不清，玩家走回来会看见一片空地。
var _civ_cache := {}
var _civ_done := {}
var _civ_cache_seed := -1
var _civ_guaranteed := Vector2i.ZERO
var _civ_guaranteed_seed := -1
var _last_mark := 0
var _n_big: FastNoiseLite
var _n_detail: FastNoiseLite
var _n_lake: FastNoiseLite
var _n_grove: FastNoiseLite      # 林团/空地遮罩（仍用于树高分层，不再决定树种）
var _forest_cache := {}          # 林区格 → 优势种下标（520 m 一次性求值）
var _forest_cache_seed := -1
var _forest_dens := {}           # 林区格 → 密度分档系数
var _forest_anchor_cache := {}   # 林区格 → 抖动锚点（2026-11-23：每次 9 锚点查询都要 hash，缓存掉）
var _forest_anchor_seed := -1
var _forest_dens_seed := -1
var _n_rock: FastNoiseLite       # 岩带聚簇遮罩
var _n_mreg: FastNoiseLite       # 微起伏「粗糙区」遮罩（60 m 波长）
var _n_m25: FastNoiseLite        # 微起伏 25 m 层
var _n_m11: FastNoiseLite        # 微起伏 11 m 层
var _n_m8: FastNoiseLite         # 微起伏 8 m 层
# 大地貌（2026-11-06）：山系 / 盆地（含湖）/ 沙漠
var _n_macro: FastNoiseLite      # ~900 m 尺度：山系分布
var _n_basin: FastNoiseLite      # ~1 km 尺度：盆地分布
var _n_ridge: FastNoiseLite      # ~200 m 尺度：山脊（ridged）
var _n_dune: FastNoiseLite       # ~830 m 尺度：沙漠分布
var _n_dune2: FastNoiseLite      # ~18 m 尺度：风成沙纹
var _n_canyon: FastNoiseLite     # ~770 m 尺度：峡谷谷线（零等值线）
var _n_hydro: FastNoiseLite      # ~1.1 km 尺度：水系（侵蚀沟谷线）
var _n_mod: FastNoiseLite        # ~1.5 km 尺度：参数域调制（次级山系/峡谷的强弱疏密）
var _scenes := {}
## 只读访问器（步骤 3）：玩法层（采集物换件）需要按资源键取件，
## 但不该直接摸生成器的私有表。缺失返回 null，由调用方决定报错还是兜底。
func scene_for(res: String) -> PackedScene:
	return _scenes.get(res) as PackedScene

var _tree_pts: Array[Vector3] = []
var _rock_pts: Array[Vector3] = []
var _mine_zones: Array[Dictionary] = []   # 解析矿区：只在这些圆内撒岩石/矿石
var _house_fp: Array = []      # 已放房屋足迹 [Vector2 中心, float 半径]，用于互不重叠推
var _meadow_pts: Array[Vector3] = []
var _shrub_pts: Array[Vector3] = []
# 小型物资/采集物占用点：让出生点物资、可拾取物、纤维/黏土、林下采集物互不叠放，
# 也不会长在灌木/树/石头里（判据见 _spot_ok）
var _item_pts: Array[Vector3] = []
# 菌类占用点：蘑菇要比灌木更疏（1.6 m），且彼此之间至少 1.0 m，
# 避免 fairy_ring/cluster 扎堆叠进同一丛灌木里
var _fungus_pts: Array[Vector3] = []
# 地面配色方案索引（GROUND_PALETTES）：0=A 现有黄绿草甸 … 4=E 明快插画
# 默认取 3（D 灰绿高对比）：5 套同机位截图（d:\游戏\_shots\palette_0..4.png）里，
# 它的草甸/泥滩/林下三档明度差最大，泥带与草地不糊成一片，也没有 A 的黄绿发脏、
# E 的高饱和荧光感；春季实拍层次最清楚。
var _palette_idx := 5
var _counts := {}
## B1：出生营地篝火只放一次。
## 这个函数在区块异步路径与同步路径里都会被调（见 _phase_region_content 的调用点），
## 没有守卫就会按区块数重复刷篝火，玩家原地看到一堆重叠的火堆。
var _campfire_placed := false
# ---- 空间哈希：替_can_place 的线性扫描（O(n²) 邻域常数查询-----------
# cell 固定 PLACE_CELL：邻域半径按 ceil(min_d / PLACE_CELL) 展开，故任意 min_d
# 都能覆盖全部可能命中的点，结果与线性扫描逐点一致（判据仍是精确 min_d²）
const PLACE_CELL := 4.0
# 分块 MultiMesh：按空间网格切块，每块一MultiMeshInstance3D 并用贴紧该块# custom_aabb 参与视锥剔除（整图一MultiMesh AABB 覆盖全地剔除失效）
const MM_CHUNK := 16.0
# 桶内实例数下限：不足则退回逐实MeshInstance3D（小MultiMesh 不划算且剔除更粗
const MM_MIN := 4
# MultiMesh 批量通道*出厂默认**。默认关闭是实测结论，不是保守估计：
# 本工121 GLB 全是「多 surface + 顶点色」模型，合并后每MultiMesh 仍要# 材质/surface 各发一draw，实draw_calls 只从 3883 36047%），却因为整# AABB 参与剔除、屏外实例照GPU，fps 71.7 59.018%）。反序对照（同温
# 72°C / 1942MHz）复现，排除热漂移。故冻结版默认走与改前逐实例等价的路径# true（或 WORLD_BATCH=<类别白名）即可启用做对照，两条路dump IDENTICAL
const BATCH_DEFAULT := true  # 草地/地毯/灌木/枯木/水生MultiMesh（draw call 主来源）
# 分帧生成：每帧最多占用多少微秒后让出主线程（1.4s 的一次性阻塞拆开
const ASYNC_BUDGET_MS := 8.0
# 四张点表各一个稳定身份的网格（见 _register_store；Array 不能作字典键
var _tree_store: GridStore
var _rock_store: GridStore
var _rock_max_r := 0.0
var _meadow_store: GridStore
var _shrub_store: GridStore
var _item_store: GridStore
var _fungus_store: GridStore
# ---- 可批量（无碰撞体）类别的 MultiMesh 收集缓冲 -------------------------------
# _spawn_model collide 参数一一对应：这res 前缀一collide=false# StaticBody，故可合并到单个 MultiMeshInstance3D；有碰撞体的类别绝不入此表
const BATCH_KINDS := ["grass", "carpet", "shrubs", "ferns", "deadwood", "water", "tiles", "patch", "ruins", "card"]

# 采集物玩法脚本（F1）：harvest/* 实例挂它当子节点。
# 用 preload 而不是 load：脚本写坏了要在**生成前**就报出来，而不是世界生成完
# 七百个采集点全是死的、日志一行不响。
const HARVESTABLE := preload("res://scripts/play/harvestable.gd")

# 篝火玩法脚本（F2）：props/campfire 实例挂它当子节点。
# 与 HARVESTABLE 同理用 preload——篝火写坏会让「天黑没法过夜」整条玩法静默失效。
const CAMPFIRE := preload("res://scripts/play/campfire.gd")

# 地面物资堆（F2）：items/* 实例挂它当子节点，让木头真的能捡。
# 没有它的时候，篝火要 1 木头而全图木头产量为 0 —— 「天黑点火」这条线断在第一块木头上。
const ITEM_PICKUP := preload("res://scripts/play/item_pickup.gd")

# 生物（F4）：deer / boar / wolf。同样是 preload——生物写坏会让整片世界「空无一物」，
# 而玩家只会觉得「这游戏没做完」，不会觉得是脚本挂了。
const CREATURE := preload("res://scripts/ai/creature.gd")

# 程序化微纹理（2026-11-05）：纯顶点色的低模近看太平，给静态材质叠一层三平面
# 灰度噪声；开启/强度由 --no-detail-tex / --detail-tex=N 控制（见 detail_tex.gd）。
const DETAIL_TEX := preload("res://scripts/detail_tex.gd")

## 云影 GLSL（2026-12-05 用户批准方案第 1 条）：地面 / 草 / 树三份 shader 共用。
## 三处必须逐字同步（地面 shader 里另有一份内联副本），否则云影会在物体交界处断开。
## 主波长 58 m + 次波长 27 m，域扭曲让边缘不规则；sin 组合，不用噪声纹理。
## 乘在 albedo 上而不是 light()：视觉等价，且所有材质都能直接共用。
const CLOUD_SHADOW_GLSL := """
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
"""

# 野生生物密度：按地形属性给（湿地/低地多野猪，高地/裸岩多狼，其余鹿）。
const CREATURE_CELL := 15.0      # 候选格边长（米）
const CREATURE_MAX := 26         # 全图硬上限：生物有物理与状态机，无上限会拖帧
## 补生：不重开世界也要维持生态密度。只在玩家周围**已加载的区块**里补，
## 避免在还没建碰撞体的区块生成后直接掉进虚空。
const CREATURE_QUOTA := {"wolf": 4, "boar": 8, "deer": 14}
## 补生检查间隔（秒）。12 s 是「走一段路就能遇到新脚印」与「不刷怪刷到脸上」的折中。
const CREATURE_REPLENISH_INTERVAL := 12.0
## 每次检查最多补几只：一只只补，避免玩家回到空地时突然冒出一群。
const CREATURE_REPLENISH_BATCH := 2
## 补生点与玩家的距离（米）。下限 64 保证不刷在镜头里，上限 140 仍在已加载的 5×5 区块内。
const CREATURE_RESPAWN_MIN_DIST := 64.0
const CREATURE_RESPAWN_MAX_DIST := 140.0
## 树：砍倒后保留节点、隐藏并关碰撞，到点原地长回来。
## 120 s 比浆果的 30 s 慢得多——木头是建造主资源，不能砍一棵走两步就长回来。
const TREE_REGROW_TIME := 120.0

## 补生用的独立随机流：不碰主 rng，保证同一局的主生成结果不受补生次数影响。
var _creature_rng := RandomNumberGenerator.new()
var _creature_root: Node3D = null
var _creature_seq := 0
var _creature_replenish_t := 0.0
## 已砍倒、等待长回来的树：[{node, t, bodies:[{node, layer}]}]
var _fell_trees: Array = []

# ---- 块面资产库（quad set）：26 GLB，全1 prim / 1 材质 / 逐面顶点----------
# 换库只改「文件名 旧资源键」这一层：下游 90 余处 `res.begins_with("trees/")`# `_spawn_model("rocks/" + key, ...)` 这类字符串判定一个都不用动
const QUAD_DIR := "res://assets/quad"
# 旧资源键<类别>/<名字>，生态表里挑出来的）w2 库文件名（不.glb）# 同一文件可被多个键复用：w2 库只5 种树 / 3 种石，一个文件要顶多个生态树种，
# world_gen 的逐实例缩放（_tree_scale）与 yaw 拉开差异
const QUAD_ALIAS := {
	# 树（5 个文件顶 11 个旧树种
	"trees/oak": "qt_tree_broad",
	# verdant 用 qt_tree_broad：qt_tree_broad_v3 是早期低模试验件，树干被简化成
	# 一根无分叉的方柱、叶卡片与树干脱开（仰视时整片叶子浮在天上），不要启用。
	"trees/verdant": "qt_tree_broad",
	"trees/amethyst": "qt_tree_broad",
	"trees/conifer": "qt_tree_conifer",
	# 2026-11-22 雪松去平台层：旧 qt_tree_snowpine 是 3~4 层带间隙的平盘枝，
	# 近看就是一摞绿色平台。改挂连续针叶 qt_tree_conifer，保留雪原专属叶色适应
	# （_snow_adapt_for 仍按资源键 trees/snowpine 生效），不再加载旧独立件。
	"trees/snowpine": "qt_tree_conifer",
	"trees/dead": "qt_tree_snag",
	"trees/blossom": "qt_tree_broad",
	"trees/cherry": "qt_tree_broad",
	"trees/birch": "qt_tree_birch",
	"trees/palm": "qt_tree_palm",
	"trees/glowmoon": "qt_tree_giant",
	# 岩石个文件顶 18 个旧石种 + 遗迹件）
	"rocks/boulder": "qt_rock_a",
	# 2026-11-21 石族 v2：mossy 原来也借 qt_rock_a（2.5 m 大块），
	# 低地 38% 的权重让森林里全是“大平顶石墩”。改低楔 c（1.38 m），
	# 既保留苔石的存在感，又不再遮树、也不再读成树桩。
	"rocks/mossy": "qt_rock_c",
	"rocks/wall": "qt_rock_a",
	"rocks/cliff": "qt_rock_a",
	"rocks/pebble": "qt_rock_b",
	"rocks/cobble": "qt_rock_b",
	# 2026-11-21 石族 v2：shale/rubble 原来都借 qt_rock_b（圆钝主瓣），
	# 在雪盖下会被读成白馒头。两者统一改低楔 c；block（平顶岩台 e）只留低地，
	# 避免高处再出现宽顶白圆包。
	"rocks/rubble": "qt_rock_c",
	"rocks/shale": "qt_rock_c",
	"rocks/gravel": "qt_rock_b",
	"rocks/ruin_base": "qt_rock_b",
	"rocks/stone_circle": "qt_rock_b",
	"rocks/broken_arch": "qt_rock_b",
	"rocks/broken_obelisk": "qt_rock_b",
	"rocks/crystal": "qt_rock_c",
	"rocks/ore": "qt_rock_c",
	# 2026-11-21 石族 v2：新增两种纯岩型 + 两种矿石。
	# crag 是高处/雪线的高瘦角砾，block 是林缘/草坡的平顶角砾；
	# 矿石单独成键，只由 _place_ores 分布，不混进普通石表。
	"rocks/crag": "qt_rock_d",
	"rocks/block": "qt_rock_e",
	"rocks/iron_ore": "qt_iron_ore",
	"rocks/coal_ore": "qt_coal_ore",
	# v18 山体三件（2026-11-06）：板岩 / 碎石坡 / 残雪，全无碰撞
	"rocks/cliff_slab": "qt_cliff_slab",
	"rocks/scree_pile": "qt_scree_pile",
	"rocks/snow_patch": "qt_snow_patch",
	# 遗迹构件 GLB（qt_pillar / qt_obelisk / qt_arch / qt_ruin_floor）已从
	# assets/quad 删除；对应别名与 tint 一并清掉，避免场景索引再去找缺文件。
	# 房屋建模已于 2026-11-27 整体移除：qt_hut_cottage / qt_hut_long / qt_shed 三个
	# GLB 从 assets/quad 删除，对应别名与 PIVOT_OFFSET 一并清掉（原件在
	# _backup_removed_houses_20261127\）。荒野路线本来就不生成房屋，这里不留悬空键。
	"props/totem": "qt_totem",
	# 道具（2026-11-06 清理：房屋/寨墙/木桥/木梯/陶罐等无人荒野路线未启用件已删除）
	"props/campfire": "qt_fire",
	"props/grill": "qt_fire",
	# v18 菌群：先留键（_place_cell 没有纯装饰道具通道，暂不散布）
	"props/mushroom_cluster": "qt_mushroom_cluster",
	# 地被（草/花毯/灌木/枯木/水生
	"grass/lush": "qt_grass",
	"grass/dry": "qt_grass_dry",
	"grass/high": "qt_grass_dry",
	# 雪原短草单独一键：和雪下可采枯草拆开，避免同一个 grass/high 既走 node
	# 材质、又走批量 INSTANCE_CUSTOM，最后一半黑一半稻草色。
	"grass/frost": "qt_grass_dry",
	"grass/meadow_lush": "qt_grass_tall",
	"grass/meadow_dry": "qt_grass_tall",
	"grass/meadow_high": "qt_grass_tall",
	# 2026-12-02 远景草（LOD1）：44 tri/株，只由 _build_chunk_grass_far 与
	# 近景批次的远景替身使用；近景 148 tri/株在 GRASS_LOD_NEAR 内独占。
	"grass/lod": "qt_grass_lod",
	# 2026-12-02 连续草毯地砖（2.2×2.2 m / 368 tri）：近景基底，全球 1.55 m 网格
	# 铺装、砖间重叠 0.65 m；不参与 GRASS_LOD_NEAR 的远景替换（见 _grass_lod_key）。
	"grass/lawn": "qt_lawn",
	"carpet/leaves_broad": "qt_fern",
	"carpet/petals_cherry": "qt_fern",
	"carpet/needles_conifer": "qt_fern",
	"carpet/moss_wet": "qt_fern",
	"ferns/fern": "qt_fern",
	# v18：28 m 以上高蕨（纯装饰，无采集）
	"ferns/fern_tall": "qt_fern_tall",
	# 2026-11-21：qt_shrub 是「三瓣圆钝苔石」造型，不是灌木；在草地上会被读成
	# 顶上长绿苔的石头。普通灌丛改用针叶矮灌的直立轮廓（矮桧/杜松读法）。
	"shrubs/shrub": "qt_shrub_conifer",
	# v18：42 m 以上灌木换成针叶矮灌
	"shrubs/shrub_conifer": "qt_shrub_conifer",
	"deadwood/stump": "qt_deadwood",
	"deadwood/log": "qt_deadwood",
	"deadwood/log_mossy": "qt_deadwood",
	"deadwood/broken_log": "qt_deadwood",
	"deadwood/branch_pile": "qt_deadwood",
	"patch/dirt": "qt_patch_dirt",
	"patch/moss": "qt_patch_moss",
	"patch/gravel": "qt_patch_gravel",
	# 脚下微地形小件（2026-12-05）：地面纯平涂后由几何提供脚下细节
	"patch/hummock": "qt_hummock",
	"patch/pit": "qt_pit",
	"patch/soil": "qt_soil_patch",
	"patch/pebbles": "qt_pebbles",
	"deadwood/snag": "qt_tree_snag",
	# 2026-11-21：qt_reeds_green 的茎基色是 0.02/0.06/0.04（近黑），在暗水面上
	# 读成一根根黑刺。湖畔绿苇改用干苇的暖秆+深叶，远看仍是苇丛，不再是黑针。
	"water/reeds_green": "qt_reeds_dry",
	"water/reeds_dry": "qt_reeds_dry",
	"water/lily_glow": "qt_lily_pad",
	"water/lily_blossom": "qt_lily_flower",
	"water/duckweed": "qt_lily_pad",
	# 群落专项植被（BIOME_VEG §3）：旱原仙人掌，2026-11-20 自建（tools_scratch/make_cactus.py）。
	# 资产库里原本没有仙人掌——旱原此前只有沙、石、枯草，缺一个"看不见地形也知道到哪了"的界标。
	"desert/cactus": "qt_cactus",
	# 采集/ 新手物资 / NPC 占位
	# 采集物两态（2026-11-04 步骤 5）：full 与 depleted 各自映射专用件，
	# 于是 _state_res_pair() 解析出两份不同的 mesh，harvestable 走「换件」通道
	# 直接换 MeshInstance3D.mesh（等比 0.45 只作无专用件时的兜底）。
	# 两态同 footprint、剪影差异集中在顶部 30%，符合需求 §2.3 C3。
	"harvest/shroom_full": "qt_harvest_shroom_full",
	"harvest/shroom_depleted": "qt_harvest_shroom_depleted",
	"harvest/berry_full": "qt_harvest_berry_full",
	"harvest/berry_depleted": "qt_harvest_berry_depleted",
	# 2026-11-04 删除 6 个假承诺键（torch/rope/pumpkin/carrot/bread/meat）。
	# 它们此前全指 qt_pot，世界里永远刷不出对应实体：torch 指 qt_ladder（2.156 m 梯子），
	# rope 无世界来源（tools.gd:42 的 rope 是玩家用 fiber 合成的工具，不是地上捡的），
	# pumpkin/carrot 无农田系统，bread 无烘焙，meat 由 creature.gd:500 直接进背包。
	# 保留 4 个有真实来源的键（wood/flint/berries/mushroom），步骤 4 已换成
	# qt_item_* 专用件（单件 ≤40 tri）。删键只影响世界生成，
	# 不影响背包/合成/中文名表。
	"items/wood": "qt_item_log",
	"items/flint": "qt_item_flint",
	"items/fiber": "qt_item_fiber",
	"items/berries": "qt_item_berry",
	"items/mushroom": "qt_item_mushroom",
	# v22 最小闭环补件：陶罐（黏土出口，暂由合成产出，世界里不撒）
	"items/pot": "qt_clay_pot",
	# v22：纤维改为真正的两态采集源（原来借草丛，采空后整丛消失）
	"harvest/fiber_full": "qt_harvest_fiber_full",
	"harvest/fiber_depleted": "qt_harvest_fiber_depleted",
	# v22：黏土坑独立建模（原来借 patch/dirt，视觉上只是块泥地）
	"clay/pit": "qt_clay_pit",
	# 2026-11-06：三只野生生物改用专用方块模型（原来全指 qt_totem 图腾）。
	# creature.gd 走 GLB 外形通道：加载后按「位置焊接 + 三角形连通」把网格拆成
	# 4 条腿 + 其余，腿挂到髋部枢轴才能继续做对角小跑摆动。
	"chars/deer": "qt_char_deer",
	"chars/boar": "qt_char_boar",
	"chars/wolf": "qt_char_wolf",
	# 玩家不再走 GLB 资源通道：2026-12-01 只保留 simple 素体，chars/player 别名已移除
	# 瀑布（2026-11-06 清理：台缘砌石/陶罐等未启用件已删除）
	"props/fall": "qt_fall",
}
# 文件该文件要注册的全部资源键（_build_quad_index 生成
var _quad_keys_by_file: Dictionary = {}
var _unmapped: Array[String] = []
var _b_batch := true            # false _spawn_model 退回逐实例（诊断/对照用）
var _b_enabled := BATCH_DEFAULT    # 是否启用 MultiMesh 批量通道-no-batch / WORLD_BATCH 可覆盖）
var _b_only: Array[String] = [] # 非空时只批量这些类别-batch-only=a,b
var mm_chunk := MM_CHUNK         # 分块尺寸，可--mmchunk= 覆盖（诊断）
var mm_min := MM_MIN             # 桶内实例数下限，可被 --batch-min= 覆盖（诊断）
var _b_mi_gi := false           # 诊断：用 MeshInstance3D+multimesh 代替 MultiMeshInstance3D
var _b_no_mmi_name := false     # 诊断：不给批量节点命
var _b_no_vcolfix := false      # 诊断：跳_fix_vcol_materials（验证材质实例化开销
var _no_detail_tex := false     # 诊断：--no-detail-tex 关掉微纹理（拍做旧对照图）
var _ground_pat_tex: Texture2D  # 手排花纹遮罩（32 m/张）
var _ground_flat_tex: Texture2D  # 手排平涂色图（32 m/张，直接当 albedo）
var _flat_ground_style := 1     # 1 = 平涂走手排色图（无 6 m 块色）；0 = 旧块色平涂
# 诊断：--no-patches 关掉地表贴片（patch/*）这一层，用来判定「地面拼接格」是否来自贴片。
# 只影响观感层，不改地形高度、不改散布判定，也不动 RNG 之外的任何内容。
var _no_patches := false
# 诊断：--no-ground-noise 把地形 shader 的三层世界坐标噪声幅度清零（保留光照与顶点色），
# 用来把「shader 噪声」与「顶点色/光照」分开。
var _no_ground_noise := false
# 诊断/对比：地面细节贴图三档（2026-11-09）
#   0 = 旧行为：不开贴图，1.75 m / 0.45 m 两层噪声保持（回退总开关，别删）
#   1 = 开贴图，两层噪声保持
#   2 = 开贴图，两层噪声撤掉（detail_mul=0）——已实测撤掉不露格子，生产默认
# 2026-12-05 用户口径「地面不做纹理」：mode 2（两层噪声撤掉）+ 贴图幅度归零
# + 色板吸附归零 → 地面纯平涂，丰富性交给几何（小泥团/洼地）。
# 回退：--ground-detail=1 --ground-amp=0.85 --palette-snap=0.45
var _ground_detail_mode := 2
# 细节贴图的平铺米数 / 相对幅度 / 法线强度三组参数已从 shader 摘除，字段不再保留。
# 接触阴影（2026-11-10 A 项）：散布物体脚下压一块贴地软阴影片。
# 独立开关 --contact-shadow=0/1，默认开；关掉即一键回退（不再新建任何阴影片节点）。
var _contact_shadow := true
# 树冠 LOD 开关：默认开；--no-tree-lod / --no-birch-lod（旧别名）用于同资产 A/B 和回退。
# 关掉后所有 GT_Far 隐藏、GT_Near 不设 visibility_range，等同拆分前单节点全叶卡。
var _tree_lod := not ("--no-tree-lod" in OS.get_cmdline_user_args()) \
		and not ("--no-birch-lod" in OS.get_cmdline_user_args())
# 诊断/回退开关：WORLD_OLD_LOD_GAP=1 恢复 2026-12-06 之前的 LOD 接管点
#（远景从 near_end 才出现，近景 dither 淡出带里没有远景兜底 → 远树抖动）。
var _old_lod_gap := OS.get_environment("WORLD_OLD_LOD_GAP") == "1"
# 接触暗接强度乘子（2026-11-12）：1.0 = 现状（base_opacity 0.42 原样）；
# 只乘在接触阴影片的 ALPHA 上，不动半径/偏移/日光合成。--contact-strength=0~2.5。
var _contact_shadow_strength := 1.0
var _contact_shadow_mat: ShaderMaterial = null
## 大石专用接触阴影材质（2026-11-21）：同一张圆盘，透明度/强度单独加，避免把树影一起压黑。
var _rock_shadow_mat: ShaderMaterial = null
# 2026-12-09：投影只认「大光变」。sun_alpha / 影子长度按死区缓存，
# 微小亮度漂移不再逐帧改影子浓淡（alpha 步长 0.015 ≈ 1.5%，低于一档）。
var _shadow_alpha := -1.0
var _shadow_stretch := -1.0
var _shadow_nodes: Array = []
var _shadow_disc_mesh: ArrayMesh = null
var _shadow_instances := 0
var _shadow_pending := {}   # 逐实例路径（树/石）待合的贴地变换，按类别攒到 _flush_batches
# 地表四层（2026-11-10 C 项）：泥地 / 苔藓 / 小坑洼+压痕 / 草皮块。
# 共用一张 40~60 m 低频遮罩派生出的 4 个权重，颜色与凹凸都只在该权重内生效。
# 不新增任何贴图；逐顶点辅助场（湿/树冠/石根）写在 UV / UV2 里。
# 独立开关 --ground-layers=0/1（默认开）与 --ground-layer-bits=N（按位单选，出图用）。
# 原第 5 层「落叶」已于 2026-11-10 退役（读成「土偏暖」而不是叶子），bit 2 空出不用。
var _ground_layers := false
var _ground_layer_bits := 0          # 1 泥地 (2 落叶，已退役) 4 苔藓 8 压痕 16 草皮块
# 三层（坑洼/压痕、草皮块、苔藓）的强度倍率（2026-11-10 E 项）：1.0 = 收一档后的默认。
# --ground-gain=1.59 一键退回上一轮的强纹理观感（三层等比，旧值 = 现系数 × 1.594）；泥地不参与（始终是 62%）。
var _ground_gain := 1.0
# 手绘颗粒那整套（6 档贴图 + amp/tile/break/bias/fade 五参数 + keep-old）已从 shader 摘除，
# 下面的档位值只作历史记录，不再影响任何一个像素。入口 set_ground_paint 也是空壳。
var _ground_paint := 6
# 反照率阶段色阶量化（2026-11-10 H 项）：0 = 关（生产默认）；4/6/8 = 明度档数。
# 只压明度的连续过渡、保色相/饱和度，且在 ALBEDO 输出前完成——光照不会把台阶糊回去。
# 运行期切档：w.set_ground_quant(n)（0 即回到现状，逐像素一致）。
var _ground_quant := 0
# 量化窗口（sRGB 明度）。窗口越宽 → 台阶越少越平，越窄 → 台阶越密。
# 0.34~0.52 = 反照率直视实测带（near2 p2~p98 0.42~0.47 / close 0.37~0.47 / wide 0.36~0.50）。
var _quant_lo := 0.34
var _quant_hi := 0.52
# 反照率直视（校准量化窗口用；默认关，画面与生产一致）。
var _albedo_debug := false
# T-004 调试位掩码（1=sfa 2=sbf 4=gcf 8=farw），默认 0。
var _dbg_tex_fade := 0
# 分区纯色（2026-11-10 I 项）：0 = 关（生产默认）；1 = 开。
# 与 H 项的区别：H 是「对连续明度取整」（刀口之间仍是斜坡），这里是「划区 + 每区一个常量色」，
# 块内没有可插值的量，所以不存在「看起来还是渐变」的问题。
var _ground_zone := 1
var _zone_ink := 0
var _zone_cell := 5.0
var _zone_warp := 0.45
var _zone_id_debug := 0
# J 项（2026-11-10）：块分布 / 色板组合的实验开关。
#   zone_size  尺寸分层强度（0 = 均质，1 = 权重 0.60~1.70 的乘性加权 Voronoi）
#   zone_jit   格点抖动跨度（1.0 = 旧版均质格点；1.5 = 不规则多边形，不折叠）
#   zone_elong 各向异性长宽比（1 = 各向同性）
#   zone_sem   1 = 按地形语义绑色族（语义场见 _bake_zone_sem）
#   zone_pal_n 有效色数（6 / 8 / 10，色族构成见 ZONE_FAM_*）
var _zone_size := 0.0
var _zone_jit := 1.0
var _zone_elong := 1.0
var _zone_sem := 0
# 2026-11-11 第十轮：默认 10 色（8 绿 + 2 褐）。绿档收敛成窄的一组，块界靠缝草读，
# 不再用色差分界，所以「相邻同色避让」默认关（见 _zone_rect_avoid）。
var _zone_pal_n := 10
# 着色算法：0 = 旧版 8 邻先到先得（基线）；1 = ±2 格 24 邻冲突计数最少化。
# 宽抖动 / 加权后真实邻块会落到 ±2 格，旧版只看 8 邻会漏看，同色避让失效。
var _zone_cmode := 0

# K 项（2026-11-10）：对齐参考图的「田块拼贴」风格。全部为 0 = 生产/旧档行为不变。
#   zone_pnorm  0/2 = 欧氏度量（旧行为）；4~8 = p-范数，块界从等边多边形变成轴对齐直边。
#   zone_rad    块内径向明度幅度（0 = 纯色），块心略亮、块缘略暗。
#   zone_soil   1 = 启用第 4 色族（裸土），判据见 zone_family_of。
#   zone_pal_kind 1 = 用低饱和「田块」色板（ZONE_PALETTE_QUILT_*）。
var _zone_pnorm := 0.0
var _zone_rad := 0.06
var _zone_soil := 1
var _zone_pal_kind := 1
# v14（2026-11-18，用户：岩地读成一整块平棕色）：暖族（泥/土/沙）的暗阶往橄榄灰绿漂，
# 不再「更暖更饱和」。只改色板数值，零运行时开销；--pal-warmc=0 回退旧漂移。
var _pal_warmc := true
# K6/K7 项（2026-11-11）：直角递归拼块 + 坐标揉弯。
# 接缝着色已整支移除（用户要求：块界只由相邻块色差读出，不加暗带/亮带/阴影）。
# 2026-11-11 定稿：直角拼块 + 4 cm 世界格点量化 + 14° 刚体旋转，已转为生产默认。
var _zone_rect_on := 1
var _zone_rect_cell := 6.0
var _zone_rect_split2 := 0.90
var _zone_rect_warp := 0.0            # 定稿不带揉弯：块界是直线，锯齿只来自量化
# v13 块界曲线化（2026-11-18）：块键坐标域扭曲开关。shader zone_bnd_warp 同步上传。
# --bnd-warp=0 回到直边。
var _bnd_warp := true
# K8 台阶挖边：判块坐标量化步长（米）。0 = 关（回到纯直线块界）。
var _zone_rect_step := 0.04
var _zone_rect_step_px := 2.0
var _zone_rect_rot := 0.2443461       # 14°（弧度）：让块边与量化格错开，量化才咬得出锯齿
# 相邻同色避让（2026-11-11 第十轮，默认关）：原来 rect_pick 会为每块探 8 条边、
# 最多顺移 4 次躲开与邻块同色。色板收敛成窄绿后同色是常态，避让既无意义又费 ALU；
# 关掉后每条边少 8 次 rect_bid_at（每次含一次 hash + 最多 2 次切分判定）。
var _zone_rect_avoid := 0
# T-008 几何级纯色块（v5.7 方案 C3b）：1 = 族按大块定、档 = 块心纯函数场量化
# （k = k_lo + clamp(round(u·4),0,4)，无迭代、不看邻居、不看区块边界）。
# 0 = 旧行为（连续色场 + 噪声）。由 set_ground_flatcolor() 整组设置 §1 的终态开关表。
# 2026-11-27 起生产默认 0（连续色场）；--ground-flatcolor=1 回退到 6 m 平色块。
var _zone_flat_color := 0
# T-032（2026-11-17）地面纹理补充：平色块内再叠 9 个 32×32 模板（0.1875 m 格 / 6 m 超格）。
# D 混合铺装：26 m 疏密场控制成团，七成超格出软斑/簇、一成四只出碎点。
# 颜色 = 本块阶梯槽 − 3 / − 6（每族 9 档暗阶 + 13 档主阶，见 zone_pal[132]）。
# 生产默认 1；--patch=0 可整层关掉做 A/B。
# 2026-11-22 第 0 轮曾误关：平色块只剩单色底，读成纸片；回退平涂时必须保留花纹层。
var _patch_on := 1
var _patch_tbl_ready := false
# T-023 第二层：块级 k 疏密（1 = 开，production 默认 0；`--blockjit=1` 打开）。
var _block_jit_on := 0
# T-024（2026-11-15）多尺度噪声分色：1 = 地面块档位改由三尺度值噪声决定，
# 不再走「容器 + 超椭圆套层」；0 = 现有路径（逐位不变，默认）。
# 2026-11-16 结论：试验未采纳（中尺度插层也没把最大同色片压到 200 m 以内），
# 本开关降级为实验开关，默认仍为 0；地面分布改按地形规则表重做，等规则。
var _ground_noise := 0
# T-024 中尺度插层（2026-11-15）：在 190 与 70 m 之间再插一层，专破大同色片。
# 波长 0 = 不加（默认，逐位等于上一版）；权重按「整体归一」并入分母。
# 2026-11-16 起随噪声线一起停用，参数留在 0.0，不再调。
var _gn_mid_lam := 0.0
var _gn_mid_w := 0.0
# 归一方式：0 = 整体归一（分母 3.7 + w，默认）；1 = 保原比例（分母恒 3.7，中尺度净叠加）。
var _gn_mid_mode := 0
const GN_S4 := 104
# T-026（2026-11-16）地面曲率分色（规则见 .trae/documents/地面分色规则_曲率驱动.md v2）：
#   1 = 块档位改由「8 m 主窗 + 24 m 副窗曲率 + 高程调制」决定；0 = 现有路径（逐位不变，默认）。
# 数据源仍是 ground_h，但采样走文档 §8 的备选：语义场烘焙时顺手存一张 2 m 高度场
# （同一循环里本来就逐 texel 调过 ground_h，零额外调用），再在 2 m 场上去求曲率并做
# 5×5 箱式平滑。不在 _flat_solve 的 worker 里直接调 ground_h：那里有共享可写状态
# （_diag_gh 计数、_spot_cache 字典会 clear），从线程池并发写 Dictionary 有崩溃风险。
# 代价：curv 开时跳过语义场磁盘缓存（缓存里没有高度场），启动多付一次语义场烘焙。
var _ground_curv := 0
# T-027（2026-11-16）高程等高线分色：主档由海拔定，同高同色、色界即等高线；0 = 旧逻辑（默认）。
# 与 _ground_curv 同时开时以高程档为准（曲率降级为裸露面细节开关，保留不删）。
# 阈值按 ±400 m 实测分位定（probe_t027_elev_dist.gd，101×101 @4 m）：
#   h −3.7..140.2，p25 6.18 / p50 21.11 / p75 90.62 / p90 119.71；
#   20 m 台阶最大一档 0–20 m 占 37.98%（< 45%，不需要再切第六档）。
# p75=90.6 正好落在树线 84 / 雪线 92 之间，档界与植被线口径不冲突。
# 4 条界线 = 5 档（band = 越过的界线条数 0..4）；h_min 不是界线，别放进来。
const ELEV_CUT := [6.18, 21.11, 90.62, 119.71]
# 每族档界错开几米：避免相邻族在同一海拔把色界接成一条横贯的线。
# 幅度 ≤ 4 m，小于最窄档高差（21.11−6.18=14.93 m）的一半，不会打乱档序。
const ELEV_OFF := [-4.0, -2.0, 0.0, 2.0, 4.0, -3.0]
var _ground_elev := 0
# 仅探针用：让 _flat_solve 多回一份「真实块心（世界米）」，供 |Δk| 真块表统计。
# 生产路径为 false，_flat_solve 的返回值与现在完全相同。
var _flat_keep_centers := false
var _curv_ready := false
var _curv_h := PackedFloat32Array()      # 2 m/px 高度场（ground_h 真值）
var _curv_wet := PackedFloat32Array()    # 2 m/px 湿度场（语义场同一份 wet）
var _curv_sl := PackedFloat32Array()     # 2 m/px 坡度（°），f2/f4 的额外项用
var _curv_cf := PackedFloat32Array()     # 8 m 窗曲率，已 5×5（±4 m）平滑
var _curv_cc := PackedFloat32Array()     # 24 m 窗曲率，已 5×5 平滑
var _curv_htex: ImageTexture = null      # T-027：2 m 高度场纹理（远景兜底分档用）
# T-023 v8（2026-11-15）：容器坐标超椭圆芯。
#   1 = v8（每个 32 m 容器恰好 1 个芯，跨块连续，块级取整的阶梯圆）
#   0 = v7（1–2 个 6 边折线芯，保留可回退）
var _fc_mode := 1
var _fc_ratio1 := 0.70        # 中层面积 / 容器面积
var _fc_ratio2 := 0.30        # 深层面积 / 中层面积
var _fc_n := 3                # 超椭圆阶数 2/3/4（n=3：r=14.24 m，扰动上限 15.95 < 容器半宽 16.0）
var _fc_amp := 0.12           # 角向扰动幅度 A（0.10–0.15）
var _fc_k := 2                # 角向频率 k（2/3）
# 1 = 恢复 v7 的 32 m 格界守卫带：格界 1 块内不带层次（`--fc-guard=1`）。
# 用途：70% 面积的中层边缘会贴到容器边，与 L0 抖动（格界 0/1 翻档）+ 基准 k 的 1 档差
# 叠成 3 档 ⇒ 同族相邻硬违约。默认 0 = 保持"跨块连续"，是否开由用户定。
var _fc_guard := 0
# 层内基准 k 抖动档位（对照实验用，默认 1 = 现状）：
#   0 = 关（同一层内取该族 k_lo 固定档，层与层之间才分档）
#   2 = 只到格级（采样点量化到 _fc_jit_cell 米方格中心，6 m 格 ≈ 4 块同档）
# _fc_jit_cell 默认 6.0；--fc-jit-clamp=1 时把跨格线的 base k 档差钳到 ≤1。
var _fc_jit := 1
var _fc_jit_cell := 6.0
var _fc_jit_clamp := 0
# --fc-jit-mode=2：格间平滑（块心对四邻 6 m 格心做双线性插值后再量化）。
# 与 --fc-jit 并存：只改本开关，默认 0（关，行为与 --fc-jit=1 逐块完全一致）。
var _fc_jit_smooth := 0
# --fc-jit-mode=3：硬 6 m 格 + 格间限步。格内仍完全同色；格值来自一张全局表，
# 按固定原点行主序一次算完（与区块加载顺序无关），相邻格档差 ≤1。
# 表外（±_fc_step_half 格）兜底回 raw，无限世界边界外不限步。
var _fc_jit_step := 0
var _fc_step_half := 128
var _fc_step_tbl := PackedByteArray()
var _fc_r1 := 0               # 中层基准半径（FIX），由面积比反算
var _fc_r2q := 0              # 深层/中层线性比 ×8192（√ratio2）
var _fc_amp_q := 0            # A ×8192
# Toon 平涂：0 = 田块（旧生产默认）；1 = Toon 平涂（2026-11-12 起生产默认）。
# gstyle=1 时 _apply_ground_zone 把 zone_on 置 0（Voronoi 团块 + zone_rect 整块替换一起关，
# 回到连续色场），shader 侧同名段再做带手绘抖动档界的明度平涂。
# 平涂自带档界墨缝（shader 里 dbn/fwidth(seg)，压暗 15% + 内侧亮唇 4.5%），
# 不依赖 zone_slab/seam_px —— 那两套只在 gstyle=0（田块）时生效。
var _ground_style := 1
var _ground_style_bands := 4.0
# 档宽 / 档位原点（sRGB 明度）：原先档宽由 quant_range（0.34~0.52）摊成 4 档 = 0.045，
# 一档只有 4.5% 亮度差实拍读不出阶梯。现在从 _ground_style_l0 起按 0.060 等距铺档。
var _ground_style_step := 0.060
var _ground_style_l0 := 0.300
var _ground_style_wob := 0.95
# 2026-11-13 曾因斑块关闭；2026-12-02 折中方案重新定为生产默认 1（B 档：
# 连续色场 + 明度量化 + 32 m 花纹 + 0.6 带权吸附）。--gstyle-mix=0 回退到无量化。
var _ground_style_mix := 1.0
# 近景手绘颗粒强度（gstyle=1 时生效）：1 = 满额，0 = 档内纯色（用于 A/B）。
var _ground_style_tex := 1.0
# Toon 平涂配色（gstyle=1 时生效）：0 = 亮度缩放（无色调）；1 = 绿调强化分族色调；
# 2 = 温和绿移分族色调（用户 2026-11-12 定档 B；系数见 GSTYLE_TINT_A/B）。
var _ground_style_pal := 2
# 场景装饰强度（gstyle=1 时生效）：0 = 关，1 = 满额（野花/碎石/三叶草斑/枯草点）。
# 2026-11-12 噪点专项：1.0 → 0.35。0.09~0.45 m 的装饰点在 3 m 内是野花/碎石，
# 到 10 / 30 m 缩成 1~3 px 后就是"椒盐点"——实测 deco 是 10 m 噪点第一来源
# （单关 −24%）、30 m −46%。减到 0.35 保住近景花点，同时把中远噪点压下去。
# 回退：--gstyle-deco=1。
# 2026-11-13 平涂裁决：deco 色斑关闭（远处斑块的真正来源）；--gstyle-deco=0.35 恢复
# 2026-11-13 T-003 封存：装饰点整条不采纳（覆盖率/S 判据均未达用户要求），默认回到 0。
var _ground_style_deco := 0.0
# 远景纯档色开关（2026-11-12）：0 = 远景保留原色相（旧行为，会读成迷彩斑）
var _ground_style_far := 1
# 中远景皱褶强度（2026-11-12 远处发平专项）：0 = 关（生产默认，未验收前不改）。
# 1.3 / 2.4 / 4.3 m 三层低频明度起伏，只动绿系明度，接替 5 m 后整层退净的手绘层。
# 回退：--mfar=0，或 set_ground_mfar(0.0)。
var _ground_mfar := 0.0
# 中远景档位：1 = 1.3/2.4/4.3 m 三层（默认，行为不变）；3 = 0.9~10.5 m 连续尺度梯。
# 回退：--mfar-mode=1。
var _ground_mfar_mode := 1.0
# 平涂模式（2026-11-13 「不用纹理、远近一致」）：打开时关掉全部细纹理层，只留调色板+宏观图。
# 2026-11-13 T-021 实测后默认关：gstyle_tex 是近景唯一实质收益（3 m 高频 +100pp、
# 逐 texel p95 3.5%、S 不变），paint 留细点，detail 幅度已归零、法线仍关。
# 回退到平涂：改回 true 或命令行 --flat=1。
var _ground_flat := false
# 近景三层总开关（2026-11-13 T-007）：0 = 生产默认（A/B/C 三层不执行），
# 1 = 三层按原样执行（含 C 层与 sfa/sbf/gcf 门控），画面 = 改动前。
# 只用于"一条命令回到改前画面"（--ground-legacy=1），不许当生产值。
var _ground_legacy := 0
# 档界墨缝总开关（2026-11-12）：0 = 只留亮度阶梯、不画墨缝 + 亮唇
# 2026-11-12 裁决：默认关闭。实测它是地面唯一的「只远可见」线源——3 m 处
# line%=0.05 几乎看不见，30 m 处 0.17（近景干净、一拉远满地蜿蜒暗线），
# 机理是 shader 里 farw 把墨量从 0.15 抬到 0.30，且 fsg 门控在近处就压掉。
# 远处分档/地形改由档色明度差 + 色相承担（30 m stdV 只掉 0.002，可读）。
# 重新实验：--gstyle-seam=1（远景权重已改成常量，不会再随距离加重）。
var _ground_style_seam := 0.0
# 岸线四带（2026-11-18 方向 2）：1 = 开（默认，平色之后按高度补水下/湿泥/干泥/过渡），
# 0 = 关（--shore=0，逐像素等于本方案之前：水面直接撞块色）。
var _shore_band := 1
# 缝宽（像素，外缘）。2026-11-12 扫描裁决：0.8 在 30 m 断线 / 1.2 转角缺口 /
# 1.8 连续且比 2.4 细一档 → 生产默认 1.8。回退：--gstyle-seam-w=2.4。
var _ground_style_seam_w := 1.8
# 角色色板（0 = 关，角色保持纯白 V0.90；1 = 乘 CHAR_ALBEDO_TINT，默认开）
var _char_pal := 1
# 角色反壳描边（0 = 关；1 = 2.2 px 反壳）。2026-11-18 按要求去掉线条，默认关。
var _char_outline := 0
# 树冠明度乘子（1.0 = 关，回到色板校准前的亮度；默认 CANOPY_LUM）
var _canopy_lum := CANOPY_LUM
var _player_outline: Node = null
# K9 实验开关（生产默认关）：接缝倒角只掰法线。近景干刷笔触层已从 shader 摘除，字段不再保留。
var _zone_bevel_w := 0.0
var _zone_bevel_deg := 20.0
var _zone_bevel_amt := 1.0
# ================= 草-草缝：生产默认（2026-11-11 定档） =================
# 两项可分别开关，合起来就是缝的最终表现；两项都只作用于**草-草缝**，
# 泥-草 / 泥-泥缝在 shader 里按双侧色号直接跳过（rci/nci >= npal-2 即土壤色）。
#
# 最终默认值（2026-11-11 K13）：
#   渗染带（K11）：mode=1 深绿、总宽 0.9 m、带宽扰动 ±40%、强度 0.85
#   缝沟（K13）：50°、总宽 0.9 m、肩部全平、坡度只集中在靠缝 55%、缝心 10 cm 硬边黑缝；
#                太阳高度衰减保留（正午 ×1，傍晚按 sin(elev) 收，下限 0.18）
#   缝草（K13）：0 = 关（默认）。厚叶草簇已实现：10 片三棱叶、0.34~0.54 m、基部沉 4 cm，
#                沿草-草缝插进沟里；--seam-grass=1 单排 / 2 双排。默认关是因为实例成本。
#
# kill switch（运行时可分别关，只影响草-草缝，其余地表不变）：
#   set_ground_zone_bleed(0)  → 只关颜色渗染
#   set_ground_zone_slab(0)   → 只关缝沟（含沟底黑缝）
#   两者都关 = 回到纯块色块界（对照档）。改默认值只需改下面 5 个数：
#   _zone_bleed / _zone_bleed_w / _zone_slab / _zone_slab_w / _zone_slab_deg。
#
# 生产验证：K12c 已证明「代码默认 = 显式值」「带外块心零改动」「泥-草缝命中 0」；
# K13 只改了沟的 profile / 默认值与缝草几何，泥-草跳过条件未改（rci/nci >= npal-2）。
# K13 观感图见 _shots/ground_layers/t46_k13x_trench_*。
#
# 未定项（留接口，别在未确认前自己打开）：
#   - 「缝附近普通草一起压深」：草是 MultiMesh 实例，需要 CPU 侧按缝重算实例色
#     （同 _build_seam_grass 的缝判定），不走 shader。当前未启用；K13 厚叶草自带
#     基部暗色，但周围普通草不跟着压深。
#   - 泥地绑低洼近水：TODO，见 _zone_sem 语义场注释；尚未实现。
#
# 渗染带（K11）：以草-草缝为中心向两侧各渗一段，带内叠斑驳图案。
# 只改片元反照率——0 实例、0 贴图、0 生成时间。
#   _zone_bleed      0 = 关（kill switch）；1 = 深绿渗染；2 = 墨色渗染
#   _zone_bleed_w    总带宽（米）：0.5 / 0.9
#   _zone_bleed_var  带宽沿缝方向扰动幅度（0.40 = ±40%）
#   _zone_bleed_dbg  0 = 正常；1 = 带 mask；2 = A 侧；3 = B 侧（测量口径）
var _zone_bleed := 1
var _zone_bleed_w := 0.9
var _zone_bleed_var := 0.40
var _zone_bleed_amt := 0.85
var _zone_bleed_dbg := 0
# 层叠板（K12）/ 缝沟（K13）：把每块地当一块平板，只在紧贴缝的一段向下斜，
# 两条斜边在缝上对成 V 形窄沟。只掰片元法线——明暗全由光照算出来，不加暗线/亮边；
# 0 实例、0 贴图。K13 改法：肩部完全水平，坡度只集中在靠缝的 55%（见 shader），
# 缝心另有 10 cm 硬边黑缝；不再从带边一路缓坡。缝宽 = _zone_slab_w（总宽），沟壁角度 = _zone_slab_deg。
#   _zone_slab_sun 不在这里定档：每帧按太阳高度更新（正午 1，傍晚按 sin(elev) 收，留底）。
var _zone_slab := 1
var _zone_slab_w := 0.9
# 田块线 2026-11-11 的实机验证值是 28°（prod_s1..s5.log 的 [prod] 行可查）。
# 2026-11-12 切平涂时发现文件里被改成 50.0 且无记录 —— 属漂移，已还原 28。
# 改角度会同时改沟壁坡度：28° 缓壁（宽而柔）、50° 陡壁（窄而硬），实测同宽下暗带差一档。
var _zone_slab_deg := 28.0
var _zone_slab_sun := 1.0
var _zone_slab_dbg := 0
# 语义场（只在 _zone_sem 打开时烘一次）：R=高度 G=湿度 B=坡度 A=树冠。
# T-023 第 1 步：窗 1024 m 见方 / 512 px（2 m/px，原 512 m / 256 px）。
# 扩大窗是为了让 ±400 m 的 ④ 测量域与 f4/f5 的远坡判定落进窗内——
# 窗外 uv 会被钳到边缘 texel，若边缘恰好有高坡/干地，远处会被染成雪/沙。
var _zone_sem_tex: ImageTexture = null
var _zone_sem_img: Image = null     # T-008 v5：烘表的 CPU 族取样源（与 _zone_sem_tex 同一张图）
# T-022 f3 湿沼：三条件（wet≥0.72 / h≤水位+3.4 / 不在河内）里有两项 shader 取不到，
# 所以 CPU 逐像素算好后烘成同 rect 的 R8 掩膜，CPU 与 shader 都只采这张图判族（nearest）。
var _zone_marsh_tex: ImageTexture = null
var _zone_marsh_img: Image = null
# T-023 步3 f4 雪原：雪线/坡度过闸要用 h_eff 与 slope，shader 取不到 slope 的解析值，
# 同 marsh 一样 CPU 逐像素算好烘成 R8（1 = 雪）。判定顺序 marsh(f3) → snow(f4) → dry(f5)。
var _zone_snow_tex: ImageTexture = null
var _zone_snow_img: Image = null
# T-023 步4 f5 沙原：barren>0.35 且 wet<0.34 两条件都在 CPU 一次判完，烘成 R8（1 = 沙）。
var _zone_dry_tex: ImageTexture = null
var _zone_dry_img: Image = null
# 雪线（中点）；smoothstep 窗口 ±4 m。--snowline=999 关雪（步 3 开关）。
var _snow_line := 92.0
const ZONE_SEM_SIZE := 1024.0
const ZONE_SEM_PX := 512
# 运行期生效值（T-023 开关 --zone-sem-size= / --zone-sem-px=），默认等于上面的常量。
# 所有使用点（烘焙 / shader rect / CPU 取族）都读这两个变量，不直接读常量。
var _sem_size := ZONE_SEM_SIZE
var _sem_px := ZONE_SEM_PX
# T-023 步1-A：语义窗烘焙的磁盘缓存。
# 键 = 种子 + 窗尺寸 + 分辨率 + 公式版本；命中路径只读盘 + 建纹理，不重算地形。
# 烘焙公式（_bake_zone_sem 里任何阈值 / 权重 / 掩膜定义）改了必须 +1 ——
# 否则旧图会被当成新图读回。目录 user://zone_sem_cache/（导出后落在用户盘）。
const ZONE_BAKE_VER := 10     # 七轮：坡度改 2 m 高度场中心差分，v9 语义图与本次口径不再一致
const ZONE_CACHE_MAGIC := 0x5A53454D    # "ZSEM"
var _sem_cache := true
var _sem_cache_ver := ZONE_BAKE_VER     # 探针可改：用来验证「版本变 ⇒ 必失效」
var _sem_cache_dir := "user://zone_sem_cache/"
# 色板：取自现有地面配色。这里是 sRGB 定义，送 shader 前转线性——
# ALBEDO 是线性空间，直接塞 sRGB 会整体偏亮。
# 用 8 色而不是 6：相邻同色的规避靠「占用 8 个邻块的偏好色」，
# 色数越少越容易凑满（6 色时 8 个邻居几乎必然占满，规避就失效了）。
const ZONE_PALETTE := [
	Color(0.435, 0.549, 0.294),  # 草绿   #6F8C4B
	Color(0.298, 0.400, 0.212),  # 深绿   #4C6636
	Color(0.612, 0.557, 0.322),  # 土黄   #9C8E52
	Color(0.541, 0.416, 0.251),  # 赭     #8A6A40
	Color(0.486, 0.463, 0.416),  # 灰褐   #7C766A
	Color(0.369, 0.482, 0.298),  # 苔绿   #5E7B4C
	Color(0.431, 0.455, 0.251),  # 橄榄   #6E7440
	Color(0.545, 0.580, 0.408),  # 浅灰绿 #8B9468
]
# 语义绑色族的色板：颜色按「族」连续排布，zone_fam 给出各族色数。
#   族 0 湿/林下（深绿、深青绿、苔绿、林荫）
#   族 1 草甸（草绿、橄榄、浅灰绿）
#   族 2 干/高/陡（土黄、赭、灰褐）
# 6 色 = 2/2/2，8 色 = 3/3/2，10 色 = 4/3/3。
const ZONE_PALETTE_6 := [
	Color(0.298, 0.400, 0.212),  # 深绿
	Color(0.235, 0.345, 0.267),  # 深青绿
	Color(0.435, 0.549, 0.294),  # 草绿
	Color(0.431, 0.455, 0.251),  # 橄榄
	Color(0.612, 0.557, 0.322),  # 土黄
	Color(0.486, 0.463, 0.416),  # 灰褐
]
const ZONE_PALETTE_8S := [
	Color(0.298, 0.400, 0.212),  # 深绿
	Color(0.235, 0.345, 0.267),  # 深青绿
	Color(0.369, 0.482, 0.298),  # 苔绿
	Color(0.435, 0.549, 0.294),  # 草绿
	Color(0.431, 0.455, 0.251),  # 橄榄
	Color(0.545, 0.580, 0.408),  # 浅灰绿
	Color(0.612, 0.557, 0.322),  # 土黄
	Color(0.486, 0.463, 0.416),  # 灰褐
]
const ZONE_PALETTE_10 := [
	Color(0.298, 0.400, 0.212),  # 深绿
	Color(0.235, 0.345, 0.267),  # 深青绿
	Color(0.369, 0.482, 0.298),  # 苔绿
	Color(0.267, 0.341, 0.227),  # 林荫
	Color(0.435, 0.549, 0.294),  # 草绿
	Color(0.431, 0.455, 0.251),  # 橄榄
	Color(0.545, 0.580, 0.408),  # 浅灰绿
	Color(0.612, 0.557, 0.322),  # 土黄
	Color(0.541, 0.416, 0.251),  # 赭
	Color(0.486, 0.463, 0.416),  # 灰褐
]
const ZONE_FAM_6 := Vector4(2, 2, 2, 0)
const ZONE_FAM_8 := Vector4(3, 3, 2, 0)
const ZONE_FAM_10 := Vector4(4, 3, 3, 0)
# 色板（2026-11-11 第十轮）：**允许相邻同色**，块界交给缝上的深色草去分，不再靠色差。
# 因此草地块收敛成很窄的一组绿（3 档，目标渲染色 V110~130 / S0.24~0.30 / H88~100），
# 泥地块保持 2 档土褐（目标渲染色 V95~120 / S0.25~0.35 / H30~45），合计占块面积 20%。
# 鼠尾草那档 0.188 的灰已删（它在窄绿组里会独自读成一块灰斑）。
# 槽位排布（顺序就是 shader 的取色下标，拾取在 n 个槽上均匀）：
#   10 色 = 8 绿(3/3/2) + 2 褐；8 色（kill switch 档）= 6 绿(2/2/2) + 2 褐。
# 绿档 albedo 由「目标渲染色 → 两轮实测反解」定（正午 30 m 俯视、逐档中位数）：
#   渲染 V ≈ 1.33×albedo V；渲染 S ≈ 1.42×albedo S + 0.02；渲染 H ≈ albedo H − 1.5°。
# 本轮三档 albedo V84/90/96 → 预期渲染 112/120/128，S .16/.18/.19 → .25/.27/.29。
const ZONE_PALETTE_QUILT_8 := [
	Color(0.301, 0.329, 0.276),  # 绿 A（albedo V84 S0.16 H92）
	Color(0.316, 0.353, 0.291),  # 绿 B（albedo V90 S0.18 H96）
	Color(0.329, 0.376, 0.305),  # 绿 C（albedo V96 S0.19 H100）
	Color(0.301, 0.329, 0.276),  # 绿 A
	Color(0.316, 0.353, 0.291),  # 绿 B
	Color(0.329, 0.376, 0.305),  # 绿 C
	Color(0.294, 0.274, 0.243),  # 褐 1（albedo V75 S0.18 H36）
	Color(0.318, 0.300, 0.253),  # 褐 2（albedo V81 S0.20 H44）
]
const ZONE_PALETTE_QUILT_10 := [
	Color(0.301, 0.329, 0.276),  # 绿 A
	Color(0.301, 0.329, 0.276),  # 绿 A
	Color(0.301, 0.329, 0.276),  # 绿 A
	Color(0.316, 0.353, 0.291),  # 绿 B
	Color(0.316, 0.353, 0.291),  # 绿 B
	Color(0.316, 0.353, 0.291),  # 绿 B
	Color(0.329, 0.376, 0.305),  # 绿 C
	Color(0.329, 0.376, 0.305),  # 绿 C
	Color(0.294, 0.274, 0.243),  # 褐 1
	Color(0.318, 0.300, 0.253),  # 褐 2
]
# 族划分只服务「缝判定 / 语义档」：0 = 绿（缝两侧都绿才种深色草），1 = 泥褐。
const ZONE_FAM_QUILT_8 := Vector4(6, 2, 0, 0)
const ZONE_FAM_QUILT_10 := Vector4(8, 2, 0, 0)
# T-008 几何级纯色块色板（9 色 = 3 族 × 3 档，全部 sRGB 口径，落盘前统一 srgb_to_lin）。
# 槽位顺序 = zone_fam 分段：0 泥/湿 3 色、1 草甸 3 色、2 裸土/旱 3 色（f=3 共用 2 段）。
# 每族 3 档只差明度（ΔV = 0.03），H/S 在族内小幅漂移（ΔH ≤ 4°、ΔS ≤ 0.03），
# 不跨族、不超过 §2.1 的色域带。
const ZONE_PALETTE_FLAT9 := [
	# 族 0 泥/湿：H 30/32/34°、S 0.40/0.37/0.34、V 0.26/0.29/0.32
	Color(0.2600, 0.2080, 0.1560),
	Color(0.2900, 0.2399, 0.1827),
	Color(0.3200, 0.2729, 0.2112),
	# 族 1 草甸：H 86/90/94°、S 0.26/0.24/0.22、V 0.42/0.45/0.48
	Color(0.3727, 0.4200, 0.3108),
	Color(0.3960, 0.4500, 0.3420),
	Color(0.4202, 0.4800, 0.3744),
	# 族 2 裸土/旱：H 36/38/40°、S 0.34/0.31/0.28、V 0.34/0.37/0.40
	Color(0.3400, 0.2938, 0.2244),
	Color(0.3700, 0.3279, 0.2553),
	Color(0.4000, 0.3627, 0.2880),
]
# T-008 v3 三族连续色带（§2.1）：H/S 为族常量，V 取全局阶梯 v_k = 0.316 + 0.012k。
# 索引 = zone_family_of 的返回值：0 泥/湿（M 26°/0.38、k 0..6）、
# 1 草甸（G 88°/0.25、k 6..12）、2 裸土/旱（S 40°/0.32、k 3..9）。
# 三族 V 带刻意重叠：跨族边也要落进同一个 0.012 ≤ |ΔV| ≤ 0.045 的窗。
# T-022 扩到 6 族：3 湿沼（H 150°/0.30）、4 雪原（H 210°/0.06）、5 沙原（H 44°/0.30）。
# V 起点改成逐族常量 FLAT_O（f0–f2 的取值与旧式 0.316 + 0.012·k_lo 逐位等价）。
const FLAT_V0 := 0.316
const FLAT_VSTEP := 0.012
const FLAT_K_N := 13
const FLAT_HS := [Vector2(26.0, 0.38), Vector2(100.0, 0.34), Vector2(40.0, 0.32),
	Vector2(150.0, 0.30), Vector2(210.0, 0.03), Vector2(44.0, 0.18)]
const FLAT_O := [0.316, 0.560, 0.352, 0.334, 0.850, 0.640]
const FLAT_K_LO := [0, 6, 3, 0, 0, 0]
const FLAT_K_HI := [6, 12, 9, 4, 4, 4]
# T-008 v5.7 方案 C（C3b，2026-11-14 批）：族内 5 档 / 4 步、步长精确 0.018、场 λ 22 m。
# V = FLAT_V0 + FLAT_VSTEP*k_lo + FLAT_STEP_V*(k-k_lo)；三族带端点因此一个不动。
const FLAT_STEPS := 4
const FLAT_STEP_V := 0.024   # 2026-11-18 美观指导 1：0.018→0.024，块间明度差 +33%，远看不再是整片平绿
const FLAT_LAM := 22.0
# 场常量（与离线实测同一支：双倍频 value noise + domain warp ±8 m / λ70 / seed 11,23 / 主 seed 3）
const FLAT_WARP_AMP := 8.0
const FLAT_WARP_LAM := 70.0
const FLAT_WARP_SEED_X := 11
const FLAT_WARP_SEED_Z := 23
const FLAT_FIELD_SEED := 3
const FLAT_HASH_X := 374761393
const FLAT_HASH_Z := 668265263
const FLAT_HASH_S3 := 3862332397   # 3  * 1442695040888963407 & 0xFFFFFFFF
const FLAT_HASH_S11 := 2708639333  # 11 * 1442695040888963407 & 0xFFFFFFFF
const FLAT_HASH_S23 := 978099737   # 23 * 1442695040888963407 & 0xFFFFFFFF
# T-024 多尺度噪声分色（--ground-noise=1）：三尺度值噪声按 2.2 / 1.0 / 0.5 配比叠加后分 5 档。
# 波长按现有地面块尺寸标定：6 m 基底格切 2×2，两级切点都在 1.80–4.20 m 均匀 ⇒ 平均块边 3.0 m、
# 对角线 4.2 m；取 190 / 70 / 22 m = 平均块边的 63 / 23 / 7.3 倍——最细尺度仍跨 7 块，块级采样能完整解析。
# 配比与波长取自 ground-layout-sim 第一名 31 号（多尺度_大主 2.2/1.0/0.5，190/70/22 m），
# 盐 101/102/103 与模拟同源，保证引擎里是同一支场。
const GN_W1 := 2.2
const GN_W2 := 1.0
const GN_W3 := 0.5
const GN_LAM1 := 190.0
const GN_LAM2 := 70.0
const GN_LAM3 := 22.0
const GN_S1 := 101
const GN_S2 := 102
const GN_S3 := 103
const ZONE_FAM_FLAT9 := Vector4(3, 3, 3, 0)
# T-031（2026-11-17）：地面深色块模板（32×32 格 / 0.1875 m 格 / 单块覆盖 6 m）。
# 位数据由 _shots/t031/gen_templates.py 生成；这里只 preload，启动时 build_words() 一次。
const PATCH_TPL := preload("res://scripts/ground_patch_templates.gd")
# Toon 平涂分族色调（2026-11-12「为什么不绿」轮）：
# [0] = 全局绿移（主刀：出生点基座偏旱沙，压 R 提 G 翻成橄榄绿，与田块绿板同一手法），
# [1] = 绿优势区微调（g>r），[2] = 暖优势区微调（r>g）。
# 两套候选：1 = 绿调强化，2 = 温和绿移。系数在 shader 的 sRGB 空间乘算，直接传原值。
const GSTYLE_TINT_A := [
	Color(0.82, 1.03, 0.86),   # 全局绿移：旱沙→橄榄绿，绿区变更深
	Color(0.94, 1.00, 0.97),   # 绿优势区：再深冷一点
	Color(1.00, 1.01, 0.90),   # 暖优势区：略收蓝，读完橄榄
]
const GSTYLE_TINT_B := [
	Color(0.90, 1.01, 0.92),   # 全局绿移：温和
	Color(0.97, 1.00, 0.98),   # 绿优势区：轻偏冷
	Color(1.00, 1.00, 0.94),   # 暖优势区：轻收蓝
]
# 手绘颗粒的贴图常量已删除：paint 层（贴图 + 6 档 + 5 参数）在 shader 里没有任何接收方。
var _aux_on := true                   # 顶点辅助场是否烘焙（= _ground_layers）
var _aux_wet := 0.0                   # _ground_color 写、区块地形读（不重复采样）
var _aux_canopy := 0.0
var _aux_rock := 0.0
# 草减密（2026-11-10 D/E 项）：两轮累计。
#   第一轮 0.76×0.92 ≈ -30%；第二轮再收一批（簇保留率 + 每簇株数）。
# T-009 V-C：删除「离玩家多远」的距离密度档——远景不许有独立解。
# --grass-thin=0 一键回退（回到不减）。
var _grass_thin := true
var _grass_thin_mul := 0.50           # 簇的保留率（0.66 → 0.50）
var _grass_tuft_mul := 0.78           # 每簇株数倍率（0.86 → 0.78）
# 均匀毯 v11（2026-11-18，用户：草占满地面但不密集）：候选格几乎全收、每格一小丛，
# 不吃团权也不吃 thin。--grass-uniform=0 回退到团簇制（v10 及以前）。
var _grass_uniform := true
# 大草丛（2026-12-04，用户口径「不做草皮，做大草丛」）：一株占一大片，
# 所以每格株数从 16（草皮）降到 3、铺开半径收到 0.55 m，实例缩放从 0.38~0.58
# 抬到 0.95~1.35（网格扇半径 0.48 m → 实机 0.46~0.65 m，一株约 0.7~1.3 m²）。
var _grass_cnt := 1                 # 每格株数（--grass-cnt=）
# 2026-12-04 用户口径「更稀疏，比树稍微多点」：树实测 16~56 株/区块（60×60 m，
# 平均 ≈30），草目标 ≈40 株/区块（树的 1.35 倍）。0.032 实测 76 株/区块、
# 0.017 实测 55 株/区块（低矮格 cnt×1.5 把均值抬高了），收 0.0125 → ≈40。
var _grass_sparse := 0.0125         # 每格放株概率（--grass-sparse=）
# 2026-12-04 用户口径「还是太集中了」：3 株挤在 ±0.6 m（1.44 m²）里读成一撮一撮。
# 铺开半径放到 1.40 m（7.8 m²），株数不变 —— 相邻蓝噪声格（格距 0.95 m）的株互相
# 交错，团块感消失；密度不变（实测仍 ≈1.06 株/m²）。
var _grass_spread := 1.40           # 格内铺开半径上限（米，--grass-spread=）
var _grass_sc_lo := 1.00            # 实例缩放下限
var _grass_sc_hi := 1.35            # 实例缩放上限
# 草配色（2026-11-10）：反照率压一档 + 饱和度收到 0.32（原来比地面艳太多）。
# 只作用于 qt_grass 族（lush/dry/high/meadow），不碰蕨/花毯/灌木。
# T-009 V-C V⑥：30 m 外草与地面同明度读成「消失」，反照率抬到 1.00
# （原 0.88），使草叶非墨线中位 V 比该处地面块亮 ≥0.024（1 档）。
var _grass_look := true
# 2026-11-21 二次实拍：密林/高山/旱原的短草不能直接吃地面深棕色板（会整株黑签），
# 但仍要保留地面族色的一致性。按群落给草叶一个固定反照率：草原继续用块色 +1 档，
# 密林给暗绿、高山给草甸黄绿、旱原给干黄、雪线给灰绿；见 `_build_chunk_grass`。
## 2026-12-03 十二轮：回到 12/02 20:57「低矮贴地层」的效果（用户参考图）。
## 那一版草色来自网格自带顶点色（浅黄绿），不是逐实例色板覆盖，这里关掉色板档。
## 2026-12-04 用户口径「解决建模与地面割裂」：草已经稀到 ≈51 株/区块，不会再
## 「被当地面色板染掉」（那正是关它的理由），反而必须跟随地面色相 —— 独立配色链
## 的草 H64 与地面 H70 不同相，草丛戳在地上像贴上去的。重新打开色板档：
## 草 = 当地地面最终色 × 0.65（同色相、明度低一档），根部再混向地面色。
var _grass_pal := true
# 草簇与干净地面的对比（2026-12-05）：pal_mul 把草簇压到 0.62 的旧值是为了
# 「草丛剪影压深」，但净地之后地面本身偏亮，草簇读成一块暗斑、贴地糊在一起。
# 抬到 1.55 并把 pal_ref_mix 降到 0.30（少向地面平均色靠），草叶保饱和绿、
# 明度接近地面，零星草簇才靠色相/明度差从净地上跳出来。回退：改回 0.62 / 0.60。
# 色板档里向「地面实测平均色」靠拢的权重（2026-12-04）：v_pal 只过了色板 + ground_sat，
# 缺花纹层的偏黄，草因此比地面绿一截（H≈85 vs 地面 H70）。0.60 → 草与地面同色相。
var _grass_pal_ref_mix := 0.30
# 色板档的额外亮度倍率（2026-12-04）：草 = 地面 × 0.65 × 该值。
# 0.85（地面 × 0.55）在去掉墨线后与地面融成一片、读不出草丛；0.62 → 地面 × 0.40，
# 同色相、明度低两档：既不割裂，叶片的块面明暗也读得出来。
var _grass_pal_mul := 1.55
## 草丛剪影压深（2026-12-03 十轮）：叶片法线全部朝上后，草与地面的明度差
## 只能靠反照率给（参考图 = 浅绿地面压深绿草丛）。三个通道不等比：
## 绿抬、红微抬、蓝压 → 剪影是「清亮的深绿」，而不是压暗后的橄榄灰。
## 所有吃地面簇色的草入口统一乘这一档，否则 meadow/坡边等老路径会比主草亮一截。
const GRASS_TUFT_TINT := Color(0.26, 0.355, 0.215)
# 2026-12-04（a 方案）：草叶整体当「暗笔触」——参考图是「浅绿地面压深绿草丛」，
# 暗档由草叶自己提供，地面保持亮底。
# 草皮期 0.65（暗档 20.3%）；改大草丛后叶片变宽变稀，暗档掉到 10.7%、
# 草与地面明度差不够，收到 0.55：实测暗 15.0%、p50 V 0.541（见 _shots/lawn/clump4_*）。
var _grass_look_lum := 0.55
var _grass_look_sat := 0.31
# 2026-12-02：草色改为「当地地面块色（dsteps=0）× shader 里的固定系数」，
# 不再有独立的档位偏移；`_cluster_col` 只负责把落点所在地面块色取回来。
# 2026-11-21 用户反馈“石头突兀、地面太亮”：地形反照率总倍率/饱和度。
# 只作用在 ggrass（草地面）上，不动泥/沙/岩，也不动石头/树/草叶。
# 1.0 = 旧观感；默认 0.72/0.78 为实拍确认后的压暗档。
# 2026-12-04 用户口径「草+地面一起压」：0.72 → 0.52（线性 ×0.72，sRGB V 约 −0.05）。
var _ground_lum := 1.30
var _ground_sat := 0.90
# 地面在色板色之上还有两层压暗：ground_lum + snap/pattern/11 色板收敛。
# 草色绑定就用 `_ground_lum * GROUND_SNAP_GAIN`，才是「地面最终色」的基准。
# 2026-12-04 重新标定：旧值 0.65 是按 ground_lum 0.72 标的；地面改到 2.30 后实测
# （clump8_nograss 纯地面 p50 V 0.678 → 线性 0.418；色板 md 过 ground_sat 0.90 后
# 绿通道线性 0.383）→ 地面最终 / (色板过饱和 × ground_lum) = 1.09（余量来自花纹层）。
const GROUND_SNAP_GAIN := 1.09
# 2026-11-22 色板吸附；2026-12-02 改带权：0..1 是向 11 色生存色板混合的权重。
# 1 = 旧硬吸附（色界不插值），0 = 连续色场；0.4/0.6/0.8 让硬边散开、保留部分色阶。
# 2026-12-02 折中方案定档 0.6：硬边明显散开，色阶/花纹仍在。1.0 可回旧硬边，0 回纯连续。
# 2026-12-05 用户口径「地面不做纹理，通过地形设计来实现地面丰富性」：
# 地面改成纯平涂 —— 丰富性全部交给几何（小泥团/洼地，见 ground_h 的微地形层）。
# 色板吸附也关掉：吸附会把地面切成硬边色块，那是「用纹理冒充地形」。
var _palette_snap := 0.0
# 32 m 手排花纹层（连续色场路径）独立开关：--pattern=0 关；默认 1。
# 只在 palette_snap > 0 时生效，避免默认连续色场凭空多出花纹。
var _pattern_on := 1
# 地表分层（2026-12-02）：覆盖度高的地方让中高频纹理退场；--cover-tex=0 一键 A/B。
var _cover_tex := true
# 草的季节色（2026-11-10 E 项）：金色只在秋季；另有逐实例色相抖动。
# --grass-color=0 一键回退到「干草常驻金色 + 无抖动」的旧观感。
var _grass_color := true
# 2026-12-02 用户口径：±13° → ±5°，且从逐实例改成逐丛（3 m 格）。
var _grass_hue_jitter := 5.0
var _grass_mats: Array = []           # 已创建的草材质（运行期改配色/季节用）
# 草根墨化 + 地面侧根部楔（2026-11-12，T-009 V-C）：草与地面的接缝。
# 与地面轮廓墨线（_contour_ink）完全独立：这里只作用于草/草脚，能各自单独开关验证。
#   root_*：叶根按高度压墨（shader，无额外采样）
#   seam_*：每簇草脚下一块不透明贴地楔，逐实例取该块色板 V−2 档（不采样地面）
# 2026-11-21 二次实拍：root_ink 0.90 + root_h 0.60 会把短草整株压成黑签，
# 尤其密林/高山矮草只剩黑色剪影。降到 0.55 / 0.40，保留根部接缝但露出叶色。
# 2026-12-04 用户口径：连接处要「看不见根部」。做法从「叶根刷固定墨色」改成
# 「叶根按比例融进地面阴影色」——root_mul 乘在草自身反照率上（色相不变），
# 根部颜色与地面同档，根部消失、读成一道软阴影；不再是近黑短签。
var _grass_root_ink := 0.80
# 草叶轮廓线：2026-12-04 用户口径「去掉黑线轮廓线」—— 草叶不再描边，靠建模本身的
# 块面明暗（多边形风格）分出叶片。设 0 = 关（blade_ink_px = 0 时 ink 恒为 0）。
# 回退：--grass-ink-px=2.0 恢复 2 px 叶缘墨线。
var _grass_ink_px := 0.0
# 低多边形草簇 v2（2026-12-05）：把 qt_grass / qt_grass_dry 的网格换成程序化草簇
# （根盘错位、双层叶、叶尖外弯、叶宽渐收）。原 GLB 是「共根星形扇」，近看像多肉。
# 回退：--grass-tuft-v2=0（直接用原 GLB）。
var _grass_tuft_v2 := true
# 低多边形白桦（2026-12-05）：qt_tree_birch 近景网格是 6869 tri 的密集叶卡，
# 和低模石/草簇不是同一种视觉语言。这里换成程序化低模树：六棱锥干 + 6 个
# 二十面体叶团（下/中/上三档平色直接烘进顶点色），数量与落点完全不变。
# 2026-12-05 二次调整：默认恢复原 GLB（--birch-lowpoly=0），改为在原网格上
# 做「去叶 + 放大叶片」的修剪（见 _birch_prune）。
# 回退：--birch-lowpoly=1 重新启用程序化低模树。
var _birch_lowpoly := false
# 原建模修剪（2026-12-05）：白桦 GT_Near 的 2969 张叶卡（每张 2 个三角）随机保留
# 62%，每张绕自身中心放大 1.28 倍；树干/枝条不动。数量与落点不变。
# 回退：--birch-prune=0（用原 GLB 全部叶子）。
var _birch_prune := true
# 叶片统一（2026-12-05）：修剪后的叶卡统一顶点色 + 法线朝上 + 正反双烘，
# 让树冠读成一个完整色块（不再逐叶深浅花斑）。
# 回退/对照：--birch-unify=0（保留修剪，但叶片恢复原资产颜色与法线）。
var _birch_unify := true
var _grass_ink_str := 1.0
var _grass_ink_cap := 0.30           # 线宽占叶宽上限（--grass-ink-cap=）
var _grass_root_h := 0.32
var _grass_root_hard := 0.15
var _grass_root_mul := 0.70           # 叶根目标亮度 = 草反照率 × 该值（独立配色档用）
# abs_pal 档的叶根目标 = 当地地面色 × 该值（2026-12-04）：根部混向地面而不是压暗，
# 解决「草丛戳在地上」的割裂。0.90 留一点暗读成软阴影。
var _grass_root_ground := 0.80
# 地面侧软暗斑（2026-12-04）：从「每丛一块」改成「每株草皮一块」，半径按草皮盘实际半径，
# 低矮格也放（旧版低矮格不放）。--grass-shadow=0 一键回退。
# 首版 0.30 / 1.15 实拍近景 24% 像素 V<0.16（地面发黑），已回退到下面这一档。
var _grass_shadow := true
var _grass_shadow_grow := 0.80        # 暗斑半径 = 草皮盘半径 × 该值
var _grass_shadow_opacity := 0.12     # 逐株暗斑会互相叠加（实测约 4~6 层），比树/石的 0.42 低两档
var _grass_shadow_core := 0.70        # 实心半径占比：草皮盘内部整片压暗，只有外缘 30% 软化
# 草皮盘在网格里的半径（米）：qt_grass / qt_grass_dry 0.48、qt_grass_tall 0.56、
# qt_grass_lod 0.46（见 build_quad_set._clump_scatter 的 r_max 与实测 half）。
const GRASS_TURF_R := 0.52
# 2026-12-02 冠层梯度：叶尖提亮 + 丛级明度抖动（shader 内按 vroot / i_clump 算）。
# 不再让叶片朝向参与光照，层次改由「根暗 → 尖亮」和大尺度丛斑提供。
var _grass_tip_lift := 0.12            # 叶尖（上 65%）最高提亮 12%
var _grass_clump_lum := 0.08           # 丛级明度 ±4%（3 m 格）
# 草叶细节层（2026-12-05）：逐叶明度抖动 / 中脉压暗 / 叶缘柔压暗。
# 全部由顶点色 alpha、UV 与 fwidth 求值，不加纹理采样、不改几何；
# 叶片窄于约 3 px 时细节自动退场，远景不会变成脏线。
var _grass_blade_rand := 0.85          # 逐叶明度用到顶点色的 85%（±17% 左右）
var _grass_blade_hue := 0.40           # 逐叶冷暖偏移（同一通道顺便拉开色差）
var _grass_blade_base := 0.14          # 叶片下段压暗 14%（根暗尖亮的第二层）
var _grass_blade_midrib := 0.20        # 叶中脉压暗 20%
var _grass_blade_soft_edge := 0.12     # 叶两侧柔压暗 12%
var _grass_seam := false              # 2026-11-21 三轮：根盘与地面色板/苔土贴片永远对不齐，
                                      # 近景读成「草根自带一圈颜色」。默认关；--grass-seam=1 可回开对照。
var _grass_seam_px := 1.5              # 旧档：楔外缘墨线宽（屏幕像素；只留 A/B）
var _grass_seam_r := 0.11              # 逐株楔半径（米，×实例缩放）
# 根部接触的世界尺寸（米）：30 m 处 fp = 935.3/30 = 31.2 px/m，接触带要 ≥2 px
# → 2/31.2 = 0.064 m。楔外径 = 该株半径 + 这一档，接触墨核半径也取这一档：
# 远近同一套世界尺寸，近处自然更宽（3 m 时 1 px = 3.2 mm），远处仍 ≥2 px。
const SEAM_RIM_M := 0.064
# 草叶颜色的丛粒度（米）：2026-12-02 起作为**色相/明度抖动**的取样格边长
# （shader uniform clump_m），同一 3 m 格内的草共享同一个抖动值。
var _grass_cluster_m := 3.0
# 低矮贴地层（2026-12-02 A+D）：按 4 m 丛格整格切换，不再逐株随机。
#   压扁：实例 y 缩放 ×0.62；大草丛的横向尺寸本来就是最终尺寸，不再用 xz_mul 补宽
#   下沉：y −0.01 m，藏掉叶根
#   着色：压扁实例由 shader 自动识别（sy < 0.75 × sxz）→ 关 tip_lift；根部融暗不再分档
var _grass_low_frac := 0.35        # 低矮档占比（按 4 m 格）
var _grass_low_cell := 4.0         # 低矮档丛格边长（米）
var _grass_low_scale := 0.62       # 实例 y 缩放
var _grass_low_sink := 0.010       # 下沉（米）
var _grass_low_dens := 1.5         # 低层加密：矮了略密一点，但不再翻倍（大草丛本来就占地）
var _grass_low_wide := 0.62        # = _grass_low_scale → xz_mul 恒为 1.0（横向不补宽）
# ---- 2026-12-02 连续草毯基底（grass/lawn，qt_lawn）----
# 用户口径：地面要「一整片连续草毯」，不要一格一格的草簇。近景基底改成铺
# 2.2 m 草砖（全球对齐 1.55 m 网格，砖间重叠 0.65 m），草簇只留 20% 作物种点缀。
# 2026-12-02 七轮：用户改为「常规草簇」，默认关闭草毯砖，恢复原草簇铺地。
# --lawn=1 可重新打开草砖层做对照。
var _lawn_on := false
var _lawn_tuft_keep := 0.12        # 草毯铺上后，原草簇每格株数保留比例（12 → 1 株）
# ---- 2026-12-05 P1 手绘草卡片（grass/card_a..c + card/ground）----
# 现有 qt_lawn 是 2.2 m 草砖：铺得满，但近景有矩形底片/同向叶排，造型不达标。
# 这里换成「1 张水平色场砖 + 每格 2 张立叶卡片」：4 tri/株，靠重叠而不是砖边铺满。
var _grass_cards := false
var _grass_carpet := false
# 低多边形方向：地面保持干净——不再撒 3000 根细枝/土坷垃和苔垫平圆盘。
# 这些微件近景读成裂纹和拼板，与「零星几簇草」的简洁取向冲突。
# 回退：--clean-ground=0（恢复旧版地面碎屑）。
var _clean_ground := true
var _grass_sdf := false
var _sdf_tex := true
var _stat_card_inst := 0
var _stat_card_tri := 0
const LAWN_STEP := 1.55            # 草砖网格边长（米）：小于砖宽 2.2 → 重叠 0.65 m
# 草砖统一朝向（弧度）：所有砖共用这一个 yaw，叶片主方向因此跨砖连续。
# 12° 是为了避开「地面网格 / 相机轴」的轴向感；砖内叶片再允许 ±5° 偏航。
const LAWN_YAW := 0.21
const LAWN_TRIS := 338             # qt_lawn 实测三角（98 底板 + 216 草叶 + 24 边叶）
# 逐区块实测累计（出图/验收日志用）：砖与草簇的实例数 / 三角数。
var _stat_lawn_inst := 0
var _stat_lawn_tri := 0
var _stat_tuft_inst := 0
var _stat_tuft_tri := 0
var _tri_cache := {}
var _grass_seam_grow := 0.35           # 旧「每簇大环」半径系数（仅作对照，生产不用）
var _grass_seam_arc := 0.0             # 断弧比例：0 = 闭合圆环，0.45 = 不规则弧
var _grass_seam_nodes: Array = []
# 诊断/预览：顶点色分层的权重倍率（默认 1.0 = 与旧行为逐像素一致）。
# 只用于出「地面迷彩」候选方案的对比图，不落地；--dbg-mfor= / --dbg-fk= / --dbg-s1=
var _dbg_mfor_mul := 1.0
# 2026-11-22：连续色场里林下压暗重新启用（默认 1.0；--dbg-fk=0 可关）
var _dbg_fk_mul := 1.0
# 2026-11-13 平涂裁决：露土斑默认关（--dbg-s1=1 可恢复）。
var _dbg_s1_mul := 1.0
# 干湿染色强度（2026-11-13 平涂裁决：默认关；--dbg-wet=1 恢复）
var _dbg_wet_tint := 0.0
# 高地染色强度（2026-11-13 平涂裁决：默认关；--dbg-altk=1 恢复）
var _dbg_altk_tint := 0.0
# 陡坡露土染色（2026-11-13 平涂裁决：默认关；--dbg-slope=1 恢复）
var _dbg_slope_tint := 0.35
# 分区档色压平（2026-11-13）：0=原色板，1=所有块同色。默认 0.85。
var _dbg_zone_flat := 1.0
var _dbg_rock_mul := 1.0
# 方向 A（2026-11-09）：山林地被 mfor 的独立输入。
# mfor 原用 smoothstep(0.12, 0.50, mxc)，mxc = max(mtn_amt, spine/66)；
# 主脉场是大尺度等值线，经 0.38 宽的窄带二值化后就成了「迷彩大块」。
# 这里把主脉权重与带宽拆成可调参数（默认值 = 旧行为，逐像素一致），
# 只影响 mfor，不动山岩/山脚共用的 mxc。
var _mfor_lo := 0.12
var _mfor_hi := 0.50
var _mfor_spine_w := 1.0
# 诊断：草的散布倍率（默认 1.0 = 与旧行为逐实例一致）。
# 乘在「营地净空 0.20 下限」之后，所以营地内外同比例缩减；--grass-cover=0.70 / 0.55
var _grass_cover_mul := 1.0
# ================= 沿缝厚叶草（K13，2026-11-11，生产默认关） =================
# 规则（用户口径）：缝两侧都是草地块 → 沿缝撒一排厚叶草簇插进沟里；
# 任一侧是裸土地块 → 不种。块分区在 shader 里（rect_core / rect_pick），这里按同式
# 在 CPU 侧复算，只用来定「哪条边是草-草缝」。
#   _seam_grass  0 = 关（--seam-grass=0，kill switch）；1 = 窄（单排，缝心）；2 = 宽（0.28 m 双排交错）
#   _seam_step   沿缝撒点间距（米）
#   _seam_dark   K10 卡片草的深色倍率，K13 厚草已不用（保留只为旧命令行不报错）
var _seam_grass := 0
var _seam_step := 0.20
var _seam_dark := 0.52
var _seam_scale := 1.0
var _seam_dbg_pink := false   # 诊断：缝草实例染成荧光粉，确认识别/覆盖率
var _seam_dbg_skip := 0        # 诊断：因「颜色判不清」保守跳过的缝段数
var _seam_dbg_mud := 0         # 诊断：至少一侧是泥褐而跳过的缝段数
var _seam_dbg_green := 0       # 诊断：两侧都是绿、真撒了点的缝段数
var _seam_dbg_same := 0        # 诊断：撒点缝段里两侧色号相同的段数（同色但仍有缝草）
var _seam_dbg_diff := 0        # 诊断：撒点缝段里两侧色号不同的段数
var _seam_dbg_cells := 0       # 诊断：本轮复算过的拼块格数
var _seam_cell_cache := {}     # 本块拼块格缓存：Vector2i(qx,qy) -> {blocks, s1, xax, ...}
var _seam_rng := RandomNumberGenerator.new()   # 独立 rng：不消耗全局 rng，老植被逐实例不变
var _seam_c := 1.0
var _seam_s := 0.0
var _seam_anchor := Vector2.ZERO
var _seam_n_near := 0
var _seam_n_mid := 0
var _seam_n_far := 0
# 诊断：把 mfor 输入里的 maxf(mtn_amt, spr) 换成平滑最大值（sqrt 型），
# 只去掉两个场交界处的折线角，不改配色方向。0 = 旧行为（maxf）；
# 值 = sqrt((a-b)^2 + eps) 的 eps，越大越平（交界处抬升 ≈ sqrt(eps)/2）
var _dbg_smax := 0.0
# 地面顶点色斑驳：4 m 以上的色块分布由它承担（shader 只留 2.4 m 以下）。
# 0 = 关闭（诊断）；1 = 生产（2026-11-22 起 20/9/4.5 m 三层叠加，幅度 ±6.5%）；
# 2 = 地貌对齐（备选）；3 = 2.6 m 带限 + 域扭曲（备选）。
# 三条都只乘明度、零均值、不消耗 rng（植被散布逐实例不变）。
# 2026-11-22 连续色场：幅度从 ±13% 收到 ±6.5%，只做明度微起伏，不制造色相斑块。
var _dbg_mottle := 1
# 诊断：草配色档（只出图给用户选，不落地）。值乘在风摆材质的反照率上：
#   _dbg_grass_lum  线性反照率倍率（1.0 = 生产）
#   _dbg_grass_sat  目标饱和度，sRGB 口径（<0 = 不动；按 luma 去饱和、色相不变）
var _dbg_grass_lum := 1.0
var _dbg_grass_sat := -1.0
var _gen_async := true          # 默认同步整图生成-async-gen 显式开启分帧；--selftest 始终同步
var _budget_us := int(ASYNC_BUDGET_MS * 1000.0)   # 每帧分帧预算（微秒），与帧率解# 单帧尖峰探针（诊断）：分帧生成期间把超过阈值的帧连同当时所处阶段打进日志，
# 用来定位 settle_max_frame_ms 尖峰落在哪个阶段。阈值取 WORLD_SPIKE_MS（默40ms=关闭）
var _spike_ms := 40
var _spike_on := false
var _spike_prev := 0
var _spike_until := 0
var _phase_name := "init"
var _budget_loops := 0           # 本帧已推进的候选格数（诊断用）
var _budget_cells := 0           # 整个 scatter 阶段推进的候选格数（诊断用）
var _budget_frames := 0          # 整个 scatter 阶段让出的帧数（诊断用）
var _in_batch := false            # 当前是否处于 batch_flush 的（可让出）上下
var _batch_slices := 0            # batch_flush 让出的帧数（诊断用）
var _in_async := false          # 当前是否处于分帧生成中（_yield_async 据此让出
var _slice_phase := ""          # 当前区块阶段（诊断：定位让帧后仍超 16 ms 的帧）
var _chunk_async := false       # 流式区块构建中：让地形/水面/水草/崖壁按 6 ms 分帧
                                # （_in_async 只在开局整图生成时为真，玩家走到新区块时是 false，
                                #  旧版因此整块同步算完，单帧 150~900 ms）
var _b_handle = null            # 当前流程的实例句柄：批次模式=记录字典，否Node3D/null
var _b_batches := {}            # 网格 key Array[Dictionary]（逐实例记录）
var _b_meshes := {}             # 网格 key Mesh（去重）
var _b_templates := {}          # 资源Array[{key, mesh, local}]（_load_scenes 时索引一次）
var _b_stat := {}               # mesh.resource_path 实例数（报告用）
var _b_mmi := 0                 # 已创建的 MultiMeshInstance3D 数量
var _b_mmi_instances := 0       # 这些 MultiMesh 里累计的实例数（报告用，不进 VCOL_CHECK checked
var _b_plain := 0               # 因不mm_min 而退回的逐实例节点数
var _b_warn := 0                # 顶点色未开启的材质数（诊断0 才算干净
var _ruin_used := {}          # 遗迹变体实际抽取计数（selftest 诊断用）
var _ruin_cycle := {}         # 每类遗迹变体轮转游标
var _tree_tiers := {}         # 树高分层实际计数 s/m/l（selftest 诊断用）
# 只读旁路：headless/无渲染时 MultiMesh 实例数据读不回真值，导出脚本靠它做逐实A/B 比对# 键用 MultiMesh instance_id（Mesh 资源会被多个 MultiMesh 共用30 mesh id 对应 397 # MultiMesh，用 mesh id 当键会互相覆盖）；节点侧另有 _batch_dump_node 把节点映射到 MultiMesh
static var _batch_dump_xf := {}
static var _batch_dump_node := {}

# ================================================================ 地形函数
## 峡谷梯田剖面## X 方向流过一条河谷，z 轴上一级一级的台地"（南6 级、北4 级）## 每级落差 3.0~3.5 m（≈1.5 个网格），远大于台面起伏（.12 m）—## 这是"读得出梯的前提：落差必须比噪声大一个数量级，否则高度场会糊成缓坡## 主台z [-26, 60] 同时覆盖出生营地 (0,0) 与村(26,32)## 保证房屋 / 栅栏 / 小径 / 玩家都在同一水平面上
const BANDS_Z := [
	# ⚠ 修复于 2026-11-02：以前这三条被行尾注释吞掉（行内出现 TAB+条目），
	# 导致 BANDS_Z 只剩 13 条、覆盖不连续，_band_base() 对 z∈[-120,-92]∪[-8,120] 全走到
	# 函数末尾的兼容分支（返回最后一条的 16.4）——整张图有 79 m 宽的区域被拉成
	# 一块绝对水平的 16.4 m 台面，这就是「一桶绿」与「横条地形」的真因。
	# 编辑铁律：本数组内每个条目必须占独立一行，行内绝不出现 TAB。
	[-120.0, -92.0, 20.0],   # 0 远景山脊（最高，最远）
	[-92.0, -78.0, 15.6],   # 1 对岸梯田 4
	[-78.0, -66.0, 11.4],   # 2 对岸梯田 3
	[-66.0, -52.0, 7.4],   # 3 对岸梯田 2
	[-52.0, -40.0, 3.8],   # 4 对岸梯田 1
	[-40.0, -26.0, 1.6],   # 5 南岸台（可走4 m 深；与河床落2.5 m = 一道挡墙）
	[-26.0, -16.0, -0.9],   # 6 河床（宽 10 m；距出生19 m，默认视角正对）
	[-16.0, -12.0, 0.4],   # 7a 河岸最低台（贴水，4 m 深）
	[-12.0, -8.0, 1.5],   # 7b 河岸第二级（4 m 深；7a 1.1 m
	[-8.0, 62.0, 2.6],   # 8 村落主台：出生营+ 村落0 m 深；7b 1.1 m
	[62.0, 70.0, 5.6],   # 9  近景梯田 1（南岸往*抬升**，每1.8 m：峡谷两壁都升）
	[70.0, 78.0, 7.4],   # 10 近景梯田 2
	[78.0, 86.0, 9.2],   # 11 近景梯田 3
	[86.0, 94.0, 11.0],   # 12 近景梯田 4
	[94.0, 102.0, 12.8],   # 13 近景梯田 5
	[102.0, 110.0, 14.6],   # 14 近景梯田 6
	[110.0, 120.0, 16.4],   # 15 近景梯田 7（最靠相机，最高）
]
## 河床所在的台地索引（_ground_color / 挡墙 / 水生植物都按它定位）
const RIVER_BAND := 6
## 近景第一级梯田的台地索引（挡墙从这里开始往近处铺）
const NEAR_BAND0 := 10
const RIVER_HALF := 5.6          # 河面半宽（m）
const RIVER_MEANDER_A := 9.5     # 大摆弯幅（m）：~两百多米一个弯
const RIVER_MEANDER_B := 3.2     # 小摆弯幅（m）
const RIVER_MEANDER_F1 := 0.0235 # 大弯频率
const RIVER_MEANDER_F2 := 0.0710 # 小弯频率
const RIVER_Z0 := -26.0
const RIVER_Z1 := -16.0
# 台缘判定：距任意一级边界小于该值就算台缘（不加噪声起伏、按坡面取色）# 必须 BAND_RAMP/2 + 一点余量，否则噪声会把刚做出来的台阶抹圆
const BAND_EDGE_EPS := 2.4
# 台缘石带宽度（米）：从边界朝台地一侧铺这么宽的灰石色
const BAND_RISER_W := 1.2
# 台地爬升带宽度（米）。落差在 BAND_RAMP 米内爬完# 现在3.21.6 个地形网STEP）：4.8 m 落差压在 3.2 m 水平距离# 56° 陡坎，并*跨两行网格顶* —立面因此有自己的一排顶点# 有朝下的面法线，能被太阳照出明暗、能SSAO 咬住，几何上真的是一道坎# 走过的三档（都实拍验过）#   = 6.0 太缓，整片糊成丘陵，读不出层#   = 2.0 落差摊在相邻两行上各降一39°，俯视读成缓坡；
#   = 0.6 立面比一格还窄，网格顶点全落在台面上，立面只剩一quad #     顶点色插—只能靠硬涂石色冒充，实拍被读一条浅灰色小路"# 教训：低多边形地形要"读得出坎"，几何本身必须有斜面，光靠顶点色不行
const BAND_RAMP := 3.2

## 台地边界的网格对位（米）## 地形网格只在 z = -SIZE/2 + k·STEP 上采样（STEP = 2，全是偶数）## BANDS_Z 的边界也全是偶数 **BAND_SHIFT 必须0**，边界正好落在网格行上，
## 一级落差就只占「相邻两行」这一quad。曾经取 1.0（把边界推到两行之间），
## 表面让落差集中在中间一，实际是把每一级落*平摊到两行网格上**
## （每段只26°），45° 俯视一律读成缓—这是连续三版"看不出梯的真正原因## 证据：`_work/w2/scene/` s_stair / t_stair / r_edge* 系列
const BAND_SHIFT := 0.0

## z 所在的台地索引1 = 越界）## 注意：内部一律按 z + BAND_SHIFT 判层，让边界落在网格行之间（BAND_SHIFT 注释）
## 台地边界的 x 向摆动：把「横条」变成自然台地
## 纯按 z 分档时，每一档沿 x 无限延伸，俯视图上就是 17 条严格平行的
## 横带（实测 _work/w2/full/fixed_map.png 就是这样）。荒野没有那样
## 横平竖直的地，边界必须前后错开、犬牙交错。
## 做法：给 z 加一个只随 x 变化的噪声偏移，再进 BANDS_Z 查表。
## 大尺度（~91 m，_n_big 基频 0.011）决定整条台地的大走势，
## 小尺度（~24 m，_n_detail 0.05 x 0.85）负责边缘的齿。
const BAND_WARP_BIG := 8.0      # 大走势摆幅（m）：±8，~百米级弯折
const BAND_WARP_MID := 4.0      # 中尺度摆幅（m）：±4，~三十米级拐弯
const BAND_WARP_SMALL := 2.2    # 边缘齿摆幅（m）：±2.2，~十米级犬牙

func _band_warp(x: float, z: float) -> float:
	# 三个尺度叠加：只用单一尺度时，边界是一条很规则的长斜带（实测上一版像瓦楞铁）。
	var w := _n_big.get_noise_2d(x, 3.7) * BAND_WARP_BIG \
		+ _n_rock.get_noise_2d(x * 1.7, -11.0) * BAND_WARP_MID \
		+ _n_detail.get_noise_2d(x * 4.2, 23.0) * BAND_WARP_SMALL
	# 河道走廊里不摆：水面网格与 _in_river() 仍按直 z 判定，
	# 这里若也摆，河岸会与水面错开（水面出界 / 陆地露出水面）。
	var dz := absf(z - _river_zc(x))
	return w * smoothstep(RIVER_HALF, RIVER_HALF + 9.0, dz)

## 台面色现在按实际高度取档（矿物本身分层），不再按 z
func _band_index(x: float, z: float) -> int:
	# 高处=0（冷灰裸岩），低处=15（最深湿土）：所以要反过来
	return 15 - clampi(int(floor((ground_h(x, z) + 1.4) / 22.4 * 16.0)), 0, 15)

func _band_base(x: float, z: float) -> float:
	return ground_h(x, z)

## 台地剖面（含斜坡过渡）。这是地形高度的主项，直接决读不读得出层## 全部判定都在 zs = z + BAND_SHIFT 空间里做，保证边界落在两个网格行之间## 落差整段落进一格（BAND_SHIFT 注释）
## 地形基座：连续的丘陵与沟谷（取代旧的 17 条 z 分带）
## 旧做法：BANDS_Z 把 240 m 地图切成 17 条严格平行的 z 条带，每条沿 x 无限延伸。
## 即使加了 x 向摆动（_band_warp）俯视图上仍是锯齿状瓦楞铁——因为底层还是一条条台阶。
## 蚀荒地方不长这样，得是连续的丘陵。现在底层就是 fBm，只留河道廊道一个硬约束。
## 台阶、断崖、岩壁那一套代码全保留，但由「真实坡度」驱动，不再靠 z 分档。
func _band_profile(x: float, z: float) -> float:
	# 地形简化（2026-11-03 用户：「减少地面起伏，只设计几个关键节点」）：
	# 只留三个节点——北侧主山脊（130m 大起伏）、河谷下切、缓坡基底。
	# 19m 微丘删除，52m 中坡减半；微起伏 T2（25/11/8m）在 ground_h 里整体停用。
	var h := _n_big.get_noise_2d(x * 0.70 + 191.0, z * 0.70 - 77.0) * 7.5
	h += _n_lake.get_noise_2d(x * 0.173 - 41.0, z * 0.173 + 13.0) * 0.90
	h += 5.2
	# 大地貌：群山 / 盆地（湿盆地成湖）/ 沙漠。放在河谷下切之前，
	# 让河床能从抬高的地形里切下去；出生点 190 m 内 wild=0，这里是空操作。
	h = _macro_apply(x, z, h)
	# 河谷下切（2026-11-03 修「水边无法上岸」）：
	# 旧代码在 |dz| = RIVER_HALF 处用 `h = maxf(h, WATER_Y + 0.45)` 把陆地一次性抬到
	# 水面以上，1.47 m 落差压进 2 m HeightMap 网格 → 57° 直墙，玩家在河床里往前走
	# 等于撞墙（探针实测接触法线 (0.00, 0.54, -0.84) = 57.6° > floor_max_angle）；
	# 把这段换成岸坡缓坡后仍然卡住，探针 v3 定位到真正的原因是**下切过渡带太窄**：
	# smoothstep 的最陡处 = 1.5 × 落差/宽度，而落差是「河床 -1.45 → 丘陵 +2.8~+7」，
	# 4~8 m 的落差被硬压进 8.5 m，最陡 54~60°，照样超过 floor_max_angle。
	# 现在宽度按落差值自适应（3 倍落差 → 最陡正好 0.5 ≈ 27°），并且只向下切不下抬，
	# 落差越大河谷越宽，视觉上反而更像真的河谷。
	var dzr := absf(z - _river_zc(x))
	var bed := -1.45
	var drop := maxf(h - bed, 0.0)
	var carve_w := clampf(drop * 3.0, 9.0, 30.0)
	var carve := (1.0 - smoothstep(RIVER_HALF, RIVER_HALF + carve_w, dzr)) * _river_amp(x)
	h = lerpf(h, minf(h, bed), carve)
	# 湿洼地兜底：不让远处出现深到离谱的坑。
	# 2026-11-06：从 -2.2 放到 -6.0 —— 湿盆地的盆底是 -3.6，湖要有 3 m 以上的水深，
	# 旧下限会把所有湖都夹成 1.8 m 的浅水洼，远远看不出是湖。
	h = maxf(h, -6.0)
	return h
func _band_is_edge(x: float, z: float) -> bool:
	return _slope_tan(x, z) > 0.62

## 河心线：z 随 x 摆动。以前是一条从左贯到右的直线，
## 俯视图上像一道裁纸刀划的口子，一点也不蚀荒。
## 河段的横向跨度（米，围绕 x=0）。超出这半宽的地方河宽与下切一起平滑收敛到 0。
## 为什么要有界：旧实现里河心线只依赖 x，于是它沿 x 向**无限延伸**——在无限世界里
## 玩家往东或往西走，永远在同一条河上，地形出现一条贯穿全图的「条纹」，
## 与「随机群落」直接冲突。河道因此收成出生地附近的一段落差地貌，远处交给丘陵与湖盆。
const RIVER_SPAN := 190.0

## 河段收敛系数：1 = 完整河宽与下切，0 = 这里没有河。
func _river_amp(x: float) -> float:
	return 1.0 - smoothstep(RIVER_SPAN * 0.30, RIVER_SPAN * 0.5, absf(x))

func _river_zc(x: float) -> float:
	var zc := (RIVER_Z0 + RIVER_Z1) * 0.5
	zc += sin(x * RIVER_MEANDER_F1) * RIVER_MEANDER_A
	zc += sin(x * RIVER_MEANDER_F2 + 1.7) * RIVER_MEANDER_B
	return zc

func _in_river(x: float, z: float) -> bool:
	var amp := _river_amp(x)
	if amp <= 0.001:
		return false
	return absf(z - _river_zc(x)) < RIVER_HALF * amp

# ================================================================ 大地貌（2026-11-06）
# 需求：「当前地形不够，应该还有湖泊、沙漠、群山、盆地」。
#
# 三层结构，从粗到细：
#   1) 基底：原有 fBm 丘陵（_band_profile 上半段，保持不动）
#   2) 大地貌：山系 / 盆地 / 沙漠，由 3 个超低频噪声决定「哪里有」
#   3) 细节：山脊 ridged noise、风成沙纹
#
# 为什么用噪声而不是晶格：山系和盆地是**连片**的，不是一格一格的圆点。
# 三个噪声都是世界坐标的纯函数 → 无限延伸、与区块无关、同 seed 逐点可复现。
#
# 出生点保护：wild 在 190→430 m 之间从 0 升到 1。
# 营地半径 112 m 内是绝对平地（教学链），往外先缓坡，再往外才是群山——
# 玩家不会一睁眼站在悬崖边，但走两分钟就能看到山脉压过来。
const WILD_NEAR := 190.0         # 出生点保护内圈（米）：这里大地貌强度 0
const WILD_FAR := 430.0          # 外圈：大地貌完全生效
const MTN_LIFT := 10.0           # 山系整体抬升（米）——只垫山脚，不做大圆包
const MTN_RIDGE := 80.0          # 山脊叠加（米）→ 脊顶最高约 +90 m
const MTN_CRAG := 1.4            # 山体碎岩细节振幅（米，55 m 尺度）
const BASIN_FLOOR_DRY := 1.15    # 干盆地盆底高度（米）
const BASIN_FLOOR_WET := -3.60   # 湿盆地盆底：低于 WATER_Y → 自动成湖
const DUNE_TOP := 2.70           # 沙漠基准面（米，永远在水面之上）
# 台地 / 峡谷（2026-11-06）：两种「地形自己长出来的遗迹」
const MESA_BAND := 24.0          # 台地台阶高度（米）：一级台面 + 一段陡坎
const CANYON_DEPTH := 22.0       # 峡谷最大下切（米）：30 m 时谷壁平均 45°、最陡 67°，是一道走不过去的直壁
const HYDRO_DEPTH := 3.2         # 侵蚀沟最大下切（米）：只做「地表被水理过」的纹理，不做峡谷
const CANYON_CORE := 0.045       # 谷心：|n| 小于此值（噪声单位，实测 |∇n|≈0.0015/m → 谷底半宽约 30 m）
const CANYON_EDGE := 0.140       # 谷缘：|n| 大于此值完全不受影响（约 93 m 到岸顶 → 22 m 深 ≈ 24° 的谷坡）

# ---- 参数域调制（2026-11-07）----
# 同一个 seed 里，「山」不该处处长一个样。用一个 1.5 km 的低频场给次级山系 / 峡谷 /
# 侵蚀沟的「振幅」和「脊线疏密」各乘 0.65~1.35：有的区域山高谷深、冲沟密，
# 有的区域低缓开阔。主脉（spine）不参与——它是全局唯一的「主」，不能被区域性噪声削弱。
const MOD_AMT := 0.35            # 调制幅度：±35%（实测最陡坡 54.2° → 54.7°，可走面不变）
const MOD_WAVE := 1500.0         # 调制场波长（米）

# ---- 主脉山脊（2026-11-06）----
# 为什么加：纯噪声山系只有「一堆山包」，没有主次——俯拍看不出走向，坡坡长得一样。
# 这里在世界坐标上定义一条解析的 S 形主脉：旋转坐标系里 u 沿脉走、v 垂直脉，
# d = v - vc(u) 就是到脉心的有符号距离（米）。主脉一侧缓（d>0，长树、走得上去），
# 一侧陡（d<0，裸岩崖），脚下还有一条顺脉走的河谷。
# 它是解析函数而不是噪声：所以「有一条清晰的主线」这件事是确定性的，换个种子也在。
const SPINE_DIR := Vector2(0.86, 0.51)   # 走向（归一化），约 31°
const SPINE_H := 66.0                    # 脊顶基准高（米，再叠沿脉起伏）
const SPINE_AMP := 26.0                  # 沿脉峰谷起伏（米）
const SPINE_W_CLIFF := 115.0             # 陡崖侧半宽 → 1.5×66/115 ≈ 41°
const SPINE_W_GENTLE := 320.0            # 缓坡侧半宽 → ≈ 17°
const SPINE_RIVER := 355.0               # 河谷到脉心的距离（缓坡侧）
const SPINE_RIVER_W := 46.0              # 河谷半宽（米）
# 主脉走廊：脊线两侧这个范围内，噪声山系几乎全部让位，主脊才是唯一的「主」。
# 实测（2026-11-06 横断面）：不让位时噪声山头在主脊旁边长到 82 m，比主脊（71 m）还高，
# 俯拍又回到「一堆山包」；而且山/盆地交接处会出现 74° 的直壁。
const SPINE_CLEAR := 420.0               # 这个半径内让位满额
const SPINE_FADE := 900.0                # 到这个半径噪声山系完全恢复
const SPINE_CLEAR_AMT := 0.85            # 让位比例：0.85 → 走廊里噪声山头只剩 12 m 级的丘

## 2026-11-22：三座径向圆包已删除，改为一条 **S 形长脊**。高度仍到 136 m（保住雪线），
## 俯视是斜向山脊 + 峰鞍齿列 + 摆动的坡脚，不再是同心圆；山脚离出生点约 360 m。
const RIDGE_CHAINS := [
	{"c": Vector2(-80.0, -360.0), "dir": Vector2(0.98, 0.18),
		"len": 350.0, "wid": 210.0, "h": 136.0},
]
var _massif_on := true         # --massif=0 一键回退（当前只关这条长脊）

# ================================================================ T-023 步4：解析干盆地（f5 沙原）
#
# 为什么另起一套而不是调 n_dune 阈值：沙原要求「sand>0.35 且 wet<0.34」在可玩半径内成立，
# 而 n_dune 在 512 m 窗内从未越过 0.26（三重衰减），把阈值调低只会把整张图染黄。
# 这里用解析椭圆（横向沙丘、长轴垂直于盛行风）+ 封闭盆缘，位置/尺度全部可控。
# 选址（2026-11-21 四轮外移）：出生点 +(320,+250) = 406 m、方位 38°，
# 仍落在 M1/M2/M3 三座山体之间的缺口。原来 +(238,+192)=306 m 时，
# 沙盆/旱原环最近的 t≈1.4 已经压到出生点东侧 60 m，旱原的干色与干沟
# 会扫到出生营地；外移后出生点 t≈2.38，离旱原环 ≥90 m。
const DESERT_C := Vector2(320.0, 250.0)   # 相对出生点（米）
const DESERT_R := Vector2(240.0, 170.0)   # 半轴：x = 垂直风向，y = 顺风向
const DESERT_WIND := Vector2(0.82, 0.57)  # 盛行风（与既有沙丘几何同向）
const DESERT_RIM := 10.0                  # 盆缘抬升（米）：封闭盆地才读得出「盆」
var _desert_on := true         # --desert=0 一键回退（步4 停手线开关）
# ---- 沙漠盆心美术（2026-12-06，DESERT_ART_SPEC）----
# 只改地面 shader 的沙面色与地貌线挂色，不动 worldgen 生成结果（树/石/草/沙漠 t 逐位不变）。
var _desert_art := true        # --desert-art=0 一键回退到改前沙面
var _desert_ripple := true     # --desert-ripple=0 只关风成沙纹
var _desert_band := true       # --desert-band=0 只关粗砂色带
var _desert_base := 0.325      # --desert-base=<x> 沙面基色明度倍率（改前 1.0 = V50 0.98 过曝）
var _desert_tint := Vector3(1.00, 0.81, 1.07)  # 实测反解：压暗后 G/R 要降、B/R 要升，沙才回到 H≈42°
var _desert_gravel := true     # --desert-gravel=0 关砾石带
var _desert_matte := true      # --desert-matte=0 关「去油」（色相收拢 + 砂粒哑光）
## 去油 · 色相收拢量：顶点色的色相斑块在沙面上读成油膜，往单一沙色相拉这么多
const DESERT_HUE_AMT := 0.62
## 去油 · 砂粒幅度（世界空间颗粒，按像素足迹淡出；不是颜色母题，是表面哑光质感）
const DESERT_GRAIN_FINE := 0.085
const DESERT_GRAIN_COARSE := 0.060
## 去油 · 单一沙色相（线性、亮度归一；--desert-hue=r,g,b 覆盖）
var _desert_hue := Vector3(1.200, 0.985, 0.655)
var _desert_dbg := false       # --desert-dbg=1 把 dcore/坡度/像素足迹打到颜色上
## 带内覆盖率（坡脚/洼地带里铺到这么满；带外 weight=0，整体仍是 cover_rules 的 desert.gravel）
const DESERT_GRAVEL_BAND_COVER := 0.60
## 砾石材质乘子：与沙面压暗同比例（沙面 ×0.347 后，砾石原色板会比沙亮）
const DESERT_GRAVEL_TINT := Color(0.52, 0.48, 0.43)
var _cover_gravel_meshes := {}          # key -> Mesh（共享）
var _cover_gravel_mat: Material = null
var _mine_scree := true        # --mine-scree=0 关矿区矿渣/土痕层
var _mine_scree_dbg := false  # --mine-scree-dbg=1 每层刷一个纯色，诊断用
var _mine_scree_grey := false # --mine-scree-grey=1 中性灰材质，量光强系数用
var _cover_scree_meshes := {}           # key -> Mesh（共享）
var _cover_scree_mat: Material = null
## 矿渣材质乘子：矿区地面被 shader 强制成浅灰裸岩，矿渣原色板（锈/铁/煤）按
## 「光强 × 反照率」算出来应该很暗，实拍却比沙面还亮 —— 顶点色在这条材质链上
## 实际被放大约 5 倍（中性灰参照实测：反照率 0.214 → 显示 0.21，光强系数 ≈1.0/1.0/0.6）。
## 这里按实测反解乘子，把矿渣压回「深锈/铁/煤」。sRGB 口径（Godot 内部转线性）。
## 矿渣校色（sRGB 口径）：顶点色在这条材质链上被放大约 5 倍，且世界光偏黄。
## 2026-12-06 复调：蓝通道从 0.67 降到 0.55 —— 煤/铁这些中性色渣块在旧乘子下
## 实拍读成蓝灰色石头（放进暖色矿尘里很跳），锈色渣块基本不受影响。
const MINE_SCREE_TINT := Color(0.45, 0.40, 0.55)
## ---- 矿区地面纹理层（2026-12-06）----
## 改前：床与床之间是浅灰裸岩平面（V≈0.78），矿渣床读成一块块散在白地上的铁板。
## 现在：按 `_mine_field` 掩膜把裸岩换成矿尘底色（与碎屑簇同色），
## 明度三档挂地貌线（洼地/集水线 D、平地 F、脊线 L），掩膜外仍是裸岩。
var _mine_ground := true       # --mine-ground=0 回退到改前的浅灰裸岩
var _mine_field_dbg := false  # --mine-field-dbg=1 把掩膜/凹度刷到颜色上，诊断用
var _mine_mask_tex: Array = []          # [铁矿 ImageTexture, 煤矿 ImageTexture]
var _mine_mask_rect: Array = []         # [Vector4, Vector4]（xy 原点, zw 1/边长）
const MINE_MASK_RES := 128
## 矿尘底色（线性反照率）：按「显示 V≈0.42 / S≈0.5 / H≈33°」反解，
## 与碎屑簇的锈/铁/煤同族但更暗一档 —— 碎屑浮在矿尘上，不是板压在白地上。
const MINE_FINES_COL := Vector3(0.060, 0.036, 0.020)
## 矿尘上的碎屑颗粒：两档世界空间（4 cm / 13 cm），按像素足迹淡出。
const MINE_GRAIN_FINE := 0.14
const MINE_GRAIN_COARSE := 0.10
var _desert_lee := 1.0         # --desert-lee=<0..1> 背风面压暗量（1 = 满 D 档 0.58）

## 归一化椭圆半径 t：t<1 = 盆内，t<0.30 = 盆心。
## 边界用 0.09 的 t 抖动（≈±20 m）打散，免得盆地边缘是一条解析椭圆线。
func _desert_t(x: float, z: float) -> float:
	var dx := x - SPAWN_XZ.x - DESERT_C.x
	var dz := z - SPAWN_XZ.y - DESERT_C.y
	if absf(dx) > 430.0 or absf(dz) > 430.0:
		return 9.0
	var dv := dx * DESERT_WIND.x + dz * DESERT_WIND.y     # 顺风
	var du := -dx * DESERT_WIND.y + dz * DESERT_WIND.x    # 垂直风
	var t := sqrt((du / DESERT_R.x) * (du / DESERT_R.x) + (dv / DESERT_R.y) * (dv / DESERT_R.y))
	if _n_dune2 != null:
		t += 0.09 * _n_dune2.get_noise_2d(x * 0.008, z * 0.008)
	return t


## 干旱度 0..1 —— f5 沙原的唯一来源（不再用 _macro_masks().z）。
## wet_pre = 加干旱项之前的湿度（见 _quick_wet_base）。
## 三个因子：
##   1) 椭圆内（m），盆心满额；
##   2) 湿度闸门——沙原不与湿沼贴脸（湿沼要求 wet ≥ 0.72）；
##   3) 高度闸门——沙只铺在盆底（≤16 m）。实测盆地东北缘咬进 M3 山脚，
##      不加这条沙会顺山坡爬到 80 m 的裸岩上（h 在采样里最高 79.97）。
func _barren_at(x: float, z: float, h: float, wet_pre: float) -> float:
	if not _desert_on:
		return 0.0
	var t := _desert_t(x, z)
	if t >= 1.0:
		return 0.0
	var m := 1.0 - smoothstep(0.0, 1.0, t)
	return smoothstep(0.24, 0.50, m) \
		* (1.0 - smoothstep(0.42, 0.55, wet_pre)) \
		* (1.0 - smoothstep(14.0, 22.0, h))


## 山体的绝对高度场（米）：2026-11-22 起不再用同心圆，而是一条**定向长脊**。
## 俯视是斜向山脊 + 峰鞍齿列 + 摆动的坡脚；出生点 340 m 外，不会被抬升。
func _massif(x: float, z: float) -> float:
	if _n_macro == null:
		return 0.0
	var best := 0.0
	for ci in RIDGE_CHAINS.size():
		var ch: Dictionary = RIDGE_CHAINS[ci]
		var c: Vector2 = ch["c"]
		var dir: Vector2 = ch["dir"]
		var perp := Vector2(-dir.y, dir.x)
		var rx := x - SPAWN_XZ.x - c.x
		var rz := z - SPAWN_XZ.y - c.y
		var u := rx * dir.x + rz * dir.y
		var v := rx * perp.x + rz * perp.y
		# 脊线自身弯曲：俯视是 S 形长脊，不是一条笔直的长条。
		v -= 55.0 * sin(u / 240.0) + 22.0 * sin(u / 95.0 + 1.2)
		var wid: float = float(ch["wid"])
		# 坡脚摆动：俯拍能看到山脚一进一出，而不是一条光滑平行线。
		wid *= 1.0 + 0.22 * _n_macro.get_noise_2d(u * 0.004 + ci * 37.0, v * 0.004 + 41.0)
		var along := absf(u) / float(ch["len"])
		var across := absf(v) / wid
		if along >= 1.0 or across >= 1.0:
			continue
		var endw := 1.0 - smoothstep(0.65, 1.0, along)
		# 线性横剖面：脊顶是尖脊，不是圆拱；俯视不会再出现一条「平地色」的圆顶槽。
		var prof := 1.0 - clampf(across, 0.0, 1.0)
		var crest: float = float(ch["h"]) * prof * endw
		# 沿脊齿列：峰—鞍—峰，只在近脊顶生效，雪线不会是一条直线。
		if _n_ridge != null:
			var tooth := smoothstep(0.55, 0.98, prof) * endw
			if tooth > 0.002:
				crest += (_ridge01(u * 0.0034 + ci * 13.0, v * 0.020) - 0.5) * 26.0 * tooth
		# 坡面侵蚀支沟：在坡中段切出浅 V，让等高线有弯折（不影响脊顶和坡脚）。
		if _n_ridge != null:
			var gull := smoothstep(0.25, 0.55, across) * (1.0 - smoothstep(0.72, 0.95, across))
			if gull > 0.002:
				crest -= 5.5 * (_ridge01(u * 0.008 + 23.0 + ci * 7.0, v * 0.008) - 0.5) * gull * endw
		best = maxf(best, crest)
	return best

## 出生点安抚因子：0 = 原始地形，1 = 大地貌完全生效
## 2026-11-06：出生点挪进山里试看，安抚关掉——否则山在出生点周围 190 m 内会被
## 直接抹成平地（wild=0），「出生在山里」就只剩一圈远处的山影。
const SPAWN_SOOTHE := false
const SPAWN_PAD_R := 62.0      # 出生点平地半径（米，边界用噪声打散）
const SPAWN_PAD_FADE := 30.0   # 平地到自然坡的过渡带
const SPAWN_PAD_Y := 36.9      # 平地标高（当前固定出生点地面 36.91 m）
func _spawn_pad(x: float, z: float, h: float) -> float:
	var d := Vector2(x, z).distance_to(SPAWN_XZ)
	# 远场直接返回：pr 最大 = SPAWN_PAD_R + 14，w 在 d > pr + FADE 时已严格为 0。
	# 省掉一次 _n_macro 噪声；判定结果与继续走完 lerpf(h, ..., 0) 完全一致。
	if d > SPAWN_PAD_R + 14.0 + SPAWN_PAD_FADE:
		return h
	var pr := SPAWN_PAD_R
	if _n_macro != null:
		pr += 14.0 * _n_macro.get_noise_2d(x * 0.020 + 151.0, z * 0.020 - 73.0)
	var w := 1.0 - smoothstep(pr, pr + SPAWN_PAD_FADE, d)
	if w <= 0.002:
		return h
	return lerpf(h, SPAWN_PAD_Y, w)
func _wild_amt(x: float, z: float) -> float:
	if not SPAWN_SOOTHE:
		return 1.0
	return smoothstep(WILD_NEAR, WILD_FAR, Vector2(x, z).distance_to(SPAWN_XZ))

## 三种大地貌的强度（0..1）：x = 山系，y = 盆地，z = 沙漠。
## 山与盆地互斥（谁强谁说话），沙漠让位于前两者——否则沙丘会把山脚抹平。
## 返回值已经乘过出生点 wild 因子。
func _macro_masks(x: float, z: float) -> Vector3:
	if _n_macro == null or _n_basin == null or _n_dune == null:
		return Vector3.ZERO
	var w := _wild_amt(x, z)
	if w <= 0.001:
		return Vector3.ZERO
	var m := smoothstep(0.18, 0.78, _n_macro.get_noise_2d(x, z))
	var b := smoothstep(0.20, 0.76, _n_basin.get_noise_2d(x + 413.0, z - 271.0))
	var d := smoothstep(0.26, 0.70, _n_dune.get_noise_2d(x - 731.0, z + 529.0))
	# 山 / 盆地互斥。旧写法 `if m > b: b *= 1-m else: m *= 1-b` 是硬切换：
	# 两者都接近 1 时，胜者瞬间从 0.04 跳到 0.95，地面出现一条垂直断面
	# （2026-11-06 实测 (2067,939) 1 m 内高差 41 m，截图里是「竖立栅栏」）。
	# 现在取「较大值 × 连续主导系数」：差值落在过渡带里各分一半，山脚会摊成缓坡。
	# 过渡带宽度（2026-11-06 二次修正）：±0.06 在噪声梯度陡的地方只有十几米宽，
	# 70 m 的山体摊在 15 m 上 → 实测 74° 直壁（横断面 t=-350 处）。±0.38 约 120 m 宽，
	# 同落差摊成 ~30° 的山脚。
	var hi := maxf(m, b)
	var t := smoothstep(-0.38, 0.38, m - b)
	m = hi * t
	b = hi * (1.0 - t)
	d *= 1.0 - hi
	return Vector3(m, b, d) * w

## 山脊：1 - |noise| 的倍频累加。值域 0..1，脊线处趋近 1。
## 归一化除以权重和，保证无论几层都落在 0..1，方便直接乘振幅。
func _ridge01(x: float, z: float) -> float:
	if _n_ridge == null:
		return 0.0
	var n := 0.0
	var tot := 0.0
	var f := 1.0
	var a := 1.0
	for i in range(2):
		var v := _n_ridge.get_noise_2d(x * f, z * f)
		# 尖角磨圆（2026-11-06）：|n| 在零线处是一个折点（曲率无穷），
		# 山脊与山谷的转折读成「刀背 / 折纸」，俯拍就是一条条硬折线。
		# sqrt(n²+ε) 把折点换成半径约 14 m 的圆角：脊线位置、峰高基本不变，
		# 只是转折处不再是几何上的一条硬线。
		n += (1.0 - sqrt(v * v + 0.0009)) * a
		tot += a
		f *= 2.07
		a *= 0.32
	return n / tot

## 主脉中心线：v = vc(u)。520 m 的大弯 + 190 m 的摆动 → S 形。
func _spine_vc(u: float) -> float:
	return 150.0 * sin(u / 520.0) + 55.0 * sin(u / 190.0 + 1.7)

## 主脉的山体贡献：x = 加高（米），y = 河槽强度 0..1，z = 到河线的距离（米，做宽谷底用）。
## 剖面用 1-smoothstep(0..1, |d|/w)：脊线处导数 0（脊顶是圆的，不是刀尖），
## 半腰最陡（1.5·h/w），到脚正好归零，和周围地形接得平。
func _spine(x: float, z: float) -> Vector3:
	if _n_macro == null:
		return Vector3.ZERO
	var u := x * SPINE_DIR.x + z * SPINE_DIR.y
	var v := -x * SPINE_DIR.y + z * SPINE_DIR.x
	var d := v - _spine_vc(u)
	var crest_h := SPINE_H + SPINE_AMP * _n_macro.get_noise_2d(u * 0.0016, 733.0)
	var w := SPINE_W_GENTLE if d >= 0.0 else SPINE_W_CLIFF
	if d >= 0.0:
		# 次级山棱：缓坡侧的坡脚沿脉摆动 ±30%（脊线不动，只有坡脚进出）。
		# 俯拍就是主脊上一道道伸出来的支棱，而不是一条光滑的长条。
		w *= 1.0 + 0.30 * _n_macro.get_noise_2d(u * 0.0032 + 911.0, 617.0)
	var prof := 1.0 - smoothstep(0.0, 1.0, clampf(absf(d) / w, 0.0, 1.0))
	# 2026-11-22：主脊也加峰鞍齿列，避免从出生点看是一条光滑圆弧坡。
	# 只在近脊顶生效（prof>0.55），出生点在 prof≈0.43，不会被抬升。
	if _n_ridge != null:
		var tooth := smoothstep(0.55, 0.98, prof)
		if tooth > 0.002:
			crest_h += (_ridge01(u * 0.0075, d * 0.030) - 0.5) * 18.0 * tooth
	var add := crest_h * prof
	# 河谷线：顺着脉走、自己再摆一点；只在低处切（见 _macro_apply 里的 h 门限）
	var rline := SPINE_RIVER + 60.0 * sin(u / 260.0 + 0.8)
	var rv := 1.0 - smoothstep(SPINE_RIVER_W * 0.35, SPINE_RIVER_W, absf(d - rline))
	return Vector3(add, rv, absf(d - rline))

## 到脉心的有符号距离（米）：d>0 缓坡侧，d<0 陡崖侧。配色/散布要按两侧分开。
func _spine_d(x: float, z: float) -> float:
	return -x * SPINE_DIR.y + z * SPINE_DIR.x - _spine_vc(x * SPINE_DIR.x + z * SPINE_DIR.y)

## 山系强度（已扣掉主脉走廊的让位）。几何、配色、散布必须共用这一份，
## 否则「这里是哪座山」在三处答案不一样。
func _mtn_amt(x: float, z: float, mk: Vector3) -> float:
	return mk.x * (1.0 - _spine_yield(x, z))

## 主脉走廊系数（0..1）：主脊两侧噪声山系让位的比例。
## 与几何同一份判据——_macro_apply 用它压山系，配色/散布用 _mtn_amt 复用它。
func _spine_yield(x: float, z: float) -> float:
	return (1.0 - smoothstep(SPINE_CLEAR, SPINE_FADE, absf(_spine_d(x, z)))) * SPINE_CLEAR_AMT

## 盆地是湿是干。同一套噪声既决定盆底高度（_macro_apply），
## 也决定文明选址（湿 → 湖岸，干 → 陷落的城），不能各写一份。
func _basin_wet(x: float, z: float) -> float:
	if _n_basin == null:
		return 0.0
	return smoothstep(-0.18, 0.30, _n_basin.get_noise_2d(x + 91.0, z - 137.0))

## 台地选区的原始场（0..1）。留一个裸函数是因为盘山路要用它求「离台缘几米」，
## 再用 _mesa_sel 包一层阈值。
func _mesa_sn(x: float, z: float) -> float:
	if _n_basin == null:
		return 0.0
	return _n_basin.get_noise_2d(x * 1.9 + 517.0, z * 1.9 - 233.0) * 0.5 + 0.5

## 台地选区：一块低频噪声的等值块。
## 2026-11-06：原来用接近硬阈值的窄过渡带（0.54~0.58），方山顶是一整块被抬起来、
## 四周是崖；但落到山腹里就变成「山坡上突然插一块平台 + 一圈直壁」，是畸形的主因。
## 现在过渡带放到 0.48~0.62，台缘变成 30~60 m 的陡坡（走得上去），
## 方山读起来还是方山，只是不再是垂直的切面。
func _mesa_sel(x: float, z: float) -> float:
	# 边缘过渡带（2026-11-06 放宽 0.54~0.58 → 0.48~0.62）：
	# 原来的阈值只有 0.04 个噪声单位宽，落到地面上约 10 m，8~30 m 的落差
	# 全压在这 10 m 里 → 台缘是一道垂直直壁，玩家上不去，也是「曲线畸形」的一大来源。
	return smoothstep(0.48, 0.62, _mesa_sn(x, z))

## 台面高度：整片台地共用同一个水平面（8 m 一级量化），所以台顶是真的平，
## 不是「近似平」。用超低频噪声给高度，同一块台地上几乎不变；
## 不能拿当地 h 去 quantize——那会把坡度量化成梯田，台面只有十几米宽。
func _mesa_level(x: float, z: float) -> float:
	if _n_macro == null:
		return 32.0
	var lv := 32.0 + 10.0 * _n_macro.get_noise_2d(x * 0.42 + 91.0, z * 0.42 - 47.0)
	return 8.0 * roundf(lv / 8.0)

## 台地量（0..1）：山脚那一圈（山体 mask 0.18~0.55，高度 10~34 m）。
## 2026-11-06 收窄两次：原来山体 mask 到 0.86、高度到 64 m 都算，台地会一路插到山腹/近顶，
## 把山坡削成大平台（俯拍就是一块贴在坡上的灰色薄饼）。现在只留在山脚，山顶交给山脊与层理。
## 为什么不在这里算坡度：台面坡度天然是 0，坡度判据是结果不是前提；
## 反过来先判坡度会与 _macro_apply 互相递归（_slope_deg → ground_h → _macro_apply）。
func _mesa_amt(x: float, z: float, h: float, mk: Vector3) -> float:
	if mk.x < 0.18 or mk.x > 0.55:
		return 0.0
	var sel := _mesa_sel(x, z)
	if sel <= 0.001:
		return 0.0
	var band := smoothstep(0.20, 0.34, mk.x) * (1.0 - smoothstep(0.42, 0.55, mk.x))
	var hb := smoothstep(10.0, 16.0, h) * (1.0 - smoothstep(26.0, 34.0, h))
	return band * hb * sel

## 峡谷谷线：超低频噪声的零等值线。返回 0（谷外）..1（谷心）。
## 用零等值线而不是噪声脊：脊是「一道山梁」，零线才是「一条沟」。
func _canyon_line(x: float, z: float) -> float:
	if _n_canyon == null:
		return 0.0
	return 1.0 - smoothstep(CANYON_CORE, CANYON_EDGE, absf(_n_canyon.get_noise_2d(x, z)))

## 水系（侵蚀）场：0 = 谷线上，越大越远离沟。
## 为什么不是真的流水模拟：ground_h 必须是纯函数，而流量累积要遍历整张高程网格，
## 无限流式世界做不到。这里用「两级谷线取并集 + 域扭曲」近似树枝状水系：
##   · 大尺度（~1.1 km）一条主沟；
##   · 小尺度（×3.1）生出支沟；
##   · 两级取 minf = 并集，支沟可以直接汇进主沟；
##   · 先把坐标按另一个低频噪声推 210 m，谷线就会蜿蜒、分叉，而不是同心圈。
func _hydro_val(x: float, z: float) -> float:
	if _n_hydro == null:
		return 1.0
	var wx := x + _n_hydro.get_noise_2d(x * 0.31 + 17.0, z * 0.31 - 51.0) * 210.0
	var wz := z + _n_hydro.get_noise_2d(x * 0.31 - 83.0, z * 0.31 + 29.0) * 210.0
	var main := absf(_n_hydro.get_noise_2d(wx, wz))
	var tri := absf(_n_hydro.get_noise_2d(wx * 3.1 + 411.0, wz * 3.1 - 271.0))
	return minf(main, tri)

## 参数域调制系数 0.65..1.35（1.5 km 周期）。
## 乘在次级山脊振幅、山脊频率、峡谷下切、侵蚀沟深上：同一张地图里，
## 这一带的山比隔壁更高更碎、或更低更圆，地形因此不再是「一套参数复制到底」。
func _terrain_mod(x: float, z: float) -> float:
	if _n_mod == null:
		return 1.0
	return 1.0 + _n_mod.get_noise_2d(x, z) * MOD_AMT

## 群落化微地形（2026-11-21 四轮）：
##   · 草原/密林仍走原来的基底 + 细节，不再全局加丘陵——那会把出生点选点挪走
##     （实测 spawn 从 1846,1312 跳到 1922,1334，trees=40 基线也跟着变）；
##   · 旱原：在 `_macro_apply` 的盆缘环里单独做 2 m 级起伏与干沟（见该处）；
##   · 高山/雪线：在 `_macro_apply` 末尾按最终高度加平台阶/风痕（见该处）。
## 结论：群落化地形只做「沙漠/旱原/高山/雪线」这四个本来就没有既有微地形的群落，
## 草原与密林保持第三轮基线不动。

## 群落微地形「平地概率」遮罩（2026-11-21 六轮）：
## 用 ~90 m 的 _n_big 错位采样划片区，约 40% 面积完全平、30% 过渡、30% 保留原起伏。
## 四个新地形层（旱原/高山台阶/雪脊/沙丘细纹）都乘这个权重；基础丘陵不动，
## 所以出生点和树位不受影响。
func _relief_flat_w(x: float, z: float) -> float:
	if _n_big == null:
		return 1.0
	var q := 0.5 + 0.5 * _n_big.get_noise_2d(x + 617.0, z - 409.0)
	return smoothstep(0.40, 0.70, q)

## 把大地貌叠到基底高度上。盆地 → 山系 → 沙漠 → 台地 → 峡谷 → 侵蚀。
func _macro_apply(x: float, z: float, h: float) -> float:
	var mk := _macro_masks(x, z)
	# 区域性强弱：只作用于次级地貌（主脉不参与，见 MOD_AMT 注释）
	var mod := _terrain_mod(x, z)
	# 主脉是解析函数：即使这一带噪声山系为 0，它也要在——「有主有次」里的主。
	var sp := _spine(x, z)
	# T-023 步2：三座解析山体（绝对高度场）。先算出来只为了改下面的早退条件——
	# 山体落在大地貌 mask 全 0、主脉也让开的地方，早退会把整座山吞掉。
	var mh := _massif(x, z) if _massif_on else 0.0
	# T-023 步4：解析干盆地。先算出来只为了改早退条件——沙盆落在三座山体之间、
	# 大地貌 mask 全 0 的缺口里，早退会把整块盆吞掉。
	var dt := _desert_t(x, z) if _desert_on else 9.0
	# 主脉走廊：脊线两侧 420 m 内噪声山系让位 85%，主脊才是唯一的「主」。
	# 越靠脊线让得越多；900 m 外完全恢复（外面才是次级群山）。
	var yield_amt := _spine_yield(x, z)
	if yield_amt > 0.001:
		mk.x *= 1.0 - yield_amt
	if mk.x <= 0.002 and mk.y <= 0.002 and mk.z <= 0.002 and mh <= 0.002 and sp.x <= 0.02 and sp.y <= 0.002 and sp.z >= 120.0 and dt >= (1.52 if _spawn_picking else 1.86):
		return h
	# 盆地：把地表拉向盆底。盆底高度由另一个低频噪声决定干/湿，
	# 湿盆地的盆底压到水面以下，水面网格会自动填成湖（不需要单独的湖系统）。
	if mk.y > 0.002:
		var wet := _basin_wet(x, z)
		h = lerpf(h, lerpf(BASIN_FLOOR_DRY, BASIN_FLOOR_WET, wet), mk.y)
	# 山系：真实山体是「凹形坡」——山脚碎石坡缓、山腹陡、脊顶收尖。
	# 只乘 r^1.45 会得到一个圆锥/沙丘；这里把「裙（shelf）」和「脊（crest）」拆开：
	# 山脊压尖仍然用幂函数，山谷则由 shelf 抬高成鞍部，整片山才是一个「山体」。
	if mk.x > 0.002:
		# 山体两项夹在 0.70~1.18：直接用 1.35 时实测最陡坡从 48° 抬到 54.7°、
		# 可走面从 87.5% 掉到 86.4%，山腹会出现走不上去的碎坎。夹一下仍有明显区域差。
		var mmod := clampf(mod, 0.70, 1.18)
		# 脊线疏密也吃调制：强区 0.89 倍波长（山脊更密）、弱区 1.08 倍（更舒展）
		var rf := 1.0 + (mmod - 1.0) * 0.45
		var r := _ridge01(x * rf, z * rf)
		# 可走性（2026-11-06）：指数 1.70 → 1.30。1.70 让山腹到脊顶的坡度几乎翻倍，
		# 探针量出山里 24% 的面积 > 50°（玩家 floor_max_angle），等于整座山是墙。
		# 1.30 保留「脊顶收尖」的轮廓，但把最陡的一段压到能走；峰高从 ~98 m 降到 ~84 m。
		var crest := pow(r, 1.30)
		var shelf := (1.0 - crest) * smoothstep(0.0, 0.55, mk.x) * 0.42
		h += mk.x * (MTN_LIFT * mk.x + MTN_RIDGE * (crest + shelf * 0.35)) * mmod
		# 岩层台阶：每 16 m 一道、振幅 1.1 m，只在高处生效。
		# 2026-11-06 放宽：12 m/1.6 m 在 30° 的山坡上等于每 12 m 补一道 20° 坎，
		# 和主坡叠起来就顶到玩家的 50° 上限，走起来一路被顶。
		# 这是「山」和「沙丘」最大的观感差别——水平的沉积层，而不是连续曲面。
		var band := 16.0
		# 层界面（2026-11-06）：旧写法拿 h 直接取模 → 层界线是水平等高线，
		# 围着每个山头画成一圈圈同心圈（俯拍像梯田/洋葱）。真实沉积层是斜插的：
		# 把「高度 + 一个方向的线性倾斜」当层坐标，层界线就沿固定走向斜穿整座山。
		# 0.30*x - 0.18*z → 层面向西南倾约 19°。
		var bed := h + x * 0.30 - z * 0.18
		var fh := fposmod(bed, band) / band
		h -= smoothstep(0.62, 1.0, fh) * 1.1 * smoothstep(12.0, 26.0, h)
		# 碎岩 + 冲沟：冲沟只在 18 m 以上切，山脚保持完整，不然整座山像被刨过。
		# 2026-11-06（用户：「减少小坡度的频率，大批量的大坡度」）：旧配方两样都落在
		# 「一步的尺度」上——碎岩 25 m 波长 × 2.4 m、冲沟 9 m 波长 × 2.6 m 深，
		# 整面山坡被切成一坡小鼓包和小沟，走两步就被顶一下。现在把两者都放大：
		#   碎岩 25 m → 55 m、2.4 → 1.4 m；冲沟 9 m → 29 → 45 m、2.6 → 1.4 → 1.0 m。
		# 山形本身（crest 100 m 级、峡谷、水系沟）不动——那才是要读的「大坡度」。
		if _n_m25 != null:
			h += mk.x * _n_m25.get_noise_2d(x * 0.45, z * 0.45) * MTN_CRAG * mod
			# 冲沟（2026-11-06 二次调）：29 m 的密沟在俯拍里是一整片「搓衣板」，
			# 改成 45 m、1.0 m，并用 smoothstep 去掉 max(0,n) 的折痕（那圈硬线就是折痕）。
			var gul := smoothstep(0.02, 0.62, _n_m25.get_noise_2d(x * 0.55 + 71.0, z * 0.55 - 19.0))
			h -= mk.x * gul * 1.0 * smoothstep(18.0, 45.0, h) * mod
	# 沙漠：真实沙丘是「缓迎风坡 + 陡落沙面」的不对称剖面，不是对称正弦包。
	# 用 fposmod 造锯齿：0→0.80 缓升，0.86→1.0 急降；再叠 118 m 的大沙丘群与 7 m 细纹。
	if mk.z > 0.002:
		var wob := _n_dune2.get_noise_2d(x, z) * 13.0
		var u := (x * 0.82 + z * 0.57) + wob
		var f := fposmod(u / 64.0, 1.0)
		var prof := smoothstep(0.0, 0.80, f) * (1.0 - smoothstep(0.86, 1.0, f))
		var u2 := (x * 0.62 - z * 0.78) + _n_dune2.get_noise_2d(x + 411.0, z - 271.0) * 40.0
		var big := smoothstep(0.15, 0.85, sin(u2 / 118.0 * TAU) * 0.5 + 0.5) * 4.2
		var micro := sin((x * 0.94 + z * 0.34) * 0.55) * 0.10
		var sand_h := DUNE_TOP + prof * 5.2 + big + micro
		h = lerpf(h, maxf(sand_h, WATER_Y + 1.0), mk.z)
	# 台地：整片吸附到同一个绝对水平面（_mesa_level），台顶才是真的平。
	# 不能拿当地 h 去 quantize——那只会把坡度切成台阶（梯田），台面窄得只有十几米。
	# 边缘陡不陡由 _mesa_sel 的过渡带 + 下面 mw 的落差上限共同决定：
	# 只有当地面离台面 10~22 m 以内才会被吸上去，超出就干脆不抬——
	# 免得在山坡上凭空立起一块三十米高的柱状平台。
	var ma := _mesa_amt(x, z, h, mk)
	if ma > 0.002:
		var lvl := _mesa_level(x, z)
		var mw := smoothstep(0.05, 0.95, ma) * (1.0 - smoothstep(10.0, 22.0, absf(h - lvl)))
		if mw > 0.002:
			h = lerpf(h, lvl, mw)
	# 峡谷：沿谷线下切，U 形——谷心最深、谷缘归零。
	# 只在山里切（mk.x），也只切 h>10 的地方：平原与湖面被这条线划一道沟会很莫名其妙。
	var cl := 0.0
	if mk.x > 0.02 and h > 10.0:
		cl = _canyon_line(x, z)
		if cl > 0.002:
			# 山越强切得越深（山脚的谷是浅溪，山腹的谷是峡谷）。
			# 下切量按 h 逐步加满：谷口（h≈12）只切几米，山腹（h≈24 以上）切满 30 m，
			# 这样峡谷出口是渐收的喇叭，而不是突然断掉的一条沟。
			var cw := smoothstep(0.15, 0.55, mk.x)
			h -= CANYON_DEPTH * cl * cw * smoothstep(10.0, 24.0, h) * mod
			# 谷底留一条干地：切穿水线会变成一条内陆运河，既不像峡谷也不像河。
			h = maxf(h, WATER_Y + 1.2)
	# 侵蚀（水力）层：山坡上的汇水浅沟。
	# 归属于「大地貌」这一层，因为它只在有起伏的地方生效：
	# 平原不切（水会漫过去），台顶不切（祭坛要保住平），峡谷里不再叠（它已经是最深的一条）。
	if _n_hydro != null and h > 8.0:
		var wild := _wild_amt(x, z)
		if wild > 0.01:
			var chan := 1.0 - smoothstep(0.010, 0.090, _hydro_val(x, z))
			if chan > 0.002:
				chan *= wild * smoothstep(8.0, 26.0, h) * (1.0 - 0.80 * cl) * (1.0 - ma)
				if chan > 0.002:
					h -= HYDRO_DEPTH * chan * mod
					h = maxf(h, WATER_Y + 0.8)
	# 主脉放在最后：台地/峡谷/侵蚀都是「附在山上的细节」，先让它们算完，
	# 再由主脉统一抬起——脊形不会被台地削平、也不会被峡谷切开。
	h += sp.x
	if sp.z < 120.0:
		# 宽谷底：河槽两侧 120 m 内往水面压，压出平底才是「山谷」而不是刀切的沟。
		# 半宽 45 m 内压满、120 m 归零：再宽就把整条缓坡的下半截也压平了（实测 150 m 时缓坡只剩一半）。
		var vf := 1.0 - smoothstep(45.0, 120.0, sp.z)
		if vf > 0.002:
			h = minf(h, lerpf(h, WATER_Y + 0.6, vf * 0.90))
		if sp.y > 0.002:
			# 河槽。谷底已经压平，这里只需切最后两米。
			var rw := sp.y * (1.0 - smoothstep(16.0, 30.0, h - WATER_Y))
			if rw > 0.002:
				h = lerpf(h, WATER_Y - 1.8, rw * 0.92)
	# T-023 步4：解析干盆地放在山体之前、其它细节之后——
	# 沙面必须是平整的横向沙丘场，不能被台地/峡谷/侵蚀沟切开（沙丘上没有冲沟）。
	if dt < 1.52:
		# 干盆底：盆内与盆缘不许留水。实测盆缘外 200 m 有一处 100×120 m 的小湖
		# （t≈1.2），沙缘离它只有 108 m，G3 要 ≥120。这里把 t<1.48 的地面抬到水面上，
		# 湖的内半边自然变干滩；1.26~1.48 用平滑过渡，避免在盆缘切出一道直线陡坎。
		var dry_floor := WATER_Y + 0.45
		if h < dry_floor:
			h = lerpf(h, dry_floor, 1.0 - smoothstep(1.26, 1.48, dt))
		# 盆缘：t 0.85~1.10 抬 10 m。闭合的盆才读得出「盆」，也让沙原有一道天然边界。
		h += DESERT_RIM * smoothstep(0.85, 0.97, dt) * (1.0 - smoothstep(1.02, 1.30, dt))
		var dm := 1.0 - smoothstep(0.0, 1.0, dt)
		if dm > 0.002:
			var wob := _n_dune2.get_noise_2d(x, z) * 13.0
			var u := (x * DESERT_WIND.x + z * DESERT_WIND.y) + wob
			var f := fposmod(u / 64.0, 1.0)
			var prof := smoothstep(0.0, 0.80, f) * (1.0 - smoothstep(0.86, 1.0, f))
			var u2 := (x * 0.62 - z * 0.78) + _n_dune2.get_noise_2d(x + 411.0, z - 271.0) * 40.0
			var big := smoothstep(0.15, 0.85, sin(u2 / 118.0 * TAU) * 0.5 + 0.5) * 4.2
			var micro := sin((x * 0.94 + z * 0.34) * 0.55) * 0.10
			var sand_h := DUNE_TOP + prof * 5.2 + big + micro
			# 0.12 的过渡只有 ~20 m：盆内不允许留水（t 0.74~0.87 处有原湖沼残水，
			# 过渡带太长会把它留在盆里，沙缘离水只剩 28 m，违反 G3 的 ≥120 m）。
			h = lerpf(h, maxf(sand_h, WATER_Y + 1.0), smoothstep(0.0, 0.12, dm))
	# 旱原盆缘（2026-11-21 四轮）：t 1.02~1.72 是沙盆外的过渡环。
	# 干盆中心四轮外移到 +(320,250)：出生点 (1846,1312) 的 t≈2.38，离旱原环 ≥90 m。
	# 一开始中心在 +(238,192)、环铺到 1.88，出生点 t≈1.79，正好被旱原的干色/干沟
	# 扫到，spawn 从 1846,1312 跳到 1922,1334，trees=40 基线也跟着没了。
	if dt >= 1.02 and dt < 1.72 and not _spawn_picking:
		var sw := smoothstep(1.02, 1.16, dt) * (1.0 - smoothstep(1.56, 1.72, dt))
		if sw > 0.002:
			# 六轮（用户：别让地面波动太频繁、增加平地概率）：
			# 原 60 m×2.2 + 25 m×0.55 每一片都在起伏；现在只让约 40% 的片区起，
			# 其余保持平地。缓丘降到 1.55、短层 0.20，干沟也放到 45 m 以上一条。
			var fw := _relief_flat_w(x, z)
			if fw > 0.002:
				var sr := 0.0
				if _n_mreg != null:
					sr += _n_mreg.get_noise_2d(x * 0.75, z * 0.75) * 1.55
				if _n_m25 != null:
					sr += _n_m25.get_noise_2d(x * 0.55, z * 0.55) * 0.20
					var wv := absf(_n_m25.get_noise_2d(x * 0.45 + 37.0, z * 0.45 - 19.0))
					sr -= (1.0 - smoothstep(0.03, 0.22, wv)) * 0.55
				h += sw * sr * fw
			h = maxf(h, WATER_Y + 0.75)
	# T-023 步2：三座解析山体放在最末。mh 是**绝对峰高**，若提前并进山体系里，
	# 主脉还会在这之上再叠一层（M2 中心处主脉 prof≈0.45 → +30 m），峰就从 120 冲到 150，
	# 雪线/面积全跟着偏。放末尾 = 「至少抬到 mh」，峰高与单据表一致。
	# -6..18 的软并集带：脚部与既有地形重叠时按落差逐段接管，不会切出一圈硬边。
	if mh > 0.002:
		# 不按基底高度给山体乘门（实测：基底 1.5~2.6 m 的脚部被乘 0.5~0.9，
		# 基底每米 0.1 m 的小起伏被放大成 4 m/m ≈ 76° 的假陡坡）。
		# 山体只做「至少抬到 mh」的软并集；山脚落进小水塘就照自然地形的做法填平。
		h = lerpf(h, maxf(h, mh), smoothstep(-6.0, 18.0, mh - h))
	# 高山台阶 / 雪线风痕（2026-11-21 六轮：降频、增加平地）：
	# 高山台阶从 9 m 一层改 20 m 一层、落差 0.45→0.30，且只落在 40% 的片区；
	# 台面因此更长更平，不会走几步就一道肩台。
	if h > 40.0:
		var fw := _relief_flat_w(x, z)
		if fw > 0.002:
			var bench := fposmod(h + x * 0.18 - z * 0.11, 20.0) / 20.0
			h -= smoothstep(0.72, 1.0, bench) * 0.30 * fw \
				* smoothstep(40.0, 48.0, h) * (1.0 - smoothstep(88.0, 104.0, h))
	# 雪线：风蚀雪脊（sastrugi）。只为让雪面有方向性纹理，不改变碰撞/可行走。
	# 六轮：波长 ~8 m 改 ~26 m、振幅 0.16→0.10，只落在 40% 的片区；雪面大片留平。
	if h > 84.0:
		var fw2 := _relief_flat_w(x, z)
		h += sin((x * 0.72 + z * 0.48) * 0.26) * 0.10 * fw2
	return h

# ================================================================ 地貌组合景点（2026-11-07）
# 用户要求：「不是千篇一律，而是地形组合形成的独特景观」。
# 做法：700 m 晶格、每格按概率落一处景点；**类型由该格中心的地形决定**——
# 先量基高/坡度/到河距离，再问「这里能长出哪几种景点」，从中抽一个：
#   0 石林台地      低地平地（4~22 m、<14°）→ 平顶圆台（8~16 m）+ 台面上石柱群
#   1 崩塌崖+碎石扇 山坡（18~70 m、>12°）→ 一道 9~17 m 的崖坎 + 崖脚碎石扇
#   2 瀑口潭        离主脉河远、10~50 m → **平底**潭，**带局部水面**
#   3 山肩悬湖      缓台肩（24~70 m、<16°）→ 椭圆平底湖盆，**带局部水面**
#   4 河曲沙洲      河线 200 m 内 → 把水线附近的河床抬出一道沙嘴
# 高度是纯函数（_spot_delta），水面另建（_build_spot_water）：全局水面只有 WATER_Y
# 一层，潭/湖的水位在主脉水位之上，全局水面铺不到，必须单独一块。
const SPOT_CELL := 700.0        # 景点候选格边长（米）
const SPOT_CHANCE := 0.60       # 每格有景点的概率（候选地形只占约 1/5 → 实测间距 ≈ 1.5 km）
const SPOT_SAFE := 900.0        # 出生点保护：这个半径内不出景点
const SPOT_CACHE_MAX := 4096    # 景点格子缓存上限
var _spot_cache := {}
var _spot_empty_cells := {}       # 3×3 景点格全空 → 整个 700 m 格可直达空结果（2026-11-23）
var _spot_mx := INF
var _spot_mz := INF
var _spot_mv := {}
var _spot_busy := false         # 求景点参数时要反问一次地形，用它挡住递归

# 八方向 / 四对角方向的 cos/sin 常量表（2026-11-23）：_min_ground / _site / 近水
# 每帧要跑几万次，三角函数本身不该占这份预算。表在 _init 里用与旧代码逐字相同的
# 角度表达式生成，乘法仍按 cos(a)*r 求值，所以落点逐位不变。
var _dir4_c := []
var _dir4_s := []
var _dir8_c := []
var _dir8_s := []

func _setup_dir_tables() -> void:
	_dir4_c.clear(); _dir4_s.clear()
	_dir8_c.clear(); _dir8_s.clear()
	for i in 4:
		var a4 := TAU * float(i) / 4.0 + PI * 0.25
		_dir4_c.append(cos(a4))
		_dir4_s.append(sin(a4))
	for i in 8:
		var a8 := TAU * float(i) / 8.0
		_dir8_c.append(cos(a8))
		_dir8_s.append(sin(a8))

## 取一格景点的描述（空字典 = 这格没有景点）。首次访问时量地形并缓存。
func _spot_cell(ci: Vector2i) -> Dictionary:
	if _spot_cache.has(ci):
		return _spot_cache[ci]
	if _spot_cache.size() > SPOT_CACHE_MAX:
		_spot_cache.clear()
	var res := {}
	var hs := hash([_region_seed, ci.x, ci.y, 0x5B07]) & 0x7FFFFFFF
	# 格内抖动 ±0.28 格：景点不贴着格边，相邻格的两处不会挤在一起
	var px := (float(ci.x) + 0.5 + (float(hs & 0xFFF) / 4095.0 - 0.5) * 0.56) * SPOT_CELL
	var pz := (float(ci.y) + 0.5 + (float((hs >> 12) & 0xFFF) / 4095.0 - 0.5) * 0.56) * SPOT_CELL
	if float((hs >> 24) & 0x7F) / 127.0 < SPOT_CHANCE \
			and Vector2(px, pz).distance_to(SPAWN_XZ) > SPOT_SAFE:
		# 先有地形，才有景点：量一次基高/坡度/离河距离（_spot_busy 屏蔽递归）
		_spot_busy = true
		var hc := ground_h(px, pz)
		var e := 4.0
		var gx := ground_h(px + e, pz) - ground_h(px - e, pz)
		var gz := ground_h(px, pz + e) - ground_h(px, pz - e)
		var sl := rad_to_deg(atan(sqrt(gx * gx + gz * gz) / (2.0 * e)))
		var river := _spine(px, pz).z
		_spot_busy = false
		var cands: Array[int] = []
		if hc >= 4.0 and hc <= 22.0 and sl < 14.0:
			cands.append(0)
		if hc >= 18.0 and hc <= 70.0 and sl >= 12.0:
			cands.append(1)
		if hc >= 10.0 and hc <= 50.0 and river > 110.0 and sl < 24.0:
			cands.append(2)
		if hc >= 24.0 and hc <= 70.0 and sl < 16.0:
			cands.append(3)
		if river < 200.0 and hc >= 1.0 and hc <= 16.0:
			cands.append(4)
		# 石林台地能落在最大片的地形（低地平地）上，而大片低地里它往往是**唯一**候选，
		# 此时权重压不动数量（实测 0.45→0.28 一处都没变，仍是 34/61）。
		# 对「唯一候选 = 石林」的格子再摇一次签，直接减少它的绝对出现率。
		if cands.size() == 1 and cands[0] == 0 \
				and float((hs >> 21) & 0x3F) / 63.0 < 0.55:
			cands.clear()
		if not cands.is_empty():
			# 加权抽：低地平地占地图面积的大头，均匀抽会让「石林台地」吃掉六成（实测 59%）——
			# 地形决定「这里能长出什么」，权重只决定「谁更常见」，不改变合理性。
			var wsum := 0.0
			for c in cands:
				wsum += _spot_weight(c)
			var pick := float((hs >> 6) & 0xFF) / 255.0 * wsum
			var t: int = cands[cands.size() - 1]
			for c in cands:
				pick -= _spot_weight(c)
				if pick <= 0.0:
					t = c
					break
			var r := 0.0
			match t:
				0: r = 100.0 + float((hs >> 4) & 0xFF) / 255.0 * 40.0
				1: r = 150.0 + float((hs >> 4) & 0xFF) / 255.0 * 70.0
				2: r = 70.0 + float((hs >> 4) & 0xFF) / 255.0 * 25.0
				3: r = 115.0 + float((hs >> 4) & 0xFF) / 255.0 * 40.0
				_: r = 130.0 + float((hs >> 4) & 0xFF) / 255.0 * 50.0
			# 台面/崖坎高度按格哈希在区间内浮动：否则同一类景点处处等高，
			# 俯视就是一批同样厚的「饼干」，正是要避免的千篇一律。
			var dh := 0.0
			if t == 0:
				dh = 8.0 + float((hs >> 8) & 0xFF) / 255.0 * 8.0
			elif t == 1:
				dh = 9.0 + float((hs >> 8) & 0xFF) / 255.0 * 8.0
			# 水位：潭/湖底在中心处比水位低 2.4 / 3.0 m
			var wy := -999.0
			if t == 2:
				wy = hc - 8.2
			elif t == 3:
				wy = hc - 5.5
			res = {"t": t, "p": Vector2(px, pz), "r": r, "h": hc, "y": wy, "dh": dh,
				"a": float((hs >> 16) & 0xFF) / 255.0 * TAU}
	_spot_cache[ci] = res
	return res

## 景点类型的抽签权重。石林台地能落在最大片的地形（低地平地）上，压到 1/4。
func _spot_weight(t: int) -> float:
	return 0.28 if t == 0 else 1.0

## 最近的景点（半径内）；没有则返回空字典。只查 3×3 格：
## 景点半径最大 200 m，远小于 700 m 的格距。
func _spot_at(x: float, z: float) -> Dictionary:
	if _spot_busy:
		return {}
	# 单条 memo（2026-11-14 建草成本）：同一坐标会在极短间隔内被问两次——
	# ground_h→_spot_delta 一次、water_level_at 一次（_is_water 里连着调）。
	# 键是逐位相等的 (x,z)，不是量化格，所以命中与否都不改变任何结果。
	if x == _spot_mx and z == _spot_mz:
		return _spot_mv
	var best := {}
	var bd := INF
	# P0.5：绿洲/水井是固定地形水面，不走 700 m 随机景点格；先扫这一小张表。
	for fs in _terrain_spots:
		var fp: Vector2 = fs["p"]
		var fr: float = float(fs["r"])
		var fd := Vector2(x, z).distance_to(fp)
		# 与 _spot_delta 的 1.42 截止一致；固定水面也要在 1.45r 内可查到。
		if fd < fr * 1.45 and fd < bd:
			bd = fd
			best = fs
	var ci := Vector2i(int(floor(x / SPOT_CELL)), int(floor(z / SPOT_CELL)))
	# 2026-11-23：同一 700 m 格内的点共享同一个 3×3 景点格邻域。
	# 邻域全空时，格内任意点都不可能在任一景点半径内（最大半径 200 m << 700 m），
	# 直接把空结果记到整格上，省掉每点 9 次 _spot_cell 查询。
	if bool(_spot_empty_cells.get(ci, false)):
		_spot_mx = x
		_spot_mz = z
		_spot_mv = best
		return best
	var any := false
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var s := _spot_cell(Vector2i(ci.x + dx, ci.y + dz))
			if s.is_empty():
				continue
			any = true
			var d := Vector2(x, z).distance_to(s["p"])
			# 1.45 必须 >= _spot_delta 的 1.42 截止，否则景点外缘会被「查不到」截断
			if d < float(s["r"]) * 1.45 and d < bd:
				bd = d
				best = s
	if not any:
		if _spot_empty_cells.size() > SPOT_CACHE_MAX:
			_spot_empty_cells.clear()
		_spot_empty_cells[ci] = true
	_spot_mx = x
	_spot_mz = z
	_spot_mv = best
	return best

## 景点高度修正。h 是「还没叠景点」的高度（沙洲要靠它判断水线附近）。
func _spot_delta(x: float, z: float, h: float) -> float:
	var s := _spot_at(x, z)
	if s.is_empty():
		return 0.0
	var p: Vector2 = s["p"]
	var r: float = s["r"]
	var dx := x - p.x
	var dz := z - p.y
	# 岸线不能是正圆：用 25 m 噪声把「等效半径」揉 ±14%，否则潭/湖像圆规画出来的。
	# d 在 1.42 处各类型的收口项都已经归零，所以揉半径不会在边界上撕出断崖。
	var wob := 1.0
	if _n_m25 != null:
		wob = 1.0 + _n_m25.get_noise_2d(x, z) * 0.14
	var d := sqrt(dx * dx + dz * dz) / (r * wob)
	if d > 1.42:
		return 0.0
	match int(s["t"]):
		0:
			# 台缘 0.62→0.80r 收边（约 23 m 内落 dh 米 ≈ 30°，smoothstep 中段更陡）：
			# 原先 0.58→0.95r 太缓，读成一座圆土包而不是「台地」。
			var top := smoothstep(0.80, 0.62, d)
			var npk := _n_m25.get_noise_2d(x * 0.7, z * 0.7) if _n_m25 != null else 0.0
			return (float(s["dh"]) + npk * 0.35) * top
		1:
			# 崩塌崖：沿 a 方向一道 dh 米高的坎（坎宽 0.14r ≈ 25 m），崖脚摊成碎石扇
			var ca := cos(float(s["a"]))
			var sa := sin(float(s["a"]))
			# 坎线也要揉：直线崖读起来像用尺子裁出来的地块，不是崩塌面
			var nz1 := _n_m25.get_noise_2d(x * 1.3 + 37.0, z * 1.3) if _n_m25 != null else 0.0
			var u := (dx * ca + dz * sa) / r + nz1 * 0.10
			var v := (-dx * sa + dz * ca) / r + nz1 * 0.05
			var lat := 1.0 - smoothstep(0.45, 0.95, absf(v))
			if lat <= 0.0:
				return 0.0
			# 外缘收口：没有这一项，抬起来的那半块会在 d=1.42 处凭空掉十几米，
			# 俯视是一道完美的圆弧断崖（不是地质，是 bug）。
			var fade := 1.0 - smoothstep(0.72, 1.15, d)
			var dhm: float = s["dh"]
			return (dhm * smoothstep(0.10, -0.04, u) * lat \
				+ dhm * 0.22 * smoothstep(-0.04, -0.45, u) * lat) * fade
		2:
			# 瀑口潭：**平底**潭，不是碗形。碗形落在坡地上时水面与基坡相切，
			# 潭面会缩成一滩（实测 0.08r）；平底 + 长岸坡才能保证有一片真水面。
			# 底 = 水位 - (0.55~1.6 m)：潭要浅，水色才不会读成一口黑井
			var wy2: float = s["y"]
			var dep2 := 0.55 + 1.05 * (1.0 - smoothstep(0.0, 0.62, d))
			var flat2 := 1.0 - smoothstep(0.62, 1.15, d)
			return (wy2 - dep2 - h) * flat2
		3:
			# 山肩悬湖：椭圆平底盆（z 压 0.78 → 湖面是横向拉长的椭圆）
			var ex := dx / r
			var ez := dz / (r * 0.78)
			var ed := sqrt(ex * ex + ez * ez) / wob
			var wy3: float = s["y"]
			var dep3 := 0.80 + 1.40 * (1.0 - smoothstep(0.0, 0.58, ed))
			var flat3 := 1.0 - smoothstep(0.58, 1.15, ed)
			return (wy3 - dep3 - h) * flat3
		5:
			# 沙漠绿洲（P0.5）：固定地形小湖。水位在 _terrain_spots 的 y，
			# 中心水深 1.5 m，岸坡给到 ~9°；玩家可以从水里走/游上岸。
			# 0.90→1.40r 再压一圈只到水面上 0.55 m 的浅滩，把盆缘的高土坎削平：
			# 绿洲是沙漠里的水点，不是火山口，岸边要能站着走上去。
			var wy5: float = s["y"]
			var dep5 := 1.5
			var flat5 := 1.0 - smoothstep(0.62, 1.15, d)
			var bowl5 := (wy5 - dep5 - h) * flat5
			var beach5 := (wy5 + 0.55 - h) \
				* smoothstep(0.90, 1.02, d) * (1.0 - smoothstep(1.20, 1.40, d))
			# 水面网格的边界可能因为 25 m 噪声在个别方向先到；加一道只高 0.45 m
			# 的砂脊把它压在地形下面，避免水盘边缘漏出一圈蓝色水洼。
			var lip5 := 0.45 * smoothstep(0.92, 1.02, d) * (1.0 - smoothstep(1.10, 1.24, d))
			var isle5 := 0.0
			if s.has("isle"):
				# 沙洲：只在 0.27r 的小圈里把盆底抬到水面上 0.45 m。
				# 用 wy5 + 0.45 作为绝对目标，而不是再加一个固定 delta，
				# 否则会叠在已经挖深的 bowl5 上，沙洲高度随岸坡漂移。
				var ip: Vector2 = s["isle"]
				var idx := x - ip.x
				var idz := z - ip.y
				var iwob := 1.0
				if _n_m25 != null:
					iwob = 1.0 + _n_m25.get_noise_2d(x * 1.35 + 9.0, z * 1.35) * 0.18
				var id := sqrt(idx * idx + idz * idz) / (r * 0.27 * iwob)
				var ik := 1.0 - smoothstep(0.15, 1.0, id)
				var ih := wy5 + 0.45
				if _n_m25 != null:
					ih += _n_m25.get_noise_2d(x * 1.1 + 41.0, z * 1.1) * 0.08
				isle5 = (ih - (h + bowl5)) * ik
			return bowl5 + beach5 + lip5 + isle5
		6:
			# 矿区水井（P0.5）：小圆形井坑，中心水深 1.35 m，刚好能触发游泳。
			# 井口只比周围地面低 1.05 m（_register 里定），岸坡 0.70→1.08r，
			# 水面能铺到约 0.9r；0.94→1.40r 再削出一圈井台，把斜坡的高侧削平、
			# 低侧垫平，井才落在平地上，而不是山坡上的一个黑洞。
			var wy6: float = s["y"]
			var dep6 := 1.35
			var flat6 := 1.0 - smoothstep(0.70, 1.08, d)
			var bowl6 := (wy6 - dep6 - h) * flat6
			var bench6 := (wy6 + 0.85 - h) \
				* smoothstep(0.94, 1.06, d) * (1.0 - smoothstep(1.22, 1.40, d))
			var rim6 := 0.55 * smoothstep(0.96, 1.08, d) * (1.0 - smoothstep(1.18, 1.32, d))
			return bowl6 + bench6 + rim6
		_:
			# 河曲沙洲：只把水线附近的河床抬出水面，成一道沙嘴。
			# 1.7 m 时远看几乎不显形（淹没在河岸的明暗里），抬到 2.6 m 才读得出「沙洲」。
			var bar := 1.0 - smoothstep(0.25, 0.95, d)
			var near := 1.0 - smoothstep(WATER_Y + 0.2, WATER_Y + 2.6, h)
			return 2.6 * bar * near

## 景点水面只存在于「盆内」：平底到 0.62r，岸坡到 1.15r。
## 超过 1.15r 就是原始坡地了，下坡侧可能恰好低于水位——不加这个限制，
## 潭/湖会顺着下坡平铺成一张悬空的水席（水面网格只查「gh < 水位」）。
const SPOT_WATER_R := 1.15

## 该点是否落在景点的局部水面下（潭/湖）。用来挡住植被/石块长进水里。
func _in_spot_water(x: float, z: float, h: float) -> bool:
	var wl := water_level_at(x, z)
	return wl > WATER_Y + 1.0 and h < wl + 0.15

## 景点水面的实际边缘（米）。半径用与 _spot_delta 相同的 25 m 噪声揉 ±14%，
## 否则水面和盆缘会差出十几米（一边已经收口、另一边还在画水）。
func _spot_water_edge(s: Dictionary, x: float, z: float) -> float:
	var w := 1.0
	if _n_m25 != null:
		w = 1.0 + _n_m25.get_noise_2d(x, z) * 0.14
	return float(s["r"]) * SPOT_WATER_R * w

## 返回的是“要减掉的高度”（正值），ground_h 统一做减法；外缘完全不动。
func _cold_cut_at(x: float, z: float) -> float:
	if not _cold_cut_on:
		return 0.0
	var dx := x - _cold_site.x
	var dz := z - _cold_site.y
	# 抖动后的碗口最远到 8.6×1.11 ≈ 9.55，所以粗筛用这个外接半径，不能再用 8.6。
	if absf(dx) >= COLD_BASIN_R * 1.15 or absf(dz) >= COLD_BASIN_R * 1.15:
		return 0.0
	var d2 := dx * dx + dz * dz
	var d := sqrt(d2)
	# 角向抖动：同一个半径，不同方向落在碗壁的不同高度 → 水岸线不是正圆。
	var d_eff := d / _cold_rim_wobble(atan2(dz, dx))
	if d_eff <= COLD_POOL_FLAT_R:
		return COLD_DEPTH
	if d_eff >= COLD_BASIN_R:
		return 0.0
	var t := smoothstep(COLD_POOL_FLAT_R, COLD_BASIN_R, d_eff)
	return COLD_DEPTH * (1.0 - t)

func _glass_node_r(i: float) -> float:
	var q := TAU * i / GLASS_SEGS
	return GLASS_R * (1.0 + sin(q * 2.0 + 0.7) * 0.160 + sin(q * 3.0 - 1.1) * 0.070)

func _glass_r_eff(ang: float) -> float:
	# 分段折线而不是正弦圆环：节点半径线性插值，外缘出现 9 个硬角，
	# 读成一块断开的玻璃板，而不是一个圆水洼。
	var t := (ang + PI) / TAU * GLASS_SEGS
	var i0 := floorf(t)
	var f := t - i0
	return lerpf(_glass_node_r(i0), _glass_node_r(i0 + 1.0), f)

func _glass_cut_at(x: float, z: float) -> float:
	if not _glass_cut_on:
		return 0.0
	var dx := x - _glass_site.x
	var dz := z - _glass_site.y
	var lim := GLASS_R * 1.45
	if absf(dx) >= lim or absf(dz) >= lim:
		return 0.0
	var d := sqrt(dx * dx + dz * dz)
	var ang := atan2(dz, dx)
	var r_eff := _glass_r_eff(ang)
	var rr := d / maxf(r_eff, 0.5)
	if rr >= GLASS_EDGE_K:
		return 0.0
	var inner := 0.0
	if d <= GLASS_FLAT_R:
		inner = GLASS_DEPTH
	else:
		inner = GLASS_DEPTH * (1.0 - smoothstep(GLASS_FLAT_R, r_eff, d))
	# 盆缘一圈 0.16 m 的薄唇，连续地抬回自然地面。没有它，黑壳就是一个
	# 标准椭圆凹坑，远看永远是水坑。
	var lip_k := smoothstep(0.78, 1.0, rr) if rr < 1.0 else 1.0 - smoothstep(1.0, GLASS_EDGE_K, rr)
	return inner - GLASS_LIP * lip_k


## 基础高度（不含雪线摊宽、冷泉/玻璃平台与下切）。
## ground_h 与 _snow_soften 都走这一条管线，所以摊宽用的采样点与最终地形同源，
## 而且不会递归（_snow_soften 只调 _ground_h_base，不调 ground_h）。
func _ground_h_base(x: float, z: float) -> float:
	var y := _band_profile(x, z)
	# 毛面只留一层 40 m 波长、0.11 振幅的缓起伏。
	# 旧版这里是 22 m / 0.22，再叠一层 260 m / 0.16 的大势（与 _band_profile 重复），
	# 两层一起把地面搓出了搓衣板感。
	y += _n_detail.get_noise_2d(x * 0.5, z * 0.5) * 0.11
	# 微起伏：只长在「粗糙区」里，其余地方保持平顺，形成土包群 vs 平地的对比。
	# 走预演流程定的配方（见 tools_scratch/preview_recipe.py 的 T2_three）：
	# 25 m×1.30 + 11 m×0.45 + 8 m×0.14，全部单倍频。
	# 守卫：tools/probe_*.gd 会自己 new 出 world_gen 再手工塞噪声，
	# 那几条路径不会初始化这四层，直接解引用会炸（null.get_noise_2d）。
	# 微起伏 T2 停用（2026-11-03 地形简化）：只设计关键节点，不做全域微丘。
	if false and _n_mreg != null and _n_m25 != null and _n_m11 != null and _n_m8 != null:
		var mreg := clampf(_n_mreg.get_noise_2d(x, z) * 0.5 + 0.62, 0.0, 1.0)
		var mreg2 := mreg * mreg * (3.0 - 2.0 * mreg)
		if mreg2 > 0.02:
			y += (_n_m25.get_noise_2d(x, z) * 1.30 \
				+ _n_m11.get_noise_2d(x, z) * 0.45 \
				+ _n_m8.get_noise_2d(x, z) * 0.14) * mreg2
	if _in_river(x, z):
		y -= 0.18 * (0.5 + 0.5 * sin(x * 0.045))
	# 地貌组合景点最后叠：台地/崖坎/潭盆要盖在基础地貌之上
	var sd := _spot_delta(x, z, y)
	# 2026-11-22：高长脊上不许落「潭盆/湖盆」类负向景点——长脊中心被挖出一个
	# 63 m 的坑，整条脊断成两截，雪线也消失了。山体上方只保留正向景点。
	if sd < -0.5 and _massif_on and _massif(x, z) > 60.0:
		sd = 0.0
	y += sd
	# 出生点平地：把坡面上的空坡压成一块不规则空地，坡脚在 62~92 m 外自然收回。
	y = _spawn_pad(x, z, y)
	# 微地形（小土包 / 小土坑）2026-12-05 移除：净地之后要突出草簇本身，
	# 脚下 2~3 m 的小起伏会把草根和地面一起搓出碎明暗、读成脏地面。
	# 只保留上面那层 40 m / 0.11 m 的缓起伏（肉眼不可见，不影响贴地判定）。
	return y

## 雪线以上把地形折痕摊宽（2026-12-07，见 SNOW_SOFT_H0 的说明）：
## 取半径 _snow_soft_r 的一圈 8 个采样求平均，按雪线门混入。
## 门是**该点原始高度**的函数 ⇒ 原始高度 ≤ 76 m 的点逐位不变。
func _snow_soften(x: float, z: float, y: float) -> float:
	if _snow_soft_r <= 0.0 or y <= SNOW_SOFT_H0:
		return y
	var k := smoothstep(SNOW_SOFT_H0, SNOW_SOFT_H1, y)
	if k <= 0.0:
		return y
	var r := _snow_soft_r
	var d := r * 0.70710678
	var acc := _ground_h_base(x + r, z) + _ground_h_base(x - r, z) \
			+ _ground_h_base(x, z + r) + _ground_h_base(x, z - r) \
			+ _ground_h_base(x + d, z + d) + _ground_h_base(x - d, z + d) \
			+ _ground_h_base(x + d, z - d) + _ground_h_base(x - d, z - d)
	return lerpf(y, acc * 0.125, k)


func ground_h(x: float, z: float) -> float:
	_diag_gh += 1
	var _t_gh := 0
	if _pf_on:
		_t_gh = Time.get_ticks_usec()
	if _pf_unique:
		# T-023 步 7 诊断：ground_h 的「唯一查询点」计数（1/256 m 量化），
		# 用来判断重复求值的占比；只在 --pf-unique 时打开，不参与生成。
		var kk := Vector2i(roundi(x * 256.0), roundi(z * 256.0))
		if not _pf_keys.has(kk):
			_pf_keys[kk] = true
			_pf_nkeys += 1
	_diag_gh_exact += 1
	# 冷地泉是真正的地形碗：这里统一减高，地形网格、碰撞、草、雪毯、物证都从
	# 同一个 ground_h 取到同一个碗底，不再各自按“原地面/台面”取高而错位。
	var cold_cut := _cold_cut_at(x, z)
	# 玻璃原同样只改同一份高度：浅盆 + 平台，碰撞/植被/着色都读这里。
	var glass_cut := _glass_cut_at(x, z)
	# 精确 1 m 整数格点缓存（2026-11-23）：只命中 x/z 都是整数的点，值仍是
	# 原 ground_h 的 double，不做插值，所以生成结果与无缓存逐位相同。
	var xi := roundi(x)
	var zi := roundi(z)
	var exact := x == float(xi) and z == float(zi)
	if exact:
		var gk := Vector2i(xi, zi)
		if _gh_exact_cache.has(gk):
			if _pf_on:
				_pf_sub["gh"] = int(_pf_sub["gh"]) + (Time.get_ticks_usec() - _t_gh)
			return float(_gh_exact_cache[gk]) - cold_cut - glass_cut
	# 缓存不再进这里（2026-11-09）：ground_h 永远精确，预筛只发生在 _site / _near_water。
	var y := _ground_h_base(x, z)
	# 雪线以上摊宽折痕（2026-12-07）。必须排在冷泉/玻璃平台**之前**：平台与碗是
	# 设计节点，不能被摊平；摊宽之后再压平台，泉眼四向水线仍落在同一高度。
	y = _snow_soften(x, z, y)
	# 冷地泉不能只“减高”：冷地本身是 14° 坡，圆形水盘放在坡上会一边切土、
	# 一边悬空。先把泉周围压成一块以 base_y 为准的平台，再在平台中心挖碗；
	# 平台外缘 smoothstep 回自然坡。这样水线在四个方向都落在同一高度。
	if _cold_cut_on:
		var pdx := x - _cold_site.x
		var pdz := z - _cold_site.y
		var pd2 := pdx * pdx + pdz * pdz
		if pd2 < COLD_PAD_OUT * COLD_PAD_OUT:
			var pd := sqrt(pd2)
			var pad_k := 1.0 - smoothstep(COLD_PAD_R, COLD_PAD_OUT, pd)
			y = lerpf(y, _cold_base_y, pad_k)
	# 玻璃原同理：先把外围压成平台，再在中心挖浅盆；坡度大时不压平台会切成斜椭圆。
	if _glass_cut_on:
		var gdx := x - _glass_site.x
		var gdz := z - _glass_site.y
		var gd2 := gdx * gdx + gdz * gdz
		if gd2 < GLASS_PAD_OUT * GLASS_PAD_OUT:
			var gd := sqrt(gd2)
			var gpad_k := 1.0 - smoothstep(GLASS_PAD_R, GLASS_PAD_OUT, gd)
			y = lerpf(y, _glass_base_y, gpad_k)
	if exact:
		if _gh_exact_cache.size() >= GH_CACHE_MAX:
			_gh_exact_cache.clear()
		_gh_exact_cache[Vector2i(xi, zi)] = y
	if _pf_on:
		_pf_sub["gh"] = int(_pf_sub["gh"]) + (Time.get_ticks_usec() - _t_gh)
	return y - cold_cut - glass_cut

func _slope_deg(x: float, z: float, diag: bool = true) -> float:
	if diag:
		_diag_slope += 1
	var _t_sl := 0
	if _pf_on and diag:
		_t_sl = Time.get_ticks_usec()
	var e := 1.5
	var dh := ground_h(x + e, z) - ground_h(x - e, z)
	var dv := ground_h(x, z + e) - ground_h(x, z - e)
	if _pf_on and diag:
		_pf_sub["slope"] = int(_pf_sub["slope"]) + (Time.get_ticks_usec() - _t_sl)
	return rad_to_deg(atan(sqrt(dh * dh + dv * dv) / (2.0 * e)))

## 局部坡度（tan 值，1.0 45°）。用 1.2 m 采样，够宽以避开 2 m 网格的锯齿，
## 又够窄以只覆盖坡坎那一段（BAND_RAMP = 6 m）
func _slope_tan(x: float, z: float) -> float:
	var e := 1.2
	var dh := ground_h(x, z + e) - ground_h(x, z - e)
	return absf(dh) / (2.0 * e)

## 本地水面高度：潭/湖有独立水位（_spot_cell 的 y），其余地方是全局 WATER_Y。
## 玩法侧（建造/饮水/生物寻水）必须用这个，而不是全局 water_level()。
func water_level_at(x: float, z: float) -> float:
	var s := _spot_at(x, z)
	if s.is_empty() or float(s["y"]) < WATER_Y + 1.0:
		return WATER_Y
	if Vector2(x, z).distance_to(s["p"]) > _spot_water_edge(s, x, z):
		return WATER_Y
	return float(s["y"])

func _is_water(x: float, z: float) -> bool:
	# T-023 提速单：_place_cell 子项计时（_pf_on 关闭时直接走原算式）
	if not _pf_on:
		return ground_h(x, z) < water_level_at(x, z) + 0.15
	var t := Time.get_ticks_usec()
	var r := ground_h(x, z) < water_level_at(x, z) + 0.15
	_pf_sub["water"] = int(_pf_sub["water"]) + (Time.get_ticks_usec() - t)
	return r

# ---------------------------------------------------------------- 对外地形查询
# 玩法系统（建造吸附、生物贴地、小地图采样、饮水位判定）不该自己去 new 噪声源，
# 也不该知道 ground_h/_is_water 这些内部名。这里给两个稳定的公开别名：
#   · 语义化（terrain_height_at / is_water_at）是给玩法脚本用的契约名；
#   · 内部改动（比如换地形函数）时只改这一段，玩法侧不用动。
# 注意：这些是**纯查询**，不消耗 rng、不建节点，可从任意帧任意次数调用。
func terrain_height_at(x: float, z: float) -> float:
	return ground_h(x, z)

func is_water_at(x: float, z: float) -> bool:
	return _is_water(x, z)

# 水上表面高度（小地图/建造水位提示用）：水面是平的，直接回 WATER_Y
func water_level() -> float:
	return WATER_Y

# ---------------------------------------------------------------- 地形属性（植被的唯一输入）
# 2026-11-06：命名生态（5 锚点 Voronoi）整体删除。植被只读地形：
#   wet  湿润度：离水距离 + 谷线汇水 + 平坦加分
#   soil 土层：坡度越陡越薄
#   rock 裸岩：30° 起升，45° 到顶
#   expo 暴露度：脊线 1，谷底 0
# 纯函数，不缓存、不读 rng；ground_h 是纯函数 ⇒ 任意时刻同一点结果一致。
func _site(x: float, z: float, h: float, slope: float) -> Vector4:
	_diag_site += 1
	var _t_st := 0
	if _pf_on:
		_t_st = Time.get_ticks_usec()
	var e := 6.0
	var hx := ground_h(x + e, z) + ground_h(x - e, z) - 2.0 * h
	var hz := ground_h(x, z + e) + ground_h(x, z - e) - 2.0 * h
	var curv := (hx + hz) / (e * e)            # 凸（脊）< 0，凹（谷）> 0
	var expo := smoothstep(-0.004, 0.004, -curv)
	var wd := 40.0
	if h < WATER_Y + 0.15:
		wd = 0.0
	elif not (_gc_on and _gc_ring_at_dry(x, z, 7.0) and _gc_ring_at_dry(x, z, 20.0)):
		# 2026-11-15 提速单：删掉 36 m 那一圈。wd 唯一的下游是 0.34·(1−smoothstep(1,34,wd))，
		# wd=36 与 wd=40 代入都恰好是 1.0 ⇒ 贡献同为 0，这一圈只可能是快路径、不可能是语义。
		# 删后 wd 的取值集合变成 {7,20,40}，wet 与删前逐位相同（同一份 wet 公式）。
		# 预筛（2026-11-09）：两圈都被缓存证明「明显无水」时直接跳过下面这 16 次 ground_h。
		for rr in [7.0, 20.0]:
			for i in 8:
				if ground_h(x + _dir8_c[i] * rr, z + _dir8_s[i] * rr) < WATER_Y + 0.15:
					wd = minf(wd, rr)
					break
			if wd <= 7.0:
				break
	var regional := _n_macro.get_noise_2d(x + 311.0, z - 177.0) * 0.5 + 0.5 \
		if _n_macro != null else 0.5
	var flat := 1.0 - clampf(slope / 30.0, 0.0, 1.0)
	var drain := 1.0 - smoothstep(0.02, 0.14, _hydro_val(x, z))
	var wet := 0.20 + 0.34 * regional + 0.10 * flat
	wet += 0.34 * (1.0 - smoothstep(1.0, 34.0, wd))
	wet += 0.30 * (1.0 - expo)
	wet += 0.22 * drain
	wet -= 0.14 * smoothstep(55.0, 95.0, h)
	wet = clampf(wet, 0.0, 1.0)
	var soil := pow(clampf(1.0 - slope / 40.0, 0.0, 1.0), 1.2)
	var rock := smoothstep(30.0, 45.0, slope)
	if _pf_on:
		_pf_sub["site"] = int(_pf_sub["site"]) + (Time.get_ticks_usec() - _t_st)
	return Vector4(wet, soil, rock, expo)

# ================================================================ 群落判定
# BIOME_DESIGN_V2 §3：把连续地形场折算成 8 个**可结算**的群落 id。
#
# 为什么不是"分区表"：世界本来就没有硬边界（树种/岩型/草全靠 _site 四维 + 林分噪声
# 现场求值），所以这里只做"给一个坐标贴一个结算标签"。边界处的视觉/资源过渡仍然
# 由地形自己表达，判定只决定"这条速率算谁的"。
#
# 判定顺序就是优先级，规则是「越窄的地貌越先判」：
#   · 雪线按绝对高度，最硬；
#   · 峡谷是窄带（_canyon_line 只在谷心为 1），若不先判会被高海拔/湿度吃掉；
#   · 沙漠是大椭圆，次之；
#   · 台地是圆顶（_mesa_sel），再之；
#   · 剩下才是水边 / 林地 / 高地 / 平原 —— 这四类是"大范围底色"。
const BIOME_TABLE := preload("res://scripts/play/biome_table.gd")
## 五片地貌区的玩法层。zone 不参与 ground_h/植被生成，只乘 survival 的 x/y。
const ZONE_TABLE := preload("res://scripts/play/zone_table.gd")

func biome_at(x: float, z: float) -> String:
	return _biome_classify(x, z)

## 脚下是什么材质（脚步声用）。和地面平色板**同源**：直接把族号换算成材质名，
## 不走贴图/顶点采样 —— 族号本来就是「这片地面平色是什么」的语义分类，
## 再往下分辨（石头 / 干土 / 湿土）在耳朵上已经没有区别，只会让步伐音忽大忽小。
##
## 水优先：水里不该有脚步，该有水声；`is_water_at` 本来就按景点潭/湖水位算，
## 和 `_water_level` 同一个口径。
func surface_at(x: float, z: float) -> String:
	if is_water_at(x, z):
		return "water"
	var fam := 1
	if _zone_sem >= 0.5:
		var blk := _fix_key_at(x, z)
		var b0: Vector2i = blk["b0"]
		var b1: Vector2i = blk["b1"]
		# 与 _pal_col 同口径（f3/f4/f5 按块心判族，见那里的 T-023 注释）
		fam = _flat_fam_cpu(Vector2(float(b0.x), float(b0.y)) / float(IFIX),
				Vector2(float(b1.x), float(b1.y)) / float(IFIX))
	if fam < 0:
		fam = 1
	# FLAT_HS 六族 = 0 土黄 / 1 草甸 / 2 深土 / 3 湿苔 / 4 雪 / 5 沙
	const SURFACE := ["dirt", "grass", "dirt", "moss", "snow", "sand"]
	return String(SURFACE[clampi(fam, 0, 5)])

## 一次采样同时拿到 id、口渴/食物系数与环境温度：survival 每秒读一次，
## 分类要走 26 次 ground_h，分成两个函数会算两遍。
## k.y 保留为 1.0（旧 warmth_k 字段），体温改由 temp_day/temp_night 直接给。
func biome_sample(x: float, z: float) -> Dictionary:
	var id := _biome_classify(x, z)
	return {
		"id": id,
		"k": Vector3(
			BIOME_TABLE.coefficient(id, "thirst_k"),
			1.0,
			BIOME_TABLE.coefficient(id, "food_k")),
		"temp_day": BIOME_TABLE.temp_day(id),
		"temp_night": BIOME_TABLE.temp_night(id),
	}

func biome_coeff_at(x: float, z: float) -> Vector3:
	var s: Dictionary = biome_sample(x, z)
	return s["k"]

## 五片地貌区：由现有群落 + 地标半径派生，不改生成。
## 返回 {"id","label","w","k"}；k 已按 w 从 (1,1) 过渡，只给生存用。
func zone_sample(x: float, z: float) -> Dictionary:
	var bid := _biome_classify(x, z)
	return _zone_sample_for(x, z, bid)

func zone_at(x: float, z: float) -> String:
	return String(zone_sample(x, z).get("id", "neutral"))

## survival 的单一入口：一次群落分类，再叠 zone 的口渴系数与温度修正。
## 体温不再乘 warmth_k，而是把 zone 的 temp_delta 直接加到环境温度上。
func survival_sample(x: float, z: float) -> Dictionary:
	var b := biome_sample(x, z)
	var bid := String(b.get("id", "plain"))
	var zs := _zone_sample_for(x, z, bid)
	var bk: Vector3 = b.get("k", Vector3.ONE)
	var zk: Vector2 = zs.get("k", Vector2.ONE)
	var zd := float(zs.get("temp_delta", 0.0))
	return {
		"id": bid,
		"k": Vector3(bk.x * zk.x, 1.0, bk.z),
		"temp_day": float(b.get("temp_day", 22.0)) + zd,
		"temp_night": float(b.get("temp_night", 15.0)) + zd,
		"zone": String(zs.get("id", "neutral")),
		"zone_label": String(zs.get("label", "野外")),
		"zone_w": float(zs.get("w", 0.0)),
	}

func _zone_sample_for(x: float, z: float, bid: String) -> Dictionary:
	var best := {"id": "neutral", "label": "野外", "w": 0.0, "k": Vector2.ONE}
	var best_pri := 0
	var p := Vector2(x, z)

	# 水地：湖泊/绿洲水面。水优先于光/丰饶，避免岸边同时吃两套系数。
	# 绿洲/水井的局部水面不在全局 water_level 场里，必须按 _terrain_spots 判定。
	if bid == "lake" or _near_water_spot(p):
		best = _zone_candidate("water", 1.0)
		best_pri = ZONE_TABLE.priority("water")

	# 路地：两座矿井的玩法圈，边缘 120 m 淡出。
	for m in _mine_zones:
		var mp: Vector2 = m["p"]
		var r := float(ZONE_TABLE.row("road").get("radius", 260.0))
		var fade := float(ZONE_TABLE.row("road").get("fade", 120.0))
		var w := ZONE_TABLE.anchor_weight(p.distance_to(mp), r, fade)
		if w > 0.0 and ZONE_TABLE.priority("road") > best_pri:
			best = _zone_candidate("road", w)
			best_pri = ZONE_TABLE.priority("road")

	# 冷地：雪线。首次实现是群落硬切，不做雪线多边形的 120 m 渐变。
	if bid == "snow" and ZONE_TABLE.priority("cold") > best_pri:
		best = _zone_candidate("cold", 1.0)
		best_pri = ZONE_TABLE.priority("cold")

	# 光地：绿洲外围沙漠；不把整片沙漠都算成光地，避免 zone 大到无意义。
	if bid == "desert" and _near_oasis(p, float(ZONE_TABLE.row("light").get("radius", 420.0))):
		if ZONE_TABLE.priority("light") > best_pri:
			best = _zone_candidate("light", 1.0)
			best_pri = ZONE_TABLE.priority("light")

	# 丰饶地：出生点附近的草原/林地；只做出生地，不覆盖全图。
	if (bid == "plain" or bid == "forest") and ZONE_TABLE.priority("fertile") > best_pri:
		var fr := float(ZONE_TABLE.row("fertile").get("radius", 240.0))
		var ff := float(ZONE_TABLE.row("fertile").get("fade", 120.0))
		var fw := ZONE_TABLE.anchor_weight(p.distance_to(SPAWN_XZ), fr, ff)
		if fw > 0.0:
			best = _zone_candidate("fertile", fw)
			best_pri = ZONE_TABLE.priority("fertile")

	return best

func _zone_candidate(id: String, w: float) -> Dictionary:
	var row: Dictionary = ZONE_TABLE.row(id)
	var target: Vector2 = row.get("k", Vector2.ONE)
	var ww := clampf(w, 0.0, 1.0)
	return {
		"id": id,
		"label": String(row.get("label", id)),
		"w": ww,
		"k": Vector2.ONE.lerp(target, ww),
		"temp_delta": float(row.get("temp_delta", 0.0)) * ww,
	}

func _near_oasis(p: Vector2, radius: float) -> bool:
	var centers := _oasis_centers()
	for c in centers:
		if p.distance_to(Vector2(c)) <= radius:
			return true
	return false

func _near_water_spot(p: Vector2) -> bool:
	for s in _terrain_spots:
		var c: Vector2 = s["p"]
		var r := float(s["r"]) + 1.5
		if p.distance_to(c) <= r:
			return true
	return false

func _oasis_centers() -> Array:
	var out: Array = []
	for s in _terrain_spots:
		if String(s.get("kind", "")) == "oasis":
			out.append(s["p"])
	if out.is_empty():
		# 首帧/探针路径：水面还没登记时用设计偏移兜底，只影响 zone 查询，不影响生成。
		out.append(SPAWN_XZ + Vector2(236.0, 212.0))
		out.append(SPAWN_XZ + Vector2(412.0, 306.0))
	return out

func _biome_classify(x: float, z: float) -> String:
	var h := ground_h(x, z)
	var slope := _slope_deg(x, z)
	return _biome_classify_hs(x, z, h, slope)

## 同上，但 h/slope 已由调用方算过——放置链路每个候选格都要判群落，
## 再算一遍 ground_h（26 次采样）纯属浪费。地形判定口径与上面完全一致。
func _biome_classify_hs(x: float, z: float, h: float, slope: float) -> String:
	if h > 86.0:
		return "snow"
	# 矿区（P0.5）：不再是纯叠加层。两个矿区选完后，核心圈按 mine 群落算；
	# 边缘仍由 _mine_strength 的羽化交给原群落，避免整座山突然变成矿区。
	if _mine_zones_ready and _mine_strength(x, z) > 0.35:
		return "mine"
	var wet_pre := _quick_wet_base(x, z, h, slope)
	# 出生点选点期间走第三轮旧口径（沙漠只看 barren，不认 steppe）：
	# 任何群落分类变化都会改变 40 个候选的集合，从而把 spawn 挪走。
	if _spawn_picking:
		if _barren_at(x, z, h, wet_pre) > 0.15:
			return "desert"
		if _water_within(x, z, 6.0):
			return "lake"
		if _grove_mask(x, z) > 0.45:
			return "forest"
		if h > 42.0:
			return "highland"
		return "plain"
	var dt := _desert_t(x, z)
	# 2026-11-23 P0.5：旱原删除，原盆缘环并入沙漠。
	# 顺序：沙漠核心先判；水塘周围仍给 lake；再让过渡环落进同一个沙漠。
	if dt < 1.02 and h < 26.0:
		return "desert"
	# 湖畔用「真实水邻」：八个方向 6 m 内任一点低于水线即算。走 ground_h 而不走
	# _gc_ring_at_dry 的缓存，因为探针要在地图任意远处采样，缓存只覆盖已生成区块。
	if _water_within(x, z, 6.0):
		return "lake"
	if dt < 1.72 and h < 34.0:
		return "desert"
	if _grove_mask(x, z) > 0.45:
		return "forest"
	if h > 42.0:
		return "highland"
	return "plain"

## 八方向探水（避开 _site 里那套"明显无水"预筛缓存，任意坐标都能用）。
func _water_within(x: float, z: float, r: float) -> bool:
	for i in 8:
		if ground_h(x + _dir8_c[i] * r, z + _dir8_s[i] * r) < WATER_Y + 0.12:
			return true
	return false

# ================================================================ 随机出生点
## 出生点从"写死一个坐标"改成"采样挑一个"（P1b，BIOME_DESIGN_V2 §5）。
## 写死的真正问题不是无聊，而是**每一局的答案一样**：第二局你就知道河在哪、
## 狼在哪，探索退化成背地图。
##
## 采样规则（丢弃重掷，不补生成 —— §5.1）：
##   · 不落在水里；坡度 ≤ 9°；高度 WATER_Y+1.2 ~ 34 m（避开河滩与雪线/山顶）
##   · 难度档 ≤ 2（湖畔 / 草原 / 密林）。D3/D4 的本地水解还没做全
##     （旱原仙人掌、高山岩缝渗水都还没落代码），现在把人放进去就是软锁。
##   · 60 m 内一定有水：容器要工作台+黏土或兽皮，"水边"才是开局第一手依靠
##   · 不在景点/营地净空圈里（那些地方已经摆好地标，站进去会卡在石头里）
##
## 打分只服务手感：越平越好；水在 25~45 m 最舒服（太近像泡在水里，太远要跑一段）。
## 末尾掺一点随机量——否则每个 seed 都会挑中"全图最平的那一块"，等于又写死了。
const SPAWN_SEARCH_R := 620.0
const SPAWN_TRIES := 520
const SPAWN_SURVIVORS := 40

func _pick_spawn() -> void:
	_spawn_picked = true   # 先置位：后面任何一条 return 都不允许再挑第二次
	if "--spawn-fixed" in OS.get_cmdline_user_args() \
			or "--selftest" in OS.get_cmdline_user_args():
		_sync_village_to_spawn()
		print("[world][spawn] 固定出生点 %s（--spawn-fixed / --selftest）" % str(SPAWN_XZ))
		return
	# 四轮：从这一刻到选点结束，地形/群落按第三轮基线走，保证 spawn 不挪。
	_spawn_picking = true
	# 用独立 rng：出生点必须**只由 seed 决定**，不能跟后面的散布/生物抢随机数。
	# 否则任何一处副系统的改动都会把出生点挪走（这轮刚被"多一个黏土坑就把物种重掷"
	# 坑过一次）。
	var srng := RandomNumberGenerator.new()
	srng.seed = seed_value * 31 + 7
	var surv: Array[Dictionary] = []
	for i in range(SPAWN_TRIES):
		if (_stream_on or _in_async) and i % 16 == 0:
			await get_tree().process_frame
		if surv.size() >= SPAWN_SURVIVORS:
			break
		var ang := srng.randf() * TAU
		var rad := sqrt(srng.randf()) * SPAWN_SEARCH_R
		var x := SPAWN_XZ_DEFAULT.x + cos(ang) * rad
		var z := SPAWN_XZ_DEFAULT.y + sin(ang) * rad
		# 便宜的判定排在前面：_biome_classify 一次要走二十多次 ground_h
		if _is_water(x, z):
			continue
		var h := ground_h(x, z)
		if h < WATER_Y + 1.2 or h > 34.0:
			continue
		var sl := _slope_deg(x, z)
		if sl > 9.0:
			continue
		if _in_poi(x, z, 6.0) or _in_settlement(x, z, 6.0):
			continue
		var bid := _biome_classify(x, z)
		if BIOME_TABLE.tier(bid) > 2:
			continue
		if not _water_within(x, z, 60.0):
			continue
		surv.append({"p": Vector2(x, z), "slope": sl, "id": bid})
	if surv.is_empty():
		push_warning("[world][spawn] 随机出生采样全灭（%d 次），退回默认点 %s"
			% [SPAWN_TRIES, str(SPAWN_XZ_DEFAULT)])
		_sync_village_to_spawn()
		_spawn_picking = false
		return
	var best: Dictionary = surv[0]
	var best_score := -1e9
	for s in surv:
		var p: Vector2 = s["p"]
		var score := (1.0 - float(s["slope"]) / 9.0) * 2.0
		if _water_within(p.x, p.y, 45.0):
			# 25 m 内算"贴水"，45 m 内算"刚刚好"——后者更想要
			score += 0.3 if _water_within(p.x, p.y, 25.0) else 1.0
		score += srng.randf() * 0.6
		if score > best_score:
			best_score = score
			best = s
	SPAWN_XZ = best["p"]
	_sync_village_to_spawn()
	_spawn_picking = false
	print("[world][spawn] 随机出生点 (%.0f, %.0f) 群落=%s 坡度=%.1f° 候选=%d/%d"
		% [SPAWN_XZ.x, SPAWN_XZ.y, String(best["id"]), float(best["slope"]),
			surv.size(), SPAWN_TRIES])
	print("[world][spawn] 出生营地 (%.0f, %.0f)（偏移 %.0f,%.0f）"
		% [VILLAGE_CX, VILLAGE_CZ, VILLAGE_OFF.x, VILLAGE_OFF.y])

## 出生营地的中心＝出生点 + 固定偏移。任何改 SPAWN_XZ 的路径
## （随机 / 固定 / 采样全灭回退）都必须调它一次，否则篝火留在旧图上。
func _sync_village_to_spawn() -> void:
	VILLAGE_CX = SPAWN_XZ.x + VILLAGE_OFF.x
	VILLAGE_CZ = SPAWN_XZ.y + VILLAGE_OFF.y

## 出生群落最终判定：必须在矿区/水源/冷地/玻璃原都选完之后再算一次。
## _pick_spawn 期间走的是第三轮简化口径（_spawn_picking），矿区也还没登记，
## 直接拿当时的 id 会把「出生点附近有矿」误判成矿区。切片只认这一次结果。
func _refresh_spawn_biome() -> void:
	spawn_biome_id = _biome_classify(SPAWN_XZ.x, SPAWN_XZ.y)
	print("[world][spawn] 出生群落最终判定=%s" % spawn_biome_id)

## 草原石环选址：只看地形，不改地形。要求整片环带都在草原、无水、缓坡，
## 并且与矿区/冷地/玻璃原错开。选不到就关掉切片，不阻塞世界生成。
func _pick_plains_slice_site() -> void:
	if _spawn_biome_ready:
		return
	if spawn_biome_id != "plain":
		_plains_slice_on = false
		_spawn_biome_ready = true
		print("[world][slice] 出生群落=%s，草原切片关闭" % spawn_biome_id)
		return
	var srng := RandomNumberGenerator.new()
	srng.seed = seed_value * 613 + 41
	var best := {}
	var best_score := -1e9
	for i in range(1800):
		if (_stream_on or _in_async) and i % 64 == 0:
			await get_tree().process_frame
		var ang := srng.randf() * TAU
		var rad := sqrt(srng.randf()) * (PLAINS_SLICE_MAX_DIST - PLAINS_SLICE_MIN_DIST) \
			+ PLAINS_SLICE_MIN_DIST
		var p := SPAWN_XZ + Vector2(cos(ang), sin(ang)) * rad
		if _is_water(p.x, p.y) or _water_within(p.x, p.y, 10.0):
			continue
		if _in_poi(p.x, p.y, 10.0) or _in_settlement(p.x, p.y, 8.0) or _in_plaza(p.x, p.y):
			continue
		if _trail_dist(p.x, p.y) < 2.0:
			continue
		if _cold_site != Vector2.ZERO and p.distance_to(_cold_site) < 90.0:
			continue
		if _glass_site != Vector2.ZERO and p.distance_to(_glass_site) < 90.0:
			continue
		var near_mine := false
		for m in _mine_zones:
			if p.distance_to(m["p"]) < float(m["r"]) + 40.0:
				near_mine = true
				break
		if near_mine:
			continue
		var h := ground_h(p.x, p.y)
		if h < WATER_Y + 1.5 or h > 30.0:
			continue
		var sl := _slope_deg(p.x, p.y)
		if sl > 7.0:
			continue
		if _biome_classify_hs(p.x, p.y, h, sl) != "plain":
			continue
		if _grove_mask(p.x, p.y) > 0.55 or _rock_mask(p.x, p.y) > 0.55:
			continue
		# 环缘必须也站得住：石环有一半落在水里/陡坡上，就失去了「一块营地」的读感。
		var ring_ok := true
		var lo := 1e9
		var hi := -1e9
		for k in range(8):
			var a := TAU * float(k) / 8.0 + 0.37
			var q := p + Vector2(cos(a), sin(a)) * PLAINS_SLICE_CLEAR_R
			if _is_water(q.x, q.y) or _water_within(q.x, q.y, 4.0):
				ring_ok = false
				break
			var qh := ground_h(q.x, q.y)
			var qs := _slope_deg(q.x, q.y)
			if qh < WATER_Y + 1.2 or qs > 14.0:
				ring_ok = false
				break
			var qb := _biome_classify_hs(q.x, q.y, qh, qs)
			if qb == "snow" or qb == "desert" or qb == "mine":
				ring_ok = false
				break
			lo = minf(lo, qh)
			hi = maxf(hi, qh)
		if not ring_ok or hi - lo > 2.6:
			continue
		var score := -absf(p.distance_to(SPAWN_XZ) - PLAINS_SLICE_TARGET_DIST) * 0.04 \
			- sl * 0.25 - (hi - lo) * 0.45 \
			- _grove_mask(p.x, p.y) * 0.6 - _rock_mask(p.x, p.y) * 0.6 \
			+ srng.randf() * 0.5
		if score > best_score:
			best_score = score
			best = {"p": p, "h": h, "slope": sl, "relief": hi - lo}
	if best.is_empty():
		_plains_slice_on = false
		_spawn_biome_ready = true
		push_warning("[world][slice] 草原出生点 44~86 m 内没有合格石环场地，切片不生成")
		return
	_plains_site = best["p"] as Vector2
	_plains_slice_on = true
	_spawn_biome_ready = true
	print("[world][slice] 风语石环 c=(%.0f,%.0f) h=%.1f slope=%.1f relief=%.2f dist=%.0f"
		% [_plains_site.x, _plains_site.y, float(best["h"]), float(best["slope"]),
			float(best["relief"]), _plains_site.distance_to(SPAWN_XZ)])

## 矿区选址（2026-11-23）：普通地面不再撒石头；岩石和矿石只落在两处解析圆内。
## 铁矿产在高处裸岩坡，煤矿产在低处林缘；两处相距 ≥ 2R+120，避免矿脉糊成一片。
func _pick_mine_zones() -> void:
	_mine_zones.clear()
	var mrng := RandomNumberGenerator.new()
	mrng.seed = seed_value * 131 + 29
	for spec in [{"kind": "iron", "name": "铁矿区"}, {"kind": "coal", "name": "煤矿区"}]:
		var kind: String = spec["kind"]
		var mname: String = spec["name"]
		var best := {}
		var best_score := -1e9
		for i in range(420):
			if (_stream_on or _in_async) and i % 16 == 0:
				await get_tree().process_frame
			var ang := mrng.randf() * TAU
			var rad := sqrt(mrng.randf()) * MINE_SEARCH_R
			var x := SPAWN_XZ.x + cos(ang) * rad
			var z := SPAWN_XZ.y + sin(ang) * rad
			if Vector2(x, z).distance_to(SPAWN_XZ) < MINE_MIN_DIST:
				continue
			if _is_water(x, z) or _water_within(x, z, MINE_ZONE_R * 0.35):
				continue
			if _in_settlement(x, z, 6.0) or _in_poi(x, z, 8.0) or _in_plaza(x, z):
				continue
			if _trail_dist(x, z) < 4.0:
				continue
			var skip := false
			for m in _mine_zones:
				if Vector2(x, z).distance_to(m["p"]) < float(m["r"]) + MINE_ZONE_R + MINE_ZONE_GAP:
					skip = true
					break
			if skip:
				continue
			var h := ground_h(x, z)
			var sl := _slope_deg(x, z)
			var score := -1e9
			var bid := _biome_classify_hs(x, z, h, sl)
			if kind == "iron":
				if h < 34.0 or h > 100.0 or sl > 26.0:
					continue
				score = _rock_mask(x, z) * 2.5 + (0.8 if bid == "highland" or bid == "snow" else 0.0) \
					- absf(h - 68.0) * 0.02
			else:
				if h < 10.0 or h > 54.0 or sl > 18.0:
					continue
				var grove := _grove_mask(x, z)
				score = grove * 2.0 + (0.8 if bid == "forest" or bid == "plain" else 0.0) \
					- absf(h - 28.0) * 0.03
			score += mrng.randf() * 0.45
			if score > best_score:
				best_score = score
				best = {"kind": kind, "name": mname, "p": Vector2(x, z),
					"r": MINE_ZONE_R, "h": h, "bid": bid}
		if best.is_empty():
			push_warning("[world][mine] %s 选址失败：420 次采样无合格点" % mname)
			continue
		_mine_zones.append(best)
		print("[world][mine] %s c=(%.0f,%.0f) r=%.0f h=%.1f bid=%s" % [
			mname, best["p"].x, best["p"].y, float(best["r"]), float(best["h"]), str(best["bid"])])
	_mine_zones_ready = true

## P0.5：把沙漠绿洲 / 矿区水井做成真正的地形水面。
## 这里只登记 spot 描述；高度由 _spot_delta 挖盆、水面由 _build_spot_water 生成。
## 不再 new WATER_SOURCE_SCRIPT 的水盘/石圈几何。
func _pick_terrain_water() -> void:
	# 绿洲选址会掷主随机流；只改执行顺序不改地形/树/草/石布点，选完立刻还回去。
	var rng_state := rng.state
	# 水体会改 _spot_delta；此前 spawn 选址可能已把精确格点高度写进缓存。
	# 这里先清空，登记完再清一次，避免把「没有绿洲/水井」的旧高度带进地形网格。
	_gh_exact_cache.clear()
	_terrain_spots.clear()
	_water_source_zones.clear()
	_reset_spot_memo()
	# 沙漠两处：沿用 P0 的「相对出生点偏移 + 群落内找点」，但水面半径从 2.6 m 提到
	# 16/14 m——水盘是地形盆地，不是摆件；岸坡平缓，玩家能游进去也能走上来。
	var oasis_specs := [
		{"off": Vector2(236.0, 212.0), "search": 150.0, "r": 14.0},
		{"off": Vector2(412.0, 306.0), "search": 130.0, "r": 12.0},
	]
	for sp in oasis_specs:
		var center := SPAWN_XZ + Vector2(sp["off"])
		var want_r := float(sp["r"])
		var found := _find_source_point(center, float(sp["search"]), "desert", want_r)
		var use_r := want_r
		if not bool(found.get("ok", false)):
			# 沙漠里不是每一块 14 m 半径都平；退一档半径并扩大搜索圈，
			# 保两处绿洲都真实存在，而不是为了凑数量把水墙摆在斜坡上。
			use_r = maxf(8.0, want_r - 2.0)
			found = _find_source_point(center, float(sp["search"]) * 1.8, "desert", use_r)
		if not bool(found.get("ok", false)):
			use_r = maxf(7.0, want_r - 4.0)
			found = _find_source_point(center, float(sp["search"]) * 2.4, "desert", use_r)
		if not bool(found.get("ok", false)):
			push_warning("[world][water] 沙漠绿洲选址失败：偏移 %s" % str(sp["off"]))
			continue
		_register_terrain_water(found["p"], use_r, 5.0, "oasis")
	# 矿区两处：每个矿区一口井。井放在矿核外圈（0.55R），避免和中心矿脉重叠；
	# 2026-11-23 缩口：半径 3.2 m、中心水深 1.35 m。旧 4.4 m 的可见水面约 8 m，
	# 读成水塘；缩到 3.2 后水口约 5~6 m，保留地形井台与短土唇。
	for m in _mine_zones:
		var p: Vector2 = m["p"]
		var ang := 0.95 if String(m["kind"]) == "iron" else -2.15
		var wp := p + Vector2(cos(ang), sin(ang)) * float(m["r"]) * 0.55
		_register_terrain_water(wp, 3.2, 6.0, "well")
	_gh_exact_cache.clear()
	rng.state = rng_state

func _pick_cold_site() -> void:
	if _cold_site_ready:
		return
	_cold_site_ready = true
	_cold_site = Vector2.ZERO
	var crng := RandomNumberGenerator.new()
	crng.seed = seed_value * 977 + 13
	var best := {}
	var best_score := -1e9
	for i in range(2400):
		if (_stream_on or _in_async) and i % 32 == 0:
			await get_tree().process_frame
		var ang := crng.randf() * TAU
		var rad := sqrt(crng.randf()) * COLD_SEARCH_R
		var p := SPAWN_XZ + Vector2(cos(ang), sin(ang)) * rad
		if p.distance_to(SPAWN_XZ) < COLD_MIN_DIST:
			continue
		if _is_water(p.x, p.y) or _water_within(p.x, p.y, 8.0):
			continue
		if _in_poi(p.x, p.y, 16.0) or _in_settlement(p.x, p.y, 12.0) or _in_plaza(p.x, p.y):
			continue
		if _trail_dist(p.x, p.y) < 4.0:
			continue
		var near_mine := false
		for m in _mine_zones:
			if p.distance_to(m["p"]) < 120.0:
				near_mine = true
				break
		if near_mine:
			continue
		var h := ground_h(p.x, p.y)
		if h <= 86.0:
			continue
		var sl := _slope_deg(p.x, p.y)
		if sl > COLD_SLOPE_MAX:
			continue
		if _biome_classify_hs(p.x, p.y, h, sl) != "snow":
			continue
		# 不追求最高峰：离出生点更近、坡度更平、海拔适中的雪台地更适合做第一处取暖点。
		var score := -absf(h - 112.0) * 0.04 - p.distance_to(SPAWN_XZ) * 0.002 - sl * 0.05
		score += crng.randf() * 0.8
		if score > best_score:
			best_score = score
			best = {"p": p, "h": h, "slope": sl}
	if best.is_empty():
		push_warning("[world][cold] 680 m 内没有合格雪台地，冷地切片不生成")
		return
	_cold_site = best["p"]
	_cold_base_y = float(best["h"])
	_cold_cut_on = true
	# 选址阶段可能已经把整数格点的高度写进 exact cache（当时没有冷地平台/碗）。
	# 清掉，保证后面地形/草/雪第一次取样就是“平台 + 碗”的最终高度。
	_gh_exact_cache.clear()
	if _ground_mat != null:
		_ground_mat.set_shader_parameter("cold_center", _cold_site)
		_ground_mat.set_shader_parameter("cold_snow_r", 22.0)
		_ground_mat.set_shader_parameter("cold_pool_r", COLD_RIM_BASE_R)
		_ground_mat.set_shader_parameter("cold_wet_w", COLD_SHORE_W)
	print("[world][cold] 冷地切片 c=(%.0f,%.0f) h=%.1f slope=%.1f" % [
		_cold_site.x, _cold_site.y, _cold_base_y, float(best["slope"])])

## 玻璃原选址：优先沙漠/旱地边缘，避开冷地、水、矿区、聚落和主路。
## 只读地形，不改地形；选中后才打开 _glass_cut_on。
func _pick_glass_site() -> void:
	if _glass_site_ready:
		return
	_glass_site_ready = true
	_glass_site = Vector2.ZERO
	var grng := RandomNumberGenerator.new()
	grng.seed = seed_value * 1237 + 29
	var best := {}
	var best_score := -1e9
	for pass_i in range(2):
		for i in range(1800):
			if (_stream_on or _in_async) and i % 32 == 0:
				await get_tree().process_frame
			var ang := grng.randf() * TAU
			var rad := sqrt(grng.randf()) * GLASS_SEARCH_R
			var p := SPAWN_XZ + Vector2(cos(ang), sin(ang)) * rad
			if p.distance_to(SPAWN_XZ) < GLASS_MIN_DIST:
				continue
			if _cold_site != Vector2.ZERO and p.distance_to(_cold_site) < 220.0:
				continue
			if _is_water(p.x, p.y) or _water_within(p.x, p.y, 35.0):
				continue
			# 玻璃原需要真正荒芜的场地：16 m 的聚落净空不够，棕榈/密草会从 52 m
			# 半径的聚落草圈伸进来，远看像水池。这里把聚落净空抬到 70 m。
			if _in_poi(p.x, p.y, 20.0) or _in_settlement(p.x, p.y, 70.0):
				continue
			if _trail_dist(p.x, p.y) < 5.0:
				continue
			var near_mine := false
			for m in _mine_zones:
				if p.distance_to(m["p"]) < 140.0:
					near_mine = true
					break
			if near_mine:
				continue
			var h := ground_h(p.x, p.y)
			if h <= WATER_Y + 8.0 or h > 55.0:
				continue
			var sl := _slope_deg(p.x, p.y)
			if sl > 9.0:
				continue
			var biome := _biome_classify_hs(p.x, p.y, h, sl)
			if pass_i == 0 and biome != "desert":
				continue
			if pass_i == 1 and (biome == "snow" or biome == "forest"):
				continue
			# 只看中心坡度会选到“山顶平台”：中心 2.6°，18 m 外却掉 6 m，
			# 平台压平后就变成一圈人工高台。这里量 18 m 环上 8 个方向的高差，
			# 超过 2.8 m 直接不要，避免平台边缘出现陡坎。
			var ring_lo := 1e9
			var ring_hi := -1e9
			for k in range(8):
				var rang := TAU * float(k) / 8.0 + 0.3
				var rq := p + Vector2(cos(rang), sin(rang)) * 18.0
				var rh := ground_h(rq.x, rq.y)
				ring_lo = minf(ring_lo, rh)
				ring_hi = maxf(ring_hi, rh)
			var relief := ring_hi - ring_lo
			if relief > 2.8:
				continue
			var score := (1.2 if biome == "desert" else 0.0) \
				- absf(p.distance_to(SPAWN_XZ) - 470.0) * 0.0018 \
				- sl * 0.05 - relief * 0.8 + grng.randf() * 0.7
			if score > best_score:
				best_score = score
				best = {"p": p, "h": h, "slope": sl, "biome": biome, "relief": relief}
		if not best.is_empty():
			break
	if best.is_empty():
		push_warning("[world][glass] 900 m 内没有合格浅地，玻璃原不生成")
		return
	_glass_site = best["p"]
	_glass_base_y = float(best["h"])
	_glass_cut_on = true
	_gh_exact_cache.clear()
	if _ground_mat != null:
		_ground_mat.set_shader_parameter("glass_center", _glass_site)
		_ground_mat.set_shader_parameter("glass_r", GLASS_R)
	print("[world][glass] 玻璃原 c=(%.0f,%.0f) h=%.1f slope=%.1f relief=%.2f biome=%s" % [
		_glass_site.x, _glass_site.y, _glass_base_y, float(best["slope"]),
		float(best["relief"]), String(best["biome"])])

## 黑曜石材质：近黑底 + 低粗糙 + 双面。黑曜石的断口是贝壳状，靠棱线反光，
## 不靠颜色；双面是因为程序化棱柱是薄片，背面剔除会露出地面。
func _make_obsidian_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.026, 0.028, 0.038)
	m.vertex_color_use_as_albedo = false
	m.roughness = 0.50
	m.metallic = 0.0
	# 黑曜石本体靠轮廓和体块读，不靠镜面；高光一开，煤块顶面会翻出白三角。
	m.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	m.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	# 自建碎片是封闭锥体，正确绕序后可以背面剔除；双面反而会把内壁的暗面翻出来。
	m.cull_mode = BaseMaterial3D.CULL_BACK
	return m

## 给已有网格套黑曜石材质（GLB 路径保留，供以后换资产）。
func _apply_obsidian_material(inst: Node) -> void:
	var m := _make_obsidian_material()
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).material_override = m

## 玻璃原的黑曜石露头：三处黑色玻璃质结核，复用 coal_ore 的封闭岩壳，
## 只把材质换成近黑高光；不新增 GLB，也不把节点铺进中央镜面。
func _build_glass_resources() -> void:
	if _glass_res_done:
		return
	_glass_res_done = true
	if _glass_site == Vector2.ZERO or not _glass_cut_on:
		return
	for i in range(OBSIDIAN_ANGLES.size()):
		var ang := float(OBSIDIAN_ANGLES[i])
		var rr := _glass_r_eff(ang) * GLASS_EDGE_K + OBSIDIAN_GAP
		var p := _glass_site + Vector2(cos(ang), sin(ang)) * rr
		var sc := float(OBSIDIAN_SCALES[i])
		# coal_ore 的底沿有一圈浅色倒角；再往下压 0.22 m，既藏住那条白边，
		# 也让黑结核读成“从地里顶出来”而不是摆在地面。
		var yy := _rock_y("coal_ore", p.x, p.y, sc) - 0.22
		var inst := _spawn_model("rocks/coal_ore", p.x, yy, p.y, sc,
			false, 0.0, {}, false, Color(0, 0, 0, 0), 1.0, ang + PI)
		if inst == null:
			push_warning("[world][glass] 黑曜石节点 %d 未能实例化" % i)
			continue
		_apply_obsidian_material(inst)
		var meta := {
			"res": "obsidian", "kind": "ore", "yield": "obsidian",
			"yield_amount": OBSIDIAN_YIELD, "hold_time": 2.6, "verb": "开采",
			# 黑曜石比燧石硬：徒手只能敲出碎屑，必须带镐；黑曜石镐也能开。
			"tool_gate": ["stone_pickaxe", "iron_pickaxe", "obsidian_pickaxe"],
			"respawn_time": OBSIDIAN_RESPAWN,
		}
		_attach_harvestable(inst, meta, "rocks/coal_ore", sc)
		inst.set_meta(&"obsidian_index", i)
		inst.set_meta(&"biome", "desert")
		inst.add_to_group(&"obsidian_node")
		print("[world][glass] 黑曜石节点 %d c=(%.1f,%.1f) r=%.2f sc=%.2f" % [
			i, p.x, p.y, rr, sc])

func _build_cold_slice() -> void:
	var _trace := "--perf-trace" in OS.get_cmdline_user_args()
	var _t_slice := Time.get_ticks_usec()
	if _cold_slice_done:
		return
	_cold_slice_done = true
	if _cold_site == Vector2.ZERO:
		return
	var root := Node3D.new()
	root.name = "ColdSlice"
	add_child(root)
	# 原始地面高度（不含冷地 cut）；泉底/水面都从这里减，保证三者用同一基准。
	var base_y := _cold_base_y
	var water_y := base_y - COLD_WATER_DROP
	await _build_cold_snow(root, _cold_site, base_y)
	if _trace:
		print("[perf][cold] snow=%.0fms" % ((Time.get_ticks_usec() - _t_slice) / 1000.0))
	await _phase_yield()

	# 地热泉：地形碗 + 局部水盘。回温由 survival 按 5 m 半径结算。
	var spring := Node3D.new()
	spring.name = "HotSpring"
	spring.position = Vector3(_cold_site.x, water_y, _cold_site.y)
	spring.add_to_group(&"hot_spring")
	spring.set_meta(&"radius", HOT_SPRING_RADIUS)
	# 水盘：不是圆柱片。水面轮廓按「等深线 + 角向抖动」走，边缘再多伸 12 cm
	# 藏进地形唇下，所以读者看到的水岸线 = 地形与水面的交线，天然是湾不是圆。
	_build_cold_pool(spring)
	await _phase_yield()
	var glow := OmniLight3D.new()
	# 泉面不再叠 foam 环：那圈半透明 torus 在水线处留下一条灰线，像人工池沿。
	# 水盘略伸到雪盖下面，让雪唇自己压住水边，岸线由地形和雪盖一起收。
	glow.name = "Glow"
	glow.light_color = Color(0.32, 0.80, 0.72)
	glow.light_energy = 0.30
	glow.omni_range = 9.0
	# 灯要吊高：原来离水面 0.6 m、能量 0.38，等于给水面打了层青色底光，
	# 顶点色做的「中心深、岸边浅」被冲成一片均匀的青——这就是第一版像泳池的原因。
	glow.position = Vector3(0, 2.4, 0)
	spring.add_child(glow)
	_build_cold_steam(spring)
	await _phase_yield()
	root.add_child(spring)
	await _phase_yield()

	# 泉缘：岸线全部交给雪毯的内圈（pow 加密到离水 1 m 内），只压石唇。
	_build_cold_rim(root)
	if _trace:
		print("[perf][cold] spring=%.0fms" % ((Time.get_ticks_usec() - _t_slice) / 1000.0))
	await _phase_yield()

	# 3 个霜脂节点：围绕泉 12~14 m，全部在雪线内；respawn 240 s。
	# 三株霜脂不是复制品：一株高瘦、一株被雪压歪、一株只剩半截。
	# 低模里同一造型转个 Y 就出三份，玩家一眼看穿；高度/倾斜/断枝/脂位置各配一套。
	var frost_offsets := [
		Vector2(13.0, 4.0), Vector2(-12.0, 10.0), Vector2(-14.0, -9.0),
	]
	var f_h := [1.32, 1.00, 0.56]
	var f_top := [0.16, 0.235, 0.30]
	var f_bot := [0.26, 0.34, 0.40]
	var f_tilt := [Vector3(0.03, 0.0, 0.10), Vector3(0.14, 0.0, 0.34), Vector3(0.02, 0.0, -0.06)]
	var f_has_branch := [true, true, false]
	var f_branch_len := [0.95, 0.72, 0.0]
	var f_branch_rot := [-0.95, -1.18, 0.0]
	var f_resin := [
		[Vector3(0.14, 0.74, 0.10), Vector3(-0.18, 0.46, -0.05), Vector3(0.15, 1.06, 0.06)],
		[Vector3(0.22, 0.36, 0.07), Vector3(-0.15, 0.62, -0.09), Vector3(0.16, 0.84, 0.03)],
		[Vector3(0.24, 0.26, 0.10), Vector3(-0.22, 0.32, -0.06), Vector3(0.10, 0.48, 0.08), Vector3(-0.07, 0.17, 0.17)],
	]
	for i in frost_offsets.size():
		var fp: Vector2 = _cold_site + frost_offsets[i]
		var fy := ground_h(fp.x, fp.y)
		var res_name := "harvest/frost_resin_%d" % i
		var host := Node3D.new()
		host.name = "FrostResin%d" % i
		host.position = Vector3(fp.x, fy, fp.y)
		host.rotation = Vector3(0, float(i) * 1.3, 0)
		var h := float(f_h[i])

		# 根部的霜壳：一圈很薄的白蓝色晶体，告诉玩家这里比周围更冷。
		var crust := MeshInstance3D.new()
		crust.name = "FrostCrust"
		var cm := CylinderMesh.new()
		cm.top_radius = float(f_bot[i]) + 0.46
		cm.bottom_radius = float(f_bot[i]) + 0.60
		cm.height = 0.045
		crust.mesh = cm
		var frost_mat := StandardMaterial3D.new()
		frost_mat.albedo_color = Color(0.78, 0.86, 0.92, 0.85)
		frost_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		frost_mat.roughness = 0.55
		frost_mat.emission_enabled = true
		frost_mat.emission = Color(0.20, 0.32, 0.38)
		frost_mat.emission_energy_multiplier = 0.20
		crust.material_override = frost_mat
		crust.position = Vector3(0, 0.025, 0)
		host.add_child(crust)

		var trunk := MeshInstance3D.new()
		trunk.name = "Trunk"
		var tm := CylinderMesh.new()
		tm.top_radius = float(f_top[i])
		tm.bottom_radius = float(f_bot[i])
		tm.height = h
		trunk.mesh = tm
		var bark := StandardMaterial3D.new()
		# 树皮是风化的灰褐，不是巧克力棕：雪面上纯深棕会读成"插了一根木头"。
		bark.albedo_color = Color(0.43, 0.39, 0.35)
		bark.roughness = 0.95
		trunk.material_override = bark
		trunk.position = Vector3(0, h * 0.5, 0)
		trunk.rotation = f_tilt[i]
		host.add_child(trunk)

		# 断枝：高瘦那株朝外挑，歪的那株更陡，半截那株没有——剪影才不是一根杆。
		var tip := Vector3.ZERO
		if f_has_branch[i]:
			var blen := float(f_branch_len[i])
			var brot := float(f_branch_rot[i])
			var branch := MeshInstance3D.new()
			branch.name = "Branch"
			var bm2 := CylinderMesh.new()
			bm2.top_radius = 0.05
			bm2.bottom_radius = 0.10
			bm2.height = blen
			branch.mesh = bm2
			branch.material_override = bark
			branch.position = Vector3(0.24, h - 0.12, 0.02)
			branch.rotation = Vector3(0, 0, brot)
			host.add_child(branch)
			# 圆柱沿 +Y，绕 Z 转 brot 后轴向 = (-sin(brot), cos(brot))。
			tip = Vector3(0.24 - sin(brot) * blen * 0.5, h - 0.12 + cos(brot) * blen * 0.5, 0.03)

		# 顶上的雪帽 + 断枝末端的两根冰锥：比多加几个球更能说明"这里在结霜"。
		var snow_cap_mat := StandardMaterial3D.new()
		snow_cap_mat.albedo_color = Color(0.93, 0.96, 1.0, 1.0)
		snow_cap_mat.roughness = 0.85
		var cap := MeshInstance3D.new()
		cap.name = "SnowCap"
		var cm2 := CylinderMesh.new()
		# 低矮的雪丘，不是一块盖上去的白盖：底半径收进树桩内径，几乎不露侧壁，
		# 否则 3 cm 高的圆柱侧壁落在阴影里，整颗树桩读成「戴了个桶盖」。
		cm2.top_radius = float(f_top[i]) * 0.62
		cm2.bottom_radius = float(f_top[i]) * 1.02
		cm2.height = 0.045
		cap.mesh = cm2
		cap.material_override = snow_cap_mat
		cap.position = Vector3(0.02, h - 0.018, 0.01)
		host.add_child(cap)
		var ice_mat := StandardMaterial3D.new()
		ice_mat.albedo_color = Color(0.74, 0.87, 0.94, 0.78)
		ice_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		ice_mat.roughness = 0.18
		ice_mat.emission_enabled = true
		ice_mat.emission = Color(0.16, 0.26, 0.30)
		ice_mat.emission_energy_multiplier = 0.20
		if tip != Vector3.ZERO:
			for j in range(2):
				var ice := MeshInstance3D.new()
				ice.name = "Icicle%d" % j
				var im := CylinderMesh.new()
				im.top_radius = 0.040 - 0.010 * float(j)
				im.bottom_radius = 0.0
				im.height = 0.26 - 0.06 * float(j)
				ice.mesh = im
				ice.material_override = ice_mat
				ice.position = tip + Vector3(-0.04 - 0.07 * float(j), -0.02, 0.01 + 0.03 * float(j))
				ice.rotation = Vector3(0, 0, PI)
				host.add_child(ice)

		var resin_mat := StandardMaterial3D.new()
		resin_mat.albedo_color = Color(0.64, 0.30, 0.06)
		resin_mat.roughness = 0.16
		resin_mat.metallic = 0.0
		resin_mat.emission_enabled = true
		resin_mat.emission = Color(0.38, 0.12, 0.02)
		resin_mat.emission_energy_multiplier = 0.32
		var resin_positions: Array = f_resin[i]
		for j in range(resin_positions.size()):
			var resin := MeshInstance3D.new()
			resin.name = "Resin%d" % j
			var rm := SphereMesh.new()
			rm.radius = 0.085 - 0.010 * float(j)
			rm.height = 0.30 - 0.03 * float(j)
			resin.mesh = rm
			resin.material_override = resin_mat
			resin.position = resin_positions[j]
			host.add_child(resin)

		var meta := {
			"res": res_name,
			"yield": "frost_resin",
			"yield_amount": 1,
			"respawn_time": FROST_RESPAWN,
			"verb": "采集",
		}
		_attach_harvestable(host, meta, res_name, 1.0)
		root.add_child(host)
	if _trace:
		print("[perf][cold] total=%.0fms" % ((Time.get_ticks_usec() - _t_slice) / 1000.0))

## ---- 冷地泉的最终美术：水岸 / 石唇 / 雪毯 ----
##
## 灰盒阶段的问题：水盘是 CylinderMesh，正圆；雪毯是一张浮在白平台上的白饼；
## 泉缘什么都没有，白（雪）和青（水）直接硬碰。这里三件一起改：
##   ① 水面轮廓 = 地形等深线（_cold_rim_r），边缘藏进地形唇下 → 岸线天然不规则；
##   ② 水线外铺一圈湿砾石，再压一圈半浸在水里的自然石（程序生成的低模石块）；
##   ③ 雪毯内沿跟着水线走、外沿加抖动 + 下摆（skirt），不再是一张浮饼。

func _build_cold_pool(spring: Node3D) -> void:
	var segs := 96
	var rings := 6
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var t0 := 1.0 / float(rings)
	for s in range(segs):
		var a0 := TAU * float(s) / float(segs)
		var a1 := TAU * float(s + 1) / float(segs)
		_st_col_tri(st, Vector3.ZERO, _cold_pool_p(a0, t0), _cold_pool_p(a1, t0),
			_cold_pool_col(0.0), _cold_pool_col(t0), _cold_pool_col(t0))
	for ring in range(2, rings + 1):
		var ta := float(ring - 1) / float(rings)
		var tb := float(ring) / float(rings)
		for s in range(segs):
			var a0 := TAU * float(s) / float(segs)
			var a1 := TAU * float(s + 1) / float(segs)
			var p00 := _cold_pool_p(a0, ta)
			var p01 := _cold_pool_p(a1, ta)
			var p10 := _cold_pool_p(a0, tb)
			var p11 := _cold_pool_p(a1, tb)
			_st_col_tri(st, p00, p10, p11, _cold_pool_col(ta), _cold_pool_col(tb), _cold_pool_col(tb))
			_st_col_tri(st, p00, p11, p01, _cold_pool_col(ta), _cold_pool_col(tb), _cold_pool_col(ta))
	st.generate_normals()
	var mesh := st.commit()
	if mesh == null:
		return
	var pool := MeshInstance3D.new()
	pool.name = "Pool"
	pool.mesh = mesh
	pool.material_override = _cold_pool_material()
	spring.add_child(pool)

## 泉的水面材质：顶点色给深浅，shader 只负责两件事——
## ① 顶点层 2~3 cm 的慢波动（中心大、靠岸收），让水面不是一块玻璃板；
## ② 片元层轻微法线扰动，低机位能看到细碎的高光在动。
## 幅度都刻意压小：泉要读"热而静"，不是海浪。
func _cold_pool_material() -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode cull_disabled, specular_schlick_ggx;

uniform float rim_max = 8.4;
uniform float chop = 0.026;

void vertex() {
	float rr = length(VERTEX.xz) / rim_max;
	float k = clamp(1.0 - rr * rr, 0.0, 1.0);
	float w = sin(TIME * 1.15 + VERTEX.x * 1.9) + 0.8 * sin(TIME * 0.83 + VERTEX.z * 2.6);
	VERTEX.y += w * chop * k;
}

void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 0.70;
	SPECULAR = 0.22;
	vec3 n = NORMAL;
	n.x += sin(TIME * 1.35 + VERTEX.x * 2.4 + VERTEX.z * 1.6) * 0.05;
	n.z += cos(TIME * 1.05 + VERTEX.z * 2.9 - VERTEX.x * 1.2) * 0.05;
	NORMAL = normalize(n);
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("rim_max", COLD_RIM_BASE_R * 1.18)
	m.set_shader_parameter("chop", 0.026)
	return m

func _cold_pool_p(ang: float, t: float) -> Vector3:
	var r := (_cold_rim_r(ang) + COLD_WATER_MARGIN) * t
	# 水面不是一块玻璃板：给 1.2 cm 的静态起伏，切线方向的光会碎成小块，
	# 低模水面就是靠这点「碎」才不像塑料。振幅远小于碗深，不影响踩水判定。
	var y := (0.030 * sin(ang * 9.0 + t * 7.0) + 0.014 * sin(ang * 15.0 - t * 11.0)) * (1.0 - t * t)
	return Vector3(cos(ang) * r, y, sin(ang) * r)

## 越靠岸越浅：中心是深青，岸边偏亮偏绿——这张「深度」只用顶点色表达，
## 不贴图，也不靠透明度（透明会在雪面上透出白碗，反而更像塑料）。
func _cold_pool_col(t: float) -> Color:
	if t < 0.60:
		return Color(0.004, 0.026, 0.036).lerp(Color(0.010, 0.062, 0.070), t / 0.60)
	return Color(0.010, 0.062, 0.070).lerp(Color(0.048, 0.165, 0.152), (t - 0.60) / 0.40)

func _st_col_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3,
		ca: Color, cb: Color, cc: Color) -> void:
	st.set_color(ca)
	st.add_vertex(a)
	st.set_color(cb)
	st.add_vertex(b)
	st.set_color(cc)
	st.add_vertex(c)

## 沿某方向二分出「地面正好等于水面」的半径。
## 岸线是抖动的，固定半径上的地面高度能差 0.5 m：同一圈石头有的悬在湿泥带上，
## 有的整块沉到水下只剩一片薄三角。石唇要按水面定位，不能按几何半径定位。
func _cold_waterline_r(ang: float) -> float:
	var lo := _cold_rim_r(ang) - 1.2
	var hi := _cold_rim_r(ang) + 0.8
	var wy := _cold_base_y - COLD_WATER_DROP
	var ca := cos(ang)
	var sa := sin(ang)
	for i in range(16):
		var mid := (lo + hi) * 0.5
		if ground_h(_cold_site.x + ca * mid, _cold_site.y + sa * mid) > wy:
			hi = mid
		else:
			lo = mid
	return (lo + hi) * 0.5

## 泉缘石：76 颗小石 + 6 颗框景大石，全部程序生成（20 面体抖动 + 平法线）。
## 石心压到地面下 0.42 倍直径，靠水那侧自然会半浸在水里——这是「池壁」的来源，
## 不是砌一圈石头，而是这口泉自己把石头顶出来的样子。
func _build_cold_rim(root: Node3D) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(seed_value) * 131 + 7
	var mat := _cold_stone_material()
	# 水面已经「齐岸」（COLD_WATER_DROP 0.10），石块不能再按地形高度埋：
	# 否则整圈石头都泡在水下，只剩几个尖。石心至少压在水面上 0.1 倍直径以内。
	var wy := _cold_base_y - COLD_WATER_DROP
	var count := 76
	for i in range(count):
		if rng.randf() < 0.22:
			continue
		var ang := TAU * float(i) / float(count) + rng.randf_range(-0.05, 0.05)
		# 石唇要卡在「水线」上，而不是卡在固定的 _cold_rim_r 上：
		# 岸线是抖动的，同一圈半径有的地方高出水面 0.3 m（露湿泥带），有的地方沉在水下 0.2 m
		# （石块只剩一片薄三角浮在水面）。按水面反算半径，整圈石头才会一致地半浸。
		var rad := _cold_waterline_r(ang) + rng.randf_range(-0.10, 0.30)
		var px := _cold_site.x + cos(ang) * rad
		var pz := _cold_site.y + sin(ang) * rad
		var s := rng.randf_range(0.40, 0.85)
		if rng.randf() < 0.16:
			s *= 1.45
		var mi := MeshInstance3D.new()
		mi.name = "RimStone%d" % i
		mi.mesh = _cold_rock_mesh(rng, rng.randf_range(0.78, 1.06), 0.0, true)
		mi.material_override = mat
		mi.position = Vector3(px, ground_h(px, pz) - s * 0.28, pz)
		mi.scale = Vector3(s, s, s)
		mi.rotation.y = rng.randf() * TAU
		root.add_child(mi)
	# 水面到雪线之间是一段 0.6 m 高的碗壁，只靠稀疏立石会露出地形本色，
	# 远看是一道棕色沙带（v2f 实拍右侧就是）。补一圈半浸的小砾石把它铺满：
	# 这才是「池壁石圈」——不是砌墙，是泉把碎石顶到岸边。
	for i in range(96):
		var ang := TAU * float(i) / 96.0 + rng.randf_range(-0.04, 0.04)
		var rad := _cold_waterline_r(ang) + rng.randf_range(-0.42, 0.04)
		var px := _cold_site.x + cos(ang) * rad
		var pz := _cold_site.y + sin(ang) * rad
		var s := rng.randf_range(0.26, 0.50)
		var mg := MeshInstance3D.new()
		mg.name = "RimGravel%d" % i
		mg.mesh = _cold_rock_mesh(rng, rng.randf_range(0.80, 1.00), 0.0, true)
		mg.material_override = mat
		mg.position = Vector3(px, ground_h(px, pz) - s * 0.22, pz)
		mg.scale = Vector3(s, s, s)
		mg.rotation.y = rng.randf() * TAU
		root.add_child(mg)
	# 大石：6 个方位，间隔不等，离水线 1.2~2.6 m；只做框景与遮挡，不做碰撞。
	for i in range(6):
		var ang := TAU * float(i) / 6.0 + rng.randf_range(-0.22, 0.22)
		var rr2 := _cold_rim_r(ang)
		var rad2 := rr2 + rng.randf_range(1.2, 2.6)
		var px2 := _cold_site.x + cos(ang) * rad2
		var pz2 := _cold_site.y + sin(ang) * rad2
		var s2 := rng.randf_range(0.95, 1.35)
		var mi2 := MeshInstance3D.new()
		mi2.name = "RimBoulder%d" % i
		mi2.mesh = _cold_rock_mesh(rng, rng.randf_range(0.88, 1.12), 0.0, true)
		mi2.material_override = mat
		mi2.position = Vector3(px2, ground_h(px2, pz2) - s2 * 0.32, pz2)
		mi2.scale = Vector3(s2, s2, s2)
		mi2.rotation.y = rng.randf() * TAU
		root.add_child(mi2)
	# 两件「有人来过」的东西：一只木桶、一座压石堆。
	# 低模卡通里，一个能看懂的日用品，比再加二十块石头更能让场景落地。
	var bucket_ang := 5.30
	var bucket_rad := _cold_rim_r(bucket_ang) + 1.85
	var bx := _cold_site.x + cos(bucket_ang) * bucket_rad
	var bz := _cold_site.y + sin(bucket_ang) * bucket_rad
	var bucket := Node3D.new()
	bucket.name = "HotSpringBucket"
	bucket.position = Vector3(bx, ground_h(bx, bz), bz)
	bucket.rotation.y = bucket_ang + 0.4
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.40, 0.31, 0.21)
	wood.roughness = 0.92
	var body := MeshInstance3D.new()
	body.name = "Body"
	var bmesh := CylinderMesh.new()
	bmesh.top_radius = 0.21
	bmesh.bottom_radius = 0.16
	bmesh.height = 0.30
	bmesh.radial_segments = 10
	body.mesh = bmesh
	body.material_override = wood
	body.position = Vector3(0, 0.15, 0)
	bucket.add_child(body)
	var metal := StandardMaterial3D.new()
	metal.albedo_color = Color(0.20, 0.20, 0.22)
	metal.roughness = 0.78
	metal.metallic = 0.40
	var band := MeshInstance3D.new()
	band.name = "Band"
	var bandm := CylinderMesh.new()
	bandm.top_radius = 0.215
	bandm.bottom_radius = 0.215
	bandm.height = 0.05
	bandm.radial_segments = 10
	band.mesh = bandm
	band.material_override = metal
	band.position = Vector3(0, 0.26, 0)
	bucket.add_child(band)
	var bucket_water := MeshInstance3D.new()
	bucket_water.name = "Water"
	var wm := CylinderMesh.new()
	wm.top_radius = 0.19
	wm.bottom_radius = 0.19
	wm.height = 0.01
	wm.radial_segments = 10
	bucket_water.mesh = wm
	var wmat := StandardMaterial3D.new()
	wmat.albedo_color = Color(0.10, 0.30, 0.30)
	wmat.roughness = 0.40
	bucket_water.material_override = wmat
	bucket_water.position = Vector3(0, 0.285, 0)
	bucket.add_child(bucket_water)
	root.add_child(bucket)
	var cairn_ang := 2.35
	var cairn_rad := _cold_rim_r(cairn_ang) + 2.40
	var cx := _cold_site.x + cos(cairn_ang) * cairn_rad
	var cz := _cold_site.y + sin(cairn_ang) * cairn_rad
	var cairn := Node3D.new()
	cairn.name = "Cairn"
	cairn.position = Vector3(cx, ground_h(cx, cz), cz)
	var cairn_sizes := [0.62, 0.48, 0.34, 0.22]
	var cairn_ys := [0.00, 0.32, 0.56, 0.76]
	for i in range(4):
		var cs := MeshInstance3D.new()
		cs.name = "CairnStone%d" % i
		cs.mesh = _cold_rock_mesh(rng, 0.55, 0.0)
		cs.material_override = mat
		cs.scale = Vector3.ONE * float(cairn_sizes[i])
		cs.position = Vector3(rng.randf_range(-0.05, 0.05), float(cairn_ys[i]), rng.randf_range(-0.05, 0.05))
		cs.rotation.y = rng.randf() * TAU
		cairn.add_child(cs)
	root.add_child(cairn)
	# 雪原上的露头大石：4 处，半埋、离泉 14~19 m。
	# 白色台地如果只有泉一个焦点，远处就是一张白纸；露头负责给"尺度"和"方向"。
	var outs: Array[Vector2] = [Vector2(1.15, 15.0), Vector2(2.95, 18.0), Vector2(4.20, 14.5), Vector2(5.60, 17.5)]
	for i in range(outs.size()):
		var ang4 := outs[i].x + rng.randf_range(-0.12, 0.12)
		var rad4 := outs[i].y + rng.randf_range(-1.0, 1.0)
		var px4 := _cold_site.x + cos(ang4) * rad4
		var pz4 := _cold_site.y + sin(ang4) * rad4
		var s4 := rng.randf_range(1.05, 1.55)
		var mi4 := MeshInstance3D.new()
		mi4.name = "SnowOutcrop%d" % i
		mi4.mesh = _cold_rock_mesh(rng, rng.randf_range(0.50, 0.72), 0.0, true)
		mi4.material_override = mat
		mi4.position = Vector3(px4, ground_h(px4, pz4) - s4 * 0.28, pz4)
		mi4.scale = Vector3(s4, s4, s4)
		mi4.rotation.y = rng.randf() * TAU
		root.add_child(mi4)
	# 风蚀露出的碎石：散在雪面上，专门用来打断整片白。
	for i in range(26):
		var ang3 := rng.randf() * TAU
		var rad3 := rng.randf_range(9.2, 19.0)
		var px3 := _cold_site.x + cos(ang3) * rad3
		var pz3 := _cold_site.y + sin(ang3) * rad3
		var s3 := rng.randf_range(0.09, 0.18)
		var mi3 := MeshInstance3D.new()
		mi3.name = "SnowPebble%d" % i
		mi3.mesh = _cold_rock_mesh(rng, rng.randf_range(0.45, 0.70), 0.0, true)
		mi3.material_override = mat
		mi3.position = Vector3(px3, ground_h(px3, pz3) + 0.13 - s3 * 0.45, pz3)
		mi3.scale = Vector3(s3, s3, s3)
		mi3.rotation.y = rng.randf() * TAU
		root.add_child(mi3)

## 湿砾石岸带：水线到雪毯之间那一圈。地形 shader 的冷地 uniform 在区块材质上不可靠
## （实拍里整段没生效，岸带露出底色），所以改回几何——但这次是「抬起来的一条岸」：
## 比地形高 6~9 cm，1 m 地形网格插值最多差 3 cm，戳不穿，也就不会再出白纸片。
func _build_cold_shore(root: Node3D) -> void:
	var segs := 128
	var rings := 6
	var radii := [0.02, 0.17, 0.34, 0.55, 0.74, 0.90]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var pts: Array[PackedVector3Array] = []
	var cols: Array[PackedColorArray] = []
	for ri in range(rings):
		var row := PackedVector3Array()
		var crow := PackedColorArray()
		for s in range(segs + 1):
			var ang := TAU * float(s) / float(segs)
			var rad: float = _cold_rim_r(ang) + float(radii[ri])
			var p := _cold_site + Vector2(cos(ang), sin(ang)) * rad
			var y := ground_h(p.x, p.y) + 0.065 + 0.010 * sin(ang * 17.0 + float(ri) * 2.1)
			row.append(Vector3(p.x, y, p.y))
			var g := sin(ang * 23.0 + float(ri) * 1.7) * 0.030 + sin(ang * 7.0 - 1.2) * 0.020
			# 内两圈是湿砾石（暗），第三圈是雪泥过渡，外侧三圈直接走雪色——
			# 这样从水面到雪毯是一条连续的「湿 → 雪」，不会出现一条黑胶带。
			var base: Color
			if ri <= 1:
				base = Color(0.052, 0.058, 0.065)
			elif ri == 2:
				base = Color(0.60, 0.63, 0.66)
			else:
				base = Color(0.91, 0.945, 0.98)
			crow.append(Color(clampf(base.r + g, 0.0, 1.0), clampf(base.g + g, 0.0, 1.0),
				clampf(base.b + g, 0.0, 1.0)))
		pts.append(row)
		cols.append(crow)
	for ri in range(rings - 1):
		for s in range(segs):
			var a := pts[ri][s]
			var b := pts[ri][s + 1]
			var c := pts[ri + 1][s + 1]
			var d := pts[ri + 1][s]
			_shore_vert(st, a, cols[ri][s])
			_shore_vert(st, b, cols[ri][s + 1])
			_shore_vert(st, c, cols[ri + 1][s + 1])
			_shore_vert(st, a, cols[ri][s])
			_shore_vert(st, c, cols[ri + 1][s + 1])
			_shore_vert(st, d, cols[ri + 1][s])
	var mesh := st.commit()
	if mesh == null:
		return
	var mi := MeshInstance3D.new()
	mi.name = "ColdShore"
	mi.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1, 1, 1, 1)
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.86
	mat.metallic = 0.0
	# 岸带几乎水平：法线一律朝上，绕序就不用管了（省得再按投影方向翻面）。
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)

func _shore_vert(st: SurfaceTool, v: Vector3, c: Color) -> void:
	st.set_color(c)
	st.set_normal(Vector3.UP)
	st.add_vertex(v)

func _cold_stone_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1, 1, 1, 1)
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.90
	mat.metallic = 0.0
	return mat

## 低模石块：正二十面体的 12 个顶点做径向抖动，20 个面各自平法线。
## 顶点色按面朝向：朝上的面按 snowcap 概率覆霜白，侧面是冷灰石，背光面压暗。
## 用 snowcap 而不是一律挂白：小石全白会读成一地碎纸片（第一版实拍就是这样）。
## 20 面体抖动做成石块。`detailed=true` 时把每个三角再切 4 块（共用边中点，不留缝）：
## 单块面积缩到 1/4，石块才有「体积」，不会在俯视角下读成一片片折纸。
func _cold_rock_mesh(rng: RandomNumberGenerator, squash: float, snowcap: float = 0.0,
		detailed: bool = false) -> ArrayMesh:
	var tt := 1.618034
	var base: Array[Vector3] = [
		Vector3(-1, tt, 0), Vector3(1, tt, 0), Vector3(-1, -tt, 0), Vector3(1, -tt, 0),
		Vector3(0, -1, tt), Vector3(0, 1, tt), Vector3(0, -1, -tt), Vector3(0, 1, -tt),
		Vector3(tt, 0, -1), Vector3(tt, 0, 1), Vector3(-tt, 0, -1), Vector3(-tt, 0, 1),
	]
	var norm_base: Array[Vector3] = []
	for v in base:
		norm_base.append(v.normalized())
	# 面表在「未抖动」的球上算死，抖动后不会把相邻面误连成面。
	var faces: Array = []
	for i in range(12):
		for j in range(i + 1, 12):
			for k in range(j + 1, 12):
				if (norm_base[i].distance_to(norm_base[j]) < 1.2
						and norm_base[j].distance_to(norm_base[k]) < 1.2
						and norm_base[i].distance_to(norm_base[k]) < 1.2):
					faces.append([i, j, k])
	var pts: Array[Vector3] = []
	for i in range(norm_base.size()):
		pts.append(norm_base[i] * rng.randf_range(0.86, 1.10))
	var tris: Array = []
	var mid_cache := {}
	for f in faces:
		var ia := int(f[0])
		var ib := int(f[1])
		var ic := int(f[2])
		if not detailed:
			tris.append([pts[ia], pts[ib], pts[ic]])
			continue
		var mids: Array[Vector3] = []
		for e in range(3):
			var i0: int = int(f[e])
			var i1: int = int(f[(e + 1) % 3])
			var key := "%d_%d" % [mini(i0, i1), maxi(i0, i1)]
			if not mid_cache.has(key):
				mid_cache[key] = _cold_rock_mid(rng, pts[i0], pts[i1])
			mids.append(mid_cache[key])
		tris.append([pts[ia], mids[0], mids[2]])
		tris.append([mids[0], pts[ib], mids[1]])
		tris.append([mids[2], mids[1], pts[ic]])
		tris.append([mids[0], mids[1], mids[2]])
	var yaw := rng.randf() * TAU
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for t in tris:
		var a: Vector3 = t[0]
		var b: Vector3 = t[1]
		var c: Vector3 = t[2]
		a.y *= squash
		b.y *= squash
		c.y *= squash
		a = a.rotated(Vector3.UP, yaw)
		b = b.rotated(Vector3.UP, yaw)
		c = c.rotated(Vector3.UP, yaw)
		var n := (b - a).cross(c - a)
		if n.length() < 0.000001:
			continue
		n = n.normalized()
		# 统一朝外：法线应与面心同向，否则背面朝上会读出「缺一块」。
		if n.dot((a + b + c) / 3.0) < 0.0:
			n = -n
		var snow := n.y > 0.72 and rng.randf() < snowcap
		var base_col: Color
		if snow:
			# 别用接近纯白：石块上的霜要带蓝，才不会和雪面糊成一片白纸。
			base_col = Color(0.78, 0.84, 0.90)
		else:
			var g := rng.randf_range(-0.030, 0.030)
			# 冷灰偏蓝的湿石：比雪暗两档，才压得住白底。
			base_col = Color(0.165 + g, 0.185 + g, 0.215 + g)
			if n.y < -0.15:
				base_col = base_col.darkened(0.28)
		for v3 in [a, b, c]:
			st.set_color(base_col)
			st.set_normal(n)
			st.add_vertex(v3)
	return st.commit()

func _cold_rock_mid(rng: RandomNumberGenerator, a: Vector3, b: Vector3) -> Vector3:
	var d := (a + b) * 0.5
	var r := d.length()
	if r < 0.0001:
		return d
	return d / r * r * rng.randf_range(0.965, 1.045)

func _snow_grain_texture() -> ImageTexture:
	# 很轻的雪面颗粒：只压住纯白平涂，不把雪面做成噪点电视。
	var s := 96
	var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = int(seed_value) * 977 + 71
	for y in range(s):
		for x in range(s):
			var n: float = 0.93 + rng.randf() * 0.055 + sin(float(x) * 0.21) * 0.008
			img.set_pixel(x, y, Color(n * 0.96, n * 0.985, 1.0, 1.0))
	return ImageTexture.create_from_image(img)

func _build_cold_snow(root: Node3D, center: Vector2, base_y: float) -> void:
	# 冷地不是“白色圆石阵”。先铺一层贴合地形的低模雪毯（不透明白色网格，
	# 边缘做成不规则缺口），再在雪毯上放少量很扁的雪包做起伏。雪毯不透明，
	# 所以不会重蹈之前 Decal / 透明雪网格在斜坡上拉条纹、出三角洞的问题。
	var snow_mat := StandardMaterial3D.new()
	snow_mat.albedo_color = Color(0.94, 0.97, 1.0)
	snow_mat.albedo_texture = _snow_grain_texture()
	snow_mat.texture_repeat = true
	snow_mat.vertex_color_use_as_albedo = true
	snow_mat.roughness = 0.90
	snow_mat.metallic = 0.0
	snow_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	await _build_cold_snow_blanket(root, center, snow_mat)

	# 雪脊试过一版（10~15 m 长条），从高处看是一块块白布，边缘全是直线——已删。
	# 起伏交给雪毯的 swell，地物交给泉缘石与露头。

	# 半埋雪帽石：8 处只露上半，把这张白纸拆成有前后关系的团块。
	# 放在 10~19 m，正好一圈压在雪毯内圈上，从泉边看过去有遮挡层次。
	var rng := RandomNumberGenerator.new()
	rng.seed = int(seed_value) * 613 + 29
	var rock_mat := _cold_stone_material()
	for i in range(8):
		var ang := TAU * float(i) / 8.0 + rng.randf_range(-0.30, 0.30)
		var rad := rng.randf_range(10.0, 19.0)
		var p := center + Vector2(cos(ang), sin(ang)) * rad
		var h := ground_h(p.x, p.y)
		var s := rng.randf_range(0.55, 0.95)
		var mi := MeshInstance3D.new()
		mi.name = "SnowBoulder%d" % i
		mi.mesh = _cold_rock_mesh(rng, rng.randf_range(0.55, 0.85), 0.0)
		mi.material_override = rock_mat
		mi.position = Vector3(p.x, h - s * 0.30, p.y)
		mi.scale = Vector3(s, s, s)
		mi.rotation.y = rng.randf() * TAU
		root.add_child(mi)

	# 小雪粒：范围只覆盖冷地切片，不做全图天气。
	var flakes := GPUParticles3D.new()
	flakes.name = "ColdSnowfall"
	flakes.amount = 160
	flakes.lifetime = 7.0
	flakes.preprocess = 3.0
	flakes.position = Vector3(center.x, base_y + 12.0, center.y)
	flakes.visibility_aabb = AABB(Vector3(-22, -4, -22), Vector3(44, 26, 44))
	var fp := ParticleProcessMaterial.new()
	fp.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	fp.emission_box_extents = Vector3(16, 2.0, 16)
	fp.direction = Vector3(0, -1, 0)
	fp.spread = 12.0
	fp.initial_velocity_min = 0.7
	fp.initial_velocity_max = 1.5
	fp.gravity = Vector3(0, -1.1, 0)
	fp.scale_min = 0.055
	fp.scale_max = 0.12
	fp.color = Color(0.90, 0.96, 1.0, 0.85)
	flakes.process_material = fp
	var fq := QuadMesh.new()
	fq.size = Vector2(0.12, 0.12)
	var fmat := StandardMaterial3D.new()
	fmat.albedo_color = Color(1, 1, 1, 1)
	fmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fmat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	fmat.billboard_keep_scale = true
	fq.material = fmat
	flakes.draw_pass_1 = fq
	root.add_child(flakes)

func _build_cold_snow_blanket(root: Node3D, center: Vector2, mat: StandardMaterial3D) -> void:
	# 环形雪毯：内沿跟着水线（不再固定 7.06），外沿四组低频抖动，
	# 外圈最后再落一圈「下摆」到地面——雪是有厚度的一层，不是浮在白平台上的白饼。
	var rings := 12
	var segs := 64
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for ring in range(rings):
		if (_stream_on or _in_async) and ring % 2 == 0:
			await get_tree().process_frame
		for s in range(segs):
			# 两个三角形：a-b-d、b-c-d（a=内圈本段，b=内圈下一段，c=外圈下一段，d=外圈本段）。
			var a := _snow_point(center, ring, s, rings, segs)
			var b := _snow_point(center, ring, s + 1, rings, segs)
			var c := _snow_point(center, ring + 1, s + 1, rings, segs)
			var d := _snow_point(center, ring + 1, s, rings, segs)
			_add_snow_tri(st, a, b, d, ring, rings)
			_add_snow_tri(st, b, c, d, ring, rings)
	# 下摆不再是垂直蓝墙：外沿最后 14% 的半径把抬高收回到 5~6 cm，
	# 雪层自己淡出到地面，远看是雪线，不是一块浮板的侧壁。
	st.generate_normals()
	var mesh := st.commit()
	if mesh == null:
		return
	var mi := MeshInstance3D.new()
	mi.name = "ColdSnowBlanket"
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	root.add_child(mi)

func _cold_snow_inner_r(ang: float) -> float:
	return _cold_rim_r(ang) + COLD_SNOW_INNER_GAP + 0.12 * sin(ang * 13.0 + 1.1) + 0.05 * sin(ang * 23.0 - 0.4)

func _cold_snow_outer_r(ang: float) -> float:
	return (23.0 + sin(ang * 3.0 + 1.3) * 2.2 + sin(ang * 5.0 + 0.4) * 1.5
		+ sin(ang * 9.0 - 0.8) * 0.75 + sin(ang * 13.0 + 2.1) * 0.35)

func _snow_point(center: Vector2, ring: int, seg: int, rings: int, segs: int) -> Vector3:
	var t := float(ring) / float(rings)
	var ang := TAU * float(seg) / float(segs)
	# 内圈加密：pow(t,1.7) 让前两圈挤在离水 1 m 内，湿雪的过渡带才窄。
	var rad: float = lerpf(_cold_snow_inner_r(ang), _cold_snow_outer_r(ang), pow(t, 1.7))
	var p := center + Vector2(cos(ang), sin(ang)) * rad
	var y := ground_h(p.x, p.y)
	# 地形是 1 m 三角，雪面顶点却按环分布；两条线之间地形的小丘会顶穿雪面，
	# 实拍读成几块脏黄奶油斑（v2a/v2b 左侧那几块）。取 0.7 m 邻域的最高地面，
	# 让雪面始终压在地形包络之上——多 4 次 ground_h，代价可以忽略。
	for d in [Vector2(0.7, 0.0), Vector2(-0.7, 0.0), Vector2(0.0, 0.7), Vector2(0.0, -0.7)]:
		y = maxf(y, ground_h(p.x + d.x, p.y + d.y) - 0.03)
	# 内沿只抬高 3 cm：雪唇必须贴在砾石岸上，一旦悬空就会露出白色底面，
	# 远看是一圈撕碎的白纸边（第二版实拍就是这个毛病）。
	var lift := 0.03 + 0.10 * smoothstep(0.0, 0.18, t)
	# 低频起伏：整片雪面不是一块水平板；振幅随半径长到 0.11 m，近岸保持平。
	var swell := (sin(ang * 2.0 + 0.7) * 0.070 + sin(ang * 5.0 - 1.2) * 0.045) * smoothstep(0.05, 0.50, t)
	# 外沿最后 14% 半径把抬高收回地面；顶穿问题改由「顶点高度取邻域最大值」解决（见下）。
	var edge := smoothstep(0.86, 1.0, t)
	y += (lift + swell) * (1.0 - edge)
	if t > 0.04:
		y += sin(ang * 9.0 + float(ring) * 0.9) * 0.015
	return Vector3(p.x, y, p.y)

func _snow_skirt_point(center: Vector2, seg: int, segs: int) -> Vector3:
	var ang := TAU * float(seg) / float(segs)
	var rad := _cold_snow_outer_r(ang) + 0.12
	var p := center + Vector2(cos(ang), sin(ang)) * rad
	return Vector3(p.x, ground_h(p.x, p.y) - 0.06, p.y)

## 每个顶点按它自己的世界位置取色：共享顶点不会出现「同一根棱两种白」的接缝。
## 幅度 3% 以内，目的是让雪面有方向性的明暗，不是做噪点。
func _add_snow_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, ring: int, rings: int) -> void:
	var t := float(ring) / float(rings)
	var base := Color(0.93, 0.96, 1.0).lerp(Color(0.81, 0.87, 0.92), clampf((t - 0.55) / 0.45, 0.0, 1.0))
	# 贴水那一圈是湿雪：暗、偏蓝，一两米内过渡回干雪——雪/水之间才不是一道硬接缝。
	base = base.lerp(Color(0.62, 0.66, 0.70), 1.0 - smoothstep(0.0, 0.16, t))
	var uv_scale := 0.115
	for v in [a, b, c]:
		var nz := sin(v.x * 0.9 + v.z * 1.35) * 0.018 + sin(v.x * 2.1 - v.z * 0.7) * 0.010
		# 风吹雪纹（sastrugi）：沿固定风向拉长的 4~6 m 明暗带，只在雪原中段出现。
		# 顶点间距 1~2 m 表达不了 1 m 以下的条纹，所以只做"大起伏"，不做细纹。
		var band := sin(v.x * 0.35 + v.z * 0.55 + 0.6) * 0.5 + 0.5
		nz += (band - 0.5) * 0.018 * smoothstep(0.12, 0.40, t)
		st.set_color(Color(clampf(base.r + nz, 0.0, 1.0), clampf(base.g + nz, 0.0, 1.0), clampf(base.b + nz * 0.8, 0.0, 1.0)))
		st.set_uv(Vector2(v.x, v.z) * uv_scale)
		st.add_vertex(v)

func _build_cold_steam(spring: Node3D) -> void:
	# 蒸汽粒子做了三版（无贴图纸片 → 柔边大团 → 加大加密），实拍全是"一排白棉花"，
	# 而且四边形边框在深水上看得见。地热不必画汽：改画"水在滚"——
	# 泉心一圈小而亮的沸泡，近岸两团极淡的白沫，比汽柱干净，也更像低模卡通的语汇。
	var tex := _soft_steam_texture()
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.albedo_color = Color(0.90, 0.97, 1.0, 1.0)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.billboard_keep_scale = true
	mat.disable_receive_shadows = true
	var rng := RandomNumberGenerator.new()
	rng.seed = int(seed_value) * 431 + 13
	# 沸泡：16 颗，sqrt 分布让泉心不至于挤成一坨；只贴水面 5 cm，不往上飘。
	# 白沫块试过（3 个大 quad），半浸在水下被水面切出一条直边——已删。
	for i in range(16):
		var ang := rng.randf() * TAU
		var rad := sqrt(rng.randf()) * 2.4
		var sz := rng.randf_range(0.10, 0.22)
		var qm := QuadMesh.new()
		qm.size = Vector2(sz, sz)
		var q := MeshInstance3D.new()
		q.name = "Boil%d" % i
		q.mesh = qm
		q.material_override = mat
		q.position = Vector3(cos(ang) * rad, 0.05, sin(ang) * rad)
		spring.add_child(q)

func _soft_steam_texture() -> ImageTexture:
	var s := 64
	var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
	for y in range(s):
		for x in range(s):
			var d := Vector2(float(x) - s * 0.5, float(y) - s * 0.5).length() / (s * 0.5)
			var a := clampf(1.0 - d, 0.0, 1.0)
			# 三次方而不是二次方：贴图的四个角必须彻底透明，
			# 否则半透明的 Quad 边框会在深色水面上留一个可见的方框。
			a = a * a * a * 0.60
			img.set_pixel(x, y, Color(1, 1, 1, a))
	return ImageTexture.create_from_image(img)

func _register_terrain_water(p: Vector2, radius: float, spot_type: float, kind: String) -> void:	# 先量「没有这口水」的基高，再把盆挖到 y； _spot_busy 挡住固定水面自身递归。
	_spot_busy = true
	var base_h := ground_h(p.x, p.y)
	var rim_lo := INF
	var rim_hi := -INF
	for k in range(8):
		var d := Vector2(cos(TAU * float(k) / 8.0), sin(TAU * float(k) / 8.0))
		var rh := ground_h(p.x + d.x * radius * 1.15, p.y + d.y * radius * 1.15)
		rim_lo = minf(rim_lo, rh)
		rim_hi = maxf(rim_hi, rh)
	_spot_busy = false
	# 水面低于「中心地面 3.2 m」；若外圈更低，再压到外圈最低点下 2.0 m，
	# 避免水墙悬在斜坡外面。绿洲是按盆底来的自然湖；矿区井不是深坑：
	# 井口只比周围地面低 1.05 m，井心再挖 1.35 m，既够游泳触发，
	# 又不会把井拍成一口黑色的竖井。井口土唇在 _spot_delta 的 type6 里补。
	var wy := minf(base_h - 3.2, rim_lo - 2.0)
	if kind == "well":
		wy = base_h - 1.05
	# 局部水位必须高于全局水面，否则会被全局 _build_water 当成普通河床；
	# 沙漠 h≈4.6、矿区 h≥10，这个下限只防御极端低点。
	if wy < WATER_Y + 1.0:
		wy = WATER_Y + 1.0
	var row := {"t": spot_type, "p": p, "r": radius, "h": base_h,
		"y": wy, "dh": 0.0, "a": 0.0, "kind": kind}
	if kind == "oasis":
		# 绿洲里留一块偏西北的沙洲：水面中央仍是水，游泳/取水不受影响；
		# 沙洲只把 0.35r 附近抬到水面上 0.45 m，给岸线一个非圆的落点。
		row["isle"] = p + Vector2(-radius * 0.35, radius * 0.22)
	_terrain_spots.append(row)
	# 池心 + 4.5 m 仍然作为群落植被的净空带；这条与 P0 的批量过滤共用。
	_water_source_zones.append([p, radius + 4.5])
	_reset_spot_memo()
	print("[world][water] %s terrain center=(%.1f, %.1f) r=%.1f water_y=%.2f base_h=%.2f rim=[%.2f,%.2f]" % [
		kind, p.x, p.y, radius, wy, base_h, rim_lo, rim_hi])

func _reset_spot_memo() -> void:
	_spot_mx = INF
	_spot_mz = INF
	_spot_mv = {}

func _mine_strength(x: float, z: float) -> float:
	var best := 0.0
	for m in _mine_zones:
		var p: Vector2 = m["p"]
		var r: float = m["r"]
		var d := Vector2(x, z).distance_to(p)
		if d >= r:
			continue
		best = maxf(best, 1.0 - smoothstep(r * 0.55, r, d))
	return best

## 绿洲岸带：返回该点命中的最近一片绿洲地形湖（固定水体 kind=oasis）。
## 只给地面配色/草群落用，不参与 ground_h（避免水体自身递归）。
func _oasis_at(x: float, z: float, mult: float = 1.72) -> Dictionary:
	var best := {}
	var bd := INF
	for s in _terrain_spots:
		if String(s.get("kind", "")) != "oasis":
			continue
		var p: Vector2 = s["p"]
		var r: float = s["r"]
		var d := Vector2(x, z).distance_to(p)
		if d < r * mult and d < bd:
			bd = d
			best = s
	return best

func _mine_kind(x: float, z: float) -> String:
	for m in _mine_zones:
		var p: Vector2 = m["p"]
		if Vector2(x, z).distance_to(p) < float(m["r"]):
			return String(m["kind"])
	return ""

## 区间内 1，越界后线性衰减到 0（feather 分别为 8 m / 0.12 / 10°）。
func _trap01(v: float, lo: float, hi: float, feather: float) -> float:
	if v < lo:
		return clampf(1.0 - (lo - v) / feather, 0.0, 1.0)
	if v > hi:
		return clampf(1.0 - (v - hi) / feather, 0.0, 1.0)
	return 1.0

## 某树种在这格地形上的适生度：区间内 1，出界后按 8 m / 0.12 / 10° 线性衰减到 0。
func _site_fit(k: String, h: float, wet: float, slope: float) -> float:
	for t in TREE_SITES:
		if String(t["k"]) != k:
			continue
		# T-023 步5（§1.6）：snowpine 是唯一有**硬**高程段的树种——
		# 通用 feather 会把 [86,100] 的适生区外扩到 78–108，验收口径要求
		# 「只出现在 86–100」，所以这里对雪松去掉上下 8 m 的羽化。
		if k == "snowpine" and (h < 86.0 or h > 100.0):
			return 0.0
		var hr: Array = t["h"]
		var wr: Array = t["w"]
		var sr: Array = t["s"]
		return _trap01(h, float(hr[0]), float(hr[1]), SITE_FEATHER_H) \
			* _trap01(wet, float(wr[0]), float(wr[1]), SITE_FEATHER_W) \
			* _trap01(slope, float(sr[0]), float(sr[1]), SITE_FEATHER_S)
	return 0.0

## 当前地形下所有适生树种及权重（按 TREE_SITES 固定顺序）。
func _tree_weights(h: float, wet: float, slope: float) -> Dictionary:
	var out := {}
	for t in TREE_SITES:
		var k := String(t["k"])
		var w := _site_fit(k, h, wet, slope)
		if w > 0.001:
			out[k] = w
	return out

func _tree_pool(h: float, wet: float, slope: float) -> Array:
	return _tree_weights(h, wet, slope).keys()

## 林区（forest region）：520 m 抖动晶格，一个单元一个优势种。
## 一格约 27 公顷，俯视是「几百米见方、单树种连成一大片」的森林；边界是抖动
## 锚点的 Voronoi 棱（自然弯曲），交界 20 m 内只有极轻微过渡。
## 树种与密度分档共用这套格：一格之内树种统一、疏密统一，密林块才连得成片。
const FOREST_CELL := 520.0
const FOREST_JITTER := 0.35        # 锚点抖动比例（×格宽）
const FOREST_EDGE_BLEND := 20.0    # 林区边界混生带宽度（米）

## 格 (cx,cz) 的抖动锚点（世界坐标）。只由格坐标与种子决定，纯函数。

# ---- 接触阴影（2026-11-13）----
# 目的：树/石/枯木等大件在脚下有一块贴地软暗斑，不再是“浮”在地面上。
# 为什么不用 SSAO：SSAO 是屏幕空间的，低多边形、平底、贴地的物件几乎读不出来；
# 草有自己的根墨，树石没有，观感不一致。这里用一张贴在贴地高度的径向渐变面片，
# 所有大件合并进一个 MultiMesh，只多 1 个 draw call。
const BLOB_LIMIT := 9000

func _forest_anchor(c: Vector2i) -> Vector2:
	if _forest_anchor_seed != _region_seed:
		_forest_anchor_cache.clear()
		_forest_anchor_seed = _region_seed
	if _forest_anchor_cache.has(c):
		return _forest_anchor_cache[c]
	var jx := float(int(hash([_region_seed, c.x, c.y, 0xF0E5]) & 0xFFFF)) / 65535.0
	var jz := float(int(hash([_region_seed, c.x, c.y, 0xF0E6]) & 0xFFFF)) / 65535.0
	var p := Vector2((float(c.x) + 0.5 + (jx * 2.0 - 1.0) * FOREST_JITTER) * FOREST_CELL,
		(float(c.y) + 0.5 + (jz * 2.0 - 1.0) * FOREST_JITTER) * FOREST_CELL)
	if _forest_anchor_cache.size() > 4096:
		_forest_anchor_cache.clear()
	_forest_anchor_cache[c] = p
	return p

## 林区分档密度系数：0.45~2.00 的确定性哈希，再按格心湿度往 1.2 拉——湿区偏密林。
## 与树种同一套 520 m 格，所以「密林/疏林」和「树种」是同一块斑块，不会互相打架。
func _forest_density_factor(c: Vector2i) -> float:
	if _forest_dens_seed != _region_seed:
		_forest_dens.clear()
		_forest_dens_seed = _region_seed
	if _forest_dens.has(c):
		return float(_forest_dens[c])
	var t := float(int(hash([_region_seed, c.x, c.y, 0xF0D1]) & 0xFFFF)) / 65535.0
	var v := lerpf(0.45, 2.00, t)
	var a := _forest_anchor(c)
	var ah := ground_h(a.x, a.y)
	var awet := _site(a.x, a.y, ah, _slope_deg(a.x, a.y)).x
	var f := lerpf(v, 1.2, awet * 0.5)
	_forest_dens[c] = f
	if _forest_dens.size() > 4096:
		_forest_dens.clear()
		_forest_dens[c] = f
	return f

## 点所属林区格（最近抖动锚点）。
func _forest_cell(x: float, z: float) -> Vector2i:
	var cx := int(floor(x / FOREST_CELL))
	var cz := int(floor(z / FOREST_CELL))
	var best := INF
	var bc := Vector2i(cx, cz)
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var c := Vector2i(cx + dx, cz + dz)
			var a := _forest_anchor(c)
			var dd := (x - a.x) * (x - a.x) + (z - a.y) * (z - a.y)
			if dd < best:
				best = dd
				bc = c
	return bc

## 点到林区边界的距离（用相邻锚点的中垂线近似，不真算 Voronoi 边）。
func _forest_edge(x: float, z: float, c: Vector2i) -> float:
	var a0 := _forest_anchor(c)
	var p := Vector2(x, z)
	var e := FOREST_CELL * 0.5
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			if dx == 0 and dz == 0:
				continue
			var a := _forest_anchor(Vector2i(c.x + dx, c.y + dz))
			var v := a - a0
			var l2 := v.length_squared()
			if l2 < 1.0:
				continue
			var sd := ((p - a0).dot(v) - l2 * 0.5) / sqrt(l2)
			e = minf(e, -sd)
	return maxf(e, 0.0)

## 林区优势种（TREE_SITES 下标）。在格锚点 ±120 m 的 5 个采样点（中心 + 四角）上
## 取地形均值，再用「均值适地性」加权抽一次；哈希决定，同格永远同种，不消耗全局 rng。
func _forest_species(c: Vector2i) -> int:
	if _forest_cache_seed != _region_seed:
		_forest_cache.clear()
		_forest_cache_seed = _region_seed
	if _forest_cache.has(c):
		return int(_forest_cache[c])
	var ctr := _forest_anchor(c)
	var offs := [Vector2.ZERO, Vector2(-120.0, -120.0), Vector2(120.0, -120.0),
		Vector2(-120.0, 120.0), Vector2(120.0, 120.0)]
	var h := 0.0
	var wet := 0.0
	var slope := 0.0
	for o in offs:
		var px: float = ctr.x + o.x
		var pz: float = ctr.y + o.y
		var hh := ground_h(px, pz)
		var sl := _slope_deg(px, pz)
		h += hh
		slope += sl
		wet += _site(px, pz, hh, sl).x
	var inv := 1.0 / float(offs.size())
	h *= inv
	wet *= inv
	slope *= inv
	var weights: Array = []
	var total := 0.0
	for t in TREE_SITES:
		var w := _site_fit(String(t["k"]), h, wet, slope)
		weights.append(w)
		total += w
	var idx := int(hash([_region_seed, c.x, c.y, 0xF0E8]) & 0x7FFFFFFF) % TREE_SITES.size()
	if total > 0.0:
		var r := float(int(hash([_region_seed, c.x, c.y, 0xF0E7]) & 0xFFFF)) / 65535.0 * total
		var acc := 0.0
		for i in weights.size():
			acc += float(weights[i])
			if r <= acc:
				idx = i
				break
	_forest_cache[c] = idx
	if _forest_cache.size() > 4096:
		_forest_cache.clear()
		_forest_cache[c] = idx
	return idx

## 当地优势树种（只做颜色/地被用，不消耗 rng）。
## 林区种只要本格容得下（适生度 > 0，含 8 m / 0.12 / 10° 衰减带）就仍是它；
## 完全容不下（陡壁 / 雪线 / 干谷）才退回本格最高适生度——切换点因此贴着地形边界。
func _dominant_tree(x: float, z: float, h: float, wet: float, slope: float) -> String:
	var dom := String(TREE_SITES[_forest_species(_forest_cell(x, z))]["k"])
	if _site_fit(dom, h, wet, slope) > 0.0:
		return dom
	return _best_site_species(h, wet, slope)

## 本格适生度最高的树种（林区种容不下时的退路）。
func _best_site_species(h: float, wet: float, slope: float) -> String:
	var best := ""
	var bw := 0.0
	for t in TREE_SITES:
		var k := String(t["k"])
		var w := _site_fit(k, h, wet, slope)
		if w > bw:
			bw = w
			best = k
	return best

## 连续林密度：0.22 * 土层 * 湿曲线 * 坡曲线 * 海拔曲线 * 林区分档系数。
## 林区分档（0.45~2.00）取代旧的 150 m 噪声，密林 0.28~0.30、疏林 ~0.12。
## 2026-11-07 S1：基数 0.17→0.22。实机远景林冠之间留出大片天空，是基数偏低 +
## 最小间距偏大两头叠加；只加基数不动间距会先在疏林区堆出「一坨稠一坨空」，
## 所以两处一起动（见 _place_cell 的 TREE_SPACING 系数）。
## `alpine`（0~1，仅 _place_cell 传）是 T-023 步5 的高山树线补偿：山体 84–100 m 段
## 平均坡 41.5–44.8°，按低地口径（soil∝1−slope/40、slope_c∝1−slope/42、湿曲线 0.25）
## 密度会掉到 1e-3 量级，树线不是「渐变带」而是「坡度硬边」。这里在 alpine 段把
## 三层惩罚抬到「岩缝薄土上的针叶」水平，低地（alpine=0）逐位不变。
func _tree_density_from(wet: float, soil: float, slope: float, h: float, fac: float,
		alpine: float = 0.0) -> float:
	var wet_c := 1.0
	if wet < 0.25:
		wet_c = 0.25
	elif wet <= 0.60:
		wet_c = 1.0
	elif wet <= 0.90:
		wet_c = 0.70
	else:
		wet_c = 0.15
	var slope_c := clampf(1.0 - slope / 42.0, 0.0, 1.0)
	# T-023 步5（§1.6）：山体峰值抬到 136 m，林线整条上移到 84–100 m。
	# 旧式 55→80 m 在 80 m 以上就把密度压到 15%，等于在 84–100 m 的树线带里
	# 再挂一道更低的隐形林线，山腰到雪线之间只剩草。这里跟着 timber 同区间。
	var alt_c := 1.0
	if h > 84.0:
		alt_c = lerpf(1.0, 0.15, clampf((h - 84.0) / 16.0, 0.0, 1.0))
	var soil_c := soil
	if alpine > 0.0:
		soil_c = lerpf(soil, maxf(soil, 0.45), alpine)
		wet_c = lerpf(wet_c, maxf(wet_c, 0.70), alpine)
		slope_c = lerpf(slope_c, maxf(slope_c, clampf(1.0 - slope / 56.0, 0.0, 1.0)), alpine)
	return 0.22 * soil_c * wet_c * slope_c * alt_c * fac

func _tree_density(x: float, z: float, h: float, slope: float, site: Vector4) -> float:
	return _tree_density_from(site.x, site.y, slope, h,
		_forest_density_factor(_forest_cell(x, z)))

## 抽树种：林区优势种 99.9%（距边界 20 m 内降到 99%），剩下约千分之一混生——
## 一半从本格适生池抽、一半从全表抽（挡掉雪山棕榈这类荒谬组合）。
## 优势种在本格容不下时（陡壁/雪线/水线硬门）仍完全按本格适生度抽。
func _pick_tree(x: float, z: float, h: float, wet: float, slope: float) -> String:
	var weights := _tree_weights(h, wet, slope)
	if weights.is_empty():
		return ""
	var c := _forest_cell(x, z)
	var dom := String(TREE_SITES[_forest_species(c)]["k"])
	var fit := _site_fit(dom, h, wet, slope)
	if fit > 0.0:
		var p_dom := lerpf(0.99, 0.999,
			clampf(_forest_edge(x, z, c) / FOREST_EDGE_BLEND, 0.0, 1.0))
		if rng.randf() < p_dom:
			return dom
		if rng.randf() < 0.5:
			return _weighted_pick(weights)
		return _rare_tree(h, wet)
	return _weighted_pick(weights)

## 稀有混生：全表随机，但挡住荒谬组合（雪山棕榈 / 干地池杉 / 低地雪松）。
func _rare_tree(h: float, wet: float) -> String:
	var cand: Array = []
	for t in TREE_SITES:
		var k := String(t["k"])
		if k == "palm" and h >= 25.0:
			continue
		if k == "snowpine" and h <= 72.0:
			continue
		cand.append(k)
	if cand.is_empty():
		return ""
	return String(cand[rng.randi_range(0, cand.size() - 1)])

## 按群落抽树：先过 TREE_SITES 的适生度，再过 TREE_BIOME 的群落白名单。
## 为什么要有第二层：海拔池只回答「这棵树能不能活」，不回答「这片草原该不该有针叶」。
## 旱原白名单为空 ⇒ 直接返回 ""，上层跳过这株，不再从全表乱抽一棵补上。
func _pick_tree_biome(x: float, z: float, h: float, wet: float, slope: float,
		biome: String) -> String:
	var allowed: Array = TREE_BIOME.get(biome, [])
	if allowed.is_empty():
		return ""
	var weights := _tree_weights(h, wet, slope)
	for k in weights.keys():
		if not allowed.has(k) or not _tree_hard_ok(k, h, wet, slope):
			weights.erase(k)
	if weights.is_empty():
		return ""
	var c := _forest_cell(x, z)
	var dom := String(TREE_SITES[_forest_species(c)]["k"])
	var fit := _site_fit(dom, h, wet, slope)
	if fit > 0.0 and allowed.has(dom) and _tree_hard_ok(dom, h, wet, slope):
		var p_dom := lerpf(0.99, 0.999,
			clampf(_forest_edge(x, z, c) / FOREST_EDGE_BLEND, 0.0, 1.0))
		if rng.randf() < p_dom:
			return dom
		if rng.randf() < 0.5:
			return _weighted_pick(weights)
		return _rare_tree_biome(h, wet, slope, allowed)
	return _weighted_pick(weights)

## 硬区间：不带 8 m / 0.12 / 10° 羽化。群落白名单必须用硬区间，
## 否则橡树靠羽化能长到 53 m 的高山，读起来还是「高山上有阔叶」。
func _tree_hard_ok(k: String, h: float, wet: float, slope: float) -> bool:
	for t in TREE_SITES:
		if String(t["k"]) != k:
			continue
		var hr: Array = t["h"]
		var wr: Array = t["w"]
		var sr: Array = t["s"]
		return h >= float(hr[0]) and h <= float(hr[1]) \
			and wet >= float(wr[0]) and wet <= float(wr[1]) \
			and slope >= float(sr[0]) and slope <= float(sr[1])
	return false

## 稀有混生（群落版）：只在白名单里抽，荒谬组合仍按硬区间挡。
func _rare_tree_biome(h: float, wet: float, slope: float, allowed: Array) -> String:
	var cand: Array = []
	for k in allowed:
		if not _tree_hard_ok(k, h, wet, slope):
			continue
		cand.append(k)
	if cand.is_empty():
		return ""
	return String(cand[rng.randi_range(0, cand.size() - 1)])

## 短草群落（不做 _water_within：草本探水太贵，湖畔直接落到 plain 的湿草分支，
## 反正岸边 wet 高，_grass_key 自己会判 lush）。
## 顺序与 _biome_classify_hs 一致：雪线 > 矿区 > 沙漠 > 密林 > 高山 > 草原。
func _grass_biome(h: float, barren: float, grove: float,
		x: float = NAN, z: float = NAN) -> String:
	if h > 86.0:
		return "snow"
	if not is_nan(x) and _mine_zones_ready and _mine_strength(x, z) > 0.35:
		return "mine"
	# 2026-11-23 绿洲岸线：地形湖 1.7r 内按湖畔（湿草满铺）判定，否则沙原
	# 的 0.02 盖度会把绿洲岸边剃成一块沙碗。水面格由 _in_spot_water 单独挡。
	if not is_nan(x) and not _oasis_at(x, z).is_empty():
		return "lake"
	var dt := 9.0
	if not is_nan(x):
		dt = _desert_t(x, z)
	if dt < 1.02 and h < 26.0:
		return "desert"
	if dt < 1.72 and h < 34.0:
		return "desert"
	if barren > 0.15:
		return "desert"
	if grove > 0.45:
		return "forest"
	if h > 42.0:
		return "highland"
	return "plain"

## 每丛 3 物种：以群落主草型为底，再混两种邻近草型。
## 目的不是「随机换贴图」，而是让一丛里同时有深绿/黄绿/枯草三种叶色，
## 近看有层次，远看仍落在同一群落色带里。
func _grass_species3(biome: String, base: String) -> Array:
	var out: Array = [base]
	var pool: Array = []
	match biome:
		"snow":
			pool = ["frost", "high", "dry"]
		"highland":
			pool = ["high", "dry", "lush"]
		"desert", "mine":
			pool = ["dry", "high", "lush"]
		"forest":
			pool = ["lush", "dry", "lush"]
		_:
			pool = ["lush", "dry", "high"]
	for k in pool:
		if out.size() >= 3:
			break
		if not out.has(k):
			out.append(k)
	while out.size() < 3:
		out.append(base)
	return out


## 短草草型（按群落）：雪线/高山读 high（枯高山草），旱原读 dry，
## 密林基本只有阴湿 lush（不再在树荫下铺黄草），草原/湖畔仍走干湿噪声。
func _grass_key_biome(biome: String, h: float, wet: float,
		x: float = 0.0, z: float = 0.0) -> String:
	match biome:
		"snow":
			return "frost"
		"highland":
			return "high"
		"desert", "mine":
			return "dry"
		"forest":
			return "lush" if wet >= 0.30 else "dry"
		_:
			return _grass_key(h, wet, x, z)

## 草甸补丁的草型：与短草同一套群落口径。
func _meadow_key_biome(biome: String, h: float, wet: float) -> String:
	match biome:
		"desert", "mine":
			return "dry"
		"highland":
			return "high"
		_:
			return _meadow_key(h, wet)

## 近似的湿/土/坡/海拔（不探测水距，供每顶点地形配色用，比 _site 便宜一个量级）。
## T-023 步4：拆成「加干旱项之前」与最终 wet 两支——_barren_at 的闸门必须看 wet_pre，
## 否则 barren 与 wet 互为输入。
func _quick_wet_base(x: float, z: float, h: float, slope: float) -> float:
	var regional := _n_macro.get_noise_2d(x + 311.0, z - 177.0) * 0.5 + 0.5 \
		if _n_macro != null else 0.5
	var drain := 1.0 - smoothstep(0.02, 0.14, _hydro_val(x, z))
	var wet := 0.22 + 0.32 * regional
	wet += 0.18 * (1.0 - smoothstep(0.5, 8.0, h - WATER_Y))
	wet += 0.26 * drain
	wet += 0.10 * (1.0 - clampf(slope / 35.0, 0.0, 1.0))
	wet -= 0.16 * smoothstep(55.0, 95.0, h)
	return clampf(wet, 0.0, 1.0)


func _quick_wet(x: float, z: float, h: float, slope: float) -> float:
	var wet_pre := _quick_wet_base(x, z, h, slope)
	# 干旱项：只在解析沙盆内非零，对现有三族的边界零影响（方案 §2.4）。
	var br := _barren_at(x, z, h, wet_pre)
	if br > 0.001:
		wet_pre -= 0.50 * br
	return clampf(wet_pre, 0.0, 1.0)

func _grass_key(h: float, wet: float, x: float = 0.0, z: float = 0.0) -> String:
	if h > 62.0:
		return "high"
	# 干湿分界加两级噪声抖动（S1，2026-11-07）：纯阈值让 dry/lush 的边界严格
	# 贴着等高线走，远景看就是沿山坡一条整整齐齐的黄带。抖动只挪边界，不改整体
	# 干湿比例——黄草仍然「哪里干长哪里」，只是变成斑块而不是等值线。
	# 2026-11-07 二次：营地那道坡的 wet 只有 0.35~0.42，±0.24 的抖动全落在 dry 侧，
	# 结果整面坡一片黄。幅度加大到 ±0.38、阈值压到 0.38，让同一面坡里黄绿交错。
	var d := _n_patch2.get_noise_2d(x * 0.62, z * 0.62) * 0.26 \
			+ _n_patch2.get_noise_2d(x * 2.10 + 37.0, z * 2.10 - 11.0) * 0.12
	return "lush" if wet + d >= 0.38 else "dry"

func _meadow_key(h: float, wet: float) -> String:
	if h > 62.0:
		return "high"
	return "lush" if wet >= 0.40 else "dry"

## 地被颜色跟着当地优势树种走（资源都是 qt_fern，颜色由 CARPET_TINTS 给）。
func _carpet_key(dom: String, wet: float) -> String:
	match dom:
		"cherry", "blossom":
			return "petals_cherry"
		"conifer", "snowpine":
			return "needles_conifer"
		"oak", "verdant", "amethyst", "birch", "glowmoon", "palm":
			return "leaves_broad"
	return "moss_wet" if wet > 0.65 else "leaves_broad"

## 优势树种的落叶/林下底色（只在已有 pal["forest"] 上做小幅偏移，不新增大色块）。
func _dom_leaf_tint(dom: String) -> Color:
	match dom:
		"cherry", "blossom":
			return Color(0.34, 0.25, 0.27)
		"amethyst":
			return Color(0.25, 0.21, 0.28)
		"conifer", "snowpine":
			return Color(0.17, 0.22, 0.18)
		"glowmoon":
			return Color(0.22, 0.28, 0.24)
	return Color(0.24, 0.25, 0.18)

func _weighted_pick(weights: Dictionary) -> String:
	if weights.is_empty():
		push_error("[world] _weighted_pick：空权重表（生态表缺键？见 _assert_tables）")
		return ""
	var total := 0.0
	for k in weights:
		total += weights[k]
	var roll := rng.randf() * total
	var acc := 0.0
	for k in weights:
		acc += weights[k]
		if roll <= acc:
			return k
	return weights.keys()[0]

# ---------------------------------------------------------------- 一致性与可观测# 生态概率表必须覆盖 ANCHORS 的全id：缺键会让散布静默变形（取到 0/默认值）# 多键是配置残留。此检查让"表与地形不符"在启动时报出来，而不是靠肉眼比数据
var _table_issues := 0

# 诊断/实验用环境变量开关（perf_probe.gd 会拒绝未知命令行参数，故实验走环境变量）
func _apply_env_overrides() -> void:
	var b := OS.get_environment("WORLD_BATCH")
	if b == "off":
		_b_enabled = false
	elif b != "":
		# 显式给了类别白名启用批量通道（默认关闭时靠这里开启做对照
		_b_enabled = true
		_b_only.clear()
		for k in b.split(",", false):
			_b_only.append(k.strip_edges())
	if OS.get_environment("WORLD_MM_CHUNK") != "":
		mm_chunk = float(OS.get_environment("WORLD_MM_CHUNK"))
	if OS.get_environment("WORLD_MM_MIN") != "":
		mm_min = int(OS.get_environment("WORLD_MM_MIN"))
	if OS.get_environment("WORLD_DETAIL_RADIUS") != "":
		_detail_r = clampi(int(OS.get_environment("WORLD_DETAIL_RADIUS")), 0, CHUNK_RADIUS)
	if OS.get_environment("WORLD_NO_WIND") == "1":
		_wind_mul = 0.0
	if OS.get_environment("WORLD_MM_MI_GI") == "1":
		_b_mi_gi = true
	if OS.get_environment("WORLD_MM_NONAME") == "1":
		_b_no_mmi_name = true
	if OS.get_environment("WORLD_NO_VCOLFIX") == "1":
		_b_no_vcolfix = true
	if OS.get_environment("WORLD_NO_DETAIL_TEX") == "1" \
			or "--no-detail-tex" in OS.get_cmdline_user_args():
		_no_detail_tex = true
	_no_patches = "--no-patches" in OS.get_cmdline_user_args()
	_no_ground_noise = "--no-ground-noise" in OS.get_cmdline_user_args()
	for _a in OS.get_cmdline_user_args():
		if _a.begins_with("--ground-detail="):
			_ground_detail_mode = clampi(_a.trim_prefix("--ground-detail=").to_int(), 0, 2)
		elif _a.begins_with("--contact-shadow="):
			_contact_shadow = _a.trim_prefix("--contact-shadow=").to_int() != 0
		elif _a.begins_with("--contact-strength="):
			_contact_shadow_strength = clampf(
					_a.trim_prefix("--contact-strength=").to_float(), 0.0, 2.5)
		elif _a.begins_with("--snow-soft="):
			_snow_soft_r = clampf(_a.trim_prefix("--snow-soft=").to_float(), 0.0, 12.0)
		elif _a.begins_with("--ground-layers="):
			_ground_layers = _a.trim_prefix("--ground-layers=").to_int() != 0
			_aux_on = _ground_layers
		elif _a.begins_with("--ground-layer-bits="):
			_ground_layer_bits = clampi(
					_a.trim_prefix("--ground-layer-bits=").to_int(), 0, 31)
		elif _a.begins_with("--ground-gain="):
			_ground_gain = clampf(_a.trim_prefix("--ground-gain=").to_float(), 0.2, 2.5)
		elif _a.begins_with("--ground-quant="):
			_ground_quant = 0 if _a.trim_prefix("--ground-quant=").to_int() <= 0 \
					else clampi(_a.trim_prefix("--ground-quant=").to_int(), 2, 16)
		elif _a.begins_with("--quant-range="):
			var qr := _a.trim_prefix("--quant-range=").split(",")
			if qr.size() == 2:
				_quant_lo = clampf(qr[0].to_float(), 0.0, 0.98)
				_quant_hi = clampf(qr[1].to_float(), _quant_lo + 0.01, 1.0)
		elif _a.begins_with("--bnd-warp="):
			_bnd_warp = _a.trim_prefix("--bnd-warp=").to_int() != 0
		elif _a.begins_with("--pal-warmc="):
			_pal_warmc = _a.trim_prefix("--pal-warmc=").to_int() != 0
		elif _a.begins_with("--ground-style="):
			_ground_style = clampi(_a.trim_prefix("--ground-style=").to_int(), 0, 1)
		elif _a.begins_with("--gstyle-bands="):
			_ground_style_bands = clampf(
					_a.trim_prefix("--gstyle-bands=").to_float(), 2.0, 8.0)
		elif _a.begins_with("--gstyle-far="):
			_ground_style_far = clampi(
					_a.trim_prefix("--gstyle-far=").to_int(), 0, 1)
		elif _a.begins_with("--gstyle-seam="):
			_ground_style_seam = clampf(
					_a.trim_prefix("--gstyle-seam=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--gstyle-seam-w="):
			_ground_style_seam_w = clampf(
					_a.trim_prefix("--gstyle-seam-w=").to_float(), 0.4, 4.0)
		elif _a.begins_with("--shore="):
			_shore_band = _a.trim_prefix("--shore=").to_int()
		elif _a.begins_with("--char-pal="):
			_char_pal = clampi(_a.trim_prefix("--char-pal=").to_int(), 0, 1)
		elif _a.begins_with("--char-outline="):
			_char_outline = clampi(_a.trim_prefix("--char-outline=").to_int(), 0, 1)
		elif _a.begins_with("--canopy-lum="):
			_canopy_lum = clampf(_a.trim_prefix("--canopy-lum=").to_float(), 0.5, 1.5)
		elif _a.begins_with("--gstyle-step="):
			_ground_style_step = clampf(
					_a.trim_prefix("--gstyle-step=").to_float(), 0.005, 0.20)
		elif _a.begins_with("--gstyle-l0="):
			_ground_style_l0 = clampf(
					_a.trim_prefix("--gstyle-l0=").to_float(), 0.0, 0.90)
		elif _a.begins_with("--gstyle-wob="):
			_ground_style_wob = clampf(
					_a.trim_prefix("--gstyle-wob=").to_float(), 0.0, 2.0)
		elif _a.begins_with("--gstyle-mix="):
			_ground_style_mix = clampf(
					_a.trim_prefix("--gstyle-mix=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--gstyle-tex="):
			_ground_style_tex = clampf(
					_a.trim_prefix("--gstyle-tex=").to_float(), 0.0, 2.0)
		elif _a.begins_with("--gstyle-pal="):
			_ground_style_pal = clampi(
					_a.trim_prefix("--gstyle-pal=").to_int(), 0, 2)
		elif _a.begins_with("--gstyle-deco="):
			_ground_style_deco = clampf(
					_a.trim_prefix("--gstyle-deco=").to_float(), 0.0, 2.0)
		elif _a.begins_with("--dbg-tex-fade="):
			_dbg_tex_fade = clampi(
					_a.trim_prefix("--dbg-tex-fade=").to_int(), 0, 15)
		elif _a.begins_with("--ground-legacy="):
			_ground_legacy = 1 if _a.trim_prefix("--ground-legacy=").to_int() != 0 else 0
		elif _a.begins_with("--flat-ground-style="):
			_flat_ground_style = 1 if _a.trim_prefix("--flat-ground-style=").to_int() != 0 else 0
		elif _a.begins_with("--ground-flatcolor="):
			set_ground_flatcolor(_a.trim_prefix("--ground-flatcolor=").to_int())
		elif _a.begins_with("--patch="):
			_patch_on = 1 if _a.trim_prefix("--patch=").to_int() != 0 else 0
			_apply_ground_zone()
		elif _a.begins_with("--blockjit="):
			_block_jit_on = 1 if _a.trim_prefix("--blockjit=").to_int() != 0 else 0
			_apply_ground_zone()
		elif _a.begins_with("--ground-noise="):
			_ground_noise = 1 if _a.trim_prefix("--ground-noise=").to_int() != 0 else 0
			_apply_ground_zone()
		elif _a.begins_with("--gn-mid-lam="):
			_gn_mid_lam = clampf(_a.trim_prefix("--gn-mid-lam=").to_float(), 0.0, 400.0)
			_apply_ground_zone()
		elif _a.begins_with("--gn-mid-w="):
			_gn_mid_w = clampf(_a.trim_prefix("--gn-mid-w=").to_float(), 0.0, 8.0)
			_apply_ground_zone()
		elif _a.begins_with("--gn-mid-mode="):
			_gn_mid_mode = 1 if _a.trim_prefix("--gn-mid-mode=") == "raw" else 0
			_apply_ground_zone()
		elif _a.begins_with("--ground-curv="):
			_ground_curv = 1 if _a.trim_prefix("--ground-curv=").to_int() != 0 else 0
			_apply_ground_zone()
		elif _a.begins_with("--ground-elev="):
			_ground_elev = 1 if _a.trim_prefix("--ground-elev=").to_int() != 0 else 0
			_apply_ground_zone()
		elif _a.begins_with("--curv-dump="):
			_flat_keep_centers = _a.trim_prefix("--curv-dump=").to_int() != 0
		elif _a.begins_with("--flat-core="):
			_fc_mode = 0 if _a.trim_prefix("--flat-core=") == "v7" else 1
			_fc_setup()
		elif _a.begins_with("--fc-ratio="):
			_fc_ratio1 = clampf(_a.trim_prefix("--fc-ratio=").to_float(), 0.05, 0.95)
			_fc_setup()
		elif _a.begins_with("--fc-deep="):
			_fc_ratio2 = clampf(_a.trim_prefix("--fc-deep=").to_float(), 0.05, 1.0)
			_fc_setup()
		elif _a.begins_with("--fc-n="):
			_fc_n = clampi(_a.trim_prefix("--fc-n=").to_int(), 2, 4)
			_fc_setup()
		elif _a.begins_with("--fc-amp="):
			_fc_amp = clampf(_a.trim_prefix("--fc-amp=").to_float(), 0.0, 0.3)
			_fc_setup()
		elif _a.begins_with("--fc-k="):
			_fc_k = clampi(_a.trim_prefix("--fc-k=").to_int(), 2, 3)
			_fc_setup()
		elif _a.begins_with("--fc-guard="):
			_fc_guard = 1 if _a.trim_prefix("--fc-guard=").to_int() != 0 else 0
		elif _a.begins_with("--fc-jit="):
			_fc_jit = clampi(_a.trim_prefix("--fc-jit=").to_int(), 0, 2)
		elif _a.begins_with("--fc-jit-cell="):
			_fc_jit_cell = maxf(1.0, _a.trim_prefix("--fc-jit-cell=").to_float())
		elif _a.begins_with("--fc-jit-clamp="):
			_fc_jit_clamp = 1 if _a.trim_prefix("--fc-jit-clamp=").to_int() != 0 else 0
		elif _a.begins_with("--fc-jit-mode="):
			# 0=不抖 1=逐块（默认）2=平滑格 3=格间限步
			var _jm := clampi(_a.trim_prefix("--fc-jit-mode=").to_int(), 0, 3)
			_fc_jit = 0 if _jm == 0 else (1 if _jm == 1 else 2)
			_fc_jit_smooth = 1 if _jm == 2 else 0
			_fc_jit_step = 1 if _jm == 3 else 0
		elif _a.begins_with("--flat-serial="):
			_flat_serial = _a.trim_prefix("--flat-serial=").to_int() != 0
		elif _a.begins_with("--mfar="):
			_ground_mfar = clampf(_a.trim_prefix("--mfar=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--mfar-mode="):
			var mm := int(_a.trim_prefix("--mfar-mode="))
			_ground_mfar_mode = 3.0 if mm == 3 else 1.0
		elif _a.begins_with("--flat="):
			_ground_flat = _a.trim_prefix("--flat=").to_int() != 0
		elif _a.begins_with("--ground-zone="):
			_ground_zone = 1 if _a.trim_prefix("--ground-zone=").to_int() != 0 else 0
		elif _a.begins_with("--zone-ink="):
			_zone_ink = 1 if _a.trim_prefix("--zone-ink=").to_int() != 0 else 0
		elif _a.begins_with("--zone-cell="):
			_zone_cell = clampf(_a.trim_prefix("--zone-cell=").to_float(), 1.5, 24.0)
		elif _a.begins_with("--zone-warp="):
			_zone_warp = clampf(_a.trim_prefix("--zone-warp=").to_float(), 0.0, 1.5)
		elif _a.begins_with("--grass-thin="):
			_grass_thin = _a.trim_prefix("--grass-thin=").to_int() != 0
		elif _a.begins_with("--grass-thin-mul="):
			_grass_thin_mul = clampf(_a.trim_prefix("--grass-thin-mul=").to_float(), 0.0, 1.5)
		elif _a.begins_with("--grass-tuft-mul="):
			_grass_tuft_mul = clampf(_a.trim_prefix("--grass-tuft-mul=").to_float(), 0.0, 2.0)
		elif _a.begins_with("--grass-uniform="):
			_grass_uniform = _a.trim_prefix("--grass-uniform=").to_int() != 0
		elif _a.begins_with("--grass-cnt="):
			_grass_cnt = clampi(_a.trim_prefix("--grass-cnt=").to_int(), 1, 40)
		elif _a.begins_with("--grass-sparse="):
			_grass_sparse = clampf(_a.trim_prefix("--grass-sparse=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--grass-spread="):
			_grass_spread = clampf(_a.trim_prefix("--grass-spread=").to_float(), 0.05, 2.5)
		elif _a.begins_with("--grass-sc="):
			var _scs := _a.trim_prefix("--grass-sc=").split(",")
			if _scs.size() >= 2:
				_grass_sc_lo = clampf(_scs[0].to_float(), 0.05, 4.0)
				_grass_sc_hi = clampf(_scs[1].to_float(), 0.05, 4.0)
		elif _a.begins_with("--grass-look="):
			_grass_look = _a.trim_prefix("--grass-look=").to_int() != 0
		elif _a.begins_with("--grass-lum="):
			_grass_look_lum = clampf(_a.trim_prefix("--grass-lum=").to_float(), 0.05, 1.30)
		elif _a.begins_with("--grass-sat="):
			_grass_look_sat = clampf(_a.trim_prefix("--grass-sat=").to_float(), 0.0, 0.60)
		elif _a.begins_with("--ground-lum="):
			_ground_lum = clampf(_a.trim_prefix("--ground-lum=").to_float(), 0.50, 3.00)
		elif _a.begins_with("--ground-sat="):
			_ground_sat = clampf(_a.trim_prefix("--ground-sat=").to_float(), 0.30, 1.20)
		elif _a.begins_with("--palette-snap="):
			_palette_snap = clampf(_a.trim_prefix("--palette-snap=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--pattern="):
			_pattern_on = 1 if _a.trim_prefix("--pattern=").to_int() != 0 else 0
		elif _a.begins_with("--cover-tex="):
			_cover_tex = _a.trim_prefix("--cover-tex=").to_int() != 0
		elif _a.begins_with("--grass-low="):
			_grass_low_frac = clampf(_a.trim_prefix("--grass-low=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--lawn="):
			_lawn_on = _a.trim_prefix("--lawn=").to_int() != 0
		elif _a.begins_with("--grass-cards="):
			_grass_cards = _a.trim_prefix("--grass-cards=").to_int() != 0
			_grass_sdf = false
			_grass_carpet = false  # 兼容旧参数：只开 16 株/格贴图卡，P1.5
		elif _a.begins_with("--grass-mode="):
			var gm := _a.trim_prefix("--grass-mode=")
			if gm == "p1_6":
				# P1.7：贴合地形的草地层 + 贴图立叶卡（8 株/格）。
				_grass_sdf = false
				_sdf_tex = false
				_grass_cards = true
				_grass_carpet = true
			elif gm == "p1":
				_grass_sdf = true
				_sdf_tex = false
				_grass_cards = false
				_grass_carpet = false
			elif gm == "p1_5":
				_grass_sdf = false
				_sdf_tex = false
				_grass_cards = true
				_grass_carpet = false
			elif gm == "off":
				_grass_sdf = false
				_grass_cards = false
				_grass_carpet = false
		elif _a.begins_with("--clean-ground="):
			_clean_ground = _a.trim_prefix("--clean-ground=").to_int() != 0
		elif _a.begins_with("--grass-pal="):
			_grass_pal = _a.trim_prefix("--grass-pal=").to_int() != 0
		elif _a.begins_with("--grass-color="):
			_grass_color = _a.trim_prefix("--grass-color=").to_int() != 0
		elif _a.begins_with("--grass-root-ink="):
			_grass_root_ink = clampf(_a.trim_prefix("--grass-root-ink=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--grass-tuft-v2="):
			_grass_tuft_v2 = _a.trim_prefix("--grass-tuft-v2=").to_int() != 0
		elif _a.begins_with("--birch-lowpoly="):
			_birch_lowpoly = _a.trim_prefix("--birch-lowpoly=").to_int() != 0
		elif _a.begins_with("--birch-prune="):
			_birch_prune = _a.trim_prefix("--birch-prune=").to_int() != 0
		elif _a.begins_with("--birch-unify="):
			_birch_unify = _a.trim_prefix("--birch-unify=").to_int() != 0
		elif _a.begins_with("--grass-ink="):
			if _a.trim_prefix("--grass-ink=").to_int() == 0:
				_grass_ink_px = 0.0
		elif _a.begins_with("--grass-ink-px="):
			_grass_ink_px = clampf(_a.trim_prefix("--grass-ink-px=").to_float(), 0.0, 6.0)
		elif _a.begins_with("--grass-ink-str="):
			_grass_ink_str = clampf(_a.trim_prefix("--grass-ink-str=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--grass-ink-cap="):
			_grass_ink_cap = clampf(_a.trim_prefix("--grass-ink-cap=").to_float(), 0.0, 0.5)
		elif _a.begins_with("--grass-root-h="):
			_grass_root_h = clampf(_a.trim_prefix("--grass-root-h=").to_float(), 0.02, 1.60)
		elif _a.begins_with("--grass-root-hard="):
			_grass_root_hard = clampf(_a.trim_prefix("--grass-root-hard=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--grass-root-mul="):
			_grass_root_mul = clampf(_a.trim_prefix("--grass-root-mul=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--grass-shadow="):
			_grass_shadow = _a.trim_prefix("--grass-shadow=").to_int() != 0
		elif _a.begins_with("--grass-shadow-grow="):
			_grass_shadow_grow = clampf(_a.trim_prefix("--grass-shadow-grow=").to_float(), 0.5, 2.5)
		elif _a.begins_with("--grass-shadow-opacity="):
			_grass_shadow_opacity = clampf(_a.trim_prefix("--grass-shadow-opacity=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--grass-shadow-core="):
			_grass_shadow_core = clampf(_a.trim_prefix("--grass-shadow-core=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--grass-seam="):
			_grass_seam = _a.trim_prefix("--grass-seam=").to_int() != 0
		elif _a.begins_with("--grass-seam-px="):
			_grass_seam_px = clampf(_a.trim_prefix("--grass-seam-px=").to_float(), 0.5, 5.0)
		elif _a.begins_with("--grass-seam-grow="):
			_grass_seam_grow = clampf(_a.trim_prefix("--grass-seam-grow=").to_float(), 0.2, 1.5)
		elif _a.begins_with("--grass-seam-r="):
			_grass_seam_r = clampf(_a.trim_prefix("--grass-seam-r=").to_float(), 0.03, 0.60)
		elif _a.begins_with("--grass-seam-arc="):
			_grass_seam_arc = clampf(_a.trim_prefix("--grass-seam-arc=").to_float(), 0.0, 0.95)
		elif _a.begins_with("--seam-grass="):
			_seam_grass = clampi(_a.trim_prefix("--seam-grass=").to_int(), 0, 2)
		elif _a.begins_with("--seam-step="):
			_seam_step = clampf(_a.trim_prefix("--seam-step=").to_float(), 0.10, 2.0)
		elif _a.begins_with("--seam-dark="):
			_seam_dark = clampf(_a.trim_prefix("--seam-dark=").to_float(), 0.10, 1.0)
		elif _a.begins_with("--seam-scale="):
			_seam_scale = clampf(_a.trim_prefix("--seam-scale=").to_float(), 0.3, 2.5)
		elif _a.begins_with("--seam-pink="):
			_seam_dbg_pink = _a.trim_prefix("--seam-pink=").to_int() != 0
	for _a in OS.get_cmdline_user_args():
		if _a.begins_with("--dbg-mfor="):
			_dbg_mfor_mul = clampf(_a.trim_prefix("--dbg-mfor=").to_float(), 0.0, 2.0)
		elif _a.begins_with("--dbg-fk="):
			_dbg_fk_mul = clampf(_a.trim_prefix("--dbg-fk=").to_float(), 0.0, 2.0)
		elif _a.begins_with("--dbg-altk="):
			_dbg_altk_tint = clampf(_a.trim_prefix("--dbg-altk=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--dbg-wet="):
			_dbg_wet_tint = clampf(_a.trim_prefix("--dbg-wet=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--dbg-s1="):
			_dbg_s1_mul = clampf(_a.trim_prefix("--dbg-s1=").to_float(), 0.0, 2.0)
		elif _a.begins_with("--dbg-rock="):
			_dbg_rock_mul = clampf(_a.trim_prefix("--dbg-rock=").to_float(), 0.0, 2.0)
		elif _a.begins_with("--grass-cover="):
			_grass_cover_mul = clampf(_a.trim_prefix("--grass-cover=").to_float(), 0.0, 1.0)
		elif _a.begins_with("--dbg-smax="):
			_dbg_smax = clampf(_a.trim_prefix("--dbg-smax=").to_float(), 0.0, 0.2)
		elif _a.begins_with("--mottle="):
			_dbg_mottle = clampi(_a.trim_prefix("--mottle=").to_int(), 0, 3)
		elif _a.begins_with("--dbg-mfor-band="):
			var _b := _a.trim_prefix("--dbg-mfor-band=").split(",")
			if _b.size() >= 2:
				_mfor_lo = _b[0].to_float()
				_mfor_hi = _b[1].to_float()
		elif _a.begins_with("--dbg-mfor-spine="):
			_mfor_spine_w = clampf(_a.trim_prefix("--dbg-mfor-spine=").to_float(), 0.0, 1.0)
	if OS.get_environment("WORLD_SYNC_GEN") == "1":
		_gen_async = false
	if OS.get_environment("WORLD_BUDGET_US") != "":
		_budget_us = maxi(200, int(OS.get_environment("WORLD_BUDGET_US")))
	if OS.get_environment("WORLD_SPIKE_MS") != "":
		_spike_ms = maxi(0, int(OS.get_environment("WORLD_SPIKE_MS")))
	# 2026-11-17 生产默认转平色：CLI 全部解析完后按 _zone_flat_color 落一次终态。
	# --ground-flatcolor=0 时走 on=0 回退分支（只恢复 _zone_pal_n=10）。
	set_ground_flatcolor(_zone_flat_color)

func _assert_tables() -> void:
	# 岩石族（自然 + 悬崖/碎石/石墙/台阶 + 遗迹）必须同时有半径与包围盒。
	# 2026-11-06：不再检查「生态表覆盖」，岩型改由 ROCKS_LOW / ROCKS_HIGH 两张地形表。
	var rock_keys := {}
	for k in ROCKS_LOW:
		rock_keys[k] = true
	for k in ROCKS_HIGH:
		rock_keys[k] = true
	for k in SMALL_ROCK_CHANCE:
		rock_keys[k] = true
	for k in RUIN_TYPES:
		rock_keys[k] = true
	for k in ["wall", "stairs"]:
		rock_keys[k] = true
	# cliff / gravel 有意不进这张表：
	#   cliff  _build_cliffs 里显式传 1.6*s 碰撞半径，只ROCK_BBOX 走默[0.0, col_r]
	#   gravel collide=false 生成（_build_gravel_patches），根本没有碰撞体
	# 若哪天改成走通用表，此处会立刻报出来
	for k in rock_keys:
		if not ROCK_RADIUS.has(k):
			_table_issues += 1
			push_error("[world] ROCK_RADIUS %s（碰撞半径退化为默认值）" % k)
		if not ROCK_BBOX.has(k):
			_table_issues += 1
			push_error("[world] ROCK_BBOX %s（选中盒退化为默认值）" % k)
	if _table_issues > 0:
		print("[world] TABLE_ISSUES=", _table_issues)

# 缺资源不再静默：_spawn_model 直接
#  return null，资产凭空消失而日志一切正
func _report_missing() -> bool:
	if _missing.is_empty():
		return false
	push_error("[world] %d 个资源名加载失败（_scenes 中没有对应 key）" % _missing.size())
	for k in _missing:
		printerr("    missing scene: %s ×%d" % [k, _missing[k]])
	return true

# 分阶段耗时：定生成卡住"卡在哪一步（日志[world][mark]
func _mark(step: String) -> void:
	var now := Time.get_ticks_msec()
	_phase_name = step
	print("[world][mark] %s +%dms total=%dms" % [step, now - _last_mark, now])
	_last_mark = now

## 二级分项计时（--chunk-prof2）：只打印，不参与任何判定。
func _p2(tag: String, t0: int, extra: String = "") -> void:
	if _p2_on:
		print("[p2] %s %dus %s" % [tag, Time.get_ticks_usec() - t0, extra])

# 单帧尖峰探针（诊断）：_process 每帧被调用，帧间隔超_spike_ms 就打一条日志# 日志里的 phase 是最近一_mark 的阶段名，用来判断尖峰落在哪个阶段（日志[world][spike]）
func _process(_delta: float) -> void:
	# 加载遮罩读的是"现在卡在哪一步"：区块流水线的 _slice_phase 已经够细，直接转出去。
	if not generation_done:
		generation_detail = _slice_phase
	# 接触阴影跟随日光（太阳方位/能量会随 DayNight 变）：只有一份材质，代价可忽略
	_update_contact_shadow_light()
	# 角色脚下软阴影（2026-11-18 美观指导 6）：描边去掉后角色远看只剩色板差，
	# 一个跟随的椭圆暗盘让主体在任何光照下都有「落地感」。
	_update_player_shadow()
	# 让帧预算 / 全屏特效开关跟着加载队列走
	_update_load_state(_delta)
	# 流式加载：玩家换区块就重排队列，每帧最多建一块（与尖峰探针互不干扰）
	if _stream_on:
		_update_stream()
		_stream_tick()
	# 运行期生态：生物补生、砍倒的树长回来。只在世界可操作后跑，
	# 生成期的区块/生物投放不受影响。
	if generation_done:
		_tick_creature_replenish(_delta)
		_tick_fell_trees(_delta)
	if not _spike_on:
		return
	var now := Time.get_ticks_msec()
	if _spike_until != 0 and now > _spike_until:
		_spike_on = false
		return
	if _spike_prev != 0:
		var gap := now - _spike_prev
		if gap >= _spike_ms:
			print("[world][spike] frame=%dms phase=%s since_mark=%dms total=%dms" % [gap, _phase_name, now - _last_mark, now])
	_spike_prev = now

## 加载期让帧预算 + 全屏特效临时关断（2026-11-18 提速单 1/2 项）。
## 只在「有区块排队、或正在建」时放大预算/关特效；队列空闲后预算立刻回落，
## 特效延迟 LOAD_BOOST_RESTORE_S 秒恢复（避免刚建完一块、马上又开始下一块时来回闪）。
## 只改切分节奏与后处理开关，不参与任何 rng / 生成判定。
func _update_load_state(delta: float) -> void:
	# 帧耗 EMA（0.25 增益）：单帧抖动不至于让预算忽大忽小
	_frame_us_ema = lerpf(_frame_us_ema, delta * 1e6, 0.25) if _frame_us_ema > 0.0 else delta * 1e6
	var busy := _stream_busy or not _pending_chunks.is_empty() \
			or not _detail_queue.is_empty() or _building_chunk.x != 2147483647
	if not _chunk_slice_fixed:
		if busy:
			_chunk_slice_us = clampi(int(_frame_us_ema * 0.5),
				CHUNK_SLICE_BASE_US, CHUNK_SLICE_MAX_US)
		else:
			_chunk_slice_us = CHUNK_SLICE_BASE_US
	if not _stream_on:
		return
	if busy:
		_load_idle_t = 0.0
		if not _load_boost_on:
			_set_load_boost(true)
	else:
		_load_idle_t += delta
		if _load_boost_on and _load_idle_t >= LOAD_BOOST_RESTORE_S:
			_set_load_boost(false)

## 建块期临时关 glow/SSAO/SSR/体积雾。开关归 quality.gd / day_night.gd 两个唯一写入者，
## 这里只转达意图，不直接写 Environment 属性（否则会和逐帧写雾的 day_night 打架）。
func _set_load_boost(on: bool) -> void:
	_load_boost_on = on
	var q := get_node_or_null("QualityTier")
	if q != null and q.has_method("set_load_boost"):
		q.call("set_load_boost", on)

# ================================================================ 场景构建
# 生成流水线拆4 个可独立调用的阶段：整图默认一次调用（行为与改前一致）# 将来流式加载可按区域逐个调用 generate_region()
## 只初始化噪声层（探针/地图用，不加载 GLB、不建区块，headless 下更稳）。
func _init_noise_layers() -> void:
	_last_mark = Time.get_ticks_msec()
	_n_big = _make_noise(0.011, 3)
	_n_detail = _make_noise(0.05, 3)
	_n_lake = _make_noise(0.11, 2)
	_n_grove = _make_noise(0.020, 2)
	_n_rock = _make_noise(0.026, 2)
	# 微起伏用的四层：全部 oct=1。多倍频会自带半波长细节，叠起来就是「满图鱼鳞」。
	_n_mreg = _make_noise(0.0166, 1)
	_n_m25 = _make_noise(0.0400, 1)
	_n_m11 = _make_noise(0.0909, 1)
	_n_m8 = _make_noise(0.1250, 1)
	# 大地貌：三层尺度差一个数量级，叠起来才是「山里套着山脊」而不是一团鼓包。
	_n_macro = _make_noise(0.00110, 1)   # 周期 ~900 m
	_n_basin = _make_noise(0.00100, 1)   # 周期 ~1 km
	_n_ridge = _make_noise(0.00220, 1)   # 周期 ~455 m（倍频在 _ridge01 里手动叠）
	_n_dune = _make_noise(0.00120, 1)    # 周期 ~830 m
	_n_dune2 = _make_noise(0.01100, 1)   # 周期 ~90 m
	# 峡谷谷线：零等值线才是「谷」，不是噪声高点。
	_n_canyon = _make_noise(0.00130, 1)
	# 水系（侵蚀）：单倍频，周期 ~1.1 km。
	_n_hydro = _make_noise(0.00090, 1)
	# 参数域调制：周期 ~1.5 km，只用来给次级地貌乘系数，不直接进高度。
	_n_mod = _make_noise(1.0 / MOD_WAVE, 1)

## 只改节奏、不改结果的让帧：流式启动与整图 async 时让出一帧，同步路径（--selftest /
## --sync-gen）判据恒假、行为与改前逐字节相同。
func _phase_yield() -> void:
	if _stream_on or _in_async:
		await get_tree().process_frame


## 生成阶段打点（供加载遮罩轮询）。只写三个展示字段，不参与任何判定。
func _set_gen_stage(stage: String, p: float) -> void:
	generation_stage = stage
	generation_progress = clampf(p, 0.0, 1.0)


func _phase_layers() -> void:
	_set_gen_stage("初始化地形", 0.02)
	_assert_tables()
	_reset_place_grids()
	_init_noise_layers()
	await _phase_yield()
	# 出生点必须**晚于噪声、早于任何区块与内容**：ground_h 依赖噪声层，
	# 而出生保底 / 篝火 / 生物安全圈 / 首块区块 / 玩家落点全都依赖 SPAWN_XZ。
	# 这两件事正好把 _pick_spawn 夹在中间，全文件只此一处调用。
	if not _spawn_picked:
		await _pick_spawn()
	await _phase_yield()
	_set_gen_stage("选址 · 矿区", 0.12)
	await _pick_mine_zones()
	await _phase_yield()
	_set_gen_stage("选址 · 水源", 0.18)
	await _pick_terrain_water()
	await _phase_yield()
	_set_gen_stage("选址 · 冷地", 0.23)
	await _pick_cold_site()
	await _phase_yield()
	_set_gen_stage("选址 · 玻璃原", 0.28)
	await _pick_glass_site()
	await _phase_yield()
	# 出生群落必须等矿区/水源/冷地/玻璃原都登记完再判；切片只认这一次结果。
	_set_gen_stage("选址 · 草原石环", 0.30)
	_refresh_spawn_biome()
	await _pick_plains_slice_site()
	_mark("noise")
	await _phase_yield()
	await _load_scenes()
	_mark("load_scenes")
	_set_gen_stage("资源索引", 0.32)
	# 水源必须早于任何区块/群落植被：_water_source_zones 先登记，后面落点才会避开池心。
	# 放在 region_content 里太晚——那时沙漠绿洲所在的区块可能已经铺过一批批处理植被，
	# 单株节点能清，MultiMesh 里的实例清不掉，实拍就成了“枯木横在水面上”。
	_set_gen_stage("水源", 0.36)
	_build_water_sources()
	await _phase_yield()
	# 冷地切片与水源同理：节点只挂一次，重复调 _phase_layers 不会重复摆放。
	_set_gen_stage("冷地切片", 0.40)
	await _build_cold_slice()
	await _phase_yield()
	# 玻璃原的黑曜石露头：必须晚于 _load_scenes（要实例化 rocks/crag），
	# 又早于任何区块传播，不能在中心镜面里再长出普通石头。
	_set_gen_stage("玻璃原", 0.44)
	_build_glass_resources()
	await _phase_yield()
	_mark("water_sources")
	# 兽径必须在此刻生成：上方 _pick_mine_zones / _pick_terrain_water / _build_water_sources
	# 已经把矿区与水源登记完；同时要早于所有区块与植被，_trail_dist 才能压掉路上的草。
	_init_trails()
	_rasterize_trails()
	# 区域语义图（512²，每像素要算高度/坡度/湿度/树种密度/河流）非常重：
	# 首次烘一次 ~45-60 s，之后走 user://zone_sem_cache 命中 2 ms。
	# 它原本是「懒触发」——第一次被 _pal_col / _fam_at 叫到时才烘，于是卡在
	# 建材质的中间，遮罩停在 44% 且没有任何说明，玩家读成「卡死进不去」。
	# 这里提前到水源/玻璃原都已登记之后主动烘，并先把阶段文字画出来再开始算。
	_set_gen_stage("区域语义烘焙（首次约 30 秒，之后秒进）", 0.44)
	await _phase_yield()
	# 分帧烘焙：每 32 行（≈6%）让一帧，进度条能动、窗口不假死。
	# 同步路径（--selftest / --sync-gen）传 0，一次跑完，行为与改前逐字节相同。
	if _stream_on or _in_async:
		await _bake_zone_sem(32)
	else:
		_bake_zone_sem(0)
	_set_gen_stage("地形网格", 0.64)

func _phase_terrain_water() -> void:
	_build_terrain()
	_mark("terrain")
	await _build_water()
	_mark("water")

func _phase_scatter() -> void:
	_scatter()
	_mark("scatter")

func _phase_region_content() -> void:
	# wild2：建筑线全部下线（遗迹群 / 地上存货 / 聚落 / 村民 / 寨墙 / 桥 / 碎石铺垫）
	# S3：水岸件改为 rect 参数——整图路径传整幅，流式路径由 _build_chunk 逐区块调。
	_build_cliffs(Rect2(-SIZE * 0.5, -SIZE * 0.5, SIZE, SIZE))
	_mark("cliffs")
	_build_terrace_walls()
	_mark("terrace_walls")
	_build_water_plants(Rect2(-SIZE * 0.5, -SIZE * 0.5, SIZE, SIZE))
	_mark("water_plants")
	_build_fall()
	_mark("fall")
	_place_player()
	_mark("player")
	# B1：出生营地篝火。_build_settlements 在 wild2 里只保留这一件道具（篝火不是建筑），
	# 但它此前没有任何调用点，导致 campfire 组恒为 0、烹饪/取暖/存档/任务链全断。
	_build_settlements()
	_build_water_sources()
	_mark("settlements")
	await _spawn_tinders()
	_mark("tinders")
	await _spawn_creatures()
	_mark("creatures")
	# 切片内容放在生物之后：守环野猪要复用 _creature_root，石环清场要能删掉已铺的树/植被。
	_build_plains_slice()
	await _flush_batches()
	_mark("batch_flush")

# ================================================================ 区域接口（预留）
# 生成收尾：统+ 上报。整图路径与分区路径共用，故统计口径始终一致
func _finish_generation() -> Dictionary:
	# 已收尾过（区域模式多次调用）：只回报，不重复打印/重复world_ready
	if not _generated_region.is_empty():
		return _generated_region
	var had_missing := _report_missing()
	print("[world] seed=", seed_value)
	print("[world] 生成完成：", _counts)
	_report_batches()
	_generated_region = {
		"rect": _region_rect,
		"seed": _region_seed,
		"cells": _region_cells,
		"counts": _counts.duplicate(),
		"missing": _missing.size(),
		"had_missing": had_missing,
	}
	_generated_regions[_region_rect] = _generated_region
	_gen_done = true
	_season_applied = -1.0
	_apply_season_to_scene()
	world_ready.emit(_counts)
	world_region_ready.emit(_generated_region)
	world_regions_ready.emit([_generated_region])
	return _generated_region

# 【预留接口】只生成 rect 覆盖范围：rect 默认 = 整图（行为与改前完全一致）# rng_seed 显式给定 同一 rect + 同一 seed 一定得到同一份结果（可复现、可校验）# force_layers=true 时补齐地水面（角色贴地需要地形，故流式加载的第一块必须传 true）# 说明：_scatter 的候选点循环按行扫描，rect 只过滤「哪些候选点参与」，所# 整图调用时与原来
# 有整图调用时与原来 for ix × for iz 顺序逐点相同，不改变任何随机数消耗顺序
func generate_region(rect: Rect2 = Rect2(), rng_seed: int = 0,
		force_layers: bool = true) -> Dictionary:
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		rect = Rect2(-SIZE / 2.0, -SIZE / 2.0, SIZE, SIZE)
	var first := not _gen_done
	_region_mode = true
	_region_rect = rect
	_region_seed = rng_seed if rng_seed != 0 else seed_value
	_region_cells = 0
	if not first and not force_layers:
		# 已生成过（地水面/全局物件都在）：只补这一块的地表散布
		pass
	elif _phase_ready():
		# 幂等：噪资源已在 _ready 里建好，这里只按需补地
		if force_layers:
			_phase_terrain_water()
	else:
		_phase_layers()
		if force_layers:
			_phase_terrain_water()
	rng.seed = _region_seed
	_place_stream_cells(rect)
	if not _gen_done:
		_phase_region_content()
	_finish_generation()
	# 缺资源属于「资产凭空消失」级别的问题，区域模式下也要每次都报
	if _report_missing():
		push_error("[world] 区域生成有缺资源：%s" % [str(_region_rect)])
	return _generated_region

# 【预留接口】分帧生成：每阶段让出主线程一次（首帧上屏更快、最大帧间隔可控）# --selftest 走同步整图路径，故自检[world][mark] 口径与改前完全可比
func generate_region_async(rect: Rect2 = Rect2(), rng_seed: int = 0, hot: bool = false) -> Dictionary:
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		rect = Rect2(-SIZE / 2.0, -SIZE / 2.0, SIZE, SIZE)
	_region_mode = true
	_region_rect = rect
	_region_seed = rng_seed if rng_seed != 0 else seed_value
	_region_cells = 0
	_in_async = true
	_spike_on = _spike_ms > 0
	_spike_prev = 0
	var t0 := Time.get_ticks_msec()
	# 顺序与同步路径完全一致（noise load_scenes terrain water scatter content），
	# 只是每个「大阶段」之间、以及散布扫描的ASYNC_BUDGET_MS 毫秒让出一次主线程
	# 随机数消耗顺序不内容与同步生成逐实例一致（同一 seed 可复现）
	# 注意：_phase_layers() _build_terrain() 各自是原子块（无法细分）
	# 它们构成frame1 间隔是分帧路径的物理下限，单独用 first_frame_atomic 记账
	world_progress.emit("layers", 0, 5)
	await _phase_layers()
	await get_tree().process_frame
	_assert_phase_marks("layers")
	world_progress.emit("terrain", 1, 5)
	await _build_terrain_async()
	_mark("terrain")
	await get_tree().process_frame
	world_progress.emit("water", 2, 5)
	await _build_water()
	_mark("water")
	await get_tree().process_frame
	# 热加载：地形+水已就位（碰撞体随地形建立）→ 释放玩家先跑起来，
	# 草/树/石/贴片在玩家游戏的同时分帧补齐（_in_async 仍为 true）
	if hot:
		# 关键：trimesh 碰撞体刚 add_child 还没进物理空间，立即 release 玩家会
		# 自由落体穿到 -500 以下（相机跟着掉地下 → 第三人称全灰）。
		# 等两个物理帧再放人，并把玩家抬回地面以上。
		await get_tree().physics_frame
		await get_tree().physics_frame
		# 异步路径此前从未调 _place_player()（它在同步路径的 _phase_region_content
		# 里）→ 玩家一直停在 tscn 初始位 (0,3,10)、悬空坠落（第三人称相机跟着掉到
		# y=-1390，画面全灰）。释放前必须先正式放置玩家。
		_place_player()
		_release_player()
		print("[world][hotload] terrain+water ready, player released; scatter continues in background")
	world_progress.emit("scatter", 3, 5)
	rng.seed = _region_seed
	await _place_stream_cells(rect)
	await _scatter_tail()
	_mark("scatter")
	await get_tree().process_frame
	world_progress.emit("content", 4, 5)
	# 必须 await：_phase_region_content() 内部 await _flush_batches()，若不等待，
	# 让出第一帧后本协程会继续跑到 `_in_async = false`，导致后续摊帧判据全为假
	# （实让出 1 、batch_flush 仍单12575 ms）
	await _phase_region_content()
	world_progress.emit("ready", 5, 5)
	_finish_generation()
	_in_async = false
	# 诊断：生成结束后再盯 6 秒，用来生成完成之后"的那一帧长
	_spike_until = Time.get_ticks_msec() + 6000
	print("[world][async] 分帧生成完成，wall +%dms（时间预%dus/帧，实际让出 %d 帧，推进 %d 格）"
		% [Time.get_ticks_msec() - t0, _budget_us, _budget_frames, _budget_cells])
	return _generated_region

func _assert_phase_marks(step: String) -> void:
	_mark(step)

func _phase_ready() -> bool:
	return _n_big != null and not _scenes.is_empty()

# 按行扫描 rect 内的候选点（与 _scatter 原循环同序同随机数消耗）
func _place_stream_cells(rect: Rect2) -> void:
	# 候选点扫描顺序 = 随机数消耗顺序：分帧只改变「什么时候让出主线程」，
	# 不改变顺序，所以分帧与同步生成的内容逐实例相同（A/B dump 已验证）
	# 让出判据 = **时间预算**（不是点数）：按点数会让生成总时长与帧率耦合
	# （每帧固N 点在 30fps 机器上比 70fps 慢一倍多）。这里每处理一格检查一
	# 本帧已用掉的微秒数，超预算就 await 一帧，于是「帧时间 原帧时间 + 预算」，
	# 生成总墙钟与机器帧率无关
	var cell := SPREAD_STEP
	var slice_start := Time.get_ticks_usec()
	_budget_cells = 0
	var nx := int(ceil(rect.size.x / cell))
	var nz := int(ceil(rect.size.y / cell))
	var x0 := rect.position.x
	var z0 := rect.position.y
	for ix in range(nx + 1):
		for iz in range(nz + 1):
			if _in_async and (Time.get_ticks_usec() - slice_start) >= _budget_us:
				await get_tree().process_frame
				slice_start = Time.get_ticks_usec()
				_budget_frames += 1
				_budget_cells += _budget_loops
				_budget_loops = 0
			var x := x0 + ix * cell + rng.randf_range(-1.2, 1.2)
			var z := z0 + iz * cell + rng.randf_range(-1.2, 1.2)
			var r := Vector2(x, z).distance_to(SPAWN_XZ)
			_budget_loops += 1
			if not _is_water(x, z) \
					and rect.has_point(Vector2(x, z)):
				_region_cells += 1
				_place_cell(x, z, r)

func _init() -> void:
	# T-023 第 1 步开关：语义窗尺寸（默认常量 1024 m / 512 px）。
	# 放在 _init 而不是 _ready：探针会 load().new() 后直接调 _bake_zone_sem，不走 _ready。
	_setup_dir_tables()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--zone-sem-size="):
			_sem_size = maxf(128.0, float(a.trim_prefix("--zone-sem-size=")))
		elif a.begins_with("--zone-sem-px="):
			_sem_px = maxi(32, int(a.trim_prefix("--zone-sem-px=")))
		elif a == "--sem-cache=0":
			_sem_cache = false
		elif a == "--massif=0":
			_massif_on = false
		elif a == "--desert=0":
			# 步4 停手线开关：沙盆地形 + f5 一起关
			_desert_on = false
		elif a == "--desert-art=0":
			_desert_art = false
		elif a == "--desert-ripple=0":
			_desert_ripple = false
		elif a == "--desert-band=0":
			_desert_band = false
		elif a == "--desert-matte=0":
			_desert_matte = false
		elif a.begins_with("--desert-hue="):
			var hp := a.trim_prefix("--desert-hue=").split(",")
			if hp.size() == 3:
				_desert_hue = Vector3(hp[0].to_float(), hp[1].to_float(), hp[2].to_float())
		elif a == "--desert-gravel=0":
			_desert_gravel = false
		elif a == "--mine-scree=0":
			_mine_scree = false
		elif a == "--mine-scree-dbg=1":
			_mine_scree_dbg = true
		elif a == "--mine-scree-grey=1":
			_mine_scree_grey = true
		elif a == "--mine-ground=0":
			_mine_ground = false
		elif a == "--mine-field-dbg=1":
			_mine_field_dbg = true
		elif a == "--desert-dbg=1":
			_desert_dbg = true
		elif a.begins_with("--desert-base="):
			_desert_base = clampf(a.trim_prefix("--desert-base=").to_float(), 0.05, 2.0)
		elif a.begins_with("--desert-lee="):
			_desert_lee = clampf(a.trim_prefix("--desert-lee=").to_float(), 0.0, 1.0)
		elif a.begins_with("--snowline="):
			# 步3 停手线开关：--snowline=999 等价于关雪（雪线抬到天上）
			_snow_line = float(a.trim_prefix("--snowline="))
		elif a.begins_with("--blockjit="):
			_block_jit_on = 1 if a.trim_prefix("--blockjit=").to_int() != 0 else 0
		elif a.begins_with("--ground-noise="):
			_ground_noise = 1 if a.trim_prefix("--ground-noise=").to_int() != 0 else 0
		elif a.begins_with("--gn-mid-lam="):
			_gn_mid_lam = clampf(a.trim_prefix("--gn-mid-lam=").to_float(), 0.0, 400.0)
		elif a.begins_with("--gn-mid-w="):
			_gn_mid_w = clampf(a.trim_prefix("--gn-mid-w=").to_float(), 0.0, 8.0)
		elif a.begins_with("--gn-mid-mode="):
			_gn_mid_mode = 1 if a.trim_prefix("--gn-mid-mode=") == "raw" else 0
		elif a.begins_with("--ground-curv="):
			_ground_curv = 1 if a.trim_prefix("--ground-curv=").to_int() != 0 else 0
		elif a.begins_with("--ground-elev="):
			_ground_elev = 1 if a.trim_prefix("--ground-elev=").to_int() != 0 else 0
		elif a.begins_with("--curv-dump="):
			_flat_keep_centers = a.trim_prefix("--curv-dump=").to_int() != 0
		elif a.begins_with("--flat-core="):
			_fc_mode = 0 if a.trim_prefix("--flat-core=") == "v7" else 1
			_fc_setup()
		elif a.begins_with("--fc-ratio="):
			_fc_ratio1 = clampf(a.trim_prefix("--fc-ratio=").to_float(), 0.05, 0.95)
			_fc_setup()
		elif a.begins_with("--fc-deep="):
			_fc_ratio2 = clampf(a.trim_prefix("--fc-deep=").to_float(), 0.05, 1.0)
			_fc_setup()
		elif a.begins_with("--fc-n="):
			_fc_n = clampi(a.trim_prefix("--fc-n=").to_int(), 2, 4)
			_fc_setup()
		elif a.begins_with("--fc-amp="):
			_fc_amp = clampf(a.trim_prefix("--fc-amp=").to_float(), 0.0, 0.3)
			_fc_setup()
		elif a.begins_with("--fc-k="):
			_fc_k = clampi(a.trim_prefix("--fc-k=").to_int(), 2, 3)
			_fc_setup()
		elif a.begins_with("--fc-guard="):
			_fc_guard = 1 if a.trim_prefix("--fc-guard=").to_int() != 0 else 0
		elif a.begins_with("--fc-jit="):
			_fc_jit = clampi(a.trim_prefix("--fc-jit=").to_int(), 0, 2)
		elif a.begins_with("--fc-jit-cell="):
			_fc_jit_cell = maxf(1.0, a.trim_prefix("--fc-jit-cell=").to_float())
		elif a.begins_with("--fc-jit-clamp="):
			_fc_jit_clamp = 1 if a.trim_prefix("--fc-jit-clamp=").to_int() != 0 else 0
		elif a.begins_with("--fc-jit-mode="):
			# 0=不抖 1=逐块（默认）2=平滑格 3=格间限步
			var _jm := clampi(a.trim_prefix("--fc-jit-mode=").to_int(), 0, 3)
			_fc_jit = 0 if _jm == 0 else (1 if _jm == 1 else 2)
			_fc_jit_smooth = 1 if _jm == 2 else 0
			_fc_jit_step = 1 if _jm == 3 else 0
		elif a.begins_with("--veg-force="):
			# 调试专用（BIOME_VEG 调表/取景）：把放置用的群落强制成指定 id。
			# 只影响 _place_biome_veg 的取表，不改 biome_at() —— 地形与群落判定仍是真值，
			# 所以截出来的图"地形是本来的、植被是借的"，不会被误当作沙漠世界证据。
			_veg_force = String(a.trim_prefix("--veg-force=")).strip_edges()
	_fc_setup()

## 截图/验收：--terrain-stage<4 时把雾/远山退回改前状态，保证第 1–3 项对比图
## 不掺第 4 项的雾变化。正常运行（stage=6）直接返回，不碰环境。
func _apply_terrain_stage_env() -> void:
	if _terrain_stage >= 4:
		return
	var we := get_node_or_null("WorldEnvironment") as WorldEnvironment
	if we == null or we.environment == null:
		return
	var e := we.environment
	e.fog_mode = 0
	e.fog_density = 0.005
	e.fog_light_color = Color(0.74, 0.75, 0.69)
	e.fog_aerial_perspective = 0.22
	e.fog_sky_affect = 0.25
	e.volumetric_fog_enabled = true
	if e.sky != null and e.sky.sky_material is ShaderMaterial:
		(e.sky.sky_material as ShaderMaterial).set_shader_parameter("mountain_amount", 0.0)


func _ready() -> void:
	# 存档要拿世界种子做「同一片地形」校验（save_system._collect_world），
	# 全工程按 group 发现系统（契约 §7 的设计取舍：不硬编码节点名），这里也照办。
	add_to_group(&"world_gen")
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seed="):
			seed_value = int(a.substr(7))
		elif a.begins_with("--chunk-slice-us="):
			# 只改让帧切分节奏，不改任何生成数值；用于提速单 A/B
			_chunk_slice_us = maxi(1000, int(a.substr(17)))
			_chunk_slice_fixed = true
		elif a == "--no-batch":
			_b_enabled = false
		elif a == "--sync-gen":
			# 显式退回一次性同步生成；默认是分帧
			# M 可以在同一份冻结代码上分别测「分帧」与「同步」两组数，A/B 才干净
			_gen_async = false
		elif a.begins_with("--season="):
			var sn := a.substr(9).strip_edges().to_lower()
			var si := SEASON_NAMES.find(sn)
			if si >= 0:
				set_season_f(float(si) + 0.5)   # 取该季正中，避开季交界
			else:
				set_season_f(sn.to_float())
		elif a.begins_with("--season-f="):
			set_season_f(a.substr(11).to_float())
		elif a.begins_with("--palette="):
			_palette_idx = clampi(int(a.substr(10)), 0, GROUND_PALETTES.size() - 1)
		elif a.begins_with("--batch-only="):
			_b_only.clear()
			for k in a.substr(13).split(",", false):
				_b_only.append(k.strip_edges())
	# 流程层指定的种子优先于 --seed=：继续游戏必须落回存档那片地形，
	# 否则 SaveSystem 的种子校验会拒绝读档（同一坐标、另一片世界）。
	var _flow := get_node_or_null("/root/GameFlow")
	if _flow != null:
		var _ps = _flow.get("pending_seed")
		if _ps != null and int(_ps) >= 0:
			seed_value = int(_ps)
	# --selftest **必须**跑真实批量通道：否则自检A/B dump 都在验逐实例通道
	# MultiMesh 路径等于没验。要对照逐实例路径时--no-batch
	# （selftest 只强制同步生成，见下_gen_async 分支。）
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--terrain-stage="):
			_terrain_stage = int(a.trim_prefix("--terrain-stage="))
	_apply_env_overrides()
	_apply_terrain_stage_env()
	rng.seed = seed_value
	_init_patch_noise()
	_region_mode = false
	var had_missing := false
	_region_rect = Rect2(-SPREAD_HALF - 4.0, -SPREAD_HALF - 4.0,
		(SPREAD_HALF + 4.0) * 2.0, (SPREAD_HALF + 4.0) * 2.0)
	_region_seed = seed_value
	_generated_region = {}
	_generated_regions.clear()
	_gen_done = false
	# 默认整图：rect 覆盖整个散布圆，_place_stream_cells 过滤不掉任何候选点
	var _force_async := "--async-gen" in OS.get_cmdline_user_args()
	# 分帧生成默认开启：把一次性的 1.4s 生成阻塞拆成每帧有界的工作量，主循环不再冻结
	# --sync-gen 可强制退回一次性同步路径；--selftest 始终同步，保证自检口径与改前可比
	var _async_path := (_gen_async or _force_async) and not ("--selftest" in OS.get_cmdline_user_args())
	# ---- 流式加载（默认开）----
	# 需求：「对地图只做当前场景加载，不一次性加载完所有地图」。
	# 只建玩家脚下与周围的区块，走远再补，离开就卸载；世界之外没有边界，
	# 所以以后要「随机扩建」只需扩 CHUNK_RADIUS 或往新方向继续生成区块。
	# --no-stream 退回整图（对照/截图用）；--selftest 必须整图（自检要覆盖全图资产）。
	var _want_stream := not ("--no-stream" in OS.get_cmdline_user_args()) \
			and not ("--selftest" in OS.get_cmdline_user_args())
	# 诊断开关：--no-shadow 关掉太阳投影。用来判别「流式区块的大块直边明暗」
	# 是方向光阴影级联/投影问题，还是地形法线经 toon 色阶量化出来的等值带。
	if "--no-shadow" in OS.get_cmdline_user_args():
		var _sun := get_node_or_null("Sun") as DirectionalLight3D
		if _sun == null:
			_sun = get_parent().get_node_or_null("Sun") as DirectionalLight3D
		if _sun != null:
			_sun.shadow_enabled = false
			print("[world][dbg] 太阳阴影已关闭（--no-shadow）")
	if _want_stream:
		_stream_on = true
		# 引导期禁止流式排队：旧行为会按场景原点排 25 块，建完再卸载（实测 0.58 s 白烧）。
		_stream_boot = true
		# 诊断：流式路径也开尖峰探针（原先只在整图 async 分支置位，导致默认真实启动无逐帧数据）。
		_spike_on = _spike_ms > 0
		_spike_prev = 0
		_spike_until = Time.get_ticks_msec() + 15000
		generation_done = false
		_set_gen_stage("准备", 0.0)
		_hold_player()
		await _phase_layers()
		# 先同步建出出生点所在区块：地形碰撞体必须在玩家落地前存在。
		# 这里必须用 SPAWN_XZ 算区块——区块网格的原点钉在出生点（_chunk_of 里减了
		# CHUNK_ORIGIN），写世界原点 (0,0) 会建到 2.4 km 外的 (-34,-21)，
		# 出生点脚下反而没有碰撞体，玩家一解冻就往下掉。
		var c0 := _chunk_of(Vector3(SPAWN_XZ.x, 0.0, SPAWN_XZ.y))
		# 开局这一块必须按出生点判 lod，不能按玩家当前位置（玩家还没 _place_player()，
		# 停在场景原点 = 区块 (-34,-21)，会把中心块误判成远环壳）。见 START_CENTER_DETAIL。
		await _build_chunk(c0, 0 if START_CENTER_DETAIL else -1)
		_set_gen_stage("出生区块", 0.66)
		# 梯田墙是一次性全局地标；水草/崖壁已并入 _build_chunk 按区块生成，
		# 瀑布则绑出生地标（见 _build_spawn_fall 的说明）。
		_build_terrace_walls()
		_build_spawn_fall()
		# 中心区块就是「当前场景」，到此视为生成完成：季节染色/雾才肯上屏
		_gen_done = true
		_season_applied = -1.0
		# B1：出生营地的篝火。与下面的物资/生物一样，是不属于任何区块的全局一次性
		# 内容；漏在流式路径之外 → 默认启动一座篝火都没有，烹饪/取暖/存档/任务链
		# 全断（而走整图路径的截图又是对的，极难发现）。
		# 必须排 _apply_season_to_scene() 之前：同为出生篝火，流式与整图要吃到同样的
		# 季节染色，否则两条启动路径的篝火颜色不一致。
		# 篝火是道具、不是建筑，不违反 wild2「一件建筑都不留」。
		_build_settlements()
		_build_water_sources()
		# 季节染色按 4 ms 预算跨帧：整场景上百个网格一次染完会形成 100 ms 级尖峰。
		# 只改流式启动（默认路径）的节奏；整图同步路径保持原样，自检/截图口径不变。
		_set_gen_stage("季节染色", 0.70)
		await _apply_season_to_chunk(self)
		_season_applied = season_f
		_apply_season_fog()
		_set_gen_stage("放置玩家", 0.74)
		_place_player()
		# 出生营地的可再生资源与野生生物：这两件**不属于任何区块**，是全局一次性内容。
		# 漏在流式路径之外，默认启动就看不到一处资源、一只活物——
		# 玩家会以为「这游戏没有玩法」，而成全图路径的截图又是对的，极难发现。
		_set_gen_stage("出生资源", 0.82)
		await _spawn_tinders()
		_set_gen_stage("生物", 0.90)
		# 2026-12-02：流式路径此前只置了阶段名、没有真正投放生物，
		# 默认双击启动会得到一张「一只动物都没有」的地图（整图路径才有）。
		# 这里补上调用，后续的补生逻辑才有基数可维护。
		await _spawn_creatures()
		_set_gen_stage("材质预热", 0.97)
		# 实测：240 件预热只能把发布后的最大尖峰 110→99 ms，却要多花 0.6~0.8 s 加载；
		# 且 479 ms 的真身是冷地雪毯几何（已按环切片），不是 Shader 编译。
		# 因此默认关闭，需要时用 --warm-shaders 打开（低端显卡可再评估）。
		if "--warm-shaders" in OS.get_cmdline_user_args():
			await _warmup_shaders()
		# 2026-12-12：首屏先建 3×3 再放人。
		# 原来放人那一刻只有中心一块，四周 8 块交给运行期流式按 2.6 s/块慢慢补；
		# 远景环只盖 150 m 之外，脚下到 150 m 这一圈是空的 ⇒ 一抬头就是
		# 「绿色地形戛然而止 + 一片米白天空」的直边。现在环 1 建完再放人，
		# 环 2 仍交给流式在玩的时候补。--boot-ring=0 退回旧行为（只建中心块）。
		# 位置必须压在 _release_player() 之前、全部全局一次性内容之后：
		# 树的候选点表是跨区块共享的，插在 settlements/季节染色/生物投放之前
		# 会让同 seed 的 (-3,0) 树数 37→47（实测），即世界不再可复现。
		var boot_ring := 1
		for a in OS.get_cmdline_user_args():
			if a.begins_with("--boot-ring="):
				boot_ring = clampi(int(a.trim_prefix("--boot-ring=")), 0, CHUNK_RADIUS)
		if boot_ring >= 1:
			var total := (boot_ring * 2 + 1) * (boot_ring * 2 + 1) - 1
			var done_n := 0
			for ring in range(1, boot_ring + 1):
				var cells: Array[Vector2i] = []
				for dz in range(-ring, ring + 1):
					for dx in range(-ring, ring + 1):
						if maxi(absi(dx), absi(dz)) != ring:
							continue
						cells.append(c0 + Vector2i(dx, dz))
				# 环内顺序必须与 _update_stream() 完全一致（dz 升序、dx 升序）。
				# 换序会让同一 seed 的树数从 34→30、49→47（2026-12-12 实测）。
				for cc in cells:
					done_n += 1
					if _chunks.has(cc):
						continue
					_set_gen_stage("周围区块 %d/%d" % [done_n, total],
							0.97 + 0.02 * float(done_n - 1) / float(maxi(total, 1)))
					await _build_chunk(cc, 0)
		_release_player()
		# 开局先把远景地形环建出来。它平时在 _stream_tick 里排在所有近处区块与细节之后，
		# 开局要等 24 块近处地形全建完（数秒）才轮到；这段时间镜头只要往外看，
		# 就是「绿色地形戛然而止 + 一片米白天空」的直边。环只依赖区块坐标，
		# 临时借用 _last_player_chunk 把它建掉，再恢复哨兵值让 _update_stream() 正常排队。
		_last_player_chunk = c0
		_far_force = true
		await _build_far_ring(c0)
		_far_force = false
		_last_player_chunk = Vector2i(2147480000, 2147480000)
		# 引导结束：恢复流式排队。
		_stream_boot = false
		# 注意：不能在这里预置 _last_player_chunk，否则 _update_stream() 会以为
		# 「玩家没换区块」而直接 return，周边 8 块永远排不上队
		_update_stream()
		# 截图/调试：把周边区块一次性建完再往下走（否则 --shot-frames 很少时画面上
		# 只有中心一块地形，邻块缺失处会露出天空，看图会误判成接缝或空洞）。
		if "--shot-preload" in OS.get_cmdline_user_args():
			var guard := 0
			while guard < 64:
				guard += 1
				_update_stream()
				if _pending_chunks.is_empty():
					break
				await _build_chunk(_pending_chunks.pop_front())
		if STREAM_LOG:
			print("[world][stream] 流式加载：区块 %.0f m，保留半径 %d，视野约 %.0f m；其余区块按玩家位置按需生成"
					% [CHUNK, CHUNK_RADIUS, CHUNK * float(CHUNK_RADIUS * 2 + 1)])
	elif _async_path:
		# 惰性玩家：分帧生成期间跨多个物理帧，Player 自带 player.gd 的重力
		# 此刻地形碰撞体尚未建立，玩家会在真空里加速下坠，可能在高帧间隔时穿透地形
		# 故生成期冻结玩家物理，等 _place_player() 摆好后由 _release_player() 恢复
		# 同步路径不受影响（它在同一_ready 帧内建完地形，物理从未插入）
		_hold_player()
		await generate_region_async(Rect2(), 0, true)
		_release_player()
	else:
		_phase_layers()
		_phase_terrain_water()
		_phase_scatter()
		_phase_region_content()
		_finish_generation()
		had_missing = bool(_generated_region.get("had_missing", false))
	if "--selftest" in OS.get_cmdline_user_args():
		await get_tree().process_frame
		await get_tree().process_frame
		# 顶点色口径（改动后）*每个实际发出的渲染节点算 1 *，不是每surface 1 条
		# 改动checked 累加的是 mesh surface 数，MultiMesh mesh 会被 430 个节
		# 重复引用，surface 累加会随分块数虚增，不能与「改动前节点数」对照
		# 现在：checked = (#MeshInstance3D) + (#MultiMeshInstance3D)，同量纲、可直接对照
		# MultiMesh 内部实例数另mm_instances 单独报告，绝不用它撑 checked 的数字
		var checked := 0
		var bad := 0
		var mi_nodes := 0
		var mmi_nodes := 0
		var mm_instances := 0
		for mi in find_children("*", "MeshInstance3D", true, false):
			mi_nodes += 1
			checked += 1
			if _vcol_bad((mi as MeshInstance3D).mesh):
				bad += 1
		for mmi in find_children("*", "MultiMeshInstance3D", true, false):
			mmi_nodes += 1
			var mmn := (mmi as MultiMeshInstance3D).multimesh
			if mmn == null:
				continue
			mm_instances += mmn.instance_count
			checked += 1
			if _vcol_bad(mmn.mesh):
				bad += 1
		print("RUIN_VARIANT_CHECK ", _ruin_used)
		print("TREE_TIER_CHECK ", _tree_tiers)
		print("VCOL_CHECK checked=", checked, " bad=", bad,
			" meshinstance_nodes=", mi_nodes,
			" multimeshinstance_nodes=", mmi_nodes,
			" mm_instances=", mm_instances)
		print("MISSING_CHECK missing=", _missing.size())
		print("TABLE_CHECK issues=", _table_issues)
		if had_missing:
			print("WORLD_FAIL")
			get_tree().quit(1)
			return
		print("WORLD_OK")
		get_tree().quit(0)
	# 兼容 "--screenshot" 与 "--screenshot=<路径>" 两种写法（旧代码用精确相等判断，
	# 传了 =<路径> 就永远进不来，表现为「不打印 SHOT_SAVED、不生成 png」）
	var _shot_wanted := false
	for a0 in OS.get_cmdline_user_args():
		if a0 == "--screenshot" or a0.begins_with("--screenshot="):
			_shot_wanted = true
	if _shot_wanted:
		# headless 启动：可指定机位，等若干帧后自动截图退
		# 用法- --screenshot[=<目录.png 路径>] [--shot=px,py,pz,lx,ly,lz] [--out=名字]
		# 【默认输出目录】user://shots/%APPDATA%\Godot\app_userdata\<项目\shots\），
		# 也就*工程目录之外**：截图不再堆res://tools/ 污染工程.ctex 导入缓存
		# 显式--screenshot=<绝对路径 res:// user://> 时按给定路径写，行为不变
		var cam_pos := Vector3(0, 2.0, 14)
		var cam_look := Vector3(0, 1.0, 0)
		var shot_player := false
		var out_name := "_world_shot"
		var out_spec := ""
		# 渲染帧数：真机（GPU 软渲染/高分辨率）每帧可能要几百毫秒，默认 90 帧会跑几分钟，
		# 想快速出图可传 --shot-frames=8。世界在第 1 帧就已建好，帧数只影响阴影/雾等
		# 需要几帧才稳定的效果，8~12 帧足够看清几何。
		var shot_frames := 90
		for a in OS.get_cmdline_user_args():
			if a.begins_with("--shot="):
				var spec := a.substr(7).strip_edges()
				# --shot=player：用玩家自带第三人称相机，验证真实游玩视角。
				# 世界出生点地面高度约 30 m 以上，手填 --shot 很容易把相机埋进山里拍出空白。
				if spec == "player":
					shot_player = true
					continue
				var parts := spec.split(",")
				if parts.size() >= 6:
					cam_pos = Vector3(float(parts[0]), float(parts[1]), float(parts[2]))
					cam_look = Vector3(float(parts[3]), float(parts[4]), float(parts[5]))
			elif a.begins_with("--shot-frames="):
				shot_frames = maxi(1, int(a.substr(14)))
			elif a.begins_with("--screenshot="):
				out_spec = a.substr(13).strip_edges()
			elif a.begins_with("--out="):
				out_name = a.substr(6)
		if shot_player:
			# 游玩视角＝IsoCamera 自己那台相机（越肩第三人称，含右肩偏移/俯角）。
			# Player/Head/Camera3D 只是第一人称备用相机，用它会拍成「有身体却看不见」。
			var vp_cam := get_viewport().get_camera_3d()
			if vp_cam == null:
				push_error("--shot=player：视口没有当前相机，回落固定机位")
			else:
				print("SHOT_CAM ", vp_cam.get_path())
		else:
			var cam := Camera3D.new()
			add_child(cam)
			cam.fov = 70.0
			cam.position = cam_pos
			cam.look_at_from_position(cam_pos, cam_look, Vector3.UP)
			cam.make_current()
		for i in range(shot_frames):
			await get_tree().process_frame
		# 必须在「这一帧真的画完」之后再去读视口纹理：
		# 直接 get_image() 会撞上还没提交的渲染帧，Vulkan/GL 两条驱动都会卡死
		# （实测进程不再打日志、也不生成 png，等十几分钟都没 SHOT_SAVED）。
		await RenderingServer.frame_post_draw
		var shot: Image = null
		var out_path := _resolve_shot_path(out_spec, out_name)
		# 读回偶尔给空图（窗口被遮挡/刚切换渲染器时），重试三次再放弃。
		for _t in range(3):
			shot = get_viewport().get_texture().get_image()
			if shot != null and not shot.is_empty():
				break
			await RenderingServer.frame_post_draw
		if shot == null or shot.is_empty():
			push_error("--screenshot：视口纹理读回为空，未生成图片")
			get_tree().quit(2)
			return
		shot.save_png(out_path)
		print("SHOT_SAVED ", out_path)
		get_tree().quit(0)

# 逐节点（而非surface）的顶点色判据：mesh 上是否存在「有 COLOR_0 通道# 材质StandardMaterial3D、却没开 vertex_color_use_as_albedo」的 surface# 一mesh 只要有任何一条这surface 就算这个渲染节点 bad；否则算 1 checked# 这与自检的「一节点一条」口径配套，避免 MultiMesh 的共mesh 被分块数重复累加
func _vcol_bad(m: Mesh) -> bool:
	if m == null:
		return false
	for s in range(m.get_surface_count()):
		var mat: Material = m.surface_get_material(s)
		var has_col: bool = m.surface_get_arrays(s)[Mesh.ARRAY_COLOR] != null
		if mat is StandardMaterial3D and has_col:
			if not (mat as StandardMaterial3D).vertex_color_use_as_albedo:
				return true
	return false

# 截图落盘路径：默认工程外 user://shots/；显spec 支持绝对路径 / res:// / user://# 给目录时out_name 拼文件名（不含扩展名时补 .png）。注释与实现保持同步
func _resolve_shot_path(spec: String, out_name: String) -> String:
	var name := out_name
	if not name.to_lower().ends_with(".png"):
		name += ".png"
	var target := "user://shots/" + name
	if spec != "":
		if spec.ends_with("/") or spec.ends_with("\\") or not spec.get_file().contains("."):
			target = spec.path_join(name)
		else:
			target = spec
	var abs_path := target
	var lower := target.to_lower()
	if lower.begins_with("res://") or lower.begins_with("user://") \
			or lower.begins_with("gs://") or target.contains(":"):
		abs_path = ProjectSettings.globalize_path(target)
	else:
		abs_path = ProjectSettings.globalize_path("user://" + target)
	var dir := abs_path.get_base_dir()
	if not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	return abs_path

func _make_noise(freq: float, oct: int) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = seed_value
	n.frequency = freq
	n.fractal_octaves = oct
	return n

# 文件资源键反向索引（QUAD_ALIAS 键→文件名，这里翻过来）# 一次建好、按文件名键排序，保证不seed / 不同机器上的登记顺序完全一致
func _build_quad_index() -> void:
	if not _quad_keys_by_file.is_empty():
		return
	_unmapped.clear()
	for key in QUAD_ALIAS:
		var fn: String = QUAD_ALIAS[key]
		if not _quad_keys_by_file.has(fn):
			_quad_keys_by_file[fn] = []
		(_quad_keys_by_file[fn] as Array).append(key)
	for fn in _quad_keys_by_file:
		(_quad_keys_by_file[fn] as Array).sort()
	var files: Array = _quad_keys_by_file.keys()
	files.sort()
	# 空键列表的文件不存在也无所谓；这里只在真正加载时判存在，不提前报错
	print("[world][quad] 块面库索引：%d 个文%d 个资源键"
		% [files.size(), QUAD_ALIAS.size()])

# 资产载入：块面库 资源键# 一.glb 文件要顶多个旧资源键（如 qt_tree_broad 同时oak/verdant/amethyst/
# blossom/glowmoon），所以登记循环是「文键列表」，而不是旧实现# 「类别目同名键」。下游判定全部依<类别>/<名字> 这个键格式，故键本身不变
func _load_scenes() -> void:
	var lslice := Time.get_ticks_usec()
	_build_quad_index()
	var dir := DirAccess.open(QUAD_DIR)
	if dir == null:
		push_error("[world] 块面库目录打不开：%s（世界将没有任何可放置资产）" % QUAD_DIR)
		return
	# 第一遍：把目录里.glb 全部交给后台线程解析。请求本身不阻塞主线程，
	# 真正的解析发生在途中的帧里；取回阶段才是主线程开销（见下面的文件级让出）
	var found: Array = []
	dir.list_dir_begin()
	var fn := dir.get_next()
	while fn != "":
		if fn.ends_with(".glb"):
			found.append(fn)
		fn = dir.get_next()
	dir.list_dir_end()
	# 排序后处理：目录枚举顺序不保证稳定，同一 seed 必须得到同一登记顺序
	found.sort()
	var paths: Array = []
	for f in found:
		var full: String = QUAD_DIR + "/" + f
		paths.append(full)
		ResourceLoader.load_threaded_request(full)
	# 第二遍：等后台解析完再取回并按映射登记
	await _quad_register(paths, lslice)

# 取回阶段：把 paths 里已解析好的 PackedScene 按「文件名 资源键」登记进 _scenes# 注意这是协程（内await），调用方必await，否则摊帧判据会失效（历史坑）
func _quad_register(paths: Array, lslice_in: int) -> void:
	var lslice: int = lslice_in
	var _trace := "--perf-trace" in OS.get_cmdline_user_args()
	var _t0 := Time.get_ticks_usec()
	for full in paths:
		var packed: PackedScene = null
		var st := ResourceLoader.THREAD_LOAD_INVALID_RESOURCE
		while true:
			st = ResourceLoader.load_threaded_get_status(full)
			if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				if not (_in_async or _stream_on):
					break   # 同步路径不空转：跳出后走下面的同load() 兜底
				await get_tree().process_frame
				lslice = Time.get_ticks_usec()
				_budget_frames += 1
				continue
			break
		if st == ResourceLoader.THREAD_LOAD_LOADED:
			packed = ResourceLoader.load_threaded_get(full) as PackedScene
		if packed == null:
			packed = load(full)   # 兜底：线程加载不可用时退回同步载
		var fname: String = (full as String).get_file().trim_suffix(".glb")
		if packed == null:
			push_error("[world] 块面库资源载入失败：%s" % full)
			continue
		var keys: Array = _quad_keys_by_file.get(fname, [])
		if keys.is_empty():
			# 库里有、映射表没写：登记成 quad/<备用，并记一笔待映射
			_scenes["quad/" + fname] = packed
			_unmapped.append(fname)
		else:
			for key in keys:
				_scenes[key] = packed
				# 遗迹件按 _ruin_pick() 生成 "<类型>_a/_b/_c" 的变体键；块面库一类只
				# 一个文件，故把该键的三个变体名一并登记成同一PackedScene
				var kname: String = (key as String).split("/")[1]
				if RUIN_TYPES.has(kname):
					for v in RUIN_VARIANTS:
						_scenes["rocks/" + kname + "_" + v] = packed
		# 文件级让出：取回+建模板也要按预算摊开（同步路径判据恒假）
		if (_in_async or _stream_on) and (Time.get_ticks_usec() - lslice) >= _budget_us:
			await get_tree().process_frame
			lslice = Time.get_ticks_usec()
			_budget_frames += 1
	# P1 手绘草卡片：默认关闭；--grass-cards=1 时才注册/生成。
	# 远景/中景成立，近景仍有纸片感，先不替换正式草层。
	if _grass_cards:
		for _ci in range(3):
			_scenes["card/grass_" + "abc"[_ci]] = _make_grass_card_scene(_ci)
	if _grass_sdf:
		for _ci in range(3):
			_scenes["card/grass_sdf_" + "abc"[_ci]] = _make_grass_sdf_scene(_ci)

	# 批量模板索引：BATCH_KINDS 里的类别*每个资源*各建一份，
	# 这样 _spawn_batched 拿到parts 与逐实例路径的子网格完全一致
	# 块面库里多个资源键共用同一.glb（如 grass/* 全指 qt_grass），所以按
	# PackedScene 实例 ID 缓存已经 instantiate 过的 parts：同一份资源只展开一次，
	# 再把 part 字典复制给其余键（mesh 是共享资源，复制字典即可）
	var bkeys: Array = []
	var _tb := Time.get_ticks_usec()
	for key in _scenes:
		var kind: String = (key as String).split("/")[0]
		if BATCH_KINDS.has(kind) and not _b_templates.has(key):
			bkeys.append(key)
	bkeys.sort()
	if _trace:
		print("[perf][load] files=%d register=%.0fms batch_keys=%d"
			% [paths.size(), (Time.get_ticks_usec() - _t0) / 1000.0, bkeys.size()])
	var tcache: Dictionary = {}
	for key in bkeys:
		var packed: PackedScene = _scenes[key]
		var pid: int = packed.get_instance_id()
		var carpet_tint := _carpet_tint_enabled() and CARPET_TINTS.has(key)
		if tcache.has(pid) and not carpet_tint:
			_b_templates[key] = _copy_parts(tcache[pid], key)
			continue
		var parts := _index_mesh_templates(key, packed)
		if not carpet_tint:
			tcache[pid] = parts
		if _in_async or _stream_on:
			await get_tree().process_frame
	if _trace:
		print("[perf][load] batch=%.0fms total=%.0fms"
			% [(Time.get_ticks_usec() - _tb) / 1000.0,
				(Time.get_ticks_usec() - _t0) / 1000.0])
	if not _unmapped.is_empty():
		# 注意：这不是「缺文件」。意思是「块面库目录里有这个 .glb，但 QUAD_ALIAS
		# 里没有它的资源键」——资源本身是好的，只是没有生态表会去挑它。
		# 已知的（2026-12-01 核对，都在 assets/quad 下）：
		#   qt_player / qt_hero —— 旧角色模型，玩家已统一走 simple 素体，
		#                          其中 qt_hero 已移入 player_models_20261201 归档
		print("[world][quad] 块面库有 %d 个文件未在映射表登记（不影响运行）：%s"
			% [_unmapped.size(), _unmapped])

## P1.5 草卡片场景：单 quad + 真 alpha 贴图，运行时 pack，不落盘。
## 三档用三张 512 手绘草簇；十字 quad = 4 tri。
func _make_grass_card_scene(variant: int) -> PackedScene:
	var root := Node3D.new()
	var mi := MeshInstance3D.new()
	# QuadMesh 默认是「平躺」的 FACE_Y —— P1.5 的卡片其实一直是地面贴片。
	# P1.7 要立叶：显式建 FACE_Z 的 PlaneMesh（X-Y 平面，法线 +Z），十字交叉。
	var qm: PrimitiveMesh
	if _grass_carpet:
		var pm := PlaneMesh.new()
		pm.orientation = PlaneMesh.FACE_Z
		pm.size = Vector2(0.95, 0.65)
		pm.center_offset = Vector3(0.0, 0.325, 0.0)
		qm = pm
	else:
		var qq := QuadMesh.new()
		qq.size = Vector2(0.95, 0.65)
		qq.center_offset = Vector3(0.0, 0.325, 0.0)
		qm = qq
	var mat := ShaderMaterial.new()
	mat.shader = load("res://assets/cards/grass_card_blend.gdshader" if _grass_carpet
			else "res://assets/cards/grass_card.gdshader")
	mat.set_shader_parameter("albedo_tex",
			load("res://assets/cards/grass_clump_%s.png" % "abc"[variant]))
	mat.set_shader_parameter("tint", Color(0.95, 0.98, 0.90, 1.0))
	qm.surface_set_material(0, mat)
	mi.mesh = qm
	root.add_child(mi)
	mi.owner = root
	# 十字交叉第二张：单张 quad 在某些角度只剩一条线，交叉后 4 tri 仍有体积。
	var mi2 := MeshInstance3D.new()
	mi2.mesh = qm
	mi2.transform = Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3.ZERO)
	root.add_child(mi2)
	mi2.owner = root
	var ps := PackedScene.new()
	ps.pack(root)
	root.free()
	return ps


## P1/P1.6 实心扇面卡：0.85×0.45 十字 quad，4 tri；扇面保覆盖，贴图叠质感。
func _make_grass_sdf_scene(variant: int) -> PackedScene:
	var root := Node3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(0.85, 0.45)
	qm.center_offset = Vector3(0.0, 0.225, 0.0)
	var mat := ShaderMaterial.new()
	mat.shader = load("res://assets/cards/grass_card_sdf.gdshader")
	mat.set_shader_parameter("grass_tex",
			load("res://assets/cards/grass_ground_512.png"))
	mat.set_shader_parameter("tex_mix", 1.0 if _sdf_tex else 0.0)
	mat.set_shader_parameter("variant", float(variant))
	var tints := [Color(1.00, 1.00, 0.92, 1.0), Color(0.96, 1.00, 0.90, 1.0),
			Color(1.04, 1.00, 0.86, 1.0)]
	mat.set_shader_parameter("tint", tints[variant])
	qm.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.mesh = qm
	root.add_child(mi)
	mi.owner = root
	var mi2 := MeshInstance3D.new()
	mi2.mesh = qm
	mi2.transform = Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3.ZERO)
	root.add_child(mi2)
	mi2.owner = root
	var ps := PackedScene.new()
	ps.pack(root)
	root.free()
	return ps

# 为另一个资源键复制一templates（只#序号前缀里的 res 名，mesh 引用共享）
func _copy_parts(src: Array, res: String) -> Array:
	var out: Array = []
	var i := 0
	for p in src:
		var mesh: Mesh = (p as Dictionary)["mesh"]
		out.append({"key": "%s#%d" % [res, i], "mesh": mesh,
			"local": (p as Dictionary)["local"]})
		i += 1
	return out

# 低多边形草簇 v2：一簇 = 若干宽窄不一的叶片，根点在整个小圆盘里随机分布，
# 倒伏方向也各自随机（互相交叉），近景不再读成「同一个圆心的星形扇/多肉」。
# 叶片做二次弧弯 + 轻微侧卷，宽度从根到尖收到约 5%；高度偏矮分布，
# 少量高叶把轮廓撑起来。一株 ≈ 132 tri（枯草 90 tri），仍是纯低模。
# variant 0 = 草甸（叶多、稍高）；1 = 枯草/高处（叶少、稍矮）。
func _build_tuft_mesh(variant: int) -> ArrayMesh:
	var rnd := RandomNumberGenerator.new()
	rnd.seed = 7717 + variant * 409
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# 顶点色在 abs_pal=1 下不参与着色（片元直接用逐实例色板），这里只保留
	# 根暗尖亮的写法给 --grass-pal=0 的退路用。
	var c_base := Color(0.34, 0.42, 0.25)
	var c_tip := Color(0.82, 0.92, 0.58)
	var n_blades := 22 if variant == 0 else 15
	var h_max := 0.47 if variant == 0 else 0.41
	var w_mul := 1.0 if variant == 0 else 0.88
	for i in range(n_blades):
		# 根点在整个小圆盘里均匀取（不是角度均分），叶片的倒伏方向也独立随机：
		# 叶片互相交叉，读成一丛，而不是从同一个圆心辐射出去的海胆/多肉。
		var ra := rnd.randf() * TAU
		var rr := 0.085 * sqrt(rnd.randf())
		var root := Vector3(cos(ra) * rr, 0.0, sin(ra) * rr)
		var da := rnd.randf() * TAU
		var outw := Vector3(cos(da), 0.0, sin(da))
		# 高度分布偏矮：多数是 55%~90%，少量高叶把轮廓撑起来。
		var hh := h_max * (0.55 + 0.45 * sqrt(rnd.randf()))
		var w := rnd.randf_range(0.046, 0.076) * w_mul
		var lean := hh * rnd.randf_range(0.12, 0.58)
		var tw := rnd.randf_range(-0.30, 0.30)
		var side := Vector3(-outw.z, 0.0, outw.x).rotated(Vector3.UP, tw).normalized()
		var bright := clampf(rnd.randf_range(0.90, 1.08), 0.0, 1.15)
		# 逐叶明度：写进顶点色 alpha，shader 的 blade_rand 用它把叶片拆开
		# （abs_pal 档不看 COLOR.rgb，但会读 COLOR.a；整片叶同值）。
		var rj := rnd.randf_range(0.82, 1.18)
		var curl := rnd.randf_range(-0.022, 0.022)
		var ts := [0.0, 0.38, 0.72, 1.0]
		var pts: Array[Vector3] = []
		var ws: Array[float] = []
		for t in ts:
			var bend := lean * pow(float(t), 1.65)
			var wob := sin(float(t) * 3.1 + da) * 0.006 * float(t)
			pts.append(root + outw * bend + Vector3(0.0, hh * float(t), 0.0)
					+ side * (wob + curl * float(t) * float(t)))
			ws.append((w * (1.0 - pow(float(t), 1.25) * 0.94) + 0.003) * 0.5)
		for s in range(3):
			var t0: float = ts[s]
			var t1: float = ts[s + 1]
			var p0: Vector3 = pts[s]
			var p1: Vector3 = pts[s + 1]
			var w0: float = ws[s]
			var w1: float = ws[s + 1]
			var c0 := _tuft_col(c_base, c_tip, t0, bright, rj)
			var c1 := _tuft_col(c_base, c_tip, t1, bright, rj)
			var a := p0 - side * w0
			var b := p1 - side * w1
			var c := p1 + side * w1
			var d := p0 + side * w0
			_tuft_tri(st, a, b, c, Vector2(0.0, t0), Vector2(0.0, t1), Vector2(1.0, t1),
					c0, c1, c1)
			_tuft_tri(st, a, c, d, Vector2(0.0, t0), Vector2(1.0, t1), Vector2(1.0, t0),
					c0, c1, c0)
	return st.commit()


## 草簇顶点色：rgb 走「根暗尖亮」的退路配色，alpha 存逐叶明度（blade_rand 用）。
func _tuft_col(cb: Color, ct: Color, t: float, bright: float, rj: float) -> Color:
	var c := cb.lerp(ct, t) * bright
	c.a = rj
	return c


func _tuft_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3,
		ua: Vector2, ub: Vector2, uc: Vector2, ca: Color, cb: Color, cc: Color) -> void:
	st.set_normal(Vector3.UP)
	st.set_uv(ua)
	st.set_color(ca)
	st.add_vertex(a)
	st.set_normal(Vector3.UP)
	st.set_uv(ub)
	st.set_color(cb)
	st.add_vertex(b)
	st.set_normal(Vector3.UP)
	st.set_uv(uc)
	st.set_color(cc)
	st.add_vertex(c)


# ================================================================ 低多边形白桦（2026-12-05）
#
# 原 qt_tree_birch 的 GT_Near 是 6869 tri 的密集叶卡，近景读作写实树，
# 和低模石头、草簇、块面地形不是同一种语言。这里在摆放时把 GT_Near/GT_Far
# 换成程序化低模树：
#   * 干：六棱锥、下粗上细、略倾斜；白桦色 + 几道深色横斑；
#   * 冠：13 个二十面体叶团，下/中/上三档平色直接烘进顶点色；
#   * 3 个变体按落点哈希选，避免整片林子同一棵树。
# 颜色仍走现有树 shader（grade / canopy_hue / bark 掩码 / 风摆 / 叶背补光），
# 只把它的「树冠三档高度乘子」在该树上置 1，避免与顶点色三档二次压暗。
var _birch_low_meshes := {}


func _swap_birch_lowpoly(inst: Node3D, x: float, z: float) -> void:
	var hk: int = abs(hash([int(round(x * 4.0)), int(round(z * 4.0))]))
	var mesh := _build_birch_lowpoly_mesh(hk % 3)
	for c in inst.find_children("*", "MeshInstance3D", true, false):
		var nm := String((c as Node).name)
		if nm == "GT_Near" or nm == "GT_Far":
			(c as MeshInstance3D).mesh = mesh


func _build_birch_lowpoly_mesh(variant: int) -> ArrayMesh:
	if _birch_low_meshes.has(variant):
		return _birch_low_meshes[variant] as ArrayMesh
	var rnd := RandomNumberGenerator.new()
	rnd.seed = 4513 + variant * 977
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_birch_lowpoly_trunk(st, rnd)
	# 三档平色（线性空间，与 GLB 叶片均值 (0.180,0.345,0.107) 同族）：
	# 底档深 -> 中档 -> 顶档亮，差 15~20%，在树 shader 的补光/光照下仍读得出三档。
	var c_lo := Color(0.121, 0.232, 0.072)
	var c_mid := Color(0.150, 0.287, 0.089)
	var c_hi := Color(0.184, 0.352, 0.109)
	# 冠幅压到 3.2~8.9 m、叶团压扁（ry 约为 rx 的 0.65），并把树干露出段收到 3 m 左右：
	# 原版六个圆球在近景读作「棒棒糖」，压扁 + 增多后才是成片的低模冠层。
	# 13 个小叶团（半径 0.7~1.2 m）比 9 个大球更碎，近景不再读成"绿色石头"；
	# 仍按下/中/上三档各占一组，三档平色不变。
	var clusters := [
		[Vector3(-1.30, 4.10, 0.35), Vector3(1.05, 0.78, 1.00), c_lo],
		[Vector3(1.15, 4.25, -0.45), Vector3(1.02, 0.76, 0.96), c_lo],
		[Vector3(-0.10, 3.85, -0.70), Vector3(0.95, 0.72, 0.92), c_lo],
		[Vector3(0.20, 4.65, 0.75), Vector3(1.00, 0.74, 0.95), c_lo],
		[Vector3(-1.45, 5.55, -0.30), Vector3(1.05, 0.82, 1.00), c_mid],
		[Vector3(1.40, 5.45, 0.30), Vector3(1.02, 0.80, 0.98), c_mid],
		[Vector3(0.00, 5.70, -0.05), Vector3(1.20, 0.90, 1.15), c_mid],
		[Vector3(-0.55, 6.25, 0.85), Vector3(0.95, 0.76, 0.92), c_mid],
		[Vector3(0.65, 6.35, -0.75), Vector3(0.92, 0.74, 0.90), c_mid],
		[Vector3(-0.95, 7.25, 0.25), Vector3(0.95, 0.72, 0.90), c_hi],
		[Vector3(0.90, 7.40, -0.15), Vector3(0.92, 0.70, 0.88), c_hi],
		[Vector3(0.15, 7.95, 0.55), Vector3(0.85, 0.66, 0.82), c_hi],
		[Vector3(-0.10, 8.35, -0.35), Vector3(0.78, 0.62, 0.76), c_hi],
	]
	for cl in clusters:
		var off := Vector3(rnd.randf_range(-0.18, 0.18), rnd.randf_range(-0.12, 0.12),
			rnd.randf_range(-0.18, 0.18))
		var rad: Vector3 = cl[1]
		rad *= 1.0 + rnd.randf_range(-0.10, 0.10)
		_birch_lowpoly_blob(st, cl[0] + off, rad, cl[2], rnd.randf() * TAU, rnd)
	var m := st.commit()
	_birch_low_meshes[variant] = m
	return m


func _birch_lowpoly_trunk(st: SurfaceTool, rnd: RandomNumberGenerator) -> void:
	var segs := [
		[0.0, 0.215, 0.0, 0.0],
		[2.2, 0.175, 0.02, 0.01],
		[4.4, 0.135, 0.07, -0.02],
		[6.35, 0.095, 0.11, -0.01],
	]
	# 白桦树皮：0-2.2 m 近白 (0.455,0.447,0.432)，往上逐段压到 (0.352,0.342,0.330)。
	# 原 GLB 实测 0-1 m 树皮 (0.434,0.428,0.415)、1-3 m (0.364,0.349,0.331)；
	# 3-6 m 那批 (0.198,0.144,0.105) 是枝条/冠下暗部，不是露出的主干。
	var bark_cols := [
		Color(0.455, 0.447, 0.432),
		Color(0.410, 0.400, 0.386),
		Color(0.352, 0.342, 0.330),
	]
	var sides := 6
	for s in range(segs.size() - 1):
		var y0: float = segs[s][0]
		var r0: float = segs[s][1]
		var x0: float = segs[s][2]
		var z0: float = segs[s][3]
		var y1: float = segs[s + 1][0]
		var r1: float = segs[s + 1][1]
		var x1: float = segs[s + 1][2]
		var z1: float = segs[s + 1][3]
		var axis := Vector3((x0 + x1) * 0.5, (y0 + y1) * 0.5, (z0 + z1) * 0.5)
		for k in sides:
			var a0 := TAU * float(k) / float(sides)
			var a1 := TAU * float(k + 1) / float(sides)
			var p00 := Vector3(x0 + cos(a0) * r0, y0, z0 + sin(a0) * r0)
			var p01 := Vector3(x0 + cos(a1) * r0, y0, z0 + sin(a1) * r0)
			var p11 := Vector3(x1 + cos(a1) * r1, y1, z1 + sin(a1) * r1)
			var p10 := Vector3(x1 + cos(a0) * r1, y1, z1 + sin(a0) * r1)
			_birch_quad(st, p00, p01, p11, p10, axis, bark_cols[mini(s, bark_cols.size() - 1)])
	# 白桦横斑：贴在树干侧面的深色小方片（树 shader 的 bark 判据同样吃掉它们）
	var mark := Color(0.105, 0.090, 0.078)
	for i in range(6):
		var my := rnd.randf_range(0.7, 4.7)
		var ang := rnd.randf() * TAU
		var t := my / 6.35
		var cx := lerpf(0.0, 0.11, t)
		var cz := lerpf(0.0, -0.01, t)
		var rr := lerpf(0.215, 0.095, t)
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var sd := Vector3(-sin(ang), 0.0, cos(ang))
		var w := rnd.randf_range(0.030, 0.075)
		var hh := rnd.randf_range(0.012, 0.028)
		var base := Vector3(cx, my, cz) + dir * (rr + 0.006)
		var q0 := base - sd * w - Vector3(0.0, hh, 0.0)
		var q1 := base + sd * w - Vector3(0.0, hh, 0.0)
		var q2 := base + sd * w + Vector3(0.0, hh, 0.0)
		var q3 := base - sd * w + Vector3(0.0, hh, 0.0)
		_birch_tri(st, q0, q1, q2, dir, mark)
		_birch_tri(st, q0, q2, q3, dir, mark)


## 二十面体细分一次（80 面）的叶团：椭球缩放 + 顶点径向抖动 + 平法线。
func _birch_lowpoly_blob(st: SurfaceTool, center: Vector3, radii: Vector3,
		col: Color, yaw: float, rnd: RandomNumberGenerator) -> void:
	var t := 1.61803398875
	var v: Array = [
		Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0),
		Vector3(0, -1, t), Vector3(0, 1, t), Vector3(0, -1, -t), Vector3(0, 1, -t),
		Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1),
	]
	for i in v.size():
		v[i] = (v[i] as Vector3).normalized()
	var faces: Array = [
		[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11],
		[1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8],
		[3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9],
		[4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1],
	]
	var cache := {}
	var sub: Array = []
	for f in faces:
		var a: int = f[0]
		var b: int = f[1]
		var c: int = f[2]
		var ab := _birch_ico_mid(v, cache, a, b)
		var bc := _birch_ico_mid(v, cache, b, c)
		var ca := _birch_ico_mid(v, cache, c, a)
		sub.append([a, ab, ca])
		sub.append([b, bc, ab])
		sub.append([c, ca, bc])
		sub.append([ab, bc, ca])
	var jit: Array = []
	for i in v.size():
		jit.append(1.0 + rnd.randf_range(-0.16, 0.16))
	var rot := Basis(Vector3.UP, yaw)
	var pts: Array = []
	for i in v.size():
		pts.append(center + rot * ((v[i] as Vector3) * jit[i] * radii))
	for f in sub:
		var pa: Vector3 = pts[f[0]]
		var pb: Vector3 = pts[f[1]]
		var pc: Vector3 = pts[f[2]]
		var n := (pb - pa).cross(pc - pa)
		if n.length_squared() < 1e-12:
			continue
		n = n.normalized()
		if n.dot((pa + pb + pc) / 3.0 - center) < 0.0:
			n = -n
		_birch_tri(st, pa, pb, pc, n, col)


func _birch_ico_mid(v: Array, cache: Dictionary, a: int, b: int) -> int:
	var k := mini(a, b) * 4096 + maxi(a, b)
	if cache.has(k):
		return int(cache[k])
	v.append(((v[a] as Vector3) + (v[b] as Vector3)).normalized())
	var idx := v.size() - 1
	cache[k] = idx
	return idx


func _birch_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3,
		n: Vector3, col: Color) -> void:
	var uv := Vector2(0.5, 0.5)
	st.set_normal(n); st.set_uv(uv); st.set_color(col); st.add_vertex(a)
	st.set_normal(n); st.set_uv(uv); st.set_color(col); st.add_vertex(b)
	st.set_normal(n); st.set_uv(uv); st.set_color(col); st.add_vertex(c)


func _birch_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3,
		center: Vector3, col: Color) -> void:
	var n := (b - a).cross(c - a).normalized()
	if n.dot((a + b + c + d) * 0.25 - center) < 0.0:
		n = -n
	_birch_tri(st, a, b, c, n, col)
	_birch_tri(st, a, c, d, n, col)


# ------------------------------------------------ 原白桦网格修剪（2026-12-05）
#
# 原 GLB 的 GT_Near 实测 6869 tri：其中 2969 张叶卡，每张恰好 2 个三角
# （按顶点位置焊接后独立成块）；剩下 931 tri 是树干/枝条的大块。
# 这里不再替换几何，而是在原网格上「少留叶、放大叶」：
#   * 每张叶卡的 2 个三角按自身中心计数，按落点哈希保留 BIRCH_KEEP；
#   * 保留的叶卡绕自身中心放大 BIRCH_GROW（法线不受均匀缩放影响）；
#   * **所有叶片顶点色统一成叶片均值**（2026-12-05 二次反馈：噪点主因是
#     原资产每张叶卡自带深浅/黄绿差异，放大后读成一块块花斑；统一后树冠
#     读成一个完整块面，树干/枝条的顶点色不动）；
#   * 树干/枝条、UV 原样不动。
# 覆盖率 ≈ 0.64 × 1.32² ≈ 1.12，冠面饱满，但叶子更少更大、轮廓更干净。
var _birch_prune_cache := {}
const BIRCH_KEEP := 0.64
const BIRCH_GROW := 1.32
## 统一叶片色 + 法线朝上后，冠面会比原资产亮一大截（原来大量深色/背光叶卡
## 把均值拉低了）。实测 0.86 时树冠平均亮度 144、地面 128，树冠反而更亮；
## 压到 0.68 让树冠落回「比地面深一档」的既有口径。
const BIRCH_LEAF_LUM := 0.68


func _prune_birch(inst: Node3D, x: float, z: float) -> void:
	var hk: int = abs(hash([int(round(x * 4.0)), int(round(z * 4.0))]))
	var variant := hk % 3
	for c in inst.find_children("*", "MeshInstance3D", true, false):
		var mn := String((c as Node).name)
		if mn != "GT_Near" and mn != "GT_Far":
			continue
		var mi := c as MeshInstance3D
		# 近景：去叶 + 放大；远景：不去叶，只做同样的统一色/朝上法线/双面烘焙，
		# 免得 120 m LOD 切换时树冠从「一块整色」跳回原资产的花斑。
		var m := _birch_pruned_mesh(mi.mesh, variant if mn == "GT_Near" else 0,
				BIRCH_KEEP if mn == "GT_Near" else 1.0,
				BIRCH_GROW if mn == "GT_Near" else 1.0, _birch_unify)
		if m != null:
			if _birch_unify:
				m.set_meta("birch_pruned", true)
			mi.mesh = m


func _birch_pruned_mesh(src: Mesh, variant: int, keep: float, grow: float,
		unify: bool) -> ArrayMesh:
	var key := "%d|%d|%.2f|%.2f|%s" % [src.get_instance_id(), variant, keep, grow,
			"u" if unify else "n"]
	if _birch_prune_cache.has(key):
		return _birch_prune_cache[key] as ArrayMesh
	var am := src as ArrayMesh
	if am == null:
		return null
	var arr := am.surface_get_arrays(0)
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var cols: PackedColorArray = arr[Mesh.ARRAY_COLOR]
	var nrms: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var ntri := idx.size() / 3
	# 位置焊接：叶卡的两个三角共享一条边（索引不共享，但位置相同）
	var wmap := {}
	var wv := PackedInt32Array()
	wv.resize(verts.size())
	for i in verts.size():
		var v := verts[i]
		var k := Vector3i(roundi(v.x * 1000.0), roundi(v.y * 1000.0), roundi(v.z * 1000.0))
		if not wmap.has(k):
			wmap[k] = wmap.size()
		wv[i] = int(wmap[k])
	var parent: Array = range(wmap.size())
	for t in ntri:
		_birch_uf_union(parent, wv[idx[t * 3]], wv[idx[t * 3 + 1]])
		_birch_uf_union(parent, wv[idx[t * 3]], wv[idx[t * 3 + 2]])
	var cards := {}
	for t in ntri:
		var r := _birch_uf_find(parent, wv[idx[t * 3]])
		if not cards.has(r):
			cards[r] = []
		(cards[r] as Array).append(t)
	# 叶片均值色：所有 2-tri 叶卡的顶点色平均。统一后每张叶卡同色，
	# 不再有原资产自带的逐叶深浅/黄绿花斑。
	var leaf_sum := Vector3.ZERO
	var leaf_n := 0
	if unify:
		for r0 in cards:
			var t0s: Array = cards[r0]
			if t0s.size() != 2:
				continue
			for t0 in t0s:
				for k0 in 3:
					var c0 := cols[idx[int(t0) * 3 + k0]]
					leaf_sum += Vector3(c0.r, c0.g, c0.b)
					leaf_n += 1
	var leaf_avg := Color(1, 1, 1)
	if leaf_n > 0:
		leaf_sum /= float(leaf_n)
		leaf_avg = Color(leaf_sum.x, leaf_sum.y, leaf_sum.z) * BIRCH_LEAF_LUM
	# 叶/树皮分两个 surface：叶卡需要 cull_back（正反双烘），树干/枝条必须
	# 保持双面（cull_disabled）——原资产的树干有朝内绕序，单面剔除会把外面
	# 剔掉、只看到内壁，近看就是「上宽下窄的倒锥」透视错误。
	var leaf_idx := PackedInt32Array()
	var bark_idx := PackedInt32Array()
	for r in cards:
		var tris: Array = cards[r]
		var is_leaf := tris.size() == 2
		if is_leaf:
			var cen := Vector3.ZERO
			for t in tris:
				for k in 3:
					cen += verts[idx[int(t) * 3 + k]]
			cen /= 6.0
			var h: int = absi(hash([variant, roundi(cen.x * 100.0), roundi(cen.y * 100.0),
				roundi(cen.z * 100.0)]))
			if float(h % 1000) >= keep * 1000.0:
				continue
			for t in tris:
				for k in 3:
					var vi := idx[int(t) * 3 + k]
					verts[vi] = cen + (verts[vi] - cen) * grow
					if unify:
						cols[vi] = leaf_avg
						# 叶面法线统一朝上：全树同色同光照，树冠读成一个完整色块；
						# 正反两面已各烘一份三角形（见下），cull_back 下没有背面翻转。
						if nrms.size() == verts.size():
							nrms[vi] = Vector3.UP
		for t in tris:
			var a := idx[int(t) * 3]
			var b := idx[int(t) * 3 + 1]
			var c := idx[int(t) * 3 + 2]
			if is_leaf:
				leaf_idx.append(a)
				leaf_idx.append(b)
				leaf_idx.append(c)
				# 叶卡正反各一份：配合 cull_back 后，任何视角看到的都是正面，
				# 法线（朝上）不会被引擎按背面翻转 → 全树同色同光照。
				if unify:
					leaf_idx.append(a)
					leaf_idx.append(c)
					leaf_idx.append(b)
			else:
				bark_idx.append(a)
				bark_idx.append(b)
				bark_idx.append(c)
	var out := ArrayMesh.new()
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_NORMAL] = nrms
	if unify:
		# surface 0 = 叶（cull_back 材质）；surface 1 = 树干/枝条（原双面材质）
		arr[Mesh.ARRAY_INDEX] = leaf_idx
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		arr[Mesh.ARRAY_INDEX] = bark_idx
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	else:
		leaf_idx.append_array(bark_idx)
		arr[Mesh.ARRAY_INDEX] = leaf_idx
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	_birch_prune_cache[key] = out
	return out


func _birch_uf_find(parent: Array, x: int) -> int:
	while int(parent[x]) != x:
		parent[x] = parent[int(parent[x])]
		x = int(parent[x])
	return x


func _birch_uf_union(parent: Array, a: int, b: int) -> void:
	var ra := _birch_uf_find(parent, a)
	var rb := _birch_uf_find(parent, b)
	if ra != rb:
		parent[rb] = ra


# 批量化前置索引：**只在这里** instantiate 一次资源，把每个子网格# mesh + 父链局部变换记下来。之后每次放置都不再实例化整PackedScene
# （原实现每次放置instantiate 一次，MultiMesh 化不该把它变N×子网格次）
func _index_mesh_templates(res: String, packed: PackedScene) -> Array:
	var tmpl: Node3D = packed.instantiate()
	var parts := _collect_meshes(tmpl, Transform3D.IDENTITY, true)
	tmpl.free()
	if parts.is_empty():
		push_error("[world] 批量类别资源里没MeshInstance3Ds：%s" % res)
		return []
	# 低多边形草簇 v2（2026-12-05）：qt_grass 原网格是 12 片叶共用一个根点，
	# 近景读成星形多肉。这里换成程序化草簇（根盘随机分布 / 叶片交叉 / 弧弯），
	# 颜色与风摆仍由现有材质和逐实例色板决定，只换几何。
	if _grass_tuft_v2 and res.begins_with("grass/"):
		var qa := String(QUAD_ALIAS.get(res, ""))
		if qa == "qt_grass" or qa == "qt_grass_dry":
			var tm := _build_tuft_mesh(0 if res.contains("lush") else 1)
			if tm != null:
				parts = [{"mesh": tm, "local": (parts[0] as Dictionary)["local"]}]
	# 花毯按优势树种换 tint：同一份 GLB 的 mesh 资源会被多个 key 共用，
	# 不复制就会最后一种颜色覆盖全部 —— 这里只对 4 个 carpet key 复制 mesh。
	if _carpet_tint_enabled() and CARPET_TINTS.has(res):
		for part in parts:
			(part as Dictionary)["mesh"] = ((part as Dictionary)["mesh"] as Mesh).duplicate()
	# 稳定可读key：资源名 + 子网格序号（resource_path 形如 ...glb::ArrayMesh_xxxxx
	# 名字随机但同一工程内稳定；这里换成自key，日志与排序都更可控
	var i := 0
	for part in parts:
		(part as Dictionary)["key"] = "%s#%d" % [res, i]
		# 模板 mesh 是所有实例共用的同一份资源：在这里修一次顶点色
		# MultiMesh mm_min 退回的逐实例节点就都带上顶点色（否则整批变白模）
		_fix_mesh_vcol(part["mesh"], res)
		# 批量件里的灌木/苔垫不走风材质，COLOR_GRADE 的乘子此前没有落地，
		# 改表也压不暗。这里按资源复制一份 mesh，把色域乘子写进材质基色。
		var bgrade := _res_grade(res)
		if (res.begins_with("shrubs/") or res == "patch/moss") and bgrade != Color(1, 1, 1):
			part["mesh"] = _graded_batch_mesh(part["mesh"], bgrade)
			_fix_mesh_vcol(part["mesh"], res)
		# 批量模板的局部矩阵纵向拉：qt_shrub_conifer 本身矮圆。
		# 2026-12-04 用户口径「黑色锥形灌木也要改，走多边形风格」：原来拉 2.0 倍把
		# 矮圆的叶团拉成一根尖锥（读成黑锥/黑刺），改 1.25 倍 —— 保持块面灌木的
		# 矮胖轮廓，叶团的明暗块面读得出来，不再是一根锥。
		if res.begins_with("shrubs/"):
			var sl: Transform3D = part["local"]
			sl.basis.y *= 1.25
			part["local"] = sl
		if _wind_key(res):
			var tint := Color(1, 1, 1)
			# 2026-12-03 十二轮：参考图的草是暖黄绿，网格顶点色偏冷绿，这里压蓝抬红。
			if String(QUAD_ALIAS.get(res, "")).begins_with("qt_grass"):
				tint = Color(1.10, 1.00, 0.66)
			if _carpet_tint_enabled() and CARPET_TINTS.has(res):
				tint = CARPET_TINTS[res]
			elif res.begins_with("ferns/") or res.begins_with("carpet/"):
				tint = FERN_TINT
			var qalias := String(QUAD_ALIAS.get(res, ""))
			# 2026-12-02 连续草毯砖 qt_lawn：几何是「一整片贴地面」，吃草的色板/法线，
			# 但不摆风、不压根墨、不做叶尖提亮（那些是草簇的冠层语法）。
			var is_lawn := qalias == "qt_lawn"
			var is_grass := qalias.begins_with("qt_grass") or is_lawn
			# 干草资产单独标出来：只有它在秋季才金黄，春夏由 shader 拉回绿。
			var is_dry := qalias == "qt_grass_dry"
			# 2026-12-03 十一轮：草簇是「共根扇形」，任一角度都有一半叶片背对相机。
			# 单面剔除会让草丛比建模时稀一半、相机平移时叶片忽隐忽现 —— 草改双面。
			# 法线已统一朝上（flat_normal=1），背面不会出现反光/黑面问题。
			var _gs_two_sided := is_grass and not is_lawn
			var wm: Material = _make_wind_material(part["mesh"].surface_get_material(0), tint,
				_res_grade(res), _res_hl(res), is_grass, is_dry, _gs_two_sided,
				float(part["mesh"].get_aabb().size.y), is_lawn)
			for _ws in range(part["mesh"].get_surface_count()):
				part["mesh"].surface_set_material(_ws, wm)
		elif _tree_wind_key(res):
			var twm: Material = _make_tree_wind_material(part["mesh"].surface_get_material(0),
				_res_grade(res), (part["mesh"] as Mesh).get_aabb().size.y, _canopy_hue(res),
				_fill_side_for(res), _snow_adapt_for(res), _bark_warm_for(res))
			for _ts in range(part["mesh"].get_surface_count()):
				part["mesh"].surface_set_material(_ts, twm)
		i += 1
	_b_templates[res] = parts
	return parts

func _collect_meshes(node: Node, parent_xf: Transform3D, is_root: bool) -> Array:
	var out: Array = []
	var xf := parent_xf
	if not is_root:
		xf = parent_xf * (node as Node3D).transform
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		out.append({
			"mesh": mi.mesh,
			"local": xf,
		})
	for c in node.get_children():
		out.append_array(_collect_meshes(c, xf, false))
	return out

# 导入器偶发不给带 COLOR_0 的本体材质开顶点色（白模保险）；
# 材质GLB 内共享资源，按实ID 去重，整局只处理一次
var _mat_fixed: Dictionary = {}

# mesh 级：把该 mesh 各面的本体材质开顶点色。材质是 GLB 内共享资源，按实ID 去重# 块面库的 COLOR_0 存的*线*值（Blender FLOAT_COLOR 直出），所以必须显# 关掉 vertex_color_is_srgb，否Godot 会把它当 sRGB 再转一整库发白# 同时统一 cull_mode = CULL_BACK：quad_lib 的绕序已 100% 一致（winding_check
# ok=5096 flip=0 degen=0），关掉双面省一半背面片元
# 低矮植被风摆：把 grass/carpet/ferns 的表面材质换成带顶点位移的 ShaderMaterial。
## 低矮植被风摆材质的缓存。**全场共用一份**——理由与树风摆（下面 _tree_wind_mat）相同：
## 以前每次调用都 new 一个 Shader + ShaderMaterial，一种植被一个子网格就编一次着色器；
## 而且 Shader.new() 在 headless（DummyRenderer）下退出时会被当成泄漏 RID 报错。
## 相位在 vertex 里用 MODEL_MATRIX 的世界坐标算，所以共用一份也能让每丛草摆得不一样。
## 按 tint + 色域乘子缓存的地被材质（carpet 按优势树种换色，不能全场共用一份）
var _wind_mats := {}
## 风摆幅度倍率：WORLD_NO_WIND=1 时置 0，用于 A4 逐像素回归。
## 默认 1.0，画面与之前完全一致；开启后只停风摆、不动色域/光照/描边。
var _wind_mul := 1.0


## 调试：F10 一键关/开风摆。现场 A/B「抖是风造成的还是别的」用——
## 每按一次把所有带 sway_amp 的材质乘 0 / 乘回原值（原值存在材质 meta 里）。
## 注意：F5 存档 / F6 收纳袋 / F7 速写本 / F8 生存手册都已被 UI 占用，别再抢。
func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	if k.keycode != KEY_F10:
		return
	_wind_mul = 0.0 if _wind_mul > 0.0 else 1.0
	print("[wind] F10：风摆 %s（sway_amp ×%.1f）" % ["关" if _wind_mul == 0.0 else "开", _wind_mul])
	var n := _push_wind_all(self)
	print("[wind]   已更新 %d 个材质" % n)


func _push_wind_all(root: Node) -> int:
	var n := 0
	var st: Array[Node] = [root]
	while not st.is_empty():
		var nd: Node = st.pop_back()
		for c in nd.get_children():
			st.append(c)
		var gi := nd as GeometryInstance3D
		if gi == null:
			continue
		var mo := gi.material_override
		if mo is ShaderMaterial:
			n += _push_wind_mat(mo as ShaderMaterial)
		if gi is MeshInstance3D:
			var mi := gi as MeshInstance3D
			for s in mi.get_surface_override_material_count():
				var sm := mi.get_surface_override_material(s)
				if sm is ShaderMaterial:
					n += _push_wind_mat(sm as ShaderMaterial)
			if mi.mesh != null:
				for s in mi.mesh.get_surface_count():
					var mm := mi.mesh.surface_get_material(s)
					if mm is ShaderMaterial:
						n += _push_wind_mat(mm as ShaderMaterial)
		elif gi is MultiMeshInstance3D:
			# 草/蕨/花：材质挂在 MultiMesh 的 mesh surface 上，不在实例上
			var mmm := (gi as MultiMeshInstance3D).multimesh
			if mmm != null and mmm.mesh != null:
				for s in mmm.mesh.get_surface_count():
					var mm2 := mmm.mesh.surface_get_material(s)
					if mm2 is ShaderMaterial:
						n += _push_wind_mat(mm2 as ShaderMaterial)
	return n


func _push_wind_mat(m: ShaderMaterial) -> int:
	if m.shader == null:
		return 0
	var has := false
	for u in m.shader.get_shader_uniform_list():
		if String(u["name"]) == "sway_amp":
			has = true
			break
	if not has:
		return 0
	if not m.has_meta(&"sway_base"):
		var cur := float(m.get_shader_parameter("sway_amp"))
		m.set_meta(&"sway_base", cur)
		if cur <= 0.0:
			return 0
	m.set_shader_parameter("sway_amp", float(m.get_meta(&"sway_base")) * _wind_mul)
	return 1
## 蕨 / 花毯提亮系数：顶点色 × 该值 ≈ (0.04, 0.12, 0.07)，比灌木略亮但不发荧光
## 2026-11-21：1.4 → 1.12，并压掉红色通道，林下蕨不再读成荧光绿团。
const FERN_TINT := Color(1.12, 1.02, 1.06, 1.0)
## 林下花毯颜色跟着当地优势树种走：阔叶→褐叶、樱花→粉瓣、针叶→枯针。
## 资源本身都是 qt_fern，靠 base_tint 拉开观感（每个 key 复制一份 mesh 免得互相覆盖）。
const CARPET_TINTS := {
	"carpet/leaves_broad": Color(1.46, 1.02, 0.78),
	"carpet/petals_cherry": Color(1.62, 1.02, 1.30),
	"carpet/needles_conifer": Color(1.20, 0.98, 0.72),
	"carpet/moss_wet": FERN_TINT,
}

## headless（DummyRenderer）下多份 ShaderMaterial 会在退出时踩 RID，探针也只需要数据；
## 因此只在真实渲染器里做「花毯按树种换 tint」，headless 退回统一的蕨色。
func _carpet_tint_enabled() -> bool:
	return DisplayServer.get_name() != "headless"

func _make_wind_material(src: Material, tint := Color(1, 1, 1),
		grade := Color(1, 1, 1), hl := Vector2.ZERO, is_grass := false,
		is_dry := false, double_sided := false, mesh_h := 0.0,
		is_lawn := false) -> Material:
	var key := "%s|%s|%s%s%s%s%s|h%.3f" % [tint, grade, hl, "|g" if is_grass else "",
			"|d" if is_dry else "", "|2s" if double_sided else "",
			"|l" if is_lawn else "", mesh_h]
	if _wind_mats.has(key):
		return _wind_mats[key]
	# T-009 V-C：植被一律纯色块 —— 微纹理的 fwidth 距离淡出本身就是距离项，直接关掉。
	var noise_on := false
	var sh := Shader.new()
	sh.code = """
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
""".replace("__DETAIL_GLSL__", DETAIL_TEX.glsl_terrain_code() if noise_on else "") \
		.replace("__DETAIL_DECL__", "varying vec3 wpos;\n" + CLOUD_SHADOW_GLSL) \
		.replace("__DETAIL_VERT__", "	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;") \
		.replace("__DETAIL_FRAG__", ("	ALBEDO *= terrain_band(wpos, max(fwidth(wpos.x), max(fwidth(wpos.y), fwidth(wpos.z))));") if noise_on else "")
	var _g := sh.code.replace("ALBEDO = alb;", "ALBEDO = alb * cloud_shadow(wpos);")
	# 云影（2026-12-05）：wpos 与 CLOUD_SHADOW_GLSL 改为**无条件**注入 —— 细节噪声
	# 可以关（noise_on=false），云影不能跟着一起关，否则草/树不受云影影响、
	# 云影边缘在植被和地面的交界处断开。
	sh.code = _g.replace("ALBEDO = bcol;", "ALBEDO = bcol * cloud_shadow(wpos);")
	# 连续草毯砖专用段（2026-12-02 三轮）：只给 qt_lawn 注入，普通草簇/树的
	# 着色器保持原样，不多付一条 varying 的插值成本。
	if is_lawn:
		sh.code = sh.code.replace("__LAWN_DECL__", "varying vec3 v_wpos;")
		sh.code = sh.code.replace("__LAWN_VERT__",
				"	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;")
		sh.code = sh.code.replace("__LAWN_FRAG__", """
	// 去塑料绿：按 sRGB luma 把颜色拉向中性灰 13.5%，色相与明度不动。
	vec3 lsc = lin2srgb(alb);
	lsc = mix(vec3(dot(lsc, vec3(0.299, 0.587, 0.114))), lsc, lawn_desat);
	alb = srgb2lin(lsc);
	// 砖面低频明暗：世界坐标两条低频正弦，7~17 m 尺度；连续跨砖，不按实例原点，
	// 否则每块 2.2 m 砖一个亮度，又读成棋盘。
	vec2 lq = v_wpos.xz;
	float ln = sin(lq.x * 0.37 + lq.y * 0.21 + 0.6) * sin(lq.x * 0.16 - lq.y * 0.29 + 2.3);
	ln += 0.55 * sin(lq.x * 0.83 - lq.y * 0.61 + 1.1);
	alb *= 1.0 + lawn_var * ln;
	// 立叶上半段提亮 12%：砖面（vroot ≤ 0.3）完全不动，只把竖叶从背景里浮起来。
	alb *= 1.0 + 0.12 * smoothstep(0.30, 0.85, vroot);
	// 同向细底纹：18 cm 周期、约 3.6 cm 线宽；亮线/暗底相抵，平均亮度不变。
	float across = dot(lq, vec2(-lawn_dir.y, lawn_dir.x));
	float st = smoothstep(0.78, 0.99, sin(across * 34.907 + 0.6));
	alb *= 1.0 + lawn_stripe * (st - 0.22);""")
	else:
		sh.code = sh.code.replace("__LAWN_DECL__", "")
		sh.code = sh.code.replace("__LAWN_VERT__", "")
		sh.code = sh.code.replace("__LAWN_FRAG__", "")
	# K13 厚叶缝草：三棱截面叶片的绕序在弯曲后可能翻面，双面渲染最稳（叶本来就薄）。
	if double_sided:
		sh.code = sh.code.replace("render_mode cull_back", "render_mode cull_disabled")
	var mat := ShaderMaterial.new()
	mat.shader = sh
	mat.set_shader_parameter("base_tint", tint)
	mat.set_shader_parameter("grade", Vector3(grade.r, grade.g, grade.b))
	mat.set_shader_parameter("dbg_lum", _dbg_grass_lum)
	mat.set_shader_parameter("dbg_sat", _dbg_grass_sat)
	# 草的生产配色档（只有 qt_grass 族吃）：反照率 -12%、饱和度封顶 0.32
	if is_grass:
		mat.set_shader_parameter("grass_lum", _grass_look_lum if _grass_look else 1.0)
		mat.set_shader_parameter("grass_sat", _grass_look_sat if _grass_look else -1.0)
		# 色板档：反照率由逐实例 custom_data 给（地面同族块色 +1 档），亮度系数退场。
		mat.set_shader_parameter("abs_pal", 1.0 if _grass_pal else 0.0)
		mat.set_shader_parameter("pal_ref_mix", _grass_pal_ref_mix)
		if not is_lawn:
			mat.set_shader_parameter("pal_mul", _grass_pal_mul)
		# 季节色 + 逐实例色相（E 项）：新材质也要拿到当前季节，否则后建的区块会停在默认夏天
		mat.set_shader_parameter("grass_hue", 1.0 if _grass_color else 0.0)
		mat.set_shader_parameter("grass_dry", 1.0 if is_dry else 0.0)
		mat.set_shader_parameter("hue_jit", _grass_hue_jitter)
		mat.set_shader_parameter("clump_m", _grass_cluster_m)
		# 法线对齐地面（2026-12-02）：草簇所有叶片只按「地面向上」受光。
		# 连续草毯砖例外：砖面起伏和碎叶必须吃几何法线才看得见，块化着色
		# 也从两档 step 换成软过渡（shade_smooth=1）。
		if is_lawn:
			mat.set_shader_parameter("flat_normal", 0.0)
			mat.set_shader_parameter("pal_mul", 0.86)
			mat.set_shader_parameter("shade_smooth", 1.0)
			# 2026-12-02 三轮：砖面低频明暗 ±~13%，去饱和 13.5%（0.865 保饱和）。
			mat.set_shader_parameter("lawn_var", 0.18)
			mat.set_shader_parameter("lawn_desat", 0.865)
			mat.set_shader_parameter("lawn_norm_up", 0.50)
			mat.set_shader_parameter("lawn_stripe", 0.06)
			# 草毯砖没有逐叶 UV，轮廓线必须关掉。
			mat.set_shader_parameter("blade_ink_px", 0.0)
			mat.set_shader_parameter("lawn_dir", Vector2(cos(LAWN_YAW), sin(LAWN_YAW)))
		else:
			# 2026-12-04 草皮化：细叶是单 quad，双面渲染下背面法线会被引擎翻成朝下，
			# 一半叶片发黑。整片草皮只按「地面向上」受光，层次交给顶点色（根暗尖亮）
			# 与丛级明度抖动；不做叶缘压暗。
			mat.set_shader_parameter("flat_normal", 1.0)
			mat.set_shader_parameter("blade_edge", 0.0)
			mat.set_shader_parameter("blade_ink_px", _grass_ink_px)
			mat.set_shader_parameter("blade_ink_str", _grass_ink_str)
			mat.set_shader_parameter("ink_cap", _grass_ink_cap)
			# 草叶细节层（2026-12-05）：逐叶明度 / 中脉 / 叶缘。草毯砖不挂（有自己那套）。
			mat.set_shader_parameter("blade_rand", _grass_blade_rand)
			mat.set_shader_parameter("blade_hue", _grass_blade_hue)
			mat.set_shader_parameter("blade_base", _grass_blade_base)
			mat.set_shader_parameter("blade_midrib", _grass_blade_midrib)
			mat.set_shader_parameter("blade_soft_edge", _grass_blade_soft_edge)
			mat.set_shader_parameter("lawn_norm_up", 0.0)
		mat.set_shader_parameter("season_f", season_f)
		# 草根墨化（草与地面的接缝）：只挂草族；其它地被保持 0 = no-op。
		# 连续草毯砖不压根墨：砖面本身就是地面，压一道黑边会读成拼缝。
		mat.set_shader_parameter("root_ink", 0.0 if is_lawn else _grass_root_ink)
		mat.set_shader_parameter("root_h", _grass_root_h)
		mat.set_shader_parameter("root_hard", _grass_root_hard)
		mat.set_shader_parameter("root_mul", _grass_root_mul)
		mat.set_shader_parameter("root_ground", _grass_root_ground)
		# 冠层梯度：叶尖提亮 + 丛级明度抖动（法线统一后由它给层次）。
		# 草毯砖没有「叶尖」：提亮只会把整块砖浮成亮斑，关掉；只留 3 m 丛级明度。
		# 2026-12-05：草簇重新开叶尖提亮（12%）——现在要的是叶片层次，不是纯色剪影。
		mat.set_shader_parameter("tip_lift", 0.0 if is_lawn else _grass_tip_lift)
		mat.set_shader_parameter("clump_lum", _grass_clump_lum)
		# 冠层归一化高度 = 该资产 AABB 高度（0.26 m 草毯 / 0.52 m 高草 / 0.39 m 枯草）
		mat.set_shader_parameter("canopy_h", mesh_h if mesh_h > 0.01 else 0.5)
		_grass_mats.append(mat)
	mat.set_shader_parameter("hl_knee", hl.x if hl.y > 0.0 else 0.55)
	mat.set_shader_parameter("hl_press", hl.y)
	mat.set_shader_parameter("sway_amp", 0.0 if is_lawn else 0.032 * _wind_mul)
	_wind_mats[key] = mat
	return mat

const WIND_KINDS := ["grass/", "carpet/", "ferns/"]
const TREE_WIND_KINDS := ["trees/"]

## 树的风摆材质。**全场共用一份**——以前每次调用都 new 一个 Shader + ShaderMaterial，
## 一棵树有多个子网格就编好几次着色器，一个 60 m 区块两百多棵树 → 散布阶段 0.5~1.2 s
## 几乎全耗在着色器编译上（实测：改共享后单块从 1108 ms 降到 ~180 ms）。
## 相位在 vertex 里用 MODEL_MATRIX 的世界坐标算，所以共用一份也能让每棵树摆得不一样。
var _tree_wind_shader: Shader = null
## 按色域乘子 + 模型高度缓存的树材质（2026-11-08）：
## 仍是「每种乘子一份」而不是每棵树一份；crown_h 只有 10 个树模型的取值，
## 且 Shader 源码只编一次（_tree_wind_shader），不会回到每次 new Shader 的老路。
var _tree_wind_mats := {}
# 叶背透光昼夜系数（2026-11-20）：0=夜里只留底值，1=白天满强度。
# 每帧由 _update_contact_shadow_light() 按太阳高度算，变化超阈值才推给所有树材质。
var _veg_fill_day := 1.0
## 岩石暖底材质表：昼夜系数要逐帧推（只在超阈值时写，避免每帧刷 uniform）
var _rock_mats: Array = []

## 风摆着色器源码：全局只编一次。材质按 (grade, crown_h) 缓存但仍共用这一份 Shader，
## 否则每个树模型 × 每个色域都会重复编译（散布阶段单块 +数百 ms）。
func _tree_wind_shader_res() -> Shader:
	if _tree_wind_shader != null:
		return _tree_wind_shader
	# 树冠同样走世界坐标双层噪声：低频色斑按 6.3/2.4 m 铺，跨树连成片，
	# 高频颗粒近看有叶面质地；远处由 fwidth 淡出。
	# T-009 V-C：植被一律纯色块 —— 微纹理的 fwidth 距离淡出本身就是距离项，直接关掉。
	var noise_on := false
	var sh := Shader.new()
	sh.code = """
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
""".replace("__DETAIL_GLSL__", DETAIL_TEX.glsl_terrain_code() if noise_on else "") \
		.replace("__DETAIL_DECL__", "varying vec3 wpos;\n" + CLOUD_SHADOW_GLSL) \
		.replace("__DETAIL_VERT__", "	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;") \
		.replace("__DETAIL_FRAG__", ("	ALBEDO *= terrain_band(wpos, max(fwidth(wpos.x), max(fwidth(wpos.y), fwidth(wpos.z))));") if noise_on else "")
	_tree_wind_shader = sh
	return sh


## 白桦修剪专用：同一份树 shader，只把 render_mode 换成 cull_back。
## 为什么需要它（2026-12-05 用户反馈「单叶明暗不统一」）：
##   原资产叶卡是单面几何 + cull_disabled 实现双面；双面材质里背面会被引擎
##   翻转法线，于是「叶卡朝相机哪一面」直接决定它吃直射光还是只剩环境光，
##   同一棵树出现一张亮一张暗的花斑。修剪版把每张叶卡正反各烘一份三角形
##   （见 _birch_pruned_mesh），配合 cull_back 后每个可见面都是正面、
##   法线统一朝上，整棵树冠吃同一份光照。
var _tree_wind_shader_back: Shader = null


func _tree_wind_shader_back_res() -> Shader:
	if _tree_wind_shader_back != null:
		return _tree_wind_shader_back
	var base := _tree_wind_shader_res()
	var sh := Shader.new()
	sh.code = base.code.replace("cull_disabled", "cull_back")
	_tree_wind_shader_back = sh
	return sh

## 树冠包围盒下界（归一化树高），按 10 个树模型实测（2026-11-14，GLB 顶点水平半径剖面）。
## 取值 = 自下而上第一次达到全局最大水平半径的高度层（冠的「最宽层」）：
## 冠的下半部在 45° 俯视里被外层自身遮住，实际可见的冠面从最宽层才开始；
## 窗口取 [最宽层, 树顶] 时，可见冠面正好铺满 hc 0→1，三档在 3 m 才都读得出来。
## 若取冠起点，可见冠面只落在中/高两段（阔叶实测 hc 仅 0.37~1.0 → 整冠只剩两色）。
## 键 = 模型 Mesh AABB 高度（保留两位，与 _make_tree_wind_material 的 crown_h 同值）。
const TREE_CROWN_Y0 := {
	4.75: 0.29,   # snag 枯木
	7.45: 0.38,   # snowpine
	8.31: 0.83,   # palm（只有顶部叶冠）
	9.05: 0.67,   # birch
	9.27: 0.24,   # conifer（2026-11-20 重做：叶层自 1.2 m 起，最宽层在 2.2 m）
	9.51: 0.46,   # broad（2026-11-20 重做：叶团冠底自 4.4 m 起）
	16.25: 0.46,  # giant
}

func _crown_y0_for(crown_h: float) -> float:
	var k := snappedf(crown_h, 0.01)
	return float(TREE_CROWN_Y0.get(k, 0.45))


## 树冠色相分化表（2026-11-18 美观指导 2）：键 = 散布资源键（trees/xxx），
## 值 = 线性空间乘子，只作用于叶片像素（树 shader 的 canopy_hue uniform）。
## 目的：描边去掉后，远处树种只能靠轮廓 + 色相辨认——
##   针叶族（conifer/snowpine）压红偏蓝绿；桦树提黄；阔叶 oak 偏暖绿；
##   verdant 偏青、amethyst 偏蓝紫（高台晶树）；cherry/blossom 加粉；
##   glowmoon 偏月光蓝。未列出的键 = 不动。
const TREE_CANOPY_HUE := {
	# 2026-11-20 第四轮（配色）：针叶从 (0.98,1.02,0.96) 收到 (0.88,1.03,1.08)。
	# 这是唯一一个「连补光一起染色」的旋钮（EMISSION 里也乘 canopy_hue），
	# 所以它比改反照率管用得多：反照率 +4° 色相在画面上读不出来，这里能读出 ~8°。
	# 目标是把针叶拉到草地色相（H97~99）以下，和阔叶（H86）分列两侧。
	"trees/conifer": Color(0.88, 1.03, 1.08),
	"trees/snowpine": Color(0.82, 1.03, 1.05),
	"trees/birch": Color(1.10, 1.03, 0.74),
	"trees/oak": Color(1.06, 1.00, 0.84),
	"trees/verdant": Color(0.92, 1.06, 0.94),
	"trees/amethyst": Color(0.95, 0.90, 1.12),
	"trees/cherry": Color(1.10, 0.96, 1.06),
	"trees/blossom": Color(1.10, 0.96, 1.06),
	"trees/palm": Color(0.94, 1.05, 0.96),
	"trees/glowmoon": Color(0.82, 1.00, 1.14),
}


## 叶背透光的「竖直面保底」（2026-11-20）：键 = 散布资源键，值 = 0~0.35 的加法项。
## 为什么按树种分：针叶树是锥裙，从侧面看几乎全是 dn≈0 的竖直叶面，背光时
## 只剩 environment × 9% 反照率 → 渲染成近黑（实测 V0.22、色相还被蓝环境光拉成 H150）。
## 阔叶的叶片朝向分散，靠 dn 曲线就够，不需要保底（保底过大会把明暗对比吃平）。
const TREE_FILL_SIDE := {
	"trees/conifer": 0.26,
	"trees/snowpine": 0.18,
	# 阔叶（2026-11-20 第三轮）：叶团加密之后，叶团迎光面与背光面之间出现了
	# 一整片 dn≈0 的「侧壁」。这些面只吃蓝环境光，暗部实测 H134~140、V0.24，
	# 又回到「青绿」。给 0.14 的保底把暗部色相拉回 H100 附近，明暗对比还在
	# （0.26 那种量级才会把对比吃平）。
	"trees/oak": 0.14,
	"trees/broad": 0.14,
	# 白桦 v2（2026-11-21）：叶卡改成大量小叶，侧向叶片比例高；0.05 的保底会让
	# 背光叶片读成墨片。抬到阔叶同档 0.14，保留明暗对比，同时让叶片背面有底色。
	"trees/birch": 0.14,
}

func _fill_side_for(res: String) -> float:
	return float(TREE_FILL_SIDE.get(String(res), 0.05))


## 只有雪原专用的 trees/snowpine 走雪色适应；其余树种（含高山 conifer）保持原配色。
func _snow_adapt_for(res: String) -> float:
	return 1.0 if String(res) == "trees/snowpine" else 0.0


## 树种剪影分化表（2026-11-18 美观指导 2）：
##   mul = 整体缩放乘子（含碰撞/间距基准），xz = 水平 × 垂直的非均匀比（xz_mul）。
##   针叶/桦树 xz < 1 读作「瘦高」，阔叶 xz > 1 读作「宽冠」；不改 GLB 几何。
const TREE_SHAPE := {
	"birch": {"mul": 1.02, "xz": 0.86},
	"conifer": {"mul": 1.08, "xz": 0.92},
	"snowpine": {"mul": 1.06, "xz": 0.92},
	"oak": {"mul": 0.96, "xz": 1.10},
	"verdant": {"mul": 0.96, "xz": 1.08},
	"amethyst": {"mul": 1.02, "xz": 1.00},
	"cherry": {"mul": 0.62, "xz": 1.04},
	"blossom": {"mul": 0.62, "xz": 1.04},
	"palm": {"mul": 0.95, "xz": 1.04},
	"glowmoon": {"mul": 1.04, "xz": 1.02},
}


func _canopy_hue(res: String) -> Color:
	return TREE_CANOPY_HUE.get(String(res), Color(1, 1, 1)) as Color

## crown_h = 该树模型在模型空间的总高（Mesh AABB size.y）。
## 用来把树冠 3 档钉在「相对树高」上：同一棵树的档位边界只在固定世界高度，
## 不随 LOD/面朝向/距离变化（V① 的逐字节恒等就靠这个）。
## 群落模型色偏（2026-11-21）：树/灌/蕨不再全图共用一套季节色。
## 只做轻乘子（0.9~1.06），保留原资产色相与明度；雪原压暖提蓝，沙原提暖，
## 林下压一点红提绿，旱原往枯黄偏。地面已经是按群落分色，模型跟地面同向即可。
func _biome_model_tint(biome: String) -> Color:
	match biome:
		"desert":
			# 沙漠枯木/仙人掌/灌件：压蓝、提暖，避免枯木在沙原里读成海军蓝。
			return Color(1.25, 1.18, 0.74)
		"mine":
			# 矿区裸岩/矿石：压一点绿、抬暖灰，避免岩体偏冷蓝。
			return Color(1.06, 1.01, 0.88)
		"snow":
			return Color(1.04, 1.07, 1.12)
		"forest":
			return Color(0.94, 1.00, 0.95)
		"lake":
			return Color(0.94, 1.01, 0.98)
		"highland":
			return Color(1.02, 1.00, 0.92)
		_:
			return Color(1.0, 1.0, 1.0)


func _make_tree_wind_material(src: Material, grade := Color(1, 1, 1),
		crown_h := 9.0, hue := Color(1, 1, 1), fill_side := 0.05,
		snow_adapt := 0.0, bark_warm := BARK_WARM,
		shade_lo := 0.80, shade_mid := 0.90, back_only := false) -> Material:
	var key := "%s|%.2f|%s|%.2f|%.2f|%s|%.2f|%.2f|%s" % [grade, crown_h, hue, fill_side,
			snow_adapt, bark_warm, shade_lo, shade_mid, "b" if back_only else "f"]
	if _tree_wind_mats.has(key):
		return _tree_wind_mats[key]
	var mat := ShaderMaterial.new()
	mat.shader = _tree_wind_shader_back_res() if back_only else _tree_wind_shader_res()
	mat.set_shader_parameter("grade", Vector3(grade.r, grade.g, grade.b))
	mat.set_shader_parameter("canopy_hue", Vector3(hue.r, hue.g, hue.b))
	mat.set_shader_parameter("snow_adapt", snow_adapt)
	mat.set_shader_parameter("bark_warm", Vector3(bark_warm.r, bark_warm.g, bark_warm.b))
	mat.set_shader_parameter("canopy_lum", _canopy_lum)
	mat.set_shader_parameter("fill_day", _veg_fill_day)
	mat.set_shader_parameter("fill_side", fill_side)
	mat.set_shader_parameter("snow_h0", 88.0)
	mat.set_shader_parameter("snow_h1", 106.0)
	mat.set_shader_parameter("crown_h", crown_h)
	# 树冠包围盒下界（归一化）：档位窗口只覆盖树冠，不是整树。
	mat.set_shader_parameter("crown_y0", _crown_y0_for(crown_h))
	mat.set_shader_parameter("crown_y1", 1.0)
	# 三档乘子显式下发：不依赖 uniform 默认值（默认值在部分驱动上不落到材质）。
	# 低模白桦的三档平色已经烘在顶点色里，这里传 1/1 关掉二次分档。
	mat.set_shader_parameter("shade_c_lo", shade_lo)
	mat.set_shader_parameter("shade_c_mid", shade_mid)
	mat.set_shader_parameter("sway_amp", 0.055 * _wind_mul)
	mat.set_meta("tree_wind", true)
	_tree_wind_mats[key] = mat
	return mat

func _tree_wind_key(res: String) -> bool:
	for k in TREE_WIND_KINDS:
		if String(res).begins_with(k):
			return true
	return false

func _wind_key(res: String) -> bool:
	for k in WIND_KINDS:
		if String(res).begins_with(k):
			return true
	return false

# ================================================================ 统一色域（2026-11-08）
#
# 实机暴露的色域割裂：草叶荧光绿（S 0.58 + BACKLIGHT×2.1）、水岸岩石柠檬黄
# （S 0.34 再乘 albedo 1.20，被 filmic 压进高亮黄段）、岸带深棕泥（V 0.17~0.29）、
# 树冠却只有 S 0.20~0.38。
# 做法：**逐件**在材质层乘一个线性色偏，把该件顶点色整体拉到目标 HSV 均值——
# 只压饱和度，色相与明度保留各件现值，所以不是「整体一压」。
# 乘子 = srgb_to_linear(目标色) / 该件顶点色线性均值，由 tools_scratch/_color_grade.py
# 从 GLB 审计算出后写死在这里（生成期不再扫 mesh）。
#
# 为什么不改顶点色：MeshDataTool 重建 surface 会丢掉多 primitive 的第 2 个
# surface（实测 rock 族 surface_count 1→ mesh_get_surface(1) 越界），
# 而「资产几何与三角面」是硬线，所以只走材质乘算，mesh 一个字节都不动。
#
# 目标：该件现有 H / V，S 压到族上限
#   植被 0.40（干草与枯苇 0.42，暖土点缀）/ 岩石 0.22（去柠檬黄）/ 土与枯木 0.42
#   功能色（浆果、菌群、浆果道具）0.48~0.55，仍超 0.45，报告里单列
# 明度不在这里改：地面暗档已在 GROUND_PALETTES[D] 里抬到 V≥0.20。
const COLOR_GRADE := {
	"qt_tree_conifer": Color(1.05, 1.00, 1.03),
	# 枯木：旧版抬蓝 (1.00,1.09,1.25) 是给雪线冷调用的，但同一材质也铺到沙原，
	# 结果沙漠里立着一棵海军蓝枯树。改成中性暖灰，雪线靠环境光自然偏冷。
	"qt_tree_snag": Color(1.18, 1.14, 1.02),
	# 2026-12-03 十二轮：回到参考图的暖黄绿。原来 (1.46,1.00,2.97) 是「抬蓝」的
	# 旧校准，把草压成冷灰绿；现在顶点色直出，改成暖偏。
	"qt_grass": Color(1.10, 1.02, 0.62),
	"qt_grass_tall": Color(1.10, 1.02, 0.62),
	# 蕨类：2026-11-21 二次实拍，近景蕨仍偏荧光绿；再压一档，拉成林下暗橄榄。
	"qt_fern": Color(0.62, 0.70, 0.58),
	"qt_fern_tall": Color(0.62, 0.70, 0.58),
	"qt_grass_dry": Color(1.12, 1.05, 0.66),
	# 2026-11-21 近景复核：矮灌仍偏荧光绿，远看像绿丘；压 G、抬 R 拉回橄榄。
	# 2026-12-04 用户口径「黑色锥形灌木也要改，走多边形风格」：原 (0.95,0.82,0.62)
	# 压在 C_LEAF_D 上实测近黑（V≈0.15），戳在 V0.51 的地面上割裂感最强。
	# 提到深绿一档（V≈0.26），仍是画面里最暗的植被，但读得出是"深绿灌木"不是黑块。
	# （试过 1.42/1.36/1.12 —— 实测变成荧光黄绿，压回这一档。）
	"qt_shrub_conifer": Color(1.12, 1.06, 0.88),
	"qt_reeds_dry": Color(1.00, 1.04, 1.23),
	"qt_lily_pad": Color(1.15, 1.00, 1.08),
	"qt_rock_a": Color(0.76, 0.76, 0.76),
	"qt_rock_b": Color(0.77, 0.77, 0.77),
	"qt_rock_c": Color(0.75, 0.75, 0.75),
	# 2026-11-21 石族 v2 新增两件：与 a/b/c 同灰阶，靠几何而不是色偏区分
	"qt_rock_d": Color(0.76, 0.76, 0.76),
	"qt_rock_e": Color(0.77, 0.77, 0.77),
	# 矿石：铁矿保留暖锈；煤矿原来是 (0.58,0.60,0.64) 的冷灰，实拍在暖色矿渣里
	# 读成海军蓝帽子。2026-12-06 改成中性偏暖（玻璃原的黑曜石结核复用同一件，
	# 中性灰对它没有副作用）。
	"qt_iron_ore": Color(1.02, 0.96, 0.90),
	"qt_coal_ore": Color(0.60, 0.59, 0.60),
	"qt_cliff_slab": Color(0.78, 0.78, 0.78),
	"qt_scree_pile": Color(0.70, 0.71, 0.72),
	# 残雪片：顶点色本身是 .48~.75 的蓝灰，铺在雪面上会读成一块块深蓝补丁。
	# 提亮到接近雪面，保留低模硬边作为“雪堆轮廓”，不再抢视线。
	"qt_snow_patch": Color(1.55, 1.58, 1.60),
	"qt_patch_dirt": Color(1.00, 1.08, 1.23),
	"qt_harvest_berry_full": Color(1.00, 1.07, 1.14),
	"qt_item_berry": Color(1.00, 1.70, 2.10),
	# 仙人掌（2026-11-20）：暗面被天空蓝环境光压成藏青，只压蓝通道、略提红黄，
	# 让背光面仍是"橄榄绿"而不是"海军蓝"（与石头 ROCK_WARM 同一手法，但按件配）。
	"qt_cactus": Color(0.98, 0.96, 0.64),
	# 6 群落配色校正（2026-11-21）：低矮灌丛和苔垫是"荧光绿团块"的两大来源。
	# 灌丛顶点色是 (0.11,0.27,0.09) 这类高绿线性值，春天 season_tint 再抬 10% G，
	# 在旱原/雪线边缘读成"绿苔石"；这里只压 G、略降整体，保留叶片的橄榄色相。
	# 苔垫同理：4.4×3.8 m 的整块绿片在棕褐林地上是一个硬边绿圆，压成灰橄榄后才像苔。
	"qt_shrub": Color(0.90, 0.60, 0.50),
	# 2026-11-21 复拍：批量色域只覆盖 MultiMesh，单实例苔垫仍是亮绿；
	# 统一在 _fix_mesh_vcol 里关顶点色、平涂暗橄榄，这里不再叠乘。
	"qt_patch_moss": Color(1.00, 1.00, 1.00),
}

## 2026-11-08 冷阴影补偿：环境光切到天空青以后，灰反照率表面（树干/岩石背光面）
## 被整体染冷、R/B 掉到 1 以下。这里只给**树皮与岩石**的基色加暖，不动环境光
## （环境光是全局的，一动阴影色温就退回暖褐）。
## 树皮判据用顶点色 + 顶点法线：白色树皮（桦）r≈g≈b，只按 r>g 判会整根漏掉；
## 树叶 g 远大于 r、叶板法线朝上（|ny|≈1），两条都排除。
const BARK_WARM := Color(1.35, 1.00, 0.60)
const ROCK_WARM := Color(1.18, 1.00, 0.87)
## 白桦例外（2026-11-21）：全局 1.35/1.00/0.60 会把奶油白树干刷成金黄。
## 桦树皮是中性白，单独给一份几乎中性的暖补偿；叶子仍走 canopy_hue 的黄绿分化。
const TREE_BARK_WARM := {
	"trees/birch": Color(1.18, 1.10, 0.92),
}

func _bark_warm_for(res: String) -> Color:
	if TREE_BARK_WARM.has(res):
		return TREE_BARK_WARM[res]
	return BARK_WARM

## 岩石底色配比（石族配色专项）。三笔原来是写死在 _make_rock_noise_material 里的：
##   mass      0.83  —— 乘在顶点色×基色上，压低整体反照率
##   add_floor 0.090 —— 中性底，补回被 mass 压掉的明度（同时把红/蓝比从 2.2 稀释到 1.44）
##   glow      (0)   —— 暖底自发光，救背光面被蓝环境光染蓝
## 提成常量是为了能在探针里逐行并排比（改前/改后同帧对照）。
const ROCK_MASS := 0.83
const ROCK_ADD := Color(0.090, 0.090, 0.090)
## 暖底自发光：A/B 实测值。五份并排里它是唯一能把「背光面海军蓝」消掉的旋钮——
## 改反照率只会让石头变成陶土（受光面 S 从 0.24 冲到 0.52），压明度又会让它更蓝。
## 蓝通道只留 0.004：这本来是用来对抗蓝环境光的，给多了等于把冷色还回去。
## 强度实测三档：1× 背光仍带蓝，2× 蓝消失且明暗分界还在，3.5× 整块石头塌成一片浅泥
## （形态全被抹平）。取 2× = 0.032/0.020/0.004。
const ROCK_GLOW := Color(0.050, 0.034, 0.010)

## 资源键 → 该文件的色域乘子（未列出的件 = 已达标，乘子 1）。
func _res_grade(res: String) -> Color:
	return COLOR_GRADE.get(String(QUAD_ALIAS.get(res, res)), Color(1, 1, 1))

# 高光端压缩表（2026-11-09 色度审计第一批）
# 值 = (膝点 sRGB 明度, 肩部压缩量)。press=0 / 不在此表 = 完全不动。
# 为什么按资源键而不是按文件：qt_fern 同时被 ferns/* 与 carpet/* 共用，
# 只压「长在地上的蕨」而不牵连林下花毯，必须按资源键分开。
# 为什么在材质端做而不是改 GLB：与 COLOR_GRADE 同一条路线——顶点色是硬线资产，
# 重导 GLB 会连带改动几何与三角面；材质端乘算可逐键回退，风险最低。
const HL_PRESS := {
	# 干草（草地群系 V 151 / p90 239 → 目标 ≤140）。膝点 0.43 只咬到 V>110 的亮部，
	# p10 那丛阴影里的干草（V≈80）完全在膝点下。
	"grass/dry": Vector2(0.43, 0.75),
	"grass/high": Vector2(0.43, 0.75),   # 与 grass/dry 同一 GLB，必须同步，否则同种草两种亮度
	# 蕨（林内群系 V 157 → 目标 ~135，p90 217 同步下压）。膝点更低是因为蕨叶本身
	# 中位就高，只压纯白端压不动均值。
	"ferns/fern": Vector2(0.35, 0.90),
	"ferns/fern_tall": Vector2(0.35, 0.90),
}

# 按「网格来源」兜底的压亮表（2026-11-09 收尾）：
# 花毯 carpet/* 与蕨共用同一份 qt_fern 网格，只是 tint 不同；模板创建时 mesh 会被
# duplicate() 换色，resource_path 随之清空，探针按资源路径归类就会把它丢进 other
# （实测水岸那一簇占屏 4.65%、V 157 / S 0.78 就是这么漏掉的）。
# 所以除了资源键直查，再按别名解析出的 GLB 文件名查一次——以后再加 tint 变体，
# 只要别名还指向 qt_fern 就自动继承，不需要逐键补登记。
const HL_PRESS_FILE := {
	"qt_fern": Vector2(0.35, 0.90),
}

func _res_hl(res: String) -> Vector2:
	var k := String(res)
	if HL_PRESS.has(k):
		return HL_PRESS[k]
	return HL_PRESS_FILE.get(String(QUAD_ALIAS.get(k, "")), Vector2.ZERO)

## 雪下枯草（grass/high）的专用平涂材质。
## 这个键只出现在雪原一行；但它的共享网格被批量模板换成草 shader（abs_pal=1），
## 逐实例 node 路径又没有 INSTANCE_CUSTOM，ALBEDO 会直接落到 0 → 雪面上一根根黑签。
## 这里用 material_override 绕开共享网格，给一把冷灰稻草色，保留几何剪影。
var _snow_grass_mat: StandardMaterial3D = null
func _snow_grass_material() -> StandardMaterial3D:
	if _snow_grass_mat == null:
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(0.60, 0.55, 0.43)
		m.vertex_color_use_as_albedo = false
		m.roughness = 1.0
		m.metallic = 0.0
		m.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
		_snow_grass_mat = m
	return _snow_grass_mat


func _fix_mesh_vcol(mesh: Mesh, res := "") -> void:
	if _b_no_vcolfix or mesh == null:
		return
	for s in range(mesh.get_surface_count()):
		var m: Material = mesh.surface_get_material(s)
		if m is StandardMaterial3D and not _mat_fixed.has(m.get_instance_id()):
			var sm := m as StandardMaterial3D
			sm.vertex_color_use_as_albedo = true
			sm.vertex_color_is_srgb = false
			sm.roughness = 1.0
			sm.metallic = 0.0
			sm.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
			if sm.cull_mode == BaseMaterial3D.CULL_DISABLED:
				sm.cull_mode = BaseMaterial3D.CULL_BACK
			# 苔垫（2026-11-21 复拍）：单实例路径没套批量色域，顶点色仍是亮绿；
			# 关顶点色、给平涂暗橄榄，让苔垫退成地面上的湿斑而不是绿圆盘。
			if res == "patch/moss":
				sm.vertex_color_use_as_albedo = false
				sm.albedo_color = Color(0.22, 0.24, 0.12)
				_mat_fixed[m.get_instance_id()] = true
				continue
			# 芦苇（2026-11-21 实拍）：干苇的顶点色是「亮秆 + 近黑叶」两档，
			# 放大后像黄黑警示条纹。这里直接关顶点色、给一把暖橄榄，
			# 只保留几何剪影，远看是苇丛而不是斑马杆。
			if res.begins_with("water/reeds"):
				sm.vertex_color_use_as_albedo = false
				sm.albedo_color = Color(0.32, 0.29, 0.16)
				_mat_fixed[m.get_instance_id()] = true
				continue
			# 枯木（2026-11-21 实拍）：qt_tree_snag 的顶点色在沙原里被读成海军蓝，
			# 只调 COLOR_GRADE 的蓝通道压不住（顶点色本身蓝）。和芦苇同法：
			# 关顶点色、平涂暖灰褐，只保留枝干剪影；雪原靠环境光自然偏冷。
			if res == "deadwood/snag":
				sm.vertex_color_use_as_albedo = false
				sm.albedo_color = Color(0.40, 0.36, 0.28)
				_mat_fixed[m.get_instance_id()] = true
				continue
			# 雪下枯草（grass/high）：同一个 qt_grass_dry 在旱原要保留秸秆色，
			# 但在雪面上顶点色里的深棕根段会读成一根根黑签。只在雪原这一键上
			# 关顶点色、平涂冷灰稻草色，保住“从雪里露头”的剪影，不再抢视线。
			if res == "grass/high":
				sm.vertex_color_use_as_albedo = false
				sm.albedo_color = Color(0.56, 0.51, 0.39)
				_mat_fixed[m.get_instance_id()] = true
				continue
			# 岩石走「解析噪声」材质（2026-11-08 第二步）：不采样任何贴图，
			# 直接在世界坐标上算两层噪声，密度只跟米有关、不受实例缩放影响。
			# 残雪(rocks/snow_patch)保持原样——它是覆盖层，长斑会读成脏雪。
			if res.begins_with("rocks/") and res != "rocks/snow_patch":
				var base_col := sm.albedo_color * _res_grade(res)
				mesh.surface_set_material(s, _make_rock_noise_material(base_col))
				_mat_fixed[m.get_instance_id()] = true
				continue
			# 残雪片：顶点色是深蓝灰，叠在雪面上会读成一块块蓝补丁（2026-11-21 实拍）。
			# 这里不用顶点色，直接给接近雪面的中性色，只保留几何硬边当“雪堆轮廓”。
			if res == "rocks/snow_patch":
				sm.vertex_color_use_as_albedo = false
				sm.albedo_color = Color(0.93, 0.94, 0.95)
				_mat_fixed[m.get_instance_id()] = true
				continue
			# 其余族：微纹理按资源族挂上，三平面投影，不依赖 UV/切线，只做反照率乘算
			# （--no-detail-tex 是诊断开关：用来拍「有/无做旧纹理」对照图）
			# 仙人掌例外（2026-11-20）：做旧叶斑在 2 m 高的柱面上会读成迷彩石柱，
			# 而仙人掌的识别度全靠七道棱 + 剪影——纹理只会把棱沟糊平。
			if res.begins_with("desert/"):
				sm.albedo_color = sm.albedo_color * _res_grade(res)
				_mat_fixed[m.get_instance_id()] = true
				continue
			if res != "" and not _no_detail_tex:
				var spec := _detail_spec(res)
				DETAIL_TEX.apply_to(sm, spec[0], spec[1])
			# 石 / 枯木原来那笔 1.20 / 1.22 提亮（A6）已经并进统一色域乘子：
			# 这里只乘该件的色域乘子，未列入的件乘 1，等于保持原样。
			sm.albedo_color = sm.albedo_color * _res_grade(res)
			_mat_fixed[m.get_instance_id()] = true

## 批量件（灌木/苔垫）的色域乘子：复制 mesh 后逐 surface 复制材质，
## 用 albedo_color 乘算顶点色，避免改到同一 GLB 被其它资源键共享的材质。
func _graded_batch_mesh(mesh: Mesh, grade: Color) -> Mesh:
	var out: Mesh = mesh.duplicate()
	for s in range(out.get_surface_count()):
		var m: Material = out.surface_get_material(s)
		if m is StandardMaterial3D:
			var sm := (m as StandardMaterial3D).duplicate() as StandardMaterial3D
			sm.albedo_color = Color(sm.albedo_color.r * grade.r,
				sm.albedo_color.g * grade.g, sm.albedo_color.b * grade.b,
				sm.albedo_color.a)
			out.surface_set_material(s, sm)
	return out

## 岩石专用材质：世界坐标解析噪声（低频色斑 + 高频颗粒），零贴图、零 UV。
## 为什么不用 StandardMaterial3D 的世界三平面：世界坐标在 ~2000 m 处，
## uv 数值达到 1e3，导数估 LOD 失准，实测整块石头会被采成顶层 mip 的平涂。
## 这里改走纯解析噪声，精度只跟「米」有关，且同一块石头不会随实例缩放变粗变细。
func _make_rock_noise_material(base: Color) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode cull_back, diffuse_lambert;
uniform vec3 base_color = vec3(1.0);
uniform vec3 season_tint = vec3(1.0);
// 岩石暖补偿：只乘顶点色×基色，不碰 add_floor 的中性底，避免整块发脏
uniform vec3 rock_warm = vec3(1.0);
// 底色压深系数与「中性底」：这两笔原来写死成 0.83 / 0.090，现改成 uniform，
// 好让探针在同一次渲染里并排比较几种配比（改完再回填默认值）。
uniform float mass = 0.83;
uniform vec3 add_floor = vec3(0.090);
// 暖底自发光：常量项，用来救「背光面被蓝环境光染成海军蓝」，默认 0 = 不改行为
uniform vec3 warm_floor = vec3(0.0);
// 昼夜系数：由 _update_contact_shadow_light() 每帧推进，夜里的暖底要压下去，
// 否则石头会在暗场里自己发亮（与树冠叶背补光同一套口径）
uniform float day = 1.0;
uniform float snow_amt = 0.0;
uniform vec3 snow_color : source_color = vec3(0.86, 0.89, 0.93);
// 雪线以上露岩去暖：同一块棕色石头在雪地里会读成橙红尖塔，和雪面完全打架。
// 只按世界高度去饱和（不按群落下命令），草甸/高山仍保留暖岩。
uniform float gray_h = 86.0;
uniform float gray_amt = 0.65;
// 区域配色（2026-11-21）：岩石不能全图一套棕。这里直接采地面同一张语义场，
// 按群落给乘子：沙岩偏暖浅、旱原偏枯黄、林下偏冷苔绿、雪原偏冷中性。
// 纹理 rect 与地面共用（origin + 1/size），只在语义场开启时生效。
uniform sampler2D zone_sem_tex : filter_linear, repeat_disable;
uniform sampler2D zone_dry_tex : filter_nearest, repeat_disable;
uniform sampler2D zone_snow_tex : filter_nearest, repeat_disable;
uniform vec4 zone_sem_rect = vec4(0.0);
uniform float zone_sem_on = 0.0;
uniform float zone_dry_on = 0.0;
uniform float zone_snow_on = 0.0;
// 高度雪线：雪原块内低处岩石也该有雪盖，所以取「高度」与「雪掩膜」的大值。
uniform float snow_h0 = 82.0;
uniform float snow_h1 = 104.0;
// 云影（2026-12-05 用户批准方案第 1 条）：40~80 m 波长的柔和暗斑缓慢漂移。
// 地面与植被**共用同一套参数和同一个函数**，所以云影跨物体连续 —— 树、草、
// 地面一起亮一起暗，而不是各自随机。乘在 albedo 上（不是 light()）：视觉等价，
// 且不用改光照函数，所有材质都能直接共用。
uniform float cloud_shadow_str = 0.26;
const float CLOUD_WAVELEN = 58.0;
float cloud_shadow(vec3 wp) {
	if (cloud_shadow_str < 0.001) { return 1.0; }
	// 2026-12-08 缺陷 3：云影不再随时间漂移（原 `+ TIME * vec2(0.011, 0.006)`）。
	// 静止相机下这层 0.66 m/s 的慢斑块会被读成「地面纹理自己在流动/呼吸」。
	// 图案保留、时间项钉死，静止画面逐帧逐像素稳定。
	vec2 p = wp.xz / CLOUD_WAVELEN;
	// 域扭曲让边缘不规则；两层 sin 叠加（主 58 m + 次 27 m），不用噪声纹理。
	vec2 q = p + 0.35 * vec2(sin(p.y * 2.3 + 1.7), sin(p.x * 1.9 - 0.6));
	float n = sin(q.x * 2.1 + 0.4) * cos(q.y * 1.7 - 1.1);
	n += 0.55 * sin(q.x * 4.3 - q.y * 3.1 + 2.2);
	n = n * 0.5 + 0.5;
	return 1.0 - cloud_shadow_str * smoothstep(0.30, 0.78, n);
}
varying vec3 wpos;
varying vec3 wnorm;
%s
void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnorm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}
void fragment() {
	float fp = max(fwidth(wpos.x), max(fwidth(wpos.y), fwidth(wpos.z)));
	// 岩石尺度：低频 0.55 m / 0.22 m 色斑，高频 0.07 m 颗粒
	// （岩石本体只有 1~3 m，用地面那套 6 m 波长会整块石头落进同一个色斑里）
	// 岩石比地面暗（线性反照率 ~0.17，地面 ~0.30），同一相对幅度上屏只有一半；
	// 这里单独放大到 0.58/0.34，实测 V 峰峰 ~0.06（地面 1 档预算的 6 成），
	// 既有可辨的斑驳，又不会把石头读成脏。
	float n = terrain_band_f(wpos, fp, 1.80, 4.50, 14.0, 0.580, 0.340);
	// 原来 DetailTex 的两层在这里取均值还原成常量底色（不属于噪声幅度）：
	//   乘算层均值 0.83（=1 - 0.10×2.0×0.85）
	//   ADD 层等价值 0.090（按改前/改后岩石区域均值反解，中性色，不加色偏）
	// 少了这两笔，岩石会从旧版的浅暖灰退回饱和棕；多给会把石头洗成白灰。
	vec3 c = (COLOR.rgb * base_color * season_tint * rock_warm * mass + add_floor) * n;
	// 全局去橙：GLB 岩石顶点色偏陶土，直接乘暖色乘子只会更橙。先收 50 percent 饱和，
	// 再做雪线以上的强去色，石头才会先读成"石"。
	float lum0 = dot(c, vec3(0.333));
	c = mix(c, vec3(lum0), 0.50);
	// 雪线以上：去饱和到中性灰，避免棕色岩柱在雪面上变成橙色地标。
	float hg = smoothstep(gray_h - 6.0, gray_h + 4.0, wpos.y);
	c = mix(c, vec3(dot(c, vec3(0.333))), hg * gray_amt);
	// 区域色（2026-11-21）：同一块石头在沙原、旱原、林下、雪线应该读成四种石色。
	// 语义场按世界坐标采样，和地面同源；未开语义场时整段退化为中性。
	vec3 rt = vec3(1.0);
	float zsnow = 0.0;
	float zdry = 0.0;
	if (zone_sem_on > 0.5) {
		vec2 zuv = clamp((wpos.xz - zone_sem_rect.xy) * zone_sem_rect.zw,
				vec2(0.002), vec2(0.998));
		vec4 zs = texture(zone_sem_tex, zuv);
		zdry = zone_dry_on > 0.5 ? texture(zone_dry_tex, zuv).r : 0.0;
		zsnow = zone_snow_on > 0.5 ? texture(zone_snow_tex, zuv).r : 0.0;
		if (zdry > 0.55) {
			rt = vec3(1.10, 1.03, 0.88);       // 沙原：先中性再微暖，不能把棕岩加成红陶
		} else if (zdry > 0.12) {
			rt = vec3(1.03, 1.00, 0.88);       // 旱原：枯草黄砂岩
		} else if (zsnow > 0.5 || wpos.y > snow_h1) {
			rt = vec3(1.0, 1.0, 1.0);         // 雪原：中性，雪盖自己带蓝白
		} else if (zs.g > 0.60 || zs.a > 0.50) {
			rt = vec3(0.88, 0.95, 0.90);       // 林下/湿地：冷苔绿岩
		} else if (wpos.y > 48.0) {
			rt = vec3(1.02, 1.00, 0.95);       // 高山裸岩：微暖
		}
	}
	c *= rt;
	// 沙原岩体抬到砂岩色：底色是深棕，单靠乘子只会更红更黑。
	// 只抬沙原核心，旱原边缘不铺，避免把枯草黄地面上的石头洗成沙色。
	float zdry_body = smoothstep(0.55, 0.95, zdry);
	c = mix(c, vec3(0.52, 0.45, 0.31), zdry_body * 0.65);
	// 雪原岩体不能是纯黑剪影：雪面很亮，黑石头会读成“烧焦的柱子”。
	// 先给雪原/雪线岩体一个冷灰底（只抬暗部，不压亮部），再叠雪盖。
	// 2026-12-06 取证：原底色 (0.72,0.69,0.64) 偏暖，叠上暖填充后雪线上的崖壁板
	// 在雪面里读成两条 V≈0.45 的暖褐带（山脊两侧）。改成冷灰，与雪面同族。
	float snow_body = max(zsnow, smoothstep(snow_h0, snow_h1, wpos.y));
	c = mix(c, vec3(0.66, 0.70, 0.76), snow_body * 0.90);
	// 雪盖（2026-11-21）：原来只看季节 snow_amt，春天雪线以上全是裸棕石。
	// 改为「季节雪 ∪ 高度雪 ∪ 雪原掩膜」，上表面按世界噪声破边，侧面不挂雪。
	float hsn = smoothstep(snow_h0, snow_h1, wpos.y);
	float snow_now = max(snow_amt, max(hsn, zsnow));
	float sn_n = 0.62 + 0.38 * tn_vnoise(wpos.xz * 2.6 + vec2(19.0, 7.0));
	float up = clamp(wnorm.y, 0.0, 1.0);
	// 2026-11-21 第十轮：阈值从 0.26 抬到 0.50。旧阈值把 30° 侧坡也刷白，
	// 平顶岩台/低楔只剩底部一条深色，雪盖一罩就读成白圆包；抬阈值后只挂
	// 平顶和近水平面，侧面保留岩色，石头的棱角和接地面才能看见。
	// 2026-12-06：雪线上的崖壁板侧面全露岩，在雪面里连成两条深色带。
	// 阈值放回 0.30~0.88：侧坡挂一半雪，棱角仍靠法线明暗读出来。
	c = mix(c, snow_color,
			clamp(smoothstep(0.30, 0.88, up) * snow_now * sn_n, 0.0, 0.88));
	ALBEDO = clamp(c, vec3(0.012), vec3(0.90));
	// 暖底：岩石背光面只剩「蓝环境光 × 反照率」，中性反照率会被染成海军蓝。
	// 补一笔暖常量把它拉回灰，与树皮那笔同一个思路（代价是不吃光照、明暗差变小）。
	// 雪原背光面只剩蓝环境光，会给抬灰后的岩体重新染回海军蓝。
	// 只在雪原/雪线给一笔中性暖填充，把暗部拉回石灰灰，不碰沙漠旱原。
	EMISSION = (warm_floor + vec3(0.10, 0.105, 0.11) * snow_body) * day;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}
""" % DETAIL_TEX.glsl_terrain_code()
	var mat := ShaderMaterial.new()
	mat.shader = sh
	mat.set_shader_parameter("base_color", Vector3(base.r, base.g, base.b))
	mat.set_shader_parameter("rock_warm", Vector3(ROCK_WARM.r, ROCK_WARM.g, ROCK_WARM.b))
	mat.set_shader_parameter("mass", ROCK_MASS)
	mat.set_shader_parameter("add_floor",
			Vector3(ROCK_ADD.r, ROCK_ADD.g, ROCK_ADD.b))
	mat.set_shader_parameter("warm_floor",
			Vector3(ROCK_GLOW.r, ROCK_GLOW.g, ROCK_GLOW.b))
	mat.set_meta("terrain_noise_rock", true)
	# 登记进昼夜系数推送名单（见 _update_contact_shadow_light）。
	# 每个 GLB 只会建一次材质（_mat_fixed 已按 mesh 实例去重），所以这张表约 5~6 条。
	if not _rock_mats.has(mat):
		_rock_mats.append(mat)
	# 新材质一般是资产载入期创建，语义场此时可能还没烘；先按当前状态推一次，
	# 烘完/开图后 _apply_ground_zone 会再刷一遍。
	_push_rock_zone_tex(mat)
	return mat

## 资源键 → [纹理族, uv 尺度]。族决定噪声形态（木纹/石斑/叶斑/土粒），
## 尺度是「每米重复几次」：小件（物资）尺度大、大件（树）尺度小，颗粒尺寸才一致。
func _detail_spec(res: String) -> Array:
	if res.begins_with("trees/"):
		return ["wood", 2.2]
	if res.begins_with("rocks/"):
		# 岩石本体已改走 _make_rock_noise_material（解析噪声）；
		# 这条只剩残雪等未接管件在用，保持原来的物体空间尺度。
		return ["stone", 1.3]
	if res.begins_with("shrubs/"):
		return ["leaf", 1.8]
	# 仙人掌（2026-11-20）：必须归到叶斑族。默认是 ["stone",1.3]，
	# 实测会把整根仙人掌染成迷彩石柱（截图 cx，一眼不像植物）。
	if res.begins_with("desert/"):
		return ["leaf", 1.15]
	if res.begins_with("harvest/"):
		return ["leaf", 1.2]
	if res.begins_with("grass/fungus_"):
		# 菌类：叶斑族而不是默认 soil，尺度小一点让菌盖近看有颗粒
		return ["leaf", 1.2]
	if res.begins_with("grass/"):
		# 草地本体走风摆 shader（纹理由 shader 内噪声提供），这里给个一致兜底
		return ["leaf", 1.8]
	if res.begins_with("water/"):
		return ["leaf", 1.4]
	if res.begins_with("deadwood/"):
		return ["wood", 1.4]
	if res.begins_with("houses/"):
		return ["wood", 1.6]
	if res.begins_with("patch/"):
		if res.begins_with("patch/gravel"):
			return ["stone", 1.6]
		if res.begins_with("patch/moss"):
			return ["leaf", 1.8]
		return ["soil", 1.8]
	if res.begins_with("props/"):
		if res == "props/campfire" or res == "props/grill":
			return ["stone", 1.2]
		return ["wood", 1.6]
	if res.begins_with("items/"):
		var nm := res.get_slice("/", 1)
		if nm == "wood" or nm == "rope" or nm == "axe" or nm == "torch" or nm == "bread":
			return ["wood", 2.2]
		if nm == "flint" or nm == "ore" or nm == "gem":
			return ["stone", 1.6]
		if nm == "berries" or nm == "mushroom" or nm == "fiber":
			return ["leaf", 1.8]
		if nm == "clay" or nm == "pumpkin" or nm == "carrot":
			return ["soil", 1.8]
		return ["soil", 1.8]
	return ["stone", 1.3]

func _fix_vcol_materials(n: Node, res := "") -> void:
	if _b_no_vcolfix:
		return
	if n is MeshInstance3D:
		_fix_mesh_vcol((n as MeshInstance3D).mesh, res)
	for c in n.get_children():
		_fix_vcol_materials(c, res)

# 地表材质：零贴图收尾# 旧实现是全工程最后一处贴图（NoiseTexture2D 256² 作颗粒驱动源）。块面规范要# 「零贴图 / UV / 零切线」，且地形本来就是顶点色 + ArrayMesh（_ground_color()
# 已输Color），噪声项只贡献 ±0.16 的明度抖—直接用顶点色更干净
func _make_ground_material() -> Material:
	# 全场共用一份地形材质：季节只写一次 uniform 就影响所有区块，
	# 也不会每建一块就多泄漏一个 ShaderMaterial。
	if _ground_mat != null:
		return _ground_mat
	# ★ 地形逐像素细节（2026-11-02；2026-11-09 频率分工重划）
	# 为什么必须走 shader：逐顶点色在顶点之间是**线性插值**的，1 m 网格最多表达 2 m 波长，
	# 更高频率全被插值抹平（实测加 1.5 m 噪声后全图平均差只有 0.95/255，肉眼为零）。
	# 为什么不用 NoiseTexture2D：它**异步**生成，首帧采样到全黑，画面只会整体压暗而没有细节。
	# 现在两层值噪声按世界坐标算，不依赖任何资源、无首帧问题。
	#
	# 分工（2026-11-09 落地，硬边界）：
	#   4 m 以上的色块分布 —— **顶点色**（world_gen 的 _ground_color 斑驳块，20/9/4.5 m 三层）；
	#   2.4 m 以下的细节   —— **shader 噪声**（2.38 m 色斑 + 1.75 m 起伏 + 0.45 m 颗粒；
	#                          后两层按「波长 × 0.15~0.22」的像素足迹淡出，见 fragment 内注释）。
	# 原来还有一层 6.25 m（scale_lo=0.16 / noise_lo）。它在近距俯视机位被放大成
	# 「大片边缘发软、边界成角的多边形色块」——就是用户截图里的马赛克。
	# 2026-11-09 直接整层删除（不是降权、不是调参），4 m 以上的起伏改由顶点色承担；
	# 顶点色那侧受 1 m 顶点间距的奈奎斯特限制，波长不得低于 4 m，否则会锁成网格纹。
	var sh := Shader.new()
	var p2s0 := Time.get_ticks_usec()
	sh.code = """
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
"""
	_p2("E4a Shader.new + 3700 行内联代码赋值", p2s0)
	var p2s1 := Time.get_ticks_usec()
	var gm := ShaderMaterial.new()
	gm.shader = sh
	_p2("E4b ShaderMaterial 绑定 shader", p2s1)
	gm.set_shader_parameter("season_f", season_f)
	gm.set_shader_parameter("ground_lum", _ground_lum)
	gm.set_shader_parameter("ground_sat", _ground_sat)
	# 吸附的 GP[] 常量与色板 F 同步；换到其它色板时自动关闭，避免吸到错的 11 色。
	gm.set_shader_parameter("palette_snap",
			clampf(_palette_snap, 0.0, 1.0) if _palette_idx == 5 else 0.0)
	gm.set_shader_parameter("pattern_on", 1.0 if _pattern_on != 0 else 0.0)
	# 地表分层：纹理权重 LUT（4 个语义族）来自 cover_rules.gd，逐像素查表。
	gm.set_shader_parameter("cover_tex_on", 1.0 if _cover_tex else 0.0)
	gm.set_shader_parameter("cover_tex_lut", COVER_RULES.zone_texture_lut())
	gm.set_shader_parameter("dbg_tex_fade", float(_dbg_tex_fade))
	gm.set_shader_parameter("ground_layers", 1.0 if _ground_layers else 0.0)
	gm.set_shader_parameter("layer_bits", float(_ground_layer_bits))
	gm.set_shader_parameter("layer_gain", _ground_gain)
	gm.set_shader_parameter("spawn_xz", SPAWN_XZ)
	# 沙漠盆心美术（2026-12-06）：开关与幅度都从 GDScript 下发，回退只需改参数。
	gm.set_shader_parameter("desert_art_on", 1.0 if _desert_art else 0.0)
	gm.set_shader_parameter("desert_ripple_on", 1.0 if _desert_ripple else 0.0)
	gm.set_shader_parameter("desert_band_on", 1.0 if _desert_band else 0.0)
	gm.set_shader_parameter("desert_base_mul", _desert_base)
	gm.set_shader_parameter("desert_lee_amt", _desert_lee)
	gm.set_shader_parameter("desert_wind", DESERT_WIND)
	gm.set_shader_parameter("desert_matte_on", 1.0 if _desert_matte else 0.0)
	gm.set_shader_parameter("desert_hue_amt", DESERT_HUE_AMT)
	gm.set_shader_parameter("desert_hue", _desert_hue)
	gm.set_shader_parameter("desert_grain_fine", DESERT_GRAIN_FINE)
	gm.set_shader_parameter("desert_grain_coarse", DESERT_GRAIN_COARSE)
	# 岸线四带（方向 2）：全局水位 + 开关（--shore=0 回退到纯色板）。
	gm.set_shader_parameter("water_y", WATER_Y)
	gm.set_shader_parameter("cold_center", _cold_site)
	gm.set_shader_parameter("cold_snow_r", 22.0 if _cold_cut_on else 0.0)
	gm.set_shader_parameter("cold_pool_r", COLD_RIM_BASE_R if _cold_cut_on else 0.0)
	gm.set_shader_parameter("cold_wet_w", COLD_SHORE_W)
	gm.set_shader_parameter("glass_center", _glass_site)
	gm.set_shader_parameter("glass_r", GLASS_R if _glass_cut_on else 0.0)
	# 玻璃壳 9 节点半径查表（第 10 个是闭合回第 0 个），片元侧不再逐像素算 sin。
	var gnode := PackedFloat32Array()
	for gi in 10:
		gnode.append(_glass_node_r(float(gi)))
	gm.set_shader_parameter("glass_node_r", gnode)
	# 画质档：--glass-detail=0 关裂纹；--glass-lod=1 只留主碎块层，=2 只留断层。
	var glass_hi := 1.0
	var glass_lod := 0.0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--glass-detail="):
			glass_hi = 0.0 if a.substr(15).to_int() == 0 else 1.0
		elif a.begins_with("--glass-lod="):
			glass_lod = float(a.substr(12).to_int())
	gm.set_shader_parameter("glass_detail", glass_hi)
	gm.set_shader_parameter("glass_lod", glass_lod)
	gm.set_shader_parameter("shore_on", float(_shore_band))
	# 诊断：--no-ground-noise 只关噪声（保留顶点色与光照），用来分层定位地面拼接格。
	if _no_ground_noise:
		gm.set_shader_parameter("tint_amp", 0.0)
		gm.set_shader_parameter("detail_mul", 0.0)
	# 地面细节贴图（2026-11-09）：生产默认走 mode 2（贴图 + 撤两层细噪声），
	# --ground-detail=0 可整体回退旧行为。
	# 2026-11-22 生存配色：换成纯灰度、无缝的多尺度颗粒图（草屑/碎石），
	# 原 ground_detail_512 是蓝橙斑块，乘在草地上会读成「脏色地毯」，
	# 且 8 m 平铺后蓝橙斑比草色还抢眼。新图只做明度，不做色相。
	var p2s2 := Time.get_ticks_usec()
	var dt := load("res://assets/tex/ground_detail_grain_512.png") as Texture2D
	if dt != null:
		gm.set_shader_parameter("detail_tex", dt)
	var fd := load("res://assets/tex/ground_flat_decor_v7_1024.png") as Texture2D
	if fd != null:
		gm.set_shader_parameter("flat_decor_tex", fd)
	gm.set_shader_parameter("flat_decor_on", 0.0)
	gm.set_shader_parameter("flat_decor_tile", 5.0)
	# 语义场占位图：未绑定的 sampler 在部分驱动上会让整张材质编译失败。
	# 只在实验档 zone_sem=1 时才会被 _apply_ground_zone 换成真正烘焙的 256² 图。
	if _ground_pat_tex == null:
		_ground_pat_tex = load("res://assets/tex/ground_pat_1024.png") as Texture2D
	if _ground_pat_tex != null:
		gm.set_shader_parameter("ground_pat_tex", _ground_pat_tex)
	if _ground_flat_tex == null:
		_ground_flat_tex = load("res://assets/tex/ground_flat_1024.png") as Texture2D
	if _ground_flat_tex != null:
		gm.set_shader_parameter("flat_ground_tex", _ground_flat_tex)
	_p2("E4c 5 张地面贴图 load", p2s2)
	var p2s3 := Time.get_ticks_usec()
	# 矿区岩地（2026-11-23）：把两处矿区的中心/半径/矿种送进地面 shader，
	# 在平涂贴图与所有色板替换之后强制盖成裸岩。最多 2 处（铁矿、煤矿各一）。
	var ma := Vector4(0.0, 0.0, -1.0, 0.0)
	var mb := Vector4(0.0, 0.0, -1.0, 0.0)
	if _mine_zones.size() > 0:
		var m0: Dictionary = _mine_zones[0]
		var p0: Vector2 = m0["p"]
		ma = Vector4(p0.x, p0.y, float(m0["r"]),
			1.0 if String(m0["kind"]) == "iron" else 2.0)
	if _mine_zones.size() > 1:
		var m1: Dictionary = _mine_zones[1]
		var p1: Vector2 = m1["p"]
		mb = Vector4(p1.x, p1.y, float(m1["r"]),
			1.0 if String(m1["kind"]) == "iron" else 2.0)
	gm.set_shader_parameter("mine_a", ma)
	gm.set_shader_parameter("mine_b", mb)
	gm.set_shader_parameter("mine_n", _mine_zones.size())
	var p2s4 := Time.get_ticks_usec()
	_push_mine_ground_uniforms(gm)
	_p2("E4d1 矿区 uniform", p2s4)
	var p2s5 := Time.get_ticks_usec()
	var ph := Image.create(1, 1, false, Image.FORMAT_RGBA8)
	ph.fill(Color(0.5, 0.35, 0.1, 0.0))
	_p2("E4d2 Image 1×1 建图", p2s5)
	var p2s6 := Time.get_ticks_usec()
	var ph_tex := ImageTexture.create_from_image(ph)
	_p2("E4d3 ImageTexture.create_from_image", p2s6)
	var p2s7 := Time.get_ticks_usec()
	gm.set_shader_parameter("zone_sem_tex", ph_tex)
	_p2("E4d4 绑 zone_sem_tex", p2s7)
	# 验收开关（默认 stage=6 全开）：按项打开地面新层，生成逐项对比图。
	gm.set_shader_parameter("dirt_decal_on", 1.0 if _terrain_stage >= 2 else 0.0)
	# 低多边形方向：土斑只留极淡的色相提示（0.80 → 0.20），地面读成干净的大色块，
	# 不是一块块边缘发碎的泥斑。回退：--clean-ground=0。
	gm.set_shader_parameter("dirt_decal_amt", 0.80 if not _clean_ground else 0.20)
	gm.set_shader_parameter("mudflat_on", 1.0 if _terrain_stage >= 3 else 0.0)
	# 低多边形方向：水线附近的湿泥层压淡（0.90 → 0.40），只留岸边一圈暗色提示，
	# 不再把低地草地读成大片褐色泥滩。
	gm.set_shader_parameter("mudflat_amt", 0.90 if not _clean_ground else 0.40)
	gm.set_shader_parameter("trail_on", 1.0 if _terrain_stage >= 5 else 0.0)
	gm.set_shader_parameter("trail_amt", 0.90 if not _clean_ground else 0.28)
	gm.set_shader_parameter("strata_on", 1.0 if _terrain_stage >= 6 else 0.0)
	_ground_mat = gm
	_p2("E4d 其余 uniform + 1×1 占位图 + 赋值", p2s3)
	_apply_trail_uniforms(gm)
	_apply_ground_paint()
	_apply_ground_detail()
	_apply_ground_quant()
	_apply_ground_zone()
	return gm


## 一键切换地面细节贴图三档（0 旧行为 / 1 贴图+噪声 / 2 贴图+撤细噪声）。
func set_ground_detail_mode(m: int) -> void:
	_ground_detail_mode = clampi(m, 0, 2)
	_apply_ground_detail()


## 法线细节档位已从 shader 摘除（detail_nrm* 三件套均无接收方）。空壳仅为兼容旧调用。
func set_ground_normal(on: bool) -> void:
	pass


## 手绘颗粒档位已收敛为单一生产档（6 = y3 细点密 混合档）；
## 传 0 只用于「块内零调制」的平色调试，其它值一律按 6 处理。
func set_ground_paint(tier: int) -> void:
	_ground_paint = 0 if tier <= 0 else 6
	_apply_ground_paint()
	_apply_ground_detail()


## 反照率色阶量化档位（0 关 / 4 / 6 / 8 档明度）。只改 uniform，不重建材质、不重烘区块，
## 同一冻结帧内可切档 A/B。
func set_ground_quant(n: int) -> void:
	_ground_quant = 0 if n <= 0 else clampi(n, 2, 16)
	_apply_ground_quant()


func set_ground_quant_range(lo: float, hi: float) -> void:
	_quant_lo = clampf(lo, 0.0, 0.98)
	_quant_hi = clampf(hi, _quant_lo + 0.01, 1.0)
	_apply_ground_quant()


func _apply_ground_quant() -> void:
	if _ground_mat == null:
		return
	_ground_mat.set_shader_parameter("albedo_quant", float(_ground_quant))
	_ground_mat.set_shader_parameter("quant_range", Vector2(_quant_lo, _quant_hi))
	_ground_mat.set_shader_parameter("albedo_debug", 1.0 if _albedo_debug else 0.0)


## 反照率直视（只用于量反照率明度分布，默认关）。
func set_albedo_debug(on: bool) -> void:
	_albedo_debug = on
	_apply_ground_quant()


## T-004 调试位掩码（默认 0 = 生产）：1=sfa 2=sbf 4=gcf 8=farw，置位 = 该因子不衰减。
func set_dbg_tex_fade(n: int) -> void:
	_dbg_tex_fade = clampi(n, 0, 15)
	if _ground_mat != null:
		_ground_mat.set_shader_parameter("dbg_tex_fade", float(_dbg_tex_fade))


## Toon 平涂（2026-11-12 风格化实验，生产默认 0）：0 = 现状（田块），1 = Toon 平涂。
func set_ground_style(v: int) -> void:
	_ground_style = clampi(v, 0, 1)
	_apply_ground_zone()


func set_ground_style_bands(v: float) -> void:
	_ground_style_bands = clampf(v, 2.0, 8.0)
	_apply_ground_zone()


## 档宽与档位原点（sRGB 明度）：档格从 l0 起按 step 等距铺开，一档 ≈ step 的亮度差。
func set_ground_style_step(v: float) -> void:
	_ground_style_step = clampf(v, 0.005, 0.20)
	_apply_ground_zone()


func set_ground_style_l0(v: float) -> void:
	_ground_style_l0 = clampf(v, 0.0, 0.90)
	_apply_ground_zone()


func set_ground_style_wob(v: float) -> void:
	_ground_style_wob = clampf(v, 0.0, 2.0)
	_apply_ground_zone()


func set_ground_style_mix(v: float) -> void:
	_ground_style_mix = clampf(v, 0.0, 1.0)
	_apply_ground_zone()


## 近景手绘颗粒强度（gstyle=1 时才有意义）：0 = 档内纯色，1 = 满额。
func set_ground_style_tex(v: float) -> void:
	_ground_style_tex = clampf(v, 0.0, 2.0)
	_apply_ground_zone()


## 近景三层总开关（2026-11-13 T-007）：0 = 生产默认（A/B/C 不执行），
## 1 = 三层原样执行（画面回到改动前，逐像素一致）。只作回退演示，不许当生产值。
func set_ground_legacy(v: int) -> void:
	_ground_legacy = 1 if v != 0 else 0
	_apply_ground_zone()


## Toon 平涂配色（gstyle=1 时才有意义）：0 = 关（亮度缩放原样），
## 1 = 绿调强化分族色调，2 = 温和绿移分族色调（系数见 GSTYLE_TINT_A/B）。
func set_ground_style_pal(v: int) -> void:
	_ground_style_pal = clampi(v, 0, 2)
	_apply_ground_zone()


## 场景装饰强度（gstyle=1 时才有意义）：0 = 关，1 = 满额，2 = 过密上限。
func set_ground_style_deco(v: float) -> void:
	_ground_style_deco = clampf(v, 0.0, 2.0)
	_apply_ground_zone()


## 远景纯档色（0 = 保留原色相，会读成迷彩斑；1 = 收进单色系只留档阶，默认）。
func set_ground_style_far(v: int) -> void:
	_ground_style_far = clampi(v, 0, 1)
	_apply_ground_zone()


## 角色色板（0 = 关，角色回到纯白 V0.90；1 = 默认，乘 CHAR_ALBEDO_TINT）。
## 只影响之后挂上的角色模型（玩家），已在场的实例需重新 attach。
func set_char_pal(v: int) -> void:
	_char_pal = clampi(v, 0, 1)


## 中远景皱褶强度（0 = 关，默认；0.2~0.4 是验收区间）。同帧可切，不重建地形。
## 全场地形（近景区块 + 远景环 + 整图）都由 _make_ground_material() 返回**同一个**
## ShaderMaterial 实例（material_override），不存在每块副本，所以只写这一份即可。
## 2026-11-13 复核：--selftest 里统计同一 shader 的材质实例 distinct=1（ground_mi=1/copies=0）。
func set_ground_mfar(v: float) -> void:
	_ground_mfar = clampf(v, 0.0, 1.0)
	_ground_mat.set_shader_parameter("mfar_mul", _ground_mfar)


## 2026-11-13 删除 _sync_ground_mats()：它原本假设「远景地面区块各自持有材质副本」，
## 但当前所有地形网格（近景区块 / 远景环 / 整图）都走 _make_ground_material() 的缓存，
## 拿到的是同一个 ShaderMaterial 实例（--selftest 实测 distinct=1、copies=0）。
## 那份逐节点扫描是纯开销，且会掩盖真正的问题源；保留这条注释避免以后重复加回来。


## 角色反壳（0 = 关，只剩世界 pass；1 = 默认 2.2 px）。同帧可切，不重建模型。
func set_char_outline(on: bool) -> void:
	_char_outline = 1 if on else 0
	if _player_outline != null and is_instance_valid(_player_outline) \
			and _player_outline.has_method("set_enabled"):
		_player_outline.call("set_enabled", on)
	# 新素体（cartoon_survivor）自带反壳，没有外部 CharOutline，
	# 开关直接转给 PlayerModel；否则 --char-outline 之后运行时切换会是空操作。
	var pm := get_node_or_null("Player/PlayerModel")
	if pm != null and pm.has_method("set_outline_enabled"):
		pm.call("set_outline_enabled", on)


## 分区纯色（0 关 / 1 开）。只改 uniform，同一冻结帧内可切档 A/B。
func set_ground_zone(on: bool) -> void:
	_ground_zone = 1 if on else 0
	_apply_ground_zone()


func set_ground_zone_ink(on: bool) -> void:
	_zone_ink = 1 if on else 0
	_apply_ground_zone()


func set_ground_zone_cell(m: float) -> void:
	_zone_cell = clampf(m, 1.5, 24.0)
	_apply_ground_zone()


func set_ground_zone_id_debug(level: int) -> void:
	_zone_id_debug = clampi(level, 0, 6)
	_apply_ground_zone()


# ---- 光栅网点 + 叠层纹理：档位已废弃（shader 侧的 ht_* uniform 与采样代码早已摘除） ----
## 保留名字与签名只为既有探针不报错；调用不产生任何着色后果。
func set_ground_halftone(on: bool) -> void:
	pass


# ---- K6/K7 项：直角递归拼块 + 坐标揉弯（全部默认关） ----
func set_ground_zone_rect(on: bool) -> void:
	_zone_rect_on = 1 if on else 0
	_apply_ground_zone()


func set_ground_zone_rect_params(cell_m: float, split2: float) -> void:
	_zone_rect_cell = clampf(cell_m, 2.0, 24.0)
	_zone_rect_split2 = clampf(split2, 0.0, 1.0)
	_apply_ground_zone()


# 揉弯幅度（米）。0 = 纯直线块界；0.10~0.20 是「手绘」区间。
func set_ground_zone_rect_warp(warp_m: float) -> void:
	_zone_rect_warp = clampf(warp_m, 0.0, 0.60)
	_apply_ground_zone()


# 台阶步长（米）+ 淡出中点（像素）。step=0 关闭；0.02/0.04/0.06 是「像素锯齿」三档。
func set_ground_zone_rect_step(step_m: float, px: float = 2.0) -> void:
	_zone_rect_step = clampf(step_m, 0.0, 0.50)
	_zone_rect_step_px = clampf(px, 0.5, 12.0)
	_apply_ground_zone()


# 块场整体旋转（角度制，正值 = 逆时针）。刚体旋转，不是揉弯：只改块界走向。
func set_ground_zone_rect_rot(deg: float) -> void:
	_zone_rect_rot = clampf(deg, -45.0, 45.0) * PI / 180.0
	_apply_ground_zone()


## T-008 几何级纯色块：一条命令把 §1 终态开关表整组设好（只设参数，不改着色逻辑）。
## 2026-11-27 起生产默认为 0（连续色场，_zone_flat_color 初值 0）；on=1 是回退平色块，
## on=0 只把色数恢复成 T-007 的 10 色，其余参数保持默认值不动。
func set_ground_flatcolor(on: int) -> void:
	_zone_flat_color = 1 if on != 0 else 0
	if _zone_flat_color == 0:
		_zone_pal_n = 10         # 回 T-007 生产色数（平色用的是 13/39 槽，不能留在 13）
		_apply_ground_zone()
		return
	_ground_style = 0            # gstyle=1 会把 zone_rect_on 强制置 0，平色必须走 gstyle=0
	_ground_zone = 0             # Voronoi 关
	_zone_rect_on = 1
	_zone_rect_cell = 6.0
	_zone_rect_split2 = 1.00      # v5.1：每个一级半区必切第二刀（取消未切长条）
	_zone_rect_warp = 0.0
	_zone_rect_step = 0.0        # 唯一会把 fp 带回生产路径的项，必须关
	_zone_rect_step_px = 2.0
	_zone_rect_rot = deg_to_rad(14.0)
	_zone_rect_avoid = 0
	_zone_size = 0.0
	_zone_elong = 1.0
	_zone_pnorm = 0.0
	_zone_jit = 0.0              # 站点 = 大块中心（§2.2），不沿用 Voronoi 抖动站点
	_zone_cell = 6.0
	_zone_sem = 1                # 族判定要用语义场
	_zone_pal_n = 13             # §2.1：13 个阶梯色（族身份走 H/S，槽位 = 族×13 + k）
	_zone_pal_kind = 0
	_zone_soil = 0               # f=3 不参与：裸土/旱共用 f=2 段
	_zone_rad = 0.0              # 块内纯色
	_zone_ink = 0
	_zone_bleed = 0
	_zone_slab = 0
	# 新手排平涂色图：色块不来自块 id，块界倒角/羽化一律关掉，避免 6 m 网格在
	# 法线或亮度上留下痕迹。旧块色平涂（--flat-ground-style=0）保留 20 cm 倒角。
	if _flat_ground_style != 0:
		_zone_bevel_w = 0.0
		_zone_bevel_deg = 0.0
		_zone_bevel_amt = 0.0
	else:
		_zone_bevel_w = 0.20        # 成熟版：块界留一圈 20 cm 倒角，让硬边吃到侧光而不是像素台阶
		_zone_bevel_deg = 32.0
		_zone_bevel_amt = 1.0
	_ground_style_seam = 0.0
	_ground_paint = 0            # 只记录档位；paint 层已从 shader 摘除
	_ground_detail_mode = 1      # 平涂也需要一层极细颗粒，否则像塑料板
	_dbg_zone_flat = 0.0         # 否则色板会被 lerp 到均值（9 色全灰）
	# T-008 v5：清空烘焙表（区块装载时会逐块烘进来）
	_flat_tbl_chunk.clear()
	_tbl_reset()
	_flat_tbl_dirty = false
	_flat_tbl_upload_queued = false
	_flat_anchor_ready = false
	_apply_ground_zone()
	_apply_ground_paint()
	_apply_ground_detail()


# ---- K9：接缝倒角（只掰法线）与近景干刷笔触 ----
func set_ground_zone_bevel(w_m: float, deg: float, amt: float = 1.0) -> void:
	_zone_bevel_w = clampf(w_m, 0.0, 0.25)
	_zone_bevel_deg = clampf(deg, 0.0, 60.0)
	_zone_bevel_amt = clampf(amt, 0.0, 1.0)
	_apply_ground_zone()


## 近景干刷笔触层已从 shader 摘除（brush_* 全部无接收方）。两个入口保留为空壳。
func set_ground_brush(mul: float, tile: float = 1.35, amt: float = 0.45) -> void:
	pass


func set_ground_brush_fade(a: float, b: float) -> void:
	pass


# ---- K11：缝渗染带（只改片元反照率，同一冻结帧可切档 A/B） ----
# mode: 0 = 关（kill switch） / 1 = 深绿渗染 / 2 = 墨色渗染
# w_m:  总带宽（米），0.5 / 0.9；dbg: 0 = 正常，1 = 带 mask，2/3 = 单侧（测量口径）
func set_ground_zone_bleed(mode: int, w_m: float = 0.5, dbg: int = 0,
		var_m: float = 0.40, amt: float = 0.85) -> void:
	_zone_bleed = clampi(mode, 0, 2)
	_zone_bleed_w = clampf(w_m, 0.1, 2.0)
	_zone_bleed_dbg = clampi(dbg, 0, 3)
	_zone_bleed_var = clampf(var_m, 0.0, 0.9)
	_zone_bleed_amt = clampf(amt, 0.0, 1.0)
	_apply_ground_zone()


# ---- K12：缝层叠板（只掰法线，同一冻结帧可切档 A/B） ----
# on:  0 = 关（kill switch） / 1 = 开
# w_m: 总带宽（米，与渗染带同宽）；deg: 坡面倾角（度，试 10 / 16）；dbg: 1 = 带 mask
# 太阳衰减 zone_slab_sun 由 _update_contact_shadow_light() 每帧写，这里不重置。
func set_ground_zone_slab(on: int, w_m: float = 0.5, deg: float = 10.0, dbg: int = 0) -> void:
	_zone_slab = clampi(on, 0, 1)
	_zone_slab_w = clampf(w_m, 0.1, 2.0)
	_zone_slab_deg = clampf(deg, 0.0, 60.0)
	_zone_slab_dbg = clampi(dbg, 0, 1)
	_apply_ground_zone()


## 近景干刷笔触层已从 shader 整个摘除（brush_* 的 uniform 与采样代码都不存在）。
## 入口保留为空壳：set_ground_brush / set_ground_brush_fade 不再有任何着色后果。
func _apply_ground_brush() -> void:
	pass


# ---- J 项：块分布 / 色板组合的实验开关（默认值 = 生产不变） ----
func set_ground_zone_size(v: float) -> void:
	_zone_size = clampf(v, 0.0, 1.0)
	_apply_ground_zone()


func set_ground_zone_jitter(v: float) -> void:
	# K 项修正：原来下限锁 0.5，导致 jit=0.18 与 0.40 都落成 0.5（出图逐像素相同）。
	# 抖动是「块形是否轴对齐」的主控参数，必须能调到 0（= 站点落在格心，块是正方格）。
	# 上限 2.0 不变：>1.01 时搜索窗自动扩到 5×5（见 shader 的 zR）。
	_zone_jit = clampf(v, 0.0, 2.0)
	_apply_ground_zone()


func set_ground_zone_elong(v: float) -> void:
	_zone_elong = clampf(v, 1.0, 4.0)
	_apply_ground_zone()


func set_ground_zone_semantic(on: bool) -> void:
	_zone_sem = 1 if on else 0
	_apply_ground_zone()


func set_ground_zone_palette(n: int) -> void:
	_zone_pal_n = 10 if n >= 10 else (6 if n <= 6 else 8)
	_apply_ground_zone()


func set_ground_zone_warp(v: float) -> void:
	_zone_warp = clampf(v, 0.0, 1.5)
	_apply_ground_zone()


func set_ground_zone_cmode(v: int) -> void:
	_zone_cmode = clampi(v, 0, 2)
	_apply_ground_zone()


# ---- K 项：田块拼贴（对齐参考图）的实验开关，默认全部关 ----
func set_ground_zone_pnorm(v: float) -> void:
	# 0 / 2 = 欧氏（旧行为逐位不变）；>2 才是 p-范数。
	_zone_pnorm = 0.0 if v <= 2.001 else clampf(v, 3.0, 12.0)
	_apply_ground_zone()


func set_ground_zone_radial(v: float) -> void:
	_zone_rad = clampf(v, 0.0, 0.25)
	_apply_ground_zone()


func set_ground_zone_soil(on: bool) -> void:
	_zone_soil = 1 if on else 0
	_apply_ground_zone()


func set_ground_zone_palette_kind(k: int) -> void:
	_zone_pal_kind = 1 if k == 1 else 0
	_apply_ground_zone()


## 语义场烘焙（只在 zone_sem 打开时执行一次）。T-023 第 1 步：1024 m / 512 px（2 m/px）。
## 采样全部走既有的纯函数：ground_h / _slope_deg / _quick_wet / _tree_density_from，
## 与顶点色的配色口径同源，不引入第二套地形定义。
## 注意：这里没有按行分线程（实测无效，见下）。烘焙成本 96% 落在 ground_h 上，
## 而 FastNoiseLite.get_noise_2d 在 Godot 4.7 内部是串行的（8 线程 × 120k 次 = 单线程
## 的 8 倍墙钟，0% 加速），所以多线程只会把同样的时间摊开，不减少总时长。
func _bake_zone_sem(yield_rows: int = 0) -> void:
	var n := _sem_px
	var key := _sem_cache_key()
	var want_curv := (_ground_curv != 0 or _ground_elev != 0) and _zone_flat_color != 0
	# T-026/027：曲率或高程档开时缓存里没有 2 m 高度场，必须重烘一遍（格式不变，仍照常回写）。
	if _sem_cache and not want_curv and _sem_cache_load(key):
		return
	var origin := SPAWN_XZ - Vector2(_sem_size, _sem_size) * 0.5
	var step := _sem_size / float(n)
	var t0 := Time.get_ticks_msec()
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	if want_curv:
		_curv_ready = false
		_curv_h.resize(n * n)
		_curv_wet.resize(n * n)
		_curv_sl.resize(n * n)
	# T-022 f3 湿沼掩膜：三条件里 water_level_at / _in_river 在 shader 里取不到，
	# 在这里一次算准，烘成同 rect 的 R8（1 = 湿沼）。CPU 与 shader 都只采这张图。
	var mimg := Image.create(n, n, false, Image.FORMAT_R8)
	# T-023 步3 f4 雪原掩膜（同 rect、同 nearest 口径）
	var simg := Image.create(n, n, false, Image.FORMAT_R8)
	# T-023 步4 f5 沙原掩膜（同 rect、同 nearest 口径）
	var dimg := Image.create(n, n, false, Image.FORMAT_R8)
	var hmin := 1.0e9
	var hmax := -1.0e9
	var wsum := 0.0
	var ssum := 0.0
	var csum := 0.0
	var mcnt := 0
	var scnt := 0
	var dcnt := 0
	var ch := 9
	# 逐像素求值全部塞进 _bake_rows()：公式只有一份实现，主线程只做装箱与统计。
	# 2026-12-11 试过多线程版：Godot 的 Dictionary / 成员 Variant 不是线程安全的，
	# 20 线程跑会踩堆（先崩 dictionary refcount，再崩 mesh 构建），已回退。
	# 坡度改 2 m 高度场中心差分：先整张高度场扫一遍（比原来省 71% 的 ground_h 调用），
	# 再逐像素查表算坡 —— 数值口径随之改变，故 ZONE_BAKE_VER 同步 +1。
	var hgrid := await _bake_height_grid(origin, step, yield_rows)
	var buf := _bake_rows(hgrid, n, origin, step)
	var o := 0
	for j in n:
		for i in n:
			var hn := buf[o]
			var wet := buf[o + 1]
			var sl := buf[o + 2]
			var sln := buf[o + 3]
			var can := buf[o + 4]
			var marsh := buf[o + 5]
			var snow := buf[o + 6]
			var dry := buf[o + 7]
			var h := buf[o + 8]
			o += ch
			img.set_pixel(i, j, Color(hn, wet, sln, can))
			if want_curv:
				var ci := j * n + i
				_curv_h[ci] = h
				_curv_wet[ci] = wet
				_curv_sl[ci] = sl
			if marsh > 0.5:
				mcnt += 1
			mimg.set_pixel(i, j, Color(marsh, 0.0, 0.0, 1.0))
			if snow > 0.5:
				scnt += 1
			simg.set_pixel(i, j, Color(1.0 if snow > 0.5 else 0.0, 0.0, 0.0, 1.0))
			if dry > 0.5:
				dcnt += 1
			dimg.set_pixel(i, j, Color(dry, 0.0, 0.0, 1.0))
			hmin = minf(hmin, h)
			hmax = maxf(hmax, h)
			wsum += wet
			ssum += sl
			csum += can
		if yield_rows > 0 and (j + 1) % yield_rows == 0:
			var pc := float(j + 1) / float(n)
			_set_gen_stage("区域语义烘焙 %d%%（首次约 30 秒，之后秒进）" % int(pc * 100.0),
					lerpf(0.44, 0.62, pc))
			if j + 1 == yield_rows or j == n - 1:
				print("[zone] bake 分帧 %d%%  %.0f ms" % [int(pc * 100.0),
						float(Time.get_ticks_msec() - t0)])
			await get_tree().process_frame
	if want_curv:
		_curv_build_fields(n)
	_zone_sem_tex = ImageTexture.create_from_image(img)
	_zone_sem_img = img      # T-008 v5：CPU 侧烘表要按同一张图取族（取样口径见 _zone_family_cpu）
	_zone_marsh_tex = ImageTexture.create_from_image(mimg)
	_zone_marsh_img = mimg
	_zone_snow_tex = ImageTexture.create_from_image(simg)
	_zone_snow_img = simg
	_zone_dry_tex = ImageTexture.create_from_image(dimg)
	_zone_dry_img = dimg
	# 实验取证：把语义场落盘一次，用来核对色族阈值切出来的面积比例。
	# 只在 zone_sem=1（实验档）时执行，生产默认不会走到这里。
	if DirAccess.dir_exists_absolute("D:/游戏/_shots/line_tex"):
		img.save_png("D:/游戏/_shots/line_tex/zone_sem.png")
	var inv := 1.0 / float(n * n)
	print("[zone] sem bake %d² %.1fs  h[%.1f..%.1f]  wet %.2f  slope %.1f°  canopy %.2f  marsh %d  snow %d  dry %d"
		% [n, float(Time.get_ticks_msec() - t0) / 1000.0, hmin, hmax,
		wsum * inv, ssum * inv, csum * inv, mcnt, scnt, dcnt])
	if _sem_cache:
		_sem_cache_save(key)


## 语义图逐像素求值。坡度不再解析采样（4 次 ground_h），改为从 2 m 高度场做中心差分：
## 高度场由 _bake_height_grid() 一次性算好（含外边一圈，边界不退化），这里只查表。
## 通道：0 hn / 1 wet / 2 sl / 3 sln / 4 can / 5 marsh / 6 snow / 7 dry / 8 h
func _bake_rows(hgrid: PackedFloat64Array, n: int, origin: Vector2, step: float) -> PackedFloat32Array:
	var w := n + 2
	var out := PackedFloat32Array()
	out.resize(n * n * 9)
	var o := 0
	for j in n:
		var z := origin.y + (float(j) + 0.5) * step
		var rb := (j + 1) * w
		for i in n:
			var x := origin.x + (float(i) + 0.5) * step
			var h := hgrid[rb + i + 1]
			# 中心差分，跨距 2·step = 4 m：比原来的 ±1.5 m 解析采样更平滑一档，
			# 也把每像素 4 次 ground_h 全省掉（实测占烘焙 71%）。
			var dh := hgrid[rb + i + 2] - hgrid[rb + i]
			var dv := hgrid[rb + w + i + 1] - hgrid[rb - w + i + 1]
			var sl := rad_to_deg(atan(sqrt(dh * dh + dv * dv) / (2.0 * step)))
			# wet_pre 与最终 wet 分开：_barren_at 的湿度闸门必须看「加干旱项之前」的值。
			var wet_pre := _quick_wet_base(x, z, h, sl)
			var br := _barren_at(x, z, h, wet_pre)
			var wet := clampf(wet_pre - 0.50 * br, 0.0, 1.0)
			var soil := pow(clampf(1.0 - sl / 40.0, 0.0, 1.0), 1.2)
			var dens := _tree_density_from(wet, soil, sl, h,
					_forest_density_factor(_forest_cell(x, z)))
			var can := clampf(dens / 0.20, 0.0, 1.0)
			var marsh := 1.0 if (wet >= 0.72
					and h <= water_level_at(x, z) + 3.4
					and not _in_river(x, z)) else 0.0
			# 雪线：h_eff 用山脊噪声把雪线抬落 ±6 m（雪帽边缘因此不是等高线一圈），
			# 46° 以上的陡壁不挂雪（雪积不住）。中点 _snow_line，窗口 ±4 m。
			var snow := 0.0
			if h > _snow_line - 12.0:
				var heff := h + 6.0 * (2.0 * _ridge01(x * 1.7 + 37.0, z * 1.7 - 11.0) - 1.0)
				snow = smoothstep(_snow_line - 4.0, _snow_line + 4.0, heff) \
						* (1.0 - smoothstep(36.0, 46.0, sl))
			# 沙原掩膜（2026-11-21 四轮重写）：认解析干盆的几何核心，和湿度解耦；
			# 1.0 = 沙漠核心，0.25 = 旱原环，shader 按 0.2~0.5 读旱原底色。
			var dry := 0.0
			if _desert_on and h < 26.0 and _desert_t(x, z) < 1.02:
				dry = 1.0
			elif _desert_on and h < 34.0 and _desert_t(x, z) < 1.72:
				dry = 0.25
			# 先 double 算、再落 float32，和装箱时 Color(...) 的取位一致。
			out[o] = clampf((h + 6.0) / 90.0, 0.0, 1.0)
			out[o + 1] = wet
			out[o + 2] = sl
			out[o + 3] = clampf(sl / 60.0, 0.0, 1.0)
			out[o + 4] = can
			out[o + 5] = marsh
			out[o + 6] = snow
			out[o + 7] = dry
			out[o + 8] = h
			o += 9
	return out


## 语义图用的 2 m 高度场：(n+2)²，含外侧一圈，中心差分到边界也不退化。
func _bake_height_grid(origin: Vector2, step: float, yield_rows: int = 0) -> PackedFloat64Array:
	var n := _sem_px
	var w := n + 2
	var g := PackedFloat64Array()
	g.resize(w * w)
	var o := 0
	for j in w:
		var z := origin.y + (float(j) - 0.5) * step
		for i in w:
			g[o] = ground_h(origin.x + (float(i) - 0.5) * step, z)
			o += 1
		if yield_rows > 0 and (j + 1) % yield_rows == 0:
			var pc := float(j + 1) / float(w)
			_set_gen_stage("地形高度场 %d%%" % int(pc * 100.0), lerpf(0.44, 0.50, pc))
			await get_tree().process_frame
	return g


# ---- T-026 曲率场（2 m 网格，一次建好，烘焙 worker 只读）--------------------------
# 规则文档 v2 §1/§3.1：曲率 = 局部平面拟合的二阶项，正 = 凹（谷），负 = 凸（脊）。
# 8 m 主窗 = ±2 texel，24 m 副窗 = ±6 texel；再各做 5×5（±2 texel = ±4 m）箱式平滑。
# 平滑半径与主窗半宽对齐（文档 §1.4），不是额外加一层模糊。
func _curv_build_fields(n: int) -> void:
	var t0 := Time.get_ticks_msec()
	var nn := n * n
	var cf := PackedFloat32Array()
	cf.resize(nn)
	var cc := PackedFloat32Array()
	cc.resize(nn)
	var h := _curv_h
	for j in n:
		var row := j * n
		var jm2 := maxi(j - 2, 0) * n
		var jp2 := mini(j + 2, n - 1) * n
		var jm6 := maxi(j - 6, 0) * n
		var jp6 := mini(j + 6, n - 1) * n
		for i in n:
			var im2 := maxi(i - 2, 0)
			var ip2 := mini(i + 2, n - 1)
			var im6 := maxi(i - 6, 0)
			var ip6 := mini(i + 6, n - 1)
			var hc := h[row + i]
			cf[row + i] = (h[row + ip2] + h[row + im2]
					+ h[jp2 + i] + h[jm2 + i] - 4.0 * hc) / 16.0
			cc[row + i] = (h[row + ip6] + h[row + im6]
					+ h[jp6 + i] + h[jm6 + i] - 4.0 * hc) / 144.0
	_curv_cf = _curv_box5(cf, n)
	_curv_cc = _curv_box5(cc, n)
	_curv_ready = true
	_curv_upload_elev()
	print("[fields] 2 m height/curv %d² build %.2fs" % [n, float(Time.get_ticks_msec() - t0) / 1000.0])


## T-027：把 2 m 高度场与分档参数交给地面 shader，供 >150 m 远景兜底用。
## 近景块表走 CPU 同一条规则，两边共用 ELEV_CUT / ELEV_OFF / FLAT_K_LO/HI。
func _curv_upload_elev() -> void:
	if _ground_mat == null or not _curv_ready:
		return
	var n := _sem_px
	_curv_htex = ImageTexture.create_from_image(
			Image.create_from_data(n, n, false, Image.FORMAT_RF, _curv_h.to_byte_array()))
	_ground_mat.set_shader_parameter("flat_elev_tex", _curv_htex)
	_ground_mat.set_shader_parameter("flat_elev_rect", Vector4(
			SPAWN_XZ.x - _sem_size * 0.5, SPAWN_XZ.y - _sem_size * 0.5,
			1.0 / _sem_size, 1.0 / _sem_size))
	_ground_mat.set_shader_parameter("flat_elev_cut", PackedFloat32Array(ELEV_CUT))
	_ground_mat.set_shader_parameter("flat_elev_off", PackedFloat32Array(ELEV_OFF))
	_ground_mat.set_shader_parameter("flat_elev_on", 1.0 if _ground_elev != 0 else 0.0)


## 5×5 箱式（可分离，边缘钳位）。两遍：横 5 点 → 竖 5 点。
func _curv_box5(src: PackedFloat32Array, n: int) -> PackedFloat32Array:
	var tmp := PackedFloat32Array()
	tmp.resize(src.size())
	var dst := PackedFloat32Array()
	dst.resize(src.size())
	for j in n:
		var row := j * n
		for i in n:
			var im2 := maxi(i - 2, 0)
			var im1 := maxi(i - 1, 0)
			var ip1 := mini(i + 1, n - 1)
			var ip2 := mini(i + 2, n - 1)
			tmp[row + i] = (src[row + im2] + src[row + im1] + src[row + i]
					+ src[row + ip1] + src[row + ip2]) * 0.2
	for j in n:
		var jm2 := maxi(j - 2, 0) * n
		var jm1 := maxi(j - 1, 0) * n
		var jp1 := mini(j + 1, n - 1) * n
		var jp2 := mini(j + 2, n - 1) * n
		var row := j * n
		for i in n:
			dst[row + i] = (tmp[jm2 + i] + tmp[jm1 + i] + tmp[row + i]
					+ tmp[jp1 + i] + tmp[jp2 + i]) * 0.2
	return dst


## 2 m 场的双线性取样（tx/tz 是 texel 坐标，调用方算一次给多个场共用）。
func _curv_bl(f: PackedFloat32Array, tx: float, tz: float) -> float:
	var n := _sem_px
	var i0 := int(tx)
	var j0 := int(tz)
	var i1 := mini(i0 + 1, n - 1)
	var j1 := mini(j0 + 1, n - 1)
	var ax := tx - float(i0)
	var az := tz - float(j0)
	var r0 := j0 * n
	var r1 := j1 * n
	var v0 := lerpf(f[r0 + i0], f[r0 + i1], ax)
	var v1 := lerpf(f[r1 + i0], f[r1 + i1], ax)
	return lerpf(v0, v1, az)


# ---- T-023 步1-A：语义窗边缘权重 + 烘焙磁盘缓存 ----------------------------------
#
# 边缘权重：f4/f5 的判定掩膜必须乘这个权重（mask*w > 0.5 才算该族）。
# 为什么：窗外 uv 被 clamp 到边缘 texel，若边缘 texel 恰好是雪/沙，整片远坡会被染；
# 硬切一圈又会在固定半径上留下一整圈突兀的族界线。用 Chebyshev 半径比做平滑衰减，
# 使「族界线」跟着掩膜自身的等值线走，而不是跟窗框走。
# 公式必须与 shader 同式（shader 用 zone_sem_rect 从 sw 反推同一个 r）。
# r = max(|dx|, |dz|) / 半窗：r ≤ 0.80 → 1；0.80..0.96 → smoothstep 降到 0；r ≥ 0.96 → 0。
func _sem_edge_w(x: float, z: float) -> float:
	var half := _sem_size * 0.5
	return _sem_edge_w_r(maxf(absf(x - SPAWN_XZ.x), absf(z - SPAWN_XZ.y)) / half)


static func _sem_edge_w_r(r: float) -> float:
	if r <= 0.80:
		return 1.0
	if r >= 0.96:
		return 0.0
	var t := (r - 0.80) / 0.16
	return 1.0 - t * t * (3.0 - 2.0 * t)


## 缓存键 = 种子 + 窗尺寸 + 分辨率 + 公式版本。四个量任一变了都不会命中。
func _sem_cache_key() -> String:
	# 出生点也必须进 key：窗口 rect 的原点是 SPAWN_XZ，spawn 挪 76 m 后旧缓存
	# 仍会被命中，整张语义图（尤其 fam0/f1）就整体错位。四轮踩过：cache 只在
	# seed/尺寸/版本上做键，spawn 一改，出生点地面从草甸变成泥褐。
	return "zsem_s%d_z%d_p%d_v%d_x%d_y%d.bin" % [seed_value, int(_sem_size), _sem_px,
		_sem_cache_ver, roundi(SPAWN_XZ.x * 10.0), roundi(SPAWN_XZ.y * 10.0)]


## 命中返回 true 并已装好 _zone_sem_img / _zone_marsh_img 与两张纹理。
## 头 7×u32：magic / 版本 / 种子 / 窗尺寸 / 分辨率 / RGBA 字节数 / R8 字节数。
func _sem_cache_load(key: String) -> bool:
	var path := _sem_cache_dir + key
	if not FileAccess.file_exists(path):
		return false
	var t0 := Time.get_ticks_msec()
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		printerr("[zone] sem cache 打不开（%s），改走烘焙" % path)
		return false
	var n := _sem_px
	var nb := n * n * 4
	var mb := n * n
	var ok := true
	ok = ok and f.get_32() == ZONE_CACHE_MAGIC
	ok = ok and f.get_32() == _sem_cache_ver
	ok = ok and f.get_32() == (seed_value & 0xFFFFFFFF)
	ok = ok and f.get_32() == int(_sem_size)
	ok = ok and f.get_32() == n
	ok = ok and f.get_32() == nb
	ok = ok and f.get_32() == mb
	ok = ok and f.get_32() == mb
	ok = ok and f.get_32() == mb
	ok = ok and f.get_length() - f.get_position() >= nb + mb * 3
	var data := PackedByteArray()
	var mdata := PackedByteArray()
	var sdata := PackedByteArray()
	var ddata := PackedByteArray()
	if ok:
		data = f.get_buffer(nb)
		mdata = f.get_buffer(mb)
		sdata = f.get_buffer(mb)
		ddata = f.get_buffer(mb)
		ok = data.size() == nb and mdata.size() == mb and sdata.size() == mb and ddata.size() == mb
	f.close()
	if not ok:
		printerr("[zone] sem cache 头不匹配或截断（%s），改走烘焙" % path)
		return false
	var img := Image.create_from_data(n, n, false, Image.FORMAT_RGBA8, data)
	var mimg := Image.create_from_data(n, n, false, Image.FORMAT_R8, mdata)
	var simg := Image.create_from_data(n, n, false, Image.FORMAT_R8, sdata)
	var dimg := Image.create_from_data(n, n, false, Image.FORMAT_R8, ddata)
	if img == null or mimg == null or simg == null or dimg == null:
		printerr("[zone] sem cache 图构造失败（%s），改走烘焙" % path)
		return false
	_zone_sem_img = img
	_zone_sem_tex = ImageTexture.create_from_image(img)
	_zone_marsh_img = mimg
	_zone_marsh_tex = ImageTexture.create_from_image(mimg)
	_zone_snow_img = simg
	_zone_snow_tex = ImageTexture.create_from_image(simg)
	_zone_dry_img = dimg
	_zone_dry_tex = ImageTexture.create_from_image(dimg)
	print("[zone] sem cache hit %d² %.0f ms  %s" % [
			n, float(Time.get_ticks_msec() - t0), path])
	return true


func _sem_cache_save(key: String) -> void:
	if _zone_sem_img == null or _zone_marsh_img == null or _zone_snow_img == null or _zone_dry_img == null:
		return
	DirAccess.make_dir_recursive_absolute(_sem_cache_dir)
	var path := _sem_cache_dir + key
	var t0 := Time.get_ticks_msec()
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		printerr("[zone] sem cache 写不进（%s），本次不缓存" % path)
		return
	var n := _sem_px
	f.store_32(ZONE_CACHE_MAGIC)
	f.store_32(_sem_cache_ver)
	f.store_32(seed_value & 0xFFFFFFFF)
	f.store_32(int(_sem_size))
	f.store_32(n)
	f.store_32(n * n * 4)
	f.store_32(n * n)
	f.store_32(n * n)
	f.store_32(n * n)
	f.store_buffer(_zone_sem_img.get_data())
	f.store_buffer(_zone_marsh_img.get_data())
	f.store_buffer(_zone_snow_img.get_data())
	f.store_buffer(_zone_dry_img.get_data())
	f.close()
	var sz := 0
	var fr := FileAccess.open(path, FileAccess.READ)
	if fr != null:
		sz = fr.get_length()
		fr.close()
	print("[zone] sem cache save %.0f ms  %s  %.2f MB" % [
			float(Time.get_ticks_msec() - t0), path, float(sz) / 1048576.0])


func _apply_ground_zone() -> void:
	if _ground_mat == null:
		return
	# Toon 平涂（gstyle=1）要的是「基座连续色场」，而 zone_on 生产默认就是 1
	# （Voronoi 团块）——只关 zone_rect_on 会掉进 else if (zone_on) 分支，照样整块替换，
	# 平涂和颗粒都被它盖掉。这里两个整块替换必须一起关。gstyle=0 时逐位不变。
	var zone_gate := 0.0 if _ground_style > 0 else 1.0
	_ground_mat.set_shader_parameter("zone_on", float(_ground_zone) * zone_gate)
	_ground_mat.set_shader_parameter("zone_ink", float(_zone_ink))
	_ground_mat.set_shader_parameter("zone_cell", _zone_cell)
	_ground_mat.set_shader_parameter("zone_warp", _zone_warp)
	_ground_mat.set_shader_parameter("zone_id_debug", float(_zone_id_debug))
	_ground_mat.set_shader_parameter("zone_size", _zone_size)
	_ground_mat.set_shader_parameter("zone_jit", _zone_jit)
	_ground_mat.set_shader_parameter("zone_elong", _zone_elong)
	_ground_mat.set_shader_parameter("zone_sem", float(_zone_sem))
	_ground_mat.set_shader_parameter("zone_cmode", float(_zone_cmode))
	_ground_mat.set_shader_parameter("zone_pnorm", _zone_pnorm)
	_ground_mat.set_shader_parameter("zone_rad", _zone_rad)
	_ground_mat.set_shader_parameter("zone_soil", float(_zone_soil))
	# Toon 平涂（gstyle=1）：田块/分区的「整块替换」关掉，回到连续色场——
	# 两种风格互斥，平涂作用在基座色场上（见 shader 同名段）。gstyle=0 时与本行旧值逐位一致。
	_ground_mat.set_shader_parameter("zone_rect_on",
			float(0 if _ground_style > 0 else _zone_rect_on))
	_ground_mat.set_shader_parameter("zone_rect_cell", _zone_rect_cell)
	_ground_mat.set_shader_parameter("zone_rect_split2", _zone_rect_split2)
	_ground_mat.set_shader_parameter("zone_rect_warp", _zone_rect_warp)
	_ground_mat.set_shader_parameter("zone_rect_step", _zone_rect_step)
	_ground_mat.set_shader_parameter("zone_rect_step_px", _zone_rect_step_px)
	_ground_mat.set_shader_parameter("zone_rect_rot", _zone_rect_rot)
	_ground_mat.set_shader_parameter("zone_rect_avoid", float(_zone_rect_avoid))
	# v13 块界曲线化：shader/CPU 共用同一开关（_fix_key_at 直接读 _bnd_warp）。
	_ground_mat.set_shader_parameter("zone_bnd_warp", 1.0 if _bnd_warp else 0.0)
	_ground_mat.set_shader_parameter("zone_flat", float(_zone_flat_color))
	_ground_mat.set_shader_parameter("flat_ground_on",
			1.0 if (_zone_flat_color != 0 and _flat_ground_style != 0) else 0.0)
	# T-032：纹理开关 + 模板位表（9 模板 × (256 细格 + 64 远景) = 2880 个 int32，只传一次）
	_ground_mat.set_shader_parameter("patch_on", float(_patch_on))
	_ground_mat.set_shader_parameter("flat_decor_on", 0.0)
	if not _patch_tbl_ready:
		_ground_mat.set_shader_parameter("patch_bits", PATCH_TPL.build_words())
		_patch_tbl_ready = true
	_ground_mat.set_shader_parameter("blockjit_on", float(_block_jit_on))
	_ground_mat.set_shader_parameter("ground_noise_on", float(_ground_noise))
	_ground_mat.set_shader_parameter("gn_mid_lam", _gn_mid_lam)
	_ground_mat.set_shader_parameter("gn_mid_w", _gn_mid_w)
	_ground_mat.set_shader_parameter("gn_mid_mode", float(_gn_mid_mode))
	# v8 容器超椭圆芯参数（面积比 → 半径已在 _fc_setup 里换成整数，再以整数值传入）
	_fc_setup()
	_ground_mat.set_shader_parameter("fc_mode", float(_fc_mode))
	_ground_mat.set_shader_parameter("fc_r1", float(_fc_r1))
	_ground_mat.set_shader_parameter("fc_r2q", float(_fc_r2q))
	_ground_mat.set_shader_parameter("fc_n", float(_fc_n))
	_ground_mat.set_shader_parameter("fc_ampq", float(_fc_amp_q))
	_ground_mat.set_shader_parameter("fc_k", float(_fc_k))
	_ground_mat.set_shader_parameter("fc_guard", float(_fc_guard))
	_ground_mat.set_shader_parameter("fc_jit", float(_fc_jit))
	_ground_mat.set_shader_parameter("fc_jitcell", float(_fc_jit_cell))
	_ground_mat.set_shader_parameter("fc_jitclamp", float(_fc_jit_clamp))
	_ground_mat.set_shader_parameter("fc_jitsmooth", float(_fc_jit_smooth))
	_ground_mat.set_shader_parameter("flat_k_lo", PackedFloat32Array(FLAT_K_LO))
	_ground_mat.set_shader_parameter("flat_k_hi", PackedFloat32Array(FLAT_K_HI))
	# T-027：elev 开关可能在语义场烘完之后才被 CLI 打开（参数顺序不定），这里补一次。
	if _ground_elev != 0 and _curv_ready:
		_curv_upload_elev()
	else:
		_ground_mat.set_shader_parameter("flat_elev_on", 0.0)
	_ground_mat.set_shader_parameter("zone_bevel_w", _zone_bevel_w)
	_ground_mat.set_shader_parameter("zone_bevel_deg", _zone_bevel_deg)
	_ground_mat.set_shader_parameter("zone_bevel_amt", _zone_bevel_amt)
	_ground_mat.set_shader_parameter("zone_bleed", float(_zone_bleed))
	_ground_mat.set_shader_parameter("zone_bleed_w", _zone_bleed_w)
	_ground_mat.set_shader_parameter("zone_bleed_var", _zone_bleed_var)
	_ground_mat.set_shader_parameter("zone_bleed_amt", _zone_bleed_amt)
	_ground_mat.set_shader_parameter("zone_bleed_dbg", float(_zone_bleed_dbg))
	_ground_mat.set_shader_parameter("zone_slab", float(_zone_slab))
	_ground_mat.set_shader_parameter("zone_slab_w", _zone_slab_w)
	_ground_mat.set_shader_parameter("zone_slab_deg", _zone_slab_deg)
	_ground_mat.set_shader_parameter("zone_slab_sun", _zone_slab_sun)
	_ground_mat.set_shader_parameter("zone_slab_dbg", float(_zone_slab_dbg))
	# Toon 平涂四参数（gstyle 见 shader 同名段；gstyle=0 时这些值不进任何分支）。
	_ground_mat.set_shader_parameter("gstyle", float(_ground_style))
	_ground_mat.set_shader_parameter("gstyle_bands", _ground_style_bands)
	_ground_mat.set_shader_parameter("gstyle_step", _ground_style_step)
	_ground_mat.set_shader_parameter("gstyle_l0", _ground_style_l0)
	_ground_mat.set_shader_parameter("gstyle_wob", _ground_style_wob)
	_ground_mat.set_shader_parameter("gstyle_mix", _ground_style_mix)
	_ground_mat.set_shader_parameter("gstyle_tex", _ground_style_tex)
	_ground_mat.set_shader_parameter("ground_legacy", float(_ground_legacy))
	_ground_mat.set_shader_parameter("mfar_mul", _ground_mfar)
	_ground_mat.set_shader_parameter("mfar_mode", _ground_mfar_mode)
	_ground_mat.set_shader_parameter("macro_world", 1024.0)
	if _ground_flat:
		_ground_mat.set_shader_parameter("gstyle_tex", 0.0)
	# T-008 平色：块内零调制。上面那些乘 albc 的层（paint / detail 贴图 / 网点 / 墨缝）
	# 已从 shader 摘除，现在只剩图集这一项还需要在这条路径上按 0 下发。
	if _zone_flat_color != 0:
		_ground_mat.set_shader_parameter("zone_atlas_on", 0.0)
	# 分族色调：系数由 _ground_style_pal 选一套填入（族按像素色相判，不需要语义图）。
	var pal_on := _ground_style > 0 and _ground_style_pal > 0
	_ground_mat.set_shader_parameter("gstyle_pal", float(1.0 if pal_on else 0.0))
	if pal_on:
		var tsrc: Array = GSTYLE_TINT_A if _ground_style_pal == 1 else GSTYLE_TINT_B
		var ta: Color = tsrc[0] as Color
		var tg: Color = tsrc[1] as Color
		var tw: Color = tsrc[2] as Color
		_ground_mat.set_shader_parameter("gtint_all", Vector3(ta.r, ta.g, ta.b))
		_ground_mat.set_shader_parameter("gtint_g", Vector3(tg.r, tg.g, tg.b))
		_ground_mat.set_shader_parameter("gtint_w", Vector3(tw.r, tw.g, tw.b))
	_ground_mat.set_shader_parameter("gstyle_deco", _ground_style_deco)
	_ground_mat.set_shader_parameter("gstyle_far", float(_ground_style_far))
	_ground_mat.set_shader_parameter("gstyle_seam", _ground_style_seam)
	_ground_mat.set_shader_parameter("gstyle_seam_w", _ground_style_seam_w)
	# 色板选择：
	#   均质 8 色（基线）走原始 ZONE_PALETTE，保证与 I 项出图逐像素可比；
	#   6/10 色与全部语义档走「按族排布」的三套色板，族内色数由 zone_fam 给出。
	#   K 项 palette_kind=1 走低饱和「田块」色板（4 族，含裸土）。
	var pal_src: Array = ZONE_PALETTE
	var fam := Vector4(8, 0, 0, 0)
	if _zone_flat_color != 0:
		# T-008 v3：39 槽 = 3 族 × 13 阶梯，槽位 = 族 × 13 + k（与 flat_pal_idx 一致）。
		fam = ZONE_FAM_FLAT9
	elif _zone_pal_kind == 1:
		if _zone_pal_n >= 10:
			pal_src = ZONE_PALETTE_QUILT_10
			fam = ZONE_FAM_QUILT_10
		else:
			pal_src = ZONE_PALETTE_QUILT_8
			fam = ZONE_FAM_QUILT_8
	elif _zone_pal_n == 6:
		pal_src = ZONE_PALETTE_6
		fam = ZONE_FAM_6
	elif _zone_pal_n == 10:
		pal_src = ZONE_PALETTE_10
		fam = ZONE_FAM_10
	elif _zone_sem > 0:
		pal_src = ZONE_PALETTE_8S
		fam = ZONE_FAM_8
	if _zone_sem == 0 and _zone_flat_color == 0:
		fam = Vector4(_zone_pal_n, 0, 0, 0)
	_ground_mat.set_shader_parameter("zone_pal_n", float(_zone_pal_n))
	_ground_mat.set_shader_parameter("zone_fam", fam)
	# 色板一次算好：sRGB → 线性。固定 132 槽 = 6 族 × 22 档（9 暗阶 + 13 主阶，T-032）。
	# 整条阶梯按 FLAT_STEP_V 均匀递减：槽 9..21 = 主阶（V = FLAT_O + step·(k−k_lo)），
	# 槽 8..0 = 暗阶 d=1..9（V 再往下 d 档）。暗阶的色相漂移分两路：绿/沼/雪族按
	# 每档 H+1.5°、S+0.012 继续往暖饱和漂；暖族（泥/土/沙）反过来往橄榄灰绿漂
	# （v14，见下面的注释），d=1 处两路都归零，与主阶无缝衔接；图案取
	# 「本块槽 − 4 / − 9」就是稳定的深一档 / 深两档。
	var pal := PackedVector3Array()
	if _zone_flat_color != 0:
		for f in 6:
			var hs: Vector2 = FLAT_HS[f]
			var klo: int = FLAT_K_LO[f]
			var khi: int = FLAT_K_HI[f]
			# v14（2026-11-18，用户：岩地读成一整块平棕色）：暖族（泥 26°/土 40°/沙 44°）的
			# 暗阶不再「更暖更饱和」——那在棕色地上就是「稍深一点的同一种棕」，差值被吃掉，
			# 图案层再叠 D-1 的冷色乘算也拉不开。改成随深度往同一个橄榄灰绿（H 100°/S 0.10）
			# 插值，并额外压 0.004/d 的明度：暗斑读成湿土/苔影，色相 + 明度双通道拉开。
			# t 用 (d−1)/8，d=1 处漂移为 0，与主阶（槽 9）接得上。
			# 绿/沼/雪族保持原温漂：它们的暗阶本来就在同族里读得出来。
			var warm: bool = _pal_warmc and hs.x < 60.0
			var snow_fam: bool = f == 4
			for d in range(9, 0, -1):
				var t: float = float(d - 1) / 8.0
				var vd: float = clampf(FLAT_O[f] - FLAT_STEP_V * float(d)
						- (0.004 * float(d) if warm else 0.0), 0.02, 0.98)
				var hh: float = (hs.x + (100.0 - hs.x) * t) if warm else \
						(hs.x + (0.5 if snow_fam else 1.5) * float(d))
				var ss: float = clampf(
						lerpf(hs.y, 0.10, t) if warm else \
						hs.y + (0.003 if snow_fam else 0.012) * float(d),
						0.0, 1.0)
				# 雪族暗阶不要越压越蓝：饱和上限 0.075，否则每块暗雪都是一个蓝补丁。
				if snow_fam:
					ss = minf(ss, 0.075)
				var lind: Color = Color.from_hsv(
						fposmod(hh, 360.0) / 360.0, ss, vd).srgb_to_linear()
				pal.append(Vector3(lind.r, lind.g, lind.b))
			for k in FLAT_K_N:
				var kk: int = mini(klo + k, khi)
				var vv: float = FLAT_O[f] + FLAT_STEP_V * float(kk - klo)
				var lin: Color = Color.from_hsv(hs.x / 360.0, hs.y, vv).srgb_to_linear()
				pal.append(Vector3(lin.r, lin.g, lin.b))
	else:
		var zmean := Color(0, 0, 0, 0)
		for c in pal_src:
			zmean += (c as Color)
		zmean /= float(max(pal_src.size(), 1))
		for c in pal_src:
			var cc: Color = (c as Color).lerp(zmean, clampf(_dbg_zone_flat, 0.0, 1.0))
			var lin: Color = cc.srgb_to_linear()
			pal.append(Vector3(lin.r, lin.g, lin.b))
	while pal.size() < 132:
		pal.append(pal[pal.size() - 1])
	_ground_mat.set_shader_parameter("zone_pal", pal)
	if _zone_sem > 0:
		if _zone_sem_tex == null:
			_bake_zone_sem()
		_ground_mat.set_shader_parameter("zone_sem_tex", _zone_sem_tex)
		var origin := SPAWN_XZ - Vector2(_sem_size, _sem_size) * 0.5
		_ground_mat.set_shader_parameter("zone_sem_rect",
				Vector4(origin.x, origin.y, 1.0 / _sem_size, 1.0 / _sem_size))
		# T-022 f3：掩膜必须在这行之后下发（上面可能刚惰性烘过）。
		if _zone_marsh_tex != null:
			_ground_mat.set_shader_parameter("zone_marsh_tex", _zone_marsh_tex)
			_ground_mat.set_shader_parameter("zone_marsh_on", 1.0)
		else:
			_ground_mat.set_shader_parameter("zone_marsh_on", 0.0)
		# T-023 步3 f4 雪原：同 marsh，掩膜必须在烘焙之后下发。
		if _zone_snow_tex != null and _snow_line < 900.0:
			_ground_mat.set_shader_parameter("zone_snow_tex", _zone_snow_tex)
			_ground_mat.set_shader_parameter("zone_snow_on", 1.0)
		else:
			_ground_mat.set_shader_parameter("zone_snow_on", 0.0)
		# T-023 步4 f5 沙原
		if _zone_dry_tex != null and _desert_on:
			_ground_mat.set_shader_parameter("zone_dry_tex", _zone_dry_tex)
			_ground_mat.set_shader_parameter("zone_dry_on", 1.0)
		else:
			_ground_mat.set_shader_parameter("zone_dry_on", 0.0)
	else:
		# 语义场关掉时 flat_fam 走 -1→f1 的兜底，f3 掩膜也必须一起关，否则会拿旧掩膜出 f3。
		_ground_mat.set_shader_parameter("zone_marsh_on", 0.0)
		_ground_mat.set_shader_parameter("zone_snow_on", 0.0)
		_ground_mat.set_shader_parameter("zone_dry_on", 0.0)
	# T-008 v5：整数域查表通路。表为空时 shader 只会在未命中兜底里走一次语义场取样。
	_ground_mat.set_shader_parameter("flat_bake_on", 1.0 if _zone_flat_color != 0 else 0.0)
	_ground_mat.set_shader_parameter("flat_tbl_size", Vector2(ITBL_W, ITBL_H))
	if _flat_tbl_tex_keys != null:
		_ground_mat.set_shader_parameter("flat_tbl_keys", _flat_tbl_tex_keys)
		_ground_mat.set_shader_parameter("flat_tbl_vals", _flat_tbl_tex_vals)
	_flat_push_anchor()
	# 沙漠盆心美术（2026-12-06）：掩膜与开关独立下发。生产默认 zone_sem=0，
	# 上面那整段 zone_dry_on 一个 uniform 都不会发，沙纹/色带就永远画不出来。
	if _desert_art and _desert_on:
		if _zone_dry_tex == null:
			_bake_zone_sem()
		if _zone_dry_tex != null:
			var dorg := SPAWN_XZ - Vector2(_sem_size, _sem_size) * 0.5
			_ground_mat.set_shader_parameter("desert_mask_tex", _zone_dry_tex)
			_ground_mat.set_shader_parameter("desert_mask_rect",
					Vector4(dorg.x, dorg.y, 1.0 / _sem_size, 1.0 / _sem_size))
			_ground_mat.set_shader_parameter("desert_art_on", 1.0)
			_ground_mat.set_shader_parameter("desert_ripple_on", 1.0 if _desert_ripple else 0.0)
			_ground_mat.set_shader_parameter("desert_band_on", 1.0 if _desert_band else 0.0)
			_ground_mat.set_shader_parameter("desert_base_mul", _desert_base)
			_ground_mat.set_shader_parameter("desert_tint", _desert_tint)
			_ground_mat.set_shader_parameter("desert_lee_amt", _desert_lee)
			_ground_mat.set_shader_parameter("desert_wind", DESERT_WIND)
			_ground_mat.set_shader_parameter("desert_matte_on", 1.0 if _desert_matte else 0.0)
			_ground_mat.set_shader_parameter("desert_hue_amt", DESERT_HUE_AMT)
			_ground_mat.set_shader_parameter("desert_hue", _desert_hue)
			_ground_mat.set_shader_parameter("desert_grain_fine", DESERT_GRAIN_FINE)
			_ground_mat.set_shader_parameter("desert_grain_coarse", DESERT_GRAIN_COARSE)
			_ground_mat.set_shader_parameter("desert_dbg", 1.0 if _desert_dbg else 0.0)
		else:
			_ground_mat.set_shader_parameter("desert_art_on", 0.0)
	else:
		_ground_mat.set_shader_parameter("desert_art_on", 0.0)
	# 矿渣场掩膜（2026-12-06）：材质是缓存的，第一次建材质时矿区可能还没选址，
	# 所以每次重刷地面分区都重新推一次。
	if _ground_mat != null:
		_push_mine_ground_uniforms(_ground_mat)
	# 岩石材质与地面同源：语义场、沙/雪掩膜都要同步下发，否则石头全图一套色。
	_push_rock_zone_tex()


## 岩石的区域配色输入（2026-11-21）：把地面已经烘好的语义场/沙/雪掩膜推给所有岩石材质。
## 只在语义场开启时生效；`one` 为空时刷全部已登记岩石材质。
func _push_rock_zone_tex(one: ShaderMaterial = null) -> void:
	var mats: Array = []
	if one != null:
		mats = [one]
	else:
		mats = _rock_mats
	if mats.is_empty():
		return
	var sem_on := 1.0 if _zone_sem > 0 and _zone_sem_tex != null else 0.0
	var dry_on := 1.0 if sem_on > 0.0 and _zone_dry_tex != null and _desert_on else 0.0
	var snow_on := 1.0 if sem_on > 0.0 and _zone_snow_tex != null and _snow_line < 900.0 else 0.0
	var origin := SPAWN_XZ - Vector2(_sem_size, _sem_size) * 0.5
	var rect := Vector4(origin.x, origin.y, 1.0 / _sem_size, 1.0 / _sem_size)
	for rm in mats:
		var sm := rm as ShaderMaterial
		if sm == null:
			continue
		sm.set_shader_parameter("zone_sem_on", sem_on)
		sm.set_shader_parameter("zone_dry_on", dry_on)
		sm.set_shader_parameter("zone_snow_on", snow_on)
		sm.set_shader_parameter("zone_sem_rect", rect)
		if _zone_sem_tex != null:
			sm.set_shader_parameter("zone_sem_tex", _zone_sem_tex)
		if _zone_dry_tex != null:
			sm.set_shader_parameter("zone_dry_tex", _zone_dry_tex)
		if _zone_snow_tex != null:
			sm.set_shader_parameter("zone_snow_tex", _zone_snow_tex)


## 把整数旋转锚点推给 shader（只改 uniform，不动已烘好的表）。
func _flat_push_anchor() -> void:
	if _ground_mat == null or not _flat_anchor_ready:
		return
	_ground_mat.set_shader_parameter("flat_anchor",
			Vector4(_flat_base_q.x, _flat_base_r.x, _flat_base_q.y, _flat_base_r.y))
	_ground_mat.set_shader_parameter("flat_anchor_o", Vector2(_flat_anchor.x, _flat_anchor.y))


## 手绘颗粒层已从 shader 整个摘除（既无 uniform 声明、也无采样代码），写参数不再有接收方。
## 这个入口与 _ground_paint 档位变量保留，只为让既有切档/探针脚本不报错：档位只记不生效。
func _apply_ground_paint() -> void:
	pass


## 只留生产在跑的那一项：detail_mul（1.75 m / 0.45 m 两层程序噪声的总闸）。
## 细节贴图 / 法线 / 平铺米数三组 uniform 已从 shader 摘除，不再下发。
func _apply_ground_detail() -> void:
	if _ground_mat == null or _no_ground_noise:
		return   # 该开关本来就归零 detail_mul，别在这里把它改回 1
	_ground_mat.set_shader_parameter("detail_mul",
			0.0 if _ground_detail_mode == 2 else 1.0)


# ---------------------------------------------------------------- 接触阴影（A 项）
## 贴地软阴影片：共享一份材质 + 一张 12 边圆盘，逐实例按半径缩放、按地形法线放平。
## 为什么不用 SSAO：半径 1.35 那版实测接触区增量近零（屏幕空间在脚边没有足够样本），
## 卡通做法是一片贴地的软暗斑，代价低、可控，且不依赖深度/法线缓冲。
func _make_contact_shadow_material() -> ShaderMaterial:
	if _contact_shadow_mat != null:
		return _contact_shadow_mat
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;

uniform vec3 shade_color : source_color = vec3(0.055, 0.048, 0.040);
uniform float base_opacity = 0.42;
uniform float core = 0.55;       // 中心实心半径（0~1）：阴影片大部分被物体本体挡住，
                                 // 露在外面的只有 rr 0.5~1 那一圈，核心不收进来就等于没画
uniform float softness = 1.6;    // 外缘软化指数，越大过渡越柔
uniform float shift_mul = 0.30;  // 沿背光方向的偏移（相对半径）
uniform float sun_alpha = 1.0;   // 由日光强度合成：夜里归零，正午最实
uniform vec3 sun_flat = vec3(0.0, 0.0, 1.0);  // 指向太阳的水平方向
uniform float fade_near = 20.0;
uniform float fade_far = 42.0;
// 接触暗接强度乘子（2026-11-12）：1.0 = 现状；只乘 ALPHA，不改半径/偏移/日光。
uniform float strength = 1.0;
// ---- 雪线门（2026-12-06）----
// 雪面上「接地暗盘」不能是暖黑墨片：实拍山脊两侧 34 块 cliff_slab 的暗盘连成两条
// V≈0.45 的暖褐带（暗 4~5 档），把雪线读成两条脏带。雪面改成冷灰蓝的「雪窝」，
// 只暗一档（规格：接地最多暗 1 档）。窗口与地面 shader 的 snow_line_gate 同为 76~102 m。
uniform vec3 snow_shade : source_color = vec3(0.34, 0.39, 0.48);
uniform float snow_opacity = 0.62;
// ---- 实验档：把软圆盘改成「贴地墨环」（接触线方案 3，生产默认关）----
// ring_on = 1 时同一张 MultiMesh 不再铺软影，只在圆盘外缘画一圈墨线。
uniform float ring_on = 0.0;
uniform float ring_in = 0.80;      // 内圈（0~1，相对实例半径）
uniform float ring_out = 0.99;     // 外圈
uniform float ring_shrink = 1.0;   // 整圈半径缩放（树冠尺度的圆盘要收进来才贴树干）
uniform float ring_alpha = 0.86;
uniform vec3 ring_ink = vec3(0.068, 0.052, 0.040);

varying float rr;
varying float sn_k;

void vertex() {
	rr = clamp(length(VERTEX.xz), 0.0, 1.0);
	float r = length(MODEL_MATRIX[0].xyz);
	vec3 vv = VERTEX;
	vv.xz *= mix(1.0, ring_shrink, ring_on);
	vec3 wp = (MODEL_MATRIX * vec4(vv, 1.0)).xyz;
	sn_k = smoothstep(76.0, 102.0, wp.y);
	// 影子往背光侧偏一点：太阳低时偏得多，正午几乎居中。墨环必须同心，所以不偏。
	wp.xz -= sun_flat.xz * (r * shift_mul * (1.0 - ring_on));
	// 远处地形是 LOD 网格（2~4 m 三角），插值面比解析高度高出十几厘米，
	// 阴影片会大半埋进土里。按相机距离补一点抬升（22 m 外 +0.45 m）：
	// 这个距离上的视差不到 3 px，但能把「整片只露一道边」救回来。
	// 8~30 m 那版在 14~20 m 只补 0.02~0.21 m，实测树脚石脚仍是窄弧，所以提前到 6 m 起补。
	float camd = length(wp - INV_VIEW_MATRIX[3].xyz);
	wp += normalize(MODEL_MATRIX[1].xyz) * smoothstep(6.0, 22.0, camd) * 0.45;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(wp, 1.0);
}

void fragment() {
	if (ring_on > 0.5) {
		// 墨环：外缘一圈实线，内外各 1.5% 的软过渡；内圈透明。
		float a = smoothstep(ring_in, ring_in + 0.02, rr)
				* (1.0 - smoothstep(ring_out - 0.02, ring_out, rr));
		ALBEDO = ring_ink;
		ALPHA = clamp(a * ring_alpha, 0.0, 1.0);
		if (ALPHA < 0.05) {
			discard;
		}
	} else {
		float a = pow(1.0 - smoothstep(core, 1.0, rr), softness);
		a *= 1.0 - smoothstep(fade_near, fade_far, length(VERTEX));
		ALBEDO = mix(shade_color, snow_shade, sn_k);
		ALPHA = clamp(a * base_opacity * sun_alpha * strength
			* mix(1.0, snow_opacity, sn_k), 0.0, 1.0);
	}
}
"""
	_contact_shadow_mat = ShaderMaterial.new()
	_contact_shadow_mat.shader = sh
	_contact_shadow_mat.set_shader_parameter("strength", _contact_shadow_strength)
	return _contact_shadow_mat

## 石头专用：共用同一份 shader，只把不透明度和强度提高一档。
## 不能直接改全局 strength —— 树影也跟着变黑，会把整片林下压成墨。
func _rock_shadow_material() -> ShaderMaterial:
	if _rock_shadow_mat != null:
		return _rock_shadow_mat
	var base := _make_contact_shadow_material()
	_rock_shadow_mat = base.duplicate() as ShaderMaterial
	_rock_shadow_mat.set_shader_parameter("base_opacity", 0.56)
	_rock_shadow_mat.set_shader_parameter("strength", 1.35)
	return _rock_shadow_mat


## 草专用接触暗斑（2026-12-04）：共用同一份 shader，只改不透明度与实心半径。
## 逐株暗斑在草丛里会互相叠加，所以不透明度比树/石低一档；实心半径放大到 0.70，
## 草皮盘内部整片压暗、只有外缘软化 —— 连接处读成阴影而不是一圈浮脏。
var _grass_shadow_mat: ShaderMaterial = null
func _grass_shadow_material() -> ShaderMaterial:
	if _grass_shadow_mat != null:
		return _grass_shadow_mat
	var base := _make_contact_shadow_material()
	_grass_shadow_mat = base.duplicate() as ShaderMaterial
	_grass_shadow_mat.set_shader_parameter("base_opacity", _grass_shadow_opacity)
	_grass_shadow_mat.set_shader_parameter("core", _grass_shadow_core)
	_grass_shadow_mat.set_shader_parameter("strength", 1.0)
	return _grass_shadow_mat


func _shadow_disc() -> ArrayMesh:
	if _shadow_disc_mesh != null:
		return _shadow_disc_mesh
	var seg := 12
	var verts := PackedVector3Array()
	var idx := PackedInt32Array()
	verts.append(Vector3.ZERO)
	for i in range(seg + 1):
		var a := TAU * float(i) / float(seg)
		verts.append(Vector3(cos(a), 0.0, sin(a)))
	for i in range(seg):
		idx.append(0)
		idx.append(i + 1)
		idx.append(i + 2)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	_shadow_disc_mesh = m
	return m


## 哪些散布类别需要接触阴影：树/石/灌木/蕨/枯木/采集物。
## 草与花毯（几千丛、55 m 就淡出）不加：脚下一片草叶的影子看不出来，纯加几何。
func _shadow_key_ok(key: String) -> bool:
	if not _contact_shadow:
		return false
	if not key.ends_with("#0"):
		return false   # 同一 GLB 的多个子网格共用一个资源键，只取第 0 片，避免叠影
	var k := key.get_slice("/", 0)
	return k == "trees" or k == "rocks" or k == "shrubs" or k == "ferns" \
			or k == "deadwood" or k == "harvest"


func _shadow_radius(res: String, s: float) -> float:
	var kind := res.get_slice("/", 0)
	var nm := res.get_slice("/", 1).get_slice("#", 0)
	match kind:
		"trees":
			return 1.25 * s
		"rocks":
			# 阴影片半径必须大于石头自身footprint（ROCK_RADIUS），否则整片压在石头底下、
			# 只从石缝里漏几道边。1.75×s 版（core=0.55）实测在小石头旁摊出一块
			# 直径 4 m 的暗斑，读成「石头旁边浮着一团脏」，所以收到 1.45×s：
			# 只留脚下一圈 0.4~0.6 m 的暗边。
			# 2026-11-21：大石（boulder/cliff，footprint 1.2~2.5 m）1.45 仍整片压在石底，
			# 相机看不到任何暗边；按尺寸分两档，大石 1.95、小石 1.45，并把材质单独加深。
			var rr := float(ROCK_RADIUS.get(nm, 0.90))
			return rr * (1.95 if rr >= 1.10 else 1.45) * s
		"shrubs":
			return 0.55 * s
		"ferns":
			return 0.42 * s
		"deadwood":
			return 0.62 * s
		"harvest":
			return 0.30 * s
	return 0.0


## 为一个批次（同一网格、同一区块桶）建一张阴影片 MultiMesh。
func _add_shadow_batch(key: String, group: Array, root: Node3D) -> void:
	var xfs: Array = []
	for rec in group:
		var p: Vector3 = rec["p"]
		xfs.append(_shadow_xf(p.x, p.z, _shadow_radius(key, (rec["s"] as Vector3).x)))
	_build_shadow_mmi(xfs, root, key.get_slice("/", 0))


## 贴地变换：4 点地形高差求法线；沿法线抬高 12 cm 避 z-fighting / LOD 网格误差
## （流式区块是 LOD1，2 m 网格插值出来的面比解析高度高出十几厘米是常态，
##  2.5 cm 会让大片阴影片埋在土里，只剩几道缝）。
func _shadow_xf(x: float, z: float, r: float) -> Transform3D:
	var e := 0.6
	var h := terrain_height_at(x, z)
	var up := Vector3(
			terrain_height_at(x - e, z) - terrain_height_at(x + e, z),
			2.0 * e,
			terrain_height_at(x, z - e) - terrain_height_at(x, z + e)).normalized()
	var fwd := Vector3(0, 0, 1)
	if absf(up.dot(fwd)) > 0.98:
		fwd = Vector3(1, 0, 0)
	var bx := fwd.cross(up).normalized()
	var bz := bx.cross(up).normalized()
	return Transform3D(Basis(bx * r, up * r, bz * r), Vector3(x, h, z) + up * 0.12)


func _build_shadow_mmi(xfs: Array, root: Node3D, hint: String = "") -> void:
	if xfs.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _shadow_disc()
	mm.instance_count = xfs.size()
	var box := AABB()
	for i in range(xfs.size()):
		var xf: Transform3D = xfs[i]
		mm.set_instance_transform(i, xf)
		if i == 0:
			box = AABB(xf.origin, Vector3.ZERO)
		else:
			box = box.expand(xf.origin)
	box = box.grow(2.4)
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = _rock_shadow_material() if hint == "rocks" \
			else (_grass_shadow_material() if hint == "grass" else _make_contact_shadow_material())
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.custom_aabb = box
	# 不要设 visibility_range：Godot 按「节点 AABB 中心」判距离，而这张 MMI 盖的是整个区块
	# （60 m），中心常在 40 m 外，会把脚下的实例一起剔掉。远近淡出改在 shader 里按像素距离做。
	if hint != "":
		mmi.name = "Shadow_" + hint.replace("/", "_").replace("#", "_")
	mmi.visible = _contact_shadow
	root.add_child(mmi)
	_shadow_nodes.append(mmi)
	_shadow_instances += xfs.size()


## 逐实例路径（树/石不走 MultiMesh 批量）的收集口：散布时先把贴地变换记下来，
## 到 _flush_batches 时按类别合成一张 MultiMesh，避免每个物体多一条 draw call。
func _queue_shadow(res: String, x: float, z: float, s: float) -> void:
	var kind := res.get_slice("/", 0)
	if not _shadow_pending.has(kind):
		_shadow_pending[kind] = []
	(_shadow_pending[kind] as Array).append(_shadow_xf(x, z, _shadow_radius(res, s)))


# ==================== 草与地面的接缝（2026-11-12，T-009 V-C 改根部楔） ====================
# 需求：近景 1:1 要读得出「草是插在地里的」，且远近同一解（不许距离淡出）。
# 做法两半，各自独立开关：
#   ① 叶根墨化：草风摆 shader 里按顶点高度把叶根压到墨色（root_ink，0 次额外采样）；
#   ② 根部楔：每株草脚下一块不透明贴地楔（本段，独立 MultiMesh，逐实例块色 V−2）。
# 为什么不用几何描边：草是 ~3.8 万实例的 MultiMesh，给每株加描边 = 几何翻倍。
# T-009 V-C：删除距离淡出/远距抬升；颜色取该块色板 V−2 档（不采样地面）。
var _grass_seam_mat: ShaderMaterial = null
var _seam_col_cache := {}


func _make_grass_seam_material() -> ShaderMaterial:
	if _grass_seam_mat != null:
		return _grass_seam_mat
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode depth_draw_opaque, cull_disabled;

uniform vec3 ink = vec3(0.014, 0.011, 0.008);
uniform float px = 1.5;          // 旧档：按屏幕像素给外缘宽（保留给 A/B，已不参与着色）
uniform float rim_m = 0.064;     // 旧档：外缘墨带宽（米；保留给 A/B，已不参与着色）
uniform float ink_m = 0.064;     // 接触墨核半径（米）：只压在草茎出土那一小块
uniform float wob = 0.12;        // 半径扰动，破完美圆
uniform float lift = 0.03;       // 贴地抬升（米，固定量；不看距离）
// 断弧：把墨核边缘切成 arc_n 段，按逐实例哈希丢掉 arc_break 比例的段。
uniform float arc_break = 0.0;
uniform float arc_n = 7.0;

varying float rr;
varying float vrw;
varying float vang;
varying float vseed;

void vertex() {
	rr = clamp(length(VERTEX.xz), 0.0, 1.0);
	// 圆盘网格没有法线（原本给 unshaded 阴影用）；楔要参与光照，补一条朝上法线。
	NORMAL = vec3(0.0, 1.0, 0.0);
	float ang = atan(VERTEX.z, VERTEX.x);
	vang = ang / 6.2831853 + 0.5;
	vrw = 1.0 + wob * (sin(ang * 3.0 + 1.7) * 0.62 + sin(ang * 5.0 - 0.9) * 0.38);
	vseed = fract(sin(dot(MODEL_MATRIX[3].xz, vec2(12.9898, 78.233))) * 43758.5453);
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 up = normalize(MODEL_MATRIX[1].xyz);
	wp += up * lift;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(wp, 1.0);
}

void fragment() {
	float rn = rr / max(vrw, 0.25);
	// 墨只沿接触线给：以草茎出土点为心的一小块，不沿盘缘走一圈。
	// 沿盘缘那一道在斜视下近侧先入画、远侧被草叶遮住，被拉成月牙 → 读成假投影。
	// 盘面一律用 COLOR（脚下地面块同族同档色），不做任何明度偏移。
	float rw = length(MODEL_MATRIX[0].xyz);
	float core = clamp(ink_m / max(rw, 0.02), 0.02, 0.90);
	float inked = 1.0 - smoothstep(core * 0.35, core, rn);
	if (arc_break > 0.01 && inked > 0.5) {
		float cell = floor(vang * arc_n);
		float h = fract(sin(cell * 12.9898 + vseed * 78.233) * 43758.5453);
		if (h < arc_break) {
			discard;
		}
	}
	// 根部接触盘：盘面 = 该格上屏地面色（含岸带），只把接触点轻压暗一档，
	// 不再混近黑墨色——「草根自带一圈黑/绿」就是它。
	ALBEDO = COLOR.rgb * mix(1.0, 0.70, inked);
	ROUGHNESS = 0.9;
	SPECULAR = 0.0;
}
"""
	_grass_seam_mat = ShaderMaterial.new()
	_grass_seam_mat.shader = sh
	_apply_grass_seam_params()
	return _grass_seam_mat


func _apply_grass_seam_params() -> void:
	if _grass_seam_mat == null:
		return
	_grass_seam_mat.set_shader_parameter("px", _grass_seam_px)
	_grass_seam_mat.set_shader_parameter("rim_m", SEAM_RIM_M)
	_grass_seam_mat.set_shader_parameter("ink_m", SEAM_RIM_M)
	_grass_seam_mat.set_shader_parameter("arc_break", _grass_seam_arc)


## 根部接触盘颜色：与脚下地面块同族同档（0 偏移）——盘面本身不做任何明度偏移，
## 只在草茎出土点留一小块接触墨核（shader 内按 ink_m 给）。
## 旧做法（沿盘缘一圈墨带）在斜视下被拉成月牙，读成假投影，已删除。
func _grass_seam_col(x: float, z: float, h: float = NAN) -> Color:
	# 2026-11-21 三轮：盘面必须跟「上屏地面」同色。GPU 地面在岸线四带里把
	# 水线附近染成泥褐，_pal_col 不含这层 → 泥地上出现绿根盘。
	# 四轮：四带再按离水距离衰减，盘面必须乘同一个衰减，否则远岸的盘又被染黄。
	var hh := ground_h(x, z) if is_nan(h) else h
	var d := _shore_dist_at(x, z)
	var amt := 1.0
	if d >= 0.0:
		amt = 1.0 - clampf(d / SHORE_FADE_M, 0.0, 1.0)
	return _shore_mix(_pal_col(x, z, 0), hh, amt)


## 岸线四带 CPU 同式（shader 7576-7588，shore_on 默认开）：
## 水下→湿泥→干泥→过渡，连续权重。source_color uniform 是 sRGB，转线性后再 mix。
func _shore_mix(c: Color, h: float, mud_mul: float = 1.0) -> Color:
	var k0 := smoothstep(WATER_Y - 0.9, WATER_Y + 0.9, h)
	var k1 := smoothstep(WATER_Y + 0.0, WATER_Y + 1.2, h)
	var k2 := smoothstep(WATER_Y + 2.0, WATER_Y + 3.2, h)
	var tr := k2 * (1.0 - smoothstep(WATER_Y + 2.6, WATER_Y + 5.0, h))
	var out := c.lerp(Color(0.300, 0.260, 0.190).srgb_to_linear(), 0.65 * (1.0 - k0) * mud_mul)
	out = out.lerp(Color(0.239, 0.177, 0.124).srgb_to_linear(), 0.92 * k0 * (1.0 - k1) * mud_mul)
	out = out.lerp(Color(0.327, 0.239, 0.161).srgb_to_linear(), 0.86 * k1 * (1.0 - k2) * mud_mul)
	out = out.lerp(Color(0.378, 0.287, 0.195).srgb_to_linear(), 0.72 * tr * mud_mul)
	return out


## 干泥带权重（岸线四带第三带）：>0.5 读作「泥地」，分布门禁用。
## 2026-11-21 三轮：不能只算 k1*(1-k2) 这条窄带——shader 的第四带（shore_trans，
## W+2.6~W+5.0 m）同样把地面染成泥褐，只算窄带会把 h≈3~4 m 的整圈土黄地判成「可长草」。
## 这里把湿泥/干泥/过渡三带的混色权重一起算，按「上屏有多泥」给连续值。
func _shore_mud_w(h: float) -> float:
	var k0 := smoothstep(WATER_Y - 0.9, WATER_Y + 0.9, h)
	var k1 := smoothstep(WATER_Y + 0.0, WATER_Y + 1.2, h)
	var k2 := smoothstep(WATER_Y + 2.0, WATER_Y + 3.2, h)
	var tr := k2 * (1.0 - smoothstep(WATER_Y + 2.6, WATER_Y + 5.0, h))
	return 0.92 * k0 * (1.0 - k1) + 0.86 * k1 * (1.0 - k2) + 0.72 * tr


## 区块水线距离场：2 m 栅格 + 外扩 10 m（超出 fade 距离就饱和，不需要更远）。
## 只认全局 WATER_Y；景点局部水面本轮仍不覆盖（和 shader 注释同一口径）。
## 距离用两遍 chamfer（正交 1 / 对角 1.414），分辨率 2 m 对 10 m 的淡出来说足够。
func _build_shore_dist(rect: Rect2, verts: PackedVector3Array, np: int,
		st: float, cc: Vector2i) -> void:
	var g0 := rect.position - Vector2(SHORE_GRID_PAD, SHORE_GRID_PAD)
	var g1 := rect.position + rect.size + Vector2(SHORE_GRID_PAD, SHORE_GRID_PAD)
	var gn := int(ceil((g1.x - g0.x) / SHORE_GRID_M)) + 1
	var gm := int(ceil((g1.y - g0.y) / SHORE_GRID_M)) + 1
	var cols := np - 1
	var grid := PackedFloat32Array()
	grid.resize(gn * gm)
	var bud := Time.get_ticks_usec()
	for j in range(gm):
		for i in range(gn):
			var x := g0.x + float(i) * SHORE_GRID_M
			var z := g0.y + float(j) * SHORE_GRID_M
			var hh := 0.0
			var ix := int(roundf((x - rect.position.x) / st))
			var iz := int(roundf((z - rect.position.y) / st))
			if ix >= 0 and ix <= cols and iz >= 0 and iz <= cols:
				hh = verts[iz * np + ix].y
			else:
				hh = ground_h(x, z)
			grid[j * gn + i] = 0.0 if hh <= WATER_Y + 0.04 else 1.0e9
	# 前向
	for j in range(gm):
		for i in range(gn):
			var idx := j * gn + i
			var v := grid[idx]
			if i > 0:
				v = minf(v, grid[idx - 1] + 1.0)
			if j > 0:
				v = minf(v, grid[idx - gn] + 1.0)
				if i > 0:
					v = minf(v, grid[idx - gn - 1] + 1.41421356)
				if i < gn - 1:
					v = minf(v, grid[idx - gn + 1] + 1.41421356)
			grid[idx] = v
	# 后向
	for j in range(gm - 1, -1, -1):
		for i in range(gn - 1, -1, -1):
			var idx := j * gn + i
			var v := grid[idx]
			if i < gn - 1:
				v = minf(v, grid[idx + 1] + 1.0)
			if j < gm - 1:
				v = minf(v, grid[idx + gn] + 1.0)
				if i < gn - 1:
					v = minf(v, grid[idx + gn + 1] + 1.41421356)
				if i > 0:
					v = minf(v, grid[idx + gn - 1] + 1.41421356)
			grid[idx] = v
	for k in range(grid.size()):
		grid[k] = minf(grid[k] * SHORE_GRID_M, 40.0)
	_shore_dist_cache[cc] = {
		"rect": Rect2(g0, g1 - g0), "step": SHORE_GRID_M,
		"gn": gn, "gm": gm, "grid": grid,
	}
	if _shore_dist_cache.size() > 4096:
		_shore_dist_cache.clear()
	if _pf_on:
		_pf["shore_dist"] = Time.get_ticks_usec() - bud


## 从一张距离场字典里双线性取样（米）。
func _shore_grid_at(e: Dictionary, x: float, z: float) -> float:
	var r: Rect2 = e["rect"]
	if x < r.position.x or z < r.position.y \
			or x > r.position.x + r.size.x or z > r.position.y + r.size.y:
		return -1.0
	var step: float = float(e["step"])
	var gn: int = int(e["gn"])
	var gm: int = int(e["gm"])
	var grid: PackedFloat32Array = e["grid"]
	var fx := (x - r.position.x) / step
	var fz := (z - r.position.y) / step
	var i := clampi(int(floorf(fx)), 0, gn - 2)
	var j := clampi(int(floorf(fz)), 0, gm - 2)
	var tx := clampf(fx - float(i), 0.0, 1.0)
	var tz := clampf(fz - float(j), 0.0, 1.0)
	var a := grid[j * gn + i]
	var b := grid[j * gn + i + 1]
	var c2 := grid[(j + 1) * gn + i]
	var d2 := grid[(j + 1) * gn + i + 1]
	return lerpf(lerpf(a, b, tx), lerpf(c2, d2, tx), tz)


## 查区块距离场：先查本块，再查 8 邻块（点常落在块缝外 1~2 m）。
## 返回 -1 = 这一带还没建地形，调用方回退到旧的高度判据。
func _shore_dist_at(x: float, z: float) -> float:
	var c := _chunk_of(Vector3(x, 0.0, z))
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var e: Dictionary = _shore_dist_cache.get(Vector2i(c.x + dx, c.y + dz), {})
			if e.is_empty():
				continue
			var d := _shore_grid_at(e, x, z)
			if d >= 0.0:
				return d
	return -1.0


## 上屏泥权重：距离衰减 × 高度四带。与 shader 的 `1 - COLOR.a` 同一口径。
## 距离未知（未建块）时退回旧的高度判据，宁可保守也不让草落到水里。
func _shore_mud_at(x: float, z: float, h: float) -> float:
	var d := _shore_dist_at(x, z)
	if d < 0.0:
		# 2026-11-21 五轮：邻块还没建时距离未知。旧版直接退回高度四带，
		# 结果 h≈2 m 的低地草在区块边缘全被当成泥滩剃掉（实拍出生点整片
		# 无草就是这个原因）。距离未知时只拦真正贴水线的点：
		# 高于 W+1.2 一律不按泥带处理，水线内仍保守拦。
		if h <= WATER_Y + 1.2:
			return _shore_mud_w(h)
		return 0.0
	return _shore_mud_w(h) * (1.0 - clampf(d / SHORE_FADE_M, 0.0, 1.0))


## 地面色门禁（2026-11-21 三轮，用户：分布不只按群落，还要按地面颜色）：
## ① 岸线干泥带不长草/苔石/苔垫；开阔湿沼族（fam 0）不再是“无树就裸”：
##    四轮后泥带已有离水距离，fam0 只表示湿，出生点低地草甸也被归进 fam0，
##    再按 grove 一刀会把它整片剃空（实拍已复现）。真泥交给 _shore_mud_at 拦。
## ② 裸土/旱黄族（fam 2，地面上屏就是土黄）同样读作「泥地」，不长草。
##    例外只有真正的高山（h>42）与真旱原（barren>0.45）——这两处的草本来就是枯草，
##    若按土黄一刀切会把整片高原/沙盆剃光。注意不能拿「草群落=desert」当例外：
##    草原里的裸土斑 barren 只有 0.15~0.4，也被判成 desert，等于给泥地开后门。
func _ground_veg_ok(x: float, z: float, h: float, grove_q: float, barren: float = 0.0,
		gb: String = "", allow_sand: bool = false) -> bool:
	# 2026-11-23 绿洲岸线：沙原族的 fam5 + 全局水线泥带都会把岸边剃空；
	# 绿洲带内只按本地水位挡水下（水面本身已由 _in_spot_water 拦掉）。
	var os := _oasis_at(x, z)
	if not os.is_empty():
		return h > float(os["y"]) + 0.08
	# 2026-11-21 四轮：不再用「h < 水线+6」一刀切——那条把低地草原/林下也剃光了。
	# 现在泥权重 = 高度四带 × 离水距离衰减：只有真正靠水的岸带才拦，草地离水 10 m
	# 就恢复可长草。
	if _shore_mud_at(x, z, h) > 0.35:
		return false
	var fam := _fam_veg_at(x, z)
	# f5 沙原：默认不长草/蕨/灌；仙人掌那一支由 allow_sand 放行。
	if fam == 5:
		return allow_sand
	# fam0 湿沼/林下：贴水那一圈已被上面挡掉；再要求高于水线 1.2 m，
	# 其余湿草甸/林窗放行，不再按 grove_q 把出生营地整片剃光。
	if fam == 0 and h <= WATER_Y + 1.2:
		return false
	if fam == 2:
		var alpine := h > 42.0
		# 真旱原例外必须带**真实群落**：草原/河滩里 barren 也能偶然 >0.45，
		# 只按干旱度放行会让土黄泥滩上的孤株草成为漏网之鱼（实拍已出现）。
		# 这里再让 `_biome_classify_hs` 复核一次，只有落在旱原区的才放行。
		var dry := gb == "desert" and barren > 0.45 and h <= 42.0 \
				and _biome_classify_hs(x, z, h, 0.0) == "desert"
		if not alpine and not dry:
			return false
	return true


## 苔石/苔垫门禁：比草更严——只认草甸/湿沼族或树冠阴，且不在泥带/沙地。
func _ground_moss_ok(x: float, z: float, h: float, grove_q: float) -> bool:
	if _shore_mud_at(x, z, h) > 0.35:
		return false
	var fam := _fam_at(x, z)
	if fam == 5:
		return false
	return fam == 1 or fam == 3 or grove_q > 0.6


## 草叶反照率 = 与地面同一套 C3b 色板：同族、同块、块色 V 上移 dsteps 档。
## dsteps = +1 → 渲染域约 +0.024（地面 1 档 albedo 0.018）；接触盘用 0（同地面）。
## 注意：返回的是线性反照率，直接进 ALBEDO，不再乘任何全局亮度系数。
var _pal_cache := {}


func _pal_col(x: float, z: float, dsteps: int) -> Color:
	# 族判定要读语义场图；生成期若还没烘过（flat 档首个区块之前就建草）就地补烘，
	# 否则 _zone_family_cpu 只能回 2（土黄），与地面色块对不上。
	if _zone_sem_img == null and _zone_sem > 0:
		_bake_zone_sem()
	var blk := _fix_key_at(x, z)
	var key := "%d|%d" % [int(blk["key"]), dsteps]
	if _pal_cache.has(key):
		return _pal_cache[key]
	var b0: Vector2i = blk["b0"]
	var b1: Vector2i = blk["b1"]
	# 与地面 shader 的 flat_fam 同口径（T-023：f3/f4/f5 按**块心**判族）。
	# zone_sem 关时 zone_family_of 回 -1 → 兜底 1（草甸）。
	var fam: int = 1 if _zone_sem < 0.5 else _flat_fam_cpu(
			Vector2(float(b0.x), float(b0.y)) / float(IFIX),
			Vector2(float(b1.x), float(b1.y)) / float(IFIX))
	if fam < 0:
		fam = 1
	var cxm := float(b0.x + b1.x) * 0.5 / float(IFIX)
	var czm := float(b0.y + b1.y) * 0.5 / float(IFIX)
	var k := _flat_field_k(cxm, czm, fam)
	var klo: int = FLAT_K_LO[fam]
	var hs: Vector2 = FLAT_HS[fam]
	var vv: float = FLAT_O[fam] + FLAT_STEP_V * float(k - klo) \
			+ float(dsteps) * FLAT_STEP_V
	var lin := Color.from_hsv(hs.x / 360.0, hs.y, clampf(vv, 0.02, 0.98)).srgb_to_linear()
	_pal_cache[key] = lin
	return lin


## 草叶颜色（2026-12-02 起）：= **落点所在地面块的最终反照率** × shader 固定系数。
## 同一地面块内所有草实例同色，块边界与地面色块天然重合；不再上移档位、
## 不再按 3 m 格哈希抽样。3 m 粒度现在只用于 shader 里的色相/明度抖动（clump_m）。
func _cluster_col(x: float, z: float) -> Color:
	if not _veg_prof:
		return _cluster_col_impl(x, z)
	var t := Time.get_ticks_usec()
	var c := _cluster_col_impl(x, z)
	_vp["col_us"] = int(_vp["col_us"]) + (Time.get_ticks_usec() - t)
	_vp["col_n"] = int(_vp["col_n"]) + 1
	return c


## 低矮贴地层（A+D）：4 m 丛格哈希，整格同档 —— 逐株随机高度会重新变成高度噪点。
## 2026-12-02 二轮：纯 4 m 独立哈希在近景读成棋盘（每格高矮交替）。
## 改成「8 m 父格成片 + 4 m 子格补点」：父格命中则四格全低（成片草皮），
## 父格未命中再按子格少量补低（边缘不规则）；总占比仍由 _grass_low_frac 控制。
func _grass_low_tier(x: float, z: float) -> bool:
	if _grass_low_frac <= 0.001:
		return false
	var ck := Vector2i(floori(x / _grass_low_cell), floori(z / _grass_low_cell))
	var pk := Vector2i(floori(float(ck.x) * 0.5), floori(float(ck.y) * 0.5))
	if _clump_hash(pk.x, pk.y, 37) < _grass_low_frac * 0.70:
		return true
	return _clump_hash(ck.x, ck.y, 91) < _grass_low_frac * 0.45


func _cluster_col_impl(x: float, z: float) -> Color:
	# 2026-12-02 用户口径：草色 = **当地地面最终反照率** × 固定系数（系数在 shader）。
	# 地面 shader 的最终 albedo 并不等于 `_pal_col`：它还要过 palette_snap 0.6、
	# 32 m 花纹层和 11 色生存色板的收敛。
	# 2026-12-04「解决建模与地面割裂」：漏算了 ground_sat —— 地面是
	# `mix(vec3(luma), albc, ground_sat) * ground_lum`，v_pal 只乘亮度没去饱和，
	# 草因此比地面更鲜绿（实测草丛 S 明显高于地面）。这里补上同一层去饱和。
	# dsteps 固定 0：不上下移档、不按格哈希抽样、不以 3 m 格心代替落点。
	var bind := _ground_lum * GROUND_SNAP_GAIN
	var c := _pal_col(x, z, 0)
	var luma := c.r * 0.299 + c.g * 0.587 + c.b * 0.114
	var gs := _ground_sat
	return Color(lerpf(luma, c.r, gs) * bind, lerpf(luma, c.g, gs) * bind,
			lerpf(luma, c.b, gs) * bind, 1.0)


## 走色板簇色的草种：六个草地键。蕨/花毯/菌（grass/fungus_*）与 K10 缝草
## （grass/seam3d，自带深色）不在内——它们不是「草地绿」，不能套这套色阶。
func _is_pal_grass(res: String) -> bool:
	if not res.begins_with("grass/"):
		return false
	return not (res.begins_with("grass/fungus_") or res.begins_with("grass/seam3d"))


## 团簇分布（T-009 V⑥ 第三轮）：团心密、团边疏、团间留空。
## 结构是位置的纯函数——整数团格 + 哈希，不含 rng 序列、机位、加载顺序、视距。
## 尺度按 30 m 的 fp 反算：fp = 935.3/30 = 31.2 px/m，团径 ≈ 6.1 m → 190 px，
## 团心距 10 m → 312 px，团间净空 ≈ 3.9 m → 122 px；80 m 处 fp 11.7，
## 仍有 71 px 团径 / 46 px 净空，不会退化成均匀碎点。
const CLUMP_CELL := 10.0       # 团格边长（米）：一团一格，格内抖动团心
const CLUMP_R := 3.5           # 团半径（米）：外缘权重归零 → 典型直径 7 m
const CLUMP_R_JIT := 0.30      # 团半径抖动 ±30%（团有大有小，但都是位置函数）
# 团内加密倍率：v9 及以前「团间留空」靠它补总量（40）；v10（2026-11-18）团权加了
# 0.45 底盘、草改为均匀铺开，单丛株数大幅回落——40 → 12（× lerpf(0.55,1,cw) ≈ 7~12）。
var _clump_boost := 12.0
var _clump_cache := {}


## 只读访问器：探针要按生产团格反算团径/间距，避免两边各写一份常数。
func clump_cell_m() -> float:
	return CLUMP_CELL


func _clump_hash(gx: int, gz: int, salt: int) -> float:
	var h := (gx * 73856093) ^ (gz * 19349663) ^ (salt * 83492791)
	h = (h ^ (h >> 13)) * 1274126177
	h = h ^ (h >> 16)
	return float(absi(h) % 1000003) / 1000003.0


## 团格所属地面族（0 泥 / 1 草 / 2 土）：落点/苔石门禁用旧族，草色由 _pal_col 走新族。
func _fam_at(x: float, z: float) -> int:
	if _zone_sem_img == null and _zone_sem > 0:
		_bake_zone_sem()
	if _zone_sem < 0.5:
		return 1
	var blk := _fix_key_at(x, z)
	var b0: Vector2i = blk["b0"]
	var b1: Vector2i = blk["b1"]
	var f := _flat_fam_cpu(
			Vector2(float(b0.x), float(b0.y)) / float(IFIX),
			Vector2(float(b1.x), float(b1.y)) / float(IFIX), true)
	return f if f >= 0 else 1


## 植被落点门禁专用族：沿用改色前的 f0 判据。
## 2026-11-21 八轮：地面把低地草甸从 f0 改判 f1 后，`_ground_veg_ok` 跟着变，
## 出生点区块树数 41→36。视觉族与落点族从此分开：上屏用新族，树/草位置仍按旧族。
func _fam_veg_at(x: float, z: float) -> int:
	if _zone_sem_img == null and _zone_sem > 0:
		_bake_zone_sem()
	if _zone_sem < 0.5:
		return 1
	var blk := _fix_key_at(x, z)
	var b0: Vector2i = blk["b0"]
	var b1: Vector2i = blk["b1"]
	var f := _flat_fam_cpu(
			Vector2(float(b0.x), float(b0.y)) / float(IFIX),
			Vector2(float(b1.x), float(b1.y)) / float(IFIX), true)
	return f if f >= 0 else 1


func _clump_at(gx: int, gz: int) -> Dictionary:
	var key := Vector2i(gx, gz)
	if _clump_cache.has(key):
		return _clump_cache[key]
	# 团心在格内试 5 个哈希候选，优先落到草族块（0 泥 / 1 草 / 2 土）。
	# 全不是草族时用第一个候选并缩半径、降强度——团心倾向草族，但不跨族硬搬。
	# 候选全部来自整数格哈希，仍是位置的纯函数。
	var best_p := Vector2.ZERO
	var fam := -1
	for k in range(5):
		var cx := (float(gx) + 0.10 + 0.80 * _clump_hash(gx, gz, 11 + k * 7)) * CLUMP_CELL
		var cz := (float(gz) + 0.10 + 0.80 * _clump_hash(gx, gz, 23 + k * 7)) * CLUMP_CELL
		var f := _fam_at(cx, cz)
		if k == 0:
			best_p = Vector2(cx, cz)
			fam = f
		if f == 1:
			best_p = Vector2(cx, cz)
			fam = 1
			break
	var r := CLUMP_R * (1.0 - CLUMP_R_JIT + 2.0 * CLUMP_R_JIT * _clump_hash(gx, gz, 37))
	var s := 1.0
	if fam != 1:
		r *= 0.62
		s = 0.55
	var c := {"p": best_p, "r": r, "s": s, "fam": fam}
	_clump_cache[key] = c
	return c


## 某点的团权重 [0,1]：团心 1、团缘 0、团间恒 0。取 3×3 邻格最大（团可能跨格）。
func _clump_w(x: float, z: float) -> float:
	if not _veg_prof:
		return _clump_w_impl(x, z)
	var t := Time.get_ticks_usec()
	var r := _clump_w_impl(x, z)
	_vp["clump_us"] = int(_vp["clump_us"]) + (Time.get_ticks_usec() - t)
	_vp["clump_n"] = int(_vp["clump_n"]) + 1
	return r


func _clump_w_impl(x: float, z: float) -> float:
	var gx := int(floor(x / CLUMP_CELL))
	var gz := int(floor(z / CLUMP_CELL))
	var best := 0.0
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var c := _clump_at(gx + dx, gz + dz)
			var p: Vector2 = c["p"]
			var r: float = c["r"]
			var d := Vector2(x - p.x, z - p.y).length()
			if d >= r:
				continue
			var w := (1.0 - smoothstep(r * 0.35, r, d)) * float(c["s"])
			if w > best:
				best = w
	return best


## 某点的团权重（团格缓存版）：与 _clump_w_impl 逐位同值，只是把那 9 次 _clump_at
## 字典查询按「该点所属团格」缓存成扁平数组（px,pz,r,s × 9），逐株只做浮点运算。
## 缓存由调用方按一次建块持有（区块内复用，块结束自然丢弃），不跨块累积。
func _clump_w_nb(x: float, z: float, cache: Dictionary) -> float:
	var _t := Time.get_ticks_usec() if _veg_prof else 0
	var gx := int(floor(x / CLUMP_CELL))
	var gz := int(floor(z / CLUMP_CELL))
	var key := Vector2i(gx, gz)
	var nb: PackedFloat64Array = cache.get(key, PackedFloat64Array())
	if nb.is_empty():
		nb.resize(36)
		var i := 0
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				var c := _clump_at(gx + dx, gz + dz)
				var p: Vector2 = c["p"]
				nb[i] = p.x
				nb[i + 1] = p.y
				nb[i + 2] = float(c["r"])
				nb[i + 3] = float(c["s"])
				i += 4
		cache[key] = nb
	var best := 0.0
	for i in range(0, 36, 4):
		var r := nb[i + 2]
		var d := Vector2(x - nb[i], z - nb[i + 1]).length()
		if d >= r:
			continue
		var w := (1.0 - smoothstep(r * 0.35, r, d)) * nb[i + 3]
		if w > best:
			best = w
	if _veg_prof:
		_vp["clump_us"] = int(_vp["clump_us"]) + (Time.get_ticks_usec() - _t)
		_vp["clump_n"] = int(_vp["clump_n"]) + 1
	return best


## 根部楔的贴地基底：与 _shadow_xf 同口径求地形法线（e=0.25 四向差分）。
## 拆出来是为了按团广播：同一格内所有株共用一次采样，逐株只差位移与半径。
func _seam_basis_at(x: float, z: float) -> Basis:
	var e := 0.25
	var up := Vector3(
			terrain_height_at(x - e, z) - terrain_height_at(x + e, z),
			2.0 * e,
			terrain_height_at(x, z - e) - terrain_height_at(x, z + e)).normalized()
	var fwd := Vector3(0, 0, 1)
	if absf(up.dot(fwd)) > 0.98:
		fwd = Vector3(1, 0, 0)
	var bx := fwd.cross(up).normalized()
	var bz := bx.cross(up).normalized()
	return Basis(bx, up, bz)


func _grass_seam_xf(x: float, z: float, r: float, h0: float = NAN) -> Transform3D:
	# 抬升固定 3 cm（shader 内），不按距离补抬升（T-009 V-C 清距离项）。
	var h := terrain_height_at(x, z) if is_nan(h0) else h0
	var bs := _seam_basis_at(x, z)
	return Transform3D(Basis(bs.x * r, bs.y * r, bs.z * r), Vector3(x, h, z))


func _build_grass_seam(xfs: Array, cols: Array, root: Node3D) -> void:
	if xfs.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = _shadow_disc()
	mm.instance_count = xfs.size()
	var box := AABB()
	for i in range(xfs.size()):
		var xf: Transform3D = xfs[i]
		mm.set_instance_transform(i, xf)
		mm.set_instance_color(i, cols[i] if i < cols.size() else Color(0.3, 0.36, 0.24))
		if i == 0:
			box = AABB(xf.origin, Vector3.ZERO)
		else:
			box = box.expand(xf.origin)
	box = box.grow(2.0)
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "GrassSeam"
	mmi.multimesh = mm
	mmi.material_override = _make_grass_seam_material()
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.custom_aabb = box
	mmi.visible = _grass_seam
	root.add_child(mmi)
	_grass_seam_nodes.append(mmi)


## A/B 开关：草根墨化强度（0 = 关）。
func set_grass_root_ink(v: float, h: float = -1.0, hard: float = -1.0,
		mul: float = -1.0) -> void:
	_grass_root_ink = clampf(v, 0.0, 1.0)
	if h >= 0.0:
		_grass_root_h = clampf(h, 0.02, 1.60)
	if hard >= 0.0:
		_grass_root_hard = clampf(hard, 0.0, 1.0)
	if mul >= 0.0:
		_grass_root_mul = clampf(mul, 0.0, 1.0)
	for m in _grass_mats:
		if m != null:
			(m as ShaderMaterial).set_shader_parameter("root_ink", _grass_root_ink)
			(m as ShaderMaterial).set_shader_parameter("root_h", _grass_root_h)
			(m as ShaderMaterial).set_shader_parameter("root_hard", _grass_root_hard)
			(m as ShaderMaterial).set_shader_parameter("root_mul", _grass_root_mul)


## A/B 开关：断弧比例（0 = 闭合圆环；0.45 = 不规则弧）。纯材质参数，不用重建区块。
func set_grass_seam_arc(v: float) -> void:
	_grass_seam_arc = clampf(v, 0.0, 0.95)
	_apply_grass_seam_params()


## A/B 开关：地面侧根部楔。和 _contour_ink 完全独立。
## mode/alpha 只为旧探针签名兼容保留，楔恒为不透明块色（无 alpha、无距离项）。
func set_grass_seam(on: bool, mode: float = -1.0, alpha: float = -1.0,
		px: float = -1.0) -> void:
	_grass_seam = on
	if px > 0.0:
		_grass_seam_px = clampf(px, 0.5, 5.0)
	_apply_grass_seam_params()
	var alive: Array = []
	for n in _grass_seam_nodes:
		if is_instance_valid(n):
			(n as MultiMeshInstance3D).visible = on
			alive.append(n)
	_grass_seam_nodes = alive



## 阴影随光照：太阳越低影子越长越虚，正午短而实；夜里 sun_alpha 归零。
## 同时维护 K12 层叠板的太阳高度衰减 zone_slab_sun（没有接触阴影材质时也要更新）。
# ---- 角色脚下接触阴影（2026-11-18 美观指导 6）----
# 道具/树/石的接触阴影走 MultiMesh 批；角色是唯一持续运动的主体，
# 单独一个小四边形 + 径向软阴影 shader，位置每帧贴地（ground_h 纯函数，代价可忽略）。
var _player_shadow: MeshInstance3D = null
var _player_shadow_mat: ShaderMaterial = null

func _update_player_shadow() -> void:
	var pn := get_node_or_null("Player") as Node3D
	if pn == null or not is_instance_valid(pn):
		if _player_shadow != null:
			_player_shadow.visible = false
		return
	if _player_shadow == null:
		var quad := QuadMesh.new()
		quad.size = Vector2(1.5, 1.5)
		_player_shadow = MeshInstance3D.new()
		_player_shadow.mesh = quad
		_player_shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_player_shadow.extra_cull_margin = 64.0
		var sh := Shader.new()
		sh.code = """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;
uniform vec3 shade_color : source_color = vec3(0.055, 0.048, 0.040);
uniform float base_opacity : hint_range(0.0, 1.0) = 0.40;
varying float rr;
void vertex() {
	rr = clamp(length(VERTEX.xy), 0.0, 1.0);
}
void fragment() {
	float a = pow(1.0 - smoothstep(0.28, 1.0, rr), 1.6);
	ALBEDO = shade_color;
	ALPHA = clamp(a * base_opacity, 0.0, 1.0);
}
"""
		_player_shadow_mat = ShaderMaterial.new()
		_player_shadow_mat.shader = sh
		_player_shadow.material_override = _player_shadow_mat
		_world_add(_player_shadow)
	var gp := pn.global_position
	# QuadMesh 面朝 +Z，转 -90° 放平贴地；抬 0.06 m 防 z-fighting，缓坡上略悬浮可接受
	_player_shadow.global_position = Vector3(gp.x, ground_h(gp.x, gp.z) + 0.06, gp.z)
	_player_shadow.rotation = Vector3(-PI / 2.0, 0.0, 0.0)
	_player_shadow.visible = true

func _update_contact_shadow_light() -> void:
	# 远景树的手动雾色/相机位（缺陷 5）：雾色随昼夜/天气逐帧变，必须跟着推。
	if _far_tree_mat is ShaderMaterial:
		var sm := _far_tree_mat as ShaderMaterial
		var cam := get_viewport().get_camera_3d()
		if cam != null:
			sm.set_shader_parameter("cam_pos", cam.global_position)
		var we := get_node_or_null("WorldEnvironment") as WorldEnvironment
		if we != null and we.environment != null:
			sm.set_shader_parameter("haze_col", we.environment.fog_light_color)
			sm.set_shader_parameter("haze_end", (we.environment.fog_depth_end + 120.0) if we.environment.fog_enabled else 420.0)
			sm.set_shader_parameter("haze_max", 0.85 if we.environment.fog_enabled else 0.0)
	var sun := get_node_or_null("Sun") as DirectionalLight3D
	if sun == null:
		var par := get_parent()
		if par != null:
			sun = par.get_node_or_null("Sun") as DirectionalLight3D
	var to_sun := Vector3.UP
	var elev := PI * 0.5
	if sun != null:
		to_sun = sun.global_transform.basis.z.normalized()
		elev = asin(clampf(to_sun.y, -1.0, 1.0))
	# 叶背透光的昼夜系数（2026-11-20）：太阳越高给得越足；太阳落到地平线下只留 0.18 底，
	# 免得夜里的树冠变成「自发光的绿块」。只在变化超阈值时推给全部树材质（避免逐帧写 uniform）。
	var day_f := clampf((sin(elev) + 0.04) / 0.62, 0.18, 1.0)
	if absf(day_f - _veg_fill_day) > 0.02:
		_veg_fill_day = day_f
		for tm in _tree_wind_mats.values():
			if tm is ShaderMaterial:
				(tm as ShaderMaterial).set_shader_parameter("fill_day", _veg_fill_day)
		# 岩石暖底走同一个昼夜系数：夜里的石头只剩一点轮廓光，
		# 不压下去就会变成「暗场里自己发亮的石头」。
		for rm in _rock_mats:
			if rm is ShaderMaterial:
				(rm as ShaderMaterial).set_shader_parameter("day", _veg_fill_day)
	# K12 层叠板：倾角按太阳高度衰减。本场景正午实测太阳高度约 61°（sin 0.877），
	# 傍晚 t=0.74 约 10°（sin 0.18）。线性收、留 0.18 底——背光侧不掉成黑沟。
	if _ground_mat != null:
		var sdec := clampf(sin(maxf(elev, 0.0)) / 0.877, 0.18, 1.0)
		if absf(sdec - _zone_slab_sun) > 0.002:
			_zone_slab_sun = sdec
			_ground_mat.set_shader_parameter("zone_slab_sun", _zone_slab_sun)
	if _contact_shadow_mat == null or sun == null:
		if _contact_shadow_mat != null:
			_contact_shadow_mat.set_shader_parameter("strength", _contact_shadow_strength)
		return
	var e := clampf(sun.light_energy, 0.0, 3.0)
	# 投影侧光能走 DayNight 的死区缓存：只有累计变化 >0.10 才换值，
	# 天气/云层的微小抖动不会让贴地影子逐帧浓淡跳变。光照本体不变。
	var dn := get_node_or_null("DayNight")
	if dn != null and dn.has_method("shadow_light_energy"):
		e = clampf(dn.call("shadow_light_energy"), 0.0, 3.0)
	var stretch := clampf(0.45 / maxf(tan(maxf(elev, 0.15)), 0.15), 0.10, 1.20)
	var alpha := clampf(e / 1.2, 0.0, 1.15)
	if absf(alpha - _shadow_alpha) > 0.006:
		_shadow_alpha = alpha
		_contact_shadow_mat.set_shader_parameter("sun_alpha", alpha)
		if _rock_shadow_mat != null:
			_rock_shadow_mat.set_shader_parameter("sun_alpha", alpha)
	if absf(stretch - _shadow_stretch) > 0.030:
		_shadow_stretch = stretch
		_contact_shadow_mat.set_shader_parameter("shift_mul", stretch * 0.20)
		if _rock_shadow_mat != null:
			_rock_shadow_mat.set_shader_parameter("shift_mul", stretch * 0.20)
	_contact_shadow_mat.set_shader_parameter("sun_flat", Vector3(to_sun.x, 0.0, to_sun.z))
	_contact_shadow_mat.set_shader_parameter("strength", _contact_shadow_strength)
	if _rock_shadow_mat != null:
		_rock_shadow_mat.set_shader_parameter("sun_flat", Vector3(to_sun.x, 0.0, to_sun.z))
		_rock_shadow_mat.set_shader_parameter("strength", 1.35)


## A/B 开关：接触阴影（关 = 一键回退，节点只是隐藏，不再新建）
func set_contact_shadow(on: bool) -> void:
	_contact_shadow = on
	var alive: Array = []
	for n in _shadow_nodes:
		if is_instance_valid(n):
			(n as Node3D).visible = on
			alive.append(n)
	_shadow_nodes = alive


## 实验档（接触线方案 3）：把同一批软圆盘改成贴地墨环。
## 只改着色，不新建几何；shrink 用来把树冠尺度的圆盘收回到树干附近。
func set_contact_shadow_ring(on: bool, shrink: float = 0.28) -> void:
	var m := _make_contact_shadow_material()
	m.set_shader_parameter("ring_on", 1.0 if on else 0.0)
	m.set_shader_parameter("ring_shrink", clampf(shrink, 0.05, 1.0))


## 地形轮廓线档位已彻底移除：shader 侧的曲率代理线与 ink_* uniform 全部删除。
## 入口留空壳，只为旧探针 call() 时不报「方法不存在」。
func set_contour_ink(on: bool) -> void:
	pass


## A/B 开关：地表四层（关 = 回到「8 m 颗粒 + 两层法线」旧画面）。
## 注意：逐顶点辅助场只在区块烘焙时写，运行期改这个开关只影响之后新装的区块；
## 已装区块的 UV/UV2 仍在，但 ground_layers=0 时整段权重归零，所以画面立即回退。
func set_ground_layers(on: bool) -> void:
	_ground_layers = on
	_aux_on = on
	if _ground_mat != null:
		_ground_mat.set_shader_parameter("ground_layers", 1.0 if on else 0.0)


## 出图用：四层逐项单选（位掩码 1/4/8/16，29 = 全开；bit 2 落叶已退役）
func set_ground_layer_bits(bits: int) -> void:
	_ground_layer_bits = clampi(bits, 0, 31)
	if _ground_mat != null:
		_ground_mat.set_shader_parameter("layer_bits", float(_ground_layer_bits))


## 地面三层（苔藓 / 坑洼压痕 / 草皮块）统一强度。1.0 = 收一档后的默认；
## 1.45 ≈ 收档前的旧强度（--ground-gain=1.45 一键回退）。泥地权重不受影响。
func set_ground_gain(v: float) -> void:
	_ground_gain = clampf(v, 0.2, 2.5)
	if _ground_mat != null:
		_ground_mat.set_shader_parameter("layer_gain", _ground_gain)


## A/B 开关：草的配色（反照率 -12% + 饱和度封顶 0.32）
func set_grass_look(on: bool) -> void:
	_grass_look = on
	var lum := _grass_look_lum if on else 1.0
	var sat := _grass_look_sat if on else -1.0
	for m in _grass_mats:
		var mm := m as ShaderMaterial
		if is_instance_valid(mm):
			mm.set_shader_parameter("grass_lum", lum)
			mm.set_shader_parameter("grass_sat", sat)


## A/B 开关：草减密（只影响之后新装的区块；已撒的草不会重撒）。
## 一键回退：--grass-thin=0 或调 set_grass_thin(false) 后重开。
func set_grass_thin(on: bool) -> void:
	_grass_thin = on


## 草的季节色 + 逐实例色相开关（2026-11-10 E 项）。--grass-color=0 一键回退。
## 回退后回到旧观感：干草常驻金色、没有逐株色相抖动（season_f 仍会写，但 shader 不看）。
func set_grass_color(on: bool) -> void:
	_grass_color = on
	for m in _grass_mats:
		if m != null:
			m.set_shader_parameter("grass_hue", 1.0 if on else 0.0)

var _water_mat: ShaderMaterial = null
var _water_fixed_mat: ShaderMaterial = null
var _oasis_grass_mat: StandardMaterial3D = null

## 单实例高草没有 INSTANCE_CUSTOM，原草 shader 的 abs_pal 分支会把缺省 0 当成黑色；
## 节点路径拿不到逐实例色，所以绿洲岸线高草改挂一张朴素的双面草绿材质。
func _oasis_grass_node_material() -> StandardMaterial3D:
	if _oasis_grass_mat != null:
		return _oasis_grass_mat
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.30, 0.50, 0.18)
	m.roughness = 1.0
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.vertex_color_use_as_albedo = false
	m.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	_oasis_grass_mat = m
	return m

## 固定小水体（绿洲/水井）的独立水材质：
## 默认河水材质为了远景不糊成白斑，深水色压得很黑；一汪 12 m 的湖在盆底
## 只有环境光，照这个色号就成了一块黑玻璃。这里提亮深浅两色、降一点不透明度，
## 再给固定水体加一层很轻的自发光，保证绿洲在阴影里也读得出「水」而不是「洞」。
func _make_fixed_water_material() -> ShaderMaterial:
	if _water_fixed_mat != null:
		return _water_fixed_mat
	var base := _make_water_material()
	var sh := Shader.new()
	sh.code = base.shader.code.replace("ALBEDO = alb;", "ALBEDO = alb;\n\tEMISSION = alb * 0.18;").replace("SPECULAR = 0.18;", "SPECULAR = 0.0;").replace("ROUGHNESS = mix(0.40, 0.26, fres);", "ROUGHNESS = 0.85;")
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("shallow_color", Color(0.24, 0.50, 0.50))
	m.set_shader_parameter("deep_color", Color(0.10, 0.28, 0.30))
	m.set_shader_parameter("base_alpha", 0.82)
	m.set_shader_parameter("wave_scale", 0.55)
	m.set_shader_parameter("wave_height", 0.05)
	m.set_shader_parameter("normal_strength", 0.24)
	_water_fixed_mat = m
	return m

func _make_water_material() -> ShaderMaterial:
	# 同 _make_tree_wind_material：每块都新建 ShaderMaterial 会让着色器重复编译。
	# 各区块的水面参数一致（河流蜿蜒常量相同），共用一份没有副作用。
	if _water_mat != null:
		return _water_mat
	var sh := Shader.new()
	sh.code = """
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
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("river_zc", (RIVER_Z0 + RIVER_Z1) * 0.5)
	m.set_shader_parameter("river_half", RIVER_HALF)
	m.set_shader_parameter("mez_a", RIVER_MEANDER_A)
	m.set_shader_parameter("mez_b", RIVER_MEANDER_B)
	m.set_shader_parameter("mez_f1", RIVER_MEANDER_F1)
	m.set_shader_parameter("mez_f2", RIVER_MEANDER_F2)
	m.set_shader_parameter("shore2_on", 1.0 if _terrain_stage >= 2 else 0.0)
	_water_mat = m
	return m

func _build_terrain() -> void:
	var verts := PackedVector3Array()
	var cols := PackedColorArray()
	var half := SIZE / 2.0
	for iz in range(N + 1):
		for ix in range(N + 1):
			var x := -half + ix * STEP
			var z := -half + iz * STEP
			var h := ground_h(x, z)
			verts.append(Vector3(x, h, z))
			cols.append(_ground_color(x, z, h))
	_terrain_finish(verts, cols)

## 分帧版：按行切片填顶点，ASYNC_TERRAIN_ROWS 行让出一帧## 顶点/颜色的计算顺序与同步版逐点一致（同一 seed 结果相同），只是中间插了 yield## 注意：填充循环必须内联在本函数里。PackedVector3Array 是写时复制，
## 把它当参数传helper append，每次都会整份复15 批就变成 O(n^2)## 实测地形阶段197 ms 涨到 2,400 ms
func _build_terrain_async() -> void:
	var verts := PackedVector3Array()
	var cols := PackedColorArray()
	var half := SIZE / 2.0
	# 8 行一实测仍会顶出长帧（terrain 相位 61 ms），降到 4 行
	var step_rows := 4
	var iz := 0
	while iz < N + 1:
		var stop: int = mini(iz + step_rows, N + 1)
		for rz in range(iz, stop):
			for ix in range(N + 1):
				var x := -half + ix * STEP
				var z := -half + rz * STEP
				var h := ground_h(x, z)
				verts.append(Vector3(x, h, z))
				cols.append(_ground_color(x, z, h))
		iz = stop
		if iz < N + 1:
			await get_tree().process_frame
	_terrain_finish(verts, cols)

## 索引 / 法线 / 网格 / 碰撞。这一块仍是原子的，但换掉了最贵的一步：
## 碰撞体从 trimesh8,800 三角）改HeightMapShape3D（N+1 x N+1 高度图）## 建形状的耗时随三角数线降到"随格点数线，且物理查询更快
func _terrain_finish(verts: PackedVector3Array, cols: PackedColorArray,
		cell_n: int = N, parent: Node = null,
		norms: PackedVector3Array = PackedVector3Array(),
		crev: PackedFloat32Array = PackedFloat32Array(),
		aux: PackedVector3Array = PackedVector3Array(),
		step: float = STEP) -> void:
	# 摊帧：索法线/归一化三段各 1.4~2.9 万次迭代，一口气跑完是实61 ms 的单
	# 尖峰（terrain 相位）。这里按按块让出；_in_async=false（同步路径）时判据恒假
	# 不挂起，结果与改前逐位一致
	# cell_n = 每边格子数：整图模式是 N，流式区块模式是 CHUNK / STEP。
	# parent 非空时挂到该节点下（区块容器），否则挂到 World 自身。
	var dst: Node = self if parent == null else parent
	var fslice := Time.get_ticks_usec()
	var p2i := fslice
	var facc := 0
	var idx := PackedInt32Array()
	for iz in range(cell_n):
		for ix in range(cell_n):
			var a := iz * (cell_n + 1) + ix
			var b := a + 1
			var c := a + (cell_n + 1)
			var d := c + 1
			idx.append_array(PackedInt32Array([a, b, c, b, d, c]))
		if _in_async and (Time.get_ticks_usec() - fslice) >= _budget_us:
			await get_tree().process_frame
			fslice = Time.get_ticks_usec()
			_budget_frames += 1
	_p2("E1 索引构建", p2i, "tris=%d" % (cell_n * cell_n * 2))
	var normals := PackedVector3Array()
	if norms.size() == verts.size():
		# 调用方给了「解析法线」（区块模式用 ground_h 中心差分算出来的）：
		# 相邻两个区块在共享的边界格点上算出的是同一个法线，于是块缝两侧的着色
		# 完全一致，不会出现一条笔直的明暗接缝。
		normals = norms
	else:
		normals.resize(verts.size())
		normals.fill(Vector3.ZERO)
		for i in range(0, idx.size(), 3):
			var n: Vector3 = (verts[idx[i + 2]] - verts[idx[i]]).cross(
					verts[idx[i + 1]] - verts[idx[i]]).normalized()
			for j in range(3):
				var vi := idx[i + j]
				normals[vi] = normals[vi] + n
			facc += 1
			if _in_async and (facc & 2047) == 0 \
					and (Time.get_ticks_usec() - fslice) >= _budget_us:
				await get_tree().process_frame
				fslice = Time.get_ticks_usec()
				_budget_frames += 1
		facc = 0
		for i in normals.size():
			normals[i] = normals[i].normalized()
			facc += 1
			if _in_async and (facc & 2047) == 0 \
					and (Time.get_ticks_usec() - fslice) >= _budget_us:
				await get_tree().process_frame
				fslice = Time.get_ticks_usec()
				_budget_frames += 1
	# 地面平滑（wild2）：这里原本对台缘顶点做「解析法线硬切」，让梯田立面像一堵墙。
	# 但梯田已经不存在了（地形改成连续 fBm），硬切只会在连续坡面上留下一圈折痕——
	# 用户看到的就是"地面不平滑"。现在全部沿用上面的邻面平均法线，曲面自然过渡。
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = normals
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_INDEX] = idx
	var p2u := Time.get_ticks_usec()
	if crev.size() == verts.size():
		# 地面轮廓线的曲率场（B 项）：只走高 4 字节/顶点，GPU 端等值线连续、无导数噪声。
		# 整图模式（--no-stream/--selftest）不传这张表，UV2 缺省为 0 ⇒ 那里不画线。
		# 2026-11-10 C 项：UV2=(crev, wet)，UV=(canopy, rock) —— 四层贴图的逐顶点辅助场。
		# 地面 shader 不采样任何 UV 贴图（细节贴图走世界 XZ），所以这两条 UV 不会打架；
		# 代价是 +8 B/顶点（此前只有 UV2 的 8 B）。
		var uv2 := PackedVector2Array()
		var uvt := PackedVector2Array()
		uv2.resize(verts.size())
		uvt.resize(verts.size())
		var has_aux: bool = aux.size() == verts.size()
		for i in verts.size():
			if has_aux:
				uv2[i] = Vector2(crev[i], aux[i].x)
				uvt[i] = Vector2(aux[i].y, aux[i].z)
			else:
				uv2[i] = Vector2(crev[i], 0.0)
				uvt[i] = Vector2.ZERO
		arr[Mesh.ARRAY_TEX_UV2] = uv2
		arr[Mesh.ARRAY_TEX_UV] = uvt
	_p2("E2 UV2/UV 组装", p2u)
	var p2m := Time.get_ticks_usec()
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	_p2("E3 ArrayMesh.add_surface", p2m)
	var p2mat := Time.get_ticks_usec()
	var mat_was_cached := _ground_mat != null
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _make_ground_material()
	_apply_cold_uniforms(mi.material_override)
	_p2("E4 地面材质（首次含贴图/着色器创建）", p2mat,
			"cached_before=%s" % str(mat_was_cached))
	# 区块地形打标记：远环壳升级到全细节时要把 2 m 粗网格换回 1 m，
	# 只有带这个标记的两个节点（网格 + 碰撞体）允许被替换。
	if parent != null:
		mi.set_meta(&"chunk_terrain", true)
	var p2add := Time.get_ticks_usec()
	dst.add_child(mi)
	_p2("E5 挂地形网格", p2add)
	var body := StaticBody3D.new()
	if parent != null:
		body.set_meta(&"chunk_terrain", true)
	var p2s := Time.get_ticks_usec()
	var cs := CollisionShape3D.new()
	cs.shape = _make_terrain_shape(verts, cell_n)
	_p2("E6 碰撞高度图", p2s)
	# HeightMapShape3D 的格距固1 m，我们的地形格距STEP，所以按 XZ 缩放补齐
	# 只缩XZ（Y 保持 1），静态体上这种做法没有物理代价
	# lod=1 的粗网格同样走这条：步长 2 m 就是 XZ 缩放 2，高度图本身不关心间距。
	cs.scale = Vector3(step, 1.0, step)
	body.add_child(cs)
	# HeightMapShape3D 永远以「碰撞节点原点」为中心、跨度 ±(np-1)/2 米。
	# 整图模式 np = N+1 = 241 → 跨 ±120 m，恰好与 SIZE=240 对齐，所以一直没暴露；
	# 流式区块模式 np = 61 → 只跨 ±30 m，而区块容器保持在原点、顶点用的是世界坐标，
	# 于是 9 个区块的碰撞体全叠在世界原点那个 60×60 m 的方块里：
	# 玩家走出 ±30 m 就踩不到地面 → 一直坠落 → is_on_floor() 恒 false
	# → 走路动画不切、姿态分支不生效（用户反馈的「关节不动、姿态没用」）。
	# 区块模式把碰撞体平移到本块中心。视觉网格不动（仍是容器下的世界坐标顶点）。
	if parent != null:
		body.position = Vector3(
				verts[0].x + float(cell_n) * step * 0.5, 0.0,
				verts[0].z + float(cell_n) * step * 0.5)
	var p2b2 := Time.get_ticks_usec()
	dst.add_child(body)
	_p2("E7 挂碰撞体", p2b2)

## 地形碰撞：HeightMapShape3D 只接x 方向连续的高度数组，
## 我们的网格本来就(N+1)x(N+1) 规则格点，直接按行展平即可## 注意 HeightMapShape3D 的间距是固定1 m，所以把 STEP 放进节点transform
func _make_terrain_shape(verts: PackedVector3Array, cell_n: int = N) -> Shape3D:
	var hm := HeightMapShape3D.new()
	var np := cell_n + 1
	hm.map_width = np
	hm.map_depth = np
	var data := PackedFloat32Array()
	data.resize(np * np)
	for iz in range(np):
		for ix in range(np):
			data[iz * np + ix] = verts[iz * np + ix].y
	hm.map_data = data
	return hm

## 距最近一级台地边界的距离与方向（0 = 正在边界上）## 用于给「立面」和「立面脚下的接触阴影」上—低多边形梯田能不能读出来## 一半靠这两条带子：亮石+ 墙脚一道暗线，读作"有厚度的## 只有亮带没有暗线，就变成"一条浅色小（实modlens 就是这么读的）## 返回 (距离, 是否在下低侧)。低= z 比边界大（朝镜头方向逐级下降）
## 返回 (z 方向落差, 是否上沿)，改用瞬时高差而非分档边界距离
func _band_edge_dz(x: float, z: float) -> Vector2:
	var e := 1.6
	var dh := ground_h(x, z - e) - ground_h(x, z + e)
	return Vector2(absf(dh), 1.0 if dh > 0.0 else 0.0)

## 该顶点是否站在台缘上=台面内部=台缘顶点）## 为什么不能只看坡度：地形网格 STEP = 2 m BAND_RAMP = 0.6 m## 立面比一格还—网格顶点全部落在台面上，坡度采样几乎0## 立面本身只是"上排顶点 下排顶点"那一quad 的线性插值，
## 两端点若都是草色，整片立面就被插值成草色渐变，认不出来## 所以用**邻格落差**判：相邻一行（STEP）的台面高度与自己不同，
## 就说明自己这一行是立面的上沿或下沿 给石色，那个 quad 整片变石色，
## 俯视下就是一道清楚的挡土墙
func _riser_amount(x: float, z: float) -> float:
	# 只看坡度：陡处就是岩壁与断崖，不再依赖 z 分档
	return smoothstep(0.80, 1.45, _slope_tan(x, z))

# ---------------------------------------------------------------- 季节
# 四季不是「换一套贴图」，而是对同一份基色做**分级**（grade）：
# 地面顶点色与资产顶点色都按夏/绿为基准烘焙，季节只在上屏前做一次色相/明度变换。
# 这样换季不需要重新生成世界（生成一次要 3.4 秒），而且能**连续过渡**。
#
# 季节用连续量 season_f 表示：0..1 春 / 1..2 夏 / 2..3 秋 / 3..4 冬，
# 小数部分是「两季之间的插值」。day_night.gd 按游戏内日期推进它。
const SEASON_NAMES := ["spring", "summer", "autumn", "winter"]
var season_f := 1.0                # 默认夏（= 烘焙基线，不改观感）
var _season_applied := -1.0        # 上次应用到场景的 season_f（避免每帧重复遍历）
var _ground_mat: ShaderMaterial = null   # 全场共用的地形材质（季节 uniform 写在这里）
var _season_mat_base := {}         # 「meshid:surface」-> 原始 albedo_color（染色必须可逆）
var _season_mat_orig := {}         # 「meshid:surface」-> 原始 Material
var _season_snow_shader: Shader = null


# 取某一季的「纯」地面分级（不做插值）
func _season_grade_idx(idx: int, c: Color, h: float) -> Color:
	match idx % 4:
		0:
			# 春：嫩绿。橄榄往黄绿推、整体抬亮、略降饱和（新芽没有老叶那么沉）
			c = c.lerp(Color(0.470, 0.588, 0.262), 0.34)
			c = c.lightened(0.055)
			c = c.lerp(Color(0.560, 0.640, 0.318), 0.10)
		1:
			# 夏：现值。一切基线都是按夏烘焙的
			pass
		2:
			# 秋：琥珀。绿往橙褐拉，高处更黄（枯草先黄），低处只微黄（沟底还湿）
			var t: float = clampf(0.30 + h * 0.055, 0.30, 0.86)
			c = c.lerp(Color(0.622, 0.424, 0.168), 0.30 + t * 0.34)
			c = c.lerp(Color(0.702, 0.512, 0.208), smoothstep(4.0, 11.0, h) * 0.30)
			c = c.darkened(0.03)
		3:
			# 冬：雪。不是把地面涂白，而是「高处积雪、低处冻土」
			var snow: float = smoothstep(2.6, 7.2, h)
			c = c.lerp(Color(0.428, 0.412, 0.378), 0.62)
			c = c.lerp(Color(0.842, 0.868, 0.902), snow * 0.86)
	return c


# 地面分级（带两季插值）
func _season_grade(c: Color, h: float) -> Color:
	var a := int(floor(season_f))
	var f: float = season_f - float(a)
	var ca := _season_grade_idx(a, c, h)
	if f <= 0.001:
		return ca
	return ca.lerp(_season_grade_idx(a + 1, c, h), f)


# 某一季的纯资产色调
func _season_tint_idx(idx: int) -> Color:
	match idx % 4:
		0:
			return Color(1.06, 1.10, 0.96)   # 春：略亮、偏黄绿
		1:
			return Color(1.0, 1.0, 1.0)      # 夏：不变
		2:
			return Color(1.16, 0.92, 0.62)   # 秋：暖琥珀（绿→黄褐）
		_:
			return Color(0.92, 0.96, 1.06)   # 冬：冷、发白


# 资产分级：albedo_color 的乘算色（与顶点色相乘）
func _season_asset_tint() -> Color:
	var a := int(floor(season_f))
	var f: float = season_f - float(a)
	var ta := _season_tint_idx(a)
	if f <= 0.001:
		return ta
	return ta.lerp(_season_tint_idx(a + 1), f)


# 积雪权重：冬为 1、夏为 0，春秋之间渐变
func _season_snow() -> float:
	# 雪窗=[2.8,4.0)：冬内渐显，冬末全盖；f<2.8（春夏秋）一律 0。
	# 教训：环形距离写法在 f=0（春）算出 d=0.5 → 全图积雪——春是冬的邻居，环距最小！
	# 预览锚点 f=n+0.5：spring=0.5/summer=1.5/autumn=2.5 全部 <2.8，无雪。
	if season_f < 2.8:
		return 0.0
	return smoothstep(2.8, 3.2, season_f)

func _season_fog_color() -> Color:
	var cols := [Color(0.80, 0.82, 0.74), Color(0.80, 0.75, 0.66),
		Color(0.82, 0.74, 0.60), Color(0.76, 0.80, 0.86)]
	var a := int(floor(season_f))
	var f: float = season_f - float(a)
	var ca: Color = cols[a % 4]
	if f <= 0.001:
		return ca
	return ca.lerp(cols[(a + 1) % 4], f)


# 积雪 shader：顶点色 * 季节色，再按世界法线朝上程度混白。
# 为什么不给每棵树做「雪顶几何」：树有 156 棵、每棵 500 面，做变体要多 8 万面，
# 且换季要重建世界（3.4 秒）。用 shader 按法线混白，视觉上就是雪落在朝上的面。
func _snow_shader() -> Shader:
	if _season_snow_shader == null:
		var sh := Shader.new()
		sh.code = """
shader_type spatial;
render_mode cull_back, diffuse_lambert;

uniform vec3 tint : source_color = vec3(1.0);
uniform float snow_amt = 0.0;
uniform vec3 snow_color : source_color = vec3(0.86, 0.89, 0.93);

varying vec3 wnorm;

void vertex() {
	wnorm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 base = COLOR.rgb * tint;
	// 越朝上越容易积雪
	float up = clamp(wnorm.y, 0.0, 1.0);
	float s = smoothstep(0.30, 0.92, up) * snow_amt;
	ALBEDO = mix(base, snow_color, clamp(s, 0.0, 0.92));
	ROUGHNESS = mix(1.0, 0.72, s);
	SPECULAR = 0.05;
}
"""
		_season_snow_shader = sh
	return _season_snow_shader


func set_season_f(v: float) -> void:
	season_f = fmod(fmod(v, 4.0) + 4.0, 4.0)
	# 地形是共用 ShaderMaterial：季节写 uniform 即全场生效，
	# 已建好的区块也会立刻换季（顶点色烘焙期不再固化季节）。
	if _ground_mat != null:
		_ground_mat.set_shader_parameter("season_f", season_f)
	# 草的季节色（E 项）：草材质是每档一份，逐份写 uniform。已建好的草丛当帧换季。
	for m in _grass_mats:
		if m != null:
			m.set_shader_parameter("season_f", season_f)


func season_name() -> String:
	return SEASON_NAMES[int(floor(season_f)) % 4]


# 把季节「上屏」：资产材质 + 雾色。可逆——每次都从记录的原始色重算。
func _apply_season_to_scene(subtree: Node = null, include_children := true) -> void:
	# 生成未完成时 mesh 树不完整，染了也是白染（还每帧刷日志）；等 _finish_generation 再来。
	# subtree 非空 = 流式模式给「刚建好的那个区块」补染色：不做整图的跳过判断，
	# 也不再重复设雾（雾是全场一份，整图那次已经设好）。
	var region := subtree != null
	if not region:
		if not _gen_done:
			return
		if absf(season_f - _season_applied) < 0.0005:
			return
		_season_applied = season_f
	var src: Node = self if subtree == null else subtree
	var tint: Color = _season_asset_tint()
	var snow: float = _season_snow()
	var tinted := 0
	var snowed := 0
	var meshes: Array = []
	# subtree 传单个 MeshInstance3D 时 find_children 不含它自己；补上自身，
	# 这样流式补细节可以按「顶层子节点」一块块染，而不是整块 30 ms 一次染完。
	if src is MeshInstance3D and (src as MeshInstance3D).mesh != null:
		meshes.append((src as MeshInstance3D).mesh)
	if src is MultiMeshInstance3D:
		var smm := (src as MultiMeshInstance3D).multimesh
		if smm != null and smm.mesh != null:
			meshes.append(smm.mesh)
	if include_children:
		for mi in src.find_children("*", "MeshInstance3D", true, false):
			var m := (mi as MeshInstance3D).mesh
			if m != null:
				meshes.append(m)
		for mmi in src.find_children("*", "MultiMeshInstance3D", true, false):
			var mm := (mmi as MultiMeshInstance3D).multimesh
			if mm != null and mm.mesh != null:
				meshes.append(mm.mesh)

	for mesh in meshes:
		var mid: int = (mesh as Mesh).get_instance_id()
		for si in range((mesh as Mesh).get_surface_count()):
			var key := "%d:%d" % [mid, si]
			var mat: Material = (mesh as Mesh).surface_get_material(si)
			if not _season_mat_orig.has(key):
				_season_mat_orig[key] = mat
			var orig: Material = _season_mat_orig[key]
			# 岩石的解析噪声材质不是 StandardMaterial3D：季节色走 uniform，
			# 雪盖也内置在同一个 shader 里（不再换成 _snow_shader，避免丢噪声）。
			if orig is ShaderMaterial and orig.has_meta("terrain_noise_rock"):
				if orig != mat:
					(mesh as Mesh).surface_set_material(si, orig)
				var rm := orig as ShaderMaterial
				rm.set_shader_parameter("season_tint", Vector3(tint.r, tint.g, tint.b))
				rm.set_shader_parameter("snow_amt", snow)
				tinted += 1
				continue
			if not (orig is StandardMaterial3D):
				continue
			if orig != mat:
				(mesh as Mesh).surface_set_material(si, orig)
			var sm := orig as StandardMaterial3D
			if not _season_mat_base.has(key):
				_season_mat_base[key] = sm.albedo_color
			var basec: Color = _season_mat_base[key]
			if snow > 0.02:
				var smat := ShaderMaterial.new()
				smat.shader = _snow_shader()
				smat.set_shader_parameter("tint",
					Color(basec.r * tint.r, basec.g * tint.g, basec.b * tint.b))
				smat.set_shader_parameter("snow_amt", snow)
				(mesh as Mesh).surface_set_material(si, smat)
				snowed += 1
			else:
				sm.albedo_color = Color(basec.r * tint.r, basec.g * tint.g, basec.b * tint.b)
				tinted += 1
	# 区块补染：只染资产色，雾是全场一份、整图那次已经设过
	if region:
		return
	# 雾色 / 雪雾浓度
	_apply_season_fog()
	print("[world][season] %s (f=%.2f) 染色 %d 积雪 %d" % [season_name(), season_f, tinted, snowed])

## 雾色 / 雪雾浓度（全场一份）。从 _apply_season_to_scene 拆出来，让
## 「按块跨帧染色」的启动路径也能在全部染完后统一设一次，而不是每块重复设。
func _apply_season_fog() -> void:
	var snow := _season_snow()
	var env: Environment = null
	var root := get_tree().current_scene
	if root != null:
		for e in root.find_children("*", "WorldEnvironment", true, false):
			env = (e as WorldEnvironment).environment
			break
	if env != null:
		env.fog_light_color = _season_fog_color()
		env.fog_density = 0.006 + snow * 0.0045

## 流式区块专用：按顶层子节点分批染季节色，每 4 ms 让一帧。
## 整块一次 _apply_season_to_scene(root) 在补细节/新建块末尾会吃 30~50 ms CPU，
## 且发生在 _stream_busy=false 之后，直接变成玩家可见的 50 ms 尖峰。
func _apply_season_to_chunk(root: Node) -> void:
	_slice_phase = "季节"
	var t0 := Time.get_ticks_usec()
	# 不能先 find_children 扫全块：一个大区块有上千个节点，单是递归收集就要 30 ms。
	# 改成显式栈，一次处理一个节点，边遍历边染色，按 4 ms 让帧。
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is MeshInstance3D or node is MultiMeshInstance3D:
			_apply_season_to_scene(node, false)
		for ch in node.get_children():
			stack.append(ch)
		if Time.get_ticks_usec() - t0 >= 4000:
			t0 = Time.get_ticks_usec()
			await get_tree().process_frame
			if not is_inside_tree() or not is_instance_valid(root):
				return
	_slice_phase = ""


# ---- 地面配色候选（2026-11-05）----
# 每套都按同一组「功能层」给色：洼地湿苔 / 主草甸 / 高地枯草 / 干草大斑 / 深苔大斑 /
# 陡坡露土 / 林下变暗 / 湿泥 / 泥滩 / 泥→草过渡 / 水下。
# 用途：--palette=N 启动换色做同机位截图对比；默认索引见 _palette_idx 注释。
const GROUND_PALETTES := [
	{  # A 现有黄绿草甸（原配色，作为基准）
		"lo": Color(0.196, 0.262, 0.150),
		"md": Color(0.402, 0.448, 0.196),
		"hi": Color(0.560, 0.492, 0.262),
		"dry": Color(0.512, 0.452, 0.232),
		"deep": Color(0.176, 0.252, 0.140),
		"slope": Color(0.372, 0.318, 0.226),
		"forest": Color(0.150, 0.226, 0.118),
		"mud_wet": Color(0.196, 0.145, 0.102),
		"mud_dry": Color(0.268, 0.196, 0.132),
		"mud_trans": Color(0.310, 0.235, 0.160),
		"underwater": Color(0.130, 0.180, 0.190),
	},
	{  # B 冷绿苔原：蓝绿相，低饱和，阴影偏青
		"lo": Color(0.150, 0.235, 0.180),
		"md": Color(0.300, 0.420, 0.290),
		"hi": Color(0.395, 0.455, 0.360),
		"dry": Color(0.400, 0.430, 0.330),
		"deep": Color(0.120, 0.205, 0.165),
		"slope": Color(0.330, 0.320, 0.285),
		"forest": Color(0.110, 0.190, 0.150),
		"mud_wet": Color(0.150, 0.135, 0.120),
		"mud_dry": Color(0.235, 0.205, 0.170),
		"mud_trans": Color(0.265, 0.245, 0.210),
		"underwater": Color(0.105, 0.160, 0.180),
	},
	{  # C 暖秋荒原：黄褐主调，高地更干
		"lo": Color(0.215, 0.220, 0.130),
		"md": Color(0.430, 0.395, 0.190),
		"hi": Color(0.610, 0.500, 0.270),
		"dry": Color(0.585, 0.470, 0.250),
		"deep": Color(0.190, 0.205, 0.115),
		"slope": Color(0.420, 0.330, 0.215),
		"forest": Color(0.175, 0.205, 0.100),
		"mud_wet": Color(0.230, 0.160, 0.100),
		"mud_dry": Color(0.320, 0.225, 0.140),
		"mud_trans": Color(0.360, 0.265, 0.175),
		"underwater": Color(0.135, 0.175, 0.185),
	},
	{  # D 灰绿高对比：深苔更暗、高地更亮，块与块分得开
		# 2026-11-08 配色统一：只动明度/饱和度，不动色相与分层逻辑。
		# 深苔/林地/水下三档原来 V 只有 0.095~0.150（低于整体亮度 15%），
		# 近景读成黑洞；岸带 mud 三档 V 0.17~0.29、S 0.32~0.36，10~20 m 宽的一条
		# 深棕泥把水岸和草地割成两个色域。统一抬到 V 0.20~0.38、S≤0.34，
		# 与植被同一明度带（0.40~0.53）。
		"lo": Color(0.195, 0.210, 0.185),
		"md": Color(0.360, 0.385, 0.300),
		"hi": Color(0.535, 0.520, 0.415),
		"dry": Color(0.500, 0.470, 0.360),
		"deep": Color(0.180, 0.200, 0.175),
		"slope": Color(0.375, 0.345, 0.300),
		"forest": Color(0.175, 0.200, 0.170),
		"mud_wet": Color(0.252, 0.215, 0.180),
		"mud_dry": Color(0.342, 0.298, 0.245),
		"mud_trans": Color(0.388, 0.343, 0.286),
		"underwater": Color(0.155, 0.195, 0.200),
	},
	{  # E 明快插画：绿更亮更饱和，但仍压住高光不发光
		"lo": Color(0.210, 0.330, 0.170),
		"md": Color(0.430, 0.530, 0.245),
		"hi": Color(0.690, 0.590, 0.300),
		"dry": Color(0.640, 0.530, 0.265),
		"deep": Color(0.185, 0.290, 0.150),
		"slope": Color(0.470, 0.380, 0.260),
		"forest": Color(0.175, 0.300, 0.150),
		"mud_wet": Color(0.245, 0.175, 0.115),
		"mud_dry": Color(0.330, 0.240, 0.155),
		"mud_trans": Color(0.380, 0.290, 0.195),
		"underwater": Color(0.145, 0.205, 0.215),
	},
	{  # F 温带生存：低饱和苔绿 + 湿土 + 灰岩，明度拉开但不发荧光（2026-11-22）
		# 目标不是「更暗」，而是把 A/E 的荧光黄绿和 D 的灰橄榄各收一半：
		# 草甸读绿、洼地读苔、坡脚读土、高处读枯草，四档色相在同一 70~100° 带内，
		# 只靠明度与少量暖度分开。高饱和只留给可交互物（果/火/蘑菇），地面不抢戏。
		# 2026-12-04 用户口径「地面使用真实感配色」：草地色相从 H62（偏黄的浅黄绿）
		# 挪到真实草地的 H85~95、更饱和；明度由 ground_lum 单独压（2.30 → 1.35），
		# 地面 p50 从 V0.667 落到 V≈0.50。枯草/土/泥保持原色相（它们本来就该黄/褐）。
		"lo": Color(0.226, 0.300, 0.162),      # 湿苔洼地（H92 S0.46 V0.30）
		"md": Color(0.345, 0.450, 0.225),      # 草甸主色（H88 S0.50 V0.45）
		"hi": Color(0.522, 0.498, 0.353),      # 高地枯草（灰稻草，不亮黄）
		"dry": Color(0.451, 0.420, 0.290),     # 干草/旱原
		"deep": Color(0.147, 0.200, 0.120),    # 林下最暗档（H100 S0.40 V0.20）
		"slope": Color(0.404, 0.341, 0.263),   # 露土（冷褐，不橙）
		"forest": Color(0.181, 0.240, 0.139),  # 林地（H95 S0.42 V0.24）
		"mud_wet": Color(0.227, 0.176, 0.137),
		"mud_dry": Color(0.329, 0.263, 0.200),
		"mud_trans": Color(0.424, 0.349, 0.271),
		"underwater": Color(0.165, 0.224, 0.216),
	},
]

func _ground_color(x: float, z: float, h: float, slope_in: float = -1.0) -> Color:
	# ---- 地面配色（方案 B2：地图色块，2026-11-03 用户拍板 B+C）----
	# 9 层减到 5 层：海拔3档 + 52m大干湿斑 + 陡坡露土 + 林地变暗 + 水下/岸线。
	# 每层阈值拉开（宽 smoothstep / 大块 if），块界硬，色相集中两个系统（绿/黄）。
	var pal: Dictionary = GROUND_PALETTES[clampi(_palette_idx, 0, GROUND_PALETTES.size() - 1)]
	# 干盆归一化半径（沙/旱原共用）：放在这里，后面沙色和旱原色都要用。
	var dt_s := _desert_t(x, z) if _desert_on else 9.0
	# 海拔色阶（2026-11-06 改）：原来满量程只有 14.4 m，于是 12 m 以上就是枯草色，
	# 一座 90 m 的主脉整片读成「干草黄」。现在把量程拉到 55 m：
	#   0~15 m 湿苔→草甸、15~35 m 草甸、38 m 以上才转枯草、55 m 以上才站稳枯草。
	# 也就是说「黄」不再是「比水面高十几米」的同义词，而是真正的高地/干斑。
	var hn: float = clampf((h + 2.8) / 55.0, 0.0, 1.0)
	var lo: Color = pal["lo"]   # 湿苔（洼地）
	var md: Color = pal["md"]   # 草甸（主色）
	var hi: Color = pal["hi"]   # 枯草（高地）
	var col: Color = lo.lerp(md, smoothstep(0.02, 0.16, hn))
	col = col.lerp(hi, smoothstep(0.70, 1.02, hn))
	# wp 仍用于沙丘的明暗跳变，但不再决定草色（草色改由 wet 推导）。
	var wp: float = _n_big.get_noise_2d(x * 0.6 + 37.0, z * 0.6 + 91.0) * 0.5 + 0.5
	# 陡坡露土（功能层：哪里能爬）；区块网格会把坡度一起传进来，省两次 ground_h
	var st := slope_in if slope_in >= 0.0 else _slope_tan(x, z)
	# ---- 草色（2026-11-06）：wet + alt + slope + 优势树种 ----
	# 湿→深绿、干→黄绿、高→枯黄；林下再压暗。只用既有 pal 色板，不新增大色块。
	var sdeg := rad_to_deg(atan(st))
	var wet_h := _quick_wet(x, z, h, sdeg)
	var soil_h := pow(clampf(1.0 - sdeg / 40.0, 0.0, 1.0), 1.2)
	var dens := _tree_density_from(wet_h, soil_h, sdeg, h,
		_forest_density_factor(_forest_cell(x, z)))
	# 2026-11-22：林下不再按优势树种给地面掺叶色，省掉每顶点一次 _dominant_tree 查询。
	# 叶色由落叶/草层模型承担，地面只保留冷苔绿。
	# 地表四层的逐顶点辅助场（2026-11-10 C 项）：只写 UV/UV2，不参与顶点色，
	# 所以顶点色与改前逐位一致。湿/树冠密度本来就在这条路径里算好了，不额外采样；
	# 石根（_rock_mask）只在开层时算，关层时整段为 0，用来测生成耗时差。
	_aux_wet = wet_h
	# 沙面没有水膜：把湿辅助场压下去，否则 shader 的湿泥/苔藓四层会在沙丘上
	# 铺出一块块深色「湿斑」（实拍沙盆里那一片黑斑就是它）。
	if dt_s < 1.02:
		_aux_wet = minf(_aux_wet, 0.22)
	elif dt_s < 1.74:
		# 旱原也没有水膜：泥/苔藓四层在干草原上只会读出「下过雨的烂地」。
		_aux_wet = minf(_aux_wet, 0.30)
	# 树冠密度场实测中位 ≈ 0.093（60 m 网格），除 0.30 时中位只有 0.31，
	# 苔藓的门槛 0.34~0.58 几乎永远进不去。改除 0.20：中位 ≈ 0.47，
	# 林下满额、林缘渐隐，苔藓层才有落脚点（落叶层退役后这个场仍被苔藓用）。
	_aux_canopy = clampf(dens / 0.20, 0.0, 1.0)
	_aux_rock = clampf((_rock_mask(x, z) - 0.12) / 2.0, 0.0, 1.0) if _aux_on else 0.0
	var alt_k := smoothstep(16.0, 68.0, h)
	col = col.lerp(pal["deep"], smoothstep(0.50, 0.92, wet_h) * (1.0 - alt_k * 0.55) * 0.62 * _dbg_wet_tint)
	col = col.lerp(pal["dry"], (1.0 - smoothstep(0.22, 0.52, wet_h)) * (1.0 - alt_k * 0.65) * 0.55 * _dbg_wet_tint)
	col = col.lerp(pal["hi"], smoothstep(0.45, 1.0, alt_k) * 0.45 * _dbg_altk_tint)
	# 旱原色（2026-11-21 四轮）：盆缘 t 1.0~1.9 不能和草原一样绿——旱原是枯草/干土，
	# 不是「少一点的草原」。这里把顶点色往枯草档（pal.hi）拉，沙漠核心另由沙色覆盖。
	if dt_s >= 1.0 and dt_s < 1.74:
		var sw := smoothstep(1.0, 1.10, dt_s) * (1.0 - smoothstep(1.58, 1.74, dt_s))
		col = col.lerp(pal["hi"].lerp(pal["dry"], 0.35), sw * 0.62)
	col = col.lerp(pal["slope"], smoothstep(0.30, 0.62, st) * 0.45 * _dbg_slope_tint)
	# 林下压暗：连续林密度 + 优势树种（阔叶/樱/针叶各自的落叶色）
	# 2026-11-22 生存配色：地面不再掺树种叶色。旧版把阔叶/桦的暖褐叶色混进林下，
	# 大片林窗一读就是「泥褐色迷彩」；现在只用冷苔绿压暗，叶色交给真实的落叶/草层模型。
	var fk := smoothstep(0.012, 0.075, dens)
	if fk > 0.002:
		col = col.lerp(pal["forest"], fk * 0.42 * _dbg_fk_mul)
	# ---- 大地貌配色（2026-11-06）：沙漠 / 山岩 / 雪线 ----
	# 放在林地之后：沙地必须是沙色，不能被「林团变暗」压成墨绿斑。
	# 放在水岸判定之前：河滩/湖岸的泥带照旧压在沙色上。
	var mk := _macro_masks(x, z)
	# 主脉强度：噪声山系在主脉身上已让位（_mtn_amt），但主脉自己也是一座山。
	# 取两者的大值当「山感」——主脉恰好落在噪声山系之外时，否则会被染成绿丘。
	var spv := _spine(x, z)
	var spr := clampf(spv.x / SPINE_H, 0.0, 1.0)
	var mtn_amt := _mtn_amt(x, z, mk)
	var mxc := maxf(mtn_amt, spr)
	# 2026-11-21 四轮：沙色不能只认 `mk.z`。实测解析干盆的盆底 `mk.z` 常为 0，
	# 于是沙丘有几何、顶点色却还是草/土——用户看到的就是「土黄旱原」。
	# 这里把解析干盆核心（t<1.02）也当沙源，和 f5 沙族/沙掩膜同一口径。
	if mk.z > 0.004 or dt_s < 1.06:
		# 沙：偏灰的浅暖沙，不是高饱和亮黄——和抹茶绿、雾蓝保持同一明度带。
		# 两个色相只在暖度上差一点，靠大斑（wp）跳，避免整片沙漠读成一块塑料。
		var sand := Color(0.755, 0.700, 0.610).lerp(
			Color(0.870, 0.830, 0.750), smoothstep(0.30, 0.72, wp))
		# 砾石滩：沙丘之间的粗砂/碎石，深一档，沙漠才有「地」而不是「布」
		if _n_m25 != null:
			var gv := smoothstep(0.10, 0.62,
				_n_m25.get_noise_2d(x * 1.7 + 23.0, z * 1.7 - 41.0))
			sand = sand.lerp(Color(0.548, 0.502, 0.428), gv * 0.35)
		# 沙丘相位着色：与 _macro_apply 的 46 m 不对称锯齿同源。
		# 迎风坡受光、落沙面背光——只在几何上做起伏，远看仍是一片平板；
		# 把明暗画进顶点色，二十米外也能读出「一道一道的沙丘」。
		if _n_dune2 != null:
			var wob := _n_dune2.get_noise_2d(x, z) * 13.0
			var f := fposmod(((x * 0.82 + z * 0.57) + wob) / 46.0, 1.0)
			var prof := smoothstep(0.0, 0.80, f) * (1.0 - smoothstep(0.86, 1.0, f))
			# 落沙面（f 0.86→1.0）本身就有法线明暗，顶点色只补一点点，
			# 压太重会变成一道道黑沟（像裂谷，不像落沙面）。
			var k := lerpf(0.86, 1.10, prof) - smoothstep(0.86, 1.0, f) * 0.05
			sand = Color(sand.r * k, sand.g * k, sand.b * k)
		var sm := smoothstep(0.05, 0.42, mk.z)
		if dt_s < 1.06:
			sm = maxf(sm, 1.0 - smoothstep(0.94, 1.06, dt_s))
		col = col.lerp(sand, sm)
	# 雪线权重（2026-12-06 提前到函数外层：台地/峡谷/收口三处都要用）。
	var sn_line_k := smoothstep(76.0, 102.0, h) * 0.85
	if mxc > 0.004:
		# 山岩：冷灰偏蓝，明度随海拔升。低处先混一点土黄碎石坡（与草地的过渡），
		# 高处才是干净的石色——先「融进地形」，再「立起来」。
		# 色相比沙冷一档：否则暖光下一整座山会被读成「浅米色沙堆」。
		var rock := Color(0.282, 0.298, 0.312).lerp(
			Color(0.468, 0.492, 0.520), smoothstep(20.0, 60.0, h))
		rock = rock.lerp(Color(0.352, 0.326, 0.262),
			(1.0 - smoothstep(14.0, 34.0, h)) * 0.55)
		# 地层暗带：与地形的 12 m 台阶同周期，远看是水平岩层线
		var fh := fposmod(h, 12.0) / 12.0
		rock = rock.lerp(Color(0.252, 0.252, 0.245), smoothstep(0.55, 0.95, fh) * 0.55)
		# 山岩从 18 m 才真正开始铺：8 m 就出岩会把山脚也涂成灰的，
		# 整座山看上去像「草地被铲掉了一层」。18~40 m 是「林下露石」的过渡带。
		# 2026-11-22 生存配色：再叠一道「陡坡/高山」门。旧式只按高度+山系强度，
		# 结果 20~30 m 的缓坡林地被染成大片土褐，远看像整片山体滑坡；
		# 现在只有陡坡（16°以上）或真正的高处才露岩，缓坡仍归草/苔。
		var rock_gate := maxf(smoothstep(46.0, 66.0, h), smoothstep(0.16, 0.38, st))
		col = col.lerp(rock, smoothstep(18.0, 40.0, h) * smoothstep(0.04, 0.42, mxc) \
			* _dbg_rock_mul * rock_gate)
		# 雪线抬到 76 m：60~76 m 仍是灰岩，山腰才读成「石头」；
		# 太早转白整座山会像一座浅米色沙丘（这是上一版最像沙的原因）。
		col = col.lerp(Color(0.822, 0.842, 0.870), sn_line_k)
	# ---- 台地配色：层状砂岩，每一级台面一个色阶 ----
	# 台面高度是 MESA_BAND 的整倍数（_macro_apply 吸附出来的），所以 h 直接就是
	# 「第几层」的编号。按层给色，侧看是一层一层，俯视是一整块同色的桌子。
	# 判据必须与几何同源：山系强度扣掉主脉让位、高度扣掉主脉抬起。
	# 否则主脉坡面会被染成一圈「没有几何支撑」的砂岩台面（实测是一条土黄色条带）。
	var ma := _mesa_amt(x, z, h - spv.x, Vector3(mtn_amt, mk.y, mk.z))
	if ma > 0.004:
		var lv := floorf(h / MESA_BAND)
		var tone := 0.5 + 0.5 * sin(lv * 2.1)
		var mesa := Color(0.470, 0.428, 0.360).lerp(
			Color(0.585, 0.525, 0.430), clampf(tone, 0.0, 1.0))
		mesa = mesa.lerp(Color(0.540, 0.462, 0.370), smoothstep(22.0, 60.0, h) * 0.35)
		col = col.lerp(mesa, ma * 0.88)
	# ---- 峡谷配色：裸岩谷壁 + 两岸等距竖槽 ----
	# 槽是「山被切开时留下的关节」：每 10 m 一道，两岸相位对齐。
	# 顶点色做竖槽而不是挖几何，是因为几何槽在 2 m 网格上会碎成锯齿；
	# 顶点色在侧光下读得出一条条竖向暗带，且不影响碰撞与寻路。
	if _n_canyon != null and mk.x > 0.02:
		var cl := _canyon_line(x, z)
		if cl > 0.004:
			# 2026-11-22：峡谷岩壁只给陡壁，不再给缓坡「染一层土褐」。
			# 旧式 cl 只看噪声距离，坡度为 5° 的林坡也会被涂成峡谷色，
			# 正是用户看到的「随机大地色斑」之一。
			var cwall := smoothstep(0.26, 0.60, st)
			# 谷壁裸岩：比山岩更暗更冷，把「被切开」与「没切开」分开。
			# 强度给到 0.85：峡谷常常切过草坡，只染 0.6 会剩下一条橄榄绿，
			# 远看仍像普通的树林冲沟，读不出「石壁」。
			col = col.lerp(Color(0.316, 0.294, 0.268), cl * 0.85 * cwall)
			# 竖槽只长在陡壁上（tan>0.85 ≈ 40°），谷底与坡顶不切
			if st > 0.85:
				# 沿谷坐标 t：噪声梯度的切向。两岸共用同一个 t（取绝对值抹掉
				# 梯度在谷两侧反向带来的符号翻转），所以槽位天然一一对应。
				var e2 := 3.0
				var gx2 := _n_canyon.get_noise_2d(x + e2, z) - _n_canyon.get_noise_2d(x - e2, z)
				var gz2 := _n_canyon.get_noise_2d(x, z + e2) - _n_canyon.get_noise_2d(x, z - e2)
				var tl := sqrt(gx2 * gx2 + gz2 * gz2)
				if tl > 0.00001:
					var along := absf(x * (-gz2 / tl) + z * (gx2 / tl))
					var fp := fposmod(along, 10.0)
					var d10 := minf(fp, 10.0 - fp)
					var rib := 1.0 - smoothstep(0.45, 1.05, d10)
					col = col.lerp(Color(0.205, 0.196, 0.185), rib * cl * 0.75)
			# 谷底碎石：比壁暖一档，否则整条谷会读成一刀黑
			col = col.lerp(Color(0.388, 0.352, 0.300),
				(1.0 - smoothstep(0.55, 0.95, st)) * cl * 0.32 * cwall)
	# ---- 雪线收口（2026-12-06 取证后新增）----
	# 取证：雪线以上台地/峡谷等层会压在雪面上——山脊两侧 30~40° 陡坡实拍是两条
	# 平行于脊线的深色带（V≈0.45，正是台地砂岩色 0.470/0.428/0.360）。
	# 收口放在所有地貌色之后：雪线权重内先拉回雪色，再挂谷线/集水线母题——
	#   3 m 拉普拉斯 lap = h − 四邻平均，< 0（凹）压暗一档，> 0（脊）提亮一档。
	#   幅度走连续坡而不是阈值台阶：谷线两侧是渐变带，不是一圈等高线。
	# 坡折线（陡坡露岩）**不在这里做**：顶点色按坡度阈值翻面，斜穿 1 m 网格时是
	# 一条锯齿带（实拍那两条脏带的锯齿边就是这么来的），已改到地面 shader 里
	# 用插值世界法线逐像素算，见 fragment() 的「雪线坡折线露岩」。
	if sn_line_k > 0.004:
		# 雪面底色（sRGB 口径；函数末尾 srgb_to_linear 之后才是顶点色）。
		# 2026-12-07 取证链（每一条都实测过，别再重复踩）：
		#  1) 0.87 的旧底色经 grass_lift ×1.28 与 ground_lum 1.30 之后整片顶在反照率
		#     钳位 0.900 上（反照率图 0.96~0.98）→ 母题全被抹平，雪面就是一张白纸。
		#  2) 「压暗就变苔绿」不是光照，是 shader：gtint_all(0.90,1.01,0.92) 把偏冷灰推成
		#     g>r，再被色域守卫判成草带、整像素换成 H110° 绿。两处已按雪线门关掉。
		#  3) 硬档量化（0.06 一档）落在 1 m 顶点网格上是一条锯齿带，雪线门已退回连续色场。
		#  4) 母题档位是 sRGB 口径：kk 直接乘在 sRGB 底色上，所以 D/F/L = 0.58/1.00/1.24
		#     在屏幕上就是 0.58/1.00/1.24（不是被 2.2 次幂压扁的版本）。
		#  5) 实拍（base 0.43）：左坡（凹，F 档）反照率显示 0.76~0.82 → 渲染 V 0.61~0.72，
		#     脊顶/右坡（L 档）0.94~0.98 → 渲染 V 0.93~0.98（顶到钳位）。左坡只差一档就
		#     掉进中档，所以再压到 0.36：左坡 ≈0.59（中档）、脊顶 ≈0.72、右坡 ≈0.84。
		var sn_col := Color(0.360, 0.375, 0.400)
		# 明度三档只挂地貌线（拉普拉斯 = 地形自己的脊线/谷线）：
		#   ① 脊线（凸）→ L 1.24；② 谷线/集水线（凹）→ D 0.58；③ 平地 → F 1.00。
		# 幅度走连续坡而不是阈值台阶：谷线两侧是渐变带，不是一圈等高线。
		# 不用 _hydro_val（侵蚀沟噪声近似）：实测它的「沟谷线」正好压在这条主脊上。
		# 2026-12-07：两个窗分开取。3 m 窗在脊线上是一个 1 m 宽的尖峰（实测剖面：
		# lap 从 +0.008 一路跳到 +1.362），L 档的平台边只有 1 m 宽，斜穿 1 m 网格就是
		# 一条锯齿（俯视实拍：脊线上一条白色锯齿带）。6 m 窗把尖峰摊成 8 m 宽的缓坡，
		# L 档读成「向脊线渐亮的雪面」，没有硬边；谷线的凹性本来就是宽带，3 m 窗够用。
		var sn_lap := h - 0.25 * (ground_h(x + 3.0, z) + ground_h(x - 3.0, z)
				+ ground_h(x, z + 3.0) + ground_h(x, z - 3.0))
		var sn_lap6 := h - 0.25 * (ground_h(x + 6.0, z) + ground_h(x - 6.0, z)
				+ ground_h(x, z + 6.0) + ground_h(x, z - 6.0))
		var sn_kk := 1.0
		if sn_lap >= 0.0:
			sn_kk = 1.0 + minf(sn_lap6 * 0.30, 0.24)     # 凸 → L（6 m 窗，档界摊宽）
		else:
			sn_kk = 1.0 + maxf(sn_lap * 1.6, -0.42)      # 凹 → D（3 m 窗）
		# D 档偏蓝（洼地/背阴处的雪是蓝灰影），只改色度，不改档位；
		# 绿通道不动 —— 之前连绿一起压，上屏是橄榄色。
		var sn_cold := 1.0 - smoothstep(0.58, 1.0, sn_kk)
		sn_col = Color(sn_col.r * sn_kk * (1.0 - 0.06 * sn_cold),
				sn_col.g * sn_kk,
				sn_col.b * sn_kk * (1.0 + 0.10 * sn_cold))
		col = col.lerp(sn_col, sn_line_k)
	# ---- 山林地被（2026-11-06）----
	# 只长树、不改地面，山仍读成「采石场上撒了几棵树」：山岩层在 h>8 就把林地色压掉了。
	# 这一层放在山岩/台地/峡谷之后，按同一套山林判据把地面压回林地色——
	# 于是「植被带」是从地貌里长出来的：石色到林线为止，林线以上才是岩。
	if mxc > 0.02:
		var tdeg := rad_to_deg(atan(st))
		# 三段式（2026-11-06）：山脚草甸 → 山腰深林 → 林线以上裸岩。
		# 原来只有「林 vs 非林」两段，山脚那圈高 8~18 m 的缓坡被山岩层染成灰、
		# 又被林层压成深绿，读起来像「树长在石头上」。先把山脚压回草甸色，
		# 再叠林带，最后把林线（62~78 m）交给上面的岩/雪层。
		var tim := (1.0 - smoothstep(60.0, 78.0, h)) * (1.0 - smoothstep(24.0, 40.0, tdeg))
		var mfoot := smoothstep(0.20, 0.55, mxc) * (1.0 - smoothstep(10.0, 26.0, h))
		if mfoot > 0.004:
			col = col.lerp(pal["md"], mfoot * 0.60)
		var mfor_in := spr * _mfor_spine_w
		if _dbg_smax > 0.0:
			# 平滑最大值：两场接近处不再有折线角（maxf 的切换棱）
			var dl := mtn_amt - mfor_in
			mfor_in = 0.5 * (mtn_amt + mfor_in + sqrt(dl * dl + _dbg_smax))
		else:
			mfor_in = maxf(mtn_amt, mfor_in)
		var mfor := smoothstep(_mfor_lo, _mfor_hi, mfor_in) * tim
		if mfor > 0.004:
			col = col.lerp(pal["forest"] * 0.94, mfor * 0.88 * _dbg_mfor_mul)
	# ---- 地表斑驳（S1，2026-11-07）----
	# 营地这类大片缓坡只有一个顶点色，实机里读成「一块塑料绿布」——草再密也像铺在绿纸上。
	# 这里用两级大斑把土色轻叠回地面（≤0.30，只叠草被区）：近景看得出地表的颗粒感，
	# 远景色相仍是同一段绿。颜色仍由 (x,z,h) 决定，不违反季节烘焙的硬约束。
	if _n_patch2 != null:
		var g1: float = _n_patch2.get_noise_2d(x * 0.16 + 13.0, z * 0.16 - 29.0) * 0.5 + 0.5
		var g2: float = _n_patch2.get_noise_2d(x * 0.55 - 47.0, z * 0.55 + 71.0) * 0.5 + 0.5
		# 2026-11-22 生存配色：S1 裸土斑从「全地面 40% 硬叠」改成「只贴坡脚」。
		# 旧式在平地草甸上也铺褐色噪斑，远处读成迷彩/脏污；现在 0.22 上限，
		# 并用坡度 5°~16° 的包络开门——平草甸保持干净的苔绿，坡脚才露土。
		var bare_k: float = smoothstep(0.38, 0.74, g1 * 0.62 + g2 * 0.38) \
			* 0.22 * _dbg_s1_mul * smoothstep(0.09, 0.28, st)
		# 雪线门（2026-12-07）：雪面不叠噪声斑驳。规格「颜色母题只挂地貌线」—— 这一层是
		# g1/g2 两级噪声驱动的斑块，实拍在雪脊两翼拉出橄榄绿条纹（反照率图可见）。
		bare_k *= 1.0 - smoothstep(76.0, 102.0, h)
		col = col.lerp(pal["slope"], bare_k)
		# 2026-12-05 彻底平涂：这一层 ±12% 明度斑驳（16.7 m）也关掉，与顶点色斑驳同因。
		# bare_k（坡脚露土）保留 —— 它有地貌语义（坡度 5°~16° 才开门），不是随机斑驳。
		col = Color(clampf(col.r, 0.0, 1.0), clampf(col.g, 0.0, 1.0),
			clampf(col.b, 0.0, 1.0))
	# ---- 顶点色斑驳（2026-11-09 落地：4 m 以上的色块分布）----
	# shader 那层 6.25 m 噪声删掉以后，4 m 以上的起伏全部由这里承担。三条硬约束：
	#   · 顶点间距 1 m（STEP）→ 波长必须 ≥ 4 m，再细就是欠采样，斑块会被锁到
	#     网格线上，反而制造直边（这次问题的根源；4.5 m 是实测安全下限）；
	#   · 只乘明度、零均值 → 地面均值 V 与色相不变，不碰配色方向；
	#   · 不取随机数 → 植被散布逐实例不变（[veg] RAW-DIFF=0）。
	if _dbg_mottle > 0 and _n_mottle != null:
		# 乘子 m 与波长：λ = 5/m（米）。1 m 顶点间距下 λ ≥ 4 m 才算安全采样。
		var mo := 0.0
		if _dbg_mottle == 1:
			# 生产档：20 / 9 m 两层，权重 0.35/0.65
			# 2026-11-22 生存配色：从 ±13% 收到 ±6.5%（只做明度微起伏，不制造色相斑块）。
			# 2026-12-05 用户口径「地面不做纹理」+「彻底平涂」：顶点色斑驳也关掉。
			# 留着它就是「硬边色块 + 平涂内部」两种质感打架 —— 色块边界在 1 m 网格
			# 插值下是三角形折线（近看能看出来），块内又平得像色纸。
			# 层次改由云影（cloud_shadow）+ 坡向/海拔语义色（terrain_semantic）
			# + 四类脚下小件承担。回退：0.0 → 0.160
			var a1 := _n_mottle.get_noise_2d(x * 0.250 + 211.0, z * 0.250 - 29.0)
			var a2 := _n_mottle.get_noise_2d(x * 0.556 - 41.0, z * 0.556 + 137.0)
			mo = (a1 * 0.35 + a2 * 0.65) * 0.0
		elif _dbg_mottle == 2:
			# B 地貌对齐：斑驳幅度由「干湿中段 + 露土坡」包络控制，
			# 于是斑块边界天然贴着地貌过渡带走，而不是均匀铺满一张噪声皮。
			var env_w := 1.0 - absf(wet_h * 2.0 - 1.0)
			var env_s := smoothstep(0.28, 0.60, st)
			var env := clampf(env_w * 0.55 + env_s * 0.45, 0.0, 1.0)
			var b1 := _n_mottle.get_noise_2d(x * 1.000 + 17.0, z * 1.000 + 59.0)
			mo = b1 * 0.150 * (0.35 + 0.65 * env)
		elif _dbg_mottle == 3:
			# C 带限 4.5 m + 域扭曲：单尺度，用一层 12 m 慢位移打散梯度噪声的晶格感
			var wx := _n_mottle.get_noise_2d(x * 0.417 + 5.0, z * 0.417 - 71.0) * 1.60
			var wz := _n_mottle.get_noise_2d(x * 0.417 - 89.0, z * 0.417 + 33.0) * 1.60
			var c1 := _n_mottle.get_noise_2d((x + wx) * 1.111 - 13.0, (z + wz) * 1.111 + 101.0)
			mo = c1 * 0.120
		if mo != 0.0:
			col = Color(clampf(col.r * (1.0 + mo), 0.0, 1.0),
				clampf(col.g * (1.0 + mo), 0.0, 1.0),
				clampf(col.b * (1.0 + mo), 0.0, 1.0))
	# 水下 / 岸线
	#
	# 【为什么是这三个数，而不是「刚好贴着水面的窄带」】
	# 第一版做的是 WATER_Y+0.35 / +1.4 / +3.5，代码没错，但截图里岸边还是绿的。
	# 实测剖面（world_gen 的 probe）：河道下切到 -1.58，岸坡常常 45° 以上，
	# 3.5 m 的垂直窗口在水平方向只有 3 m 出头，俯视下就是两三个像素——
	# 玩家看不出「这里有泥滩」，等于没做。
	# 加宽到 +0.6 / +2.6 / +5.0 之后，陡岸也能露出一条看得见的泥带；
	# 缓滩处自然会更宽，正好对应「河口淤积」的观感。
	# 局部水面（潭/湖）的水位在主脉水位之上，配色必须跟着本地水位走：
	# 只认全局 WATER_Y 的话，潭底/湖底会按陆地烘成草色或岩色，
	# 透过 α=0.8 的水面看过去就是一块「绿玻璃」。
	#
	# 2026-11-15 T-023：四条带从 `if` 硬切改成连续权重。
	# 硬切时 h<wl 这个判断写在 1 m 网格的顶点上，斜着穿过网格的岸线就被画成
	# 1 m 台阶（山脚 35~40° 的陡岸上最明显，30 m 取证机位能数格子）。
	# 每条边界的交叉淡化宽度 ±0.9 / ±0.6 m（垂直），对应 38° 坡上约 3 m 水平距离，
	# 色带位置与四个色值都不动，只把「一刀切」换成过渡。
	var wl := water_level_at(x, z)
	var b0 := wl                 # 水下 → 湿泥
	var b1 := wl + 0.6           # 湿泥 → 干泥
	var b2 := wl + 2.6           # 干泥 → 泥草过渡
	var b3 := wl + 5.0           # 过渡 → 草
	var k0 := smoothstep(b0 - 0.9, b0 + 0.9, h)
	var k1 := smoothstep(b1 - 0.6, b1 + 0.6, h)
	var k2 := smoothstep(b2 - 0.6, b2 + 0.6, h)
	# 湿泥：紧贴水线的深褐，最暗的一段，用来勾出水线
	# 泥滩：露出水面的干泥，玩家在这里取黏土、找倒木
	# 干泥→草过渡带：不设这一段的话，泥滩与草甸之间是一条硬边，
	# 远看像贴了一张褐色贴纸。0.72 的强度让草色仍然透出来。
	# 过渡带保留原来的「b2 满额 → b3 归零」斜坡，只是把起点那一刀也抹圆，
	# 否则 3.2~4.4 m 会被涂成整额过渡色，整条泥滩比原来暗一档。
	var t_tr := k2 * (1.0 - smoothstep(b2, b3, h))
	col = col.lerp(pal["underwater"], 0.65 * (1.0 - k0))
	col = col.lerp(pal["mud_wet"], 0.92 * k0 * (1.0 - k1))
	col = col.lerp(pal["mud_dry"], 0.86 * k1 * (1.0 - k2))
	col = col.lerp(pal["mud_trans"], 0.72 * t_tr)
	# 2026-11-23 绿洲岸线：沙原色板会把湖岸压成「沙碗」，这里在
	# 局部水位之上再盖一圈湿沙→草绿，远看才认得出是绿洲而不是一滩水。
	# 只改顶点色，不改地形高度/水体形状，仍属于「地形湖」方案。
	var oas := _oasis_at(x, z)
	if not oas.is_empty():
		var op: Vector2 = oas["p"]
		var orr: float = oas["r"]
		var oy: float = oas["y"]
		var od := Vector2(x, z).distance_to(op) / maxf(orr, 0.1)
		var olift := h - oy
		var ring := 1.0 - smoothstep(1.02, 1.55, od)
		var wet_band := 1.0 - smoothstep(0.15, 0.85, olift)
		var green_band := smoothstep(0.30, 1.35, olift) \
			* (1.0 - smoothstep(2.8, 4.2, olift))
		if olift > -0.40:
			col = col.lerp(Color(0.50, 0.42, 0.28), ring * wet_band * 0.72)
			col = col.lerp(Color(0.28, 0.45, 0.19), ring * green_band * 0.70)
	# 明暗：只留一层低频
	var amp: float = lerpf(1.10, 0.97, hn)
	amp *= 1.0 + _n_big.get_noise_2d(x * 2.2 + 71.0, z * 2.2 - 33.0) * 0.10
	col = Color(clampf(col.r * amp, 0.0, 1.0),
		clampf(col.g * amp, 0.0, 1.0), clampf(col.b * amp, 0.0, 1.0))
	# 季节**不**在烘焙期算在这里了。
	# 原因：_ground_color 的结果会被写进区块网格的顶点色，而区块是随玩家移动一块块
	# 后建的。出生块在 _ready() 里建（那时 season_f 还是默认 1.0 夏），后面的区块是
	# day_night 推了季节值之后建的（season_f≈0.0 春）→ 同一个世界点在两块里烘出
	# 两个颜色，用户看到的就是「一条笔直的竖线把地面切成左右两半」。
	# 现在顶点色只由 (x, z, h) 决定，季节交给 _make_ground_material() 的 shader
	# 用 season_f uniform 上屏——顺带让换季能真正影响已建好的地形。
	# 冷地地形顶点色直接刷雪：碗壁是陡坡，不能指望 1 m 顶点色自己判成雪；
	# 否则水线到雪毯之间会留一圈绿岸。这里按冷地中心距离覆盖，和 ground_h 的
	# 碗用同一个中心，雪毯只负责颗粒感，不再负责遮绿。
	if _cold_cut_on and _cold_site != Vector2.ZERO:
		var cdx := x - _cold_site.x
		var cdz := z - _cold_site.y
		var cd2 := cdx * cdx + cdz * cdz
		if cd2 < 26.0 * 26.0:
			var cd := sqrt(cd2)
			var snow_k := 1.0 - smoothstep(15.0, 22.0, cd)
			col = col.lerp(Color(0.94, 0.97, 1.0), snow_k)
	# 玻璃原顶点色也压黑：草/苔分布会读 _ground_color，黑壳上不该再长绿。
	# 真正的裂缝/反光由地形 shader 叠，顶点色只负责不让底下的草色透出来。
	if _glass_cut_on and _glass_site != Vector2.ZERO:
		var gdx := x - _glass_site.x
		var gdz := z - _glass_site.y
		var gd2 := gdx * gdx + gdz * gdz
		if gd2 < GLASS_R * GLASS_R * 4.0:
			var gd := sqrt(gd2)
			# 同 shader 的灰烬环：先压掉绿意，再盖玻璃黑的芯。
			var ash := 1.0 - smoothstep(GLASS_R * 1.05, GLASS_R * 1.75, gd)
			col = col.lerp(Color(0.048, 0.043, 0.036), ash * 0.92)
			var gk := 1.0 - smoothstep(GLASS_R * 0.68, GLASS_R, gd)
			col = col.lerp(Color(0.020, 0.030, 0.038), gk)
	return col.srgb_to_linear()

func _build_water(rect: Rect2 = Rect2(), parent: Node = null) -> void:
	# 水面只按湖盆（ground_h < WATER_Y 的格子）生成网格
	# 避免整块平面溢出到陆地上
	# rect 为空 = 整张地图（旧行为）；非空 = 只建这块矩形（流式区块用）
	var chunked := rect.size.x > 0.0 and rect.size.y > 0.0
	var x0 := rect.position.x if chunked else -SIZE / 2.0
	var z0 := rect.position.y if chunked else -SIZE / 2.0
	var nx: int = (int(round(rect.size.x / STEP)) + 1) if chunked else (N + 1)
	var nz: int = (int(round(rect.size.y / STEP)) + 1) if chunked else (N + 1)
	var dst: Node = self if parent == null else parent
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	var vmap := {}
	# 水面网格向岸上多铺一圈（skirt 米内的地形都参与）。
	# 旧做法只收「水面以下的格点」，水陆交界就被钉在 2 m 网格上，岸线成了阶梯锯齿。
	# 现在多铺出来的一圈由地形表面在像素级遮挡：可见水线变成地形与水面两个平面的
	# 相交曲线，与网格分辨率无关，锯齿随之消失（多画的三角形全藏在地形里）。
	# 2026-11-15 T-023：0.45 → 1.5。1 m 网格上加山脚那种 35~40° 的陡岸，相邻点高差
	# 0.7~0.85 m 已经超过 0.45，边界那圈四角不全在水下的四边形被整格剔除，水线退到
	# 格线上成 1 m 台阶。抬到 1.5 m 后 56° 以内的岸都能被地形盖住，水面多边形只多铺
	# 1~2 m，全部藏在地形下，不新增可见水面。
	var skirt := 1.5
	var wslice := Time.get_ticks_usec()
	for iz in range(nz):
		for ix in range(nx):
			var x := x0 + ix * STEP
			var z := z0 + iz * STEP
			var gh := ground_h(x, z)
			if _in_river(x, z) or gh < WATER_Y + skirt:
				vmap[iz * nx + ix] = verts.size()
				verts.append(Vector3(x, WATER_Y, z))
				norms.append(Vector3.UP)
				# 顶点色 r = 水深（米）。片元的深浅/白沫/透明度全按真实水深算：
				# 用「离河心线的距离」推岸边会把白沫画在河道正中（水面上那条白虚线），
				# 而且湖面会被当成最深处。这里直接把 ground_h 的结果烘进去，与地形一致。
				# 2026-12-02：g = 岸坡（0–1，度/55），b = 湿度（_quick_wet）。
				# 片元用「坡度 × 湿度」把泡沫/湿边换算成真实米宽，而不是固定水深阈值。
				var sd := _slope_deg(x, z)
				var wt := _quick_wet(x, z, gh, sd)
				cols.append(Color(maxf(WATER_Y - gh, 0.0), clampf(sd / 55.0, 0.0, 1.0),
						clampf(wt, 0.0, 1.0), 1.0))
		# 摊帧：水面网格是全图 (N+1)² 采样，逐行让出（实water 相位单帧 59 ms）
		if (_in_async or _chunk_async) and (Time.get_ticks_usec() - wslice) >= _budget_us:
			await get_tree().process_frame
			wslice = Time.get_ticks_usec()
			_budget_frames += 1
	for iz in range(nz - 1):
		for ix in range(nx - 1):
			var a := iz * nx + ix
			var b := a + 1
			var c := a + nx
			var d := c + 1
			if vmap.has(a) and vmap.has(b) and vmap.has(c) and vmap.has(d):
				var va: int = vmap[a]
				var vb: int = vmap[b]
				var vc: int = vmap[c]
				var vd: int = vmap[d]
				idx.append_array(PackedInt32Array([va, vb, vc, vb, vd, vc]))
		if (_in_async or _chunk_async) and (Time.get_ticks_usec() - wslice) >= _budget_us:
			await get_tree().process_frame
			wslice = Time.get_ticks_usec()
			_budget_frames += 1
	# 顶点表非空但索引表为空 = 这块矩形里没有一个 2×2 都落在水下的格子
	# （流式区块只截到零星几个水面点时会这样）。此时 add_surface_from_arrays 会报
	# index_array_len==NO_INDEX_ARRAY / Invalid array format for surface，直接跳过。
	if verts.is_empty() or idx.is_empty():
		return
	if STREAM_LOG and ("--water-dbg" in OS.get_cmdline_user_args()):
		var bx := Vector2(1e9, -1e9)
		var bz := Vector2(1e9, -1e9)
		for v in verts:
			bx.x = minf(bx.x, v.x)
			bx.y = maxf(bx.y, v.x)
			bz.x = minf(bz.x, v.z)
			bz.y = maxf(bz.y, v.z)
		print("[world][water] chunked=%s rect=%s verts=%d tri=%d x[%.1f,%.1f] z[%.1f,%.1f]"
				% [chunked, rect, verts.size(), idx.size() / 3, bx.x, bx.y, bz.x, bz.y])
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _make_water_material()
	dst.add_child(mi)

## 景点局部水面（瀑口潭 / 山肩悬湖）。
## 全局水面只有 WATER_Y 一层，而这两类景点的水位在 5~55 m 的山地，全局水面铺不到，
## 所以按景点自己那块圆盘单独做网格。采样 2 m（潭面直径 140~300 m，1 m 太贵），
## 岸线仍靠地形表面在像素级遮挡，与全局水面同一套做法。
## P0.5 固定水体（绿洲/水井）的圆盘水面。
##
## 为什么不是方格：方格按区块矩形生成，水井只有 4.4 m 半径，稍微贴到区块边就会
## 被裁成方形；绿洲的岸线也会出现 2 m 直角台阶。这里在「水体中心所在区块」里
## 一次画一整块 48~72 边的圆盘，水位 y 固定，岸线由地形网格在像素级遮挡。
func _build_fixed_water_disc(s: Dictionary, parent: Node) -> void:
	var p: Vector2 = s["p"]
	var r := float(s["r"])
	var wy := float(s["y"])
	var seg := 72 if r >= 10.0 else 48
	var rings := maxi(4, int(ceil(r * 0.8)))
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	verts.append(Vector3(p.x, wy, p.y))
	norms.append(Vector3.UP)
	cols.append(Color(maxf(wy - ground_h(p.x, p.y), 0.0), 0.0, 0.0, 1.0))
	for j in range(1, rings + 1):
		for k in range(seg):
			var a := TAU * float(k) / float(seg)
			# 水面边界跟随 _spot_delta 的 25 m 噪声半径（±14%），
			# 否则水盘会超出盆缘，在沙滩上漏出一圈蓝色水洼。
			var wob := 1.0
			if _n_m25 != null:
				wob = 1.0 + _n_m25.get_noise_2d(p.x + cos(a) * r * 0.98, p.y + sin(a) * r * 0.98) * 0.14
			var rb := r * wob * 0.94
			var d := rb * float(j) / float(rings)
			var x := p.x + cos(a) * d
			var z := p.y + sin(a) * d
			verts.append(Vector3(x, wy, z))
			norms.append(Vector3.UP)
			cols.append(Color(maxf(wy - ground_h(x, z), 0.0), 0.0, 0.0, 1.0))
	# 中心扇形（2026-11-23 修）：旧三角形是 [0, b, c]，在 XZ 平面上叉积朝下，
	# 中心扇面成了背面；水材质 cull_disabled 下仍会画，但受光/法线路径与
	# 外圈正面不同，俯视时池心被读出一块 2 m 的浅色椭圆。改成 [0, c, b]。
	for k in range(seg):
		var b := 1 + k
		var c := 1 + (k + 1) % seg
		idx.append_array(PackedInt32Array([0, c, b]))
	# 同心环带
	for j in range(1, rings):
		var base0 := 1 + (j - 1) * seg
		var base1 := 1 + j * seg
		for k in range(seg):
			var k2 := (k + 1) % seg
			var a := base0 + k
			var b := base0 + k2
			var c := base1 + k
			var d2 := base1 + k2
			idx.append_array(PackedInt32Array([a, b, c, c, b, d2]))
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mi := MeshInstance3D.new()
	mi.name = "SpotWater"
	mi.mesh = mesh
	mi.material_override = _make_fixed_water_material()
	parent.add_child(mi)

func _build_spot_water(rect: Rect2, parent: Node) -> void:
	if not _spot_water_touches(rect):
		return
	# P0.5 固定水体（绿洲/水井）用一整块圆盘网格，只由「水体中心所在区块」生成。
	# 不再走方格采样：方格会被区块边界裁成方块，水井看起来像一块方形玻璃。
	for fs in _terrain_spots:
		if float(fs["y"]) > WATER_Y + 1.0 and rect.has_point(fs["p"]):
			_build_fixed_water_disc(fs, parent)
	var step := 2.0
	var nx := int(round(rect.size.x / step)) + 1
	var nz := int(round(rect.size.y / step)) + 1
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	var vmap := {}
	for iz in range(nz):
		for ix in range(nx):
			var x := rect.position.x + ix * step
			var z := rect.position.y + iz * step
			var s := _spot_at(x, z)
			if s.is_empty():
				continue
			# 固定水体的水面由 _build_fixed_water_disc 一次画完，网格这里跳过。
			if int(s["t"]) >= 5:
				continue
			var wy: float = s["y"]
			if wy < WATER_Y + 1.0:
				continue
			# 只画盆内：盆缘之外是原始坡地，下坡侧可能低于水位，
			# 不裁的话水会顺着山坡铺成一张平席
			if Vector2(x, z).distance_to(s["p"]) > _spot_water_edge(s, x, z):
				continue
			var gh := ground_h(x, z)
			# 与全局水面同款 skirt：水面铺到岸上 1.5 m 的格点仍建，
			# 由地形深度遮挡削出岸线；只收 wy+0.5 会把岸线钉在 1 m 网格上成台阶。
			if gh > wy + 1.5:
				continue
			vmap[iz * nx + ix] = verts.size()
			verts.append(Vector3(x, wy, z))
			norms.append(Vector3.UP)
			cols.append(Color(maxf(wy - gh, 0.0), 0.0, 0.0, 1.0))
	for iz in range(nz - 1):
		for ix in range(nx - 1):
			var a := iz * nx + ix
			var b := a + 1
			var c := a + nx
			var d := c + 1
			if vmap.has(a) and vmap.has(b) and vmap.has(c) and vmap.has(d):
				var va: int = vmap[a]
				var vb: int = vmap[b]
				var vc: int = vmap[c]
				var vd: int = vmap[d]
				idx.append_array(PackedInt32Array([va, vb, vc, vb, vd, vc]))
	if verts.is_empty() or idx.is_empty():
		return
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mi := MeshInstance3D.new()
	mi.name = "SpotWater"
	mi.mesh = mesh
	mi.material_override = _make_water_material()
	parent.add_child(mi)

## 这块矩形是否碰到任一「带局部水面」的景点（潭/湖）。
## 没碰到就直接跳过水面采样——否则每块都要白跑 961 次 ground_h。
func _spot_water_touches(rect: Rect2) -> bool:
	# P0.5 固定地形水面（绿洲/水井）不一定落在 700 m 随机景点格里，先单独判。
	for s in _terrain_spots:
		if float(s["y"]) < WATER_Y + 1.0:
			continue
		var p: Vector2 = s["p"]
		# 固定水体（尤其水井）可能贴着区块缝：只判 1.05r 会让邻块直接跳过水面，
		# 水井被裁成方块。放到 1.5r，邻块也参与采样，边界处各画自己那半边。
		var rad: float = float(s["r"]) * 1.5
		var cx := clampf(p.x, rect.position.x, rect.position.x + rect.size.x)
		var cz := clampf(p.y, rect.position.y, rect.position.y + rect.size.y)
		if Vector2(cx - p.x, cz - p.y).length() < rad:
			return true
	var q0 := int(floor((rect.position.x - 220.0) / SPOT_CELL))
	var q1 := int(floor((rect.position.x + rect.size.x + 220.0) / SPOT_CELL))
	var r0 := int(floor((rect.position.y - 220.0) / SPOT_CELL))
	var r1 := int(floor((rect.position.y + rect.size.y + 220.0) / SPOT_CELL))
	for rr in range(r0, r1 + 1):
		for qq in range(q0, q1 + 1):
			var s := _spot_cell(Vector2i(qq, rr))
			if s.is_empty() or float(s["y"]) < WATER_Y + 1.0:
				continue
			var p: Vector2 = s["p"]
			var rad: float = float(s["r"]) * 1.05
			var cx := clampf(p.x, rect.position.x, rect.position.x + rect.size.x)
			var cz := clampf(p.y, rect.position.y, rect.position.y + rect.size.y)
			if Vector2(cx - p.x, cz - p.y).length() < rad:
				return true
	return false

# ================================================================ 区块流式加载
# 用户需求：「对地图只做当前场景加载，不一次性加载完所有地图，方便以后地图随机扩建」。
# 做法：把地表切成 CHUNK 米见方的区块，只保留玩家周围 (2R+1)² 圈。
#   · 地形/水面/草/散布全部按区块独立生成，区块容器是普通 Node3D，卸载就 queue_free
#   · 网格点在区块边界上共享（(cols+1)² 个点连 cols² 个格子），相邻区块严丝合缝
#   · ground_h/_ground_color 是无状态纯函数，区块之外没有「图的边界」，
#     所以世界天然可以往任意方向扩建：调大 CHUNK_RADIUS 或加区块坐标即可
#   · 生成是确定性的（每区块用自己的种子），同种子重进游戏沿途内容一处不差
const CHUNK := 60.0            # 区块边长（米）：60 → 61×61 个地形点，单块约 150 KB 网格
const CHUNK_ORIGIN := Vector2(2049.0, 1274.0)  # 区块网格中心 = 出生点（x, z），出生点落在 (0,0) 块正中
const CHUNK_RADIUS := 2        # 保留半径（区块数）：2 → 5×5 = 300×300 m 视野
const CHUNK_DETAIL_RADIUS := 1 # 全细节半径：环 1 内走完整散布+草，环 2 只做地形/水面/树/石（远环壳）
# ---- 草 LOD（2026-12-02）----
# 近景 qt_grass 族 148 tri/株、远景 qt_grass_lod 44 tri/株（-70%）。
# 近景 mesh 在 GRASS_LOD_NEAR 处 dither 淡出，远景低模从同一点接管、到 FAR 外剔除；
# 环 2 区块不再直接没有草，而是只铺远景低模（见 _build_chunk_grass_far），
# 消掉 180 m 处「草带突然断掉」的硬边。近/远两档都接受同一份逐实例色板色。
# 距离按节点 AABB 判（批块 16 m），阈值取 55 m（误差 ±8 m 仍在可读范围内）；
# 55 m 内连 40 m 高空俯视机位都还是近景草，远景低模只负责「再远也还有草」。
const GRASS_LOD_NEAR := 55.0
const GRASS_LOD_FAR := 260.0
const GRASS_FAR_STEP := 3.2    # 远环草 Poisson 间距（近景 1.25 m 的五分之一量级密度）
# 开局中心区块是否直接按 lod=0 建满（草/贴片/采集物）。
# false = 旧行为：此刻玩家还没 _place_player()、仍停在场景原点，_build_chunk 按玩家
# 位置判定会把中心块当成远环壳（lod=1），草要等 24 块邻居建完、补细节队列轮到它才长。
# true = 开局多花一段生成时间，换「一能走就有草」。代价由 probe_start.gd 实测。
const START_CENTER_DETAIL := true
const CHUNK_UNLOAD_RADIUS := 3 # 超出这个半径才卸载（留一圈缓冲，避免在边界来回抖动）
const STREAM_LOG := true       # 打印区块装载/卸载，便于确认「只加载当前场景」确实生效

# ---- 远景地形环（2026-11-06）----
# 为什么要有：近处只铺到 CHUNK_RADIUS*CHUNK = 150 m，再往外就是天空，
# 从上往下看是一块四四方方的「豆腐块」（用户反馈）。
# 远景环用同一套 ground_h 覆盖到 FAR_HALF，精度降到 FAR_STEP，只跟着「换区块」
# 重建一次；960 m 外的部分早已埋进雾里，所以看不到环自己的边界。
# 2026-11-07：30 → 15。15 同时整除 FAR_HOLE(150) 与 FAR_HALF(480)，接缝格点仍然对齐；
# 远景粗折面误差减半（原来 150 m 处山脊是一段段 30 m 直线）。代价是远景环顶点 4 倍，
# 但只在玩家跨区块时重建一次（步行约 12 s 一次），实测仍是几十毫秒级。
const FAR_STEP := 15.0         # 远景格距（米）：必须整除 FAR_HOLE，否则洞口接缝对不上
const FAR_HALF := 480.0        # 远景半径（米）：480 → 960 m 见方
const FAR_HOLE := 150.0        # 洞口半径 = CHUNK_RADIUS * CHUNK（近处区块自己盖住这块）
const FAR_TAPER := 120.0       # 外缘收束：最后这段把高度压回水线附近，不在雾里立成一圈墙
const FAR_SKIRT := 26.0        # 洞口裙边下垂高度：盖住「1 m 近网格 vs 远景网格」的缝

# ---- 远景低模树（2026-11-07）----
# 远景环本来只有地被色，于是「近处 300 m 有树、外面没树」读成一个方形绿斑（登高可见）。
# 这里用 MultiMesh 在远景带上铺低模树：两种树型（锥形针叶 / 圆冠阔叶）× 4 种树色，
# 按该点所属林区的优势种上色。位置锚在世界坐标网格上（9 m 格 + 抖动），
# 与玩家区块坐标无关，所以走位时远景树不会整体漂移。
# 只种在洞口外、外缘收束之前的范围（FAR_TREE_R = 480-120），收束段的假坡上不立树。
const FAR_TREE_STEP := 9.0     # 远景树采样格（米）：9 m ≈ 每 150 m² 一株，俯视能闭冠
const FAR_TREE_R := 360.0      # 远景树覆盖半径（= FAR_HALF - FAR_TAPER）
const FAR_TREE_NY := 0.80      # 坡度门：面法线 y 低于此值（≈37°）不长树
const FAR_SLICE_US := 6000    # 远景环/水/树每帧生成预算（µs）：6 ms，留 ~10 ms 给渲染
const FAR_TREE_TINTS := {
	"needle": Color(0.16, 0.24, 0.17),   # 针叶（conifer / snowpine）
	"broad": Color(0.23, 0.31, 0.16),    # 阔叶
	"pale": Color(0.30, 0.35, 0.20),     # 桦
	"cherry": Color(0.38, 0.27, 0.30),   # 樱
	"violet": Color(0.30, 0.26, 0.38),   # 紫晶
}
# 远景低模树的上屏饱和补偿（见 _far_tree_mesh）：雾把 S 洗掉约一半，这里只补 ΔS，
# 不碰 H/V，所以在 150–200 m 过渡带能看见「补回来」，到 300 m 外又被雾自然压回去。
const FAR_TREE_SAT := 0.40
var _far_mesh: Node3D = null
var _far_water: MeshInstance3D = null
var _far_dirty := false
var _far_force := false        # 开局强制建环：跳过近处排队判据
var _far_busy := false         # 远景环正在跨帧生成（期间不再起第二份）
var _far_trees: Array[MultiMeshInstance3D] = []
var _far_trash: Array[Node] = []   # 已摘下的旧远景树组，每帧释放一组，避免换环时整帧 60 ms
var _far_add: Array[MultiMeshInstance3D] = []  # 新远景树组，每帧挂一组，避免同帧上传 1500 株
var _far_tree_cache := {}      # "cone|needle" → ArrayMesh
var _far_tree_mat: Material = null

var _stream_on := false
## 启动引导期：出生区块/远景环还没摆完，先不许 _update_stream 排队。
## 旧行为会在玩家落点确定前按场景原点排 25 块，建完再卸载（实测白烧 ~0.6 s）。
var _stream_boot := false
var _chunks := {}              # Vector2i(区块坐标) → Node3D 容器
var _pending_chunks: Array[Vector2i] = []
var _detail_queue: Array[Vector2i] = []   # 已建壳、玩家走近后需要补细节的区块
var _chunk_lod := {}           # Vector2i(区块坐标) → int（0 全细节 / 1 远环壳）
# 远环降级半径的运行时副本：只为 A2 取证时能把「关掉降级」当对照组量一次
# （WORLD_DETAIL_RADIUS=2 → 5×5 全走全细节）。默认恒等于 CHUNK_DETAIL_RADIUS，
# 不设环境变量时行为与该常量完全一致。
var _detail_r := CHUNK_DETAIL_RADIUS
var _cell_lod := 0             # 0 全细节 / 1 远环壳（跳过小件）/ 2 只补小件（升级用）
var _veg_trees := 0            # 当前区块已落树数（生成完打印 [veg]）
var _veg_max_den := 0.0        # 当前区块的最大林密度（打印用，只观测不截断）
var _build_seq := 0            # 连续生成序号：给每个区块一个确定性子种子
var _last_player_chunk := Vector2i(2147480000, 2147480000)
var _chunk_target: Node3D = null   # 非空时 _world_add() 把生成物挂到该区块容器
var _stream_busy := false          # 有区块正在跨帧流水线上生成（期间不再起新块）
var _building_chunk := Vector2i(2147483647, 2147483647)  # 正在流水线上构建的区块坐标（哨兵=无）
# T-009 §8 ③：因「正在建」而被跳过的卸载。旧版只有玩家跨区块时 _update_stream
# 才重扫卸载，漏掉的那块会连点表一起留在内存里直到再走一格——读起来就是泄漏。
var _deferred_free: Array[Vector2i] = []

## 所有「散落生成物」都经这里入树：流式区块在生成中就挂进区块容器，
## 卸载区块时随容器一起 free，不会在 World 里留下无主节点。
func _world_add(n: Node) -> void:
	if _chunk_target != null and is_instance_valid(_chunk_target):
		_chunk_target.add_child(n)
	else:
		(self as Node).add_child(n)

func _chunk_of(p: Vector3) -> Vector2i:
	# 网格原点钉在【出生点】而不是世界原点：出生点落在 (0, 0) 区块的正中央，
	# 四周按环层扩散。这样玩家开局站的是「一整块完整地形」，而不是四块的十字缝。
	var d := Vector2(p.x - CHUNK_ORIGIN.x, p.z - CHUNK_ORIGIN.y)
	return Vector2i(floori(d.x / CHUNK + 0.5), floori(d.y / CHUNK + 0.5))

func _chunk_rect(c: Vector2i) -> Rect2:
	return Rect2(
			CHUNK_ORIGIN.x - CHUNK * 0.5 + float(c.x) * CHUNK,
			CHUNK_ORIGIN.y - CHUNK * 0.5 + float(c.y) * CHUNK,
			CHUNK, CHUNK)

func _chunk_container(c: Vector2i) -> Node3D:
	if _chunks.has(c):
		return _chunks[c] as Node3D
	var n := Node3D.new()
	n.name = "Chunk_%d_%d" % [c.x, c.y]
	add_child(n)
	_chunks[c] = n
	return n

## 建一块：地形 + 水面 + 草 + 散布。区块内坐标系直接用世界坐标，
## 容器保持在原点，这样 _spawn_model / 碰撞体 / 高度图全都不用改。
## force_lod >= 0 时强制该 lod（开局中心块用，见 START_CENTER_DETAIL）；-1 = 按环层判。
func _build_chunk(c: Vector2i, force_lod: int = -1) -> void:
	if _chunks.has(c):
		return
	# 互斥：一块在流水线上时别的入口（_process 的 _stream_tick、--shot-preload
	# 的预建循环）都不许再进来。两个构建同时跑会共享 _chunk_target / rng，
	# 结果是一块的草和树长到另一块的容器里（卸载时连带消失），日志也会交错。
	while _stream_busy:
		await get_tree().process_frame
		if not is_inside_tree():
			return
	_stream_busy = true
	if _chunks.has(c):
		_stream_busy = false
		return
	# 标记「这块正在建」：_free_chunk 见到它只记下待拆，等本块建完再拆。
	# 否则玩家在建块那 130~260ms 里走出卸载半径，容器会被 queue_free，
	# 恢复后 _flush_chunk_batches(root) 收到已释放对象（Invalid type in function ... previously freed）。
	_building_chunk = c
	var root := _chunk_container(c)
	var rect := _chunk_rect(c)
	var t0 := Time.get_ticks_msec()
	var prof := "--chunk-prof" in OS.get_cmdline_user_args()
	var tp := Time.get_ticks_usec()
	if _pf_on:
		_pf = {"eval": 0, "mesh": 0, "flat": 0, "flat_join": 0, "veg": 0,
				"other": 0, "batch": 0, "gh0": _diag_gh, "sl0": _diag_slope,
				"site0": _diag_site, "spawn0": _diag_spawn,
				"tbl0": _pf_tbl_us, "flat0": int(_flat_bake_stat["usec"]),
				"gc0": _gc_build_ms}
		_pf_sub = {"gh": 0, "slope": 0, "site": 0, "spawn": 0,
				"near": 0, "cp": 0, "place": 0, "yield": 0, "gc": 0,
				"cpms": 0, "mg": 0, "water": 0,
				"gcg": 0, "gcy": 0, "gcn": 0, "grq": 0, "grh": 0, "gnq": 0, "gnh": 0}
	# 远环降级：草是三角数大头（qt_grass 252 tri/株，占整片视野约七成），
	# 环内 CHUNK_DETAIL_RADIUS 走完整细节，环外只留地形/水面/树/石。
	# 树/石的 rng 抽取在草之前，所以远环壳的树石布点与全细节完全一致。
	var pn := get_node_or_null("Player") as Node3D
	var pc := _chunk_of(pn.global_position) if pn != null else Vector2i.ZERO
	var ring := maxi(absi(c.x - pc.x), absi(c.y - pc.y))
	var lod := force_lod if force_lod >= 0 else (0 if ring <= _detail_r else 1)
	_chunk_lod[c] = lod
	_cell_lod = lod
	# T-009 §8 52 键根因修复：区块种子提到生成链最前面（纯整数键，不含任何环境量）。
	# 旧版只在植被段开头播种，水面/水草/崖壁/文明四段吃的是「上一块跑完后剩下的环境流」，
	# 而 rng.seed = back 只是按 seed 重开、并不恢复位置——于是同一块在不同加载历史下
	# 拿到的崖壁/岩石/芦苇位置不同，_rock_pts 起始表不同，树的 _can_place 接受/拒绝随之翻动，
	# 再经 _spawn_model 每株多吃一次 randf（旋转），整块树数与草/缝批值全部错位。
	# 现在整块从 hash([_region_seed, c.x, c.y, 0x51ED]) 起算，与加载顺序无关。
	var back := rng.seed
	rng.seed = hash([_region_seed, c.x, c.y, 0x51ED])
	# T-009 §4 诊断：加 --veg-keydbg=1 后，每块在「任何生成动作之前」打印一次
	# 环境 rng 与共享点表签名。用于区分「生成期有随加载时刻变化的量」与「写入竞争」：
	#   同块两次构建 → rng.state 变 = 随机流/生成序号依赖历史；state 同而点表签名变 = 共享表被写入。
	if "--veg-keydbg=1" in OS.get_cmdline_user_args():
		print("[vegdbg] start c=(%d,%d) lod=%d rng.seed=%d rng.state=%d | trees=%d/%s rocks=%d/%s shrubs=%d items=%d fungus=%d civ_done=%d"
				% [c.x, c.y, lod, rng.seed, rng.state,
				_tree_pts.size(), _pts_sig(_tree_pts), _rock_pts.size(), _pts_sig(_rock_pts),
				_shrub_pts.size(), _item_pts.size(), _fungus_pts.size(), _civ_done.size()])
	# T-008 v5 §2.6：块色在生成期一次解好。只吃整数键，不看别的区块建没建。
	# v5.3 §4⑦(a)：纯求解先丢工作线程，与地形构建重叠；回来后在主线程一次性入表。
	if _zone_flat_color != 0:
		_flat_bake_submit(c)
	# 生成期间把 _chunk_target 指向本区块容器：_spawn_model / 碰撞体 / 批量节点
	# 全部挂到 root 下，卸载区块时一次性 free
	_chunk_target = root
	_chunk_async = true
	_slice_phase = "地形"
	await _build_chunk_terrain(rect, root)
	if _zone_flat_color != 0:
		var _tj := Time.get_ticks_usec()
		_flat_bake_join(c)
		if _pf_on:
			_pf["flat_join"] = Time.get_ticks_usec() - _tj
			_pf["flat"] = int(_flat_bake_stat["usec"]) - int(_pf["flat0"])
	if prof:
		print("[prof] %s 地形 %dms" % [c, (Time.get_ticks_usec() - tp) / 1000])
		tp = Time.get_ticks_usec()
	# 摊帧：一块 130~260ms 的同步生成会让走进新区域时掉一帧，这里按阶段让出，
	# 每帧只做一小片（地形/水面/散布/草/批量五段），主循环保持 60 帧
	await get_tree().process_frame
	if not is_inside_tree():
		rng.seed = back
		_building_chunk = Vector2i(2147483647, 2147483647)
		_stream_busy = false
		return
	if not is_instance_valid(root) or not _chunks.has(c):
		rng.seed = back
		_building_chunk = Vector2i(2147483647, 2147483647)
		_stream_busy = false
		_chunk_target = null
		return
	var _to := Time.get_ticks_usec()
	_slice_phase = "水面"
	await _build_chunk_water(rect, root)
	# S3：水草与崖壁跟着区块走（旧版写死整图坐标，流式世界永远看不到）
	# 远环壳（lod=1）：水草/崖壁都是 60 m 外读不出来的小件，跳过；
	# 走近升级（_upgrade_chunk_detail）时再补齐，省掉建壳阶段最贵的一段散布。
	if lod == 0:
		_slice_phase = "水草"
		await _build_water_plants(rect)
		_slice_phase = "崖壁"
		await _build_cliffs(rect)
	if prof:
		print("[prof] %s 水面 %dms" % [c, (Time.get_ticks_usec() - tp) / 1000])
		tp = Time.get_ticks_usec()
	# 文明遗迹：在地形/水面之后、散布之前。
	# 必须在散布之前——巨构先占地基，_in_poi 的净空再挡住随后所有植被/
	# 岩石/采集物的布点；反过来就会出现「树长在门柱里」。
	_slice_phase = "文明"
	_build_civs_in_chunk(rect)
	if _pf_on:
		_pf["other"] = Time.get_ticks_usec() - _to
	await get_tree().process_frame
	if not is_inside_tree():
		rng.seed = back
		_building_chunk = Vector2i(2147483647, 2147483647)
		_stream_busy = false
		return
	if not is_instance_valid(root) or not _chunks.has(c):
		rng.seed = back
		_building_chunk = Vector2i(2147483647, 2147483647)
		_stream_busy = false
		_chunk_target = null
		return
	# 散布 / 草：种子已在函数顶部播好（T-009 §8 52 键修复），这里只记生成序号。
	_build_seq += 1
	_veg_trees = 0
	_veg_max_den = 0.0
	_slice_phase = "散布"
	var _tv := Time.get_ticks_usec()
	await _place_chunk_cells(rect)
	# 区块级可再生资源（2026-11-18）：木/燧石/纤维/黏土。必须排在散布之后——
	# 它要读 _tree_pts/_rock_pts/_item_pts 做避让；排草之前，草不会长在资源上。
	# 远环壳（lod=1）跳过：这些拾取件与菌群在 60 m 外只有几像素，升级时再补。
	_slice_phase = "资源"
	if lod == 0:
		_spawn_chunk_resources(rect)
	print("[veg] chunk=(%d,%d) trees=%d max_density=%.3f" % [c.x, c.y, _veg_trees, _veg_max_den])
	if "--veg-keydbg=1" in OS.get_cmdline_user_args():
		print("[vegdbg] scatter c=(%d,%d) trees=%d rng.state=%d trees_pts=%d/%s rocks=%d/%s"
				% [c.x, c.y, _veg_trees, rng.state, _tree_pts.size(), _pts_sig(_tree_pts),
				_rock_pts.size(), _pts_sig(_rock_pts)])
	if _veg_trees > 260:
		print("[veg][warn] chunk=(%d,%d) trees=%d 超出预算 260（不截断，仅报警）" % [c.x, c.y, _veg_trees])
	if prof:
		print("[prof] %s 散布 %dms" % [c, (Time.get_ticks_usec() - tp) / 1000])
		tp = Time.get_ticks_usec()
	_cell_lod = 0
	if lod == 0:
		_slice_phase = "草"
		await _build_chunk_grass(rect)
		# 脚下微地形小件（2026-12-05）：地面纯平涂后，脚下细节由几何提供。
		# 走独立 rng，不碰主随机流 → 树/石/草的布点一格不变。
		_build_chunk_micro_ground(rect)
		# 群落专项植被（BIOME_VEG §3）：草建完再落——此时 _tree_pts/_item_pts/_shrub_pts
		# 已经是最终态，避让判定才准。它走独立 RNG（不碰 rng.state），
		# 所以同一 seed 的树/石/草布点一格不变，只有"新植被"是新增的。
		_slice_phase = "群落植被"
		_place_biome_veg(rect)
		# 地表覆盖（砾石带等）：同样走独立 RNG，放在植被之后，只读地形与语义场。
		_slice_phase = "地表覆盖"
		_build_chunk_cover(rect, root)
		_build_chunk_scree(rect, root)
		# 2026-11-21 矿石：独立随机流，放在群落植被之后。它只读 _tree_pts/_rock_pts，
		# 不写 rng.state；旧树/石/草的布点不会因为加矿而重掷。
		_slice_phase = "矿脉"
		await _place_ores(rect)
	else:
		# 远环壳：草 LOD 的远景层（2026-12-02）。以前这里什么都不长，
		# 180 m 处草直接断掉；现在用 44 tri/株的低模补一层，近距离升级时再换成全细节。
		_slice_phase = "远环草"
		await _build_chunk_grass_far(rect)
	if _pf_on:
		_pf["veg"] = Time.get_ticks_usec() - _tv
	if prof:
		print("[prof] %s 草 %dms" % [c, (Time.get_ticks_usec() - tp) / 1000])
		tp = Time.get_ticks_usec()
	rng.seed = back
	await get_tree().process_frame
	# 测试脚本（--script）跑完会直接拆树，挂起的协程恢复时实例已经没了；
	# 加上这道判断，退出时不再刷 "Resumed function ... class instance is gone"。
	if not is_inside_tree():
		_building_chunk = Vector2i(2147483647, 2147483647)
		_stream_busy = false
		return
	if not is_instance_valid(root) or not _chunks.has(c):
		_building_chunk = Vector2i(2147483647, 2147483647)
		_stream_busy = false
		_chunk_target = null
		return
	var _tb := Time.get_ticks_usec()
	await _flush_chunk_batches(root)
	if _pf_on:
		_pf["batch"] = Time.get_ticks_usec() - _tb
		print("[prof6] %s lod=%d wall=%d | eval=%d mesh=%d veg=%d flat=%d join=%d other=%d batch=%d tbl=%d | gh=%d slope=%d"
				% [c, lod, Time.get_ticks_msec() - t0, _pf["eval"], _pf["mesh"],
				_pf["veg"], _pf["flat"], _pf["flat_join"], _pf["other"], _pf["batch"],
				_pf_tbl_us - int(_pf["tbl0"]), _diag_gh - int(_pf["gh0"]),
				_diag_slope - int(_pf["sl0"])])
		print("[prof6s] %s | gh_incl=%d slope_incl=%d site_incl=%d spawn=%d | gh_n=%d slope_n=%d site_n=%d spawn_n=%d | place=%d near=%d cp=%d yield=%d gc=%d | cp_us=%d mg=%d water=%d"
				% [c, _pf_sub["gh"], _pf_sub["slope"], _pf_sub["site"], _pf_sub["spawn"],
				_diag_gh - int(_pf["gh0"]), _diag_slope - int(_pf["sl0"]),
				_diag_site - int(_pf["site0"]), _diag_spawn - int(_pf["spawn0"]),
				_pf_sub["place"], _pf_sub["near"], _pf_sub["cp"], _pf_sub["yield"],
				int((_gc_build_ms - float(_pf["gc0"])) * 1000.0),
				_pf_sub["cpms"], _pf_sub["mg"], _pf_sub["water"]])
		# T-023 提速单：_gc_prepare 三段拆账 + 两个预筛消费者的问答计数
		print("[gcs] %s | n=%d gc=%d grid=%d yield=%d rest=%d | ring q=%d hit=%d | near q=%d hit=%d"
				% [c, _pf_sub["gcn"],
				int((_gc_build_ms - float(_pf["gc0"])) * 1000.0),
				_pf_sub["gcg"], _pf_sub["gcy"],
				int((_gc_build_ms - float(_pf["gc0"])) * 1000.0) - _pf_sub["gcg"] - _pf_sub["gcy"],
				_pf_sub["grq"], _pf_sub["grh"], _pf_sub["gnq"], _pf_sub["gnh"]])
	if prof:
		print("[prof] %s 批量 %dms" % [c, (Time.get_ticks_usec() - tp) / 1000])
	_chunk_target = null
	_building_chunk = Vector2i(2147483647, 2147483647)
	# 季节染色：整图模式由 _finish_generation 一次染完；流式模式区块是后建的，
	# 这里给新块补一次（只遍历本块子树，代价与区块大小成正比，不会随世界扩大而变慢）
	if _gen_done:
		await _apply_season_to_chunk(root)
	_stream_busy = false
	if STREAM_LOG:
		print("[world][chunk] 装载 %s  用时 +%dms  lod=%d" % [c, Time.get_ticks_msec() - t0, lod])

## 把远环壳区块补成全细节：不重建地形/树/石，只把 ④~⑫ 的小件补进同一个容器。
## 走 free+重建的话，区块会消失 100~300ms，玩家走近时看到地面闪一下；
## 追加式升级没有这个空洞，代价是同种子的草/采集物布点与整块全细节生成略有不同（纯视觉）。
func _upgrade_chunk_detail(c: Vector2i) -> void:
	if not _chunks.has(c) or int(_chunk_lod.get(c, 0)) == 0:
		return
	while _stream_busy:
		await get_tree().process_frame
		if not is_inside_tree():
			return
	_stream_busy = true
	_building_chunk = c
	# 补建段落也要能按 _chunk_slice_us 让帧（水草/崖壁在 lod=1 建壳时被跳过了）
	_chunk_async = true
	var root: Node3D = _chunks[c]
	var rect := _chunk_rect(c)
	var t0 := Time.get_ticks_msec()
	_chunk_target = root
	# 远环草只在 lod=1 的建壳阶段存在；升级成全细节后先整批删掉，
	# 否则近景草和远景草会在同一块地里叠两层（近距离看是「双重草」）。
	for _fg in root.find_children("*", "MultiMeshInstance3D", true, false):
		if _fg.has_meta(&"grass_far_only"):
			_fg.get_parent().remove_child(_fg)
			_fg.queue_free()
	var back := rng.seed
	rng.seed = hash([_region_seed, c.x, c.y, 0x51ED])
	if "--veg-keydbg=1" in OS.get_cmdline_user_args():
		print("[vegdbg] upgrade c=(%d,%d) rng.seed=%d rng.state=%d trees_pts=%d/%s"
				% [c.x, c.y, rng.seed, rng.state, _tree_pts.size(), _pts_sig(_tree_pts)])
	# 建壳时地形是 2 m 粗网格，升级到全细节要换回 1 m：
	# 新地形先建在临时节点里（不进场景 = 不可见），建完一次性换下旧的两个节点，
	# 所以不会出现「地面消失一段时间」的空洞。碰撞体一起换，两块表面几乎重合，
	# 玩家又只会在邻块触发升级，不存在踩着重叠碰撞体抖动的问题。
	var fine := Node3D.new()
	_cell_lod = 0
	await _build_chunk_terrain(rect, fine)
	if not is_inside_tree() or not is_instance_valid(root) or not _chunks.has(c):
		fine.free()
		rng.seed = back
		_chunk_target = null
		_building_chunk = Vector2i(2147483647, 2147483647)
		_chunk_async = false
		_stream_busy = false
		return
	var new_nodes: Array = fine.get_children()
	for ch in new_nodes:
		if ch is MeshInstance3D:
			(ch as MeshInstance3D).visible = false
	var old_nodes: Array = []
	for ch in root.get_children():
		if ch.has_meta(&"chunk_terrain"):
			old_nodes.append(ch)
	for ch in new_nodes:
		fine.remove_child(ch)
		root.add_child(ch)
	for ch in old_nodes:
		root.remove_child(ch)
		ch.queue_free()
	for ch in new_nodes:
		if ch is MeshInstance3D:
			(ch as MeshInstance3D).visible = true
	fine.free()
	# 补齐建壳时跳过的小件：顺序与 _build_chunk 一致——
	# 水草/崖壁先占点表，散布（只补小件）随后，资源最后（它要避开已落的东西）。
	_slice_phase = "水草"
	await _build_water_plants(rect)
	_slice_phase = "崖壁"
	await _build_cliffs(rect)
	_cell_lod = 2
	_slice_phase = "散布"
	await _place_chunk_cells(rect)
	if not is_inside_tree() or not is_instance_valid(root) or not _chunks.has(c):
		_cell_lod = 0
		rng.seed = back
		_chunk_target = null
		_building_chunk = Vector2i(2147483647, 2147483647)
		_chunk_async = false
		_stream_busy = false
		return
	_slice_phase = "资源"
	_spawn_chunk_resources(rect)
	await _build_chunk_grass(rect)
	_cell_lod = 0
	rng.seed = back
	await get_tree().process_frame
	if not is_inside_tree() or not is_instance_valid(root) or not _chunks.has(c):
		_chunk_target = null
		_building_chunk = Vector2i(2147483647, 2147483647)
		_chunk_async = false
		_stream_busy = false
		return
	_slice_phase = "批量"
	await _flush_chunk_batches(root)
	_chunk_target = null
	_chunk_async = false
	_slice_phase = ""
	_building_chunk = Vector2i(2147483647, 2147483647)
	_chunk_lod[c] = 0
	if _gen_done:
		await _apply_season_to_chunk(root)
	_stream_busy = false
	if STREAM_LOG:
		print("[world][chunk] 补细节 %s  用时 +%dms" % [c, Time.get_ticks_msec() - t0])

## 区块卸载时把属于该区块的全局状态剔掉（点表 + 季节材质缓存）。
## 判据统一用「点/实例中心是否落在该区块 rect 内」，与 _build_chunk 的 rect 同源。
func _prune_chunk_state(rect: Rect2) -> void:
	_tree_pts = _keep_outside(_tree_pts, rect)
	_rock_pts = _keep_outside(_rock_pts, rect)
	_meadow_pts = _keep_outside(_meadow_pts, rect)
	_shrub_pts = _keep_outside(_shrub_pts, rect)
	_item_pts = _keep_outside(_item_pts, rect)
	_fungus_pts = _keep_outside(_fungus_pts, rect)
	# GridStore 持有的是同一个 Array 引用，这里换成了新数组，旧 store 全部作废重建
	_reset_place_grids()
	# 文明：巨构节点挂在区块容器下，区块 free 时一起没了。_civ_done 不清的话，
	# 玩家走回来会看见一片空地（标记说「已生成」，实际节点已经没）。行
	var stale: Array = []
	for k in _civ_done:
		var c := _civ_cell_cached(k.x, k.y)
		if c.is_empty() or rect.has_point(c["pos"]):
			stale.append(k)
	for k in stale:
		_civ_done.erase(k)
	# 缓存只增不减会随无限行走无界增长；过阈值直接清空，重建一次只是几次 hash
	if _civ_cache.size() > 8192:
		_civ_cache.clear()

## T-009 §4 诊断用：点表的顺序敏感签名（只比内容与顺序，不做精确哈希）。
## 生成期共享表（_tree_pts/_rock_pts）是 _can_place 的判据；签名变了说明该块的
## 摆放前提变了，不是「同一输入算出不同结果」。
func _pts_sig(pts: Array[Vector3]) -> String:
	var h := 2166136261
	for p in pts:
		h = (h ^ int(round(p.x * 100.0))) * 16777619
		h = ((h ^ int(round(p.z * 100.0))) * 16777619) & 0x7fffffff
	return "%08x" % h

## 把落在 rect 内的点滤掉，返回新数组（点表元素是 Vector3，x/z 为世界坐标）。
func _keep_outside(pts: Array[Vector3], rect: Rect2) -> Array[Vector3]:
	var out: Array[Vector3] = []
	out.resize(pts.size())
	var k := 0
	for p in pts:
		if not rect.has_point(Vector2(p.x, p.z)):
			out[k] = p
			k += 1
	out.resize(k)
	return out

## 季节缓存以 mesh instance_id 为键；区块卸载时把该子树里的 mesh 对应项删掉。
func _prune_season_cache(subtree: Node) -> void:
	if subtree == null or _season_mat_orig.is_empty():
		return
	var ids := {}
	_collect_mesh_ids(subtree, ids)
	if ids.is_empty():
		return
	for key in _season_mat_orig.keys():
		var mid := String(key).get_slice(":", 0)
		if ids.has(mid.to_int()):
			_season_mat_orig.erase(key)
			_season_mat_base.erase(key)

func _collect_mesh_ids(n: Node, out: Dictionary) -> void:
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		out[(n as MeshInstance3D).mesh.get_instance_id()] = true
	elif n is MultiMeshInstance3D:
		var mmi := n as MultiMeshInstance3D
		if mmi.multimesh != null and mmi.multimesh.mesh != null:
			out[mmi.multimesh.mesh.get_instance_id()] = true
	for ch in n.get_children():
		_collect_mesh_ids(ch, out)


func _free_chunk(c: Vector2i) -> void:
	if not _chunks.has(c):
		return
	# 本块正在跨帧构建：此刻拆容器会让挂起的协程拿到已释放的 Node3D。
	# 不拆也没关系——它已经出圈，下一次 _update_stream 还会再调到这里。
	if c == _building_chunk:
		if not _deferred_free.has(c):
			_deferred_free.append(c)
		return
	var n: Node = _chunks[c]
	_chunks.erase(c)
	_chunk_lod.erase(c)
	_detail_queue.erase(c)
	if _zone_flat_color != 0:
		_flat_unbake_chunk(c)
	# 无限世界里区块会被反复建/拆，而下面三样都是「只增不减」的全局状态：
	#   1) _tree_pts/_rock_pts/_meadow_pts/_shrub_pts —— _can_place 的间距判据，
	#      不清就会出现「明明走过的地方已经卸载了，新树却被看不见的旧树挡住」，
	#      而且几百个区块后就变成几十万点的线性扫描；
	#   2) _season_mat_orig/_season_mat_base —— 以 mesh 的 instance_id 为键，
	#      区块地形 mesh 是每块新建的，行走越远这张表越大，是实打实的内存泄漏；
	#   3) GridStore 增量索引 —— 点表缩了以后它自己会重建（total < have 分支），
	#      但得先把点丢掉。
	_prune_chunk_state(_chunk_rect(c))
	_prune_season_cache(n)
	_gc_nodes.erase(c)
	n.queue_free()
	if STREAM_LOG:
		print("[world][chunk] 卸载 %s" % [c])

## 按区块建地形：与 _build_terrain 同一套取点/配色/索引逻辑，只是尺寸换成 CHUNK。
## 远环壳（lod=1）把网格降到 2 m（61×61 → 31×31，三角数 1/4）：这块地形在 60 m 之外，
## 顶点色/shader 细节在屏幕上本来就被压到几个像素，1 m 网格是纯浪费。
## 边界顶点落在偶数格点上，与相邻 lod0 区块的 1 m 格点完全重合（高度同源），
## 不会错位；两条边之间剩下的弦高细缝由 _add_chunk_skirt 的下垂裙边兜住。
## 冷地 uniform 的「兜底同步」：地形材质可能在世界初始化早期就建好了，
## 那时 _cold_cut_on 还是 false、_cold_site 还是零；选址之后只改 _ground_mat 一次，
## 之后任何一次材质重建都会把它丢掉。区块每次挂材质时都补写一遍最保险。
func _apply_cold_uniforms(m: Material) -> void:
	if m == null or not (m is ShaderMaterial):
		return
	if not _cold_cut_on or _cold_site == Vector2.ZERO:
		return
	var sm := m as ShaderMaterial
	sm.set_shader_parameter("cold_center", _cold_site)
	sm.set_shader_parameter("cold_snow_r", 22.0)
	sm.set_shader_parameter("cold_pool_r", COLD_RIM_BASE_R)
	sm.set_shader_parameter("cold_wet_w", COLD_SHORE_W)

func make_ground_material() -> Material:
	return _make_ground_material()
func _build_chunk_terrain(rect: Rect2, parent: Node) -> void:
	var st := STEP * 2.0 if _cell_lod == 1 else STEP
	var cols := int(round(rect.size.x / st))     # 每边格子数
	var np := cols + 1
	var verts := PackedVector3Array()
	var colors := PackedColorArray()
	verts.resize(np * np)
	colors.resize(np * np)
	var x0 := rect.position.x
	var z0 := rect.position.y
	# 1 m 节点表：这批顶点高度同时是预筛栅格（_gc_prepare）要用的同一批格点，
	# 存下来供它按段直读，避免同一点被两套系统各求一次。
	# 2 m 粗网格的格点与 1 m 节点表不同源，不能进 _gc_nodes（宽度/步长都对不上），
	# 否则 _gc_prepare 会按 61 步长读一张 31×31 的表 —— 宁可不缓存，也不能读错。
	var cc := _chunk_of(Vector3(x0 + CHUNK * 0.5, 0.0, z0 + CHUNK * 0.5))
	var node_h := PackedFloat32Array()
	if _gc_enabled and _gc_node_on and np == GC_NODE_SIDE:
		node_h.resize(np * np)
	# 第一遍只算高度；顶点色挪到法线之后（复用同一批邻格高差算坡度）
	# 让帧（2026-11-09）：流式区块走 _chunk_async；整图路径不置位，行为不变。
	var slice := Time.get_ticks_usec()
	var pf_t_h := slice
	var p2a := pf_t_h
	for iz in range(np):
		for ix in range(np):
			var x := x0 + ix * st
			var z := z0 + iz * st
			var i := iz * np + ix
			var hh := ground_h(x, z)
			if not node_h.is_empty():
				node_h[i] = hh
			verts[i] = Vector3(x, hh, z)
		if _chunk_async and (Time.get_ticks_usec() - slice) >= _chunk_slice_us:
			slice = Time.get_ticks_usec()
			await get_tree().process_frame
	if not node_h.is_empty():
		_gc_nodes[cc] = node_h
	_p2("A 高度场", p2a, "n=%d" % (np * np))
	# 2026-11-21 四轮：烘本块水线距离场（2 m 栅格）。必须在顶点高度已算完之后，
	# 因为块内格点直接复用 verts 的高度，块外 10 m padding 才走 ground_h。
	var p2b := Time.get_ticks_usec()
	_build_shore_dist(rect, verts, np, st, cc)
	_p2("B 岸线距离场", p2b)
	var sd: Dictionary = _shore_dist_cache.get(cc, {})
	# 法线用中心差分算。内点直接读已算好的邻格高度——数值与「解析中心差分」逐位相同
	# （同一批格点），但每块只需 4×60 次越界采样，而不是每格点 4 次 ground_h。
	# 2026-11-06 加大地貌后 ground_h 变贵（多 6~10 次噪声），这一项把区块构造成本拉回原量级。
	# 坡度顺手用同一批高差算出来，喂给 _ground_color，避免它自己再调两次 ground_h。
	var norms := PackedVector3Array()
	var slopes := PackedFloat32Array()
	var crev := PackedFloat32Array()   # 曲率代理（1/m）：给地面轮廓线用
	var aux := PackedVector3Array()    # (wet, canopy, rock)：地表四层的逐顶点辅助场
	norms.resize(np * np)
	slopes.resize(np * np)
	crev.resize(np * np)
	aux.resize(np * np)
	var inv_step2 := 1.0 / (st * st)
	var pf_t_m := Time.get_ticks_usec()
	var p2c := pf_t_m
	if _pf_on:
		_pf["eval"] = pf_t_m - pf_t_h
	for iz in range(np):
		for ix in range(np):
			var i := iz * np + ix
			var hl := verts[i - 1].y if ix > 0 else ground_h(x0 - st, z0 + iz * st)
			var hr := verts[i + 1].y if ix < cols else ground_h(x0 + (cols + 1) * st, z0 + iz * st)
			var hu := verts[i - np].y if iz > 0 else ground_h(x0 + ix * st, z0 - st)
			var hd := verts[i + np].y if iz < cols else ground_h(x0 + ix * st, z0 + (cols + 1) * st)
			var dhx := hl - hr
			var dhz := hu - hd
			norms[i] = Vector3(dhx, 2.0 * st, dhz).normalized()
			# 坡度必须用双轴：只取 z 方向的话，东/西朝向的崖壁会被判成平地，
			# 岩色只出现在南北向崖面上（配色看起来像一条条竖条纹）。
			slopes[i] = sqrt(dhx * dhx + dhz * dhz) / (2.0 * st)
			# 曲率代理 = 二阶差分均值（1/m）。与法线同一批邻格高度，不额外采样。
			# 平地恒 0；台缘/崖脚/脊线才非零——这是「墨线只出现在转折处」的判据来源。
			var d2x := (hl + hr - 2.0 * verts[i].y) * inv_step2
			var d2z := (hu + hd - 2.0 * verts[i].y) * inv_step2
			crev[i] = (absf(d2x) + absf(d2z)) * 0.5
		if _chunk_async and (Time.get_ticks_usec() - slice) >= _chunk_slice_us:
			slice = Time.get_ticks_usec()
			await get_tree().process_frame
	var col_t0 := Time.get_ticks_usec()
	for iz in range(np):
		for ix in range(np):
			var i := iz * np + ix
			var c := _ground_color(verts[i].x, verts[i].z, verts[i].y, slopes[i])
			# 顶点色 alpha = 离水距离 / 10 m，给 shader 的 vshore 用（RGB 保持原地面色）。
			if sd.is_empty():
				colors[i] = c
			else:
				var dd := _shore_grid_at(sd, verts[i].x, verts[i].z)
				colors[i] = Color(c.r, c.g, c.b,
						clampf(dd / SHORE_FADE_M, 0.0, 1.0) if dd >= 0.0 else 1.0)
			aux[i] = Vector3(_aux_wet, _aux_canopy, _aux_rock)
		if _chunk_async and (Time.get_ticks_usec() - slice) >= _chunk_slice_us:
			slice = Time.get_ticks_usec()
			await get_tree().process_frame
	if "--chunk-prof" in OS.get_cmdline_user_args():
		print("[prof] vcol+aux %dus verts=%d on=%s" % [
			Time.get_ticks_usec() - col_t0, np * np, str(_ground_layers)])
	_p2("C 法线+坡度", p2c)
	_p2("D 顶点色+辅助", col_t0)
	# 诊断开关：--chunk-accum-normals 不喂解析法线，退回 _terrain_finish 的逐三角累加
	# （与整图模式完全同口径）。用来判定块级明暗是「法线经 toon 量化」还是别的原因。
	if "--chunk-accum-normals" in OS.get_cmdline_user_args():
		_terrain_finish(verts, colors, cols, parent, PackedVector3Array(), crev, aux, st)
		if _pf_on:
			_pf["mesh"] = Time.get_ticks_usec() - pf_t_m
		return
	var p2e := Time.get_ticks_usec()
	_terrain_finish(verts, colors, cols, parent, norms, crev, aux, st)
	_p2("E _terrain_finish 合计", p2e)
	# P1.7：贴合地形的草地层。只在 1 m 近景网格上建；2 m 远块继续靠远景草。
	if _grass_carpet and st == STEP:
		var p2f := Time.get_ticks_usec()
		_build_grass_carpet(rect, verts, norms, colors, slopes, np, parent)
		_p2("F 草皮地毯", p2f)
	# lod=1 的 2 m 网格与相邻 lod0 的 1 m 边线之间有弦高细缝：挂一圈下垂裙边兜住。
	if st != STEP:
		_add_chunk_skirt(verts, colors, np, parent)
	if _pf_on:
		_pf["mesh"] = Time.get_ticks_usec() - pf_t_m

## P1.7 贴合地形的草地层：复用本块 1 m 地形顶点，逐顶点算草地门禁 alpha，
## 一张网格覆盖整块，纹理世界 UV 平铺。这样没有砖边、没有悬空、没有拼布三角。
var _grass_carpet_mat: ShaderMaterial = null

func _grass_carpet_material() -> ShaderMaterial:
	if _grass_carpet_mat != null:
		return _grass_carpet_mat
	var m := ShaderMaterial.new()
	m.shader = load("res://assets/cards/grass_carpet.gdshader")
	m.set_shader_parameter("albedo_tex", load("res://assets/cards/grass_carpet_512.png"))
	m.set_shader_parameter("tile", 1.9)
	m.set_shader_parameter("bright", 1.0)
	m.set_shader_parameter("detail", 1.0)
	_grass_carpet_mat = m
	return m

func _build_grass_carpet(rect: Rect2, verts: PackedVector3Array,
		norms: PackedVector3Array, colors: PackedColorArray,
		slopes: PackedFloat32Array, np: int, parent: Node) -> void:
	if _rect_near_cold(rect):
		return
	var alpha := PackedFloat32Array()
	alpha.resize(np * np)
	for iz in range(np):
		for ix in range(np):
			var i := iz * np + ix
			var x := verts[i].x
			var z := verts[i].z
			var h := verts[i].y
			alpha[i] = 0.0
			if h < water_level_at(x, z) + 0.15 or h < WATER_Y + 0.18:
				continue
			if _in_spot_water(x, z, h):
				continue
			if _mine_strength(x, z) > 0.03:
				continue
			if _glass_cut_on and Vector2(x, z).distance_to(_glass_site) < GLASS_R + 12.0:
				continue
			var sl := slopes[i]
			if sl > 1.4:
				continue
			var wet_base := _quick_wet_base(x, z, h, 20.0)
			var br := _barren_at(x, z, h, wet_base)
			var grove_q := _grove_mask(x, z)
			var gb := _grass_biome(h, br, grove_q, x, z)
			var gmul: float = COVER_RULES.grass_gain(gb)
			if gmul < 0.03:
				continue
			if not _ground_veg_ok(x, z, h, grove_q, br, gb):
				continue
			var a := 1.0
			# 陡坡草皮会被拉长；只在高坡度整块退掉，不做半透明（alpha 裁剪会把
			# 0.3~0.45 的过渡区整片挖掉，露出地形形成「浅色拼板」）。
			if sl > 1.05:
				a = 0.0
			alpha[i] = a
	var gv := PackedVector3Array()
	var gn := PackedVector3Array()
	var gc := PackedColorArray()
	gv.resize(np * np)
	gn.resize(np * np)
	gc.resize(np * np)
	for i in range(np * np):
		gv[i] = verts[i] + Vector3(0.0, 0.08, 0.0)
		gn[i] = norms[i]
		# 顶点色只带 alpha 门禁；RGB 必须白，否则会被乘进 ALBEDO（地形色二次相乘 → 发黑）。
		gc[i] = Color(1.0, 1.0, 1.0, alpha[i])
	var gi := PackedInt32Array()
	for iz in range(np - 1):
		for ix in range(np - 1):
			var i0 := iz * np + ix
			var i1 := i0 + 1
			var i2 := i0 + np
			var i3 := i2 + 1
			if maxf(maxf(alpha[i0], alpha[i1]), maxf(alpha[i2], alpha[i3])) < 0.02:
				continue
			# 顶面朝上：i0→i2→i1；cull_disabled 只是保险。
			gi.append_array(PackedInt32Array([i0, i2, i1, i1, i2, i3]))
	if gi.is_empty():
		return
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = gv
	arr[Mesh.ARRAY_NORMAL] = gn
	arr[Mesh.ARRAY_COLOR] = gc
	arr[Mesh.ARRAY_INDEX] = gi
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mi := MeshInstance3D.new()
	mi.name = "GrassCarpet"
	mi.mesh = mesh
	mi.material_override = _grass_carpet_material()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.set_meta(&"chunk_terrain", true)
	parent.add_child(mi)

## 远环壳地形的接缝裙边：沿四条边把表面顶点向下复制一层，只做视觉、不进碰撞。
## 相邻 lod0 的边缘比本块多一排中点顶点，两条边之间会裂出毫米~厘米级的缝；
## 裙边保证从任何角度看到的都是「地面侧面」而不是天空。
func _add_chunk_skirt(surface: PackedVector3Array, col: PackedColorArray,
		np: int, parent: Node) -> void:
	const DROP := 1.2
	var sv := PackedVector3Array()
	var sc := PackedColorArray()
	var idx := PackedInt32Array()
	# 四条边的顶点下标顺序（首尾相连，角点重复出现两次也无妨，不影响遮盖）
	var runs: Array = []
	var top: Array = []
	for ix in range(np):
		top.append(ix)
	runs.append(top)
	var right: Array = []
	for iz in range(np):
		right.append(iz * np + np - 1)
	runs.append(right)
	var bottom: Array = []
	for ix in range(np - 1, -1, -1):
		bottom.append((np - 1) * np + ix)
	runs.append(bottom)
	var left: Array = []
	for iz in range(np - 1, -1, -1):
		left.append(iz * np)
	runs.append(left)
	for run in runs:
		var base := sv.size()
		for k in run.size():
			var vi := int(run[k])
			var p: Vector3 = surface[vi]
			sv.append(p)
			sv.append(p - Vector3(0.0, DROP, 0.0))
			var c: Color = col[vi]
			sc.append(c)
			sc.append(c.darkened(0.25))
		for k in range(run.size() - 1):
			var a := base + k * 2
			# 两面都写：裙边从内/外看都该被遮住，省去按边算绕序的麻烦
			idx.append_array(PackedInt32Array([a, a + 1, a + 2, a + 2, a + 1, a + 3,
				a, a + 2, a + 1, a + 2, a + 3, a + 1]))
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = sv
	arr[Mesh.ARRAY_COLOR] = sc
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _make_ground_material()
	_apply_cold_uniforms(mi.material_override)
	# 裙边也算区块地形的一部分：升级换 1 m 网格时跟随旧网格一起撤掉，
	# 否则细网格上面会永远挂着一圈 2 m 时代的暗色垂帘。
	mi.set_meta(&"chunk_terrain", true)
	parent.add_child(mi)

func _build_chunk_water(rect: Rect2, parent: Node) -> void:
	if "--no-water" in OS.get_cmdline_user_args():
		return
	await _build_water(rect, parent)
	_build_spot_water(rect, parent)

## 每区块一套自己的栅格朝向。
## 旧实现所有区块共用同一张轴向世界网格，而 60 m 恰好是 2.5 / 2.6 的整数倍，
## 于是整张地图的格线一路对齐到区块边界——这就是「一排排」的第一层根因。
func _scatter_lattice(c: Vector2i, cell: float, layer: int) -> Vector2:
	var h := hash([int(seed_value), c.x, c.y, int(round(cell * 100.0)), layer])
	var ang := (float(h % 100003) / 100003.0) * TAU
	return Vector2(cos(ang), sin(ang))

## 蓝噪声点集：Bridson Poisson-disk，同 seed 逐位可复现。
## 2026-12-02：草簇候选从「旋转格点 + 满格抖动」换成真 Poisson 最小间距。
## 旋转格点只打散方向，点仍按固定间距成排；Poisson 的最小距离是硬约束，
## 俯视下没有方向性条带，也不会出现两株贴在一起的「双点」。
func _blue_noise_points(rect: Rect2, min_dist: float, salt: int) -> PackedVector2Array:
	var out := PackedVector2Array()
	var rr := RandomNumberGenerator.new()
	rr.seed = int(hash([seed_value, int(round(rect.position.x)), int(round(rect.position.y)),
			int(round(rect.size.x)), salt]))
	var cell := min_dist / sqrt(2.0)
	var gw := maxi(int(ceil(rect.size.x / cell)), 1)
	var gh := maxi(int(ceil(rect.size.y / cell)), 1)
	var grid := PackedInt32Array()
	grid.resize(gw * gh)
	grid.fill(-1)
	var active: Array[int] = []
	var first := Vector2(rr.randf_range(rect.position.x, rect.end.x),
			rr.randf_range(rect.position.y, rect.end.y))
	out.append(first)
	active.append(0)
	grid[clampi(int((first.y - rect.position.y) / cell), 0, gh - 1) * gw
			+ clampi(int((first.x - rect.position.x) / cell), 0, gw - 1)] = 0
	var guard := 0
	while not active.is_empty() and guard < 400000:
		guard += 1
		var ai := rr.randi_range(0, active.size() - 1)
		var p := out[active[ai]]
		var found := false
		for _try in range(24):
			var ang := rr.randf() * TAU
			var rad := rr.randf_range(min_dist, min_dist * 2.0)
			var np := p + Vector2(cos(ang), sin(ang)) * rad
			if np.x < rect.position.x or np.x > rect.end.x \
					or np.y < rect.position.y or np.y > rect.end.y:
				continue
			var ci := int((np.x - rect.position.x) / cell)
			var cj := int((np.y - rect.position.y) / cell)
			var ok := true
			for oy in range(-2, 3):
				for ox in range(-2, 3):
					var ii := ci + ox
					var jj := cj + oy
					if ii < 0 or jj < 0 or ii >= gw or jj >= gh:
						continue
					var qi := grid[jj * gw + ii]
					if qi >= 0 and out[qi].distance_squared_to(np) < min_dist * min_dist:
						ok = false
						break
				if not ok:
					break
			if ok:
				grid[cj * gw + ci] = out.size()
				out.append(np)
				active.append(out.size() - 1)
				found = true
				break
		if not found:
			active.remove_at(ai)
	return out

## 散布域扭曲：两层不同波长把格点推离原位（压出成团与小片空白，并把
## 「单一格距」的谱能量摊成一条带，而不是一个尖峰）。
func _scatter_warp(x: float, z: float) -> Vector2:
	var a := _n_warp.get_noise_2d(x, z)
	var b := _n_warp.get_noise_2d(x + 647.3, z - 293.7)
	var c := _n_warp2.get_noise_2d(x, z)
	var d := _n_warp2.get_noise_2d(x - 411.9, z + 733.1)
	return Vector2(a * 0.55 + c * 0.16, b * 0.55 + d * 0.16)

## 区块内的散布格：与 _place_stream_cells 同构，但候选网格由区块决定
## （先判区块/半径再算水位——整图版是先算水位再判，逐点两次噪声，分块会被放大 9 倍）。
##
## 2026-11-08 地面临界（B 阶段）：原来的候选点是「轴向格 + 42% 抖动」，
## 站上去看就是一圈圈一排排。改成两层抖动格：每层各自旋转一个区块哈希角、
## 抖动吃满整格、再过一道双频域扭曲；每块候选总数与旧实现持平（625），
## 期望密度不变，但格线不再跨区块对齐，相邻行之间也不再留 0.4 m 无落点走廊。
func _rect_near_cold(rect: Rect2, pad: float = 26.0) -> bool:
	if _cold_site == Vector2.ZERO:
		return false
	var p := Vector2(
		clampf(_cold_site.x, rect.position.x, rect.end.x),
		clampf(_cold_site.y, rect.position.y, rect.end.y)
	)
	return p.distance_to(_cold_site) < pad

func _rect_near_glass(rect: Rect2, pad: float = 26.0) -> bool:
	if _glass_site == Vector2.ZERO:
		return false
	var p := Vector2(
		clampf(_glass_site.x, rect.position.x, rect.end.x),
		clampf(_glass_site.y, rect.position.y, rect.end.y)
	)
	return p.distance_to(_glass_site) < pad

func _place_chunk_cells(rect: Rect2) -> void:
	if _rect_near_cold(rect):
		return
	var cell := SPREAD_STEP
	var c0 := _chunk_of(Vector3(rect.get_center().x, 0.0, rect.get_center().y))
	var _d0 := _diag_begin("spread", c0)
	await _gc_prepare(c0)
	var cx0 := rect.position.x + rect.size.x * 0.5
	var cz0 := rect.position.y + rect.size.y * 0.5
	var half := rect.size.x * 0.5
	# 旧循环是 range(nx+1)：25×25，缝上那行/列与邻块重复，共 625 个候选。
	var n_old := int(round(rect.size.x / cell)) + 1
	var target := float(n_old * n_old)
	var area := rect.size.x * rect.size.y
	var lats := []
	for i in 2:
		var lc: float = cell if i == 0 else cell * 1.618
		var cells := area / (lc * lc)
		var want: float = target * (0.82 if i == 0 else 0.18)
		lats.append({"cell": lc, "share": clampf(want / cells, 0.0, 1.0)})
	var slice := Time.get_ticks_usec()
	for li in lats.size():
		var lc: float = lats[li]["cell"]
		var share: float = lats[li]["share"]
		var lat := _scatter_lattice(c0, lc, li)
		var ca: float = lat.x
		var sa: float = lat.y
		var reach := int(ceil(rect.size.x * 0.72 / lc)) + 2
		for iz in range(-reach, reach + 1):
			for ix in range(-reach, reach + 1):
				var bx := float(ix) * lc
				var bz := float(iz) * lc
				var x := cx0 + bx * ca - bz * sa + rng.randf_range(-lc * 0.5, lc * 0.5)
				var z := cz0 + bx * sa + bz * ca + rng.randf_range(-lc * 0.5, lc * 0.5)
				var wp := _scatter_warp(x, z)
				x += wp.x
				z += wp.y
				# 严格收在块内：允许越界会在缝上叠出双倍密度脊（旧的 +1 行/列就是这个）
				if absf(x - cx0) >= half or absf(z - cz0) >= half:
					continue
				if share < 0.999 and rng.randf() > share:
					continue
				# r = 到出生点的距离，只用于出生营地净空（_place_cell 的径向门），不是世界边界。
				var r := Vector2(x, z).distance_to(SPAWN_XZ)
				# 旧代码这里是 if r > SIZE * 0.5: continue —— 等于给世界画了个 120 m 隐形墙：
				# 墙外地形/水/草照常长，树、石、灌木、采集物、草甸却全停，俯视一圈硬环。
				if _is_water(x, z):
					continue
				# 玻璃原内不长树/石/灌木/草垫：不只玻璃盘，连灰烬环一起清空，
				# 边缘区块才不会把绿意伸进黑壳。
				if _glass_cut_on and Vector2(x, z).distance_to(_glass_site) < GLASS_R + 12.0:
					continue
				_region_cells += 1
				var _tp := 0
				if _pf_on:
					_tp = Time.get_ticks_usec()
				_place_cell(x, z, r)
				if _pf_on:
					_pf_sub["place"] = int(_pf_sub["place"]) + (Time.get_ticks_usec() - _tp)
				# 让帧下沉到候选级（2026-11-09）：原来在 for iz 末尾才检查一次，
				# 一行 25~27 个候选 × ~1.6 ms 会攒出 40 ms+ 的单帧；挪进内层后
				# 单帧 ≈ 6 ms 预算 + 一个候选的耗时。只影响切分，不碰 rng/判定。
				if (Time.get_ticks_usec() - slice) >= _chunk_slice_us:
					slice = Time.get_ticks_usec()
					var _ty := 0
					if _pf_on:
						_ty = Time.get_ticks_usec()
					_gc_pause()
					await get_tree().process_frame
					_gc_resume()
					if _pf_on:
						_pf_sub["yield"] = int(_pf_sub["yield"]) + (Time.get_ticks_usec() - _ty)
	_diag_end(_d0)
	_gc_release()

## 区块内的细草：只在这一块的范围里撒，判据沿用 _build_grass_dense 的
## 「边缘 fringe / 河岸 / 林缘」，去掉「绕聚落 52 m」那一层（区块本身就是范围）。
# ================================================================ 群落专项植被
# 用户口径（2026-11-20，BIOME_VEG §3）：
#   ① 每个群落有自己的代表植被——沼泽/湿地=芦苇、旱原=仙人掌；
#   ② 草地的短草像《我的世界》一样**可清理**，暂不掉落东西；
#   ③ 纤维只能从**独立的高草丛**采（短草清掉=白清，想采纤维得找高草）；
#   ④ 各场景的资源与摆放都要站得住（密林不缺绳、旱原不缺路标、雪线不装点）。
#
# 为什么单独一遍、而不是塞进 _place_chunk_cells 的大循环：
#   大循环用的是**共享 rng**，往里加一次 randf() 就会把后面两千行的布点整体重掷
#   （同一 seed 的树/石/草全变样）。这一遍用独立 RNG，把"加植被"变成纯增量。
const VegTable := preload("res://scripts/play/veg_table.gd")
const VEG_CELL := 3.0
const VEG_BIOME_CELL := 12.0
# 矿脉：独立于植被的粗格。9 m 一格，一块 64 m 区块约 7~8 个候选，
# 再按群落/海拔筛，期望每 2~3 个区块见到一处矿，不把山腰铺成矿场。
const ORE_CELL := 9.0
const ORE_CHANCE := 0.022
# 矿区（2026-11-23）：普通地面不再撒石头，岩石/矿石只在两处解析矿区聚簇。
const MINE_ZONE_R := 54.0
const MINE_MIN_DIST := 150.0
const MINE_SEARCH_R := 520.0
const MINE_ZONE_GAP := 120.0

var _veg_bgrid := {}     # "i:j" → 群落 id（12 m 一格，落点取最近格）
var _veg_bcount := {}    # 本区块每资源键落了几株
var _veg_breject := {}   # 本区块每资源键被避让/水位/坡度挡了几次（调表时看这个）
var _grass_mmis: Array = []   # 登记了 clear_pos 的草批次（区块卸载后自动失效，读时查 valid）
var _veg_total := {}          # 全进程累计（含批量通道的芦苇——批量实例没有节点，只能在这里数）
var _veg_by_biome := {}       # "群落|资源键" → 累计株数（探针按群落核对"几种植物"）
var _grass_by_biome := {}     # "群落|草型" → 累计接受格数（短草分布审计，2026-11-21）
var _grass_cells_by_biome := {}  # 群落 → 参与掷骰的候选格数（和接受数一起算接受率）
var _tree_by_biome := {}      # "群落|树种" → 累计落树数（乔木分布审计，2026-11-21）
var _veg_force := ""          # 调试：-- --veg-force=desert 强制所有格子按该群落落植被

## 割掉 pos 周围 radius 内最近的几株短草。**不掉落任何东西**（用户 2026-11-20 口径：
## 短草只负责"能清"，纤维得去找独立的高草）。
## 返回真正割掉的株数——0 表示这儿本来就没草，调用方据此决定要不要消费点击、要不要提示。
func clear_grass_at(pos: Vector3, radius: float, limit: int = 8) -> int:
	var r2 := radius * radius
	var cand: Array = []
	var drop: Array = []
	for mmi in _grass_mmis:
		if not is_instance_valid(mmi):
			drop.append(mmi)
			continue
		var arr: PackedVector3Array = mmi.get_meta(&"clear_pos", PackedVector3Array())
		if arr.is_empty():
			continue
		var hidden: Dictionary = mmi.get_meta(&"clear_hidden", {})
		for i in range(arr.size()):
			if hidden.has(i):
				continue
			var dx := arr[i].x - pos.x
			var dz := arr[i].z - pos.z
			var d2 := dx * dx + dz * dz
			if d2 <= r2:
				cand.append([d2, mmi, i])
	for e in drop:
		_grass_mmis.erase(e)
	if cand.is_empty():
		return 0
	cand.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
	var done := 0
	for e in cand:
		if done >= limit:
			break
		var mmi: MultiMeshInstance3D = e[1]
		var idx: int = e[2]
		var mm := mmi.multimesh
		if mm == null:
			continue
		# 藏到地下一千米：不动 basis、不改实例数，代价只有一次 set_instance_transform。
		# （把缩放写成 0 会让法线退化，个别驱动上会出现 NaN 偶发整批消失）
		var xf := mm.get_instance_transform(idx)
		xf.origin.y -= 1000.0
		mm.set_instance_transform(idx, xf)
		var hidden: Dictionary = mmi.get_meta(&"clear_hidden", {})
		hidden[idx] = true
		mmi.set_meta(&"clear_hidden", hidden)
		# custom_aabb 会被"最远实例"带着长到 1000 m 外，必须复位成区块自身包围盒，
		# 否则整块草的视锥剔除失效（一割草，全图草批次常驻渲染）
		mmi.custom_aabb = mmi.get_meta(&"clear_aabb", mmi.custom_aabb)
		done += 1
	if done > 0:
		_veg_cleared = int(_veg_cleared) + done
	return done

var _veg_cleared := 0

func _veg_biome_at(x: float, z: float, origin: Vector2) -> String:
	var i := int(floor((x - origin.x) / VEG_BIOME_CELL))
	var j := int(floor((z - origin.y) / VEG_BIOME_CELL))
	var k := "%d:%d" % [i, j]
	if _veg_bgrid.has(k):
		return _veg_bgrid[k]
	var b := biome_at(x, z)
	_veg_bgrid[k] = b
	return b

func _place_biome_veg(rect: Rect2) -> void:
	var origin := rect.position
	var size := rect.size
	if size.x <= 0.0 or size.y <= 0.0:
		return
	# 独立随机流：本函数**不读也不写** rng.state。
	# 种子掺进区块坐标，保证同样的区块每次重建落点完全一致（流式升级 lod 不会"变样"）。
	var vr := RandomNumberGenerator.new()
	vr.seed = hash([SEED, int(origin.x), int(origin.y), 0x564547])
	_veg_bgrid.clear()
	_veg_bcount.clear()
	_veg_breject.clear()
	var nx := int(ceil(size.x / VEG_CELL))
	var nz := int(ceil(size.y / VEG_CELL))
	for iz in range(nz):
		for ix in range(nx):
			var x := origin.x + (ix + 0.5) * VEG_CELL + vr.randf_range(-1.28, 1.28)
			var z := origin.y + (iz + 0.5) * VEG_CELL + vr.randf_range(-1.28, 1.28)
			# —— 粗筛（便宜的先来）：水里、路面、广场、村界内都不落
			if _is_water(x, z) or _trail_dist(x, z) < 1.05 or _in_plaza(x, z):
				continue
			# P0 水源净空：绿洲/渗水的池面中心不落群落植被（见 _water_source_zones）。
			if _near_water_source(x, z, 0.8):
				continue
			if _in_settlement(x, z, 0.5) or _in_poi(x, z, 0.5):
				continue
			var sl := _slope_deg(x, z)
			if sl > 26.0:
				continue
			var h := ground_h(x, z)
			# 2026-11-23 矿区岩地：群落植被整格不下（蕨/灌/草把/浆果/枯木/芦苇全跳过），
			# 只留矿石与岩石；否则矿区的岩石地面又会从草缝里长回「草坡」。
			if _mine_strength(x, z) > 0.03:
				continue
			var bid := _veg_biome_at(x, z, origin)
			# 地面色门禁（2026-11-21 三轮）：本函数用独立 vr 流，跳过不影响主 rng。
			# 泥/裸土上只留水岸件（芦苇）与枯木/菌，蕨/灌/草把/浆果一律不落。
			var veg_ok := true
			if _veg_force == "":
				var wb: float = _quick_wet_base(x, z, h, 20.0)
				veg_ok = _ground_veg_ok(x, z, h, _grove_mask(x, z),
						_barren_at(x, z, h, wb), bid)
			if _veg_force != "":
				bid = _veg_force
			else:
				# —— 群落归属硬校验（2026-11-21）——
				# 12 m 的 _veg_biome_at 只负责"选表"，落点必须回到**这一点**再判一次：
				# 否则边界 12 m 内的沙丘会借到草原表（长草）、湖畔会把芦苇送进林子。
				# 这里用已算好的 h/slope，避免再走 26 次 ground_h。
				if _biome_classify_hs(x, z, h, sl) != bid:
					_veg_breject["boundary"] = int(_veg_breject.get("boundary", 0)) + 1
					continue
			var rules: Array = VegTable.rules_for(bid)
			if rules.is_empty():
				continue
			var lvl := water_level_at(x, z)
			if h < lvl + 0.10:
				continue
			for rule in rules:
				if vr.randf() >= float(rule["p"]):
					continue
				var key := String(rule["res"])
				# 矿区清树：地表岩石收进矿区后，矿区里若还站着成片针叶/阔叶，
				# 视觉上仍是「普通山坡长了几块石头」，读不出矿区。核心 94% 不落，
				# 边缘按 _mine_strength 的羽化自然过渡（只影响独立 vr 流，不动主 rng）。
				if key.begins_with("trees/"):
					var mine_ms_v := _mine_strength(x, z)
					if mine_ms_v > 0.02 and vr.randf() < 0.94 * mine_ms_v:
						_veg_breject["mine_tree"] = int(_veg_breject.get("mine_tree", 0)) + 1
						continue
				if not veg_ok and (key.begins_with("ferns/") or key.begins_with("shrubs/") \
						or key.begins_with("harvest/fiber") or key.begins_with("harvest/berry")):
					_veg_breject["mud_veg"] = int(_veg_breject.get("mud_veg", 0)) + 1
					continue
				var smax := float(rule.get("slope_max", 18.0))
				if sl > smax:
					_veg_breject[key] = int(_veg_breject.get(key, 0)) + 1
					continue
				# 水位带：芦苇只长在"脚泡在水里、根不淹死"的那一窄条
				if bool(rule.get("water", false)):
					var band: Array = rule.get("band", [])
					if not _water_within(x, z, 8.0):
						_veg_breject[key] = int(_veg_breject.get(key, 0)) + 1
						continue
					if band.size() == 2:
						var dh := h - lvl
						if dh < float(band[0]) or dh > float(band[1]):
							_veg_breject[key] = int(_veg_breject.get(key, 0)) + 1
							continue
				# 芦苇是"水岸件"里唯一绕过地面色门禁的：但它也必须贴着水线，
				# 不能顺着 0.05~1.6 m 的band 爬到干泥滩上（否则照片里就是"干土上长芦苇"）。
				if key == "water/reeds_green" and _shore_mud_at(x, z, h) > 0.35:
					_veg_breject["reeds_mud"] = int(_veg_breject.get("reeds_mud", 0)) + 1
					continue
				# 高海拔蘑菇：48 m 的草甸仍长红伞菌，和雪线/高山草完全不是一套语言。
				# 采集表里 `harvest/shroom_*` 是通用权重，不按高度；这里补硬门禁（35 m 以上不长菌）。
				# P0 例外：snow 行的「雪下菌」本来就是 h>86 的雪线食物，不能一起吃这道禁。
				if h > 35.0 and bid != "snow" and key.begins_with("harvest/shroom"):
					_veg_breject["shroom_h"] = int(_veg_breject.get("shroom_h", 0)) + 1
					continue
				# 林下件（蕨/蘑菇）必须真的在树冠下：6 m 内至少一棵树。
				# `_grove_mask` 是连续场，林缘空旷处也能 >0.45，只靠它会铺出"草坪上的蕨"。
				if _veg_force == "" and bid == "forest" and (key.begins_with("ferns/") or key.begins_with("harvest/shroom")):
					if _tree_count_near(x, z, 6.0) <= 0:
						_veg_breject["understory"] = int(_veg_breject.get("understory", 0)) + 1
						continue
				# 成丛：芦苇/高草 1~6 株挤在一臂之内，单株散点会读成"撒胡椒"
				var clump: Array = rule.get("clump", [1, 1])
				var n := vr.randi_range(int(clump[0]), int(clump[1]))
				for ci in range(n):
					var px := x
					var pz := z
					if n > 1:
						var ang := vr.randf() * TAU
						var rad := sqrt(vr.randf()) * 0.55 * n
						px += cos(ang) * rad
						pz += sin(ang) * rad
					# 避让：树/石/灌木/既有采集物都要让开。共用 _spot_ok 是为了
					# 和既有散布用**同一套**间距口径，不然新植被会插进树心里。
					if not _spot_ok(px, pz, 1.05, smax, 1.05):
						_veg_breject[key] = int(_veg_breject.get(key, 0)) + 1
						continue
					# 灌木的叶片半径比登记点大：只按 1.05 m 避石，视觉上会变成"绿顶盖在石头上"。
					# 这里按灌丛实际半宽再让一次，和 _place_cell 的 1.55 m 同口径。
					if key.begins_with("shrubs/") and not _can_place_rock(px, pz, 2.40):
						_veg_breject[key] = int(_veg_breject.get(key, 0)) + 1
						continue
					if _is_water(px, pz):
						continue
					# 玻璃壳上不长仙人掌/枯木/灌件：群落植被是独立随机流，
					# 不共享 _place_chunk_cells 的门禁，必须在这里单独挡。
					if _glass_cut_on and Vector2(px, pz).distance_to(_glass_site) < GLASS_R + 12.0:
						continue
					var sc := vr.randf_range(float(rule["scale"][0]), float(rule["scale"][1]))
					var y := _min_ground(px, pz, 0.35) - 0.03
					var res := key
					var hv := String(rule.get("harvest", ""))
					if hv != "":
						# 高草：逐实例（采集物不进批量通道），两态交给 harvestable。
						# 注意 _spawn_model 的 allow_batch=false —— 批量实例没有节点，
						# 挂不上 interactable，这是"高草能采、短草不能"的技术分界线。
						var inst := _spawn_model(res, px, y, pz, sc, false, 0.0, {}, false)
						if inst == null:
							continue
						var meta := {"res": res, "kind": "harvest",
							"yield": hv, "yield_amount": int(rule.get("amount", 1))}
						var rt := float(rule.get("respawn", 0.0))
						if rt > 0.0:
							meta["respawn_time"] = rt
						_attach_harvestable(inst, meta, res, sc)
						inst.set_meta(&"biome_veg", res)
						inst.add_to_group(&"biome_veg")
						_claim_item(px, pz)
					else:
						var col := float(rule.get("collide", 0.0))
						var bt := _biome_model_tint(bid)
						# 2026-11-21：node 路径原本只吃 inst_col（那是批量 MultiMesh 的通道），
						# 单实例树没有 meta.biome 就永远拿不到群落色。这里把 biome 补进 meta，
						# 树材质才能和批量件一样吃到 _biome_model_tint。
						var bmeta := {"biome": bid}
						var inst2 := _spawn_model(res, px, y, pz, sc,
							col > 0.0, col, bmeta, true, Color(bt.r, bt.g, bt.b, 0.90), 1.0)
						# 探针要能按"这类植被"数出来：给实例打个 meta（不影响渲染/存档）
						if inst2 != null:
							inst2.set_meta(&"biome_veg", res)
							inst2.add_to_group(&"biome_veg")
						# 仙人掌挡路：登记进 _shrub_pts，后续资源/植被都会绕开它
						if col > 0.0:
							_shrub_pts.append(Vector3(px, 0, pz))
						# 灌木同理：它没有碰撞，但后续落点要按它的半径避让，
						# 不然蕨/高草会长进灌木心里（全局散布那条也是这么登记的）
						elif res.begins_with("shrubs/"):
							_shrub_pts.append(Vector3(px, 0, pz))
					_veg_bcount[key] = int(_veg_bcount.get(key, 0)) + 1
					_veg_total[key] = int(_veg_total.get(key, 0)) + 1
					var bk := bid + "|" + key
					_veg_by_biome[bk] = int(_veg_by_biome.get(bk, 0)) + 1
	if not _veg_bcount.is_empty():
		var parts := PackedStringArray()
		for k in _veg_bcount:
			parts.append("%s×%d" % [k, int(_veg_bcount[k])])
		var rej := 0
		for k in _veg_breject:
			rej += int(_veg_breject[k])
		print("[world][biomeveg] c=(%d,%d) %s（被避让/坡度/水位挡掉 %d 次）" % [
			int(origin.x / CHUNK), int(origin.y / CHUNK), " ".join(parts), rej])

## 矿石专项（2026-11-21）：铁矿/煤矿先作为「可开采的露头」，不是地下矿层。
##
## 分布口径：
##   · 铁矿：34~122 m 的岩石坡（高山/雪线/旱原/沙漠），7 m 内至少一块普通岩石；
##   · 煤矿：12~72 m 的沉积带（密林/草原/高山/旱原），密林或 10 m 内有树；
##   · 一块 64 m 区块期望 0.3~0.6 处，矿与矿之间至少隔 2.4 m（_spot_ok + _can_place_rock）。
## 随机流：独立 orng（种子掺区块坐标），不读写全局 rng；树/石/草位置不变。
## 交互：逐实例 node + Harvestable，按住 2.2 s 开采，铁矿 600 s / 煤矿 480 s 回填。
func _apply_ore_clear_material(inst: Node, ore: String = "") -> void:
	# 矿石专用材质：顶点色直出，不走 _snow_shader，也不吃季节 tint。
	# 铁锈红/煤黑在任何群落都能被认出来；代价是矿脉不随季节整体偏色，
	# 但矿脉本来就该是“异质”的，宁可保持可读性。
	var m := StandardMaterial3D.new()
	# 铁矿顶点色是偏亮的橙，强光下会读成「胡萝卜」；乘一层暖褐压回锈红。
	m.albedo_color = Color(0.84, 0.72, 0.62) if ore == "iron_ore" else Color(0.94, 0.95, 0.96)
	m.vertex_color_use_as_albedo = true
	m.roughness = 1.0
	m.metallic = 0.0
	m.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).material_override = m

## 在指定点放一块矿石。_place_ores 的常规扫描与「矿区中心成簇」共用这一条，
## 保证碰撞/朝向/材质/采集组件的口径只有一份。
func _spawn_ore_node(ore: String, x: float, z: float, sc: float, yaw: float,
		hint_bid: String = "", force: bool = false) -> Node:
	var cr := float(ROCK_RADIUS.get(ore, 0.8)) * sc
	if not force and not _can_place_rock(x, z, cr):
		return null
	var yy := _rock_y(ore, x, z, sc)
	var res := "rocks/" + ore
	var inst := _spawn_model(res, x, yy, z, sc, true, cr, {}, false,
		Color(0, 0, 0, 0), 1.0, yaw)
	if inst == null:
		return null
	_apply_ore_clear_material(inst, ore)
	_rock_pts.append(Vector3(x, cr, z))
	_rock_max_r = maxf(_rock_max_r, cr)
	var yield_kind := "coal" if ore == "coal_ore" else "iron_ore"
	var meta := {
		"res": res, "kind": "ore", "yield": yield_kind, "yield_amount": 1,
		"hold_time": 2.2, "verb": "开采",
		# P1：铁矿/煤矿都必须有镐。石镐就能开，铁镐/黑曜石镐只加快，避免铁器线自锁。
		"tool_gate": ["stone_pickaxe", "iron_pickaxe", "obsidian_pickaxe"],
		"respawn_time": 600.0 if ore == "iron_ore" else 480.0,
	}
	_attach_harvestable(inst, meta, res, sc)
	inst.set_meta(&"ore_kind", ore)
	inst.set_meta(&"biome", hint_bid)
	inst.add_to_group(&"ore_node")
	return inst

## 矿区矿脉：不再把 14 块矿随机撒成一个圆，而是 3 条主脉 + 3 条卫星脉。
## 一条脉沿切向排 2~5 块，局部咬合，读起来是「露头矿线」而不是「矿石堆」。
func _mine_ore_ok(kind: String, x: float, z: float) -> bool:
	if _mine_kind(x, z) != kind:
		return false
	if _is_water(x, z) or _slope_deg(x, z) > 32.0:
		return false
	var h := ground_h(x, z)
	if kind == "iron":
		return h >= 26.0 and h <= 112.0
	return h >= 8.0 and h <= 62.0

func _spawn_mine_host(rk: String, x: float, z: float, sc: float,
		yaw: float) -> void:
	var cr := float(ROCK_RADIUS.get(rk, 0.8)) * sc
	var yy := _rock_y(rk, x, z, sc)
	var inst := _spawn_model(_rock_res(rk), x, yy, z, sc, false, cr,
		{}, false, Color(0, 0, 0, 0), 1.0, yaw)
	if inst != null:
		_rock_pts.append(Vector3(x, cr, z))
		_rock_max_r = maxf(_rock_max_r, cr)

func _place_mine_vein(mr: RandomNumberGenerator, kind: String, ore: String,
		cx: float, cz: float, ang: float, count: int,
		smin: float, smax: float, step: float) -> int:
	var made := 0
	for k in range(count):
		var along := (float(k) - float(count - 1) * 0.5) * step
		var jitter := mr.randf_range(-0.85, 0.85)
		var x := cx + cos(ang) * along + cos(ang + PI * 0.5) * jitter
		var z := cz + sin(ang) * along + sin(ang + PI * 0.5) * jitter
		if _is_water(x, z):
			continue
		if not _mine_ore_ok(kind, x, z):
			continue
		var sc := mr.randf_range(smin, smax)
		var inst := _spawn_ore_node(ore, x, z, sc, mr.randf_range(0.0, TAU), "", true)
		if inst == null:
			continue
		made += 1
		# 矿脉不是“孤零零的黑块”：每隔一块在侧后方补一块寄主岩，
		# 让矿石看起来是从岩体里露头。寄主岩不参与碰撞，允许与矿脉轻微咬合。
		if mr.randf() < 0.58:
			var ha := mr.randf() * TAU
			var hd := mr.randf_range(1.15, 2.20)
			var hk: String = ["rubble", "cobble", "block", "boulder", "shale"][mr.randi_range(0, 4)]
			_spawn_mine_host(hk, x + cos(ha) * hd, z + sin(ha) * hd,
				mr.randf_range(0.42, 0.82), mr.randf_range(0.0, TAU))
	return made

func _spawn_mine_rock(rk: String, x: float, z: float, sc: float,
		yaw: float, solid: bool) -> bool:
	var cr := float(ROCK_RADIUS.get(rk, 0.8)) * sc
	if not _can_place_rock(x, z, cr * 0.95):
		return false
	var yy := _rock_y(rk, x, z, sc)
	var inst := _spawn_model(_rock_res(rk), x, yy, z, sc, solid, cr,
		{}, false, Color(0, 0, 0, 0), 1.0, yaw)
	if inst == null:
		return false
	_rock_pts.append(Vector3(x, cr, z))
	_rock_max_r = maxf(_rock_max_r, cr)
	return true

## 矿区中心区块的一次性成簇：先铺矿脉，再补三类岩体（巨岩/板岩/碎石坡），
## 让矿区从「一堆同尺寸圆石 + 矿石」变成有近景、中景、远景的采场。
func _place_mine_ore_cluster(m: Dictionary) -> void:
	var p: Vector2 = m["p"]
	var kind := String(m["kind"])
	var ore := "iron_ore" if kind == "iron" else "coal_ore"
	var mr := RandomNumberGenerator.new()
	mr.seed = hash([SEED, int(p.x), int(p.y), 0x4F524D])
	var made := 0
	var vcount := 0
	# 主脉 3 条：在核心区三个方向展开，每条 4~5 块，形成三条明显矿线。
	var base_ang := mr.randf_range(0.0, TAU)
	for v in range(3):
		var ang := base_ang + TAU * float(v) / 3.0 + mr.randf_range(-0.25, 0.25)
		var rad := mr.randf_range(3.0, 13.0)
		var cx := p.x + cos(ang) * rad
		var cz := p.y + sin(ang) * rad
		var n := 5 if v < 2 else 4
		# 让一条主脉横穿核心区，而不是只在边缘排三块。
		var along_ang := ang + PI * 0.5 + mr.randf_range(-0.5, 0.5)
		made += _place_mine_vein(mr, kind, ore, cx, cz, along_ang, n,
			1.25, 1.85, 2.0)
		vcount += 1
	# 卫星脉 3 条：外圈的短脉，负责「走进矿区随处能看到矿」。
	for s in range(3):
		var ang2 := mr.randf_range(0.0, TAU)
		var rad2 := MINE_ZONE_R * mr.randf_range(0.42, 0.76)
		var cx2 := p.x + cos(ang2) * rad2
		var cz2 := p.y + sin(ang2) * rad2
		made += _place_mine_vein(mr, kind, ore, cx2, cz2,
			mr.randf_range(0.0, TAU), 3, 0.95, 1.45, 1.7)
		vcount += 1
	# 巨岩：6 个方向各一块，尺寸 1.2~1.7，偏置到 0.55~0.88R。
	var big_types := ["boulder", "crag", "block", "boulder", "crag", "block"]
	var big_made := 0
	for i in range(6):
		for attempt in range(3):
			var a := base_ang + TAU * float(i) / 6.0 + mr.randf_range(-0.22, 0.22)
			var r := MINE_ZONE_R * mr.randf_range(0.55, 0.88)
			var x := p.x + cos(a) * r
			var z := p.y + sin(a) * r
			if _is_water(x, z) or _slope_deg(x, z) > 30.0:
				continue
			if _mine_kind(x, z) != kind:
				continue
			if _spawn_mine_rock(big_types[i], x, z, mr.randf_range(1.15, 1.70),
					mr.randf_range(0.0, TAU), true):
				big_made += 1
				break
	# 中景：8 块中岩，尺寸 0.85~1.25，填在核心与巨岩之间。
	var mid_types := ["rubble", "shale", "cobble", "crag", "block", "boulder"]
	var mid_made := 0
	for i in range(10):
		var a2 := mr.randf_range(0.0, TAU)
		var r2 := MINE_ZONE_R * mr.randf_range(0.26, 0.76)
		var x2 := p.x + cos(a2) * r2
		var z2 := p.y + sin(a2) * r2
		if _is_water(x2, z2) or _slope_deg(x2, z2) > 28.0:
			continue
		if _mine_kind(x2, z2) != kind:
			continue
		if _spawn_mine_rock(mid_types[i % mid_types.size()], x2, z2,
				mr.randf_range(0.82, 1.22), mr.randf_range(0.0, TAU), true):
			mid_made += 1
	# 板岩 5 块 + 碎石坡 4 堆：给矿区补竖向和低矮两层，近景不再是同一颗圆石。
	var slab_made := 0
	for i in range(7):
		var a3 := mr.randf_range(0.0, TAU)
		var r3 := MINE_ZONE_R * mr.randf_range(0.52, 0.92)
		var x3 := p.x + cos(a3) * r3
		var z3 := p.y + sin(a3) * r3
		if _is_water(x3, z3) or _slope_deg(x3, z3) > 30.0:
			continue
		if _spawn_mine_rock("cliff_slab", x3, z3, mr.randf_range(0.85, 1.55),
				mr.randf_range(0.0, TAU), false):
			slab_made += 1
			if slab_made >= 5:
				break
	var scree_made := 0
	for i in range(6):
		var a4 := mr.randf_range(0.0, TAU)
		var r4 := MINE_ZONE_R * mr.randf_range(0.34, 0.86)
		var x4 := p.x + cos(a4) * r4
		var z4 := p.y + sin(a4) * r4
		if _is_water(x4, z4) or _slope_deg(x4, z4) > 30.0:
			continue
		if _spawn_mine_rock("scree_pile", x4, z4, mr.randf_range(0.75, 1.25),
				mr.randf_range(0.0, TAU), false):
			scree_made += 1
			if scree_made >= 4:
				break
	# 浮石：10 块小碎石，铺在矿脉和巨岩脚下，尺寸 0.45~0.80。
	var peb_made := 0
	for i in range(14):
		var a5 := mr.randf_range(0.0, TAU)
		var r5 := MINE_ZONE_R * mr.randf_range(0.12, 0.88)
		var x5 := p.x + cos(a5) * r5
		var z5 := p.y + sin(a5) * r5
		if _is_water(x5, z5) or _slope_deg(x5, z5) > 26.0:
			continue
		var pk := "rubble" if i % 2 == 0 else "cobble"
		if _spawn_mine_rock(pk, x5, z5, mr.randf_range(0.42, 0.78),
				mr.randf_range(0.0, TAU), false):
			peb_made += 1
			if peb_made >= 10:
				break
	# 露头石板：把圆石压扁、横向拉宽，埋进地里只露一层，补「整片石底」的观感。
	# 不参与碰撞，允许与矿脉/岩体重叠；斜率太陡会翘边，只铺缓坡。
	var flat_made := 0
	for i in range(12):
		var af := mr.randf_range(0.0, TAU)
		var rf := MINE_ZONE_R * mr.randf_range(0.16, 0.86)
		var xf := p.x + cos(af) * rf
		var zf := p.y + sin(af) * rf
		if _is_water(xf, zf) or _slope_deg(xf, zf) > 22.0:
			continue
		var fs := mr.randf_range(0.42, 0.66)
		var fx := mr.randf_range(2.10, 3.00)
		var fr := float(ROCK_RADIUS.get("boulder", 1.8)) * fs * fx
		var fy := _min_ground(xf, zf, fr * 0.85) - 0.20
		var fk := "boulder" if i % 2 == 0 else "block"
		var fi = _spawn_model(_rock_res(fk), xf, fy, zf, fs, false, 0.0,
			{}, false, Color(0, 0, 0, 0), fx, mr.randf_range(0.0, TAU))
		if fi != null:
			flat_made += 1
			if flat_made >= 7:
				break
	print("[world][mine] %s矿区：%d 条矿脉 %d 块矿石；巨岩%d 中岩%d 板岩%d 碎石坡%d 浮石%d 露头%d"
		% ["铁" if kind == "iron" else "煤", vcount, made,
		big_made, mid_made, slab_made, scree_made, peb_made, flat_made])

func _place_ores(rect: Rect2) -> void:
	var origin := rect.position
	var size := rect.size
	if size.x <= 0.0 or size.y <= 0.0:
		return
	var orng := RandomNumberGenerator.new()
	orng.seed = hash([SEED, int(origin.x), int(origin.y), 0x4F5245])
	var nx := int(ceil(size.x / ORE_CELL))
	var nz := int(ceil(size.y / ORE_CELL))
	var n_iron := 0
	var n_coal := 0
	var slice := Time.get_ticks_usec()
	for iz in range(nz):
		for ix in range(nx):
			# 单格可能 spawn + 挂采集组件，按格让帧；上限 12 ms，避免矿脉段整段同步。
			if Time.get_ticks_usec() - slice >= _chunk_slice_us:
				slice = Time.get_ticks_usec()
				await get_tree().process_frame
				if not is_inside_tree() or _chunk_target == null:
					return
			var x := origin.x + (ix + 0.5) * ORE_CELL + orng.randf_range(-2.6, 2.6)
			var z := origin.y + (iz + 0.5) * ORE_CELL + orng.randf_range(-2.6, 2.6)
			var mine_kind := _mine_kind(x, z)
			if mine_kind == "":
				continue
			if _is_water(x, z) or _trail_dist(x, z) < 1.05 or _in_plaza(x, z):
				continue
			if _in_settlement(x, z, 0.5) or _in_poi(x, z, 0.5):
				continue
			var sl := _slope_deg(x, z)
			if sl > 24.0:
				continue
			var h := ground_h(x, z)
			if h < 12.0:
				continue
			var bid := _biome_classify_hs(x, z, h, sl)
			var iron_ok := mine_kind == "iron" and h >= 30.0 and h <= 110.0
			var coal_ok := mine_kind == "coal" and h >= 10.0 and h <= 60.0
			if not iron_ok and not coal_ok:
				continue
			var mine_ms := _mine_strength(x, z)
			if orng.randf() >= ORE_CHANCE * (1.5 + 5.0 * mine_ms):
				continue
			var ore := "iron_ore" if iron_ok else "coal_ore"
			# 资源键与产物键分开：rocks/coal_ore 是视觉件，背包里应是“煤块”（coal）；
			# 铁矿恰好同名，仍走 iron_ore。
			var yield_kind := "coal" if ore == "coal_ore" else "iron_ore"
			var sc := orng.randf_range(0.55, 0.90)
			var cr := float(ROCK_RADIUS.get(ore, 0.8)) * sc
			if not _spot_ok(x, z, cr + 0.6, 24.0, 1.05):
				continue
			if not _can_place_rock(x, z, cr):
				continue
			var yaw := orng.randf_range(0.0, TAU)
			var yy := _rock_y(ore, x, z, sc)
			var res := "rocks/" + ore
			var inst := _spawn_model(res, x, yy, z, sc, true, cr, {}, false,
				Color(0, 0, 0, 0), 1.0, yaw)
			if inst == null:
				continue
			# 矿石不挂雪：雪原铁矿被地形/季节雪 shader 刷白后只剩“冰晶”，
			# 玩家认不出铁。这里给矿石单独一个顶点色 Standard 材质，绕过积雪混白；
			# 煤块也因此保持近黑，不会变成雪里的一团白。
			_apply_ore_clear_material(inst, ore)
			# 矿石不是植被：不进 _shrub_pts；登记成岩石占位，后续区块树木会绕开。
			_rock_pts.append(Vector3(x, cr, z))
			_rock_max_r = maxf(_rock_max_r, cr)
			var meta := {
				"res": res, "kind": "ore", "yield": yield_kind, "yield_amount": 1,
				"hold_time": 2.2, "verb": "开采",
				# P1：同上，三种镐任一即可；煤矿和铁矿同一门槛。
				"tool_gate": ["stone_pickaxe", "iron_pickaxe", "obsidian_pickaxe"],
				"respawn_time": 600.0 if ore == "iron_ore" else 480.0,
			}
			_attach_harvestable(inst, meta, res, sc)
			inst.set_meta(&"ore_kind", ore)
			inst.set_meta(&"biome", bid)
			inst.add_to_group(&"ore_node")
			if ore == "iron_ore":
				n_iron += 1
			else:
				n_coal += 1
	# 矿区中心区块额外成簇（只在该中心点落进本区块时执行一次）
	for m in _mine_zones:
		var mp: Vector2 = m["p"]
		if rect.has_point(mp):
			_place_mine_ore_cluster(m)
	if n_iron + n_coal > 0:
		print("[world][ore] c=(%d,%d) 铁%d 煤%d" % [
			int(origin.x / CHUNK), int(origin.y / CHUNK), n_iron, n_coal])

## 矿脉粗判：数 7 m 内已落普通岩石，避免在纯草甸/沙丘中心凭空插矿。
func _rock_near_count(x: float, z: float, r: float) -> int:
	var rr := r * r
	var n := 0
	for p in _rock_pts:
		var dx := x - p.x
		var dz := z - p.z
		if dx * dx + dz * dz <= rr:
			n += 1
	return n

## 远环草（lod=1 区块）：只铺远景低模草（grass/lod，56 tri/株）。
## 2026-12-02：以前环外一株草都没有，180 m（CHUNK_DETAIL_RADIUS）处是一条硬边。
## 现在远景草按约 1/5 密度补到 GRASS_LOD_FAR，近景草在 55 m 换成同一份低模，
## 远近是同一套草的两档精度，不再是「有草/没草」两种解。
## 这里刻意不铺贴片/根部楔/接触阴影：60 m 外这些都读不出来，只会拖慢建壳。
func _build_chunk_micro_ground(rect: Rect2) -> void:
	# 脚下微地形小件（2026-12-05 用户口径「脚下的小土坑、突起的这种，整体还是平地」）。
	# 地面已改成纯平涂（detail_mul=0 / detail_tex_amp=0 / palette_snap=0），纹理由
	# 几何接管：1 m 地形网格表达不了 0.5 m 级的起伏，所以用贴地小件走 MultiMesh。
	#   patch/qt_hummock  小土包 0.74 m 宽 / 0.20 m 高（28 tri）
	#   patch/qt_pit      小土坑 0.90 m 宽（40 tri），一圈土埂围着一块凹地
	# 密度按「每 100 m² 约 5 个」定：成组出现（树根旁/坡脚），不是均匀撒。
	# 走独立 rng（_rng_micro），不碰主随机流 → 树/石/草的布点一格不变。
	if _rect_near_cold(rect):
		return
	var gc0 := _chunk_of(Vector3(rect.get_center().x, 0.0, rect.get_center().y))
	var mrng := RandomNumberGenerator.new()
	mrng.seed = hash(Vector2i(gc0.x, gc0.y)) ^ 0x5EEDC0DE
	# 4.0 m 蓝噪声格（每格约 16 m²），每格 0~2 个 → 约 9 个/100 m²
	var step := 4.0
	var blue := _blue_noise_points(rect, step, 23)
	for p in blue:
		var px: float = p.x
		var pz: float = p.y
		if _is_water(px, pz) or _slope_tan(px, pz) > 0.45:
			continue
		# 成组：一格里先定一个"组心"，组内 1~3 个小件挤在 1.6 m 内
		var n := 0 if mrng.randf() < 0.20 else (1 + int(mrng.randf() * 2.0))
		for i in range(n):
			var a := mrng.randf() * TAU
			var d := mrng.randf() * 1.6
			var x := px + cos(a) * d
			var z := pz + sin(a) * d
			if _is_water(x, z):
				continue
			# 四类小件按 34/22/26/18 分配：土包与裸土片偏多（都是"露土"），
			# 土坑和碎石簇少一点。裸土片最平、碎石簇最小，所以它们的缩放也更小。
			var roll := mrng.randf()
			var res := "patch/hummock"
			var s := mrng.randf_range(0.75, 1.35)
			if roll < 0.34:
				res = "patch/hummock"
			elif roll < 0.56:
				res = "patch/pit"
				s = mrng.randf_range(0.80, 1.25)
			elif roll < 0.82:
				res = "patch/soil"
				s = mrng.randf_range(0.70, 1.30)
			else:
				res = "patch/pebbles"
				s = mrng.randf_range(0.85, 1.50)
			# 贴地高度：土包/坑有 20 cm 高，用 0.3 m 内的**最低**地面（不悬空）；
			# 裸土片只有 2 cm 厚、碎石簇 5 cm 高，必须贴**该点**地面 —— 微地形有
			# ±0.3 m 起伏，用最低点会把薄片整片埋进地里（实测裸土片只剩一圈外缘，
			# 顶盖被地面吃掉，读成空心环）。
			var gy := _min_ground(x, z, 0.30) + 0.02
			if res == "patch/soil" or res == "patch/pebbles":
				gy = ground_h(x, z) + 0.012
			_spawn_model(res, x, gy, z, s, false, 0.0,
					{}, true, Color(0, 0, 0, 0), 1.0, mrng.randf() * TAU)


func _build_chunk_grass_far(rect: Rect2) -> void:
	if _rect_near_cold(rect):
		return
	await _gc_prepare(_chunk_of(Vector3(rect.get_center().x, 0.0, rect.get_center().y)))
	var blue := _blue_noise_points(rect, GRASS_FAR_STEP, 13)
	for bp in blue:
		var wp := _scatter_warp(bp.x, bp.y)
		var x := clampf(bp.x + wp.x, rect.position.x, rect.end.x)
		var z := clampf(bp.y + wp.y, rect.position.y, rect.end.y)
		var hh := ground_h(x, z)
		if hh < water_level_at(x, z) + 0.15:
			continue
		if hh < WATER_Y + 0.18 or _slope_deg(x, z) > 55.0:
			continue
		if _mine_strength(x, z) > 0.03:
			continue
		if _glass_cut_on and Vector2(x, z).distance_to(_glass_site) < GLASS_R + 12.0:
			continue
		if _in_spot_water(x, z, hh):
			continue
		var wet_base := _quick_wet_base(x, z, hh, 20.0)
		var br := _barren_at(x, z, hh, wet_base)
		var grove_q := _grove_mask(x, z)
		var gb := _grass_biome(hh, br, grove_q, x, z)
		var gmul := COVER_RULES.grass_gain(gb)
		# 密度 = 0.55 底盘 × 群落倍率（与近景同一张表：雪线/矿区/旱原几乎不铺）。
		# 2026-12-04「更稀疏，比树稍微多点」：远景与近景同比例稀疏化（_grass_sparse），
		# 否则 55 m 衔接处远景草会突然比近景密。
		if rng.randf() >= 0.55 * gmul * _grass_sparse:
			continue
		# 2026-12-02：每点 3 → 4 株。远景草也矮了，90~150 m 的草毯要更密才连成片。
		# 2026-12-04 大草丛：低模扇半径 0.46 m（×0.85~1.25），每点 4 → 6 株才追回
		# 旧草皮低模（0.68 m 盘）的覆盖率。
		for k in 6:
			var px := x + rng.randf_range(-0.9, 0.9)
			var pz := z + rng.randf_range(-0.9, 0.9)
			var hc := ground_h(px, pz)
			if hc < water_level_at(px, pz) + 0.15:
				continue
			var pcol := Color(0, 0, 0, 0)
			if _grass_pal:
				pcol = _cluster_col(px, pz)
			_spawn_model("grass/lod", px, _min_ground(px, pz, 0.22, hc) - 0.04, pz,
					rng.randf_range(0.85, 1.25), false, 0.0, {}, true, pcol, 1.0)
	_gc_release()


func _build_chunk_grass(rect: Rect2) -> void:
	if _rect_near_cold(rect):
		return
	var gc0 := _chunk_of(Vector3(rect.get_center().x, 0.0, rect.get_center().y))
	# 草卡片开启时，近景不再叠旧草簇；远景仍保留，避免 55 m 外突然裸地。
	var gsparse := 0.0 if _grass_cards else _grass_sparse
	var _d0 := _diag_begin("grass", gc0)
	var _vp0: Dictionary = _vp.duplicate() if _veg_prof else {}
	var _t_site := 0
	var _t_inst := 0
	var _t_yield := 0
	var _n_yield := 0
	var _t_spawn := 0
	var _t_prep := 0
	var _t_seamg := 0
	var _t_seamb := 0
	var _t_min := 0
	var _t_isw := 0
	var _t_seamxf := 0
	var _t_prof0 := Time.get_ticks_usec()
	var _t_prep0 := Time.get_ticks_usec()
	await _gc_prepare(gc0)
	_t_prep = Time.get_ticks_usec() - _t_prep0
	# 2026-12-02 草地毯化：格距 1.25 → 0.95 m、每格 9 → 12 株。单株三角从 148 降到
	# 104，株数提到 1.6 倍，相邻株互相压住 → 连续草毯，而不是一格一格的草簇。
	var step := 0.95
	# 蓝噪声（Bridson Poisson-disk）替掉「旋转格点 + 满格抖动」：
	# 旋转只能让格线换方向，点仍按固定间距成排；Poisson 的最小间距是硬约束，
	# 俯视下没有方向性条带，也不会出现两株贴在一起的「双点」。
	var blue := _blue_noise_points(rect, step, 11)
	# 草脚根部楔的贴地变换：逐株一块，只在实际有草的格子里攒（裸地不长线）
	var seam_xfs: Array = []
	var seam_cols: Array = []
	# 草丛根部接触阴影：每丛一块贴地软圆盘，攒到函数末尾合成一张 MultiMesh。
	var grass_shadow_xfs: Array = []
	# 团权 3×3 邻格缓存（块内复用）：逐株 _clump_w_nb 走扁平数组，不再每株 9 次字典查询。
	var clump_nb := {}
	var side := int(ceil(sqrt(float(blue.size()))))
	var slice := Time.get_ticks_usec()
	# ---- 2026-12-02 连续草毯基底：全球对齐 1.55 m 网格，每点一块 2.2 m 草砖 ----
	# 砖与砖重叠 0.65 m：即使某个网格点被水/坡/群落密度拒掉，四邻的砖也会盖住它，
	# 所以密度可以按 COVER_RULES.grass_gain 放稀而不露洞。用独立 lrng，不动主 rng
	# 序列——草簇的分布因此与改前逐位一致，A/B 只差草毯这一层。
	var lawn_n := 0
	var lawn_tri := 0
	var card_n := 0
	var card_tri := 0
	var tuft_n := 0
	var tuft_tri := 0
	if _lawn_on:
		var use_lawn := _lawn_on
		var lawn_tris := _res_tri_count("grass/lawn") if use_lawn else 2
		if use_lawn and lawn_tris <= 0:
			lawn_tris = LAWN_TRIS
		var lrng := RandomNumberGenerator.new()
		lrng.seed = int(seed_value) * 7919 + gc0.x * 104729 + gc0.y * 1299709
		var lx0 := floorf(rect.position.x / LAWN_STEP) * LAWN_STEP
		var lz0 := floorf(rect.position.y / LAWN_STEP) * LAWN_STEP
		var lnx := int(ceil(rect.size.x / LAWN_STEP)) + 2
		var lnz := int(ceil(rect.size.y / LAWN_STEP)) + 2
		for lz in range(lnz):
			for lx in range(lnx):
				var px := lx0 + float(lx) * LAWN_STEP
				var pz := lz0 + float(lz) * LAWN_STEP
				if px < rect.position.x or px > rect.end.x \
						or pz < rect.position.y or pz > rect.end.y:
					continue
				var hh := ground_h(px, pz)
				if hh < water_level_at(px, pz) + 0.15 or hh < WATER_Y + 0.18:
					continue
				# 坡度门禁 20°：砖是刚体平面，超过 20° 后单块砖的坡面误差会露边。
				if _slope_deg(px, pz) > 20.0:
					continue
				if _mine_strength(px, pz) > 0.03:
					continue
				if _glass_cut_on and Vector2(px, pz).distance_to(_glass_site) < GLASS_R + 12.0:
					continue
				if _in_spot_water(px, pz, hh):
					continue
				var wet_base := _quick_wet_base(px, pz, hh, 20.0)
				var br := _barren_at(px, pz, hh, wet_base)
				var grove_q := _grove_mask(px, pz)
				var gb := _grass_biome(hh, br, grove_q, px, pz)
				var gmul: float = COVER_RULES.grass_gain(gb)
				if gmul < 0.03 or lrng.randf() >= gmul:
					continue
				if not _ground_veg_ok(px, pz, hh, grove_q, br, gb):
					continue
				# 2026-12-02 四轮：不再逐砖随机 yaw。所有砖共用 LAWN_YAW，
				# 砖内叶片只 ±5° 偏航 → 铺开后是同一主方向的连续笔触。
				var yaw := LAWN_YAW if use_lawn else 0.0
				var sc := lrng.randf_range(0.99, 1.01) if use_lawn else 1.0
				# 草地贴花：平面略高于地形 2 cm，避免被地形盖住；lawn 仍是下沉 2 cm。
				var gy := (_min_ground(px, pz, 1.0, hh) - 0.02) if use_lawn \
						else (_min_ground(px, pz, 1.0, hh) + 0.02)
				var pcol := Color(0, 0, 0, 0) if use_lawn else Color(1, 1, 1, 1)
				if use_lawn and _grass_pal:
					pcol = _cluster_col(px, pz)
				var vkey := "grass/lawn" if use_lawn else "card/ground"
				_b_handle = null
				var hnd: Variant = _spawn_model(vkey, px, gy, pz, sc,
						false, 0.0, {}, true, pcol, 1.0, yaw)
				if hnd == null:
					hnd = _b_handle
				# 贴地倾斜：用中心 ±e 两采样求地形梯度，再投到砖的 yaw 局部轴。
				# （_batch_transform 是 T·Ry·Rx·Rz，倾斜发生在 yaw 之后的局部系里。）
				if hnd != null:
					var e := 0.65
					var gx := (ground_h(px + e, pz) - ground_h(px - e, pz)) / (2.0 * e)
					var gz := (ground_h(px, pz + e) - ground_h(px, pz - e)) / (2.0 * e)
					var cy := cos(yaw)
					var sy := sin(yaw)
					var glx := gx * cy - gz * sy
					var glz := gx * sy + gz * cy
					_apply_tilt(hnd, -atan(glz), atan(glx))
				lawn_n += 1
				lawn_tri += lawn_tris
				_stat_lawn_inst += 1
				_stat_lawn_tri += lawn_tris
				if (Time.get_ticks_usec() - slice) >= _chunk_slice_us:
					_gc_pause()
					await get_tree().process_frame
					_gc_resume()
					slice = Time.get_ticks_usec()
	# ---- 2026-12-05 P1 手绘草卡片：水平色场砖 + 每格 2 张立叶卡片 ----
	# 现有 lawn 砖有 2.2 m 矩形底片和同向叶排，近景读成「草皮块」；这里不再用底片，
	# 水平层只负责颜色（世界坐标连续噪声，砖边不可见），立叶层负责轮廓。
	if (_grass_cards or _grass_sdf) and not _lawn_on:
		var crng := RandomNumberGenerator.new()
		crng.seed = int(seed_value) * 3571 + gc0.x * 91283 + gc0.y * 15485863
		var cstep := 1.55
		var cx0 := floorf(rect.position.x / cstep) * cstep
		var cz0 := floorf(rect.position.y / cstep) * cstep
		var cnx := int(ceil(rect.size.x / cstep)) + 2
		var cnz := int(ceil(rect.size.y / cstep)) + 2
		for cz in range(cnz):
			for cx in range(cnx):
				var px := cx0 + float(cx) * cstep
				var pz := cz0 + float(cz) * cstep
				if px < rect.position.x or px > rect.end.x \
						or pz < rect.position.y or pz > rect.end.y:
					continue
				var hh := ground_h(px, pz)
				if hh < water_level_at(px, pz) + 0.15 or hh < WATER_Y + 0.18:
					continue
				if _slope_deg(px, pz) > 24.0:
					continue
				if _mine_strength(px, pz) > 0.03:
					continue
				if _glass_cut_on and Vector2(px, pz).distance_to(_glass_site) < GLASS_R + 12.0:
					continue
				if _in_spot_water(px, pz, hh):
					continue
				var wet_base := _quick_wet_base(px, pz, hh, 20.0)
				var br := _barren_at(px, pz, hh, wet_base)
				var grove_q := _grove_mask(px, pz)
				var gb := _grass_biome(hh, br, grove_q, px, pz)
				var gmul: float = COVER_RULES.grass_gain(gb)
				# 水平层必须铺满：gmul 只决定立叶密度，不能再拿它随机跳格，
				# 否则森林 0.5 的 gmul 会让一半地面露出下面的暖土色，读成拼布。
				if gmul < 0.05:
					continue
				if not _ground_veg_ok(px, pz, hh, grove_q, br, gb):
					continue
				# 不再铺水平色场砖：地形本身已有绿色底面，色场砖在暖阳下会读成
				# 另一块土黄拼布。这里只保留 3 种立叶卡片，让地形当底色。
				# 立叶卡片：P1.5 每格 16 张贴图卡补覆盖；P1/P1.6 用实心扇面卡，
				# 每格 4 张就有 P1 的覆盖率，P1.6 再叠贴图质感。
				var n_cards := 14 if _grass_carpet else (16 if _grass_cards else 6)
				for k in range(n_cards):
					var ox := px + crng.randf_range(-0.70, 0.70)
					var oz := pz + crng.randf_range(-0.70, 0.70)
					var hc := ground_h(ox, oz)
					if hc < water_level_at(ox, oz) + 0.15 or hc < WATER_Y + 0.18:
						continue
					var vk := ("card/grass_" if _grass_cards else "card/grass_sdf_") \
							+ "abc"[crng.randi_range(0, 2)]
					var sc := crng.randf_range(1.00, 1.35) if _grass_carpet else crng.randf_range(0.90, 1.30)
					# 下沉 0.10m，配合 shader 根部渐隐，避免近景看到方形底边。
					_spawn_model(vk, ox, hc - 0.10, oz, sc, false, 0.0, {},
							true, Color(1, 1, 1, 1), 1.28 if _grass_carpet else 1.0,
							crng.randf() * TAU)
					card_n += 1
					card_tri += 4
					_stat_card_inst += 1
					_stat_card_tri += 4
	# 蓝噪声点仍用两层循环遍历（保持下面的收集/让帧逻辑与旧路径一字不差），
	# 只把「格点算坐标」换成「从 Poisson 点表里取」。
	for iz in range(side):
		for ix in range(side):
			var bi := iz * side + ix
			if bi >= blue.size():
				continue
			var bp: Vector2 = blue[bi]
			var wp := _scatter_warp(bp.x, bp.y)
			var x: float = clampf(bp.x + wp.x, rect.position.x, rect.end.x)
			var z: float = clampf(bp.y + wp.y, rect.position.y, rect.end.y)
			var _ts := Time.get_ticks_usec()
			# 提速单：_is_water(x,z) 内部就是 ground_h(x,z)，下面 3 行还要用同一个 hh，
			# 这里只算一次（同一点 ⇒ 逐位不变，省 1 次 ground_h/候选格）
			var hh := ground_h(x, z)
			if hh < water_level_at(x, z) + 0.15:
				_t_site += Time.get_ticks_usec() - _ts
				continue
			var sl := _slope_deg(x, z)
			# 坡度上限放到 55°：出生营地本身就在一道 35~45° 的山坡上，旧版 34°（后改 42°）
			# 直接把玩家脚下整段裁成裸坡——这才是「15 m 内一株草都没有」的真正原因。
			# 陡坡不按平地的密度长，乘惩罚项后是稀疏草。
			if hh < WATER_Y + 0.18 or sl > 55.0:
				_t_site += Time.get_ticks_usec() - _ts
				continue
			# 2026-11-23 用户：矿区地面是岩地，不是草地。矿区羽化圈内整格跳过，
			# 草/草垫/土垫都不生成；地面颜色由地面 shader 的 mine_a/mine_b 强制成裸岩。
			if _mine_strength(x, z) > 0.03:
				continue
			# 玻璃壳是裸地：草不能从相邻区块伸进玻璃盘。
			if _glass_cut_on and Vector2(x, z).distance_to(_glass_site) < GLASS_R + 12.0:
				continue
			# 景点局部水面（潭/湖）也要挡：_is_water 只认全局 WATER_Y
			if _in_spot_water(x, z, hh):
				_t_site += Time.get_ticks_usec() - _ts
				continue
			var pm := _patch_mask(x, z, 1)
			var fringe := 1.0 - clampf(absf(pm - 0.50) / 0.34, 0.0, 1.0)
			var near_w := (1.0 - clampf(absf(z - _river_zc(x)) / (RIVER_HALF + 12.0), 0.0, 1.0)) * _river_amp(x)
			var grove_q := _grove_mask(x, z)
			var edge_g := 1.0 - clampf(absf(grove_q - 0.85) / 0.55, 0.0, 1.0)
			# 基础覆盖（S1，2026-11-07）：旧版只有 0.010 底数 + 三条「特殊位置」加分，
			# 等于全图只有林缘/河岸/林窗长草，营地与草甸是一整块光绿地形。
			# 现在先按地貌给底盘（草甸 0.55 / 林下 ~0.35 / 裸岩 0.05），再叠特殊位置加分。
			var wet_base := _quick_wet_base(x, z, hh, 20.0)
			var br := _barren_at(x, z, hh, wet_base)
			var wet_q := clampf(wet_base - 0.50 * br, 0.0, 1.0)
			# 短草也按群落分（2026-11-21 用户：短草和乔木也要改分布）：
			# 只用本格已有的 h/干旱度/林分噪声判，不再探水（草本探水太贵）。
			var gb := _grass_biome(hh, br, grove_q, x, z)
			var gmul: float = COVER_RULES.grass_gain(gb)
			_grass_cells_by_biome[gb] = int(_grass_cells_by_biome.get(gb, 0)) + 1
			# 地面色门禁：泥地不长草（rng 路径不变，只闸.spawn，见下方 if ground_ok）
			var ground_ok := _ground_veg_ok(x, z, hh, grove_q, br, gb)
			# rock_q 压到 0.95：出生营地正好落在一处 _rock_mask 高值上（实测 45% 的格子
			# rock_q 触顶），旧系数 1.15 把这一片草丛直接压成 0.06 的地板——盲评里
			# 「营地 15 m 内一株草都没有」就是这么来的。岩地该稀，但不该清零。
			var rock_q := clampf(_rock_mask(x, z) * 0.95, 0.0, 0.80)
			var dens_q := _tree_density(x, z, hh, sl, _site(x, z, hh, sl))
			var cover := lerpf(1.05, 0.30, rock_q) \
					* lerpf(1.0, 0.64, clampf(dens_q / 0.30, 0.0, 1.0)) \
					* (0.55 + 0.45 * smoothstep(0.16, 0.45, wet_q)) \
					* (1.0 - smoothstep(24.0, 55.0, sl) * 0.72)
			var chance := clampf(cover + fringe * 0.16 + near_w * 0.10 + edge_g * 0.08, 0.0, 0.90)
			# 均匀毯 v11（用户：占满但不密集）：地形 chance 压缩到 [0.72,1]——
			# 岩地/泥地仍略稀于草甸，但任何地方都基本有草；不吃 thin（那是给团簇制的）。
			if _grass_uniform:
				chance = lerpf(0.72, 1.0, chance / 0.90) * gmul * gsparse
			# 草减密（2026-11-10 D/E 项）：两轮累计 -57%（0.66 × 0.86）。
			# T-009 V-C：删除 45→105 m 的距离密度档（-20%）——远景不许有独立解。
			else:
				if _grass_thin:
					chance *= _grass_thin_mul
				chance *= gmul
			# 营地净空里保留稀疏草（S1 要求）：净空是「不长树/不摆件」，不是「刮成水泥地」。
			# 22 m 内给一个 0.20 的下限，踩踏感靠密度差做出来，而不是靠清零。
			if Vector2(x - SPAWN_XZ.x, z - SPAWN_XZ.y).length() < 22.0:
				chance = maxf(chance, 0.20)
			# 诊断倍率放在下限之后：营地内外同比例缩减（默认 1.0 时这一行是恒等）
			chance *= _grass_cover_mul
			_t_site += Time.get_ticks_usec() - _ts
			# S1 贴片（2026-11-07）：流式路径以前完全不铺 patch，覆盖率里「贴片」恒为 0，
			# 近景只剩一张地形曲面。4.4×3.8 m 的苔/土/砾垫是压裸土最省三角的一刀
			# （一块 ~230 tri，顶得上二十来丛草的面积），只铺 16° 以内的缓坡。
			if gb != "snow" and sl < 16.0 and not _in_poi(x, z, 0.5) and not _no_patches:
				var pch := 0.275 * (0.55 + 0.45 * (1.0 - rock_q)) * (0.60 + 0.40 * wet_q) * gmul
				if _near_water(x, z, 0.5, 3.5):
					pch += 0.10
				if rng.randf() < pch:
					var pkey := "patch/moss"
					var pob := grove_q
					var roll := rng.randf()
					if gb == "desert":
						# 旱原只留土/砾垫，不长苔（苔垫在沙盆里读起来像「绿斑」）
						pkey = "patch/gravel" if roll < 0.62 else "patch/dirt"
					elif _near_water(x, z, 0.5, 3.5):
						pkey = "patch/gravel" if roll < 0.72 else "patch/dirt"
					elif Vector2(x - SPAWN_XZ.x, z - SPAWN_XZ.y).length() < 20.0:
						pkey = "patch/dirt" if roll < 0.66 else "patch/gravel"
					elif pob > 0.7:
						pkey = "patch/moss" if roll < 0.72 else "patch/dirt"
					else:
						pkey = "patch/moss" if roll < 0.55 else "patch/dirt"
					# 土斑改由地面 shader 的世界空间贴花承担：不再铺土/砾平圆盘
					# （俯视下它们就是一片片「圆片」）。苔垫保留，它和草色同族。
					# P1.7 草毯 / 低多边形净地：任何 patch 平片都会读成「浅色拼板」，全部跳过。
					if _grass_carpet or _clean_ground:
						pass
					else:
						var psc := rng.randf_range(0.50, 0.78)
						if _terrain_stage < 2 or pkey == "patch/moss":
							var _tsp := Time.get_ticks_usec()
							_spawn_model(pkey, x, _min_ground(x, z, 2.0 * psc, hh) - 0.02, z, psc, false, 0.0)
							_t_spawn += Time.get_ticks_usec() - _tsp
			# P1.5 草卡片接管近景草层：旧草簇不再生成，
			# 避免深色星形叶混进贴图草里（只关草，不影响树/石/蕨）。
			if _grass_cards or _grass_sdf:
				chance = 0.0
			# 均匀毯 v11：跳过团权——每格一小丛，格距 2.55 m，整个地面铺成连续薄毯。
			# v12（用户：纹理加密、像地毯一样铺满）：每格 4~7 → 6~9 株，半径略放大。
			var cnt: int
			var spread: float
			var cell_low := _grass_low_tier(x, z)
			if _grass_uniform:
				if rng.randf() >= chance:
					continue
				# 3 物种 × 3 高度档：每格固定株数，物种/高度在下面逐株分配。
				# 2026-12-04 大草丛：一株占一大片，每格 16 → 3 株。
				cnt = _grass_cnt
				# 2026-12-02 连续草毯接管基底：草簇只留 ~10%（每格 1 株）当物种/明度
				# 点缀，不再承担「铺满地面」的职责（砖层负责覆盖）。三角预算因此
				# 比改前低：草砖 1.66M + 点缀 2.3M，仍小于改前近景草的 4.9M。
				if _lawn_on:
					cnt = maxi(1, int(round(float(cnt) * _lawn_tuft_keep)))
				if cell_low:
					cnt = maxi(1, int(round(float(cnt) * _grass_low_dens)))
				spread = rng.randf_range(_grass_spread * 0.80, _grass_spread)
			else:
				# 团簇 v10（2026-11-18，用户：草均匀分布、不要太密）：团权不再做归零闸门——
				# cw ∈ [0,1] 重映射到 [0.45,1]，团间保留 45% 底盘，草连续均匀铺开、没有光带；
				# 团心只留 1.2× 的轻缓起伏。纯位置函数（整数团格 + 哈希），不掺 rng 序列/机位。
				var cw := _clump_w_nb(x, z, clump_nb) if _veg_clump_nb else _clump_w(x, z)
				chance *= lerpf(0.45, 1.0, cw)
				if rng.randf() >= chance:
					continue
				cnt = 4 + int(rng.randf() * 6.99)
				if _grass_thin:
					cnt = maxi(3, int(round(float(cnt) * _grass_tuft_mul)))
				# 团内加密 v10：boost 40→12（均匀底座接管了总量，单丛不再需要巨大株数）。
				var cmul := _clump_boost * lerpf(0.55, 1.0, cw)
				cnt = clampi(int(round(float(cnt) * cmul)), 2, 300)
				# 铺开半径随株数走（∝√株数）；v10 单丛株数约为原来 1/5，上限 2.4→1.8。
				spread = rng.randf_range(0.60, 1.45) * clampf(sqrt(cmul), 1.0, 1.8)
			# 草型按格定一次（同一格内株型一致），也顺手把「群落|草型」记进探针计数。
			var gkey0 := _grass_key_biome(gb, hh, wet_q, x, z)
			_grass_by_biome[gb + "|" + gkey0] = int(_grass_by_biome.get(gb + "|" + gkey0, 0)) + 1
			# 每丛 3 物种：同一簇里混深绿/黄绿/枯草三种叶色，近看有层次。
			var sp3 := _grass_species3(gb, gkey0)
			# 根部接触阴影：2026-12-04 改为逐株一块贴地软圆盘（见株循环内），
			# 半径按草皮盘实际半径，低矮格也放。草毯砖（--lawn=1）仍然不放。
			# 根部楔贴地基底：按接受格算一次（4 次 terrain_height_at），该格全部株广播。
			# 逐株只差自己的 y（hc）与半径（sc）；--veg-seam-plant=1 时不预算，逐株各采一次。
			var sb := Basis()
			if _grass_seam and not _veg_seam_plant:
				var _tb := Time.get_ticks_usec()
				sb = _seam_basis_at(x, z)
				_t_seamxf += Time.get_ticks_usec() - _tb
			for k in range(cnt):
				var _tk := Time.get_ticks_usec()
				var px := x + rng.randf_range(-spread, spread)
				var pz := z + rng.randf_range(-spread, spread)
				var _ti0 := Time.get_ticks_usec()
				# 中心点 ground_h 一次算完，喂给查水 / 贴地 / 根部楔三处（同一点 ⇒ 结果逐位不变）
				var hc := ground_h(px, pz)
				var _wet := hc < water_level_at(px, pz) + 0.15
				_t_isw += Time.get_ticks_usec() - _ti0
				if _wet:
					_t_inst += Time.get_ticks_usec() - _tk
					continue
				# 株级也过团权：铺开半径常大于团半径，不过这一关团间仍会落下
				# 一半以上的株（实测 gap 带走 54% 实例），30 m 上又退回均匀划痕。
				# 按权重概率保留（不是硬切）：团心全留、团缘递减、团间恒 0——
				# 硬切会在 3 m 近景留下一条「草墙」直边，团边疏读不出来。
				# 均匀毯 v11：株级团权整段跳过——铺开半径本来就 ≤0.85 m，
				# 不需要团权来拦，格内株全部落地才铺得满。
				if not _grass_uniform:
					var cwp := _clump_w_nb(px, pz, clump_nb) if _veg_clump_nb else _clump_w(px, pz)
					if cwp <= 0.0 or rng.randf() > clampf(cwp * 1.35, 0.0, 1.0):
						_t_inst += Time.get_ticks_usec() - _tk
						continue
				var gkey := String(sp3[k % 3])
				# 地毯不分高度档：±8% 单株抖动，整片等高 —— 一簇高一簇矮正是「草簇感」的来源。
				var sc := rng.randf_range(_grass_sc_lo, _grass_sc_hi)
				# 草叶反照率：草原用「地面同族块色 +1/+2 档」；密林/高山/旱原/雪线的
				# 地面族是深棕，直接吃会把整株压成黑签，所以这四族给固定群落色。
				var pcol := Color(0, 0, 0, 0)
				if _grass_pal:
					match gb:
						"forest":
							# 四轮：出生营地/林缘都被 _grass_biome 判进 forest，旧的
							# (0.08,0.165,0.045) 在阴影下整片读成黑签。林缘不是密林深处，
							# 抬到草甸绿；密林深处由光照和树冠自己压暗。
							# 十一轮：这四个固定色以前漏乘剪影压深，实机比平原草亮 2~3 倍
							# （树下那批亮绿丛）。现在与主路径同一档（旱原/雪线保留本族色相，
							# 它们是枯草/雪下草，不该压成深绿）。
							pcol = Color(0.145 * GRASS_TUFT_TINT.r, 0.265 * GRASS_TUFT_TINT.g,
									0.070 * GRASS_TUFT_TINT.b, 1.0)
						"highland":
							pcol = Color(0.210 * GRASS_TUFT_TINT.r, 0.200 * GRASS_TUFT_TINT.g,
									0.075 * GRASS_TUFT_TINT.b, 1.0)
						"desert":
							pcol = Color(0.235, 0.190, 0.095)
						"snow":
							pcol = Color(0.58, 0.54, 0.44)
						_:
							pcol = _cluster_col(px, pz)
							# 草丛剪影靠反照率压深（法线已统一朝上，不产生叶面明暗），
							# 系数集中在 GRASS_TUFT_TINT，meadow 等老路径走同一档。
							pcol = Color(pcol.r * GRASS_TUFT_TINT.r,
									pcol.g * GRASS_TUFT_TINT.g,
									pcol.b * GRASS_TUFT_TINT.b, 1.0)
				# 十一轮：三种草种共用同一份 pcol，枯草也被染成绿 —— 物种混播的色差全丢。
				# 只对枯草族做一次暖偏（红抬、蓝压），不改色板来源：
				# 同一丛里 lush 深绿、dry/high 黄绿，近看才有层次。
				if _grass_pal and (gkey == "dry" or gkey == "high" or gkey == "frost"):
					pcol = Color(pcol.r * 1.42, pcol.g * 1.16, pcol.b * 0.55, 1.0)
				var _tsp2 := Time.get_ticks_usec()
				var _gy := _min_ground(px, pz, 0.22, hc) - 0.04
				_t_min += Time.get_ticks_usec() - _tsp2
				var _tsp3 := Time.get_ticks_usec()
				# 逐株高度门禁：格心在绿土包上时，铺开后个别株会落到 lower 泥带里。
				# 不按株自己的 h 再闸一次，泥滩上就会留一撮孤草（实拍已出现）。
				var bok := ground_ok and hc >= WATER_Y + 1.2
				# 低矮贴地层：整格切换，压扁 + 下沉；xz_mul 把宽度补回原尺寸。
				var low := _grass_low_tier(px, pz)
				var s_inst := sc * (1.0 if bok else 0.001)
				var y_inst := _gy
				var xz_mul := 1.0
				if low and bok:
					s_inst *= _grass_low_scale
					xz_mul = _grass_low_wide / _grass_low_scale
					y_inst -= _grass_low_sink
				_spawn_model("grass/" + gkey, px, y_inst, pz, s_inst,
						false, 0.0, {}, true, pcol, xz_mul)
				# 地面侧连接处软暗斑（2026-12-04）：逐株一块，半径 = 草皮盘半径 × grow。
				# 高度沿用旧版「格心地面 + 0.10 m」的做法，不额外求地形（避免每株 4 次
				# terrain_height_at 拖慢区块生成）；只跟着真长出来的株走。
				if bok and _contact_shadow and _grass_shadow and not _lawn_on:
					var gsr := GRASS_TURF_R * s_inst * xz_mul * _grass_shadow_grow
					grass_shadow_xfs.append(Transform3D(
							Basis.IDENTITY.scaled(Vector3(gsr, 1.0, gsr)),
							Vector3(px, hc + 0.10, pz)))
				var _gt := _res_tri_count("grass/" + gkey)
				tuft_n += 1
				tuft_tri += _gt
				_stat_tuft_inst += 1
				_stat_tuft_tri += _gt
				_t_spawn += Time.get_ticks_usec() - _tsp3
				# 草脚根部楔：逐株贴地一块（半径随实例缩放），只跟着真长出来的草走。
				# 颜色 = 该块色板 V−2 档（不采样地面像素），不透明、并入同一 MultiMesh。
				if bok and _grass_seam:
					var _tsx := Time.get_ticks_usec()
					var rw := _grass_seam_r * sc + SEAM_RIM_M
					if _veg_seam_plant:
						seam_xfs.append(_grass_seam_xf(px, pz, rw, hc))
					else:
						seam_xfs.append(Transform3D(
								Basis(sb.x * rw, sb.y * rw, sb.z * rw), Vector3(px, hc, pz)))
					seam_cols.append(_grass_seam_col(px, pz, hc))
					_t_seamxf += Time.get_ticks_usec() - _tsx
				_t_inst += Time.get_ticks_usec() - _tk
				# 让帧下沉到单株（2026-11-09）：一格最多 15 株 + 贴片，
				# 只按行检查仍会攒出 50~65 ms 的单帧。
				if (Time.get_ticks_usec() - slice) >= _chunk_slice_us:
					var _ty := Time.get_ticks_usec()
					_gc_pause()
					await get_tree().process_frame
					_gc_resume()
					_t_yield += Time.get_ticks_usec() - _ty
					_n_yield += 1
					slice = Time.get_ticks_usec()
		if (Time.get_ticks_usec() - slice) >= _chunk_slice_us:
			var _ty2 := Time.get_ticks_usec()
			_gc_pause()
			await get_tree().process_frame
			_gc_resume()
			_t_yield += Time.get_ticks_usec() - _ty2
			_n_yield += 1
			slice = Time.get_ticks_usec()
	# 沿缝深色草（K10）：必须在普通草之后，复用同一套批量管线。
	# 2026-11-12 无块地貌：缝草依赖 rect 拼块几何，平涂（gstyle=1）下没有缝可种，
	# 直接短路——既保证可见路径零残留，也省掉每块一次的拼块复算。
	if _ground_style == 0:
		var _tsg := Time.get_ticks_usec()
		await _build_seam_grass(rect)
		_t_seamg = Time.get_ticks_usec() - _tsg
	# 草脚根部楔：挂到本区块容器下，卸载时跟区块一起 free。
	# 只在 LOD0（有草）的区块建；lens 外的 LOD1 区块根本不跑这个函数。
	if _grass_seam and not seam_xfs.is_empty() and _chunk_target != null:
		var _tsb := Time.get_ticks_usec()
		_build_grass_seam(seam_xfs, seam_cols, _chunk_target)
		_t_seamb = Time.get_ticks_usec() - _tsb
	# 根部接触阴影：每丛一块软圆盘，和区块一起卸载。
	if _contact_shadow and not grass_shadow_xfs.is_empty() and _chunk_target != null:
		_build_shadow_mmi(grass_shadow_xfs, _chunk_target, "grass")
	if _veg_prof:
		var _wall_us := Time.get_ticks_usec() - _t_prof0
		var _cpu_us := _wall_us - _t_prep - _t_yield
		var _cl := int(_vp["clump_us"]) - int(_vp0["clump_us"])
		var _cln := int(_vp["clump_n"]) - int(_vp0["clump_n"])
		var _co := int(_vp["col_us"]) - int(_vp0["col_us"])
		var _con := int(_vp["col_n"]) - int(_vp0["col_n"])
		var _ghn := _diag_gh - int(_d0["gh"])
		print("[vegprof] (%d,%d) wall=%.0f cpu=%.0f | prep=%.0f yield=%.0f(n=%d) site=%.0f inst=%.0f [min=%.0f isw=%.0f seamxf=%.0f spawn=%.0f clump=%.0f(n=%d) col=%.0f(n=%d)] seamg=%.0f seamb=%.0f | gh=%d rest=%.0f"
				% [gc0.x, gc0.y, float(_wall_us) / 1000.0, float(_cpu_us) / 1000.0,
				float(_t_prep) / 1000.0, float(_t_yield) / 1000.0, _n_yield,
				float(_t_site) / 1000.0, float(_t_inst) / 1000.0,
				float(_t_min) / 1000.0, float(_t_isw) / 1000.0, float(_t_seamxf) / 1000.0,
				float(_t_spawn) / 1000.0,
				float(_cl) / 1000.0, _cln, float(_co) / 1000.0, _con,
				float(_t_seamg) / 1000.0, float(_t_seamb) / 1000.0, _ghn,
				float(_cpu_us - _t_site - _t_inst - _t_seamg - _t_seamb) / 1000.0])
		_vp["cpu_us"] = int(_vp["cpu_us"]) + _cpu_us
		_vp["spawn_us"] = int(_vp["spawn_us"]) + _t_spawn
		_vp["site_us"] = int(_vp["site_us"]) + _t_site
		_vp["yield_us"] = int(_vp["yield_us"]) + _t_yield
		_vp["yield_n"] = int(_vp["yield_n"]) + _n_yield
	if _lawn_on:
		print("[lawn] (%d,%d) tiles=%d tri=%d | accents=%d tri=%d"
				% [gc0.x, gc0.y, lawn_n, lawn_tri, tuft_n, tuft_tri])
	if (_grass_cards or _grass_sdf) and not _lawn_on:
		print("[cards] (%d,%d) tiles=%d tri=%d | accents=%d tri=%d"
				% [gc0.x, gc0.y, card_n, card_tri, tuft_n, tuft_tri])
	_diag_end(_d0)
	_gc_release()

# ==================== 沿缝厚叶草（K13，2026-11-11，实验档） ====================
# 目标：缝两侧都是草地块时，沿缝撒一排「更暗更密」的草丛实例，读成一道墨草带；
# 任一侧是裸土（色族 3）则不种。几何不是贴图——所以要先在 CPU 侧把 shader 的
# 拼块复算出来（rect_core / rect_bid_at / rect_pick 逐行对照 L3884-3983）。
#
# 精度口径：GLSL 是 float32、GDScript 是 double，hash12 末位差 ~1e-5。色号取整
# 因此可能翻一位 —— 凡是「哈希值贴着色号边界」或「两个 prio 几乎相等」的块，
# 一律打 amb 标记并保守不种（宁可少一条线，也不要往泥-草缝上误种）。
#
# 2026-11-11 修正：GLSL 的 `p3 += dot(...)` **不会**逐分量回卷，最后一步是
# `fract((p3.x+p3.y)*p3.z)` 直接乘未回卷的大数；旧版先把 x/y 各自 fract 再相乘，
# 与 GPU 结果最大差 0.35（分布也从均匀变成偏向低位档）。这会同时算错块几何
# 与色号，必须按 GLSL 的「不回卷」写法复刻。
func _seam_hash12(px: float, py: float) -> float:
	var ax := fposmod(px * 0.1031, 1.0)
	var ay := fposmod(py * 0.1031, 1.0)
	# p3 = fract(vec3(p.xyx) * 0.1031) → p3.z == p3.x；dot(p3, p3.yzx + 33.33)
	var d := ax * (ay + 33.33) + ay * (ax + 33.33) + ax * (ax + 33.33)
	var bx := ax + d
	var by := ay + d
	return fposmod((bx + by) * bx, 1.0)

## shader rect_core 的 CPU 版。返回块 id / 包围盒（旋转空间）与本格切法参数。
func _seam_rect_core(qx: float, qy: float, fx: float, fy: float) -> Dictionary:
	var cm: float = maxf(_zone_rect_cell, 2.0)
	var p2: float = clampf(_zone_rect_split2, 0.0, 1.0)
	var s1 := 0.30 + 0.40 * _seam_hash12(qx + 71.0, qy + 137.0)
	var xax := _seam_hash12(qx + 13.0, qy + 29.0) < 0.5
	var u := fx if xax else fy
	var v := fy if xax else fx
	var hi1 := 1.0 if u > s1 else 0.0
	var hs := _seam_hash12(qx + 211.0 + hi1 * 0.5, qy + 59.0 + hi1 * 0.25)
	var s2 := 0.30 + 0.40 * _seam_hash12(qx + 307.0 + hi1 * 0.5, qy + 173.0 + hi1 * 0.25)
	var cut2 := 1.0 if hs < p2 else 0.0
	var si2 := 1.0 if v > s2 else 0.0
	var sid := si2 * cut2
	var ulo := s1 if hi1 > 0.5 else 0.0
	var uhi := 1.0 if hi1 > 0.5 else s1
	var vlo := s2 if (cut2 > 0.5 and si2 > 0.5) else 0.0
	var vhi := s2 if (cut2 > 0.5 and si2 < 0.5) else 1.0
	var bid := _seam_hash12(qx + hi1 * 0.5 + sid * 0.25, qy + hi1 * 0.75 + sid * 0.125)
	var de := minf(minf(u - ulo, uhi - u), minf(v - vlo, vhi - v)) * cm
	var lo := Vector2(ulo, vlo) if xax else Vector2(vlo, ulo)
	var hi := Vector2(uhi, vhi) if xax else Vector2(vhi, uhi)
	return {"bid": bid, "de": de, "bb0": (Vector2(qx, qy) + lo) * cm,
			"bb1": (Vector2(qx, qy) + hi) * cm, "hi1": hi1, "xax": xax,
			"s1": s1, "s2": s2, "cut2": cut2, "ulo": ulo, "uhi": uhi}


# ==================== T-008 v5：CPU 侧整数域分块 / 键 / 烘表 ====================
# 与 shader 的 ihash / iflr / irot / iblock **逐行同式**。键路径上没有任何浮点：
# 唯一换算入口是 _fix_ix / _fix_iz（IX = int(floor(w32 × 256))，w32 先落 float32）。
# GDScript 的 int 是 64 位，所以每步乘法/移位后都要 & 0xFFFFFFFF 回落 uint32。
# 表（§2.7）：开放寻址 4 探针双散列；keys 按 4 字节拆进 RGBA8，vals = fam<<4 | k。
const IFIX := 256
const ICELL := 1536
const ICELL_LO := 461
const ICELL_HI := 1075
const IROT_C := 3974
const IROT_S := 991
const IROT_SH := 4096
const ITBL_W := 512
const ITBL_H := 256
const ITBL_CAP := ITBL_W * ITBL_H
const IPROBE := 4

var _flat_anchor := Vector2i.ZERO     # 旋转锚点（FIX 单位）
var _flat_base_q := Vector2i.ZERO     # 锚点旋转后的商
var _flat_base_r := Vector2i.ZERO     # 锚点旋转后的余（∈ [0,4096)）
var _flat_anchor_ready := false
var _f32buf := PackedFloat32Array([0.0])

var _tbl_keys := PackedByteArray()
var _tbl_vals := PackedByteArray()
var _tbl_used := 0
var _flat_tbl_entries := {}           # 块键 → val（当前在线区块的并集）
var _flat_tbl_chunk := {}             # 区块 → PackedInt32Array（该区块烘进去的键）
var _flat_tbl_dirty := false
var _flat_tbl_upload_queued := false   # v5.2：表上传合并到每帧一次
var _flat_tbl_tex_keys: ImageTexture = null
var _flat_tbl_tex_vals: ImageTexture = null
var _flat_bake_stat := {"blocks": 0, "insert_fail": 0, "usec": 0, "chunks": 0,
		"probe_sum": 0, "probe_max": 0, "fail_by_chunk": {},
		"t_enum": 0, "t_nb": 0, "t_relax": 0, "t_out": 0}
# v5.3 §4⑦(a)：纯求解丢 WorkerThreadPool，主线程只留提交/入表/上传。
# `--flat-serial=1` 或 _flat_serial=true 时退回同线程求解，用于准入逐 key 对照。
var _flat_serial := false
var _flat_jobs := {}                  # 区块 → WorkerThreadPool task id
var _flat_task_out := {}              # 区块 → 求解结果（{keys, fams, k, t_*}）


## 整数混合器（任务单 §2.3 参考实现）。全 uint32：每步乘法后回落 32 位。
static func _ihash(x: int) -> int:
	x = x & 0xFFFFFFFF
	x = x ^ (x >> 16)
	x = (x * 0x7FEB352D) & 0xFFFFFFFF
	x = x ^ (x >> 15)
	x = (x * 0x846CA68B) & 0xFFFFFFFF
	x = x ^ (x >> 16)
	return x & 0xFFFFFFFF


## 整数 floor 除法（与 shader iflr 同式：GLSL 对负数是向零截断）。
static func _iflr(a: int, b: int) -> int:
	if a >= 0:
		return a / b
	return -((-a + b - 1) / b)


## 世界坐标 → FIX 整数（唯一换算入口）。先落 float32，再 ×256（2 的幂，不引入新误差）。
func _fix_ix(w: float) -> int:
	_f32buf[0] = w
	return int(floor(_f32buf[0] * 256.0))


## 设定旋转锚点（FIX 单位）。base_q/base_r 与 shader irot 配套，结果与锚点选取无关。
func _flat_set_anchor(ax: int, ay: int) -> void:
	_flat_anchor = Vector2i(ax, ay)
	var bx := ax * IROT_C - ay * IROT_S
	var by := ax * IROT_S + ay * IROT_C
	_flat_base_q = Vector2i(_iflr(bx, IROT_SH), _iflr(by, IROT_SH))
	_flat_base_r = Vector2i(bx - _flat_base_q.x * IROT_SH, by - _flat_base_q.y * IROT_SH)
	_flat_anchor_ready = true


## 世界 FIX 整数 → 旋转后整数坐标（与 shader irot 同式，含锚点分片）。
func _fix_irot(ix: int, iy: int) -> Vector2i:
	if not _flat_anchor_ready:
		_flat_set_anchor(_fix_ix(SPAWN_XZ.x), _fix_ix(SPAWN_XZ.y))
	var lx := ix - _flat_anchor.x
	var ly := iy - _flat_anchor.y
	var rx := _flat_base_q.x + _iflr(_flat_base_r.x + lx * IROT_C - ly * IROT_S, IROT_SH)
	var ry := _flat_base_q.y + _iflr(_flat_base_r.y + lx * IROT_S + ly * IROT_C, IROT_SH)
	return Vector2i(rx, ry)


## 旋转坐标 → 块（与 shader iblock 同式）。返回 key / 基底格 / 两级半区 / 包围盒（FIX）。
func _fix_block(rx: int, ry: int) -> Dictionary:
	var qx := _iflr(rx, ICELL)
	var qy := _iflr(ry, ICELL)
	var ux := rx - qx * ICELL
	var uy := ry - qy * ICELL
	var hc := _ihash((_u32(qx) * 0x9E3779B1) & 0xFFFFFFFF ^ _u32(qy))
	var xax := (hc & 1) == 0
	var u := ux if xax else uy
	var v := uy if xax else ux
	var s1 := ICELL_LO + ((hc >> 8) % 614)
	var hi1 := 1 if u >= s1 else 0
	var h1 := _ihash((hc + hi1) & 0xFFFFFFFF)
	var cut2 := true             # v5.1：生产 split2 = 1.00，每个一级半区必切
	var s2 := ICELL_LO + ((h1 >> 9) % 614)
	var si2 := 1 if v >= s2 else 0
	var sid := si2 if cut2 else 0
	var ulo := s1 if hi1 == 1 else 0
	var uhi := ICELL if hi1 == 1 else s1
	var vlo := s2 if (cut2 and si2 == 1) else 0
	var vhi := s2 if (cut2 and si2 == 0) else ICELL
	var b0 := Vector2i(qx * ICELL + (ulo if xax else vlo), qy * ICELL + (vlo if xax else ulo))
	var b1 := Vector2i(qx * ICELL + (uhi if xax else vhi), qy * ICELL + (vhi if xax else uhi))
	var k := _ihash((_ihash((hc + hi1) & 0xFFFFFFFF) + sid) & 0xFFFFFFFF)
	if k == 0:
		k = 1
	return {"key": k, "q": Vector2i(qx, qy), "hi1": hi1, "sid": sid, "b0": b0, "b1": b1}


static func _u32(x: int) -> int:
	return x & 0xFFFFFFFF


## 世界坐标 → 块（键一致性对照与烘表的唯一入口）。
func _fix_key_at(wx: float, wz: float) -> Dictionary:
	# v13 块界曲线化：与 shader zone_bnd_warp 同一条扭曲（先扭再取键），保证
	# 草簇色 / 团族 / 缝草等 CPU 查块与画面上的曲线边界一致。--bnd-warp=0 关。
	if _bnd_warp:
		var dx := (sin(wz * 0.349 + 1.7) * 1.2 + sin(wz * 0.897 + wx * 0.31 + 4.2) * 0.5) * 2.4
		var dz := (sin(wx * 0.327 + 3.1) * 1.2 + sin(wx * 0.861 + wz * 0.29 + 2.8) * 0.5) * 2.4
		wx += dx
		wz += dz
	var r := _fix_irot(_fix_ix(wx), _fix_ix(wz))
	return _fix_block(r.x, r.y)


## shader zone_family_of 的 CPU 版（flat 档 zone_jit = 0 ⇒ sw = (id+0.5)×zone_cell）。
## legacy=true 只给植被落点门禁用：保留改色前的 f0 判据，树位/草位才不会因“地面变绿”重掷。
func _zone_family_cpu(id: Vector2i, legacy: bool = false) -> int:
	var zc := maxf(_zone_cell, 0.5)
	var sw := (Vector2(id) + Vector2(0.5, 0.5)) * zc
	var origin := SPAWN_XZ - Vector2(_sem_size, _sem_size) * 0.5
	var uv := (sw - origin) / _sem_size
	uv = Vector2(clampf(uv.x, 0.002, 0.998), clampf(uv.y, 0.002, 0.998))
	var n := _sem_px
	var fx := clampf(uv.x * float(n) - 0.5, 0.0, float(n - 1))
	var fy := clampf(uv.y * float(n) - 0.5, 0.0, float(n - 1))
	var x0 := int(fx)
	var y0 := int(fy)
	var x1 := mini(x0 + 1, n - 1)
	var y1 := mini(y0 + 1, n - 1)
	var tx := fx - float(x0)
	var ty := fy - float(y0)
	var s := Color(0.0, 0.0, 0.0, 0.0)
	if _zone_sem_img != null:
		var c00 := _zone_sem_img.get_pixel(x0, y0)
		var c10 := _zone_sem_img.get_pixel(x1, y0)
		var c01 := _zone_sem_img.get_pixel(x0, y1)
		var c11 := _zone_sem_img.get_pixel(x1, y1)
		s = c00.lerp(c10, tx).lerp(c01.lerp(c11, tx), ty)
	if s.b > 0.52 or s.r > 0.56 or s.g < 0.34:
		return 2
	var wet_legacy: bool = (s.g > 0.60 or s.a > 0.50) if legacy else false
	var wet_new: bool = s.g > 0.78 if not legacy else false
	if wet_legacy or wet_new:
		return 0
	return 1


## shader zone_over_family 的 CPU 版：sw = **块心**（世界坐标），返回 -1 = 无覆盖族。
## T-023 块级判定：f3/f4/f5 只按块心判一次，与块尺寸无关（旧版按 6 m 基底格心判，
## 一个格里的 4 块共用一族 ⇒ 族界线被量化到 6 m）。
## T-023 步4b（2026-11-15 裁定）：f4/f5 改**块心 ±0.5 m 双采样一致才认族**，
## 清掉掩膜等值线上「块心恰好在雪/沙侧」的孤立单块。`off` = 采样臂（米，块长轴方向）。
## f3 marsh 仍单点：T-022 已验收的口径，不并入本单。
func _flat_over_cpu(sw: Vector2, off: Vector2) -> int:
	if _zone_marsh_img == null and _zone_snow_img == null and _zone_dry_img == null:
		return -1
	if _zone_marsh_img != null and _sem_texel_cpu(_zone_marsh_img, sw) > 0.5:
		return 3
	# T-023 步3 f4：掩膜乘窗边缘权重（窗外 uv 钳边不染雪），与 shader 同序。
	var ew := _sem_edge_w(sw.x, sw.y)
	if _zone_snow_img != null and _snow_line < 900.0:
		if _sem_dup_cpu(_zone_snow_img, sw, off) and ew > 0.5:
			return 4
	# T-023 步4 f5：沙原在雪之后（与 shader 同序）。
	if _zone_dry_img != null and _desert_on:
		if _sem_dup_cpu(_zone_dry_img, sw, off) and ew > 0.5:
			return 5
	return -1


## 掩膜单点取样（nearest，uv 钳边与 shader 一致）。
func _sem_texel_cpu(img: Image, sw: Vector2) -> float:
	var origin := SPAWN_XZ - Vector2(_sem_size, _sem_size) * 0.5
	var uv := (sw - origin) / _sem_size
	uv = Vector2(clampf(uv.x, 0.002, 0.998), clampf(uv.y, 0.002, 0.998))
	var n := _sem_px
	var tx := clampi(int(floorf(uv.x * float(n))), 0, n - 1)
	var ty := clampi(int(floorf(uv.y * float(n))), 0, n - 1)
	return img.get_pixel(tx, ty).r


## 双采样：块心 ±off 两个 texel 都必须命中（±0.5 m ⇒ 块内 1 m 一致）。
func _sem_dup_cpu(img: Image, sw: Vector2, off: Vector2) -> bool:
	if off == Vector2.ZERO:
		return _sem_texel_cpu(img, sw) > 0.5
	return _sem_texel_cpu(img, sw - off) > 0.5 and _sem_texel_cpu(img, sw + off) > 0.5


## 该点是否落在 f4 雪块上（与 `_flat_over_cpu` 的 f4 同口径：雪掩膜 + 窗边缘权重）。
## 只给散布用（草/灌/树在雪面上的取舍），不参与地面族色判定。
func _on_snow(x: float, z: float) -> bool:
	if _zone_snow_img == null or _snow_line >= 900.0:
		return false
	if _sem_edge_w(x, z) <= 0.5:
		return false
	return _sem_texel_cpu(_zone_snow_img, Vector2(x, z)) > 0.5


## shader flat_fam 的 CPU 版：b0/b1 = 块在旋转域的起止（米）。
## 基族按基底格心（口径不变），覆盖族按块心（±0.5 m 双采样，沿块长轴）。
func _flat_fam_cpu(b0: Vector2, b1: Vector2, legacy: bool = false) -> int:
	var cm := maxf(_zone_rect_cell, 2.0)
	var q := Vector2(floorf(b0.x / cm + 1e-4), floorf(b0.y / cm + 1e-4))
	var cc := (q + Vector2(0.5, 0.5)) * cm
	var ca := cos(_zone_rect_rot)
	var sa := sin(_zone_rect_rot)
	var rcx := (b0.x + b1.x) * 0.5
	var rcy := (b0.y + b1.y) * 0.5
	var sw := Vector2(rcx * ca + rcy * sa, -rcx * sa + rcy * ca)
	# 采样臂沿块「长轴」：长轴上更容易跨过族界 ⇒ 抖动块被拒得更干净
	var off := Vector2(0.5, 0.0) if absf(b1.x - b0.x) >= absf(b1.y - b0.y) else Vector2(0.0, 0.5)
	var offw := Vector2(off.x * ca + off.y * sa, -off.x * sa + off.y * ca)
	var o := _flat_over_cpu(sw, offw)
	if o >= 0:
		return o
	var wc := Vector2(cc.x * ca + cc.y * sa, -cc.x * sa + cc.y * ca)
	var zc := maxf(_zone_cell, 0.5)
	return _zone_family_cpu(Vector2i(floori(wc.x / zc), floori(wc.y / zc)), legacy)


## v5.7 方案 C 的场（纯函数，与离线实测同一支）：
##   u = vnoise(x+warp, z+warp, λ22, seed3)，warp = ±8 m / λ70 / seed11,23
##   k = k_lo(f) + clamp(round(u * 4), 0, 4)
## 无初值场、无轮数、不看邻居、不看区块边界 ⇒ 同 key 必同值。
static func _flat_hsh(ix: int, iz: int, seed_c: int) -> float:
	var n: int = ix * FLAT_HASH_X + iz * FLAT_HASH_Z + seed_c
	n = n & 0xFFFFFFFF
	n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
	return float((n ^ (n >> 16)) & 0xFFFFFF) / float(0xFFFFFF)


static func _flat_vnoise(x: float, z: float, lam: float, seed_c: int) -> float:
	var gx := x / lam
	var gz := z / lam
	var ix := floori(gx)
	var iz := floori(gz)
	var fx := gx - float(ix)
	var fz := gz - float(iz)
	var sx := fx * fx * (3.0 - 2.0 * fx)
	var sz := fz * fz * (3.0 - 2.0 * fz)
	var a := _flat_hsh(ix, iz, seed_c)
	var b := _flat_hsh(ix + 1, iz, seed_c)
	var c := _flat_hsh(ix, iz + 1, seed_c)
	var d := _flat_hsh(ix + 1, iz + 1, seed_c)
	return (a + (b - a) * sx) * (1.0 - sz) + (c + (d - c) * sx) * sz


static func flat_field_u(x: float, z: float) -> float:
	var wx := x + (_flat_vnoise(x, z, FLAT_WARP_LAM, FLAT_HASH_S11) - 0.5) * (FLAT_WARP_AMP * 2.0)
	var wz := z + (_flat_vnoise(x, z, FLAT_WARP_LAM, FLAT_HASH_S23) - 0.5) * (FLAT_WARP_AMP * 2.0)
	return _flat_vnoise(wx, wz, FLAT_LAM, FLAT_HASH_S3)


## 单个 6 m 格（旋转域格心）的基准档 0..4。
func _flat_step_cell(ix: int, iz: int) -> int:
	var cx := (float(ix) + 0.5) * _fc_jit_cell
	var cz := (float(iz) + 0.5) * _fc_jit_cell
	return clampi(int(floor(flat_field_u(cx, cz) * float(FLAT_STEPS) + 0.5)), 0, FLAT_STEPS)


## 6 m 格点（cell 边长的整数倍，非格心）→ raw 档（shader flat_step_pt 同式）。
func _flat_step_pt(ix: int, iz: int) -> int:
	return clampi(int(floor(flat_field_u(float(ix) * _fc_jit_cell,
			float(iz) * _fc_jit_cell) * float(FLAT_STEPS) + 0.5)), 0, FLAT_STEPS)


## 格间平滑：块心对周围 6 m 格点四角做双线性插值后再量化（shader 同式）。
## 格线处连续，相邻块 raw 档最多差 1；不再需要夹紧。
func _flat_step_bilin(cx_m: float, cz_m: float) -> int:
	var gx := cx_m / _fc_jit_cell
	var gz := cz_m / _fc_jit_cell
	var ix := floori(gx)
	var iz := floori(gz)
	var fx := gx - float(ix)
	var fz := gz - float(iz)
	var a := float(_flat_step_pt(ix, iz))
	var b := float(_flat_step_pt(ix + 1, iz))
	var c := float(_flat_step_pt(ix, iz + 1))
	var d := float(_flat_step_pt(ix + 1, iz + 1))
	var u := (a + (b - a) * fx) * (1.0 - fz) + (c + (d - c) * fx) * fz
	return clampi(int(floor(u + 0.5)), 0, FLAT_STEPS)


## 模式 3：全局格值表。固定原点 (−half,−half) 行主序（iz 外、ix 内）一次算完：
## 每格取 raw 量化值，再钳到 [已赋值西邻−1, 已赋值南邻+1]；空集取更接近 raw 的一端。
## 因为只读已赋值的西/南邻，结果只取决于原点和扫描顺序，与区块加载顺序无关。
func _flat_step_tbl_build() -> void:
	var t0 := Time.get_ticks_usec()
	var h := _fc_step_half
	var n := h * 2 + 1
	var tbl := PackedByteArray()
	tbl.resize(n * n)
	for iz in range(-h, h + 1):
		var row := (iz + h) * n
		for ix in range(-h, h + 1):
			var raw := _flat_step_cell(ix, iz)
			var has := false
			var lo := 0
			var hi := FLAT_STEPS
			if ix > -h:
				var wv := int(tbl[row + ix - 1 + h])
				lo = wv - 1
				hi = wv + 1
				has = true
			if iz > -h:
				var sv := int(tbl[row - n + ix + h])
				if has:
					lo = maxi(lo, sv - 1)
					hi = mini(hi, sv + 1)
				else:
					lo = sv - 1
					hi = sv + 1
					has = true
			var st := raw
			if has:
				if lo <= hi:
					st = clampi(raw, lo, hi)
				else:
					# 两邻居差 ≥3：区间为空，取更接近 raw 的一端（并列取高的一侧）
					st = lo if absi(raw - lo) <= absi(raw - hi) else hi
			tbl[row + ix + h] = st
	_fc_step_tbl = tbl
	print("[fc] jit-step 格值表 %d×%d（±%d 格 = ±%.0f m）%.1f ms"
			% [n, n, h, float(h) * _fc_jit_cell,
			(Time.get_ticks_usec() - t0) / 1000.0])


func _flat_step_tbl_at(cx_m: float, cz_m: float) -> int:
	if _fc_step_tbl.is_empty():
		_flat_step_tbl_build()
	var ix := floori(cx_m / _fc_jit_cell)
	var iz := floori(cz_m / _fc_jit_cell)
	var h := _fc_step_half
	if ix < -h or ix > h or iz < -h or iz > h:
		return _flat_step_cell(ix, iz)   # 表外兜底：raw（不限步）
	return int(_fc_step_tbl[(iz + h) * (h * 2 + 1) + (ix + h)])


## T-024：单个尺度的可解析权重（0..1）。块采样边长 blk_m 小于 λ/4 → 完整保留；
## 大于 λ/2 → 该尺度已无法被块网格解析，退到权重 0（调用方用场均值 0.5 代替，不归零）。
static func _gn_res_w(lam: float, blk_m: float) -> float:
	return clampf((lam * 0.5 - blk_m) / (lam * 0.25), 0.0, 1.0)


## T-024：多尺度值噪声 → 0..4 档（纯函数：只吃块心坐标与块采样边长）。
## v = (2.2·u190 + 1.0·u70 + 0.5·u22 + 中尺度 w·u_λ) / Σw，再按 5–95 分位拉伸
## （常数 0.1919 / 0.6778 取自 ±400 m 试玩域、2 m 采样的实测分位）后 floor 到 5 档。
## 中尺度（_gn_mid_lam>0）一律「整体归一」：分子加权和、分母把 w 也加进去，
## 不用「保持原有比例」那种分段缩放——后者会改变 190/70/22 三层的相对幅度，
## 六个变体之间就不能再横比。拉伸常数六个变体共用一份，保证色阶映射完全一致。
## 淡出按波长定：某尺度不可解析时按权重补场均值 0.5 而不是补 0，
## 合成值仍落在 0.5（中层档），远处/粗采样不会塌成族的最暗纯色。
func _flat_noise_st(cx_m: float, cz_m: float, blk_m: float) -> int:
	var v1 := _flat_vnoise(cx_m, cz_m, GN_LAM1, GN_S1)
	var v2 := _flat_vnoise(cx_m, cz_m, GN_LAM2, GN_S2)
	var v3 := _flat_vnoise(cx_m, cz_m, GN_LAM3, GN_S3)
	var w1 := _gn_res_w(GN_LAM1, blk_m)
	var w2 := _gn_res_w(GN_LAM2, blk_m)
	var w3 := _gn_res_w(GN_LAM3, blk_m)
	var v := (GN_W1 * lerpf(0.5, v1, w1) + GN_W2 * lerpf(0.5, v2, w2)
			+ GN_W3 * lerpf(0.5, v3, w3))
	var wsum := GN_W1 + GN_W2 + GN_W3
	if _gn_mid_lam > 0.0 and _gn_mid_w > 0.0:
		var wm := _gn_res_w(_gn_mid_lam, blk_m)
		v += _gn_mid_w * lerpf(0.5, _flat_vnoise(cx_m, cz_m, _gn_mid_lam, GN_S4), wm)
		if _gn_mid_mode == 0:
			wsum += _gn_mid_w
	v /= wsum
	var c := clampf((v - 0.1919) * 2.0580, 0.0, 1.0)
	return clampi(int(floor(c * 5.0)), 0, FLAT_STEPS)


## T-026：曲率驱动的绝对档位（规则文档 v2 §3.2 / §4）。
## cx_m/cz_m 是「旋转域米制」块心，先转回世界坐标再取样（与 _flat_fam_cpu 同一对 ca/sa）。
## 只读 _curv_* 场：无共享可写状态、不调 ground_h ⇒ WorkerThreadPool 里可以安全调用。
func _flat_curv_k(cx_m: float, cz_m: float, fam: int) -> int:
	var ca := cos(_zone_rect_rot)
	var sa := sin(_zone_rect_rot)
	var wx := cx_m * ca + cz_m * sa
	var wz := -cx_m * sa + cz_m * ca
	var n := _sem_px
	var step := _sem_size / float(n)
	var tx := clampf((wx - (SPAWN_XZ.x - _sem_size * 0.5)) / step - 0.5, 0.0, float(n - 1))
	var tz := clampf((wz - (SPAWN_XZ.y - _sem_size * 0.5)) / step - 0.5, 0.0, float(n - 1))
	var cf := _curv_bl(_curv_cf, tx, tz)
	var cc := _curv_bl(_curv_cc, tx, tz)
	var hgt := _curv_bl(_curv_h, tx, tz)
	var wet := _curv_bl(_curv_wet, tx, tz)
	var sl := _curv_bl(_curv_sl, tx, tz)

	# 敏感度 = 全局 |c| 中位 ÷ 该族 |c| 中位（文档 §4）：让各族进同一套阈值时档位份额一致。
	var sens := 1.0
	match fam:
		0: sens = 1.10
		1: sens = 0.67
		2: sens = 0.95
		3: sens = 3.00   # 原始 5.6，截顶：2 m 网格残差会一起被放大
		4: sens = 0.92
		5: sens = 0.23
	# 分级阈值 = |c| 分布的 p70/p88/p97（8 m 窗 / 24 m 窗），文档 §3.1。
	var ff := _curv_class(absf(cf) * sens, 0.025, 0.068, 0.217)
	var fc := _curv_class(absf(cc) * sens, 0.021, 0.049, 0.111)
	var lv := int(round(0.65 * float(ff) + 0.35 * float(fc)))
	# 符号只提升 0→1、1→2：L=2 的块已经较深，再 +1 会把 f2 的凹坡整体推到最暗（P22 破闸）。
	var sgn := 1 if cf > 0.0 else 0
	var c := lv
	var c2 := fc
	if lv < 2:
		c = mini(lv + sgn, 2)
	if fc < 2:
		c2 = mini(fc + sgn, 2)
	# 族上限：被草/水盖住的族最多 2 档，曲率给满会变成「花地」。
	if fam == 1 or fam == 3:
		c = mini(c, 2)
		c2 = mini(c2, 2)
	# 高程台阶（h < 36 / < 84 / ≥84）。文档的 ±6 m 线性带在「按块心取整」后与硬台阶
	# 逐位等价（带内取整仍是在 36 / 84 处翻档），所以这里直接写台阶。
	var hb := 0
	if hgt >= 84.0:
		hb = 2
	elif hgt >= 36.0:
		hb = 1
	var kf := 0
	var kc := 0
	# 每族基线 B_f 取文档 §4「实际用档」列：f0 0..3 / f1 2..4 / f2 0..4 / f3 0..2。
	# §3.2 写的 4−C−H_eff 是 B=4 的默认式，只在 f1/f2 上字面成立（见票面回报）。
	var base := 4
	match fam:
		0: base = 3
		3: base = 2
	if fam == 4:
		# 雪原：方向反转——凹 = 积雪厚 = 亮，凸 = 风蚀露岩 = 暗，所以是 C + H4 而不是 B−C。
		# （若把这条改回 4−C 就是 bug：会把雪原的沟壑画成最暗。）
		var h4 := 0
		if hgt >= 112.0:
			h4 = 2
		elif hgt >= 96.0:
			h4 = 1
		var st := 1 if sl >= 40.0 else 0
		kf = clampi(c + h4 - st, 0, 4)
		kc = clampi(c2 + h4 - st, 0, 4)
	elif fam == 5:
		# 沙原：脊亮沟暗（凸更亮 = 凹更深），基线 3。
		kf = clampi(3 - c, 0, 4)
		kc = clampi(3 - c2, 0, 4)
	else:
		var heff := mini(hb, c)
		var heff2 := mini(hb, c2)
		kf = clampi(base - c - heff, 0, 4)
		kc = clampi(base - c2 - heff2, 0, 4)
		if fam == 0 and wet >= 0.82:
			kf -= 1          # 沟底/水边湿泥本身要深
			kc -= 1
		elif fam == 3 and wet >= 0.86:
			kf -= 1
			kc -= 1
		elif fam == 2 and sl >= 24.0:
			# 崖面读成「体块」而不是碎花；±3° 带在整数档上落成阈值 24°。
			kf -= 1
			kc -= 1
	# 粗窗包络：细窗只允许偏离 24 m 窗算出的档 ±1（|Δk|≥3 的修法）。
	var k := clampi(kf, kc - 1, kc + 1)
	return mini(int(FLAT_K_LO[fam]) + clampi(k, 0, FLAT_STEPS), int(FLAT_K_HI[fam]))


## 硬阈值三级分类（文档 §3.1；v2 已不用哈希抖动，带宽留给后续转连续插值）。
static func _curv_class(a: float, t0: float, t1: float, t2: float) -> int:
	if a < t0:
		return 0
	if a < t1:
		return 1
	if a < t2:
		return 2
	return 3


## T-027：高程等高线档位。同高同色，色界即等高线（硬阶梯，不做过渡带）。
## 只读 2 m 高度场（_curv_h），worker 线程安全。
## 方向：默认「越高越深」（k 随海拔下降）——沿用文档 H_eff 的语义；
##       唯一例外 f4 雪原反向（越高越亮），否则雪线以上会整片压成灰。
func _flat_elev_k(cx_m: float, cz_m: float, fam: int) -> int:
	var ca := cos(_zone_rect_rot)
	var sa := sin(_zone_rect_rot)
	var wx := cx_m * ca + cz_m * sa
	var wz := -cx_m * sa + cz_m * ca
	var n := _sem_px
	var step := _sem_size / float(n)
	var tx := clampf((wx - (SPAWN_XZ.x - _sem_size * 0.5)) / step - 0.5, 0.0, float(n - 1))
	var tz := clampf((wz - (SPAWN_XZ.y - _sem_size * 0.5)) / step - 0.5, 0.0, float(n - 1))
	# 每族档界错开几米：同一条等高线不会跨族接成横线。
	var h := _curv_bl(_curv_h, tx, tz) + float(ELEV_OFF[fam])
	var band := 0
	for t in ELEV_CUT:
		if h >= float(t):
			band += 1
	band = clampi(band, 0, 4)
	var rel: int = band if fam == 4 else (4 - band)
	return mini(int(FLAT_K_LO[fam]) + rel, int(FLAT_K_HI[fam]))


## 块心（旋转域米制）→ 全局 k。族只提供 k_lo 与 clamp 区间。
## blk_m = 块的平均边长（米），只给 --ground-noise 的尺度淡出用。
func _flat_field_k(cx_m: float, cz_m: float, fam: int, blk_m: float = 3.0) -> int:
	if _ground_elev != 0 and _curv_ready:
		return _flat_elev_k(cx_m, cz_m, fam)
	if _ground_curv != 0 and _curv_ready:
		return _flat_curv_k(cx_m, cz_m, fam)
	if _ground_noise != 0:
		return int(FLAT_K_LO[fam]) + _flat_noise_st(cx_m, cz_m, blk_m)
	if _fc_jit == 0:
		return int(FLAT_K_LO[fam])
	var st := 0
	if _fc_jit_step != 0:
		st = _flat_step_tbl_at(cx_m, cz_m)
	elif _fc_jit_smooth != 0:
		st = _flat_step_bilin(cx_m, cz_m)
	elif _fc_jit == 2:
		var ix := int(floor(cx_m / _fc_jit_cell))
		var iz := int(floor(cz_m / _fc_jit_cell))
		st = _flat_step_cell(ix, iz)
		if _fc_jit_clamp != 0:
			# 四邻格 raw 档位：要求 |st - nb| ≤ 1 ⇒ st ∈ [max_nb-1, min_nb+1]
			var a := _flat_step_cell(ix - 1, iz)
			var b := _flat_step_cell(ix + 1, iz)
			var c := _flat_step_cell(ix, iz - 1)
			var d := _flat_step_cell(ix, iz + 1)
			var lo: int = maxi(maxi(a, b), maxi(c, d)) - 1
			var hi: int = mini(mini(a, b), mini(c, d)) + 1
			if lo <= hi:
				st = clampi(st, lo, hi)
			else:
				# 邻格自身已越 2 档（场有断崖）：取五格中位，不加守卫带
				var arr := [st, a, b, c, d]
				arr.sort()
				st = int(arr[2])
	else:
		st = int(floor(flat_field_u(cx_m, cz_m) * float(FLAT_STEPS) + 0.5))
	return int(FLAT_K_LO[fam]) + clampi(st, 0, FLAT_STEPS)


## v6 内芯形状的 CPU 孪生（shader flat_cell_hash / flat_core_* / flat_poly_* 逐位同式）。
## uint32 乘法在 GDScript 里手动截断；移位用 >>（与 shader 同，负数按 floor）。
const FLAT_DIR32 := [
	Vector2i(4096, 0), Vector2i(4017, 799), Vector2i(3784, 1567), Vector2i(3406, 2276),
	Vector2i(2896, 2896), Vector2i(2276, 3406), Vector2i(1567, 3784), Vector2i(799, 4017),
	Vector2i(0, 4096), Vector2i(-799, 4017), Vector2i(-1567, 3784), Vector2i(-2276, 3406),
	Vector2i(-2896, 2896), Vector2i(-3406, 2276), Vector2i(-3784, 1567), Vector2i(-4017, 799),
	Vector2i(-4096, 0), Vector2i(-4017, -799), Vector2i(-3784, -1567), Vector2i(-3406, -2276),
	Vector2i(-2896, -2896), Vector2i(-2276, -3406), Vector2i(-1567, -3784), Vector2i(-799, -4017),
	Vector2i(0, -4096), Vector2i(799, -4017), Vector2i(1567, -3784), Vector2i(2276, -3406),
	Vector2i(2896, -2896), Vector2i(3406, -2276), Vector2i(3784, -1567), Vector2i(4017, -799),
]


func _flat_lvl_hash(x: int) -> int:
	var h := x & 0xFFFFFFFF
	h = (h ^ (h >> 15)) & 0xFFFFFFFF
	h = (h * 3266489917) & 0xFFFFFFFF
	h = (h ^ (h >> 13)) & 0xFFFFFFFF
	return h


## L0：块心所在的 32 m 容器（8192 FIX）→ 0/1
func _flat_lvl_d0(prx: int, pry: int) -> int:
	var cx := prx >> 13
	var cy := pry >> 13
	var h := ((cx & 0xFFFFFFFF) * 2654435761) & 0xFFFFFFFF
	h = (h ^ (((cy & 0xFFFFFFFF) * 2246822519) & 0xFFFFFFFF)) & 0xFFFFFFFF
	return _flat_lvl_hash(h) & 1


## 格哈希：v6 的 L1/L2 全部参数都从它派生
func _flat_cell_hash(cx: int, cy: int) -> int:
	var h := ((cx & 0xFFFFFFFF) * 2654435761) & 0xFFFFFFFF
	h = (h ^ (((cy & 0xFFFFFFFF) * 2246822519) & 0xFFFFFFFF)) & 0xFFFFFFFF
	return _flat_lvl_hash(h)


func _flat_core_hash(hc: int, j: int) -> int:
	var x := (hc * 747796405) & 0xFFFFFFFF
	x = (x + ((j * 2891336453) & 0xFFFFFFFF) + 0x9E3779B9) & 0xFFFFFFFF
	return _flat_lvl_hash(x)


## v8：32 项余弦表（8192·cos(2πi/32)），与 shader FC_COS32 逐项相同
const FC_COS32 := [8192, 8034, 7569, 6812, 5793, 4551, 3135, 1598,
	0, -1598, -3135, -4551, -5793, -6812, -7569, -8034,
	-8192, -8034, -7569, -6812, -5793, -4551, -3135, -1598,
	0, 1598, 3135, 4551, 5793, 6812, 7569, 8034]


## v8 参数换算：面积比 → 基准半径（FIX）。超椭圆 |x/a|^n+|y/b|^n ≤ 1 在 a=b=r 时
## 面积 = 4r²·Γ(1+1/n)²/Γ(1+2/n)，故 r = √(ratio1·8192² / 系数)。
## 深层 = 中层面积 × ratio2 ⇒ 线性比 √ratio2（0.30 ⇒ 0.5477，不是 0.30）。
func _fc_setup() -> void:
	var fac := PI
	if _fc_n == 3:
		fac = 3.532613
	elif _fc_n == 4:
		fac = 3.707630
	_fc_r1 = int(sqrt(_fc_ratio1 * 67108864.0 / fac))
	_fc_r2q = int(sqrt(_fc_ratio2) * 8192.0)
	_fc_amp_q = int(_fc_amp * 8192.0)
	# 模式 3 的格值表在主线程一次算完（烘焙求解在 WorkerThreadPool 里只读，不并发建表）。
	if _fc_jit_step != 0 and _fc_step_tbl.is_empty():
		_flat_step_tbl_build()


## 整数牛顿开方（与 shader fc_isqrt 同算法，保证 CPU/shader 逐位一致）
func _fc_isqrt(v: int) -> int:
	if v <= 0:
		return 1
	var x := v
	var y := (x + 1) / 2
	for i in range(12):
		if y >= x:
			break
		x = y
		y = (x + v / x) / 2
	return x


## 块心方向上的扰动半径（FIX）：r1·(1 + A·cos(kθ+φ))，方向量化到 1 m。
func _fc_rad(q: Vector2i, r1: int, hc: int) -> int:
	var q4 := Vector2i(q.x >> 4, q.y >> 4)
	var s := q4.x * q4.x + q4.y * q4.y
	if s == 0:
		return r1
	var ph := _flat_lvl_hash(hc ^ 0x9E3779B9) % 32
	var cph: int = FC_COS32[ph]
	var sph: int = FC_COS32[(ph + 24) % 32]
	var g := 0
	if _fc_k < 3:
		# k=2：cos2θ=(x²−y²)/ρ²、sin2θ=2xy/ρ² 都是有理式 ⇒ 一次除法，不用开方
		var num := (q4.x * q4.x - q4.y * q4.y) * cph - (q4.x * q4.y * 2) * sph
		var gn := absi(num) / s
		g = -gn if num < 0 else gn
	else:
		var rho := _fc_isqrt(s)
		var cn := (absi(q4.x) * 8192) / rho
		var snn := (absi(q4.y) * 8192) / rho
		var c := -cn if q4.x < 0 else cn
		var sn := -snn if q4.y < 0 else snn
		var c2 := (c * c) >> 13
		var s2 := (sn * sn) >> 13
		var c3 := ((4 * c2 * c) >> 13) - 3 * c
		var s3 := 3 * sn - ((4 * s2 * sn) >> 13)
		g = (c3 * cph - s3 * sph) >> 13
	var t := (r1 * g) >> 13
	return r1 + ((t * _fc_amp_q) >> 13)


## 超椭圆判定：n=2 用精确整数（x²+y² ≤ r²）；n=3/4 降到 1/8 m 整数格再比幂（无除法）。
func _fc_in(q: Vector2i, r: int) -> bool:
	var ax := absi(q.x)
	var ay := absi(q.y)
	if ax > r or ay > r:
		return false
	if _fc_n <= 2:
		return ax * ax + ay * ay <= r * r
	var axs := (ax + 16) >> 5
	var ays := (ay + 16) >> 5
	var rs := (r + 16) >> 5
	if _fc_n == 3:
		return axs * axs * axs + ays * ays * ays <= rs * rs * rs
	return axs * axs * axs * axs + ays * ays * ays * ays <= rs * rs * rs * rs


## 基准半径（FIX）。6 边近凸多边形面积因子 ≈2.105 ⇒ r = 705.6·√f：
## n=1 → 26/30/34/38%，n=2 → 10/11/12%
func _flat_core_r(hj: int, ncore: int) -> int:
	if ncore == 1:
		var k := hj % 4
		return 2880 if k == 0 else (3092 if k == 1 else (3293 if k == 2 else 3480))
	var k2 := hj % 3
	return 1786 if k2 == 0 else (1874 if k2 == 1 else 1957)


## 第 j 个芯的中心（相对格心）
func _flat_core_ctr(hc: int, ncore: int, j: int, r: int) -> Vector2i:
	var bi := (hc >> 8) % 32
	var hj := _flat_core_hash(hc, j)
	var ai := 0
	var m := 0
	if ncore == 1:
		ai = (hj >> 8) % 32
		m = mini(819 + (hj >> 13) % 820, 4096 - r - 96)
	else:
		ai = (bi + 16 * j + (hj >> 9) % 3 - 1 + 32) % 32
		m = 2048
	var d: Vector2i = FLAT_DIR32[ai]
	return Vector2i((d.x * m) >> 12, (d.y * m) >> 12)


## 顶点半径档位：一个芯只哈希一次，6 个顶点各取 5 bit（0–31 → 80–100%）
func _flat_vtx_rad(hv: int, i: int) -> int:
	return 80 + int((((hv >> (i * 5)) & 31) * 21) / 32)


## 折线多边形第 i 个顶点（相对芯心）；6 边固定
func _flat_poly_v(hv: int, i: int, r: int, rot: int) -> Vector2i:
	var idx := (rot + (i * 32 + 3) / 6) % 32
	var rad := (r * _flat_vtx_rad(hv, i)) / 100
	var d: Vector2i = FLAT_DIR32[idx]
	return Vector2i((d.x * rad) >> 12, (d.y * rad) >> 12)


## 交点法判点是否在 6 边折线多边形内（全整数）
func _flat_poly_in(q: Vector2i, r: int, rot: int, hv: int) -> bool:
	if absi(q.x) > r or absi(q.y) > r:
		return false
	var inside := false
	var a := _flat_poly_v(hv, 0, r, rot)
	for i in range(1, 7):
		var b := _flat_poly_v(hv, 0 if i == 6 else i, r, rot)
		var dy := b.y - a.y
		if (a.y > q.y) != (b.y > q.y):
			var lhs := (q.x - a.x) * dy
			var rhs := (q.y - a.y) * (b.x - a.x)
			var cross := (lhs < rhs) if dy > 0 else (lhs > rhs)
			if cross:
				inside = not inside
		a = b
	return inside


## 格界守卫带：块自身尺寸再外扩一份仍跨 32 m 容器线 ⇒ 这块贴着格界
func _flat_cell_guard(b0: Vector2i, b1: Vector2i) -> bool:
	var e := b1 - b0
	return ((b0.x - e.x) >> 13) != ((b1.x + e.x) >> 13) \
			or ((b0.y - e.y) >> 13) != ((b1.y + e.y) >> 13)


## 该格的芯清单（探针统计用）：[{r, nv}, ...]
func _flat_cell_cores(cx: int, cy: int) -> Array:
	if _fc_mode == 1:
		return [{"r": _fc_r1, "nv": 0}]
	var hc := _flat_cell_hash(cx, cy)
	var u := _flat_lvl_hash(hc ^ 0x68BC21EB) % 10
	var ncore := 1 if u < 7 else 2
	var out: Array = []
	for j in range(ncore):
		var hj := _flat_core_hash(hc, j)
		out.append({"r": _flat_core_r(hj, ncore), "nv": 6})
	return out


## 块的 [d0, d1, d2]（L0 容器 / L1 折线芯 / L2 小芯），芯判定是块级的
func _flat_nest_d(b0: Vector2i, b1: Vector2i) -> Array:
	var bc := Vector2i((b0.x + b1.x) >> 1, (b0.y + b1.y) >> 1)
	var cell := Vector2i(bc.x >> 13, bc.y >> 13)
	var d0 := _flat_lvl_d0(bc.x, bc.y)
	var d1 := d0
	var d2 := d0
	if _fc_mode == 1:
		# v8：容器坐标 1 个超椭圆芯，跨块连续；判定只吃块心 ⇒ 逐块常量。
		# _fc_guard=1 时恢复 v7 口径：32 m 格界一块内不带层次（L0 翻档会叠成 3 档硬违约）。
		if _fc_guard == 0 or not _flat_cell_guard(b0, b1):
			var hc8 := _flat_cell_hash(cell.x, cell.y)
			var q8 := Vector2i(bc.x - (cell.x * 8192 + 4096), bc.y - (cell.y * 8192 + 4096))
			var r8 := _fc_rad(q8, _fc_r1, hc8)
			if _fc_in(q8, r8):
				d1 = d0 + 1
				d2 = d1
				if _fc_in(q8, (r8 * _fc_r2q) >> 13):
					d2 = d1 + 1
		return [d0, d1, d2]
	if not _flat_cell_guard(b0, b1):
		var hc := _flat_cell_hash(cell.x, cell.y)
		var u := _flat_lvl_hash(hc ^ 0x68BC21EB) % 10
		var ncore := 1 if u < 7 else 2
		var q := Vector2i(bc.x - (cell.x * 8192 + 4096), bc.y - (cell.y * 8192 + 4096))
		var hit := -1
		var hit_r := 0
		var hit_c := Vector2i.ZERO
		var hit_h := 0
		for j in range(ncore):
			var hj := _flat_core_hash(hc, j)
			var r := _flat_core_r(hj, ncore)
			var cj := _flat_core_ctr(hc, ncore, j, r)
			var qq := q - cj
			if absi(qq.x) > r or absi(qq.y) > r:
				continue
			if _flat_poly_in(qq, r, _flat_lvl_hash(hj ^ 0x51ED270B) % 32, hj):
				hit = j
				hit_r = r
				hit_c = cj
				hit_h = hj
				break
		if hit >= 0:
			d1 = d0 + 1
			d2 = d1
			var r_in := (hit_r * 693) / 1000
			var r2 := mini((hit_r * 30) / 100, r_in - 1024)
			if r2 >= 420:
				var room := r_in - r2 - 1024
				var h2 := _flat_lvl_hash(hit_h ^ 0x2545F491)
				var off := Vector2i.ZERO
				if room > 0:
					var m2 := mini(room, (h2 >> 12) % 241)
					var dv: Vector2i = FLAT_DIR32[(h2 >> 6) % 32]
					off = Vector2i((dv.x * m2) >> 12, (dv.y * m2) >> 12)
				if _flat_poly_in(q - hit_c - off, r2,
						_flat_lvl_hash(h2 ^ 0x51ED270B) % 32, h2):
					d2 = d1 + 1
	return [d0, d1, d2]


## 把连续内芯叠到块 k 上（本族 clamp）；关闭时原样返回。
func _flat_k_jit_apply(b0: Vector2i, b1: Vector2i, fam: int, k: int) -> int:
	if _block_jit_on == 0:
		return k
	var d: int = int(_flat_nest_d(b0, b1)[2])
	var klo := int(FLAT_K_LO[fam])
	return clampi(k + d, klo, klo + FLAT_STEPS)


# ---- v5.5 §2.6 邻接枚举（求解器与 ④ 判据唯一入口）-------------------------------
const ZONE_ADJ_MIN_OVL := 128     # 共享正边重叠 ≥ 0.5 m（128 FIX 单位）


## blocks: { key(int) -> {"b0": Vector2i, "b1": Vector2i} }（旋转整数域，矩形与轴对齐）。
func zone_adj_index(blocks: Dictionary) -> Dictionary:
	var l := {}
	var r := {}
	var b := {}
	var t := {}
	for key in blocks.keys():
		var bb: Dictionary = blocks[key]
		var b0: Vector2i = bb["b0"]
		var b1: Vector2i = bb["b1"]
		_zone_edge_put(l, b0.x, key)
		_zone_edge_put(r, b1.x, key)
		_zone_edge_put(b, b0.y, key)
		_zone_edge_put(t, b1.y, key)
	return {"l": l, "r": r, "b": b, "t": t}


func _zone_edge_put(d: Dictionary, k: int, v: int) -> void:
	if d.has(k):
		(d[k] as Array).append(v)
	else:
		d[k] = [v]


## v5.5 §2.6：一块的全部四邻 = 共享一条正边、且重叠长度 ≥ 128 单位的块。
## 返回 [{nb_key, overlap}]；逐边枚举，长边贴两块时两条边各出一个邻居
## （聚合是逐邻居计数，每条入射边 1 分，不取最差、不按重叠加权）。
func zone_adj_edges(key: int, blocks: Dictionary, idx: Dictionary) -> Array:
	var out := []
	var bb: Dictionary = blocks[key]
	var b0: Vector2i = bb["b0"]
	var b1: Vector2i = bb["b1"]
	for o in (idx["r"] as Dictionary).get(b0.x, []):
		var ob: Dictionary = blocks[o]
		var ob0: Vector2i = ob["b0"]
		var ob1: Vector2i = ob["b1"]
		var ov: int = mini(b1.y, ob1.y) - maxi(b0.y, ob0.y)
		if ov >= ZONE_ADJ_MIN_OVL:
			out.append({"nb_key": o, "overlap": ov})
	for o in (idx["l"] as Dictionary).get(b1.x, []):
		var ob2: Dictionary = blocks[o]
		var ob20: Vector2i = ob2["b0"]
		var ob21: Vector2i = ob2["b1"]
		var ov2: int = mini(b1.y, ob21.y) - maxi(b0.y, ob20.y)
		if ov2 >= ZONE_ADJ_MIN_OVL:
			out.append({"nb_key": o, "overlap": ov2})
	for o in (idx["t"] as Dictionary).get(b0.y, []):
		var ob3: Dictionary = blocks[o]
		var ob30: Vector2i = ob3["b0"]
		var ob31: Vector2i = ob3["b1"]
		var ov3: int = mini(b1.x, ob31.x) - maxi(b0.x, ob30.x)
		if ov3 >= ZONE_ADJ_MIN_OVL:
			out.append({"nb_key": o, "overlap": ov3})
	for o in (idx["b"] as Dictionary).get(b1.y, []):
		var ob4: Dictionary = blocks[o]
		var ob40: Vector2i = ob4["b0"]
		var ob41: Vector2i = ob4["b1"]
		var ov4: int = mini(b1.x, ob41.x) - maxi(b0.x, ob40.x)
		if ov4 >= ZONE_ADJ_MIN_OVL:
			out.append({"nb_key": o, "overlap": ov4})
	return out


# ---- 烘焙表 ------------------------------------------------------------------
func _tbl_reset() -> void:
	_tbl_keys = PackedByteArray()
	_tbl_keys.resize(ITBL_CAP * 4)
	_tbl_vals = PackedByteArray()
	_tbl_vals.resize(ITBL_CAP)
	_tbl_used = 0


func _tbl_slot(key: int, i: int) -> int:
	var h1 := key % ITBL_CAP
	var h2 := (_ihash((key ^ 0x27D4EB2F) & 0xFFFFFFFF) % ITBL_CAP) | 1
	return (h1 + i * h2) % ITBL_CAP


## 插入（与 shader flat_tbl_fetch 同探针序列）。返回 true = 已写入。
func _tbl_add(key: int, val: int) -> bool:
	for i in IPROBE:
		var s := _tbl_slot(key, i)
		var o := s * 4
		var a := _tbl_keys[o]
		var b := _tbl_keys[o + 1]
		var c := _tbl_keys[o + 2]
		var d := _tbl_keys[o + 3]
		if a == 0 and b == 0 and c == 0 and d == 0:
			_tbl_keys[o] = key & 255
			_tbl_keys[o + 1] = (key >> 8) & 255
			_tbl_keys[o + 2] = (key >> 16) & 255
			_tbl_keys[o + 3] = (key >> 24) & 255
			_tbl_vals[s] = val
			_tbl_used += 1
			return true
		if (a | (b << 8) | (c << 16) | (d << 24)) == key:
			_tbl_vals[s] = val
			return true
	return false


## 查（返回 -1 = 未命中），并记录探针数供装载/命中统计。
func _tbl_get(key: int) -> int:
	for i in IPROBE:
		var s := _tbl_slot(key, i)
		var o := s * 4
		var a := _tbl_keys[o]
		var b := _tbl_keys[o + 1]
		var c := _tbl_keys[o + 2]
		var d := _tbl_keys[o + 3]
		if a == 0 and b == 0 and c == 0 and d == 0:
			return -1
		if (a | (b << 8) | (c << 16) | (d << 24)) == key:
			return _tbl_vals[s]
	return -1


func _tbl_upload() -> void:
	var kimg := Image.create_from_data(ITBL_W, ITBL_H, false, Image.FORMAT_RGBA8, _tbl_keys)
	var vimg := Image.create_from_data(ITBL_W, ITBL_H, false, Image.FORMAT_R8, _tbl_vals)
	_flat_tbl_tex_keys = ImageTexture.create_from_image(kimg)
	_flat_tbl_tex_vals = ImageTexture.create_from_image(vimg)
	if _ground_mat != null:
		_ground_mat.set_shader_parameter("flat_tbl_keys", _flat_tbl_tex_keys)
		_ground_mat.set_shader_parameter("flat_tbl_vals", _flat_tbl_tex_vals)
		_ground_mat.set_shader_parameter("flat_tbl_size", Vector2(ITBL_W, ITBL_H))


## 全量重建：清表 → 按区块坐标排序后重插（顺序固定 ⇒ 表内容确定）。
func _tbl_rebuild() -> void:
	var t0 := Time.get_ticks_usec()
	_tbl_reset()
	var cs := _flat_tbl_chunk.keys()
	cs.sort()
	var fail := 0
	for c in cs:
		var rec: Array = _flat_tbl_chunk[c]
		var ks: PackedInt32Array = rec[0]
		var vs: PackedByteArray = rec[1]
		for i in ks.size():
			if not _tbl_add(ks[i], int(vs[i])):
				fail += 1
	_flat_bake_stat["insert_fail"] = fail
	_flat_tbl_dirty = false
	_tbl_upload()
	_flat_bake_stat["usec"] = int(_flat_bake_stat["usec"]) + (Time.get_ticks_usec() - t0)


## 旋转坐标 → 整数键（不返回几何，烘表热路径用）。
func _fix_key_rot(rx: int, ry: int) -> int:
	var qx := _iflr(rx, ICELL)
	var qy := _iflr(ry, ICELL)
	var hc := _ihash((_u32(qx) * 0x9E3779B1) & 0xFFFFFFFF ^ _u32(qy))
	var ux := rx - qx * ICELL
	var uy := ry - qy * ICELL
	var xax := (hc & 1) == 0
	var u := ux if xax else uy
	var v := uy if xax else ux
	var s1 := ICELL_LO + ((hc >> 8) % 614)
	var hi1 := 1 if u >= s1 else 0
	var h1 := _ihash((hc + hi1) & 0xFFFFFFFF)
	var s2 := ICELL_LO + ((h1 >> 9) % 614)
	var sid := (1 if v >= s2 else 0) if (h1 % 100) < 90 else 0
	var k := _ihash((_ihash((hc + hi1) & 0xFFFFFFFF) + sid) & 0xFFFFFFFF)
	return 1 if k == 0 else k


## 烘一个区块（§2.6 / v5.7 方案 C3b）：枚举区块旋转包围盒覆盖的基底格 → 每格 4 块，
## 块色 = 块心纯函数场量化（无迭代、不看邻居、不看区块边界），直接写进表。
## 输入全是整数键，所以结果与区块生成顺序、重载、流式加载顺序都无关：
## 同一块的键在哪儿算都是同一个数 ⇒ 颜色恒定。
func _flat_bake_chunk(c: Vector2i) -> void:
	if _flat_bake_submit(c):
		_flat_bake_join(c)


## v5.3 §4⑦(a)：提交烘焙。共享状态（表重建 / 语义图 / 锚点 / 区块矩形换算）
## 一律留在主线程，纯求解（枚举 + 块心取场）丢 WorkerThreadPool。
## 返回 false = 当前没开 flat，调用方什么都不用做。
func _flat_bake_submit(c: Vector2i) -> bool:
	if _zone_flat_color == 0:
		return false
	if _flat_tbl_dirty:
		_tbl_rebuild()
	if _zone_sem_img == null and _zone_sem > 0:
		_bake_zone_sem()
	if not _flat_anchor_ready:
		_flat_set_anchor(_fix_ix(CHUNK_ORIGIN.x), _fix_ix(CHUNK_ORIGIN.y))
	var bb := flat_chunk_bounds(c)
	if _flat_serial:
		_flat_task_out[c] = _flat_solve(c, bb.x, bb.y, bb.z, bb.w)
	else:
		var tid := WorkerThreadPool.add_task(
				_flat_solve_job.bind(c, bb.x, bb.y, bb.z, bb.w), false, "t008_flat_bake")
		_flat_jobs[c] = tid
	return true


## 区块 → 旋转域基底格包围盒 (ix0, iy0, ix1, iy1)。
## 主线程与探针共用：探针靠它复现与烘焙完全相同的块布局（真实块表统计用）。
func flat_chunk_bounds(c: Vector2i) -> Vector4i:
	var rect := _chunk_rect(c)
	var rmin := Vector2i(1 << 29, 1 << 29)
	var rmax := Vector2i(-(1 << 29), -(1 << 29))
	for p in [rect.position, Vector2(rect.end.x, rect.position.y),
			Vector2(rect.position.x, rect.end.y), rect.end]:
		var r := _fix_irot(_fix_ix(p.x), _fix_ix(p.y))
		rmin = Vector2i(mini(rmin.x, r.x), mini(rmin.y, r.y))
		rmax = Vector2i(maxi(rmax.x, r.x), maxi(rmax.y, r.y))
	return Vector4i(_iflr(rmin.x, ICELL), _iflr(rmin.y, ICELL),
			_iflr(rmax.x, ICELL), _iflr(rmax.y, ICELL))


func _flat_solve_job(c: Vector2i, ix0: int, iy0: int, ix1: int, iy1: int) -> void:
	_flat_task_out[c] = _flat_solve(c, ix0, iy0, ix1, iy1)


## 取回求解结果并在主线程一次性入表 + 记统计 + 排队上传。
## 求解期间区块已被卸载时结果照收（键是纯函数，入表不会错），由 _flat_unbake_chunk
## 负责摘除；这里不做任何「区块还在不在」的判断。
func _flat_bake_join(c: Vector2i) -> void:
	if _flat_jobs.has(c):
		var tid: int = _flat_jobs[c]
		_flat_jobs.erase(c)
		WorkerThreadPool.wait_for_task_completion(tid)
	if not _flat_task_out.has(c):
		return
	var res: Dictionary = _flat_task_out[c]
	_flat_task_out.erase(c)
	_flat_commit(c, res)


## 纯求解（无共享可写状态）：只读常量，返回全部结果数组。
## v5.7：块色 = 块心纯函数场量化，无迭代/无邻居/无区块边界 ⇒ 只需枚举区块
## 旋转包围盒覆盖的基底格（每格恒 4 块），键与值的集合与旧版内圈完全一致。
func _flat_solve(c: Vector2i, ix0: int, iy0: int, ix1: int, iy1: int) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var keys := PackedInt32Array()
	var fams := PackedByteArray()
	var k0s := PackedInt32Array()
	var cxs := PackedFloat32Array()
	var czs := PackedFloat32Array()
	var ca := cos(_zone_rect_rot)
	var sa := sin(_zone_rect_rot)
	var idx := {}
	for qy in range(iy0, iy1 + 1):
		for qx in range(ix0, ix1 + 1):
			var hc := _ihash((_u32(qx) * 0x9E3779B1) & 0xFFFFFFFF ^ _u32(qy))
			var xax := (hc & 1) == 0
			var s1 := ICELL_LO + ((hc >> 8) % 614)
			var k1 := _ihash(hc & 0xFFFFFFFF)
			var hc1 := _ihash((hc + 1) & 0xFFFFFFFF)
			for hi1 in 2:
				var h1 := k1 if hi1 == 0 else hc1
				var s2 := ICELL_LO + ((h1 >> 9) % 614)
				var ulo := s1 if hi1 == 1 else 0
				var uhi := ICELL if hi1 == 1 else s1
				var kk := _ihash((hc + hi1) & 0xFFFFFFFF)
				for si2 in 2:
					var key := _ihash((kk + si2) & 0xFFFFFFFF)
					if key == 0:
						key = 1
					if idx.has(key):
						continue
					idx[key] = keys.size()
					keys.append(key)
					var vlo := s2 if si2 == 1 else 0
					var vhi := s2 if si2 == 0 else ICELL
					var b0x := qx * ICELL + (ulo if xax else vlo)
					var b0y := qy * ICELL + (vlo if xax else ulo)
					var b1x := qx * ICELL + (uhi if xax else vhi)
					var b1y := qy * ICELL + (vhi if xax else uhi)
					# T-023 块级族：块心判一次 snow/barren（与 shader flat_fam 同口径）。
					# 旧版按基底格心判、一格 4 块共用 ⇒ 族界被量化到 6 m，30 m 下成方块牙。
					var fam := _flat_fam_cpu(
							Vector2(float(b0x), float(b0y)) / float(IFIX),
							Vector2(float(b1x), float(b1y)) / float(IFIX))
					fams.append(fam)
					# v5.7：块色由块心的纯函数场给定（不迭代、不看邻居/区块边界）
					var cxm := float(b0x + b1x) * 0.5 / float(IFIX)
					var czm := float(b0y + b1y) * 0.5 / float(IFIX)
					# T-024：块的平均边长（米）——噪声版按它定各尺度的可解析权重
					var blkm := (float(b1x - b0x) + float(b1y - b0y)) * 0.5 / float(IFIX)
					k0s.append(_flat_field_k(cxm, czm, fam, blkm))
					if _flat_keep_centers:
						cxs.append(cxm * ca + czm * sa)
						czs.append(-cxm * sa + czm * ca)
	var t_enum := Time.get_ticks_usec()
	return {"keys": keys, "fams": fams, "k": k0s,
			"cxs": cxs, "czs": czs,
			"t0": t0, "t_enum": t_enum, "t_nb": t_enum, "t_relax": t_enum}


## 主线程落库：把本区块算出的块写进共享表 + 区块记录 + 统计。
func _flat_commit(c: Vector2i, res: Dictionary) -> void:
	var keys: PackedInt32Array = res["keys"]
	var fams: PackedByteArray = res["fams"]
	var kcur: PackedInt32Array = res["k"]
	var t0: int = res["t0"]
	var t_enum: int = res["t_enum"]
	var t_nb: int = res["t_nb"]
	var t_relax: int = res["t_relax"]
	var n := keys.size()
	var outk := PackedInt32Array()
	var outv := PackedByteArray()
	var fail := 0
	for i in n:
		var key := keys[i]
		var val := (int(fams[i]) << 4) | kcur[i]
		outk.append(key)
		outv.append(val)
		if not _tbl_add(key, val):
			fail += 1
	_flat_tbl_chunk[c] = [outk, outv]
	_flat_bake_stat["insert_fail"] = int(_flat_bake_stat["insert_fail"]) + fail
	if fail > 0:
		var fb: Dictionary = _flat_bake_stat["fail_by_chunk"]
		fb[c] = int(fb.get(c, 0)) + fail
	_flat_bake_stat["blocks"] = int(_flat_bake_stat["blocks"]) + outk.size()
	_flat_bake_stat["chunks"] = int(_flat_bake_stat["chunks"]) + 1
	var t_out := Time.get_ticks_usec()
	_flat_bake_stat["usec"] = int(_flat_bake_stat["usec"]) + (t_out - t0)
	_flat_bake_stat["t_enum"] = int(_flat_bake_stat["t_enum"]) + (t_enum - t0)
	_flat_bake_stat["t_nb"] = int(_flat_bake_stat["t_nb"]) + (t_nb - t_enum)
	_flat_bake_stat["t_relax"] = int(_flat_bake_stat["t_relax"]) + (t_relax - t_nb)
	_flat_bake_stat["t_out"] = int(_flat_bake_stat["t_out"]) + (t_out - t_relax)
	# v5.2 优化 2：同一帧内多个区块只上传一次表（GPU 上传不在烘焙热路径上）
	if not _flat_tbl_upload_queued:
		_flat_tbl_upload_queued = true
		call_deferred("_flat_tbl_upload_now")


func _flat_tbl_upload_now() -> void:
	_flat_tbl_upload_queued = false
	if _pf_on:
		var tt := Time.get_ticks_usec()
		_tbl_upload()
		_pf_tbl_us += Time.get_ticks_usec() - tt
		return
	_tbl_upload()


## 区块卸载：把自己的条目从表里摘掉，下次烘焙前整表重建。
func _flat_unbake_chunk(c: Vector2i) -> void:
	if not _flat_tbl_chunk.has(c):
		return
	_flat_tbl_chunk.erase(c)
	_flat_tbl_dirty = true

## shader rect_bid_at 的 CPU 版（量化 → 旋转 → rect_core，只取 id）。
## 注意 rect_pick 传进来的 bb0/bb1 已经是旋转空间坐标，这里仍按 shader 再旋转一次
## （原实现就是这样「双旋转」的，保持逐位同式，不借机改行为）。
func _seam_bid_at(wx: float, wz: float, rstep: float) -> float:
	var cm: float = maxf(_zone_rect_cell, 2.0)
	var x := wx
	var z := wz
	if rstep > 0.001:
		x = floorf(x / rstep) * rstep
		z = floorf(z / rstep) * rstep
	var nx := x * _seam_c - z * _seam_s
	z = x * _seam_s + z * _seam_c
	x = nx
	var qx := floorf(x / cm)
	var qy := floorf(z / cm)
	return float(_seam_rect_core(qx, qy, x / cm - qx, z / cm - qy)["bid"])

## 色号所属族：quilt_8 = (3,3,1,1) → 0 林荫 / 1 草甸 / 2 枯草 / 3 裸土。
func _seam_fam(ci: int) -> int:
	var f: Vector4 = ZONE_FAM_QUILT_10 if _zone_pal_n >= 10 else ZONE_FAM_QUILT_8
	var acc := 0
	for i in 4:
		acc += int(f[i])
		if ci < acc:
			return i
	return 3

## 槽号 → 实际颜色组（重复槽同色）：0/1/2 = 绿 A/B/C，3/4 = 褐 1/2。
## 「相邻同色」要按颜色组比，不能按槽号比——按槽号会把同色的两个槽算成异色。
func _seam_col(ci: int) -> int:
	if ci < 3:
		return 0
	if ci < 6:
		return 1
	if ci < 8:
		return 2
	if ci < 9:
		return 3
	return 4

## shader rect_pick 的 CPU 版：返回 {ci, amb}。amb = 色号可能因浮点差翻位。
## 第十轮：n 跟随 _zone_pal_n（10 色），且「相邻同色避让」默认关——关掉时与 shader
## 一样直接返回首哈希结果，不再探 8 条边（否则 CPU 会算出和画面不同的色号，
## 缝草就会种到泥块边上）。
func _seam_rect_pick(bid: float, bb0: Vector2, bb1: Vector2, rstep: float) -> Dictionary:
	var n: int = maxi(_zone_pal_n, 2)
	var hv := _seam_hash12(bid * 17.0 + 41.0, 10.0) * float(n)
	var amb := absf(hv - roundf(hv)) < 2e-3
	var ci := int(floorf(hv - 1e-4)) % n
	if _zone_rect_avoid == 0:
		return {"ci": ci, "amb": amb}
	var prio := _seam_hash12(bid * 5.71, 2.33)
	var eps: float = maxf(0.02, _zone_rect_step * 1.05)
	var nb: Array = []
	var nbp: Array = []
	for e in 4:
		for t in 2:
			var sp := Vector2.ZERO
			var ss := 0.30 if t == 0 else 0.70
			if e == 0:
				sp = Vector2(lerpf(bb0.x, bb1.x, ss), bb0.y - eps)
			elif e == 1:
				sp = Vector2(lerpf(bb0.x, bb1.x, ss), bb1.y + eps)
			elif e == 2:
				sp = Vector2(bb0.x - eps, lerpf(bb0.y, bb1.y, ss))
			else:
				sp = Vector2(bb1.x + eps, lerpf(bb0.y, bb1.y, ss))
			var nbid := _seam_bid_at(sp.x, sp.y, rstep)
			if absf(nbid - bid) > 1e-6:
				var nhv := _seam_hash12(nbid * 17.0 + 41.0, 10.0) * float(n)
				if absf(nhv - roundf(nhv)) < 2e-3:
					amb = true
				nb.append(int(floorf(nhv - 1e-4)) % n)
				var np := _seam_hash12(nbid * 5.71, 2.33)
				if absf(np - prio) < 2e-4:
					amb = true
				nbp.append(np)
	for _k in 4:
		var hit := false
		for i in nb.size():
			if int(nb[i]) == ci and prio < float(nbp[i]) - 1e-6:
				hit = true
		if not hit:
			break
		ci = (ci + 1) % n
	return {"ci": ci, "amb": amb}

## 一格（旋转空间 cm 见方）里的全部子块 + 本格切法。四个象限中心各求一次：
## 切点被限制在 0.30~0.70，象限中心 0.25/0.75 永远落在切点两侧，所以四象限必然
## 分别落在四个子块里（未二级切时会有两象限同块，靠 bid 去重）。
func _seam_cell(qx: float, qy: float) -> Dictionary:
	var key := Vector2i(int(qx), int(qy))
	var hit: Variant = _seam_cell_cache.get(key)
	if hit != null:
		return hit
	var blocks: Array = []
	var geom := {}
	for pt in [Vector2(0.25, 0.25), Vector2(0.75, 0.25), Vector2(0.25, 0.75), Vector2(0.75, 0.75)]:
		var r := _seam_rect_core(qx, qy, pt.x, pt.y)
		if geom.is_empty():
			geom = r
		var dup := false
		for b in blocks:
			if absf(float(b["bid"]) - float(r["bid"])) < 1e-9:
				dup = true
				break
		if dup:
			continue
		var pk := _seam_rect_pick(float(r["bid"]), r["bb0"], r["bb1"], _zone_rect_step)
		r["ci"] = int(pk["ci"])
		r["amb"] = bool(pk["amb"])
		blocks.append(r)
	var entry := {"blocks": blocks, "geom": geom}
	_seam_cell_cache[key] = entry
	_seam_dbg_cells += 1
	return entry

## 旋转空间里一点落在哪个子块（空 = 不在任何块内，理论上不该发生）。
func _seam_block_at(p: Vector2) -> Dictionary:
	var cm: float = maxf(_zone_rect_cell, 2.0)
	var e := _seam_cell(floorf(p.x / cm), floorf(p.y / cm))
	for b in e["blocks"]:
		var b0: Vector2 = b["bb0"]
		var b1: Vector2 = b["bb1"]
		if p.x >= b0.x - 1e-4 and p.x <= b1.x + 1e-4 \
				and p.y >= b0.y - 1e-4 and p.y <= b1.y + 1e-4:
			return b
	return {}

## K13 缝草：程序化厚叶草簇（不是卡片）。每条叶是三棱截面、沿高度弯曲、末端收尖，
## 有真实厚度；10 片叶一簇，基部沉入地表，专门插进缝沟里。
## 顶点色按「基部暗、叶尖亮」走，材质复用草的风摆/季相 shader（双面渲染）。
const SEAM_TUFT_BASE := Color(0.012, 0.026, 0.009)
const SEAM_TUFT_TIP := Color(0.042, 0.082, 0.024)
var _seam_tuft_mesh: ArrayMesh = null
var _seam_tuft_ready := false

func _seam_tuft_col(t: float) -> Color:
	return SEAM_TUFT_BASE.lerp(SEAM_TUFT_TIP, clampf(t, 0.0, 1.0))

func _seam_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3,
		ca: Color, cb: Color, cc: Color) -> void:
	st.set_color(ca)
	st.add_vertex(a)
	st.set_color(cb)
	st.add_vertex(b)
	st.set_color(cc)
	st.add_vertex(c)

func _build_seam_tuft_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x5EA3D1
	# K13：每簇 10 片叶，分两组——
	#   6 片「横跨缝口倒伏」：只朝局部 ±X（对齐后就是缝的两侧）铺开，外倾 1.0~1.7 倍株高，
	#     叶尖压到接近地面，从上方把黑缝盖住；
	#   4 片「沿缝短叶」：朝局部 ±Z，补缝带方向的连续度，让整条带不是一段段。
	# 实例 yaw 由 _seam_line 按缝法线传入，所以朝向不随机。
	var blades := 10
	for bi in blades:
		var arch := bi < 6
		var ang := 0.0
		if arch:
			ang = (0.0 if bi % 2 == 0 else PI) + rng.randf_range(-0.70, 0.70)
		else:
			ang = (PI * 0.5 if bi % 2 == 0 else -PI * 0.5) + rng.randf_range(-0.55, 0.55)
		var outv0 := Vector3(cos(ang), 0.0, sin(ang))
		var side0 := Vector3(-sin(ang), 0.0, cos(ang))
		var h := rng.randf_range(0.28, 0.42) if arch else rng.randf_range(0.24, 0.36)
		var lean := rng.randf_range(1.00, 1.70) if arch else rng.randf_range(0.70, 1.10)
		var w0 := rng.randf_range(0.014, 0.020) if arch else rng.randf_range(0.010, 0.014)
		var base := outv0 * rng.randf_range(0.0, 0.04)
		var twist := rng.randf_range(-0.55, 0.55)
		var jit := rng.randf_range(0.82, 1.18)
		var segs := 4
		var pts: Array = []
		var cols: Array = []
		for i in range(segs + 1):
			var t := float(i) / float(segs)
			# 先向上、再外倾，尖端略垂：t^2 外弯 + t^3 下垂
			var c := base + outv0 * (lean * h * t * t) \
					+ Vector3.UP * (h * t - 0.12 * h * t * t * t)
			var r := w0 * (1.0 - 0.92 * t)
			var tw := twist * t
			var sv := side0 * cos(tw) + outv0 * sin(tw)
			var ov := outv0 * cos(tw) - side0 * sin(tw)
			pts.append([c + sv * r, c + ov * (r * 0.85), c - sv * r])
			var col := _seam_tuft_col(t)
			col = Color(col.r * jit, col.g * jit, col.b * jit, 1.0)
			cols.append([col, col, col])
		for i in range(segs):
			for k in 3:
				var k2 := (k + 1) % 3
				var p1: Vector3 = pts[i][k]
				var p2: Vector3 = pts[i][k2]
				var p3: Vector3 = pts[i + 1][k2]
				var p4: Vector3 = pts[i + 1][k]
				_seam_tri(st, p1, p2, p3, cols[i][k], cols[i][k2], cols[i + 1][k2])
				_seam_tri(st, p1, p3, p4, cols[i][k], cols[i + 1][k2], cols[i + 1][k])
		var tip: Vector3 = (pts[segs][0] + pts[segs][1] + pts[segs][2]) / 3.0
		var ct := _seam_tuft_col(1.0)
		ct = Color(ct.r * jit, ct.g * jit, ct.b * jit, 1.0)
		for k in 3:
			var k2 := (k + 1) % 3
			_seam_tri(st, pts[segs][k], pts[segs][k2], tip,
					cols[segs][k], cols[segs][k2], ct)
	st.generate_normals()
	return st.commit()

func _ensure_seam_tuft() -> void:
	if _seam_tuft_ready:
		return
	_seam_tuft_ready = true
	_seam_tuft_mesh = _build_seam_tuft_mesh()
	# is_grass=true：跟周围草吃同一套季相色/饱和度；double_sided=true：叶片绕序不挑。
	var mat: Material = _make_wind_material(null, Color(1, 1, 1), Color(1, 1, 1),
			Vector2.ZERO, true, false, true)
	_seam_tuft_mesh.surface_set_material(0, mat)
	(mat as ShaderMaterial).set_shader_parameter("seam_dbg", 1.0 if _seam_dbg_pink else 0.0)
	print("[seam3d] tuft aabb=%s 顶点=%d" % [str(_seam_tuft_mesh.get_aabb()),
			_seam_tuft_mesh.surface_get_array_len(0)])
	_b_templates["grass/seam3d"] = [{
		"key": "grass/seam3d#0",
		"mesh": _seam_tuft_mesh,
		"local": Transform3D.IDENTITY,
	}]

## 种一株缝草（w 是世界 xz，yaw 是把叶片的「横跨方向」对齐到缝法线的实例朝向）。
func _seam_place(w: Vector2, yaw: float) -> void:
	var dp := w.distance_to(_seam_anchor)
	# K13：只种到 52 m（批量草的可见距离 55 m）。再远只生成不显示，纯浪费实例。
	if dp > 52.0:
		return
	# 近处必须连续（间隔 0.22 m 也不能随机跳点），远处才轻微稀一点。
	var mul := lerpf(1.0, 0.85, smoothstep(18.0, 52.0, dp))
	if _seam_rng.randf() > mul:
		return
	if _is_water(w.x, w.y):
		return
	var hh := ground_h(w.x, w.y)
	if hh < WATER_Y + 0.18:
		return
	if _in_spot_water(w.x, w.y, hh):
		return
	# K13：厚叶草簇插进沟底（不再用 qt_grass 卡片）。
	# 基部沉 15 cm：草从沟底钻出来，叶子向两侧铺开盖住缝口。
	_ensure_seam_tuft()
	var sc := _seam_rng.randf_range(0.90, 1.25) * _seam_scale
	var y0 := _min_ground(w.x, w.y, 0.10) - 0.15
	var icol := Color(1.0, 0.12, 0.85) if _seam_dbg_pink else Color.WHITE
	var ok := false
	if _b_batch and _b_enabled:
		ok = _spawn_batched("grass/seam3d", w.x, y0, w.y, sc, {}, icol, 1.0, yaw)
	if not ok:
		var mi := MeshInstance3D.new()
		mi.mesh = _seam_tuft_mesh
		mi.position = Vector3(w.x, y0, w.y)
		mi.rotation.y = yaw
		mi.scale = Vector3.ONE * sc
		_world_add(mi)
	if dp < 45.0:
		_seam_n_near += 1
	elif dp < 105.0:
		_seam_n_mid += 1
	else:
		_seam_n_far += 1

## 沿一条缝线种草。a/b 是旋转空间端点，nrm 是线的法线（单位向量）。
## 性能：块只在「越过当前块 bbox」时才重新查一次（缝长 6 m、块 ~3 m，一次线只有
## 两三次真查表）；每点两次查表会把这一支吃成整块生成时间的大头（实测 ~3.4 ms/格）。
func _seam_line(a: Vector2, b: Vector2, nrm: Vector2) -> void:
	var ln := a.distance_to(b)
	if ln < 0.4:
		return
	var step := _seam_step
	var rows: Array = [0.0]
	if _seam_grass == 2:
		rows = [-0.14, 0.14]      # 宽档 0.6 m：双排交错
		step = _seam_step * 1.45
	var dir := (b - a) / ln
	# 缝在世界空间的法线 → 实例 yaw：让网格局部的「横跨方向」(+X) 指向缝法线，
	# 于是每簇的倒伏叶都横跨缝口，而不是随机转。
	var wn := Vector2(nrm.x * _seam_c + nrm.y * _seam_s,
			-nrm.x * _seam_s + nrm.y * _seam_c)
	var syaw := atan2(-wn.y, wn.x)
	var cnt := maxi(1, int(floorf(ln / step)))
	var ba := {}
	var bb := {}
	for i in cnt:
		var base := a + dir * ((float(i) + 0.5) * (ln / float(cnt)))
		# 缝两侧各探 6 cm 判块（与倒角同口径：块是轴对齐矩形，缝就是最近那条边）
		var pa := base + nrm * 0.06
		var pb := base - nrm * 0.06
		if ba.is_empty() or not _seam_in_bb(ba, pa):
			ba = _seam_block_at(pa)
		if bb.is_empty() or not _seam_in_bb(bb, pb):
			bb = _seam_block_at(pb)
		if ba.is_empty() or bb.is_empty():
			continue
		if bool(ba["amb"]) or bool(bb["amb"]):
			_seam_dbg_skip += 1
			continue
		var ca := int(ba["ci"])
		var cb := int(bb["ci"])
		# 同一块的台阶/缺角：两次 6 cm 探针落在同一块里，那里没有缝。
		# （上一轮靠 ca==cb 顺带挡掉了；现在同色也要种，必须显式按块 id 挡）
		if absf(float(ba["bid"]) - float(bb["bid"])) < 1e-6:
			continue
		# 第十轮：相邻同色不再跳过——色板收敛成窄绿后「同色」是常态，块界唯一的分界
		# 就是这道缝草。只有任一侧是泥褐（族 1）时不种。
		if _seam_col(ca) == _seam_col(cb):
			_seam_dbg_same += 1
		else:
			_seam_dbg_diff += 1
		if _seam_fam(ca) == 1 or _seam_fam(cb) == 1:
			_seam_dbg_mud += 1
			continue                      # 泥-草 / 泥-泥缝一律不种（保持只有块色差）
		_seam_dbg_green += 1
		for oi in rows.size():
			var p := base + nrm * (float(rows[oi]) + _seam_rng.randf_range(-0.06, 0.06))
			if oi == 1:
				p += dir * (step * 0.5)         # 第二排错开半格
			_seam_place(Vector2(p.x * _seam_c + p.y * _seam_s,
					-p.x * _seam_s + p.y * _seam_c), syaw)

## 点是否还在这个块的包围盒里（草带逐点复查用，比查表便宜一个数量级）。
func _seam_in_bb(b: Dictionary, p: Vector2) -> bool:
	var b0: Vector2 = b["bb0"]
	var b1: Vector2 = b["bb1"]
	return p.x >= b0.x and p.x <= b1.x and p.y >= b0.y and p.y <= b1.y

## 区块级入口：把本区块负责的拼块格（按格心归属，保证每格只算一次）的缝全扫一遍。
func _build_seam_grass(rect: Rect2) -> void:
	if _seam_grass <= 0:
		return
	var t0 := Time.get_ticks_usec()
	var n0 := _seam_n_near + _seam_n_mid + _seam_n_far
	var sk0 := _seam_dbg_skip
	var md0 := _seam_dbg_mud
	var gr0 := _seam_dbg_green
	var busy := 0
	_seam_cell_cache.clear()
	_seam_c = cos(_zone_rect_rot)
	_seam_s = sin(_zone_rect_rot)
	_seam_rng.seed = hash(Vector2i(rect.position)) ^ 0x5ea3
	_seam_anchor = rect.get_center()
	var pn := get_node_or_null("Player") as Node3D
	if pn != null:
		_seam_anchor = Vector2(pn.global_position.x, pn.global_position.z)
	var cm: float = maxf(_zone_rect_cell, 2.0)
	var cc := rect.get_center()
	var cr := Vector2(cc.x * _seam_c - cc.y * _seam_s, cc.x * _seam_s + cc.y * _seam_c)
	# 世界方块旋转 14° 后，在旋转空间里是菱形，包围盒放大 |cos|+|sin| ≈ 1.24
	var grow: float = rect.size.x * 0.5 * (absf(_seam_c) + absf(_seam_s)) + cm * 0.5
	var k0 := int(floorf((cr.x - grow) / cm))
	var k1 := int(ceilf((cr.x + grow) / cm))
	var j0 := int(floorf((cr.y - grow) / cm))
	var j1 := int(ceilf((cr.y + grow) / cm))
	var slice := Time.get_ticks_usec()
	for jy in range(j0, j1 + 1):
		for jx in range(k0, k1 + 1):
			var c0 := Time.get_ticks_usec()
			var cx := (float(jx) + 0.5) * cm
			var cy := (float(jy) + 0.5) * cm
			# 格心反旋回世界，只有落在本区块的格才归本区块管 ⇒ 不重不漏
			var wx := cx * _seam_c + cy * _seam_s
			var wz := -cx * _seam_s + cy * _seam_c
			if not rect.has_point(Vector2(wx, wz)):
				continue
			var e := _seam_cell(float(jx), float(jy))
			var g: Dictionary = e["geom"]
			if g.is_empty():
				continue
			var xax := bool(g["xax"])
			var s1 := float(g["s1"])
			# 一级切：整格贯穿
			var a := Vector2.ZERO
			var b := Vector2.ZERO
			var nrm := Vector2.ZERO
			if xax:
				a = Vector2((float(jx) + s1) * cm, float(jy) * cm)
				b = Vector2((float(jx) + s1) * cm, (float(jy) + 1.0) * cm)
				nrm = Vector2(1.0, 0.0)
			else:
				a = Vector2(float(jx) * cm, (float(jy) + s1) * cm)
				b = Vector2((float(jx) + 1.0) * cm, (float(jy) + s1) * cm)
				nrm = Vector2(0.0, 1.0)
			_seam_line(a, b, nrm)
			# 二级切：每半各一条（半个格宽）
			var seen := {}
			for blk in e["blocks"]:
				var h1 := float(blk["hi1"])
				if float(blk["cut2"]) < 0.5 or seen.has(h1):
					continue
				seen[h1] = true
				var s2 := float(blk["s2"])
				var b0: Vector2 = blk["bb0"]
				var b1: Vector2 = blk["bb1"]
				if xax:
					_seam_line(Vector2(b0.x, (float(jy) + s2) * cm),
							Vector2(b1.x, (float(jy) + s2) * cm), Vector2(0.0, 1.0))
				else:
					_seam_line(Vector2((float(jx) + s2) * cm, b0.y),
							Vector2((float(jx) + s2) * cm, b1.y), Vector2(1.0, 0.0))
			# 格边界：只种右、下两条（左/上由邻格负责，避免同一条缝种两遍）
			_seam_line(Vector2((float(jx) + 1.0) * cm, float(jy) * cm),
					Vector2((float(jx) + 1.0) * cm, (float(jy) + 1.0) * cm), Vector2(1.0, 0.0))
			_seam_line(Vector2(float(jx) * cm, (float(jy) + 1.0) * cm),
					Vector2((float(jx) + 1.0) * cm, (float(jy) + 1.0) * cm), Vector2(0.0, 1.0))
			busy += Time.get_ticks_usec() - c0
			if (Time.get_ticks_usec() - slice) >= _chunk_slice_us:
				slice = Time.get_ticks_usec()
				_gc_pause()
				await get_tree().process_frame
				_gc_resume()
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	var nn := _seam_n_near + _seam_n_mid + _seam_n_far
	print("[world][seam] %s 档=%d 格=%d 本块种=%d（近%d 中%d 远%d） 绿缝段=%d 泥缝段=%d 判不清=%d 用时 墙%.1f/忙%.1fms"
			% [rect, _seam_grass, _seam_dbg_cells, nn - n0,
			_seam_n_near, _seam_n_mid, _seam_n_far,
			_seam_dbg_green - gr0, _seam_dbg_mud - md0, _seam_dbg_skip - sk0,
			ms, float(busy) / 1000.0])

## 只把「这一块自己产出的」批量实例收进区块容器。
## _flush_batches_impl 会清空 _b_batches，所以必须在 _build_chunk 里逐块 flush，
## 否则下一块会把上一块的实例一起打包（并挂到错误的容器下）。
func _flush_chunk_batches(parent: Node) -> void:
	if _b_batches.is_empty() and _shadow_pending.is_empty():
		return
	var root := Node3D.new()
	root.name = "BatchMerged"
	parent.add_child(root)
	var keys := _b_batches.keys()
	keys.sort()
	for key in keys:
		var recs: Array = _b_batches[key]
		if recs.is_empty():
			continue
		var mesh: Mesh = _b_meshes.get(key)
		if mesh == null:
			continue
		# 批量件也要让开水源：个别长条模型（倒木/枯木）原点在池外 5~6 m，
		# 树干仍会伸进水面，只靠候选点净空挡不住，这里按实例位置再筛一次。
		recs = _filter_source_recs(recs)
		if recs.is_empty():
			continue
		var has_col := false
		var has_cd := false
		for _rc in recs:
			if (_rc as Dictionary).has("col"):
				has_col = true
			if (_rc as Dictionary).has("cd"):
				has_cd = true
			if has_col and has_cd:
				break
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh
		# use_colors / use_custom_data 必须在 instance_count 之前设：之后再改不生效。
		mm.use_colors = has_col
		mm.use_custom_data = has_cd
		mm.instance_count = recs.size()
		var box := AABB()
		var box_on := false
		# 让帧下沉到实例级（2026-11-09）：一块草 ~3,700 条，整批写完要十几毫秒；
		# 这里只切分写入节奏，MultiMesh 在循环结束后才挂进树，中途让出无副作用。
		var slice := Time.get_ticks_usec()
		for i in range(recs.size()):
			var xf := _batch_transform(recs[i])
			mm.set_instance_transform(i, xf)
			if has_col:
				mm.set_instance_color(i, (recs[i] as Dictionary).get("col", Color.WHITE))
			if has_cd:
				mm.set_instance_custom_data(i, (recs[i] as Dictionary).get("cd", Color(0, 0, 0, 0)))
			if box_on:
				box = box.expand(xf.origin)
			else:
				box = AABB(xf.origin, Vector3.ZERO)
				box_on = true
			if (Time.get_ticks_usec() - slice) >= _chunk_slice_us:
				slice = Time.get_ticks_usec()
				await get_tree().process_frame
				if not is_inside_tree():
					return
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		if String(key).begins_with("grass/seam3d"):
			print("[seam3d] flush %s recs=%d" % [key, recs.size()])
		mmi.custom_aabb = box.grow(6.0)
		var is_low: bool = String(key).begins_with("grass/") or String(key).begins_with("carpet/") \
				or String(key).begins_with("card/") or String(key).begins_with("ferns/") \
				or String(key).begins_with("shrub/") or String(key).begins_with("shrubs/")
		mmi.cast_shadow = (GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if is_low
				else GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
		# T-009 V-C：植被（草/地被/蕨/灌木）的距离淡出一律删除——远近必须同一解。
		# 只保留非植被小件（枯木/采集/碎石）的淡出，它们不属于植被层。
		var fade_end := 0.0
		if String(key).begins_with("deadwood/") or String(key).begins_with("harvest/"):
			fade_end = 80.0
		elif String(key).begins_with("rocks/pebble") or String(key).begins_with("rocks/rubble") \
				or String(key).begins_with("rocks/shale") or String(key).begins_with("rocks/cobble"):
			fade_end = 95.0
		if fade_end > 0.0:
			mmi.visibility_range_end = fade_end
			mmi.visibility_range_end_margin = 8.0
			mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
		# 草 LOD：近景节点 55 m 止，同批实例再建一份远景低模（44 tri/株）接管。
		# key 是「资源键#子网格序号」（如 grass/lush#0），判类型要先剥掉 #n。
		var key_base := String(key).get_slice("#", 0)
		var far_mmi: MultiMeshInstance3D = null
		if _grass_lod_key(key_base):
			_set_grass_near_lod(mmi)
			far_mmi = _make_grass_lod_node(key_base, recs, mesh, mmi.custom_aabb,
					has_col, has_cd)
		if key_base == "grass/lod":
			# 环 2 专用的远景草：区块升级到全细节时要整批删掉，避免和近景草叠两层。
			mmi.set_meta(&"grass_far_only", true)
		root.add_child(mmi)
		if far_mmi != null:
			root.add_child(far_mmi)
		# 短草可清理（BIOME_VEG §3.2）需要"实例索引 ↔ 世界坐标"的登记表：
		# MultiMesh 里 find_children 数不到实例，也没有碰撞体，所以点不到、也没法反查。
		# 这里把每条实例的落点抄一份挂在 MMI 的 meta 上，清理时按距离找最近的几株。
		# 排除：缝草（seam3d 是地形缝合补丁，割了会露缝）、大草甸补丁（那是"高草"的装饰层）。
		var key_s := String(key)
		if key_s.begins_with("grass/") and not key_s.begins_with("grass/seam3d") \
				and not key_s.begins_with("grass/meadow_"):
			var arr := PackedVector3Array()
			arr.resize(recs.size())
			for i in range(recs.size()):
				arr[i] = (recs[i] as Dictionary)["p"]
			mmi.set_meta(&"clear_pos", arr)
			mmi.set_meta(&"clear_aabb", box.grow(6.0))
			mmi.set_meta(&"clear_hidden", {})
			_grass_mmis.append(mmi)
		# 诊断标记：K13 缝草单独一批，探针可以只隐藏普通草、保留缝草来核对覆盖。
		if String(key).begins_with("grass/seam3d"):
			mmi.set_meta("seam3d", true)
		# 接触阴影（A 项）：批量类别（灌木/蕨/枯木）在本块直接再建一张贴地阴影片
		if _shadow_key_ok(String(key)):
			_add_shadow_batch(String(key), recs, root)
	# 逐实例路径（树/石）的阴影片也挂在本区块容器下，随区块一起卸载
	var shadow_keys := _shadow_pending.keys()
	shadow_keys.sort()
	for sk in shadow_keys:
		_build_shadow_mmi(_shadow_pending[sk], root, String(sk))
	_shadow_pending.clear()
	_b_batches.clear()
	_b_meshes.clear()

## 流式调度：玩家换区块时才重算（每帧只做一次整数比较，代价可忽略）。
func _update_stream() -> void:
	# 换场景（返回首页）会让本节点脱离树，但启动期的协程可能还会续跑一次；
	# 脱离树后 Player.global_position 会报 "!is_inside_tree" 并返回单位变换。
	if not is_inside_tree():
		return
	if not _stream_on or _stream_boot:
		return
	var p := get_node_or_null("Player") as Node3D
	if p == null:
		return
	var c := _chunk_of(p.global_position)
	if c == _last_player_chunk:
		return
	_last_player_chunk = c
	# 远景环跟着区块走：洞口必须永远对准「玩家当前这一圈已加载区块」，
	# 差一格就会和近处地形重叠（Z-fighting）或漏出一道天空缝。
	_far_dirty = true
	# 近的优先：按环层排，中心区块先建，玩家脚下的地形永远第一个就位
	var want: Array[Vector2i] = []
	for ring in range(CHUNK_RADIUS + 1):
		for dz in range(-ring, ring + 1):
			for dx in range(-ring, ring + 1):
				if maxi(absi(dx), absi(dz)) != ring:
					continue
				want.append(c + Vector2i(dx, dz))
	_pending_chunks.clear()
	_detail_queue.clear()
	for cc in want:
		if not _chunks.has(cc):
			_pending_chunks.append(cc)
		elif int(_chunk_lod.get(cc, 0)) != 0 and maxi(absi(cc.x - c.x), absi(cc.y - c.y)) <= _detail_r:
			# 已建壳的区块落进全细节环：排队补细节（地形会在临时节点里建好再整体换下，
			# 不会出现「地面消失一帧」的空洞；小件/资源/水草崖壁按 _build_chunk 的顺序补齐）
			_detail_queue.append(cc)
	# 远的卸载：只入队，不在这帧直接拆。拆一块要清全局点表 + queue_free 整棵子树，
	# 一次 50 ms 级别的尖峰；交给 _stream_tick 每帧只拆一块。
	for cc in _chunks.keys():
		var d: Vector2i = cc - c
		if maxi(absi(d.x), absi(d.y)) > CHUNK_UNLOAD_RADIUS:
			if not _deferred_free.has(cc):
				_deferred_free.append(cc)
	if STREAM_LOG and not _pending_chunks.is_empty():
		print("[world][chunk] 玩家进入 %s，待建 %d 块" % [c, _pending_chunks.size()])

## 每帧最多起一块；_build_chunk 内部按 6ms 时间片让帧，所以真正的生成会跨多帧，
## 同一时刻只允许一块在流水线上（否则多块交错写 _chunk_target / rng，结果会乱）。
func _stream_tick() -> void:
	if not is_inside_tree():
		return
	if not _stream_on:
		return
	# 旧远景树组每帧只释放一组：换环瞬间不再一次 free 三组 1500 株。
	if not _far_trash.is_empty():
		var old_tree: Node = _far_trash.pop_front()
		if is_instance_valid(old_tree):
			old_tree.queue_free()
		return
	# 新远景树组分帧挂树：一组约 500 株，单帧上传量压到 1/3。
	if not _far_add.is_empty():
		var add_tree: MultiMeshInstance3D = _far_add.pop_front()
		if is_instance_valid(add_tree):
			add_child(add_tree)
			_far_trees.append(add_tree)
		return
	if _stream_busy or _far_busy:
		return
	# T-009 §8 ③：补拆上一轮因为「正在建」被跳过的区块（含其点表）。
	# 必须按「当前玩家区块」重判距离：那条推迟记录可能已经过期（玩家走回来了），
	# 直接拆会把玩家脚下的地形拆掉。
	if not _deferred_free.is_empty():
		var dc: Vector2i = _deferred_free.pop_front()
		if dc == _building_chunk:
			# 正在跨帧构建，拆了会让协程拿到已释放节点；保留到它建完再拆。
			if _chunks.has(dc):
				_deferred_free.append(dc)
			return
		if _chunks.has(dc):
			var p := get_node_or_null("Player") as Node3D
			var pc := _chunk_of(p.global_position) if p != null else _last_player_chunk
			var dd: Vector2i = dc - pc
			if maxi(absi(dd.x), absi(dd.y)) > CHUNK_UNLOAD_RADIUS:
				_free_chunk(dc)
		return
	if not _pending_chunks.is_empty():
		var c: Vector2i = _pending_chunks.pop_front()
		# _stream_busy 由 _build_chunk 自己加锁/解锁（它也要防住 --shot-preload 的预建循环）
		await _build_chunk(c)
		return
	if not _detail_queue.is_empty():
		await _upgrade_chunk_detail(_detail_queue.pop_front())
		return
	# 远景环排在近处地形/细节之后：玩家脚下的地永远优先，远景晚一两帧没人看得出来
	if _far_dirty:
		_far_dirty = false
		_far_busy = true
		await _build_far_ring(_last_player_chunk)
		_far_busy = false

## 远景环跨帧生成的中止判据：玩家换区块、近处待建/补细节排队、或场景已退出，
## 就立刻放弃这一版远景环，等近处忙完再重建。旧环仍在，不会出现空洞。
func _far_can_continue(c: Vector2i) -> bool:
	if _far_force:
		return is_inside_tree()
	return is_inside_tree() and _last_player_chunk == c \
		and _pending_chunks.is_empty() and _detail_queue.is_empty()

## 远景地形环：与近处区块共用 ground_h / _ground_color，只是格距降到 FAR_STEP。
## 洞口（±FAR_HOLE）正好等于近处已加载区块的覆盖范围；FAR_STEP 整除 FAR_HOLE，
## 所以两套网格在洞口这条线上共用同一批格点，既不重叠也不留空洞。
## 洞口再挂一圈向下 FAR_SKIRT 的裙边：近网格 1 m、远网格 30 m，两条边之间的弦高差
## 会在接缝处裂出一条细缝，裙边把这缝从下面兜住（材质 cull_disabled，正反面都画）。
func _build_far_ring(c: Vector2i) -> void:
	var t0 := Time.get_ticks_msec()
	var cx := CHUNK_ORIGIN.x + float(c.x) * CHUNK
	var cz := CHUNK_ORIGIN.y + float(c.y) * CHUNK
	var n := int(round(FAR_HALF * 2.0 / FAR_STEP)) + 1
	var i0 := int(round((FAR_HALF - FAR_HOLE) / FAR_STEP))
	var i1 := int(round((FAR_HALF + FAR_HOLE) / FAR_STEP))
	var verts := PackedVector3Array()
	var cols := PackedColorArray()
	var norms := PackedVector3Array()
	verts.resize(n * n)
	cols.resize(n * n)
	norms.resize(n * n)
	# 第一遍只算高度；外缘把起伏收束到水线上方，远景不会在雾里立成一圈墙
	# 2026-11-22：按行跨帧，单帧预算 FAR_SLICE_US；玩家换区块/近处排队时立即中止，
	# 让近处地形和补细节先走。旧环先留着，等新环完整再一次性换。
	var slice := Time.get_ticks_usec()
	for iz in range(n):
		for ix in range(n):
			var x := cx - FAR_HALF + float(ix) * FAR_STEP
			var z := cz - FAR_HALF + float(iz) * FAR_STEP
			var h := ground_h(x, z)
			var e := maxf(absf(x - cx), absf(z - cz))
			var t := 1.0 - smoothstep(FAR_HALF - FAR_TAPER, FAR_HALF, e)
			if t < 1.0:
				# 收束目标不能是常数：原来的 WATER_Y+3 会把最外 120 m 压成一张平桌板，
				# 站在高处看就是一条笔直的天际线。用 _n_ridge（~200 m 尺度）把远端
				# 收束成起伏的低山脊——既不会在雾里立成一圈墙，又有自然轮廓。
				var rr := 0.5
				if _n_ridge != null:
					rr = 0.5 + 0.5 * _n_ridge.get_noise_2d(x, z)
				var rim := WATER_Y + 3.0 + 16.0 * rr
				h = lerpf(rim, h, t)
			verts[iz * n + ix] = Vector3(x, h, z)
		if Time.get_ticks_usec() - slice >= FAR_SLICE_US:
			slice = Time.get_ticks_usec()
			await get_tree().process_frame
			if not _far_can_continue(c):
				return
	# 第二遍：中心差分求法线，坡度复用同一批高差（与 _build_chunk_terrain 同口径）
	slice = Time.get_ticks_usec()
	for iz in range(n):
		for ix in range(n):
			var i := iz * n + ix
			var hl := verts[i - 1].y if ix > 0 else verts[i + 1].y
			var hr := verts[i + 1].y if ix < n - 1 else verts[i - 1].y
			var hu := verts[i - n].y if iz > 0 else verts[i + n].y
			var hd := verts[i + n].y if iz < n - 1 else verts[i - n].y
			var dhx := hl - hr
			var dhz := hu - hd
			norms[i] = Vector3(dhx, 2.0 * FAR_STEP, dhz).normalized()
			cols[i] = _ground_color(verts[i].x, verts[i].z, verts[i].y,
				sqrt(dhx * dhx + dhz * dhz) / (2.0 * FAR_STEP))
			# 林冠压暗（2026-11-06）：远景环里没有树，只剩地被色，
			# 于是「近处 300 m 有树 = 深绿、外面没树 = 浅绿」，俯拍就是一个方形绿斑。
			# 用同一套 _grove_mask 把远景的林团压成林冠色，near/far 的明度就接上了。
			# 不做成固定绿：直接压暗原地被色，秋林/樱林也能跟着各自的色相走。
			var gv := _grove_mask(verts[i].x, verts[i].z)
			if gv > 0.50:
				# 雪线门（2026-12-06）：76~102 m 以上是雪面，林冠压暗会把雪白乘成
				# (0.55, 0.78, 0.55) 的绿色——实拍雪线山脊整片读成苔绿鳞片。
				# 与地面 shader 的 snow_line_gate 同窗口，雪线以下逐位不变。
				var sn_gate := 1.0 - smoothstep(76.0, 102.0, verts[i].y)
				if sn_gate > 0.001:
					var cc: Color = cols[i]
					cols[i] = cc.lerp(Color(cc.r * 0.55, cc.g * 0.78, cc.b * 0.55),
						smoothstep(0.50, 1.25, gv) * 0.55 * sn_gate)
		if Time.get_ticks_usec() - slice >= FAR_SLICE_US:
			slice = Time.get_ticks_usec()
			await get_tree().process_frame
			if not _far_can_continue(c):
				return
	# 远景环按四象限拆成 4 个 MeshInstance3D：俯视看方向时只有 1~2 片在视锥里，
	# 其余三片直接被剔除，GPU 顶点/片元量降到原来的 1/4~1/2。
	# 索引仍按全局顶点号生成，最后再按象限压缩顶点（见 _far_quad_arrays）。
	var quads: Array[PackedInt32Array] = []
	for q in range(4):
		quads.append(PackedInt32Array())
	slice = Time.get_ticks_usec()
	for iz in range(n - 1):
		for ix in range(n - 1):
			# 洞口内不画：那块由近处区块自己盖住，画了就是两层地面 Z-fighting
			if ix >= i0 and ix < i1 and iz >= i0 and iz < i1:
				continue
			var a := iz * n + ix
			var b := a + 1
			var d := a + n
			var e2 := d + 1
			var qidx := (1 if ix * 2 >= n else 0) + (2 if iz * 2 >= n else 0)
			quads[qidx].append_array(PackedInt32Array([a, b, d, b, e2, d]))
		if Time.get_ticks_usec() - slice >= FAR_SLICE_US:
			slice = Time.get_ticks_usec()
			await get_tree().process_frame
			if not _far_can_continue(c):
				return
	# 裙边：沿洞口一圈，把边界格点复制一份往下挂，连接成竖面
	var loop: Array[int] = []
	for ix in range(i0, i1):
		loop.append(i0 * n + ix)
	for iz in range(i0, i1):
		loop.append(iz * n + i1)
	for ix in range(i1, i0, -1):
		loop.append(i1 * n + ix)
	for iz in range(i1, i0, -1):
		loop.append(iz * n + i0)
	var base := verts.size()
	for k in loop.size():
		var vi: int = loop[k]
		verts.append(verts[vi] - Vector3(0.0, FAR_SKIRT, 0.0))
		cols.append(cols[vi])
		norms.append(Vector3.UP)
	for k in loop.size():
		var a: int = loop[k]
		var b: int = loop[(k + 1) % loop.size()]
		var sa := base + k
		var sb := base + (k + 1) % loop.size()
		# 裙边按每一小段的中点归到所在象限，四片各自负责自己那面墙。
		var va := verts[a]
		var vb := verts[b]
		var mx := (va.x + vb.x) * 0.5
		var mz := (va.z + vb.z) * 0.5
		var qidx := (1 if mx >= cx else 0) + (2 if mz >= cz else 0)
		quads[qidx].append_array(PackedInt32Array([a, b, sb, a, sb, sa]))
	if not _far_can_continue(c):
		return
	var mat := _make_ground_material()
	_apply_cold_uniforms(mat)
	var ring := Node3D.new()
	ring.name = "FarRing"
	var tri_total := 0
	for q in range(4):
		var qidx: PackedInt32Array = quads[q]
		if qidx.is_empty():
			continue
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,
				_far_quad_arrays(verts, norms, cols, qidx))
		var mi := MeshInstance3D.new()
		mi.name = "FarRing%d" % q
		mi.mesh = mesh
		mi.material_override = mat
		# 不投影：远景环在雾里，投影只会给近处地面加一层脏影子；也不需要碰撞
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		ring.add_child(mi)
		tri_total += qidx.size() / 3
	if _far_mesh != null and is_instance_valid(_far_mesh):
		# 先摘再排队释放：queue_free 要到帧末才真正生效，留在树上会和新环
		# 同时存在一帧（洞口位置不同 → 那一帧里有重叠和空洞）。
		# 旧环/旧水也走 _far_trash，每帧释放一个，避免换环帧同时 free 三组资源 40 ms。
		remove_child(_far_mesh)
		_far_trash.append(_far_mesh)
	add_child(ring)
	_far_mesh = ring
	# 新环首绘要上传顶点/索引缓冲，和远景水/树挤在同一帧会叠出 40 ms；
	# 每样东西之间让一帧，把上传摊开。
	await get_tree().process_frame
	if not _far_can_continue(c):
		return
	await _build_far_water(c)
	await get_tree().process_frame
	if not _far_can_continue(c):
		return
	await _build_far_trees(c, verts, n)
	if STREAM_LOG:
		print("[world][far] 远景环 %s 顶点 %d 三角 %d（4 片）wall=%dms（跨帧）"
			% [c, verts.size(), tri_total, Time.get_ticks_msec() - t0])

## 远景四分片：把全局顶点/法线/颜色按该片实际用到的索引压缩一份。
## 压缩是为了让每片的 AABB 只覆盖自己那四分之一——若四片都挂全环顶点，
## 包围盒一样大，视锥剔除一个都裁不掉，拆分就白做了。
func _far_quad_arrays(verts: PackedVector3Array, norms: PackedVector3Array,
		cols: PackedColorArray, idx: PackedInt32Array) -> Array:
	var used := {}
	for gi in idx:
		used[gi] = true
	var ids: Array = used.keys()
	ids.sort()
	var remap := {}
	var v := PackedVector3Array()
	var nn := PackedVector3Array()
	var cc := PackedColorArray()
	for li in ids.size():
		var gid: int = ids[li]
		remap[gid] = li
		v.append(verts[gid])
		nn.append(norms[gid])
		cc.append(cols[gid])
	var out_idx := PackedInt32Array()
	out_idx.resize(idx.size())
	for k in idx.size():
		out_idx[k] = int(remap[idx[k]])
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = nn
	arr[Mesh.ARRAY_COLOR] = cc
	arr[Mesh.ARRAY_INDEX] = out_idx
	return arr

# ---------------------------------------------------------------- 远景水面
## 近处区块水面只覆盖 ±150 m，再远河/湖/潭会整片消失，只剩 _ground_color 按
## h < WATER_Y 染出的暗色河槽——远景里就是一条「干掉的河谷」。
## 网格固定 30 m（与远景地形格距解耦），每格额外采样中心：主脉河宽只有 20~30 m，
## 只用四个角判断会让整条河漏掉。只要一个采样点在水下就铺满整格，
## 高出水面的部分由地形几何自然遮住（与 _build_water 的 skirt 同一思路）。
func _build_far_water(c: Vector2i) -> void:
	var cx := CHUNK_ORIGIN.x + float(c.x) * CHUNK
	var cz := CHUNK_ORIGIN.y + float(c.y) * CHUNK
	# 远景水面用自己的格距（30 m）：水是几十米尺度的大片，15 m 精度肉眼看不出来，
	# 但每格要采 5 个 ground_h，跟着地形格距走会多花 4 倍时间（实测 +160 ms/次重建）。
	# 30 能整除 FAR_HOLE 与 FAR_HALF，水面与洞口边界仍然严格对齐。
	var fs := 30.0
	var n := int(round(FAR_HALF * 2.0 / fs)) + 1
	var i0 := int(round((FAR_HALF - FAR_HOLE) / fs))
	var i1 := int(round((FAR_HALF + FAR_HOLE) / fs))
	var half := fs * 0.5
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	var slice := Time.get_ticks_usec()
	for iz in range(n - 1):
		for ix in range(n - 1):
			# 洞口内由近处区块自己画水，重复铺一层会 Z-fighting
			if ix >= i0 and ix < i1 and iz >= i0 and iz < i1:
				continue
			var x := cx - FAR_HALF + float(ix) * fs
			var z := cz - FAR_HALF + float(iz) * fs
			var gh00 := ground_h(x, z)
			var gh10 := ground_h(x + fs, z)
			var gh01 := ground_h(x, z + fs)
			var gh11 := ground_h(x + fs, z + fs)
			var ghc := ground_h(x + half, z + half)
			# 五个采样点里「最深」的那层水决定整格水位（同一格不会同时跨两种水面）
			var wl := WATER_Y
			var best := 0.45
			var wet := false
			var pts := [
				[x, z, gh00], [x + fs, z, gh10],
				[x, z + fs, gh01], [x + fs, z + fs, gh11],
				[x + half, z + half, ghc],
			]
			for p in pts:
				var w := water_level_at(p[0], p[1])
				var dep: float = w - float(p[2])
				if dep > best:
					best = dep
					wl = w
					wet = true
			if not wet:
				continue
			var a := verts.size()
			verts.append(Vector3(x, wl, z))
			verts.append(Vector3(x + fs, wl, z))
			verts.append(Vector3(x, wl, z + fs))
			verts.append(Vector3(x + fs, wl, z + fs))
			for k in 4:
				norms.append(Vector3.UP)
			cols.append(Color(maxf(wl - gh00, 0.0), 0.0, 0.0, 1.0))
			cols.append(Color(maxf(wl - gh10, 0.0), 0.0, 0.0, 1.0))
			cols.append(Color(maxf(wl - gh01, 0.0), 0.0, 0.0, 1.0))
			cols.append(Color(maxf(wl - gh11, 0.0), 0.0, 0.0, 1.0))
			idx.append_array(PackedInt32Array([a, a + 1, a + 2, a + 1, a + 3, a + 2]))
		if Time.get_ticks_usec() - slice >= FAR_SLICE_US:
			slice = Time.get_ticks_usec()
			await get_tree().process_frame
			if not _far_can_continue(c):
				return
	if idx.is_empty():
		return
	if not _far_can_continue(c):
		return
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	if _far_water != null and is_instance_valid(_far_water):
		remove_child(_far_water)
		_far_trash.append(_far_water)
	var mi := MeshInstance3D.new()
	mi.name = "FarWater"
	mi.mesh = mesh
	mi.material_override = _make_water_material()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	_far_water = mi

# ---------------------------------------------------------------- 远景低模树
## 远景树采样：洞口外、FAR_TREE_R 以内的世界坐标网格点，逐点摇一次骰子。
## 林相来自 520 m 林区格：该点最近锚点的优势种决定树型与树色，密度档决定疏密。
## 高度/坡度都从刚刚算好的远景格点插值，不再调 ground_h（单株省一次全局求高）。
func _build_far_trees(c: Vector2i, verts: PackedVector3Array, n: int) -> void:
	var _ft_t0 := Time.get_ticks_msec()
	# 上一轮还没挂完的新组已经过期，换环时一起清掉，避免旧色树混进新环。
	for t in _far_add:
		if is_instance_valid(t):
			_far_trash.append(t)
	_far_add.clear()
	# 先建新组，最后才摘旧树：跨帧生成期间远景仍有树，不会出现一片“秃斑”。
	var new_mmis: Array[MultiMeshInstance3D] = []
	var cx := CHUNK_ORIGIN.x + float(c.x) * CHUNK
	var cz := CHUNK_ORIGIN.y + float(c.y) * CHUNK
	# 周边林区一次取齐，摊成三条平行数组：逐树查字典 + Variant 转换比算距离还贵。
	# 逐树调 _forest_cell 更不划算——它每株要做 9 次 hash，两千株就是两万次。
	var anchors := PackedVector2Array()
	var doms: Array[String] = []
	var dens := PackedFloat32Array()
	var q0 := int(floor((cx - FAR_TREE_R) / FOREST_CELL)) - 1
	var q1 := int(floor((cx + FAR_TREE_R) / FOREST_CELL)) + 1
	var r0 := int(floor((cz - FAR_TREE_R) / FOREST_CELL)) - 1
	var r1 := int(floor((cz + FAR_TREE_R) / FOREST_CELL)) + 1
	for rr in range(r0, r1 + 1):
		for qq in range(q0, q1 + 1):
			var cc := Vector2i(qq, rr)
			anchors.append(_forest_anchor(cc))
			doms.append(String(TREE_SITES[_forest_species(cc)]["k"]))
			dens.append(_forest_density_factor(cc))
	var ncell := anchors.size()
	var groups := {}
	var i0 := int(ceil((cx - FAR_TREE_R) / FAR_TREE_STEP))
	var i1 := int(floor((cx + FAR_TREE_R) / FAR_TREE_STEP))
	var j0 := int(ceil((cz - FAR_TREE_R) / FAR_TREE_STEP))
	var j1 := int(floor((cz + FAR_TREE_R) / FAR_TREE_STEP))
	var slice := Time.get_ticks_usec()
	for j in range(j0, j1 + 1):
		for i in range(i0, i1 + 1):
			# 单行 80 个采样点，每个都要做最近锚点搜索；按 8 点让一次，
			# 防止某一行整排都落在高密度林团时变成 40~70 ms 的单帧。
			if (i - i0) % 8 == 0 and Time.get_ticks_usec() - slice >= FAR_SLICE_US:
				slice = Time.get_ticks_usec()
				await get_tree().process_frame
				if not _far_can_continue(c):
					return
			# 一个 hash 拆成「抖动 x / 抖动 z / 粗概率」三段，省掉三次 hash 调用
			var hh := hash([_region_seed, i, j, 0xFA11]) & 0x7FFFFFFF
			var jx := float(hh & 0xFFF) / 4095.0 - 0.5
			var jz := float((hh >> 12) & 0xFFF) / 4095.0 - 0.5
			var x := (float(i) + jx * 0.8) * FAR_TREE_STEP
			var z := (float(j) + jz * 0.8) * FAR_TREE_STEP
			var e := maxf(absf(x - cx), absf(z - cz))
			# 洞口内交给近处区块（那边有真树），别在近网格下面再塞一层
			if e <= FAR_HOLE + 2.0 or e > FAR_TREE_R:
				continue
			# 冷地切片内不种远景树：近处区块已经跳过树种，但远景环是另一套
			# MultiMesh，不共享 _place_chunk_cells 的冷地排除，会有一棵松树
			# 正好长在泉边。这里按冷地中心再排一次。
			if _cold_site != Vector2.ZERO and Vector2(x, z).distance_to(_cold_site) < 26.0:
				continue
			if _glass_site != Vector2.ZERO and Vector2(x, z).distance_to(_glass_site) < 40.0:
				continue
			var gv := _grove_mask(x, z)
			if gv < 0.52:
				continue
			var best := INF
			var bi := 0
			for k in ncell:
				var a := anchors[k]
				var dd := (x - a.x) * (x - a.x) + (z - a.y) * (z - a.y)
				if dd < best:
					best = dd
					bi = k
			var roll := float((hh >> 24) & 0x7F) / 127.0
			if roll > smoothstep(0.45, 1.05, gv) * clampf(dens[bi] * 0.75, 0.30, 1.0):
				continue
			var surf := _far_surface(verts, n, cx, cz, x, z)
			if is_nan(surf.x) or surf.x < WATER_Y + 0.8 or surf.y < FAR_TREE_NY:
				continue
			var h2 := hash([_region_seed, i, j, 0xFA12]) & 0x7FFFFFFF
			# 雪线以上不长远景树（2026-12-06）：远景低模锥被距离雾洗成雾色，落在雪原上
			# 读成一排「白色尖刺」而不是树。窗口与地面 shader 的 snow_line_gate 同为
			# 76~102 m，用 h2 的高位做概率淡出，雪线上不出现硬边。
			if _snow_line < 900.0 and surf.x > 76.0:
				var sroll := float((h2 >> 24) & 0x7F) / 127.0
				if sroll < smoothstep(76.0, 102.0, surf.x):
					continue
			var s := lerpf(1.00, 1.55, float(h2 & 0xFFF) / 4095.0)
			var rot := float((h2 >> 12) & 0xFFF) / 4095.0 * TAU
			var basis := Basis(Vector3.UP, rot).scaled(Vector3(s, s * 1.08, s))
			var vkey := _far_tree_variant(doms[bi])
			if not groups.has(vkey):
				groups[vkey] = []
			(groups[vkey] as Array).append(Transform3D(basis, Vector3(x, surf.x - 0.15, z)))
		if Time.get_ticks_usec() - slice >= FAR_SLICE_US:
			slice = Time.get_ticks_usec()
			await get_tree().process_frame
			if not _far_can_continue(c):
				return
	for vkey in groups:
		var items: Array = groups[vkey]
		if items.is_empty():
			continue
		var parts := String(vkey).split("|")
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _far_tree_mesh(String(parts[0]),
			FAR_TREE_TINTS.get(String(parts[1]), Color(0.31, 0.39, 0.20)))
		mm.instance_count = items.size()
		for k in items.size():
			mm.set_instance_transform(k, items[k])
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "FarTrees_" + String(vkey).replace("|", "_")
		mmi.multimesh = mm
		mmi.material_override = _far_tree_material()
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		new_mmis.append(mmi)
	if not _far_can_continue(c):
		for t in new_mmis:
			t.free()
		return
	# 新树组完整后再摘旧树，避免跨帧期间远景出现秃斑。
	# 旧组不在这里 queue_free：一次释放 3 组 1500 株会在换环帧冒出 60 ms 尖峰，
	# 改为先摘下来堆进 _far_trash，由 _stream_tick 每帧释放一组。
	for t in _far_trees:
		if is_instance_valid(t):
			remove_child(t)
			_far_trash.append(t)
	_far_trees.clear()
	# 新树组也分期挂树：3 组 1500 株同一帧进场景会在首绘时上传 40 ms。
	# 先挂第一组保住远景轮廓，其余由 _stream_tick 每帧补一组。
	for t in new_mmis:
		if _far_trees.is_empty():
			add_child(t)
			_far_trees.append(t)
		else:
			_far_add.append(t)
	if STREAM_LOG:
		var total := 0
		for t in _far_trees:
			total += t.multimesh.instance_count
		print("[world][far] 远景树 %d 株 / %d 组 wall=%dms（跨帧）"
			% [total, _far_trees.size(), Time.get_ticks_msec() - _ft_t0])

## 优势种 → 远景树型/树色键（形状|配色）。
func _far_tree_variant(k: String) -> String:
	match k:
		"conifer", "snowpine":
			return "cone|needle"
		"birch":
			return "round|pale"
		"amethyst":
			return "round|violet"
		"cherry", "blossom":
			return "round|cherry"
	return "round|broad"

## 远景格点插值：返回 Vector2(高度, 面法线 y)（格点范围内才算；越界返回 x=NAN）。
## 三角划分必须与 _build_far_ring 的索引一致（a,b,d / b,e2,d，对角线 b-d），
## 否则树会浮在半个格子上。
func _far_surface(verts: PackedVector3Array, n: int, cx: float, cz: float,
		x: float, z: float) -> Vector2:
	var fx := (x - (cx - FAR_HALF)) / FAR_STEP
	var fz := (z - (cz - FAR_HALF)) / FAR_STEP
	var ix := int(floor(fx))
	var iz := int(floor(fz))
	if ix < 0 or iz < 0 or ix >= n - 1 or iz >= n - 1:
		return Vector2(NAN, 0.0)
	var u := fx - float(ix)
	var v := fz - float(iz)
	var a := verts[iz * n + ix].y
	var b := verts[iz * n + ix + 1].y
	var d := verts[(iz + 1) * n + ix].y
	var e := verts[(iz + 1) * n + ix + 1].y
	var y: float
	var dhx: float
	var dhz: float
	if u + v <= 1.0:
		y = a + (b - a) * u + (d - a) * v
		dhx = (b - a) / FAR_STEP
		dhz = (d - a) / FAR_STEP
	else:
		y = e + (d - e) * (1.0 - u) + (b - e) * (1.0 - v)
		dhx = (e - d) / FAR_STEP
		dhz = (e - b) / FAR_STEP
	return Vector2(y, 1.0 / sqrt(1.0 + dhx * dhx + dhz * dhz))

func _far_tree_material() -> Material:
	if _far_tree_mat == null:
		# 2026-12-08 缺陷 5：远景环不再吃引擎深度雾（会被洗成白模），
		# 改用手动封顶的雾混合，保留冠色差。见 shaders/far_tree.gdshader。
		var sm := ShaderMaterial.new()
		sm.shader = preload("res://shaders/far_tree.gdshader")
		sm.set_shader_parameter("haze_max", 0.85)
		sm.set_shader_parameter("haze_end", 320.0)
		_far_tree_mat = sm
	return _far_tree_mat

## 远景树网格：形状 "cone"/"round" + 冠色，总高约 10 m，脚底 y=0。
## 顶点色是唯一着色来源（零贴图），所以每种配色烘一份网格，按 key 缓存。
func _far_tree_mesh(shape: String, tint: Color) -> ArrayMesh:
	var key := shape + "|" + tint.to_html()
	if _far_tree_cache.has(key):
		return _far_tree_cache[key]
	var v: Array = []
	var nr: Array = []
	var co: Array = []
	var bark := Color(0.22, 0.17, 0.13).srgb_to_linear()
	# 远景低模树饱和补偿（2026-11-09 第二批⑤）：impostor 出现在 150~360 m，被距离雾
	# 降饱和后上屏 S 只有 0.13~0.22，与近景树冠 0.35~0.45 断档。这里只抬 sRGB 的 S
	# （+0.12），H/V 不动——「针叶更深更青 / 桦更浅」的设计差异不受影响。
	tint = Color.from_hsv(tint.h, minf(tint.s + FAR_TREE_SAT, 1.0), tint.v, tint.a)
	tint = tint.srgb_to_linear()
	_ft_prism(v, nr, co, 0.0, 2.6, 0.28, bark)
	if shape == "cone":
		# 三层四棱锥：底宽顶尖，200 m 外读成针叶剪影
		_ft_tier(v, nr, co, 1.8, 5.6, 2.05, tint.darkened(0.18))
		_ft_tier(v, nr, co, 3.8, 7.6, 1.55, tint)
		_ft_tier(v, nr, co, 5.8, 9.6, 1.05, tint.lightened(0.10))
	else:
		# 双八棱锥冠：横宽纵矮的团，14 m 外不是「风筝」而是一坨树冠
		_ft_blob(v, nr, co, Vector3(0.0, 4.7, 0.0), Vector3(2.75, 2.95, 2.75), tint)
		_ft_blob(v, nr, co, Vector3(0.55, 6.9, -0.30), Vector3(1.95, 2.05, 1.95),
			tint.lightened(0.08))
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = PackedVector3Array(v)
	arr[Mesh.ARRAY_NORMAL] = PackedVector3Array(nr)
	arr[Mesh.ARRAY_COLOR] = PackedColorArray(co)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	_far_tree_cache[key] = mesh
	return mesh

## 单个三角：法线由绕序求，再按「远离轴心」纠正朝向（材质双面，绕序不影响剔除）。
func _ft_tri(v: Array, nr: Array, co: Array, a: Vector3, b: Vector3, cc: Vector3,
		col: Color, axis: Vector3) -> void:
	var nn := (b - a).cross(cc - a).normalized()
	var mid := (a + b + cc) / 3.0
	if nn.dot(mid - axis) < 0.0:
		nn = -nn
	v.append_array([a, b, cc])
	nr.append_array([nn, nn, nn])
	co.append_array([col, col, col])

## 方柱树干
func _ft_prism(v: Array, nr: Array, co: Array, y0: float, y1: float, r: float,
		col: Color) -> void:
	var axis := Vector3(0.0, (y0 + y1) * 0.5, 0.0)
	var p := [Vector3(-r, y0, -r), Vector3(r, y0, -r), Vector3(r, y0, r), Vector3(-r, y0, r)]
	for k in 4:
		var a: Vector3 = p[k]
		var b: Vector3 = p[(k + 1) % 4]
		var at := a + Vector3(0.0, y1 - y0, 0.0)
		var bt := b + Vector3(0.0, y1 - y0, 0.0)
		_ft_tri(v, nr, co, a, b, bt, col, axis)
		_ft_tri(v, nr, co, a, bt, at, col, axis)

## 四棱锥冠层
func _ft_tier(v: Array, nr: Array, co: Array, y0: float, y1: float, r: float,
		col: Color) -> void:
	var axis := Vector3(0.0, y0, 0.0)
	var apex := Vector3(0.0, y1, 0.0)
	var p := [Vector3(-r, y0, -r * 0.8), Vector3(r, y0, -r * 0.8),
		Vector3(r * 0.8, y0, r), Vector3(-r * 0.8, y0, r)]
	for k in 4:
		_ft_tri(v, nr, co, p[k], p[(k + 1) % 4], apex, col, axis)

## 八棱双锥冠（阔叶团）：中段最宽、上下收拢，远处看是圆的
func _ft_blob(v: Array, nr: Array, co: Array, c: Vector3, r: Vector3, col: Color) -> void:
	var up := c + Vector3(0.0, r.y, 0.0)
	var dn := c - Vector3(0.0, r.y * 0.9, 0.0)
	for k in 8:
		var a0 := TAU * float(k) / 8.0
		var a1 := TAU * float(k + 1) / 8.0
		var p0 := c + Vector3(cos(a0) * r.x, 0.0, sin(a0) * r.z)
		var p1 := c + Vector3(cos(a1) * r.x, 0.0, sin(a1) * r.z)
		_ft_tri(v, nr, co, up, p0, p1, col, c)
		_ft_tri(v, nr, co, dn, p0, p1, col, c)

# ================================================================ 散布
# 成熟度设计要点：
#  1 密度场驱动：石密度由低频噪声「林团遮罩」「岩带遮罩」调制，
#    形成林团+林间空地、岩空旷地，而非均质散点#  2 蓝噪声间距：按模型实际尺寸施加最小间距，保留自然疏密不重叠；
#  3 地形约束：坡度上限、水系回避、出生地留空、坡脚与岸边加成#  4 物理落地：按包围盒基+ 足迹最低点嵌入，坡地与结构件不再悬空
func _scatter() -> void:
	if "--dbg-scatter" in OS.get_cmdline_user_args():
		print("[dbg] scatter_in state=", rng.state, " seed=", rng.seed,
			" tree_pts=", _tree_pts.size(), " rock_pts=", _rock_pts.size())
	# 候选点循环抽到 _place_stream_cells()：rect = 整图时逐点等价（见 _region_rect
	_place_stream_cells(_region_rect)
	if "--dbg-scatter" in OS.get_cmdline_user_args():
		print("[dbg] scatter_out state=", rng.state,
			" cells=", _region_cells, " tree_pts=", _tree_pts.size(),
			" rock_pts=", _rock_pts.size(), " meadow=", _meadow_pts.size(),
			" shrub=", _shrub_pts.size())
	_scatter_tail()
	# 整图/截图路径（非流式）没有区块循环：在散布收尾后统一铺一遍可再生资源，
	# 否则这条路径上除了出生 60 m 保底之外完全没有木/燧石/纤维/黏土。
	_spawn_chunk_resources(_region_rect)

# 散布收尾：湖边棕+ 树成组。同步路_scatter() 与分帧路generate_region_async()
# 都必须按此顺序调用，否则随机数消耗顺序改变（内容就会变）
func _scatter_tail() -> void:
	_lakeside_palms()
	# 摊帧：成草甸各含上万次噪声采样与落点判定（实scatter 相位单帧 90 ms），
	# 三个子步骤之间各让出一帧即可摊开*必须_in_async 守卫**：无守卫await
	# 会让同步路径（generate_region / --selftest）在 _scatter() 中途挂起，
	# 后续两个子步骤被推到后面的帧执行，内容顺序就变了
	if _in_async:
		await get_tree().process_frame
	# 2026-11-23 用户口径：地面上不再放岩群/岩层露头，岩石统一收进 _place_cell 的矿区。
	# _build_formations()
	if _in_async:
		await get_tree().process_frame
	# _build_rock_clusters()
	if _in_async:
		await get_tree().process_frame
	_build_bank_detail()
	if _in_async:
		await get_tree().process_frame
	_build_ground_patches()
	if _in_async: await get_tree().process_frame
	_build_ground_litter()
	_build_fireflies()
	if _in_async:
		await get_tree().process_frame
	await _build_grass_dense()

# 草的高密度补丁：散布网格 2.5 m 一格，最密也~0.16 个落m²——靠那套概率永远
# 长不草地"。这里给聚落周围与林缘单独跑一1.1 m 细网格，只在斑块噪声给出# 草甸区生成，近景才有真正的草本层。种子仍rng，保证同 seed 内容一致
func _build_grass_dense() -> void:
	# ---- 草退为「特殊植物」（2026-11-02 方案 B 配套）----
	# 方向变了：地面自己靠色块承载信息，草不再是铺满的草皮，
	# 而是**成簇的点景**——只在特定的地方出现：
	#   · 裸土与草甸的交界（_patch_mask 在中间带）
	#   · 河岸（水边湿生草）
	#   · 林缘（树影边缘的杂草）
	# 其他地方一律不铺。总量从 11800 砍到 2500 上下。
	#
	# 判据用「交界度」而不是「密度」：_patch_mask(x,z,1) 是 7 m 尺度的稀疏度，
	# 0.5 附近就是两种地表的分界；离 0.5 越远越不该长草。
	var step := 2.60
	var radius := 52.0
	var gslice := Time.get_ticks_usec()
	for s0 in SETTLEMENTS:
		var c: Vector2 = s0["pos"]
		var n := int(radius / step)
		for ix in range(-n, n + 1):
			for iz in range(-n, n + 1):
				var x: float = c.x + ix * step + rng.randf_range(-1.1, 1.1)
				var z: float = c.y + iz * step + rng.randf_range(-1.1, 1.1)
				var rr := Vector2(x, z).distance_to(c)
				if rr > radius:
					continue
				if _is_water(x, z) or _slope_deg(x, z) > 34.0:
					continue
				if _glass_cut_on and Vector2(x, z).distance_to(_glass_site) < GLASS_R + 12.0:
					continue
				var hh := ground_h(x, z)
				if hh < WATER_Y + 0.18:
					continue
				# 交界度：patch_mask 越接近 0.5 越可能是两种地表的边界
				var pm: float = _patch_mask(x, z, 1)
				var fringe: float = 1.0 - clampf(absf(pm - 0.50) / 0.34, 0.0, 1.0)
				# 河岸加分
				var near_w := 0.0
				var zp: float = _river_zc(x)
				if absf(z - zp) < RIVER_HALF + 5.0:
					near_w = 1.0 - clampf((absf(z - zp) - RIVER_HALF) / 5.0, 0.0, 1.0)
				# 林缘加分：grove 在 0.85 附近是林缘带
				var gm: float = _grove_mask(x, z)
				# 地面色门禁（2026-11-21 三轮）：营地周围的密草补丁同样要按地面颜色走。
				# rng 路径保持：仍抽同样次数，只是泥/裸土上的株缩放压到 0.001。
				var wb: float = _quick_wet_base(x, z, hh, 20.0)
				var br: float = _barren_at(x, z, hh, wb)
				var gbd: String = _grass_biome(hh, br, gm, x, z)
				var gok: bool = _ground_veg_ok(x, z, hh, gm, br, gbd)
				var gscale := 1.0 if gok else 0.001
				var edge_g: float = 1.0 - clampf(absf(gm - 0.85) / 0.55, 0.0, 1.0)
				# 整图旧路径同步提到底数（S1）：流式走 _build_chunk_grass，两条路径别分叉。
				var chance: float = 0.080 + fringe * 0.180 + near_w * 0.100 + edge_g * 0.090
				if rng.randf() >= chance:
					continue
				var gkey := _grass_key(hh, _quick_wet(x, z, hh, 20.0), x, z)
				# 成簇：一丛 2~6 株，比原来稀但更有「长在角落」的感觉
				var cnt := 2 + int(rng.randf() * 4.99)
				var spread := rng.randf_range(0.30, 0.75)
				for k in range(cnt):
					var ang := rng.randf() * TAU
					var rad := sqrt(rng.randf()) * spread
					var px := x + cos(ang) * rad
					var pz := z + sin(ang) * rad
					var sc := rng.randf_range(0.85, 1.55)
					_spawn_model("grass/" + gkey, px, _min_ground(px, pz, 0.22) - 0.04, pz, sc * gscale, false, 0.0)
			if _in_async and (Time.get_ticks_usec() - gslice) >= _budget_us:
				await get_tree().process_frame
				gslice = Time.get_ticks_usec()
				_budget_frames += 1


# ---------------------------------------------------------------- 分布：斑块与成簇
# 上一版散布的问题：所有类别都落在同一2.5 m 抖动网格上，概率又都是常数，
# 于是草地均匀撒点"、碎石是"均匀撒点"、地毯也是——读起来就是一张参数化的桌布# 这一层把"哪里该有"该有几株"分开：低频斑块噪声决定区域，命中后成簇铺开
var _n_patch := FastNoiseLite.new()   # frequency 0.038；波长随调用乘子变（见 _init_patch_noise）
var _n_patch2 := FastNoiseLite.new()  # frequency 0.145；S1 用 ×0.16/×0.55/×0.30 → 43 / 12.5 / 23 m
var _n_patch3 := FastNoiseLite.new()  # ~40 m 尺度：碎石带 / 苔带
# 散布域扭曲（B 阶段）：两层不同波长，把规则格点推离原位。
# 只服务于 _place_chunk_cells / _build_chunk_grass 的候选点，不参与任何"哪里该长"的门。
var _n_warp := FastNoiseLite.new()    # ~12 m
var _n_warp2 := FastNoiseLite.new()   # ~4 m
# 顶点色斑驳专用（_dbg_mottle 诊断）：单八度，避免二次八度被 1 m 顶点欠采样。
var _n_mottle := FastNoiseLite.new()

func _init_patch_noise() -> void:
	var s := int(seed_value)
	_n_patch.seed = s + 17
	_n_patch.frequency = 0.038
	_n_patch.fractal_octaves = 2
	_n_patch2.seed = s + 29
	_n_patch2.frequency = 0.145
	# 注意 _n_patch2 被两处复用，波长口径不同：
	#   _patch_mask(x, z, 1) 直接传世界坐标 → 波长 = 1/0.145 ≈ 6.9 m（「簇内疏」那层）；
	#   S1 顶点色斑驳把坐标乘了 0.16 / 0.55 / 0.30 → 实际波长 43 / 12.5 / 23 m。
	#   旧注释在 S1 那里写「~7 m」是把这两处混了；顶点色这侧只可能是几十米级的大斑。
	_n_patch2.fractal_octaves = 2
	_n_patch3.seed = s + 41
	_n_patch3.frequency = 0.024
	_n_patch3.fractal_octaves = 3
	_n_warp.seed = s + 53
	# 波长 36 m、振幅 0.55 m ⇒ 密度调制 A·k ≈ 0.10；波长必须落在量化带(1.5~20 m)之外。
	# 旧值 0.085 / ±0.85 m（λ≈12 m ⇒ A·k≈0.45）会在 12 m 造出一圈圈密度波，
	# 实测把 rock_shore「合计」净峰从 1.24 抬到 1.54——修散布反而新造了周期，故收回。
	_n_warp.frequency = 0.028
	_n_warp.fractal_octaves = 2
	_n_warp2.seed = s + 67
	_n_warp2.frequency = 0.075
	_n_warp2.fractal_octaves = 2
	# 顶点色斑驳：frequency 0.20 ⇒ 乘子 m 对应波长 λ = 1/(0.20·m) = 5/m（米）。
	# 单八度：1 m 顶点间距下，二次八度（2.5 m）只有 2.5 个采样/周期，会锁成格纹。
	_n_mottle.seed = s + 71
	_n_mottle.frequency = 0.20
	_n_mottle.fractal_octaves = 1

# 返回 0..1 的斑块密度（0=几乎不长=最密）
func _patch_mask(x: float, z: float, which: int) -> float:
	var n: FastNoiseLite = _n_patch
	if which == 1:
		n = _n_patch2
	elif which == 2:
		n = _n_patch3
	# FastNoiseLite 返回 -1..1；抬0..1 并做一S 曲线，让过渡带更
	var v := (n.get_noise_2d(x, z) + 1.0) * 0.5
	return clampf(v * v * (3.0 - 2.0 * v), 0.0, 1.0)

# 一丛草 = 3株挤0.35.05 m 半径内，各自独立朝向与大小# 均匀撒点看不，成簇之后近景才有疏密
func _spawn_grass_cluster(x: float, z: float, gkey: String, density: float, hide: bool = false) -> void:
	# hide：泥地门禁命中时仍走完整 rng 路径，只把缩放压到 0.001（视觉不生成），树位不重掷
	var hs := 0.001 if hide else 1.0
	var n := clampi(3 + int(density * 3.99) + (1 if rng.randf() < 0.35 else 0), 2, 8)
	var spread := lerpf(0.95, 0.42, density)
	# 提速单：中心点 ground_h 只算一次，喂给 _min_ground 的 h0（逐位等价，省 1 次/丛）
	var h0 := ground_h(x, z)
	var y0 := _min_ground(x, z, 0.25, h0) - 0.04
	# 逐株贴地门禁：丛心可能长在绿色土包上，但铺开后半数株会落到 lower 泥带里；
	# 光按丛心判会留下"泥滩里的一撮孤草"（实拍已出现）。这里按**每株自己的 h** 再闸一次。
	var hs0 := 0.001 if (hide or _shore_mud_at(x, z, h0) > 0.35) else 1.0
	# S1：上限从 1.42 收到 1.00——旧值把单株草放到 0.8 m 高，干草季整片读成「玉米地」
	# 团簇闸门 v10（2026-11-18，用户：均匀分布）：团权 0 不再直接拒绝，重映射成
	# 35% 底盘——整图对照路径与流式路径同一口径，团间不再整片光地。
	var cw0 := _clump_w(x, z)
	if rng.randf() > lerpf(0.35, 1.0, cw0):
		return
	_spawn_model("grass/" + gkey, x, y0, z, rng.randf_range(0.62, 1.00) * hs * hs0, false, 0.0)
	for k in range(n - 1):
		var ang := rng.randf() * TAU
		var rad := sqrt(rng.randf()) * spread
		var px := x + cos(ang) * rad
		var pz := z + sin(ang) * rad
		# 提速单：ground_h(px,pz) 只算一次，水面判定与落点低点共用（逐位等价，省 1 次/株）
		var hg := ground_h(px, pz)
		if hg < water_level_at(px, pz) + 0.15:
			continue
		var cwp := _clump_w(px, pz)
		if rng.randf() > lerpf(0.35, 1.0, cwp):
			continue
		var py := _min_ground(px, pz, 0.25, hg) - 0.04
		var hs1 := 0.001 if (hide or _shore_mud_at(px, pz, hg) > 0.35) else 1.0
		_spawn_model("grass/" + gkey, px, py, pz, rng.randf_range(0.50, 0.90) * hs * hs1, false, 0.0)


# ---------------------------------------------------------------- 分布：聚落路# 上一版聚落的问题不是房子摆得不好，而是**地面没有被动*：房子直接落在草地上# 于是"聚落"读成"模型散落在草。真实营地最强的分布证据是踩出来的路—# 广场是一片压实土，几条小径从广场通向各家门口，路边草木退让、只留路肩# 路径用二次贝塞尔（中点带横向偏移），端点对齐真实房门，避放射星芒"的机械感
# 蛮荒世界：没有村庄，只有一个蛮族小营地，就是玩家的出生点
# 【2026-11-20 P1b 修正】出生点改成随机后，营地**必须跟着出生点走**：
# 写死 (2045,1273) 的话，随机落到 (1846,1312) 时篝火还在 200 m 外的旧点，
# 首屏一张空地、一只火都没有（截图已证）。偏移沿用旧图口径：
# 旧出生点 (2049,1274) → 旧营地 (2045,1273) = (-4,-1)。
const VILLAGE_OFF := Vector2(-4.0, -1.0)
var VILLAGE_CX := 2045.0
var VILLAGE_CZ := 1273.0
var _trails: Array = []      # 每条：{"pts": PackedVector2Array, "w": float}

func _add_trail(a: Vector2, b: Vector2, w: float, bulge: float) -> void:
	var d := b - a
	if d.length() < 0.5:
		return
	var nrm := Vector2(-d.normalized().y, d.normalized().x)
	var m := a.lerp(b, 0.5) + nrm * bulge
	var seg := maxi(6, int(d.length() / 0.7))
	var pts := PackedVector2Array()
	for i in range(seg + 1):
		var t := float(i) / float(seg)
		var it := 1.0 - t
		pts.append(a * (it * it) + m * (2.0 * it * t) + b * (t * t))
	_trails.append({"pts": pts, "w": w})

var _trail_seg := PackedVector4Array()
var _trail_w := PackedFloat32Array()
var _trail_n_seg := 0

## 沿 POI / 水源 / 矿区生成兽径（2026-12-02）。
## 旧实现是空的（wild2「没有人就没有路」），但兽径不是人修的：水边、矿口、
## 营地之间本来就会被踩出低阻力土带。这里用 AStarGrid2D 在 5 m 网格上按
## 坡度加权找最低阻力线，再交给地面 shader 用世界空间折线画出来（不用贴图）。
func _init_trails() -> void:
	_trails.clear()
	_trail_seg.clear()
	_trail_w.clear()
	_trail_n_seg = 0
	# 验收 stage<5：不生成兽径，也不让 _trail_dist 压草。
	if _terrain_stage < 5:
		_rebuild_trail_uniforms()
		return
	var camp := Vector2(SPAWN_XZ.x, SPAWN_XZ.y)
	var targets: Array = []
	for s in _terrain_spots:
		var k := String(s.get("kind", ""))
		if k == "pond" or k == "oasis" or k == "well":
			targets.append(s["p"])
	for z in _water_source_zones:
		targets.append(z[0])
	for mz in _mine_zones:
		targets.append(mz["p"])
	# 草原切片：营地到石环踩出一条低阻力土带。玩家「去哪」不靠猜方向。
	if _plains_slice_on:
		targets.append(_plains_site)
	# 只连 480 m 内最近的几条：太远的兽径在雾里也看不见，只会拖慢启动。
	var near: Array = []
	for t in targets:
		var dd := camp.distance_to(t)
		if dd > 22.0 and dd < 480.0:
			near.append({"p": t, "d": dd})
	near.sort_custom(func(a, b): return float(a["d"]) < float(b["d"]))
	var chosen: Array = near.slice(0, mini(4, near.size()))
	# 石环的兽径是切片引导的一部分：就算 4 条水/矿兽径都比它近，也补进来。
	if _plains_slice_on:
		var has_slice := false
		for e in chosen:
			if Vector2(e["p"]).distance_to(_plains_site) < 1.0:
				has_slice = true
				break
		if not has_slice:
			chosen.append({"p": _plains_site, "d": camp.distance_to(_plains_site)})
	for e in chosen:
		var t: Vector2 = e["p"]
		var pts := _low_cost_path(camp, t)
		if pts.size() < 3:
			continue
		var hh := int(hash([seed_value, int(t.x), int(t.y)]))
		var w := 1.2 + 1.3 * float(hh & 0xffff) / 65535.0
		_trails.append({"pts": pts, "w": clampf(w, 1.2, 2.5)})
	_rebuild_trail_uniforms()


## A* 低阻力线：坡度加权，水面/陡崖不可走。返回世界坐标折线（含终点）。
func _low_cost_path(a: Vector2, b: Vector2) -> PackedVector2Array:
	var cell := 5.0
	var pad := 70.0
	var minx := floorf(minf(a.x, b.x) - pad)
	var maxx := ceilf(maxf(a.x, b.x) + pad)
	var minz := floorf(minf(a.y, b.y) - pad)
	var maxz := ceilf(maxf(a.y, b.y) + pad)
	var px := int(floorf(minx / cell))
	var pz := int(floorf(minz / cell))
	var gw := maxi(int(ceilf((maxx - minx) / cell)) + 2, 4)
	var gh := maxi(int(ceilf((maxz - minz) / cell)) + 2, 4)
	var ast := AStarGrid2D.new()
	ast.region = Rect2i(0, 0, gw, gh)
	ast.cell_size = Vector2(cell, cell)
	ast.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ALWAYS
	ast.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	ast.update()
	for j in range(gh):
		for i in range(gw):
			var wx := (float(px) + float(i) + 0.5) * cell
			var wz := (float(pz) + float(j) + 0.5) * cell
			var hh := ground_h(wx, wz)
			var sl := _slope_deg(wx, wz)
			var id := Vector2i(i, j)
			if _is_water(wx, wz) or hh < WATER_Y + 0.5 or sl > 52.0:
				ast.set_point_solid(id, true)
			else:
				ast.set_point_weight_scale(id, 1.0 + sl * 0.30)
	var s := _nearest_open_cell(ast, Vector2i(int(floorf(a.x / cell)) - px,
			int(floorf(a.y / cell)) - pz), gw, gh)
	var e := _nearest_open_cell(ast, Vector2i(int(floorf(b.x / cell)) - px,
			int(floorf(b.y / cell)) - pz), gw, gh)
	if s.x < 0 or e.x < 0:
		return PackedVector2Array()
	var ids := ast.get_id_path(s, e)
	var out := PackedVector2Array()
	for q in ids:
		out.append(Vector2((float(px) + float(q.x) + 0.5) * cell,
				(float(pz) + float(q.y) + 0.5) * cell))
	# 终点补到真实水源/矿口：A* 只走到最后一个可走格。
	if out.size() > 0:
		out.append(b)
	return out


func _nearest_open_cell(ast: AStarGrid2D, c: Vector2i, gw: int, gh: int) -> Vector2i:
	if c.x >= 0 and c.y >= 0 and c.x < gw and c.y < gh and not ast.is_point_solid(c):
		return c
	for r in range(1, 12):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var q := c + Vector2i(dx, dy)
				if q.x < 0 or q.y < 0 or q.x >= gw or q.y >= gh:
					continue
				if not ast.is_point_solid(q):
					return q
	return Vector2i(-1, -1)


## 把折线压到 ≤64 段（shader 里逐像素循环的预算），再推给地面材质。
func _rebuild_trail_uniforms() -> void:
	_trail_seg.clear()
	_trail_w.clear()
	var total := 0
	for tr in _trails:
		total += maxi(0, (tr["pts"] as PackedVector2Array).size() - 1)
	var stride := maxi(1, int(ceil(float(total) / 60.0)))
	for tr in _trails:
		var pts: PackedVector2Array = tr["pts"]
		var w: float = float(tr["w"])
		var i := 0
		while i < pts.size() - 1 and _trail_seg.size() < 64:
			var j := mini(i + stride, pts.size() - 1)
			_trail_seg.append(Vector4(pts[i].x, pts[i].y, pts[j].x, pts[j].y))
			_trail_w.append(w)
			i = j
	_trail_n_seg = _trail_seg.size()
	# Godot 的数组 uniform 要求长度与声明一致：补零到 64，循环里用 trail_n 截断。
	while _trail_seg.size() < 64:
		_trail_seg.append(Vector4.ZERO)
		_trail_w.append(0.0)
	_apply_trail_uniforms(_ground_mat)


func _apply_trail_uniforms(mat: ShaderMaterial) -> void:
	if mat == null:
		return
	mat.set_shader_parameter("trail_seg", _trail_seg)
	mat.set_shader_parameter("trail_w", _trail_w)
	mat.set_shader_parameter("trail_n", _trail_n_seg)

# 到最近路径中心线的距离（米）。散布阶段每个候选格要问 2次，折线逐段算太# （实测把 gen_ms 1.0 s 抬到 2.8 s），所以预先栅格化1 m 的距离场，查O(1)
const TRAIL_GRID := 2.0          # 栅格边长（米）：2 m 足够喂「离路 1.05 m」的散布门
const TRAIL_HALF := 520.0        # 覆盖半径：兽径从出生点连到 480 m 内的水源/矿区
const TRAIL_FAR := 9.0           # 超过这个距离一律视无关（压制阈值最 1.45）
var _trail_grid := PackedFloat32Array()
var _trail_n := 0

func _rasterize_trails() -> void:
	_trail_n = int(TRAIL_HALF * 2.0 / TRAIL_GRID) + 1
	_trail_grid.resize(_trail_n * _trail_n)
	_trail_grid.fill(TRAIL_FAR)
	for tr in _trails:
		var pts: PackedVector2Array = tr["pts"]
		for i in range(pts.size() - 1):
			var a := pts[i]
			var ab := pts[i + 1] - a
			var steps := maxi(int(ab.length() / 0.45), 1)
			for k in range(steps + 1):
				var c := a + ab * (float(k) / float(steps))
				# 世界坐标 → 以出生点为原点的 520 m 栅格
				var gi := int((c.x - SPAWN_XZ.x + TRAIL_HALF) / TRAIL_GRID)
				var gj := int((c.y - SPAWN_XZ.y + TRAIL_HALF) / TRAIL_GRID)
				for dj in range(-2, 3):
					for di in range(-2, 3):
						var ii := gi + di
						var jj := gj + dj
						if ii < 0 or jj < 0 or ii >= _trail_n or jj >= _trail_n:
							continue
						var dx := (float(ii) + 0.5) * TRAIL_GRID - TRAIL_HALF \
								+ SPAWN_XZ.x - c.x
						var dz := (float(jj) + 0.5) * TRAIL_GRID - TRAIL_HALF \
								+ SPAWN_XZ.y - c.y
						var d := sqrt(dx * dx + dz * dz)
						var o := jj * _trail_n + ii
						if d < _trail_grid[o]:
							_trail_grid[o] = d

func _trail_dist(x: float, z: float) -> float:
	if _trail_grid.is_empty():
		return TRAIL_FAR
	var ii := int((x - SPAWN_XZ.x + TRAIL_HALF) / TRAIL_GRID)
	var jj := int((z - SPAWN_XZ.y + TRAIL_HALF) / TRAIL_GRID)
	if ii < 0 or jj < 0 or ii >= _trail_n or jj >= _trail_n:
		return TRAIL_FAR
	return _trail_grid[jj * _trail_n + ii]

# 广场：压实土场地，里面不长草
func _in_plaza(x: float, z: float) -> bool:
	# wild2：没有广场了。
	return false

# 踩实的土+ 广场：三角带 + 圆盘，顶点色做车辙与斑驳
func _build_trails() -> void:
	var verts := PackedVector3Array()
	var cols := PackedColorArray()
	var idxs := PackedInt32Array()
	var base := Color(0.285, 0.232, 0.170)   # 压实的土（去饱和，别做成橙色胶带
	var dark := Color(0.205, 0.168, 0.122)
	var verge := Color(0.335, 0.352, 0.215)   # 路肩：土往草过渡的脏绿
	for tr in _trails:
		var pts: PackedVector2Array = tr["pts"]
		var w: float = float(tr["w"]) * 0.5
		var start := verts.size()
		for i in range(pts.size()):
			var t := float(i) / float(maxi(pts.size() - 1, 1))
			var p := pts[i]
			var nxt := pts[mini(i + 1, pts.size() - 1)]
			var prv := pts[maxi(i - 1, 0)]
			var dir := (nxt - prv)
			if dir.length() < 1e-5:
				dir = Vector2(0.0, 1.0)
			dir = dir.normalized()
			var nr := Vector2(-dir.y, dir.x)
			# 越靠门口越窄；边缘不齐（±10%
			var ww := w * lerpf(1.0, 0.72, t) * (0.95 + 0.10 * float((i * 7) % 5) / 4.0)
			# 4 列：外缘L / 内缘L / 内缘R / 外缘R；外缘一圈混到路肩色，去贴上去的胶带"
			var lat := [-1.06, -0.74, 0.74, 1.06]
			for k in range(4):
				var q := p + nr * (ww * float(lat[k]))
				var y := _min_ground(q.x, q.y, 0.5) + 0.025 - (0.012 if k == 0 or k == 3 else 0.0)
				verts.append(Vector3(q.x, y, q.y))
				var c := base
				if k == 0 or k == 3:
					c = base.lerp(verge, 0.62)
				elif k == 1 or k == 2:
					c = dark.lerp(base, 0.45)
				c = c * (0.92 + 0.08 * float((i * 37 + int(q.x * 13.0)) % 7) / 6.0)
				c.a = 1.0
				cols.append(c)
		for i in range(pts.size() - 1):
			for k in range(3):
				var o := start + i * 4 + k
				idxs.append_array([o, o + 4, o + 5, o, o + 5, o + 1])
	# 广场圆盘
	var pc := Vector2(VILLAGE_CX, VILLAGE_CZ)
	var seg := 40
	var c0 := verts.size()
	verts.append(Vector3(pc.x, _min_ground(pc.x, pc.y, 0.6) + 0.03, pc.y))
	cols.append(dark)
	for i in range(seg + 1):
		var a2 := TAU * float(i) / float(seg)
		var q2 := pc + Vector2(cos(a2), sin(a2)) * 4.2
		verts.append(Vector3(q2.x, _min_ground(q2.x, q2.y, 0.6) + 0.03, q2.y))
		cols.append(base * (0.92 + 0.08 * float(i % 5) / 4.0))
	for i in range(seg):
		idxs.append_array([c0, c0 + 1 + i, c0 + 2 + i])
	var nrm_arr := PackedVector3Array()
	nrm_arr.resize(verts.size())
	for i in range(nrm_arr.size()):
		nrm_arr[i] = Vector3.UP
	var arr := []
	var m := ArrayMesh.new()
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = nrm_arr
	arr[Mesh.ARRAY_COLOR] = cols
	arr[Mesh.ARRAY_INDEX] = idxs
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = false       # 路面色是 _build_trails 里按线性写	mat.roughness = 1.0
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.name = "Trails"
	mi.mesh = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)

func _place_cell(x: float, z: float, r: float) -> void:
	_diag_place += 1
	var in_sett := _in_settlement(x, z)
	var h := ground_h(x, z)
	# P0 水源净空：所有走 _place_cell 的全局散布（草/树/倒木/拾取物）都不许落进池心。
	if _near_water_source(x, z, 1.2):
		return
	# T-023 步5：f4 雪原块上的植被取舍——雪面上不铺草/灌/蕨/枯木，树只留雪松。
	var on_snow := _on_snow(x, z)
	# _in_poi 每次要扫 9 个遗迹净空区 + 文明晶格；树/岩/水岸/采集物四个分支各问一遍，
	# 同一格重复调用 4~5 次。这里按两种口径各取一次，后面复用。
	var poi0 := _in_poi(x, z)
	var poi05 := poi0
	# LOD1 不跑采集物分支，0.5 m 净空判定没有消费者；只有 LOD0 在进采集物分支前补一次。
	if _cell_lod != 1:
		poi05 = poi05 or _in_poi(x, z, 0.5)
	# 景点（可能为空）：一次取出，水面屏蔽 / 台面不长树 / 石林石柱三处共用。
	# 景点局部水面（潭/湖）里不长东西：_is_water 只认全局 WATER_Y，拦不住它们。
	var spot := _spot_at(x, z)
	var spot_t := -1
	var spot_d := 9.0
	if not spot.is_empty():
		spot_t = int(spot["t"])
		spot_d = Vector2(x, z).distance_to(spot["p"]) / float(spot["r"])
		if float(spot["y"]) >= WATER_Y + 1.0 and h < float(spot["y"]) + 0.15:
			return
	var slope := _slope_deg(x, z)
	# 植被唯一输入：地形属性（2026-11-06 起不再有命名生态）
	var site := _site(x, z, h, slope)
	var wet := site.x
	var soil := site.y
	var rock := site.z
	var dens := _tree_density_from(wet, soil, slope, h,
		_forest_density_factor(_forest_cell(x, z)), smoothstep(72.0, 88.0, h))
	var grove := _grove_mask(x, z)
	var rocky := _rock_mask(x, z)
	var mine_ms := _mine_strength(x, z)
	# 矿区内部把裸岩度垫高，并清掉大部分树；矿区之间保持原来的林/草，不再有散石。
	if mine_ms > 0.0:
		rocky = maxf(rocky, 0.52 + 0.30 * mine_ms)
		dens *= 1.0 - 0.90 * mine_ms
	# 大地貌约束（2026-11-06）：沙漠里不长树/草/林下物，高山上限之外同样不长大树。
	# barren 与海平面的海拔判断是两回事——沙原只有 2.7 m 高，得单独判。
	var _mk := _macro_masks(x, z)
	var barren := smoothstep(0.16, 0.62, _mk.z)
	# 山林（2026-11-06）：原来 h>30 一刀切成「高山不长树」，整条山脊上半截一棵树没有，
	# 山看着像采石场而不是山。现在按海拔 + 坡度连续衰减：
	#   30~62 m 山坡是山林；62~76 m 是林线，越往上越稀；76 m 以上留裸岩（山顶该是石头）。
	#   坡度 26°~38° 之间同步变稀，38° 以上（陡壁、崖口）仍然光着。
	var mtn := smoothstep(0.28, 0.72, _mtn_amt(x, z, _mk))
	# 山地比例（2026-11-06）：山系强度与「抬升高度」取大值。主脉在 _mtn_amt 里
	# 让位过 85%，光看 mtn 判断不出「脚下是主脉坡面」，高度反而是更稳的线索。
	var mfrac := maxf(mtn, clampf((h - 6.0) / 48.0, 0.0, 1.0))
	# T-023 步5（§1.6）：林线 62–76 → 84–100 m（山体峰值 136 m，山腰多出 60 m）。
	var timber := (1.0 - smoothstep(84.0, 100.0, h)) * (1.0 - smoothstep(26.0, 38.0, slope))
	var mfor := mtn * timber
	if _cell_lod != 2 and r > 10.0 and slope < lerpf(38.0, 48.0, smoothstep(72.0, 88.0, h)) \
			and h > WATER_Y + 0.4 and h <= 100.0 and not poi0 and not in_sett \
			and barren < 0.15 and not (spot_t == 0 and spot_d < 0.66) \
			and mine_ms <= 0.04:
		var clear := smoothstep(10.0, 22.0, r)
		_veg_max_den = maxf(_veg_max_den, dens)
		# 密度完全由地形给（_tree_density_from），不再查 TREE_CHANCE。
		# 树种由「适生池 TREE_SITES + 群落白名单 TREE_BIOME + 150 m 林分噪声」三层决定。
		if rng.randf() < dens * clear:
			# 落树前判一次群落（每株候选才判，不是逐格）；旱原/雪线的白名单会直接挡掉。
			var tb := _biome_classify_hs(x, z, h, slope)
			var key := _pick_tree_biome(x, z, h, wet, slope, tb)
			if key != "":
				var gcore := clampf(grove / 1.76, 0.0, 1.0)
				var s := _tree_scale(maxf(grove, mfor * 1.30)) * lerpf(0.86, 1.06, gcore)
				# 剪影分化（2026-11-18 美观指导 2）：按树种乘缩放/宽高比，
				# 桦/针叶拉高细、阔叶压低宽；间距 md 与碰撞 col_r 仍以 s 为基准。
				var shape: Dictionary = TREE_SHAPE.get(key, {})
				if not shape.is_empty():
					s *= float(shape.get("mul", 1.0))
				# 地标树：0.15% 把单株放大 1.3~1.6 倍（碰撞半径随 s 走，不改逻辑）
				if (key == "oak" or key == "glowmoon" or key == "conifer" or key == "snowpine") \
						and rng.randf() < 0.0015:
					s *= rng.randf_range(1.30, 1.60)
				var col_r := 0.35 * s
				# 间距随尺寸放大：大树不能再按小树间距密排，否则冠层互相插。
				# 旧式 (0.6 + s*0.5) 只把 s 折半计入，s=2.2 时实际间距仍只有 4.6 m，
				# 而冠幅已到 12 m；改为线性 0.72*s（2026-11-07 S1：0.8→0.72 让冠层接起来，
				# 同时放大基数让疏林区不至于「一坨稠一坨空」），大树不再吃 cram 的密林加成。
				var md: float = float(TREE_SPACING.get(key, 2.8)) * 0.72 * s
				# T-023 步5（§1.6）：树线以上不得有直立树。88 m 起（雪线 92 的下缘）
				# 与 f4 雪块上只认 snowpine；snowpine 自身硬限 86–100 m。
				# 其余树种适生区到不了这里，唯一能漏上来的是 _rare_tree 的全表乱抽，这里兜底。
				var tree_gate: bool = (key == "snowpine" and h >= 86.0) \
						or (key != "snowpine" and h <= 88.0 and not on_snow)
				if tree_gate \
						and _can_place(x, z, md, _tree_pts) and _can_place_rock(x, z, 1.7 + col_r) \
						and _can_place(x, z, 1.0, _fungus_pts) \
						and _can_place(x, z, 1.40, _item_pts):
					var tier := "s"
					if s > 1.70:
						tier = "l"
					elif s > 1.20:
						tier = "m"
					_tree_tiers[tier] = int(_tree_tiers.get(tier, 0)) + 1
					_spawn_model("trees/" + key, x,
						_tree_y(x, z, 0.35 + s * 0.30), z, s, true, col_r, {"biome": tb}, true,
						Color(0, 0, 0, 0), float(shape.get("xz", 1.0)))
					_veg_trees += 1
					_tree_by_biome[tb + "|" + key] = int(_tree_by_biome.get(tb + "|" + key, 0)) + 1
	# 水岸林带：沿水线 1.5-7 m 补一层（内陆概率不够让它出现），
	# 这是「水边有树」这条规律唯一不靠随机撞出来的地方
	if _cell_lod != 2 and r > 8.0 and slope < 22.0 and not in_sett and not poi0 \
			and barren < 0.15 and mine_ms <= 0.04:
		# 7 m 内要有水，地表不可能高出本地水位 3.4 m 以上（坡限 22° ⇒ 最大抬升 2.8 m）。
		# 先用高度把绝大多数内陆格拒掉，省下 _near_water 的 56 次 _is_water。
		var wl_local := WATER_Y
		if not spot.is_empty() and float(spot["y"]) > WATER_Y + 1.0:
			wl_local = float(spot["y"])
		if h <= wl_local + 3.4 and _near_water(x, z, 1.5, 7.0) and rng.randf() < 0.16:
			# 水岸林带一律按「湖畔」白名单抽（柳/月光树/棕榈/桦/针叶），
			# 不再让内陆橡树/青翠顺着随机流长到水线上。
			var wkey := _pick_tree_biome(x, z, h, wet, slope, "lake")
			if wkey != "":
				var ws := _tree_scale(grove) * 0.92
				# 水岸树同样吃剪影分化（美观指导 2），与主林同一棵树同一形状。
				var wshape: Dictionary = TREE_SHAPE.get(wkey, {})
				if not wshape.is_empty():
					ws *= float(wshape.get("mul", 1.0))
				var wcr := 0.35 * ws
				var wmd: float = float(TREE_SPACING.get(wkey, 2.8)) * 0.72 * ws
				if _can_place(x, z, wmd, _tree_pts) and _can_place_rock(x, z, 1.7 + wcr) \
						and _can_place(x, z, 1.0, _fungus_pts) \
						and _can_place(x, z, 1.40, _item_pts):
					_spawn_model("trees/" + wkey, x, _tree_y(x, z, 0.35 + ws * 0.30), z, ws,
						true, wcr, {"biome": "lake"}, true, Color(0, 0, 0, 0), float(wshape.get("xz", 1.0)))
					_veg_trees += 1
					_tree_by_biome["lake|" + wkey] = int(_tree_by_biome.get("lake|" + wkey, 0)) + 1
	# 石：岩带聚簇 + 坡脚/岸边加成，尺寸分
	# 交叉检查：离既有树碰撞半径+1.3m，避免石头穿
	if _cell_lod != 2 and r > 7.0 and mine_ms > 0.02 \
			and slope < lerpf(34.0, 42.0, mfrac) and not poi0 and not in_sett:
		var boost := 1.0
		if slope > 12.0:
			boost += 0.9
		if h < 0.9:
			boost += 0.5
		# 山腰加成：高处的石头本来就该比林下多——坡面是裸岩风化出来的，
		# 不是草地里捡的。只在 24 m 以上生效，避免低地林下变成乱石堆。
		if h > 24.0:
			boost += 0.55 * smoothstep(24.0, 52.0, h)
		# 只在矿区掷骰；矿区核心更密，边缘 54 m 处自然归零。
		if rng.randf() < (0.012 + 0.090 * rock) * (0.40 + 1.80 * mine_ms) \
				* boost * (1.0 - barren * 0.85):
			# 岩型：矿区优先用专用石型（竖高/平顶/低楔/板岩/碎石坡），
			# 矿区外仍按海拔与坡度走原来的高低地权重，避免整片山林换脸。
			var hb := maxf(smoothstep(24.0, 48.0, h), smoothstep(0.25, 0.55, rock))
			var rk: String
			if mine_ms > 0.25:
				rk = _weighted_pick(MINE_ROCK_TYPES)
			elif rng.randf() < hb:
				rk = _weighted_pick(ROCKS_HIGH)
			else:
				rk = _weighted_pick(ROCKS_LOW)
			# 苔石门禁（2026-11-21 三轮）：泥地/开阔湿泥上的“苔石”改卵石。
			# 只换外观资源：占位半径/碰撞仍按抽中的原岩型算，验收与掷骰序列不变。
			var rk_vis := rk
			if rk == "mossy" and not _ground_moss_ok(x, z, h, _grove_mask(x, z)):
				rk_vis = "cobble"
			var s := 0.0
			if mine_ms > 0.25:
				s = rng.randf_range(0.62, 1.34) * (1.0 + 0.28 * mine_ms)
			else:
				s = rng.randf_range(0.8, 1.25)
			var cr: float = float(ROCK_RADIUS.get(rk, 0.8)) * s
			if _oasis_at(x, z, 2.6).is_empty() and _can_place_rock(x, z, cr * 1.5) \
					and _can_place(x, z, cr + 1.3, _tree_pts) \
					and _can_place(x, z, cr + 2.0, _shrub_pts) \
					and _can_place(x, z, cr + 0.9, _item_pts) \
					and _can_place(x, z, cr + 0.8, _fungus_pts):
				# 残雪/板岩/碎石坡是纯装饰层：不给碰撞（低矮件统一走 rubble 的处理），
				# 否则 2.8 m 宽的雪片会挡路、板岩的方碰撞盒比视觉宽一倍。
				var solid: bool = rk != "snow_patch" and rk != "cliff_slab" \
						and rk != "scree_pile"
				_spawn_model(_rock_res(rk_vis), x, _rock_y(rk_vis, x, z, s), z, s, solid, cr)
	# 石林台地（景点 0）2026-11-23 起不再立石柱：岩石只允许出现在矿区。
	# （台地仍保留平顶地形，只是不再摆 pillar。）
	# 草：斑块（哪里长）成簇（长几株），不再是均匀撒点
	if _cell_lod != 1 and r > 6.0 and slope < 32.0 and mine_ms <= 0.04:
		# 3 次子采样：候选格 2.5 m，每格若只掷一次骰子，草势必然2.5 m 的格子节
		# （这正是「分布规律没改」的观感来源）。三次独立抖判定后，落点不再在格心，
		# 上限也从 0.16 提到 0.48 m²
		for sub in range(3):
			var gx := x + rng.randf_range(-1.24, 1.24)
			var gz := z + rng.randf_range(-1.24, 1.24)
			# 路面与广场不长草，路肩只留一档稀
			var td := _trail_dist(gx, gz)
			if td < 0.72 or _in_plaza(gx, gz):
				continue
			var gp := _patch_mask(gx, gz, 0)
			# 草：喜光（脊线 expo 高）、喜湿（0.3~0.9）、怕陡；裸岩/沙地几乎不长。
			var wet_g := smoothstep(0.05, 0.30, wet) * (1.0 - smoothstep(0.90, 1.0, wet))
			# 地貌分层（S1，2026-11-07）：草甸密、林下中、岩地稀。
			# 旧公式只有 soil/wet/barren 三项，密林与裸岩吃同一档密度，近景读作
			# 「一整块光绿曲面」；这里显式按裸岩度往下压、按林密度降到 58%。
			var grass_land: float = (1.0 - clampf(rock * 1.15, 0.0, 0.85)) \
					* lerpf(1.0, 0.58, clampf(dens / 0.30, 0.0, 1.0))
			# 近景草簇也吃群落密度/草型（与 _build_chunk_grass 同一套表），
			# 否则雪线/旱原的远景已经光了，玩家走到跟前又被这层草簇填满。
			var gb2 := _grass_biome(h, barren, grove, gx, gz)
			var gmul2: float = COVER_RULES.grass_gain(gb2)
			var gd := 0.42 * (0.35 + 0.65 * soil) * wet_g * (0.35 + 0.65 * site.w) \
					* (1.0 - smoothstep(20.0, 34.0, slope)) \
					* (0.10 + gp * gp * gp * 3.30) * (0.92 if in_sett else 1.0) \
					* grass_land * (1.0 - barren * 0.92) * gmul2
			# 地面色门禁：泥地草簇走同一条 rng 路径但缩到 0.001（视觉不生成），树位不重掷
			var ghide := not _ground_veg_ok(gx, gz, h, grove, barren, gb2)
			if not on_snow and rng.randf() < gd * 0.85 * (0.55 if td < 1.45 else 1.0):
				if not _is_water(gx, gz):
					_spawn_grass_cluster(gx, gz, _grass_key_biome(gb2, h, wet, gx, gz), gp, ghide)
	# 采集物：林团林下更多
	# 坡度上限随山地比例放宽（2026-11-06）：原来 20° 一刀切，而主脉缓坡有近一半
	# 落在 20~26°，结果是「山腰什么都没有」——爬山只剩走路。高处再按海拔降低密度，
	# 让浆果/菌带停在林线以下，山顶保持荒。
	if _cell_lod != 1 and r > 7.0 and slope <= lerpf(20.0, 27.0, mfrac) and not in_sett \
			and h >= water_level_at(x, z) + 0.15 and _trail_dist(x, z) >= 1.05 and not _in_plaza(x, z) \
			and not on_snow and not poi05 and barren < 0.35 and mine_ms <= 0.04:
		var hv := _harvest_roll(wet, h, grove)
		var hv_hide := false
		if hv != "":
			# —— 全局采集物的群落门禁（2026-11-21）——
			# 这条散布是全图统一掷骰，原本只按湿度/海拔压概率，不看群落：
			# 结果草原会冒出红白蘑菇、雪线/旱原也可能长浆果。用户口径是
			# 「不要在不合适的群落用不正确的植被」，所以在这里按 biome 再筛一道。
			# 蘑菇只留林下与湿地（阴湿处），浆果只留草原/密林/高山/湖畔。
			var hb := _biome_classify_hs(x, z, h, slope)
			# 地面色门禁：全局采集物同样不能落在土黄/泥褐上（实拍里那撮孤草就是它）。
			# 只缩放不跳过，保留后面所有的 rng 掷骰。
			hv_hide = not _ground_veg_ok(x, z, h, grove, barren, hb)
			if hv.begins_with("shroom"):
				if hb != "forest" and hb != "lake":
					hv = ""
				elif hb == "forest" and _tree_count_near(x, z, 6.0) <= 0:
					hv = ""
			elif hv.begins_with("berry"):
				if hb == "desert" or hb == "snow":
					hv = ""
		if hv != "" \
				and _can_place(x, z, 1.2, _shrub_pts) \
				and _can_place(x, z, 1.0, _item_pts) \
				and _can_place(x, z, 1.40, _tree_pts) \
				and _can_place(x, z, 1.2, _fungus_pts) \
				and _can_place_rock(x, z, 1.0):
			# meta 只写进节点/批次记录并发一个信号，不改变生成结果
			# （rng 调用顺序与本行参数求值顺序都不动，同一 seed 的布点不变）
			var hv_s := rng.randf_range(0.9, 1.15)
			var hv_vis := 0.001 if hv_hide else hv_s
			var hv_meta := {"res": "harvest/" + hv, "kind": "harvest",
				"interactable": hv.ends_with("_full")}
			var hv_inst := _spawn_model("harvest/" + hv, x, _min_ground(x, z, 0.25) - 0.05, z,
				hv_vis, false, 0.0, hv_meta)
			# 占位登记不随隐藏改变：否则后面的树/石避让会变，trees 40 → 44 已实测。
			if hv_inst != null:
				_claim_item(x, z)
			if not hv_hide:
				_attach_harvestable(hv_inst, hv_meta, "harvest/" + hv, hv_s)
	# 大面积草地补丁：1~2m 中层植被，破开绿毯；间6.5m 防重
	# （坡度上限收紧到 14°、采样半2.2.4：宽足迹资产在坡地取最低点会整片陷落）
	if _cell_lod != 1 and r > 9.0 and slope < 14.0 and h > WATER_Y + 0.3 and not in_sett \
			and not on_snow and mine_ms <= 0.04:
		var gb3 := _grass_biome(h, barren, grove, x, z)
		var gmul3: float = COVER_RULES.grass_gain(gb3)
		var meadow_p := 0.011 * smoothstep(0.24, 0.50, wet) * (1.0 - smoothstep(0.85, 1.0, wet)) \
			* (0.55 + 0.45 * soil) * (1.0 - barren) * gmul3
		var meadow_hide := not _ground_veg_ok(x, z, h, grove, barren, gb3)
		if rng.randf() < meadow_p:
			if _can_place(x, z, 6.5, _meadow_pts):
				_spawn_model("grass/meadow_" + _meadow_key_biome(gb3, h, wet), x,
					_min_ground(x, z, 1.4) - 0.06, z,
					rng.randf_range(0.85, 1.2) * (0.001 if meadow_hide else 1.0), false, 0.0)
				_meadow_pts.append(Vector3(x, 0, z))
	# 地毯：苔花瓣/落叶，按斑块成片（连2张），颜色跟优势树种、无碰撞
	if _cell_lod != 1 and r > 6.0 and slope < 28.0 and h > WATER_Y + 0.1 and not on_snow \
			and mine_ms <= 0.04:
		var cp := _patch_mask(x, z, 2)
		var under := smoothstep(0.008, 0.075, dens)
		var wet_c := smoothstep(0.35, 0.60, wet)
		var carpet_p := 0.060 * under * wet_c * (0.15 + cp * 1.85) \
				* (0.30 if in_sett else 1.0) * (1.0 - barren * 0.95)
		if rng.randf() < carpet_p:
			var dom := _dominant_tree(x, z, h, wet, slope)
			var cn := 2 + int(cp * 1.99)
			for k in range(cn):
				var ca := rng.randf() * TAU
				var cr2 := sqrt(rng.randf()) * 1.6
				var cx2 := x + cos(ca) * cr2
				var cz2 := z + sin(ca) * cr2
				if _is_water(cx2, cz2) or _trail_dist(cx2, cz2) < 1.05 or _in_plaza(cx2, cz2):
					continue
				_spawn_model("carpet/" + _carpet_key(dom, wet), cx2,
					_min_ground(cx2, cz2, 0.25) - 0.03, cz2,
					rng.randf_range(0.42, 0.68), false, 0.0)
	# 原林下菌丛（fairy_ring / cluster）已删除：那两件是整块绿色低模，
	# 剪影像灌木不像蘑菇。蘑菇只保留可采集的 harvest/shroom_*（有 full/depleted 两态）。
	# _fungus_pts 点表保留：全工程 12 处散布用它做「别长在蘑菇上」的间距检查，
	# 表为空时检查恒通过，等新的纯蘑菇模型到位后直接往里 append 即可。
	# 灌木：中层填充，林缘/林团穿插（grove>0.3），间距 1.2m 避免重叠
	# 2026-11-21：barren<0.10 比旱原阈值 0.15 再收紧 0.05，旱原边缘不再混入绿灌；
	# h<=86 也挡住雪线以上的非雪面斑块（on_snow 在雪线边缘有过渡带，单靠它不够）。
	if _cell_lod != 1 and r > 7.0 and slope <= 20.0 and h > WATER_Y + 0.3 and not in_sett \
			and _trail_dist(x, z) >= 1.05 and not _in_plaza(x, z) and not _in_poi(x, z, 0.5) \
			and barren < 0.10 and h <= 86.0 and not on_snow and mine_ms <= 0.04:
		# 灌木：土层够厚（soil>0.3）且湿度适中（wet 0.3~0.8）。
		var shrub_p := 0.105 * smoothstep(0.30, 0.45, soil) \
				* smoothstep(0.30, 0.42, wet) * (1.0 - smoothstep(0.68, 0.80, wet))
		var sbiome := _biome_classify_hs(x, z, h, slope)
		var shrub_hide := not _ground_veg_ok(x, z, h, grove, barren, sbiome)
		if rng.randf() < shrub_p:
			if sbiome != "desert" and sbiome != "snow" \
					and _can_place(x, z, 1.2, _shrub_pts) and _can_place(x, z, 1.0, _tree_pts) \
					and _can_place_rock(x, z, 2.40) and _can_place(x, z, 1.2, _item_pts) \
					and _can_place(x, z, 1.6, _fungus_pts):
				# 高山灌木带上移（T-023 步5，§1.6）：42 → 72 m，与林线上移 30 m 同量。
				var skey := "shrub"
				if h > 72.0:
					skey = "shrub_conifer"
				var st := _biome_model_tint(sbiome)
				_spawn_model("shrubs/" + skey, x,
					_min_ground(x, z, 0.45) - 0.03, z,
					rng.randf_range(0.55, 0.85) * (0.001 if shrub_hide else 1.0), false, 0.0, {}, true,
					Color(st.r, st.g, st.b, 0.90), 0.58)
				_shrub_pts.append(Vector3(x, 0, z))
	if _cell_lod != 1 and r > 6.0 and slope <= 25.0 and h > WATER_Y + 0.2 and wet > 0.55 and not in_sett \
			and _trail_dist(x, z) >= 1.05 and not _in_plaza(x, z) and not _in_poi(x, z, 0.5) and barren < 0.20 \
			and not on_snow:
		# 蕨：林下（wet>0.55 且 slope<25），密度跟连续林密度走。
		var fern_p := 0.175 * smoothstep(0.55, 0.72, wet) * smoothstep(0.010, 0.070, dens)
		# 群落门禁（2026-11-21）：蕨属于林下。湖畔水线旁不再撒蕨——
		# 实拍里水岸一排亮绿蕨像“绿色蜘蛛”，和芦苇/水面抢读；湖边只留苇丛。
		# 高山蕨由 veg_table 的高山条目单独给。
		var fb := _biome_classify_hs(x, z, h, slope)
		# 保留旧版的 rng 调用路径（lake 也抽一次），否则整张图的树位会重掷。
		# 湖畔命中后仍走同一段代码，但把最终缩放压到 0.001，视觉上等于不生成。
		var fern_hide := fb == "lake" or not _ground_veg_ok(x, z, h, grove, barren, fb)
		if (fb == "lake" or (fb == "forest" and _tree_count_near(x, z, 6.0) > 0)) \
				and mine_ms <= 0.04 \
				and rng.randf() < fern_p \
				and _can_place(x, z, 1.40, _tree_pts) \
				and _can_place_rock(x, z, 1.0) \
				and _can_place(x, z, 0.9, _shrub_pts) \
				and _can_place(x, z, 0.9, _item_pts):
			# 28 m 以上有 45% 机会换成高蕨；低处保持原蕨。
			var fkey := "fern"
			if h > 28.0 and rng.randf() < 0.45:
				fkey = "fern_tall"
			var fs := rng.randf_range(0.80, 1.25)
			# 增高（2026-11-13）：用户指认的是「贴地星状卷叶」这一株，渲染比对确认是
			# qt_fern（qt_shrub 是圆团矮丘，不是它）。只长高不加宽：y ×1.6、
			# xz 自动除以 1.6，落地占宽仍是 0.80~1.25 × 1.50 m，高度 0.60 → 0.77~1.21 m。
			# fern_tall 本来就是 1.30 m 的高杆件，不参与这次增高（fy/fxz 退化为原值）。
			var fy := fs * 1.6 if fkey == "fern" else fs
			var sy := 0.001 if fern_hide else fy
			var ft := _biome_model_tint(fb)
			_spawn_model("ferns/" + fkey, x,
				_min_ground(x, z, 0.28) - 0.02, z,
				sy, false, 0.0, {}, true, Color(ft.r, ft.g, ft.b, 0.90), fs / fy)
			_claim_item(x, z)
	# 倒木/树桩：林地叙事（grove>0.5），按权重随机变
	if _cell_lod != 1 and r > 8.0 and slope <= 20.0 and h > WATER_Y + 0.3 and grove > 0.5 and not in_sett \
			and _trail_dist(x, z) >= 1.05 and not _in_plaza(x, z) and not _in_poi(x, z, 0.5) and barren < 0.20 \
			and not on_snow and mine_ms <= 0.04:
		if rng.randf() < DEADWOOD_CHANCE \
				and _can_place(x, z, 1.40, _tree_pts) \
				and _can_place_rock(x, z, 1.0) \
				and _can_place(x, z, 1.2, _item_pts) \
				and _can_place(x, z, 0.9, _shrub_pts):
			var dk := _weighted_pick(DEADWOOD_W)
			var dt := _biome_model_tint("forest")
			_spawn_model("deadwood/" + dk, x,
				_min_ground(x, z, 0.55) - 0.05, z,
				rng.randf_range(0.80, 1.20), false, 0.0, {}, true,
				Color(dt.r, dt.g, dt.b, 0.90), 1.0)
			_claim_item(x, z)
	# 碎石地：锚定村口/坡脚，见 _build_gravel_patches()（不再随机散布）
	# 小石头：跟着碎石带成串（岩带/坡脚），草甸里只留零星几
	if _cell_lod != 1 and r > 5.0 and mine_ms > 0.02 \
			and slope < 34.0 and h > WATER_Y + 0.1 and not _in_poi(x, z):
		var sp := _patch_mask(x, z, 2)
		var pd := float(SMALL_ROCK_CHANCE.get("pebble", 0.025)) \
				* (0.14 + pow(rocky / 2.12, 2.0) * 1.55) \
				* (0.10 + sp * sp * 2.2) * (0.40 + 1.20 * rock) \
				* (0.55 if in_sett else 1.0) * (1.0 - barren * 0.92) \
				* (0.45 + 2.20 * mine_ms)
		if rng.randf() < pd:
			var sn := 1 + int(rocky * sp * 1.60)
			for k in range(sn):
				var sa := rng.randf() * TAU
				var sr := sqrt(rng.randf()) * (0.9 if k > 0 else 0.0)
				var sx := x + cos(sa) * sr
				var sz := z + sin(sa) * sr
				if _is_water(sx, sz) or _in_plaza(sx, sz) or not _oasis_at(sx, sz, 2.2).is_empty():
					continue
				var key := _weighted_pick(SMALL_ROCK_CHANCE)
				var s2 := rng.randf_range(0.55, 1.30)
				# 互不重叠（2026-11-08 间距专项）：旧实现整段没有任何间距判定，
				# 且 col_r 传 0 → 不进 _rock_pts，连大石那一轮也看不见它。
				# 实测草地上出现两件 qt_rock_b 中心距 0.33 m（半径合计 1.8 m）的互叠。
				# 这里按真实足迹半径先判后放，并登记进点表，后续所有对岩判据都能看到它。
				var r2: float = float(ROCK_RADIUS.get(key, 0.8)) * s2
				if not _can_place_rock(sx, sz, r2) \
						or not _can_place(sx, sz, r2 + 0.35, _tree_pts):
					continue
				var inst2 := _spawn_model("rocks/" + key, sx,
					_min_ground(sx, sz, 0.35) - rng.randf_range(0.04, 0.22), sz,
					s2, false, 0.0)
				if inst2:
					_apply_tilt(inst2, rng.randf_range(-0.18, 0.18), rng.randf_range(-0.18, 0.18))
					_rock_pts.append(Vector3(sx, r2, sz))
					_rock_max_r = maxf(_rock_max_r, r2)
					# 残雪可挖（2026-11-20）：雪块是雪线唯一"不靠黏土、不靠水边"的补水原料。
					# 它原来只是纯摆设（0.10 m 厚的覆盖层），现在挂上采集玩法，
					# 采空走同等比缩放兜底（没有专用采空件），30 s 自己长回来——
					# 雪原一场雪就是无限补给，这条不能做成"一次性资源"。
					if key == "snow_patch":
						var sn_meta := {"res": "rocks/snow_patch", "kind": "harvest",
							"yield": "snow", "yield_amount": 1}
						_attach_harvestable(inst2, sn_meta, "rocks/snow_patch", s2)

func _in_settlement(x: float, z: float, margin: float = 0.0) -> bool:
	var p := Vector2(x, z)
	for s in SETTLEMENTS:
		if p.distance_to(s["pos"]) < float(s["r"]) + margin:
			return true
	return false

func _in_poi(x: float, z: float, margin: float = 0.0) -> bool:
	# 冷地泉眼周围是地热裸地：不种树/草/石。白色台地上杵几株绿针叶，
	# 比雪本身更假；半径只清到平台边（9.6 m），再往外仍是正常雪原植被。
	if _cold_site != Vector2.ZERO and Vector2(x, z).distance_to(_cold_site) < COLD_CLEAR_R + margin:
		return true
	# 遗迹模型全下线后，连它的净空区也一起失效；否则世界会留下几块没有
	# 任何内容的“圆圈空地”，反而更像人工的。
	if not CIV_MODELS:
		return false
	var p := Vector2(x, z)
	for s in POI_CLEAR:
		if p.distance_to(s["pos"]) < float(s["r"]) + margin:
			return true
	return _civ_near(x, z, margin)

# ---------------------------------------------------------------- 文明晶格
## 出生点保底格：离营地最近、且留足抖动余量的那一格。
## 必须是无状态纯函数（只依赖 _region_seed）——如果靠「第一次查询时标记」，
## 结果就取决于查询顺序，确定性直接破掉。
## 结果缓存成成员，因为 _civ_cell 会被调用很多次，每次扫 49 格太浪费。
func _civ_guaranteed_cell() -> Vector2i:
	if _civ_guaranteed_seed == _region_seed:
		return _civ_guaranteed
	var best := Vector2i.ZERO
	var bd := 1e18
	# ±3 格在 600 m 晶格下已覆盖 3.6 km，更外圈不可能比内圈更近
	for gz in range(-3, 4):
		for gx in range(-3, 4):
			var c := Vector2(
				(float(gx) + 0.5) * CIV_CELL,
				(float(gz) + 0.5) * CIV_CELL)
			var d := c.distance_to(SPAWN_XZ)
			# 格内抖动最大 CIV_CELL * CIV_MARGIN * 0.5，再加 60 m 余量
			if d < CIV_SPAWN_SAFE + CIV_CELL * CIV_MARGIN * 0.5 + 60.0:
				continue
			if d < bd:
				bd = d
				best = Vector2i(gx, gz)
	_civ_guaranteed = best
	_civ_guaranteed_seed = _region_seed
	return best

## 地形给文明打分：返回 (分数, CIV_SITES 下标)。分数 0 = 这片地不长文明。
## 打的是「像不像这个文明该在的地方」，不是面积占比——平原兜底分压得很低，
## 只要有山肩 / 湖岸 / 盆底 / 沙地，就轮不到平原。
func _civ_kind_score(h: float, mk: Vector3, wet: float, grove := 0.0,
		canyon := 0.0, mesa := 0.0) -> Vector2:
	var best := 0.0
	var tpl := -1
	# 峡谷：地形自己就是遗迹。分给它的分比台地高——谷心是「唯一」的落点，
	# 台面在一整片山肩上到处都能找到，取舍应该偏向稀缺的那个。
	if canyon > 0.55 and mk.x > 0.25 and h > 14.0:
		var s := smoothstep(0.55, 0.92, canyon) * 0.92
		if s > best:
			best = s
			tpl = 7
	# 台地：量化出来的台面。分高是因为「平顶」本身就是极稀缺的落点条件，
	# 台面找不到时自然落回山城/平原，不会硬凑。
	if mesa > 0.45:
		var s := smoothstep(0.45, 0.90, mesa) * 0.86
		if s > best:
			best = s
			tpl = 6
	# 山城：山体上的「肩膀」，不是脊顶——脊顶站不住城
	if mk.x > 0.42 and h > 12.0 and h < 82.0:
		var s := smoothstep(0.42, 0.86, mk.x) \
			* (1.0 - clampf(absf(h - 34.0) / 50.0, 0.0, 1.0))
		if s > best:
			best = s
			tpl = 0
	# 湖岸：湿盆地贴水线的那一圈。脚能踩到水，背能靠山
	if mk.y > 0.22 and wet > 0.45 and h > WATER_Y + 0.35 and h < WATER_Y + 2.6:
		var s := smoothstep(0.22, 0.70, mk.y) \
			* (1.0 - clampf((h - WATER_Y - 0.35) / 2.25, 0.0, 1.0) * 0.55)
		if s > best:
			best = s
			tpl = 1
	# 干盆地：盆底，四面环山，城是被埋住的
	if mk.y > 0.30 and wet <= 0.62 and h > WATER_Y + 0.40:
		var s := smoothstep(0.30, 0.80, mk.y) * smoothstep(0.4, 6.0, h) * 0.95
		if s > best:
			best = s
			tpl = 2
	# 沙下的门：半埋，只露顶
	if mk.z > 0.40:
		var s := smoothstep(0.40, 0.86, mk.z) * 0.90
		if s > best:
			best = s
			tpl = 3
	# 古林：没有第一纪元的巨构，只有第二纪元的缝隙生活。
	# 判定要求「三不沾」——不在山里、不在沙里、不在盆地里，且是成片的林子。
	if mk.x < 0.15 and mk.z < 0.15 and mk.y < 0.20 \
			and h > WATER_Y + 3.0 and grove > 0.55:
		var s := smoothstep(0.60, 1.50, grove) * 0.55
		if s > best:
			best = s
			tpl = 5
	# 平原环石：兜底
	if tpl < 0:
		best = 0.16
		tpl = 4
	return Vector2(best, float(tpl))

## 可见度：站在落点往外看，巨构上半段（h+9 m）高出四周地形多少。
## 为什么需要这一条：前面的打分只看「这里的地形像不像该建城」，
## 看不出「这块地是不是被更高的山围住了」。矮碑落到台坎下那次就是这样——
## h、坡度、平地全部合格，玩家走过来却只看见一面坡。
## 返回 0..1：四面开阔 = 1，八面皆山 = 0。
## along_canyon：峡谷只沿谷线看（玩家是顺着谷底走进来的），
## 横着量的两个方向永远被谷壁挡住，量了也没意义。
func _civ_vis(x: float, z: float, h: float, along_canyon := false) -> float:
	var sight := h + 9.0
	if along_canyon:
		if _n_canyon == null:
			return 0.5
		var e := 2.0
		var gx := _n_canyon.get_noise_2d(x + e, z) - _n_canyon.get_noise_2d(x - e, z)
		var gz := _n_canyon.get_noise_2d(x, z + e) - _n_canyon.get_noise_2d(x, z - e)
		var tl := sqrt(gx * gx + gz * gz)
		if tl < 0.00001:
			return 0.5
		var tx := -gz / tl
		var tz := gx / tl
		var ok2 := 0
		for s in [90.0, -90.0]:
			if ground_h(x + tx * s, z + tz * s) < sight:
				ok2 += 1
		return float(ok2) / 2.0
	var ok := 0
	for i in 8:
		var a := TAU * float(i) / 8.0
		if ground_h(x + cos(a) * 90.0, z + sin(a) * 90.0) < sight:
			ok += 1
	return float(ok) / 8.0

## 可达性：从落点出发，玩家（floor_max_angle=50°）能不能走到 90 m 外的低处。
## 为什么必须单独判：前面所有打分都在问「这里像不像该建城」，没有一条问
## 「玩家走不走得上去」。台地祭坛因此落在了一块四周 tan 1.66（59°）的台子上——
## 俯视是完美的平顶，人上不去，刻痕永远只能隔着崖看。
## 为什么不用「16 个方位各拉一条直线」：实地走是绕着石头走的，
## 任何一条 240 m 直线都会撞上某处 42° 的坎，直线判据会把整片山地判死（实测山城全灭）。
## 为什么是 3 m 网格而不是 7 m：7 m 一格会把 12 m 宽的崖壁平均掉，
## 粗网格判「通」，1 m 实地却是 74°（实测这个台地就是这样混过去的）。
## 做法：61×61 网格（3 m 一格，±90 m）上做四邻域连通，
## 相邻两格高差 ≤ 3 × tan45° = 3.0 m 才可通行（玩家上限 50°，这里留 5° 余量，
## 否则会挑出「刚好 50°」的路——理论上站得住，实际走起来一直在打滑）。
## 能走到边界就算通到开阔地。
## 不再额外要求「边界比落点低 6 m」——那会把草原上的平遗址全判死（实测 forest_fey 全灭），
## 而 3 m 分辨率下的连通本身已经排除了「四面环崖」。
func _civ_approach(x: float, z: float, _h: float) -> bool:
	const R := 30
	const W := 61
	const ST := 3.0
	var hs := PackedFloat32Array()
	hs.resize(W * W)
	for j in W:
		for i in W:
			hs[j * W + i] = ground_h(x + float(i - R) * ST, z + float(j - R) * ST)
	var seen := PackedByteArray()
	seen.resize(W * W)
	var q := PackedInt32Array()
	var c0 := R * W + R
	seen[c0] = 1
	q.append(c0)
	var head := 0
	while head < q.size():
		var idx := q[head]
		head += 1
		var i := idx % W
		var j := idx / W
		if i == 0 or j == 0 or i == W - 1 or j == W - 1:
			return true
		for nstep: int in 4:
			var di := 0
			var dj := 0
			if nstep == 0:
				di = 1
			elif nstep == 1:
				di = -1
			elif nstep == 2:
				dj = 1
			else:
				dj = -1
			var ni := i + di
			var nj := j + dj
			if ni < 0 or nj < 0 or ni >= W or nj >= W:
				continue
			var nid := nj * W + ni
			if seen[nid] == 1:
				continue
			if absf(hs[nid] - hs[idx]) > ST * 1.0:
				continue
			seen[nid] = 1
			q.append(nid)
	return false

## 在文明格里找一处「最值得建城」的地形点。
## 5×5 粗网格（±120 m，60 m 间距）覆盖 CIV_MARGIN 允许的全部范围，再叠一次小抖动，
## 避免所有遗址都落在同一套格点上。先用高度/掩码打分（便宜），
## 只对刷新纪录的候选算坡度（贵）——否则每格要多付 25 次 _slope_deg。
func _civ_pick_site(ix: int, iz: int, h2: int) -> Dictionary:
	var cx := (float(ix) + 0.5) * CIV_CELL
	var cz := (float(iz) + 0.5) * CIV_CELL
	var step := CIV_CELL * CIV_MARGIN * 0.25       # 60 m
	var jx := (float((h2 >> 3) & 0xFF) / 255.0 - 0.5) * 24.0
	var jz := (float((h2 >> 11) & 0xFF) / 255.0 - 0.5) * 24.0
	var best_score := -1.0
	var best_pos := Vector2.ZERO
	var best_tpl := 4
	for gz in range(-2, 3):
		for gx in range(-2, 3):
			var x := cx + float(gx) * step + jx
			var z := cz + float(gz) * step + jz
			var h := ground_h(x, z)
			# 水里不建城：巨构落地高度按地形算，泡在水里会悬空或半淹
			if h < WATER_Y + 0.35:
				continue
			var mk := _macro_masks(x, z)
			var wet := _basin_wet(x, z) if mk.y > 0.20 else 0.0
			# 台地 / 峡谷的量必须在这里算：_civ_kind_score 只拿到 (h, mk, wet, grove)，
			# 没有坐标就查不了这两层噪声。只在山里查，平原上两次噪声纯属浪费。
			var cyn := _canyon_line(x, z) if mk.x > 0.20 else 0.0
			var msa := _mesa_amt(x, z, h, mk)
			var sc := _civ_kind_score(h, mk, wet, _grove_mask(x, z), cyn, msa)
			# 台地只在「平」的台面上成立：msa 只看「是不是山肩」，看不出这一小片
			# 正好落在台阶的坎上还是台面中央。折价一次坡度，把落点推到台面中心；
			# 不做这一步，矮碑会经常半嵌在 60° 的坎壁上。
			if int(sc.y) == 6:
				sc.x *= 1.0 - smoothstep(8.0, 26.0, _slope_deg(x, z))
				# 台顶的「平」是几十米的平，不是脚下 2 m 的平：祭坛刻痕半径 21 m，
				# 落点必须在整块台面的中心，否则一半刻痕会掉下坎。
				var flat := 0.0
				for off in [Vector2(10, 0), Vector2(-10, 0), Vector2(0, 10), Vector2(0, -10),
						Vector2(13, 13), Vector2(-13, 13), Vector2(13, -13), Vector2(-13, -13)]:
					flat = maxf(flat, absf(ground_h(x + off.x, z + off.y) - h))
				sc.x *= 1.0 - smoothstep(1.2, 5.0, flat)
				# 可达性：台顶再平，崖壁爬不上去就没有意义。
				# 这一条会把「四面环崖」的台子直接排除，祭坛改落到有缓肩的台地，
				# 或者本格干脆不长祭坛——「人上不去的地方不该有文明」。
				if not _civ_approach(x, z, h):
					continue
			if int(sc.y) == 0:
				# 山城同理：凿在 59° 山壁上的城等于没有城门。
				if not _civ_approach(x, z, h):
					continue
			if int(sc.y) == 7:
				# 峡谷必须「真的在沟里」：谷心到四周谷缘的高差就是这条沟的深度。
				# 只看 canyon 噪声会落到谷口——那里下切已经很浅，沉钟看起来
				# 只是立在草地上，而不是半埋进谷底。
				var rim := 9999.0
				# 必须沿「垂直于谷线」的方向量谷深：沿谷方向的水是往下游流的，
				# 拿四个方向取最小只会量到下游更低的谷底（谷深恒为 0）。
				var e2 := 2.0
				var gx2 := _n_canyon.get_noise_2d(x + e2, z) - _n_canyon.get_noise_2d(x - e2, z)
				var gz2 := _n_canyon.get_noise_2d(x, z + e2) - _n_canyon.get_noise_2d(x, z - e2)
				var tl2 := sqrt(gx2 * gx2 + gz2 * gz2)
				if tl2 > 0.00001:
					var px2 := gx2 / tl2
					var pz2 := gz2 / tl2
					# 取两侧谷缘里「高的那一侧」：峡谷常沿着山脚切，
					# 外侧是缓坡落向平原，用 minf 会把每一条谷都判成不够深。
					rim = maxf(ground_h(x + px2 * 45.0, z + pz2 * 45.0),
						ground_h(x - px2 * 45.0, z - pz2 * 45.0))
				sc.x *= smoothstep(6.0, 20.0, rim - h)
			# 可见度：只对「玩家要走过去看」的模板生效。
			# 山城(0)、平原环石(4)、台地祭坛(6) 需要四面开阔；峡谷(7) 只沿谷线看；
			# 埋城(3)、陷城(2)、精灵(5) 本来就该藏起来，不参与——藏是它们的设计。
			if sc.x > 0.30:
				var tp := int(sc.y)
				if tp == 7:
					sc.x *= 0.35 + 0.65 * _civ_vis(x, z, h, true)
				elif tp == 0 or tp == 4 or tp == 6:
					sc.x *= 0.35 + 0.65 * _civ_vis(x, z, h)
			if sc.x <= best_score:
				continue
			# 陡坡上的巨构是斜插的：30° 以上降权，42° 以上直接不要
			var deg := _slope_deg(x, z)
			if deg > 42.0:
				continue
			var s := sc.x * (0.45 if deg > 30.0 else 1.0)
			if s > best_score:
				best_score = s
				best_pos = Vector2(x, z)
				best_tpl = int(sc.y)
	if best_score <= 0.0:
		return {}
	return {"pos": best_pos, "tpl": best_tpl}

## 按 id 取 CIV_SITES 下标。锚点写错 id 时退回平原环石（4），而不是让整格消失。
func _civ_tpl_by_id(id: String) -> int:
	for i in CIV_SITES.size():
		if String(CIV_SITES[i]["id"]) == id:
			return i
	push_warning("[world] CIV_ANCHORS 里的 id 不存在：%s" % id)
	return 4

## 某个文明格的判定。空字典 = 这个格子没有文明。
## 位置与模板来自同一个 hash 的不同盐值，所以「同一个格子永远是同一处遗迹」。
func _civ_cell(ix: int, iz: int) -> Dictionary:
	var h := int(hash([_region_seed, ix, iz, 0xC1A1]))
	# 手工锚点优先：锚点格必出，且落点不被地形打分改写。
	for a in CIV_ANCHORS:
		var ap: Vector2 = a["pos"]
		if Vector2i(int(floorf(ap.x / CIV_CELL)), int(floorf(ap.y / CIV_CELL))) == Vector2i(ix, iz):
			return {"pos": ap, "tpl": _civ_tpl_by_id(String(a["id"])), "seed": h}
	var hit := float(h & 0xFFFF) / 65535.0 <= CIV_CHANCE
	# 出生点保底：离营地最近的那一格一定有文明。
	# 纯概率下第一次遭遇的方差极大（实测 1482 m，最坏可到 3 km 外），
	# 「保证了随机性」却丢掉了「必然性」。保底格是纯函数，不依赖查询顺序，
	# 所以确定性不受影响。
	if not hit and Vector2i(ix, iz) == _civ_guaranteed_cell():
		hit = true
	if not hit:
		return {}
	var h2 := int(hash([_region_seed, ix, iz, 0xC1A2]))
	# 落点由地形决定，不再随机撒：同一个小格子里，位置和遗址类型一起被地形定死
	var site := _civ_pick_site(ix, iz, h2)
	if site.is_empty():
		return {}
	var pos: Vector2 = site["pos"]
	# 出生点保护：营地周围必须干净。玩家从「什么都没有」走出去，
	# 第一次撞见巨构才有分量。
	if pos.distance_to(SPAWN_XZ) < CIV_SPAWN_SAFE:
		return {}
	return {"pos": pos, "tpl": int(site["tpl"]), "seed": h}

## 带缓存的格子查询。散布判定会以万次量级调用 _civ_near，
## 每次 9 格 hash 会直接拖垮区块生成（实测草地单项 ~200 ms）。
## 区块生成涉及的格子通常只有 1~2 个，缓存命中率接近 100%。
func _civ_cell_cached(ix: int, iz: int) -> Dictionary:
	# 缓存是按「当前种子」算出来的。换 seed（--seed=N 或读档）时必须整体作废，
	# 否则会拿着旧种子的遗迹位置去生成新世界。
	if _civ_cache_seed != _region_seed:
		_civ_cache.clear()
		_civ_done.clear()
		_civ_cache_seed = _region_seed
	var k := Vector2i(ix, iz)
	if _civ_cache.has(k):
		return _civ_cache[k]
	var c := _civ_cell(ix, iz)
	_civ_cache[k] = c
	return c

## 点是否落在某处文明的核心净空内。查 3×3 格：
## 格内抖动最大 120 m，加上净空 85 m，仍可能跨到相邻格。
func _civ_near(x: float, z: float, margin: float = 0.0) -> bool:
	var p := Vector2(x, z)
	var gx := int(floor(x / CIV_CELL))
	var gz := int(floor(z / CIV_CELL))
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var c := _civ_cell_cached(gx + dx, gz + dz)
			if c.is_empty():
				continue
			var cr := CIV_CLEAR_FOREST if int(c["tpl"]) == 5 else CIV_CLEAR
			if p.distance_to(c["pos"]) < cr + margin:
				return true
	return false

# 距水判定：以 0.8 m 步长向外探环
func _near_water(x: float, z: float, dmin: float, dmax: float) -> bool:
	var _t_nw := 0
	if _pf_on:
		_t_nw = Time.get_ticks_usec()
	var _r := _near_water_impl(x, z, dmin, dmax)
	if _pf_on:
		_pf_sub["near"] = int(_pf_sub["near"]) + (Time.get_ticks_usec() - _t_nw)
	return _r


func _near_water_impl(x: float, z: float, dmin: float, dmax: float) -> bool:
	# 预筛（2026-11-09）：中心点不在任何景点的 1.45r 影响圈内 ⇒ dmax ≤ 7 m 处也不可能有
	# 景点水面（景点半径 ≥ 70 m，1.45r 比 1.15r + 7 大得多）。此时若缓存还能证明整圈
	# 采样点都明显高于 WATER_Y + 0.15，就直接返回 false，与下面的精确循环同结果。
	# _spot_at / _near_water 都不消耗 rng，跳过不影响随机流。
	if _gc_on and _spot_at(x, z).is_empty() and _gc_near_dry(x, z, dmin, dmax):
		return false
	var d := dmin
	while d <= dmax:
		for i in 8:
			if _is_water(x + _dir8_c[i] * d, z + _dir8_s[i] * d):
				return true
		d += 0.8
	return false

func _grove_mask(x: float, z: float) -> float:
	# 0.06..1.76：低值区成林间空地，高值区成密林（陡过渡强化对比）
	var n := _n_grove.get_noise_2d(x, z) * 0.5 + 0.5
	n = smoothstep(0.32, 0.68, n)
	return 0.06 + n * 1.7

func _rock_mask(x: float, z: float) -> float:
	var n := _n_rock.get_noise_2d(x, z) * 0.5 + 0.5
	n = smoothstep(0.38, 0.72, n)
	return 0.12 + n * 2.0

# 足迹范围内最低地表高度：坡地取低点，杜绝悬空
func _min_ground(x: float, z: float, r: float, h0: float = NAN) -> float:
	# T-023 提速单：_place_cell 子项计时（_pf_on 关闭时直接走原函数）
	if not _pf_on:
		return _min_ground_impl(x, z, r, h0)
	var t := Time.get_ticks_usec()
	var g := _min_ground_impl(x, z, r, h0)
	_pf_sub["mg"] = int(_pf_sub["mg"]) + (Time.get_ticks_usec() - t)
	return g

func _min_ground_impl(x: float, z: float, r: float, h0: float = NAN) -> float:
	# h0：调用方已经算过中心点 ground_h 时直接传进来（同一点、同一个纯函数 ⇒ 结果逐位相同）
	var lo := ground_h(x, z) if is_nan(h0) else h0
	if r <= 0.05:
		return lo
	# 小足迹（草/落叶/蕨/小石，r ≤ 0.6 m）4 个对角点就够：0.25 m 尺度上
	# 与 8 方向的落差只有几厘米，但每株草能省 4 次 ground_h（草一丛 3~7 株）。
	if r <= 0.6:
		for i in 4:
			lo = minf(lo, ground_h(x + _dir4_c[i] * r, z + _dir4_s[i] * r))
		return lo
	for i in 8:
		lo = minf(lo, ground_h(x + _dir8_c[i] * r, z + _dir8_s[i] * r))
	return lo

# 石材落地：底面贴合足迹最低点并嵌入一定深度（嵌得越深，露面越像从土里长出的圆丘）
# 适用于自然岩石与「自带半埋」的残破件（broken_*/rubble/crystal/ore：ymin<0 已烘焙下沉）
func _rock_y(key: String, x: float, z: float, s: float) -> float:
	var bb: Array = ROCK_BBOX.get(key, [-0.1, 0.6])
	var ymin: float = float(bb[0]) * s
	var ymax: float = float(bb[1]) * s
	var r: float = float(ROCK_RADIUS.get(key, 0.8)) * s
	# v18 贴地件不适用「埋 26%」的岩石规则：残雪只有 0.10 m 厚（整片会消失），
	# 板岩要整根立着（埋 0.7 m 就只剩半截）。碎石坡只压 0.10 m 保留堆高。
	if key == "snow_patch":
		return _min_ground(x, z, r) - 0.02
	if key == "cliff_slab":
		return _min_ground(x, z, r)
	if key == "scree_pile":
		return _min_ground(x, z, r) - 0.10
	# 埋深（2026-11-08 埋深专项）：旧值是「体量百分比」——(ymax-ymin)*0.26，下限 0.18、
	# 上限 1.10。对 2.6 m 的 qt_rock_a 就是埋 0.69~0.90 m（缩放 1.25 时），
	# 近景只剩上半截，读作「被地吞掉」。
	# 改成绝对米数：6% 体量、夹在 0.08~0.20 m。依据——地形是 1 m 网格三角化，
	# 坡面/格心误差量级 3~5 cm，嵌 0.08 m 足以压住底缝；超过 0.20 m 就开始吃掉
	# 近景可读的岩肩体量。
	var embed: float = clampf((ymax - ymin) * 0.06, 0.08, 0.20)
	# 落地基准（2026-11-21 石族 v2）：自然石一律按足迹**最低点**落，不再取中位数。
	# 旧中位数口径在坡地上是「上坡角与下坡角平均」：平底石的下坡半截会悬在草面上，
	# 远看就是“石头离开地面”。改成最低点后，水平底面整体压到坡面以下，坡上、坡下
	# 都有土石接触，只有上坡侧埋得更深；这比“两侧各悬一半”更像从地里长出来。
	# 水岸 cliff 例外：它要卡在岸坎上，继续用 5 点中位数，避免被下坡侧拽进水里。
	var gcen := ground_h(x, z)
	var base_y: float
	if key == "cliff":
		var pts: Array[float] = [gcen]
		for i in range(4):
			var a := TAU * (float(i) + 0.5) / 4.0
			pts.append(ground_h(x + cos(a) * r, z + sin(a) * r))
		pts.sort()
		base_y = pts[2]
	else:
		base_y = _min_ground(x, z, r, gcen)
	return base_y - embed - ymin

# 遗迹落地（完整建筑构件：石圈/基座/石阶）：
# 人工建筑应「贴地」而非「埋土」——采样半径限制在真实足迹内（碰撞半径含安全余量，
# 直接采样会在坡地/起伏地面被远处低点拉得过深，wall 在斜坡只露一截即bug），
# 且只浅嵌固定比例
func _poi_y(key: String, x: float, z: float, s: float) -> float:
	var bb: Array = ROCK_BBOX.get(key, [-0.1, 0.6])
	var ymin: float = float(bb[0]) * s
	var r := minf(float(ROCK_RADIUS.get(key, 0.8)) * s * 0.45, 1.1)
	var embed := clampf((float(bb[1]) - float(bb[0])) * s * 0.08, 0.04, 0.12)
	return _min_ground(x, z, r) - embed - ymin

# 树木落地：树干基部嵌入少量（模拟根盘
func _tree_y(x: float, z: float, r: float) -> float:
	# 树防陷入（2026-11-03）：固定埋深 -0.16 在坡上会整棵陷进下坡侧。
	# 取 min（防悬空）与中心高（防陷入）的折中：平地≈min-0.06，坡上抬向中心值。
	# 提速单：中心点 ground_h 只算一次，喂给 _min_ground 的 h0（同一点 ⇒ 逐位不变）
	var gcen := ground_h(x, z)
	var gmin := _min_ground(x, z, r, gcen)
	var slope := _slope_deg(x, z)
	var sink := lerpf(0.06, -0.10, clampf((slope - 6.0) / 18.0, 0.0, 1.0))
	return lerpf(gmin, gcen, clampf(slope / 30.0, 0.0, 0.55)) + sink

# 森林垂直分层：按林团密度抽高度档位（scale 落在实例上，对应 game_tree.py 的三档）
#   亚乔0.86~1.12（约 4~9m）乔木 1.30~1.62（约 7~13m）优势1.75~2.20（约 10~20m# 疏林与林缘基本只有亚乔木，只有林心才长出乔木/优势—冠层不再是一层平顶，
# 也让疏密过渡自然（林心高树成伞，边缘矮树透光）
func _tree_scale(grove: float) -> float:
	var g := clampf((grove - 0.35) / 1.05, 0.0, 1.0)
	var roll := rng.randf()
	if roll < lerpf(0.04, 0.20, g):
		return rng.randf_range(1.75, 2.20)
	if roll < lerpf(0.30, 0.62, g):
		return rng.randf_range(1.30, 1.62)
	return rng.randf_range(0.86, 1.12)

## 采集物：湿地产菌/浆果，越高越少（高原只剩零星矿脉，本表无矿件则低密度浆果）。
func _harvest_roll(wet: float, h: float, grove: float) -> String:
	var p := (0.030 + 0.060 * smoothstep(0.25, 0.70, wet)) * (0.55 + grove * 0.55)
	p *= 1.0 - 0.60 * smoothstep(35.0, 70.0, h)
	if rng.randf() > p:
		return ""
	# 蘑菇属于阴湿林下，越湿越多；旱原/高山/雪线不该长红伞菌。
	# 2026-11-21：h>35 m 直接把蘑菇概率归零，只保留浆果；rng 调用次数不变。
	var shroom_p := 0.0 if h > 35.0 else 0.15 + 0.55 * smoothstep(0.45, 0.85, wet)
	var shroom := rng.randf() < shroom_p
	return ("shroom_" if shroom else "berry_") + ("full" if rng.randf() < 0.65 else "depleted")

# 点表的可扩展空间哈希：cell 固定PLACE_CELL（不随调用参数变化）# 原点每格记一份，= (ix 左移 20 ^ (iz 20 （左右对称，无碰撞）
func _grid_cell_of(x: float, z: float) -> Vector2i:
	return Vector2i(int(floor(x / PLACE_CELL)), int(floor(z / PLACE_CELL)))

func _grid_key(ix: int, iz: int) -> int:
	return (ix << 20) ^ (iz & 0xFFFFF)

# 点表 + 它的空间哈希*用对象而不Array 作身*：Godot Array Dictionary
# 键时按内容算哈希，append 之后就查不回旧条目（网格会退化成每次全表重建# 甚至读到过期网格 放置结果与线性扫描不一致）。对象按指针哈希，稳定可靠# 未类型化_pts 是为绕开「Array[Vector3] 无法当无类型参数传递」的限制
class GridStore extends RefCounted:
	var _pts: Array
	var _grid := {}
	var _n := 0

	func _init(pts: Array) -> void:
		_pts = pts

	func size() -> int:
		return _pts.size()

	func grid() -> Dictionary:
		var g := _grid
		var have := _n
		var total := _pts.size()
		if total < have:
			g = {}
			have = 0
		for i in range(have, total):
			var p: Vector3 = _pts[i]
			var key := (int(floor(p.x / PLACE_CELL)) << 20) ^ (int(floor(p.z / PLACE_CELL)) & 0xFFFFF)
			if not g.has(key):
				g[key] = []
			(g[key] as Array).append(p)
		_grid = g
		_n = total
		return g

# 登记顺序固定：_can_place 按顺序做身份比对（≤4 项，开销可忽略）
var _stores: Array = []

func _register_store(pts: Array) -> GridStore:
	var st := GridStore.new(pts)
	_stores.append(st)
	return st

# 点表身份表：每次 _ready / _phase_layers 重建（GridStore 对象身份恒定# 重置网格只需把四个新 store 换上，旧网格随之丢弃，不残留上一局/上一区域的点
func _reset_place_grids() -> void:
	_stores.clear()
	_tree_store = _register_store(_tree_pts)
	_rock_store = _register_store(_rock_pts)
	_meadow_store = _register_store(_meadow_pts)
	_shrub_store = _register_store(_shrub_pts)
	_item_store = _register_store(_item_pts)
	_fungus_store = _register_store(_fungus_pts)
	# 岩石点表的 y 存「碰撞半径」，此处预求最大半径，供 _can_place_rock 的桶搜索上界
	_rock_max_r = 0.0
	for p in _rock_pts:
		_rock_max_r = maxf(_rock_max_r, p.y)

# 按对象身份（而不是内容）找出点表对应的网格；RefCounted 恒等比较安全
func _store_of(pts: Array) -> GridStore:
	for st in _stores:
		if is_same(st._pts, pts):
			return st
	return null

# 邻域查询：把搜索半径 min_d 换算成「格子半径」_R = ceil(min_d / PLACE_CELL)# 只遍历以 (x,z) 为心(2_R+1)² 个格；任dx²+dz² < min_d² 的点必然落在其中
# （格PLACE_CELL min_d 时偏；否|Δ格| min_d/PLACE_CELL _R）# 判据本身与线性扫描逐浮点相同：dx*dx+dz*dz < min_d*min_d，故返回结果完全一致
func _can_place(x: float, z: float, min_d: float, pts: Array[Vector3]) -> bool:
	# T-023 提速单：_place_cell 子项计时（_pf_on 关闭时直接走原函数）
	if not _pf_on:
		return _can_place_impl(x, z, min_d, pts)
	var t := Time.get_ticks_usec()
	var r := _can_place_impl(x, z, min_d, pts)
	_pf_sub["cpms"] = int(_pf_sub["cpms"]) + (Time.get_ticks_usec() - t)
	return r

func _can_place_impl(x: float, z: float, min_d: float, pts: Array[Vector3]) -> bool:
	_diag_cp += 1
	if pts.is_empty():
		return true
	var st := _store_of(pts)
	var md2 := min_d * min_d
	var c := _grid_cell_of(x, z)
	var _R := 1
	if min_d > PLACE_CELL:
		_R = int(ceil(min_d / PLACE_CELL))
	if st == null:
		# 未登记的表（不应发生）：退回逐点线性扫描，保证语义与改前一
		for p in pts:
			var dx: float = x - p.x
			var dz: float = z - p.z
			if dx * dx + dz * dz < md2:
				return false
		return true
	var grid := st.grid()
	for dix in range(-_R, _R + 1):
		for diz in range(-_R, _R + 1):
			var bucket = grid.get(_grid_key(c.x + dix, c.y + diz))
			if bucket == null:
				continue
			for p in bucket:
				var dx: float = x - p.x
				var dz: float = z - p.z
				if dx * dx + dz * dz < md2:
					return false
	return true

## 邻域计数（与 _can_place 同一套网格/浮点判据）：判"这一点脚下是不是真的在林子里"。
## 只给树用——`_grove_mask` 是连续密度场，林缘空地也可能 >0.45，
## 光靠它会给开阔草坡铺蕨/蘑菇（用户 2026-11-21 指出的"不合适的群落长不正确的植被"）。
func _tree_count_near(x: float, z: float, r: float) -> int:
	var rr := r * r
	var c := _grid_cell_of(x, z)
	var _R := int(ceil(r / PLACE_CELL))
	var n := 0
	var st := _tree_store
	if st == null:
		for p in _tree_pts:
			var dx0: float = x - p.x
			var dz0: float = z - p.z
			if dx0 * dx0 + dz0 * dz0 <= rr:
				n += 1
		return n
	var grid := st.grid()
	for dix in range(-_R, _R + 1):
		for diz in range(-_R, _R + 1):
			var bucket = grid.get(_grid_key(c.x + dix, c.y + diz))
			if bucket == null:
				continue
			for p in bucket:
				var dx: float = x - p.x
				var dz: float = z - p.z
				if dx * dx + dz * dz <= rr:
					n += 1
	return n

## 岩石专用的间距判定：_rock_pts 的 y 存该岩石的碰撞半径，有效间距 = 岩石半径 + 物品半径。
## 普通 _can_place 只比中心，会把物资判进巨石内部，故所有对岩判据统一走这里。
func _can_place_rock(x: float, z: float, item_r: float) -> bool:
	_diag_cp += 1
	if _rock_pts.is_empty():
		return true
	var st := _rock_store
	if st == null:
		for p in _rock_pts:
			var dx: float = x - p.x
			var dz: float = z - p.z
			var need: float = p.y + item_r
			if dx * dx + dz * dz < need * need:
				return false
		return true
	var lim := _rock_max_r + item_r
	var lim2 := lim * lim
	var c := _grid_cell_of(x, z)
	var _R := 1
	if lim > PLACE_CELL:
		_R = int(ceil(lim / PLACE_CELL))
	var grid := st.grid()
	for dix in range(-_R, _R + 1):
		for diz in range(-_R, _R + 1):
			var bucket = grid.get(_grid_key(c.x + dix, c.y + diz))
			if bucket == null:
				continue
			for p in bucket:
				var dx: float = x - p.x
				var dz: float = z - p.z
				var d2 := dx * dx + dz * dz
				if d2 > lim2:
					continue
				var need: float = p.y + item_r
				if d2 < need * need:
					return false
	return true

## 小型物资/采集物统一落点判据：地形合法 + 不与路/POI/聚落冲突 + 与既有植被/物资互不重叠。
## 不消耗 rng（同 seed 下所有判定结果完全由坐标决定）。
func _spot_ok(x: float, z: float, r: float, max_slope := 20.0,
		trail_min := 1.05, allow_settlement := false) -> bool:
	if _is_water(x, z):
		return false
	if ground_h(x, z) < WATER_Y + 0.15:
		return false
	if _slope_deg(x, z) > max_slope:
		return false
	if _trail_dist(x, z) < trail_min:
		return false
	if _in_plaza(x, z):
		return false
	if _in_poi(x, z, 0.5):
		return false
	if not allow_settlement and _in_settlement(x, z, 0.5):
		return false
	if not _can_place(x, z, r, _item_pts):
		return false
	if not _can_place(x, z, 1.40, _tree_pts):
		return false
	if not _can_place_rock(x, z, 0.9):
		return false
	if not _can_place(x, z, r, _shrub_pts):
		return false
	return true

## 登记一个已落地的物资/采集物占用点（供后续 _spot_ok 避让）。
func _claim_item(x: float, z: float) -> void:
	_item_pts.append(Vector3(x, 0.0, z))

func _lakeside_palms() -> void:
	# 河岸棕榈（w2 里映射为 w2_tree_young）：沿岸线疏种，给出"河道有下游感"的竖向剪
	var n := 18
	for i in range(n):
		var x := rng.randf_range(-90.0, 90.0)
		var side_z: float = _river_zc(x) + (RIVER_HALF if rng.randf() < 0.5 else -RIVER_HALF)
		var z := side_z + rng.randf_range(-2.6, 2.6)
		var h := ground_h(x, z)
		if h < WATER_Y + 0.10 or h > WATER_Y + 2.6:
			continue
		if _in_settlement(x, z, 5.0) or _in_poi(x, z, 3.0):
			continue
		if not _can_place(x, z, 1.0, _fungus_pts):
			continue
		if not _can_place(x, z, 1.2, _item_pts):
			continue
		_spawn_model("trees/palm", x, _tree_y(x, z, 0.5), z,
			rng.randf_range(0.8, 1.15), true, 0.35)

## 绿洲棕榈按区块落位：中心区块一次把 1.2–1.5r 的岸环种满；
## 不放进全局 scatter，避免和区块重建各长一棵。
func _build_oasis_palm_ring(rect: Rect2) -> void:
	for s0 in _terrain_spots:
		if String(s0.get("kind", "")) != "oasis":
			continue
		var center: Vector2 = s0["p"]
		var rad := float(s0.get("r", 12.0))
		var wy := float(s0.get("wy", WATER_Y))
		var made := 0
		for i in range(16):
			if made >= 6:
				break
			var a := TAU * float(i) / 16.0 + 0.37
			var d := rad * (1.18 + 0.50 * fmod(float(i * 37 % 17) / 17.0, 1.0))
			var x := center.x + cos(a) * d
			var z := center.y + sin(a) * d
			if not rect.has_point(Vector2(x, z)):
				continue
			var h := ground_h(x, z)
			if h < wy + 0.10 or _is_water(x, z):
				continue
			if _slope_deg(x, z) > 22.0:
				continue
			if _in_settlement(x, z, 2.0) or _in_poi(x, z, 1.0):
				continue
			if not _can_place(x, z, 1.65, _tree_pts):
				continue
			var sc := 0.80 + 0.32 * fmod(float(i * 53 % 13) / 13.0, 1.0)
			_spawn_model("trees/palm", x, _tree_y(x, z, 0.5), z, sc,
				true, 0.45, {"biome": "lake"}, false)
			made += 1
		# 沙洲上的近景：一株矮棕榈 + 三丛芦苇 + 一块落脚石。
		# 不靠 rng，岛心固定，重建区块不会改变构图。
		if s0.has("isle"):
			var isle: Vector2 = s0["isle"]
			if rect.has_point(isle):
				_build_oasis_island(isle, wy)

func _build_oasis_island(isle: Vector2, wy: float) -> void:
	var h := ground_h(isle.x, isle.y)
	if h < wy + 0.20:
		return
	if _can_place(isle.x, isle.y, 1.25, _tree_pts):
		_spawn_model("trees/palm", isle.x, _tree_y(isle.x, isle.y, 0.55), isle.y,
			0.74, true, 0.42, {"biome": "lake"}, false)
	# 用户口径：绿洲不加岩石；沙洲上只留棕榈与芦苇。
	for k in range(3):
		var a := 2.15 + float(k) * 1.55
		var rp := isle + Vector2(cos(a), sin(a)) * 2.30
		if _is_water(rp.x, rp.y):
			continue
		_spawn_model("water/reeds_green", rp.x, ground_h(rp.x, rp.y) - 0.02, rp.y,
			1.25, false, 0.0)

# 岩层露头：在岩带显眼处成组摆放，强化地质叙事
# ================================================================ 岩群地貌（wild2）
# 打磨方向「岩群地貌」：岩不再是均匀撒的小石头，而是分三档尺度——
#   ① 巨石阵：一圈立石 + 中央祭石，尺度 1.6~2.4，是地图上的"地标"
#   ② 峡口：两排岩壁夹出一道窄口，暗示可通行/不可通行
#   ③ 孤石：单块大岩，尺度 1.3~1.8，零散点缀
# 每一处都先找"合适的地"再摆：不在水里、不在陡崖上、彼此不重叠。
func _build_rock_clusters() -> void:
	# ---- ① 巨石阵 ×3 ----
	for n in range(3):
		var spot := _find_rock_ground(26.0, 96.0)
		if spot == Vector2.ZERO:
			continue
		var cx := spot.x
		var cz := spot.y
		var count := rng.randi_range(5, 8)
		var rr := rng.randf_range(4.2, 6.4)
		var a0 := rng.randf() * TAU
		for i in range(count):
			var a := a0 + TAU * float(i) / float(count)
			var px := cx + cos(a) * rr
			var pz := cz + sin(a) * rr
			if _is_water(px, pz):
				continue
			var s2 := rng.randf_range(0.85, 1.25)
			var rk := "crystal" if (i % 3 == 0) else "boulder"
			var rk_r: float = float(ROCK_RADIUS.get(rk, 0.9)) * s2
			if _can_place(px, pz, rk_r + 0.9, _item_pts) \
					and _can_place(px, pz, rk_r + 0.8, _fungus_pts):
				_spawn_model(_rock_res(rk), px, _rock_y(rk, px, pz, s2), pz, s2, true, rk_r)
		# 中央祭石：贴脸机位仍像一堵墙，缩到 0.75–0.95，只做“环石中心略高”的地标
		var sc2 := rng.randf_range(0.75, 0.95)
		var ob_r: float = 1.4 * sc2
		if _can_place(cx, cz, ob_r + 0.9, _item_pts) \
				and _can_place(cx, cz, ob_r + 0.8, _fungus_pts):
			_spawn_model(_rock_res("obelisk"), cx, _rock_y("obelisk", cx, cz, sc2), cz,
				sc2, true, ob_r)
	# ---- ② 峡口 ×4 ----
	# 2026-11-26 停用：实拍里一排等距立石读成「布阵」，用户要求删掉。
	# 回退：range(0) 改回 range(4) 即恢复四处峡口。
	for n in range(0):
		var spot2 := _find_rock_ground(34.0, 104.0)
		if spot2 == Vector2.ZERO:
			continue
		var gx := spot2.x
		var gz := spot2.y
		var dir := rng.randf() * TAU
		var nx := -sin(dir)
		var nz := cos(dir)
		# 两侧各排 3~5 块，越靠口越矮——读起来像一道被水切开的岩壁
		for side in range(2):
			var sgn := 1.0 if side == 0 else -1.0
			var m := rng.randi_range(3, 5)
			for k in range(m):
				var t := float(k) - float(m - 1) * 0.5
				var px2 := gx + cos(dir) * t * 2.9 + nx * sgn * rng.randf_range(3.4, 5.2)
				var pz2 := gz + sin(dir) * t * 2.9 + nz * sgn * rng.randf_range(3.4, 5.2)
				if _is_water(px2, pz2):
					continue
				var s3 := rng.randf_range(0.90, 1.30) * (1.0 - absf(t) * 0.07)
				var rk3 := "wall" if k % 2 == 0 else "boulder"
				var r3: float = float(ROCK_RADIUS.get(rk3, 0.9)) * s3
				if not _can_place(px2, pz2, r3 + 0.9, _item_pts):
					continue
				if not _can_place(px2, pz2, r3 + 0.8, _fungus_pts):
					continue
				_spawn_model(_rock_res(rk3), px2, _rock_y(rk3, px2, pz2, s3), pz2, s3,
					true, r3)
	# ---- ③ 孤石 ×26 ----
	var placed := 0
	var tries := 0
	while placed < 26 and tries < 260:
		tries += 1
		var a2 := rng.randf() * TAU
		var rr2 := sqrt(rng.randf()) * 104.0
		var lx := cos(a2) * rr2
		var lz := sin(a2) * rr2
		if _is_water(lx, lz) or _slope_deg(lx, lz) > 30.0:
			continue
		var s4 := rng.randf_range(0.65, 0.95)
		var rk4: String = "boulder" if rng.randf() < 0.62 else "mossy"
		var cr4: float = float(ROCK_RADIUS.get(rk4, 0.9)) * s4
		if not _can_place_rock(lx, lz, cr4 * 1.9):
			continue
		if not _can_place(lx, lz, cr4 + 1.6, _tree_pts):
			continue
		if not _can_place(lx, lz, cr4 + 0.9, _item_pts):
			continue
		if not _can_place(lx, lz, cr4 + 0.8, _fungus_pts):
			continue
		var hnd := _spawn_model(_rock_res(rk4), lx, _rock_y(rk4, lx, lz, s4), lz, s4,
			true, cr4)
		# 轮廓微调：每块孤石给一点倾斜（≤ 7°），破掉"同一个模型转了转"的重复感
		if hnd != null:
			_apply_tilt(hnd, rng.randf_range(-0.12, 0.12), rng.randf_range(-0.12, 0.12))
			_apply_yaw(hnd, rng.randf() * TAU)
		placed += 1
	print("[world][rocks] 岩群：巨石阵/峡口/孤石 已布点 %d 块孤石" % placed)

# 找一块适合放岩群的地：远离水面、坡度平缓、离地图中心不太近
func _find_rock_ground(rmin: float, rmax: float) -> Vector2:
	for i in range(80):
		var a := rng.randf() * TAU
		var rr := rng.randf_range(rmin, rmax)
		var x := cos(a) * rr
		var z := sin(a) * rr
		if _is_water(x, z) or _is_water(x + 5.0, z) or _is_water(x - 5.0, z):
			continue
		if _is_water(x, z + 5.0) or _is_water(x, z - 5.0):
			continue
		if _slope_deg(x, z) > 22.0:
			continue
		if Vector2(x, z).length() < 18.0:
			continue
		return Vector2(x, z)
	return Vector2.ZERO

# ================================================================ 河岸细节（wild2）
# 打磨方向「河岸与浅滩」：原来岸线是一道硬边（水/陆之间什么都没有）。
# 现在沿水线铺三层：芦苇（活水边）→ 倒木与碎石（含水位附近）→ 岸上枯枝。
func _build_bank_detail() -> void:
	var reeds := 0
	var logs := 0
	var shingle := 0
	for i in range(1500):
		var x := rng.randf_range(-108.0, 108.0)
		if _is_water(x, 0.0):
			continue
		var zc := _river_zc(x)
		# 只在水线两侧 ±9 m 的带子里找
		var z := zc + rng.randf_range(-9.0, 9.0)
		var dist := absf(z - zc)          # 到河道中心的距离
		var off := dist - RIVER_HALF      # 离岸线的距离（正 = 岸上）
		if off < -0.6 or off > 8.0:
			continue
		var h := ground_h(x, z)
		# ---- 芦苇：岸线上 0.2~2.4 m，密 ----
		if off > 0.15 and off < 2.4 and rng.randf() < 0.42:
			var key := "reeds_green" if rng.randf() < 0.7 else "reeds_dry"
			var sc := rng.randf_range(0.75, 1.25)
			_spawn_model("water/" + key, x, h - 0.05, z, sc, false, 0.0)
			reeds += 1
			continue
		# ---- 倒木：岸上 1.0~6.0 m，稀疏，横躺 ----
		if off > 1.0 and off < 6.0 and rng.randf() < 0.055:
			var sc2 := rng.randf_range(0.85, 1.45)
			var hnd := _spawn_model("deadwood/log", x, h - 0.10, z, sc2, true, 0.55 * sc2)
			if hnd != null:
				_apply_yaw(hnd, rng.randf() * TAU)
				_apply_tilt(hnd, rng.randf_range(-0.05, 0.05), rng.randf_range(-0.05, 0.05))
			logs += 1
			continue
		# ---- 岸边碎石：2026-11-23 用户口径「岩石直接去掉」，岸线不再铺碎石 ----
		print("[world][bank] 河岸细节：芦苇 %d / 倒木 %d / 岸边碎石 %d" % [reeds, logs, shingle])

func _build_formations() -> void:
	for i in range(9):
		var a := rng.randf() * TAU
		var rr := sqrt(rng.randf()) * 96.0
		var cx := cos(a) * rr
		var cz := sin(a) * rr
		if _is_water(cx, cz) or Vector2(cx, cz).length() < 14.0:
			continue
		if _in_settlement(cx, cz, 6.0) or _in_poi(cx, cz, 4.0):
			continue
		var fh := ground_h(cx, cz)
		var fsite := _site(cx, cz, fh, _slope_deg(cx, cz))
		var hi_rock := fh > 24.0 or fsite.z > 0.35
		var n := rng.randi_range(3, 6)
		for k in range(n):
			var x := cx + rng.randf_range(-3.5, 3.5)
			var z := cz + rng.randf_range(-3.5, 3.5)
			if _is_water(x, z):
				continue
			var key := _weighted_pick(ROCKS_HIGH if hi_rock else ROCKS_LOW)
			var s := rng.randf_range(0.9, 1.35)
			var cr: float = float(ROCK_RADIUS.get(key, 0.8)) * s
			if _can_place_rock(x, z, cr * 1.2) \
					and _can_place(x, z, cr + 1.3, _tree_pts) \
					and _can_place(x, z, cr + 0.9, _item_pts) \
					and _can_place(x, z, cr + 0.8, _fungus_pts):
				_spawn_model(_rock_res(key), x, _rock_y(key, x, z, s), z, s, true, cr)

# 逐实例后处理（rotation.y / rotation.x·z）的安全写法# 批次模式返回的是记录字典（_b_handle），此时改记账；否则改真实节点# 两种分支都不消耗随机数，故 rng 序列与遍历顺序完全一致
func _apply_yaw(handle, yaw: float) -> void:
	if handle is Dictionary:
		(handle as Dictionary)["yaw"] = yaw
	elif handle is Node3D:
		(handle as Node3D).rotation.y = yaw

func _apply_tilt(handle, tx: float, tz: float) -> void:
	if handle is Dictionary:
		var d := handle as Dictionary
		d["tx"] = tx
		d["tz"] = tz
		# 多子网格模型：把同一倾斜套用到该模型本次放置的全部子网格记录
		# （放置点调用 _spawn_model 后立刻做后处理，故同资源末尾 N 条即本次放置N 个子网格
		var parts: Array = _b_templates.get(String(d.get("src", "")), [])
		if parts.size() > 1:
			for pi in range(parts.size() - 1):
				var key: String = parts[pi]["key"]
				var recs: Array = _b_batches.get(key, [])
				var m := recs.size() - 1
				if m < 0:
					continue
				var rec: Dictionary = recs[m]
				rec["tx"] = tx
				rec["tz"] = tz
	elif handle is Node3D:
		var n := handle as Node3D
		n.rotation.x = tx
		n.rotation.z = tz

## 单个资源键的实测三角数（按批量模板的子网格累加，结果缓存）。
## 只服务验收计数日志，不参与生成；同一个资源键全生命周期只算一次。
func _res_tri_count(res: String) -> int:
	if _tri_cache.has(res):
		return int(_tri_cache[res])
	var n := 0
	for p in _b_templates.get(res, []):
		var m: Mesh = p.get("mesh")
		if m == null:
			continue
		for si in range(m.get_surface_count()):
			var arr := m.surface_get_arrays(si)
			if arr.is_empty():
				continue
			var idx = arr[Mesh.ARRAY_INDEX]
			if idx != null and (idx as PackedInt32Array).size() > 0:
				n += (idx as PackedInt32Array).size() / 3
			else:
				var vs = arr[Mesh.ARRAY_VERTEX]
				if vs != null:
					n += (vs as PackedVector3Array).size() / 3
	_tri_cache[res] = n
	return n

func _batchable(res: String) -> bool:
	if not _b_batch or not _b_enabled:
		return false
	var kind := res.split("/")[0]
	if not _b_only.is_empty():
		return _b_only.has(kind)
	return BATCH_KINDS.has(kind)

# 放置一个（无碰撞体、可批量的）模型：不开场景实例，只把「每种网+ 该实例变换# 记账，最后按网格合并成一MultiMesh# 记账粒度*子网mesh**：GLB 资源里各子网格的材质/顶点色互不相同，混进同一# MultiMesh 会塌成一份材颜色回归；按 mesh 分组则逐网格保持原样# rng 口径：yaw 在一个模型上**只抽一*（与逐实例路径一致），再套到它的每个子网格
func _spawn_batched(res: String, x: float, y: float, z: float, s: float, meta: Dictionary = {},
		inst_col: Color = Color(0, 0, 0, 0), xz_mul: float = 1.0,
		yaw_in: float = -1.0) -> bool:
	var parts: Array = _b_templates.get(res, [])
	if parts.is_empty():
		return false
	# 草地色板：所有草种入口都必须带簇色。有几条老路径（山坡/边缘/远景）不传 inst_col，
	# 默认透明会让同一簇里混进一条 Color(0,0,0,0)，簇色一致性就断了。
	if _grass_pal and inst_col.a < 0.999 and _is_pal_grass(res):
		# 与主路径同一档剪影压深：meadow/坡边等不带色的入口不能更亮。
		var cc := _cluster_col(x, z)
		inst_col = Color(cc.r * GRASS_TUFT_TINT.r, cc.g * GRASS_TUFT_TINT.g,
				cc.b * GRASS_TUFT_TINT.b, 1.0)
	if not meta.is_empty():
		_signal_interactable(res, Vector3(x, y, z), meta)
	var scale := Vector3(s * xz_mul, s, s * xz_mul)
	# yaw_in < 0 = 老行为（消耗全局 rng）；缝草传自己的 rng，避免动到其它植被的抽样序列。
	var yaw := rng.randf() * TAU if yaw_in < 0.0 else yaw_in
	for part in parts:
		var key: String = part["key"]
		if not _b_batches.has(key):
			_b_batches[key] = []
			_b_meshes[key] = part["mesh"]
		var rec := {
			"p": Vector3(x, y, z),
			"s": scale,
			"yaw": yaw,
			"tx": 0.0,
			"tz": 0.0,
			"local": part["local"],
			"src": res,
		}
		# 逐实例色（K10 沿缝深色草）：只在需要时写，没写的老路径继续走白色默认值。
		# a == 1 走 INSTANCE_CUSTOM（色板绝对色，不进 COLOR 相乘，见 grass shader abs_pal）。
		if inst_col.a >= 0.999:
			rec["cd"] = inst_col
		elif inst_col.a > 0.0:
			rec["col"] = inst_col
		# 可交互物将来要能meta 反查实例；批次内实例没有独立节点
		# 故把 meta 挂在记录上（本轮只存不用，不影响生成结果）
		if not meta.is_empty():
			rec["meta"] = meta.duplicate()
		(_b_batches[key] as Array).append(rec)

		# 句柄指向最后一条记录：调用方随后的 _apply_yaw/_apply_tilt 落到这一条上
		# 同一模型有多个子网格时，yaw 已在上面统一写好，倾斜也会逐个套用（见 _apply_tilt 注释）
		_b_handle = rec
	return true

# 收集完成 每种网格各建 1 MultiMeshInstance3D# 组合顺序与逐实例路径严格一致：T * R_y * R_x * R_z * S（Godot rotation 赋# 会按 YXZ 顺序重算 basis）——见 dump_instances.gd 的展开比较#
# 分帧：创430+ MultiMesh 节点是同CPU（实测单41ms，直接变成一# settle_max_frame_ms 尖峰）。这里用同一_budget_us 预算，超了就 await 一帧# **只改变节点「何时」被加进树，不改变任何节点的创建顺序与内*——同一 seed # 场景树逐行 dump IDENTICAL（见 cmp_dumps.py seed 校验）# 同步路径（_in_async=false，含 --selftest / --sync-gen）行为与改前逐字节相同：
# 函数体一路执行到 return，yield 判据恒假
func _flush_batches() -> void:
	if _in_async:
		_in_batch = true
	await _flush_batches_impl()
	_in_batch = false

func _flush_batches_impl() -> void:
	if not has_meta("_hook_logged"):
		set_meta("_hook_logged", true)
		print("[BATCHHOOK] _flush_batches_impl 首次进入")
	if _b_batches.is_empty() and _shadow_pending.is_empty():
		return
	var t0 := Time.get_ticks_msec()
	var mmi_before := _b_mmi
	var bucket_total := 0
	# mesh 资源路径排序：Node 顺序稳定可复现（原路径的节点顺序即放置顺序）
	var keys := _b_batches.keys()
	keys.sort()
	var root: Node3D = Node3D.new()
	root.name = "BatchMerged"
	_world_add(root)
	var overflow := 0
	# 分帧粒度补充（第十一批）：原预算检查只在「桶与桶之间」，单个 key 	# recs 扫描865 MultiMesh 节点的创建仍可能挤进同一帧（实测 batch_flush
	# 单帧 14575 ms 尖峰）。这里再加两层让出：①recs 扫描2048 条查预算
	# ②每入树 nodes_per_slice 个节点就 await 一帧（键级让出实测只触1 次，
	# 因为 key 只有几十个，粒度太粗）。两者都把节点入树摊到多帧
	# 只改变「何时」入树，不改变创建顺序与内容（同 seed 的树 dump IDENTICAL）；
	# 同步路径（_in_async=false）判据恒假，行为与改前逐字节相同
	var nodes_per_slice := 64
	var nodes_added := 0
	var key_i := 0
	var slice_us := Time.get_ticks_usec()
	var flush_slices := 0
	for key in keys:
		var recs: Array = _b_batches[key]
		if recs.is_empty():
			continue
		var mesh: Mesh = _b_meshes[key]
		if mesh == null:
			continue
		recs = _filter_source_recs(recs)
		if recs.is_empty():
			continue
		# ---- 分块：同一网格的实例按空间网格分组，每块一MultiMeshInstance3D ----
		# 目的：整图一MultiMesh AABB 覆盖整个世界 视锥剔除失效、屏外实例照样提交
		# 每块用贴紧该块实例范围的 custom_aabb，让剔除重新按块生效
		var chunk := maxf(mm_chunk, 1.0)
		var buckets := {}
		var scan_n := 0
		for rec in recs:
			var p: Vector3 = rec["p"]
			var ck := Vector2i(int(floor(p.x / chunk)), int(floor(p.z / chunk)))
			if not buckets.has(ck):
				buckets[ck] = []
			(buckets[ck] as Array).append(rec)
			# recs（草/地毯可达数千条）也要让出：每 2048 条查一次预
			scan_n += 1
			if _in_async and (scan_n & 2047) == 0 \
					and (Time.get_ticks_usec() - slice_us) >= _budget_us:
				await get_tree().process_frame
				slice_us = Time.get_ticks_usec()
				flush_slices += 1
				_budget_frames += 1
				_batch_slices += 1
		var cks := buckets.keys()
		cks.sort()
		var slice_start := Time.get_ticks_usec()
		for ck in cks:
			if _in_async and (Time.get_ticks_usec() - slice_start) >= _budget_us:
				await get_tree().process_frame
				slice_start = Time.get_ticks_usec()
				_budget_frames += 1
				_batch_slices += 1
			var group: Array = buckets[ck]
			if group.size() < mm_min:
				# 小桶：退回逐实例节点（省下几乎空转MultiMesh，剔除粒度也最细）
				for rec in group:
					_add_plain_instance(mesh, rec, root)
					overflow += 1
					_b_plain += 1
					_b_stat["%s@%d,%d#plain%d" % [key, ck.x, ck.y, overflow]] = {"nodes": 1, "instances": 1}
					nodes_added += 1
					if _in_async and nodes_added >= nodes_per_slice:
						await get_tree().process_frame
						nodes_added = 0
						slice_us = Time.get_ticks_usec()
						flush_slices += 1
						_budget_frames += 1
						_batch_slices += 1
				continue
			var has_col := false
			var has_cd := false
			for _gc in group:
				if (_gc as Dictionary).has("col"):
					has_col = true
				if (_gc as Dictionary).has("cd"):
					has_cd = true
				if has_col and has_cd:
					break
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = mesh
			# use_colors / use_custom_data 必须在 instance_count 之前设：之后再改不生效。
			# 2026-12-02：整图路径补上 use_custom_data（与 _flush_chunk_batches 同口径），
			# 否则草在这条路径上拿不到逐实例色板色，近景/远景两档还会色不一致。
			mm.use_colors = has_col
			mm.use_custom_data = has_cd
			mm.instance_count = group.size()
			var box := AABB()
			# 只读旁路：headless MultiMesh 实例变换存在 RenderingServer，读回来identity
			# 外部校验脚本因此拿不到真值。这里把「与写进 multimesh 的同一份」变换另存一份，
			# 仅供导出/比对（引擎侧不读，运行时为零开销；本字典不改变任何生成行为）
			var dump_xf: Array = []
			for i in range(group.size()):
				var xf := _batch_transform(group[i])
				mm.set_instance_transform(i, xf)
				if has_col:
					mm.set_instance_color(i, (group[i] as Dictionary).get("col", Color.WHITE))
				if has_cd:
					mm.set_instance_custom_data(i, (group[i] as Dictionary).get("cd", Color(0, 0, 0, 0)))
				dump_xf.append(xf)
				if i == 0:
					box = AABB(xf.origin, Vector3.ZERO)
				else:
					box = box.expand(xf.origin)
			_batch_dump_xf[mm.get_instance_id()] = dump_xf
			box = box.grow(2.5)
			var gnode: GeometryInstance3D
			if _b_mi_gi:
				var gi := MeshInstance3D.new()
				gi.mesh = mesh
				gi.multimesh = mm
				gnode = gi
			else:
				var mmi := MultiMeshInstance3D.new()
				mmi.multimesh = mm
				if not _b_no_mmi_name:
					mmi.name = String(key).get_file().replace(":", "_")
				gnode = mmi
			gnode.custom_aabb = box
			# 阴影：与逐实MeshInstance3D 的默认值一致（GLOBALS，满配）
			# 地毯/落叶不投阴影：几千丛小物体在 80 m 阴影图里几乎看不到，
			# 却要把整shadow pass 的几何再提交一遍（实测这是最大的单笔开销）
			# 2026-12-07：蕨/灌木/花丛也归入「不投影」。它们的叶影在 1 m 阴影图上
			# 只有 1~2 px，随风摆逐帧在阴影贴图里跳；用户看到的就是「地上的影子在闪」。
			var is_low: bool = String(key).begins_with("grass/") or String(key).begins_with("carpet/") \
					or String(key).begins_with("card/") or String(key).begins_with("ferns/") \
					or String(key).begins_with("shrub/") or String(key).begins_with("shrubs/")
			gnode.cast_shadow = (GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if is_low
					else GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
			# T-009 V-C：植被（草/地被/蕨/灌木）的距离淡出一律删除——远近必须同一解。
			# 只保留非植被小件（枯木/采集/碎石）的淡出，它们不属于植被层。
			var fade_end := 0.0
			if String(key).begins_with("deadwood/") or String(key).begins_with("harvest/"):
				fade_end = 80.0
			elif String(key).begins_with("rocks/pebble") or String(key).begins_with("rocks/rubble") \
					or String(key).begins_with("rocks/shale") or String(key).begins_with("rocks/cobble"):
				fade_end = 95.0
			if fade_end > 0.0:
				gnode.visibility_range_end = fade_end
				gnode.visibility_range_end_margin = 8.0
				gnode.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			# 草 LOD（与 _flush_chunk_batches 同一口径，两条通道不许分叉）
			var key_base := String(key).get_slice("#", 0)
			var far_gnode: MultiMeshInstance3D = null
			if _grass_lod_key(key_base):
				_set_grass_near_lod(gnode)
				far_gnode = _make_grass_lod_node(key_base, group, mesh, box,
						has_col, has_cd)
			if key_base == "grass/lod":
				gnode.set_meta(&"grass_far_only", true)
			_batch_dump_node[gnode.get_instance_id()] = mm.get_instance_id()
			root.add_child(gnode)
			if far_gnode != null:
				root.add_child(far_gnode)
			# 接触阴影（A 项）：同一批实例再建一张贴地阴影片（只对树/石/灌/蕨/枯木/采集）
			if _shadow_key_ok(String(key)):
				_add_shadow_batch(String(key), group, root)
				_shadow_instances += group.size()
			_b_mmi += 1
			_b_mmi_instances += group.size()
			_b_stat["%s@%d,%d" % [key, ck.x, ck.y]] = {"nodes": 1, "instances": group.size()}
			# 按「已入树节点数」摊帧：865 MultiMesh 若集中在同一帧创+ 首次上传
			# 该帧会突刺到 ~175 ms（实测）。每 nodes_per_slice 个节点让出一帧，
			# 让每帧只首次上传一小批（同步路_in_async=false 时判据恒假，行为不变）
			nodes_added += 1
			if _in_async and nodes_added >= nodes_per_slice:
				await get_tree().process_frame
				nodes_added = 0
				slice_us = Time.get_ticks_usec()
				flush_slices += 1
				_budget_frames += 1
				_batch_slices += 1
		# 兜底让出：换 key 时若已超预算就交一帧（节点级摊帧见上面两处入树点）
		key_i += 1
		if _in_async and (Time.get_ticks_usec() - slice_us) >= _budget_us:
			await get_tree().process_frame
			slice_us = Time.get_ticks_usec()
			flush_slices += 1
			_budget_frames += 1
			_batch_slices += 1
	# 逐实例路径（树/石）的接触阴影：按类别各合成一张 MultiMesh（不逐物体加节点）
	var shadow_keys := _shadow_pending.keys()
	shadow_keys.sort()
	for sk in shadow_keys:
		_build_shadow_mmi(_shadow_pending[sk], root, String(sk))
	_shadow_pending.clear()
	_b_batches.clear()
	_b_meshes.clear()
	print("[world][batch] 合计 %d MultiMeshInstance3D（chunk=%.0fm, min=%d），小桶退回逐实%d 个；耗时 +%dms（让%d 帧）"
		% [_b_mmi, mm_chunk, mm_min, overflow, Time.get_ticks_msec() - t0, flush_slices])
	print("[world][batchdbg] in_async=%s keys=%d 本次新增节点=%d %d 让出=%d batch_slices=%d budget_frames=%d"
		% [str(_in_async), keys.size(), _b_mmi - mmi_before, bucket_total, flush_slices, _batch_slices, _budget_frames])

# 小桶退回逐实例：_spawn_model MeshInstance3D 路径同构（材质已预修好，无需再修
func _add_plain_instance(mesh: Mesh, rec: Dictionary, root: Node3D) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.transform = _batch_transform(rec)
	root.add_child(mi)

# 只读访问器：给工程外导出脚本用（headless 下从 MultiMesh 读不回真值）# 传「承MultiMesh 的节点」的 instance_id：内部先查节点→MultiMesh 映射# 再取MultiMesh 的实例变换表。不参与生成逻辑，不影响世界
static func get_batch_dump_by_node(node_id: int) -> Array:
	var mm_id = _batch_dump_node.get(node_id)
	if mm_id == null:
		return []
	return _batch_dump_xf.get(mm_id, [])

static func get_batch_dump(mesh_id: int) -> Array:
	return _batch_dump_xf.get(mesh_id, [])

# ---- 「可交互物」分类标注钩子（本轮只标注，不创建交互节点、不接输入）------------
# 把调用方给的 meta 写进节点（将来查交互物可直接 has_meta/get_meta，不必硬编码路径），
# 并按 meta["interactable"] 决定是否interactable_spawned。meta 为空时零开销
func _apply_meta(inst: Node3D, meta: Dictionary) -> void:
	if meta.is_empty():
		return
	for k in meta:
		inst.set_meta(k, meta[k])
	if bool(meta.get("interactable", false)):
		interactable_spawned.emit(String(meta.get("res", "")), inst.position, meta)

func _signal_interactable(res: String, pos: Vector3, meta: Dictionary) -> void:
	if bool(meta.get("interactable", false)):
		interactable_spawned.emit(res, pos, meta)

# 把篝火玩法挂到已实例化的 props/campfire 节点上（F2）。
# 与 _attach_harvestable 同套路：玩法是子节点，视觉仍是 props 的 GLB。
# 与采集物不同的地方：篝火的"可交互"不是随机的，**每一座都该能点**——
# 若某座没挂上，夜里就有一个点不着火的黑洞，所以这里不静默。
func _attach_campfire(inst: Node3D, s: float) -> void:
	if inst == null:
		push_warning("[world][campfire] 篝火未能实例化（资源缺失或走了批量通道）")
		return
	var cf = CAMPFIRE.new()
	cf.name = "Campfire"
	# setup 必须在 add_child 之前：进树即 _ready()，_ready 会按 prompt/max_distance
	# 建灯和粒子；先 setup 才不会先用默认值建一遍再纠正。
	cf.setup({}, s)
	inst.add_child(cf)

# ---- 采集物两态取件（步骤 3 的硬前置）----------------------------------------
# QUAD_ALIAS 里 full/depleted 目前共用同一 .glb，但换件通道必须先具备
# 「按资源键取一份 mesh」的能力，否则步骤 5 做出专用件也接不上。
# 采集点全图数百个，逐点 instantiate 会白烧生成预算，故每键只取一次并缓存。
var _state_mesh_cache := {}

## harvest/<kind>_full <-> harvest/<kind>_depleted。
## 没有 _full/_depleted 后缀的资源（fiber 借 grass/meadow_*、clay 借 patch/dirt）
## 两态就是同一份，返回 [res, res]，让 harvestable 走缩放兜底。
func _state_res_pair(res: String) -> Array:
	if res.ends_with("_full"):
		return [res, res.trim_suffix("_full") + "_depleted"]
	if res.ends_with("_depleted"):
		return [res.trim_suffix("_depleted") + "_full", res]
	return [res, res]

## 按资源键取「根下第一个 MeshInstance3D 的 mesh」；取不到返回 null（调用方兜底）。
## 顶点色修正必须在这里做：这份 mesh 是独立 instantiate 出来的，没走过
## _fix_vcol_materials，不修就会在换件那一刻整件发白。
func _state_mesh(res: String) -> Mesh:
	if _state_mesh_cache.has(res):
		return _state_mesh_cache[res]
	var ps := scene_for(res)
	var mesh: Mesh = null
	if ps != null:
		var inst := ps.instantiate()
		mesh = _first_mesh(inst)
		inst.free()
	if mesh != null:
		_fix_mesh_vcol(mesh, res)
	_state_mesh_cache[res] = mesh
	return mesh

func _first_mesh(n: Node) -> Mesh:
	if n is MeshInstance3D:
		return (n as MeshInstance3D).mesh
	for c in n.get_children():
		var m := _first_mesh(c)
		if m != null:
			return m
	return null

# 把采集玩法挂到已实例化的 harvest 节点上。
# 只处理「逐实例」路径（_spawn_model 返回节点）；返回 null 说明它走了批量通道或
# 资源缺失——采集物不在 BATCH_KINDS 里，正常不会发生，真发生了也**不静默**：
# 那是玩法整类失效，必须能在日志里看见。
func _attach_harvestable(inst: Node3D, meta: Dictionary, res: String, s: float) -> void:
	if inst == null:
		push_warning("[world][harvest] 采集物未能实例化（走批量或资源缺失）：%s" % res)
		return
	# 满/空两态都挂玩法。
	# 原设计只给 "_full" 挂、"_depleted" 当纯摆设，但两态在 QUAD_ALIAS 里映射到
	# 同一份 w2_shrub，视觉上根本分不出——于是 35% 的采集点成了永远采不到的死节点。
	# 现在改成：生成时是空态就先空着，到点自己长回来（等于开局错峰）。
	var h = HARVESTABLE.new()
	h.name = "Harvestable"
	# setup 必须在 add_child 之前：一旦进树，_ready() 立刻跑，
	# 它会按当时的 _full / yield_kind 建命中体并套用缩放；先 setup 才不会
	# 拿默认值（berries / 满）先做一遍再纠正。
	# 两态网格由这里解析后传入：harvestable 不该反向依赖生成器（它只认 mesh）。
	# 两态共用同一文件时 _state_mesh 返回同一 Mesh 资源，harvestable 据此走缩放兜底。
	var pair := _state_res_pair(res)
	h.setup(meta, res, s, _state_mesh(pair[0]), _state_mesh(pair[1]))
	inst.add_child(h)
	# 存档/查询日后按 res 找回节点（父实例只有 position，没有资源名）
	h.set_meta(&"res", String(res))

func _batch_transform(rec: Dictionary) -> Transform3D:
	# 与逐实例路径严格同构：T(x,y,z) · R(YXZ: yaw→x→z) · S(等比) · Local(子网格局部变
	# （Godot Node3D.rotation.y/x/z 赋值即YXZ 顺序重算 basis
	var sv: Vector3 = rec["s"]
	var b := Basis.from_euler(
		Vector3(float(rec["tx"]), float(rec["yaw"]), float(rec["tz"])), EULER_ORDER_YXZ)
	b = Basis(b.x * sv.x, b.y * sv.y, b.z * sv.z)
	var xf := Transform3D(b, rec["p"] as Vector3)
	var local: Transform3D = rec["local"]
	return xf * local

# 计数口径说明：MultiMesh 内的实例 find_children 数不到，故显式打印真实放置数# 避免「数字好看但其实没验」。改动前的口径是「MeshInstance3D 节点数」，
# 改动后同一批内容变成「MultiMeshInstance3D 节点+ multimesh.instance_count 之和」# 计数口径（改动后，务必如实）#   rendered_nodes = 逐实MeshInstance3D + MultiMeshInstance3D 节点数（find_children 数得到）
#   placed_instances = 逐实例放置数 + MultiMesh 内部实例数（find_children **数不*# 改动rendered_nodes == placed_instances（全逐实例）；批量化只减rendered_nodes# placed_instances 必须与改动前逐实例计数相同——这才是「没有偷偷少放东西」的证据
func _report_batches() -> void:
	if _b_stat.is_empty():
		return
	var nodes := 0
	var instances := 0
	for k in _b_stat:
		var r: Dictionary = _b_stat[k]
		nodes += int(r["nodes"])
		instances += int(r["instances"])
	print("[world][batch] 批量通道：MultiMeshInstance3D节点=%d（内含实例%d），"
		% [_b_mmi, _b_mmi_instances],
		"不足 mm_min=%d 退回逐实例节点%d个；"
		% [mm_min, _b_plain],
		"计数口径：rendered_nodes=%d（find_children 可见），placed_instances=%d（含 MultiMesh 内部"
		% [nodes + _b_plain, instances + _b_plain],
		"find_children 数不到；改动前两者相等")

# ---------------------------------------------------------------- 覆盖率探针
# 只给实机样板区测量用（_shot_sample_area.gd 打开开关）：把每次成功生成的地被/石
# 记录成 [res, x, z, s]，事后在 1 m 网格上做足迹落格，算裸土/草/灌木占比。
# 默认关闭，运行时零开销（一次 bool 判断）。
var _cov_on := false
var _cov: Array = []

# ---------------------------------------------------------------- 草 LOD
## 远景低模材质缓存：qt_grass_lod 只有绿草顶点色，材质必须复用**近景**那份
## （绿/枯/雪三族各一套），否则枯草远看会变绿。按近景资源键缓存，最多 6 份。
var _grass_far_meshes := {}

func _grass_far_mesh(key: String, near_mat: Material) -> Mesh:
	if _grass_far_meshes.has(key):
		return _grass_far_meshes[key]
	var tmpl: Array = _b_templates.get("grass/lod", [])
	if tmpl.is_empty():
		return null
	var src: Mesh = (tmpl[0] as Dictionary).get("mesh")
	if src == null:
		return null
	var m: Mesh = (src as Mesh).duplicate()
	if near_mat != null:
		for si in range(m.get_surface_count()):
			m.surface_set_material(si, near_mat)
	_grass_far_meshes[key] = m
	return m


## 近景草节点：到 GRASS_LOD_NEAR 为止，最后 8 m dither 淡出。
func _set_grass_near_lod(gnode: GeometryInstance3D) -> void:
	gnode.visibility_range_end = GRASS_LOD_NEAR
	gnode.visibility_range_end_margin = 8.0
	gnode.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF


## 一批近景草实例的远景替身：位置/朝向/逐实例色照抄，只换 56 tri 的低模网格。
## 远景从 GRASS_LOD_NEAR 起完全接管（近景此时已淡到 0），到 GRASS_LOD_FAR 外剔除。
func _make_grass_lod_node(key: String, group: Array, mesh: Mesh, box: AABB,
		has_col: bool, has_cd: bool) -> MultiMeshInstance3D:
	var far: Mesh = _grass_far_mesh(key, mesh.surface_get_material(0))
	if far == null:
		return null
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = far
	mm.use_colors = has_col
	mm.use_custom_data = has_cd
	mm.instance_count = group.size()
	for i in range(group.size()):
		var rec: Dictionary = group[i]
		mm.set_instance_transform(i, _batch_transform(rec))
		if has_col:
			mm.set_instance_color(i, rec.get("col", Color.WHITE))
		if has_cd:
			mm.set_instance_custom_data(i, rec.get("cd", Color(0, 0, 0, 0)))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.custom_aabb = box
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# 从「近景开始 dither 淡出」的那一米接管，避免近景淡出带里没有远景兜底
	#（那 8 m 会变成抖动的半透明噪点）。
	mmi.visibility_range_begin = GRASS_LOD_NEAR if _old_lod_gap else GRASS_LOD_NEAR - 8.0
	mmi.visibility_range_begin_margin = 0.0
	mmi.visibility_range_end = GRASS_LOD_FAR
	mmi.visibility_range_end_margin = 16.0
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	if not _b_no_mmi_name:
		mmi.name = String(key).get_file().replace(":", "_") + "_far"
	return mmi


## 这个资源键是否吃草 LOD（缝草是地形补丁、远景草本身就是低模，都要跳过）。
func _grass_lod_key(key: String) -> bool:
	if not String(key).begins_with("grass/"):
		return false
	# meadow_* 是 1.1 m 的高草补丁，换成 0.19 m 的远景草会在 55 m 处「塌一下」，
	# 保持原样（它们只在全细节区块内，数量很少）。
	if String(key).begins_with("grass/seam3d") or String(key) == "grass/lod" \
			or String(key) == "grass/lawn" \
			or String(key).begins_with("grass/meadow_"):
		return false
	return true


## 树冠 LOD：按资源表里的距离套 visibility_range。
## 近景 GT_Near 与远景 GT_Far 在过渡带交叉淡出；远景完全接替后近景被剔除。
## 没有配套远景件的树种不在表里，原样保持单节点（不会误隐藏）。
func _apply_tree_visibility(res: String, mi: MeshInstance3D) -> void:
	var key := String(QUAD_ALIAS.get(res, ""))
	var rng: Array = TREE_LOD_RANGE.get(key, [])
	if not _tree_lod or rng.is_empty():
		if String(mi.name) == "GT_Far":
			mi.visible = false
		return
	var near_end := float(rng[0])
	var near_margin := minf(float(rng[1]), 8.0)
	var far_end := float(rng[2])
	var far_margin := float(rng[3])
	match String(mi.name):
		"GT_Near":
			# 近景在阈值前 8 m 内 dither 淡出；远景此时已在后面完全不透明。
			mi.visibility_range_end = near_end
			mi.visibility_range_end_margin = near_margin
			mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		"GT_Far":
			# 远景从「近景开始淡出」的那一米就接管：两者之间不留空档。
			# 2026-12-06 修正：原来远景从 near_end 才出现，near_end-8~near_end 这 8 m 里
			# 只有正在 dither 的近景、没有远景兜底，远树会变成一团抖动的半透明噪点
			#（玩家反馈的「远处一直闪」）。远景不做淡入，它被未淡完的近景挡着。
			mi.visibility_range_begin = near_end if _old_lod_gap else near_end - near_margin
			mi.visibility_range_begin_margin = 0.0
			mi.visibility_range_end = far_end
			mi.visibility_range_end_margin = far_margin
			mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED

func _spawn_model(res: String, x: float, y: float, z: float, s: float,
		collide: bool, col_r: float, meta: Dictionary = {},
		allow_batch: bool = true, inst_col: Color = Color(0, 0, 0, 0),
		xz_mul: float = 1.0, yaw: float = -1.0) -> Node3D:
	# 2026-11-23 用户口径：绿洲不加岩石。所有 rocks/ 入口在 2.8r 内统一挡掉，
	# 不依赖某一条散布分支自己记得判。
	if res.begins_with("rocks/") and not _oasis_at(x, z, 2.8).is_empty():
		return null
	# 低多边形净地：patch/* 是贴地圆片（苔/土/砾），在干净草面上读成浅色拼板，
	# 统一在入口挡掉，不再逐条散布分支各写一次。回退：--clean-ground=0。
	if _clean_ground and res.begins_with("patch/"):
		return null
	if not _pf_on:
		return _spawn_model_impl(res, x, y, z, s, collide, col_r, meta,
			allow_batch, inst_col, xz_mul, yaw)
	var t := Time.get_ticks_usec()
	var r := _spawn_model_impl(res, x, y, z, s, collide, col_r, meta,
		allow_batch, inst_col, xz_mul, yaw)
	_pf_sub["spawn"] = int(_pf_sub["spawn"]) + (Time.get_ticks_usec() - t)
	return r


func _spawn_model_impl(res: String, x: float, y: float, z: float, s: float,
		collide: bool, col_r: float, meta: Dictionary = {},
		allow_batch: bool = true, inst_col: Color = Color(0, 0, 0, 0),
		xz_mul: float = 1.0, yaw: float = -1.0) -> Node3D:
	_diag_spawn += 1
	# 轴心归零补偿（G7）：GLB 的 bbox.min.y 已烘成 0，原来的几何埋深搬到这里。
	var pv := float(PIVOT_OFFSET.get(String(QUAD_ALIAS.get(res, "")), 0.0))
	if pv != 0.0:
		y += pv * s
	# 设计地面线对齐（2026-11-08）：轴心不在可见地面线上的资产，把那条线压到地面。
	var gy := float(TREE_GROUND_Y.get(String(QUAD_ALIAS.get(res, "")), 0.0))
	if gy != 0.0:
		y -= gy * s
	var ps: PackedScene = _scenes.get(res)
	if ps == null:
		_missing[res] = int(_missing.get(res, 0)) + 1
		return null
	if _cov_on:
		_cov.append([res, x, z, s])

	# 无碰撞体的散布物走批次收集：不开场景实例、不 add_child（draw call 的主要来源）
	# allow_batch=false 是为「要被捡起来的东西」留的：MultiMesh 里没有节点，
	# 挂不了 item_pickup.gd，也拿不到父节点去销毁——真按批处理了，
	# 地上那堆树枝会变成「看得见、点不动、永远在」的死物。
	if allow_batch and not collide and _batchable(res) and _spawn_batched(res, x, y, z, s, meta, inst_col, xz_mul):
		_counts[res.split("/")[0]] = int(_counts.get(res.split("/")[0], 0)) + 1
		var bnm := res.split("/")[1]
		if bnm.ends_with("_a") or bnm.ends_with("_b") or bnm.ends_with("_c"):
			_ruin_used[bnm] = int(_ruin_used.get(bnm, 0)) + 1
		return null
	_b_handle = null
	var inst: Node3D = ps.instantiate()
	inst.position = Vector3(x, y, z)
	inst.rotation.y = rng.randf() * TAU if yaw < 0.0 else yaw
	# xz_mul < 1 = 只长高、不加宽（xz_mul 默认 1 时行为与原来逐位一致）
	inst.scale = Vector3(s * xz_mul, s, s * xz_mul)
	# 基部横移补偿（AUDIT-03）：只挪网格子节点，不挪实例本身——碰撞体是实例的子级，
	# 挪实例会把碰撞体一起带走，等于把 1.06 m 的错位换个方向再犯一次。
	var pv_xz: Vector2 = PIVOT_XZ.get(String(QUAD_ALIAS.get(res, "")), Vector2.ZERO)
	if pv_xz != Vector2.ZERO:
		var shift := Vector3(pv_xz.x, 0.0, pv_xz.y)
		for _mc in inst.get_children():
			if _mc is MeshInstance3D:
				(_mc as MeshInstance3D).position += shift
	_apply_meta(inst, meta)
	_fix_vcol_materials(inst, res)
	# 低多边形白桦：在材质/包围盒计算之前换掉 GT_Near/GT_Far 的网格，
	# 后续 _th_all、树冠 shader、LOD 与碰撞都按新网格继续走。
	if _birch_lowpoly and res == "trees/birch":
		_swap_birch_lowpoly(inst, x, z)
	elif _birch_prune and res == "trees/birch":
		_prune_birch(inst, x, z)
	# 雪下枯草走专用平涂：共享网格带草 shader，但 node 路径没有逐实例色板，
	# 直接用会把整丛草压成黑色。material_override 只作用于这一株，不改共享网格。
	if res == "grass/high":
		var sgm := _snow_grass_material()
		for _gc in inst.find_children("*", "MeshInstance3D", true, false):
			(_gc as MeshInstance3D).material_override = sgm
	# 树的 LOD：叶卡（GT_Foliage）在 120 m 外只值几个像素，却占整棵树约一半三角，
	# 而且还会被阴
	# 再画一遍。远树只留主枝（GT_Body），近处不受影响
	if res.begins_with("trees/"):
		# 白桦 v2/v3 拆成 GT_Near（干+全叶）与 GT_Far（干+远景冠）两个 mesh。
		# 树冠 shader 的 crown_h 必须用整树高度，不能拿子 mesh 的 AABB——
		# GT_Near 的 AABB 是 9.16 m，但以后若换资产，仍按所有子 mesh 的并集算。
		var _th_all := 8.0
		var _tmin_y := INF
		var _tmax_y := -INF
		# 必须递归：giant/broad/palm 等资产在 inst 下还包了一层 Node3D，
		# GT_Near/GT_Far 不是直接子级；只扫直接子级会漏掉它们（旧版只有白桦生效）。
		for _cw0 in inst.find_children("*", "MeshInstance3D", true, false):
			var _mi0 := _cw0 as MeshInstance3D
			if _mi0.mesh != null:
				var _ab0: AABB = _mi0.mesh.get_aabb()
				_tmin_y = minf(_tmin_y, _ab0.position.y)
				_tmax_y = maxf(_tmax_y, _ab0.position.y + _ab0.size.y)
		if is_finite(_tmin_y) and is_finite(_tmax_y):
			_th_all = maxf(_tmax_y - _tmin_y, 1.0)
		for _cw in inst.find_children("*", "MeshInstance3D", true, false):
			var _mi1 := _cw as MeshInstance3D
			if _mi1.mesh != null:
				var _mm: Mesh = (_cw as MeshInstance3D).mesh
				var _pruned := _mm.has_meta("birch_pruned")
				var _twm: Material = _make_tree_wind_material(_mm.surface_get_material(0),
					_biome_model_tint(String(meta.get("biome", ""))),
					_th_all, _canopy_hue(res), _fill_side_for(res),
					_snow_adapt_for(res), _bark_warm_for(res),
					(0.72 if _pruned
						else (1.0 if (_birch_lowpoly and res == "trees/birch") else 0.80)),
					(0.86 if _pruned
						else (1.0 if (_birch_lowpoly and res == "trees/birch") else 0.90)),
					_pruned)
				# 树干/枝条单独用双面材料：叶卡用 cull_back 才能正反同光照，
				# 但原树干绕序有朝内的面，单面剔除会露出内壁（倒锥形透视畸变）。
				var _twm_bark: Material = _twm
				if _pruned:
					_twm_bark = _make_tree_wind_material(_mm.surface_get_material(0),
						_biome_model_tint(String(meta.get("biome", ""))),
						_th_all, _canopy_hue(res), _fill_side_for(res),
						_snow_adapt_for(res), _bark_warm_for(res), 0.72, 0.86, false)
				for _tws in range(_mm.get_surface_count()):
					_mm.surface_set_material(_tws, _twm if _tws == 0 else _twm_bark)
	# 树 LOD 必须递归到 GLB 的实际根：palm/giant/broad 等资产在 inst 下还包了一层
	# 同名 Node3D，GT_Near/GT_Far 不是 inst 的直接子级；只在直接子级上调用会漏掉它们。
	# 白桦是直接挂 GT_*，其余多数是嵌套，2026-11-22 实测只有白桦真正生效。
	if res.begins_with("trees/"):
		for _lod_mi in inst.find_children("*", "MeshInstance3D", true, false):
			var _lmn := String((_lod_mi as MeshInstance3D).name)
			if _lmn == "GT_Near" or _lmn == "GT_Far":
				_apply_tree_visibility(res, _lod_mi as MeshInstance3D)
	_world_add(inst)
	# 接触阴影（A 项）：树/石走逐实例路径，把贴地暗斑攒到 _flush_batches 合成一张 MultiMesh
	if _contact_shadow and (res.begins_with("trees/") or res.begins_with("rocks/")):
		_queue_shadow(res, x, z, s)
	# 固定 45° 视角下树会横在镜头与角色之间，canopy_fade.gd 需要一个登记表
	# 这里把树放进 tree_occl 组，并附上「碰撞半径」与「树高」两个判定参数：
	# 半径用碰撞半径（比树冠窄，故 canopy_fade 里还radius_pad 余量），
	# 树高从网AABB 现算——块面库各树种高度差很大4 tri 的松 vs 718 tri 的阔叶）
	# 写死常数会让矮树挡住整屏、高树挡不住
	if res.begins_with("trees/"):
		inst.add_to_group(&"tree_occl")
		inst.set_meta(&"occl_r", col_r)
		var hh := 8.0
		var _hy0 := INF
		var _hy1 := -INF
		for _c2 in inst.get_children():
			if _c2 is MeshInstance3D and (_c2 as MeshInstance3D).mesh != null:
				var _ab2: AABB = (_c2 as MeshInstance3D).mesh.get_aabb()
				_hy0 = minf(_hy0, _ab2.position.y)
				_hy1 = maxf(_hy1, _ab2.position.y + _ab2.size.y)
		if is_finite(_hy0) and is_finite(_hy1):
			hh = maxf((_hy1 - _hy0) * s, 1.0)
		inst.set_meta(&"occl_h", hh)
	if collide:
		var body := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var sphere_kind := false
		if res.begins_with("trees/"):
			var cyl := CylinderShape3D.new()
			# 碰撞体是缩放实例的子级，半径会被父级 scale 再乘一次；除以 s 让世界半径回到 col_r
			cyl.radius = col_r / maxf(s, 0.01)
			cyl.height = 2.6
			cs.shape = cyl
			cs.position.y = 1.3
			# 砍树（F3）：tools.gd 从射线命中的 StaticBody3D 往上找在 "tree" 组的祖先。
			# 只为「有碰撞的树」登记——草丛/贴片没有碰撞，砍不到，也不该被算作树。
			# chop_hp 写在树节点上而不是碰撞体上：碰撞体是子节点，
			# 命中后必须 get_parent() 才能拿到血量与资源名，路径唯一。
			inst.add_to_group(&"tree")
			if not inst.has_meta(&"chop_hp"):
				inst.set_meta(&"chop_hp", 3.0)
			if not inst.has_meta(&"chop_kind"):
				inst.set_meta(&"chop_kind", String(res).trim_prefix("trees/"))
		elif res.begins_with("houses/"):
			# 重建后的房屋是矩长屋，圆柱近似会把门口变成隐形墙、两端漏出碰
			var hk := res.split("/")[1]
			var hb: Array = HOUSE_BOX.get(hk, [2.0, 2.6, 2.0])
			var box := BoxShape3D.new()
			box.size = Vector3(float(hb[0]) * 2.0, float(hb[1]), float(hb[2]) * 2.0)
			cs.shape = box
			cs.position.y = float(hb[1]) * 0.5
		elif res.begins_with("props/"):
			var key := res.split("/")[1]
			var pb: Array = PROP_BOX.get(key, [0.6, 1.2, 0.6])
			var box := BoxShape3D.new()
			box.size = Vector3(float(pb[0]) * 2.0, float(pb[1]), float(pb[2]) * 2.0)
			cs.shape = box
			cs.position.y = float(pb[1]) * 0.5
			if key == "fence_corner":
				# L 形：两条臂各一个盒（局+X / 局-Z 臂），不填满整个方形
				cs.position = Vector3(0.74, float(pb[1]) * 0.5, 0.0)
				var csy := CollisionShape3D.new()
				var box2 := BoxShape3D.new()
				box2.size = Vector3(0.28, float(pb[1]), 1.50)
				csy.shape = box2
				csy.position = Vector3(0.0, float(pb[1]) * 0.5, -0.75)
				body.add_child(csy)
		else:
			var rk := _base_key(res.split("/")[1])
			var bb: Array = ROCK_BBOX.get(rk, [0.0, col_r])
			var sph := SphereShape3D.new()
			sphere_kind = true
			# 同上：父级已带 s 缩放，避免有效半径被放大成 base*s²
			sph.radius = col_r / maxf(s, 0.01)
			cs.shape = sph
			cs.position.y = (float(bb[0]) + float(bb[1])) * 0.5 * s
		body.add_child(cs)
		inst.add_child(body)
		if res.begins_with("trees/"):
			_tree_pts.append(Vector3(x, 0, z))
			# 林下暗带（2026-12-05）：树脚下一块放大的深色裸土片（3.2~4.5 m 宽）。
			# 中景的「地面结构」靠它：树下是暗的、开阔处是亮的，比全域噪声斑驳
			# 有形状、有位置。**必须就地放**：_tree_pts 只在这个分支填充，单独的
			# 阶段函数拿到的时机取决于建壳顺序（实测在草阶段调用拿到空表，
			# 树脚下一片暗带都没有）。patch/soil 不进 trees 分支，不会递归。
			var srng := RandomNumberGenerator.new()
			srng.seed = hash(Vector3i(roundi(x * 8.0), 0, roundi(z * 8.0)))
			_spawn_model("patch/soil", x, y - 0.02, z, srng.randf_range(2.6, 3.6),
					false, 0.0, {}, true, Color(0, 0, 0, 0), 1.0, srng.randf() * TAU)
		elif sphere_kind:
			# 所有球形碰撞装饰（岩石、倒木、石阶…）都登记半径，物资判据才不会落进它们体内
			_rock_pts.append(Vector3(x, col_r, z))
			_rock_max_r = maxf(_rock_max_r, col_r)
	var cat := res.split("/")[0]
	_counts[cat] = int(_counts.get(cat, 0)) + 1
	var nm := res.split("/")[1]
	if nm.ends_with("_a") or nm.ends_with("_b") or nm.ends_with("_c"):
		_ruin_used[nm] = int(_ruin_used.get(nm, 0)) + 1
	return inst

# ================================================================ 文明遗迹（生成）
## 区块内生成文明遗迹。
##
## 只在「文明中心所在的那一个区块」生成整座遗迹——不按交叠判定。
## 原因：巨构跨块时如果每个区块各建一半，接缝处会出现双层或缺口；
## 按中心归属则整座遗迹是一个整体，卸载时也随中心区块一起走。
## 由此得到一条硬约束：巨构半径必须 < 区块卸载半径（CHUNK_UNLOAD_RADIUS × CHUNK = 180 m），
## 否则玩家站在边缘时中心区块被卸载，巨构会凭空消失。当前所有巨构半径 ≤ 80 m。
func _build_civs_in_chunk(rect: Rect2) -> void:
	if not CIV_MODELS:
		return
	if _chunk_target == null:
		return
	var gx0 := int(floor(rect.position.x / CIV_CELL)) - 1
	var gx1 := int(floor(rect.end.x / CIV_CELL)) + 1
	var gz0 := int(floor(rect.position.y / CIV_CELL)) - 1
	var gz1 := int(floor(rect.end.y / CIV_CELL)) + 1
	for gz in range(gz0, gz1 + 1):
		for gx in range(gx0, gx1 + 1):
			var civ := _civ_cell_cached(gx, gz)
			if civ.is_empty():
				continue
			var pos: Vector2 = civ["pos"]
			# 只认「中心落在本块」的那一处
			if not rect.grow(0.01).has_point(pos):
				continue
			var key := Vector2i(gx, gz)
			if _civ_done.has(key):
				continue
			_civ_done[key] = true
			_place_civ(civ)

## 摆一处文明：按地形选出的遗址类型，围绕中心排开，再加一圈散石做过渡。
func _place_civ(civ: Dictionary) -> void:
	var pos: Vector2 = civ["pos"]
	# 水里不长遗迹：巨构落地高度按地形算，泡在水里会悬空或半淹
	if _is_water(pos.x, pos.y):
		return
	var rng2 := RandomNumberGenerator.new()
	rng2.seed = int(civ["seed"])
	var site: Dictionary = CIV_SITES[int(civ["tpl"])]
	var yaw := rng2.randf() * TAU
	# 沙下城：门轴垂直沙脊（风把沙堆到背面，正面才露得出来）。
	# 「城不是被沙埋了，是按沙的走向盖的」——这是地貌决定形态最直接的一处。
	if String(site["id"]) == "buried_city":
		yaw = atan2(-0.57, 0.82) + rng2.randf_range(-0.10, 0.10)
	var embed := float(site["embed"])
	var kinds: Array = site["giants"]
	print("[world][civ] %s（%s）于 (%.0f, %.0f)  巨构 %d 座" %
		[String(site["id"]), String(site["kind"]), pos.x, pos.y, kinds.size()])
	# 古林：没有巨构，只有第二纪元的痕迹。尺度是人手的尺度——
	# 刚看完山里的四十米，再弯腰看见一个两米五的石圈，对比才立得住。
	if String(site["id"]) == "forest_fey":
		# 2.4 m 半径的石圈：8 块石头切向摆。模型到位前用石族占位，
		# 但「围成一圈」这个排布本身就是人留下的证据——散石不会自己围圈。
		for i in range(8):
			var a0 := TAU * float(i) / 8.0
			var p0x := pos.x + cos(a0) * 2.4
			var p0z := pos.y + sin(a0) * 2.4
			_place_at("rocks/stone_circle", p0x, p0z, a0 + PI * 0.5,
				rng2.randf_range(0.75, 0.95), true, true)
		# 三座小土堆：白墙墙脚那种，蹲下来才看得见
		for i in range(3):
			var a0 := rng2.randf() * TAU
			var r0 := rng2.randf_range(3.6, 5.2)
			_place_at("rocks/ruin_base", pos.x + cos(a0) * r0,
				pos.y + sin(a0) * r0, rng2.randf() * TAU,
				rng2.randf_range(0.32, 0.48), true, true)
		# 踩实的小径：几片碎石，不是铺地（与营地碎石同一套贴地写法）
		for i in range(7):
			var a1 := rng2.randf() * TAU
			var r1 := rng2.randf_range(6.0, 18.0)
			var px := pos.x + cos(a1) * r1
			var pz := pos.y + sin(a1) * r1
			var sc0 := rng2.randf_range(0.7, 1.1)
			_spawn_model("patch/gravel", px,
				_min_ground(px, pz, 0.95 * sc0) - 0.02, pz, sc0, false, 0.0)
		print("[world][civ]   forest_fey 小径碎石 7 片")
		return
	# 台地祭坛：台顶上什么都不该有——只有刻痕和一件矮碑。
	# 铺地/碎石一律不做：任何散件都会把「平顶」的读感破坏掉。
	# 刻痕用 0.06 m 厚的贴地薄带（同心方框），俯视是刻线、侧看不会变成沟。
	if String(site["id"]) == "mesa_altar":
		var h0 := ground_h(pos.x, pos.y)
		# foot_r 只取 3 m：台面边缘可能就在十几米外，用 14 m 取最低点会把矮碑拽下坎。
		_build_giant("mesa_stele", pos.x, pos.y, rng2.randf() * TAU, rng2, embed,
			Color(site["stone"]), Color(site["dark"]), 3.0)
		var ring_col := Color(0.245, 0.225, 0.200)
		var segs := 0
		# 外框贴台缘内收 4 m：台面多大，刻痕就多大。
		var half_w := _mesa_half(pos.x, pos.y, h0)
		var rmax := clampf(half_w - 4.0, 6.0, 26.0)
		for k in [0.36, 0.68, 1.0]:
			segs += _make_altar_ring(pos.x, pos.y, rmax * k, ring_col)
		print("[world][civ]   mesa_altar h0=%.1f foot=%.1f 台面半宽=%.0f 外框=%.0f 刻痕段 %d"
			% [h0, _min_ground(pos.x, pos.y, 3.0), half_w, rmax, segs])
		return
	# 峡谷：地形自己就是遗迹。谷底只放一件半埋的沉钟，钟口朝上——
	# 真正的结构在崖壁的竖槽里（_ground_color 的两岸同相竖槽）。
	if String(site["id"]) == "ribs":
		_build_giant("sunken_bell", pos.x, pos.y, rng2.randf() * TAU, rng2, embed,
			Color(site["stone"]), Color(site["dark"]), 9.0)
		print("[world][civ]   ribs 沉钟于谷底")
		return
	for i in range(kinds.size()):
		# 第一件放正中（主碑/主门），其余绕外圈，避免叠在一起
		var rad := 0.0
		var a := yaw
		if i > 0:
			rad = 34.0 + float(i - 1) * 24.0
			var span := TAU / float(kinds.size() - 1)
			a = yaw + span * float(i - 1)
		var gx := pos.x + cos(a) * rad
		var gz := pos.y + sin(a) * rad
		# 外围件可能正好落进湖里：宁可少一座，也不要半截泡在水里
		if _is_water(gx, gz):
			continue
		_build_giant(String(kinds[i]), gx, gz, a, rng2, embed,
			Color(site["stone"]), Color(site["dark"]))
	# 遗迹地面：网格铺断裂石板 + 缝里填碎石。
	# 为什么是网格不是随机撒：随机撒会大量重叠，同高度石板共面直接 Z-fighting。
	# 网格保证「石板 + 缝」的读感，±0.6 m 抖动与缺片打散规则性；
	# 步距 8.5 m > 石板最大 7.0 m，所以相邻石板永不重叠。
	# 铺地半径与缺片率跟着地形走：沙下只露一小片，平原铺满整座城。
	var fstep := 8.5
	var fr := float(site["floor_r"])
	var fmiss := float(site["floor_miss"])
	# 铺地允许的最大坡度：默认 26°（平地/沙下），山城单独放宽到 34°。
	# 山城本来就凿在山肩上，用 26° 会把整片铺地削掉——实测只剩中心两三片，
	# 读不出「这座城建过」。
	var fslope := float(site.get("floor_slope", 26.0))
	var fn := int(ceil(fr / fstep))
	var f_n := 0
	for fz in range(-fn, fn + 1):
		for fx in range(-fn, fn + 1):
			var bx := pos.x + float(fx) * fstep + rng2.randf_range(-0.6, 0.6)
			var bz := pos.y + float(fz) * fstep + rng2.randf_range(-0.6, 0.6)
			if Vector2(bx, bz).distance_to(pos) > fr:
				continue
			# 沙下城只铺在沙丘间地；沙脊上不铺——让沙丘自然把城切成一格一格。
			var pmax := float(site.get("floor_prof_max", 1.0))
			if pmax < 1.0:
				var wob2 := _n_dune2.get_noise_2d(bx, bz) * 13.0
				var fphase := fposmod(((bx * 0.82 + bz * 0.57) + wob2) / 46.0, 1.0)
				var dprof := smoothstep(0.0, 0.80, fphase) \
					* (1.0 - smoothstep(0.86, 1.0, fphase))
				if dprof > pmax:
					continue
			if rng2.randf() < fmiss:
				continue
			if _is_water(bx, bz) or _slope_deg(bx, bz) > fslope:
				continue
			# 抬 0.16 m：模型石板顶面只比原点高 0.13 m，纯贴地会被草与地形细节吃掉，
			# 抬高后整块铺地有 ~0.3 m 厚度，远处才读得出「这里铺过石头」。
			_place_sloped("ruins/ruin_floor", bx, bz, rng2.randf() * TAU,
				rng2.randf_range(1.00, 1.20), 0.16, Color(site["tint"]))
			f_n += 1
	print("[world][civ]   %s 铺地 %d 片" % [String(site["id"]), f_n])
	# 碎石：填坡地与砖缝，同时让边缘不出现一圈整齐的砖界线
	for i in range(45):
		var a3 := rng2.randf() * TAU
		var r3 := sqrt(rng2.randf()) * 48.0
		var px := pos.x + cos(a3) * r3
		var pz := pos.y + sin(a3) * r3
		if _is_water(px, pz):
			continue
		var pk := "rocks/rubble" if rng2.randf() < 0.62 else "rocks/pebble"
		_place_at(pk, px, pz, rng2.randf() * TAU, rng2.randf_range(0.6, 1.8), false)
	# 散石：让遗迹与草地之间有过渡。半径取 70~130 m，
	# 落在核心净空（85）内外都有，正好是「遗迹边缘」的读感。
	for i in range(14):
		var a2 := rng2.randf() * TAU
		var r2 := 70.0 + rng2.randf() * 60.0
		_place_at("rocks/rubble",
			pos.x + cos(a2) * r2, pos.y + sin(a2) * r2,
			rng2.randf() * TAU, rng2.randf_range(1.4, 2.6), false)

## 同心方框刻痕上的一点：u ∈ [0,1) 绕方框一周（半边长 r）。
## 方框而不是圆：第一纪元的标记是「给山看的坐标纸」，直角才读得出网格感。
func _square_ring_pt(cx: float, cz: float, r: float, u: float) -> Vector2:
	var t := fposmod(u, 1.0) * 4.0
	var side := int(floor(t))
	var f := t - float(side)
	match side:
		0: return Vector2(cx - r + 2.0 * r * f, cz - r)
		1: return Vector2(cx + r, cz - r + 2.0 * r * f)
		2: return Vector2(cx + r - 2.0 * r * f, cz + r)
		_: return Vector2(cx - r, cz + r - 2.0 * r * f)

## 台面半宽：从落点往八个方向走，遇到 1 m 以上的高度变化就停，取最短的那条。
## 用途是让祭坛刻痕「贴台缘内收」——台面小，框就小；不做这个，外框会掉下坎。
func _mesa_half(x: float, z: float, h: float) -> float:
	var best := 60.0
	var ang := 0.0
	while ang < TAU:
		var rr := 2.0
		var dx := cos(ang)
		var dz := sin(ang)
		while rr <= 60.0:
			if absf(ground_h(x + dx * rr, z + dz * rr) - h) > 1.0:
				break
			rr += 2.0
		best = minf(best, rr - 2.0)
		ang += TAU / 8.0
	return maxf(best, 0.0)

## 台地刻痕：一条平放在台面上的薄带（离地 0.07 m），只在「真的平」的地方画。
## 为什么不贴着起伏走：台面上有 1 m 级的自然起伏，贴地画会被切成一段段黑虚线；
## 而「刻在桌面上的图」本来就该是一个水平面——台面不够平的地方，刻痕自然断掉。
## 不用顶点色，是因为台面顶点在区块建好时就烘死了，遗迹是之后才落的。
func _make_altar_ring(cx: float, cz: float, r: float, col: Color) -> int:
	var parent := _chunk_target
	if parent == null:
		return 0
	var verts := PackedVector3Array()
	var idx := PackedInt32Array()
	var half := 0.36
	var n := 128
	for i in range(n):
		var p0 := _square_ring_pt(cx, cz, r, float(i) / float(n))
		var p1 := _square_ring_pt(cx, cz, r, float(i + 1) / float(n))
		var d0 := (p0 - Vector2(cx, cz)).normalized()
		var d1 := (p1 - Vector2(cx, cz)).normalized()
		var a0 := p0 + d0 * half
		var a1 := p0 - d0 * half
		var b0 := p1 + d1 * half
		var b1 := p1 - d1 * half
		# 一段刻痕画不画：看这四角本身的高差，而不是看它离台面基准多远。
		# 台面是缓的（几百米才差一两米），只要这一段不跨坎，就跟着地面走。
		var ya0 := ground_h(a0.x, a0.y)
		var ya1 := ground_h(a1.x, a1.y)
		var yb0 := ground_h(b0.x, b0.y)
		var yb1 := ground_h(b1.x, b1.y)
		var hi_y := maxf(maxf(ya0, ya1), maxf(yb0, yb1))
		var lo_y := minf(minf(ya0, ya1), minf(yb0, yb1))
		if hi_y - lo_y > 1.2:
			continue
		var y0 := (ya0 + ya1 + yb0 + yb1) * 0.25 + 0.07
		var base := verts.size()
		verts.append(Vector3(a0.x, y0, a0.y))
		verts.append(Vector3(a1.x, y0, a1.y))
		verts.append(Vector3(b0.x, y0, b0.y))
		verts.append(Vector3(b1.x, y0, b1.y))
		idx.append(base)
		idx.append(base + 2)
		idx.append(base + 1)
		idx.append(base + 1)
		idx.append(base + 2)
		idx.append(base + 3)
	if idx.is_empty():
		return 0
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_INDEX] = idx
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mat := StandardMaterial3D.new()
	# 不参与光照：刻痕是「地面上的暗线」，跟着法线走会时亮时暗，远看就没了
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = Color(col.r, col.g, col.b).srgb_to_linear()
	var mi := MeshInstance3D.new()
	mi.mesh = am
	mi.material_override = mat
	parent.add_child(mi)
	return n

## 占位巨构：用代码几何体搭。
## 目的是先验证「走五分钟撞见一座四十米高的东西」这个体验是否成立，
## 成立之后按建模清单换 GLB 精模。现阶段这些体块只有尺度，没有细节。
func _build_giant(kind: String, cx: float, cz: float, yaw: float,
		rng2: RandomNumberGenerator, embed := 0.4,
		stone := Color(0.62, 0.60, 0.55), dark := Color(0.46, 0.45, 0.42),
		foot_r := 14.0) -> void:
	var parent := _chunk_target
	if parent == null:
		return
	# 埋深由地形决定：平原 0.4 m「从土里长出来」，沙漠 3.8 m「只露门楣」。
	# 底面贴地会读成贴图，所以任何地形都不会是 0。
	var body := Node3D.new()
	body.name = "Giant_" + kind
	body.position = Vector3(cx, _min_ground(cx, cz, foot_r) - embed, cz)
	body.rotation.y = yaw
	parent.add_child(body)
	# stone / dark 由 CIV_SITES 传入：建筑石材取自当地岩层。
	# 山城是冷灰板岩、沙下城是晒白砂岩——不写死在这里，不然五种地貌一个色，
	# 巨构就变成盖在地理上的贴纸。
	# 表里的色是按 sRGB 写的（和 _ground_color 同一套读数），而 material.albedo_color
	# 吃的是线性值；不转的话同一组色号放在巨构上会比地形亮一大截，
	# 「从地里长出来的石头」立刻变回「贴在地上的塑料」。
	stone = stone.srgb_to_linear()
	dark = dark.srgb_to_linear()
	match kind:
		"obelisk_40":
			_giant_box(body, Vector3(3.4, 30.0, 3.4), Vector3(0, 15.0, 0), stone)
			_giant_box(body, Vector3(2.2, 8.0, 2.2), Vector3(0, 34.0, 0), stone)
			_giant_box(body, Vector3(5.4, 1.8, 5.4), Vector3(0, 0.9, 0), dark)
		"gate_60":
			_giant_box(body, Vector3(9.0, 46.0, 9.0), Vector3(-21.0, 23.0, 0), stone)
			_giant_box(body, Vector3(9.0, 46.0, 9.0), Vector3(21.0, 23.0, 0), stone)
			_giant_box(body, Vector3(51.0, 9.0, 10.0), Vector3(0, 50.5, 0), dark)
			_giant_box(body, Vector3(30.0, 3.0, 30.0), Vector3(0, 1.5, 0), dark)
		"ring_pillars":
			var n := 8
			for i in range(n):
				var a := TAU * float(i) / float(n)
				var r := 30.0
				_giant_box(body, Vector3(3.0, 24.0, 3.0),
					Vector3(cos(a) * r, 12.0, sin(a) * r), stone)
				_giant_box(body, Vector3(4.8, 1.8, 4.8),
					Vector3(cos(a) * r, 0.9, sin(a) * r), dark)
		"fallen_block":
			# 倒插：巨大的块体横躺在地，一侧埋进土里
			_giant_box(body, Vector3(34.0, 16.0, 26.0), Vector3(0, 6.4, 0), stone)
			_giant_box(body, Vector3(12.0, 24.0, 12.0), Vector3(-22.0, 9.0, 4.0), dark)
		"mesa_stele":
			# 台地矮碑：全高 12 m，上限卡死的。台顶的读感是「空」，
			# 立一座四十米的东西会把方山压成底座——它只是坐标，不是奇观。
			_giant_box(body, Vector3(7.0, 0.8, 7.0), Vector3(0, 0.4, 0), dark)
			_giant_box(body, Vector3(4.2, 8.6, 4.2), Vector3(0, 5.1, 0), stone)
			_giant_box(body, Vector3(2.6, 2.6, 2.6), Vector3(0, 10.7, 0), dark)
		"sunken_bell":
			# 沉钟：半埋，钟口朝上（宽口在上）。钟口不封顶——
			# 封了顶就成了一根石柱，而「钟」的全部信息都在那口空腔里。
			_giant_cyl(body, 7.2, 3.4, 9.0, Vector3(0, 1.6, 0), stone)
			_giant_cyl(body, 7.9, 7.2, 0.9, Vector3(0, 6.4, 0), dark)
		_:
			_giant_box(body, Vector3(6.0, 10.0, 6.0), Vector3(0, 5.0, 0), stone)

## 单个石块：网格 + 碰撞。巨构必须挡人——「走过去被四十米的柱子挡住」
## 是尺度感的一半，没有碰撞就只是一张贴图。
func _giant_box(parent: Node3D, size: Vector3, pos: Vector3, col: Color) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.roughness = 0.95
	mat.metallic = 0.0
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	var sb := StaticBody3D.new()
	sb.collision_layer = 1
	sb.collision_mask = 0
	sb.position = pos
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	cs.shape = bs
	sb.add_child(cs)
	parent.add_child(sb)

## 圆柱体构件（沉钟用）。与 _giant_box 同一套：网格 + 一层挡人的碰撞。
## cap_top 关掉 + 双面材质：钟口朝上时能看见内壁，不然会读成一根实心石柱。
func _giant_cyl(parent: Node3D, top_r: float, bot_r: float, height: float,
		pos: Vector3, col: Color) -> void:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = top_r
	cm.bottom_radius = bot_r
	cm.height = height
	cm.radial_segments = 24
	cm.cap_top = false
	cm.cap_bottom = true
	mi.mesh = cm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.roughness = 0.95
	mat.metallic = 0.0
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	var sb := StaticBody3D.new()
	sb.collision_layer = 1
	sb.collision_mask = 0
	sb.position = pos
	var cs := CollisionShape3D.new()
	var sh := CylinderShape3D.new()
	sh.radius = maxf(top_r, bot_r)
	sh.height = height
	cs.shape = sh
	sb.add_child(cs)
	parent.add_child(sb)

## 贴合坡面的地砖摆放。
## 普通 _place_at 只能绕 Y 轴转，6 m 宽的平板放到 15° 坡上会一端翘出一米。
## 这里按地形梯度把 +Y 轴对齐到坡面法线，再叠 yaw 与缩放。
## 只给大面积地砖用：一般石块倾斜摆放会读成「插在坡上」，反而怪。
func _place_sloped(res: String, x: float, z: float, yaw: float, s: float,
		lift := 0.0, tint := Color.WHITE) -> void:
	var parent := _chunk_target
	if parent == null:
		return
	var ps: PackedScene = _scenes.get(res)
	if ps == null:
		_missing[res] = int(_missing.get(res, 0)) + 1
		return
	var key := _base_key(res.split("/")[1])
	var bb: Array = ROCK_BBOX.get(key, [-0.1, 0.6])
	var ymin: float = float(bb[0]) * s
	var ymax: float = float(bb[1]) * s
	var embed: float = clampf((ymax - ymin) * 0.26, 0.18, 1.10)
	# 地形梯度：1.5 m 采样，与 _slope_deg 同源
	var e := 1.5
	var dhx := ground_h(x + e, z) - ground_h(x - e, z)
	var dhz := ground_h(x, z + e) - ground_h(x, z - e)
	var n := Vector3(-dhx, 2.0 * e, -dhz).normalized()
	var y := ground_h(x, z) - embed - ymin + lift
	var b := Basis(Quaternion(Vector3.UP, n)) * Basis(Vector3.UP, yaw) \
		* Basis.IDENTITY.scaled(Vector3.ONE * s)
	var inst: Node3D = ps.instantiate()
	inst.transform = Transform3D(b, Vector3(x, y, z))
	_fix_vcol_materials(inst, res)
	_apply_tint(inst, tint)
	parent.add_child(inst)

## 逐实例染色（文明铺地/构件按当地岩层上色用）。
## GLB 材质是「按文件共享」的：直接改 surface 上的材质，全世界同一模型会一起变色。
## 所以复制一份挂到 material_override，只影响这一个实例。
## 与顶点色是相乘关系（vertex_color_use_as_albedo），所以只在原色上搬色相/明度，
## 不会把模型原本的明暗分档压平。
func _apply_tint(n: Node, tint: Color) -> void:
	if tint.is_equal_approx(Color.WHITE):
		return
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		var m: Mesh = mi.mesh
		if m != null and m.get_surface_count() > 0:
			var src := m.surface_get_material(0)
			if src is BaseMaterial3D:
				var dup := (src as BaseMaterial3D).duplicate() as BaseMaterial3D
				var ac := dup.albedo_color
				dup.albedo_color = Color(ac.r * tint.r, ac.g * tint.g, ac.b * tint.b, ac.a)
				mi.material_override = dup
	for c in n.get_children():
		_apply_tint(c, tint)

# ================================================================ 叙事点位
# 遗迹群设计：不再是单件孤摆，而是「中心建+ 环列 + 围墙 + 散件」的群落# ruin=true：完整构件（石圈/基座/石阶）走 _poi_y 浅嵌贴地# ruin=false：残破件（broken_*/rubble）与自然矿石模型已烘焙半埋，_rock_y
func _build_pois() -> void:
	# wild2：神殿/遗迹群全部删除——那是「有人来过」的语言，和无人荒野冲突。
	pass
# 紫晶高台：神殿群（冒险层奖励点）—祭坛基座+ 方尖碑，
# 8 柱环r=10.5 + 6 段围r=15 围合 + 残拱入口 + 散石群# 注：8 类遗迹资产本体已2.4~3.4m 群组模型，一scale=1.0 摆放，靠间距避免穿模
func _build_mesa_ruins() -> void:
	var mx := 58.0
	var mz := -61.0
	# 中心祭坛：双基座错落 + 方尖碑（群组足迹 ~3m，中心间 m
	_place_at(_ruin_pick("ruin_base"), mx, mz, 0.0, 1.0, true, true)
	_place_at(_ruin_pick("ruin_base"), mx + 3.9, mz + 1.4, 0.7, 1.0, true, true)
	_place_at(_ruin_pick("obelisk"), mx, mz - 4.6, 0.0, 1.0, true, true)
	# 环列r=10.5完整+ 2 残柱交替，朝向圆心（弧距 8.2m
	for i in range(8):
		var a := TAU * i / 8.0 + 0.2
		var base := "pillar" if i % 4 != 3 else "broken_pillar"
		_place_at(_ruin_pick(base), mx + cos(a) * 10.5, mz + sin(a) * 10.5,
			a + PI, 1.0, true, base == "pillar")
	# 六段围墙 r=15：切线朝向，留出坡道入口缺口（入ang.214 位于 90° 150° 段之间）
	for i in range(6):
		var a := PI / 6.0 + TAU * i / 6.0
		_place_at("rocks/wall", mx + cos(a) * 15.0, mz + sin(a) * 15.0,
			a + PI / 2.0, 1.0, true, true)
	# 入口残拱：对准楔形坡道方向（ang=2.214），跨在登坛路径
	_place_at(_ruin_pick("broken_arch"), mx + cos(2.214) * 14.5, mz + sin(2.214) * 14.5,
		2.214, 1.0, true)
	# 坡道顶端石阶（接楔形坡道上沿
	_place_at("rocks/stairs", 44.0, -18.5, 2.214 + PI, 1.0, true, true)
	# 群内散件 + 倾倒残
	for i in range(6):
		var a := rng.randf() * TAU
		var rr := rng.randf_range(5.0, 12.5)
		_place_at("rocks/rubble", mx + cos(a) * rr, mz + sin(a) * rr,
			rng.randf() * TAU, 1.0, true)
	_place_at(_ruin_pick("broken_obelisk"), mx + 7.5, mz + 7.0, 1.1, 1.0, true)
	_place_at(_ruin_pick("broken_pillar"), mx - 8.0, mz + 5.0, 2.3, 1.0, true)
	# 高台矿脉（自然石材，保持 _rock_y
	for i in range(7):
		var a := rng.randf() * TAU
		var rr := rng.randf_range(6.0, 18.0)
		var key := "crystal" if rng.randf() < 0.55 else "ore"
		_place_at("rocks/" + key, mx + cos(a) * rr, mz + sin(a) * rr,
			rng.randf() * TAU, rng.randf_range(0.9, 1.4), true)

# 绯樱古谷地：祭祀大道—石圈居中，双列柱大道 30m + 双拱+ 环绕残基围墙# 群组足迹 ~3m：柱列横±4.4m、同类构件中心间 m，避免穿
func _build_valley_ruins() -> void:
	var gx := 60.0
	var gz := 80.0
	var axis := 0.6           # 大道朝向
	var ax := cos(axis)
	var az := sin(axis)
	_place_at(_ruin_pick("stone_circle"), gx, gz, axis, 1.0, true, true)
	# 双列柱大道：4 对柱，横±4.4m，沿10/15/20/25m（最外一对右侧为残柱
	for i in range(4):
		var d := 10.0 + i * 5.0
		for side in [-1.0, 1.0]:
			var base := "pillar"
			var ruin := true
			if i == 3 and side > 0.0:
				base = "broken_pillar"
				ruin = false
			_place_at(_ruin_pick(base), gx + ax * d - az * side * 4.4,
				gz + az * d + ax * side * 4.4, axis + PI, 1.0, true, ruin)
	# 双拱门：大道入口（d=7.5）与终点（d=28
	_place_at(_ruin_pick("arch"), gx + ax * 7.5, gz + az * 7.5,
		axis + PI / 2.0, 1.0, true, true)
	_place_at(_ruin_pick("arch"), gx + ax * 28.0, gz + az * 28.0,
		axis + PI / 2.0, 1.0, true, true)
	# 环绕残基 r=12 ×4 + 对面方尖+ 围墙残段 r=15 ×3 + 散件 ×4
	for i in range(4):
		var a := axis + PI * 0.6 + TAU * i / 4.0
		_place_at(_ruin_pick("ruin_base"), gx + cos(a) * 12.0, gz + sin(a) * 12.0,
			a, 1.0, true, true)
	_place_at(_ruin_pick("obelisk"), gx - ax * 9.5, gz - az * 9.5, axis, 1.0, true, true)
	for i in range(3):
		var a := axis + PI + (float(i) - 1.0) * 0.7
		_place_at("rocks/wall", gx + cos(a) * 15.0, gz + sin(a) * 15.0,
			a + PI / 2.0, 1.0, true, true)
	for i in range(4):
		var a := rng.randf() * TAU
		var rr := rng.randf_range(6.0, 14.0)
		_place_at("rocks/rubble", gx + cos(a) * rr, gz + sin(a) * rr,
			rng.randf() * TAU, 1.0, true)

# 外围残破聚簇：每4 件按十字分布r.2（群组足~3m，相邻间~6m，不穿模
func _build_outskirt_ruins() -> void:
	# [x, z, 主朝向]
	var clusters := [
		[30.0, 52.0, 0.8],      # 古谷地西南外		[88.0, 48.0, 0.0],      # 古谷地东外缘
		[44.0, 102.0, 0.4],     # 南部远丘
		[-52.0, 6.0, 0.2],      # 旱原东边		[-38.0, 30.0, 1.1],     # 旱原东南边界
	]
	for c in clusters:
		var cx: float = c[0]
		var cz: float = c[1]
		var a0: float = float(c[2]) + rng.randf_range(-0.3, 0.3)
		_place_at(_ruin_pick("broken_arch"),
			cx + cos(a0) * 4.4, cz + sin(a0) * 4.4, a0 + PI / 2.0, 1.0, true)
		_place_at(_ruin_pick("broken_pillar"),
			cx + cos(a0 + PI / 2.0) * 4.2, cz + sin(a0 + PI / 2.0) * 4.2,
			a0 + PI / 2.0, 1.0, true)
		_place_at(_ruin_pick("broken_obelisk"),
			cx + cos(a0 + PI) * 4.4, cz + sin(a0 + PI) * 4.4, a0 + PI, 1.0, true)
		_place_at("rocks/rubble",
			cx + cos(a0 + PI * 1.5) * 3.4, cz + sin(a0 + PI * 1.5) * 3.4,
			rng.randf() * TAU, 1.0, true)

const RUIN_VARIANTS := ["a", "b", "c"]

# 只有 _a/_b/_c 变体文件的遗迹类型（裸名已退役，查不到会静默失败
const RUIN_TYPES := ["pillar", "arch", "obelisk", "ruin_base",
	"broken_pillar", "broken_arch", "broken_obelisk", "stone_circle"]

# 散布取用遗迹类时的资源名解析：走变体轮转，非遗迹类用裸名
func _rock_res(key: String) -> String:
	if RUIN_TYPES.has(key):
		return _ruin_pick(key)
	return "rocks/" + key

# 按类型轮转挑选遗迹群变体（同一布局原型 3 seed，形态各异）# 轮转而非纯随机：点位少的类型（石1 处、拱2 处）也能铺开不同形态，
# 相邻构件（如柱列）必然不同形；整体顺序仍受各散布随机决策影响，不同种子不同排布
func _ruin_pick(base: String) -> String:
	var i: int = int(_ruin_cycle.get(base, 0))
	_ruin_cycle[base] = i + 1
	return "rocks/%s_%s" % [base, RUIN_VARIANTS[i % RUIN_VARIANTS.size()]]

# 归一key：剥_a/_b/_c 变体后缀，用于查
func _base_key(key: String) -> String:
	return key.trim_suffix("_a").trim_suffix("_b").trim_suffix("_c")

func _place_at(res: String, x: float, z: float, yaw: float, s: float,
		collide: bool, ruin := false) -> void:
	# 遗迹/岩阵统一入口：石头自身的碰撞半径 + 物资/菌类间隙
	var key := _base_key(res.split("/")[1])
	var colr: float = float(ROCK_RADIUS.get(key, 1.0)) * s
	if not _can_place(x, z, colr + 0.9, _item_pts):
		return
	if not _can_place(x, z, colr + 0.8, _fungus_pts):
		return
	var y := _poi_y(key, x, z, s) if ruin else _rock_y(key, x, z, s)
	var inst := _spawn_model(res, x, y, z, s, collide, colr)
	if inst:
		_apply_yaw(inst, yaw)

# ================================================================ 可再生采集资源
# 为什么要有这一套：在它之前，全世界的木头只有出生点那 2 根，燧石只有 1 块，
# 而石斧要「木头+燧石」、篝火要「木头」、棚屋要「8 木头」——
# 玩家把出生点捡完就永久断供，而砍树又必须先有石斧。这是一条死锁。
# 补上之后，「徒手捡树枝/碎石 → 造石斧 → 砍树拿大量木头」才真正成立。
#
# 与 harvest/* 的分工：harvest 是「按住读条」的采集（浆果蘑菇），
# 这里复用 deadwood/* 和 rocks/* 这些**本来就在场景里当装饰**的模型，
# 只是挑一部分挂上拾取脚本——所以不新增任何美术资源，也不额外铺点：
# 这些模型本来就在 1140 个倒木 + 843 块石头的散布里。
#
# 关键实现约束：必须 allow_batch=false。deadwood/rocks 都在 BATCH_KINDS 里，
# 一旦走批处理就并进 MultiMesh，没有节点可挂脚本、也没有父节点可隐藏——
# 表现就是「地上有堆树枝，怎么点都没反应」，且永远不会消失。
const PICKUP_RESPAWN := 90.0
## 可再生资源的撒点格距（米）。半径 112 m 的地图按 4 m 铺格会有 3136 格，
## 全图几千个可拾取物，视觉上会变成「满地都是能捡的东西」，反而廉价。
## 6 m 一格的稀疏度：全图约 280 处，走出去三十秒能撞见两三个，
## 既有「出门找木头」的节奏，又不至于把森林铺满高亮物。
const PICKUP_CELL := 6.0

## 各生态区「可徒手拾取的倒木/碎石」分布权重。
## 不是按每米概率撒点，而是从**已有的**装饰里按权重挑一批转成可拾取物，
## 保证视觉上还是「本来就长在那儿的东西」，不会凭空多出一堆。
## 三段：倒木权重 / 碎石权重 / 每格检出概率。
## 可徒手拾取物的分布完全按地形：土层厚→倒木，裸岩多→碎石，湿地略多。
func _tinder_weights(h: float, wet: float, soil: float, rock: float, grove: float) -> Vector2:
	var wood := (0.55 + 0.65 * soil) * (0.55 + grove * 0.55)
	var stone := 0.45 + 0.90 * rock
	return Vector2(wood, stone)

## 出生保底（2026-11-18）：区块级资源已经满世界流式铺开，这里只负责
## 「出生点 60 m 内一定能凑齐第一套工具」的配额。半径从旧的 SPAWN_HALF=112
## 收到 60 m，避免和区块级资源在出生圈叠成一团。
const SPAWN_GUARANTEE := 60.0
const GUAR_WOOD := 12
const GUAR_FLINT := 6
const GUAR_FIBER := 10
## 黏土从 2 抬到 3（2026-11-20）：树皮碗删除后，出生点能自己做的容器只剩陶罐
## （黏土 3 + 纤维 1）。原来 2 个黏土＝"看得见配方却永远差 1"，是最难受的一种软锁。
## 3 个刚好够一次，第二只陶罐要去河岸自己挖。
const GUAR_CLAY := 3

func _spawn_tinders() -> void:
	var half := SPAWN_GUARANTEE
	var cells := int(ceil(half * 2.0 / PICKUP_CELL))
	var made_wood := 0
	var made_flint := 0
	var root := Node3D.new()
	root.name = "Tinders"
	add_child(root)
	for cz in range(cells):
		if (_stream_on or _in_async) and (cz % 3) == 0:
			await get_tree().process_frame
		for cx in range(cells):
			var gx := SPAWN_XZ.x - half + (cx + 0.5) * PICKUP_CELL + rng.randf_range(-3.0, 3.0)
			var gz := SPAWN_XZ.y - half + (cz + 0.5) * PICKUP_CELL + rng.randf_range(-3.0, 3.0)
			if not _spot_ok(gx, gz, 0.9, 20.0, 1.5):
				continue
			var th := ground_h(gx, gz)
			var tsite := _site(gx, gz, th, _slope_deg(gx, gz))
			# 0.18：60 m 圈内约 400 格，配额在扫描中后段凑满，
			# 不会全挤在西南角（旧版没有配额，同概率会把 112 m 圈塞爆）。
			if rng.randf() > 0.18 + 0.05 * tsite.x:
				continue
			# 按土层/裸岩权重决定这一格是木料还是燧石
			var grove := _grove_mask(gx, gz)
			var w := _tinder_weights(th, tsite.x, tsite.y, tsite.z, grove)
			var wood_p := w.x / maxf(w.x + w.y, 0.001)
			var is_wood := rng.randf() < wood_p
			# 拾取物都是小件，按中心地面放、只留 2 cm 嵌深
			var y := ground_h(gx, gz) - 0.02
			if is_wood:
				if made_wood >= GUAR_WOOD:
					continue
				# v22：木料改用专用拾取件 qt_item_log（不再借 deadwood 装饰）
				var sc := rng.randf_range(0.90, 1.20)
				if _place_tinder(root, "items/wood", gx, y, gz, sc, "wood",
						rng.randi_range(1, 2), PICKUP_RESPAWN):
					made_wood += 1
					_claim_item(gx, gz)
			else:
				if made_flint >= GUAR_FLINT:
					continue
				# v22：燧石改用专用拾取件 qt_item_flint（不再借小石头）
				var sc2 := rng.randf_range(0.90, 1.20)
				if _place_tinder(root, "items/flint", gx, y, gz, sc2, "flint", 1, PICKUP_RESPAWN):
					made_flint += 1
					_claim_item(gx, gz)
	_counts["tinders_wood"] = made_wood
	_counts["tinders_flint"] = made_flint
	print("[world][tinder] 出生保底：木料 %d/%d、燧石 %d/%d（各 %d 秒回填）"
		% [made_wood, GUAR_WOOD, made_flint, GUAR_FLINT, int(PICKUP_RESPAWN)])
	_spawn_fiber_patches(root, half, GUAR_FIBER)
	# 黏土只在河岸泥滩带出现，出生平原 60 m 内不一定有岸；
	# 这里放宽到旧的 112 m 圈，保证「开局能找到第一捧黏土」，其余靠区块级。
	_spawn_clay_pits(root, SPAWN_HALF, GUAR_CLAY)

## 植纤维：从高草丛采。
## 为什么不复用 _spawn_grass_cluster：那是**批量**（MultiMesh）铺的七千多丛，
## 整片合并成一个节点，没有任何一丛能单独被射线选中。要采就得单独实例化。
## 所以这里只挑一小撮（全图约 160 处）单独摆成可采集丛——
## 视觉上和周围批量草一致（同模型），但能点。
## 数量克制：纤维只需要够编两三根绳（每根 2 纤维），不需要满地图找。
const FIBER_CELL := 10.0
const FIBER_CHANCE := 0.12

func _spawn_fiber_patches(root: Node, half: float, quota: int) -> void:
	var cells := int(ceil(half * 2.0 / FIBER_CELL))
	var made := 0
	for cz in range(cells):
		for cx in range(cells):
			if made >= quota:
				break
			var gx := SPAWN_XZ.x - half + (cx + 0.5) * FIBER_CELL + rng.randf_range(-3.0, 3.0)
			var gz := SPAWN_XZ.y - half + (cz + 0.5) * FIBER_CELL + rng.randf_range(-3.0, 3.0)
			if not _spot_ok(gx, gz, 0.9, 18.0, 1.05):
				continue
			# 林缘与空地边缘草最密，也正是玩家会走的地方
			var grove := _grove_mask(gx, gz)
			if rng.randf() > FIBER_CHANCE * (0.5 + grove * 0.9):
				continue
			# v22：纤维有了专用两态模型；采空由 harvestable 换成 fiber_depleted
			var sc := rng.randf_range(0.90, 1.15)
			var y := _min_ground(gx, gz, 0.4) - 0.03
			var inst := _spawn_model("harvest/fiber_full", gx, y, gz, sc, false, 0.0, {}, false)
			if inst == null:
				continue
			var old := inst.get_parent()
			if old != null and old != root:
				old.remove_child(inst)
			root.add_child(inst)
			var hv_meta := {"res": "harvest/fiber_full", "kind": "harvest",
				"yield": "fiber", "yield_amount": rng.randi_range(1, 2)}
			_attach_harvestable(inst, hv_meta, "harvest/fiber_full", sc)
			_claim_item(gx, gz)
			_dump_res("fiber", gx, gz)
			made += 1
	_counts["fiber_patches"] = made
	print("[world][fiber] 出生保底：可采纤维 %d/%d 处" % [made, quota])

## 黏土：只在河岸泥滩上挖。
## 判定用**高度差**而不是离河心距离——河道有下切，同一水平距离的岸坡
## 高度能差两三米，用距离判会在陡岸上把黏土铺到坡顶去。
## 这正是「泥滩」那一段配色（WATER_Y+0.35 .. WATER_Y+1.4）的同一判据，
## 所以玩家看到的褐色泥地 == 能挖黏土的地方，视觉与规则一致。
const CLAY_CELL := 12.0

func _spawn_clay_pits(root: Node, half: float, quota: int) -> void:
	var cells := int(ceil(half * 2.0 / CLAY_CELL))
	var made := 0
	for cz in range(cells):
		for cx in range(cells):
			if made >= quota:
				break
			var gx := SPAWN_XZ.x - half + (cx + 0.5) * CLAY_CELL + rng.randf_range(-3.0, 3.0)
			var gz := SPAWN_XZ.y - half + (cz + 0.5) * CLAY_CELL + rng.randf_range(-3.0, 3.0)
			# 在格心周围找一圈，找第一个落在泥滩带里的点。
			# 判定区间必须与 _ground_color() 的泥滩段一致（现为 +0.6 .. +2.6），
			# 否则会出现「看着是褐色泥地、走过去却挖不了」。
			var found := false
			var px := gx
			var pz := gz
			for k in range(8):
				var a := TAU * float(k) / 8.0
				var rr := rng.randf_range(0.0, 6.0)
				var tx := gx + cos(a) * rr
				var tz := gz + sin(a) * rr
				var th := ground_h(tx, tz)
				if th >= WATER_Y + 0.6 and th < WATER_Y + 2.6 \
						and not _is_water(tx, tz) and _slope_deg(tx, tz) < 24.0:
					px = tx
					pz = tz
					found = true
					break
			if not found:
				continue
			if not _spot_ok(px, pz, 0.9, 20.0, 1.05):
				continue
			# v22：黏土坑独立建模（原来借 patch/dirt，只像一块泥地）
			var sc := rng.randf_range(0.90, 1.10)
			var y := _min_ground(px, pz, 0.55 * sc) - 0.02
			var inst := _spawn_model("clay/pit", px, y, pz, sc, false, 0.0, {}, false)
			if inst == null:
				continue
			var old := inst.get_parent()
			if old != null and old != root:
				old.remove_child(inst)
			root.add_child(inst)
			var hv_meta := {"res": "clay/pit", "kind": "harvest", "yield": "clay",
				"yield_amount": 1}
			_attach_harvestable(inst, hv_meta, "clay/pit", sc)
			_claim_item(px, pz)
			_dump_res("clay", px, pz)
			made += 1
	_counts["clay_pits"] = made
	print("[world][clay] 出生保底：可挖黏土 %d/%d 处" % [made, quota])

## 摆一处可拾取的倒木/碎石：模型 + 挂在它下面的 item_pickup。
## 这个会回填（respawn>0），而且必须关批处理。
##
## 这里要显式把节点从 _spawn_model 的临时父级挪到 root 下：
## _spawn_model 走 _world_add，会把节点挂到当前区块容器；
## 区块被流式卸载 free 掉时，这些可再生资源会**连节点一起消失**，
## 而它们本该是常驻的——玩家跑远再回来会发现木头没了，且永远不会再长。
func _place_tinder(root: Node, res: String, x: float, y: float, z: float,
		s: float, yield_kind: String, amount: int, respawn: float) -> bool:
	var inst := _spawn_model(res, x, y, z, s, false, 0.0, {}, false)
	if inst == null:
		return false
	var old := inst.get_parent()
	if old != null and old != root:
		old.remove_child(inst)
	root.add_child(inst)
	var p = ITEM_PICKUP.new()
	p.name = "ItemPickup"
	p.setup(res, {"yield": yield_kind, "yield_amount": amount, "respawn": respawn}, s)
	inst.add_child(p)
	inst.set_meta(&"res", res)
	_dump_res(yield_kind, x, z)
	return true

# ---------------------------------------------------------------- 区块级可再生资源
# 2026-11-18 最小闭环接线：木/燧石/纤维/黏土从「出生圈一次性」改为「区块级 + 出生圈保底」。
# 关键约束：
#   · 用**独立 RNG**（按世界格哈希播种）而不是主 rng —— 主 rng 的消费顺序一变，
#     同种子下的树/石/草会整体重排；这里不碰主随机流。
#   · 节点留在当前区块容器里（_spawn_model 的默认父级），区块卸载时一起消失；
#     回来重建时按同一哈希重新生成，等同于「资源自己长回来」，不会永久累积节点。
#   · 6 m 网格可被 CHUNK=60 整除，且区块边界在 ±30（也是 6 的倍数），
#     只处理「格心落在 rect 内」的格即可保证相邻区块不重不漏。
#   · 落点在格内抖 ±2.2 m，所以个别件会越过区块边 2 m —— 它归生成它的区块所有，
#     不影响「每格只算一次」，卸载时最多带走一件，不会重复生成。
const RES_CELL := 6.0

# 资源分布取证（只读调试）：--res-dump=<绝对路径.csv>
# 每放下一件资源就追加一行 kind,x,z；用于离线画二维散点图，不参与任何生成逻辑。
var _res_dump_path := ""
var _res_dump_ready := false

func _dump_res(kind: String, x: float, z: float) -> void:
	if not _res_dump_ready:
		_res_dump_ready = true
		for a in OS.get_cmdline_user_args():
			if a.begins_with("--res-dump="):
				_res_dump_path = a.substr(11).strip_edges()
		if _res_dump_path != "":
			var fw := FileAccess.open(_res_dump_path, FileAccess.WRITE)
			if fw != null:
				fw.store_line("kind,x,z")
				fw.close()
	if _res_dump_path == "":
		return
	var fa := FileAccess.open(_res_dump_path, FileAccess.READ_WRITE)
	if fa == null:
		return
	fa.seek_end()
	fa.store_line("%s,%.2f,%.2f" % [kind, x, z])
	fa.close()

func _spawn_chunk_resources(rect: Rect2) -> void:
	var x0 := rect.position.x
	var z0 := rect.position.y
	var x1 := x0 + rect.size.x
	var z1 := z0 + rect.size.y
	var ix0 := int(floor((x0 - SPAWN_XZ.x) / RES_CELL))
	var ix1 := int(ceil((x1 - SPAWN_XZ.x) / RES_CELL))
	var iz0 := int(floor((z0 - SPAWN_XZ.y) / RES_CELL))
	var iz1 := int(ceil((z1 - SPAWN_XZ.y) / RES_CELL))
	var made_w := 0
	var made_f := 0
	var made_b := 0
	var made_c := 0
	var made_m := 0
	for iz in range(iz0, iz1):
		for ix in range(ix0, ix1):
			var cx := SPAWN_XZ.x + (float(ix) + 0.5) * RES_CELL
			var cz := SPAWN_XZ.y + (float(iz) + 0.5) * RES_CELL
			# 格心不在本 rect 内就不处理：保证区块之间不重不漏
			if cx < x0 or cx >= x1 or cz < z0 or cz >= z1:
				continue
			if _glass_cut_on and Vector2(cx, cz).distance_to(_glass_site) < GLASS_R + 10.0:
				continue
			var rr := RandomNumberGenerator.new()
			rr.seed = hash([_region_seed, ix, iz, 0x5EED])
			var h := ground_h(cx, cz)
			if h < WATER_Y + 0.15:
				continue
			var slope := _slope_deg(cx, cz)
			var site := _site(cx, cz, h, slope)
			var wet := site.x
			var soil := site.y
			var rock := site.z
			var grove := _grove_mask(cx, cz)
			var wood_p := 0.08 * (0.55 + 0.75 * soil) * (0.55 + 0.55 * grove)
			var flint_p := 0.045 * (0.55 + 0.9 * rock)
			# 概率仍按格心求值（不扰动密度与生境），落点抖出格心 ±2.2 m：
			# 之前直接落在格心，214 个环境件坐标全是 6 m 整数，实机读作点阵。
			var spot := _jitter_cell(cx, cz, rr)
			var placed := false
			# 木：拾取件（item_pickup），捡完 90 s 回填
			if rr.randf() < wood_p and _spot_ok(spot.x, spot.y, 0.9, 24.0, 1.2) \
					and _mine_strength(spot.x, spot.y) <= 0.03:
				var ws := rr.randf_range(0.90, 1.20)
				if _place_pickup_local("items/wood", spot.x,
						ground_h(spot.x, spot.y) - 0.02, spot.y, ws,
						"wood", rr.randi_range(1, 2), rr.randf() * TAU):
					made_w += 1
					_claim_item(spot.x, spot.y)
					placed = true
			# 燧石：同格不再被木直接挤掉——已落一件时换一个格内点，概率乘 0.35
			var fspot := spot
			var fp := flint_p
			if placed:
				fspot = _jitter_cell(cx, cz, rr)
				fp *= 0.35
			if rr.randf() < fp and _spot_ok(fspot.x, fspot.y, 0.9, 24.0, 1.2):
				var fs := rr.randf_range(0.90, 1.20)
				if _place_pickup_local("items/flint", fspot.x,
						ground_h(fspot.x, fspot.y) - 0.02, fspot.y, fs,
						"flint", 1, rr.randf() * TAU):
					made_f += 1
					_claim_item(fspot.x, fspot.y)
					placed = true
			# 纤维：两态采集源（full / depleted 换件）
			# 2026-12-04 用户口径「资源点太集中」：旧窗口 smoothstep(0.05,0.30,wet) 把
			# 纤维全锁在水边湿带，旱地一株没有。放宽到 (0.00,0.12)，并把基础概率
			# 0.09 → 0.07（总量略降、覆盖面变广）。
			var bspot := spot
			var bp := 0.07 * (0.45 + 0.55 * soil) \
					* smoothstep(0.00, 0.12, wet) * (1.0 - smoothstep(0.90, 1.0, wet)) \
					* (1.0 - clampf(rock * 1.15, 0.0, 0.85))
			if placed:
				bspot = _jitter_cell(cx, cz, rr)
				bp *= 0.35
			if rr.randf() < bp and _spot_ok(bspot.x, bspot.y, 0.9, 22.0, 1.1) \
					and _mine_strength(bspot.x, bspot.y) <= 0.03:
				var bs := rr.randf_range(0.90, 1.15)
				var by := _min_ground(bspot.x, bspot.y, 0.4) - 0.03
				var bmeta := {"res": "harvest/fiber_full", "kind": "harvest",
					"yield": "fiber", "yield_amount": rr.randi_range(1, 2)}
				var binst := _spawn_model("harvest/fiber_full", bspot.x, by, bspot.y, bs, false,
					0.0, bmeta, false, Color(0, 0, 0, 0), 1.0, rr.randf() * TAU)
				if binst != null:
					_attach_harvestable(binst, bmeta, "harvest/fiber_full", bs)
					made_b += 1
					_dump_res("fiber", bspot.x, bspot.y)
					_claim_item(bspot.x, bspot.y)
			# 菌群（2026-11-18 美观指导 5）：只长在树荫腐殖质里，而且必须成团——
			# 每格至多一片，3~5 簇挤在 2 m 内，林下因此多出可记忆的小地标。
			# 随机量全部取自本格种子 rr，区块之间不重不漏（和木/燧石/纤维同一套口径）。
			# 2026-11-21 雪原实拍：h=122 m 的雪坡上仍冒出整片红蘑菇，
			# 因为这里只看 grove、不看高度。雪线以上直接不生菌群（和可采菌同口径）。
			if h < 86.0 and grove > 0.55 and rr.randf() < 0.055 and _spot_ok(cx, cz, 1.0, 24.0, 1.2) \
					and _mine_strength(cx, cz) <= 0.03:
				var fn := 3 + int(rr.randf() * 3.0)
				for fk in range(fn):
					var fa := rr.randf() * TAU
					var fr := rr.randf_range(0.6, 2.0)
					var fx := cx + cos(fa) * fr
					var fz := cz + sin(fa) * fr
					if _is_water(fx, fz) or _slope_deg(fx, fz) > 26.0:
						continue
					var fy := ground_h(fx, fz)
					_spawn_model("props/mushroom_cluster", fx, fy, fz,
						rr.randf_range(0.70, 1.15), false, 0.0, {}, false,
						Color(0, 0, 0, 0), 1.0, rr.randf() * TAU)
					made_m += 1
					_dump_res("mushroom", fx, fz)
	# 黏土单独一趟：12 m 网格 + 8 向 6 m 搜索（与出生保底 _spawn_clay_pits 同一口径）。
	# 为什么不并进上面的 6 m 格：泥滩带是「高度窗口 + 窄条」，6 m 格内只采样 ±3 m
	# 会整片漏掉（实测 25 块全 0，而出生保底同一判据能挖到 2 处）。
	var cc0 := int(floor((x0 - SPAWN_XZ.x) / CLAY_CELL))
	var cc1 := int(ceil((x1 - SPAWN_XZ.x) / CLAY_CELL))
	var cr0 := int(floor((z0 - SPAWN_XZ.y) / CLAY_CELL))
	var cr1 := int(ceil((z1 - SPAWN_XZ.y) / CLAY_CELL))
	for cz2 in range(cr0, cr1):
		for cx2 in range(cc0, cc1):
			var gx := SPAWN_XZ.x + (float(cx2) + 0.5) * CLAY_CELL
			var gz := SPAWN_XZ.y + (float(cz2) + 0.5) * CLAY_CELL
			if gx < x0 or gx >= x1 or gz < z0 or gz >= z1:
				continue
			var rr2 := RandomNumberGenerator.new()
			rr2.seed = hash([_region_seed, cx2, cz2, 0xC1A7])
			# 0.55：每块 5×5 个 12 m 格，约 7 格会去找泥滩；找到才放，找不到不占内容
			if rr2.randf() > 0.55:
				continue
			var mp := _find_mud_spot(gx, gz, rr2)
			if mp == Vector2.INF:
				continue
			if not _spot_ok(mp.x, mp.y, 0.9, 22.0, 1.1):
				continue
			var cs2 := rr2.randf_range(0.90, 1.10)
			var cy := _min_ground(mp.x, mp.y, 0.55 * cs2) - 0.02
			var cmeta := {"res": "clay/pit", "kind": "harvest",
				"yield": "clay", "yield_amount": 1}
			var cinst := _spawn_model("clay/pit", mp.x, cy, mp.y, cs2, false,
				0.0, cmeta, false, Color(0, 0, 0, 0), 1.0, rr2.randf() * TAU)
			if cinst != null:
				_attach_harvestable(cinst, cmeta, "clay/pit", cs2)
				made_c += 1
				_dump_res("clay", mp.x, mp.y)
				_claim_item(mp.x, mp.y)
	_counts["res_wood"] = int(_counts.get("res_wood", 0)) + made_w
	_counts["res_flint"] = int(_counts.get("res_flint", 0)) + made_f
	_counts["res_fiber"] = int(_counts.get("res_fiber", 0)) + made_b
	_counts["res_clay"] = int(_counts.get("res_clay", 0)) + made_c
	if "--res-dbg=1" in OS.get_cmdline_user_args():
		print("[world][res] rect=%s 木%d 燧%d 纤%d 黏%d 菌%d"
			% [rect, made_w, made_f, made_b, made_c, made_m])

## 区块级资源拾取件：挂在当前区块容器里（不挪到常驻 root），区块卸载即回收。
func _place_pickup_local(res: String, x: float, y: float, z: float, s: float,
		yield_kind: String, amount: int, yaw: float) -> bool:
	var inst := _spawn_model(res, x, y, z, s, false, 0.0, {}, false,
		Color(0, 0, 0, 0), 1.0, yaw)
	if inst == null:
		return false
	var p = ITEM_PICKUP.new()
	p.name = "ItemPickup"
	p.setup(res, {"yield": yield_kind, "yield_amount": amount, "respawn": PICKUP_RESPAWN}, s)
	inst.add_child(p)
	inst.set_meta(&"res", res)
	_dump_res(yield_kind, x, z)
	return true

## 格内抖动点：格心 ±2.2 m（< 半格，相邻区块不会重复处理同一格）。
func _jitter_cell(cx: float, cz: float, rr: RandomNumberGenerator) -> Vector2:
	return Vector2(cx + rr.randf_range(-2.2, 2.2), cz + rr.randf_range(-2.2, 2.2))

## 在格心周围找泥滩带上的落点；找不到返回 Vector2.INF。
## 与出生保底 _spawn_clay_pits 同一口径：8 个方向 × 半径 0~6 m + 高度窗口
## （WATER_Y+0.6 .. +2.6）+ 非水 + 缓坡。rr 由调用方提供，保持区块确定性。
func _find_mud_spot(x: float, z: float, rr: RandomNumberGenerator) -> Vector2:
	for k in range(8):
		var a := TAU * float(k) / 8.0
		var rad := rr.randf_range(0.0, 6.0)
		var tx := x + cos(a) * rad
		var tz := z + sin(a) * rad
		var th := ground_h(tx, tz)
		if th >= WATER_Y + 0.6 and th < WATER_Y + 2.6 \
				and not _is_water(tx, tz) and _slope_deg(tx, tz) < 24.0:
			return Vector2(tx, tz)
	return Vector2.INF

# ================================================================ 野生生物
# 生物按「格」投放：把全图切成 CREATURE_CELL 米见方的格，逐格掷一次骰子。
# 为什么按格而不是按「随机撒 N 只」：
#   · 按格掷骰，密度天然是每平方米恒定的，改地图大小不用重调数量；
#   · 格子坐标可以直接进 rng 的种子，同一 seed 每次生成结果完全一致（可复现 bug）。
# 每个生态区给不同概率与不同物种表——「苍翠多鹿、焰秋多野猪、蓝月夜里出狼」
# 这条地方性如果只靠随机物种是表达不出来的。
# 物种由地形决定，见 _spawn_creatures。

func _spawn_creatures() -> void:
	# 出生营地半径内不投生物：玩家一睁眼就被野猪顶，那不叫难度，叫劝退。
	const SAFE_R := 16.0
	# 狼的额外净空：SAFE_R 只挡"睁眼被顶"，挡不住"走两步遇狼"。
	# 实测（2026-11-20 冒烟）：26 只里 wolf 11（42%），因为出生点 h≈36.9 天生过 ch>26 阈值。
	const WOLF_SAFE_R := 60.0
	# 候选圈从 SPAWN_HALF(112) 扩到 190 m：**狼住在高处/干处**，
	# 出生点一旦落在低平原（P1b 随机出生后很常见），112 m 圈内根本没有狼的合法点，
	# 配额会直接饿死 → 整局看不到一只狼（实测 deer 18 / boar 8 / wolf 0）。
	# 扩圈只影响"生物在哪片地放"，不影响资源保底（保底仍然用 SPAWN_HALF=112）。
	const CREATURE_HALF := 190.0
	var half := CREATURE_HALF
	# 格数必须跟着 half 走：原来这里写死 SPAWN_HALF，扩圈后格子仍然只铺 112 m，
	# 等于"圈说 190、实际只扫了一半"，实测候选只剩 15 个（26 只都投不满）。
	var cells := int(ceil(half * 2.0 / CREATURE_CELL))
	var made := 0
	var root := Node3D.new()
	root.name = "Creatures"
	add_child(root)
	_creature_root = root
	# 补生随机流与主生成流分离：主 rng 的消耗次数改变会连带改变后续布点，
	# 而补生发生在运行时、次数由玩家行为决定，必须用自己的流。
	_creature_rng.seed = int(seed_value) * 104729 + 7
	# 先收全部候选格，再按上限抽样。
	# 旧版是「边扫边投 + 到 26 就 break」，名额被 cz/cx 顺序扫到的地图一角吃满：
	# 生物挤在同一边、出生点周围反而稀疏，而那一角恰好是高地，物种全落到狼头上
	# （实测 26 只里 deer 0 / boar 11 / wolf 15，整张图没有一只鹿）。
	var cands: Array[Dictionary] = []
	_set_gen_stage("生物", 0.93)
	for cz in range(cells):
		for cx in range(cells):
			# 格心 + 格内抖动：纯格心会有肉眼可见的「棋盘感」
			var gx := SPAWN_XZ.x - half + (cx + 0.5) * CREATURE_CELL + rng.randf_range(-4.0, 4.0)
			var gz := SPAWN_XZ.y - half + (cz + 0.5) * CREATURE_CELL + rng.randf_range(-4.0, 4.0)
			# 净空圈绑出生点（原来绑已下线的老村庄 (-4, 2)）
			if Vector2(gx, gz).distance_to(SPAWN_XZ) < SAFE_R:
				continue
			if _is_water(gx, gz):
				continue
			var sl := _slope_deg(gx, gz)
			# 陡坡不投：生物没有攀爬逻辑，放在 40° 坡上会一路滑到坡底
			if sl > 22.0:
				continue
			var ch := ground_h(gx, gz)
			var csite := _site(gx, gz, ch, sl)
			var chance := 0.18 + 0.22 * smoothstep(0.15, 0.60, csite.x) + 0.10 * (1.0 - csite.z)
			if rng.randf() > chance:
				continue
			cands.append({"p": Vector2(gx, gz), "ch": ch, "site": csite})
		# 候选扫描约 0.3 s：按 4 行让一帧，流式/async 才生效（同步路径判据恒假）。
		if (_stream_on or _in_async) and (cz & 3) == 3:
			await get_tree().process_frame
	# Fisher-Yates 打乱（走本区块 rng，同一 seed 仍完全可复现）
	for i in range(cands.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp: Dictionary = cands[i]
		cands[i] = cands[j]
		cands[j] = tmp
	# 抽样后投放：名额摊到全图，而不是按格序集中到一角
	#
	# ---- 配额投放（2026-11-20 改）----
	# 上一版是「每个点掷一次物种概率」，问题不在概率本身，而在**总数固定、各物种数是掷出来的**：
	# 只要别处多消耗一次 rng（本轮只是把黏土保底 2→3），整张图的随机流就错位，
	# 同一 seed 下狼占比从 15% 跳到 27%。也就是说"15%"从来不是设计值，是运气值。
	# 现在改成：**比例是设计值（QUOTA），rng 只决定"哪一只落哪个点"**。
	# 地形闸门一条都没放宽：狼仍然只在 60 m 外且 (h>42 或 干) 的地方。
	var left := CREATURE_QUOTA.duplicate()
	var picks: Array[Dictionary] = []
	var used := {}
	for i in range(cands.size()):
		if picks.size() >= CREATURE_MAX:
			break
		var cd: Dictionary = cands[i]
		var pos: Vector2 = cd["p"]
		var ch: float = cd["ch"]
		var csite: Vector4 = cd["site"]
		# 狼的两道闸：①出生 60 m 内不投（见 WOLF_SAFE_R）；②高度阈值 42 m，
		# 与 highland 判据对齐——否则新手村（h≈36.9）周围狼比鹿多。
		var wolf_ok := pos.distance_to(SPAWN_XZ) > WOLF_SAFE_R \
			and (ch > 42.0 or csite.z > 0.42)
		var boar_ok := csite.x > 0.62 or ch < 10.0
		# 稀缺优先：狼的合法点最少，所以先分狼，再分猪，鹿兜底
		var kind := ""
		if wolf_ok and int(left["wolf"]) > 0:
			kind = "wolf"
		elif boar_ok and int(left["boar"]) > 0:
			kind = "boar"
		elif int(left["deer"]) > 0:
			kind = "deer"
		else:
			# 狼/猪配额还剩，但这个点只够当鹿：留给后面的点，这里跳过而不是乱塞
			continue
		left[kind] = int(left[kind]) - 1
		picks.append({"p": pos, "ch": ch, "kind": kind})
		used[i] = true
	# 配额凑不满时（比如一张图合法狼点不足 4 个），用鹿把名额补齐：
	# 宁可多两只鹿，也不要"世界比设计少 6 只生物"。
	if picks.size() < CREATURE_MAX:
		for i in range(cands.size()):
			if picks.size() >= CREATURE_MAX:
				break
			if used.has(i):
				continue
			var cd3: Dictionary = cands[i]
			picks.append({"p": cd3["p"], "ch": cd3["ch"], "kind": "deer"})

	var t_inst := Time.get_ticks_usec()
	for pk in picks:
		var kind: String = pk["kind"]
		var pkp: Vector2 = pk["p"]
		var pkh: float = pk["ch"]
		var inst = CREATURE.new()
		# setup 必须在 add_child 之前：_ready() 里要按 kind 建几何与碰撞
		inst.setup(kind)
		inst.name = "%s_%d" % [kind, made]
		inst.position = Vector3(pkp.x, _min_ground(pkp.x, pkp.y, 0.5) + 0.05, pkp.y)
		root.add_child(inst)
		made += 1
		# 单只生物要建几何+碰撞（实测 20~40 ms）：按时间片让帧，
		# 让单帧最多吃一只的预算，而不是固定 6 只叠成 200 ms 的尖峰。
		if (_stream_on or _in_async) and (Time.get_ticks_usec() - t_inst >= 8000):
			await get_tree().process_frame
			t_inst = Time.get_ticks_usec()
	_counts["creatures_spawn"] = made
	if made == 0:
		# 一只都没投出来是「世界生成静默失效」的典型样子：玩家走遍全图看不到活物，
		# 却没有任何报错。宁可吵一声。
		push_warning("[world][creature] 未投出任何生物（检查 CREATURE_CHANCE / 水域 / 坡度过滤）")
	# 物种分布日志：一眼看出某物种是否被地形判据饿死
	var kd := {"deer": 0, "boar": 0, "wolf": 0}
	for c in root.get_children():
		var nm := String(c.name)
		for k in kd.keys():
			if nm.begins_with(String(k)):
				kd[k] += 1
	var wolf_near := _nearest_wolf_dist(root)
	print("[world][creature] 投放 %d 只 %s 狼最近 %s"
		% [made, kd, "无" if wolf_near >= 9999.0 else "%.0f m" % wolf_near])

## 诊断：狼离出生点最近多少米。配额法只保证"数量"，不保证"位置"——
## 这条日志是那道 60 m 闸门的实测凭证，改了闸门就能立刻看出来。
func _nearest_wolf_dist(root: Node) -> float:
	var d := 9999.0
	for c in root.get_children():
		if String(c.name).begins_with("wolf"):
			var gp := (c as Node3D).global_position
			d = minf(d, Vector2(gp.x, gp.z).distance_to(SPAWN_XZ))
	return d

# ================================================================ 运行期生态
## 真实出生营地中心（世界坐标）。player.respawn() 的唯一来源：
## SPAWN_XZ 是每局随机选出来的，而玩家死亡后曾固定回写死默认坐标 (2049,1274)，
## 随机出生时会被扔到几百米外的旧点位。这里统一从世界自己的出生点取。
func spawn_point() -> Vector3:
	return Vector3(SPAWN_XZ.x, ground_h(SPAWN_XZ.x, SPAWN_XZ.y) + 1.2, SPAWN_XZ.y)

# ================================================================ 草原垂直切片
## 出生群落最终 id（plain / lake / forest ...）。quest 用它决定是否插入石环两步。
## 在 _phase_layers 里矿区/水源/冷地/玻璃原都选完之后才写，避免把「附近有矿」
## 误判成矿区。
func spawn_biome() -> String:
	return spawn_biome_id

## 出生群落是否已经判定完（切片是否插入任务链的唯一闸门）。
func spawn_ready() -> bool:
	return _spawn_biome_ready

func plains_slice_active() -> bool:
	return _spawn_biome_ready and _plains_slice_on

func plains_slice_site() -> Vector3:
	if not plains_slice_active():
		return Vector3(1e20, 0.0, 0.0)
	return Vector3(_plains_site.x, ground_h(_plains_site.x, _plains_site.y), _plains_site.y)

## 石环完成后由 quest 调用：给地标打 done，survival 据此提供环内保温。
## 旧存档读档时 quest 也会再调一次，所以这里必须可重复调用。
func set_plains_slice_done() -> void:
	_plains_slice_finished = true
	for n in get_tree().get_nodes_in_group(&"slice_shrine"):
		if n != null and is_instance_valid(n):
			n.set_meta(&"done", true)

func plains_slice_done() -> bool:
	return _plains_slice_finished

## 把某个 GLB 从生成器默认父级挪到常驻的切片根下。
## 切片根带世界坐标，所以要先把 _spawn_model 算完 pivot/贴地后的世界位置记下来，
## 再换算成局部坐标；直接按入参 y 写会在一半带 pivot 的资产上错位。
func _slice_model(root: Node3D, res: String, x: float, y: float, z: float,
		s: float, collide: bool, col_r: float, yaw: float,
		allow_batch: bool = true) -> Node3D:
	var inst := _spawn_model(res, x, y, z, s, collide, col_r, {}, allow_batch,
		Color(0, 0, 0, 0), 1.0, yaw)
	if inst == null:
		return null
	var wp := inst.position
	var old := inst.get_parent()
	if old != null and old != root:
		old.remove_child(inst)
	root.add_child(inst)
	inst.position = wp - root.position
	return inst

## 清掉石环占地内已经铺好的树与群落植被：树会挡住环心，
## 植被会在火塘上长草。只删 tree / biome_veg 两组，不碰地形与建筑。
func _clear_slice_area(c: Vector2, r: float) -> void:
	for g in [&"tree", &"biome_veg"]:
		for n in get_tree().get_nodes_in_group(g):
			var n3 := n as Node3D
			if n3 == null or not is_instance_valid(n3):
				continue
			var dx := n3.global_position.x - c.x
			var dz := n3.global_position.z - c.y
			if dx * dx + dz * dz <= r * r:
				n3.queue_free()

## 守环野猪：唯一一只带领地行为的野猪。数值在 creature.setup_guard 里按
## 0.62 HP / 0.60 伤害缩一档——石斧能打，空手会被顶死。
func _create_guard_boar(x: float, z: float) -> void:
	if _creature_root == null or not is_instance_valid(_creature_root):
		return
	var y := _min_ground(x, z, 0.5) + 0.05
	var inst = CREATURE.new()
	inst.setup("boar")
	if inst.has_method("setup_guard"):
		inst.call("setup_guard", Vector3(x, y, z), 0.62, 0.60)
	inst.name = "boar_guard"
	inst.position = Vector3(x, y, z)
	inst.set_meta(&"slice_guard", true)
	_creature_root.add_child(inst)

## 铺「风语石环」：7 立石 + 北侧界石 + 环心火塘 + 5 丛浆果 + 1 头守环野猪。
## 全部复用现有 GLB（rocks/stone_circle / props/totem / harvest/berry_full），
## 不新增资产键，也不改地形。
func _build_plains_slice() -> void:
	if _plains_slice_built:
		return
	_plains_slice_built = true
	if not _plains_slice_on:
		return
	var root := Node3D.new()
	root.name = "PlainsSlice"
	var cy := ground_h(_plains_site.x, _plains_site.y)
	root.position = Vector3(_plains_site.x, cy, _plains_site.y)
	root.add_to_group(&"slice_shrine")
	root.set_meta(&"radius", PLAINS_SLICE_SHRINE_R)
	root.set_meta(&"done", false)
	add_child(root)
	_clear_slice_area(_plains_site, PLAINS_SLICE_CLEAR_R + 1.0)

	# 环心火塘：一块压实的深色石台。它不是建筑，只是告诉玩家「火放这里」。
	var pad := MeshInstance3D.new()
	pad.name = "FirePad"
	var cm := CylinderMesh.new()
	cm.top_radius = 1.35
	cm.bottom_radius = 1.55
	cm.height = 0.06
	cm.radial_segments = 14
	pad.mesh = cm
	var pm := StandardMaterial3D.new()
	pm.albedo_color = Color(0.30, 0.28, 0.24)
	pm.roughness = 1.0
	pad.material_override = pm
	pad.position = Vector3(0.0, 0.04, 0.0)
	root.add_child(pad)

	# 7 块立石：半径略微错落，避免读成一圈等距栅栏。
	for i in range(7):
		var a := TAU * float(i) / 7.0 + 0.22
		var rr := PLAINS_SLICE_RING_R + (0.35 if i % 2 == 0 else -0.25)
		var wx := _plains_site.x + cos(a) * rr
		var wz := _plains_site.y + sin(a) * rr
		var s := 0.95 + 0.18 * float(i % 3)
		var y := _rock_y("stone_circle", wx, wz, s)
		var inst := _slice_model(root, "rocks/stone_circle", wx, y, wz, s,
			true, float(ROCK_RADIUS.get("stone_circle", 0.93)) * s, a + PI * 0.5)
		if inst != null:
			inst.name = "RingStone%d" % i

	# 界石：环北侧一件竖向图腾，远近都能认出「这里不是随机石堆」。
	var tx := _plains_site.x
	var tz := _plains_site.y - PLAINS_SLICE_RING_R - 1.8
	var ty := ground_h(tx, tz) - 0.02
	var totem := _slice_model(root, "props/totem", tx, ty, tz, 1.15,
		true, 0.45, 0.0)
	if totem != null:
		totem.name = "WindTotem"

	# 浆果：t3 的食物保底，也是玩家愿意再回石环的理由。
	var berry_offsets := [
		Vector2(9.5, 1.5), Vector2(-8.6, 4.2), Vector2(-7.8, -6.1),
		Vector2(4.0, -9.2), Vector2(10.4, -4.6),
	]
	var made_berry := 0
	for bi in range(berry_offsets.size()):
		var off := berry_offsets[bi] as Vector2
		var bx := _plains_site.x + off.x
		var bz := _plains_site.y + off.y
		if _is_water(bx, bz) or _slope_deg(bx, bz) > 18.0:
			continue
		var bs := 1.0 + 0.06 * float(bi % 3)
		var by := _min_ground(bx, bz, 0.4) - 0.03
		var berry := _slice_model(root, "harvest/berry_full", bx, by, bz, bs,
			false, 0.0, float(bi) * 1.7, false)
		if berry == null:
			continue
		berry.name = "RingBerry%d" % bi
		_attach_harvestable(berry, {"res": "harvest/berry_full", "kind": "harvest",
			"yield": "berries", "yield_amount": 2, "respawn_time": 90.0},
			"harvest/berry_full", bs)
		made_berry += 1

	# 守环野猪：放在环外 11.5 m，玩家进环心才触发领地反击。
	# 环带只保证 11 m 内无水，11.5 m 可能贴到岸边，所以四向各试一次。
	var guard_made := false
	for k in range(4):
		var ga := 1.35 + TAU * float(k) / 4.0
		var gx := _plains_site.x + cos(ga) * 11.5
		var gz := _plains_site.y + sin(ga) * 11.5
		if _is_water(gx, gz) or _slope_deg(gx, gz) > 18.0:
			continue
		_create_guard_boar(gx, gz)
		guard_made = true
		break
	print("[world][slice] %s 已铺：7 立石 + 界石 + %d 浆果 + 守环野猪=%s"
		% [PLAINS_SLICE_NAME, made_berry, "1" if guard_made else "0"])

## 存活生物数（尸体 is_dead() 立刻为真，不等它 2.2 s 后 queue_free）。
func _alive_creature_count() -> int:
	var n := 0
	for c in get_tree().get_nodes_in_group(&"creature"):
		if not is_instance_valid(c):
			continue
		if c.has_method("is_dead") and bool(c.call("is_dead")):
			continue
		n += 1
	return n

## 按配额缺口挑下一个该补的物种：缺得最多的优先。
## 不用随机，是为了让「狼 4 / 猪 8 / 鹿 14」的比例在长期运行后仍然成立。
func _respawn_kind() -> String:
	var counts := {"wolf": 0, "boar": 0, "deer": 0}
	for c in get_tree().get_nodes_in_group(&"creature"):
		if not is_instance_valid(c):
			continue
		if c.has_method("is_dead") and bool(c.call("is_dead")):
			continue
		var kv = c.get("_kind")
		var k := String(kv) if kv != null else ""
		if counts.has(k):
			counts[k] = int(counts[k]) + 1
	var best := "deer"
	var best_gap := -999
	for k in CREATURE_QUOTA.keys():
		var gap := int(CREATURE_QUOTA[k]) - int(counts.get(k, 0))
		if gap > best_gap:
			best_gap = gap
			best = String(k)
	return best

## 物种的地形闸门。与 _spawn_creatures 初次投放的口径保持一致：
## 狼在高处/干处，野猪在湿处/低处，鹿兜底。
func _creature_site_ok(kind: String, h: float, site: Vector4) -> bool:
	match kind:
		"wolf":
			return h > 42.0 or site.z > 0.42
		"boar":
			return site.x > 0.62 or h < 10.0
		_:
			return true

## 在世界里新建一只生物。统一走这里，初始投放与运行期补生共用同一套几何/命名/落地。
func _create_creature(kind: String, x: float, z: float) -> Node3D:
	var inst = CREATURE.new()
	# setup 必须在 add_child 之前：_ready() 里要按 kind 建几何与碰撞
	inst.setup(kind)
	_creature_seq += 1
	inst.name = "%s_r%d" % [kind, _creature_seq]
	inst.position = Vector3(x, _min_ground(x, z, 0.5) + 0.05, z)
	_creature_root.add_child(inst)
	return inst

## 在玩家周围「已加载的区块」里补一只。返回是否成功。
## 选点顺序：随机挑一个已加载区块 → 区块内随机构点 → 距离/水/坡/地标/物种地形闸。
## 之所以不直接随机世界坐标：未加载区块没有碰撞体，生物落下去会一直掉。
func _respawn_one_creature() -> bool:
	if _creature_root == null or not is_instance_valid(_creature_root):
		return false
	var pn := get_node_or_null("Player") as Node3D
	if pn == null or not is_instance_valid(pn):
		return false
	var pp := pn.global_position
	var pc := _chunk_of(pp)
	var want := _respawn_kind()
	for attempt in 48:
		var cc := pc + Vector2i(
			_creature_rng.randi_range(-CHUNK_RADIUS, CHUNK_RADIUS),
			_creature_rng.randi_range(-CHUNK_RADIUS, CHUNK_RADIUS))
		if not _chunks.has(cc):
			continue
		var rect := _chunk_rect(cc)
		# 贴边 6 m 内不选：区块交界处的碰撞/高度可能还没齐
		var x := _creature_rng.randf_range(rect.position.x + 6.0, rect.end.x - 6.0)
		var z := _creature_rng.randf_range(rect.position.y + 6.0, rect.end.y - 6.0)
		var d := Vector2(x, z).distance_to(Vector2(pp.x, pp.z))
		if d < CREATURE_RESPAWN_MIN_DIST or d > CREATURE_RESPAWN_MAX_DIST:
			continue
		if _is_water(x, z) or _water_within(x, z, 5.0):
			continue
		if _near_water_source(x, z, 2.0):
			continue
		if _in_poi(x, z, 10.0) or _in_settlement(x, z, 8.0):
			continue
		var sl := _slope_deg(x, z)
		if sl > 22.0:
			continue
		var h := ground_h(x, z)
		var site := _site(x, z, h, sl)
		var kind := want
		if not _creature_site_ok(kind, h, site):
			# 缺口物种的合法点在这块地不合适：本只降级成鹿，不让补生卡死
			kind = "deer"
		if not _creature_site_ok(kind, h, site):
			continue
		_create_creature(kind, x, z)
		return true
	return false

## 每 12 s 查一次缺口；一次最多补 2 只封顶，避免玩家走进空区块时瞬间刷一群。
func _tick_creature_replenish(delta: float) -> void:
	if _creature_root == null or not is_instance_valid(_creature_root):
		return
	if not is_inside_tree() or get_tree() == null:
		return
	_creature_replenish_t += delta
	if _creature_replenish_t < CREATURE_REPLENISH_INTERVAL:
		return
	_creature_replenish_t = 0.0
	var alive := _alive_creature_count()
	if alive >= CREATURE_MAX:
		return
	var need := mini(CREATURE_REPLENISH_BATCH, CREATURE_MAX - alive)
	for i in need:
		if not _respawn_one_creature():
			break

## 树倒了但先不销毁：隐藏 + 关碰撞，TREE_REGROW_TIME 后原地长回来。
## 由 tools.gd 在「砍倒结算」时调用；返回 true 表示 world_gen 已接管。
## 节点仍归区块所有：区块卸载时它会随容器一起消失，_tick_fell_trees 按 instance
## 有效性丢弃记录即可；区块重新加载时会自然生成一棵完整的树。
func fell_tree(tree: Node) -> bool:
	if tree == null or not is_instance_valid(tree) or not (tree is Node3D):
		return false
	var n3 := tree as Node3D
	if n3.has_meta(&"fell_pending"):
		return false
	var bodies: Array = []
	for c in n3.get_children():
		if c is StaticBody3D:
			var b := c as StaticBody3D
			bodies.append({"node": b, "layer": b.collision_layer})
			# 立刻关：树已经倒下了，不能让同一帧的下一次射线再砍到它
			b.collision_layer = 0
			b.collision_mask = 0
	n3.visible = false
	n3.set_meta(&"fell_hp", float(n3.get_meta(&"chop_hp", 3.0)))
	n3.set_meta(&"chop_hp", 0.0)
	n3.set_meta(&"fell_pending", true)
	_fell_trees.append({"node": n3, "t": TREE_REGROW_TIME, "bodies": bodies})
	return true

func _tick_fell_trees(delta: float) -> void:
	if _fell_trees.is_empty():
		return
	for i in range(_fell_trees.size() - 1, -1, -1):
		var e: Dictionary = _fell_trees[i]
		var n = e.get("node")
		if n == null or not is_instance_valid(n):
			_fell_trees.remove_at(i)
			continue
		var t := float(e.get("t", 0.0)) - delta
		e["t"] = t
		if t > 0.0:
			continue
		var n3 := n as Node3D
		n3.visible = true
		for bd in e.get("bodies", []):
			var bd2: Dictionary = bd
			var b = bd2.get("node")
			if b != null and is_instance_valid(b):
				(b as StaticBody3D).collision_layer = int(bd2.get("layer", 1))
				(b as StaticBody3D).collision_mask = 1
		n3.set_meta(&"chop_hp", float(n3.get_meta(&"fell_hp", 3.0)))
		n3.remove_meta(&"fell_hp")
		n3.remove_meta(&"fell_pending")
		_fell_trees.remove_at(i)

# ================================================================ 聚居# 出生营地：玩家初始据点（2 + 篝火 + 储物/晾晒 + 挡风栅栏# 苍翠村落（圆26,32）：按功能分区摆布，各区互不混杂 —#   入口区（北，寨门5m）：门柱图腾 ×2 + 迎宾空地
#   议事广场（正r）：大篝火居+ 副篝火偏+ 四角图腾环，留出集会空地
#   居住区（西列 3 / 南簇 3 / 东南 1 屋）：屋门朝向广#   生产区（东侧）：晾晒×2 + 烤架 + 储物#   仓储区（东北角靠寨门）：储物×2 + 物资散置
#   议事长屋（西北）：第二座 chief + 门前图腾
# 房屋门朝局+Z（Blender 门朝 -Y glTF +Z），yaw = atan2(dx, dz) 即让门朝向目标点
func _build_settlements() -> void:
	# 蛮荒世界 · wild2：**一件建筑都不留**。
	# 用户要求「去掉所有建筑，只保留原始」——帐篷/篝火/图腾/晾架/栅栏/广场/踩出来的小径
	# 全部删除。这里保留函数壳，是因为 _phase_region_content() 还按名字调用它；
	# 真正的世界内容改由 _build_rock_clusters() / _build_groves() 提供（自然地貌）。
	#
	# 【2026-11-20】出生营地也不再预置篝火：用户口径「篝火去掉，生存时自己合成」。
	# 开局白送一座火，等于把「第一晚要自己钻木」这一课上掉了；火现在是
	# building.gd 的 campfire（木 3）＋ campfire.gd 的「点燃」（再耗木 1）。
	# 所以这里一个道具都不放，只把「全局一次性」的闸闭上。
	if _campfire_placed:
		return
	_campfire_placed = true
	print("[world][camp] 出生营地不预置篝火（火由玩家自建：木 3 建、再 1 木点燃）")

## P0：沙漠/旱原固定水源。只放少量、位置确定的绿洲/渗水，不承诺这两个群落变成
## 「随处有河」；目标是让玩家带容器远征时，有一个可反复回来的补水点。
## 位置用相对出生点的固定偏移 + 小范围搜索，避免写死一个可能落在水里的坐标。
func _build_water_sources() -> void:
	if _water_sources_done:
		return
	_water_sources_done = true
	var root := Node3D.new()
	root.name = "WaterSources"
	_world_add(root)
	# 地形水面已经由 _terrain_spots + _build_spot_water 生成；这里只放「不可见交互 marker」。
	# marker 站岸上，负责准星提示和 P0 的按 E 饮水；水面本身不是它建的。
	for s in _terrain_spots:
		var p: Vector2 = s["p"]
		var radius := float(s["r"])
		var kind := String(s.get("kind", "oasis"))
		# 固定东北方向取岸边点：离水缘 1.22r，刚好在陆地上，避免 marker 落进水里。
		var edge := p + Vector2(cos(0.55), sin(0.55)) * radius * 1.22
		var ey := ground_h(edge.x, edge.y)
		var src := WATER_SOURCE_SCRIPT.new()
		src.name = "%s_%d_%d" % [kind, int(p.x), int(p.y)]
		src.setup(kind, 2.0)
		src.position = Vector3(edge.x, ey, edge.y)
		root.add_child(src)
		_clear_biome_veg_near(p, radius + 4.5)
		print("[world][water] %s marker at (%.1f, %.1f) h=%.2f (center %.1f, %.1f)" % [
			kind, edge.x, edge.y, ey, p.x, p.y])

## 在目标群落里找一块平地：不是水、不是 POI/村落、坡度≤9°、高度在可行走带。
## rim_r > 0 时还检查「池缘一圈」高低差：水面是平的，如果边缘一圈落差太大，
## 池子会变成一边悬空的水墙；固定水体宁可换点，也不做这种假水。
func _find_source_point(center: Vector2, radius: float, biome: String,
		rim_r: float = 0.0) -> Dictionary:
	for i in range(96):
		var ang := TAU * float(i) / 96.0 + rng.randf() * 0.22
		var dist := radius * sqrt(rng.randf())
		var p := center + Vector2(cos(ang), sin(ang)) * dist
		if Vector2(p.x, p.y).distance_to(SPAWN_XZ) < 90.0:
			continue
		if _is_water(p.x, p.y) or _water_within(p.x, p.y, 7.0):
			continue
		if _in_poi(p.x, p.y, 16.0) or _in_settlement(p.x, p.y, 12.0):
			continue
		var h := ground_h(p.x, p.y)
		if h < WATER_Y + 2.2 or h > 33.0:
			continue
		if _slope_deg(p.x, p.y) > 9.0:
			continue
		if _biome_classify(p.x, p.y) != biome:
			continue
		if rim_r > 0.0:
			var rim_lo := INF
			var rim_hi := -INF
			for k in range(8):
				var d := Vector2(cos(TAU * float(k) / 8.0), sin(TAU * float(k) / 8.0))
				var rh := ground_h(p.x + d.x * rim_r * 1.15, p.y + d.y * rim_r * 1.15)
				rim_lo = minf(rim_lo, rh)
				rim_hi = maxf(rim_hi, rh)
			if rim_hi - rim_lo > 2.5:
				continue
		return {"ok": true, "p": p}
	return {"ok": false, "p": Vector2.ZERO}

## 群落植被的“水源净空”判定：池心半径 + 0.8 m 内不落任何 biome_veg。
func _near_water_source(x: float, z: float, pad: float = 0.0) -> bool:
	for z0 in _water_source_zones:
		var c: Vector2 = z0[0]
		var r: float = float(z0[1]) + pad
		if Vector2(x, z).distance_squared_to(c) <= r * r:
			return true
	return false

## 批量件落点清洗：水源占地 + 2 m 内的记录直接丢掉。
## 为什么是 2 m：倒木/枯木的登记点可能在水盘外，但模型的横干能伸进水面。
func _filter_source_recs(recs: Array) -> Array:
	if _water_source_zones.is_empty():
		return recs
	var out: Array = []
	for rec in recs:
		if rec is Dictionary and rec.has("p"):
			var p: Vector3 = rec["p"]
			if _near_water_source(p.x, p.z, 2.0):
				continue
		out.append(rec)
	return out

## 清掉已经生成、但正好压在池心上的群落植被。只按 biome_veg 组筛，不动地形/水盘。
func _clear_biome_veg_near(center: Vector2, radius: float) -> void:
	for n in get_tree().get_nodes_in_group(&"biome_veg"):
		var n3 := n as Node3D
		if n3 == null:
			continue
		var dx := n3.global_position.x - center.x
		var dz := n3.global_position.z - center.y
		if dx * dx + dz * dz <= radius * radius:
			n3.queue_free()

## 水边点缀由 water_source.gd 自己负责（棕榈/高草/石块），world_gen 只负责选址。
## 之前这里用 water/reeds_green 撒芦苇，实拍是一根横躺的枯苇，像掉在地上的木头；
## 删掉这段，避免保护区入口又出现一个与“绿洲”不搭的道具。


func _place_house(res: String, x: float, z: float, yaw: float, s: float) -> void:
	var key := res.split("/")[1]
	var r: float = float(HOUSE_RADIUS.get(key, 2.0)) * s
	# 重建后房屋整体变大（tipi 2.11.80、chief 2.6.55 半宽），原来手写的坐标会互相插进
	# 对方屋里。这里按足迹半径做确定性推挤：只沿背离已放房屋的方向挪，最24 轮
	var p := Vector2(x, z)
	for _it in 24:
		var moved := false
		for e in _house_fp:
			var c: Vector2 = e[0]
			var rr: float = float(e[1])
			var need := r + rr + 0.70
			var d := p.distance_to(c)
			if d < need:
				var dir := (p - c)
				if dir.length() < 0.001:
					dir = Vector2(1.0, 0.0)
				p += dir.normalized() * (need - d + 0.05)
				moved = true
		if not moved:
			break
	# 别推穿寨墙（半边20 - 足迹半径 - 0.8
	var lim := maxf(2.0, 9.0 - r - 0.8)
	if _in_village_bounds(x, z):
		p.x = clampf(p.x, VILLAGE_CX - lim, VILLAGE_CX + lim)
		p.y = clampf(p.y, VILLAGE_CZ - lim, VILLAGE_CZ + lim)
	_house_fp.append([p, r])
	# 房屋用中心点高度+少量下沉：避免坡_min_ground 把边缘低点拉得过
	var inst := _spawn_model(res, p.x, ground_h(p.x, p.y) - 0.03, p.y, s,
		true, r)
	if inst:
		_apply_yaw(inst, yaw)
		_tint_house(inst, p.x, p.y)

# 逐栋冷暖：六座圆屋共用同一份 GLB，顶点色一样，光靠资产分不出「同一栋」。
# material_override 乘 albedo 是最便宜的逐实例手段（StandardMaterial3D 无逐实例参数），
# 代价是墙和屋顶一起偏色 —— 那反而更像「邻居家的木头不一样」，是想要的。
const HOUSE_TINTS := [
	Color(1.06, 0.94, 0.80),   # 暖麦秆：晒透的草顶
	Color(0.90, 0.94, 1.04),   # 冷苔：背阴、近水
	Color(1.00, 1.00, 1.00),   # 本色
	Color(0.94, 1.04, 0.86),   # 青苔绿：长年潮湿
	Color(1.04, 0.84, 0.70),   # 赭石：靠窑、烟熏
	Color(1.00, 1.00, 1.00),   # 本色（第二份，压住出现频率）
]

func _tint_house(inst: Node3D, x: float, z: float) -> void:
	# 位置哈希：同一栋房子每次生成都得到同一个色调（确定性，不影响可复现性）
	var hsh := absf(sin(x * 12.9898 + z * 78.233) * 43758.5453)
	var tint: Color = HOUSE_TINTS[int(hsh) % HOUSE_TINTS.size()]
	if tint == Color(1.0, 1.0, 1.0):
		return
	var mi := _find_mesh_inst(inst)
	if mi == null or mi.mesh == null:
		return
	var base: Material = mi.mesh.surface_get_material(0)
	if base is StandardMaterial3D:
		var m := (base as StandardMaterial3D).duplicate() as StandardMaterial3D
		m.vertex_color_use_as_albedo = true
		m.vertex_color_is_srgb = false
		m.albedo_color = tint
		mi.material_override = m

func _find_mesh_inst(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D:
		return n as MeshInstance3D
	for c in n.get_children():
		var r := _find_mesh_inst(c)
		if r != null:
			return r
	return null

# 出生营地16..16 之外不再算村内）与村落分开处理，避免出生营地被推挤到村
func _in_village_bounds(x: float, z: float) -> bool:
	return absf(x - VILLAGE_CX) < 9.0 and absf(z - VILLAGE_CZ) < 9.0

# ================================================================ 村落寨墙（方形木栅）
# 拼装约定（与 village_props.py 一致）#   fence 段长 2.2m、柱±1.1m 沿局+X 延伸，实例中心即线段中点#   fence_corner L 形（角柱在原点，两臂沿局+X -Z），四种 yaw 刚好拼出方角#   朝向换算：inst.rotation.y = yaw 时「局+X 世界 (cos yaw, 0, -sin yaw)」，
#   故欲让段沿世界方(dx, dz) 排布yaw = -atan2(dz, dx)# 尺寸：半边长 18m、scale 1.3（柱1.5m，与村内道具同级）；屋外r6 全包在墙内# 每边由角件臂末端起铺 n 段，步距把剩余长度均分（段间~0.1m 交叠：既无缝又避免共面闪烁）
func _build_village_palisade(cx: float, cz: float) -> void:
	var hh: float = 20.0          # 寨墙半边长（米）：重建后房屋更大8 包不
	var sc: float = 1.3           # 与村内道具同级放
	var gate_side: int = 0        # 0=1=2=3=西：门开在北边（朝向出生营地
	var arm: float = 2.2 * sc     # 角件臂长（该段已被角件占据）
	var seg: float = 2.2 * sc     # 单段栅栏长度
	var run: float = 2.0 * hh - 2.0 * arm
	var n: int = int(ceil(run / seg))
	var step: float = (run - seg) / float(maxi(n - 1, 1))
	# 四角：C1(-H,-H) +X,+Z) yaw 3π/2 ; C2(+H,-H) -X,+Z) yaw π
	#       C3(+H,+H) -X,-Z) yaw π/2   ; C4(-H,+H) +X,-Z) yaw 0
	_place_prop("props/fence_corner", cx - hh, cz - hh, 3.0 * PI / 2.0, sc, true, 2.0)
	_place_prop("props/fence_corner", cx + hh, cz - hh, PI, sc, true, 2.0)
	_place_prop("props/fence_corner", cx + hh, cz + hh, PI / 2.0, sc, true, 2.0)
	_place_prop("props/fence_corner", cx - hh, cz + hh, 0.0, sc, true, 2.0)
	# 四边：[起点x, 起点z, 方向dx, 方向dz, yaw]，起点为各自「上游角件臂末端
	var sides: Array = [
		[cx - hh + arm, cz - hh, 1.0, 0.0, 0.0],
		[cx + hh, cz - hh + arm, 0.0, 1.0, -PI / 2.0],
		[cx + hh - arm, cz + hh, -1.0, 0.0, -PI],
		[cx - hh, cz + hh - arm, 0.0, -1.0, PI / 2.0],
	]
	for si in range(4):
		var side: Array = sides[si]
		var x0: float = side[0]
		var z0: float = side[1]
		var dx: float = side[2]
		var dz: float = side[3]
		var yaw: float = side[4]
		for i in range(n):
			var t: float = 1.1 * sc + float(i) * step
			var x := x0 + dx * t
			var z := z0 + dz * t
			if si == gate_side and i == n / 2:
				# 寨门（中1.43m 开口）：门段本体不参与碰撞 留出人行生路
				_place_prop("props/fence_gate", x, z, yaw, sc, false, 1.4)
				continue
			_place_prop("props/fence", x, z, yaw, sc, true, 1.4)
	# 门扇：铰在门洞西缘、向村内半开 0.87rad；门板留空不挡人行开
	if gate_side == 0:
		var hinge := Vector2(cx - 0.55 * sc, cz - hh)
		var dd := Vector2(cos(0.87), sin(0.87))
		_place_prop("props/door_panel", hinge.x + dd.x * 0.5, hinge.y + dd.y * 0.5,
			-atan2(dd.y, dd.x), 1.0, false)

# 靠屋木梯：target 为依托物中心（Vector2 y 即世z），梯子上端朝它倾斜
func _place_ladder(x: float, z: float, target: Vector2, s: float) -> void:
	var d := (target - Vector2(x, z)).normalized()
	var inst := _place_prop("props/ladder", x, z, atan2(d.x, d.y), s, false, 0.5)
	if inst:
		_apply_tilt(inst, 0.20, inst.rotation.z)

func _place_prop(res: String, x: float, z: float, yaw: float, s: float,
		collide := true, min_r := 0.0) -> Node3D:
	var key := res.split("/")[1]
	var sh: Array = PROP_SHAPE.get(key, [0.6, 1.2, 0.6])
	# 默认中心点高+ 少量下沉；长构件（寨墙段/角件）传 min_r>0 取足迹最低点
	# 避免坡地上一端悬空（贴地略埋比悬空自然）
	var y: float = ground_h(x, z) - 0.02
	if min_r > 0.0:
		y = _min_ground(x, z, min_r) - 0.02
	var inst := _spawn_model(res, x, y, z, s, collide, float(sh[0]) * s)
	if inst:
		_apply_yaw(inst, yaw)
		# F2：篝火自带玩法（点/灭/光照）。挂在这里而不是各调用点，
		# 将来新增篝火位置时不会漏挂——漏挂的表现是「夜里有个点不着的火堆」。
		if res == "props/campfire":
			_attach_campfire(inst, s)
	return inst

# ================================================================ 村民与生物（chars 线）
# 资产character-procedural/scripts/game_char.py 生成（静态网格，暂未接骨骼动画）# 资源未就绪时**静默跳过**：新资产线不该让世界生成missing、也不该阻塞流程# 朝向约定与房屋一致：模型Blender 面向 -Y glTF +Z，故 yaw = atan2(dx, dz) 面向目标
const NPC_PLAN := [
	# 蛮荒世界：没有村民。chars/* 目前全映射到 qt_totem（图腾），
	# 放上去就是一堆图腾在草地上走，不如不放。等角色资产真做出来再开。
]


func _spawn_npcs() -> void:
	var placed := 0
	for e in NPC_PLAN:
		var res: String = e[0]
		if not _scenes.has(res):
			continue                      # 未生未导入：跳过，不计入 missing
		var x: float = e[1]
		var z: float = e[2]
		if _is_water(x, z) or _slope_deg(x, z) > 20.0:
			continue
		# 无碰撞（暂无交互系统）：避免走到村民身前被隐形墙挡住
		var inst := _spawn_model(res, x, ground_h(x, z), z, float(e[5]), false, 0.0)
		if inst == null:
			continue
		_apply_yaw(inst, atan2(float(e[3]) - x, float(e[4]) - z))
		placed += 1
	_counts["npc_spawn"] = placed

func _place_player() -> void:
	var p := get_node_or_null("Player")
	if p == null:
		return
	# 出生点从 (0,10) 挪到 (0,3)5° 俯角 + fov 34 的相机，**地面可见远缘只在
	# 注视点前方约 20 m**（顶边射线在 30° 俯角处打穿台面）。河前缘z=-16
	# 出生z=10 时距相机 26 m 出生第一眼永远看不到河，画面只剩一片平草地
	# z=3 把河拉进画面上三分之一（实bluepx 7.7%.3%，modlens 判「river
	# occupying the top third, camp in the middle ground」），同时角色仍站在营地内
	var pos := Vector3(SPAWN_XZ.x, ground_h(SPAWN_XZ.x, SPAWN_XZ.y) + 1.2, SPAWN_XZ.y)
	# 诊断/截图用：--player-at=x,z 把玩家挪到任意位置（y 自动贴地），
	# 这样固定视角下「树是否挡在镜头与角色之间」可以在真实机位上验证
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--player-at="):
			var t := a.trim_prefix("--player-at=").split(",")
			if t.size() >= 2:
				var px := float(t[0])
				var pz := float(t[1])
				pos = Vector3(px, ground_h(px, pz) + 1.2, pz)
			break
	p.position = pos
	_attach_player_model(p)
	# 出生点是否真的落在挑出来的点上，看这一行就够（P1b 之后 SPAWN_XZ 会变）
	print("[world][spawn] 玩家落点 (%.0f, %.0f) 地面 %.2f" % [pos.x, pos.z, pos.y - 1.2])

# 给玩家挂极简护甲素体。三种视角都要它：
#   · 第三人称 —— 没有模型就只剩一个空相机挂在半空
#   · 第一人称 —— player.gd 会把它 visible = false
#   · 固定斜视 —— 之前一直是一个没有身体的胶囊在跑，画面上只能看到影子
## 玩家模型：卡通大头素体（scripts/cartoon_survivor.gd），游戏侧用 LOD1 场景。
## 2026-12-01：旧 simple_survivor 刚性分段已由新素体替换；挂点/换装协议保持不变。
const PLAYER_CHAR := preload("res://scenes/cartoon_survivor_lod.tscn")

func _attach_player_model(p: Node) -> void:
	if p == null or not (p is Node3D):
		return
	if p.has_node("PlayerModel"):
		return
	var pn := p as Node3D
	var inst: Node3D = PLAYER_CHAR.instantiate()
	pn.add_child(inst)
	inst.name = "PlayerModel"
	inst.position = Vector3.ZERO
	inst.rotation = Vector3.ZERO
	# 新素体自带按距离收细的反壳（7 m 3.4 px → 15 m 2.5 px），不再叠外部 CharOutline。
	# --char-outline=0 / set_char_outline(false) 仍然生效，只是改为关本模型自己的反壳。
	if inst.has_method("has_own_outline"):
		if _char_outline <= 0 and inst.has_method("set_outline_enabled"):
			inst.call("set_outline_enabled", false)
	else:
		# 旧模型回退路径：2.2 px，40 m 内恒宽，40 m 外硬切回世界档。
		if _char_outline > 0:
			var co = (load("res://scripts/char_outline.gd") as GDScript).new()
			co.name = "CharOutline"
			inst.add_child(co)
			_player_outline = co
	if pn.has_method("attach_model"):
		pn.call("attach_model", inst)

# 生成期冻结玩家（惰性）：分帧生成跨多个物理帧，而地形碰撞体还没建，
# player.gd 的重力会让它在真空里持续加速，进而可能在长帧间隔下穿透地形# 只关物理/处理，不改位置——真正的落点由末尾的 _place_player() 决定
func _hold_player() -> void:
	var p := get_node_or_null("Player") as CharacterBody3D
	if p == null:
		return
	p.velocity = Vector3.ZERO
	p.process_mode = Node.PROCESS_MODE_DISABLED
	# --selftest / 诊断用：确认冻结确实生效（不参与任何 RNG 消耗）
	if "--dbg-scatter" in OS.get_cmdline_user_args():
		print("[dbg] player held at ", p.global_position)

## 首屏材质预热：把世界里真实用到的 mesh+材质在 64×64 离屏视口里各画一帧，
## 让 Vulkan 在加载阶段编译管线，避免玩家第一次看到地形/植被时卡一下。
## 2 件/帧：生成期不限帧，这批代价远小于后面第一次转头的那一下。
func _warmup_shaders() -> void:
	var trace := "--perf-trace" in OS.get_cmdline_user_args()
	var t0 := Time.get_ticks_usec()
	var vp := SubViewport.new()
	vp.size = Vector2i(64, 64)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.own_world_3d = true
	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 0.0, 4.0)
	cam.near = 0.05
	cam.far = 100000.0
	cam.current = true
	vp.add_child(cam)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	vp.add_child(env)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-50.0, -35.0, 0.0)
	vp.add_child(light)
	var holder := Node3D.new()
	vp.add_child(holder)
	add_child(vp)
	await get_tree().process_frame
	var seen := {}
	var items: Array = []
	_collect_warmup_items(self, items, seen, 160)
	var pend: Array = []
	for n in items:
		var mesh: Mesh = null
		var mi := MeshInstance3D.new()
		if n is MeshInstance3D:
			mesh = (n as MeshInstance3D).mesh
			mi.material_override = (n as MeshInstance3D).material_override
			mi.material_overlay = (n as MeshInstance3D).material_overlay
		elif n is MultiMeshInstance3D:
			var mm := (n as MultiMeshInstance3D).multimesh
			if mm != null:
				mesh = mm.mesh
			mi.material_override = (n as MultiMeshInstance3D).material_override
		if mesh == null:
			mi.free()
			continue
		mi.mesh = mesh
		# 区块/地形网格的顶点直接写世界坐标，挪到原点才进离屏相机视锥。
		mi.position = -mesh.get_aabb().get_center()
		holder.add_child(mi)
		pend.append(mi)
		if pend.size() >= 2:
			await get_tree().process_frame
			for p in pend:
				(p as Node).free()
			pend.clear()
	if not pend.is_empty():
		await get_tree().process_frame
		for p in pend:
			(p as Node).free()
	vp.queue_free()
	if trace:
		print("[perf][warm] items=%d cost=%.0fms"
			% [items.size(), (Time.get_ticks_usec() - t0) / 1000.0])


func _collect_warmup_items(n: Node, out: Array, seen: Dictionary, cap: int) -> void:
	if out.size() >= cap:
		return
	if n != self and (n is MeshInstance3D or n is MultiMeshInstance3D):
		var mesh: Mesh = null
		var key := 0
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			mesh = mi.mesh
			key = mesh.get_instance_id() if mesh != null else 0
			if mi.material_override != null:
				key = key * 31 + mi.material_override.get_instance_id()
			if mi.material_overlay != null:
				key = key * 31 + mi.material_overlay.get_instance_id()
		else:
			var mm := (n as MultiMeshInstance3D).multimesh
			if mm != null:
				mesh = mm.mesh
			key = mesh.get_instance_id() if mesh != null else 0
		if mesh != null and not seen.has(key):
			seen[key] = true
			out.append(n)
	for c in n.get_children():
		if out.size() >= cap:
			return
		_collect_warmup_items(c, out, seen, cap)


func _release_player() -> void:
	# 玩家可操作 = 世界生成的可玩终点（远景环/邻块仍会在后台流式补齐）。
	if not generation_done:
		generation_done = true
		_set_gen_stage("就绪", 1.0)
		generation_detail = ""
		generation_finished.emit()
	var p := get_node_or_null("Player") as CharacterBody3D
	if p == null:
		return
	p.process_mode = Node.PROCESS_MODE_INHERIT
	if "--dbg-scatter" in OS.get_cmdline_user_args():
		print("[dbg] player released at ", p.global_position)

# 河岸巨石 / 崖壁段（S3，2026-11-07）：改为**按区块模板**，不再写死 -84..84 的
# 整图坐标（旧版在流式世界里把内容全丢在 2 km 外，5×5 区块内一块都看不到）。
# 判据全部来自地形本身：水岸带 + 坡度 + 裸岩度；种子按区块坐标固定，重进同一点
# 结果一致。崖壁走模板而不是绑地标，是因为它是地貌语言——陡岸/坡脚/山腰处处该有，
# 不能只有出生点一处。
func _build_cliffs(rect: Rect2) -> void:
	var back := rng.seed
	rng.seed = hash([_region_seed, int(rect.position.x), int(rect.position.y), 0x0C11F])
	var step := 4.0
	var nbank := 0
	var nslab := 0
	# 让帧（2026-11-09）：逐 x 行检查；本函数按 rect 播种 rng，让出期间
	# 没有第二个 rng 使用者（_stream_busy 独占），判定流不变。
	var slice := Time.get_ticks_usec()
	var x := rect.position.x
	while x < rect.end.x:
		var z := rect.position.y
		while z < rect.end.y:
			var px := x + rng.randf_range(-1.5, 1.5)
			var pz := z + rng.randf_range(-1.5, 1.5)
			var h := ground_h(px, pz)
			var wl := water_level_at(px, pz)
			var sl := _slope_deg(px, pz)
			if _is_water(px, pz):
				z += step
				continue
			if nbank < 6 and absf(h - wl) < 1.6 and (sl > 20.0 or absf(h - wl) < 0.55):
				# ① 水岸大石：压住「水与草直接相接」的塑料感
				if not _in_settlement(px, pz, 4.0) and not _in_poi(px, pz, 3.0) \
						and rng.randf() < 0.10:
					var s := rng.randf_range(0.85, 1.35)
					# 落地改走 _rock_y（2026-11-08 第二轮）：旧写法 _min_ground(1.6)-0.26
					# 既没有 ymin 补偿（qt_rock_a 的 ymin=-0.520，等于白埋 0.52×s），
					# 采样半径 1.6 m 又把整件拽到岸坎下坡侧，水岸实测 1.09/1.17 m。
					var inst := _spawn_model("rocks/cliff", px,
						_rock_y("cliff", px, pz, s), pz, s, true, 1.6 * s)
					if inst:
						_apply_yaw(inst, rng.randf() * TAU)
						nbank += 1
			elif nslab < 4 and sl > 28.0 and _rock_mask(px, pz) > 0.5:
				# ② 崖壁段：陡坡 + 裸岩，沿一条切线连放 3~4 块板岩，再错缝叠一层。
				# 单排板岩实机里只读成「岸边几个灰方块」（S3 取证图），叠第二层才有
				# 竖向体量；上层与下层同 XZ、基底抬高 1.28 m，和下层顶面（1.96 m）咬合。
				if not _in_settlement(px, pz, 6.0) and not _in_poi(px, pz, 3.0) \
						and rng.randf() < 0.08:
					var yaw := rng.randf() * TAU
					var side := Vector2(cos(yaw + PI * 0.5), sin(yaw + PI * 0.5))
					var cnt := rng.randi_range(3, 4)
					for k in range(cnt):
						var sx := px + side.x * (float(k) - (cnt - 1) * 0.5) * 2.2
						var sz := pz + side.y * (float(k) - (cnt - 1) * 0.5) * 2.2
						var sh := ground_h(sx, sz)
						if sh < WATER_Y + 0.2 or _is_water(sx, sz):
							continue
						for tier in range(2):
							var ty := sh - 0.15 + 1.28 * float(tier)
							var ts := rng.randf_range(0.95, 1.20) * (1.0 - 0.12 * float(tier))
							var sl_inst := _spawn_model("rocks/cliff_slab", sx, ty, sz,
								ts, true, 1.0)
							if sl_inst:
								_apply_yaw(sl_inst, yaw + rng.randf_range(-0.15, 0.15))
					nslab += 1
			z += step
		x += step
		if _chunk_async and (Time.get_ticks_usec() - slice) >= _chunk_slice_us:
			slice = Time.get_ticks_usec()
			await get_tree().process_frame
	rng.seed = back

# 河岸与浅滩：岸边芦苇（reeds_*）成丛聚在岸线，河面睡莲/浮萍浮在水上# 河道X 贯通整图（z [RIVER_Z0, RIVER_Z1]），所以采样走 x 而不是角度# 台缘砌石 + 石阶：把「地形台阶」变成「梯田」的唯一手段#
# 为什么必须补这一层：地形硬台阶只给了几何落差（每1.1~2.5 m），顶点色给# 「受光亮+ 背光暗面」两级明度。但低多边形世界里，台阶读成「梯田」而不# 「坡」的关键*立面上出现重复的砌石单元**——人工痕迹。缺了它，modlens 判读
# 只能给出「horizontal bands / stepped silhouette」，给不出「terrace / retaining
# wall」（_work/w2/scene/g2_far.png z_* 系列）#
# 放置规则#   沿每条台缘（z = 常量）从 x = -84 铺到 84，步长按资产宽度 × 0.92（留缝）#   跳过聚落/遗迹净空区；yaw 固定 90°（资产长边沿 X 与台缘平行）#   y *低侧台面**高度，让砌石块正好把落差挡住# 只在默认机位看得见的三条北岸台缘 + 两条主台南缘铺，远景不铺（省 draw call）
func _build_terrace_walls() -> void:
	# 蚀荒世界：人工梯田护坡已废弃（它把自然坡地变成农场）。
	# 断崖面改由地形本身 + _riser_amount 表现。
	return
	# (台缘 z, 低侧取样偏移, 资产, 缩放)
	# 缩放是这一步的关键：砌石块必须**正好塞进落差*，既不能高出台面
	#   （会挡住河、且读成「营地旁一排储物箱」），也不能比落差矮太多（露地形缝）
	#   近岸两级落差 1.1 m terrace_s(H1.40)×0.62=0.87，顶面留在上台面之下
	#   主台南缘落差 1.8 m terrace_l(H1.90)×0.86=1.63
	# 低侧偏移一律取负值（北侧）：所有台缘都是「往南升」，低侧在北
	#   立面朝北、正对默认相机，这样才看得到受光亮唇 + 背光暗面
	var edges := [
		[-12.0, -1.6, "props/terrace_s", 0.62],
		[-8.0, -1.6, "props/terrace_s", 0.62],
		[62.0, -1.6, "props/terrace_l", 0.86],
		[70.0, -1.6, "props/terrace_s", 0.62],
		[78.0, -1.6, "props/terrace_s", 0.62],
	]
	for e in edges:
		var z_edge: float = e[0]
		var dz_low: float = e[1]
		var res: String = e[2]
		var sc: float = e[3]
		# 河岸两级（z<0）穿过出生营地：营地就压在河岸台上，正是最需要砌石的位置
		# 所以这*不按聚落圆形净空跳*（那样营地两侧一大段岸边没有挡墙
		# 实拍 q2_bank 判成「a single dark slope」），只避开真实的房屋足
		# （_house_fp _place_house 记录，聚落已先于本函数生成）
		var skip_houses := z_edge < 0.0
		# 步伐必须按「旋转后沿 X 的长边」算：资产长轴原始沿 Z（terrace_l 10.04、terrace_s 6.39），
		# 放置时 yaw 转 90° 把长轴摆到 X。旧值 2.94（terrace_s 的短边）导致 terrace_l 每 2.4 m 铺一块
		# 10 m 长的块 → 四层重叠，整条台缘糊成一整片「平放巨板」（v_before/v_hue 实拍可见）。
		var long_len := 10.04 if res == "props/terrace_l" else 6.39
		var step := long_len * sc * 0.94
		var n := int(168.0 / step)
		for i in range(n + 1):
			var x := -84.0 + i * step + rng.randf_range(-0.08, 0.08)
			if _in_poi(x, z_edge, 1.5):
				continue
			if skip_houses:
				var blocked := false
				for hp in _house_fp:
					if Vector2(x, z_edge).distance_to(hp[0]) < float(hp[1]) + 0.5:
						blocked = true
						break
				if blocked:
					continue
			elif _in_settlement(x, z_edge, 2.0):
				continue
			# 只在台缘确实有落差的位置铺（防止把砌石放进本来就平的段落
			if _riser_amount(x, z_edge) < 0.35:
				continue
			var y := ground_h(x, z_edge + dz_low) - 0.04
			var inst := _spawn_model(res, x, y, z_edge,
				sc * rng.randf_range(0.97, 1.03), false, 0.0)
			if inst:
				_apply_yaw(inst, PI * 0.5 + rng.randf_range(-0.015, 0.015))
	# 石阶：河岸两+ 主台南缘，让玩家能真的走下去
	for st in [
		[-2.0, -12.0, 0.0], [-2.0, -8.0, 0.0],
		[34.0, 62.0, 0.0], [-30.0, 62.0, 0.0],
	]:
		var sx: float = st[0]
		var sz: float = st[1]
		var yaw: float = st[2]
		var sy := ground_h(sx, sz - 1.6) - 0.10
		var inst := _spawn_model("rocks/stairs", sx, sy, sz, 0.9, false, 0.0)
		if inst:
			_apply_yaw(inst, yaw)

## 离岸距离：从水面点往外走，8 方向任一探到陆地就返回该半径（S3 用）。
func _shore_dist(x: float, z: float, maxd: float) -> float:
	var d := 0.8
	while d <= maxd:
		for i in range(8):
			var a := TAU * float(i) / 8.0
			if not _is_water(x + cos(a) * d, z + sin(a) * d):
				return d
		d += 0.6
	return maxd + 1.0

# 水草（S3，2026-11-07）：旧版把 x 写死在 [-88,88]、沿 _river_zc 取样，流式世界里
# 出生点 (2049,1274) 之外根本扫不到，5×5 区块内一棵芦苇都没有。现在改为**区块内
# 沿水线散布**：芦苇贴岸带、睡莲/浮萍浮在离岸 2.4 m 内的水面。种子按区块坐标固定。
func _build_water_plants(rect: Rect2) -> void:
	var back := rng.seed
	rng.seed = hash([_region_seed, int(rect.position.x), int(rect.position.y), 0x9E37])
	var step := 2.2
	var reeds := 0
	var pads := 0
	var shallow_reeds := 0
	var oasis_reeds := 0
	var slice := Time.get_ticks_usec()
	var x := rect.position.x
	while x < rect.end.x:
		var z := rect.position.y
		while z < rect.end.y:
			var px := x + rng.randf_range(-0.9, 0.9)
			var pz := z + rng.randf_range(-0.9, 0.9)
			var h := ground_h(px, pz)
			var wl := water_level_at(px, pz)
			if _is_water(px, pz):
				# 2026-11-18 方向 2：芦苇站进浅水。旧版芦苇只在陆上，浅水 0~0.3 m
				# 一根都没有，岸线读成「水直接切草」。这里给近岸浅水补一小丛，
				# 根部压到水线下 5 cm，每区块上限 10 丛，不影响浮叶。
				var depth := wl - h
				if shallow_reeds < 10 and depth > 0.02 and depth < 0.30 \
						and rng.randf() < 0.35 and _shore_dist(px, pz, 2.4) <= 2.4:
					var key2 := "reeds_green" if rng.randf() < 0.62 else "reeds_dry"
					var nc2 := rng.randi_range(2, 3)
					for k2 in range(nc2):
						var rx2 := px + rng.randf_range(-0.35, 0.35)
						var rz2 := pz + rng.randf_range(-0.35, 0.35)
						if not _is_water(rx2, rz2) or (wl - ground_h(rx2, rz2)) > 0.35:
							continue
						_spawn_model("water/" + key2, rx2, wl - 0.05, rz2,
							rng.randf_range(0.85, 1.15), false, 0.0)
					shallow_reeds += 1
				# 睡莲/浮萍：只在水面、离岸 2.4 m 内（贴水面下会被半透明水面读成
				# 一排黑斑，所以浮到水面上方 3 cm）
				elif pads < 18 and rng.randf() < 0.30 and _shore_dist(px, pz, 2.4) <= 2.4:
					var roll := rng.randf()
					if roll < 0.42:
						_spawn_model("water/lily_glow", px, wl + 0.03, pz,
							rng.randf_range(0.62, 0.86), false, 0.0)
					elif roll < 0.72:
						_spawn_model("water/lily_blossom", px, wl + 0.03, pz,
							rng.randf_range(0.62, 0.86), false, 0.0)
					else:
						_spawn_model("water/duckweed", px, wl + 0.025, pz,
							rng.randf_range(0.55, 0.78), false, 0.0)
					pads += 1
			elif reeds < 40 and (h - wl) < 0.50 and rng.randf() < 0.45 \
					and _near_water(px, pz, 0.4, 2.0):
				# 芦苇成丛：每丛 2~4 株，半径 0.42 m
				if _in_settlement(px, pz, 2.0):
					z += step
					continue
				var key := "reeds_green" if rng.randf() < 0.62 else "reeds_dry"
				var nc := rng.randi_range(2, 4)
				for k in range(nc):
					var rx := px + rng.randf_range(-0.42, 0.42)
					var rz := pz + rng.randf_range(-0.42, 0.42)
					var rh := ground_h(rx, rz)
					if _is_water(rx, rz) or absf(rh - wl) > 0.60:
						continue
					_spawn_model("water/" + key, rx, rh - 0.02, rz,
						rng.randf_range(0.85, 1.20), false, 0.0)
				reeds += 1
			elif oasis_reeds < 60 and (h - wl) < 1.20 and rng.randf() < 0.75 \
					and not _oasis_at(px, pz).is_empty():
				# 2026-11-23 绿洲岸线：全局 _near_water 只认主河/全局水位，
				# 地形湖的岸在它眼里是「干地」。这里按固定水体 1.72r 带补芦苇，
				# 远看才有一圈可识别的湿地草而不是一块绿漆。
				if not _in_settlement(px, pz, 2.0):
					var okey := "reeds_green" if rng.randf() < 0.70 else "reeds_dry"
					var onc := rng.randi_range(2, 4)
					for ko in range(onc):
						var ox := px + rng.randf_range(-0.40, 0.40)
						var oz := pz + rng.randf_range(-0.40, 0.40)
						var oh := ground_h(ox, oz)
						if _is_water(ox, oz) or absf(oh - wl) > 0.60:
							continue
						_spawn_model("water/" + okey, ox, oh - 0.02, oz,
							rng.randf_range(1.30, 1.70), false, 0.0)
					# 干苇模型横躺时近景不像苇丛；岸线再补一档直立高草，
					# 让 1.2r 外仍有「草叶高出水面」的剪影。
					if rng.randf() < 0.55:
						var gh2 := ground_h(px, pz)
						if not _is_water(px, pz) and absf(gh2 - wl) < 1.5:
							var gcol := Color(0.52, 0.72, 0.30, 1.0)
							var ginst := _spawn_model("grass/meadow_lush", px, gh2 - 0.02, pz,
								rng.randf_range(1.60, 2.10), false, 0.0, {}, false, gcol)
							if ginst != null:
								var gm := _oasis_grass_node_material()
								if gm != null:
									for mi in ginst.find_children("*", "MeshInstance3D", true, false):
										(mi as MeshInstance3D).material_override = gm
					oasis_reeds += 1
			z += step
		x += step
		if _chunk_async and (Time.get_ticks_usec() - slice) >= _chunk_slice_us:
			slice = Time.get_ticks_usec()
			await get_tree().process_frame
	rng.seed = back
	if _cell_lod == 0:
		_build_oasis_palm_ring(rect)

# 瀑布：南岸台（band 5，y.6）跌进河床（band 6，y0.9），落差 2.5 m# 这是全图唯一一处「有水从高处落下」的落差，也w2_fall 这件资产唯一说得通的位置# 朝向：w2_fall 的崖壁在 glTF +Z、水帘在 -Z（Blender 里崖-z、水帘在 +z# QB.v (x,-z,y) 翻转后调个个），所yaw = PI 让崖壁贴住南岸、水帘朝北落进河
func _build_fall() -> void:
	var fx := -18.0
	# 摆在河床里、紧贴南岸坎脚（z=-24.6，河带是 -26..-16），而不是骑在台缘上—	# 骑在台缘时整件被 2.5 m 的崖壁地形埋掉，画面里只剩几个方块
	var fz := -24.6
	# 只在这一段确实有 2.5 m 落差时摆（防止以后改 BANDS_Z 把瀑布悬在空中
	var drop := ground_h(fx, fz - 3.0) - ground_h(fx, fz + 2.0)
	print("[fall] fz=", fz, " drop=", drop, " y_at=", ground_h(fx, fz))
	if drop < 1.6:
		return
	# 资产局y [-0.288, 2.44]（实测）。缩1.18 总高 3.22 m
	# 令顶= 南岸台面 (1.6)：pos_y = 1.6 - 2.44*1.18 = -1.28，底-1.62 沉进河床 -0.9 以下藏住
	var inst := _spawn_model("props/fall", fx, -1.28, fz, 1.18, true, 3.0)
	if inst:
		# 水帘面朝 glTF +Z（Blender 里朝 -Y，导yup 后转+Z）。南岸在 z < -26
		# 所yaw = PI 让水帘朝北、正对河心与玩家来的方向
		_apply_yaw(inst, PI)
	# 潭边散石：压住水帘与河面的接缝，避免「水帘直接插进平面」的塑料
	for i in range(7):
		var a := -0.9 + i * 0.30
		var rx := fx + cos(a) * rng.randf_range(3.4, 4.6)
		var rz := fz + 1.2 + sin(a) * rng.randf_range(1.6, 2.6)
		if ground_h(rx, rz) > WATER_Y + 0.6:
			continue
		_spawn_model("rocks/rubble", rx, WATER_Y - 0.10, rz,
			rng.randf_range(0.6, 1.0), false, 0.0)

## 出生地标瀑布（S3，2026-11-07）。为什么不按区块模板撒：
##   瀑布要求 ≥1.5 m 的真实落差，程序地形里是稀有事件；按区块撒的结果是「到处
##   小瀑布」且多数悬空（没有落差的岸边水帘直接插进地面）。所以改成开局在出生点
##   200 m 内确定性扫水岸、取落差最大的一处，只放一座。落差不足 1.0 m 时用 3 块
##   cliff_slab 叠出 1.8 m 岩坎再挂水帘——纯资产组合，不改地形。
var _spawn_fall_pos := Vector3.INF

func _build_spawn_fall() -> void:
	var best := Vector3.INF
	var best_drop := 0.0
	var best_dir := Vector2.ZERO
	var step := 6.0
	for dz in range(-23, 24):
		for dx in range(-23, 24):
			var x := SPAWN_XZ.x + dx * step
			var z := SPAWN_XZ.y + dz * step
			# 必须落在 5×5 已加载区内（约 ±150 m）：落在环外等于没放，样板区看不到。
			if Vector2(x - SPAWN_XZ.x, z - SPAWN_XZ.y).length() > 140.0:
				continue
			if not _is_water(x, z):
				continue
			var wl := water_level_at(x, z)
			for i in range(8):
				var a := TAU * float(i) / 8.0
				var hx := x + cos(a) * 3.0
				var hz := z + sin(a) * 3.0
				if _is_water(hx, hz):
					continue
				var drop := ground_h(hx, hz) - wl
				if drop > best_drop:
					best_drop = drop
					best = Vector3(x, wl, z)
					best_dir = Vector2(cos(a), sin(a))
	print("[fall] spawn landmark drop=%.2f at %s" % [best_drop, best])
	if best == Vector3.INF:
		return
	# 水帘朝 glTF +Z：让 +Z 指向水面（-best_dir），即崖壁贴岸、水帘朝水
	var yaw := atan2(-best_dir.x, -best_dir.y)
	var fx := best.x + best_dir.x * 0.6
	var fz := best.z + best_dir.y * 0.6
	var top := ground_h(fx + best_dir.x * 1.2, fz + best_dir.y * 1.2)
	if best_drop < 1.0:
		# 叠岩坎：沿岸线切向摆 3 块板岩，顶面连成 1.8 m 的坎
		for k in range(3):
			var sx := fx + best_dir.x * 0.9 + best_dir.y * (float(k) - 1.0) * 2.2
			var sz := fz + best_dir.y * 0.9 - best_dir.x * (float(k) - 1.0) * 2.2
			var sh := ground_h(sx, sz)
			var sl_inst := _spawn_model("rocks/cliff_slab", sx, sh - 0.12, sz, 1.30, true, 1.2)
			if sl_inst:
				_apply_yaw(sl_inst, yaw + PI * 0.5)
		top = ground_h(fx, fz) + 1.90
	# 资产局部 y ∈ [-0.288, 2.44]，缩 1.18 → 总高 3.22 m；令顶 = 岸顶
	var fy := top - 2.44 * 1.18
	var inst := _spawn_model("props/fall", fx, fy, fz, 1.18, true, 3.0)
	if inst:
		_apply_yaw(inst, yaw)
	_spawn_fall_pos = Vector3(fx, fy, fz)
	# 潭边散石：压住水帘与水面接缝
	for i in range(7):
		var a := -0.9 + i * 0.30
		var rx := fx - best_dir.x * rng.randf_range(1.4, 2.6) + best_dir.y * cos(a) * 3.4
		var rz := fz - best_dir.y * rng.randf_range(1.4, 2.6) - best_dir.x * cos(a) * 3.4
		if not _is_water(rx, rz) and ground_h(rx, rz) > water_level_at(rx, rz) + 0.8:
			continue
		_spawn_model("rocks/rubble", rx, water_level_at(rx, rz) - 0.10, rz,
			rng.randf_range(0.6, 1.0), false, 0.0)

# 木桥：跨河。河10 m（z [-26,-16]），南岸2.5 m 断崖（band5 1.6 m），
# 北岸0.40 m 缓升2.60 m。桥面贴近水面（WATER_Y+0.92 = 0.50），
# 北端接北岸台.40）用一级小台阶过渡，南端接崖脚0.90）用石阶引上 1.6 m 台面# w2_bridge 单段4.2 m、宽 1.58 m、顶y=0.38 —**不能等比放大**（放 3 倍会让栏杆顶3 m# 读成竖起的吊桥），所以铺 3 段并在接缝处加桥墩立柱，总跨 13 m 覆盖 10 m 河宽
func _build_bridge() -> void:
	var bx := 8.0
	var bz := _river_zc(bx)                     # 桥要跟着河心走
	var deck := WATER_Y + 0.92                  # 0.50：高于水0.92 m
	# 不用「一个大缩放的桥」——等比放3 倍会0.25 m 厚的桥板放大0.75 m
	# 栏杆也顶3 m 高，画面读成「竖起的吊桥」。改3 段等比例桥沿 Z 排开
	# 每段 4.2 m 跨、接缝处加桥墩立柱，比例正常且总跨 13 m 覆盖 10 m 河宽
	# y 反算：桥面局部顶y=0.38（实GLB），y = deck - 0.38
	for i in range(3):
		var sz: float = bz + (i - 1) * 4.6
		var inst := _spawn_model("props/bridge", bx, deck - 0.38, sz, 1.0, i == 1, 1.9)
		if inst:
			_apply_yaw(inst, PI * 0.5)
	# 接缝桥墩：两处接缝各一对立柱，扎进河床
	for i in range(2):
		var pz2: float = bz + (i - 0.5) * 4.6
		for k in [-1.0, 1.0]:
			_spawn_model("props/fence", bx + k * 0.86, deck - 1.42, pz2, 0.78, false, 0.0)
	# 南端引桥石阶：从桥面 (0.50) 引上南岸台面 (1.6)，共两处
	for k in range(2):
		var sx2: float = bx - 1.3 + k * 2.6
		var st := _spawn_model("rocks/stairs", sx2,
			ground_h(sx2, bz + 6.9) - 0.10, bz + 6.9, 1.10, false, 0.0)
		if st:
			_apply_yaw(st, PI)
	# 北端引桥石阶：北0.40，桥0.50，只需要一级过
	for k in range(2):
		var nx2: float = bx - 1.3 + k * 2.6
		var nt := _spawn_model("rocks/stairs", nx2,
			ground_h(nx2, bz - 6.9) - 0.42, bz - 6.9, 0.70, false, 0.0)
		if nt:
			_apply_yaw(nt, 0.0)


# 碎石地锚点：村口（两聚居点入口）+ 坡脚（紫晶坡道底/外围丘陵湖岸
# 地面贴片（polish1）：裸土 / 苔斑 / 碎石带。
# 视觉诊断的第 1 条——地面没有细节（边缘密度 5.7% vs 参考 36.8%）。
# 地形网格 2 m 注定做不出高频细节，所以用贴地的平面片去“破”平滑色块。
# 三种片按噪声分布，且在营地周围、河岸、林缘加密——哪里有人走过或水冲过，哪里就该裸土。
# ================= 萤火虫（夜晚内容 2026-11-03）=================
const FIREFLY_COUNT := 12
var _fireflies: Array = []
var _firefly_t := 0.0

func _build_fireflies() -> void:
	for i in range(FIREFLY_COUNT):
		# 分布在营地与河岸附近（夜晚有看点的地方）
		var ang := rng.randf() * TAU
		var rad := rng.randf_range(4.0, 26.0)
		var x := VILLAGE_CX + cos(ang) * rad
		var z := VILLAGE_CZ + sin(ang) * rad * 0.8
		if _is_water(x, z):
			continue
		var l := OmniLight3D.new()
		l.light_color = Color(0.72, 0.95, 0.55)
		l.light_energy = 0.0
		l.omni_range = 3.4
		l.shadow_enabled = false
		l.position = Vector3(x, ground_h(x, z) + 1.1, z)
		add_child(l)
		_fireflies.append({"l": l, "ph": rng.randf() * TAU, "base": l.position.y, "x": x, "z": z})

func _set_night(night: float) -> void:
	# day_night 每帧调用：night 0..1（1=深夜）
	_firefly_t += get_process_delta_time()
	var e := clampf(night * 1.2, 0.0, 1.0)
	# 角色反壳描边是固定墨色：夜里角色表面变暗后，墨色会比主体更亮、读成发光轮廓。
	# 复用已有的昼夜通道把墨色压到 30%，白天（night=0）保持原值。
	if _player_outline != null and is_instance_valid(_player_outline) \
			and _player_outline.has_method("set_ink_scale"):
		_player_outline.call("set_ink_scale", lerpf(1.0, 0.30, e))
	# 生物的反壳走同一条曲线：creature.gd 自己挂壳（_build_outline），
	# 这里只推墨色倍率。影狼夜里才出现，不压的话夜狼全是发光轮廓。
	for c in get_tree().get_nodes_in_group(&"creature"):
		if is_instance_valid(c) and c.has_method("set_ink_scale"):
			c.call("set_ink_scale", lerpf(1.0, 0.30, e))
	for f in _fireflies:
		var l: OmniLight3D = f["l"]
		# 各自相位的呼吸 + 缓慢游走
		var b := 0.5 + 0.5 * sin(_firefly_t * 1.7 + float(f["ph"]))
		l.light_energy = (0.25 + 0.85 * b) * e
		var dx := sin(_firefly_t * 0.31 + float(f["ph"]) * 2.1) * 1.4
		var dz := cos(_firefly_t * 0.23 + float(f["ph"]) * 1.3) * 1.4
		l.position.x = float(f["x"]) + dx
		l.position.z = float(f["z"]) + dz
		l.position.y = float(f["base"]) + sin(_firefly_t * 0.9 + float(f["ph"])) * 0.45

func _build_ground_litter() -> void:
	# P1.7 草毯 / 低多边形净地：3000 根细枝/土坷垃会浮在草层上，近景读成「裂缝」，整批跳过。
	if _grass_carpet or _clean_ground:
		return
	# 近景小实体（2026-11-03 用户清单④）：细枝/碎石/土坷垃 3000 个，
	# 复用现有批量件（deadwood/branch_pile、rocks/pebble、patch/dirt）缩微档，
	# 不新增 GLB；走 MultiMesh 批量（BATCH_KINDS 已含 patch/deadwood/rocks 不批——
	# deadwood/rocks 在 BATCH_KINDS 里，直接 _spawn_model 即可入批）。
	var n := 3000
	for i in range(n):
		var x := rng.randf_range(-112.0, 112.0)
		var z := rng.randf_range(-112.0, 112.0)
		if _is_water(x, z) or _slope_deg(x, z) > 14.0:
			continue
		var h := ground_h(x, z)
		if h < WATER_Y + 0.18:
			continue
		# 矿区岩地：不撒枝条/土坷垃，避免裸岩上又出现「草地碎屑」。
		if _mine_strength(x, z) > 0.03:
			continue
		# 三类分布：林下偏细枝、河滩偏细枝、营地/裸土偏土坷垃；2026-11-23 起不再撒碎石。
		var grove := _grove_mask(x, z)
		var near_w := _near_water(x, z, 0.5, 4.0)
		var camp_d := Vector2(x - VILLAGE_CX, z - VILLAGE_CZ).length()
		var key := "deadwood/branch_pile"
		var roll := rng.randf()
		if near_w:
			key = "deadwood/branch_pile"
		elif camp_d < 16.0:
			key = "patch/dirt"
		elif grove > 0.7:
			key = "deadwood/branch_pile" if roll < 0.62 else "patch/dirt"
		else:
			key = "patch/dirt" if roll < 0.55 else "deadwood/branch_pile"
		var sc := rng.randf_range(0.10, 0.26)
		var gy := _min_ground(x, z, 0.6 * sc) - 0.03
		_spawn_model(key, x, gy, z, sc, false, 0.0)

func _build_ground_patches() -> void:
	if _no_patches:
		return
	# P1.7 草毯 / 低多边形净地：苔垫平圆盘会变成一块块「浅色拼板」，整批跳过。
	if _grass_carpet or _clean_ground:
		return
	# 2026-12-02：旧版 9000 个平圆盘（苔/土/砾混铺）是俯视下最明显的「圆片感」；
	# 土斑改由地面 shader 的世界空间贴花承担，这里只剩苔垫/砾垫的少量几何。
	var n := 2400
	for i in range(n):
		var x := rng.randf_range(-112.0, 112.0)
		var z := rng.randf_range(-112.0, 112.0)
		# 浮空片片（wild2）：贴片是一块**平**圆盘，铺到坡上时低侧的边会翘到空中。
		# 修法有两条一起：①坡度收到 8° 以内，只铺在接近平的地面上；
		# ②定高改用「贴片半径范围内的最低地面」，这样任何一角都不会翘起来。
		if _is_water(x, z) or _slope_deg(x, z) > 8.0:
			continue
		var h := ground_h(x, z)
		if h < WATER_Y + 0.25:
			continue
		# 矿区岩地：苔垫/土垫/砾垫都不铺；地面由 shader 的 mine_a/mine_b 统一成裸岩。
		if _mine_strength(x, z) > 0.03:
			continue
		# 除了土面本身，也不要铺到道路上、广场上
		if _trail_dist(x, z) < 1.1 or _in_plaza(x, z):
			continue
		# 噪声提供的“该不该长”：大尺度噪声高位 = 稀疏地表，低位 = 草密
		var pm := _patch_mask(x, z, 1)
		var camp_d := Vector2(x - VILLAGE_CX, z - VILLAGE_CZ).length()
		var boost := 1.0
		if camp_d < 16.0:
			boost += 1.35                     # 营地被踩实
		if _near_water(x, z, 0.5, 3.5):
			boost += 0.85                     # 河岸冲刷带
		if rng.randf() > (0.10 + (1.0 - pm) * 1.15) * boost * 0.55:
			continue
		# 均衡四种：河岸偏碎石，林下偏苔，营地偏裸土
		var key := "patch/moss"
		var roll := rng.randf()
		if _near_water(x, z, 0.5, 3.5):
			key = "patch/gravel" if roll < 0.72 else "patch/dirt"
		elif camp_d < 16.0:
			key = "patch/dirt" if roll < 0.66 else "patch/gravel"
		else:
			var grove := _grove_mask(x, z)
			if grove > 0.7:
				key = "patch/moss" if roll < 0.72 else "patch/dirt"
			elif roll < 0.26:
				key = "patch/dirt"
		# 土斑/砾斑走 shader 贴花，不再铺平圆盘；只保留苔垫几何。
		if key == "patch/moss":
			var sc := rng.randf_range(0.20, 0.46)
			# 压到最低地面之下 2 cm：宁可略微埋进地里，也绝不在坡上露出悬空边
			var gy := _min_ground(x, z, 0.95 * sc) - 0.02
			_spawn_model(key, x, gy, z, sc, false, 0.0)


## ---- 地表覆盖接线：沙漠坡脚/洼地砾石带（DESERT_ART_SPEC §B）----
## 落位权重只挂地貌线：坡脚 2~6 m（坡度 4°~16° 包络）+ 洼地（集水线），
## 盆心平地取 0 —— 不按格均匀撒。凹度用 ±4 m 四点现算（与 2 m 曲率场细臂同口径，
## >0 即「四周比我高」）；不依赖 _curv_ready —— 那张场在生产默认下根本不烘。
func _desert_gravel_weight(x: float, z: float) -> float:
	if not _desert_on or _zone_dry_img == null:
		return 0.0
	if _sem_texel_cpu(_zone_dry_img, Vector2(x, z)) < 0.5:
		return 0.0            # 只铺盆心（掩膜 1.0）；旱原环 0.25 不铺
	if _sem_edge_w(x, z) <= 0.5:
		return 0.0
	var sl := _slope_deg(x, z)
	if sl < 3.0 or sl > 20.0:
		return 0.0
	const E := 4.0
	var h := ground_h(x, z)
	var c := (ground_h(x + E, z) + ground_h(x - E, z)
			+ ground_h(x, z + E) + ground_h(x, z - E) - 4.0 * h) / 16.0
	var band := smoothstep(0.006, 0.020, c)
	band *= smoothstep(3.0, 5.0, sl) * (1.0 - smoothstep(16.0, 20.0, sl))
	return band


## ---- 矿渣场掩膜（2026-12-06，用户：矿渣读成一块块散板，要连成场）----
## 「哪里是矿渣场」只挂地貌线：
##   · 采场核心（径向）：矿区圆心 0.62R 内取满 —— 采场本身就是矿渣场；
##   · 洼地/集水线（±4 m 凹度 > 0）：核心内更厚，并沿洼地一直延伸到羽化圈外；
##   · 坡脚（凹 + 坡度 5~18°）：核心外也成带；
##   · 脊线/凸起（凹度 < 0）：核心内变薄露出裸岩，核心外直接断掉；
##   · 陡坡 > 22° 不铺。
## 掩膜同时驱动两件事：碎屑簇的落位权重（cover_scree.layout 的 weight）与
## 地面 shader 的矿尘底色（mine_mask_tex）—— 两者同源，所以碎屑与地面同色，
## 不会再读成「浅灰地面上散着一块块铁板」。
func _mine_field(x: float, z: float) -> float:
	var ms := _mine_strength(x, z)
	if ms <= 0.0:
		return 0.0
	var sl := _slope_deg(x, z)
	if sl > 26.0:
		return 0.0
	var h := ground_h(x, z)
	const E := 4.0
	var c := (ground_h(x + E, z) + ground_h(x - E, z)
			+ ground_h(x, z + E) + ground_h(x, z - E) - 4.0 * h) / 16.0
	return _mine_field_core(x, z, ms, sl, h, c)


## `_mine_field` 的核心：所有采样值由调用方传进来，供烘焙时一次采样多处复用
## （13.2 s → 单块耗时里的头号开销就是重复 ground_h）。
func _mine_field_core(x: float, z: float, ms: float, sl: float, h: float,
		c: float) -> float:
	if ms <= 0.0 or sl > 26.0:
		return 0.0
	if h < WATER_Y + 0.15 or _glass_cut_at(x, z) > 0.0:
		return 0.0
	# 凹度走连续坡：脊线 0 → 平地 0.55 → 洼地 1。
	# 不用两段 smoothstep —— 那样会在 0.62 / 1.0 各出现一个平台，
	# 俯视实拍里读成一圈圈等高线（2026-12-06 第一版就是这么翻车的）。
	var ramp := clampf((c + 0.012) / 0.038, 0.0, 1.0)
	ramp = ramp * ramp * (3.0 - 2.0 * ramp)
	var foot := ramp * smoothstep(4.0, 7.0, sl) * (1.0 - smoothstep(16.0, 22.0, sl))
	var core := smoothstep(0.30, 0.72, ms)
	var w := core * (0.34 + 0.66 * ramp)
	w = maxf(w, foot * 0.85 * smoothstep(0.04, 0.28, ms))
	w *= 1.0 - smoothstep(20.0, 26.0, sl)
	return clampf(w, 0.0, 1.0)


## 矿渣场掩膜 → 地面 shader。没烘成功就不开这一层，否则未绑定的 sampler 会把
## 整片矿区刷成矿尘色。`_make_ground_material` 与 `_apply_ground_zone` 都会调，
## 因为材质是缓存的：第一次建材质时矿区可能还没选址。
func _push_mine_ground_uniforms(gm: Material) -> void:
	var on := false
	if _mine_ground and _mine_zones.size() > 0:
		if _mine_mask_tex.is_empty():
			_bake_mine_mask()
		if _mine_mask_tex.size() > 0 and _mine_mask_rect.size() > 0:
			gm.set_shader_parameter("mine_mask_a", _mine_mask_tex[0])
			gm.set_shader_parameter("mine_mask_rect_a", _mine_mask_rect[0])
			var b := 1 if _mine_mask_tex.size() > 1 else 0
			gm.set_shader_parameter("mine_mask_b", _mine_mask_tex[b])
			gm.set_shader_parameter("mine_mask_rect_b", _mine_mask_rect[b])
			gm.set_shader_parameter("mine_fines_col", MINE_FINES_COL)
			gm.set_shader_parameter("mine_grain",
					Vector2(MINE_GRAIN_FINE, MINE_GRAIN_COARSE))
			gm.set_shader_parameter("mine_field_dbg", 1.0 if _mine_field_dbg else 0.0)
			on = true
	gm.set_shader_parameter("mine_ground_on", 1.0 if on else 0.0)


## 把 `_mine_field` 烘成每处矿区一张 128² 掩膜图（RGBA8）：
##   R = 矿渣场权重  G = 凹度（0.5 = 平地，>0.5 洼地，<0.5 脊线）  B = 坡度/45°
## 地面 shader 直接读它上色，不再自己重算一遍地貌量（保证与碎屑落位同源）。
##
## 2026-12-12 性能：这块原来是「单块 17 s」的全部来源（实测 14.6 s / 首块）。
## 三个改动，输出逐像素不变：
##   1) 采样去重：原来 `_mine_field` + 掩膜通道各算一遍 h / 坡度 / ±4 m 十字，
##      每像素约 18 次 ground_h，现在 9 次（ms=0 的 6% 外圈直接跳）；
##   2) 落盘缓存 user://mine_mask_cache/mask_s<seed>_r128_v1.bin（131 KB），
##      同一 seed 第二次起 ~1 ms；矩形对不上就整份作废，换 seed 不会读到旧图；
##   3) 通道只写 R 的地方不写 G/B（shader 里 `slagw > 0.002` 才用 G/B）。
func _bake_mine_mask() -> void:
	_mine_mask_tex.clear()
	_mine_mask_rect.clear()
	if _mine_zones.is_empty():
		return
	var n := MINE_MASK_RES
	var want: Array = []
	for m in _mine_zones:
		var p: Vector2 = m["p"]
		var r: float = float(m["r"]) * 1.06
		want.append(Vector4(p.x - r, p.y - r, 1.0 / (2.0 * r), 1.0 / (2.0 * r)))
	var t0 := Time.get_ticks_usec()
	if _load_mine_mask_cache(n, want):
		if _p2_on:
			print("[p2] 矿区掩膜 命中缓存 %dus" % (Time.get_ticks_usec() - t0))
		return
	_mine_mask_tex.clear()
	_mine_mask_rect.clear()
	var imgs: Array = []
	for m in _mine_zones:
		var p: Vector2 = m["p"]
		var r: float = float(m["r"]) * 1.06
		var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
		var inv := 1.0 / float(n) * 2.0 * r
		for j in range(n):
			var z := p.y - r + (float(j) + 0.5) * inv
			for i in range(n):
				var x := p.x - r + (float(i) + 0.5) * inv
				var ms := _mine_strength(x, z)
				if ms <= 0.0:
					# 选区外的填充环：权重 0，shader 只读 R，G/B 任意。
					img.set_pixel(i, j, Color(0.0, 0.5, 0.0, 1.0))
					continue
				var sl := _slope_deg(x, z)
				var hh := ground_h(x, z)
				var c := (ground_h(x + 4.0, z) + ground_h(x - 4.0, z)
						+ ground_h(x, z + 4.0) + ground_h(x, z - 4.0) - 4.0 * hh) / 16.0
				var w := _mine_field_core(x, z, ms, sl, hh, c)
				img.set_pixel(i, j, Color(w, clampf(0.5 + c * 18.0, 0.0, 1.0),
						clampf(sl / 45.0, 0.0, 1.0), 1.0))
		imgs.append(img)
		_mine_mask_tex.append(ImageTexture.create_from_image(img))
		_mine_mask_rect.append(Vector4(p.x - r, p.y - r, 1.0 / (2.0 * r), 1.0 / (2.0 * r)))
	_save_mine_mask_cache(n, imgs)
	if _p2_on:
		print("[p2] 矿区掩膜 现烘 %dus（已落盘）" % (Time.get_ticks_usec() - t0))


## 矿区掩膜落盘缓存：同一 seed 只需烘一次。
func _mine_mask_cache_path(n: int) -> String:
	return "user://mine_mask_cache/mask_s%d_r%d_v1.bin" % [SEED, n]


func _load_mine_mask_cache(n: int, want: Array) -> bool:
	var path := _mine_mask_cache_path(n)
	if not FileAccess.file_exists(path):
		return false
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	if int(f.get_32()) != 0x4D4D534B:  # "MMSK"
		return false
	if int(f.get_32()) != n or int(f.get_32()) != want.size():
		return false
	var rects: Array = []
	var datas: Array = []
	for k in range(want.size()):
		var rc := Vector4(f.get_float(), f.get_float(), f.get_float(), f.get_float())
		var wv: Vector4 = want[k]
		if absf(rc.x - wv.x) > 0.01 or absf(rc.y - wv.y) > 0.01 \
				or absf(rc.z - wv.z) > 0.0001 or absf(rc.w - wv.w) > 0.0001:
			f.close()
			return false
		var bytes := f.get_buffer(n * n * 4)
		if bytes.size() != n * n * 4:
			f.close()
			return false
		rects.append(rc)
		datas.append(bytes)
	f.close()
	for k in range(datas.size()):
		var img := Image.create_from_data(n, n, false, Image.FORMAT_RGBA8, datas[k])
		if img == null:
			return false
		_mine_mask_tex.append(ImageTexture.create_from_image(img))
		_mine_mask_rect.append(rects[k])
	return true


func _save_mine_mask_cache(n: int, imgs: Array) -> void:
	var path := _mine_mask_cache_path(n)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.store_32(0x4D4D534B)
	f.store_32(n)
	f.store_32(imgs.size())
	for k in range(imgs.size()):
		var rc: Vector4 = _mine_mask_rect[k]
		f.store_float(rc.x)
		f.store_float(rc.y)
		f.store_float(rc.z)
		f.store_float(rc.w)
		f.store_buffer(imgs[k].get_data())
	f.close()


## 砾石资产 → Mesh（首次用时载入并换成顶点色材质；之后共享）。
func _cover_gravel_mesh(key: String) -> Mesh:
	if _cover_gravel_meshes.has(key):
		return _cover_gravel_meshes[key]
	var info: Dictionary = COVER_GRAVEL.ASSETS.get(key, {})
	if info.is_empty():
		return null
	var ps := load(String(info["path"])) as PackedScene
	if ps == null:
		return null
	var inst := ps.instantiate()
	var mi: MeshInstance3D = null
	for c in inst.find_children("*", "MeshInstance3D", true, false):
		mi = c as MeshInstance3D
		break
	var mesh: Mesh = mi.mesh if mi != null else null
	inst.free()
	if mesh == null:
		return null
	if _cover_gravel_mat == null:
		_cover_gravel_mat = COVER_GRAVEL.make_material()
		# 沙面基色已按 DESERT_ART_SPEC 压到 ×0.35，砾石必须同比例压：
		# 否则砾石带比沙面还亮，读成「沙上撒了一把白米」。
		_cover_gravel_mat.albedo_color = DESERT_GRAVEL_TINT
	for si in range(mesh.get_surface_count()):
		mesh.surface_set_material(si, _cover_gravel_mat)
	_cover_gravel_meshes[key] = mesh
	return mesh


## 按地形法线摆实例：床是 2.36 m 的平片，直接水平摆会在坡上翘边（16° 就是 0.34 m）。
func _cover_xf(x: float, y: float, z: float, yaw: float, s: float) -> Transform3D:
	var e := 0.6
	var dx := ground_h(x + e, z) - ground_h(x - e, z)
	var dz := ground_h(x, z + e) - ground_h(x, z - e)
	var up := Vector3(-dx, 2.0 * e, -dz).normalized()
	var fwd := Vector3.FORWARD - up * Vector3.FORWARD.dot(up)
	if fwd.length_squared() < 1e-6:
		fwd = Vector3.RIGHT
	fwd = fwd.normalized()
	var right := fwd.cross(up).normalized()
	var b := Basis(right, up, -fwd)
	b = b * Basis(Vector3.UP, yaw)
	return Transform3D(b.scaled(Vector3.ONE * s), Vector3(x, y, z))


## 覆盖模块实例 → MultiMesh。节点放在块心、实例用局部坐标：
## visibility_range 是按节点位置算的，留在世界原点会被判成「离相机几千米」整块剔掉。
func _cover_emit(root: Node3D, prefix: String, mesh: Mesh, recs: Array,
		rect: Rect2, vis_end: float) -> void:
	if mesh == null or recs.is_empty():
		return
	var org := Vector3(rect.get_center().x, 0.0, rect.get_center().y)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.use_colors = true
	mm.instance_count = recs.size()
	var box := AABB()
	for i in range(recs.size()):
		var r: Dictionary = recs[i]
		var xf := _cover_xf(float(r["x"]), float(r["y"]), float(r["z"]),
				float(r["yaw"]), float(r["scale"]))
		xf.origin -= org
		mm.set_instance_transform(i, xf)
		mm.set_instance_color(i, r["tint"])
		box = box.expand(xf.origin)
	var mmi := MultiMeshInstance3D.new()
	mmi.name = prefix + String(recs[0]["res"])
	mmi.multimesh = mm
	mmi.position = org
	mmi.custom_aabb = box.grow(3.0)
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# 贴地细节，40 m 外只有几个像素：给可见距离，别让整片床进阴影通道
	mmi.visibility_range_end = vis_end
	mmi.visibility_range_end_margin = 10.0
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	root.add_child(mmi)


## 矿渣资产 → Mesh（首次用时载入并换成顶点色材质；之后共享）。
func _cover_scree_mesh(key: String) -> Mesh:
	if _cover_scree_meshes.has(key):
		return _cover_scree_meshes[key]
	var info: Dictionary = COVER_SCREE.ASSETS.get(key, {})
	if info.is_empty():
		return null
	var ps := load(String(info["path"])) as PackedScene
	if ps == null:
		return null
	var inst := ps.instantiate()
	var mi: MeshInstance3D = null
	for c in inst.find_children("*", "MeshInstance3D", true, false):
		mi = c as MeshInstance3D
		break
	var mesh: Mesh = mi.mesh if mi != null else null
	inst.free()
	if mesh == null:
		return null
	if _cover_scree_mat == null:
		_cover_scree_mat = COVER_SCREE.make_material()
		_cover_scree_mat.albedo_color = MINE_SCREE_TINT
		if _mine_scree_grey:
			# 诊断：换成中性灰 0.5（线性 0.214）且不吃顶点色，
			# 配合 --mine-scree-dbg=1 的分层纯色，可以直接量出世界的光强系数。
			_cover_scree_mat.vertex_color_use_as_albedo = false
			_cover_scree_mat.albedo_color = Color(0.5, 0.5, 0.5)
	for si in range(mesh.get_surface_count()):
		mesh.surface_set_material(si, _cover_scree_mat)
	_cover_scree_meshes[key] = mesh
	return mesh


## 每块建一次矿区矿渣/土痕层（mine · gravel 0.45 + mud 0.10）。
## 与沙漠砾石带同一套接线：不走 _spawn_model（那条路吃全局 rng），只用独立种子，
## 同 seed 生成结果逐位不变。权重 = `_mine_field` 矿渣场掩膜（与地面 shader 同源）。
func _build_chunk_scree(rect: Rect2, root: Node3D) -> void:
	if not _mine_scree or _mine_zones.is_empty():
		return
	var cc := rect.get_center()
	var half := rect.size.length() * 0.5
	var near := false
	for m in _mine_zones:
		var p: Vector2 = m["p"]
		if cc.distance_to(p) < float(m["r"]) + half:
			near = true
			break
	if not near:
		return
	var recs := COVER_SCREE.layout(rect, _region_seed, {
		"ground_y": func(x: float, z: float) -> float: return ground_h(x, z),
		"weight": func(x: float, z: float) -> float:
			# 掩膜是渐变的（脊线薄、洼地厚），但碎屑簇在场内要铺满 ——
			# 薄的只是矿尘底色，不是碎屑。
			return smoothstep(0.10, 0.45, _mine_field(x, z)),
		"weight_trod": func(x: float, z: float) -> float:
			return clampf((_mine_strength(x, z) - 0.08) / 0.30, 0.0, 1.0),
		"slope": func(x: float, z: float) -> float: return _slope_deg(x, z),
		"blocked": func(x: float, z: float) -> bool:
			return ground_h(x, z) < WATER_Y + 0.15 or _glass_cut_at(x, z) > 0.0,
	})
	if recs.is_empty():
		return
	var groups := {}
	for r in recs:
		var k := String(r["res"])
		if not groups.has(k):
			groups[k] = []
		(groups[k] as Array).append(r)
	if _mine_scree_dbg:
		var line := "[scree] c=(%d,%d)" % [int(cc.x / 32.0), int(cc.y / 32.0)]
		for k in groups:
			line += " %s=%d" % [k, (groups[k] as Array).size()]
		print(line)
	for k in groups:
		var grp: Array = groups[k]
		if _mine_scree_dbg:
			var dbg_col := {"bed_a": Color(1, 0, 0), "bed_b": Color(1, 0, 0),
				"shard": Color(0, 1, 0), "chunk": Color(0, 0, 1),
				"trod": Color(1, 1, 0)}
			for r in grp:
				r["tint"] = dbg_col.get(k, Color(1, 1, 1))
		_cover_emit(root, "CoverScree_", _cover_scree_mesh(k), grp, rect, 75.0)


## 每块建一次砾石带（MultiMesh，不走 _spawn_model：那条路会吃全局 rng，
## 改了就会动到树/石/草的落位）。只用独立种子，同 seed 生成结果逐位不变。
func _build_chunk_cover(rect: Rect2, root: Node3D) -> void:
	if not _desert_gravel or not _desert_on:
		return
	var cc := rect.get_center()
	if _desert_t(cc.x, cc.y) > 1.7:
		return                      # 整块都在盆地外，直接否
	var acc := COVER_GRAVEL.accept_for_coverage(DESERT_GRAVEL_BAND_COVER)
	var recs := COVER_GRAVEL.layout(rect, _region_seed, {
		"ground_y": func(x: float, z: float) -> float: return ground_h(x, z),
		"weight": func(x: float, z: float) -> float: return _desert_gravel_weight(x, z),
		"slope": func(x: float, z: float) -> float: return _slope_deg(x, z),
		"blocked": func(x: float, z: float) -> bool:
			return ground_h(x, z) < WATER_Y + 0.15 or _glass_cut_at(x, z) > 0.0,
	}, "desert", acc)
	if recs.is_empty():
		return
	var groups := {}
	for r in recs:
		var k := String(r["res"])
		if not groups.has(k):
			groups[k] = []
		(groups[k] as Array).append(r)
	for k in groups:
		_cover_emit(root, "CoverGravel_", _cover_gravel_mesh(k), groups[k], rect, 75.0)


func _build_gravel_patches() -> void:
	# [x, z, 片数, 散布半径]
	var spots := [
		[0.0, 7.5, 2, 2.2],          # 出生营地村口（玩家来向）
		[15.5, 21.5, 2, 2.5],        # 苍翠村落西南口（朝出生地		[26.0, 15.5, 1, 2.0],        # 村落北侧入口
		[34.2, -5.6, 3, 3.0],        # 紫晶高台楔形坡道		[79.0, 6.0, 2, 2.5],         # 外围丘陵东脚
		[-9.0, 79.0, 2, 2.5],        # 外围丘陵南脚
		[-46.0, -20.0, 1, 2.2],      # 河岸南滩（碎石带，压住岸线）
	]
	for sp in spots:
		for i in range(int(sp[2])):
			var x: float = sp[0] + rng.randf_range(-float(sp[3]), float(sp[3]))
			var z: float = sp[1] + rng.randf_range(-float(sp[3]), float(sp[3]))
			_spawn_model("rocks/gravel", x,
				_min_ground(x, z, 1.2) - 0.06, z,
				rng.randf_range(0.9, 1.3), false, 0.0)

