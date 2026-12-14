extends SceneTree
# tools/outline_gap3.gd —— 反壳描边在**透视**相机下的真实表现（上一版是正交，正交下沿法线外推
# 在屏幕上完全不动，属于假阴性，作废）。
# 对每个变体只画壳（cull_front），然后：
#   holes = 被壳像素包围、却仍是背景色的像素数（连通域从边界灌水判定）→ 硬边网格的楔形漏缝
#   rim    = 壳面积 - 体面积，反映描边粗细
#   rim_min/max = 沿 16 个方向射线测壳外缘厚度，反映粗细均匀度（非均匀=有的边没有线）
# 用法： --path ... --rendering-driver vulkan --script res://tools/outline_gap3.gd

const BODY := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
void fragment() { ALBEDO = vec3(0.0, 1.0, 0.0); }
"""

const VARIANTS := [
	["n_mul", """
shader_type spatial;
render_mode unshaded, cull_front, shadows_disabled;
uniform float w = 0.035;
void vertex() { VERTEX += NORMAL * w; }
void fragment() { ALBEDO = vec3(1.0, 0.0, 0.0); }
"""],
	["scale_obj", """
shader_type spatial;
render_mode unshaded, cull_front, shadows_disabled;
uniform float w = 0.035;
uniform float r = 0.7;
void vertex() { VERTEX *= (1.0 + w / r); }
void fragment() { ALBEDO = vec3(1.0, 0.0, 0.0); }
"""],
	["sphere_obj", """
shader_type spatial;
render_mode unshaded, cull_front, shadows_disabled;
uniform float w = 0.035;
void vertex() { VERTEX += normalize(VERTEX) * w; }
void fragment() { ALBEDO = vec3(1.0, 0.0, 0.0); }
"""],
]

const W := 420
var _vp: SubViewport
var _mi: MeshInstance3D
var _frame := 0
var _stage := 0
var _masks := {}

func _initialize() -> void:
	_vp = SubViewport.new()
	_vp.size = Vector2i(W, W)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.msaa_3d = Viewport.MSAA_DISABLED
	_vp.use_hdr_2d = false
	var w3 := World3D.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0, 0, 0)
	e.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	w3.environment = e
	_vp.world_3d = w3
	get_root().add_child(_vp)

	# 透视：模拟实际游戏相机（fov 48），物体放在 6 m 处
	var cam := Camera3D.new()
	cam.fov = 48.0
	cam.position = Vector3(2.4, 1.6, 5.4)
	cam.look_at(Vector3(0, 0.6, 0))
	cam.current = true
	_vp.add_child(cam)

	_mi = MeshInstance3D.new()
	_mi.mesh = _box(0.35, 1.3, 0.9)
	_vp.add_child(_mi)
	print("OUTLINE3 perspective fov48, box 0.35x1.3x0.9 @6m, w=0.035 (≈2.8px @1080p)")
	_bind(-1)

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

func _bind(i: int) -> void:
	# i = -1 → body
	var sh := Shader.new()
	var m := ShaderMaterial.new()
	if i < 0:
		sh.code = BODY
	else:
		sh.code = VARIANTS[i][1]
	m.shader = sh
	if i >= 0:
		m.set_shader_parameter("r", maxf(_mi.mesh.get_aabb().size.length() * 0.5, 0.05))
	_mi.material_override = m

func _process(_d: float) -> bool:
	_frame += 1
	if _frame < 4:
		return false
	_frame = 0
	RenderingServer.force_draw()
	var img := _vp.get_texture().get_image()
	var mask := PackedByteArray()
	mask.resize(W * W)
	for y in W:
		for x in W:
			var c := img.get_pixel(x, y)
			mask[y * W + x] = 1 if (c.r > 0.25 or c.g > 0.25) else 0
	if _stage == 0:
		_masks["BODY"] = mask
	else:
		_masks[VARIANTS[_stage - 1][0]] = mask
	_stage += 1
	if _stage > VARIANTS.size():
		_report()
		return true
	_bind(_stage - 1 if _stage > 0 else -1)
	return false

func _report() -> void:
	var A: PackedByteArray = _masks["BODY"]
	var ac := _count(A)
	print("BODY area=%d px" % ac)
	for v in VARIANTS:
		var k: String = v[0]
		var B: PackedByteArray = _masks[k]
		var bc := _count(B)
		# 只在 B 内部找洞：从边界灌水标记外部背景，剩下的背景像素 = 洞
		var outside := _flood(B)
		var holes := 0
		for i in B.size():
			if B[i] == 0 and outside[i] == 0:
				holes += 1
		# 漏在 A 里但 B 没有的像素（体自身覆盖住的缝，画面上看不出，仅供参考）
		var gap_in_body := 0
		for i in A.size():
			if A[i] == 1 and B[i] == 0:
				gap_in_body += 1
		var thick := _rim_thickness(A, B, ac)
		print("%-11s area=%6d  rim=%5d px (%.1f%% of body)  holes=%4d  gap_in_body=%4d  rim_min=%.1fpx rim_max=%.1fpx" % [
			k, bc, bc - ac, 100.0 * float(bc - ac) / float(ac), holes, gap_in_body, thick[0], thick[1]])

func _rim_thickness(A: PackedByteArray, B: PackedByteArray, _ac: int) -> Array:
	var cx := 0.0
	var cy := 0.0
	var n := 0
	for y in W:
		for x in W:
			if A[y * W + x] == 1:
				cx += x
				cy += y
				n += 1
	cx /= float(maxi(n, 1))
	cy /= float(maxi(n, 1))
	var mn := 999.0
	var mx := 0.0
	for a in 16:
		var ang := TAU * float(a) / 16.0
		var dx := cos(ang)
		var dy := sin(ang)
		var last_b := -1.0
		var last_a := -1.0
		var t := 0.0
		while t < 400.0:
			var x := int(cx + dx * t)
			var y := int(cy + dy * t)
			if x < 0 or y < 0 or x >= W or y >= W:
				break
			if A[y * W + x] == 1:
				last_a = t
			if B[y * W + x] == 1:
				last_b = t
			t += 0.5
		if last_a >= 0.0 and last_b >= 0.0:
			var d := last_b - last_a
			mn = minf(mn, d)
			mx = maxf(mx, d)
	return [mn, mx]

func _flood(m: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(W * W)
	var stack: Array[int] = []
	for x in W:
		for y in [0, W - 1]:
			if m[y * W + x] == 0 and out[y * W + x] == 0:
				out[y * W + x] = 1
				stack.append(y * W + x)
	for y in W:
		for x in [0, W - 1]:
			if m[y * W + x] == 0 and out[y * W + x] == 0:
				out[y * W + x] = 1
				stack.append(y * W + x)
	while stack.size() > 0:
		var i: int = stack.pop_back()
		var x: int = i % W
		var y: int = i / W
		for d in [[1, 0], [-1, 0], [0, 1], [0, -1]]:
			var nx: int = x + d[0]
			var ny: int = y + d[1]
			if nx < 0 or ny < 0 or nx >= W or ny >= W:
				continue
			var j: int = ny * W + nx
			if m[j] == 0 and out[j] == 0:
				out[j] = 1
				stack.append(j)
	return out

func _count(m: PackedByteArray) -> int:
	var s := 0
	for v in m:
		s += v
	return s
