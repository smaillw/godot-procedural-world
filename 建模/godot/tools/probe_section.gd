extends SceneTree

# 输出地形剖面采样（给 python 画图用）
# 用法：& $G --path . --headless --script res://tools/probe_section.gd -- <out.txt>

func _mk(freq: float, oct: int) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = 20261014
	n.frequency = freq
	n.fractal_octaves = oct
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	return n


func _initialize() -> void:
	var wg = load("res://scripts/world_gen.gd").new()
	wg._n_big = _mk(0.011, 3)
	wg._n_detail = _mk(0.05, 3)
	wg._n_lake = _mk(0.11, 2)
	wg._n_jit = _mk(0.03, 2)
	wg._n_grove = _mk(0.020, 2)
	wg._n_rock = _mk(0.026, 2)
	wg._n_mreg = _mk(0.0166, 1)
	wg._n_m25 = _mk(0.0400, 1)
	wg._n_m11 = _mk(0.0909, 1)
	wg._n_m8 = _mk(0.1250, 1)
	var out := ""
	if OS.get_cmdline_user_args().size() > 0:
		out = OS.get_cmdline_user_args()[0]
	var lines := PackedStringArray()
	# 4 条纵向剖面 x = -60, -20, 20, 60，z 从 -120 到 120
	for xv in [-60.0, -20.0, 20.0, 60.0]:
		var z := -120.0
		while z <= 120.0:
			lines.append("%.1f,%.1f,%.3f" % [xv, z, wg.ground_h(xv, z)])
			z += 1.0
	if out != "":
		var f := FileAccess.open(out, FileAccess.WRITE)
		f.store_string("\n".join(lines))
		f.close()
		print("SECTION_WRITTEN %s lines=%d" % [out, lines.size()])
	wg.free()
	quit(0)
