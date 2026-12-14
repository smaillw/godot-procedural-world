extends SceneTree
# tools/normal_probe.gd —— 诊断：spatial vertex() 里的 NORMAL 到底是什么量级/空间。
# 输出 ALBEDO = NORMAL 的绝对值（unshaded），读回颜色反推 |N|，并对比 vertex 里写的 VERTEX。
# 用法： --path ... --rendering-driver vulkan --script res://tools/normal_probe.gd

const CASES := {
	"n_raw": """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
void fragment() { ALBEDO = abs(NORMAL); }
""",
	"n_vertex_varying": """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
varying vec3 vn;
void vertex() { vn = NORMAL; }
void fragment() { ALBEDO = abs(vn); }
""",
	"n_len_varying": """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
varying vec3 vn;
void vertex() { vn = vec3(length(NORMAL)); }
void fragment() { ALBEDO = abs(vn); }
""",
	"pos_push_n": """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
varying float pushed;
void vertex() { VERTEX += NORMAL * 0.08; pushed = length(VERTEX); }
void fragment() { ALBEDO = vec3(pushed * 0.25); }
""",
	"pos_push_const": """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
varying float pushed;
void vertex() { VERTEX += vec3(0.0, 0.08, 0.0); pushed = length(VERTEX); }
void fragment() { ALBEDO = vec3(pushed * 0.25); }
""",
}

var _vp: SubViewport
var _mi: MeshInstance3D
var _frame := 0
var _keys := []
var _idx := 0

func _initialize() -> void:
	_keys = CASES.keys()
	_vp = SubViewport.new()
	_vp.size = Vector2i(64, 64)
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
	get_root().add_child(_vp)

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 1.0
	cam.position = Vector3(0, 0, 3)
	cam.current = true
	_vp.add_child(cam)

	_mi = MeshInstance3D.new()
	_mi.mesh = _quad()
	_vp.add_child(_mi)
	_bind()

func _quad() -> ArrayMesh:
	var verts := PackedVector3Array([
		Vector3(-0.4, -0.4, 0), Vector3(0.4, -0.4, 0), Vector3(-0.4, 0.4, 0),
		Vector3(0.4, -0.4, 0), Vector3(0.4, 0.4, 0), Vector3(-0.4, 0.4, 0)])
	var norms := PackedVector3Array()
	for i in 6:
		norms.append(Vector3(0, 0, 1))
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return am

func _bind() -> void:
	var sh := Shader.new()
	sh.code = CASES[_keys[_idx]]
	var m := ShaderMaterial.new()
	m.shader = sh
	_mi.material_override = m

func _process(_d: float) -> bool:
	_frame += 1
	if _frame < 4:
		return false
	_frame = 0
	RenderingServer.force_draw()
	var img := _vp.get_texture().get_image()
	var c := img.get_pixel(32, 32)
	print("CASE %-18s readback=(%.3f, %.3f, %.3f)" % [_keys[_idx], c.r, c.g, c.b])
	_idx += 1
	if _idx >= _keys.size():
		return true
	_bind()
	return false
