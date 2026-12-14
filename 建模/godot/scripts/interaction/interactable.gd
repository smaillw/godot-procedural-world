# -*- coding: utf-8 -*-
## 可交互物基类 —— **接口预留，不含任何玩法逻辑**。
##
## 约定（将来的拾取/采集/开关都按这套走）：
##   1. 可交互节点挂本脚本（或继承本脚本的脚本），并加入 "interactable" 组；
##   2. 玩法只写在子类的 `_on_interact()` 里，父类负责信号、提示文本、聚焦状态；
##   3. 谁可以被交互由 `can_interact()` 决定（距离、道具、状态都放这里）；
##   4. 场景生成器（world_gen.gd）通过节点 meta 标记可交互物，本脚本不主动扫描世界。
##
## 目前工程里**没有任何节点挂它**，这是有意为之：只留接口。
class_name Interactable
extends Node3D

## 交互真正发生后发出（子类 _on_interact() 执行完）
signal interacted(actor: Node3D)
## 被准星指到 / 移开（将来给 UI 提示用）
signal focus_changed(focused: bool)

## 稳定标识：将来存档、任务、掉落表按它索引；留空表示不参与持久化
@export var interaction_id: StringName = &""
## 准星提示文本（将来 UI 显示；现在是数据，不渲染）
@export var prompt: String = "交互"
@export var enabled: bool = true
## 允许交互的最大距离（米）。交互器会用射线命中距离再判一次。
@export var max_distance: float = 3.0

func can_interact(_actor: Node3D) -> bool:
	return enabled

func get_prompt(_actor: Node3D) -> String:
	return prompt

## 交互器在目标切换时调用（幂等）
func focus_enter() -> void:
	focus_changed.emit(true)

func focus_exit() -> void:
	focus_changed.emit(false)

## 交互器按下交互键时调用；不要在子类里覆盖它，覆盖 _on_interact()
func interact(actor: Node3D) -> void:
	if not can_interact(actor):
		return
	_on_interact(actor)
	interacted.emit(actor)

## 玩法入口：子类实现
func _on_interact(_actor: Node3D) -> void:
	pass
