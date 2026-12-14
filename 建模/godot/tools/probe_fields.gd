extends SceneTree

# 导出地形"场"数据（供 python 做快速构图预演，不渲染、秒级）
# 用法：& $G --path . --headless --script res://tools/probe_fields.gd -- <outdir>
#
# 为什么这么绕：FastNoiseLite 的噪声值在 python 里没法复现，
# 所以所有"原料"（高度、坡度、遮罩、候选微起伏噪声）都在 Godot 里采样导出，
# python 只做"配方试算"（加减乘、阈值、平滑），最后把选中的配方写回 GDScript。
# 这样预演图与游戏里最终结果同源，不会出现"预览好看、上机不对"。

const N := 241          # 241x241，1 m 一格，覆盖 -120..120
const HALF := 120.0


func _mk(freq: float, oct: int, seed_v: int) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = seed_v
	n.frequency = freq
	n.fractal_octaves = oct
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	return n


func _initialize() -> void:
	var wg = load("res://scripts/world_gen.gd").new()
	wg._n_big = _mk(0.011, 3, 20261014)
	wg._n_detail = _mk(0.05, 3, 20261014)
	wg._n_lake = _mk(0.11, 2, 20261014)
	wg._n_jit = _mk(0.03, 2, 20261014)
	wg._n_grove = _mk(0.020, 2, 20261014)
	wg._n_rock = _mk(0.026, 2, 20261014)

	# 候选微起伏噪声：单倍频（oct=1），波长 25 / 16 / 11 / 8 m。
	# oct=1 才有干净的大土包；oct=2 自带一半波长的细节，叠上去就是"满图鱼鳞"。
	var micro := [_mk(0.040, 1, 771), _mk(0.0625, 1, 772), _mk(0.0909, 1, 773), _mk(0.125, 1, 774)]
	# 区域遮罩：60 m 波长的纯净低频，决定"这一片坑洼、那一片平"。
	var region := _mk(0.0166, 1, 881)

	var outdir: String = OS.get_cmdline_user_args()[0]
	var rows_h := PackedStringArray()
	var rows_s := PackedStringArray()
	var rows_g := PackedStringArray()
	var rows_p := PackedStringArray()
	var rows_r := PackedStringArray()
	var rows_m: Array = []
	for i in micro.size():
		rows_m.append(PackedStringArray())

	for iz in N:
		var z: float = -HALF + iz * (2.0 * HALF / float(N - 1))
		var rh := PackedStringArray()
		var rs := PackedStringArray()
		var rg := PackedStringArray()
		var rp := PackedStringArray()
		var rr := PackedStringArray()
		var rm: Array = []
		for i in micro.size():
			rm.append(PackedStringArray())
		for ix in N:
			var x: float = -HALF + ix * (2.0 * HALF / float(N - 1))
			rh.append("%.3f" % wg.ground_h(x, z))
			rs.append("%.4f" % wg._slope_tan(x, z))
			rg.append("%.4f" % (wg._n_grove.get_noise_2d(x, z) * 0.5 + 0.5))
			rp.append("%.4f" % wg._patch_mask(x, z, 1))
			rr.append("%.4f" % region.get_noise_2d(x, z))
			for i in micro.size():
				rm[i].append("%.4f" % micro[i].get_noise_2d(x, z))
		rows_h.append(",".join(rh))
		rows_s.append(",".join(rs))
		rows_g.append(",".join(rg))
		rows_p.append(",".join(rp))
		rows_r.append(",".join(rr))
		for i in micro.size():
			rows_m[i].append(",".join(rm[i]))

	var files := {
		"h.csv": rows_h,
		"slope.csv": rows_s,
		"grove.csv": rows_g,
		"patch.csv": rows_p,
		"region.csv": rows_r,
	}
	for k in files.keys():
		var f := FileAccess.open(outdir + "/" + k, FileAccess.WRITE)
		f.store_string("\n".join(files[k]))
		f.close()
	for i in micro.size():
		var f2 := FileAccess.open(outdir + "/micro%d.csv" % i, FileAccess.WRITE)
		f2.store_string("\n".join(rows_m[i]))
		f2.close()
	print("FIELDS_WRITTEN %s n=%d" % [outdir, N])
	wg.free()
	quit(0)
