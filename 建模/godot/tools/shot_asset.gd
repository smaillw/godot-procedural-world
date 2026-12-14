extends Node
## 单件资产样张：把一个 glb 摆在原点，按包围盒自动取景，中性光，出一张方图。
## 用途：批量出 18 张 → python 拼成带标签的对照表，用来判断「这件资产做得对不对」。
##
## 用法：
##   Godot_v4.7.2-stable_win64_console.exe --path D:/游戏/建模/godot res://tools/shot_asset.tscn -- \
##       --glb=res://assets/quad/qt_grass.glb --out=D:/abs/x.png \
##       [--size=460x460] [--frames=60] [--yaw=34] [--pitch=16] [--pad=1.55] [--ground=1]

var _glb := ""
var _out := ""
var _size := Vector2i(460, 460)
var _frames := 60
var _yaw := 34.0
var _pitch := 16.0
var _pad := 1.55
var _ground := 1

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--glb="):
			_glb = a.trim_prefix("--glb=")
		elif a.begins_with("--out="):
			_out = a.trim_prefix("--out=")
		elif a.begins_with("--size="):
			var s := a.trim_prefix("--size=").split("x")
			if s.size() == 2:
				_size = Vector2i(int(s[0]), int(s[1]))
		elif a.begins_with("--frames="):
			_frames = maxi(2, int(a.trim_prefix("--frames=")))
		elif a.begins_with("--yaw="):
			_yaw = float(a.trim_prefix("--yaw="))
		elif a.begins_with("--pitch="):
			_pitch = float(a.trim_prefix("--pitch="))
		elif a.begins_with("--pad="):
			_pad = float(a.trim_prefix("--pad="))
		elif a.begins_with("--ground="):
			_ground = int(a.trim_prefix("--ground="))

	if _glb == "" or _out == "":
		push_error("ASSET_USAGE -- --glb=res://... --out=D:/abs/x.png")
		get_tree().quit(2)
		return

	get_window().size = _size

	# 中性环境：不用项目的 ACES/饱和，否则判读不了本体色
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.20, 0.22, 0.24)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.66, 0.70, 0.78)
	env.ambient_light_energy = 0.50
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.tonemap_exposure = 1.0
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48.0, 34.0, 0.0)
	sun.light_energy = 1.10
	sun.light_color = Color(1.0, 0.97, 0.92)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 40.0
	add_child(sun)

	if _ground == 1:
		var gm := MeshInstance3D.new()
		var pm := PlaneMesh.new()
		pm.size = Vector2(40, 40)
		gm.mesh = pm
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.30, 0.32, 0.28)
		mat.roughness = 1.0
		gm.material_override = mat
		add_child(gm)

	if not ResourceLoader.exists(_glb):
		push_error("ASSET_MISSING %s" % _glb)
		get_tree().quit(3)
		return
	var ps := load(_glb) as PackedScene
	if ps == null:
		push_error("ASSET_LOAD_FAIL %s" % _glb)
		get_tree().quit(4)
		return
	var inst := ps.instantiate()
	add_child(inst)
	_force_vcol(inst)

	# 包围盒（世界空间）
	var aabb := _world_aabb(inst)
	if aabb.size == Vector3.ZERO:
		aabb = AABB(Vector3(-0.5, 0, -0.5), Vector3(1, 1, 1))
	var ctr := aabb.get_center()
	var radius := maxf(aabb.size.y, maxf(aabb.size.x, aabb.size.z)) * 0.5
	radius = maxf(radius, 0.08)

	var cam := Camera3D.new()
	cam.fov = 38.0
	add_child(cam)
	cam.current = true
	var ry := deg_to_rad(_yaw)
	var rp := deg_to_rad(_pitch)
	var d := radius * _pad / tan(deg_to_rad(cam.fov * 0.5)) * 1.15
	cam.position = Vector3(ctr.x + sin(ry) * cos(rp) * d,
						   ctr.y + sin(rp) * d + radius * 0.10,
						   ctr.z + cos(ry) * cos(rp) * d)
	cam.look_at(ctr, Vector3.UP)
	print("ASSET_FRAME %s aabb=(%.2f,%.2f,%.2f)->(%.2f,%.2f,%.2f) d=%.2f" %
		[_glb.get_file(), aabb.position.x, aabb.position.y, aabb.position.z,
		 aabb.size.x, aabb.size.y, aabb.size.z, d])

	for i in range(_frames):
		await RenderingServer.frame_post_draw

	var img := get_viewport().get_texture().get_image()
	if img == null:
		push_error("ASSET_FAIL 取不到 viewport 图像")
		get_tree().quit(5)
		return
	if img.save_png(_out) != OK:
		push_error("ASSET_FAIL save_png")
		get_tree().quit(6)
		return
	print("ASSET_SAVED %s" % _out)
	get_tree().quit(0)

func _world_aabb(n: Node) -> AABB:
	var out := AABB()
	var first := true
	for mi in _all_mesh(n):
		var b: AABB = (mi as MeshInstance3D).global_transform * (mi as MeshInstance3D).get_aabb()
		if first:
			out = b
			first = false
		else:
			out = out.merge(b)
	return out

func _all_mesh(n: Node) -> Array:
	var r := []
	if n is MeshInstance3D:
		r.append(n)
	for c in n.get_children():
		r.append_array(_all_mesh(c))
	return r

func _force_vcol(n: Node) -> void:
	for mi in _all_mesh(n):
		var m := mi as MeshInstance3D
		if m.mesh == null:
			continue
		for s in range(m.mesh.get_surface_count()):
			var mat := m.get_active_material(s)
			if mat is BaseMaterial3D:
				var bm := (mat as BaseMaterial3D).duplicate() as BaseMaterial3D
				bm.vertex_color_use_as_albedo = true
				bm.vertex_color_is_srgb = false
				m.set_surface_override_material(s, bm)
