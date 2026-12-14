# -*- coding: utf-8 -*-
## F2 出图：定点取景 + 背包灌数 + 可选钉住准星目标。
## 用法: --script res://shot_f1.gd -- <out.png> [dist] [pitch] [seed_ind] [--time=0.05]
##
## --time= / --weather= / --skytime= 由 day_night.gd 自己解析，这里只是**跳过**它们
## （否则 "--time=0.05" 会被当成输出路径）。
extends SceneTree

var _root: Node = null
var _wg = null
var _cam = null
var _player = null
var _frames := 0
var _gen := 0
var _out := "user://shot_f1.png"
var _taken := false
var _pos: Array = []

func _initialize() -> void:
	_pos = []
	for a in OS.get_cmdline_user_args():
		if not String(a).begins_with("--"):
			_pos.append(String(a))
	if _pos.size() > 0:
		_out = String(_pos[0])
	var ps: PackedScene = load("res://scenes/world.tscn")
	_root = ps.instantiate()
	get_root().add_child(_root)
	_wg = _root
	_cam = _root.get_node_or_null("IsoCamera")
	_player = _root.get_node_or_null("Player")
	print("SHOTF1: cam=", _cam != null, " player=", _player != null)

func _process(_d: float) -> bool:
	_frames += 1
	if _wg == null or _cam == null or _player == null:
		return true
	if not bool(_wg.get("_gen_done")):
		if _frames > 4000:
			print("SHOTF1 TIMEOUT gen")
			return true
		return false
	_gen += 1
	if _gen == 3:
		var hs: Array = _root.find_children("*", "Node3D", true, false).filter(
			func(n):
				var s = n.get_script()
				return s != null and String(s.resource_path).ends_with("harvestable.gd") \
					and bool(n.get("_full")))
		print("SHOTF1: 满采集物 = ", hs.size())
		if not hs.is_empty():
			var idx := 0
			if _pos.size() > 3:
				idx = clampi(int(_pos[3]), 0, hs.size() - 1)
			var h: Node = hs[idx]
			var hp: Vector3 = (h.get_parent() as Node3D).global_position
			var y: float = _wg.call("ground_h", hp.x - 2.2, hp.z + 0.4) + 0.9
			_player.set("global_position", Vector3(hp.x - 2.2, y, hp.z + 0.4))
			print("SHOTF1: 目标 ", h.call("get_prompt", null), " @ ", hp)
		if _pos.size() > 1:
			_cam.set("dist", float(_pos[1]))
		if _pos.size() > 2:
			_cam.set("pitch_deg", float(_pos[2]))
		var inv: Node = get_first_node_in_group(&"inventory")
		if inv != null:
			inv.call("add", "berries", 4)
			inv.call("add", "mushrooms", 2)
			print("SHOTF1: counts = ", inv.get("counts"))
		# 出图时没有真人鼠标，Interactor 的 _pick() 每帧把目标清成 null，
		# 准星提示永远是空的。这里关掉它自己的 process 并手动钉一个目标。
		if not hs.is_empty():
			var it: Node = _root.find_child("Interactor", true, false)
			if it != null:
				it.set_process(false)
				it.set("current_target", hs[0])
	if _gen == 45 and not _taken:
		_taken = true
		var img: Image = get_root().get_texture().get_image()
		if img == null:
			print("SHOTF1 FAIL: no image")
			return true
		print("SHOTF1: save err=", img.save_png(_out), " ", img.get_width(), "x", img.get_height())
		return true
	return false
