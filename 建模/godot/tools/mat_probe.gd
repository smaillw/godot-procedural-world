extends SceneTree
# tools/mat_probe.gd —— 读导入后 GLB 的材质属性，确认 vertex_color_* 默认值、
# 材质资源是否被多实例共享，以及是否逐面独立材质。
# 用法： --headless --path ... --script res://tools/mat_probe.gd

func _init() -> void:
	var p := "res://assets/quad/qt_bridge.glb"
	var ps := load(p) as PackedScene
	var n := ps.instantiate()
	var mi := _first_mesh(n)
	var m := mi.mesh as ArrayMesh
	for s in range(m.get_surface_count()):
		var mat := mi.get_active_material(s) as BaseMaterial3D
		if mat == null:
			print("MAT %s surf=%d non-BaseMaterial3D" % [p, s])
			continue
		print("MAT surf=%d res=%s id=%d use_as_albedo=%s is_srgb=%s cull=%d rough=%.2f metallic=%.2f shading=%d" % [
			s, mat.resource_path, mat.get_instance_id(),
			str(mat.vertex_color_use_as_albedo), str(mat.vertex_color_is_srgb),
			mat.cull_mode, mat.roughness, mat.metallic, mat.shading_mode])
		print("MAT   albedo_color=%s specular=%.2f specular_mode=%d rim=%s backlight=%s" % [
			str(mat.albedo_color), mat.metallic_specular, mat.specular_mode,
			str(mat.rim_enabled), str(mat.backlight_enabled)])
	# 两个实例之间是否共享同一个材质 RID
	var mi2 := _first_mesh(ps.instantiate())
	var a := mi.get_active_material(0)
	var b := mi2.get_active_material(0)
	print("MAT_SHARED same_instance=%s" % str(a == b))
	n.free()
	mi2.get_parent().free()
	quit(0)

func _first_mesh(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D:
		return n as MeshInstance3D
	for i in n.get_child_count():
		var r := _first_mesh(n.get_child(i))
		if r != null:
			return r
	return null
