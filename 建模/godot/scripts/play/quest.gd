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

## 基础链（t1–t9）保持不变。群落切片只在 spawn_biome 命中 SLICE_BY_BIOME 时，
## 在 t6 之后插入该群落的两步；其他群落看到的就是原样 t1–t9。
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

## 群落垂直切片：只在出生群落（或 --slice-biome 指定）对应的那一片插到 t6 与 t7 之间。
## 目标不是另起一套任务，而是把「过夜」之后空出来的那一段补上，再接回原有冶炼线。
## 每片都是两步：t6a 群落专属准备，t6b 在地标点火守夜。
## plain 保持原样（t6a 点火 / t6b 守夜），旧存档按 id 仍能落到同一步。
const SLICE_BY_BIOME := {
	"plain": {
		"name": "风语石环",
		"prep": {},
		"steps": [
			{"id": "t6a", "text": "在风语石环点燃一堆篝火",
				"tip": "石环在营地附近：沿踩实的兽径走到环心，按 B 建篝火再按 E 点燃",
				"event": "slice_fire_lit", "need": 1},
			{"id": "t6b", "text": "守住石环的火，熬到天亮",
				"tip": "留在环内 12 m；火灭了补一堆，天亮时火要亮着",
				"event": "slice_kept", "need": 1},
		],
		"prep_notice": "",
		"done_key": "plains_ring_done",
		"done_notice": "风语石环亮起：环内夜里更暖。你在这里站稳了脚。",
		"near_notice": "风语石环：旧牧道的界标。按 B 在环心建篝火，守住一夜。",
	},
	"lake": {
		"name": "雾泊栈桥",
		"prep": {"kind": "berries", "count": 2},
		"steps": [
			{"id": "t6a", "text": "在雾泊栈桥采 2 份湖畔浆果",
				"tip": "桥头岸线内侧有浆果丛；就在栈桥 12 m 内采",
				"event": "slice_prep", "need": 2},
			{"id": "t6b", "text": "在栈桥点燃引航火，守到天亮",
				"tip": "按 B 在桥头火塘建篝火并按 E 点燃；留在桥头 12 m，天亮时火要亮着",
				"event": "slice_kept", "need": 1},
		],
		"prep_notice": "湖畔浆果到手。桥头的柴火够点一夜。",
		"done_key": "lake_slice_done",
		"done_notice": "雾泊栈桥的引航火留住了：桥头风更润，口渴走得慢了。",
		"near_notice": "雾泊栈桥：旧渔人系船的石埠。桥头有浆果和菌子，适合过一夜。",
	},
	"forest": {
		"name": "古树根拱",
		"prep": {"kind": "mushrooms", "count": 2},
		"steps": [
			{"id": "t6a", "text": "在古树根拱采 2 份林下菌",
				"tip": "根拱下就是菌团；在拱 12 m 内采",
				"event": "slice_prep", "need": 2},
			{"id": "t6b", "text": "在根拱下点一堆火，守到天亮",
				"tip": "在根拱火塘按 B 建篝火再按 E 点燃；留在拱下 12 m",
				"event": "slice_kept", "need": 1},
		],
		"prep_notice": "林下菌到手。根拱挡住了风，适合生火。",
		"done_key": "forest_slice_done",
		"done_notice": "古树根拱的火没灭：树冠替你挡住了夜里的寒气。",
		"near_notice": "古树根拱：两株老树倒在一起，树下长满菌子。",
	},
	"highland": {
		"name": "风蚀石门",
		"prep": {"kind": "berries", "count": 2},
		"steps": [
			{"id": "t6a", "text": "在风蚀石门采 2 份高山浆果",
				"tip": "石门周围的山腰上有浆果；在门 12 m 内采",
				"event": "slice_prep", "need": 2},
			{"id": "t6b", "text": "在石门下点一堆火，守到天亮",
				"tip": "在门心火塘按 B 建篝火再按 E 点燃；留在门下 12 m",
				"event": "slice_kept", "need": 1},
		],
		"prep_notice": "高山浆果到手。石门替你挡住了一半山风。",
		"done_key": "highland_slice_done",
		"done_notice": "风蚀石门下的火没灭：门洞里比山坡上暖得多。",
		"near_notice": "风蚀石门：两根角砾撑起一道门，门后有人立过图腾。",
	},
	"snow": {
		"name": "雪窟暖石",
		"prep": {"kind": "mushrooms", "count": 2},
		"steps": [
			{"id": "t6a", "text": "在雪窟采 2 份雪下菌",
				"tip": "雪岩缝里有菌子；在雪窟 12 m 内采",
				"event": "slice_prep", "need": 2},
			{"id": "t6b", "text": "在雪窟生火，带着体温守到天亮",
				"tip": "在雪窟火塘按 B 建篝火再按 E 点燃；天亮时体温不能低于 12℃",
				"event": "slice_kept", "need": 1},
		],
		## 雪线专属：天亮时核心体温必须还在 12℃ 以上，否则不算「熬过雪夜」。
		"dawn_warmth": 12.0,
		"prep_notice": "雪下菌到手。雪岩挡住了风，但夜里还得靠火。",
		"done_key": "snow_slice_done",
		"done_notice": "雪窟的火留住了：暖石把夜里的寒气挡在外圈。",
		"near_notice": "雪窟暖石：六块雪岩围出的背风洼地，中间有一块火塘石。",
	},
	"desert": {
		"name": "沙下尖碑",
		"prep": {"kind": "mushrooms", "count": 2},
		"steps": [
			{"id": "t6a", "text": "在沙下尖碑采 2 份沙下菌",
				"tip": "碑影下的沙层里有菌子；在尖碑 12 m 内采",
				"event": "slice_prep", "need": 2},
			{"id": "t6b", "text": "在尖碑影里点一堆火，守到天亮",
				"tip": "在碑影火塘按 B 建篝火再按 E 点燃；留在碑影 12 m",
				"event": "slice_kept", "need": 1},
		],
		"prep_notice": "沙下菌到手。碑影里的夜比白天好过。",
		"done_key": "desert_slice_done",
		"done_notice": "沙下尖碑的火没灭：碑影里蓄住了一点凉气，口渴走得慢了。",
		"near_notice": "沙下尖碑：半截断碑只露出沙面，碑影里居然长着菌子。",
	},
	"mine": {
		"name": "井架灯台",
		"prep": {"kind": "mushrooms", "count": 2},
		"steps": [
			{"id": "t6a", "text": "在井架旁采 2 份矿下菌",
				"tip": "井架背阴的木柱下长着菌子；在井架 12 m 内采",
				"event": "slice_prep", "need": 2},
			{"id": "t6b", "text": "在井架点灯，守到天亮",
				"tip": "在井架火塘按 B 建篝火再按 E 点燃；留在井架 12 m",
				"event": "slice_kept", "need": 1},
		],
		"prep_notice": "矿下菌到手。井架背风，火能稳住。",
		"done_key": "mine_slice_done",
		"done_notice": "井架灯台亮了：井下不再是一片黑，夜里的风也被挡住了。",
		"near_notice": "井架灯台：四根方柱撑起的旧井架，柱脚长着菌子。",
	},
}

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

## 本次实际跑的步表：BASE_STEPS + 当前群落的两步切片。
## 之所以等到 world_gen 给出 spawn_ready 才装配，是因为出生群落要生成后才确定。
var _steps: Array = []
var _steps_ready := false
## 读档早于步表装配时先存这里，装配完再套。
var _pending_load: Dictionary = {}
## 本次出生是否落在有切片的群落（只有 true 才插入两步）
var _slice_active := false
## 本局切片群落 id（plain / lake / forest ...）与它的表项
var _slice_id := ""
var _slice_def: Dictionary = {}
## 地标中心（Vector3(1e20,0,0) = 未取到）
var _ring_site := Vector3(1e20, 0.0, 0.0)
## t6a 是否已经报过「地标火点着了」（每步只报一次）
var _ring_lit_reported := false
## 今夜是否在地标附近待过（t6b 的「先黑过」）
var _ring_night_seen := false
## 是否已经弹过首次靠近地标的引导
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
	if event == "wood_got" or event == "ate_food" or event == "slice_prep":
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
	var sid := String(_steps[_step]["id"])
	if sid == "t6a" or sid == "t6b":
		var hint := _ring_hint()
		if hint != "":
			var nm := String(_slice_def.get("name", "地标"))
			return "「%s」在%s；沿兽径走过去" % [nm, hint]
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
		# 从这一刻重新计夜：不然白天先做完准备的玩家可能在下一个黎明
		# 直接复用之前的 _ring_night_seen 秒过 t6b。
		_ring_night_seen = false
		var prep_notice := String(_slice_def.get("prep_notice", ""))
		if prep_notice != "":
			_notice(prep_notice)
		else:
			_notice("%s的火点起来了。守住一夜到天亮。"
				% String(_slice_def.get("name", "地标")))
	if done_id == "t6b":
		_mark_slice_done()
		var done_notice := String(_slice_def.get("done_notice", ""))
		if done_notice != "":
			_notice(done_notice)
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
## 所以这里只会真正装配一次；没有切片定义的群落就是原样 t1–t9。
func _ensure_steps() -> void:
	if _steps_ready:
		return
	var sc := get_tree().current_scene
	if sc == null or not sc.has_method("spawn_ready") or not bool(sc.call("spawn_ready")):
		return
	_slice_active = sc.has_method("slice_active") and bool(sc.call("slice_active"))
	_slice_id = ""
	_slice_def = {}
	if _slice_active and sc.has_method("slice_id"):
		_slice_id = String(sc.call("slice_id"))
		_slice_def = SLICE_BY_BIOME.get(_slice_id, {})
	_steps.clear()
	for s in BASE_STEPS:
		_steps.append(s)
		if _slice_active and String(s["id"]) == "t6":
			var rows: Array = _slice_def.get("steps", [])
			for q in rows:
				_steps.append(q)
	_steps_ready = true
	if not _pending_load.is_empty():
		var d := _pending_load
		_pending_load = {}
		_apply_load(d)
	_apply_slice_done_if_needed()
	_last_text = UNSET
	_flush_objective()

## 读档/完成态回写：只要 world_state 里记过该群落的 done_key，
## 就把地标的 done 打开（survival 靠它发奖励）。
func _apply_slice_done_if_needed() -> void:
	if not _slice_active or _slice_done_applied:
		return
	if _slice_def.is_empty():
		return
	# 只认 world_state 的计数：旧存档（没有这个 key）不会被白送奖励。
	var ws := get_tree().get_first_node_in_group(&"world_state")
	if ws == null or not ws.has_method("count"):
		return
	var key := String(_slice_def.get("done_key", ""))
	if key == "" or int(ws.call("count", key)) <= 0:
		return
	_slice_done_applied = true
	var sc := get_tree().current_scene
	if sc != null and sc.has_method("set_slice_done"):
		sc.call("set_slice_done")

func _mark_slice_done() -> void:
	if _slice_def.is_empty():
		return
	var ws := get_tree().get_first_node_in_group(&"world_state")
	if ws != null and ws.has_method("bump"):
		ws.call("bump", String(_slice_def.get("done_key", "slice_done")), 1)
	var sc := get_tree().current_scene
	if sc != null and sc.has_method("set_slice_done"):
		sc.call("set_slice_done")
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
	if kind == "wood":
		notify("wood_got", {"amount": n})
	# 群落切片的准备步：只认「在本地标 12 m 内」采到的指定食物/材料。
	if not _slice_active or current_id() != "t6a":
		return
	var prep: Dictionary = _slice_def.get("prep", {})
	if prep.is_empty() or String(prep.get("kind", "")) != kind:
		return
	var rp := _ring_pos()
	if rp.x > 1e19:
		return
	var pp := _player_node()
	if pp == null:
		return
	if Vector2(pp.global_position.x - rp.x,
			pp.global_position.z - rp.z).length() > RING_STAY_R:
		return
	notify("slice_prep", {"amount": n})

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
		# 地标的火单独判：它可能早于 t6a 就点着（提前踩点），所以不能只靠
		# 「第一次看到这堆火」的 _lit_seen；按当前步 t6a + 位置来报一次。
		if _slice_active and not _ring_lit_reported and current_id() == "t6a":
			if _campfire_near_ring(c):
				_ring_lit_reported = true
				notify("slice_fire_lit", {})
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

## 地标位置只在第一次需要时向 world_gen 要；world_gen 没这个方法
## （别的群落 / 旧世界）就返回哨兵，所有切片判定自然跳过。
func _ring_pos() -> Vector3:
	if _ring_site.x > 1e19:
		var sc := get_tree().current_scene
		if sc != null and sc.has_method("slice_site"):
			_ring_site = sc.call("slice_site")
		elif sc != null and sc.has_method("plains_slice_site"):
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
	# 雪线专属：天亮时核心体温必须还在阈值以上，否则不算熬过雪夜。
	var need_warmth := float(_slice_def.get("dawn_warmth", -999.0))
	if need_warmth > -900.0:
		if _sv == null or not _sv.has_method("is_dead"):
			return
		if float(_sv.get("warmth")) < need_warmth:
			_ring_night_seen = false
			_notice("天亮了，但你冻得发抖：火边再缓一缓，明晚再来。")
			return
	_ring_night_seen = false
	notify("slice_kept", {})

## 首次靠近地标的中文引导。只弹一次；之后靠任务提示和兽径。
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
		var txt := String(_slice_def.get("near_notice", ""))
		if txt != "":
			_notice(txt)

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
