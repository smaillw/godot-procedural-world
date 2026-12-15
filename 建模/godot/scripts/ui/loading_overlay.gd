# -*- coding: utf-8 -*-
## 世界生成遮罩：真实进度条 + 阶段/详情，生成完成后自动隐藏。
##
## 读 world_gen 暴露的只读字段：generation_stage / generation_progress /
## generation_detail / generation_done。世界生成中才出现；首页与工具模式都不挡。
##
## 通过 GameFlow 判断「现在是否在生成」：
##   · 正常启动：BOOT/HOME 时遮罩不建，state=GENERATING 才建；
##   · 返回首页再创建世界：同一个 autoload 复用，_reset() 后重建，不会留在上一轮。
## 工具模式（headless / 任意命令行 user args）保持旧行为：完全不建，避免污染截图。
extends CanvasLayer

const UITheme = preload("res://scripts/ui/ui_theme.gd")

const BG_COLOR := Color(0.929, 0.898, 0.824, 1.0)
const TEXT_COLOR := Color(0.145, 0.118, 0.082, 1.0)
const DIM_COLOR := Color(0.435, 0.384, 0.294, 1.0)
const BAR_SIZE := Vector2(380, 8)
## 没有 world_gen 时的兜底等待（只对没有 GameFlow 的旧场景生效）
const GIVE_UP_S := 12.0
const MAX_WAIT_S := 90.0

var _flow: Node
var _title: Label
var _hint: Label
var _bar: ProgressBar
var _t := 0.0
var _done := false
var _built := false


func _ready() -> void:
	layer = 128
	_flow = get_node_or_null("/root/GameFlow")
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().is_empty():
		set_process(false)
		return
	# 没有 GameFlow 的老路径（理论兜底）：照旧立即建遮罩，12 s 内没世界就放弃。
	if _flow == null:
		_build()
	# 有 GameFlow：先不建，等它在 _process 里把 state 推到 GENERATING。


func _build() -> void:
	_built = true
	var bg := ColorRect.new()
	bg.color = BG_COLOR
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 12)
	center.add_child(box)

	_title = Label.new()
	_title.text = "正在生成世界…"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.add_theme_font_size_override("font_size", 26)
	_title.add_theme_color_override("font_color", TEXT_COLOR)
	box.add_child(_title)

	var wrap := CenterContainer.new()
	wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(wrap)

	_bar = ProgressBar.new()
	_bar.min_value = 0.0
	_bar.max_value = 1.0
	_bar.value = 0.0
	_bar.show_percentage = false
	_bar.custom_minimum_size = BAR_SIZE
	_bar.add_theme_stylebox_override("background", UITheme.track_style())
	_bar.add_theme_stylebox_override("fill",
			UITheme.flat(UITheme.GOLD, Color(0, 0, 0, 0), 3, 0))
	wrap.add_child(_bar)

	_hint = Label.new()
	_hint.text = ""
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.add_theme_font_size_override("font_size", 15)
	_hint.add_theme_color_override("font_color", DIM_COLOR)
	box.add_child(_hint)


func _process(delta: float) -> void:
	_t += delta
	# 有 GameFlow 时由它决定何时生成；工具模式在 _ready 已经关掉 process。
	if _flow != null:
		if not bool(_flow.call("is_generating")):
			if _built:
				_finish()
			# 离开生成态（首页/游玩）后清零：下一轮生成不会继承上一轮的等待时长。
			_t = 0.0
			return
		if _done:
			_reset()
		if not _built:
			_build()
	elif not _built:
		_build()

	var wg := get_tree().get_first_node_in_group(&"world_gen")
	if wg == null:
		# 新场景还没起来（换场景的中间帧）：等它。
		if _flow == null and _t > GIVE_UP_S:
			_finish()
		return
	if bool(wg.get("generation_done")):
		_finish()
		return
	if _t > MAX_WAIT_S:
		_finish()
		return

	var prog := clampf(float(wg.get("generation_progress")), 0.0, 1.0)
	var stage := String(wg.get("generation_stage"))
	var detail := String(wg.get("generation_detail"))
	_title.text = "正在生成世界… %d%%" % int(prog * 100.0)
	_bar.value = prog
	_hint.text = stage if detail.is_empty() else "%s · %s" % [stage, detail]


func _reset() -> void:
	_done = false
	_built = false
	_t = 0.0
	for c in get_children():
		remove_child(c)
		c.queue_free()
	visible = true


func _finish() -> void:
	if _done:
		return
	_done = true
	visible = false
	for c in get_children():
		remove_child(c)
		c.queue_free()
	if _flow == null:
		set_process(false)
