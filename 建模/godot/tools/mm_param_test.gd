extends Node3D
## 一次性验证 MultiMesh 两种 per-instance 参数的精度与钳制行为。
## 结论用于决定「群系配色变体」走烘焙多套 GLB 还是实例参数。
##
## 测三件事（纯 CPU 回读，不需要渲染正确）：
## 1. set_instance_color 能不能存 >1 的值（能否「提亮」）
## 2. set_instance_custom_data 能不能存 >1 的值（能否当 hue/曝光参数超过 1）
## 3. 两者回读精度：8bit 量化还是 float32

func _ready() -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = BoxMesh.new()
	mm.instance_count = 4

	var cols := [Color(1.5, 1.0, 1.0), Color(2.5, 2.5, 2.5), Color(0.5, 0.25, 0.125), Color(1.0 / 3.0, 0.1, 0.9)]
	for i in 4:
		mm.set_instance_color(i, cols[i])
		mm.set_instance_custom_data(i, cols[i])

	print("MMP instance_color round-trip:")
	for i in 4:
		var got := mm.get_instance_color(i)
		print("  in=%s out=%s" % [str(cols[i]), str(got)])
	print("MMP custom_data round-trip:")
	for i in 4:
		var got2 := mm.get_instance_custom_data(i)
		print("  in=%s out=%s" % [str(cols[i]), str(got2)])

	# 额外：0..1 内的细精度（能否区分 1/255 级）
	var fine := [Color(0.5019608, 0.9960784, 0.2509804, 1.0)]
	mm.set_instance_color(0, fine[0])
	mm.set_instance_custom_data(0, fine[0])
	print("MMP fine color  in=%s out=%s" % [str(fine[0]), str(mm.get_instance_color(0))])
	print("MMP fine custom in=%s out=%s" % [str(fine[0]), str(mm.get_instance_custom_data(0))])
	print("MMP done")
	get_tree().quit()
