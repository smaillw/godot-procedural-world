# -*- coding: utf-8 -*-
## UI 主题：菜单壳 / 四页共用的颜色、字号与 StyleBox 工厂。
##
## 2026-11-24 二次改版「田野手记」：
## 上一版是暗冷灰 + 圆角框 + 每样东西一张卡片，那是通用后台仪表盘的脸，
## 放进一个石器时代生存游戏里既不出戏也不高级。这一版换三条规矩：
##
##   1. 暖炭黑纸面 + 骨白字 + 黄铜点睛。冷蓝灰全部清掉——蓝灰是屏幕的颜色，
##      炭黑与骨白是纸和墨的颜色，手册应当像一件世界里的东西。
##   2. 零圆角、零四边包框。层级靠留白、字级差和一条细线建立，不靠框。
##      圆角矩形是最廉价的"设计感"，去掉之后反而挺得住。
##   3. 黄铜只给「当前」和「可执行」。满屏金等于没有金。
##
## 仍然不依赖 hud.gd 的私有常量：菜单是独立 CanvasLayer，先把视觉语言固定下来。
class_name UITheme
extends RefCounted

# ---------------------------------------------------------------- 颜色
const BACKDROP := Color(0.020, 0.018, 0.014, 0.74)
const PANEL_BG := Color(0.078, 0.070, 0.058, 0.990)
const PANEL_EDGE := Color(0.784, 0.643, 0.294, 0.20)
const CARD_BG := Color(0.102, 0.090, 0.074, 0.990)
const CARD_EDGE := Color(1, 1, 1, 0.055)
const RAIL_BG := Color(0.055, 0.049, 0.041, 0.990)
const RAIL_ACTIVE := Color(0.150, 0.122, 0.066, 0.95)
const SLOT_BG := Color(0.148, 0.132, 0.109, 0.990)
const SLOT_EMPTY := Color(0.099, 0.089, 0.074, 1.0)
const SLOT_EDGE := Color(1, 1, 1, 0.06)
const SLOT_SELECTED := Color(0.784, 0.643, 0.294, 0.90)
const GOLD := Color(0.784, 0.643, 0.294, 1.0)
const GOLD_DIM := Color(0.580, 0.478, 0.250, 0.88)
const TEXT := Color(0.929, 0.906, 0.855, 0.99)
const BODY := Color(0.780, 0.755, 0.700, 0.96)
const MUTED := Color(0.550, 0.525, 0.475, 0.90)
## 2026-11-30：辅助说明色。DIM 0.36 在深纸上基本读不出来，
## 重要机制句（护甲穿透、容量上限）统一提到 NOTE 0.64；更弱的提示才用 FAINT。
const NOTE := Color(0.640, 0.616, 0.556, 0.94)
const FAINT := Color(0.470, 0.452, 0.405, 0.92)
const DIM := Color(0.360, 0.340, 0.300, 0.90)
const OUTLINE := Color(0, 0, 0, 0.60)
## 导航选中态的黄铜底：只在「当前页 / 当前筛选」上用。
const BRASS_WASH := Color(0.150, 0.120, 0.062, 0.92)
## 背包格底：比 SLOT_BG 暖、亮一档，深色图标才浮得起来。
const SLOT_BG_WARM := Color(0.176, 0.156, 0.126, 0.990)
const HAIRLINE := Color(1, 1, 1, 0.10)
const HP := Color(0.86, 0.27, 0.26, 1.0)
const HUNGER := Color(0.90, 0.66, 0.22, 1.0)
const THIRST := Color(0.30, 0.63, 0.88, 1.0)
const WARMTH := Color(0.93, 0.47, 0.30, 1.0)
const TRACK := Color(0, 0, 0, 0.38)
const TRACK_EDGE := Color(1, 1, 1, 0.08)

## 纸纹与压边：纯平色块是塑料感的来源，叠一层极淡颗粒就变成"材质"。
const GRAIN_ALPHA := 0.045
const EDGE_SHADE := Color(0, 0, 0, 0.28)

# ---------------------------------------------------------------- 四态
## 悬停只提底、不改形状；按下用一道黄铜左边线表示"按实了"；
## 禁用压到纸色以下；空态比禁用再暗一档，但不留纯黑。
const HOVER_BG := Color(0.140, 0.124, 0.100, 0.990)
const HOVER_EDGE := Color(0.784, 0.643, 0.294, 0.34)
const PRESS_BG := Color(0.176, 0.142, 0.078, 0.990)
const PRESS_EDGE := Color(0.784, 0.643, 0.294, 0.80)
const DISABLED_BG := Color(0.062, 0.056, 0.047, 0.92)
const DISABLED_EDGE := Color(1, 1, 1, 0.03)
const DISABLED_TEXT := Color(0.400, 0.380, 0.340, 0.80)

# ---------------------------------------------------------------- 间距刻度
const SP_XS := 4
const SP_S := 8
const SP_M := 12
const SP_L := 16
const SP_XL := 24

# ---------------------------------------------------------------- 语义色
## 已拥有不再用青绿——那是状态灯的颜色。手册里"有"就是正常墨色，
## "在手"才配黄铜，"没做"压淡。三态靠明度分，不靠色相分。
const OWNED := Color(0.780, 0.755, 0.700, 0.92)
const UNMADE := Color(0.400, 0.380, 0.340, 0.85)

# ---------------------------------------------------------------- 字号
## 字级差拉到 3 倍以上（13 → 36），版面才有呼吸。原来 11/12/15 挤在一起，
## 所有文字一样重要 = 所有文字都不重要；11/12 在 0.8 缩放下又只剩 8.8/9.6 px。
## 2026-12-15 整体上移：11→13、12→14、15→16、19→20、22→24、32→36。
const FS_TINY := 13
const FS_SMALL := 14
const FS_BODY := 16
const FS_EMPH := 20
const FS_TITLE := 36
const FS_H2 := 24
const FS_DISPLAY := 34

const FONT_SLOT := 13

## 字距：Godot 的 Label 没有 letter-spacing，小标签靠插细空格拉开。
## 只用于分类 / 页签这类 2~4 字的短标签，正文不用。
static func tracked(text: String) -> String:
	var out := PackedStringArray()
	for i in text.length():
		out.append(text.substr(i, 1))
	return " ".join(out)

static func flat(bg: Color, edge: Color = Color(1, 1, 1, 0.055),
		_radius: int = 0, border: int = 1) -> StyleBoxFlat:
	# radius 参数保留只为兼容旧调用点，一律按 0 处理：这一版没有圆角。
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
	return sb

## 只留一条边的样式。层级用线，不用框。
static func edged(bg: Color, edge: Color, side: String = "left",
		width: int = 2) -> StyleBoxFlat:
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
	var sb := flat(PANEL_BG, PANEL_EDGE, 0, 1)
	sb.shadow_color = Color(0, 0, 0, 0.55)
	sb.shadow_size = 26
	sb.shadow_offset = Vector2(0, 10)
	return sb

static func card_style(active: bool = false) -> StyleBoxFlat:
	if active:
		return edged(CARD_BG, GOLD, "left", 2)
	return flat(CARD_BG, CARD_EDGE, 0, 1)

static func slot_style(selected: bool = false, empty: bool = false) -> StyleBoxFlat:
	var bg := SLOT_EMPTY if empty else SLOT_BG
	var sb := flat(bg, SLOT_SELECTED if selected else SLOT_EDGE, 0, 1)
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
		sb.border_color = GOLD
		sb.border_width_bottom = 2
	return sb

static func button_style(active: bool = false) -> StyleBoxFlat:
	var sb := flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 0)
	if active:
		sb.bg_color = RAIL_ACTIVE
		sb.border_color = GOLD
		sb.border_width_left = 2
	return sb

static func search_style() -> StyleBoxFlat:
	var sb := flat(Color(0.045, 0.040, 0.033, 0.98), Color(1, 1, 1, 0.10), 0, 1)
	sb.content_margin_left = 12.0
	sb.content_margin_right = 12.0
	sb.content_margin_top = 7.0
	sb.content_margin_bottom = 7.0
	return sb

static func track_style() -> StyleBoxFlat:
	var sb := flat(TRACK, TRACK_EDGE, 0, 1)
	sb.content_margin_left = 0.0
	sb.content_margin_right = 0.0
	sb.content_margin_top = 0.0
	sb.content_margin_bottom = 0.0
	return sb

static func make_label(text: String, font_size: int, color: Color,
		outlined: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", font_size)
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
	b.add_theme_font_size_override("font_size", font_size)
	b.add_theme_color_override("font_color", BODY)
	b.add_theme_color_override("font_hover_color", TEXT)
	b.add_theme_color_override("font_pressed_color", GOLD)
	b.add_theme_color_override("font_outline_color", OUTLINE)
	b.add_theme_constant_override("outline_size", 0)
	b.add_theme_stylebox_override("normal", nav_style(false))
	b.add_theme_stylebox_override("hover", flat(Color(1, 1, 1, 0.05), Color(0, 0, 0, 0), 0, 0))
	b.add_theme_stylebox_override("pressed", flat(Color(1, 1, 1, 0.09), Color(0, 0, 0, 0), 0, 0))
	return b

static func make_rail_button(text: String, active: bool = false) -> Button:
	var b := make_button(text, FS_SMALL)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.add_theme_stylebox_override("normal", button_style(active))
	b.add_theme_stylebox_override("hover", flat(Color(1, 1, 1, 0.05), Color(0, 0, 0, 0), 0, 0))
	b.add_theme_stylebox_override("pressed", flat(Color(1, 1, 1, 0.08), Color(0, 0, 0, 0), 0, 0))
	return b

static func make_panel(parent: Node, pos: Vector2, size: Vector2,
		bg: Color = CARD_BG, edge: Color = CARD_EDGE, _radius: int = 0) -> Panel:
	var p := Panel.new()
	p.position = pos
	p.size = size
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.add_theme_stylebox_override("panel", flat(bg, edge, 0, 1))
	parent.add_child(p)
	# 统一材质：每块面板都先铺一层纸纹、再压一圈内边，纯色块才有“厚度”。
	# 放在最前 = 最底层（后续内容都盖在它上面），不会糊到字。
	add_grain(p, Rect2(Vector2.ZERO, size), GRAIN_ALPHA)
	inner_shade(p, size)
	return p

static func make_rule(parent: Node, pos: Vector2, size: Vector2,
		color: Color = Color(1, 1, 1, 0.07)) -> ColorRect:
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

## 纸纹：一张程序噪点平铺，加色混合、极低不透明度。
## 不用外部贴图（契约 §0：不引入外部资源），也不参与命中测试。
## 纹理缓存一份：面板十几块，每次都新建 NoiseTexture2D 会拖慢首次打开菜单。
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
	tr.modulate = Color(1, 0.97, 0.90, alpha)
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var m := CanvasItemMaterial.new()
	m.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	tr.material = m
	parent.add_child(tr)
	return tr

## 内压边：四周各一条极淡暗线，让纸面有厚度而不是贴上去的一块色。
static func inner_shade(parent: Node, size: Vector2, inset: float = 1.0) -> void:
	var c := EDGE_SHADE
	make_rule(parent, Vector2(inset, inset), Vector2(size.x - inset * 2, 1), c)
	make_rule(parent, Vector2(inset, size.y - inset - 1), Vector2(size.x - inset * 2, 1), c)
	make_rule(parent, Vector2(inset, inset), Vector2(1, size.y - inset * 2), c)
	make_rule(parent, Vector2(size.x - inset - 1, inset), Vector2(1, size.y - inset * 2), c)

# ---------------------------------------------------------------- 四态装配
## kind: "card"（索引行/大格）| "slot"（物品格）| "rail"（左栏分类）| "nav"（页签）
## 选中一律用黄铜左边线（rail/card）或下边线（nav），不再换整块底色。
static func apply_states(b: Button, kind: String = "card",
		selected: bool = false, empty: bool = false) -> void:
	var normal: StyleBoxFlat
	var hover: StyleBoxFlat
	var press: StyleBoxFlat
	var dis := flat(DISABLED_BG, DISABLED_EDGE, 0, 1)
	# 空格子是 disabled 的，走的是 disabled 样式而不是 normal。
	# 不在这里覆盖，SLOT_EMPTY 调多淡都没用——空格子会一直是块死黑。
	if kind == "slot" and empty:
		dis = flat(SLOT_EMPTY, Color(1, 1, 1, 0.055), 0, 1)
		dis.content_margin_left = 0.0
		dis.content_margin_right = 0.0
		dis.content_margin_top = 0.0
		dis.content_margin_bottom = 0.0
	match kind:
		"slot":
			var base := SLOT_EMPTY if empty else SLOT_BG
			if selected:
				normal = edged(base.lightened(0.05), GOLD, "bottom", 2)
			else:
				# 格子不描边：一格一个方框，整页就变成后台表格。
				# 底色本身已经划出格位，边界交给留白。
				normal = flat(base, Color(0, 0, 0, 0), 0, 0)
			hover = edged(base.lightened(0.10), HOVER_EDGE, "bottom", 2)
			press = edged(PRESS_BG, PRESS_EDGE, "bottom", 2)
			for sb in [normal, hover, press, dis]:
				(sb as StyleBoxFlat).content_margin_left = 0.0
				(sb as StyleBoxFlat).content_margin_right = 0.0
				(sb as StyleBoxFlat).content_margin_top = 0.0
				(sb as StyleBoxFlat).content_margin_bottom = 0.0
		"rail":
			normal = button_style(selected)
			hover = edged(RAIL_ACTIVE if selected else Color(1, 1, 1, 0.045),
					GOLD if selected else HOVER_EDGE, "left", 2)
			press = edged(PRESS_BG, GOLD, "left", 2)
		"nav":
			normal = nav_style(selected)
			hover = nav_style(selected)
			(hover as StyleBoxFlat).bg_color = Color(1, 1, 1, 0.05)
			press = nav_style(true)
		_:
			# 索引行：常态无框无底，只有选中/悬停时才出现左边线与浅底。
			normal = edged(CARD_BG if selected else Color(0, 0, 0, 0),
					GOLD if selected else Color(0, 0, 0, 0), "left", 2)
			hover = edged(HOVER_BG, HOVER_EDGE, "left", 2)
			press = edged(PRESS_BG, PRESS_EDGE, "left", 2)
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", press)
	b.add_theme_stylebox_override("disabled", dis)
	b.add_theme_color_override("font_disabled_color", DISABLED_TEXT)
	b.focus_mode = Control.FOCUS_NONE

## 滚动条：默认那根浅灰粗条是整页里最出戏的东西——它不属于这套视觉语言。
## 改成 3px 无槽暗铜条，只在悬停时提亮。
static func style_scroll(sc: ScrollContainer) -> void:
	var empty := flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 0)
	sc.add_theme_stylebox_override("scroll", empty)
	sc.add_theme_stylebox_override("scroll_focus", empty)
	for pair in [["grabber", 0.26], ["grabber_highlight", 0.55], ["grabber_pressed", 0.80]]:
		var sb := flat(Color(GOLD.r, GOLD.g, GOLD.b, float(pair[1])), Color(0, 0, 0, 0), 0, 0)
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