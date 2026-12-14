extends Node3D
## 验证 quad_flat_pal.gdshader：群系色相位移是否**只**作用在有生物/染料依据的
## 材质类（叶/草/土/布），而石头/屋瓦/火光锁死。做法是渲染同一件资产在
## biome_hue=0 与 biome_hue 偏移两种状态下的像素，逐像素比较「色相位移量」。
##
## 判据：qt_rock_a（石材）色相位移应 < 3°；qt_tree_broad 的叶片部分应 ≈ 目标角。

const SH := "res://tools/quad_flat_pal.gdshader"

var _frames := 0
var _mode := 0
var _mat: ShaderMaterial
var _mmi: MultiMeshInstance3D
var _hue := 0.0
var _name := ""
var _results: Array = []


func _ready() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--hue="):
			_hue = float(a.split("=")[1])
		elif a.begins_with("--mesh="):
			_name = a.split("=")[1]
	if _name == "":
		_name = "qt_tree_broad"

	var sh: Shader = load(SH)
	print("PALV shader loaded=", sh != null, " mesh=", _name, " hue_turns=", _hue)
	if sh == null:
		get_tree().quit(1)
		return

	var ps: PackedScene = load("res://assets/quad/%s.glb" % _name)
	var root: Node = ps.instantiate()
	var mesh: Mesh = _first_mesh(root).mesh
	root.free()
	for s in range(mesh.get_surface_count()):
		var bm := mesh.surface_get_material(s) as BaseMaterial3D
		if bm != null:
			bm.vertex_color_use_as_albedo = true
			bm.vertex_color_is_srgb = false

	_mat = ShaderMaterial.new()
	_mat.shader = sh
	_mat.set_shader_parameter("hue_bias", 0.0)

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = 1
	mm.set_instance_transform(0, Transform3D(Basis(), Vector3.ZERO))
	mm.set_instance_custom_data(0, Color(0, 0, 1, 0))

	_mmi = MultiMeshInstance3D.new()
	_mmi.multimesh = mm
	_mmi.material_override = _mat
	_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_mmi)

	# 光照用纯平行光 + 无环境光：避免天空色污染像素色度判定
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0, 0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-12, 22, 0)   # 近正面光，减少暗面像素
	sun.light_energy = 1.0
	sun.shadow_enabled = false
	add_child(sun)

	var cam := Camera3D.new()
	cam.rotation_degrees = Vector3(-4, 0, 0)
	cam.fov = 50.0
	cam.near = 0.05
	add_child(cam)
	cam.current = true
	# 按包围盒自动取景：把物体撑满画面
	var aabb: AABB = mesh.get_aabb()
	var r: float = maxf(aabb.size.x, maxf(aabb.size.y, aabb.size.z))
	cam.position = Vector3(0, aabb.get_center().y, aabb.get_center().z + r * 1.75)


func _first_mesh(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D:
		return n as MeshInstance3D
	for c in n.get_children():
		var r := _first_mesh(c)
		if r != null:
			return r
	return null


func _process(_dt: float) -> void:
	_frames += 1
	# 三次采样：hue=0 → 目标 hue → 回到 0（确认可逆、无状态残留）
	if _frames == 12:
		_results.append(_sample("hue=0"))
		_mat.set_shader_parameter("hue_bias", _hue)
	elif _frames == 16:
		_results.append(_sample("hue=%.4f" % _hue))
		_mat.set_shader_parameter("hue_bias", 0.0)
	elif _frames == 20:
		_results.append(_sample("back0"))
		_report()


func _sample(tag: String) -> Dictionary:
	var img := get_viewport().get_texture().get_image()
	var w := img.get_width()
	var h := img.get_height()
	var out: Array = []
	var mx := 0.0
	var total := 0
	for y in range(0, h, 3):
		for x in range(0, w, 3):
			var c := img.get_pixel(x, y)
			var lum := c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			mx = maxf(mx, lum)
			total += 1
			if lum < 0.02:
				continue
			out.append([x, y, c.r, c.g, c.b])
	print("PALV dbg tag=%s viewport=%dx%d scanned=%d lit=%d max_lum=%.4f cam=%s" % [
		tag, w, h, total, out.size(), mx, str(get_viewport().get_camera_3d().global_position if get_viewport().get_camera_3d() else Vector3.ZERO)])
	return {"tag": tag, "px": out}


## 逐像素色相角（在色度平面上取 atan2，对明度不敏感）
func _hue_deg(r: float, g: float, b: float) -> float:
	# 简单 RGB→HSV 的 H（度）
	var mx: float = maxf(r, maxf(g, b))
	var mn: float = minf(r, minf(g, b))
	var d: float = mx - mn
	if d < 0.00001:
		return -1.0
	var hh: float
	if mx == r:
		hh = fmod((g - b) / d, 6.0)
	elif mx == g:
		hh = (b - r) / d + 2.0
	else:
		hh = (r - g) / d + 4.0
	return hh * 60.0


func _report() -> void:
	if _results.size() < 3:
		print("PALV 采样不足")
		get_tree().quit(1)
		return
	var a: Array = _results[0]["px"]
	var b: Array = _results[1]["px"]
	var c: Array = _results[2]["px"]
	var n: int = mini(a.size(), mini(b.size(), c.size()))
	var shifts: Array = []
	var max_sat := 0.0
	for i in n:
		var h0 := _hue_deg(a[i][2], a[i][3], a[i][4])
		var h1 := _hue_deg(b[i][2], b[i][3], b[i][4])
		if h0 < 0.0 or h1 < 0.0:
			continue
		var dd: float = h1 - h0
		while dd > 180.0:
			dd -= 360.0
		while dd < -180.0:
			dd += 360.0
		shifts.append(dd)
		max_sat = maxf(max_sat, maxf(a[i][2], maxf(a[i][3], a[i][4]))
			- minf(a[i][2], minf(a[i][3], a[i][4])))
	# 可逆性：hue=0 与 back0 应逐像素一致
	var rev_max := 0.0
	for i in n:
		rev_max = maxf(rev_max, absf(a[i][2] - c[i][2]))
		rev_max = maxf(rev_max, absf(a[i][3] - c[i][3]))
		rev_max = maxf(rev_max, absf(a[i][4] - c[i][4]))

	var sum := 0.0
	var abs_sum := 0.0
	var mx := -999.0
	var mn := 999.0
	for v in shifts:
		sum += v
		abs_sum += absf(v)
		mx = maxf(mx, v)
		mn = minf(mn, v)
	var cnt: int = maxi(1, shifts.size())
	print("PALV mesh=%s target_hue_turns=%.4f target_deg=%.1f pixels=%d max_delta_rgb=%.6f" % [
		_name, _hue, _hue * 360.0, shifts.size(), rev_max])
	print("PALV hue_shift_deg mean=%.2f mean_abs=%.2f min=%.2f max=%.2f" % [
		sum / cnt, abs_sum / cnt, mn, mx])
	# 分位：把位移按大小分成 5 档看分布（石材应扎在 0 附近）
	shifts.sort()
	var q := func(p: float) -> float:
		return float(shifts[int(clampf(p * (shifts.size() - 1), 0.0, float(shifts.size() - 1)))])
	print("PALV hue_shift p05=%.2f p25=%.2f p50=%.2f p75=%.2f p95=%.2f" % [
		q.call(0.05), q.call(0.25), q.call(0.5), q.call(0.75), q.call(0.95)])
	get_tree().quit()

