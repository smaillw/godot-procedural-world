# -*- coding: utf-8 -*-
## 棚屋：把「有屋顶」从文案变成系统事实。
##
## 这里不实现睡眠/跳时间（day_night 没有跳时接口，硬做会造出半个系统）；
## 只做 P0 能闭合的两件事：
##   1. 进 `shelter` 组：survival._tick_warmth() 按 SHELTER_RADIUS 识别屋檐，
##      夜/雨体温流失压到 1/4；quest 的 t6 也用同一个组判「在屋顶下过夜」。
##   2. 给一个真实提示，不再让玩家对着模型按 E 猜。
##
## 组和距离判定是 P0 的最小闭环；以后要做「睡眠到天亮」，只需在这里加
## `sleep()`，不用改 survival/quest 的判定口径。
extends Node3D

## interactor 用 `get("max_distance")` 读作用距离；这里给一个和棚屋体量匹配的值。
var max_distance := 4.0

func _ready() -> void:
	add_to_group(&"shelter")
	add_to_group(&"interactable")
	max_distance = 4.0

func get_prompt(_actor: Node3D) -> String:
	return "棚屋 · 屋檐下可保温"

func _on_interact(_actor: Node3D) -> void:
	var hud := get_tree().get_first_node_in_group(&"hud")
	if hud != null and hud.has_method("notice"):
		hud.call("notice", "棚屋挡住了夜风：站在屋檐下，体温流失会明显变慢")
