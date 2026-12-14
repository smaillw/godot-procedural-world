extends RefCounted
## 地表分层规则表（2026-12-02）
##
## 分工原则：
##   地面 shader 只保留三件 —— 色板基色 + 低频起伏 + 地貌过渡带；
##   中频/高频（颗粒、花纹、细碎色斑）在**覆盖度高**的地方退场，交给覆盖模块
##   （草、落叶、碎石、雪壳、泥壳）承担；覆盖稀薄或不存在的地貌
##   （碎石坡、崖壁、沙滩、干泥滩）保留纹理层。
##   所有覆盖模块的边缘/过渡带一律以地面色板为底 —— shader 里纹理只是
##   「乘在基色上的细节」，淡出后自然回到底层色，不需要额外兜底色。
##
## 字段：
##   zone_fam    地面语义族，必须与 shader 的 zone_family_of 同号：
##               0 湿/林下、1 草甸、2 干/高/旱（土黄）、3 裸土
##   modules     覆盖模块 → 目标覆盖率（0..1，可加总超过 1，表示叠层）
##   texture_min 纹理层下限：覆盖率低于阈值时「补回」纹理，最低保留这么多
##   grass_gain  短草密度倍率（相对草原 1.0，沿用 GRASS_BIOME 的口径）
##
## world_gen 以 const 形式 preload；改这张表即改全局分层，不需要动逻辑。

const RULES := {
	"plain": {
		"zone_fam": 1, "texture_min": 0.08, "grass_gain": 1.00,
		"modules": {"grass": 0.90, "leaf": 0.02, "gravel": 0.02},
	},
	"lake": {
		"zone_fam": 0, "texture_min": 0.12, "grass_gain": 1.00,
		"modules": {"grass": 0.85, "gravel": 0.08, "mud": 0.02},
	},
	"forest": {
		"zone_fam": 0, "texture_min": 0.15, "grass_gain": 0.55,
		"modules": {"leaf": 0.55, "grass": 0.30, "gravel": 0.04, "mud": 0.02},
	},
	"highland": {
		"zone_fam": 2, "texture_min": 0.30, "grass_gain": 0.50,
		"modules": {"grass": 0.42, "gravel": 0.30, "snow": 0.05},
	},
	"snow": {
		"zone_fam": 2, "texture_min": 0.20, "grass_gain": 0.08,
		"modules": {"snow": 0.80, "gravel": 0.05},
	},
	"desert": {
		# 2026-12-06 用户：沙漠的草要「零星」——零散几丛，不成片、不铺毯。
		# 0.02 时近景 3 m 内能撞见两丛，读成一小片；0.006 近景一丛都撞不见。
		# 0.012 = 同一机位大约一丛、时有时无，才是零星。
		"zone_fam": 2, "texture_min": 1.00, "grass_gain": 0.012,
		"modules": {"mud": 0.08, "gravel": 0.12},
	},
	"mine": {
		# 2026-12-06：矿渣从「按格撒方片」改成「地貌掩膜 + 碎屑簇」。
		# gravel 现在是**矿渣场掩膜的面积占比**（world_gen._mine_field：采场核心 +
		# 洼地/集水线 + 坡脚成带），实测铁矿 0.65 / 煤矿 0.70 存在、平均权重 0.30~0.35；
		# 场内的碎屑几何只盖住约 35%（cover_scree.debris_in_field），其余是地面 shader
		# 的矿尘底色。掩膜外（脊线 / 陡坡 / 采场边缘）留裸岩。
		"zone_fam": 2, "texture_min": 0.70, "grass_gain": 0.02,
		"modules": {"gravel": 0.65, "mud": 0.10},
	},
}

const DEFAULT_RULE := {
	"zone_fam": 1, "texture_min": 0.20, "grass_gain": 1.0,
	"modules": {"grass": 0.80},
}


static func rule(biome: String) -> Dictionary:
	return RULES.get(biome, DEFAULT_RULE)


static func modules(biome: String) -> Dictionary:
	return rule(biome)["modules"]


## 覆盖加总（超过 1 视为满覆盖）。
static func coverage(biome: String) -> float:
	var s := 0.0
	for k in modules(biome):
		s += float(modules(biome)[k])
	return minf(s, 1.0)


## 纹理层权重：覆盖越薄越接近 1；覆盖率低于阈值时由 texture_min 兜底补回。
static func texture_weight(biome: String) -> float:
	var r := rule(biome)
	return clampf(1.0 - coverage(biome), float(r["texture_min"]), 1.0)


## 短草密度倍率（替换旧的 GRASS_BIOME 表，单一数据源）。
static func grass_gain(biome: String) -> float:
	return float(rule(biome)["grass_gain"])


## 地面 shader 的逐语义族纹理权重 LUT（4 项：干/高/陡、湿/林下、草甸、裸土）。
## 每族取同族各地貌的**平均**纹理权重 —— 稀疏地貌保留纹理，草甸/林下淡出。
static func zone_texture_lut() -> PackedFloat32Array:
	var acc := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
	var n := PackedInt32Array([0, 0, 0, 0])
	for b in RULES:
		var f: int = clampi(int(RULES[b]["zone_fam"]), 0, 3)
		acc[f] += texture_weight(b)
		n[f] += 1
	var out := PackedFloat32Array([1.0, 1.0, 1.0, 1.0])
	for f in range(4):
		out[f] = float(acc[f] / float(n[f])) if n[f] > 0 else 1.0
	# 裸土族（3）不在地表分层主表里：保留一半纹理，避免土块被抹成纯色。
	out[3] = 0.55
	return out
