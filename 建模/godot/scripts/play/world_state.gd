# -*- coding: utf-8 -*-
## 世界状态：无终局沙盒的「慢变量」存档。
##
## 只存：已走过的 zone、已见的物证、玩家计数、世界天数。
## 不存：生物、逐棵树、结局字段。读档后世界继续跑，没有 credits。
##
## save_system 按 group "world_state" 发现本节点；没有本节点时旧存档照常读。

extends Node

var visited_zones: Dictionary = {}
var evidence: Dictionary = {}
var counters: Dictionary = {}
var time_days: float = 0.0

var _dn: Node = null
var _scan_t := 0.0
var _last_days := -1.0

func _ready() -> void:
	add_to_group(&"world_state")

func _process(delta: float) -> void:
	_scan_t -= delta
	if _dn == null and _scan_t <= 0.0:
		_scan_t = 0.5
		_dn = get_tree().get_first_node_in_group(&"day_night")
	if _dn != null and "days" in _dn:
		var d := float(_dn.get("days"))
		if d != _last_days:
			time_days = d
			_last_days = d

## 进入一个 zone：只记第一次，供后面的残迹/物证系统读。
func mark_zone(id: String) -> void:
	if id.is_empty() or id == "neutral":
		return
	if not visited_zones.has(id):
		visited_zones[id] = true

## 看见一个物证：不弹文本、不加任务进度，只写状态。
func mark_evidence(id: String) -> void:
	if id.is_empty():
		return
	if not evidence.has(id):
		evidence[id] = true

func bump(key: String, n: int = 1) -> void:
	if key.is_empty():
		return
	counters[key] = int(counters.get(key, 0)) + n

func count(key: String) -> int:
	return int(counters.get(key, 0))

func has_evidence(id: String) -> bool:
	return bool(evidence.get(id, false))

func save_state() -> Dictionary:
	return {
		"visited_zones": visited_zones.duplicate(),
		"evidence": evidence.duplicate(),
		"counters": counters.duplicate(),
		"time_days": time_days,
	}

func load_state(d: Dictionary) -> void:
	visited_zones = (d.get("visited_zones", {}) as Dictionary).duplicate()
	evidence = (d.get("evidence", {}) as Dictionary).duplicate()
	counters = (d.get("counters", {}) as Dictionary).duplicate()
	time_days = float(d.get("time_days", 0.0))
	# 明确不读 ending：旧档/坏档里就算有也不认。
