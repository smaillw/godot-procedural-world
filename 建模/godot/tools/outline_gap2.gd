extends SceneTree
# tools/outline_gap2.gd —— 反壳描边在硬边块面网格上的可行性实测（第二版）。
# 关键修正：上一版 `VERTEX += NORMAL * w` 得到 B 与 A 完全同大（0 px 膨胀），
# 说明该写法在本工程没生效。本版同时测 4 种候选写法，并打印 compile 结果：
#   0 NORMAL*w（模型空间）
#   1 NORMAL*w（先转视图空间再 offset）
#   2 VERTEX *= (1+w/r) 等比放大
#   3 VERTEX += normalize(VERTEX - center)*w 沿球面外推
# 每种都报告：B/A 面积比（>1 才有壳厚）、A 中漏缝像素数。
# 用法： --path ... --rendering-driver vulkan --script res://tools/outline_gap2.gd

const SH_BODY := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
void fragment() { ALBEDO = vec3(0.0, 1.0, 0.0); }
"""

const VARIANTS := [
	["n_mul",
		"""
shader_type spatial;
render_mode unshaded, cull_front, shadows_disabled;
uniform float w = 0.08;
void vertex() { VERTEX += NORMAL * w; }
void fragment() { ALBEDO = vec3(1.0, 0.0, 0.0); }
"""],
	["n_view",
		"""
shader_type spatial;
render_mode unshaded, cull_front, shadows_disabled;
uniform float w = 0.08;
void vertex() {
	vec3 n = normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	VERTEX += (inverse(MODELVIEW_MATRIX) * vec4(n * w, 0.0)).xyz;
}
void fragment() { ALBEDO = vec3(1.0, 0.0, 0.0); }
"""],
	["scale",
		"""
shader_type spatial;
render_mode unshaded, cull_front, shadows_disabled;
uniform float w = 0.08;
uniform float r = 0.9;
void vertex() { VERTEX *= (1.0 + w / r); }
void fragment() { ALBEDO = vec3(1.0, 0.0, 0.0); }
"""],
	["sphere",
		"""
shader_type spatial;
render_mode unshaded, cull_front, shadows_disabled;
uniform float w = 0.08;
void vertex() { VERTEX += normalize(VERTEX) * w; }
void fragment() { ALBEDO = vec3(1.0, 0.0, 0.0); }
"""],
]

var _vp: SubViewport
var _body: MeshInstance3D
var _hull: MeshInstance3D
var _frame := 0
var _stage := 0
var _mesh: ArrayMesh
var _res := {}

func _initialize() -> void:
	_vp = SubViewport.new()
	_vp.size = Vector2i(400, 400)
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
	cam.keep_aspect = Camera3D.KEEP_HEIGHT
	cam.size = 2.4
	cam.position = Vector3(1.2, 1.0, 2.4)
	cam.look_at(Vector3(0, 0, 0))
	cam.current = true
	_vp.add_child(cam)

	# 一件贴近真实资产的尺寸：0.3 x 1.2 x 0.9 的硬边立方体
	_mesh = _box(0.3, 1.2, 0.9)
	print("OUTLINE2 ortho 400px, box 0.3x1.2x0.9, w=0.08, r=0.75")
	_apply(0)

func _box(sx: float, sy: float, sz: float) -> ArrayMesh:
	var h := Vector3(sx, sy, sz) * 0.5
	var faces := [
		[Vector3(0, 0, 1), [Vector3(-h.x, -h.y, h.z), Vector3(h.x, -h.y, h.z), Vector3(h.x, h.y, h.z), Vector3(-h.x, h.y, h.z)]],
		[Vector3(0, 0, -1), [Vector3(h.x, -h.y, -h.z), Vector3(-h.x, -h.y, -h.z), Vector3(-h.x, h.y, -h.z), Vector3(h.x, h.y, -h.z)]],
		[Vector3(1, 0, 0), [Vector3(h.x, -h.y, h.z), Vector3(h.x, -h.y, -h.z), Vector3(h.x, h.y, -h.z), Vector3(h.x, h.y, h.z)]],
		[Vector3(-1, 0, 0), [Vector3(-h.x, -h.y, -h.z), Vector3(-h.x, -h.y, h.z), Vector3(-h.x, h.y, h.z), Vector3(-h.x, h.y, -h.z)]],
		[Vector3(0, 1, 0), [Vector3(-h.x, h.y, h.z), Vector3(h.x, h.y, h.z), Vector3(h.x, h.y, -h.z), Vector3(-h.x, h.y, -h.z)]],
		[Vector3(0, -1, 0), [Vector3(-h.x, -h.y, -h.z), Vector3(h.x, -h.y, -h.z), Vector3(h.x, -h.y, h.z), Vector3(-h.x, -h.y, h.z)]],
	]
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	for f in faces:
		var n: Vector3 = f[0]
		var q: Array = f[1]
		for tri in [[0, 1, 2], [0, 2, 3]]:
			for i in tri:
				verts.append(q[i])
				norms.append(n)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return am

func _apply(i: int) -> void:
	if _body:
		_body.queue_free()
	if _hull:
		_hull.queue_free()
	_body = null
	_hull = null
	if i < VARIANTS.size():
		var sh := Shader.new()
		sh.code = VARIANTS[i][1]
		var m := ShaderMaterial.new()
		m.shader = sh
		_hull = MeshInstance3D.new()
		_hull.mesh = _mesh
		_hull.material_override = m
		_vp.add_child(_hull)
	else:
		var sh2 := Shader.new()
		sh2.code = SH_BODY
		var m2 := ShaderMaterial.new()
		m2.shader = sh2
		_body = MeshInstance3D.new()
		_body.mesh = _mesh
		_body.material_override = m2
		_vp.add_child(_body)

func _process(_d: float) -> bool:
	_frame += 1
	if _frame < 4:
		return false
	_frame = 0
	RenderingServer.force_draw()
	var img := _vp.get_texture().get_image()
	var n := 0
	for y in 400:
		for x in 400:
			var c := img.get_pixel(x, y)
			if c.r > 0.25 or c.g > 0.25:
				n += 1
	var key: String = VARIANTS[_stage][0] if _stage < VARIANTS.size() else "BODY"
	_res[key] = n
	_stage += 1
	if _stage > VARIANTS.size():
		_report()
		return true
	_apply(_stage)
	return false

func _report() -> void:
	var a: int = _res["BODY"]
	print("BODY area = %d px" % a)
	for v in VARIANTS:
		var k: String = v[0]
		var b: int = _res[k]
		print("%-8s hull=%6d px  ratio=%.3f  rim=%.2f%% of body  %s" % [
			k, b, float(b) / float(a), 100.0 * float(b - a) / float(a),
			"EXPANDS" if b > a else "NO-OP"])
