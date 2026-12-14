extends SceneTree
# tools/outline_gap_probe.gd —— 量化「反壳描边(inverted hull)」在硬边块面网格上的漏缝程度。
# 硬边网格的顶点是按面拆开的，逐面法线外推会让相邻面各自平移而**不再相接**，
# 于是外壳在每条凸边处漏出楔形缝。本探针直接测：
#   A = 物体自身剪影（绿）
#   B = 反壳剪影（红，cull_front 只画背面）
#   LEAK = A 中未被 B 覆盖的比例（>0 就是缝）
# 同时对比第二种做法：以物体中心等比放大（VERTEX = (VERTEX-c)*k），封闭网格等比放大仍是封闭壳。
# 用法： --path ... --rendering-driver vulkan --script res://tools/outline_gap_probe.gd

const SH_BODY := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
void fragment() { ALBEDO = vec3(0.0, 1.0, 0.0); }
"""

const SH_HULL_N := """
shader_type spatial;
render_mode unshaded, cull_front, shadows_disabled;
uniform float w = 0.06;
void vertex() { VERTEX += NORMAL * w; }
void fragment() { ALBEDO = vec3(1.0, 0.0, 0.0); }
"""

const SH_HULL_S := """
shader_type spatial;
render_mode unshaded, cull_front, shadows_disabled;
uniform float w = 0.06;
uniform float radius = 1.0;
void vertex() { VERTEX *= (1.0 + w / radius); }
void fragment() { ALBEDO = vec3(1.0, 0.0, 0.0); }
"""

var _vp: SubViewport
var _cam: Camera3D
var _body: MeshInstance3D
var _hull: MeshInstance3D
var _frame := 0
var _stage := 0            # 0=body only, 1=hull only, ...
var _mode := 0             # 0=nomal, 1=scale
var _meshes := {}
var _results := {}

func _initialize() -> void:
	_vp = SubViewport.new()
	_vp.size = Vector2i(512, 512)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.msaa_3d = Viewport.MSAA_DISABLED
	_vp.use_hdr_2d = false
	_vp.world_3d = World3D.new()
	_vp.world_3d.environment = Environment.new()
	_vp.world_3d.environment.background_mode = Environment.BG_COLOR
	_vp.world_3d.environment.background_color = Color(0, 0, 0)
	get_root().add_child(_vp)

	_cam = Camera3D.new()
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_cam.keep_aspect = Camera3D.KEEP_HEIGHT
	_cam.size = 3.2
	_cam.position = Vector3(1.6, 1.4, 3.2)
	_cam.look_at(Vector3(0, 0.5, 0))
	_cam.current = true
	_vp.add_child(_cam)

	# 候选网格：一个真正的硬边盒子（顶点按面拆开，法线逐面）
	_meshes = {
		"box_flat": _make_box(1.0, 1.0, 1.0),
		"box_flat_0.2x1x1.6": _make_box(0.2, 1.0, 1.6),
	}
	print("OUTLINE_PROBE flat-normal boxes, ortho, w=0.06")
	_next()

func _make_box(sx: float, sy: float, sz: float) -> ArrayMesh:
	var hx := sx * 0.5
	var hy := sy * 0.5
	var hz := sz * 0.5
	var faces := [
		[Vector3(0, 0, 1), [Vector3(-hx, -hy, hz), Vector3(hx, -hy, hz), Vector3(hx, hy, hz), Vector3(-hx, hy, hz)]],
		[Vector3(0, 0, -1), [Vector3(hx, -hy, -hz), Vector3(-hx, -hy, -hz), Vector3(-hx, hy, -hz), Vector3(hx, hy, -hz)]],
		[Vector3(1, 0, 0), [Vector3(hx, -hy, hz), Vector3(hx, -hy, -hz), Vector3(hx, hy, -hz), Vector3(hx, hy, hz)]],
		[Vector3(-1, 0, 0), [Vector3(-hx, -hy, -hz), Vector3(-hx, -hy, hz), Vector3(-hx, hy, hz), Vector3(-hx, hy, -hz)]],
		[Vector3(0, 1, 0), [Vector3(-hx, hy, hz), Vector3(hx, hy, hz), Vector3(hx, hy, -hz), Vector3(-hx, hy, -hz)]],
		[Vector3(0, -1, 0), [Vector3(-hx, -hy, -hz), Vector3(hx, -hy, -hz), Vector3(hx, -hy, hz), Vector3(-hx, -hy, hz)]],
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

func _next() -> bool:
	# 顺序：每个 mesh × 每个 mode × {body, hull}
	var keys := _meshes.keys()
	var idx: int = _stage
	var n_keys := keys.size()
	var mesh_i: int = idx / 4
	var sub: int = idx % 4
	if mesh_i >= n_keys:
		return true
	var key: String = keys[mesh_i]
	_mode = 0 if sub < 2 else 1
	var show_body: bool = (sub % 2) == 0
	_apply(key, show_body)
	return false

func _apply(key: String, show_body: bool) -> void:
	if _body:
		_body.queue_free()
	if _hull:
		_hull.queue_free()
	_body = null
	_hull = null
	var sh := Shader.new()
	sh.code = SH_BODY
	var mb := ShaderMaterial.new()
	mb.shader = sh
	var shh := Shader.new()
	shh.code = SH_HULL_N if _mode == 0 else SH_HULL_S
	var mh := ShaderMaterial.new()
	mh.shader = shh
	if _mode == 1:
		var size: Vector3 = _meshes[key].get_aabb().size
		mh.set_shader_parameter("radius", maxf(size.length() * 0.5, 0.05))
	if show_body:
		_body = MeshInstance3D.new()
		_body.mesh = _meshes[key]
		_body.material_override = mb
		_vp.add_child(_body)
	else:
		_hull = MeshInstance3D.new()
		_hull.mesh = _meshes[key]
		_hull.material_override = mh
		_vp.add_child(_hull)

func _process(_d: float) -> bool:
	_frame += 1
	if _frame < 4:
		return false
	_frame = 0
	RenderingServer.force_draw()
	var img := _vp.get_texture().get_image()
	var mask := PackedByteArray()
	mask.resize(512 * 512)
	for y in 512:
		for x in 512:
			var c := img.get_pixel(x, y)
			mask[y * 512 + x] = 1 if (c.r > 0.25 or c.g > 0.25) else 0
	var keys := _meshes.keys()
	var mesh_i: int = _stage / 4
	var sub: int = _stage % 4
	var key: String = keys[mesh_i]
	var mode: int = 0 if sub < 2 else 1
	var rk := "%s|m%d" % [key, mode]
	if not _results.has(rk):
		_results[rk] = {}
	if sub % 2 == 0:
		_results[rk]["A"] = mask
		_results[rk]["Ac"] = _count(mask)
	else:
		_results[rk]["B"] = mask
		_results[rk]["Bc"] = _count(mask)
	_stage += 1
	if _next():
		_report()
		return true
	return false

func _count(m: PackedByteArray) -> int:
	var s := 0
	for v in m:
		s += v
	return s

func _report() -> void:
	print("-- A=body sil, B=hull sil, LEAK=A 中未被 B 覆盖比例 --")
	for k in _results.keys():
		var r: Dictionary = _results[k]
		var A: PackedByteArray = r["A"]
		var B: PackedByteArray = r["B"]
		var ac: int = r["Ac"]
		var bc: int = r["Bc"]
		var leak := 0
		var under := 0
		for i in A.size():
			if A[i] == 1:
				if B[i] == 0:
					leak += 1
			elif B[i] == 1:
				under += 1
		print("%-24s A=%6d B=%6d  B覆盖A=%.3f%%  LEAK=%d (%.2f%% of A)  B超出A=%d px(壳厚)" % [
			k, ac, bc, 100.0 * float(ac - leak) / float(maxi(ac, 1)), leak,
			100.0 * float(leak) / float(maxi(ac, 1)), under])
