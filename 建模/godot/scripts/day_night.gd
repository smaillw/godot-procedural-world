# 昼夜循环 + 天气系统。
# t ∈ [0,1)：0.25 黎明 / 0.50 正午 / 0.75 黄昏 / 0.00 午夜。
# 截图固定：-- --time=0.72 --weather=rain；否则时间自动流逝、天气随机轮换。
#
# ---- Environment 参数所有权（2026-11-13 收敛，唯一真源）----
# 一条属性只允许一个「运行时写入者」，否则先后顺序决定画面、调参互相抵消：
#   本脚本        ：时间/天气驱动的全部量 —— ambient_light_color/energy、fog_light_color、
#                   fog_density、fog_sky_affect、fog_mode/begin/end/curve、fog_aerial_perspective、
#                   fog_enabled（fog_mode 0/2 与从关恢复时）、
#                   volumetric_fog_density/albedo/enabled（enabled = fog_mode 与 q_vfog 的合成）、
#                   天空 uniform、Sun 颜色/能量/角度。
#   quality.gd    ：纯画质开关 —— ssao/ssil/ssr/glow 等静态项、volumetric_fog_length；
#                   体积雾的开关意图走 set_quality_vfog()，不直接写 Environment。
#   world.tscn    ：编辑器预览基线。上面这些动态量在首帧之前就会被 _ready() 里的 _apply() 覆盖，
#                   所以 tscn 里的雾/环境数值不会进入实机画面（静态项如 ssao/ssr/glow 除外）。
# 例外：perf_probe 的 --off=fog/volumetric_fog 在场景就绪后一次性写 Environment，
# 本脚本用 _fog_dirty 机制避免把它们重新打开（见 fog_mode==1 分支）。
extends Node

const DAY_LENGTH := 720.0   # 一昼夜现实秒数（v2 修正 C：240 s = 只够走 720 m，三个来回就天黑）

# ---- 季节（2026-11-02）----
# 一年 = DAYS_PER_YEAR 个游戏日，四季均分。
# 默认 24 天一年、6 天一季度：一天 720 秒 = 12 分钟真实时间，
# 一季约 72 分钟、一年约 4.8 小时 —— 够长到有季节感，
# 又不至于玩两小时看不到变化。想全程看完四季可调小。
const DAYS_PER_YEAR := 24.0
const SEASON_DURATION_DAYS := 6.0

# 关键帧：t, sun色, sun能量, 天顶, 地平线, 环境色, 环境能量, 雾色, 体积雾反照率
# 2026-11-18 夜间可读性：原夜景（sun 0.22 / 环境 0.24）在实机上只剩描边墨线、
# 模型表面读作纯黑。夜间直射（月光）抬到 0.46、环境能量抬到 0.35 左右，
# 环境色同时提亮并保持偏蓝，保证背光面是「暗蓝」而不是「死黑」。
# 黄昏 0.75 的环境能量仍是 0.36，高于夜间，所以入夜后不会出现越夜越亮。
const KEYS := [
	[0.00, Color(0.50, 0.60, 0.90), 0.54, Color(0.030, 0.045, 0.100), Color(0.07, 0.10, 0.19), Color(0.18, 0.23, 0.36), 0.42, Color(0.09, 0.115, 0.19), Color(0.40, 0.45, 0.60)],
	[0.20, Color(0.50, 0.60, 0.90), 0.54, Color(0.035, 0.050, 0.110), Color(0.08, 0.11, 0.20), Color(0.19, 0.24, 0.37), 0.43, Color(0.10, 0.12, 0.20), Color(0.42, 0.48, 0.62)],
	[0.25, Color(1.00, 0.78, 0.62), 0.86, Color(0.140, 0.185, 0.390), Color(0.90, 0.66, 0.46), Color(0.38, 0.38, 0.52), 0.38, Color(0.70, 0.55, 0.50), Color(0.88, 0.62, 0.44)],
	[0.35, Color(1.00, 0.83, 0.66), 1.10, Color(0.250, 0.350, 0.430), Color(0.72, 0.71, 0.64), Color(0.34, 0.39, 0.47), 0.44, Color(0.72, 0.69, 0.61), Color(0.78, 0.75, 0.68)],
	[0.50, Color(1.00, 0.97, 0.92), 1.38, Color(0.280, 0.390, 0.470), Color(0.76, 0.77, 0.71), Color(0.42, 0.50, 0.59), 0.48, Color(0.76, 0.75, 0.69), Color(0.80, 0.79, 0.73)],
	[0.65, Color(1.00, 0.92, 0.82), 1.12, Color(0.270, 0.360, 0.440), Color(0.74, 0.74, 0.68), Color(0.40, 0.46, 0.54), 0.44, Color(0.74, 0.72, 0.66), Color(0.78, 0.76, 0.70)],
	[0.75, Color(1.00, 0.72, 0.52), 0.88, Color(0.170, 0.180, 0.380), Color(0.92, 0.60, 0.38), Color(0.40, 0.38, 0.50), 0.36, Color(0.72, 0.52, 0.44), Color(0.94, 0.55, 0.34)],
	[0.82, Color(0.48, 0.58, 0.88), 0.50, Color(0.050, 0.065, 0.150), Color(0.12, 0.13, 0.23), Color(0.18, 0.22, 0.34), 0.40, Color(0.11, 0.13, 0.21), Color(0.45, 0.50, 0.65)],
	[1.00, Color(0.50, 0.60, 0.90), 0.54, Color(0.030, 0.045, 0.100), Color(0.07, 0.10, 0.19), Color(0.18, 0.23, 0.36), 0.42, Color(0.09, 0.115, 0.19), Color(0.40, 0.45, 0.60)],
]

# 天气：太阳能量倍率、雾密度增量、天空灰化度、体积雾密度、雨量强度、积雪/降雪强度
# 2026-11-04 Phase3 扩展：新增 storm 雷暴 / snow 雪 / fog 浓雾。
# 原有 clear/overcast/rain 的五个数值一格未动 —— ambient_fx.gd 依赖 rain_intensity()，
# 旧存档里也可能直接写着 "rain"，动它们等于同时改玩法和存档兼容性。
# 每条都补齐第六个字段 "snow"：不为 0 的天气会让 _apply() 把画面往冷白推。
const WEATHERS := {
	"clear":    {"sun": 1.00, "fog_add": 0.000, "grey": 0.00, "vfog": 0.005, "rain": 0.0, "snow": 0.0},
	"overcast": {"sun": 0.55, "fog_add": 0.006, "grey": 0.55, "vfog": 0.009, "rain": 0.0, "snow": 0.0},
	"rain":     {"sun": 0.38, "fog_add": 0.010, "grey": 0.70, "vfog": 0.012, "rain": 1.0, "snow": 0.0},
	# 雷暴：云底压到最低、雨满格、天顶几乎铅灰。
	# vfog 取全表最高 —— 雷暴的"闷"来自雨幕把体积雾灌满，不是来自远处变白，
	# 所以它靠 vfog + grey 表达，距离雾（fog_add）反而留给 fog 天气。
	"storm":    {"sun": 0.22, "fog_add": 0.016, "grey": 0.88, "vfog": 0.030, "rain": 1.0, "snow": 0.0},
	# 雪：不是"白色的雨"。落雪时空气相当透（雪粒只让远处微微发白），
	# 真正的辨识来自 _apply() 里的冷白染色和抬高的漫射光，所以这里 fog_add 只取中等。
	"snow":     {"sun": 0.62, "fog_add": 0.008, "grey": 0.35, "vfog": 0.010, "rain": 0.0, "snow": 1.0},
	# 浓雾：太阳能量只比阴天略低（雾是散射介质，不是遮光板，雾天其实挺亮），
	# 靠全表最高的 fog_add 把视线压到几十米 —— 能见度才是雾的唯一辨识特征。
	"fog":      {"sun": 0.55, "fog_add": 0.036, "grey": 0.50, "vfog": 0.028, "rain": 0.0, "snow": 0.0},
}
const GREY_TOP := Color(0.42, 0.45, 0.50)
const GREY_HOR := Color(0.58, 0.60, 0.64)
const GREY_SUN := Color(0.82, 0.84, 0.87)
const SNOW_LIGHT := Color(0.90, 0.94, 1.00)   # 雪天的直射光：偏冷的白
const SNOW_FOG := Color(0.88, 0.91, 0.96)     # 雪天的雾色：白茫茫而不是灰蒙蒙
const FOG_BASE := 0.0025

## 2026-11-08 光照基线（L1 + 天空色阴影）：
## 阴影发暖褐的根因是「环境光 × 地面暖反照率」，继续加暗压不出来，只能换掉环境光里的暖成分。
## 白天（dgain=1）统一到压暗的天空青；黄昏/夜晚按 dgain 收回到 KEYS 曲线，保留暮色与月夜。
## 实测（林地边缘 2309,1474、同机位、冻结时间）：阴影区 R/B 1.53 → 1.24，全图均值 V 0.413 不变，
## 阴影/受光亮度比 1.50 → 1.97，无死黑（V<0.05 占比 0）。
const AMBIENT_DAY := Color(0.42, 0.50, 0.59)
const AMBIENT_DAY_ENERGY := 0.54
const W_MIN := 50.0    # 天气持续最短秒数
const W_MAX := 110.0

# ---- 天气迁移权重表（Phase3）----
# 每行 = 当前天气，键 = 下一个候选，值 = 基础权重（相对值，不要求和为 1）。
# 为什么从原来的 if/else 换成权重表：六种天气两两可达是 36 条边，if 链会立刻不可读；
# 权重表把「某个季节削弱某条边」压缩成一个乘数（_season_mul），规则集中在一处。
# 三条硬规则，都在 _season_mul / _next_weather 里实现：
#   1) 雷暴要热对流 → 冬季权重乘 0 直接封死，夏季最高，且夏季「雨后转雷暴」额外加权；
#   2) 雪要低温     → 夏季乘 0 封死，冬季最高，所以冬季会自然收敛到 snow/overcast 而不乱跳；
#   3) 雾只在夜里浓 → 白天整条边乘 0.06（几乎不出现），夜间乘 2.4；
# 另外 clear 在每一行都保留可观权重 —— 晴天必须是多数，玩家不该一进游戏就永远泡在雨里。
#
# 2026-11-04 调参记录（重要）：第一版权重靠肉眼估，实测稳态分布里夏季 storm 占 32%、
# 比 clear 的 20% 还高（暴雨成了主天气），秋季 snow 也到 15.5%。原因是马尔可夫链的
# 稳态占比不等于单行权重直觉 —— rain→storm 在夏季被乘以 4.0×2.0 的放大器后，
# 从 rain 出发有七成直接转 storm，整条链被吸走。所以下面这组数是用离线求解器
# 迭代稳态分布搜出来的（tools_scratch/_wsearch.py），不是拍脑袋定的。
const W_TRANS := {
	"clear":    {"clear": 0.64, "overcast": 0.28, "rain": 0.12, "fog": 0.07, "snow": 0.06, "storm": 0.04},
	"overcast": {"clear": 0.38, "overcast": 0.14, "rain": 0.26, "fog": 0.14, "snow": 0.10, "storm": 0.10},
	"rain":     {"clear": 0.32, "overcast": 0.30, "rain": 0.08, "fog": 0.12, "snow": 0.08, "storm": 0.20},
	"storm":    {"clear": 0.29, "overcast": 0.46, "rain": 0.24, "fog": 0.06, "snow": 0.04, "storm": 0.02},
	"snow":     {"clear": 0.26, "overcast": 0.32, "rain": 0.04, "fog": 0.08, "snow": 0.22, "storm": 0.00},
	"fog":      {"clear": 0.38, "overcast": 0.26, "rain": 0.10, "fog": 0.32, "snow": 0.12, "storm": 0.00},
}
const FOG_DAY_MUL := 0.06    # 白天几乎不起雾（雾要夜间辐射降温才成）
const FOG_NIGHT_MUL := 2.4   # 夜间/清晨是雾的主场
# 远距深度雾（fog_mode=2）：begin 之前完全无雾，近中景零柔化。
const FOG_FAR_BEGIN := 80.0
const FOG_FAR_END := 200.0
# 深度雾的 aerial perspective 基线（与 world.tscn 的编辑器基线同值）。
# fog_mode=2 会把它推到 0.85 让远景融入天空；切回 1 必须归位，
# 否则「只雾一次远景」之后近中景的空气感会被永久改掉（stale state）。
const FOG_AERIAL_BASE := 0.22

var t := 0.42          # 默认从上午开始
var weather := "clear"
var _fixed := false    # --time 固定时刻（截图）
# 雾开关（2026-11-12「去掉视野内虚化」专项）：0=全关 1=现状 2=只留 55 m 外。
# 由 quality.gd 的 --fog= 转交；默认 1 = 与改动前完全一致。
var fog_mode := 2
# 「限制视野范围」（2026-11-12）：fog_mode=2 时用这两个值；--fog-far=N 表示
# 地面在 N 米处被雾完全盖住，begin = 0.55N（N 以内不叠雾）。
# 默认 55/170 + 密度 0.15 = B 折中版，与改动前逐位一致。
var fog_far_begin := FOG_FAR_BEGIN
var fog_far_end := FOG_FAR_END
var fog_far_density := 0.85
# 我们是否改过 fog_enabled/volumetric_fog_enabled（切回 1 时要恢复，但不覆盖外部 --off）
var _fog_dirty := false
# 画质档位对体积雾的意图（quality.gd 的 low 档传 false）。只记录意图，
# 实际写入 Environment.volumetric_fog_enabled 由 _apply() 合成 —— 保证该属性只有一个写入者。
var q_vfog_enabled := true
# 加载期临时熄灭（world_gen 建块时经 quality.gd 转达）。与 q_vfog_enabled 分开存：
# 加载结束后只撤掉这一条，画质档位的意图原样保留。
var _load_vfog_off := false
var _w := {"sun": 1.0, "fog_add": 0.0, "grey": 0.0, "vfog": 0.005, "rain": 0.0, "snow": 0.0}
var _w_timer := 80.0
var _w_rng := RandomNumberGenerator.new()
# 已过去的天数（连续量，跟 t 一起推进）
var days := 0.0
var _season_f := 1.0        # 0春 1夏 2秋 3冬；小数=过渡
var _last_season_sent := -99.0
var _sun: DirectionalLight3D
var _env: Environment
var _sky: ShaderMaterial
var _wg_node: Node = null
var _sky_time := 0.0    # 云/星动画时间（秒，累加后写进 shader；不依赖 TIME，确保云一定在动）

# 2026-12-09：投影专用光能死区。接触阴影的 alpha 直接由日光能量驱动，
# 微小的天气/时间抖动会逐帧改影子浓淡；这里给投影一个「只认大变化」的缓存值，
# 小于 0.10 的漂移一律不推（1.38 正午 → 0.10 约 7%，肉眼不到一档）。
# 注意：只影响投影，不影响 _sun.light_energy 本体，白天受光面外观不变。
const SHADOW_LIGHT_DEADBAND := 0.012
var shadow_filter := true
var _shadow_light := -1.0

# 2026-12-09：全局光能死区（数据定档）。实测原生日光逐帧最大步进 0.0006
# （rain→storm 15 s）、1 s 最大极差 0.031；因此 1%（下限 0.006）的死区
# 足以滤掉逐帧微抖，同时天气/黄昏过渡仍按 ≤1% 的小步平滑推进，不出现台阶。
const LIGHT_DEADBAND_REL := 0.010
var light_filter := true
var _light_hold := -1.0
var _light_out := -1.0

func shadow_light_energy() -> float:
	if _sun == null:
		return 0.0
	if not shadow_filter:
		return _sun.light_energy
	var target := _sun.light_energy
	if _shadow_light < 0.0 or absf(target - _shadow_light) > SHADOW_LIGHT_DEADBAND:
		_shadow_light = target
	return _shadow_light


func _ready() -> void:
	add_to_group(&"day_night")
	# 节点缺失原先会在这里直接报 "get_node: Node not found" 并中断整个 _ready，
	# 让昼夜/天气静默失效；改为显式报错 + 停用本系统，不拖垮场景其它部分。
	var p := get_parent()
	_sun = p.get_node_or_null("Sun") as DirectionalLight3D
	var we := p.get_node_or_null("WorldEnvironment") as WorldEnvironment
	if _sun == null or we == null or we.environment == null or we.environment.sky == null:
		push_error("DayNight：缺少 Sun / WorldEnvironment(带 sky)，昼夜与天气停用")
		set_process(false)
		return
	_env = we.environment
	_sky = _env.sky.sky_material as ShaderMaterial
	if _sky == null:
		push_error("DayNight：天空材质不是 ShaderMaterial，云/星空参数不会生效")
		set_process(false)
		return
	_w_rng.seed = 987654
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--time="):
			t = clampf(float(a.substr(7)), 0.0, 0.999)
			_fixed = true
		elif a.begins_with("--weather="):
			weather = a.substr(10)
			# 未知天气名原先在这里 KeyError 中断 _ready：改为报错并回落 clear
			if WEATHERS.has(weather):
				_w = (WEATHERS[weather] as Dictionary).duplicate()
			else:
				push_error("DayNight：未知天气 '%s'（可选 %s），回落 clear" % [weather, WEATHERS.keys()])
				weather = "clear"
				_w = (WEATHERS["clear"] as Dictionary).duplicate()
		elif a.begins_with("--day="):
			days = float(a.substr(6))
			_season_f = fmod(days / SEASON_DURATION_DAYS, 4.0)
			_last_season_sent = -99.0
		elif a.begins_with("--season="):
			var sn := a.substr(9).strip_edges().to_lower()
			var names2 := ["spring", "summer", "autumn", "winter"]
			var si := names2.find(sn)
			if si < 0:
				si = int(sn.to_float())
			_season_f = float(si) + 0.5   # 取该季正中
			days = _season_f * SEASON_DURATION_DAYS
			_last_season_sent = -99.0
		elif a.begins_with("--skytime="):
			_sky_time = float(a.substr(10))   # 截图用：预置云/星动画时间，便于对比云漂移
		elif a.begins_with("--fog-far="):
			# 限制视野范围：N 米外被雾完全盖住，N 米内不叠雾（密度 1.0 = 到 N 米正好 100%）。
			fog_far_end = maxf(float(a.substr(10)), 10.0)
			fog_far_begin = fog_far_end * 0.55
			fog_far_density = 1.0
	_push_season()
	_apply()

func _process(delta: float) -> void:
	_sky_time += delta
	if not _fixed:
		var prev := t
		t = fmod(t + delta / DAY_LENGTH, 1.0)
		if t < prev:
			days += 1.0          # 跨天
		else:
			days += delta / DAY_LENGTH
	# 季节 = 天序号 / 一季天数，取模 4
	_season_f = fmod(days / SEASON_DURATION_DAYS, 4.0)
	_push_season()
	_tick_weather(delta)
	_apply()

# 把季节推给世界生成器。只在变化超过阈值时才调用（遍历材质有成本）。
func _push_season() -> void:
	if absf(_season_f - _last_season_sent) < 0.05:
		return
	_last_season_sent = _season_f
	var p := get_parent()
	if p == null:
		return
	var wg: Node = p.get_node_or_null("WorldGen")
	if wg == null:
		# world.tscn 的根节点自己挂了 world_gen.gd
		if p.has_method("set_season_f"):
			wg = p
	if wg != null and wg.has_method("set_season_f"):
		wg.call("set_season_f", _season_f)
		if wg.has_method("_apply_season_to_scene"):
			wg.call("_apply_season_to_scene")


# 供 HUD 读：当前季名
func season_name() -> String:
	var names := ["春", "夏", "秋", "冬"]
	return names[int(floor(_season_f)) % 4]


# 当前雨量强度（0~1），供 AmbientFX 读取
func rain_intensity() -> float:
	return float(_w["rain"])


# 当前降雪强度（0~1）。对标 rain_intensity()，留给以后的积雪/雪粒子系统读。
# 注意这是"正在下雪的强度"，不是"地上积了多厚的雪" —— 积雪是长期累积量，
# 需要独立的世界状态，不该由天气模块顺便兼职。
func snow_intensity() -> float:
	return float(_w["snow"])


# 当前天气是否在白天。雾的出现率昼夜差异极大，迁移和统计都要用同一套判定。
func _is_daytime() -> bool:
	return t >= 0.25 and t < 0.75


# 季节对单条迁移边的乘数。返回 0 表示该边被封死。
# 分开返回「源天气 × 目标天气」而不是只按目标天气加权，是因为要表达的不只是
# 「冬天容易下雪」，还有「夏天雨之后转雷暴」「冬天不会打雷」这种带条件的规则。
func _season_mul(from_w: String, to_w: String) -> float:
	var season := int(floor(_season_f)) % 4   # 0春 1夏 2秋 3冬
	var m := 1.0
	match to_w:
		"storm":
			# 雷暴靠强对流：冬季不可能，春季偶发，夏秋是主场。
			# 夏季额外要求"已经在下雨"才容易转成雷暴 —— 干晴的天转雷暴要经过阴雨，
			# 否则玩家会看到晴天直接炸雷，观感突兀。
			match season:
				3: return 0.0            # 冬：封死
				1: m = 2.0               # 夏：最容易
				2: m = 1.1               # 秋：残余对流
				_: m = 0.4               # 春：偶发
			if season == 1 and from_w == "rain":
				m *= 1.5                 # 夏季"雨后转雷暴"叠一层
		"snow":
			# 雪要低温：夏季封死，冬季大幅提高，春秋只留零星可能（倒春寒/初雪）。
			# 秋季取 0.35 而不是更显眼的数字：0.35 已是"偶尔见一次初雪"，
			# 再高就会让秋天看起来像第二个冬天（第一版 1.2 实测秋季降雪占 15.5%）。
			match season:
				1: return 0.0            # 夏：封死
				3: m = 5.2               # 冬：主场
				0: m = 0.4               # 春：倒春寒
				_: m = 0.35              # 秋：初雪，只这一次机会
		"fog":
			# 雾是夜间辐射降温的产物，白天几乎不成雾。
			m = FOG_NIGHT_MUL if not _is_daytime() else FOG_DAY_MUL
		"rain":
			# 冬天不是不能下雨，但概率压低、让位给雪；夏天雨季更高。
			match season:
				3: m = 0.5
				1: m = 1.5
		"clear":
			# 冬天放晴的机会更多（冷高压控制下天常常是蓝的）。
			# 冬季 2.2（原 1.4）：这是唯一一处为「晴天必须是多数」而调的参数。
			# 1.4 时冬季实测 snow 43.9% > clear 34.8% —— 雪天反超晴天，整个冬天灰白，
			# 反而把「难得下雪」的稀有感弄没了，雷暴和雾也跟着读不出分量。
			# 2.2 的稳态：冬季白天 晴 53.1% / 雪 29.9% / 阴 13.7%，
			# 夜间 晴 46.3% / 雪 27.0% / 雾 11.9%（_wsearch.py 算出来的，非拍脑袋）。
			# 雪天仍有近三成，冬季特征保住了，没必要动 snow 那条边。
			if season == 3:
				m = 2.2
	return m


# 按权重表掷出下一个天气。权重为 0 的候选直接跳过；
# 全表都被乘成 0 时兜底回 clear，绝不允许 weather 变成空/非法值（存档会存它）。
func _roll_next_weather(from_w: String) -> String:
	var row: Dictionary = W_TRANS.get(from_w, W_TRANS["clear"])
	var total := 0.0
	var weights := {}
	for cand in row:
		var w := float(row[cand]) * _season_mul(from_w, cand)
		if w > 0.0:
			weights[cand] = w
			total += w
	if total <= 0.0:
		return "clear"
	var roll := _w_rng.randf() * total
	for cand in weights:
		roll -= float(weights[cand])
		if roll <= 0.0:
			return cand
	return "clear"


func _tick_weather(delta: float) -> void:
	# 天气参数向目标平滑收敛（约 4 秒过渡）
	var target: Dictionary = WEATHERS.get(weather, WEATHERS["clear"])
	# 目标表里缺某个键时（比如旧存档/外部改了 WEATHERS）不能让 _w 这个键永久停在旧值，
	# 缺就按 clear 的该字段收敛，保证六字段始终有合法目标。
	var fallback: Dictionary = WEATHERS["clear"]
	var k := minf(delta / 4.0, 1.0)
	for keyname in _w:
		var want := float(target.get(keyname, fallback[keyname]))
		_w[keyname] = lerpf(float(_w[keyname]), want, k)
	if _fixed:
		return
	_w_timer -= delta
	if _w_timer <= 0.0:
		_w_timer = _w_rng.randf_range(W_MIN, W_MAX)
		weather = _roll_next_weather(weather)
		# 兜底：任何意外都要让 weather 落回一个 WEATHERS 里真实存在的名字，
		# 否则下一帧 target 查找失败、save_system 也会存进一个读不回来的字符串。
		if not WEATHERS.has(weather):
			weather = "clear"

## 立即重算一次光照与雾（quality.gd 改 fog_mode 后调用，避免等下一帧）。
func apply_now() -> void:
	_apply()


## 从现在到 `target` 还要多少游戏秒（已过点则算到次日）。只读，不改时间轴。
## 睡觉用它先拿到时长去结算生存/腐坏，再调 skip_to() 真正推进——两处共用 _skip_span，
## 不会出现「结算用 300 s、跳时走 310 s」这种对不上的账。
func seconds_until(target: float) -> float:
	return float(_skip_span(target)[1]) * DAY_LENGTH


## 跳时：把时间轴直接推进到 `target`（0..1，按当天；已过点则顺延到次日），
## 返回**跳过的游戏秒数**，供调用方结算生存与腐坏。
##
## 只推进时间轴，不碰 survival/inventory：day_night 不应该知道谁在消耗饥饿、
## 谁的背包会烂。睡觉的结算是 shelter.gd 用返回值去调各系统自己的批量接口，
## 这样「实时 tick」和「跳时结算」永远共用同一组速率常量，不会出现两套口径。
func skip_to(target: float) -> float:
	var span := _skip_span(target)
	var to := float(span[0])
	var d := float(span[1])
	var secs := d * DAY_LENGTH
	t = to
	days += d
	_season_f = fmod(days / SEASON_DURATION_DAYS, 4.0)
	_push_season()
	# _ready 里缺 Sun/Environment 时本系统会停用；此时只推进时间，不做光照重算。
	if _env != null and _sun != null:
		apply_now()
	return secs


## [目标 t, 需要前进的天数比例]。target 已过（含相等）就顺延一天。
func _skip_span(target: float) -> Array:
	var to := clampf(target, 0.0, 0.999)
	var d := to - t
	if d <= 0.0:
		d += 1.0
	return [to, d]


## 画质档位设置体积雾开关意图（high/mid=true，low=false）。
## 本函数是 quality 侧唯一入口：不直接写 Environment，只让 _apply() 下一次合成时带上。
## 走 _fog_dirty 是因为 fog_mode==1 时会关掉体积雾的「恢复」路径，
## 不置位的话 low 档在启动时设的 false 会在切一次 fog_mode 之后被还原成 true。
func set_quality_vfog(on: bool) -> void:
	if q_vfog_enabled == on:
		return
	q_vfog_enabled = on
	# _ready 里因缺少 Sun/WorldEnvironment 而停用时 _env 为空：只记录意图，别再触发 _apply。
	if _env == null:
		return
	_fog_dirty = true
	print("[day_night] quality vfog=", on, " fog_mode=", fog_mode)
	apply_now()


## 加载期临时熄灭体积雾（world_gen → quality.gd 转达）。只压开关，不动密度/颜色；
## fog_mode 0/2 本来就把体积雾关着，所以只影响 fog_mode==1 的合成结果。
func set_load_vfog_off(on: bool) -> void:
	if _load_vfog_off == on:
		return
	_load_vfog_off = on
	if _env == null:
		return
	_fog_dirty = true
	apply_now()

func _apply() -> void:
	var seg := _segment(t)
	var a: Array = KEYS[seg[0]]
	var b: Array = KEYS[seg[0] + 1]
	var f: float = seg[1]
	var grey := float(_w["grey"])
	# 雪天要把整个画面往冷白推：直射光变白、雾变白、环境光提亮。
	# 只加 snow 字段不读它等于白写，所以下面四处都真的乘上/插值了这个量。
	var snow := clampf(float(_w["snow"]), 0.0, 1.0)
	# S4（2026-11-08）：硬光时段「直射/阴影」反差过大 —— 树冠投影区亮度 p1 只有
	# 20.6/255（近黑），受光草地 p95 203.6（快要贴顶）。白天把太阳压低 10%、
	# 环境光抬高 55%，阴影区靠天光补起来；夜间乘数回到 1.0（月光氛围不能一起抬亮）。
	# 0.22~0.28 / 0.72~0.78 两段 smoothstep 过渡，避免日出日落时能量跳变。
	var dgain := clampf(minf(t - 0.22, 0.78 - t) / 0.06, 0.0, 1.0)
	dgain = dgain * dgain * (3.0 - 2.0 * dgain)
	_sun.light_color = (a[1] as Color).lerp(b[1] as Color, f).lerp(GREY_SUN, grey).lerp(SNOW_LIGHT, snow * 0.75)
	# 暖冷光（2026-12-05 方案第 3 条）：主光偏暖黄、环境光偏冷青。
	# 叠在关键帧插值之后的最终值上，不动关键帧表 —— 昼夜曲线照旧，只是整体
	# 往「下午四点」偏一档。阴天（grey）时收窄，避免灰天里出现暖光。
	var wl := 1.0 - grey * 0.8
	_sun.light_color = _sun.light_color * Color(1.0 + 0.07 * wl, 1.0, 1.0 - 0.12 * wl)
	# 雪是强漫射体：地面铺白后反照率大增，直射削弱但整体反而更亮 ——
	# 所以 light_energy 乘 sun 之后再加一点随 snow 增长的项，而不是继续压暗。
	var target_e := lerpf(float(a[2]), float(b[2]), f) * float(_w["sun"]) \
		* (1.0 + snow * 0.10) * lerpf(1.0, 0.90, dgain)
	if not light_filter:
		_light_hold = target_e
		_light_out = target_e
	else:
		if _light_hold < 0.0 or absf(target_e - _light_hold) > maxf(0.006, _light_hold * LIGHT_DEADBAND_REL):
			_light_hold = target_e
		if _light_out < 0.0:
			_light_out = _light_hold
		var dt := maxf(get_process_delta_time(), 0.0)
		var k := 1.0 - exp(-dt * 8.0)
		_light_out = lerpf(_light_out, _light_hold, k)
	_sun.light_energy = _light_out
	var top: Color = (a[3] as Color).lerp(b[3] as Color, f).lerp(GREY_TOP, grey).lerp(SNOW_FOG, snow * 0.55)
	var hor: Color = (a[4] as Color).lerp(b[4] as Color, f).lerp(GREY_HOR, grey).lerp(SNOW_FOG, snow * 0.55)
	_sky.set_shader_parameter("sky_top_color", top)
	_sky.set_shader_parameter("sky_horizon_color", hor)
	# 云层（cloud_sky.gdshader）：明度跟着太阳能量走 —— 正午近白、黄昏染上太阳色、
	# 夜里乘 0.24 压成暗蓝灰（仍比夜空稍亮，抬头能看见云影）；阴雨天转灰并加厚
	var bright := clampf(_sun.light_energy, 0.24, 1.0)
	var lit: Color = _sun.light_color.lerp(Color(1.0, 1.0, 1.0), 0.55)
	var cloud_lit := Color(lit.r * bright, lit.g * bright, lit.b * bright).lerp(GREY_SUN, grey)
	var cloud_sh := Color(cloud_lit.r * 0.70, cloud_lit.g * 0.76, cloud_lit.b * 0.88)
	_sky.set_shader_parameter("cloud_color", cloud_lit)
	_sky.set_shader_parameter("cloud_shadow_color", cloud_sh)
	# P0 纸面成像：晴天云量从 0.52 收到 0.30，把天空还给留白；
	# 阴天仍保留 0.95，不影响原有天气辨识。
	_sky.set_shader_parameter("cloud_coverage", lerpf(0.30, 0.95, grey))
	_sky.set_shader_parameter("sun_glow", lerpf(1.10, 0.25, grey))
	_sky.set_shader_parameter("cloud_time", _sky_time)
	# 太阳方向（2026-12-12）：Sun 的 sky_mode=LIGHT_ONLY，引擎不把 LIGHT0_* 传给 sky shader，
	# 云的太阳染暖与自阴影偏移原先拿到的是零向量。DirectionalLight3D 的 +Z 指向太阳。
	_sky.set_shader_parameter("cloud_sun_dir", _sun.global_transform.basis.z)
	# 星空：只在天黑后淡入（0.25 黎明 / 0.75 黄昏 处渐隐），阴雨天被云压掉大半
	var night := 0.0
	if t < 0.25:
		night = clampf(inverse_lerp(0.25, 0.15, t), 0.0, 1.0)
	elif t > 0.75:
		night = clampf(inverse_lerp(0.75, 0.85, t), 0.0, 1.0)
	_sky.set_shader_parameter("star_amount", night * (1.0 - grey * 0.55))
	# 萤火虫等夜晚内容跟随夜色（world_gen._set_night）
	if _wg_node == null:
		var ps := get_parent()
		if ps != null:
			for c in ps.get_children():
				if c.has_method("_set_night"):
					_wg_node = c
					break
	if _wg_node != null:
		_wg_node.call("_set_night", night)
	var amb: Color = (a[5] as Color).lerp(b[5] as Color, f)
	# 2026-11-08 光照基线：白天把环境光拨到压暗的天空青，再叠天气的灰化/雪白，
	# 这样晴天阴影是冷色而不是暖褐，阴雨雪天仍按原逻辑往灰白推。
	_env.ambient_light_color = amb.lerp(AMBIENT_DAY, dgain).lerp(GREY_HOR, grey * 0.7).lerp(SNOW_FOG, snow * 0.5)
	# 暖冷光的另一半：环境光（=阴影里的补光）偏冷青，与上面主光的暖黄对立。
	# 没有这一笔，阴影只是"更暗的暖色"，画面没有色温对比。
	_env.ambient_light_color = _env.ambient_light_color * Color(1.0 - 0.08 * wl, 1.0, 1.0 + 0.12 * wl)
	# 雪地反照率高，环境光整体提一档，否则白茫茫的地面会显得比实际更暗
	_env.ambient_light_energy = lerpf(
		lerpf(float(a[6]), float(b[6]), f) * lerpf(1.0, 1.55, dgain),
		AMBIENT_DAY_ENERGY, dgain) * (1.0 + snow * 0.28)
	_env.fog_light_color = (a[7] as Color).lerp(b[7] as Color, f).lerp(GREY_HOR, grey).lerp(SNOW_FOG, snow * 0.8)
	_env.volumetric_fog_albedo = (a[8] as Color).lerp(b[8] as Color, f)
	# 太阳/月亮方位：白天扫东→西，夜晚月亮同理（较低弧）。
	# 2026-11-18：夜间 arc 原先写成 (t + 0.75) / 0.5（t<0.25），在午夜得到 1.5，
	# sin(1.5π) = -1 让 rotation.x 变成 +0.55 —— 月光方向朝上，几何体朝上的面
	# 收不到任何直射，只剩 0.24 的环境光，于是「模型全黑只看得见描边」。
	# 改成 (t + 0.25) / 0.5：夜间 arc 从 0 平滑走到 1，午夜最高；
	# 幅度收到 0.26 保持「低弧月光」，但整个夜晚都保证在地平线之上。
	var is_day := t >= 0.25 and t < 0.75
	var arc: float
	if is_day:
		arc = (t - 0.25) / 0.5
		_sun.rotation.x = -(0.12 + sin(arc * PI) * 0.95)
	else:
		arc = (t + 0.25) / 0.5 if t < 0.25 else (t - 0.75) / 0.5
		_sun.rotation.x = -(0.16 + sin(arc * PI) * 0.26)
	_sun.rotation.y = lerpf(-2.0, 0.6, arc)
	# 白天通透度：随太阳高度角插值（正午近乎清澈，清晨/黄昏保留氛围，夜间完全不变）。
	# 反馈「白天的雾不好看」→ 只削白天：距离雾密度、体积雾密度、天空受雾影响三处一起收；
	# 雾色曲线与夜间参数不动，黄昏/雨天的空气感照旧。
	var warm := 0.0
	if is_day:
		warm = clampf(inverse_lerp(0.35, 0.95, -_sun.rotation.x), 0.0, 1.0)
	# 日出/日落窗口额外削雾：太阳贴地平线时距离雾最厚，整帧会被暖雾糊成一片
	# 单色（唯美风要求「暖而不糊」）。用一条以 0.25 / 0.75 为峰、0.15 宽的正弦带，
	# 只在这两段时间把雾压到 0.40，正午与夜间各走各的原逻辑，互不影响。
	var low_sun := 0.0
	for c in [0.25, 0.75]:
		var d: float = absf(t - float(c))
		if d < 0.15:
			low_sun = maxf(low_sun, 1.0 - d / 0.15)
	warm = maxf(warm, low_sun * 0.80)
	var _fd := FOG_BASE * lerpf(1.0, 0.26, warm) + float(_w["fog_add"])
	var _vfd := float(_w["vfog"]) * lerpf(1.0, 0.30, warm)
	if fog_mode == 0:
		# 全关：指数雾与体积雾都断，视野内不再有任何按距离的对比压缩。
		_env.fog_enabled = false
		_env.volumetric_fog_enabled = false
		_fog_dirty = true
	elif fog_mode == 2 and _env.get("fog_mode") != null:
		# 只留远景：深度雾从 FOG_FAR_BEGIN 起，begin 之前一点雾都不叠。
		# 体积雾是屏幕空间的全屏散射（近处也会糊），这条必须一起关。
		_env.fog_enabled = true
		_env.volumetric_fog_enabled = false
		_env.set("fog_mode", 1)              # FOG_MODE_DEPTH
		_env.set("fog_depth_begin", fog_far_begin)
		_env.set("fog_depth_end", fog_far_end)
		_env.set("fog_depth_curve", 1.0)
		# 0.15 是把顶部远景的雾量对齐「现状」实测标定的；--fog-far=N 时用 1.0 = 到 N 米全遮。
		_env.fog_density = fog_far_density
		# 让雾色跟随天空（否则 100% 遮住处会露出一条与天空不同的灰带）。
		if _env.get("fog_aerial_perspective") != null:
			_env.set("fog_aerial_perspective", 0.85)
		_fog_dirty = true
	else:
		# fog_mode==1：回到现状。只在「我们此前改过开关」时恢复，避免把
		# perf_probe --off=fog 之类的外部关断又打开。
		if _fog_dirty:
			_env.fog_enabled = true
			# 恢复时尊重画质档位的意图（low 档关），否则「切一次 fog_mode 就把 low 档
			# 的体积雾重新打开」—— 这正是两个脚本各写同一属性造成的覆盖。
			# 加载期临时熄灭（_load_vfog_off）也在这里合成，加载结束自动恢复。
			_env.volumetric_fog_enabled = q_vfog_enabled and not _load_vfog_off
			_fog_dirty = false
		if _env.get("fog_mode") != null:
			_env.set("fog_mode", 0)          # FOG_MODE_EXPONENTIAL（现状）
		# fog_mode=2 把 aerial perspective 推到 0.85（见上），切回 1 时归位，
		# 保证「雾开关走一个来回」不留下任何残留状态。
		if _env.get("fog_aerial_perspective") != null:
			_env.set("fog_aerial_perspective", FOG_AERIAL_BASE)
		_env.fog_density = _fd
		_env.volumetric_fog_density = _vfd
	_env.fog_sky_affect = 0.45 if fog_mode == 2 else lerpf(0.25, 0.05, warm)
	# 远距雾色去饱和：KEYS 里的雾色带 (0.80,0.75,0.66) 这种暖米黄，
	# 距离雾累积到 30% 时会把 #4f7034 的草绿混成 #868e6a 的橄榄灰 ——
	# 实拍整片地面读成「土黄色荒地」，是「地面发棕」的真正病因（不是色板）。
	# 这里按 warm 把雾色往冷灰蓝拉一点：远处仍是空气感，但不再给画面叠一层黄。
	var haze: Color = _env.fog_light_color
	haze = haze.lerp(Color(0.62, 0.68, 0.78), 0.34)
	_env.fog_light_color = haze
	_env.volumetric_fog_albedo = (_env.volumetric_fog_albedo as Color).lerp(
		Color(0.66, 0.71, 0.80), 0.30)

# 返回 [段索引, 段内插值系数]
func _segment(x: float) -> Array:
	for i in range(KEYS.size() - 1):
		var t0: float = KEYS[i][0]
		var t1: float = KEYS[i + 1][0]
		if x >= t0 and x <= t1:
			return [i, inverse_lerp(t0, t1, x)]
	return [0, 0.0]
