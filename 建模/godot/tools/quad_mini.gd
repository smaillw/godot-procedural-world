extends Node
## 简约块面 · 迷你样板场景（纯运行时程序化摆放，不落 .tscn、不改 world.tscn）。
##
## 目的：把 4 个 quad_*.glb 摆成一小片真实可读的场景（地面 / 林子 / 小屋 / 石头），
##      在 Godot 真实管线里过一遍光照与尺度，用来判断「这个方向能不能进世界」。
##
## 用法：
##   Godot_v4.7.2-stable_win64_console.exe --path D:/游戏/建模/godot res://tools/quad_mini.tscn -- \
##       --out=D:/游戏/建模/_work/quad/mini_eye.png [--view=eye|high] [--frames=90] [--size=1400x760]

var _out := ""
var _frames := 90
var _size := Vector2i(1400, 760)
var _view := "eye"
var _dir := "res://assets/quad_chk"

const TILE := 3.0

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
		push_error("MINI_USAGE -- --out=D:/abs/x.png [--view=eye|high]")
		get_tree().quit(2)
		return

	get_window().size = _size

	var ps: Dictionary = {}
	for n in ["tree", "hut", "rock", "ground"]:
		var p := "%s/quad_%s.glb" % [_dir, n]
		if not ResourceLoader.exists(p):
			push_error("MINI_MISSING %s" % p)
			get_tree().quit(3)
			return
		ps[n] = load(p) as PackedScene

	# ── 黄昏环境：暖低角度太阳 + 冷天光 + 淡雾，接近参考图的时段
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var mat := ProceduralSkyMaterial.new()
	mat.sky_top_color = Color(0.20, 0.26, 0.40)
	mat.sky_horizon_color = Color(0.72, 0.63, 0.52)
	mat.ground_bottom_color = Color(0.14, 0.13, 0.12)
	mat.ground_horizon_color = Color(0.55, 0.48, 0.40)
	mat.sun_angle_max = 6.0
	sky.sky_material = mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.62
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.tonemap_exposure = 1.0
	env.fog_enabled = true
	env.fog_light_color = Color(0.70, 0.64, 0.55)
	env.fog_density = 0.0022
	env.fog_sky_affect = 0.10
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-14, 128, 0)
	sun.light_color = Color(1.0, 0.79, 0.58)
	sun.light_energy = 1.55
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 90.0
	sun.directional_shadow_blend_splits = true
	sun.light_angular_distance = 0.6
	add_child(sun)

	var rng := RandomNumberGenerator.new()
	rng.seed = 20261021

	# ── 地面：7×7 块 3 m 地砖，交界处抬高 0.2 m 的"台阶"读作地形起伏
	var tiles: Array = []
	for gx in range(-3, 4):
		for gz in range(-3, 4):
			var t := ps["ground"].instantiate() as Node3D
			t.position = Vector3(gx * TILE, 0.0, gz * TILE)
			t.rotation.y = wrapf(rng.randf_range(-0.05, 0.05) + roundi(rng.randf_range(0, 3)) * PI * 0.5, -PI, PI)
			t.scale = Vector3(1.0, 1.0, 1.0) * rng.randf_range(0.97, 1.03)
			add_child(t)
			_force_vcol(t)
			tiles.append(t)

	# ── 树：正中一片 10 棵 + 外圈 8 棵，尺度 3.2–4.6 倍（GLB 高 11.11 m → 目标 8–13 m 视觉一致）
	var tree_spots: Array = []
	for i in range(18):
		var ang := rng.randf() * TAU
		var rad := rng.randf_range(4.5, 13.0)
		var x := cos(ang) * rad
		var z := sin(ang) * rad
		var ok := true
		for s in tree_spots:
			if Vector2(s.x, s.z).distance_to(Vector2(x, z)) < 3.4:
				ok = false
				break
		if not ok:
			continue
		tree_spots.append(Vector3(x, 0, z))
		var tr := ps["tree"].instantiate() as Node3D
		tr.position = Vector3(x, -0.05, z)
		tr.rotation.y = rng.randf() * TAU
		var sc := rng.randf_range(0.78, 1.12)
		tr.scale = Vector3(sc * rng.randf_range(0.92, 1.08), sc, sc * rng.randf_range(0.92, 1.08))
		add_child(tr)
		_force_vcol(tr)

	# ── 小屋：3 座，比树更远，形成聚落剪影
	var hut_slots := [Vector3(-9.5, 0, -7.0), Vector3(2.5, 0, -12.5), Vector3(11.0, 0, 1.0)]
	for i in range(hut_slots.size()):
		var h := ps["hut"].instantiate() as Node3D
		h.position = hut_slots[i]
		h.rotation.y = [0.35, -0.9, 1.9][i]
		h.scale = Vector3.ONE * rng.randf_range(0.94, 1.06)
		add_child(h)
		_force_vcol(h)

	# ── 石头：散 14 块，小的当灌木/碎石，大的当地标
	for i in range(14):
		var ang2 := rng.randf() * TAU
		var rad2 := rng.randf_range(2.0, 14.0)
		var rk := ps["rock"].instantiate() as Node3D
		rk.position = Vector3(cos(ang2) * rad2, rng.randf_range(-0.15, 0.0), sin(ang2) * rad2)
		rk.rotation.y = rng.randf() * TAU
		var rs := rng.randf_range(0.18, 0.62)
		rk.scale = Vector3(rs * rng.randf_range(0.8, 1.3), rs * rng.randf_range(0.6, 1.1), rs * rng.randf_range(0.8, 1.3))
		add_child(rk)
		_force_vcol(rk)

	var cam := Camera3D.new()
	cam.fov = 48.0
	cam.near = 0.05
	cam.far = 300.0
	add_child(cam)
	cam.current = true
	if _view == "high":
		cam.position = Vector3(15.5, 13.5, 20.5)
		cam.look_at(Vector3(0, 3.0, -2.0), Vector3.UP)
	else:
		cam.position = Vector3(2.2, 1.75, 9.6)
		cam.look_at(Vector3(-0.6, 3.4, -7.0), Vector3.UP)
	print("MINI_BUILD trees=%d tiles=%d view=%s cam=%s" % [tree_spots.size(), tiles.size(), _view, cam.position])

	for i in range(_frames):
		await RenderingServer.frame_post_draw

	var img := get_viewport().get_texture().get_image()
	if img == null:
		push_error("MINI_FAIL 取不到 viewport 图像")
		get_tree().quit(4)
		return
	var err := img.save_png(_out)
	if err != OK:
		push_error("MINI_FAIL save_png -> %d" % err)
		get_tree().quit(5)
		return
	print("MINI_SAVED %s %dx%d" % [_out, img.get_width(), img.get_height()])
	get_tree().quit(0)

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
					bm.cull_mode = BaseMaterial3D.CULL_DISABLED
					mi.set_surface_override_material(s, bm)
	for c in n.get_children():
		_force_vcol(c)
