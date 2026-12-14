extends Node
# tools/mm_probe3.gd —— 只测一件事：MultiMesh 实例色 与 网格顶点色 的合成规则。
# 4 组：use_colors × (mesh 有/无 COLOR_0)，shader 输出 COLOR.rgb。
# 用法： --path ... res://tools/mm_probe3.tscn  （需要场景树，用 _process 等帧）

const W := 256
var _vp: SubViewport
var _frame := 0
var _cases := []
var _idx := 0
var _out := {}

func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = Vector2i(W, 128)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.msaa_3d = Viewport.MSAA_DISABLED
	_vp.use_hdr_2d = false
	var w := World3D.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0, 0, 0)
	e.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	e.tonemap_exposure = 1.0
	w.environment = e
	_vp.world_3d = w
	add_child(_vp)

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.keep_aspect = Camera3D.KEEP_WIDTH
	cam.size = 2.0
	cam.position = Vector3(0, 0, 3)
	cam.current = true
	_vp.add_child(cam)

	_cases = [
		["colors_on_vcol05", true, Color(0.5, 0.5, 0.5)],
		["colors_on_vcol_white", true, Color(1, 1, 1)],
		["colors_off_vcol05", false, Color(0.5, 0.5, 0.5)],
	]
	_bind()

func _quad(c: Color) -> ArrayMesh:
	var verts := PackedVector3Array([
		Vector3(-0.5, -0.4, 0), Vector3(0.5, -0.4, 0), Vector3(-0.5, 0.4, 0),
		Vector3(0.5, -0.4, 0), Vector3(0.5, 0.4, 0), Vector3(-0.5, 0.4, 0)])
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

func _bind() -> void:
	for c in _vp.get_children():
		if c is MultiMeshInstance3D:
			c.queue_free()
	var cs = _cases[_idx]
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = cs[1]
	mm.mesh = _quad(cs[2])
	mm.instance_count = 2
	mm.set_instance_transform(0, Transform3D(Basis(), Vector3(-0.5, 0, 0)))
	mm.set_instance_transform(1, Transform3D(Basis(), Vector3(0.5, 0, 0)))
	if cs[1]:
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
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = m
	_vp.add_child(mmi)

func _process(_d: float) -> void:
	_frame += 1
	if _frame < 5:
		return
	_frame = 0
	RenderingServer.force_draw()
	var img := _vp.get_texture().get_image()
	var l := img.get_pixel(64, 64)
	var r := img.get_pixel(192, 64)
	print("MMC %-22s LEFT=(%.3f,%.3f,%.3f) RIGHT=(%.3f,%.3f,%.3f)" % [
		_cases[_idx][0], l.r, l.g, l.b, r.r, r.g, r.b])
	_idx += 1
	if _idx >= _cases.size():
		get_tree().quit(0)
		return
	_bind()
