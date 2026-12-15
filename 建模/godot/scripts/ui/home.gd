# -*- coding: utf-8 -*-
## 首页：创建世界 / 继续游戏 / 退出。
##
## 只做展示与转发，真正的状态迁移全在 GameFlow：
##   · 创建世界 = GameFlow.start_new_world(随机种子)
##   · 继续游戏 = GameFlow.continue_game(最近存档槽位)
## 「继续游戏」的可用性与副标题来自 save_system 的静态 peek/list（只读 JSON，
## 不依赖世界里是否存在 SaveSystem 节点）。
extends Control

const UITheme = preload("res://scripts/ui/ui_theme.gd")
const SAVE_SCRIPT = preload("res://scripts/save_system.gd")

const BTN_SIZE := Vector2(360, 56)

var _flow: Node
var _continue_btn: Button
var _continue_info: Label
var _save_slot := -1


func _ready() -> void:
	_flow = get_node_or_null("/root/GameFlow")
	if _flow != null and bool(_flow.call("will_skip_home")):
		# 工具/直进模式：GameFlow 会立刻换到世界，首页不建 UI 免得闪一下。
		return
	_build()
	_refresh_saves()


func _build() -> void:
	var bg := ColorRect.new()
	bg.color = UITheme.PAPER
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	var grain := UITheme.add_grain(self, Rect2(Vector2.ZERO, Vector2(1600, 900)),
			UITheme.GRAIN_ALPHA)
	grain.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 16)
	center.add_child(box)

	# 标题区：一道黄铜短线 + 主标题 + 一行副题。纸墨页不画外框。
	var brass := ColorRect.new()
	brass.color = UITheme.BRASS
	brass.custom_minimum_size = Vector2(48, 2)
	brass.size = Vector2(48, 2)
	box.add_child(brass)

	var title := UITheme.make_label("荒原生存", 44, UITheme.INK)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)

	var sub := UITheme.make_label("采集 · 建造 · 在季节里活下去", UITheme.FS_SMALL, UITheme.INK_MUTED)
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(sub)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 24)
	box.add_child(gap)

	var create_btn := _make_menu_button("创建世界", true)
	create_btn.pressed.connect(_on_create)
	box.add_child(create_btn)

	_continue_btn = _make_menu_button("继续游戏", false)
	_continue_btn.pressed.connect(_on_continue)
	box.add_child(_continue_btn)

	_continue_info = UITheme.make_label("", UITheme.FS_TINY, UITheme.INK_FAINT)
	_continue_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_continue_info)

	var gap2 := Control.new()
	gap2.custom_minimum_size = Vector2(0, 8)
	box.add_child(gap2)

	var quit_btn := _make_menu_button("退出游戏", false)
	quit_btn.pressed.connect(_on_quit)
	box.add_child(quit_btn)


## 菜单按钮：浅纸卡 + 墨字。主按钮左侧一道 3 px 黄铜，次按钮只留纸边。
func _make_menu_button(text: String, primary: bool) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = BTN_SIZE
	b.size = BTN_SIZE
	b.add_theme_font_size_override("font_size", UITheme.FS_EMPH if primary else UITheme.FS_BODY)
	b.add_theme_color_override("font_color", UITheme.INK if primary else UITheme.INK_SOFT)
	b.add_theme_color_override("font_hover_color", UITheme.INK)
	b.add_theme_color_override("font_pressed_color", UITheme.BRASS)
	b.add_theme_color_override("font_disabled_color", UITheme.DISABLED_TEXT)
	b.add_theme_color_override("font_outline_color", UITheme.OUTLINE)
	b.add_theme_constant_override("outline_size", 0)
	var normal := UITheme.flat(UITheme.PAPER_2, UITheme.CARD_EDGE)
	if primary:
		normal.border_width_left = 3
		normal.border_color = UITheme.BRASS
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover",
			UITheme.flat(UITheme.HOVER_BG, UITheme.BRASS))
	b.add_theme_stylebox_override("pressed",
			UITheme.flat(UITheme.PRESS_BG, UITheme.BRASS))
	b.add_theme_stylebox_override("disabled",
			UITheme.flat(UITheme.DISABLED_BG, UITheme.DISABLED_EDGE))
	return b


func _refresh_saves() -> void:
	var saves: Array = SAVE_SCRIPT.list_saves()
	_save_slot = -1
	if saves.is_empty():
		_continue_btn.disabled = true
		_continue_info.text = "暂无存档"
		return
	# 取最近一次存档（saved_at 最大；同刻取槽位大的）
	var best: Dictionary = saves[0]
	for e in saves:
		var d: Dictionary = e
		if int(d.get("saved_at", 0)) >= int(best.get("saved_at", 0)):
			best = d
	_save_slot = int(best.get("slot", 0))
	_continue_btn.disabled = not bool(best.get("compatible", false))
	if not bool(best.get("compatible", false)):
		_continue_info.text = "存档版本不符，无法继续"
		return
	_continue_info.text = "槽位 %d · 第 %d 天 · %s" % [
		_save_slot, int(best.get("day", 1)), _format_time(int(best.get("saved_at", 0)))]


func _format_time(unix: int) -> String:
	if unix <= 0:
		return "—"
	var d := Time.get_datetime_dict_from_unix_time(unix)
	return "%04d-%02d-%02d %02d:%02d" % [
		int(d.get("year", 0)), int(d.get("month", 0)), int(d.get("day", 0)),
		int(d.get("hour", 0)), int(d.get("minute", 0))]


func _on_create() -> void:
	if _flow == null:
		return
	# 随机种子由流程层交给 world_gen；用引擎 rng 而不是固定值，
	# 否则每次「创建世界」都会落回同一个默认世界。
	# 取 31 位：与 world_gen 既有 SEED 的取值域一致，避免超出 32 位种子缓存的假设。
	_flow.call("start_new_world", randi() % 2147483647)


func _on_continue() -> void:
	if _flow == null or _save_slot < 0:
		return
	if not bool(_flow.call("continue_game", _save_slot)):
		_refresh_saves()


func _on_quit() -> void:
	get_tree().quit()
