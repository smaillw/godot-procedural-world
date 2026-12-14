# -*- coding: utf-8 -*-
## 背包 —— F1 采集闭环的最小数据层。
##
## 只做三件事：**计数、负重上限、变更通知**。不碰 UI、不碰场景。
## 约定：`add()` 返回「实际接收量」，超重时小于请求量（调用方据此给玩家反馈，
## 而不是静默吞掉）。
##
## 挂法：world.tscn 里作为一个 Node 挂在 World 下，并自动加入 "inventory" 组，
## 采集物通过 `get_tree().get_first_node_in_group("inventory")` 找到它。
##
## 2026-12-14 腐坏：在纯计数模型上**旁挂**一张 `fresh` 表（kind → 剩余鲜度秒数），
## 而不是把每件食物拆成独立实例。取舍：
##   · counts 的结构完全不变，旧存档（只有 kind→数量）照常读，缺失的鲜度按「刚采到」补齐；
##   · 同一 kind 的整叠共用一条鲜度，取用不会刷新，新采的也不会把旧的顶成新鲜
##     （合并时取更小的剩余值）——这是「纯计数」下唯一不产生无限保鲜漏洞的做法；
##   · 一旦归零，整叠原地换成 `rot`（腐烂物），数量不变，所以不会凭空多出/少掉负重。
## 木箱（chest.gd）用同一张 SPOIL_SECONDS 表与同一个静态 tick_spoil()，口径只有一份。
extends Node

## 任何一次 add / 变化后发出（UI 只订阅这个，不轮询）
signal changed(counts: Dictionary, total: int, capacity: int)
## 某一种东西被接收了（HUD 用来闪一下数字）
signal added(kind: String, n: int)
## 某一叠食物放坏了（kind 原种类，n 数量，into 通常是 "rot"）
## HUD 不强制订阅：本脚本同时会走 hud.notice() 给一条人话提示。
signal spoiled(kind: String, n: int, into: String)

## 负重上限（单位）。两周计划 v2 §F1：负重 20
@export var capacity: int = 20

var counts: Dictionary = {}
## kind → 剩余鲜度（秒）。只登记会腐坏的食物；非食物/腐烂物不进来。
var fresh: Dictionary = {}

# ---------------------------------------------------------------- 腐坏表
## 保鲜时长（**游戏秒**）。本作一昼夜 DAY_LENGTH = 720 s，所以：
##   生肉 1 天 / 蘑菇 1 天 / 浆果 1.5 天 / 熟食 1.5~2 天 / 面包 3 天。
## 生食短、熟食长是刻意让「烤一下」同时买到饱腹和保存期；
## 浆果比蘑菇长，因为它是补水主力，不该逼玩家半天内跑回灌木。
## 键名同时收单复数与 survival.FOOD 里的别名，避免「背包里明明有 meat 却不计鲜度」。
const SPOIL_SECONDS := {
	"berries": 1080.0, "berry": 1080.0,
	"mushrooms": 720.0, "mushroom": 720.0,
	"raw_meat": 720.0, "meat_raw": 720.0, "meat": 720.0,
	"cooked_meat": 1440.0, "meat_cooked": 1440.0,
	"cooked_mushroom": 1080.0,
	"bread": 2160.0,
}
## 坏掉之后变成什么。刻意不是「直接消失」：玩家能看到「我忘了吃」的后果，
## 也保留了「把腐烂物塞进木箱腾背包」这条处理路径。
const SPOIL_INTO := "rot"
## 剩余鲜度低于总保鲜期的这个比例时，提示一次「快坏了」。
const SPOIL_WARN_RATIO := 0.25

## 提示文案用的中文名。只覆盖会腐坏的这几种 + 腐烂物；
## 其余物品名仍然由 hud.gd / ItemDB 负责，背包数据层不抢翻译权。
const SPOIL_NAME := {
	"berries": "浆果", "berry": "浆果",
	"mushrooms": "蘑菇", "mushroom": "蘑菇",
	"raw_meat": "生肉", "meat_raw": "生肉", "meat": "生肉",
	"cooked_meat": "熟肉", "meat_cooked": "熟肉",
	"cooked_mushroom": "烤蘑菇",
	"bread": "面包",
	"rot": "腐烂物",
}

## 已经提示过「快坏了」的 kind，避免每帧刷同一条提示。
## 该叠被取空或已经坏掉时清掉，重新采到才会再次提醒。
var _warned: Dictionary = {}

func _ready() -> void:
	add_to_group(&"inventory")

func _process(delta: float) -> void:
	# 没有任何会腐坏的东西时直接跳过，背包在大多数时间是零成本的。
	if fresh.is_empty():
		return
	_tick_spoil(delta)

## 已有总量
func total() -> int:
	var t := 0
	for k in counts:
		t += int(counts[k])
	return t

func count_of(kind: String) -> int:
	return int(counts.get(kind, 0))

func remaining() -> int:
	return maxi(0, capacity - total())

## 扩容负重上限（行囊 / 背包升级）。
## 只升不降是有意的：扩容是「玩出来的进度」，不是可回退的临时状态；
## 而且读档顺序是先建节点再 load_state，若这里允许调小，某次旧档覆盖就能
## 把玩家辛苦织的行囊悄悄收回 20，而背包里那 30 件东西还在 —— 直接爆容量。
func expand_to(n: int) -> void:
	var next := maxi(capacity, n)
	if next == capacity:
		return
	capacity = next
	# 契约 §1：容量属于「改动」，必须复用同一个 changed 信号，
	# 否则 HUD 上的 20/30 要等下一次拾取才刷新。
	changed.emit(counts, total(), capacity)

## 尝试放入 n 个 kind，返回**实际接收量**（0 表示背包满了）。
## fresh_seconds 是「这批东西还剩多少鲜度」：木箱搬运/拆箱时传原值，
## 采集/制作走默认 -1（按满鲜度算）。同 kind 合并时取更小的剩余值，
## 保证新采的不会把快坏的那叠续命。
func add(kind: String, n: int, fresh_seconds: float = -1.0) -> int:
	if n <= 0:
		return 0
	var accept := mini(n, remaining())
	if accept <= 0:
		return 0
	counts[kind] = int(counts.get(kind, 0)) + accept
	_track_fresh(kind, fresh_seconds)
	changed.emit(counts, total(), capacity)
	added.emit(kind, accept)
	return accept

## 尝试取走 n 个 kind，返回**实际取走量**（不足时只取走现有的，0 表示一个都没有）。
## 与 add() 对称：调用方拿返回值判断成功与否，而不是先查再扣（那中间有帧差）。
func take(kind: String, n: int) -> int:
	if n <= 0:
		return 0
	var have := int(counts.get(kind, 0))
	var got := mini(n, have)
	if got <= 0:
		return 0
	var left := have - got
	if left <= 0:
		counts.erase(kind)
		fresh.erase(kind)
		_warned.erase(kind)
	else:
		counts[kind] = left
	changed.emit(counts, total(), capacity)
	return got

# ---------------------------------------------------------------- 腐坏
## 给 UI / 木箱查询：某 kind 还剩多少秒鲜度。不会腐坏的返回 -1。
func fresh_of(kind: String) -> float:
	if not is_perishable(kind):
		return -1.0
	return float(fresh.get(kind, spoil_life(kind)))

## 0..1 的鲜度比例，供 UI 画「将坏」标记；不会腐坏返回 1.0。
func fresh_ratio(kind: String) -> float:
	var life := spoil_life(kind)
	if life <= 0.0:
		return 1.0
	return clampf(fresh_of(kind) / life, 0.0, 1.0)

## 批量推进「游戏时间」：睡觉跳时与实时 tick 共用这一条。
## 同时把木箱也推一遍 —— 木箱里的食物必须和背包一起坏，
## 否则「存进箱子 = 永久保鲜」，腐坏系统一半的张力就没了。
func advance_time(seconds: float) -> void:
	if seconds <= 0.0:
		return
	_tick_spoil(seconds)
	if not is_inside_tree():
		return
	for n in get_tree().get_nodes_in_group(&"chest"):
		if n != null and is_instance_valid(n) and n.has_method("advance_time"):
			n.call("advance_time", seconds)

func _tick_spoil(seconds: float) -> void:
	if seconds <= 0.0 or fresh.is_empty():
		return
	var events := tick_spoil(counts, fresh, _warned, seconds)
	if events.is_empty():
		return
	changed.emit(counts, total(), capacity)
	for e in events:
		var parts: Array = e
		if String(parts[0]) == "spoiled":
			spoiled.emit(String(parts[1]), int(parts[2]), SPOIL_INTO)
	_notify(" · ".join(PackedStringArray(events_text(events))))

## 新东西进背包时登记鲜度。`fresh_seconds < 0` 表示「按满鲜度」。
func _track_fresh(kind: String, fresh_seconds: float) -> void:
	var life := spoil_life(kind)
	if life <= 0.0:
		return
	var left := life if fresh_seconds < 0.0 else clampf(fresh_seconds, 0.01, life)
	if fresh.has(kind):
		fresh[kind] = minf(float(fresh[kind]), left)
	else:
		fresh[kind] = left
	# 还新鲜就允许下次「快坏了」再提醒一次
	if float(fresh[kind]) > life * SPOIL_WARN_RATIO:
		_warned.erase(kind)

## 读档恢复。旧档没有这张表：所有食物按「刚采到」补齐，不让玩家一读档就烂一包。
func load_fresh_state(d) -> void:
	fresh.clear()
	_warned.clear()
	if not (d is Dictionary):
		return
	for k in counts:
		var kind := String(k)
		var life := spoil_life(kind)
		if life <= 0.0:
			continue
		var left := life
		if (d as Dictionary).has(kind):
			left = clampf(float((d as Dictionary)[kind]), 0.01, life)
		fresh[kind] = left

## 存档用：只导出合法且仍有数量的鲜度。
func fresh_state() -> Dictionary:
	var out := {}
	for k in fresh:
		var kind := String(k)
		if int(counts.get(kind, 0)) > 0 and spoil_life(kind) > 0.0:
			out[kind] = float(fresh[k])
	return out

static func spoil_life(kind: String) -> float:
	return float(SPOIL_SECONDS.get(kind, 0.0))

static func is_perishable(kind: String) -> bool:
	return spoil_life(kind) > 0.0

static func spoil_name(kind: String) -> String:
	return String(SPOIL_NAME.get(kind, kind))

## 把 [类型, kind, 数量] 的机器可读结果转成人话。放在静态侧，木箱也能直接复用。
static func events_text(events: Array) -> Array:
	var out: Array = []
	for e in events:
		if e is Array and (e as Array).size() >= 3:
			var parts: Array = e
			if String(parts[0]) == "spoiled":
				out.append("%s x%d 放坏了，变成腐烂物" % [spoil_name(String(parts[1])), int(parts[2])])
			elif String(parts[0]) == "warning":
				out.append("%s快坏了（约剩 %s）" % [spoil_name(String(parts[1])), _fmt_left(float(parts[2]))])
	return out

static func _fmt_left(sec: float) -> String:
	var s := int(maxf(0.0, sec))
	if s >= 120:
		return "%d 分钟" % int(round(float(s) / 60.0))
	return "%d 秒" % s

func _notify(text: String) -> void:
	if not is_inside_tree() or text.is_empty():
		return
	var hud := get_tree().get_first_node_in_group(&"hud")
	if hud != null and hud.has_method("notice"):
		hud.call("notice", text)

# ---------------------------------------------------------------- 腐坏核心（静态）
## inventory.gd 与 chest.gd 共用的腐坏推进。直接原地修改 counts / fresh，
## 返回机器可读事件数组：[["spoiled", kind, n], ["warning", kind, 剩余秒]]。
## 之所以做成静态函数而不是全局单例：木箱节点可能先于背包进树，
## 静态调用不依赖任何节点存在，也不会因为找不到 inventory 就静默不腐坏。
static func tick_spoil(
		counts: Dictionary, fresh: Dictionary, warned: Dictionary, seconds: float
) -> Array:
	var events: Array = []
	if seconds <= 0.0:
		return events
	for key in fresh.keys():
		var kind := String(key)
		if not counts.has(kind) or int(counts[kind]) <= 0:
			fresh.erase(key)
			warned.erase(kind)
			continue
		var left := float(fresh[key]) - seconds
		var life := float(SPOIL_SECONDS.get(kind, 0.0))
		if left <= 0.0:
			var n := int(counts[kind])
			counts.erase(kind)
			fresh.erase(key)
			warned.erase(kind)
			counts[SPOIL_INTO] = int(counts.get(SPOIL_INTO, 0)) + n
			events.append(["spoiled", kind, n])
			continue
		fresh[key] = left
		if life > 0.0 and left <= life * SPOIL_WARN_RATIO and not warned.has(kind):
			warned[kind] = true
			events.append(["warning", kind, left])
	return events
