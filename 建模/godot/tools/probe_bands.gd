extends SceneTree

# 打印运行时真正生效的 BANDS_Z（检测被注释吞掉的条目）
# 用法：& $G --path . --headless --script res://tools/probe_bands.gd

func _initialize() -> void:
	var S = load("res://scripts/world_gen.gd")
	print("BANDS_Z_COUNT %d" % S.BANDS_Z.size())
	for k in S.BANDS_Z.size():
		print("  [%d] %.1f .. %.1f  h=%.2f" % [k, S.BANDS_Z[k][0], S.BANDS_Z[k][1], S.BANDS_Z[k][2]])
	# 覆盖检查：从 -120 到 120 每 1 m 看有没有落在任何区间
	var holes := PackedStringArray()
	var z := -120.0
	while z <= 120.0:
		var hit := false
		for b in S.BANDS_Z:
			if z >= b[0] and z < b[1]:
				hit = true
				break
		if not hit:
			holes.append("%.0f" % z)
		z += 1.0
	if holes.size() > 0:
		print("BANDS_HOLES count=%d first=%s last=%s" % [holes.size(), holes[0], holes[holes.size() - 1]])
	else:
		print("BANDS_HOLES none")
	quit(0)
