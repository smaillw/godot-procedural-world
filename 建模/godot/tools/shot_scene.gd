extends Node
## 最小「加载场景 → 跑若干帧 → 存 PNG → 退出」截图工具（必须开真窗口，headless 无渲染）。
##
## 用法（注意：Godot 必须显式给场景，省略场景路径会跑 project.godot 的 main_scene）：
##   Godot_v4.7.2-stable_win64_console.exe --path <项目目录> res://tools/shot_scene.tscn -- \
##       --scene=res://scenes/gallery.tscn --out=D:/deepseek/_p1/look/gallery.png \
##       [--frames=120] [--size=1280x720] [--pitch=12]
##
## 说明：
##   * --out 需要绝对路径（含盘符），否则回落到 user:// 并打印实际路径。
##   * --pitch=<度> 给「当前相机」叠加一个抬头角，仅用于取景（不改任何场景文件）；负数=低头。
##   * --level 把当前相机的俯仰角清零（保留偏航），--yaw=<度> 强制偏航角。
##     这两个参数用来把 world 与 gallery 的**视线方向**摆成完全一致，
##     从而让「同 fov 同后处理下的天空像素」可以直接逐像素比较。
##   * 相机位置永远不动。
##   * 额外参数（如 world.tscn 的 --time=0.50 --weather=clear）会被原样透传给场景脚本，
##     本脚本只认自己那几个 --xxx= 前缀，其余忽略。
##   * 存图前会打印 SHOT_SUN / SHOT_ENV / SHOT_SKY / SHOT_CAM —— 这是「运行时真正生效」
##     的参数，用来和 .tscn 里写的静态值对账（day_night.gd 会在运行时覆盖它们）。

var _scene := ""
var _out := ""
var _frames := 120
var _size := Vector2i(1280, 720)
var _pitch := 0.0
var _level := false
var _yaw := NAN
var _cam_to := Vector3(NAN, NAN, NAN)   # --cam=x,y,z 把相机搬到任意位置（看向同一方向）
# ---- 固定斜视（饥荒式）取景：--iso 时新建一台相机，俯角/朝向/距离/焦距都可调 ----
# 不新建节点、不改场景文件是不可能的（world 的相机挂在 Player 下且被 player.gd
# 每帧驱动），所以这里在截图工具里挂一台**临时**相机并在存图后释放。
var _iso := false
var _iso_pitch := 42.0          # 俯角（度），越大越接近俯视
var _iso_yaw := 0.0             # 朝向（度），0 = 朝 -Z
var _iso_dist := 26.0           # 相机到注视点的距离（米）
var _iso_fov := 30.0            # 焦距（度），越小越「长焦压扁」= 更像等距插画
var _iso_target := Vector3(0, 0, 0)   # 注视点；默认跟随玩家当前所在位置
var _iso_target_set := false

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--scene="):
			_scene = a.trim_prefix("--scene=")
		elif a.begins_with("--out="):
			_out = a.trim_prefix("--out=")
		elif a.begins_with("--frames="):
			_frames = maxi(2, int(a.trim_prefix("--frames=")))
		elif a.begins_with("--size="):
			var s := a.trim_prefix("--size=").split("x")
			if s.size() == 2:
				_size = Vector2i(maxi(64, int(s[0])), maxi(64, int(s[1])))
		elif a.begins_with("--pitch="):
			_pitch = float(a.trim_prefix("--pitch="))
		elif a.begins_with("--yaw="):
			_yaw = float(a.trim_prefix("--yaw="))
		elif a.begins_with("--cam="):
			var c := a.trim_prefix("--cam=").split(",")
			if c.size() == 3:
				_cam_to = Vector3(float(c[0]), float(c[1]), float(c[2]))
		elif a.begins_with("--iso-pitch="):
			_iso = true
			_iso_pitch = float(a.trim_prefix("--iso-pitch="))
		elif a.begins_with("--iso-yaw="):
			_iso = true
			_iso_yaw = float(a.trim_prefix("--iso-yaw="))
		elif a.begins_with("--iso-dist="):
			_iso = true
			_iso_dist = float(a.trim_prefix("--iso-dist="))
		elif a.begins_with("--iso-fov="):
			_iso = true
			_iso_fov = float(a.trim_prefix("--iso-fov="))
		elif a.begins_with("--iso-at="):
			var t := a.trim_prefix("--iso-at=").split(",")
			if t.size() == 3:
				_iso_target = Vector3(float(t[0]), float(t[1]), float(t[2]))
				_iso_target_set = true
		elif a == "--iso":
			_iso = true
		elif a == "--level":
			_level = true

	if _scene == "" or _out == "":
		push_error("SHOT_USAGE -- --scene=res://scenes/x.tscn --out=D:/abs/x.png [--frames=120] [--size=1280x720] [--pitch=0] [--level] [--yaw=0]")
		get_tree().quit(2)
		return

	if not _out.is_absolute_path():
		push_warning("SHOT_WARN --out 不是绝对路径，改写进 user:// : %s" % _out)
		_out = "user://" + _out
	var dir := _out.get_base_dir()
	if dir != "" and not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)

	var ps := load(_scene) as PackedScene
	if ps == null:
		push_error("SHOT_FAIL 无法 load %s" % _scene)
		get_tree().quit(3)
		return

	var t0 := Time.get_ticks_msec()
	var inst := ps.instantiate()
	add_child(inst)
	print("SHOT_LOADED %s in %d ms" % [_scene, Time.get_ticks_msec() - t0])

	# player.gd 会 _ready 里抓鼠标；抓着的鼠标一动就会转视角 → 截图不确定。这里放开。
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	get_window().size = _size
	await get_tree().process_frame

	var cam := get_viewport().get_camera_3d()
	if _iso:
		cam = _make_iso_cam(inst, cam)
	if cam == null:
		push_error("SHOT_FAIL 场景里没有 current Camera3D（截图会是空屏）")
	elif not _iso:
		var r := cam.global_rotation
		if _level:
			# 视线完全水平：连滚转也清零，否则天空带逐行统计会被 1.5° 滚转带偏
			r.x = 0.0
			r.z = 0.0
		if not is_nan(_yaw):
			r.y = deg_to_rad(_yaw)
		if _level or not is_nan(_yaw):
			cam.global_rotation = r
		if not is_nan(_cam_to.x):
			cam.global_position = _cam_to
		if _pitch != 0.0:
			cam.rotation.x += deg_to_rad(_pitch)
	if cam != null:
		print("SHOT_CAM name=%s global_pos=%s rot=%s fwd=%s fov=%.1f near=%.2f far=%.1f iso=%s" % [
			cam.name, cam.global_position, cam.global_rotation, -cam.global_transform.basis.z,
			cam.fov, cam.near, cam.far, str(_iso)])

	_dump_runtime(inst)

	for i in range(_frames):
		# 生成是分帧的：玩家落点在一百多帧后才定下来，iso 相机每帧重新对准一次，
		# 否则会拍到生成中途的空地。
		if _iso and _iso_cam != null and i % 20 == 0:
			_aim_iso(_iso_cam, inst)
			_iso_cam.make_current()
		await RenderingServer.frame_post_draw

	var img := get_viewport().get_texture().get_image()
	if img == null:
		push_error("SHOT_FAIL 取不到 viewport 图像")
		get_tree().quit(4)
		return
	var err := img.save_png(_out)
	if err != OK:
		push_error("SHOT_FAIL save_png(%s) -> %d" % [_out, err])
		get_tree().quit(5)
		return
	print("SHOT_SAVED %s %dx%d" % [_out, img.get_width(), img.get_height()])
	get_tree().quit(0)

## 造一台临时固定斜视相机（饥荒式）。返回新相机；存图后不需要手动释放，
## 本节点退出时整棵树一起销毁。
## 为什么不改场景：world 的 Camera3D 挂在 Player 下并被 player.gd 每帧按鼠标
## 驱动，改它的 transform 会在下一帧被覆盖；挂一台独立相机并 make_current()
## 才是非侵入的做法（不写任何场景文件）。
func _make_iso_cam(root: Node, old: Camera3D) -> Camera3D:
	var c := Camera3D.new()
	c.name = "IsoCam"
	c.fov = _iso_fov
	c.near = 0.10
	c.far = 600.0
	add_child(c)
	if not _iso_target_set:
		# 默认注视玩家脚下：玩家位置在生成末尾才被 _place_player() 定下来，
		# 所以先取 Player 当前值，帧循环里再跟一次（见 _aim_iso）。
		var p := root.get_node_or_null("Player") as Node3D
		if p != null:
			_iso_target = p.global_position
	_aim_iso(c, root)
	c.make_current()
	if old != null and old != c:
		old.current = false
	return c

## 把 iso 相机摆到「注视点 + 俯角/朝向/距离」决定的位置。
func _aim_iso(c: Camera3D, root: Node) -> void:
	if not _iso_target_set:
		var p := root.get_node_or_null("Player") as Node3D
		if p != null:
			_iso_target = Vector3(p.global_position.x, p.global_position.y - 1.0,
				p.global_position.z)
	var pitch := deg_to_rad(clampf(_iso_pitch, 5.0, 88.0))
	var yaw := deg_to_rad(_iso_yaw)
	# 球坐标：从注视点沿 +Z 后退，再按 yaw 绕 Y 转、按 pitch 抬起来
	var back := Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
	c.global_position = _iso_target + back * _iso_dist
	c.look_at(_iso_target, Vector3.UP)

var _iso_cam: Camera3D = null

func _dump_runtime(root: Node) -> void:
	var sun := root.get_node_or_null("Sun") as DirectionalLight3D
	if sun == null:
		sun = root.find_child("Sun", true, false) as DirectionalLight3D
	if sun != null:
		print("SHOT_SUN rot=%s color=%s energy=%.3f sky_mode=%d shadow=%s" % [
			sun.rotation, sun.light_color, sun.light_energy, sun.sky_mode, sun.shadow_enabled])
	else:
		print("SHOT_SUN none")

	var we := root.get_node_or_null("WorldEnvironment") as WorldEnvironment
	if we == null:
		we = root.find_child("WorldEnvironment", true, false) as WorldEnvironment
	if we == null or we.environment == null:
		print("SHOT_ENV none")
		return
	var e := we.environment
	print("SHOT_ENV fog_density=%.5f fog_color=%s fog_sky_affect=%.3f vfog=%.5f vfog_albedo=%s ambient_color=%s ambient_energy=%.3f exposure=%.3f contrast=%.2f saturation=%.2f" % [
		e.fog_density, e.fog_light_color, e.fog_sky_affect, e.volumetric_fog_density,
		e.volumetric_fog_albedo, e.ambient_light_color, e.ambient_light_energy,
		e.tonemap_exposure, e.adjustment_contrast, e.adjustment_saturation])
	if e.sky != null and e.sky.sky_material is ShaderMaterial:
		var m := e.sky.sky_material as ShaderMaterial
		print("SHOT_SKY shader=%s top=%s horizon=%s cloud=%s shadow=%s coverage=%s softness=%s scale=%s glow=%s cloud_time=%s star=%s" % [
			m.shader.resource_path if m.shader != null else "<null>",
			m.get_shader_parameter("sky_top_color"), m.get_shader_parameter("sky_horizon_color"),
			m.get_shader_parameter("cloud_color"), m.get_shader_parameter("cloud_shadow_color"),
			m.get_shader_parameter("cloud_coverage"), m.get_shader_parameter("cloud_softness"),
			m.get_shader_parameter("cloud_scale"), m.get_shader_parameter("sun_glow"),
			m.get_shader_parameter("cloud_time"), m.get_shader_parameter("star_amount")])
	elif e.sky != null:
		print("SHOT_SKY material=%s（非 ShaderMaterial）" % e.sky.sky_material)
	else:
		print("SHOT_SKY none")
