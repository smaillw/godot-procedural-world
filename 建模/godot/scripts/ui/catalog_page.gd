# -*- coding: utf-8 -*-
## 图鉴页（简洁版，2026-11-26）
##
## 与背包页同构：标题 + 一行标签 + 网格 + 右侧详情。
## 取消旧版的左侧目录栏与搜索框——31 件物品一页看完，搜索是给两百件用的。
## 建造配方从「物品下方的小卡」提到独立标签：一张卡就是一张配方，不再和物品挤一页。
##
## 只读：点物品只换详情，不往背包里放东西。图鉴的「未见」是目录状态，不是获取入口。

extends Control

const BAG_COLS := 9
const BUILD_ORDER := ["campfire", "shelter", "chest", "fence", "workbench", "furnace"]
const BUILD_PALETTES := {
	"campfire": [Color(0.66, 0.38, 0.18), Color(0.34, 0.20, 0.10), Color(0.96, 0.62, 0.22)],
	"shelter": [Color(0.46, 0.31, 0.18), Color(0.27, 0.18, 0.10), Color(0.66, 0.47, 0.28)],
	"chest": [Color(0.50, 0.35, 0.20), Color(0.29, 0.20, 0.11), Color(0.73, 0.54, 0.33)],
	"fence": [Color(0.48, 0.32, 0.18), Color(0.27, 0.18, 0.10), Color(0.68, 0.50, 0.29)],
	"workbench": [Color(0.54, 0.38, 0.22), Color(0.31, 0.21, 0.12), Color(0.76, 0.58, 0.36)],
	"furnace": [Color(0.48, 0.48, 0.47), Color(0.25, 0.26, 0.26), Color(0.82, 0.46, 0.18)],
}

const PAD := 24.0
## 2026-12-15：图鉴独占整屏，不再和角色页共用页头，整版上移 76 px 换出高度。
const HEAD_Y := 24.0
const TAB_Y := 70.0
const GRID_Y := 112.0
const DIV_X := 654.0
const DET_X := 672.0
const DET_W := 480.0
const DET_INNER := 448.0

var _menu: Node
var _inventory: Node
var _tools: Node
var _survival: Node
var _building: Node

var _filter := "all"
var _selected := ""
var _selected_building := ""
var _tabs := {}
var _subtitle: Label
var _grid: GridContainer
var _build_grid: GridContainer
var _detail_name: Label
var _detail_cat: Label
var _detail_desc: Label
var _detail_icon: Control
var _detail_rows: VBoxContainer
var _detail_action: Label
var _detail_panel: Panel


func setup(menu: Node) -> void:
	_menu = menu
	_inventory = menu.get_inventory()
	_tools = menu.get_tools()
	_survival = menu.get_survival()
	_building = menu.get_building()
	_build()
	_selected = "iron_ingot"
	refresh()


func _build() -> void:
	size = Vector2(1240, 720)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	UITheme.place_label(self, "图鉴", Vector2(PAD, HEAD_Y), Vector2(120, 34),
			UITheme.FS_H2, UITheme.TEXT)
	_subtitle = UITheme.place_label(self, "", Vector2(PAD + 76, HEAD_Y + 12),
			Vector2(400, 18), UITheme.FS_TINY, UITheme.DIM)

	# 六个标签横排，不占左栏
	var x := PAD
	for c in ItemDB.CATEGORIES:
		var id := String(c["id"])
		var b := Button.new()
		b.text = String(c["name"])
		b.flat = true
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_font_size_override("font_size", UITheme.FS_BODY)
		b.add_theme_color_override("font_color", UITheme.MUTED)
		b.add_theme_color_override("font_hover_color", UITheme.TEXT)
		b.add_theme_color_override("font_pressed_color", UITheme.GOLD)
		b.position = Vector2(x, TAB_Y - 6)
		b.size = Vector2(68, 30)
		b.pressed.connect(_on_filter.bind(id))
		add_child(b)
		var rule := ColorRect.new()
		rule.color = UITheme.GOLD
		rule.position = Vector2(14, 27)
		rule.size = Vector2(40, 2)
		rule.visible = false
		b.add_child(rule)
		_tabs[id] = {"btn": b, "rule": rule}
		x += 78.0

	_grid = GridContainer.new()
	_grid.position = Vector2(PAD, GRID_Y)
	_grid.size = Vector2(604, 330)
	_grid.columns = BAG_COLS
	_grid.add_theme_constant_override("h_separation", 8)
	_grid.add_theme_constant_override("v_separation", 6)
	_grid.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(_grid)

	_build_grid = GridContainer.new()
	_build_grid.position = Vector2(PAD, GRID_Y)
	_build_grid.size = Vector2(604, 240)
	_build_grid.columns = 3
	_build_grid.add_theme_constant_override("h_separation", 12)
	_build_grid.add_theme_constant_override("v_separation", 10)
	_build_grid.mouse_filter = Control.MOUSE_FILTER_PASS
	_build_grid.visible = false
	add_child(_build_grid)

	UITheme.make_rule(self, Vector2(DIV_X, HEAD_Y + 4), Vector2(1, 600), UITheme.RULE_INK)
	# 详情区是一张浅纸卡：整页同为纸色，靠一档亮纸与细边分开，不用黑色面板。
	_detail_panel = UITheme.make_panel(self, Vector2(DET_X, HEAD_Y),
			Vector2(DET_W, 600), UITheme.PAPER_2, UITheme.CARD_EDGE, UITheme.RADIUS)
	_detail_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_detail_icon = Control.new()
	_detail_icon.position = Vector2(16, 8)
	_detail_icon.size = Vector2(112, 112)
	_detail_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_detail_panel.add_child(_detail_icon)
	_detail_name = UITheme.place_label(_detail_panel, "未选择", Vector2(144, 20),
			Vector2(300, 32), UITheme.FS_H2, UITheme.TEXT)
	_detail_cat = UITheme.place_label(_detail_panel, "", Vector2(144, 58),
			Vector2(300, 18), UITheme.FS_TINY, UITheme.MUTED)
	UITheme.make_rule(_detail_panel, Vector2(16, 136), Vector2(DET_INNER, 1), UITheme.RULE_INK)
	_detail_desc = UITheme.place_label(_detail_panel, "", Vector2(16, 152),
			Vector2(DET_INNER, 76), UITheme.FS_BODY, UITheme.BODY)
	_detail_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	UITheme.make_rule(_detail_panel, Vector2(16, 240), Vector2(DET_INNER, 1),
			Color(0.145, 0.118, 0.082, 0.12))
	_detail_rows = VBoxContainer.new()
	_detail_rows.position = Vector2(16, 258)
	_detail_rows.size = Vector2(DET_INNER, 300)
	_detail_rows.add_theme_constant_override("separation", 10)
	_detail_panel.add_child(_detail_rows)
	UITheme.make_rule(_detail_panel, Vector2(16, 470), Vector2(96, 2), UITheme.GOLD)
	_detail_action = UITheme.place_label(_detail_panel, "", Vector2(16, 486),
			Vector2(DET_INNER, 26), UITheme.FS_EMPH, UITheme.GOLD)

	# 左下角键位：方括号小片，不再写成长句。
	var hints := UIWidgets.key_hints([["J", "关闭"], ["I", "角色"], ["Esc", "关闭"]])
	hints.position = Vector2(PAD, 666)
	add_child(hints)


func refresh() -> void:
	if _detail_panel == null:
		return
	_inventory = _menu.get_inventory()
	_tools = _menu.get_tools()
	_survival = _menu.get_survival()
	_building = _menu.get_building()
	_rebuild_tabs()
	_rebuild_items()
	_rebuild_buildings()
	_refresh_detail()


func _owned_ids() -> Array:
	var out: Array = []
	for id in ItemDB.ORDER:
		if ItemDB.is_owned(id, _inventory, _tools):
			out.append(id)
	return out


func _rebuild_tabs() -> void:
	for id in _tabs:
		var d: Dictionary = _tabs[id]
		var on: bool = String(id) == _filter
		var b: Button = d["btn"]
		b.add_theme_color_override("font_color", UITheme.GOLD if on else UITheme.MUTED)
		var rule: ColorRect = d["rule"]
		rule.visible = on


func _on_filter(cat: String) -> void:
	_filter = cat
	_selected = ""
	_selected_building = ""
	_rebuild_tabs()
	_rebuild_items()
	_rebuild_buildings()
	_refresh_detail()


## 搜索框已删（31 件不需要筛选式检索）。这两个方法留着，菜单的 Esc 处理会问。
func clear_search() -> void:
	pass


func has_search_text() -> bool:
	return false


func _rebuild_items() -> void:
	for c in _grid.get_children():
		_grid.remove_child(c)
		c.queue_free()
	if _filter == "building":
		_grid.visible = false
		_subtitle.text = "%d 张配方 · B 键放置" % BUILD_ORDER.size()
		return
	_grid.visible = true
	var ids := ItemDB.ids_in(_filter)
	for id in ids:
		var owned := ItemDB.is_owned(id, _inventory, _tools)
		var b := UIWidgets.item_slot(id, -1, "normal" if owned else "locked",
				_selected == id, "", true)
		b.pressed.connect(_select_item.bind(id))
		_grid.add_child(b)
	# 只补满最后一行：图鉴是目录，不需要一片空格撑场面
	var rows_n := int(ceil(float(ids.size()) / float(BAG_COLS)))
	for _i in range(ids.size(), rows_n * BAG_COLS):
		_grid.add_child(UIWidgets.empty_slot(true))

	var owned := 0
	for id in ids:
		if ItemDB.is_owned(id, _inventory, _tools):
			owned += 1
	_subtitle.text = "%d / %d 已获得" % [owned, ids.size()]


func _build_card(kind: String, size: Vector2, large: bool) -> Button:
	var defs: Dictionary = _building.call("build_defs")
	var d: Dictionary = defs.get(kind, {})
	var b := Button.new()
	b.custom_minimum_size = size
	b.size = size
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.text = ""
	UITheme.apply_states(b, "slot", _selected_building == kind)
	b.set_meta(&"building_kind", kind)
	var isz := 40.0 if not large else 56.0
	var icon := UIWidgets.icon_node(kind, Vector2(isz, isz))
	icon.position = Vector2(8, 11) if not large else Vector2(14, 34)
	b.add_child(icon)
	var tx := 56.0 if not large else 66.0
	var nm := UITheme.make_label(String(d.get("name", kind)),
			UITheme.FS_BODY if not large else UITheme.FS_EMPH, UITheme.TEXT)
	nm.position = Vector2(tx, 9 if not large else 32)
	nm.size = Vector2(size.x - tx - 8, 22)
	nm.clip_text = true
	b.add_child(nm)
	var cost := UITheme.make_label(UIWidgets.make_cost_text(d.get("materials", {})),
			UITheme.FS_TINY, UITheme.MUTED)
	cost.position = Vector2(tx, 31 if not large else 62)
	cost.size = Vector2(size.x - tx - 8, 18)
	cost.clip_text = true
	b.add_child(cost)
	var built := int(_building.call("placed_count", kind))
	if built > 0 and large:
		var tag := UITheme.make_label("已建 %d" % built, UITheme.FS_TINY, UITheme.GOLD_DIM)
		tag.position = Vector2(tx, size.y - 22)
		tag.size = Vector2(size.x - tx - 8, 16)
		b.add_child(tag)
	elif built > 0:
		var tag2 := UITheme.make_label("%d" % built, UITheme.FS_TINY, UITheme.GOLD_DIM)
		tag2.position = Vector2(size.x - 24, 9)
		tag2.size = Vector2(18, 16)
		tag2.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		b.add_child(tag2)
	b.pressed.connect(_select_building.bind(kind))
	return b


func _rebuild_buildings() -> void:
	for c in _build_grid.get_children():
		_build_grid.remove_child(c)
		c.queue_free()
	if _filter != "building":
		_build_grid.visible = false
		return
	_build_grid.visible = true
	for kind in BUILD_ORDER:
		_build_grid.add_child(_build_card(kind, Vector2(196, 112), true))


func _select_item(id: String) -> void:
	_selected = ItemDB.canonical(id)
	_selected_building = ""
	_rebuild_items()
	_rebuild_buildings()
	_refresh_detail()


func _select_building(kind: String) -> void:
	_selected = ""
	_selected_building = kind
	_rebuild_buildings()
	_refresh_detail()


func _refresh_detail() -> void:
	if _selected_building != "":
		_show_building_detail(_selected_building)
		return
	if _selected == "":
		_detail_name.text = "未选择"
		_detail_cat.text = "点一个物品或建造卡"
		_detail_desc.text = "挑一件，这里写它的来处与用处。"
		_detail_action.text = ""
		_clear_rows()
		UIWidgets.set_icon(_detail_icon, "", Vector2(112, 112))
		_detail_icon.visible = false
		return
	var d := ItemDB.get_item(_selected)
	var cat := ItemDB.category(_selected)
	var owned := ItemDB.is_owned(_selected, _inventory, _tools)
	_detail_icon.visible = true
	UIWidgets.set_icon(_detail_icon, _selected, Vector2(112, 112))
	_detail_icon.modulate = Color(0.50, 0.47, 0.42, 0.80) if not owned else Color.WHITE
	_detail_name.text = String(d.get("name", _selected))
	var held := int(_inventory.call("count_of", _selected))
	# 工具与护甲都记在 tools 里、不进口袋 counts；不补这一行，已穿上的护甲
	# 会在详情里显示成「未获得」，和亮的图标自相矛盾。
	if cat == "tool" or cat == "armor":
		held = 1 if owned else 0
	_detail_cat.text = "%s · 持有 %d 件" % [ItemDB.category_name(cat), held] if held > 0 \
		else "%s · 未获得" % ItemDB.category_name(cat)
	_detail_desc.text = String(d.get("desc", ""))
	_clear_rows()
	_add_row("来源", String(d.get("source", "—")), UITheme.BODY)
	if cat == "tool":
		var def := _tools.call("tool_def", _selected) as Dictionary
		if not def.is_empty():
			_add_row("伤害", "%.1f" % float(def.get("damage", 0.0)), UITheme.TEXT)
			_add_row("攻击距离", "%.1f m" % float(_tools.call("attack_reach_for", _selected)), UITheme.TEXT)
			_add_row("出手间隔", "%.2f s" % float(_tools.call("attack_cooldown_for", _selected)), UITheme.TEXT)
			if def.has("mine"):
				_add_row("采矿", "%.1f×" % float(def.get("mine", 0.0)), UITheme.GOLD)
			_add_row("砍树倍率", "%.1f" % float(def.get("chop", 0.0)), UITheme.TEXT)
		_add_row("配方", _cost_text(def.get("cost", {})), UITheme.MUTED)
		_detail_action.text = "已装备" if String(_tools.get("equipped")) == _selected else "装备后使用"
	elif cat == "armor":
		_add_row("用途", String(d.get("use", "—")), UITheme.BODY)
		_add_row("穿着", "自动穿戴 · 同部位只算最高那件", UITheme.MUTED)
		_detail_action.text = "自动穿着 · 取护甲最高" if owned else "未制作 · 工作台可做"
	elif cat == "food":
		var fi := _survival.call("food_info", _selected) as Dictionary
		_add_row("饥饿", "+%d" % int(round(float(fi.get("hunger", 0.0)))), UITheme.HUNGER)
		_add_row("口渴", "+%.1f" % float(fi.get("water", 0.0)), UITheme.THIRST)
		_detail_action.text = "右键食用" if owned else "未获得"
	elif cat == "container":
		_add_row("用途", String(d.get("use", "—")), UITheme.MUTED)
		_detail_action.text = "随身道具 · 背包里查看" if owned else "未制作 · 工作台可做"
	else:
		_add_row("用途", String(d.get("use", "—")), UITheme.MUTED)
		_detail_action.text = "用于合成" if owned else "未获得"


func _show_building_detail(kind: String) -> void:
	var defs: Dictionary = _building.call("build_defs")
	var d: Dictionary = defs.get(kind, {})
	_detail_icon.visible = true
	UIWidgets.set_icon(_detail_icon, kind, Vector2(112, 112))
	_detail_icon.modulate = Color.WHITE
	_detail_name.text = String(d.get("name", kind))
	_detail_cat.text = "建造配方 · B 键放置"
	_detail_desc.text = "不是背包物品；进入放置预览后左键确认，材料从背包扣除。"
	_clear_rows()
	_add_row("材料", UIWidgets.make_cost_text(d.get("materials", {})), UITheme.GOLD)
	_add_row("占地", "半径 %.1f m" % float(d.get("radius", 0.0)), UITheme.BODY)
	_add_row("高度", "%.2f m" % float(d.get("height", 0.0)), UITheme.BODY)
	var built := int(_building.call("placed_count", kind))
	_add_row("已放置", "%d 座" % built, UITheme.MUTED)
	_detail_action.text = "B 建造"


func _add_row(label: String, value: String, value_color: Color) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var l := UITheme.make_label(label, UITheme.FS_SMALL, UITheme.MUTED)
	l.custom_minimum_size = Vector2(88, 20)
	row.add_child(l)
	var v := UITheme.make_label(value, UITheme.FS_SMALL, value_color)
	v.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(v)
	_detail_rows.add_child(row)


func _clear_rows() -> void:
	for c in _detail_rows.get_children():
		_detail_rows.remove_child(c)
		c.queue_free()


func _cost_text(cost: Variant) -> String:
	if cost == null or not (cost is Dictionary):
		return "—"
	return UIWidgets.make_cost_text(cost)
