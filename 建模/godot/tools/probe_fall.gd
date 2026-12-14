extends SceneTree
# 临时探针：把 world 生成一遍后，找出 props/fall 实例的世界坐标与包围盒
# 用法： Godot --headless --path <proj> --script res://probe_fall.gd

func _initialize() -> void:
	var wg = load("res://scripts/world_gen.gd").new()
	root.add_child(wg)
	await process_frame
	await process_frame
	var found := 0
	for n in wg.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = n
		if mi.mesh == null:
			continue
		var aabb: AABB = mi.get_aabb()
		var g: AABB = mi.global_transform * aabb
		# 宽的立面：高度 > 1.5 且 宽 > 3 的，打印出来看是不是瀑布
		var sz: Vector3 = g.size
		var c: Vector3 = g.get_center()
		if c.distance_to(Vector3(-18, 0, -24.6)) < 9.0:
			print("[fall?] node=", mi.name, " res=", mi.mesh.resource_path,
				" ctr=", c, " size=", sz, " y=[", g.position.y, ",", g.position.y + sz.y, "]")
			found += 1
	print("[probe_fall] near_count=", found)
	quit()
