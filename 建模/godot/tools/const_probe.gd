extends SceneTree
# tools/const_probe.gd —— 打印本轮答复要用到的枚举真值 + 顶点色量化精度实测。
# 用法： --headless --path ... --script res://tools/const_probe.gd

func _lin2srgb(c: float) -> float:
	if c <= 0.0031308:
		return c * 12.92
	return 1.055 * pow(c, 1.0 / 2.4) - 0.055

func _init() -> void:
	# --- 枚举：确认 world.tscn 的 tonemap_mode=2 到底是哪一档 ---
	print("ENUM TONE_MAPPER_LINEAR=%d REINHARDT=%d FILMIC=%d ACES=%d AGX=%d" % [
		Environment.TONE_MAPPER_LINEAR, Environment.TONE_MAPPER_REINHARDT,
		Environment.TONE_MAPPER_FILMIC, Environment.TONE_MAPPER_ACES,
		Environment.TONE_MAPPER_AGX])
	print("ENUM CULL_BACK=%d CULL_FRONT=%d CULL_DISABLED=%d" % [
		BaseMaterial3D.CULL_BACK, BaseMaterial3D.CULL_FRONT, BaseMaterial3D.CULL_DISABLED])
	print("ENUM AMBIENT_SKY=%d AMBIENT_DISABLED=%d" % [
		Environment.AMBIENT_SOURCE_SKY, Environment.AMBIENT_SOURCE_DISABLED])
	print("ENUM ARRAY_COMPRESS_ATTR=%d ARRAY_FORMAT_COLOR=%d" % [
		Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES, Mesh.ARRAY_FORMAT_COLOR])

	# --- 顶点色量化精度：把导入后的线性值转回 sRGB hex，看还剩多少档 ---
	for a in ["qt_bridge", "qt_dryrack", "qt_grass"]:
		var p := "res://assets/quad/%s.glb" % a
		if not ResourceLoader.exists(p):
			continue
		var ps := load(p) as PackedScene
		var n := ps.instantiate()
		var mi := _first_mesh(n)
		var m := mi.mesh as ArrayMesh
		var cols: PackedColorArray = m.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
		var uniq := {}
		for c in cols:
			var key := "%.6f_%.6f_%.6f" % [c.r, c.g, c.b]
			if not uniq.has(key):
				uniq[key] = [c.r, c.g, c.b]
		# 每通道可分辨步数（线性域）
		var rs := {}
		for k in uniq:
			rs[snappedf(uniq[k][0], 0.000001)] = true
		print("QUANT %-12s verts=%d uniq_colors=%d uniq_R=%d" % [a, cols.size(), uniq.size(), rs.size()])
		var shown := 0
		for k in uniq:
			var c: Array = uniq[k]
			print("   lin=(%.5f,%.5f,%.5f)  srgb_hex=#%02X%02X%02X  tier_vs_0.5=%.3f" % [
				c[0], c[1], c[2],
				int(round(_lin2srgb(c[0]) * 255.0)),
				int(round(_lin2srgb(c[1]) * 255.0)),
				int(round(_lin2srgb(c[2]) * 255.0)),
				(float(c[0]) / 0.2140411)])  # 0.2140411 = sRGB 0.5 的线性值
			shown += 1
			if shown >= 6:
				break
		n.free()
	quit(0)

func _first_mesh(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D:
		return n as MeshInstance3D
	for i in n.get_child_count():
		var r := _first_mesh(n.get_child(i))
		if r != null:
			return r
	return null
