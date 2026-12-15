## 体温温度计：刻度 30–42℃，正常带 35–38.5℃，两端分别是过冷/过热区。
## 纵向给 HUD 右上角，横向给角色页状态行；只画温度计本体，数值文字由调用方放。
extends Control

const SCALE_MIN := 30.0
const SCALE_MAX := 42.0
const NORMAL_LO := 35.0
const NORMAL_HI := 38.5

const C_COLD := Color(0.42, 0.72, 0.95)
const C_OK := Color(0.945, 0.610, 0.235)
const C_HOT := Color(0.920, 0.260, 0.160)
const C_TRACK := Color(0.095, 0.088, 0.080, 0.78)
const C_FRAME := Color(0.855, 0.795, 0.655, 0.62)
## 与 hud.gd 的 C_ALERT 同值：全 HUD 只有这一支「注意」色。
## 失温/过热时给指针加一圈同宽的琥珀轮廓（形状提示），不只换填充色相。
const C_ALERT := Color(0.960, 0.520, 0.280)
## 线宽两档，和状态条图标同一套：外框 1.5 / 刻度 1.2。
const LINE_RIM := 1.5
const LINE_DETAIL := 1.2

var value := 37.0
var vertical := true
var show_labels := true
var label_size := 9
var tick_values := [30, 32, 35, 37, 40, 42]
## 低值警示：失温或过热时由 HUD 打开，画一圈呼吸的琥珀指针轮廓。
var alert := false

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

func set_alert(on: bool) -> void:
	if alert == on:
		return
	alert = on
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
	draw_rect(Rect2(cx - tube_w * 0.5 - LINE_RIM, n1, tube_w + LINE_RIM * 2, n0 - n1),
		Color(C_OK.r, C_OK.g, C_OK.b, 0.10))

	# 玻璃外框 + 球部（框厚和图标描边同为 1.5）
	draw_rect(Rect2(cx - tube_w * 0.5 - LINE_RIM, top - LINE_RIM,
		tube_w + LINE_RIM * 2, bottom - top + LINE_RIM * 2), C_FRAME)
	draw_circle(Vector2(cx, bulb_y), bulb_r + LINE_RIM, C_FRAME)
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
	# 失温/过热：在指针外再描一圈琥珀三角（1.5px，和图标同一道线宽）
	if alert:
		var ac := _alert_color()
		draw_polyline(PackedVector2Array([
			Vector2(tip - 1.0, y - 6.5), Vector2(tip + 8.5, y),
			Vector2(tip - 1.0, y + 6.5), Vector2(tip - 1.0, y - 6.5),
		]), ac, LINE_RIM, true)

	if not show_labels:
		return
	var label_col := Color(C_FRAME.r, C_FRAME.g, C_FRAME.b, 0.92)
	for t in tick_values:
		var ty := _y_for(float(t), top, bottom)
		draw_line(Vector2(cx + tube_w * 0.5, ty), Vector2(cx + tube_w * 0.5 + 6, ty),
			C_FRAME, LINE_DETAIL)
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

	draw_rect(Rect2(n0, cy - tube_h * 0.5 - LINE_RIM, n1 - n0, tube_h + LINE_RIM * 2),
		Color(C_OK.r, C_OK.g, C_OK.b, 0.10))
	draw_rect(Rect2(left - LINE_RIM, cy - tube_h * 0.5 - LINE_RIM,
		right - left + LINE_RIM * 2, tube_h + LINE_RIM * 2), C_FRAME)
	draw_circle(Vector2(bulb_x, cy), bulb_r + LINE_RIM, C_FRAME)
	draw_rect(Rect2(left, cy - tube_h * 0.5, right - left, tube_h), C_TRACK)
	draw_circle(Vector2(bulb_x, cy), bulb_r, C_TRACK)

	draw_rect(Rect2(left, cy - tube_h * 0.5 + 1, x - left, tube_h - 2), fill)
	draw_circle(Vector2(bulb_x, cy), bulb_r - 1, fill)
	draw_circle(Vector2(x, cy), (tube_h - 2) * 0.5, fill)

	draw_line(Vector2(x, cy - tube_h * 0.5 - 5), Vector2(x, cy + tube_h * 0.5 + 5),
		fill.lightened(0.22), LINE_RIM)
	# 失温/过热：指针外画一圈琥珀轮廓（弧线，不用填充色块）
	if alert:
		draw_arc(Vector2(x, cy), 7.0, 0.0, TAU, 20, _alert_color(), LINE_RIM, true)

	if not show_labels:
		return
	var label_col := Color(C_FRAME.r, C_FRAME.g, C_FRAME.b, 0.92)
	for t in tick_values:
		var tx := _x_for(float(t), left, right)
		draw_line(Vector2(tx, cy + tube_h * 0.5 + 2), Vector2(tx, cy + tube_h * 0.5 + 5),
			C_FRAME, LINE_DETAIL)
		var txt := str(int(t))
		var tw := _font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
			label_size).x
		draw_string(_font, Vector2(tx - tw * 0.5, cy + tube_h * 0.5 + 17.0),
			txt, HORIZONTAL_ALIGNMENT_LEFT, -1.0, label_size, label_col)

## 警示轮廓色：和状态条低值描边一样缓慢呼吸。
func _alert_color() -> Color:
	var ph := 0.5 + 0.5 * sin(Time.get_ticks_msec() * 0.0055)
	return Color(C_ALERT.r, C_ALERT.g, C_ALERT.b, 0.55 + 0.35 * ph)

func _y_for(t: float, top: float, bottom: float) -> float:
	var f := clampf((t - SCALE_MIN) / (SCALE_MAX - SCALE_MIN), 0.0, 1.0)
	return bottom - f * (bottom - top)

func _x_for(t: float, left: float, right: float) -> float:
	var f := clampf((t - SCALE_MIN) / (SCALE_MAX - SCALE_MIN), 0.0, 1.0)
	return left + f * (right - left)
