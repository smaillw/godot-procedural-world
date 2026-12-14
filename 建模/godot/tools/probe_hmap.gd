extends SceneTree

# 导出整张地形高度网格（供 python 画山体阴影图）
# 用法：& $G --path . --headless --script res://tools/probe_hmap.gd -- <out.txt>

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
	var out: String = OS.get_cmdline_user_args()[0]
	var n := 241
	var half := 120.0
	var lines := PackedStringArray()
	for iz in n:
		var z: float = -half + iz * (2.0 * half / float(n - 1))
		var row := PackedStringArray()
		for ix in n:
			var x: float = -half + ix * (2.0 * half / float(n - 1))
			row.append("%.3f" % wg.ground_h(x, z))
		lines.append(",".join(row))
	var f := FileAccess.open(out, FileAccess.WRITE)
	f.store_string("\n".join(lines))
	f.close()
	print("HMAP_WRITTEN %s %dx%d" % [out, n, n])
	wg.free()
	quit(0)
