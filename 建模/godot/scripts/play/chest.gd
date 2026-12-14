# -*- coding: utf-8 -*-
## 木箱：真正有容量、能存能取的容器。
##
## 审计里「木箱只有模型」指的是：建造后没有任何存储数据，按 E 也不会发生事。
## 这里补的是**真实数据层**：木箱自己有 items 字典、固定 12 格容量，
## 通过 HUD 的双列面板把「背包的一叠」和「木箱的一叠」互相搬。
##
## 不做「按物品类型自动存」的伪存储：玩家点哪一行，哪一行才移动；
## 面板刷新由 hud.gd 负责（这个脚本不建 UI，也不猜 UI 长什么样）。
extends Node3D

const CAPACITY := 12
var items: Dictionary = {}
var _open := false
## interactor 用 `get("max_distance")` 读作用距离；木箱比人矮，3.4 m 足够。
var max_distance := 3.4

func _ready() -> void:
	add_to_group(&"chest")
	add_to_group(&"interactable")
	max_distance = 3.4

func capacity() -> int:
	return CAPACITY

func total() -> int:
	var t := 0
	for k in items:
		t += int(items[k])
	return t

func count_of(kind: String) -> int:
	return int(items.get(kind, 0))

func storage_counts() -> Dictionary:
	return items.duplicate()

func remaining() -> int:
	return maxi(0, CAPACITY - total())

## 往箱子里放，返回实际放进去的数量（箱子满时可能少于 n）
func store(kind: String, n: int) -> int:
	if n <= 0:
		return 0
	var accept := mini(n, remaining())
	if accept <= 0:
		return 0
	items[kind] = int(items.get(kind, 0)) + accept
	_flush()
	return accept

## 从箱子取，返回实际取出的数量（不足时只取现有的）
func take(kind: String, n: int) -> int:
	if n <= 0:
		return 0
	var have := int(items.get(kind, 0))
	var got := mini(n, have)
	if got <= 0:
		return 0
	var left := have - got
	if left <= 0:
		items.erase(kind)
	else:
		items[kind] = left
	_flush()
	return got

## 从背包搬一叠进箱子：先确认箱子能收多少，再扣背包，避免「箱子满了却把背包吞了」。
func deposit_from_inventory(kind: String) -> int:
	var inv := get_tree().get_first_node_in_group(&"inventory")
	if inv == null or not inv.has_method("count_of") or not inv.has_method("take"):
		return 0
	var have := int(inv.call("count_of", kind))
	var accept := mini(have, remaining())
	if accept <= 0:
		return 0
	var got := int(inv.call("take", kind, accept))
	if got > 0:
		store(kind, got)
		_flush()
	return got

## 从箱子搬一叠回背包：背包满时只取背包能接的部分，剩下的留在箱子里。
func withdraw_to_inventory(kind: String) -> int:
	var inv := get_tree().get_first_node_in_group(&"inventory")
	if inv == null or not inv.has_method("add"):
		return 0
	var have := count_of(kind)
	if have <= 0:
		return 0
	var want := mini(have, int(inv.call("remaining"))) if inv.has_method("remaining") else have
	if want <= 0:
		return 0
	var got := take(kind, want)
	if got > 0:
		var accepted := int(inv.call("add", kind, got))
		if accepted < got:
			store(kind, got - accepted)
		_flush()
	return got

func get_prompt(_actor: Node3D) -> String:
	if _open:
		return "木箱 · 按 E 关闭"
	return "木箱 · 按 E 存取"

func _on_interact(_actor: Node3D) -> void:
	var hud := get_tree().get_first_node_in_group(&"hud")
	if hud != null and hud.has_method("toggle_chest"):
		hud.call("toggle_chest", self)
	else:
		_open = not _open
		_notify("木箱：%d/%d" % [total(), CAPACITY])

func set_open(v: bool) -> void:
	_open = v

func is_open() -> bool:
	return _open

func load_items(data: Dictionary) -> void:
	items = {}
	var space := CAPACITY
	for k in data:
		var n := mini(int(data[k]), space)
		if n > 0:
			items[String(k)] = n
			space -= n
	_flush()

## building.save_state() 按 x|z 键收集这个字典；不存 _open（开箱状态不是资产）。
func save_state() -> Dictionary:
	return {"items": items.duplicate(true)}

func load_state(d: Dictionary) -> void:
	var data = d.get("items", {})
	if data is Dictionary:
		load_items(data)
	else:
		load_items({})

func _flush() -> void:
	var hud := get_tree().get_first_node_in_group(&"hud")
	if hud != null and hud.has_method("refresh_chest"):
		hud.call("refresh_chest")

func _notify(text: String) -> void:
	var hud := get_tree().get_first_node_in_group(&"hud")
	if hud != null and hud.has_method("notice"):
		hud.call("notice", text)
