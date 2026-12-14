extends Node
## 简约块面样片 · Godot 内验证：加载 4 个 quad_*.glb，排成一行，打光出图。
##
## 用法：
##   Godot_v4.7.2-stable_win64_console.exe --path D:/游戏/建模/godot res://tools/quad_preview.tscn -- \
##       --out=D:/游戏/建模/_work/quad/godot_check.png [--frames=90] [--size=1280x720] [--dir=res://assets/quad_chk]

var _out := ""
var _frames := 90
var _size := Vector2i(1280, 720)
var _dir := "res://assets/quad_chk"
var _yaw := 26.0
var _pitch := 14.0
var _dist := 1.0

const NAMES := ["tree", "hut", "rock", "ground"]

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
		elif a.begins_with("--dir="):
			_dir = a.trim_prefix("--dir=")
		elif a.begins_with("--yaw="):
			_yaw = float(a.trim_prefix("--yaw="))
		elif a.begins_with("--pitch="):
			_pitch = float(a.trim_prefix("--pitch="))
		elif a.begins_with("--dist="):
			_dist = float(a.trim_prefix("--dist="))

	if _out == "":
		push_error("QUAD_USAGE -- --out=D:/abs/x.png [--frames=90] [--size=1280x720] [--dir=res://assets/quad_chk]")
		get_tree().quit(2)
		return

	get_window().size = _size

	# ── 环境：中性灰背景 + 天光，避免项目里的 ACES/饱和把纯色判读带偏
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.16, 0.17, 0.19)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.66, 0.74)
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.tonemap_exposure = 1.0
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52, 38, 0)
	sun.light_energy = 1.15
	sun.light_color = Color(1.0, 0.96, 0.90)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 40.0
	add_child(sun)

	var cam := Camera3D.new()
	cam.fov = 42.0
	add_child(cam)
	cam.current = true

	# ── 摆 4 件：树/屋/石占 3 个位，地面片放在最左当背景板
	var slots := {
		"ground": Vector3(-4.6, 0.0, 0.0),
		"rock": Vector3(-1.7, 0.0, 0.0),
		"tree": Vector3(1.0, 0.0, 0.0),
		"hut": Vector3(4.3, 0.0, 0.0),
	}
	var loaded := 0
	var ctr := Vector3.ZERO
	for n in NAMES:
		var p := "%s/quad_%s.glb" % [_dir, n]
		if not ResourceLoader.exists(p):
			push_warning("QUAD_MISSING %s" % p)
			continue
		var ps := load(p) as PackedScene
		if ps == null:
			push_warning("QUAD_LOAD_FAIL %s" % p)
			continue
		var inst := ps.instantiate()
		inst.position = slots.get(n, Vector3.ZERO)
		if n == "ground":
			inst.scale = Vector3(1.6, 1.0, 1.6)
		add_child(inst)
		loaded += 1
		# 让材质消费顶点色（GLB 导入通常已开，这里兜底）
		_force_vcol(inst)
		ctr += inst.position

	if loaded == 0:
		push_error("QUAD_FAIL 一件都没加载")
		get_tree().quit(3)
		return
	ctr /= float(loaded)

	var d := 13.0 * _dist
	var ry := deg_to_rad(_yaw)
	var rp := deg_to_rad(_pitch)
	cam.position = ctr + Vector3(sin(ry) * cos(rp) * d, sin(rp) * d, cos(ry) * cos(rp) * d)
	cam.look_at(ctr + Vector3(0, 1.2, 0), Vector3.UP)
	print("QUAD_LOADED %d 件  cam=%s" % [loaded, cam.position])

	for i in range(_frames):
		await RenderingServer.frame_post_draw

	var img := get_viewport().get_texture().get_image()
	if img == null:
		push_error("QUAD_FAIL 取不到 viewport 图像")
		get_tree().quit(4)
		return
	var err := img.save_png(_out)
	if err != OK:
		push_error("QUAD_FAIL save_png -> %d" % err)
		get_tree().quit(5)
		return
	print("QUAD_SAVED %s %dx%d" % [_out, img.get_width(), img.get_height()])
	get_tree().quit(0)

## 递归把 mesh 实例的材质设为「顶点色为 albedo、平直着色」
func _force_vcol(n: Node) -> void:
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		for s in range(mi.mesh.get_surface_count() if mi.mesh != null else 0):
			var m := mi.get_active_material(s)
			if m is BaseMaterial3D:
				var bm := (m as BaseMaterial3D).duplicate() as BaseMaterial3D
				bm.vertex_color_use_as_albedo = true
				bm.vertex_color_is_srgb = false
				bm.cull_mode = BaseMaterial3D.CULL_DISABLED
				mi.set_surface_override_material(s, bm)
	for c in n.get_children():
		_force_vcol(c)
