extends SceneTree

# 季节分级自检：打印同一批采样点在四个季节下的地面色。
# 用法：& $G --path . --headless --script res://tools/probe_season.gd

func _mk(freq: float, oct: int, sd: int) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = sd
	n.frequency = freq
	n.fractal_octaves = oct
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	return n


func _initialize() -> void:
	var wg: Node = load("res://scripts/world_gen.gd").new()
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
	wg._init_patch_noise()

	var pts := [Vector2(-4, 2), Vector2(0, 10), Vector2(-20, -5), Vector2(30, 40)]
	for f in [0.5, 1.5, 2.5, 3.5]:
		wg.set_season_f(f)
		var line := "f=%.1f %s |" % [f, str(wg.season_name())]
		for p in pts:
			var h: float = wg.ground_h(p.x, p.y)
			var c: Color = wg._ground_color(p.x, p.y, h)
			var s: Color = c.linear_to_srgb()
			line += " h=%.1f (%.2f,%.2f,%.2f)" % [h, s.r, s.g, s.b]
		print(line)
	wg.free()
	quit(0)
