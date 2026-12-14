extends Node3D
## 验证 quad_flat.gdshader：INSTANCE_CUSTOM 换色在 MultiMesh 上是否生效、是否不崩。
## 同时验证 MeshInstance3D（无 custom data）回退路径：INSTANCE_CUSTOM 应为 0 → 原色。

var _frames := 0

func _ready() -> void:
	var sh: Shader = load("res://tools/quad_flat.gdshader")
	print("SH loaded=", sh != null)
	if sh == null:
		get_tree().quit()
		return
	var mat := ShaderMaterial.new()
	mat.shader = sh

	var ps: PackedScene = load("res://assets/quad/qt_tree_broad.glb")
	var root := ps.instantiate()
	var mesh: Mesh = null
	for c in root.get_children():
		if c is MeshInstance3D:
			mesh = (c as MeshInstance3D).mesh
			break
	root.free()

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = 4
	var hues := [0.0, 0.08, 0.25, 0.5]
	for i in 4:
		mm.set_instance_transform(i, Transform3D(
			Basis().scaled(Vector3(0.42, 0.42, 0.42)),
			Vector3(-4.2 + i * 2.8, 0, 0)))
		mm.set_instance_custom_data(i, Color(hues[i], 1.0, 1.0, 1.0))

	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)

	# 回退路径：普通 MeshInstance3D，无 custom data
	var mi2 := MeshInstance3D.new()
	mi2.mesh = mesh
	mi2.material_override = mat
	mi2.position = Vector3(6.5, 0, 0)
	mi2.scale = Vector3(0.42, 0.42, 0.42)
	mi2.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi2)

	var cam := Camera3D.new()
	cam.position = Vector3(0, 2.6, 11.0)
	cam.rotation_degrees = Vector3(-4, 0, 0)
	cam.fov = 62.0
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
	env.ambient_light_energy = 0.35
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
	print("SH viewport=", w, "x", h)
	var colx := [0.30, 0.385, 0.47, 0.555, 0.75]
	var labels := ["hue0", "hue.08", "hue.25", "hue.50", "fallback"]
	for k in 5:
		var cx := int(w * float(colx[k]))
		var best := 0.0
		var bestc := Color(0, 0, 0)
		for dx in range(-26, 27, 1):
			for dy in range(-70, 71, 1):
				var px := clampi(cx + dx, 0, w - 1)
				var py := clampi(int(h * 0.55) + dy, 0, h - 1)
				var c := img.get_pixel(px, py)
				var lum := c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
				if lum > best:
					best = lum
					bestc = c
		print("SH %s brightest=%s lum=%.4f" % [labels[k], str(bestc), best])
	print("SH done")
	get_tree().quit()
