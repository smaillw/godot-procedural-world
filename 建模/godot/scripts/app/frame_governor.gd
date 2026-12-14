# -*- coding: utf-8 -*-
## 帧率与 CPU 占用守门 —— 只改"跑多快"，不改任何玩法与生成结果。
##
## 为什么需要：project.godot 原先没设 max_fps，也没显式写 vsync，高刷屏上游戏会跑满
## 显示器刷新率，CPU 被无谓地吃满。这里做三件事：
##   1) 前台限帧（默认 60，可 --max-fps=N 覆盖，0 = 不限）；
##   2) 窗口失焦降到 10 fps，并开 low_processor_usage_mode；
##   3) 关掉物理步进堆积（一次卡顿最多补 4 步，避免越卡越算）。
##
## 工具模式不生效：headless / --script（测试与截图脚本）保持引擎默认，
## 否则 13 个按帧等待的测试会在 60 fps 上限下变成实时跑，大幅变慢。
extends Node

## 前台帧率上限（默认值与 project.godot 的 application/run/max_fps 一致）
const DEFAULT_CAP := 60
## 失焦后的帧率上限。只是"别在后台空转"，不暂停模拟。
const BG_CAP := 10
## 失焦通知的数值：WM_WINDOW_FOCUS_OUT / APPLICATION_FOCUS_OUT（Godot 4）
const FOCUS_OUT_IDS := [1005, 2017]
const FOCUS_IN_IDS := [1004, 2016]

var _cap := DEFAULT_CAP
var _focused := true
var _tool_mode := false
## 世界生成中不限帧：区块流水线是靠 process_frame 让帧做的，
## 一旦在这里限 60，生成会被帧率直接拖慢（实测出生区块 1.5 s → 14.8 s）。
## 生成结束（world_gen.generation_done）后才恢复前台上限。
var _loading := true
var _poll := 0.0


func _ready() -> void:
	# 工具模式：无头运行或 --script（测试/截图）不碰帧率。
	var all_args := OS.get_cmdline_args()
	_tool_mode = DisplayServer.get_name() == "headless" \
			or "--script" in all_args or "-s" in all_args
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--max-fps="):
			_cap = maxi(0, int(a.substr(10)))
	if _tool_mode:
		Engine.max_fps = 0
		Engine.max_physics_steps_per_frame = 8
		print("[perf] tool_mode=1（headless/--script），不限帧")
		return
	Engine.max_fps = 0  # 先不限帧：世界生成期不能被帧率拖慢
	Engine.max_physics_steps_per_frame = 4
	# vsync 由 project.godot 的 display/window/vsync/vsync_mode 管；这里补一次运行时兜底，
	# 确保命令行改过设置时仍然同步。
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
	set_process(true)
	print("[perf] max_fps=%d bg_fps=%d vsync=on" % [_cap, BG_CAP])


func _process(delta: float) -> void:
	if _tool_mode or not _focused:
		return
	_poll += delta
	if _poll < 0.2:
		return
	_poll = 0.0
	var wg := get_tree().get_first_node_in_group(&"world_gen")
	var loading := wg == null or not bool(wg.get("generation_done"))
	if loading != _loading:
		_loading = loading
		_apply_fps()
		print("[perf] loading=%d max_fps=%d" % [int(loading), Engine.max_fps])


func _apply_fps() -> void:
	if not _focused:
		Engine.max_fps = mini(_cap, BG_CAP) if _cap > 0 else BG_CAP
		OS.low_processor_usage_mode = true
		return
	# 生成期不限帧，生成结束后回到前台上限。
	Engine.max_fps = 0 if _loading else _cap
	OS.low_processor_usage_mode = false


func _notification(what: int) -> void:
	if _tool_mode:
		return
	if what in FOCUS_OUT_IDS:
		_apply_focus(false)
	elif what in FOCUS_IN_IDS:
		_apply_focus(true)


func _apply_focus(focused: bool) -> void:
	if focused == _focused:
		return
	_focused = focused
	_apply_fps()
	print("[perf] focus=%s max_fps=%d" % [str(focused), Engine.max_fps])
