extends SceneTree
# tools/bm3d_srgb_probe.gd —— BaseMaterial3D 的 vertex_color_use_as_albedo / vertex_color_is_srgb
# 实测：顶点色 0.5 灰，unshaded 直出，读像素判断是否解码为线性。
# 用法： --path ... --rendering-driver vulkan --script res://tools/bm3d_srgb_probe.gd

var _vp: SubViewport
var _mi: MeshInstance3D
var _mat: BaseMaterial3D
var _frame := 0
var _stage := 0

func _initialize() -> void:
	_vp = SubViewport.new()
	_vp.size = Vector2i(8, 8)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.msaa_3d = Viewport.MSAA_DISABLED
	get_root().add_child(_vp)

	var cam := Camera3D.new()
	cam.position = Vector3(0, 0, 1.5)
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

	_mat = StandardMaterial3D.new()
	_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat.vertex_color_use_as_albedo = true
	_mat.vertex_color_is_srgb = false
	_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	_mi = MeshInstance3D.new()
	_mi.mesh = am
	_mi.material_override = _mat
	_vp.add_child(_mi)
	print("BM3D in=0.500000 linear_if_converted=0.214041")

func _process(_d: float) -> bool:
	_frame += 1
	if _frame < 6:
		return false
	var labels := ["is_srgb=false", "is_srgb=true "]
	var v := _sample()
	print("%s  read=%.6f -> %s" % [
		labels[_stage], v,
		"RAW" if absf(v - 0.5) < 0.02 else ("LINEAR" if absf(v - 0.214) < 0.02 else "OTHER")])
	_stage += 1
	if _stage >= 2:
		return true
	_mat.vertex_color_is_srgb = true
	_frame = 0
	return false

func _sample() -> float:
	RenderingServer.force_draw()
	var img := _vp.get_texture().get_image()
	if img == null:
		return -1.0
	return img.get_pixel(4, 4).r
