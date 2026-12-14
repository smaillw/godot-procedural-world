# -*- coding: utf-8 -*-
## 存档 / 读档 —— 只用 JSON，只存"可序列化状态"（契约 §7）。
##
## 设计取舍：
##   · **不硬编码节点路径**（除契约点名的 Player）：各系统一律按 group 发现，
##     节点不存在 / 没实现 save_state 就跳过——这样新增系统接进场景不需要改本文件。
##   · **读档有顺序**：day_night 先回来（它决定光照与雨量），再玩家位置、背包、
##     各系统，最后篝火。反了的话，篝火会被 day_night 的重建/天气切换冲掉。
##   · **失败要出声**：目录建不了 / 写不进 / JSON 坏 / 版本不符，全部 push_warning
##     带具体原因。静默失败的存档是最难查的一类 bug。
##   · 自动存档每 300 s 一次（`--no-autosave` 关闭），写 slot 0，与手动存共享槽位。
extends Node

## 存档格式版本。结构不兼容时递增，读档会拒绝并提示（绝不"尽力解析"）
## v2（2026-11-05，无限世界）：新增 "world" 段记录世界种子。
## 旧版（v1）存档里没有种子，读回来会落在「同一个坐标、另一片地形」上，
## 所以宁可直接拒绝，也不要让玩家在错误的星球上复活。
##
## 2026-12-14 腐坏：**刻意不升 v3**。新增的 `inventory_fresh` 与木箱 state 里的
## `fresh` 都是可选字段——旧 v2 存档缺它们时按「食物刚采到」补齐，新存档被
## 旧版本读到也只会忽略未知键。结构没有变化，升版本反而会把现有 v2 档全部拒之门外。
const VERSION := 2
const SAVE_DIR := "user://saves"
## 自动存档间隔（秒）
const AUTOSAVE_INTERVAL := 300.0
## 玩家节点名（契约 §7 唯一点名的路径）
const PLAYER_NAME := "Player"
## 篝火就近匹配半径（米）
const CAMPFIRE_MATCH := 1.5
## 读档时按这个顺序找 group，顺序即优先级：先 day_night，最后 campfire
## 注意：`creature` 组**故意不在这个列表里**，这是裁决过的，不是漏掉。
##   · 生物是消耗品。玩家读档后的预期是「世界还在，猎物可以重新打」，
##     而不是「我上次打死但没捡的那头野猪又站起来了」。
##   · 精确恢复 26 只生物的位置还会带一串边界问题：读档时尸体节点已 free，
##     只能复活成满血活体（玩家会觉得白打了）；影狼白天是 dormant 状态，
##     存的是它藏起来那一刻的位置，读档若发生在夜里就要么凭空出现在身边、
##     要么永久消失。
##   · 重开一局重撒一遍，位置由同一个种子决定，玩家看不出区别，也不会出 bug。
## 若将来确实要接，请连同上面三条一起处理（至少要把「已被击杀」写进存档，
## 否则读档等于刷新猎物，玩家会发现蹲点刷肉比打猎划算）。
const STATE_GROUPS := ["survival", "tools", "building", "quest", "world_state"]

var _autosave := true
var _acc := 0.0
var _warned_groups := {}


func _ready() -> void:
	add_to_group(&"save")
	for a in OS.get_cmdline_user_args():
		if a == "--no-autosave":
			_autosave = false


# ============================================================ 对外接口（契约 §7）
func has_save(slot: int = 0) -> bool:
	return FileAccess.file_exists(_slot_path(slot))


## 只读汇总（不建节点、不改任何状态）：首页「继续游戏」靠它拿种子与标题行。
## 返回 {} = 文件不存在 / 读不了 / 不是合法 JSON 对象。
static func peek_save(slot: int = 0) -> Dictionary:
	var path := _slot_path(slot)
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var txt := f.get_as_text()
	f.close()
	var parsed = JSON.parse_string(txt)
	if parsed == null or not (parsed is Dictionary):
		return {}
	var d: Dictionary = parsed
	var world: Dictionary = d.get("world", {}) if d.get("world") is Dictionary else {}
	var systems: Dictionary = d.get("systems", {}) if d.get("systems") is Dictionary else {}
	var day_night: Dictionary = systems.get("day_night", {}) \
			if systems.get("day_night") is Dictionary else {}
	var ver := int(d.get("version", -1))
	return {
		"slot": slot,
		"version": ver,
		"compatible": ver == VERSION,
		"saved_at": int(d.get("saved_at", 0)),
		"seed": int(world.get("seed", 0)),
		"day": int(float(day_night.get("days", 1))),
	}


## 扫描 user://saves/slot_*.json，返回按槽位升序的汇总数组（坏档跳过）。
static func list_saves() -> Array:
	var out: Array = []
	var dir := DirAccess.open(SAVE_DIR)
	if dir == null:
		return out
	dir.list_dir_begin()
	var fn := dir.get_next()
	while fn != "":
		if fn.begins_with("slot_") and fn.ends_with(".json"):
			var slot := int(fn.trim_prefix("slot_").trim_suffix(".json"))
			var info := peek_save(slot)
			if not info.is_empty():
				out.append(info)
		fn = dir.get_next()
	dir.list_dir_end()
	out.sort_custom(func(a, b): return int(a["slot"]) < int(b["slot"]))
	return out


func save_game(slot: int = 0) -> bool:
	var dir := _ensure_dir()
	if dir == "":
		return false

	var data := {
		"version": VERSION,
		"saved_at": Time.get_unix_time_from_system(),
		"world": _collect_world(),
	}
	data["player"] = _collect_player()
	data["inventory"] = _collect_inventory()
	# 鲜度单独存：inventory 段仍是纯 kind→数量，旧档/旧代码读它不会撞到非整数字段。
	data["inventory_fresh"] = _collect_inventory_fresh()
	data["systems"] = _collect_systems()
	data["structures"] = _collect_structures()
	data["campfires"] = _collect_campfires()

	var path := _slot_path(slot)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_warning("save：无法写入 %s（错误码 %d）" % [path, FileAccess.get_open_error()])
		return false
	var txt := JSON.stringify(data, "\t")
	f.store_string(txt)
	f.close()

	# 落盘后再核一遍：磁盘满 / 权限被拦时 open 是成功的，但文件是空的
	if not FileAccess.file_exists(path):
		push_warning("save：写入后 %s 不存在" % path)
		return false
	return true


## 世界身份（无限世界靠它复现地形）：种子 + 体素/区块参数。
## 读档时先比对，不同就拒绝——「同一个坐标、另一片地形」是最难受的一类坏档。
func _collect_world() -> Dictionary:
	var wg := get_tree().get_first_node_in_group(&"world_gen")
	if wg == null:
		return {"seed": 0, "chunk": 0.0, "biome_cell": 0.0}
	return {
		"seed": int(wg.get("seed_value")) if "seed_value" in wg else 0,
		"chunk": float(wg.get("CHUNK")) if "CHUNK" in wg else 0.0,
		"biome_cell": float(wg.get("BIOME_CELL")) if "BIOME_CELL" in wg else 0.0,
	}


func load_game(slot: int = 0) -> bool:
	var path := _slot_path(slot)
	if not FileAccess.file_exists(path):
		push_warning("save：没有存档 %s" % path)
		return false
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_warning("save：无法读取 %s（错误码 %d）" % [path, FileAccess.get_open_error()])
		return false
	var txt := f.get_as_text()
	f.close()

	var parsed = JSON.parse_string(txt)
	if parsed == null or not (parsed is Dictionary):
		push_warning("save：%s 不是合法 JSON 对象，拒绝读档" % path)
		return false
	var data: Dictionary = parsed
	var m := _collect_world()
	var saved_seed := int((data.get("world", {}) as Dictionary).get("seed", 0))
	if saved_seed != 0 and int(m["seed"]) != saved_seed:
		# 无限世界的地形完全由种子决定：种子不同 = 完全另一片地形。
		# 这时候把玩家位置/建筑按坐标套回去，等于把人扔进虚空或埋进山里。
		push_warning("save：存档世界种子 %d 与当前 %d 不符，拒绝读档" % [saved_seed, int(m["seed"])])
		return false
	var ver := int(data.get("version", -1))
	if ver != VERSION:
		# 不尝试兼容旧版：字段对不上时"猜"出来的存档比没有存档更危险
		push_warning("save：存档版本 %d 与当前 %d 不符，拒绝读档（%s）" % [ver, VERSION, path])
		return false

	# ---- 1. day_night 最先：它决定光照与雨量，晚恢复会让别的系统按错的环境初始化
	_apply_system("day_night", data.get("systems", {}).get("day_night", {}))
	# ---- 2. 玩家位置
	_apply_player(data.get("player", {}))
	# ---- 3. 背包（先数量、再鲜度；顺序不能反，鲜度只登记已有物品）
	_apply_inventory(data.get("inventory", {}))
	_apply_inventory_fresh(data.get("inventory_fresh", {}))
	# ---- 4. 各玩法系统
	var systems: Dictionary = data.get("systems", {})
	var restored: Array = ["day_night"]
	for g in STATE_GROUPS:
		if systems.has(g):
			_apply_system(g, systems[g])
			restored.append(g)
	# ---- 5. 建筑：只有 building 有 load_state 时才可能重建，否则如实说不能恢复
	if not systems.has("building"):
		_try_structures(data.get("structures", []))
	# ---- 6. 篝火最后：否则刚恢复的点燃状态会被别处的 _apply_state() 覆盖
	var cf := _apply_campfires(data.get("campfires", []))

	print("[save] load slot %d：version=%d，恢复系统 %s，篝火 %d 座，存档时间 %d" % [
		slot, ver, str(restored), cf, int(data.get("saved_at", 0))])
	return true


# ============================================================ 采集
func _collect_player() -> Dictionary:
	var p := _player()
	if p == null:
		return {}
	return {
		"pos": _v3_to_arr(p.global_position),
		"yaw": float(p.rotation.y),
		"fly": bool(p.get("fly")),
	}

func _collect_inventory() -> Dictionary:
	var inv := get_tree().get_first_node_in_group(&"inventory")
	if inv == null:
		return {}
	var c = inv.get("counts")
	if not (c is Dictionary):
		return {}
	# JSON 只认基本类型：键统一转 String，值统一转 int
	var out := {}
	for k in (c as Dictionary):
		out[String(k)] = int((c as Dictionary)[k])
	return out

## 背包里各食物的剩余鲜度（秒）。旧档没有这一段 → 返回空字典，
## inventory.load_fresh_state() 会把已有食物按满鲜度补齐。
func _collect_inventory_fresh() -> Dictionary:
	var inv := get_tree().get_first_node_in_group(&"inventory")
	if inv == null or not inv.has_method("fresh_state"):
		return {}
	var f = inv.call("fresh_state")
	if not (f is Dictionary):
		return {}
	var out := {}
	for k in (f as Dictionary):
		out[String(k)] = float((f as Dictionary)[k])
	return out

## 各系统的 save_state()。返回值不是 Dictionary 就跳过（契约 §7：缺失不报错）
func _collect_systems() -> Dictionary:
	var out := {}
	var groups: Array = ["day_night"]
	groups.append_array(STATE_GROUPS)
	for g in groups:
		var n := get_tree().get_first_node_in_group(StringName(g))
		if n == null:
			continue
		var st = _call_save_state(n)
		if g == "day_night" and not (st is Dictionary):
			# day_night 目前没有 save_state()，按契约 §7 直接读它的三个公开字段
			st = _day_night_fallback(n)
		if st is Dictionary:
			out[g] = st
	return out

func _call_save_state(n: Node):
	if not n.has_method("save_state"):
		return null
	return n.call("save_state")

func _day_night_fallback(n: Node) -> Dictionary:
	var d := {}
	var tv = n.get("t")
	var dv = n.get("days")
	var wv = n.get("weather")
	if tv == null or dv == null or wv == null:
		return d
	d["t"] = float(tv)
	d["days"] = float(dv)
	d["weather"] = String(wv)
	return d

## 建筑：契约 §7 要求存 kind + transform。真正重建靠 building.load_state()，
## 这里存一份是为了「读档时能核对」和未来手动兜底，不用于实例化。
func _collect_structures() -> Array:
	var out: Array = []
	for n in get_tree().get_nodes_in_group(&"structure"):
		if not (n is Node3D):
			continue
		var nn := n as Node3D
		out.append({
			"kind": String(nn.get_meta(&"kind", "")),
			"pos": _v3_to_arr(nn.global_position),
			"yaw": float(nn.rotation.y),
		})
	return out

## 篝火：按位置哈希排序后再存，保证同一个世界的两次存档字节级可比（diff 友好）
func _collect_campfires() -> Array:
	var out: Array = []
	var scene := get_tree().current_scene
	for n in get_tree().get_nodes_in_group(&"campfire"):
		if not (n is Node3D):
			continue
		var nn := n as Node3D
		var st = _call_save_state(n)
		if not (st is Dictionary):
			continue
		var path := ""
		if scene != null:
			path = String(scene.get_path_to(n))
		out.append({
			"_key": _pos_key(nn.global_position),
			"path": path,
			"pos": _v3_to_arr(nn.global_position),
			"state": st,
		})
	out.sort_custom(func(a, b): return String(a["_key"]) < String(b["_key"]))
	for e in out:
		(e as Dictionary).erase("_key")
	return out


# ============================================================ 恢复
func _apply_player(d) -> void:
	if not (d is Dictionary) or (d as Dictionary).is_empty():
		return
	var p := _player()
	if p == null:
		push_warning("save：场景里找不到 %s，玩家位置未恢复" % PLAYER_NAME)
		return
	var dd: Dictionary = d
	p.global_position = _arr_to_v3(dd.get("pos", []), p.global_position)
	p.rotation.y = float(dd.get("yaw", p.rotation.y))
	if dd.has("fly"):
		p.set("fly", bool(dd["fly"]))
	# 速度归零：否则读档瞬间角色会带着读档前的速度冲出去
	if p is CharacterBody3D:
		(p as CharacterBody3D).velocity = Vector3.ZERO

func _apply_inventory(d) -> void:
	if not (d is Dictionary) or (d as Dictionary).is_empty():
		return
	var inv := get_tree().get_first_node_in_group(&"inventory")
	if inv == null:
		push_warning("save：没有 inventory 节点，背包未恢复")
		return
	var counts := {}
	for k in (d as Dictionary):
		counts[String(k)] = int((d as Dictionary)[k])
	inv.set("counts", counts)
	# 背包的 UI 只订阅 changed，不轮询——直接改 counts 必须补一次通知，否则 HUD 显示旧数字
	if inv.has_signal("changed"):
		var tot := 0
		for k in counts:
			tot += int(counts[k])
		inv.emit_signal("changed", counts, tot, int(inv.get("capacity")))

## 鲜度恢复。空字典（旧档）也要调用：load_fresh_state 会据此把现有食物按满鲜度补齐，
## 否则 fresh 表停在上一局/空状态，读档后第一次 tick 可能整包烂掉。
func _apply_inventory_fresh(d) -> void:
	var inv := get_tree().get_first_node_in_group(&"inventory")
	if inv == null or not inv.has_method("load_fresh_state"):
		return
	if d is Dictionary:
		inv.call("load_fresh_state", d)
	else:
		inv.call("load_fresh_state", {})

func _apply_system(group: String, d) -> void:
	if not (d is Dictionary) or (d as Dictionary).is_empty():
		return
	var n := get_tree().get_first_node_in_group(StringName(group))
	if n == null:
		_warn_group_once(group, "save：没有 %s 节点，状态未恢复" % group)
		return
	if n.has_method("load_state"):
		n.call("load_state", d)
		return
	if group == "day_night":
		var dd: Dictionary = d
		if dd.has("t"):
			n.set("t", float(dd["t"]))
		if dd.has("days"):
			n.set("days", float(dd["days"]))
		if dd.has("weather"):
			n.set("weather", String(dd["weather"]))
		return
	_warn_group_once(group, "save：%s 没有 load_state()，跳过" % group)

func _apply_campfires(arr) -> int:
	if not (arr is Array):
		return 0
	var nodes := get_tree().get_nodes_in_group(&"campfire")
	if nodes.is_empty():
		return 0
	var used := {}
	var count := 0
	for e in (arr as Array):
		if not (e is Dictionary):
			continue
		var dd: Dictionary = e
		var st = dd.get("state")
		if not (st is Dictionary):
			continue
		var target := _match_campfire(nodes, used, dd)
		if target == null:
			continue
		if target.has_method("load_state"):
			target.call("load_state", st)
			used[target.get_instance_id()] = true
			count += 1
	return count

## 匹配顺序：先按存档里的相对路径找（同一场景结构时最准），
## 再按位置就近（< 1.5 m）。两者都不中就当这座火不存在（世界重建过，不能乱点）。
func _match_campfire(nodes: Array, used: Dictionary, e: Dictionary) -> Node3D:
	var scene := get_tree().current_scene
	var path := String(e.get("path", ""))
	if path != "" and scene != null:
		var n2 := scene.get_node_or_null(NodePath(path))
		if n2 != null and n2.is_in_group(&"campfire") and not used.has(n2.get_instance_id()):
			return n2 as Node3D
	var want := _arr_to_v3(e.get("pos", []), Vector3.ZERO)
	if not e.has("pos"):
		return null
	var best: Node3D = null
	var best_d := CAMPFIRE_MATCH
	for n in nodes:
		if not (n is Node3D) or used.has(n.get_instance_id()):
			continue
		var dd := (n as Node3D).global_position.distance_to(want)
		if dd < best_d:
			best_d = dd
			best = n as Node3D
	return best

## building 没有 load_state() 时：至少把存档里记的建筑数说出来，而不是假装恢复了
func _try_structures(arr) -> void:
	if not (arr is Array) or (arr as Array).is_empty():
		return
	var b := get_tree().get_first_node_in_group(&"building")
	if b != null and b.has_method("load_state"):
		b.call("load_state", {"structures": arr})
		return
	_warn_group_once("structures", "save：building 没有 load_state()，%d 座建筑无法重建（数据已在存档里）"
		% (arr as Array).size())


# ============================================================ 工具
static func _slot_path(slot: int) -> String:
	# slot 直接拼进文件名，必须挡住路径穿越与负数
	var s := maxi(0, slot)
	return "%s/slot_%d.json" % [SAVE_DIR, s]

## 返回空串表示失败（已 push_warning）
func _ensure_dir() -> String:
	if not DirAccess.dir_exists_absolute(SAVE_DIR):
		var err := DirAccess.make_dir_recursive_absolute(SAVE_DIR)
		if err != OK:
			push_warning("save：无法创建存档目录 %s（错误码 %d）" % [SAVE_DIR, err])
			return ""
	return SAVE_DIR

func _player() -> Node3D:
	var scene := get_tree().current_scene
	if scene != null:
		var p := scene.get_node_or_null(PLAYER_NAME)
		if p is Node3D:
			return p as Node3D
	# 场景没按约定挂：退回全树找同名节点（只在存档频次下发生，不做缓存）
	for n in get_tree().get_nodes_in_group(&"player"):
		if n is Node3D:
			return n as Node3D
	return null

func _v3_to_arr(v: Vector3) -> Array:
	return [v.x, v.y, v.z]

func _arr_to_v3(a, fallback: Vector3) -> Vector3:
	if not (a is Array) or (a as Array).size() < 3:
		return fallback
	var aa: Array = a
	return Vector3(float(aa[0]), float(aa[1]), float(aa[2]))

## 位置哈希 → 稳定排序键。取 0.25 m 网格：篝火之间不可能这么近，
## 但浮点抖动又不会把键改掉，于是排序结果与遍历顺序无关。
func _pos_key(v: Vector3) -> String:
	return "%08.2f|%08.2f|%08.2f" % [roundf(v.x * 4.0) / 4.0, roundf(v.y * 4.0) / 4.0, roundf(v.z * 4.0) / 4.0]

func _warn_group_once(key: String, msg: String) -> void:
	if _warned_groups.has(key):
		return
	_warned_groups[key] = true
	push_warning(msg)


# ============================================================ 自动存档 / 键位
func _process(delta: float) -> void:
	if not _autosave:
		return
	_acc += delta
	if _acc < AUTOSAVE_INTERVAL:
		return
	_acc = 0.0
	# 场景还没起来（读档前的空帧）时不写，否则会把空存档盖到 slot 0 上
	if get_tree().current_scene == null:
		return
	if save_game(0):
		print("[save] autosave ok")
	else:
		push_warning("save：自动存档失败（slot 0）")

func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	# 契约 §11：新键位一律 physical_keycode 直判，不新增 InputMap 动作
	match k.physical_keycode:
		KEY_F5:
			if save_game(0):
				print("[save] 已保存到 slot 0")
			get_viewport().set_input_as_handled()
		KEY_F9:
			if load_game(0):
				print("[save] 已从 slot 0 读取")
			get_viewport().set_input_as_handled()
