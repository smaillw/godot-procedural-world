# -*- coding: utf-8 -*-
## UI 主题：菜单 / 图鉴 / 角色页 / HUD 共用的纸墨 token。
##
## 2026-12-16 全量 UI 统一「浅色纸墨」：
##   1. 表面是纸，不是黑玻璃。纸分三层（PAPER 页 / PAPER_2 卡片 / PAPER_3 凹槽），
##      层级靠纸色深浅 + 一道墨线，不靠黑色实心面板与投影。
##   2. 字是墨。INK → INK_SOFT → INK_MUTED → INK_FAINT 四档明度，
##      正文最小 13 px；字级差 34 / 24 / 20 / 16 / 14 / 13。
##   3. 点睛只有黄铜（BRASS），且只给「当前 / 可执行」；状态四色固定为
##      红 / 琥珀 / 蓝 / 橙，不引入绿色。
##   4. 间距一律 8 网格；描边 1 px，强调 2 px；圆角 2 px（只做纸边，不做胶囊）。
##
## 兼容：旧常量名（PANEL_BG / CARD_BG / GOLD …）保留，值全部换成浅色纸墨，
## 这样未逐个改到的页面也会自动落在同一套语言里，不会留下黑块。
class_name UITheme
extends RefCounted

# ---------------------------------------------------------------- 纸与墨
const PAPER := Color(0.929, 0.898, 0.824, 1.0)          # 主纸面 #EDE5D2
const PAPER_2 := Color(0.965, 0.941, 0.882, 1.0)        # 卡片 / 面板 #F6F0E1
const PAPER_3 := Color(0.878, 0.835, 0.741, 1.0)        # 凹槽 / 输入框 #E0D5BD
const PAPER_DEEP := Color(0.800, 0.753, 0.651, 1.0)     # 压暗纸（禁用 / 空槽）
const PAPER_EDGE := Color(0.545, 0.478, 0.365, 0.52)    # 纸边 #8B7A5D
const INK := Color(0.145, 0.118, 0.082, 1.0)            # 主墨 #251E15
const INK_SOFT := Color(0.290, 0.247, 0.184, 1.0)       # 次墨
const INK_MUTED := Color(0.435, 0.384, 0.294, 1.0)      # 说明墨
const INK_FAINT := Color(0.565, 0.510, 0.412, 1.0)      # 最弱提示
const BRASS := Color(0.545, 0.396, 0.153, 1.0)          # 黄铜（浅底上用深铜）
const BRASS_LIGHT := Color(0.706, 0.529, 0.220, 1.0)
const RULE_INK := Color(0.145, 0.118, 0.082, 0.16)

# ---------------------------------------------------------------- 圆角 / 描边 / 间距
const RADIUS := 2
const RADIUS_SM := 2
const STROKE := 1
const STROKE_STRONG := 2
const SP_XS := 8
const SP_S := 16
const SP_M := 24
const SP_L := 32
const SP_XL := 48

# ---------------------------------------------------------------- 兼容别名（旧页面直接引用）
const BACKDROP := Color(0.076, 0.066, 0.050, 0.62)
const PANEL_BG := PAPER
const PANEL_EDGE := Color(0.145, 0.118, 0.082, 0.24)
const CARD_BG := PAPER_2
const CARD_EDGE := Color(0.145, 0.118, 0.082, 0.16)
const RAIL_BG := PAPER
const RAIL_ACTIVE := Color(0.545, 0.396, 0.153, 0.14)
const SLOT_BG := PAPER_2
const SLOT_EMPTY := PAPER_DEEP
const SLOT_EDGE := Color(0.145, 0.118, 0.082, 0.20)
const SLOT_SELECTED := BRASS
const GOLD := BRASS
const GOLD_DIM := Color(0.612, 0.467, 0.216, 1.0)
## 浅纸上的字：TEXT 主墨、BODY 次墨、MUTED 说明、NOTE 机制句、FAINT 键位提示、DIM 最弱。
const TEXT := INK
const BODY := INK_SOFT
const MUTED := INK_MUTED
const NOTE := Color(0.376, 0.329, 0.251, 1.0)
const FAINT := INK_FAINT
const DIM := Color(0.522, 0.470, 0.376, 1.0)
const OUTLINE := Color(0.965, 0.941, 0.882, 0.85)
const BRASS_WASH := Color(0.545, 0.396, 0.153, 0.12)
const SLOT_BG_WARM := PAPER_2
const HAIRLINE := RULE_INK

## 状态四色：红 / 琥珀 / 蓝 / 橙。绿色不进这套 UI。
const HP := Color(0.678, 0.157, 0.137, 1.0)
const HUNGER := Color(0.663, 0.420, 0.059, 1.0)
const THIRST := Color(0.122, 0.361, 0.600, 1.0)
const WARMTH := Color(0.749, 0.310, 0.098, 1.0)
const TRACK := Color(0.145, 0.118, 0.082, 0.16)
const TRACK_EDGE := Color(0.145, 0.118, 0.082, 0.22)
## 低值警示：血≤25、饿/渴≤12 时数值与条换成这一档深红（不加新色相）。
const ALERT := Color(0.612, 0.114, 0.098, 1.0)

## 四档护甲色：草编暖黄 / 兽皮褐 / 铁鳞蓝灰 / 黑曜石紫墨。
## 只用于「档位细环、角标、套装进度 pip、候选对比条」，不做大面积底色。
const ARMOR_STRAW := Color(0.706, 0.529, 0.220, 1.0)
const ARMOR_HIDE := Color(0.549, 0.353, 0.235, 1.0)
const ARMOR_IRON := Color(0.369, 0.416, 0.467, 1.0)
const ARMOR_OBSIDIAN := Color(0.290, 0.259, 0.345, 1.0)

## 纸纹与压边：浅纸上用极淡的墨噪点，纯平色块才不像塑料。
const GRAIN_ALPHA := 0.035
const EDGE_SHADE := Color(0.145, 0.118, 0.082, 0.10)

# ---------------------------------------------------------------- 四态
const HOVER_BG := Color(0.145, 0.118, 0.082, 0.06)
const HOVER_EDGE := Color(0.545, 0.396, 0.153, 0.55)
const PRESS_BG := Color(0.545, 0.396, 0.153, 0.18)
const PRESS_EDGE := Color(0.545, 0.396, 0.153, 0.85)
const DISABLED_BG := Color(0.145, 0.118, 0.082, 0.05)
const DISABLED_EDGE := Color(0.145, 0.118, 0.082, 0.10)
const DISABLED_TEXT := Color(0.145, 0.118, 0.082, 0.35)

# ---------------------------------------------------------------- 语义色
const OWNED := INK_SOFT
const UNMADE := Color(0.145, 0.118, 0.082, 0.38)

# ---------------------------------------------------------------- 字号
## 正文最小 13；14 用于辅助句，16 正文，20 强调，24 栏头，34/36 标题与读数。
const FS_TINY := 13
const FS_SMALL := 14
const FS_BODY := 16
const FS_EMPH := 20
const FS_TITLE := 34
const FS_H2 := 24
const FS_DISPLAY := 36

const FONT_SLOT := 13

## 字距：Godot 的 Label 没有 letter-spacing，小标签靠插细空格拉开。
static func tracked(text: String) -> String:
	var out := PackedStringArray()
	for i in text.length():
		out.append(text.substr(i, 1))
	return " ".join(out)

static func _rounded(sb: StyleBoxFlat, radius: int = RADIUS) -> StyleBoxFlat:
	sb.set_corner_radius_all(radius)
	return sb

static func flat(bg: Color, edge: Color = CARD_EDGE, radius: int = RADIUS,
		border: int = STROKE) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = edge
	sb.border_width_left = border
	sb.border_width_top = border
	sb.border_width_right = border
	sb.border_width_bottom = border
	sb.content_margin_left = 10.0
	sb.content_margin_right = 10.0
	sb.content_margin_top = 4.0
	sb.content_margin_bottom = 4.0
	return _rounded(sb, radius)

## 只留一条边的样式。层级用线，不用框。
static func edged(bg: Color, edge: Color, side: String = "left",
		width: int = STROKE_STRONG) -> StyleBoxFlat:
	var sb := flat(bg, Color(0, 0, 0, 0), 0, 0)
	sb.border_color = edge
	match side:
		"left":
			sb.border_width_left = width
		"bottom":
			sb.border_width_bottom = width
		"top":
			sb.border_width_top = width
	return sb

static func panel_style() -> StyleBoxFlat:
	var sb := flat(PANEL_BG, PANEL_EDGE)
	sb.shadow_color = Color(0.145, 0.118, 0.082, 0.16)
	sb.shadow_size = 10
	sb.shadow_offset = Vector2(0, 3)
	return sb

static func card_style(active: bool = false) -> StyleBoxFlat:
	if active:
		return edged(CARD_BG, BRASS, "left", STROKE_STRONG)
	return flat(CARD_BG, CARD_EDGE)

static func slot_style(selected: bool = false, empty: bool = false) -> StyleBoxFlat:
	var bg := SLOT_EMPTY if empty else SLOT_BG
	var sb := flat(bg, SLOT_SELECTED if selected else SLOT_EDGE)
	sb.content_margin_left = 0.0
	sb.content_margin_right = 0.0
	sb.content_margin_top = 0.0
	sb.content_margin_bottom = 0.0
	return sb

## 页签：纯文字，当前项下方一条黄铜短线。没有背景块。
static func nav_style(active: bool = false) -> StyleBoxFlat:
	var sb := flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 0)
	sb.content_margin_left = 14.0
	sb.content_margin_right = 14.0
	sb.content_margin_top = 8.0
	sb.content_margin_bottom = 10.0
	if active:
		sb.border_color = BRASS
		sb.border_width_bottom = 2
	return sb

static func button_style(active: bool = false) -> StyleBoxFlat:
	var sb := flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 0)
	if active:
		sb.bg_color = RAIL_ACTIVE
		sb.border_color = BRASS
		sb.border_width_left = 2
	return sb

static func search_style() -> StyleBoxFlat:
	var sb := flat(PAPER_3, Color(0.145, 0.118, 0.082, 0.22))
	sb.content_margin_left = 12.0
	sb.content_margin_right = 12.0
	sb.content_margin_top = 7.0
	sb.content_margin_bottom = 7.0
	return sb

static func track_style() -> StyleBoxFlat:
	var sb := flat(TRACK, TRACK_EDGE, 1, 0)
	sb.content_margin_left = 0.0
	sb.content_margin_right = 0.0
	sb.content_margin_top = 0.0
	sb.content_margin_bottom = 0.0
	return sb

## 整页纸面：菜单壳与全屏页共用的底。轻微压边，不投影、不是黑色。
static func sheet_style() -> StyleBoxFlat:
	var sb := flat(PAPER, Color(0, 0, 0, 0), 0, 0)
	sb.shadow_size = 0
	return sb

static func make_label(text: String, font_size: int, color: Color,
		outlined: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", maxi(font_size, FS_TINY))
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", OUTLINE)
	l.add_theme_constant_override("outline_size", 2 if outlined else 0)
	return l

static func place_label(parent: Node, text: String, pos: Vector2, size: Vector2,
		font_size: int, color: Color, outlined: bool = false,
		align: int = HORIZONTAL_ALIGNMENT_LEFT,
		valign: int = VERTICAL_ALIGNMENT_TOP) -> Label:
	var l := make_label(text, font_size, color, outlined)
	l.position = pos
	l.size = size
	l.horizontal_alignment = align
	l.vertical_alignment = valign
	l.clip_text = true
	parent.add_child(l)
	return l

static func make_button(text: String, font_size: int = FS_SMALL) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.add_theme_font_size_override("font_size", maxi(font_size, FS_TINY))
	b.add_theme_color_override("font_color", BODY)
	b.add_theme_color_override("font_hover_color", INK)
	b.add_theme_color_override("font_pressed_color", BRASS)
	b.add_theme_color_override("font_outline_color", OUTLINE)
	b.add_theme_constant_override("outline_size", 0)
	b.add_theme_stylebox_override("normal", nav_style(false))
	b.add_theme_stylebox_override("hover", flat(HOVER_BG, Color(0, 0, 0, 0), 0, 0))
	b.add_theme_stylebox_override("pressed", flat(PRESS_BG, Color(0, 0, 0, 0), 0, 0))
	return b

static func make_rail_button(text: String, active: bool = false) -> Button:
	var b := make_button(text, FS_SMALL)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.add_theme_stylebox_override("normal", button_style(active))
	b.add_theme_stylebox_override("hover", flat(HOVER_BG, Color(0, 0, 0, 0), 0, 0))
	b.add_theme_stylebox_override("pressed", flat(PRESS_BG, Color(0, 0, 0, 0), 0, 0))
	return b

static func make_panel(parent: Node, pos: Vector2, size: Vector2,
		bg: Color = CARD_BG, edge: Color = CARD_EDGE, radius: int = RADIUS) -> Panel:
	var p := Panel.new()
	p.position = pos
	p.size = size
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.add_theme_stylebox_override("panel", flat(bg, edge, radius))
	parent.add_child(p)
	# 统一材质：每块面板先铺纸纹、再压一圈内边，纯色块才有「纸」的厚度。
	add_grain(p, Rect2(Vector2.ZERO, size), GRAIN_ALPHA)
	inner_shade(p, size)
	return p

static func make_rule(parent: Node, pos: Vector2, size: Vector2,
		color: Color = RULE_INK) -> ColorRect:
	var r := ColorRect.new()
	r.position = pos
	r.size = size
	r.color = color
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(r)
	return r

static func fill_rect(parent: Node, rect: Rect2, color: Color) -> ColorRect:
	var r := ColorRect.new()
	r.position = rect.position
	r.size = rect.size
	r.color = color
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(r)
	return r

## 纸纹：程序噪点平铺，极低不透明度、正片叠底式的墨点。
static var _grain_tex: NoiseTexture2D = null

static func grain_texture() -> NoiseTexture2D:
	if _grain_tex != null:
		return _grain_tex
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = 0.62
	n.fractal_octaves = 2
	var tex := NoiseTexture2D.new()
	tex.width = 192
	tex.height = 192
	tex.seamless = true
	tex.noise = n
	_grain_tex = tex
	return tex

static func add_grain(parent: Node, rect: Rect2, alpha: float = GRAIN_ALPHA) -> TextureRect:
	var tr := TextureRect.new()
	tr.position = rect.position
	tr.size = rect.size
	tr.texture = grain_texture()
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_TILE
	tr.modulate = Color(0.25, 0.20, 0.14, alpha)
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(tr)
	return tr

## 内压边：四周各一条极淡墨线，让纸面有厚度而不是贴上去的一块色。
static func inner_shade(parent: Node, size: Vector2, inset: float = 1.0) -> void:
	var c := EDGE_SHADE
	make_rule(parent, Vector2(inset, inset), Vector2(size.x - inset * 2, 1), c)
	make_rule(parent, Vector2(inset, size.y - inset - 1), Vector2(size.x - inset * 2, 1), c)
	make_rule(parent, Vector2(inset, inset), Vector2(1, size.y - inset * 2), c)
	make_rule(parent, Vector2(size.x - inset - 1, inset), Vector2(1, size.y - inset * 2), c)

# ---------------------------------------------------------------- 四态装配
## kind: "card"（索引行/大格）| "slot"（物品格）| "rail"（分类）| "nav"（页签）
static func apply_states(b: Button, kind: String = "card",
		selected: bool = false, empty: bool = false) -> void:
	var normal: StyleBoxFlat
	var hover: StyleBoxFlat
	var press: StyleBoxFlat
	var dis := flat(DISABLED_BG, DISABLED_EDGE)
	if kind == "slot" and empty:
		dis = flat(SLOT_EMPTY, SLOT_EDGE)
		for sb in [dis]:
			(sb as StyleBoxFlat).content_margin_left = 0.0
			(sb as StyleBoxFlat).content_margin_right = 0.0
			(sb as StyleBoxFlat).content_margin_top = 0.0
			(sb as StyleBoxFlat).content_margin_bottom = 0.0
	match kind:
		"slot":
			var base := SLOT_EMPTY if empty else SLOT_BG
			if selected:
				normal = edged(base.lightened(0.03), BRASS, "bottom", STROKE_STRONG)
			else:
				# 格子不描满框：一格一个方框，整页就变成后台表格。
				normal = flat(base, SLOT_EDGE)
			hover = edged(base.lightened(0.06), HOVER_EDGE, "bottom", STROKE_STRONG)
			press = edged(PRESS_BG, PRESS_EDGE, "bottom", STROKE_STRONG)
			for sb in [normal, hover, press, dis]:
				(sb as StyleBoxFlat).content_margin_left = 0.0
				(sb as StyleBoxFlat).content_margin_right = 0.0
				(sb as StyleBoxFlat).content_margin_top = 0.0
				(sb as StyleBoxFlat).content_margin_bottom = 0.0
		"rail":
			normal = button_style(selected)
			hover = edged(RAIL_ACTIVE if selected else HOVER_BG,
					BRASS if selected else HOVER_EDGE, "left", STROKE_STRONG)
			press = edged(PRESS_BG, BRASS, "left", STROKE_STRONG)
		"nav":
			normal = nav_style(selected)
			hover = nav_style(selected)
			(hover as StyleBoxFlat).bg_color = HOVER_BG
			press = nav_style(true)
		_:
			# 索引行：常态无框无底，只有选中/悬停时才出现左边线与浅底。
			normal = edged(CARD_BG if selected else Color(0, 0, 0, 0),
					BRASS if selected else Color(0, 0, 0, 0), "left", STROKE_STRONG)
			hover = edged(HOVER_BG, HOVER_EDGE, "left", STROKE_STRONG)
			press = edged(PRESS_BG, PRESS_EDGE, "left", STROKE_STRONG)
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", press)
	b.add_theme_stylebox_override("disabled", dis)
	b.add_theme_color_override("font_disabled_color", DISABLED_TEXT)
	b.focus_mode = Control.FOCUS_NONE

## 滚动条：浅纸上用一道 3 px 墨铜条，不再出现系统灰条。
static func style_scroll(sc: ScrollContainer) -> void:
	var empty := flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 0)
	sc.add_theme_stylebox_override("scroll", empty)
	sc.add_theme_stylebox_override("scroll_focus", empty)
	for pair in [["grabber", 0.22], ["grabber_highlight", 0.45], ["grabber_pressed", 0.70]]:
		var sb := flat(Color(BRASS.r, BRASS.g, BRASS.b, float(pair[1])), Color(0, 0, 0, 0), 0, 0)
		sb.content_margin_left = 1.5
		sb.content_margin_right = 1.5
		sb.content_margin_top = 1.5
		sb.content_margin_bottom = 1.5
		sc.add_theme_stylebox_override(String(pair[0]), sb)

## 空态：一行说明 + 一行怎么办。不留纯黑，也不写成客服话术。
static func empty_hint(parent: Node, rect: Rect2, title: String, tip: String) -> Control:
	var box := Control.new()
	box.position = rect.position
	box.size = rect.size
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(box)
	var t := make_label(title, FS_BODY, MUTED)
	t.position = Vector2(0, rect.size.y * 0.5 - 26)
	t.size = Vector2(rect.size.x, 22)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(t)
	var s := make_label(tip, FS_SMALL, DIM)
	s.position = Vector2(0, rect.size.y * 0.5)
	s.size = Vector2(rect.size.x, 22)
	s.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(s)
	return box

## 全局 Theme：只用来改 Godot 自带 tooltip 的纸墨样式。
## 挂在菜单壳 / HUD / 首页的根节点上，子控件（含按钮 tooltip）自动继承。
static func make_theme() -> Theme:
	var t := Theme.new()
	var sb := flat(PAPER_2, BRASS, RADIUS_SM)
	sb.content_margin_left = 10.0
	sb.content_margin_right = 10.0
	sb.content_margin_top = 6.0
	sb.content_margin_bottom = 6.0
	t.set_stylebox("panel", "TooltipPanel", sb)
	t.set_color("font_color", "TooltipLabel", INK_SOFT)
	t.set_font_size("font_size", "TooltipLabel", FS_TINY)
	return t
