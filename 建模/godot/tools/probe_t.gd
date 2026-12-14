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
	print("--- near terraces z 58..122 step 2 ---")
	var z: float = 58.0
	while z <= 122.0:
		print("z=%.1f y=%.2f band=%d riser=%.3f" % [z, s.ground_h(0.0, z), s._band_index(z), s._riser_amount(0.0, z)])
		z += 2.0
	print("--- river / banks z -46..-4 step 2 ---")
	z = -46.0
	while z <= -4.0:
		print("z=%.1f y=%.2f band=%d" % [z, s.ground_h(0.0, z), s._band_index(z)])
		z += 2.0
	quit()
