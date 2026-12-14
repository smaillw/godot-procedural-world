# -*- coding: utf-8 -*-
## 「营地手账」背包页真机预览（F7 开关）—— 对开册子 + 手绘笔触。
##
## 结构回到书：左页分类与今日，右页腰带九格、八列物品、下方详情。
## 但整套是手画的：纸边是撕的，框线断成几笔，格子每格歪一两像素，
## 当前项外面套一圈毛圈。字用楷体，纸上墨字，对比拉到一眼能读清。
##
## 数据与交互：读 inventory / tools，能点分类、点格子。
extends Control

const STAGE_SIZE := Vector2(1600, 900)

const BX := 210.0
const BY := 70.0
const BW := 1180.0
const BH := 760.0
const LS := 466.0
const SPINE_W := 34.0
const PAGE_X := 710.0
const PAGE_W := 680.0

const LX := 256.0
const CAT_X := 254.0
const CAT_Y := 264.0

const RX := 756.0
const BELT_Y := 150.0
const BELT_CELL := Vector2(52, 64)
const BELT_STEP := 60.0
const GRID_Y := 240.0
const CELL := Vector2(70, 76)
const GAP := Vector2(8, 10)
const COLS := 8
const ROWS := 4
const DET_Y := 610.0

const PAPER_L := Color(0.918, 0.890, 0.822, 1.0)
const PAPER_R := Color(0.910, 0.882, 0.814, 1.0)
const PAPER_EDGE := Color(0.742, 0.700, 0.618, 1.0)
const PAPER_DEEP := Color(0.560, 0.520, 0.448, 1.0)
const SPINE := Color(0.150, 0.130, 0.108, 1.0)
const INK := Color(0.082, 0.068, 0.052, 1.0)
const INK_MID := Color(0.196, 0.174, 0.146, 1.0)
const INK_SOFT := Color(0.082, 0.068, 0.052, 0.62)
const INK_FAINT := Color(0.082, 0.068, 0.052, 0.34)
const BRASS := Color(0.470, 0.330, 0.120, 1.0)
const BRASS_DIM := Color(0.700, 0.540, 0.280, 1.0)
const SANGUINE := Color(0.628, 0.170, 0.118, 1.0)
const TINT := Color(0.845, 0.812, 0.734, 1.0)

const BONE := Color(0.070, 0.058, 0.044, 1.0)
const BODY := Color(0.148, 0.128, 0.108, 1.0)
const MUTED := Color(0.298, 0.274, 0.242, 1.0)
const DIM := Color(0.412, 0.388, 0.350, 1.0)
const FAINT := Color(0.520, 0.496, 0.456, 1.0)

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
	_backdrop.color = Color(0.014, 0.012, 0.010, 0.92)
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

	_lbl(_left, "叠墟", 36, BONE, Vector2(LX, BY + 30), Vector2(300, 50))
	_lbl(_left, "营地手账", 14, MUTED, Vector2(LX + 2, BY + 88), Vector2(280, 22))
	_lbl(_left, day, 13, BODY, Vector2(LX + 2, BY + 114), Vector2(280, 20))

	_lbl(_left, "分类", 14, BODY, Vector2(LX, BY + 166), Vector2(140, 22))
	var sy := CAT_Y
	for c in CATS:
		var id := String(c["id"])
		var on := _filter == id
		var b := _cat_button(String(c["name"]), str(_owned_count(id)), on)
		b.position = Vector2(CAT_X - 8, sy)
		b.size = Vector2(184, 36)
		b.pressed.connect(_on_filter.bind(id))
		_left.add_child(b)
		sy += 44.0

	var total := int(_inv.call("total")) if _inv != null else 0
	var cap := int(_inv.get("capacity")) if _inv != null else 45
	var kinds := 0
	if _inv != null:
		var cv = _inv.get("counts")
		if cv is Dictionary:
			kinds = (cv as Dictionary).size()
	var eq := String(_tools.get("equipped")) if _tools != null else ""
	var eq_name := ItemDB.item_name(eq) if eq != "" else "空手"

	_lbl(_left, "今日", 14, BODY, Vector2(LX, BY + 456), Vector2(140, 22))
	var notes := [
		"负重 %d / %d" % [total, cap],
		"种类 %d · 工具 %d 把" % [kinds, _owned_count("tool")],
		"手上：%s" % eq_name,
	]
	var ty := BY + 486
	for n in notes:
		_lbl(_left, "· " + n, 13, BODY, Vector2(LX + 2, ty), Vector2(230, 20))
		ty += 26

	_lbl(_left, "仓里最多", 14, BODY, Vector2(LX, BY + 588), Vector2(140, 22))
	var top3 := _top_items(3)
	var ty2 := BY + 618
	for t in top3:
		_lbl(_left, "· %s　%d" % [String(t[0]), int(t[1])], 13, BODY,
			Vector2(LX + 2, ty2), Vector2(230, 20))
		ty2 += 26

	_lbl(_left, "壹 · 十二", 12, MUTED, Vector2(LX, BY + 700), Vector2(140, 18))
	_lbl(_left, "F7 合上", 12, MUTED, Vector2(LX + 220, BY + 700), Vector2(140, 18),
		HORIZONTAL_ALIGNMENT_RIGHT)


func _build_items() -> void:
	_clear(_items)
	_lbl(_items, "背包", 26, BONE, Vector2(RX, BY + 24), Vector2(120, 34))
	var total := int(_inv.call("total")) if _inv != null else 0
	var cap := int(_inv.get("capacity")) if _inv != null else 45
	_lbl(_items, "负重 %d / %d" % [total, cap], 14, BODY,
		Vector2(RX + 118, BY + 36), Vector2(180, 22))

	# 腰带上的九格工具
	var tool_ids := _equipped_tools()
	for i in 9:
		var p := Vector2(RX + i * BELT_STEP, BELT_Y)
		var id := String(tool_ids[i]) if i < tool_ids.size() else ""
		var box := _belt_cell(id, p)
		_items.add_child(box)

	var ids := _bag_ids()
	if _selected == "" and ids.size() > 0:
		_selected = String(ids[0])
	for i in COLS * ROWS:
		var col := i % COLS
		var row := i / COLS
		var p := Vector2(RX + col * (CELL.x + GAP.x), GRID_Y + row * (CELL.y + GAP.y))
		var id := String(ids[i]) if i < ids.size() else ""
		var box := _item_cell(id, p, id != "" and id == _selected)
		if id != "":
			var cnt := int(_inv.call("count_of", id)) if _inv != null else 0
			if cnt > 0:
				_lbl(box, "×%d" % cnt, 11, INK_MID if id == _selected else DIM,
					Vector2(CELL.x - 24, CELL.y - 22), Vector2(20, 18), HORIZONTAL_ALIGNMENT_RIGHT)
		_items.add_child(box)

	for row in ROWS:
		if row * COLS < ids.size():
			_lbl(_items, ROW_MARK[row], 14, MUTED,
				Vector2(RX - 44, GRID_Y + row * (CELL.y + GAP.y) + 28), Vector2(22, 24),
				HORIZONTAL_ALIGNMENT_RIGHT)


func _build_detail() -> void:
	_clear(_detail)
	if _selected == "":
		_lbl(_detail, "页上还空着。", 14, MUTED, Vector2(RX, DET_Y + 44), Vector2(300, 22))
		return
	var d := ItemDB.get_item(_selected)
	var cat := ItemDB.category(_selected)
	_lbl(_detail, "档案", 13, MUTED, Vector2(RX, DET_Y - 4), Vector2(140, 20))

	var holder := Control.new()
	holder.position = Vector2(RX, DET_Y + 22)
	holder.size = Vector2(56, 56)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_detail.add_child(holder)
	UIWidgets.set_icon(holder, _selected, Vector2(56, 56))

	var have := int(_inv.call("count_of", _selected)) if _inv != null else 0
	_lbl(_detail, String(d.get("name", "")), 22, BONE, Vector2(RX + 76, DET_Y + 22), Vector2(300, 30))
	_lbl(_detail, "%s · 持 %d" % [ItemDB.category_name(cat), have], 13, BODY,
		Vector2(RX + 76, DET_Y + 54), Vector2(300, 20))
	var desc := _lbl(_detail, _wrap(String(d.get("desc", "")), 40), 12, BODY,
		Vector2(RX, DET_Y + 100), Vector2(620, 40))
	desc.autowrap_mode = TextServer.AUTOWRAP_OFF

	_lbl(_detail, "来源", 12, MUTED, Vector2(RX, DET_Y + 150), Vector2(60, 18))
	_lbl(_detail, _short(String(d.get("source", "—")), 44), 12, BODY,
		Vector2(RX + 56, DET_Y + 150), Vector2(580, 18))
	_lbl(_detail, "用处", 12, MUTED, Vector2(RX, DET_Y + 176), Vector2(60, 18))
	_lbl(_detail, _short(String(d.get("use", "—")), 44), 12, BODY,
		Vector2(RX + 56, DET_Y + 176), Vector2(580, 18))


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
	hov.bg_color = Color(0.6, 0.55, 0.4, 0.10)
	hov.border_color = Color(0, 0, 0, 0)
	b.add_theme_stylebox_override("normal", empty)
	b.add_theme_stylebox_override("hover", hov)
	b.add_theme_stylebox_override("pressed", hov)
	var nm := UITheme.make_label(name, 16 if on else 15, BONE if on else BODY)
	nm.position = Vector2(26, 5)
	nm.size = Vector2(110, 24)
	nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _font != null:
		nm.add_theme_font_override("font", _font)
	b.add_child(nm)
	var cn := UITheme.make_label(count, 13, BRASS if on else MUTED)
	cn.position = Vector2(140, 7)
	cn.size = Vector2(32, 20)
	cn.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	cn.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _font != null:
		cn.add_theme_font_override("font", _font)
	b.add_child(cn)
	return b


func _belt_cell(id: String, p: Vector2) -> Control:
	var box := Control.new()
	box.position = p
	box.size = BELT_CELL
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if id == "":
		return box
	var holder := Control.new()
	holder.position = Vector2((BELT_CELL.x - 38) * 0.5, (BELT_CELL.y - 38) * 0.5)
	holder.size = Vector2(38, 38)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(holder)
	UIWidgets.set_icon(holder, id, Vector2(38, 38))
	return box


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
	hov.bg_color = Color(0.55, 0.50, 0.36, 0.10)
	hov.border_color = Color(0, 0, 0, 0)
	b.add_theme_stylebox_override("normal", empty)
	b.add_theme_stylebox_override("hover", hov)
	b.add_theme_stylebox_override("pressed", hov)
	b.pressed.connect(_on_pick.bind(id))
	box.add_child(b)

	var holder := Control.new()
	holder.position = Vector2((CELL.x - 44) * 0.5, 2)
	holder.size = Vector2(44, 44)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(holder)
	UIWidgets.set_icon(holder, id, Vector2(44, 44))

	var nm := UITheme.make_label(String(ItemDB.get_item(id).get("name", ItemDB.canonical(id))),
		12, BONE if on else BODY)
	nm.position = Vector2(4, CELL.y - 22)
	nm.size = Vector2(CELL.x - 24, 18)
	nm.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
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


func _equipped_tools() -> Array:
	var out: Array = []
	if _tools == null:
		return out
	var eq := String(_tools.get("equipped"))
	if eq != "":
		out.append(eq)
	for id in ItemDB.ORDER:
		if ItemDB.category(id) != "tool":
			continue
		if id == eq:
			continue
		if ItemDB.is_owned(id, _inv, _tools):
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


func _top_items(n: int) -> Array:
	var tmp: Array = []
	if _inv == null:
		return tmp
	for id in ItemDB.ORDER:
		if ItemDB.category(id) == "tool":
			continue
		var c := int(_inv.call("count_of", id))
		if c > 0:
			tmp.append([ItemDB.item_name(id), c])
	tmp.sort_custom(func(a, b): return int(a[1]) > int(b[1]))
	return tmp.slice(0, n)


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
## 草线：直线拆成几笔，端点偏 1.5~2.5px。
func _sk(ci: CanvasItem, a: Vector2, b: Vector2, col: Color, w: float, sd: float) -> void:
	var dist := a.distance_to(b)
	var seg := int(clamp(dist / 12.0, 2.0, 9.0))
	var amp := minf(2.4, dist * 0.06)
	var prev := a
	for i in range(1, seg + 1):
		var t := float(i) / seg
		var p := a.lerp(b, t)
		p += Vector2(sin(t * 6.1 + sd) * amp, sin(t * 5.3 + sd * 1.7) * amp)
		ci.draw_line(prev, p, col, w, true)
		prev = p


## 手绘框：四边各画，四角留 5px 缺口。
func _sk_box(ci: CanvasItem, r: Rect2, col: Color, w: float, sd: float) -> void:
	var g := 3.5
	_sk(ci, Vector2(r.position.x + g, r.position.y), Vector2(r.end.x - g, r.position.y), col, w, sd)
	_sk(ci, Vector2(r.end.x, r.position.y + g), Vector2(r.end.x, r.end.y - g), col, w, sd + 3.1)
	_sk(ci, Vector2(r.end.x - g, r.end.y), Vector2(r.position.x + g, r.end.y), col, w, sd + 5.6)
	_sk(ci, Vector2(r.position.x, r.end.y - g), Vector2(r.position.x, r.position.y + g), col, w, sd + 8.0)


## 手绘圈：一圈抖动折线，首尾不闭合。
func _sk_circle(ci: CanvasItem, c: Vector2, rx: float, ry: float,
		col: Color, w: float, sd: float, seg := 26) -> void:
	var prev := Vector2.ZERO
	for i in seg + 1:
		var t := TAU * float(i) / float(seg) + sd * 0.05
		var p := c + Vector2(cos(t) * (rx + sin(t * 4.0 + sd) * 2.2),
			sin(t) * (ry + cos(t * 3.0 + sd) * 1.6))
		if i > 0:
			ci.draw_line(prev, p, col, w, true)
		prev = p


func _ellipse_poly(c: Vector2, rx: float, ry: float, seg := 26) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in seg:
		var t := TAU * float(i) / float(seg)
		out.append(c + Vector2(cos(t) * rx, sin(t) * ry))
	return out


func _hash(n: float) -> float:
	return fposmod(sin(n * 12.9898) * 43758.5453, 1.0)


## 中文按字数折行。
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


func _short(text: String, n: int) -> String:
	return text if text.length() <= n else text.substr(0, n - 1) + "…"


# ------------------------------------------------------------------ 绘制
## 一张纸的轮廓：四条边都轻微抖，像撕下来没裁齐。
func _paper_poly(ci: CanvasItem, r: Rect2, col: Color) -> void:
	var pts := PackedVector2Array()
	var n := 24
	for i in n + 1:
		var x := r.position.x + r.size.x * float(i) / n
		pts.append(Vector2(x, r.position.y + sin(x * 0.113 + 1.2) * 0.9 + sin(x * 0.371) * 0.5))
	for i in n + 1:
		var y := r.position.y + r.size.y * float(i) / n
		pts.append(Vector2(r.end.x + sin(y * 0.131 + 2.4) * 0.9 + sin(y * 0.411) * 0.5, y))
	for i in range(n, -1, -1):
		var x := r.position.x + r.size.x * float(i) / n
		pts.append(Vector2(x, r.end.y + sin(x * 0.097 + 0.6) * 1.0 + sin(x * 0.313) * 0.6))
	for i in range(n, -1, -1):
		var y := r.position.y + r.size.y * float(i) / n
		pts.append(Vector2(r.position.x + sin(y * 0.121 + 3.1) * 0.9 + sin(y * 0.443) * 0.5, y))
	ci.draw_colored_polygon(pts, col)


func _on_stage_draw() -> void:
	var s := _stage

	# 投影：册子外面一圈
	for i in 11:
		var g := float(i)
		s.draw_rect(Rect2(BX - g, BY - g + 10, BW + g * 2, BH + g * 2),
			Color(0, 0, 0, 0.052), true)

	# 两页纸
	s.draw_rect(Rect2(BX, BY, LS, BH), PAPER_L, true)
	s.draw_rect(Rect2(PAGE_X, BY, PAGE_W, BH), PAPER_R, true)
	# 纸边手绘一圈：先压一条暗线，再让边上有几处豁口
	_sk(s, Vector2(BX, BY), Vector2(BX + LS, BY), Color(PAPER_EDGE.r, PAPER_EDGE.g, PAPER_EDGE.b, 0.9), 1.4, 1.1)
	_sk(s, Vector2(BX, BY + BH), Vector2(BX + LS, BY + BH), Color(PAPER_DEEP.r, PAPER_DEEP.g, PAPER_DEEP.b, 0.8), 1.6, 2.2)
	_sk(s, Vector2(PAGE_X, BY), Vector2(PAGE_X + PAGE_W, BY), Color(PAPER_EDGE.r, PAPER_EDGE.g, PAPER_EDGE.b, 0.9), 1.4, 3.3)
	_sk(s, Vector2(PAGE_X, BY + BH), Vector2(PAGE_X + PAGE_W, BY + BH), Color(PAPER_DEEP.r, PAPER_DEEP.g, PAPER_DEEP.b, 0.8), 1.6, 4.4)

	# 纸的纤维：很淡，只为了让大块纸不是死平
	for i in 70:
		var px := BX + 8.0 + _hash(i * 3.3) * (BW - 16.0)
		var py := BY + 10.0 + _hash(i * 7.9) * (BH - 20.0)
		var llen := 14.0 + _hash(i * 11.1) * 52.0
		var dy := (_hash(i * 13.7) - 0.5) * 4.0
		s.draw_line(Vector2(px, py), Vector2(px + llen, py + dy),
			Color(PAPER_EDGE.r, PAPER_EDGE.g, PAPER_EDGE.b, 0.18), 1.0)

	# 页厚：靠脊和两侧各一道暗，下沿一道
	s.draw_rect(Rect2(BX + LS - 2, BY, 2, BH), Color(PAPER_EDGE.r, PAPER_EDGE.g, PAPER_EDGE.b, 0.55), true)
	s.draw_rect(Rect2(PAGE_X, BY, 2, BH), Color(PAPER_EDGE.r, PAPER_EDGE.g, PAPER_EDGE.b, 0.55), true)
	s.draw_line(Vector2(BX, BY + BH), Vector2(BX + BW, BY + BH),
		Color(PAPER_DEEP.r, PAPER_DEEP.g, PAPER_DEEP.b, 0.7), 2.0)

	_sk(s, Vector2(BX, BY), Vector2(BX, BY + BH),
		Color(PAPER_EDGE.r, PAPER_EDGE.g, PAPER_EDGE.b, 0.85), 1.2, 6.6)
	_sk(s, Vector2(PAGE_X + PAGE_W, BY), Vector2(PAGE_X + PAGE_W, BY + BH),
		Color(PAPER_EDGE.r, PAPER_EDGE.g, PAPER_EDGE.b, 0.85), 1.2, 7.7)

	# 书脊
	s.draw_rect(Rect2(BX + LS, BY, SPINE_W, BH), SPINE)
	s.draw_rect(Rect2(BX + LS + 3, BY, 2, BH), Color(0.248, 0.222, 0.190, 1.0))
	s.draw_rect(Rect2(BX + LS + SPINE_W - 4, BY, 2, BH), Color(0.104, 0.090, 0.074, 1.0))
	for k in 3:
		var cy := BY + 148 + k * 232
		_sk(s, Vector2(BX + LS + 5, cy), Vector2(BX + LS + SPINE_W - 5, cy),
			Color(0.560, 0.446, 0.268, 0.92), 1.8, k * 2.1)
		s.draw_line(Vector2(BX + LS + 6, cy + 1), Vector2(BX + LS + SPINE_W - 6, cy + 1),
			Color(0.360, 0.280, 0.170, 0.55), 1.0)
	_sk(s, Vector2(BX + LS + SPINE_W * 0.5, BY + 34),
		Vector2(BX + LS + SPINE_W * 0.5, BY + BH - 34),
		Color(0.430, 0.360, 0.250, 0.55), 1.1, 4.4)

	# 左页：标题下的两笔、分类签的框、页脚线
	_sk(s, Vector2(LX, BY + 148), Vector2(LX + 188, BY + 146), BRASS, 2.4, 2.4)
	_sk(s, Vector2(LX + 10, BY + 154), Vector2(LX + 152, BY + 153),
		Color(INK.r, INK.g, INK.b, 0.34), 1.2, 5.1)

	var sy := CAT_Y
	for c in CATS:
		var on := _filter == String(c["id"])
		var r := Rect2(Vector2(CAT_X - 8, sy), Vector2(184, 36) + Vector2((_hash(sy) - 0.5) * 3.0, 0))
		if on:
			s.draw_rect(Rect2(r.position + Vector2(2, 2), r.size - Vector2(4, 4)),
				Color(TINT.r, TINT.g, TINT.b, 0.95), true)
			_sk_circle(s, Vector2(r.position.x + 44, r.position.y + r.size.y * 0.5), 38, 16, INK, 2.2, sy * 0.1)
			_sk(s, Vector2(r.position.x + 12, r.position.y + r.size.y - 4),
				Vector2(r.position.x + r.size.x - 16, r.position.y + r.size.y - 4), INK, 2.2, sy * 0.2)
		else:
			_sk_box(s, r, Color(INK.r, INK.g, INK.b, 0.30), 1.2, sy * 0.13)
		sy += 44.0

	_sk(s, Vector2(LX, BY + 690), Vector2(LX + 330, BY + 688), Color(INK.r, INK.g, INK.b, 0.30), 1.3, 7.2)

	# 右页：腰带九格
	var tids := _equipped_tools()
	for i in 9:
		var p := Vector2(RX + i * BELT_STEP, BELT_Y)
		var wob := Vector2((_hash(i * 4.3) - 0.5) * 2.0, (_hash(i * 6.1) - 0.5) * 2.0)
		var filled := i < tids.size()
		s.draw_rect(Rect2(p + Vector2(2, 2), BELT_CELL - Vector2(4, 4)),
			Color(TINT.r, TINT.g, TINT.b, 0.90 if filled else 0.34), true)
		s.draw_line(Vector2(p.x + 4, p.y + 2), Vector2(p.x + BELT_CELL.x - 4, p.y + 2),
			Color(INK.r, INK.g, INK.b, 0.28), 1.4)
		_sk_box(s, Rect2(p + wob, BELT_CELL), Color(INK.r, INK.g, INK.b, 0.52), 1.4, 2.0 + i * 0.9)
	_sk(s, Vector2(RX, BELT_Y - 8), Vector2(RX + 9 * BELT_STEP - 8, BELT_Y - 8),
		Color(INK.r, INK.g, INK.b, 0.24), 1.2, 3.3)

	# 右页：物品格
	var ids := _bag_ids()
	if _selected == "" and ids.size() > 0:
		_selected = String(ids[0])
	for i in COLS * ROWS:
		var col := i % COLS
		var row := i / COLS
		var p := Vector2(RX + col * (CELL.x + GAP.x), GRID_Y + row * (CELL.y + GAP.y))
		var has := i < ids.size()
		var wob := Vector2((_hash(i * 3.7) - 0.5) * 3.0, (_hash(i * 5.3) - 0.5) * 2.4)
		if has:
			s.draw_rect(Rect2(p + Vector2(2, 2), CELL - Vector2(4, 4)),
				Color(TINT.r, TINT.g, TINT.b, 0.85), true)
			s.draw_line(Vector2(p.x + 3, p.y + 2), Vector2(p.x + CELL.x - 3, p.y + 2),
				Color(INK.r, INK.g, INK.b, 0.26), 1.5)
			s.draw_line(Vector2(p.x + 3, p.y + CELL.y - 3), Vector2(p.x + CELL.x - 3, p.y + CELL.y - 3),
				Color(1.0, 0.99, 0.96, 0.55), 1.2)
			_sk_box(s, Rect2(p + wob, CELL), Color(INK.r, INK.g, INK.b, 0.50), 1.5, 1.0 + i * 0.7)
			if String(ids[i]) == _selected:
				_sk_circle(s, p + CELL * 0.5 + wob, CELL.x * 0.64, CELL.y * 0.62, INK, 2.4, 3.3)
				_sk_circle(s, p + CELL * 0.5 + wob, CELL.x * 0.74, CELL.y * 0.72,
					Color(INK.r, INK.g, INK.b, 0.30), 1.1, 5.9)
		else:
			_sk(s, Vector2(p.x + 22, p.y + CELL.y * 0.5), Vector2(p.x + CELL.x - 22, p.y + CELL.y * 0.5),
				Color(INK.r, INK.g, INK.b, 0.26), 1.1, 1.0 + i * 0.7)

	# 右页：详情上方的横线
	_sk(s, Vector2(RX, DET_Y - 18), Vector2(RX + 616, DET_Y - 20),
		Color(INK.r, INK.g, INK.b, 0.34), 1.4, 8.4)
