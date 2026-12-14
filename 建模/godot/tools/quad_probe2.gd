extends SceneTree
## 一次性探针：把 quad 资产的导入结果（surface / LOD 层数 / 材质剔除与顶点色开关）写成文本。
## 用法： Godot … --headless --script res://tools/quad_probe2.gd -- --out=D:/tmp/quad_probe.txt

var _out := "user://quad_probe.txt"

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			_out = a.trim_prefix("--out=")
	var lines: Array = []
	for n in ["qt_tree_broad", "qt_grass", "qt_hut_cottage", "qt_rock_a", "qt_shrub"]:
		var ps: PackedScene = load("res://assets/quad/%s.glb" % n)
		if ps == null:
			lines.append("%s LOAD_FAIL" % n)
			continue
		var root: Node = ps.instantiate()
		var mis: Array = []
		_walk(root, mis)
		for mi in mis:
			var m: Mesh = (mi as MeshInstance3D).mesh
			if m == null:
				continue
			lines.append("%s: surfaces=%d lods=%d lod_thresholds=%s aabb=%s shadows=%d" % [
				n, m.get_surface_count(), m.get_lod_count(),
				str(m.get_lod_threshold(0) if m.get_lod_count() > 0 else -1.0),
				str(m.get_aabb()), (mi as MeshInstance3D).cast_shadow])
			for s in range(m.get_surface_count()):
				var mat: Material = m.surface_get_material(s)
				if mat is BaseMaterial3D:
					var bm := mat as BaseMaterial3D
					lines.append("   s%d mat=%s cull=%d vcol_albedo=%s srgb=%s shade=%d rough=%.2f double=%s" % [
						s, bm.resource_name, bm.cull_mode, str(bm.vertex_color_use_as_albedo),
						str(bm.vertex_color_is_srgb), bm.shading_mode, bm.roughness,
						str(bm.cull_mode == BaseMaterial3D.CULL_DISABLED)])
				else:
					lines.append("   s%d mat=%s (not BaseMaterial3D)" % [s, str(mat)])
		root.free()
	lines.append("PROBE_DONE")
	var f := FileAccess.open(_out, FileAccess.WRITE)
	if f != null:
		f.store_string("\n".join(lines))
		f.close()
	print("WROTE " + ProjectSettings.globalize_path(_out))
	quit(0)

func _walk(n: Node, out: Array) -> void:
	if n is MeshInstance3D:
		out.append(n)
	for c in n.get_children():
		_walk(c, out)
