# -*- coding: utf-8 -*-
## F2 冒烟：篝火数量、能否点着、扣木头、夜里灯光真的有能量、烧尽后能再点。
## 用法: --path <proj> --headless --script res://probe_f2.gd
extends SceneTree

var _root: Node = null
var _wg = null
var _dn = null
var _inv = null
var _frames := 0
var _done := false
var _phase := 0
var _wait := 0
var _fires: Array = []

func _initialize() -> void:
	var ps: PackedScene = load("res://scenes/world.tscn")
	_root = ps.instantiate()
	get_root().add_child(_root)
	_wg = _root
	_dn = _root.get_node_or_null("DayNight")
	_inv = _root.get_node_or_null("Inventory")
	print("F2PROBE: wg=", _wg != null, " dn=", _dn != null, " inv=", _inv != null)

func _process(_d: float) -> bool:
	_frames += 1
	if _done:
		return true
	if _wg == null:
		return true
	if not bool(_wg.get("_gen_done")):
		if _frames > 4000:
			print("F2PROBE TIMEOUT gen")
			return true
		return false
	if _phase == 0:
		_phase = 1
		# 收集所有篝火
		for n in _root.find_children("*", "Node3D", true, false):
			var s = n.get_script()
			if s != null and String(s.resource_path).ends_with("campfire.gd"):
				_fires.append(n)
		print("F2PROBE: 篝火 = ", _fires.size())
		if _fires.is_empty():
			print("F2PROBE FAIL: 没有篝火节点")
			_done = true
			return true
		# 切到深夜（固定时刻，避免自动流逝干扰）
		_dn.set("t", 0.03)
		_dn.set("_fixed", true)
		var f0: Node = _fires[0]
		print("F2PROBE: 初始 lit = ", f0.get("_lit"),
			" 灯能 = ", (f0.get_node_or_null("FireLight") as OmniLight3D).light_energy
			if f0.get_node_or_null("FireLight") != null else 0.0)
		print("F2PROBE: 空背包 prompt = 「", f0.call("get_prompt", null), "」")
		# 没木头时点：应当不点燃
		f0.call("interact", null)
		print("F2PROBE: 无木头点击后 lit = ", f0.get("_lit"))
		# 给木头再点
		var got: int = _inv.call("add", "wood", 3)
		print("F2PROBE: 木头入包 = ", got, " 现有 = ", _inv.call("count_of", "wood"))
		print("F2PROBE: 有木头 prompt = 「", f0.call("get_prompt", null), "」")
		f0.call("interact", null)
		print("F2PROBE: 点燃后 lit = ", f0.get("_lit"),
			" 木头剩 = ", _inv.call("count_of", "wood"),
			" emitting = ", (f0.get_node_or_null("Flame") as GPUParticles3D).emitting
			if f0.get_node_or_null("Flame") != null else false)
		_wait = 0
		return false
	if _phase == 1:
		_wait += 1
		if _wait < 12:
			return false
		_phase = 2
		var f0: Node = _fires[0]
		var lg := f0.get_node_or_null("FireLight") as OmniLight3D
		print("F2PROBE: 12 帧后灯能 = ", lg.light_energy if lg != null else -1.0,
			" 颜色 = ", lg.light_color if lg != null else Color.BLACK)
		print("F2PROBE: 燃烧中 prompt = 「", f0.call("get_prompt", null), "」")
		print("F2PROBE: can_interact = ", f0.call("can_interact", null))
		# 烧尽：把剩余时间压到 0.05 秒，等它自己灭
		f0.set("_burn", 0.05)
		_wait = 0
		return false
	if _phase == 2:
		_wait += 1
		if _wait < 20:
			return false
		_phase = 3
		var f0: Node = _fires[0]
		var lg := f0.get_node_or_null("FireLight") as OmniLight3D
		print("F2PROBE: 烧尽后 lit = ", f0.get("_lit"),
			" 灯能 = ", lg.light_energy if lg != null else -1.0,
			" 可再点 = ", f0.call("can_interact", null))
		# 天亮时点燃的灯应该被压到 0.25 基准，不该白得照亮全场
		_dn.set("t", 0.5)
		f0.call("interact", null)
		_wait = 0
		return false
	if _phase == 3:
		_wait += 1
		if _wait < 12:
			return false
		var f0: Node = _fires[0]
		var lg := f0.get_node_or_null("FireLight") as OmniLight3D
		print("F2PROBE: 白天点燃 灯能 = ", lg.light_energy if lg != null else -1.0,
			"（应远小于夜间的 7.5 量级）")
		# 其它篝火也应有玩法脚本
		var lit_n := 0
		for f in _fires:
			if bool(f.get("_lit")):
				lit_n += 1
		print("F2PROBE: 全部篝火 = ", _fires.size(), " 已点燃 = ", lit_n)
		print("F2PROBE: campfire 组 = ", get_nodes_in_group(&"campfire").size())
		print("F2PROBE: day_night 组 = ", get_nodes_in_group(&"day_night").size())
		print("F2PROBE DONE")
		_done = true
		return true
	return false
