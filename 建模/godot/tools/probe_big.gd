extends SceneTree
# 临时：列出世界 AABB 最大的 MeshInstance3D（找“巨板”真身）
func _initialize() -> void:
	var sc = load("res://scenes/world.tscn").instantiate()
	root.add_child(sc)
	var last := -1
	var stable := 0
	for i in range(1100):
		var c := _count(sc)
		if c > 0 and c == last:
			stable += 1
			if stable >= 30:
				break
		else:
			stable = 0
			last = c
		await process_frame
	var out: Array = []
	_collect(sc, out)
	out.sort_custom(func(a, b): return a[0] > b[0])
	print("BIG_MESH n=%d" % out.size())
	for r in out.slice(0, 25):
		print("size=%.2f  aabb_min=(%.2f,%.2f,%.2f) max=(%.2f,%.2f,%.2f)  %s" % r)
	quit()

func _count(n: Node) -> int:
	var c := 0
	if n is MultiMeshInstance3D:
		var mm := (n as MultiMeshInstance3D).multimesh
		c += mm.instance_count if mm else 0
	c += 1 if n is MeshInstance3D else 0
	for ch in n.get_children():
		c += _count(ch)
	return c

func _collect(n: Node, out: Array) -> void:
	if n is MeshInstance3D and not (n is MultiMeshInstance3D):
		var mi := n as MeshInstance3D
		if mi.mesh:
			var ab: AABB = (mi.global_transform * mi.mesh.get_aabb())
			var s := maxf(ab.size.x, maxf(ab.size.y, ab.size.z))
			if s > 4.0:
				out.append([s, ab.position.x, ab.position.y, ab.position.z, ab.end.x, ab.end.y, ab.end.z, String(mi.get_path())])
	for ch in n.get_children():
		_collect(ch, out)