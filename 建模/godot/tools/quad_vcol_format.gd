extends SceneTree
# tools/quad_vcol_format.gd —— 读 quad 资产导入后的 surface 格式标志，判断顶点色
# 在 Godot 侧是「压缩成 8bit/通道」还是「保留 float」，以及是否带 ARRAY_FLAG_COMPRESS_ATTRIBUTES。
# 用法： Godot_v4.7.2-stable_win64_console.exe --headless --path "D:\游戏\建模\godot" --script res://tools/quad_vcol_format.gd

func _init() -> void:
	var dir := DirAccess.open("res://assets/quad")
	if dir == null:
		print("FMT_FAIL dir")
		quit(3)
		return
	var files := 0
	for fn in dir.get_files():
		if not fn.ends_with(".glb"):
			continue
		var p := "res://assets/quad/%s" % fn
		var ps := load(p) as PackedScene
		if ps == null:
			print("FMT_LOAD_FAIL %s" % p)
			continue
		var n := ps.instantiate()
		var mi := _first_mesh(n)
		if mi == null or mi.mesh == null:
			print("FMT_NOMESH %s" % fn)
			n.free()
			continue
		var m := mi.mesh as ArrayMesh
		for s in range(m.get_surface_count()):
			var fmt := m.surface_get_format(s)
			var has_col := (fmt & Mesh.ARRAY_FORMAT_COLOR) != 0
			var comp := (fmt & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES) != 0
			var cols: PackedColorArray = m.surface_get_arrays(s)[Mesh.ARRAY_COLOR] if has_col else PackedColorArray()
			var mx := 0.0
			var mn := 9.0
			for c in cols:
				mx = maxf(mx, maxf(c.r, maxf(c.g, c.b)))
				mn = minf(mn, minf(c.r, minf(c.g, c.b)))
			print("FMT %-22s surf=%d fmt=0x%x has_color=%s compress_flag=%s verts=%d lin_min=%.4f lin_max=%.4f alpha=%.2f" % [
				fn, s, fmt, str(has_col), str(comp), cols.size(), mn, mx,
				(cols[0].a if cols.size() > 0 else -1.0)])
		if files == 0:
			# 附带打印一个 UV 检查：quad 集应当没有 UV
			var fmt0 := m.surface_get_format(0)
			print("FMT_UV_FLAG %s has_uv=%s has_normal=%s" % [
				fn, str((fmt0 & Mesh.ARRAY_FORMAT_TEX_UV) != 0),
				str((fmt0 & Mesh.ARRAY_FORMAT_NORMAL) != 0)])
		files += 1
		n.free()
		if files >= 4:
			break
	print("FMT_DONE files=%d" % files)
	quit(0)


func _first_mesh(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D:
		return n as MeshInstance3D
	for i in n.get_child_count():
		var r := _first_mesh(n.get_child(i))
		if r != null:
			return r
	return null
