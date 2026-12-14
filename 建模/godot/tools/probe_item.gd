# -*- coding: utf-8 -*-
## F2 补充冒烟：地面物资真的能捡，且捡到的木头真能点着篝火。
## 用法: --path <proj> --headless --script res://probe_item.gd
##
## 这条链是 F2 的命门：篝火要 1 木头，而采集点只产浆果/蘑菇。
## 所以本 probe 走完整条链：地面木头 → 背包 → 点燃篝火。
extends SceneTree

var _root: Node = null
var _wg = null
var _dn = null
var _inv = null
var _frames := 0
var _done := false
var _phase := 0
var _wait := 0
var _items: Array = []
var _fires: Array = []
var _wood: Node = null
var _wood_host: Node = null

func _initialize() -> void:
	var ps: PackedScene = load("res://scenes/world.tscn")
	_root = ps.instantiate()
	get_root().add_child(_root)
	_wg = _root
	_dn = _root.get_node_or_null("DayNight")
	_inv = _root.get_node_or_null("Inventory")
	print("ITEMPROBE: wg=", _wg != null, " dn=", _dn != null, " inv=", _inv != null)

func _process(_d: float) -> bool:
	_frames += 1
	if _done or _wg == null:
		return true
	if not bool(_wg.get("_gen_done")):
		if _frames > 4000:
			print("ITEMPROBE TIMEOUT gen")
			return true
		return false
	if _phase == 0:
		_phase = 1
		for n in _root.find_children("*", "Node3D", true, false):
			var s = n.get_script()
			if s == null:
				continue
			var p := String(s.resource_path)
			if p.ends_with("item_pickup.gd"):
				_items.append(n)
			elif p.ends_with("campfire.gd"):
				_fires.append(n)
		print("ITEMPROBE: 可拾取物资 = ", _items.size())
		print("ITEMPROBE: item_pickup 组 = ", get_nodes_in_group(&"item_pickup").size())
		print("ITEMPROBE: 篝火 = ", _fires.size())
		if _items.is_empty():
			print("ITEMPROBE FAIL: 地面物资一个都没挂上玩法脚本")
			_done = true
			return true
		# 统计各类物资
		var kinds := {}
		for it in _items:
			var k := String(it.get("yield_kind"))
			kinds[k] = int(kinds.get(k, 0)) + 1
		print("ITEMPROBE: 物资种类分布 = ", kinds)
		# 找一块木头
		var wood: Node = null
		for it in _items:
			if String(it.get("yield_kind")) == "wood":
				wood = it
				break
		if wood == null:
			print("ITEMPROBE FAIL: 全图没有可拾取的木头")
			_done = true
			return true
		print("ITEMPROBE: 木头 prompt = 「", wood.call("get_prompt", null), "」",
			" 位置 = ", (wood.get_parent() as Node3D).global_position)
		print("ITEMPROBE: 拾取前 木头 = ", _inv.call("count_of", "wood"),
			" 负重 = ", _inv.call("total"), "/", _inv.get("capacity"))
		_wood = wood
		_wood_host = wood.get_parent()
		# 捡
		wood.call("interact", null)
		print("ITEMPROBE: 拾取后 木头 = ", _inv.call("count_of", "wood"),
			" 负重 = ", _inv.call("total"), "/", _inv.get("capacity"),
			" taken = ", wood.get("_taken"))
		_wait = 0
		return false
	if _phase == 1:
		_wait += 1
		if _wait < 20:
			return false
		_phase = 2
		print("ITEMPROBE: 20 帧后 地面上那块木头还在 = ", is_instance_valid(_wood_host))
		print("ITEMPROBE: 可交互组 = ", get_nodes_in_group(&"interactable").size())
		# 用刚捡到的木头点篝火
		if _fires.is_empty():
			print("ITEMPROBE FAIL: 没有篝火")
			_done = true
			return true
		_dn.set("t", 0.03)
		_dn.set("_fixed", true)
		var f0: Node = _fires[0]
		print("ITEMPROBE: 点火前 lit = ", f0.get("_lit"),
			" 木头 = ", _inv.call("count_of", "wood"),
			" prompt = 「", f0.call("get_prompt", null), "」")
		f0.call("interact", null)
		print("ITEMPROBE: 点火后 lit = ", f0.get("_lit"),
			" 木头剩 = ", _inv.call("count_of", "wood"))
		_wait = 0
		return false
	if _phase == 2:
		_wait += 1
		if _wait < 12:
			return false
		_phase = 3
		var f0: Node = _fires[0]
		var lg := f0.get_node_or_null("FireLight") as OmniLight3D
		print("ITEMPROBE: 夜里灯能 = ", lg.light_energy if lg != null else -1.0)
		# 背包满时不该能捡
		var before: int = _inv.call("total")
		_inv.call("add", "berries", 200)
		print("ITEMPROBE: 塞满后负重 = ", _inv.call("total"), "/", _inv.get("capacity"))
		var last: Node = null
		for it in _items:
			if is_instance_valid(it):
				last = it
		if last != null:
			print("ITEMPROBE: 满背包 prompt = 「", last.call("get_prompt", null), "」")
			last.call("interact", null)
			print("ITEMPROBE: 满背包尝试拾取后 taken = ", last.get("_taken"),
				" 负重 = ", _inv.call("total"))
		print("ITEMPROBE DONE")
		_done = true
		return true
	return false
