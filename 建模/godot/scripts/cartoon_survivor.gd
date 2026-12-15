# -*- coding: utf-8 -*-
## 夸张卡通风主角素体（全新模型，2026-12-01）
##
## 和 scripts/simple_survivor.gd 没有任何几何复用：这里不用盒子/分段棱柱拼身体，
## 所有体块都是「椭圆截面放样 + 平滑法线」的圆润形体。
##
## 设计目标（用户给定）：
##   * 饥荒式夸张比例：大头、窄下巴、约五头身
##   * 粗肩、细腕、大手；梨形躯干
##   * 四肢圆截面，剪影一眼可辨
##   * 粗黑描边 + 去饱和大地色
##
## 当前范围：只做裸装本体（短裤 + 绳带），不含护甲、不含动作。
## 结构：Pivot → Pelvis(短裤) → Torso(躯干/颈/双臂) → Head(头/脸/发)
##       Pelvis → LegL/R(大腿/膝/小腿/脚)
## 后续接甲时，肩/肘/腕/髋/膝节点就是挂点。
extends Node3D

## 0 = 确认用高精度（默认，保持已确认外观）
## 1 = 游戏侧低面数（同轮廓、同配色，圆周段数与小球细节压缩）
@export var lod_level: int = 0

const TOON := preload("res://shaders/cartoon_toon.gdshader")
const OUTLINE := preload("res://scripts/char_outline.gd")

# ---- 重做开关（2026-12-06）-------------------------------------------------
## 每一项独立，置 false 即回到改前观感（一键回退）。
const REDO_PROPORTION := true   ## A1 头身比 4.0 → 约 3.5（腿整体缩 + 头放大）
const REDO_SKIN := true         ## A2 肤色压深一档（背光面不再发白）
const REDO_NOSE := true         ## A3 鼻头/鼻翼不参与反壳描边（脸上不再有整圈黑线）
const REDO_HAIR := true         ## A4 头发并成一整团体积（单网格放样，无分块接缝）
const REDO_JOINT := true        ## A5 肩/肘/腕/膝接缝处的黑环

# ---- 比例（米）------------------------------------------------------------
## 改前 / 改后两套值，_ready() 里按 REDO_PROPORTION 选一套。
## 腿不改环表（护甲/挂点全部跟着节点走），整体等比缩 0.906 → 髋高 0.635→0.575；
## 头用节点缩放放大（眼睛/眉毛/鼻/嘴/耳/发全部一起放大，不改任何局部坐标）。
const HIP_Y_OLD := 0.635
const HIP_Y_NEW := 0.575
const CHIN_Y_OLD := 1.165
const CHIN_Y_NEW := 1.105
const LEG_SCALE_OLD := 1.0
const LEG_SCALE_NEW := 0.906
const HEAD_SCALE_OLD := Vector3(1.12, 1.08, 1.10)
const HEAD_SCALE_NEW := Vector3(1.27, 1.25, 1.25)
const HEAD_H := 0.335
## 头高（含发盖、不含呆毛）相对 CHIN_Y 的偏移：0.435 × 头缩放比。
const TOP_OFF_OLD := 0.435
const TOP_OFF_NEW := 0.503
## 眼睛中心相对 CHIN_Y 的偏移：0.205 × 头缩放比。
const EYE_OFF_OLD := 0.205
const EYE_OFF_NEW := 0.256

var HIP_Y := HIP_Y_OLD
var CHIN_Y := CHIN_Y_OLD
var LEG_SCALE := LEG_SCALE_OLD
var HEAD_SCALE := HEAD_SCALE_OLD
var TOP_OFF := TOP_OFF_OLD
var EYE_OFF := EYE_OFF_OLD

# ---- 去饱和大地色 ---------------------------------------------------------
const SKIN_OLD := Color(0.690, 0.565, 0.445)
const SKIN_NEW := Color(0.612, 0.478, 0.352)
const SKIN_DARK_OLD := Color(0.505, 0.385, 0.300)
const SKIN_DARK_NEW := Color(0.448, 0.330, 0.250)
var SKIN := SKIN_OLD
var SKIN_DARK := SKIN_DARK_OLD
const HAIR := Color(0.225, 0.170, 0.128)
const HAIR2 := Color(0.310, 0.242, 0.184)
const CLOTH := Color(0.400, 0.362, 0.258)
const CLOTH_DARK := Color(0.300, 0.270, 0.190)
const ROPE := Color(0.520, 0.430, 0.300)
const EYE_WHITE := Color(0.930, 0.900, 0.820)
const EYE_DARK := Color(0.090, 0.075, 0.060)
const MOUTH := Color(0.290, 0.150, 0.115)

# ---- 头形环截面：y / 半宽 / 前半深 / 后半深 / z 偏移 -----------------------
## 下巴收得很窄，颧骨最宽，颅顶饱满 —— 剪影是「大鸭梨倒过来」而不是方盒。
const HEAD_RINGS := [
	[-0.014, 0.024, 0.036, 0.032, 0.032],
	[0.000, 0.038, 0.052, 0.048, 0.028],
	[0.018, 0.066, 0.076, 0.070, 0.020],
	[0.045, 0.104, 0.100, 0.092, 0.012],
	[0.075, 0.134, 0.116, 0.112, 0.010],
	[0.110, 0.161, 0.128, 0.128, 0.010],
	[0.160, 0.176, 0.135, 0.140, 0.005],
	[0.215, 0.181, 0.135, 0.150, 0.000],
	[0.265, 0.171, 0.125, 0.147, 0.000],
	[0.305, 0.146, 0.108, 0.128, 0.000],
	[0.328, 0.101, 0.078, 0.092, 0.000],
	[0.335, 0.045, 0.035, 0.045, 0.000],
]

# ---- 躯干环截面：y / 半宽 / 前半深 / 后半深 / z 偏移 -----------------------
## 肩线宽、腰略收、下腹与胯最宽 —— 梨形；胸前后深不等，侧面有真实弧度。
const TORSO_RINGS := [
	[0.000, 0.178, 0.118, 0.140, -0.006],
	[0.060, 0.192, 0.150, 0.140, 0.004],
	[0.140, 0.176, 0.132, 0.122, 0.002],
	[0.220, 0.158, 0.100, 0.100, 0.000],
	[0.300, 0.169, 0.118, 0.108, 0.004],
	[0.375, 0.183, 0.128, 0.112, 0.006],
	[0.425, 0.176, 0.098, 0.100, 0.002],
	[0.455, 0.168, 0.086, 0.090, 0.002],
	[0.480, 0.100, 0.064, 0.068, 0.000],
	[0.505, 0.050, 0.048, 0.050, 0.008],
	[0.530, 0.048, 0.046, 0.048, 0.010],
	[0.552, 0.046, 0.044, 0.046, 0.010],
]

const SHOULDER_X := 0.180
const SHOULDER_LOCAL_Y := 0.425
const ELBOW_LEN := 0.255
const FOREARM_LEN := 0.235
const THIGH_LEN := 0.285
const SHIN_LEN := 0.265

var _pelvis: Node3D
var _torso: Node3D
var _head: Node3D
var _arm_l: Node3D
var _arm_r: Node3D
var _elbow_l: Node3D
var _elbow_r: Node3D
var _leg_l: Node3D
var _leg_r: Node3D
var _knee_l: Node3D
var _knee_r: Node3D
var _hand_r: Node3D
var _hand_rest_basis_model := Basis.IDENTITY
var _hand_r_node: Node3D
var _hand_r_base_rot := Vector3.ZERO
var _outline: Node
var _last_outline_px := 0.0

# ---- 游戏侧动画状态（player.gd / tools.gd 的既有协议）--------------------
const RUN_ENTER_SPEED := 6.4
const AIR_DEBOUNCE := 0.06
const ATTACK_LEN := 0.42
const PHASE_BASE := 2.6
const PHASE_PER_SPEED := 0.42

var _driven := false
var _pose_lock := false
var _speed := 0.0
var _phase := 0.0
var _t := 0.0
var _air_t := 0.0
var _swing_t := 0.0
var _head_look := 0.0
var _arm_base_l := Vector3.ZERO
var _arm_base_r := Vector3.ZERO

# ---- 四档护甲（id 前缀 → 主色 / 收边色 / 金属感）--------------------------
const ARMOR_TIERS := {
	"straw": {"main": Color(0.47, 0.40, 0.245), "dark": Color(0.29, 0.23, 0.135), "metal": 0.0},
	"hide": {"main": Color(0.34, 0.215, 0.13), "dark": Color(0.18, 0.105, 0.065), "metal": 0.0},
	"iron": {"main": Color(0.26, 0.29, 0.33), "dark": Color(0.15, 0.17, 0.20), "metal": 0.25},
	"obsidian": {"main": Color(0.095, 0.09, 0.125), "dark": Color(0.19, 0.18, 0.25), "metal": 0.45},
}

## ---- 护甲 GLB 挂载（2026-12-15）-------------------------------------------
## 28 件独立资产：assets/craft/craft_armor_<slot>_<tier>.glb，
## 契约见 craft-procedural/armor_contract_20261215.md。
## GLB 的原点就是挂点、几何已按静止姿势烘好，所以挂载只按「节点静止变换的逆 × 挂点平移」
## 摆一次；节点一动（转头/摆臂/屈膝）甲片自然跟着走。
const ARMOR_DIR := "res://assets/craft"
const ARMOR_SLOT_ORDER := ["head", "body", "shoulders", "arms", "belt", "legs", "feet"]
## 挂点（模型空间，米），与资产契约 §2 一致。
const ARMOR_ATTACH := {
	"head": Vector3(0.0, 1.105, 0.030),
	"body": Vector3(0.0, 0.575, 0.0),
	"shoulders": Vector3(0.0, 0.999, 0.023),
	"arms": Vector3(0.0, 0.749, 0.044),
	"belt": Vector3(0.0, 0.575, 0.0),
	"legs": Vector3(0.0, 0.575, 0.0),
	"feet": Vector3(0.0, 0.575, 0.0),
}
const OUTLINE_PRESET := preload("res://scripts/outline_preset.gd")

var _parts := {}
var _slot_tier := {}
var _armor_built := false
## slot → Array[Node3D]：当前挂上的 GLB 挂点节点。空 = 该位没挂 GLB（走程序化甲片）。
var _armor_glb := {}
## 节点名 → 静止姿势下该节点在模型空间的变换。挂点的逆变换靠它算。
var _rest_xform := {}
var _head_armored := false
var _belt_armored := false
var _legs_armored := false
var _feet_armored := false
var _foot_l: Node3D
var _foot_r: Node3D
var _hair_parts: Array = []
var _ear_parts: Array = []
var _tatters: Array = []
var _shorts_parts: Array = []
var _rope_parts: Array = []
var _foot_parts: Array = []

## 生动细节总开关：false = 完全回到改前观感（眨眼/眼神/眉毛/次级运动/滞空拉伸/待机小动作全关）
const LIVELY := true

# ---- 生动细节状态（2026-12-06，只动模型内部节点）--------------------------
var _eye_white: Array = []
var _eye_pupil: Array = []
var _eye_glint: Array = []
var _pupil_base: Array = []
var _brow_parts: Array = []
var _brow_base: Array = []
var _brow_k := 0.0
var _blink_cd := 2.4
var _blink_k := 0.0
var _blink_count := 0
var _saccade := Vector2.ZERO
var _saccade_target := Vector2.ZERO
var _saccade_cd := 1.8
var _sway: Array = []
var _lag_lin := Vector3.ZERO
var _lag_yaw := 0.0
var _prev_fwd := Vector3.ZERO
var _has_prev := false
var _stretch := 0.0
var _idle_yaw := 0.0
var _idle_yaw_target := 0.0
var _idle_yaw_cd := 3.0
## 探针用：父节点不是 CharacterBody3D 时手动注入运动状态
var _dbg_on := false
var _dbg_vel := Vector3.ZERO
var _dbg_floor := true


func _ready() -> void:
	name = "CartoonSurvivor"
	_apply_redo_switches()
	_build()
	_arm_base_l = _arm_l.rotation
	_arm_base_r = _arm_r.rotation
	_add_outline()
	_idle_pose()
	_capture_rest_xform()
	# 手锚点在待机基准姿势下相对模型空间的旋转基：PlayerGear 用它把柄定在模型 +Z。
	# 必须在 _idle_pose 之后取；之后手臂怎么动都不影响这份“基准”。
	var mb := global_transform.basis.orthonormalized()
	_hand_rest_basis_model = (mb.inverse() * _hand_r.global_transform.basis.orthonormalized()).orthonormalized()


## 反壳描边按镜头距离收细：7 m 3.4 px → 15 m 2.5 px。
## 只作用于本角色自己挂的 CartoonOutline，不改世界轮廓 pass / 旧角色。
func _process(dt: float) -> void:
	refresh_outline()
	if _pose_lock:
		return
	_t += dt
	if _driven:
		_animate(dt)
	else:
		_idle_anim(dt)
	_tick_lively(dt)


func refresh_outline() -> void:
	if _outline == null:
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var d := cam.global_position.distance_to(global_position + Vector3(0.0, 0.80, 0.0))
	var t := clampf((d - 7.0) / 8.0, 0.0, 1.0)
	var px := lerpf(3.4, 2.5, t)
	if absf(px - _last_outline_px) > 0.02:
		_last_outline_px = px
		_outline.call("set_width_px", px)


## 按重做开关选定比例与肤色。必须在 _build() 之前调用。
func _apply_redo_switches() -> void:
	if REDO_PROPORTION:
		HIP_Y = HIP_Y_NEW
		CHIN_Y = CHIN_Y_NEW
		LEG_SCALE = LEG_SCALE_NEW
		HEAD_SCALE = HEAD_SCALE_NEW
		TOP_OFF = TOP_OFF_NEW
		EYE_OFF = EYE_OFF_NEW
	else:
		HIP_Y = HIP_Y_OLD
		CHIN_Y = CHIN_Y_OLD
		LEG_SCALE = LEG_SCALE_OLD
		HEAD_SCALE = HEAD_SCALE_OLD
		TOP_OFF = TOP_OFF_OLD
		EYE_OFF = EYE_OFF_OLD
	if REDO_SKIN:
		SKIN = SKIN_NEW
		SKIN_DARK = SKIN_DARK_NEW
	else:
		SKIN = SKIN_OLD
		SKIN_DARK = SKIN_DARK_OLD


# =========================================================================
# 构建
# =========================================================================
func _build() -> void:
	_pelvis = Node3D.new()
	_pelvis.name = "Pelvis"
	_pelvis.position = Vector3(0.0, HIP_Y, 0.0)
	add_child(_pelvis)
	_build_shorts()

	_torso = Node3D.new()
	_torso.name = "Torso"
	_torso.position = Vector3.ZERO
	# 轻微前倾：饥荒式角色站姿带一点佝偻，侧视不是一根直柱。
	_torso.rotation.x = deg_to_rad(2.5)
	_pelvis.add_child(_torso)
	_build_torso()

	_head = Node3D.new()
	_head.name = "Head"
	_head.position = Vector3(0.0, CHIN_Y - HIP_Y, 0.030)
	# 整头放大：改前 1.12/1.08/1.10（约 4.0 头身），改后 1.28/1.26/1.26（约 3.5 头身）。
	# 眼睛/眉毛/鼻/嘴/耳/发全在头部局部坐标里，跟着一起放大，不改任何局部数值。
	_head.scale = HEAD_SCALE
	_torso.add_child(_head)
	_build_head()

	_build_arms()
	_build_legs()
	_register_sway()


func _build_torso() -> void:
	# 躯干不封顶：颈从肩坡里长出来，颈根不会出现一圈「领口」黑线。
	_part(_torso, _rings_mesh(TORSO_RINGS, 20, true, false), SKIN, "Body", true, false)
	# 颈：细，插进大头里；头大颈细是夸张卡通的第一读法。
	# 颈直接并进躯干放样：颈根没有独立网格，肩颈之间是一条连续的面。
	# 肚脐：小凹点，裸身时给腹部一个落点。
	if lod_level <= 0:
		_blob(_torso, Vector3(0.0, 0.132, 0.112), Vector3(0.010, 0.010, 0.006),
				SKIN_DARK, "Navel")


## 短裤：一圈布筒 + 四个下垂布角 + 绳腰带。不做成方板，避免破坏胯部圆弧。
func _build_shorts() -> void:
	var rings := [
		[0.020, 0.190, 0.150, 0.152, 0.000],
		[-0.050, 0.202, 0.156, 0.164, 0.002],
		[-0.135, 0.196, 0.146, 0.150, 0.000],
	]
	_shorts_parts.append(_part(_pelvis, _rings_mesh(rings, 20, false, false), CLOTH, "Shorts", false, false))
	var tatters := [
		[-0.148, 0.146, 0.042], [-0.058, 0.152, 0.054],
		[0.040, 0.152, 0.046], [0.138, 0.142, 0.034],
		[-0.090, -0.146, 0.038], [0.080, -0.144, 0.032],
	]
	for i in range(tatters.size()):
		var t: Array = tatters[i]
		_tatters.append(_capsule(Vector3(float(t[0]), -0.126, float(t[1])),
				Vector3(float(t[0]), -0.126 - float(t[2]), float(t[1])),
				0.030, 0.006, CLOTH, _pelvis, "Tatter%d" % i, 7))
	# 绳腰带：两道细绳叠在一起，颜色比裤子亮，腰线读得出来。
	_rope_parts.append(_part(_pelvis, _rings_mesh([
		[0.042, 0.194, 0.154, 0.154, 0.000],
		[0.012, 0.196, 0.156, 0.155, 0.000],
	], 20, false, false), ROPE, "RopeBelt", false, false))
	# 腰带结：正面偏左的一小团绳头。
	_rope_parts.append(_blob(_pelvis, Vector3(-0.055, 0.020, 0.158), Vector3(0.026, 0.024, 0.018),
			ROPE, "RopeKnot"))
	if lod_level <= 0:
		_rope_parts.append(_capsule(Vector3(-0.055, 0.005, 0.162), Vector3(-0.070, -0.070, 0.166),
				0.013, 0.005, ROPE, _pelvis, "RopeTailL", 7))
		_rope_parts.append(_capsule(Vector3(-0.048, 0.003, 0.162), Vector3(-0.036, -0.058, 0.168),
				0.012, 0.005, ROPE, _pelvis, "RopeTailR", 7))


func _build_head() -> void:
	# 头皮肤在 LOD 里也保持高段数：脸/颅骨是剪影主体，压低了发盖会露皮。
	_part(_head, _rings_mesh(HEAD_RINGS, 20, true, true, true), SKIN, "HeadMesh", true, true)

	# ---- 眼睛：白眼球压得更扁，侧视不再像一颗球贴在脸上。
	for s in [-1.0, 1.0]:
		var tag := "L" if s < 0.0 else "R"
		var eye_rot := Vector3(0.0, -0.16 * s, 0.0)
		_eye_white.append(_blob(_head, Vector3(0.060 * s, 0.205, 0.117), Vector3(0.029, 0.035, 0.009),
				EYE_WHITE, "EyeWhite" + tag, eye_rot))
		var pupil := _blob(_head, Vector3(0.057 * s, 0.202, 0.127), Vector3(0.017, 0.020, 0.007),
				EYE_DARK, "EyePupil" + tag, eye_rot)
		_eye_pupil.append(pupil)
		_pupil_base.append(pupil.position)
		# 高光不进描边，否则黑瞳上会多一圈线。
		if lod_level <= 0:
			var glint := _blob(_head, Vector3(0.052 * s, 0.211, 0.133),
					Vector3(0.0055, 0.0055, 0.004), EYE_WHITE, "EyeGlint" + tag, eye_rot)
			glint.set_meta(&"no_outline", true)
			_eye_glint.append(glint)
			# 眼袋：一道浅浅的暗肤色，给脸加一点风霜感。
			_blob(_head, Vector3(0.060 * s, 0.174, 0.119), Vector3(0.033, 0.010, 0.006),
					SKIN.darkened(0.12), "EyeBag" + tag, eye_rot)
		# 眉毛：内低外高，读「较劲」的表情；粗、短、贴额。
		# 外端必须往脑后收：yaw 的符号原来反了，眉梢被顶到脸轮廓外 4 cm，
		# 侧视会读成一块悬浮黑条。这里按额面切线下压、后掠、收窄。
		var brow := _blob(_head, Vector3(0.058 * s, 0.250, 0.116), Vector3(0.046, 0.015, 0.012),
				HAIR, "Brow" + tag, Vector3(0.0, 0.34 * s, 0.20 * s))
		_brow_parts.append(brow)
		_brow_base.append({"pos": brow.position, "rot": brow.rotation, "s": s})

	# ---- 大鼻子：鼻梁 + 下垂的球状鼻头，侧面是一个明确的钩形。
	# 鼻头与脸同色：反壳描边会在鼻头与脸的交界处画出一整圈黑线，读成「脸上画了个圆」。
	# 改后鼻头/鼻梁/鼻翼都不进反壳，鼻子靠卡通色阶的明暗面立起来。
	var nose_bridge := _capsule(Vector3(0.0, 0.230, 0.108), Vector3(0.0, 0.150, 0.195),
			0.024, 0.038, SKIN, _head, "NoseBridge", 12)
	var nose_tip := _blob(_head, Vector3(0.0, 0.118, 0.220), Vector3(0.054, 0.052, 0.048),
			SKIN, "NoseTip")
	if REDO_NOSE:
		nose_bridge.set_meta(&"no_outline", true)
		nose_tip.set_meta(&"no_outline", true)
	if lod_level <= 0:
		for s in [-1.0, 1.0]:
			var nostril := _blob(_head, Vector3(0.024 * s, 0.084, 0.234),
					Vector3(0.010, 0.006, 0.010),
					SKIN_DARK, "Nostril" + ("L" if s < 0.0 else "R"))
			if REDO_NOSE:
				nostril.set_meta(&"no_outline", true)

	# ---- 嘴：一条下撇的细缝，嘴角低于中间，读「不高兴」而不是笑。
	_capsule(Vector3(-0.036, 0.040, 0.111), Vector3(0.0, 0.058, 0.122),
			0.006, 0.006, MOUTH, _head, "MouthL", 7)
	_capsule(Vector3(0.0, 0.058, 0.122), Vector3(0.036, 0.040, 0.111),
			0.006, 0.006, MOUTH, _head, "MouthR", 7)

	# ---- 耳朵：薄片椭圆，贴在颧骨两侧。
	for s in [-1.0, 1.0]:
		_ear_parts.append(_blob(_head, Vector3(0.176 * s, 0.186, 0.002), Vector3(0.022, 0.055, 0.036),
				SKIN, "Ear" + ("L" if s < 0.0 else "R"), Vector3(0.0, -0.30 * s, 0.10 * s)))

	_build_hair()


## 头发：贴颅壳的发盖（发际线前高后低）+ 后脑发团 + 鬓角 + 刘海 + 三撮呆毛。
## 呆毛是剪影识别点：正面/侧面/背面都不与头形重合。
## 头发（改后）：一整团放样体 + 三撮呆毛。
## 发际线按角度变化（额前高、后颈低），刘海/鬓角/后颈碎发都是**这张网格自己的下缘**，
## 后脑发团是同一张曲面在中低处外扩 —— 整团只有一个网格、一条轮廓线，交界处不再有接缝。
## 改前是「发盖 + 2 块补发 + 后脑团 + 3 撮后颈 + 2 鬓角 + 5 束刘海」共 13 个网格，
## 每个都带自己的反壳，互相交界处全是墨线。
func _build_hair() -> void:
	if not REDO_HAIR:
		_build_hair_legacy()
		return
	var sides := 48 if lod_level <= 0 else 36
	var rows := 12 if lod_level <= 0 else 9
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var grid: Array = []
	for ri in range(rows):
		var t := float(ri) / float(rows - 1)
		var line: Array = []
		for i in range(sides):
			var a := TAU * float(i) / float(sides)
			var s := sin(a)
			var y := lerpf(_hairline_y(a), 0.350, pow(t, 0.85))
			var rr := _head_rad_at(y)
			var grow := _hair_grow(a, y, t)
			var rz: float = float(rr[1]) if s >= 0.0 else float(rr[2])
			line.append(Vector3(cos(a) * (float(rr[0]) + grow), y,
					float(rr[3]) + s * (rz + grow)))
		grid.append(line)
	for ri in range(rows):
		for p in grid[ri]:
			st.add_vertex(p)
	for ri in range(rows - 1):
		for i in range(sides):
			var j := (i + 1) % sides
			var b0 := ri * sides + i
			var b1 := ri * sides + j
			var t0 := (ri + 1) * sides + i
			var t1 := (ri + 1) * sides + j
			st.add_index(b0); st.add_index(t0); st.add_index(t1)
			st.add_index(b0); st.add_index(t1); st.add_index(b1)
	# 顶盖：最后一行（y=0.350 的小圆）收成一个尖
	var top := rows * sides
	st.add_vertex(Vector3(0.0, 0.364, 0.0))
	var base := (rows - 1) * sides
	for i in range(sides):
		var j := (i + 1) % sides
		st.add_index(top); st.add_index(base + j); st.add_index(base + i)
	st.generate_normals()
	var mass := MeshInstance3D.new()
	mass.name = "HairMass"
	mass.mesh = st.commit()
	mass.material_override = _toon(HAIR)
	_head.add_child(mass)
	_register_hair(mass)

	# 呆毛：剪影识别点（正面/侧面/背面都不与头形重合），保留三撮。
	# 主撮改前是 0.058→0.010 的巨大圆锥，正面读成一根角；改后收短收细成一撮发束。
	_register_hair(_capsule(Vector3(0.010, 0.336, 0.014), Vector3(0.058, 0.404, -0.016),
			0.040, 0.008, HAIR, _head, "CowlickA", 8))
	_register_hair(_capsule(Vector3(-0.040, 0.326, -0.030), Vector3(-0.082, 0.388, -0.104),
			0.028, 0.006, HAIR, _head, "CowlickB", 8))
	_register_hair(_capsule(Vector3(0.028, 0.330, -0.070), Vector3(0.048, 0.362, -0.124),
			0.026, 0.006, HAIR, _head, "CowlickC", 8))


## 发际线高度（头部局部 y），按方位角 a（0 = +X 右，PI/2 = +Z 脸前）。
## 额前高、后颈低；刘海是正面弧上的 4 瓣下垂，鬓角是耳前的下垂，后颈是 3 撮碎发。
func _hairline_y(a: float) -> float:
	var s := sin(a)
	var base := 0.225 + (0.047 * s if s >= 0.0 else 0.150 * s)
	# 刘海：4 瓣，右侧（a 大的一侧）略深，打破对称
	var fr := _hair_lobe(a, deg_to_rad(42.0), deg_to_rad(138.0), 4)
	base -= 0.040 * fr * (1.0 + 0.22 * sin(a - deg_to_rad(75.0)))
	# 鬓角：耳前垂到下颌，脸的两侧不再是一个圆
	var sb := maxf(_hair_bump(a, deg_to_rad(22.0), deg_to_rad(16.0)),
			_hair_bump(a, deg_to_rad(158.0), deg_to_rad(16.0)))
	base = lerpf(base, 0.128, sb)
	# 后颈：3 撮向下的小尖
	base -= 0.030 * _hair_lobe(a, deg_to_rad(215.0), deg_to_rad(325.0), 3)
	return base


## 发面相对颅骨的外扩量（米）。发盖 2.1 cm 起、向上略收；背面中低处外扩成后脑发团。
func _hair_grow(a: float, y: float, t: float) -> float:
	var g := 0.021 * (1.0 - 0.30 * t)
	# 颅顶补量：头部环表在 y=0.328 处有一个很急的内折（半宽 0.101→0.045 只用 7 mm），
	# 发面的行间是直线段，跨过这个折角时发面会贴到头皮上、露出 1~2 px 的皮肤。
	# 在折角附近额外外扩 1.2 cm，发面始终压在头皮外面。
	g += 0.012 * smoothstep(0.295, 0.330, y)
	var back := pow(maxf(0.0, -sin(a)), 1.4)
	# 上收：0.20→0.31 淡出；下收：贴近后颈处收一半，发尾不外翻
	var vy := (1.0 - smoothstep(0.20, 0.31, y)) * (0.45 + 0.55 * smoothstep(0.09, 0.17, y))
	g += 0.058 * back * vy
	var sb := maxf(_hair_bump(a, deg_to_rad(22.0), deg_to_rad(18.0)),
			_hair_bump(a, deg_to_rad(158.0), deg_to_rad(18.0)))
	g += 0.010 * sb
	return g


## [a0, a1] 区间内 n 瓣余弦下垂（区间外为 0，端点为 0，接回基线不产生台阶）。
func _hair_lobe(a: float, a0: float, a1: float, n: int) -> float:
	if a < a0 or a > a1:
		return 0.0
	var u := (a - a0) / (a1 - a0)
	return 0.5 - 0.5 * cos(TAU * float(n) * u)


## 以 c 为中心、半宽 hw 的平滑单峰（两端为 0）。
func _hair_bump(a: float, c: float, hw: float) -> float:
	var d := absf(angle_difference(a, c))
	if d >= hw:
		return 0.0
	return 0.5 + 0.5 * cos(PI * d / hw)


## 头发（改前）：贴颅壳的发盖 + 补发块 + 后脑发团 + 后颈碎发 + 鬓角 + 刘海 + 呆毛。
## 保留整段作为 REDO_HAIR = false 的回退路径。
func _build_hair_legacy() -> void:
	# 发盖：按颅骨半径外扩，行数固定，发际线按角度从额前 0.272 压到后颈 0.165。
	# 发盖始终用高段数：它是剪影的一部分，压低后颅骨容易从发面里顶出来。
	# 9 行让发面贴合颅顶曲率，消掉 7 m 下 1–2 px 的露皮点。
	var sides := 20
	var rows := 9
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var grid: Array = []
	for ri in range(rows):
		var t := float(ri) / float(rows)
		var line: Array = []
		for i in range(sides):
			var a := TAU * float(i) / float(sides)
			var s := sin(a)
			var hy := 0.0
			if s >= 0.0:
				hy = lerpf(0.225, 0.272, s)
			else:
				hy = lerpf(0.225, 0.165, -s)
			var y := lerpf(hy, 0.344, pow(t, 0.9))
			var rr := _head_rad_at(y)
			var grow := 0.021 * (1.0 - 0.35 * t)
			var rz: float = float(rr[1]) if s >= 0.0 else float(rr[2])
			line.append(Vector3(cos(a) * (float(rr[0]) + grow), y,
					float(rr[3]) + s * (rz + grow)))
		grid.append(line)
	var base := 0
	for ri in range(rows):
		for p in grid[ri]:
			st.add_vertex(p)
	for ri in range(rows - 1):
		for i in range(sides):
			var j := (i + 1) % sides
			var b0 := ri * sides + i
			var b1 := ri * sides + j
			var t0 := (ri + 1) * sides + i
			var t1 := (ri + 1) * sides + j
			st.add_index(b0); st.add_index(t0); st.add_index(t1)
			st.add_index(b0); st.add_index(t1); st.add_index(b1)
	# 顶盖：最后一行收成一个小圆再封口
	var last_y := 0.352
	var last_r := 0.030
	var cap_base := rows * sides
	for i in range(sides):
		var a := TAU * float(i) / float(sides)
		st.add_vertex(Vector3(cos(a) * last_r, last_y, sin(a) * last_r))
	var top := cap_base + sides
	st.add_vertex(Vector3(0.0, 0.360, 0.0))
	for i in range(sides):
		var j := (i + 1) % sides
		var b0 := (rows - 1) * sides + i
		var b1 := (rows - 1) * sides + j
		st.add_index(b0); st.add_index(cap_base + i); st.add_index(cap_base + j)
		st.add_index(b0); st.add_index(cap_base + j); st.add_index(b1)
		st.add_index(top); st.add_index(cap_base + j); st.add_index(cap_base + i)
	st.generate_normals()
	var cap_mi := MeshInstance3D.new()
	cap_mi.name = "HairCap"
	cap_mi.mesh = st.commit()
	cap_mi.material_override = _toon(HAIR)
	_head.add_child(cap_mi)
	_register_hair(cap_mi)

	# 颅顶补发：发盖在低段/斜光下仍可能露出 1–2 px 头皮，这里补一层
	# 只在颅顶、不碰发际线的发色填充；不进描边，避免多一道线。
	var crown := _blob(_head, Vector3(0.0, 0.322, -0.005),
			Vector3(0.132, 0.042, 0.088), HAIR, "HairCrownFill")
	crown.set_meta(&"no_outline", true)
	_register_hair(crown)
	# 前颅顶也补一层：刘海根部之间偶尔会露出额顶皮肤。
	var crown_f := _blob(_head, Vector3(0.0, 0.305, 0.035),
			Vector3(0.105, 0.045, 0.075), HAIR, "HairCrownFront")
	crown_f.set_meta(&"no_outline", true)
	_register_hair(crown_f)

	# 后脑发团：把后脑勺包厚，背视不再是一颗光鸡蛋。
	_register_hair(_blob(_head, Vector3(0.0, 0.168, -0.128), Vector3(0.150, 0.118, 0.072),
			HAIR, "HairBackMass"))
	# 后颈碎发：三撮向下的小尖，后视有毛边。
	_register_hair(_capsule(Vector3(0.000, 0.105, -0.190), Vector3(0.018, 0.010, -0.215),
			0.032, 0.005, HAIR, _head, "HairNapeC", 7))
	_register_hair(_capsule(Vector3(-0.085, 0.120, -0.180), Vector3(-0.112, 0.030, -0.205),
			0.028, 0.005, HAIR, _head, "HairNapeL", 7))
	_register_hair(_capsule(Vector3(0.085, 0.120, -0.180), Vector3(0.112, 0.035, -0.205),
			0.028, 0.005, HAIR, _head, "HairNapeR", 7))

	# 鬓角：从耳前垂到下颌，脸的两侧不再是一个圆。
	for s in [-1.0, 1.0]:
		_register_hair(_capsule(Vector3(0.174 * s, 0.238, 0.038), Vector3(0.160 * s, 0.120, 0.058),
				0.021, 0.008, HAIR, _head, "Sideburn" + ("L" if s < 0.0 else "R"), 7,
				0.014, 0.005))

	# 刘海：五束压扁的发片（不是圆管），长度错落；右眼上方那束最长。
	var fringe := [
		[-0.112, 0.246, 0.032], [-0.058, 0.230, 0.036],
		[0.005, 0.238, 0.034], [0.090, 0.205, 0.044], [0.126, 0.244, 0.030],
	]
	for i in range(fringe.size()):
		var f: Array = fringe[i]
		var fx: float = float(f[0])
		var fy: float = float(f[1])
		# 发根/发梢都贴着额面的椭圆弧，不是悬空的一片。
		_register_hair(_capsule(Vector3(fx, 0.302, _face_z(0.302, fx) + 0.004),
				Vector3(fx * 0.94, fy, _face_z(fy, fx * 0.94) + 0.008),
				float(f[2]), 0.007, HAIR, _head,
				"Fringe%d" % i, 7, 0.015, 0.005))

	# 呆毛：只留一撮主要的上翘，另一撮压到后脑；正面不形成对称的「角」。
	_register_hair(_capsule(Vector3(0.012, 0.330, 0.018), Vector3(0.070, 0.420, -0.018),
			0.058, 0.010, HAIR, _head, "CowlickA", 8))
	_register_hair(_capsule(Vector3(-0.040, 0.326, -0.030), Vector3(-0.082, 0.388, -0.104),
			0.028, 0.006, HAIR, _head, "CowlickB", 8))
	_register_hair(_capsule(Vector3(0.028, 0.330, -0.070), Vector3(0.048, 0.362, -0.124),
			0.026, 0.006, HAIR, _head, "CowlickC", 8))


func _build_arms() -> void:
	for s in [-1.0, 1.0]:
		var tag := "L" if s < 0.0 else "R"
		var arm := Node3D.new()
		arm.name = "Arm" + tag
		arm.position = Vector3(SHOULDER_X * s, SHOULDER_LOCAL_Y, 0.004)
		# 手臂外张 9°：正视图里手臂与躯干之间留出缝，剪影不糊成一块。
		arm.rotation.z = deg_to_rad(9.0 * s)
		arm.rotation.x = deg_to_rad(-4.0)
		_torso.add_child(arm)
		# 上臂：连续放样到肘；前臂/手挂到 Elbow 节点，弯肘时皮肤、甲片和手一起转。
		_part(arm, _rings_mesh([
			[0.040, 0.001, 0.001],
			[0.032, 0.042, 0.042],
			[0.012, 0.070, 0.064],
			[-0.015, 0.080, 0.073],
			[-0.055, 0.074, 0.068],
			[-0.115, 0.061, 0.057],
			[-0.190, 0.052, 0.049],
			[-0.255, 0.044, 0.042],
		], 14), SKIN, "ArmUpper" + tag, true, true)
		var elbow := Node3D.new()
		elbow.name = "Elbow" + tag
		elbow.position = Vector3(0.0, -ELBOW_LEN, 0.004)
		arm.add_child(elbow)
		# 肘部小圆球只负责盖住两段放样的接缝；游戏里被肘甲完全罩住。
		# 改前半径 0.046 比上下臂末端（0.044/0.042）大 2 mm，球面从手臂表面鼓出一圈，
		# 加上反壳就在肘部画出一道非设计的黑环。改后收到 0.043/0.041（略小于臂径，
		# 伸直时完全藏在臂内，弯肘时才在缺口里露出来）并且不进反壳。
		var ej := _blob(arm, Vector3(0.0, -ELBOW_LEN, 0.004), Vector3(0.043, 0.043, 0.041),
				SKIN, "ElbowJoint" + tag)
		if REDO_JOINT:
			ej.set_meta(&"no_outline", true)
		_part(elbow, _rings_mesh([
			[0.000, 0.044, 0.042, 0.042, 0.0],
			[-0.045, 0.045, 0.043, 0.043, 0.0],
			[-0.110, 0.038, 0.036, 0.036, 0.0],
			[-0.180, 0.029, 0.028, 0.028, 0.0],
			[-0.235, 0.025, 0.024, 0.024, 0.0],
			[-0.250, 0.001, 0.001, 0.001, 0.0],
		], 14), SKIN, "ArmLower" + tag, true, true)
		_build_hand(elbow, -0.235, s, tag)
		if s < 0.0:
			_arm_l = arm
			_elbow_l = elbow
		else:
			_arm_r = arm
			_elbow_r = elbow


## 大手：腕掌连续过渡 + 程序化关节手指。
## 每根手指是「关节节点 + 独立胶囊」的链（四指三节、拇指两节），关节有真实枢轴，
## 以后改握紧/张开只改节点旋转；指径收细、间距拉开，近景能看出指缝。
## 掌底停在指根线，不再向下鼓出一块，避免「连指手套」的掌兜。
func _build_hand(parent: Node3D, wrist_y: float, s: float, tag: String) -> void:
	var hand := Node3D.new()
	hand.name = "Hand" + tag
	hand.position = Vector3(0.0, wrist_y, 0.012)
	# 自然垂手：手背朝外（±X），手心朝内贴向大腿，拇指朝前。
	# 原来只偏 14°，手背朝前、掌心朝后，实机正面看到的是掌根，方向正好相反。
	hand.rotation.y = deg_to_rad(-86.0 * s)
	hand.rotation.x = deg_to_rad(-6.0)
	hand.rotation.z = deg_to_rad(-2.0 * s)
	parent.add_child(hand)

	var grip := s > 0.0
	if grip:
		# 右手握持：整只手在「握持框」里从零建，几何见 _build_grip_hand。
		# 左手的放松手型仍走下面的旧几何，两种手型不再共用一个镜像函数。
		_build_grip_hand(hand, tag)
		_hand_r_node = hand
		_hand_r_base_rot = hand.rotation
		_hand_r = Node3D.new()
		_hand_r.name = "HandAnchor"
		_hand_r.position = Vector3(0.0, -0.058, 0.018)
		hand.add_child(_hand_r)
		return
	# 掌：腕口对齐前臂末端（0.023），最宽放到指根线（0.047）。
	# 握持手用加厚掌（厚 36 mm）+ 掌心肉垫：柄落在掌垫和手指之间，不是擦着掌缘过去。
	var palm := [
		[0.028, 0.023, 0.013],
		[0.012, 0.026, 0.014],
		[-0.014, 0.033, 0.015],
		[-0.044, 0.040, 0.016],
		[-0.074, 0.045, 0.016],
		[-0.098, 0.047, 0.015],
		[-0.116, 0.046, 0.013],
		[-0.126, 0.038, 0.011],
	]
	if grip:
		palm = [
			[0.028, 0.023, 0.0140],
			[0.010, 0.027, 0.0150],
			[-0.018, 0.035, 0.0165],
			[-0.046, 0.043, 0.0180],
			[-0.068, 0.047, 0.0180],
			[-0.086, 0.047, 0.0170],
			[-0.100, 0.042, 0.0140],
			[-0.108, 0.033, 0.0110],
		]
	else:
		for r in palm:
			r[2] = float(r[2]) * 1.20
	var palm_mi: MeshInstance3D = _part(hand, _rings_mesh(palm, 16), SKIN, "Palm" + tag, true, true)
	if grip:
		# 掌的截面是按 z=0 对称生成的，直接加厚会把掌面推到柄的近侧面之外（看起来像反手）；
		# 整块掌后移 10 mm：掌面停在 z≈0.008（柄近侧面 0.009 外），掌背到 -0.028。
		palm_mi.position.z = -0.010
	if grip:
		# 小鱼际和拇指侧的肉垫，外表面顶到柄的近侧面
		_blob(hand, Vector3(-0.018, -0.080, -0.001), Vector3(0.026, 0.024, 0.010),
				SKIN, "PadHypo")
		_blob(hand, Vector3(0.030, -0.070, -0.002), Vector3(0.018, 0.020, 0.010),
				SKIN, "PadThenar")

	# 转 90° 后，局部 +X 变成「朝前」：食指在 +X 侧，小指在 -X 侧。
	var outward := 1.0 if s > 0.0 else -1.0
	# 从小指到食指的长度表（-X → +X）；左手镜像。
	var lens := [0.048, 0.058, 0.060, 0.050]
	# 指径：近节 0.0105 → 中节 0.0100 → 远节 0.0092 → 指尖 0.0062。
	# 间距 0.024，相邻手指留出约 2–4 mm 的缝，不再糊成一片。
	for i in range(4):
		var xb := -0.036 + 0.024 * float(i)
		var ln: float = float(lens[i if grip else 3 - i]) * 1.10
		var knuckle := Vector3(xb, -0.075, -0.005) if grip else Vector3(xb, -0.106, 0.004)
		if grip:
			# 抓握角由 tools_scratch 的 grip_lab 求解：指根线提到掌前下缘（柄上方 12 mm），
			# 近节横向压过柄顶，中节折下柄远侧，指尖落在远侧面中线上。
			# 每指三个绝对角：从 -Y 往 +Z 量。
			var grip_ang := [
				Vector3(90.0, 70.0, 140.0),
				Vector3(90.0, 70.0, 140.0),
				Vector3(90.0, 70.0, 140.0),
				Vector3(90.0, 70.0, 140.0),
			]
			var seg := Vector3(0.0220, 0.0210, 0.0270)
			var p := knuckle
			var pts := [p]
			for k in range(3):
				var phi := deg_to_rad(float(grip_ang[i][k]))
				p += Vector3(0.0, -cos(phi), sin(phi)) * float(seg[k])
				pts.append(p)
			_finger_chain(hand, pts, [0.0105, 0.0100, 0.0092, 0.0052], "Finger%dR" % i)
		else:
			var xt := xb * 1.18
			var pts := [
				Vector3(xb, -0.106, 0.004),
				Vector3(lerp(xb, xt, 0.55), -0.106 - ln * 0.55, 0.012),
				Vector3(xt, -0.106 - ln, 0.022),
				Vector3(xt * 1.01, -0.110 - ln, 0.028),
			]
			_finger_chain(hand, pts, [0.0105, 0.0100, 0.0092, 0.0062], "Finger%dL" % i)
		# 掌指关节的小鼓包：只露一点点，和掌背连成一片，不摆一排珠子。
		if grip:
			_blob(hand, knuckle + Vector3(0.0, 0.003, -0.002), Vector3(0.0100, 0.0098, 0.0098),
					SKIN, "Knuckle%d%s" % [i, tag])

	# 拇指：从掌的前侧（展开后的 +X 侧）伸出。
	if grip:
		# 右手拇指两节，从掌前侧斜压过四指前方（沿柄横向扣），不是第六根手指。
		var th := [
			Vector3(0.030, -0.062, 0.012),
			Vector3(0.010, -0.080, 0.040),
			Vector3(-0.014, -0.092, 0.058),
		]
		_finger_chain(hand, th, [0.0125, 0.0110, 0.0058], "ThumbR")
		_blob(hand, th[0], Vector3(0.0138, 0.0130, 0.0128), SKIN, "ThumbBallR")
	else:
		var th := [
			Vector3(outward * 0.026, -0.044, 0.018),
			Vector3(outward * 0.056, -0.070, 0.016),
			Vector3(outward * 0.066, -0.094, 0.012),
			Vector3(outward * 0.070, -0.099, 0.009),
		]
		_finger_chain(hand, th, [0.0125, 0.0110, 0.0095, 0.0048], "ThumbL")
		_blob(hand, th[0], Vector3(0.0138, 0.0130, 0.0128), SKIN, "ThumbBallL")

	if s > 0.0:
		_hand_r_node = hand
		_hand_r_base_rot = hand.rotation
		_hand_r = Node3D.new()
		_hand_r.name = "HandAnchor"
		_hand_r.position = Vector3(0.0, -0.058, 0.018)
		hand.add_child(_hand_r)


# ---- 右手握持（从零重做）--------------------------------------------------
## 握持框 G：原点 = 柄截面中心（手局部），X = 柄轴，+Z = 柄远侧，+Y = 柄面「上」。
## 实测自 GLB：柄轴 (0.9788,-0.1997,0.0453)，握点（GRIP_FIT 后）= (0,-0.0905,0.0265)。
## 手整体绕腕向内偏 11.5°（= 柄轴在手局部 y 向倾角），指根线才与柄轴平行；
## 这是四指能对称绕柄、掌面整片贴住柄近侧面的前提。
const GRIP_AXIS := Vector3(0.9788, -0.1997, 0.0453)
const GRIP_ORIGIN := Vector3(0.0, -0.0905, 0.0265)
## 四指三个绝对角（从 -Y 往 +Z 量），由 tools_scratch/grip_solve2d.py 求解
const GRIP_ANG := Vector3(83.0, 94.0, 182.0)
const GRIP_SEG := Vector3(0.0230, 0.0220, 0.0260)
## 指根（握持框里）：y=-0.025 在掌前下缘、z=-0.0195 在掌面上
const GRIP_ROOT_Y := -0.0250
const GRIP_ROOT_Z := -0.0195


## 右手握持：掌板 + 四指 + 拇指全部在 G 里建，不再借用放松手的镜像几何。
func _build_grip_hand(hand: Node3D, tag: String) -> void:
	var axis := GRIP_AXIS.normalized()
	var zb := (Vector3(0.0, 0.0, 1.0) - axis * axis.z).normalized()
	var yb := zb.cross(axis).normalized()
	var g := Node3D.new()
	g.name = "GripFrame"
	g.transform = Transform3D(Basis(axis, yb, zb), GRIP_ORIGIN)
	hand.add_child(g)

	# 掌板：超椭圆截面（n=6）——掌面平、两侧圆。掌面 z=-0.018，柄近侧面 -0.0175。
	# 每环 [y_G, x 中心, 半宽, 前半厚]；z 中心 -0.0365。
	var rings := [
		[0.116, -0.0237, 0.023, 0.0135],
		[0.099, -0.0202, 0.027, 0.0155],
		[0.071, -0.0147, 0.035, 0.0170],
		[0.044, -0.0091, 0.043, 0.0185],
		[0.022, -0.0045, 0.047, 0.0185],
		[0.004, -0.0009, 0.047, 0.0175],
		[-0.009, 0.0018, 0.046, 0.0150],
		[-0.021, 0.0035, 0.044, 0.0115],
	]
	_part(g, _grip_palm_mesh(rings, 20, 6.0), SKIN, "Palm" + tag, true, true)
	# 掌心肉垫：外表面压进柄近侧面，掌与柄之间不是一条线接触
	_blob(g, Vector3(-0.012, -0.006, -0.0255), Vector3(0.024, 0.022, 0.009),
			SKIN, "PadHypo" + tag)
	_blob(g, Vector3(0.018, 0.012, -0.0265), Vector3(0.016, 0.018, 0.008),
			SKIN, "PadThenar" + tag)

	# 四指：指根在掌缘，近/中节贴柄底，远节立起贴柄远侧面，指尖露在远侧。
	for i in range(4):
		var xb := -0.036 + 0.024 * float(i)
		var p := Vector3(xb, GRIP_ROOT_Y, GRIP_ROOT_Z)
		var pts := [p]
		for k in range(3):
			var phi := deg_to_rad(float(GRIP_ANG[k]))
			p += Vector3(0.0, -cos(phi), sin(phi)) * float(GRIP_SEG[k])
			pts.append(p)
		_finger_chain(g, pts, [0.0105, 0.0100, 0.0092, 0.0052], "Finger%d%s" % [i, tag])
		_blob(g, pts[0] + Vector3(0.0, 0.003, -0.002), Vector3(0.0100, 0.0098, 0.0098),
				SKIN, "Knuckle%d%s" % [i, tag])

	# 拇指：从拇指侧掌缘拱过柄顶，指腹压到柄远侧、落在食指远节上。
	var th := [
		Vector3(0.036, 0.036, -0.012),
		Vector3(0.050, 0.026, 0.012),
		Vector3(0.030, 0.010, 0.029),
		Vector3(0.012, 0.004, 0.030),
	]
	_finger_chain(g, th, [0.0125, 0.0115, 0.0090, 0.0058], "Thumb" + tag)
	_blob(g, th[0], Vector3(0.0138, 0.0130, 0.0128), SKIN, "ThumbBall" + tag)


## 掌板放样：超椭圆截面（n 越大越方），每环 [y, x中心, 半宽, 前半厚]
func _grip_palm_mesh(rings: Array, sides: int, n: float) -> ArrayMesh:
	sides = _q(sides)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var e := 2.0 / n
	var zc := -0.0365
	var m := rings.size()
	for ri in range(m):
		var r: Array = rings[ri]
		var y := float(r[0])
		var xc := float(r[1])
		var rx := float(r[2])
		var rz := float(r[3])
		for i in range(sides):
			var a := TAU * float(i) / float(sides)
			var cx := cos(a)
			var sz := sin(a)
			var x := xc + signf(cx) * pow(absf(cx), e) * rx
			var z := zc + signf(sz) * pow(absf(sz), e) * rz
			st.add_vertex(Vector3(x, y, z))
	var top_c := m * sides
	var bot_c := top_c + 1
	st.add_vertex(Vector3(float(rings[0][1]), float(rings[0][0]), zc))
	st.add_vertex(Vector3(float(rings[m - 1][1]), float(rings[m - 1][0]), zc))
	for ri in range(m - 1):
		for i in range(sides):
			var j := (i + 1) % sides
			var b0 := ri * sides + i
			var b1 := ri * sides + j
			var t0 := (ri + 1) * sides + i
			var t1 := (ri + 1) * sides + j
			st.add_index(b0); st.add_index(t0); st.add_index(t1)
			st.add_index(b0); st.add_index(t1); st.add_index(b1)
	for i in range(sides):
		st.add_index(top_c); st.add_index(i); st.add_index((i + 1) % sides)
		var base := (m - 1) * sides
		st.add_index(bot_c); st.add_index(base + (i + 1) % sides); st.add_index(base + i)
	st.generate_normals()
	return st.commit()


func _build_legs() -> void:
	for s in [-1.0, 1.0]:
		var tag := "L" if s < 0.0 else "R"
		var leg := Node3D.new()
		leg.name = "Leg" + tag
		leg.position = Vector3(0.095 * s, 0.0, 0.0)
		leg.rotation.y = deg_to_rad(5.0 * s)
		# 腿整体等比缩放（改前 1.0 / 改后 0.906）：环表、膝枢轴、脚、腿甲全部跟着
		# 一起缩，髋高从 0.635 落到 0.575。等比缩放不产生切变，弯膝时小腿不会歪。
		leg.scale = Vector3(LEG_SCALE, LEG_SCALE, LEG_SCALE)
		_pelvis.add_child(leg)
		# 大腿：连续放样到膝；小腿/脚挂到 Knee 节点，弯膝时皮肤、甲片和脚一起转。
		_part(leg, _rings_mesh([
			[0.070, 0.001, 0.001],
			[0.045, 0.056, 0.054],
			[0.000, 0.075, 0.073],
			[-0.060, 0.077, 0.075],
			[-0.140, 0.068, 0.066],
			[-0.220, 0.056, 0.054],
			[-0.285, 0.048, 0.046],
		], 14), SKIN, "ThighMesh" + tag, true, true)
		var knee := Node3D.new()
		knee.name = "Knee" + tag
		knee.position = Vector3(0.0, -THIGH_LEN, 0.006)
		leg.add_child(knee)
		# 膝球盖接缝；膝甲/绑腿会把它罩住。
		# 与肘球同一个问题：改前 0.051 比大腿/小腿末端（0.048/0.046）大 3 mm，
		# 改后收到 0.047/0.045 且不进反壳。
		var kj := _blob(leg, Vector3(0.0, -THIGH_LEN, 0.006), Vector3(0.047, 0.047, 0.045),
				SKIN, "KneeJoint" + tag)
		if REDO_JOINT:
			kj.set_meta(&"no_outline", true)
		_part(knee, _rings_mesh([
			[0.000, 0.048, 0.046, 0.046, 0.0],
			[-0.035, 0.050, 0.048, 0.048, 0.0],
			[-0.115, 0.042, 0.041, 0.041, 0.0],
			[-0.195, 0.033, 0.032, 0.032, 0.0],
			[-0.263, 0.028, 0.028, 0.028, 0.0],
			[-0.280, 0.001, 0.001, 0.001, 0.0],
		], 14), SKIN, "ShinMesh" + tag, true, true)
		_build_foot(knee, s, tag)
		# 脚踝挂点：鞋（feet 槽）单独成对，按这个节点挂，弯膝/行走时跟脚一起动。
		# 只做定位空节点，不改脚部网格的父子关系（描边/显隐仍看 _foot_parts）。
		var ankle := Node3D.new()
		ankle.name = "FootAnchor" + tag
		ankle.position = Vector3(0.0, -SHIN_LEN, 0.0)
		knee.add_child(ankle)
		if s < 0.0:
			_leg_l = leg
			_knee_l = knee
			_foot_l = ankle
		else:
			_leg_r = leg
			_knee_r = knee
			_foot_r = ankle


## 脚：脚跟到脚趾一整块放样。截面是「圆角方」超椭圆 —— 脚底平、脚背有坡度，
## 中段收窄抬底做足弓，脚踝由脚背最后一段直接收上去，和 shin 之间不留台阶。
func _build_foot(knee: Node3D, s: float, tag: String) -> void:
	var base_y := -SHIN_LEN
	# 地面线（膝节点局部）：小腿长 + 踝到地 84.6 mm，与旧脚底完全对齐（旧椭球最低点
	# 在 -0.3494，不是几何下限 -0.350），站姿高度与落地深度都不变。
	var gy := base_y - 0.0846
	# 主脚掌：脚跟 → 足弓 → 脚踝 → 前掌 → 趾根。底高就是与地面接触的底面，
	# 足弓段抬 10–12 mm；脚底由 _foot_loft 按「朝下法线」直接压成 SKIN_DARK。
	_foot_parts.append(_foot_loft(knee, [
		[-0.100, 0.030, gy + 0.020, gy + 0.056],
		[-0.086, 0.044, gy + 0.000, gy + 0.072],
		[-0.060, 0.048, gy + 0.000, gy + 0.082],
		[-0.032, 0.042, gy + 0.010, gy + 0.092],
		[-0.012, 0.034, gy + 0.012, gy + 0.098],
		[0.012, 0.039, gy + 0.006, gy + 0.088],
		[0.046, 0.054, gy + 0.000, gy + 0.066],
		[0.080, 0.062, gy + 0.000, gy + 0.050],
		[0.110, 0.063, gy + 0.000, gy + 0.043],
		[0.132, 0.057, gy + 0.000, gy + 0.036],
	], SKIN, "Foot" + tag, 12, SKIN_DARK))
	# 脚跟：补后跟圆弧的短放样，底面同样压暗；整体藏在脚掌轮廓内侧，不进反壳。
	var heel := _foot_loft(knee, [
		[-0.101, 0.028, gy + 0.014, gy + 0.046],
		[-0.090, 0.040, gy + 0.000, gy + 0.058],
		[-0.070, 0.042, gy + 0.000, gy + 0.064],
		[-0.054, 0.036, gy + 0.006, gy + 0.062],
	], SKIN, "Heel" + tag, 10, SKIN_DARK)
	heel.set_meta(&"no_outline", true)
	_foot_parts.append(heel)
	# 三只脚趾：大趾在内侧、最长；趾间留 1–3 mm 缝，正面能数清三组。
	var toe_rings := [
		[[0.126, 0.021, gy + 0.002, gy + 0.042],
		 [0.150, 0.022, gy + 0.000, gy + 0.040],
		 [0.170, 0.017, gy + 0.002, gy + 0.032],
		 [0.178, 0.007, gy + 0.006, gy + 0.023]],
		[[0.124, 0.016, gy + 0.002, gy + 0.037],
		 [0.146, 0.017, gy + 0.000, gy + 0.035],
		 [0.164, 0.013, gy + 0.002, gy + 0.029],
		 [0.172, 0.005, gy + 0.006, gy + 0.021]],
		[[0.120, 0.014, gy + 0.002, gy + 0.033],
		 [0.142, 0.015, gy + 0.000, gy + 0.031],
		 [0.158, 0.011, gy + 0.002, gy + 0.025],
		 [0.166, 0.005, gy + 0.006, gy + 0.018]],
	]
	for i in range(3):
		var tx := (0.034 - 0.0325 * float(i)) * -s
		var toe := _foot_loft(knee, toe_rings[i], SKIN, "Toe%d%s" % [i, tag], 8, SKIN_DARK)
		toe.position.x = tx
		_foot_parts.append(toe)


## 脚部横截面放样：截面在 XY 平面、沿 +Z（脚跟 → 脚趾）排布。
## rings = [[z, 半宽, 底高, 顶高], ...]；底高/顶高是膝节点局部的绝对 y。
## 超椭圆指数 0.62 把椭圆压成圆角方，底面因此是平的而不是一条球面切线。
## under 不透明时，朝下法线的三角形单独进第二个 surface、用 under 色 ——
## 脚底直接压在脚掌本体上，不再生成独立的鞋底厚度层。
func _foot_loft(parent: Node3D, rings: Array, col: Color, nm: String,
		sides := 12, under := Color(0, 0, 0, 0)) -> MeshInstance3D:
	var ns := _q(sides)
	var n := rings.size()
	var pos: Array = []
	for r in rings:
		var z := float(r[0])
		var rx := float(r[1])
		var yb := float(r[2])
		var yt := float(r[3])
		var yc := (yb + yt) * 0.5
		var ry := (yt - yb) * 0.5
		for j in range(ns):
			var a := TAU * float(j) / float(ns)
			var ca := cos(a)
			var sa := sin(a)
			pos.append(Vector3(rx * signf(ca) * pow(absf(ca), 0.62),
					yc + ry * signf(sa) * pow(absf(sa), 0.62), z))
	var r0: Array = rings[0]
	var back_c := pos.size()
	pos.append(Vector3(0.0, (float(r0[2]) + float(r0[3])) * 0.5, float(r0[0])))
	var rf: Array = rings[n - 1]
	var front_c := pos.size()
	pos.append(Vector3(0.0, (float(rf[2]) + float(rf[3])) * 0.5, float(rf[0])))
	# 三角形（索引）与逐顶点平滑法线：累计面法线后归一化，和原 generate_normals 一致。
	var tris: Array = []
	for ri in range(n - 1):
		for j in range(ns):
			var j2 := (j + 1) % ns
			var b0 := ri * ns + j
			var b1 := ri * ns + j2
			var t0 := (ri + 1) * ns + j
			var t1 := (ri + 1) * ns + j2
			tris.append([b0, t0, t1])
			tris.append([b0, t1, b1])
	for j in range(ns):
		tris.append([back_c, j, (j + 1) % ns])
		var base := (n - 1) * ns
		tris.append([front_c, base + (j + 1) % ns, base + j])
	var acc: Array = []
	acc.resize(pos.size())
	acc.fill(Vector3.ZERO)
	for t in tris:
		var a: Vector3 = pos[t[0]]
		var b: Vector3 = pos[t[1]]
		var c: Vector3 = pos[t[2]]
		# Godot 的绕序法线 = (c-a)×(b-a)，与 generate_normals 同向
		var fn := (c - a).cross(b - a)
		acc[t[0]] = acc[t[0]] + fn
		acc[t[1]] = acc[t[1]] + fn
		acc[t[2]] = acc[t[2]] + fn
	var st_skin := SurfaceTool.new()
	st_skin.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_dark := SurfaceTool.new()
	st_dark.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n_skin := 0
	var n_dark := 0
	for t in tris:
		var a: Vector3 = pos[t[0]]
		var b: Vector3 = pos[t[1]]
		var c: Vector3 = pos[t[2]]
		var fn := (c - a).cross(b - a)
		var dark := under.a > 0.0 and fn.normalized().y < -0.42
		var st := st_dark if dark else st_skin
		for k in t:
			st.set_normal((acc[k] as Vector3).normalized())
			st.add_vertex(pos[k])
		if dark:
			n_dark += 3
		else:
			n_skin += 3
	var mesh := ArrayMesh.new()
	if n_skin > 0:
		st_skin.commit(mesh)
		mesh.surface_set_material(0, _toon(col))
	if n_dark > 0:
		st_dark.commit(mesh)
		mesh.surface_set_material(mesh.get_surface_count() - 1, _toon(under))
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.mesh = mesh
	parent.add_child(mi)
	return mi


# =========================================================================
# 几何工具：椭圆环放样（共享顶点 → 平滑法线）
# =========================================================================
## 圆周段数；lod_level=1 时压到约 65%，最低 6 段。
func _q(n: int) -> int:
	if lod_level <= 0:
		return n
	return maxi(6, int(round(float(n) * 0.65)))


## rings = [[y, 半宽, 前半深, 后半深, z偏移], ...] 或 [y, 半宽, 半深]
func _rings_mesh(rings: Array, sides: int, cap_bottom := true,
		cap_top := true, keep_sides := false) -> ArrayMesh:
	if not keep_sides:
		sides = _q(sides)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := rings.size()
	for ri in range(n):
		var r: Array = rings[ri]
		var y := float(r[0])
		var rx := float(r[1])
		var rzf := float(r[2])
		var rzb := float(r[3]) if r.size() > 3 else rzf
		var cz := float(r[4]) if r.size() > 4 else 0.0
		for i in range(sides):
			var a := TAU * float(i) / float(sides)
			var s := sin(a)
			var rz := rzf if s >= 0.0 else rzb
			st.add_vertex(Vector3(cos(a) * rx, y, cz + s * rz))
	var bottom_center := n * sides
	var top_center := bottom_center + 1
	if cap_bottom:
		var r0: Array = rings[0]
		st.add_vertex(Vector3(0.0, float(r0[0]), float(r0[4]) if r0.size() > 4 else 0.0))
	if cap_top:
		var r1: Array = rings[n - 1]
		st.add_vertex(Vector3(0.0, float(r1[0]), float(r1[4]) if r1.size() > 4 else 0.0))
	for ri in range(n - 1):
		for i in range(sides):
			var j := (i + 1) % sides
			var b0 := ri * sides + i
			var b1 := ri * sides + j
			var t0 := (ri + 1) * sides + i
			var t1 := (ri + 1) * sides + j
			st.add_index(b0); st.add_index(t0); st.add_index(t1)
			st.add_index(b0); st.add_index(t1); st.add_index(b1)
	if cap_bottom:
		for i in range(sides):
			st.add_index(bottom_center)
			st.add_index(i)
			st.add_index((i + 1) % sides)
	if cap_top:
		var base := (n - 1) * sides
		for i in range(sides):
			var j := (i + 1) % sides
			st.add_index(top_center)
			st.add_index(base + j)
			st.add_index(base + i)
	st.generate_normals()
	return st.commit()


## 折线管：沿一串点放样，半径逐点变化，两端封口。
## 手指/拇指用这个：一根连续网格，弯关节处没有分段胶囊的内部描边。
func _tube_path(points: Array, radii: Array, col: Color, parent: Node3D,
		nm: String, sides := 10) -> MeshInstance3D:
	var ns := _q(sides)
	var n := points.size()
	var tangents: Array = []
	for i in range(n):
		var t: Vector3
		if i == 0:
			t = points[1] - points[0]
		elif i == n - 1:
			t = points[n - 1] - points[n - 2]
		else:
			t = points[i + 1] - points[i - 1]
		tangents.append(t.normalized())
	var ref := Vector3(0.0, 0.0, 1.0)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(n):
		var t: Vector3 = tangents[i]
		var side := t.cross(ref)
		if side.length_squared() < 0.001:
			side = t.cross(Vector3(1.0, 0.0, 0.0))
		side = side.normalized()
		var up := side.cross(t).normalized()
		var c: Vector3 = points[i]
		var r: float = radii[i]
		for j in range(ns):
			var a := TAU * float(j) / float(ns)
			st.add_vertex(c + side * cos(a) * r + up * sin(a) * r)
	for i in range(n - 1):
		for j in range(ns):
			var k := (j + 1) % ns
			var a0 := i * ns + j
			var a1 := i * ns + k
			var b0 := (i + 1) * ns + j
			var b1 := (i + 1) * ns + k
			st.add_index(a0)
			st.add_index(b0)
			st.add_index(b1)
			st.add_index(a0)
			st.add_index(b1)
			st.add_index(a1)
	var base_c := n * ns
	st.add_vertex(points[0] - tangents[0] * 0.004)
	for j in range(ns):
		var k := (j + 1) % ns
		st.add_index(base_c)
		st.add_index(j)
		st.add_index(k)
	var tip_i := n - 1
	var tip_c := n * ns + 1
	st.add_vertex(points[tip_i] + tangents[tip_i] * 0.003)
	var tip_base := tip_i * ns
	for j in range(ns):
		var k := (j + 1) % ns
		st.add_index(tip_base + j)
		st.add_index(tip_c)
		st.add_index(tip_base + k)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.mesh = st.commit()
	mi.material_override = _toon(col)
	parent.add_child(mi)
	return mi


## 胶囊体：两端半球 + 中间变径，沿 a→b 摆放。四肢/手指/头发都用它。
## r0z/r1z 给 -1 时截面为圆；给正值可做扁发束/布条。
func _capsule(a: Vector3, b: Vector3, r0: float, r1: float, col: Color,
		parent: Node3D, nm: String, sides := 10,
		r0z := -1.0, r1z := -1.0) -> MeshInstance3D:
	var z0: float = r0 if r0z <= 0.0 else r0z
	var z1: float = r1 if r1z <= 0.0 else r1z
	var dir := b - a
	var length := dir.length()
	var rings: Array = []
	var cap_steps := 3 if lod_level <= 0 else 2
	var body_steps := 5 if lod_level <= 0 else 4
	for k in range(cap_steps):
		var th := -PI * 0.5 + (PI * 0.5) * float(k) / float(cap_steps)
		var cr: float = cos(th)
		rings.append([r0 * sin(th), r0 * cr, z0 * cr])
	for k in range(body_steps):
		var t := float(k) / float(body_steps - 1)
		rings.append([length * t, lerpf(r0, r1, t), lerpf(z0, z1, t)])
	for k in range(1, cap_steps + 1):
		var th := (PI * 0.5) * float(k) / float(cap_steps)
		var cr: float = cos(th)
		rings.append([length + r1 * sin(th), r1 * cr, z1 * cr])
	var y := dir.normalized()
	var ref := Vector3(0.0, 0.0, 1.0) if absf(y.z) < 0.9 else Vector3(1.0, 0.0, 0.0)
	var x := ref.cross(y).normalized()
	var z := x.cross(y).normalized()
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.mesh = _rings_mesh(rings, sides, true, true)
	mi.material_override = _toon(col)
	mi.transform = Transform3D(Basis(x, y, z), a)
	parent.add_child(mi)
	return mi


## 关节指链：pts = [指根, 近节端, 中节端, 指尖]，radii 逐点。
## 每个关节是一个 Node3D（局部 +Y 指向下一节），胶囊挂在关节下；
## 关节之间是父子关系，所以整根手指是「程序化」的——改某个关节的 rotation 就能握紧/张开。
func _finger_chain(parent: Node3D, pts: Array, radii: Array, nm: String) -> void:
	var joint: Node3D = null
	var prev_len := 0.0
	var acc := Basis.IDENTITY
	for i in range(pts.size() - 1):
		var a: Vector3 = pts[i]
		var b: Vector3 = pts[i + 1]
		var dir := (b - a).normalized()
		var ln := (b - a).length()
		var j := Node3D.new()
		j.name = "%s_J%d" % [nm, i]
		if i == 0:
			var ref := Vector3(0.0, 0.0, 1.0) if absf(dir.z) < 0.9 else Vector3(1.0, 0.0, 0.0)
			var bx := ref.cross(dir).normalized()
			var bz := bx.cross(dir).normalized()
			acc = Basis(bx, dir, bz)
			j.transform = Transform3D(acc, a)
			parent.add_child(j)
		else:
			# 下一关节挂在上一关节末端，局部朝向 = 相对上一节的方向旋转
			var local_dir := acc.inverse() * dir
			var jb := Basis(Quaternion(Vector3.UP, local_dir))
			j.transform = Transform3D(jb, Vector3(0.0, prev_len, 0.0))
			joint.add_child(j)
			acc = acc * jb
		_capsule(Vector3.ZERO, Vector3(0.0, ln, 0.0), float(radii[i]), float(radii[i + 1]),
				SKIN, j, "%s_Seg%d" % [nm, i], 8)
		prev_len = ln
		joint = j


## 椭球：半径直接烘进网格，节点只做位移/旋转，避免缩放把描边一起放大。
func _blob(parent: Node3D, pos: Vector3, radii: Vector3, col: Color, nm: String,
		rot := Vector3.ZERO) -> MeshInstance3D:
	var lat := 10 if lod_level <= 0 else 7
	var lon := _q(16)
	var rings: Array = []
	for i in range(1, lat):
		var th := -PI * 0.5 + PI * float(i) / float(lat)
		var cr: float = cos(th)
		rings.append([radii.y * sin(th), radii.x * cr, radii.z * cr, radii.z * cr, 0.0])
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.mesh = _rings_mesh(rings, lon, true, true)
	mi.material_override = _toon(col)
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi


func _part(parent: Node3D, mesh: Mesh, col: Color, nm: String,
		cap_bottom := true, cap_top := true) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.mesh = mesh
	mi.material_override = _toon(col)
	parent.add_child(mi)
	return mi


func _toon(col: Color) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = TOON
	m.set_shader_parameter("tint_color", col)
	return m


## 某个高度上的颅骨半径：[半宽, 前半深, 后半深, z偏移]
func _head_rad_at(y: float) -> Array:
	if y <= float(HEAD_RINGS[0][0]):
		var r0: Array = HEAD_RINGS[0]
		return [float(r0[1]), float(r0[2]), float(r0[3]), float(r0[4])]
	for i in range(HEAD_RINGS.size() - 1):
		var r0: Array = HEAD_RINGS[i]
		var r1: Array = HEAD_RINGS[i + 1]
		if y <= float(r1[0]):
			var t := clampf((y - float(r0[0])) / maxf(float(r1[0]) - float(r0[0]), 0.0001),
					0.0, 1.0)
			return [lerpf(float(r0[1]), float(r1[1]), t),
					lerpf(float(r0[2]), float(r1[2]), t),
					lerpf(float(r0[3]), float(r1[3]), t),
					lerpf(float(r0[4]), float(r1[4]), t)]
	var rl: Array = HEAD_RINGS[HEAD_RINGS.size() - 1]
	return [float(rl[1]), float(rl[2]), float(rl[3]), float(rl[4])]


## 脸面（+Z 半侧）在给定高度/横坐标上的 z，刘海/贴片用它贴面。
func _face_z(y: float, x: float) -> float:
	var r := _head_rad_at(y)
	var rx: float = float(r[0])
	var rzf: float = float(r[1])
	var cz: float = float(r[3])
	if rx <= 0.0001:
		return cz
	var k := clampf(absf(x) / rx, 0.0, 1.0)
	return cz + rzf * sqrt(maxf(1.0 - k * k, 0.0))


func _add_outline() -> void:
	var ol := OUTLINE.new()
	ol.name = "CartoonOutline"
	ol.width_px = 3.4
	add_child(ol)
	_outline = ol


# =========================================================================
# 对外接口（player.gd / tools.gd / world_gen 沿用的旧素体协议）
# =========================================================================
func get_hand_anchor() -> Node3D:
	return _hand_r


## 待机基准姿势下，HandAnchor 相对模型空间的旋转基（PlayerGear 挂主手用）。
func hand_rest_basis_model() -> Basis:
	return _hand_rest_basis_model

func body_height() -> float:
	return CHIN_Y + TOP_OFF

func eye_height() -> float:
	return CHIN_Y + EYE_OFF

## world_gen 用它判断：本模型自带反壳，不再叠外部 CharOutline。
func has_own_outline() -> bool:
	return true

func set_outline_enabled(on: bool) -> void:
	if _outline != null and _outline.has_method("set_enabled"):
		_outline.call("set_enabled", on)


## 旧素体的接口：外部 CharOutline 不再叠到本模型上，这里保持幂等。
func ensure_outline(_width: float = 2.8) -> void:
	if _outline == null:
		_add_outline()


# ---- 姿态 / 动画 ---------------------------------------------------------
func drive_anim_state(planar_speed: float) -> void:
	_driven = true
	_pose_lock = false
	_speed = planar_speed


func swing() -> void:
	_swing_t = 0.0001


func set_head_look(p: float) -> void:
	_head_look = clampf(p, -0.55, 0.55)


func _idle_pose() -> void:
	_leg_l.rotation.x = 0.0
	_leg_r.rotation.x = 0.0
	_knee_l.rotation.x = 0.0
	_knee_r.rotation.x = 0.0
	_arm_l.rotation = _arm_base_l
	_arm_r.rotation = _arm_base_r
	_arm_l.rotation.x += 0.06
	_arm_r.rotation.x += 0.06
	_elbow_l.rotation.x = -0.22
	_elbow_r.rotation.x = -0.22
	_torso.rotation = Vector3.ZERO
	_head.rotation = Vector3.ZERO
	_pelvis.position.y = HIP_Y


func _idle_anim(dt: float) -> void:
	var b := sin(_t * 1.35)
	_torso.rotation.x = -0.02 + 0.012 * b
	_torso.rotation.z = 0.0
	_arm_l.rotation = _arm_base_l
	_arm_r.rotation = _arm_base_r
	_arm_l.rotation.x += 0.06 + 0.03 * b
	_arm_r.rotation.x += 0.06 + 0.03 * b
	_elbow_l.rotation.x = -0.22 - 0.03 * b
	_elbow_r.rotation.x = -0.22 - 0.03 * b
	_head.rotation.x = _head_look * 0.45
	_pelvis.position.y = HIP_Y + 0.004 * b


func _animate(dt: float) -> void:
	var air := false
	var cb := get_parent() as CharacterBody3D
	if cb != null:
		if cb.is_on_floor():
			_air_t = 0.0
		else:
			_air_t += dt
		air = _air_t > AIR_DEBOUNCE or cb.velocity.y > 1.5

	var w := clampf(_speed / 5.2, 0.0, 1.0)
	var r := clampf((_speed - RUN_ENTER_SPEED) / 2.4, 0.0, 1.0)
	_phase += dt * (PHASE_BASE + _speed * PHASE_PER_SPEED)

	var amp := 0.36 * w + 0.46 * r
	var kmax := 0.34 * w + 0.86 * r

	var hip_l := -amp * sin(_phase)
	var hip_r := amp * sin(_phase)
	var knee_l := kmax * maxf(0.0, sin(_phase + 1.9))
	var knee_r := kmax * maxf(0.0, sin(_phase + PI + 1.9))
	var arm_l := amp * 0.85 * sin(_phase)
	var arm_r := -amp * 0.85 * sin(_phase)
	var elbow := -(0.16 + 0.55 * r * maxf(0.0, sin(_phase) * 0.5 + 0.5))

	if air:
		hip_l = -0.42
		hip_r = -0.30
		knee_l = 1.02
		knee_r = 0.86
		arm_l = -1.30
		arm_r = -1.15
		elbow = -0.55

	var swinging := _swing_t > 0.0
	var has_wpn := _hand_r != null and _hand_r.get_child_count() > 0
	if swinging:
		_swing_t += dt
		var k := _swing_t / ATTACK_LEN
		if has_wpn:
			# 持械出招：肩只前摆 0.95、手不抬到脸；腕部反补 (arm+elbow)，
			# 让工具在世界里保持接近竖直，刃/矛尖不会翻到身后、也不会扫到脸。
			var aw := 0.0
			if k < 0.30:
				aw = lerpf(0.0, 0.45, k / 0.30)
			elif k < 0.62:
				aw = lerpf(0.45, -0.95, (k - 0.30) / 0.32)
			else:
				aw = lerpf(-0.95, 0.0, (k - 0.62) / 0.38)
			arm_r = aw
			elbow = -0.25 - maxf(0.0, -aw) * 0.30
		else:
			var a := 0.0
			if k < 0.28:
				a = lerpf(0.0, 0.62, k / 0.28)
			elif k < 0.60:
				a = lerpf(0.62, -1.62, (k - 0.28) / 0.32)
			else:
				a = lerpf(-1.62, 0.0, (k - 0.60) / 0.40)
			arm_r = a
			elbow = -0.42 - maxf(0.0, -a) * 0.55
		if k >= 1.0:
			_swing_t = 0.0

	_leg_l.rotation.x = hip_l
	_leg_r.rotation.x = hip_r
	_knee_l.rotation.x = knee_l
	_knee_r.rotation.x = knee_r
	_arm_l.rotation = _arm_base_l
	_arm_r.rotation = _arm_base_r
	_arm_l.rotation.x += arm_l
	_arm_r.rotation.x += arm_r
	_elbow_l.rotation.x = elbow
	_elbow_r.rotation.x = elbow
	# 右手腕保持基础朝向；持械时柄沿手腕侧向轴，前挥不会改变武器指向
	if _hand_r_node != null:
		_hand_r_node.rotation = _hand_r_base_rot

	_torso.rotation.x = -0.03 - 0.15 * r
	_torso.rotation.z = 0.025 * sin(_phase)
	_pelvis.position.y = HIP_Y - 0.018 * absf(sin(_phase)) * (0.4 * w + 0.6 * r)
	_head.rotation.x = _head_look * 0.45 + 0.10 * r


## 探针定格：kind = idle / walk / run / jump / attack，ph 为相位（0..1）
func debug_pose(kind: String, ph := 0.0) -> void:
	_pose_lock = true
	_driven = false
	_speed = 0.0
	_phase = ph * TAU
	_swing_t = 0.0
	_leg_l.rotation.x = 0.0
	_leg_r.rotation.x = 0.0
	_knee_l.rotation.x = 0.0
	_knee_r.rotation.x = 0.0
	_arm_l.rotation = _arm_base_l
	_arm_r.rotation = _arm_base_r
	_elbow_l.rotation.x = -0.16
	_elbow_r.rotation.x = -0.16
	_torso.rotation = Vector3.ZERO
	_pelvis.position.y = HIP_Y
	_head.rotation.x = _head_look * 0.45
	match kind:
		"walk":
			var amp := 0.36
			_leg_l.rotation.x = -amp * sin(_phase)
			_leg_r.rotation.x = amp * sin(_phase)
			_knee_l.rotation.x = 0.34 * maxf(0.0, sin(_phase + 1.9))
			_knee_r.rotation.x = 0.34 * maxf(0.0, sin(_phase + PI + 1.9))
			_arm_l.rotation.x += amp * 0.85 * sin(_phase)
			_arm_r.rotation.x += -amp * 0.85 * sin(_phase)
		"run":
			var amp2 := 0.82
			_leg_l.rotation.x = -amp2 * sin(_phase)
			_leg_r.rotation.x = amp2 * sin(_phase)
			_knee_l.rotation.x = 0.86 * maxf(0.0, sin(_phase + 1.9))
			_knee_r.rotation.x = 0.86 * maxf(0.0, sin(_phase + PI + 1.9))
			_arm_l.rotation.x += amp2 * 0.85 * sin(_phase)
			_arm_r.rotation.x += -amp2 * 0.85 * sin(_phase)
			_elbow_l.rotation.x = -0.75
			_elbow_r.rotation.x = -0.75
			_torso.rotation.x = -0.18
		"jump":
			_leg_l.rotation.x = -0.42
			_leg_r.rotation.x = -0.30
			_knee_l.rotation.x = 1.02
			_knee_r.rotation.x = 0.86
			_arm_l.rotation.x += -1.30
			_arm_r.rotation.x += -1.15
		"attack":
			# 直拳：上臂前送、肘微弯，拳头停在胸/肩高度；原来肘折得太狠，
			# 手会糊到脸上（验收图里像捂脸）。
			_arm_r.rotation.x += -1.12
			_arm_r.rotation.z += -0.10
			_elbow_r.rotation.x = -0.28
			_torso.rotation.y = -0.16
			_head.rotation.y = -0.08


func set_pose(knee_deg: float, elbow_deg: float) -> void:
	_pose_lock = true
	var k := deg_to_rad(knee_deg)
	var e := deg_to_rad(elbow_deg)
	_knee_l.rotation.x = k
	_knee_r.rotation.x = k
	_elbow_l.rotation.x = -e
	_elbow_r.rotation.x = -e


# =========================================================================
# 护甲：六个挂点（head/body/shoulders/arms/belt/legs）× 四档
# 坐标全部按新素体的节点局部空间重算；旧 simple_survivor 的甲片尺寸不复用。
# =========================================================================
func _register_hair(mi: MeshInstance3D) -> void:
	_hair_parts.append(mi)
	mi.set_meta(&"hair_piece", true)


## 全局描边开关是否打开。同步头发/布料时必须一起看：
## 反壳默认是关的（world_gen 的 --char-outline 语义），
## 如果这里只写 c.visible = show，会把已经关掉的反壳重新点亮。
func _outline_on() -> bool:
	return _outline != null and bool(_outline.get("enabled"))


func _sync_hair() -> void:
	var show := not _head_armored
	for mi in _hair_parts:
		if not is_instance_valid(mi):
			continue
		mi.visible = show
		for c in mi.get_children():
			if c is MeshInstance3D and c.name == "CharOutlineShell":
				c.visible = show and _outline_on()
	for mi in _ear_parts:
		if is_instance_valid(mi):
			mi.visible = show
			for c in mi.get_children():
				if c is MeshInstance3D and c.name == "CharOutlineShell":
					c.visible = show and _outline_on()


func _sync_cloth() -> void:
	var hide_hip := _belt_armored
	for mi in _shorts_parts:
		if is_instance_valid(mi):
			mi.visible = not hide_hip
			for c in mi.get_children():
				if c is MeshInstance3D and c.name == "CharOutlineShell":
					c.visible = not hide_hip and _outline_on()
	for mi in _tatters:
		if is_instance_valid(mi):
			mi.visible = not hide_hip
			for c in mi.get_children():
				if c is MeshInstance3D and c.name == "CharOutlineShell":
					c.visible = not hide_hip and _outline_on()
	for mi in _rope_parts:
		if is_instance_valid(mi):
			mi.visible = not hide_hip
			for c in mi.get_children():
				if c is MeshInstance3D and c.name == "CharOutlineShell":
					c.visible = not hide_hip and _outline_on()
	for mi in _foot_parts:
		if is_instance_valid(mi):
			# 只有穿鞋（feet）才藏素体脚；腿甲只管小腿，脚不再跟着腿甲消失
			mi.visible = not _feet_armored
			for c in mi.get_children():
				if c is MeshInstance3D and c.name == "CharOutlineShell":
					c.visible = not _feet_armored and _outline_on()


func _box(parent: Node3D, size: Vector3, pos: Vector3, col: Color, nm: String,
		rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = _toon(col)
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi


func _torso_rad_at(y: float) -> Array:
	if y <= float(TORSO_RINGS[0][0]):
		var r0: Array = TORSO_RINGS[0]
		return [float(r0[1]), float(r0[2]), float(r0[3]), float(r0[4])]
	for i in range(TORSO_RINGS.size() - 1):
		var r0: Array = TORSO_RINGS[i]
		var r1: Array = TORSO_RINGS[i + 1]
		if y <= float(r1[0]):
			var t := clampf((y - float(r0[0])) / maxf(float(r1[0]) - float(r0[0]), 0.0001),
					0.0, 1.0)
			return [lerpf(float(r0[1]), float(r1[1]), t),
					lerpf(float(r0[2]), float(r1[2]), t),
					lerpf(float(r0[3]), float(r1[3]), t),
					lerpf(float(r0[4]), float(r1[4]), t)]
	var rl: Array = TORSO_RINGS[TORSO_RINGS.size() - 1]
	return [float(rl[1]), float(rl[2]), float(rl[3]), float(rl[4])]


## 胸甲：整圈壳体，腋下侧沿自动降低，避开肩/上臂；前后高到锁骨。
func _torso_shell_mesh(gap := 0.022, rows := 9, sides := 24) -> ArrayMesh:
	if lod_level > 0:
		sides = 16
		rows = 7
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for ri in range(rows):
		var t := float(ri) / float(rows - 1)
		for i in range(sides):
			var a := TAU * float(i) / float(sides)
			var s := sin(a)
			var top := 0.395 + 0.088 * pow(absf(s), 1.6)
			var y := lerpf(0.020, top, t)
			var r := _torso_rad_at(y)
			var rz: float = float(r[1]) if s >= 0.0 else float(r[2])
			var rx := float(r[0])
			var cz := float(r[3])
			st.add_vertex(Vector3(cos(a) * (rx + gap), y, cz + s * (rz + gap)))
	for ri in range(rows - 1):
		for i in range(sides):
			var j := (i + 1) % sides
			var b0 := ri * sides + i
			var b1 := ri * sides + j
			var t0 := (ri + 1) * sides + i
			var t1 := (ri + 1) * sides + j
			st.add_index(b0); st.add_index(t0); st.add_index(t1)
			st.add_index(b0); st.add_index(t1); st.add_index(b1)
	st.generate_normals()
	return st.commit()


## 胸甲上沿收边：沿前/后高、侧低的顶线走一圈。
func _torso_rim_mesh(sides := 24) -> ArrayMesh:
	if lod_level > 0:
		sides = 16
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for row in 2:
		for i in range(sides):
			var a := TAU * float(i) / float(sides)
			var s := sin(a)
			var top := 0.395 + 0.088 * pow(absf(s), 1.6)
			var y := top + (-0.008 if row == 0 else 0.012)
			var r := _torso_rad_at(top)
			var rz: float = float(r[1]) if s >= 0.0 else float(r[2])
			var rx := float(r[0])
			var cz := float(r[3])
			var g := 0.030 if row == 0 else 0.034
			st.add_vertex(Vector3(cos(a) * (rx + g), y, cz + s * (rz + g)))
	for i in range(sides):
		var j := (i + 1) % sides
		var b0 := i
		var b1 := j
		var t0 := sides + i
		var t1 := sides + j
		st.add_index(b0); st.add_index(t0); st.add_index(t1)
		st.add_index(b0); st.add_index(t1); st.add_index(b1)
	st.generate_normals()
	return st.commit()


func _chest_z(y: float, x: float) -> float:
	var r := _torso_rad_at(y)
	var rx := float(r[0])
	var rzf := float(r[1])
	var cz := float(r[3])
	if rx <= 0.0001:
		return cz + rzf + 0.024
	var k := clampf(absf(x) / rx, 0.0, 1.0)
	return cz + rzf * sqrt(maxf(0.0, 1.0 - k * k)) + 0.024


func _chest_rod(y: float, col: Color, nm: String, tier: String) -> void:
	var pts: Array = []
	for x in [-0.11, 0.0, 0.11]:
		pts.append(Vector3(float(x), y, _chest_z(y, float(x)) + 0.004))
	var mi := _tube_path(pts, [0.007, 0.007, 0.007], col, _torso, nm, 8)
	_put("body", mi, "dark", tier)


func _chest_seam(x: float, col: Color, nm: String, tier: String) -> void:
	var pts: Array = []
	for y in [0.100, 0.220, 0.340, 0.420]:
		pts.append(Vector3(x, float(y), _chest_z(float(y), x) + 0.004))
	var mi := _tube_path(pts, [0.006, 0.006, 0.006, 0.006], col, _torso, nm, 7)
	_put("body", mi, "dark", tier)


## 头盔内衬/头巾：沿头骨后侧包一圈，前脸留 110° 开口。
## 这是一个跟随头骨曲率的壳，不是塞进脑袋里的球，后视不会露出一圈头皮。
func _hood_shell_mesh() -> ArrayMesh:
	var sides := 20 if lod_level <= 0 else 12
	var rows := 7
	var a0 := deg_to_rad(165.0)
	var a1 := deg_to_rad(375.0)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for ri in range(rows):
		var t := float(ri) / float(rows - 1)
		var y := lerpf(0.015, 0.305, t)
		var r := _head_rad_at(y)
		var rx := float(r[0])
		var rzf := float(r[1])
		var rzb := float(r[2])
		var cz := float(r[3])
		for i in range(sides):
			var a := lerpf(a0, a1, float(i) / float(sides - 1))
			var s := sin(a)
			var rz := rzf if s >= 0.0 else rzb
			st.add_vertex(Vector3(cos(a) * (rx + 0.010), y, cz + s * (rz + 0.010)))
	for ri in range(rows - 1):
		for i in range(sides - 1):
			var b0 := ri * sides + i
			var b1 := b0 + 1
			var t0 := (ri + 1) * sides + i
			var t1 := t0 + 1
			st.add_index(b0); st.add_index(t0); st.add_index(t1)
			st.add_index(b0); st.add_index(t1); st.add_index(b1)
	st.generate_normals()
	return st.commit()


func _build_head_armor(main: Color, dark: Color) -> void:
	# 头巾/内衬：盖住后脑、鬓角和后颈，戴盔时头发整组隐藏。
	_put("head", _part(_head, _hood_shell_mesh(), main, "ArmorCoif"), "main")
	# 圆顶盔：下沿压在眉上，包住发盖。
	var dome := _rings_mesh([
		[0.275, 0.198, 0.158, 0.178, 0.000],
		[0.300, 0.208, 0.170, 0.190, 0.000],
		[0.330, 0.205, 0.168, 0.188, 0.000],
		[0.360, 0.192, 0.156, 0.174, 0.000],
		[0.388, 0.170, 0.138, 0.154, 0.000],
		[0.410, 0.135, 0.110, 0.122, 0.000],
		[0.428, 0.085, 0.070, 0.078, 0.000],
		[0.440, 0.035, 0.030, 0.034, 0.000],
		[0.444, 0.002, 0.002, 0.002, 0.000],
	], 20)
	_put("head", _part(_head, dome, main, "ArmorHelmDome"), "main")
	var rim := _rings_mesh([
		[0.264, 0.203, 0.163, 0.183, 0.000],
		[0.282, 0.205, 0.165, 0.185, 0.000],
	], 20, false, false)
	_put("head", _part(_head, rim, dark, "ArmorHelmRim"), "dark")
	# 后脑/后颈护片：补住圆顶下沿到后颈之间，不露后脑皮肤。
	# 草编：宽檐 + 帽箍；头发隐藏后，檐下露出额头/脸。
	_put("head", _blob(_head, Vector3(0.0, 0.300, 0.002),
			Vector3(0.338, 0.020, 0.288), main, "ArmorBrim"), "main", "straw")
	_put("head", _part(_head, _rings_mesh([
		[0.306, 0.208, 0.170, 0.188, 0.000],
		[0.324, 0.205, 0.167, 0.185, 0.000],
	], 20, false, false), dark, "ArmorHatBand"), "dark", "straw")
	# 兽皮：颈部毛圈 + 后披；比圆顶再外扩一圈。
	_put("head", _part(_head, _rings_mesh([
		[0.270, 0.216, 0.177, 0.197, 0.000],
		[0.300, 0.212, 0.173, 0.193, 0.000],
	], 16, false, false), dark, "ArmorHideRuff"), "dark", "hide")
	_put("head", _box(_head, Vector3(0.210, 0.130, 0.030),
			Vector3(0.0, 0.160, -0.190), main, "ArmorHideFlap"), "main", "hide")
	# 铁鳞：顶脊 + 护鼻。
	_put("head", _box(_head, Vector3(0.030, 0.062, 0.190),
			Vector3(0.0, 0.425, -0.002), dark, "ArmorCrest"), "dark", "iron")
	# 黑曜石：两段棱脊 + 一条亮边。
	_put("head", _capsule(Vector3(0.0, 0.405, -0.080), Vector3(0.0, 0.445, -0.020),
			0.024, 0.006, dark, _head, "ArmorObsidianCrestA", 7), "dark", "obsidian")
	_put("head", _capsule(Vector3(0.0, 0.405, 0.080), Vector3(0.0, 0.443, 0.030),
			0.022, 0.006, dark, _head, "ArmorObsidianCrestB", 7), "dark", "obsidian")
	_put("head", _part(_head, _rings_mesh([
		[0.286, 0.207, 0.169, 0.189, 0.000],
		[0.300, 0.206, 0.168, 0.188, 0.000],
	], 20, false, false), dark, "ArmorObsidianBand"), "dark", "obsidian")


func _build_body_armor(main: Color, dark: Color) -> void:
	_put("body", _part(_torso, _torso_shell_mesh(), main, "ArmorChest"), "main")
	_put("body", _part(_torso, _torso_rim_mesh(), dark, "ArmorChestRim"), "dark")

	# 草编：两道横织带。
	_chest_rod(0.180, dark, "StrawWeave0", "straw")
	_chest_rod(0.260, dark, "StrawWeave1", "straw")
	# 兽皮：颈口毛领 + 斜挎带。
	_put("body", _part(_torso, _rings_mesh([
		[0.426, 0.150, 0.128, 0.140, 0.002],
		[0.458, 0.138, 0.116, 0.128, 0.002],
	], 16, false, false), dark, "ArmorHideCollar"), "dark", "hide")
	_put("body", _capsule(Vector3(-0.130, 0.410, 0.128), Vector3(0.120, 0.140, 0.150),
			0.016, 0.016, dark, _torso, "ArmorHideStrap", 8), "dark", "hide")
	# 铁鳞：三道竖缝 + 护喉圈 + 前后龙骨。
	for i in range(3):
		_chest_seam(-0.070 + 0.070 * float(i), dark, "IronSeam%d" % i, "iron")
	_put("body", _part(_torso, _rings_mesh([
		[0.448, 0.105, 0.094, 0.100, 0.002],
		[0.476, 0.098, 0.088, 0.094, 0.002],
	], 16, false, false), dark, "ArmorGorget"), "dark", "iron")
	_put("body", _box(_torso, Vector3(0.018, 0.300, 0.016),
			Vector3(0.0, 0.265, _chest_z(0.265, 0.0) + 0.006), dark, "ArmorKeel"), "dark", "iron")
	# 黑曜石：胸口菱形板 + 细护喉 + 亮边。
	_put("body", _box(_torso, Vector3(0.105, 0.145, 0.018),
			Vector3(0.0, 0.285, _chest_z(0.285, 0.0) + 0.008), dark,
			"ArmorObsidianFacet", Vector3(0.0, 0.0, deg_to_rad(45.0))), "dark", "obsidian")
	_put("body", _part(_torso, _rings_mesh([
		[0.450, 0.102, 0.091, 0.097, 0.002],
		[0.472, 0.097, 0.087, 0.093, 0.002],
	], 16, false, false), dark, "ArmorObsidianGorget"), "dark", "obsidian")
	_chest_rod(0.330, dark, "ArmorObsidianEdge", "obsidian")


func _build_shoulders_arms(main: Color, dark: Color) -> void:
	for s in [-1.0, 1.0]:
		var tag := "L" if s < 0.0 else "R"
		var arm: Node3D = _arm_l if s < 0.0 else _arm_r
		var elbow: Node3D = _elbow_l if s < 0.0 else _elbow_r
		# 肩甲：罩住三角肌，底沿埋进大臂甲。
		_put("shoulders", _part(arm, _rings_mesh([
			[0.040, 0.075, 0.075, 0.075, 0.0],
			[0.015, 0.095, 0.092, 0.092, 0.0],
			[-0.020, 0.105, 0.101, 0.101, 0.0],
			[-0.060, 0.108, 0.104, 0.104, 0.0],
			[-0.100, 0.098, 0.095, 0.095, 0.0],
			[-0.130, 0.082, 0.080, 0.080, 0.0],
		], 12), main, "ArmorPauldron" + tag), "main")
		_put("shoulders", _part(arm, _rings_mesh([
			[-0.118, 0.086, 0.084, 0.084, 0.0],
			[-0.140, 0.080, 0.078, 0.078, 0.0],
		], 12, false, false), dark, "ArmorPauldronRim" + tag), "dark")
		# 大臂甲。
		_put("arms", _part(arm, _rings_mesh([
			[-0.005, 0.080, 0.076, 0.076, 0.0],
			[-0.060, 0.075, 0.071, 0.071, 0.0],
			[-0.130, 0.068, 0.065, 0.065, 0.0],
			[-0.200, 0.060, 0.058, 0.058, 0.0],
		], 10), main, "ArmorUpperArm" + tag), "main")
		# 肘垫：压在臂甲下沿，深色收口。
		_put("arms", _part(elbow, _rings_mesh([
			[0.060, 0.064, 0.061, 0.061, 0.0],
			[0.010, 0.063, 0.060, 0.060, 0.0],
			[-0.038, 0.058, 0.056, 0.056, 0.0],
		], 10), dark, "ArmorElbow" + tag), "dark")
		# 前臂甲 + 腕箍；腕箍压住手根，臂甲与手之间不露皮条。
		_put("arms", _part(elbow, _rings_mesh([
			[-0.020, 0.061, 0.058, 0.058, 0.0],
			[-0.100, 0.055, 0.052, 0.052, 0.0],
			[-0.190, 0.046, 0.044, 0.044, 0.0],
			[-0.225, 0.043, 0.041, 0.041, 0.0],
		], 10), main, "ArmorForearm" + tag), "main")
		_put("arms", _part(elbow, _rings_mesh([
			[-0.218, 0.051, 0.048, 0.048, 0.0],
			[-0.248, 0.049, 0.046, 0.046, 0.0],
		], 10), dark, "ArmorCuff" + tag), "dark")
		# 档位细节。
		_put("shoulders", _part(arm, _rings_mesh([
			[-0.060, 0.111, 0.107, 0.107, 0.0],
			[-0.074, 0.109, 0.105, 0.105, 0.0],
		], 12, false, false), dark, "StrawPauldronBand" + tag), "dark", "straw")
		_put("shoulders", _part(arm, _rings_mesh([
			[0.036, 0.079, 0.079, 0.079, 0.0],
			[0.020, 0.091, 0.089, 0.089, 0.0],
		], 12, false, false), dark, "HidePauldronFur" + tag), "dark", "hide")
		# 铁臂脊 / 黑曜石肘刺
		_put("arms", _capsule(Vector3(0.0, -0.020, 0.058),
				Vector3(0.0, -0.200, 0.052), 0.010, 0.006, dark, elbow,
				"ArmorArmRidge" + tag, 6), "dark", "iron")
		_put("arms", _capsule(Vector3(0.0, 0.020, 0.062),
				Vector3(0.0, -0.030, 0.120), 0.020, 0.003, dark, elbow,
				"ArmorElbowSpike" + tag, 7), "dark", "obsidian")


func _build_belt_legs(main: Color, dark: Color) -> void:
	_put("belt", _part(_pelvis, _rings_mesh([
		[0.120, 0.206, 0.166, 0.163, 0.0],
		[0.020, 0.210, 0.169, 0.166, 0.0],
		[-0.090, 0.214, 0.172, 0.169, 0.0],
		[-0.170, 0.218, 0.176, 0.173, 0.0],
	], 16, false, false), dark, "ArmorUnderSkirt"), "dark")
	_put("belt", _part(_pelvis, _rings_mesh([
		[0.060, 0.214, 0.172, 0.168, 0.0],
		[0.005, 0.216, 0.174, 0.170, 0.0],
		[-0.020, 0.212, 0.170, 0.166, 0.0],
	], 16), dark, "ArmorBelt"), "dark")
	_put("belt", _part(_pelvis, _rings_mesh([
		[0.010, 0.206, 0.164, 0.162, 0.0],
		[-0.060, 0.222, 0.174, 0.172, 0.0],
		[-0.135, 0.232, 0.182, 0.180, 0.0],
	], 14, false, false), main, "ArmorTasset"), "main")
	_put("belt", _blob(_pelvis, Vector3(0.0, -0.140, 0.0),
			Vector3(0.165, 0.115, 0.150), dark, "ArmorCrotch"), "dark")
	for hs in [-1.0, 1.0]:
		_put("belt", _blob(_pelvis, Vector3(0.095 * hs, -0.020, 0.0),
				Vector3(0.105, 0.090, 0.100), dark, "ArmorHipJoint" + ("L" if hs < 0.0 else "R")), "dark")

	for s in [-1.0, 1.0]:
		var tag := "L" if s < 0.0 else "R"
		var leg: Node3D = _leg_l if s < 0.0 else _leg_r
		var knee: Node3D = _knee_l if s < 0.0 else _knee_r
		# 大腿甲 + 髋垫圈。
		_put("legs", _part(leg, _rings_mesh([
			[-0.015, 0.108, 0.105, 0.105, 0.0],
			[-0.080, 0.100, 0.098, 0.098, 0.0],
			[-0.160, 0.090, 0.088, 0.088, 0.0],
			[-0.235, 0.082, 0.080, 0.080, 0.0],
			[-0.262, 0.078, 0.076, 0.076, 0.0],
		], 10), main, "ArmorThigh" + tag), "main")
		_put("legs", _part(leg, _rings_mesh([
			[0.015, 0.112, 0.108, 0.108, 0.0],
			[-0.020, 0.111, 0.107, 0.107, 0.0],
		], 10, false, false), dark, "ArmorHip" + tag), "dark")
		# 小腿甲 + 膝片 + 踝箍。
		_put("legs", _part(knee, _rings_mesh([
			[0.020, 0.078, 0.075, 0.075, 0.0],
			[-0.060, 0.070, 0.067, 0.067, 0.0],
			[-0.140, 0.060, 0.058, 0.058, 0.0],
			[-0.225, 0.052, 0.050, 0.050, 0.0],
			[-0.248, 0.048, 0.046, 0.046, 0.0],
		], 10), main, "ArmorShin" + tag), "main")
		_put("legs", _blob(knee, Vector3(0.0, -0.005, 0.082),
				Vector3(0.058, 0.032, 0.025), dark, "ArmorKnee" + tag), "dark")
		_put("legs", _part(knee, _rings_mesh([
			[-0.238, 0.058, 0.055, 0.055, 0.0],
			[-0.268, 0.055, 0.052, 0.052, 0.0],
		], 10, false, false), dark, "ArmorAnkle" + tag), "dark")
		# 靴/脚甲：盖住裸足；鞋底压到地面附近。
		_put("legs", _blob(knee, Vector3(0.0, -0.292, 0.035),
				Vector3(0.072, 0.058, 0.125), main, "ArmorBoot" + tag), "main")
		_put("legs", _blob(knee, Vector3(0.0, -0.338, 0.035),
				Vector3(0.074, 0.010, 0.132), dark, "ArmorSole" + tag), "dark")
		_put("legs", _blob(knee, Vector3(0.0, -0.315, 0.150),
				Vector3(0.050, 0.035, 0.035), dark, "ArmorToe" + tag), "dark")
		_put("legs", _blob(knee, Vector3(0.0, -0.320, -0.055),
				Vector3(0.052, 0.040, 0.045), dark, "ArmorHeel" + tag), "dark")
		# 档位细节：草编绑带 / 兽皮毛边 / 铁膝脊 / 黑曜石膝刺。
		_put("legs", _part(leg, _rings_mesh([
			[-0.120, 0.101, 0.099, 0.099, 0.0],
			[-0.136, 0.099, 0.097, 0.097, 0.0],
		], 10, false, false), dark, "StrawThighBand" + tag), "dark", "straw")
		_put("legs", _blob(knee, Vector3(0.0, -0.042, 0.078),
				Vector3(0.082, 0.018, 0.028), dark, "HideKneeFur" + tag), "dark", "hide")
		_put("legs", _capsule(Vector3(0.0, 0.000, 0.074),
				Vector3(0.0, -0.120, 0.060), 0.009, 0.006, dark, knee,
				"IronShinRidge" + tag, 6), "dark", "iron")
		_put("legs", _capsule(Vector3(0.0, -0.005, 0.105),
				Vector3(0.0, -0.045, 0.150), 0.018, 0.003, dark, knee,
				"ObsidianKneeSpike" + tag, 7), "dark", "obsidian")


func build_armor() -> void:
	if _armor_built:
		return
	_armor_built = true
	var t: Dictionary = ARMOR_TIERS["iron"]
	var main: Color = t["main"]
	var dark: Color = t["dark"]
	_build_head_armor(main, dark)
	_build_body_armor(main, dark)
	_build_shoulders_arms(main, dark)
	_build_belt_legs(main, dark)
	if _outline != null and _outline.has_method("rebuild"):
		_outline.call("rebuild")
	_sync_hair()


func _put(slot: String, mi: MeshInstance3D, role: String, tier_only := "") -> void:
	mi.set_meta("armor_role", role)
	mi.set_meta("tier_only", tier_only)
	if not _parts.has(slot):
		_parts[slot] = []
	(_parts[slot] as Array).append(mi)


func _show_piece(m: MeshInstance3D, vis: bool, tier: String) -> void:
	var only := String(m.get_meta("tier_only", ""))
	m.visible = vis and (only == "" or only == tier)


func clear_armor() -> void:
	for slot in ARMOR_SLOT_ORDER:
		_clear_armor_glb(slot)
	for slot in _parts:
		for mi in _parts[slot]:
			if is_instance_valid(mi):
				mi.get_parent().remove_child(mi)
				mi.queue_free()
	_parts.clear()
	_armor_built = false
	_head_armored = false
	_belt_armored = false
	_legs_armored = false
	_feet_armored = false
	if _outline != null and _outline.has_method("rebuild"):
		_outline.call("rebuild")
	_sync_hair()
	_sync_cloth()


func apply_loadout(loadout: Dictionary) -> void:
	build_armor()
	for slot in ARMOR_SLOT_ORDER:
		_apply_slot(slot, String(loadout.get(slot, "")))
	_head_armored = String(loadout.get("head", "")) != ""
	_belt_armored = String(loadout.get("belt", "")) != ""
	_legs_armored = String(loadout.get("legs", "")) != ""
	_feet_armored = String(loadout.get("feet", "")) != ""
	_sync_hair()
	_sync_cloth()
	_refresh_outline()


func set_slot_armor(slot: String, id: String) -> void:
	build_armor()
	_apply_slot(slot, id)
	if slot == "head":
		_head_armored = id != ""
		_sync_hair()
	elif slot == "belt":
		_belt_armored = id != ""
		_sync_cloth()
	elif slot == "legs":
		_legs_armored = id != ""
		_sync_cloth()
	elif slot == "feet":
		_feet_armored = id != ""
		_sync_cloth()
	_refresh_outline()


## 单个部位换甲：有 GLB 就只显示 GLB、把该位程序化甲片整组藏掉；
## GLB 缺失（未导入 / 资源被清）就原样回到程序化甲片，绝不出现「空位」。
func _apply_slot(slot: String, id: String) -> void:
	var tier := _tier_of(id)
	_slot_tier[slot] = tier
	var use_glb := id != "" and _mount_armor_glb(slot, tier)
	if not use_glb:
		_clear_armor_glb(slot)
	if not _parts.has(slot):
		return
	for mi in _parts[slot]:
		var m := mi as MeshInstance3D
		if m == null or not is_instance_valid(m):
			continue
		if use_glb:
			m.visible = false
		else:
			_show_piece(m, id != "", tier)
			if id != "":
				_tint(m, tier)


## 记录静止姿势下各挂载节点的模型空间变换（在 _idle_pose 之后、动画之前抓）。
func _capture_rest_xform() -> void:
	if _head == null:
		return
	var inv := transform.affine_inverse()
	for pair in [["Head", _head], ["Torso", _torso], ["Pelvis", _pelvis],
			["ArmL", _arm_l], ["ArmR", _arm_r], ["ElbowL", _elbow_l], ["ElbowR", _elbow_r],
			["LegL", _leg_l], ["LegR", _leg_r], ["KneeL", _knee_l], ["KneeR", _knee_r],
			["FootL", _foot_l], ["FootR", _foot_r]]:
		var n := pair[1] as Node3D
		if n != null:
			_rest_xform[String(pair[0])] = inv * n.global_transform


## 每件 GLB 的挂载拆分：[[节点名, 侧(-1 左 / 1 右 / 0 整件), y 下界, y 上界], ...]
## 肩/臂/腿/脚是一整张跨左右两侧的网格，必须按 x 分给左右节点，否则左右两份会叠在一起；
## 腿还要按膝线切成「大腿段」和「小腿段」，否则膝盖一弯就穿模。
## 鞋按 x 直接分给脚踝节点 FootL/FootR（腿甲本轮起不再带靴，不再需要靴口切段）。
func _mount_spec(slot: String) -> Array:
	match slot:
		"head":
			return [["Head", 0, -INF, INF]]
		"body":
			return [["Torso", 0, -INF, INF]]
		"belt":
			return [["Pelvis", 0, -INF, INF]]
		"shoulders":
			return [["ArmL", -1, -INF, INF], ["ArmR", 1, -INF, INF]]
		"arms":
			return [["ElbowL", -1, -INF, INF], ["ElbowR", 1, -INF, INF]]
		"legs":
			var kx: Transform3D = _rest_xform.get("KneeL", Transform3D.IDENTITY)
			var ky := kx.origin.y
			return [
				["LegL", -1, ky, INF], ["LegR", 1, ky, INF],
				["KneeL", -1, -INF, ky], ["KneeR", 1, -INF, ky],
			]
		"feet":
			return [["FootL", -1, -INF, INF], ["FootR", 1, -INF, INF]]
	return []


## 装上某一档的 GLB。返回 false = 该档没有可用资源，调用方回退程序化甲片。
func _mount_armor_glb(slot: String, tier: String) -> bool:
	_clear_armor_glb(slot)
	if _head == null:
		return false
	if _rest_xform.is_empty():
		_capture_rest_xform()
	var attach: Vector3 = ARMOR_ATTACH.get(slot, Vector3.ZERO)
	var path := "%s/craft_armor_%s_%s.glb" % [ARMOR_DIR, slot, tier]
	if not ResourceLoader.exists(path):
		return false
	var packed := load(path) as PackedScene
	if packed == null:
		return false
	var inst := packed.instantiate()
	var src := _first_mesh(inst)
	if src == null or src.mesh == null:
		inst.queue_free()
		return false
	var mesh := src.mesh
	var mat := _armor_glb_material(tier)
	var made: Array = []
	for spec in _mount_spec(slot):
		var nm := String(spec[0])
		if not _rest_xform.has(nm):
			continue
		var parent := _node_by_name(nm)
		if parent == null:
			continue
		var mi := MeshInstance3D.new()
		mi.name = "Armor_%s_%s_%s" % [slot, tier, nm]
		mi.mesh = _clip_mesh(mesh, int(spec[1]), float(spec[2]) - attach.y, float(spec[3]) - attach.y)
		mi.material_override = mat
		mi.set_meta(&"armor_glb", slot)
		if slot == "legs" or slot == "feet":
			# 腿甲/鞋不参与全局反壳：薄壳小半径在斜接外推下会炸成大片黑面盖住本体
			# （实测靴区纯黑 44%）。鞋另挂导数路径的独立壳（_shoe_outline）；
			# 绑腿保持与其他甲片一致的「无描边」。
			mi.set_meta(&"no_outline", true)
		var anchor := Node3D.new()
		anchor.name = "ArmorMount_%s_%s" % [slot, nm]
		# 节点静止变换的逆 × 挂点平移：静止时甲片正好落在契约挂点上，之后跟着节点动。
		var rest: Transform3D = _rest_xform[nm]
		anchor.transform = rest.affine_inverse() * Transform3D(Basis.IDENTITY, attach)
		parent.add_child(anchor)
		anchor.add_child(mi)
		if slot == "feet":
			# 平顶壳：逐三角形复制顶点、沿面法线烘偏移（斜接路径在薄壁小件上会炸）
			mi.set_meta(&"outline_flat", true)
			_shoe_outline(mi)
		made.append(anchor)
	inst.queue_free()
	if made.is_empty():
		return false
	_armor_glb[slot] = made
	return true


func _clear_armor_glb(slot: String) -> void:
	if not _armor_glb.has(slot):
		return
	for n in _armor_glb[slot]:
		var nd := n as Node
		if nd != null and is_instance_valid(nd):
			var p := nd.get_parent()
			if p != null:
				p.remove_child(nd)
			nd.queue_free()
	_armor_glb.erase(slot)


func _node_by_name(nm: String) -> Node3D:
	match nm:
		"Head":
			return _head
		"Torso":
			return _torso
		"Pelvis":
			return _pelvis
		"ArmL":
			return _arm_l
		"ArmR":
			return _arm_r
		"ElbowL":
			return _elbow_l
		"ElbowR":
			return _elbow_r
		"LegL":
			return _leg_l
		"LegR":
			return _leg_r
		"KneeL":
			return _knee_l
		"KneeR":
			return _knee_r
		"FootL":
			return _foot_l
		"FootR":
			return _foot_r
	return null


func _first_mesh(n: Node) -> MeshInstance3D:
	if n == null:
		return null
	if n is MeshInstance3D:
		return n as MeshInstance3D
	for c in n.get_children():
		var m := _first_mesh(c)
		if m != null:
			return m
	return null


## 按侧（x 符号）与 y 区间裁一张网格：只过滤三角形索引，顶点/法线/顶点色原样保留。
func _clip_mesh(src: Mesh, side: int, y0: float, y1: float) -> Mesh:
	if src == null:
		return null
	if side == 0 and y0 <= -1.0e9 and y1 >= 1.0e9:
		return src
	var out := ArrayMesh.new()
	for si in range(src.get_surface_count()):
		var arr: Array = src.surface_get_arrays(si)
		if typeof(arr[Mesh.ARRAY_VERTEX]) != TYPE_PACKED_VECTOR3_ARRAY:
			return src
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		if typeof(arr[Mesh.ARRAY_INDEX]) != TYPE_PACKED_INT32_ARRAY:
			return src
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		if verts.is_empty() or idx.is_empty():
			return src
		var keep := PackedInt32Array()
		for t in range(0, idx.size() - 2, 3):
			var a := verts[idx[t]]
			var b := verts[idx[t + 1]]
			var c := verts[idx[t + 2]]
			var cx := (a.x + b.x + c.x) / 3.0
			var cy := (a.y + b.y + c.y) / 3.0
			if side < 0 and cx >= 0.0:
				continue
			if side > 0 and cx <= 0.0:
				continue
			if cy < y0 or cy > y1:
				continue
			keep.append(idx[t])
			keep.append(idx[t + 1])
			keep.append(idx[t + 2])
		if keep.is_empty():
			continue
		arr[Mesh.ARRAY_INDEX] = keep
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	if out.get_surface_count() == 0:
		return src
	return out


## GLB 甲片材质：逐面顶点色（四档配色都烘在 COLOR_0 里），双面渲染与工具 GLB 同口径。
func _armor_glb_material(tier: String) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = false
	m.roughness = 0.9
	var c: Dictionary = ARMOR_TIERS.get(tier, ARMOR_TIERS["iron"])
	m.metallic = float(c.get("metal", 0.0))
	m.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


func _refresh_outline() -> void:
	if _outline != null and _outline.has_method("rebuild"):
		_outline.call("rebuild")


## 鞋的独立描边壳（2026-12-15，原 _boot_outline）：给鞋件单挂一份 char_outline，
## 网格带 outline_flat 标记 → 走「逐三角形平顶」路径（每面复制自己的 3 个顶点、
## 沿面法线烘固定偏移），不用斜接外推。鞋壁只有 9 mm、曲率密，斜接
## 的最小二乘会解出超大偏移，壳反而糊成一整块盖住鞋面（实测纯黑 44%）。
func _shoe_outline(shoe: MeshInstance3D) -> void:
	if shoe.mesh == null:
		return
	var ol := OUTLINE.new()
	ol.name = "ShoeOutline"
	ol.set("enabled", _outline_on())
	# 线宽比全身（3.4 px）细一档：鞋只有十几厘米，全身线宽在近景会糊住细节
	ol.set("width_px", 1.8)
	shoe.add_child(ol)


# =========================================================================
# 生动细节（2026-12-06）：眨眼 / 眼神 / 眉毛 / 次级运动 / 滞空拉伸 / 待机小动作
# 全部只动模型内部节点：根节点的 position/scale/rotation 每帧被 player.gd 覆写，
# 动根会被立刻抹掉。LIVELY = false 时 _tick_lively 直接返回，观感与改前一致。
# =========================================================================

## 次级运动参数表（按节点名前缀匹配）。
## pitch / roll = 每 1 m/s 滞后速度对应的弧度；stiff / damp = 弹簧刚度与阻尼。
const SWAY_SPEC := {
	"Cowlick": {"pitch": 0.060, "roll": 0.055, "stiff": 13.0, "damp": 4.6},
	"HairNape": {"pitch": 0.045, "roll": 0.040, "stiff": 15.0, "damp": 5.2},
	"Sideburn": {"pitch": 0.028, "roll": 0.030, "stiff": 18.0, "damp": 6.0},
	"Fringe": {"pitch": 0.018, "roll": 0.020, "stiff": 22.0, "damp": 7.0},
	"Ear": {"pitch": 0.016, "roll": 0.026, "stiff": 24.0, "damp": 7.5},
	"Tatter": {"pitch": 0.050, "roll": 0.045, "stiff": 11.0, "damp": 4.2},
	"RopeTail": {"pitch": 0.055, "roll": 0.050, "stiff": 11.0, "damp": 4.2},
}


## 登记需要次级运动的部件。发盖/后脑发团是刚性整体，不参与。
func _register_sway() -> void:
	_sway.clear()
	var pool: Array = []
	pool.append_array(_hair_parts)
	pool.append_array(_ear_parts)
	pool.append_array(_tatters)
	pool.append_array(_rope_parts)
	for mi in pool:
		if not (mi is MeshInstance3D):
			continue
		var nm := String((mi as Node).name)
		var spec := {}
		for key in SWAY_SPEC.keys():
			if nm.begins_with(String(key)):
				spec = SWAY_SPEC[key]
				break
		if spec.is_empty():
			continue
		var bb: Basis = (mi as MeshInstance3D).transform.basis
		# 胶囊/发束的局部 +Y 指向梢部：朝上的（呆毛/耳朵）与朝下的（鬓角/布角）
		# 在同一个父空间旋转下梢部摆向相反，所以要记符号。
		var up := 1.0 if bb.y.y >= 0.0 else -1.0
		_sway.append({
			"node": mi, "base": bb, "up": up, "name": nm,
			"pitch": float(spec["pitch"]), "roll": float(spec["roll"]),
			"stiff": float(spec["stiff"]), "damp": float(spec["damp"]),
			"phase": float(_sway.size()) * 1.7,
			"cur": Vector2.ZERO, "vel": Vector2.ZERO,
		})


## 探针用：父节点不是 CharacterBody3D 时手动注入速度与着地状态。
func debug_motion(vel: Vector3, on_floor := true) -> void:
	_dbg_on = true
	_dbg_vel = vel
	_dbg_floor = on_floor


func _motion_state() -> Array:
	if _dbg_on:
		return [_dbg_vel, _dbg_floor]
	var cb := get_parent() as CharacterBody3D
	if cb == null:
		return [Vector3.ZERO, true]
	return [cb.velocity, cb.is_on_floor()]


func _tick_lively(dt: float) -> void:
	if not LIVELY:
		return
	_tick_blink(dt)
	_tick_saccade(dt)
	_tick_brows(dt)
	_tick_sway(dt)
	_tick_stretch(dt)
	_tick_idle_look(dt)


## 眨眼：随机 2.4~5.6 s 一次，0.13 s 闭合；18% 概率连眨两下。
func _tick_blink(dt: float) -> void:
	if _blink_k > 0.0:
		_blink_k += dt / 0.13
		if _blink_k >= 1.0:
			_blink_k = 0.0
			_blink_count += 1
			_blink_cd = 0.20 if randf() < 0.18 else randf_range(2.4, 5.6)
	else:
		_blink_cd -= dt
		if _blink_cd <= 0.0:
			_blink_k = 0.0001
	var amt := 0.0
	if _blink_k > 0.0:
		amt = sin(clampf(_blink_k, 0.0, 1.0) * PI)
	var sy := lerpf(1.0, 0.10, amt)
	for mi in _eye_white:
		(mi as MeshInstance3D).scale = Vector3(1.0, sy, 1.0)
	for mi in _eye_pupil:
		(mi as MeshInstance3D).scale = Vector3(1.0, sy, 1.0)
	for mi in _eye_glint:
		(mi as MeshInstance3D).scale = Vector3(1.0, sy, 1.0)


## 眼神：瞳孔小幅随机扫视（±4.5 mm / ±3 mm），14/s 平滑。
func _tick_saccade(dt: float) -> void:
	_saccade_cd -= dt
	if _saccade_cd <= 0.0:
		_saccade_cd = randf_range(1.2, 3.8)
		_saccade_target = Vector2(randf_range(-0.0045, 0.0045), randf_range(-0.0030, 0.0030))
	_saccade = _saccade.lerp(_saccade_target, 1.0 - exp(-14.0 * dt))
	for i in range(_eye_pupil.size()):
		var mi := _eye_pupil[i] as MeshInstance3D
		mi.position = (_pupil_base[i] as Vector3) + Vector3(_saccade.x, _saccade.y, 0.0)


## 眉毛：挥击/奔跑压眉，腾空挑眉；12/s 平滑。
func _tick_brows(dt: float) -> void:
	var want := 0.0
	if _swing_t > 0.0:
		want = 1.0
	elif not bool(_motion_state()[1]):
		want = -0.9
	elif _speed > RUN_ENTER_SPEED:
		want = 0.55
	_brow_k = lerpf(_brow_k, want, 1.0 - exp(-12.0 * dt))
	for i in range(_brow_parts.size()):
		var mi := _brow_parts[i] as MeshInstance3D
		var b: Dictionary = _brow_base[i]
		var s := float(b["s"])
		mi.position = (b["pos"] as Vector3) + Vector3(0.0, -0.005 * _brow_k, 0.0)
		mi.rotation = (b["rot"] as Vector3) + Vector3(0.0, 0.0, 0.16 * s * _brow_k)


## 次级运动：发束/耳朵/布角/绳头按滞后速度做阻尼弹簧摆动，站立时保留一丝呼吸摆动。
func _tick_sway(dt: float) -> void:
	var ms := _motion_state()
	var v: Vector3 = ms[0]
	var yaw_rate := 0.0
	var fwd := global_transform.basis.z.normalized()
	if _has_prev and dt > 0.0001:
		yaw_rate = _prev_fwd.cross(fwd).y / dt
	_prev_fwd = fwd
	_has_prev = true
	var inv := global_transform.basis.orthonormalized().inverse()
	_lag_lin = _lag_lin.lerp(inv * v, 1.0 - exp(-10.0 * dt))
	_lag_yaw = lerpf(_lag_yaw, yaw_rate, 1.0 - exp(-10.0 * dt))
	# 软饱和：走路 5.2 与冲刺 8.6 的摆幅不按速度比例线性拉大
	var veff := _lag_lin
	var sp := veff.length()
	if sp > 0.001:
		veff *= 1.0 / (1.0 + sp * 0.14)
	var h := minf(dt, 1.0 / 30.0)
	for it in _sway:
		var cur: Vector2 = it["cur"]
		var vel: Vector2 = it["vel"]
		var up := float(it["up"])
		var kp := float(it["pitch"])
		var kr := float(it["roll"])
		var tgt := Vector2(-up * kp * (veff.z + 0.6 * veff.y), up * kr * veff.x)
		tgt += Vector2(sin(_t * 1.7 + float(it["phase"])) * 0.012,
				cos(_t * 1.3 + float(it["phase"])) * 0.010)
		var acc := (tgt - cur) * float(it["stiff"]) - vel * float(it["damp"])
		vel += acc * h
		cur += vel * h
		it["cur"] = cur
		it["vel"] = vel
		var mi := it["node"] as MeshInstance3D
		var base: Basis = it["base"]
		mi.transform.basis = Basis.from_euler(Vector3(cur.x, 0.0, cur.y)) * base


## 滞空拉伸：只做上升/下落的拉长，落地压缩已由 player.gd 在模型根上做过，不重复叠加。
func _tick_stretch(dt: float) -> void:
	var ms := _motion_state()
	var v: Vector3 = ms[0]
	var on_floor: bool = ms[1]
	var want := 0.0
	if not on_floor:
		want = clampf(absf(v.y) / 9.0, 0.0, 1.0) * 0.045
	_stretch = lerpf(_stretch, want, 1.0 - exp(-14.0 * dt))
	var sy := 1.0 + _stretch
	var sxz := 1.0 - _stretch * 0.5
	_pelvis.scale = Vector3(sxz, sy, sxz)
	# 缩放绕髋部原点：把骨盆补回「脚底仍在 y=0」
	_pelvis.position.y += HIP_Y * (sy - 1.0)


## 待机小动作：头部偶尔小幅左右转、站立时重心轻微左右移。
func _tick_idle_look(dt: float) -> void:
	_idle_yaw_cd -= dt
	if _idle_yaw_cd <= 0.0:
		_idle_yaw_cd = randf_range(2.6, 6.0)
		_idle_yaw_target = randf_range(-0.12, 0.12) if _speed < 0.3 else 0.0
	_idle_yaw = lerpf(_idle_yaw, _idle_yaw_target, 1.0 - exp(-5.0 * dt))
	_head.rotation.y = _idle_yaw
	var still := 1.0 - clampf(_speed / 3.0, 0.0, 1.0)
	_pelvis.position.x = sin(_t * 0.55) * 0.005 * still


func _tier_of(id: String) -> String:
	var p := id.split("_")
	var t := String(p[0]) if p.size() > 0 else ""
	if not ARMOR_TIERS.has(t):
		return "iron"
	return t


func _tint(mi: MeshInstance3D, tier: String) -> void:
	var c: Dictionary = ARMOR_TIERS.get(tier, ARMOR_TIERS["iron"])
	var role := String(mi.get_meta("armor_role", "main"))
	var col: Color = c["main"] if role == "main" else c["dark"]
	var sm := mi.material_override as ShaderMaterial
	if sm != null:
		sm.set_shader_parameter("tint_color", col)




