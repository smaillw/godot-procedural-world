extends RefCounted
## 湿泥滩覆盖模块（lake/forest shore · mud）
##
## 目标覆盖率直接读 cover_rules.gd 的 mud 模块（lake / forest 0.02）。
## 湿泥滩不是完整 biome，而是水域边的一条窄带；本模块把「biome 目标」
## 换算成「岸带局部目标」：
##   local = clamp(target / mask_fraction, 0, 1)
## 默认 mask_fraction = 0.05（岸带约占 biome 5%），lake 0.02 → 局部 0.40。
## 岸带越窄，泥壳越连续；这样既不违背 cover_rules 的全局配额，
## 又能在水线附近读到连续的湿泥壳。
##
## 形态：
##   · shell_wet   3.4×2.4 m 湿泥壳：外干缘 → 半干层 → 湿心三层错位泥板，
##                 湿心顶面铺断开的细泥纹 + 水膜亮片 + 两组浅踩踏痕。
##   · shell_dry   3.6×2.6 m 干泥壳：两层干板 + 折线裂纹 + 翘边 + 干泥块。
##   · tread       0.95×0.70 m 踩踏痕：两组脚印 + 翻泥脊；按比例插在壳间。
##
## 几何/面数（单件，平直着色，单材质，全四边形）：
##   shell_wet 294 tri / shell_dry 192 tri / tread 78 tri。
##
## 颜色绑定（顶点色 COLOR_0，线性；温带生存色板 F）：
##   wet_core  (0.042,0.026,0.017)  湿心
##   damp      (0.089,0.056,0.032)  半干层
##   dry_rim   (0.150,0.100,0.060)  干缘
##   dark      (0.024,0.015,0.010)  裂缝/踩踏暗部
##   light     (0.209,0.136,0.080)  水膜/翘边高光
##   资产局部 +X = 干侧；实例 yaw 必须按岸法线对齐（surface.shore_yaw），
##   不能全随机，否则干湿色阶会逆着水线。实例 tint 只做雨天压冷/踩踏压暗。
##
## 落位：
##   · 3.6 m 方格铺壳，0.45 概率插一块踩踏痕；坡 > 18° 不铺壳，> 16° 不插踩踏。
##   · 壳压地 1.2 cm；踩踏痕 0.8 cm。岸带高度/坡度/阻挡由 world_gen 的
##     weight / slope / blocked 回调传入，本模块不直接读地形。

const RULES := preload("res://scripts/play/cover_rules.gd")

const BIOME := "lake"
const MODULE_KEY := "mud"

# ---- 铺装参数（米） ----
const CELL_STEP := 3.6
const BED_SIZE := 3.4
const BED_FILL := 0.66
const TREAD_CHANCE := 0.45
const BED_MAX_SLOPE := 18.0
const TREAD_MAX_SLOPE := 16.0
const BED_SINK := 0.012
const TREAD_SINK := 0.008
## 岸带面积 / biome 面积；只影响「局部目标」，不影响 cover_rules 的全局配额。
const MASK_FRACTION := 0.05

# ---- 独立资产 ----
const ASSETS := {
	"wet": {"path": "res://assets/quad/qt_cover_mud_shell_wet.glb", "tri": 294,
		"size": Vector2(3.40, 2.42), "kind": "bed"},
	"dry": {"path": "res://assets/quad/qt_cover_mud_shell_dry.glb", "tri": 192,
		"size": Vector2(3.58, 2.56), "kind": "bed"},
	"tread": {"path": "res://assets/quad/qt_cover_mud_tread.glb", "tri": 78,
		"size": Vector2(0.95, 0.70), "kind": "tread"},
}
const BED_WEIGHTS := {"wet": 0.67, "dry": 0.33}

# ---- 色板（线性；与 cover-procedural/build_cover_assets.py 同源） ----
const PALETTE := {
	"wet_core": Color(0.042, 0.026, 0.017),
	"damp": Color(0.089, 0.056, 0.032),
	"dry_rim": Color(0.150, 0.100, 0.060),
	"dark": Color(0.024, 0.015, 0.010),
	"light": Color(0.209, 0.136, 0.080),
	"tread": Color(0.105, 0.078, 0.052),
}
## 语义 → 色板键；生成器按这张表给面写 COLOR_0。
const COLOR_BIND := {
	"wet_core": "wet_core",
	"damp": "damp",
	"dry_rim": "dry_rim",
	"ripple_light": "light",
	"crack_dark": "dark",
	"tread_dark": "tread",
}

const LAYER_TINT := {
	"wet": Color(0.94, 0.98, 1.03),
	"dry": Color(1.04, 1.00, 0.95),
	"tread": Color(0.76, 0.79, 0.84),
}
## 雨天：整体压暗偏冷；只压一点点，资产本身已是色板 F 的湿泥。
const RAIN_TINT := Color(0.90, 0.94, 0.99)


## cover_rules.gd 给 mud 模块的目标覆盖率（lake / forest 0.02）。
static func target_coverage(biome: String = BIOME) -> float:
	return float(RULES.modules(biome).get(MODULE_KEY, 0.0))


## 岸带局部目标：biome 目标 ÷ 岸带面积占比。
static func local_coverage(mask_fraction_value: float = MASK_FRACTION,
		biome: String = BIOME) -> float:
	var t := target_coverage(biome)
	if t <= 0.0:
		return 0.0
	return minf(1.0, t / maxf(mask_fraction_value, 0.001))


## 由岸带面积 / biome 面积算 mask 占比，喂给 local_coverage。
static func mask_fraction(band_area_m2: float, biome_area_m2: float) -> float:
	if biome_area_m2 <= 0.0:
		return 1.0
	return clampf(band_area_m2 / biome_area_m2, 0.001, 1.0)


static func bed_area() -> float:
	return BED_SIZE * BED_SIZE * BED_FILL


static func tread_area() -> float:
	var s: Vector2 = ASSETS["tread"]["size"]
	return s.x * s.y * 0.45


## 壳的方格接受概率（用局部目标，而不是 biome 目标）。
static func accept_probability(mask_fraction_value: float = MASK_FRACTION,
		biome: String = BIOME) -> float:
	var cell_area := CELL_STEP * CELL_STEP
	return clampf(local_coverage(mask_fraction_value, biome) * cell_area / bed_area(),
		0.0, 1.0)


## 当前参数实际得到的覆盖率（壳 + 踩踏痕，用于 design_check 对表）。
static func coverage_estimate(mask_fraction_value: float = MASK_FRACTION,
		biome: String = BIOME) -> float:
	var cell_area := CELL_STEP * CELL_STEP
	var p := accept_probability(mask_fraction_value, biome)
	var shells := p * bed_area() / cell_area
	var treads := p * TREAD_CHANCE * tread_area() / cell_area
	return minf(1.0, shells + treads)


static func avg_bed_tri() -> float:
	return float(ASSETS["wet"]["tri"]) * float(BED_WEIGHTS["wet"]) \
		+ float(ASSETS["dry"]["tri"]) * float(BED_WEIGHTS["dry"])


## 每 100 m² 岸带的实例数与三角面估算。
static func budget_per_100m2(mask_fraction_value: float = MASK_FRACTION,
		biome: String = BIOME) -> Dictionary:
	var cells := 100.0 / (CELL_STEP * CELL_STEP)
	var p := accept_probability(mask_fraction_value, biome)
	var shells := cells * p
	var treads := shells * TREAD_CHANCE
	var tri_shells := shells * avg_bed_tri()
	var tri_treads := treads * float(ASSETS["tread"]["tri"])
	var tris := tri_shells + tri_treads
	return {
		"shells": shells, "treads": treads,
		"instances": shells + treads,
		"tris": tris,
		"tris_per_m2": tris / 100.0,
		"coverage": coverage_estimate(mask_fraction_value, biome),
		"local_target": local_coverage(mask_fraction_value, biome),
	}


static func estimate_for_area(area_m2: float,
		mask_fraction_value: float = MASK_FRACTION,
		biome: String = BIOME) -> Dictionary:
	var b := budget_per_100m2(mask_fraction_value, biome)
	var k := area_m2 / 100.0
	return {
		"area_m2": area_m2,
		"instances": float(b["instances"]) * k,
		"tris": float(b["tris"]) * k,
		"coverage": float(b["coverage"]),
		"local_target": float(b["local_target"]),
	}


static func design_check(mask_fraction_value: float = MASK_FRACTION,
		biome: String = BIOME) -> Dictionary:
	return {
		"biome": biome, "module": MODULE_KEY,
		"target_biome": target_coverage(biome),
		"mask_fraction": mask_fraction_value,
		"target_local": local_coverage(mask_fraction_value, biome),
		"actual": coverage_estimate(mask_fraction_value, biome),
		"accept": accept_probability(mask_fraction_value, biome),
		"bed_area_m2": bed_area(),
		"budget_100m2": budget_per_100m2(mask_fraction_value, biome),
	}


static func load_scene(key: String) -> PackedScene:
	var info: Dictionary = ASSETS.get(key, {})
	if info.is_empty():
		return null
	return load(String(info["path"])) as PackedScene


## 单层 tint：layer 本身色相 + 雨天 + 踩踏。
static func tint_for(layer_id: String, season_wet: float = 0.0,
		tread: float = 0.0) -> Color:
	var c: Color = LAYER_TINT.get(layer_id, Color(1, 1, 1))
	c = c.lerp(_mul(c, RAIN_TINT), clampf(season_wet, 0.0, 1.0))
	if layer_id == "tread":
		c = c.lerp(Color(0.86, 0.88, 0.92), clampf(tread, 0.0, 1.0) * 0.5)
	return Color(minf(c.r, 1.20), minf(c.g, 1.20), minf(c.b, 1.20))


## 独立预览/自带材质：打开顶点色、关 sRGB。
static func make_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = false
	m.roughness = 0.92
	m.metallic = 0.0
	m.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	m.cull_mode = BaseMaterial3D.CULL_BACK
	return m


## 单层粗糙度建议：湿层/踩踏更光，干层更糙。
static func roughness_for(layer_id: String, season_wet: float = 0.0) -> float:
	var rough := 0.92
	if layer_id == "wet":
		rough = 0.72
	elif layer_id == "tread":
		rough = 0.66
	return lerpf(rough, 0.58, clampf(season_wet, 0.0, 1.0))


## 生成铺装实例（不建节点；集成层自行走 MultiMesh）。
##
## surface 可选回调：
##   "ground_y" : Callable(x, z) -> float
##   "weight"   : Callable(x, z) -> float   # 0..1 岸带权重/羽化
##   "slope"    : Callable(x, z) -> float
##   "blocked"  : Callable(x, z) -> bool
##   "tint"     : Callable(x, z) -> Color
##   "shore_yaw": Callable(x, z) -> float   # +X = 干侧的 yaw；缺省 0（+X 向东）
##   "mask_fraction" : float                # 覆盖默认 0.05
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
	var shore_yaw_cb: Callable = _cb(surface, "shore_yaw")
	var mf := float(surface.get("mask_fraction", MASK_FRACTION))
	var season_wet := float(surface.get("season_wet", 0.0))
	# 岸带常常比 3.6 m 格还窄，不能再用「世界对齐方格」——格心会落在带外，
	# 实测 60×3 带只剩 4 个实例。这里改成按面积直接算槽位：
	#   slots = area × 局部目标 / 单壳有效面积
	# 再把 slots 铺进锚在 rect 上的抖动网格，窄带也能稳定到局部目标。
	var slots := int(round(rect.get_area() * local_coverage(mf) / bed_area()))
	if slots <= 0:
		return out
	var cols := maxi(1, int(round(sqrt(float(slots) * rect.size.x / maxf(rect.size.y, 0.001)))))
	var rows := maxi(1, int(ceil(float(slots) / float(cols))))
	var sx := rect.size.x / float(cols)
	var sz := rect.size.y / float(rows)
	var base_cx := int(floor(rect.position.x))
	var base_cz := int(floor(rect.position.y))
	var placed := 0
	for r in range(rows):
		for c in range(cols):
			if placed >= slots:
				break
			# 每个槽位只试一次：weight/blocked/坡度拒绝就少一块，
			# 不能把被拒的槽位挪到别处补满，否则 mask 边缘会被过度填充。
			placed += 1
			var rng := RandomNumberGenerator.new()
			rng.seed = _cell_seed(seed_value, base_cx + c, base_cz + r)
			var cell_x := rect.position.x + (float(c) + 0.5) * sx
			var cell_z := rect.position.y + (float(r) + 0.5) * sz
			var w := float(weight_cb.call(cell_x, cell_z)) if weight_cb.is_valid() else 1.0
			if w <= 0.001:
				continue
			if rng.randf() > w:
				continue
			var px := cell_x + rng.randf_range(-0.30, 0.30) * sx
			var pz := cell_z + rng.randf_range(-0.30, 0.30) * sz
			if not rect.has_point(Vector2(px, pz)):
				continue
			if blocked_cb.is_valid() and bool(blocked_cb.call(px, pz)):
				continue
			var slope := float(slope_cb.call(px, pz)) if slope_cb.is_valid() else 0.0
			if slope > BED_MAX_SLOPE:
				continue
			var gy := float(ground_y.call(px, pz)) if ground_y.is_valid() else 0.0
			var shore_yaw := float(shore_yaw_cb.call(px, pz)) if shore_yaw_cb.is_valid() else 0.0
			var is_wet := rng.randf() < float(BED_WEIGHTS["wet"])
			var shell_key := "wet" if is_wet else "dry"
			var shell_tint := _tint(tint_cb, rng, px, pz, 0.94, 1.06)
			if not tint_cb.is_valid():
				shell_tint = _layer_jitter(shell_key, shell_tint, season_wet)
			out.append({
				"res": shell_key, "kind": "bed", "layer": shell_key,
				"x": px, "y": gy - BED_SINK, "z": pz,
				"yaw": shore_yaw + rng.randf_range(-0.18, 0.18),
				"scale": rng.randf_range(0.88, 1.10),
				"tint": shell_tint,
			})
			# 踩踏痕：只插在较平的地方，朝向跟岸线/小径走。
			if slope <= TREAD_MAX_SLOPE and rng.randf() < TREAD_CHANCE:
				var tread_tint := _tint(tint_cb, rng, px, pz, 0.94, 1.06)
				if not tint_cb.is_valid():
					tread_tint = _layer_jitter("tread", tread_tint, season_wet)
				out.append({
					"res": "tread", "kind": "tread", "layer": "tread",
					"x": px + rng.randf_range(-0.75, 0.75),
					"y": gy - TREAD_SINK,
					"z": pz + rng.randf_range(-0.75, 0.75),
					"yaw": shore_yaw + rng.randf_range(-0.22, 0.22),
					"scale": rng.randf_range(0.85, 1.20),
					"tint": tread_tint,
				})
	return out


static func _cell_seed(seed_value: int, cx: int, cz: int) -> int:
	return int(seed_value) * 7919 + cx * 104729 + cz * 1299709 + 0x4D5544


static func _cb(surface: Dictionary, key: String) -> Callable:
	var v = surface.get(key, null)
	if v is Callable:
		var c: Callable = v
		if c.is_valid():
			return c
	return Callable()


static func _mul(a: Color, b: Color) -> Color:
	return Color(a.r * b.r, a.g * b.g, a.b * b.b, 1.0)


static func _layer_jitter(layer_id: String, gray: Color,
		season_wet: float = 0.0) -> Color:
	var base := tint_for(layer_id, season_wet)
	return Color(base.r * gray.r, base.g * gray.g, base.b * gray.b, 1.0)


static func _tint(cb: Callable, rng: RandomNumberGenerator, x: float, z: float,
		lo: float, hi: float) -> Color:
	if cb.is_valid():
		var c: Color = cb.call(x, z)
		return c
	var g := rng.randf_range(lo, hi)
	return Color(g, g, g, 1.0)
