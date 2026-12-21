# -*- coding: utf-8 -*-
## 面板结构件（B 版）：八角切角 + 2px 铜框 + 1px 接缝 + 4×4 方铆（每 46px）
## + 左右不等长榫接刻痕 + 四角不对称花饰 + 96×96 群落纹理平铺。
## Godot 没有 clip-path：切角用 `_draw` 多边形填色 + 纹理层用 shader 在四角 discard，
## 视觉上与 HTML 的 45° 切角一致；纹理平铺用 repeat_enable 采样，透明度按 token 乘。
class_name UIPanelDeco
extends Control

var pal: Dictionary = {}
var cut := 16.0
var fill := true

var _fill_col := Color(0, 0, 0, 0)
var _frame := Color(1, 1, 1, 1)
var _line := Color(1, 1, 1, 0.5)
var _rivet := Color(1, 1, 1, 0.75)
var _tenon := Color(1, 1, 1, 0.6)
var _note := Color(1, 1, 1, 0.5)

const SHADER := """
shader_type canvas_item;
uniform sampler2D tex : repeat_enable;
uniform vec2 sz = vec2(300.0, 632.0);
uniform float cut = 16.0;
uniform float alpha = 0.06;
void fragment() {
	vec2 px = UV * sz;
	bool c1 = px.x + px.y < cut;
	bool c2 = (sz.x - px.x) + px.y < cut;
	bool c3 = px.x + (sz.y - px.y) < cut;
	bool c4 = (sz.x - px.x) + (sz.y - px.y) < cut;
	if (c1 || c2 || c3 || c4) {
		discard;
	}
	vec4 c = texture(tex, UV * sz / 96.0);
	COLOR = vec4(c.rgb, c.a * alpha);
}
"""

func setup(p: Dictionary, c := 16.0, do_fill := true) -> void:
	pal = p
	cut = c
	fill = do_fill
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fill_col = pal.get("panel2", Color(0, 0, 0, 0))
	_frame = pal.get("frame", Color.WHITE)
	_line = pal.get("frame_line", Color.WHITE)
	_rivet = Color(pal["frame"].r, pal["frame"].g, pal["frame"].b, 0.85)
	_tenon = Color(pal["frame_line"].r, pal["frame_line"].g, pal["frame_line"].b, 0.8)
	_note = Color(pal["ink"].r, pal["ink"].g, pal["ink"].b, 0.22)
	_add_tex()
	queue_redraw()

func _add_tex() -> void:
	var path := String(pal.get("tex", ""))
	if path == "" or not ResourceLoader.exists(path):
		return
	var sh := Shader.new()
	sh.code = SHADER
	var mat := ShaderMaterial.new()
	mat.shader = sh
	mat.set_shader_parameter("tex", load(path))
	mat.set_shader_parameter("sz", size)
	mat.set_shader_parameter("cut", cut)
	mat.set_shader_parameter("alpha", float(pal.get("tex_alpha", 0.06)))
	var cr := ColorRect.new()
	cr.position = Vector2.ZERO
	cr.size = size
	cr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cr.material = mat
	add_child(cr)

func _oct() -> PackedVector2Array:
	var w := size.x
	var h := size.y
	return PackedVector2Array([Vector2(cut, 0), Vector2(w - cut, 0), Vector2(w, cut),
		Vector2(w, h - cut), Vector2(w - cut, h), Vector2(cut, h), Vector2(0, h - cut),
		Vector2(0, cut)])

func _draw() -> void:
	var w := size.x
	var h := size.y
	var o := _oct()
	if fill:
		draw_colored_polygon(o, _fill_col)
	draw_polyline(o + PackedVector2Array([o[0]]), _frame, 2.0, true)
	# 接缝
	draw_line(Vector2(cut, 6), Vector2(w - cut, 6), _line, 0.6)
	draw_line(Vector2(cut, 7), Vector2(w - cut, 7), Color(_line.r, _line.g, _line.b, 0.1), 1.0)
	draw_line(Vector2(cut, h - 7), Vector2(w - cut, h - 7), _line, 0.6)
	# 方铆：上沿 y7、下沿 h-11，左右各留 12，间距 46
	var x := 12.0
	while x < w - 12.0:
		draw_rect(Rect2(x, 7, 4, 4), _rivet)
		draw_rect(Rect2(x, h - 11, 4, 4), _rivet)
		x += 46.0
	# 榫接刻痕：左 26%/61%，右 38%/72%，长度不等
	_tenon_at(5.0, 0.26, 0.016)
	_tenon_at(5.0, 0.61, 0.009)
	_tenon_at(w - 5.0, 0.38, 0.009)
	_tenon_at(w - 5.0, 0.72, 0.007)
	# 四角不对称：左上 / 右下主纹（阶梯 + 45° 线 + 菱形），右上 / 左下短刻痕
	_corner_main(Vector2(1, 1), 1.0)
	_corner_main(Vector2(w - 1, h - 1), -1.0)
	_corner_short(Vector2(w - 1, 1), 1.0)
	_corner_short(Vector2(1, h - 1), -1.0)

func _tenon_at(x: float, frac: float, span: float) -> void:
	var h := size.y
	draw_rect(Rect2(x - 1.0, h * frac, 2.0, h * span), _tenon)

func _corner_main(origin: Vector2, dir: float) -> void:
	var sx := 14.0 * dir
	var sy := 14.0 * dir
	draw_line(origin, origin + Vector2(sx * 2.6, 0), _line, 1.0)
	draw_line(origin + Vector2(0, 16 * dir), origin + Vector2(24 * dir, 16 * dir), _line, 1.0)
	draw_line(origin + Vector2(16 * dir, 0), origin + Vector2(16 * dir, 24 * dir), _line, 1.0)
	draw_line(origin + Vector2(20 * dir, 32 * dir), origin + Vector2(32 * dir, 20 * dir), _line, 1.0)
	draw_rect(Rect2(origin + Vector2(26 * dir - 3, 26 * dir - 3), Vector2(6, 6)), _note)

func _corner_short(origin: Vector2, dir: float) -> void:
	draw_line(origin + Vector2(-14 * dir, 0), origin + Vector2(-4 * dir, 0), _line, 1.0)
	draw_line(origin + Vector2(0, -14 * dir), origin + Vector2(0, -4 * dir), _line, 1.0)
