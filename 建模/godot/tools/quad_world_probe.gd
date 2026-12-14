extends Node3D
# 块面世界代理探针：用 world_gen.gd selftest 实测的「每类别实例数」，
# 把旧写实资产换成 26 件块面资产，跑完整管线（MultiMesh 分桶 + 距离剔除 +
# 阴影分级 + 群系换色），量出真实帧时间与建场耗时。
#
# 目的：给「旧库 → 块面库」换库后的渲染预算一个实测锚点，而不是靠推算。
#
# 用法：
#   Godot.exe --path <proj> --resolution 1920x1080 res://tools/quad_world_probe.tscn \
#     -- --density=1.0 --shadows=1 --ssao=1 --shdist=55 --splits=2 --frames=120 --out=...

const WORLD := 240.0
const QUAD_DIR := "res://assets/quad/"
const CHUNK := 16.0
const MM_MIN := 4

# world_gen.gd --selftest 实测计数（旧库真实规模）→ 映射到块面资产。
# 字段：块面资源名, 目标实例数(旧库实测), 缩放区间, 投阴影, 剔除距离, 群系跟随
# 「群系跟随」= 是否吃群系色板（植被/土壤吃，石/木/建筑只微偏）
const PLAN := [
	# 草地：旧库 9026 → 块面 qt_grass 主体 + qt_grass_tall 提层次
	["qt_grass",      7600, 0.80, 1.25, false,  55.0, 1.0],
	["qt_grass_tall", 1426, 0.85, 1.15, false,  55.0, 1.0],
	# 地表覆盖：旧库 carpet 841 → 块面 qt_flower（花毯，与规范 §3 的 5 cm 矮花毯一致）
	["qt_flower",      841, 0.90, 1.10, false,  45.0, 0.85],
	# 岩石：旧库 rocks 736 → qt_rock_a/b/c 按 4:3:3
	["qt_rock_a",      294, 0.70, 1.30, true,   90.0, 0.10],
	["qt_rock_b",      221, 0.70, 1.30, true,   90.0, 0.10],
	["qt_rock_c",      221, 0.70, 1.30, true,   90.0, 0.10],
	# 蕨 / 灌木 / 枯木
	["qt_fern",        141, 0.85, 1.20, false,  55.0, 1.0],
	["qt_shrub",        80, 0.85, 1.20, true,   80.0, 1.0],
	["qt_deadwood",     52, 0.85, 1.20, true,   80.0, 0.18],
	# 树：旧库 113 → broad/conifer/snag（young 已 2026-11-22 退役，份额并入 broad）
	["qt_tree_broad",   68, 0.88, 1.22, true,  140.0, 1.0],
	["qt_tree_conifer", 45, 0.88, 1.22, true,  140.0, 1.0],
	["qt_tree_snag",    11, 0.90, 1.15, true,  120.0, 0.18],
	# 建筑：旧库 houses 11 → hut_cottage / hut_long / shed 按 4:4:3
	["qt_hut_cottage",   4, 1.00, 1.00, true,  200.0, 0.12],
	["qt_hut_long",      4, 1.00, 1.00, true,  200.0, 0.12],
	["qt_shed",          3, 1.00, 1.00, true,  180.0, 0.12],
	# 道具：旧库 props 76 → fence/totem/fire/dryrack/bridge/ladder
	["qt_fence",        30, 1.00, 1.00, true,  120.0, 0.18],
	["qt_fence_gate",    6, 1.00, 1.00, true,  120.0, 0.18],
	["qt_totem",         5, 1.00, 1.00, true,  150.0, 0.55],
	["qt_fire",          4, 1.00, 1.00, true,  120.0, 0.00],
	["qt_dryrack",       6, 1.00, 1.00, true,  120.0, 0.18],
	["qt_bridge",        4, 1.00, 1.00, true,  150.0, 0.18],
	["qt_ladder",        6, 1.00, 1.00, true,  120.0, 0.18],
]

# 5 群系锚点（world_gen.gd L25-124 原值）与「色相圈数」位移（_work/quad/biome_palette.py 产出）
const ANCHORS := [
	[Vector2(0, 0),     Color(0.30, 0.44, 0.20), 0.0],
	[Vector2(-72, 48),  Color(0.46, 0.35, 0.19), -0.0611],   # ember   -22 deg
	[Vector2(-66, -38), Color(0.31, 0.40, 0.38), 0.0722],    # glowmoon +26 deg
	[Vector2(60, -40),  Color(0.35, 0.30, 0.42), -0.3833],   # amethyst -138 deg
	[Vector2(62, 74),   Color(0.43, 0.34, 0.31), -0.1278],   # blossom -46 deg
]

var _density := 1.0
var _shadows := true
var _ssao := true
var _shdist := 55.0
var _splits := 2
var _frames := 120
var _out := ""
var _discrete := false      # true = 按最近群系锚点取 5 张离散色板（模拟烘焙变体）
var _grass_shadow := false  # true = 草也投阴影（对照规范硬结论）
var _pal := false           # true = 用 quad_flat_pal.gdshader（逐顶点材质类权重换色）
var _ssr := false           # 屏幕空间反射（world.tscn 现网开着）
var _ssil := false          # 屏幕空间间接光（world.tscn 现网开着）
var _vfog := false          # 体积雾（world.tscn 现网开着）
var _aces := false          # ACES 色调映射（world.tscn 现网用 ACES + exposure 0.86）
var _gradj := false         # 调整层（对比 1.12 / 饱和 1.32，world.tscn 现网开着）
var _t_start := 0
var _settled_at := -1
var _samples: Array[float] = []
var _dc := 0.0
var _prim := 0.0
var _objs := 0.0
var _nodes := 0
var _instances := 0
var _buckets := 0
var _build_ms := 0
var _load_ms := 0
var _tris := 0
var _meshes: Dictionary = {}     # name -> ArrayMesh
var _flat_mat: ShaderMaterial = null
var _biome_mats: Array[ShaderMaterial] = []   # _discrete 模式：5 份按群系烘焙的材质
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--density="):
			_density = float(a.split("=")[1])
		elif a.begins_with("--shadows="):
			_shadows = a.split("=")[1] == "1"
		elif a.begins_with("--ssao="):
			_ssao = a.split("=")[1] == "1"
		elif a.begins_with("--shdist="):
			_shdist = float(a.split("=")[1])
		elif a.begins_with("--splits="):
			_splits = int(a.split("=")[1])
		elif a.begins_with("--frames="):
			_frames = int(a.split("=")[1])
		elif a.begins_with("--out="):
			_out = a.split("=")[1]
		elif a.begins_with("--discrete="):
			_discrete = a.split("=")[1] == "1"
		elif a.begins_with("--grassshadow="):
			_grass_shadow = a.split("=")[1] == "1"
		elif a.begins_with("--pal="):
			_pal = a.split("=")[1] == "1"
		elif a.begins_with("--ssr="):
			_ssr = a.split("=")[1] == "1"
		elif a.begins_with("--ssil="):
			_ssil = a.split("=")[1] == "1"
		elif a.begins_with("--vfog="):
			_vfog = a.split("=")[1] == "1"
		elif a.begins_with("--aces="):
			_aces = a.split("=")[1] == "1"
		elif a.begins_with("--gradj="):
			_gradj = a.split("=")[1] == "1"
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	_rng.seed = 20261014
	_t_start = Time.get_ticks_msec()

	var sh: Shader
	if _pal:
		# 逐顶点材质类权重版：色板匹配在 vertex() 里做，群系色相只作用到
		# 叶/草/土/布，石头/屋瓦/火光锁死。1 个材质走天下，桶数不变。
		sh = load("res://tools/quad_flat_pal.gdshader")
	else:
		sh = load("res://tools/quad_flat.gdshader")
	if sh != null:
		_flat_mat = ShaderMaterial.new()
		_flat_mat.shader = sh
	else:
		push_error("QP 着色器加载失败，回退 StandardMaterial3D")

	_load_ms = _load_all()
	_build_env()
	_build_ground()
	_build_camera()
	_build_world()
	_build_ms = Time.get_ticks_msec() - _t_start
	print("QP built nodes=%d buckets=%d instances=%d load_ms=%d total_ms=%d density=%.2f shadows=%s ssao=%s shdist=%.0f splits=%d" % [
		_nodes, _buckets, _instances, _load_ms, _build_ms, _density,
		str(_shadows), str(_ssao), _shdist, _splits])


# 载入 26 件块面资产并统计三角数；返回耗时（ms）。这是换库收益里最容易被忽略的一项：
# 旧库 127 GLB / 92.42 MB 的后台解析 vs 新库 26 GLB / 412 KB。
func _load_all() -> int:
	var t0 := Time.get_ticks_msec()
	var da := DirAccess.open(QUAD_DIR)
	if da == null:
		push_error("QP 打不开块面目录：%s" % QUAD_DIR)
		return 0
	da.list_dir_begin()
	var fn := da.get_next()
	while fn != "":
		if fn.ends_with(".glb"):
			var ps: PackedScene = load(QUAD_DIR + fn)
			if ps != null:
				var n: Node = ps.instantiate()
				var mi: MeshInstance3D = _first_mesh(n)
				if mi != null and mi.mesh != null:
					var m: Mesh = mi.mesh
					_fix_vcol(m)
					_meshes[fn.trim_suffix(".glb")] = m
					for s in range(m.get_surface_count()):
						var arr: Array = m.surface_get_arrays(s)
						var idx = arr[Mesh.ARRAY_INDEX]
						if idx != null and (idx as PackedInt32Array).size() > 0:
							_tris += (idx as PackedInt32Array).size() / 3
						else:
							_tris += (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3
				n.free()
		fn = da.get_next()
	return Time.get_ticks_msec() - t0


func _first_mesh(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D:
		return n as MeshInstance3D
	for c in n.get_children():
		var r := _first_mesh(c)
		if r != null:
			return r
	return null


# 与 world_gen.gd L910 的 _fix_mesh_vcol 同口径，并补上它缺的两项：
# vertex_color_is_srgb=false（COLOR_0 存线性值）与 cull_mode。
func _fix_vcol(m: Mesh) -> void:
	for s in range(m.get_surface_count()):
		var mat: Material = m.surface_get_material(s)
		if mat is BaseMaterial3D:
			var b: BaseMaterial3D = mat as BaseMaterial3D
			b.vertex_color_use_as_albedo = true
			b.vertex_color_is_srgb = false
			b.cull_mode = BaseMaterial3D.CULL_BACK


func _build_env() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.34, 0.47, 0.66)
	sm.sky_horizon_color = Color(0.86, 0.80, 0.68)
	sm.ground_horizon_color = Color(0.86, 0.80, 0.68)
	sky.sky_material = sm
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.55
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.ssao_enabled = _ssao
	env.ssao_radius = 1.1
	env.ssao_intensity = 2.2
	env.ssao_power = 1.6
	env.ssao_light_affect = 0.6
	env.glow_enabled = false
	env.fog_enabled = true
	env.fog_density = 0.0009
	# 后处理开关（对照工程 world.tscn 现网配置：SSR/SSIL/体积雾/ACES/调色全开）
	if _ssr:
		env.ssr_enabled = true
		env.ssr_max_steps = 48
		env.ssr_fade_in = 0.15
		env.ssr_fade_out = 1.6
	if _ssil:
		env.ssil_enabled = true
		env.ssil_radius = 4.0
		env.ssil_intensity = 0.5
		env.ssil_sharpness = 0.98
	if _vfog:
		env.volumetric_fog_enabled = true
		env.volumetric_fog_density = 0.005
		env.volumetric_fog_length = 90.0
		env.volumetric_fog_albedo = Color(0.86, 0.82, 0.74)
		env.volumetric_fog_gi_inject = 0.5
		env.volumetric_fog_anisotropy = 0.4
	if _aces:
		env.tonemap_mode = Environment.TONE_MAPPER_ACES
		env.tonemap_exposure = 0.86
	if _gradj:
		env.adjustment_enabled = true
		env.adjustment_contrast = 1.12
		env.adjustment_saturation = 1.32
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-38, 42, 0)
	sun.light_energy = 1.65
	sun.light_color = Color(1.0, 0.94, 0.84)
	sun.shadow_enabled = _shadows
	sun.shadow_bias = 0.05
	sun.shadow_normal_bias = 1.5
	sun.shadow_blur = 1.0
	sun.directional_shadow_mode = (DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		if _splits == 2 else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS)
	sun.directional_shadow_max_distance = _shdist
	sun.directional_shadow_blend_splits = true
	sun.light_angular_distance = 0.55
	add_child(sun)


func _build_ground() -> void:
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(-WORLD * 0.5, 0, -WORLD * 0.5), Vector3(-WORLD * 0.5, 0, WORLD * 0.5),
		Vector3(WORLD * 0.5, 0, -WORLD * 0.5), Vector3(WORLD * 0.5, 0, WORLD * 0.5)])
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


# 群系色相位移：按 ANCHORS 的反距离权重混合
func _biome_hue(x: float, z: float) -> float:
	var acc := 0.0
	var ws := 0.0
	for a in ANCHORS:
		var p: Vector2 = a[0]
		var d := Vector2(x, z).distance_to(p)
		var w := 1.0 / (1.0 + d * d * 0.0025)
		acc += float(a[2]) * w
		ws += w
	return acc / maxf(0.0001, ws)


# 最近群系锚点索引（_discrete 模式下用来把实例分到 5 张离散色板）
func _biome_id(x: float, z: float) -> int:
	var best := 0
	var bd := INF
	for i in ANCHORS.size():
		var p: Vector2 = (ANCHORS[i] as Array)[0]
		var d := Vector2(x, z).distance_squared_to(p)
		if d < bd:
			bd = d
			best = i
	return best


# B 路：按（群系, 材质类旋转权重）烘焙材质。默认色相位移写在 uniform 上，
# 实例 custom data 只承担 ±3% 明度抖动 —— 色准由 CPU 侧计算保证。
func _mat_for(biome: int, bw: float) -> ShaderMaterial:
	if _flat_mat == null:
		return null
	var key := "%d|%.2f" % [biome, bw]
	for m in _biome_mats:
		if m.resource_name == key:
			return m
	var m := ShaderMaterial.new()
	m.shader = _flat_mat.shader
	m.resource_name = key
	m.set_shader_parameter("hue_uniform", float((ANCHORS[biome] as Array)[2]) * bw)
	_biome_mats.append(m)
	return m


func _build_world() -> void:
	var buckets: Dictionary = {}
	for row in PLAN:
		var name: String = row[0]
		if not _meshes.has(name):
			push_error("QP 缺资产：%s" % name)
			continue
		var cnt := int(round(float(row[1]) * _density))
		var mesh: Mesh = _meshes[name]
		for i in cnt:
			var x := _rng.randf_range(-112.0, 112.0)
			var z := _rng.randf_range(-112.0, 112.0)
			var cx := int(floor((x + WORLD * 0.5) / CHUNK))
			var cz := int(floor((z + WORLD * 0.5) / CHUNK))
			var bi := _biome_id(x, z) if _discrete else -1
			var k := "%s@%d,%d" % [name, cx, cz] if not _discrete \
				else "%s@%d,%d/b%d" % [name, cx, cz, bi]
			if not buckets.has(k):
				var sh_on: bool = bool(row[4])
				if _grass_shadow and (name == "qt_grass" or name == "qt_grass_tall"):
					sh_on = true
				buckets[k] = {"mesh": mesh, "name": name, "x": [], "z": [], "r": [],
					"s": [], "h": [], "l": [], "bi": bi,
					"shadow": sh_on, "end": float(row[5]), "bw": float(row[6])}
			var b: Dictionary = buckets[k]
			(b["x"] as Array).append(x)
			(b["z"] as Array).append(z)
			(b["r"] as Array).append(_rng.randf() * TAU)
			(b["s"] as Array).append(_rng.randf_range(float(row[2]), float(row[3])))
			(b["h"] as Array).append(_biome_hue(x, z) * float(row[6]))
			# 明度抖动严格限制在规范三档的邻域内（±3%），不是自由抖动
			(b["l"] as Array).append(1.0 + _rng.randf_range(-0.03, 0.03))

	for k in buckets:
		var b: Dictionary = buckets[k]
		var cnt2: int = (b["x"] as Array).size()
		if cnt2 < MM_MIN:
			# 小桶退回逐实例（与 world_gen.gd 的 mm_min 行为一致）
			for i in cnt2:
				var mi := MeshInstance3D.new()
				mi.mesh = b["mesh"]
				var basis := Basis(Vector3.UP, float(b["r"][i])).scaled(
					Vector3.ONE * float(b["s"][i]))
				mi.transform = Transform3D(basis, Vector3(float(b["x"][i]), 0.0, float(b["z"][i])))
				if _flat_mat != null:
					# 注意：逐 MeshInstance3D 路径拿不到 INSTANCE_CUSTOM（该内建变量
					# 只有 MultiMesh 提供），所以小桶退回时不带群系换色 —— 与
					# world_gen.gd 的 mm_min 退回行为一致，也是这套方案的真实代价。
					# 但 B 路（材质级 uniform）在逐实例路径下依然有效，这正是它的价值。
					mi.material_override = (_mat_for(int(b["bi"]) if int(b["bi"]) >= 0 else 0,
						float(b["bw"])) if _discrete else _flat_mat)
				_apply_instance_flags(mi, b)
				add_child(mi)
				_nodes += 1
				_instances += 1
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = b["mesh"]
		mm.use_custom_data = true
		mm.instance_count = cnt2
		for i in cnt2:
			var basis2 := Basis(Vector3.UP, float(b["r"][i])).scaled(
				Vector3.ONE * float(b["s"][i]))
			mm.set_instance_transform(i, Transform3D(basis2,
				Vector3(float(b["x"][i]), 0.0, float(b["z"][i]))))
			# A 路把色相塞进 custom data；B 路色相在材质里，custom data 只留明度抖动
			mm.set_instance_custom_data(i, Color(
				float(b["h"][i]), 1.0, float(b["l"][i]), 0.0) if not _discrete
				else Color(0.0, 1.0, float(b["l"][i]), 0.0))
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.name = k.replace(",", "_").replace("@", "_")
		if _flat_mat != null:
			mmi.material_override = (_mat_for(int(b["bi"]) if int(b["bi"]) >= 0 else 0,
				float(b["bw"])) if _discrete else _flat_mat)
		_apply_instance_flags(mmi, b)
		add_child(mmi)
		_nodes += 1
		_buckets += 1
		_instances += cnt2


func _apply_instance_flags(n: GeometryInstance3D, b: Dictionary) -> void:
	n.cast_shadow = (GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if bool(b["shadow"]) else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	var e := float(b["end"])
	if e > 0.0:
		n.visibility_range_end = e
		n.visibility_range_end_margin = 8.0
		n.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF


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
	var line := "QP_RESULT density=%.2f shadows=%d ssao=%d shdist=%.0f splits=%d discrete=%d grassshadow=%d ssr=%d ssil=%d vfog=%d aces=%d gradj=%d pal=%d nodes=%d buckets=%d instances=%d src_tris=%d load_ms=%d frame_ms_avg=%.3f p95=%.3f max=%.3f fps=%.1f draw_calls=%.0f primitives=%.0f objects=%.0f" % [
		_density, 1 if _shadows else 0, 1 if _ssao else 0, _shdist, _splits,
		1 if _discrete else 0, 1 if _grass_shadow else 0,
		1 if _ssr else 0, 1 if _ssil else 0, 1 if _vfog else 0,
		1 if _aces else 0, 1 if _gradj else 0, 1 if _pal else 0,
		_nodes, _buckets, _instances, _tris, _load_ms,
		avg, p95, worst, 1000.0 / maxf(0.001, avg), _dc, _prim, _objs]
	print(line)
	if _out != "":
		var f := FileAccess.open(_out, FileAccess.WRITE)
		if f != null:
			f.store_line(line)
			f.close()
	get_tree().quit()
