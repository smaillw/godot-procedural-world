extends SceneTree
# tools/vcol_compare.gd —— 引擎侧 COLOR_0 与 GLB 内原始 float 值的对照，
# 并验证「运行时自建 ArrayMesh 的顶点色是否能原样读回」（判定引擎是否 8bit 量化）。
# 用法： --headless --path ... --script res://tools/vcol_compare.gd

func _init() -> void:
	# ---- 1. 运行时自建网格：看读回是否被量化 ----
	var tests := [0.5, 0.501, 0.05098039215686274, 0.05, 0.7, 0.063048258]
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	var verts := PackedVector3Array([
		Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 1, 0),
		Vector3(1, 0, 0), Vector3(1, 1, 0), Vector3(0, 1, 0)])
	arr[Mesh.ARRAY_VERTEX] = verts
	var cols := PackedColorArray()
	for i in 6:
		var v: float = float(tests[i % tests.size()])
		cols.append(Color(v, v, v, 1.0))
	arr[Mesh.ARRAY_COLOR] = cols
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var back: PackedColorArray = am.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
	print("RT_READBACK fmt=0x%x" % am.surface_get_format(0))
	for i in 6:
		var c: Color = back[i]
		print("RT  in=%.9f  out=%.9f  x255=%.4f  is_n_over_255=%s" % [
			float(tests[i % tests.size()]), c.r, c.r * 255.0,
			str(absf(c.r * 255.0 - roundf(c.r * 255.0)) < 1e-4)])

	# ---- 2. 导入资产：引擎侧全量唯一色 ----
	var ps := load("res://assets/quad/qt_grass.glb") as PackedScene
	var n := ps.instantiate()
	var mi := _first_mesh(n)
	var m := mi.mesh as ArrayMesh
	var ecols: PackedColorArray = m.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
	var uniq := {}
	for c in ecols:
		uniq["%.7f_%.7f_%.7f" % [c.r, c.g, c.b]] = Vector3(c.r, c.g, c.b)
	var keys := uniq.keys()
	keys.sort()
	print("ENGINE_UNIQ %d (of %d verts)" % [keys.size(), ecols.size()])
	for k in keys:
		var v: Vector3 = uniq[k]
		print("ENG %.9f %.9f %.9f   x255=(%.3f,%.3f,%.3f)" % [
			v.x, v.y, v.z, v.x * 255.0, v.y * 255.0, v.z * 255.0])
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
