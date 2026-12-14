extends SceneTree
## 第三人称为什么被"顶"到 2.8 m？查注视点后方是否被地形挡住。

var _w: Node = null
var _f := 0

func _initialize() -> void:
	_w = (load("res://scenes/world.tscn") as PackedScene).instantiate()
	root.add_child(_w)

func _process(_d: float) -> bool:
	_f += 1
	if _f < 700:
		return false
	var p := _w.get_node_or_null("Player") as Node3D
	var wg = _w
	var space := p.get_world_3d().direct_space_state
	var base := p.global_position
	print("PROBE base=", base)
	for dz in [2.0, 4.0, 6.0, 8.0, 10.0]:
		for dy in [1.3, 1.9, 2.5]:
			var tgt := base + Vector3(0.72, dy, 0.0)
			var to := base + Vector3(0.72, dy + dz * 0.208, dz * 0.978)
			var q := PhysicsRayQueryParameters3D.create(tgt, to)
			q.collision_mask = 1
			var hit := space.intersect_ray(q)
			if hit.is_empty():
				print("PROBE dz=%.1f dy=%.1f -> clear" % [dz, dy])
			else:
				print("PROBE dz=%.1f dy=%.1f -> HIT at %.2f m : %s" %
					[dz, dy, tgt.distance_to(hit["position"]), str(hit["collider"])])
	quit(0)
	return true
