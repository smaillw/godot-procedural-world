# -*- coding: utf-8 -*-
## 新手任务链 —— 用一条「收集 → 点火 → 进食 → 造工具 → 造棚 → 过夜」的线，
## 把世界里的六个系统按学习成本从低到高串起来。
##
## 为什么一次只显示一个目标：六个目标同时挂在屏幕上，玩家会挑最简单的做，
## 而这条链的价值恰恰在于顺序——先有木头才能点火，先能过夜才敢走远。
##
## 为什么「一次只跑一个当前步」而不是记录所有事件：事件在别的步发生时不计数，
## 玩家不会因为「顺手攒了 3 块木头」而跳过点火这一步。这也是任务链而不是成就表的原因。
##
## 采集事件的两个来源很不一样，这里必须分开处理：
##   · 背包 added 信号——自己是订阅方，能立刻知道（木头走这条）；
##   · 篝火点燃——campfire.gd 没有「点着」信号（既有的接口不改），只能轮询。
##     0.5 s 一次足够：玩家从点火到看见提示，中间本来就有火焰粒子升起的延迟。
##
## 刻意不做的事：不画任务面板（HUD 归 Lead）、不改 campfire/inventory、不发全局总线。

extends Node

signal objective_changed(text: String, tip: String)
signal quest_completed(id: String)

## 任务链 id（存档里存这个）
const CHAIN_ID := "intro"
## 轮询间隔（秒）：篝火状态没有信号，只能扫
const POLL := 0.5
## 入夜 / 天亮的 t 阈值（与 day_night.gd 的 0.75 黄昏、0.25 黎明错开一点：
## 0.78 才是天真的黑下来，0.30 时太阳已经照到地面，玩家「熬过夜」的感受在这两点之间）
const NIGHT_T := 0.78
const DAY_T := 0.30

## 任务表。need 是完成所需计数，event 是触发它的契约事件名（§5）。
## text/tip 直接进 HUD，写好读的中文比写代码重要。
## key 是当前步的主键位（HUD 单独画成小片，不再混在提示句里被截断）；
## 键位写法统一成「中文动作 + 方括号键名」，例如「造篝火 [B]」。
const STEPS := [
	{"id": "t1", "text": "收集 4 块木头", "tip": "地上的木堆点一下就能捡（造火 3 + 点火 1）",
		"key": "", "event": "wood_got", "need": 4},
	{"id": "t2", "text": "点燃一堆篝火", "tip": "造篝火（3 木），靠近按 [E] 点燃（1 木）",
		"key": "B", "event": "campfire_lit", "need": 1},
	{"id": "t3", "text": "吃 2 份食物", "tip": "在背包里按 [右键] 吃浆果",
		"key": "", "event": "ate_food", "need": 2},
	{"id": "t4", "text": "用木头造一个石斧", "tip": "循环切换当前工具",
		"key": "T", "event": "axe_crafted", "need": 1},
	{"id": "t5", "text": "建造一处避雨棚", "tip": "进入建造模式，选棚屋",
		"key": "B", "event": "shelter_built", "need": 1},
	{"id": "t6", "text": "在有屋顶的地方度过一夜", "tip": "待在棚屋屋檐下，直到天亮",
		"key": "", "event": "survived_night", "need": 1},
	# 草原切片（2026-12-14）：只在出生群落 = plain 时插入的两步。
	# 非 plain 局由 _sync_slice_steps() 直接跳过，玩家看不到这两条目标。
	{"id": "t6a", "text": "在风语石环点一堆火", "tip": "石环在营地 62 m 外；到环心造篝火，靠近按 [E] 点燃（7.5 m 内有火）",
		"key": "B", "event": "plains_ring_fire", "need": 1},
	{"id": "t6b", "text": "在石环守到天亮", "tip": "入夜后待在石环 12 m 内，保持环内有火，天亮时人还在环里",
		"key": "", "event": "plains_ring_night", "need": 1},
	# 冶炼线（2026-11-23）：新手链后半段。t6 之后玩家已有据点，
	# 才有能力跑「铁矿区 → 煤矿区 → 回家烧」这条往返；把三段拆开，
	# 每一步只让玩家记住一个动作（建炉 / 投料 / 打造）。
	{"id": "t7", "text": "建造一座石炉", "tip": "选石炉（8 木 + 6 燧石）",
		"key": "B", "event": "furnace_built", "need": 1},
	{"id": "t8", "text": "冶炼 1 块铁锭", "tip": "先在工作台做石镐，按 [5] 拿在手上挖矿；靠近石炉按 [E]：2 铁矿 + 1 煤，等 8 秒",
		"key": "E", "event": "iron_ingot_got", "need": 1},
	{"id": "t9", "text": "打造一把铁斧", "tip": "靠近工作台：2 铁锭 + 1 木 + 1 绳；铁锭够也可以先做铁镐",
		"key": "", "event": "iron_axe_crafted", "need": 1},
]

## 当前步索引（== STEPS.size() 表示全部完成）
var _step := 0
## 当前步的累计计数
var _count := 0
## 上一次真正发出去的目标文本，用来抑制重复 emit。
## 用不可能出现在目标里的哨兵串，而不是一开始就空——空串是「全部完成」的合法值，
## 拿它当初始值会让第一帧的 emit 被误判成「没变化」。
const UNSET := "<unset>"
var _last_text := UNSET
## 已点燃过的篝火（instance_id → true），避免同一堆火重复触发
var _lit_seen := {}
## 是否已经跨过入夜点（t > NIGHT_T），过夜判定需要「先黑过再亮」
var _night_seen := false
## 夜里是否真的在棚屋屋檐下待过：t6 的文案是「有屋顶的地方」，
## 只查「跨过入夜点」会把露天睡一夜也判过，必须补这一条。
var _roof_seen := false
## 草原切片 t6b：夜里是否在石环 12 m 内待过（与 t6 的 _roof_seen 同构）。
var _ring_night_seen := false
## 轮询计时
var _poll_t := 0.0
## 服务节点缓存
var _inv: Node = null
var _dn: Node = null
var _sv: Node = null
var _inv_retry := 0.0

func _ready() -> void:
	add_to_group(&"quest")
	_dn = get_tree().get_first_node_in_group(&"day_night")
	_sv = get_tree().get_first_node_in_group(&"survival")
	# inventory 可能比本节点晚进树（world_gen 是分阶段建场景的），
	# 所以先试一次，失败就交给 _process 里的低频重试。
	_try_connect_inventory()
	if _inv == null:
		call_deferred(&"_try_connect_inventory")
	# 首帧就把第一条目标推给 HUD。延迟一帧是因为 HUD 可能本帧还没 connect，
	# 早发了它也收不到，而 current_text() 仍然是对的。
	call_deferred(&"_flush_objective")

func _process(delta: float) -> void:
	# 任务全完成之后就只剩「保持状态」这一件事，不再扫世界
	if _finished():
		set_process(false)
		return
	# 草原切片的两步：出生群落不是 plain 就静默跳过（等 spawn 选完再判，见函数注释）。
	_sync_slice_steps()
	if _dn == null:
		_dn = get_tree().get_first_node_in_group(&"day_night")
	if _sv == null:
		_sv = get_tree().get_first_node_in_group(&"survival")
	_track_night()
	_poll_t -= delta
	if _poll_t > 0.0:
		return
	_poll_t = POLL
	if _inv == null or not is_instance_valid(_inv):
		_inv_retry -= POLL
		if _inv_retry <= 0.0:
			_inv_retry = 2.0
			_try_connect_inventory()
	_scan_campfires()
	_poll_plains_ring()

# ---------------------------------------------------------------- 契约 API
## 事件入口。名字与 §5 一致；不认识的 event 直接忽略（别的系统将来加事件不会炸这里）。
func notify(event: String, data: Dictionary = {}) -> void:
	if _finished() or _step < 0 or _step >= STEPS.size():
		return
	var s: Dictionary = STEPS[_step]
	# 不是当前步的事件：不计算。任务链的关键就是「顺手的不能抢跑」。
	if String(s["event"]) != event:
		return
	var n := 1
	# 木头与食物可能一次来多份（data.amount）；其它事件都是「做成了」这一类，恒为 1
	if event == "wood_got" or event == "ate_food":
		n = maxi(1, int(data.get("amount", 1)))
	_count += n
	if _count < int(s["need"]):
		return
	_advance()

## 当前目标一行，空串表示无（全部完成）
func current_text() -> String:
	if _finished():
		return ""
	return String(STEPS[_step]["text"])

func current_tip() -> String:
	if _finished():
		return ""
	return String(STEPS[_step]["tip"])

## 当前步的主键位（如 "B" / "T" / "E" / "5"；空串表示没有单键）。
## HUD 把它画成提示行旁边的小片，动作句与键位不再挤在同一行里互相截断。
func current_key() -> String:
	if _finished():
		return ""
	return String(STEPS[_step].get("key", ""))

## 当前步 id（存档 / 调试用；不在契约里但不会和任何人冲突）
func current_id() -> String:
	if _finished():
		return ""
	return String(STEPS[_step]["id"])

func current_count() -> int:
	return _count

func is_finished() -> bool:
	return _finished()

# ---------------------------------------------------------------- 推进
func _advance() -> void:
	var prev := ""
	if _step >= 0 and _step < STEPS.size():
		prev = String(STEPS[_step]["id"])
	_step += 1
	_count = 0
	# 非 plain 局：t6 之后直接落到 t7，玩家不会看到切片两步。
	_sync_slice_steps()
	if prev == "t6b":
		_on_plains_slice_complete()
	if _finished():
		_flush_objective()
		quest_completed.emit(CHAIN_ID)
		_sfx("quest")
		return
	_flush_objective()
	_sfx("quest")

func _finished() -> bool:
	return _step >= STEPS.size()

# ---------------------------------------------------------------- 草原切片
## 世界节点只按 group 找：quest 在 world.tscn 里与 World 平级，
## 不写死路径，探针单独实例化 quest 时也不会因为缺节点报错。
func _world() -> Node:
	return get_tree().get_first_node_in_group(&"world_gen")

func _plains_active() -> bool:
	var w := _world()
	return w != null and w.has_method("plains_slice_active") \
		and bool(w.call("plains_slice_active"))

## 非 plain 局跳过 t6a/t6b。等 spawn_ready() 之后才判：
## 读档发生在世界生成早期时，biome 还没选完，提前跳过会把 plain 局的两步吞掉。
func _sync_slice_steps() -> void:
	if _finished():
		return
	var id := String(STEPS[_step]["id"])
	if id != "t6a" and id != "t6b":
		return
	var w := _world()
	# 没有世界节点（单独测 quest 的探针）：按旧链走，别把两步永远挂住。
	if w != null:
		if not w.has_method("spawn_ready") or not bool(w.call("spawn_ready")):
			return
		if _plains_active():
			return
	_step += 1
	_count = 0
	_sync_slice_steps()
	_flush_objective()

func _player_pos() -> Variant:
	var p := get_tree().get_first_node_in_group(&"player")
	if p == null:
		var sc := get_tree().current_scene
		if sc != null:
			p = sc.get_node_or_null("Player")
	if p == null or not (p is Node3D):
		return null
	return (p as Node3D).global_position

## 环内有火：7.5 m 内任意一堆点着的篝火（t6a 与 t6b 共用同一口径）。
func _ring_fire_lit(site: Vector2, radius: float) -> bool:
	for c in get_tree().get_nodes_in_group(&"campfire"):
		if not (c is Node3D):
			continue
		var lit := false
		if c.has_method("is_lit"):
			lit = bool(c.call("is_lit"))
		else:
			var v = c.get("_lit")
			lit = v != null and bool(v)
		if not lit:
			continue
		var n3 := c as Node3D
		if Vector2(n3.global_position.x, n3.global_position.z).distance_to(site) <= radius:
			return true
	return false

## t6a：环心 7.5 m 内有火。
## t6b：先跨过入夜点且人/火都在环内，天亮时人仍在 12 m 内、火还着着。
func _poll_plains_ring() -> void:
	if not _plains_active():
		return
	var id := current_id()
	if id != "t6a" and id != "t6b":
		return
	var w := _world()
	if w == null or not w.has_method("plains_slice_site"):
		return
	var site: Vector2 = w.call("plains_slice_site")
	var pp: Variant = _player_pos()
	if pp == null:
		return
	var p3 := pp as Vector3
	var d := Vector2(p3.x, p3.z).distance_to(site)
	var fire := _ring_fire_lit(site, 7.5)
	if id == "t6a":
		if fire:
			notify("plains_ring_fire", {})
		return
	if _dn == null:
		return
	var t := clampf(float(_dn.get("t")), 0.0, 1.0)
	if t > NIGHT_T:
		# 夜里在环 12 m 内待过：人不在环里就不记（火单独判，见天亮分支）。
		if d <= 12.0:
			_ring_night_seen = true
		return
	if t >= DAY_T or not _ring_night_seen:
		return
	if _sv != null and _sv.has_method("is_dead") and bool(_sv.call("is_dead")):
		return
	if d > 12.0 or not fire:
		return
	_ring_night_seen = false
	notify("plains_ring_night", {})

## 完成切片：写 world_state.counters["plains_ring_done"]、开环内保温、给一次完成提示。
func _on_plains_slice_complete() -> void:
	var w := _world()
	if w != null and w.has_method("set_plains_slice_done"):
		w.call("set_plains_slice_done")
	var ws := get_tree().get_first_node_in_group(&"world_state")
	if ws != null and ws.has_method("bump") \
			and int(ws.call("count", "plains_ring_done")) <= 0:
		ws.call("bump", "plains_ring_done")
	var hud := get_tree().get_first_node_in_group(&"hud")
	if hud != null and hud.has_method("notice"):
		hud.call("notice", "风语石环守住了这一夜 · 环内 10 m 获得棚屋级保温")

## 文本真的变了才 emit。HUD 收到 objective_changed 会重排一次面板，
## 每帧无脑发的话会把它拖成每帧一次布局。
func _flush_objective() -> void:
	var txt := current_text()
	if txt == _last_text:
		return
	_last_text = txt
	objective_changed.emit(txt, current_tip())

# ---------------------------------------------------------------- 世界观察
## 连背包的 added 信号。用 Callable 而不是字符串，Godot 4 里字符串连接迟早出错。
func _try_connect_inventory() -> void:
	if _inv != null and is_instance_valid(_inv):
		return
	var n := get_tree().get_first_node_in_group(&"inventory")
	if n == null:
		return
	_inv = n
	if _inv.has_signal("added"):
		var cb := Callable(self, &"_on_inv_added")
		# 先断开再连，避免重试路径把同一个回调连两遍（一次捡木头推两步）
		if _inv.is_connected(&"added", cb):
			_inv.disconnect(&"added", cb)
		_inv.connect(&"added", cb)

func _on_inv_added(kind: String, n: int) -> void:
	if kind != "wood":
		return
	notify("wood_got", {"amount": n})

## 扫一遍篝火组，找「刚点着」的那一堆。
## 记 instance_id 而不是节点引用：篝火燃尽后会重新可点，但节点不销毁（campfire.gd 的设计），
## 所以「点过一次」这个事实一辈子只该触发一次。
func _scan_campfires() -> void:
	for c in get_tree().get_nodes_in_group(&"campfire"):
		var lit := false
		if c.has_method("is_lit"):
			lit = bool(c.call("is_lit"))
		else:
			var v = c.get("_lit")
			lit = v != null and bool(v)
		if not lit:
			continue
		var id := int(c.get_instance_id())
		if _lit_seen.has(id):
			continue
		_lit_seen[id] = true
		notify("campfire_lit", {})

## 过夜判定：必须先跨过入夜点（t > NIGHT_T），再等到天亮（t < DAY_T）。
## 两个阈值之间隔着大半夜，所以「站在火边等到天亮」这件事本身不需要额外计分。
func _track_night() -> void:
	if _dn == null:
		return
	var t := clampf(float(_dn.get("t")), 0.0, 1.0)
	if t > NIGHT_T:
		_night_seen = true
		if _in_shelter():
			_roof_seen = true
		return
	if not _night_seen or t >= DAY_T:
		return
	# 死人不算「度过」：否则原地躺一夜也能过任务
	if _sv != null and _sv.has_method("is_dead") and bool(_sv.call("is_dead")):
		return
	# 文案是「在有屋顶的地方」：夜里必须真的进过 shelter，且天亮时仍在屋檐下。
	if not _roof_seen or not _in_shelter():
		return
	_night_seen = false
	_roof_seen = false
	notify("survived_night", {})

## t6 的屋顶判定：玩家必须站在棚屋根节点 SHELTER_RADIUS 内。
## 与 survival 的保温半径保持同一个数，避免「能保温但不算屋顶」的口径分裂。
func _in_shelter() -> bool:
	var p := get_tree().get_first_node_in_group(&"player")
	if p == null:
		var sc := get_tree().current_scene
		if sc != null:
			p = sc.get_node_or_null("Player")
	if p == null or not (p is Node3D):
		return false
	var pp := p as Node3D
	for s in get_tree().get_nodes_in_group(&"shelter"):
		var n3 := s as Node3D
		if n3 == null or not is_instance_valid(n3):
			continue
		if pp.global_position.distance_to(n3.global_position) <= 3.4:
			return true
	return false

func _sfx(id: String) -> void:
	var a := get_tree().get_first_node_in_group(&"audio")
	if a != null and a.has_method("play"):
		a.call("play", id, Vector3.ZERO, 0.0)

# ---------------------------------------------------------------- 存档
func save_state() -> Dictionary:
	return {
		"id": current_id(),
		"step": _step,
		"count": _count,
		"night_seen": _night_seen,
		"roof_seen": _roof_seen,
		"ring_night_seen": _ring_night_seen,
	}

func load_state(d: Dictionary) -> void:
	if d == null or d.is_empty():
		return
	# 优先按 id 定位：以后在链中间插入一步时，纯下标恢复会把玩家弹回错的步
	var id := String(d.get("id", ""))
	var idx := -1
	if id != "":
		for i in range(STEPS.size()):
			if String(STEPS[i]["id"]) == id:
				idx = i
				break
	if idx < 0:
		idx = clampi(int(d.get("step", 0)), 0, STEPS.size())
	_step = idx
	_count = maxi(0, int(d.get("count", 0)))
	_night_seen = bool(d.get("night_seen", false))
	_roof_seen = bool(d.get("roof_seen", false))
	# 旧档没有这个键 → false；读档后如果当前步已是 t7+，切片两步天然被跳过。
	_ring_night_seen = bool(d.get("ring_night_seen", false))
	# 读档可能把「本局已完成」改回「还没做完」（重开一局 / 读旧档），
	# 所以这里必须把 _process 重新打开，而不只是关。
	set_process(not _finished())
	# 强制重发一次：读档后 HUD 显示的是旧目标
	_last_text = UNSET
	_flush_objective()
