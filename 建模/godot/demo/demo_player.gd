# -*- coding: utf-8 -*-
# 测试场景里的玩家：WASD 走、Shift 疾跑、空格打最近的动物。
# 攻击只是「对 2.6m 内最近的生物调 hurt()」，不是正式战斗系统 —— 这个场景的
# 用途是看动物怎么反应，所以越简单越好。
extends CharacterBody3D

const SPEED := 4.5
const SPRINT := 7.5
const GRAVITY := 20.0
const ATK_RANGE := 2.6
const ATK_DMG := 8.0
const ATK_CD := 0.55

var cam: Camera3D = null

var _atk_cd := 0.0
var _last_hit := ""
## 视角：绕玩家的球面环绕（右键拖拽）+ 滚轮远近 + O 键在「透视 / 长焦」间切换
var _cam_yaw := 0.0
var _cam_pitch := deg_to_rad(32.0)
var _cam_dist := 11.0
var _dragging := false
## 长焦模式：FOV 收到 22°、相机同时拉远，取景大小不变但近大远小几乎消失。
## 真正的正交投影在 Godot 里是另一种观感（远处物体不往中心收，
## 32° 俯角下动物全跑到画面外），做比例检查反而不好用，所以用长焦代替。
var _tele := false

const FOV_WIDE := 50.0
const FOV_TELE := 30.0
const TELE_PULLBACK := 1.9

func _view_dist() -> float:
	return _cam_dist * TELE_PULLBACK if _tele else _cam_dist

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_dragging = mb.pressed
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_cam_dist = clampf(_cam_dist - 1.0, 3.5, 30.0)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_cam_dist = clampf(_cam_dist + 1.0, 3.5, 30.0)
	elif event is InputEventMouseMotion and _dragging:
		var mm := event as InputEventMouseMotion
		_cam_yaw -= mm.relative.x * 0.008
		_cam_pitch = clampf(_cam_pitch - mm.relative.y * 0.006,
				deg_to_rad(8.0), deg_to_rad(78.0))
	elif event is InputEventKey:
		var ke := event as InputEventKey
		if ke.pressed and not ke.echo and ke.keycode == KEY_O:
			_tele = not _tele
			print("[视角] ", "长焦（无透视变形）" if _tele else "透视")

func _physics_process(delta: float) -> void:
	_atk_cd = maxf(0.0, _atk_cd - delta)

	var dir := Vector3.ZERO
	if Input.is_key_pressed(KEY_W): dir.z -= 1.0
	if Input.is_key_pressed(KEY_S): dir.z += 1.0
	if Input.is_key_pressed(KEY_A): dir.x -= 1.0
	if Input.is_key_pressed(KEY_D): dir.x += 1.0
	if dir.length_squared() > 0.0:
		# 按相机朝向走：转了视角以后 WASD 仍然是「屏幕上的前/后/左/右」，
		# 否则换个角度看模型，W 会变成往画面侧边走，非常反直觉。
		var basis_yaw := Basis(Vector3.UP, _cam_yaw)
		var move := basis_yaw * dir.normalized()
		var spd := SPRINT if Input.is_key_pressed(KEY_SHIFT) else SPEED
		velocity.x = move.x * spd
		velocity.z = move.z * spd
		var want := atan2(move.x, move.z)
		rotation.y = lerp_angle(rotation.y, want, clampf(1.0 - exp(-12.0 * delta), 0.0, 1.0))
	else:
		velocity.x = 0.0
		velocity.z = 0.0

	velocity.y -= GRAVITY * delta
	move_and_slide()
	if is_on_floor():
		velocity.y = 0.0

	if Input.is_key_pressed(KEY_SPACE) and _atk_cd <= 0.0:
		_try_attack()

	if cam != null and is_instance_valid(cam):
		var d := _view_dist()
		var h := sin(_cam_pitch) * d
		var r := cos(_cam_pitch) * d
		var want_pos := global_position + Vector3(sin(_cam_yaw) * r, h, cos(_cam_yaw) * r)
		cam.global_position = cam.global_position.lerp(want_pos, clampf(8.0 * delta, 0.0, 1.0))
		cam.look_at(global_position + Vector3(0.0, 0.9, 0.0))
		cam.projection = Camera3D.PROJECTION_PERSPECTIVE
		cam.fov = FOV_TELE if _tele else FOV_WIDE

## 水平（XZ 平面）距离：攻击/在身边判定统一走这个，避开垂直高度差
func _flat_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

## 给 HUD 用：让界面上的「能不能打到」跟真实判定同源
func atk_range() -> float:
	return ATK_RANGE

func _try_attack() -> void:
	_atk_cd = ATK_CD
	var best: Node3D = null
	var best_d := ATK_RANGE
	for n in get_tree().get_nodes_in_group(&"creature"):
		if not is_instance_valid(n) or n is not Node3D:
			continue
		# 跟生物打玩家一样用「水平距离」：玩家胶囊中心比生物原点高约 0.9m，
		# 用 3D 距离会凭空多算这一米，判定永远比看起来短一截（贴脸才打得着）。
		var flat := _flat_dist(global_position, (n as Node3D).global_position)
		if flat < best_d:
			best_d = flat
			best = n as Node3D
	if best == null:
		_last_hit = "空挥"
		return
	# 受击来源取「玩家与它之间偏玩家一侧」的点，才能把它往远处击退
	var from := global_position + (best.global_position - global_position).normalized() * 0.3
	best.call("hurt", ATK_DMG, from)
	_last_hit = "命中 " + String(best.get("_kind"))
