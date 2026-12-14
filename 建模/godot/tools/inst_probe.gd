extends SceneTree
# tools/inst_probe.gd —— 验证 instance uniform 是否真能逐实例区分（同一 ShaderMaterial 共享）。
# 两块 quad 用同一 ShaderMaterial，靠 set_instance_shader_parameter 分别染红/绿，读像素判定。
# 同时验证 material_override 路径。可分别用 vulkan / opengl3 跑，看 Compatibility 是否支持。
# 用法： --path ... --rendering-driver vulkan|opengl3 --script res://tools/inst_probe.gd

const SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;
instance uniform vec4 tint : source_color = vec4(1.0);
void fragment() { ALBEDO = tint.rgb; }
"""

var _vp: SubViewport
var _frame := 0

func _initialize() -> void:
	_vp = SubViewport.new()
	_vp.size = Vector2i(40, 20)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.msaa_3d = Viewport.MSAA_DISABLED
	get_root().add_child(_vp)

	var w := World3D.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0, 0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.fog_enabled = false
	w.environment = env
	_vp.world_3d = w

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 2.0
	cam.position = Vector3(0, 0, 2)
	cam.current = true
	_vp.add_child(cam)

	var sh := Shader.new()
	sh.code = SHADER
	var mat := ShaderMaterial.new()
	mat.shader = sh

	for i in 2:
		var mi := MeshInstance3D.new()
		var q := QuadMesh.new()
		q.size = Vector2(0.8, 1.6)
		mi.mesh = q
		mi.position = Vector3(-0.5 + float(i), 0, 0)
		mi.material_override = mat
		_vp.add_child(mi)
		mi.set_instance_shader_parameter("tint", Color(1, 0, 0) if i == 0 else Color(0, 1, 0))

	print("INST_PROBE driver=" + str(RenderingServer.get_video_adapter_name()))

func _process(_d: float) -> bool:
	_frame += 1
	if _frame < 6:
		return false
	RenderingServer.force_draw()
	var img := _vp.get_texture().get_image()
	var a := img.get_pixel(15, 10)
	var b := img.get_pixel(25, 10)
	print("LEFT=(%.3f,%.3f,%.3f)  RIGHT=(%.3f,%.3f,%.3f)  -> %s" % [
		a.r, a.g, a.b, b.r, b.g, b.b,
		("PER_INSTANCE_OK" if a.r > 0.5 and a.g < 0.2 and b.g > 0.5 and b.r < 0.2 else "FAILED/IGNORED")])
	return true
