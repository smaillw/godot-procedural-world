# -*- coding: utf-8 -*-
## 「背包」界面真机预览 · 低多边形版（F6 开关）。
##
## 这一版是照世界画风重做的：世界的色是亮草绿、土褐、白桦白、雾光；面是平涂的块面，
## 没有纹理也没有渐变。所以这张面板也全部平涂——米色板、深褐标题条、草绿强调，
## 没有木纹、没有铆钉、没有手绘抖线、没有发光，全靠色块与形状。
## 浅底还把物品图标的问题顺手解决了：彩色剪影压米色，比压在暗底上清楚得多。
##
## 数据与交互：读 inventory / tools，能点分类、点格。
extends Control

const STAGE_SIZE := Vector2(1600, 900)

const PX := 210.0
const PY := 170.0
const PW := 1180.0
const PH := 522.0
const HEAD_H := 78.0
const CUT := 12.0

const TAB_Y := PY + 30.0
const TAB_W := 86.0
const TAB_STEP := 92.0

const EX := 246.0
const E_SLOT := Vector2(46, 46)
const E_GAP := 7.0
const E_HAND := 4
const E_CARRY := 2
const E_SPLIT := 15.0

const GX := 346.0
const CELL := Vector2(60, 60)
const GAP := 7.0
const COLS := 9
const ROWS := 5
## 网格分两段：上面 3 行是自由格，下面 2 行是负重格。
## 物品落进负重格不拒收，而是按格计移速惩罚——抄七日杀 V3.3 的做法，
## 把「负重」从一个读数变成格子本身的颜色。

const DX := 990.0
const DW := 370.0

const BELT_Y := 626.0

# 从世界画面里取的色：草绿 / 土褐 / 白桦白 / 雾光
const SHADE := Color(0.034, 0.044, 0.032, 0.42)
const PANEL := Color(0.886, 0.840, 0.722, 1.0)
const HEADER := Color(0.286, 0.208, 0.132, 1.0)
const SLOT := Color(0.808, 0.758, 0.638, 1.0)
const SLOT_EMPTY := Color(0.706, 0.660, 0.552, 1.0)
const SLOT_EQUIP := Color(0.776, 0.722, 0.598, 1.0)
const EDGE := Color(0.372, 0.284, 0.186, 1.0)
const EDGE_DARK := Color(0.232, 0.172, 0.108, 1.0)

const INK := Color(0.128, 0.098, 0.066, 1.0)
const INK_2 := Color(0.312, 0.256, 0.184, 1.0)
const INK_3 := Color(0.462, 0.400, 0.312, 1.0)
const BONE := Color(0.960, 0.940, 0.882, 1.0)
const BONE_2 := Color(0.856, 0.820, 0.728, 1.0)

const GRASS := Color(0.468, 0.650, 0.284, 1.0)
const GRASS_DEEP := Color(0.310, 0.462, 0.182, 1.0)
const CLAY := Color(0.782, 0.556, 0.212, 1.0)
const RUST := Color(0.700, 0.256, 0.180, 1.0)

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
var _shade: ColorRect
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
var _picked := -1
var _open := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false

	for p in ["C:/Windows/Fonts/msyh.ttc", "C:/Windows/Fonts/msyhbd.ttc",
			"C:/Windows/Fonts/simhei.ttf", "C:/Windows/Fonts/simkai.ttf"]:
		var ff := FontFile.new()
		if ff.load_dynamic_font(p) == OK:
			_font = ff
			break

	_inv = get_tree().get_first_node_in_group(&"inventory")
	_tools = get_tree().get_first_node_in_group(&"tools")
	var cs := get_tree().current_scene
	if cs != null:
		_hud = cs.get_node_or_null("HUD")
		_minimap = cs.get_node_or_null("Minimap") as CanvasLayer

	_shade = ColorRect.new()
	_shade.color = SHADE
	_shade.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_shade)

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
	if is_instance_valid(_shade):
		_shade.position = Vector2.ZERO
		_shade.size = vp


## 没有要动的动画，所以不再逐帧重绘：负重现在画在格子上，
## 不靠一根会闪的条子喊你。


# ------------------------------------------------------------------ 输入
func _input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var ke := event as InputEventKey
	if not ke.pressed or ke.echo:
		return
	if ke.physical_keycode == KEY_F6:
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
	var kinds := 0
	if _inv != null:
		for id in ItemDB.ORDER:
			if int(_inv.call("count_of", id)) > 0:
				kinds += 1
	_lbl(_head, "背包", 32, BONE, Vector2(PX + 52, PY + 17), Vector2(140, 44))
	_lbl(_head, "收藏 %d 种" % kinds, 15, BONE_2,
		Vector2(PX + PW - 246, PY + 26), Vector2(210, 24), HORIZONTAL_ALIGNMENT_RIGHT)

	var tx := PX + 134.0
	for c in CATS:
		var id := String(c["id"])
		var b := _tab_button(String(c["name"]), _filter == id)
		b.position = Vector2(tx, TAB_Y)
		b.size = Vector2(TAB_W, 34)
		b.pressed.connect(_on_filter.bind(id))
		_head.add_child(b)
		tx += TAB_STEP


func _build_slots() -> void:
	_clear(_slots)
	var gy := GY0()
	# 左栏两组：上面手感工具，下面容器。中间留 11px 断开，靠间距分组，不靠标题。
	var hands := _hand_tools()
	for i in E_HAND:
		var p := Vector2(EX, gy + i * (E_SLOT.y + E_GAP))
		var id := String(hands[i]) if i < hands.size() else ""
		var box := _equip_slot(id, p)
		if id != "" and HOTKEY.has(id):
			_lbl(box, String(HOTKEY[id]), 11, INK_2, Vector2(4, 1), Vector2(14, 14))
		_slots.add_child(box)

	var carry := _carriers()
	var carry_y := gy + E_HAND * (E_SLOT.y + E_GAP) + E_SPLIT
	for i in E_CARRY:
		var p := Vector2(EX, carry_y + i * (E_SLOT.y + E_GAP))
		var id := String(carry[i]) if i < carry.size() else ""
		_slots.add_child(_equip_slot(id, p))

	var items := _bag_items()
	if _selected == "" and items.size() > 0:
		_selected = String(items[0])
	if _picked < 0 and items.size() > 0:
		_picked = 0
	for i in COLS * ROWS:
		var col := i % COLS
		var row := i / COLS
		var p := Vector2(GX + col * (CELL.x + GAP), gy + row * (CELL.y + GAP))
		var id := String(items[i]) if i < items.size() else ""
		_slots.add_child(_bag_cell(id, p, i, id != "" and i == _picked))

	if items.is_empty():
		var hint := "这一栏还空着"
		for c in CATS:
			if String(c["id"]) == _filter and _filter != "all":
				hint = "还没有%s" % String(c["name"])
		_lbl(_slots, hint, 18, INK_2,
			Vector2(GX, gy + (ROWS * (CELL.y + GAP) - GAP) * 0.5 - 13),
			Vector2(COLS * (CELL.x + GAP) - GAP, 28), HORIZONTAL_ALIGNMENT_CENTER)


func GY0() -> float:
	return PY + HEAD_H + 12.0


func _build_detail() -> void:
	_clear(_detail)
	var gy := GY0()
	if _selected == "":
		_lbl(_detail, "没有选中物品", 17, INK_2, Vector2(DX, gy + 30), Vector2(DW, 26))
		_lbl(_detail, "点一格，看看它从哪来、能做什么。", 13, INK_3,
			Vector2(DX, gy + 62), Vector2(DW, 20))
		return
	var d := ItemDB.get_item(_selected)
	var cat := ItemDB.category(_selected)
	var have := int(_inv.call("count_of", _selected)) if _inv != null else 0

	var holder := Control.new()
	holder.position = Vector2(DX, gy + 2)
	holder.size = Vector2(88, 88)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_detail.add_child(holder)
	UIWidgets.set_icon(holder, _selected, Vector2(88, 88))

	_lbl(_detail, String(d.get("name", "")), 30, INK,
		Vector2(DX + 102, gy + 4), Vector2(DW - 102, 40))
	_lbl(_detail, "%s · 持有 %d" % [ItemDB.category_name(cat), have], 15, INK_2,
		Vector2(DX + 104, gy + 50), Vector2(DW - 104, 22))

	var desc := _lbl(_detail, _wrap(String(d.get("desc", "")), 26), 14, INK_2,
		Vector2(DX, gy + 110), Vector2(DW - 12, 44))
	desc.autowrap_mode = TextServer.AUTOWRAP_OFF

	_lbl(_detail, "来源", 13, GRASS_DEEP, Vector2(DX + 16, gy + 164), Vector2(DW, 18))
	var src := _lbl(_detail, _wrap(String(d.get("source", "—")), 26), 13, INK_2,
		Vector2(DX + 16, gy + 184), Vector2(DW - 28, 38))
	src.autowrap_mode = TextServer.AUTOWRAP_OFF
	_lbl(_detail, "用处", 13, GRASS_DEEP, Vector2(DX + 16, gy + 246), Vector2(DW, 18))
	var use := _lbl(_detail, _wrap(String(d.get("use", "—")), 26), 13, INK_2,
		Vector2(DX + 16, gy + 266), Vector2(DW - 28, 38))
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
	hov.bg_color = Color(1, 0.98, 0.88, 0.10)
	hov.border_color = Color(0, 0, 0, 0)
	b.add_theme_stylebox_override("normal", empty)
	b.add_theme_stylebox_override("hover", hov)
	b.add_theme_stylebox_override("pressed", hov)
	var nm := UITheme.make_label(name, 19, BONE if on else BONE_2)
	nm.position = Vector2(0, 2)
	nm.size = Vector2(TAB_W, 30)
	nm.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	nm.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _font != null:
		nm.add_theme_font_override("font", _font)
	b.add_child(nm)
	return b


func _equip_slot(id: String, p: Vector2) -> Control:
	var box := Control.new()
	box.position = p
	box.size = E_SLOT
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if id == "":
		return box
	var holder := Control.new()
	holder.position = Vector2((E_SLOT.x - 34) * 0.5, (E_SLOT.y - 34) * 0.5 + 2)
	holder.size = Vector2(34, 34)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(holder)
	UIWidgets.set_icon(holder, id, Vector2(34, 34))
	return box


func _bag_cell(id: String, p: Vector2, index: int, on: bool) -> Control:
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
	hov.bg_color = Color(1, 0.98, 0.90, 0.28)
	hov.border_color = Color(GRASS_DEEP.r, GRASS_DEEP.g, GRASS_DEEP.b, 0.75)
	hov.set_border_width_all(2)
	b.add_theme_stylebox_override("normal", empty)
	b.add_theme_stylebox_override("hover", hov)
	b.add_theme_stylebox_override("pressed", hov)
	b.pressed.connect(_on_pick.bind(id, index))
	box.add_child(b)

	var holder := Control.new()
	holder.position = Vector2((CELL.x - 46) * 0.5, 3)
	holder.size = Vector2(46, 46)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(holder)
	UIWidgets.set_icon(holder, id, Vector2(46, 46))
	return box


# ------------------------------------------------------------------ 数据
## 一格一件。这和 inventory 的数据结构是对齐的：它只存「每种多少个」，
## 没有堆叠规则。一格一堆会让「45 格」和「45 件」变成两个数字，
## 负重区就永远分不清在哪儿——所以这里按件铺开，同种相邻。
func _bag_items() -> Array:
	var out: Array = []
	if _inv == null:
		return out
	for id in ItemDB.ORDER:
		var cat := ItemDB.category(id)
		if cat == "tool":
			continue
		if _filter != "all" and cat != _filter:
			continue
		var n := int(_inv.call("count_of", id))
		for _k in n:
			out.append(id)
	return out


## 手持组：当前拿着的 + 其余已造出来的工具。最多 E_HAND 个。
func _hand_tools() -> Array:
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
		if out.size() >= E_HAND:
			break
	return out


## 容器组：只留背包 / 大包。水囊 / 陶罐已经是背包道具，不再算穿戴设备。
func _carriers() -> Array:
	var out: Array = []
	for id in ["backpack", "big_backpack"]:
		if ItemDB.is_owned(id, _inv, _tools):
			out.append(id)
		if out.size() >= E_CARRY:
			break
	return out


func _total() -> int:
	return int(_inv.call("total")) if _inv != null else 0


func _cap() -> int:
	return int(_inv.get("capacity")) if _inv != null else 45


func _load_ratio() -> float:
	return clampf(float(_total()) / maxf(1.0, float(_cap())), 0.0, 1.0)


func _on_filter(id: String) -> void:
	_filter = id
	_selected = ""
	_picked = -1
	refresh()


func _on_pick(id: String, index: int) -> void:
	_selected = ItemDB.canonical(id)
	_picked = index
	refresh()


func _clear(node: Control) -> void:
	for c in node.get_children():
		node.remove_child(c)
		c.queue_free()


# ------------------------------------------------------------------ 块面工具
## 切角矩形（八角），低多边形的基本形。
func _poly8(r: Rect2, c: float) -> PackedVector2Array:
	return PackedVector2Array([
		Vector2(r.position.x + c, r.position.y),
		Vector2(r.end.x - c, r.position.y),
		Vector2(r.end.x, r.position.y + c),
		Vector2(r.end.x, r.end.y - c),
		Vector2(r.end.x - c, r.end.y),
		Vector2(r.position.x + c, r.end.y),
		Vector2(r.position.x, r.end.y - c),
		Vector2(r.position.x, r.position.y + c),
	])


## 只切上面两角，下面留直角——标题条用这个，贴着面板顶。
func _poly_top(r: Rect2, c: float) -> PackedVector2Array:
	return PackedVector2Array([
		Vector2(r.position.x + c, r.position.y),
		Vector2(r.end.x - c, r.position.y),
		Vector2(r.end.x, r.position.y + c),
		Vector2(r.end.x, r.end.y),
		Vector2(r.position.x, r.end.y),
		Vector2(r.position.x, r.position.y + c),
	])


func _closed(p: PackedVector2Array) -> PackedVector2Array:
	var q := p.duplicate()
	if q.size() > 0:
		q.append(q[0])
	return q


## 一块切角面板：填充 + 一圈实边。
func _plate(s: CanvasItem, r: Rect2, c: float, fill: Color, line: Color, w: float) -> void:
	var p := _poly8(r, c)
	s.draw_colored_polygon(p, fill)
	if w > 0.0:
		s.draw_polyline(_closed(p), line, w, true)


## 直角色块（格子用，低多边形世界里本来就是方块）。
func _tile(s: CanvasItem, r: Rect2, fill: Color, line: Color, w: float) -> void:
	s.draw_rect(r, fill, true)
	if w > 0.0:
		s.draw_rect(r, line, false, w)


## 一条很淡的竖带，用来把一组格子圈成"一组"。
func _band(s: CanvasItem, r: Rect2, a: float) -> void:
	s.draw_rect(r, Color(EDGE.r, EDGE.g, EDGE.b, a), true)


## 三角楔：用来在标题条上打一个小小的几何记号。
func _wedge(s: CanvasItem, c: Vector2, w: float, h: float, col: Color, flip := 1.0) -> void:
	s.draw_colored_polygon(PackedVector2Array([
		c + Vector2(-w * 0.5, h * 0.5 * flip),
		c + Vector2(w * 0.5, h * 0.5 * flip),
		c + Vector2(0, -h * 0.5 * flip)]), col)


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

	# 整块板：先一块深褐的"背板"，再压一层米色，边就自己出来了
	# 硬投影：低多边形不爱软影，一块向右下错开的多边形就够
	s.draw_colored_polygon(_poly8(Rect2(PX + 15, PY + 17, PW, PH), CUT),
		Color(0.052, 0.064, 0.046, 0.62))
	_plate(s, Rect2(PX - 8, PY - 8, PW + 16, PH + 16), CUT + 6, EDGE_DARK, Color(0, 0, 0, 0), 0.0)
	_plate(s, Rect2(PX - 3, PY - 3, PW + 6, PH + 6), CUT + 2, EDGE, Color(0, 0, 0, 0), 0.0)
	s.draw_colored_polygon(_poly8(Rect2(PX, PY, PW, PH), CUT), PANEL)

	# 标题条：上两角跟着面板切，下沿走直角
	s.draw_colored_polygon(_poly_top(Rect2(PX, PY, PW, HEAD_H), CUT), HEADER)
	# 左端两块错落的竖块，像叠起来的石片——呼应「叠墟」
	s.draw_rect(Rect2(PX + 22, PY + 26, 8, 26), GRASS, true)
	s.draw_rect(Rect2(PX + 33, PY + 34, 8, 18), CLAY, true)

	# 分类签：选中项底下压一块草绿短条
	var tx := PX + 134.0
	for c in CATS:
		if _filter == String(c["id"]):
			s.draw_rect(Rect2(tx + 10, TAB_Y + 28, TAB_W - 20, 4), GRASS, true)
		tx += TAB_STEP

	# 装备栏：两块竖带，中间断开 11px，靠间距分组，不靠标题压字
	_band(s, Rect2(EX - 10, gy - 10, E_SLOT.x + 20, E_HAND * (E_SLOT.y + E_GAP) + 4), 0.16)
	_band(s, Rect2(EX - 10, gy + E_HAND * (E_SLOT.y + E_GAP) + E_SPLIT - 4, E_SLOT.x + 20,
		E_CARRY * (E_SLOT.y + E_GAP) + 4), 0.13)

	for i in E_HAND:
		var p := Vector2(EX, gy + i * (E_SLOT.y + E_GAP))
		_tile(s, Rect2(p, E_SLOT), SLOT_EQUIP, EDGE, 2.0)
	var carry_y := gy + E_HAND * (E_SLOT.y + E_GAP) + E_SPLIT
	for i in E_CARRY:
		var p := Vector2(EX, carry_y + i * (E_SLOT.y + E_GAP))
		_tile(s, Rect2(p, E_SLOT), Color(0.748, 0.684, 0.540, 1.0), EDGE, 2.0)

	var items := _bag_items()

	for i in COLS * ROWS:
		var col := i % COLS
		var row := i / COLS
		var p := Vector2(GX + col * (CELL.x + GAP), gy + row * (CELL.y + GAP))
		var on := i == _picked
		var fill := SLOT if i < items.size() else SLOT_EMPTY
		var line := EDGE if i < items.size() else Color(EDGE.r, EDGE.g, EDGE.b, 0.45)
		var wid := 2.0 if i < items.size() else 1.5
		if i >= items.size():
			# 空格逐行淡出：往下越淡，视线自然落在有东西的地方
			var f := 1.0
			if row > 1:
				f = maxf(0.50, 0.82 - float(row - 2) * 0.16)
			fill = Color(SLOT_EMPTY.r, SLOT_EMPTY.g, SLOT_EMPTY.b, f)
			line = Color(line.r, line.g, line.b, 0.45 * f)
		if on:
			fill = Color(GRASS.r, GRASS.g, GRASS.b, 0.30)
			line = GRASS_DEEP
			wid = 3.0
		_tile(s, Rect2(p, CELL), fill, line, wid)

	if items.is_empty():
		var cx := GX + (COLS * (CELL.x + GAP) - GAP) * 0.5
		var cy := gy + (ROWS * (CELL.y + GAP) - GAP) * 0.5
		var tag := Rect2(cx - 138, cy - 24, 276, 48)
		s.draw_colored_polygon(_poly8(tag, 8), Color(0.940, 0.912, 0.832, 1.0))

	# 详情：一条竖线分开，名称下一条短横
	s.draw_rect(Rect2(DX - 26, gy - 8, 3, ROWS * (CELL.y + GAP) - GAP + 16), EDGE, true)
	s.draw_rect(Rect2(DX, gy + 100, DW - 12, 2), Color(EDGE.r, EDGE.g, EDGE.b, 0.55), true)

	# 来源 / 用处 各做成一块浅底信息卡，左端一条草绿短条当记号
	if _selected != "":
		for k in 2:
			var r := Rect2(DX, gy + 156 + k * 82, DW - 12, 72)
			s.draw_colored_polygon(_poly8(r, 6), Color(EDGE.r, EDGE.g, EDGE.b, 0.10))
			s.draw_rect(Rect2(r.position.x + 3, r.position.y + 8, 3, r.size.y - 16), GRASS, true)

	# 底部：两个真实事实——装了多少件、占了多少种。不再有负重，不再有惩罚
	var total := _total()
	var cap := _cap()
	var kinds := 0
	if _inv != null:
		var c: Dictionary = _inv.get("counts")
		kinds = c.size()
	_lbl(_stage, "%d / %d 件" % [total, cap], 15, INK_2,
		Vector2(GX, BELT_Y), Vector2(260, 20))
	_lbl(_stage, "%d 种" % kinds, 15, INK_3,
		Vector2(GX, BELT_Y), Vector2(COLS * (CELL.x + GAP) - GAP, 20),
		HORIZONTAL_ALIGNMENT_RIGHT)

	_lbl(_stage, "F6 关闭　·　ESC 退出", 13, BONE_2,
		Vector2(STAGE_SIZE.x - 276, STAGE_SIZE.y - 38), Vector2(252, 20),
		HORIZONTAL_ALIGNMENT_RIGHT)
