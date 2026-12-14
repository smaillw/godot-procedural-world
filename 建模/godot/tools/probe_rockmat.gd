
extends SceneTree

func _init() -> void:
	var ps: PackedScene = load("res://scenes/world.tscn")
	var w = ps.instantiate()
	root.add_child(w)
	# 强制 spring
	var wg = w.get_node_or_null("WorldGen")
	if wg == null:
		for c in w.get_children():
			if c.has_method("set_season_f"):
				wg = c
				break
	if wg != null:
		wg.call("set_season_f", 0.5)
		wg.call("_apply_season_to_scene")
	for i in range(700):
		await process_frame
	var seen := {}
	for n in walk(w):
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			var nm := String(mi.name).to_lower()
			if nm.begins_with("qt_rock") and mi.mesh != null and not seen.has(mi.mesh):
				seen[mi.mesh] = true
				var sm: Material = mi.mesh.surface_get_material(0)
				var info: String = "%s mat=%s" % [nm, sm.get_class()]
				if sm is ShaderMaterial:
					var shm := sm as ShaderMaterial
					info += " snow=%s tint=%s" % [str(shm.get_shader_parameter("snow_amt")), str(shm.get_shader_parameter("tint"))]
				elif sm is StandardMaterial3D:
					var std := sm as StandardMaterial3D
					info += " albedo=%s rough=%.2f" % [str(std.albedo_color), std.roughness]
				print("RK ", info)
	quit(0)

func walk(n: Node) -> Array:
	var out := [n]
	for c in n.get_children():
		out.append_array(walk(c))
	return out
