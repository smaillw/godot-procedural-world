extends SceneTree

# 地形起伏统计：采样 ground_h，给出高度分布 / 坡度分布 / 台地占比
# 用法：& $G --path . --headless --script res://tools/probe_relief.gd

var _n_big: FastNoiseLite
var _n_detail: FastNoiseLite
var _n_lake: FastNoiseLite
var _n_jit: FastNoiseLite
var _n_grove: FastNoiseLite
var _n_rock: FastNoiseLite


func _make_noise(freq: float, octaves: int) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = 20261014
	n.frequency = freq
	n.fractal_octaves = octaves
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	return n


func _initialize() -> void:
	_n_big = _make_noise(0.011, 3)
	_n_detail = _make_noise(0.05, 3)
	_n_lake = _make_noise(0.11, 2)
	_n_jit = _make_noise(0.03, 2)
	_n_grove = _make_noise(0.020, 2)
	_n_rock = _make_noise(0.026, 2)
	var wg = load("res://scripts/world_gen.gd").new()
	wg._n_big = _n_big
	wg._n_detail = _n_detail
	wg._n_lake = _n_lake
	wg._n_jit = _n_jit
	wg._n_grove = _n_grove
	wg._n_rock = _n_rock
	# 微起伏四层（与 world_gen._phase_layers 一致，否则测的是没有微起伏的高度）
	wg._n_mreg = _make_noise(0.0166, 1)
	wg._n_m25 = _make_noise(0.0400, 1)
	wg._n_m11 = _make_noise(0.0909, 1)
	wg._n_m8 = _make_noise(0.1250, 1)
	wg.set_script(load("res://scripts/world_gen.gd"))
	var half := 120.0
	var step := 2.0
	var hs: Array[float] = []
	var slopes: Array[float] = []
	var n := 0
	var x := -half
	while x <= half:
		var z := -half
		while z <= half:
			var h: float = wg.ground_h(x, z)
			hs.append(h)
			var dz: float = (wg.ground_h(x, z + step) - wg.ground_h(x, z - step)) / (2.0 * step)
			var dx: float = (wg.ground_h(x + step, z) - wg.ground_h(x - step, z)) / (2.0 * step)
			slopes.append(sqrt(dx * dx + dz * dz))
			n += 1
			z += step
		x += step
	hs.sort()
	slopes.sort()
	var flat := 0
	var gentle := 0
	var steep := 0
	for s in slopes:
		if s < 0.02:
			flat += 1
		elif s < 0.30:
			gentle += 1
		else:
			steep += 1
	print("RELIEF samples=%d" % n)
	print("H  min=%.2f  p10=%.2f  p50=%.2f  p90=%.2f  max=%.2f" % [
		hs[0], hs[int(n * 0.1)], hs[n / 2], hs[int(n * 0.9)], hs[n - 1]])
	print("H  total_range=%.2f" % (hs[n - 1] - hs[0]))
	print("SLOPE median=%.3f  p90=%.3f  max=%.3f" % [
		slopes[n / 2], slopes[int(n * 0.9)], slopes[n - 1]])
	print("SLOPE flat(<0.02)=%.1f%%  gentle(0.02-0.30)=%.1f%%  steep(>0.30)=%.1f%%" % [
		100.0 * flat / n, 100.0 * gentle / n, 100.0 * steep / n])
	# 高度直方图 8 桶
	var lo: float = hs[0]
	var hi: float = hs[n - 1]
	var bins := PackedInt32Array()
	bins.resize(8)
	for h in hs:
		var bi := int((h - lo) / maxf(0.001, hi - lo) * 8.0)
		bins[clampi(bi, 0, 7)] += 1
	var line := "HIST "
	for i in 8:
		line += "%.1f-%.1f:%4.1f%%  " % [lo + (hi - lo) * i / 8.0, lo + (hi - lo) * (i + 1) / 8.0,
			100.0 * bins[i] / n]
	print(line)
	wg.free()
	quit(0)
