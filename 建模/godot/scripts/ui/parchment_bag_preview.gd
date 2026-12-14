# -*- coding: utf-8 -*-
## 「兽皮卷」背包页真机预览（F7 开关）。
##
## 与书版相比，整套语言换了：
##   1. 对开册子 → 横向长卷：两端木轴，皮面从轴上卷出来。上下边缘是撕的，有两处
##      缺角、一圈毛口、几块烫焦的斑。字是楷体，不是印刷黑体。
##   2. 印刷线 → 手绘线：框线断成几笔，端点抖 1~2px，角上接不上。
##   3. 账本格 → 速写格：有东西的格画完整草框，空格只点四个角当记号。
##   4. 亮纸墨字 → 皮面刻字：字是深褐，外面一圈浅褐，读成刻进去被光咬着。
##
## 数据与交互同书版：读 inventory / tools，能点分类、点格子。
extends Control

const STAGE_SIZE := Vector2(1600, 900)

const SC_X0 := 150.0
const SC_X1 := 1450.0
const SC_Y0 := 110.0
const SC_Y1 := 790.0
const AXLE_W := 56.0
const FACE_X0 := 206.0
const FACE_X1 := 1394.0

const CAT_X := 246.0
const CAT_Y := 300.0
const DIV1 := 480.0
const DIV2 := 1132.0
const ITEM_X := 512.0
const ITEM_Y := 276.0
const CELL := Vector2(68, 86)
const GAP := 9.0
const COLS := 8
const ROWS := 4
const DET_X := 1150.0
const DET_W := 232.0

const DESK := Color(0.010, 0.009, 0.007, 0.94)
const HIDE := Color(0.286, 0.186, 0.108, 1.0)
const HIDE_HI := Color(0.372, 0.258, 0.160, 1.0)
const HIDE_EDGE := Color(0.156, 0.096, 0.050, 1.0)
const SOOT := Color(0.068, 0.042, 0.020, 1.0)
const INK := Color(0.040, 0.026, 0.012, 1.0)
const INK_SOFT := Color(0.040, 0.026, 0.012, 0.40)
const INK_FAINT := Color(0.040, 0.026, 0.012, 0.26)
const BRASS := Color(0.784, 0.643, 0.294, 1.0)
const BRASS_DIM := Color(0.424, 0.312, 0.132, 1.0)
const SANGUINE := Color(0.470, 0.126, 0.086, 1.0)
const BONE := Color(0.026, 0.017, 0.007, 1.0)
const BODY := Color(0.046, 0.031, 0.015, 1.0)
const MUTED := Color(0.070, 0.048, 0.026, 1.0)
const DIM := Color(0.094, 0.068, 0.038, 1.0)
const FAINT := Color(0.124, 0.094, 0.060, 1.0)

const WOOD := Color(0.150, 0.094, 0.052, 1.0)
const WOOD_DARK := Color(0.064, 0.036, 0.018, 1.0)
const WOOD_LIT := Color(0.226, 0.152, 0.090, 1.0)

const ROW_MARK := ["甲", "乙", "丙", "丁"]
const CATS := [
	{"id": "all", "name": "全部"},
	{"id": "tool", "name": "工具"},
	{"id": "material", "name": "材料"},
	{"id": "food", "name": "食物"},
	{"id": "container", "name": "容器"},
]

var _stage: Control
var _backdrop: ColorRect
var _left: Control
var _items: Control
var _detail: Control

var _font: FontFile

var _inv: Node
var _tools: Node
var _day: Node
var _hud: Node
var _minimap: CanvasLayer
var _hud_was := true
var _minimap_was := true

var _filter := "all"
var _selected := ""
var _open := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false

	# 皮卷上的字用楷体：系统自带 simkai，取不到就退回默认字。
	var ff := FontFile.new()
	if ff.load_dynamic_font("C:/Windows/Fonts/simkai.ttf") == OK:
		_font = ff

	_inv = get_tree().get_first_node_in_group(&"inventory")
	_tools = get_tree().get_first_node_in_group(&"tools")
	_day = get_tree().get_first_node_in_group(&"day_night")
	var cs := get_tree().current_scene
	if cs != null:
		_hud = cs.get_node_or_null("HUD")
		_minimap = cs.get_node_or_null("Minimap") as CanvasLayer

	_backdrop = ColorRect.new()
	_backdrop.color = DESK
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_backdrop)

	_stage = Control.new()
	_stage.size = STAGE_SIZE
	_stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_stage)
	_stage.draw.connect(_on_stage_draw)

	_left = _layer(_stage)
	_items = _layer(_stage)
	_detail = _layer(_stage)

	_fit()
	get_viewport().size_changed.connect(_fit)


func _layer(parent: Control) -> Control:
	var c := Control.new()
	c.size = STAGE_SIZE
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(c)
	return c


func _fit() -> void:
	var vp := get_viewport_rect().size
	var s := minf(vp.x / STAGE_SIZE.x, vp.y / STAGE_SIZE.y)
	_stage.scale = Vector2(s, s)
	_stage.position = (vp - STAGE_SIZE * s) * 0.5
	_backdrop.size = vp


# ------------------------------------------------------------------ 输入
func _input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var ke := event as InputEventKey
	if not ke.pressed or ke.echo:
		return
	if ke.physical_keycode == KEY_F7:
		if _open:
			_close()
		else:
			_open_preview()
		get_viewport().set_input_as_handled()
		return
	if _open and ke.physical_keycode == KEY_ESCAPE:
		_close()
		get_viewport().set_input_as_handled()


func _open_preview() -> void:
	_open = true
	visible = true
	if _hud != null:
		_hud_was = bool(_hud.get("visible"))
		(_hud as CanvasLayer).visible = false
	if _minimap != null:
		_minimap_was = _minimap.visible
		_minimap.visible = false
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_inv = get_tree().get_first_node_in_group(&"inventory")
	_tools = get_tree().get_first_node_in_group(&"tools")
	_selected = ""
	refresh()


func _close() -> void:
	_open = false
	visible = false
	if _hud != null:
		(_hud as CanvasLayer).visible = _hud_was
	if _minimap != null:
		_minimap.visible = _minimap_was


# ------------------------------------------------------------------ 刷新
func refresh() -> void:
	if _stage == null:
		return
	_build_left()
	_build_items()
	_build_detail()
	_stage.queue_redraw()


func _build_left() -> void:
	_clear(_left)
	var day := "第 1 天"
	if _day != null:
		var ds := float(_day.get("days"))
		var sn := String(_day.call("season_name")) if _day.has_method("season_name") else ""
		day = "第 %d 天 · %s" % [int(floor(ds)) + 1, sn] if sn != "" else "第 %d 天" % [int(floor(ds)) + 1]

	_lbl(_left, "叠墟", 42, BONE, Vector2(CAT_X, SC_Y0 + 26), Vector2(280, 56))
	_lbl(_left, "兽皮卷", 15, BODY, Vector2(CAT_X + 2, SC_Y0 + 92), Vector2(280, 22))
	_lbl(_left, day, 14, MUTED, Vector2(CAT_X + 2, SC_Y0 + 120), Vector2(280, 20))

	_lbl(_left, "分类", 15, BODY, Vector2(CAT_X, SC_Y0 + 162), Vector2(140, 22))
	var sy := CAT_Y + 10
	for c in CATS:
		var id := String(c["id"])
		var on := _filter == id
		var b := _cat_button(String(c["name"]), str(_owned_count(id)), on)
		b.position = Vector2(CAT_X - 8, sy)
		b.size = Vector2(186, 34)
		b.pressed.connect(_on_filter.bind(id))
		_left.add_child(b)
		sy += 41.0

	var total := int(_inv.call("total")) if _inv != null else 0
	var cap := int(_inv.get("capacity")) if _inv != null else 45
	var kinds := 0
	if _inv != null:
		var cv = _inv.get("counts")
		if cv is Dictionary:
			kinds = (cv as Dictionary).size()
	var eq := String(_tools.get("equipped")) if _tools != null else ""
	var eq_name := ItemDB.item_name(eq) if eq != "" else "空手"

	_lbl(_left, "今日", 15, BODY, Vector2(CAT_X, SC_Y0 + 484), Vector2(140, 22))
	var notes := [
		"负重 %d / %d" % [total, cap],
		"种类 %d · 工具 %d 把" % [kinds, _owned_count("tool")],
		"手上：%s" % eq_name,
	]
	var ty := SC_Y0 + 516
	for n in notes:
		_lbl(_left, "· " + n, 13, DIM, Vector2(CAT_X + 2, ty), Vector2(220, 19))
		ty += 26

	var sign := _lbl(_left, "F7 卷起", 13, DIM, Vector2(CAT_X, SC_Y1 - 74), Vector2(120, 20))
	sign.pivot_offset = Vector2(0, 10)
	sign.rotation = -0.030
	_lbl(_left, "第十二卷", 13, MUTED, Vector2(CAT_X + 116, SC_Y1 - 72), Vector2(112, 20),
		HORIZONTAL_ALIGNMENT_RIGHT)


func _build_items() -> void:
	_clear(_items)
	_lbl(_items, "背包", 28, BONE, Vector2(ITEM_X, SC_Y0 + 20), Vector2(120, 36))
	var total := int(_inv.call("total")) if _inv != null else 0
	var cap := int(_inv.get("capacity")) if _inv != null else 45
	_lbl(_items, "负重 %d / %d" % [total, cap], 14, DIM,
		Vector2(ITEM_X + 116, SC_Y0 + 30), Vector2(180, 22))

	var ids := _bag_ids()
	if _selected == "" and ids.size() > 0:
		_selected = String(ids[0])
	for i in COLS * ROWS:
		var col := i % COLS
		var row := i / COLS
		var p := Vector2(ITEM_X + col * (CELL.x + GAP), ITEM_Y + row * (CELL.y + GAP))
		var id := String(ids[i]) if i < ids.size() else ""
		var box := _item_cell(id, p, id != "" and id == _selected)
		if id != "":
			var cnt := int(_inv.call("count_of", id)) if _inv != null else 0
			if cnt > 0:
				_lbl(box, "×%d" % cnt, 12, BRASS_DIM if id == _selected else FAINT,
					Vector2(CELL.x - 30, 7), Vector2(26, 17), HORIZONTAL_ALIGNMENT_RIGHT)
		_items.add_child(box)

	for row in ROWS:
		if row * COLS < ids.size():
			_lbl(_items, ROW_MARK[row], 14, MUTED,
				Vector2(DIV1 - 34, ITEM_Y + row * (CELL.y + GAP) + 34), Vector2(22, 24),
				HORIZONTAL_ALIGNMENT_RIGHT)


func _build_detail() -> void:
	_clear(_detail)
	_lbl(_detail, "档案", 15, BODY, Vector2(DET_X, SC_Y0 + 90), Vector2(140, 22))
	if _selected == "":
		_lbl(_detail, "卷上空着。", 14, MUTED, Vector2(DET_X, SC_Y0 + 140), Vector2(DET_W, 22))
		return
	var d := ItemDB.get_item(_selected)
	var cat := ItemDB.category(_selected)
	var holder := Control.new()
	holder.position = Vector2(DET_X, SC_Y0 + 116)
	holder.size = Vector2(60, 60)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_detail.add_child(holder)
	UIWidgets.set_icon(holder, _selected, Vector2(60, 60))
	holder.modulate = Color(0.84, 0.78, 0.71, 1.0)

	var have := int(_inv.call("count_of", _selected)) if _inv != null else 0
	_lbl(_detail, String(d.get("name", "")), 22, BONE, Vector2(DET_X, SC_Y0 + 186), Vector2(DET_W, 30))
	_lbl(_detail, "%s · 持 %d" % [ItemDB.category_name(cat), have], 13, MUTED,
		Vector2(DET_X, SC_Y0 + 216), Vector2(DET_W, 20))
	var desc := _lbl(_detail, _wrap(String(d.get("desc", "")), 16), 13, BODY,
		Vector2(DET_X, SC_Y0 + 244), Vector2(DET_W, 70))
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.clip_text = true

	_lbl(_detail, "来源", 13, MUTED, Vector2(DET_X, SC_Y0 + 348), Vector2(80, 20))
	var src := _lbl(_detail, _wrap(String(d.get("source", "—")), 19), 11, BODY,
		Vector2(DET_X, SC_Y0 + 370), Vector2(DET_W, 58))
	src.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	src.clip_text = true
	_lbl(_detail, "用处", 13, MUTED, Vector2(DET_X, SC_Y0 + 436), Vector2(80, 20))
	var use := _lbl(_detail, _wrap(String(d.get("use", "—")), 19), 11, BODY,
		Vector2(DET_X, SC_Y0 + 458), Vector2(DET_W, 44))
	use.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	use.clip_text = true


# ------------------------------------------------------------------ 组件
func _lbl(parent: Control, text: String, fs: int, col: Color, pos: Vector2,
		sz: Vector2, align: int = HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var l := UITheme.make_label(text, fs, col)
	l.position = pos
	l.size = sz
	l.horizontal_alignment = align
	l.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	l.clip_text = true
	if _font != null:
		l.add_theme_font_override("font", _font)
	parent.add_child(l)
	return l


func _cat_button(name: String, count: String, on: bool) -> Button:
	var b := Button.new()
	b.text = ""
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	var empty := StyleBoxFlat.new()
	empty.bg_color = Color(0, 0, 0, 0)
	empty.border_color = Color(0, 0, 0, 0)
	var hov := StyleBoxFlat.new()
	hov.bg_color = Color(1, 0.9, 0.7, 0.05)
	hov.border_color = Color(0, 0, 0, 0)
	b.add_theme_stylebox_override("normal", empty)
	b.add_theme_stylebox_override("hover", hov)
	b.add_theme_stylebox_override("pressed", hov)
	var nm := UITheme.make_label(name, 16 if on else 15, BONE if on else BODY)
	nm.position = Vector2(24, 5)
	nm.size = Vector2(110, 24)
	nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _font != null:
		nm.add_theme_font_override("font", _font)
	nm.add_theme_constant_override("outline_size", 1)
	nm.add_theme_color_override("font_outline_color", Color(HIDE_HI.r, HIDE_HI.g, HIDE_HI.b, 0.22))
	b.add_child(nm)
	var cn := UITheme.make_label(count, 13, BRASS_DIM if on else MUTED)
	cn.position = Vector2(140, 7)
	cn.size = Vector2(30, 20)
	cn.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	cn.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _font != null:
		cn.add_theme_font_override("font", _font)
	cn.add_theme_constant_override("outline_size", 1)
	cn.add_theme_color_override("font_outline_color", Color(HIDE_HI.r, HIDE_HI.g, HIDE_HI.b, 0.22))
	b.add_child(cn)
	return b


func _item_cell(id: String, p: Vector2, on: bool) -> Control:
	var box := Control.new()
	box.position = p
	box.size = CELL
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if id == "":
		return box
	var b := Button.new()
	b.size = CELL
	b.text = ""
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	var empty := StyleBoxFlat.new()
	empty.bg_color = Color(0, 0, 0, 0)
	empty.border_color = Color(0, 0, 0, 0)
	var hov := StyleBoxFlat.new()
	hov.bg_color = Color(1, 0.92, 0.72, 0.06)
	hov.border_color = Color(0, 0, 0, 0)
	b.add_theme_stylebox_override("normal", empty)
	b.add_theme_stylebox_override("hover", hov)
	b.add_theme_stylebox_override("pressed", hov)
	b.pressed.connect(_on_pick.bind(id))
	box.add_child(b)

	var holder := Control.new()
	holder.position = Vector2((CELL.x - 46) * 0.5, 4)
	holder.size = Vector2(46, 46)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(holder)
	UIWidgets.set_icon(holder, id, Vector2(46, 46))
	holder.modulate = Color(0.84, 0.78, 0.71, 1.0)

	var nm := UITheme.make_label(String(ItemDB.get_item(id).get("name", ItemDB.canonical(id))),
		13, BONE if on else BODY)
	nm.position = Vector2(0, CELL.y - 25)
	nm.size = Vector2(CELL.x, 20)
	nm.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	nm.clip_text = true
	nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _font != null:
		nm.add_theme_font_override("font", _font)
	box.add_child(nm)
	return box


# ------------------------------------------------------------------ 数据
func _bag_ids() -> Array:
	var out: Array = []
	if _inv == null:
		return out
	for id in ItemDB.ORDER:
		var cat := ItemDB.category(id)
		if cat == "tool":
			continue
		if _filter != "all" and cat != _filter:
			continue
		if int(_inv.call("count_of", id)) > 0:
			out.append(id)
	return out


func _owned_count(cat: String) -> int:
	var n := 0
	if _inv == null or _tools == null:
		return 0
	for id in ItemDB.ORDER:
		if cat != "all" and ItemDB.category(id) != cat:
			continue
		if ItemDB.is_owned(id, _inv, _tools):
			n += 1
	return n


func _on_filter(id: String) -> void:
	_filter = id
	_selected = ""
	refresh()


func _on_pick(id: String) -> void:
	_selected = ItemDB.canonical(id)
	refresh()


func _clear(node: Control) -> void:
	for c in node.get_children():
		node.remove_child(c)
		c.queue_free()


# ------------------------------------------------------------------ 手绘工具
## 抖动的草线：直线拆成几笔，端点偏 1.5~2px。
func _sk(ci: CanvasItem, a: Vector2, b: Vector2, col: Color, w: float, sd: float) -> void:
	var dist := a.distance_to(b)
	var seg := int(clamp(dist / 13.0, 2.0, 9.0))
	var amp := minf(2.0, dist * 0.055)
	var prev := a
	for i in range(1, seg + 1):
		var t := float(i) / seg
		var p := a.lerp(b, t)
		p += Vector2(sin(t * 6.1 + sd) * amp, sin(t * 5.3 + sd * 1.7) * amp)
		ci.draw_line(prev, p, col, w, true)
		prev = p


## 手绘框：四边各画，四角留 5px 缺口，像起笔落笔没接上。
func _sk_box(ci: CanvasItem, r: Rect2, col: Color, w: float, sd: float) -> void:
	var g := 5.0
	var mx := r.position.x + r.size.x * 0.5
	var my := r.position.y + r.size.y * 0.5
	_sk(ci, Vector2(r.position.x + g, r.position.y), Vector2(mx - g, r.position.y), col, w, sd)
	_sk(ci, Vector2(mx + g, r.position.y), Vector2(r.end.x - g, r.position.y), col, w, sd + 1.7)
	_sk(ci, Vector2(r.end.x, r.position.y + g), Vector2(r.end.x, my - g), col, w, sd + 3.1)
	_sk(ci, Vector2(r.end.x, my + g), Vector2(r.end.x, r.end.y - g), col, w, sd + 4.4)
	_sk(ci, Vector2(r.end.x - g, r.end.y), Vector2(mx + g, r.end.y), col, w, sd + 5.6)
	_sk(ci, Vector2(mx - g, r.end.y), Vector2(r.position.x + g, r.end.y), col, w, sd + 6.8)
	_sk(ci, Vector2(r.position.x, r.end.y - g), Vector2(r.position.x, my + g), col, w, sd + 8.0)
	_sk(ci, Vector2(r.position.x, my - g), Vector2(r.position.x, r.position.y + g), col, w, sd + 9.2)


## 空位的四个角标：只点四笔短 L，像还没画的格子。
func _sk_corner(ci: CanvasItem, r: Rect2, col: Color, w: float, sd: float) -> void:
	var g := 9.0
	var l := 7.0
	for sx in [0.0, 1.0]:
		for sy in [0.0, 1.0]:
			var c := Vector2(r.position.x + r.size.x * sx, r.position.y + r.size.y * sy)
			var dx := (1.0 if sx == 0.0 else -1.0)
			var dy := (1.0 if sy == 0.0 else -1.0)
			_sk(ci, c + Vector2(dx * g, 0), c + Vector2(dx * (g - l), 0), col, w, sd + sx * 2.0 + sy)
			_sk(ci, c + Vector2(0, dy * g), c + Vector2(0, dy * (g - l)), col, w, sd + 3.0 + sx + sy * 2.0)


## 手绘椭圆：一圈抖动折线，首尾不闭合。
func _sk_circle(ci: CanvasItem, c: Vector2, rx: float, ry: float,
		col: Color, w: float, sd: float, seg := 24) -> void:
	var prev := Vector2.ZERO
	for i in seg + 1:
		var t := TAU * float(i) / float(seg) + sd * 0.06
		var p := c + Vector2(cos(t) * (rx + sin(t * 4.0 + sd) * 2.6),
			sin(t) * (ry + cos(t * 3.0 + sd) * 1.9))
		if i > 0:
			ci.draw_line(prev, p, col, w, true)
		prev = p


func _ellipse_poly(c: Vector2, rx: float, ry: float, seg := 28) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in seg:
		var t := TAU * float(i) / float(seg)
		out.append(c + Vector2(cos(t) * rx, sin(t) * ry))
	return out


## 软边焦斑：多层同心不规则多边形叠出来，心里深、边上淡。
func _blot(ci: CanvasItem, c: Vector2, rx: float, ry: float, sd: float, peak: float) -> void:
	var layers := 9
	for i in layers:
		var f := 1.0 - float(i) * 0.095
		var poly := PackedVector2Array()
		for k in 18:
			var t := TAU * float(k) / 18.0
			var wob := 1.0 + sin(t * 3.0 + sd) * 0.16 + sin(t * 5.0 + sd * 2.1) * 0.09
			poly.append(c + Vector2(cos(t) * rx * f * wob, sin(t) * ry * f * wob))
		ci.draw_colored_polygon(poly, Color(SOOT.r, SOOT.g, SOOT.b, peak / float(layers) * 2.1))


## 中文按字数折行：Label 在皮面上自己算不好宽度，宁可手动断。
func _wrap(text: String, n: int) -> String:
	var out := ""
	var i := 0
	var s_len := text.length()
	while i < s_len:
		out += text.substr(i, min(n, s_len - i))
		i += n
		if i < s_len:
			out += "\n"
	return out


func _hash(n: float) -> float:
	return fposmod(sin(n * 12.9898) * 43758.5453, 1.0)


# ------------------------------------------------------------------ 绘制
## 皮的上/下边：低频大起伏 + 中频 + 小毛刺，再在指定位置挖一个缺口。
func _edge(x: float, base: float, sd: float, up: bool,
		nx := 0.0, nw := 0.0, nd := 0.0) -> float:
	var v := 9.0 * sin(x * 0.0074 + sd) + 4.6 * sin(x * 0.0221 + sd * 2.1) \
		+ 2.0 * sin(x * 0.067 + sd * 3.7) + 1.1 * sin(x * 0.233 + sd * 5.3)
	var y := base + (-v if up else v)
	if nw > 0.0 and x > nx and x < nx + nw:
		var t := (x - nx) / nw
		y += (1.0 if up else -1.0) * nd * sin(t * PI)
	return y


func _edge_line(base: float, sd: float, up: bool,
		nx := 0.0, nw := 0.0, nd := 0.0, step := 6.0) -> PackedVector2Array:
	var out := PackedVector2Array()
	var x := FACE_X0
	while x <= FACE_X1:
		out.append(Vector2(x, _edge(x, base, sd, up, nx, nw, nd)))
		x += step
	return out


func _on_stage_draw() -> void:
	var s := _stage

	# 投影
	for i in 10:
		var g := float(i)
		s.draw_rect(Rect2(SC_X0 - g, SC_Y0 - g + 9,
			SC_X1 - SC_X0 + g * 2, SC_Y1 - SC_Y0 + g * 2), Color(0, 0, 0, 0.037), true)

	# 皮面：上边两处缺口、下边两处缺口
	var top := _edge_line(SC_Y0, 1.3, true, 660.0, 118.0, 30.0)
	var bot := _edge_line(SC_Y1, 4.7, false, 1226.0, 152.0, 44.0)
	var pts := PackedVector2Array()
	for p in top:
		pts.append(p)
	var bi := bot.size() - 1
	while bi >= 0:
		pts.append(bot[bi])
		bi -= 1
	s.draw_colored_polygon(pts, HIDE)

	# 皮的起伏：三层提亮（心里亮），三层压角，别让它是一块平色
	for lv in 3:
		var f := 1.0 - lv * 0.13
		s.draw_colored_polygon(_ellipse_poly(Vector2(790, 400), 560 * f, 258 * f, 30),
			Color(HIDE_HI.r, HIDE_HI.g, HIDE_HI.b, 0.055))
	for c_v in [Vector2(232, 150), Vector2(1360, 160), Vector2(226, 742), Vector2(1352, 748)]:
		var c: Vector2 = c_v
		for lv in 3:
			var f := 1.0 - lv * 0.12
			s.draw_colored_polygon(_ellipse_poly(c, 250 * f, 168 * f, 24),
				Color(HIDE_EDGE.r, HIDE_EDGE.g, HIDE_EDGE.b, 0.05))
	for band in [Vector2(800, 124), Vector2(800, 776)]:
		var b: Vector2 = band
		for lv in 2:
			var f := 1.0 - lv * 0.15
			s.draw_colored_polygon(_ellipse_poly(b, 620 * f, 44 * f, 26),
				Color(HIDE_EDGE.r, HIDE_EDGE.g, HIDE_EDGE.b, 0.045))

	# 皮革的鼓包和塌陷：十几处随机的明斑暗斑，叠出皮的起伏
	for i in 16:
		var c := Vector2(FACE_X0 + 60.0 + _hash(i * 4.7) * (FACE_X1 - FACE_X0 - 120.0),
			SC_Y0 + 40.0 + _hash(i * 9.3) * (SC_Y1 - SC_Y0 - 80.0))
		var rx := 90.0 + _hash(i * 15.1) * 230.0
		var ry := rx * (0.55 + _hash(i * 21.7) * 0.50)
		var lit := _hash(i * 33.3) > 0.45
		for lv in 3:
			var f := 1.0 - lv * 0.16
			var col := Color(HIDE_HI.r, HIDE_HI.g, HIDE_HI.b, 0.030) if lit \
				else Color(HIDE_EDGE.r, HIDE_EDGE.g, HIDE_EDGE.b, 0.034)
			s.draw_colored_polygon(_ellipse_poly(c, rx * f, ry * f, 22), col)

	# 折痕：几条斜着穿过皮面的褶，暗一笔亮一笔
	for i in 5:
		var y0 := SC_Y0 + 70.0 + _hash(i * 7.3) * (SC_Y1 - SC_Y0 - 140.0)
		var x0 := FACE_X0 + 40.0 + _hash(i * 11.9) * 480.0
		var llen := 90.0 + _hash(i * 17.7) * 170.0
		var dy := (_hash(i * 23.1) - 0.5) * 130.0
		s.draw_line(Vector2(x0, y0), Vector2(x0 + llen, y0 + dy),
			Color(HIDE_EDGE.r, HIDE_EDGE.g, HIDE_EDGE.b, 0.085), 2.2)
		s.draw_line(Vector2(x0 + 3, y0 + 3), Vector2(x0 + llen, y0 + dy + 3),
			Color(HIDE_HI.r, HIDE_HI.g, HIDE_HI.b, 0.045), 1.4)

	# 皮纹：纤维划痕
	for i in 54:
		var y := SC_Y0 + 24.0 + _hash(i * 3.1) * (SC_Y1 - SC_Y0 - 48.0)
		var x0 := FACE_X0 + 16.0 + _hash(i * 7.7) * (FACE_X1 - FACE_X0 - 220.0)
		var lseg := 22.0 + _hash(i * 11.3) * 100.0
		var dy := (_hash(i * 17.9) - 0.5) * 8.0
		var lit := _hash(i * 23.3) > 0.45
		var col := Color(HIDE_HI.r, HIDE_HI.g, HIDE_HI.b, 0.070) if lit \
			else Color(HIDE_EDGE.r, HIDE_EDGE.g, HIDE_EDGE.b, 0.090)
		s.draw_line(Vector2(x0, y), Vector2(x0 + lseg, y + dy), col, 1.0)

	# 毛面的砂感：五百来颗小粒，亮暗各半
	for i in 520:
		var px := FACE_X0 + 10.0 + _hash(i * 5.7) * (FACE_X1 - FACE_X0 - 20.0)
		var py := SC_Y0 + 10.0 + _hash(i * 13.1) * (SC_Y1 - SC_Y0 - 20.0)
		var a := 0.045 + _hash(i * 29.7) * 0.080
		var lit := _hash(i * 41.1) > 0.52
		var col := Color(HIDE_HI.r, HIDE_HI.g, HIDE_HI.b, a * 1.25) if lit \
			else Color(HIDE_EDGE.r, HIDE_EDGE.g, HIDE_EDGE.b, a)
		s.draw_circle(Vector2(px, py), 0.7 + _hash(i * 31.3) * 1.5, col)

	# 毛边：边缘上扎出来的短毛
	for i in 96:
		var t := _hash(i * 2.7)
		var px := FACE_X0 + t * (FACE_X1 - FACE_X0)
		var up_c := i % 2 == 0
		var py := _edge(px, SC_Y0 if up_c else SC_Y1, 1.3 if up_c else 4.7, up_c,
			660.0 if up_c else 1226.0, 118.0 if up_c else 152.0, 30.0 if up_c else 44.0)
		var hl := 2.0 + _hash(i * 9.1) * 5.0
		var dirv := -1.0 if up_c else 1.0
		s.draw_line(Vector2(px, py), Vector2(px + (_hash(i * 4.3) - 0.5) * 6.0, py + dirv * hl),
			Color(HIDE_EDGE.r, HIDE_EDGE.g, HIDE_EDGE.b, 0.50), 1.0)

	# 皮边厚度：外沿暗、内沿亮
	for i in range(top.size() - 1):
		s.draw_line(top[i], top[i + 1], HIDE_EDGE, 3.0, true)
		s.draw_line(top[i] + Vector2(0, 3), top[i + 1] + Vector2(0, 3), HIDE_HI, 1.1, true)
	for i in range(bot.size() - 1):
		s.draw_line(bot[i], bot[i + 1], HIDE_EDGE, 3.0, true)
		s.draw_line(bot[i] + Vector2(0, -3), bot[i + 1] + Vector2(0, -3),
			Color(0.42, 0.31, 0.20, 0.55), 1.1, true)

	# 缺口边：给厚皮一圈亮线，读成被扯断的断面
	for i in range(top.size() - 1):
		if top[i].x > 660.0 and top[i].x < 778.0:
			s.draw_line(top[i], top[i + 1], Color(HIDE_EDGE.r, HIDE_EDGE.g, HIDE_EDGE.b, 0.62), 1.6, true)
	for i in range(bot.size() - 1):
		if bot[i].x > 1226.0 and bot[i].x < 1378.0:
			s.draw_line(bot[i], bot[i + 1], Color(HIDE_EDGE.r, HIDE_EDGE.g, HIDE_EDGE.b, 0.62), 1.6, true)

	# 焦斑：两块淡的，只在角上蹭一点脏
	_blot(s, Vector2(404, 158), 66, 22, 1.1, 0.10)
	_blot(s, Vector2(742, 756), 104, 18, 2.2, 0.06)

	# 内框手绘草线
	_sk_box(s, Rect2(SC_X0 + 58, SC_Y0 + 26, SC_X1 - SC_X0 - 116, SC_Y1 - SC_Y0 - 52),
		Color(INK.r, INK.g, INK.b, 0.17), 1.3, 2.1)

	# 两条分隔：各断成三截，像随手划过去的
	for seg in [[0.0, 0.30], [0.37, 0.68], [0.75, 1.0]]:
		var f0: float = seg[0]
		var f1: float = seg[1]
		_sk(s, Vector2(DIV1, SC_Y0 + 34 + (SC_Y1 - SC_Y0 - 74) * f0),
			Vector2(DIV1, SC_Y0 + 34 + (SC_Y1 - SC_Y0 - 74) * f1), INK_SOFT, 1.5, 6.2)
		_sk(s, Vector2(DIV2, SC_Y0 + 34 + (SC_Y1 - SC_Y0 - 74) * f0),
			Vector2(DIV2, SC_Y0 + 34 + (SC_Y1 - SC_Y0 - 74) * f1), INK_SOFT, 1.5, 9.4)

	# 速写格：有货刻浅槽、画草框；空格只留一道底横线
	var ids := _bag_ids()
	if _selected == "" and ids.size() > 0:
		_selected = String(ids[0])
	for i in COLS * ROWS:
		var col := i % COLS
		var row := i / COLS
		var p := Vector2(ITEM_X + col * (CELL.x + GAP), ITEM_Y + row * (CELL.y + GAP))
		var has := i < ids.size()
		# 每格手画的位置都差一两像素，不摆得那么齐
		var wob := Vector2((_hash(i * 3.7) - 0.5) * 4.0, (_hash(i * 5.1) - 0.5) * 3.0)
		if has:
			s.draw_rect(Rect2(p + Vector2(2, 2), CELL - Vector2(4, 4)),
				Color(HIDE_EDGE.r, HIDE_EDGE.g, HIDE_EDGE.b, 0.075), true)
			s.draw_line(Vector2(p.x + 3, p.y + 2), Vector2(p.x + CELL.x - 3, p.y + 2),
				Color(0, 0, 0, 0.18), 1.6)
			s.draw_line(Vector2(p.x + 3, p.y + CELL.y - 2),
				Vector2(p.x + CELL.x - 3, p.y + CELL.y - 2),
				Color(HIDE_HI.r, HIDE_HI.g, HIDE_HI.b, 0.16), 1.2)
			s.draw_colored_polygon(_ellipse_poly(
				Vector2(p.x + CELL.x * 0.5, p.y + CELL.y - 16.0), 21.0, 4.2, 14),
				Color(0, 0, 0, 0.15))
			_sk_box(s, Rect2(p + wob, CELL), Color(INK.r, INK.g, INK.b, 0.38), 1.5, 1.0 + i * 0.7)
		else:
			_sk(s, Vector2(p.x + 22, p.y + CELL.y * 0.52), Vector2(p.x + CELL.x - 22, p.y + CELL.y * 0.52),
				Color(INK.r, INK.g, INK.b, 0.19), 1.1, 1.0 + i * 0.7)
		if has and String(ids[i]) == _selected:
			_sk_circle(s, p + CELL * 0.5 + wob, CELL.x * 0.66, CELL.y * 0.64, INK, 2.3, 3.3)
			_sk_circle(s, p + CELL * 0.5 + wob, CELL.x * 0.76, CELL.y * 0.74,
				Color(INK.r, INK.g, INK.b, 0.28), 1.1, 5.9)

	# 卷末一行手记
	if ids.size() < COLS * ROWS:
		var note := _lbl(_items, "……尚余 %d 格空着" % (COLS * ROWS - ids.size()), 13, FAINT,
			Vector2(ITEM_X + 10, ITEM_Y + ROWS * (CELL.y + GAP) + 40), Vector2(360, 22))
		note.rotation = -0.018

	# 标题下两笔
	_sk(s, Vector2(CAT_X, SC_Y0 + 144), Vector2(CAT_X + 186, SC_Y0 + 142), BRASS_DIM, 2.2, 2.4)
	_sk(s, Vector2(CAT_X + 10, SC_Y0 + 151), Vector2(CAT_X + 152, SC_Y0 + 150),
		Color(INK.r, INK.g, INK.b, 0.28), 1.1, 5.1)

	# 木轴 + 卷边（左右镜像：暗边一律贴皮）
	for ax in [[SC_X0, FACE_X0], [FACE_X1, SC_X1]]:
		var x0: float = ax[0]
		var w: float = float(ax[1]) - float(ax[0])
		var is_left := x0 < 800.0
		s.draw_rect(Rect2(x0, SC_Y0 - 14, w, SC_Y1 - SC_Y0 + 28), WOOD)
		if is_left:
			s.draw_rect(Rect2(x0 + 4, SC_Y0 - 14, 8, SC_Y1 - SC_Y0 + 28), WOOD_LIT)
			s.draw_rect(Rect2(x0 + w - 14, SC_Y0 - 14, 14, SC_Y1 - SC_Y0 + 28), WOOD_DARK)
			s.draw_rect(Rect2(x0 + 14, SC_Y0 - 14, 2, SC_Y1 - SC_Y0 + 28),
				Color(WOOD_DARK.r, WOOD_DARK.g, WOOD_DARK.b, 0.40))
		else:
			s.draw_rect(Rect2(x0, SC_Y0 - 14, 14, SC_Y1 - SC_Y0 + 28), WOOD_DARK)
			s.draw_rect(Rect2(x0 + w - 12, SC_Y0 - 14, 8, SC_Y1 - SC_Y0 + 28), WOOD_LIT)
			s.draw_rect(Rect2(x0 + w - 16, SC_Y0 - 14, 2, SC_Y1 - SC_Y0 + 28),
				Color(WOOD_DARK.r, WOOD_DARK.g, WOOD_DARK.b, 0.40))
		for k in 3:
			var gx := x0 + (24.0 + k * 6.0) if is_left else x0 + (w - 30.0 - k * 6.0)
			s.draw_line(Vector2(gx, SC_Y0 - 4), Vector2(gx, SC_Y1 + 4),
				Color(WOOD_DARK.r, WOOD_DARK.g, WOOD_DARK.b, 0.40), 1.0)
		# 端头：木轴露出来的圆端面，压扁一点像从侧上看
		var cx := x0 + w * 0.5
		s.draw_colored_polygon(_ellipse_poly(Vector2(cx, SC_Y0 - 14), w * 0.50, 11.0, 20), WOOD_DARK)
		s.draw_colored_polygon(_ellipse_poly(Vector2(cx, SC_Y1 + 14), w * 0.50, 11.0, 20), WOOD_DARK)
		s.draw_colored_polygon(_ellipse_poly(Vector2(cx, SC_Y0 - 16), w * 0.34, 7.0, 18), WOOD)
		s.draw_colored_polygon(_ellipse_poly(Vector2(cx, SC_Y1 + 12), w * 0.34, 7.0, 18), WOOD)
		s.draw_colored_polygon(_ellipse_poly(Vector2(cx, SC_Y0 - 17), w * 0.16, 3.2, 14), WOOD_DARK)
		s.draw_colored_polygon(_ellipse_poly(Vector2(cx, SC_Y1 + 11), w * 0.16, 3.2, 14), WOOD_DARK)

	# 卷起来的皮：轴边上绕的两圈，一圈一道亮脊
	for k in 2:
		var cx0 := FACE_X0 + 4.0 + k * 13.0
		var cx1 := FACE_X1 - 4.0 - k * 13.0
		s.draw_rect(Rect2(cx0, SC_Y0 + 10, 12, SC_Y1 - SC_Y0 - 20),
			Color(HIDE_EDGE.r, HIDE_EDGE.g, HIDE_EDGE.b, 0.115))
		s.draw_rect(Rect2(cx1 - 12, SC_Y0 + 10, 12, SC_Y1 - SC_Y0 - 20),
			Color(HIDE_EDGE.r, HIDE_EDGE.g, HIDE_EDGE.b, 0.115))
		s.draw_line(Vector2(cx0 + 12, SC_Y0 + 10), Vector2(cx0 + 12, SC_Y1 - 10),
			Color(HIDE_HI.r, HIDE_HI.g, HIDE_HI.b, 0.10), 1.2)
		s.draw_line(Vector2(cx1 - 12, SC_Y0 + 10), Vector2(cx1 - 12, SC_Y1 - 10),
			Color(HIDE_HI.r, HIDE_HI.g, HIDE_HI.b, 0.10), 1.2)

	# 皮被卷进轴：三道卷痕 + 压暗 + 交界高光
	for i in 3:
		var ox := 3.0 + i * 7.0
		_sk(s, Vector2(FACE_X0 + ox, SC_Y0 + 16), Vector2(FACE_X0 + ox, SC_Y1 - 16),
			Color(HIDE_EDGE.r, HIDE_EDGE.g, HIDE_EDGE.b, 0.40 - i * 0.09), 1.5, i * 2.3)
		_sk(s, Vector2(FACE_X1 - ox, SC_Y0 + 16), Vector2(FACE_X1 - ox, SC_Y1 - 16),
			Color(HIDE_EDGE.r, HIDE_EDGE.g, HIDE_EDGE.b, 0.40 - i * 0.09), 1.5, i * 2.3)
	for i in 20:
		var a := 0.32 * (1.0 - float(i) / 20.0)
		s.draw_rect(Rect2(FACE_X0 + 26 + i, SC_Y0 + 8, 1, SC_Y1 - SC_Y0 - 16),
			Color(0.03, 0.02, 0.01, a), true)
		s.draw_rect(Rect2(FACE_X1 - 26 - i - 1, SC_Y0 + 8, 1, SC_Y1 - SC_Y0 - 16),
			Color(0.03, 0.02, 0.01, a), true)
	s.draw_line(Vector2(FACE_X0 + 26, SC_Y0 + 10), Vector2(FACE_X0 + 26, SC_Y1 - 10),
		Color(0.46, 0.34, 0.22, 0.12), 1.0)
	s.draw_line(Vector2(FACE_X1 - 26, SC_Y0 + 10), Vector2(FACE_X1 - 26, SC_Y1 - 10),
		Color(0.46, 0.34, 0.22, 0.12), 1.0)
