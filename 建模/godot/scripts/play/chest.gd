# -*- coding: utf-8 -*-
## 木箱：真正有容量、能存能取的容器。
##
## 审计里「木箱只有模型」指的是：建造后没有任何存储数据，按 E 也不会发生事。
## 这里补的是**真实数据层**：木箱自己有 items 字典、固定 12 格容量，
## 通过 HUD 的双列面板把「背包的一叠」和「木箱的一叠」互相搬。
##
## 不做「按物品类型自动存」的伪存储：玩家点哪一行，哪一行才移动；
## 面板刷新由 hud.gd 负责（这个脚本不建 UI，也不猜 UI 长什么样）。
##
## 2026-12-14：木箱也按游戏时间腐坏。鲜度表与规则直接用 inventory.gd 的静态实现，
## 不复制第二套时长表——否则「背包里 1 天坏、箱子里 3 天坏」这种口径分裂迟早出现。
## 搬运时鲜度跟着走（存进去保留剩余秒数，取回来也一样），所以来回倒箱不能无限保鲜。
extends Node3D

## 腐坏规则唯一来源（静态调用，不依赖背包节点是否已在树里）。
const INV := preload("res://scripts/play/inventory.gd")

const CAPACITY := 12
var items: Dictionary = {}
## kind → 剩余鲜度（秒），与 inventory.gd 的 fresh 同构。
var fresh: Dictionary = {}
var _warned: Dictionary = {}
var _open := false
## interactor 用 `get("max_distance")` 读作用距离；木箱比人矮，3.4 m 足够。
var max_distance := 3.4

func _ready() -> void:
	add_to_group(&"chest")
	add_to_group(&"interactable")
	max_distance = 3.4

func _process(delta: float) -> void:
	if fresh.is_empty():
		return
	_tick_spoil(delta)

## 交互器只认 `interact()`（Interactable 基类的方法）。本脚本直接 extends Node3D，
## 所以这里补一层转发，否则按 E 永远到不了 _on_interact。
func interact(actor: Node3D) -> void:
	_on_interact(actor)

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

## 往箱子里放，返回实际放进去的数量（箱子满时可能少于 n）。
## fresh_seconds < 0 表示按满鲜度登记；同 kind 合并取更小的剩余值。
func store(kind: String, n: int, fresh_seconds: float = -1.0) -> int:
	if n <= 0:
		return 0
	var accept := mini(n, remaining())
	if accept <= 0:
		return 0
	items[kind] = int(items.get(kind, 0)) + accept
	_track_fresh(kind, fresh_seconds)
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
		fresh.erase(kind)
		_warned.erase(kind)
	else:
		items[kind] = left
	_flush()
	return got

## 某 kind 剩余鲜度；不会腐坏返回 -1。
func fresh_of(kind: String) -> float:
	if not INV.is_perishable(kind):
		return -1.0
	return float(fresh.get(kind, INV.spoil_life(kind)))

## 从背包搬一叠进箱子：先确认箱子能收多少，再扣背包，避免「箱子满了却把背包吞了」。
func deposit_from_inventory(kind: String) -> int:
	var inv := get_tree().get_first_node_in_group(&"inventory")
	if inv == null or not inv.has_method("count_of") or not inv.has_method("take"):
		return 0
	var have := int(inv.call("count_of", kind))
	var accept := mini(have, remaining())
	if accept <= 0:
		return 0
	# 先记下背包这叠的剩余鲜度，再取——取空后背包那边会清掉记录
	var left := -1.0
	if inv.has_method("fresh_of"):
		left = float(inv.call("fresh_of", kind))
	var got := int(inv.call("take", kind, accept))
	if got > 0:
		store(kind, got, left)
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
	var left := fresh_of(kind)
	var got := take(kind, want)
	if got > 0:
		# 传第三参把剩余鲜度一起带过去，避免「箱取回 = 重新变新鲜」。
		var accepted := int(inv.call("add", kind, got, left))
		if accepted < got:
			store(kind, got - accepted, left)
		_flush()
	return got

## 睡觉跳时由背包统一转发到这里（见 inventory.advance_time）。
func advance_time(seconds: float) -> void:
	if seconds <= 0.0:
		return
	_tick_spoil(seconds)

func _tick_spoil(seconds: float) -> void:
	if seconds <= 0.0 or fresh.is_empty():
		return
	var events := INV.tick_spoil(items, fresh, _warned, seconds)
	if events.is_empty():
		return
	_flush()
	var lines: Array = INV.events_text(events)
	if not lines.is_empty():
		_notify("木箱：" + " · ".join(PackedStringArray(lines)))

func _track_fresh(kind: String, fresh_seconds: float) -> void:
	var life := INV.spoil_life(kind)
	if life <= 0.0:
		return
	var left := life if fresh_seconds < 0.0 else clampf(fresh_seconds, 0.01, life)
	if fresh.has(kind):
		fresh[kind] = minf(float(fresh[kind]), left)
	else:
		fresh[kind] = left
	if float(fresh[kind]) > life * INV.SPOIL_WARN_RATIO:
		_warned.erase(kind)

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
	fresh.clear()
	_warned.clear()
	var space := CAPACITY
	for k in data:
		var n := mini(int(data[k]), space)
		if n > 0:
			var kind := String(k)
			items[kind] = n
			space -= n
			# 旧档/旧调用没有鲜度数据：按「刚放进箱」补齐，不立刻烂
			if INV.is_perishable(kind):
				fresh[kind] = INV.spoil_life(kind)
	_flush()

## building.save_state() 按 x|z 键收集这个字典；不存 _open（开箱状态不是资产）。
## fresh 是可选字段：旧存档没有它，读回来按满鲜度处理。
func save_state() -> Dictionary:
	var out := {"items": items.duplicate(true)}
	if not fresh.is_empty():
		out["fresh"] = fresh.duplicate()
	return out

func load_state(d: Dictionary) -> void:
	var data = d.get("items", {})
	if data is Dictionary:
		load_items(data)
	else:
		load_items({})
	var f = d.get("fresh", {})
	if f is Dictionary:
		for k in (f as Dictionary):
			var kind := String(k)
			if fresh.has(kind):
				fresh[kind] = clampf(float((f as Dictionary)[k]), 0.01, INV.spoil_life(kind))

func _flush() -> void:
	var hud := get_tree().get_first_node_in_group(&"hud")
	if hud != null and hud.has_method("refresh_chest"):
		hud.call("refresh_chest")

func _notify(text: String) -> void:
	var hud := get_tree().get_first_node_in_group(&"hud")
	if hud != null and hud.has_method("notice"):
		hud.call("notice", text)
