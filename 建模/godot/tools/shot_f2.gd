# -*- coding: utf-8 -*-
## F2 出图：把镜头架到第一座篝火旁；可选先把它点着，看夜间光照差异。
## 用法: --script res://shot_f2.gd -- <out.png> [0|1 点燃] [dist] [pitch] [--time=0.03]
##   "0|1" 之前的老脚本里没有，所以第 2 个位置参数仅在这里有效。
extends SceneTree

var _root: Node = null
var _wg = null
var _cam = null
var _player = null
var _frames := 0
var _gen := 0
var _out := "user://shot_f2.png"
var _taken := false
var _args: Array = []
var _light_it := false
var _fire: Node = null

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if not String(a).begins_with("--"):
			_args.append(String(a))
	if _args.size() > 0:
		_out = String(_args[0])
	if _args.size() > 1:
		_light_it = String(_args[1]) == "1"
	var ps: PackedScene = load("res://scenes/world.tscn")
	_root = ps.instantiate()
	get_root().add_child(_root)
	_wg = _root
	_cam = _root.get_node_or_null("IsoCamera")
	_player = _root.get_node_or_null("Player")
	print("SHOTF2: cam=", _cam != null, " player=", _player != null, " light=", _light_it)

func _process(_d: float) -> bool:
	_frames += 1
	if _wg == null or _cam == null or _player == null:
		return true
	if not bool(_wg.get("_gen_done")):
		if _frames > 4000:
			print("SHOTF2 TIMEOUT gen")
			return true
		return false
	_gen += 1
	if _gen == 3:
		var fires: Array = []
		for n in _root.find_children("*", "Node3D", true, false):
			var s = n.get_script()
			if s != null and String(s.resource_path).ends_with("campfire.gd"):
				fires.append(n)
		print("SHOTF2: 篝火 = ", fires.size())
		if fires.is_empty():
			print("SHOTF2 FAIL: 没有篝火")
			return true
		# 选一座靠近村庄中心的（也就是第一座）：镜头从南侧斜看，火堆在画面中下部
		_fire = fires[0]
		var fp: Vector3 = (_fire.get_parent() as Node3D).global_position
		var y: float = _wg.call("ground_h", fp.x + 1.6, fp.z + 2.2) + 0.9
		_player.set("global_position", Vector3(fp.x + 1.6, y, fp.z + 2.2))
		print("SHOTF2: 篝火 @ ", fp)
		if _args.size() > 2:
			_cam.set("dist", float(_args[2]))
		if _args.size() > 3:
			_cam.set("pitch_deg", float(_args[3]))
		var inv: Node = get_first_node_in_group(&"inventory")
		if inv != null:
			inv.call("add", "wood", 2)
		if _light_it:
			var inv2: Node = get_first_node_in_group(&"inventory")
			if inv2 != null:
				inv2.call("add", "wood", 2)
			_fire.call("interact", null)
			print("SHOTF2: 点燃 = ", _fire.get("_lit"))
			# 点着瞬间有光爆，等它衰减完再拍，否则整帧过曝
		var it: Node = _root.find_child("Interactor", true, false)
		if it != null:
			it.set_process(false)
			it.set("current_target", _fire)
	if _gen == 60 and not _taken:
		_taken = true
		var lg := _fire.get_node_or_null("FireLight")
		if lg != null:
			print("SHOTF2: 拍摄时灯能 = ", (lg as OmniLight3D).light_energy)
		var img: Image = get_root().get_texture().get_image()
		if img == null:
			print("SHOTF2 FAIL: no image")
			return true
		print("SHOTF2: save err=", img.save_png(_out), " ", img.get_width(), "x", img.get_height())
		return true
	return false
