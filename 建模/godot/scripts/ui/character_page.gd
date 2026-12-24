# -*- coding: utf-8 -*-
## 角色页 B 版（2026-12-21 定稿）：左状态与装备 / 中人物 / 右背包与详情
##
## 坐标照 `prototypes/character-page-20261216/b-fantasy.html` 抄，画布 1240×720：
##   页头 20/13 + 右上 9 格快捷栏（44 px、缝 6，x748 y26）
##   左栏 (24,64) 300×632：四维状态 44 高一行 + 8 位装备清单（44 高一行）
##   中栏 人物 320×400 @ (356,120) + 行囊 60 高 + 护甲总览 94 高 + 7 片档位 pip
##   右栏 筛选 112×28 @ y96 + 9×5 格背包（48 px、步距 53）@ (720,136) + 详情 472×280
## 配色由 `ui_biome_theme.gd` 按当前群落取一套；换群落重建一次。
##
## 只读现有数据：tools.gd（armor_piece/armor_total/armor_reduction/armor_set_*）、
## inventory、survival、ItemDB、BagFilter。护甲仍是「拥有即自动穿最高档」，不造假 API。
extends Control

const SIMPLE := preload("res://scenes/cartoon_survivor.tscn")
const THEME := preload("res://scripts/ui/ui_biome_theme.gd")

const ARMOR_ORDER := ["head", "shoulders", "body", "arms", "belt", "legs", "feet"]
const SLOT_NAMES := {"head": "头", "shoulders": "肩", "body": "胸", "arms": "臂",
	"belt": "腰", "legs": "腿", "feet": "脚", "bag": "背包"}
const ARMOR_SET_NAMES := {"straw": "草编", "hide": "兽皮", "iron": "铁鳞", "obsidian": "黑曜石"}
const TIER_ORDER := ["straw", "hide", "iron", "obsidian"]

const STAGE := Vector2(1240, 720)
const FS_TINY := 13
const FS_BODY := 16
const FS_EMPH := 20
const FS_NUM := 36

## 页头 / 快捷栏
const HOTBAR_X := 748.0
const HOTBAR_Y := 26.0
const HOTBAR_CELL := 44.0
const HOTBAR_STEP := 50.0
const HOTBAR_ICON := 32.0
const HOTBAR_FALLBACK := ["stone_axe", "iron_axe", "stone_pickaxe", "iron_pickaxe",
	"obsidian_pickaxe", "spear", "iron_spear", "obsidian_spear", "torch"]

## 左栏
const LEFT_POS := Vector2(24, 64)
const LEFT_W := 300.0
const LEFT_H := 632.0
const STAT_Y0 := 34.0
const STAT_H := 40.0
const EQ_Y0 := 250.0
const EQ_H := 44.0

## 中栏
const CHAR_POS := Vector2(356, 120)
const CHAR_SIZE := Vector2(320, 400)
const PACK_POS := Vector2(356, 528)
const SUM_POS := Vector2(356, 596)
const PIP_Y := 684.0

## 右栏
const CHIP_POS := Vector2(720, 96)
const CHIP_W := 112.0
const CHIP_H := 28.0
const CHIP_STEP := 120.0
const GRID_POS := Vector2(720, 136)
const CELL := 48.0
const CELL_STEP := 53.0
const BAG_COLS := 9
const BAG_ROWS := 5
const BAG_CAP_MAX := BAG_COLS * BAG_ROWS
const DETAIL_POS := Vector2(720, 410)
const DETAIL_SIZE := Vector2(472, 280)

## 反馈行与左栏脚注共用同一条基线：有反馈时顶掉脚注，2.2 秒后换回来，
## 不额外占位置，也不会压到「背包」行（左栏原点在 y=64，局部 606 → 舞台 670）。
const FLASH_POS := Vector2(36, 670)
## 右下配色开关：与底部反馈行同一条基线，不再压到详情面板底框。
const LOCK_POS := Vector2(1010, 690)
const BASE_BAG_CAPACITY := 20
const STAT_MAX := 100.0
const WARMTH_MIN := 22.0
const WARMTH_MAX := 43.0
const WARMTH_WARN_LO := 34.0
const WARMTH_WARN_HI := 39.5

const BAG_CATS := [
	{"id": "all", "name": "全部"},
	{"id": "equip", "name": "装备"},
	{"id": "material", "name": "材料"},
	{"id": "prop", "name": "道具"},
]

var _menu: Node
var _inventory: Node
var _tools: Node
var _survival: Node
## 字重：Godot 默认字体只有一档，13px 落在纹理上会发虚。
## 用 FontVariation 的仿粗补一档，正文 0.40、36px 数字 0.24（再粗会发肿）。
var _font_body: FontVariation
var _font_num: FontVariation
## 上一次换群落的淡出快照：换得太快时先收掉旧的，否则叠成两层鬼影。
var _fade_ov: TextureRect = null
var _pal := {}
var _biome := "plain"
## 调试/截图可以直接锁一套配色；不锁时跟随 survival 的当前群落。
var _biome_locked := false
## 群落驻留：切换后稳定 1.5 s 才生效，来回走动不反复闪。
var _pending_biome := ""
var _pending_since := 0.0
var _cand_index := 0
var _cand_btn: Button
var _lock_btn: Button

var _preview_model: Node3D = null
var _gear_tick := 0.0
var _gear_sig := ""

var _left: Control
var _stat_rows: Array = []
var _eq_rows := {}
var _bag_row: Button
var _middle: Control
var _hotbar: Control
var _hotbar_cells: Array = []
var _chips := {}
var _filter := "all"
var _grid: Control
var _grid_empty: Label
var _detail: Control
var _detail_body: Control
var _selected_slot := ""
var _selected_item := ""
var _flash: Label
var _flash_timer: Timer
var _toast: Control
var _toast_name: Label
var _toast_timer: Timer

var _armor_total: Label
var _armor_red: Label
var _armor_set: Label
var _armor_bonus: Label
var _pack_name: Label
var _pack_total: Label
var _pack_track: Panel
var _left_note: Label
var _pips: Array = []
var _stat_low_flags := {}

func setup(menu: Node) -> void:
	_menu = menu
	_inventory = menu.get_inventory()
	_tools = menu.get_tools()
	_survival = menu.get_survival()
	_biome = _current_biome()
	_pal = THEME.palette(_biome)
	_build()
	_wire_signals()
	refresh()

## 背包 / 工具一有变化就重刷本页：读档后不点任何东西也能看到正确的手持与数量。
## 只连这两个信号（参数最多 3 个），survival 的 4 参信号由 HUD 负责。
func _wire_signals() -> void:
	if _tools != null and _tools.has_signal("changed"):
		var c1 := Callable(self, "_on_world_changed")
		if not _tools.is_connected("changed", c1):
			_tools.connect("changed", c1)
	if _inventory != null and _inventory.has_signal("changed"):
		var c2 := Callable(self, "_on_world_changed")
		if not _inventory.is_connected("changed", c2):
			_inventory.connect("changed", c2)

func _on_world_changed(_a = null, _b = null, _c = null) -> void:
	if not is_visible_in_tree() or _pal.is_empty() or _grid == null:
		return
	refresh()

func _current_biome() -> String:
	if _survival != null and _survival.has_method("biome_id"):
		var id := String(_survival.call("biome_id"))
		if THEME.has(id):
			return id
	return "plain"

## 换群落：整套色值重取，重建页面（坐标与数据不动）。
func set_biome(id: String) -> void:
	var key := id if THEME.has(id) else "plain"
	_biome_locked = true
	_switch_to(key)

## 群落切换：先抓一帧旧配色做 380 ms 交叉淡出，再重建新配色。
func _switch_to(key: String) -> void:
	if key == _biome and not _pal.is_empty():
		return
	var snap: Image = null
	if DisplayServer.get_name() != "headless":
		var vp := get_viewport()
		if vp != null and vp.get_texture() != null:
			snap = vp.get_texture().get_image()
	_biome = key
	_pal = THEME.palette(key)
	_rebuild()
	if snap != null:
		# 上一张淡出图还没走完就先收掉：380 ms 内连切两次会叠成两层鬼影。
		if _fade_ov != null and is_instance_valid(_fade_ov):
			_fade_ov.queue_free()
		var ov := TextureRect.new()
		ov.texture = ImageTexture.create_from_image(snap)
		ov.position = -global_position
		ov.size = get_viewport_rect().size
		ov.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ov.stretch_mode = TextureRect.STRETCH_SCALE
		ov.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(ov)
		_fade_ov = ov
		var tw := create_tween()
		tw.tween_property(ov, "modulate:a", 0.0, 0.38)
		tw.tween_callback(ov.queue_free)

func unlock_biome() -> void:
	_biome_locked = false
	refresh()

func is_biome_locked() -> bool:
	return _biome_locked

func biome() -> String:
	return _biome

func _rebuild() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_stat_rows.clear()
	_eq_rows.clear()
	_hotbar_cells.clear()
	_chips.clear()
	_pips.clear()
	_selected_slot = ""
	_selected_item = ""
	_build()
	refresh()

# ---------------------------------------------------------------- 构建
func _build() -> void:
	size = STAGE
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_bg()
	_build_header()
	_build_hotbar()
	_build_rhythm()
	_build_left()
	_build_middle()
	_build_right()
	_build_flash()
	_build_toast()

func _build_bg() -> void:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.46, 0.78, 1.0])
	g.colors = PackedColorArray([_pal["g1"], _pal["g2"], _pal["g3"], _pal["g3"]])
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.fill = GradientTexture2D.FILL_LINEAR
	tex.fill_from = Vector2(0, 0)
	tex.fill_to = Vector2(0, 1)
	tex.width = 8
	tex.height = 256
	var bg := TextureRect.new()
	bg.position = Vector2.ZERO
	bg.size = STAGE
	bg.texture = tex
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_SCALE
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	# 纸面颗粒：只给底色一点纤维感，alpha 压得很低，不参与读字
	UITheme.add_grain(self, Rect2(Vector2.ZERO, STAGE), 0.035)
	# 外框：八角切角 + 四角不对称花饰；舞台不点方铆，免得一圈全是点
	var frame: Control = UIPanelDeco.new()
	frame.position = Vector2.ZERO
	frame.size = STAGE
	add_child(frame)
	(frame as UIPanelDeco).setup(_pal, 22.0, false, false)

func _build_header() -> void:
	_lbl(self, "角色 · 背包", Vector2(24, 12), Vector2(420, 26), FS_EMPH, _pal["ink"])
	_lbl(self, "B 定稿 · 左属性 / 中人物 / 右背包", Vector2(24, 42), Vector2(420, 18),
			FS_TINY, _pal["ink_muted"])
	# 快捷键行并到标题这一行，把 44–88 让给群落浮条，否则浮条会盖住最后两个键
	_lbl(self, "[I] 收起  ·  [Tab] 整理  ·  [J] 图鉴  ·  [Esc] 关闭",
			Vector2(300, 18), Vector2(440, 16), FS_TINY, _pal["ink_faint"])
	_lbl(self, "快捷栏 1–9", Vector2(752, 8), Vector2(140, 14), FS_TINY, _pal["brass"])

## 栏间刻线带（token §6）：左↔中 20px 菱形串、中↔右 12px 三角齿、栏内 8px 菱线。
## 只画在空白缝里，不动任何面板坐标。
func _build_rhythm() -> void:
	var dia: Control = RhythmBand.new()
	dia.position = Vector2(330, 64)
	dia.size = Vector2(20, LEFT_H)
	dia.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dia)
	(dia as RhythmBand).setup("dia", Color(_pal["frame"], 0.30))
	var teeth: Control = RhythmBand.new()
	teeth.position = Vector2(702, 120)
	teeth.size = Vector2(12, 400)
	teeth.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(teeth)
	(teeth as RhythmBand).setup("teeth", Color(_pal["frame"], 0.26))
	# 栏内行间菱线：左栏状态与装备两段之间
	var rule: Control = RhythmBand.new()
	rule.position = Vector2(36, 210)
	rule.size = Vector2(276, 10)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(rule)
	(rule as RhythmBand).setup("rhythm_h", Color(_pal["frame"], 0.34))

func _build_hotbar() -> void:
	_hotbar = Control.new()
	_hotbar.position = Vector2.ZERO
	_hotbar.size = STAGE
	_hotbar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_hotbar)
	for i in 9:
		var b := Button.new()
		b.position = Vector2(HOTBAR_X + float(i) * HOTBAR_STEP, HOTBAR_Y)
		b.size = Vector2(HOTBAR_CELL, HOTBAR_CELL)
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_stylebox_override("normal", _box(_pal["slot1"], _pal["edge16"], 1, 0))
		b.add_theme_stylebox_override("hover", _box(_pal["slot2"], _pal["brass"], 1, 0))
		b.add_theme_stylebox_override("pressed", _box(_pal["slot2"], _pal["brass"], 2, 0))
		b.pressed.connect(_on_hotbar_pressed.bind(i))
		_hotbar.add_child(b)
		var idx := _lbl(b, str(i + 1), Vector2(3, 0), Vector2(20, 14), FS_TINY, _pal["brass"])
		idx.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var icon := Control.new()
		icon.name = "Icon"
		icon.position = Vector2(6, 6)
		icon.size = Vector2(HOTBAR_ICON, HOTBAR_ICON)
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(icon)
		_hotbar_cells.append({"btn": b, "icon": icon})

func _build_left() -> void:
	_left = Control.new()
	_left.position = LEFT_POS
	_left.size = Vector2(LEFT_W, LEFT_H)
	_left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_left)
	_panel(_left, Vector2.ZERO, Vector2(LEFT_W, LEFT_H), _pal["panel2"], Color(0, 0, 0, 0), 0)
	var deco: Control = UIPanelDeco.new()
	deco.position = Vector2.ZERO
	deco.size = Vector2(LEFT_W, LEFT_H)
	_left.add_child(deco)
	(deco as UIPanelDeco).setup(_pal, 12.0, true, true, 0.55)
	_lbl(_left, "状态", Vector2(28, 12), Vector2(80, 18), FS_TINY, _pal["brass"])
	# 四维状态：44 高一行，图标 18 / 标签 13 / 数值 20 / 底部 2 px 条
	var defs := [
		{"key": "hp", "label": "生命", "kind": UIGlyph.KIND_HEART, "color": _pal["c_hp"]},
		{"key": "hunger", "label": "饱食", "kind": UIGlyph.KIND_FOOD, "color": _pal["c_hunger"]},
		{"key": "thirst", "label": "水分", "kind": UIGlyph.KIND_WATER, "color": _pal["c_thirst"]},
		{"key": "warmth", "label": "体温", "kind": UIGlyph.KIND_THERMO, "color": _pal["c_warmth"]},
	]
	for i in defs.size():
		var d: Dictionary = defs[i]
		var row := Control.new()
		row.position = Vector2(0, STAT_Y0 + float(i) * STAT_H)
		row.size = Vector2(LEFT_W, STAT_H)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_left.add_child(row)
		var g: Control = UIGlyph.new()
		g.position = Vector2(12, 9)
		g.size = Vector2(18, 18)
		g.mouse_filter = Control.MOUSE_FILTER_IGNORE
		(g as UIGlyph).setup(String(d["kind"]), d["color"])
		row.add_child(g)
		_lbl(row, String(d["label"]), Vector2(36, 6), Vector2(90, 18), FS_TINY, _pal["ink_muted"])
		var v := _lbl(row, "0", Vector2(150, 1), Vector2(138, 26), FS_EMPH, d["color"],
				HORIZONTAL_ALIGNMENT_RIGHT)
		var track := _panel(row, Vector2(12, 36), Vector2(276, 2), _track_color(), Color(0, 0, 0, 0), 0)
		var fill := _panel(track, Vector2.ZERO, Vector2(0, 2), d["color"], Color(0, 0, 0, 0), 0)
		_stat_rows.append({"key": String(d["key"]), "value": v, "fill": fill, "track": track,
				"color": d["color"]})
	# 分隔刻线（菱形串在第三步换成贴图）
	_panel(_left, Vector2(12, 210), Vector2(276, 1), _pal["row_rule"], Color(0, 0, 0, 0), 0)
	_lbl(_left, "装备 · 8 位", Vector2(12, 224), Vector2(120, 18), FS_TINY, _pal["brass"])
	_lbl(_left, "自动穿最高档", Vector2(156, 226), Vector2(132, 18), FS_TINY, _dim_color(),
			HORIZONTAL_ALIGNMENT_RIGHT)
	var order := ARMOR_ORDER.duplicate()
	order.append("bag")
	for i in order.size():
		var key := String(order[i])
		var row := Button.new()
		row.position = Vector2(0, EQ_Y0 + float(i) * EQ_H)
		row.size = Vector2(LEFT_W, EQ_H)
		row.focus_mode = Control.FOCUS_NONE
		row.add_theme_stylebox_override("normal", _box(_pal["slot1"], Color(0, 0, 0, 0), 0, 0))
		row.add_theme_stylebox_override("hover", _box(_pal["slot2"], Color(0, 0, 0, 0), 0, 0))
		row.add_theme_stylebox_override("pressed", _box(_pal["slot2"], Color(0, 0, 0, 0), 0, 0))
		row.pressed.connect(_on_eq_pressed.bind(key))
		_left.add_child(row)
		_lbl(row, String(SLOT_NAMES[key]), Vector2(0, 13), Vector2(26, 18), FS_TINY,
				_dim_color())
		var icon := Control.new()
		icon.position = Vector2(28, 8)
		icon.size = Vector2(28, 28)
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(icon)
		var nm := _lbl(row, "空置", Vector2(62, 6), Vector2(150, 22), FS_BODY, _pal["ink"])
		var val := _lbl(row, "—", Vector2(190, 10), Vector2(100, 18), FS_TINY, _dim_color(),
				HORIZONTAL_ALIGNMENT_RIGHT)
		var bar := _panel(row, Vector2(0, EQ_H - 1), Vector2(LEFT_W, 1),
				_pal["rule"], Color(0, 0, 0, 0), 0)
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		# 选中：左侧 2px 铜条 + 铜色水洗（对应原型 .on 的 inset 阴影）
		var selbar := _panel(row, Vector2(0, 0), Vector2(2, EQ_H),
				Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0)
		selbar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_eq_rows[key] = {"btn": row, "icon": icon, "name": nm, "val": val, "bar": bar, "sel": selbar}
		_panel(row, Vector2(0, 0), Vector2(2, EQ_H), Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0)
		if key == "bag":
			_bag_row = row
	_left_note = _lbl(_left, "护甲不能手动卸下 · 七位同档才吃套装加成", Vector2(12, 606),
			Vector2(276, 18), FS_TINY, _dim_color())

func _build_middle() -> void:
	_middle = Control.new()
	_middle.size = STAGE
	_middle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_middle)
	# 人物框上方的小标签：只说明这张框是什么，不占数据位
	_lbl(_middle, "着装预览", Vector2(356, 98), Vector2(160, 18), FS_TINY, _dim_color())
	_lbl(_middle, "自动穿最高档", Vector2(516, 98), Vector2(160, 18), FS_TINY, _dim_color(),
			HORIZONTAL_ALIGNMENT_RIGHT)
	# 人物框：受光面渐变 + 2 px 铜框
	var bg := TextureRect.new()
	bg.position = CHAR_POS
	bg.size = CHAR_SIZE
	bg.texture = _portrait_bg()
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_SCALE
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_middle.add_child(bg)
	var frame := _panel(_middle, CHAR_POS, CHAR_SIZE, Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0)
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var cdeco: Control = UIPanelDeco.new()
	cdeco.position = CHAR_POS
	cdeco.size = CHAR_SIZE
	_middle.add_child(cdeco)
	(cdeco as UIPanelDeco).setup(_pal, 16.0, false, true, 0.8)
	# 十字导引线：只在框内，压到 8% 墨色，给人物一个立脚点
	_panel(_middle, Vector2(CHAR_POS.x + 160, CHAR_POS.y + 10), Vector2(1, CHAR_SIZE.y - 20),
			Color(_pal["ink"], 0.10), Color(0, 0, 0, 0), 0)
	_panel(_middle, Vector2(CHAR_POS.x + 10, CHAR_POS.y + 200), Vector2(CHAR_SIZE.x - 20, 1),
			Color(_pal["ink"], 0.10), Color(0, 0, 0, 0), 0)
	_add_character_view(_middle, CHAR_POS, CHAR_SIZE)
	# 行囊
	var pack_icon := Control.new()
	pack_icon.position = PACK_POS
	pack_icon.size = Vector2(22, 22)
	pack_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_middle.add_child(pack_icon)
	pack_icon.set_meta(&"role", "pack_icon")
	_pack_name = _lbl(_middle, "未装备", PACK_POS + Vector2(30, -2), Vector2(210, 22),
			FS_BODY, _pal["ink_muted"])
	_pack_total = _lbl(_middle, "0/0", PACK_POS + Vector2(246, -2), Vector2(74, 22),
			FS_BODY, _pal["ink"], HORIZONTAL_ALIGNMENT_RIGHT)
	var trk := _panel(_middle, PACK_POS + Vector2(0, 30), Vector2(320, 4), _track_color(),
			Color(0, 0, 0, 0), 0)
	_pack_track = trk
	# 护甲总览
	_lbl(_middle, "护甲", SUM_POS + Vector2(0, 0), Vector2(80, 18), FS_TINY, _pal["ink_muted"])
	_armor_total = _lbl(_middle, "0.0", SUM_POS + Vector2(0, 16), Vector2(140, 42), FS_NUM,
			_pal["ink"])
	var rx := SUM_POS.x + 150.0
	_armor_red = _kv(rx, SUM_POS.y + 0, "减伤", "0%")
	_armor_set = _kv(rx, SUM_POS.y + 22, "套装", "未成套")
	# 差几件已经由「着装 n / 7」表达，不再单起一行，免得和档位 pip 抢同一条基线
	_kv(rx, SUM_POS.y + 44, "着装", "0 / 7", "armor_wear")
	_armor_bonus = _kv(rx, SUM_POS.y + 66, "加成", "—")
	# 七片档位 pip
	for i in 7:
		var pip := _panel(_middle, Vector2(356 + float(i) * 30.0, PIP_Y), Vector2(24, 8),
				_pal["paper3"], _pal["edge16"], 1)
		_pips.append(pip)

## 一条「减伤 41%」：标签 13 + 数值 16（铜色高亮由刷新时改）。
func _kv(x: float, y: float, key: String, value: String, role := "") -> Label:
	_lbl(_middle, key, Vector2(x, y), Vector2(56, 18), FS_TINY, _pal["ink_muted"])
	var v := _lbl(_middle, value, Vector2(x + 58, y - 2), Vector2(112, 20), FS_BODY, _pal["ink"])
	if role != "":
		v.set_meta(&"role", role)
	return v

func _build_right() -> void:
	for i in BAG_CATS.size():
		var c: Dictionary = BAG_CATS[i]
		var b := Button.new()
		b.position = CHIP_POS + Vector2(float(i) * CHIP_STEP, 0)
		b.size = Vector2(CHIP_W, CHIP_H)
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(_on_filter_pressed.bind(String(c["id"])))
		add_child(b)
		_chips[String(c["id"])] = b
	_grid = Control.new()
	_grid.position = GRID_POS
	_grid.size = Vector2(BAG_COLS * CELL_STEP, BAG_ROWS * CELL_STEP)
	_grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_grid)
	for i in BAG_CAP_MAX:
		var cell := _cell_button(i)
		cell.position = Vector2(float(i % BAG_COLS) * CELL_STEP, float(i / BAG_COLS) * CELL_STEP)
		_grid.add_child(cell)
	_grid_empty = _lbl(self, "这个分类没有物品", GRID_POS + Vector2(0, 126),
			Vector2(BAG_COLS * CELL_STEP, 20), FS_TINY, _pal["ink_muted"],
			HORIZONTAL_ALIGNMENT_CENTER)
	_grid_empty.visible = false
	_detail = Control.new()
	_detail.position = DETAIL_POS
	_detail.size = DETAIL_SIZE
	_detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_detail)
	var ddeco: Control = UIPanelDeco.new()
	ddeco.position = Vector2.ZERO
	ddeco.size = DETAIL_SIZE
	_detail.add_child(ddeco)
	(ddeco as UIPanelDeco).setup(_pal, 16.0, true, true, 0.55)
	_detail_body = Control.new()
	_detail_body.size = DETAIL_SIZE
	_detail_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_detail.add_child(_detail_body)

func _build_flash() -> void:
	_flash = _lbl(self, "", FLASH_POS, Vector2(264, 18), FS_TINY, _pal["brass"])
	_flash.visible = false
	_flash_timer = Timer.new()
	_flash_timer.one_shot = true
	_flash_timer.wait_time = 2.2
	_flash_timer.timeout.connect(_clear_flash)
	add_child(_flash_timer)
	# 锁定配色开关：锁定后不再跟随 survival 的群落，便于截图/对比。
	_lock_btn = Button.new()
	_lock_btn.position = LOCK_POS
	_lock_btn.size = Vector2(206, 22)
	_lock_btn.focus_mode = Control.FOCUS_NONE
	_btn_font(_lock_btn, FS_TINY)
	_lock_btn.add_theme_color_override("font_color", _pal["ink_faint"])
	_lock_btn.add_theme_stylebox_override("normal", _box(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 0))
	_lock_btn.add_theme_stylebox_override("hover", _box(_pal["hover"], Color(0, 0, 0, 0), 0, 0))
	_lock_btn.pressed.connect(_on_lock_pressed)
	add_child(_lock_btn)
	_refresh_lock_btn()

func _on_lock_pressed() -> void:
	_biome_locked = not _biome_locked
	_refresh_lock_btn()
	if not _biome_locked:
		_pending_biome = ""
		_tick_biome()

func _refresh_lock_btn() -> void:
	if _lock_btn == null:
		return
	_lock_btn.text = "配色：已锁定（%s）" % THEME.name_of(_biome) if _biome_locked else "配色：跟随群落"
	_lock_btn.add_theme_color_override("font_color",
			_pal["brass"] if _biome_locked else _dim_color())

func _on_cand_pressed(n: int) -> void:
	if n <= 0:
		return
	_cand_index = (_cand_index + 1) % n
	_render_detail()

func _build_toast() -> void:
	_toast = Control.new()
	_toast.position = Vector2(500, 48)
	_toast.size = Vector2(242, 38)
	_toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast.modulate.a = 0.0
	add_child(_toast)
	_panel(_toast, Vector2.ZERO, Vector2(242, 38), _pal["slot1"], _pal["frame"], 2)
	_lbl(_toast, "进入群落", Vector2(13, 11), Vector2(72, 18), FS_TINY, _pal["brass"])
	_toast_name = _lbl(_toast, THEME.name_of(_biome), Vector2(83, 7), Vector2(150, 24),
			FS_EMPH, _pal["ink"])
	_toast_timer = Timer.new()
	_toast_timer.one_shot = true
	_toast_timer.wait_time = 1.8
	_toast_timer.timeout.connect(_fade_toast)
	add_child(_toast_timer)

# ---------------------------------------------------------------- 刷新
func refresh() -> void:
	if _grid == null:
		return
	_tools = _menu.get_tools()
	_inventory = _menu.get_inventory()
	_survival = _menu.get_survival()
	_wire_signals()
	var live := _current_biome()
	if not _biome_locked and live != _biome and THEME.has(live):
		_biome = live
		_pal = THEME.palette(_biome)
		_rebuild()
		return
	_refresh_stats()
	_refresh_hotbar()
	_refresh_left()
	_refresh_middle()
	_refresh_filters()
	_rebuild_grid()
	_render_detail()
	_tick_biome()

## 驻留 1.5 s：期间来回换群落只重置计时，不来回闪。
func _tick_biome() -> void:
	if _biome_locked or _biome == "":
		return
	var live := _current_biome()
	if live == _biome:
		_pending_biome = ""
		return
	if live != _pending_biome:
		_pending_biome = live
		_pending_since = Time.get_ticks_msec()
		return
	if Time.get_ticks_msec() - _pending_since >= 1500:
		_pending_biome = ""
		_switch_to(live)

func refresh_stats() -> void:
	_refresh_stats()

func _refresh_stats() -> void:
	if _stat_rows.is_empty() or _survival == null:
		return
	var values := {
		"hp": clampf(float(_survival.get("hp")), 0.0, STAT_MAX),
		"hunger": clampf(float(_survival.get("hunger")), 0.0, STAT_MAX),
		"thirst": clampf(float(_survival.get("thirst")), 0.0, STAT_MAX),
	}
	for row_v in _stat_rows:
		var row: Dictionary = row_v
		var key := String(row["key"])
		var v: Label = row["value"]
		var fill: Panel = row["fill"]
		var track: Panel = row["track"]
		var base: Color = row["color"]
		var low := false
		if key == "warmth":
			var wa := clampf(float(_survival.get("warmth")), WARMTH_MIN, WARMTH_MAX)
			v.text = "%.1f℃" % wa
			low = wa < WARMTH_WARN_LO or wa > WARMTH_WARN_HI
			var t := (wa - WARMTH_MIN) / (WARMTH_MAX - WARMTH_MIN)
			fill.size.x = track.size.x * clampf(t, 0.0, 1.0)
		else:
			var val := float(values[key])
			v.text = "%d" % int(round(val))
			low = (key == "hp" and val <= 25.0) or (key != "hp" and val <= 12.0)
			fill.size.x = track.size.x * val / STAT_MAX
		if bool(_stat_low_flags.get(key, false)) != low:
			_stat_low_flags[key] = low
			var col: Color = _pal["alert"] if low else base
			v.add_theme_color_override("font_color", col)
			fill.add_theme_stylebox_override("panel", _box(col, Color(0, 0, 0, 0), 0, 0))

func _refresh_hotbar() -> void:
	var order := _hotbar_order()
	var equipped := String(_tools.get("equipped")) if _tools != null else ""
	for i in _hotbar_cells.size():
		var cell: Dictionary = _hotbar_cells[i]
		var b: Button = cell["btn"]
		var holder: Control = cell["icon"]
		var id := String(order[i]) if i < order.size() else ""
		var has := _owned(id) if id != "" else false
		for c in holder.get_children():
			holder.remove_child(c)
			c.queue_free()
		if id != "":
			var ic := UIWidgets.icon_node(id, Vector2(HOTBAR_ICON, HOTBAR_ICON))
			ic.modulate.a = 1.0 if has else 0.38
			holder.add_child(ic)
		var on := id != "" and id == equipped
		b.add_theme_stylebox_override("normal", _box(_pal["slot1"] if has else _pal["slot2"],
				_pal["brass"] if on else _pal["edge16"], 2 if on else 1, 0))
		b.tooltip_text = "%s%s" % [ItemDB.item_name(id) if id != "" else "", "" if has else "（未拥有）"]

func _hotbar_order() -> Array:
	if _tools != null:
		var m: Dictionary = _tools.get_script().get_script_constant_map() if _tools.get_script() != null else {}
		var arr: Array = m.get("CYCLE_ORDER", [])
		if not arr.is_empty():
			return arr
	return HOTBAR_FALLBACK

func _on_hotbar_pressed(i: int) -> void:
	var order := _hotbar_order()
	if i >= order.size():
		return
	var id := String(order[i])
	if not _owned(id):
		_flash_note("还没做出%s" % ItemDB.item_name(id))
		return
	var equipped := String(_tools.get("equipped")) if _tools != null else ""
	var next := "" if equipped == id else id
	if _tools.has_method("equip"):
		_tools.call("equip", next)
	_flash_note("已空手" if next == "" else "换到手上：%s" % ItemDB.item_name(id))
	_refresh_hotbar()
	_refresh_left()

func _refresh_left() -> void:
	for key in _eq_rows.keys():
		var row: Dictionary = _eq_rows[key]
		var id := ""
		if key == "bag":
			id = String(_tools.call("equipped_backpack")) if _tools != null and _tools.has_method("equipped_backpack") else ""
		elif _tools != null and _tools.has_method("armor_piece"):
			id = String(_tools.call("armor_piece", key))
		var holder: Control = row["icon"]
		for c in holder.get_children():
			holder.remove_child(c)
			c.queue_free()
		var nm: Label = row["name"]
		var val: Label = row["val"]
		var btn: Button = row["btn"]
		nm.text = (ItemDB.item_name(id) if id != "" else ("未装备" if key == "bag" else "空置"))
		nm.add_theme_color_override("font_color",
				_pal["ink"] if id != "" else _dim_color())
		if id != "":
			holder.add_child(UIWidgets.icon_node(id, Vector2(28, 28)))
		if key == "bag":
			val.text = "容量 %d" % _bag_capacity()
			val.add_theme_color_override("font_color", _pal["brass"])
		elif id != "":
			val.text = "+%.1f" % _armor_value(id)
			val.add_theme_color_override("font_color", _tier_color(id))
		else:
			val.text = "—"
			val.add_theme_color_override("font_color", _dim_color())
		var on: bool = _selected_slot == String(key)
		btn.add_theme_stylebox_override("normal", _box(
				_pal["wash"] if on else Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 0))
		btn.add_theme_stylebox_override("hover", _box(_pal["hover"], Color(0, 0, 0, 0), 0, 0))
		var selbar: Panel = row["sel"]
		selbar.add_theme_stylebox_override("panel",
				_box(_pal["brass"] if on else Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 0))
		var bar: Panel = row["bar"]
		bar.add_theme_stylebox_override("panel",
				_box(_pal["brass"] if on else _pal["rule"], Color(0, 0, 0, 0), 0, 0))

func _on_eq_pressed(key: String) -> void:
	select_slot(key)

func select_slot(slot: String) -> void:
	_selected_slot = slot
	_selected_item = ""
	_cand_index = 0
	_refresh_left()
	_rebuild_grid()
	_render_detail()

func select_item(id: String) -> void:
	_selected_item = ItemDB.canonical(id)
	_selected_slot = ""
	_refresh_left()
	_rebuild_grid()
	_render_detail()

func _refresh_middle() -> void:
	var pack := ""
	if _tools != null and _tools.has_method("equipped_backpack"):
		pack = String(_tools.call("equipped_backpack"))
	var holder: Control = null
	for c in _middle.get_children():
		if c.has_meta(&"role") and String(c.get_meta(&"role")) == "pack_icon":
			holder = c
	if holder != null:
		for c in holder.get_children():
			holder.remove_child(c)
			c.queue_free()
		if pack != "":
			holder.add_child(UIWidgets.icon_node(pack, Vector2(22, 22)))
	_pack_name.text = ItemDB.item_name(pack) if pack != "" else "未装备"
	_pack_name.add_theme_color_override("font_color",
			_pal["ink"] if pack != "" else _pal["ink_muted"])
	var total := _bag_total()
	var cap := maxi(1, _bag_capacity())
	_pack_total.text = "%d/%d" % [total, cap]
	var base_pct := minf(float(BASE_BAG_CAPACITY), float(cap)) / float(cap)
	for c in _pack_track.get_children():
		_pack_track.remove_child(c)
		c.queue_free()
	var base := _panel(_pack_track, Vector2.ZERO, Vector2(320.0 * base_pct, 4),
			Color(_pal["slot2"].r, _pal["slot2"].g, _pal["slot2"].b, 0.9), Color(0, 0, 0, 0), 0)
	base.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if cap > BASE_BAG_CAPACITY:
		_panel(_pack_track, Vector2(320.0 * base_pct, 0),
				Vector2(320.0 * (1.0 - base_pct), 4), _pal["brass"], Color(0, 0, 0, 0), 0)
	var total_armor := 0.0
	var red := 0.0
	if _tools != null and _tools.has_method("armor_total"):
		total_armor = float(_tools.call("armor_total"))
		red = float(_tools.call("armor_reduction"))
	_armor_total.text = "%.1f" % total_armor
	_armor_total.add_theme_color_override("font_color",
			_pal["ink"] if total_armor > 0.0 else _pal["ink_muted"])
	_armor_red.text = "%d%%" % int(round(red * 100.0))
	_armor_red.add_theme_color_override("font_color",
			_pal["brass"] if total_armor > 0.0 else _pal["ink_muted"])
	var set_name := _current_set_name()
	_armor_set.text = set_name
	_armor_set.add_theme_color_override("font_color",
			_pal["brass"] if _is_full_set() else _pal["ink_muted"])
	var worn := _worn_count()
	var bonus := _current_set_bonus()
	_armor_bonus.text = ("+%.1f" % bonus) if bonus > 0.0 else "—"
	_armor_bonus.add_theme_color_override("font_color",
			_pal["brass"] if bonus > 0.0 else _pal["ink_muted"])
	for lbl_v in _middle.get_children():
		if lbl_v is Label and lbl_v.has_meta(&"role") and String(lbl_v.get_meta(&"role")) == "armor_wear":
			(lbl_v as Label).text = "%d / 7" % worn
	for i in _pips.size():
		var id := ""
		if _tools != null and _tools.has_method("armor_piece"):
			id = String(_tools.call("armor_piece", String(ARMOR_ORDER[i])))
		var pip: Panel = _pips[i]
		if id != "":
			pip.add_theme_stylebox_override("panel",
					_box(_tier_color(id), _tier_color(id).darkened(0.25), 1, 0))
		else:
			pip.add_theme_stylebox_override("panel",
					_box(_pal["paper3"], _pal["edge16"], 1, 0))
		pip.tooltip_text = "%s位 · %s" % [String(SLOT_NAMES[ARMOR_ORDER[i]]),
				"空置" if id == "" else ItemDB.item_name(id)]

func _refresh_filters() -> void:
	var counts := _filter_counts()
	for c in BAG_CATS:
		var id := String(c["id"])
		var b: Button = _chips[id]
		for child in b.get_children():
			b.remove_child(child)
			child.queue_free()
		b.text = "%s %d" % [String(c["name"]), int(counts.get(id, 0))]
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		_btn_font(b, FS_TINY)
		var on := _filter == id
		b.add_theme_color_override("font_color", _pal["brass"] if on else _pal["ink_muted"])
		b.add_theme_stylebox_override("normal",
				_box(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 0))
		b.add_theme_stylebox_override("hover",
				_box(_pal["hover"], Color(0, 0, 0, 0), 0, 0))
		var underline := _panel(b, Vector2(0, CHIP_H - 2), Vector2(CHIP_W, 2),
				_pal["brass"] if on else Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0)
		underline.mouse_filter = Control.MOUSE_FILTER_IGNORE

func _on_filter_pressed(cat: String) -> void:
	set_filter(cat)

func set_filter(cat: String) -> void:
	_filter = cat
	_refresh_filters()
	_rebuild_grid()
	_render_detail()

func _cell_button(i: int) -> Button:
	var b := Button.new()
	b.size = Vector2(CELL, CELL)
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_stylebox_override("normal", _box(_pal["cell1"], _pal["edge16"], 1, 0))
	b.add_theme_stylebox_override("hover", _box(_pal["cell2"], _pal["brass"], 1, 0))
	b.add_theme_stylebox_override("pressed", _box(_pal["cell2"], _pal["brass"], 2, 0))
	b.add_theme_stylebox_override("disabled", _box(_pal["cell1"], _pal["edge16"], 1, 0))
	if not b.has_meta(&"wired"):
		b.set_meta(&"wired", true)
		b.pressed.connect(_on_cell_index.bind(i))
	# 图标格缺口：奇数格右上 6 / 偶数格左下 6 / 5n 右上 5 / 7n 右下 4（四档缺口）
	var size_n := 6.0
	var top := true
	var left := false
	if i % 2 == 1:
		top = false
		left = true
	if (i + 1) % 5 == 0:
		size_n = 5.0
		top = true
		left = false
	if (i + 1) % 7 == 0:
		size_n = 4.0
		top = false
		left = false
	var notch := Polygon2D.new()
	if top and not left:
		notch.polygon = PackedVector2Array([Vector2(CELL - size_n, 0), Vector2(CELL, 0),
			Vector2(CELL, size_n)])
	elif left and not top:
		notch.polygon = PackedVector2Array([Vector2(0, CELL - size_n), Vector2(size_n, CELL),
			Vector2(0, CELL)])
	else:
		notch.polygon = PackedVector2Array([Vector2(CELL - size_n, CELL), Vector2(CELL, CELL),
			Vector2(CELL, CELL - size_n)])
	notch.color = _pal["panel3"]
	b.add_child(notch)
	return b

func _on_cell_index(i: int) -> void:
	if i < 0 or i >= _grid.get_child_count():
		return
	var id := String(_grid.get_child(i).get_meta(&"item_id", ""))
	if id != "":
		select_item(id)

func _rebuild_grid() -> void:
	if _grid == null:
		return
	var items := _visible_items()
	var cid := ItemDB.canonical(_selected_item) if _selected_item != "" else ""
	if cid != "" and not items.has(cid):
		_selected_item = String(items[0]) if not items.is_empty() else ""
	for i in BAG_CAP_MAX:
		var b: Button = _grid.get_child(i)
		for c in b.get_children():
			b.remove_child(c)
			c.queue_free()
		b.disabled = true
		b.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.tooltip_text = ""
		b.set_meta(&"item_id", "")
		b.add_theme_stylebox_override("normal", _box(_pal["cell1"], _pal["edge16"], 1, 0))
		b.add_theme_stylebox_override("hover", _box(_pal["cell2"], _pal["brass"], 1, 0))
		if i >= items.size():
			continue
		var id := String(items[i])
		b.disabled = false
		b.mouse_filter = Control.MOUSE_FILTER_STOP
		b.set_meta(&"item_id", id)
		b.tooltip_text = ItemDB.item_name(id)
		var tier := Color(0, 0, 0, 0)
		if ItemDB.category(id) == "armor":
			tier = _tier_color(id)
			b.add_theme_stylebox_override("normal", _box(_pal["cell1"], tier, 1, 0))
		var sel := _selected_slot == "" and _selected_item != "" and ItemDB.canonical(id) == _selected_item
		if sel:
			b.add_theme_stylebox_override("normal", _box(_pal["cell2"], _pal["brass"], 2, 0))
		var ic := UIWidgets.icon_node(id, Vector2(36, 36))
		ic.position = Vector2(6, 6)
		b.add_child(ic)
		var cat := ItemDB.category(id)
		var n := 1
		if cat != "armor" and cat != "tool" and _inventory != null:
			n = int(_inventory.call("count_of", id))
		if n > 1:
			var cnt := _lbl(b, str(n), Vector2(CELL - 26, CELL - 20), Vector2(22, 18),
					FS_TINY, _pal["brass"], HORIZONTAL_ALIGNMENT_RIGHT)
			cnt.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if cat == "armor":
			var badge := Panel.new()
			badge.position = Vector2(CELL - 30, CELL - 17)
			badge.size = Vector2(28, 15)
			badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
			badge.add_theme_stylebox_override("panel", _box(_pal["badge_bg"], tier, 1, 0))
			b.add_child(badge)
			var bv := _lbl(badge, "%.1f" % _armor_value(id), Vector2.ZERO, Vector2(28, 14),
					FS_TINY, tier, HORIZONTAL_ALIGNMENT_CENTER)
			bv.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			bv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_grid_empty.visible = items.is_empty()

func _visible_items() -> Array:
	var out: Array = []
	for id_v in ItemDB.ORDER:
		var id := String(id_v)
		if ItemDB.category(id) == "building":
			continue
		if not BagFilter.matches(id, _filter):
			continue
		if _owned(id) and BagFilter.kind(id) == "equip":
			out.append(id)
			continue
		if _inventory == null:
			continue
		for _i in int(_inventory.call("count_of", id)):
			out.append(id)
	return out

func _filter_counts() -> Dictionary:
	var out := {"all": 0, "equip": 0, "material": 0, "prop": 0}
	for id_v in ItemDB.ORDER:
		var id := String(id_v)
		if ItemDB.category(id) == "building":
			continue
		var kind := BagFilter.kind(id)
		var has := (_owned(id) if kind == "equip" else false)
		if not has and _inventory != null:
			has = int(_inventory.call("count_of", id)) > 0
		if not has:
			continue
		out[kind] = int(out[kind]) + 1
		out["all"] = int(out["all"]) + 1
	return out

func _owned(id: String) -> bool:
	if _tools == null or not _tools.has_method("has_tool"):
		return false
	return bool(_tools.call("has_tool", id))

func _bag_total() -> int:
	return int(_inventory.call("total")) if _inventory != null else 0

func _bag_capacity() -> int:
	var cap := 0
	if _inventory != null:
		cap = int(_inventory.get("capacity"))
	if cap <= 0 and _tools != null and _tools.has_method("bag_capacity"):
		cap = int(_tools.call("bag_capacity"))
	return maxi(0, cap)

# ---------------------------------------------------------------- 详情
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
	_lbl(_detail_body, "背包", Vector2(24, 10), Vector2(320, 26), FS_EMPH, _pal["ink"])
	_lbl(_detail_body, "点左侧装备行看候选 · 点背包格看物品", Vector2(14, 38),
			Vector2(444, 18), FS_TINY, _pal["ink_muted"])
	_panel(_detail_body, Vector2(14, 62), Vector2(444, 1), _pal["row_rule"], Color(0, 0, 0, 0), 0)
	# 上段：容量真值 + 用量条（数据全部来自 inventory，不另算）
	_lbl(_detail_body, "当前用量", Vector2(14, 72), Vector2(120, 18), FS_TINY, _pal["ink_muted"])
	var total := _bag_total()
	var cap := maxi(1, _bag_capacity())
	_lbl(_detail_body, "%d/%d" % [total, _bag_capacity()], Vector2(14, 88), Vector2(160, 24),
			FS_EMPH, _pal["ink"])
	var track := _panel(_detail_body, Vector2(14, 118), Vector2(444, 4), _track_color(),
			Color(0, 0, 0, 0), 0)
	_panel(track, Vector2.ZERO, Vector2(444.0 * clampf(float(total) / float(cap), 0.0, 1.0), 4),
			_pal["brass"], Color(0, 0, 0, 0), 0)
	# 下段：四分类件数，与顶部筛选同一口径
	var counts := _filter_counts()
	var rows := [["全部", "all"], ["装备", "equip"], ["材料", "material"], ["道具", "prop"]]
	var y := 140.0
	for r_v in rows:
		var r: Array = r_v
		_lbl(_detail_body, String(r[0]), Vector2(14, y), Vector2(120, 18), FS_TINY, _pal["ink_muted"])
		_lbl(_detail_body, str(int(counts.get(String(r[1]), 0))), Vector2(368, y - 3),
				Vector2(90, 20), FS_BODY, _pal["ink"], HORIZONTAL_ALIGNMENT_RIGHT)
		_panel(_detail_body, Vector2(14, y + 21), Vector2(444, 1), _pal["rule"],
				Color(0, 0, 0, 0), 0)
		y += 24.0
	_lbl(_detail_body, "护甲自动穿最高档 · 食物归道具", Vector2(14, 244),
			Vector2(444, 18), FS_TINY, _dim_color())

func _render_item_detail(id: String) -> void:
	var d := ItemDB.get_item(id)
	var cat := ItemDB.category(id)
	var holder := Control.new()
	holder.position = Vector2(14, 72)
	holder.size = Vector2(56, 56)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_detail_body.add_child(holder)
	holder.add_child(UIWidgets.icon_node(id, Vector2(56, 56)))
	_lbl(_detail_body, String(d.get("name", id)), Vector2(24, 10), Vector2(320, 26),
			FS_EMPH, _pal["ink"])
	var held := 0
	if cat == "tool" or cat == "armor":
		held = 1 if _owned(id) else 0
	elif _inventory != null:
		held = int(_inventory.call("count_of", id))
	_lbl(_detail_body, "%s · 持有 %d 件" % [ItemDB.category_name(cat), held],
			Vector2(14, 38), Vector2(444, 18), FS_TINY, _pal["ink_muted"])
	_panel(_detail_body, Vector2(14, 62), Vector2(444, 1), _pal["row_rule"], Color(0, 0, 0, 0), 0)
	var use := String(d.get("use", d.get("desc", "")))
	var desc := _lbl(_detail_body, use, Vector2(80, 74), Vector2(380, 46), FS_BODY,
			_pal["ink_soft"])
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_panel(_detail_body, Vector2(14, 130), Vector2(444, 1), _pal["rule"], Color(0, 0, 0, 0), 0)
	_lbl(_detail_body, "用途", Vector2(14, 136), Vector2(44, 18), FS_TINY, _pal["ink_muted"])
	var line := "用于合成"
	if cat == "food":
		line = "可食用 · 恢复饱食"
	elif cat == "armor":
		line = "护甲 %.1f · %s" % [_armor_value(id), _tier_name(id)]
	elif cat == "tool":
		var td: Dictionary = _tools.call("tool_def", id) if _tools != null else {}
		line = "伤害 %.1f" % float(td.get("damage", 1.0))
		if td.has("mine"):
			line += " · 采矿 %.1f×" % float(td.get("mine", 0.0))
		if td.has("chop"):
			line += " · 砍树 %.1f×" % float(td.get("chop", 0.0))
	elif cat != "material":
		line = "随身道具 · 不占装备位"
	_lbl(_detail_body, line, Vector2(62, 132), Vector2(396, 22), FS_BODY, _pal["ink_soft"])
	if cat == "tool":
		var equipped := String(_tools.get("equipped")) if _tools != null else ""
		var on := equipped == id
		var btn := Button.new()
		btn.position = Vector2(372, 126)
		btn.size = Vector2(86, 24)
		btn.text = "卸下" if on else "装备"
		btn.focus_mode = Control.FOCUS_NONE
		_btn_font(btn, FS_TINY)
		btn.add_theme_color_override("font_color", _pal["brass"])
		btn.add_theme_stylebox_override("normal", _box(_pal["hover"], _pal["brass"], 1, 0))
		btn.add_theme_stylebox_override("hover", _box(_pal["slot2"], _pal["brass"], 1, 0))
		btn.pressed.connect(_on_tool_action.bind(id, not on))
		_detail_body.add_child(btn)
	_panel(_detail_body, Vector2(14, 164), Vector2(444, 1), _pal["rule"], Color(0, 0, 0, 0), 0)
	_lbl(_detail_body, "背包用量", Vector2(14, 172), Vector2(160, 18), FS_TINY, _pal["ink_muted"])
	_lbl(_detail_body, "%d/%d" % [_bag_total(), _bag_capacity()], Vector2(14, 190),
			Vector2(200, 22), FS_BODY, _pal["ink"])
	var track := _panel(_detail_body, Vector2(14, 218), Vector2(444, 4), _track_color(),
			Color(0, 0, 0, 0), 0)
	_panel(track, Vector2.ZERO, Vector2(444.0 * clampf(float(_bag_total()) / float(maxi(1, _bag_capacity())), 0.0, 1.0), 4),
			_pal["brass"], Color(0, 0, 0, 0), 0)
	var foot := "拥有即自动穿着最高档；点左侧同部位一行看候选对比。"
	if cat == "tool":
		foot = "工具在顶部快捷栏可装备 / 卸下（点击或 1–9）。"
	elif cat != "armor":
		foot = "进背包即计入容量，按件占格。"
	var fl := _lbl(_detail_body, foot, Vector2(14, 232), Vector2(444, 36), FS_TINY, _pal["ink_muted"])
	fl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

func _render_slot_detail(slot: String) -> void:
	if slot == "bag":
		_render_bag_detail()
		return
	var cur := ""
	if _tools != null and _tools.has_method("armor_piece"):
		cur = String(_tools.call("armor_piece", slot))
	var slot_name := String(SLOT_NAMES.get(slot, slot))
	_lbl(_detail_body, "%s部位" % slot_name, Vector2(24, 10), Vector2(320, 26), FS_EMPH, _pal["ink"])
	_lbl(_detail_body, "七位护甲之一 · 自动穿最高档 · 同档整套才有加成", Vector2(14, 38),
			Vector2(444, 18), FS_TINY, _pal["ink_muted"])
	_panel(_detail_body, Vector2(14, 62), Vector2(444, 1), _pal["row_rule"], Color(0, 0, 0, 0), 0)
	var cands := _armor_candidates(slot, cur)
	var cand := String(cands[_cand_index % cands.size()]) if not cands.is_empty() else ""
	_lbl(_detail_body, "当前", Vector2(90, 68), Vector2(150, 18), FS_TINY, _pal["ink_muted"])
	_lbl(_detail_body, "候选", Vector2(250, 68), Vector2(150, 18), FS_TINY, _pal["ink_muted"])
	_lbl(_detail_body, "差值", Vector2(380, 68), Vector2(78, 18), FS_TINY, _pal["ink_muted"],
			HORIZONTAL_ALIGNMENT_RIGHT)
	_lbl(_detail_body, "空置" if cur == "" else ItemDB.item_name(cur), Vector2(90, 84),
			Vector2(150, 22), FS_BODY, _pal["ink_muted"] if cur == "" else _pal["ink"])
	if cand != "" and cands.size() > 1:
		# 候选可点：点名字换下一件备件（当前选择下标回绕）。
		var cb := Button.new()
		cb.position = Vector2(250, 82)
		cb.size = Vector2(126, 22)
		cb.text = ItemDB.item_name(cand)
		cb.alignment = HORIZONTAL_ALIGNMENT_LEFT
		cb.focus_mode = Control.FOCUS_NONE
		_btn_font(cb, FS_BODY)
		cb.add_theme_color_override("font_color", _pal["ink_soft"])
		cb.add_theme_stylebox_override("normal", _box(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 0))
		cb.add_theme_stylebox_override("hover", _box(_pal["hover"], Color(0, 0, 0, 0), 0, 0))
		cb.tooltip_text = "点击换看下一件同类备件（共 %d 件）" % cands.size()
		cb.pressed.connect(_on_cand_pressed.bind(cands.size()))
		_detail_body.add_child(cb)
		_cand_btn = cb
	else:
		_lbl(_detail_body, "无备件" if cand == "" else ItemDB.item_name(cand), Vector2(250, 84),
				Vector2(126, 22), FS_BODY, _pal["ink_muted"] if cand == "" else _pal["ink_soft"])
	_lbl(_detail_body, "已拥有 %d 件" % (cands.size() + (0 if cur == "" else 1)),
			Vector2(380, 86), Vector2(78, 18), FS_TINY, _pal["ink_muted"],
			HORIZONTAL_ALIGNMENT_RIGHT)
	_panel(_detail_body, Vector2(14, 110), Vector2(444, 1), _pal["rule"], Color(0, 0, 0, 0), 0)
	var cur_v := _armor_value(cur)
	var cand_v := _armor_value(cand) if cand != "" else 0.0
	var cur_set := _current_set_name()
	var cand_set := _set_after(slot, cand) if cand != "" else "—"
	var total_now := float(_tools.call("armor_total")) if _tools != null and _tools.has_method("armor_total") else 0.0
	var cur_red := _reduction_for(total_now)
	var cand_red := _reduction_for(total_now - cur_v + cand_v) if cand != "" else 0.0
	_row3(0, "护甲值", "%.1f" % cur_v, "%.1f" % cand_v,
			_delta_num(cand_v - cur_v) if cand != "" else "—")
	_row3(1, "套装档位", _tier_name(cur) if cur != "" else "空置",
			_tier_name(cand) if cand != "" else "—", _delta_tier(cur, cand) if cand != "" else "—")
	_row3(2, "换后套装", cur_set, cand_set,
			("整套" if cand_set.ends_with("套") and cand_set != "未成套" else "混搭")
			if cand != "" else "—")
	_row3(3, "减伤", "%d%%" % int(round(cur_red * 100.0)),
			("%d%%" % int(round(cand_red * 100.0))) if cand != "" else "—",
			_delta_pct(cand_red - cur_red) if cand != "" else "—")
	_panel(_detail_body, Vector2(14, 208), Vector2(444, 1), _pal["rule"], Color(0, 0, 0, 0), 0)
	var scale := maxf(maxf(cur_v, cand_v), 0.1)
	_compare_bar(214, "当前", cur_v, scale, _tier_color(cur) if cur != "" else _dim_color())
	_compare_bar(230, "候选", cand_v, scale, _tier_color(cand) if cand != "" else _dim_color())
	var note := _lbl(_detail_body,
			"按护甲值自动穿最高件，不能手动卸下；候选取同部位档位最高的一件。"
			if cand != "" else "这一位还没有备件；做出更高档会自动换上。",
			Vector2(14, 248), Vector2(444, 18), FS_TINY, _dim_color())
	note.autowrap_mode = TextServer.AUTOWRAP_OFF

func _render_bag_detail() -> void:
	var pack := ""
	if _tools != null and _tools.has_method("equipped_backpack"):
		pack = String(_tools.call("equipped_backpack"))
	_lbl(_detail_body, "背包部位", Vector2(24, 10), Vector2(320, 26), FS_EMPH, _pal["ink"])
	_lbl(_detail_body, "行囊决定背包容量 · 永久升级", Vector2(14, 38), Vector2(444, 18),
			FS_TINY, _pal["ink_muted"])
	_panel(_detail_body, Vector2(14, 62), Vector2(444, 1), _pal["row_rule"], Color(0, 0, 0, 0), 0)
	_lbl(_detail_body, "当前", Vector2(14, 78), Vector2(60, 18), FS_TINY, _pal["ink_muted"])
	_lbl(_detail_body, ItemDB.item_name(pack) if pack != "" else "未装备", Vector2(78, 74),
			Vector2(240, 24), FS_BODY, _pal["ink"])
	_lbl(_detail_body, "容量 %d" % _bag_capacity(), Vector2(310, 78), Vector2(148, 18),
			FS_TINY, _pal["brass"], HORIZONTAL_ALIGNMENT_RIGHT)
	_panel(_detail_body, Vector2(14, 112), Vector2(444, 1), _pal["rule"], Color(0, 0, 0, 0), 0)
	_lbl(_detail_body, "用量", Vector2(14, 126), Vector2(60, 18), FS_TINY, _pal["ink_muted"])
	_lbl(_detail_body, "%d/%d" % [_bag_total(), _bag_capacity()], Vector2(78, 122),
			Vector2(200, 22), FS_BODY, _pal["ink"])
	var track := _panel(_detail_body, Vector2(14, 156), Vector2(444, 4), _track_color(),
			Color(0, 0, 0, 0), 0)
	_panel(track, Vector2.ZERO, Vector2(444.0 * clampf(float(_bag_total()) / float(maxi(1, _bag_capacity())), 0.0, 1.0), 4),
			_pal["brass"], Color(0, 0, 0, 0), 0)
	_lbl(_detail_body, "背包是永久升级，不占装备位；容量读存档真值，本页不修改。",
			Vector2(14, 176), Vector2(444, 40), FS_TINY, _pal["ink_muted"])

func _row3(i: int, label: String, cur: String, cand: String, delta: String) -> void:
	var y := 116.0 + float(i) * 23.0
	if i > 0:
		_panel(_detail_body, Vector2(14, y - 4), Vector2(444, 1), _pal["rule"], Color(0, 0, 0, 0), 0)
	_lbl(_detail_body, label, Vector2(14, y), Vector2(74, 18), FS_TINY, _pal["ink_muted"])
	_lbl(_detail_body, cur, Vector2(90, y - 2), Vector2(150, 22), FS_BODY, _pal["ink"])
	_lbl(_detail_body, cand, Vector2(250, y - 2), Vector2(126, 22), FS_BODY, _pal["ink_soft"])
	_lbl(_detail_body, delta, Vector2(380, y), Vector2(78, 18), FS_TINY,
			_pal["brass"] if delta != "—" and delta != "同档" else _pal["ink_muted"],
			HORIZONTAL_ALIGNMENT_RIGHT)

func _compare_bar(y: float, label: String, value: float, scale: float, col: Color) -> void:
	_lbl(_detail_body, label, Vector2(14, y - 2), Vector2(48, 18), FS_TINY, _pal["ink_muted"])
	var track := _panel(_detail_body, Vector2(66, y), Vector2(296, 8), _pal["paper3"],
			Color(0, 0, 0, 0), 0)
	_panel(track, Vector2.ZERO, Vector2(296.0 * clampf(value / scale, 0.0, 1.0), 8), col,
			Color(0, 0, 0, 0), 0)
	_lbl(_detail_body, "%.1f" % value, Vector2(366, y - 3), Vector2(92, 18), FS_TINY,
			_pal["ink_soft"], HORIZONTAL_ALIGNMENT_RIGHT)

func _on_tool_action(id: String, equip_it: bool) -> void:
	if _tools == null or not _tools.has_method("equip"):
		return
	_tools.call("equip", id if equip_it else "")
	_flash_note("换到手上：%s" % ItemDB.item_name(id) if equip_it else "已空手")
	_refresh_hotbar()
	_refresh_left()
	_render_detail()

# ---------------------------------------------------------------- 数据
func _worn_count() -> int:
	var n := 0
	if _tools != null and _tools.has_method("armor_piece"):
		for slot in ARMOR_ORDER:
			if String(_tools.call("armor_piece", slot)) != "":
				n += 1
	return n

func _slot_of(id: String) -> String:
	if _tools != null and _tools.has_method("tool_def"):
		return String((_tools.call("tool_def", id) as Dictionary).get("slot", ""))
	return ""

func _armor_value(id: String) -> float:
	if id == "" or _tools == null or not _tools.has_method("tool_def"):
		return 0.0
	return float((_tools.call("tool_def", id) as Dictionary).get("armor", 0.0))

func _tier_name(id: String) -> String:
	var t := String(id).split("_")[0]
	return String(ARMOR_SET_NAMES.get(t, t))

func _tier_color(id: String) -> Color:
	var t := String(id).split("_")[0]
	return _pal.get("tier_" + t, _pal["ink_faint"])

func _armor_candidates(slot: String, current: String) -> Array:
	var out: Array = []
	for id_v in ItemDB.ORDER:
		var id := String(id_v)
		if ItemDB.category(id) != "armor" or id == current or not _owned(id):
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

func _is_full_set() -> bool:
	var n := _current_set_name()
	return n != "未成套" and n != "混搭" and n.ends_with("套")

func _set_after(slot: String, id: String) -> String:
	var tiers := {}
	var worn := 0
	for s in ARMOR_ORDER:
		var pid := id if s == slot else ""
		if s != slot and _tools != null and _tools.has_method("armor_piece"):
			pid = String(_tools.call("armor_piece", s))
		if pid != "":
			worn += 1
			tiers[String(pid).split("_")[0]] = true
	if worn == 0:
		return "未成套"
	if tiers.size() == 1:
		return "%s套" % String(ARMOR_SET_NAMES.get(String(tiers.keys()[0]), ""))
	return "混搭"

func _tier_index(id: String) -> int:
	return TIER_ORDER.find(String(id).split("_")[0])

func _reduction_for(total: float) -> float:
	if total <= 0.0:
		return 0.0
	return total / (total + _armor_k())

func _armor_k() -> float:
	if _tools == null or _tools.get_script() == null:
		return 12.0
	return float((_tools.get_script().get_script_constant_map()).get("ARMOR_K", 12.0))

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

# ---------------------------------------------------------------- 小件
func _lbl(parent: Node, text: String, pos: Vector2, size_px: Vector2, fs: int, col: Color,
		align := HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var l := Label.new()
	l.text = text
	l.position = pos
	l.size = size_px
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", maxi(FS_TINY, fs))
	l.add_theme_font_override("font", _ui_font(maxi(FS_TINY, fs)))
	l.add_theme_color_override("font_color", col)
	l.horizontal_alignment = align
	l.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	l.clip_text = true
	parent.add_child(l)
	return l

func _ui_font(fs: int) -> Font:
	if _font_body == null:
		_font_body = FontVariation.new()
		_font_body.base_font = ThemeDB.fallback_font
		_font_body.variation_embolden = 0.40
		_font_num = FontVariation.new()
		_font_num.base_font = ThemeDB.fallback_font
		_font_num.variation_embolden = 0.24
	return _font_num if fs >= FS_NUM else _font_body

## 浅底上 faint 只有 3.3:1，凡是 13px 的功能性文字一律改用 muted；
## 深底保持 faint 的层次，免得次要信息全部提亮抢主线。
func _dim_color() -> Color:
	return _pal["ink_faint"] if bool(_pal.get("dark", true)) else _pal["ink_muted"]

## 手工建的 Button 也要吃到同一档字重，否则筛选/按钮会比旁边标签细一圈。
func _btn_font(b: Button, fs: int) -> void:
	b.add_theme_font_override("font", _ui_font(fs))
	b.add_theme_font_size_override("font_size", maxi(FS_TINY, fs))

func _panel(parent: Node, pos: Vector2, size_px: Vector2, bg: Color, edge: Color,
		width: int) -> Panel:
	var p := Panel.new()
	p.position = pos
	p.size = size_px
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_theme_stylebox_override("panel", _box(bg, edge, width, 0))
	parent.add_child(p)
	return p

func _box(bg: Color, edge: Color, width: int, radius: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = edge
	sb.set_border_width_all(width)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = 0
	sb.content_margin_right = 0
	sb.content_margin_top = 0
	sb.content_margin_bottom = 0
	return sb

func _track_color() -> Color:
	return Color(_pal["ink"].r, _pal["ink"].g, _pal["ink"].b, 0.24)

func _flash_note(text: String) -> void:
	if _flash == null:
		return
	_flash.text = text
	_flash.visible = text != ""
	if _left_note != null:
		_left_note.visible = text == ""
	if _flash_timer != null:
		_flash_timer.start()

func _clear_flash() -> void:
	if _flash != null:
		_flash.text = ""
		_flash.visible = false
	if _left_note != null:
		_left_note.visible = true

func show_biome_toast() -> void:
	if _toast == null:
		return
	_toast_name.text = THEME.name_of(_biome)
	_toast.modulate.a = 1.0
	if _toast_timer != null:
		_toast_timer.start()

func _fade_toast() -> void:
	if _toast == null:
		return
	var tw := create_tween()
	tw.tween_property(_toast, "modulate:a", 0.0, 0.32)

# ---------------------------------------------------------------- 3D 预览
func _portrait_bg() -> GradientTexture2D:
	var g := Gradient.new()
	g.set_color(0, _pal["panel1b"])
	g.set_color(1, _pal["panel3"])
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.40)
	t.fill_to = Vector2(1.0, 1.0)
	t.width = 256
	t.height = 256
	return t

func _add_character_view(parent: Control, pos: Vector2, box: Vector2) -> void:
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
	e.background_color = _pal["panel2"]
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.96, 0.92, 0.84)
	e.ambient_light_energy = 1.15
	env.environment = e
	world.add_child(env)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-34.0, -28.0, 0.0)
	key.light_color = Color(1.0, 0.92, 0.78)
	key.light_energy = 1.35
	world.add_child(key)
	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-18.0, 174.0, 0.0)
	rim.light_color = Color(0.98, 0.86, 0.66)
	rim.light_energy = 0.55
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
	_tick_biome()
	if _gear_signature() != _gear_sig:
		_rebuild_preview_gear()
		_refresh_left()
		_refresh_hotbar()
		_refresh_middle()
		_rebuild_grid()
		_render_detail()

# ---------------------------------------------------------------- 兼容旧调用
func is_manage() -> bool:
	return false

func set_manage(_on: bool, _instant := false) -> void:
	pass

func toggle_manage() -> void:
	pass

func is_bag_open() -> bool:
	return false

func _select_bag_item(id: String, _ord := 0) -> void:
	select_item(id)

# ---------------------------------------------------------------- 刻线带
## 栏间装饰：只吃色值与几何，不承载任何数据；缺色时整条不画。
class RhythmBand extends Control:
	var kind := "dia"
	var tint := Color(1, 1, 1, 0.3)

	func setup(k: String, c: Color) -> void:
		kind = k
		tint = c
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		queue_redraw()

	func _draw() -> void:
		if kind == "dia":
			var cx := size.x * 0.5
			var y := 4.0
			while y < size.y - 10.0:
				draw_line(Vector2(cx, y), Vector2(cx, y + 6.0), tint, 1.0)
				_diamond(Vector2(cx, y + 10.0), 4.5, tint)
				y += 24.0
		elif kind == "teeth":
			var y := 0.0
			while y < size.y - 8.0:
				draw_colored_polygon(PackedVector2Array([Vector2(size.x, y),
					Vector2(2.0, y + 4.0), Vector2(size.x, y + 8.0)]), tint)
				y += 12.0
		else:
			var cy := size.y * 0.5
			draw_line(Vector2(0, cy), Vector2(size.x, cy), tint, 1.0)
			_diamond(Vector2(size.x * 0.5, cy), 3.5, tint)
			_diamond(Vector2(size.x * 0.5 - 14.0, cy), 2.5, tint)
			_diamond(Vector2(size.x * 0.5 + 14.0, cy), 2.5, tint)

	func _diamond(c: Vector2, r: float, c2: Color) -> void:
		draw_colored_polygon(PackedVector2Array([Vector2(c.x, c.y - r), Vector2(c.x + r, c.y),
			Vector2(c.x, c.y + r), Vector2(c.x - r, c.y)]), c2)
