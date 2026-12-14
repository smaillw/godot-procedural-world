# -*- coding: utf-8 -*-
"""固定视角下的树冠遮挡淡出。

为什么需要：改成 45° 斜视后，镜头与角色之间会横穿树干/树冠。第一人称时代
玩家可以自己抬头绕开，固定视角里玩家没有这个自由度——树一挡就是全黑屏。

做法（可预测、无排序问题）：
  1. 只处理「屏幕附近」的树：以角色为中心 RANGE 米内，远树完全不碰（省 CPU）。
  2. 判定遮挡：把「相机 → 角色」连成一条线段，看它是否穿过树干的竖直中轴
     （水平距离 < 半径）。树冠比树干宽，所以额外按高度加权放宽一点。
  3. 淡出用 `GeometryInstance3D.transparency`，需要材质开启 alpha hash（抖动
     透明）。这里在首帧把树的材质统一设成 ALPHA_HASH——**alpha=1 时哈希透明
     全保留**，所以不淡出的树外观与原来逐像素一致。
  4. 目标透明度用指数插值，避免玩家走动时树在「实体/透明」间跳。

树的登记在 world_gen.gd `_spawn_model()` 里完成（group = "tree_occl"）。
"""
extends Node3D

## 只处理这个半径内的树（米）
@export var range_m: float = 26.0
## 遮挡时保留多少不透明度（0 = 全透明，1 = 不淡）
@export var faded: float = 0.18
## 每帧插值速度（越大越快贴到目标值）
@export var lerp_speed: float = 9.0
## 判定遮挡时给树干半径留的余量（米）——树冠比树干宽，留余量才不会「擦边就整棵透掉」
@export var radius_pad: float = 0.9
## 隔几帧重算一次（遮挡关系不需要每帧精确）
@export var every: int = 4

var _player: Node3D = null
var _cam: Camera3D = null
var _mats_ready := false
var _want: Dictionary = {}          # instance_id -> 目标透明度
var _tick := 0
var _dbg := false

func _ready() -> void:
	# 世界是分帧生成的：树是逐步 add_child 的，所以这里只记引用，材质在首帧后再扫。
	set_physics_process(false)
	_dbg = "--dbg-fade" in OS.get_cmdline_user_args()

func _ensure_refs() -> bool:
	if _player != null and is_instance_valid(_player) and _cam != null and is_instance_valid(_cam):
		return true
	var sc := get_tree().current_scene
	if sc == null:
		return false
	_player = sc.get_node_or_null("Player") as Node3D
	_cam = get_viewport().get_camera_3d()
	return _player != null and _cam != null

## 首帧：把树上所有 MeshInstance3D 的材质切成 alpha hash（幂等，按材质实例 ID 去重）
func _prep_materials() -> void:
	if _mats_ready:
		return
	_mats_ready = true
	var seen := {}
	for n in get_tree().get_nodes_in_group(&"tree_occl"):
		if not is_instance_valid(n):
			continue
		for mi in _meshes_of(n):
			if mi.mesh == null:
				continue
			# 逐 surface 处理：白桦的叶/树皮已拆成两个材质（cull_back / 双面），
			# 只改 surface 0 会让树干在淡出时保持不透明、树冠却抖掉。
			for si in range(mi.mesh.get_surface_count()):
				var m: Material = mi.mesh.surface_get_material(si)
				if m == null:
					continue
				var mid := m.get_instance_id()
				if seen.has(mid):
					continue
				seen[mid] = true
				if m is BaseMaterial3D:
					var bm := m as BaseMaterial3D
					# 只在「不透明」时改，重复调用不会把已经改过的再改回去
					if bm.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED:
						bm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_HASH
						bm.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_DISABLED

func _meshes_of(n: Node) -> Array:
	var out: Array = []
	if n is MeshInstance3D:
		out.append(n)
	for c in n.get_children():
		if c is MeshInstance3D:
			out.append(c)
	return out

func _process(delta: float) -> void:
	if not _ensure_refs():
		return
	_tick += 1
	if _tick == 2 or _tick % 8 == 0:
		_prep_materials()
	if _tick % maxi(1, every) == 0:
		_recompute()
		if _dbg and _tick % 40 == 0:
			var grp := get_tree().get_nodes_in_group(&"tree_occl")
			print("[fade] trees=%d faded=%d player=(%.1f,%.1f) cam=(%.1f,%.1f)"
				% [grp.size(), _want.size(), _player.global_position.x, _player.global_position.z,
					_cam.global_position.x, _cam.global_position.z])
	_apply(delta)

## 重算「谁该淡出」：相机到角色这条线段是否被某棵树挡住
func _recompute() -> void:
	_want.clear()
	var pp := _player.global_position
	var cp := _cam.global_position
	var flat_a := Vector2(cp.x, cp.z)
	var flat_b := Vector2(pp.x, pp.z)
	var seg := flat_b - flat_a
	var seg_len2 := maxf(seg.length_squared(), 0.0001)
	for n in get_tree().get_nodes_in_group(&"tree_occl"):
		if not is_instance_valid(n):
			continue
		var tp: Vector3 = (n as Node3D).global_position
		var flat_t := Vector2(tp.x, tp.z)
		if flat_t.distance_to(flat_b) > range_m:
			continue
		# 点到线段（水平投影）的距离
		var t := clampf((flat_t - flat_a).dot(seg) / seg_len2, 0.0, 1.0)
		var closest := flat_a + seg * t
		var gap := flat_t.distance_to(closest)
		# 半径：用碰撞半径（world_gen 存的 meta）或退回一个保守值
		var rad := 1.6
		if n.has_meta(&"occl_r"):
			rad = float(n.get_meta(&"occl_r"))
		# 遮挡高度：只在树覆盖到视线高度时才算挡（矮树不至于糊掉半个屏幕）
		var hit_h := lerpf(cp.y, pp.y, t)
		var h := 8.0
		if n.has_meta(&"occl_h"):
			h = float(n.get_meta(&"occl_h"))
		var blocks := gap < (rad + radius_pad) and hit_h < (tp.y + h)
		if blocks:
			_want[n.get_instance_id()] = faded

func _apply(delta: float) -> void:
	var k := clampf(1.0 - exp(-lerp_speed * delta), 0.0, 1.0)
	for n in get_tree().get_nodes_in_group(&"tree_occl"):
		if not is_instance_valid(n):
			continue
		var id := n.get_instance_id()
		var target: float = float(_want.get(id, 0.0))
		for mi in _meshes_of(n):
			var cur := float(mi.transparency)
			if absf(cur - target) < 0.004:
				if cur != target:
					mi.transparency = target
				continue
			mi.transparency = lerpf(cur, target, k)
		# 淡出时关掉阴影：抖动透明的树投出的影子会变成一片噪点
		for mi in _meshes_of(n):
			var fading := float(mi.transparency) > 0.02
			var want_shadow := GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if fading else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			if mi.cast_shadow != want_shadow:
				mi.cast_shadow = want_shadow
