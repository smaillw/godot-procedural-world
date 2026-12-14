# -*- coding: utf-8 -*-
"""角色控制器 —— 支持三种视角（固定斜视 / 第三人称 / 第一人称）。

与旧的纯 iso 版本的区别：
  1. **移动轴随视角走**：
     · iso    → WASD 走**屏幕轴**（W 永远让角色往画面上方走）
     · third/first → WASD 走**相机朝向**（W 往前，A 左平移）
  2. **鼠标用途随视角走**：
     · iso    → 光标点选（相机不动）
     · third/first → 鼠标转视角（光标锁进窗口），角色朝相机朝向转身
  3. 第一人称隐藏自身模型；第三人称显示。

按键全部走 project.godot 的 InputMap（move_forward/back/left/right、jump、
descend、fly_toggle、mouse_capture、interact、sprint），视角切换键由 iso_camera.gd 处理。
  · sprint（Shift，2026-11-28 加）= 地面冲刺：WALK_SPEED 5.2 → SPRINT_SPEED 8.6，
    必须真在推方向才生效，飞行/游泳/击退期间不叠速。模型侧走路 5.2 播 walk、
    冲刺 8.6 播 run（门槛 6.4，见 simple_survivor.gd）。

例外是鼠标右键：它**没有**进 InputMap（左键已被 interact 的 button_index:1 占用，
右键 button_index:2 全工程空闲），所以这里直接按 button_index 判，做「吃喝」。
"""
extends CharacterBody3D

const WALK_SPEED := 5.2
## 冲刺（按住 Shift）：地面移动速度翻上去，动画自动切 run 档、步频跟着加快。
## 只在地面生效 —— 飞行/游泳各自有速度，不再叠一层，免得空中按错键突然窜。
const SPRINT_SPEED := 8.6
const FLY_SPEED := 14.0
const JUMP_V := 6.0
const GRAVITY := 18.0
## 游泳（2026-11-07）：没有这一层时，走进潭/湖会一路踩到湖底，
## 镜头跟着沉到水面之下（画面上半是水、下半是湖底）。
## 玩家原点在脚底（world.tscn：胶囊中心 0.7875、Head 在 1.49），所以浮力直接把
## 脚底按在水面下 SWIM_FEET，头露出约 0.45 m。
const SWIM_SPEED := 3.0
const SWIM_DEPTH := 1.2      # 水深超过此值才进入游泳（浅滩照常走）
const SWIM_FEET := 1.15      # 游泳时脚底沉在水面下的深度
const SWIM_UP := 3.0
const SWIM_DOWN := 2.2
## 转身平滑（弧度/秒的量级感；用指数插值所以单位只是速度系数）
const TURN_SPEED := 16.0
## 贴地用的恒定下压速度（m/s）。
## 2026-11-03 修：旧版用 _stick_to_ground() 每帧把 global_position.y 直接按到
## 「射线命中面 + FOOT_LIFT(8cm)」并清零 velocity.y，角色永远悬在碰撞面之上，
## move_and_slide() 永远碰不到地 → is_on_floor() 恒为 false → 跳跃分支永不执行
## （用户报「无法跳跃」），斜坡判定也退化成"撞墙"（下水后上不了岸）。
## 现在改成给一个很小的向下速度，接触交给物理引擎自己维持。
const GROUND_STICK_V := 2.0
## 受击击退：水平速度 + 持续时间。只持续 0.22 s，
## 不打断移动手感，但足够让玩家读出「这一下被顶到了」。
const KNOCK_SPEED := 7.0
const KNOCK_TIME := 0.22

var _knock_t := 0.0
var _knock_v := Vector3.ZERO

var fly := false
var swimming := false
## 本帧的本地水位（_update_swim 写入）：潭/湖有独立水位，不能用全局 WATER_Y
var _water_y := NAN
var _iso: Node3D = null
var _face_yaw := 0.0
## 朝向是否已经初始化过（出生第一帧还没有移动方向，先朝相机前方，之后保持）
var _face_set := false
var _stand_y := 0.0
## 自身模型（PlayerModel 节点，由 world_gen._place_player() 挂上来）
var _model: Node3D = null
## 上一帧的视角，用来在切换时纠正鼠标模式/模型可见性
var _last_mode := -1
## 角色动画（带骨骼的 glb 里由 glTF 导入生成：AnimationPlayer 里含 walk / idle）
var _anim: AnimationPlayer = null
var _anim_cur := ""
## 走路动画的「自然步频」参考速度：动画 24 帧 1 秒一个完整步态循环，
## 步幅约 0.5m/半循环 → 约 2.6 m/s 时脚不打滑。实际速度更快时按比例提播放速率，
## 上限 2.0 倍（再快就变成原地抽腿，反而不自然）。
const ANIM_REF_SPEED := 2.6
## 脚步节拍：走过的水平距离累计到这么多就响一声。
## 按距离而不是按时间 —— 慢走时脚步自然稀，起步/急停时不会空响一下。
## 5.2 m/s 的走速对应约 3.2 步/秒，和真人小跑的步频同量级。
const STEP_LEN := 1.6
## 低于这个速度不响：蹭着走 / 贴着墙推，不该有脚步声。
const STEP_MIN_V := 0.8

## ---- 身体姿态（2026-11-03 加）----
## 动画只解决「手脚怎么摆」，站桩式的躯干还是僵硬：走路时整个人像根杆、
## 转弯瞬间不侧倾、落地完全没有反馈。下面这组量全部只作用在 PlayerModel
## 这个子节点上（碰撞胶囊在 Player 根上），所以无论怎么扭都不会把角色卡进地形；
## 而且都是指数回正的，松手/停步后立刻归零，不会留下歪斜。
var _lean_fwd := 0.0      # 躯干前倾角（弧度，正 = 朝 +Z，即面朝方向）
var _lean_side := 0.0     # 转弯侧倾角（弧度）
var _squash := 0.0        # 落地压缩量 0..0.6，越跳越高
## 离地计时（2026-11-20 第九轮「抖动」）。
## `is_on_floor()` 在走斜坡、下台阶、踩台阶边的时候会单帧报 false。旧版用
## `_was_floor` 直接判「刚落地」，掉一帧就触发一次落地压缩脉冲 —— 走下坡时整个人
## 每隔几帧压一下。改成累计满 60 ms 才算真腾空。
var _air_t := 0.0
var _fall_v := 0.0        # 本帧下落速度（落地冲击用）
var _bob_phase := 0.0     # 步态相位（走路起伏）
## 脚步距离累计（见 STEP_LEN 注释）
var _step_acc := 0.0
## 起伏/摆胯的幅度权重 0..1。旧版 bob 写成 `sin(...) if (moving and on_floor) else 0.0`，
## 条件一变就是跳 0：起步、停步、落地那一帧整个人瞬移 3 cm，看起来就是「抖一下」。
var _move_amt := 0.0
var _breathe := 0.0       # 待机呼吸相位
var _model_scale0 := Vector3.ONE
var _model_pos0 := Vector3.ZERO
## 姿态算出来的模型本地位置（不含渲染补偿）。`_process` 每次把它和补偿一起写回 `_model.position`。
var _posture_pos := Vector3.ZERO

## ---- 渲染帧位置补偿（2026-11-20，修「人物抖动」）----
## 为什么需要：相机在 `_process` 里按**物理帧插值**跟随（`iso_camera._hero_pos()`），
## 但角色模型是 Player 的子节点，渲染位置只在 `_physics_process` 里更新 —— 也就是
## 60 Hz 一格一格跳。两者相差一整个物理帧的位移：走路 5.2 m/s 是 8.7 cm，
## 飞行 14 m/s 是 23 cm。镜头在平滑地滑，人在一格一格跳，屏幕上就是每秒 60 次的锯齿。
##
## 量过（tools_scratch/jitter_probe.tscn + _analyze_jitter.py）：
##   · 走路：角色屏幕 y 每 2~3 帧「下滑 1 px、跳上 6 px」，帧间差正负交替 131/259
##   · 飞行：屏幕 y 每帧差 16.7 px（峰值 43 px），几乎天天在抖
## 修法：把相机用的那个插值位置（`render_position()`）也对模型应用一次，
## 相机与模型的渲染位置变成同一个表达式，相对位移恒为 0。
var _rp_prev := Vector3.ZERO
var _rp_cur := Vector3.ZERO
var _rp_ok := false
## 滤波后的渲染位置。物理帧 60 Hz / 渲染 ~75 Hz 的比例不是整数，任何「在物理帧之间取相位」
## 的写法都会得到不均匀的步长（实测一帧 0.175 m、下一帧 0.233 m，33% 的速度纹波）。
## 相机有自己的跟随平滑，模型没有 —— 于是就出现「角色相对镜头一帧一跳」。
## 这里先把这个值滤波成连续速度，**相机和模型都读滤波后这一份**，相对位移才真正为 0。
var _rp_smooth := Vector3.ZERO
var _rp_smooth_ok := false
const RP_SMOOTH := 30.0

@onready var head: Node3D = $Head

func _ready() -> void:
	# 其他系统（survival / tools / HUD）都用组发现玩家：
	# 截图脚本/测试把 world 当子节点挂时 current_scene 不是 world，按路径找不到 Player。
	add_to_group(&"player")
	_iso = get_parent().get_node_or_null("IsoCamera") as Node3D
	# 鼠标模式交给 iso_camera 统一管：融合后两档都锁定光标，
	# 这里再设一次 VISIBLE 会把它的设置顶掉。
	# 贴地参数：snap 让下坡时脚不离开地面；上限角从 45° 放到 50°，
	# 免得河岸缓坡/起伏地形上斜着走时被判成墙（实测岸坡接触法线 57.6°）。
	floor_snap_length = 0.35
	floor_max_angle = deg_to_rad(50.0)
	_stand_y = global_position.y
	# 隐藏第一人称用的准星射线：屏幕点选由 interactor 自己投影，不走这条射线
	var ray := get_node_or_null("Head/TargetRay") as RayCast3D
	if ray != null:
		ray.enabled = false
	if head != null:
		head.rotation = Vector3.ZERO

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		# 固定视角里滚轮是缩放取景；第一/第三人称里也保留（改 FOV / 肩后距离）
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and _iso != null:
			_iso.call("zoom", -float(mb.factor))
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and _iso != null:
			_iso.call("zoom", float(mb.factor))
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			_try_eat_drink()
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.is_action(&"fly_toggle"):
			fly = not fly
			velocity = Vector3.ZERO

## 右键「吃喝」的候选顺序：越顶饱的越先吃。
## 背包里同时存着熟肉和浆果时，玩家按右键的意图是「吃顿好的」，不是「啃两颗浆果」，
## 所以顺序按饱食度从高到低排（数值见 survival.gd 的 FOOD 表）。
## 这里只列键名，能不能吃、扣几份、回多少全交给 survival.eat() 判：
## 它查 FOOD 表，不认识的键直接返回 false 且**不消耗任何东西**，所以列多几个别名是安全的。
## 2026-11-04 修：上一版把 bread(25)/cooked_mushroom(14) 排在生肉(12) 之后，
## 与上面「按饱食度从高到低」的约定自相矛盾——背包里同时有面包和生肉时会先啃生肉。
## 现在严格降序：熟肉30 > 面包25 > 烤菇14 > 生肉12 > 生菇/浆果8。
## 顺序必须与 survival.gd 的 FOOD 表数值一致，改数值时同步改这里。
const EAT_PRIORITY := [
	"cooked_meat", "meat_cooked",
	"bread",
	"cooked_mushroom",
	"raw_meat", "meat_raw", "meat",
	"mushroom", "mushrooms", "berry", "berries",
]

## 右键：先试「吃」，全都吃不到才试「喝」。
## 为什么吃优先：渴和饿的流速不同（口渴 0.093/s 比饥饿 0.069/s 快），但真正
## 卡住玩家的是「站在水边却按了右键没反应」——水边一定有水可喝，而食物得自己带，
## 所以先消耗带在身上的东西，喝水留作兜底，这样一次右键的行为在两种场合都符合直觉。
## 为什么不做「没吃到就弹提示」：HUD 的 notice 是 tools/building 的私有信号，
## 没有公开入口（见 hud.gd 的 _on_notice）；而且 survival 刻意不定义全局事件总线，
## 失败反馈由 ate 信号与 eat/drink 音效承担，这里再插一层只会制造反向依赖。
func _try_eat_drink() -> void:
	var sv := get_tree().get_first_node_in_group(&"survival")
	if sv == null:
		return
	var inv := get_tree().get_first_node_in_group(&"inventory")
	if inv != null and inv.has_method("count_of") and sv.has_method("eat"):
		for kind in EAT_PRIORITY:
			if int(inv.call("count_of", kind)) <= 0:
				continue
			if bool(sv.call("eat", kind)):
				return
	# 没有正餐时，热石是冷地的兜底：体温不满才消耗，满了继续走喝水。
	if sv.has_method("use_heat_stone") and bool(sv.call("use_heat_stone")):
		return
	if sv.has_method("drink"):
		sv.call("drink")

## 生物命中玩家：扣血 + 击退。survival 内的无敌帧会挡掉连击，
## 这里用「扣血前后是否变化」判断这一下是否真的生效，避免被吞掉还乱击退。
func apply_hit(dmg: float, from: Vector3) -> void:
	var sv := get_tree().get_first_node_in_group(&"survival")
	if sv == null or not sv.has_method("damage"):
		return
	var before := float(sv.get("hp"))
	sv.call("damage", dmg, "creature")
	if float(sv.get("hp")) >= before - 0.01:
		return
	var away := global_position - from
	away.y = 0.0
	if away.length_squared() < 0.0001:
		away = Vector3(0.0, 0.0, 1.0)
	_knock_v = away.normalized() * KNOCK_SPEED
	_knock_t = KNOCK_TIME

func _is_dead() -> bool:
	var sv := get_tree().get_first_node_in_group(&"survival")
	return sv != null and sv.has_method("is_dead") and bool(sv.call("is_dead"))

## 地形查询的宿主节点（缓存）。world_gen 在 _ready 里加了 &"world_gen" 组；
## 截图/测试脚本把 world 挂成子节点时 current_scene 不是它，所以先按组找。
var _world: Node = null

func _world_node() -> Node:
	if _world != null and is_instance_valid(_world):
		return _world
	_world = get_tree().get_first_node_in_group(&"world_gen")
	if _world == null:
		var sc := get_tree().current_scene
		if sc != null and sc.has_method("terrain_height_at"):
			_world = sc
	return _world

func _terrain_h(x: float, z: float) -> float:
	var w := _world_node()
	if w == null or not w.has_method("terrain_height_at"):
		return NAN
	return float(w.call("terrain_height_at", x, z))

## 本地水位：景点潭/湖用自己的水位（world_gen.water_level_at），其余地方是全局 WATER_Y。
func _water_level(x: float, z: float) -> float:
	var w := _world_node()
	if w == null or not w.has_method("water_level_at"):
		return NAN
	return float(w.call("water_level_at", x, z))

## 游泳判定：脚下水深够（踩不到底）且身体已经沉到水面附近才进入游泳态。
## 只判水深的话，站在 1.3 m 深的潭边岸上会被瞬间判成游泳、人被抬离地面。
func _update_swim() -> void:
	var p := global_position
	var wl := _water_level(p.x, p.z)
	var gh := _terrain_h(p.x, p.z)
	_water_y = wl
	if is_nan(wl) or is_nan(gh):
		swimming = false
		return
	var was := swimming
	swimming = (wl - gh) > SWIM_DEPTH and p.y < wl - 0.45
	# 入水那一下：原来是静默切态，人从岸上走进湖里听不出任何变化
	if swimming and not was:
		_sfx("splash")

## 重生：回到**本局真实出生营地**并清掉速度/击退。
## 2026-12-02：原来固定写死 (2049,1274)，但世界出生点是每局随机选的
## （world_gen.SPAWN_XZ 是 var）。随机出生时死亡会被扔到几百米外的旧点位。
## 现在优先问 world_gen.spawn_point()，缺失时才退回旧默认坐标。
func respawn() -> void:
	var target := Vector3(2049.0, 3.0, 1274.0)
	var w := _world_node()
	if w != null:
		if w.has_method("spawn_point"):
			target = w.call("spawn_point")
		elif w.has_method("terrain_height_at"):
			target.y = float(w.call("terrain_height_at", 2049.0, 1274.0)) + 1.2
	global_position = target
	velocity = Vector3.ZERO
	_knock_t = 0.0
	_knock_v = Vector3.ZERO
	fly = false
	swimming = false
	_water_y = NAN
	_stand_y = target.y
	# 传送后必须丢掉插值状态，否则模型会从旧位置「滑」到新位置
	_rp_ok = false
	_rp_smooth_ok = false

## 当前视角档位（0=iso 1=third 2=first）。iso_camera.gd 的 View 枚举同序。
func _view_mode() -> int:
	if _iso == null:
		return 0
	return int(_iso.get("mode"))

## 屏幕轴 → 世界方向。融合改造后只剩两档，两档都按相机朝向走，
## 所以这个函数已不再被 _physics_process 使用（保留是因为历史截图脚本与
## 外部调试代码可能还在引用）。新代码请用 _camera_basis()。
func _screen_basis() -> Array:
	var yaw := 0.0
	if _iso != null:
		yaw = deg_to_rad(float(_iso.get("yaw_deg")))
	# 画面上方（往屏幕里走）：-Z 旋转 yaw
	var up_dir := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var right_dir := Vector3(cos(yaw), 0.0, -sin(yaw))
	return [up_dir.normalized(), right_dir.normalized()]

## 相机朝向轴 → 世界方向（第一/第三人称用）。
## 前进方向取「相机看的方向投影到地面」，这样抬头低头不影响走路。
func _camera_basis() -> Array:
	var yaw := 0.0
	if _iso != null:
		yaw = deg_to_rad(float(_iso.get("yaw_deg")))
	# 相机 yaw=0 朝 -Z 看 → 前进 = (-sin(yaw), 0, -cos(yaw))
	var fwd := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	return [fwd.normalized(), right.normalized()]

func _physics_process(delta: float) -> void:
	_sync_view()
	var input := Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_back")
	# 死亡后不再吃移动输入，但保留重力，避免尸体悬空。
	if _is_dead():
		input = Vector2.ZERO
	var b := _camera_basis()
	var fwd: Vector3 = b[0]
	var right_dir: Vector3 = b[1]
	# Input.get_vector 的 y 轴向上为正（W = -1），所以 fwd 乘 -input.y
	var dir := (right_dir * input.x + fwd * -input.y)
	if dir.length() > 1.0:
		dir = dir.normalized()
	var speed := FLY_SPEED if fly else (SWIM_SPEED if swimming else WALK_SPEED)
	# Shift 冲刺：必须真在推方向才加速（原地按住 Shift 不会空跑），
	# 而且只在陆地 —— 飞行、游泳、被击退期间都不进这一支。
	if not fly and not swimming and _knock_t <= 0.0 \
			and dir.length() > 0.05 and Input.is_action_pressed(&"sprint"):
		speed = SPRINT_SPEED
	var planar := dir * speed
	# 受击击退期间用击退速度盖住输入，并随时间衰减；结束后自动回到正常移动。
	if _knock_t > 0.0:
		_knock_t = maxf(0.0, _knock_t - delta)
		planar = _knock_v
		_knock_v = _knock_v.move_toward(Vector3.ZERO, 22.0 * delta)
	if fly:
		var v := planar
		if Input.is_action_pressed(&"jump"):
			v.y += FLY_SPEED
		if Input.is_action_pressed(&"descend"):
			v.y -= FLY_SPEED
		velocity = v
	else:
		_update_swim()
		# 水平加速：原来是直接赋值 —— 按一下就走满速、松手立刻刹停，像贴图在滑。
		# 给一阶加速（地面 11/s ≈ 90ms 到位，空中 5/s 保留一点飘），起步和收步都有个过程。
		# 击退期间必须直接赋值，否则击退会被这层平滑磨成「轻轻推一下」。
		if _knock_t > 0.0:
			velocity.x = planar.x
			velocity.z = planar.z
		else:
			var k_acc := 1.0 - exp(-(11.0 if is_on_floor() else 5.0) * delta)
			velocity.x = lerpf(velocity.x, planar.x, k_acc)
			velocity.z = lerpf(velocity.z, planar.z, k_acc)
		if swimming:
			# 浮力把脚底回正到水面下 SWIM_FEET：跳键上浮、下潜键下潜，
			# 其余时候自然浮回水面（深度越大回正越快，但夹在 ±SWIM_UP/DOWN 内）。
			var target := _water_y - SWIM_FEET
			var vy := (target - global_position.y) * 3.0
			if Input.is_action_pressed(&"jump"):
				vy += SWIM_UP
			if Input.is_action_pressed(&"descend"):
				vy -= SWIM_DOWN
			velocity.y = clampf(vy, -SWIM_DOWN, SWIM_UP)
		elif not is_on_floor():
			velocity.y -= GRAVITY * delta
		elif Input.is_action_pressed(&"jump"):
			# 起跳音只在按下的那一帧响：按住不放会每帧重进这个分支
			if Input.is_action_just_pressed(&"jump"):
				_sfx("jump")
			velocity.y = JUMP_V
		else:
			# 站着/走路时保持向下压：velocity.y=0 会让角色停在碰撞面之上，
			# is_on_floor() 就永远是 false（跳跃与爬坡全部失效的元凶）。
			velocity.y = -GROUND_STICK_V
	move_and_slide()
	if not fly:
		_stick_to_ground(delta)
	# 动画步频也按实际速度走，不然起步瞬间动画已经在全速跑
	_drive_anim(Vector2(velocity.x, velocity.z).length())
	# 朝向：
	# · 第一人称锁死在相机 yaw 上（不然近处那双手会朝着别的方向走）
	# · 第三人称改成**面向移动方向**（MC 那样按 A 就真的转身朝左），
	#   只有站着不动时才保留上一次的朝向。旧版是「永远面向相机前方」，
	#   所以按 A/D 只会横着平移、身体一动不动，读起来像螃蟹。
	if _iso != null:
		var yaw_deg := float(_iso.get("yaw_deg"))
		if _view_mode() == 1:
			_face_yaw = deg_to_rad(yaw_deg) + PI
		elif planar.length() > 0.35:
			# 模型正面朝本地 +Z，rotation.y=θ 把它转到 (sinθ, cosθ)
			_face_yaw = atan2(planar.x, planar.z)
			_face_set = true
		elif not _face_set:
			# 出生后第一次站定：先朝相机前方，之后站着不动就保持上次朝向
			_face_yaw = deg_to_rad(yaw_deg) + PI
			_face_set = true
	_smooth_face(delta)
	_update_posture(delta, planar)
	_tick_step(delta, fly)
	# 记下这一物理帧的位移，供 `render_position()` 在渲染帧里取中（必须在 move_and_slide 之后）
	_rp_prev = _rp_cur if _rp_ok else global_position
	_rp_cur = global_position
	_rp_ok = true

## 渲染帧用的位置：上一物理帧与本帧之间按 Engine 给出的插值分数取中，再过一道一阶滤波。
## 相机（`iso_camera._hero_pos()`）和模型（`iso_camera` 每帧推给 `apply_render_pos()`）
## **必须**用这同一个函数，只要有一边不用，两边就会相差一整个物理帧的位移，屏幕上就是锯齿。
func render_position() -> Vector3:
	if not _rp_ok:
		return global_position
	var raw := _rp_prev.lerp(_rp_cur, clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0))
	# 第一人称不做滤波：那是「眼睛」的位置，滤波会让人 14 m/s 飞行时视野落在身体后面
	# 0.47 m，松手还会再滑一段。第一人称宁可保留一点步进不均，也不要延迟。
	if _view_mode() == 1 or not _rp_smooth_ok:
		return raw
	return _rp_smooth

## 只做一件渲染帧的事：推进上面那个滤波器。
## 姿态（bob / sway / 落地压缩 / 前倾侧倾）仍在 `_physics_process` 里算。
func _process(delta: float) -> void:
	if not _rp_ok:
		return
	var raw := _rp_prev.lerp(_rp_cur, clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0))
	if not _rp_smooth_ok:
		_rp_smooth = raw
		_rp_smooth_ok = true
		return
	_rp_smooth = _rp_smooth.lerp(raw, clampf(1.0 - exp(-RP_SMOOTH * delta), 0.0, 1.0))

## 由 `iso_camera._reaim()` 每渲染帧调用：把模型挪到相机算出来的那个插值位置。
## 相机自己也用同一个 `p` 摆放机位，所以模型与镜头的相对位移在这一帧里是 0。
func apply_render_pos(p: Vector3) -> void:
	if _model == null or not is_instance_valid(_model) or not _model.is_inside_tree():
		return
	_model.position = _posture_pos + to_local(p)

## 脚步声：按「走过的水平距离」触发，不是定时器。
## 之前这里完全没有脚步声 —— `step_grass` 这条音效做好了却没人调，走路是无声的，
## 第一人称尤其明显（画面在动、耳朵是静的）。按距离而不是按时间：
## 慢走脚步自然稀，起步与急停不会空响；`STEP_MIN_V` 以下不响（蹭墙推不该有脚步）。
## 飞行和游泳不响：一个在空中，一个在水里，用草地脚步音都不对。
func _tick_step(delta: float, fly: bool) -> void:
	var hv := Vector2(velocity.x, velocity.z).length()
	if fly or hv < STEP_MIN_V:
		_step_acc = 0.0
		return
	# 泳姿也要有节奏：水面切换后本来无声，水里走起来一样是"人"在动
	if not swimming and not is_on_floor():
		_step_acc = 0.0
		return
	_step_acc += hv * delta
	if _step_acc < STEP_LEN:
		return
	_step_acc = 0.0
	var sid := "step_" + _surface()
	# 涉水本来就比踩土轻：整条音 0.30 峰值 + 3D 无定位，不压一点会盖住别的
	_sfx(sid, -4.0 if sid == "step_water" else 0.0)

## 脚下的材质名，交给 `world_gen.surface_at()`。取不到世界就按草地——
## 草甸是本图最大的地貌，猜错的代价最小。
## 每步只采样一次（3 次/秒），比每帧查询省 60 倍。
func _surface() -> String:
	var w := _world_node()
	if w == null or not w.has_method("surface_at"):
		return "grass"
	return String(w.call("surface_at", global_position.x, global_position.z))

## 音效走组发现，没有 audio 系统时静默 —— 玩家的移动不依赖音效。
## vol_db 只给"力度分级"用（落地、入水），默认 0 dB。
func _sfx(id: String, vol_db := 0.0) -> void:
	var a := get_tree().get_first_node_in_group(&"audio")
	if a != null and a.has_method("play"):
		a.play(id, Vector3.ZERO, vol_db)

## 身体姿态：走路前倾、转弯侧倾、落地压缩、滞空舒展、步行起伏。
## 全部作用在 PlayerModel 子节点上（碰撞胶囊在 Player 根上），改姿态不会把角色卡进地形；
## 每个量都按指数回正，松开方向键后立刻归位，不会留下歪斜。
func _update_posture(delta: float, planar: Vector3) -> void:
	if _model == null:
		_model = get_node_or_null("PlayerModel") as Node3D
	# 游泳也按「着地」处理：否则每帧都在累积 _fall_v，出水那一刻会弹一次假的落地压缩。
	var on_floor := is_on_floor() or swimming
	# 离地计时 + 落地判定。只有在真正腾空超过 60 ms 之后回到地面，才算「落地」；
	# 斜坡上单帧掉一下不会触发压缩脉冲（见 _air_t 的注释）。
	var air_before := _air_t
	if not on_floor and not fly:
		_air_t += delta
		# velocity.y 在跳跃上升期为正，取 max 才不会把上升当成坠落
		_fall_v = maxf(_fall_v, -velocity.y)
	else:
		_air_t = 0.0
		if air_before > 0.06 and not fly:
			# 刚落地：按冲击速度给一次压缩脉冲（跳过 1m 约 4.4 m/s）
			_squash = clampf(_fall_v / 10.0, 0.0, 0.6)
			# 落地声按冲击速度分档：从台阶上蹭下来是 -20 dB，从两层楼砸下来才听得见
			_sfx("land", clampf(-22.0 + _fall_v * 4.5, -22.0, 0.0))
		_fall_v = 0.0
	var k_soft := clampf(1.0 - exp(-9.0 * delta), 0.0, 1.0)
	_squash = lerpf(_squash, 0.0, k_soft)
	if _model == null:
		return
	var moving := planar.length() > 0.35 and not fly
	# 姿态和动画都按「实际速度」算，不用输入意向速度：起步那 90ms 里人是慢的，
	# 按意向速度算会让前倾、起伏、动画步频全都抢跑，读起来是「人在原地踩空转」。
	var spd := Vector2(velocity.x, velocity.z).length()
	# 前倾：走得越快越前倾（取速度比的平方根，慢走时不夸张）；滞空时略微收身
	var want_fwd := 0.0
	if not on_floor and not fly:
		# 0.18 → 0.12：滞空收身 10° 落回 0 时，模型是绕脚底转的，头会横扫 26 cm，
		# 落地那一下读成「整个人晃一下」。
		want_fwd = 0.12
	elif moving:
		want_fwd = clampf(sqrt(spd / WALK_SPEED), 0.0, 1.2) * 0.17
	# 侧倾：按「目标朝向 - 当前朝向」当作转向速率，转得急就往内侧压
	var dyaw := wrapf(_face_yaw - rotation.y, -PI, PI)
	var want_side := clampf(dyaw * 2.0, -0.22, 0.22) if (moving or not on_floor) else 0.0
	var k := clampf(1.0 - exp(-12.0 * delta), 0.0, 1.0)
	# 前倾单独用慢一点的系数：它绕脚底转，角速度一样时头扫过的距离是侧倾的三倍
	var k_lean := clampf(1.0 - exp(-9.0 * delta), 0.0, 1.0)
	_lean_fwd = lerpf(_lean_fwd, want_fwd, k_lean)
	_lean_side = lerpf(_lean_side, want_side, k)
	# 起伏：一个步态循环里重心上下两次，频率跟速度走。
	# 频率必须和模型内部的 _phase 同一个式子（1.05 + speed*0.30 圈/秒），
	# 否则腿在踏步、重心还在按 1/3 的节奏晃，读起来像浮在弹簧上。
	# 停下时**不**把相位回卷到 0（lerpf(5.5, 0) 会倒着转 315°，腿会倒转一圈）：
	# 相位留着，用 _move_amt 把幅度收到 0，再起步就从原来的相位接着走。
	if moving and on_floor:
		_bob_phase = fmod(_bob_phase + delta * (1.05 + spd * 0.30) * TAU, TAU)
	_move_amt = lerpf(_move_amt, 1.0 if (moving and on_floor) else 0.0, k_soft)
	# 幅度 0.032 → 0.018：满速时步频是 2.6 圈/秒，起伏按 2 倍频就是 5.2 Hz。
	# 原来 ±3.2 cm 的 5.2 Hz 上下摆（峰峰 6.4 cm）在屏幕上不是「走路起伏」，是震。
	var bob := sin(_bob_phase * 2.0) * 0.018 * _move_amt
	# 左右摆胯：与起伏同相位的半频摆动，走起来重心左右换脚
	var sway := sin(_bob_phase) * 0.022 * clampf(spd / WALK_SPEED, 0.0, 1.0) * _move_amt
	# 待机呼吸：站着时极轻微的前后起伏，避免角色像雕像
	# 2026-12-07：0.012 @1.0 Hz → 0.005 @0.5 Hz。原来是 1.49 m 角色头顶每帧走
	# ~1 px，反壳描边（char_outline）和自身投影跟着重采样 → 站着不动能看到
	# 自己身上那圈墨线在闪。降到 0.5 cm / 2 s 周期，仍然是「活的」，但不动像素。
	if not moving and on_floor and not fly:
		_breathe = fmod(_breathe + delta * 0.5, TAU)
		want_fwd += sin(_breathe) * 0.005
	# 落地压缩：横向略胖 + 纵向压扁 + 轻微下沉，读起来像屈膝缓冲。
	# 压扁 18% → 11%：1.49 m 的模型一帧矮 27 cm 不是「缓冲」，是「被拍扁」。
	# 下沉从 5 cm 收到 1.2 cm：模型原点在脚底，往下沉就是把脚踩进地里，
	# 地面和腿的交线一跳一跳地闪。
	var sy := 1.0 - _squash * 0.11
	var sxz := 1.0 + _squash * 0.055
	_model.scale = _model_scale0 * Vector3(sxz, sy, sxz)
	_model.rotation.x = _lean_fwd
	_model.rotation.z = -_lean_side
	_posture_pos = Vector3(_model_pos0.x + sway, _model_pos0.y - _squash * 0.012 + bob, _model_pos0.z)
	_model.position = _posture_pos + to_local(render_position())
	# 头跟着镜头仰俯：相机往下看（pitch_deg 正）→ 角色低头看地。
	# 以 15° 俯角为「中立视线」：第三人称默认 26° → pd≈11 → 头基本水平（不再一直抬头）。
	# 抬头看远处（0°）才会抬一点。只有贴图版有 set_head_look，glb / 色块版调不到就静默跳过。
	if _iso != null and _model.has_method("set_head_look"):
		var pd := clampf(float(_iso.get("pitch_deg")) - 15.0, -32.0, 45.0)
		_model.call("set_head_look", deg_to_rad(pd) * 0.85)

## 视角切换时的副作用：第一人称藏模型、鼠标模式已经在 iso_camera 里处理
func _sync_view() -> void:
	var m := _view_mode()
	if m == _last_mode:
		return
	_last_mode = m
	if _model == null:
		_model = get_node_or_null("PlayerModel") as Node3D
	if _model != null:
		# 枚举已改成 View { THIRD, FIRST } —— 第一人称是 1，不是 2。
		_model.visible = (m != 1)
	# 第一人称时 Head 不该再转（相机在 Player 节点上而不是 Head 下），
	# 保持零旋转避免和相机旋转叠加
	if head != null:
		head.rotation = Vector3.ZERO

## 由 iso_camera 在第三人称贴脸时调用：相机被墙挤到角色身上时先藏起来，
## 比让一个 1.78 m 的后背糊满屏幕好读。第一人称自己有另一套（永不可见）。
func set_model_visible(v: bool) -> void:
	if _model == null:
		_model = get_node_or_null("PlayerModel") as Node3D
	if _model != null and _model.visible != v:
		_model.visible = v

## 由 world_gen 在生成末尾调用，把角色模型挂进来
func attach_model(m: Node3D) -> void:
	_model = m
	# 体型对齐：不同主角（simple 1.575 / q 1.44）共用同一个场景胶囊和 Head，
	# 挂模型时按模型自己报告的总高/眼高改一次，避免第一人称视点埋进胸口。
	_align_body_to(m)
	# 姿态系统是在这个基准上叠缩放（落地压扁）与旋转（前倾/侧倾），
	# 所以基准必须记下来——以后换带缩放的模型也不会被压回 1.0。
	_model_scale0 = m.scale
	_model_pos0 = m.position
	_posture_pos = _model_pos0
	_sync_view()
	# 带骨骼的角色模型里，glTF 导入时会把动画放到模型根下的 AnimationPlayer。
	# 老模型（qt_player）是静态合并网格，没有这个节点 → _anim 保持 null，静默跳过。
	_anim = _find_anim(m)
	_anim_cur = ""
	var idle_name := _anim_name("idle")
	if idle_name != "":
		_anim.play(idle_name)
		_anim_cur = idle_name

func _align_body_to(m: Node3D) -> void:
	if m.has_method("body_height"):
		set_body_height(float(m.call("body_height")))
	if m.has_method("eye_height"):
		set_eye_height(float(m.call("eye_height")))

## 胶囊总高 = 模型总高；碰撞体中心抬到一半，脚底仍在 y=0。
func set_body_height(h: float) -> void:
	var col := get_node_or_null("CollisionShape3D") as CollisionShape3D
	if col == null:
		return
	var cap := col.shape as CapsuleShape3D
	if cap == null:
		return
	cap.height = maxf(h, cap.radius * 2.0)
	col.position.y = cap.height * 0.5

## 第一人称相机和交互射线都挂在 Head 下，改 Head 的本地高度就是改眼高。
func set_eye_height(h: float) -> void:
	if head != null:
		head.position.y = h

## 按小写基名取真实动作名：Blender 导出的动作仍叫 "Idle"/"Walk"/"Run"（首字母大写），
## 直接 has_animation("idle") 会漏，导致角色站着不动。这里做一次大小写无关匹配。
func _anim_name(base: String) -> String:
	if _anim == null:
		return ""
	if _anim.has_animation(base):
		return base
	for n in _anim.get_animation_list():
		if String(n).to_lower() == base:
			return String(n)
	return ""

## 递归找 AnimationPlayer（骨骼模型兼容；simple 素体没有 AnimationPlayer，返回 null）
func _find_anim(n: Node) -> AnimationPlayer:
	if n is AnimationPlayer:
		return n as AnimationPlayer
	for c in n.get_children():
		var r := _find_anim(c)
		if r != null:
			return r
	return null

## 按水平速度在 idle / walk 之间切换，并让播放速率跟速度走（减少滑步）
func _drive_anim(planar_speed: float) -> void:
	# simple 素体自带状态机（含 run/jump/attack 档），有委托入口就整段交给它；
	# 未来若接回骨骼模型，没有此方法时走下面的 AnimationPlayer 两档驱动。
	if _model != null and _model.has_method("drive_anim_state"):
		_model.call("drive_anim_state", planar_speed)
		return
	if _anim == null:
		return
	# 滞空（跳跃/飞行/坠落）时腿别乱蹬：回到 idle
	var want_base := "walk" if (planar_speed > 0.35 and not fly and is_on_floor()) else "idle"
	var want := _anim_name(want_base)
	if want == "":
		return
	if want != _anim_cur:
		_anim_cur = want
		_anim.play(want, 0.18)
	# 自愈：世界生成期 Player 被 PROCESS_MODE_DISABLED 冻住，子节点 AnimationPlayer
	# 一起停摆，play() 只写进 assigned_animation 而没真正开始播（实测 current_animation
	# 为空、is_playing()=false）。生成结束后没人补这一步，角色就一直站着不动，
	# 所以这里每帧检查：该播没播就重播一次（很便宜，且能兜住暂停/切场景等情况）。
	if not _anim.is_playing():
		_anim.play(want)
	if want_base == "walk":
		_anim.speed_scale = clampf(planar_speed / ANIM_REF_SPEED, 0.65, 2.0)
	else:
		_anim.speed_scale = 1.0

## 走下缓坡时会短暂离地（move_and_slide 不吸附），固定视角下这种 1-2cm 抖动很明显。
## 旧实现在这里直接把 global_position.y 按到射线上，副作用是 is_on_floor() 永假
## （见文件顶部 GROUND_STICK_V 的注释）。现在改由 floor_snap_length + 恒定下压速度处理，
## 这里只保留「掉穿修复」兜底。
##
## 为什么兜底不能是「y < -30 就传送」：区块是流式生成的，刚进新区域时脚下还没有
## 碰撞体，玩家会自由落体；旧代码此时把人传到 (0, _stand_y, 10)——那是世界原点，
## 地形高 42 m，于是人卡在山体内部、继续下坠、再次被传送，形成永久循环，
## 同时每次传送都让 25 个区块整体卸载重建成（CPU 打满、风扇狂转）。
## 地形高度场是权威数据（区块碰撞体就是用它建的），所以掉到地表以下就贴回去，
## 不换位置、不触发区块重载。
func _stick_to_ground(_delta: float) -> void:
	var here := global_position
	var gh := _terrain_h(here.x, here.z)
	if is_nan(gh):
		return
	# 0.6 m 阈值：坡面法线/台阶造成的小误差不该被当成掉穿
	if here.y < gh - 0.6:
		global_position.y = gh + 0.05
		if velocity.y < 0.0:
			velocity.y = 0.0
	elif here.y < -200.0:
		# 地形查询正常却还能掉到 -200：数据异常，回出生点（不做原地循环）
		respawn()

## 角色朝向：目标 yaw 由移动方向决定，按指数插值转过去（最短弧）
func _smooth_face(delta: float) -> void:
	var want := _face_yaw
	var cur := rotation.y
	var diff := wrapf(want - cur, -PI, PI)
	var k := clampf(1.0 - exp(-TURN_SPEED * delta), 0.0, 1.0)
	rotation.y = cur + diff * k
