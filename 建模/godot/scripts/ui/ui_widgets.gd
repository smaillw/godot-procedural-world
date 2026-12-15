# -*- coding: utf-8 -*-
## 菜单 / HUD 共用的最小控件：物品格、图标、键帽、chip、栏头、键位提示行。
## 只做展示与点击，不持有数据；页面收到 pressed 后自己查 ItemDB / inventory。
##
## 2026-12-16 纸墨版：格底是浅纸、字是墨、选中用黄铜下边线；
## 图标统一走 ItemDB.icon_path()，item_icon.gd 只在资源缺失时兜底。
class_name UIWidgets
extends RefCounted

const SLOT_SIZE := Vector2(60, 84)
const ICON_BOX := 48.0

## 工具 → 数字快捷键。和 tools.gd 的 _unhandled_input 一一对应：
## 2 斧 / 3 矛 / 4 火把 / 5 镐，1 是空手。UI 只负责把这件事说出来，不改键位。
const HOTKEY := {
	"stone_axe": "2", "iron_axe": "2",
	"spear": "3", "iron_spear": "3", "obsidian_spear": "3",
	"torch": "4",
	"stone_pickaxe": "5", "iron_pickaxe": "5", "obsidian_pickaxe": "5",
}

## 统一图标节点：有 PNG 用 PNG，没有才回退程序绘制。
static func icon_node(id: String, sz: Vector2) -> Control:
	var box := Control.new()
	box.size = sz
	box.custom_minimum_size = sz
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var path := ItemDB.icon_path(id)
	if path != "":
		var tr := TextureRect.new()
		tr.size = sz
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.texture = load(path) as Texture2D
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(tr)
	else:
		var d := ItemDB.get_item(id)
		var ii := ItemIcon.new()
		ii.size = sz
		ii.setup(String(d.get("icon", "generic")), d.get("palette", []))
		box.add_child(ii)
	return box

## 把统一图标塞进一个已有的占位 Control（详情面板的大图用它）。
static func set_icon(holder: Control, id: String, sz: Vector2) -> void:
	if holder == null:
		return
	for c in holder.get_children():
		holder.remove_child(c)
		c.queue_free()
	var n := icon_node(id, sz)
	n.position = Vector2.ZERO
	holder.add_child(n)

static func item_slot(id: String, count: int = -1, state: String = "normal",
		selected: bool = false, hotkey: String = "", compact: bool = false) -> Button:
	var d := ItemDB.get_item(id)
	# 紧凑格：去掉格下的物品名，60×60。背包要装 45 格，名字会让一页放不下五行。
	var sz := Vector2(SLOT_SIZE.x, 60.0) if compact else SLOT_SIZE
	var b := Button.new()
	b.custom_minimum_size = sz
	b.size = sz
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.text = ""
	var empty := id == ""
	UITheme.apply_states(b, "slot", selected or state == "equipped", empty)
	b.set_meta(&"item_id", ItemDB.canonical(id))
	if empty:
		b.disabled = true
		return b
	# 图鉴格子只有 48 px 图标、没有名称行，鼠标悬停是唯一的“这是哪件”提示。
	b.tooltip_text = "%s · %s" % [String(d.get("name", ItemDB.canonical(id))),
			ItemDB.category_name(ItemDB.category(id))]

	# 格底铺一层极淡纸纹：整页格子不再是一色塑料块。
	UITheme.add_grain(b, Rect2(Vector2.ZERO, sz), UITheme.GRAIN_ALPHA * 0.6)

	var locked := state == "locked" or state == "unmade"
	var icon := icon_node(id, Vector2(ICON_BOX, ICON_BOX))
	icon.position = Vector2((SLOT_SIZE.x - ICON_BOX) * 0.5, 4)
	# 未获得：图标降到 55% 不透明，靠明度区分，不盖黑纱、不写“未制作”。
	icon.modulate = Color(1, 1, 1, 0.55) if locked else Color.WHITE
	b.add_child(icon)

	var nm := UITheme.make_label(String(d.get("name", ItemDB.canonical(id))),
			UITheme.FS_TINY,
			UITheme.BRASS if state == "equipped" else (UITheme.DIM if locked else UITheme.BODY))
	nm.position = Vector2(2, 54)
	nm.size = Vector2(sz.x - 4, 20)
	nm.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	nm.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	nm.clip_text = true
	nm.visible = not compact
	b.add_child(nm)

	if count >= 0:
		var cnt := UITheme.make_label(str(count), UITheme.FS_TINY, UITheme.BRASS)
		cnt.position = Vector2(sz.x - 26, sz.y - 22)
		cnt.size = Vector2(22, 18)
		cnt.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		cnt.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		b.add_child(cnt)

	# 在手：右上角一枚铜点 + 黄铜底边，让缩略图尺寸下也能一眼扫到。
	if state == "equipped":
		_dot(b, UITheme.BRASS)
		b.set_meta(&"equipped", true)
	elif state == "owned":
		_dot(b, Color(0.42, 0.38, 0.30, 0.75))

	var key := hotkey if hotkey != "" else String(HOTKEY.get(id, ""))
	if key != "" and not locked:
		var k := UITheme.make_label(key, UITheme.FS_TINY, UITheme.INK_MUTED)
		k.position = Vector2(SLOT_SIZE.x - 18, 2)
		k.size = Vector2(16, 18)
		k.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		b.add_child(k)
	return b

## 右上角状态点。一格里最贵的资源是注意力，五个字不如一个点。
static func _dot(b: Button, col: Color) -> void:
	var d := ColorRect.new()
	d.position = Vector2(5, 5)
	d.size = Vector2(4, 4)
	d.color = col
	d.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(d)

static func empty_slot(compact: bool = false) -> Button:
	var b := Button.new()
	var sz := Vector2(SLOT_SIZE.x, 60.0) if compact else SLOT_SIZE
	b.custom_minimum_size = sz
	b.size = sz
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.disabled = true
	UITheme.apply_states(b, "slot", false, true)
	return b

static func make_count_text(owned: int, total: int) -> String:
	return "%d/%d" % [owned, total]

static func make_cost_text(cost: Dictionary) -> String:
	var parts := PackedStringArray()
	for k in cost:
		parts.append("%s %d" % [ItemDB.short(String(k)), int(cost[k])])
	return " + ".join(parts)

# ---------------------------------------------------------------- 键帽 / chip / 栏头
## 键位小片：`[I]`。方括号是它的一部分，和正文区分开，不再写成「按 I 键打开」。
## 尺寸随字数走：单键 34×22，双键 46×22，8 网格对齐。
static func keycap(text: String, font_size: int = UITheme.FS_TINY) -> Panel:
	var label := "[%s]" % text
	var chars := label.length()
	var w := 22.0 + float(maxi(chars - 2, 0)) * 9.0
	w = maxf(34.0, w)
	var p := Panel.new()
	p.custom_minimum_size = Vector2(w, 22)
	p.size = Vector2(w, 22)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_theme_stylebox_override("panel",
			UITheme.flat(UITheme.PAPER_2, Color(UITheme.INK.r, UITheme.INK.g, UITheme.INK.b, 0.28),
				UITheme.RADIUS_SM))
	var l := UITheme.make_label(label, font_size, UITheme.INK_SOFT)
	l.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	p.add_child(l)
	return p

## 一行键位提示：若干 (键, 说明) 对，按 8 网格自动排开。
## 返回容器，调用方自己摆位置；行高固定 22。
static func key_hints(pairs: Array, sep: float = 18.0) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(sep))
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for pair in pairs:
		var cap := keycap(String(pair[0]))
		row.add_child(cap)
		var l := UITheme.make_label(String(pair[1]), UITheme.FS_SMALL, UITheme.MUTED)
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(l)
	return row

## 筛选 chip：浅纸片 + 墨字，当前项黄铜边。用于图鉴分类、背包筛选。
static func chip(text: String, active: bool = false, font_size: int = UITheme.FS_SMALL) -> Button:
	var b := UITheme.make_button(text, font_size)
	b.add_theme_stylebox_override("normal", chip_style(active))
	b.add_theme_stylebox_override("hover", chip_style(active, true))
	b.add_theme_stylebox_override("pressed", chip_style(true))
	b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	return b

static func chip_style(active: bool = false, hover: bool = false) -> StyleBoxFlat:
	var bg := UITheme.PAPER_2 if not active else Color(0.545, 0.396, 0.153, 0.14)
	if hover and not active:
		bg = UITheme.HOVER_BG
	var edge := UITheme.BRASS if active else Color(UITheme.INK.r, UITheme.INK.g, UITheme.INK.b, 0.22)
	var sb := UITheme.flat(bg, edge, UITheme.RADIUS_SM)
	sb.border_width_bottom = UITheme.STROKE_STRONG if active else UITheme.STROKE
	sb.content_margin_left = 12.0
	sb.content_margin_right = 12.0
	sb.content_margin_top = 5.0
	sb.content_margin_bottom = 5.0
	return sb

## 栏头：短黄铜线 + 标题 + 右侧说明 + 一道墨线。全站页面共用，避免每页各画一套。
static func section_head(parent: Node, pos: Vector2, width: float, title: String,
		meta: String = "") -> void:
	UITheme.make_rule(parent, pos, Vector2(24, 2), UITheme.BRASS)
	var t := UITheme.make_label(title, UITheme.FS_H2, UITheme.INK)
	t.position = pos + Vector2(0, 8)
	t.size = Vector2(width, 32)
	parent.add_child(t)
	if meta != "":
		var m := UITheme.make_label(meta, UITheme.FS_SMALL, UITheme.MUTED)
		m.position = pos + Vector2(width - 260, 14)
		m.size = Vector2(260, 22)
		m.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		parent.add_child(m)
	UITheme.make_rule(parent, pos + Vector2(0, 48), Vector2(width, 1), UITheme.RULE_INK)
