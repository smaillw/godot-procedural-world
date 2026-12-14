extends Node3D
## 诊断：直接看 shader 里 COLOR / INSTANCE_CUSTOM 的真实取值。
## 两块：左 MeshInstance3D（无 custom data），右 MultiMeshInstance3D（custom data = (0.25,1,1,1)）。
## shader 都是 unshaded，ALBEDO = COLOR.rgb（dbg_vcol）或 ALBEDO = INSTANCE_CUSTOM.rgb（dbg_ic）。

var _frames := 0

func _ready() -> void:
	var ps: PackedScene = load("res://assets/quad/qt_tree_broad.glb")
	var root := ps.instantiate()
	var mesh: Mesh = null
	for c in root.get_children():
		if c is MeshInstance3D:
			mesh = (c as MeshInstance3D).mesh
			break
	root.free()
	print("DIAG mesh=", mesh, " surfs=", mesh.get_surface_count())

	var sh_v: Shader = load("res://tools/dbg_vcol.gdshader")
	var sh_i: Shader = load("res://tools/dbg_ic.gdshader")
	print("DIAG shaders=", sh_v != null, " ", sh_i != null)

	var mv := ShaderMaterial.new()
	mv.shader = sh_v
	var mi := ShaderMaterial.new()
	mi.shader = sh_i

	# 左：单实例 + COLOR shader
	var a := MeshInstance3D.new()
	a.mesh = mesh
	a.material_override = mv
	a.position = Vector3(-2.6, 0, 0)
	a.scale = Vector3(0.4, 0.4, 0.4)
	a.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(a)

	# 右：MultiMesh + COLOR shader（先看 COLOR 在 MM 上是不是顶点色）
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = 2
	for i in 2:
		mm.set_instance_transform(i, Transform3D(
			Basis().scaled(Vector3(0.4, 0.4, 0.4)),
			Vector3(1.4 + i * 2.2, 0, 0)))
		mm.set_instance_custom_data(i, Color(0.25, 1.0, 1.0, 1.0))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mv
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)

	var cam := Camera3D.new()
	cam.position = Vector3(1.0, 2.2, 9.0)
	cam.rotation_degrees = Vector3(-3, 0, 0)
	cam.fov = 62.0
	add_child(cam)
	cam.current = true

	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0, 0)
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	we.environment = env
	add_child(we)

func _process(_dt: float) -> void:
	_frames += 1
	if _frames != 20:
		return
	var img := get_viewport().get_texture().get_image()
	var w := img.get_width()
	var h := img.get_height()
	print("DIAG viewport=", w, "x", h)
	# 扫描整屏，报告非黑像素的颜色直方图（量化到 1/16）
	var buckets := {}
	for y in range(0, h, 3):
		for x in range(0, w, 3):
			var c := img.get_pixel(x, y)
			if c.r + c.g + c.b < 0.02:
				continue
			var k := "%d,%d" % [int(c.r * 8), int(c.g * 8)]
			if not buckets.has(k):
				buckets[k] = 0
			buckets[k] += 1
	var items := buckets.keys()
	items.sort_custom(func(a, b): return buckets[a] > buckets[b])
	print("DIAG distinct color buckets=", items.size())
	for i in mini(12, items.size()):
		print("DIAG   %s x%d" % [items[i], buckets[items[i]]])
	print("DIAG done")
	get_tree().quit()
