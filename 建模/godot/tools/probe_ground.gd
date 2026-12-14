extends SceneTree

# 地面配色「真值」预览器 v2：不渲染，2 秒出图，颜色来自真实的地形函数 + 候选配方。
#
# 用法：& $G --path . --headless --script res://tools/probe_ground.gd -- <out_prefix> [variant ...]
# 输出 <out_prefix>_<variant>.png，每张是全图俯视（241x241 真值采样 + hillshade）。
#
# 为什么需要它：改地面配色靠出 3D 截图一张 60~90 秒，一轮试不出三个方案；
# 而这里的颜色是**游戏里同一套 ground_h / _patch_mask / _grove_mask 算出来的**，
# 不存在「预览好看、上机不对」。
#
# 关键细节：
# - 游戏里 `_ground_color()` 末尾 `srgb_to_linear()`（地面材质 vertex_color_is_srgb=false），
#   这里再 `linear_to_srgb()` 转回，看到的就是玩家看到的。
# - 叠 hillshade，否则会误判色块是否够——真实画面里色块会被光影再切一刀。

const N := 241
const HALF := 120.0


func _mk(freq: float, oct: int, seed_v: int) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = seed_v
	n.frequency = freq
	n.fractal_octaves = oct
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	return n


var wg: Node
var hs: PackedFloat32Array


func smoothstep(a: float, b: float, x: float) -> float:
	var t: float = clampf((x - a) / (b - a + 1e-9), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


func _initialize() -> void:
	wg = load("res://scripts/world_gen.gd").new()
	wg._n_big = _mk(0.011, 3, 20261014)
	wg._n_detail = _mk(0.05, 3, 20261014)
	wg._n_lake = _mk(0.11, 2, 20261014)
	wg._n_jit = _mk(0.03, 2, 20261014)
	wg._n_grove = _mk(0.020, 2, 20261014)
	wg._n_rock = _mk(0.026, 2, 20261014)
	wg._n_mreg = _mk(0.0166, 1, 881)
	wg._n_m25 = _mk(0.040, 1, 771)
	wg._n_m11 = _mk(0.0909, 1, 773)
	wg._n_m8 = _mk(0.125, 1, 774)

	hs.resize(N * N)
	for iz in N:
		var z: float = -HALF + iz * (2.0 * HALF / float(N - 1))
		for ix in N:
			var x: float = -HALF + ix * (2.0 * HALF / float(N - 1))
			hs[iz * N + ix] = wg.ground_h(x, z)

	var args := OS.get_cmdline_user_args()
	var prefix: String = args[0] if args.size() > 0 else "D:/游戏/建模/_work/w2/gp"
	var variants: Array = []
	for i in range(1, args.size()):
		variants.append(args[i])
	if variants.is_empty():
		variants = ["now"]

	for v in variants:
		var img := Image.create(N, N, false, Image.FORMAT_RGB8)
		for iz in N:
			var z: float = -HALF + iz * (2.0 * HALF / float(N - 1))
			for ix in N:
				var x: float = -HALF + ix * (2.0 * HALF / float(N - 1))
				var c: Color = ground_variant(v, x, z, hs[iz * N + ix])
				c = c.linear_to_srgb()
				var hx0: float = hs[iz * N + maxi(0, ix - 1)]
				var hx1: float = hs[iz * N + mini(N - 1, ix + 1)]
				var hz0: float = hs[maxi(0, iz - 1) * N + ix]
				var hz1: float = hs[mini(N - 1, iz + 1) * N + ix]
				var nrm := Vector3(-(hx1 - hx0) * 0.5, 1.0, -(hz1 - hz0) * 0.5).normalized()
				var lam: float = clampf(nrm.dot(Vector3(-0.5, 0.62, -0.6).normalized()), 0.0, 1.0)
				var sh: float = 0.45 + 0.85 * lam
				img.set_pixel(ix, iz, Color(clampf(c.r * sh, 0.0, 1.0),
					clampf(c.g * sh, 0.0, 1.0), clampf(c.b * sh, 0.0, 1.0)))
		var out := "%s_%s.png" % [prefix, v]
		img.save_png(out)
		print("GROUND_PREVIEW %s" % out)
	wg.free()
	quit(0)


# ---------------------------------------------------------------- 候选配方
# 思路（用户 m07065）：草只作为特殊植物少量存在，地面色彩自己承载全部信息。
# 这就要求地面至少有三层可读信息：
#   1) **海拔分层**：低处湿、高处枯、脊线露岩 —— 大色块，跨越几十米
#   2) **湿润度分区**：同一海拔里，有的地方深苔、有的地方干草 —— 中间尺度
#   3) **地表材质**：裸土/碎石/沙洲成片相接 —— 中近景尺度
# 三条都是「大块」，不是噪点。之前的毛病是只有 1)，缺 2)、3) 的强度。
func ground_variant(v: String, x: float, z: float, h: float) -> Color:
	# ---------------- 现有版本（对照基线）----------------
	if v == "S":
		# 极简版：3 档海拔 + 1 层大干湿斑。没有碎石/裸土/林地/陡坡层。
		var hn2: float = clampf((h + 2.8) / 14.4, 0.0, 1.0)
		var lo := Color(0.196, 0.262, 0.150)
		var md := Color(0.402, 0.448, 0.196)
		var hi := Color(0.560, 0.492, 0.262)
		var c: Color = lo.lerp(md, smoothstep(0.08, 0.46, hn2))
		c = c.lerp(hi, smoothstep(0.58, 0.88, hn2))
		var wp: float = wg._n_big.get_noise_2d(x * 0.6 + 37.0, z * 0.6 + 91.0) * 0.5 + 0.5
		if wp > 0.60:
			c = c.lerp(Color(0.512, 0.452, 0.232), 0.62)
		elif wp < 0.36:
			c = c.lerp(Color(0.176, 0.252, 0.140), 0.58)
		if h < wg.WATER_Y:
			c = c.lerp(Color(0.13, 0.18, 0.19), 0.65)
		elif h < wg.WATER_Y + 0.9:
			c = c.lerp(Color(0.436, 0.402, 0.318), smoothstep(wg.WATER_Y + 0.9, wg.WATER_Y + 0.1, h) * 0.62)
		return c
	if v == "now":
		# 直接调游戏里的真函数：预览与上机同源，改 world_gen 后这里自动跟随
		return wg._ground_color(x, z, h)

	# ---------------- 候选配方 ----------------
	# 共同的地形量
	# 按**实测高度范围**归一化（不是拍脑袋的 -1.6..19.4）。
	# h 真实范围 -2.80..11.52，p50=4.19，p90=7.36；旧式 (h+1.6)/21 把 90% 的地面
	# 压在 0.17~0.35 这一段里，三档色只用得到第一档 → 整张图一个色。
	# 这里改用 (h+2.8)/14.4，p10 约 0.31、p50 约 0.49、p90 约 0.71，三档都有货。
	var hn2: float = clampf((h + 2.8) / 14.4, 0.0, 1.0)
	var slope: float = wg._slope_tan(x, z)
	var grove: float = wg._grove_mask(x, z)
	var pm1: float = wg._patch_mask(x, z, 1)
	var pm2: float = wg._patch_mask(x, z, 2)

	if v == "A" or v == "B" or v == "C":
		# 三档海拔色：低=湿苔深绿 / 中=草甸橄榄 / 高=枯草麦黄（再往上接裸岩）
		var c_lo := Color(0.180, 0.240, 0.148)   # 湿苔（沟底）
		var c_mid := Color(0.372, 0.432, 0.196)  # 草甸（主色，橄榄绿）
		var c_high := Color(0.548, 0.486, 0.268) # 枯草（山脊）
		var c_rock := Color(0.470, 0.452, 0.408) # 裸岩（脊顶）
		var col2: Color = c_lo.lerp(c_mid, smoothstep(0.06, 0.40, hn2))
		col2 = col2.lerp(c_high, smoothstep(0.56, 0.86, hn2))
		col2 = col2.lerp(c_rock, smoothstep(0.90, 1.00, hn2))
		# 湿润度分区：同一海拔内再分「深苔 / 干草」两族，中间尺度（26 m）
		var wet: float = wg._n_patch.get_noise_2d(x, z) * 0.5 + 0.5
		var wet_s: float = smoothstep(0.40, 0.72, wet)
		var dry_s: float = smoothstep(0.44, 0.14, wet)
		if v == "A":
			# A：分区强度保守
			col2 = col2.lerp(Color(0.196, 0.268, 0.148), wet_s * 0.34)
			col2 = col2.lerp(Color(0.452, 0.412, 0.246), dry_s * 0.30)
		elif v == "B":
			# B：分区强度放大，色相拉开更多
			col2 = col2.lerp(Color(0.170, 0.252, 0.138), wet_s * 0.55)
			col2 = col2.lerp(Color(0.492, 0.436, 0.238), dry_s * 0.52)
		else:
			# C：B 的基础上，把高处整段改成枯黄（山脊明显换色，不再只是加深）
			col2 = col2.lerp(Color(0.170, 0.252, 0.138), wet_s * 0.55)
			col2 = col2.lerp(Color(0.492, 0.436, 0.238), dry_s * 0.52)
			col2 = col2.lerp(Color(0.560, 0.470, 0.238), smoothstep(0.62, 0.90, hn2) * 0.70)
		# 地表材质：碎石带 / 沙洲（40 m 尺度，成片）
		var grav: float = smoothstep(0.60, 0.90, pm2)
		col2 = col2.lerp(Color(0.408, 0.396, 0.362), grav * 0.60)
		# 裸土（7 m 尺度簇内）：只在草稀疏处
		var bare2: float = smoothstep(0.68, 0.96, pm1)
		col2 = col2.lerp(Color(0.352, 0.296, 0.204), bare2 * 0.78)
		# 林地地被：深绿苔藓，压低明度（有树影的地方本来就暗）
		col2 = col2.lerp(Color(0.150, 0.226, 0.118), smoothstep(0.45, 1.30, grove) * 0.55)
		# 陡坡露土（坡面 < 45° 就露，让坡不是一整片草）
		col2 = col2.lerp(Color(0.372, 0.318, 0.226), smoothstep(0.30, 0.62, slope) * 0.45)
		# 河岸湿沙
		if not wg._in_river(x, z) and h < wg.WATER_Y + 1.05:
			col2 = col2.lerp(Color(0.436, 0.402, 0.318), smoothstep(wg.WATER_Y + 1.05, wg.WATER_Y + 0.10, h) * 0.70)
		if h < wg.WATER_Y:
			col2 = col2.lerp(Color(0.13, 0.18, 0.19), 0.65)
		# 只留一层低频明暗（28 m），不要高频碎点——地面干净靠大块，不靠噪点
		var amp2: float = lerpf(1.10, 0.97, hn2)
		amp2 *= 1.0 + wg._n_big.get_noise_2d(x * 2.2 + 71.0, z * 2.2 - 33.0) * 0.10
		col2 = Color(clampf(col2.r * amp2, 0.0, 1.0),
			clampf(col2.g * amp2, 0.0, 1.0), clampf(col2.b * amp2, 0.0, 1.0))
		return col2.srgb_to_linear()

	# 未知配方：返回洋红，避免静默画成黑的
	return Color(1.0, 0.0, 1.0)
