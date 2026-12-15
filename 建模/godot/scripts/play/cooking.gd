# -*- coding: utf-8 -*-
## 烹饪 —— 把生食架在火边烤熟，是「火」在数值上真正有用的第二处（第一处是 survival 的体温）。
##
## 为什么原料在「开始」就扣掉，而不是烤完再扣：如果改成烤完才扣（或中途退料），
## 玩家可以在最后一帧反复 start/cancel 零成本试探，而退料逻辑还会和「断火」「存档」
## 互相踩。半熟即废是刻意的取舍 —— 它让「守着火把肉烤完」这件事有代价，
## 也让夜里那堆火从「取暖道具」变成需要经营的据点。
##
## 为什么不用 Timer 节点：烹饪是一段随时会被打断的倒计时，浮点累加比 Timer
## 好暂停、好测（无头环境直接喂 delta 就能跑完整条时间线），也省掉一个节点的生命周期。
##
## 刻意不做的事：
##   · 不画进度条 / 不显示「还剩几秒」（HUD 归 hud.gd，它订阅 cooked/cook_started 即可）；
##   · 不定义全局事件总线：成品直接进 inventory，其余信息走本地信号；
##   · 不每次 start 都重新挑火：开锅时锁定具体那一堆火，之后只认它 ——
##     否则玩家在两堆火中间来回走时，进度会诡异地「跳槽」到另一堆火上继续。

extends Node

signal cooked(output: String, n: int)
signal cook_started(recipe: String)
signal cook_cancelled()

# ---------------------------------------------------------------- 配方与距离
## 配方表。键是配方 id，也是 start_cook() 的入参。
## inputs 给了别名：世界里的掉落/采集用的是 raw_meat、mushrooms（复数，见 harvestable.gd），
## 而早期配表写的是 meat、mushroom。两种都收，免得「材料明明在包里却做不了」这种玄学 bug。
const RECIPES := {
	"meat": {
		"output": "cooked_meat", "out": 1, "time": 8.0, "need": 1,
		"inputs": ["raw_meat", "meat"],
	},
	"mushrooms": {
		# 2026-12-15：out 1 → 2。原来的 need 2 / out 1 让「2 份生蘑菇（16 饱食、10 渴）
		# 换 1 份烤蘑菇（14 饱食、1.5 渴）」变成净亏 2 点饱食 + 8.5 点口渴，
		# 玩家只要算一次就不会再开锅，而 survival 的食物表却按「每份 8→14」写注释。
		# 改成 2→2（1:1）后每份真的是 8→14（+75%），代价只剩 6 s + 火。
		"output": "cooked_mushroom", "out": 2, "time": 6.0, "need": 2,
		"inputs": ["mushrooms", "mushroom"],
	},
}

## 开锅半径（米）。比 survival 的烤火半径 6 小：取暖只要「在旁边」，
## 烹饪必须「蹲到火边」，否则玩家隔着半个营地就能开锅，篝火就失去必要性。
const COOK_RADIUS := 3.5
## 中途走远自动取消的距离。比 COOK_RADIUS 有意放宽一截，是给「转身去拿根木头」留的缓冲，
## 否则玩家手一抖跨出 3.6 m 就被判定走开，白瞎一份肉。
const WALK_AWAY := 5.0

# ---------------------------------------------------------------- 状态
var _cooking := false
var _recipe := ""
## 已烤的秒数（浮点累加，见文件头「为什么不用 Timer」）
var _t := 0.0
## 开锅时锁定的那堆火。只认它，不认「附近任意一堆」
var _fire: Node3D = null
## 玩家缓存 + 低频重扫（场景是异步搭起来的，不能只找一次）
var _player: Node3D = null
var _player_scan_t := 0.0

func _ready() -> void:
	add_to_group(&"cooking")
	set_process(true)

# ---------------------------------------------------------------- 对外 API
## 现在能不能开锅（任一配方）。给输入层和 HUD 做提示用。
func can_cook() -> bool:
	return _first_cookable() != ""

func is_cooking() -> bool:
	return _cooking

## 合成清单用：整张烹饪表的副本，UI 只读。
func all_recipes() -> Dictionary:
	return RECIPES.duplicate(true)

## 0..1。没在烹饪时返回 0，便于 HUD 直接当填充比例用
func progress() -> float:
	if not _cooking or not RECIPES.has(_recipe):
		return 0.0
	return clampf(_t / maxf(0.001, float(RECIPES[_recipe]["time"])), 0.0, 1.0)

func current_recipe() -> String:
	return _recipe

## 开锅。任何一条前置条件不满足都返回 false 且**不改动背包**。
func start_cook(recipe_id: String) -> bool:
	# 一次只开一口锅：允许并发会让「一份肉烤两次」的竞态变得复杂且没有玩法收益
	if _cooking:
		return false
	if not RECIPES.has(recipe_id):
		push_warning("烹饪：未知配方 id = %s" % recipe_id)
		return false
	var r: Dictionary = RECIPES[recipe_id]
	var inv := _inventory()
	if inv == null:
		return false
	var fire := _fire_in_range(COOK_RADIUS)
	if fire == null:
		return false
	var kind := _enough_kind(inv, r)
	if kind == "":
		return false
	var need := int(r["need"])
	var took := int(inv.call("take", kind, need))
	if took < need:
		# 理论上 count_of 已经挡过一次，走到这里是背包被别的系统并发改动。
		# 把已经拿走的退回，宁可「没做成」也不要「吃了一半材料还开锅」。
		if took > 0 and inv.has_method("add"):
			inv.call("add", kind, took)
		return false
	_recipe = recipe_id
	_t = 0.0
	_fire = fire
	_cooking = true
	cook_started.emit(recipe_id)
	_sfx("craft")
	return true

## 主动取消。原料不退还（见文件头）。
func cancel() -> void:
	if not _cooking:
		return
	_reset()
	cook_cancelled.emit()

# ---------------------------------------------------------------- 主循环
func _process(delta: float) -> void:
	if not _cooking:
		return
	# 火没了 / 火节点被释放 → 锅直接端走
	if not _lit(_fire):
		cancel()
		return
	var p := _player_now()
	if p == null:
		# 玩家节点都不在了（换场景/被释放），没法继续守着火
		cancel()
		return
	if p.global_position.distance_to(_fire.global_position) > WALK_AWAY:
		cancel()
		return
	_t += delta
	if _t >= float(RECIPES[_recipe]["time"]):
		_finish()

func _finish() -> void:
	var r: Dictionary = RECIPES[_recipe]
	var out_kind := String(r["output"])
	var want := int(r["out"])
	var inv := _inventory()
	var accepted := 0
	if inv != null and inv.has_method("add"):
		accepted = int(inv.call("add", out_kind, want))
	# 背包满了不静默吞掉整份成品：至少留一条警告，否则玩家只会觉得「烤没了」
	if accepted < want:
		push_warning("烹饪：背包放不下 %d 份 %s（实际收下 %d）" % [want, out_kind, accepted])
	# 先复位再发信号：监听方在回调里查 is_cooking()/progress() 时应当已经看到「空闲」
	_reset()
	_sfx("eat")
	cooked.emit(out_kind, accepted)

func _reset() -> void:
	_cooking = false
	_recipe = ""
	_t = 0.0
	_fire = null

# ---------------------------------------------------------------- 输入
## 按 C 就近开锅：挑第一个「材料够、火够近」的配方。
## 已经在烹饪时按 C 不做事 —— 故意不给「取消」键，避免误触把一份肉烤废。
func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	# 用 physical_keycode 而不是 keycode：中文/俄文等输入法布局下 keycode 会变，
	# physical 才对应「键盘上那个位置」（契约 §11）
	if k.physical_keycode != KEY_C:
		return
	if _cooking:
		return
	var id := _first_cookable()
	if id == "":
		return
	if start_cook(id):
		get_viewport().set_input_as_handled()

# ---------------------------------------------------------------- 依赖发现
## 一律组发现 + has_method，绝不硬编码节点路径（契约 §3）
func _inventory() -> Node:
	return get_tree().get_first_node_in_group(&"inventory")

## 一堆火是否「点着了」。is_lit() 优先，回退读 _lit 字段：
## campfire.gd 的 is_lit() 是后加的，这里不依赖别人的落地顺序。
func _lit(c) -> bool:
	if c == null or not is_instance_valid(c):
		return false
	if c.has_method("is_lit"):
		return bool(c.call("is_lit"))
	var v = c.get("_lit")
	return v != null and bool(v)

## 玩家附近 radius 内第一堆点着的火；没有就 null
func _fire_in_range(radius: float) -> Node3D:
	var p := _player_now()
	if p == null:
		return null
	for c in get_tree().get_nodes_in_group(&"campfire"):
		var n3 := c as Node3D
		if n3 == null or not _lit(c):
			continue
		if p.global_position.distance_to(n3.global_position) <= radius:
			return n3
	return null

## 背包里够哪一路原料就返回哪个 kind，都不够返回 ""
func _enough_kind(inv: Node, r: Dictionary) -> String:
	if not inv.has_method("count_of"):
		return ""
	var need := int(r["need"])
	for k in r["inputs"]:
		var kind := String(k)
		if int(inv.call("count_of", kind)) >= need:
			return kind
	return ""

## 遍历配方表找第一个能开的。用常量表的声明顺序，结果稳定可预测。
func _first_cookable() -> String:
	if _cooking:
		return ""
	var inv := _inventory()
	if inv == null:
		return ""
	if _fire_in_range(COOK_RADIUS) == null:
		return ""
	for id in RECIPES:
		if _enough_kind(inv, RECIPES[id]) != "":
			return String(id)
	return ""

## 玩家发现链：组 player（工程里目前没人注册）→ current_scene/Player → 全树找。
## 1 秒节流重扫，因为 world_gen 是异步把 Player 塞进场景的。
func _player_now() -> Node3D:
	_player_scan_t -= get_process_delta_time()
	if _player != null and is_instance_valid(_player) and _player_scan_t > 0.0:
		return _player
	_player_scan_t = 1.0
	var n := get_tree().get_first_node_in_group(&"player")
	if n == null:
		var sc := get_tree().current_scene
		if sc != null:
			n = sc.get_node_or_null("Player")
	if n == null:
		var r := get_tree().root
		if r != null:
			n = r.find_child("Player", true, false)
	_player = n as Node3D
	return _player

## 音效走组发现，没有 audio 系统时静默 —— 烹饪的正确性不依赖音效
func _sfx(id: String) -> void:
	var a := get_tree().get_first_node_in_group(&"audio")
	if a != null and a.has_method("play"):
		a.call("play", id, Vector3.ZERO, 0.0)

# ---------------------------------------------------------------- 存档
## 不存「半熟的锅」：读档后火不一定还在原地，把进度带回来只会让玩家
## 读档瞬间莫名其妙地烤糊/烤好。材料已经扣了，就当作废（与断火同一条规则）。
## 因此这里返回空字典 —— 烹饪没有值得跨存档保留的东西。
func save_state() -> Dictionary:
	return {}

func load_state(d: Dictionary) -> void:
	# 读档 = 时间线被替换，在烤的那一锅不属于新世界（与断火同一条规则）。
	# 注意必须无条件 cancel：空字典只代表「烹饪没东西可存」，不代表「可能还在烤」，
	# 若把 cancel 写在 d.is_empty() 之后，save→load 一轮后锅里会凭空续上进度。
	if _cooking:
		cancel()
	if d.is_empty():
		return
