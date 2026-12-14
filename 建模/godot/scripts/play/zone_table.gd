# -*- coding: utf-8 -*-
## 五片地貌区的玩法层数据（不是地形，不参与 worldgen）。
##
## 第一版只做「语义 overlay」：zone 由现有群落 + 地标半径派生，
## 不新造地形，也不改 biome_sample 的生成口径。
##   · k.x 只乘口渴；k.y 是旧的 warmth_k，已不参与体温计算（保留字段只为兼容）。
##   · temp_delta：区域直接给环境温度修正（℃），体温按真实温差计算。
##   · 过渡带只对 fertile/road 做距离淡出；water/cold/light 由群落硬切。
##   · 优先级在 world_gen 里裁决：water > road > cold > light > fertile。
##
## 改系数只改这张表；survival 只读 world_gen.survival_sample()。

extends RefCounted

const ZONES := {
	"fertile": {
		"label": "丰饶地", "priority": 1,
		"k": Vector2(0.95, 1.00), "temp_delta": 0.0,
		"radius": 240.0, "fade": 120.0,
	},
	"water": {
		"label": "水地", "priority": 5,
		"k": Vector2(0.85, 0.95), "temp_delta": -2.0,
		"radius": 180.0, "fade": 0.0,
	},
	"light": {
		"label": "光地", "priority": 2,
		"k": Vector2(1.05, 1.00), "temp_delta": 2.0,
		"radius": 420.0, "fade": 0.0,
	},
	"road": {
		"label": "路地", "priority": 4,
		"k": Vector2(1.05, 1.00), "temp_delta": 0.0,
		"radius": 260.0, "fade": 100.0,
	},
	"cold": {
		"label": "冷地", "priority": 3,
		# 旧 warmth_k 1.20 的等价实现：环境温度直接低 6℃（雪线再叠 -6，合计 -12）。
		"k": Vector2(0.90, 1.20), "temp_delta": -6.0,
		"radius": 0.0, "fade": 0.0,
	},
}

const NEUTRAL := {
	"label": "野外", "priority": 0,
	"k": Vector2(1.0, 1.0), "temp_delta": 0.0,
}

static func has_zone(id: String) -> bool:
	return ZONES.has(id)

static func row(id: String) -> Dictionary:
	return ZONES.get(id, NEUTRAL)

static func label(id: String) -> String:
	return String(row(id).get("label", id))

static func k(id: String) -> Vector2:
	return row(id).get("k", Vector2.ONE)

## 区域环境温度修正（℃）。0 表示不改，负值更冷，正值更热。
static func temp_delta(id: String) -> float:
	return float(row(id).get("temp_delta", 0.0))

static func priority(id: String) -> int:
	return int(row(id).get("priority", 0))

## 0 在半径外，1 在半径内；仅用于作者锚点类的 zone。
static func anchor_weight(distance: float, radius: float, fade: float) -> float:
	if fade <= 0.0:
		return 1.0 if distance <= radius else 0.0
	if distance <= radius:
		return 1.0
	if distance >= radius + fade:
		return 0.0
	return 1.0 - smoothstep(radius, radius + fade, distance)
