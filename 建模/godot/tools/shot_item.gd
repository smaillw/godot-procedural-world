# -*- coding: utf-8 -*-
## 出图：把镜头架到出生营地那堆新手物资旁，看「能捡的地面物资」长什么样。
## 用法: --script res://shot_item.gd -- <out.png> [dist] [pitch] [--time=0.5]
## 不 headless —— 无头模式下 get_root().get_texture() 是空的。
extends SceneTree

var _root: Node = null
var _wg = null
var _cam = null
var _player = null
var _frames := 0
var _gen := 0
var _out := "user://shot_item.png"
var _taken := false
var _args: Array = []
var _items: Array = []

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if not String(a).begins_with("--"):
			_args.append(String(a))
	if _args.size() > 0:
		_out = String(_args[0])
	var ps: PackedScene = load("res://scenes/world.tscn")
	_root = ps.instantiate()
	get_root().add_child(_root)
	_wg = _root
	_cam = _root.get_node_or_null("IsoCamera")
	_player = _root.get_node_or_null("Player")
	print("SHOTITEM: cam=", _cam != null, " player=", _player != null)

func _process(_d: float) -> bool:
	_frames += 1
	if _wg == null or _cam == null or _player == null:
		return true
	if not bool(_wg.get("_gen_done")):
		if _frames > 4000:
			print("SHOTITEM TIMEOUT gen")
			return true
		return false
	_gen += 1
	if _gen == 3:
		for n in _root.find_children("*", "Node3D", true, false):
			var s = n.get_script()
			if s != null and String(s.resource_path).ends_with("item_pickup.gd"):
				_items.append(n)
		print("SHOTITEM: 可拾取物资 = ", _items.size())
		if _items.is_empty():
			print("SHOTITEM FAIL: 没有物资")
			return true
		# 取出生营地 kit 的中心（前 7 个是 kit，后 7 个是仓储区）
		var sum := Vector3.ZERO
		var n_use: int = mini(7, _items.size())
		for i in range(n_use):
			sum += (_items[i].get_parent() as Node3D).global_position
		var c := sum / float(n_use)
		var y: float = _wg.call("ground_h", c.x + 0.4, c.z + 1.2) + 0.9
		_player.set("global_position", Vector3(c.x + 0.4, y, c.z + 1.2))
		print("SHOTITEM: 物资中心 @ ", c)
		if _args.size() > 1:
			_cam.set("dist", float(_args[1]))
		if _args.size() > 2:
			_cam.set("pitch_deg", float(_args[2]))
		# 让准星停在第一块物资上，把 prompt 显示出来
		var it: Node = _root.find_child("Interactor", true, false)
		if it != null:
			it.set_process(false)
			it.set("current_target", _items[0])
	if _gen == 60 and not _taken:
		_taken = true
		var img: Image = get_root().get_texture().get_image()
		if img == null:
			print("SHOTITEM FAIL: no image")
			return true
		print("SHOTITEM: save err=", img.save_png(_out), " ", img.get_width(), "x", img.get_height())
		return true
	return false
