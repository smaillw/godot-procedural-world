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
const RING_STAY_R := 12.0
const RING_FIRE_R := 7.5
const RING_HINT_R := 20.0

## 基础链（t1–t9）保持不变。草原切片只在 spawn_biome == plain 时，
## 在 t6 之后插入 SLICE_STEPS 两步；其他群落看到的就是原样 t1–t9。
const BASE_STEPS := [
	{"id": "t1", "text": "收集 4 块木头", "tip": "地上的木堆点一下就能捡（造火 3 + 点火 1）",
		"event": "wood_got", "need": 4},
	{"id": "t2", "text": "点燃一堆篝火", "tip": "按 B 造篝火（3 木），再靠近按 E 点燃（1 木）",
		"event": "campfire_lit", "need": 1},
	{"id": "t3", "text": "吃 2 份食物", "tip": "按鼠标右键吃背包里的浆果",
		"event": "ate_food", "need": 2},
	{"id": "t4", "text": "用木头造一个石斧", "tip": "按 T 查看当前工具",
		"event": "axe_crafted", "need": 1},
	{"id": "t5", "text": "建造一处避雨棚", "tip": "按 B 进入建造模式，选 shelter",
		"event": "shelter_built", "need": 1},
	{"id": "t6", "text": "在有屋顶的地方度过一夜", "tip": "建好棚屋，入夜后待在屋檐下，直到天亮",
		"event": "survived_night", "need": 1},
	# 冶炼线（2026-11-23）：新手链后半段。t6 之后玩家已有据点，
	# 才有能力跑「铁矿区 → 煤矿区 → 回家烧」这条往返；把三段拆开，
	# 每一步只让玩家记住一个动作（建炉 / 投料 / 打造）。
	{"id": "t7", "text": "建造一座石炉", "tip": "按 B 选石炉（8 木 + 6 燧石）",
		"event": "furnace_built", "need": 1},
	{"id": "t8", "text": "冶炼 1 块铁锭", "tip": "先在工作台做石镐并按 5 拿在手上挖矿；靠近石炉按 E：2 铁矿 + 1 煤，等 8 秒",
		"event": "iron_ingot_got", "need": 1},
	{"id": "t9", "text": "打造一把铁斧", "tip": "靠近工作台：2 铁锭 + 1 木 + 1 绳；铁锭够也可以先做铁镐",
		"event": "iron_axe_crafted", "need": 1},
]

## 草原垂直切片：只在 plain 出生时插到 t6 与 t7 之间。
## 目标不是另起一套任务，而是把「过夜」之后空出来的那一段补上：
## 去石环 → 点火 → 守夜 → 拿回环内保温，再接回原有冶炼线。
const SLICE_STEPS := [
	{"id": "t6a", "text": "在风语石环点燃一堆篝火",
		"tip": "石环在营地附近：沿踩实的兽径走到环心，按 B 建篝火再按 E 点燃",
		"event": "ring_fire_lit", "need": 1},
	{"id": "t6b", "text": "守住石环的火，熬到天亮",
		"tip": "留在环内 12 m；火灭了补一堆，天亮时火要亮着",
		"event": "ring_kept", "need": 1},
]

## 当前步索引（== _steps.size() 表示全部完成）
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
## 轮询计时
var _poll_t := 0.0
## 服务节点缓存
var _inv: Node = null
var _dn: Node = null
var _sv: Node = null
var _inv_retry := 0.0

## 本次实际跑的步表：BASE_STEPS + 可能的 SLICE_STEPS。
## 之所以等到 world_gen 给出 spawn_ready 才装配，是因为出生群落要生成后才确定。
var _steps: Array = []
var _steps_ready := false
## 读档早于步表装配时先存这里，装配完再套。
var _pending_load: Dictionary = {}
## 本次出生是否落在草原（只有 true 才插入石环两步）
var _slice_active := false
## 石环中心（Vector3(1e20,0,0) = 未取到）
var _ring_site := Vector3(1e20, 0.0, 0.0)
## t6a 是否已经报过「环心火点着了」（每步只报一次）
var _ring_lit_reported := false
## 今夜是否在石环附近待过（t6b 的「先黑过」）
var _ring_night_seen := false
## 是否已经弹过首次靠近石环的引导
var _ring_visited := false
## 是否已经把完成态写回地标（避免每帧重复调）
var _slice_done_applied := false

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
	# 出生群落没判定完之前，_finished() 恒为 false，不会把本节点提前关掉。
	_ensure_steps()
	# 任务全完成之后就只剩「保持状态」这一件事，不再扫世界
	if _finished():
		set_process(false)
		return
	if _dn == null:
		_dn = get_tree().get_first_node_in_group(&"day_night")
	if _sv == null:
		_sv = get_tree().get_first_node_in_group(&"survival")
	_track_night()
	_track_ring_night()
	_tick_ring_hint()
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

# ---------------------------------------------------------------- 契约 API
## 事件入口。名字与 §5 一致；不认识的 event 直接忽略（别的系统将来加事件不会炸这里）。
func notify(event: String, data: Dictionary = {}) -> void:
	_ensure_steps()
	if not _steps_ready:
		return
	if _finished() or _step < 0 or _step >= _steps.size():
		return
	var s: Dictionary = _steps[_step]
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

## 当前目标一行，空串表示无（全部完成 / 出生群落尚未判定）
func current_text() -> String:
	_ensure_steps()
	if not _steps_ready or _finished():
		return ""
	return String(_steps[_step]["text"])

func current_tip() -> String:
	_ensure_steps()
	if not _steps_ready or _finished():
		return ""
	if String(_steps[_step]["id"]) == "t6a":
		var hint := _ring_hint()
		if hint != "":
			return "石环在%s：沿兽径走到环心" % hint
	return String(_steps[_step]["tip"])

## 当前步 id（存档 / 调试用；不在契约里但不会和任何人冲突）
func current_id() -> String:
	_ensure_steps()
	if not _steps_ready or _finished():
		return ""
	return String(_steps[_step]["id"])

func current_count() -> int:
	return _count

func is_finished() -> bool:
	return _finished()

# ---------------------------------------------------------------- 推进
func _advance() -> void:
	var done_id := ""
	if _steps_ready and _step >= 0 and _step < _steps.size():
		done_id = String(_steps[_step]["id"])
	_step += 1
	_count = 0
	_ring_lit_reported = false
	if done_id == "t6a":
		# 从「点着火」这一刻重新计夜：不然白天先点火的玩家可能在下一个黎明
		# 直接复用点火前的 _ring_night_seen 秒过 t6b。
		_ring_night_seen = false
		_notice("石环的火点起来了。守住一夜到天亮。")
	if done_id == "t6b":
		_mark_slice_done()
		_notice("风语石环亮起：环内夜里更暖。你在这里站稳了脚。")
	if _finished():
		_flush_objective()
		quest_completed.emit(CHAIN_ID)
		_sfx("quest")
		return
	_flush_objective()
	_sfx("quest")

func _finished() -> bool:
	if not _steps_ready:
		return false
	return _step >= _steps.size()

## 文本真的变了才 emit。HUD 收到 objective_changed 会重排一次面板，
## 每帧无脑发的话会把它拖成每帧一次布局。
func _flush_objective() -> void:
	var txt := current_text()
	if txt == _last_text:
		return
	_last_text = txt
	objective_changed.emit(txt, current_tip())

## 装配本次步表。world_gen 的 spawn_ready() 一旦为真就不再变，
## 所以这里只会真正装配一次；出生群落不是 plain 时 _steps 就是原样 t1–t9。
func _ensure_steps() -> void:
	if _steps_ready:
		return
	var sc := get_tree().current_scene
	if sc == null or not sc.has_method("spawn_ready") or not bool(sc.call("spawn_ready")):
		return
	_slice_active = sc.has_method("plains_slice_active") and bool(sc.call("plains_slice_active"))
	_steps.clear()
	for s in BASE_STEPS:
		_steps.append(s)
		if _slice_active and String(s["id"]) == "t6":
			for q in SLICE_STEPS:
				_steps.append(q)
	_steps_ready = true
	if not _pending_load.is_empty():
		var d := _pending_load
		_pending_load = {}
		_apply_load(d)
	_apply_slice_done_if_needed()
	_last_text = UNSET
	_flush_objective()

## 读档/完成态回写：只要 world_state 里记过 plains_ring_done，
## 就把地标的 done 打开（survival 靠它给环内保温）。
func _apply_slice_done_if_needed() -> void:
	if not _slice_active or _slice_done_applied:
		return
	# 只认 world_state 的计数：旧存档（没有这个 key）不会被白送环内保温。
	var ws := get_tree().get_first_node_in_group(&"world_state")
	if ws == null or not ws.has_method("count"):
		return
	if int(ws.call("count", "plains_ring_done")) <= 0:
		return
	_slice_done_applied = true
	var sc := get_tree().current_scene
	if sc != null and sc.has_method("set_plains_slice_done"):
		sc.call("set_plains_slice_done")

func _mark_slice_done() -> void:
	var ws := get_tree().get_first_node_in_group(&"world_state")
	if ws != null and ws.has_method("bump"):
		ws.call("bump", "plains_ring_done", 1)
	var sc := get_tree().current_scene
	if sc != null and sc.has_method("set_plains_slice_done"):
		sc.call("set_plains_slice_done")
	_slice_done_applied = true

func _notice(text: String) -> void:
	var hud := get_tree().get_first_node_in_group(&"hud")
	if hud == null or not hud.has_method("notice"):
		return
	hud.call("notice", text)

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
		# 石环的火单独判：它可能早于 t6a 就点着（提前踩点），所以不能只靠
		# 「第一次看到这堆火」的 _lit_seen；按当前步 t6a + 位置来报一次。
		if _slice_active and not _ring_lit_reported and current_id() == "t6a":
			if _campfire_near_ring(c):
				_ring_lit_reported = true
				notify("ring_fire_lit", {})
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

## 石环的位置只在第一次需要时向 world_gen 要；world_gen 没这个方法
## （别的群落 / 旧世界）就返回哨兵，所有石环判定自然跳过。
func _ring_pos() -> Vector3:
	if _ring_site.x > 1e19:
		var sc := get_tree().current_scene
		if sc != null and sc.has_method("plains_slice_site"):
			_ring_site = sc.call("plains_slice_site")
	return _ring_site

func _player_node() -> Node3D:
	var p := get_tree().get_first_node_in_group(&"player")
	if p == null:
		var sc := get_tree().current_scene
		if sc != null:
			p = sc.get_node_or_null("Player")
	if p == null or not (p is Node3D):
		return null
	return p as Node3D

func _campfire_near_ring(c: Node) -> bool:
	var rp := _ring_pos()
	if rp.x > 1e19:
		return false
	var n3 := c as Node3D
	if n3 == null:
		return false
	return Vector2(n3.global_position.x - rp.x,
		n3.global_position.z - rp.z).length() <= RING_FIRE_R

func _ring_fire_lit_now() -> bool:
	for c in get_tree().get_nodes_in_group(&"campfire"):
		var lit := false
		if c.has_method("is_lit"):
			lit = bool(c.call("is_lit"))
		else:
			var v = c.get("_lit")
			lit = v != null and bool(v)
		if lit and _campfire_near_ring(c):
			return true
	return false

## t6b：夜里在石环 12 m 内待过，天亮时人还在环内、且环内有一堆点着的火。
## 不要求「同一堆火一直没灭」——火只烧 240 s，而夜约 370 s，补一堆本来就是设计。
func _track_ring_night() -> void:
	if not _slice_active or _dn == null:
		return
	var rp := _ring_pos()
	if rp.x > 1e19:
		return
	var pp := _player_node()
	if pp == null:
		return
	var t := clampf(float(_dn.get("t")), 0.0, 1.0)
	var near := Vector2(pp.global_position.x - rp.x,
		pp.global_position.z - rp.z).length() <= RING_STAY_R
	if t > NIGHT_T and near:
		_ring_night_seen = true
		return
	if not _ring_night_seen or t >= DAY_T:
		return
	if _sv != null and _sv.has_method("is_dead") and bool(_sv.call("is_dead")):
		return
	if not near or not _ring_fire_lit_now():
		return
	_ring_night_seen = false
	notify("ring_kept", {})

## 首次靠近石环的中文引导。只弹一次；之后靠任务提示和兽径。
func _tick_ring_hint() -> void:
	if not _slice_active or _ring_visited:
		return
	var rp := _ring_pos()
	if rp.x > 1e19:
		return
	var pp := _player_node()
	if pp == null:
		return
	if Vector2(pp.global_position.x - rp.x,
			pp.global_position.z - rp.z).length() <= RING_HINT_R:
		_ring_visited = true
		_notice("风语石环：旧牧道的界标。按 B 在环心建篝火，守住一夜。")

## 方向提示：只给四向 + 距离，够玩家抬脚就走，不引入指南针 UI。
func _ring_hint() -> String:
	var rp := _ring_pos()
	if rp.x > 1e19:
		return ""
	var pp := _player_node()
	if pp == null:
		return ""
	var dx := rp.x - pp.global_position.x
	var dz := rp.z - pp.global_position.z
	var dist := int(round(sqrt(dx * dx + dz * dz)))
	var dir := "北"
	if absf(dx) > absf(dz):
		dir = "东" if dx > 0.0 else "西"
	elif dz > 0.0:
		dir = "南"
	return "%s %d m" % [dir, dist]

func _sfx(id: String) -> void:
	var a := get_tree().get_first_node_in_group(&"audio")
	if a != null and a.has_method("play"):
		a.call("play", id, Vector3.ZERO, 0.0)

# ---------------------------------------------------------------- 存档
func save_state() -> Dictionary:
	_ensure_steps()
	return {
		"id": current_id(),
		"step": _step,
		"count": _count,
		"night_seen": _night_seen,
		"roof_seen": _roof_seen,
	}

func load_state(d: Dictionary) -> void:
	if d == null or d.is_empty():
		return
	_ensure_steps()
	if not _steps_ready:
		# 读档理论上发生在 generation_done 之后；这里仍留一条兜底，
		# 避免步表还没装配时把旧存档丢掉。
		_pending_load = d.duplicate(true)
		return
	_apply_load(d)

func _apply_load(d: Dictionary) -> void:
	# 优先按 id 定位：以后在链中间插入一步时，纯下标恢复会把玩家弹回错的步。
	# 旧存档（没有 t6a/t6b）读到 t7 时仍按 id 找到 t7，不会卡在切片步上。
	var id := String(d.get("id", ""))
	var idx := -1
	if id != "":
		for i in range(_steps.size()):
			if String(_steps[i]["id"]) == id:
				idx = i
				break
	if idx < 0:
		idx = clampi(int(d.get("step", 0)), 0, _steps.size())
	_step = idx
	_count = maxi(0, int(d.get("count", 0)))
	_night_seen = bool(d.get("night_seen", false))
	_roof_seen = bool(d.get("roof_seen", false))
	# 石环的当夜状态不存：读档后重新等一次入夜，避免「读档即完成」。
	_ring_lit_reported = false
	_ring_night_seen = false
	# 读档可能把「本局已完成」改回「还没做完」（重开一局 / 读旧档），
	# 所以这里必须把 _process 重新打开，而不只是关。
	set_process(not _finished())
	_apply_slice_done_if_needed()
	# 强制重发一次：读档后 HUD 显示的是旧目标
	_last_text = UNSET
	_flush_objective()
