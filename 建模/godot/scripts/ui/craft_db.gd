# -*- coding: utf-8 -*-
## 合成清单的唯一数据层（P2）。
##
## 为什么不是再抄一份配方表：
##   工具在 tools.gd、建造在 building.gd、烹饪在 cooking.gd，三处数值本来就已经是
##   权威。这里只做**装配**：把三张表按制作入口排成玩家能读的清单，成本/门槛/产物
##   全部回读原表，不在 UI 里硬编码数字。
##
## 为什么清单里没有“空壳配方”：
##   清单只收当前真能做出、真能使用/建造/烹饪的条目。尚未落地的护甲、弓、木箱存储
##   等不进目录——否则玩家会看到一个永远做不出来的卡片。
class_name CraftDB
extends RefCounted

const CATEGORIES := [
	{"id": "all", "name": "全部"},
	{"id": "tool", "name": "工具"},
	{"id": "armor", "name": "护甲"},
	{"id": "container", "name": "容器"},
	{"id": "material", "name": "材料"},
	{"id": "building", "name": "建造"},
	{"id": "food", "name": "烹饪"},
]

## 工具/容器/材料的展示顺序。和 tools.gd 的 TOOL_DEFS 顺序一致，
## 但显式列出来，避免以后有人在字典中间插一条把 UI 顺序打乱。
const TOOL_ORDER := [
	"stone_axe", "iron_axe", "stone_pickaxe", "iron_pickaxe", "obsidian_pickaxe", "torch", "spear", "iron_spear", "obsidian_spear",
	"backpack", "big_backpack", "waterskin", "clay_pot", "rope", "heat_stone",
]

## 护甲单列一栏：按部位从头顶到脚排（头 / 身 / 肩 / 臂 / 腰 / 腿 / 脚），档位从草编到黑曜石。
## 列全 28 件（2026-11-29 扩位：三位 → 六位，三档 → 四档；2026-12-15 拆出独立 feet 槽）。
const ARMOR_ORDER := [
	"straw_hood", "hide_hood", "iron_helm", "obsidian_helm",
	"straw_vest", "hide_vest", "iron_vest", "obsidian_vest",
	"straw_pads", "hide_pads", "iron_pads", "obsidian_pads",
	"straw_bracers", "hide_bracers", "iron_bracers", "obsidian_bracers",
	"straw_belt", "hide_belt", "iron_belt", "obsidian_belt",
	"straw_wraps", "hide_wraps", "iron_wraps", "obsidian_wraps",
	"straw_shoes", "hide_shoes", "iron_shoes", "obsidian_shoes",
]

const BUILD_ORDER := ["campfire", "shelter", "chest", "fence", "workbench", "furnace"]
const COOK_ORDER := ["meat", "mushrooms"]

const BUILD_ICONS := {
	"campfire": "campfire", "shelter": "shelter", "chest": "chest",
	"fence": "fence", "workbench": "workbench", "furnace": "furnace",
}

## 3D 图标（Blender 透明底 256）。烹饪产物没有独立模型，继续用 ItemIcon。
static func model_icon(id: String) -> String:
	return "res://assets/icons/craft/%s.png" % id

static func has_model_icon(id: String) -> bool:
	return ResourceLoader.exists(model_icon(id))

static func category_of(id: String) -> String:
	if ARMOR_ORDER.has(id):
		return "armor"
	if TOOL_ORDER.has(id):
		var idx := TOOL_ORDER.find(id)
		if idx <= 8:
			return "tool"
		if idx <= 12:
			return "container"
		return "material"
	if BUILD_ORDER.has(id):
		return "building"
	if COOK_ORDER.has(id):
		return "food"
	return "material"

static func _tool_entry(id: String, def: Dictionary) -> Dictionary:
	var item := ItemDB.get_item(id)
	var cat := category_of(id)
	var bench := bool(def.get("bench", false))
	var requires := String(def.get("requires", ""))
	var station := "工作台" if bench else "徒手"
	var entry := "G 制作"
	if cat == "material" and bool(def.get("consumable", false)):
		entry = "G 制作 ×%s" % ("多根" if id == "rope" else "1")
	var use := String(item.get("use", ""))
	if requires != "":
		use = "前置：先做%s。%s" % [ItemDB.item_name(requires), use]
	var cat_name := "工具" if cat == "tool" else ("容器" if cat == "container" else "材料")
	if cat == "armor":
		cat_name = "护甲"
	return {
		"id": id,
		"name": String(item.get("name", def.get("name", id))),
		"cat": cat,
		"cat_name": cat_name,
		"cost": (def.get("cost", {}) as Dictionary).duplicate(true),
		"station": station,
		"entry": entry,
		"icon": String(item.get("icon", "generic")),
		"palette": item.get("palette", []),
		"desc": String(item.get("desc", "")),
		"use": use,
		"source": String(item.get("source", "")),
		"requires": requires,
		"owned": false,
		"model_icon": model_icon(id),
	}

static func _build_entry(id: String, def: Dictionary) -> Dictionary:
	var name := String(def.get("name", id))
	var cost: Dictionary = (def.get("materials", {}) as Dictionary).duplicate(true)
	return {
		"id": id,
		"name": name,
		"cat": "building",
		"cat_name": "建造",
		"cost": cost,
		"station": "建造模式",
		"entry": "B + 左键落地",
		"icon": String(BUILD_ICONS.get(id, "generic")),
		"palette": [],
		"desc": "可反复建造；落地后保留碰撞与玩法。",
		"use": "走到空地按 B 选它，左键落地。",
		"source": "建造：%s" % UIWidgets.make_cost_text(cost),
		"requires": "",
		"owned": false,
		"model_icon": model_icon(id),
	}

static func _cook_entry(id: String, def: Dictionary) -> Dictionary:
	var out_id := String(def.get("output", id))
	var item := ItemDB.get_item(out_id)
	var need := int(def.get("need", 1))
	var inputs: Array = def.get("inputs", [])
	var input_id := String(inputs[0]) if not inputs.is_empty() else "meat"
	var cost := {input_id: need}
	return {
		"id": "cook_" + id,
		"name": String(item.get("name", out_id)),
		"cat": "food",
		"cat_name": "烹饪",
		"cost": cost,
		"station": "篝火",
		"entry": "C 开锅",
		"icon": String(item.get("icon", "generic")),
		"palette": item.get("palette", []),
		"desc": String(item.get("desc", "")),
		"use": String(item.get("use", "")),
		"source": "篝火烹饪：%s，%d 秒" % [UIWidgets.make_cost_text(cost), int(def.get("time", 0))],
		"requires": "",
		"owned": false,
		"model_icon": "",
	}

## 装配整张清单。tools/building/cooking/inventory 都是运行时节点；
## 缺失的节点会降级成空列表，绝不让 UI 因为某个系统没进树而崩。
static func build(tools: Node, building: Node, cooking: Node, inventory: Node) -> Array:
	var out: Array = []
	var defs: Dictionary = {}
	if tools != null and tools.has_method("all_tool_defs"):
		defs = tools.call("all_tool_defs") as Dictionary
	for id in TOOL_ORDER:
		if not defs.has(id):
			continue
		var e := _tool_entry(id, defs[id] as Dictionary)
		e["owned"] = tools != null and tools.has_method("has_tool") and bool(tools.call("has_tool", id))
		if id == "rope" and inventory != null and inventory.has_method("count_of"):
			e["owned"] = int(inventory.call("count_of", "rope")) > 0
		out.append(e)

	# 护甲走同一套 _tool_entry（同样读 TOOL_DEFS），只是单独排在「护甲」栏
	for id in ARMOR_ORDER:
		if not defs.has(id):
			continue
		var ae := _tool_entry(id, defs[id] as Dictionary)
		ae["owned"] = tools != null and tools.has_method("has_tool") and bool(tools.call("has_tool", id))
		out.append(ae)

	var bdefs: Dictionary = {}
	if building != null and building.has_method("all_build_defs"):
		bdefs = building.call("all_build_defs") as Dictionary
	for id in BUILD_ORDER:
		if not bdefs.has(id):
			continue
		var be := _build_entry(id, bdefs[id] as Dictionary)
		be["owned"] = building != null and building.has_method("placed_count") \
			and int(building.call("placed_count", id)) > 0
		out.append(be)

	var rdefs: Dictionary = {}
	if cooking != null and cooking.has_method("all_recipes"):
		rdefs = cooking.call("all_recipes") as Dictionary
	for id in COOK_ORDER:
		if not rdefs.has(id):
			continue
		var ce := _cook_entry(id, rdefs[id] as Dictionary)
		ce["owned"] = inventory != null and inventory.has_method("count_of") \
			and int(inventory.call("count_of", String((rdefs[id] as Dictionary).get("output", "")))) > 0
		out.append(ce)
	return out

static func count(entries: Array, cat: String) -> int:
	var n := 0
	for e in entries:
		if cat == "all" or String((e as Dictionary).get("cat", "")) == cat:
			n += 1
	return n
