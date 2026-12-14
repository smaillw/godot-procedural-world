extends SceneTree
# tools/srgb_matrix_probe.gd —— 一次渲染 5 个区域，交叉判定：
#   0: ShaderMaterial ALBEDO = 0.5            (参考：线性缓冲里应读出 0.5)
#   1: ShaderMaterial ALBEDO = 0.214041       (参考：sRGB(0.5) 的线性值)
#   2: ShaderMaterial ALBEDO = COLOR.rgb      (顶点色 0.5 原样直出)
#   3: StandardMaterial3D 顶点色, is_srgb=false
#   4: StandardMaterial3D 顶点色, is_srgb=true
# 用法： --path ... --rendering-driver vulkan --script res://tools/srgb_matrix_probe.gd

const S_PLAIN := """
shader_type spatial;
render_mode unshaded, cull_disabled;
uniform vec3 c = vec3(0.5);
void fragment() { ALBEDO = c; }
"""

const S_VCOL := """
shader_type spatial;
render_mode unshaded, cull_disabled;
void fragment() { ALBEDO = COLOR.rgb; }
"""

var _vp: SubViewport
var _frame := 0

func _initialize() -> void:
	_vp = SubViewport.new()
	_vp.size = Vector2i(50, 10)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.msaa_3d = Viewport.MSAA_DISABLED
	get_root().add_child(_vp)

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 5.0
	cam.position = Vector3(0, 0, 3)
	cam.current = true
	_vp.add_child(cam)

	# 顶点色 0.5 的网格（运行时 ArrayMesh）
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(-0.45, -0.9, 0), Vector3(0.45, -0.9, 0), Vector3(-0.45, 0.9, 0),
		Vector3(0.45, -0.9, 0), Vector3(0.45, 0.9, 0), Vector3(-0.45, 0.9, 0)])
	var cols := PackedColorArray()
	for i in 6:
		cols.append(Color(0.5, 0.5, 0.5, 1.0))
	arr[Mesh.ARRAY_COLOR] = cols
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)

	for i in 5:
		var mi := MeshInstance3D.new()
		mi.mesh = am
		mi.position = Vector3(-2.0 + float(i), 0, 0)
		if i <= 2:
			var sm := ShaderMaterial.new()
			var sh := Shader.new()
			sh.code = S_VCOL if i == 2 else S_PLAIN
			sm.shader = sh
			if i == 1:
				sm.set_shader_parameter("c", Vector3(0.214041, 0.214041, 0.214041))
			mi.material_override = sm
		else:
			var bm := StandardMaterial3D.new()
			bm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			bm.cull_mode = BaseMaterial3D.CULL_DISABLED
			bm.vertex_color_use_as_albedo = true
			bm.vertex_color_is_srgb = (i == 4)
			mi.material_override = bm
		_vp.add_child(mi)

	print("MATRIX ref: linear=0.500000  srgb(0.5)->linear=0.214041")

func _process(_d: float) -> bool:
	_frame += 1
	if _frame < 6:
		return false
	RenderingServer.force_draw()
	var img := _vp.get_texture().get_image()
	var names := ["shader c=0.5    ", "shader c=0.2140 ", "shader COLOR.rgb",
		"StdMat is_srgb=F", "StdMat is_srgb=T"]
	for i in 5:
		var px := 5 + i * 10
		var col := img.get_pixel(px, 5)
		print("%s read=%.6f" % [names[i], col.r])
	return true
