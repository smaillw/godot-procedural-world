extends Node3D
## 决定性验证（v2）：MultiMesh 实例色在 GPU 上是否被钳到 1.0。
##
## v1 的取样窗互相重叠（草太宽 + 窗中心写死比例），读数不可信。v2 改为：
## 用 Camera3D.unproject_position() 把每个实例的世界原点精确投影成屏幕坐标再取样，
## 实例缩小到互不重叠，倍率取 0.5 / 1.0 / 2.0 / 4.0 四档。

var _frames := 0
var _pts: Array[Vector2] = []
var _labels := ["x0.5", "x1.0", "x2.0", "x4.0"]

func _ready() -> void:
	var ps: PackedScene = load("res://assets/quad/qt_grass.glb")
	var mesh: Mesh = null
	var root := ps.instantiate()
	for c in root.get_children():
		if c is MeshInstance3D:
			mesh = (c as MeshInstance3D).mesh
			break
	root.free()

	var mat := (mesh.surface_get_material(0) as StandardMaterial3D).duplicate() as StandardMaterial3D
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = false
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_BACK

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = 4
	var mul := [0.5, 1.0, 2.0, 4.0]
	for i in 4:
		var m := float(mul[i])
		mm.set_instance_transform(i, Transform3D(
			Basis().scaled(Vector3(2.4, 2.4, 2.4)),
			Vector3(-1.95 + i * 1.3, 0, 0)))
		mm.set_instance_color(i, Color(m, m, m))

	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)

	var cam := Camera3D.new()
	cam.position = Vector3(0, 0, 7)
	cam.fov = 60.0
	add_child(cam)
	cam.current = true

	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0, 0)
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	we.environment = env
	add_child(we)

	for i in 4:
		_pts.append(cam.unproject_position(Vector3(-1.95 + i * 1.3, 0.35, 0)))

func _process(_dt: float) -> void:
	_frames += 1
	if _frames != 20:
		return
	var img := get_viewport().get_texture().get_image()
	var w := img.get_width()
	var h := img.get_height()
	print("MPT2 viewport=", w, "x", h)
	for k in 4:
		var c0 := _pts[k]
		var best := 0.0
		var bestc := Color(0, 0, 0)
		for dx in range(-18, 19, 1):
			for dy in range(-22, 23, 1):
				var px := clampi(int(c0.x) + dx, 0, w - 1)
				var py := clampi(int(c0.y) + dy, 0, h - 1)
				var c := img.get_pixel(px, py)
				var lum := c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
				if lum > best:
					best = lum
					bestc = c
		print("MPT2 %s screen=(%.0f,%.0f) brightest=%s lum=%.4f" % [
			_labels[k], c0.x, c0.y, str(bestc), best])
	print("MPT2 done")
	get_tree().quit()
