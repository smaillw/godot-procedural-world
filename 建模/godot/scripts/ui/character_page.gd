# -*- coding: utf-8 -*-
## 角色页（2026-12-16 第五版「双模式」）——从操作出发：换装 / 比较 / 看套装 / 整理背包 / 看状态。
##
## 顶部装备带固定在 y 6–104，两个模式都不动：
##   8 个 80 px 槽（7 护甲 + 背包）缝 16、整带 752 宽居中（x 244–996），槽下 13 px 部位名。
##
## 特写态（I 默认）：角色大图 320×400 居中（x 460–780），左右各一块 276×400 侧栏：
##   左 = 行囊（容量分段条）+ 键位；右 = 护甲 / 减伤 / 套装 / 着装 / 主手。
##   底部九格快捷栏（64 px，点击或 1–9 换手，读 tools.CYCLE_ORDER，不新增数据），
##   最下一条 28 px 状态细线（13 标签 + 20 数值 + 2 px 条），不再放大卡。
##
## 管理态（点任意装备槽 / 点背包槽 / Tab）：角色缩成左侧 288×360 纸娃娃（同一个人物
##   SubViewport 只改 position/scale），中间 5 列 × 9 行背包格（56 px、缝 4，296×536），
##   右侧 536 宽：筛选（全部/护甲/材料/工具）+ 详情栏。点物品看物品，点装备槽看
##   「当前 vs 同类候选」的护甲值与套装差异。
##
## 约束：不用底部抽屉覆盖、不整页缩放、全页最小字 13 px；切换 0.22 s 缓动，
##   装备带与状态线不参与缩放。8 槽数据 / 背包容量 / 存档一律不动。
##   护甲仍是「拥有即自动穿最高那件」，没有卸下 API，所以护甲只做比较不做假按钮；
##   工具走真实 tools.equip()，可装备/卸下。
extends Control

const SIMPLE := preload("res://scenes/cartoon_survivor.tscn")

## 空位剪影用的程序图标模板（七位各有模板）
const ARMOR_TPL := {"head": "armor_head", "body": "armor_body", "shoulders": "armor_shoulders",
	"arms": "armor_arms", "belt": "armor_belt", "legs": "armor_legs", "feet": "armor_feet"}
## 七位顺序：头 → 肩 → 胸 → 臂 → 腰 → 腿 → 脚
const ARMOR_ORDER := ["head", "shoulders", "body", "arms", "belt", "legs", "feet"]
## 顶部装备带顺序：七护甲 + 背包槽（第 8 位）
const BELT_ORDER := ["head", "shoulders", "body", "arms", "belt", "legs", "feet", "bag"]
const SLOT_NAMES := {"head": "头", "shoulders": "肩", "body": "胸", "arms": "臂",
	"belt": "腰", "legs": "腿", "feet": "脚", "bag": "背包"}
const ARMOR_SET_NAMES := {"straw": "草编", "hide": "兽皮", "iron": "铁鳞", "obsidian": "黑曜石"}

## ---- 顶部装备带（固定，不参与任何缩放）----
const BELT_SLOT := 80.0
const BELT_GAP := 16.0
const BELT_COUNT := 8
const BELT_W := BELT_COUNT * BELT_SLOT + (BELT_COUNT - 1) * BELT_GAP
const BELT_X := (1240.0 - BELT_W) * 0.5
const BELT_Y := 6.0
const BELT_NAME_Y := 88.0
const BELT_H := 108.0

## ---- 特写态 ----
const BIG_POS := Vector2(460, 132)
const BIG_SIZE := Vector2(320, 400)
const SIDE_W := 276.0
const SIDE_LEFT_X := 24.0
const SIDE_RIGHT_X := 940.0
const SIDE_Y := 132.0
const SIDE_H := 400.0
const HOTBAR_CELL := 64.0
const HOTBAR_GAP := 8.0
const HOTBAR_Y := 560.0
const HOTBAR_FALLBACK := ["stone_axe", "iron_axe", "stone_pickaxe", "iron_pickaxe",
	"obsidian_pickaxe", "spear", "iron_spear", "obsidian_spear", "torch"]

## ---- 管理态 ----
const DOLL_SCALE := 0.9
const DOLL_POS := Vector2(24, 132)
const BAG_SLOT := 56.0
const BAG_COLS := 5
const BAG_ROWS := 9
const BAG_GAP := 4.0
const BAG_CAP_MAX := BAG_COLS * BAG_ROWS
const BAG_GRID_W := BAG_COLS * BAG_SLOT + (BAG_COLS - 1) * BAG_GAP
const BAG_GRID_H := BAG_ROWS * BAG_SLOT + (BAG_ROWS - 1) * BAG_GAP
const BAG_GRID_POS := Vector2(360, 116)
const RIGHT_X := 680.0
const RIGHT_W := 536.0
const FILTER_Y := 116.0
const FILTER_H := 28.0
const DETAIL_Y := 152.0
const DETAIL_H := 500.0
const BAG_CAP_SMALL := 30
const BAG_CAP_BIG := 45
const BAG_CATS := [
	{"id": "all", "name": "全部"},
	{"id": "armor", "name": "护甲"},
	{"id": "material", "name": "材料"},
	{"id": "tool", "name": "工具"},
]

## ---- 状态细线（两个模式同一位置、同一字号）----
const STAT_Y := 656.0
const STAT_H := 28.0
const STAT_W := 298.0
const STAT_X0 := 24.0
const STAT_MAX := 100.0
const WARMTH_MIN := 22.0
const WARMTH_MAX := 43.0
const WARMTH_WARN_LO := 34.0
const WARMTH_WARN_HI := 39.5
const WARMTH_DANGER := Color(0.749, 0.310, 0.098)

const NOTE_Y := 688.0
const BASE_BAG_CAPACITY := 20

var _menu: Node
var _inventory: Node
var _tools: Node
var _survival: Node

# ---- 装备带 ----
var _belt: Control
var _armor_cells := {}
var _armor_icons := {}
var _belt_names := {}
var _belt_badges := {}
var _bag_cell: Button
var _bag_cell_icon: Control
var _bag_name: Label

# ---- 人物 ----
var _portrait: Control
var _preview_model: Node3D = null
var _gear_tick := 0.0
var _gear_sig := ""

# ---- 特写态侧栏 ----
var _side_left: Control
var _side_right: Control
var _pack_blocks: Array = []
var _armor_total: Label
var _armor_red: Label
var _armor_set: Label
var _armor_bonus: Label
var _wear_line: Label
var _set_pips: Array = []
var _hotbar: Control
var _hotbar_cells: Array = []

# ---- 状态细线 ----
var _stats: Control
var _stat_rows: Array = []
var _stat_low_flags := {}

# ---- 管理态 ----
var _manage: Control
var _manage_mode := false
var _mode_tween: Tween
var _grid: GridContainer
var _filter_chips := {}
var _bag_filter := "all"
var _detail_body: Control
var _selected_slot := ""
var _selected_item := ""
var _left_pack: Dictionary = {}
var _manage_wear: Label
var _manage_hint: Label

# ---- 提示 ----
var _note: Label
var _note_timer: Timer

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
	_build_belt()
	_build_portrait()
	_build_sides()
	_build_hotbar()
	_build_stats()
	_build_manage()
	_build_note()
	_apply_mode(false, true)

# ---------------------------------------------------------------- 顶部装备带
func _build_belt() -> void:
	_belt = Control.new()
	_belt.name = "GearBelt"
	_belt.position = Vector2.ZERO
	_belt.size = Vector2(1240, BELT_H)
	_belt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_belt)

	var band := Panel.new()
	band.name = "Band"
	band.position = Vector2.ZERO
	band.size = Vector2(1240, BELT_H)
	band.mouse_filter = Control.MOUSE_FILTER_IGNORE
	band.add_theme_stylebox_override("panel",
			UITheme.flat(UITheme.PAPER_2, Color(0, 0, 0, 0), 0, 0))
	_belt.add_child(band)
	UITheme.add_grain(band, Rect2(Vector2.ZERO, Vector2(1240, BELT_H)), UITheme.GRAIN_ALPHA * 0.7)
	UITheme.make_rule(band, Vector2(0, BELT_H - 1), Vector2(1240, 1), UITheme.RULE_INK)

	for i in BELT_ORDER.size():
		var key := String(BELT_ORDER[i])
		var pos := Vector2(BELT_X + float(i) * (BELT_SLOT + BELT_GAP), BELT_Y)
		var b := Button.new()
		b.name = "Slot_" + key
		b.position = pos
		b.size = Vector2(BELT_SLOT, BELT_SLOT)
		b.focus_mode = Control.FOCUS_NONE
		b.mouse_filter = Control.MOUSE_FILTER_PASS
		_belt.add_child(b)
		var holder := Control.new()
		holder.name = "Icon"
		holder.position = Vector2.ZERO
		holder.size = Vector2(BELT_SLOT, BELT_SLOT)
		holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(holder)
		# 右下角 34×22 角标：护甲值 / 空 / 背包容量。半透明纸底，不挡图标主体。
		var badge := Panel.new()
		badge.name = "Badge"
		badge.position = Vector2(BELT_SLOT - 37.0, BELT_SLOT - 25.0)
		badge.size = Vector2(34, 22)
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(badge)
		var bl := UITheme.place_label(badge, "", Vector2(0, 1), Vector2(34, 20), 13,
				UITheme.INK_SOFT, false, HORIZONTAL_ALIGNMENT_CENTER)
		bl.name = "Text"
		_belt_badges[key] = {"panel": badge, "label": bl}
		# 13 px 部位名：带子下面一行，八格等宽等距。
		var nm := UITheme.place_label(_belt, String(SLOT_NAMES.get(key, key)),
				Vector2(pos.x, BELT_NAME_Y), Vector2(BELT_SLOT, 16), 13, UITheme.INK_MUTED,
				false, HORIZONTAL_ALIGNMENT_CENTER)
		_belt_names[key] = nm
		if key == "bag":
			_bag_cell = b
			_bag_cell_icon = holder
			_bag_cell.pressed.connect(_on_bag_slot_pressed)
		else:
			_armor_cells[key] = b
			_armor_icons[key] = holder
			b.pressed.connect(_on_slot_pressed.bind(key))

func _on_slot_pressed(slot: String) -> void:
	select_slot(slot)
	if not _manage_mode:
		set_manage(true)

func _on_bag_slot_pressed() -> void:
	if _manage_mode:
		set_manage(false)
		return
	set_filter("all")
	set_manage(true)

## 槽位样式：穿着的槽 = 浅纸 + 该档位色细环；空位 = 压暗纸；选中 = 2 px 铜框。
func _style_belt_slot(b: Button, filled: bool, selected: bool,
		tint := Color(0, 0, 0, 0)) -> void:
	var bg := UITheme.PAPER_2 if filled else UITheme.PAPER_DEEP
	var edge := tint if filled and tint.a > 0.0 \
			else Color(UITheme.INK.r, UITheme.INK.g, UITheme.INK.b, 0.18)
	if filled and tint.a <= 0.0:
		edge = Color(UITheme.BRASS.r, UITheme.BRASS.g, UITheme.BRASS.b, 0.72)
	if selected:
		bg = UITheme.BRASS_WASH.lerp(UITheme.PAPER_2, 0.55) if filled else UITheme.PAPER_3
		edge = UITheme.BRASS
	var normal := UITheme.flat(bg, edge, UITheme.RADIUS_SM, 2 if selected else 1)
	var hover := UITheme.flat(bg.darkened(0.04), UITheme.BRASS, UITheme.RADIUS_SM, 1)
	for sb in [normal, hover]:
		(sb as StyleBoxFlat).content_margin_left = 0.0
		(sb as StyleBoxFlat).content_margin_right = 0.0
		(sb as StyleBoxFlat).content_margin_top = 0.0
		(sb as StyleBoxFlat).content_margin_bottom = 0.0
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", hover)

## 角标：半透明纸底 + 1 px 边，右下角一块，不挡图标主体。
func _set_belt_badge(key: String, text: String, edge: Color, text_color: Color) -> void:
	var d: Dictionary = _belt_badges.get(key, {})
	if d.is_empty():
		return
	var p: Panel = d["panel"]
	var l: Label = d["label"]
	l.text = text
	l.add_theme_color_override("font_color", text_color)
	var bg := Color(UITheme.PAPER_2.r, UITheme.PAPER_2.g, UITheme.PAPER_2.b, 0.93)
	p.add_theme_stylebox_override("panel", UITheme.flat(bg, edge, 2, 1))

## 八个槽只读 tools 的真实状态：护甲七位 + 背包一位。
func _refresh_belt() -> void:
	if _armor_cells.is_empty():
		return
	for slot in ARMOR_ORDER:
		var id := ""
		if _tools != null and _tools.has_method("armor_piece"):
			id = String(_tools.call("armor_piece", slot))
		var b: Button = _armor_cells.get(slot, null)
		if b == null:
			continue
		var tint := _tier_color(id) if id != "" else Color(0, 0, 0, 0)
		_style_belt_slot(b, id != "", _selected_slot == slot, tint)
		if id == "":
			_set_belt_badge(slot, "空", Color(UITheme.INK.r, UITheme.INK.g, UITheme.INK.b, 0.16),
					UITheme.INK_FAINT)
		else:
			_set_belt_badge(slot, "+%.1f" % _armor_value(id), tint, tint)
		var nm: Label = _belt_names.get(slot, null)
		if nm != null:
			nm.add_theme_color_override("font_color",
					UITheme.INK_MUTED if id == "" else UITheme.INK)
		b.tooltip_text = "%s位 · %s" % [String(SLOT_NAMES.get(slot, slot)),
				"空置" if id == "" else ItemDB.item_name(id)]
		var holder: Control = _armor_icons.get(slot, null)
		if holder == null:
			continue
		for c in holder.get_children():
			holder.remove_child(c)
			c.queue_free()
		holder.add_child(_armor_icon(String(ARMOR_TPL.get(slot, "generic")), id, BELT_SLOT, 9.0))
	_refresh_bag_slot()

## 第 8 槽：行囊（拥有即最档）。点击进/出管理态，不再拉抽屉。
func _refresh_bag_slot() -> void:
	if _bag_cell == null:
		return
	var id := ""
	if _tools != null and _tools.has_method("equipped_backpack"):
		id = String(_tools.call("equipped_backpack"))
	var cap := _bag_capacity()
	_style_belt_slot(_bag_cell, id != "", false,
			UITheme.BRASS if id != "" else Color(0, 0, 0, 0))
	_set_belt_badge("bag", str(cap), UITheme.BRASS if id != "" else
			Color(UITheme.INK.r, UITheme.INK.g, UITheme.INK.b, 0.16),
			UITheme.BRASS if id != "" else UITheme.INK_FAINT)
	for c in _bag_cell_icon.get_children():
		_bag_cell_icon.remove_child(c)
		c.queue_free()
	if id == "":
		var g := UIGlyph.new()
		g.size = Vector2(34, 34)
		g.position = Vector2((BELT_SLOT - 34.0) * 0.5, (BELT_SLOT - 34.0) * 0.5)
		g.modulate = Color(1, 1, 1, 0.55)
		g.setup(UIGlyph.KIND_BAG, UITheme.INK_FAINT)
		_bag_cell_icon.add_child(g)
	else:
		_bag_cell_icon.add_child(_armor_icon("backpack", id, BELT_SLOT, 9.0))
	var nm: Label = _belt_names.get("bag", null)
	if nm != null:
		nm.add_theme_color_override("font_color",
				UITheme.INK_MUTED if id == "" else UITheme.INK)
	_bag_cell.tooltip_text = ("背包位 · 未装备（容量 %d 格）\n点击整理背包" % cap) if id == "" \
			else ("背包位 · %s（容量 %d 格）\n点击整理背包" % [ItemDB.item_name(id), cap])

# ---------------------------------------------------------------- 人物
## 同一个 SubViewport 只改 position / scale：特写态 320×400 居中，管理态 0.9 → 288×360。
func _build_portrait() -> void:
	_portrait = Control.new()
	_portrait.name = "Portrait"
	_portrait.position = BIG_POS
	_portrait.size = BIG_SIZE
	_portrait.pivot_offset = Vector2.ZERO
	_portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_portrait)

	var frame := TextureRect.new()
	frame.position = Vector2.ZERO
	frame.size = BIG_SIZE
	frame.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	frame.stretch_mode = TextureRect.STRETCH_SCALE
	frame.texture = _portrait_bg()
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_portrait.add_child(frame)
	var plate := Panel.new()
	plate.position = Vector2.ZERO
	plate.size = BIG_SIZE
	plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	plate.add_theme_stylebox_override("panel",
			UITheme.flat(Color(0, 0, 0, 0),
					Color(UITheme.INK.r, UITheme.INK.g, UITheme.INK.b, 0.14), 0, 1))
	_portrait.add_child(plate)
	_add_character_view(_portrait, Vector2.ZERO, BIG_SIZE)

# ---------------------------------------------------------------- 特写态侧栏
func _build_sides() -> void:
	_side_left = _make_side(SIDE_LEFT_X, "行囊")
	_build_pack_block(_side_left, Vector2(16, 44), 244.0, true)

	_side_right = _make_side(SIDE_RIGHT_X, "护甲总览")
	UITheme.place_label(_side_right, "护甲", Vector2(16, 48), Vector2(60, 18), 13, UITheme.MUTED)
	_armor_total = UITheme.place_label(_side_right, "0.0", Vector2(16, 64), Vector2(200, 44),
			36, UITheme.MUTED)
	UITheme.place_label(_side_right, "减伤", Vector2(16, 114), Vector2(60, 18), 13, UITheme.MUTED)
	_armor_red = UITheme.place_label(_side_right, "0%", Vector2(16, 132), Vector2(200, 28),
			20, UITheme.MUTED)
	UITheme.make_rule(_side_right, Vector2(16, 170), Vector2(244, 1), UITheme.RULE_INK)
	UITheme.place_label(_side_right, "套装", Vector2(16, 182), Vector2(60, 18), 13, UITheme.MUTED)
	_armor_set = UITheme.place_label(_side_right, "未成套", Vector2(16, 200), Vector2(244, 24),
			20, UITheme.MUTED)
	_armor_bonus = UITheme.place_label(_side_right, "", Vector2(16, 226), Vector2(244, 18),
			13, UITheme.NOTE)
	_wear_line = UITheme.place_label(_side_right, "0/7 · 差 7 件", Vector2(16, 330),
			Vector2(244, 22), 16, UITheme.TEXT)
	UITheme.make_rule(_side_right, Vector2(16, 278), Vector2(244, 1), UITheme.RULE_INK)
	UITheme.place_label(_side_right, "套装进度", Vector2(16, 290), Vector2(120, 18), 13,
			UITheme.MUTED)
	# 七位 pips：穿上的位用该档位色，空位是压暗纸；每片带 tooltip。
	for i in ARMOR_ORDER.size():
		var pip := Panel.new()
		pip.name = "Pip_" + String(ARMOR_ORDER[i])
		pip.position = Vector2(16 + float(i) * 34.0, 312)
		pip.size = Vector2(28, 8)
		pip.mouse_filter = Control.MOUSE_FILTER_PASS
		pip.add_theme_stylebox_override("panel",
				UITheme.flat(UITheme.PAPER_3, Color(0, 0, 0, 0), 1, 0))
		_side_right.add_child(pip)
		_set_pips.append(pip)
	_armor_bonus = UITheme.place_label(_side_right, "", Vector2(16, 356), Vector2(244, 18),
			13, UITheme.NOTE)

## 一块 276×400 的侧栏：栏头 + 一道墨线。
func _make_side(x: float, title: String) -> Control:
	var c := Control.new()
	c.name = "Side_" + title
	c.position = Vector2(x, SIDE_Y)
	c.size = Vector2(SIDE_W, SIDE_H)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(c)
	var card := Panel.new()
	card.position = Vector2.ZERO
	card.size = Vector2(SIDE_W, SIDE_H)
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_theme_stylebox_override("panel", UITheme.flat(UITheme.PAPER_2,
			Color(UITheme.INK.r, UITheme.INK.g, UITheme.INK.b, 0.12), UITheme.RADIUS_SM, 1))
	c.add_child(card)
	UITheme.add_grain(card, Rect2(Vector2.ZERO, Vector2(SIDE_W, SIDE_H)), UITheme.GRAIN_ALPHA * 0.7)
	UITheme.place_label(c, title, Vector2(16, 12), Vector2(180, 20), 13, UITheme.MUTED)
	UITheme.make_rule(c, Vector2(16, 36), Vector2(244, 1), UITheme.RULE_INK)
	return c

## 行囊块：图标 + 名称 + 已装/容量 + 4 px 分段条（基础一段、行囊加成一段）。
func _build_pack_block(parent: Control, pos: Vector2, w: float, hints: bool) -> void:
	var d := {}
	var icon := Control.new()
	icon.position = pos + Vector2(0, 0)
	icon.size = Vector2(22, 22)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(icon)
	var name := UITheme.place_label(parent, "", pos + Vector2(30, -2), Vector2(w - 30, 22),
			16, UITheme.TEXT)
	var total := UITheme.place_label(parent, "", pos + Vector2(0, 26), Vector2(w, 22),
			16, UITheme.TEXT)
	var track := Panel.new()
	track.position = pos + Vector2(0, 54)
	track.size = Vector2(w, 4)
	track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	track.add_theme_stylebox_override("panel", UITheme.track_style())
	parent.add_child(track)
	var base := Panel.new()
	base.position = Vector2.ZERO
	base.size = Vector2(w, 4)
	base.mouse_filter = Control.MOUSE_FILTER_IGNORE
	base.add_theme_stylebox_override("panel",
			_bar_style(Color(0.435, 0.384, 0.294, 0.55), Color(0.145, 0.118, 0.082, 0.20)))
	track.add_child(base)
	var bonus := Panel.new()
	bonus.position = Vector2.ZERO
	bonus.size = Vector2(0, 4)
	bonus.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bonus.add_theme_stylebox_override("panel",
			_bar_style(UITheme.BRASS, Color(0.706, 0.529, 0.220, 0.55)))
	track.add_child(bonus)
	var split := ColorRect.new()
	split.position = Vector2.ZERO
	split.size = Vector2(1, 4)
	split.color = Color(0.145, 0.118, 0.082, 0.35)
	split.mouse_filter = Control.MOUSE_FILTER_IGNORE
	track.add_child(split)
	d = {"icon": icon, "name": name, "total": total, "base": base, "bonus": bonus,
		"split": split, "w": w}
	if hints:
		UITheme.place_label(parent, "键位", pos + Vector2(0, 88), Vector2(80, 18), 13,
				UITheme.MUTED)
		UITheme.make_rule(parent, pos + Vector2(0, 108), Vector2(244, 1), UITheme.RULE_INK)
		var ky := pos.y + 120.0
		for pair in [["I", "收起角色页"], ["Tab", "整理背包"], ["J", "图鉴"], ["Esc", "关闭"]]:
			var h := UIWidgets.key_hints([pair])
			h.position = Vector2(pos.x, ky)
			parent.add_child(h)
			ky += 30.0
	_pack_blocks.append(d)

func _refresh_pack_blocks() -> void:
	var used := _bag_total()
	var cap := _bag_capacity()
	var base := BASE_BAG_CAPACITY
	if _tools != null and _tools.has_method("bag_capacity_base"):
		base = int(_tools.call("bag_capacity_base"))
	var pack := ""
	if _tools != null and _tools.has_method("equipped_backpack"):
		pack = String(_tools.call("equipped_backpack"))
	var denom := maxf(1.0, float(maxi(cap, 1)))
	for d_v in _pack_blocks:
		var d: Dictionary = d_v
		var icon: Control = d["icon"]
		UIWidgets.set_icon(icon, "backpack", Vector2(22, 22))
		icon.modulate = Color.WHITE if pack != "" else Color(1, 1, 1, 0.50)
		var name: Label = d["name"]
		name.text = "未装备" if pack == "" else ItemDB.item_name(pack)
		name.add_theme_color_override("font_color",
				UITheme.MUTED if pack == "" else UITheme.TEXT)
		var total: Label = d["total"]
		total.text = "%d/%d 格" % [used, cap]
		var w := float(d["w"])
		var base_w := w * float(mini(base, cap)) / denom
		var base_fill: Panel = d["base"]
		base_fill.size = Vector2(base_w, 4)
		var bonus_fill: Panel = d["bonus"]
		bonus_fill.position = Vector2(base_w, 0)
		bonus_fill.size = Vector2(maxf(0.0, w - base_w), 4)
		bonus_fill.visible = cap > base
		var split: ColorRect = d["split"]
		split.position = Vector2(base_w, 0)
		split.visible = cap > base

# ---------------------------------------------------------------- 快捷栏
## 九格现有工具（tools.CYCLE_ORDER，与 HUD 底栏同源）；点击或 1–9 换手，不新增数据。
func _build_hotbar() -> void:
	_hotbar = Control.new()
	_hotbar.name = "Hotbar"
	_hotbar.position = Vector2.ZERO
	_hotbar.size = Vector2(1240, 720)
	_hotbar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_hotbar)

	var n := HOTBAR_FALLBACK.size()
	var total := float(n) * HOTBAR_CELL + float(n - 1) * HOTBAR_GAP
	var x0 := (1240.0 - total) * 0.5
	UITheme.place_label(_hotbar, "快捷栏", Vector2(24, HOTBAR_Y + 6), Vector2(140, 18), 13,
			UITheme.MUTED)
	UITheme.place_label(_hotbar, "点击 / 1–9 换手", Vector2(24, HOTBAR_Y + 28),
			Vector2(200, 18), 13, UITheme.FAINT)
	UITheme.place_label(_hotbar, "Tab 整理背包", Vector2(SIDE_RIGHT_X, HOTBAR_Y + 6),
			Vector2(276, 18), 13, UITheme.MUTED, false, HORIZONTAL_ALIGNMENT_RIGHT)
	var order := _belt_order()
	for i in order.size():
		var id := String(order[i])
		var b := Button.new()
		b.name = "Quick_" + id
		b.position = Vector2(x0 + float(i) * (HOTBAR_CELL + HOTBAR_GAP), HOTBAR_Y)
		b.size = Vector2(HOTBAR_CELL, HOTBAR_CELL)
		b.focus_mode = Control.FOCUS_NONE
		b.mouse_filter = Control.MOUSE_FILTER_PASS
		b.tooltip_text = "%s  [%s]\n点击换到手上" % [ItemDB.item_name(id),
				String(UIWidgets.HOTKEY.get(id, "-"))]
		b.pressed.connect(_on_hotbar_pressed.bind(id))
		_hotbar.add_child(b)
		var icon := UIWidgets.icon_node(id, Vector2(46, 46))
		icon.position = Vector2(9, 9)
		b.add_child(icon)
		var key := UITheme.make_label(String(UIWidgets.HOTKEY.get(id, "")), UITheme.FS_TINY,
				UITheme.INK_MUTED)
		key.position = Vector2(6, 2)
		key.size = Vector2(20, 16)
		b.add_child(key)
		_hotbar_cells.append({"btn": b, "icon": icon, "id": id})

func _on_hotbar_pressed(id: String) -> void:
	if _tools == null or not _tools.has_method("equip"):
		return
	var owned := bool(_tools.call("has_tool", id)) if _tools.has_method("has_tool") else false
	if not owned:
		_flash_note("还没做出%s" % ItemDB.item_name(id))
		return
	if String(_tools.get("equipped")) == id:
		_tools.call("equip", "")
		_flash_note("已空手")
		return
	_tools.call("equip", id)
	_flash_note("换到手上：%s" % ItemDB.item_name(id))

func _belt_order() -> Array:
	if _tools != null and is_instance_valid(_tools) and _tools.get_script() != null:
		var m: Dictionary = _tools.get_script().get_script_constant_map()
		var v = m.get("CYCLE_ORDER", null)
		if v is Array and not (v as Array).is_empty():
			return v
	return HOTBAR_FALLBACK

func _refresh_hotbar() -> void:
	if _hotbar_cells.is_empty():
		return
	var equipped := ""
	if _tools != null:
		equipped = String(_tools.get("equipped"))
	for e in _hotbar_cells:
		var id := String(e["id"])
		var owned := true
		if _tools != null and _tools.has_method("has_tool"):
			owned = bool(_tools.call("has_tool", id))
		var on := id == equipped
		var b: Button = e["btn"]
		var icon: Control = e["icon"]
		icon.modulate = Color.WHITE if owned else Color(1, 1, 1, 0.38)
		var bg := UITheme.PAPER_2 if owned else UITheme.PAPER_3
		var edge := Color(UITheme.BRASS.r, UITheme.BRASS.g, UITheme.BRASS.b, 0.9) if on \
				else Color(UITheme.INK.r, UITheme.INK.g, UITheme.INK.b, 0.16)
		b.add_theme_stylebox_override("normal",
				UITheme.flat(bg, edge, UITheme.RADIUS_SM, 2 if on else 1))
		b.add_theme_stylebox_override("hover",
				UITheme.flat(bg.darkened(0.03), UITheme.BRASS, UITheme.RADIUS_SM, 1))
		b.add_theme_stylebox_override("pressed", b.get_theme_stylebox("hover"))

# ---------------------------------------------------------------- 状态细线
## 一条 28 px 高、四等分的细线：18 px 图标 + 13 标签 + 20 数值 + 2 px 状态色条。
func _build_stats() -> void:
	_stats = Control.new()
	_stats.name = "StatLine"
	_stats.position = Vector2.ZERO
	_stats.size = Vector2(1240, 720)
	_stats.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_stats)
	UITheme.make_rule(_stats, Vector2(24, STAT_Y - 4), Vector2(1192, 1), UITheme.RULE_INK)
	var rows := [
		{"title": "生命", "icon": "heart", "color": UITheme.HP},
		{"title": "饱食", "icon": "food", "color": UITheme.HUNGER},
		{"title": "水分", "icon": "water", "color": UITheme.THIRST},
		{"title": "体温", "icon": "thermo", "color": UITheme.WARMTH},
	]
	for i in rows.size():
		var r: Dictionary = rows[i]
		var tint := r["color"] as Color
		var col := Control.new()
		col.name = "Stat_" + String(r["title"])
		col.position = Vector2(STAT_X0 + float(i) * STAT_W, STAT_Y)
		col.size = Vector2(STAT_W, STAT_H)
		col.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_stats.add_child(col)
		if i > 0:
			UITheme.make_rule(col, Vector2(-1, 3), Vector2(1, 20), UITheme.RULE_INK)
		var icon := UIGlyph.new()
		icon.setup(String(r["icon"]), tint)
		icon.position = Vector2(0, 4)
		icon.size = Vector2(18, 18)
		col.add_child(icon)
		UITheme.place_label(col, String(r["title"]), Vector2(24, 5), Vector2(70, 18), 13,
				UITheme.INK_MUTED)
		var value := UITheme.place_label(col, "0", Vector2(STAT_W - 108, 1),
				Vector2(100, 24), 20, tint, false, HORIZONTAL_ALIGNMENT_RIGHT)
		var track := Panel.new()
		track.position = Vector2(0, STAT_H - 2)
		track.size = Vector2(STAT_W, 2)
		track.mouse_filter = Control.MOUSE_FILTER_IGNORE
		track.add_theme_stylebox_override("panel", UITheme.track_style())
		col.add_child(track)
		var fill := Panel.new()
		fill.position = Vector2.ZERO
		fill.size = Vector2(0, 2)
		fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		fill.add_theme_stylebox_override("panel", _bar_style(tint, tint.lightened(0.35)))
		track.add_child(fill)
		var e := {"title": String(r["title"]), "value": value, "track": track, "fill": fill,
			"color": tint}
		_stat_rows.append(e)
		match String(r["title"]):
			"生命":
				_hp_value = value
				_hp_fill = fill
				_hp_track = track
			"饱食":
				_hunger_value = value
				_hunger_fill = fill
				_hunger_track = track
			"水分":
				_thirst_value = value
				_thirst_fill = fill
				_thirst_track = track
			"体温":
				_warmth_value = value

# 四个读数控件（_build_stats 里按标题挂进来）
var _hp_value: Label
var _hunger_value: Label
var _thirst_value: Label
var _warmth_value: Label
var _hp_fill: Panel
var _hunger_fill: Panel
var _thirst_fill: Panel
var _hp_track: Panel
var _hunger_track: Panel
var _thirst_track: Panel

# ---------------------------------------------------------------- 管理态
func _build_manage() -> void:
	_manage = Control.new()
	_manage.name = "Manage"
	_manage.position = Vector2.ZERO
	_manage.size = Vector2(1240, 720)
	_manage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_manage)

	# 筛选：右栏顶部四片，与背包格同顶（y 116）。
	var chip_w := (RIGHT_W - 3.0 * 8.0) / 4.0
	for i in BAG_CATS.size():
		var c: Dictionary = BAG_CATS[i]
		var b := UITheme.make_button(String(c["name"]), 13)
		b.position = Vector2(RIGHT_X + float(i) * (chip_w + 8.0), FILTER_Y)
		b.size = Vector2(chip_w, FILTER_H)
		b.custom_minimum_size = Vector2(chip_w, FILTER_H)
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.pressed.connect(_on_filter_pressed.bind(String(c["id"])))
		_manage.add_child(b)
		_filter_chips[String(c["id"])] = b

	# 背包格：5 列 × 9 行、56 px、缝 4。
	_grid = GridContainer.new()
	_grid.name = "BagGrid"
	_grid.position = BAG_GRID_POS
	_grid.size = Vector2(BAG_GRID_W, BAG_GRID_H)
	_grid.columns = BAG_COLS
	_grid.add_theme_constant_override("h_separation", int(BAG_GAP))
	_grid.add_theme_constant_override("v_separation", int(BAG_GAP))
	_grid.mouse_filter = Control.MOUSE_FILTER_PASS
	_manage.add_child(_grid)

	# 详情栏：右下 536×500，选中物品 / 选中装备槽都画在这里。
	var panel := UITheme.make_panel(_manage, Vector2(RIGHT_X, DETAIL_Y),
			Vector2(RIGHT_W, DETAIL_H), UITheme.PAPER_2,
			Color(UITheme.INK.r, UITheme.INK.g, UITheme.INK.b, 0.14), UITheme.RADIUS_SM)
	panel.name = "DetailPanel"
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
	_detail_body = Control.new()
	_detail_body.name = "DetailBody"
	_detail_body.position = Vector2.ZERO
	_detail_body.size = Vector2(RIGHT_W, DETAIL_H)
	_detail_body.mouse_filter = Control.MOUSE_FILTER_PASS
	panel.add_child(_detail_body)

	# 纸娃娃下方那块：行囊 + 着装 + 一句操作提示。
	_build_pack_block(_manage, Vector2(24, 500), 264.0, false)
	_manage_wear = UITheme.place_label(_manage, "", Vector2(24, 592), Vector2(264, 20), 13,
			UITheme.MUTED)
	_manage_hint = UITheme.place_label(_manage, "点护甲槽 → 同类候选对比", Vector2(24, 614),
			Vector2(280, 20), 13, UITheme.NOTE)

func _build_note() -> void:
	_note = UITheme.place_label(self, "", Vector2(0, NOTE_Y), Vector2(1240, 24), 16,
			UITheme.BRASS, false, HORIZONTAL_ALIGNMENT_CENTER)
	_note_timer = Timer.new()
	_note_timer.one_shot = true
	_note_timer.wait_time = 2.2
	_note_timer.timeout.connect(_clear_note)
	add_child(_note_timer)

# ---------------------------------------------------------------- 模式切换
func is_manage() -> bool:
	return _manage_mode

func toggle_manage() -> void:
	set_manage(not _manage_mode)

## 0.22 s 缓动：人物大图缩成纸娃娃，背包 / 详情淡入；装备带与状态线不动。
func set_manage(on: bool, instant: bool = false) -> void:
	if _manage == null:
		return
	# 已经在同一态：只对齐一次静止状态，不重播淡入（否则点第二个槽会闪一下）。
	if _manage_mode == on:
		_apply_mode(on, true)
		return
	_manage_mode = on
	if _mode_tween != null and _mode_tween.is_valid():
		_mode_tween.kill()
	_render_detail()
	if instant:
		_apply_mode(on, true)
		return
	if on:
		_manage.visible = true
		_manage.modulate.a = 0.0
	_mode_tween = create_tween().set_parallel(true)
	_mode_tween.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	var pos := DOLL_POS if on else BIG_POS
	var sc := Vector2(DOLL_SCALE, DOLL_SCALE) if on else Vector2.ONE
	_mode_tween.tween_property(_portrait, "position", pos, 0.22)
	_mode_tween.tween_property(_portrait, "scale", sc, 0.22)
	_mode_tween.tween_property(_side_left, "modulate:a", 0.0 if on else 1.0, 0.16)
	_mode_tween.tween_property(_side_right, "modulate:a", 0.0 if on else 1.0, 0.16)
	_mode_tween.tween_property(_hotbar, "modulate:a", 0.0 if on else 1.0, 0.16)
	if on:
		_mode_tween.tween_property(_manage, "modulate:a", 1.0, 0.20).set_delay(0.05)
	else:
		_mode_tween.tween_property(_manage, "modulate:a", 0.0, 0.12)
	_mode_tween.chain().tween_callback(_finish_mode_visuals)

func _apply_mode(on: bool, instant: bool) -> void:
	_portrait.position = DOLL_POS if on else BIG_POS
	var sc := DOLL_SCALE if on else 1.0
	_portrait.scale = Vector2(sc, sc)
	_side_left.visible = not on
	_side_right.visible = not on
	_hotbar.visible = not on
	_side_left.modulate.a = 1.0
	_side_right.modulate.a = 1.0
	_hotbar.modulate.a = 1.0
	_manage.visible = on
	_manage.modulate.a = 1.0
	if instant:
		_refresh_mode_dependent()

func _finish_mode_visuals() -> void:
	_side_left.visible = not _manage_mode
	_side_right.visible = not _manage_mode
	_hotbar.visible = not _manage_mode
	_manage.visible = _manage_mode
	_side_left.modulate.a = 1.0
	_side_right.modulate.a = 1.0
	_hotbar.modulate.a = 1.0
	_manage.modulate.a = 1.0
	_refresh_mode_dependent()

func _refresh_mode_dependent() -> void:
	_manage_wear.text = "着装 %d / 7 位" % _worn_count()
	_refresh_filters()
	_rebuild_grid()

func _worn_count() -> int:
	var n := 0
	if _tools == null or not _tools.has_method("armor_piece"):
		return n
	for slot in ARMOR_ORDER:
		if String(_tools.call("armor_piece", slot)) != "":
			n += 1
	return n

# ---------------------------------------------------------------- 选择
func select_slot(slot: String) -> void:
	if slot == "bag":
		set_filter("all")
		_selected_item = ""
		_selected_slot = ""
		set_manage(true)
		return
	_selected_slot = slot
	_selected_item = ""
	_refresh_belt()
	_render_detail()

func select_item(id: String) -> void:
	if id == "":
		return
	var cid := ItemDB.canonical(id)
	# 工具 / 护甲不在材料视图里：选中它们时把筛选切到对应那一栏，格子上才有落点。
	var cat := ItemDB.category(cid)
	var target := _bag_filter
	if cat == "tool":
		target = "tool"
	elif cat == "armor":
		target = "armor"
	elif _bag_filter == "tool" or _bag_filter == "armor":
		target = "all"
	if target != _bag_filter:
		_bag_filter = target
		_refresh_filters()
	if not _visible_items().has(cid):
		_bag_filter = "all"
		_refresh_filters()
	_selected_item = cid
	_selected_slot = ""
	_refresh_belt()
	_rebuild_grid()
	_render_detail()

func set_filter(cat: String) -> void:
	_bag_filter = cat
	_selected_item = ""
	_selected_slot = ""
	_refresh_belt()
	_refresh_filters()
	_rebuild_grid()
	_render_detail()

func _on_filter_pressed(cat: String) -> void:
	set_filter(cat)

func _refresh_filters() -> void:
	var counts := _filter_counts()
	for c in BAG_CATS:
		var id := String(c["id"])
		var b: Button = _filter_chips.get(id, null)
		if b == null:
			continue
		b.text = "%s %d" % [String(c["name"]), int(counts.get(id, 0))]
		_style_filter(b, id == _bag_filter)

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
	b.add_theme_color_override("font_color", UITheme.BRASS if on else UITheme.MUTED)
	b.add_theme_color_override("font_hover_color", UITheme.TEXT)
	b.add_theme_color_override("font_pressed_color", UITheme.BRASS)

# ---------------------------------------------------------------- 背包数据（只读现有层）
func _bag_total() -> int:
	if _inventory == null:
		return 0
	return int(_inventory.call("total"))

func _bag_capacity() -> int:
	var cap := 0
	if _inventory != null:
		cap = int(_inventory.get("capacity"))
	if cap <= 0 and _tools != null and _tools.has_method("bag_capacity"):
		cap = int(_tools.call("bag_capacity"))
	return maxi(0, cap)

## 当前筛选下要摆进 45 格的 id 列表：材料/食物/容器看 inventory；
## 护甲/工具看 tools 的已拥有（这两类本来就不占背包格，切到对应筛选才出现）。
func _visible_items() -> Array:
	var out: Array = []
	for id_v in ItemDB.ORDER:
		var id := String(id_v)
		var cat := ItemDB.category(id)
		if _bag_filter == "armor":
			if cat == "armor" and _owned(id):
				out.append(id)
			continue
		if _bag_filter == "tool":
			if cat == "tool" and _owned(id):
				out.append(id)
			continue
		if cat == "tool" or cat == "armor" or cat == "building":
			continue
		if _bag_filter != "all" and cat != _bag_filter:
			continue
		if _inventory == null:
			continue
		var k := int(_inventory.call("count_of", id))
		for _i in k:
			out.append(id)
	return out

func _filter_counts() -> Dictionary:
	var out := {"all": 0, "armor": 0, "material": 0, "tool": 0}
	for id_v in ItemDB.ORDER:
		var id := String(id_v)
		var cat := ItemDB.category(id)
		if cat == "armor":
			if _owned(id):
				out["armor"] = int(out["armor"]) + 1
			continue
		if cat == "tool":
			if _owned(id):
				out["tool"] = int(out["tool"]) + 1
			continue
		if cat == "building":
			continue
		var k := 0
		if _inventory != null:
			k = int(_inventory.call("count_of", id))
		out["all"] = int(out["all"]) + k
		if cat == "material":
			out["material"] = int(out["material"]) + k
	return out

func _owned(id: String) -> bool:
	if _tools == null or not _tools.has_method("has_tool"):
		return false
	return bool(_tools.call("has_tool", id))

func _rebuild_grid() -> void:
	if _grid == null:
		return
	for c in _grid.get_children():
		_grid.remove_child(c)
		c.queue_free()
	var items := _visible_items()
	var cap := mini(_bag_capacity(), BAG_CAP_MAX)
	var limit := mini(items.size(), BAG_CAP_MAX)
	for i in limit:
		var id := String(items[i])
		var sel := _selected_item != "" and ItemDB.canonical(id) == _selected_item
		var b := _bag_slot(id, sel, "normal", BAG_SLOT)
		b.pressed.connect(_on_cell_pressed.bind(id))
		_grid.add_child(b)
	for i in range(limit, BAG_CAP_MAX):
		var locked := (_bag_filter == "all" or _bag_filter == "material") and i >= cap
		var cell := _bag_slot("", false, "locked" if locked else "empty", BAG_SLOT)
		if locked:
			cell.pressed.connect(_on_locked_pressed)
		_grid.add_child(cell)

func _on_cell_pressed(id: String) -> void:
	select_item(id)

func _on_locked_pressed() -> void:
	_flash_note("锁定格 · " + _locked_need_text())

func _locked_need_text() -> String:
	var cap := _bag_capacity()
	if cap < BAG_CAP_SMALL:
		return "需要行囊 +%d 格" % (BAG_CAP_SMALL - cap)
	if cap < BAG_CAP_BIG:
		return "需要大行囊 +%d 格" % (BAG_CAP_BIG - cap)
	return "容量已满"

# ---------------------------------------------------------------- 格子
func _bag_slot(id: String, selected: bool, state := "normal", cell := BAG_SLOT) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(cell, cell)
	b.size = Vector2(cell, cell)
	b.focus_mode = Control.FOCUS_NONE
	_style_slot(b, selected, state, id == "")
	if id == "":
		if state == "locked":
			_add_lock_mark(b, cell)
			b.tooltip_text = "未解锁 · " + _locked_need_text()
			b.mouse_filter = Control.MOUSE_FILTER_PASS
		else:
			b.disabled = true
			b.mouse_filter = Control.MOUSE_FILTER_IGNORE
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
	var ic := UIWidgets.icon_node(id, Vector2(cell - 14, cell - 14))
	ic.position = Vector2(7, 7)
	b.add_child(ic)
	var k := 1
	if _inventory != null and ItemDB.category(id) != "armor" and ItemDB.category(id) != "tool":
		k = int(_inventory.call("count_of", id))
	if k > 1:
		var cnt := UITheme.make_label(str(k), UITheme.FS_TINY, UITheme.BRASS, true)
		cnt.position = Vector2(cell - 26, cell - 20)
		cnt.size = Vector2(22, 18)
		cnt.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		b.add_child(cnt)
	# 护甲格：档位色细环 + 右下角护甲值角标（和装备带同一套 token）。
	if ItemDB.category(id) == "armor":
		var tier := _tier_color(id)
		if not selected:
			for st in ["normal", "hover"]:
				var sb := b.get_theme_stylebox(st) as StyleBoxFlat
				if sb != null:
					sb.border_color = tier
		var badge := Panel.new()
		badge.position = Vector2(cell - 30.0, cell - 18.0)
		badge.size = Vector2(28, 16)
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		badge.add_theme_stylebox_override("panel", UITheme.flat(
				Color(UITheme.PAPER_2.r, UITheme.PAPER_2.g, UITheme.PAPER_2.b, 0.93),
				tier, 2, 1))
		b.add_child(badge)
		var bv := UITheme.make_label("%.1f" % _armor_value(id), UITheme.FS_TINY, tier, false)
		bv.position = Vector2.ZERO
		bv.size = Vector2(28, 15)
		bv.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		bv.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		badge.add_child(bv)
	b.set_meta(&"item_id", ItemDB.canonical(id))
	b.tooltip_text = ItemDB.item_name(id)
	if ItemDB.category(id) == "armor":
		b.tooltip_text += "\n%s · 护甲 %.1f" % [_tier_name(id), _armor_value(id)]
	return b

## 未解锁位的记号：中心一个极淡的「+」。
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

func _style_slot(b: Button, selected: bool, state: String, empty: bool) -> void:
	var base := UITheme.PAPER_2
	var normal: StyleBoxFlat
	var hover: StyleBoxFlat
	if state == "locked":
		normal = UITheme.flat(UITheme.PAPER_3, Color(0.145, 0.118, 0.082, 0.10), 0, 1)
		hover = normal
	elif empty:
		normal = UITheme.flat(UITheme.PAPER_2, Color(0.145, 0.118, 0.082, 0.16), 0, 1)
		hover = UITheme.flat(UITheme.PAPER_3, Color(0.145, 0.118, 0.082, 0.16), 0, 1)
	elif selected:
		normal = UITheme.flat(base, UITheme.BRASS, 0, 2)
		hover = UITheme.flat(base.darkened(0.03), UITheme.BRASS, 0, 2)
	else:
		normal = UITheme.flat(base, Color(0.145, 0.118, 0.082, 0.16), 0, 1)
		hover = UITheme.flat(base.darkened(0.03),
				Color(UITheme.BRASS.r, UITheme.BRASS.g, UITheme.BRASS.b, 0.45), 0, 1)
	for sb in [normal, hover]:
		(sb as StyleBoxFlat).content_margin_left = 0.0
		(sb as StyleBoxFlat).content_margin_right = 0.0
		(sb as StyleBoxFlat).content_margin_top = 0.0
		(sb as StyleBoxFlat).content_margin_bottom = 0.0
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", hover)
	b.add_theme_stylebox_override("disabled", normal)

# ---------------------------------------------------------------- 详情栏
## 一块面板两种内容：选中物品 = 物品详情（工具带真实装备/卸下按钮）；
## 选中装备槽 = 当前 vs 同类候选（护甲值 + 套装档差异）。
func _render_detail() -> void:
	if _detail_body == null:
		return
	for c in _detail_body.get_children():
		_detail_body.remove_child(c)
		c.queue_free()
	if _selected_slot != "":
		_render_slot_detail(_selected_slot)
	elif _selected_item != "":
		_render_item_detail(_selected_item)
	else:
		_render_placeholder()

func _render_placeholder() -> void:
	UITheme.place_label(_detail_body, "背包", Vector2(20, 16), Vector2(240, 24), 20,
			UITheme.TEXT)
	UITheme.place_label(_detail_body, "点格子看物品 · 点上面装备槽看同类候选",
			Vector2(20, 46), Vector2(496, 20), 13, UITheme.MUTED)
	UITheme.make_rule(_detail_body, Vector2(20, 80), Vector2(496, 1), UITheme.RULE_INK)
	UITheme.place_label(_detail_body, "护甲按护甲值自动穿着最高那一件；",
			Vector2(20, 96), Vector2(496, 20), 13, UITheme.NOTE)
	UITheme.place_label(_detail_body, "同档七位齐全才吃套装加成。",
			Vector2(20, 118), Vector2(496, 20), 13, UITheme.NOTE)

func _render_item_detail(id: String) -> void:
	var d := ItemDB.get_item(id)
	var cat := ItemDB.category(id)
	UIWidgets.set_icon(_add_box(Vector2(20, 18), Vector2(72, 72)), id, Vector2(72, 72))
	UITheme.place_label(_detail_body, String(d.get("name", id)), Vector2(104, 14),
			Vector2(410, 28), 22, UITheme.TEXT)
	var held := 0
	if cat == "tool" or cat == "armor":
		held = 1 if _owned(id) else 0
	elif _inventory != null:
		held = int(_inventory.call("count_of", id))
	UITheme.place_label(_detail_body, "%s · 持有 %d 件" % [ItemDB.category_name(cat), held],
			Vector2(104, 44), Vector2(410, 20), 13, UITheme.MUTED)
	UITheme.make_rule(_detail_body, Vector2(20, 100), Vector2(496, 1), UITheme.RULE_INK)
	UITheme.place_label(_detail_body, "用途", Vector2(20, 112), Vector2(60, 18), 13,
			UITheme.MUTED)
	var use := String(d.get("use", d.get("desc", "")))
	var desc := UITheme.place_label(_detail_body, use, Vector2(20, 134),
			Vector2(496, 74), 16, UITheme.INK_SOFT)
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	var y := 224.0
	if cat == "tool":
		var td: Dictionary = _tools.call("tool_def", id) if _tools != null else {}
		var eq := String(_tools.get("equipped")) if _tools != null else ""
		var stats := "伤害 %.1f" % float(td.get("damage", 1.0))
		if td.has("mine"):
			stats += " · 采矿 %.1f×" % float(td.get("mine", 0.0))
		if td.has("chop"):
			stats += " · 砍树 %.1f×" % float(td.get("chop", 0.0))
		UITheme.place_label(_detail_body, stats, Vector2(20, y), Vector2(496, 20), 13,
				UITheme.NOTE)
		y += 28.0
		if eq == id:
			_action_button("卸下", Vector2(20, y), _on_tool_action.bind(id, false))
			UITheme.place_label(_detail_body, "当前在手上 · 点击换回空手", Vector2(196, y + 8),
					Vector2(320, 20), 13, UITheme.MUTED)
		else:
			_action_button("装备", Vector2(20, y), _on_tool_action.bind(id, true))
			UITheme.place_label(_detail_body, "点击换到手上（真实 equip）", Vector2(196, y + 8),
					Vector2(320, 20), 13, UITheme.MUTED)
	elif cat == "armor":
		var slot := String(_slot_of(id))
		UITheme.place_label(_detail_body, "护甲值 %.1f · %s" % [_armor_value(id), _tier_name(id)],
				Vector2(20, y), Vector2(496, 20), 16, UITheme.INK_SOFT)
		UITheme.place_label(_detail_body, "拥有即自动穿着最高档，不能手动卸下；",
				Vector2(20, y + 28), Vector2(496, 20), 13, UITheme.NOTE)
		UITheme.place_label(_detail_body, "点上面「%s」位可看同类候选对比。" % String(SLOT_NAMES.get(slot, slot)),
				Vector2(20, y + 50), Vector2(496, 20), 13, UITheme.NOTE)
	else:
		var line := "用于合成" if cat == "material" else "随身道具 · 不占装备位"
		if cat == "food":
			line = "可食用 · 恢复饱食"
		UITheme.place_label(_detail_body, line, Vector2(20, y), Vector2(496, 20), 16,
				UITheme.INK_SOFT)
	UITheme.make_rule(_detail_body, Vector2(20, 330), Vector2(496, 1), UITheme.HAIRLINE)
	UITheme.place_label(_detail_body, "背包用量", Vector2(20, 342), Vector2(160, 18), 13,
			UITheme.MUTED)
	UITheme.place_label(_detail_body, "%d / %d 格" % [_bag_total(), _bag_capacity()],
			Vector2(20, 362), Vector2(240, 22), 16, UITheme.TEXT)
	var used := maxf(0.0, float(_bag_total()))
	var cap := maxf(1.0, float(_bag_capacity()))
	var used_w := 496.0 * clampf(used / cap, 0.0, 1.0)
	var track := Panel.new()
	track.position = Vector2(20, 392)
	track.size = Vector2(496, 4)
	track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	track.add_theme_stylebox_override("panel", UITheme.track_style())
	_detail_body.add_child(track)
	var fill := Panel.new()
	fill.position = Vector2.ZERO
	fill.size = Vector2(used_w, 4)
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fill.add_theme_stylebox_override("panel",
			_bar_style(UITheme.BRASS, Color(0.706, 0.529, 0.220, 0.55)))
	track.add_child(fill)
	UITheme.make_rule(_detail_body, Vector2(20, 430), Vector2(496, 1), UITheme.HAIRLINE)
	UITheme.place_label(_detail_body, "工具可在本页直接装备 / 卸下；护甲按护甲值自动穿最高档。",
			Vector2(20, 442), Vector2(496, 20), 13, UITheme.NOTE)

func _render_slot_detail(slot: String) -> void:
	var cur := ""
	if _tools != null and _tools.has_method("armor_piece"):
		cur = String(_tools.call("armor_piece", slot))
	var slot_name := String(SLOT_NAMES.get(slot, slot))
	UITheme.place_label(_detail_body, "%s部位" % slot_name, Vector2(20, 14),
			Vector2(240, 26), 20, UITheme.TEXT)
	UITheme.place_label(_detail_body, "七位护甲之一 · 自动穿最高档", Vector2(20, 44),
			Vector2(420, 20), 13, UITheme.MUTED)
	UITheme.make_rule(_detail_body, Vector2(20, 72), Vector2(496, 1), UITheme.RULE_INK)

	var cands := _armor_candidates(slot, cur)
	var cand := String(cands[0]) if not cands.is_empty() else ""

	# 表头 + 两件名字（当前 / 候选 / 已拥有件数）
	UITheme.place_label(_detail_body, "当前", Vector2(116, 82), Vector2(150, 18), 13,
			UITheme.MUTED)
	UITheme.place_label(_detail_body, "候选", Vector2(270, 82), Vector2(150, 18), 13,
			UITheme.MUTED)
	UITheme.place_label(_detail_body, "差值", Vector2(430, 82), Vector2(86, 18), 13,
			UITheme.MUTED, false, HORIZONTAL_ALIGNMENT_RIGHT)
	UITheme.place_label(_detail_body, "空置" if cur == "" else ItemDB.item_name(cur),
			Vector2(116, 100), Vector2(150, 22), 16,
			UITheme.MUTED if cur == "" else UITheme.TEXT)
	UITheme.place_label(_detail_body, "无备件" if cand == "" else ItemDB.item_name(cand),
			Vector2(270, 100), Vector2(150, 22), 16,
			UITheme.NOTE if cand == "" else UITheme.INK_SOFT)
	UITheme.place_label(_detail_body, "已拥有 %d 件" % (cands.size() + (0 if cur == "" else 1)),
			Vector2(430, 102), Vector2(86, 18), 13, UITheme.NOTE, false,
			HORIZONTAL_ALIGNMENT_RIGHT)
	UITheme.make_rule(_detail_body, Vector2(20, 132), Vector2(496, 1), UITheme.HAIRLINE)

	# 四行三列：护甲值 / 套装档位 / 换后套装 / 减伤
	var cur_v := _armor_value(cur)
	var cand_v := _armor_value(cand) if cand != "" else 0.0
	var cur_set := _current_set_name()
	var cand_set := _set_after(slot, cand) if cand != "" else "—"
	var total_now := 0.0
	if _tools != null and _tools.has_method("armor_total"):
		total_now = float(_tools.call("armor_total"))
	var cur_red := _reduction_for(total_now)
	var cand_red := _reduction_for(total_now - cur_v + cand_v) if cand != "" else 0.0
	_row3(0, "护甲值", "%.1f" % cur_v, "%.1f" % cand_v,
			_delta_num(cand_v - cur_v) if cand != "" else "—")
	_row3(1, "套装档位", _tier_name(cur) if cur != "" else "空置",
			_tier_name(cand) if cand != "" else "—",
			_delta_tier(cur, cand) if cand != "" else "—")
	_row3(2, "换后套装", cur_set, cand_set,
			("整套" if cand_set.ends_with("套") and cand_set != "未成套" else "混搭")
			if cand != "" else "—")
	_row3(3, "减伤", "%d%%" % int(round(cur_red * 100.0)),
			("%d%%" % int(round(cand_red * 100.0))) if cand != "" else "—",
			_delta_pct(cand_red - cur_red) if cand != "" else "—")

	# 两根对比条：当前 vs 候选（按护甲值占两者较大值的比例）
	UITheme.make_rule(_detail_body, Vector2(20, 306), Vector2(496, 1), UITheme.HAIRLINE)
	var scale := maxf(maxf(cur_v, cand_v), 0.1)
	_compare_bar(320, "当前", cur_v, scale,
			_tier_color(cur) if cur != "" else UITheme.INK_FAINT)
	_compare_bar(348, "候选", cand_v, scale,
			_tier_color(cand) if cand != "" else UITheme.INK_FAINT)

	# 说明：没有手动穿 API 就老老实实写「自动穿最高档」，不做假按钮。
	if cand == "":
		UITheme.place_label(_detail_body, "这一位还没有可比较的备件；做一件%s位护甲会自动穿上。" % slot_name,
				Vector2(20, 382), Vector2(496, 20), 13, UITheme.NOTE)
	else:
		UITheme.place_label(_detail_body, "护甲按最高值自动穿着，不能手动卸下；表内取档位最高的一件备件。",
				Vector2(20, 382), Vector2(496, 20), 13, UITheme.NOTE)
		if cands.size() > 1:
			UITheme.place_label(_detail_body, "另有 %d 件同类备件，换装会按序号自动择优。" % (cands.size() - 1),
					Vector2(20, 404), Vector2(496, 20), 13, UITheme.NOTE)
	UITheme.place_label(_detail_body, "同档七位齐全才吃套装加成；混搭时加成归零。",
			Vector2(20, 426), Vector2(496, 20), 13, UITheme.NOTE)

## 三列表格的一行：标签 / 当前 / 候选 / 差值。
func _row3(i: int, label: String, cur: String, cand: String, delta: String) -> void:
	var y := 144.0 + float(i) * 40.0
	if i > 0:
		UITheme.make_rule(_detail_body, Vector2(20, y - 8), Vector2(496, 1), UITheme.HAIRLINE)
	UITheme.place_label(_detail_body, label, Vector2(20, y + 4), Vector2(90, 18), 13,
			UITheme.MUTED)
	UITheme.place_label(_detail_body, cur, Vector2(116, y), Vector2(150, 24), 16,
			UITheme.TEXT)
	UITheme.place_label(_detail_body, cand, Vector2(270, y), Vector2(150, 24), 16,
			UITheme.INK_SOFT)
	UITheme.place_label(_detail_body, delta, Vector2(430, y + 3), Vector2(86, 18), 13,
			UITheme.BRASS if delta != "—" and delta != "同档" else UITheme.NOTE, false,
			HORIZONTAL_ALIGNMENT_RIGHT)

## 一根 404×8 对比条：左标签 13、中条、右数值 13。
func _compare_bar(y: float, label: String, value: float, scale: float, col: Color) -> void:
	UITheme.place_label(_detail_body, label, Vector2(20, y - 2), Vector2(44, 18), 13,
			UITheme.MUTED)
	var track := Panel.new()
	track.position = Vector2(68, y)
	track.size = Vector2(404, 8)
	track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	track.add_theme_stylebox_override("panel",
			UITheme.flat(UITheme.PAPER_3, Color(0, 0, 0, 0), 4, 0))
	_detail_body.add_child(track)
	var fill := Panel.new()
	fill.position = Vector2.ZERO
	fill.size = Vector2(404.0 * clampf(value / scale, 0.0, 1.0), 8)
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fill.add_theme_stylebox_override("panel", UITheme.flat(col, Color(0, 0, 0, 0), 4, 0))
	track.add_child(fill)
	UITheme.place_label(_detail_body, "%.1f" % value, Vector2(476, y - 3), Vector2(40, 18),
			13, UITheme.INK_SOFT, false, HORIZONTAL_ALIGNMENT_RIGHT)

func _delta_num(d: float) -> String:
	if absf(d) < 0.05:
		return "同值"
	return "%s%.1f" % ["−" if d < 0.0 else "+", absf(d)]

func _delta_tier(cur: String, cand: String) -> String:
	if cur == "":
		return "新档"
	var d := _tier_index(cand) - _tier_index(cur)
	if d == 0:
		return "同档"
	return ("+%d 档" % d) if d > 0 else ("−%d 档" % absi(d))

func _delta_pct(d: float) -> String:
	var p := int(round(d * 100.0))
	if p == 0:
		return "0%"
	return ("+%d%%" % p) if p > 0 else ("−%d%%" % absi(p))

func _tier_index(id: String) -> int:
	return TIER_ORDER.find(String(id).split("_")[0])

## 减伤 A/(A+K)，K 读 tools.gd 的 ARMOR_K，不在这里另写一份曲线。
func _reduction_for(total: float) -> float:
	if total <= 0.0:
		return 0.0
	return total / (total + _armor_k())

func _armor_k() -> float:
	if _tools == null or _tools.get_script() == null:
		return 12.0
	var m: Dictionary = _tools.get_script().get_script_constant_map()
	return float(m.get("ARMOR_K", 12.0))

## 假设把 slot 换成 id 之后的套装名：七位同档 → 「草编套」，否则「混搭」。
func _set_after(slot: String, id: String) -> String:
	var tiers := {}
	var worn := 0
	for s in ARMOR_ORDER:
		var pid := ""
		if s == slot:
			pid = id
		elif _tools != null and _tools.has_method("armor_piece"):
			pid = String(_tools.call("armor_piece", s))
		if pid != "":
			worn += 1
			tiers[String(pid).split("_")[0]] = true
	if worn == 0:
		return "未成套"
	if tiers.size() == 1:
		return "%s套" % String(ARMOR_SET_NAMES.get(String(tiers.keys()[0]), ""))
	return "混搭"

func _add_box(pos: Vector2, size: Vector2) -> Control:
	var c := Control.new()
	c.position = pos
	c.size = size
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_detail_body.add_child(c)
	return c

func _action_button(text: String, pos: Vector2, cb: Callable) -> void:
	var b := UITheme.make_button(text, 16)
	b.position = pos
	b.size = Vector2(160, 34)
	b.custom_minimum_size = Vector2(160, 34)
	b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.add_theme_stylebox_override("normal",
			UITheme.flat(UITheme.PAPER_2, UITheme.BRASS, UITheme.RADIUS_SM, 2))
	b.add_theme_stylebox_override("hover",
			UITheme.flat(UITheme.PRESS_BG, UITheme.BRASS, UITheme.RADIUS_SM, 2))
	b.add_theme_color_override("font_color", UITheme.BRASS)
	b.pressed.connect(cb)
	_detail_body.add_child(b)

func _on_tool_action(id: String, equip_it: bool) -> void:
	if _tools == null or not _tools.has_method("equip"):
		return
	_tools.call("equip", id if equip_it else "")
	if equip_it:
		_flash_note("换到手上：%s" % ItemDB.item_name(id))
	else:
		_flash_note("已空手")
	refresh()

# ---------------------------------------------------------------- 护甲数据
func _slot_of(id: String) -> String:
	if _tools != null and _tools.has_method("tool_def"):
		var d: Dictionary = _tools.call("tool_def", id)
		return String(d.get("slot", ""))
	return ""

func _armor_value(id: String) -> float:
	if id == "" or _tools == null or not _tools.has_method("tool_def"):
		return 0.0
	var d: Dictionary = _tools.call("tool_def", id)
	return float(d.get("armor", 0.0))

func _tier_name(id: String) -> String:
	var t := String(id).split("_")[0]
	return String(ARMOR_SET_NAMES.get(t, t))

## 四档护甲色（token 在 ui_theme.gd）：草编 / 兽皮 / 铁鳞 / 黑曜石。
func _tier_color(id: String) -> Color:
	match String(id).split("_")[0]:
		"straw":
			return UITheme.ARMOR_STRAW
		"hide":
			return UITheme.ARMOR_HIDE
		"iron":
			return UITheme.ARMOR_IRON
		"obsidian":
			return UITheme.ARMOR_OBSIDIAN
	return UITheme.INK_FAINT

## 同一部位已拥有、且不是当前这件：按护甲值从高到低。
func _armor_candidates(slot: String, current: String) -> Array:
	var out: Array = []
	for id_v in ItemDB.ORDER:
		var id := String(id_v)
		if ItemDB.category(id) != "armor":
			continue
		if id == current or not _owned(id):
			continue
		if _slot_of(id) != slot:
			continue
		out.append(id)
	out.sort_custom(func(a, b): return _armor_value(String(a)) > _armor_value(String(b)))
	return out

func _current_set_name() -> String:
	var tiers := {}
	var worn := 0
	for slot in ARMOR_ORDER:
		var id := ""
		if _tools != null and _tools.has_method("armor_piece"):
			id = String(_tools.call("armor_piece", slot))
		if id != "":
			worn += 1
			tiers[String(id).split("_")[0]] = true
	if worn == 0:
		return "未成套"
	if tiers.size() == 1:
		return "%s套" % String(ARMOR_SET_NAMES.get(String(tiers.keys()[0]), ""))
	return "混搭"

func _current_set_bonus() -> float:
	if not _is_full_set():
		return 0.0
	if _tools != null and _tools.has_method("armor_set_bonus"):
		return float(_tools.call("armor_set_bonus"))
	return 0.0

## 七位同档（含旧档六位 + 缺鞋的兼容）才算整套；「未成套 / 混搭」都不是。
func _is_full_set() -> bool:
	var name := _current_set_name()
	return name != "未成套" and name != "混搭" and name.ends_with("套")

# ---------------------------------------------------------------- 刷新
func refresh_stats() -> void:
	_refresh_stats()

func refresh() -> void:
	if _armor_total == null or _grid == null:
		return
	_tools = _menu.get_tools()
	_inventory = _menu.get_inventory()
	_survival = _menu.get_survival()
	_wire_tool_notice()
	_refresh_armor()
	_refresh_hotbar()
	_refresh_pack_blocks()
	_refresh_filters()
	_rebuild_grid()
	_refresh_stats()
	_render_detail()

func _refresh_stats() -> void:
	if _hp_value == null or _survival == null:
		return
	var hp := clampf(float(_survival.get("hp")), 0.0, STAT_MAX)
	var hu := clampf(float(_survival.get("hunger")), 0.0, STAT_MAX)
	var th := clampf(float(_survival.get("thirst")), 0.0, STAT_MAX)
	var wa := clampf(float(_survival.get("warmth")), WARMTH_MIN, WARMTH_MAX)
	_hp_value.text = "%d" % int(round(hp))
	_hunger_value.text = "%d" % int(round(hu))
	_thirst_value.text = "%d" % int(round(th))
	_warmth_value.text = "%.1f℃" % wa
	var danger := wa < WARMTH_WARN_LO or wa > WARMTH_WARN_HI
	_warmth_value.add_theme_color_override("font_color",
			WARMTH_DANGER if danger else UITheme.WARMTH)
	_stat_low("hp", hp <= 25.0, _hp_value, _hp_fill, UITheme.HP)
	_stat_low("hunger", hu <= 12.0, _hunger_value, _hunger_fill, UITheme.HUNGER)
	_stat_low("thirst", th <= 12.0, _thirst_value, _thirst_fill, UITheme.THIRST)
	_hp_fill.size.x = _hp_track.size.x * hp / STAT_MAX
	_hunger_fill.size.x = _hunger_track.size.x * hu / STAT_MAX
	_thirst_fill.size.x = _thirst_track.size.x * th / STAT_MAX
	for e in _stat_rows:
		if String(e["title"]) == "体温":
			var t := (wa - WARMTH_MIN) / (WARMTH_MAX - WARMTH_MIN)
			var f: Panel = e["fill"]
			var track: Panel = e["track"]
			f.size.x = track.size.x * clampf(t, 0.0, 1.0)

## 低值警示：血≤25、饿/渴≤12 时数值与 2 px 条换成 ALERT，回到安全值再换回来。
func _stat_low(key: String, low: bool, value: Label, fill: Panel, base: Color) -> void:
	if bool(_stat_low_flags.get(key, false)) == low:
		return
	_stat_low_flags[key] = low
	var col := UITheme.ALERT if low else base
	value.add_theme_color_override("font_color", col)
	fill.add_theme_stylebox_override("panel", _bar_style(col, col.lightened(0.35)))

func _refresh_armor() -> void:
	_refresh_belt()
	if _armor_total == null:
		return
	var total := 0.0
	var red := 0.0
	if _tools != null and _tools.has_method("armor_total"):
		total = float(_tools.call("armor_total"))
		red = float(_tools.call("armor_reduction"))
	var worn := _worn_count()
	_armor_total.text = "%.1f" % total
	_armor_red.text = "%d%%" % int(round(red * 100.0))
	_armor_total.add_theme_color_override("font_color",
			UITheme.TEXT if total > 0.0 else UITheme.MUTED)
	_armor_red.add_theme_color_override("font_color",
			UITheme.BRASS if total > 0.0 else UITheme.MUTED)
	_wear_line.text = "%d/7 · 差 %d 件" % [worn, 7 - worn]
	_wear_line.add_theme_color_override("font_color",
			UITheme.TEXT if worn > 0 else UITheme.MUTED)
	var set_name := _current_set_name()
	_armor_set.text = set_name
	_armor_set.add_theme_color_override("font_color",
			UITheme.BRASS if _is_full_set() else UITheme.MUTED)
	var bonus := _current_set_bonus()
	var legacy := false
	if _tools != null and _tools.has_method("armor_set_legacy"):
		legacy = bool(_tools.call("armor_set_legacy"))
	if bonus > 0.0:
		_armor_bonus.text = "套装加成 +%.1f 护甲%s" % [bonus, "（旧档整套）" if legacy else ""]
		_armor_bonus.add_theme_color_override("font_color", UITheme.BRASS)
	else:
		_armor_bonus.text = "七位同档 → 套装加成"
		_armor_bonus.add_theme_color_override("font_color", UITheme.NOTE)
	_refresh_set_pips()

## 七片档位 pip：穿上的位 = 该件档位色，空位 = 压暗纸；tooltip 写部位与件名。
func _refresh_set_pips() -> void:
	for i in _set_pips.size():
		var slot := String(ARMOR_ORDER[i]) if i < ARMOR_ORDER.size() else ""
		var pip: Panel = _set_pips[i]
		var id := ""
		if slot != "" and _tools != null and _tools.has_method("armor_piece"):
			id = String(_tools.call("armor_piece", slot))
		var bg := UITheme.PAPER_3
		var edge := Color(UITheme.INK.r, UITheme.INK.g, UITheme.INK.b, 0.16)
		if id != "":
			bg = _tier_color(id)
			edge = bg.darkened(0.22)
		pip.add_theme_stylebox_override("panel", UITheme.flat(bg, edge, 1, 1))
		pip.tooltip_text = "%s位 · %s" % [String(SLOT_NAMES.get(slot, slot)),
				"空置" if id == "" else ItemDB.item_name(id)]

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

# ---------------------------------------------------------------- 通用画法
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

func _bar_style(bg: Color, edge: Color) -> StyleBoxFlat:
	var sb := UITheme.flat(bg, Color(0, 0, 0, 0), 0, 0)
	sb.border_color = edge
	sb.border_width_top = 2
	sb.content_margin_left = 0.0
	sb.content_margin_right = 0.0
	sb.content_margin_top = 0.0
	sb.content_margin_bottom = 0.0
	return sb

## 图标柔光：一张径向暖白渐变，ADD 叠在格子底上。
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

# ---------------------------------------------------------------- 3D 预览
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
	svc.name = "CharacterView"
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
		_refresh_armor()
		_refresh_hotbar()
		_refresh_pack_blocks()
		if _manage_mode:
			_rebuild_grid()
			_render_detail()
