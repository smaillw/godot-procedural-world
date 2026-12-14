# -*- coding: utf-8 -*-
## 生存属性 —— 饥饿/口渴/体温三条「看不见的血条」，最终都折算成 hp 流失。
##
## 为什么数值这样定：一昼夜 720 s。口径照抄生存战争（Survivalcraft，见下方常量段），
## 饥饿条满→空 = 2 天（1449 s）、口渴 = 1.5 天（1075 s），一个游戏日吃一顿、喝一到两次水。
## 食物不再直接回血，改为「吃饱了自己慢慢回」（900 s 回满）。
## 喝水一次回 35（三次回满），是因为水边是地标性资源，不该让玩家在河边站桩刷满。
##
## 2026-12-02：体温从 0~100 抽象值改成真实摄氏度。
##   · warmth 现在是核心体温（℃），正常 37℃，失温伤害线 30℃，中暑线 41℃；
##   · 各群系在 biome_table.gd 给 temp_day/temp_night，zone 再叠 temp_delta；
##   · 掉温/回暖按「环境温度 − 舒适区」的真实温差和保温值算，不再乘 warmth_k。
##
## 为什么只在变化 >0.5 时发 changed：HUD 是 Lead 独占的，它收到信号要重排
## 四条状态条。每帧 emit 一次纯属白烧，而 0.5 的粒度已经是肉眼看不出跳变的极限。
##
## 刻意不做的事：
##   · 不画 HUD（叠加层归 hud.gd）；
##   · 死亡不 reload 场景（重开一局是 save/其他系统的决定，这里只发 died()）；
##   · 不定义全局事件总线：吃东西只发本地 ate 信号 + 走 quest 的 notify。

extends Node

signal changed(hp: float, hunger: float, thirst: float, warmth: float)
signal damaged(amount: float, cause: String)
signal died()
## 吃到东西（本地信号：HUD 可以据此弹「+12 饱食」，不是给别的系统订阅的事件总线）
signal ate(kind: String, hunger_gained: float)

# ---------------------------------------------------------------- 数值常量
const MAXV := 100.0
## 群落系数表（唯一真源 = scripts/play/biome_table.gd，对应 BIOME_DESIGN_V2 §4.4）。
## survival 只读，不写；改系数请改那张表，别在这里加 if。
const BIOME_TABLE := preload("res://scripts/play/biome_table.gd")
## 每秒流失量。口径**照抄生存战争（Survivalcraft）**，不再自己试玩拍数值：
##   · SC 一天昼夜 ≈ 20 分钟，食物条 6 格，「约 1 天不吃开始提示饿、约 2 天不吃才开始掉血」
##     （kaalus 2013-05《Hunger》七条 + sc-wiki Health_and_Damage_System）。
##   · 本作一天 = DAY_LENGTH 720 s，所以按「天」折算：饥饿条满→空 = 2 个本作昼夜 = 1440 s。
##   · SC 没有口渴条，只取同族的经验比例「渴比饿急一点」，定 1.5 个昼夜 = 1080 s。
##
## 注意：这两条是**基准值**（对应"苍翠草原"）。真正生效的是再乘一次群落系数
## _biome_k（见 BIOME_DESIGN_V2 §4.4）：旱原 1.35 → 799 s 见底，湖畔 0.85 → 1265 s。
const HUNGER_RATE := 0.069
const THIRST_RATE := 0.093
## ---- 体温（真实摄氏度）----
## 核心体温正常 37℃；放宽后的容错曲线：
##   34℃ 才提示"有点冷"，30℃ 才开始失温掉血；39.5℃ 提示过热，41℃ 才中暑掉血。
## 22/43 是硬上下限：读数再低/再高也不让体温表跑出人体可能范围。
const BODY_NORMAL := 37.0
const BODY_MIN := 22.0
const BODY_MAX := 43.0
const BODY_HYPO_WARN := 34.0
const BODY_HYPO_DMG := 30.0
const BODY_HYPER_WARN := 39.5
const BODY_HYPER_DMG := 41.0
## 人体热中性区：环境在这条带子里时，身体自己把核心体温稳在 37℃。
## 16–31℃ 比原来 20–30℃ 宽一档，温带夜间和高地白天不再无端掉温。
const COMFORT_LO := 16.0
const COMFORT_HI := 31.0
## 环境每偏离舒适区 1℃，平衡体温偏移多少℃；保温值（棚屋）会把偏移按比例削弱。
const COLD_SLOPE := 0.32
const HEAT_SLOPE := 0.45
## 核心体温向平衡点靠拢的速率（1/s）。0.018 = 时间常数约 56 s，比原来更缓。
const BODY_RELAX := 0.018
## 雨天体感降温：雨把环境温度往下拉 6℃（等价于"淋湿 = 保温失效"）。
const RAIN_CHILL_C := 6.0
## 沙漠正午直射：t≈0.5 时环境温度再抬 8℃，这是沙漠唯一会中暑的窗口。
## 34℃ 群系基础 + 8℃ 直射 = 42℃，平衡体温约 42℃，正午长时间暴晒才会到 41℃。
const SUN_HEAT_C := 8.0
## 篝火/地热泉：把体感环境抬到舒适区，并按 ℃/秒直接补温（只补到 37℃，不制造过热）。
const FIRE_GAIN := 0.15
const FIRE_AMBIENT_C := 28.0
## 烤火半径（米）。篝火 max_distance 是 3.2，取 6 让「坐在旁边」也算数
const FIRE_RADIUS := 6.0
## 地热泉：冷地切片的第一处固定热源，无燃料；不新增物理，只做半径结算。
const HOT_SPRING_GAIN := 0.08
const HOT_SPRING_AMBIENT_C := 26.0
const HOT_SPRING_RADIUS := 5.0
## 热石：消耗品，90 s 内 +0.06℃/s（约 +5.4℃）；与火/泉取最大值，不叠加。
const HEAT_STONE_GAIN := 0.06
const HEAT_STONE_TIME := 90.0
## 棚屋保温：站在屋檐下时，环境温差产生的体温偏移削弱 75%。
## 雪线夜 -20℃：露天平衡体温约 25.5℃（会失温），棚屋里约 34.1℃（不掉血）。
const SHELTER_RADIUS := 3.4
const SHELTER_INSULATION := 0.75
## 饥饿/口渴为 0 时每 2 秒掉 1 点血。
## 原来是 3 秒：配合新流速（更快见底）如果不收紧，玩家会有一段"反正还早"的
## 松懈期，饿到 0 还能晃悠半分钟。2 秒一血 = 50 秒见底，紧迫但不至于立刻死。
const STARVE_PERIOD := 2.0
const STARVE_DMG := 1.0
## 核心体温低于 30℃ 时每 3 秒掉 1 点血：比原来的 1.5/2s 慢 2.25 倍。
const COLD_PERIOD := 3.0
const COLD_DMG := 1.0
## 失温缓冲（秒）：核心体温跌破 30℃ 后的前 40 s 只"发抖"不扣血。
const COLD_GRACE := 40.0
## 核心体温高于 41℃ 时每 3 秒掉 1 点血；15 s 缓冲，比失温温和一档。
const HEAT_PERIOD := 3.0
const HEAT_DMG := 1.0
const HEAT_GRACE := 15.0
## ---- 生命自然回复（照抄 SC，本作原来完全没有）----
## SC 口径：食物不再直接回血，血量自己慢慢回；**只有吃饱才回，饿着不回**
## （kaalus 2013-05《Hunger》），Challenging 难度 0→100% 约 15 分钟、睡觉 10 分钟
## （sc-wiki Health_and_Damage_System）。这里取 900 s 回满 = +0.111/s。
## 门槛「饱」= 饥饿 ≥ 60（SC 六格里的第 4 格），并且不渴、没在失温——
## 这三条任缺一条都停回，避免「一边冻死一边回血」这种读起来很假的状态。
const REGEN_PERIOD := 900.0
const REGEN_MIN_HUNGER := 60.0
const REGEN_MIN_THIRST := 30.0
## ---- 口渴的动态因子（BIOME_DESIGN_V2 §4.5）----
## 行动：满速移动（WALK_SPEED 5.2 m/s）时流失 ×(1+0.35)。站着不动 = ×1.0。
const THIRST_ACT_GAIN := 0.35
## 正午曝晒：t∈[0.42,0.58] 内最多额外 ×0.15。
const THIRST_SUN_GAIN := 0.15
## 体温偏低时身体"省水"：核心体温 < 34℃ 时口渴流失 −10%。
const COLD_THIRST_CUT := 0.10
## 喝一次水回复量。原来一次 55 = 半条命，喝两口就满了，河流形同虚设。
## 改 35：一次补水约合 5 分钟，玩家得记住水源并真的走回去。
const THIRST_DRINK := 35.0
## ---- 雪（雪线的本地水解，BIOME_DESIGN_V2 §11.2）----
## 生啃雪：解渴少、代价是体温。它不是"劣化版喝水"，而是"没火没容器时唯一那条命"。
## +12 口渴 与 −1.2℃ 的比例是刻意的：啃 4 口 = 满口渴 −4.8℃，会从 37℃ 掉到
## 32℃ 附近，逼近失温提示线，但还不至于立刻开始掉血。
const SNOW_EAT_THIRST := 12.0
const SNOW_EAT_COLD := 1.2
## changed 信号的最小触发幅度。体温用 0.05℃：温度计是连续刻度，
## 沿用 0.5 会让水银柱一格一格地跳。
const EMIT_EPS := 0.5
const EMIT_EPS_WARM := 0.05
## 受击无敌帧（秒）。0.5 与 MC 一致：被一群狼围住时不会一帧掉几十点，
## 但也不至于让玩家站桩硬抗。环境伤害（饿/渴/冷）本身 2 秒一跳，不受影响。
const IFRAME := 0.5
## 环境伤害的 cause 白名单：这四种**不吃护甲减伤**。
## 护甲挡的是「被咬、被打」，挡不住挨饿受冻中暑 —— 否则穿一身铁甲就能在雪地里饿着不死，
## 生存条的全部压力都被一件装备抹平。
const ENV_CAUSES := ["starving", "dehydrated", "cold", "heat"]

## 读档/复活时四项属性的安全下限。
## 存档里 hunger=0 是「当时饿到底了」，不是「读档后也要立刻饿死」——
## 不抬下限的话，读档后 0.1 s 内就会重新开始掉血，玩家刚进游戏就死第二次。
const REVIVE_HP := 60.0
const REVIVE_HUNGER := 45.0
const REVIVE_THIRST := 45.0
## 35.5℃：高于失温伤害线 30℃、略低于正常 37℃，读档后不会立刻继续掉血。
const REVIVE_WARMTH := 35.5

## 食物 → 每份回多少饥饿。
## 键名带复数别名是因为世界里采集物的 kind 是 "berries"/"mushrooms"（见 harvestable.gd），
## 而契约里写的是「浆果/蘑菇」。两种写法都收，免得调用方记错就白吃一份。
const FOOD := {
	# 浆果/蘑菇从 12 降到 8：一份只够应急，正餐得靠肉。
	"berries": 8.0, "berry": 8.0,
	"mushrooms": 8.0, "mushroom": 8.0,
	# 烤蘑菇 14：比生的多 75%，烹饪的第一次正收益
	"cooked_mushroom": 14.0,
	"bread": 25.0,
	# 熟肉 30（原 45）：一顿正餐，不是回血药
	"cooked_meat": 30.0, "meat_cooked": 30.0,
	# 生肉 12（原 15）：始终应该比熟的差，否则没人愿意守火
	"raw_meat": 12.0, "meat_raw": 12.0, "meat": 12.0,
}

## 食物 → 每份回多少口渴（0~100 刻度，和 thirst 同一个单位）。
## **这一条不需要容器**——嘴巴能嚼的东西就能吸水，这是唯一绕过 §11.1 门禁的补水路径。
## 规矩只有一条：**生的含水，烤的失水**。火烤会先把水逼出来，
## 所以「生肉」是解渴但不顶饱，「熟肉」是顶饱但一滴水都没有——这是玩家自己做的选择。
const FOOD_WATER := {
	# 浆果：本来就是水做的，10 颗顶一次喝水还多。它同时是最容易拿到的食物，
	# 所以它在"荒野求生"里的真实定位就是"边走边啃的水壶"。
	"berries": 12.0, "berry": 12.0,
	# 蘑菇：含一点，但不多。生吃比烤的多。
	"mushrooms": 5.0, "mushroom": 5.0,
	"cooked_mushroom": 1.5,
	# 面包：干粮，几乎不含水。
	"bread": 1.0,
	# 熟肉：烤透了，一滴水不剩。管饱不管渴。
	"cooked_meat": 2.0, "meat_cooked": 2.0,
	# 生肉：含水多，但生吃饿得慢（饥饿只有 12）。解渴 / 顶饱只能选一个。
	"raw_meat": 9.0, "meat_raw": 9.0, "meat": 9.0,
}

# ---------------------------------------------------------------- 状态
var hp: float = MAXV
var hunger: float = MAXV
var thirst: float = MAXV
## 核心体温（℃）。100 只属于 hp/hunger/thirst，体温不再用 0~100。
var warmth: float = BODY_NORMAL

var _dead := false
## 上一次发 changed 时的四项快照（按它算「变化幅度」，而不是跟上帧比）
var _sent := Vector4(MAXV, MAXV, MAXV, BODY_NORMAL)
## 掉血计时器（各自独立：又饿又渴就是双重掉血，这是设计意图）
var _starve_t := 0.0
var _thirst_t := 0.0
var _cold_t := 0.0
## 受击无敌帧剩余时间（见 IFRAME）。
var _invuln := 0.0
## 服务节点的缓存。全用组发现，找不到就静默降级，绝不硬编码节点路径。
var _dn: Node = null
var _player_node: Node3D = null
var _player_scan_t := 0.0
var _dn_scan_t := 0.0
# v22 陶罐：0/1 次蓄水。水边喝水时蓄满，离水口渴低于 30 时自动喝掉。
var _pot_charge := 0
## 当前所站群落（BIOME_DESIGN_V2 §3）。分类调用要走 26 次 ground_h，
## 所以按「1 秒 + 位移 6 m」双重节流：站着不动不重算，跑动时最多每秒一次。
var _biome_id := "plain"
var _biome_k := Vector3.ONE      # x=口渴, y=1.0(旧字段), z=食物密度
## 当前群落的环境温度（℃，已含 zone 的 temp_delta）。
## 白天/夜晚两条，_tick_warmth 按 day_night 的夜色权重插值。
var _temp_day := 22.0
var _temp_night := 15.0
var _biome_q := 0.0
var _biome_pos := Vector2(9.0e9, 9.0e9)
## zone：由 world_gen.survival_sample() 提供；只用于冷地暴露下限与 HUD。
var _zone_id := "neutral"
var _zone_label := "野外"
var _last_zone := "neutral"
## 热石 buff 剩余秒数。读档不恢复：它是短时消耗品状态，不进存档。
var _heat_stone_t := 0.0
var _spring_mark_t := 0.0
## 口渴的动态倍率（行动 × 曝晒 × 低温省水），每帧算。
var _thirst_act := 1.0
var _last_p3 := Vector3.ZERO
var _has_last_p3 := false
## 失温缓冲计时（核心体温跌破 30℃ 后先累计到 COLD_GRACE 才开始扣血）。
var _freeze_grace := 0.0
## 中暑：核心体温 ≥41℃ 的累计计时与缓冲。
var _heat_t := 0.0
var _heat_grace := 0.0
var _tools: Node = null

func _ready() -> void:
	add_to_group(&"survival")

## UI 只读查询：某种食物的饥饿/口渴回复值。键名归一化与 FOOD 表一致。
## 返回 0 表示“不是食物”或该维度不回；不在这里补设计值。
func food_info(kind: String) -> Dictionary:
	var k := kind
	if k == "raw_meat" or k == "meat_raw":
		k = "meat"
	elif k == "meat_cooked":
		k = "cooked_meat"
	elif k == "berry":
		k = "berries"
	elif k == "mushroom":
		k = "mushrooms"
	return {
		"hunger": float(FOOD.get(k, 0.0)),
		"water": float(FOOD_WATER.get(k, 0.0)),
	}

# ---------------------------------------------------------------- 主循环
func _process(delta: float) -> void:
	if _dead:
		return
	# 服务节点用「节流重试」而不是只在 _ready 抓一次：world_gen 是异步分阶段
	# 建场景的，_ready 时 day_night / Player 可能都还没进树。
	_dn_scan_t -= delta
	if _dn == null and _dn_scan_t <= 0.0:
		_dn_scan_t = 0.5
		_dn = get_tree().get_first_node_in_group(&"day_night")
	_player_scan_t -= delta
	if _player_node == null and _player_scan_t <= 0.0:
		_player_scan_t = 1.0
		_player_node = _find_player()
	# tools 与 day_night 同样可能晚进树；陶罐是后解锁的，找不到就当作没有。
	if not is_instance_valid(_tools):
		_tools = get_tree().get_first_node_in_group(&"tools")

	_refresh_biome(delta)
	_update_thirst_act(delta)
	hunger = maxf(0.0, hunger - HUNGER_RATE * delta)
	# 口渴速率按群落系数放大（BIOME_DESIGN_V2 §4.4）：旱原 1.35 / 湖畔 0.85。
	# 再乘动态因子（行动/曝晒/低温），所以"站着发呆"和"满速赶路"不是同一条消耗曲线。
	# 只乘消耗、不乘补给——补给量（35 / 45 / 25）是"一次喝多少"，属于物品侧。
	thirst = maxf(0.0, thirst - THIRST_RATE * _biome_k.x * _thirst_act * delta)
	# 陶罐蓄水：离水且口渴见底时自动喝一口（不占按键，补的是「走到没水的地方」那段空窗）
	if _pot_charge > 0 and thirst <= 30.0 and not _water_near():
		_pot_charge = 0
		thirst = minf(MAXV, thirst + THIRST_DRINK * 0.8)
		_sfx("drink")
		_flush_changed()
	_invuln = maxf(0.0, _invuln - delta)
	_tick_warmth(delta)
	_tick_damage(delta)
	_tick_regen(delta)
	_flush_changed()

## 吃饱时的自然回血。放在 _tick_damage 之后：同一帧里先扣后回，
## 饿到 0 的那一刻不会因为"刚好吃了最后一口"就回一点血。
func _tick_regen(delta: float) -> void:
	if hp >= MAXV:
		return
	if hunger < REGEN_MIN_HUNGER or thirst < REGEN_MIN_THIRST:
		return
	# 失温或中暑时都停回血，避免「一边冻死/中暑一边回血」。
	if warmth < BODY_HYPO_WARN or warmth > BODY_HYPER_WARN:
		return
	hp = minf(MAXV, hp + (MAXV / REGEN_PERIOD) * delta)

## 睡觉/跳时的批量结算：把 `seconds` 秒的生存消耗一次性结掉。
##
## 为什么需要它：_process 只认真实帧的 delta，时间轴被 day_night.skip_to() 跳过
## 250~350 s 时，饥饿/口渴/体温不会自己走。若直接不结算，睡觉就等于「免费保鲜 +
## 免费回血」，生存压力被一个交互键抹平。
##
## 速率与实时 tick **完全同源**：HUNGER_RATE / THIRST_RATE×群落系数×行动系数 /
## COLD_SLOPE / BODY_RELAX / REGEN_PERIOD。这里只是把积分一次算完，不新增资源，
## 也不额外给恢复。
##
## 口径说明：
##   · 饥饿/口渴按「先算出各自见底的时刻」，只对见底后的剩余时段折算掉血，
##     所以空着肚子睡整夜仍会掉血，不会因为跳过时间而免疫；
##   · 体温按平衡体温做指数靠拢（屋檐保温生效），冷/热伤害用**醒来时的体温**
##     判断并整段折算——这是批结算与逐帧的唯一近似，误差只在临界线附近。
func settle_time(seconds: float) -> void:
	if _dead or seconds <= 0.0:
		return
	var hunger_rate := HUNGER_RATE
	var thirst_rate := THIRST_RATE * _biome_k.x * _thirst_act
	var t_hunger := seconds
	if hunger_rate > 0.0:
		t_hunger = hunger / hunger_rate
	var t_thirst := seconds
	if thirst_rate > 0.0:
		t_thirst = thirst / thirst_rate
	hunger = maxf(0.0, hunger - hunger_rate * seconds)
	thirst = maxf(0.0, thirst - thirst_rate * seconds)

	var dmg := 0.0
	var cause := ""
	if t_hunger < seconds:
		dmg += STARVE_DMG * float(int((seconds - t_hunger) / STARVE_PERIOD))
		cause = "starving"
	if t_thirst < seconds:
		dmg += STARVE_DMG * float(int((seconds - t_thirst) / STARVE_PERIOD))
		if cause == "":
			cause = "dehydrated"

	# 体温：同一套「体感环境 → 平衡体温 → 指数靠拢」，睡觉在屋檐下所以保温生效。
	var amb := _feel_temp()
	var source_gain := 0.0
	if _fire_near():
		amb = maxf(amb, FIRE_AMBIENT_C)
		source_gain = FIRE_GAIN
	elif _hot_spring_near():
		amb = maxf(amb, HOT_SPRING_AMBIENT_C)
		source_gain = HOT_SPRING_GAIN
	# 与 _tick_warmth 同口径：石环保温区（草原切片奖励）也算棚屋级。
	var insulation := SHELTER_INSULATION if (_shelter_near() or _warm_zone_near()) else 0.0
	var target := BODY_NORMAL
	if amb < COMFORT_LO:
		target -= (COMFORT_LO - amb) * COLD_SLOPE * (1.0 - insulation)
	elif amb > COMFORT_HI:
		target += (amb - COMFORT_HI) * HEAT_SLOPE * (1.0 - insulation)
	warmth += (target - warmth) * (1.0 - exp(-BODY_RELAX * seconds))
	if source_gain > 0.0 and warmth < BODY_NORMAL:
		warmth = minf(BODY_NORMAL, warmth + source_gain * seconds)
	warmth = clampf(warmth, BODY_MIN, BODY_MAX)
	if warmth <= BODY_HYPO_DMG:
		dmg += COLD_DMG * float(int(maxf(0.0, seconds - COLD_GRACE) / COLD_PERIOD))
		if cause == "":
			cause = "cold"
	elif warmth >= BODY_HYPER_DMG:
		dmg += HEAT_DMG * float(int(maxf(0.0, seconds - HEAT_GRACE) / HEAT_PERIOD))
		if cause == "":
			cause = "heat"

	if dmg > 0.0:
		hp = clampf(hp - dmg, 0.0, MAXV)
		damaged.emit(dmg, cause)
		_sfx("hurt")
		if hp <= 0.0:
			_dead = true
			died.emit()
			_sfx("death")
	# 回血沿用原有门槛与速率（吃饱、不渴、体温正常）；睡整夜才回得动。
	if not _dead and hunger >= REGEN_MIN_HUNGER and thirst >= REGEN_MIN_THIRST \
			and warmth > BODY_HYPO_WARN and warmth < BODY_HYPER_WARN:
		hp = minf(MAXV, hp + (MAXV / REGEN_PERIOD) * seconds)

	# 起床后计时器清零：睡前的余数不该带进新的一天。
	_starve_t = 0.0
	_thirst_t = 0.0
	_cold_t = 0.0
	_freeze_grace = 0.0
	_heat_t = 0.0
	_heat_grace = 0.0
	_sent = Vector4(-999.0, -999.0, -999.0, -999.0)
	_flush_changed()

## 体感环境温度（℃，未叠加火/泉补温）。_tick_warmth 与 settle_time 共用，
## 保证「实时流失」与「睡觉跳时结算」读的是同一套群系温度/夜色/雨冷/沙漠直射。
func _feel_temp() -> float:
	var night := 0.0
	var rain := 0.0
	var noon := 0.0
	if _dn != null:
		var t := clampf(float(_dn.get("t")), 0.0, 1.0)
		# 0.22→0.12 是黎明前的冷，0.80→0.90 是入夜后的冷（与 quest 的 0.78 入夜判定错开一点，
		# 让「入夜」和「开始掉温」不完全同一帧，读起来更自然）
		night = clampf(maxf(
			inverse_lerp(0.80, 0.90, t),
			inverse_lerp(0.22, 0.12, t)), 0.0, 1.0)
		if _dn.has_method("rain_intensity"):
			rain = clampf(float(_dn.call("rain_intensity")), 0.0, 1.0)
		noon = clampf(1.0 - absf(t - 0.5) / 0.10, 0.0, 1.0)

	var amb := lerpf(_temp_day, _temp_night, night)
	amb -= RAIN_CHILL_C * rain
	# 沙漠切片奖励：石棚阴凉（cool_zone 组，完成枯井祭坛后 world_gen 才建）。
	amb -= _cool_zone_drop()
	# 只有沙漠会在正午被太阳顶到中暑线，草原/林地白天仍留在舒适区。
	if _biome_id == "desert":
		amb += SUN_HEAT_C * noon
	return amb

## 体温：先算「当前体感环境温度」，再让核心体温向平衡点靠拢。
##
## 体感温度 = 群系白天/夜晚温度按夜色插值 + zone 修正 − 雨冷 + 沙漠正午直射；
## 火/地热泉会把体感温度抬到舒适区，再按 ℃/秒直接补温。
## 平衡体温 = 37℃ ± (环境偏离舒适区的温差 × 斜率 × (1−保温))。
## 保温值来自棚屋：偏移被削弱 75%，但不会把雪夜变成温带。
func _tick_warmth(delta: float) -> void:
	var stone_gain := 0.0
	if _heat_stone_t > 0.0:
		_heat_stone_t = maxf(0.0, _heat_stone_t - delta)
		stone_gain = HEAT_STONE_GAIN

	var amb := _feel_temp()

	# 火/泉：体感环境抬到舒适区，避免在火边还被"环境 -20℃"持续抽热。
	var source_gain := 0.0
	if _fire_near():
		amb = maxf(amb, FIRE_AMBIENT_C)
		source_gain = FIRE_GAIN
	elif _hot_spring_near():
		_mark_spring()
		amb = maxf(amb, HOT_SPRING_AMBIENT_C)
		source_gain = HOT_SPRING_GAIN
	source_gain = maxf(source_gain, stone_gain)

	# 棚屋保温：削弱环境温差对平衡体温的影响；不改变当前体温。
	# 草原切片完成后，石环 10 m 内按棚屋级结算（world_gen 只在完成时建 warm_zone 节点）。
	var insulation := SHELTER_INSULATION if (_shelter_near() or _warm_zone_near()) else 0.0
	var target := BODY_NORMAL
	if amb < COMFORT_LO:
		target -= (COMFORT_LO - amb) * COLD_SLOPE * (1.0 - insulation)
	elif amb > COMFORT_HI:
		target += (amb - COMFORT_HI) * HEAT_SLOPE * (1.0 - insulation)

	# 指数靠拢，帧率无关：delta=10 和 600 帧 × 1/60 结果一致。
	warmth += (target - warmth) * (1.0 - exp(-BODY_RELAX * delta))
	# 热源直接补温只补到 37℃，不会把人烤到过热。
	if source_gain > 0.0 and warmth < BODY_NORMAL:
		warmth = minf(BODY_NORMAL, warmth + source_gain * delta)
	warmth = clampf(warmth, BODY_MIN, BODY_MAX)

## 地热泉：固定地标，半径 5 m；只做回温，不新增水/硫磺/物理。
func _hot_spring_near() -> bool:
	var p := _player_node
	if p == null:
		return false
	for s in get_tree().get_nodes_in_group(&"hot_spring"):
		var n3 := s as Node3D
		if n3 == null or not is_instance_valid(n3):
			continue
		var r := HOT_SPRING_RADIUS
		if n3.get_meta(&"radius", null) != null:
			r = float(n3.get_meta(&"radius"))
		if p.global_position.distance_to(n3.global_position) <= r:
			return true
	return false

## 草原切片奖励区：world_gen 在「石环守夜」完成后才建 warm_zone 节点，
## 半径从 meta 读（10 m），按棚屋级保温结算。节点不存在 = 没有奖励。
func _warm_zone_near() -> bool:
	var p := _player_node
	if p == null:
		return false
	for s in get_tree().get_nodes_in_group(&"warm_zone"):
		var n3 := s as Node3D
		if n3 == null or not is_instance_valid(n3):
			continue
		var r := 10.0
		if n3.get_meta(&"radius", null) != null:
			r = float(n3.get_meta(&"radius"))
		if p.global_position.distance_to(n3.global_position) <= r:
			return true
	return false

## 沙漠切片奖励区：枯井祭坛完成后 world_gen 才建 cool_zone 节点，
## 半径/降温幅度从 meta 读；节点不存在 = 0（不影响任何旧存档）。
func _cool_zone_drop() -> float:
	var p := _player_node
	if p == null:
		return 0.0
	var drop := 0.0
	for s in get_tree().get_nodes_in_group(&"cool_zone"):
		var n3 := s as Node3D
		if n3 == null or not is_instance_valid(n3):
			continue
		var r := 10.0
		if n3.get_meta(&"radius", null) != null:
			r = float(n3.get_meta(&"radius"))
		if p.global_position.distance_to(n3.global_position) > r:
			continue
		var d := 6.0
		if n3.get_meta(&"drop", null) != null:
			d = float(n3.get_meta(&"drop"))
		drop = maxf(drop, d)
	return drop

func _mark_spring() -> void:
	_spring_mark_t -= get_process_delta_time()
	if _spring_mark_t > 0.0:
		return
	_spring_mark_t = 1.0
	var ws := get_tree().get_first_node_in_group(&"world_state")
	if ws != null and ws.has_method("mark_evidence"):
		ws.call("mark_evidence", "hot_spring")

## 玩家附近是否有玩家自建的棚屋。棚屋是 building.gd 生成的 structure；
## 用组而不是类型，避免生存系统反向依赖建筑脚本。
func _shelter_near() -> bool:
	var p := _player_node
	if p == null:
		return false
	for s in get_tree().get_nodes_in_group(&"shelter"):
		var n3 := s as Node3D
		if n3 == null or not is_instance_valid(n3):
			continue
		if p.global_position.distance_to(n3.global_position) <= SHELTER_RADIUS:
			return true
	return false

## 玩家附近是否有「点着了」的篝火。
## campfire.gd 的 is_lit() 是本次新增的（契约 §1），但为了不依赖别的队友的落地顺序，
## 这里同时兼容直接读 _lit 字段——两样都没有就当没火。
func _fire_near() -> bool:
	var p := _player_node
	if p == null:
		return false
	for c in get_tree().get_nodes_in_group(&"campfire"):
		var n3 := c as Node3D
		if n3 == null:
			continue
		var lit := false
		if c.has_method("is_lit"):
			lit = bool(c.call("is_lit"))
		else:
			var v = c.get("_lit")
			lit = v != null and bool(v)
		if lit and p.global_position.distance_to(n3.global_position) < FIRE_RADIUS:
			return true
	return false

func _tick_damage(delta: float) -> void:
	# 用 while 扣掉整段而不是「够一次就扣一次」，否则低帧率时掉血会变慢。
	# 计时器保留余数，长时间玩下来节奏不漂。
	if hunger <= 0.0:
		_starve_t += delta
		while _starve_t >= STARVE_PERIOD:
			_starve_t -= STARVE_PERIOD
			damage(STARVE_DMG, "starving")
			if _dead:
				return
	else:
		_starve_t = 0.0
	if thirst <= 0.0:
		_thirst_t += delta
		while _thirst_t >= STARVE_PERIOD:
			_thirst_t -= STARVE_PERIOD
			damage(STARVE_DMG, "dehydrated")
			if _dead:
				return
	else:
		_thirst_t = 0.0
	if warmth <= BODY_HYPO_DMG:
		# 失温缓冲：核心体温跌破 30℃ 后的头 40 s 只"发抖"不掉血。
		# 雪线夜 -20℃ 下 37→30℃ 约 50 s，归零即扣血等于"没火必死且没有抢救窗口"。
		# 40 s 足够跑回火边/点燃一堆，又不足以"不生火熬到天亮"（300 s 的夜仍会死）。
		_cold_t += delta
		_freeze_grace += delta
		if _freeze_grace < COLD_GRACE:
			return
		while _cold_t >= COLD_PERIOD:
			_cold_t -= COLD_PERIOD
			damage(COLD_DMG, "cold")
			if _dead:
				return
	else:
		_cold_t = 0.0
		_freeze_grace = 0.0
	if warmth >= BODY_HYPER_DMG:
		# 中暑：41℃ 以上每 3 秒 1 HP。15 s 缓冲比失温短——热起来快，但沙漠只有正午会到这条线。
		_heat_t += delta
		_heat_grace += delta
		if _heat_grace < HEAT_GRACE:
			return
		while _heat_t >= HEAT_PERIOD:
			_heat_t -= HEAT_PERIOD
			damage(HEAT_DMG, "heat")
			if _dead:
				return
	else:
		_heat_t = 0.0
		_heat_grace = 0.0

## 只有「变化够大」才发 changed。比较的基准是上次发出的值，
## 所以即使每帧只掉 0.016，累积到 0.5 也一定会发出去，不会漂。
func _flush_changed() -> void:
	var cur := Vector4(hp, hunger, thirst, warmth)
	if absf(cur.x - _sent.x) <= EMIT_EPS \
		and absf(cur.y - _sent.y) <= EMIT_EPS \
		and absf(cur.z - _sent.z) <= EMIT_EPS \
		and absf(cur.w - _sent.w) <= EMIT_EPS_WARM:
		return
	_sent = cur
	changed.emit(hp, hunger, thirst, warmth)

# ---------------------------------------------------------------- 契约 API
## 当前护甲减伤（0..1）。查不到 tools 就返回 0：血条系统不该因为装备系统没接上而报错。
func _armor_reduction() -> float:
	var t := get_tree().get_first_node_in_group(&"tools")
	if t == null or not t.has_method("armor_reduction"):
		return 0.0
	return clampf(float(t.call("armor_reduction")), 0.0, 0.9)


func damage(amount: float, cause: String = "") -> void:
	if _dead or amount <= 0.0:
		return
	# 无敌帧只挡「新的一下」，不挡环境伤害的整段结算：
	# 饿/渴/冷每 2 秒一跳，天然大于 IFRAME，不会被误挡。
	if _invuln > 0.0:
		return
	_invuln = IFRAME
	# 护甲：除环境伤害以外，按 tools.armor_reduction() 打折。
	# 拿不准「是不是战斗」时按打折处理（cause 只有饿/渴/冷三种是环境）。
	var taken := amount
	if not ENV_CAUSES.has(cause):
		taken *= (1.0 - _armor_reduction())
	var before := hp
	hp = clampf(hp - taken, 0.0, MAXV)
	# 报「实际扣掉的血」而不是请求值：HUD 要据此抖屏，超杀部分不该算进去
	damaged.emit(before - hp, cause)
	_sfx("hurt")
	if hp <= 0.0:
		_dead = true
		died.emit()
		_sfx("death")
	_flush_changed()

func heal(amount: float) -> void:
	if _dead or amount <= 0.0:
		return
	hp = clampf(hp + amount, 0.0, MAXV)
	_flush_changed()

## 从背包扣 n 份 kind 并回饥饿（顺带回口渴，见 FOOD_WATER）。返回是否真吃到了。
## 先查食物表再扣背包：不是食物就一个也不消耗（避免「吃木头」把东西吃了却没效果）。
##
## 注意：这里**不查容器**。食物里的水是嚼出来的，不需要碗（BIOME_DESIGN_V2 §11.6）。
func eat(kind: String, n: int = 1) -> bool:
	if _dead or n <= 0:
		return false
	var per := float(FOOD.get(kind, 0.0))
	if per <= 0.0:
		return false
	var inv := get_tree().get_first_node_in_group(&"inventory")
	if inv == null or not inv.has_method("take"):
		return false
	var got := int(inv.call("take", kind, n))
	if got <= 0:
		return false
	var gain := per * float(got)
	hunger = minf(MAXV, hunger + gain)
	# 食物含水：解渴，但不解饱——所以两条分别结算，互不顶替
	var wet := float(FOOD_WATER.get(kind, 0.0)) * float(got)
	if wet > 0.0:
		thirst = minf(MAXV, thirst + wet)
	ate.emit(kind, gain)
	_sfx("eat")
	# 任务系统只认事件名，不认这里的实现细节（契约 §5）
	var q := get_tree().get_first_node_in_group(&"quest")
	if q != null and q.has_method("notify"):
		q.call("notify", "ate_food", {})
	_flush_changed()
	return true

## 「喝」这一个动作有三条路，按下面的顺序试，谁先成谁算数：
##
##   ① 站在水边 + 有容器            → +35（THIRST_DRINK）
##   ② 站在点燃的篝火 6 m 内 + 有容器 + 背包有雪块 → 化雪 +35（不额外耗木：
##      火本身就是 1 木烧 240 s，化雪只是"趁火还在"，再收一份木料等于收两道钱）
##   ③ 背包有雪块（不管有没有火）   → 生啃雪 +12，代价 −1.2℃ 体温，**不需要容器**
##
## ③ 为什么能绕开容器：雪块是"嚼"进去的，不是"端"起来的。
## 这也是整条补水链里唯一不需要容器的路——冷和渴在雪原互相咬住，就在这一行。
##
## 2026-11-20 口径：**没有容器不能从水源喝**（手捧水不算）。
## 容器两档：兽皮袋（狩猎，30）/ 陶罐（黏土 3 + 纤维 1，45）。
func drink() -> bool:
	if _dead:
		return false
	# ① 水边直接喝
	if _water_near() and _has_container():
		thirst = minf(MAXV, thirst + THIRST_DRINK)
		# 有陶罐就顺手灌满：喝水这个动作本身已经是「站在水边」的证明
		if _has_pot():
			_pot_charge = 1
		_sfx("drink")
		_flush_changed()
		return true
	# ② 篝火化雪
	if _fire_near() and _has_container() and _take_item("snow", 1):
		thirst = minf(MAXV, thirst + THIRST_DRINK)
		_sfx("drink")
		_flush_changed()
		return true
	# ③ 生啃雪：不需要容器，但要拿体温换
	if _take_item("snow", 1):
		thirst = minf(MAXV, thirst + SNOW_EAT_THIRST)
		warmth = maxf(BODY_MIN, warmth - SNOW_EAT_COLD)
		_sfx("eat")
		_flush_changed()
		return true
	return false

## 从背包扣 n 个 kind，扣够了才算成功（不够就一个也不扣，避免"吃一半"）。
## 先 count_of 再 take：take 只有"有多少拿多少"的语义，直接 take 会在不足时
## 把剩下的那点也吞掉却返回 false（n>1 时会静默丢东西）。
func _take_item(kind: String, n: int) -> bool:
	var inv := get_tree().get_first_node_in_group(&"inventory")
	if inv == null or not inv.has_method("take") or not inv.has_method("count_of"):
		return false
	if int(inv.call("count_of", kind)) < n:
		return false
	return int(inv.call("take", kind, n)) >= n

## 身上有没有能盛水的容器。两档：兽皮袋（狩猎，30）/ 陶罐（黏土，45）。
## 树皮碗已按 2026-11-20 的决定删除——现在**没有容器就不能从水源喝**，
## 这是硬门禁，不是提示。注意它**不拦"生啃雪"**（那条是嚼，不是端）。
## 2026-11-30：容器是背包道具，tools.has_tool() 已兼容查 inventory。
func _has_container() -> bool:
	if not is_instance_valid(_tools):
		_tools = get_tree().get_first_node_in_group(&"tools")
	if _tools == null or not _tools.has_method("has_tool"):
		return false
	for id in ["waterskin", "clay_pot"]:
		if bool(_tools.call("has_tool", id)):
			return true
	return false

## 陶罐现在放在背包里，tools.has_tool() 会转查 inventory.counts；没有就当没有。
func _has_pot() -> bool:
	if not is_instance_valid(_tools):
		_tools = get_tree().get_first_node_in_group(&"tools")
	return _tools != null and _tools.has_method("has_tool") and bool(_tools.call("has_tool", "clay_pot"))

## 外部按摄氏度加减体温（不是旧 0~100 的百分点）。
func add_warmth(v: float) -> void:
	if _dead or v == 0.0:
		return
	warmth = clampf(warmth + v, BODY_MIN, BODY_MAX)
	_flush_changed()

## 饥饿或口渴见底都算「补给见底」，HUD 用它决定要不要闪红
func starving() -> bool:
	return hunger <= 0.0 or thirst <= 0.0

func is_dead() -> bool:
	return _dead

## 供 HUD 调试：一行读完四项 + 当前最主要的负面状态
func status_line() -> String:
	var tag := "正常"
	if _dead:
		tag = "已倒下"
	elif warmth <= BODY_HYPO_DMG:
		tag = "失温"
	elif warmth >= BODY_HYPER_DMG:
		tag = "中暑"
	elif thirst <= 0.0:
		tag = "脱水"
	elif hunger <= 0.0:
		tag = "饥饿"
	return "HP %.0f | 饥饿 %.0f | 口渴 %.0f | 体温 %.1f℃ (%s)" % [hp, hunger, thirst, warmth, tag]

# ---------------------------------------------------------------- 世界查询
## 站「在水边」= 自身位置或周围一圈采样点里任一格是水面。
## 只用 current_scene 的 is_water_at（契约 §10）；缺这个方法就当没水，
## 而不是退回「按 y 高度猜」——猜错会凭空造出一口井。
## 当前群落 id（供 HUD / 调试面板 / 出生校验读取）。
func biome_id() -> String:
	return _biome_id

func zone_id() -> String:
	return _zone_id

func zone_label() -> String:
	return _zone_label

## 热石：右键兜底使用；体温接近正常时不消耗，避免玩家在营地里误点浪费。
func use_heat_stone() -> bool:
	if _zone_id != "cold":
		return false
	if _heat_stone_t > 0.0 or warmth >= BODY_NORMAL - 0.5:
		return false
	var inv := get_tree().get_first_node_in_group(&"inventory")
	if inv == null or not inv.has_method("count_of") or not inv.has_method("take"):
		return false
	if int(inv.call("count_of", "heat_stone")) <= 0:
		return false
	if int(inv.call("take", "heat_stone", 1)) <= 0:
		return false
	_heat_stone_t = HEAT_STONE_TIME
	_flush_changed()
	return true

## 群落采样：1 秒一次，且位移不足 6 m 不重算。
## 为什么节流：分类要算 26 次 ground_h（地面高度是噪声叠加），每帧算等于白烧 CPU，
## 而玩家在原地站着时群落不会变。
func _refresh_biome(delta: float) -> void:
	_biome_q -= delta
	if _biome_q > 0.0:
		return
	_biome_q = 1.0
	var p := _player_node
	if p == null:
		return
	var pos := Vector2(p.global_position.x, p.global_position.z)
	if pos.distance_to(_biome_pos) < 6.0:
		return
	_biome_pos = pos
	var scene := get_tree().current_scene
	if scene == null:
		return
	var s: Dictionary
	if scene.has_method("survival_sample"):
		s = scene.call("survival_sample", pos.x, pos.y)
	elif scene.has_method("biome_sample"):
		s = scene.call("biome_sample", pos.x, pos.y)
	else:
		return
	_biome_id = String(s.get("id", "plain"))
	_zone_id = String(s.get("zone", "neutral"))
	_zone_label = String(s.get("zone_label", "野外"))
	var k: Vector3 = s.get("k", Vector3.ONE)
	# 兜底：表里没有的 id 一律按草原温度，绝不让漏判变成极端气候。
	if not BIOME_TABLE.has_biome(_biome_id):
		k = Vector3.ONE
		_temp_day = BIOME_TABLE.temp_day("plain")
		_temp_night = BIOME_TABLE.temp_night("plain")
	else:
		_temp_day = float(s.get("temp_day", BIOME_TABLE.temp_day(_biome_id)))
		_temp_night = float(s.get("temp_night", BIOME_TABLE.temp_night(_biome_id)))
	_biome_k = k
	if _zone_id != _last_zone:
		_last_zone = _zone_id
		var ws := get_tree().get_first_node_in_group(&"world_state")
		if ws != null and ws.has_method("mark_zone"):
			ws.call("mark_zone", _zone_id)
	# 调试开关：--dbg-biome 时每次重算打一行，用来确认"系数真的接到了这一帧"。
	if "--dbg-biome" in OS.get_cmdline_user_args():
		print("[survival][biome] ", _biome_id, " zone=", _zone_id,
			" temp=%.1f/%.1f℃ body=%.1f℃ act=%.2f thirst=%.1f" \
			% [_temp_day, _temp_night, warmth, _thirst_act, thirst])

## 口渴的动态倍率：行动 35% + 正午曝晒 15% + 低温省水 10%，总上限 1.55。
## 为什么用"位移差"而不是读 velocity：player.gd 的 velocity 会在飞行/游泳/击退时
## 走不同分支，读它要处理三套约定；用上一帧到这一帧的水平位移最稳，也不依赖别人的字段。
func _update_thirst_act(delta: float) -> void:
	var act := 1.0
	var p := _player_node
	if p != null:
		var pos3 := p.global_position
		if _has_last_p3:
			var dxz := Vector2(pos3.x, pos3.z).distance_to(Vector2(_last_p3.x, _last_p3.z))
			var spd := dxz / maxf(delta, 0.001)
			act += THIRST_ACT_GAIN * clampf(spd / 5.2, 0.0, 1.0)   # 5.2 = WALK_SPEED
		_last_p3 = pos3
		_has_last_p3 = true
	if _dn != null:
		var t := clampf(float(_dn.get("t")), 0.0, 1.0)
		var noon := clampf(1.0 - absf(t - 0.5) / 0.08, 0.0, 1.0)
		act += THIRST_SUN_GAIN * noon
	if warmth < BODY_HYPO_WARN:
		act -= COLD_THIRST_CUT
	_thirst_act = clampf(act, 0.85, 1.55)

func _water_near() -> bool:
	var p := _player_node
	if p == null:
		_player_node = _find_player()
		p = _player_node
	if p == null:
		return false
	var o := p.global_position
	# 沙漠绿洲 / 旱原渗水：这些是固定水源节点，不在 world_gen 的 is_water_at 场里
	# （它们只是一个小水盘，不是可游泳水体）。距离按池面半径留 0.8 m 余量。
	for n in get_tree().get_nodes_in_group(&"water_source"):
		var src := n as Node3D
		if src == null or not is_instance_valid(src):
			continue
		var radius := 2.2
		if src.get("pool_radius") != null:
			radius = float(src.get("pool_radius"))
		if o.distance_to(src.global_position) <= radius + 0.8:
			return true
	var sc := get_tree().current_scene
	if sc == null or not sc.has_method("is_water_at"):
		return false
	if bool(sc.call("is_water_at", o.x, o.z)):
		return true
	# 8 个方向 × 1.6 m：站在岸上、脚尖离水半米也算「在水边」
	for i in range(8):
		var a := TAU * float(i) / 8.0
		if bool(sc.call("is_water_at", o.x + cos(a) * 1.6, o.z + sin(a) * 1.6)):
			return true
	return false

func _find_player() -> Node3D:
	var n := get_tree().get_first_node_in_group(&"player")
	if n == null:
		var sc := get_tree().current_scene
		if sc != null:
			n = sc.get_node_or_null("Player")
	if n == null:
		var r := get_tree().root
		if r != null:
			n = r.find_child("Player", true, false)
	return n as Node3D

## 音效走组发现，没有 audio 系统时静默——生存系统的正确性不依赖音效
func _sfx(id: String) -> void:
	var a := get_tree().get_first_node_in_group(&"audio")
	if a != null and a.has_method("play"):
		a.call("play", id, Vector3.ZERO, 0.0)

# ---------------------------------------------------------------- 存档
func save_state() -> Dictionary:
	return {
		"hp": hp, "hunger": hunger, "thirst": thirst, "warmth": warmth,
		"dead": _dead, "pot_charge": _pot_charge,
	}

func load_state(d: Dictionary) -> void:
	if d == null or d.is_empty():
		return
	hp = clampf(float(d.get("hp", hp)), 0.0, MAXV)
	hunger = clampf(float(d.get("hunger", hunger)), 0.0, MAXV)
	thirst = clampf(float(d.get("thirst", thirst)), 0.0, MAXV)
	# 旧存档的 warmth 是 0~100 抽象值：>50 视为旧档，折算成 25~37℃ 的核心体温。
	# 新档最大只有 42℃，不会和旧刻度撞上。
	var w := float(d.get("warmth", warmth))
	if w > 50.0:
		w = BODY_MIN + clampf(w, 0.0, MAXV) * 0.12
	warmth = clampf(w, BODY_MIN, BODY_MAX)
	_pot_charge = clampi(int(d.get("pot_charge", _pot_charge)), 0, 1)
	# 旧写法把存档里的 dead 原样搬回来（或 hp<=0 就直接判死），而全工程没有任何
	# 复位入口 —— 结果是「死过一次 = 这局永远开不了口」，读档即死档。
	# 现在读档一律复活：死亡只是这一局的中断，不是存档的既定事实。
	# 四项属性各抬到安全下限，否则读回来 0 饥饿会在 0.1 s 内又把人饿死。
	_dead = false
	_invuln = 0.0
	hp = maxf(hp, REVIVE_HP)
	hunger = maxf(hunger, REVIVE_HUNGER)
	thirst = maxf(thirst, REVIVE_THIRST)
	warmth = maxf(warmth, REVIVE_WARMTH)
	# 读档后强制推一次，否则 HUD 会继续显示旧值
	_sent = Vector4(-999.0, -999.0, -999.0, -999.0)
	_flush_changed()

## 复活入口：把「已倒下」这一局拉回来。
## 为什么单独开一个函数而不是让 load_state 包办：死亡后 _process 第一行就 return，
## 光把 _dead 置 false 不够——四项属性还停在 0，下一帧照样饿死。
## 所以这里一次性把状态推到安全线，并且强制重推 changed 让 HUD 立刻刷新。
func revive() -> void:
	_dead = false
	_invuln = 0.0
	hp = maxf(hp, REVIVE_HP)
	hunger = maxf(hunger, REVIVE_HUNGER)
	thirst = maxf(thirst, REVIVE_THIRST)
	warmth = maxf(warmth, REVIVE_WARMTH)
	_starve_t = 0.0
	_thirst_t = 0.0
	_cold_t = 0.0
	_freeze_grace = 0.0
	_heat_t = 0.0
	_heat_grace = 0.0
	_sent = Vector4(-999.0, -999.0, -999.0, -999.0)
	_flush_changed()
