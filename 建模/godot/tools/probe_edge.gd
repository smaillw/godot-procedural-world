extends SceneTree
func _initialize() -> void:
	var g = load("res://scripts/world_gen.gd").new()
	g._n_big = g._make_noise(0.011, 3)
	g._n_detail = g._make_noise(0.05, 3)
	g._n_lake = g._make_noise(0.11, 2)
	g._n_jit = g._make_noise(0.03, 2)
	g._n_grove = g._make_noise(0.020, 3)
	g._n_rock = g._make_noise(0.02, 2)
	for z in [-14.0,-13.0,-12.5,-12.0,-11.5,-11.0,-10.0,-9.0,-8.5,-8.0,-7.5,-7.0,-6.0]:
		print("z=%.1f y=%.3f band=%d riser=%.3f" % [z, g.ground_h(0.0,z), g._band_index(z), g._riser_amount(0.0,z)])
	print("--- south edges ---")
	for z in [61.0,62.0,62.5,63.0,64.0,69.0,70.0,71.0,77.0,78.0,79.0]:
		print("z=%.1f y=%.3f band=%d riser=%.3f" % [z, g.ground_h(0.0,z), g._band_index(z), g._riser_amount(0.0,z)])
	quit()
