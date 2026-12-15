# -*- coding: utf-8 -*-
## 角色特写（2026-12-15 第三版「无面板」）：
## 取消手书面板、标题、页签、三栏与底栏，整屏只做三件事：
##   1. 左中一张全身预览（496×544），七个着装位贴着身体两侧排；
##   2. 左下角四行状态读数（生命 / 饱食 / 水分 / 体温）；
##   3. 底部背包抽屉：9×5 / 68 px 大格，从屏幕下沿滑出；筛选与容量收成一行小 chip，
##      详情点谁就在格子旁边浮出一张卡，不做常驻详情栏。
##
## 与旧版一致的部分：只读页面数据，不改数值与物品；护甲仍是「拥有即自动穿最高那件」
## 且同部位只算一件；行囊仍是永久升级、只读；容量 20/30/45 之外是压暗的未解锁格。
##
## 七位着装含 feet（tools.gd 的 ARMOR_SLOTS 已是七位，四档鞋真实可穿），
## 页面只读 armor_piece(slot) 的结果，不伪造装备、不改数值。
extends Control

const SIMPLE := preload("res://scenes/cartoon_survivor.tscn")
## 空位剪影用的程序图标模板（七位各有模板）
const ARMOR_TPL := {"head": "armor_head", "body": "armor_body", "shoulders": "armor_shoulders",
	"arms": "armor_arms", "belt": "armor_belt", "legs": "armor_legs", "feet": "armor_feet"}
## 七位顺序：按「头 → 肩 → 胸 → 臂 → 腰 → 腿 → 脚」自上而下读
const ARMOR_ORDER := ["head", "shoulders", "body", "arms", "belt", "legs", "feet"]
## 每个槽贴着预览里的对应部位（预览 496×544 @ 372,16；槽位 72，中心对齐部位）
const ARMOR_SLOT_POS := {
	"head": Vector2(272, 60),
	"shoulders": Vector2(272, 154),
	"arms": Vector2(272, 330),
	"body": Vector2(888, 208),
	"belt": Vector2(888, 295),
	"legs": Vector2(888, 408),
	"feet": Vector2(888, 501),
}
const ARMOR_SLOT := 72.0
const ARMOR_SET_NAMES := {"straw": "草编", "hide": "兽皮", "iron": "铁鳞", "obsidian": "黑曜石"}
const SLOT_LABELS := {"head": "头", "shoulders": "肩", "body": "胸", "arms": "臂",
	"belt": "腰", "legs": "腿", "feet": "脚"}

## 预览框：旧版 260×392，这一版 496×544（面积 +164%）
const PREVIEW_POS := Vector2(372, 16)
const PREVIEW_SIZE := Vector2(496, 544)

## 左下角状态读数（宽 228：右沿 260，给左侧装备槽留出 12 px 通道）
const STAT_X := 32.0
const STAT_Y := 388.0
const STAT_W := 228.0
const STAT_ROW := 52.0
const STAT_BAR_W := 196.0
const STAT_MAX := 100.0
const TempThermometer := preload("res://scripts/ui/temp_thermometer.gd")
## 低于 34℃ / 高于 39.5℃ 时读数转危险色，和生存系统的容错曲线一致。
const WARMTH_WARN_LO := 34.0
const WARMTH_WARN_HI := 39.5
const WARMTH_DANGER := Color(0.749, 0.310, 0.098)
const BASE_BAG_CAPACITY := 20

## 背包：9×5 = 45 格，68 px（旧版 52）。容量 20/30/45 时超出部分显示为未解锁位。
const BAG_SLOT := 68.0
const BAG_COLS := 9
const BAG_ROWS := 5
const BAG_GAP := 4.0
const BAG_CAP_MAX := BAG_COLS * BAG_ROWS
const BAG_CAP_SMALL := 30
const BAG_CAP_BIG := 45
const BAG_GRID_W := BAG_COLS * BAG_SLOT + (BAG_COLS - 1) * BAG_GAP
const BAG_GRID_H := BAG_ROWS * BAG_SLOT + (BAG_ROWS - 1) * BAG_GAP
const BAG_CATS := [
	{"id": "all", "name": "全部"},
	{"id": "material", "name": "材料"},
	{"id": "food", "name": "食物"},
	{"id": "container", "name": "容器"},
]

## 抽屉：424 高，闭合时整体停在画布下沿之外
const DRAWER_H := 424.0
const DRAWER_HEAD := 44.0

## 第 8 槽 = 背包槽：放在右列最上（与左列「头」同位高），避开左下角状态读数。
const BAG_SLOT_POS := Vector2(888, 40)
## 上半区（预览 + 七位护甲 + 背包槽 + 状态 + 右侧汇总）整体缩放。
## 内容实际占 y 16～598、x 32～1200（宽 1168 / 高 582）；
## 1280×720 下抽屉顶沿在设计坐标 y=296，可用高度只有 296 px：
##   s=0.60 → 350 px（越界 54）、s=0.56 → 327（越界 31）、s=0.52 → 303（越界 7）都不行，
##   s=0.50 → 291 px，实测既不遮人物也不裁预览，故取 0.50。
const UPPER_OPEN_SCALE := 0.50
## 缩放轴心取内容中心 (620,300)；打开时把轴心平移到可用区（0～296）中央 y=144，
## 内容（y 16～598）落成 y 2～293，离抽屉顶沿留 3 px。
const UPPER_PIVOT := Vector2(620, 300)
const UPPER_OPEN_CENTER_Y := 144.0

## 浮出的详情卡
const DETAIL_W := 360.0
const DETAIL_H := 160.0

var _menu: Node
var _inventory: Node
var _tools: Node
var _survival: Node

# ---- 角色 ----
var _preview_model: Node3D = null
var _armor_cells := {}
var _armor_icons := {}
var _wear_line: Label
## 上半区容器：预览 / 七位护甲 / 背包槽 / 状态 / 右侧汇总都挂在这里，
## 打开抽屉时整块缩放上移，关闭时复原。
var _upper: Control
var _upper_tween: Tween
## 第 8 槽：背包槽（显示当前行囊，点击开关抽屉）
var _bag_cell: Button
var _bag_cell_icon: Control
var _bag_cell_label: Label
## 右下角键位提示：抽屉展开时收起，避免压在格子/详情上。
var _hints: HBoxContainer

# ---- 状态 ----
var _hp_value: Label
var _hunger_value: Label
var _thirst_value: Label
var _warmth_value: Label
var _hp_fill: Panel
var _hunger_fill: Panel
var _thirst_fill: Panel
var _warmth_thermo: Control
var _armor_total: Label
var _armor_red: Label
var _armor_pips: HBoxContainer
var _armor_set: Label
var _armor_bonus: Label
var _hand_icon: Control
var _hand_name: Label
var _hand_sub: Label
var _hand_value: Label

# ---- 抽屉 ----
var _drawer: Panel
var _drawer_tween: Tween
var _bag_open := false
var _peek: Button
var _bag_grid: GridContainer
var _bag_count: Label
var _bag_tabs := {}
var _bag_filter := "all"
var _bag_selected := ""
var _bag_picked_id := ""
var _bag_picked_ord := 0
var _pack_icon: Control
var _pack_name: Label
var _pack_total: Label
var _cap_base_fill: Panel
var _cap_bonus_fill: Panel
var _cap_split: ColorRect
var _note: Label
var _note_timer: Timer
var _gear_tick := 0.0
var _gear_sig := ""

# ---- 详情卡 ----
var _detail: Panel
var _det_icon: Control
var _det_name: Label
var _det_cat: Label
var _det_desc: Label
var _det_action: Label

static var _slot_glow_tex: GradientTexture2D = null

func setup(menu: Node) -> void:
	_menu = menu
	_inventory = menu.get_inventory()
	_tools = menu.get_tools()
	_survival = menu.get_survival()
	_build()
	refresh()

func _build() -> void:
	size = Vector2(1240, 720)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	# 上半区容器：背包抽屉打开时整块缩放上移，关闭时复原（见 _apply_upper）。
	_upper = Control.new()
	_upper.name = "Upper"
	_upper.position = Vector2.ZERO
	_upper.size = Vector2(1240, 720)
	_upper.pivot_offset = UPPER_PIVOT
	_upper.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_upper)

	_build_preview()
	_build_armor()
	_build_bag_slot()
	_build_status()
	_build_summary()
	_build_peek()
	_build_drawer()
	_build_detail()
	_build_note()
	_build_footer_hint()

# ---------------------------------------------------------------- 角色区
func _build_preview() -> void:
	var frame := TextureRect.new()
	frame.position = PREVIEW_POS
	frame.size = PREVIEW_SIZE
	frame.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	frame.stretch_mode = TextureRect.STRETCH_SCALE
	frame.texture = _portrait_bg()
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_upper.add_child(frame)
	var plate := Panel.new()
	plate.position = PREVIEW_POS
	plate.size = PREVIEW_SIZE
	plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	plate.add_theme_stylebox_override("panel",
			UITheme.flat(Color(0, 0, 0, 0), Color(UITheme.INK.r, UITheme.INK.g, UITheme.INK.b, 0.14), 0, 1))
	_upper.add_child(plate)
	# 预览不画「角色」两个字：没有栏头，靠画面自己是角色页。
	_add_character_view(_upper, PREVIEW_POS, PREVIEW_SIZE)

func _build_armor() -> void:
	for slot in ARMOR_ORDER:
		var b := Button.new()
		b.position = ARMOR_SLOT_POS.get(slot, Vector2.ZERO)
		b.size = Vector2(ARMOR_SLOT, ARMOR_SLOT)
		b.focus_mode = Control.FOCUS_NONE
		b.mouse_filter = Control.MOUSE_FILTER_PASS
		_upper.add_child(b)
		_armor_cells[slot] = b
		var holder := Control.new()
		holder.name = "Icon"
		holder.position = Vector2.ZERO
		holder.size = Vector2(ARMOR_SLOT, ARMOR_SLOT)
		holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(holder)
		_armor_icons[slot] = holder

## 第 8 槽：背包槽。显示 tools.equipped_backpack() 的真实结果（行囊 / 大行囊 / 未装备），
## 点击开关底部抽屉；不提供「装/卸」逻辑，容量与物品仍归 tools。
func _build_bag_slot() -> void:
	_bag_cell = Button.new()
	_bag_cell.name = "BagSlot"
	_bag_cell.position = BAG_SLOT_POS
	_bag_cell.size = Vector2(ARMOR_SLOT, ARMOR_SLOT)
	_bag_cell.focus_mode = Control.FOCUS_NONE
	_bag_cell.mouse_filter = Control.MOUSE_FILTER_PASS
	_style_armor_slot(_bag_cell, false)
	_bag_cell.pressed.connect(toggle_bag)
	_upper.add_child(_bag_cell)
	_bag_cell_icon = Control.new()
	_bag_cell_icon.name = "Icon"
	_bag_cell_icon.position = Vector2.ZERO
	_bag_cell_icon.size = Vector2(ARMOR_SLOT, ARMOR_SLOT)
	_bag_cell_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bag_cell.add_child(_bag_cell_icon)
	_bag_cell_label = UITheme.place_label(_upper, "背包", Vector2(BAG_SLOT_POS.x - 4, BAG_SLOT_POS.y + 76),
			Vector2(ARMOR_SLOT + 8, 18), 12, UITheme.NOTE, false, HORIZONTAL_ALIGNMENT_CENTER)

## 当前行囊：大行囊优先 → 行囊 → 未装备；文字与图标都只读 tools 的真实状态。
func _refresh_bag_slot() -> void:
	if _bag_cell == null:
		return
	var id := ""
	if _tools != null and _tools.has_method("equipped_backpack"):
		id = String(_tools.call("equipped_backpack"))
	var cap := _bag_capacity()
	_style_armor_slot(_bag_cell, id != "")
	for c in _bag_cell_icon.get_children():
		_bag_cell_icon.remove_child(c)
		c.queue_free()
	if id == "":
		var ii := ItemIcon.new()
		ii.setup("backpack", [])
		ii.position = Vector2(8, 8)
		ii.size = Vector2(ARMOR_SLOT - 16.0, ARMOR_SLOT - 16.0)
		ii.modulate = Color(1, 1, 1, 0.42)
		ii.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_bag_cell_icon.add_child(ii)
	else:
		_bag_cell_icon.add_child(_armor_icon("backpack", id, ARMOR_SLOT, 8.0))
	_bag_cell_label.text = "未装备" if id == "" else "%s · %d 格" % [ItemDB.item_name(id), cap]
	_bag_cell_label.add_theme_color_override("font_color", UITheme.NOTE if id == "" else UITheme.GOLD_DIM)
	_bag_cell.tooltip_text = ("背包位 · 未装备（容量 %d 格）\n点击打开背包" % cap) if id == "" \
			else ("背包位 · %s（容量 %d 格）\n点击打开背包" % [ItemDB.item_name(id), cap])

## 槽位样式：穿着的槽是黄铜细边 + 浅纸底；空位只留压暗的纸格。
func _style_armor_slot(b: Button, filled: bool) -> void:
	var bg := UITheme.PAPER_2 if filled else UITheme.PAPER_DEEP
	var edge := Color(UITheme.BRASS.r, UITheme.BRASS.g, UITheme.BRASS.b, 0.72) if filled \
			else Color(UITheme.INK.r, UITheme.INK.g, UITheme.INK.b, 0.18)
	var normal := UITheme.flat(bg, edge, UITheme.RADIUS_SM)
	var hover := UITheme.flat(bg, UITheme.BRASS, UITheme.RADIUS_SM)
	hover.bg_color = bg.darkened(0.04)
	for sb in [normal, hover]:
		(sb as StyleBoxFlat).content_margin_left = 0.0
		(sb as StyleBoxFlat).content_margin_right = 0.0
		(sb as StyleBoxFlat).content_margin_top = 0.0
		(sb as StyleBoxFlat).content_margin_bottom = 0.0
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", hover)
	b.modulate = Color(1, 1, 1, 1)

# ---------------------------------------------------------------- 状态区
func _build_status() -> void:
	var rows := [
		{"title": "生命", "icon": "heart", "color": UITheme.HP},
		{"title": "饱食", "icon": "food", "color": UITheme.HUNGER},
		{"title": "水分", "icon": "water", "color": UITheme.THIRST},
		{"title": "体温", "icon": "thermo", "color": UITheme.WARMTH},
	]
	for i in rows.size():
		var r: Dictionary = rows[i]
		var cell := _status_row(STAT_Y + STAT_ROW * float(i), String(r["title"]),
				String(r["icon"]), r["color"] as Color)
		match String(r["title"]):
			"生命":
				_hp_value = cell["value"]
				_hp_fill = cell["fill"]
			"饱食":
				_hunger_value = cell["value"]
				_hunger_fill = cell["fill"]
			"水分":
				_thirst_value = cell["value"]
				_thirst_fill = cell["fill"]
			"体温":
				_warmth_value = cell["value"]
				_warmth_thermo = cell["thermo"]

## 一行状态：左侧色条 + 22 px 图标 + 13 px 标题 + 30 px 读数 + 228 px 条。
func _status_row(y: float, title: String, icon_file: String, color: Color) -> Dictionary:
	var row := Control.new()
	row.position = Vector2(STAT_X, y)
	row.size = Vector2(STAT_W, STAT_ROW)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_upper.add_child(row)

	UITheme.make_rule(row, Vector2(0, 6), Vector2(2, 38), Color(color.r, color.g, color.b, 0.55))
	_section_icon(row, Vector2(12, 10), 22, icon_file)
	UITheme.place_label(row, title, Vector2(42, 8), Vector2(58, 18), 13, UITheme.NOTE)
	var value := UITheme.place_label(row, "0", Vector2(100, 0), Vector2(128, 40), 30, color,
			false, HORIZONTAL_ALIGNMENT_RIGHT)

	# 体温不做进度条：横向温度计 + 读数在右上角。
	if title == "体温":
		var thermo := TempThermometer.new()
		thermo.name = "TempThermometer"
		thermo.vertical = false
		thermo.show_labels = false
		thermo.position = Vector2(12, 32)
		thermo.size = Vector2(STAT_BAR_W, 22)
		row.add_child(thermo)
		return {"value": value, "fill": null, "thermo": thermo}

	var track := Panel.new()
	track.position = Vector2(12, 40)
	track.size = Vector2(STAT_BAR_W, 6)
	track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	track.add_theme_stylebox_override("panel", UITheme.track_style())
	row.add_child(track)
	var fill := Panel.new()
	fill.position = Vector2.ZERO
	fill.size = Vector2(0, 6)
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fill.add_theme_stylebox_override("panel", _bar_style(color, color.lightened(0.42)))
	track.add_child(fill)
	return {"value": value, "fill": fill}

# ---------------------------------------------------------------- 护甲 / 手持汇总（右上）
func _build_summary() -> void:
	var x := 984.0
	UITheme.place_label(_upper, "护甲", Vector2(x, 40), Vector2(100, 18), 13, UITheme.NOTE)
	UITheme.place_label(_upper, "战斗减伤", Vector2(x + 116, 40), Vector2(100, 18), 13, UITheme.MUTED)
	_armor_total = UITheme.place_label(_upper, "0.0", Vector2(x, 56), Vector2(108, 44),
			UITheme.FS_DISPLAY, UITheme.MUTED)
	_armor_red = UITheme.place_label(_upper, "0%", Vector2(x + 116, 56), Vector2(100, 44),
			UITheme.FS_DISPLAY, UITheme.MUTED)

	_armor_pips = HBoxContainer.new()
	_armor_pips.position = Vector2(x, 108)
	_armor_pips.size = Vector2(120, 10)
	_armor_pips.add_theme_constant_override("separation", 4)
	_armor_pips.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_upper.add_child(_armor_pips)

	_wear_line = UITheme.place_label(_upper, "着装 0 位", Vector2(x, 126), Vector2(160, 22), 15,
			UITheme.MUTED)
	_armor_set = UITheme.place_label(_upper, "未成套", Vector2(x + 116, 126), Vector2(100, 22), 15,
			UITheme.MUTED, false, HORIZONTAL_ALIGNMENT_RIGHT)
	_armor_bonus = UITheme.place_label(_upper, "", Vector2(x, 150), Vector2(216, 18), 13,
			UITheme.GOLD_DIM)

	UITheme.make_rule(_upper, Vector2(x, 180), Vector2(216, 1), UITheme.RULE_INK)
	_hand_icon = Control.new()
	_hand_icon.position = Vector2(x, 192)
	_hand_icon.size = Vector2(36, 36)
	_hand_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_upper.add_child(_hand_icon)
	_hand_name = UITheme.place_label(_upper, "", Vector2(x + 44, 190), Vector2(120, 22), 15,
			UITheme.TEXT)
	_hand_value = UITheme.place_label(_upper, "", Vector2(x + 160, 186), Vector2(56, 28), 22,
			UITheme.TEXT, false, HORIZONTAL_ALIGNMENT_RIGHT)
	_hand_sub = UITheme.place_label(_upper, "", Vector2(x + 44, 212), Vector2(172, 18), 12,
			UITheme.NOTE)

func _build_footer_hint() -> void:
	# 贴右下角：抽屉展开时被它盖住，收起时回到屏幕角落，不占常驻版面。
	# 键位用方括号小片，和页内其它提示同一种写法。
	_hints = UIWidgets.key_hints([["I", "收起"], ["Tab", "背包"], ["J", "图鉴"], ["Esc", "关闭"]])
	add_child(_hints)
	# 右对齐到纸面内沿：先算出整行最小宽度，再摆位置，避免被纸边裁掉。
	_hints.position = Vector2(1240.0 - 24.0 - _hints.get_combined_minimum_size().x, 674)

# ---------------------------------------------------------------- 抽屉
## 闭合态的拉手：一块压在屏幕下沿的窄条，点一下抽屉滑出。
func _build_peek() -> void:
	_peek = UITheme.make_button("", 15)
	_peek.position = Vector2(470, 656)
	_peek.size = Vector2(300, 42)
	_peek.custom_minimum_size = Vector2(300, 42)
	_peek.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_peek.add_theme_color_override("font_color", UITheme.BODY)
	_peek.add_theme_color_override("font_hover_color", UITheme.TEXT)
	_peek.add_theme_stylebox_override("normal",
			UITheme.flat(UITheme.PAPER_2, UITheme.CARD_EDGE, UITheme.RADIUS_SM))
	_peek.add_theme_stylebox_override("hover",
			UITheme.flat(UITheme.HOVER_BG, UITheme.BRASS, UITheme.RADIUS_SM))
	_peek.pressed.connect(open_bag)
	add_child(_peek)

func _build_drawer() -> void:
	_drawer = UITheme.make_panel(self, Vector2(0, 720), Vector2(1240, DRAWER_H),
			UITheme.CARD_BG, UITheme.CARD_EDGE, 0)
	_drawer.name = "BagDrawer"
	_drawer.mouse_filter = Control.MOUSE_FILTER_STOP
	# 抽屉顶沿一道黄铜线：它是「从下面抽出来的一层」，不是又一块卡片。
	UITheme.make_rule(_drawer, Vector2(0, 0), Vector2(1240, 2),
			Color(UITheme.GOLD.r, UITheme.GOLD.g, UITheme.GOLD.b, 0.55))

	# --- 第一行：计数 + 筛选 chip + 容量 chip + 收起
	_bag_count = UITheme.place_label(_drawer, "", Vector2(24, 12), Vector2(230, 22), 15,
			UITheme.BODY)

	var tx := 272.0
	for c in BAG_CATS:
		var b := UITheme.make_button(String(c["name"]), 12)
		b.position = Vector2(tx, 9)
		b.size = Vector2(66, 28)
		b.custom_minimum_size = Vector2(66, 28)
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.pressed.connect(_on_bag_filter.bind(String(c["id"])))
		_drawer.add_child(b)
		_bag_tabs[String(c["id"])] = {"btn": b}
		tx += 70.0

	# 容量 chip：图标 + 「基础 + 加成」+ 4 px 分段细条，替掉旧版 62 高的行囊卡与容量尺。
	var chip := Panel.new()
	chip.position = Vector2(590, 6)
	chip.size = Vector2(250, 34)
	chip.mouse_filter = Control.MOUSE_FILTER_PASS
	chip.tooltip_text = "行囊是永久升级：自动穿戴最高档，不可卸下"
	chip.add_theme_stylebox_override("panel",
			UITheme.flat(Color(UITheme.INK.r, UITheme.INK.g, UITheme.INK.b, 0.05),
					Color(UITheme.INK.r, UITheme.INK.g, UITheme.INK.b, 0.16), UITheme.RADIUS_SM))
	_drawer.add_child(chip)
	_pack_icon = Control.new()
	_pack_icon.position = Vector2(8, 7)
	_pack_icon.size = Vector2(20, 20)
	_pack_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(_pack_icon)
	_pack_name = UITheme.place_label(chip, "", Vector2(34, 6), Vector2(120, 16), 12, UITheme.NOTE)
	_pack_total = UITheme.place_label(chip, "0", Vector2(150, 2), Vector2(92, 20), 15,
			UITheme.TEXT, false, HORIZONTAL_ALIGNMENT_RIGHT)
	var cap_track := Panel.new()
	cap_track.position = Vector2(34, 24)
	cap_track.size = Vector2(208, 4)
	cap_track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cap_track.add_theme_stylebox_override("panel", UITheme.track_style())
	chip.add_child(cap_track)
	_cap_base_fill = Panel.new()
	_cap_base_fill.position = Vector2.ZERO
	_cap_base_fill.size = Vector2(208, 4)
	_cap_base_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cap_base_fill.add_theme_stylebox_override("panel",
			_bar_style(Color(0.435, 0.384, 0.294, 0.55), Color(0.145, 0.118, 0.082, 0.20)))
	cap_track.add_child(_cap_base_fill)
	_cap_bonus_fill = Panel.new()
	_cap_bonus_fill.position = Vector2.ZERO
	_cap_bonus_fill.size = Vector2(0, 4)
	_cap_bonus_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cap_bonus_fill.add_theme_stylebox_override("panel",
			_bar_style(UITheme.BRASS, Color(0.706, 0.529, 0.220, 0.55)))
	cap_track.add_child(_cap_bonus_fill)
	_cap_split = ColorRect.new()
	_cap_split.position = Vector2.ZERO
	_cap_split.size = Vector2(1, 4)
	_cap_split.color = Color(0.145, 0.118, 0.082, 0.35)
	_cap_split.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cap_track.add_child(_cap_split)

	var shut := UITheme.make_button("收起  ▼", 13)
	shut.position = Vector2(1140, 9)
	shut.size = Vector2(76, 28)
	shut.custom_minimum_size = Vector2(76, 28)
	shut.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	shut.add_theme_color_override("font_color", UITheme.MUTED)
	shut.add_theme_color_override("font_hover_color", UITheme.TEXT)
	shut.pressed.connect(close_bag)
	_drawer.add_child(shut)

	UITheme.make_rule(_drawer, Vector2(24, 44), Vector2(1192, 1), UITheme.HAIRLINE)

	# --- 9×5 网格：居中，68 px 格
	_bag_grid = GridContainer.new()
	_bag_grid.position = Vector2((1240.0 - BAG_GRID_W) * 0.5, DRAWER_HEAD + 4.0)
	_bag_grid.size = Vector2(BAG_GRID_W, BAG_GRID_H)
	_bag_grid.columns = BAG_COLS
	_bag_grid.add_theme_constant_override("h_separation", int(BAG_GAP))
	_bag_grid.add_theme_constant_override("v_separation", int(BAG_GAP))
	_bag_grid.mouse_filter = Control.MOUSE_FILTER_PASS
	_drawer.add_child(_bag_grid)

func _build_detail() -> void:
	_detail = UITheme.make_panel(self, Vector2.ZERO, Vector2(DETAIL_W, DETAIL_H),
			UITheme.CARD_BG, Color(UITheme.BRASS.r, UITheme.BRASS.g, UITheme.BRASS.b, 0.55),
			UITheme.RADIUS_SM)
	_detail.name = "Detail"
	_detail.mouse_filter = Control.MOUSE_FILTER_STOP
	_detail.visible = false
	# 详情卡的浮出层要在抽屉之上
	move_child(_detail, get_child_count() - 1)
	_det_icon = Control.new()
	_det_icon.position = Vector2(14, 14)
	_det_icon.size = Vector2(56, 56)
	_det_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_detail.add_child(_det_icon)
	_det_name = UITheme.place_label(_detail, "", Vector2(84, 12), Vector2(280, 26), 19,
			UITheme.TEXT)
	_det_cat = UITheme.place_label(_detail, "", Vector2(84, 40), Vector2(280, 16), 12,
			UITheme.MUTED)
	UITheme.make_rule(_detail, Vector2(14, 76), Vector2(332, 1), UITheme.RULE_INK)
	_det_desc = UITheme.place_label(_detail, "", Vector2(14, 86), Vector2(332, 44), 15,
			UITheme.NOTE)
	_det_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_det_desc.clip_text = true
	_det_action = UITheme.place_label(_detail, "", Vector2(14, 132), Vector2(332, 22), 15,
			UITheme.GOLD)

func _build_note() -> void:
	_note = UITheme.place_label(self, "", Vector2(0, 258), Vector2(1240, 24), 15,
			UITheme.GOLD, false, HORIZONTAL_ALIGNMENT_CENTER)
	_note_timer = Timer.new()
	_note_timer.one_shot = true
	_note_timer.wait_time = 2.2
	_note_timer.timeout.connect(_clear_note)
	add_child(_note_timer)

# ---------------------------------------------------------------- 抽屉开合
func is_bag_open() -> bool:
	return _bag_open

func open_bag() -> void:
	set_bag_open(true)

func close_bag() -> void:
	set_bag_open(false)

func toggle_bag() -> void:
	set_bag_open(not _bag_open)

func set_bag_open(open: bool, instant: bool = false) -> void:
	if _drawer == null:
		return
	_bag_open = open
	var target := (720.0 - DRAWER_H) if open else 720.0
	if _drawer_tween != null and _drawer_tween.is_valid():
		_drawer_tween.kill()
	_apply_upper(open, instant)
	if _hints != null:
		_hints.visible = not open
	if instant:
		_drawer.position.y = target
		_peek.visible = not open
		return
	# 抽屉往上时拉手先藏：向下收时拉手等抽屉滑走再出现（它在抽屉下面一层）。
	if open:
		_peek.visible = false
	_drawer_tween = create_tween()
	_drawer_tween.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_drawer_tween.tween_property(_drawer, "position:y", target, 0.22)
	if not open:
		_drawer_tween.tween_callback(func() -> void: _peek.visible = true)
	_refresh_bag_detail()

## 上半区缩放：打开时 scale→0.50、轴心上移到可用区（0～296）中央；关闭时复原。
## Control 的缩放参与命中测试，八个槽与状态读数缩下去后仍可点击/悬停。
## 实测（1280×720，画布 s=1.25）：内容 16～600 缩 0.50 = 292 px，落在 0～296 内不重叠。
func _apply_upper(open: bool, instant: bool) -> void:
	if _upper == null:
		return
	var s := UPPER_OPEN_SCALE if open else 1.0
	# 带 pivot 的缩放映射：屏幕点 = position + pivot + (p - pivot) * s。
	# 内容中心就是 pivot，所以打开时 position = (0, 目标中心y - pivot.y)。
	var pos := Vector2(0.0, UPPER_OPEN_CENTER_Y - UPPER_PIVOT.y) if open else Vector2.ZERO
	if _upper_tween != null and _upper_tween.is_valid():
		_upper_tween.kill()
	if instant:
		_upper.scale = Vector2(s, s)
		_upper.position = pos
		return
	_upper_tween = create_tween().set_parallel(true)
	_upper_tween.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_upper_tween.tween_property(_upper, "scale", Vector2(s, s), 0.22)
	_upper_tween.tween_property(_upper, "position", pos, 0.22)

func _refresh_peek() -> void:
	if _peek == null:
		return
	_peek.text = "背包  %d / %d 件  ▲" % [_bag_total(), _bag_capacity()]

func _bag_total() -> int:
	if _inventory == null:
		return 0
	return int(_inventory.call("total"))

# ---------------------------------------------------------------- 背包逻辑（沿用旧版）
func _bag_items() -> Array:
	var out: Array = []
	if _inventory == null:
		return out
	for id in ItemDB.ORDER:
		var cat := ItemDB.category(String(id))
		# 工具与护甲不进背包：护甲在图上的七个槽里，工具在手/快捷栏
		if cat == "tool" or cat == "armor":
			continue
		if _bag_filter != "all" and cat != _bag_filter:
			continue
		var k := int(_inventory.call("count_of", String(id)))
		for _i in k:
			out.append(String(id))
	return out

func _bag_capacity() -> int:
	var cap := 0
	if _inventory != null:
		cap = int(_inventory.get("capacity"))
	if cap <= 0 and _tools != null and _tools.has_method("bag_capacity"):
		cap = int(_tools.call("bag_capacity"))
	return maxi(0, cap)

func _rebuild_bag() -> void:
	if _bag_grid == null:
		return
	for c in _bag_grid.get_children():
		_bag_grid.remove_child(c)
		c.queue_free()
	var cap := mini(_bag_capacity(), BAG_CAP_MAX)
	var items := _bag_items()
	if _bag_picked_id != "":
		var still := false
		for id_v in items:
			if ItemDB.canonical(String(id_v)) == _bag_picked_id:
				still = true
				break
		if not still:
			_bag_selected = ""
			_bag_picked_id = ""
			_bag_picked_ord = 0
	var shown := mini(items.size(), cap)
	var same_ord := 0
	for i in shown:
		var id := String(items[i])
		var is_picked := _bag_picked_id != "" and \
				ItemDB.canonical(id) == _bag_picked_id and same_ord == _bag_picked_ord
		var b := _bag_slot(id, is_picked)
		b.pressed.connect(_select_bag_item.bind(id, i))
		_bag_grid.add_child(b)
		if ItemDB.canonical(id) == _bag_picked_id:
			same_ord += 1
	for _i in range(shown, cap):
		_bag_grid.add_child(_bag_slot("", false))
	for _i in range(cap, BAG_CAP_MAX):
		var locked := _bag_slot("", false, "locked", 0, BAG_SLOT, true)
		locked.pressed.connect(_on_locked_slot_pressed)
		_bag_grid.add_child(locked)
	var counts_v = _inventory.get("counts") if _inventory != null else null
	var kinds := 0
	if counts_v is Dictionary:
		kinds = (counts_v as Dictionary).size()
	_bag_count.text = "背包  %d / %d 件 · %d 种" % [_bag_total(), _bag_capacity(), kinds]
	_refresh_peek()

func _locked_need_text() -> String:
	var cap := _bag_capacity()
	if cap < BAG_CAP_SMALL:
		return "需要行囊 +%d 格" % (BAG_CAP_SMALL - cap)
	if cap < BAG_CAP_BIG:
		return "需要大行囊 +%d 格" % (BAG_CAP_BIG - cap)
	return "容量已满"

func _locked_tip() -> String:
	return "未解锁 · " + _locked_need_text()

func _on_locked_slot_pressed() -> void:
	_flash_note("锁定格 · " + _locked_need_text())

func _cat_counts() -> Dictionary:
	var out := {"all": 0, "material": 0, "food": 0, "container": 0}
	if _inventory == null:
		return out
	for id in ItemDB.ORDER:
		var cat := ItemDB.category(String(id))
		if cat == "tool" or cat == "armor":
			continue
		var k := int(_inventory.call("count_of", String(id)))
		out["all"] = int(out["all"]) + k
		if out.has(cat):
			out[cat] = int(out[cat]) + k
	return out

func _rebuild_bag_tabs() -> void:
	var counts := _cat_counts()
	for id in _bag_tabs:
		var d: Dictionary = _bag_tabs[id]
		var on: bool = String(id) == _bag_filter
		var b: Button = d["btn"]
		var label := ""
		for c in BAG_CATS:
			if String(c["id"]) == String(id):
				label = String(c["name"])
				break
		b.text = "%s %d" % [label, int(counts.get(String(id), 0))]
		_style_filter(b, on)

func _style_filter(b: Button, on: bool) -> void:
	var normal: StyleBoxFlat
	if on:
		normal = UITheme.flat(UITheme.BRASS_WASH, Color(0, 0, 0, 0), 0, 0)
		normal.border_color = UITheme.BRASS
		normal.border_width_bottom = 2
	else:
		normal = UITheme.flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 0)
	var hover: StyleBoxFlat
	if on:
		hover = normal
	else:
		hover = UITheme.flat(UITheme.HOVER_BG, Color(0, 0, 0, 0), 0, 0)
	for sb in [normal, hover]:
		(sb as StyleBoxFlat).content_margin_left = 4.0
		(sb as StyleBoxFlat).content_margin_right = 4.0
		(sb as StyleBoxFlat).content_margin_top = 0.0
		(sb as StyleBoxFlat).content_margin_bottom = 0.0
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", normal)
	b.add_theme_color_override("font_color", UITheme.GOLD if on else UITheme.MUTED)
	b.add_theme_color_override("font_hover_color", UITheme.TEXT)
	b.add_theme_color_override("font_pressed_color", UITheme.GOLD)

func _on_bag_filter(cat: String) -> void:
	_bag_filter = cat
	_bag_selected = ""
	_bag_picked_id = ""
	_bag_picked_ord = 0
	_detail.visible = false
	_rebuild_bag_tabs()
	_rebuild_bag()

func _select_bag_item(id: String, index: int = -1) -> void:
	var cid := ItemDB.canonical(id)
	_bag_selected = cid
	_bag_picked_id = cid
	_bag_picked_ord = 0
	if index > 0:
		var items := _bag_items()
		var upto := mini(index, items.size())
		for j in upto:
			if ItemDB.canonical(String(items[j])) == cid:
				_bag_picked_ord += 1
	_rebuild_bag()
	_refresh_bag_detail()

## 详情：点谁就在谁的旁边浮出一张卡；没有选中就不占任何位置。
func _refresh_bag_detail() -> void:
	if _detail == null:
		return
	if _bag_selected == "" or not _bag_open:
		_detail.visible = false
		return
	var id := _bag_selected
	var d := ItemDB.get_item(id)
	var cat := ItemDB.category(id)
	var owned := ItemDB.is_owned(id, _inventory, _tools)
	UIWidgets.set_icon(_det_icon, id, Vector2(56, 56))
	_det_icon.modulate = Color.WHITE if owned else Color(1, 1, 1, 0.55)
	_det_name.text = String(d.get("name", id))
	var held := int(_inventory.call("count_of", id)) if _inventory != null else 0
	if cat == "tool" or cat == "armor":
		held = 1 if owned else 0
	if held > 0:
		_det_cat.text = "%s · 持有 %d 件" % [ItemDB.category_name(cat), held]
	else:
		_det_cat.text = "%s · 未获得" % ItemDB.category_name(cat)
	# 详情只回答「这东西能干嘛」；风味描述留给图鉴。
	_det_desc.text = String(d.get("use", d.get("desc", "")))
	if cat == "tool":
		var eq := String(_tools.get("equipped")) if _tools != null else ""
		if eq == id:
			_det_action.text = "已在手上"
		elif owned:
			_det_action.text = "2/3/4/5 切到手上"
		else:
			_det_action.text = "未制作 · 工作台可做"
	elif cat == "food":
		_det_action.text = "右键食用" if owned else "未获得"
	elif cat == "armor":
		_det_action.text = "自动穿着 · 取护甲最高" if owned else "未制作 · 工作台可做"
	elif cat == "container":
		_det_action.text = "随身道具 · 不占装备位" if owned else "未获得"
	else:
		_det_action.text = "用于合成" if owned else "未获得"
	_place_detail()
	_detail.visible = true

## 浮出位置：默认贴在格子右侧，右边放不下就翻到左侧；
## 纵向夹在「抽屉顶沿之下、画布下沿之上」，不遮筛选 chip 行。
func _place_detail() -> void:
	var slot := _find_slot_control(_bag_selected, _bag_picked_ord)
	if slot == null:
		_detail.position = Vector2((1240.0 - DETAIL_W) * 0.5, 360.0)
		return
	var local: Vector2 = _drawer.position + _bag_grid.position + slot.position
	var x := local.x + BAG_SLOT + 12.0
	if x + DETAIL_W > 1240.0 - 16.0:
		x = local.x - DETAIL_W - 12.0
	x = clampf(x, 16.0, 1240.0 - DETAIL_W - 16.0)
	var y := local.y + BAG_SLOT * 0.5 - DETAIL_H * 0.5
	var y_min := _drawer.position.y + DRAWER_HEAD + 6.0
	y = clampf(y, y_min, 720.0 - DETAIL_H - 16.0)
	_detail.position = Vector2(x, y)

## 按「第几个同名格」找回按钮：同一个物品可能有多格。
func _find_slot_control(id: String, ord: int) -> Control:
	if _bag_grid == null:
		return null
	var seen := 0
	for c in _bag_grid.get_children():
		if not (c is Button):
			continue
		var meta = (c as Button).get_meta(&"item_id", "")
		if String(meta) != id:
			continue
		if seen == ord:
			return c as Control
		seen += 1
	return null

# ---------------------------------------------------------------- 格子
## 背包小格（68 px）：暖纸底 + 细边 + 图标柔光 + 数量角标 + 手上黄铜边。
func _bag_slot(id: String, selected: bool, state := "normal", count := 0,
		cell := BAG_SLOT, locked := false) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(cell, cell)
	b.size = b.custom_minimum_size
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.focus_mode = Control.FOCUS_NONE
	_style_slot(b, selected, state, id == "", locked)
	if id == "" and not locked:
		b.disabled = true
		b.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.set_meta(&"item_id", "")
		return b
	if locked:
		# 未解锁格保留鼠标：hover 给 tooltip，点击给一行“还差几格”的反馈。
		_add_lock_mark(b, cell)
		b.tooltip_text = _locked_tip()
		b.set_meta(&"item_id", "")
		return b
	var glow := TextureRect.new()
	glow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	glow.stretch_mode = TextureRect.STRETCH_SCALE
	glow.position = Vector2(6, 6)
	glow.size = Vector2(cell - 12, cell - 12)
	glow.texture = _slot_glow()
	glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := CanvasItemMaterial.new()
	mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	glow.material = mat
	b.add_child(glow)

	# 统一取图入口：有 PNG 用 PNG，没有就走 ItemIcon 兜底。
	var ic := UIWidgets.icon_node(id, Vector2(cell - 14, cell - 14))
	ic.position = Vector2(7, 7)
	ic.modulate = Color(1, 1, 1, 0.55) if state == "unmade" else Color.WHITE
	b.add_child(ic)
	if count > 1:
		var cnt := UITheme.make_label(str(count), UITheme.FS_TINY, UITheme.GOLD, true)
		cnt.position = Vector2(cell - 28, cell - 22)
		cnt.size = Vector2(24, 18)
		cnt.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		cnt.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(cnt)
	b.set_meta(&"item_id", ItemDB.canonical(id))
	b.tooltip_text = ItemDB.item_name(id)
	return b

## 未解锁位的记号：中心一个极淡的「+」，提示这里可以随行囊扩容长出来。
## parent 用 Node：背包锁定格贴在按钮上，feet 空槽贴在图标座上（每次刷新重建，不累积）。
func _add_lock_mark(b: Node, cell: float) -> void:
	var h := ColorRect.new()
	h.position = Vector2(cell * 0.5 - 5.0, cell * 0.5)
	h.size = Vector2(10, 1)
	h.color = Color(0.145, 0.118, 0.082, 0.20)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(h)
	var v := ColorRect.new()
	v.position = Vector2(cell * 0.5, cell * 0.5 - 5.0)
	v.size = Vector2(1, 10)
	v.color = Color(0.145, 0.118, 0.082, 0.20)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(v)

## 格子四态：选中 = 金色全框 + 提亮底；在手 = 3 px 左侧铜条；
## 普通 = 暖底 + 1 px 细边；空 = 压暗 + 更淡的边；locked = 再压暗。
func _style_slot(b: Button, selected: bool, state: String, empty: bool,
		locked: bool = false) -> void:
	var base := UITheme.SLOT_BG_WARM
	var normal: StyleBoxFlat
	var hover: StyleBoxFlat
	if locked:
		normal = UITheme.flat(UITheme.PAPER_3, Color(0.145, 0.118, 0.082, 0.10), 0, 1)
		hover = normal
	elif empty:
		normal = UITheme.flat(UITheme.PAPER_2, Color(0.145, 0.118, 0.082, 0.16), 0, 1)
		hover = normal
	elif selected:
		normal = UITheme.flat(base, Color(UITheme.BRASS.r, UITheme.BRASS.g, UITheme.BRASS.b, 0.92), 0, 2)
		hover = UITheme.flat(base.darkened(0.03), UITheme.BRASS, 0, 2)
	elif state == "equipped":
		normal = UITheme.edged(base, UITheme.BRASS, "left", 3)
		hover = UITheme.flat(base.darkened(0.03), Color(UITheme.BRASS.r, UITheme.BRASS.g, UITheme.BRASS.b, 0.45), 0, 1)
	else:
		normal = UITheme.flat(base, Color(0.145, 0.118, 0.082, 0.16), 0, 1)
		hover = UITheme.flat(base.darkened(0.03), Color(UITheme.BRASS.r, UITheme.BRASS.g, UITheme.BRASS.b, 0.45), 0, 1)
	for sb in [normal, hover]:
		(sb as StyleBoxFlat).content_margin_left = 0.0
		(sb as StyleBoxFlat).content_margin_right = 0.0
		(sb as StyleBoxFlat).content_margin_top = 0.0
		(sb as StyleBoxFlat).content_margin_bottom = 0.0
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", hover)
	b.add_theme_stylebox_override("disabled", normal)

## 图标柔光：一张径向暖白渐变，ADD 叠在格子底上，把深色木头/燧石从纸面里托出来。
static func _slot_glow() -> GradientTexture2D:
	if _slot_glow_tex != null:
		return _slot_glow_tex
	var g := Gradient.new()
	g.set_color(0, Color(1.0, 0.94, 0.82, 0.22))
	g.set_color(1, Color(1.0, 0.94, 0.82, 0.0))
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(1.0, 1.0)
	t.width = 64
	t.height = 64
	_slot_glow_tex = t
	return t

func _bar_style(bg: Color, edge: Color) -> StyleBoxFlat:
	var sb := UITheme.flat(bg, Color(0, 0, 0, 0), 0, 0)
	sb.border_color = edge
	sb.border_width_top = 2
	sb.content_margin_left = 0.0
	sb.content_margin_right = 0.0
	sb.content_margin_top = 0.0
	sb.content_margin_bottom = 0.0
	return sb

# ---------------------------------------------------------------- 提示
func _flash_note(text: String) -> void:
	if _note == null:
		return
	_note.text = text
	if _note_timer != null:
		_note_timer.start()

func _clear_note() -> void:
	if _note != null:
		_note.text = ""

func _wire_tool_notice() -> void:
	if _tools == null or not _tools.has_signal(&"notice"):
		return
	if not _tools.is_connected(&"notice", _on_tool_notice):
		_tools.connect(&"notice", _on_tool_notice)

func _on_tool_notice(text: String) -> void:
	if not visible:
		return
	_flash_note(text)

# ---------------------------------------------------------------- 刷新
func refresh_stats() -> void:
	_refresh_stats()

func refresh() -> void:
	if _hp_value == null or _bag_grid == null:
		return
	_tools = _menu.get_tools()
	_inventory = _menu.get_inventory()
	_survival = _menu.get_survival()
	_wire_tool_notice()
	_refresh_equipment()
	_refresh_bag_capacity()
	_refresh_bag_slot()
	_rebuild_bag_tabs()
	_rebuild_bag()
	_refresh_bag_detail()
	_refresh_stats()

## 状态栏刷新（0.12s 轮询与外部手动刷新共用）
func _refresh_stats() -> void:
	if _hp_value == null or _survival == null:
		return
	var hp := clampf(float(_survival.get("hp")), 0.0, STAT_MAX)
	var hu := clampf(float(_survival.get("hunger")), 0.0, STAT_MAX)
	var th := clampf(float(_survival.get("thirst")), 0.0, STAT_MAX)
	# 体温：真实摄氏度。低于 34 / 高于 39.5 时读数转危险色。
	var wa := clampf(float(_survival.get("warmth")), 22.0, 43.0)
	_hp_value.text = "%d" % int(round(hp))
	_hunger_value.text = "%d" % int(round(hu))
	_thirst_value.text = "%d" % int(round(th))
	_warmth_value.text = "%.1f℃" % wa
	var danger := wa < WARMTH_WARN_LO or wa > WARMTH_WARN_HI
	_warmth_value.add_theme_color_override("font_color",
		WARMTH_DANGER if danger else UITheme.WARMTH)
	_hp_fill.size.x = STAT_BAR_W * hp / STAT_MAX
	_hunger_fill.size.x = STAT_BAR_W * hu / STAT_MAX
	_thirst_fill.size.x = STAT_BAR_W * th / STAT_MAX
	if _warmth_thermo != null:
		_warmth_thermo.call("set_temperature", wa)

## 手持 + 护甲汇总 + 预览身上的几何
func _refresh_equipment() -> void:
	if _hand_name == null:
		return
	var equipped := ""
	if _tools != null:
		equipped = String(_tools.get("equipped"))
	if equipped == "":
		UIWidgets.set_icon(_hand_icon, "", Vector2(36, 36))
		_hand_icon.modulate = Color(1, 1, 1, 0.55)
		_hand_name.text = "空手"
		_hand_sub.text = "基础伤害"
		_hand_value.text = "1.0"
		_hand_value.add_theme_color_override("font_color", UITheme.MUTED)
	else:
		var d := ItemDB.get_item(equipped)
		var td := _tools.call("tool_def", equipped) as Dictionary
		UIWidgets.set_icon(_hand_icon, equipped, Vector2(36, 36))
		_hand_icon.modulate = Color.WHITE
		_hand_name.text = String(d.get("name", equipped))
		_hand_value.text = "%.1f" % float(td.get("damage", 0.0))
		_hand_value.add_theme_color_override("font_color", UITheme.TEXT)
		var sub := "手持工具"
		if equipped == "torch":
			sub = "照明 · 夜间视野"
		elif td.has("mine"):
			sub = "采矿 %.1f×" % float(td.get("mine", 0.0))
		elif td.has("reach"):
			sub = "近战 · 距离 %.1f m" % float(td.get("reach", 3.2))
		elif td.has("chop"):
			sub = "砍树 %.1f×" % float(td.get("chop", 1.0))
		_hand_sub.text = sub
	_refresh_armor()
	_rebuild_preview_gear()

## 容量 chip：基础 20 常驻，行囊/大行囊提供差额。
func _refresh_bag_capacity() -> void:
	if _pack_name == null:
		return
	var total := _bag_capacity()
	var base := BASE_BAG_CAPACITY
	if _tools != null and _tools.has_method("bag_capacity_base"):
		base = int(_tools.call("bag_capacity_base"))
	var pack := ""
	if _tools != null and _tools.has_method("equipped_backpack"):
		pack = String(_tools.call("equipped_backpack"))
	var bonus := maxi(0, total - base)
	if pack == "":
		UIWidgets.set_icon(_pack_icon, "backpack", Vector2(20, 20))
		_fit_icon_holder(_pack_icon, 20)
		_pack_icon.modulate = Color(1, 1, 1, 0.50)
		_pack_name.text = "无行囊"
		_pack_name.add_theme_color_override("font_color", UITheme.MUTED)
	else:
		UIWidgets.set_icon(_pack_icon, pack, Vector2(20, 20))
		_fit_icon_holder(_pack_icon, 20)
		_pack_icon.modulate = Color.WHITE
		_pack_name.text = "%s +%d" % [ItemDB.item_name(pack), bonus]
		_pack_name.add_theme_color_override("font_color", UITheme.NOTE)
	_pack_total.text = str(total)
	_pack_total.add_theme_color_override("font_color", UITheme.TEXT if pack != "" else UITheme.MUTED)

	# 分段容量尺：左段基础、右段行囊加成
	var track_w := 208.0
	var denom := maxf(1.0, float(total))
	var base_w := track_w * float(mini(base, total)) / denom
	_cap_base_fill.position = Vector2.ZERO
	_cap_base_fill.size = Vector2(base_w, 4)
	_cap_bonus_fill.position = Vector2(base_w, 0)
	_cap_bonus_fill.size = Vector2(maxf(0.0, track_w - base_w), 4)
	_cap_bonus_fill.visible = bonus > 0
	_cap_split.position = Vector2(base_w, 0)
	_cap_split.visible = bonus > 0

func _fit_icon_holder(holder: Control, sz: float) -> void:
	for c in holder.get_children():
		if c is Control:
			(c as Control).custom_minimum_size = Vector2.ZERO
			(c as Control).size = Vector2(sz, sz)

## 七个着装槽：有甲贴图、无甲留剪影（七位都有真实装备数据）。
func _refresh_armor() -> void:
	if _armor_cells.is_empty():
		return
	var total := 0.0
	var red := 0.0
	if _tools != null and _tools.has_method("armor_total"):
		total = float(_tools.call("armor_total"))
		red = float(_tools.call("armor_reduction"))
	var worn := 0
	var tiers := {}
	for slot in ARMOR_ORDER:
		var id := ""
		if _tools != null and _tools.has_method("armor_piece"):
			id = String(_tools.call("armor_piece", slot))
		if id != "":
			worn += 1
			tiers[String(id).split("_")[0]] = true
		var b: Button = _armor_cells.get(slot, null)
		var holder: Control = _armor_icons.get(slot, null)
		if b != null:
			_style_armor_slot(b, id != "")
			var slot_name := String(SLOT_LABELS.get(slot, slot))
			if id == "":
				b.tooltip_text = "%s位 · 空置" % slot_name
			else:
				b.tooltip_text = "%s位 · %s" % [slot_name, ItemDB.item_name(id)]
		if holder == null:
			continue
		for c in holder.get_children():
			holder.remove_child(c)
			c.queue_free()
		var cell := _armor_icon(String(ARMOR_TPL.get(slot, "generic")), id, ARMOR_SLOT, 8.0)
		holder.add_child(cell)

	_armor_total.text = "%.1f" % total
	_armor_red.text = "%d%%" % int(round(red * 100.0))
	_armor_total.add_theme_color_override("font_color", UITheme.TEXT if total > 0.0 else UITheme.MUTED)
	_armor_red.add_theme_color_override("font_color", UITheme.GOLD if total > 0.0 else UITheme.MUTED)
	_wear_line.text = "着装 %d 位" % worn

	var set_name := ""
	var keys := tiers.keys()
	if keys.size() == 1:
		set_name = String(ARMOR_SET_NAMES.get(String(keys[0]), ""))
	if set_name != "":
		_armor_set.text = "%s套" % set_name
	else:
		_armor_set.text = "混搭" if worn > 0 else "未成套"
	_armor_set.add_theme_color_override("font_color",
			UITheme.GOLD_DIM if set_name != "" else UITheme.MUTED)

	var bonus := 0.0
	if set_name != "" and _tools != null and _tools.has_method("armor_set_bonus"):
		bonus = float(_tools.call("armor_set_bonus"))
	var legacy := false
	if set_name != "" and _tools != null and _tools.has_method("armor_set_legacy"):
		legacy = bool(_tools.call("armor_set_legacy"))
	if bonus > 0.0:
		_armor_bonus.text = "套装加成 +%.1f 护甲%s" % [bonus, "（旧档整套）" if legacy else ""]
		_armor_bonus.add_theme_color_override("font_color", UITheme.GOLD_DIM)
	else:
		_armor_bonus.text = "七位同档 → 套装加成"
		_armor_bonus.add_theme_color_override("font_color", UITheme.NOTE)

	for c in _armor_pips.get_children():
		_armor_pips.remove_child(c)
		c.queue_free()
	for i in ARMOR_ORDER.size():
		var slot := String(ARMOR_ORDER[i])
		var id := ""
		if _tools != null and _tools.has_method("armor_piece"):
			id = String(_tools.call("armor_piece", slot))
		var p := Panel.new()
		p.custom_minimum_size = Vector2(10, 10)
		p.size = Vector2(10, 10)
		p.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var sb := StyleBoxFlat.new()
		sb.bg_color = UITheme.BRASS if id != "" else Color(0.145, 0.118, 0.082, 0.14)
		sb.border_color = Color(UITheme.BRASS.r, UITheme.BRASS.g, UITheme.BRASS.b, 0.55) \
				if id != "" else Color(0.145, 0.118, 0.082, 0.22)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(0)
		p.add_theme_stylebox_override("panel", sb)
		_armor_pips.add_child(p)

## 护甲小图标：有实物且资源存在就贴图，否则用程序剪影（id 空 = 灰剪影）。
func _armor_icon(tpl: String, id: String, cell := 72.0, pad := 8.0) -> Control:
	var box := Control.new()
	box.size = Vector2(cell, cell)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var inner := cell - pad * 2.0
	var path := ItemDB.icon_path(id) if id != "" else ""
	if path != "":
		var tr := TextureRect.new()
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.position = Vector2(pad, pad)
		tr.size = Vector2(inner, inner)
		tr.texture = load(path) as Texture2D
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(tr)
		return box
	var ii := ItemIcon.new()
	var pal: Array = []
	if id != "":
		pal = ItemDB.get_item(id).get("palette", [])
	ii.setup(tpl, pal)
	ii.position = Vector2(pad, pad)
	ii.size = Vector2(inner, inner)
	box.add_child(ii)
	if id == "":
		ii.modulate = Color(1, 1, 1, 0.55)
	return box

## 状态行图标：与底栏/状态栏同源（同一套剪影画的彩色抠图）。
func _section_icon(parent: Control, pos: Vector2, sz: float, file: String) -> TextureRect:
	var ic := TextureRect.new()
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.size = Vector2(sz, sz)
	ic.position = pos
	var p3 := "res://assets/ui/stat3d/glyph_%s.png" % file
	ic.texture = load(p3 if ResourceLoader.exists(p3)
			else "res://assets/icons/stat_icon/%s.png" % file) as Texture2D
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(ic)
	return ic

# ---------------------------------------------------------------- 3D 预览
## 预览背景：径向渐变，中心 (0.148,0.155,0.172) → 边缘 (0.050,0.053,0.060)
func _portrait_bg() -> GradientTexture2D:
	var g := Gradient.new()
	g.set_color(0, Color(0.976, 0.957, 0.906, 1.0))
	g.set_color(1, Color(0.878, 0.835, 0.741, 1.0))
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.40)
	t.fill_to = Vector2(1.0, 1.0)
	t.width = 256
	t.height = 256
	return t

func _add_character_view(parent: Control, pos: Vector2, box: Vector2) -> void:
	# headless 下没有可用的 3D mesh RID；预览留空不影响数据与截图脚本。
	if DisplayServer.get_name() == "headless":
		return
	var svc := SubViewportContainer.new()
	svc.position = pos
	svc.size = box
	svc.stretch = true
	svc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(svc)
	var vp := SubViewport.new()
	vp.size = Vector2i(int(box.x), int(box.y))
	vp.transparent_bg = true
	vp.own_world_3d = true
	vp.msaa_3d = Viewport.MSAA_2X
	vp.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	svc.add_child(vp)
	var world := Node3D.new()
	world.name = "CharacterWorld"
	vp.add_child(world)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.945, 0.918, 0.855, 1.0)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.96, 0.92, 0.84)
	e.ambient_light_energy = 1.15
	env.environment = e
	world.add_child(env)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-34.0, -28.0, 0.0)
	key.light_color = Color(1.0, 0.92, 0.78)
	key.light_energy = 1.35
	key.shadow_enabled = false
	world.add_child(key)
	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-18.0, 174.0, 0.0)
	rim.light_color = Color(0.98, 0.86, 0.66)
	rim.light_energy = 0.55
	rim.shadow_enabled = false
	world.add_child(rim)
	var fill := OmniLight3D.new()
	fill.position = Vector3(1.8, 1.5, 2.2)
	fill.light_color = Color(0.86, 0.78, 0.64)
	fill.light_energy = 1.2
	fill.omni_range = 3.8
	world.add_child(fill)
	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 0.80, 4.20)
	cam.near = 0.05
	cam.far = 30.0
	cam.fov = 24.0
	cam.current = true
	world.add_child(cam)
	cam.look_at(Vector3(0.0, 0.78, 0.0), Vector3.UP)
	var model: Node3D = SIMPLE.instantiate()
	model.name = "CharacterPreview"
	world.add_child(model)
	model.position = Vector3(0, 0, 0)
	model.rotation_degrees = Vector3(0.0, 34.0, 0.0)
	if model.has_method("debug_pose"):
		model.call("debug_pose", "idle", 0.0)
	if model.has_method("set_head_look"):
		model.call("set_head_look", 0.0)
	_preview_model = model
	_rebuild_preview_gear()

## 当前穿戴的指纹：换了甲/主手/行囊就重建，不用每帧重挂。
func _gear_signature() -> String:
	var s := ""
	if _tools != null:
		s = String(_tools.get("equipped"))
		if _tools.has_method("armor_piece"):
			for slot in ARMOR_ORDER:
				s += "|" + String(_tools.call("armor_piece", slot))
		if _tools.has_method("has_tool"):
			for id in ["big_backpack", "backpack", "waterskin", "clay_pot"]:
				if bool(_tools.call("has_tool", id)):
					s += "|" + id
	return s

## 装备变了就重建预览身上的几何：护甲 + 行囊 + 主手工具，全部按当前实际穿戴。
func _rebuild_preview_gear() -> void:
	if _preview_model == null or _tools == null:
		return
	_gear_sig = _gear_signature()
	var native := _preview_model.has_method("apply_loadout")
	if native and _tools.has_method("armor_loadout"):
		_preview_model.call("apply_loadout", _tools.call("armor_loadout"))
	PlayerGear.build(_preview_model, _tools, {"armor": not native})

func _process(delta: float) -> void:
	if not visible or _menu == null:
		return
	_gear_tick += delta
	if _gear_tick < 0.12:
		return
	_gear_tick = 0.0
	_refresh_stats()
	if _gear_signature() != _gear_sig:
		_rebuild_preview_gear()
