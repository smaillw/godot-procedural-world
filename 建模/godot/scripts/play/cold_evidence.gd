# -*- coding: utf-8 -*-
## 冷地物证：靠近就记一笔，不弹文本、不推进「真相」。
## world_gen 把它挂在熔融玻璃/旧管道子节点上；玩家看不出这是任务。

extends Node3D

const RADIUS := 8.0
const SCAN := 0.8

var evidence_id: String = "cold_unknown"
var _t := 0.0

func _ready() -> void:
	add_to_group(&"cold_evidence")
	_t = randf() * SCAN

func _process(delta: float) -> void:
	_t -= delta
	if _t > 0.0:
		return
	_t = SCAN
	var p := get_tree().get_first_node_in_group(&"player") as Node3D
	if p == null:
		return
	if global_position.distance_to(p.global_position) > RADIUS:
		return
	var ws := get_tree().get_first_node_in_group(&"world_state")
	if ws != null and ws.has_method("mark_evidence"):
		ws.call("mark_evidence", evidence_id)
