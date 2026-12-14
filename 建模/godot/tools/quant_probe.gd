extends SceneTree
# tools/quant_probe.gd —— 对比 force_disable_compression true/false 两条导入路径下，
# COLOR_0 的顶点色量化精度（8bit/通道 vs float）以及是否带 ARRAY_FLAG_COMPRESS_ATTRIBUTES。
# 用法： --headless --path ... --script res://tools/quant_probe.gd

func _init() -> void:
	for p in ["res://assets/quad/qt_grass.glb", "res://assets/_probe/qt_grass.glb"]:
		if not ResourceLoader.exists(p):
			print("Q missing %s" % p)
			continue
		var ps := load(p) as PackedScene
		var n := ps.instantiate()
		var mi := _first_mesh(n)
		var m := mi.mesh as ArrayMesh
		var fmt := m.surface_get_format(0)
		var comp := (fmt & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES) != 0
		var cols: PackedColorArray = m.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
		var uniq := {}
		for c in cols:
			uniq["%.7f_%.7f_%.7f" % [c.r, c.g, c.b]] = [c.r, c.g, c.b]
		# 把线性值转 sRGB 8bit，看能否精确回读色板 hex（无量化误差）
		var exact := 0
		var maxerr := 0.0
		for k in uniq:
			var c: Array = uniq[k]
			var s := [_l2s(c[0]), _l2s(c[1]), _l2s(c[2])]
			var r8 := roundf(s[0] * 255.0) / 255.0
			var e := absf(_s2l(r8) - float(c[0]))
			maxerr = maxf(maxerr, e)
			if e < 0.00002:
				exact += 1
		print("Q %-34s compress_flag=%s verts=%d uniq=%d srgb_exact=%d/%d max_lin_err=%.6f sample=%s" % [
			p, str(comp), cols.size(), uniq.size(), exact, uniq.size(), maxerr,
			str(uniq.values()[0])])
		n.free()
	quit(0)

func _l2s(c: float) -> float:
	if c <= 0.0031308:
		return c * 12.92
	return 1.055 * pow(c, 1.0 / 2.4) - 0.055

func _s2l(c: float) -> float:
	if c <= 0.04045:
		return c / 12.92
	return pow((c + 0.055) / 1.055, 2.4)

func _first_mesh(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D:
		return n as MeshInstance3D
	for i in n.get_child_count():
		var r := _first_mesh(n.get_child(i))
		if r != null:
			return r
	return null
