# -*- coding: utf-8 -*-
## 棚屋：把「有屋顶」从文案变成系统事实，并承担「睡到天亮」。
##
## 职责有三件，全部围绕同一个距离口径：
##   1. 进 `shelter` 组：survival._tick_warmth() 按 SHELTER_RADIUS 识别屋檐，
##      夜/雨体温流失压到 1/4；quest 的 t6 也用同一个组判「在屋顶下过夜」。
##   2. 白天按 E 给真实提示，不再让玩家对着模型猜。
##   3. 夜间按 E 睡觉：跳到清晨，并按跳过的秒数结算生存与食物腐坏。
##
## 睡眠为什么由棚屋发起、而不是写进 day_night：
##   跳时本身是时间轴的事（day_night.skip_to），但「睡一觉要付多少饥饿/口渴」
##   是生存结算，属于 survival；「包里的肉会坏」属于 inventory。
##   棚屋只是那个把三件事串起来的交互点，不自己持有任何数值表。
##
## 刻意不做的事：不恢复额外 HP、不新增「睡眠值」资源、不做黑屏过场。
## 回血仍走 survival 原有的「吃饱 + 不渴 + 体温正常」门槛，睡一觉只是让它有时间走完。
extends Node3D

## 入夜阈值：与 quest 的 NIGHT_T 同值（0.78 天才真的黑下来）。
const SLEEP_T_MIN := 0.78
## 凌晨仍可补睡的上限（t ≤ 0.20）：再晚就快到天亮，跳时会短到没有意义。
const SLEEP_T_LATE := 0.20
## 醒来的时刻：0.25 是 day_night 的黎明关键帧，也在 quest 的 DAY_T(0.30) 之前，
## 所以「在棚屋里睡到天亮」能正常推进 t6。
const MORNING_T := 0.25

## interactor 用 `get("max_distance")` 读作用距离；这里给一个和棚屋体量匹配的值。
var max_distance := 4.0

func _ready() -> void:
	add_to_group(&"shelter")
	add_to_group(&"interactable")
	max_distance = 4.0

## interactor 只认 `interact()`（Interactable 基类的方法）。本脚本直接 extends Node3D，
## 所以补一层转发；否则按 E 只会走到 interaction_requested 信号，什么也不会发生。
func interact(actor: Node3D) -> void:
	_on_interact(actor)

func get_prompt(_actor: Node3D) -> String:
	if _is_dead():
		return "棚屋 · 屋檐下可保温"
	var t := _t_now()
	if _can_sleep_at(t):
		return "棚屋 · 按 E 睡到天亮"
	return "棚屋 · 屋檐下可保温（入夜可睡）"

func _on_interact(actor: Node3D) -> void:
	if _can_sleep_at(_t_now()):
		# 夜间只走睡眠分支；失败原因（站太远/系统未就绪）已在 _try_sleep 里说清楚，
		# 不再用下面那句保温提示把它覆盖掉。
		_try_sleep(actor)
		return
	# 白天：保留原有的一句保温说明，不让玩家以为 E 坏了。
	_notify("棚屋挡住了夜风：站在屋檐下体温流失会明显变慢；入夜后按 E 可以睡到天亮")

## 睡到天亮。返回 false 表示没睡（并已给出一条原因提示）。
func _try_sleep(actor: Node3D) -> bool:
	if _is_dead():
		_notify("已经倒下了，没法睡")
		return false
	# 必须真的站在屋檐下：最大交互距离 4.0 比屋顶判定半径（3.4）大一点，
	# 站得太靠外睡下去，quest 的 t6 不会算「在屋顶下过夜」，读起来会自相矛盾。
	if actor != null and actor.global_position.distance_to(global_position) > 3.4:
		_notify("再靠近一点，站到屋檐下才能睡")
		return false
	var dn := get_tree().get_first_node_in_group(&"day_night")
	if dn == null or not dn.has_method("skip_to") or not dn.has_method("seconds_until"):
		_notify("现在没法睡觉（昼夜系统未就绪）")
		return false
	var secs := float(dn.call("seconds_until", MORNING_T))
	if secs <= 0.0:
		_notify("还不到睡觉的时候")
		return false
	# 先结算、后跳时：生存的体感温度读的是「入睡时」的夜色（真正经历的夜寒），
	# 而不是醒来那一刻的清晨值。食物腐坏同理，按整段睡眠时间推进。
	var sv := get_tree().get_first_node_in_group(&"survival")
	if sv != null and sv.has_method("settle_time"):
		sv.call("settle_time", secs)
	var inv := get_tree().get_first_node_in_group(&"inventory")
	if inv != null and inv.has_method("advance_time"):
		inv.call("advance_time", secs)
	dn.call("skip_to", MORNING_T)
	_notify("你在棚屋里睡到天亮（跳过 %s）" % _fmt_secs(secs))
	return true

func _t_now() -> float:
	var dn := get_tree().get_first_node_in_group(&"day_night")
	if dn == null:
		return 0.5
	return clampf(float(dn.get("t")), 0.0, 1.0)

func _can_sleep_at(t: float) -> bool:
	return t >= SLEEP_T_MIN or t <= SLEEP_T_LATE

func _is_dead() -> bool:
	var sv := get_tree().get_first_node_in_group(&"survival")
	return sv != null and sv.has_method("is_dead") and bool(sv.call("is_dead"))

func _fmt_secs(sec: float) -> String:
	var s := int(maxf(0.0, sec))
	var m := int(s / 60)
	var r := s % 60
	if m <= 0:
		return "%d 秒" % r
	return "%d 分 %d 秒" % [m, r]

func _notify(text: String) -> void:
	var hud := get_tree().get_first_node_in_group(&"hud")
	if hud != null and hud.has_method("notice"):
		hud.call("notice", text)
