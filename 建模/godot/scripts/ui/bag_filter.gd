# -*- coding: utf-8 -*-
## 角色页背包筛选口径（2026-12-16）——只做「这件东西算哪一类」的判断，不碰数据层。
##
## 四类：
##   equip    装备 = 28 件护甲（7 部位 × 4 档）+ 9 件工具/武器 + 2 个背包（行囊 / 大行囊）
##   material 材料 = ItemDB 里 cat = material（木、燧石、纤维、绳、黏土、兽皮、雪…）
##   prop     道具 = 其余全部（食物、水袋、陶罐、热石…），食物明确归道具
##   all      全部 = 以上所有
##
## 判断只读 ItemDB.category() 与固定 id，不改 item_db.gd 的任何内容；
## 是否「已拥有」由调用方去问 tools.has_tool()，这里不猜。
class_name BagFilter
extends RefCounted

const CATS := [
	{"id": "all", "name": "全部"},
	{"id": "equip", "name": "装备"},
	{"id": "material", "name": "材料"},
	{"id": "prop", "name": "道具"},
]
## 背包不是工具也不是护甲，但按装备算（用户口径：2 个背包进装备）。
const EXTRA_EQUIP := ["backpack", "big_backpack"]
## 归类例外：热石是随身道具，不算原料（ItemDB 里它排在原料段）。
const FORCE_PROP := ["heat_stone"]

## 归类：装备 / 材料 / 道具三选一。
static func kind(id: String) -> String:
	var cat := ItemDB.category(id)
	if cat == "armor" or cat == "tool":
		return "equip"
	if EXTRA_EQUIP.has(id):
		return "equip"
	if FORCE_PROP.has(id):
		return "prop"
	if cat == "material":
		return "material"
	return "prop"

## 该物品是否落在当前筛选里。
static func matches(id: String, filter: String) -> bool:
	return filter == "all" or kind(id) == filter

static func name_of(filter: String) -> String:
	for c in CATS:
		if String(c["id"]) == filter:
			return String(c["name"])
	return filter
