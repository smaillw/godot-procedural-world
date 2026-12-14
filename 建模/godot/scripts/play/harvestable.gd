# -*- coding: utf-8 -*-
## 采集物 —— F1 采集闭环的唯一玩法实现。
##
## 挂在 world_gen 摆好的 harvest/* 实例**下面**（子节点），
## 所以视觉是父节点的 GLB，状态（满/空）由自己负责：
##   · 满：正常大小，可交互，提示「采集」
##   · 按住交互键 0.8 s → 进背包；视觉换成采空件（没有专用件时缩到 45% 兜底），
##     提示「（已采空）」
##   · 30 s 后自己长回去（F1 只验「会不会主动走向下一个采集点」，
##     不需要真做资源枯竭，回填时长先给一个能过一遍地图的值）
##
## 刻意不做的事：不碰生成器、不改父节点的 transform、不自己找玩家。

# 用路径 extends 而不是 `extends Interactable`：全局类名依赖 .godot 里的
# global_script_class_cache，命令行 --check-only 与首次冷启动时它可能还没生成；
# 路径引用永远能解析（interactor.gd 也出于同样理由不静态引用该类型）。
extends "res://scripts/interaction/interactable.gd"

## 读条时长（秒）。低到「点一下就等」和高到「烦」之间的折中
const HOLD_TIME := 0.8
## 采空后回填（秒）
const RESPAWN_TIME := 30.0
## 采空后的**兜底**缩放（相对原始）。只在两态共用同一件（没有专用采空件）时用；
## 有专用件时 _apply_state() 直接换 mesh，不缩放——等比 0.45 会把顶部剪影
## 差异一起压掉，与决策文档 §2.3/§2.8 冲突。
const DEPLETED_SCALE := 0.45

## 背包键 → 中文。原来 display_name() 写的是 match 分支，
## 新增一种产物就得改两处（推导一处、显示一处），漏了就在提示里显示英文键。
const ZH := {
	"berries": "浆果", "mushrooms": "蘑菇", "wood": "木头",
	"flint": "燧石", "fiber": "植纤维", "clay": "黏土",
	# 割草的稀少掉落（2026-12-04）：鸡肋道具，用途待定
	"grass_seed": "草籽",
	# 残雪（rocks/snow_patch）挖出来的雪块：雪线的本地水解原料（BIOME_DESIGN_V2 §11.2）
	"snow": "雪块",
	# 2026-11-21 石族 v2：矿石产物。键是存档用的英文，显示走这里。
	"iron_ore": "铁矿石", "coal": "煤块",
	# 冷地切片：霜脂是热石的唯一原料。
	"frost_resin": "霜脂",
	# 玻璃原：盆缘黑曜石露头，采出来是 2 块黑玻璃质石料。
	"obsidian": "黑曜石",
}

## 采到了（kind = 背包里的种类名，got = 实际进包数量，0 表示背包满）
signal harvested(kind: String, got: int)

## 背包种类名：默认按资源名推，meta 里给 "yield" 可覆盖
var yield_kind: String = "berries"
var yield_amount: int = 1

var _res: String = ""
var _full: bool = true
var _hold: float = 0.0
var _hold_src: Node3D = null
## 快捷键采集（R）：不需要一直按住键，读条自己走完
var _hold_auto: bool = false
var _respawn: float = 0.0
## 单实例复活时长（秒）。默认沿用 RESPAWN_TIME；草原高草要长得比浆果快，
## 由 world_gen 通过 meta["respawn_time"] 覆写（BIOME_VEG §3.2）。
var respawn_time: float = RESPAWN_TIME
## 单实例读条时长（秒）。浆果/草默认 0.8；矿石由 meta["hold_time"] 覆写到 2.2，
## 让“敲矿”比“摘浆果”明显更重。最终读条还要除以 tools.mine_multiplier()：
## 石镐 1.0×、铁镐 1.5×，所以铁镐不是换皮，是实打实更快。
var hold_time: float = HOLD_TIME
## 工具门槛：空数组 = 徒手可采；矿石由 world_gen 写 ["stone_pickaxe","iron_pickaxe"]。
## 用数组而不是单 id，是为了让石镐和铁镐都能开同一种矿，避免
## 「铁镐要铁锭 → 铁锭要铁矿 → 铁矿要铁镐」的循环死锁。
var tool_gate: Array = []
## 交互提示的动词：默认“采集”，矿石写“开采”。
var verb: String = "采集"
## 两态 mesh 由 world_gen 在 setup 时解析好后传进来（本脚本不认识生成器，
## 只认 mesh）。两者不同 → 换件；相同或缺失 → 退回等比缩放。
var _full_mesh: Mesh = null
var _depleted_mesh: Mesh = null
## [{ node: MeshInstance3D, scale: Vector3 }]，用于还原原始缩放
var _meshes: Array = []
var _area: Area3D = null

# ---------------------------------------------------------------- 生成期注入
## 由 world_gen 在 add_child **之前**调用。meta / res 就是生成时那一份，
## s 是实例的等比缩放（判定命中半径时按它放过一次）。
## full_mesh / depleted_mesh 是可选的：不给就纯靠 DEPLETED_SCALE 兜底。
func setup(meta: Dictionary, res: String, s: float,
		full_mesh: Mesh = null, depleted_mesh: Mesh = null) -> void:
	_res = res
	_full_mesh = full_mesh
	_depleted_mesh = depleted_mesh
	var key := String(meta.get("res", res))
	_full = not key.ends_with("_depleted")
	if meta.has("yield"):
		yield_kind = String(meta["yield"])
	elif key.find("shroom") >= 0:
		yield_kind = "mushrooms"
	elif key.find("berry") >= 0:
		yield_kind = "berries"
	else:
		yield_kind = key.split("/")[-1]
	yield_amount = int(meta.get("yield_amount", 1))
	if meta.has("respawn_time"):
		respawn_time = maxf(1.0, float(meta["respawn_time"]))
	if meta.has("hold_time"):
		hold_time = maxf(0.2, float(meta["hold_time"]))
	if meta.has("verb"):
		verb = String(meta["verb"])
	# 工具门槛：meta 允许 String 或 Array；统一存成 Array[String]，
	# 空/缺失都表示徒手可采（浆果、草、雪等普通采集物保持原口径）。
	tool_gate.clear()
	var gate = meta.get("tool_gate", [])
	if gate is String:
		if not String(gate).is_empty():
			tool_gate.append(String(gate))
	elif gate is Array:
		for g in gate:
			var gid := String(g)
			if not gid.is_empty():
				tool_gate.append(gid)
	interaction_id = StringName(key)
	max_distance = 3.0 + 0.4 * maxf(0.0, s - 1.0)
	prompt = "%s %s" % [verb, display_name()]

## 显示名（HUD 用中文，背包键仍用英文 kind——键是给代码和存档用的，别混）
func display_name() -> String:
	return String(ZH.get(yield_kind, yield_kind))

func _ready() -> void:
	add_to_group(&"interactable")
	_build_hit_area()
	_collect_meshes()
	_apply_state()

# ---------------------------------------------------------------- 命中与表现
## 光靠 GLB 的 MeshInstance3D 不行：网格没有碰撞体，屏幕射线打不到。
## Area3D 只做「被射线打到」，不做自己检测（monitoring=false），
## 这样既不进地形碰撞预算，也不会把玩家挡在灌木外面。
func _build_hit_area() -> void:
	_area = Area3D.new()
	_area.name = "HitArea"
	_area.collision_layer = 1
	_area.collision_mask = 0
	_area.monitoring = false
	_area.monitorable = true
	var cs := CollisionShape3D.new()
	var sph := SphereShape3D.new()
	sph.radius = 0.55
	cs.shape = sph
	cs.position.y = 0.35
	_area.add_child(cs)
	add_child(_area)

## 父节点就是 GLB 实例；把它的网格子节点记下来，采空时换件（或缩小）、回填时还原
func _collect_meshes() -> void:
	_meshes.clear()
	var host := get_parent()
	if host == null:
		return
	for c in host.get_children():
		if c is MeshInstance3D:
			_meshes.append({"node": c, "scale": (c as Node3D).scale})

## 换件优先：两态 mesh 不同就直接把 MeshInstance3D 的 mesh 换掉。
## 两态共用同一件（fiber/clay 借件、或步骤 5 的专用件还没做）时 mesh 相同，
## 退回等比缩放兜底——这条兜底路径不能删，否则那两类采集点采空后毫无变化。
func _apply_state() -> void:
	var swap := _full_mesh != null and _depleted_mesh != null \
			and _full_mesh != _depleted_mesh
	var target: Mesh = _full_mesh if _full else _depleted_mesh
	var k := 1.0 if _full else DEPLETED_SCALE
	for m in _meshes:
		var n = m["node"]
		if not is_instance_valid(n):
			continue
		var mi := n as MeshInstance3D
		if swap and target != null:
			mi.mesh = target
			mi.scale = m["scale"] as Vector3
		else:
			mi.scale = (m["scale"] as Vector3) * k

# ---------------------------------------------------------------- 工具门槛
## 当前手持工具是否满足本节点的门槛。空门槛永远为真；
## 有门槛时只认 tools 的 equipped（不改背包、不改存档）。
func gate_open(_actor: Node3D = null) -> bool:
	if tool_gate.is_empty():
		return true
	var t := get_tree().get_first_node_in_group(&"tools")
	if t == null:
		return false
	var eq := String(t.get("equipped") if t.get("equipped") != null else "")
	return tool_gate.has(eq)

## 门槛提示名：取门槛里第一件工具的中文名（矿石就是石镐）。
## 没有工具系统时退回「镐」，避免把英文 id 直接甩给玩家。
func gate_label() -> String:
	if tool_gate.is_empty():
		return ""
	var t := get_tree().get_first_node_in_group(&"tools")
	if t != null and t.has_method("tool_def"):
		var d: Dictionary = t.call("tool_def", String(tool_gate[0]))
		var nm := String(d.get("name", ""))
		if not nm.is_empty():
			return nm
	return "镐"

## 当前读条时长：有镐门槛时按 mine 倍率缩短；没有镐/普通采集物保持原值。
func effective_hold_time() -> float:
	if tool_gate.is_empty():
		return hold_time
	var t := get_tree().get_first_node_in_group(&"tools")
	if t == null or not t.has_method("mine_multiplier"):
		return hold_time
	var mine := float(t.call("mine_multiplier"))
	if mine <= 0.0:
		return hold_time
	return hold_time / mine

# ---------------------------------------------------------------- 交互
func can_interact(actor: Node3D) -> bool:
	return enabled and _full and gate_open(actor)

func get_prompt(_actor: Node3D) -> String:
	if not _full:
		return "（已采空）"
	# 门槛要先于读条/背包满：玩家没拿镐时，提示「需要石镐」比「背包已满」更准确
	if not gate_open(_actor):
		return "需要%s" % gate_label()
	if _hold > 0.0:
		var t := effective_hold_time()
		return "%s中… %d%%" % [verb, int(clampf(_hold / maxf(t, 0.001), 0.0, 1.0) * 100.0)]
	# 背包满了要当场说清楚，否则「按住半天没反应」会被当成按键坏了。
	# 范式见 item_pickup.gd 的同名分支：先查 remaining，再决定要不要显示「可采集」。
	var inv := get_tree().get_first_node_in_group(&"inventory")
	if inv != null and inv.has_method("remaining") and int(inv.call("remaining")) <= 0:
		return "背包已满"
	return prompt

func _on_interact(actor: Node3D) -> void:
	if not _full or _hold > 0.0 or not gate_open(actor):
		return
	_hold = 0.0001
	_hold_src = actor
	_hold_auto = false
	_drive_tool_hold(true)

func _process(delta: float) -> void:
	if not _full:
		_respawn += delta
		if _respawn >= respawn_time:
			_regrow()
		return
	if _hold <= 0.0:
		return
	# 读条要求「按住 + 不跑开」，松手或走远即取消：采集是动作，不是点一下
	# （R 快捷键这次读条例外：键只按一下，读条由 _hold_auto 自己走完）
	if not _hold_auto and not Input.is_action_pressed(&"interact"):
		_cancel_hold()
		return
	if _hold_src == null or not is_instance_valid(_hold_src) \
			or _hold_src.global_position.distance_to(global_position) > max_distance + 0.6:
		_cancel_hold()
		return
	# 读条中途换掉镐/放下镐：立即取消，不能靠「开始那一刻拿着」蒙混过关
	if not gate_open(_hold_src):
		_cancel_hold()
		return
	# 手上也在动：镐是抬手—砸下（0.46 s 一次），徒手采集是向前够—回拉。
	_drive_tool_hold(true)
	_hold += delta
	if _hold >= effective_hold_time():
		_finish_hold()

func _cancel_hold() -> void:
	_hold = 0.0
	_hold_src = null
	_hold_auto = false
	_drive_tool_hold(false)

## 采集读条驱动第一人称/第三人称动作；没有 tools 节点时静默跳过。
func _drive_tool_hold(active: bool) -> void:
	var t := get_tree().get_first_node_in_group(&"tools")
	if t == null or not t.has_method("set_hold_action"):
		return
	var kind := "mine" if not tool_gate.is_empty() else "gather"
	t.call("set_hold_action", active, kind)

## 快捷键采集（R）入口：交互器不做屏幕点选，直接对最近的可采集物调这个。
## 返回 false 表示当前采不了（已空/正在读条），交互器据此回退到普通 interact。
func quick_harvest(actor: Node3D) -> bool:
	if not _full or _hold > 0.0 or not gate_open(actor):
		return false
	_hold = 0.0001
	_hold_src = actor
	_hold_auto = true
	_drive_tool_hold(true)
	return true

func _finish_hold() -> void:
	# 结算前再验一次门槛：防止读条最后一帧刚切走工具仍能白拿矿石
	if not gate_open(_hold_src):
		_cancel_hold()
		return
	_cancel_hold()
	# 顺序是这条的关键：**先入包、拿到实际接收量，再决定要不要置空**。
	# 旧写法先 _full=false + _apply_state() + _respawn=0 再 add，背包满时 add 返 0，
	# 结果灌木已经变矮、回填计时也归零，玩家等 30 s 也长不回来 —— 整次采集白丢。
	# 现在满包直接 return，保持满态，玩家腾出空间后回来还能采（同 item_pickup.gd 口径）。
	var inv := get_tree().get_first_node_in_group(&"inventory")
	var got := 0
	if inv != null and inv.has_method("add"):
		got = int(inv.call("add", yield_kind, yield_amount))
	if got <= 0:
		return
	_full = false
	_respawn = 0.0
	_apply_state()
	harvested.emit(yield_kind, got)

func _regrow() -> void:
	_full = true
	_respawn = 0.0
	_apply_state()
