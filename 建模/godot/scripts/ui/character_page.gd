# -*- coding: utf-8 -*-
## 角色页：左「角色 + 七位着装」/ 中「状态四轴 + 护甲」/ 右「背包 + 行囊位」，
## 底部是装备快捷栏。
##
## 2026-11-30 第二轮重排（按新的界面口径）：
## 1. 删除中栏「主手 / 背部 / 容器」装备栏：主手移到底部快捷栏，行囊移进背包，
##    兽皮袋与陶罐改成背包里的随身道具，不再各占一个装备格。
## 2. 中栏改成状态栏：生命 / 饱食 / 水分 / 体温四行大读数 + 大长条，
##    护甲与套装信息压在下半张卡里，不再和装备说明混排。
## 3. 背包顶部增加「行囊位」： icon + 名称 + 基础容量 + 行囊加成 + 总容量，
##    下面一条分段容量尺，直观看出「初始 20 / 穿戴后 30 或 45」；
##    这是永久升级位，自动穿戴最高档、只读，不做卸下/换装。
## 4. 背包格仍 9×5 / 52 px；超出当前容量的格子压暗成「未解锁位」，
##    不再把 45 格全部画成可用，容量升级一眼可见。
## 5. 底部改成 9 格装备快捷栏：点击切换，当前手持用左侧铜条标记；
##    右侧保留当前手持的大伤害读数与快捷键提示。
extends Control

const SIMPLE := preload("res://scenes/cartoon_survivor.tscn")
## 护甲空位剪影用的程序图标模板
const ARMOR_TPL := {"head": "armor_head", "body": "armor_body", "shoulders": "armor_shoulders",
	"arms": "armor_arms", "belt": "armor_belt", "legs": "armor_legs", "feet": "armor_feet"}
## 七位顺序（与 tools.gd 的 ARMOR_SLOTS 一致）
const ARMOR_ORDER := ["head", "body", "shoulders", "arms", "belt", "legs", "feet"]
const ARMOR_SET_NAMES := {"straw": "草编", "hide": "兽皮", "iron": "铁鳞", "obsidian": "黑曜石"}
const SLOT_LABELS := {"head": "头", "body": "身", "shoulders": "肩", "arms": "臂", "belt": "腰", "legs": "腿", "feet": "脚"}

## 背包：9×5 = 45 格，52 px。容量 20/30/45 时超出部分显示为未解锁位。
const BAG_SLOT := 52.0
const BAG_COLS := 9
const BAG_ROWS := 5
const BAG_GAP := 4.0
const BAG_CAP_MAX := BAG_COLS * BAG_ROWS
const BAG_CAP_SMALL := 30
const BAG_CAP_BIG := 45
const BAG_CATS := [
	{"id": "all", "name": "全部"},
	{"id": "material", "name": "材料"},
	{"id": "food", "name": "食物"},
	{"id": "container", "name": "容器"},
]
## 腰带顺序兜底副本，真相源在 tools.gd 的 CYCLE_ORDER
const TOOL_ORDER := ["stone_axe", "iron_axe", "stone_pickaxe", "iron_pickaxe", "obsidian_pickaxe", "spear", "iron_spear", "obsidian_spear", "torch"]
const QUICK_SLOT := 48.0
const QUICK_GAP := 4.0

## 状态条：轨道 216，四行各 88 高；数值 28 px。
const STAT_BAR_W := 216.0
const STAT_MAX := 100.0
const TempThermometer := preload("res://scripts/ui/temp_thermometer.gd")
## 低于 34℃ / 高于 39.5℃ 时读数转危险色，和生存系统的新容错曲线一致。
const WARMTH_WARN_LO := 34.0
const WARMTH_WARN_HI := 39.5
const WARMTH_DANGER := Color(0.90, 0.33, 0.15)
const BASE_BAG_CAPACITY := 20

var _menu: Node
var _inventory: Node
var _tools: Node
var _survival: Node

# ---- 左栏 ----
var _preview_model: Node3D = null
var _armor_box: HBoxContainer
var _armor_labels := {}
var _wear_line: Label

# ---- 中栏：状态 ----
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
var _armor_fit: Label
var _armor_set: Label
var _armor_bonus: Label
var _armor_pips: HBoxContainer

# ---- 右栏 ----
var _bag_grid: GridContainer
var _bag_count: Label
var _bag_tabs := {}
var _bag_filter := "all"
var _bag_selected := ""
var _bag_picked_id := ""
var _bag_picked_ord := 0
var _bag_hint: Label
var _det_icon: Control
var _det_name: Label
var _det_cat: Label
var _det_desc: Label
var _det_action: Label
var _pack_icon: Control
var _pack_name: Label
var _pack_sub: Label
var _pack_total: Label
var _pack_tag: Label
var _pack_unit: Label
var _pack_bar: ColorRect
var _cap_base_fill: Panel
var _cap_bonus_fill: Panel
var _cap_split: ColorRect

# ---- 底栏：装备快捷栏 ----
var _quickbar: HBoxContainer
var _quick_note: Label
var _quick_note_timer: Timer
var _quick_note_default := ""
var _hand_icon: Control
var _hand_name: Label
var _hand_sub: Label
var _hand_value: Label
var _hand_unit: Label
var _gear_tick := 0.0
var _gear_sig := ""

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

	# 三条竖线：黄铜色 10%，比纯白细线更像同一张纸上的分区。
	UITheme.make_rule(self, Vector2(316, 104), Vector2(1, 500), Color(0.784, 0.643, 0.294, 0.10))
	UITheme.make_rule(self, Vector2(668, 104), Vector2(1, 500), Color(0.784, 0.643, 0.294, 0.10))

	_build_left()
	_build_status()
	_build_bag()
	_build_footer()

## 栏头：一道 24 px 黄铜短记 + 标题 + 右侧副题 + 通栏细线。
func _column_head(panel: Control, title: String, meta: String,
		meta_x: float, meta_w: float, rule_w: float) -> void:
	UITheme.make_rule(panel, Vector2(16, 0), Vector2(24, 2), Color(0.784, 0.643, 0.294, 0.55))
	UITheme.place_label(panel, title, Vector2(16, 8), Vector2(160, 30),
			UITheme.FS_H2, UITheme.TEXT)
	UITheme.place_label(panel, meta, Vector2(meta_x, 16), Vector2(meta_w, 16),
			UITheme.FS_SMALL, UITheme.MUTED, false, HORIZONTAL_ALIGNMENT_RIGHT)
	UITheme.make_rule(panel, Vector2(16, 40), Vector2(rule_w, 1), UITheme.HAIRLINE)

func _build_left() -> void:
	var left := UITheme.make_panel(self, Vector2(20, 94), Vector2(292, 540),
			Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0)
	left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column_head(left, "角色", "着装 7 位", 140, 136, 260)

	# 预览 260×392：全身仍进框，右侧空间留给背包。
	var frame := TextureRect.new()
	frame.position = Vector2(16, 48)
	frame.size = Vector2(260, 392)
	frame.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	frame.stretch_mode = TextureRect.STRETCH_SCALE
	frame.texture = _portrait_bg()
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left.add_child(frame)
	var plate := Panel.new()
	plate.position = Vector2(16, 48)
	plate.size = Vector2(260, 392)
	plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	plate.add_theme_stylebox_override("panel",
			UITheme.flat(Color(0, 0, 0, 0), Color(1, 1, 1, 0.055), 0, 1))
	left.add_child(plate)
	_add_character_view(left, Vector2(16, 48), Vector2(260, 392))

	# 着装条：七位 35 px 槽位横排在预览下沿（7×35 + 6×2 = 257 ≤ 260），空位是灰剪影。
	_armor_box = HBoxContainer.new()
	_armor_box.position = Vector2(16, 452)
	_armor_box.size = Vector2(260, 36)
	_armor_box.add_theme_constant_override("separation", 2)
	_armor_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left.add_child(_armor_box)
	for i in ARMOR_ORDER.size():
		var slot := String(ARMOR_ORDER[i])
		_armor_labels[slot] = UITheme.place_label(left, String(SLOT_LABELS.get(slot, "")),
				Vector2(16.0 + 37.0 * i, 492.0), Vector2(35, 14),
				UITheme.FS_SMALL, UITheme.DIM, false, HORIZONTAL_ALIGNMENT_CENTER)

	# 左栏只做「哪几位穿了什么」的汇总；具体护甲/减伤数值归中栏状态卡。
	UITheme.place_label(left, "着装", Vector2(16, 514), Vector2(26, 16),
			UITheme.FS_TINY, UITheme.MUTED)
	_wear_line = UITheme.place_label(left, "0 / 7 位 · 未着装", Vector2(42, 508),
			Vector2(234, 22), UITheme.FS_SMALL, UITheme.NOTE)

func _build_status() -> void:
	var mid := UITheme.make_panel(self, Vector2(320, 94), Vector2(344, 540),
			Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0)
	mid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column_head(mid, "状态", "生存四轴 · 护甲", 178, 128, 312)

	var status := UITheme.make_panel(mid, Vector2(16, 44), Vector2(312, 490),
			UITheme.CARD_BG, UITheme.CARD_EDGE, 0)
	status.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var rows := [
		{"y": 0.0, "title": "生命", "icon": "heart", "color": UITheme.HP},
		{"y": 88.0, "title": "饱食", "icon": "food", "color": UITheme.HUNGER},
		{"y": 176.0, "title": "水分", "icon": "water", "color": UITheme.THIRST},
		{"y": 264.0, "title": "体温", "icon": "thermo", "color": UITheme.WARMTH},
	]
	for r in rows:
		var cell := _status_row(status, float(r["y"]), String(r["title"]),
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

	# ---- 护甲与套装：两个 34 px 数字站稳，再谈套装 ----
	UITheme.make_rule(status, Vector2(12, 352), Vector2(288, 1), Color(1, 1, 1, 0.07))
	UITheme.place_label(status, UITheme.tracked("护甲"), Vector2(12, 366), Vector2(140, 16),
			UITheme.FS_SMALL, UITheme.NOTE)
	UITheme.place_label(status, "战斗减伤", Vector2(166, 366), Vector2(120, 16),
			UITheme.FS_SMALL, UITheme.MUTED)
	_armor_total = UITheme.place_label(status, "0.0", Vector2(12, 382), Vector2(150, 44),
			UITheme.FS_DISPLAY, UITheme.TEXT)
	_armor_red = UITheme.place_label(status, "0%", Vector2(166, 382), Vector2(140, 44),
			UITheme.FS_DISPLAY, UITheme.MUTED)
	UITheme.make_rule(status, Vector2(12, 428), Vector2(288, 1), Color(1, 1, 1, 0.07))

	UITheme.place_label(status, "着装", Vector2(12, 438), Vector2(26, 16),
			UITheme.FS_TINY, UITheme.MUTED)
	_armor_fit = UITheme.place_label(status, "0 / 7 位", Vector2(40, 432), Vector2(76, 22),
			UITheme.FS_BODY, UITheme.TEXT)
	_armor_pips = HBoxContainer.new()
	_armor_pips.position = Vector2(116, 438)
	_armor_pips.size = Vector2(80, 10)
	_armor_pips.add_theme_constant_override("separation", 3)
	_armor_pips.mouse_filter = Control.MOUSE_FILTER_IGNORE
	status.add_child(_armor_pips)
	_armor_set = UITheme.place_label(status, "未成套", Vector2(208, 432), Vector2(92, 22),
			UITheme.FS_BODY, UITheme.MUTED, false, HORIZONTAL_ALIGNMENT_RIGHT)

	_armor_bonus = UITheme.place_label(status, "", Vector2(12, 456), Vector2(288, 18),
			UITheme.FS_SMALL, UITheme.GOLD_DIM)
	UITheme.place_label(status, "只挡战斗伤害 · 饥饿 / 口渴 / 低温直接穿透",
			Vector2(12, 474), Vector2(288, 16), UITheme.FS_TINY, UITheme.NOTE)

## 一行状态：左侧色条 + 32 px 图标 + 标题 + 28 px 读数 + 216 px 长条。
func _status_row(card: Control, y: float, title: String, icon_file: String,
		color: Color) -> Dictionary:
	var row := Control.new()
	row.position = Vector2(0, y)
	row.size = Vector2(312, 88)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(row)

	var strip := ColorRect.new()
	strip.position = Vector2(0, 0)
	strip.size = Vector2(3, 88)
	strip.color = Color(color.r, color.g, color.b, 0.58)
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(strip)

	_section_icon(row, Vector2(14, 26), 32, icon_file)
	UITheme.place_label(row, title, Vector2(56, 14), Vector2(140, 16),
			UITheme.FS_SMALL, UITheme.NOTE)
	var value := UITheme.place_label(row, "0", Vector2(200, 6), Vector2(96, 36),
			UITheme.FS_H2 + 6, color, false, HORIZONTAL_ALIGNMENT_RIGHT)

	# 体温不做进度条：横向温度计 + 30–42℃ 刻度。球部在左，读数仍用右上角大字。
	if title == "体温":
		var thermo := TempThermometer.new()
		thermo.name = "TempThermometer"
		thermo.vertical = false
		thermo.position = Vector2(56, 44)
		thermo.size = Vector2(STAT_BAR_W + 16, 40)
		thermo.label_size = 10
		row.add_child(thermo)
		return {"value": value, "fill": null, "thermo": thermo}

	var track := Panel.new()
	track.position = Vector2(56, 58)
	track.size = Vector2(STAT_BAR_W, 10)
	track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	track.add_theme_stylebox_override("panel", UITheme.track_style())
	row.add_child(track)
	var fill := Panel.new()
	fill.position = Vector2.ZERO
	fill.size = Vector2(0, 10)
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fill.add_theme_stylebox_override("panel", _bar_style(color, color.lightened(0.42)))
	track.add_child(fill)
	for f in [0.25, 0.5, 0.75]:
		var tick := ColorRect.new()
		tick.position = Vector2(STAT_BAR_W * float(f), 0)
		tick.size = Vector2(1, 10)
		tick.color = Color(0, 0, 0, 0.34)
		tick.mouse_filter = Control.MOUSE_FILTER_IGNORE
		track.add_child(tick)
	if y < 264.0:
		UITheme.make_rule(row, Vector2(12, 87), Vector2(288, 1), Color(1, 1, 1, 0.055))
	return {"value": value, "fill": fill}

func _build_bag() -> void:
	var bagcol := UITheme.make_panel(self, Vector2(672, 94), Vector2(548, 540),
			Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0)
	bagcol.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column_head(bagcol, "背包", "随身携带", 100, 84, 516)
	_bag_count = UITheme.place_label(bagcol, "", Vector2(286, 15), Vector2(246, 18),
			UITheme.FS_SMALL, UITheme.BODY, false, HORIZONTAL_ALIGNMENT_RIGHT)

	# ---- 行囊位：永久升级，自动穿戴最高档，只读 ----
	var pack := UITheme.make_panel(bagcol, Vector2(24, 46), Vector2(500, 62),
			UITheme.CARD_BG, UITheme.CARD_EDGE, 0)
	# 行囊是永久升级：这一格只展示当前自动穿戴的最高档，不做点击换装。
	pack.mouse_filter = Control.MOUSE_FILTER_STOP
	pack.tooltip_text = "行囊是永久升级：自动穿戴最高档，不可卸下"
	_pack_bar = ColorRect.new()
	_pack_bar.position = Vector2(0, 0)
	_pack_bar.size = Vector2(3, 62)
	_pack_bar.color = Color(UITheme.GOLD.r, UITheme.GOLD.g, UITheme.GOLD.b, 0.20)
	_pack_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pack.add_child(_pack_bar)
	UITheme.place_label(pack, UITheme.tracked("行囊位"), Vector2(12, 7), Vector2(72, 14),
			UITheme.FS_TINY, UITheme.NOTE)
	_pack_tag = UITheme.place_label(pack, "", Vector2(300, 7), Vector2(64, 14),
			UITheme.FS_TINY, UITheme.MUTED, false, HORIZONTAL_ALIGNMENT_RIGHT)
	_pack_icon = Control.new()
	_pack_icon.position = Vector2(12, 20)
	_pack_icon.size = Vector2(40, 40)
	_pack_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pack.add_child(_pack_icon)
	_pack_name = UITheme.place_label(pack, "", Vector2(62, 12), Vector2(226, 24),
			UITheme.FS_EMPH, UITheme.TEXT)
	_pack_sub = UITheme.place_label(pack, "", Vector2(62, 38), Vector2(300, 16),
			UITheme.FS_SMALL, UITheme.NOTE)
	_pack_total = UITheme.place_label(pack, "0", Vector2(372, 6), Vector2(116, 34),
			UITheme.FS_H2 + 6, UITheme.TEXT, false, HORIZONTAL_ALIGNMENT_RIGHT)
	_pack_unit = UITheme.place_label(pack, "容量", Vector2(372, 40), Vector2(116, 14),
			UITheme.FS_TINY, UITheme.MUTED, false, HORIZONTAL_ALIGNMENT_RIGHT)

	# 容量尺：左段基础 20，右段行囊加成；总容量越长，右段越长。
	var cap_track := Panel.new()
	cap_track.position = Vector2(24, 114)
	cap_track.size = Vector2(500, 8)
	cap_track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cap_track.add_theme_stylebox_override("panel", UITheme.track_style())
	bagcol.add_child(cap_track)
	_cap_base_fill = Panel.new()
	_cap_base_fill.position = Vector2.ZERO
	_cap_base_fill.size = Vector2(500, 8)
	_cap_base_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cap_base_fill.add_theme_stylebox_override("panel",
			_bar_style(Color(0.56, 0.53, 0.47, 0.58), Color(0.84, 0.80, 0.70, 0.30)))
	cap_track.add_child(_cap_base_fill)
	_cap_bonus_fill = Panel.new()
	_cap_bonus_fill.position = Vector2(0, 0)
	_cap_bonus_fill.size = Vector2(0, 8)
	_cap_bonus_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cap_bonus_fill.add_theme_stylebox_override("panel",
			_bar_style(Color(0.784, 0.643, 0.294, 0.92), Color(0.96, 0.83, 0.48, 0.60)))
	cap_track.add_child(_cap_bonus_fill)
	_cap_split = ColorRect.new()
	_cap_split.position = Vector2(0, 0)
	_cap_split.size = Vector2(1, 8)
	_cap_split.color = Color(0, 0, 0, 0.46)
	_cap_split.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cap_track.add_child(_cap_split)

	# 筛选：黄铜底 + 2 px 金下边。四类里的「容器」现在指背包里的兽皮袋/陶罐。
	var tx := 24.0
	for c in BAG_CATS:
		var b := UITheme.make_button(String(c["name"]), UITheme.FS_SMALL)
		b.position = Vector2(tx, 132)
		b.custom_minimum_size = Vector2(70, 28)
		b.size = Vector2(70, 28)
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.pressed.connect(_on_bag_filter.bind(String(c["id"])))
		bagcol.add_child(b)
		_bag_tabs[String(c["id"])] = {"btn": b}
		tx += 74.0
	UITheme.make_rule(bagcol, Vector2(24, 168), Vector2(500, 1), Color(1, 1, 1, 0.08))

	_bag_grid = GridContainer.new()
	_bag_grid.position = Vector2(24, 176)
	_bag_grid.size = Vector2(500, 276)
	_bag_grid.columns = BAG_COLS
	_bag_grid.add_theme_constant_override("h_separation", int(BAG_GAP))
	_bag_grid.add_theme_constant_override("v_separation", int(BAG_GAP))
	_bag_grid.mouse_filter = Control.MOUSE_FILTER_PASS
	bagcol.add_child(_bag_grid)

	# 详情条：未选中时只有一行提示；选中后才铺开，85 px 足够放下两行用途说明。
	UITheme.make_rule(bagcol, Vector2(24, 460), Vector2(500, 1), Color(1, 1, 1, 0.08))
	_det_icon = Control.new()
	_det_icon.position = Vector2(24, 466)
	_det_icon.size = Vector2(42, 42)
	_det_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_det_icon.visible = false
	bagcol.add_child(_det_icon)
	_det_name = UITheme.place_label(bagcol, "", Vector2(78, 464), Vector2(200, 24),
			UITheme.FS_EMPH, UITheme.TEXT)
	_det_action = UITheme.place_label(bagcol, "", Vector2(290, 468), Vector2(234, 18),
			UITheme.FS_SMALL, UITheme.GOLD, false, HORIZONTAL_ALIGNMENT_RIGHT)
	_det_cat = UITheme.place_label(bagcol, "", Vector2(78, 488), Vector2(234, 14),
			UITheme.FS_TINY, UITheme.MUTED)
	_det_desc = UITheme.place_label(bagcol, "", Vector2(78, 506), Vector2(446, 28),
			UITheme.FS_SMALL, UITheme.NOTE)
	_det_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_det_desc.clip_text = true
	_bag_hint = UITheme.place_label(bagcol, "点一个格子查看详情 · 右键食用食物",
			Vector2(24, 490), Vector2(500, 18), UITheme.FS_SMALL, UITheme.NOTE)

func _build_footer() -> void:
	var foot := ColorRect.new()
	foot.position = Vector2(14, 646)
	foot.size = Vector2(1212, 58)
	foot.color = Color(0, 0, 0, 0.14)
	foot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(foot)
	UITheme.make_rule(self, Vector2(24, 646), Vector2(1192, 1), Color(1, 1, 1, 0.06))

	UITheme.place_label(self, UITheme.tracked("装备快捷栏"), Vector2(24, 651),
			Vector2(120, 14), UITheme.FS_TINY, UITheme.NOTE)
	_quick_note = UITheme.place_label(self, "", Vector2(24, 668), Vector2(120, 36),
			UITheme.FS_TINY, UITheme.FAINT)
	_quick_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_quick_note_timer = Timer.new()
	_quick_note_timer.one_shot = true
	_quick_note_timer.wait_time = 2.2
	_quick_note_timer.timeout.connect(_restore_quick_note)
	add_child(_quick_note_timer)

	_quickbar = HBoxContainer.new()
	_quickbar.position = Vector2(152, 651)
	_quickbar.size = Vector2(464, QUICK_SLOT)
	_quickbar.add_theme_constant_override("separation", int(QUICK_GAP))
	_quickbar.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(_quickbar)

	UITheme.make_rule(self, Vector2(636, 654), Vector2(1, 42), Color(1, 1, 1, 0.07))
	_hand_icon = Control.new()
	_hand_icon.position = Vector2(656, 650)
	_hand_icon.size = Vector2(48, 48)
	_hand_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_hand_icon)
	_hand_name = UITheme.place_label(self, "", Vector2(714, 648), Vector2(210, 26),
			UITheme.FS_EMPH, UITheme.TEXT)
	_hand_sub = UITheme.place_label(self, "", Vector2(714, 674), Vector2(210, 16),
			UITheme.FS_SMALL, UITheme.NOTE)
	_hand_value = UITheme.place_label(self, "", Vector2(936, 644), Vector2(80, 38),
			UITheme.FS_H2 + 6, UITheme.TEXT, false, HORIZONTAL_ALIGNMENT_RIGHT)
	_hand_unit = UITheme.place_label(self, "伤害", Vector2(936, 680), Vector2(80, 14),
			UITheme.FS_TINY, UITheme.MUTED, false, HORIZONTAL_ALIGNMENT_RIGHT)
	UITheme.place_label(self, "2 斧 · 3 矛\n4 火把 · 5 镐\nT 循环", Vector2(1032, 654),
			Vector2(180, 42), UITheme.FS_TINY, UITheme.FAINT)

## 背包小格（52 px）：暖纸底 + 细边 + 图标柔光 + 数量角标 + 手上黄铜边。
## cell 可传 48 给底部快捷栏；locked 是「超出当前容量」的未解锁位。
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
		return b
	if locked:
		# 未解锁格保留鼠标：hover 给 tooltip，点击给一行“还差几格”的反馈。
		_add_lock_mark(b, cell)
		b.tooltip_text = _locked_tip()
		return b
	var glow := TextureRect.new()
	glow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	glow.stretch_mode = TextureRect.STRETCH_SCALE
	glow.position = Vector2(4, 4)
	glow.size = Vector2(cell - 8, cell - 8)
	glow.texture = _slot_glow()
	glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := CanvasItemMaterial.new()
	mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	glow.material = mat
	b.add_child(glow)

	# 统一取图入口：有 PNG 用 PNG，没有就走 ItemIcon 兜底。
	# 之前这里直接读 ItemDB.icon_path，缺图（例如护甲）会得到一个空白格。
	var ic := UIWidgets.icon_node(id, Vector2(cell - 8, cell - 8))
	ic.position = Vector2(4, 4)
	ic.modulate = Color(0.50, 0.48, 0.44, 0.72) if state == "unmade" else Color.WHITE
	b.add_child(ic)
	if count > 1:
		var cnt := UITheme.make_label(str(count), UITheme.FS_TINY, UITheme.GOLD, true)
		cnt.position = Vector2(cell - 20, cell - 16)
		cnt.size = Vector2(18, 14)
		cnt.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		cnt.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(cnt)
	b.set_meta(&"item_id", ItemDB.canonical(id))
	b.tooltip_text = ItemDB.item_name(id)
	return b

## 未解锁位的记号：中心一个极淡的「+」，提示这里可以随行囊扩容长出来。
func _add_lock_mark(b: Button, cell: float) -> void:
	var h := ColorRect.new()
	h.position = Vector2(cell * 0.5 - 4.0, cell * 0.5)
	h.size = Vector2(8, 1)
	h.color = Color(1, 1, 1, 0.045)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(h)
	var v := ColorRect.new()
	v.position = Vector2(cell * 0.5, cell * 0.5 - 4.0)
	v.size = Vector2(1, 8)
	v.color = Color(1, 1, 1, 0.045)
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
		normal = UITheme.flat(Color(0.070, 0.064, 0.056, 1), Color(1, 1, 1, 0.022), 0, 1)
		hover = normal
	elif empty:
		normal = UITheme.flat(Color(0.108, 0.098, 0.082, 1), Color(1, 1, 1, 0.045), 0, 1)
		hover = normal
	elif selected:
		normal = UITheme.flat(base.lightened(0.12), Color(0.784, 0.643, 0.294, 0.92), 0, 2)
		hover = UITheme.flat(base.lightened(0.15), Color(0.784, 0.643, 0.294, 0.70), 0, 2)
	elif state == "equipped":
		normal = UITheme.edged(base.lightened(0.04), UITheme.GOLD, "left", 3)
		hover = UITheme.flat(base.lightened(0.14), Color(0.784, 0.643, 0.294, 0.36), 0, 1)
	else:
		normal = UITheme.flat(base, Color(1, 1, 1, 0.065), 0, 1)
		hover = UITheme.flat(base.lightened(0.14), Color(0.784, 0.643, 0.294, 0.36), 0, 1)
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

func _tool_order() -> Array:
	if _tools != null and is_instance_valid(_tools) and _tools.get_script() != null:
		var m: Dictionary = _tools.get_script().get_script_constant_map()
		var v = m.get("CYCLE_ORDER", null)
		if v is Array and not (v as Array).is_empty():
			return v
	return TOOL_ORDER

func _rebuild_quickbar() -> void:
	if _quickbar == null:
		return
	for c in _quickbar.get_children():
		_quickbar.remove_child(c)
		c.queue_free()
	var order := _tool_order()
	var eq := String(_tools.get("equipped")) if _tools != null else ""
	var made := 0
	for id in order:
		var has := _tools != null and bool(_tools.call("has_tool", String(id)))
		if has:
			made += 1
		var state := "equipped" if eq == String(id) else ("owned" if has else "unmade")
		var b := _bag_slot(String(id), false, state, 0, QUICK_SLOT)
		b.pressed.connect(_on_quick_pick.bind(String(id)))
		b.tooltip_text = "%s · 点击装备" % ItemDB.item_name(String(id)) if has else "%s · 未制作，点击查看" % ItemDB.item_name(String(id))
		_quickbar.add_child(b)
	_quick_note_default = "已制作 %d/%d\n点击切换" % [made, order.size()]
	if _quick_note_timer == null or _quick_note_timer.is_stopped():
		_restore_quick_note()

## 快捷栏临时提示走同一个位置：未制作、锁定格、tools 的 notice 都在这里显示 2.2 秒。
func _flash_quick_note(text: String) -> void:
	if _quick_note == null:
		return
	_quick_note.text = text
	_quick_note.add_theme_color_override("font_color", UITheme.GOLD)
	if _quick_note_timer != null:
		_quick_note_timer.start()

func _restore_quick_note() -> void:
	if _quick_note == null:
		return
	_quick_note.text = _quick_note_default
	_quick_note.add_theme_color_override("font_color", UITheme.FAINT)

func _wire_tool_notice() -> void:
	if _tools == null or not _tools.has_signal(&"notice"):
		return
	if not _tools.is_connected(&"notice", _on_tool_notice):
		_tools.connect(&"notice", _on_tool_notice)

func _on_tool_notice(text: String) -> void:
	if not visible:
		return
	_flash_quick_note(text)

func _on_quick_pick(id: String) -> void:
	if _tools == null:
		return
	var has := bool(_tools.call("has_tool", id))
	# 没做出来的工具也允许点：equip() 会发出“还没做出”的 notice，页面在底部给反馈。
	_tools.call("equip", id)
	if has:
		_refresh_equipment()
		_rebuild_quickbar()

func _bag_items() -> Array:
	var out: Array = []
	if _inventory == null:
		return out
	for id in ItemDB.ORDER:
		var cat := ItemDB.category(String(id))
		# 工具在底部快捷栏，护甲在左栏着装条；背包里只放材料/食物/容器。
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
	var total := int(_inventory.call("total")) if _inventory != null else 0
	_bag_count.text = "%d / %d 件 · %d 种" % [total, _bag_capacity(), kinds]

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
	_flash_quick_note("锁定格\n" + _locked_need_text())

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
		normal = UITheme.flat(Color(0.200, 0.158, 0.078, 0.95), Color(0, 0, 0, 0), 0, 0)
		normal.border_color = UITheme.GOLD
		normal.border_width_bottom = 2
	else:
		normal = UITheme.flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 0)
	var hover: StyleBoxFlat
	if on:
		hover = normal
	else:
		hover = UITheme.flat(Color(1, 1, 1, 0.045), Color(0, 0, 0, 0), 0, 0)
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
	_rebuild_bag_tabs()
	_rebuild_bag()
	_refresh_bag_detail()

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

func _refresh_bag_detail() -> void:
	if _det_name == null:
		return
	if _bag_selected == "":
		_det_name.text = ""
		_det_cat.text = ""
		_det_desc.text = ""
		_det_action.text = ""
		_det_icon.visible = false
		_bag_hint.visible = true
		return
	_bag_hint.visible = false
	var id := _bag_selected
	var d := ItemDB.get_item(id)
	var cat := ItemDB.category(id)
	var owned := ItemDB.is_owned(id, _inventory, _tools)
	_det_icon.visible = true
	UIWidgets.set_icon(_det_icon, id, Vector2(42, 42))
	_det_icon.modulate = Color.WHITE if owned else Color(0.50, 0.47, 0.42, 0.80)
	_det_name.text = String(d.get("name", id))
	var held := int(_inventory.call("count_of", id)) if _inventory != null else 0
	if cat == "tool" or cat == "armor":
		held = 1 if owned else 0
	if held > 0:
		_det_cat.text = "%s · 持有 %d 件" % [ItemDB.category_name(cat), held]
	else:
		_det_cat.text = "%s · 未获得" % ItemDB.category_name(cat)
	# 详情行优先给「怎么用」，风味描述在图鉴里看；这里只回答“这东西能干嘛”。
	_det_desc.text = String(d.get("use", d.get("desc", "")))
	if cat == "tool":
		var eq := String(_tools.get("equipped"))
		if eq == id:
			_det_action.text = "已在手上"
		elif owned:
			_det_action.text = "2/3/4/5/T 切到手上"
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

func refresh_stats() -> void:
	_refresh_stats()

## 预览背景：径向渐变，中心 (0.148,0.155,0.172) → 边缘 (0.050,0.053,0.060)
func _portrait_bg() -> GradientTexture2D:
	var g := Gradient.new()
	g.set_color(0, Color(0.148, 0.155, 0.172, 1.0))
	g.set_color(1, Color(0.050, 0.053, 0.060, 1.0))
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
	e.background_color = Color(0.078, 0.082, 0.090, 1.0)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.80, 0.76, 0.68)
	e.ambient_light_energy = 1.05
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
	rim.light_color = Color(0.56, 0.68, 0.98)
	rim.light_energy = 0.85
	rim.shadow_enabled = false
	world.add_child(rim)
	var fill := OmniLight3D.new()
	fill.position = Vector3(1.8, 1.5, 2.2)
	fill.light_color = Color(0.48, 0.62, 0.86)
	fill.light_energy = 1.8
	fill.omni_range = 3.8
	world.add_child(fill)
	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 0.80, 4.35)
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

## 30px 图标：与底栏/状态栏同源（同一套剪影画的彩色抠图）。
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

func refresh() -> void:
	if _hp_value == null or _bag_grid == null:
		return
	_tools = _menu.get_tools()
	_inventory = _menu.get_inventory()
	_survival = _menu.get_survival()
	_wire_tool_notice()
	_refresh_equipment()
	_refresh_bag_capacity()
	_rebuild_bag_tabs()
	_rebuild_quickbar()
	_rebuild_bag()
	_refresh_bag_detail()
	_refresh_stats()

func _refresh_equipment() -> void:
	if _hand_name == null:
		return
	var equipped := String(_tools.get("equipped"))
	if equipped == "":
		UIWidgets.set_icon(_hand_icon, "", Vector2(48, 48))
		_hand_icon.modulate = Color(0.52, 0.56, 0.62, 0.85)
		_hand_name.text = "空手"
		_hand_sub.text = "基础伤害 · 按 2/3/4/5 切换"
		_hand_value.text = "1.0"
		_hand_unit.text = "伤害"
		_hand_value.add_theme_color_override("font_color", UITheme.MUTED)
	else:
		var d := ItemDB.get_item(equipped)
		var td := _tools.call("tool_def", equipped) as Dictionary
		UIWidgets.set_icon(_hand_icon, equipped, Vector2(48, 48))
		_hand_icon.modulate = Color.WHITE
		_hand_name.text = String(d.get("name", equipped))
		_hand_value.text = "%.1f" % float(td.get("damage", 0.0))
		_hand_unit.text = "伤害"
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

## 行囊位与容量尺：基础 20 常驻，行囊/大行囊提供差额。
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
		UIWidgets.set_icon(_pack_icon, "backpack", Vector2(40, 40))
		_fit_icon_holder(_pack_icon, 40)
		_pack_icon.modulate = Color(0.44, 0.46, 0.50, 0.70)
		_pack_name.text = "行囊位空置"
		_pack_name.add_theme_color_override("font_color", UITheme.MUTED)
		_pack_sub.text = "初始 %d · 穿戴行囊后扩容" % base
		_pack_sub.add_theme_color_override("font_color", UITheme.FAINT)
		_pack_tag.text = ""
		_pack_tag.add_theme_color_override("font_color", UITheme.MUTED)
		_pack_bar.color = Color(UITheme.GOLD.r, UITheme.GOLD.g, UITheme.GOLD.b, 0.20)
	else:
		UIWidgets.set_icon(_pack_icon, pack, Vector2(40, 40))
		_fit_icon_holder(_pack_icon, 40)
		_pack_icon.modulate = Color.WHITE
		var name := ItemDB.item_name(pack)
		_pack_name.text = name
		_pack_name.add_theme_color_override("font_color", UITheme.TEXT)
		_pack_sub.text = "初始 %d + %s %d" % [base, name, bonus]
		_pack_sub.add_theme_color_override("font_color", UITheme.NOTE)
		_pack_tag.text = "自动穿戴"
		_pack_tag.add_theme_color_override("font_color", UITheme.GOLD)
		_pack_bar.color = UITheme.GOLD
	_pack_total.text = str(total)
	_pack_total.add_theme_color_override("font_color", UITheme.TEXT if pack != "" else UITheme.MUTED)

	var track_w := 500.0
	var denom := maxf(1.0, float(total))
	var base_w := track_w * float(mini(base, total)) / denom
	_cap_base_fill.position = Vector2.ZERO
	_cap_base_fill.size = Vector2(base_w, 8)
	_cap_bonus_fill.position = Vector2(base_w, 0)
	_cap_bonus_fill.size = Vector2(maxf(0.0, track_w - base_w), 8)
	_cap_bonus_fill.visible = bonus > 0
	_cap_split.position = Vector2(base_w, 0)
	_cap_split.visible = bonus > 0

func _fit_icon_holder(holder: Control, sz: float) -> void:
	for c in holder.get_children():
		if c is Control:
			(c as Control).custom_minimum_size = Vector2.ZERO
			(c as Control).size = Vector2(sz, sz)

## 装备变了就重建预览身上的几何：护甲 + 行囊 + 主手工具，全部按当前实际穿戴。
func _rebuild_preview_gear() -> void:
	if _preview_model == null or _tools == null:
		return
	_gear_sig = _gear_signature()
	var native := _preview_model.has_method("apply_loadout")
	if native and _tools.has_method("armor_loadout"):
		_preview_model.call("apply_loadout", _tools.call("armor_loadout"))
	PlayerGear.build(_preview_model, _tools, {"armor": not native})

## 当前穿戴的指纹：换了甲/主手/行囊就重建，不用每帧重挂。
func _gear_signature() -> String:
	var s := String(_tools.get("equipped"))
	if _tools.has_method("armor_piece"):
		for slot in ARMOR_ORDER:
			s += "|" + String(_tools.call("armor_piece", slot))
	if _tools.has_method("has_tool"):
		for id in ["big_backpack", "backpack", "waterskin", "clay_pot"]:
			if bool(_tools.call("has_tool", id)):
				s += "|" + id
	return s

## 护甲：左栏脚下一排七位着装；中栏状态卡里两个 34 px 数字 + 套装进度。
func _refresh_armor() -> void:
	if _armor_box == null:
		return
	for c in _armor_box.get_children():
		_armor_box.remove_child(c)
		c.queue_free()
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
		var cell := _armor_icon(String(ARMOR_TPL.get(slot, "generic")), id, 35.0)
		_armor_box.add_child(cell)
		# 着装格只有图标与一个字的部位名；悬停补全「哪一件」。
		cell.mouse_filter = Control.MOUSE_FILTER_PASS
		var slot_name := String(SLOT_LABELS.get(slot, slot))
		cell.tooltip_text = ("%s位 · 空置" % slot_name) if id == "" \
			else ("%s位 · %s" % [slot_name, ItemDB.item_name(id)])
		if id != "":
			worn += 1
			tiers[String(id).split("_")[0]] = true
		var lab = _armor_labels.get(slot, null)
		if lab is Label:
			(lab as Label).add_theme_color_override("font_color",
					UITheme.GOLD if id != "" else UITheme.DIM)

	_armor_total.text = "%.1f" % total
	_armor_red.text = "%d%%" % int(round(red * 100.0))
	_armor_total.add_theme_color_override("font_color", UITheme.TEXT if total > 0.0 else UITheme.MUTED)
	_armor_red.add_theme_color_override("font_color", UITheme.GOLD if total > 0.0 else UITheme.MUTED)
	_armor_fit.text = "%d / 7 位" % worn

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
	var wear_txt := "未着装"
	if worn == 0:
		wear_txt = "七位空置 · 未着装"
	elif worn == 7 and set_name != "":
		wear_txt = "%s套 · 七位同档" % set_name
	elif worn > 0:
		wear_txt = ("%s套" % set_name) if set_name != "" else "混搭"
		if worn < 7:
			wear_txt = "%d / 7 位 · %s" % [worn, wear_txt]
	_wear_line.text = wear_txt
	_wear_line.add_theme_color_override("font_color",
			UITheme.NOTE if worn == 0 else UITheme.TEXT)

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
		_armor_bonus.text = "七位同档 → 套装加成" if worn == 0 else "七位同档才触发套装加成"
		_armor_bonus.add_theme_color_override("font_color", UITheme.NOTE)

	for c in _armor_pips.get_children():
		_armor_pips.remove_child(c)
		c.queue_free()
	for i in ARMOR_ORDER.size():
		var filled := false
		var slot := String(ARMOR_ORDER[i])
		var id := ""
		if _tools != null and _tools.has_method("armor_piece"):
			id = String(_tools.call("armor_piece", slot))
		filled = id != ""
		var p := Panel.new()
		p.custom_minimum_size = Vector2(8, 8)
		p.size = Vector2(8, 8)
		p.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.784, 0.643, 0.294, 0.85) if filled else Color(1, 1, 1, 0.07)
		sb.border_color = Color(0.784, 0.643, 0.294, 0.55) if filled else Color(1, 1, 1, 0.12)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(0)
		p.add_theme_stylebox_override("panel", sb)
		_armor_pips.add_child(p)

## 护甲小图标：有实物且资源存在就贴图，否则用程序剪影（id 空 = 灰剪影）。
func _armor_icon(tpl: String, id: String, cell := 40.0) -> Control:
	var box := Control.new()
	box.size = Vector2(cell, cell)
	box.custom_minimum_size = Vector2(cell, cell)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var slot := Panel.new()
	slot.size = Vector2(cell, cell)
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.05)
	sb.border_color = Color(1, 1, 1, 0.13)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(0)
	slot.add_theme_stylebox_override("panel", sb)
	box.add_child(slot)
	# 图标收进 3 px 内边距：40 px 格子里贴着边框会显得比别的栏更挤。
	var pad := 3.0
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
	ii.name = "Icon"
	box.add_child(ii)
	if id == "":
		ii.modulate = Color(0.72, 0.75, 0.80, 0.62)
	return box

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
