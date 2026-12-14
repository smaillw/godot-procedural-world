extends Node3D
## 块面库承载基准：在同一条渲染管线上量 draw call / primitives / 帧时间，
## 用来给「块面资产在多高密度下仍然免费」定数值门限。
##
## 变量（命令行 user args）：
##   --chunk=16         MultiMesh 分块边长（米）
##   --density=1.0      实例密度倍率（相对下面的 DENSITY 基线）
##   --ssao=0|1         环境 SSAO 开关
##   --shadows=0|1      太阳平行光阴影开关
##   --range=0|1        小件 visibility_range 剔除开关
##   --frames=180       采样帧数
##   --out=path         结果落盘
##
## 只做一件事：按类别摆实例 → 等 settle → 采样 Performance 监视器 + 逐帧耗时 → 打印 + 落盘。

const WORLD := 240.0
const SEED := 20261014

# 基线密度（每类实例数，density=1.0 时）：按「块面单件极便宜」的假设先给一个偏高的目标，
# 再看帧时间能不能吃下。数值来自对旧库 selftest 计数的对齐（草 1356、树 548、石 589…）
# 再乘块面风格的加密系数。
const DENSITY := {
	"qt_grass": 9000,
	"qt_grass_tall": 2600,
	"qt_flower": 900,
	"qt_fern": 1400,
	"qt_shrub": 1100,
	"qt_deadwood": 300,
	"qt_rock_a": 260,
	"qt_rock_b": 380,
	"qt_rock_c": 300,
	"qt_tree_broad": 340,
	"qt_tree_conifer": 260,
	"qt_tree_snag": 90,
	"qt_hut_cottage": 6,
	"qt_hut_long": 4,
	"qt_shed": 8,
	"qt_fence": 40,
	"qt_fence_gate": 6,
	"qt_totem": 6,
	"qt_fire": 4,
	"qt_dryrack": 8,
	"qt_bridge": 4,
	"qt_ladder": 6,
	"qt_tile_grass": 0,
	"qt_tile_soil": 0,
	"qt_tile_stone": 0,
}

var _chunk := 16.0
var _density := 1.0
var _ssao := true
var _shadows := true
var _range := true
var _plain := false
var _shader := false
var _tint := false
var _shdist := 110.0
var _splits := 4
var _frames := 180
var _out := ""
var _t_start := 0
var _settled_at := -1
var _samples: Array[float] = []
var _dc := 0.0
var _prim := 0.0
var _objs := 0.0
var _nodes := 0
var _flat_mat: ShaderMaterial = null

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--chunk="):
			_chunk = float(a.split("=")[1])
		elif a.begins_with("--density="):
			_density = float(a.split("=")[1])
		elif a.begins_with("--ssao="):
			_ssao = a.split("=")[1] == "1"
		elif a.begins_with("--shadows="):
			_shadows = a.split("=")[1] == "1"
		elif a.begins_with("--range="):
			_range = a.split("=")[1] == "1"
		elif a.begins_with("--plain="):
			_plain = a.split("=")[1] == "1"
		elif a.begins_with("--shader="):
			_shader = a.split("=")[1] == "1"
		elif a.begins_with("--tint="):
			_tint = a.split("=")[1] == "1"
		elif a.begins_with("--shdist="):
			_shdist = float(a.split("=")[1])
		elif a.begins_with("--splits="):
			_splits = int(a.split("=")[1])
		elif a.begins_with("--frames="):
			_frames = int(a.split("=")[1])
		elif a.begins_with("--out="):
			_out = a.split("=")[1]
	# 关 VSync / 解锁帧率，否则所有测量都撞 144 Hz 天花板
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	_t_start = Time.get_ticks_msec()
	if _shader:
		var sh: Shader = load("res://tools/quad_flat.gdshader")
		if sh != null:
			_flat_mat = ShaderMaterial.new()
			_flat_mat.shader = sh
		else:
			push_error("QB 着色器加载失败，回退 StandardMaterial3D")
			_shader = false
	_build_env()
	_build_ground()
	_build_camera()
	_build_scatter()
	print("QB built nodes=%d in %dms chunk=%.0f density=%.2f ssao=%s shadows=%s range=%s" % [
		_nodes, Time.get_ticks_msec() - _t_start, _chunk, _density,
		str(_ssao), str(_shadows), str(_range)])

func _build_env() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sky.sky_material = sm
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.35
	env.ssao_enabled = _ssao
	env.ssao_radius = 0.9
	env.ssao_intensity = 2.6
	env.ssao_power = 1.6
	env.ssil_enabled = false
	env.ssr_enabled = false
	env.glow_enabled = true
	env.fog_enabled = true
	env.fog_density = 0.006
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42, 35, 0)
	sun.light_energy = 1.45
	sun.shadow_enabled = _shadows
	sun.shadow_bias = 0.05
	sun.shadow_normal_bias = 1.5
	sun.directional_shadow_mode = (DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		if _splits == 2 else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS)
	sun.directional_shadow_max_distance = _shdist
	sun.directional_shadow_blend_splits = true
	sun.light_angular_distance = 0.55
	add_child(sun)

func _build_ground() -> void:
	# 单块 240×240 地面（块面风格的大块面地面），顶点色直接给草绿
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(-120, 0, -120), Vector3(-120, 0, 120),
		Vector3(120, 0, -120), Vector3(120, 0, 120)])
	arr[Mesh.ARRAY_NORMAL] = PackedVector3Array([
		Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP])
	var c := PackedColorArray()
	c.resize(4)
	c.fill(Color(0.30, 0.42, 0.20))
	arr[Mesh.ARRAY_COLOR] = c
	arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 2, 1, 3])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = false
	mat.roughness = 1.0
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)

func _build_camera() -> void:
	var cam := Camera3D.new()
	cam.position = Vector3(0, 3.1, 18)
	cam.rotation_degrees = Vector3(-8, 0, 0)
	cam.fov = 72.0
	cam.near = 0.1
	cam.far = 400.0
	add_child(cam)
	cam.current = true

func _quad_mesh(name: String) -> Mesh:
	var ps: PackedScene = load("res://assets/quad/%s.glb" % name)
	if ps == null:
		push_error("QB 缺资源 " + name)
		return null
	var root := ps.instantiate()
	var mesh: Mesh = null
	for c in root.get_children():
		if c is MeshInstance3D:
			mesh = (c as MeshInstance3D).mesh
			break
	root.free()
	if mesh == null:
		return null
	# 块面规范：单面剔除 + 顶点色进 albedo
	for s in range(mesh.get_surface_count()):
		var m := mesh.surface_get_material(s)
		if _shader and _flat_mat != null:
			mesh.surface_set_material(s, _flat_mat)
		elif m is StandardMaterial3D:
			var sm := (m as StandardMaterial3D).duplicate() as StandardMaterial3D
			sm.vertex_color_use_as_albedo = true
			sm.vertex_color_is_srgb = false
			sm.cull_mode = BaseMaterial3D.CULL_BACK
			mesh.surface_set_material(s, sm)
	return mesh

func _build_scatter() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var buckets := {}
	for name in DENSITY:
		var n := int(float(DENSITY[name]) * _density)
		if n <= 0:
			continue
		var mesh := _quad_mesh(name)
		if mesh == null:
			continue
		for i in n:
			var x := rng.randf_range(-WORLD * 0.5 + 8.0, WORLD * 0.5 - 8.0)
			var z := rng.randf_range(-WORLD * 0.5 + 8.0, WORLD * 0.5 - 8.0)
			var cx := int(floor((x + WORLD * 0.5) / _chunk))
			var cz := int(floor((z + WORLD * 0.5) / _chunk))
			var k := "%s@%d,%d" % [name, cx, cz]
			if not buckets.has(k):
				buckets[k] = {"mesh": mesh, "name": name, "x": [], "z": [],
					"r": [], "s": [], "col": []}
			var b: Dictionary = buckets[k]
			b["x"].append(x)
			b["z"].append(z)
			b["r"].append(rng.randf() * TAU)
			b["s"].append(rng.randf_range(0.85, 1.25))
			b["col"].append(Color(1, 1, 1))
	# 逐桶建 MultiMesh
	for k in buckets:
		var b: Dictionary = buckets[k]
		var cnt: int = (b["x"] as Array).size()
		if _plain:
			# 对照路径：逐实例 MeshInstance3D（模拟「不批量」）
			for i in cnt:
				var mi := MeshInstance3D.new()
				mi.mesh = b["mesh"]
				var basis := Basis(Vector3.UP, float(b["r"][i])).scaled(
					Vector3.ONE * float(b["s"][i]))
				mi.transform = Transform3D(basis, Vector3(float(b["x"][i]), 0.0, float(b["z"][i])))
				var nm_p: String = b["name"]
				var low_p := nm_p.begins_with("qt_grass") or nm_p.begins_with("qt_flower") \
					or nm_p.begins_with("qt_fern")
				mi.cast_shadow = (GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if low_p
					else GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
				if _range:
					var e := 0.0
					if low_p:
						e = 55.0
					elif nm_p.begins_with("qt_shrub") or nm_p.begins_with("qt_deadwood"):
						e = 80.0
					if e > 0.0:
						mi.visibility_range_end = e
						mi.visibility_range_end_margin = 8.0
						mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
				add_child(mi)
				_nodes += 1
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = b["mesh"]
		mm.use_custom_data = _tint
		mm.instance_count = cnt
		for i in cnt:
			var basis := Basis(Vector3.UP, float(b["r"][i])).scaled(
				Vector3.ONE * float(b["s"][i]))
			mm.set_instance_transform(i, Transform3D(basis,
				Vector3(float(b["x"][i]), 0.0, float(b["z"][i]))))
			if _tint:
				# 模拟群系换色：色相在 -0.12..+0.12 圈，明度 0.9..1.15
				mm.set_instance_custom_data(i, Color(
					rng.randf_range(-0.12, 0.12), 1.0, rng.randf_range(0.9, 1.15), 0.0))
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.name = k.replace(",", "_").replace("@", "_")
		var nm: String = b["name"]
		var is_low := nm.begins_with("qt_grass") or nm.begins_with("qt_flower") \
			or nm.begins_with("qt_fern")
		mmi.cast_shadow = (GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if is_low
			else GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
		if _range:
			var end := 0.0
			if is_low:
				end = 55.0
			elif nm.begins_with("qt_shrub") or nm.begins_with("qt_deadwood"):
				end = 80.0
			if end > 0.0:
				mmi.visibility_range_end = end
				mmi.visibility_range_end_margin = 8.0
				mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		add_child(mmi)
		_nodes += 1
		if (Time.get_ticks_msec() - _t_start) > 20000:
			push_error("QB 建场超时")
			break

func _process(dt: float) -> void:
	var now := Time.get_ticks_msec()
	if _settled_at < 0:
		if now - _t_start < 1500:
			return
		_settled_at = now
		return
	if now - _settled_at < 400:
		return
	_samples.append(dt * 1000.0)
	_dc = Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	_prim = Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
	_objs = Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)
	if _samples.size() >= _frames:
		_report()

func _report() -> void:
	var s := _samples.duplicate()
	s.sort()
	var sum := 0.0
	for v in s:
		sum += v
	var avg := sum / maxf(1.0, s.size())
	var p95: float = s[int(clampf(float(s.size()) * 0.95, 0.0, float(s.size() - 1)))]
	var worst: float = s[s.size() - 1]
	var line := "QB_RESULT chunk=%.0f density=%.2f ssao=%d shadows=%d range=%d shader=%d tint=%d nodes=%d frame_ms_avg=%.3f p95=%.3f max=%.3f fps=%.1f draw_calls=%.0f primitives=%.0f objects=%.0f" % [
		_chunk, _density, 1 if _ssao else 0, 1 if _shadows else 0, 1 if _range else 0,
		1 if _shader else 0, 1 if _tint else 0,
		_nodes, avg, p95, worst, 1000.0 / maxf(0.001, avg), _dc, _prim, _objs]
	print(line)
	if _out != "":
		var f := FileAccess.open(_out, FileAccess.WRITE)
		if f != null:
			f.store_line(line)
			f.close()
	get_tree().quit()
