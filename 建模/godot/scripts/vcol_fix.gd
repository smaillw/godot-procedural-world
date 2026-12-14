extends Node3D
## 挂到陈列/独立场景根节点：给所有子网格材质强制开启顶点色。
## GLB 几何带 COLOR_0 时，Godot glTF 导入器偶发不自动设置
## vertex_color_use_as_albedo（材质会显示白模）；无 COLOR_0 的材质
## 开启后采样白色，与其本色相乘不变，无副作用。

func _ready() -> void:
	var fixed := 0
	for mi in find_children("*", "MeshInstance3D", true, false):
		var m3 := mi as MeshInstance3D
		if m3 == null or m3.mesh == null:   # 空 mesh 会让 get_surface_count() 抛错
			continue
		for s in range(m3.mesh.get_surface_count()):
			var mat: Material = m3.mesh.surface_get_material(s)
			if mat is StandardMaterial3D:
				(mat as StandardMaterial3D).vertex_color_use_as_albedo = true
				fixed += 1
	# 原先完全静默：现在把"顶点色实际生效在几个 surface"打出来，便于与实例数对账
	print("[vcol_fix] 顶点色材质 surface 数=", fixed)
