extends SceneTree
# tools/mm_probe2.gd —— 两件事：
#  1) MultiMesh 的「逐实例」数据在 Godot 4.7 的 spatial shader 里到底叫什么
#     （候选：INSTANCE_CUSTOM / INSTANCE_ID / CUSTOM0 / INSTANCE_INDEX）
#  2) MultiMesh.use_colors + 带 COLOR_0 的网格：实例色与顶点色是相乘、覆盖、还是忽略？
# 结果判定：编译期报错文本 + 每格像素读回值。
# 用法： --path ... --rendering-driver vulkan --script res://tools/mm_probe2.gd

const CANDS := {
	"INSTANCE_CUSTOM": "void fragment() { ALBEDO = INSTANCE_CUSTOM.rgb; }",
	"INSTANCE_ID_f": "void fragment() { ALBEDO = vec3(float(INSTANCE_ID) * 0.25); }",
	"CUSTOM0": "void fragment() { ALBEDO = CUSTOM0.rgb; }",
	"INSTANCE_INDEX": "void fragment() { ALBEDO = vec3(float(INSTANCE_INDEX) * 0.25); }",
}

var _vp: SubViewport
var _frame := 0
var _keys := []
var _idx := 0
var _probe_mi: MeshInstance3D
var _mmi: MultiMeshInstance3D

func _initialize() -> void:
	_vp = SubViewport.new()
	_vp.size = Vector2i(256, 128)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.msaa_3d = Viewport.MSAA_DISABLED
	_vp.use_hdr_2d = false
	var w := World3D.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0, 0, 0)
	e.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	w.environment = e
	_vp.world_3d = w
	get_root().add_child(_vp)

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 2.0
	cam.position = Vector3(0.5, 0, 3)
	cam.current = true
	_vp.add_child(cam)

	# 两个并排的 1x1 面片
	_probe_mi = MeshInstance3D.new()
	_probe_mi.mesh = _quad_mesh(Color(1, 1, 1))
	_probe_mi.position = Vector3(0, 0, 0)
	_vp.add_child(_probe_mi)

	_keys = CANDS.keys()
	_bind_candidate()

func _quad_mesh(c: Color) -> ArrayMesh:
	var verts := PackedVector3Array([
		Vector3(-0.45, -0.45, 0), Vector3(0.45, -0.45, 0), Vector3(-0.45, 0.45, 0),
		Vector3(0.45, -0.45, 0), Vector3(0.45, 0.45, 0), Vector3(-0.45, 0.45, 0)])
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	for i in 6:
		norms.append(Vector3(0, 0, 1))
		cols.append(c)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_COLOR] = cols
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return am

func _bind_candidate() -> void:
	var sh := Shader.new()
	sh.code = "shader_type spatial;\nrender_mode unshaded, cull_disabled;\n" + CANDS[_keys[_idx]]
	sh.resource_local_to_scene = false
	var m := ShaderMaterial.new()
	m.shader = sh
	_probe_mi.material_override = m
	# 同时挂 instance 参数，看能否在不支持的候选上也生效
	_probe_mi.set_instance_shader_parameter("x", 0.5)

func _process(_d: float) -> bool:
	_frame += 1
	if _frame < 3:
		return false
	_frame = 0
	RenderingServer.force_draw()
	var img := _vp.get_texture().get_image()
	var c := img.get_pixel(128, 64)
	print("CAND %-16s readback=(%.3f, %.3f, %.3f)" % [_keys[_idx], c.r, c.g, c.b])
	_idx += 1
	if _idx >= _keys.size():
		_mm_test()
		return false
	_bind_candidate()
	return false

func _mm_test() -> void:
	# MultiMesh：2 个实例，use_colors=true，实例色分别红/绿；网格自带 COLOR_0 = 0.5 灰
	_probe_mi.visible = false
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	var mesh := _quad_mesh(Color(0.5, 0.5, 0.5))
	mm.mesh = mesh
	mm.instance_count = 2
	mm.set_instance_transform(0, Transform3D(Basis(), Vector3(-0.5, 0, 0)))
	mm.set_instance_transform(1, Transform3D(Basis(), Vector3(0.5, 0, 0)))
	mm.set_instance_color(0, Color(1, 0, 0))
	mm.set_instance_color(1, Color(0, 1, 0))

	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode unshaded, cull_disabled;
void fragment() { ALBEDO = COLOR.rgb; }
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	_mmi = MultiMeshInstance3D.new()
	_mmi.multimesh = mm
	_mmi.material_override = m
	_vp.add_child(_mmi)
	print("MM_TEST use_colors=true, mesh COLOR_0=0.5, inst0=red inst1=green, shader outputs COLOR")

	await process_frame
	for i in 4:
		await process_frame
	RenderingServer.force_draw()
	var img := _vp.get_texture().get_image()
	var l := img.get_pixel(96, 64)
	var r := img.get_pixel(160, 64)
	print("MM_LEFT=(%.3f,%.3f,%.3f)  MM_RIGHT=(%.3f,%.3f,%.3f)" % [l.r, l.g, l.b, r.r, r.g, r.b])
	quit(0)
