## 体温温度计：刻度 30–42℃，正常带 35–38.5℃，两端分别是过冷/过热区。
## 纵向给 HUD 右上角，横向给角色页状态行；只画温度计本体，数值文字由调用方放。
extends Control

const SCALE_MIN := 30.0
const SCALE_MAX := 42.0
const NORMAL_LO := 35.0
const NORMAL_HI := 38.5

const C_COLD := Color(0.122, 0.361, 0.600)
const C_OK := Color(0.749, 0.310, 0.098)
const C_HOT := Color(0.678, 0.157, 0.137)
const C_TRACK := Color(0.800, 0.753, 0.651, 1.0)
const C_FRAME := Color(0.145, 0.118, 0.082, 0.55)

var value := 37.0
var vertical := true
var show_labels := true
var label_size := 13
var tick_values := [30, 32, 35, 37, 40, 42]

var _font: Font

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_font = ThemeDB.fallback_font
	queue_redraw()

func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		queue_redraw()

func set_temperature(t: float) -> void:
	var nv := clampf(t, SCALE_MIN, SCALE_MAX)
	if absf(nv - value) < 0.001:
		return
	value = nv
	queue_redraw()

func _draw() -> void:
	if _font == null:
		_font = ThemeDB.fallback_font
	if vertical:
		_draw_vertical()
	else:
		_draw_horizontal()

func _fill_color() -> Color:
	if value < NORMAL_LO:
		return C_COLD
	if value > NORMAL_HI:
		return C_HOT
	return C_OK

func _draw_vertical() -> void:
	var cx := size.x * 0.5
	var tube_w := 12.0
	var top := 10.0
	var bottom := size.y - 26.0
	var bulb_r := 10.0
	var bulb_y := size.y - 12.0
	if bottom <= top:
		return
	var fill := _fill_color()
	var y := _y_for(value, top, bottom)
	var n0 := _y_for(NORMAL_LO, top, bottom)
	var n1 := _y_for(NORMAL_HI, top, bottom)

	# 正常带：给玩家一个「这段是安全区」的底纹。
	draw_rect(Rect2(cx - tube_w * 0.5 - 2, n1, tube_w + 4, n0 - n1),
		Color(C_OK.r, C_OK.g, C_OK.b, 0.10))

	# 玻璃外框 + 球部
	draw_rect(Rect2(cx - tube_w * 0.5 - 2, top - 2, tube_w + 4, bottom - top + 4), C_FRAME)
	draw_circle(Vector2(cx, bulb_y), bulb_r + 2, C_FRAME)
	# 空管
	draw_rect(Rect2(cx - tube_w * 0.5, top, tube_w, bottom - top), C_TRACK)
	draw_circle(Vector2(cx, bulb_y), bulb_r, C_TRACK)
	# 水银柱
	draw_rect(Rect2(cx - tube_w * 0.5 + 1, y, tube_w - 2, bottom - y), fill)
	draw_circle(Vector2(cx, bulb_y), bulb_r - 1, fill)
	draw_circle(Vector2(cx, y), (tube_w - 2) * 0.5, fill)

	# 当前温度指针
	var tip := cx + tube_w * 0.5 + 2.0
	draw_colored_polygon(PackedVector2Array([
		Vector2(tip, y - 5), Vector2(tip + 7, y), Vector2(tip, y + 5)
	]), fill.lightened(0.22))

	if not show_labels:
		return
	var label_col := Color(C_FRAME.r, C_FRAME.g, C_FRAME.b, 0.92)
	for t in tick_values:
		var ty := _y_for(float(t), top, bottom)
		draw_line(Vector2(cx + tube_w * 0.5, ty), Vector2(cx + tube_w * 0.5 + 6, ty),
			C_FRAME, 1.0)
		var txt := str(int(t))
		var tw := _font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
			label_size).x
		draw_string(_font, Vector2(cx - tube_w * 0.5 - 8.0 - tw, ty + label_size * 0.35),
			txt, HORIZONTAL_ALIGNMENT_LEFT, -1.0, label_size, label_col)

func _draw_horizontal() -> void:
	var cy := size.y * 0.42
	var tube_h := 10.0
	var bulb_r := 9.0
	var left := 30.0
	var right := size.x - 14.0
	var bulb_x := 14.0
	if right <= left:
		return
	var fill := _fill_color()
	var x := _x_for(value, left, right)
	var n0 := _x_for(NORMAL_LO, left, right)
	var n1 := _x_for(NORMAL_HI, left, right)

	draw_rect(Rect2(n0, cy - tube_h * 0.5 - 2, n1 - n0, tube_h + 4),
		Color(C_OK.r, C_OK.g, C_OK.b, 0.10))
	draw_rect(Rect2(left - 2, cy - tube_h * 0.5 - 2, right - left + 4, tube_h + 4), C_FRAME)
	draw_circle(Vector2(bulb_x, cy), bulb_r + 2, C_FRAME)
	draw_rect(Rect2(left, cy - tube_h * 0.5, right - left, tube_h), C_TRACK)
	draw_circle(Vector2(bulb_x, cy), bulb_r, C_TRACK)

	draw_rect(Rect2(left, cy - tube_h * 0.5 + 1, x - left, tube_h - 2), fill)
	draw_circle(Vector2(bulb_x, cy), bulb_r - 1, fill)
	draw_circle(Vector2(x, cy), (tube_h - 2) * 0.5, fill)

	draw_line(Vector2(x, cy - tube_h * 0.5 - 5), Vector2(x, cy + tube_h * 0.5 + 5),
		fill.lightened(0.22), 2.0)

	if not show_labels:
		return
	var label_col := Color(C_FRAME.r, C_FRAME.g, C_FRAME.b, 0.92)
	for t in tick_values:
		var tx := _x_for(float(t), left, right)
		draw_line(Vector2(tx, cy + tube_h * 0.5 + 2), Vector2(tx, cy + tube_h * 0.5 + 5),
			C_FRAME, 1.0)
		var txt := str(int(t))
		var tw := _font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
			label_size).x
		draw_string(_font, Vector2(tx - tw * 0.5, cy + tube_h * 0.5 + 17.0),
			txt, HORIZONTAL_ALIGNMENT_LEFT, -1.0, label_size, label_col)

func _y_for(t: float, top: float, bottom: float) -> float:
	var f := clampf((t - SCALE_MIN) / (SCALE_MAX - SCALE_MIN), 0.0, 1.0)
	return bottom - f * (bottom - top)

func _x_for(t: float, left: float, right: float) -> float:
	var f := clampf((t - SCALE_MIN) / (SCALE_MAX - SCALE_MIN), 0.0, 1.0)
	return left + f * (right - left)
