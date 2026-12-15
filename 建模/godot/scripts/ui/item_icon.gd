# -*- coding: utf-8 -*-
## 程序化物品图标：48×48 基准，按 palette 区分同一模板。
##
## 不引入外部贴图。现在先把“能一眼分辨”做出来：轮廓、主色、关键特征
## 三件事优先于细节。后续换手绘 PNG 时只换 ItemIcon 的内部绘制或改成
## TextureRect，不影响页面布局与数据。
class_name ItemIcon
extends Control

var template := "generic"
var palette: Array = []

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

## 统一描边：闭合折线。护甲系列共用，保证 40 / 48 / 112 px 都是同一道边。
func _ink(poly: PackedVector2Array, col: Color, w := 1.4) -> void:
	var closed := poly.duplicate()
	closed.append(poly[0])
	draw_polyline(closed, col, w, true)

## 统一的右下落影：让扁平矢量件也有“放在纸上”的厚度。
func _shadow(poly: PackedVector2Array, alpha := 0.22) -> void:
	var off := PackedVector2Array()
	for v in poly:
		off.append(v + Vector2(0.9, 1.4))
	draw_colored_polygon(off, Color(0, 0, 0, alpha))

func setup(t: String, p: Array) -> void:
	template = t
	palette = p.duplicate()
	queue_redraw()

func _color(i: int, fallback: Color) -> Color:
	if i >= 0 and i < palette.size() and palette[i] is Color:
		return palette[i]
	return fallback

func _draw() -> void:
	var s := minf(size.x, size.y) / 48.0
	if s <= 0.0:
		return
	# 护甲是手绘矢量件，留白比渲染的 3D 图标大；放大 16% 让它在同一排格子里
	# 和有 PNG 的道具保持相近的视觉重量。围绕 24,24 缩放，不改变各件的位置关系。
	var k := 1.16 if String(template).begins_with("armor_") else 1.0
	var c := 24.0 * (1.0 - k)
	draw_set_transform(Vector2(c, c), 0.0, Vector2(s * k, s * k))
	var main := _color(0, Color(0.62, 0.62, 0.62))
	var dark := _color(1, main.darkened(0.35))
	var hi := _color(2, main.lightened(0.30))
	match template:
		"axe":
			_axe(main, dark, hi)
		"pick":
			_pick(main, dark, hi)
		"spear":
			_spear(main, dark, hi)
		"torch":
			_torch(main, dark, hi)
		"log":
			_log(main, dark, hi)
		"flint":
			_flint(main, dark, hi)
		"fiber":
			_fiber(main, dark, hi)
		"rope":
			_rope(main, dark, hi)
		"clay":
			_clay(main, dark, hi)
		"hide":
			_hide(main, dark, hi)
		"snow":
			_snow(main, dark, hi)
		"ore":
			_ore(main, dark, hi)
		"ingot":
			_ingot(main, dark, hi)
		"armor_head":
			_armor_head(main, dark, hi)
		"armor_body":
			_armor_body(main, dark, hi)
		"armor_legs":
			_armor_legs(main, dark, hi)
		"armor_shoulders":
			_armor_shoulders(main, dark, hi)
		"armor_arms":
			_armor_arms(main, dark, hi)
		"armor_belt":
			_armor_belt(main, dark, hi)
		"armor_feet":
			_armor_feet(main, dark, hi)
		"berry":
			_berry(main, dark, hi)
		"mushroom":
			_mushroom(main, dark, hi, false)
		"mushroom_cooked":
			_mushroom(main, dark, hi, true)
		"meat":
			_meat(main, dark, hi, false)
		"meat_cooked":
			_meat(main, dark, hi, true)
		"backpack":
			_backpack(main, dark, hi)
		"backpack_big":
			_backpack_big(main, dark, hi)
		"waterskin":
			_waterskin(main, dark, hi)
		"pot":
			_pot(main, dark, hi)
		"resin":
			_resin(main, dark, hi)
		"obsidian":
			_obsidian(main, dark, hi)
		"heat_stone":
			_heat_stone(main, dark, hi)
		"campfire":
			_campfire(main, dark, hi)
		"shelter":
			_shelter(main, dark, hi)
		"chest":
			_chest(main, dark, hi)
		"fence":
			_fence(main, dark, hi)
		"workbench":
			_workbench(main, dark, hi)
		"furnace":
			_furnace(main, dark, hi)
		_:
			_generic(main, dark, hi)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

func _shaft(a: Vector2, b: Vector2, c: Color, w: float = 4.0) -> void:
	draw_line(a, b, c.darkened(0.18), w + 1.0)
	draw_line(a, b, c, w)

func _axe(main: Color, dark: Color, hi: Color) -> void:
	# 木柄斜握；石/铁刃在上端左侧
	_shaft(Vector2(17, 40), Vector2(27, 13), Color(0.42, 0.27, 0.15), 4.0)
	var blade := PackedVector2Array([
		Vector2(24, 7), Vector2(36, 10), Vector2(38, 20), Vector2(27, 23), Vector2(21, 17)
	])
	draw_colored_polygon(blade, main)
	draw_polyline(blade + PackedVector2Array([blade[0]]), dark, 1.0)
	draw_line(Vector2(27, 9), Vector2(32, 17), hi, 2.0)
	draw_line(Vector2(20, 18), Vector2(25, 14), dark, 1.0)

func _pick(main: Color, dark: Color, hi: Color) -> void:
	_shaft(Vector2(16, 41), Vector2(28, 14), Color(0.42, 0.27, 0.15), 4.0)
	# 弯月形镐头
	var head := PackedVector2Array([
		Vector2(28, 5), Vector2(37, 9), Vector2(40, 19), Vector2(34, 16),
		Vector2(29, 20), Vector2(23, 16), Vector2(18, 12)
	])
	draw_colored_polygon(head, main)
	draw_polyline(head + PackedVector2Array([head[0]]), dark, 1.0)
	draw_line(Vector2(29, 7), Vector2(36, 14), hi, 1.5)

func _spear(main: Color, dark: Color, hi: Color) -> void:
	_shaft(Vector2(14, 42), Vector2(25, 10), Color(0.47, 0.30, 0.16), 3.5)
	var tip := PackedVector2Array([
		Vector2(24, 3), Vector2(30, 10), Vector2(26, 16), Vector2(21, 10)
	])
	draw_colored_polygon(tip, main)
	draw_polyline(tip + PackedVector2Array([tip[0]]), dark, 1.0)
	draw_line(Vector2(24, 6), Vector2(27, 11), hi, 1.3)
	draw_line(Vector2(20, 16), Vector2(24, 18), dark, 2.0)

func _torch(main: Color, dark: Color, hi: Color) -> void:
	_shaft(Vector2(23, 42), Vector2(23, 18), main, 4.0)
	draw_line(Vector2(21, 17), Vector2(25, 17), dark, 1.0)
	draw_circle(Vector2(23, 14), 6.5, Color(0.56, 0.23, 0.07, 0.55))
	draw_circle(Vector2(23, 13), 5.0, dark)
	draw_circle(Vector2(23, 12), 3.7, main)
	draw_circle(Vector2(22, 10.5), 1.9, hi)
	draw_line(Vector2(19, 21), Vector2(21, 23), Color(0.50, 0.32, 0.17), 1.5)

func _log(main: Color, dark: Color, hi: Color) -> void:
	draw_rect(Rect2(8, 22, 33, 10), dark, true)
	draw_rect(Rect2(9, 20, 31, 10), main, true)
	draw_rect(Rect2(10, 20, 29, 3), hi.darkened(0.10), true)
	draw_circle(Vector2(38, 25), 4.0, dark)
	draw_circle(Vector2(38, 25), 2.8, main.lightened(0.10))
	draw_circle(Vector2(38, 25), 1.4, dark)
	# 第二根压在下面
	draw_rect(Rect2(12, 33, 29, 7), dark.darkened(0.10), true)
	draw_rect(Rect2(13, 31, 27, 7), main.darkened(0.08), true)
	draw_line(Vector2(15, 34), Vector2(38, 34), hi.darkened(0.25), 1.5)

func _flint(main: Color, dark: Color, hi: Color) -> void:
	var p := PackedVector2Array([
		Vector2(10, 29), Vector2(16, 16), Vector2(26, 9), Vector2(37, 15),
		Vector2(40, 28), Vector2(31, 39), Vector2(18, 37)
	])
	draw_colored_polygon(p, main)
	draw_polyline(p + PackedVector2Array([p[0]]), dark, 2.0)
	draw_line(Vector2(17, 18), Vector2(23, 27), hi, 2.0)
	draw_line(Vector2(23, 27), Vector2(31, 21), hi.darkened(0.15), 1.0)
	draw_line(Vector2(10, 29), Vector2(19, 32), dark, 1.0)

func _fiber(main: Color, dark: Color, hi: Color) -> void:
	for i in 5:
		var x := 14.0 + i * 4.6
		var bend := 2.0 if i % 2 == 0 else -2.0
		draw_line(Vector2(x, 40), Vector2(x + bend, 12 + absf(bend) * 2.0), dark, 3.0)
		draw_line(Vector2(x, 39), Vector2(x + bend, 13 + absf(bend) * 2.0), main, 1.6)
	draw_line(Vector2(13, 30), Vector2(36, 26), hi, 1.2)
	draw_line(Vector2(14, 37), Vector2(35, 34), dark, 1.0)

func _rope(main: Color, dark: Color, hi: Color) -> void:
	draw_arc(Vector2(24, 25), 13.0, 0.0, TAU, 28, dark, 5.0)
	draw_arc(Vector2(24, 25), 13.0, 0.0, TAU, 28, main, 2.2)
	draw_arc(Vector2(24, 25), 10.0, 0.0, TAU, 24, main.darkened(0.10), 1.1)
	for i in 7:
		var a := TAU * float(i) / 7.0
		var p0 := Vector2(24, 25) + Vector2(cos(a), sin(a)) * 13.0
		var p1 := Vector2(24, 25) + Vector2(cos(a + 0.25), sin(a + 0.25)) * 13.0
		draw_line(p0, p1, hi, 1.4)
	draw_line(Vector2(29, 12), Vector2(37, 19), dark, 2.0)

func _clay(main: Color, dark: Color, hi: Color) -> void:
	var p := PackedVector2Array([
		Vector2(12, 33), Vector2(15, 20), Vector2(23, 14), Vector2(33, 17),
		Vector2(39, 27), Vector2(34, 38), Vector2(20, 39)
	])
	draw_colored_polygon(p, main)
	draw_polyline(p + PackedVector2Array([p[0]]), dark, 1.0)
	draw_circle(Vector2(21, 25), 2.0, hi)
	draw_circle(Vector2(29, 30), 1.7, hi.darkened(0.2))
	draw_line(Vector2(16, 34), Vector2(25, 31), dark, 1.0)

func _hide(main: Color, dark: Color, hi: Color) -> void:
	var p := PackedVector2Array([
		Vector2(13, 18), Vector2(20, 11), Vector2(31, 12), Vector2(38, 21),
		Vector2(35, 32), Vector2(26, 39), Vector2(15, 35), Vector2(10, 27)
	])
	draw_colored_polygon(p, main)
	draw_polyline(p + PackedVector2Array([p[0]]), dark, 1.5)
	draw_line(Vector2(16, 18), Vector2(28, 16), hi, 1.4)
	draw_line(Vector2(18, 30), Vector2(31, 28), hi.darkened(0.2), 1.0)
	# 四个爪印，避免读成一块布
	for c in [Vector2(22, 22), Vector2(31, 24), Vector2(24, 29), Vector2(32, 32)]:
		draw_circle(c, 1.4, dark)

func _snow(main: Color, dark: Color, hi: Color) -> void:
	var p := PackedVector2Array([
		Vector2(10, 26), Vector2(18, 14), Vector2(34, 13), Vector2(41, 24),
		Vector2(36, 36), Vector2(17, 37)
	])
	draw_colored_polygon(p, main)
	draw_line(Vector2(12, 27), Vector2(20, 17), hi, 1.5)
	draw_line(Vector2(21, 16), Vector2(33, 16), hi, 2.0)
	draw_line(Vector2(18, 35), Vector2(36, 33), dark, 1.5)
	draw_line(Vector2(33, 18), Vector2(39, 25), dark, 1.0)
	draw_circle(Vector2(31, 24), 1.4, hi)

func _ore(main: Color, dark: Color, hi: Color) -> void:
	var p := PackedVector2Array([
		Vector2(9, 31), Vector2(15, 17), Vector2(27, 11), Vector2(39, 18),
		Vector2(41, 31), Vector2(31, 40), Vector2(17, 38)
	])
	draw_colored_polygon(p, dark)
	var p2 := PackedVector2Array([
		Vector2(13, 27), Vector2(18, 18), Vector2(28, 15), Vector2(36, 21),
		Vector2(34, 31), Vector2(25, 35), Vector2(16, 33)
	])
	draw_colored_polygon(p2, main.darkened(0.15))
	# 矿脉斑点
	draw_circle(Vector2(20, 23), 2.2, hi)
	draw_circle(Vector2(30, 20), 1.8, hi.darkened(0.15))
	draw_circle(Vector2(27, 30), 2.4, hi)
	draw_circle(Vector2(34, 27), 1.5, hi.darkened(0.25))
	draw_line(Vector2(16, 33), Vector2(29, 34), dark, 1.2)

func _ingot(main: Color, dark: Color, hi: Color) -> void:
	var top := PackedVector2Array([
		Vector2(12, 20), Vector2(25, 15), Vector2(37, 20), Vector2(25, 25)
	])
	var side := PackedVector2Array([
		Vector2(12, 20), Vector2(25, 25), Vector2(37, 20), Vector2(35, 31),
		Vector2(24, 36), Vector2(14, 31)
	])
	draw_colored_polygon(side, dark)
	draw_colored_polygon(top, main)
	draw_polyline(top + PackedVector2Array([top[0]]), hi, 1.0)
	draw_line(Vector2(14, 31), Vector2(24, 36), dark.darkened(0.15), 1.0)
	draw_line(Vector2(35, 31), Vector2(24, 36), dark, 1.0)
	draw_line(Vector2(16, 22), Vector2(24, 26), hi.darkened(0.2), 1.2)

func _berry(main: Color, dark: Color, hi: Color) -> void:
	draw_circle(Vector2(18, 31), 7.0, dark)
	draw_circle(Vector2(30, 30), 7.5, dark)
	draw_circle(Vector2(25, 38), 6.0, dark)
	draw_circle(Vector2(17, 29), 5.6, main)
	draw_circle(Vector2(29, 28), 6.0, main)
	draw_circle(Vector2(24, 36), 4.7, main.lightened(0.08))
	draw_circle(Vector2(15.5, 27.5), 1.7, hi)
	draw_circle(Vector2(27.5, 26.5), 1.8, hi)
	draw_circle(Vector2(22.5, 34), 1.2, hi.darkened(0.15))
	# 小叶
	draw_line(Vector2(25, 27), Vector2(27, 15), Color(0.33, 0.43, 0.22), 2.0)
	draw_colored_polygon(PackedVector2Array([
		Vector2(27, 16), Vector2(34, 18), Vector2(30, 23), Vector2(26, 21)
	]), Color(0.39, 0.55, 0.28))

func _mushroom(main: Color, dark: Color, hi: Color, cooked: bool) -> void:
	draw_rect(Rect2(21, 24, 7, 16), Color(0.72, 0.64, 0.48) if not cooked else Color(0.52, 0.39, 0.25), true)
	draw_rect(Rect2(21, 24, 3, 15), Color(0.86, 0.78, 0.60) if not cooked else Color(0.66, 0.51, 0.34), true)
	var cap := PackedVector2Array([
		Vector2(9, 25), Vector2(12, 14), Vector2(22, 8), Vector2(34, 10),
		Vector2(41, 18), Vector2(39, 26), Vector2(30, 29), Vector2(18, 28)
	])
	draw_colored_polygon(cap, main)
	draw_polyline(cap + PackedVector2Array([cap[0]]), dark, 1.2)
	draw_circle(Vector2(19, 18), 2.2, hi)
	draw_circle(Vector2(29, 16), 1.8, hi.darkened(0.12))
	draw_circle(Vector2(34, 23), 1.4, hi.darkened(0.2))
	if cooked:
		draw_line(Vector2(15, 25), Vector2(35, 24), dark, 1.0)

func _meat(main: Color, dark: Color, hi: Color, cooked: bool) -> void:
	var body := PackedVector2Array([
		Vector2(10, 24), Vector2(14, 14), Vector2(25, 10), Vector2(38, 16),
		Vector2(40, 29), Vector2(31, 39), Vector2(17, 35)
	])
	draw_colored_polygon(body, main)
	draw_polyline(body + PackedVector2Array([body[0]]), dark, 1.5)
	draw_line(Vector2(15, 16), Vector2(24, 24), hi, 2.0)
	draw_line(Vector2(24, 24), Vector2(34, 20), hi.darkened(0.15), 1.0)
	draw_circle(Vector2(31, 32), 1.8, dark)
	# 骨头
	draw_line(Vector2(34, 38), Vector2(41, 43), Color(0.87, 0.84, 0.73), 3.0)
	draw_circle(Vector2(42, 44), 2.0, Color(0.92, 0.89, 0.78))
	if cooked:
		draw_line(Vector2(14, 20), Vector2(22, 18), Color(0.32, 0.17, 0.09), 1.0)
		draw_line(Vector2(19, 29), Vector2(28, 27), Color(0.32, 0.17, 0.09), 1.0)

func _backpack(main: Color, dark: Color, hi: Color) -> void:
	draw_rect(Rect2(12, 17, 24, 24), dark, true)
	draw_rect(Rect2(13, 16, 22, 23), main, true)
	draw_rect(Rect2(14, 15, 20, 6), main.lightened(0.08), true)
	draw_rect(Rect2(15, 20, 18, 3), dark, true)
	draw_rect(Rect2(17, 29, 14, 8), dark.darkened(0.08), true)
	draw_line(Vector2(14, 22), Vector2(34, 22), hi.darkened(0.20), 1.0)
	draw_line(Vector2(16, 15), Vector2(13, 10), Color(0.48, 0.34, 0.21), 2.5)
	draw_line(Vector2(30, 15), Vector2(33, 10), Color(0.48, 0.34, 0.21), 2.5)
	draw_circle(Vector2(24, 33), 1.5, hi)

func _backpack_big(main: Color, dark: Color, hi: Color) -> void:
	# 主袋比小行囊更宽，左右各一个侧袋，顶上多一卷铺盖
	draw_rect(Rect2(9, 16, 30, 26), dark, true)
	draw_rect(Rect2(10, 15, 28, 25), main, true)
	draw_rect(Rect2(7, 24, 5, 12), dark, true)
	draw_rect(Rect2(36, 24, 5, 12), dark, true)
	draw_rect(Rect2(8, 23, 4, 10), main.darkened(0.10), true)
	draw_rect(Rect2(36, 23, 4, 10), main.darkened(0.10), true)
	draw_rect(Rect2(12, 13, 24, 7), main.lightened(0.10), true)
	draw_rect(Rect2(14, 8, 20, 7), Color(0.55, 0.47, 0.30), true)
	draw_line(Vector2(14, 15), Vector2(13, 8), Color(0.52, 0.38, 0.23), 2.0)
	draw_line(Vector2(34, 15), Vector2(35, 8), Color(0.52, 0.38, 0.23), 2.0)
	draw_rect(Rect2(16, 19, 16, 3), dark, true)
	draw_rect(Rect2(18, 31, 12, 7), dark.darkened(0.08), true)
	draw_circle(Vector2(24, 34), 1.5, hi)

func _waterskin(main: Color, dark: Color, hi: Color) -> void:
	draw_circle(Vector2(24, 27), 12.0, dark)
	draw_circle(Vector2(24, 27), 10.5, main)
	draw_rect(Rect2(20, 10, 8, 9), dark, true)
	draw_rect(Rect2(21, 10, 6, 8), main.lightened(0.05), true)
	draw_circle(Vector2(24, 10), 3.2, dark)
	draw_line(Vector2(12, 27), Vector2(36, 27), hi.darkened(0.25), 1.2)
	draw_line(Vector2(16, 35), Vector2(32, 35), dark, 1.0)
	draw_line(Vector2(29, 13), Vector2(34, 23), Color(0.39, 0.27, 0.16), 1.8)
	draw_circle(Vector2(19, 23), 2.0, hi)

func _pot(main: Color, dark: Color, hi: Color) -> void:
	draw_rect(Rect2(11, 15, 26, 5), dark, true)
	draw_rect(Rect2(13, 18, 22, 6), main.lightened(0.05), true)
	var body := PackedVector2Array([
		Vector2(14, 23), Vector2(34, 23), Vector2(38, 34), Vector2(33, 42),
		Vector2(15, 42), Vector2(10, 34)
	])
	draw_colored_polygon(body, main)
	draw_polyline(body + PackedVector2Array([body[0]]), dark, 1.2)
	draw_line(Vector2(14, 26), Vector2(34, 26), hi, 1.2)
	draw_line(Vector2(17, 35), Vector2(31, 35), dark, 1.0)
	draw_circle(Vector2(15, 32), 1.2, hi.darkened(0.1))

func _campfire(main: Color, dark: Color, hi: Color) -> void:
	draw_line(Vector2(10, 38), Vector2(24, 27), Color(0.43, 0.28, 0.15), 4.0)
	draw_line(Vector2(38, 38), Vector2(24, 27), Color(0.43, 0.28, 0.15), 4.0)
	draw_line(Vector2(19, 41), Vector2(29, 26), Color(0.51, 0.34, 0.18), 3.0)
	draw_circle(Vector2(24, 23), 8.0, Color(0.72, 0.26, 0.08, 0.6))
	draw_circle(Vector2(24, 22), 6.0, dark)
	draw_circle(Vector2(24, 20), 4.0, main)
	draw_circle(Vector2(23, 18), 2.0, hi)

func _shelter(main: Color, dark: Color, hi: Color) -> void:
	# 木架棚屋：两片斜屋顶
	draw_line(Vector2(7, 31), Vector2(24, 10), Color(0.43, 0.28, 0.15), 3.0)
	draw_line(Vector2(41, 31), Vector2(24, 10), Color(0.43, 0.28, 0.15), 3.0)
	var roof := PackedVector2Array([
		Vector2(5, 31), Vector2(24, 8), Vector2(43, 31), Vector2(35, 31),
		Vector2(24, 20), Vector2(13, 31)
	])
	draw_colored_polygon(roof, main)
	draw_polyline(roof + PackedVector2Array([roof[0]]), dark, 1.2)
	for i in 4:
		draw_line(Vector2(11 + i * 7, 29), Vector2(24, 13 + i * 2), hi.darkened(0.15), 1.0)
	draw_line(Vector2(11, 31), Vector2(11, 41), Color(0.43, 0.28, 0.15), 2.0)
	draw_line(Vector2(37, 31), Vector2(37, 41), Color(0.43, 0.28, 0.15), 2.0)

func _chest(main: Color, dark: Color, hi: Color) -> void:
	draw_rect(Rect2(10, 21, 29, 20), dark, true)
	draw_rect(Rect2(11, 20, 27, 18), main, true)
	draw_rect(Rect2(12, 16, 25, 6), main.lightened(0.08), true)
	draw_line(Vector2(10, 26), Vector2(39, 26), dark, 2.0)
	draw_rect(Rect2(22, 24, 5, 7), hi.darkened(0.15), true)
	draw_circle(Vector2(24.5, 27.5), 1.2, dark)
	draw_line(Vector2(14, 19), Vector2(35, 19), hi, 1.0)

func _fence(main: Color, dark: Color, hi: Color) -> void:
	for x in [12.0, 24.0, 36.0]:
		draw_rect(Rect2(x - 2.5, 14, 5, 28), dark, true)
		draw_rect(Rect2(x - 1.5, 14, 3, 28), main, true)
		draw_colored_polygon(PackedVector2Array([
			Vector2(x - 2.5, 14), Vector2(x, 7), Vector2(x + 2.5, 14)
		]), main.lightened(0.05))
	draw_rect(Rect2(8, 24, 32, 4), Color(0.43, 0.28, 0.15), true)
	draw_rect(Rect2(8, 34, 32, 4), Color(0.43, 0.28, 0.15), true)
	draw_line(Vector2(8, 25), Vector2(40, 25), hi.darkened(0.2), 1.0)

func _workbench(main: Color, dark: Color, hi: Color) -> void:
	draw_rect(Rect2(6, 22, 36, 5), main.lightened(0.05), true)
	draw_rect(Rect2(7, 25, 34, 3), dark, true)
	for x in [11.0, 35.0]:
		draw_rect(Rect2(x - 2, 27, 4, 15), Color(0.43, 0.28, 0.15), true)
	draw_line(Vector2(10, 22), Vector2(36, 18), Color(0.73, 0.63, 0.45), 2.0)
	draw_line(Vector2(16, 35), Vector2(33, 35), Color(0.43, 0.28, 0.15), 2.0)
	draw_rect(Rect2(22, 16, 5, 6), dark, true)

func _furnace(main: Color, dark: Color, hi: Color) -> void:
	draw_rect(Rect2(10, 22, 28, 20), dark, true)
	draw_rect(Rect2(11, 21, 26, 20), main, true)
	draw_rect(Rect2(16, 10, 8, 12), dark, true)
	draw_rect(Rect2(17, 10, 6, 11), main.darkened(0.08), true)
	draw_rect(Rect2(15, 33, 12, 7), Color(0.05, 0.04, 0.03), true)
	draw_rect(Rect2(17, 35, 8, 4), Color(0.82, 0.45, 0.16), true)
	draw_circle(Vector2(21, 37), 2.4, hi)
	draw_line(Vector2(12, 24), Vector2(36, 24), hi.darkened(0.25), 1.0)
	draw_line(Vector2(12, 29), Vector2(36, 29), dark, 1.0)

func _resin(main: Color, dark: Color, hi: Color) -> void:
	# 一颗挂在树皮上的琥珀脂滴：下宽上尖，右侧一点高光。
	var drop := PackedVector2Array([
		Vector2(24, 8), Vector2(31, 17), Vector2(34, 28), Vector2(29, 39),
		Vector2(20, 40), Vector2(14, 31), Vector2(17, 18)
	])
	draw_colored_polygon(drop, dark)
	var inner := PackedVector2Array([
		Vector2(24, 12), Vector2(29, 20), Vector2(31, 28), Vector2(27, 36),
		Vector2(21, 37), Vector2(17, 30), Vector2(19, 20)
	])
	draw_colored_polygon(inner, main)
	draw_circle(Vector2(21, 22), 3.0, hi)
	draw_line(Vector2(18, 30), Vector2(26, 34), hi.darkened(0.15), 1.2)

func _obsidian(main: Color, dark: Color, hi: Color) -> void:
	# 一块贝壳状断口的黑玻璃片：外轮廓近黑，只在棱线上给一道冷灰高光。
	var outer := PackedVector2Array([
		Vector2(9, 31), Vector2(14, 14), Vector2(26, 8), Vector2(39, 17),
		Vector2(41, 32), Vector2(29, 41), Vector2(17, 39)
	])
	draw_colored_polygon(outer, dark)
	var face := PackedVector2Array([
		Vector2(13, 29), Vector2(17, 17), Vector2(27, 12), Vector2(36, 20),
		Vector2(35, 31), Vector2(27, 37), Vector2(18, 35)
	])
	draw_colored_polygon(face, main)
	# 贝壳状断口：两条弧线 + 一条冷高光棱。
	draw_polyline(PackedVector2Array([
		Vector2(17, 17), Vector2(24, 23), Vector2(36, 20)
	]), hi.darkened(0.25), 1.2)
	draw_polyline(PackedVector2Array([
		Vector2(18, 35), Vector2(24, 26), Vector2(27, 12)
	]), hi, 1.4)
	draw_line(Vector2(24, 26), Vector2(35, 31), dark.lightened(0.12), 1.0)
	# 左下角一小块未剥落的灰皮，避免整片死黑。
	draw_colored_polygon(PackedVector2Array([
		Vector2(11, 30), Vector2(16, 27), Vector2(18, 35), Vector2(12, 37)
	]), Color(main.r + 0.06, main.g + 0.06, main.b + 0.07))

func _heat_stone(main: Color, dark: Color, hi: Color) -> void:
	# 一块被树脂裹过的热石：暗石底 + 内裂的暖光。
	draw_circle(Vector2(24, 26), 13.0, dark)
	draw_circle(Vector2(24, 26), 11.0, main)
	draw_circle(Vector2(21, 22), 3.0, hi)
	draw_line(Vector2(16, 29), Vector2(22, 31), hi, 2.0)
	draw_line(Vector2(22, 31), Vector2(28, 27), Color(0.95, 0.42, 0.12), 2.0)
	draw_line(Vector2(28, 27), Vector2(33, 30), Color(0.95, 0.42, 0.12), 1.4)
	draw_circle(Vector2(28, 34), 2.2, Color(0.98, 0.62, 0.24))

func _generic(main: Color, dark: Color, hi: Color) -> void:
	draw_rect(Rect2(12, 15, 24, 22), main, true)
	draw_rect(Rect2(12, 15, 24, 4), hi, true)
	draw_rect(Rect2(15, 24, 18, 8), dark, true)

func _armor_head(main: Color, dark: Color, hi: Color) -> void:
	# 头盔：圆顶 + 厚帽檐。26~40 px 靠「圆顶 / 帽檐 / 顶脊」三块读形，
	# 受光统一从左上打，暗边压右下沉口，和 3D 图标同一套体积语言。
	var dome := PackedVector2Array([
		Vector2(12, 27), Vector2(13, 19), Vector2(17, 13), Vector2(23, 10),
		Vector2(30, 10), Vector2(35, 14), Vector2(37, 20), Vector2(37, 27)
	])
	_shadow(dome, 0.22)
	draw_colored_polygon(dome, main)
	_ink(dome, dark.darkened(0.42), 1.6)
	# 顶面受光带：比整体亮一档，给圆顶一个明确的曲面转折
	draw_colored_polygon(PackedVector2Array([
		Vector2(17, 14), Vector2(23, 11), Vector2(30, 11), Vector2(29, 16),
		Vector2(23, 17), Vector2(18, 19)
	]), Color(hi.r, hi.g, hi.b, 0.52))
	# 两道编缝
	draw_line(Vector2(19, 14), Vector2(18, 27), dark.darkened(0.20), 1.2)
	draw_line(Vector2(29, 12), Vector2(30, 27), dark.darkened(0.20), 1.2)
	# 帽檐：压在圆顶下沿，右端略低，避免读成左右对称的“桶”
	var brim := PackedVector2Array([
		Vector2(9, 25), Vector2(39, 25), Vector2(37, 32), Vector2(11, 32)
	])
	_shadow(brim, 0.30)
	draw_colored_polygon(brim, dark)
	draw_line(Vector2(9, 26), Vector2(39, 26), hi.darkened(0.15), 1.2)
	draw_line(Vector2(11, 31), Vector2(37, 31), dark.darkened(0.32), 1.4)
	# 顶部小凸脊：拉出“头顶”，小尺寸下也能把头巾和护胸分开
	draw_line(Vector2(21, 10), Vector2(26, 10), hi, 1.8)

func _armor_body(main: Color, dark: Color, hi: Color) -> void:
	# 护胸：肩线 → 收腰 → 下摆。胸片上亮、腰下压暗，
	# 小尺寸时靠“上宽下窄 + 两道横线”读成穿戴物，而不是一块布。
	var body := PackedVector2Array([
		Vector2(16, 13), Vector2(22, 10), Vector2(26, 10), Vector2(32, 13),
		Vector2(37, 21), Vector2(35, 30), Vector2(37, 40), Vector2(24, 42),
		Vector2(11, 40), Vector2(13, 30), Vector2(11, 21)
	])
	_shadow(body, 0.22)
	draw_colored_polygon(body, main)
	_ink(body, dark.darkened(0.42), 1.6)
	# 胸甲上片：左上受光，右下留暗
	draw_colored_polygon(PackedVector2Array([
		Vector2(17, 14), Vector2(23, 12), Vector2(31, 13), Vector2(34, 21),
		Vector2(29, 24), Vector2(24, 26), Vector2(19, 24), Vector2(14, 21)
	]), Color(hi.r, hi.g, hi.b, 0.40))
	# 领口 V
	draw_line(Vector2(20, 11), Vector2(24, 19), dark.darkened(0.22), 2.2)
	draw_line(Vector2(28, 11), Vector2(24, 19), dark.darkened(0.22), 2.2)
	# 袖窿
	draw_colored_polygon(PackedVector2Array([
		Vector2(11, 21), Vector2(16, 19), Vector2(17, 28), Vector2(13, 30)
	]), dark.darkened(0.12))
	draw_colored_polygon(PackedVector2Array([
		Vector2(37, 21), Vector2(32, 19), Vector2(31, 28), Vector2(35, 30)
	]), dark.darkened(0.12))
	# 腰线与下摆
	draw_line(Vector2(13, 30), Vector2(35, 30), dark, 2.2)
	draw_line(Vector2(12, 37), Vector2(36, 37), dark.lightened(0.12), 1.4)
	# 四颗铆钉：小尺寸下作为“甲片”的质感点
	for p in [Vector2(17, 19), Vector2(31, 19), Vector2(21, 33), Vector2(27, 33)]:
		draw_circle(p, 0.9, hi.darkened(0.10))
	draw_line(Vector2(18, 15), Vector2(25, 12), hi, 1.6)

func _armor_legs(main: Color, dark: Color, hi: Color) -> void:
	# 护腿：腰封 + 两条略外八的筒。只画两根竖条像暂停键，
	# 加腰封与膝片后，40 px 也能读成“绑在腿上的甲”。
	var waist := PackedVector2Array([
		Vector2(11, 10), Vector2(37, 10), Vector2(36, 17), Vector2(12, 17)
	])
	_shadow(waist, 0.24)
	draw_colored_polygon(waist, dark)
	draw_line(Vector2(12, 12), Vector2(36, 12), main.darkened(0.08), 1.0)
	_ink(waist, dark.darkened(0.32), 1.4)
	var l := PackedVector2Array([
		Vector2(12.5, 17), Vector2(22, 17), Vector2(21, 39), Vector2(13.5, 39)
	])
	var r := PackedVector2Array([
		Vector2(26, 17), Vector2(35.5, 17), Vector2(34.5, 39), Vector2(27, 39)
	])
	for leg in [l, r]:
		_shadow(leg, 0.22)
		draw_colored_polygon(leg, main)
		_ink(leg, dark.darkened(0.42), 1.5)
	# 膝片：四档材质共用的一块菱形护板，是“腿甲”和“裤子”的分界
	for cx in [17.5, 30.5]:
		var knee := PackedVector2Array([
			Vector2(cx, 21), Vector2(cx + 3.0, 25), Vector2(cx, 29), Vector2(cx - 3.0, 25)
		])
		draw_colored_polygon(knee, Color(hi.r, hi.g, hi.b, 0.46))
		_ink(knee, dark.darkened(0.28), 1.0)
	# 两道绑带 + 内侧高光
	for y in [33.0, 36.0]:
		draw_line(Vector2(12.8, y), Vector2(20.8, y + 0.3), dark, 1.5)
		draw_line(Vector2(27.2, y + 0.3), Vector2(35.2, y), dark, 1.5)
	draw_line(Vector2(14.6, 19), Vector2(15.2, 36), hi, 1.2)
	draw_line(Vector2(28.8, 19), Vector2(29.4, 36), hi, 1.2)

func _armor_feet(main: Color, dark: Color, hi: Color) -> void:
	# 鞋（feet 槽空位剪影）：两只正面靴，脚踝口 + 鞋头外扩，
	# 40 px 下与「腿甲两根直筒」能一眼分开。
	for sx in [0.0, 1.0]:
		var x0: float = 9.0 + sx * 17.0
		var boot := PackedVector2Array([
			Vector2(x0 + 1.5, 12), Vector2(x0 + 12.0, 12), Vector2(x0 + 12.0, 30),
			Vector2(x0 + 14.0, 31), Vector2(x0 + 13.5, 37), Vector2(x0 + 1.0, 37),
			Vector2(x0 + 1.0, 31), Vector2(x0 + 1.5, 30)
		])
		_shadow(boot, 0.24)
		draw_colored_polygon(boot, main)
		_ink(boot, dark.darkened(0.42), 1.5)
		# 踝口压箍 + 鞋底压条
		draw_line(Vector2(x0 + 2, 16), Vector2(x0 + 12, 16), dark, 2.2)
		draw_line(Vector2(x0 + 1.2, 34), Vector2(x0 + 13.4, 34), dark, 2.2)
		draw_line(Vector2(x0 + 4, 13), Vector2(x0 + 4.6, 32), hi, 1.2)

func _armor_shoulders(main: Color, dark: Color, hi: Color) -> void:
	# 护肩：横向颈轭 + 两片下挂肩垫。之前两块对称三角读成领结，
	# 现在用一条贯通的颈轭把左右连成“披在肩上的一层”。
	# 颈轭分左右两半，中间留一个 V 形颈窝；整条横杠会读成护目镜，
	# 有颈窝之后才明确是“扣在脖子两侧的肩甲”。
	var yoke_l := PackedVector2Array([
		Vector2(15, 11), Vector2(23, 11), Vector2(24, 16), Vector2(21, 18),
		Vector2(17, 18), Vector2(14, 15)
	])
	var yoke_r := PackedVector2Array([
		Vector2(33, 11), Vector2(25, 11), Vector2(24, 16), Vector2(27, 18),
		Vector2(31, 18), Vector2(34, 15)
	])
	for yk in [yoke_l, yoke_r]:
		_shadow(yk, 0.22)
		draw_colored_polygon(yk, dark)
		_ink(yk, dark.darkened(0.34), 1.4)
	draw_line(Vector2(16, 11.6), Vector2(22.4, 11.6), hi, 1.2)
	draw_line(Vector2(32, 11.6), Vector2(25.6, 11.6), hi, 1.2)
	var l := PackedVector2Array([
		Vector2(7, 20), Vector2(13, 15), Vector2(20, 16), Vector2(20, 24),
		Vector2(18, 31), Vector2(12, 36), Vector2(7, 34), Vector2(6, 27)
	])
	var r := PackedVector2Array([
		Vector2(41, 20), Vector2(35, 15), Vector2(28, 16), Vector2(28, 24),
		Vector2(30, 31), Vector2(36, 36), Vector2(41, 34), Vector2(42, 27)
	])
	for pad in [l, r]:
		_shadow(pad, 0.24)
		draw_colored_polygon(pad, main)
		_ink(pad, dark.darkened(0.42), 1.6)
	# 肩垫上片受光
	draw_colored_polygon(PackedVector2Array([
		Vector2(8, 21), Vector2(13, 17), Vector2(19, 18), Vector2(18, 24),
		Vector2(12, 28), Vector2(8, 27)
	]), Color(hi.r, hi.g, hi.b, 0.44))
	draw_colored_polygon(PackedVector2Array([
		Vector2(40, 21), Vector2(35, 17), Vector2(29, 18), Vector2(30, 24),
		Vector2(36, 28), Vector2(40, 27)
	]), Color(hi.r, hi.g, hi.b, 0.36))
	# 第二层甲片：一道横线把肩垫分成上下两片，读成“叠层护肩”
	draw_line(Vector2(8, 27), Vector2(18, 29), dark, 1.6)
	draw_line(Vector2(40, 27), Vector2(30, 29), dark, 1.6)
	# 下缘厚边与竖向系带
	draw_line(Vector2(7, 33), Vector2(12, 35.4), dark, 2.4)
	draw_line(Vector2(41, 33), Vector2(36, 35.4), dark, 2.4)
	draw_line(Vector2(17, 18), Vector2(16, 32), dark.darkened(0.18), 1.4)
	draw_line(Vector2(31, 18), Vector2(32, 32), dark.darkened(0.18), 1.4)
	draw_line(Vector2(8, 21), Vector2(13, 17), hi, 1.4)
	draw_line(Vector2(40, 21), Vector2(35, 17), hi, 1.4)

func _armor_arms(main: Color, dark: Color, hi: Color) -> void:
	# 护臂：一对前臂筒，从肘部（靠中）向腕部（外张）打开成 V。
	# 等宽双矩形在小尺寸会读成两把小梯子；八字张开才像两条手臂。
	var l := PackedVector2Array([
		Vector2(13.5, 13), Vector2(21, 14), Vector2(14.8, 39), Vector2(7, 37)
	])
	var r := PackedVector2Array([
		Vector2(34.5, 13), Vector2(27, 14), Vector2(33.2, 39), Vector2(41, 37)
	])
	for b in [l, r]:
		_shadow(b, 0.22)
		draw_colored_polygon(b, main)
		_ink(b, dark.darkened(0.42), 1.5)
	# 肘口与腕口各一道深色收口：两端有截面，筒形才像护臂而不是木条
	draw_line(Vector2(14.0, 13.6), Vector2(20.4, 14.6), dark, 2.2)
	draw_line(Vector2(34.0, 13.6), Vector2(27.6, 14.6), dark, 2.2)
	draw_line(Vector2(7.4, 36.2), Vector2(14.8, 38.2), dark, 2.6)
	draw_line(Vector2(33.2, 38.2), Vector2(40.6, 36.2), dark, 2.6)
	# 两道斜束带
	draw_line(Vector2(11.7, 20.4), Vector2(19.4, 21.0), dark, 2.2)
	draw_line(Vector2(9.1, 30.8), Vector2(16.8, 31.4), dark, 2.2)
	draw_line(Vector2(36.3, 20.4), Vector2(28.6, 21.0), dark, 2.2)
	draw_line(Vector2(38.9, 30.8), Vector2(31.2, 31.4), dark, 2.2)
	# 内侧高光：从肘口一路到腕口
	draw_line(Vector2(20.4, 15.5), Vector2(14.4, 37.5), hi, 1.3)
	draw_line(Vector2(27.6, 15.5), Vector2(33.6, 37.5), hi, 1.3)
	# 一颗束带扣
	draw_circle(Vector2(10.6, 21.0), 1.0, hi.darkened(0.10))
	draw_circle(Vector2(37.4, 21.0), 1.0, hi.darkened(0.10))

func _armor_belt(main: Color, dark: Color, hi: Color) -> void:
	# 腰带：微斜的厚带 + 方形带扣 + 右侧带孔 + 下方垂尾。
	# 只有一条横带时，40 px 下会和铁锭撞形；带扣与垂尾是它的身份证。
	var strap := PackedVector2Array([
		Vector2(8, 21), Vector2(40, 19), Vector2(40, 28), Vector2(8, 30)
	])
	_shadow(strap, 0.24)
	draw_colored_polygon(strap, main)
	_ink(strap, dark.darkened(0.42), 1.6)
	draw_line(Vector2(8.5, 22), Vector2(39.5, 20), hi, 1.3)
	draw_line(Vector2(8.5, 29), Vector2(39.5, 27.2), dark, 1.4)
	# 垂尾：从带扣下缘垂下来的一小截，给“腰带”一个方向
	var tail := PackedVector2Array([
		Vector2(13, 29.6), Vector2(19, 29.0), Vector2(20, 36), Vector2(14, 36.6)
	])
	_shadow(tail, 0.28)
	draw_colored_polygon(tail, main.darkened(0.16))
	_ink(tail, dark.darkened(0.30), 1.2)
	# 带扣
	var buckle := PackedVector2Array([
		Vector2(19, 19.5), Vector2(30, 18.6), Vector2(30, 29.2), Vector2(19, 29.8)
	])
	_shadow(buckle, 0.30)
	draw_colored_polygon(buckle, dark)
	_ink(buckle, dark.darkened(0.30), 1.3)
	draw_colored_polygon(PackedVector2Array([
		Vector2(21, 21.4), Vector2(28, 20.8), Vector2(28, 27.2), Vector2(21, 27.8)
	]), Color(hi.r, hi.g, hi.b, 0.36))
	draw_circle(Vector2(24.5, 24.3), 1.1, dark.darkened(0.25))
	# 带孔
	for x in [33.0, 35.5, 38.0]:
		draw_circle(Vector2(x, 24.2), 0.8, dark.darkened(0.30))
