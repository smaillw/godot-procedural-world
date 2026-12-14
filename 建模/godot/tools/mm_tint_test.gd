extends Node3D
# 一次性验证：MultiMesh.use_colors 的实例颜色到底是「乘算」还是「覆盖」顶点色。
# 结论用于决定块面资产的群系配色走「烘焙多套 GLB」还是「一套 GLB + 实例色」。
# 三个实例同网格，实例色分别 (1,0,0) (0,1,0) (0.5,0.5,1.0)，材质 UNSHADED + vertex_color_use_as_albedo。
# 若乘算：屏幕像素 = 顶点色 × 实例色；若覆盖：像素 = 实例色（与顶点色无关）。

var _frames := 0
var _done := false

func _ready() -> void:
	var ps: PackedScene = load("res://assets/quad/qt_grass.glb")
	var mesh: Mesh = null
	for c in ps.instantiate().get_children():
		if c is MeshInstance3D:
			mesh = c.mesh
			break
	print("MMT mesh=", mesh, " surfaces=", mesh.get_surface_count())

	# 材质：复制原材质并强制单面 + 顶点色进 albedo + 无光照（排除光照干扰）
	var mat: StandardMaterial3D = (mesh.surface_get_material(0) as StandardMaterial3D).duplicate()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = false
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_BACK

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = 3
	var cols := [Color(1, 0, 0), Color(0, 1, 0), Color(0.5, 0.5, 1.0)]
	for i in 3:
		var t := Transform3D(Basis().scaled(Vector3(6, 6, 6)), Vector3(-3.0 + i * 3.0, 0, 0))
		mm.set_instance_transform(i, t)
		mm.set_instance_color(i, cols[i])
		print("MMT inst", i, " color=", mm.get_instance_color(i))

	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)

	var cam := Camera3D.new()
	cam.position = Vector3(0, 0, 6)
	cam.fov = 60.0
	add_child(cam)
	cam.current = true

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0, 0)
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

func _process(_d: float) -> void:
	_frames += 1
	if _frames < 6 or _done:
		return
	_done = true
	var img := get_viewport().get_texture().get_image()
	var w := img.get_width()
	var h := img.get_height()
	# 三个实例中心大致落在屏幕 x=1/6,3/6,5/6；扫一行找非黑像素并报最亮色
	for cx in [int(w * 0.20), int(w * 0.50), int(w * 0.80)]:
		var best := Color(0, 0, 0)
		var bl := 0.0
		for y in range(int(h * 0.30), int(h * 0.75)):
			for x in range(cx - 30, cx + 30):
				if x < 0 or x >= w:
					continue
				var c := img.get_pixel(x, y)
				var l := c.r + c.g + c.b
				if l > bl:
					bl = l
					best = c
		print("MMT pixel cx=%d -> %s" % [cx, str(best)])
	print("MMT_DONE")
	get_tree().quit()
