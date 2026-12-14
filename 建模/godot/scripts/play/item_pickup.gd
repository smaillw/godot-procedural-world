# -*- coding: utf-8 -*-
## 地面物资堆 —— 让 `items/*` 从纯装饰变成「能捡起来」。
##
## 为什么必须要它：F2 的篝火要消耗 1 木头，而开局背包是空的；
## 世界里 92 个采集点只产浆果/蘑菇，**木头没有任何产出途径**。
## 也就是说在补上这个脚本之前，「天黑点篝火」这条线是走不通的——
## 玩家能看懂提示、能找到篝火、但永远差一块木头。
##
## 与 harvestable.gd 的差别（不是复制粘贴的偷懒，是设计不同）：
##   · 采集要按住读条 0.8s（因为那是「持续动作」，怕误触）；
##     捡东西是**瞬时**的——地上一个木块，点一下就没了，符合直觉。
##   · 捡完**销毁自己**，不像采集物 30s 后长回来：地面物资是一次性引导，
##     反复刷会让「出门找木头」失去意义。
##   · 只做「加进背包」+ 视觉消失，不做掉落/物理弹跳（低多边形风格里
##     弹跳的方块反而廉价）。
##
## 刻意不做的事：不碰生成器、不改父节点 transform、不自己找玩家。
extends "res://scripts/interaction/interactable.gd"

## 捡起后的反馈延迟（秒）：先缩小消失再 free，否则「点了立刻没」读不出因果
const POP_TIME := 0.12

## 背包键（英文，给代码和存档用）
var yield_kind: String = "wood"
var yield_amount: int = 1

## 回填时长（秒）。0 = 一次性物资，捡完销毁（出生点那几件引导物就是这种）。
## >0 = 可再生资源（地上的树枝堆、碎石）：捡完隐藏，到点自己长回来。
## 为什么必须可再生：全图只有几百个树枝/碎石，一次性的话玩到第 20 分钟
## 新玩家会面对一个「木头和燧石被自己捡光了、又砍不动树」的死世界。
var respawn_time: float = 0.0

var _taken := false
var _pop := 0.0
var _respawn := 0.0
var _mesh_scale := Vector3.ONE
var _mesh: Node3D = null
var _area: Area3D = null

## 背包键 → 中文显示名。键与显示名刻意分开：改中文不该动存档。
const ZH := {
	"wood": "木头", "flint": "燧石", "torch": "火把", "rope": "绳子",
	"berries": "浆果", "mushrooms": "蘑菇", "mushroom": "蘑菇",
	"pumpkin": "南瓜", "carrot": "胡萝卜", "bread": "面包", "meat": "肉",
	"fiber": "植纤维", "clay": "黏土",
	# 割草的稀少掉落（2026-12-04）：鸡肋道具，用途待定
	"grass_seed": "草籽",
}

# ---------------------------------------------------------------- 生成期注入
## 由 world_gen 在 _spawn_model 之后调用；res 形如 "items/wood"
func setup(res: String, meta: Dictionary, s: float) -> void:
	var key := res.split("/")[-1]
	yield_kind = String(meta.get("yield", key))
	# 蘑菇在背包里是复数键（与 harvestable 一致），地面堆是单数
	if yield_kind == "mushroom":
		yield_kind = "mushrooms"
	yield_amount = int(meta.get("yield_amount", 1))
	respawn_time = float(meta.get("respawn", 0.0))
	interaction_id = StringName(res)
	max_distance = 2.6 + 0.3 * maxf(0.0, s - 1.0)
	prompt = "拾取 %s" % display_name()

func display_name() -> String:
	return String(ZH.get(yield_kind, yield_kind))

func _ready() -> void:
	add_to_group(&"interactable")
	add_to_group(&"item_pickup")
	_build_hit_area()
	_collect_visual()

## 地面堆很小，射线得打得中：给一个略大于模型的球。
## monitoring=false 与 harvestable 同理——只做「被打到」，不做主动检测。
func _build_hit_area() -> void:
	_area = Area3D.new()
	_area.name = "PickArea"
	_area.collision_layer = 1
	_area.collision_mask = 0
	_area.monitoring = false
	_area.monitorable = true
	var cs := CollisionShape3D.new()
	var sph := SphereShape3D.new()
	sph.radius = 0.5
	cs.shape = sph
	cs.position.y = 0.22
	_area.add_child(cs)
	add_child(_area)

func _collect_visual() -> void:
	var host := get_parent()
	if host == null:
		return
	for c in host.get_children():
		if c is MeshInstance3D:
			_mesh = c as Node3D
			_mesh_scale = _mesh.scale
			break

# ---------------------------------------------------------------- 交互
func can_interact(_actor: Node3D) -> bool:
	return enabled and not _taken

func get_prompt(_actor: Node3D) -> String:
	if _taken:
		return ""
	# 背包满了要说清楚，否则「点不动」会被当成 bug
	var inv := get_tree().get_first_node_in_group(&"inventory")
	if inv != null and int(inv.call("remaining")) <= 0:
		return "背包已满"
	return prompt

func _on_interact(_actor: Node3D) -> void:
	if _taken:
		return
	var inv := get_tree().get_first_node_in_group(&"inventory")
	if inv == null or not inv.has_method("add"):
		return
	var got := int(inv.call("add", yield_kind, yield_amount))
	if got <= 0:
		# 背包满：不消耗、不消失。玩家腾出空间后回来还能捡
		return
	_taken = true
	_pop = POP_TIME
	_sfx("pickup")
	# 拾取提示：没有音效系统时靠 HUD 的数字跳一下；这里把命中体立刻关掉，
	# 免得消失动画那 0.12s 里还能再点一次
	if _area != null:
		_area.set_deferred("monitorable", false)
	if respawn_time > 0.0:
		_respawn = respawn_time

func _process(delta: float) -> void:
	if not _taken:
		return
	if _respawn > 0.0:
		# 可再生资源：缩一下消失，但不销毁，到点长回来（父节点也留着，
		# 否则长回来的只是一团没有模型的空气）。
		_respawn -= delta
		if _respawn > respawn_time - POP_TIME:
			var kk := clampf((respawn_time - _respawn) / POP_TIME, 0.0, 1.0)
			if _mesh != null and is_instance_valid(_mesh):
				_mesh.scale = _mesh_scale * (1.0 - kk)
		else:
			var host := get_parent()
			if host != null and host.visible:
				host.visible = false
		if _respawn <= 0.0:
			_regrow()
		return
	_pop -= delta
	var k := clampf(_pop / POP_TIME, 0.0, 1.0)
	if _mesh != null and is_instance_valid(_mesh):
		_mesh.scale = _mesh_scale * lerpf(0.0, 1.0, k)
	if _pop <= 0.0:
		# 连同父节点（GLB 实例）一起销毁：只 free 自己会留一个没有玩法的空模型
		var host := get_parent()
		if host != null:
			host.queue_free()
		else:
			queue_free()

## 长回来：恢复可见、恢复缩放、重置状态，重新可被射线打到
func _regrow() -> void:
	_taken = false
	_respawn = 0.0
	var host := get_parent()
	if host != null:
		host.visible = true
	if _mesh != null and is_instance_valid(_mesh):
		_mesh.visible = true
		_mesh.scale = _mesh_scale
	if _area != null and is_instance_valid(_area):
		_area.monitorable = true

## 音效走组发现，没有 audio 系统时静默 —— 拾取的正确性不依赖音效。
func _sfx(id: String) -> void:
	var a := get_tree().get_first_node_in_group(&"audio")
	if a != null and a.has_method("play"):
		a.play(id)
