extends RefCounted
## 高原砾石覆盖模块（highland · gravel）
##
## 目标覆盖率不在本文件写死：直接读 cover_rules.gd 的 highland.gravel（当前 0.30）。
## 改那张表，这里的铺装密度会跟着变；本模块只负责「怎么把 0.30 铺出来」。
##
## 形态：
##   · bed_a / bed_b   2.36×2.36 m 压实砾石床：11×11 / 12×12 抖动格点细砾面
##                     （约 60 / 77 个有效格胞，每格胞一个颜色、±1 cm 高差）
##                     + 8 颗 10~24 cm 混级石 + 10~12 颗边缘石，
##                     顶面只露 3~7 cm，读作被反复踩实的路面（大小混级、密集压地）。
##   · scatter         1.24×1.24 m 小簇，补在床边缘，打散 2.36 m 的网格重复感。
##   · boulder         0.68×0.62 m 大石块，只在部分床内出现（“夹少量大石块”）。
##
## 几何/面数（单件，平直着色，单材质）：
##   bed_a 422 tri / bed_b 475 tri / scatter 159 tri / boulder 57 tri。
##
## 颜色绑定（顶点色 COLOR_0，线性）：
##   bed 底盘        GRAVEL_CRECIVE (0.058, 0.050, 0.042)  砾石缝暗底
##   小砾石          MID 0.205/0.196/0.180、LT 0.292/0.278/0.252、
##                   DK 0.128/0.122/0.112、WARM 0.238/0.205/0.162
##   顶面 ×1.08，侧面 0.78~1.08 渐变，底环 ×0.70
##   入 world 后沿用岩石的解析噪声材质（_make_rock_noise_material）即可；
##   若走独立材质，用 make_material() 打开顶点色，不要开 sRGB。
##
## 落位：
##   · 2.6 m 方格逐格接受，接受概率由目标覆盖率反解（见 accept_probability）。
##   · 床压地 1 cm；坡 > 18° 不铺床，> 24° 不放大石（刚体平面会在坡上翘边）。

const RULES := preload("res://scripts/play/cover_rules.gd")

const BIOME := "highland"
const MODULE_KEY := "gravel"

# ---- 铺装参数（米） ----
const CELL_STEP := 2.6
const BED_SIZE := 2.36
## 床的有效覆盖占其包围盒的比例（圆形/不规则边缘 + 缝隙）。
const BED_FILL := 0.72
const SCATTER_CHANCE := 0.55
## 每块被接受的床里出现大石的概率（约占床数 30%）。
const BOULDER_CHANCE := 0.30
const BED_MAX_SLOPE := 18.0
const SCATTER_MAX_SLOPE := 24.0
const BOULDER_MAX_SLOPE := 24.0
const BED_SINK := 0.010
const SCATTER_SINK := 0.006
const BOULDER_SINK := 0.030

# ---- 独立资产 ----
const ASSETS := {
	"bed_a": {"path": "res://assets/quad/qt_cover_gravel_bed_a.glb", "tri": 422,
		"size": Vector2(2.36, 2.36), "kind": "bed"},
	"bed_b": {"path": "res://assets/quad/qt_cover_gravel_bed_b.glb", "tri": 475,
		"size": Vector2(2.36, 2.36), "kind": "bed"},
	"scatter": {"path": "res://assets/quad/qt_cover_gravel_scatter.glb", "tri": 159,
		"size": Vector2(1.24, 1.24), "kind": "scatter"},
	"boulder": {"path": "res://assets/quad/qt_cover_gravel_boulder.glb", "tri": 57,
		"size": Vector2(0.68, 0.62), "kind": "boulder"},
}
const BED_WEIGHTS := {"bed_a": 0.55, "bed_b": 0.45}

# ---- 色板（线性；与生成器 make_cover_gravel.py 同源） ----
const PALETTE := {
	"crevice": Color(0.058, 0.050, 0.042),
	"mid": Color(0.205, 0.196, 0.180),
	"light": Color(0.292, 0.278, 0.252),
	"dark": Color(0.128, 0.122, 0.112),
	"warm": Color(0.238, 0.205, 0.162),
}
## 语义 → 色板键；生成器按这张表给面写 COLOR_0，集成层不需要再猜颜色。
const COLOR_BIND := {
	"bed_base": "crevice",
	"pebble_small": "mid",
	"pebble_light": "light",
	"pebble_dark": "dark",
	"pebble_warm": "warm",
	"boulder_body": "warm",
	"boulder_top": "light",
}


## cover_rules.gd 给本模块的目标覆盖率。
static func target_coverage(biome: String = BIOME) -> float:
	return float(RULES.modules(biome).get(MODULE_KEY, 0.0))


## 单块床的有效覆盖面积（m²）：包围盒面积 × 填充率。
static func bed_area() -> float:
	return BED_SIZE * BED_SIZE * BED_FILL


## 由目标覆盖率反解方格接受概率。
static func accept_probability(biome: String = BIOME) -> float:
	var cell_area := CELL_STEP * CELL_STEP
	return clampf(target_coverage(biome) * cell_area / bed_area(), 0.0, 1.0)


## 由「带内覆盖率」反解接受概率：成带落位（坡脚/洼地）时用，
## 带外 weight=0，整体覆盖率仍是 cover_rules 里的目标值。
static func accept_for_coverage(cover: float) -> float:
	return clampf(cover * CELL_STEP * CELL_STEP / bed_area(), 0.0, 1.0)


## 当前参数实际得到的覆盖率（用于 design_check 对表）。
static func coverage_estimate() -> float:
	return accept_probability() * bed_area() / (CELL_STEP * CELL_STEP)


static func avg_bed_tri() -> float:
	return float(ASSETS["bed_a"]["tri"]) * float(BED_WEIGHTS["bed_a"]) \
		+ float(ASSETS["bed_b"]["tri"]) * float(BED_WEIGHTS["bed_b"])


## 每 100 m² 的实例数与三角面估算（按当前覆盖率与概率）。
static func budget_per_100m2() -> Dictionary:
	var cells := 100.0 / (CELL_STEP * CELL_STEP)
	var beds := cells * accept_probability()
	var scatter := beds * SCATTER_CHANCE
	var boulders := beds * BOULDER_CHANCE
	var tris := beds * avg_bed_tri() \
		+ scatter * float(ASSETS["scatter"]["tri"]) \
		+ boulders * float(ASSETS["boulder"]["tri"])
	return {
		"beds": beds, "scatter": scatter, "boulders": boulders,
		"instances": beds + scatter + boulders,
		"tris": tris,
		"tris_per_m2": tris / 100.0,
	}


static func design_check() -> Dictionary:
	return {
		"biome": BIOME, "module": MODULE_KEY,
		"target": target_coverage(), "actual": coverage_estimate(),
		"accept": accept_probability(), "bed_area_m2": bed_area(),
		"budget_100m2": budget_per_100m2(),
	}


static func load_scene(key: String) -> PackedScene:
	var info: Dictionary = ASSETS.get(key, {})
	if info.is_empty():
		return null
	return load(String(info["path"])) as PackedScene


## 独立预览/自带材质：打开顶点色、关 sRGB、全粗糙。
## 集成到 world_gen 时也可以改走 rocks/ 的解析噪声材质，颜色不会丢。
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
##   "weight"   : Callable(x, z) -> float   # 0..1 高原权重/羽化
##   "slope"    : Callable(x, z) -> float   # 度
##   "blocked"  : Callable(x, z) -> bool
##   "tint"     : Callable(x, z) -> Color   # 逐实例乘子
##
## biome         目标覆盖率取 cover_rules 的哪一条（默认 highland）
## accept_override  >=0 时直接用它当方格接受概率（成带落位用；见 accept_for_coverage）
##
## 返回：[{res, kind, x, y, z, yaw, scale, tint}, ...]
static func layout(rect: Rect2, seed_value: int, surface: Dictionary = {},
		biome: String = BIOME, accept_override: float = -1.0) -> Array:
	var out: Array = []
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return out
	var acc := accept_override if accept_override >= 0.0 else accept_probability(biome)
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
			if rng.randf() > acc * w:
				continue
			var px := cell_x + rng.randf_range(-0.62, 0.62)
			var pz := cell_z + rng.randf_range(-0.62, 0.62)
			if not rect.has_point(Vector2(px, pz)):
				continue
			if blocked_cb.is_valid() and bool(blocked_cb.call(px, pz)):
				continue
			var slope := float(slope_cb.call(px, pz)) if slope_cb.is_valid() else 0.0
			var gy := float(ground_y.call(px, pz)) if ground_y.is_valid() else 0.0
			var tint := _tint(tint_cb, rng, px, pz, 0.94, 1.06)
			if slope <= BED_MAX_SLOPE:
				var bed_key := "bed_a" if rng.randf() < float(BED_WEIGHTS["bed_a"]) else "bed_b"
				out.append({
					"res": bed_key, "kind": "bed",
					"x": px, "y": gy - BED_SINK, "z": pz,
					"yaw": rng.randf() * TAU, "scale": rng.randf_range(0.94, 1.08),
					"tint": tint,
				})
				# 床边缘的小簇
				if rng.randf() < SCATTER_CHANCE:
					out.append({
						"res": "scatter", "kind": "scatter",
						"x": px + rng.randf_range(-0.85, 0.85),
						"y": gy - SCATTER_SINK,
						"z": pz + rng.randf_range(-0.85, 0.85),
						"yaw": rng.randf() * TAU, "scale": rng.randf_range(0.72, 1.10),
						"tint": tint,
					})
				# 夹少量大石块：只压在床内，避免石头孤零零落在草上
				if slope <= BOULDER_MAX_SLOPE and rng.randf() < BOULDER_CHANCE:
					out.append({
						"res": "boulder", "kind": "boulder",
						"x": px + rng.randf_range(-0.70, 0.70),
						"y": gy - BOULDER_SINK,
						"z": pz + rng.randf_range(-0.70, 0.70),
						"yaw": rng.randf() * TAU, "scale": rng.randf_range(0.82, 1.22),
						"tint": tint,
					})
			elif slope <= SCATTER_MAX_SLOPE and rng.randf() < SCATTER_CHANCE * 0.5:
				# 陡坡不铺床，只留少量石簇，避免整片高原在坡上突然变空。
				out.append({
					"res": "scatter", "kind": "scatter",
					"x": px, "y": gy - SCATTER_SINK, "z": pz,
					"yaw": rng.randf() * TAU, "scale": rng.randf_range(0.72, 1.05),
					"tint": tint,
				})
	return out


static func _cell_seed(seed_value: int, cx: int, cz: int) -> int:
	return int(seed_value) * 7919 + cx * 104729 + cz * 1299709 + 0x47524156


static func _cb(surface: Dictionary, key: String) -> Callable:
	var v = surface.get(key, null)
	if v is Callable:
		var c: Callable = v
		if c.is_valid():
			return c
	return Callable()


static func _tint(cb: Callable, rng: RandomNumberGenerator, x: float, z: float,
		lo: float, hi: float) -> Color:
	if cb.is_valid():
		var c: Color = cb.call(x, z)
		return c
	var g := rng.randf_range(lo, hi)
	return Color(g, g, g, 1.0)
