extends Node
## 简约块面 · 样板场景（运行时程序化摆放，不落 .tscn、不改 world.tscn）。
##
## 目的：用 26 件 quad 资产摆一小片「可读的聚落 + 林子」，在 Godot 真实管线里过一遍
##      光照、尺度、剪影密度，用来判断这个方向能不能进世界。
##
## 用法：
##   Godot_v4.7.2-stable_win64_console.exe --path D:/游戏/建模/godot res://tools/quad_place.tscn -- \
##       --out=D:/游戏/建模/_work/quad/place_eye.png [--view=eye|high|ground] [--frames=90]

var _out := ""
var _frames := 90
var _size := Vector2i(1400, 760)
var _view := "eye"
var _dir := "res://assets/quad"

var _ps: Dictionary = {}
var _rng := RandomNumberGenerator.new()
var _counts: Dictionary = {}

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			_out = a.trim_prefix("--out=")
		elif a.begins_with("--frames="):
			_frames = maxi(2, int(a.trim_prefix("--frames=")))
		elif a.begins_with("--size="):
			var s := a.trim_prefix("--size=").split("x")
			if s.size() == 2:
				_size = Vector2i(int(s[0]), int(s[1]))
		elif a.begins_with("--view="):
			_view = a.trim_prefix("--view=")
		elif a.begins_with("--dir="):
			_dir = a.trim_prefix("--dir=")

	if _out == "":
		push_error("PLACE_USAGE -- --out=D:/abs/x.png [--view=eye|high|ground]")
		get_tree().quit(2)
		return
	get_window().size = _size
	_rng.seed = 20261021

	if not _load_all():
		get_tree().quit(3)
		return

	_setup_env()

	# ── 场地：9×9 块 3 m 地砖 = 27×27 m，中间留给聚落
	_build_ground()

	# ── 聚落：3 座屋 + 棚 + 图腾 + 篝火 + 晾架 + 栅栏圈
	_build_village()

	# ── 林带：外圈 26 棵，混三个树种；内圈留空当草地
	_build_forest()

	# ── 散件：灌木 / 蕨 / 草簇 / 花毯 / 石 / 枯木
	_build_scatter()

	# ── 小桥 + 独木梯作为地标
	_place("qt_bridge", Vector3(9.2, 0.02, 5.6), deg_to_rad(22), 1.0)
	_place("qt_ladder", Vector3(-6.4, 0.0, 7.4), deg_to_rad(-58), 1.0)

	var cam := Camera3D.new()
	cam.fov = 48.0
	cam.near = 0.05
	cam.far = 400.0
	add_child(cam)
	cam.current = true
	match _view:
		"high":
			cam.position = Vector3(19.0, 24.0, 24.0)
			cam.look_at(Vector3(0, 1.0, -1.0), Vector3.UP)
		"ground":
			cam.position = Vector3(2.6, 1.55, 5.6)
			cam.look_at(Vector3(-1.2, 1.9, -6.0), Vector3.UP)
		_:
			cam.position = Vector3(4.6, 3.1, 12.8)
			cam.look_at(Vector3(-0.6, 3.2, -6.5), Vector3.UP)
	print("PLACE_BUILD counts=%s view=%s cam=%s" % [_counts, _view, cam.position])

	for i in range(_frames):
		await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img == null:
		push_error("PLACE_FAIL 取不到 viewport 图像")
		get_tree().quit(4)
		return
	if img.save_png(_out) != OK:
		push_error("PLACE_FAIL save_png")
		get_tree().quit(5)
		return
	print("PLACE_SAVED %s %dx%d" % [_out, img.get_width(), img.get_height()])
	get_tree().quit(0)


func _load_all() -> bool:
	var dir := DirAccess.open(_dir)
	if dir == null:
		push_error("PLACE_FAIL 打不开 %s" % _dir)
		return false
	for fn in dir.get_files():
		if not fn.ends_with(".glb"):
			continue
		var key := fn.get_basename()
		var p := "%s/%s" % [_dir, fn]
		var ps := load(p) as PackedScene
		if ps == null:
			push_warning("PLACE_LOAD_FAIL %s" % p)
			continue
		_ps[key] = ps
	print("PLACE_LOADED %d 件 %s" % [_ps.size(), _ps.keys()])
	return _ps.size() > 0


func _setup_env() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var mat := ProceduralSkyMaterial.new()
	mat.sky_top_color = Color(0.34, 0.47, 0.66)
	mat.sky_horizon_color = Color(0.86, 0.80, 0.68)
	mat.ground_bottom_color = Color(0.22, 0.21, 0.19)
	mat.ground_horizon_color = Color(0.62, 0.57, 0.48)
	mat.sun_angle_max = 8.0
	sky.sky_material = mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.55
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.tonemap_exposure = 1.0
	env.fog_enabled = true
	env.fog_light_color = Color(0.72, 0.66, 0.56)
	env.fog_density = 0.0009
	env.fog_sky_affect = 0.06
	env.ssao_enabled = true
	env.ssao_radius = 1.1
	env.ssao_intensity = 2.2
	env.ssao_light_affect = 0.6
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-16, 126, 0)
	sun.light_color = Color(1.0, 0.80, 0.60)
	sun.light_energy = 1.65
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 120.0
	sun.directional_shadow_blend_splits = true
	sun.light_angular_distance = 0.55
	sun.shadow_bias = 0.05
	sun.shadow_normal_bias = 1.5
	add_child(sun)


func _build_ground() -> void:
	var kinds := ["qt_tile_grass", "qt_tile_grass", "qt_tile_grass", "qt_tile_soil", "qt_tile_stone"]
	for gx in range(-4, 5):
		for gz in range(-4, 5):
			var dist := Vector2(gx, gz).length()
			# 中心用土（聚落地面），外围草，零散石地
			var key := "qt_tile_grass"
			if dist < 2.6:
				key = "qt_tile_soil"
			elif _rng.randf() < 0.10:
				key = "qt_tile_stone"
			elif _rng.randf() < 0.18:
				key = "qt_tile_soil"
			_place(key, Vector3(gx * 3.0, 0.0, gz * 3.0), _rng.randf() * TAU, 1.0)


func _build_village() -> void:
	# 3 座屋：cottage 朝南（门朝 -Z 默认），围绕一个小广场
	_place("qt_hut_cottage", Vector3(-1.6, 0.0, -5.2), deg_to_rad(8), 1.0)
	_place("qt_hut_long", Vector3(6.4, 0.0, -3.0), deg_to_rad(84), 1.0)
	_place("qt_shed", Vector3(-6.6, 0.0, -1.4), deg_to_rad(-62), 1.0)
	# 广场中心：篝火 + 图腾 + 晾架
	_place("qt_fire", Vector3(1.4, 0.0, 1.6), 0.0, 1.05)
	_place("qt_totem", Vector3(-1.1, 0.0, 3.2), deg_to_rad(24), 1.0)
	_place("qt_dryrack", Vector3(4.2, 0.0, 3.0), deg_to_rad(-16), 1.0)
	# 栅栏：三段围在聚落南侧 + 篱门居中
	_place("qt_fence", Vector3(-3.4, 0.0, 7.6), 0.0, 1.0)
	_place("qt_fence", Vector3(3.4, 0.0, 7.6), 0.0, 1.0)
	_place("qt_fence", Vector3(-10.2, 0.0, 7.6), 0.0, 1.0)
	_place("qt_fence_gate", Vector3(0.0, 0.0, 7.6), 0.0, 1.0)
	_place("qt_fence", Vector3(10.2, 0.0, 7.6), 0.0, 1.0)


func _build_forest() -> void:
	var spots: Array = []
	var tries := 0
	while spots.size() < 26 and tries < 900:
		tries += 1
		var ang := _rng.randf() * TAU
		var rad := _rng.randf_range(13.0, 21.0)
		var x := cos(ang) * rad
		var z := sin(ang) * rad
		var ok := true
		for s in spots:
			if Vector2(s.x, s.z).distance_to(Vector2(x, z)) < 3.6:
				ok = false
				break
		if not ok:
			continue
		spots.append(Vector3(x, 0, z))
		var r := _rng.randf()
		var key := "qt_tree_broad"
		if r < 0.34:
			key = "qt_tree_conifer"
		elif r < 0.62:
			key = "qt_tree_broad"
		elif r < 0.80:
			key = "qt_tree_broad"
		else:
			key = "qt_tree_snag"
		var sc := _rng.randf_range(0.88, 1.22)
		var sxz := _rng.randf_range(0.90, 1.10)
		_place(key, Vector3(x, -0.05, z), _rng.randf() * TAU,
				Vector3(sc * sxz, sc, sc * (2.0 - sxz)))
	# 近景两棵大树，压住画面两侧
	_place("qt_tree_broad", Vector3(-8.2, -0.05, 6.2), deg_to_rad(38), 1.34)
	_place("qt_tree_conifer", Vector3(9.6, -0.05, 7.8), deg_to_rad(-20), 1.28)


func _build_scatter() -> void:
	# 灌木 10 / 蕨 8 / 草簇 26 / 花毯 6 / 石 12 / 枯木 4
	for i in range(10):
		var p := _rand_pos(4.0, 16.0)
		_place("qt_shrub", p, _rng.randf() * TAU, _rng.randf_range(0.85, 1.30))
	for i in range(8):
		var p := _rand_pos(5.0, 17.0)
		_place("qt_fern", p, _rng.randf() * TAU, _rng.randf_range(0.80, 1.20))
	for i in range(64):
		var p := _rand_pos(2.6, 19.0)
		var key := "qt_grass_tall" if _rng.randf() < 0.34 else "qt_grass"
		_place(key, p, _rng.randf() * TAU, _rng.randf_range(0.85, 1.45))
	# 近景补草：地面视点的下半屏要有草，否则读作水泥地
	for i in range(22):
		var px := _rng.randf_range(-7.5, 7.5)
		var pz := _rng.randf_range(3.0, 14.0)
		var gk := "qt_grass_tall" if _rng.randf() < 0.42 else "qt_grass"
		_place(gk, Vector3(px, 0.0, pz), _rng.randf() * TAU, _rng.randf_range(0.95, 1.55))
	for i in range(6):
		var p := _rand_pos(6.0, 17.0)
		_place("qt_flower", p, _rng.randf() * TAU, _rng.randf_range(0.9, 1.4))
	for i in range(12):
		var p := _rand_pos(3.5, 19.0)
		var key := "qt_rock_a" if _rng.randf() < 0.34 else ("qt_rock_b" if _rng.randf() < 0.6 else "qt_rock_c")
		_place(key, p + Vector3(0, -0.06, 0), _rng.randf() * TAU, _rng.randf_range(0.35, 0.92))
	for i in range(4):
		var p := _rand_pos(7.0, 18.0)
		_place("qt_deadwood", p, _rng.randf() * TAU, _rng.randf_range(0.9, 1.3))


func _rand_pos(rmin: float, rmax: float) -> Vector3:
	var ang := _rng.randf() * TAU
	var rad := _rng.randf_range(rmin, rmax)
	return Vector3(cos(ang) * rad, 0.0, sin(ang) * rad)


func _place(key: String, pos: Vector3, yaw: float, sc) -> Node3D:
	if not _ps.has(key):
		push_warning("PLACE_MISSING %s" % key)
		return null
	var inst := (_ps[key] as PackedScene).instantiate() as Node3D
	inst.position = pos
	inst.rotation.y = yaw
	if sc is Vector3:
		inst.scale = sc
	else:
		inst.scale = Vector3.ONE * float(sc)
	add_child(inst)
	_force_vcol(inst)
	_counts[key] = int(_counts.get(key, 0)) + 1
	return inst


func _force_vcol(n: Node) -> void:
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		if mi.mesh != null:
			for s in range(mi.mesh.get_surface_count()):
				var m := mi.get_active_material(s)
				if m is BaseMaterial3D:
					var bm := (m as BaseMaterial3D).duplicate() as BaseMaterial3D
					bm.vertex_color_use_as_albedo = true
					bm.vertex_color_is_srgb = false
					# 简约风格必须单面剔除：双面会让背面穿出来显脏
					bm.cull_mode = BaseMaterial3D.CULL_BACK
					mi.set_surface_override_material(s, bm)
	for c in n.get_children():
		_force_vcol(c)
