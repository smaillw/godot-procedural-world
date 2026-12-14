# -*- coding: utf-8 -*-
## 群落数值表（对应 docs/BIOME_DESIGN_V2.md §4.4）。
##
## 这是「难度依群落而定」的**唯一真源**：
##   · survival.gd  → 取 thirst_k 乘口渴速率，取 temp_day/temp_night 算体温
##   · 出生校验器    → 取 tier 做难度配额
##   · 调试面板      → 取 label 显示"你现在在什么群落"
## 改一个系数只改这一处。别在别的地方再抄一份数值。
##
## 只读：没有任何运行时状态，纯数据 + 纯静态函数（可以被 preload 后直接调用）。
##
## tier 只用于显示与出生配额，**不参与任何计算**——计算只看 thirst_k/food_k
## 与环境温度。
##
## 2026-12-02：体温从 0~100 抽象值改成真实摄氏度。
##   旧 warmth_k 是"体温流失倍率"，现在由 temp_day / temp_night 直接给环境温度，
##   survival 用真实温差 + 保温值算核心体温。系数表不再有 warmth_k。
## 为什么是 7 类而不是设计稿里的 9 个群落：
##   台地（紫晶高台）与峡谷在数值上**不可稳定判定**——它们不是独立地貌类，
##   而是宿主地形上的地标/_mesa_sel 的宽掩膜（探针实测：出生点自身就会被判成台地）。
##   硬给它们单独一套系数，结果是"误伤大片普通地面"。所以：
##     · 高台 → 并入 highland（1.10/1.35/0.80，与设计值 1.15/1.20/0.70 同档）
##     · 峡谷 → 并入 highland（1.05/1.25/0.75 → 1.10/1.35/0.80，同档）
##   它们的"独有资源"（紫晶、崖盐）仍按地标挂 R2，不受此影响。
##   谷地（绯樱）同理并入 forest。
##
## 2026-11-21 四轮：desert 拆成 steppe（旱原）+ desert（沙漠）。
##   干旱椭圆 t<1 的盆心是**沙漠**：沙面 + 仙人掌，没有草。
##   t=1.0~1.8 的盆缘过渡环是**旱原**：枯草/旱生灌木/枯木，**没有仙人掌**。
##
## 2026-11-23 P0.5（用户口径）：
##   · 旱原整体删除，原盆缘环并入沙漠，避免两个干区互相抢判定的边界。
##   · 矿区从「只在地图上撒矿的叠加层」升成 tier 3 的独立群落 `mine`，
##     数值与旱原同档；矿区内由地形挖出水井（局部水面），不再是建模水盘。
##   · 这样仍然是 7 个群落：lake/plain/forest/highland/snow/desert/mine。

extends RefCounted

## temp_day / temp_night：真实环境温度（℃）。夜间值由 day_night 的夜色权重插值，
## 冷地/水地等 zone 会在 world_gen.survival_sample() 里再叠加 temp_delta。
const BIOMES := {
	"lake":     {"label": "湖畔湿地", "tier": 1,
		"thirst_k": 0.85, "temp_day": 18.0, "temp_night": 13.0, "food_k": 1.20},
	"plain":    {"label": "苍翠草原", "tier": 1,
		"thirst_k": 1.00, "temp_day": 22.0, "temp_night": 15.0, "food_k": 1.00},
	"forest":   {"label": "密林/谷地", "tier": 2,
		"thirst_k": 0.95, "temp_day": 19.0, "temp_night": 13.0, "food_k": 1.25},
	"highland": {"label": "高山/台地/峡谷", "tier": 3,
		"thirst_k": 1.10, "temp_day": 10.0, "temp_night": 0.0, "food_k": 0.80},
	"snow":     {"label": "雪线", "tier": 4,
		"thirst_k": 1.20, "temp_day": -6.0, "temp_night": -14.0, "food_k": 0.60},
	"desert":   {"label": "沙漠", "tier": 4,
		"thirst_k": 1.45, "temp_day": 34.0, "temp_night": 14.0, "food_k": 0.35},
	"mine":     {"label": "矿区", "tier": 3,
		"thirst_k": 1.18, "temp_day": 16.0, "temp_night": 14.0, "food_k": 0.70},
}

## 找不到 id 时一律退回 plain（1.0/1.0/1.0）：漏判不该变成"难度突然翻倍"。
static func has_biome(id: String) -> bool:
	return BIOMES.has(id)

static func coefficient(id: String, key: String) -> float:
	var row: Dictionary = BIOMES.get(id, BIOMES["plain"])
	return float(row.get(key, 1.0))

## 白天/夜晚环境温度（℃）。表里缺 id 时退回苍翠草原，避免漏判变成极端气候。
static func temp_day(id: String) -> float:
	var row: Dictionary = BIOMES.get(id, BIOMES["plain"])
	return float(row.get("temp_day", 22.0))

static func temp_night(id: String) -> float:
	var row: Dictionary = BIOMES.get(id, BIOMES["plain"])
	return float(row.get("temp_night", 15.0))

static func tier(id: String) -> int:
	var row: Dictionary = BIOMES.get(id, BIOMES["plain"])
	return int(row.get("tier", 1))

static func label(id: String) -> String:
	var row: Dictionary = BIOMES.get(id, BIOMES["plain"])
	return String(row.get("label", id))

static func ids() -> Array:
	return BIOMES.keys()
