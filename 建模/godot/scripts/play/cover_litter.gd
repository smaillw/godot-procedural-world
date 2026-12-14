extends RefCounted
## 林下落叶层覆盖模块（forest · leaf）
##
## 目标覆盖率不在本文件写死：直接读 cover_rules.gd 的 forest.leaf（当前 0.55）。
## 改那张表，这里的铺装密度会跟着变；本模块只负责「怎么把 0.55 铺出来」。
##
## 形态：
##   · mat_a / mat_b   3.5×3.0 m 落叶毯垫：两层薄底盘 + 22~24 片大叶
##                     + 7 片折叶 + 4~5 根枯枝。叶面 0.30~0.55 m，抬到顶面之上，
##                     俯视先读到叶片/枯枝，不是一块棕色饼。B 版叶量更密、轮廓更横。
##   · twigs           1.0×0.6 m 枯枝束，补在毯垫边缘，打散 3.2 m 网格重复。
##   · rot             0.9×0.8 m 腐叶堆，暗湿小丘，只出现在部分毯垫内。
##
## 几何/面数（单件，平直着色，单材质，全四边形）：
##   mat_a 296 tri / mat_b 312 tri / twigs 76 tri / rot 118 tri。
##
## 颜色绑定（顶点色 COLOR_0，线性）：
##   毯垫底盘   litter_rot (0.040,0.030,0.017) → litter_d (0.061,0.038,0.019)
##   毯垫顶面   litter (0.147,0.087,0.042) → litter_l (0.258,0.153,0.072)
##   叶片       litter_d / litter / leaf_warm (0.262,0.144,0.060) /
##              leaf_pale (0.397,0.231,0.105) / litter_rot 五档混用
##   枯枝       twig (0.107,0.063,0.033) / twig_d (0.048,0.030,0.015)
##   资产只烘「中性暖棕 + 明暗」，优势树种色由实例 tint 乘上去：
##     oak/verdant 近中性、cherry/blossom 偏粉、conifer 偏冷褐、
##     amethyst/glowmoon 偏冷紫蓝；秋季再乘暖黄。见 tint_for()。
##
## 落位：
##   · 3.2 m 方格逐格接受，接受概率由目标覆盖率反解（见 accept_probability）。
##   · 毯垫压地 2 cm；坡 > 24° 不铺毯垫，> 28° 连枯枝/腐叶堆也不铺。
##   · 正式集成时把树冠投影/林地 mask 作为 surface.weight 传入，
##     小径/水边由 surface.blocked 压掉；本模块不直接读 world_gen。

const RULES := preload("res://scripts/play/cover_rules.gd")

const BIOME := "forest"
const MODULE_KEY := "leaf"

# ---- 铺装参数（米） ----
const CELL_STEP := 3.2
const BED_SIZE := 3.5
## 毯垫有效覆盖占包围盒比例（不规则边缘 + 叶间缝隙）。
const BED_FILL := 0.66
const TWIG_CHANCE := 0.50
const ROT_CHANCE := 0.28
const BED_MAX_SLOPE := 24.0
const ACCENT_MAX_SLOPE := 28.0
const BED_SINK := 0.020
const TWIG_SINK := 0.012
const ROT_SINK := 0.015

# ---- 独立资产 ----
const ASSETS := {
	"mat_a": {"path": "res://assets/quad/qt_cover_litter_mat_a.glb", "tri": 296,
		"size": Vector2(3.50, 3.06), "kind": "bed"},
	"mat_b": {"path": "res://assets/quad/qt_cover_litter_mat_b.glb", "tri": 312,
		"size": Vector2(3.78, 3.03), "kind": "bed"},
	"twigs": {"path": "res://assets/quad/qt_cover_litter_twigs.glb", "tri": 76,
		"size": Vector2(1.00, 0.61), "kind": "scatter"},
	"rot": {"path": "res://assets/quad/qt_cover_litter_rot.glb", "tri": 118,
		"size": Vector2(0.94, 0.76), "kind": "rot"},
}
const BED_WEIGHTS := {"mat_a": 0.55, "mat_b": 0.45}

# ---- 色板（线性；与 cover-procedural/build_cover_assets.py 同源） ----
const PALETTE := {
	"litter_d": Color(0.061, 0.038, 0.019),
	"litter": Color(0.147, 0.087, 0.042),
	"litter_l": Color(0.258, 0.153, 0.072),
	"leaf_warm": Color(0.262, 0.144, 0.060),
	"leaf_pale": Color(0.397, 0.231, 0.105),
	"litter_rot": Color(0.040, 0.030, 0.017),
	"twig": Color(0.107, 0.063, 0.033),
	"twig_d": Color(0.048, 0.030, 0.015),
}
## 语义 → 色板键；生成器按这张表给面写 COLOR_0，集成层不需要再猜颜色。
const COLOR_BIND := {
	"mat_dark": "litter_d",
	"mat_mid": "litter",
	"mat_light": "litter_l",
	"leaf_warm": "leaf_warm",
	"leaf_pale": "leaf_pale",
	"leaf_dark": "litter_rot",
	"twig": "twig",
	"twig_dark": "twig_d",
}

## 优势树种 → 落叶 tint（乘在资产中性暖棕上，线性空间）。
## 与 world_gen._dom_leaf_tint 同口径：cherry/blossom 偏粉、conifer 偏冷褐、
## amethyst/glowmoon 偏冷紫蓝。数值刻意压在 0.84~1.12，避免过曝/荧光。
const SPECIES_TINT := {
	"oak": Color(1.00, 0.97, 0.88),
	"verdant": Color(0.96, 1.00, 0.90),
	"birch": Color(1.06, 1.02, 0.92),
	"cherry": Color(1.10, 0.84, 0.90),
	"blossom": Color(1.12, 0.86, 0.93),
	"amethyst": Color(0.96, 0.88, 1.04),
	"glowmoon": Color(0.92, 0.96, 1.02),
	"conifer": Color(0.86, 0.90, 0.80),
	"snowpine": Color(0.84, 0.90, 0.86),
	"palm": Color(1.02, 0.98, 0.86),
}
const SEASON_TINT := {
	"spring": Color(1.00, 1.04, 0.96),
	"summer": Color(1.00, 1.00, 1.00),
	"autumn": Color(1.14, 0.94, 0.76),
	"winter": Color(0.90, 0.92, 0.90),
}
const WET_TINT := Color(0.74, 0.78, 0.82)


## cover_rules.gd 给本模块的目标覆盖率（默认 forest；plain 只有 0.02）。
static func target_coverage(biome: String = BIOME) -> float:
	return float(RULES.modules(biome).get(MODULE_KEY, 0.0))


## 单块毯垫的有效覆盖面积（m²）：包围盒面积 × 填充率。
static func bed_area() -> float:
	return BED_SIZE * BED_SIZE * BED_FILL


## 由目标覆盖率反解方格接受概率。
static func accept_probability(biome: String = BIOME) -> float:
	var cell_area := CELL_STEP * CELL_STEP
	return clampf(target_coverage(biome) * cell_area / bed_area(), 0.0, 1.0)


## 当前参数实际得到的覆盖率（毯垫 + 枯枝 + 腐叶堆，用于 design_check 对表）。
static func coverage_estimate(biome: String = BIOME) -> float:
	var cell_area := CELL_STEP * CELL_STEP
	var p := accept_probability(biome)
	var beds := p * bed_area() / cell_area
	var twigs := p * TWIG_CHANCE * twig_area() / cell_area
	var rots := p * ROT_CHANCE * rot_area() / cell_area
	return minf(1.0, beds + twigs + rots)


static func twig_area() -> float:
	var s: Vector2 = ASSETS["twigs"]["size"]
	return s.x * s.y * 0.30


static func rot_area() -> float:
	var s: Vector2 = ASSETS["rot"]["size"]
	return s.x * s.y * 0.65


static func avg_bed_tri() -> float:
	return float(ASSETS["mat_a"]["tri"]) * float(BED_WEIGHTS["mat_a"]) \
		+ float(ASSETS["mat_b"]["tri"]) * float(BED_WEIGHTS["mat_b"])


## 每 100 m² 的实例数与三角面估算（按当前覆盖率与概率）。
static func budget_per_100m2(biome: String = BIOME) -> Dictionary:
	var cells := 100.0 / (CELL_STEP * CELL_STEP)
	var p := accept_probability(biome)
	var beds := cells * p
	var twigs := beds * TWIG_CHANCE
	var rots := beds * ROT_CHANCE
	var tri_beds := beds * avg_bed_tri()
	var tri_twigs := twigs * float(ASSETS["twigs"]["tri"])
	var tri_rots := rots * float(ASSETS["rot"]["tri"])
	var tris := tri_beds + tri_twigs + tri_rots
	return {
		"beds": beds, "twigs": twigs, "rots": rots,
		"instances": beds + twigs + rots,
		"tris": tris,
		"tris_per_m2": tris / 100.0,
		"coverage": coverage_estimate(biome),
	}


## 指定面积的实例/面数估算（文档里的 64×64 区块、整图林地都用它）。
static func estimate_for_area(area_m2: float, biome: String = BIOME) -> Dictionary:
	var b := budget_per_100m2(biome)
	var k := area_m2 / 100.0
	return {
		"area_m2": area_m2,
		"instances": float(b["instances"]) * k,
		"tris": float(b["tris"]) * k,
		"coverage": float(b["coverage"]),
	}


static func design_check(biome: String = BIOME) -> Dictionary:
	return {
		"biome": biome, "module": MODULE_KEY,
		"target": target_coverage(biome), "actual": coverage_estimate(biome),
		"accept": accept_probability(biome), "bed_area_m2": bed_area(),
		"budget_100m2": budget_per_100m2(biome),
	}


static func load_scene(key: String) -> PackedScene:
	var info: Dictionary = ASSETS.get(key, {})
	if info.is_empty():
		return null
	return load(String(info["path"])) as PackedScene


## 优势树种 / 季节 / 湿度 → 实例乘子。
static func tint_for(dominant: String, season: String = "summer",
		wetness: float = 0.0) -> Color:
	var c := Color(1, 1, 1)
	c = _mul(c, SPECIES_TINT.get(dominant, Color(1, 1, 1)))
	c = _mul(c, SEASON_TINT.get(season, Color(1, 1, 1)))
	c = c.lerp(_mul(c, WET_TINT), clampf(wetness, 0.0, 1.0))
	return Color(minf(c.r, 1.25), minf(c.g, 1.25), minf(c.b, 1.25))


## 独立预览/自带材质：打开顶点色、关 sRGB、全粗糙。
static func make_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = false
	m.roughness = 1.0
	m.metallic = 0.0
	m.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	m.cull_mode = BaseMaterial3D.CULL_BACK
	return m


## 生成铺装实例（不建节点，返回描述数组，方便集成层走 MultiMesh）。
##
## surface 可选回调（缺省 = 平地、权重 1）：
##   "ground_y" : Callable(x, z) -> float
##   "weight"   : Callable(x, z) -> float   # 0..1 林地/树冠投影权重
##   "slope"    : Callable(x, z) -> float   # 度
##   "blocked"  : Callable(x, z) -> bool    # 小径/水边/建筑
##   "tint"     : Callable(x, z) -> Color   # 逐实例乘子（可含物种色）
##
## 返回：[{res, kind, layer, x, y, z, yaw, scale, tint}, ...]
static func layout(rect: Rect2, seed_value: int, surface: Dictionary = {}) -> Array:
	var out: Array = []
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return out
	var ground_y: Callable = _cb(surface, "ground_y")
	var weight_cb: Callable = _cb(surface, "weight")
	var slope_cb: Callable = _cb(surface, "slope")
	var blocked_cb: Callable = _cb(surface, "blocked")
	var tint_cb: Callable = _cb(surface, "tint")
	var x0 := int(floor(rect.position.x / CELL_STEP))
	var x1 := int(ceil(rect.end.x / CELL_STEP))
	var z0 := int(floor(rect.position.y / CELL_STEP))
	var z1 := int(ceil(rect.end.y / CELL_STEP))
	for cz in range(z0, z1):
		for cx in range(x0, x1):
			var rng := RandomNumberGenerator.new()
			rng.seed = _cell_seed(seed_value, cx, cz)
			var cell_x := (float(cx) + 0.5) * CELL_STEP
			var cell_z := (float(cz) + 0.5) * CELL_STEP
			var w := float(weight_cb.call(cell_x, cell_z)) if weight_cb.is_valid() else 1.0
			if w <= 0.001:
				continue
			if rng.randf() > accept_probability() * w:
				continue
			var px := cell_x + rng.randf_range(-0.55, 0.55)
			var pz := cell_z + rng.randf_range(-0.55, 0.55)
			if not rect.has_point(Vector2(px, pz)):
				continue
			if blocked_cb.is_valid() and bool(blocked_cb.call(px, pz)):
				continue
			var slope := float(slope_cb.call(px, pz)) if slope_cb.is_valid() else 0.0
			if slope > ACCENT_MAX_SLOPE:
				continue
			var gy := float(ground_y.call(px, pz)) if ground_y.is_valid() else 0.0
			var tint := _tint(tint_cb, rng, px, pz, 0.92, 1.08)
			if slope <= BED_MAX_SLOPE:
				var bed_key := "mat_a" if rng.randf() < float(BED_WEIGHTS["mat_a"]) else "mat_b"
				out.append({
					"res": bed_key, "kind": "bed", "layer": "leaf",
					"x": px, "y": gy - BED_SINK, "z": pz,
					"yaw": rng.randf() * TAU, "scale": rng.randf_range(0.92, 1.08),
					"tint": tint,
				})
				# 毯垫边缘的枯枝束
				if rng.randf() < TWIG_CHANCE:
					out.append({
						"res": "twigs", "kind": "scatter", "layer": "leaf",
						"x": px + rng.randf_range(-1.10, 1.10),
						"y": gy - TWIG_SINK,
						"z": pz + rng.randf_range(-1.10, 1.10),
						"yaw": rng.randf() * TAU, "scale": rng.randf_range(0.85, 1.20),
						"tint": tint,
					})
				# 腐叶堆：只在部分毯垫内，避免每格都有
				if rng.randf() < ROT_CHANCE:
					out.append({
						"res": "rot", "kind": "rot", "layer": "leaf",
						"x": px + rng.randf_range(-0.85, 0.85),
						"y": gy - ROT_SINK,
						"z": pz + rng.randf_range(-0.85, 0.85),
						"yaw": rng.randf() * TAU, "scale": rng.randf_range(0.85, 1.15),
						"tint": tint,
					})
			else:
				# 陡坡不铺毯垫，只留少量枯枝/腐叶堆，避免林地边缘突然断空。
				if rng.randf() < TWIG_CHANCE * 0.4:
					out.append({
						"res": "twigs", "kind": "scatter", "layer": "leaf",
						"x": px, "y": gy - TWIG_SINK, "z": pz,
						"yaw": rng.randf() * TAU, "scale": rng.randf_range(0.75, 1.05),
						"tint": tint,
					})
				elif rng.randf() < ROT_CHANCE * 0.4:
					out.append({
						"res": "rot", "kind": "rot", "layer": "leaf",
						"x": px, "y": gy - ROT_SINK, "z": pz,
						"yaw": rng.randf() * TAU, "scale": rng.randf_range(0.75, 1.05),
						"tint": tint,
					})
	return out


static func _cell_seed(seed_value: int, cx: int, cz: int) -> int:
	return int(seed_value) * 7919 + cx * 104729 + cz * 1299709 + 0x4C454146


static func _cb(surface: Dictionary, key: String) -> Callable:
	var v = surface.get(key, null)
	if v is Callable:
		var c: Callable = v
		if c.is_valid():
			return c
	return Callable()


static func _mul(a: Color, b: Color) -> Color:
	return Color(a.r * b.r, a.g * b.g, a.b * b.b, 1.0)


static func _tint(cb: Callable, rng: RandomNumberGenerator, x: float, z: float,
		lo: float, hi: float) -> Color:
	if cb.is_valid():
		var c: Color = cb.call(x, z)
		return c
	var g := rng.randf_range(lo, hi)
	return Color(g, g, g, 1.0)
