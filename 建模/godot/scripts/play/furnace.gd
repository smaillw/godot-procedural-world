# -*- coding: utf-8 -*-
## 石炉 —— 铁矿石 + 煤块 → 铁锭 的最小冶炼闭环。
##
## 为什么炉子本身是「可交互建筑」而不是一个独立玩法节点：
##   建造系统已经在 spawn_structure() 里统一挂玩法脚本（campfire 就是这么接的），
##   炉子沿用同一条路：几何由 building.gd 搭，规则留在这里玩。
##
## 为什么一次只烧一块，且要先投入材料：
##   矿区的铁矿/煤块各是一次采集 1 个、10 分钟重生。若炉子能塞无限材料，
##   玩家在矿区蹲一轮就能绕开「跑矿区—回家烧—再跑矿区」的往返节奏；
##   2 铁 + 1 煤 的配方把一次冶炼控制在「挖两簇铁 + 一簇煤」。
##
## 为什么铁锭先挂在炉口、要玩家再按一下 E：
##   直接进背包的话，冶炼完成的瞬间没有任何可见反馈；挂在炉口既有产物展示，
##   也保留「背包满时不会把刚烧出来的铁锭吞掉」的兜底。

extends "res://scripts/interaction/interactable.gd"

## 配方：2 铁矿石 + 1 煤块 → 1 铁锭
const ORE_COST := 2
const COAL_COST := 1
const OUTPUT_KIND := "iron_ingot"
const OUTPUT_COUNT := 1
## 冶炼时长（秒）。8 秒是「够短，不至于站在炉边发呆；够长，能去旁边砍一根树」
const SMELT_TIME := 8.0
## 炉口火光颜色
const FIRE_COLOR := Color(1.0, 0.42, 0.14)

## 当前是否在烧
var _burning := false
## 剩余秒数
var _burn_left := 0.0
## 炉口待取铁锭数量（0 或 1）
var _pending := 0
var _flicker := 0.0

var _glow: MeshInstance3D = null
var _light: OmniLight3D = null
var _ingot: MeshInstance3D = null

func _ready() -> void:
	add_to_group(&"furnace")
	# 交互提示与距离：站在炉口一侧按 E / R 都能用；3.4 m 比工作台略近，
	# 因为炉子体积大、碰撞体宽，再远就会「看着点到了却够不着」
	max_distance = 3.4
	_glow = get_node_or_null(^"MouthGlow") as MeshInstance3D
	_light = get_node_or_null(^"FireLight") as OmniLight3D
	_ingot = get_node_or_null(^"Ingot") as MeshInstance3D
	set_process(_burning)
	_set_visuals()

func _process(delta: float) -> void:
	if not _burning:
		return
	_burn_left = maxf(0.0, _burn_left - delta)
	# 火光轻微跳动，避免炉口像一块恒亮的橙色贴片
	_flicker += delta
	if _light != null and is_instance_valid(_light):
		_light.light_energy = 0.76 + 0.10 * sin(_flicker * 8.7) + 0.04 * sin(_flicker * 19.3)
	if _burn_left <= 0.0:
		_burning = false
		_burn_left = 0.0
		_pending = OUTPUT_COUNT
		set_process(false)
		_set_visuals()

# ---------------------------------------------------------------- 交互
func get_prompt(_actor: Node3D) -> String:
	if _pending > 0:
		return "取出铁锭  [E]"
	if _burning:
		# 进度按百分比显示：HUD 的提示行每帧刷新，写秒数会跳得让人分心
		return "冶炼中 %d%%  [E]" % int(round((1.0 - _burn_left / SMELT_TIME) * 100.0))
	var inv := _inventory()
	if inv == null or not inv.has_method("count_of"):
		return "石炉：需要背包"
	var ore := int(inv.call("count_of", "iron_ore"))
	var coal := int(inv.call("count_of", "coal"))
	if ore >= ORE_COST and coal >= COAL_COST:
		return "投入 %d 铁矿石 + %d 煤块  [E]" % [ORE_COST, COAL_COST]
	# 缺料时把差额直接摆出来，玩家不用回家打开背包数
	return "石炉：铁矿石 %d/%d  煤块 %d/%d" % [ore, ORE_COST, coal, COAL_COST]

func _on_interact(_actor: Node3D) -> void:
	if _pending > 0:
		_take_out()
		return
	if _burning:
		return
	_try_smelt()

## 投料并点火。材料的扣除是「先全查、再全扣」；中途扣失败就把已扣的退回去，
## 否则一次坏交互会让玩家凭空损失 2 铁矿石（矿区来回一趟很贵）。
func _try_smelt() -> void:
	var inv := _inventory()
	if inv == null or not inv.has_method("count_of") or not inv.has_method("take"):
		return
	var ore := int(inv.call("count_of", "iron_ore"))
	var coal := int(inv.call("count_of", "coal"))
	if ore < ORE_COST or coal < COAL_COST:
		return
	var got_ore := int(inv.call("take", "iron_ore", ORE_COST))
	var got_coal := int(inv.call("take", "coal", COAL_COST))
	if got_ore < ORE_COST or got_coal < COAL_COST:
		_refund(got_ore, got_coal)
		return
	_burning = true
	_burn_left = SMELT_TIME
	_pending = 0
	_flicker = 0.0
	set_process(true)
	_set_visuals()
	_play("craft")

## 取铁锭。背包满时保留在炉口，不销毁——这是「材料已经花掉」之后唯一不能丢的东西。
func _take_out() -> void:
	var inv := _inventory()
	if inv == null or not inv.has_method("add"):
		return
	var got := int(inv.call("add", OUTPUT_KIND, OUTPUT_COUNT))
	if got <= 0:
		return
	_pending = maxi(0, _pending - got)
	_set_visuals()
	_play("craft")
	_quest_notify("iron_ingot_got", {"amount": got})

func _refund(ore: int, coal: int) -> void:
	var inv := _inventory()
	if inv == null or not inv.has_method("add"):
		return
	if ore > 0:
		inv.call("add", "iron_ore", ore)
	if coal > 0:
		inv.call("add", "coal", coal)

# ---------------------------------------------------------------- 表现
func _set_visuals() -> void:
	if _glow != null and is_instance_valid(_glow):
		_glow.visible = _burning
	if _light != null and is_instance_valid(_light):
		_light.visible = _burning
		if _burning:
			_light.light_energy = 0.76
	if _ingot != null and is_instance_valid(_ingot):
		_ingot.visible = _pending > 0

# ---------------------------------------------------------------- 存档
func save_state() -> Dictionary:
	return {
		"burning": _burning,
		"left": _burn_left,
		"pending": _pending,
	}

func load_state(d: Dictionary) -> void:
	_burning = bool(d.get("burning", false))
	_burn_left = clampf(float(d.get("left", 0.0)), 0.0, SMELT_TIME)
	_pending = clampi(int(d.get("pending", 0)), 0, 1)
	# 存档时已烧完但进度还没被 _process 收尾：读回来必须直接落在「待取」状态
	# 否则炉子会永远停在一个 0% 的燃烧态，既不亮也不能取
	if _burning and _burn_left <= 0.0:
		_burning = false
		_pending = OUTPUT_COUNT
	set_process(_burning)
	_set_visuals()

# ---------------------------------------------------------------- 外部服务
func _inventory() -> Node:
	if not is_inside_tree():
		return null
	return get_tree().get_first_node_in_group(&"inventory")

func _quest_notify(event: String, data: Dictionary = {}) -> void:
	if not is_inside_tree():
		return
	var q := get_tree().get_first_node_in_group(&"quest")
	if q != null and q.has_method("notify"):
		q.call("notify", event, data)

func _play(id: String) -> void:
	if not is_inside_tree():
		return
	var a := get_tree().get_first_node_in_group(&"audio")
	if a != null and a.has_method("play"):
		a.call("play", id, global_position)
