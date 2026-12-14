# -*- coding: utf-8 -*-
## 全局流程状态机：BOOT → HOME → GENERATING → PLAYING，以及「继续游戏 / 返回首页」。
##
## 为什么必须是 autoload：换场景（home ↔ world）会把场景内节点全部重建，
## 只有 autoload 能跨场景记住「下一次世界用哪个种子」「生成完要读哪个槽位」。
##
## 与工具脚本兼容：带任何命令行 user args（--dbg-scatter / --seed= / --menu= …）
## 或 headless 时直接进世界，保持 A 组之前的启动口径完全不变；
## 只有正常双击启动才会停在首页。
##
## 状态推进是轮询式的（_process 里看 world_gen.generation_done）：
## world_gen 的 generation_finished 在 _release_player() 里发，而那时场景刚建好、
## 存档系统可能还没进树；轮询一帧的成本可以忽略，且不用处理信号漏连。
extends Node

enum State { BOOT, HOME, GENERATING, PLAYING }

const WORLD_SCENE := "res://scenes/world.tscn"
const HOME_SCENE := "res://scenes/home.tscn"
const SAVE_SCRIPT := preload("res://scripts/save_system.gd")
## 首页预载的资产目录（与 world_gen.QUAD_DIR 一致；这里只读不建）
const QUAD_DIR := "res://assets/quad"

## 当前流程状态（State）
var state: int = State.BOOT
## 下一次进世界用的种子；-1 = 交给 world_gen 的默认值 / --seed=
var pending_seed := -1
## 世界生成完成后要读取的槽位；-1 = 新世界，不读档
var pending_slot := -1

## 工具/直进模式：跳过首页，保持旧启动行为
var _direct := false
## 预载请求过的 GLB，避免重复发起
var _preloaded := {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	# --script（测试/截图脚本）自建 SceneTree 并手动挂 world.tscn：
	# 如果 autoload 这时候去 change_scene，会把测试自己的世界顶掉。
	# 这类进程里 GameFlow 完全不接管场景，只保留 pending_seed 字段供 world_gen 读取。
	var all_args := OS.get_cmdline_args()
	var script_mode := "--script" in all_args or "-s" in all_args
	_direct = DisplayServer.get_name() == "headless" \
			or not OS.get_cmdline_user_args().is_empty()
	if script_mode:
		set_process(false)
		return
	call_deferred("_boot")


func _boot() -> void:
	if _direct:
		_enter_world()
		return
	state = State.HOME
	_preload_world_assets()


# ============================================================ 对外接口
func is_home() -> bool:
	return state == State.HOME

## 首页仅供展示：工具/直进模式下首页会立刻被换掉，首页脚本据此跳过构建。
func will_skip_home() -> bool:
	return _direct

func is_generating() -> bool:
	return state == State.GENERATING

func is_playing() -> bool:
	return state == State.PLAYING

## 新世界。seed_value < 0 表示交给 world_gen 的默认 / --seed=（工具模式）。
func start_new_world(seed_value: int = -1) -> void:
	pending_seed = seed_value
	pending_slot = -1
	_enter_world()

## 继续存档：先只读 peek 出种子，再用同一个种子重建世界，生成完后应用存档。
func continue_game(slot: int = 0) -> bool:
	var info := SAVE_SCRIPT.peek_save(slot)
	var seed_value := int(info.get("seed", 0))
	if info.is_empty() or seed_value == 0:
		push_warning("flow：槽位 %d 没有可继续的存档" % slot)
		return false
	pending_seed = seed_value
	pending_slot = slot
	_enter_world()
	return true

## 回到首页：先存档（默认），再换场景。存档失败也照样回，不让玩家卡在游戏里。
func request_home(autosave: bool = true) -> void:
	if state == State.PLAYING and autosave:
		_save_now()
	pending_seed = -1
	pending_slot = -1
	state = State.HOME
	get_tree().change_scene_to_file(HOME_SCENE)


# ============================================================ 内部
func _enter_world() -> void:
	state = State.GENERATING
	get_tree().change_scene_to_file(WORLD_SCENE)


func _process(_delta: float) -> void:
	if state != State.GENERATING:
		return
	var wg := get_tree().get_first_node_in_group(&"world_gen")
	if wg == null or not bool(wg.get("generation_done")):
		return
	# 世界已可操作：如果是「继续游戏」，此时才把存档套上去。
	# 必须在 generation_done 之后：load_game 会按玩家位置恢复，过早恢复会被
	# world_gen 后续的 _place_player() 覆盖。
	if pending_slot >= 0:
		var sv := get_tree().get_first_node_in_group(&"save")
		if sv != null and sv.has_method("load_game"):
			if not bool(sv.call("load_game", pending_slot)):
				push_warning("flow：读档失败（槽位 %d）" % pending_slot)
		else:
			push_warning("flow：世界里没有 SaveSystem，读档跳过")
		pending_slot = -1
	state = State.PLAYING


func _save_now() -> void:
	var sv := get_tree().get_first_node_in_group(&"save")
	if sv == null or not sv.has_method("save_game"):
		push_warning("flow：世界里没有 SaveSystem，返回首页前未能存档")
		return
	if not bool(sv.call("save_game", 0)):
		push_warning("flow：返回首页前的自动存档失败")


## 首页阶段就把块面库 GLB 交给后台线程解析。
## world_gen._load_scenes 里同样会 load_threaded_request：命中已解析缓存时
## 取回几乎是即时的，于是「点开始」到「可操作」之间少掉磁盘解析那一段。
## 失败（没有目录 / 线程加载不可用）静默跳过，world_gen 自己会兜底同步加载。
func _preload_world_assets() -> void:
	var dir := DirAccess.open(QUAD_DIR)
	if dir == null:
		return
	dir.list_dir_begin()
	var fn := dir.get_next()
	while fn != "":
		if fn.ends_with(".glb"):
			var full := QUAD_DIR + "/" + fn
			if not _preloaded.has(full):
				_preloaded[full] = true
				ResourceLoader.load_threaded_request(full)
		fn = dir.get_next()
	dir.list_dir_end()
