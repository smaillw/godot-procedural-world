## 群落专项植被表（BIOME_VEG §3）——**唯一真源**，world_gen 只照表执行。
##
## 为什么要单独一张表，而不是把概率散在 world_gen 的散布大循环里：
##   · 那张循环已经两千多行，加一条 if 就要重掷整张地图的随机流（改一处、全图变样）；
##   · 「哪个群落长什么」是需要和策划对口径的内容，不是代码细节，必须能一眼读完。
##   ｜ 于是这里只放数据，world_gen `_place_biome_veg()` 用**独立 RNG**照表落点，
##     与既有散布互不干扰（同 seed 的树/石/草布点一格不动）。
##
## 字段
##   res        资源键（必须已在 QUAD_ALIAS 里有映射）
##   p          每个候选格的命中率（候选格 VEG_CELL = 3.0 m，含抖动）
##   scale      [最小, 最大] 等比缩放
##   water      是否要求「8 m 内有水」；band 是离水高度带（米，相对本地水位）
##   slope_max  坡度上限（度）
##   clump      [最少, 最多] 同点连生几株（芦苇/高草成丛，仙人掌永远 1）
##   harvest    "" = 纯装饰；"fiber" = 可采纤维（挂 harvestable）
##   amount     采集产量
##   respawn    采空后长回来的秒数（<=0 表示用 harvestable 默认）
##
## 摆放顺序（用户 2026-11-19 的口径）：先中性（草原）→ 再极值（旱原/雪线）→ 中间批量。
## 本表按这个顺序排列，读表即读优先级。
extends RefCounted

const VEG_CELL := 3.0
const BIOME_CELL := 12.0   # 群落采样网格：12 m 一格，落点取最近格（省 26 次 ground_h/点）

## 每个群落一个数组；空数组 = 该群落不生任何专项植被。
const ROWS := {
	# ---------------------------------------------------------------- ① 中性：草原
	"plain": [
		# 高草：草原的纤维来源。独立于「可清理的草地短草」——短草清理不掉东西，
		# 想要纤维必须找这种高草丛（用户 2026-11-20 口径）。
		{"res": "harvest/fiber_full", "p": 0.055, "scale": [1.05, 1.45],
		 "water": false, "slope_max": 16.0, "clump": [1, 3],
		 "harvest": "fiber", "amount": 1, "respawn": 45.0, "tag": "高草"},
		# 灌木：用户原话「草地就是普通的草和灌木」。全局散布本来也长灌木，
		# 但那条按 soil/wet 走、在草地上常常稀到看不见；这里补一层"草原保证有"。
		{"res": "shrubs/shrub", "p": 0.080, "scale": [0.55, 0.85],
		 "water": false, "slope_max": 18.0, "clump": [1, 2],
		 "harvest": "", "amount": 0, "respawn": 0.0, "tag": "灌木"},
		# 浆果丛：草原的可收集食物。低密度（一个 60 m 区块 2~4 丛），
		# 不跟全局 _harvest_roll 抢戏，只保证"草原一定找得到浆果"。
		{"res": "harvest/berry_full", "p": 0.012, "scale": [0.95, 1.15],
		 "water": false, "slope_max": 20.0, "clump": [1, 1],
		 "harvest": "berries", "amount": 2, "respawn": 90.0, "tag": "浆果"},
	],
	# ---------------------------------------------------------------- ② 极值：沙漠
	# 沙盆核心：只有仙人掌、风干树桩。没有草——沙面上一撮草会立刻把「沙漠」读回「旱原」。
	# 2026-11-23 P0.5：旱原已整体删除，原盆缘环并入沙漠；矿区作为独立 tier3 群落，
	# 植被由 world_gen 的 _mine_strength 直接清空，本表不再保留 steppe 行。
	"desert": [
		# 仙人掌：沙漠唯一的高植被，兼当路标。稀疏、单生、不连片。
		# 密度 0.10 实测一个区块 18~30 株，近景就是一片仙人掌林；四轮降到 0.025，
		# 一个 60 m 区块 4~7 株，才读得出「沙漠里的路标」。
		{"res": "desert/cactus", "p": 0.025, "scale": [0.75, 1.10],
		 "water": false, "slope_max": 24.0, "clump": [1, 1],
		 "harvest": "", "amount": 0, "respawn": 0.0, "tag": "仙人掌",
		 "collide": 0.34},
		# 枯木桩：盆地里偶有几根风干的树桩，给沙丘一点竖向剪影。
		{"res": "deadwood/snag", "p": 0.007, "scale": [0.8, 1.1],
		 "water": false, "slope_max": 20.0, "clump": [1, 1],
		 "harvest": "", "amount": 0, "respawn": 0.0, "tag": "枯木桩"},
	],
	# ---------------------------------------------------------------- ② 极值：雪线
	"snow": [
		# 雪线不长专项植被：只有零星枯草从雪里露头（纯装饰，密度是草原的 1/10）。
		# 雪下枯草做成可采：雪线原本一个可收集都没有，太绝；干草能搓纤维，
		# 但长得很慢（90 s），只够"应急补一根"，不足以在雪原安家。
		{"res": "grass/high", "p": 0.008, "scale": [0.35, 0.52],
		 "water": false, "slope_max": 24.0, "clump": [1, 1],
		 "harvest": "fiber", "amount": 1, "respawn": 90.0, "tag": "雪下枯草"},
		# 雪线针叶矮灌：雪原不是"只有白雪+枯草"，需要几团深色剪影破掉纯白。
		# 2026-11-21 八轮：先补真正的雪松。旧雪原一行只有灌/枯木桩，
		# 树冠雪盖 shader 根本没有实例可挂；这里按 3 m 候选格低密度补一层雪松。
		{"res": "trees/snowpine", "p": 0.012, "scale": [0.45, 0.72],
		 "water": false, "slope_max": 24.0, "clump": [1, 1],
		 "harvest": "", "amount": 0, "respawn": 0.0, "tag": "雪松",
		 "collide": 0.46},
		{"res": "shrubs/shrub_conifer", "p": 0.018, "scale": [0.65, 1.00],
		 "water": false, "slope_max": 26.0, "clump": [1, 1],
		 "harvest": "", "amount": 0, "respawn": 0.0, "tag": "雪线针叶灌"},
		# 2026-11-21 九轮：雪线枯木桩实拍是一整根黄绿枯干、没有雪盖，近景比雪松
		# 还抢眼，读成“上一版忘了清的残留”。这里**保留规则但把缩放压到 0.001**：
		# 直接删规则会少掉几次随机调用，整片雪原的树位都会重掷；压成不可见既清画面，
		# 又保持随机流和树位不变。
		{"res": "deadwood/snag", "p": 0.006, "scale": [0.001, 0.001],
		 "water": false, "slope_max": 22.0, "clump": [1, 1],
		 "harvest": "", "amount": 0, "respawn": 0.0, "tag": "雪线枯木桩（已隐藏）"},
		# P0：雪线原本没有任何可采食物，猎物又只在出生点 190 m 圈投放一次，
		# 远雪线就是「有纤维、没饭吃」。这里补雪下菌：复用既有蘑菇采集件与模型，
		# 不新增资产键，避免又造一个「图标/模型对不上」的坑。
		# 密度参数是 0.035，但不等于满山都是：高雪区一次流式加载实测只找到 1 丛。
		# 先保证「有可采、能回」，长期定居粮仓另做；不要拿表上概率当实际分布。
		{"res": "harvest/shroom_full", "p": 0.035, "scale": [0.55, 0.72],
		 "water": false, "slope_max": 22.0, "clump": [1, 1],
		 "harvest": "mushrooms", "amount": 2, "respawn": 90.0, "tag": "雪下菌"},
	],
	# ---------------------------------------------------------------- ③ 中间：湖畔湿地 / 沼泽
	"lake": [
		# 芦苇：沼泽的标志。要求 8 m 内有水 + 离水面 0.05~1.6 m，成丛 3~6 株。
		# 暂不可采（芦苇的用途是"编席/盖顶"，还没做这条产业链，先只做识别度）。
		{"res": "water/reeds_green", "p": 0.52, "scale": [0.75, 1.30],
		 "water": true, "band": [0.05, 1.60], "slope_max": 20.0, "clump": [3, 6],
		 "harvest": "", "amount": 0, "respawn": 0.0, "tag": "芦苇"},
		# 湿地里也有高草，但比草原稀：水边能采纤维，是"沼泽不缺绳"的兜底。
		{"res": "harvest/fiber_full", "p": 0.030, "scale": [1.0, 1.35],
		 "water": true, "band": [0.10, 3.0], "slope_max": 14.0, "clump": [1, 2],
		 "harvest": "fiber", "amount": 1, "respawn": 45.0, "tag": "高草"},
		# 湿生蕨：芦苇带内侧的过渡层。没有它，岸线就是"水→芦苇→裸土"三档硬切。
		{"res": "ferns/fern", "p": 0.050, "scale": [0.9, 1.3],
		 "water": true, "band": [0.20, 4.0], "slope_max": 14.0, "clump": [1, 2],
		 "harvest": "", "amount": 0, "respawn": 0.0, "tag": "湿生蕨"},
		# 湿地蘑菇：沼泽的可收集食物（比林下少一档，但确实有）。
		{"res": "harvest/shroom_full", "p": 0.020, "scale": [0.85, 1.1],
		 "water": true, "band": [0.20, 3.2], "slope_max": 14.0, "clump": [1, 1],
		 "harvest": "mushrooms", "amount": 2, "respawn": 75.0, "tag": "蘑菇"},
	],
	# ---------------------------------------------------------------- ③ 中间：密林
	"forest": [
		{"res": "harvest/fiber_full", "p": 0.035, "scale": [0.95, 1.30],
		 "water": false, "slope_max": 18.0, "clump": [1, 2],
		 "harvest": "fiber", "amount": 1, "respawn": 45.0, "tag": "高草"},
		# 蕨：林下标志。全局散布也长蕨（wet>0.55 且连续林密度够），但那条在
		# 林缘常断档；这里按"密林"再补一层，保证走进林子脚下一定是蕨不是裸土。
		{"res": "ferns/fern", "p": 0.060, "scale": [0.85, 1.25],
		 "water": false, "slope_max": 22.0, "clump": [1, 2],
		 "harvest": "", "amount": 0, "respawn": 0.0, "tag": "蕨"},
		# 蘑菇：密林的可收集食物。湿林下才长（规则本身由群落=forest 保证）。
		{"res": "harvest/shroom_full", "p": 0.016, "scale": [0.85, 1.15],
		 "water": false, "slope_max": 18.0, "clump": [1, 2],
		 "harvest": "mushrooms", "amount": 2, "respawn": 75.0, "tag": "蘑菇"},
	],
	# ---------------------------------------------------------------- ③ 中间：高山
	"highland": [
		# 高山草甸：高草更矮更稀，坡度放宽（草甸本来就在坡上）。
		{"res": "harvest/fiber_full", "p": 0.018, "scale": [0.75, 1.05],
		 "water": false, "slope_max": 24.0, "clump": [1, 2],
		 "harvest": "fiber", "amount": 1, "respawn": 60.0, "tag": "高山高草"},
		# 针叶矮灌：42 m 以上换针叶型（与全局散布同一条高度规则），
		# 在这里显式写一份，保证高山带不会只剩草。
		{"res": "shrubs/shrub_conifer", "p": 0.020, "scale": [1.2, 1.8],
		 "water": false, "slope_max": 24.0, "clump": [1, 1],
		 "harvest": "", "amount": 0, "respawn": 0.0, "tag": "针叶灌木"},
		# 高蕨：山腰草甸的竖向层次。
		{"res": "ferns/fern_tall", "p": 0.020, "scale": [0.8, 1.1],
		 "water": false, "slope_max": 26.0, "clump": [1, 2],
		 "harvest": "", "amount": 0, "respawn": 0.0, "tag": "高蕨"},
		# 高山浆果：山腰的可收集食物。长得慢（120 s），换取"上一趟山不至于空手"。
		{"res": "harvest/berry_full", "p": 0.010, "scale": [0.85, 1.05],
		 "water": false, "slope_max": 24.0, "clump": [1, 1],
		 "harvest": "berries", "amount": 2, "respawn": 120.0, "tag": "高山浆果"},
	],
}

## 表里出现过、但 QUAD_ALIAS 还没登记的键——world_gen 启动时校验，缺一个就报警，
## 避免"表里写了、世界里没有"的静默失败（这类 bug 之前吃过一次：6 个假承诺键）。
static func res_keys() -> Array:
	var out := []
	for bid in ROWS:
		for r in ROWS[bid]:
			var k := String(r["res"])
			if not out.has(k):
				out.append(k)
	return out

static func rules_for(biome_id: String) -> Array:
	return ROWS.get(biome_id, [])
