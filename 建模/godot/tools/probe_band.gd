extends SceneTree
func _initialize() -> void:
	var wg = load("res://scripts/world_gen.gd")
	var s = wg.new()
	s._n_big = s._make_noise(0.011, 3)
	s._n_detail = s._make_noise(0.05, 3)
	s._n_lake = s._make_noise(0.11, 2)
	s._n_jit = s._make_noise(0.03, 2)
	s._n_grove = s._make_noise(0.020, 2)
	s._n_rock = s._make_noise(0.026, 2)
	var z: float = -118.0
	var prev: float = s.ground_h(0.0, z)
	var worst: float = 0.0
	var worst_z: float = z
	while z <= 116.0:
		z += 0.25
		var h: float = s.ground_h(0.0, z)
		var d: float = absf(h - prev)
		var sl: float = rad_to_deg(atan(d / 0.25))
		if sl > worst:
			worst = sl
			worst_z = z
		prev = h
	print("MAX SLOPE %.1f deg at z=%.2f" % [worst, worst_z])
	for zb in [-40.0, -31.0, -47.0, -55.0, -64.0, -76.0]:
		var line: String = "z0=%.0f:" % zb
		var zz: float = zb - 3.0
		while zz <= zb + 3.0:
			line += " %.1f/%.2f" % [zz, s.ground_h(0.0, zz)]
			zz += 0.5
		print(line)
	quit()
