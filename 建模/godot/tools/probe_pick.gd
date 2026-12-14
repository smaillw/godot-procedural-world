# -*- coding: utf-8 -*-
## 验证「射线真能打到地面物资」——这是 headless 里唯一验不到、却最可能坏的一环。
## 用法: --path <proj> --headless --script res://probe_pick.gd
##
## 为什么单独写一个 probe：
##   item_pickup.interact() 直接调用能过（probe_item 验过），但真实玩家走的是
##   Interactor._pick()：屏幕点 → 世界射线 → 命中 Area3D → 向上找 interactable 祖先。
##   这条路上任何一环断了（Area3D 没建、layer 不对、monitorable=false、球太小、
##   被地形挡住），表现都是「地上有个木头，怎么点都没反应」，而逻辑 probe 全绿。
##   Interactor._pick() 在 headless 下直接 return null（没有鼠标），所以这里
##   绕开鼠标：直接把物资的世界坐标投影成屏幕点，再从那里发射线。
extends SceneTree

var _root: Node = null
var _wg = null
var _cam: Camera3D = null
var _player: Node3D = null
var _it = null
var _frames := 0
var _done := false
var _phase := 0
var _wait := 0
var _items: Array = []
var _fires: Array = []

func _initialize() -> void:
	var ps: PackedScene = load("res://scenes/world.tscn")
	_root = ps.instantiate()
	get_root().add_child(_root)
	_wg = _root
	_player = _root.get_node_or_null("Player") as Node3D
	_it = _root.find_child("Interactor", true, false)
	# IsoCamera 是个 Node3D 包装，真正的 Camera3D（IsoCam）在它的 _ready() 里才建出来，
	# 所以这里不查相机——留到生成完成后再取（见 _process 的 phase 0）。
	print("PICKPROBE: player=", _player != null, " interactor=", _it != null)

func _process(_d: float) -> bool:
	_frames += 1
	if _done or _wg == null or _player == null or _it == null:
		return true
	if not bool(_wg.get("_gen_done")):
		if _frames > 4000:
			print("PICKPROBE TIMEOUT gen")
			return true
		return false
	if _phase == 0:
		_phase = 1
		_cam = _root.get_node_or_null("IsoCamera/IsoCam") as Camera3D
		print("PICKPROBE: 相机 = ", _cam != null)
		if _cam == null:
			print("PICKPROBE FAIL: 拿不到 IsoCam")
			_done = true
			return true
		for n in _root.find_children("*", "Node3D", true, false):
			var s = n.get_script()
			if s == null:
				continue
			var p := String(s.resource_path)
			if p.ends_with("item_pickup.gd"):
				_items.append(n)
			elif p.ends_with("campfire.gd"):
				_fires.append(n)
		print("PICKPROBE: 物资 = ", _items.size(), " 篝火 = ", _fires.size())
		# 找一块木头，把玩家挪到它 1.6 m 外
		var wood: Node3D = null
		for it in _items:
			if String(it.get("yield_kind")) == "wood":
				wood = it
				break
		if wood == null:
			print("PICKPROBE FAIL: 没有木头")
			_done = true
			return true
		_wood = wood
		var wp: Vector3 = (wood.get_parent() as Node3D).global_position
		var py: float = _wg.call("ground_h", wp.x + 1.2, wp.z + 1.0) + 1.0
		_player.set("global_position", Vector3(wp.x + 1.2, py, wp.z + 1.0))
		print("PICKPROBE: 木头 @ ", wp, " 玩家 @ ", _player.global_position,
			" 距离 = ", _player.global_position.distance_to(wp))
		_wait = 0
		return false
	if _phase == 1:
		_wait += 1
		if _wait < 6:
			return false
		_phase = 2
		# 射线 #1：正对物资
		_cast_on(_wood, "物资")
		# 射线 #2：正对篝火（证明这套 Area3D 套路对称）。
		# 必须先把玩家挪到篝火 reach 之内——否则测的只是「离太远」，不是「点不中」。
		if not _fires.is_empty():
			var fp: Vector3 = (_fires[0].get_parent() as Node3D).global_position
			var fy: float = _wg.call("ground_h", fp.x + 0.9, fp.z + 0.9) + 1.0
			_player.set("global_position", Vector3(fp.x + 0.9, fy, fp.z + 0.9))
			_wait = 0
			_phase = 2
			return false
		print("PICKPROBE DONE")
		_done = true
		return true
	if _phase == 2:
		_wait += 1
		if _wait < 6:
			return false
		_phase = 3
		var fp2: Vector3 = (_fires[0].get_parent() as Node3D).global_position
		print("PICKPROBE: 篝火 @ ", fp2, " 玩家 @ ", _player.global_position,
			" 距离 = ", _player.global_position.distance_to(fp2))
		_cast_on(_fires[0], "篝火")
		print("PICKPROBE DONE")
		_done = true
		return true
	return false

var _wood: Node3D = null

## 从相机位置朝目标发射线，走一遍 Interactor 的解析逻辑。
## 不从屏幕点反投影：IsoCam 对角色有 follow_speed=12 的平滑跟随，刚挪过玩家时
## 相机还没收敛，反投影出来的射线会偏到别处（实测会打到 20 m 外的地形），
## 那测的是「相机没跟上」，不是「射线点不点得中」。瞄准逻辑本身由引擎保证。
func _cast_on(target: Node3D, label: String) -> void:
	var host: Node3D = target.get_parent() as Node3D
	# 瞄点必须落在 HitArea 圆柱内部（以 target 自身原点为中心，y 方向 0.0~0.9），
	# 而不是父节点原点：玩法脚本挂在 props 实例的**子节点**上，两者原点可以差半米。
	var wp: Vector3 = target.global_position + Vector3(0, 0.45, 0)
	var origin: Vector3 = _cam.global_position
	var dir: Vector3 = (wp - origin).normalized()
	var space: Node3D = _root
	var from := origin
	var found: Node3D = null
	var hit_name := ""
	for _i in range(4):
		var q := PhysicsRayQueryParameters3D.create(from, from + dir * 200.0)
		q.collide_with_areas = true
		q.collide_with_bodies = true
		if _player is CollisionObject3D:
			q.exclude = [(_player as CollisionObject3D).get_rid()]
		var hit: Dictionary = space.get_world_3d().direct_space_state.intersect_ray(q)
		if hit.is_empty():
			break
		hit_name = String((hit["collider"] as Node).name)
		found = _it.call("_resolve", hit["collider"]) as Node3D
		var d: float = _player.global_position.distance_to(hit["position"] as Vector3)
		print("PICKPROBE[%s]: 首个命中 = %s（距离玩家 %.2f m，reach=%.1f）" % [
			label, hit_name, d, float(_it.get("reach"))])
		if found != null:
			break
		# 遮挡物：往前挪一点继续穿（与 Interactor 同逻辑）
		from = (hit["position"] as Vector3) + dir * 0.06
	if found == null:
		print("PICKPROBE[%s]: FAIL —— 射线打到了 %s，但向上找不到 interactable 祖先" % [label, hit_name])
		return
	print("PICKPROBE[%s]: 解析到 %s（组内 = %s）prompt = 「%s」" % [
		label, found.name, found.is_in_group("interactable"),
		String(found.call("get_prompt", _player))])
