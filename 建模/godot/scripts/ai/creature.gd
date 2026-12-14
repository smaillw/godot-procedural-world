# -*- coding: utf-8 -*-
## 野生生物 —— deer（鹿）/ boar（野猪）/ wolf（影狼）。
##
## 为什么一个脚本装三种动物：
##   三者的「游荡 / 警觉 / 追 / 逃 / 死」是同一台状态机，差别只在参数（速度、感知半径、
##   伤害、体型）和外形。拆成三个文件就要复制五遍状态机，「逃跑持续几秒」这种规则
##   一改就得改三处，而且很容易改漏一种。参数集中在 SPEC 里，外形各有 _build_xxx()。
##
## 挂法（与 campfire / harvestable 同套路）：world_gen 先 new 出来、调 setup(kind)、
## 再 add_child。所以 setup() **不能碰节点树** —— 那时还没进树，建出来的
## CollisionShape3D 也不会被物理服务器接住。真正建几何/碰撞一律放 _ready()。
##
## 外形优先用 assets/quad/qt_char_<kind>.glb（2026-11-05 起）；载入后按
## 「位置焊接 + 三角形连通」把网格拆成 4 条腿 + 其余部件，腿挂到髋部枢轴，
## 于是换成了美术做的方块模型、步态动画一点没丢。GLB 缺失/拆分不为 4 条腿时
## 自动退回内置 PrimitiveMesh 拼装（_build_deer/_build_boar/_build_wolf）。
##
## 碰撞层：生物在 layer 4（数值 4），只和 layer 1（地形/建筑）撞。
## 刻意**不和玩家胶囊撞** —— 生物是「会动的灌木」，两个 CharacterBody3D 互相顶，
## 野猪一冲刺就能把玩家挤进地形或者顶上天。
extends CharacterBody3D

## 状态机。DEAD 是终态：播完 0.6s 倒下动画就 queue_free。
enum State { WANDER, ALERT, ATTACK, FLEE, DEAD }

## 生物所在碰撞层（第 3 位，数值 4）。避开已有的 1（地形/建筑）与玩家/交互用的层。
const LAYER := 4

const GRAVITY := 22.0
## 贴地判定的容差：y 低于「地面 + 这个值」就贴回地面。
## 给一点余量是因为 move_and_slide 在坡上每帧会掉几毫米，
## 严格等于地面会造成 `y = 地面` 与碰撞解算互推的抖动。
const GROUND_EPS := 0.1

## 感知节流：每 0.25s 算一次距离（26 只生物每帧都算玩家距离是白烧 CPU）
const SENSE_STEP := 0.25
## 游荡：出生点 12m 半径内随机挑点，走过去后再歇 2~5s
const WANDER_R := 12.0
const WANDER_MIN := 2.0
const WANDER_MAX := 5.0
## 逃跑跑完之后的「喘气」：站着不动一下再起步。
## 没有它的话，FLEE 结束那一帧就直接以 walk 速度走，像瞬间换了档位。
const CALM_TIME := 1.6
## 「抬头看一眼」之后的冷却：期间玩家还在圈内也不重新警戒。
## 不设冷却会出现「ALERT→WANDER→立刻 ALERT」的抖动串，像在原地点头。
const ALERT_COOLDOWN := 3.0
## 跑完回头看一眼的时长：喘气开始的前 0.6s 转身面向威胁
const LOOK_BACK_TIME := 0.6
## 合群：12m 内最近同类把目标点往它那边拉多少（0.35 = 挪三成，不硬跟随）
const HERD_R := 26.0
const HERD_PULL := 0.35
## 超过这个距离就算「落单」，直接朝同伴走过去（不再只是把目标点拉一点）
const HERD_FAR := 8.0
## 想凑近时站到同伴「旁边」的距离：不是走到它身上，而是并肩
const HERD_JOIN := 2.6
## 离群：同种贴到 1.2m 内就互相让开，免得两头鹿挤成一头四腿怪
const HERD_SEP := 1.2
## 逃跑探路：向前打 2.6m 射线，被挡就换角度
const FLEE_PROBE := 2.6
## 转身平滑系数（指数插值，单位只是速度感）
const TURN_K := 8.0
## 叫声音效冷却：3s，防止一头狼贴脸时每帧都在叫
const CRY_CD := 3.0
## 倒地动画时长
const FALL_TIME := 0.6
## 尸体停留时长（从死亡算起）。原来跟倒地时长同为 0.6s，倒地还没看清就消失了，
## 现在倒地结束后再躺 1.6s 才回收，玩家能看清侧躺姿态。
const DEAD_LINGER := 2.2
## 尸体水平摩擦（指数衰减速率）。6.0 意味着 0.3s 后只剩 16% —— 2.2 m/s 的击退
## 大约滑出 0.35m 就停。够读出「带着惯性摔出去」，又不会滑到下一个地块去。
const DEAD_FRICTION := 6.0

# ---- 脚步与尘土 ----
## 步态系数低于这个值不播脚步声：站着/慢挪时相位也在走，不拦会变成持续的沙沙声
const STEP_GAIT_MIN := 0.35
## 两步之间的最小间隔。全速狼的相位 9 rad/s，跨一个 π 只要 0.35s，本来就不密；
## 这条是防起步/急停时相位在一帧里跳过多格导致连发（听起来像放鞭炮）
const STEP_MIN_GAP := 0.20
## 尘土粒子：一次 8 片、0.42s。再少看不出「一团」，再多就是脚下冒烟
const DUST_AMOUNT := 8
const DUST_LIFE := 0.42
## 只有真跑起来才扬尘。走两步就冒土会像脚底一直在淌沙子
const DUST_GAIT_MIN := 0.6

# ---- 击退 / 玩家轻推 ----
## 击退速度的指数衰减率。9.0 → 0.25s 硬直结束时只剩 10%，读起来是
## 「被撞了一下然后站稳」，匀速滑完整个硬直像脚底装了轮子。
const KNOCK_DAMP := 9.0
## 与玩家的水平距离小于 capsule_r + 这个值时开始把自己推开。
## 0.55 留出的空隙比玩家胶囊(0.4) + 生物胶囊还宽一点：视觉上刚「擦到」就该让开，
## 而不是等两个模型真的插在一起。
const PUSH_PAD := 0.55
## 轻推的速度系数与单帧位移上限（米）。上限必须有：玩家瞬移/卡进模型时，
## 一帧按距离差推开会让动物「跳」到半米外，看起来像闪现。
const PUSH_GAIN := 4.0
const PUSH_MAX_STEP := 0.05

# ---- 步态动画参数（纯程序动画，与 player.gd 的 _update_posture() 同一套思路）----
## 相位速度 = IDLE_RATE + gait * RUN_RATE。站着也留一点极慢的节奏，
## 跑起来才真的快：全速时 9.0 rad/s ≈ 1.4 个步态循环/秒，配 4.4m/s 的狼脚不打滑。
const ANIM_IDLE_RATE := 2.0
const ANIM_RUN_RATE := 7.0
## 摆幅 = IDLE_AMP + gait * RUN_AMP（弧度）。
## 待机基础摆幅刻意只给 0.022（1.3°）而不是 0.05：基础相位 2.0 rad/s 走 60 帧，
## 0.05 的摆幅每帧腿角要变 0.0016 rad —— 那是肉眼能看出「腿在发抖」的量级。
## 0.022 时每帧 0.0007 rad，读起来就是静止，只留一丝活气。
const ANIM_IDLE_AMP := 0.022
## RUN_AMP 保持 0.48 的**波形**幅度，但前腿再乘 0.78（见 _leg_amp）：
## 上一轮腿角走 exp(-10t) 的插值，9 rad/s 下等效衰减到 74%，视觉上就是 ±0.36；
## 阶段 3 改成直接写波形，不衰减的话同侧前后腿会在肚子下面绞成 X。
const ANIM_RUN_AMP := 0.44
## 前腿的摆幅系数：后腿是驱动，幅度给满；前腿是支撑，幅度收一点。
## 同侧前后腿在肚子下面会互相靠近，两边都给满幅就会交叉。
const AMP_FRONT := 0.78
## 躯干起伏（跑动）与待机呼吸的幅度，单位米。低多边形下这两个数一大就像抽搐。
const BOB_AMP := 0.014
const BREATHE_AMP := 0.0055
## 死亡时腿往外摊开的角度：瘫软的尸体，而不是还在原地踏步的尸体
const DEAD_SPREAD := 0.26
## 一次攻击动作里头部下压的幅度（弧度）。配合 SPEC 的 tilt 做「歪头撕咬」，
## 两者的曲线都是 sin(p*π)，一扑一收、放完回零。
const ATK_HEAD_DIP := 0.16
# 攻击前向锥角：cos(50°)。只有大致面向目标才算咬到 —— 背对/侧身也命中
# 会读成「隔空咬」，这是玩家最直接能感觉到的假。
const ATK_FRONT_COS := 0.6428
# 前扑的真实位移速度（m/s）。SPEC 里的 lunge 是「距离预算」，不是视觉偏移。
const LUNGE_SPEED := 6.5
# 鹿的惊逃半径：玩家进入这个距离就直接跑（8m 内先抬一次头）。
const DEER_STARTLE := 3.5
# 守环野猪（草原切片）：只有这一只带领地行为，普通野猪仍「被打才还手」。
# 警戒 11 m / 攻击 6.5 m 覆盖石环环心；拉出 24 m 或超过 give_up 就回窝。
const GUARD_ALERT_R := 11.0
const GUARD_ATTACK_R := 6.5
const GUARD_LEASH := 24.0
# 生物之间的软推挤：物理层不互撞（两个 CharacterBody 互相挡会卡死/抖动），
# 只靠这个把重叠的身体缓慢让开。每帧位移上限 6cm，60fps 下最坏 3.6 m/s。
const PUSH_OTHER_PAD := 0.22
const PUSH_OTHER_MAX := 0.06
## 啃草时头部下压的角度（弧度）。头贴到草面附近，但不要压进身体。
const GRAZE_DIP := 0.45

## 每种动物的参数表。缺省的键由 _spec_get() 兜底，所以鹿不用写伤害、
## 狼不用写逃跑时长 —— 没写的那几个状态本身就轮不到它。
const SPEC := {
	"deer": {
		"hp": 20.0, "walk": 1.3, "run": 4.2, "meat": 2, "hide": 1,
		"capsule_r": 0.34, "capsule_h": 1.15,
		"sense": 9.0, "flee_time": 4.0,
		"graze": true, "herd": true,
		# 鹿最轻，被同一击打得最远、愣得最久（轻的东西"被撞飞"的观感更强）
		"knock": 2.2, "stun": 0.30,
	},
	"boar": {
		"hp": 45.0, "walk": 1.0, "meat": 3, "hide": 2,
		"capsule_r": 0.40, "capsule_h": 0.95,
		"sense": 7.0, "alert_time": 0.6, "charge": 5.2,
		"graze": true, "herd": true,
		"hit_range": 2.1, "dmg": 14.0, "atk_cd": 2.5, "give_up": 12.0,
		# 一次撞击 = 顶上去 + 撞完自己退开：atk_anim 是一次动作的总时长，
		# recoil_time 是命中山后往后撤的时长，recoil_speed 是撤的初速（线性衰减）
		"atk_anim": 0.42, "lunge": 0.12, "tilt": 0.10,
		"recoil_time": 0.45, "recoil_speed": 2.0,
		# 野猪矮壮：吃击退少，硬直也短 —— 它应该"顶着"这一下继续冲
		"knock": 1.6, "stun": 0.24,
	},
	"wolf": {
		"hp": 30.0, "walk": 1.5, "meat": 1, "hide": 1,
		"capsule_r": 0.32, "capsule_h": 0.95,
		"sense": 16.0, "charge": 4.6,
		"hit_range": 2.4, "dmg": 9.0, "atk_cd": 1.4, "give_up": 26.0,
		# 狼是一次"前扑咬"：lunge 是**真实前冲距离**（按 LUNGE_SPEED 消耗预算），
		# hop 是同时抬起的离地高度。hop 的时间曲线仍是 sin(p*π)，起止都为 0。
		# hit_range 给到 2.4 m：狼嘴在模型前端还有约 1.3 m，加上前扑 0.44 m
		# 与玩家胶囊半径 0.42 m，嘴够到就是这个距离。
		"atk_anim": 0.34, "lunge": 0.44, "hop": 0.16, "tilt": 0.26,
		# 狼咬完**不后退**：它就该是"凑到距离—往前一扑—咬一口—落地再跟"，
		# 后撤会变成"贴一下退半步"的磨蹭感。recoil 明确给 0，冷却期只按 walk 跟。
		"recoil_time": 0.0, "recoil_speed": 0.0,
		# 狼又轻又灵活：被打断的只是"扑"的那一下，硬直最短
		"knock": 1.4, "stun": 0.20,
	},
}
## 花纹走顶点色还是走 shader。默认 shader（片元级、无锯齿、不占面数）；
## 置 true 则走 _submesh 里的面内细分 + 顶点色老路线（留作对照）。
const PAT_IN_VERTEX := false

const KINDS := ["deer", "boar", "wolf"]
## 皮肤花纹风格（面内细分后逐格上色）：
##   1 = 大色块分区（MC 区涂：浅背/深脊/浅口鼻，干净、远处可读）
##   2 = 细碎斑点（按世界整数格撒点，近看有皮毛斑驳感）
## 改这一行即可整体切换，两种都走同一套 _pattern / 细分管线。
const PAT_STYLE := 1

## 专用方块模型（块面库 quadr 目录，与 world_gen 的 QUAD_DIR 同一个目录）。
## 用 % 拼种类名；缺哪一件就退回程序化拼装，不会因为美术漏导就让动物消失。
const CHAR_GLB := "res://assets/quad/qt_char_%s.glb"
## 皮肤着色器：花纹 + 毛噪在片元里算，不再靠顶点密度（见 shaders/creature_body.gdshader）。
const CREATURE_SHADER := "res://shaders/creature_body.gdshader"
## 程序化微纹理。低多边形资产没有 UV/切线，靠 StandardMaterial3D 的 uv1_triplanar
## 采一张 64×64 灰度噪声，"近看有毛丝颗粒"而不往仓库塞图片。
## 关断开关（--no-detail-tex）由 detail_tex.gd 自己解析，这里只管接线。
const DETAIL_TEX := preload("res://scripts/detail_tex.gd")
## 腿的判定阈值（占模型总高的比例）。
## 脚底：包围盒底面上 6% 以内；够高：竖直跨度超过总高 18%。
## 这两条在 deer/boar/wolf 三件上都恰好只圈出 4 条腿（探针实测），
## 换成别的模型若圈不出 4 条，_build_from_glb() 会返回 false 走退路。
const LEG_FOOT_EPS := 0.06
const LEG_MIN_SPAN := 0.18

## 毛色个体差异（P0-1）：同一件 GLB 共用一套顶点色，同种动物站在一起就是复制品。
## 4 档变体按出生点哈希分配：0 浅色 / 1 深色 / 2 白腹 / 3 斑背。
## 浅/深靠 albedo 乘算 tint；白腹/斑背是**结构性**差异，在 _submesh 里按法线
## 朝向烘顶点色（腹面提亮 / 背面撒斑），单靠 tint 做不出来。
## 3 种 × 4 变体 = 12 份材质，共用同一张毛噪，代价几乎为零。
const FUR_VARIANTS := [
	Color(1.00, 1.00, 1.00),   # 0 浅（标准）
	Color(0.84, 0.82, 0.80),   # 1 深
	Color(0.98, 0.97, 0.95),   # 2 白腹（ tint 近中性，腹部靠顶点提亮）
	Color(0.93, 0.91, 0.88),   # 3 斑背（ tint 略压，背部靠顶点撒斑）
]
## 白腹变体提亮用的奶油色（线性），与鹿腹色同族，三种动物通用不串色。
const FUR_CREAM := Color(0.88, 0.82, 0.66)

# ---------------------------------------------------------------- 运行状态
var _kind: String = "deer"
var _spec: Dictionary = SPEC["deer"]
var _hp: float = 20.0
## 草原切片的守环野猪：唯一带「领地」逻辑的个体。默认 false 时行为与改前逐位一致。
var _guard: bool = false
var _guard_home: Vector3 = Vector3.ZERO
var _guard_hp_scale: float = 1.0
var _guard_dmg_scale: float = 1.0
## 领地半径。默认值 = 草原石环的 11/6.5/24；其他群落切片由 world_gen 覆盖。
var _guard_alert_r: float = GUARD_ALERT_R
var _guard_attack_r: float = GUARD_ATTACK_R
var _guard_leash: float = GUARD_LEASH
var _state: int = State.WANDER
var _state_t: float = 0.0

## 出生点（游荡圆心）。_pick_wander_target() 有自愈，见那里的注释
var _home: Vector3 = Vector3.ZERO
var _target: Vector3 = Vector3.ZERO
var _wander_t: float = 0.0
## 喘气剩余时间：> 0 时游荡状态里站着不动（FLEE 刚结束时置上）
var _calm_t: float = 0.0
## 警戒冷却（野猪）：刚看完一眼的这个时间内不再重复进 ALERT
var _alert_cd: float = 0.0
## 低头啃草：_graze_t > 0 时站着低头；_graze_cd 是下一次啃草的间隔
var _graze_t: float = 0.0
var _graze_cd: float = 0.0
## 啃草低头量的平滑值（0=抬头正常，1=完全低头）
var _graze_amt: float = 0.0
## 同种集群的临时偏好目标（_pick_wander_target 每次重新挑时会清掉）
var _herd_mate: Node3D = null
var _sense_t: float = 0.0
var _attack_cd: float = 0.0
## 本次攻击动作的剩余时间。> 0 时才播前扑/咬合/歪头，到 0 就完全静止。
var _atk_anim_t: float = 0.0
## 撞完往后撤的剩余时间（只有野猪用）。
var _recoil_t: float = 0.0
## 一次攻击的「前摇」是否还没结算：命中延后到动作峰值，前摇里可以扑空。
var _atk_hit_pending: bool = false
## 这次前摇结算时的伤害值（触发那一帧锁存，避免中途 SPEC 被改）。
var _atk_hit_dmg: float = 0.0
## 前扑还剩多少距离预算（真的推进坐标，不再只挪视觉）。
var _lunge_left: float = 0.0
var _cry_cd: float = 0.0

var _player: Node3D = null
## 逃跑时背离的参考点（玩家瞬间消失时的兜底）
var _threat: Vector3 = Vector3.ZERO

## 影狼的昼夜闸门：白天藏起来（不可见 + 不碰撞），夜里再出来。
## 用「藏」而不是 queue_free：world_gen 只在开局撒一次狼，
## 白天直接 free 掉就等于全图再也不会出现狼了。
var _dormant: bool = false
var _night_t: float = 0.0

var _built: bool = false
var _visual: Node3D = null
var _col: CollisionShape3D = null
## 颜色 → 材质缓存：一只鹿 13 个网格只用到 4 种颜色，不该 new 13 份材质
var _mat_cache: Dictionary = {}
var _rng := RandomNumberGenerator.new()

# ---- 可动关节（纯程序动画，没有一根骨骼、没有一份 .anim 资源）----
## 名字 → 枢轴节点。目前是 leg_fl / leg_fr / leg_bl / leg_br / head 五项。
## 存在字典里是为了让外部（探针、调试面板）能按名字取到并断言；
## 每帧动画并不遍历它 —— 见下面三个平行数组的注释。
var _joints: Dictionary = {}
## 动画用的三条平行数组：枢轴、相位偏移、左右符号。
## 为什么不用 _joints 直接遍历：Dictionary 取出来是 Variant，每帧 5 次 String
## 前缀判断 + 类型转换，26 只生物就是 130 次 —— 不贵，但没必要，而且
## 「腿的相位」这种东西建的时候就定死了，运行时不该再算一遍。
var _leg_nodes: Array[Node3D] = []
var _leg_phase: Array[float] = []
var _leg_sign: Array[float] = []
## 每条腿的摆幅系数（放样路线：前腿 AMP_FRONT、后腿 1.0）。GLB 路线不填，缺省 1.0。
var _leg_amp: Array[float] = []
## 头/脖子枢轴（脖子根为原点）。单独存一份省掉每帧 _joints.get("head") 的类型转换
var _head_joint: Node3D = null

## 步态相位（弧度）与平滑后的步态系数 0..1。
## _anim_gait 是「平滑过的 gait」：velocity 会突变（撞墙、被顶、刚起步），
## 直接拿瞬时速度算摆幅，腿会瞬间弹一下；指数平滑后读起来是「加速跑起来」。
var _anim_phase := 0.0
var _anim_gait := 0.0
## 待机呼吸相位与平滑后的抬头量
var _breathe := 0.0
var _head_lift := 0.0
## 尸体下沉量（米，正数=往下）。_do_dead 只累加这个值，
## 真正写 _visual.position.y 的地方只有 _tick_anim 一处 —— 两处都写会互相覆盖。
var _sink := 0.0

# ---- 击退 / 硬直 ----
## 剩余硬直时间。>0 时状态机与 _sense 全部让路，只让击退速度决定位移。
## 为什么不用一个新 State：硬直结束要「按原状态继续」（鹿逃、猪/狼反击），
## 多一个状态就得记住上一状态并在结束时切回去，反而更容易写错。
var _stun_t := 0.0
## 当前击退速度（水平）。单独存一份是因为硬直期间要每帧衰减它，
## 而 velocity 还会被重力和 move_and_slide 改写。
var _knock := Vector3.ZERO

# ---- 脚步 ----
## 上一个「半步」序号（相位每跨过 π 记一步）。拿序号变化检测跨越，
## 而不是查 sin 极值：极值处腿的速度为零，音效听起来像「迈到一半停住」；
## 跨 π 正好是腿落地的那一帧。
var _step_seg := 0
var _step_cd := 0.0
## 已发出的步数，用来做「每两步扬一次尘」
var _step_n := 0

## 脚下尘土发射器。每只动物一个，one_shot，平时 emitting=false，
## 需要时 restart() 放一炮 —— 常驻发射的话 26 只动物就是 26 条持续的粒子流。
var _dust_node: CPUParticles3D = null

## 描边反壳（挂在 _visual 下）。白天藏狼时随 _visual 一起隐藏；
## 夜间墨色压低由 world_gen._set_night 统一推给 creature 组。
var _outline: Node = null

## 生动细节总开关：false = 完全回到改前观感（眨眼/尾巴/耳朵/受击白闪/行为小动作全关）
const LIVELY := true

## 各物种尾巴姿态（抬尾弧度，正 = 梢部上扬）。
## 鹿逃命竖白尾、猪逃命微翘、狼逃命夹尾巴；警觉与攻击也按物种分开。
const TAIL_LIFT := {
	"deer": {"flee": 0.42, "alert": 0.16, "attack": 0.10},
	"boar": {"flee": 0.20, "alert": 0.10, "attack": 0.24},
	"wolf": {"flee": -0.30, "alert": 0.20, "attack": 0.30},
}

# ---- 生动细节状态（2026-12-06）--------------------------------------------
## 眼白 / 眼珠节点：缩放它们的 Y 就是眨眼（枢轴已挪到眼睛高度，见 _build_from_glb）
var _eyes_node: Node3D = null
var _pupils_node: Node3D = null
var _blink_cd := 3.0
var _blink_k := 0.0
var _blink_count := 0
## 尾巴枢轴链（根 → 梢）与耳朵枢轴
var _tail_nodes: Array[Node3D] = []
var _ear_nodes: Array[Node3D] = []
var _ear_sign: Array[float] = []
var _tail_phase := 0.0
var _tail_lift := 0.0
var _ear_twitch_cd := 4.0
var _ear_twitch_k := 0.0
var _ear_perk := 0.0
## 受击白闪（0..1），写进 creature_body.gdshader 的 flash 参数
var _body_mat: ShaderMaterial = null
var _flash := 0.0
var _flash_applied := -1.0

# ---------------------------------------------------------------- 生成期注入
## world_gen 在 add_child **之前**调用。这里只存参数，不建节点。
func setup(kind: String) -> void:
	_kind = kind if SPEC.has(kind) else "deer"
	_apply_spec()
	if _built:
		# 兜底：万一有人先 add_child 再 setup，就把已经建好的外形拆了重来
		_rebuild()

## 切片守卫生成入口（world_gen 在 add_child 之前调用）。
## 只缩这一只的 HP/伤害，并给它一个「家」；普通生物不调这里，行为不变。
## alert/attack/leash 可省略：默认仍是草原石环的 11/6.5/24。
func setup_guard(home: Vector3, hp_scale: float = 0.62, dmg_scale: float = 0.60,
		alert_r: float = GUARD_ALERT_R, attack_r: float = GUARD_ATTACK_R,
		leash: float = GUARD_LEASH) -> void:
	_guard = true
	_guard_home = home
	_guard_hp_scale = hp_scale
	_guard_dmg_scale = dmg_scale
	_guard_alert_r = maxf(2.0, alert_r)
	_guard_attack_r = maxf(1.5, attack_r)
	_guard_leash = maxf(8.0, leash)
	_apply_spec()

func _ready() -> void:
	add_to_group(&"creature")
	collision_layer = LAYER
	collision_mask = 1
	# 和玩家一致的贴地参数：下坡时不要每帧离地
	floor_snap_length = 0.3
	floor_max_angle = deg_to_rad(50.0)
	_rng.randomize()
	_apply_spec()
	_build()
	_home = _guard_home if _guard else global_position
	_pick_wander_target()

func _apply_spec() -> void:
	var base: Dictionary = SPEC.get(_kind, SPEC["deer"])
	if _guard:
		_spec = base.duplicate(true)
		_spec["hp"] = float(_spec.get("hp", 20.0)) * _guard_hp_scale
		_spec["dmg"] = float(_spec.get("dmg", 0.0)) * _guard_dmg_scale
	else:
		_spec = base
	_hp = float(_spec["hp"])

## 公开读法（小地图要靠它分辨颜色，避免去摸 _kind 这种私有字段）
func kind() -> String:
	return _kind

## 夜间墨色倍率（world_gen._set_night 每帧推给 creature 组）。
## 反壳是固定墨色：入夜后动物表面被昼夜灯压暗，不压墨色会读成一圈发光轮廓。
## 与玩家的 set_ink_scale 同一语义、同一曲线，玩家和生物夜里线宽观感一致。
func set_ink_scale(v: float) -> void:
	if _outline != null and is_instance_valid(_outline) and _outline.has_method("set_ink_scale"):
		_outline.call("set_ink_scale", v)

func is_dead() -> bool:
	return _state == State.DEAD

# ================================================================ 主循环
func _physics_process(delta: float) -> void:
	_tick_night(delta)
	if _dormant:
		return
	# 死亡必须先拦：倒下动画期间还在跑感知的话，鹿会在尸体状态下被
	# 「距离 < 9」重新推进 FLEE，尸体站起来跑 —— 状态机里最典型的复活 bug。
	if _state == State.DEAD:
		_state_t += delta
		_do_dead(delta)
		# 倒下期间也要跑动画：腿要收敛外张、躯干要沉下去。
		# 顺序必须是 _do_dead 先（它算 _sink）、_tick_anim 后（它写 position.y）。
		_tick_anim(delta)
		return
	_attack_cd = maxf(0.0, _attack_cd - delta)
	# 攻击动作与后退是「一次性事件」，各自独立计时：动作放完就不再动，
	# 直到下一次咬中（_atk_anim_t 重新置满）——冷却期间头部必须一动不动。
	_atk_anim_t = maxf(0.0, _atk_anim_t - delta)
	# 前摇结算：命中不在「触发」那一帧，而是等动作走到峰值（p=0.5）。
	# 旧版是触发同帧 _hit_player → 先掉血、后扑咬，因果是反的，也没有躲的窗口。
	if _atk_hit_pending and _atk_anim_t <= float(_spec.get("atk_anim", 0.34)) * 0.5:
		_atk_hit_pending = false
		_resolve_attack_hit()
	_recoil_t = maxf(0.0, _recoil_t - delta)
	_alert_cd = maxf(0.0, _alert_cd - delta)
	_cry_cd = maxf(0.0, _cry_cd - delta)
	_step_cd = maxf(0.0, _step_cd - delta)
	_sense_t -= delta
	if _stun_t > 0.0:
		# 硬直：不感知、不跑状态逻辑，状态计时也不走。
		# 挨了一棍还继续精确算玩家距离并立刻切状态，等于这一下白打 ——
		# 击退也留不住，下一帧就被 _do_flee 的速度方向覆盖掉。
		_stun_t = maxf(0.0, _stun_t - delta)
		_do_stun(delta)
	else:
		_state_t += delta
		if _sense_t <= 0.0:
			_sense_t = SENSE_STEP
			_sense()
		match _state:
			State.WANDER:
				_do_wander(delta)
			State.ALERT:
				_do_alert(delta)
			State.ATTACK:
				_do_attack(delta)
			State.FLEE:
				_do_flee(delta)
	# 前扑的真实位移：lunge 以前只写视觉，画面里扑到脸上、实际坐标没动，
	# 叠上圆形判定就成了「隔空咬」。这里按剩余距离预算给速度，交给 move_and_slide，
	# 撞到柱子/坡会被自然挡住（不会穿过地形）。
	if _lunge_left > 0.0:
		var step := minf(LUNGE_SPEED * delta, _lunge_left)
		_lunge_left -= step
		var fwd := global_transform.basis.z
		fwd.y = 0.0
		if fwd.length_squared() > 0.0001 and delta > 0.0001:
			fwd = fwd.normalized()
			var extra := step / delta
			velocity.x += fwd.x * extra
			velocity.z += fwd.z * extra
	# 轻推在 move_and_slide 之前：位移交给物理解算，动物才不会被顶进坡里
	_push_from_player(delta)
	_push_from_others(delta)
	_move_gravity(delta)
	# 动画放最后：gait 要读本帧 move_and_slide 之后的真实水平速度。
	# 放在 _move_gravity 之前会用上一帧的速度，急停时会晚一帧才收腿。
	_tick_anim(delta)

# ---------------------------------------------------------------- 重力与贴地
## 生物不走 is_on_floor 那套：地形是 HeightMap 拼的静态碰撞，贴地判定用
## world_gen 的解析高度更稳（不会因为法线/斜坡把生物判成"悬空"而在坡上抖）。
func _move_gravity(delta: float) -> void:
	velocity.y -= GRAVITY * delta
	move_and_slide()
	var g := _ground_at(global_position.x, global_position.z)
	if global_position.y < g + GROUND_EPS:
		global_position.y = g
		velocity.y = 0.0

func _ground_at(x: float, z: float) -> float:
	var sc := get_tree().current_scene
	if sc != null and sc.has_method("terrain_height_at"):
		return float(sc.call("terrain_height_at", x, z))
	# 没有地形查询（脚本化测试 / 换场景）就当地面在 0，不要 push_error 刷屏
	return 0.0

# ---------------------------------------------------------------- 感知
func _get_player() -> Node3D:
	if _player != null and is_instance_valid(_player) and _player.is_inside_tree():
		return _player
	_player = null
	var sc := get_tree().current_scene
	if sc != null:
		var n := sc.get_node_or_null("Player")
		if n is Node3D:
			_player = n as Node3D
	return _player

func _sense() -> void:
	var pl := _get_player()
	if pl == null:
		# 没有玩家（截图/测试脚本）就只游荡，不要留在 ALERT/ATTACK 里空转
		if _state == State.ALERT or _state == State.ATTACK:
			_enter_wander()
		return
	var dist := global_position.distance_to(pl.global_position)
	var sense := float(_spec["sense"])
	# 切片守卫（野猪或狼变体）：地标是它的窝。警戒/攻击/脱战半径按个体配置，
	# 普通生物不设 _guard，仍走下面各物种的原有感知。
	if _guard:
		var home_d := Vector2(global_position.x - _guard_home.x,
			global_position.z - _guard_home.z).length()
		if dist <= _guard_attack_r:
			if _state != State.ATTACK:
				_enter_attack()
			return
		if dist <= _guard_alert_r:
			if _state == State.WANDER and _alert_cd <= 0.0:
				_enter_alert()
			return
		if home_d > _guard_leash or dist > float(_spec["give_up"]):
			_enter_wander()
		return
	match _kind:
		"deer":
			# 鹿有警戒但不上前：8m 内先抬头盯一会儿（ALERT），3.5m 内直接撒腿跑。
			# 旧版是「只有挨打才跑」，实测玩家贴到 0.48m 它都不抬头 —— 读成木桩。
			# 惊逃判定不吃 _alert_cd：冷却只管「别反复点头」，不该让玩家能贴脸站桩。
			if dist < DEER_STARTLE:
				if _state != State.FLEE:
					_enter_flee(pl.global_position)
			elif dist < sense and _state == State.WANDER and _alert_cd <= 0.0:
				_enter_alert()
		"boar":
			# 普通野猪平时温吞：玩家进圈只抬头看一眼（ALERT），不主动撞；
			# 真被打了才顶回来（见 hurt()）。
			if dist < sense and _state == State.WANDER and _alert_cd <= 0.0:
				_enter_alert()
			elif dist > float(_spec["give_up"]) and (_state == State.ATTACK or _state == State.ALERT):
				_enter_wander()
		"wolf":
			# 狼是掠食者：进 16m 直接锁定，追出 26m 放弃 —— 保持主动
			if dist < sense and _state != State.ATTACK:
				_enter_attack()
			elif dist > float(_spec["give_up"]) and _state == State.ATTACK:
				_enter_wander()

# ---------------------------------------------------------------- 各状态
func _do_wander(delta: float) -> void:
	# 跑完一段之后的「喘气」：站着不动一小会儿再起步，
	# 否则 FLEE 一结束就立刻匀速走，像换了个速度档位而不是「停下来歇口气」。
	if _calm_t > 0.0:
		var was := _calm_t
		_calm_t = maxf(0.0, _calm_t - delta)
		velocity.x = 0.0
		velocity.z = 0.0
		# 喘气的前 0.6s 回头看那个打它的人：MC 里猎物跑开后会停一下，
		# 这一眼是「确认威胁走了没」，也让玩家看到它的脸而不是永远一个屁股。
		if was > (CALM_TIME - LOOK_BACK_TIME):
			var pl := _get_player()
			if pl != null:
				var d := pl.global_position - global_position
				d.y = 0.0
				if d.length_squared() > 0.0001:
					_face(d.normalized(), delta)
		return
	# 低头啃草：站着不动、把头压低，0.8~2s 后抬头继续走。
	# 只给吃草的动物（鹿/猪），狼没有 "graze" 标记。
	if _graze_t > 0.0:
		_graze_t = maxf(0.0, _graze_t - delta)
		velocity.x = 0.0
		velocity.z = 0.0
		return
	_graze_cd = maxf(0.0, _graze_cd - delta)
	_wander_t -= delta
	var flat := Vector2(_target.x - global_position.x, _target.z - global_position.z)
	# 到点了就换目标（不必等满 _wander_t，否则会在原地罚站好几秒）
	if _wander_t <= 0.0 or flat.length() < 0.7:
		_pick_wander_target()
		flat = Vector2(_target.x - global_position.x, _target.z - global_position.z)
	if flat.length() > 0.05:
		_move_dir(Vector3(flat.x, 0.0, flat.y).normalized(), float(_spec.get("walk", 1.3)), delta)
		# 离群：和同类贴太近就往外让一点（只加速度，位置仍交给物理解算）
		if _herd_mate != null and is_instance_valid(_herd_mate):
			var sep := global_position - _herd_mate.global_position
			sep.y = 0.0
			var sd := sep.length()
			if sd > 0.01 and sd < HERD_SEP:
				velocity += sep.normalized() * ((HERD_SEP - sd) / HERD_SEP) * 1.4
		# 走两步就可能停下来啃一口：概率按秒算（× delta），
		# 不用固定 0.35/帧 —— 那样 cd 一归零就必定下一帧低头，像打卡。
		if _graze_cd <= 0.0 and bool(_spec.get("graze", false)) and _rng.randf() < 0.5 * delta:
			_graze_t = _rng.randf_range(0.8, 2.0)
			_graze_cd = _rng.randf_range(5.0, 12.0)

func _do_alert(delta: float) -> void:
	# 野猪的「抬头看一眼」：面朝玩家站定 alert_time（默认 0.6s），然后继续走。
	# 它不再自动转入冲撞 —— 平时是温吞的，只有被打了才顶回来（见 hurt()）。
	var pl := _get_player()
	if pl != null:
		var d := pl.global_position - global_position
		d.y = 0.0
		if d.length_squared() > 0.0001:
			_face(d.normalized(), delta)
	velocity.x = 0.0
	velocity.z = 0.0
	if _state_t >= float(_spec.get("alert_time", 0.6)):
		# 看一眼就继续走，并且进冷却：不设冷却的话「ALERT 结束→WANDER 一帧→
		# 玩家还在 7m 内→又 ALERT」会打成一串，看起来像在原地不停点头。
		_alert_cd = ALERT_COOLDOWN
		_enter_wander()

func _do_attack(delta: float) -> void:
	var pl := _get_player()
	if pl == null:
		_enter_wander()
		return
	var d := pl.global_position - global_position
	var flat := Vector3(d.x, 0.0, d.z)
	# 一律用**水平距离**判远近：玩家胶囊中心比生物原点高约 1 m，用 3D 距离会白白
	# 多算 1 m，判定永远比画面晚半拍 —— 这才是"非要贴脸才咬"的根源，而不是半径数值小。
	var flat_d := flat.length()
	if flat_d > float(_spec.get("give_up", 12.0)):
		_enter_wander()
		return
	var is_boar := _kind == "boar"
	if _recoil_t > 0.0 and is_boar:
		# 撞完往后撤：按剩余时间线性衰减的后退速度，退开一点再准备下一撞。
		# 只有野猪这么干 —— 它是"顶一下自己被弹开"的撞法；狼是扑咬，咬完留在原地。
		var rt := float(_spec.get("recoil_time", 0.5))
		if flat.length_squared() > 0.0001:
			_move_dir(-flat.normalized(), float(_spec.get("recoil_speed", 2.6)) * (_recoil_t / rt), delta)
		return
	if flat.length_squared() > 0.0001:
		var dir := flat.normalized()
		var hr := float(_spec.get("hit_range", 1.5))
		if _attack_cd > 0.0 and is_boar and flat_d < hr * 0.82:
			# 野猪冷却期里别把身体顶到玩家脸上：退半步，留出下一次撞击的距离。
			_move_dir(-dir, float(_spec.get("walk", 1.0)) * 1.2, delta)
		elif _attack_cd > 0.0:
			# 狼：咬完就地站住（只把身子转回玩家），既不后退也不继续往前挤。
			# 节奏读成「冲到够得着 → 前扑咬一口 → 落地站定 → 冷却结束再扑」，
			# 不会像以前那样贴着玩家一小口一小口地磨。
			_move_dir(dir, 0.0, delta)
		else:
			# 进了咬合圈就降到 walk 速度：全速 charge 会冲过头（实测狼能冲到 0.8m
			# 才把脸转正，读成「撞进玩家怀里再咬」）。远距离仍然全速追。
			var approach := float(_spec.get("charge", 4.0))
			if flat_d < hr:
				approach = float(_spec.get("walk", 1.0))
			_move_dir(dir, approach, delta)
		# 触发一次攻击：这里只「起手」，伤害结算推迟到动作峰值（见 _resolve_attack_hit）。
		# 锥角是硬条件 —— 只有大致面向目标才算咬到，背对/侧身命中读成隔空咬。
		if flat_d < hr and _attack_cd <= 0.0 and _faces(pl):
			_attack_cd = float(_spec.get("atk_cd", 2.0))
			# 一次攻击 = 一次动作：重置动作计时（头部/前扑只在这段时间内动）
			_atk_anim_t = float(_spec.get("atk_anim", 0.34))
			# 后退不在起手时开始：野猪「撞中之后」才被弹开，否则会在半空里后退。
			_recoil_t = 0.0
			_atk_hit_pending = true
			_atk_hit_dmg = float(_spec.get("dmg", 10.0))
			# 前扑只补「够不到的那一段」：已经在嘴边就原地咬。
			# 不设这个上限的话，每次扑 0.44m 会把静止目标一路顶到 0.4m —— 实测狼
			# 在 15 秒里从 2.15m 蹭到 0.41m，读起来像吸盘而不是扑咬。
			_lunge_left = minf(float(_spec.get("lunge", 0.0)), maxf(0.0, flat_d - 1.5))
			_cry()

## 前向锥角判定：模型把吻部建在 +Z，basis.z 就是「脸朝哪」。
func _faces(pl: Node3D) -> bool:
	var to := pl.global_position - global_position
	to.y = 0.0
	if to.length_squared() < 0.0001:
		return true
	var fwd := global_transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		return true
	return fwd.normalized().dot(to.normalized()) >= ATK_FRONT_COS

## 前摇结束、动作走到峰值时结算这一口。
## 这一段才真的查距离：前摇 0.17s 里玩家跑开就扑空，而不是「触发即到账」。
## 留 15% 余量：精确卡在半径上会让「明明还贴着」也判扑空。
func _resolve_attack_hit() -> void:
	var pl := _get_player()
	if pl == null:
		return
	var d := pl.global_position - global_position
	d.y = 0.0
	var hr := float(_spec.get("hit_range", 1.5))
	if d.length() > hr * 1.15:
		return
	_hit_player(pl, _atk_hit_dmg)
	# 野猪撞中之后才被自己的冲力弹开；狼咬完站定，不清零也无意义（spec 就是 0）。
	if _kind == "boar":
		_recoil_t = float(_spec.get("recoil_time", 0.0))

func _do_flee(delta: float) -> void:
	if _state_t >= float(_spec.get("flee_time", 4.0)):
		# 跑满一段 → 站定喘口气（CALM_TIME）→ 再慢慢走。MC 里的猎物就是
		# 这个节奏：被打了狂奔几秒，然后停下低头啃草，玩家还能悄悄靠近。
		_enter_wander(CALM_TIME)
		return
	var pl := _get_player()
	var src := pl.global_position if pl != null else _threat
	var away := global_position - src
	away.y = 0.0
	if away.length_squared() < 0.04:
		# 重叠了：随便挑一个方向跑，别原地打转
		away = Vector3(1.0, 0.0, 0.0)
	# 逃跑用独立的 run 速度（鹿 4.2），与平时 walk 1.3 拉开三倍差距，
	# 起身狂奔那一下才读得出「被惊到了」。旧版是 walk × flee_mult，
	# 那样调慢 walk 会把逃跑速度一起拖慢，所以拆成两个参数。
	# 方向再交给 _pick_flee_dir 绕障：直线背离会一头撞进树里卡住。
	_move_dir(_pick_flee_dir(away.normalized()), float(_spec.get("run", 4.0)), delta)

## 逃跑方向：在背离方向 ±60° 内打 5 条射线，选一条前方没有障碍的；
## 全被挡住就退回原始背离方向（不能因为探路失败就站着不动）。
func _pick_flee_dir(away: Vector3) -> Vector3:
	var best := away
	var best_score := -99.0
	var space := get_world_3d().direct_space_state
	if space == null:
		return best
	for i in 5:
		var ang := deg_to_rad(-60.0 + 30.0 * i)
		var dir := away.rotated(Vector3.UP, ang)
		var from := global_position + Vector3(0.0, 0.45, 0.0)
		var q := PhysicsRayQueryParameters3D.create(from, from + dir * FLEE_PROBE)
		# 只查地形/建筑层（1）：生物自己与玩家不挡路
		q.collision_mask = 1
		q.exclude = [get_rid()]
		var hit := space.intersect_ray(q)
		# 没打中记正分、并且越接近正背离方向分越高；打中记负分
		var score := (1.0 - absf(ang) / PI) if hit.is_empty() else -1.0
		if score > best_score:
			best_score = score
			best = dir
	return best

## 硬直：只让击退速度决定位移，不跑状态逻辑。
## 速度每帧指数衰减 —— 匀速滑完整个硬直看起来像脚底装了轮子；
## 衰减到接近零就归零，免得尸体/活体在硬直末尾以 1cm/s 的残余速度漂移。
func _do_stun(delta: float) -> void:
	var k := clampf(1.0 - exp(-KNOCK_DAMP * delta), 0.0, 1.0)
	_knock = _knock.lerp(Vector3.ZERO, k)
	if _knock.length() < 0.02:
		_knock = Vector3.ZERO
	velocity.x = _knock.x
	velocity.z = _knock.z

func _do_dead(delta: float) -> void:
	# 尸体自己做水平摩擦 + 重力：_die() 已经把碰撞层清零（不再和地形/玩家解算），
	# 所以这里必须自己把速度收敛掉、把 y 贴到地面。否则被打死在半空的动物会
	# 悬在原地，被打死在下坡的会一路滑到坡底 —— 两种都是「尸体不听话」的典型样子。
	var k := clampf(1.0 - exp(-DEAD_FRICTION * delta), 0.0, 1.0)
	velocity.x -= velocity.x * k
	velocity.z -= velocity.z * k
	if Vector2(velocity.x, velocity.z).length() < 0.02:
		velocity.x = 0.0
		velocity.z = 0.0
	velocity.y -= GRAVITY * delta
	move_and_slide()
	# 碰撞已关，move_and_slide 不会把尸体挡在地面上，只能靠地形解析高度兜底
	var g := _ground_at(global_position.x, global_position.z)
	if global_position.y < g + GROUND_EPS:
		global_position.y = g
		velocity.y = 0.0
	var kf := clampf(_state_t / FALL_TIME, 0.0, 1.0)
	# 缓出：倒下去先快后慢，像真的撑不住了；线性插值看起来像被推倒的木板
	var e := 1.0 - pow(1.0 - kf, 3.0)
	# 只记「沉了多少」，真正写 _visual.position.y 的是 _tick_anim()：
	# 两处都写 y 会互相覆盖，倒下时尸体要么悬空要么陷进地里。
	# 侧翻的枢轴在脚底（y=0）：绕 Z 转 90° 后躯干一半会压到地平面以下，
	# 所以要「上抬半个身宽（约 0.14）」让侧面正好贴在草皮上（负 sink = 抬升）
	_sink = -0.14 * e
	# 侧翻倒地（MC 写法）：绕 Z 翻 90°，肚子朝侧面躺下，腿向一侧摊开。
	# 绕 X 侧是「仰面朝天四脚朝上」，读起来像翻了壳，不如侧躺像真尸体。
	if _visual != null and is_instance_valid(_visual):
		_visual.rotation.z = PI * 0.5 * e
	if _state_t >= DEAD_LINGER:
		queue_free()

# ================================================================ 程序动画
## 步态动画。全部是数学：没有骨骼、没有 AnimationPlayer、没有 .anim 资源。
##
## 为什么不用 AnimationPlayer：这个工程的所有动画（含玩家）都是 _update_posture()
## 那种「sin + 指数回正」的写法。掺一个 .anim 进来就得为三种体型各做一份、
## 还要和状态机抢播；而这里真正需要的只是「腿按速度摆、头按情绪抬」，
## 十行数学比十份资源更好维护，也省掉导入步骤。
func _tick_anim(delta: float) -> void:
	if _visual == null or not is_instance_valid(_visual):
		return
	var dead := _state == State.DEAD
	# 速度 → 步态系数。除以 SPEC 的额定速度，所以鹿慢走和狼狂奔都是 gait=1，
	# 三种动物的摆腿幅度自动归一，不用为每种体型单独调参。
	var want := 0.0
	if not dead:
		var spd := Vector2(velocity.x, velocity.z).length()
		# 归一化基准取「最快那档」（run / charge / walk 三者最大）：
		# 平时走 1.3 m/s 时 gait 只有 0.3 —— 腿慢慢摆，不会以小跑的姿态散步。
		var ref := maxf(float(_spec.get("run", 0.0)),
				maxf(float(_spec.get("charge", 0.0)), float(_spec.get("walk", 1.3))))
		want = clampf(spd / maxf(ref, 0.01), 0.0, 1.0)
	var k := clampf(1.0 - exp(-10.0 * delta), 0.0, 1.0)
	_anim_gait = lerpf(_anim_gait, want, k)
	# 死区：gait 小于 2% 就归零，否则「几乎停下」时腿会以龟速长时间抽搐，
	# 而且探针要求的「静止两帧差 < 0.001」也过不了
	if _anim_gait < 0.02:
		_anim_gait = 0.0
	var gait := _anim_gait

	if not dead:
		_anim_phase = fmod(_anim_phase + delta * (ANIM_IDLE_RATE + gait * ANIM_RUN_RATE), TAU)
		_breathe = fmod(_breathe + delta, TAU)
		# 一个步态循环 = 相位走完 2π = 落两次脚，所以每跨过 π 记一步。
		# 用「序号变化」而不是 sin 的极值：极值处腿的角速度为零，听起来像迈到一半停住。
		var seg := int(_anim_phase / PI)
		if seg != _step_seg:
			_step_seg = seg
			_on_step(gait)
	# 待机时不是完全不动：留 IDLE_AMP 的极小摆动，腿才不会像焊死的支架。
	# 死亡时收敛到 0 —— 尸体的腿还在摆是最出戏的一种 bug。
	var swing := ANIM_IDLE_AMP + gait * ANIM_RUN_AMP
	if dead:
		swing = 0.0
	# 阶段 3：支撑相占比随速度变化（走 0.64 → 跑 0.42）。
	var duty := 0.5
	if REDO_GAIT:
		duty = lerpf(GAIT_DUTY_WALK, GAIT_DUTY_RUN, gait)
	# 躯干起伏的相位：把起伏的峰放在「四脚腾空」那一段的中间（对角两对腿的
	# 支撑相分别是 [0, d] 与 [π, π+d]，空档的中点就是 (d+π)/2）。
	var bob_ph := 2.0 * (_anim_phase - (duty * TAU + PI) * 0.5)

	# ---- 攻击动作（函数级）：一次命中只播一遍 ----
	# 曲线 sin(p*π)：p=0 起、p=1 止都是 0，动作放完正好回到静止姿态，
	# 冷却剩下的时间头一动不动（不会像旧版 sin(t*22) 那样一直点头）。
	# 歪头（rotation.z）+ 压头（rotation.x）＝ 撕咬；位移不在这里做 ——
	# 前扑已经在 _physics_process 里真的推进坐标了，再挪视觉会变成两倍距离。
	var bite := 0.0
	var tilt := 0.0
	var hop := 0.0
	if not dead and _atk_anim_t > 0.0:
		var alen := maxf(float(_spec.get("atk_anim", 0.34)), 0.001)
		var p := clampf(1.0 - _atk_anim_t / alen, 0.0, 1.0)
		var curve := sin(p * PI)
		bite = curve * ATK_HEAD_DIP
		tilt = curve * float(_spec.get("tilt", 0.0))
		hop = curve * float(_spec.get("hop", 0.0))

	var n := _leg_nodes.size()
	# 死的时候用更慢的回正：一下子摊平会像弹簧
	var kk := k if not dead else clampf(1.0 - exp(-3.0 * delta), 0.0, 1.0)
	# 活着的时候腿角**直接写**（波形本身连续、摆幅又被 _anim_gait 平滑过，不需要再插值）。
	# 上一轮这里和膝都走 exp(-10t) 的插值：9 rad/s 的相位下那相当于滞后 0.9 rad，
	# 膝会在脚已经落地之后还弯着收不回来 —— 脚「粘」在地上抬不起来就是这么来的。
	# 死亡时才需要慢回正（一下子摊平会像弹簧）。
	var kw := 1.0 if not dead else kk
	# 阶段 3：四条腿只有两种相位（0 / π），波形与抬腿量各算两次就够，不必每条腿算一遍
	# —— GDScript 的函数调用比算式贵得多，26 只生物每帧省下的是几十次调用。
	var wv0 := 0.0
	var wv1 := 0.0
	var lf0 := 0.0
	var lf1 := 0.0
	if REDO_GAIT and not dead:
		wv0 = _gait_wave(_anim_phase, duty)
		wv1 = _gait_wave(_anim_phase + PI, duty)
		lf0 = _gait_lift(_anim_phase, duty)
		lf1 = _gait_lift(_anim_phase + PI, duty)
	for i in n:
		var j := _leg_nodes[i]
		if j == null or not is_instance_valid(j):
			continue
		var ph := _anim_phase + _leg_phase[i]
		var la := _leg_amp[i] if i < _leg_amp.size() else 1.0
		# 阶段 3：摆腿从纯正弦钟摆换成步态波形（支撑相匀速 + 摆动相缓入缓出）。
		var want_x := swing * la
		if REDO_GAIT:
			want_x *= wv0 if _leg_phase[i] < 0.5 else wv1
		else:
			want_x *= sin(ph)
		# 死亡：腿向外摊开（绕 z 轴，正角把脚推向 +x）。读起来是"瘫软"而不是"立正"
		var want_z := DEAD_SPREAD * _leg_sign[i] if dead else 0.0
		j.rotation.x = lerpf(j.rotation.x, want_x, kw)
		j.rotation.z = lerpf(j.rotation.z, want_z, kw)
	# 膝：只在**摆动相**屈曲，支撑相伸直。
	# 两段腿的收益就在这里：单段腿只能像钟摆一样划弧，脚掌会「扫」过地面；
	# 有膝以后抬腿时小腿收起来，脚是「提」离地再落下的。
	# 前腿的腕关节向后折、后腿的飞节向前折，所以方向相反（_knee_sign）。
	if not _knee_nodes.is_empty():
		for i in _knee_nodes.size():
			var kn := _knee_nodes[i]
			if kn == null or not is_instance_valid(kn):
				continue
			var want_k := 0.0
			if not dead:
				if REDO_GAIT:
					var la := _leg_amp[i] if i < _leg_amp.size() else 1.0
					want_k = (lf0 if _leg_phase[i] < 0.5 else lf1) * swing * la * KNEE_FLEX
				else:
					want_k = maxf(0.0, cos(_anim_phase + _leg_phase[i])) * swing * KNEE_FLEX
			kn.rotation.x = lerpf(kn.rotation.x, _knee_sign[i] * want_k, kw)

	# 头/脖子：抬颈角度由状态决定（负角 = 抬起来，因为模型脸朝 +Z），
	# 走路时这个角度保持不变 —— 行进中低头/点动已经去掉，头相对躯干锁死。
	if _head_joint != null and is_instance_valid(_head_joint):
		var lift := 0.0
		if dead:
			# 死亡：侧躺时脖子顺着躺倒方向压下去，头贴着自己身体，不要竖着戳天。
			# 脸（局部 +Z）不受绕 Z 旋转影响，稍微低头即可。
			lift = 0.35
		else:
			match _state:
				State.ALERT:
					lift = -0.20
				State.FLEE:
					lift = -0.24
				State.ATTACK:
					lift = -0.12
		_head_lift = lerpf(_head_lift, lift, k)
		# 行进中头相对躯干锁死：走路时不点头、不低头（硬要求，见上面）。
		# 待机时那点「嗅空气」的慢扫只在完全静止时生效（gait 已被死区归零），
		# 不能按 (1-gait) 衰减 —— 那样起步加速的那几帧还会带出零点几度的抖动。
		var idle_scan := sin(_breathe * 0.6) * 0.02 if (not dead and gait < 0.02) else 0.0
		# 啃草：头往下压 0.45（正角=低头），用平滑值过渡，
		# 这样站起来那一下不是瞬间弹回，而像慢慢抬头。
		var gz_target := 1.0 if (not dead and _graze_t > 0.0) else 0.0
		_graze_amt = lerpf(_graze_amt, gz_target, clampf(1.0 - exp(-6.0 * delta), 0.0, 1.0))
		var gz := GRAZE_DIP * _graze_k * _graze_amt
		# 阶段 3：头颈跟随 —— 身体起伏时头滞后反向补偿，读成「头稳住」而不是「跟着颠」。
		var follow := 0.0
		if REDO_GAIT and not dead and gait > 0.02:
			follow = -cos(bob_ph - 0.9) * HEAD_FOLLOW * gait
		_head_joint.rotation.x = _head_lift + idle_scan + bite + gz + follow
		_head_joint.rotation.z = tilt

	# 躯干起伏：跑动时重心随步频上下（频率取 2 倍相位，一个循环起伏两次），
	# 待机时换成极慢的呼吸。幅度都在 1.5cm 以内，低多边形下再大就像抽搐。
	var bob := 0.0
	var pitch := 0.0
	var roll := 0.0
	var sway := 0.0
	if dead:
		bob = 0.0
	elif gait > 0.02:
		if REDO_GAIT:
			bob = cos(bob_ph) * BOB_AMP * gait
			pitch = cos(bob_ph - 0.6) * PITCH_AMP * gait
		else:
			bob = sin(_anim_phase * 2.0) * BOB_AMP * gait
	else:
		bob = sin(_breathe) * BREATHE_AMP
		if REDO_GAIT:
			# 待机：重心在两条后腿之间慢慢换（横向位移 + 一点侧倾），相位是呼吸的一半频。
			var w := sin(_breathe * 0.5)
			sway = w * SWAY_AMP
			roll = w * ROLL_AMP
	# z 不再给攻击前扑用（前扑已改为真实位移）：走路/待机时躯干不会左右漂。
	_visual.position = Vector3(sway, -_sink + bob + hop, 0.0)
	# 死亡时 rotation.z 归 _do_dead() 管（侧翻），这里只把俯仰清零。
	if not dead:
		_visual.rotation = Vector3(pitch, 0.0, roll)
	else:
		_visual.rotation.x = 0.0
	if LIVELY:
		_tick_lively_anim(delta, gait, dead)


## 生动细节（2026-12-06）：眨眼 / 尾巴 / 耳朵 / 受击白闪。
## 只读状态机与步态，不改任何数值；LIVELY = false 时整段不执行。
func _tick_lively_anim(delta: float, gait: float, dead: bool) -> void:
	# ---- 眨眼：死亡后保持闭眼 ----
	var amt := 0.0
	if dead:
		amt = 1.0
		_blink_k = 0.0
	elif _blink_k > 0.0:
		_blink_k += delta / 0.14
		if _blink_k >= 1.0:
			_blink_k = 0.0
			_blink_count += 1
			_blink_cd = randf_range(2.6, 6.0)
	else:
		_blink_cd -= delta
		if _blink_cd <= 0.0:
			_blink_k = 0.0001
	if _blink_k > 0.0 and not dead:
		amt = sin(clampf(_blink_k, 0.0, 1.0) * PI)
	var eye_sy := lerpf(1.0, 0.12, amt)
	if _eyes_node != null and is_instance_valid(_eyes_node):
		_eyes_node.scale.y = eye_sy
	if _pupils_node != null and is_instance_valid(_pupils_node):
		_pupils_node.scale.y = eye_sy
	# 放样路线用**实体眼睑**眨眼：球冠贴着眼球表面绕 Z 轴转下来。
	# 不像「压扁眼球」那样会把瞳孔一起挤成一条线。
	for i in _lid_nodes.size():
		var ln := _lid_nodes[i]
		if ln != null and is_instance_valid(ln):
			# 睁眼角按件取：放样路线没填 _lid_open，缺省就是 LID_OPEN
			var open_a := _lid_open[i] if i < _lid_open.size() else LID_OPEN
			ln.rotation.z = _lid_sign[i] * lerpf(open_a, LID_SHUT, amt)

	# ---- 尾巴：待机慢摆 / 行走随步频摆 / 逃跑与警觉按物种取姿态 / 啃草甩尾 / 死亡垂下 ----
	var wag_amp := 0.16
	var wag_rate := 2.4
	var lift := 0.0
	if dead:
		wag_amp = 0.0
		lift = -0.30 - _tail_lift_off
	else:
		var tl: Dictionary = TAIL_LIFT.get(_kind, TAIL_LIFT["deer"])
		match _state:
			State.FLEE:
				# 鹿逃命竖起白尾，狼逃命夹尾巴 —— 用同一套数值会让狼像在摇旗
				wag_amp = 0.05 if _kind == "wolf" else 0.10
				wag_rate = 3.0 if _kind == "wolf" else 5.0
				lift = float(tl["flee"]) - _tail_lift_off
			State.ALERT:
				wag_amp = 0.06
				wag_rate = 1.6
				lift = float(tl["alert"]) - _tail_lift_off
			State.ATTACK:
				wag_amp = 0.30
				wag_rate = 7.0
				lift = float(tl["attack"]) - _tail_lift_off
		if _graze_t > 0.0:
			wag_amp = 0.34
			wag_rate = 6.5
		if gait > 0.05:
			wag_rate += gait * 2.2
			wag_amp = lerpf(wag_amp, 0.26, clampf(gait, 0.0, 1.0))
	_tail_phase += delta * wag_rate
	_tail_lift = lerpf(_tail_lift, lift, clampf(1.0 - exp(-6.0 * delta), 0.0, 1.0))
	for i in _tail_nodes.size():
		var tj := _tail_nodes[i]
		if tj == null or not is_instance_valid(tj):
			continue
		# 链条：越往梢相位越滞后、摆幅越大
		var ph := _tail_phase - float(i) * 0.85
		var amp := wag_amp * (1.0 + 0.35 * float(i))
		tj.rotation.y = sin(ph) * amp
		# 静止下垂（狼/鹿/猪）叠在情绪抬尾之上：根段吃满，往梢逐段递减成一条自然的下垂弧。
		tj.rotation.x = _tail_lift * (1.0 if i == 0 else 0.55) \
				+ _tail_rest * (1.0 if i == 0 else _tail_rest_k)

	# ---- 耳朵：警觉前竖 / 逃跑后压 / 死亡垂下 / 偶尔单只抖一下 ----
	var perk := 0.0
	if dead:
		perk = -0.45
	elif _state == State.ALERT or _state == State.ATTACK:
		perk = 0.20
	elif _state == State.FLEE:
		perk = -0.25
	_ear_perk = lerpf(_ear_perk, perk, clampf(1.0 - exp(-8.0 * delta), 0.0, 1.0))
	if not dead:
		_ear_twitch_cd -= delta
		if _ear_twitch_cd <= 0.0:
			_ear_twitch_cd = randf_range(3.0, 8.0)
			_ear_twitch_k = 1.0
		_ear_twitch_k = maxf(0.0, _ear_twitch_k - delta / 0.22)
	var tw := sin(_ear_twitch_k * PI) * 0.30 if _ear_twitch_k > 0.0 else 0.0
	for i in _ear_nodes.size():
		var ej := _ear_nodes[i]
		if ej == null or not is_instance_valid(ej):
			continue
		var s := _ear_sign[i]
		ej.rotation.x = _ear_perk
		ej.rotation.z = s * (tw if i == 0 else tw * 0.25)

	# ---- 受击白闪：7/s 线性衰减，写进着色器 flash 参数 ----
	if _flash > 0.0:
		_flash = maxf(0.0, _flash - delta * 7.0)
	if absf(_flash - _flash_applied) > 0.004:
		_flash_applied = _flash
		for m in _flash_mats:
			if m != null and is_instance_valid(m):
				(m as ShaderMaterial).set_shader_parameter(&"flash", _flash)
		# 眼睛一起泛白：眼白本来就是白的，真正要动的是瞳孔
		var hot := Color(1.0, 0.96, 0.90)
		if _eye_pupil_mat != null and is_instance_valid(_eye_pupil_mat):
			_eye_pupil_mat.albedo_color = _pupil_col.lerp(hot, _flash * 0.85)
		if _eye_white_mat != null and is_instance_valid(_eye_white_mat):
			_eye_white_mat.albedo_color = _eye_white_col.lerp(hot, _flash * 0.85)

## 落步：脚步声 + 每两步一次尘土。
## 为什么要 _step_cd：相位跨越是「几何事件」，起步那一帧 gait 可能刚好过线，
## 而速度又在一帧内从 0 跳到额定值 —— 不设间隔会在起步时连发两三声。
func _on_step(gait: float) -> void:
	if _state == State.DEAD or _dormant:
		return
	if gait < STEP_GAIT_MIN or _step_cd > 0.0:
		return
	_step_cd = STEP_MIN_GAP
	_step_n += 1
	_sfx("%s_step" % _kind)
	# 每两步扬一次：4.4 m/s 的狼如果一步一片，尘土会连成一条尾巴，像拖着烟
	if gait >= DUST_GAIT_MIN and _step_n % 2 == 0:
		_puff_dust()

## 触发一炮尘土。one_shot 粒子必须用 restart() 而不是 emitting=true：
## 后者对已经播完的一次性发射器不会重新计时，第二次起就静默失效了。
func _puff_dust() -> void:
	if _dormant or _state == State.DEAD:
		return
	if _dust_node == null or not is_instance_valid(_dust_node):
		return
	# local_coords=false 时粒子按「发射那一刻」的世界坐标留在原地，
	# 所以每次都要把发射器挪到当前脚下 —— 建完就不再管位置会永远从出生点冒烟
	_dust_node.global_position = global_position + Vector3(0.0, 0.05, 0.0)
	_dust_node.restart()

# ---------------------------------------------------------------- 状态切换
func _enter_wander(calm: float = 0.0) -> void:
	_state = State.WANDER
	_state_t = 0.0
	_calm_t = calm
	_pick_wander_target()

func _enter_alert() -> void:
	_state = State.ALERT
	_state_t = 0.0
	# 野猪对峙时哼一口气：低通 620 的鼻息比通用低吼更像「这头猪盯上你了」
	_cry("boar_snort")

func _enter_attack() -> void:
	if _state == State.ATTACK:
		return
	_state = State.ATTACK
	_state_t = 0.0
	# 狼进入扑击时嚎一声（1.1s 长音）：这是玩家唯一能提前听到的「它锁定我了」
	_cry("wolf_howl" if _kind == "wolf" else "")

func _enter_flee(from: Vector3) -> void:
	_state = State.FLEE
	_state_t = 0.0
	_threat = from
	_cry()

func _pick_wander_target() -> void:
	# 自愈：_home 是 _ready 时的坐标。若外部（先 add_child 再摆位置）把整只动物
	# 挪走了，_home 会停在原点，动物就会执着地往世界中心走 —— 离太远就重新锚定。
	if global_position.distance_to(_home) > WANDER_R * 2.2:
		_home = global_position
	var a := _rng.randf() * TAU
	# sqrt 让采样点在圆内均匀分布（直接用 randf() 会往圆心堆）
	var r := sqrt(_rng.randf()) * WANDER_R
	var t := Vector3(_home.x + cos(a) * r, _home.y, _home.z + sin(a) * r)
	# 合群：找到 12m 内最近的一只同类，有一定概率把目标点往它那边挪 ——
	# 不是硬跟随（那样会挤成一坨），只是"走着走着就凑近似的一堆"。
	# 狼没有 herd 标记：掠食者各走各的，凑群反而像宠物。
	if bool(_spec.get("herd", false)):
		var mate := _nearest_mate(HERD_R)
		_herd_mate = mate
		if mate != null:
			var md := global_position.distance_to(mate.global_position)
			if md > HERD_FAR:
				# 落单太远：直接朝同伴走（加 1.2m 随机偏移，免得几只叠成一个点）
				t = mate.global_position + Vector3(
						_rng.randf_range(-1.2, 1.2), 0.0, _rng.randf_range(-1.2, 1.2))
			elif md > HERD_JOIN:
				# 看得见同伴但还没凑近：走到「它旁边 2.6m」的位置站住。
				# 只按 35% 混合是拉不动的 —— 随机点仍然以自己家为圆心，
				# 结果就是六只鹿各在各的院子边上晃，永远差十几米。
				var to_self := global_position - mate.global_position
				to_self.y = 0.0
				if to_self.length_squared() < 0.01:
					to_self = Vector3(1.0, 0.0, 0.0)
				t = mate.global_position + to_self.normalized() * HERD_JOIN
			else:
				# 已经在群里了：在同伴周围 2m 内随便挑点。
				# 这里不能再拿「自己家附近的随机点」来混合 —— 家可能离群十几米，
				# 每次混合都会把它拽回家一趟，结果六只鹿永远只是「擦肩而过」。
				t = mate.global_position + Vector3(
						_rng.randf_range(-2.0, 2.0), 0.0, _rng.randf_range(-2.0, 2.0))
	_target = t
	_wander_t = _rng.randf_range(WANDER_MIN, WANDER_MAX)

## 最近的同类（同 kind、活着、在 radius 内）；没有就返回 null
func _nearest_mate(radius: float) -> Node3D:
	var best: Node3D = null
	var best_d := radius * radius
	for n in get_tree().get_nodes_in_group(&"creature"):
		if n == self or not is_instance_valid(n):
			continue
		if n is not Node3D:
			continue
		var other := n as Node3D
		if other.get("_kind") != _kind or other.get("_state") == State.DEAD:
			continue
		var dd := global_position.distance_squared_to(other.global_position)
		if dd < best_d and dd > 0.01:
			best_d = dd
			best = other
	return best

# ---------------------------------------------------------------- 移动
func _move_dir(dir: Vector3, spd: float, delta: float) -> void:
	velocity.x = dir.x * spd
	velocity.z = dir.z * spd
	_face(dir, delta)

## 朝向：本脚本的模型把头和吻部建在 +Z，所以 rotation.y = atan2(dir.x, dir.z)
## 就是「+Z 轴对准 dir」（Godot 的 basis.z 旋转后正好是 (sin y, 0, cos y)）。
func _face(dir: Vector3, delta: float) -> void:
	if dir.length_squared() < 0.0001:
		return
	var want := atan2(dir.x, dir.z)
	rotation.y = lerp_angle(rotation.y, want, clampf(1.0 - exp(-TURN_K * delta), 0.0, 1.0))

## 玩家走到身上时把自己挤开一点。
## 为什么只动自己、绝不写玩家的位置/velocity：两个 CharacterBody3D 互相顶时，
## 被顶进坡里/顶上天的是玩家，这是比穿模严重得多的体验（见文件头「会动的灌木」）。
## 速度给到 velocity 而不是直接改坐标：位移交给 move_and_slide 解算，
## 前方是树/坡时会被自然挡住，不会穿进地形。
func _push_from_player(delta: float) -> void:
	var pl := _get_player()
	if pl == null:
		return
	var d := global_position - pl.global_position
	d.y = 0.0
	var r := float(_spec["capsule_r"]) + PUSH_PAD
	var dist := d.length()
	if dist >= r:
		return
	var dir := d
	if dir.length_squared() < 0.0001:
		# 完全重叠（玩家正中心）：随便挑一边，别归一化出零向量
		dir = Vector3(1.0, 0.0, 0.0)
	dir = dir.normalized()
	# 越有重叠推得越快，但单帧位移硬性夹在 PUSH_MAX_STEP：玩家瞬移/卡进模型时
	# 按实际重叠量给速度会把动物一帧弹到半米外，看起来像闪现
	var need := (r - dist) * PUSH_GAIN
	var cap := PUSH_MAX_STEP / maxf(delta, 0.0001)
	velocity.x += dir.x * minf(need, cap)
	velocity.z += dir.z * minf(need, cap)

## 生物之间的软推挤。物理层互相不碰撞（两个 CharacterBody 互相当静态障碍，
## 撞上就顶死；实测两只鹿可以叠到中心距 0.04 m），改为「谁重叠谁让一点」。
## 这里直接做位置纠正而不是只给速度：速度会和漫游速度抵消（两只鹿可能正朝
## 对方走），实测只加 velocity 时 2 秒仍只分开到 0.15 m。
## 每帧上限 6 cm，只处理「已经重叠」的量，读起来是「挤开」不是「弹开」。
func _push_from_others(_delta: float) -> void:
	for node in get_tree().get_nodes_in_group(&"creature"):
		if node == self or not is_instance_valid(node):
			continue
		if not (node is CharacterBody3D):
			continue
		var other := node as CharacterBody3D
		if int(other.get("_state")) == State.DEAD or bool(other.get("_dormant")):
			continue
		var ospec: Variant = other.get("_spec")
		if typeof(ospec) != TYPE_DICTIONARY:
			continue
		var d := global_position - other.global_position
		d.y = 0.0
		var r := float(_spec["capsule_r"]) + float(ospec["capsule_r"]) + PUSH_OTHER_PAD
		var dist := d.length()
		if dist >= r:
			continue
		var dir: Vector3
		if dist < 0.0001:
			# 完全重合：随机挑一个方向分开。归一化零向量会得到零，永远分不开。
			var a := _rng.randf() * TAU
			dir = Vector3(cos(a), 0.0, sin(a))
		else:
			dir = d / dist
		# 只走「一半重叠」：双方各执行一次，合起来正好补平，不会推过头。
		var step := minf((r - dist) * 0.5, PUSH_OTHER_MAX)
		global_position += dir * step

# ---------------------------------------------------------------- 伤害与死亡
## 外部入口（tools / interactor 的攻击链路）。from 是攻击者位置，决定逃跑方向。
## 受击 = 击退速度 + 硬直 + 对应的 hurt 音效 + 脚下尘土。
## 为什么三者都要：只切状态的话，鹿会「挨打后原速狂奔」、野猪会「挨打后立刻反冲」，
## 玩家读不出这一下到底打中了没有 —— 位移停顿和声音才是命中反馈。
func hurt(amount: float, from: Vector3) -> void:
	if _state == State.DEAD:
		return
	_hp -= amount
	if LIVELY:
		_flash = 1.0
	if _hp <= 0.0:
		_die()
		return
	# 水平背离方向。攻击点与自己完全重合（贴脸命中）时归一化会得到零向量，
	# 用「背对自己朝向」兜底，否则击退会凭空消失。
	var away := global_position - from
	away.y = 0.0
	if away.length_squared() < 0.0001:
		away = -global_transform.basis.z
		away.y = 0.0
		if away.length_squared() < 0.0001:
			away = Vector3(1.0, 0.0, 0.0)
	_knock = away.normalized() * float(_spec.get("knock", 1.6))
	_stun_t = float(_spec.get("stun", 0.25))
	# 挨打打断自己的前摇：已经抬起的前扑/顶撞不再结算，
	# 否则「被打断了还咬中一口」会让这一棍白打，也违背前摇存在的意义。
	_atk_hit_pending = false
	_atk_anim_t = 0.0
	_lunge_left = 0.0
	velocity.x = _knock.x
	velocity.z = _knock.z
	# 先把叫冷压满，再切状态：_enter_flee/_enter_attack 内部也会 _cry()，
	# 不压的话同一口伤会同时响「hurt」和「通用叫声」，像打出了两段伤害。
	_cry_cd = CRY_CD
	_sfx("%s_hurt" % _kind)
	_puff_dust()
	# 鹿只会逃；猪/狼反过来顶回来 —— 挨一棍就只会跑的生物会退化成「会掉肉的木桩」。
	if _kind == "deer":
		_enter_flee(from)
	else:
		_enter_attack()

## 没有 survival 时静默降级：不能因为玩家血条系统没接上就让生物报错停摆。
## 也不在这里播放受击音效 —— 那是 survival / HUD 的反馈，怪物手上没有这份信息。
func _hit_player(pl: Node3D, dmg: float) -> void:
	# 优先走玩家自己的受击入口：它会顺带做击退。玩家不在/没这个方法时
	# 退回 survival.damage，保证「血条系统没接上」也不会让生物停摆。
	if pl != null and pl.has_method("apply_hit"):
		pl.call("apply_hit", dmg, global_position)
		return
	var sv := get_tree().get_first_node_in_group(&"survival")
	if sv != null and sv.has_method("damage"):
		sv.call("damage", dmg, _kind)

func _die() -> void:
	_state = State.DEAD
	_state_t = 0.0
	# 只清竖直速度，保留水平速度：让尸体带着最后一击的惯性滑出去。
	# 直接 velocity = ZERO 会让「被打飞」的尸体在最后一帧急停，读起来像掉帧。
	velocity.y = 0.0
	_stun_t = 0.0
	_knock = Vector3.ZERO
	# 死的时候把自己的前摇和扑击预算一起作废：尸体不该再结算伤害、也不该继续前冲。
	_atk_hit_pending = false
	_lunge_left = 0.0
	# 尸体不再参与物理：否则倒下的过程中还会被玩家顶得滑走
	collision_layer = 0
	collision_mask = 0
	var inv := get_tree().get_first_node_in_group(&"inventory")
	if inv != null and inv.has_method("add"):
		inv.call("add", "meat", int(_spec["meat"]))
		# 兽皮是容器（兽皮袋）的唯一来源：没有皮就做不出能盛水的东西。
		# 用 get() 兜底，将来加不带皮的物种（比如兔子）不用回来改这里。
		var hide := int(_spec.get("hide", 0))
		if hide > 0:
			inv.call("add", "hide", hide)
	_sfx("death")

## 叫声音效。id 与契约第 6 节的清单一致（deer / boar / wolf）。
func _sfx(id: String) -> void:
	var au := get_tree().get_first_node_in_group(&"audio")
	if au != null and au.has_method("play"):
		au.call("play", id, global_position)

## id 缺省时按种类叫。野猪发现玩家时换成鼻息、狼进入扑击时换成长嚎 ——
## 同一只动物反复触发时只有一个音，会听成循环播放的电子音。
func _cry(id: String = "") -> void:
	if _cry_cd > 0.0:
		return
	_cry_cd = CRY_CD
	_sfx(id if id != "" else _kind)

# ---------------------------------------------------------------- 昼夜（影狼）
## 影狼只在夜里出没：t < 0.22 或 t > 0.80。
## 白天不是销毁而是「藏起来」——见 _dormant 的注释。
func _tick_night(delta: float) -> void:
	if _kind != "wolf" or _state == State.DEAD:
		return
	_night_t -= delta
	if _night_t > 0.0:
		return
	_night_t = 0.5
	var dn := get_tree().get_first_node_in_group(&"day_night")
	if dn == null:
		return
	var tv = dn.get("t")
	if tv == null:
		return
	var tt := float(tv)
	var night := tt < 0.22 or tt > 0.80
	if night == (not _dormant):
		return
	_set_dormant(not night)

func _set_dormant(d: bool) -> void:
	_dormant = d
	visible = not d
	# 藏起来时连碰撞一起撤掉：不然玩家会撞到一团看不见的东西
	collision_layer = 0 if d else LAYER
	# 已经放出去的尘土让它们自然消散，但不再继续冒新的（白天藏起来的狼不该留烟）
	if d and _dust_node != null:
		_dust_node.emitting = false
	velocity = Vector3.ZERO

# ================================================================ 外形构建
## 全新建模路线（2026-12-07）：造型全部来自 scripts/ai/creature_model.gd，
## 本文件只负责把交接表写进动画要读的字段；AI / 步态 / 生动细节 / 描边一行不动。
## 关掉 REDO_MODEL 即回到旧路线（GROT / LOFT / GLB / 方块），旧代码原样保留。
const REDO_MODEL := true
const MODEL_V2 := preload("res://scripts/ai/creature_model.gd")

func _build_model_v2() -> bool:
	_flash_mats.clear()
	_lid_open.clear()
	var fspec: Dictionary = DETAIL_TEX.FUR_KINDS.get(_kind, DETAIL_TEX.FUR_KINDS["deer"])
	var m := MODEL_V2.new()
	var rig: Dictionary = m.build(_kind, _visual, {
		"shader": CREATURE_SHADER,
		"tint": _jittered_tint(FUR_VARIANTS[_fur_variant()]),
		"kind_index": KINDS.find(_kind),
		"fur_scale": float(fspec["scale"]),
		"fur_amp": clampf(float(fspec["intensity"]) / 8.0 * 0.18, 0.0, 0.12),
		"amp_front": AMP_FRONT,
	})
	if rig.is_empty():
		return false
	var jn: Dictionary = rig["joints"]
	for k in jn.keys():
		_joints[k] = jn[k]
	_head_joint = rig["head"]
	for n in rig["legs"]:
		_leg_nodes.append(n)
	for v in rig["leg_phase"]:
		_leg_phase.append(float(v))
	for v in rig["leg_sign"]:
		_leg_sign.append(float(v))
	for v in rig["leg_amp"]:
		_leg_amp.append(float(v))
	for n in rig["knees"]:
		_knee_nodes.append(n)
	for v in rig["knee_sign"]:
		_knee_sign.append(float(v))
	for n in rig["tails"]:
		_tail_nodes.append(n)
	for n in rig["ears"]:
		_ear_nodes.append(n)
	for v in rig["ear_sign"]:
		_ear_sign.append(float(v))
	for n in rig["lids"]:
		_lid_nodes.append(n)
	for v in rig["lid_sign"]:
		_lid_sign.append(float(v))
	for v in rig["lid_open"]:
		_lid_open.append(float(v))
	_body_mat = rig["body_mat"]
	_flash_mats = rig["flash_mats"]
	_eye_white_mat = rig["eye_white_mat"]
	_eye_pupil_mat = rig["eye_pupil_mat"]
	_eye_glint_mat = rig["eye_glint_mat"]
	_eye_white_col = rig["eye_white_col"]
	_pupil_col = rig["pupil_col"]
	_outline_k = float(rig["outline_k"])
	_graze_k = float(rig["graze_k"])
	_tail_rest = float(rig["tail_rest"])
	_tail_rest_k = float(rig["tail_rest_k"])
	_tail_lift_off = float(rig["tail_lift_off"])
	return true

## 建视觉 + 碰撞。setup() 早已存好 _kind，这里才真正碰节点树。
func _build() -> void:
	_mat_cache.clear()
	# 关节引用必须先清：_rebuild() 会重建整棵树，旧枢轴这次就要被 free 掉，
	# 不清就等于在新一代腿上握着上一代的悬空指针。
	_clear_joints()
	_visual = Node3D.new()
	_visual.name = "Visual"
	add_child(_visual)
	# 造型路线：全新建模模块（REDO_MODEL）优先；关掉就回到旧路线
	# （REDO_GROT 放样 / REDO_LOFT 放样 / GLB / 方块拼装），四代旧路线原样保留。
	if not (REDO_MODEL and _build_model_v2()):
		if not (REDO_GROT and _build_grot()):
			if not (REDO_LOFT and _build_loft()):
				if not _build_from_glb():
					match _kind:
						"boar":
							_build_boar()
						"wolf":
							_build_wolf()
						_:
							_build_deer()
	_col = CollisionShape3D.new()
	_col.name = "Body"
	var caps := CapsuleShape3D.new()
	caps.radius = float(_spec["capsule_r"])
	caps.height = maxf(float(_spec["capsule_h"]), caps.radius * 2.0)
	_col.shape = caps
	_col.position.y = caps.height * 0.5
	add_child(_col)
	_build_dust()
	_build_outline()
	_built = true

## 生物描边：**已作废，整条通道停用**（WORLD_ART_LANGUAGE_20261204.md §2，2026-12-07 定稿）。
## 任何物体不得有屏幕空间外轮廓线。生物与背景的分离改靠：
##   * 比环境亮一档以上的明度差（§13）
##   * 物体内部 2–3 阶色块（脊深 / 主体 / 腹浅）
##   * 接触阴影落地（§12）
## 历史：这条通道曾与玩家共用 char_outline.gd / OutlinePreset.CHARACTER 反壳，
## 用来解决「深褐野猪踩在暗草地上读成一团色块」。反壳同时是三只生物身上
## 黑色裂缝 / 黑耳 / 鬃毛糊成墨块的放大器，现已连同描边一起移除。
## 保留函数体只为不改动 _build() 的调用点；--char-outline 不再有合法开启值。
func _build_outline() -> void:
	_outline = null

func _rebuild() -> void:
	# 先断引用再销毁节点：顺序反过来会在 remove_child/free 之后短暂持有悬空指针，
	# 若这中间触发了一次 _tick_anim（比如在 _process 里被外部调用）就会崩。
	_clear_joints()
	for n in [_visual, _col, _dust_node]:
		if n != null and is_instance_valid(n):
			remove_child(n)
			n.queue_free()
	_visual = null
	_col = null
	_dust_node = null
	_outline = null
	_build()

## 脚下尘土。只建一个 one_shot 发射器，用 restart() 每次"放一炮"。
## 为什么不常驻 emitting：26 只动物各跑一条持续粒子流，GPU/CPU 都在给"没人看的土"买单；
## 而且常驻发射会跟着动物走，看起来像脚底冒烟而不是踩起来的土。
func _build_dust() -> void:
	var p := CPUParticles3D.new()
	p.name = "Dust"
	p.one_shot = true
	p.emitting = false
	p.amount = DUST_AMOUNT
	p.lifetime = DUST_LIFE
	# explosiveness=1：所有粒子同一瞬间迸出。均匀分布会变成"持续的沙尘",
	# 而脚步声是"啪"一下，尘土也该是一团同时起、同时散。
	p.explosiveness = 1.0
	# local_coords=false：粒子留在世界里。动物跑开时尘土应该留在原地，
	# 否则尘土会像贴在脚边的一块贴纸跟着一起走。
	p.local_coords = false
	p.direction = Vector3(0.0, 1.0, 0.0)
	p.spread = 65.0
	p.initial_velocity_min = 0.5
	p.initial_velocity_max = 1.2
	p.gravity = Vector3(0.0, -2.0, 0.0)
	p.scale_amount_min = 0.6
	p.scale_amount_max = 1.1
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.12
	var quad := QuadMesh.new()
	quad.size = Vector2(0.12, 0.12)
	# unshaded + alpha：尘土不反光、被太阳照亮会变成一枚小白牌；半透明才像土
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(0.74, 0.68, 0.56, 0.40)
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	quad.material = m
	p.mesh = quad
	# 阴影关掉：8 片半透明小面片投影到地上是一团抖动的脏斑，还白吃一次阴影渲染
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(p)
	_dust_node = p

# ================================================================ 程序化放样外形（2026-12-06 重做）
## 重做开关：true = 圆润放样外形（三物种各一套参数）；false = 回到 GLB / 旧方块拼装。
## 两条路线产出同一套关节协议（_leg_nodes / _knee_nodes / _head_joint / _tail_nodes /
## _ear_nodes），所以步态、尾巴、耳朵、眨眼、受击白闪的动画代码一行都不用改。
const REDO_LOFT := true

# ---- 打磨轮开关（2026-12-06 第二轮）----------------------------------------
## 每一项独立，置 false 即回到上一轮观感（一键回退）。
const REDO_GLINT := true       ## P1 眼睛高光：瞳孔上再贴一顶小白球冠（眼睛有神）
const REDO_WOLF_SHAPE := true  ## P2 狼：深胸腔 + 收腰 + 粗颈（上一轮偏「灰狗」）
const REDO_DEER_NECK := true   ## P3 鹿颈收细：头颈占比往 10% 压，造型更优雅
const REDO_WOLF_TIP := true    ## P4 狼尾白尖 + 背鞍柔边（走着色器 part=2）

# ---- 站姿与轮廓开关（2026-12-06 第三轮 · 阶段 1）---------------------------
## true = 站姿带解剖角度：后腿「飞节后折」、前腿微倾、颈成弧线、脊线带弧、尾巴垂下、
##        头略低并带一点偏转、四脚前后错开。
## false = 回到上一轮观感（四条竖直平行圆柱腿 + 直颈直背 + 水平尾）。
## STANCE 表里每个键缺省都是 0，所以关掉开关就是逐项归零，不需要另一套参数。
const REDO_STANCE := true

# ---- 造型体块开关（2026-12-06 第三轮 · 阶段 2）---------------------------
## true = 腿从「等粗圆柱」改成「上粗下细的锥 + 肩胛/臀体块」，下段做成骨头 + 关节鼓包，
##        躯干加胸深与收腹。
## false = 回到上一轮的等粗腿与原躯干环。MASS 表里每个键缺省都是 0 / 1，关掉即回退。
const REDO_MASS := true

# ---- 走跑动画开关（2026-12-06 第三轮 · 阶段 3）---------------------------
## true = 摆腿从纯正弦钟摆换成「支撑相匀速蹬地 + 摆动相缓入缓出抬腿」的步态波形，
##        躯干加俯仰、头颈做滞后跟随、待机加重心转移。
## false = 回到上一轮的纯正弦摆腿与原起伏。
const REDO_GAIT := true
## 支撑相（脚踩在地上往后蹬）占一个步态循环的比例：走 / 跑两档，按速度插值。
## 0.5 = 纯正弦钟摆（上一轮）。走 0.64：脚大多在地上；跑 0.42：对角两对腿之间出现
## 「四脚腾空」的一小段 —— 真动物跑起来腿不会前后对称地晃，脚在地上的时间比空中短。
const GAIT_DUTY_WALK := 0.64
const GAIT_DUTY_RUN := 0.42
## 跑动时躯干的俯仰（弧度）。绕脚底转，前后蹄会因此上下各动约 5 mm，可接受。
const PITCH_AMP := 0.016
## 待机重心转移：横向位移（米）与侧倾（弧度）。相位是呼吸的一半频，慢到读成「站着歇」。
const SWAY_AMP := 0.006
const ROLL_AMP := 0.010
## 头颈跟随：头相对躯干的反向俯仰（弧度），相位比躯干起伏滞后 0.9 rad。
## 身体起伏时头「稳住」而不是跟着一起颠 —— 这是跟随，不是点头。
const HEAD_FOLLOW := 0.040

## 上眼睑是一顶贴着眼球球面的球冠（从极点到 78°），绕头的 Z 轴转：
##   睁眼 LID_OPEN  = 极点往内收 16° → 球冠下沿落在眼球上沿，只压住可见眼白的上 1/4；
##   闭眼 LID_SHUT  = 极点转到正对外侧 → 78° 的球冠把露在头外的那 57° 全盖住。
## 球冠半径 = 眼球 × 1.10（要盖住略微凸出的瞳孔）。
const LID_OPEN := 0.28
## 闭眼时上眼睑的极点角度（弧度）：正对外侧。
const LID_SHUT := -1.5708
## 摆动相膝关节的最大屈曲（弧度）。两段腿和单段腿的差别就在这一条。
const KNEE_FLEX := 1.15

## 三物种的毛色基准（写进放样件的顶点色）。数值取自三件 GLB 的主色，
## 保证放样路线和 GLB 路线在同一套光照下毛色一致。
## 狼在 2026-12-06 压深了一档：改平涂之后整只按「正对主光」受光，
## 原来的浅灰在亮草地上和地面糊在一起（真实场景 7 m 外分不清狼和草）。
const FUR_BASE := {
	"deer": Color(0.262, 0.158, 0.070),
	"boar": Color(0.190, 0.122, 0.058),
	"wolf": Color(0.235, 0.258, 0.290),
}

## 三物种放样参数（米）。坐标系：+Z 朝头、+Y 向上、脚底 y=0。
##   scale    整只等比缩放（让外形落在 GLB 那一档尺寸上，碰撞胶囊与攻击距离不用改）
##   torso    躯干环 [z, 半宽x, 上半高, 下半深, 中心y]（沿 +Z 放样）
##   neck_*   颈：枢轴位置 / 前倾角(弧度) / 长度 / (根半宽, 根半深, 梢半径)
##   head_*   头：头框俯仰角(弧度，正=吻端下压) / 头环（同躯干格式）
##   ear_*    耳：枢轴 / 长度 / 半宽 / 外倾角(弧度)
##   leg_*    腿：前/后髋位置 / 上段长 / 下段长 / 上段半径 / 下段半径 / 蹄半径
##   tail_*   尾：枢轴 / 段数 / 每段长 / 根半径
##   eye_*    眼：位置 / 半径
##   graze_k  啃草低头的倍率（长颈物种要压得比野猪多）
const LOFT := {
	"deer": {
		"scale": 0.72,
		"torso": [
			[-0.44, 0.078, 0.066, 0.082, 0.800],
			[-0.38, 0.155, 0.137, 0.170, 0.800],
			[-0.24, 0.198, 0.166, 0.222, 0.790],
			[-0.04, 0.207, 0.166, 0.237, 0.780],
			[0.16, 0.203, 0.170, 0.254, 0.790],
			[0.33, 0.185, 0.164, 0.235, 0.810],
			[0.42, 0.129, 0.126, 0.165, 0.830],
			[0.46, 0.056, 0.055, 0.070, 0.840],
		],
		"neck_at": Vector3(0.0, 0.870, 0.340),
		# 阶段 1 配套：颈略长 + 略直立。弧线会把头压低，颈不变长的话整只比 GLB 矮 12%，
		# 超出「包围盒差距 ≤10%」的约定；这两项把高度补回来，同时颈线更舒展。
		"neck_tilt": 0.78, "neck_len": 0.366,
		"neck_r": Vector3(0.112, 0.108, 0.068),
		# P3 打磨：颈收细一圈（根半径 -12%，梢半径 -6%）。鹿的优雅全在颈线上，
		# 上一轮的颈和头几乎一样粗，侧面看像「头直接坐在躯干上」。
		"neck_r_alt": Vector3(0.098, 0.096, 0.064),
		"head_tilt": 0.16, "head_scale": 1.15,
		"head": [
			[-0.10, 0.045, 0.045, 0.045, 0.000],
			[-0.04, 0.085, 0.080, 0.085, 0.000],
			[0.04, 0.090, 0.085, 0.090, -0.005],
			[0.11, 0.070, 0.065, 0.075, -0.015],
			[0.17, 0.050, 0.045, 0.055, -0.025],
			[0.20, 0.035, 0.030, 0.040, -0.030],
		],
		"nose_at": Vector3(0.0, -0.024, 0.204), "nose_r": Vector3(0.030, 0.026, 0.022),
		"ear_at": Vector3(0.072, 0.048, -0.045),
		"ear_len": 0.150, "ear_w": 0.048, "ear_out": 0.55,
		"horn": "antler",
		"leg_f": Vector3(0.105, 0.700, 0.280), "leg_b": Vector3(0.115, 0.700, -0.290),
		"leg_up": 0.310, "leg_dn": 0.360, "leg_ru": 0.068, "leg_rd": 0.042,
		"hoof_r": Vector3(0.044, 0.048, 0.044),
		"tail_at": Vector3(0.0, 0.870, -0.410),
		"tail_n": 1, "tail_len": 0.150, "tail_r": 0.036,
		"eye_at": Vector3(0.072, 0.010, 0.052), "eye_r": Vector3(0.024, 0.028, 0.024),
		"graze_k": 1.8,
	},
	"boar": {
		"scale": 0.74,
		"torso": [
			[-0.46, 0.080, 0.069, 0.080, 0.500],
			[-0.40, 0.175, 0.154, 0.164, 0.490],
			[-0.22, 0.217, 0.186, 0.207, 0.480],
			[0.00, 0.228, 0.196, 0.217, 0.480],
			[0.20, 0.217, 0.201, 0.212, 0.490],
			[0.34, 0.186, 0.186, 0.186, 0.500],
			[0.43, 0.127, 0.133, 0.133, 0.510],
			[0.47, 0.053, 0.058, 0.058, 0.515],
		],
		"neck_at": Vector3(0.0, 0.500, 0.360),
		"neck_tilt": 0.22, "neck_len": 0.120,
		"neck_r": Vector3(0.175, 0.165, 0.160),
		"head_tilt": 0.20, "head_scale": 0.88,
		"head": [
			[-0.10, 0.130, 0.125, 0.125, 0.000],
			[0.02, 0.160, 0.145, 0.145, 0.000],
			[0.13, 0.125, 0.115, 0.120, -0.015],
			[0.23, 0.085, 0.080, 0.085, -0.035],
			[0.30, 0.064, 0.056, 0.062, -0.045],
			[0.335, 0.046, 0.040, 0.046, -0.048],
		],
		"nose_at": Vector3(0.0, -0.046, 0.336), "nose_r": Vector3(0.040, 0.030, 0.020),
		"ear_at": Vector3(0.105, 0.120, -0.030),
		"ear_len": 0.100, "ear_w": 0.046, "ear_out": 0.45, "ear_point": 0.35,
		"horn": "tusk",
		"leg_f": Vector3(0.124, 0.420, 0.270), "leg_b": Vector3(0.124, 0.420, -0.270),
		"leg_up": 0.180, "leg_dn": 0.210, "leg_ru": 0.075, "leg_rd": 0.051,
		"hoof_r": Vector3(0.048, 0.052, 0.048),
		"tail_at": Vector3(0.0, 0.560, -0.440),
		"tail_n": 1, "tail_len": 0.130, "tail_r": 0.020,
		"eye_at": Vector3(0.118, 0.028, 0.095), "eye_r": Vector3(0.024, 0.028, 0.024),
		"graze_k": 1.0,
	},
	"wolf": {
		"scale": 0.765,
		"torso": [
			[-0.50, 0.068, 0.061, 0.068, 0.600],
			[-0.44, 0.135, 0.118, 0.129, 0.600],
			[-0.28, 0.163, 0.141, 0.146, 0.595],
			[-0.08, 0.169, 0.146, 0.152, 0.590],
			[0.12, 0.186, 0.169, 0.197, 0.600],
			[0.32, 0.191, 0.180, 0.213, 0.610],
			[0.44, 0.157, 0.157, 0.180, 0.625],
			[0.50, 0.078, 0.078, 0.090, 0.635],
		],
		"neck_at": Vector3(0.0, 0.680, 0.400),
		"neck_tilt": 0.95, "neck_len": 0.250,
		"neck_r": Vector3(0.118, 0.122, 0.082),
		# P2 打磨：颈加粗成「鬃毛领」（根半径 +14%）。狼的颈应该和胸腔连成一坨，
		# 上一轮细颈让它读成灰狗。
		"neck_r_alt": Vector3(0.134, 0.142, 0.092),
		# P2 打磨：深胸腔 + 收腰。背线（中心y + 上半高）刻意保持原样，
		# 只动腹线（中心y - 下半深）：腰腹上提 5.8 cm、胸深下探 3.0 cm，
		# 侧面剪影从「一根香肠」变成「前重后轻的楔形」。
		"torso_alt": [
			[-0.50, 0.068, 0.061, 0.068, 0.600],
			[-0.44, 0.135, 0.118, 0.129, 0.600],
			[-0.28, 0.160, 0.140, 0.140, 0.600],
			[-0.08, 0.146, 0.128, 0.116, 0.612],
			[0.04, 0.160, 0.146, 0.150, 0.606],
			[0.14, 0.186, 0.170, 0.205, 0.600],
			[0.32, 0.196, 0.182, 0.238, 0.605],
			[0.44, 0.160, 0.158, 0.196, 0.622],
			[0.50, 0.080, 0.078, 0.092, 0.635],
		],
		# P4：尾梢白尖（最后一节尾巴走着色器 part=2）
		"tail_tip": true,
		"head_tilt": 0.12, "head_scale": 1.12,
		"head": [
			[-0.10, 0.055, 0.055, 0.055, 0.000],
			[-0.03, 0.095, 0.090, 0.090, 0.000],
			[0.06, 0.095, 0.090, 0.085, -0.005],
			[0.14, 0.066, 0.060, 0.060, -0.020],
			[0.22, 0.046, 0.042, 0.045, -0.030],
			[0.28, 0.032, 0.030, 0.032, -0.035],
		],
		"nose_at": Vector3(0.0, -0.032, 0.282), "nose_r": Vector3(0.026, 0.022, 0.018),
		"ear_at": Vector3(0.062, 0.072, -0.020),
		"ear_len": 0.115, "ear_w": 0.040, "ear_out": 0.30, "ear_point": 1.0,
		# P2 打磨：耳加宽、略短 —— 狼的耳是「小三角」，不是狗那种长尖耳
		"ear_len_alt": 0.104, "ear_w_alt": 0.047,
		"horn": "",
		"leg_f": Vector3(0.099, 0.520, 0.320), "leg_b": Vector3(0.090, 0.520, -0.320),
		"leg_up": 0.220, "leg_dn": 0.270, "leg_ru": 0.066, "leg_rd": 0.043,
		# P2 打磨：腿加粗（上段 +15%、下段 +21%）+ 爪加大。细长腿是「灰狗」观感的第一来源。
		# 阶段 2 把下段中段收细成掌骨（×0.70），这里再补回 12% 抵消，别又变回细腿。
		"leg_ru_alt": 0.076, "leg_rd_alt": 0.058,
		"hoof_r": Vector3(0.043, 0.050, 0.043),
		"hoof_r_alt": Vector3(0.050, 0.056, 0.050),
		"tail_at": Vector3(0.0, 0.640, -0.470),
		"tail_n": 3, "tail_len": 0.150, "tail_r": 0.050,
		# P2 打磨：尾加粗（蓬松）+ 略短，并且静止时**下垂**（tail_rest，弧度，负=下垂）。
		# 狗的尾巴平举，狼的尾巴垂着 —— 这一条比什么花纹都管用。
		"tail_len_alt": 0.135, "tail_r_alt": 0.062,
		"tail_rest": -0.42,
		"eye_at": Vector3(0.070, 0.016, 0.080), "eye_r": Vector3(0.024, 0.028, 0.024),
		"graze_k": 1.0,
	},
}

## 静止站姿的「解剖角度」表（米 / 弧度，未缩放的根空间；+z = 朝头）。
## 上一轮四条腿是四根竖直平行的圆柱、背颈尾全是直线、左右完全对称 —— 那是标本，不是动物。
## 这里每一项都**烘进顶点**（或写进静止姿态），枢轴保持零旋转，
## 所以 _tick_anim 的摆腿仍是「绕髋/膝的相对旋转」，动画代码一行不用改。
##   f_uz / f_dz  前腿：腕关节相对髋的前后偏移 / 蹄相对腕关节的偏移
##   b_uz / b_dz  后腿：飞节相对髋的偏移（负 = 往后折）/ 蹄相对飞节的偏移（正 = 小腿前收）
##   stag         四条腿的前后错位 [前左, 前右, 后左, 后右]（打破「四脚一条线」）
##   neck_arc     颈梢相对颈根的弧形前探量（颈从直线变弧线，头随之略低）
##   head_yaw     头相对身体的静止偏转（一点偏转就没有「标本感」）
##   back_arc     躯干中段的脊线弧度（负 = 塌腰，正 = 拱背；野猪的拱背是它的身份证）
##   tail_rest    尾巴的静止下垂角（负 = 垂下）。狼不写这一项，继续用 P2 的 tail_rest。
##   tail_k       多段尾巴往后每一节继续下垂的比例（越大越卷）
const STANCE := {
	"deer": {
		"f_uz": 0.030, "f_dz": -0.012,
		"b_uz": -0.085, "b_dz": 0.070,
		"stag": [0.034, -0.038, -0.036, 0.040],
		"neck_arc": 0.066, "head_yaw": 0.08,
		"back_arc": -0.018,
		"tail_rest": -0.82, "tail_k": 0.35,
	},
	"boar": {
		"f_uz": 0.020, "f_dz": -0.008,
		"b_uz": -0.058, "b_dz": 0.048,
		"stag": [0.026, -0.030, -0.028, 0.032],
		"neck_arc": 0.028, "head_yaw": 0.06,
		"back_arc": 0.018,
		"tail_rest": -0.85, "tail_k": 0.35,
	},
	"wolf": {
		"f_uz": 0.024, "f_dz": -0.010,
		"b_uz": -0.075, "b_dz": 0.062,
		"stag": [0.030, -0.034, -0.032, 0.036],
		"neck_arc": 0.068, "head_yaw": 0.09,
		"back_arc": -0.014,
		"tail_k": 0.75,
	},
}

## 造型体块表（阶段 2，未缩放的根空间）。
##   f_top / b_top    前/后腿上段顶端的半径倍率（1 = 不加粗）
##   f_bulge / b_bulge 前腿把肌肉鼓在**前**（肩胛）、后腿鼓在**后**（臀）的比例
##   chest_z / chest  胸深：在这个 z 附近把腹线往下探多少（米）
##   flank_z / flank  收腹：在这个 z 附近把腹线往上提多少（米）
const MASS := {
	"deer": {
		"f_top": 1.10, "f_bulge": 0.20,
		"b_top": 1.18, "b_bulge": 0.30,
		"chest_z": 0.28, "chest": 0.030,
		"flank_z": -0.24, "flank": 0.045,
	},
	"boar": {
		"f_top": 1.06, "f_bulge": 0.18,
		"b_top": 1.06, "b_bulge": 0.26,
		"chest_z": 0.25, "chest": 0.018,
		"flank_z": -0.25, "flank": 0.022,
	},
	"wolf": {
		"f_top": 1.08, "f_bulge": 0.18,
		"b_top": 1.12, "b_bulge": 0.28,
		"chest_z": 0.26, "chest": 0.020,
		"flank_z": -0.20, "flank": 0.030,
	},
}

# ---- 饥荒式比例（2026-12-06）-----------------------------------------------
## true = 头大 / 腿细 / 眼大。饥荒的动物不是写实比例，是「大头细腿」的剪影：
## 头身比一眼可辨、腿像四根火柴，眼睛大到能看清瞳孔。
## false = 回到改前比例（DS_PROP 里每个键缺省都是 1）。
const REDO_DS := true
##   head  头框缩放倍率（眼/耳/角/鼻都是头框的子节点，一起放大）
##   leg   腿的上/下段半径倍率（只改粗细，不改长度 —— 步态与腿长无关，不会动）
##   eye   眼球半径倍率（瞳孔/高光/眼睑都按眼球半径推算，一起放大）
const DS_PROP := {
	"deer": {"head": 1.20, "leg": 0.88, "eye": 1.30},
	"boar": {"head": 1.10, "leg": 0.92, "eye": 1.34},
	"wolf": {"head": 1.18, "leg": 0.90, "eye": 1.30},
}

## 放样路线新增的运行时状态
var _knee_nodes: Array[Node3D] = []
## 膝的折叠方向：前腿的腕关节向后折（+1），后腿的飞节向前折（-1）。
var _knee_sign: Array[float] = []
## 上眼睑枢轴：绕头的 Z 轴转，睁眼 LID_OPEN → 闭眼 LID_SHUT。
var _lid_nodes: Array[Node3D] = []
var _lid_sign: Array[float] = []
## 眼睛材质：受击白闪要连眼睛一起泛白（眼白本来就是白的，要动的是瞳孔）。
var _eye_white_mat: StandardMaterial3D = null
var _eye_pupil_mat: StandardMaterial3D = null
## 眼睛高光（P1）：纯白无光照，不吃白闪 —— 白闪时瞳孔自己就泛白，高光自然消失。
var _eye_glint_mat: StandardMaterial3D = null
var _pupil_col := Color(0.07, 0.06, 0.05)
var _eye_white_col := Color(0.96, 0.94, 0.88)
## 头/颈枢轴的静止俯仰。放样路线的颈是斜的，但倾角**烘在顶点里**、枢轴保持零旋转，
## 所以这里恒为 0；保留字段只是为了让「枢轴零旋转」这件事有个显式的落点。
var _head_rest_x := 0.0
## 啃草低头的倍率（长颈物种要压得更多）。
var _graze_k := 1.0
## 所有要吃 flash 参数的材质（身体 + 蹄/角/鼻等纯色件）。
var _flash_mats: Array = []
## 整只的等比缩放（放样路线用）；描边线宽要按它的倒数补回去。
var _outline_k := 1.0
## 尾巴的静止下垂（弧度，负 = 梢部下垂）。只有放样路线的狼会置非 0 值；
## GLB 路线与其它物种恒为 0，动画代码不用分支。
var _tail_rest := 0.0
## 多段尾巴往后每一节继续下垂的比例（根节恒为 1）。
var _tail_rest_k := 0.35
## 情绪抬尾（TAIL_LIFT）的补偿量：站姿轮把尾巴的静止角改了，
## 警觉/逃跑/攻击那几个「按水平尾巴调出来的角度」要减掉这个偏移，才能落在原来的绝对角度上。
var _tail_lift_off := 0.0


## 建整只放样外形。返回 false 表示参数缺失，调用方退回 GLB / 旧拼装。
func _build_loft() -> bool:
	if not LOFT.has(_kind):
		return false
	var P: Dictionary = LOFT[_kind]
	var fur: Color = FUR_BASE.get(_kind, FUR_BASE["deer"])
	var white := Color(1.0, 1.0, 1.0)
	# 站姿轮（阶段 1）的参数表：开关关掉就是空表，所有偏移自动归零。
	var S: Dictionary = {}
	if REDO_STANCE:
		S = STANCE.get(_kind, {})
	# 造型体块（阶段 2）的参数表：开关关掉同样归零（倍率缺省 1、深度缺省 0）。
	var M: Dictionary = {}
	if REDO_MASS:
		M = MASS.get(_kind, {})
	# 饥荒式比例（头大/腿细/眼大）：开关关掉就是三个 1.0。
	var D: Dictionary = {}
	if REDO_DS:
		D = DS_PROP.get(_kind, {})
	var ds_head := float(D.get("head", 1.0))
	var ds_leg := float(D.get("leg", 1.0))
	var ds_eye := float(D.get("eye", 1.0))
	_flash_mats.clear()
	_loft_material()
	var root := Node3D.new()
	root.name = "Loft"
	# 整只等比缩放，落在 GLB 那一档尺寸上（碰撞胶囊 / 攻击距离 / 镜头都不用改）。
	# 缩放只作用在节点上，花纹坐标一律按**未缩放的根空间**算，所以要除回去。
	var k := float(P.get("scale", 1.0))
	root.scale = Vector3(k, k, k)
	_visual.add_child(root)
	_graze_k = float(P.get("graze_k", 1.0))
	_outline_k = k

	# ---- 躯干 ----
	# P2：狼用「深胸 + 收腰」那一套环（torso_alt），其余物种只有一套。
	var torso_rings: Array = P["torso"]
	if REDO_WOLF_SHAPE and P.has("torso_alt"):
		torso_rings = P["torso_alt"]
	# 阶段 1：脊线带一点弧度（两端不动，只抬/压中段）。
	torso_rings = _torso_arc(torso_rings, float(S.get("back_arc", 0.0)))
	# 阶段 2：胸深 + 收腹（只动腹线，背线不变）。
	torso_rings = _torso_mass(torso_rings, float(M.get("chest_z", 0.0)),
			float(M.get("chest", 0.0)), float(M.get("flank_z", 0.0)), float(M.get("flank", 0.0)))
	_loft_add(root, _loft_z(torso_rings, 16, true, true, Transform3D.IDENTITY, fur), "Body", 0)

	# ---- 颈（枢轴 = head 关节）→ 头框 → 头 ----
	# 颈的倾斜**烘进顶点**：枢轴本身保持零旋转，_tick_anim 写 rotation.x 时
	# 才是「相对静止姿态」的抬头/低头，不会把颈的静止倾角抹掉。
	var neck := _pivot(root, "head", P["neck_at"])
	var nl := float(P["neck_len"])
	# P2/P3：颈半径的打磨值（狼加粗成鬃领、鹿收细），两个开关各管各的物种。
	var nr: Vector3 = P["neck_r"]
	if P.has("neck_r_alt") and ((_kind == "wolf" and REDO_WOLF_SHAPE) \
			or (_kind == "deer" and REDO_DEER_NECK)):
		nr = P["neck_r_alt"]
	var neck_rings := [
		[-0.10, nr.x, nr.y, nr.y, 0.0],
		[nl * 0.30, lerpf(nr.x, nr.z, 0.30), lerpf(nr.y, nr.z, 0.30), lerpf(nr.y, nr.z, 0.30), 0.0],
		[nl * 0.68, lerpf(nr.x, nr.z, 0.68), lerpf(nr.y, nr.z, 0.68), lerpf(nr.y, nr.z, 0.68), 0.0],
		[nl, nr.z, nr.z, nr.z, 0.0],
	]
	# 阶段 1：颈从直线变成弧线 —— 环心按 t² 往前探（根部与轴相切，越往梢弯得越多）。
	# 局部 +Z 在倾斜后是「朝前偏下」，所以这一项同时把头放低了一点。
	var n_arc := float(S.get("neck_arc", 0.0))
	if n_arc > 0.0:
		for ri in neck_rings.size():
			var rr: Array = neck_rings[ri]
			var t := clampf(float(rr[0]) / maxf(nl, 0.0001), 0.0, 1.0)
			rr[4] = n_arc * t * t
	var neck_xf := Transform3D(Basis(Vector3.RIGHT, float(P["neck_tilt"])), Vector3.ZERO)
	_loft_add(neck, _loft_y(neck_rings, 12, true, true, neck_xf, fur), "Neck", 0)

	# 头框挂在颈梢：位置要沿**斜着的颈**走（枢轴零旋转，所以这里自己算一次倾斜）
	var hf := Node3D.new()
	hf.name = "HeadFrame"
	hf.position = neck_xf * Vector3(0.0, nl, n_arc)
	# 阶段 1：头带一点静止偏转（yaw）。头框不是枢轴，动画不写它的 rotation.y。
	hf.rotation = Vector3(float(P["head_tilt"]), float(S.get("head_yaw", 0.0)), 0.0)
	# 卡通比例：头比真实比例大一圈（眼/耳/角/鼻都是头框的子节点，一起放大）
	var hs := float(P.get("head_scale", 1.0)) * ds_head
	hf.scale = Vector3(hs, hs, hs)
	neck.add_child(hf)
	_loft_add(hf, _loft_z(P["head"], 14, true, true, Transform3D.IDENTITY, fur), "HeadMesh", 1)
	# 鼻头：深色小团，给吻端一个收口
	_loft_ball(hf, P["nose_at"], P["nose_r"], 8, "Nose", _loft_flat_mat(Color(0.13, 0.11, 0.10)), white)

	# ---- 耳朵：外倾角同样烘进顶点，枢轴零旋转（动画写 rotation.z / rotation.x）----
	var ear_at: Vector3 = P["ear_at"]
	# P2：狼的耳/腿/尾用打磨值（*_alt），其余物种没有这些键、直接回原值。
	var use_alt := REDO_WOLF_SHAPE and _kind == "wolf"
	var el := _loft_num("ear_len", use_alt)
	var ew := _loft_num("ear_w", use_alt)
	# 耳尖的尖度：0 = 圆润的叶形（鹿/猪），1 = 尖耳（狼）
	var ep_k := float(P.get("ear_point", 0.0))
	for s in [1.0, -1.0]:
		var tag := "L" if s > 0.0 else "R"
		var ep := _pivot(hf, "ear_" + tag.to_lower(), ear_at * Vector3(s, 1.0, 1.0))
		var e_rings := [
			[-0.020, ew * 0.45, ew * 0.20, ew * 0.20, 0.0],
			[el * 0.28, ew * 0.92, ew * 0.28, ew * 0.28, 0.0],
			[el * 0.60, ew * lerpf(0.80, 0.56, ep_k), ew * lerpf(0.26, 0.20, ep_k),
					ew * lerpf(0.26, 0.20, ep_k), 0.0],
			[el * 0.88, ew * lerpf(0.36, 0.22, ep_k), ew * lerpf(0.16, 0.12, ep_k),
					ew * lerpf(0.16, 0.12, ep_k), 0.0],
			[el, ew * 0.06, ew * 0.05, ew * 0.05, 0.0],
		]
		# 绕 +Z 转：+Y 倒向 -x；左耳（s=+1）要往外（+x）倒，所以角度取负
		var e_xf := Transform3D(Basis(Vector3.BACK, -s * float(P["ear_out"])), Vector3.ZERO)
		_loft_add(ep, _loft_y(e_rings, 8, true, true, e_xf, fur), "EarMesh" + tag, 0)
		_ear_nodes.append(ep)
		_ear_sign.append(s)

	# ---- 角 / 獠牙 ----
	var horn: String = P.get("horn", "")
	if horn == "antler":
		var hm := _loft_flat_mat(Color(0.62, 0.55, 0.42))
		for s in [1.0, -1.0]:
			var tag := "L" if s > 0.0 else "R"
			var base := Vector3(0.045 * s, 0.068, -0.020)
			var tip := base + Vector3(0.105 * s, 0.250, -0.070)
			_loft_rod(hf, base, tip, 0.020, 0.008, 6, "Antler" + tag, hm, white)
			var m1 := base.lerp(tip, 0.45)
			_loft_rod(hf, m1, m1 + Vector3(0.012 * s, 0.105, 0.075), 0.014, 0.006, 6,
					"AntlerTine1" + tag, hm, white)
			var m2 := base.lerp(tip, 0.72)
			_loft_rod(hf, m2, m2 + Vector3(0.045 * s, 0.075, 0.050), 0.012, 0.005, 6,
					"AntlerTine2" + tag, hm, white)
	elif horn == "tusk":
		var tm := _loft_flat_mat(Color(0.66, 0.62, 0.52))
		for s in [1.0, -1.0]:
			var tag := "L" if s > 0.0 else "R"
			var base := Vector3(0.060 * s, -0.075, 0.285)
			_loft_rod(hf, base, base + Vector3(0.032 * s, 0.062, 0.022), 0.016, 0.006, 6,
					"Tusk" + tag, tm, white)

	# ---- 眼睛：实体眼球 + 瞳孔 + 可下拉的上眼睑 ----
	_eye_white_mat = _loft_eye_mat(_eye_white_col)
	_eye_pupil_mat = _loft_eye_mat(_pupil_col)
	if REDO_GLINT:
		_eye_glint_mat = _loft_eye_mat(Color(1.0, 1.0, 1.0))
	var eye_at: Vector3 = P["eye_at"]
	var er: Vector3 = (P["eye_r"] as Vector3) * ds_eye
	for s in [1.0, -1.0]:
		var tag := "L" if s > 0.0 else "R"
		var ec := eye_at * Vector3(s, 1.0, 1.0)
		_loft_ball(hf, ec, er, 10, "EyeWhite" + tag, _eye_white_mat, white)
		# 瞳孔：贴在眼白上的一顶球冠（半径只高出 0.7 mm），极轴朝「外侧略偏前」，
		# 半角 30° —— 占露在头外那 57° 眼白的约一半，边缘是一条干净的圆弧。
		var pdir := Vector3(0.965 * s, -0.035, 0.260).normalized()
		var pup := _loft_cap(hf, ec, er, pdir, deg_to_rad(30.0), 1.03, 10,
				"EyePupil" + tag, _eye_pupil_mat, white)
		pup.set_meta(&"no_outline", true)
		# 高光（P1）：瞳孔上一顶小白球冠。极轴 = 瞳孔轴往「上方偏前」挪约 13°，
		# 半角 11° —— 整颗高光都落在瞳孔（半角 30°）里、离瞳孔边缘还有 6° 余量，
		# 上沿离眼睑下缘也有余量，睁眼时不会被切掉一半。
		# k 比瞳孔再高一点（1.055），否则会被瞳孔球冠盖住。
		if REDO_GLINT:
			var gdir := (pdir + Vector3(0.0, 0.22, 0.080)).normalized()
			var gl := _loft_cap(hf, ec, er, gdir, deg_to_rad(11.0), 1.055, 8,
					"EyeGlint" + tag, _eye_glint_mat, white)
			gl.set_meta(&"no_outline", true)
		# 上眼睑：一顶**贴着眼球球面**的球冠（从极点到 78°），枢轴在眼球中心，
		# 绕头的 Z 轴转。睁眼时极点略往内收，只压住眼白上沿；闭眼时极点转到正对外侧，
		# 整只眼被盖住（角度见 LID_OPEN / LID_SHUT）。
		# 为什么不用「把半椭球压扁」：压扁出来的形状在眼球上半部比眼球还宽，
		# 远看是一块戳在头顶的平板。球冠则永远贴着眼球表面。
		var lp := Node3D.new()
		lp.name = "Lid" + tag
		lp.position = ec
		hf.add_child(lp)
		var lr := er * 1.10
		var lid_rings: Array = []
		for a_deg in [78.0, 62.0, 46.0, 30.0, 15.0]:
			var ar := deg_to_rad(a_deg)
			lid_rings.append([lr.y * cos(ar), lr.x * sin(ar), lr.z * sin(ar),
					lr.z * sin(ar), 0.0])
		lid_rings.append([lr.y, 0.0006, 0.0006, 0.0006, 0.0])
		_loft_add(lp, _loft_y(lid_rings, 10, false, true, Transform3D.IDENTITY, fur),
				"LidMesh" + tag, 0)
		lp.rotation.z = s * LID_OPEN
		_lid_nodes.append(lp)
		_lid_sign.append(s)

	# ---- 腿：髋枢轴 → 上段 → 膝枢轴 → 下段 + 蹄 ----
	var up := float(P["leg_up"])
	var dn := float(P["leg_dn"])
	var ru := _loft_num("leg_ru", use_alt) * ds_leg
	var rd := _loft_num("leg_rd", use_alt) * ds_leg
	var hr: Vector3 = P["hoof_r_alt"] if (use_alt and P.has("hoof_r_alt")) else P["hoof_r"]
	# 蹄/爪：比毛色暗两档的近黑暖褐。蹄是平涂件（pat_mix=0），不吃花纹的压暗，
	# 给 0.15 时在真实场景的直射光下会读成脚上一圈浅灰（真实场景验收实测
	# 像素 (115,106,90)，比身体 (91,78,49) 还亮）。压到 0.055 才和身体一个量级。
	var hoof_mat := _loft_flat_mat(Color(0.055, 0.046, 0.038))
	for quad in [[1.0, 1.0], [-1.0, 1.0], [1.0, -1.0], [-1.0, -1.0]]:
		var sx: float = quad[0]
		var sz: float = quad[1]
		var left := sx > 0.0
		var front := sz > 0.0
		var jname := "leg_%s%s" % ["f" if front else "b", "l" if left else "r"]
		var hip: Vector3 = P["leg_f"] if front else P["leg_b"]
		hip.x *= sx
		# 阶段 1：前后错位 + 上/下段的静止倾角（都烘进顶点，枢轴保持零旋转）。
		var uz := float(S.get("f_uz" if front else "b_uz", 0.0))
		var dz := float(S.get("f_dz" if front else "b_dz", 0.0))
		var stag: Array = S.get("stag", [])
		if stag.size() == 4:
			hip.z += float(stag[(0 if front else 2) + (0 if left else 1)])
		var j := _pivot(root, jname, hip)
		# 上段：大腿/肩胛那团肌肉最粗，往下收到膝；膝端半径与下段对齐，接缝不露台阶。
		# 顶端收成圆顶埋进躯干，不留一个平盖戳在身体外面。
		var up_rings := [
			[-up, rd * 1.00, rd * 1.02, rd * 1.02, 0.0],
			[-up * 0.72, rd * 1.18, rd * 1.20, rd * 1.28, 0.0],
			[-up * 0.40, ru * 0.98, ru * 1.02, ru * 1.14, 0.0],
			[-up * 0.12, ru * 1.20, ru * 1.22, ru * 1.36, 0.0],
			[0.040, ru * 1.22, ru * 1.22, ru * 1.34, 0.0],
			[0.090, ru * 0.92, ru * 0.92, ru * 1.00, 0.0],
			[0.130, ru * 0.42, ru * 0.42, ru * 0.46, 0.0],
		]
		_loft_add(j, _loft_y(_leg_tilt(_leg_mass(up_rings, up,
				float(M.get("f_top" if front else "b_top", 1.0)),
				float(M.get("f_bulge", 0.0)) if front else 0.0,
				0.0 if front else float(M.get("b_bulge", 0.0))), up, uz),
				# 底端不封口：膝上有下段顶着，这块盖子谁也看不见，可它的反壳会在
				# 膝下画出一圈黑环（真实场景 7 m 外都看得见）。
				10, false, true, Transform3D.IDENTITY, fur),
				jname + "_up", 3)
		# 膝枢轴跟着上段的倾角走：上段下端在哪，膝就在哪。
		var kn := _pivot(j, jname + "_knee", Vector3(0.0, -up, uz))
		var dn_rings: Array = [
			[-dn, rd * 0.88, rd * 0.92, rd * 0.88, 0.0],
			[-dn * 0.78, rd * 0.80, rd * 0.82, rd * 0.80, 0.0],
			[-dn * 0.35, rd * 0.98, rd * 1.00, rd * 0.98, 0.0],
			[0.020, rd * 1.02, rd * 1.04, rd * 1.02, 0.0],
			[0.060, rd * 0.62, rd * 0.64, rd * 0.62, 0.0],
		]
		if REDO_MASS:
			# 阶段 2：下段做成「骨头 + 关节鼓包 + 蹄腕」，而不是一根等粗的管。
			# 蹄腕最粗 → 往上收成细掌骨 → 到关节再鼓一圈（飞节/腕关节那个包）。
			# 膝以上那两环必须比上段下端**窄**：鼓包一旦比大腿粗，反壳描边就会在
			# 膝上画出一圈黑环（真实场景 7 m 外也看得见）。
			dn_rings = [
				[-dn, rd * 0.90, rd * 0.94, rd * 0.90, 0.0],
				[-dn * 0.88, rd * 0.76, rd * 0.78, rd * 0.76, 0.0],
				[-dn * 0.62, rd * 0.70, rd * 0.74, rd * 0.70, 0.0],
				[-dn * 0.34, rd * 0.84, rd * 0.88, rd * 0.84, 0.0],
				[-dn * 0.12, rd * 1.04, rd * 1.08, rd * 1.04, 0.0],
				[0.025, rd * 0.96, rd * 0.98, rd * 0.96, 0.0],
				[0.065, rd * 0.52, rd * 0.54, rd * 0.52, 0.0],
			]
		_loft_add(kn, _loft_y(_leg_tilt(dn_rings, dn, dz), 10, true, true, Transform3D.IDENTITY, fur),
				jname + "_dn", 3)
		var hoof_rings := [
			[-dn - 0.030, hr.x * 0.94, hr.y * 0.96, hr.x * 0.94, 0.0],
			[-dn + 0.010, hr.x, hr.y, hr.x, 0.0],
			[-dn + 0.055, hr.x * 0.78, hr.y * 0.80, hr.x * 0.78, 0.0],
		]
		_loft_add(kn, _loft_y(_leg_tilt(hoof_rings, dn, dz), 10, true, true, Transform3D.IDENTITY, white),
				jname + "_hoof", 3, hoof_mat)
		_leg_nodes.append(j)
		_leg_phase.append(0.0 if front == left else PI)
		_leg_sign.append(signf(sx))
		_leg_amp.append(AMP_FRONT if front else 1.0)
		_knee_nodes.append(kn)
		_knee_sign.append(1.0 if front else -1.0)

	# ---- 尾巴：枢轴链，每段一段放样（沿 -Z 伸出）----
	var tn := int(P["tail_n"])
	var tl := _loft_num("tail_len", use_alt)
	var tr := _loft_num("tail_r", use_alt)
	# 尾巴的静止下垂（弧度）：P2 的狼走 tail_rest（use_alt），站姿轮的鹿/猪走 tail_rest_s。
	_tail_rest = float(P.get("tail_rest", 0.0)) if use_alt else 0.0
	if S.has("tail_rest"):
		_tail_rest = float(S["tail_rest"])
	_tail_rest_k = float(S.get("tail_k", 0.35))
	# 情绪抬尾要减掉的偏移：只有站姿轮改了静止角的物种才需要补偿。
	_tail_lift_off = float(S.get("tail_rest", 0.0))
	var tparent: Node3D = root
	var tpos: Vector3 = P["tail_at"]
	for i in tn:
		var tp := _pivot(tparent, "tail_%d" % i, tpos)
		var r0 := tr * (1.0 - 0.22 * float(i))
		var r1 := tr * (1.0 - 0.22 * float(i + 1))
		var t_rings := [
			[-tl, r1 * 0.55, r1 * 0.55, r1 * 0.55, 0.0],
			[-tl * 0.60, lerpf(r1, r0, 0.40), lerpf(r1, r0, 0.40), lerpf(r1, r0, 0.40), 0.0],
			[-tl * 0.15, r0, r0, r0, 0.0],
			[0.020, r0 * 0.85, r0 * 0.85, r0 * 0.85, 0.0],
		]
		# P4：狼尾最后一节走 part=2（着色器里按自己的包围盒算 nz，尾尖染白）。
		var t_part := 2 if (REDO_WOLF_TIP and bool(P.get("tail_tip", false)) and i == tn - 1) else 0
		_loft_add(tp, _loft_z(t_rings, 8, true, true, Transform3D.IDENTITY, fur),
				"TailMesh%d" % i, t_part)
		_tail_nodes.append(tp)
		tparent = tp
		tpos = Vector3(0.0, 0.0, -tl)

	# ---- 花纹基准：整只动物的包围盒（身体 + 腿 + 尾），写进身体材质 ----
	# 一律按**未缩放的根空间**算：to_body 也是根空间里的平移，两者单位一致，
	# 整只缩放不会把花纹坐标拉偏。
	var meshes: Array = []
	_collect_meshes(root, meshes)
	var mn := Vector3(1e20, 1e20, 1e20)
	var mx := Vector3(-1e20, -1e20, -1e20)
	var rinv := root.global_transform.affine_inverse()
	for mi in meshes:
		var m := mi as MeshInstance3D
		if m.mesh == null:
			continue
		var bb := m.mesh.get_aabb()
		var xf: Transform3D = rinv * m.global_transform
		for i in 8:
			var p: Vector3 = xf * bb.get_endpoint(i)
			mn = Vector3(minf(mn.x, p.x), minf(mn.y, p.y), minf(mn.z, p.z))
			mx = Vector3(maxf(mx.x, p.x), maxf(mx.y, p.y), maxf(mx.z, p.z))
	_body_mat.set_shader_parameter("body_min", mn)
	_body_mat.set_shader_parameter("body_size", mx - mn)
	# 腿的归一化高度上限 = 腹线（躯干最低点）。花纹里凡是「按高度分带」的规则
	# （狼的背鞍、野猪的体侧浅带）在腹线以下会漏到腿上，把小腿染得比身体亮一档，
	# 远看就是一双白袜 —— 着色器用这个值把腿单独处理。
	var belly_y := 1e20
	for mi in meshes:
		var m2 := mi as MeshInstance3D
		if String(m2.name) != "Body" or m2.mesh == null:
			continue
		var bb2 := m2.mesh.get_aabb()
		var xf2: Transform3D = rinv * m2.global_transform
		for i in 8:
			belly_y = minf(belly_y, (xf2 * bb2.get_endpoint(i)).y)
	if belly_y > 1e19:
		belly_y = mn.y
	_body_mat.set_shader_parameter("leg_ny",
			clampf((belly_y - mn.y) / maxf(mx.y - mn.y, 0.001), 0.0, 1.0))
	return true


## 取一个数值放样参数：alt=true 且存在 <key>_alt 时用打磨值，否则用原值。
## 打磨开关关掉就是原值 —— 每一项都能一键回退。
func _loft_num(key: String, alt: bool) -> float:
	var P: Dictionary = LOFT[_kind]
	if alt and P.has(key + "_alt"):
		return float(P[key + "_alt"])
	return float(P[key])


## 站姿轮：给一条腿的环表加静止倾角 —— 环心 z 按「离髋多远」线性偏移，
## y=0（髋）处不动、y=-length 处偏移 dz。返回新数组，不改原表。
## 只动 z、不动 y：腿的竖直跨度不变，脚底仍然精确落在 y=0，包围盒高度也不变。
func _leg_tilt(rings: Array, length: float, dz: float) -> Array:
	if absf(dz) < 0.0001:
		return rings
	var out: Array = []
	for r in rings:
		var rr: Array = r.duplicate()
		var t := clampf(-float(rr[0]) / maxf(length, 0.0001), 0.0, 1.0)
		rr[4] = float(rr[4]) + dz * t
		out.append(rr)
	return out


## 阶段 3：步态波形（-1..1）。
## 支撑相占 duty：脚踩在地上，腿以接近恒定的角速度往后蹬（脚相对地面不打滑）；
## 摆动相占剩下的时间：腿抬起往前送，用 smoothstep 缓入缓出。
## 支撑相两端掺 30% 的 smoothstep —— 纯线性在离地/落地那一下角速度会突变，读成「顿一下」。
func _gait_wave(ph: float, duty: float) -> float:
	var a := fposmod(ph, TAU)
	var d := duty * TAU
	if a < d:
		var u := a / d
		return lerpf(1.0, -1.0, lerpf(u, u * u * (3.0 - 2.0 * u), 0.30))
	var s := (a - d) / (TAU - d)
	return lerpf(-1.0, 1.0, s * s * (3.0 - 2.0 * s))


## 阶段 3：摆动相的抬腿量（0..1 的半个正弦，只在摆动相里非 0）。
## 支撑相恒为 0 —— 腿蹬地时膝是伸直的。
func _gait_lift(ph: float, duty: float) -> float:
	var a := fposmod(ph, TAU)
	var d := duty * TAU
	if a < d:
		return 0.0
	return sin((a - d) / (TAU - d) * PI)


## 站姿轮：给躯干环表加一段脊线弧度 —— 两端不动，中段整体抬/压 arc。
## 抬的是环心（背线和腹线一起走），所以读出来是「脊柱弯了一点」而不是「背鼓了个包」。
func _torso_arc(rings: Array, arc: float) -> Array:
	if absf(arc) < 0.0001:
		return rings
	var z0 := float(rings[0][0])
	var z1 := float(rings[rings.size() - 1][0])
	var out: Array = []
	for r in rings:
		var rr: Array = r.duplicate()
		var t := clampf((float(rr[0]) - z0) / maxf(z1 - z0, 0.0001), 0.0, 1.0)
		rr[4] = float(rr[4]) + arc * sin(t * PI)
		out.append(rr)
	return out


## 阶段 2：躯干加胸深与收腹 —— 在 chest_z 附近把腹线往下探 chest，
## 在 flank_z 附近把腹线往上提 flank（高斯包络，σ≈14 cm）。只动腹线，背线不变。
func _torso_mass(rings: Array, chest_z: float, chest: float, flank_z: float, flank: float) -> Array:
	if absf(chest) < 0.0001 and absf(flank) < 0.0001:
		return rings
	var out: Array = []
	for r in rings:
		var rr: Array = r.duplicate()
		var z := float(rr[0])
		var dc := (z - chest_z) / 0.20
		var df := (z - flank_z) / 0.20
		rr[3] = maxf(0.02, float(rr[3]) + chest * exp(-dc * dc) - flank * exp(-df * df))
		out.append(rr)
	return out


## 阶段 2：给腿的上段加「肩胛 / 臀」体块 —— 越靠近髋越粗（top_k），
## 并按前后腿把肌肉鼓在前（肩胛，bulge_f）或后（臀，bulge_b）。
## 包络在 y = -0.25·up 处就到满：腿是从**腹线**露出来的，体块得压在露出来的那一截上，
## 压在髋上（埋进躯干里）等于白做。返回新数组，不改原表。
func _leg_mass(rings: Array, up: float, top_k: float, bulge_f: float, bulge_b: float) -> Array:
	if absf(top_k - 1.0) < 0.0001 and absf(bulge_f) < 0.0001 and absf(bulge_b) < 0.0001:
		return rings
	var out: Array = []
	for r in rings:
		var rr: Array = r.duplicate()
		var w := pow(clampf((float(rr[0]) + up) / maxf(up * 0.75, 0.0001), 0.0, 1.0), 1.2)
		rr[1] = float(rr[1]) * (1.0 + (top_k - 1.0) * w)
		rr[2] = float(rr[2]) * (1.0 + bulge_f * w)
		rr[3] = float(rr[3]) * (1.0 + bulge_b * w)
		out.append(rr)
	return out


func _collect_meshes(n: Node, out: Array) -> void:
	for c in n.get_children():
		if c is MeshInstance3D:
			out.append(c)
		_collect_meshes(c, out)


## 身体毛皮材质：与 GLB 路线同一份着色器（花纹 + 毛噪 + 白闪），只是包围盒由放样件自己算。
func _loft_material() -> void:
	var m := ShaderMaterial.new()
	m.shader = load(CREATURE_SHADER) as Shader
	m.set_shader_parameter("base_tint", _jittered_tint(FUR_VARIANTS[_fur_variant()]))
	m.set_shader_parameter("kind", KINDS.find(_kind))
	m.set_shader_parameter("style", PAT_STYLE)
	m.set_shader_parameter("pat_mix", 1.0)
	# 放样件的绕序朝内（见 _loft_z 的约定），generate_normals() 给的是内法线；
	# 花纹靠 n.y 判上下（浅腹/脊线/臀斑），不取反整只的花纹会上下颠倒。
	# 受光不受影响：毛皮件走 cull_disabled，引擎的 side check 会把背面法线翻回来。
	m.set_shader_parameter("flip_nrm", 1.0)
	var spec: Dictionary = DETAIL_TEX.FUR_KINDS.get(_kind, DETAIL_TEX.FUR_KINDS["deer"])
	m.set_shader_parameter("fur_scale", float(spec["scale"]))
	m.set_shader_parameter("fur_amp", clampf(float(spec["intensity"]) / 8.0 * 0.18, 0.0, 0.12))
	_body_mat = m
	_mat_cache["loft_fur"] = m
	_flash_mats.append(m)


## 纯色件（蹄 / 角 / 鼻）：同一份着色器但关掉花纹，白闪照常生效。
func _loft_flat_mat(col: Color) -> ShaderMaterial:
	var key := "loft_flat|" + col.to_html(true)
	if _mat_cache.has(key):
		return _mat_cache[key] as ShaderMaterial
	var m := ShaderMaterial.new()
	m.shader = load(CREATURE_SHADER) as Shader
	m.set_shader_parameter("base_tint", col)
	m.set_shader_parameter("kind", KINDS.find(_kind))
	m.set_shader_parameter("pat_mix", 0.0)
	m.set_shader_parameter("fur_scale", 9.0)
	m.set_shader_parameter("fur_amp", 0.03)
	_mat_cache[key] = m
	_flash_mats.append(m)
	return m


## 眼睛：无光照（眼球不该跟着身体一起变暗），白闪时改 albedo。
## 必须 CULL_DISABLED：放样件的绕序朝内（见 _loft_z 的约定），cull_back 只会留下
## 远侧那一半 —— 整只眼球埋在头里，屏幕上什么都看不到。
func _loft_eye_mat(col: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = col
	m.vertex_color_use_as_albedo = false
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


## 挂一个放样件。part 的含义（着色器 creature_body.gdshader 按它选花纹坐标）：
##   0 = 身体：花纹坐标用「整只身体的包围盒」
##   1 = 头：用**自己的**包围盒
##   2 = 狼尾梢：用**自己的**包围盒
##   3 = 腿：花纹坐标仍用整只身体的包围盒，但着色器把整条都判成腿
##       （腿的下段顶端高过腹线，只按高度判会在膝盖上画出一圈体侧浅带）
## part=0/3 的件用「部件原点搬回身体空间」——顶点里已经烘了静止姿态的旋转，
## 所以这里只需要一个平移量，部件绕枢轴转动时花纹不会跟着滑。
## 注意 to_body 一律按**未缩放的根空间**算（根节点带整只缩放）。
func _loft_add(parent: Node3D, mesh: Mesh, nm: String, part: int,
		mat: Material = null) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.mesh = mesh
	mi.material_override = mat if mat != null else _body_mat
	parent.add_child(mi)
	mi.set_instance_shader_parameter(&"part", float(part))
	if part == 1 or part == 2:
		var bb := mesh.get_aabb()
		mi.set_instance_shader_parameter(&"pmin", bb.position)
		mi.set_instance_shader_parameter(&"psize", bb.size)
	if part == 0 or part == 3:
		var root := _visual.get_node_or_null("Loft") as Node3D
		var base: Transform3D = root.global_transform.affine_inverse() if root != null \
				else _visual.global_transform.affine_inverse()
		var xf: Transform3D = base * mi.global_transform
		mi.set_instance_shader_parameter(&"to_body", xf.origin)
	return mi


## 沿 +Z 放样（躯干 / 头 / 尾）：rings = [[z, 半宽x, 上半高, 下半深, 中心y], ...]
## 截面是上下不对称的椭圆。
##
## 绕序约定（**别改**，改了三处会一起坏）：
##   * 三角形按「叉积 = 外法线」写，也就是 Godot 正面约定（顺时针）下的**朝内**；
##   * 反壳描边（char_outline.gd）建壳时直接吃这份叉积当外法线，所以描边是对的；
##   * generate_normals() 因此给出朝内的法线：着色器里受光有 side check 兜着（毛皮件
##     用 cull_disabled），但花纹靠 v_nrm 判上下（浅腹/脊线），所以材质要开 flip_nrm；
##   * 眼球这类走 cull_back 的普通材质只会画出远侧那一半（整只眼埋在头里），必须
##     用 CULL_DISABLED（见 _loft_eye_mat）。
## col 写进顶点色：着色器里 albedo = 顶点色 × base_tint，花纹再往上叠。
func _loft_z(rings: Array, sides: int, cap_a: bool = true, cap_b: bool = true,
		xf: Transform3D = Transform3D.IDENTITY, col: Color = Color.WHITE) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_color(col)
	var n := rings.size()
	for ri in n:
		var r: Array = rings[ri]
		var z := float(r[0])
		var rx := float(r[1])
		var ru := float(r[2])
		var rd := float(r[3])
		var cy := float(r[4]) if r.size() > 4 else 0.0
		for i in sides:
			var a := TAU * float(i) / float(sides)
			var s := sin(a)
			st.add_vertex(xf * Vector3(cos(a) * rx, cy + s * (ru if s >= 0.0 else rd), z))
	var ia := n * sides
	# cap_a 不封口时那个顶点根本不存在，后面的封口顶点要顶上来
	var ib := ia + (1 if cap_a else 0)
	if cap_a:
		var r0: Array = rings[0]
		st.add_vertex(xf * Vector3(0.0, float(r0[4]) if r0.size() > 4 else 0.0, float(r0[0])))
	if cap_b:
		var r1: Array = rings[n - 1]
		st.add_vertex(xf * Vector3(0.0, float(r1[4]) if r1.size() > 4 else 0.0, float(r1[0])))
	for ri in n - 1:
		for i in sides:
			var j := (i + 1) % sides
			var b0 := ri * sides + i
			var b1 := ri * sides + j
			var t0 := (ri + 1) * sides + i
			var t1 := (ri + 1) * sides + j
			st.add_index(b0); st.add_index(t1); st.add_index(t0)
			st.add_index(b0); st.add_index(b1); st.add_index(t1)
	if cap_a:
		for i in sides:
			st.add_index(ia); st.add_index((i + 1) % sides); st.add_index(i)
	if cap_b:
		var base := (n - 1) * sides
		for i in sides:
			st.add_index(ib); st.add_index(base + i); st.add_index(base + (i + 1) % sides)
	st.generate_normals()
	return st.commit()


## 沿 +Y 放样（腿 / 耳 / 颈 / 角）：rings = [[y, 半宽x, 前半深, 后半深, 中心z], ...]，自下而上。
##
## 索引顺序与 _loft_z **镜像**：环在 XZ 平面里（_loft_z 的环在 XY 平面里），
## 同样的索引顺序会得到相反的叉积方向 —— 上一轮这里照抄了 _loft_z 的顺序，结果
## 腿/颈/耳/眼睑的绕序朝外（与躯干/头相反），连带两个 bug：
##   ① generate_normals() 给外法线，材质里 flip_nrm=1 一乘又翻回朝内 ——
##      花纹靠 n.y 判上下，于是这些部件的浅腹/脊线全部上下颠倒；
##   ② 反壳描边（char_outline.gd）直接吃叉积当外法线，壳被建在网格**里面**，
##      这些部件一条描边都没有（头和躯干有）。
## 现在两个函数同约定：叉积 = 外法线，flip_nrm=1 对所有放样件都正确。
func _loft_y(rings: Array, sides: int, cap_a: bool = true, cap_b: bool = true,
		xf: Transform3D = Transform3D.IDENTITY, col: Color = Color.WHITE) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_color(col)
	var n := rings.size()
	for ri in n:
		var r: Array = rings[ri]
		var y := float(r[0])
		var rx := float(r[1])
		var rf := float(r[2])
		var rb := float(r[3])
		var cz := float(r[4]) if r.size() > 4 else 0.0
		for i in sides:
			var a := TAU * float(i) / float(sides)
			var s := sin(a)
			st.add_vertex(xf * Vector3(cos(a) * rx, y, cz + s * (rf if s >= 0.0 else rb)))
	var ia := n * sides
	# cap_a 不封口时那个顶点根本不存在，后面的封口顶点要顶上来
	var ib := ia + (1 if cap_a else 0)
	if cap_a:
		var r0: Array = rings[0]
		st.add_vertex(xf * Vector3(0.0, float(r0[0]), float(r0[4]) if r0.size() > 4 else 0.0))
	if cap_b:
		var r1: Array = rings[n - 1]
		st.add_vertex(xf * Vector3(0.0, float(r1[0]), float(r1[4]) if r1.size() > 4 else 0.0))
	for ri in n - 1:
		for i in sides:
			var j := (i + 1) % sides
			var b0 := ri * sides + i
			var b1 := ri * sides + j
			var t0 := (ri + 1) * sides + i
			var t1 := (ri + 1) * sides + j
			# 与 _loft_z 的顺序镜像（见函数头注释）：b0→t0→t1 / b0→t1→b1
			st.add_index(b0); st.add_index(t0); st.add_index(t1)
			st.add_index(b0); st.add_index(t1); st.add_index(b1)
	if cap_a:
		for i in sides:
			st.add_index(ia); st.add_index(i); st.add_index((i + 1) % sides)
	if cap_b:
		var base := (n - 1) * sides
		for i in sides:
			st.add_index(ib); st.add_index(base + (i + 1) % sides); st.add_index(base + i)
	st.generate_normals()
	return st.commit()


## 贴在椭球面上的一顶球冠（瞳孔 / 高光）：以 axis 为极轴，从极点到 half_angle，
## 顶点**直接落在椭球面上**（半径 × k）。用它而不是「小球穿大球」：两个球在交界处
## 几乎相切，10 边的折线会在交界上留下一圈锯齿；球冠的边缘本身就是一条干净的圆弧。
func _loft_cap(parent: Node3D, c: Vector3, r: Vector3, axis: Vector3, half_angle: float,
		k: float, sides: int, nm: String, mat: Material,
		col: Color = Color.WHITE) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_color(col)
	var ax := axis.normalized()
	var u := ax.cross(Vector3.FORWARD)
	if u.length() < 0.001:
		u = ax.cross(Vector3.RIGHT)
	u = u.normalized()
	var w := u.cross(ax).normalized()
	var steps := 4
	# 极点在 0 号顶点；环从边缘（最低）排到极点（最高），绕序与 _loft_y 一致
	st.add_vertex(c + Vector3(ax.x * r.x, ax.y * r.y, ax.z * r.z) * k)
	for si in range(1, steps + 1):
		var th := half_angle * float(si) / float(steps)
		for i in sides:
			var a := TAU * float(i) / float(sides)
			var d := (ax * cos(th) + (u * cos(a) + w * sin(a)) * sin(th)).normalized()
			st.add_vertex(c + Vector3(d.x * r.x, d.y * r.y, d.z * r.z) * k)
	for i in sides:
		st.add_index(0)
		st.add_index(1 + i)
		st.add_index(1 + (i + 1) % sides)
	for si in range(1, steps):
		# 环是「从极点到边缘」生成的：外圈更低、内圈更高，与 _loft_y 的 b(低)/t(高) 对齐，
		# 否则四边形的绕序和极点扇反了，整圈被 cull_back 剔掉只剩极点那一小块。
		var b0 := 1 + si * sides
		var t0 := 1 + (si - 1) * sides
		for i in sides:
			var j := (i + 1) % sides
			st.add_index(b0 + i); st.add_index(t0 + j); st.add_index(t0 + i)
			st.add_index(b0 + i); st.add_index(b0 + j); st.add_index(t0 + j)
	st.generate_normals()
	return _loft_add(parent, st.commit(), nm, 0, mat)


## 一颗椭球（眼球 / 瞳孔 / 鼻头）。位置与半径都写进顶点，节点留在父节点原点。
## 注意：_loft_y 的环格式只有「中心 z」，x 方向没有槽位 —— x 偏移必须走 xf，
## 之前漏了它，两只眼球被建在头的正中间（整只埋在头里，只剩眼睑露在外面）。
func _loft_ball(parent: Node3D, c: Vector3, r: Vector3, sides: int, nm: String,
		mat: Material, col: Color = Color.WHITE) -> MeshInstance3D:
	var rings: Array = []
	var n := 7
	for i in n:
		var a := lerpf(-1.42, 1.42, float(i) / float(n - 1))
		var k := cos(a)
		rings.append([c.y + sin(a) * r.y, maxf(r.x * k, 0.0005), maxf(r.z * k, 0.0005),
				maxf(r.z * k, 0.0005), c.z])
	var xf := Transform3D(Basis.IDENTITY, Vector3(c.x, 0.0, 0.0))
	return _loft_add(parent, _loft_y(rings, sides, true, true, xf, col), nm, 0, mat)


## 两点之间的一根锥形棒（鹿角 / 獠牙）：a 端半径 ra，b 端半径 rb。
func _loft_rod(parent: Node3D, a: Vector3, b: Vector3, ra: float, rb: float,
		sides: int, nm: String, mat: Material, col: Color = Color.WHITE) -> MeshInstance3D:
	var d := b - a
	var length := d.length()
	var rings := [
		[0.0, ra * 0.5, ra * 0.5, ra * 0.5, 0.0],
		[length * 0.10, ra, ra, ra, 0.0],
		[length * 0.90, rb, rb, rb, 0.0],
		[length, rb * 0.5, rb * 0.5, rb * 0.5, 0.0],
	]
	var upv := d / maxf(length, 0.0001)
	var bx := upv.cross(Vector3.FORWARD)
	if bx.length() < 0.001:
		bx = upv.cross(Vector3.RIGHT)
	bx = bx.normalized()
	var bz := bx.cross(upv).normalized()
	var xf := Transform3D(Basis(bx, upv, bz), a)
	var mi := _loft_add(parent, _loft_y(rings, sides, true, true, xf, col), nm, 0, mat)
	# 角/獠牙不参与描边：细棒（半径 5~20 mm）的反壳比棒本身还粗，
	# 描上去整根变成一根黑棍，骨色全没了。
	mi.set_meta(&"no_outline", true)
	return mi


# ---------------------------------------------------------------- 网格小工具
func _mat(col: Color) -> StandardMaterial3D:
	var key := col.to_html(true)
	if _mat_cache.has(key):
		return _mat_cache[key] as StandardMaterial3D
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	# 低多边形风格统一用高粗糙度：有一点高光就会读出"塑料玩具"
	m.roughness = 0.9
	m.metallic = 0.0
	m.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY
	# 刻意不开顶点色：几何体全走 albedo，开了以后没顶点色的 PrimitiveMesh
	# 会被乘成黑/灰，整只动物变成一坨脏色
	m.vertex_color_use_as_albedo = false
	_mat_cache[key] = m
	return m

## 建一个关节枢轴：给节点命名、摆到 pos、挂到父节点、登记进 _joints。
## 为什么要枢轴：直接给静态网格改 rotation 是绕着**网格自己**的中心转的，
## 腿会像钟摆一样从膝盖中间穿出来。枢轴放在髋/颈根，腿网格再挂到它下面、
## 往下偏移半个腿长，转枢轴才是"整条腿绕髋摆动"。
func _pivot(p: Node3D, jname: String, pos: Vector3) -> Node3D:
	var n := Node3D.new()
	n.name = jname
	n.position = pos
	p.add_child(n)
	_joints[jname] = n
	# 头/颈枢轴单独存一份：每帧都要转它，走字典要类型转换，走字段是直接引用
	if jname == "head":
		_head_joint = n
	return n

## 一条腿 = 一个髋部枢轴 + 一根挂在枢轴下面的六棱柱。
## (sx, sz) 是腿所在的象限符号：sz > 0 为前腿（本脚本模型头朝 +Z），sx > 0 为左侧。
## 相位在这里就定死（对角小跑），运行时只做加法，不再按名字反推。
func _add_leg(hip: Vector3, r: float, h: float, col: Color, sx: float, sz: float) -> void:
	var left := sx > 0.0
	var front := sz > 0.0
	var jname := "leg_%s%s" % ["f" if front else "b", "l" if left else "r"]
	var j := _pivot(_visual, jname, hip)
	# 偏移 -h/2 让棱柱的顶面正好贴在枢轴上，绕枢轴转时腿根不会移位
	_cyl(r, h, Vector3(0.0, -h * 0.5, 0.0), col, Vector3.ZERO, -1.0, j)
	_leg_nodes.append(j)
	# 对角配对：左前 + 右后同相、右前 + 左后反相 —— 四足动物的小跑（trot）。
	# 这是"一眼看出在走路"的最小代价实现，不需要做行走(walk)的四拍步态。
	_leg_phase.append(0.0 if front == left else PI)
	_leg_sign.append(signf(sx))

## 清空所有关节引用。**必须先于任何节点销毁**：_rebuild() 把 _visual free 掉之后，
## _joints 里握着的就是已释放的 Node3D，下一帧取 rotation 直接崩。
## 三组平行数组也要一起清，否则新旧腿会错位配对（数组长度对不上 _leg_nodes）。
func _clear_joints() -> void:
	_joints.clear()
	_leg_nodes.clear()
	_leg_phase.clear()
	_leg_sign.clear()
	_leg_amp.clear()
	# 生动细节的枢轴同样是「上一代」的悬空指针，必须一起清
	_tail_nodes.clear()
	_ear_nodes.clear()
	_ear_sign.clear()
	_eyes_node = null
	_pupils_node = null
	_body_mat = null
	_head_joint = null
	# 放样路线新增的引用同样是「上一代」的悬空指针
	_knee_nodes.clear()
	_knee_sign.clear()
	_lid_nodes.clear()
	_lid_sign.clear()
	_eye_white_mat = null
	_eye_pupil_mat = null
	_eye_glint_mat = null
	_flash_mats.clear()
	_head_rest_x = 0.0
	_graze_k = 1.0
	_outline_k = 1.0
	_tail_rest = 0.0

func _new_mesh(mesh: Mesh, pos: Vector3, rot: Vector3, col: Color, parent: Node3D = null) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.rotation = rot
	mi.material_override = _mat(col)
	# 缺省挂到 _visual（静态躯干/腹部/尾巴），关节部件传自己的枢轴
	(parent if parent != null else _visual).add_child(mi)
	return mi

func _box(size: Vector3, pos: Vector3, col: Color, rot := Vector3.ZERO, parent: Node3D = null) -> MeshInstance3D:
	var bm := BoxMesh.new()
	bm.size = size
	return _new_mesh(bm, pos, rot, col, parent)

func _cyl(r: float, h: float, pos: Vector3, col: Color, rot := Vector3.ZERO, r_top := -1.0, parent: Node3D = null) -> MeshInstance3D:
	var cm := CylinderMesh.new()
	cm.bottom_radius = r
	cm.top_radius = r if r_top < 0.0 else r_top
	cm.height = h
	# 6 段 = 六棱柱。低多边形风格里"看得出是棱柱"比"圆得像真圆柱"更好看，
	# 而且顶点数只有圆滑圆柱的六分之一。
	cm.radial_segments = 6
	cm.rings = 1
	return _new_mesh(cm, pos, rot, col, parent)

func _prism(size: Vector3, pos: Vector3, col: Color, rot := Vector3.ZERO, parent: Node3D = null) -> MeshInstance3D:
	var pm := PrismMesh.new()
	pm.size = size
	return _new_mesh(pm, pos, rot, col, parent)

# ---------------------------------------------------------------- 鹿（肩高约 1.1m，含角约 1.35m）
func _build_deer() -> void:
	var body := Color(0.62, 0.50, 0.34)    # 米黄褐
	var dark := Color(0.42, 0.33, 0.22)    # 腿/鼻/耳
	var belly := Color(0.76, 0.68, 0.53)   # 腹部与尾
	var horn := Color(0.70, 0.68, 0.62)    # 灰犄角
	# 四条细腿：髋部枢轴在 y=0.58，腿长 0.58 正好够到地面，躯干压住腿根
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_add_leg(Vector3(0.16 * sx, 0.58, 0.36 * sz), 0.045, 0.58, dark, sx, sz)
	_box(Vector3(0.50, 0.55, 1.10), Vector3(0, 0.82, 0), body)
	_box(Vector3(0.40, 0.10, 0.94), Vector3(0, 0.58, 0), belly)
	# 脖子+头整组挂在颈根枢轴 (0,0.90,0.44) 下，走路时点头、警觉时抬头都只转这一个节点
	var neck := _pivot(_visual, "head", Vector3(0.0, 0.90, 0.44))
	# 脖子前倾 24°：直立的脖子会让鹿读起来像木马。
	# 长度 0.32 → 0.38：顶端多出的 3cm 塞进头方块里，把原来那道可见的斜面接缝盖住；
	# 底端多出的 3cm 同样埋进胸腔，两头都不会露出硬边。
	_box(Vector3(0.17, 0.38, 0.18), Vector3(0, 0.13, 0.05), body, Vector3(-0.42, 0, 0), neck)
	_box(Vector3(0.20, 0.17, 0.32), Vector3(0, 0.22, 0.20), body, Vector3.ZERO, neck)
	_box(Vector3(0.12, 0.10, 0.10), Vector3(0, 0.17, 0.37), dark, Vector3.ZERO, neck)
	for sx in [-1.0, 1.0]:
		_prism(Vector3(0.09, 0.14, 0.05), Vector3(0.10 * sx, 0.32, 0.14), dark, Vector3.ZERO, neck)
	# 犄角：细长六棱柱，向外张开一点，两根不对称也没关系（低多边形不追求解剖正确）
	for sx in [-1.0, 1.0]:
		_cyl(0.016, 0.22, Vector3(0.06 * sx, 0.38, 0.16), horn, Vector3(0.22, 0.0, -0.34 * sx), -1.0, neck)
	_box(Vector3(0.07, 0.13, 0.10), Vector3(0, 0.90, -0.56), belly, Vector3(0.35, 0, 0))

# ---------------------------------------------------------------- 野猪（肩高约 0.85m）
func _build_boar() -> void:
	var body := Color(0.34, 0.26, 0.19)    # 深褐
	var dark := Color(0.22, 0.16, 0.11)
	var tusk := Color(0.90, 0.88, 0.80)    # 骨白獠牙
	# 矮腿：野猪的腿短到几乎看不出缝隙，这是它与其他两种最直观的区别
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_add_leg(Vector3(0.20 * sx, 0.30, 0.30 * sz), 0.055, 0.30, dark, sx, sz)
	_box(Vector3(0.62, 0.55, 1.00), Vector3(0, 0.575, 0), body)
	# 背脊：一条窄的深色块，读起来像鬃毛，也让背部不是一块平顶
	_box(Vector3(0.16, 0.06, 0.84), Vector3(0, 0.86, -0.02), dark)
	# 头前突（野猪不"抬脖子"，头和躯干在同一条水平线上）。
	# 枢轴放在头根 (0,0.56,0.38)：顶撞时整个头带着獠牙一起往前扎，比只转脖子更像冲撞。
	var head := _pivot(_visual, "head", Vector3(0.0, 0.56, 0.38))
	_box(Vector3(0.40, 0.36, 0.36), Vector3(0, 0.0, 0.18), body, Vector3.ZERO, head)
	_box(Vector3(0.22, 0.18, 0.18), Vector3(0, -0.08, 0.42), dark, Vector3.ZERO, head)
	for sx in [-1.0, 1.0]:
		_prism(Vector3(0.06, 0.16, 0.06), Vector3(0.09 * sx, -0.14, 0.48), tusk, Vector3(0.50, 0, 0.18 * sx), head)
		_prism(Vector3(0.10, 0.13, 0.05), Vector3(0.20 * sx, 0.20, 0.12), dark, Vector3.ZERO, head)

# ---------------------------------------------------------------- 影狼（肩高约 0.85m，狼头略高）
func _build_wolf() -> void:
	var body := Color(0.28, 0.31, 0.38)    # 深灰蓝
	var dark := Color(0.19, 0.21, 0.27)
	var light := Color(0.42, 0.45, 0.52)   # 腹部/尾尖
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_add_leg(Vector3(0.15 * sx, 0.42, 0.34 * sz), 0.042, 0.42, dark, sx, sz)
	_box(Vector3(0.45, 0.48, 1.05), Vector3(0, 0.62, 0), body)
	_box(Vector3(0.36, 0.10, 0.90), Vector3(0, 0.40, 0), light)
	# 颈根枢轴：狼的追击感一半来自"头压低往前伸"，所以枢轴落在颈与胸的交界
	var head := _pivot(_visual, "head", Vector3(0.0, 0.70, 0.40))
	_box(Vector3(0.18, 0.26, 0.20), Vector3(0, 0.06, 0.06), body, Vector3(-0.30, 0, 0), head)
	_box(Vector3(0.22, 0.20, 0.28), Vector3(0, 0.16, 0.18), body, Vector3.ZERO, head)
	# 尖吻：比鹿的鼻子长、比野猪的短，是三种里唯一"脸往前伸"的轮廓
	_box(Vector3(0.13, 0.12, 0.22), Vector3(0, 0.13, 0.36), dark, Vector3.ZERO, head)
	for sx in [-1.0, 1.0]:
		_prism(Vector3(0.10, 0.15, 0.04), Vector3(0.09 * sx, 0.29, 0.12), dark, Vector3.ZERO, head)
	_box(Vector3(0.10, 0.11, 0.34), Vector3(0, 0.62, -0.64), light, Vector3(0.55, 0, 0))

# ================================================================ GLB 外形通道
## 把 qt_char_*.glb 拆成「4 条腿 + 其余」，腿挂到髋部枢轴，其余挂 _visual。
##
## 为什么要拆：走路/逃跑/冲刺的表现全靠 _tick_anim() 摆腿，而摆腿要求每条腿是
## 一个能独立绕髋旋转的节点。整只动物一个 MeshInstance3D 的话，模型再好看也只能
## 像块木头平移。拆分靠几何本身（不靠美术命名骨骼）：先把同位置顶点焊起来
## （glTF 会按法线把一个盒子拆成多组顶点），再按三角形连通性分组，
## 最后挑「贴地且够高」的连通块当腿 —— 三件模型上都恰好 4 个。
##
## 返回 false 时调用方退回程序化拼装，所以这里任何一步不合预期都直接放弃，
## 不做「尽力而为」的猜测（猜错会得到一条腿长在背上的鹿）。
func _build_from_glb() -> bool:
	var path := CHAR_GLB % _kind
	if not ResourceLoader.exists(path):
		return false
	var ps := load(path) as PackedScene
	if ps == null:
		return false
	var probe := ps.instantiate()
	# 收集场景里所有带网格的 MeshInstance：名为 Head 的是头部件，其余第一个当身体。
	# 网格是 RefCounted，probe.free() 后引用仍存活。
	var body_meshes: Array = []
	var head_meshes: Array = []
	var eye_meshes: Array = []
	var pupil_meshes: Array = []
	_collect_mi(probe, body_meshes, head_meshes, eye_meshes, pupil_meshes)
	probe.free()
	if body_meshes.is_empty():
		return false
	var src: Mesh = body_meshes[0]
	if src.get_surface_count() < 1:
		return false

	var parts := _split_animal(src)
	if parts.is_empty():
		return false
	var legs: Array = parts["legs"]
	var body_tris: Array = parts["body"]
	if legs.size() != 4 or body_tris.is_empty():
		return false

	var mat := _animal_mat(src)
	_body_mat = mat as ShaderMaterial
	_flash_mats.append(_body_mat)
	# 躯干等「非腿非尾」部件合成一块，挂 _visual（起伏与倒地都作用在它上面）
	var body := MeshInstance3D.new()
	body.name = "Body"
	body.mesh = _submesh(src, body_tris, Vector3.ZERO)
	body.material_override = mat
	_visual.add_child(body)
	# 尾巴：每节一个枢轴挂在上一节上（狼尾 3 节、鹿/猪 1 节），枢轴取「靠身体那一端」。
	# 拆不出来时 parts["tail"] 为空，尾巴就留在躯干里不动 —— 不做尽力而为的猜测。
	if LIVELY:
		var tail_groups: Array = parts.get("tail", [])
		var prev: Node3D = _visual
		var prev_pivot := Vector3.ZERO
		for gi in range(tail_groups.size()):
			var tg: Dictionary = tail_groups[gi]
			var tmn: Vector3 = tg["min"]
			var tmx: Vector3 = tg["max"]
			var pivot := Vector3(0.0, (tmn.y + tmx.y) * 0.5, tmx.z)
			var tj := Node3D.new()
			tj.name = "tail%d" % gi
			tj.position = pivot - prev_pivot
			prev.add_child(tj)
			var tm := MeshInstance3D.new()
			tm.name = "Tail"
			tm.mesh = _submesh(src, tg["tris"], -pivot, true, "body")
			tm.material_override = mat
			if mat is ShaderMaterial:
				tm.set_instance_shader_parameter(&"to_body", pivot)
			tj.add_child(tm)
			_tail_nodes.append(tj)
			prev = tj
			prev_pivot = pivot
	# 四条腿：各自一个髋部枢轴，腿网格整体平移到「髋在原点」的局部坐标
	for leg in legs:
		var hip: Vector3 = leg["hip"]
		var sx: float = leg["sx"]
		var sz: float = leg["sz"]
		var left := sx > 0.0
		var front := sz > 0.0
		var jname := "leg_%s%s" % ["f" if front else "b", "l" if left else "r"]
		var j := _pivot(_visual, jname, hip)
		var lm := MeshInstance3D.new()
		lm.name = "Leg"
		lm.mesh = _submesh(src, leg["tris"], -hip, true, "leg")
		lm.material_override = mat
		# 腿的顶点被平移过（髋在原点），花纹要在「身体空间」里连续，
		# 所以把平移量补回去（instance uniform，同一材质各部件各传各的）。
		if mat is ShaderMaterial:
			lm.set_instance_shader_parameter(&"to_body", hip)
		j.add_child(lm)
		_leg_nodes.append(j)
		# 与 _add_leg() 同一套对角小跑：左前 + 右后同相，右前 + 左后反相
		_leg_phase.append(0.0 if front == left else PI)
		_leg_sign.append(signf(sx))
	# 头部件：包围盒后下角为枢轴原点（绕它点头才不会把脖子甩出缝），
	# 挂到 _head_joint 后，_tick_anim 里的低头/抬头/死亡折颈动画自动生效。
	if head_meshes.size() > 0:
		var hm: Mesh = head_meshes[0]
		if hm.get_surface_count() >= 1:
			var ha := hm.surface_get_arrays(0)
			var hv: PackedVector3Array = ha[Mesh.ARRAY_VERTEX]
			if hv.size() >= 3:
				var hmn := Vector3(1e20, 1e20, 1e20)
				var hmx := Vector3(-1e20, -1e20, -1e20)
				for v in hv:
					hmn = Vector3(minf(hmn.x, v.x), minf(hmn.y, v.y), minf(hmn.z, v.z))
					hmx = Vector3(maxf(hmx.x, v.x), maxf(hmx.y, v.y), maxf(hmx.z, v.z))
				# 枢轴：后下角略靠内。x 取 0 保证左右对称点头。
				var hp := Vector3(0.0, hmn.y + 0.02, hmn.z)
				var hj := _pivot(_visual, "head", hp)
				var hd := MeshInstance3D.new()
				hd.name = "Head"
				hd.mesh = _submesh(hm, _all_tris(hm), -hp, true, "head")
				hd.material_override = mat
				# 头是独立网格、顶点已按 -hp 平移：花纹改用头自己的包围盒
				# （拿身体包围盒归一化，头会整块落在 nz≈1，读不出面罩和吻部）。
				if mat is ShaderMaterial:
					hd.set_instance_shader_parameter(&"part", 1.0)
					hd.set_instance_shader_parameter(&"to_body", hp)
					hd.set_instance_shader_parameter(&"pmin", hmn - hp)
					hd.set_instance_shader_parameter(&"psize", hmx - hmn)
				hj.add_child(hd)
				# 耳朵：拆出两只独立枢轴。鹿角/獠牙不是耳朵，_split_ears 只认
				# 「横向 + 贴着头顶上缘」的连通块，认不出恰好 2 只就整只不拆。
				if LIVELY:
					var ears := _split_ears(hm)
					for e in ears:
						var emn: Vector3 = e["min"]
						var emx: Vector3 = e["max"]
						var epivot := Vector3((emn.x + emx.x) * 0.5, emn.y, (emn.z + emx.z) * 0.5)
						var ej := Node3D.new()
						ej.name = "ear%s" % ("L" if float(e["side"]) < 0.0 else "R")
						ej.position = epivot - hp
						hj.add_child(ej)
						var emi := MeshInstance3D.new()
						emi.name = "Ear"
						emi.mesh = _submesh(hm, e["tris"], -epivot, true, "head")
						emi.material_override = mat
						if mat is ShaderMaterial:
							emi.set_instance_shader_parameter(&"part", 1.0)
							emi.set_instance_shader_parameter(&"to_body", epivot)
							emi.set_instance_shader_parameter(&"pmin", hmn - epivot)
							emi.set_instance_shader_parameter(&"psize", hmx - hmn)
						ej.add_child(emi)
						_ear_nodes.append(ej)
						_ear_sign.append(float(e["side"]))
				# 眼白：单独材质会发光；眼珠单独一块纯黑材质 —— 两者必须分开，
				# 否则自发光会把黑眼珠一起提亮，看起来是灰蓝色的。
				# 眨眼靠缩放节点 Y：所以把网格的 Y 挪到「眼睛高度」当枢轴，
				# 否则绕脖子根缩放会把眼睛整体上下拖走。
				var eye_cy := 0.0
				var eye_ref: Mesh = null
				if eye_meshes.size() > 0:
					eye_ref = eye_meshes[0]
				elif pupil_meshes.size() > 0:
					eye_ref = pupil_meshes[0]
				if eye_ref != null and eye_ref.get_surface_count() >= 1:
					var ea := eye_ref.surface_get_arrays(0)
					var ev: PackedVector3Array = ea[Mesh.ARRAY_VERTEX]
					var ey_lo := 1e20
					var ey_hi := -1e20
					for v in ev:
						ey_lo = minf(ey_lo, v.y)
						ey_hi = maxf(ey_hi, v.y)
					eye_cy = (ey_lo + ey_hi) * 0.5 - hp.y
				if eye_meshes.size() > 0:
					var em: Mesh = eye_meshes[0]
					if em.get_surface_count() >= 1:
						var ey := MeshInstance3D.new()
						ey.name = "Eyes"
						ey.mesh = _submesh(em, _all_tris(em),
								Vector3(-hp.x, -(eye_cy + hp.y), -hp.z), false, "none")
						ey.material_override = _eye_mat()
						ey.position = Vector3(0.0, eye_cy, 0.0)
						hj.add_child(ey)
						_eyes_node = ey
				if pupil_meshes.size() > 0:
					var pm2: Mesh = pupil_meshes[0]
					if pm2.get_surface_count() >= 1:
						var pu := MeshInstance3D.new()
						pu.name = "Pupils"
						pu.mesh = _submesh(pm2, _all_tris(pm2),
								Vector3(-hp.x, -(eye_cy + hp.y), -hp.z), false, "none")
						pu.material_override = _pupil_mat()
						hj.add_child(pu)
						_pupils_node = pu
						# 眼珠不在正中：每只个体随机偏一点，一群动物就不会整整齐齐盯着同一处。
						# 偏移量按眼珠自身尺寸的 ±0.6 倍算 —— 眼白约是眼珠的三倍，
						# 这样最偏时眼珠仍整个落在眼白里，不会压到边缘的黑色描边上。
						# 只挪这一个节点，左右两眼一起动，方向必然一致（斜视的动物才难看）。
						var pb := pu.mesh.get_aabb().size
						var rng := RandomNumberGenerator.new()
						rng.seed = hash(str(get_instance_id()) + str(_kind))
						pu.position = Vector3(0.0,
								eye_cy + rng.randf_range(-pb.y * 0.55, pb.y * 0.55),
								rng.randf_range(-pb.z * 0.55, pb.z * 0.55))
	return true


## 眼白材质：**不受光照**（unshaded）。这是关键 —— 走普通受光材质时，背光侧的白
## 会被环境光压成灰蓝色，看着就不白；unshaded 直接输出顶点色，白天也是纯白，
## 夜里自带亮度，等于顺手做掉了「夜里两点亮光」。
func _eye_mat() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.albedo_color = Color(1, 1, 1)
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY
	# 眼睛是薄贴片，绕序靠不住（翻反了就一只眼消失），直接双面渲染最省事：
	# 背面永远在头内部，被头挡住，可见的只有正面那片。
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


## 眼珠材质：纯黑、同样不受光。受光材质会吃到高光/环境色，黑眼珠会发灰，
## 眼白和眼珠的对比就散了。
func _pupil_mat() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.albedo_color = Color(1, 1, 1)
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


## 遍历场景收集所有带网格的 MeshInstance3D，按节点名分拣：
## Head → 头部件，Eyes → 眼睛，其余 → 身体。
func _collect_mi(n: Node, body_out: Array, head_out: Array, eye_out: Array, pupil_out: Array) -> void:
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		var nm := String(n.name).to_lower()
		if nm.begins_with("pupil"):
			pupil_out.append((n as MeshInstance3D).mesh)
		elif nm.begins_with("eye"):
			eye_out.append((n as MeshInstance3D).mesh)
		elif nm.begins_with("head"):
			head_out.append((n as MeshInstance3D).mesh)
		else:
			body_out.append((n as MeshInstance3D).mesh)
	for c in n.get_children():
		_collect_mi(c, body_out, head_out, eye_out, pupil_out)


## 取一个网格全部三角形序号（配合 _submesh 整块摘出）。
func _all_tris(src: Mesh) -> Array:
	var arr := src.surface_get_arrays(0)
	var si = arr[Mesh.ARRAY_INDEX]
	var has_idx: bool = si != null and (si as PackedInt32Array).size() > 0
	var tri_n: int = int((si as PackedInt32Array).size() / 3) if has_idx \
			else int((arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3)
	var tris: Array = []
	for t in tri_n:
		tris.append(t)
	return tris


## GLB 里第一个带网格的 MeshInstance3D。模型是「根 + 1 个 MeshInstance3D」的
## 两层结构（块面库统一约定），但这里不写死层数，按节点类型找。
func _find_first_mi(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		return n as MeshInstance3D
	for c in n.get_children():
		var r := _find_first_mi(c)
		if r != null:
			return r
	return null


## 出生点 + 实例号 → 0..3 毛色变体。坐标哈希保证同一只动物重建后仍是同一档；
## 再混 instance_id，避免「同一地点出生的同种动物永远同色」。
func _fur_variant() -> int:
	var h := int(absf(global_position.x) * 977.0) + int(absf(global_position.z) * 1319.0)
	h = absi(h + get_instance_id())
	return h % FUR_VARIANTS.size()


## 变体 tint 叠 ±3% HSL 微差：同变体的不同个体也有细微冷暖/明度差别，
## 远看是"一群各有毛色的鹿"而不是"4 种复制品"。哈希自 instance_id，重建稳定。
func _jittered_tint(base: Color) -> Color:
	var h := absi(get_instance_id() * 2654435761)
	var jv := float(h % 1000) / 1000.0        # 明度 0..1
	var js := float((h / 1000) % 1000) / 1000.0  # 饱和 0..1
	var jh := float((h / 1000000) % 1000) / 1000.0  # 色相 0..1
	var c := base
	# ±3% 明度
	var lv := 1.0 + (jv - 0.5) * 0.06
	c = Color(c.r * lv, c.g * lv, c.b * lv, c.a)
	# ±3% 饱和：向灰度收/放一点
	var g := (c.r + c.g + c.b) / 3.0
	var sv := 1.0 + (js - 0.5) * 0.06
	c = Color(lerpf(g, c.r, sv), lerpf(g, c.g, sv), lerpf(g, c.b, sv), c.a)
	# ±3% 色相：微移 r/b 冷暖
	var hw := (jh - 0.5) * 0.06
	c = Color(c.r * (1.0 + hw), c.g, c.b * (1.0 - hw), c.a)
	return c


## 材料：GLB 自带 QuadVCOL（顶点色 + 无光照细节）。工程里所有块面件都要过一遍
## world_gen._fix_mesh_vcol() 那套设置，否则顶点色不参与 albedo，整只动物会发白。
## 这里对**副本**设置，不改共享资源 —— 世界里的采集物也用同一份材质。
func _animal_mat(src: Mesh) -> Material:
	var vi := _fur_variant()
	var key := "%s|%s|fur|%d" % [src.resource_name, _kind, vi]
	if _mat_cache.has(key):
		return _mat_cache[key]
	# 2026-11-19：改为 ShaderMaterial。StandardMaterial3D 的花纹只能靠顶点色，
	# 低模每个面一大块，花纹出不来；改走片元程序化后边界干净、也不涨面数。
	var m := ShaderMaterial.new()
	m.shader = load(CREATURE_SHADER) as Shader
	m.set_shader_parameter("base_tint", _jittered_tint(FUR_VARIANTS[vi]))
	m.set_shader_parameter("kind", KINDS.find(_kind))
	m.set_shader_parameter("style", PAT_STYLE)
	m.set_shader_parameter("pat_mix", 1.0)
	# 毛噪：尺度/对比度仍由 detail_tex.gd 的 FUR_KINDS 统一定义，
	# 避免同一种动物在贴图路线和 shader 路线上出现两套手感。
	var spec: Dictionary = DETAIL_TEX.FUR_KINDS.get(_kind, DETAIL_TEX.FUR_KINDS["deer"])
	m.set_shader_parameter("fur_scale", float(spec["scale"]))
	m.set_shader_parameter("fur_amp", clampf(float(spec["intensity"]) / 8.0 * 0.18, 0.0, 0.12))
	# 花纹的归一化基准：整只身体包围盒（含腿与尾）。头是独立网格，
	# 单独在 _build_from_glb 里按头自己的包围盒设 part=1。
	var bb := src.get_aabb()
	m.set_shader_parameter("body_min", bb.position)
	m.set_shader_parameter("body_size", bb.size)
	_mat_cache[key] = m
	return m


## 拆分入口。返回 {"legs": [{tris, hip, sx, sz}...], "body": [三角形序号...]}，
## 任何一步不合预期返回空字典（调用方退回程序化拼装）。
func _split_animal(src: Mesh) -> Dictionary:
	var arr := src.surface_get_arrays(0)
	var sv: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var si = arr[Mesh.ARRAY_INDEX]
	var has_idx: bool = si != null and (si as PackedInt32Array).size() > 0
	var idx: PackedInt32Array = si if has_idx else PackedInt32Array()
	var tri_n: int = int(idx.size() / 3) if has_idx else int(sv.size() / 3)
	if tri_n < 8:
		return {}

	# 并查集用普通 Array 而不是 PackedInt32Array：Packed 数组赋值即拷贝，
	# 传进函数改完不会回传，并查集会静默失效（踩过）。
	var parent: Array = []
	parent.resize(sv.size())
	for i in sv.size():
		parent[i] = i

	# 1) 按位置焊接：glTF 因法线不同会把一个盒子拆成多组顶点
	var weld: Dictionary = {}
	for i in sv.size():
		var v: Vector3 = sv[i]
		var key := "%d,%d,%d" % [
			roundi(v.x * 10000.0), roundi(v.y * 10000.0), roundi(v.z * 10000.0)]
		if weld.has(key):
			_uf_union(parent, i, int(weld[key]))
		else:
			weld[key] = i

	# 2) 同一个三角形的三个顶点必然连通
	for t in tri_n:
		var a: int = idx[t * 3] if has_idx else t * 3
		var b: int = idx[t * 3 + 1] if has_idx else t * 3 + 1
		var c: int = idx[t * 3 + 2] if has_idx else t * 3 + 2
		_uf_union(parent, a, b)
		_uf_union(parent, a, c)

	# 3) 按连通块收集三角形 + 包围盒
	var ymin := 1e20
	var ymax := -1e20
	for v in sv:
		ymin = minf(ymin, v.y)
		ymax = maxf(ymax, v.y)
	var h := ymax - ymin
	if h <= 0.0001:
		return {}
	var groups: Dictionary = {}
	for t in tri_n:
		var a: int = idx[t * 3] if has_idx else t * 3
		var root := _uf_find(parent, a)
		if not groups.has(root):
			groups[root] = {
				"tris": [],
				"min": Vector3(1e20, 1e20, 1e20),
				"max": Vector3(-1e20, -1e20, -1e20),
			}
		var g: Dictionary = groups[root]
		(g["tris"] as Array).append(t)
		for j in 3:
			var vi: int = idx[t * 3 + j] if has_idx else t * 3 + j
			var v: Vector3 = sv[vi]
			var mn: Vector3 = g["min"]
			var mx: Vector3 = g["max"]
			g["min"] = Vector3(minf(mn.x, v.x), minf(mn.y, v.y), minf(mn.z, v.z))
			g["max"] = Vector3(maxf(mx.x, v.x), maxf(mx.y, v.y), maxf(mx.z, v.z))

	# 4) 挑腿：贴地 + 足够高
	var legs: Array = []
	var rest: Array = []
	for key in groups.keys():
		var g: Dictionary = groups[key]
		var mn: Vector3 = g["min"]
		var mx: Vector3 = g["max"]
		var grounded: bool = mn.y < ymin + h * LEG_FOOT_EPS
		var tall: bool = (mx.y - mn.y) > h * LEG_MIN_SPAN
		if grounded and tall:
			var ctr := (mn + mx) * 0.5
			legs.append({
				"tris": g["tris"],
				# 髋部枢轴放在腿顶面中心：绕它转才是「整条腿绕髋摆动」，
				# 绕腿自身中心转会让腿从膝盖处穿出来（_pivot 注释里同一个理由）
				"hip": Vector3(ctr.x, mx.y, ctr.z),
				"sx": 1.0 if ctr.x >= 0.0 else -1.0,
				"sz": 1.0 if ctr.z >= 0.0 else -1.0,
			})
		else:
			rest.append(g)

	# 5) 挑尾巴：非腿块里，包围盒中心 z 落在「体积最大的躯干块后缘之外」的那些。
	# 狼尾是 3 节链条，按 z 从根到梢排序；认不出尾巴时 tail 为空数组，
	# 尾巴就留在躯干里不动 —— 不做尽力而为的猜测。
	var torso_min_z := 1e20
	var best_vol := -1.0
	for g in rest:
		var mn2: Vector3 = g["min"]
		var mx2: Vector3 = g["max"]
		var vol := (mx2.x - mn2.x) * (mx2.y - mn2.y) * (mx2.z - mn2.z)
		if vol > best_vol:
			best_vol = vol
			torso_min_z = mn2.z
	var body: Array = []
	var tail: Array = []
	for g in rest:
		var mn3: Vector3 = g["min"]
		var mx3: Vector3 = g["max"]
		var ctr3 := (mn3 + mx3) * 0.5
		if ctr3.z < torso_min_z:
			tail.append({"tris": g["tris"], "min": mn3, "max": mx3})
		else:
			for t in g["tris"]:
				body.append(t)
	tail.sort_custom(func(a, b): return (a["max"] as Vector3).z > (b["max"] as Vector3).z)
	return {"legs": legs, "body": body, "tail": tail}


## 把一个网格按「位置焊接 + 三角形连通」拆成连通块。
## 返回 [{tris: Array[int], min: Vector3, max: Vector3}, ...]；三角形太少返回空数组。
func _mesh_groups(src: Mesh) -> Array:
	var arr := src.surface_get_arrays(0)
	var sv: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var si = arr[Mesh.ARRAY_INDEX]
	var has_idx: bool = si != null and (si as PackedInt32Array).size() > 0
	var idx: PackedInt32Array = si if has_idx else PackedInt32Array()
	var tri_n: int = int(idx.size() / 3) if has_idx else int(sv.size() / 3)
	if tri_n < 4:
		return []
	var parent: Array = []
	parent.resize(sv.size())
	for i in sv.size():
		parent[i] = i
	var weld: Dictionary = {}
	for i in sv.size():
		var v: Vector3 = sv[i]
		var key := "%d,%d,%d" % [
			roundi(v.x * 10000.0), roundi(v.y * 10000.0), roundi(v.z * 10000.0)]
		if weld.has(key):
			_uf_union(parent, i, int(weld[key]))
		else:
			weld[key] = i
	for t in tri_n:
		var a: int = idx[t * 3] if has_idx else t * 3
		var b: int = idx[t * 3 + 1] if has_idx else t * 3 + 1
		var c: int = idx[t * 3 + 2] if has_idx else t * 3 + 2
		_uf_union(parent, a, b)
		_uf_union(parent, a, c)
	var groups: Dictionary = {}
	for t in tri_n:
		var a: int = idx[t * 3] if has_idx else t * 3
		var root := _uf_find(parent, a)
		if not groups.has(root):
			groups[root] = {
				"tris": [],
				"min": Vector3(1e20, 1e20, 1e20),
				"max": Vector3(-1e20, -1e20, -1e20),
			}
		var g: Dictionary = groups[root]
		(g["tris"] as Array).append(t)
		for j in 3:
			var vi: int = idx[t * 3 + j] if has_idx else t * 3 + j
			var v: Vector3 = sv[vi]
			var mn: Vector3 = g["min"]
			var mx: Vector3 = g["max"]
			g["min"] = Vector3(minf(mn.x, v.x), minf(mn.y, v.y), minf(mn.z, v.z))
			g["max"] = Vector3(maxf(mx.x, v.x), maxf(mx.y, v.y), maxf(mx.z, v.z))
	var out: Array = []
	for key in groups.keys():
		out.append(groups[key])
	return out


## 头网格里拆出两只耳朵。
## 判据：包围盒中心横向（|x| > 0.40 × 整只头半宽）且贴着头顶上缘
## （中心 y > 最大那块的头顶 - 0.02）。鹿角靠中线、獠牙在下半张脸，都不会命中；
## 认不出恰好 2 只（左右各一）就整只不拆，返回空数组。
func _split_ears(src: Mesh) -> Array:
	var groups := _mesh_groups(src)
	if groups.size() < 3:
		return []
	var top_y := -1e20
	var best_vol := -1.0
	var all_mn := Vector3(1e20, 1e20, 1e20)
	var all_mx := Vector3(-1e20, -1e20, -1e20)
	for g in groups:
		var mn: Vector3 = g["min"]
		var mx: Vector3 = g["max"]
		var vol := (mx.x - mn.x) * (mx.y - mn.y) * (mx.z - mn.z)
		if vol > best_vol:
			best_vol = vol
			top_y = mx.y
		all_mn = Vector3(minf(all_mn.x, mn.x), minf(all_mn.y, mn.y), minf(all_mn.z, mn.z))
		all_mx = Vector3(maxf(all_mx.x, mx.x), maxf(all_mx.y, mx.y), maxf(all_mx.z, mx.z))
	var half_w := (all_mx.x - all_mn.x) * 0.5
	var ears: Array = []
	var sides := {}
	for g in groups:
		var mn2: Vector3 = g["min"]
		var mx2: Vector3 = g["max"]
		var ctr := (mn2 + mx2) * 0.5
		if absf(ctr.x) > half_w * 0.40 and ctr.y > top_y - 0.02:
			var side := 1.0 if ctr.x >= 0.0 else -1.0
			if sides.has(side):
				return []
			sides[side] = true
			ears.append({"tris": g["tris"], "min": mn2, "max": mx2, "side": side})
	if ears.size() != 2:
		return []
	return ears


## 物种花纹：按「小块质心在包围盒里的相对位置 + 面法线」换色。
## 调用方已经把每个大面切成 nsub² 小格（见 _submesh），所以这里的一块
## 就是 MC 皮肤上的「一格」。region=body 用身体（含腿）的包围盒，
## region=head 用头的包围盒（头是独立网格），region=leg 按 body 规则处理。
## 三种动物的读法：
##   鹿   浅腹 + 脊背浅线 + 臀斑 + 体侧梅花斑
##   猪   脊背深带 + 体侧深斑 + 脸颊压深
##   狼   肩到臀的深色背鞍 + 浅色口鼻 + 眼周深色面罩
func _pattern(base: Color, fn: Vector3, fc: Vector3, bb: AABB, region: String) -> Color:
	if region == "leg":
		region = "body"
	var h := maxf(bb.size.y, 0.001)
	var ny := (fc.y - bb.position.y) / h          # 0 底 .. 1 顶
	var nx := 0.0
	if bb.size.x > 0.0001:
		nx = (fc.x - bb.position.x) / bb.size.x * 2.0 - 1.0   # -1 左 .. 1 右
	var nz := 0.0
	if bb.size.z > 0.0001:
		nz = (fc.z - bb.position.z) / bb.size.z   # 0 尾 .. 1 头（模型 +Z 朝头）
	match _kind:
		"deer":
			if region == "body":
				# 浅腹：所有个体都有，不是变体
				if fn.y < -0.45:
					base = base.lerp(FUR_CREAM, 0.34)
				# 脊背浅线：背顶整条提亮，远处最好认的轮廓
				if ny > 0.62 and absf(nx) < 0.62:
					base = base.lerp(Color(0.86, 0.82, 0.72), 0.30)
				# 臀部浅斑：尾根一块（MC 的鹿/羊屁股就是一块浅色）
				if nz < 0.20 and ny > 0.45:
					base = base.lerp(Color(0.92, 0.90, 0.84), 0.45)
				# 体侧梅花斑：按**世界坐标整数格**撒点 —— 同一格内所有小块同色，
				# 斑块边界才不会顺着三角对角线变成一片斜条。
				if fn.y > -0.55 and ny > 0.42 and ny < 0.90:
					if PAT_STYLE == 2:
						var kd := absi((int(fc.x * 7.0) + int(fc.y * 7.0) + int(fc.z * 7.0)) % 4)
						if kd == 0:
							base = base.lerp(Color(0.90, 0.87, 0.79), 0.50)
					elif absf(nx) > 0.35 and ny > 0.44 and ny < 0.72 and nz > 0.32 and nz < 0.80:
						# 大色块：体侧中段一块浅斑（MC 那种一整块的区涂）
						base = base.lerp(Color(0.88, 0.85, 0.76), 0.42)
			elif region == "head":
				if fn.y < -0.5:
					base = base.lerp(FUR_CREAM, 0.32)
		"boar":
			if region == "body":
				# 脊背深带：背顶压深、两侧留亮 —— 野猪的"黑背"
				if ny > 0.60 and absf(nx) < 0.75:
					base = Color(base.r * 0.52, base.g * 0.50, base.b * 0.47, base.a)
				# 体侧深斑：3D 整数格撒点（同上，避免斜条）
				if fn.y > -0.55 and ny > 0.40 and ny < 0.88 and PAT_STYLE == 2:
					var kb := absi((int(fc.x * 8.0) + int(fc.y * 8.0) + int(fc.z * 8.0)) % 5)
					if kb == 0:
						base = Color(base.r * 0.66, base.g * 0.64, base.b * 0.61, base.a)
				# 体侧深条纹：沿身体纵轴、按 z 整数带交替的深色竖带（野猪粗毛的深纹），
				# 只落在侧面，与脊背深带、斑点叠出层次。
				if PAT_STYLE == 2 and ny > 0.34 and ny < 0.90 and absf(nx) > 0.32:
					if (int(fc.z * 5.0) % 2) == 1:
						base = Color(base.r * 0.74, base.g * 0.72, base.b * 0.68, base.a)
				elif PAT_STYLE == 1 and absf(nx) > 0.35 and ny > 0.34 and ny < 0.58:
					# 大色块：体侧下缘一块略深的毛（野猪下半身毛色更深更粗）
					base = Color(base.r * 0.82, base.g * 0.79, base.b * 0.74, base.a)
				# 体侧浅肋：侧面中部一条略浅的横带 —— 野猪体侧毛比脊背浅，
				# 有了这条，侧面才有「深脊—浅肋—深腹」的层次，不然就是一整块黑。
				if absf(nx) > 0.35 and ny > 0.52 and ny < 0.68:
					base = base.lerp(Color(0.55, 0.48, 0.40), 0.28)
				# 下腹/腿侧略亮，拉开明度层次
				if ny < 0.34:
					base = base.lerp(Color(0.42, 0.37, 0.31), 0.35)
			elif region == "head":
				# 脸颊/眼周压深，吻部保持亮（野猪的脸本来就比身子深）
				if nz < 0.62 and ny > 0.35:
					base = Color(base.r * 0.68, base.g * 0.66, base.b * 0.63, base.a)
		"wolf":
			if region == "body":
				# 背鞍：从背顶一直包到侧面上部 —— 狼最好认的一条线
				if ny > 0.50 and fn.y > -0.30:
					base = Color(base.r * 0.58, base.g * 0.58, base.b * 0.60, base.a)
				# 体侧下部浅（腹侧奶油色）
				if ny < 0.40 or fn.y < -0.30:
					base = base.lerp(FUR_CREAM, 0.30)
				# 肩部深斑（狼肩上那块深色）
				if nz > 0.58 and nz < 0.80 and ny > 0.42:
					base = Color(base.r * 0.70, base.g * 0.70, base.b * 0.72, base.a)
			elif region == "head":
				if nz > 0.82:
					# 口鼻与下颌浅色
					base = base.lerp(FUR_CREAM, 0.55)
				elif nz > 0.42 and ny > 0.48 and ny < 0.94:
					# 眼周深色面罩
					base = Color(base.r * 0.58, base.g * 0.58, base.b * 0.60, base.a)
	return base


## 花纹细分的每边段数：1 = 不细分。躯干与头切 4×4（一块面 16 格），
## 腿切 2×2 —— 腿的面本来就小、数量又多，切细只会白白涨面数。
func _pattern_sub(region: String) -> int:
	# 花纹改由 shader 算以后不再需要切碎面片：直接 1，省掉 36 倍面数。
	if not PAT_IN_VERTEX:
		return 1
	match region:
		"head":
			return 6
		"body":
			return 6
		"leg":
			return 2
	return 1


## 参数网格上的一个子三角形：P(u,v) = a + (b-a)u + (c-a)v，u+v<=1。
## 颜色同步按重心插值，这样细分不会把原网格的渐变抹平。
func _fur_part(sv: PackedVector3Array, i0: int, i1: int, i2: int,
		c0: Color, c1: Color, c2: Color,
		u0: float, v0: float, u1: float, v1: float, u2: float, v2: float) -> Array:
	var a: Vector3 = sv[i0]
	var ab: Vector3 = sv[i1] - a
	var ac: Vector3 = sv[i2] - a
	var pa: Vector3 = a + ab * u0 + ac * v0
	var pb: Vector3 = a + ab * u1 + ac * v1
	var pc: Vector3 = a + ab * u2 + ac * v2
	var uu := (u0 + u1 + u2) / 3.0
	var vv := (v0 + v1 + v2) / 3.0
	var col := Color(
		c0.r + (c1.r - c0.r) * uu + (c2.r - c0.r) * vv,
		c0.g + (c1.g - c0.g) * uu + (c2.g - c0.g) * vv,
		c0.b + (c1.b - c0.b) * uu + (c2.b - c0.b) * vv,
		c0.a)
	return [pa, pb, pc, col]


## 从源网格里摘出指定三角形，重建成独立 ArrayMesh。
## offset 用来把「整只动物坐标」平移成「枢轴局部坐标」。
## 不做顶点复用（每个三角形独占 3 个顶点）：块面件本来就是平板着色，
## 共享顶点反而会把逐面明暗抹平，与 QuadVCOL 的风格不符。
func _submesh(src: Mesh, tris: Array, offset: Vector3, outward: bool = true,
		region: String = "body") -> Mesh:
	var arr := src.surface_get_arrays(0)
	var sv: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var sn: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var sc = arr[Mesh.ARRAY_COLOR]
	var si = arr[Mesh.ARRAY_INDEX]
	var has_idx: bool = si != null and (si as PackedInt32Array).size() > 0
	var idx: PackedInt32Array = si if has_idx else PackedInt32Array()
	var has_col: bool = sc != null and (sc as PackedColorArray).size() > 0
	var cols: PackedColorArray = sc if has_col else PackedColorArray()

	# 花纹判定用的包围盒：按**源网格全量**算，而不是按本次摘出的三角形。
	# 腿是单独摘出来的，但它的 sv 仍来自整只身体 —— 用全量包围盒才能保证腿和
	# 躯干共用同一套相对坐标（否则每条腿都以为自己是一整只动物）。
	var bmin := Vector3(1e20, 1e20, 1e20)
	var bmax := Vector3(-1e20, -1e20, -1e20)
	for v in sv:
		bmin = Vector3(minf(bmin.x, v.x), minf(bmin.y, v.y), minf(bmin.z, v.z))
		bmax = Vector3(maxf(bmax.x, v.x), maxf(bmax.y, v.y), maxf(bmax.z, v.z))
	var bb := AABB(bmin, bmax - bmin)

	# 花纹细分后每个三角形会变成 nsub² 个小三角形，输出容量按细分后算。
	var nsub := _pattern_sub(region)
	var cap := tris.size() * nsub * nsub
	var vout := PackedVector3Array()
	var nout := PackedVector3Array()
	var cout := PackedColorArray()
	var iout := PackedInt32Array()
	vout.resize(cap * 3)
	nout.resize(cap * 3)
	iout.resize(cap * 3)
	if has_col:
		cout.resize(cap * 3)
	# 绕序统一朝外（逐三角形，以「质心相对网格中心」为外向基准）。
	# 背景：build_char_mc.py 生成的 GLB 里，几何绕序与存储法线**整体反向**（实测
	# 144 个面里 0 个同向）。老办法「让几何法线去对齐存储法线」等于把整只动物翻成
	# 朝内：cull_back 一开，正面被剔掉，从外面直接看进体腔 —— 这就是「能看见生物体内」。
	# 现在不信 GLB 那套法线，改用几何法线 + 网格中心投票：盒体面质心天然在表面、
	# 指向外，MC 方块兽全是盒子，这个判据非常稳；法线也直接取面法线（平板着色本来
	# 就该逐面同一法线）。
	# 眼睛/瞳孔是薄贴片，要练双面渲染（outward=false 时跳过这一切）。
	# 外向基准必须按**每个方块**各用一个中心：整只共用一个中心时，尾巴这种伸出去
	# 的细长件（质心离中心很远、方向几乎是沿尾轴）会把侧面判成朝内，尾巴/腿会显示
	# 内壁。所以先按位置焊接做连通分量，每一件方块拿到自己的 aabb 中心。
	var pos_id := {}
	var vid := PackedInt32Array()
	vid.resize(sv.size())
	var pcount := 0
	for i in sv.size():
		var pk: Vector3 = sv[i].snapped(Vector3(0.0005, 0.0005, 0.0005))
		if pos_id.has(pk):
			vid[i] = int(pos_id[pk])
		else:
			pos_id[pk] = pcount
			vid[i] = pcount
			pcount += 1
	var uf: Array = []
	uf.resize(pcount)
	for i in pcount:
		uf[i] = i
	for t in tris:
		var tu: int = int(t) * 3
		var u0: int = idx[tu] if has_idx else tu
		var u1: int = idx[tu + 1] if has_idx else tu + 1
		var u2: int = idx[tu + 2] if has_idx else tu + 2
		_uf_union(uf, vid[u0], vid[u1])
		_uf_union(uf, vid[u1], vid[u2])
	# 每件方块（连通分量）的 aabb 中心
	var grp_center := {}
	for t in tris:
		var tg: int = int(t) * 3
		var g0: int = idx[tg] if has_idx else tg
		var g1: int = idx[tg + 1] if has_idx else tg + 1
		var g2: int = idx[tg + 2] if has_idx else tg + 2
		var root: int = int(uf[vid[g0]])
		if not grp_center.has(root):
			grp_center[root] = []
		var lst: Array = grp_center[root]
		for vi2 in [g0, g1, g2]:
			lst.append(sv[vi2])
	for root in grp_center.keys():
		var pts: Array = grp_center[root]
		var mnp := Vector3(1e20, 1e20, 1e20)
		var mxp := Vector3(-1e20, -1e20, -1e20)
		for p in pts:
			var pv: Vector3 = p
			mnp = Vector3(minf(mnp.x, pv.x), minf(mnp.y, pv.y), minf(mnp.z, pv.z))
		for p in pts:
			var pv2: Vector3 = p
			mxp = Vector3(maxf(mxp.x, pv2.x), maxf(mxp.y, pv2.y), maxf(mxp.z, pv2.z))
		grp_center[root] = (mnp + mxp) * 0.5
	var w := 0
	# P0-1 结构性变体：2=白腹（腹面提亮）、3=斑背（背面撒斑）。
	# 按**面法线 y**（已校准朝外）判腹/背；斑以面为单位（整面同斑），
	# 哈希混 instance_id 让不同个体斑纹不同、同一个体重建稳定。
	var fvar := _fur_variant()
	for t in tris:
		var tri: int = int(t) * 3
		var i0: int = idx[tri] if has_idx else tri
		var i1: int = idx[tri + 1] if has_idx else tri + 1
		var i2: int = idx[tri + 2] if has_idx else tri + 2
		var geo := (sv[i1] - sv[i0]).cross(sv[i2] - sv[i0])
		var flip := false
		if outward and geo.length_squared() > 1e-12:
			var cen := (sv[i0] + sv[i1] + sv[i2]) / 3.0
			var root2: int = int(uf[vid[i0]])
			var bc: Vector3 = grp_center.get(root2, cen)
			var dv := cen - bc
			if dv.length_squared() > 1e-9:
				flip = geo.normalized().dot(dv.normalized()) < 0.0
		# 平板着色：一格里三条顶点用同一个面法线（flip 后几何法线方向随之反转）
		var fn := geo.normalized() if geo.length_squared() > 1e-12 else Vector3.UP
		if flip:
			fn = -fn
		var c0: Color = cols[i0] if has_col and cols.size() > i0 else Color.WHITE
		var c1: Color = cols[i1] if has_col and cols.size() > i1 else Color.WHITE
		var c2: Color = cols[i2] if has_col and cols.size() > i2 else Color.WHITE
		# 面内细分：一个大面（躯干盒子只有 6 个面）切成 nsub² 格，
		# 每格独立判花纹 —— 否则「整面换色」只会得到半只动物另一个颜色。
		var parts: Array = []
		if nsub > 1:
			var ns := float(nsub)
			var ab: Vector3 = sv[i1] - sv[i0]
			var ac: Vector3 = sv[i2] - sv[i0]
			# 参数网格三分法：朝上三角（i+j<=N-1）+ 朝下三角（i+j<=N-2），
			# 一个面正好切成 N² 块 —— 多切少切都会让输出越界。
			# **同一格的两个三角共用判色中心**，否则相邻三角各自取色，
			# 花纹就变成一片三角碎片（马赛克玻璃）而不是方块皮肤上的格。
			for jj in nsub:
				for ii in nsub:
					var u0 := float(ii) / ns
					var v0 := float(jj) / ns
					var u1 := float(ii + 1) / ns
					var v1 := float(jj + 1) / ns
					var jcen: Vector3 = sv[i0] + ab * ((u0 + u1) * 0.5) + ac * ((v0 + v1) * 0.5)
					if ii + jj <= nsub - 1:
						var tp: Array = _fur_part(sv, i0, i1, i2, c0, c1, c2, u0, v0, u1, v0, u0, v1)
						parts.append([tp[0], tp[1], tp[2], tp[3], jcen])
					if ii + jj <= nsub - 2:
						var bt: Array = _fur_part(sv, i0, i1, i2, c0, c1, c2, u1, v0, u1, v1, u0, v1)
						parts.append([bt[0], bt[1], bt[2], bt[3], jcen])
		else:
			parts.append([sv[i0], sv[i1], sv[i2],
					Color((c0.r + c1.r + c2.r) / 3.0, (c0.g + c1.g + c2.g) / 3.0,
							(c0.b + c1.b + c2.b) / 3.0, c0.a),
					(sv[i0] + sv[i1] + sv[i2]) / 3.0])
		for part in parts:
			var pa: Vector3 = part[0]
			var pb: Vector3 = part[1]
			var pc: Vector3 = part[2]
			var base_col: Color = part[3]
			var cenp: Vector3 = part[4]
			var vv := [pa, pb, pc]
			if flip:
				vv = [pa, pc, pb]
			# 斑背：整块判定。法线朝上（背/头顶）且哈希命中 → 这一格压暗成斑。
			var spot := false
			if fvar == 3 and fn.y > 0.6:
				var sh := absi(int(cenp.x * 917.0) + int(cenp.y * 577.0) + int(cenp.z * 389.0) + get_instance_id())
				spot = (sh % 7) == 0
			for j2 in 3:
				var p3: Vector3 = vv[j2]
				vout[w] = p3 + offset
				# 双面贴片（眼睛）保留源法线，纯平面着色会随视角明暗跳变
				if outward:
					nout[w] = fn
				else:
					nout[w] = sn[i0] if sn.size() > i0 else fn
				if has_col:
					var c := base_col
					# 白腹：朝下的面（腹底/颌下/颈下）向奶油色提亮
					if fvar == 2 and fn.y < -0.5:
						c = c.lerp(FUR_CREAM, 0.35)
					if spot:
						c = Color(c.r * 0.78, c.g * 0.78, c.b * 0.78, c.a)
					# 物种花纹：按这一格的质心位置换色。
					if PAT_IN_VERTEX and region != "none":
						c = _pattern(c, fn, cenp, bb, region)
					cout[w] = c
				iout[w] = w
				w += 1

	var out := []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = vout
	out[Mesh.ARRAY_NORMAL] = nout
	if has_col:
		out[Mesh.ARRAY_COLOR] = cout
	out[Mesh.ARRAY_INDEX] = iout
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out)
	m.surface_set_material(0, src.surface_get_material(0))
	# 毛噪微纹理走 uv1_triplanar（采 TEXCOORD_1），而 GLB 没有 UV。
	# 不烘这一步，毛噪就是常量采样：整只动物一个随机明暗、没有毛丝颗粒。
	# 烘对象空间 UV：枢轴局部坐标只有零点几米，mip 导数稳定；
	# 腿摆动时毛噪跟着腿走，不会「贴图游泳」。
	DETAIL_TEX.ensure_uv1(m)
	# 描边壳直接用**这份可视网格本身**（上面已把绕序统一成朝外）。
	# 早先这里另存了一份「原始绕序」副本喂给 char_outline，理由是玩家 GLB 在原始
	# 绕序上描边是对的；但生物的 GLB 出自 build_char_mc.py，绕序约定与玩家相反 ——
	# 壳拿到的是朝内的三角形，`cull_front` 保留下来的正好是**朝向镜头的那一侧**，
	# 外推 2 px 后整片盖在身体前面：整只动物只剩一层墨色剪影，看上去像"透明的空壳"。
	# 绕序修好以后，壳和身体共用同一套外向三角形，`cull_front` 才会只画背面。
	return m


func _uf_find(p: Array, i: int) -> int:
	var n := i
	while int(p[n]) != n:
		p[n] = int(p[int(p[n])])
		n = int(p[n])
	return n


func _uf_union(p: Array, a: int, b: int) -> void:
	var ra := _uf_find(p, a)
	var rb := _uf_find(p, b)
	if ra != rb:
		p[rb] = ra


# ================================================================ 存档
## 只存「重新读档后还得一模一样」的东西：种类、位置、血量。
## 状态机不存 —— 读档时生物应该是「本来就在那儿」，而不是「正在追你」。
func save_state() -> Dictionary:
	return {
		"kind": _kind,
		"pos": [global_position.x, global_position.y, global_position.z],
		"hp": _hp,
	}

func load_state(d: Dictionary) -> void:
	if d.is_empty():
		return
	var k := String(d.get("kind", _kind))
	if SPEC.has(k) and k != _kind:
		_kind = k
		_apply_spec()
		if _built:
			_rebuild()
	# 血量至少留 1：否则读档会立刻弹出尸体动画，读档变成"看自己杀了什么"
	_hp = maxf(1.0, float(d.get("hp", _hp)))
	var p = d.get("pos", null)
	if p is Array and (p as Array).size() >= 3:
		var a := p as Array
		global_position = Vector3(float(a[0]), float(a[1]), float(a[2]))
	elif p is Vector3:
		global_position = p as Vector3
	_home = global_position
	_target = global_position
	_state = State.WANDER
	_state_t = 0.0
	# 读档时把受击残留也清掉：带着硬直/击退读进新位置会让动物一落地就滑出去
	_stun_t = 0.0
	_knock = Vector3.ZERO


# ================================================================ 重新建模：丑萌 / 怪诞三兽（2026-12-07）
## 上面那套放样外形（LOFT / STANCE / MASS / DS_PROP + _loft_z / _loft_y）**整段保留作参考**，
## 这一段是另起的一套模型：一张新参数表 + 一套新几何（路径放样 _g_tube）。
##
## 新几何和旧放样的区别：
##   旧的是「沿固定轴的一串椭圆环」—— 躯干只能沿 Z、腿只能沿 Y，弯的地方要另外叠一层
##   「静止倾角」去修；新的沿**任意折线**生成管体，截面始终垂直于路径走向，
##   驼背、垂腹、S 形颈、骨节、歪角全部直接写在路径里。
##
## 造型目标（丑萌 + 怪诞 + 卡通但不明亮）：
##   头比身子还宽、吻短、腮下垂、地包天；左右不对称（大小眼 / 一只耳耷拉 / 断角 / 长短牙）；
##   细腿 + 骨节 + 大蹄；针尖瞳孔 + 半垂眼睑 + 黑眼圈；配色全是压过饱和的浊色。
const REDO_GROT := true

## 每只的造型表（米 / 弧度，未缩放的根空间：+Z 朝头、+Y 向上、脚底 y=0）。
##   k          整只等比缩放（落在原来那一档尺寸上，碰撞胶囊与攻击距离不用改）
##   c_*        各部件的毛色（写进顶点色；着色器再叠背脊/腹面/斑）
##   body/neck  躯干 / 颈的路径：每点 [x, y, z, 半宽, 上半径, 下半径]
##   head       头的路径（**头框坐标**：原点 = 头心，+Z = 吻端）
##   head_at / head_rot  头框的位置（根空间）与静止姿态（俯仰 / 偏转 / 歪头）
##   nose       [中心, 半径]（头框坐标）
##   jaw        地包天下颌的路径（头框坐标）
##   teeth      下颌门牙：每颗 [x, y, z, 高]
##   eyes       [左(+x), 右(-x)]：每只 [中心, 半径, 瞳孔半角(度), 瞳孔前偏, 睁眼角(弧度)]
##   ears       [左, 右] 各一条路径（头框坐标）
##   horns      鹿角 / 獠牙：任意多条路径，每点 [x, y, z, 半径]
##   leg        腿：髋 / 膝 / 蹄的根空间位置 + 各段半径 + 蹄尺寸 + 四脚错位
##   tail       尾：枢轴 / 段数 / 每段长 / 根半径 / 静止下垂角 / 逐段下垂比例
const GROT := {
	"deer": {
		"k": 1.0, "graze_k": 3.0, "head_k": 1.25,
		"c_body": Color(0.250, 0.175, 0.100),
		"c_head": Color(0.262, 0.188, 0.112),
		"c_leg": Color(0.150, 0.110, 0.075),
		"c_ear": Color(0.225, 0.158, 0.092),
		"c_hoof": Color(0.055, 0.046, 0.038),
		"c_bone": Color(0.560, 0.520, 0.420),
		"c_nose": Color(0.085, 0.068, 0.066),
		"c_mouth": Color(0.105, 0.075, 0.062),
		"c_lid": Color(0.130, 0.092, 0.062),
		"c_rim": Color(0.095, 0.072, 0.058),
		"c_sclera": Color(0.860, 0.830, 0.740),
		"rim": false,
		# 躯干：肩高 0.92 的正常四足体型（不再是 Q 版的小豆子）
		"body": [
			[0.0, 0.750, -0.420, 0.070, 0.070, 0.080],
			[0.0, 0.740, -0.340, 0.155, 0.145, 0.165],
			[0.0, 0.725, -0.180, 0.195, 0.175, 0.205],
			[0.0, 0.715, 0.000, 0.205, 0.185, 0.225],
			[0.0, 0.725, 0.180, 0.205, 0.195, 0.225],
			[0.0, 0.745, 0.340, 0.165, 0.165, 0.185],
			[0.0, 0.765, 0.420, 0.085, 0.085, 0.095],
		],
		# 颈：从胸口斜着伸上去，啃草时整段往下转，头才够得到草面
		"neck_at": Vector3(0.0, 0.745, 0.320),
		"neck": [
			[0.0, 0.745, 0.320, 0.118, 0.118, 0.118],
			[0.0, 0.880, 0.420, 0.105, 0.105, 0.105],
			[0.0, 1.020, 0.520, 0.095, 0.095, 0.095],
		],
		# 头：宽而钝的圆颅 + 一小段吻（眼睛留在正面看得见的位置）
		"head_at": Vector3(0.0, 1.120, 0.580),
		"head_rot": Vector3(0.10, 0.05, 0.06),
		"head": [
			[0.0, 0.000, -0.170, 0.090, 0.090, 0.090],
			[0.0, 0.010, -0.090, 0.150, 0.135, 0.130],
			[0.0, 0.000, 0.000, 0.165, 0.145, 0.140],
			[0.0, -0.005, 0.080, 0.155, 0.135, 0.135],
			[0.0, -0.020, 0.140, 0.120, 0.105, 0.112],
			[0.0, -0.035, 0.185, 0.082, 0.070, 0.080],
		],
		"nose": [Vector3(0.0, -0.030, 0.197), Vector3(0.052, 0.044, 0.030)],
		"mouth": [Vector3(0.0, -0.095, 0.185), Vector3(0.040, 0.011, 0.018)],
		"eyes": [
			[Vector3(0.105, 0.035, 0.100), 0.052, 32.0, 0.62, 0.46],
			[Vector3(-0.105, 0.035, 0.100), 0.054, 34.0, 0.66, 0.46],
		],
		"ears": [
			[[0.105, 0.060, -0.070, 0.035, 0.014, 0.014],
			 [0.185, 0.130, -0.085, 0.055, 0.018, 0.018],
			 [0.235, 0.165, -0.092, 0.045, 0.015, 0.015],
			 [0.262, 0.190, -0.096, 0.015, 0.007, 0.007]],
			[[-0.105, 0.060, -0.070, 0.035, 0.014, 0.014],
			 [-0.185, 0.130, -0.085, 0.055, 0.018, 0.018],
			 [-0.235, 0.165, -0.092, 0.045, 0.015, 0.015],
			 [-0.262, 0.190, -0.096, 0.015, 0.007, 0.007]],
		],
		# 一对小树枝角
		"horns": [
			[[0.060, 0.130, -0.050, 0.022], [0.100, 0.240, -0.070, 0.018], [0.090, 0.330, -0.040, 0.009]],
			[[0.100, 0.240, -0.070, 0.012], [0.150, 0.290, -0.020, 0.006]],
			[[-0.060, 0.130, -0.050, 0.022], [-0.100, 0.240, -0.070, 0.018], [-0.090, 0.330, -0.040, 0.009]],
			[[-0.100, 0.240, -0.070, 0.012], [-0.150, 0.290, -0.020, 0.006]],
		],
		"leg": {
			"hip_f": Vector3(0.110, 0.600, 0.210), "hip_b": Vector3(0.120, 0.600, -0.270),
			"knee_f": Vector3(0.110, 0.330, 0.230), "knee_b": Vector3(0.120, 0.340, -0.330),
			"foot_f": Vector3(0.110, 0.060, 0.210), "foot_b": Vector3(0.120, 0.060, -0.270),
			"r_top": 0.072, "r_mid": 0.048, "r_knob": 0.048, "r_shin": 0.038, "r_ankle": 0.040,
			"hoof": Vector3(0.052, 0.055, 0.058),
			"stag": [0.020, -0.024, -0.022, 0.026],
		},
		"tail": {"at": Vector3(0.0, 0.770, -0.425), "n": 1, "len": 0.100, "r": 0.036,
				"rest": -0.90, "k": 0.35},
	},
	"boar": {
		"k": 1.0, "graze_k": 1.6, "head_k": 1.15,
		"c_body": Color(0.175, 0.125, 0.080),
		"c_head": Color(0.182, 0.132, 0.086),
		"c_leg": Color(0.105, 0.080, 0.058),
		"c_ear": Color(0.165, 0.118, 0.076),
		"c_hoof": Color(0.050, 0.042, 0.036),
		"c_bone": Color(0.620, 0.580, 0.480),
		"c_nose": Color(0.300, 0.225, 0.195),
		"c_mouth": Color(0.085, 0.062, 0.052),
		"c_lid": Color(0.085, 0.062, 0.045),
		"c_rim": Color(0.080, 0.060, 0.048),
		"c_sclera": Color(0.840, 0.800, 0.680),
		"rim": false,
		# 躯干：一截粗木桶，肩高 0.70
		"body": [
			[0.0, 0.490, -0.430, 0.080, 0.080, 0.090],
			[0.0, 0.480, -0.330, 0.190, 0.170, 0.190],
			[0.0, 0.470, -0.100, 0.250, 0.220, 0.250],
			[0.0, 0.470, 0.100, 0.260, 0.230, 0.250],
			[0.0, 0.470, 0.280, 0.220, 0.200, 0.220],
			[0.0, 0.460, 0.380, 0.120, 0.110, 0.120],
		],
		"neck_at": Vector3(0.0, 0.470, 0.330),
		"neck": [
			[0.0, 0.470, 0.330, 0.135, 0.135, 0.135],
			[0.0, 0.480, 0.430, 0.130, 0.130, 0.130],
		],
		"head_at": Vector3(0.0, 0.490, 0.520),
		"head_rot": Vector3(0.08, -0.04, -0.05),
		"head": [
			[0.0, 0.000, -0.150, 0.130, 0.120, 0.120],
			[0.0, 0.010, -0.050, 0.175, 0.150, 0.150],
			[0.0, 0.000, 0.060, 0.170, 0.140, 0.150],
			[0.0, -0.015, 0.140, 0.140, 0.115, 0.125],
			[0.0, -0.030, 0.220, 0.120, 0.100, 0.105],
			[0.0, -0.035, 0.280, 0.110, 0.090, 0.095],
		],
		# 鼻盘：还是占半张脸（丑萌的招牌），但不再是整只头
		"nose": [Vector3(0.0, -0.035, 0.295), Vector3(0.105, 0.090, 0.030)],
		"nostrils": [[Vector3(0.040, -0.030, 0.320), Vector3(0.020, 0.030, 0.012)],
				[Vector3(-0.040, -0.030, 0.320), Vector3(0.020, 0.030, 0.012)]],
		"eyes": [
			[Vector3(0.110, 0.070, 0.090), 0.046, 32.0, 0.60, 0.46],
			[Vector3(-0.110, 0.070, 0.090), 0.048, 34.0, 0.64, 0.46],
		],
		"ears": [
			[[0.115, 0.100, -0.060, 0.045, 0.016, 0.016],
			 [0.155, 0.170, -0.070, 0.060, 0.020, 0.020],
			 [0.185, 0.220, -0.078, 0.040, 0.014, 0.014],
			 [0.200, 0.250, -0.082, 0.014, 0.007, 0.007]],
			[[-0.115, 0.100, -0.060, 0.045, 0.016, 0.016],
			 [-0.155, 0.170, -0.070, 0.060, 0.020, 0.020],
			 [-0.185, 0.220, -0.078, 0.040, 0.014, 0.014],
			 [-0.200, 0.250, -0.082, 0.014, 0.007, 0.007]],
		],
		# 一对小獠牙
		"horns": [
			[[0.075, -0.095, 0.230, 0.022], [0.125, -0.050, 0.265, 0.016], [0.140, 0.000, 0.278, 0.007]],
			[[-0.075, -0.095, 0.230, 0.022], [-0.130, -0.045, 0.270, 0.016], [-0.148, 0.010, 0.282, 0.007]],
		],
		"leg": {
			"hip_f": Vector3(0.130, 0.340, 0.180), "hip_b": Vector3(0.130, 0.340, -0.240),
			"knee_f": Vector3(0.130, 0.200, 0.200), "knee_b": Vector3(0.130, 0.190, -0.280),
			"foot_f": Vector3(0.130, 0.060, 0.180), "foot_b": Vector3(0.130, 0.060, -0.240),
			"r_top": 0.070, "r_mid": 0.050, "r_knob": 0.050, "r_shin": 0.042, "r_ankle": 0.044,
			"hoof": Vector3(0.055, 0.050, 0.060),
			"stag": [0.018, -0.022, -0.020, 0.024],
		},
		"tail": {"at": Vector3(0.0, 0.510, -0.435), "n": 2, "len": 0.070, "r": 0.018,
				"rest": -0.40, "k": 0.90},
	},
	"wolf": {
		"k": 1.0, "graze_k": 1.6, "head_k": 1.20,
		"c_body": Color(0.205, 0.220, 0.215),
		"c_head": Color(0.215, 0.230, 0.225),
		"c_leg": Color(0.125, 0.135, 0.130),
		"c_ear": Color(0.190, 0.205, 0.200),
		"c_hoof": Color(0.055, 0.050, 0.048),
		"c_bone": Color(0.620, 0.600, 0.500),
		"c_nose": Color(0.060, 0.055, 0.055),
		"c_mouth": Color(0.075, 0.068, 0.066),
		"c_lid": Color(0.075, 0.080, 0.078),
		"c_rim": Color(0.085, 0.090, 0.088),
		"c_sclera": Color(0.860, 0.830, 0.700),
		"rim": false,
		# 躯干：前胸深、后腰收，肩高 0.70
		"body": [
			[0.0, 0.550, -0.430, 0.070, 0.070, 0.080],
			[0.0, 0.540, -0.330, 0.145, 0.135, 0.145],
			[0.0, 0.530, -0.120, 0.180, 0.155, 0.170],
			[0.0, 0.530, 0.090, 0.190, 0.165, 0.200],
			[0.0, 0.550, 0.260, 0.170, 0.165, 0.185],
			[0.0, 0.570, 0.360, 0.095, 0.095, 0.105],
		],
		"neck_at": Vector3(0.0, 0.600, 0.255),
		"neck": [
			[0.0, 0.600, 0.255, 0.120, 0.120, 0.120],
			[0.0, 0.680, 0.335, 0.105, 0.105, 0.105],
			[0.0, 0.750, 0.410, 0.095, 0.095, 0.095],
		],
		# 头：宽颅 + 锥形嘴
		"head_at": Vector3(0.0, 0.800, 0.500),
		"head_rot": Vector3(0.08, 0.06, 0.06),
		"head": [
			[0.0, 0.000, -0.150, 0.110, 0.100, 0.100],
			[0.0, 0.015, -0.060, 0.150, 0.130, 0.125],
			[0.0, 0.005, 0.030, 0.150, 0.125, 0.125],
			[0.0, -0.010, 0.095, 0.120, 0.100, 0.105],
			[0.0, -0.020, 0.155, 0.092, 0.076, 0.085],
			[0.0, -0.025, 0.205, 0.072, 0.060, 0.070],
		],
		"nose": [Vector3(0.0, -0.020, 0.220), Vector3(0.046, 0.038, 0.027)],
		"mouth": [Vector3(0.0, -0.080, 0.207), Vector3(0.038, 0.010, 0.016)],
		"eyes": [
			[Vector3(0.100, 0.045, 0.060), 0.046, 32.0, 0.62, 0.46],
			[Vector3(-0.100, 0.045, 0.060), 0.048, 34.0, 0.66, 0.46],
		],
		"ears": [
			[[0.090, 0.105, -0.050, 0.045, 0.016, 0.016],
			 [0.118, 0.170, -0.058, 0.060, 0.020, 0.020],
			 [0.138, 0.225, -0.066, 0.042, 0.014, 0.014],
			 [0.150, 0.262, -0.072, 0.012, 0.006, 0.006]],
			[[-0.090, 0.105, -0.050, 0.045, 0.016, 0.016],
			 [-0.118, 0.170, -0.058, 0.060, 0.020, 0.020],
			 [-0.138, 0.225, -0.066, 0.042, 0.014, 0.014],
			 [-0.150, 0.262, -0.072, 0.012, 0.006, 0.006]],
		],
		"horns": [],
		"leg": {
			"hip_f": Vector3(0.100, 0.440, 0.190), "hip_b": Vector3(0.100, 0.440, -0.250),
			"knee_f": Vector3(0.100, 0.250, 0.210), "knee_b": Vector3(0.100, 0.240, -0.310),
			"foot_f": Vector3(0.100, 0.060, 0.190), "foot_b": Vector3(0.100, 0.060, -0.250),
			"r_top": 0.066, "r_mid": 0.045, "r_knob": 0.045, "r_shin": 0.037, "r_ankle": 0.038,
			"hoof": Vector3(0.055, 0.055, 0.066),
			"stag": [0.022, -0.026, -0.024, 0.028],
		},
		"tail": {"at": Vector3(0.0, 0.560, -0.435), "n": 3, "len": 0.130, "r": 0.055,
				"rest": -0.55, "k": 0.50},
	},
}

## 每只眼睛的睁眼角（弧度）。放样路线不填，动画里缺省就是 LID_OPEN。
var _lid_open: Array[float] = []


## 建一整只新模型。返回 false 表示参数缺失，调用方退回放样 / GLB 路线。
func _build_grot() -> bool:
	if not GROT.has(_kind):
		return false
	var P: Dictionary = GROT[_kind]
	_flash_mats.clear()
	_lid_open.clear()
	_g_material()
	var k := float(P.get("k", 1.0))
	var root := Node3D.new()
	root.name = "Loft"
	root.scale = Vector3(k, k, k)
	_visual.add_child(root)
	_outline_k = k
	_graze_k = float(P.get("graze_k", 1.0))
	var c_body: Color = P["c_body"]
	var c_head: Color = P["c_head"]
	var c_leg: Color = P["c_leg"]
	var c_ear: Color = P["c_ear"]
	var m_bone := _loft_flat_mat(P["c_bone"])
	var m_nose := _loft_flat_mat(P["c_nose"])
	var m_hoof := _loft_flat_mat(P["c_hoof"])
	var m_lid := _loft_flat_mat(P["c_lid"])
	var m_rim := _loft_flat_mat(P["c_rim"])
	var white := Color(1.0, 1.0, 1.0)

	# ---- 躯干 ----
	_g_tube(root, P["body"], "Body", 0, null, 12, Vector3.UP, Vector3.ZERO, c_body)

	# ---- 颈（枢轴 = head 关节）→ 头框 → 头 ----
	# 颈的弯直接写在路径里，枢轴保持零旋转，动画写 rotation.x 才是「相对静止姿态」。
	var neck_at: Vector3 = P["neck_at"]
	var neck := _pivot(root, "head", neck_at)
	_g_tube(neck, P["neck"], "Neck", 0, null, 10, Vector3.UP, neck_at, c_body)
	var hf := Node3D.new()
	hf.name = "HeadFrame"
	hf.position = (P["head_at"] as Vector3) - neck_at
	hf.rotation = P["head_rot"]
	# 头框整体再放大一档（眼睛 / 耳朵 / 角 / 下颌一起放大），头身比最后一步就靠它
	var hk := float(P.get("head_k", 1.0))
	hf.scale = Vector3(hk, hk, hk)
	neck.add_child(hf)
	_g_tube(hf, P["head"], "HeadMesh", 1, null, 12, Vector3.UP, Vector3.ZERO, c_head)
	var nose: Array = P["nose"]
	_loft_ball(hf, nose[0], nose[1], 8, "Nose", m_nose, white)
	var nostrils: Array = P.get("nostrils", [])
	for i in nostrils.size():
		var nq: Array = nostrils[i]
		_loft_ball(hf, nq[0], nq[1], 6, "Nostril%d" % i,
				_loft_flat_mat(Color(0.070, 0.052, 0.048)), white)
	# 地包天下颌 + 门牙（呆萌轮关掉：嘴改成吻端下面一道小小的深色）
	if P.has("jaw"):
		# 下颌给一个比头浅一档的脏色：它整条都压在头的真实阴影里，用头色会黑成一块板
		_g_tube(hf, P["jaw"], "Jaw", 1, null, 8, Vector3.UP, Vector3.ZERO,
				P.get("c_jaw", c_head))
	var teeth: Array = P.get("teeth", [])
	for i in teeth.size():
		var tq: Array = teeth[i]
		var tb := Vector3(float(tq[0]), float(tq[1]), float(tq[2]))
		_g_rod(hf, tb, tb + Vector3(0.0, float(tq[3]), 0.0), 0.016, 0.009, 6,
				"Tooth%d" % i, m_bone)
	if P.has("mouth"):
		var mq: Array = P["mouth"]
		var mm := _loft_ball(hf, mq[0], mq[1], 8, "Mouth",
				_loft_flat_mat(P.get("c_mouth", Color(0.085, 0.062, 0.052))), white)
		mm.set_meta(&"no_outline", true)

	# ---- 耳朵（外倾 / 耷拉都写在路径里，枢轴零旋转）----
	var ears: Array = P["ears"]
	for i in ears.size():
		var s := 1.0 if i == 0 else -1.0
		var tag := "L" if i == 0 else "R"
		var ep_path: Array = ears[i]
		var e0 := Vector3(float(ep_path[0][0]), float(ep_path[0][1]), float(ep_path[0][2]))
		var ep := _pivot(hf, "ear_" + tag.to_lower(), e0)
		_g_tube(ep, ep_path, "EarMesh" + tag, 4, null, 8, Vector3.BACK, e0, c_ear)
		_ear_nodes.append(ep)
		_ear_sign.append(s)

	# ---- 角 / 獠牙（细棒不参与描边：反壳比棒本身还粗）----
	var horns: Array = P.get("horns", [])
	for i in horns.size():
		var hp: Array = horns[i]
		var hm := _g_tube(hf, hp, "Horn%d" % i, 4, m_bone, 6, Vector3.BACK, Vector3.ZERO, white)
		hm.set_meta(&"no_outline", true)

	# ---- 眼睛：黑眼圈 + 鼓出来的眼白 + 针尖瞳孔 + 半垂眼睑 ----
	_eye_white_col = P["c_sclera"]
	_eye_white_mat = _loft_eye_mat(_eye_white_col)
	_eye_pupil_mat = _loft_eye_mat(_pupil_col)
	_eye_glint_mat = _loft_eye_mat(Color(1.0, 1.0, 1.0))
	var eyes: Array = P["eyes"]
	for i in eyes.size():
		var e: Array = eyes[i]
		var s := 1.0 if i == 0 else -1.0
		var tag := "L" if i == 0 else "R"
		var ec: Vector3 = e[0]
		var er := Vector3.ONE * float(e[1])
		# 黑眼圈：比眼球大一圈、往头里缩一点，只在眼球四周露出一圈深色。
		# 表里 rim=false 就整只不建（呆萌轮不要黑眼圈，那是「诡异」的主要来源）。
		if bool(P.get("rim", true)):
			var rim := _loft_ball(hf, ec - Vector3(s, 0.0, 0.0) * (er.x * 0.26), er * 1.14, 10,
					"EyeRim" + tag, m_rim, white)
			rim.set_meta(&"no_outline", true)
		_loft_ball(hf, ec, er, 10, "EyeWhite" + tag, _eye_white_mat, white)
		var pdeg := float(e[2])
		# 瞳孔朝「外 + 前」：只朝外的话正面看不见瞳孔，就成了一对翻白的死鱼眼
		var pdir := Vector3(0.75 * s, -0.05, float(e[3])).normalized()
		var pup := _loft_cap(hf, ec, er, pdir, deg_to_rad(pdeg), 1.03, 10,
				"EyePupil" + tag, _eye_pupil_mat, white)
		pup.set_meta(&"no_outline", true)
		var gdir := (pdir + Vector3(0.0, 0.22, 0.08) * (pdeg / 30.0)).normalized()
		var gl := _loft_cap(hf, ec, er, gdir, deg_to_rad(pdeg * 0.37), 1.055, 8,
				"EyeGlint" + tag, _eye_glint_mat, white)
		gl.set_meta(&"no_outline", true)
		var lp := Node3D.new()
		lp.name = "Lid" + tag
		lp.position = ec
		hf.add_child(lp)
		_loft_cap(lp, Vector3.ZERO, er * 1.10, Vector3.UP, deg_to_rad(78.0), 1.0, 10,
				"LidMesh" + tag, m_lid)
		var lo := float(e[4])
		lp.rotation.z = s * lo
		_lid_nodes.append(lp)
		_lid_sign.append(s)
		_lid_open.append(lo)

	# ---- 腿：髋枢轴 → 上段 → 膝枢轴 → 下段 + 蹄 ----
	var L: Dictionary = P["leg"]
	var stag: Array = L.get("stag", [])
	var hoof_r: Vector3 = L["hoof"]
	for quad in [[1.0, 1.0], [-1.0, 1.0], [1.0, -1.0], [-1.0, -1.0]]:
		var sx: float = quad[0]
		var sz: float = quad[1]
		var left := sx > 0.0
		var front := sz > 0.0
		var jname := "leg_%s%s" % ["f" if front else "b", "l" if left else "r"]
		var hip: Vector3 = (L["hip_f"] if front else L["hip_b"]) * Vector3(sx, 1.0, 1.0)
		var knee: Vector3 = (L["knee_f"] if front else L["knee_b"]) * Vector3(sx, 1.0, 1.0)
		var foot: Vector3 = (L["foot_f"] if front else L["foot_b"]) * Vector3(sx, 1.0, 1.0)
		if stag.size() == 4:
			var dz := float(stag[(0 if front else 2) + (0 if left else 1)])
			hip.z += dz
			knee.z += dz
			foot.z += dz
		var rt := float(L["r_top"])
		var rm := float(L["r_mid"])
		var rk := float(L["r_knob"])
		var rs := float(L["r_shin"])
		var ra := float(L["r_ankle"])
		var j := _pivot(root, jname, hip)
		# 上段：肩胛/臀那一团最粗，往下收成一根细骨头，膝上再鼓一个包
		var up_path := [
			[hip.x, hip.y + 0.070, hip.z, rt * 0.80, rt * 0.80, rt * 0.80],
			[hip.x, hip.y, hip.z, rt * 1.05, rt * 1.05, rt * 1.10],
			[lerpf(hip.x, knee.x, 0.45), lerpf(hip.y, knee.y, 0.45), lerpf(hip.z, knee.z, 0.45),
					rm, rm, rm],
			[lerpf(hip.x, knee.x, 0.85), lerpf(hip.y, knee.y, 0.85), lerpf(hip.z, knee.z, 0.85),
					rm * 0.95, rm * 0.95, rm * 0.95],
			[knee.x, knee.y, knee.z, rk, rk, rk],
		]
		_g_tube(j, up_path, jname + "_up", 3, null, 8, Vector3.BACK, hip, c_leg)
		var kn := _pivot(j, jname + "_knee", knee - hip)
		var dn_path := [
			[knee.x, knee.y + 0.030, knee.z, rk * 0.80, rk * 0.80, rk * 0.80],
			[knee.x, knee.y, knee.z, rk * 1.02, rk * 1.02, rk * 1.02],
			[lerpf(knee.x, foot.x, 0.22), lerpf(knee.y, foot.y, 0.22), lerpf(knee.z, foot.z, 0.22),
					rs, rs, rs],
			[lerpf(knee.x, foot.x, 0.70), lerpf(knee.y, foot.y, 0.70), lerpf(knee.z, foot.z, 0.70),
					rs * 0.92, rs * 0.92, rs * 0.92],
			[foot.x, foot.y, foot.z, ra, ra, ra],
		]
		_g_tube(kn, dn_path, jname + "_dn", 3, null, 8, Vector3.BACK, knee, c_leg)
		# 蹄/爪：比腿粗一大圈的大脚，蹄底正好落在 y=0
		var hf_path := [
			[foot.x, foot.y + 0.030, foot.z, hoof_r.x * 0.72, hoof_r.z * 0.72, hoof_r.z * 0.72],
			[foot.x, foot.y - 0.010, foot.z + 0.012, hoof_r.x, hoof_r.z, hoof_r.z],
			[foot.x, foot.y - 0.045, foot.z + 0.020, hoof_r.x * 1.06, hoof_r.z * 1.06,
					hoof_r.z * 1.06],
			[foot.x, foot.y - 0.060, foot.z + 0.022, hoof_r.x * 0.90, hoof_r.z * 0.90,
					hoof_r.z * 0.90],
		]
		_g_tube(kn, hf_path, jname + "_hoof", 3, m_hoof, 8, Vector3.BACK, knee, white)
		_leg_nodes.append(j)
		_leg_phase.append(0.0 if front == left else PI)
		_leg_sign.append(signf(sx))
		_leg_amp.append(AMP_FRONT if front else 1.0)
		_knee_nodes.append(kn)
		_knee_sign.append(1.0 if front else -1.0)

	# ---- 尾巴：枢轴链，每段一截 ----
	var T: Dictionary = P["tail"]
	_tail_rest = float(T.get("rest", 0.0))
	_tail_rest_k = float(T.get("k", 0.35))
	_tail_lift_off = _tail_rest
	var tn := int(T["n"])
	var tl := float(T["len"])
	var tr := float(T["r"])
	var tparent: Node3D = root
	var tpos: Vector3 = T["at"]
	for i in tn:
		var tp := _pivot(tparent, "tail_%d" % i, tpos)
		var r0 := tr * (1.0 - 0.20 * float(i))
		var r1 := tr * (1.0 - 0.20 * float(i + 1))
		var t_path := [
			[0.0, 0.0, 0.020, r0 * 0.85, r0 * 0.85, r0 * 0.85],
			[0.0, 0.0, -tl * 0.15, r0, r0, r0],
			[0.0, 0.0, -tl * 0.60, lerpf(r1, r0, 0.40), lerpf(r1, r0, 0.40), lerpf(r1, r0, 0.40)],
			[0.0, 0.0, -tl, r1 * 0.55, r1 * 0.55, r1 * 0.55],
		]
		_g_tube(tp, t_path, "TailMesh%d" % i, 2 if i == tn - 1 else 0, null, 8,
				Vector3.UP, Vector3.ZERO, c_body)
		_tail_nodes.append(tp)
		tparent = tp
		tpos = Vector3(0.0, 0.0, -tl)

	# ---- 花纹基准：整只的包围盒（未缩放的根空间）+ 腹线高度 ----
	var meshes: Array = []
	_collect_meshes(root, meshes)
	var mn := Vector3(1e20, 1e20, 1e20)
	var mx := Vector3(-1e20, -1e20, -1e20)
	var rinv := root.global_transform.affine_inverse()
	for mi in meshes:
		var m := mi as MeshInstance3D
		if m.mesh == null:
			continue
		var bb := m.mesh.get_aabb()
		var xf: Transform3D = rinv * m.global_transform
		for i in 8:
			var p: Vector3 = xf * bb.get_endpoint(i)
			mn = Vector3(minf(mn.x, p.x), minf(mn.y, p.y), minf(mn.z, p.z))
			mx = Vector3(maxf(mx.x, p.x), maxf(mx.y, p.y), maxf(mx.z, p.z))
	_body_mat.set_shader_parameter("body_min", mn)
	_body_mat.set_shader_parameter("body_size", mx - mn)
	var belly_y := 1e20
	for mi in meshes:
		var m2 := mi as MeshInstance3D
		if String(m2.name) != "Body" or m2.mesh == null:
			continue
		var bb2 := m2.mesh.get_aabb()
		var xf2: Transform3D = rinv * m2.global_transform
		for i in 8:
			belly_y = minf(belly_y, (xf2 * bb2.get_endpoint(i)).y)
	if belly_y > 1e19:
		belly_y = mn.y
	_body_mat.set_shader_parameter("leg_ny",
			clampf((belly_y - mn.y) / maxf(mx.y - mn.y, 0.001), 0.0, 1.0))
	return true


## 身体毛皮材质：同一份着色器，花纹走「重新建模」那一支（grot=1）。
func _g_material() -> void:
	var m := ShaderMaterial.new()
	m.shader = load(CREATURE_SHADER) as Shader
	m.set_shader_parameter("base_tint", _jittered_tint(FUR_VARIANTS[_fur_variant()]))
	m.set_shader_parameter("kind", KINDS.find(_kind))
	m.set_shader_parameter("style", PAT_STYLE)
	m.set_shader_parameter("pat_mix", 1.0)
	m.set_shader_parameter("grot", 1.0)
	# 路径放样的三角形按「叉积 = 外法线」写（与 _loft_z 同一约定）：
	# generate_normals() 给内法线，花纹靠 n.y 判上下必须取反；描边壳吃的正是这份外向叉积。
	m.set_shader_parameter("flip_nrm", 1.0)
	var spec: Dictionary = DETAIL_TEX.FUR_KINDS.get(_kind, DETAIL_TEX.FUR_KINDS["deer"])
	m.set_shader_parameter("fur_scale", float(spec["scale"]))
	m.set_shader_parameter("fur_amp", clampf(float(spec["intensity"]) / 8.0 * 0.18, 0.0, 0.12))
	_body_mat = m
	_mat_cache["loft_fur"] = m
	_flash_mats.append(m)


## 挂一个件。part 的含义（着色器按它选花纹坐标）：
##   0 = 身体（背脊 / 腹面 / 斑）   1 = 头（自己的包围盒）
##   2 = 尾梢（自己的包围盒）       3 = 腿（整只的包围盒，越往下越黑）
##   4 = 纯毛色件（耳朵等，不叠花纹）
func _g_add(parent: Node3D, mesh: Mesh, nm: String, part: int,
		mat: Material = null) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = nm
	mi.mesh = mesh
	mi.material_override = mat if mat != null else _body_mat
	parent.add_child(mi)
	mi.set_instance_shader_parameter(&"part", float(part))
	if part == 1 or part == 2:
		var bb := mesh.get_aabb()
		mi.set_instance_shader_parameter(&"pmin", bb.position)
		mi.set_instance_shader_parameter(&"psize", bb.size)
	else:
		var root := _visual.get_node_or_null("Loft") as Node3D
		var base: Transform3D = root.global_transform.affine_inverse() if root != null \
				else _visual.global_transform.affine_inverse()
		var xf: Transform3D = base * mi.global_transform
		mi.set_instance_shader_parameter(&"to_body", xf.origin)
	return mi


## 路径放样：沿一条任意折线生成管体，截面始终垂直于路径走向。
##   path    每点 [x, y, z, 半宽, 上半径, 下半径]（后三项可省，省了就是 0.05 / 半宽 / 上半径）
##   up      截面的「上」参考方向（躯干/头/尾传 +Y；腿、角、耳这种竖着或横着的传 +Z）
##   origin  路径坐标要减掉的原点（部件挂在枢轴下时，路径仍按根空间写）
##   col     顶点色（整件一个颜色）
## 绕序约定与 _loft_z 相同：**叉积 = 外法线**（Godot 正面约定下的朝内），
## 所以材质要 flip_nrm=1，描边壳直接吃这份叉积当外法线。
func _g_tube(parent: Node3D, path: Array, nm: String, part: int, mat: Material = null,
		sides: int = 10, up: Vector3 = Vector3.UP, origin: Vector3 = Vector3.ZERO,
		col: Color = Color.WHITE, cap_a: bool = true, cap_b: bool = true) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_color(col)
	var n := path.size()
	var pts: Array[Vector3] = []
	for i in n:
		var q: Array = path[i]
		pts.append(Vector3(float(q[0]), float(q[1]), float(q[2])) - origin)
	for i in n:
		var q2: Array = path[i]
		var rx := float(q2[3]) if q2.size() > 3 else 0.05
		var ru := float(q2[4]) if q2.size() > 4 else rx
		var rd := float(q2[5]) if q2.size() > 5 else ru
		# 切线：两端取单侧，中间取两侧平均
		var tg: Vector3
		if i == 0:
			tg = pts[1] - pts[0]
		elif i == n - 1:
			tg = pts[n - 1] - pts[n - 2]
		else:
			tg = pts[i + 1] - pts[i - 1]
		tg = tg.normalized()
		var r := tg.cross(up)
		if r.length() < 0.001:
			r = tg.cross(Vector3.RIGHT)
		r = r.normalized()
		var f := r.cross(tg).normalized()
		for j in sides:
			var a := TAU * float(j) / float(sides)
			var c := cos(a)
			var s := sin(a)
			st.add_vertex(pts[i] + r * (c * rx) + f * (s * (ru if s >= 0.0 else rd)))
	var ia := n * sides
	var ib := ia + (1 if cap_a else 0)
	if cap_a:
		st.add_vertex(pts[0])
	if cap_b:
		st.add_vertex(pts[n - 1])
	for i in n - 1:
		for j in sides:
			var j2 := (j + 1) % sides
			var b0 := i * sides + j
			var b1 := i * sides + j2
			var t0 := (i + 1) * sides + j
			var t1 := (i + 1) * sides + j2
			st.add_index(b0); st.add_index(t0); st.add_index(b1)
			st.add_index(b1); st.add_index(t0); st.add_index(t1)
	if cap_a:
		for j in sides:
			st.add_index(ia); st.add_index(j); st.add_index((j + 1) % sides)
	if cap_b:
		var base := (n - 1) * sides
		for j in sides:
			st.add_index(ib); st.add_index(base + (j + 1) % sides); st.add_index(base + j)
	st.generate_normals()
	return _g_add(parent, st.commit(), nm, part, mat)


## 两点之间的一根锥形棒（门牙）：a 端半径 ra、b 端半径 rb，不参与描边。
func _g_rod(parent: Node3D, a: Vector3, b: Vector3, ra: float, rb: float, sides: int,
		nm: String, mat: Material) -> MeshInstance3D:
	var path := [[a.x, a.y, a.z, ra], [b.x, b.y, b.z, rb]]
	var mi := _g_tube(parent, path, nm, 4, mat, sides, Vector3.BACK, Vector3.ZERO, Color.WHITE)
	mi.set_meta(&"no_outline", true)
	return mi
