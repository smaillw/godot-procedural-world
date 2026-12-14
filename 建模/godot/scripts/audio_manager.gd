# -*- coding: utf-8 -*-
## 音效 / 环境风声 / 昼夜虫鸟 / 可选 BGM。
##
## 播放优先级（2026-11-27 接入音效试听包）：
##   · 先找 res://assets/audio/<id>.wav —— 22.05 kHz / mono / 16 bit，
##     由本文件的 render_sfx() 离线渲出，响度与程序合成版一一对应；
##   · 没有同名 wav（或导入未完成）时，回落到 SFX 表里的程序合成配方，
##     由 AudioStreamGenerator 每帧算 PCM。合成路径一条没删，既是兜底，
##     也保证「资源缺失也能出声」。
##
## 分层：
##   · voice 池（12 个）  —— 一次性音效，play() 取空闲的，满了抢最早的那个
##   · 常驻 voice ×2      —— 环境风声（跟着 day_night 的雨量变）与可选 BGM
##   · _Synth             —— 唯一的合成器：波形类型 + 包络 + 一阶 IIR 低通
##
## headless：没有真实音频驱动时 AudioStreamGenerator 可能拿不到 playback。
## 这时 voice 会连报几次 -1（1 帧的容忍，避免误判）后自停并发 no_playback，
## 本模块随即关掉环境音生成，绝不刷错误。wav 走普通 AudioStreamPlayer，不受此限。
extends Node

## 生成器采样率。22.05 kHz 足够表现噪声爆破与低音，又把每帧计算量压到一半
const MIX_RATE := 22050.0
## 生成器缓冲长度（秒）。0.25 s ≈ 5500 帧，60 fps 下约 15 帧余量，够抗一次卡顿
const BUFFER_LEN := 0.25
## voice 池大小。同屏最多十来个声音已经过载，再多也听不出来
const POOL_SIZE := 12
## 每次 tick 最多推入的帧数（防止一帧里把整个缓冲灌满，造成一次性卡顿）
const MAX_PUSH := 2048
## 拿不到 playback 时容忍的帧数：dummy 驱动下可能晚一两帧才就绪
const MISS_LIMIT := 4
## 全局响度。基线每条峰值只有 0.20~0.45（约 −13~−7 dBFS），一有风声就压住了，
## 整体听感"气虚"。×1.75 把打击类抬到 0.5~0.8，同时保持各条之间的相对关系不变。
const MASTER_GAIN := 1.75

## 音效试听包目录。每条 id 先找同名 wav，找不到再由 play() 回落到 SFX 配方。
const WAV_DIR := "res://assets/audio/"
## 循环素材。wav 是按 1 s 渲染的，导入默认不循环，加载时必须显式补 loop。
## 1.0 s 正好是 BGM 两条正弦（60 / 90 Hz）的整数周期，接缝处采样值为 0。
const LOOP_IDS := ["bgm", "wind", "rain", "fire_crackle"]
## 循环 wav 渲染时的基准增益（SFX 表 gain × MASTER_GAIN）。运行时把「目标增益」
## 换算成 volume_db 时要用它做分母，wav 与合成版的响度才一致。
const LOOP_BASE_GAIN := {
	"wind": 0.175, "rain": 0.175, "bgm": 0.28, "fire_crackle": 0.13125,
}

## 30 个音效的配方。type 决定波形族：
##   0 噪声爆破 / 1 音调滑落 / 2 低频轰鸣 / 3 脚步（= 爆破但更短更亮）
## 其余键：dur 时长、f0/f1 起止频率、cutoff 低通截止、gain 峰值、tau 衰减常数、
##         atk 起音、hp 高通混合（>0 时把低通前的信号掺回来，= "尖"）、notes 音符数
## 新增的三把旋钮（2026-11-27 音色轮）：
##   pink  噪声底色比例。0 = 纯白噪声（薄、有沙粒感），0.6 ≈ 实心。噪声源掺一路约 280 Hz
##         的极低通白噪，低频厚了、高频不增 —— 砍树/脚步/风从"塑料袋"变成"实打实"。
##   thump 低频三角冲击强度（tf 是基频）。打击类靠它落地，只有前 0.16 s 有效。
##   jit   每次播放的频率抖动（±比例）。同一动作连响十次不再是同一份波形。
##         UI 音一律不给 jit —— 界面反馈必须稳定，抖了就成"跑调"。
const SFX := {
	# ---- 噪声爆破类 ----
	"step_grass": {"type": 0, "dur": 0.13, "cutoff": 1900.0, "gain": 0.15, "tau": 0.035, "atk": 0.004, "pink": 0.55, "thump": 0.06, "tf": 95.0, "jit": 0.07},
	"step_wood":  {"type": 3, "dur": 0.10, "cutoff": 4200.0, "gain": 0.18, "tau": 0.028, "atk": 0.003, "pink": 0.35, "thump": 0.16, "tf": 130.0, "jit": 0.08},
	"harvest":    {"type": 0, "dur": 0.16, "cutoff": 1500.0, "gain": 0.22, "tau": 0.055, "pink": 0.42, "thump": 0.10, "tf": 110.0, "jit": 0.07},
	"pickup":     {"type": 0, "dur": 0.10, "cutoff": 3000.0, "gain": 0.24, "tau": 0.030, "pink": 0.22, "thump": 0.15, "tf": 150.0, "jit": 0.06},
	# 砍树：更低的截止 + 更长的尾巴 = 木头被劈开的闷响
	"chop":       {"type": 0, "dur": 0.34, "cutoff": 900.0,  "gain": 0.34, "tau": 0.090, "hp": 0.18, "pink": 0.55, "thump": 0.26, "tf": 85.0, "jit": 0.05},
	"build":      {"type": 0, "dur": 0.28, "cutoff": 1100.0, "gain": 0.30, "tau": 0.080, "pink": 0.50, "thump": 0.22, "tf": 95.0, "jit": 0.05},
	# 受伤：把低通前的白噪声按 hp 掺回来，得到"嘶"的尖锐感；底下再垫一层闷冲击
	"hurt":       {"type": 0, "dur": 0.22, "cutoff": 2200.0, "gain": 0.40, "tau": 0.060, "hp": 0.70, "pink": 0.30, "thump": 0.30, "tf": 70.0, "jit": 0.05},
	"death":      {"type": 0, "dur": 1.00, "cutoff": 700.0,  "gain": 0.32, "tau": 0.320, "hp": 0.22, "atk": 0.02, "pink": 0.45, "thump": 0.28, "tf": 55.0},
	# ---- 音调滑落类（正弦）----
	# eat / drink 原来是单条滑音，听着像电子琴。改 notes 2：两口 / 两口吞咽，
	# 各自带自己的起落，中间有 30 ms 的空隙。
	"eat":        {"type": 1, "dur": 0.20, "f0": 300.0, "f1": 190.0, "gain": 0.22, "tau": 0.045, "notes": 2, "jit": 0.09},
	"drink":      {"type": 1, "dur": 0.24, "f0": 250.0, "f1": 165.0, "gain": 0.22, "tau": 0.060, "notes": 2, "jit": 0.08},
	# 制作：两声上行三度（和任务完成同一个语法，但更短更"金属"）
	"craft":      {"type": 1, "dur": 0.30, "f0": 500.0, "f1": 720.0, "gain": 0.24, "tau": 0.090, "notes": 2},
	"ui_open":    {"type": 1, "dur": 0.10, "f0": 560.0, "f1": 900.0, "gain": 0.18, "tau": 0.040},
	"ui_close":   {"type": 1, "dur": 0.10, "f0": 900.0, "f1": 560.0, "gain": 0.18, "tau": 0.040},
	# 任务完成：C5 → E5 两个上行三度音（单个滑音听起来像 UI，两个音才像"达成"）
	"quest":      {"type": 1, "dur": 0.42, "f0": 523.25, "f1": 659.25, "gain": 0.26, "tau": 0.180, "notes": 2},
	# ---- 低频轰鸣类 ----
	"fire_light": {"type": 2, "shape": "noise", "dur": 0.90, "cutoff": 380.0, "gain": 0.21, "tau": 0.340, "atk": 0.13, "pink": 0.65},
	"wolf":       {"type": 2, "shape": "tri",   "dur": 0.80, "f0": 320.0, "f1": 180.0, "gain": 0.28, "tau": 0.260, "atk": 0.10, "pink": 0.35, "jit": 0.05},
	"deer":       {"type": 2, "shape": "chirp", "dur": 0.15, "f0": 1200.0, "f1": 900.0, "gain": 0.22, "tau": 0.045, "jit": 0.09},
	"boar":       {"type": 2, "shape": "saw",   "dur": 0.40, "f0": 110.0, "f1": 90.0, "gain": 0.30, "tau": 0.160, "atk": 0.02, "pink": 0.40, "jit": 0.06},
	# ---- 生物脚步 / 受击 / 特殊叫声 ----
	# 三种动物各配一套脚步：鹿是轻蹄（短、亮）、野猪是闷实的蹄子、狼介于两者。
	# 全用 step_grass 的话，玩家闭着眼分不出靠近的是鹿还是要撞人的野猪 ——
	# 而这三种动物的应对方式完全不同（站着看 / 让开 / 跑），脚步声是唯一的提前量。
	"deer_step":  {"type": 0, "dur": 0.10, "cutoff": 3800.0, "gain": 0.10, "tau": 0.026, "atk": 0.003, "pink": 0.30, "thump": 0.05, "tf": 160.0, "jit": 0.09},
	"boar_step":  {"type": 0, "dur": 0.14, "cutoff": 1400.0, "gain": 0.11, "tau": 0.042, "pink": 0.55, "thump": 0.14, "tf": 100.0, "jit": 0.09},
	"wolf_step":  {"type": 0, "dur": 0.12, "cutoff": 2800.0, "gain": 0.12, "tau": 0.032, "pink": 0.40, "thump": 0.09, "tf": 125.0, "jit": 0.09},
	# 受击：鹿是一声短促的"呃"（chirp 的窄频带像喉咙挤出来的），
	# 野猪用 saw 的粗糙感顶出低吼，狼用 tri 拖成哀鸣。
	# 三种音色差得够远，玩家不用看屏幕就知道打中了什么。
	"deer_hurt":  {"type": 2, "shape": "chirp", "dur": 0.18, "f0": 1500.0, "f1": 900.0, "gain": 0.26, "tau": 0.050, "jit": 0.08},
	"boar_hurt":  {"type": 2, "shape": "saw",   "dur": 0.28, "f0": 130.0, "f1": 88.0, "gain": 0.30, "tau": 0.140, "pink": 0.30, "jit": 0.07},
	"wolf_hurt":  {"type": 2, "shape": "tri",   "dur": 0.36, "f0": 380.0, "f1": 200.0, "gain": 0.30, "tau": 0.180, "jit": 0.06},
	# 野猪的哼气：cutoff 620 几乎把噪声压成纯"鼻息"；狼嚎的 atk 0.12s 是"吸口气再嚎"，
	# 起音太陡会像喇叭而不是喉咙。
	"boar_snort": {"type": 0, "dur": 0.25, "cutoff": 620.0, "gain": 0.14, "tau": 0.060, "pink": 0.60, "thump": 0.08, "tf": 80.0, "jit": 0.06},
	"wolf_howl":  {"type": 2, "shape": "tri",   "dur": 1.10, "f0": 420.0, "f1": 240.0, "gain": 0.26, "tau": 0.300, "atk": 0.12, "pink": 0.35, "jit": 0.05},
	# 环境素材（不是 play() 的 id，由 _process 自己排）
	"wind":       {"type": 5, "loop": true, "cutoff": 750.0, "gain": 0.10, "pink": 0.55},
	"rain":       {"type": 10, "loop": true, "cutoff": 3000.0, "gain": 0.10, "pink": 0.18},
	"bgm":        {"type": 6, "loop": true, "gain": 0.16},
	# ---- 地面材质脚步（2026-11-27 补全：world_gen.surface_at 的六个返回值一一对应）----
	# dirt 干土：比草地干、比沙子闷；moss 湿苔更低更软；sand 亮而散；snow 有"压"的延迟起音
	"step_dirt":  {"type": 0, "dur": 0.13, "cutoff": 1200.0, "gain": 0.15, "tau": 0.038, "pink": 0.62, "thump": 0.10, "tf": 105.0, "jit": 0.07},
	"step_moss":  {"type": 0, "dur": 0.14, "cutoff": 900.0,  "gain": 0.14, "tau": 0.055, "pink": 0.70, "atk": 0.010, "jit": 0.07},
	"step_sand":  {"type": 0, "dur": 0.16, "cutoff": 5200.0, "gain": 0.15, "tau": 0.050, "pink": 0.20, "jit": 0.09},
	"step_snow":  {"type": 0, "dur": 0.19, "cutoff": 2600.0, "gain": 0.17, "tau": 0.070, "pink": 0.45, "atk": 0.012, "jit": 0.08},
	# 涉水：低频"拔腿"+ 水面拍击。游泳时按步频触发
	"step_water": {"type": 0, "dur": 0.22, "cutoff": 700.0,  "gain": 0.16, "tau": 0.080, "pink": 0.35, "jit": 0.09},
	# 整个人砸进水里（落水 / 游泳切态）
	"splash":     {"type": 0, "dur": 0.55, "cutoff": 2600.0, "gain": 0.26, "tau": 0.180, "pink": 0.25, "atk": 0.030, "jit": 0.05},
	# 起跳 / 落地：起跳短而轻（脚离地把土带走），落地是 thump 最重的一条
	"jump":       {"type": 0, "dur": 0.10, "cutoff": 900.0,  "gain": 0.22, "tau": 0.040, "pink": 0.60, "thump": 0.14, "tf": 110.0, "jit": 0.06},
	"land":       {"type": 0, "dur": 0.26, "cutoff": 700.0,  "gain": 0.28, "tau": 0.085, "pink": 0.65, "thump": 0.30, "tf": 68.0, "atk": 0.008, "jit": 0.05},
	# 挥空：工具划空气。起音 55 ms 是"由远到近扫过来"，不是一下炸开
	"swing":      {"type": 0, "dur": 0.20, "cutoff": 3400.0, "gain": 0.20, "tau": 0.070, "pink": 0.10, "atk": 0.055, "jit": 0.08},
	# 换手：布料摩擦 + 一点金属磕碰（type 2 noise 带 0.25 Hz 起伏 = 两次轻碰）
	"equip":      {"type": 2, "shape": "noise", "dur": 0.16, "cutoff": 1600.0, "gain": 0.28, "tau": 0.050, "atk": 0.010, "pink": 0.30, "jit": 0.05},
	# 篝火在烧（loop，由 campfire 自己挂/摘，见 audio_manager.attach_fire）
	"fire_crackle": {"type": 9, "loop": true, "cutoff": 820.0, "gain": 0.075, "pink": 0.65},
	"bird":       {"type": 7, "dur": 0.36, "f0": 1900.0, "f1": 2500.0, "gain": 0.18, "tau": 0.040, "atk": 0.004, "jit": 0.12},
	"cricket":    {"type": 8, "dur": 1.20, "f0": 220.0, "gain": 0.17, "tau": 0.180, "atk": 0.12, "jit": 0.06},
}


# ============================================================ 合成器
## 一个 _Synth = 一条正在发声的声音。voice 只管推帧，波形/包络/滤波全在这里。
## 用 RefCounted 而不是 Node：它不参与场景树，也不吃 _process。
class _Synth extends RefCounted:
	## tick() 返回 -1 表示拿不到 playback，-2 表示这条声音已经彻底播完
	const NO_PLAYBACK := -1
	const FINISHED := -2

	var type := 0
	var dur := 0.2
	var f0 := 800.0
	var f1 := 400.0
	var cutoff := 2600.0
	var gain := 0.3
	var tau := 0.0          # 0 = 按 dur 推
	var atk := 0.006
	var hp := 0.0
	var notes := 1
	var shape := "noise"
	var loop := false
	var sr := 22050.0

	## 已推入的总帧数（自检脚本用）
	var pushed := 0

	var t := 0.0
	var phase := 0.0
	var phase2 := 0.0
	var lp := 0.0           # 一阶低通状态
	var lp2 := 0.0          # 二级串联（斜率更陡，雨声/风声更像）
	var lp3 := 0.0          # 高通参考支路（雨的嘶声）
	var gcur := 0.0         # 平滑后的实际增益（looping 声音改 gain 不爆音）
	var rain := 0.0         # 0..1，环境风声用
	var rng := RandomNumberGenerator.new()
	var _k := 0.2
	var _boost := 2.0
	var _finished := false
	var _tail := 0.0

	## 实际发声总长（秒）。dur 只是「门」，tau 长的声音要把衰减走完再停——
	## 否则 bark/howl 这类 tau > dur 的会在还剩 60% 振幅时被 8 ms 硬收，尾部"咔"一下。
	var total := 0.0
	## 频率抖动系数（同一音效重复播不再完全一样）。只抖 f0/f1，不抖 cutoff。
	var fm := 1.0
	## 噪声底色：0 = 纯白（薄、有沙粒），1 = 全用低频"体"。白噪 + 极低通白噪的混合，
	## 便宜（每样本 3 次运算）但听感差很多——砍树/脚步/风从"塑料袋"变成"实心"。
	var pink := 0.0
	## 低频冲击（三角波）。打击类加一点就有"落地感"：chop/build/hurt/death/pickup。
	var thump := 0.0
	var tf := 120.0
	var _pk := 0.0
	## 火堆的噼啪脉冲剩余量（0..1）与当次强度。type 9 专用。
	var _crack := 0.0
	var _crack_p := 1.0

	func _resolve_total() -> void:
		total = maxf(dur, atk + 4.0 * tau) if tau > 0.0 else dur

	## 噪声源。white 是 rng 的均匀白噪；pink>0 时掺一路极低通（约 280 Hz）的"体"。
	func _noise() -> float:
		var w := rng.randf() * 2.0 - 1.0
		if pink <= 0.0:
			return w
		_pk += (w - _pk) * 0.08
		return lerpf(w, _pk * 2.2, pink)

	func _init() -> void:
		rng.randomize()

	## 截止频率 → 两级低通系数，以及按系数反比的幅度补偿。
	## 低通会把噪声压成"糊"，幅度随 k 掉；按 k 反比补回来，这样改截止只改音色、
	## 不改响度（否则砍树调低截止就听不见了）。
	## 每帧算一次而不是每个采样算：环境音的截止是动态的，但一帧内不变。
	func _prep() -> void:
		_k = clampf(1.0 - exp(-TAU * clampf(cutoff, 40.0, 9000.0) / sr), 0.0005, 0.95)
		_boost = clampf(1.35 / sqrt(_k), 1.0, 6.0)

	## 离线渲染：不经过 AudioStreamGenerator，直接把一条声音算成 PCM。
	## 只给自检 / 试听脚本用，正式播放走 tick()。两条路共用 _prep() 与 _sample()，
	## 所以这里量出来的响度和频谱就是游戏里听到的那一条。
	## loop 素材（风 / BGM）没有 dur，按 1 s 渲染一段，够看频谱和起伏。
	func render(sr_in := 0.0) -> PackedFloat32Array:
		if sr_in > 0.0:
			sr = sr_in
		_prep()
		if total <= 0.0:
			_resolve_total()
		var span := total if not loop else 1.0
		var n: int = int(ceil((span + 0.02) * sr))
		var out := PackedFloat32Array()
		out.resize(n)
		t = 0.0
		phase = 0.0
		phase2 = 0.0
		lp = 0.0
		lp2 = 0.0
		lp3 = 0.0
		gcur = gain
		_finished = false
		for i in n:
			out[i] = clampf(_sample() * gcur * _env(), -0.95, 0.95)
			t += 1.0 / sr
		return out

	## 每帧入口。返回值：>=0 = 本次推入帧数；-1 = 没有 playback；-2 = 播完
	func tick(player, delta: float) -> int:
		if _finished:
			# 已经不再合成，但缓冲里还有声音：等它放完再让 voice 停，
			# 否则最后一击会被切掉尾巴（听感上像"卡了一下"）
			_tail -= delta
			return FINISHED if _tail <= 0.0 else 0
		var pb = player.get_stream_playback() if player.playing else null
		if pb == null:
			return NO_PLAYBACK
		var span := total if total > 0.0 else dur
		if not loop and t >= span:
			_finished = true
			_tail = BUFFER_LEN + 0.06
			return 0
		var avail: int = pb.get_frames_available()
		if avail <= 0:
			return 0
		var n: int = mini(avail, MAX_PUSH)
		# 截止频率 → 一阶 IIR 系数。每帧重算一次：环境音的截止是动态的
		_prep()
		if not loop:
			gcur = gain
		var buf := PackedVector2Array()
		buf.resize(n)
		var gk := 1.0 - exp(-1.0 / (0.35 * sr))   # 增益平滑（≈0.35 s 时间常数）
		for i in n:
			if loop:
				gcur += (gain - gcur) * gk
			var v := _sample() * gcur * _env()
			v = clampf(v, -0.95, 0.95)
			buf[i] = Vector2(v, v)
			t += 1.0 / sr
		pb.push_buffer(buf)
		pushed += n
		if not loop and t >= span:
			_finished = true
			_tail = BUFFER_LEN + 0.06
		return n

	## 包络：起音用 smoothstep（纯线性起音会有"咔"），之后指数衰减，尾部 8 ms 硬收。
	## 收尾按 total 算而不是 dur：tau 长的声音要在衰减落到 2% 之后才收。
	func _env() -> float:
		if loop:
			return 1.0
		var a := clampf(t / maxf(atk, 0.0005), 0.0, 1.0)
		a = a * a * (3.0 - 2.0 * a)
		var te := tau if tau > 0.0 else maxf(dur * 0.35, 0.02)
		var d := exp(-maxf(t - atk, 0.0) / te)
		var span := total if total > 0.0 else dur
		var rel := clampf((span - t) / 0.008, 0.0, 1.0)
		return a * d * rel

	func _sine(freq: float) -> float:
		phase += TAU * freq / sr
		if phase > TAU:
			phase -= TAU
		return sin(phase)

	func _sample() -> float:
		var u := clampf(t / maxf(dur, 0.0001), 0.0, 1.0)
		var f0m := f0 * fm
		var f1m := f1 * fm
		var x := 0.0
		match type:
			0, 3:
				# 噪声 → 两级低通。3（脚步）额外掺回一点原始噪声，脚跟落地的"脆"
				var nz := _noise()
				lp += (nz - lp) * _k
				lp2 += (lp - lp2) * _k
				x = lp2 * _boost
				if hp > 0.0:
					x = lerpf(x, nz - lp, hp)
				elif type == 3:
					x = lerpf(x, nz, 0.30)
			1:
				var f := f0m
				if notes >= 2:
					f = f0m if u < 0.5 else f1m
				else:
					f = lerpf(f0m, f1m, u)
				x = _sine(f)
				if notes >= 2:
					# 两个音各自做一个独立的起落，中间才有"两句"的停顿感
					var nu := fmod(u * 2.0, 1.0)
					x *= minf(nu / 0.10, 1.0) * (1.0 - smoothstep(0.70, 1.0, nu))
			2:
				match shape:
					"noise":
						# 篝火点燃：低通噪声 + 0.25 Hz 起伏（火不是白噪声，是"呼"）
						var nz2 := _noise()
						lp += (nz2 - lp) * _k
						lp2 += (lp - lp2) * _k
						x = lp2 * _boost * (0.62 + 0.38 * sin(TAU * 0.25 * t))
					"tri":
						# 狼嚎：320 → 180 → 320，三角波比正弦更"喉音"
						var ft := lerpf(f0m, f1m, sin(PI * u))
						phase += TAU * ft / sr
						if phase > TAU:
							phase -= TAU
						x = 4.0 * absf(phase / TAU - 0.5) - 1.0
					"chirp":
						x = _sine(lerpf(f0m, f1m, u))
					"saw":
						# 野猪：低频锯齿 + 噪声，粗糙感来源
						phase += TAU * lerpf(f0m, f1m, u) / sr
						if phase > TAU:
							phase -= TAU
						x = (2.0 * phase / TAU - 1.0) * 0.8 + _noise() * 0.28
			5:
				# 风：低频涌动 + 雨大时叠一条高通嘶声（听起来就是"下雨"而不是"刮风"）
				var nz3 := _noise()
				lp += (nz3 - lp) * _k
				lp2 += (lp - lp2) * _k
				var kh := clampf(_k * 5.0, 0.01, 0.95)
				lp3 += (nz3 - lp3) * kh
				var body := lp2 * _boost * (0.72 + 0.28 * sin(TAU * 0.11 * t + 1.7))
				x = body * (1.0 - 0.45 * rain) + lp3 * 2.2 * rain
			6:
				# BGM：60 Hz 持续音 + 90 Hz 五度，两条不同周期的缓慢起伏
				phase += TAU * 60.0 / sr
				if phase > TAU:
					phase -= TAU
				phase2 += TAU * 90.0 / sr
				if phase2 > TAU:
					phase2 -= TAU
				var la := 0.55 + 0.45 * sin(TAU * 0.050 * t)
				var lb := 0.45 + 0.55 * sin(TAU * 0.031 * t + 2.1)
				x = sin(phase) * la + sin(phase2) * lb * 0.6
			7:
				# 鸟：每 115 ms 一声短啾，交替两个音高，听起来像两只鸟
				var seg := 0.115
				var idx := int(t / seg)
				var lt := t - float(idx) * seg
				if lt < 0.07:
					var cu := lt / 0.07
					var fb := lerpf(f0m * (1.0 + 0.18 * float(idx % 2)), f1m, cu)
					x = _sine(fb) * sin(PI * cu)
			8:
				# 虫：220 Hz 正弦 + 6 Hz 门控颤音，"滴滴滴"的颗粒感
				x = _sine(f0m) * pow(maxf(0.0, sin(TAU * 6.0 * t)), 0.6)
			9:
				# 篝火持续燃烧（loop）：中低通噪声当"呼"，再叠随机噼啪。
				# 纯噪声是风机，纯噼啪是爆豆；两者叠起来才是"一堆木头在烧"。
				var nz4 := _noise()
				lp += (nz4 - lp) * _k
				lp2 += (lp - lp2) * _k
				var body2 := lp2 * _boost * (0.62 + 0.38 * sin(TAU * 0.17 * t + 0.6))
				if _crack <= 0.0 and rng.randf() < 0.006:
					_crack = 1.0
					_crack_p = rng.randf_range(0.55, 1.0)
				if _crack > 0.0:
					_crack = maxf(0.0, _crack - 1.0 / (sr * 0.012))
				body2 += (nz4 - lp) * _crack * _crack_p * 0.55
				x = body2
			10:
				# 雨（loop）：高通嘶声为主 + 一层低频滚动。
				# 只做低通噪声会像"远处的风"，只做高通会像"电视雪花"；两条叠起来才是雨。
				var nz5 := _noise()
				lp += (nz5 - lp) * _k
				lp2 += (lp - lp2) * _k
				var kh2 := clampf(_k * 4.0, 0.02, 0.95)
				lp3 += (nz5 - lp3) * kh2
				x = (nz5 - lp3) * 1.8 + lp2 * _boost * 0.35
		# 低频冲击：打击类才有，加在末尾，所有波形族共用
		if thump > 0.0 and t < 0.16:
			var tu := t / 0.16
			var ph := fmod(t * tf * fm, 1.0)
			x += (4.0 * absf(ph - 0.5) - 1.0) * thump * (1.0 - tu) * (1.0 - tu)
		return x


# ============================================================ voice
## 池内 voice（普通 2D）。合成逻辑全在 _Synth，这里只有「每帧推帧 + 播完收尾」。
## 3D 版是同一份代码的复制：GDScript 内部类不能同时继承 AudioStreamPlayer 与
## AudioStreamPlayer3D，而为这十几行引入第二层继承不值得。
class _SfxVoice extends AudioStreamPlayer:
	signal no_playback

	var synth = null
	var pushed := 0
	## 是否正被占用。wav 一次性音效不经过 synth，不能用 synth == null 判空闲。
	var busy := false
	var _miss := 0

	func _ready() -> void:
		set_process(false)

	func begin(s, vol_db: float) -> void:
		synth = s
		busy = true
		_miss = 0
		if stream == null:
			var gen := AudioStreamGenerator.new()
			gen.mix_rate = MIX_RATE
			gen.buffer_length = BUFFER_LEN
			stream = gen
		volume_db = vol_db
		pushed = 0
		play()
		set_process(true)

	## 播一段现成的 wav。不启用 _process（没有 synth 要推帧），
	## 播完靠 finished 信号把 busy 放掉。
	func begin_stream(st: AudioStream, vol_db: float) -> void:
		synth = null
		busy = true
		_miss = 0
		stream = st
		volume_db = vol_db
		play()
		set_process(false)
		if not finished.is_connected(_on_finished):
			finished.connect(_on_finished)

	func _on_finished() -> void:
		busy = false
		stream = null

	func stop_voice() -> void:
		synth = null
		busy = false
		stop()
		# 必须把 stream 摘掉：AudioStreamPlayer 在 stream 仍挂着的期间会一直持有
		# AudioStreamGeneratorPlayback 句柄，退出时它在 ObjectDB 里就变成
		# "leaked instance"（实测仅 stop() 不足以释放）。begin() 里检测到
		# stream == null 会重建 generator，所以置空是安全且自洽的。
		stream = null
		set_process(false)

	func _process(delta: float) -> void:
		if synth == null:
			set_process(false)
			return
		var r: int = synth.tick(self, delta)
		if r >= 0:
			pushed += r
			_miss = 0
		elif r == -1:
			# dummy 驱动下 playback 可能晚一两帧才出现，别一刀切
			_miss += 1
			if _miss >= MISS_LIMIT:
				no_playback.emit()
				stop_voice()
		else:
			stop_voice()


## 池内 voice（3D 定位）。逻辑与 _SfxVoice 完全一致，只换基类。
class _SfxVoice3D extends AudioStreamPlayer3D:
	signal no_playback

	var synth = null
	var pushed := 0
	## 是否正被占用。wav 一次性音效不经过 synth，不能用 synth == null 判空闲。
	var busy := false
	var _miss := 0

	func _ready() -> void:
		set_process(false)

	func begin(s, vol_db: float) -> void:
		synth = s
		busy = true
		_miss = 0
		if stream == null:
			var gen := AudioStreamGenerator.new()
			gen.mix_rate = MIX_RATE
			gen.buffer_length = BUFFER_LEN
			stream = gen
		volume_db = vol_db
		pushed = 0
		play()
		set_process(true)

	## 播一段现成的 wav。3D 定位由调用方先摆好 global_position。
	func begin_stream(st: AudioStream, vol_db: float) -> void:
		synth = null
		busy = true
		_miss = 0
		stream = st
		volume_db = vol_db
		play()
		set_process(false)
		if not finished.is_connected(_on_finished):
			finished.connect(_on_finished)

	func _on_finished() -> void:
		busy = false
		stream = null

	func stop_voice() -> void:
		synth = null
		busy = false
		stop()
		# 必须把 stream 摘掉：AudioStreamPlayer 在 stream 仍挂着的期间会一直持有
		# AudioStreamGeneratorPlayback 句柄，退出时它在 ObjectDB 里就变成
		# "leaked instance"（实测仅 stop() 不足以释放）。begin() 里检测到
		# stream == null 会重建 generator，所以置空是安全且自洽的。
		stream = null
		set_process(false)

	func _process(delta: float) -> void:
		if synth == null:
			set_process(false)
			return
		var r: int = synth.tick(self, delta)
		if r >= 0:
			pushed += r
			_miss = 0
		elif r == -1:
			# dummy 音频驱动下 playback 可能晚一两帧才出现，别一刀切
			_miss += 1
			if _miss >= MISS_LIMIT:
				no_playback.emit()
				stop_voice()
		else:
			stop_voice()


# ============================================================ 管理器
## 池：每条 = {"p2d": voice|null, "p3d": voice|null, "started": float}
var _pool: Array = []
## 常驻环境声
var _wind: _Synth = null
var _wind_voice: _SfxVoice = null
var _bgm: _Synth = null
var _bgm_voice: _SfxVoice = null
var _music_on := false
var _music_off_t := 0.0
## 雨（loop，2D 铺满）：跟 day_night 的 rain_intensity 走
var _rain: _Synth = null
var _rain_voice: _SfxVoice = null
## 篝火在烧（loop，3D 定位）：同一时刻只跟最近点着的那堆
var _fire: _Synth = null
var _fire_voice: _SfxVoice3D = null
var _fire_off_t := 0.0

## id → AudioStreamWAV。懒加载：没有同名资源的 id 记 null，下次直接回落合成。
var _wav_cache: Dictionary = {}
## wav 版常驻声。非 null 时优先于上面的 _Synth 版本（同一时刻只响一条）。
var _wind_stream: AudioStreamPlayer = null
var _rain_stream: AudioStreamPlayer = null
var _bgm_stream: AudioStreamPlayer = null
var _fire_stream: AudioStreamPlayer3D = null
## wav 版 BGM / 篝火的淡入淡出目标（dB）。用 lerp 逼近，硬切会"啪"一声。
var _bgm_stream_target := -80.0
var _fire_stream_target := -80.0

## 昼夜系统（可能晚于本节点就绪，所以懒查找）
var _dn: Node = null
var _dn_retry := 0.0
var _amb_timer := 5.0
var _rng := RandomNumberGenerator.new()
## 没有音频驱动（headless）时置真：不再自动生成环境音，play() 仍然安全
var _no_playback := false
var _warned := false
## 池是否已建。_ready() 正常会被调用，但如果本节点是在 root 尚未就绪时被 add_child
## （例如 --script 验证脚本的 _initialize 里），_ready 不会触发；所以再兜一层懒初始化，
## 保证 play() 任何时刻都不会撞上空池。
var _built := false


func _ready() -> void:
	add_to_group(&"audio")
	_ensure_built()
	# 试听包接上以后，进世界就有 BGM；没有 wav 的环境保持原来的「默认关」。
	if _wav("bgm") != null:
		set_music(true)

func _ensure_built() -> void:
	if _built:
		return
	_built = true
	_rng.randomize()
	# 2D voice 便宜，先全建好；3D voice 按需创建（多数音效是 UI/采集，不需要定位）
	for i in POOL_SIZE:
		var v := _SfxVoice.new()
		v.name = "Sfx2D_%d" % i
		v.no_playback.connect(_on_no_playback)
		add_child(v)
		_pool.append({"p2d": v, "p3d": null, "started": 0.0})
	_build_ambient()


# ---------------------------------------------------------------- 对外接口（契约 §6）
## 播放一个音效。pos 非零时走 3D（生物/篝火），否则走 2D（UI/玩家动作）。
func play(id: String, pos: Vector3 = Vector3.ZERO, vol_db: float = 0.0) -> void:
	_ensure_built()
	if not is_inside_tree():
		# 不在场景树上时 play() 会打 "Playback can only happen when a node is inside
		# the scene tree" 引擎错误。契约 §1 要求缺失时静默降级，所以这里直接吞掉。
		_warn_once("audio：节点不在场景树中，play() 被忽略")
		return
	if not SFX.has(id):
		_warn_once("audio：未知音效 id '%s'" % id)
		return
	var recipe: Dictionary = SFX[id]
	if bool(recipe.get("loop", false)):
		return   # 环境素材不对外暴露
	var three_d := pos != Vector3.ZERO
	var v := _take_voice(three_d)
	if v == null:
		return
	if three_d:
		_setup_3d(v as AudioStreamPlayer3D, pos)
	# 试听包里有同名 wav 就放 wav，没有才现算（兜底路径与旧版完全一致）
	var st := _wav(id)
	if st != null:
		v.begin_stream(st, vol_db)
	else:
		v.begin(_make_synth(recipe), vol_db)


## 3D 声音的空间参数。8 m 为单位距离、45 m 截止：全图生物同时叫时不会糊成一片。
func _setup_3d(v3: AudioStreamPlayer3D, pos: Vector3) -> void:
	v3.unit_size = 8.0
	v3.max_distance = 45.0
	v3.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	v3.global_position = pos


## 取某条 id 的 wav。没有资源 / 导入未完成 / 类型不对都返回 null，调用方回落到合成。
## 循环素材在这里补 loop：文件本身没有 loop 标记，不设的话 1 s 就断。
func _wav(id: String) -> AudioStreamWAV:
	if _wav_cache.has(id):
		return _wav_cache[id]
	var st: AudioStreamWAV = null
	var path := WAV_DIR + id + ".wav"
	if ResourceLoader.exists(path):
		st = load(path) as AudioStreamWAV
		if st != null and LOOP_IDS.has(id):
			# 渲染时多带了 0.02 s 尾巴，循环只取前 1 s，接缝才落在整数周期上
			st.loop_begin = 0
			st.loop_end = int(1.0 * float(st.mix_rate))
			st.loop_mode = AudioStreamWAV.LOOP_FORWARD
	_wav_cache[id] = st
	return st


## 把「目标增益」换算成 wav 循环声的 volume_db。
## wav 是按 SFX 表的基准增益渲的，所以相对基准的 dB 差就是运行时该补的量；
## voice_db 是合成路径上挂在 player 上的那个固定偏移。
func _loop_db(id: String, voice_db: float, target_gain: float) -> float:
	return voice_db + linear_to_db(target_gain / float(LOOP_BASE_GAIN[id]))


## 建一条 wav 循环声并立刻开播（音量先压到 -80，由 _process 推上来）。
func _make_loop_player(n: String, st: AudioStream) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.name = n
	p.stream = st
	p.volume_db = -80.0
	add_child(p)
	p.play()
	return p


## 开关 BGM（没有 wav 时默认关：持续低音会吵，尤其戴耳机）
func set_music(on: bool) -> void:
	_ensure_built()
	if not is_inside_tree():
		_warn_once("audio：节点不在场景树中，set_music() 被忽略")
		return
	if on == _music_on:
		return
	_music_on = on
	if on:
		var bw := _wav("bgm")
		if bw != null:
			if _bgm_stream == null:
				_bgm_stream = _make_loop_player("BgmWav", bw)
			_bgm_stream_target = -12.0
			if not _bgm_stream.playing:
				_bgm_stream.play()
			return
		if _bgm == null:
			_bgm = _make_synth(SFX["bgm"])
			_bgm.gain = 0.16 * MASTER_GAIN
		if _bgm_voice == null:
			_bgm_voice = _SfxVoice.new()
			_bgm_voice.name = "Bgm"
			_bgm_voice.no_playback.connect(_on_no_playback)
			add_child(_bgm_voice)
		_bgm_voice.begin(_bgm, -12.0)
	else:
		# 不硬切：让音量掉下去再停，否则低频一断像"掉了电"
		if _bgm_stream != null:
			_bgm_stream_target = -80.0
		if _bgm != null:
			_bgm.gain = 0.0
		_music_off_t = 1.2


# ---------------------------------------------------------------- 池
## 退出/换场景时把还在响的 voice 全部停掉。
## 为什么必须做：Godot 会为正在播放的 AudioStreamPlayer 持有一个
## AudioStreamGeneratorPlayback 句柄，节点被销毁而不 stop() 时该句柄在
## ObjectDB 里留成 "leaked instance"，退出时报 WARNING 并可能拖住音频线程。
func _exit_tree() -> void:
	_halt_all()

func _halt_all() -> void:
	for slot in _pool:
		for k in ["p2d", "p3d"]:
			var v = slot.get(k)
			if v != null:
				v.stop_voice()
	if _wind_voice != null:
		_wind_voice.stop_voice()
	if _rain_voice != null:
		_rain_voice.stop_voice()
	if _fire_voice != null:
		_fire_voice.stop_voice()
	if _bgm_voice != null:
		_bgm_voice.stop_voice()
	# wav 常驻声直接 stop 即可（没有 generator 句柄要释放）；
	# 顺手摘掉 stream，退出时资源引用不残留
	for p in [_wind_stream, _rain_stream, _bgm_stream, _fire_stream]:
		if p != null:
			p.stop()
			p.stream = null


func _take_voice(three_d: bool) -> Node:
	var oldest_i := 0
	var oldest_t := INF
	for i in _pool.size():
		var slot: Dictionary = _pool[i]
		var key := "p3d" if three_d else "p2d"
		if slot[key] == null:
			slot[key] = _make_voice(three_d, i)
		var v = slot[key]
		if not v.busy:
			slot["started"] = _now()
			return v
		if float(slot["started"]) < oldest_t:
			oldest_t = float(slot["started"])
			oldest_i = i
	# 满了：抢最早的那个（哪怕它还在响，也比重叠 20 个声音好）
	var s: Dictionary = _pool[oldest_i]
	var vk := "p3d" if three_d else "p2d"
	if s[vk] == null:
		s[vk] = _make_voice(three_d, oldest_i)
	# 同一条声音的两种 voice 都要停：否则抢了 2D 槽而 3D 那边还在响
	for k in ["p2d", "p3d"]:
		if s[k] != null and s[k].busy:
			s[k].stop_voice()
	s["started"] = _now()
	return s[vk]

func _make_voice(three_d: bool, idx: int) -> Node:
	if three_d:
		var v := _SfxVoice3D.new()
		v.name = "Sfx3D_%d" % idx
		v.no_playback.connect(_on_no_playback)
		add_child(v)
		return v
	var v2 := _SfxVoice.new()
	v2.name = "Sfx2D_%d" % idx
	v2.no_playback.connect(_on_no_playback)
	add_child(v2)
	return v2

func _now() -> float:
	return float(Time.get_ticks_msec()) * 0.001

func _make_synth(recipe: Dictionary) -> _Synth:
	var s := _Synth.new()
	s.type = int(recipe.get("type", 0))
	s.dur = float(recipe.get("dur", 0.2))
	s.f0 = float(recipe.get("f0", 800.0))
	s.f1 = float(recipe.get("f1", 400.0))
	s.cutoff = float(recipe.get("cutoff", 2600.0))
	s.gain = float(recipe.get("gain", 0.3)) * MASTER_GAIN
	s.tau = float(recipe.get("tau", 0.0))
	s.atk = float(recipe.get("atk", 0.006))
	s.hp = float(recipe.get("hp", 0.0))
	s.notes = int(recipe.get("notes", 1))
	s.shape = String(recipe.get("shape", "noise"))
	s.loop = bool(recipe.get("loop", false))
	s.pink = float(recipe.get("pink", 0.0))
	s.thump = float(recipe.get("thump", 0.0))
	s.tf = float(recipe.get("tf", 120.0))
	# 波形确定性：同一份 recipe 每次渲出来的噪声是同一段。原来 rng 不设种子，
	# 同一条 step_grass 两次渲染峰值能差 2 倍，调增益全是碰运气（这一点吃过亏）。
	s.rng.seed = hash(recipe)
	# 频率抖动：同一个音效连响三次不再是同一份波形。UI 音给了 jit 也不抖（见 recipe 注释）。
	# 抖动走全局 _rng，不受上面的定种影响，否则 jit 会跟着一起定死、失去意义。
	var jit := float(recipe.get("jit", 0.0))
	if jit > 0.0:
		s.fm = 1.0 + _rng.randf_range(-jit, jit)
	else:
		s.fm = 1.0
	s.sr = MIX_RATE
	s._resolve_total()
	return s


# ---------------------------------------------------------------- 离线渲染（试听 / 自检）
## 把一条音效渲成 PCM。正式逻辑不调；`tools_scratch/_dump_sfx.gd` 用它导出 wav 试听，
## 和游戏内播放走同一套 _prep() / _sample() / _env()，量出来的东西可以互相对照。
func render_sfx(id: String, sr := MIX_RATE) -> PackedFloat32Array:
	if not SFX.has(id):
		return PackedFloat32Array()
	var s := _make_synth(SFX[id])
	return s.render(sr)

# ---------------------------------------------------------------- 环境音 / BGM
## 风 / 雨：有 wav 就用 wav 循环，音量仍由 _process 按雨量推；没有才建合成 voice。
func _build_ambient() -> void:
	var wind_wav := _wav("wind")
	if wind_wav != null:
		_wind_stream = _make_loop_player("WindWav", wind_wav)
	else:
		_wind = _make_synth(SFX["wind"])
		_wind.gain = 0.0
		_wind.cutoff = 700.0
		_wind_voice = _SfxVoice.new()
		_wind_voice.name = "Wind"
		_wind_voice.no_playback.connect(_on_no_playback)
		add_child(_wind_voice)
		_wind_voice.begin(_wind, -8.0)

	# 雨：从一开始就挂着，音量由 _process 按雨量推。常驻不按需起，是因为
	# AudioStreamGenerator 停下再起至少要 0.25 s 缓冲才出声，雨说来就来的那一下
	# 会被吃得干干净净；wav 循环同理，提前挂好只调音量最稳。
	var rain_wav := _wav("rain")
	if rain_wav != null:
		_rain_stream = _make_loop_player("RainWav", rain_wav)
	else:
		_rain = _make_synth(SFX["rain"])
		_rain.gain = 0.0
		_rain_voice = _SfxVoice.new()
		_rain_voice.name = "Rain"
		_rain_voice.no_playback.connect(_on_no_playback)
		add_child(_rain_voice)
		_rain_voice.begin(_rain, -10.0)

## 某堆篝火点着了：把火声挪到这堆上。同一时刻只跟一堆 ——
## 三条 fire loop 同时响，成本翻三倍而听感只是"更吵"。
func fire_on(pos: Vector3) -> void:
	_ensure_built()
	if not is_inside_tree():
		return
	# 有 wav 就只维护一条常驻 3D 循环，靠音量淡入淡出；
	# 没有 wav 才走原来的合成路径（那才依赖 generator，要看 _no_playback）。
	var fw := _wav("fire_crackle")
	if fw != null:
		if _fire_stream == null:
			_fire_stream = AudioStreamPlayer3D.new()
			_fire_stream.name = "FireWav"
			_fire_stream.stream = fw
			_fire_stream.volume_db = -80.0
			_fire_stream.unit_size = 4.0
			_fire_stream.max_distance = 28.0
			_fire_stream.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
			add_child(_fire_stream)
		_fire_off_t = 0.0
		_fire_stream_target = -4.0
		_fire_stream.global_position = pos
		if not _fire_stream.playing:
			_fire_stream.play()
		return
	if _no_playback:
		return
	if _fire == null:
		_fire = _make_synth(SFX["fire_crackle"])
	_fire.gain = 0.075 * MASTER_GAIN
	if _fire_voice == null:
		_fire_voice = _SfxVoice3D.new()
		_fire_voice.name = "Fire"
		_fire_voice.no_playback.connect(_on_no_playback)
		add_child(_fire_voice)
		_fire_voice.unit_size = 4.0
		_fire_voice.max_distance = 28.0
	_fire_off_t = 0.0
	_fire_voice.global_position = pos
	if _fire_voice.synth == null:
		_fire_voice.begin(_fire, -4.0)


## 火全灭了（或玩家离开）：音量掉到 0 再停，硬切会"啪"一声。
func fire_off() -> void:
	if _fire_stream != null:
		_fire_stream_target = -80.0
		_fire_off_t = 0.9
	if _fire == null or _fire_voice == null:
		return
	_fire.gain = 0.0
	_fire_off_t = 0.9

func _on_no_playback() -> void:
	# headless 或没有音频设备：静默降级，日志只出一次
	if _no_playback:
		return
	_no_playback = true
	_warn_once("audio：拿不到 AudioStreamGeneratorPlayback（多半是 headless 无音频驱动），环境音停用")


func _process(delta: float) -> void:
	_resolve_day_night(delta)
	var rain := 0.0
	if _dn != null and _dn.has_method("rain_intensity"):
		rain = clampf(float(_dn.call("rain_intensity")), 0.0, 1.0)

	# wav BGM：音量向目标 dB 靠，关断时等掉到 -60 以下再停（避免"掉电"感）
	if _bgm_stream != null:
		_bgm_stream.volume_db = lerpf(_bgm_stream.volume_db, _bgm_stream_target, _fade_k(delta))
		if not _music_on and _music_off_t > 0.0:
			_music_off_t -= delta
			if _music_off_t <= 0.0 and _bgm_stream.volume_db < -60.0:
				_bgm_stream.stop()
	# 旧路径：合成 BGM 等增益掉下去再停 voice
	elif not _music_on and _music_off_t > 0.0:
		_music_off_t -= delta
		if _music_off_t <= 0.0 and _bgm_voice != null and _bgm_voice.synth != null:
			_bgm_voice.stop_voice()

	# 环境风声：雨越大越响、截止越高（高通嘶声由 _Synth 按 rain 混合）
	if _wind_stream != null:
		_wind_stream.volume_db = _loop_db("wind", -8.0, (0.055 + 0.10 * rain) * MASTER_GAIN)
	elif _wind != null and _wind_voice != null and _wind_voice.synth != null:
		_wind.rain = rain
		_wind.gain = (0.055 + 0.10 * rain) * MASTER_GAIN
		_wind.cutoff = 700.0 + 1500.0 * rain

	# 雨：小雨是"沙沙"，大雨是"哗"——增益与截止同时抬，不是单纯放大
	if _rain_stream != null:
		_rain_stream.volume_db = _loop_db("rain", -10.0, (0.028 + 0.085 * rain) * MASTER_GAIN)
	elif _rain != null and _rain_voice != null and _rain_voice.synth != null:
		_rain.gain = (0.028 + 0.085 * rain) * MASTER_GAIN
		_rain.cutoff = 2600.0 + 2200.0 * rain

	# 火熄：wav 版把音量推下去再停；合成版等缓冲放完再停
	if _fire_stream != null:
		_fire_stream.volume_db = lerpf(_fire_stream.volume_db, _fire_stream_target, _fade_k(delta))
		if _fire_off_t > 0.0:
			_fire_off_t -= delta
			if _fire_off_t <= 0.0 and _fire_stream.volume_db < -60.0:
				_fire_stream.stop()
	elif _fire_off_t > 0.0:
		_fire_off_t -= delta
		if _fire_off_t <= 0.0 and _fire_voice != null and _fire_voice.synth != null:
			_fire_voice.stop_voice()

	# 昼夜虫鸟：4~9 s 随机一次。没有音频驱动时不排，免得空转
	if _no_playback:
		return
	_amb_timer -= delta
	if _amb_timer > 0.0:
		return
	_amb_timer = _rng.randf_range(4.0, 9.0)
	_ambient_creature()


## 淡入淡出的收敛系数。时间常数 0.25 s，1.2 s 能走完 99%。
func _fade_k(delta: float) -> float:
	return clampf(1.0 - exp(-4.0 * delta), 0.0, 1.0)

func _ambient_creature() -> void:
	var is_day := true
	if _dn != null:
		var tt := float(_dn.get("t"))
		is_day = tt >= 0.25 and tt < 0.75
	var id := "bird" if is_day else "cricket"
	var vol := -9.0 if is_day else -12.0
	var v := _take_voice(false)
	if v == null:
		return
	var st := _wav(id)
	if st != null:
		v.begin_stream(st, vol)
	else:
		v.begin(_make_synth(SFX[id]), vol)

func _resolve_day_night(delta: float) -> void:
	_dn_retry -= delta
	if _dn != null and is_instance_valid(_dn) and _dn.is_inside_tree():
		return
	if _dn_retry > 0.0:
		return
	_dn_retry = 1.0
	var n := get_tree().get_first_node_in_group(&"day_night")
	# 契约 §1：只在拿到节点时用，缺了就是没有昼夜，虫鸟按白天处理
	_dn = n

func _warn_once(msg: String) -> void:
	if _warned:
		return
	_warned = true
	push_warning(msg)


# ---------------------------------------------------------------- 自检（无头验证脚本用）
## 返回池状态，用来确认「play() 之后确实有 voice 在推帧」。
## 正式逻辑不读它；只在 verify_audio_save.gd 里用。
func stats() -> Dictionary:
	var busy := 0
	var frames := 0
	var pb_ok := false
	for i in _pool.size():
		var slot: Dictionary = _pool[i]
		for k in ["p2d", "p3d"]:
			var v = slot[k]
			if v == null:
				continue
			if v.busy:
				busy += 1
			frames += int(v.pushed)
			# 没在播的 player 调 get_stream_playback() 会打 "Player is inactive" 错误，
			# 所以先看 playing 再问 —— 自检工具不该污染日志
			if v.playing and v.get_stream_playback() != null:
				pb_ok = true
	if _wind_voice != null:
		frames += int(_wind_voice.pushed)
		if _wind_voice.playing and _wind_voice.get_stream_playback() != null:
			pb_ok = true
	return {"busy": busy, "frames": frames, "playback": pb_ok, "no_playback": _no_playback}
