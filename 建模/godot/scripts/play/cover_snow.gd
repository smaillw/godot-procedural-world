extends RefCounted
## 雪原地表覆盖模块（2026-12-02）
##
## 目标覆盖率不在这里另立一套：雪 0.80 / 碎石 0.05 直接读
## `scripts/play/cover_rules.gd` 的 snow 行。本文件只负责「怎么把 0.80 铺出来」：
##   1. 雪场：高度/坡度/凹度/风蚀/20~40 m 雪片噪声 → 0..1 保留度场；
##   2. 三种资产：雪壳砖（连续面）/ 雪堆边缘（过渡）/ 薄雪碎石（露出）；
##   3. 实例布局：风对齐格、边界检测、颜色绑定、面数与实例数估算。
##
## 与同级 cover_gravel / cover_scree / cover_mud 同一套 API：
##   target_coverage() / budget_per_100m2() / design_check()
##   load_scene(key) / make_material()
##   layout(rect, seed_value, surface) -> Array[Dictionary]
##
## layout 的 surface 回调（全部可选，缺省值在括号里）：
##   "ground_y"  (x,z) -> float           地面高度（0）
##   "height"    (x,z) -> float           雪场判据用高度（ground_y 同值）
##   "slope"     (x,z) -> float           坡度（度，0）
##   "concavity" (x,z) -> float           凹度 [-1,1]（0）
##   "patch"     (x,z) -> float           20~40 m 雪片噪声 0..1（0.5）
##   "wind"      (x,z) -> float           风蚀噪声 0..1（0.5）
##   "palette_k" (x,z) -> int             地面 f4 雪族 k（2）
##   "weight"    (x,z) -> float           生境/雪线羽化 0..1（1）
##   "blocked"   (x,z) -> bool            阻挡（false）
##   "tint"      (x,z) -> Color           实例 tint 乘子（白）
##   "field"     (x,z) -> float           直接给雪场值，跳过上面 5 项（无）
##
## 返回项与其它覆盖模块一致：
##   {res, kind, layer, x, y, z, yaw, scale, tint}
##   res = "crust" / "drift" / "gravel"；layer = "snow" / "gravel"。
##
## 资产（独立 GLB，未动 world_gen）：
##   qt_snow_crust   224 tri / 4.0×4.0 m，10×10 底板 + 2 道长风蚀脊
##   qt_snow_drift    62 tri / 2.8×2.0 m，迎风缓坡 + 下风檐口
##   qt_snow_gravel   90 tri / 2.0×1.4 m，薄雪膜 + 4 石 + 2 碎屑 + 2 雪帽

const RULES := preload("res://scripts/play/cover_rules.gd")

const BIOME := "snow"
const MODULE_SNOW := "snow"
const MODULE_GRAVEL := "gravel"

# ---- 独立资产 ----
const ASSETS := {
	"crust": {"path": "res://assets/quad/qt_snow_crust.glb", "tri": 224,
		"size": Vector2(4.00, 4.00), "kind": "bed"},
	"drift": {"path": "res://assets/quad/qt_snow_drift.glb", "tri": 62,
		"size": Vector2(2.80, 2.00), "kind": "edge"},
	"gravel": {"path": "res://assets/quad/qt_snow_gravel.glb", "tri": 90,
		"size": Vector2(1.99, 1.35), "kind": "expose"},
}

# ---- 色板（线性；生成器 build_cover_snow.py 同源） ----
# 雪族 f4：H 210°, S 0.03, V 0.850 + 0.024·k。GLB 顶点色以 k=2 为基色，
# 逐面明度 0.70~1.10；实例 tint 只做 k 差与 tone，不再重上第二层雪色。
const PALETTE := {
	"snow_k0": Color(0.6462, 0.6689, 0.6921),
	"snow_k1": Color(0.6880, 0.7122, 0.7369),
	"snow_k2": Color(0.7314, 0.7571, 0.7835),
	"snow_k3": Color(0.7763, 0.8037, 0.8317),
	"snow_k4": Color(0.8227, 0.8518, 0.8815),
	"gravel_k6": Color(0.1503, 0.1185, 0.0676),
}
## 语义 → 色板键；生成器按这张表给面写 COLOR_0。
const COLOR_BIND := {
	"crust": "snow_k2",
	"wind_ridge": "snow_k3",
	"drift_body": "snow_k2",
	"drift_lip": "snow_k4",
	"gravel_film": "snow_k2",
	"gravel_stone": "gravel_k6",
}

# ---- 雪场判据 ----
# 雪线 86 m 与 world_gen._biome_classify_hs 同口径；两侧留 8 m 混入带。
const SNOWLINE_M := 86.0
const SNOWLINE_BLEND_M := 8.0
const SLOPE_SHED_LO := 30.0
const SLOPE_SHED_HI := 55.0
# 探针 tools_scratch/probe_cover_snow.gd：240×240 m 样区 field 的 p20 = 0.294；
# COVERED+EDGE 判定线是 T - EDGE_BAND，所以 T = 0.304，实测覆盖 0.799。
const COVER_THRESHOLD := 0.304
const EDGE_BAND := 0.010
const GRAVEL_BAND := 0.14

# ---- 几何 / 密度 ----
# 4.0 m 砖按 2.2 m 风对齐格铺：搭接 1.8 m。格角到最近砖心 1.556 m <
# 内圈 1.6 m（2.0 - 最外一格 0.4）⇒ 格角必被邻砖内圈盖住，无方格孔。
const CRUST_TILE_M := 4.0
const CRUST_STEP_M := 2.2
const CRUST_SINK_M := 0.012
const CRUST_SCALE := Vector2(0.96, 1.04)
const CRUST_TONE := Vector2(0.975, 1.025)

# 雪唇：只在「盖/露相邻」的边界格放；每格 2 支（≈1.1 m 间距），
# 0.55~1.05 缩放互压，把 2.2 m 砖格台阶盖成连续雪唇。
const DRIFT_STEP_M := 0.9
const DRIFT_PER_EDGE_CELL := 2
const DRIFT_SINK_M := 0.018
const DRIFT_SCALE := Vector2(0.55, 1.05)
const DRIFT_TONE := Vector2(0.985, 1.015)
const DRIFT_LIP_PUSH_M := 0.35

# 碎石：3.0 m 格、单件足迹约 2.8 m²；只在碎石窗里以 20% 格门落。
const GRAVEL_STEP_M := 3.0
const GRAVEL_PATCH_M2 := 2.0 * 1.4
const GRAVEL_GATE := 0.20
const GRAVEL_SINK_M := 0.0
const GRAVEL_SCALE := Vector2(0.85, 1.15)
const GRAVEL_TONE := Vector2(0.94, 1.04)

# 主风向：与草风 wind_dir=(0.94,0.34) 同一象限（约 20°）。
const WIND_YAW_RAD := 0.35

# ---- 颜色公式兜底（与 world_gen FLAT_HS/FLAT_O 同值） ----
const SNOW_HUE := 210.0
const SNOW_SAT := 0.03
const SNOW_V0 := 0.850
const SNOW_V_STEP := 0.024
const SNOW_K_MAX := 4
const GRAVEL_HUE := 40.0
const GRAVEL_SAT := 0.32
const GRAVEL_V0 := 0.352
const GRAVEL_K_LO := 3
const GRAVEL_K_HI := 9


# ================================================================ 覆盖率
static func target_coverage(biome: String = BIOME) -> float:
	return float(RULES.modules(biome).get(MODULE_SNOW, 0.0))


## 雪模块里的「薄雪碎石露出」固定读 snow 行（0.05）。
## highland 的 gravel 0.30 属于 cover_gravel.gd，不能混用。
static func gravel_coverage() -> float:
	return float(RULES.modules(BIOME).get(MODULE_GRAVEL, 0.0))


## 与 cover_rules.texture_min 对齐：雪场只占 0.80，剩 0.15 留给地面。
static func exposed_share() -> float:
	return clampf(1.0 - target_coverage() - gravel_coverage(), 0.0, 1.0)


# ================================================================ 雪场
## 0..1 的雪保留度。参数全部由调用方采样后传入，不依赖 world_gen。
static func field(h: float, slope_deg: float, concavity: float,
		patch_n: float, wind_n: float) -> float:
	var alt := smoothstep(SNOWLINE_M - SNOWLINE_BLEND_M * 0.5,
			SNOWLINE_M + SNOWLINE_BLEND_M * 0.5, h)
	var shed := 1.0 - smoothstep(SLOPE_SHED_LO, SLOPE_SHED_HI, slope_deg)
	var cavity := clampf(0.62 + concavity * 0.38, 0.0, 1.0)
	var patch := smoothstep(0.18, 0.82, patch_n)
	var shelter := lerpf(0.80, 1.0, 1.0 - smoothstep(0.25, 0.65, wind_n))
	return clampf(alt * shed * lerpf(0.52, 1.0, patch) * cavity * shelter, 0.0, 1.0)


enum { BARE = 0, EDGE = 1, COVERED = 2 }


static func classify(field_v: float) -> int:
	if field_v >= COVER_THRESHOLD + EDGE_BAND:
		return COVERED
	if field_v >= COVER_THRESHOLD - EDGE_BAND:
		return EDGE
	return BARE


static func in_gravel_window(field_v: float) -> bool:
	return absf(field_v - COVER_THRESHOLD) <= GRAVEL_BAND


# ================================================================ 颜色绑定
## 雪族色板（f4）：H 210° / S 0.03 / V 0.850 + 0.024·k，k=0..4。
static func palette_snow(k: int) -> Color:
	var kk := clampi(k, 0, SNOW_K_MAX)
	var v := clampf(SNOW_V0 + SNOW_V_STEP * float(kk), 0.02, 0.98)
	return Color.from_hsv(SNOW_HUE / 360.0, SNOW_SAT, v).srgb_to_linear()


## 裸土/碎石族色板（f2）：H 40° / S 0.32 / V 0.352 + 0.024·k，k=3..9。
static func palette_ground_f2(k: int) -> Color:
	var kk := clampi(k, GRAVEL_K_LO, GRAVEL_K_HI)
	var v := clampf(GRAVEL_V0 + SNOW_V_STEP * float(kk - GRAVEL_K_LO), 0.02, 0.98)
	return Color.from_hsv(GRAVEL_HUE / 360.0, GRAVEL_SAT, v).srgb_to_linear()


## 雪面实例 tint：以 GLB 的 k=2 基色为 1.0，只补 k 差与 tone。
static func snow_tint(k: int, tone: float) -> Color:
	var base := palette_snow(2)
	var target := palette_snow(k)
	# tint 是乘子，允许 >1（f4 k=4 需要 ~1.15 才能从 k≈2 基色拉到 0.88）。
	return Color(clampf(target.r / base.r * tone, 0.0, 1.35),
			clampf(target.g / base.g * tone, 0.0, 1.35),
			clampf(target.b / base.b * tone, 0.0, 1.35))


## 碎石 tint：以 GLB 的 f2 k=6 基色为 1.0。
static func gravel_tint(k: int, tone: float) -> Color:
	var base := palette_ground_f2(6)
	var target := palette_ground_f2(k)
	return Color(clampf(target.r / base.r * tone, 0.0, 1.4),
			clampf(target.g / base.g * tone, 0.0, 1.4),
			clampf(target.b / base.b * tone, 0.0, 1.4))


## 独立预览/兜底用的绝对色；集成层用 layout 返回的 tint 即可。
static func color_for(kind: String, k: int, tone: float) -> Color:
	var c: Color
	match kind:
		"drift":
			c = palette_snow(k).lerp(Color(0.82, 0.90, 1.0), 0.14)
		"gravel":
			c = palette_ground_f2(k).lerp(Color(0.34, 0.33, 0.31), 0.35)
		_:
			c = palette_snow(k).lerp(Color(0.78, 0.86, 1.0), 0.08)
	return _mul(c, tone)


# ================================================================ 布局
## 在 rect 内生成实例（不建节点；集成层按 res 批量塞 MultiMesh）。
## surface 键见文件头；返回项与 cover_gravel/cover_scree 一致。
static func layout(rect: Rect2, seed_value: int, surface: Dictionary = {}) -> Array:
	var out: Array = []
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return out

	var ground_cb := _cb(surface, "ground_y")
	var weight_cb := _cb(surface, "weight")
	var blocked_cb := _cb(surface, "blocked")
	var tint_cb := _cb(surface, "tint")
	var pal_cb := _cb(surface, "palette_k")
	var field_cb := _cb(surface, "field")
	var h_cb := _cb(surface, "height")
	var sl_cb := _cb(surface, "slope")
	var cc_cb := _cb(surface, "concavity")
	var pa_cb := _cb(surface, "patch")
	var wi_cb := _cb(surface, "wind")

	var f_at := func(x: float, z: float) -> float:
		if field_cb.is_valid():
			return float(field_cb.call(x, z))
		return field(_cb_f(h_cb, x, z, 0.0), _cb_f(sl_cb, x, z, 0.0),
				_cb_f(cc_cb, x, z, 0.0), _cb_f(pa_cb, x, z, 0.5),
				_cb_f(wi_cb, x, z, 0.5))

	var c := cos(WIND_YAW_RAD)
	var s := sin(WIND_YAW_RAD)

	# ---- 1) 雪壳砖：风对齐格 ----
	var corners := [
		Vector2(rect.position.x, rect.position.y),
		Vector2(rect.end.x, rect.position.y),
		Vector2(rect.end.x, rect.end.y),
		Vector2(rect.position.x, rect.end.y),
	]
	var u_min := INF
	var u_max := -INF
	var v_min := INF
	var v_max := -INF
	for p: Vector2 in corners:
		var u := p.x * c + p.y * s
		var v := -p.x * s + p.y * c
		u_min = minf(u_min, u)
		u_max = maxf(u_max, u)
		v_min = minf(v_min, v)
		v_max = maxf(v_max, v)
	var u0 := floorf(u_min / CRUST_STEP_M) * CRUST_STEP_M
	var v0 := floorf(v_min / CRUST_STEP_M) * CRUST_STEP_M
	var nu := int(ceil((u_max - u_min) / CRUST_STEP_M)) + 2
	var nv := int(ceil((v_max - v_min) / CRUST_STEP_M)) + 2

	# 记住每格分类/采样，第二遍做「盖/露相邻」边界检测，不重复采样。
	var cls_grid: Array = []
	var cell_grid: Array = []
	for iv in range(nv):
		var row := PackedInt32Array()
		row.resize(nu)
		row.fill(-1)
		cls_grid.append(row)
		var crow: Array = []
		crow.resize(nu)
		crow.fill({})
		cell_grid.append(crow)

	for iv in range(nv):
		for iu in range(nu):
			var u := u0 + float(iu) * CRUST_STEP_M
			var v := v0 + float(iv) * CRUST_STEP_M
			var x := u * c - v * s
			var z := u * s + v * c
			if not rect.has_point(Vector2(x, z)):
				continue
			var w := _cb_f(weight_cb, x, z, 1.0)
			if w < 0.999 and hash01(x, z, seed_value, 41) > w:
				cls_grid[iv][iu] = BARE
				continue
			var fv: float = f_at.call(x, z)
			var cls := classify(fv)
			cls_grid[iv][iu] = cls
			var gy := _cb_f(ground_cb, x, z, 0.0)
			var k := int(pal_cb.call(x, z)) if pal_cb.is_valid() else 2
			var base := _cb_color(tint_cb, x, z)
			var cell := {"cls": cls, "x": x, "z": z, "y": gy, "k": k, "base": base}
			cell_grid[iv][iu] = cell
			if cls == BARE:
				continue
			if blocked_cb.is_valid() and bool(blocked_cb.call(x, z)):
				continue
			var area_scale := 1.0 if cls == COVERED else 0.94
			var tone := rand_range_hash(x, z, seed_value, 3, CRUST_TONE.x, CRUST_TONE.y)
			var scl := rand_range_hash(x, z, seed_value, 5, CRUST_SCALE.x, CRUST_SCALE.y) \
					* area_scale
			var yaw := WIND_YAW_RAD + rand_range_hash(x, z, seed_value, 7, -0.045, 0.045)
			out.append({
				"res": "crust", "kind": "bed", "layer": "snow",
				"x": x, "y": gy - CRUST_SINK_M, "z": z,
				"yaw": yaw, "scale": scl,
				"tint": _mulc(base, snow_tint(k, tone)),
			})

	# ---- 2) 雪堆边缘：只在实际「盖/露相邻」的边界格放 ----
	# 判据是邻居分类，不是场值带：雪片再碎，雪唇也只落在雪与露地的交界上。
	var nb := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	for iv in range(nv):
		for iu in range(nu):
			var cls := int(cls_grid[iv][iu])
			if cls < 0 or cls == BARE:
				continue
			var is_edge := false
			for d: Vector2i in nb:
				var jv := iv + d.y
				var ju := iu + d.x
				if jv >= 0 and jv < nv and ju >= 0 and ju < nu \
						and int(cls_grid[jv][ju]) == BARE:
					is_edge = true
					break
			if not is_edge:
				continue
			var cell: Dictionary = cell_grid[iv][iu]
			var x: float = cell["x"]
			var z: float = cell["z"]
			var grad := _grad(f_at, x, z)
			var gl := grad.length()
			if gl < 1e-6:
				continue
			# 局部 +Z 指向下风/裸露侧（场下降方向），局部 +X 沿等高线。
			var nx := grad.x / gl
			var nz := grad.y / gl
			var yaw := atan2(-nx, -nz)
			var tx := -nz
			var tz := nx
			var k: int = cell["k"]
			var base: Color = cell["base"]
			for kk in range(DRIFT_PER_EDGE_CELL):
				var off := (float(kk) - float(DRIFT_PER_EDGE_CELL - 1) * 0.5) \
						* (CRUST_STEP_M / float(DRIFT_PER_EDGE_CELL))
				var dx := x + tx * off - nx * DRIFT_LIP_PUSH_M
				var dz := z + tz * off - nz * DRIFT_LIP_PUSH_M
				if not rect.has_point(Vector2(dx, dz)):
					continue
				if blocked_cb.is_valid() and bool(blocked_cb.call(dx, dz)):
					continue
				var tone := rand_range_hash(dx, dz, seed_value, 11,
						DRIFT_TONE.x, DRIFT_TONE.y)
				var scl := rand_range_hash(dx, dz, seed_value, 13,
						DRIFT_SCALE.x, DRIFT_SCALE.y)
				out.append({
					"res": "drift", "kind": "edge", "layer": "snow",
					"x": dx, "y": float(cell["y"]) - DRIFT_SINK_M, "z": dz,
					"yaw": yaw + rand_range_hash(dx, dz, seed_value, 17, -0.05, 0.05),
					"scale": scl,
					"tint": _mulc(base, snow_tint(k, tone * 1.01)),
				})

	# ---- 3) 薄雪碎石：只在雪缘/雪薄窗里，按 3 m 格概率落 ----
	var gx0 := floorf(rect.position.x / GRAVEL_STEP_M) * GRAVEL_STEP_M
	var gz0 := floorf(rect.position.y / GRAVEL_STEP_M) * GRAVEL_STEP_M
	var gnx := int(ceil(rect.size.x / GRAVEL_STEP_M)) + 2
	var gnz := int(ceil(rect.size.y / GRAVEL_STEP_M)) + 2
	for iz in range(gnz):
		for ix in range(gnx):
			var x := gx0 + float(ix) * GRAVEL_STEP_M
			var z := gz0 + float(iz) * GRAVEL_STEP_M
			if not rect.has_point(Vector2(x, z)):
				continue
			if hash01(x * 1.7, z * 1.7, seed_value, 23) > GRAVEL_GATE:
				continue
			var fv: float = f_at.call(x, z)
			if not in_gravel_window(fv):
				continue
			if blocked_cb.is_valid() and bool(blocked_cb.call(x, z)):
				continue
			var gy := _cb_f(ground_cb, x, z, 0.0)
			var k := int(pal_cb.call(x, z)) if pal_cb.is_valid() else 6
			var base := _cb_color(tint_cb, x, z)
			var tone := rand_range_hash(x, z, seed_value, 29, GRAVEL_TONE.x, GRAVEL_TONE.y)
			var scl := rand_range_hash(x, z, seed_value, 31, GRAVEL_SCALE.x, GRAVEL_SCALE.y)
			out.append({
				"res": "gravel", "kind": "expose", "layer": "gravel",
				"x": x, "y": gy - GRAVEL_SINK_M, "z": z,
				"yaw": rand_range_hash(x, z, seed_value, 37, 0.0, TAU),
				"scale": scl,
				"tint": _mulc(base, gravel_tint(k, tone)),
			})

	return out


# ================================================================ 预算
## 每 100 m² 的实例数与三角面估算（与 cover_gravel/scree 同口径）。
static func budget_per_100m2(biome: String = BIOME) -> Dictionary:
	var crust := 100.0 / (CRUST_STEP_M * CRUST_STEP_M) * target_coverage(biome) * 1.06
	var drift := 100.0 * 0.0622
	var gravel := 100.0 * gravel_coverage() / GRAVEL_PATCH_M2
	var tris := crust * float(ASSETS["crust"]["tri"]) \
			+ drift * float(ASSETS["drift"]["tri"]) \
			+ gravel * float(ASSETS["gravel"]["tri"])
	return {
		"crust": crust, "drift": drift, "gravel": gravel,
		"instances": crust + drift + gravel,
		"tris": tris,
		"tris_per_m2": tris / 100.0,
	}


## 单个 60×60 m 全雪区块的估算（实测由 layout 给出）。
static func estimate_chunk(chunk_m: float = 60.0, biome: String = BIOME) -> Dictionary:
	var area := chunk_m * chunk_m
	var per100 := budget_per_100m2(biome)
	var f := area / 100.0
	return {
		"area_m2": area,
		"counts": {
			"crust": int(round(float(per100["crust"]) * f)),
			"drift": int(round(float(per100["drift"]) * f)),
			"gravel": int(round(float(per100["gravel"]) * f)),
		},
		"instances": int(round(float(per100["instances"]) * f)),
		"tris": int(round(float(per100["tris"]) * f)),
	}


static func design_check() -> Dictionary:
	return {
		"biome": BIOME,
		"modules": [MODULE_SNOW, MODULE_GRAVEL],
		"target_snow": target_coverage(),
		"target_gravel": gravel_coverage(),
		"exposed": exposed_share(),
		"calibrated_cover": 0.799,   # 240×240 m 样区实测（探针）
		"budget_100m2": budget_per_100m2(),
	}


# ================================================================ 资产
static func load_scene(key: String) -> PackedScene:
	var info: Dictionary = ASSETS.get(key, {})
	if info.is_empty():
		return null
	return load(String(info["path"])) as PackedScene


static func make_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = false
	m.roughness = 0.94
	m.metallic = 0.0
	m.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	m.cull_mode = BaseMaterial3D.CULL_BACK
	return m


# ================================================================ 工具
static func _mul(c: Color, k: float) -> Color:
	return Color(clampf(c.r * k, 0.0, 1.0), clampf(c.g * k, 0.0, 1.0),
			clampf(c.b * k, 0.0, 1.0))


static func _mulc(a: Color, b: Color) -> Color:
	return Color(clampf(a.r * b.r, 0.0, 1.5), clampf(a.g * b.g, 0.0, 1.5),
			clampf(a.b * b.b, 0.0, 1.5))


static func _grad(f_at: Callable, x: float, z: float, e: float = 0.6) -> Vector2:
	var fx0: float = f_at.call(x - e, z)
	var fx1: float = f_at.call(x + e, z)
	var fz0: float = f_at.call(x, z - e)
	var fz1: float = f_at.call(x, z + e)
	return Vector2((fx1 - fx0) / (2.0 * e), (fz1 - fz0) / (2.0 * e))


static func _cb(surface: Dictionary, key: String) -> Callable:
	var v = surface.get(key, null)
	return v if v is Callable else Callable()


static func _cb_f(cb: Callable, x: float, z: float, default_value: float) -> float:
	return float(cb.call(x, z)) if cb.is_valid() else default_value


static func _cb_color(cb: Callable, x: float, z: float) -> Color:
	return cb.call(x, z) if cb.is_valid() else Color.WHITE


## 稳定哈希（同一世界坐标每局同值），返回 0..1。
static func hash01(x: float, z: float, seed_value: int, salt: int) -> float:
	var ix := int(round(x * 100.0))
	var iz := int(round(z * 100.0))
	var h: int = ix * 374761393 + iz * 668265263 + seed_value * 1442695041 + salt * 2246822519
	h = (h ^ (h >> 13)) * 1274126177
	h = h ^ (h >> 16)
	return float(h & 0x7FFFFFFF) / float(0x7FFFFFFF)


static func rand_range_hash(x: float, z: float, seed_value: int, salt: int,
		lo: float, hi: float) -> float:
	return lerpf(lo, hi, hash01(x, z, seed_value, salt))

