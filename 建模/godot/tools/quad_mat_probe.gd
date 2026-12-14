extends Node
## 直接读 GLB 导入后的材质状态：vcol / srgb / cull / 材质类型 / 是否共享。
## 这是「块面资产导入后到底能不能正确显示顶点色」的唯一权威判据。

func _ready() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var names := ["qt_tree_broad", "qt_hut_cottage", "qt_grass", "qt_rock_a", "qt_tile_grass"]
	var ids := {}
	for nm in names:
		var path := "res://assets/quad/%s.glb" % nm
		var ps: PackedScene = load(path)
		if ps == null:
			print("MATP %s LOAD_FAIL" % nm)
			continue
		var root := ps.instantiate()
		var mis: Array = []
		_collect(root, mis)
		for mi in mis:
			var mesh: Mesh = (mi as MeshInstance3D).mesh
			for s in range(mesh.get_surface_count()):
				var m := mesh.surface_get_material(s)
				var cls := "null"
				var vca := "n/a"
				var srgb := "n/a"
				var cull := "n/a"
				var sdiff := "n/a"
				var rough := "n/a"
				var mmode := "n/a"
				if m != null:
					cls = m.get_class()
					ids[m.get_instance_id()] = true
					if m is BaseMaterial3D:
						var bm := m as BaseMaterial3D
						vca = str(bm.vertex_color_use_as_albedo)
						srgb = str(bm.vertex_color_is_srgb)
						cull = str(bm.cull_mode)
						sdiff = str(bm.diffuse_mode)
						rough = "%.2f" % bm.roughness
						mmode = str(bm.metallic)
					elif m is ShaderMaterial:
						var sm := m as ShaderMaterial
						cls = "ShaderMaterial(%s)" % sm.shader.resource_path if sm.shader else "ShaderMaterial(no-shader)"
				print("MATP %-16s surf=%d/%d res=%s cls=%s vca=%s srgb=%s cull=%s diffuse=%s rough=%s metal=%s" % [
					nm, s, mesh.get_surface_count(), m.resource_path if m != null else "-",
					cls, vca, srgb, cull, sdiff, rough, mmode])
		root.free()
	print("MATP distinct_material_objects=%d" % ids.size())

	# 顺带确认：同一 .glb 连续 load 两次拿到的是否为同一 Mesh 资源（决定 MultiMesh 能否共享材质）
	var a: PackedScene = load("res://assets/quad/qt_grass.glb")
	var b: PackedScene = load("res://assets/quad/qt_grass.glb")
	print("MATP same_packedscene=%s" % str(a == b))
	get_tree().quit()

func _collect(n: Node, out: Array) -> void:
	if n is MeshInstance3D:
		out.append(n)
	for c in n.get_children():
		_collect(c, out)
