# -*- coding: utf-8 -*-
## 玩家侧交互检测组件 —— **接口预留，不做任何玩法动作**。
##
## 固定斜视视角下没有「准星」，改用**鼠标屏幕点选**：
##   1. 每帧把光标位置投成世界射线（由 IsoCamera 提供，不是旧的第一人称 TargetRay）；
##   2. 命中点超出作用距离就当作没选中；
##   3. 命中的若是「遮挡类」（树冠/灌木/岩石），不算目标——那是一堵墙，不是可交互物。
##
## 旧的第一人称 TargetRay 仍然保留在场景里，但 player.gd 在固定视角下会把它关掉；
## 这里若 ray_path 指向的射线不存在，则自动退回屏幕投影，不会 push_error 停摆。
##
## 刻意不静态引用 Interactable 类型（避免依赖全局类缓存），改用组 + 方法鸭子判定。
extends Node3D

## 准星目标发生变化（null = 什么都没指到）
signal target_changed(target: Node3D)
## 玩家按下了交互键且当前有目标
signal interaction_requested(target: Node3D)

## 交互动作名（在 project.godot 的 [input] 里已预留：E / 左键）
@export var action: StringName = &"interact"
## 交互发起者，默认 Player（自身是 Player/Head/Interactor 时 ../../ 即 Player）
@export var actor_path: NodePath = ^"../.."
## 相机节点：固定视角下用它把光标投成射线；默认 Player/IsoCamera 同级的 ../IsoCamera
@export var camera_path: NodePath = ^"../../IsoCamera"
## 作用距离（米）。太大会出现「隔着半个村子点到篝火」
@export var reach: float = 4.5
## 是否要求鼠标恰好悬在目标上（false 时退回「以角色为圆心的最近可交互物」）
@export var require_hover: bool = true

var current_target: Node3D = null
var _ray: RayCast3D = null
var _actor: Node3D = null
var _cam: Node3D = null
var _cam3d: Camera3D = null

func _ready() -> void:
	_actor = get_node_or_null(actor_path) as Node3D
	_cam = get_node_or_null(camera_path)
	if _cam == null:
		# 允许相机挂在 World 下（IsoCamera 是 World 的子节点时，/root/World/IsoCamera）
		_cam = get_tree().current_scene.get_node_or_null("IsoCamera") if get_tree().current_scene != null else null
	if _cam is Camera3D:
		_cam3d = _cam as Camera3D
	if _ray == null:
		var r := get_node_or_null(^"../TargetRay") as RayCast3D
		if r != null and r.enabled:
			_ray = r
	if _actor == null:
		push_warning("Interactor：找不到交互发起者（actor_path=%s），距离判定停用" % actor_path)

## 当前目标（给将来的准星 UI 用；没目标时返回空串）
func get_target_prompt() -> String:
	if current_target == null:
		return ""
	if current_target.has_method("get_prompt"):
		return String(current_target.call("get_prompt", _actor))
	return ""

func _process(_delta: float) -> void:
	var t := _pick()
	if t == current_target:
		return
	if current_target != null and current_target.has_method("focus_exit"):
		current_target.call("focus_exit")
	current_target = t
	if current_target != null and current_target.has_method("focus_enter"):
		current_target.call("focus_enter")
	target_changed.emit(current_target)

## 屏幕点选：光标 → 世界射线 → 第一个命中 → 向上找可交互祖先。
## 为了不让「树冠挡住」变成点不到，命中遮挡物时不会直接放弃：
## 射线穿过遮挡物继续找最近的可交互物（最多 4 个交点）。
func _pick() -> Node3D:
	if DisplayServer.get_name() == "headless":
		return null
	var cam := _camera() 
	if cam == null or _actor == null:
		return null
	var vp := get_viewport()
	if vp == null:
		return null
	# 取射线起点：固定斜视用**光标**（玩家用鼠标点选），
	# 第一/第三人称用**屏幕正中**（准星）。这里不自己判视角，
	# 由 IsoCamera.aim_point() 统一决定 —— 视角档位只有它知道。
	var mp := vp.get_mouse_position()
	if _cam != null and _cam.has_method("aim_point"):
		mp = _cam.call("aim_point")
	var origin := cam.project_ray_origin(mp)
	var dir := cam.project_ray_normal(mp)
	var space := get_world_3d().direct_space_state
	var from := origin
	var best: Node3D = null
	for _i in range(4):
		var q := PhysicsRayQueryParameters3D.create(from, from + dir * (reach + 12.0))
		q.collide_with_areas = true
		q.collide_with_bodies = true
		if _actor is CollisionObject3D:
			q.exclude = [(_actor as CollisionObject3D).get_rid()]
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			break
		var p: Vector3 = hit["position"]
		if _actor.global_position.distance_to(p) > reach:
			return null
		var n := _resolve(hit["collider"])
		if n != null:
			best = n
			break
		# 遮挡物（树/石/墙）：从命中点往前挪一点继续穿
		from = p + dir * 0.06
	return best

func _camera() -> Camera3D:
	if _cam3d != null and is_instance_valid(_cam3d):
		return _cam3d
	var vp := get_viewport()
	if vp != null:
		_cam3d = vp.get_camera_3d()
	return _cam3d

func _unhandled_input(event: InputEvent) -> void:
	# R = 就近采集/拾取：不要求鼠标指着（灌木丛里点准一颗浆果很烦），
	# 直接找 actor 周围最近的可交互物。鼠标点选仍是主路径，这条只是快捷键。
	if event is InputEventKey:
		var ke := event as InputEventKey
		if ke.pressed and not ke.echo and ke.physical_keycode == KEY_R:
			var near := pick_nearest()
			if near != null:
				interaction_requested.emit(near)
				# 采集物有读条：走 quick_harvest（键只按一下，读条自己走完）
				if near.has_method("quick_harvest"):
					near.call("quick_harvest", _actor)
				elif near.has_method("interact"):
					near.call("interact", _actor)
				get_viewport().set_input_as_handled()
			return
	if current_target == null or not event.is_action_pressed(action):
		return
	# 距离再判一次（点选时已判过，但玩家可能在选中后走开）
	var max_d := reach
	if current_target.get("max_distance") != null:
		max_d = float(current_target.get("max_distance"))
	if _actor != null and _actor.global_position.distance_to(current_target.global_position) > max_d + 1.0:
		return
	interaction_requested.emit(current_target)
	if current_target.has_method("interact"):
		current_target.call("interact", _actor)
	# 消费掉这次输入，避免同一按键被后续 _unhandled_input 或 UI 再处理一次
	get_viewport().set_input_as_handled()

## 就近交互（R 键用）：不投射线，直接扫 "interactable" 组取最近的一个。
## 距离上限取目标自己的 max_distance（采集物会随缩放变大），但不超过 reach + 1。
func pick_nearest() -> Node3D:
	if _actor == null:
		return null
	var best: Node3D = null
	var best_d := reach + 1.0
	for n in get_tree().get_nodes_in_group(&"interactable"):
		var t := n as Node3D
		if t == null or not is_instance_valid(t) or t == _actor:
			continue
		if t.has_method("can_interact") and not bool(t.call("can_interact", _actor)):
			continue
		var md := reach + 1.0
		if t.get("max_distance") != null:
			md = minf(reach + 1.0, float(t.get("max_distance")) + 0.8)
		var d := _actor.global_position.distance_to(t.global_position)
		if d <= md and d < best_d:
			best_d = d
			best = t
	return best

## 命中点 → 向上找最近的「可交互」祖先（模型网格常常是子节点）
func _resolve(hit: Variant) -> Node3D:
	var n := hit as Node
	while n != null:
		if n.is_in_group("interactable") or n.has_method("interact"):
			return n as Node3D
		n = n.get_parent()
	return null
