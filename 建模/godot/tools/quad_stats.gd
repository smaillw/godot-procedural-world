extends SceneTree
## quad 资产体检：把 assets/quad 下每个 .glb 的网格数据（surface / 顶点 / 三角 / LOD 数 /
## AABB / 材质剔除与顶点色开关）打成一 TSV，供预算表与导入预设核对使用。
## 用法： Godot_v4.7.2-stable_win64_console.exe --path D:/游戏/建模/godot --headless \
##          --script res://tools/quad_stats.gd

func _init() -> void:
	var dir := DirAccess.open("res://assets/quad")
	if dir == null:
		print("NO_DIR")
		quit(2)
		return
	var names: Array = []
	dir.list_dir_begin()
	var fn := dir.get_next()
	while fn != "":
		if fn.ends_with(".glb"):
			names.append(fn)
		fn = dir.get_next()
	names.sort()
	print("asset\tsurf\tverts\ttris\tlods\tsize_x\tsize_y\tsize_z\tcull\tvcol_albedo\tsrgb\tshading\tmat")
	for n in names:
		var ps: PackedScene = load("res://assets/quad/" + n)
		if ps == null:
			print("%s\tLOAD_FAIL" % n)
			continue
		var root: Node = ps.instantiate()
		var mis: Array = []
		_walk(root, mis)
		for mi in mis:
			var m: Mesh = (mi as MeshInstance3D).mesh
			if m == null:
				continue
			var aabb: AABB = m.get_aabb()
			for s in range(m.get_surface_count()):
				var arr: Array = m.surface_get_arrays(s)
				var verts: int = 0
				if arr[Mesh.ARRAY_VERTEX] != null:
					verts = (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
				var idx: int = 0
				if arr[Mesh.ARRAY_INDEX] != null:
					idx = (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size()
				var mat: Material = m.surface_get_material(s)
				var cull := -1
				var va := false
				var srgb := false
				var shade := -1
				var mn := "?"
				if mat is BaseMaterial3D:
					var bm := mat as BaseMaterial3D
					cull = int(bm.cull_mode)
					va = bm.vertex_color_use_as_albedo
					srgb = bm.vertex_color_is_srgb
					shade = int(bm.shading_mode)
					mn = bm.resource_name
				print("%s\t%d\t%d\t%d\t%d\t%.2f\t%.2f\t%.2f\t%d\t%s\t%s\t%d\t%s" % [
					n, s, verts, idx / 3, m.get_lod_count(),
					aabb.size.x, aabb.size.y, aabb.size.z,
					cull, str(va), str(srgb), shade, mn])
		root.free()
		# 资源本身在导入缓存里，不能 free；交给引擎退出时清理
	print("QUAD_STATS_DONE")
	quit(0)

func _walk(n: Node, out: Array) -> void:
	if n is MeshInstance3D:
		out.append(n)
	for c in n.get_children():
		_walk(c, out)
