# -*- coding: utf-8 -*-
# 简易测试场景：把三只 MC 生物放进一块草地，方便直接按 F6 观察行为。
#
# 用法：
#   1) 编辑器里打开 res://demo/creature_arena.tscn，按 F6（当前场景）运行
#   2) 命令行：godot --path <项目目录> res://demo/creature_arena.tscn
#
# 操作：WASD 移动 / Shift 疾跑 / 空格 打一下 2.6m 内最近的动物
# 观察：鹿被打了会狂奔→停下回头→再慢走；野猪先抬头看，被打了才撞；
#      狼会主动追（本场景没有昼夜节点，狼白天也在）
extends Node3D

const PLAYER_SCRIPT := "res://demo/demo_player.gd"
const CREATURE_SCRIPT := "res://scripts/ai/creature.gd"
const STATE_NAMES := ["游荡", "警戒", "攻击", "逃跑", "死亡"]

var _player: CharacterBody3D
var _cam: Camera3D
var _hud: Label
var _animals: Array = []

func _ready() -> void:
	_build_environment()
	_build_ground()
	_build_obstacles()
	_build_player()
	_spawn_animals()
	_build_hud()
	# 截图模式：godot ... res://demo/creature_arena.tscn -- --shot [--tele]
	var args := OS.get_cmdline_user_args()
	if args.has("--tele"):
		_player.set("_tele", true)
	if args.has("--shot"):
		await get_tree().create_timer(1.8).timeout
		_shot("res://demo/demo_shot_tele.png" if args.has("--tele") else "res://demo/demo_shot.png")
		get_tree().quit()

func _process(_delta: float) -> void:
	if _hud == null or _player == null:
		return
	var nearest: Node3D = null
	var best := 9999.0
	for a in _animals:
		if not is_instance_valid(a):
			continue
		# HUD 上的距离与攻击判定同口径：水平 XZ 距离，不含玩家与生物的高度差
		var d: float = Vector2(_player.global_position.x - a.global_position.x,
				_player.global_position.z - a.global_position.z).length()
		if d < best:
			best = d
			nearest = a
	var line := "WASD 移动   Shift 疾跑   空格 打   右键拖动 旋转视角   滚轮 远近   O 透视/长焦"
	var mode := "长焦" if bool(_player.get("_tele")) else "透视"
	var d := float(_player.call("_view_dist"))
	if nearest != null:
		var st := int(nearest.get("_state"))
		var spd := Vector2(nearest.velocity.x, nearest.velocity.z).length()
		line += "   [%s %.1fm]" % [mode, d]
		var can_hit: bool = best <= float(_player.call("atk_range"))
		line += "\n最近：%s   %s   %.2f m/s   水平距离 %.2fm   %s" % [
			_label_of(nearest), STATE_NAMES[st], spd, best,
			"在攻击范围内" if can_hit else "超出攻击范围（空格打不到）"]
	else:
		line += "   [%s %.1fm]" % [mode, d]
	_hud.text = line

func _label_of(a: Node) -> String:
	match String(a.get("_kind")):
		"deer": return "鹿"
		"boar": return "野猪"
		"wolf": return "狼"
	return "?"

# ---------------------------------------------------------------- 场景搭建
func _build_environment() -> void:
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation = Vector3(deg_to_rad(-52), deg_to_rad(-38), 0)
	sun.light_energy = 1.15
	sun.shadow_enabled = true
	add_child(sun)
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.55, 0.66, 0.78)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.60, 0.64, 0.68)
	env.ambient_light_energy = 0.9
	# 远处加一层薄雾：地面平面再大也有边，雾把「天际线处的直角边缘」吃掉，
	# 否则从高处俯视时地面像一块悬浮的绿板。
	env.fog_enabled = true
	env.fog_light_color = Color(0.58, 0.68, 0.80)
	env.fog_density = 0.0035
	env.fog_sky_affect = 0.0
	we.environment = env
	add_child(we)
	_cam = Camera3D.new()
	_cam.name = "Cam"
	_cam.fov = 50.0
	_cam.near = 0.05
	_cam.far = 400.0
	add_child(_cam)

func _build_ground() -> void:
	var body := StaticBody3D.new()
	body.name = "Ground"
	body.collision_layer = 1
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(240, 1, 240)
	cs.shape = bs
	cs.position = Vector3(0, -0.5, 0)
	body.add_child(cs)
	add_child(body)
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(240, 240)
	mi.mesh = pm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.34, 0.45, 0.27)
	mat.roughness = 0.95
	mi.material_override = mat
	add_child(mi)

## 几根柱子 + 几块石头：用来验证「逃跑绕障」和「生物不会钻进障碍」
func _build_obstacles() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 777
	var col := Color(0.42, 0.33, 0.25)
	for i in 8:
		var a := TAU * float(i) / 8.0 + 0.3
		var r := rng.randf_range(9.0, 22.0)
		var pos := Vector3(cos(a) * r, 1.4, sin(a) * r)
		var b := StaticBody3D.new()
		b.collision_layer = 1
		b.position = pos
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = Vector3(1.2, 2.8, 1.2)
		cs.shape = bs
		b.add_child(cs)
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(1.2, 2.8, 1.2)
		mi.mesh = bm
		var mat := StandardMaterial3D.new()
		mat.albedo_color = col
		mi.material_override = mat
		b.add_child(mi)
		add_child(b)

func _build_player() -> void:
	_player = CharacterBody3D.new()
	_player.name = "Player"
	_player.position = Vector3(0, 1.0, 0)
	_player.set_script(load(PLAYER_SCRIPT))
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.42
	cap.height = 1.8
	cs.shape = cap
	_player.add_child(cs)
	var mi := MeshInstance3D.new()
	var cm := CapsuleMesh.new()
	cm.radius = 0.42
	cm.height = 1.8
	mi.mesh = cm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.86, 0.72, 0.50)
	mi.material_override = mat
	_player.add_child(mi)
	add_child(_player)
	# 相机挂在玩家脚本里跟随（脚本自己会找这个引用）
	_player.set("cam", _cam)

func _spawn_animals() -> void:
	# 鹿 6 只（两小群）、野猪 3 只、狼 1 只
	_spawn("deer", Vector3(-6, 0, -5))
	_spawn("deer", Vector3(-9, 0, -2))
	_spawn("deer", Vector3(-4, 0, -9))
	_spawn("deer", Vector3(7, 0, -6))
	_spawn("deer", Vector3(10, 0, -3))
	_spawn("deer", Vector3(6, 0, -10))
	# 摄像机会在玩家的 +Z 侧（画面深处是 -Z），所以所有动物都摆在 -Z，
	# 否则开局它们在镜头背后，玩家看不到
	_spawn("boar", Vector3(-2, 0, -7))
	_spawn("boar", Vector3(2, 0, -8))
	_spawn("boar", Vector3(-7, 0, -12))
	_spawn("wolf", Vector3(11, 0, -13))

func _spawn(kind: String, at: Vector3) -> void:
	var c: CharacterBody3D = load(CREATURE_SCRIPT).new()
	c.call("setup", kind)
	c.name = "animal_%d" % _animals.size()
	c.position = at
	add_child(c)
	_animals.append(c)

func _build_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	_hud = Label.new()
	_hud.position = Vector2(16, 12)
	var settings := LabelSettings.new()
	settings.font_size = 18
	settings.outline_size = 4
	settings.outline_color = Color(0, 0, 0, 0.7)
	_hud.label_settings = settings
	layer.add_child(_hud)

func _shot(path: String) -> void:
	var img := get_viewport().get_texture().get_image()
	if img != null:
		img.save_png(path)
		print("SAVED " + path)
