extends Node3D
## 一次性验证：quad_flat.gdshader 的 INSTANCE_CUSTOM 换色通道
##   ① 色相旋转是否真的把绿转成别的色相（而不是变泥）
##   ② 明度倍率 >1 是否生效（若实例数据被压成 8bit 就会截到 1.0，= 原色）
##   ③ 饱和度倍率是否生效
##
## 做法：自建 2 三角形平板（法线 +Z，顶点色写死 LEAF 线性值），
## 5 个实例分别给不同 custom data，**只开白色环境光 + 关太阳**，
## 于是屏幕线性像素 == ALBEDO，可以逐通道数值比对，不受逐面法线干扰。

const BASE := Color(0.0319, 0.0555, 0.0137, 1.0)  # LEAF 线性值（规范 §2）

var _frames := 0
var _shot := false

func _make_plate() -> ArrayMesh:
	# 平板要面向相机（相机在 +Z 看向 -Z），法线取 +Z；三角形绕序按 Godot 的顺时针为正面。
	var v := PackedVector3Array([
		Vector3(-0.45, -0.45, 0), Vector3(0.45, 0.45, 0), Vector3(0.45, -0.45, 0),
		Vector3(-0.45, -0.45, 0), Vector3(-0.45, 0.45, 0), Vector3(0.45, 0.45, 0),
	])
	var n := PackedVector3Array()
	for i in 6:
		n.append(Vector3(0, 0, 1))
	var c := PackedColorArray()
	for i in 6:
		c.append(BASE)
	var t := PackedVector2Array()  # 零 UV：块面规范
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = n
	arr[Mesh.ARRAY_COLOR] = c
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m

func _ready() -> void:
	# 环境：纯环境光，关天空、关太阳 → 像素 = ALBEDO
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0, 0, 1)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(1, 1, 1, 1)
	env.ambient_light_energy = 1.0
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.tonemap_exposure = 1.0
	env.ssao_enabled = false
	env.glow_enabled = false
	env.fog_enabled = false
	env.ssr_enabled = false
	env.ssil_enabled = false
	env.volumetric_fog_enabled = false
	we.environment = env
	add_child(we)

	var sh: Shader = load("res://tools/quad_flat.gdshader")
	var mat := ShaderMaterial.new()
	mat.shader = sh

	var mesh := _make_plate()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = false
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = 5
	# x=色相圈数, y=饱和度倍率, z=明度倍率
	var params := [
		Color(0, 1, 1, 0),      # 0 原样
		Color(0.25, 1, 1, 0),   # 1 色相 +90°
		Color(0, 1, 2, 0),      # 2 明度 ×2  ← 测 >1 是否被截
		Color(0, 2, 1, 0),      # 3 饱和 ×2
		Color(0.5, 1, 1, 0),    # 4 色相 +180°
	]
	var y := 0.0
	for i in 5:
		mm.set_instance_transform(i, Transform3D(Basis().scaled(Vector3(0.9, 0.9, 0.9)),
			Vector3(-2.4 + i * 1.2, y, 0)))
		mm.set_instance_custom_data(i, params[i])
		print("QVT inst %d custom=%s readback=%s" % [i, str(params[i]), str(mm.get_instance_custom_data(i))])

	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	add_child(mmi)

	var cam := Camera3D.new()
	cam.position = Vector3(0, 0, 4.0)
	cam.fov = 60.0
	add_child(cam)

func _process(_dt: float) -> void:
	_frames += 1
	if _frames == 12 and not _shot:
		_shot = true
		# 必须等这一帧真正画完，否则取回的是空纹理（全黑）
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var w := img.get_width()
		var h := img.get_height()
		print("QVT size=%dx%d" % [w, h])
		# 五个色块中心：世界 x = -2.4 + i*1.2, z=0 → 投影到屏幕
		for i in 5:
			var wp := Vector3(-2.4 + i * 1.2, 0, 0)
			var sp := get_viewport().get_camera_3d().unproject_position(wp)
			var px := img.get_pixel(clampi(int(sp.x), 0, w - 1), clampi(int(sp.y), 0, h - 1))
			# 采样点在屏幕空间是 sRGB 编码；换回线性再做通道比对
			var lin := px.srgb_to_linear()
			print("QVT_SWATCH %d srgb=(%.4f,%.4f,%.4f) linear=(%.5f,%.5f,%.5f)" % [
				i, px.r, px.g, px.b, lin.r, lin.g, lin.b])
		img.save_png("D:/游戏/建模/_work/quad/variant_test.png")
		get_tree().quit()
