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
	for z in [58.0, 60.0, 61.0, 62.0, 63.0, 64.0, 66.0, 70.0, 72.0]:
		var y: float = s.ground_h(10.0, z)
		var c: Color = s._ground_color(10.0, z, y)
		print("z=%.1f y=%.2f band=%d riser=%.2f slope_tan=%.2f col=(%.3f,%.3f,%.3f)" % [
			z, y, s._band_index(z), s._riser_amount(10.0, z), s._slope_tan(10.0, z), c.r, c.g, c.b])
	quit()
