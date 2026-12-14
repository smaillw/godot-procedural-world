extends SceneTree
# tools/matrix_probe2.gd —— 每次只渲一个 case 到整个 SubViewport，采中心像素，避免正交取景算错。
# case:
#  0 shader ALBEDO = vec3(0.5)            期望 0.7354（= sRGB(0.5)），验证回读是 sRGB 编码
#  1 shader ALBEDO = vec3(0.2140412)      期望 0.5
#  2 shader ALBEDO = COLOR.rgb (vcol=0.5) 若 =0.7354 说明 COLOR 未解码；若=0.5 说明解码了
#  3 StdMat vcol=0.5 is_srgb=false
#  4 StdMat vcol=0.5 is_srgb=true
# 用法： --path ... --rendering-driver vulkan --script res://tools/matrix_probe2.gd

const S_PLAIN := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;
uniform vec3 c = vec3(0.5);
void fragment() { ALBEDO = c; }
"""
const S_VCOL := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;
void fragment() { ALBEDO = COLOR.rgb; }
"""

var _vp: SubViewport
var _mi: MeshInstance3D
var _frame := 0
var _stage := 0

func _initialize() -> void:
	_vp = SubViewport.new()
	_vp.size = Vector2i(16, 16)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.msaa_3d = Viewport.MSAA_DISABLED
	_vp.use_hdr_2d = false
	get_root().add_child(_vp)

	var w := World3D.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0, 0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.fog_enabled = false
	env.adjustment_enabled = false
	w.environment = env
	_vp.world_3d = w

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 2.0
	cam.position = Vector3(0, 0, 2)
	cam.current = true
	_vp.add_child(cam)

	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(-1, -1, 0), Vector3(1, -1, 0), Vector3(-1, 1, 0),
		Vector3(1, -1, 0), Vector3(1, 1, 0), Vector3(-1, 1, 0)])
	var cols := PackedColorArray()
	for i in 6:
		cols.append(Color(0.5, 0.5, 0.5, 1.0))
	arr[Mesh.ARRAY_COLOR] = cols
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)

	_mi = MeshInstance3D.new()
	_mi.mesh = am
	_vp.add_child(_mi)
	print("REF: sRGB(0.5)=0.735357  sRGB(0.2140412)=0.500000")
	_apply()

func _apply() -> void:
	match _stage:
		0, 1, 2:
			var sm := ShaderMaterial.new()
			var sh := Shader.new()
			sh.code = S_VCOL if _stage == 2 else S_PLAIN
			sm.shader = sh
			if _stage == 1:
				sm.set_shader_parameter("c", Vector3(0.2140412, 0.2140412, 0.2140412))
			_mi.material_override = sm
		_:
			var bm := StandardMaterial3D.new()
			bm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			bm.cull_mode = BaseMaterial3D.CULL_DISABLED
			bm.vertex_color_use_as_albedo = true
			bm.vertex_color_is_srgb = (_stage == 4)
			_mi.material_override = bm

func _process(_d: float) -> bool:
	_frame += 1
	if _frame < 5:
		return false
	_frame = 0
	RenderingServer.force_draw()
	var img := _vp.get_texture().get_image()
	var names := ["shader c=0.5        ", "shader c=0.2140412  ", "shader COLOR.rgb    ",
		"StdMat is_srgb=false", "StdMat is_srgb=true "]
	var expect := [0.735357, 0.500000, 0.735357, 0.735357, 0.500000]
	var v := img.get_pixel(8, 8).r
	var verdict := "OTHER"
	if absf(v - 0.735357) < 0.02:
		verdict = "ALBEDO_RAW(0.5)-未解码"
	elif absf(v - 0.5) < 0.02:
		verdict = "DECODED->0.214"
	print("%s read=%.6f  expect~%.4f  %s" % [names[_stage], v, expect[_stage], verdict])
	_stage += 1
	if _stage >= 5:
		return true
	_apply()
	return false
