extends SceneTree
# 临时：查 16.4 m 这个高度是不是地形本身的高度（沿 z 扫，x=-6 与 x=0）
func _initialize() -> void:
	var wg = load("res://scripts/world_gen.gd")
	var s = wg.new()
	s._n_big = s._make_noise(0.011, 3)
	s._n_detail = s._make_noise(0.05, 3)
	s._n_lake = s._make_noise(0.11, 2)
	s._n_jit = s._make_noise(0.03, 2)
	s._n_grove = s._make_noise(0.020, 2)
	s._n_rock = s._make_noise(0.026, 2)
	for x in [-6.0, 0.0]:
		for z in [-100.0, -60.0, -40.0, -30.0, -20.0, -16.0, -12.0, -8.0, -4.0, 0.0, 4.0, 8.0, 20.0, 40.0, 62.0, 70.0, 78.0]:
			print("h x=%.0f z=%.0f -> %.3f" % [x, z, s.ground_h(x, z)])
	# 台缘条带用的高度也打一下
	for z in [-12.0, -8.0, 62.0, 70.0, 78.0]:
		print("edge z=%.0f rise=%.3f" % [z, s._riser_amount(0.0, z)])
	quit()