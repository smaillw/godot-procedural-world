# -*- coding: utf-8 -*-
## F1 采集闭环冒烟（v2）：等 world_ready 信号再统计，避免「世界还没摆完就数」。
## 用法：Godot ... --headless --script res://probe_f1.gd
extends SceneTree

var _world: Node = null
var _ready := false
var _frames := 0

func _initialize() -> void:
	var packed: PackedScene = load("res://scenes/world.tscn")
	_world = packed.instantiate()
	get_root().add_child(_world)
	_world.connect(&"world_ready", _on_ready)
	print("[f1] world 已实例化")

func _on_ready(counts: Dictionary) -> void:
	_ready = true
	print("[f1] world_ready counts = %s" % [counts])

func _process(_delta: float) -> bool:
	_frames += 1
	if not _ready:
		if _frames > 4000:
			print("[f1] FAIL 4000 帧内没等到 world_ready")
			return true
		return false
	return _report()

func _report() -> bool:
	var all: Array = _world.find_children("*", "Node3D", true, false)
	var hs: Array = []
	var harvest_parents := 0
	var no_child := 0
	for n in all:
		var s = n.get_script()
		if s != null and String(s.resource_path).ends_with("harvestable.gd"):
			hs.append(n)
	for n in all:
		if String(n.name).begins_with("Harvestable"):
			continue
		if n.get_child_count() > 0:
			continue
	print("[f1] Harvestable = %d" % hs.size())
	var inv: Node = get_first_node_in_group(&"inventory")
	print("[f1] inventory 组 = %s，cap = %s" % [inv != null, inv.get("capacity") if inv else -1])
	print("[f1] HUD = %s" % [(_world.find_children("*", "CanvasLayer", true, false)).map(
		func(x): return x.name)])
	print("[f1] interactable 组大小 = %d" % get_nodes_in_group(&"interactable").size())
	# 满/空分布
	var full := 0
	for h in hs:
		if bool(h.get("_full")):
			full += 1
	print("[f1] 初始满 = %d，空 = %d" % [full, hs.size() - full])
	if hs.is_empty():
		print("[f1] FAIL 没有 Harvestable")
		return true
	# 全部走一遍：每个都采一次，看背包与上限
	var target: Node = null
	for h in hs:
		if bool(h.get("_full")):
			target = h
			break
	if target == null:
		target = hs[0]
	print("[f1] 目标 prompt = 「%s」 can_interact = %s" % [
		target.call("get_prompt", null), target.call("can_interact", null)])
	target.call("_finish_hold")
	print("[f1] 采后 counts = %s total = %d" % [inv.get("counts"), inv.call("total")])
	print("[f1] 采后 prompt = 「%s」 can_interact = %s" % [
		target.call("get_prompt", null), target.call("can_interact", null)])
	print("[f1] 负重封顶：add 999 → 实收 %d，total = %d" % [
		int(inv.call("add", "berries", 999)), inv.call("total")])
	# 背包满后再采一个：应得 0 且仍报「已采空」（采集行为本身不因背包满而失败）
	var t2: Node = null
	for h in hs:
		if bool(h.get("_full")) and h != target:
			t2 = h
			break
	if t2 != null:
		t2.call("_finish_hold")
		print("[f1] 背包满时再采：can_interact = %s counts total = %d" % [
			t2.call("can_interact", null), inv.call("total")])
	target.call("_regrow")
	print("[f1] 回填后 can_interact = %s prompt = 「%s」" % [
		target.call("can_interact", null), target.call("get_prompt", null)])
	print("[f1] DONE")
	return true
