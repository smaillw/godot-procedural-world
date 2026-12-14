extends SceneTree

func _initialize() -> void:
	var w = load("res://scripts/world_gen.gd").new()
	w._n_big = w._make_noise(0.011, 3)
	w._n_detail = w._make_noise(0.05, 3)
	w._n_lake = w._make_noise(0.11, 2)
	w._n_jit = w._make_noise(0.03, 2)
	w._n_grove = w._make_noise(0.020, 2)
	w._n_rock = w._make_noise(0.026, 2)
	print("WATER_Y=", w.WATER_Y)
	for x in [-84, -60, -30, 0, 30, 60, 84]:
		var s := "x=%d: " % x
		for z in [-30, -26, -24, -22, -20, -18, -16, -14, -10]:
			s += "z%d=%+.2f " % [z, w.ground_h(x, z)]
		print(s)
	print("--- river ends ---")
	for x in [-96, -92, -88, 88, 92, 96]:
		print("x=%d z=-21 y=%+.2f in_river=%s" % [x, w.ground_h(x, -21.0), str(w._in_river(-21.0))])
	quit()
