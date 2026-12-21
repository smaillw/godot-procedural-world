# -*- coding: utf-8 -*-
## 生成七套 96×96 可平铺群落纹理（一次性工具，产物进 assets/ui/tex/）。
## 画法：全透明底 + 白色笔画，透明度由页面按 token（6%–7.5%）乘；
## 笔画刻意留手工差（长短不一、错位起笔），平铺时首尾相接做 wrap 复制。
extends SceneTree

const S := 96
const OUT := "res://assets/ui/tex"

func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	_save("lake", _lake())
	_save("plain", _plain())
	_save("forest", _forest())
	_save("highland", _highland())
	_save("snow", _snow())
	_save("desert", _desert())
	_save("mine", _mine())
	print("TEX_DONE 7")
	quit(0)

func _save(name: String, img: Image) -> void:
	var p := "%s/tex_%s.png" % [OUT, name]
	var err := img.save_png(p)
	print("TEX %s err=%d" % [p, err])

func _new() -> Image:
	var img := Image.create(S, S, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	return img

## 平铺安全的画线：越界部分按 ±96 回卷再画一遍。
func _line(img: Image, x0: float, y0: float, x1: float, y1: float, a := 1.0) -> void:
	for ox in [0, -S, S]:
		for oy in [0, -S, S]:
			_line_raw(img, x0 + ox, y0 + oy, x1 + ox, y1 + oy, a)

func _line_raw(img: Image, x0: float, y0: float, x1: float, y1: float, a: float) -> void:
	var n := int(maxf(absf(x1 - x0), absf(y1 - y0))) + 1
	for i in n + 1:
		var t := float(i) / float(maxi(1, n))
		var x := int(round(x0 + (x1 - x0) * t))
		var y := int(round(y0 + (y1 - y0) * t))
		if x >= 0 and y >= 0 and x < S and y < S:
			var c := img.get_pixel(x, y)
			img.set_pixel(x, y, Color(1, 1, 1, maxf(c.a, a)))

func _dot(img: Image, x: int, y: int, a := 1.0) -> void:
	if x >= 0 and y >= 0 and x < S and y < S:
		var c := img.get_pixel(x, y)
		img.set_pixel(x, y, Color(1, 1, 1, maxf(c.a, a)))

## 湖：细水波横划，长短交错
func _lake() -> Image:
	var img := _new()
	var rows: Array[int] = []
	for i in 9:
		rows.append(8 + i * 10 + (i % 3) * 2)
	for r in rows:
		var x := (r * 7) % 18
		while x < S:
			var w := 10 + ((x + r) % 14)
			var y := float(r) + sin(float(x) * 0.35) * 1.5
			_line(img, x, y, x + w, y, 1.0)
			x += w + 12
	return img

## 草原：草茎短划，三根一簇
func _plain() -> Image:
	var img := _new()
	var pts := [[6, 22], [28, 10], [50, 30], [72, 16], [88, 40], [16, 58], [40, 70],
		[62, 54], [84, 74], [8, 86], [34, 40], [56, 84]]
	for p in pts:
		var x: float = p[0]
		var y: float = p[1]
		_line(img, x, y, x - 3, y - 9, 1.0)
		_line(img, x + 1, y, x + 2, y - 11, 1.0)
		_line(img, x + 2, y, x + 6, y - 7, 0.9)
	return img

## 密林：木纹竖线 + 叶脉短枝
func _forest() -> Image:
	var img := _new()
	for i in 8:
		var x := 6 + i * 12 + (i % 2) * 3
		var y := 0.0
		while y < S:
			var h := 14 + ((i * 5 + int(y)) % 18)
			_line(img, x + sin(y * 0.12) * 1.2, y, x + sin((y + h) * 0.12) * 1.2, y + h, 0.9)
			y += h + 6
	for p in [[20, 26], [56, 12], [38, 62], [82, 40], [12, 78], [68, 82]]:
		_line(img, p[0], p[1], p[0] + 7, p[1] - 5, 0.9)
		_line(img, p[0] + 7, p[1] - 5, p[0] + 12, p[1] - 3, 0.7)
	return img

## 高山：石片拼缝，斜折线
func _highland() -> Image:
	var img := _new()
	var seams := [[0, 18, 26, 12, 48, 20, 74, 14, 96, 22],
		[0, 46, 22, 40, 44, 50, 70, 42, 96, 48],
		[0, 74, 28, 68, 52, 78, 78, 70, 96, 76]]
	for s in seams:
		for i in range(0, s.size() - 2, 2):
			_line(img, float(s[i]), float(s[i + 1]), float(s[i + 2]), float(s[i + 3]), 1.0)
	for v in [[18, 18, 22, 40], [52, 20, 44, 50], [76, 14, 70, 42], [30, 50, 28, 68],
			[62, 50, 52, 78], [86, 48, 78, 70]]:
		_line(img, float(v[0]), float(v[1]), float(v[2]), float(v[3]), 0.8)
	return img

## 雪线：细雪粒 + 六向冰晶
func _snow() -> Image:
	var img := _new()
	var flakes := [[14, 14], [46, 8], [78, 20], [24, 40], [58, 46], [88, 54], [10, 68],
		[40, 76], [70, 70], [30, 90], [62, 92], [90, 84]]
	for f in flakes:
		var x: float = f[0]
		var y: float = f[1]
		_line(img, x - 3, y, x + 3, y, 0.9)
		_line(img, x, y - 3, x, y + 3, 0.9)
		_line(img, x - 2, y - 2, x + 2, y + 2, 0.7)
		_line(img, x - 2, y + 2, x + 2, y - 2, 0.7)
	for d in [[12, 52], [82, 34], [54, 62], [36, 22]]:
		_dot(img, d[0], d[1], 0.8)
	return img

## 沙漠：错位短划 + 沙粒
func _desert() -> Image:
	var img := _new()
	for row in 6:
		var y := 8 + row * 15
		var x := (row % 2) * 9
		while x < S:
			var w := 9 + ((row * 3 + x) % 12)
			_line(img, x, y, x + w, y, 0.9)
			x += w + 10
	for d in [[20, 30], [68, 22], [44, 68], [88, 58], [16, 84]]:
		_dot(img, d[0], d[1], 0.7)
	return img

## 矿区：裂纹折线 + 碎屑点
func _mine() -> Image:
	var img := _new()
	var cracks := [[0, 20, 18, 26, 14, 42, 30, 50],
		[60, 0, 66, 16, 58, 30, 70, 44, 64, 60],
		[20, 62, 34, 70, 30, 84, 44, 96],
		[92, 24, 84, 34, 90, 48, 80, 56],
		[42, 8, 50, 14, 46, 26]]
	for c in cracks:
		for i in range(0, c.size() - 2, 2):
			_line(img, float(c[i]), float(c[i + 1]), float(c[i + 2]), float(c[i + 3]), 1.0)
	for d in [[12, 46], [52, 34], [76, 66], [26, 88], [58, 78], [86, 12]]:
		_dot(img, d[0], d[1], 0.8)
	return img
