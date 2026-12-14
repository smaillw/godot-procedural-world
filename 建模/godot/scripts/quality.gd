# -*- coding: utf-8 -*-
## 画质档位 —— 默认 `high`：后处理保持现状；抗锯齿默认 FXAA，
## 方向光阴影图集默认 2048（见 2026-11-21 显存统一段）。
##
## 用法：
##   Godot … res://scenes/world.tscn -- --quality=mid
##   运行时按 Q（project.godot 里预留的 toggle_quality）在 high → mid → low 循环，
##   便于在同一台机器上对照帧率（配合 tools/perf_probe.tscn）。
##
## 只碰 WorldEnvironment 的后处理开关与 Viewport 的 MSAA；不动散布、贴图、光照。
##
## ---- Environment 参数所有权（2026-11-13 收敛，唯一真源）----
## 本脚本只写「纯画质开关」（ssao/ssil/ssr/glow、MSAA、volumetric_fog_length）。
## 雾的密度/颜色/开关属于 day_night.gd（它逐帧写），体积雾的**开关**也必须由它合成：
## 档位只通过 DayNight.set_quality_vfog() 表达意图，绝不直接写 Environment.volumetric_fog_enabled，
## 否则 low 档关掉之后会被 DayNight 的 fog_mode 恢复路径重新打开（两个写入者互相覆盖）。
## world.tscn 里的雾/环境数值只是编辑器预览基线，运行时首帧前就会被 DayNight 覆盖。
##
## 抗锯齿 / 雾 专项开关（2026-11-12「去掉视野内虚化」）：
##   --aa=off|fxaa|msaa2|msaa4|msaa4fxaa   （不传 = 默认 FXAA：开 FXAA、关 MSAA）
##   --fog=none|far|full             （默认不传 = full，现状）
## 这两个开关只覆盖运行时属性，不改任何档位预设，回退就是不带参数。
## 2026-11-21 显存统一：默认 2x MSAA → FXAA，方向光阴影 4096 → 2048。
## 同机位 1600×900 森林实测：MSAA2+4096 texture 239.7 / video 290.4 MB、FPS 144；
## FXAA+2048 texture 159.5 / video 209.2 MB，FPS 164。合计省 80.2 MB 纹理，
## 边缘由 FXAA 兜底；需要更硬边缘用 `--aa=msaa2`，极致省显存用 `--aa=off`。
extends Node

signal quality_changed(tier: StringName)

## 每档要覆盖的 Environment 属性；键名按 Godot 4 的 Environment 属性名。
## high 故意是空字典：不打任何补丁 = 现状。
## 注意：只放"开关/步数/长度"这类与天气无关的量。雾密度由 day_night.gd 按天气逐帧写，
## 这里若写死密度会在切换天气/时段后被覆盖或被反覆盖，所以密度一律不碰。
## 数值依据 tools/perf_probe.tscn 的逐项关断实测（同机同温、1920x1080、无 vsync）：
##   关 SSIL +6.0% / 关 glow +3.9% / 关 SSR +3.5% / 关体积雾 +2.2% / 关 SSAO +1.4% / 关雾 +1.3%
const PRESETS := {
	&"high": {},
	&"mid": {
		"ssil_enabled": false,          # 屏幕空间间接光照：与 SSAO 叠加收益低，单项最贵
		"ssr_max_steps": 16,            # 反射步数 48 → 16
		"volumetric_fog_length": 40.0,  # 体积雾长度 90 → 40
	},
	&"low": {
		"ssil_enabled": false,
		"ssr_enabled": false,           # 关反射（水/金属会失去屏幕空间反射）
		# 体积雾开关不在这里写：见 VFOG —— 归 DayNight 合成，避免两个写入者互相覆盖
	},
}

## 体积雾开关（档位意图）。实际写入由 DayNight.set_quality_vfog() 完成。
const VFOG := {&"high": true, &"mid": true, &"low": false}

## Viewport.MSAA_* 的值：0=关 1=2x 2=4x 3=8x
## 实测（tools/perf_probe，1920x1080，同机同温）：开 2x MSAA → 71.33 → 62.63 fps（−12.2%）。
## 出厂画面本来就是 MSAA 关，所以三档一律保持 0；谁要开画质就显式改这里，别指望"降档"自动加抗锯齿。
## 2026-11-12 修正：此前 `apply()` 无条件把 vp.msaa_3d 写成 MSAA[tier]，
## 于是工程设置里的 msaa_3d=2（4x）永远被压成 0 —— 即"设了但没开"。
## 2026-11-21：默认改为 FXAA（0 MSAA），`apply()` 仍写档位基准 0，随后 `_apply_aa()`
## 写入显式 `_msaa_override`（2x/4x），避免两条路径互相覆盖。
const MSAA := {&"high": 0, &"mid": 0, &"low": 0}

## 抗锯齿模式（--aa=）：-1 = 不碰（工程设置为准）
const AA_UNTOUCHED := -1
const AA_OFF := 0
const AA_FXAA := 1
const AA_MSAA4 := 2
const AA_MSAA4_FXAA := 3
const AA_MSAA2 := 4

const TIER_ORDER: Array[StringName] = [&"high", &"mid", &"low"]

var tier: StringName = &"high"
var _env: Environment = null
# 2026-11-21 显存实测：FXAA 无 MSAA 多重采样缓冲，1600×900 下比 2x MSAA 再省 56.2 MB 纹理；
# 低多边形画面边缘由 FXAA 兜底，显式 --aa=msaa2 可回退到 2x MSAA。
var _aa_mode := AA_FXAA
var _fog_mode := -1
var _msaa_override := -1
var _res_scale := 1.0
# ---- 加载期特效关断（2026-11-18 区块加载提速单）----
# world_gen 在「有区块排队 / 正在建」时打开，队列空闲 2 s 后关闭。
# 只关全屏后处理开关（glow / SSAO / SSR），不动雾的密度/颜色；
# 体积雾的开关同样归 day_night 合成，这里只转达意图。
# 恢复时只还原本函数自己改过的属性，不重写整档预设。
var _load_boost := false
var _boost_saved := {}

func _ready() -> void:
	var we := get_parent().get_node_or_null("WorldEnvironment") as WorldEnvironment
	if we == null or we.environment == null:
		push_error("Quality：找不到 WorldEnvironment/Environment，画质档位不生效")
		set_process_unhandled_input(false)
		return
	_env = we.environment
	var want := tier
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--quality="):
			want = StringName(a.substr(10))
		elif a.begins_with("--aa="):
			match a.trim_prefix("--aa=").to_lower():
				"off": _aa_mode = AA_OFF
				"fxaa": _aa_mode = AA_FXAA
				"msaa2": _aa_mode = AA_MSAA2
				"msaa4": _aa_mode = AA_MSAA4
				"msaa4fxaa": _aa_mode = AA_MSAA4_FXAA
				_:
					push_error("Quality：未知 --aa=%s" % a)
		elif a.begins_with("--fog="):
			match a.trim_prefix("--fog=").to_lower():
				"none": _fog_mode = 0
				"far": _fog_mode = 2
				"full": _fog_mode = 1
				_:
					push_error("Quality：未知 --fog=%s" % a)
		elif a.begins_with("--res-scale="):
			_res_scale = clampf(a.trim_prefix("--res-scale=").to_float(), 1.0, 2.0)
	if not PRESETS.has(want):
		push_error("Quality：未知档位 '%s'（可选 %s），保持 high" % [want, TIER_ORDER])
		want = &"high"
	apply(want)
	_apply_aa()
	_apply_fog()

func apply(want: StringName) -> void:
	if _env == null:
		return
	var known := {}
	for p in _env.get_property_list():
		known[String(p["name"])] = true
	var applied: Array = []
	var skipped: Array = []
	for k in PRESETS.get(want, {}):
		if known.has(String(k)):
			_env.set(String(k), PRESETS[want][k])
			applied.append(k)
		else:
			skipped.append(k)
	var vp := get_viewport()
	if vp != null:
		# 表里写的是画面基准（high=0 = 出厂画面）。工程设置 msaa_3d=2 本来就被这张表压掉，
		# 这是既有设计、不是本轮的改动；本轮修的是「显式要求 4x 时也被压掉」的问题：
		# --aa=msaa4 会把 _msaa_override 设成 2，从而真正写进 Viewport。
		vp.msaa_3d = _msaa_override if _msaa_override >= 0 else int(MSAA.get(want, 0))
		vp.scaling_3d_scale = _res_scale
	# 加载期关断正在进行时切档：档位自己写过的属性（如 low 的 ssr_enabled）
	# 以档位为准，恢复时不要再用 boost 前的旧值盖回去。
	if _load_boost:
		for k in PRESETS.get(want, {}):
			_boost_saved.erase(k)
		_boost_mute()
	# 体积雾开关：交给 DayNight 合成（它是 volumetric_fog_* 的唯一写入者）。
	var dn := get_parent().get_node_or_null("DayNight")
	if dn != null and dn.has_method("set_quality_vfog"):
		dn.call("set_quality_vfog", bool(VFOG.get(want, true)))
	tier = want
	print("[quality] #%d tier=%s applied=%s" % [get_instance_id(), tier, applied])
	if OS.is_debug_build():
		print("[quality] caller=", get_stack())

## 抗锯齿：0 关 / 1 FXAA / 2 4x MSAA / 3 4x MSAA + FXAA / 4 2x MSAA。
## 注意 4x MSAA 必须写 Viewport（不是 Environment），且 FXAA 与 MSAA 是两条独立通道。
func set_aa(mode: int) -> void:
	_aa_mode = clampi(mode, 0, AA_MSAA2)
	_apply_aa()

func _apply_aa() -> void:
	if _aa_mode == AA_UNTOUCHED:
		return
	var vp := get_viewport()
	if vp == null:
		return
	var use_fxaa := _aa_mode == AA_FXAA or _aa_mode == AA_MSAA4_FXAA
	var use_msaa := _aa_mode == AA_MSAA4 or _aa_mode == AA_MSAA4_FXAA or _aa_mode == AA_MSAA2
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if use_fxaa else Viewport.SCREEN_SPACE_AA_DISABLED
	if _aa_mode == AA_MSAA2:
		_msaa_override = Viewport.MSAA_2X
	else:
		_msaa_override = Viewport.MSAA_4X if use_msaa else 0
	vp.msaa_3d = _msaa_override
	print("[quality] aa mode=%d fxaa=%s msaa=%d" % [_aa_mode, use_fxaa, vp.msaa_3d])

## 雾：0 全关 / 1 现状 / 2 只留 55 m 外（近中景零柔化）。
## 真正的写入在 day_night.gd（它逐帧写密度），这里只转交。
func set_fog(mode: int) -> void:
	_fog_mode = clampi(mode, 0, 2)
	_apply_fog()

func _apply_fog() -> void:
	if _fog_mode < 0:
		return
	var dn := get_parent().get_node_or_null("DayNight")
	if dn == null or not ("fog_mode" in dn):
		push_warning("Quality：找不到 DayNight.fog_mode，雾开关不生效")
		return
	dn.set("fog_mode", _fog_mode)
	dn.call("apply_now")
	print("[quality] fog mode=%d" % _fog_mode)

## 加载期临时关断全屏后处理（world_gen 在区块队列繁忙时调用）。
## 2026-12-08 缺陷 4：原来关 glow/SSAO/SSR + 体积雾，队列空闲 2 s 后一次性恢复，
## 画面会出现「整屏亮一档」的单帧台阶（glow 关→暗、SSAO 关→亮、体积雾关→亮）。
## 现在只关 SSR：反射只影响水面/金属像素，地面森林画面没有整屏亮度台阶；
## 帧预算的调节仍由 world_gen 的切片预算负责，不靠关后处理。
## 恢复时只写回本函数改过的属性，不重放任何档位预设。
const LOAD_BOOST_KEYS: Array[String] = ["ssr_enabled"]

func set_load_boost(on: bool) -> void:
	if _env == null or _load_boost == on:
		return
	_load_boost = on
	if on:
		_boost_saved.clear()
		for k in LOAD_BOOST_KEYS:
			if _env.get(k) != null:
				_boost_saved[k] = _env.get(k)
		_boost_mute()
	else:
		for k in _boost_saved:
			_env.set(String(k), _boost_saved[k])
		_boost_saved.clear()
	# 体积雾开关保持常开：开/关体积雾会直接改变整屏亮度（缺陷 4 的台阶来源之一）。
	print("[quality] load_boost=%s" % on)

func _boost_mute() -> void:
	for k in _boost_saved:
		_env.set(String(k), false)

func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed(&"toggle_quality"):
		return
	var i := TIER_ORDER.find(tier)
	apply(TIER_ORDER[(i + 1) % TIER_ORDER.size()])
	quality_changed.emit(tier)
