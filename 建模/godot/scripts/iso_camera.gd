# -*- coding: utf-8 -*-
"""相机装置 —— 两档视角：第三人称（高处俯视与越肩已融合）/ 第一人称。

为什么合成一个脚本而不是两个节点：
  玩法侧只认一份「取景参数」——`player.gd` 读 yaw 来把 WASD 转成相机轴，
  `interactor.gd` 从屏幕中心投射线。两档视角如果各挂一个节点，
  这些读方就要写两份分支；合成一处后，切换视角只改 mode，读方完全不用动。

坐标约定：
  yaw   = 0 时相机在目标 +Z 后方，朝 -Z 看
  pitch = **俯角**（正数=相机在目标上方往下看）
  back  = (sin(yaw)cos(pitch), sin(pitch), cos(yaw)cos(pitch))

2026-11-03 融合改造：原来是 ISO（固定 45° 俯角、光标点选）/ THIRD / FIRST 三档，
用户要求「高处视角与第三人称融合，不做 45 度了」。现在第三档就是一台连续可调的
越肩相机：俯角 -72°~78°（往上是仰视、往下拉满是俯视）、距离 1.5~46 m。
45° 不再是默认值，只是这段连续区间里的一个普通位置。
ISO 档已删除 —— 它和「俯角拉到 70°、距离拉到 40 m」在使用上是同一件事，
保留两套只会让玩家在 V 键里多绕一圈。

鼠标：两档都锁定光标，移动鼠标转 yaw / pitch（原来只有非 ISO 才转）。
滚轮只改距离与 FOV，**不联动俯角** —— 玩家刚用鼠标调好角度，不该被滚轮顶掉。

视角切换：V 键循环 THIRD → FIRST → THIRD；1/2 键直选。

命令行覆盖（截图与 A/B 用）：
  --view=third|first  --cam-pitch=  --cam-yaw=  --cam-dist=  --cam-fov=
  兼容旧名：--iso-pitch= / --iso-yaw= / --iso-dist= / --iso-fov= / --view=iso（视为 third）
"""
extends Node3D

## 视角档位。ISO 已并入 THIRD，故只剩两档。
enum View { THIRD, FIRST }

## 俯角范围：-72° 抬头看树冠/屋檐，78° 近乎垂直俯视。
## 上限不做到 90° 是因为正视俯视时相机 up 向量会退化成奇异，
## 而且准星与角色脚下重合、射线选不中东西（拾取走 R 键就近采集）。
const PITCH_DEFAULT := 26.0
const PITCH_MIN := -72.0
const PITCH_MAX := 78.0
const YAW_DEFAULT := 0.0

## 距离：默认 7.4 m 是越肩第三人称的舒适距离；拉到 46 m 就是俯瞰全图。
## 上限沿用原 ISO 档的 34 m 再放宽，够玩家看清楚地形与河道走向。
const DIST_DEFAULT := 7.4
const DIST_MIN := 1.5
const DIST_MAX := 46.0

## FOV：默认 42°（比原 ISO 的 38° 略宽，越肩下能带进更多环境）；
## 拉远时按 dist 线性放宽到 88°，形成「广角俯瞰」的观感。
const FOV_DEFAULT := 42.0
const FOV_MIN := 30.0
const FOV_MAX := 88.0

## 注视点在角色脚底之上的高度（1.34 大约在 simple 素体胸上/肩下，角色不会贴屏幕下沿）
const TARGET_HEIGHT := 1.34
## 右肩偏移：正后方机位下角色正好挡住准星，玩家看不到自己在瞄什么。
## 偏移后角色落在画面左侧，准星前方是空的。
const SIDE_OFFSET := 0.72
## 右肩偏移随距离衰减：拉到 46 m 俯瞰时若还偏 0.72 m，整个画面会明显偏右。
## 从默认距离起算，每远 12 m 衰减到 0。
const SIDE_FADE_DIST := 12.0
## 相机与角色近到这个距离就藏起模型，否则一个 1.78 m 的后背糊满屏幕
const HIDE_DIST := 2.2
## 模型重新显示的迟滞量：距离在阈值上下来回抖时，不能一帧藏一帧显
const HIDE_RESTORE := 0.8
## 遮挡裁剪的侧向探测偏移：树干是细的，只打一条中心射线时，走过树旁会让相机
## 在「贴脸 0.3 m」和「满距 7.4 m」之间来回弹（实测最小 0.30 m），这是行走抖动主因。
## 往两侧各偏 0.35 m 再各打一条平行射线，只要有一条通畅就按满距放机位。
const CLIP_PROBE_SIDE := 0.35
## 命中点往注视点方向留的余量，避免近裁剪面与墙面共面闪烁
const CLIP_MARGIN := 0.3
## 遮挡解除后相机回弹的速度（1/s）。慢回，避免走出树荫时镜头「啪」地弹远
const CLIP_RELEASE := 3.2
## 被遮挡时位置跟随的最低系数：要比常规跟随硬，否则镜头会滞留在墙体内部
const CLIP_IN_EASE := 32.0
## 第一人称眼睛高度（角色胶囊高 1.50、模型头顶 1.44，眼放在 1.40 略低于头顶）
## 第一人称眼高兜底；实际优先读 Player/Head 的本地高度（simple 1.49 / q 1.40）
const FIRST_EYE := 1.40
const MOUSE_SENS := 0.0026
## 注视点竖直方向的临界阻尼时间（秒）。0.12 s 能吃掉 1 m 网格的台阶和上下坡的锯齿，
## 又不至于让人下坡时飘起来。
const FOCUS_TIME := 0.12

## 取景参数（导出给 player.gd / interactor.gd 读，避免各自硬编码一份）
@export var pitch_deg: float = PITCH_DEFAULT
@export var yaw_deg: float = YAW_DEFAULT
@export var dist: float = DIST_DEFAULT
@export var fov: float = FOV_DEFAULT
@export var target_height: float = TARGET_HEIGHT
## 跟随平滑：越大越紧贴。固定视角游戏里相机抖动比跟手更重要，故设得偏高。
@export var follow_speed: float = 12.0

var mode: int = View.THIRD

var _player: Node3D = null
var _cam: Camera3D = null

## 物理帧快照：player.gd 的位移全在 _physics_process 里（60 Hz），相机却在 _process 里跟（144 Hz 屏上每 2.4 帧才动一次）。
## 直接读 global_position 会让相机跟着台阶走，这是走路画面顿挫的第一根因。
var _prev_p := Vector3.ZERO
var _cur_p := Vector3.ZERO
var _has_pp := false
## 竖直方向的临界阻尼状态（只平滑 y；横向交给插值，避免整体延迟）
var _focus_y := 0.0
var _focus_vy := 0.0
## 当前允许的机位距离（从注视点算，已含遮挡裁剪）。-1 = 未初始化
var _clip_d := -1.0
## 模型是否被「相机贴脸」逻辑藏起来（带迟滞，避免阈值附近闪烁）
var _model_hidden := false

## 档位变化时通知 HUD（HUD 只订阅，不反向依赖 mode 变量）
signal mode_changed(mode: int)


func _ready() -> void:
	_cam = get_node_or_null("IsoCam") as Camera3D
	if _cam == null:
		_cam = Camera3D.new()
		_cam.name = "IsoCam"
		add_child(_cam)
	_apply_cmdline()
	_cam.fov = fov
	_cam.near = 0.05
	_cam.far = 600.0
	_cam.current = true
	_player = get_parent().get_node_or_null("Player") as Node3D
	_apply_mouse_mode()
	if _player != null:
		_focus_y = _player.global_position.y + target_height
	# 立即对准一次：避免第一帧相机停在原点把画面拍成黑屏
	_reaim(true)
	print("[cam] mode=%s pitch=%.1f yaw=%.1f dist=%.1f fov=%.1f" % [_mode_name(), pitch_deg, yaw_deg, dist, fov])


func _mode_name() -> String:
	return "first" if mode == View.FIRST else "third"


## 给 HUD 显示用的中文档名（默认字体没有 emoji/图标码位，只用汉字）
func mode_name_zh() -> String:
	return "第一人称" if mode == View.FIRST else "第三人称"


func _apply_cmdline() -> void:
	for a in OS.get_cmdline_user_args():
		var s := String(a)
		# 新名与新名 + 旧名都认：历史截图脚本里写的是 --iso-*，不该因为改名就失效
		if s.begins_with("--cam-pitch=") or s.begins_with("--iso-pitch="):
			pitch_deg = clampf(float(s.substr(s.find("=") + 1)), PITCH_MIN, PITCH_MAX)
		elif s.begins_with("--cam-yaw=") or s.begins_with("--iso-yaw="):
			yaw_deg = wrapf(float(s.substr(s.find("=") + 1)), -180.0, 180.0)
		elif s.begins_with("--cam-dist=") or s.begins_with("--iso-dist="):
			dist = clampf(float(s.substr(s.find("=") + 1)), DIST_MIN, DIST_MAX)
		elif s.begins_with("--cam-fov=") or s.begins_with("--iso-fov="):
			fov = clampf(float(s.substr(s.find("=") + 1)), FOV_MIN, FOV_MAX)
		elif s.begins_with("--view="):
			match s.substr(7):
				"first":
					mode = View.FIRST
				"third", "iso":
					# 旧脚本里的 --view=iso 视作第三人称（ISO 档已并入）
					mode = View.THIRD
		elif s.begins_with("--look-pitch="):
			pitch_deg = clampf(float(s.substr(s.find("=") + 1)), PITCH_MIN, PITCH_MAX)
		elif s.begins_with("--look-yaw="):
			yaw_deg = wrapf(float(s.substr(s.find("=") + 1)), -180.0, 180.0)
		elif s.begins_with("--third-dist="):
			dist = clampf(float(s.substr(s.find("=") + 1)), DIST_MIN, DIST_MAX)


## 两档都锁光标：融合后第三人称也要用鼠标转视角（原来只有非 ISO 才锁）
func _apply_mouse_mode() -> void:
	if DisplayServer.get_name() == "headless":
		return
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func set_mode(m: int) -> void:
	if m == mode:
		return
	mode = m
	# 档位切换后遮挡状态没有意义了（第一人称不裁剪，第三/第一的机位差很远），
	# 重置让下一次 _reaim 重新采样，避免带着旧距离滑过去。
	_clip_d = -1.0
	_model_hidden = false
	_apply_mouse_mode()
	# 切档不硬跳：沿用 _reaim 的指数平滑让相机滑过去；第一人称本来就是贴眼睛，直接落位
	if mode == View.FIRST:
		_reaim(true)
	else:
		_reaim(false, 0.12)
	mode_changed.emit(mode)


func cycle_mode() -> void:
	set_mode(View.FIRST if mode == View.THIRD else View.THIRD)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var k := event as InputEventKey
		# V 循环视角。用物理键码而不是 InputMap 动作 —— 这是个调试/体验开关，
		# 不值得为它改 project.godot 再同步一次默认配置。
		if k.physical_keycode == KEY_V:
			cycle_mode()
		elif k.physical_keycode == KEY_1:
			set_mode(View.THIRD)
		elif k.physical_keycode == KEY_2:
			set_mode(View.FIRST)
		elif k.is_action(&"mouse_capture"):
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else Input.MOUSE_MODE_CAPTURED
	elif event is InputEventMouseMotion:
		# 两档共用一份 yaw / pitch：从第三人称切到第一人称时朝向是连续的，
		# 不会出现「一按 V 就面朝另一边」的割裂感。
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			var mm := event as InputEventMouseMotion
			yaw_deg = wrapf(yaw_deg - mm.relative.x * MOUSE_SENS * 57.29578, -180.0, 180.0)
			# 鼠标上推 = 抬头 = 俯角变小
			pitch_deg = clampf(pitch_deg + mm.relative.y * MOUSE_SENS * 57.29578,
					PITCH_MIN, PITCH_MAX)


## 每物理帧记一次玩家位置，供渲染帧插值（fixed timestep interpolation）
func _physics_process(_delta: float) -> void:
	if _player == null:
		_player = get_parent().get_node_or_null("Player") as Node3D
	if _player == null:
		return
	if not _has_pp:
		_prev_p = _player.global_position
		_cur_p = _prev_p
		_has_pp = true
		return
	_prev_p = _cur_p
	_cur_p = _player.global_position


## 渲染帧用的玩家位置：在上一物理帧与本物理帧之间按 Engine 给出的插值分数取中。
## 迟到一物理帧（60 Hz 下 16.7 ms），但换来了完全连续的跟随轨迹。
##
## 2026-11-20：优先问玩家自己（`player.gd::render_position()`）——
## 模型在渲染帧里也按同一个函数补偿，两者是同一个表达式，相对位移恒为 0。
## 以前只有相机插值、模型跟着物理帧硬跳，走路每 2~3 帧锯齿一次，
## 飞行（14 m/s，一帧 23 cm）每帧差 16.7 px。下面这段是本脚本自己记快照的旧路径，
## 留给没有 `render_position()` 的玩家实现（glb 时代的旧控制器）。
func _hero_pos() -> Vector3:
	if _player == null:
		return Vector3.ZERO
	if _player.has_method("render_position"):
		return _player.call("render_position")
	if not _has_pp:
		return _player.global_position
	var f := clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0)
	return _prev_p.lerp(_cur_p, f)


## Unity SmoothDamp 的一维版：无过冲的临界阻尼。返回 (x = 新位置, y = 新速度)。
func _smooth_damp_y(cur: float, target: float, vel: float, smooth_time: float, delta: float) -> Vector2:
	var st := maxf(0.0001, smooth_time)
	var omega := 2.0 / st
	var x := omega * delta
	var e := 1.0 / (1.0 + x + 0.48 * x * x + 0.235 * x * x * x)
	var ch := cur - target
	var v := (vel - omega * ch) * e
	return Vector2(target + (ch + v * delta) * e, v)


func _first_eye_height() -> float:
	if _player != null:
		var h := _player.get_node_or_null("Head") as Node3D
		if h != null:
			return h.position.y
	return FIRST_EYE

func _process(delta: float) -> void:
	_reaim(false, delta)


## 每帧把相机摆到正确位置。
## snap=true 时不过渡（初始化用），否则按 follow_speed 插值位置，朝向始终精确。
func _reaim(snap: bool, delta: float = 0.0) -> void:
	if _player == null:
		_player = get_parent().get_node_or_null("Player") as Node3D
		if _player == null:
			return
	var p := _hero_pos()
	# 单一写入者：这一帧相机用哪个 p 摆机位，就让模型也用哪个 p。
	# 两边各算一套插值位置时，取样时刻差在物理帧边界上会变成「模型每几帧双倍步进」，
	# 屏幕上就是人物抖（探针 2026-11-20 实测飞行时屏幕 y 每 5 帧跳 8.5 px）。
	if _player.has_method("apply_render_pos"):
		_player.call("apply_render_pos", p)
	var yaw := deg_to_rad(yaw_deg)
	if mode == View.FIRST:
		# 第一人称不做位置平滑：视角一帧延迟就会让人晕
		global_position = p + Vector3(0.0, _first_eye_height(), 0.0)
		rotation = Vector3(-deg_to_rad(pitch_deg), yaw, 0.0)
		if _cam != null:
			_cam.fov = fov
		return
	# ---- 第三人称：一台连续可调的越肩相机 ----
	var pitch := deg_to_rad(clampf(pitch_deg, PITCH_MIN, PITCH_MAX))
	var back := Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
	# 右肩偏移随距离衰减（拉远俯瞰时画面不该整体偏右）
	var side := SIDE_OFFSET * clampf(1.0 - (dist - DIST_DEFAULT) / SIDE_FADE_DIST, 0.0, 1.0)
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	# 竖直方向单独走临界阻尼：地形是 1 m 网格的三角面，走三角边时脚底 y
	# 会一帧跳几厘米，直接塞进注视点就是走路时画面上下震。
	var fy := p.y + target_height
	if snap or delta <= 0.0:
		_focus_y = fy
		_focus_vy = 0.0
	else:
		var r := _smooth_damp_y(_focus_y, fy, _focus_vy, FOCUS_TIME, delta)
		_focus_y = r.x
		_focus_vy = r.y
	var tgt := Vector3(p.x, _focus_y, p.z) + right * side
	var want := tgt + back * dist
	# 防止相机钻进地形/树干：沿视线往回缩到第一个遮挡点之前。
	# 结果再走一遍迟滞：遮挡出现时要快（不然会穿模），遮挡解除后要慢（不然会弹跳）。
	_clip_d = _clip_distance(tgt, want, right, delta, snap)
	# 物理空间还没就绪时（极早期帧）函数会原样返回、不写状态；这里兜底成满距，
	# 否则 _clip_d 会保持 -1，机位会被算到角色正前方去。
	if _clip_d < 0.0:
		_clip_d = dist
	_clip_d = minf(_clip_d, dist)
	var safe := tgt + back * _clip_d
	var cur_d := global_position.distance_to(tgt)
	if snap:
		global_position = safe
	else:
		# 拉得越远越要稳：46 m 外还按 12 的系数追会晃得人眼晕，
		# 近处又需要跟手，所以按 dist 反比调平滑系数
		var ease := follow_speed * clampf(DIST_DEFAULT / maxf(dist, 0.1), 0.55, 1.6)
		# 需要内缩（被墙/石挡到）时跟得更硬，避免镜头在障碍物里滞留几帧
		if _clip_d + 0.05 < cur_d:
			ease = maxf(ease, CLIP_IN_EASE)
		var k := 1.0 - exp(-ease * delta)
		global_position = global_position.lerp(safe, clampf(k, 0.0, 1.0))
	# 贴脸时藏模型：用带迟滞的开关，距离在 HIDE_DIST 附近抖动也不会闪
	if _model_hidden:
		if _clip_d > HIDE_DIST + HIDE_RESTORE:
			_model_hidden = false
	elif _clip_d < HIDE_DIST:
		_model_hidden = true
	if _player.has_method("set_model_visible"):
		_player.call("set_model_visible", not _model_hidden)
	if global_position.distance_squared_to(tgt) > 0.0001:
		look_at(tgt, Vector3.UP)
	if _cam != null:
		# FOV 跟距离联动：贴着肩膀 42°，拉成俯瞰时放宽到 88°
		_cam.fov = clampf(FOV_DEFAULT + (dist - DIST_DEFAULT) * 0.22, FOV_MIN, FOV_MAX)


## 第三人称相机别穿墙：从注视点向机位方向打射线，返回允许的机位距离。
## 为什么要三条平行射线：树干只有 0.2~0.4 m 粗，中心射线一蹭到就把镜头拉到贴脸，
## 角色走一路镜头就在 0.3 m 和 7.4 m 之间来回弹。往两侧各偏 CLIP_PROBE_SIDE 再打两条，
## 只要有一条通畅就按满距放 —— 树干从画面边缘扫过是正常遮挡，不该顶相机。
## 距离再做迟滞：遮挡突然出现时立刻内缩（不能穿模），解除后按 CLIP_RELEASE 慢慢回弹。
func _clip_distance(from: Vector3, to: Vector3, side_axis: Vector3, delta: float, snap: bool) -> float:
	var want_d := from.distance_to(to)
	var space := get_world_3d().direct_space_state
	if space == null or want_d < 0.001:
		return want_d
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collision_mask = 1
	q.exclude = []
	if _player is CollisionObject3D:
		q.exclude = [(_player as CollisionObject3D).get_rid()]
	var off := side_axis.normalized() * CLIP_PROBE_SIDE
	var free := false
	var center_d := -1.0
	for i in 3:
		var o := Vector3.ZERO if i == 0 else (off if i == 1 else -off)
		q.from = from + o
		q.to = to + o
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			# 任意一条通畅（尤其侧向）：视线没被细长物体堵死，按满距放机位
			free = true
			break
		if i == 0:
			center_d = from.distance_to(hit["position"])
	var raw_d := want_d
	if not free:
		# 三条全被挡（地形/崖壁/大石）才真正裁剪，宁可贴脸也不穿模
		raw_d = maxf(CLIP_MARGIN, center_d - CLIP_MARGIN)
	# ---- 迟滞 ----
	if snap or delta <= 0.0 or _clip_d < 0.0:
		_clip_d = raw_d
	elif raw_d < _clip_d:
		_clip_d = raw_d
	else:
		_clip_d = lerpf(_clip_d, raw_d, 1.0 - exp(-CLIP_RELEASE * delta))
		if raw_d - _clip_d < 0.02:
			_clip_d = raw_d
	return _clip_d


## 滚轮缩放：第三人称改距离（FOV 由 _reaim 按距离联动），第一人称只改 FOV
func zoom(steps: float) -> void:
	if mode == View.FIRST:
		fov = clampf(fov - steps * 3.0, FOV_MIN, FOV_MAX)
		if _cam != null:
			_cam.fov = fov
	else:
		# 不联动俯角：玩家刚用鼠标调好角度，不该被滚轮顶掉
		dist = clampf(dist - steps * 1.6, DIST_MIN, DIST_MAX)


## 给 interactor 用：从屏幕点发射线的世界方向
func screen_ray(screen_pos: Vector2) -> Array:
	if _cam == null:
		return []
	var origin := _cam.project_ray_origin(screen_pos)
	var dir := _cam.project_ray_normal(screen_pos)
	return [origin, dir]


## 给 interactor / HUD 用：当前视角下「准星」在屏幕上的位置
## 两档都用屏幕正中（融合后第三人称也靠鼠标转视角，光标已锁）
func aim_point() -> Vector2:
	var vp := get_viewport()
	if vp == null:
		return Vector2.ZERO
	return vp.get_visible_rect().size * 0.5
