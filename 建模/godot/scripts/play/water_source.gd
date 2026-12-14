# -*- coding: utf-8 -*-
## 地形水面的交互 marker：**不建水面、不建石圈、不建水盘**。
##
## P0.5 把沙漠绿洲 / 矿区水井改成地形盆地 + 局部水面：
##   · 水面网格由 world_gen._build_spot_water 按地形生成；
##   · 这里只保留一个不可见 Area3D，让准星能提示、按 E 能调用 survival.drink()；
##   · 真正的「水边」判定由 survival._water_near() 读 world_gen.is_water_at/水位完成。
##
## 为什么还要 marker：饮水容器现在在背包里（tools.has_tool 兼容查 inventory），
## 没有 marker 时玩家只能右键盲喝，与 P0 的按 E 提示口径不一致；marker 不是水，只是交互入口。
extends "res://scripts/interaction/interactable.gd"

var source_kind := "oasis"
var pool_radius := 2.0

func setup(kind: String, radius: float = 2.0) -> void:
	source_kind = kind
	pool_radius = maxf(1.0, radius)
	prompt = _base_prompt()
	max_distance = 3.4

func _ready() -> void:
	add_to_group(&"water_source")
	add_to_group(&"interactable")
	if source_kind == "":
		source_kind = "oasis"
	if pool_radius <= 0.0:
		pool_radius = 2.0
	prompt = _base_prompt()
	_build_touch_area()

func get_prompt(_actor: Node3D) -> String:
	var tools := get_tree().get_first_node_in_group(&"tools")
	var has_container := false
	if tools != null and tools.has_method("has_tool"):
		has_container = bool(tools.call("has_tool", "waterskin")) \
			or bool(tools.call("has_tool", "clay_pot"))
	var label := "水井" if source_kind == "well" else "绿洲"
	if has_container:
		return "%s · 按 E 饮水" % label
	return "%s · 需要容器（兽皮袋/陶罐）" % label

func _on_interact(_actor: Node3D) -> void:
	var survival := get_tree().get_first_node_in_group(&"survival")
	if survival == null or not survival.has_method("drink"):
		_notify("这里没有可用的饮水系统")
		return
	var ok := bool(survival.call("drink"))
	if not ok:
		_notify("需要容器：兽皮袋或陶罐")

func _base_prompt() -> String:
	return "水源 · 按 E 饮水"

## 不可见交互体：只接鼠标射线，不挡玩家、不显示任何几何。
func _build_touch_area() -> void:
	var area := Area3D.new()
	area.name = "TouchArea"
	area.collision_layer = 1
	area.collision_mask = 0
	area.monitoring = false
	var cs := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = 2.0
	cs.shape = sphere
	cs.position.y = 0.35
	area.add_child(cs)
	add_child(area)

func _notify(text: String) -> void:
	var hud := get_tree().get_first_node_in_group(&"hud")
	if hud != null and hud.has_method("notice"):
		hud.call("notice", text)
