extends MeshInstance3D
## 全屏深度描边（depth-edge outline）—— 管线的正式位置。
##
## 2026-11-08 起默认挂 A 档「柔和描边」：
##   * 参数不写在本文件，统一在 scripts/outline_preset.gd（唯一真相源）；
##   * style = legacy 一键回退到改前硬档（1.35 px / 阈值 0.055 / 常量墨色）；
##   * enabled = false 完全关掉，等于改前「场景里没有描边节点」。
##
## 为什么用脚本建 mesh/material 而不是在 .tscn 里写资源：
##   少动 .tscn（手改容易把 load_steps 写错），参数也集中在一处。
## 为什么节点要跟着相机摆：见 shaders/outline_soft.gdshader 顶部注释。

@export var enabled: bool = true
@export_enum("soft", "legacy") var style: int = 0
@export var max_dist_override: float = 0.0   # >0 时覆盖预设的 max_dist

var _mat: ShaderMaterial
var _shader := preload("res://shaders/outline_soft.gdshader")
# 叶片掩膜（2026-12-09）：把「叶/皮」二值图喂给描边 shader，叶片上不画线
var _veg
const VegMask := preload("res://scripts/veg_mask.gd")
# 用 preload 而不是全局类名：--script 直跑（没有编辑器扫描全局类缓存）时也能解析
const Preset := preload("res://scripts/outline_preset.gd")

## 植被掩膜（2026-12-07）：试过「1/8 分辨率植被 alpha 掩膜 + shader 抑制」，
## 但 SubViewport 的透明底在这套世界（WorldEnvironment 带天空）里拿不到干净 alpha，
## 掩膜恒为 1 → 全场景墨线消失。已回退，等有独立 World3D 的掩膜方案再做。
const VEG_LAYER := 20


func _ready() -> void:
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	mesh = quad

	_mat = ShaderMaterial.new()
	_mat.shader = _shader
	_mat.render_priority = 127
	material_override = _mat

	# POSITION 在 vertex() 里被完全覆盖，包围盒没有意义；给足余量避免被视锥剔除。
	extra_cull_margin = 100000.0
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_veg = get_tree().get_first_node_in_group(&"veg_mask")
	if _veg == null:
		_veg = VegMask.new()
		_veg.name = "VegMask"
		_veg.add_to_group(&"veg_mask")
		# 挂在 /root 而不是世界节点下：掩膜替身是几百个 MeshInstance3D，
		# 留在世界树里会被 world_gen 的整树扫描（品控/诊断）算进去。
		get_tree().root.add_child(_veg)
	apply_preset()


func _process(_dt: float) -> void:
	if not enabled or _mat == null:
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	# 摆在相机正后方 800 m：opaque 队列按「近→远」画，场景里没有比它更远的
	# 不透明件，于是它最后画，配合 depth_test_disabled 就是一整层墨线。
	global_position = cam.global_position + cam.global_basis.z * 800.0
	_mat.set_shader_parameter("cam_near", cam.near)
	# 叶片掩膜：纹理对象每帧取一次（SubViewport 重建时才换），gate 只在有掩膜时开
	if _veg != null:
		_veg.set_active(true)
		var tex: Texture2D = _veg.texture()
		if tex != null:
			_mat.set_shader_parameter("veg_tex", tex)
			_mat.set_shader_parameter("veg_gate", 1.0)


func apply_preset() -> void:
	## 按当前 style 取预设写给材质。运行中改 style 后调一次即可。
	if _mat == null:
		return
	visible = enabled
	var legacy := style == Preset.Style.LEGACY
	var p := Preset.legacy() if legacy else Preset.world_preset()
	if max_dist_override > 0.0:
		p["max_dist"] = max_dist_override
	var c: Color = p["edge_color"]
	_mat.set_shader_parameter("edge_px", float(p["px"]))
	_mat.set_shader_parameter("threshold", float(p["threshold"]))
	_mat.set_shader_parameter("strength", float(p["strength"]))
	_mat.set_shader_parameter("edge_color", Vector3(c.r, c.g, c.b))
	_mat.set_shader_parameter("max_dist", float(p["max_dist"]))
	_mat.set_shader_parameter("ink_floor", float(p["ink_floor"]))
	_mat.set_shader_parameter("ink_hi", float(p["ink_hi"]))
	# 旧档：按 strength 与画面混合（等价旧 shader 的 ALPHA）；软档：不透明墨线 + 丢弃
	_mat.set_shader_parameter("ink_blend", 1.0 if legacy else 0.0)


func set_enabled(on: bool) -> void:
	enabled = on
	visible = on
	if _veg != null:
		_veg.set_active(on)
	if not on and _mat != null:
		_mat.set_shader_parameter("veg_gate", 0.0)


func set_style(s: int) -> void:
	style = s
	apply_preset()


func _exit_tree() -> void:
	# 掩膜挂在 /root 上，世界场景卸载时要跟着走，否则会在下一张地图里
	# 继续渲染上一张图的树替身。
	if _veg != null and is_instance_valid(_veg):
		_veg.queue_free()
		_veg = null
