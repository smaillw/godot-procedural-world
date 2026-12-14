# -*- coding: utf-8 -*-
## 「背包」界面真机预览（F7 开关）—— 传统生存冒险游戏的样子。
##
## 深木面板 + 铜铆钉 + 方格物品栏 + 右侧详情，暗底暖白字。
## 手绘只留在两处：边框都是一笔画到底的墨线（四角不严丝合缝），铆钉和凹槽的圈也是手画的。
## 不做纸、不做书。
##
## 数据与交互：读 inventory / tools，能点分类、点格。
extends Control

const STAGE_SIZE := Vector2(1600, 900)

const PX := 210.0
const PY := 155.0
const PW := 1180.0
const PH := 520.0
const HEAD_H := 74.0
const FRAME := 12.0

const TAB_Y := PY + 28.0
const TAB_W := 86.0
const TAB_STEP := 92.0

const EX := 246.0
const E_SLOT := Vector2(48, 48)
const E_GAP := 8.0
const E_COUNT := 6

const GX := 346.0
const CELL := Vector2(60, 60)
const GAP := 7.0
const COLS := 9
const ROWS := 5

const DX := 990.0
const DW := 370.0

const BELT_Y := 609.0

# 暗底 + 暖白字：面板 0.122，正文 0.94，对比约 8.0:1
const BACKDROP := Color(0.018, 0.016, 0.014, 0.95)
const FRAME_COL := Color(0.060, 0.047, 0.034, 1.0)
const PANEL := Color(0.124, 0.104, 0.082, 1.0)
const PANEL_HEAD := Color(0.156, 0.130, 0.100, 1.0)
const SLOT := Color(0.066, 0.054, 0.041, 1.0)
const SLOT_HI := Color(0.176, 0.146, 0.112, 1.0)
const EDGE_DARK := Color(0.030, 0.024, 0.018, 1.0)
const EDGE_LIT := Color(0.300, 0.252, 0.196, 1.0)
const WOOD_GRAIN := Color(0.048, 0.039, 0.030, 1.0)
const BRASS := Color(0.780, 0.612, 0.294, 1.0)
const BRASS_DIM := Color(0.502, 0.382, 0.180, 1.0)
const ORANGE := Color(0.880, 0.548, 0.190, 1.0)
const SANGUINE := Color(0.760, 0.216, 0.150, 1.0)

const TEXT := Color(0.940, 0.906, 0.848, 1.0)
const TEXT_2 := Color(0.860, 0.820, 0.752, 1.0)
const TEXT_DIM := Color(0.660, 0.618, 0.556, 1.0)
const TEXT_MUTED := Color(0.470, 0.436, 0.390, 1.0)

const CATS := [
	{"id": "all", "name": "全部"},
	{"id": "tool", "name": "工具"},
	{"id": "material", "name": "材料"},
	{"id": "food", "name": "食物"},
	{"id": "container", "name": "容器"},
]

## 工具的真实快捷键（tools.gd _unhandled_input）：1 空手 2 斧 3 矛 4 火把 5 镐。
const HOTKEY := {
	"stone_axe": "2", "iron_axe": "2",
	"stone_spear": "3", "spear": "3", "iron_spear": "3", "obsidian_spear": "3",
	"torch": "4",
	"stone_pickaxe": "5", "iron_pickaxe": "5", "obsidian_pickaxe": "5",
}

var _stage: Control
var _backdrop: ColorRect
var _head: Control
var _slots: Control
var _detail: Control

var _font: FontFile

var _inv: Node
var _tools: Node
var _hud: Node
var _minimap: CanvasLayer
var _hud_was := true
var _minimap_was := true

var _filter := "all"
var _selected := ""
var _open := false
var _pulse := 0.0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false

	var ff := FontFile.new()
	if ff.load_dynamic_font("C:/Windows/Fonts/simkai.ttf") == OK:
		_font = ff

	_inv = get_tree().get_first_node_in_group(&"inventory")
	_tools = get_tree().get_first_node_in_group(&"tools")
	var cs := get_tree().current_scene
	if cs != null:
		_hud = cs.get_node_or_null("HUD")
		_minimap = cs.get_node_or_null("Minimap") as CanvasLayer

	_backdrop = ColorRect.new()
	_backdrop.color = BACKDROP
	_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_backdrop)

	_stage = Control.new()
	_stage.size = STAGE_SIZE
	_stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_stage)
	_stage.draw.connect(_on_stage_draw)

	_head = _layer(_stage)
	_slots = _layer(_stage)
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
	if not is_instance_valid(_stage):
		return
	var vp := get_viewport_rect().size
	if vp.x <= 0.0 or vp.y <= 0.0:
		return
	var s := minf(vp.x / STAGE_SIZE.x, vp.y / STAGE_SIZE.y)
	_stage.scale = Vector2(s, s)
	_stage.position = (vp - STAGE_SIZE * s) * 0.5
	if is_instance_valid(_backdrop):
		_backdrop.position = Vector2.ZERO
		_backdrop.size = vp


func _process(delta: float) -> void:
	if not _open or not is_instance_valid(_stage):
		return
	_pulse = fmod(_pulse + delta * 4.0, TAU)
	if _load_ratio() >= 0.95:
		_stage.queue_redraw()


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
	_build_head()
	_build_slots()
	_build_detail()
	_stage.queue_redraw()


func _build_head() -> void:
	_clear(_head)
	var total := int(_inv.call("total")) if _inv != null else 0
	var cap := int(_inv.get("capacity")) if _inv != null else 45
	var kinds := 0
	if _inv != null:
		for id in ItemDB.ORDER:
			if int(_inv.call("count_of", id)) > 0:
				kinds += 1
	# 标题与右上角读数同一基线
	_lbl(_head, "背包", 32, TEXT, Vector2(PX + 36, PY + 8), Vector2(140, 44))
	_lbl(_head, "收藏 %d 种" % kinds, 15, BRASS,
		Vector2(PX + PW - 246, PY + 23), Vector2(210, 24), HORIZONTAL_ALIGNMENT_RIGHT)

	var tx := PX + 134.0
	for c in CATS:
		var id := String(c["id"])
		var on := _filter == id
		var b := _tab_button(String(c["name"]), on)
		b.position = Vector2(tx, TAB_Y)
		b.size = Vector2(TAB_W, 34)
		b.pressed.connect(_on_filter.bind(id))
		_head.add_child(b)
		tx += TAB_STEP


func _build_slots() -> void:
	_clear(_slots)
	var tids := _equipped_tools()
	for i in E_COUNT:
		var p := Vector2(EX, GY0() + i * (E_SLOT.y + E_GAP))
		var id := String(tids[i]) if i < tids.size() else ""
		var box := _equip_slot(id, p)
		if id != "" and HOTKEY.has(id):
			_lbl(box, String(HOTKEY[id]), 11, BRASS_DIM, Vector2(2, -1), Vector2(14, 14))
		_slots.add_child(box)

	var ids := _bag_ids()
	if _selected == "" and ids.size() > 0:
		_selected = String(ids[0])
	for i in COLS * ROWS:
		var col := i % COLS
		var row := i / COLS
		var p := Vector2(GX + col * (CELL.x + GAP), GY0() + row * (CELL.y + GAP))
		var id := String(ids[i]) if i < ids.size() else ""
		var box := _bag_cell(id, p, id != "" and id == _selected)
		if id != "":
			var cnt := int(_inv.call("count_of", id)) if _inv != null else 0
			if cnt > 0:
				var c := _lbl(box, "%d" % cnt, 14, BRASS if id == _selected else TEXT,
					Vector2(CELL.x - 28, CELL.y - 25), Vector2(24, 20), HORIZONTAL_ALIGNMENT_RIGHT)
				c.add_theme_color_override("font_outline_color", Color(0.020, 0.016, 0.012, 0.95))
				c.add_theme_constant_override("outline_size", 2)
		_slots.add_child(box)

	if ids.is_empty():
		var gy := GY0()
		var hint := "这一栏还空着"
		for c in CATS:
			if String(c["id"]) == _filter and _filter != "all":
				hint = "还没有%s" % String(c["name"])
		_lbl(_slots, hint, 18, TEXT_DIM,
			Vector2(GX, gy + (ROWS * (CELL.y + GAP) - GAP) * 0.5 - 13),
			Vector2(COLS * (CELL.x + GAP) - GAP, 28), HORIZONTAL_ALIGNMENT_CENTER)


func GY0() -> float:
	return PY + HEAD_H + 12.0


func _build_detail() -> void:
	_clear(_detail)
	var gy := GY0()
	if _selected == "":
		_lbl(_detail, "没有选中物品", 16, TEXT_DIM, Vector2(DX, gy + 40), Vector2(DW, 24))
		return
	var d := ItemDB.get_item(_selected)
	var cat := ItemDB.category(_selected)
	var have := int(_inv.call("count_of", _selected)) if _inv != null else 0

	var holder := Control.new()
	holder.position = Vector2(DX, gy + 2)
	holder.size = Vector2(88, 88)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.modulate = Color(1.0, 0.96, 0.90)
	_detail.add_child(holder)
	_icon(holder, _selected, Vector2(88, 88), 0.52)

	_lbl(_detail, String(d.get("name", "")), 30, TEXT,
		Vector2(DX + 102, gy + 2), Vector2(DW - 102, 40))
	_lbl(_detail, ItemDB.category_name(cat), 14, TEXT_DIM,
		Vector2(DX + 104, gy + 46), Vector2(DW - 104, 20))
	_lbl(_detail, "持有 %d" % have, 16, BRASS,
		Vector2(DX + 104, gy + 68), Vector2(DW - 104, 22))

	var desc := _lbl(_detail, _wrap(String(d.get("desc", "")), 24), 14, TEXT_2,
		Vector2(DX, gy + 112), Vector2(DW, 60))
	desc.autowrap_mode = TextServer.AUTOWRAP_OFF

	_lbl(_detail, "来源", 12, BRASS, Vector2(DX + 12, gy + 174), Vector2(DW, 18))
	var src := _lbl(_detail, _wrap(String(d.get("source", "—")), 24), 13, TEXT_2,
		Vector2(DX, gy + 194), Vector2(DW, 42))
	src.autowrap_mode = TextServer.AUTOWRAP_OFF
	_lbl(_detail, "用处", 12, BRASS, Vector2(DX + 12, gy + 252), Vector2(DW, 18))
	var use := _lbl(_detail, _wrap(String(d.get("use", "—")), 24), 13, TEXT_2,
		Vector2(DX, gy + 272), Vector2(DW, 42))
	use.autowrap_mode = TextServer.AUTOWRAP_OFF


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


func _tab_button(name: String, on: bool) -> Button:
	var b := Button.new()
	b.text = ""
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	var empty := StyleBoxFlat.new()
	empty.bg_color = Color(0, 0, 0, 0)
	empty.border_color = Color(0, 0, 0, 0)
	var hov := StyleBoxFlat.new()
	hov.bg_color = Color(1, 0.86, 0.6, 0.09)
	hov.border_color = Color(0, 0, 0, 0)
	b.add_theme_stylebox_override("normal", empty)
	b.add_theme_stylebox_override("hover", hov)
	b.add_theme_stylebox_override("pressed", hov)
	var nm := UITheme.make_label(name, 19, BRASS if on else TEXT_DIM)
	nm.position = Vector2(0, 2)
	nm.size = Vector2(TAB_W, 30)
	nm.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _font != null:
		nm.add_theme_font_override("font", _font)
	b.add_child(nm)
	return b


## 图标 + 一圈按剪影烘的外发光：深色工具压在暗底上也能看出形状。
func _icon(holder: Control, id: String, sz: Vector2, glow_a: float) -> void:
	UIWidgets.set_icon(holder, id, sz)
	var gp := ItemDB.glow_path(id)
	if glow_a <= 0.0 or gp == "":
		return
	var tr := TextureRect.new()
	tr.size = sz * 1.25
	tr.position = -sz * 0.125
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.texture = load(gp) as Texture2D
	tr.modulate = Color(1.0, 0.90, 0.72, glow_a)
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(tr)
	holder.move_child(tr, 0)


func _equip_slot(id: String, p: Vector2) -> Control:
	var box := Control.new()
	box.position = p
	box.size = E_SLOT
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if id == "":
		return box
	var holder := Control.new()
	holder.position = Vector2((E_SLOT.x - 34) * 0.5, (E_SLOT.y - 34) * 0.5 + 5)
	holder.size = Vector2(34, 34)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.modulate = Color(1.34, 1.27, 1.16)
	box.add_child(holder)
	_icon(holder, id, Vector2(34, 34), 0.55)
	return box


func _bag_cell(id: String, p: Vector2, on: bool) -> Control:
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
	hov.bg_color = Color(1, 0.88, 0.62, 0.06)
	hov.border_color = Color(BRASS.r, BRASS.g, BRASS.b, 0.55)
	hov.set_border_width_all(1)
	b.add_theme_stylebox_override("normal", empty)
	b.add_theme_stylebox_override("hover", hov)
	b.add_theme_stylebox_override("pressed", hov)
	b.pressed.connect(_on_pick.bind(id))
	box.add_child(b)

	var holder := Control.new()
	holder.position = Vector2((CELL.x - 46) * 0.5, 1)
	holder.size = Vector2(46, 46)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.modulate = Color(0.98, 0.94, 0.88) if not on else Color(1.0, 0.98, 0.92)
	box.add_child(holder)
	_icon(holder, id, Vector2(46, 46), 0.14 if not on else 0.55)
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
	for id in ["backpack", "big_backpack"]:
		if ItemDB.is_owned(id, _inv, _tools):
			out.append(id)
	return out


func _load_ratio() -> float:
	var total := int(_inv.call("total")) if _inv != null else 0
	var cap := int(_inv.get("capacity")) if _inv != null else 45
	return clampf(float(total) / maxf(1.0, float(cap)), 0.0, 1.0)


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
func _sk(ci: CanvasItem, a: Vector2, b: Vector2, col: Color, w: float, sd: float) -> void:
	var dist := a.distance_to(b)
	var seg := int(clamp(dist / 18.0, 2.0, 10.0))
	var amp := minf(0.9, dist * 0.030)
	var prev := a
	for i in range(1, seg + 1):
		var t := float(i) / seg
		var p := a.lerp(b, t)
		p += Vector2(sin(t * 6.1 + sd) * amp, sin(t * 5.3 + sd * 1.7) * amp)
		ci.draw_line(prev, p, col, w, true)
		prev = p


func _sk_box(ci: CanvasItem, r: Rect2, col: Color, w: float, sd: float) -> void:
	var g := 2.5
	_sk(ci, Vector2(r.position.x + g, r.position.y), Vector2(r.end.x - g, r.position.y), col, w, sd)
	_sk(ci, Vector2(r.end.x, r.position.y + g), Vector2(r.end.x, r.end.y - g), col, w, sd + 3.1)
	_sk(ci, Vector2(r.end.x - g, r.end.y), Vector2(r.position.x + g, r.end.y), col, w, sd + 5.6)
	_sk(ci, Vector2(r.position.x, r.end.y - g), Vector2(r.position.x, r.position.y + g), col, w, sd + 8.0)


func _sk_circle(ci: CanvasItem, c: Vector2, r: float, col: Color, w: float, sd: float, seg := 18) -> void:
	var prev := Vector2.ZERO
	for i in seg + 1:
		var t := TAU * float(i) / float(seg) + sd * 0.05
		var rr := r + sin(t * 3.0 + sd) * 1.2
		var p := c + Vector2(cos(t) * rr, sin(t) * rr)
		if i > 0:
			ci.draw_line(prev, p, col, w, true)
		prev = p


func _hash(n: float) -> float:
	return fposmod(sin(n * 12.9898) * 43758.5453, 1.0)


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


# ------------------------------------------------------------------ 绘制
func _on_stage_draw() -> void:
	var s := _stage
	var gy := GY0()

	# 面板投影
	for i in 10:
		var g := float(i)
		s.draw_rect(Rect2(PX - FRAME - g, PY - FRAME - g + 9, PW + FRAME * 2 + g * 2, PH + FRAME * 2 + g * 2),
			Color(0, 0, 0, 0.050), true)

	# 木头边框带：外圈一整条木框，面板压在里面，读起来像一口箱子
	s.draw_rect(Rect2(PX - FRAME, PY - FRAME, PW + FRAME * 2, PH + FRAME * 2), FRAME_COL, true)
	s.draw_line(Vector2(PX - FRAME, PY + 2), Vector2(PX + PW + FRAME, PY + 2),
		Color(0, 0, 0, 0.30), 3.0)
	s.draw_line(Vector2(PX - FRAME, PY + PH - 2), Vector2(PX + PW + FRAME, PY + PH - 2),
		Color(EDGE_LIT.r, EDGE_LIT.g, EDGE_LIT.b, 0.20), 3.0)
	# 框上的木纹
	for i in 16:
		var t := _hash(i * 29.3)
		var yy := PY - FRAME + 3.0 + t * 6.0
		var x0 := PX - FRAME + 20.0 + _hash(i * 31.1) * (PW - 40.0)
		s.draw_line(Vector2(x0, yy), Vector2(x0 + 80.0 + _hash(i * 37.7) * 160.0, yy),
			Color(0, 0, 0, 0.22), 1.2)

	# 板身
	s.draw_rect(Rect2(PX, PY, PW, PH), PANEL, true)
	s.draw_rect(Rect2(PX, PY, PW, HEAD_H), PANEL_HEAD, true)

	# 板身内圈：上/左压暗，下沿提亮，面板像凹进木框
	for i in 9:
		var f := 1.0 - float(i) / 9.0
		s.draw_line(Vector2(PX, PY + i), Vector2(PX + PW, PY + i), Color(0, 0, 0, 0.32 * f), 1.0)
		s.draw_line(Vector2(PX + i, PY), Vector2(PX + i, PY + PH), Color(0, 0, 0, 0.24 * f), 1.0)
		s.draw_line(Vector2(PX + PW - i, PY), Vector2(PX + PW - i, PY + PH), Color(0, 0, 0, 0.16 * f), 1.0)
	for i in 4:
		var f2 := 1.0 - float(i) / 4.0
		s.draw_line(Vector2(PX, PY + PH - i), Vector2(PX + PW, PY + PH - i),
			Color(SLOT_HI.r, SLOT_HI.g, SLOT_HI.b, 0.14 * f2), 1.0)

	# 木纹
	for i in 30:
		var y := PY + 6.0 + _hash(i * 3.7) * (PH - 12.0)
		var x0 := PX + 10.0 + _hash(i * 7.1) * (PW - 200.0)
		var wlen := 60.0 + _hash(i * 9.3) * 280.0
		var a := 0.085 + _hash(i * 11.7) * 0.055
		s.draw_line(Vector2(x0, y), Vector2(x0 + wlen, y + (_hash(i * 13.9) - 0.5) * 5.0),
			Color(WOOD_GRAIN.r, WOOD_GRAIN.g, WOOD_GRAIN.b, a), 1.5)
	for i in 12:
		var x := PX + 8.0 + _hash(i * 17.3) * (PW - 16.0)
		var y0 := PY + 8.0 + _hash(i * 19.1) * (PH - 90.0)
		s.draw_line(Vector2(x, y0), Vector2(x + (_hash(i * 23.3) - 0.5) * 7.0, y0 + 90.0),
			Color(WOOD_GRAIN.r, WOOD_GRAIN.g, WOOD_GRAIN.b, 0.08), 1.2)

	# 外沿一道厚暗墨线；内沿一道暗线 + 一道亮线，把框和板分开
	_sk_box(s, Rect2(PX - FRAME - 3, PY - FRAME - 3, PW + FRAME * 2 + 6, PH + FRAME * 2 + 6),
		EDGE_DARK, 5.0, 1.4)
	_sk_box(s, Rect2(PX - 1, PY - 1, PW + 2, PH + 2),
		Color(EDGE_DARK.r, EDGE_DARK.g, EDGE_DARK.b, 0.72), 2.4, 3.7)
	_sk_box(s, Rect2(PX + 2, PY + 2, PW - 4, PH - 4),
		Color(EDGE_LIT.r, EDGE_LIT.g, EDGE_LIT.b, 0.62), 1.4, 5.1)
	_sk(s, Vector2(PX + 4, PY + HEAD_H), Vector2(PX + PW - 4, PY + HEAD_H),
		Color(EDGE_DARK.r, EDGE_DARK.g, EDGE_DARK.b, 0.85), 2.0, 6.2)
	_sk(s, Vector2(PX + 6, PY + HEAD_H + 2), Vector2(PX + PW - 6, PY + HEAD_H + 2),
		Color(EDGE_LIT.r, EDGE_LIT.g, EDGE_LIT.b, 0.34), 1.0, 8.4)

	# 四角铆钉（压在木框带上）
	for corner in [Vector2(PX - 6, PY - 6), Vector2(PX + PW + 6, PY - 6),
			Vector2(PX - 6, PY + PH + 6), Vector2(PX + PW + 6, PY + PH + 6)]:
		var c: Vector2 = corner
		s.draw_circle(c, 10.5, Color(0.062, 0.050, 0.038, 1.0))
		_sk_circle(s, c, 8.6, BRASS_DIM, 1.8, c.x * 0.01)
		s.draw_circle(c + Vector2(-2, -2), 3.6, BRASS)
		s.draw_circle(c + Vector2(-2.8, -2.8), 1.6, Color(1.0, 0.94, 0.80, 0.85))

	# 分类签：选中项加一层淡光晕 + 一道 3px 铜线
	var tx := PX + 134.0
	for c in CATS:
		if _filter == String(c["id"]):
			s.draw_rect(Rect2(tx + 10, TAB_Y + 20, TAB_W - 20, 13),
				Color(BRASS.r, BRASS.g, BRASS.b, 0.10), true)
			s.draw_line(Vector2(tx + 12, TAB_Y + 31), Vector2(tx + TAB_W - 12, TAB_Y + 31),
				BRASS, 3.0)
		tx += TAB_STEP

	# 装备栏与网格之间的竖分隔
	_sk(s, Vector2(320, gy - 4), Vector2(320, gy + ROWS * (CELL.y + GAP) - GAP),
		Color(EDGE_LIT.r, EDGE_LIT.g, EDGE_LIT.b, 0.26), 1.6, 2.9)

	# 左栏装备槽
	for i in E_COUNT:
		var p := Vector2(EX, gy + i * (E_SLOT.y + E_GAP))
		_slot_frame(s, p, E_SLOT, 2.0 + i * 1.1, false, 0.050)

	# 物品格
	var ids := _bag_ids()
	if _selected == "" and ids.size() > 0:
		_selected = String(ids[0])
	for i in COLS * ROWS:
		var col := i % COLS
		var row := i / COLS
		var p := Vector2(GX + col * (CELL.x + GAP), gy + row * (CELL.y + GAP))
		_slot_frame(s, p, CELL, 1.0 + i * 0.7,
			i < ids.size() and String(ids[i]) == _selected)
		if i >= ids.size():
			_sk_corner(s, Rect2(p, CELL), Color(TEXT_MUTED.r, TEXT_MUTED.g, TEXT_MUTED.b, 0.26),
				1.0, 1.0 + i * 0.7)

	# 详情栏分界
	_sk(s, Vector2(DX - 24, gy - 4), Vector2(DX - 24, gy + ROWS * (CELL.y + GAP) - GAP),
		Color(EDGE_LIT.r, EDGE_LIT.g, EDGE_LIT.b, 0.40), 1.6, 4.2)
	_sk(s, Vector2(DX, gy + 99), Vector2(DX + DW - 12, gy + 99),
		Color(EDGE_LIT.r, EDGE_LIT.g, EDGE_LIT.b, 0.30), 1.2, 5.5)

	# 来源 / 用处 的菱形记号
	if _selected != "":
		_dot(s, Vector2(DX + 4, gy + 183), BRASS)
		_dot(s, Vector2(DX + 4, gy + 261), BRASS)

	# 负重：条与网格同宽，数字在条下面；过 70% 转橙、90% 转红、95% 起脉冲
	var ratio := _load_ratio()
	var wcol := BRASS
	if ratio > 0.90:
		wcol = SANGUINE
	elif ratio > 0.78:
		wcol = ORANGE
	if ratio >= 0.95:
		wcol = Color(SANGUINE.r, SANGUINE.g, SANGUINE.b, 0.42 + 0.58 * sin(_pulse))

	_lbl(_stage, "负重", 13, TEXT_DIM, Vector2(GX, BELT_Y - 26), Vector2(60, 18))
	var bar := Rect2(GX, BELT_Y, COLS * (CELL.x + GAP) - GAP, 10)
	s.draw_rect(bar, SLOT, true)
	_sk_box(s, Rect2(bar.position - Vector2(2, 2), bar.size + Vector2(4, 4)),
		Color(EDGE_DARK.r, EDGE_DARK.g, EDGE_DARK.b, 0.8), 1.2, 9.1)
	s.draw_rect(Rect2(bar.position, Vector2(bar.size.x * ratio, bar.size.y)),
		Color(wcol.r, wcol.g, wcol.b, 0.92), true)
	s.draw_rect(Rect2(bar.position, Vector2(bar.size.x * ratio, 3)),
		Color(minf(1.0, wcol.r * 1.16), minf(1.0, wcol.g * 1.16), minf(1.0, wcol.b * 1.16), 0.90), true)
	for k in 11:
		var x := bar.position.x + bar.size.x * float(k) / 11.0
		s.draw_line(Vector2(x, bar.position.y - 2), Vector2(x, bar.position.y + bar.size.y + 2),
			Color(EDGE_DARK.r, EDGE_DARK.g, EDGE_DARK.b, 0.55), 1.0)
	var total := int(_inv.call("total")) if _inv != null else 0
	var cap := int(_inv.get("capacity")) if _inv != null else 45
	var num := _lbl(_stage, "%d / %d" % [total, cap], 15, wcol,
		Vector2(GX, BELT_Y + 16), Vector2(COLS * (CELL.x + GAP) - GAP, 22),
		HORIZONTAL_ALIGNMENT_RIGHT)
	num.add_theme_color_override("font_outline_color", Color(0.020, 0.016, 0.012, 0.95))
	num.add_theme_constant_override("outline_size", 2)

	_lbl(_stage, "F7 关闭　·　ESC 退出", 13, TEXT_MUTED,
		Vector2(STAGE_SIZE.x - 276, STAGE_SIZE.y - 38), Vector2(252, 20),
		HORIZONTAL_ALIGNMENT_RIGHT)


## 菱形小记号：给「来源 / 用处」当图形前缀，不靠 emoji。
func _dot(s: CanvasItem, c: Vector2, col: Color) -> void:
	s.draw_colored_polygon(PackedVector2Array([
		c + Vector2(0, -3.5), c + Vector2(3.5, 0),
		c + Vector2(0, 3.5), c + Vector2(-3.5, 0)]), col)


## 一个凹槽：底压暗、上沿暗、下沿亮，再一圈手画的边。
func _slot_frame(s: CanvasItem, p: Vector2, sz: Vector2, sd: float, on: bool, tone := 0.0) -> void:
	s.draw_rect(Rect2(p, sz), SLOT.lightened(tone), true)
	s.draw_rect(Rect2(p + Vector2(0, sz.y * 0.5), Vector2(sz.x, sz.y * 0.5)),
		Color(0, 0, 0, 0.14), true)
	s.draw_line(Vector2(p.x + 1, p.y + 1), Vector2(p.x + sz.x - 1, p.y + 1),
		Color(0, 0, 0, 0.55), 2.0)
	s.draw_line(Vector2(p.x + 1, p.y + 2), Vector2(p.x + sz.x - 1, p.y + 2),
		Color(0, 0, 0, 0.28), 1.4)
	s.draw_line(Vector2(p.x + 2, p.y + sz.y - 1), Vector2(p.x + sz.x - 2, p.y + sz.y - 1),
		Color(SLOT_HI.r, SLOT_HI.g, SLOT_HI.b, 0.62), 1.5)
	if on:
		s.draw_rect(Rect2(p, sz), Color(BRASS.r, BRASS.g, BRASS.b, 0.11), true)
		s.draw_rect(Rect2(p - Vector2(3, 3), sz + Vector2(6, 6)), BRASS, false, 2.4)
		s.draw_rect(Rect2(p + Vector2(2, 2), sz - Vector2(4, 4)),
			Color(BRASS.r, BRASS.g, BRASS.b, 0.34), false, 1.0)
	else:
		_sk_box(s, Rect2(p, sz), Color(EDGE_LIT.r, EDGE_LIT.g, EDGE_LIT.b, 0.42), 1.2, sd)


## 空格只点四角，像还没摆东西的槽。
func _sk_corner(s: CanvasItem, r: Rect2, col: Color, w: float, sd: float) -> void:
	var g := 6.0
	var l := 6.0
	for sx in [0.0, 1.0]:
		for sy in [0.0, 1.0]:
			var c := Vector2(r.position.x + r.size.x * sx, r.position.y + r.size.y * sy)
			var dx := 1.0 if sx == 0.0 else -1.0
			var dy := 1.0 if sy == 0.0 else -1.0
			_sk(s, c + Vector2(dx * g, 0), c + Vector2(dx * (g - l), 0), col, w, sd + sx * 2.0 + sy)
			_sk(s, c + Vector2(0, dy * g), c + Vector2(0, dy * (g - l)), col, w, sd + 3.0 + sx + sy * 2.0)
