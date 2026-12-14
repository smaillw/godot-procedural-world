# -*- coding: utf-8 -*-
# perf_probe.gd —— 「优化前」性能基线探针（只读工具）
#
# 职责：把 res://scenes/world.tscn 实例化进来，warmup 后连续采样若干帧的
#       Performance 监视器 + RenderingServer rendering info，输出 JSON 与 PNG。
# 本文件不修改工程任何已存在文件；所有产物写到 --out / --shot 指定的绝对路径。
#
# 调用（务必显式给场景路径，否则会跑 project.godot 的 run/main_scene）：
#   & $GODOT --path 'D:\游戏\建模\godot' res://tools/perf_probe.tscn `
#       --resolution 1920x1080 --disable-vsync -- `
#       --frames=600 --warmup=120 `
#       --out=D:\deepseek\_p1\perf\baseline_full.json `
#       --shot=D:\deepseek\_p1\perf\baseline_full.png `
#       [--msaa=0|2|4] [--off=ssao,ssil,ssr,glow,fog,volumetric_fog,adjustment]
#       [--sun-shadow=on|off] [--shadow-max-distance=<m>] [--shadow-blur=<b>]
#
# -- 之后由本探针解析的参数：
#   --frames --warmup --warmup-ms --out --shot --msaa --off --res --vsync --timeout-ms
#   --other-godot --other-pids --scene-note
#   --settle --settle-stable-ms --settle-max-ms --settle-every --settle-budget-ms
#   --sun-shadow --shadow-max-distance --shadow-blur
#     （方向光阴影 A/B；三个默认值都是「不碰」，不带这些参数时行为与历史数据逐字一致。
#      --shadow-atlas 没有实现：图集尺寸只是工程设置，渲染器初始化时读取，运行时改无效。）
# -- 之后属于世界脚本自己的参数会被放行（不解析）：
#   --time= --weather= --skytime= --seed= --screenshot --selftest
# 其余未知参数一律报错并退出码 2（不静默忽略）。
#
# 退出码：0 成功 / 2 参数错误 / 3 场景加载失败 / 4 拿不到 Environment / 5 写 JSON 失败 / 6 硬超时
extends Node

const TAG := "[perf_probe]"

# 运行时可以整体关掉的 Environment 后处理项
const EFFECTS := ["ssao", "ssil", "ssr", "glow", "fog", "volumetric_fog", "adjustment"]
# 世界真值守卫阈值。2026-10-22 换块面库后重设：
# 旧写实库全球 ~1,383,729 tri / 14.16M 图元，块面库 26 件合计 5,096 tri，
# 全世界图元降到 ~29 万（实测 primitives=291,504 / objects=1,433）。
# 因此旧门槛 1,000,000 / 1,200 会把「正常生成好的块面世界」误判成空场景。
# 新门槛取实测值的 ~0.5× 作余量；空场景实测 primitives≈2,500 / objects≈2，仍差两个数量级。
const MIN_PRIMITIVES := 60000.0
const MIN_OBJECTS := 150.0  # 批量通道把草/地毯/蕨合并成 MultiMesh 后，节点数合法地降到 ~1,400（原 5000 是逐实例时代的门槛）

# 世界脚本（day_night.gd / world_gen.gd）自己认的参数，探针必须放行而不是当未知参数报错
const WORLD_ARGS_PREFIX := ["--time=", "--weather=", "--skytime=", "--seed=", "--fog=", "--aa=",
		"--mfar=", "--mfar-mode=", "--macro=", "--tile-mul=", "--res-scale="]
const WORLD_ARGS_EXACT := ["--screenshot", "--selftest", "--sync-gen", "--async-gen"]

const PERF_MONITORS := [
	"TIME_FPS",
	"TIME_PROCESS",
	"TIME_PHYSICS_PROCESS",
	"RENDER_TOTAL_OBJECTS_IN_FRAME",
	"RENDER_TOTAL_PRIMITIVES_IN_FRAME",
	"RENDER_TOTAL_DRAW_CALLS_IN_FRAME",
	"RENDER_VIDEO_MEM_USED",
	"MEMORY_STATIC",
]

const RINFO_NAMES := [
	"RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME",
	"RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME",
	"RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME",
	"RENDERING_INFO_TEXTURE_MEM_USED",
	"RENDERING_INFO_BUFFER_MEM_USED",
	"RENDERING_INFO_VIDEO_MEM_USED",
	"RENDERING_INFO_PIPELINE_COMPILATIONS_CANVAS",
	"RENDERING_INFO_PIPELINE_COMPILATIONS_MESH",
	"RENDERING_INFO_PIPELINE_COMPILATIONS_SURFACE",
	"RENDERING_INFO_PIPELINE_COMPILATIONS_DRAW",
	"RENDERING_INFO_PIPELINE_COMPILATIONS_SPECIALIZATION",
]

# ---------------------------------------------------------------- 运行参数
var frames := 600
var warmup := 120
var warmup_ms_floor := 3000      # 除帧数下限外 warmup 至少持续这么久（等 player 落地/着色器编译）
var out_path := ""
var shot_path := ""
var msaa_req := -1               # -1 = 不动，保持工程默认
var msaa_explicit := false
var fxaa_req := -1               # -1 = 不动；0 = 关 FXAA；1 = 开 FXAA
var off_effects: Array = []
var res_req := Vector2i(1920, 1080)
var vsync_req := 0               # DisplayServer.VSYNC_DISABLED
var timeout_ms := 180000
var other_godot := 0
var other_pids := ""
var scene_note := ""
var _errors: Array = []

var _notes: Array = []
var _deadline_ms := 0
var _finished := false
# ---- 生成卡顿（stall）测量 ----
var _boot_ms := 0                # _ready 进入时刻 = 引擎启动后的耗时（含启动/加载）
var _frames_at_ready := 0        # _ready 时已经画过的帧数
var _proc_prev_ms := 0
var _max_gap_ms := 0             # 整个会话里 _process 观察到的最大帧间隔
var _first_world_frame_ms := 0   # 世界进树后第一帧真正画完的时刻
var _m_load_ms := 0              # load() world.tscn
var _m_inst_ms := 0             # PackedScene.instantiate()
var _m_addchild_ms := 0          # add_child()（world._ready 同步生成的全部耗时）
var _t_after_world_ms := 0       # add_child 返回的时刻
var _frames_first_world := 0     # 世界第一帧画完时已经画过的帧数
# ---- 世界真值守卫（防空场景假绿）----
var _wg_sha_before := ""
var _wg_sha_after := ""
var _tscn_sha_before := ""
var _tscn_sha_after := ""
var _tscn_bytes_before := 0
var _wg_mtime_before := 0
var _wg_mtime_after := 0
var _wg_bytes_before := 0
var _wg_bytes_after := 0
var _world_script_loaded := false
var _world_script_path := ""
var _world_child_count := 0
var _world_subtree_nodes := 0
var _precheck_prim := -1.0
var _precheck_obj := -1.0
var _world_generated := false
var _player_fell := false
var _player_dy := 0.0
var _player_y0 := 0.0
var _player_y1 := 0.0
# settle 验收阈值（父会话口径 m00384：A 修完 batch_flush 前 ≤60ms，修完后 ≤35ms）
var settle_budget_ms := -1
# settle 窗口的逐帧分布诊断（用于把 settle_max_frame_ms 归因到"世界首帧/管线编译"还是"分帧生成的某个切片"）
var _settle_slow_pairs: Array = []
var _settle_n16 := 0
var _settle_n33 := 0
var _settle_n100 := 0
var _invalid_reasons: Array = []
# ---- headless / 异步生成等待 ----
var _gpu_window := true          # 有真实渲染器（非 headless）
var settle_wait := true          # 等异步分帧生成把世界建完再开始 warmup/采样
var settle_stable_ms := 2500     # 世界子树节点数 + draw_calls 连续这么久不变才算建完
var settle_max_ms := 90000       # 等待上限，超时就带 timed_out 标记继续
var settle_every := 15           # 每多少帧走一次树数节点（走树有成本，不必每帧）
# ---- 方向光阴影 A/B（默认全部"不碰"，保证与历史数据逐字可比）----
var sun_shadow_on := -1          # -1=不碰  0=强制关  1=强制开
var shadow_max_distance := -1.0  # <=0.0 表示不碰
var shadow_blur := -1.0          # <0.0 表示不碰
var _sun_before: Dictionary = {}
var _sun_after: Dictionary = {}

# ================================================================ 入口
func _ready() -> void:
	_boot_ms = Time.get_ticks_msec()
	_frames_at_ready = Engine.get_frames_drawn()
	_proc_prev_ms = _boot_ms
	_gpu_window = DisplayServer.get_name() != "headless"
	# 运行前先给 world_gen.gd 拍一张 sha/时间戳/大小快照；跑完再拍一次，不一致 = 测量期间脚本被人改写
	_wg_sha_before = _sha256("res://scripts/world_gen.gd")
	_wg_mtime_before = _mtime("res://scripts/world_gen.gd")
	_wg_bytes_before = _file_bytes("res://scripts/world_gen.gd")
	# 场景文件同样拍快照：Sun 的 directional_shadow_max_distance 直接决定阴影 pass 的
	# 图元/draw call 数量（160m→80m 实测 primitives 27.85M→18.39M），所以跨批次比对
	# primitives/draw_calls 前必须先确认 world.tscn 的 sha 没变。
	_tscn_sha_before = _sha256("res://scenes/world.tscn")
	_tscn_bytes_before = _file_bytes("res://scenes/world.tscn")
	_parse_args()
	if not _errors.is_empty():
		for e: String in _errors:
			printerr("%s PARAM_ERROR %s" % [TAG, e])
		print("%s PARAM_ERROR count=%d" % [TAG, _errors.size()])
		print("%s usage: --frames=N --warmup=N --warmup-ms=N --out=<abs.json> --shot=<abs.png> --msaa=0|2|4 --off=<a,b,c> --res=WxH --vsync=on|off --timeout-ms=N --other-godot=N --other-pids=a;b --scene-note=<text> --settle=0|1 --settle-stable-ms=N --settle-max-ms=N --settle-every=N --settle-budget-ms=N --sun-shadow=on|off --shadow-max-distance=<m> --shadow-blur=<b>" % TAG)
		_finished = true
		set_process(false)
		get_tree().quit(2)
		return

	_deadline_ms = Time.get_ticks_msec() + timeout_ms
	set_process(true)
	print("%s begin engine=%s display=%s wall=%s" % [
		TAG, Engine.get_version_info()["string"], DisplayServer.get_name(),
		Time.get_datetime_string_from_system()])
	print("%s full_cmdline=%s" % [TAG, OS.get_cmdline_args()])
	print("%s user_args=%s" % [TAG, OS.get_cmdline_user_args()])
	print("%s parsed frames=%d warmup=%d warmup_ms_floor=%d msaa=%s off=%s out=%s shot=%s timeout_ms=%d" % [
		TAG, frames, warmup, warmup_ms_floor, str(msaa_req), str(off_effects), out_path, shot_path, timeout_ms])
	if other_godot > 0:
		print("%s WARN 启动时已有 %d 个其它 Godot 进程 (pids=%s) —— 本次标记 contaminated" % [
			TAG, other_godot, other_pids])

	_apply_window()
	await get_tree().process_frame
	await get_tree().process_frame

	await _run()

# 硬超时兜底：任何 await 卡住都不会让进程永远挂着
func _process(_delta: float) -> void:
	var now_ms := Time.get_ticks_msec()
	# 这里能抓到「世界同步生成」那一刻的帧间隔：生成期间主线程被占死，_process 根本不会被调用，
	# 生成结束后的下一次 _process 就会看到一个 ~gen_ms 的大间隔。
	if _proc_prev_ms > 0 and (now_ms - _proc_prev_ms) > _max_gap_ms:
		_max_gap_ms = now_ms - _proc_prev_ms
	_proc_prev_ms = now_ms
	if _finished or _deadline_ms == 0:
		# _deadline_ms == 0 表示 _ready 还没走到设看门狗（例如参数错误提前 quit），别误报超时
		return
	if now_ms >= _deadline_ms:
		_finished = true
		printerr("%s PERF_TIMEOUT 超过 %d ms 仍未结束，强制退出（本次数据不可用）" % [TAG, timeout_ms])
		print("%s PERF_TIMEOUT timeout_ms=%d" % [TAG, timeout_ms])
		get_tree().quit(6)

# ---------------------------------------------------------------- parse
func _parse_args() -> void:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--frames="):
			frames = _int_arg(a, "--frames=", 1)
		elif a.begins_with("--warmup="):
			warmup = _int_arg(a, "--warmup=", 0)
		elif a.begins_with("--warmup-ms="):
			warmup_ms_floor = _int_arg(a, "--warmup-ms=", 0)
		elif a.begins_with("--settle="):
			var sv := _int_arg(a, "--settle=", -1)
			if sv == 0 or sv == 1:
				settle_wait = sv == 1
			else:
				_errors.append("--settle 只接受 0|1，收到 '%s'" % a)
		elif a.begins_with("--settle-stable-ms="):
			settle_stable_ms = _int_arg(a, "--settle-stable-ms=", 100)
		elif a.begins_with("--settle-max-ms="):
			settle_max_ms = _int_arg(a, "--settle-max-ms=", 1000)
		elif a.begins_with("--settle-every="):
			settle_every = _int_arg(a, "--settle-every=", 1)
		elif a.begins_with("--settle-budget-ms="):
			settle_budget_ms = _int_arg(a, "--settle-budget-ms=", 1)
		elif a.begins_with("--timeout-ms="):
			timeout_ms = _int_arg(a, "--timeout-ms=", 1000)
		elif a.begins_with("--other-godot="):
			other_godot = _int_arg(a, "--other-godot=", 0)
		elif a.begins_with("--other-pids="):
			other_pids = a.substr(13).strip_edges()
		elif a.begins_with("--scene-note="):
			scene_note = a.substr(13).strip_edges()
		elif a.begins_with("--out="):
			out_path = a.substr(6).strip_edges()
		elif a.begins_with("--shot="):
			shot_path = a.substr(7).strip_edges()
		elif a.begins_with("--msaa="):
			msaa_explicit = true
			var v := _int_arg(a, "--msaa=", -1)
			if v == 0 or v == 2 or v == 4:
				msaa_req = v
			else:
				_errors.append("--msaa 只接受 0|2|4，收到 '%s'" % a)
		elif a.begins_with("--fxaa="):
			var sx := a.substr(7).strip_edges().to_lower()
			if sx == "on" or sx == "1" or sx == "true":
				fxaa_req = 1
			elif sx == "off" or sx == "0" or sx == "false":
				fxaa_req = 0
			else:
				_errors.append("--fxaa 只接受 on|off，收到 '%s'" % a)
		elif a.begins_with("--off="):
			var raw := a.substr(6).strip_edges()
			if raw != "" and raw != "none":
				for e: String in raw.split(",", false):
					var nm := e.strip_edges()
					if nm == "":
						continue
					if not EFFECTS.has(nm):
						_errors.append("--off 未知 effect '%s'（可选：%s）" % [nm, ",".join(PackedStringArray(EFFECTS))])
					elif not off_effects.has(nm):
						off_effects.append(nm)
		elif a.begins_with("--res="):
			var s := a.substr(6).strip_edges()
			var p := s.split("x", false)
			if p.size() == 2 and p[0].is_valid_int() and p[1].is_valid_int():
				res_req = Vector2i(int(p[0]), int(p[1]))
			else:
				_errors.append("--res 需要 WxH，收到 '%s'" % a)
		elif a.begins_with("--vsync="):
			var s2 := a.substr(8).strip_edges().to_lower()
			if s2 == "on" or s2 == "1" or s2 == "true":
				vsync_req = DisplayServer.VSYNC_ENABLED
			elif s2 == "off" or s2 == "0" or s2 == "false":
				vsync_req = DisplayServer.VSYNC_DISABLED
			else:
				_errors.append("--vsync 只接受 on|off，收到 '%s'" % a)
		elif a.begins_with("--sun-shadow="):
			var s3 := a.substr(13).strip_edges().to_lower()
			if s3 == "on" or s3 == "1" or s3 == "true":
				sun_shadow_on = 1
			elif s3 == "off" or s3 == "0" or s3 == "false":
				sun_shadow_on = 0
			else:
				_errors.append("--sun-shadow 只接受 on|off，收到 '%s'" % a)
		elif a.begins_with("--shadow-max-distance="):
			shadow_max_distance = _float_arg(a, "--shadow-max-distance=", 0.001)
		elif a.begins_with("--shadow-blur="):
			shadow_blur = _float_arg(a, "--shadow-blur=", 0.0)
		elif _is_world_arg(a):
			pass    # 交给世界脚本自己处理，探针不报错
		else:
			_errors.append("未知参数 '%s'" % a)

func _is_world_arg(a: String) -> bool:
	if WORLD_ARGS_EXACT.has(a):
		return true
	for p: String in WORLD_ARGS_PREFIX:
		if a.begins_with(p):
			return true
	return false

func _int_arg(a: String, prefix: String, minv: int) -> int:
	var s := a.substr(prefix.length()).strip_edges()
	if not s.is_valid_int():
		_errors.append("'%s' 需要整数，收到 '%s'" % [prefix, a])
		return minv
	var v := int(s)
	if v < minv:
		_errors.append("'%s' 不能小于 %d，收到 '%s'" % [prefix, minv, a])
		return minv
	return v

# ---------------------------------------------------------------- window
func _apply_window() -> void:
	if DisplayServer.get_name() == "headless":
		_notes.append("DisplayServer 是 headless：GPU 计数器不可用，本次只有 CPU 数字，禁止当作 GPU 性能")
		print("%s WARN headless 模式：GPU 数字不可用" % TAG)
		return
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(res_req)
	Engine.max_fps = 0
	if vsync_req == DisplayServer.VSYNC_DISABLED:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	print("%s window req=%s actual=%s vsync=%d max_fps=%d" % [
		TAG, str(res_req), str(DisplayServer.window_get_size()),
		DisplayServer.window_get_vsync_mode(), Engine.max_fps])

# ================================================================ 主流程
func _run() -> void:
	# --- 1) 实例化世界
	var t_load := Time.get_ticks_msec()
	var ps := load("res://scenes/world.tscn") as PackedScene
	_m_load_ms = Time.get_ticks_msec() - t_load
	if ps == null:
		printerr("%s FATAL 无法加载 res://scenes/world.tscn" % TAG)
		get_tree().quit(3)
		return
	var t_inst := Time.get_ticks_msec()
	var world := ps.instantiate()
	_m_inst_ms = Time.get_ticks_msec() - t_inst
	var t_gen := Time.get_ticks_msec()
	add_child(world)
	var gen_ms := Time.get_ticks_msec() - t_gen
	_m_addchild_ms = gen_ms
	_t_after_world_ms = Time.get_ticks_msec()
	print("%s world instantiated node=%s gen_ms=%d children=%d load_ms=%d instantiate_ms=%d add_child_ms=%d" % [
		TAG, world.name, gen_ms, world.get_child_count(), _m_load_ms, _m_inst_ms, _m_addchild_ms])
	_notes.append("world.tscn 同步生成 %d ms（world._ready 在 add_child 内全同步执行，主线程被占死、屏幕完全不动）——不在采样区间内" % gen_ms)

	# --- 1b) 世界真值守卫 A：world.tscn 根节点的脚本到底有没有挂上。
	# world_gen.gd 一旦解析失败，PackedScene 照样能实例化、.tscn 里静态写死的 WorldEnvironment/Sun/DayNight/Player 也都在，
	# 但根节点 script 会变成 null、生成出来的几千个网格节点一个都不会有 —— 这种"空场景"以前产出过 345~435 fps 的假基线。
	var wsc: Variant = world.get_script()
	if wsc is Script:
		_world_script_loaded = true
		_world_script_path = (wsc as Script).resource_path
	_world_child_count = world.get_child_count()
	print("%s world_guard_scan script_loaded=%s script_path=%s child_count=%d" % [
		TAG, str(_world_script_loaded), _world_script_path, _world_child_count])
	if not _world_script_loaded:
		printerr("%s WORLD_GUARD_FAIL world.tscn 根节点没有脚本（world_gen.gd 加载失败？）——世界没有生成" % TAG)

	# player.gd 会抢鼠标：探针把鼠标放回来，避免连跑时劫持用户光标
	if Input.mouse_mode != Input.MOUSE_MODE_VISIBLE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		print("%s Input.mouse_mode -> VISIBLE (player.gd 原本 CAPTURED)" % TAG)

	# --- 2) 世界进树后第一帧真正画完要多久（玩家感知的"从启动黑屏到出画面"）
	if _gpu_window and RenderingServer.has_signal("frame_post_draw"):
		await RenderingServer.frame_post_draw
	else:
		if not _gpu_window:
			_notes.append("headless 用的是 dummy renderer，RenderingServer.frame_post_draw 永远不会发出（会死等），首帧时刻退化为 process_frame")
			print("%s WARN headless: frame_post_draw 不发出，首帧时刻退化为 process_frame" % TAG)
		else:
			_notes.append("RenderingServer 没有 frame_post_draw 信号，首帧时刻退化为 process_frame")
		await get_tree().process_frame
	_first_world_frame_ms = Time.get_ticks_msec()
	_frames_first_world = Engine.get_frames_drawn()
	print("%s first_world_frame_ms=%d boot_ms=%d add_child_ms=%d after_world_to_first_frame_ms=%d frames_drawn=%d" % [
		TAG, _first_world_frame_ms, _boot_ms, _m_addchild_ms,
		_first_world_frame_ms - _t_after_world_ms, _frames_first_world])

	# 守卫 A 补充：数一下世界子树里到底有多少节点。放在首帧时刻之后测，避免把走树的耗时算进 world_add_child_to_first_frame_ms。
	var t_scan := Time.get_ticks_msec()
	_world_subtree_nodes = _count_nodes(world)
	print("%s world_guard_scan subtree_nodes=%d scan_ms=%d" % [TAG, _world_subtree_nodes, Time.get_ticks_msec() - t_scan])

	# --- 3) 找 WorldEnvironment
	var we := world.get_node_or_null("WorldEnvironment") as WorldEnvironment
	var env: Environment = null
	if we != null:
		env = we.environment
	if env == null:
		printerr("%s FATAL 没拿到 WorldEnvironment.environment，无法测后处理开关" % TAG)
		get_tree().quit(4)
		return
	print("%s WorldEnvironment ok node=%s" % [TAG, we.get_path()])

	# --- 3a) 方向光阴影 A/B
	# 阴影 pass 会把所有投射体再画一遍，是后处理之外最大的一块未归因开销。
	# 三个参数默认都是 -1 / <=0（不碰），所以不带参的旧命令行为和以前逐字一致。
	var sun := world.get_node_or_null("Sun") as DirectionalLight3D
	if sun == null:
		print("%s sun_shadow SKIP world 下没有 Sun(DirectionalLight3D) 节点" % TAG)
		_sun_before = {"found": false}
		_sun_after = {"found": false}
	else:
		_sun_before = _read_sun(sun)
		print("%s sun_shadow BEFORE %s" % [TAG, JSON.stringify(_sun_before)])
		if sun_shadow_on >= 0:
			sun.shadow_enabled = sun_shadow_on == 1
			print("%s sun shadow_enabled -> %s" % [TAG, str(sun.shadow_enabled)])
		if shadow_max_distance > 0.0:
			sun.directional_shadow_max_distance = shadow_max_distance
			print("%s sun directional_shadow_max_distance -> %.1f" % [TAG, sun.directional_shadow_max_distance])
		if shadow_blur >= 0.0:
			sun.shadow_blur = shadow_blur
			print("%s sun shadow_blur -> %.2f" % [TAG, sun.shadow_blur])
		_sun_after = _read_sun(sun)
		print("%s sun_shadow AFTER %s" % [TAG, JSON.stringify(_sun_after)])
		print("%s sun_shadow_touched enabled=%d max_distance=%.3f blur=%.3f" % [
			TAG, sun_shadow_on, shadow_max_distance, shadow_blur])

	# --- 3) MSAA
	var vp := get_viewport()
	var msaa_before := vp.msaa_3d
	if msaa_explicit:
		match msaa_req:
			0: vp.msaa_3d = Viewport.MSAA_DISABLED
			2: vp.msaa_3d = Viewport.MSAA_2X
			4: vp.msaa_3d = Viewport.MSAA_4X
		print("%s msaa_3d %s -> %s (requested %d)" % [TAG, _msaa_name(msaa_before), _msaa_name(vp.msaa_3d), msaa_req])
	else:
		print("%s msaa_3d default=%d (%s)，未修改" % [TAG, vp.msaa_3d, _msaa_name(vp.msaa_3d)])

	# --- 3b) FXAA（与 MSAA 是两条独立通道，必须分别指定）
	if fxaa_req >= 0:
		vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if fxaa_req == 1 \
				else Viewport.SCREEN_SPACE_AA_DISABLED
		print("%s screen_space_aa -> %d (requested %d)" % [TAG, vp.screen_space_aa, fxaa_req])
	else:
		print("%s screen_space_aa default=%d，未修改" % [TAG, vp.screen_space_aa])

	# --- 4) 逐项关后处理
	var eff: Dictionary = _read_effects(env)
	print("%s effects BEFORE %s" % [TAG, JSON.stringify(eff)])
	for e: String in off_effects:
		_set_effect(env, e, false)
		print("%s effect OFF -> %s" % [TAG, e])
	var eff_after: Dictionary = _read_effects(env)
	print("%s effects AFTER %s" % [TAG, JSON.stringify(eff_after)])
	print("%s screen_space_aa=%d use_taa=%s ssr_max_steps=%d vfog_length=%.1f shadow_max_dist=%.1f" % [
		TAG, vp.screen_space_aa, str(vp.use_taa), env.ssr_max_steps, env.volumetric_fog_length,
		_float_prop(world.get_node_or_null("Sun"), "directional_shadow_max_distance")])

	# --- 4b) 等异步分帧生成真正结束再开始 warmup。
	# 新版 world_gen.gd 用 MultiMesh 批量 + 分帧异步生成：add_child 很快返回（gen_ms 只剩几百 ms），
	# 但世界真正建完还要持续一段时间。固定 warmup 会采到半成品世界（和同步生成的旧版基线不可比），
	# 所以先等到「世界子树节点数 + draw_calls 连续 stable_ms 不变」。
	# 口径（父会话要求拆清楚，都不许混进 first_world_frame_ms）：
	#   settle_ms             = 整个 settle 窗口（含最后 stable_ms 确认窗）
	#   settle_last_change_ms = 从 settle 开始到"最后一次观察到变化"的毫秒数 = 生成尾巴到底多长（从没变化过就是 0）
	#   settle_max_frame_ms   = settle 窗口内最大单帧耗时（玩家会不会看到卡顿）；_clean 版剔除紧跟 _count_nodes 的那一帧
	var settle_ms := -1
	var settle_last_change_ms := -1
	var settle_max_frame_ms := 0.0
	var settle_max_frame_ms_clean := 0.0
	var settle_scan_ms_max := 0.0
	var settle_scans := 0
	var settle_frames := 0
	var settle_timed_out := false
	if settle_wait:
		var t_s := Time.get_ticks_msec()
		var stable_since := t_s
		var last_change_ms := 0
		var last_nodes := _count_nodes(world)
		var last_dc := -2.0
		var fsince := 0
		var prev_scan := false
		var pid_dc := _const_int("Performance", "RENDER_TOTAL_DRAW_CALLS_IN_FRAME")
		var last_us := Time.get_ticks_usec()
		while true:
			await get_tree().process_frame
			var now_us := Time.get_ticks_usec()
			var dt_ms := float(now_us - last_us) / 1000.0
			last_us = now_us
			settle_frames += 1
			if dt_ms > 16.7:
				_settle_n16 += 1
			if dt_ms > 33.4:
				_settle_n33 += 1
			if dt_ms > 100.0:
				_settle_n100 += 1
			if dt_ms >= 25.0 and _settle_slow_pairs.size() < 40:
				_settle_slow_pairs.append([settle_frames - 1, snappedf(dt_ms, 0.01)])
			if dt_ms > settle_max_frame_ms:
				settle_max_frame_ms = dt_ms
			if not prev_scan and dt_ms > settle_max_frame_ms_clean:
				settle_max_frame_ms_clean = dt_ms
			var scanned := false
			fsince += 1
			var cur_dc := -1.0
			if pid_dc >= 0:
				cur_dc = Performance.get_monitor(pid_dc)
			if fsince >= settle_every:
				fsince = 0
				scanned = true
				var t_scan_s := Time.get_ticks_usec()
				var cur_nodes := _count_nodes(world)
				var scan_ms := float(Time.get_ticks_usec() - t_scan_s) / 1000.0
				if scan_ms > settle_scan_ms_max:
					settle_scan_ms_max = scan_ms
				settle_scans += 1
				# draw_calls 有天然的逐帧抖动（视锥剔除、粒子 amount_ratio 随昼夜变化），
				# 换块面库后场景只剩 ~300 draw calls，±1~2 的抖动占了 1%，若按严格相等
				# 判「有变化」，settle 永远等不到 2.5 s 稳定窗。因此给 draw_calls 一个
				# 容差（取 2 与 2% 的较大者）；节点数仍然严格比较——它是生成进度的硬指标。
				var dc_tol := maxf(2.0, last_dc * 0.02) if last_dc > 0.0 else 0.0
				var dc_changed := last_dc < 0.0 or absf(cur_dc - last_dc) > dc_tol
				if cur_nodes != last_nodes or dc_changed:
					stable_since = Time.get_ticks_msec()
					last_change_ms = stable_since - t_s
					last_nodes = cur_nodes
					last_dc = cur_dc
			prev_scan = scanned
			var now_s := Time.get_ticks_msec()
			if now_s - stable_since >= settle_stable_ms:
				break
			if now_s - t_s >= settle_max_ms:
				settle_timed_out = true
				break
		settle_ms = Time.get_ticks_msec() - t_s
		settle_last_change_ms = last_change_ms
		_world_subtree_nodes = last_nodes
		print("%s world_settle enabled=true settle_ms=%d last_change_ms=%d confirm_ms=%d frames=%d scans=%d scan_ms_max=%.2f max_frame_ms=%.2f max_frame_ms_clean=%.2f timed_out=%s subtree_nodes=%d draw_calls=%.0f" % [
			TAG, settle_ms, settle_last_change_ms, settle_stable_ms, settle_frames, settle_scans, settle_scan_ms_max,
			settle_max_frame_ms, settle_max_frame_ms_clean, str(settle_timed_out), _world_subtree_nodes, last_dc])
		if settle_timed_out:
			printerr("%s WORLD_SETTLE_TIMEOUT %d ms 内世界仍在变化（异步生成没结束？）" % [TAG, settle_max_ms])
	else:
		print("%s world_settle enabled=false (--settle=0)" % TAG)

	# --- 5) warmup
	var t_warm := Time.get_ticks_msec()
	var warm_deadline := t_warm + warmup_ms_floor
	var player := world.get_node_or_null("Player")
	for i in range(warmup):
		await get_tree().process_frame
	while Time.get_ticks_msec() < warm_deadline:
		await get_tree().process_frame
	await _await_draw()
	var warm_ms := Time.get_ticks_msec() - t_warm
	var ppos0: Variant = _player_pos(player)
	print("%s warmup done frames>=%d ms=%d player=%s" % [TAG, warmup, warm_ms, str(ppos0)])
	# 守卫 B：warmup 刚结束时先偷看一眼渲染统计（只警告+记录，真正判定放在采样后用 600 帧平均值，更稳）
	var pid_p := _const_int("Performance", "RENDER_TOTAL_PRIMITIVES_IN_FRAME")
	var pid_o := _const_int("Performance", "RENDER_TOTAL_OBJECTS_IN_FRAME")
	if pid_p >= 0:
		_precheck_prim = Performance.get_monitor(pid_p)
	if pid_o >= 0:
		_precheck_obj = Performance.get_monitor(pid_o)
	print("%s world_precheck_after_warmup primitives=%.0f objects=%.0f (min_required primitives=%.0f objects=%.0f)" % [
		TAG, _precheck_prim, _precheck_obj, MIN_PRIMITIVES, MIN_OBJECTS])
	if _precheck_prim < MIN_PRIMITIVES or _precheck_obj < MIN_OBJECTS:
		printerr("%s WORLD_GUARD_WARN warmup 后渲染统计就已过低，世界很可能没生成" % TAG)

	# --- 6) 采样
	var monitor_ids: Dictionary = {}
	for nm: String in PERF_MONITORS:
		monitor_ids[nm] = _const_int("Performance", nm)
	var rinfo_ids: Dictionary = {}
	for nm: String in RINFO_NAMES:
		rinfo_ids[nm] = _const_int("RenderingServer", nm)
	print("%s monitor ids=%s" % [TAG, JSON.stringify(monitor_ids)])
	print("%s rinfo ids=%s" % [TAG, JSON.stringify(rinfo_ids)])

	var buffers: Dictionary = {}
	for nm: String in PERF_MONITORS:
		if int(monitor_ids[nm]) >= 0:
			buffers[nm] = PackedFloat64Array()
	var rbuffers: Dictionary = {}
	for nm: String in RINFO_NAMES:
		if int(rinfo_ids[nm]) >= 0:
			rbuffers[nm] = PackedFloat64Array()

	var frame_ms := PackedFloat64Array()
	# 先空转一帧，丢掉 warmup 遗留的残帧 delta（否则 frame_ms_min 会被 0.x ms 的残值污染）
	await get_tree().process_frame
	var t_start := Time.get_ticks_usec()
	var last_ts := t_start
	var rs_has := RenderingServer.has_method("get_rendering_info")
	if not rs_has:
		_notes.append("RenderingServer.get_rendering_info() 不存在，rendering_info 全部跳过")
		print("%s WARN RenderingServer.get_rendering_info() 不存在，跳过 rendering_info" % TAG)

	for i in range(frames):
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		frame_ms.append(float(now - last_ts) / 1000.0)
		last_ts = now
		for nm: String in PERF_MONITORS:
			var mid := int(monitor_ids[nm])
			if mid < 0:
				continue
			var buf: PackedFloat64Array = buffers[nm]
			buf.append(Performance.get_monitor(mid))
			buffers[nm] = buf
		if rs_has:
			for nm: String in RINFO_NAMES:
				var rid := int(rinfo_ids[nm])
				if rid < 0:
					continue
				var rbuf: PackedFloat64Array = rbuffers[nm]
				rbuf.append(float(RenderingServer.get_rendering_info(rid)))
				rbuffers[nm] = rbuf
	var sampling_ms := int((Time.get_ticks_usec() - t_start) / 1000)
	var ppos1: Variant = _player_pos(player)
	print("%s sampling done frames=%d sampling_ms=%d player=%s" % [TAG, frames, sampling_ms, str(ppos1)])
	# 玩家有没有自由落体穿透地形（world_gen 改成分帧异步生成后，碰撞地形晚于玩家落地就会出现）
	if ppos0 != null and ppos1 != null:
		var p0: Vector3 = ppos0
		var p1: Vector3 = ppos1
		_player_dy = p1.y - p0.y
		_player_y0 = p0.y
		_player_y1 = p1.y
		_player_fell = absf(_player_dy) > 1.0
		if _player_fell:
			printerr("%s PLAYER_FELL warmup后 y=%.3f → 采样结束 y=%.3f (dy=%.3f)" % [TAG, p0.y, p1.y, _player_dy])

	# --- 7) 汇总
	var mstats: Dictionary = {}
	for nm: Variant in buffers.keys():
		var arr: PackedFloat64Array = buffers[nm]
		mstats[str(nm)] = _stats(arr)
	var rstats: Dictionary = {}
	for nm: Variant in rbuffers.keys():
		var arr2: PackedFloat64Array = rbuffers[nm]
		rstats[str(nm)] = _stats(arr2)
	var fstats := _stats(frame_ms)

	var fps_s: Dictionary = mstats.get("TIME_FPS", {})
	var proc_s: Dictionary = mstats.get("TIME_PROCESS", {})
	var phys_s: Dictionary = mstats.get("TIME_PHYSICS_PROCESS", {})
	var o_s: Dictionary = mstats.get("RENDER_TOTAL_OBJECTS_IN_FRAME", {})
	var pr_s: Dictionary = mstats.get("RENDER_TOTAL_PRIMITIVES_IN_FRAME", {})
	var dc_s: Dictionary = mstats.get("RENDER_TOTAL_DRAW_CALLS_IN_FRAME", {})
	var vm_s: Dictionary = mstats.get("RENDER_VIDEO_MEM_USED", {})
	var ms_s: Dictionary = mstats.get("MEMORY_STATIC", {})
	var tx_s: Dictionary = rstats.get("RENDERING_INFO_TEXTURE_MEM_USED", {})

	# --- 7b) 世界真值守卫 C：用 600 帧平均值判定世界到底有没有生成 + 复查 world_gen.gd 有没有被改
	_wg_sha_after = _sha256("res://scripts/world_gen.gd")
	_wg_mtime_after = _mtime("res://scripts/world_gen.gd")
	_wg_bytes_after = _file_bytes("res://scripts/world_gen.gd")
	if _wg_sha_before != _wg_sha_after:
		_invalid_reasons.append("world_gen_gd_changed_during_run: before=%s after=%s" % [_wg_sha_before, _wg_sha_after])
		printerr("%s SHA_CHANGED world_gen.gd 在本次运行期间被改写 before=%s after=%s" % [TAG, _wg_sha_before, _wg_sha_after])
	_tscn_sha_after = _sha256("res://scenes/world.tscn")
	if _tscn_sha_before != _tscn_sha_after:
		_invalid_reasons.append("world_tscn_changed_during_run: before=%s after=%s" % [_tscn_sha_before, _tscn_sha_after])
		printerr("%s SHA_CHANGED world.tscn 在本次运行期间被改写 before=%s after=%s" % [TAG, _tscn_sha_before, _tscn_sha_after])
	print("%s scene_files world_tscn=%s bytes=%d sun_shadow_enabled=%s sun_shadow_max_distance=%.1f" % [
		TAG, _tscn_sha_after.substr(0, 8), _tscn_bytes_before,
		str(_sun_after.get("shadow_enabled", "n/a")), _sun_float("directional_shadow_max_distance")])
	var prim_avg := float(pr_s.get("avg", 0.0))
	var obj_avg := float(o_s.get("avg", 0.0))
	var dc_avg := float(dc_s.get("avg", 0.0))
	if prim_avg <= MIN_PRIMITIVES or obj_avg <= MIN_OBJECTS:
		_invalid_reasons.append("world_not_generated: draw_calls=%.0f primitives=%.0f objects=%.0f min_required_primitives=%.0f min_required_objects=%.0f world_script_loaded=%s" % [
			dc_avg, prim_avg, obj_avg, MIN_PRIMITIVES, MIN_OBJECTS, str(_world_script_loaded)])
	if not _world_script_loaded:
		_invalid_reasons.append("world_script_not_loaded: world.tscn 根节点 script=null（world_gen.gd 解析失败）")
	_world_generated = (prim_avg > MIN_PRIMITIVES) and (obj_avg > MIN_OBJECTS) and _world_script_loaded
	print("%s world_generated=%s draw_calls=%.0f primitives=%.0f objects=%.0f subtree_nodes=%d script_loaded=%s sha_before=%s sha_after=%s" % [
		TAG, str(_world_generated), dc_avg, prim_avg, obj_avg, _world_subtree_nodes, str(_world_script_loaded),
		_wg_sha_before.substr(0, 8), _wg_sha_after.substr(0, 8)])
	if not _world_generated:
		printerr("%s WORLD_GUARD_FAIL %s" % [TAG, _contamination_detail()])

	# --- 8) 截图（放在写 JSON 之前，JSON 里要带字节数）
	var shot_info: Dictionary = {"requested": shot_path, "saved": false, "exists": false, "bytes": -1}
	if shot_path != "":
		await _await_draw()
		var tex := get_viewport().get_texture()
		var img: Image = null
		if tex != null:
			img = tex.get_image()
		if img == null:
			shot_info["error"] = "viewport texture image 为 null"
			printerr("%s SHOT_FAIL viewport image 为 null" % TAG)
		else:
			var err := img.save_png(shot_path)
			shot_info["save_err"] = err
			if err != OK:
				printerr("%s SHOT_FAIL save_png err=%d path=%s" % [TAG, err, shot_path])
			else:
				shot_info["saved"] = true
		var f := FileAccess.open(shot_path, FileAccess.READ)
		if f == null:
			shot_info["exists"] = false
			shot_info["error_read"] = error_string(FileAccess.get_open_error())
			printerr("%s SHOT_CHECK 不存在或不可读 %s (%s)" % [TAG, shot_path, str(shot_info.get("error_read", ""))])
		else:
			var nbytes := f.get_length()
			f.close()
			shot_info["exists"] = true
			shot_info["bytes"] = nbytes
			print("%s SHOT_SAVED %s bytes=%d" % [TAG, shot_path, nbytes])

	# --- 9) JSON
	var data := {
		"probe": "tools/perf_probe.gd",
		"engine_version": Engine.get_version_info()["string"],
		"os": OS.get_name() + " " + OS.get_version(),
		"display_server": DisplayServer.get_name(),
		"gpu_available": DisplayServer.get_name() != "headless",
		"scene": "res://scenes/world.tscn",
		"scene_note": scene_note,
		"stall": {
			"engine_boot_to_probe_ready_ms": _boot_ms,
			"frames_drawn_at_probe_ready": _frames_at_ready,
			"scene_load_ms": _m_load_ms,
			"scene_instantiate_ms": _m_inst_ms,
			"world_add_child_block_ms": _m_addchild_ms,
			"world_add_child_to_first_frame_ms": _first_world_frame_ms - _t_after_world_ms,
			"boot_to_first_world_frame_ms": _first_world_frame_ms,
			"max_process_gap_ms": _max_gap_ms,
			"world_settle_enabled": settle_wait,
			"world_settle_ms": settle_ms,
			"world_settle_last_change_ms": settle_last_change_ms,
			"world_settle_confirm_ms": settle_stable_ms,
			"world_settle_frames": settle_frames,
			"world_settle_scans": settle_scans,
			"world_settle_every_frames": settle_every,
			"world_settle_scan_ms_max": _r(settle_scan_ms_max, 3),
			"world_settle_max_frame_ms": _r(settle_max_frame_ms, 3),
			"world_settle_max_frame_ms_clean": _r(settle_max_frame_ms_clean, 3),
			"world_settle_max_ms": settle_max_ms,
			"world_settle_timed_out": settle_timed_out,
			"world_settle_note": "settle_last_change_ms = 生成尾巴长度（settle 起点到最后一次观察到子树节点数/draw_calls 变化），从没变化过就是 0，可与同步生成旧版的 0 直接对比；settle_ms = 它 + confirm 窗；scan_ms_max 是探针自己走树数节点的成本，max_frame_ms_clean 已剔除紧跟在 count 之后的那一帧；这一整组都不计入 first_world_frame_ms",
			"world_settle_budget_ms": settle_budget_ms,
			"world_settle_frames_gt_16ms": _settle_n16,
			"world_settle_frames_gt_33ms": _settle_n33,
			"world_settle_frames_gt_100ms": _settle_n100,
			"world_settle_slow_frames": _settle_slow_text(),
			"world_settle_slow_frames_note": "settle 窗口里所有 >25ms 的帧，格式 f<帧序号>=<ms>，按时间顺序最多 40 条，f 从 settle 起点算起。用来归因峰值位置：f0~f2 附近=世界首次出现时的管线编译/首帧渲染；中后段=分帧生成的某个切片超预算；连续多帧=每帧都超",
			"world_settle_verdict": _settle_verdict(settle_wait, settle_max_frame_ms_clean, settle_timed_out, settle_max_ms),
			"frames_drawn_at_first_world_frame": _frames_first_world,
			"note": "world_add_child_block_ms = add_child(world) 的墙钟阻塞（world._ready 全同步），这段时间主线程被占死、一帧都不出、屏幕完全静止；max_process_gap_ms = 整个会话里 _process 观察到的最大帧间隔（生成期阻塞与着色器编译卡顿都会落在这一项）；boot_to_first_world_frame_ms = 引擎启动 → 世界第一帧 frame_post_draw 完成（不含显示器扫描刷新延迟）；GDScript 无法在自己的同步阻塞期间观察主循环，所以生成期帧间隔只能靠「阻塞墙钟时长」+「阻塞结束后的下一个 _process 间隔」两个量交叉确认",
		},
		"rendering_method": str(ProjectSettings.get_setting("rendering/renderer/rendering_method", "unknown")),
		"video_adapter": RenderingServer.get_video_adapter_name(),
		"video_adapter_vendor": RenderingServer.get_video_adapter_vendor(),
		"video_adapter_api_version": RenderingServer.get_video_adapter_api_version(),
		"window_size": {"x": DisplayServer.window_get_size().x, "y": DisplayServer.window_get_size().y},
		"viewport_size": {"x": int(get_viewport().get_visible_rect().size.x), "y": int(get_viewport().get_visible_rect().size.y)},
		"resolution_requested": {"x": res_req.x, "y": res_req.y},
		"vsync_mode": DisplayServer.window_get_vsync_mode(),
		"engine_max_fps": Engine.max_fps,
		"msaa": {
			"requested": msaa_req,
			"explicit": msaa_explicit,
			"before": msaa_before,
			"actual": vp.msaa_3d,
			"actual_name": _msaa_name(vp.msaa_3d),
			"screen_space_aa": vp.screen_space_aa,
			"use_taa": vp.use_taa,
		},
		"frames": frames,
		"warmup": warmup,
		"warmup_ms_actual": warm_ms,
		"warmup_ms_floor": warmup_ms_floor,
		"gen_ms": gen_ms,
		"sampling_elapsed_ms": sampling_ms,
		"fps_avg": _r(float(fps_s.get("avg", 0.0)), 2),
		"fps_min": _r(float(fps_s.get("min", 0.0)), 2),
		"fps_p50": _r(float(fps_s.get("p50", 0.0)), 2),
		"fps_p95": _r(float(fps_s.get("p95", 0.0)), 2),
		"fps_max": _r(float(fps_s.get("max", 0.0)), 2),
		"fps_from_frame_ms": _r(1000.0 / maxf(float(fstats.get("avg", 0.0)), 0.0001), 2),
		"fps_from_frame_ms_p95": _r(1000.0 / maxf(float(fstats.get("p95", 0.0)), 0.0001), 2),
		"monitor_granularity_note": "Godot 的 Performance TIME_FPS/TIME_PROCESS 监视器大约每秒才刷新一次，短采样窗口内会整体保持同一个值；主指标请用 frame_ms_source=wall clock 的 frame_ms_* / fps_from_frame_ms",
		"frame_ms_avg": _r(float(fstats.get("avg", 0.0)), 4),
		"frame_ms_min": _r(float(fstats.get("min", 0.0)), 4),
		"frame_ms_p50": _r(float(fstats.get("p50", 0.0)), 4),
		"frame_ms_p95": _r(float(fstats.get("p95", 0.0)), 4),
		"process_ms_avg": _r(float(proc_s.get("avg", 0.0)) * 1000.0, 4),
		"process_ms_p95": _r(float(proc_s.get("p95", 0.0)) * 1000.0, 4),
		"physics_ms_avg": _r(float(phys_s.get("avg", 0.0)) * 1000.0, 4),
		"draw_calls": _r(float(dc_s.get("avg", 0.0)), 2),
		"draw_calls_p95": _r(float(dc_s.get("p95", 0.0)), 2),
		"primitives": _r(float(pr_s.get("avg", 0.0)), 2),
		"primitives_p95": _r(float(pr_s.get("p95", 0.0)), 2),
		"objects": _r(float(o_s.get("avg", 0.0)), 2),
		"video_mem_mb": _r(float(vm_s.get("avg", 0.0)) / 1048576.0, 2),
		"texture_mem_mb": _r(float(tx_s.get("avg", 0.0)) / 1048576.0, 2),
		"memory_static_mb": _r(float(ms_s.get("avg", 0.0)) / 1048576.0, 2),
		"effects": eff_after,
		"effects_before": eff,
		"effects_disabled": off_effects,
		"sun_shadow": {
			"request_enabled": sun_shadow_on,
			"request_max_distance": _r(shadow_max_distance, 3),
			"request_blur": _r(shadow_blur, 3),
			"before": _sun_before,
			"after": _sun_after,
			"atlas_note": "方向光阴影图集尺寸只是工程设置 rendering/lights_and_shadows/directional_shadow/size，渲染器初始化时读取，运行时改无效，所以探针不提供 --shadow-atlas（需要改 project.godot，本任务禁止）；实际值记录在 after.directional_shadow_atlas_size_project_setting",
		},
		"sun_shadow_enabled": _r(_sun_float("shadow_enabled"), 0),
		"sun_shadow_max_distance": _r(_sun_float("directional_shadow_max_distance"), 2),
		"sun_shadow_blur": _r(_sun_float("shadow_blur"), 3),
		"monitors": mstats,
		"monitor_units": {
			"TIME_FPS": "fps", "TIME_PROCESS": "s", "TIME_PHYSICS_PROCESS": "s",
			"RENDER_TOTAL_OBJECTS_IN_FRAME": "count", "RENDER_TOTAL_PRIMITIVES_IN_FRAME": "count",
			"RENDER_TOTAL_DRAW_CALLS_IN_FRAME": "count", "RENDER_VIDEO_MEM_USED": "bytes",
			"MEMORY_STATIC": "bytes",
		},
		"frame_ms_source": "wall clock delta between sampled frames (Time.get_ticks_usec)",
		"rendering_info": rstats,
		"rendering_info_available": rs_has,
		"rendering_info_unavailable_enum_ids": _unavailable(rinfo_ids),
		"monitor_unavailable_enum_ids": _unavailable(monitor_ids),
		"world_gen_gd_sha256": _wg_sha_after,
		"world_gen_gd_sha256_before": _wg_sha_before,
		"world_gen_gd_sha256_after": _wg_sha_after,
		"world_gen_gd_sha_changed": _wg_sha_before != _wg_sha_after,
		"world_gen_gd_mtime_before": _wg_mtime_before,
		"world_gen_gd_mtime_after": _wg_mtime_after,
		"world_gen_gd_bytes_before": _wg_bytes_before,
		"world_gen_gd_bytes_after": _wg_bytes_after,
		"world_guard": {
			"thresholds": {"primitives": MIN_PRIMITIVES, "objects": MIN_OBJECTS},
			"threshold_source": "baseline_full_v1_pregenmetrics.json 真值 primitives=27854258 objects=18380；空场景实测 primitives=2500 objects=2",
			"world_script_loaded": _world_script_loaded,
			"world_script_path": _world_script_path,
			"world_child_count": _world_child_count,
			"world_subtree_nodes": _world_subtree_nodes,
			"precheck_after_warmup": {"primitives": _precheck_prim, "objects": _precheck_obj},
			"sampled_primitives": prim_avg,
			"sampled_objects": obj_avg,
			"world_generated": _world_generated,
			"world_gen_gd_sha_changed": _wg_sha_before != _wg_sha_after,
		},
		"world_tscn_sha256": _tscn_sha_after,
		"scene_file": {
			"path": "res://scenes/world.tscn",
			"sha256_before": _tscn_sha_before,
			"sha256_after": _tscn_sha_after,
			"sha_changed": _tscn_sha_before != _tscn_sha_after,
			"bytes": _tscn_bytes_before,
			"sun_shadow_max_distance_effective": _sun_float("directional_shadow_max_distance"),
			"sun_shadow_enabled_effective": _sun_after.get("shadow_enabled", "n/a"),
			"comparability_note": "跨运行比对 primitives / draw_calls / objects 之前，必须先确认 world_tscn_sha256 与 sun_shadow_max_distance_effective 两者都相同：阴影覆盖距离直接决定阴影 pass 重画多少投射体（本机实测 160m→80m：primitives 27,854,258→18,385,552，draw_calls 3883→3093）。world.tscn 在 2026-10-18 之后默认 80.0，此前那批 27,854,258 是 160.0 的结果，两者不可直接对照。",
		},
		"project_godot_sha256": _sha256("res://project.godot"),
		"player_pos_start": _v3(ppos0),
		"player_pos_end": _v3(ppos1),
		"player_dy": _r(_player_dy, 3),
		"player_fell": _player_fell,
		"player_fell_note": "|Δy| > 1 m 即置 true：world_gen 分帧异步生成时碰撞地形晚于玩家落地，玩家会自由落体。这一项不影响渲染统计，但会让两次测量的取景不同，比对 fps 时要注意",
		"shot": shot_info,
		"notes": _notes,
		"note_run": _note_run(),
		# 测量可信度：运行期间是否存在其它 Godot 进程（由外层 pwsh 在启动前枚举）+ 世界是否真的生成 + world_gen.gd 有没有被改写
		"other_godot_running": other_godot > 0,
		"other_godot_count": other_godot,
		"other_godot_pids": other_pids,
		"contaminated_probe_only": other_godot > 0,
		"contaminated": (other_godot > 0) or (not _world_generated) or (_wg_sha_before != _wg_sha_after) or (_tscn_sha_before != _tscn_sha_after),
		"valid": _world_generated and (other_godot == 0) and (_wg_sha_before == _wg_sha_after) and (_tscn_sha_before == _tscn_sha_after),
		"contamination_detail": _contamination_detail(),
		"invalid_reasons": _invalid_reasons,
		"launch_wall": Time.get_datetime_string_from_system(),
		"cmdline_args": OS.get_cmdline_args(),
		"cmdline_user_args": OS.get_cmdline_user_args(),
	}

	if out_path == "":
		printerr("%s FATAL 没有 --out=，无法写 JSON" % TAG)
		_finished = true
		get_tree().quit(5)
		return
	var f2 := FileAccess.open(out_path, FileAccess.WRITE)
	if f2 == null:
		printerr("%s FATAL 无法写 %s (%s)" % [TAG, out_path, error_string(FileAccess.get_open_error())])
		_finished = true
		get_tree().quit(5)
		return
	f2.store_string(JSON.stringify(_sanitize(data), "  "))
	f2.close()
	var jf := FileAccess.open(out_path, FileAccess.READ)
	var jbytes := -1
	if jf != null:
		jbytes = jf.get_length()
		jf.close()
	print("%s JSON_WRITTEN %s bytes=%d" % [TAG, out_path, jbytes])

	# 机器可解析的一行结论
	print("%s PERF_RESULT %s" % [TAG, JSON.stringify({
		"out": out_path,
		"gpu": RenderingServer.get_video_adapter_name(),
		"window": "%dx%d" % [DisplayServer.window_get_size().x, DisplayServer.window_get_size().y],
		"msaa": vp.msaa_3d,
		"vsync": DisplayServer.window_get_vsync_mode(),
		"off": off_effects,
		"fps_avg": _r(float(fps_s.get("avg", 0.0)), 2),
		"fps_p95": _r(float(fps_s.get("p95", 0.0)), 2),
		"fps_from_frame_ms": _r(1000.0 / maxf(float(fstats.get("avg", 0.0)), 0.0001), 2),
		"frame_ms_avg": _r(float(fstats.get("avg", 0.0)), 4),
		"gen_ms": _m_addchild_ms,
		"settle_ms": settle_ms,
		"settle_last_change_ms": settle_last_change_ms,
		"settle_max_frame_ms": _r(settle_max_frame_ms, 3),
		"settle_max_frame_ms_clean": _r(settle_max_frame_ms_clean, 3),
		"first_world_frame_ms": _first_world_frame_ms,
		"max_gap_ms": _max_gap_ms,
		"process_ms_avg": _r(float(proc_s.get("avg", 0.0)) * 1000.0, 4),
		"draw_calls": _r(float(dc_s.get("avg", 0.0)), 2),
		"primitives": _r(float(pr_s.get("avg", 0.0)), 2),
		"objects": _r(float(o_s.get("avg", 0.0)), 2),
		"video_mem_mb": _r(float(vm_s.get("avg", 0.0)) / 1048576.0, 2),
		"texture_mem_mb": _r(float(tx_s.get("avg", 0.0)) / 1048576.0, 2),
		"shot_bytes": shot_info.get("bytes", -1),
		"world_gen_sha256": _wg_sha_after,
		"world_gen_sha256_before": _wg_sha_before,
		"world_tscn_sha256": _tscn_sha_after,
		"sun_shadow_max_distance": _r(_sun_float("directional_shadow_max_distance"), 2),
		"sun_shadow_enabled": _r(_sun_float("shadow_enabled"), 0),
		"world_script_loaded": _world_script_loaded,
		"world_generated": _world_generated,
		"world_subtree_nodes": _world_subtree_nodes,
		"player_fell": _player_fell,
		"player_dy": _r(_player_dy, 3),
		"valid": _world_generated and (other_godot == 0) and (_wg_sha_before == _wg_sha_after) and (_tscn_sha_before == _tscn_sha_after),
		"contaminated": (other_godot > 0) or (not _world_generated) or (_wg_sha_before != _wg_sha_after) or (_tscn_sha_before != _tscn_sha_after),
		"contamination_detail": _contamination_detail(),
		"note_run": _note_run(),
		"settle_verdict": _settle_verdict(settle_wait, settle_max_frame_ms_clean, settle_timed_out, settle_max_ms),
	}, "")])
	# 守卫不通过就以非零码退出：让外层 runner / 调用者一眼看出这批数据不能用，而不是当成"跑得很快"的基线
	if _world_generated and _wg_sha_before == _wg_sha_after and _tscn_sha_before == _tscn_sha_after:
		print("%s DONE valid=true gen_ms=%d first_world_frame_ms=%d max_gap_ms=%d" % [
			TAG, _m_addchild_ms, _first_world_frame_ms, _max_gap_ms])
		_finished = true
		get_tree().quit(0)
		return
	printerr("%s INVALID_DATA 本次结果不可用：%s" % [TAG, _contamination_detail()])
	print("%s DONE valid=false reason=%s" % [TAG, _contamination_detail()])
	_finished = true
	get_tree().quit(7)

# ================================================================ helpers
func _read_effects(env: Environment) -> Dictionary:
	return {
		"ssao": env.ssao_enabled,
		"ssil": env.ssil_enabled,
		"ssr": env.ssr_enabled,
		"glow": env.glow_enabled,
		"fog": env.fog_enabled,
		"volumetric_fog": env.volumetric_fog_enabled,
		"adjustment": env.adjustment_enabled,
	}

func _set_effect(env: Environment, name: String, on: bool) -> void:
	match name:
		"ssao": env.ssao_enabled = on
		"ssil": env.ssil_enabled = on
		"ssr": env.ssr_enabled = on
		"glow": env.glow_enabled = on
		"fog": env.fog_enabled = on
		"volumetric_fog": env.volumetric_fog_enabled = on
		"adjustment": env.adjustment_enabled = on

func _read_sun(s: DirectionalLight3D) -> Dictionary:
	return {
		"found": true,
		"node": str(s.get_path()),
		"shadow_enabled": s.shadow_enabled,
		"directional_shadow_max_distance": _r(float(s.directional_shadow_max_distance), 2),
		"directional_shadow_mode": int(s.directional_shadow_mode),
		"directional_shadow_split_1": _r(float(s.directional_shadow_split_1), 4),
		"directional_shadow_split_2": _r(float(s.directional_shadow_split_2), 4),
		"directional_shadow_split_3": _r(float(s.directional_shadow_split_3), 4),
		"directional_shadow_fade_start": _r(float(s.directional_shadow_fade_start), 3),
		"shadow_blur": _r(float(s.shadow_blur), 3),
		"shadow_bias": _r(float(s.shadow_bias), 5),
		"shadow_normal_bias": _r(float(s.shadow_normal_bias), 4),
		"directional_shadow_atlas_size_project_setting": int(ProjectSettings.get_setting("rendering/lights_and_shadows/directional_shadow/size", -1)),
		"directional_shadow_16_bits_project_setting": str(ProjectSettings.get_setting("rendering/lights_and_shadows/directional_shadow/16_bits", "unknown")),
	}

func _sun_float(prop: String) -> float:
	if _sun_after.has(prop):
		return float(_sun_after[prop])
	return -1.0

func _float_arg(a: String, prefix: String, minv: float) -> float:
	var s := a.substr(prefix.length()).strip_edges()
	if not s.is_valid_float():
		_errors.append("'%s' 需要数字，收到 '%s'" % [prefix, a])
		return minv
	var v := float(s)
	if v < minv:
		_errors.append("'%s' 不能小于 %s，收到 '%s'" % [prefix, str(minv), a])
		return minv
	return v

func _float_prop(n: Node, prop: String) -> float:
	if n == null:
		return -1.0
	var v: Variant = n.get(prop)
	if v == null:
		return -1.0
	return float(v)

func _msaa_name(v: int) -> String:
	match v:
		Viewport.MSAA_DISABLED: return "MSAA_DISABLED(0)"
		Viewport.MSAA_2X: return "MSAA_2X(2)"
		Viewport.MSAA_4X: return "MSAA_4X(4)"
		Viewport.MSAA_8X: return "MSAA_8X(8)"
	return "MSAA_UNKNOWN(%d)" % v

func _const_int(cls: String, nm: String) -> int:
	if ClassDB.class_has_integer_constant(cls, nm):
		return ClassDB.class_get_integer_constant(cls, nm)
	return -1

func _unavailable(ids: Dictionary) -> Array:
	var out: Array = []
	for k: Variant in ids.keys():
		if int(ids[k]) < 0:
			out.append(str(k))
	return out

func _player_pos(p: Node) -> Variant:
	if p is Node3D:
		return (p as Node3D).global_position
	return null

func _v3(v: Variant) -> Variant:
	if v == null:
		return null
	var vv: Vector3 = v
	return {"x": _r(vv.x, 3), "y": _r(vv.y, 3), "z": _r(vv.z, 3)}

# headless 下 RenderingServer.frame_post_draw 永远不发出（dummy renderer），直接 await 会死等到看门狗超时
func _await_draw() -> void:
	if _gpu_window and RenderingServer.has_signal("frame_post_draw"):
		await RenderingServer.frame_post_draw
	else:
		await get_tree().process_frame

func _sha256(res_path: String) -> String:
	if not FileAccess.file_exists(res_path):
		return "MISSING"
	var s := FileAccess.get_sha256(res_path)
	return s if s != "" else "ERROR"

func _mtime(res_path: String) -> int:
	if not FileAccess.file_exists(res_path):
		return -1
	return int(FileAccess.get_modified_time(res_path))

func _file_bytes(res_path: String) -> int:
	if not FileAccess.file_exists(res_path):
		return -1
	var f := FileAccess.open(res_path, FileAccess.READ)
	if f == null:
		return -1
	var n := f.get_length()
	f.close()
	return int(n)

func _count_nodes(n: Node) -> int:
	var c := 1
	for ch: Node in n.get_children():
		c += _count_nodes(ch)
	return c

func _settle_slow_text() -> String:
	var parts: PackedStringArray = PackedStringArray()
	for pair: Array in _settle_slow_pairs:
		parts.append("f%d=%.2fms" % [int(pair[0]), float(pair[1])])
	return ", ".join(parts)


func _settle_verdict(p_enabled: bool, p_clean: float, p_timed_out: bool, p_max_ms: int) -> String:
	if not p_enabled:
		return "NOT_MEASURED settle 未开启(--settle=0)，没有 settle 窗口可判"
	if settle_budget_ms <= 0:
		return "NOT_JUDGED 未给 --settle-budget-ms，实测 settle_max_frame_ms_clean=%.3f" % p_clean
	if p_timed_out:
		return "FAIL settle 达到 --settle-max-ms=%d 仍未稳定；实测 clean=%.3f budget=%d" % [p_max_ms, p_clean, settle_budget_ms]
	if p_clean <= float(settle_budget_ms):
		return "PASS settle_max_frame_ms_clean=%.3f <= budget %d" % [p_clean, settle_budget_ms]
	return "FAIL settle_max_frame_ms_clean=%.3f > budget %d" % [p_clean, settle_budget_ms]


func _note_run() -> String:
	var parts: PackedStringArray = PackedStringArray()
	if _player_fell:
		parts.append("玩家下坠，世界生成未完成（player_dy=%.3f，y %.3f → %.3f）：本次不是最终版 after_worldgen_frozen，需修复后干净重跑" % [_player_dy, _player_y0, _player_y1])
	if not _world_generated:
		parts.append("世界未生成：" + _contamination_detail())
	if _wg_sha_before != _wg_sha_after:
		parts.append("world_gen.gd 在本次运行期间被改写（%s → %s），与其它运行不可比" % [_wg_sha_before.substr(0, 8), _wg_sha_after.substr(0, 8)])
	if _tscn_sha_before != _tscn_sha_after:
		parts.append("world.tscn 在本次运行期间被改写（%s → %s），阴影等场景参数可能已变，与其它运行不可比" % [_tscn_sha_before.substr(0, 8), _tscn_sha_after.substr(0, 8)])
	if parts.size() == 0:
		return ""
	return "；".join(parts)


func _contamination_detail() -> String:
	var parts: Array = []
	if other_godot > 0:
		parts.append("other_godot_running: count=%d pids=%s" % [other_godot, other_pids])
	for r: String in _invalid_reasons:
		parts.append(r)
	var s := ""
	for p: String in parts:
		if s != "":
			s += " | "
		s += p
	return s

func _r(v: float, digits: int) -> float:
	var m := pow(10.0, digits)
	return round(v * m) / m

func _pct(sorted_arr: PackedFloat64Array, p: float) -> float:
	var n := sorted_arr.size()
	if n == 0:
		return 0.0
	var idx := int(ceil(p * float(n))) - 1
	return sorted_arr[clampi(idx, 0, n - 1)]

func _stats(a: PackedFloat64Array) -> Dictionary:
	var n := a.size()
	if n == 0:
		return {"count": 0}
	var s := a.duplicate()
	s.sort()
	var sum := 0.0
	for v: float in s:
		sum += v
	return {
		"count": n,
		"avg": _r(sum / float(n), 4),
		"min": _r(s[0], 4),
		"max": _r(s[n - 1], 4),
		"p50": _r(_pct(s, 0.50), 4),
		"p95": _r(_pct(s, 0.95), 4),
	}

# JSON.stringify 不能直接处理 Vector2i 等，统一转成基础类型
func _sanitize(v: Variant) -> Variant:
	if v is Vector2i:
		var v2: Vector2i = v
		return {"x": v2.x, "y": v2.y}
	if v is Vector2:
		var vf: Vector2 = v
		return {"x": vf.x, "y": vf.y}
	if v is Vector3:
		var v3: Vector3 = v
		return {"x": v3.x, "y": v3.y, "z": v3.z}
	if v is Dictionary:
		var d: Dictionary = {}
		for k: Variant in (v as Dictionary).keys():
			d[str(k)] = _sanitize((v as Dictionary)[k])
		return d
	if v is Array:
		var arr: Array = []
		for e: Variant in (v as Array):
			arr.append(_sanitize(e))
		return arr
	return v
