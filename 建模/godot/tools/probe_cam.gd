extends SceneTree

func _init() -> void:
	var ps: PackedScene = load("res://scenes/world.tscn")
	var w = ps.instantiate()
	root.add_child(w)
	for i in range(500):
		await process_frame
	var iso = w.get_node_or_null("IsoCamera")
	if iso == null:
		print("NO ISO")
		quit(1)
		return
	iso.call("set_mode", 1)
	iso.set("look_pitch", 26.0)
	for i in range(60):
		await process_frame
	var cam: Camera3D = get_root().get_camera_3d()
	var p = w.get_node_or_null("Player")
	print("CAM_POS=", cam.global_position, " rot=", cam.global_rotation)
	print("PLAYER=", p.global_position if p else null)
	print("MODE=", iso.get("mode"), " look_pitch=", iso.get("look_pitch"))
	# 从相机沿 -Z 打 5 条射线看命中什么
	var space := cam.get_world_3d().direct_space_state
	for d in [2.0, 5.0, 10.0, 20.0, 50.0]:
		var q := PhysicsRayQueryParameters3D.create(cam.global_position,
			cam.global_position - cam.global_transform.basis.z * d)
		q.collision_mask = 1
		var hit := space.intersect_ray(q)
		print("ray ", d, " -> ", "HIT " + str((hit["position"] as Vector3).y) if hit else "miss")
	quit(0)
