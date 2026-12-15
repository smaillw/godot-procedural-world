# -*- coding: utf-8 -*-
## 界面装置图标：2 px 线性、24 基准、28–32 px 显示。
##
## 为什么自绘而不是继续用 stat3d 的立体小图：
##   立体小图在浅纸上会和物品缩略图抢重量 —— 一个是画出来的装置符号，
##   一个是场景资产的缩略图，两者都用彩色实体，界面就读不出「哪个能点」。
##   界面装置统一成一道墨线，物品仍然保留缩略图，层级立刻分开。
##
## 只做界面需要的几枚：生命 / 饱食 / 水分 / 体温 / 背包 / 关闭 / 展开。
## 纯 Control + _draw，无贴图依赖，headless 下也能画。
class_name UIGlyph
extends Control

const KIND_HEART := "heart"
const KIND_FOOD := "food"
const KIND_WATER := "water"
const KIND_THERMO := "thermo"
const KIND_BAG := "bag"
const KIND_CLOSE := "close"
const KIND_CHEVRON := "chevron"

var kind := KIND_HEART
var color := Color(0.290, 0.247, 0.184, 1.0)
var stroke := 2.0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	queue_redraw()

func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		queue_redraw()

func setup(k: String, c: Color = Color(0.290, 0.247, 0.184, 1.0)) -> void:
	kind = k
	color = c
	queue_redraw()

func _draw() -> void:
	# 统一 24×24 设计格，按实际控件尺寸等比缩放；线宽固定在 2 px（缩放后仍 ≥1.6）。
	var s := minf(size.x, size.y) / 24.0
	var o := (size - Vector2(24, 24) * s) * 0.5
	var w := maxf(stroke * s, 1.4)
	match kind:
		KIND_HEART:
			_heart(o, s, w)
		KIND_FOOD:
			_food(o, s, w)
		KIND_WATER:
			_water(o, s, w)
		KIND_THERMO:
			_thermo(o, s, w)
		KIND_BAG:
			_bag(o, s, w)
		KIND_CLOSE:
			_close(o, s, w)
		KIND_CHEVRON:
			_chevron(o, s, w)

func _p(o: Vector2, s: float, pts: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in pts:
		out.append(o + (p as Vector2) * s)
	return out

func _line(o: Vector2, s: float, pts: Array, w: float, closed := false) -> void:
	var arr := _p(o, s, pts)
	if closed:
		arr.append(arr[0])
	draw_polyline(arr, color, w, true)

func _heart(o: Vector2, s: float, w: float) -> void:
	# 经典心形参数曲线，缩到 24 格内，闭合描边。
	var pts := PackedVector2Array()
	for i in range(41):
		var t := TAU * float(i) / 40.0
		var x := 16.0 * pow(sin(t), 3.0)
		var y := 13.0 * cos(t) - 5.0 * cos(2.0 * t) - 2.0 * cos(3.0 * t) - cos(4.0 * t)
		pts.append(o + (Vector2(12.0 + x * 0.62, 11.0 - y * 0.62)) * s)
	draw_polyline(pts, color, w, true)

func _water(o: Vector2, s: float, w: float) -> void:
	# 水滴：下半圆 + 两条斜边收成尖，比多边形更像一滴水。
	var c := o + Vector2(12, 15) * s
	draw_arc(c, 5.6 * s, -0.43, 3.57, 24, color, w, true)
	_line(o, s, [Vector2(6.5, 12.9), Vector2(12, 3), Vector2(17.5, 12.9)], w)

func _food(o: Vector2, s: float, w: float) -> void:
	# 鸡腿：一块圆肉 + 一根骨头，骨头末端一枚小圆。
	draw_arc(o + Vector2(9.5, 14.0) * s, 5.2 * s, 0.0, TAU, 24, color, w, true)
	_line(o, s, [Vector2(13.2, 10.6), Vector2(18.4, 5.8)], w)
	draw_arc(o + Vector2(19.0, 5.2) * s, 1.7 * s, 0.0, TAU, 12, color, w, true)

func _thermo(o: Vector2, s: float, w: float) -> void:
	# 温度计：双线管 + 圆球 + 两道刻度。
	draw_arc(o + Vector2(12, 18.2) * s, 3.2 * s, 0.0, TAU, 20, color, w, true)
	_line(o, s, [Vector2(10.6, 18.0), Vector2(10.6, 6.0)], w)
	_line(o, s, [Vector2(13.4, 18.0), Vector2(13.4, 6.0)], w)
	draw_arc(o + Vector2(12, 6.0) * s, 1.4 * s, PI, TAU, 8, color, w, true)
	_line(o, s, [Vector2(15.2, 8.5), Vector2(17.4, 8.5)], w)
	_line(o, s, [Vector2(15.2, 12.5), Vector2(17.4, 12.5)], w)

func _bag(o: Vector2, s: float, w: float) -> void:
	# 行囊：方袋 + 上盖 + 提手。三个部件都是 2 px 线，不填色。
	_line(o, s, [Vector2(5, 9), Vector2(19, 9), Vector2(20, 20), Vector2(4, 20)], w, true)
	_line(o, s, [Vector2(5, 11), Vector2(19, 11)], w)
	draw_arc(o + Vector2(12, 8.5) * s, 4.2 * s, PI, TAU, 16, color, w, true)

func _close(o: Vector2, s: float, w: float) -> void:
	_line(o, s, [Vector2(7, 7), Vector2(17, 17)], w)
	_line(o, s, [Vector2(17, 7), Vector2(7, 17)], w)

func _chevron(o: Vector2, s: float, w: float) -> void:
	_line(o, s, [Vector2(7, 10), Vector2(12, 15), Vector2(17, 10)], w)
