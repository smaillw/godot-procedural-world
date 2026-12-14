extends SceneTree

func _init() -> void:
	var ps: PackedScene = load("res://scenes/world.tscn")
	var w = ps.instantiate()
	root.add_child(w)
	for i in range(700):
		await process_frame
	var p = w.get_node_or_null("Player")
	if p == null:
		print("NO PLAYER")
		quit(1)
		return
	var space: PhysicsDirectSpaceState3D = p.get_world_3d().direct_space_state
	var bad := 0
	for i in range(120):
		await process_frame
		# 脚下射线：从 origin+1 往下 3m
		var from: Vector3 = p.global_position + Vector3(0, 1.0, 0)
		var q := PhysicsRayQueryParameters3D.create(from, from + Vector3(0, -3.0, 0))
		q.collision_mask = 1
		q.exclude = [p.get_rid()]
		var hit: Dictionary = space.intersect_ray(q)
		if hit.is_empty():
			print("frame ", i, " NO GROUND under player at ", p.global_position)
			bad += 1
			continue
		var gy: float = (hit["position"] as Vector3).y
		var sink: float = gy - p.global_position.y
		if i % 30 == 0 or sink > 0.2:
			print("frame %d origin_y=%.3f ground_y=%.3f sink=%.3f" % [i, p.global_position.y, gy, sink])
		if sink > 0.2:
			bad += 1
	print("FOOTCHECK done bad=", bad)
	quit(0)
