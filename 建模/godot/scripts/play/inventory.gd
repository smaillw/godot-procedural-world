# -*- coding: utf-8 -*-
## 背包 —— F1 采集闭环的最小数据层。
##
## 只做三件事：**计数、负重上限、变更通知**。不碰 UI、不碰场景。
## 约定：`add()` 返回「实际接收量」，超重时小于请求量（调用方据此给玩家反馈，
## 而不是静默吞掉）。
##
## 挂法：world.tscn 里作为一个 Node 挂在 World 下，并自动加入 "inventory" 组，
## 采集物通过 `get_tree().get_first_node_in_group("inventory")` 找到它。
extends Node

## 任何一次 add / 变化后发出（UI 只订阅这个，不轮询）
signal changed(counts: Dictionary, total: int, capacity: int)
## 某一种东西被接收了（HUD 用来闪一下数字）
signal added(kind: String, n: int)

## 负重上限（单位）。两周计划 v2 §F1：负重 20
@export var capacity: int = 20

var counts: Dictionary = {}

func _ready() -> void:
	add_to_group(&"inventory")

## 已有总量
func total() -> int:
	var t := 0
	for k in counts:
		t += int(counts[k])
	return t

func count_of(kind: String) -> int:
	return int(counts.get(kind, 0))

func remaining() -> int:
	return maxi(0, capacity - total())

## 扩容负重上限（行囊 / 背包升级）。
## 只升不降是有意的：扩容是「玩出来的进度」，不是可回退的临时状态；
## 而且读档顺序是先建节点再 load_state，若这里允许调小，某次旧档覆盖就能
## 把玩家辛苦织的行囊悄悄收回 20，而背包里那 30 件东西还在 —— 直接爆容量。
func expand_to(n: int) -> void:
	var next := maxi(capacity, n)
	if next == capacity:
		return
	capacity = next
	# 契约 §1：容量属于「改动」，必须复用同一个 changed 信号，
	# 否则 HUD 上的 20/30 要等下一次拾取才刷新。
	changed.emit(counts, total(), capacity)

## 尝试放入 n 个 kind，返回**实际接收量**（0 表示背包满了）
func add(kind: String, n: int) -> int:
	if n <= 0:
		return 0
	var accept := mini(n, remaining())
	if accept <= 0:
		return 0
	counts[kind] = int(counts.get(kind, 0)) + accept
	changed.emit(counts, total(), capacity)
	added.emit(kind, accept)
	return accept

## 尝试取走 n 个 kind，返回**实际取走量**（不足时只取走现有的，0 表示一个都没有）。
## 与 add() 对称：调用方拿返回值判断成功与否，而不是先查再扣（那中间有帧差）。
func take(kind: String, n: int) -> int:
	if n <= 0:
		return 0
	var have := int(counts.get(kind, 0))
	var got := mini(n, have)
	if got <= 0:
		return 0
	var left := have - got
	if left <= 0:
		counts.erase(kind)
	else:
		counts[kind] = left
	changed.emit(counts, total(), capacity)
	return got
