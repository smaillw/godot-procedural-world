# -*- coding: utf-8 -*-
## 群落主题（B 版定稿 2026-12-21）：七套配色与文字极性
##
## 色相/饱和度取各群落 quad 地表主色（饱和度再 −8%），明度阶梯按
## `建模/docs` 的 B 版 token 表固定偏移（相对 --bl）。
## 只提供色值与极性，不持有节点；页面按 id 取一套，换群落时重刷即可。
## 群落 id 以 `scripts/play/biome_table.gd` 的 BIOMES 为准，缺 id 退回 plain。
extends RefCounted

const INDEX := {
	"lake":     {"name": "湖畔湿地", "side": "#3C3F32", "bl": 23.3, "po": -4.0, "dark": true},
	"plain":    {"name": "苍翠草原", "side": "#30401D", "bl": 19.3, "po": -4.0, "dark": true},
	"forest":   {"name": "密林/谷地", "side": "#274230", "bl": 21.7, "po": -4.0, "dark": true},
	"highland": {"name": "高山/台地/峡谷", "side": "#B9AA97", "bl": 67.0, "po": 6.0, "dark": false},
	"snow":     {"name": "雪线", "side": "#D9E3E9", "bl": 89.4, "po": 6.0, "dark": false},
	"desert":   {"name": "沙漠", "side": "#BDAA75", "bl": 61.0, "po": 6.0, "dark": false},
	"mine":     {"name": "矿区", "side": "#3F3E46", "bl": 27.0, "po": -4.0, "dark": true},
}

## 正文四档：深底浅米 / 浅底深墨（token 表第 2 节）
## 浅底 faint 由 #6F655A 压到 #5C5348：原值在 highland 底上只有 2.5:1，13px 读不动。
const INK_DARK := {"ink": "#E0D6C2", "soft": "#C6B99F", "muted": "#BCAF95", "faint": "#B0A38A"}
const INK_LIGHT := {"ink": "#272420", "soft": "#4A4238", "muted": "#4E463C", "faint": "#5C5348"}

## 铜线 / 交互 / 警示（token 表第 1 节）
const FRAME := {"lake": "#94AC67", "plain": "#7CCB48", "forest": "#56BD87",
	"highland": "#8C7540", "snow": "#386594", "desert": "#9D8E2F", "mine": "#796EA6"}
const BRASS := {"dark": "#DCB374", "light": "#835B21"}
const ALERT := {"dark": "#F07E77", "light": "#B4342C"}

## 四档护甲色：深底取 B 版 CSS 原值；浅底压深一档。
## 原值只有一套（为深底设计），搬到 beige 上对比度 1.1–1.4:1，等于看不见；
## 压深后 highland/desert 面板上 3.7–4.3:1、snow 上 6.5:1，13px 能读。
const TIER_DARK := {"straw": "#C9B27A", "hide": "#C09071", "iron": "#94A6B4", "obsidian": "#938FB4"}
const TIER_LIGHT := {"straw": "#5E4A1C", "hide": "#63401F", "iron": "#33505E", "obsidian": "#463E64"}
## 状态四色（深底亮度；浅底统一压深一档，保证 13px 字可读）
const STAT_DARK := {"hp": "#E7817E", "hunger": "#EEC478", "thirst": "#86BFEA", "warmth": "#F3A385"}
const STAT_LIGHT := {"hp": "#A8322C", "hunger": "#8A5A0C", "thirst": "#1F5C99", "warmth": "#A84A18"}

## 七套纹理（96×96 可平铺 PNG，第三步渲染到 assets/ui/tex/）
const TEX := {"lake": "res://assets/ui/tex/tex_lake.png", "plain": "res://assets/ui/tex/tex_plain.png",
	"forest": "res://assets/ui/tex/tex_forest.png", "highland": "res://assets/ui/tex/tex_highland.png",
	"snow": "res://assets/ui/tex/tex_snow.png", "desert": "res://assets/ui/tex/tex_desert.png",
	"mine": "res://assets/ui/tex/tex_mine.png"}
const TEX_ALPHA := {"lake": 0.06, "plain": 0.07, "forest": 0.065, "highland": 0.055,
	"snow": 0.06, "desert": 0.055, "mine": 0.07}

static func has(id: String) -> bool:
	return INDEX.has(id)

static func ids() -> Array:
	return INDEX.keys()

static func name_of(id: String) -> String:
	return String((INDEX.get(id, INDEX["plain"]) as Dictionary).get("name", "苍翠草原"))

## 取一套色。返回字典含 base / 三段舞台 / 纸面 / 面板 / 槽 / 格 / 描边 / 文字四档 /
## 铜线 / 交互 / 警示 / 四档护甲 / 状态色 / 纹理路径与透明度 / 极性。
static func palette(id: String) -> Dictionary:
	var key := id if INDEX.has(id) else "plain"
	var row: Dictionary = INDEX[key]
	var side := Color(String(row["side"]))
	var hsl := to_hsl(side)
	var l := float(row["bl"])
	var po := float(row["po"])
	var dark := bool(row["dark"])
	var out := {
		"id": key, "name": String(row["name"]), "dark": dark,
		"base": hsl_color(hsl.x, hsl.y, l),
		"g1": hsl_color(hsl.x, hsl.y, l + 2.0),
		"g2": hsl_color(hsl.x, hsl.y, l - 1.0),
		"g3": hsl_color(hsl.x, hsl.y, l - 4.0),
		"paper": hsl_color(hsl.x, hsl.y, l + 1.0),
		"paper2": hsl_color(hsl.x, hsl.y, l - 2.0),
		"paper3": hsl_color(hsl.x, hsl.y, l - 5.0),
		"panel1": hsl_color(hsl.x, hsl.y, minf(l + po, 94.0)),
		"panel1b": hsl_color(hsl.x, hsl.y, l + 1.0),
		"panel2": hsl_color(hsl.x, hsl.y, l - 1.0),
		"panel3": hsl_color(hsl.x, hsl.y, l - 8.0),
		"slot1": hsl_color(hsl.x, hsl.y, l - 7.0),
		"slot2": hsl_color(hsl.x, hsl.y, l - 9.0),
		"cell1": hsl_color(hsl.x, hsl.y, l - 8.0),
		"cell2": hsl_color(hsl.x, hsl.y, l - 10.0),
		"outline": hsl_color(hsl.x, hsl.y, l - 10.0),
		"frame": Color(String(FRAME[key])),
		"brass": Color(String(BRASS["dark"] if dark else BRASS["light"])),
		"alert": Color(String(ALERT["dark"] if dark else ALERT["light"])),
		"tex": String(TEX[key]),
	}
	out["brass_light"] = with_l(out["brass"], l_of(out["brass"]) + 9.0)
	out["frame_line"] = with_l(out["frame"], clampf(l_of(out["frame"]) + 9.0, 0.0, 100.0))
	var ink: Dictionary = INK_DARK if dark else INK_LIGHT
	out["ink"] = Color(String(ink["ink"]))
	out["ink_soft"] = Color(String(ink["soft"]))
	out["ink_muted"] = Color(String(ink["muted"]))
	out["ink_faint"] = Color(String(ink["faint"]))
	var stats: Dictionary = STAT_DARK if dark else STAT_LIGHT
	for k in stats.keys():
		out["c_" + String(k)] = Color(String(stats[k]))
	var tiers: Dictionary = TIER_DARK if dark else TIER_LIGHT
	for t in tiers.keys():
		out["tier_" + String(t)] = Color(String(tiers[t]))
	out["rule"] = Color(out["ink"], 0.14)
	out["row_rule"] = Color(out["frame"], 0.38)
	out["track"] = Color(out["ink"], 0.24)
	out["hover"] = Color(out["ink"], 0.08)
	## 选中行的铜色水洗（对应原型 .on 的 --brass-wash 14%）
	out["wash"] = Color(out["brass"], 0.14)
	out["brass_edge"] = Color(out["brass"], 0.55)
	out["dash"] = Color(out["ink"], 0.26)
	out["bevel"] = Color(1, 1, 1, 0.09)
	out["bevel_edge"] = Color(0, 0, 0, 0.42)
	out["edge12"] = Color(0, 0, 0, 0.18)
	out["edge16"] = Color(0, 0, 0, 0.26)
	out["badge_bg"] = Color(0.133, 0.11, 0.07, 0.95) if dark else Color(0.965, 0.941, 0.882, 0.95)
	out["shadow"] = Color(0, 0, 0, 0.22 if dark else 0.12)
	## 纹理在浅底上比深底显眼，统一再压一档，别让石片缝抢字
	out["tex_alpha"] = float(TEX_ALPHA[key]) * (1.0 if dark else 0.85)
	return out

## 文字极性：深底给浅米字、浅底给深墨字。页面按这个选图标提亮/压暗。
static func polarity(id: String) -> String:
	var row: Dictionary = INDEX.get(id, INDEX["plain"])
	return "dark" if bool(row["dark"]) else "light"

static func is_dark(id: String) -> bool:
	return polarity(id) == "dark"

# ---------------------------------------------------------------- 颜色工具
static func hsl_color(h: float, s: float, l: float) -> Color:
	var lf := clampf(l / 100.0, 0.0, 1.0)
	var sf := clampf(s, 0.0, 1.0)
	if sf <= 0.0:
		return Color(lf, lf, lf)
	var q := lf * (1.0 + sf) if lf < 0.5 else lf + sf - lf * sf
	var p := 2.0 * lf - q
	return Color(_hue(p, q, h / 360.0 + 1.0 / 3.0), _hue(p, q, h / 360.0), _hue(p, q, h / 360.0 - 1.0 / 3.0))

static func _hue(p: float, q: float, t: float) -> float:
	var tt := t
	if tt < 0.0:
		tt += 1.0
	if tt > 1.0:
		tt -= 1.0
	if tt < 1.0 / 6.0:
		return p + (q - p) * 6.0 * tt
	if tt < 0.5:
		return q
	if tt < 2.0 / 3.0:
		return p + (q - p) * (2.0 / 3.0 - tt) * 6.0
	return p

## 返回 (h 0–360, s 0–1, l 0–100)
static func to_hsl(c: Color) -> Vector3:
	var mx := maxf(c.r, maxf(c.g, c.b))
	var mn := minf(c.r, minf(c.g, c.b))
	var l := (mx + mn) * 0.5
	var h := 0.0
	var s := 0.0
	if mx > mn:
		var d := mx - mn
		s = d / (2.0 - mx - mn) if l > 0.5 else d / (mx + mn)
		if mx == c.r:
			h = (c.g - c.b) / d + (6.0 if c.g < c.b else 0.0)
		elif mx == c.g:
			h = (c.b - c.r) / d + 2.0
		else:
			h = (c.r - c.g) / d + 4.0
		h *= 60.0
	return Vector3(h, s, l * 100.0)

static func l_of(c: Color) -> float:
	return (maxf(c.r, maxf(c.g, c.b)) + minf(c.r, minf(c.g, c.b))) * 50.0

static func with_l(c: Color, l: float) -> Color:
	var hsl := to_hsl(c)
	return hsl_color(hsl.x, hsl.y, clampf(l, 0.0, 100.0))
