extends Node
## 标定用截图工具：在 shot_scene 的基础上支持**运行时覆盖 Environment 参数**。
##
## 用法（与 shot_scene 完全兼容，额外多出 --env 参数）：
##   Godot_v4.7.2-stable_win64_console.exe --path <项目> res://tools/shot_cal.tscn -- \
##       --scene=res://scenes/world.tscn --out=D:/abs/x.png \
##       --iso-at=-6,16.4,-6 --iso-dist=46 --iso-pitch=34 --size=1600x900 --frames=300 \
##       --env=fog_density:0.010 --env=adjustment_contrast:1.14
##
## --env 可以重复；格式 `<属性名>:<浮点值>`。覆盖发生在**帧循环跑完之后、取图之前**，
## 因为 day_night.gd 每帧都会按时间重算雾与光照，提前设会被覆盖掉。

var _scene := ""
var _out := ""
var _frames := 300
var _size := Vector2i(1600, 900)
var _iso := false
var _iso_pitch := 42.0
var _iso_yaw := 0.0
var _iso_dist := 26.0
var _iso_fov := 30.0
var _iso_target := Vector3.ZERO
var _iso_target_set := false
var _env_over := {}          # String -> float
var _sun_over := {}          # String -> float
var _grid: Array = []        # [ [key, [v...]], [key, [v...]] ]  最多 2 轴
var _iso_cam: Camera3D = null
## 视角模式："" 表示沿用 --iso-* 临时相机（老行为）；"first"/"third" 表示
## 把游戏自带的 IsoCamera 切到对应档位，用**玩家真实视角**取景。
## 这两种视角下不能再造临时相机 —— 那样测的就不是玩家看到的东西了。
var _view := ""
var _skytime := -1.0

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
		elif a.begins_with("--view="):
			_view = a.trim_prefix("--view=")
		elif a.begins_with("--skytime="):
			_skytime = a.substr(10).to_float()
		elif a.begins_with("--env="):
			var kv := a.trim_prefix("--env=").split(":")
			if kv.size() == 2:
				_env_over[kv[0]] = float(kv[1])
		elif a.begins_with("--sun="):
			var ks := a.trim_prefix("--sun=").split(":")
			if ks.size() == 2:
				_sun_over[ks[0]] = float(ks[1])
		elif a.begins_with("--grid="):
			# 例：--grid=fog_density:0.004,0.006,0.010  （--out 里必须含 %s 或 %d）
			var body := a.trim_prefix("--grid=")
			var ci := body.find(":")
			if ci > 0:
				var vals: Array = []
				for v in body.substr(ci + 1).split(","):
					vals.append(float(v))
				_grid.append([body.substr(0, ci), vals])

	if _scene == "" or _out == "":
		push_error("SHOT_USAGE -- --scene=res://scenes/x.tscn --out=D:/abs/x.png [--env=k:v ...]")
		get_tree().quit(2)
		return

	if not _out.is_absolute_path():
		_out = "user://" + _out
	var dir := _out.get_base_dir()
	if dir != "" and not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)

	var ps := load(_scene) as PackedScene
	if ps == null:
		push_error("SHOT_FAIL 无法 load %s" % _scene)
		get_tree().quit(3)
		return

	# 主场景就是 world.tscn 时，引擎已经实例化过一份 —— 直接复用它，
	# 别再 add 第二份（两个世界并存 = 双份 GPUParticles/环境，曾致 signal 11 崩溃）
	var inst: Node = get_tree().current_scene
	var reused := false
	if inst != null and inst.scene_file_path == _scene:
		reused = true
		print("[SHOTCAL] reusing current_scene as world")
	else:
		inst = ps.instantiate()
		add_child(inst)
	print("[SHOTCAL] world ready reused=", reused)
	if _skytime >= 0.0:
		var dn0 := inst.get_node_or_null("DayNight")
		if dn0 == null:
			for c0 in inst.get_children():
				if c0.has_method("season_name"):
					dn0 = c0
					break
		if dn0 != null:
			dn0.set("t", _skytime)
			dn0.set("_sky_time", _skytime)
			print("SHOT_SKYTIME %.3f" % _skytime)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	get_window().size = _size
	await get_tree().process_frame

	var cam := get_viewport().get_camera_3d()
	if _view != "":
		_use_game_camera(inst)
	elif _iso:
		cam = _make_iso_cam(inst, cam)

	var game_cam: Camera3D = null
	for i in range(_frames):
		if _view != "" and (i % 30 == 0 or game_cam == null):
			# 直接用游戏 IsoCamera 内部的 IsoCam（get_camera_3d() 会拿到
			# Player/Head/Camera3D —— tscn 里它先注册，current 一直被它占着）
			var ico := inst.get_node_or_null("IsoCamera")
			var vc: Camera3D = null
			if ico != null:
				vc = ico.get_node_or_null("IsoCam")
				if vc == null:
					var got = ico.get("_cam")
					if got is Camera3D:
						vc = got
			if i == 0:
				print("SHOT_CAMDBG ico=%s vc=%s cur=%s" % [str(ico), str(vc),
					str(get_viewport().get_camera_3d())])
			if vc != null:
				vc.make_current()
				game_cam = vc
		elif _view == "" and _iso and _iso_cam != null and i % 20 == 0:
			_aim_iso(_iso_cam, inst)
			_iso_cam.make_current()
		await RenderingServer.frame_post_draw

	if _view != "" and game_cam != null:
		print("SHOT_CAM3 pos=%s rot=%s fwd=%s" % [game_cam.global_position,
			game_cam.global_rotation, -game_cam.global_transform.basis.z])
	# 帧跑完之后再覆盖环境参数（day_night 每帧重算雾，早设会被冲掉）
	_apply_env(inst)
	_apply_sun(inst)
	# 网格模式的基线 = 上面这轮覆盖后的状态
	env_base = _snap(inst, _all_keys())

	if _grid.is_empty():
		# 覆盖发生在帧循环之后，必须再走两帧才会真正被渲染进 viewport，
		# 否则取到的是覆盖前的画面（第一次做标定就栽在这里：三张雾图完全一样）。
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		_shoot(inst, _out)
		get_tree().quit(0)
		return

	# 网格模式：每轴一组取值，笛卡尔积逐张出图
	var combos: Array = [[]]
	for axis in _grid:
		var nxt: Array = []
		for c in combos:
			for v in axis[1]:
				var cc: Array = c.duplicate()
				cc.append([axis[0], v])
				nxt.append(cc)
		combos = nxt
	var idx := 0
	for c in combos:
		_restore(inst, env_base)
		for kv in c:
			_set_one(inst, kv[0], kv[1])
		var path := _out
		if "%d" in path:
			path = path % idx
		elif "%s" in path:
			path = path % _tag(c)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		_shoot(inst, path)
		idx += 1
	get_tree().quit(0)

func _tag(c: Array) -> String:
	var parts: Array = []
	for kv in c:
		parts.append("%s=%s" % [kv[0], str(kv[1])])
	return "__".join(parts).replace(".", "p").replace("/", "_")

## 记录被覆盖属性的原值，网格模式每轮复原
var env_base := {}

func _all_keys() -> Array:
	var ks: Array = []
	for a in _grid:
		if not ks.has(a[0]):
			ks.append(a[0])
	for k in _env_over:
		if not ks.has(k):
			ks.append(k)
	for k in _sun_over:
		if not ks.has(k):
			ks.append(k)
	return ks

func _snap(root: Node, keys: Array) -> Dictionary:
	var d := {"env": {}, "sun": {}}
	var we := _we(root)
	var sun := _sun(root)
	for k in keys:
		if we != null and we.environment != null:
			var known := {}
			for p in we.environment.get_property_list():
				known[String(p["name"])] = true
			if known.has(String(k)):
				d["env"][k] = we.environment.get(String(k))
				continue
		if sun != null:
			d["sun"][k] = sun.get(String(k))
	return d

func _restore(root: Node, d: Dictionary) -> void:
	var we := _we(root)
	if we != null and we.environment != null:
		for k in d["env"]:
			we.environment.set(k, d["env"][k])
	var sun := _sun(root)
	if sun != null:
		for k in d["sun"]:
			sun.set(k, d["sun"][k])

func _set_one(root: Node, key: String, v: float) -> void:
	var we := _we(root)
	if we != null and we.environment != null:
		var known := {}
		for p in we.environment.get_property_list():
			known[String(p["name"])] = true
		if known.has(key):
			we.environment.set(key, v)
			return
	var sun := _sun(root)
	if sun != null:
		sun.set(key, v)
		return
	push_warning("SHOT_WARN 找不到属性 %s（忽略）" % key)

func _we(root: Node) -> WorldEnvironment:
	var we := root.get_node_or_null("WorldEnvironment") as WorldEnvironment
	if we == null:
		we = root.find_child("WorldEnvironment", true, false) as WorldEnvironment
	return we

func _sun(root: Node) -> DirectionalLight3D:
	var sun := root.get_node_or_null("Sun") as DirectionalLight3D
	if sun == null:
		sun = root.find_child("Sun", true, false) as DirectionalLight3D
	return sun

## DayNight 与云层 shader 每帧改环境参数，标定前必须冻住，否则覆盖值下一帧就被冲掉。
func _freeze(root: Node, on: bool) -> void:
	var dn := root.get_node_or_null("DayNight")
	if dn == null:
		dn = root.find_child("DayNight", true, false)
	if dn != null:
		dn.set_process(not on)
		dn.set_physics_process(not on)
		dn.set_process_input(not on)

func _shoot(root: Node, path: String) -> void:
	var img := get_viewport().get_texture().get_image()
	if img == null:
		push_error("SHOT_FAIL 取不到 viewport 图像")
		return
	var err := img.save_png(path)
	if err != OK:
		push_error("SHOT_FAIL save_png(%s) -> %d" % [path, err])
		return
	print("SHOT_SAVED %s %dx%d" % [path, img.get_width(), img.get_height()])

	# day_night.gd 每帧都会重算 fog_density / fog_light_color，直接设会被下一帧冲掉。
	# 所以先把 DayNight / 云层动画停掉，再覆盖，再走两帧让它真正进渲染。
func _apply_env(root: Node) -> void:
	_freeze(root, true)
	if _env_over.is_empty():
		return
	var we := root.get_node_or_null("WorldEnvironment") as WorldEnvironment
	if we == null:
		we = root.find_child("WorldEnvironment", true, false) as WorldEnvironment
	if we == null or we.environment == null:
		push_error("SHOT_FAIL 找不到 WorldEnvironment，--env 全部未生效")
		return
	var e := we.environment
	var known := {}
	for p in e.get_property_list():
		known[String(p["name"])] = true
	var done: Array = []
	for k in _env_over:
		if known.has(String(k)):
			e.set(String(k), _env_over[k])
			done.append("%s=%s" % [k, str(_env_over[k])])
		else:
			push_warning("SHOT_WARN 环境无属性 %s（忽略）" % k)
	print("SHOT_ENV_OVERRIDE %s" % str(done))

func _apply_sun(root: Node) -> void:
	if _sun_over.is_empty():
		return
	var sun := root.get_node_or_null("Sun") as DirectionalLight3D
	if sun == null:
		sun = root.find_child("Sun", true, false) as DirectionalLight3D
	if sun == null:
		push_error("SHOT_FAIL 找不到 Sun，--sun 全部未生效")
		return
	var done: Array = []
	for k in _sun_over:
		sun.set(String(k), _sun_over[k])
		done.append("%s=%s" % [k, str(_sun_over[k])])
	print("SHOT_SUN_OVERRIDE %s" % str(done))

## 切到游戏自带 IsoCamera 的第一/第三人称档位。
## 这样截出来的就是玩家真正看到的画面（FOV、近裁面、第三人称避让、模型隐藏全都一致）。
func _use_game_camera(root: Node) -> void:
	var iso := root.get_node_or_null("IsoCamera")
	if iso == null:
		push_error("SHOT_FAIL --view 需要 World/IsoCamera")
		return
	# iso_camera.gd 的 View 枚举：0=ISO 1=THIRD 2=FIRST
	var m := 0
	if _view == "third":
		m = 1
	elif _view == "first":
		m = 2
	iso.call("set_mode", m)
	# 第三/第一人称给一个带俯角的默认视角：默认 look_pitch 12° 太平，
	# 站在坡沿时画面下半被坡挡死、上半全天空（实测整屏灰蓝）。
	if _view == "third":
		iso.set("look_pitch", 26.0)
		iso.set("yaw_deg", 210.0)
	elif _view == "first":
		iso.set("look_pitch", 8.0)
	print("SHOT_VIEW %s" % _view)
	if _skytime >= 0.0:
		var dn := root.get_node_or_null("DayNight")
		if dn == null:
			for c in root.get_children():
				if c.has_method("season_name"):
					dn = c
					break
		if dn != null:
			dn.set("t", _skytime)
			dn.set("_sky_time", _skytime)
			print("SHOT_SKYTIME %.3f -> %s" % [_skytime, dn.get_class()])

func _make_iso_cam(root: Node, old: Camera3D) -> Camera3D:
	var c := Camera3D.new()
	c.name = "IsoCam"
	c.fov = _iso_fov
	c.near = 0.10
	c.far = 600.0
	add_child(c)
	_aim_iso(c, root)
	c.make_current()
	if old != null and old != c:
		old.current = false
	_iso_cam = c
	return c

func _aim_iso(c: Camera3D, root: Node) -> void:
	if not _iso_target_set:
		var p := root.get_node_or_null("Player") as Node3D
		if p != null:
			_iso_target = Vector3(p.global_position.x, p.global_position.y - 1.0,
				p.global_position.z)
	var pitch := deg_to_rad(clampf(_iso_pitch, 5.0, 88.0))
	var yaw := deg_to_rad(_iso_yaw)
	var back := Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
	c.global_position = _iso_target + back * _iso_dist
	c.look_at(_iso_target, Vector3.UP)
