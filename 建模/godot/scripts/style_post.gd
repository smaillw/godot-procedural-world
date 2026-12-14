# -*- coding: utf-8 -*-
## P0 成像层：纸纹 + 色阶 + 冷暖分离。
##
## 为什么放在 CanvasLayer 0：
##   3D 先画，CanvasLayer 0 后画，HUD（默认 layer 1）和菜单（layer 20）在它上面，
##   所以后期只作用于场景，不影响 UI。
##
## 为什么 headless 直接退出：
##   无头测试用 dummy 渲染器，不需要也不应该创建全屏 ColorRect；
##   否则 test_save_roundtrip 之类的逻辑测试会多一条渲染路径。
##
## 参数都在检查器里；world.tscn 里挂节点即可，默认值就是 P0 首版。
extends CanvasLayer

@export var enabled: bool = true
## 明度色阶数。24 级的台阶比云面梯度还粗，只能靠抖动去糊，抖出来就是满屏颗粒；
## 64 级台阶细到看不见，抖动可以降到 0.20，颗粒与色带一起消失（2026-12-12）。
@export_range(2.0, 128.0, 1.0) var levels: float = 64.0
## 色阶量化前的抖动强度。0 = 旧行为（会出现闭合等高线），1 = 满幅。
@export_range(0.0, 1.0, 0.01) var dither: float = 0.20
## 逐像素细纸纹。0 = 关（默认）。要纸感时调到 0.015 左右。
@export_range(0.0, 0.08, 0.001) var paper_strength: float = 0.0
@export_range(0.5, 4.0, 0.1) var paper_scale: float = 1.0
## 低频纤维/水渍。0 = 关（默认）。要纸感时调到 0.02 左右。
@export_range(0.0, 0.10, 0.001) var fiber_strength: float = 0.0
@export_range(0.80, 1.40, 0.01) var contrast: float = 1.03
@export_range(0.50, 1.20, 0.01) var saturation: float = 0.90
@export_range(-0.06, 0.02, 0.001) var green_hue_shift: float = -0.025
@export_range(0.80, 1.40, 0.01) var gamma: float = 1.20
@export var shadow_tint: Color = Color(0.95, 1.01, 0.91)
@export var highlight_tint: Color = Color(1.05, 1.02, 0.97)
@export_range(0.0, 0.30, 0.01) var vignette: float = 0.03

var _rect: ColorRect
var _mat: ShaderMaterial


func _ready() -> void:
	if DisplayServer.get_name() == "headless":
		queue_free()
		return
	layer = 0
	_mat = ShaderMaterial.new()
	_mat.shader = preload("res://shaders/style_post.gdshader")
	_rect = ColorRect.new()
	_rect.name = "StylePostRect"
	_rect.color = Color(1, 1, 1, 1)
	_rect.material = _mat
	# 不能挡输入：HUD/菜单的点击必须穿过这一层。
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_rect)
	_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_apply()
	visible = enabled


func _apply() -> void:
	if _mat == null:
		return
	_mat.set_shader_parameter("levels", levels)
	_mat.set_shader_parameter("dither", dither)
	_mat.set_shader_parameter("paper_strength", paper_strength)
	_mat.set_shader_parameter("paper_scale", paper_scale)
	_mat.set_shader_parameter("fiber_strength", fiber_strength)
	_mat.set_shader_parameter("contrast", contrast)
	_mat.set_shader_parameter("saturation", saturation)
	_mat.set_shader_parameter("green_hue_shift", green_hue_shift)
	_mat.set_shader_parameter("gamma", gamma)
	_mat.set_shader_parameter("shadow_tint", _vec3(shadow_tint))
	_mat.set_shader_parameter("highlight_tint", _vec3(highlight_tint))
	_mat.set_shader_parameter("vignette", vignette)


func _vec3(c: Color) -> Vector3:
	return Vector3(c.r, c.g, c.b)


func set_enabled(on: bool) -> void:
	enabled = on
	visible = on


## 供截图脚本/调试用：运行时改一个参数并立即生效。
func set_param(key: String, value: Variant) -> void:
	if _mat == null:
		return
	_mat.set_shader_parameter(key, value)
