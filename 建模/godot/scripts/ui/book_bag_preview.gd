# -*- coding: utf-8 -*-
## 「营地台账」背包页真机预览（F8 开关）。
##
## 这不是正式菜单，只是一层独立预览：读真实 inventory / tools 数据，
## 把新方案画出来、能点分类、能点格子。旧的 MenuUI 四页完全不动。
## 认可之后再把这套布局并进 menu_ui + bag_page。
extends Control

const STAGE_SIZE := Vector2(1600, 900)
const BW := 1180.0
const BH := 760.0
const BX := 210.0
const BY := 70.0
const LS := 466.0
const SPINE_W := 34.0
const PAGE_X := 710.0
const PAGE_W := 680.0
const GRID_X := 56.0
const GRID_Y := 208.0
const CELL := Vector2(56, 72)
const GAP := 8.0
const BELT_X := 74.0
const BELT_Y := 160.0
const BELT_CELL := Vector2(52, 64)
const BELT_STEP := 60.0

const DESK := Color(0.010, 0.009, 0.007, 0.93)
const PAPER_L := Color(0.255, 0.231, 0.194, 0.998)
const PAPER_R := Color(0.236, 0.214, 0.180, 0.998)
const PAPER_BACK := Color(0.316, 0.288, 0.242, 1.0)
const SPINE_C := Color(0.075, 0.062, 0.048, 0.998)
const INK := Color(0.020, 0.015, 0.009, 0.62)
const INK_SOFT := Color(0.020, 0.015, 0.009, 0.30)
const RIM_HI := Color(1.0, 0.96, 0.88, 0.13)
const RIM_HI_SOFT := Color(1.0, 0.96, 0.88, 0.05)
const SIGN_ON := Color(0.300, 0.268, 0.216, 0.98)
const CELL_ON := Color(0.302, 0.270, 0.220, 0.99)
const BRASS := Color(0.784, 0.643, 0.294, 1.0)
const BRASS_DIM := Color(0.480, 0.360, 0.150, 1.0)
const BONE := Color(0.060, 0.046, 0.030, 1.0)
const BODY := Color(0.105, 0.084, 0.058, 1.0)
const MUTED := Color(0.150, 0.128, 0.096, 1.0)
const DIM := Color(0.192, 0.168, 0.132, 1.0)
const FAINT := Color(0.216, 0.192, 0.156, 1.0)

const ROW_CN := ["一", "二", "三", "四"]
const CATS := [
	{"id": "all", "name": "全部"},
	{"id": "tool", "name": "工具"},
	{"id": "material", "name": "材料"},
	{"id": "food", "name": "食物"},
	{"id": "container", "name": "容器"},
]
const TABS := ["背包", "图鉴", "制作", "角色"]

var _stage: Control
var _backdrop: ColorRect
var _left: Control
var _grid: Control
var _belt: Control
var _detail: Control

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
	_grid = _layer(_stage)
	_belt = _layer(_stage)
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
	if ke.physical_keycode == KEY_F8:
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
	_build_belt()
	_build_grid()
	_build_detail()
	_stage.queue_redraw()


func _build_left() -> void:
	_clear(_left)
	var day := "第 1 天"
	if _day != null:
		var ds := float(_day.get("days"))
		var sn := String(_day.call("season_name")) if _day.has_method("season_name") else ""
		day = "第 %d 天 · %s" % [int(floor(ds)) + 1, sn] if sn != "" else "第 %d 天" % [int(floor(ds)) + 1]

	_lbl(_left, "叠墟", 34, BONE, Vector2(BX + 46, BY + 42), Vector2(280, 44))
	_lbl(_left, UITheme.tracked("营地台账"), 12, MUTED, Vector2(BX + 46, BY + 94), Vector2(280, 18))
	var rule := ColorRect.new()
	rule.position = Vector2(BX + 46, BY + 122)
	rule.size = Vector2(168, 2)
	rule.color = BRASS_DIM
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_left.add_child(rule)
	_lbl(_left, day, 11, DIM, Vector2(BX + 46, BY + 136), Vector2(280, 16))

	var sy := BY + 190
	for c in CATS:
		var id := String(c["id"])
		var on := _filter == id
		var b := _sign_button(String(c["name"]), str(_owned_count(id)), on)
		b.position = Vector2(BX + 42, sy)
		b.size = Vector2(176, 32)
		b.pressed.connect(_on_filter.bind(id))
		_left.add_child(b)
		sy += 42.0

	_lbl(_left, UITheme.tracked("分类"), 11, MUTED, Vector2(BX + 46, BY + 168), Vector2(120, 16))
	_lbl(_left, UITheme.tracked("今日"), 11, MUTED, Vector2(BX + 46, BY + 420), Vector2(120, 16))
	var total := int(_inv.call("total")) if _inv != null else 0
	var cap := int(_inv.get("capacity")) if _inv != null else 45
	var kinds := 0
	if _inv != null:
		var cv = _inv.get("counts")
		if cv is Dictionary:
			kinds = (cv as Dictionary).size()
	var eq := String(_tools.get("equipped")) if _tools != null else ""
	var eq_name := ItemDB.item_name(eq) if eq != "" else "空手"
	var notes := [
		"负重 %d / %d，还剩 %d" % [total, cap, cap - total],
		"物品种类 %d，工具 %d 把" % [kinds, _owned_count("tool")],
		"手上：%s" % eq_name,
	]
	var ty := BY + 448
	for n in notes:
		var dot := ColorRect.new()
		dot.position = Vector2(BX + 46, ty + 7)
		dot.size = Vector2(3, 3)
		dot.color = Color(0.44, 0.36, 0.20, 0.85)
		dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_left.add_child(dot)
		_lbl(_left, n, 11, DIM, Vector2(BX + 58, ty), Vector2(360, 18))
		ty += 26

	_lbl(_left, UITheme.tracked("仓里最多"), 11, MUTED, Vector2(BX + 46, BY + 548), Vector2(200, 16))
	var arr: Array = []
	if _inv != null:
		for id in ItemDB.ORDER:
			if ItemDB.category(id) == "tool":
				continue
			var n := int(_inv.call("count_of", id))
			if n > 0:
				arr.append([id, n])
	arr.sort_custom(func(a, b): return int(a[1]) > int(b[1]))
	var my := BY + 576
	for i in range(mini(3, arr.size())):
		var pair = arr[i]
		_lbl(_left, "%s  %d" % [ItemDB.item_name(String(pair[0])), int(pair[1])], 11, DIM,
			Vector2(BX + 46, my), Vector2(360, 18))
		my += 26

	var foot := ColorRect.new()
	foot.position = Vector2(BX + 46, BY + 690)
	foot.size = Vector2(376, 1)
	foot.color = INK_SOFT
	foot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_left.add_child(foot)
	_lbl(_left, "壹 · 十二", 11, MUTED, Vector2(BX + 46, BY + 700), Vector2(120, 16))
	_lbl(_left, "F8 合上", 11, MUTED, Vector2(BX + 270, BY + 700), Vector2(152, 16),
		HORIZONTAL_ALIGNMENT_RIGHT)


func _build_belt() -> void:
	_clear(_belt)
	_lbl(_belt, "背包", 24, BONE, Vector2(PAGE_X + 26, BY + 24), Vector2(200, 32))
	var total := int(_inv.call("total")) if _inv != null else 0
	var cap := int(_inv.get("capacity")) if _inv != null else 45
	_lbl(_belt, "负重 %d / %d" % [total, cap], 11, MUTED,
		Vector2(PAGE_X + 500, BY + 38), Vector2(154, 18), HORIZONTAL_ALIGNMENT_RIGHT)

	_lbl(_belt, UITheme.tracked("腰带"), 11, MUTED, Vector2(PAGE_X + 26, BY + 84), Vector2(120, 16))
	var order := _belt_order()
	var eq := String(_tools.get("equipped")) if _tools != null else ""
	for i in order.size():
		var id := String(order[i])
		var has := false
		if _tools != null:
			has = bool(_tools.call("has_tool", id))
		var on := _selected == id and has
		var p := Vector2(PAGE_X + BELT_X + i * BELT_STEP, BY + BELT_Y - 56)
		var box := _slot_box(id, p, BELT_CELL, on, "equipped" if id == eq else ("owned" if has else "unmade"), 40)
		if id == eq:
			var bar := ColorRect.new()
			bar.position = Vector2(4, -2)
			bar.size = Vector2(BELT_CELL.x - 8, 2)
			bar.color = BRASS
			bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
			box.add_child(bar)
		_belt.add_child(box)

	# 页底垂出的四条布书签（书签底由 _draw 画，字挂在这里）
	var bx := BX + 46
	for t in TABS:
		for k in String(t).length():
			_lbl(_belt, String(t).substr(k, 1), 11, Color(0.965, 0.925, 0.845, 0.98),
				Vector2(bx, BY + BH - 7 + k * 17), Vector2(34, 18), HORIZONTAL_ALIGNMENT_CENTER)
		bx += 66.0


func _build_grid() -> void:
	_clear(_grid)
	_lbl(_grid, UITheme.tracked("负重"), 11, MUTED, Vector2(PAGE_X + 26, BY + 186), Vector2(300, 16))
	var ids := _bag_ids()
	if _selected == "" and ids.size() > 0:
		_selected = String(ids[0])
	var total_slots := 36
	for i in total_slots:
		var col := i % 9
		var row := i / 9
		var p := Vector2(PAGE_X + GRID_X + col * (CELL.x + GAP), BY + GRID_Y + row * (CELL.y + 8))
		var id := String(ids[i]) if i < ids.size() else ""
		var cnt := int(_inv.call("count_of", id)) if (id != "" and _inv != null) else 0
		var box := _slot_box(id, p, CELL, id != "" and id == _selected, "own", 42)
		if id != "" and cnt >= 0:
			_lbl(box, str(cnt), 10, BRASS_DIM if id == _selected else FAINT,
				Vector2(CELL.x - 20, 2), Vector2(18, 14), HORIZONTAL_ALIGNMENT_RIGHT)
		_grid.add_child(box)

	for row in 4:
		var y := BY + GRID_Y + row * (CELL.y + 8)
		var num := _lbl(_grid, ROW_CN[row], 12, MUTED, Vector2(PAGE_X + 26, y + 26), Vector2(20, 20),
			HORIZONTAL_ALIGNMENT_RIGHT)
		num.name = "RowNum%d" % row


func _build_detail() -> void:
	_clear(_detail)
	if _selected == "":
		_lbl(_detail, "背包里现在没有可显示的物品。", 12, MUTED,
			Vector2(PAGE_X + 26, BY + 560), Vector2(600, 18))
		return
	var d := ItemDB.get_item(_selected)
	var cat := ItemDB.category(_selected)
	var holder := Control.new()
	holder.position = Vector2(PAGE_X + 26, BY + 546)
	holder.size = Vector2(76, 76)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_detail.add_child(holder)
	UIWidgets.set_icon(holder, _selected, Vector2(76, 76))

	var have := int(_inv.call("count_of", _selected)) if _inv != null else 0
	_lbl(_detail, String(d.get("name", "")), 22, BONE, Vector2(PAGE_X + 116, BY + 538), Vector2(300, 30))
	_lbl(_detail, "%s · 持有 %d" % [ItemDB.category_name(cat), have], 11, MUTED,
		Vector2(PAGE_X + 116, BY + 572), Vector2(320, 16))
	var desc := _lbl(_detail, String(d.get("desc", "")), 12, BODY,
		Vector2(PAGE_X + 116, BY + 600), Vector2(520, 34))
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.clip_text = false

	_lbl(_detail, UITheme.tracked("来源"), 11, MUTED, Vector2(PAGE_X + 26, BY + 650), Vector2(80, 16))
	_lbl(_detail, String(d.get("source", "—")), 11, BODY,
		Vector2(PAGE_X + 26, BY + 668), Vector2(620, 18))
	_lbl(_detail, UITheme.tracked("用途"), 11, MUTED, Vector2(PAGE_X + 26, BY + 692), Vector2(80, 16))
	_lbl(_detail, String(d.get("use", "—")), 11, BODY,
		Vector2(PAGE_X + 26, BY + 710), Vector2(620, 18))
	_lbl(_detail, "12", 12, FAINT, Vector2(PAGE_X + 610, BY + 712), Vector2(40, 18),
		HORIZONTAL_ALIGNMENT_RIGHT)


# ------------------------------------------------------------------ 组件
func _lbl(parent: Control, text: String, fs: int, col: Color, pos: Vector2,
		sz: Vector2, align: int = HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var l := UITheme.make_label(text, fs, col)
	l.position = pos
	l.size = sz
	l.horizontal_alignment = align
	l.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	l.clip_text = true
	parent.add_child(l)
	return l


func _sign_button(name: String, count: String, on: bool) -> Button:
	var b := Button.new()
	b.text = ""
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	var sb := StyleBoxFlat.new()
	sb.bg_color = SIGN_ON if on else Color(0, 0, 0, 0)
	sb.border_color = BRASS if on else Color(0, 0, 0, 0)
	sb.border_width_left = 3 if on else 0
	var hb := sb.duplicate() as StyleBoxFlat
	hb.bg_color = SIGN_ON if on else Color(1, 1, 1, 0.05)
	var pb := sb.duplicate() as StyleBoxFlat
	pb.bg_color = Color(0.285, 0.255, 0.205, 0.98)
	b.add_theme_stylebox_override("normal", sb)
	b.add_theme_stylebox_override("hover", hb)
	b.add_theme_stylebox_override("pressed", pb)
	var nm := UITheme.make_label(name, 12, BONE if on else BODY)
	nm.position = Vector2(20, 6)
	nm.size = Vector2(90, 20)
	nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(nm)
	var cn := UITheme.make_label(count, 11, BRASS_DIM if on else MUTED)
	cn.position = Vector2(136, 7)
	cn.size = Vector2(28, 18)
	cn.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	cn.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(cn)
	if not on:
		var ul := ColorRect.new()
		ul.position = Vector2(20, 30)
		ul.size = Vector2(124, 1)
		ul.color = INK_SOFT
		ul.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(ul)
	return b


func _slot_box(id: String, p: Vector2, sz: Vector2, on: bool, state: String, icon_px: int) -> Control:
	var box := Control.new()
	box.position = p
	box.size = sz
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if id == "":
		return box
	var b := Button.new()
	b.size = sz
	b.text = ""
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	var empty := StyleBoxFlat.new()
	empty.bg_color = Color(0, 0, 0, 0)
	empty.border_color = Color(0, 0, 0, 0)
	var hov := StyleBoxFlat.new()
	hov.bg_color = Color(1, 0.95, 0.86, 0.06)
	hov.border_color = Color(0, 0, 0, 0)
	var prs := StyleBoxFlat.new()
	prs.bg_color = Color(1, 0.95, 0.86, 0.11)
	prs.border_color = Color(0, 0, 0, 0)
	b.add_theme_stylebox_override("normal", empty)
	b.add_theme_stylebox_override("hover", hov)
	b.add_theme_stylebox_override("pressed", prs)
	b.pressed.connect(_on_pick.bind(id))
	box.add_child(b)

	var inner := Control.new()
	inner.position = Vector2((sz.x - icon_px) * 0.5, 5)
	inner.size = Vector2(icon_px, icon_px)
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(inner)
	UIWidgets.set_icon(inner, id, Vector2(icon_px, icon_px))
	if state == "unmade":
		inner.modulate = Color(0.52, 0.50, 0.47, 0.55)

	var nm := UITheme.make_label(String(ItemDB.get_item(id).get("name", ItemDB.canonical(id))),
		10 if sz.x < 56 else 11, BONE if on else BODY)
	nm.position = Vector2(0, sz.y - 18)
	nm.size = Vector2(sz.x, 15)
	nm.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	nm.clip_text = true
	nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(nm)

	if on:
		var pin := ColorRect.new()
		pin.position = Vector2(sz.x / 2 - 1, -7)
		pin.size = Vector2(2, 7)
		pin.color = BRASS_DIM
		pin.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(pin)
		var tip := ColorRect.new()
		tip.position = Vector2(sz.x / 2 - 2, -9)
		tip.size = Vector2(4, 4)
		tip.color = BRASS
		tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(tip)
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


func _belt_order() -> Array:
	if _tools != null and is_instance_valid(_tools) and _tools.get_script() != null:
		var m: Dictionary = _tools.get_script().get_script_constant_map()
		var v = m.get("CYCLE_ORDER", null)
		if v is Array and not (v as Array).is_empty():
			return v
	return ["stone_axe", "iron_axe", "stone_pickaxe", "iron_pickaxe", "obsidian_pickaxe", "spear", "iron_spear", "obsidian_spear", "torch"]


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


# ------------------------------------------------------------------ 绘制
func _on_stage_draw() -> void:
	var s := _stage
	for i in 8:
		var g := float(i)
		s.draw_rect(Rect2(BX - g, BY - g + 5, BW + g * 2, BH + g * 2), Color(0, 0, 0, 0.035), true)
	for i in 4:
		var off := float(4 - i)
		s.draw_rect(Rect2(BX + 5 + off, BY + BH - 1 + off * 1.8, BW - 10 - off * 2, 2),
			Color(PAPER_BACK.r, PAPER_BACK.g, PAPER_BACK.b, 0.22 + 0.14 * i), true)

	s.draw_rect(Rect2(BX, BY, LS, BH), PAPER_L, true)
	s.draw_rect(Rect2(BX + LS + SPINE_W, BY, PAGE_W, BH), PAPER_R, true)

	s.draw_rect(Rect2(BX + LS, BY, SPINE_W, BH), SPINE_C, true)
	for i in 44:
		var a := 0.34 * pow(1.0 - float(i) / 44.0, 1.5)
		s.draw_rect(Rect2(BX + LS - 44 + i, BY, 1, BH), Color(0.02, 0.015, 0.008, a), true)
		s.draw_rect(Rect2(BX + LS + SPINE_W + i, BY, 1, BH), Color(0.02, 0.015, 0.008, a), true)

	for y in [150.0, 380.0, 610.0]:
		var cy: float = BY + float(y)
		s.draw_rect(Rect2(BX + LS + 4, cy - 2, SPINE_W - 8, 20), Color(0.010, 0.008, 0.005, 0.88), true)
		s.draw_line(Vector2(BX + LS + 7, cy + 7), Vector2(BX + LS + SPINE_W - 7, cy + 7),
			Color(0.72, 0.58, 0.34, 0.92), 2.0)
		s.draw_line(Vector2(BX + LS + 7, cy + 9), Vector2(BX + LS + SPINE_W - 7, cy + 9),
			Color(1, 0.96, 0.88, 0.16), 1.0)

	for r in [Rect2(BX, BY, LS, BH), Rect2(BX + LS + SPINE_W, BY, PAGE_W, BH)]:
		s.draw_line(Vector2(r.position.x, r.position.y), Vector2(r.end.x, r.position.y), RIM_HI, 1.0)
		s.draw_line(Vector2(r.position.x, r.end.y), Vector2(r.end.x, r.end.y), INK, 1.0)
		s.draw_line(Vector2(r.position.x, r.position.y), Vector2(r.position.x, r.end.y), INK, 1.0)
		s.draw_line(Vector2(r.end.x, r.position.y), Vector2(r.end.x, r.end.y),
			INK_SOFT, 1.0)

	var cx := BX + BW
	var cb := BY + BH
	s.draw_colored_polygon(PackedVector2Array([
		Vector2(cx - 34, cb), Vector2(cx, cb - 34), Vector2(cx - 34, cb - 34)
	]), Color(PAPER_BACK.r, PAPER_BACK.g, PAPER_BACK.b, 0.99))
	s.draw_line(Vector2(cx - 34, cb - 34), Vector2(cx, cb - 34), RIM_HI, 1.0)
	s.draw_line(Vector2(cx - 34, cb - 34), Vector2(cx - 34, cb), INK_SOFT, 1.0)

	var hy := BY + 72
	s.draw_line(Vector2(PAGE_X + 26, hy), Vector2(PAGE_X + PAGE_W - 26, hy), INK, 2.0)
	s.draw_line(Vector2(PAGE_X + 26, hy + 2), Vector2(PAGE_X + PAGE_W - 26, hy + 2), RIM_HI_SOFT, 1.0)

	var ids := _bag_ids()
	if _selected == "" and ids.size() > 0:
		_selected = String(ids[0])

	# 腰带九格：先铺空槽底
	for i in 9:
		var bp := Vector2(PAGE_X + BELT_X + i * BELT_STEP, BY + BELT_Y - 56)
		s.draw_rect(Rect2(bp, BELT_CELL), Color(0.216, 0.196, 0.165, 1.0), true)
		s.draw_line(bp, Vector2(bp.x + BELT_CELL.x, bp.y), Color(0, 0, 0, 0.24), 1.0)
		s.draw_line(Vector2(bp.x, bp.y + BELT_CELL.y - 1),
			Vector2(bp.x + BELT_CELL.x, bp.y + BELT_CELL.y - 1), RIM_HI_SOFT, 1.0)

	for row in 4:
		var y := BY + GRID_Y + row * (CELL.y + 8)
		# 空槽：整行九格都先压一个凹位，空行才不是一刀白纸
		for c in 9:
			var cp := Vector2(PAGE_X + GRID_X + c * (CELL.x + GAP), y)
			s.draw_rect(Rect2(cp, CELL), Color(0.216, 0.196, 0.165, 1.0), true)
			s.draw_line(cp, Vector2(cp.x + CELL.x, cp.y), Color(0, 0, 0, 0.24), 1.0)
			s.draw_line(Vector2(cp.x, cp.y + CELL.y - 1), Vector2(cp.x + CELL.x, cp.y + CELL.y - 1),
				RIM_HI_SOFT, 1.0)
		s.draw_line(Vector2(PAGE_X + 26, y + CELL.y), Vector2(PAGE_X + 654, y + CELL.y), INK, 1.0)
		s.draw_line(Vector2(PAGE_X + 26, y + CELL.y + 1), Vector2(PAGE_X + 654, y + CELL.y + 1),
			RIM_HI_SOFT, 1.0)
		for c in range(0, 9):
			if ids.is_empty():
				break
			var idx := row * 9 + c
			if idx >= ids.size():
				break
			if String(ids[idx]) == _selected:
				s.draw_rect(Rect2(PAGE_X + GRID_X + c * (CELL.x + GAP) - 4, y - 4, CELL.x + 8, CELL.y + 6),
					CELL_ON, true)
				s.draw_line(Vector2(PAGE_X + GRID_X + c * (CELL.x + GAP) - 4, y + CELL.y + 5),
					Vector2(PAGE_X + GRID_X + c * (CELL.x + GAP) + CELL.x + 4, y + CELL.y + 5),
					Color(BRASS.r, BRASS.g, BRASS.b, 0.40), 2.0)

	var bx := BX + 46
	for i in TABS.size():
		var on := i == 0
		s.draw_rect(Rect2(bx + 3, BY + BH - 18, 34, 9), Color(0, 0, 0, 0.30), true)
		var col := Color(0.545, 0.208, 0.163, 0.998) if on else Color(0.300, 0.258, 0.208, 0.998)
		s.draw_rect(Rect2(bx, BY + BH - 16, 34, 84), col, true)
		s.draw_line(Vector2(bx, BY + BH - 16), Vector2(bx, BY + BH + 68), Color(1, 1, 1, 0.10), 1.0)
		bx += 66.0



