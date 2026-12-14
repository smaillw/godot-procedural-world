extends SceneTree
# 用法：--headless --script res://tools/place_dump.gd -- <out.txt> [cx,cz] [radius]
# 载入 world.tscn，等生成跑完，导出指定点附近每个 MeshInstance3D 的资源键/位置/缩放/包围盒。

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var out_path := "/tmp/place_dump.txt"
	if args.size() > 0:
		out_path = args[0]
	var cx := 0.0
	var cz := 0.0
	var rad := 40.0
	if args.size() > 1:
		var p := String(args[1]).split(",")
		if p.size() >= 2:
			cx = float(p[0])
			cz = float(p[1])
	if args.size() > 2:
		rad = float(args[2])

	var ps := load("res://scenes/world.tscn") as PackedScene
	var scene := ps.instantiate()
	root.add_child(scene)

	# 世界是分帧生成的：等 MultiMesh 数量稳定（最多 1200 帧）
	var last := -1
	var stable := 0
	for i in range(1200):
		await process_frame
		var n := 0
		_walk_count(scene, n)
		var c := _count_mm(scene)
		if c > 0 and c == last:
			stable += 1
			if stable >= 30:
				break
		else:
			stable = 0
			last = c
		if i >= 1100:
			break

	var lines: Array[String] = []
	lines.append("# place_dump  center=(%.1f,%.1f)  radius=%.1f" % [cx, cz, rad])
	var items: Array = []
	_collect(scene, items, cx, cz, rad)
	items.sort_custom(func(a, b): return a["d"] < b["d"])
	for it in items:
		lines.append("%-22s pos=(%7.2f,%7.2f,%7.2f) d=%6.2f rot_y=%6.1f scale=(%.2f,%.2f,%.2f) size=(%.2f,%.2f,%.2f)" % [
			it["key"], it["p"].x, it["p"].y, it["p"].z, it["d"], rad_to_deg(it["rot"]),
			it["s"].x, it["s"].y, it["s"].z, it["size"].x, it["size"].y, it["size"].z])
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	f.store_string("\n".join(lines) + "\n")
	f.close()
	print("PLACE_DUMP n=%d -> %s" % [items.size(), out_path])
	quit(0)


func _walk_count(_n: Node, _x: int) -> void:
	pass


func _count_mm(n: Node) -> int:
	var c := 0
	if n is MultiMeshInstance3D:
		c += 1
	for ch in n.get_children():
		c += _count_mm(ch)
	return c


func _collect(n: Node, out: Array, cx: float, cz: float, rad: float) -> void:
	if n is MultiMeshInstance3D:
		var mmi := n as MultiMeshInstance3D
		var mm := mmi.multimesh
		if mm:
			var kg := String(mmi.name)
			for i in range(mm.instance_count):
				var xf := mm.get_instance_transform(i)
				var p := mmi.global_transform * xf.origin
				var d := Vector2(p.x - cx, p.z - cz).length()
				if d <= rad:
					var sz := Vector3.ZERO
					if mm.mesh:
						sz = mm.mesh.get_aabb().size
					out.append({
						"key": "%s#%d" % [kg, i], "p": p, "d": d,
						"rot": (mmi.global_transform * xf).basis.get_euler().y,
						"s": xf.basis.get_scale(), "size": sz,
					})
	elif n is MeshInstance3D:
		var mi := n as MeshInstance3D
		var key := String(mi.get_meta("asset_key", mi.name))
		var p := mi.global_position
		var d := Vector2(p.x - cx, p.z - cz).length()
		if d <= rad:
			var sz := Vector3.ZERO
			if mi.mesh:
				sz = mi.mesh.get_aabb().size
			out.append({
				"key": key, "p": p, "d": d, "rot": mi.global_rotation.y,
				"s": mi.global_transform.basis.get_scale(), "size": sz,
			})
	for ch in n.get_children():
		_collect(ch, out, cx, cz, rad)