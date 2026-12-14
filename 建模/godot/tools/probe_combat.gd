# -*- coding: utf-8 -*-
## P0 战斗闭环冒烟：武器伤害表 / 受击无敌帧 / 击退 / 死亡遮罩 / 重生。
## 用完即删，不留在工程里。
extends SceneTree

var _w: Node = null
var _ready := false
var _frames := 0
var _step := 0
var _t := 0.0
var _fails := 0

func _initialize() -> void:
	var packed: PackedScene = load("res://scenes/world.tscn")
	_w = packed.instantiate()
	get_root().add_child(_w)
	_w.connect(&"world_ready", func(_c): _ready = true)
	print("[combat] world 已实例化")

func _check(ok: bool, msg: String) -> void:
	print("[combat] %s %s" % ["PASS" if ok else "FAIL", msg])
	if not ok:
		_fails += 1

func _process(delta: float) -> bool:
	_frames += 1
	if not _ready:
		if _frames > 6000:
			print("[combat] FAIL 没等到 world_ready")
			return true
		return false
	if _step == 0:
		_report_tools()
		_report_creature()
		_report_survival()
		_step = 1
		_t = 0.0
	elif _step == 1:
		_t += delta
		if _t > 0.7:
			_report_iframe_expired()
			_step = 2
			_t = 0.0
	elif _step == 2:
		_t += delta
		if _t > 0.7:
			_report_damage_after_knock()
			_step = 3
			_t = 0.0
	elif _step == 3:
		_t += delta
		if _t > 0.7:
			_report_death_and_revive()
			print("[combat] DONE fails=%d" % _fails)
			return true
	return false

func _report_tools() -> void:
	var tools := get_first_node_in_group(&"tools")
	if tools == null:
		_check(false, "tools 组缺失")
		return
	_check(is_equal_approx(float(tools.call("attack_damage")), 1.0), "空手伤害 = 1")
	tools.call("add_tool", "stone_axe")
	tools.call("equip", "stone_axe")
	_check(is_equal_approx(float(tools.call("attack_damage")), 3.0), "石斧伤害 = 3")
	tools.call("add_tool", "spear")
	tools.call("equip", "spear")
	_check(is_equal_approx(float(tools.call("attack_damage")), 5.0), "长矛伤害 = 5")

func _report_creature() -> void:
	var beasts := get_nodes_in_group(&"creature")
	if beasts.is_empty():
		_check(false, "没有生物可测 hurt")
		return
	var b := beasts[0] as Node3D
	if b == null:
		_check(false, "生物不是 Node3D")
		return
	var hp0 := float(b.get("_hp"))
	b.call("hurt", 3.0, b.global_position + Vector3(1, 0, 0))
	_check(float(b.get("_hp")) < hp0, "creature.hurt 扣血 (%.0f -> %.0f)" % [hp0, float(b.get("_hp"))])

func _report_survival() -> void:
	var sv := get_first_node_in_group(&"survival")
	var p := get_first_node_in_group(&"player") as Node3D
	if sv == null or p == null:
		_check(false, "survival/player 缺失")
		return
	var hp0: float = sv.hp
	sv.damage(10.0, "test")
	var hp1: float = sv.hp
	sv.damage(10.0, "test")
	var hp2: float = sv.hp
	_check(hp1 < hp0, "普通伤害生效 (%.0f -> %.0f)" % [hp0, hp1])
	_check(hp2 == hp1, "无敌帧挡掉第二下 (%.0f)" % hp2)

func _report_iframe_expired() -> void:
	# 此时无敌帧已过期：测击退
	var p := get_first_node_in_group(&"player") as Node3D
	if p != null:
		p.call("apply_hit", 5.0, p.global_position + Vector3(1, 0, 0))
		_check(float(p.get("_knock_t")) > 0.0, "apply_hit 触发击退")
		var kv: Vector3 = p.get("_knock_v")
		_check(kv.length() > 0.1, "击退速度非零")

func _report_damage_after_knock() -> void:
	var sv := get_first_node_in_group(&"survival")
	var hp0: float = sv.hp
	sv.damage(10.0, "test")
	_check(sv.hp < hp0, "无敌帧到期后伤害恢复 (%.0f -> %.0f)" % [hp0, sv.hp])

func _report_death_and_revive() -> void:
	var sv := get_first_node_in_group(&"survival")
	var hud := _w.get_node_or_null("HUD")
	if sv == null or hud == null:
		_check(false, "survival/HUD 缺失")
		return
	sv.damage(999.0, "test")
	_check(bool(sv.call("is_dead")), "死亡状态成立")
	var overlay := _w.find_child("DeathOverlay", true, false)
	_check(overlay != null and overlay.visible, "死亡遮罩显示")
	hud.call("_respawn")
	_check(not bool(sv.call("is_dead")), "重生后存活")
	_check(overlay != null and not overlay.visible, "死亡遮罩隐藏")
	var p := get_first_node_in_group(&"player") as Node3D
	_check(p != null and p.global_position.distance_to(Vector3(0, p.global_position.y, 3)) < 2.0, "重生回到出生点")
