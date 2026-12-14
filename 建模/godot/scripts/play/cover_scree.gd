extends RefCounted
## 矿区裸地覆盖模块（mine · gravel 0.65 + mud 0.10）
##
## 目标覆盖率直接读 cover_rules.gd 的 mine 行：
##   gravel 0.65 → 矿渣场掩膜的面积占比（world_gen._mine_field），场内铺碎屑簇
##   mud    0.10 → 踩出的压实土痕层（trod）
## 其余留给地面 shader 的裸岩。
##
## 2026-12-06 重做（用户实拍：「矿渣读成一块块散在浅灰地面上的铁板，很割裂」）：
##   · **「哪里是矿渣场」不再由本模块决定**，改由 world_gen 的 `_mine_field` 掩膜
##     （采场核心 + 洼地/集水线 + 坡脚成带，脊线/陡坡露出裸岩）通过 surface.weight 传入；
##     同一个掩膜还驱动地面 shader 的矿尘底色 —— 碎屑簇与地面同色，所以不再读成板。
##   · bed_a / bed_b 从「2.2 m 方片 + 24 边裙边」改成**无底盘的碎屑簇**：
##     抖动向日葵螺旋落位，中心大块渣 → 中圈渣块 → 外圈碎屑，边界靠密度羽化。
##     旧版那个平顶硬边方片就是实拍里的「铁板」，已删除。
##   · 场内每格铺一簇（accept = 1.0，簇外由掩膜挡掉），簇与簇占地 2.5 m / 格 2.4 m，
##     略微交叠 ⇒ 场内连成一片碎屑毯。
##
## 形态：
##   · bed_a / bed_b   2.5×2.5 m 矿渣碎屑簇（无底盘）：5~6 块 16~25 cm 大块渣
##                     + 51~53 块 6~14 cm 渣块 + 24~29 块 3~6 cm 碎屑，
##                     碎屑投影面积 1.8~2.2 m²，顶面只露 1~10 cm。
##   · shard           1.16×1.16 m 渣屑簇，补在簇间与坡脚，打散重复。
##   · chunk           0.80×0.72 m 大块矿渣/煤矸，少量铺点，负责近景识别。
##   · trod            2.84×1.44 m 踩踏痕迹簇：8 个浅土痕 + 3 道拖痕 + 4 处锈渍，
##                     土痕之间直接露地面，不做整块底盘，远看是一条被踩出来的土路。
##
## 几何/面数（单件，平直着色，单材质）：
##   bed_a 1089 tri / bed_b 1203 tri / shard 156 tri / chunk 48 tri / trod 249 tri。
##
## 颜色绑定（顶点色 COLOR_0，线性）：
##   渣块            45% RUST_A (0.300,0.132,0.055) / 25% RUST_B (0.192,0.082,0.038)
##                   / 20% IRON (0.118,0.100,0.086) / 10% COAL (0.048,0.047,0.045)
##   渣块顶面 ×1.10，侧面 0.76~1.08 渐变，底环 ×0.68
##   碎屑            渣块色 + 少量细土 SCREE_FINES (0.056,0.043,0.030)
##   土痕            外缘 RUST_STAIN (0.195,0.100,0.050)，内部 SOIL_TROD
##                   (0.155,0.118,0.080)，5 个鞋印浅坑 SOIL_TROD_DK (0.085,0.062,0.042)
##
## 落位：
##   · 2.4 m 方格铺碎屑簇，5.0 m 方格铺一个土痕簇；坡 > 20° 不铺簇，> 14° 不铺土痕。
##   · 碎屑簇压地 1 cm；大块渣 2 cm；土痕 0.8 cm。全部无碰撞，走批量。

const RULES := preload("res://scripts/play/cover_rules.gd")

const BIOME := "mine"
const SLAG_MODULE := "gravel"
const TROD_MODULE := "mud"

# ---- 矿渣层 ----
const CELL_STEP := 2.4
## 碎屑簇的占地边长（米）。
const BED_SIZE := 2.50
## 簇内碎屑的俯视投影面积（生成器 make_cover_scree.py 实测，bed_a 1.81 / bed_b 2.22）。
const DEBRIS_AREA := 2.00
const SHARD_CHANCE := 0.50
const CHUNK_CHANCE := 0.25
const BED_MAX_SLOPE := 20.0
const SHARD_MAX_SLOPE := 26.0
const CHUNK_MAX_SLOPE := 26.0
const BED_SINK := 0.010
const SHARD_SINK := 0.006
const CHUNK_SINK := 0.020

# ---- 踩踏土痕层 ----
const TROD_STEP := 5.0
## 一个土痕簇的「受扰动足迹」（不是几何面积）：2.84×1.44 m 包围盒里约 61% 算踩踏带。
## 10% 覆盖率 / 每 25 m² 一格 → 接受概率 1.0，即每 5 m 一格有一个土痕簇。
const TROD_DISTURB_AREA := 2.5
const TROD_MAX_SLOPE := 14.0
const TROD_SINK := 0.008

# ---- 独立资产 ----
const ASSETS := {
	"bed_a": {"path": "res://assets/quad/qt_cover_scree_bed_a.glb", "tri": 1370,
		"size": Vector2(2.20, 2.50), "kind": "bed"},
	"bed_b": {"path": "res://assets/quad/qt_cover_scree_bed_b.glb", "tri": 1368,
		"size": Vector2(2.32, 2.50), "kind": "bed"},
	"shard": {"path": "res://assets/quad/qt_cover_scree_shard.glb", "tri": 160,
		"size": Vector2(1.16, 1.16), "kind": "shard"},
	"chunk": {"path": "res://assets/quad/qt_cover_scree_chunk.glb", "tri": 50,
		"size": Vector2(0.80, 0.72), "kind": "chunk"},
	"trod": {"path": "res://assets/quad/qt_cover_scree_trod.glb", "tri": 249,
		"size": Vector2(2.84, 1.44), "kind": "trod"},
}
const BED_WEIGHTS := {"bed_a": 0.55, "bed_b": 0.45}

# ---- 色板（线性；与生成器 make_cover_stone.py 同源） ----
const PALETTE := {
	"fines_dark": Color(0.056, 0.043, 0.030),
	"fines_stain": Color(0.108, 0.055, 0.028),
	"soil_trod": Color(0.155, 0.118, 0.080),
	"soil_trod_dk": Color(0.085, 0.062, 0.042),
	"rust_stain": Color(0.195, 0.100, 0.050),
	"rust_a": Color(0.300, 0.132, 0.055),
	"rust_b": Color(0.192, 0.082, 0.038),
	"rust_hi": Color(0.382, 0.188, 0.078),
	"iron": Color(0.118, 0.100, 0.086),
	"coal": Color(0.048, 0.047, 0.045),
}
## 语义 → 色板键；生成器按这张表给面写 COLOR_0。
const COLOR_BIND := {
	"bed_fines": "fines_dark",
	"bed_stain": "fines_stain",
	"shard_rust": "rust_a",
	"shard_rust_dark": "rust_b",
	"shard_rust_hi": "rust_hi",
	"shard_iron": "iron",
	"shard_coal": "coal",
	"trod_rim": "rust_stain",
	"trod_body": "soil_trod",
	"trod_rut": "soil_trod_dk",
}


static func target_slag() -> float:
	return float(RULES.modules(BIOME).get(SLAG_MODULE, 0.0))


static func target_trod() -> float:
	return float(RULES.modules(BIOME).get(TROD_MODULE, 0.0))


static func target_total() -> float:
	return target_slag() + target_trod()


## 一簇碎屑的俯视投影面积（不含底盘 —— 2026-12-06 起簇里没有底盘了）。
static func bed_area() -> float:
	return DEBRIS_AREA


static func trod_area() -> float:
	return TROD_DISTURB_AREA


## 场内每格铺一簇：0.45 的矿渣份额由 world_gen 的 `_mine_field` 掩膜（面积占比）实现，
## 掩膜之外的格子 weight = 0 直接不铺，所以这里不再用目标覆盖率反解接受概率。
static func accept_probability() -> float:
	return 1.0


static func trod_accept_probability() -> float:
	var cell_area := TROD_STEP * TROD_STEP
	return clampf(target_trod() * cell_area / trod_area(), 0.0, 1.0)


## 矿渣场**内部**被碎屑几何盖住的比例（其余是地面 shader 的矿尘底色）。
static func debris_in_field() -> float:
	return accept_probability() * bed_area() / (CELL_STEP * CELL_STEP)


static func coverage_estimate() -> float:
	return debris_in_field() \
		+ trod_accept_probability() * trod_area() / (TROD_STEP * TROD_STEP)


static func avg_bed_tri() -> float:
	return float(ASSETS["bed_a"]["tri"]) * float(BED_WEIGHTS["bed_a"]) \
		+ float(ASSETS["bed_b"]["tri"]) * float(BED_WEIGHTS["bed_b"])


## 每 100 m² 的实例数与三角面估算（分矿渣层/土痕层）。
static func budget_per_100m2() -> Dictionary:
	var cells := 100.0 / (CELL_STEP * CELL_STEP)
	var beds := cells * accept_probability()
	var shards := beds * SHARD_CHANCE
	var chunks := beds * CHUNK_CHANCE
	var trod_cells := 100.0 / (TROD_STEP * TROD_STEP)
	var trods := trod_cells * trod_accept_probability()
	var slag_tris := beds * avg_bed_tri() \
		+ shards * float(ASSETS["shard"]["tri"]) \
		+ chunks * float(ASSETS["chunk"]["tri"])
	var trod_tris := trods * float(ASSETS["trod"]["tri"])
	return {
		"beds": beds, "shards": shards, "chunks": chunks,
		"slag_instances": beds + shards + chunks,
		"slag_tris": slag_tris,
		"trods": trods, "trod_tris": trod_tris,
		"instances": beds + shards + chunks + trods,
		"tris": slag_tris + trod_tris,
		"tris_per_m2": (slag_tris + trod_tris) / 100.0,
	}


static func design_check() -> Dictionary:
	return {
		"biome": BIOME, "modules": [SLAG_MODULE, TROD_MODULE],
		"target_slag": target_slag(), "target_trod": target_trod(),
		"target_total": target_total(),
		"field_note": "target_slag 由 world_gen._mine_field 掩膜的面积占比实现",
		"debris_in_field": debris_in_field(), "actual": coverage_estimate(),
		"accept": accept_probability(), "trod_accept": trod_accept_probability(),
		"budget_100m2": budget_per_100m2(),
	}


static func load_scene(key: String) -> PackedScene:
	var info: Dictionary = ASSETS.get(key, {})
	if info.is_empty():
		return null
	return load(String(info["path"])) as PackedScene


static func make_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = false
	m.roughness = 1.0
	m.metallic = 0.0
	m.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	m.cull_mode = BaseMaterial3D.CULL_BACK
	return m


## 生成铺装实例（不建节点；集成层自行走 MultiMesh）。
##
## surface 可选回调：
##   "ground_y" : Callable(x, z) -> float
##   "weight"   : Callable(x, z) -> float   # 0..1 矿渣场权重（world_gen._mine_field：
##                                          #   采场核心 + 洼地/集水线 + 坡脚成带；
##                                          #   同一个掩膜也驱动地面 shader 的矿尘底色）
##   "weight_trod" : Callable(x, z) -> float # 土痕层权重（缺省沿用 weight）
##   "slope"    : Callable(x, z) -> float
##   "blocked"  : Callable(x, z) -> bool
##   "tint"     : Callable(x, z) -> Color
##   "path_yaw" : Callable(x, z) -> float   # 土痕朝向；缺省随机
static func layout(rect: Rect2, seed_value: int, surface: Dictionary = {}) -> Array:
	var out: Array = []
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return out
	var ground_y: Callable = _cb(surface, "ground_y")
	var weight_cb: Callable = _cb(surface, "weight")
	# 土痕是「踩出来的路」，不该被矿渣场掩膜圈住：给一个独立权重（缺省沿用 weight）。
	var weight_trod_cb: Callable = _cb(surface, "weight_trod")
	var slope_cb: Callable = _cb(surface, "slope")
	var blocked_cb: Callable = _cb(surface, "blocked")
	var tint_cb: Callable = _cb(surface, "tint")
	var path_yaw_cb: Callable = _cb(surface, "path_yaw")
	# ---- 矿渣层 ----
	var x0 := int(floor(rect.position.x / CELL_STEP))
	var x1 := int(ceil(rect.end.x / CELL_STEP))
	var z0 := int(floor(rect.position.y / CELL_STEP))
	var z1 := int(ceil(rect.end.y / CELL_STEP))
	for cz in range(z0, z1):
		for cx in range(x0, x1):
			var rng := RandomNumberGenerator.new()
			rng.seed = _cell_seed(seed_value, cx, cz, 0x53435245)
			var cell_x := (float(cx) + 0.5) * CELL_STEP
			var cell_z := (float(cz) + 0.5) * CELL_STEP
			var w := float(weight_cb.call(cell_x, cell_z)) if weight_cb.is_valid() else 1.0
			if w <= 0.001:
				continue
			if rng.randf() > accept_probability() * w:
				continue
			var px := cell_x + rng.randf_range(-0.58, 0.58)
			var pz := cell_z + rng.randf_range(-0.58, 0.58)
			if not rect.has_point(Vector2(px, pz)):
				continue
			if blocked_cb.is_valid() and bool(blocked_cb.call(px, pz)):
				continue
			var slope := float(slope_cb.call(px, pz)) if slope_cb.is_valid() else 0.0
			if slope > SHARD_MAX_SLOPE:
				continue
			var gy := float(ground_y.call(px, pz)) if ground_y.is_valid() else 0.0
			var tint := _tint(tint_cb, rng, px, pz, 0.92, 1.08)
			if slope <= BED_MAX_SLOPE:
				var bed_key := "bed_a" if rng.randf() < float(BED_WEIGHTS["bed_a"]) else "bed_b"
				out.append({
					"res": bed_key, "kind": "bed", "layer": "slag",
					"x": px, "y": gy - BED_SINK, "z": pz,
					"yaw": rng.randf() * TAU, "scale": rng.randf_range(0.94, 1.08),
					"tint": tint,
				})
				if rng.randf() < SHARD_CHANCE:
					out.append({
						"res": "shard", "kind": "shard", "layer": "slag",
						"x": px + rng.randf_range(-0.80, 0.80),
						"y": gy - SHARD_SINK,
						"z": pz + rng.randf_range(-0.80, 0.80),
						"yaw": rng.randf() * TAU, "scale": rng.randf_range(0.70, 1.10),
						"tint": tint,
					})
				if slope <= CHUNK_MAX_SLOPE and rng.randf() < CHUNK_CHANCE:
					out.append({
						"res": "chunk", "kind": "chunk", "layer": "slag",
						"x": px + rng.randf_range(-0.62, 0.62),
						"y": gy - CHUNK_SINK,
						"z": pz + rng.randf_range(-0.62, 0.62),
						"yaw": rng.randf() * TAU, "scale": rng.randf_range(0.80, 1.25),
						"tint": tint,
					})
			else:
				# 陡坡不铺床，只留渣屑，避免矿区边缘突然断成空地。
				if rng.randf() < SHARD_CHANCE * 0.6:
					out.append({
						"res": "shard", "kind": "shard", "layer": "slag",
						"x": px, "y": gy - SHARD_SINK, "z": pz,
						"yaw": rng.randf() * TAU, "scale": rng.randf_range(0.70, 1.00),
						"tint": tint,
					})
	# ---- 踩出的压实土痕层 ----
	var tx0 := int(floor(rect.position.x / TROD_STEP))
	var tx1 := int(ceil(rect.end.x / TROD_STEP))
	var tz0 := int(floor(rect.position.y / TROD_STEP))
	var tz1 := int(ceil(rect.end.y / TROD_STEP))
	for cz in range(tz0, tz1):
		for cx in range(tx0, tx1):
			var rng := RandomNumberGenerator.new()
			rng.seed = _cell_seed(seed_value, cx, cz, 0x54524F44)
			var cell_x := (float(cx) + 0.5) * TROD_STEP
			var cell_z := (float(cz) + 0.5) * TROD_STEP
			var w := float(weight_cb.call(cell_x, cell_z)) if weight_cb.is_valid() else 1.0
			if weight_trod_cb.is_valid():
				w = float(weight_trod_cb.call(cell_x, cell_z))
			if w <= 0.001:
				continue
			if rng.randf() > trod_accept_probability() * w:
				continue
			var px := cell_x + rng.randf_range(-1.10, 1.10)
			var pz := cell_z + rng.randf_range(-1.10, 1.10)
			if not rect.has_point(Vector2(px, pz)):
				continue
			if blocked_cb.is_valid() and bool(blocked_cb.call(px, pz)):
				continue
			var slope := float(slope_cb.call(px, pz)) if slope_cb.is_valid() else 0.0
			if slope > TROD_MAX_SLOPE:
				continue
			var gy := float(ground_y.call(px, pz)) if ground_y.is_valid() else 0.0
			var yaw := float(path_yaw_cb.call(px, pz)) if path_yaw_cb.is_valid() \
				else rng.randf() * TAU
			out.append({
				"res": "trod", "kind": "trod", "layer": "trod",
				"x": px, "y": gy - TROD_SINK, "z": pz,
				"yaw": yaw, "scale": rng.randf_range(0.86, 1.10),
				"tint": _tint(tint_cb, rng, px, pz, 0.94, 1.06),
			})
	return out


static func _cell_seed(seed_value: int, cx: int, cz: int, salt: int) -> int:
	return int(seed_value) * 7919 + cx * 104729 + cz * 1299709 + salt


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
