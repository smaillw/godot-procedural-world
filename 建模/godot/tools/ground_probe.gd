extends SceneTree
# 快速地面高度探针：--script res://tools/ground_probe.gd -- x1,z1 x2,z2 ...

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var scene := (load("res://scenes/world.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	await process_frame
	for a in args:
		var p := String(a).split(",")
		if p.size() < 2:
			continue
		var x := float(p[0])
		var z := float(p[1])
		print("G %.1f %.1f -> %.3f  water=%s" % [x, z, float(scene.call("ground_h", x, z)),
			str(bool(scene.call("is_water_at", x, z))) if scene.has_method("is_water_at") else "?"])
	quit(0)
