extends Node3D
## 管线探针：验证「原样导入的 26 件 GLB」到底能不能正确显示顶点色与单面剔除。
##
## 三个结论点：
## A 原样材质 → 观察像素亮度/色相（若为灰白，说明 vertex_color_use_as_albedo 没开）
## B 强制 vca=true → 像素应与 A 不同（证明 A 是缺陷）
## C 背后的三角形是否被剔除（cull_mode=CULL_DISABLED 会显示背面）

var _frames := 0
var _mat_a: StandardMaterial3D = null
var _mat_b: StandardMaterial3D = null
var _mesh: Mesh = null

func _ready() -> void:
	var ps: PackedScene = load("res://assets/quad/qt_tree_broad.glb")
	var root := ps.instantiate()
	var mi: MeshInstance3D = null
	for c in root.get_children():
		if c is MeshInstance3D:
			mi = c
			break
	if mi == null:
		print("PP no meshinstance")
		get_tree().quit()
		return
	_mesh = mi.mesh
	var src := _mesh.surface_get_material(0)
	print("PP src material class=", src.get_class())
	if src is StandardMaterial3D:
		var sm := src as StandardMaterial3D
		print("PP as-imported: albedo_color=", sm.albedo_color,
			" vca=", sm.vertex_color_use_as_albedo,
			" srgb=", sm.vertex_color_is_srgb,
			" cull=", sm.cull_mode,
			" shading=", sm.shading_mode,
			" metallic=", sm.metallic,
			" rough=", sm.roughness,
			" transparency=", sm.transparency,
			" albedo_tex=", sm.albedo_texture)
		_mat_a = sm.duplicate() as StandardMaterial3D
		_mat_b = sm.duplicate() as StandardMaterial3D
		_mat_b.vertex_color_use_as_albedo = true
		_mat_b.vertex_color_is_srgb = false
		_mat_b.cull_mode = BaseMaterial3D.CULL_BACK
	root.free()

	# 左：原样材质；右：修正材质
	_place(-2.4, _mat_a)
	_place(2.4, _mat_b)

	var cam := Camera3D.new()
	cam.position = Vector3(0, 3.0, 12.0)
	cam.rotation_degrees = Vector3(-6, 0, 0)
	cam.fov = 60.0
	add_child(cam)
	cam.current = true

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, 30, 0)
	sun.light_energy = 1.4
	sun.shadow_enabled = false
	add_child(sun)

	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0, 0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(1, 1, 1)
	env.ambient_light_energy = 0.3
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	we.environment = env
	add_child(we)

func _place(x: float, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = _mesh
	mi.material_override = mat
	mi.position = Vector3(x, 0, 0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)

func _process(_dt: float) -> void:
	_frames += 1
	if _frames != 20:
		return
	var img := get_viewport().get_texture().get_image()
	var w := img.get_width()
	var h := img.get_height()
	print("PP viewport=", w, "x", h)
	var centers := {"A_asimported": int(w * 0.28), "B_forced": int(w * 0.72)}
	for k in centers:
		var cx: int = centers[k]
		var best := 0.0
		var bestc := Color(0, 0, 0)
		var sum := 0.0
		var cnt := 0
		for dx in range(-int(w * 0.16), int(w * 0.16), 2):
			for dy in range(-int(h * 0.45), int(h * 0.45), 2):
				var px := clampi(cx + dx, 0, w - 1)
				var py := clampi(h / 2 + dy, 0, h - 1)
				var c := img.get_pixel(px, py)
				var lum := c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
				if lum > 0.01:
					sum += lum
					cnt += 1
				if lum > best:
					best = lum
					bestc = c
		print("PP %s brightest=%s lum=%.4f lit_px=%d lum_mean=%.4f" % [
			k, str(bestc), best, cnt, sum / maxf(1.0, float(cnt))])
	print("PP done")
	get_tree().quit()
