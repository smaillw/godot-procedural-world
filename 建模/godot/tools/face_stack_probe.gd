extends SceneTree
# tools/face_stack_probe.gd —— 量化「光照的面间差异」与「顶点色三档明度」的叠加关系。
# 做法：单个 quad 固定朝向相机（保证正面）、但把顶点法线设成 6 个测试方向之一，
# 配 quad_place.gd 同款太阳/环境光与 FILMIC e=0.86，逐 case 渲一张读取中心像素 → L*。
# 输出：光照单独造成的面间 L* 跨度（1.00 档），以及同朝向下 0.72/1.14 两档相对 1.00 的 ΔL*。
# 用法： --path ... --rendering-driver vulkan --script res://tools/face_stack_probe.gd

const SHADER := """
shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_disabled;
void fragment() { ALBEDO = COLOR.rgb; ROUGHNESS = 0.92; METALLIC = 0.0; }
"""

const BASE := "#6E6A62"   # STONE
const TIERS := [0.72, 1.00, 1.14]
const DIRS := [
	["+X", Vector3(1, 0, 0)], ["-X", Vector3(-1, 0, 0)],
	["+Y", Vector3(0, 1, 0)], ["-Y", Vector3(0, -1, 0)],
	["+Z", Vector3(0, 0, 1)], ["-Z", Vector3(0, 0, -1)],
]
const SUN_ROT := Vector3(-16, 126, 0)

var _vp: SubViewport
var _mi: MeshInstance3D
var _frame := 0
var _di := 0
var _ti := 0
var _rows := {}

func _initialize() -> void:
	_vp = SubViewport.new()
	_vp.size = Vector2i(32, 32)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.msaa_3d = Viewport.MSAA_DISABLED
	_vp.use_hdr_2d = false
	get_root().add_child(_vp)

	var w := World3D.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0, 0, 0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.34, 0.40, 0.52)
	env.ambient_light_energy = 1.55
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 0.86
	env.fog_enabled = false
	env.ssao_enabled = false
	env.glow_enabled = false
	env.adjustment_enabled = false
	w.environment = env
	_vp.world_3d = w

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = SUN_ROT
	sun.light_color = Color(1.0, 0.80, 0.60)
	sun.light_energy = 1.65
	sun.shadow_enabled = false
	_vp.add_child(sun)

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 1.0
	cam.position = Vector3(0, 0, 2)
	cam.current = true
	_vp.add_child(cam)

	var sh := Shader.new()
	sh.code = SHADER
	var mat := ShaderMaterial.new()
	mat.shader = sh

	_mi = MeshInstance3D.new()
	_mi.material_override = mat
	_vp.add_child(_mi)
	print("STACK sun=%s e=1.65 amb=(0.34,0.40,0.52)x1.55 FILMIC e=0.86 base=STONE" % str(SUN_ROT))
	_build()

func _build() -> void:
	var mul: float = float(TIERS[_ti])
	var lin: Color = Color(BASE).srgb_to_linear() * mul
	var n: Vector3 = DIRS[_di][1]
	var verts := PackedVector3Array([
		Vector3(-0.35, -0.35, 0), Vector3(0.35, -0.35, 0), Vector3(-0.35, 0.35, 0),
		Vector3(0.35, -0.35, 0), Vector3(0.35, 0.35, 0), Vector3(-0.35, 0.35, 0)])
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	for i in 6:
		norms.append(n)
		cols.append(lin)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_COLOR] = cols
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	_mi.mesh = am

func _process(_d: float) -> bool:
	_frame += 1
	if _frame < 4:
		return false
	_frame = 0
	RenderingServer.force_draw()
	var img := _vp.get_texture().get_image()
	var c := img.get_pixel(16, 16)
	var y := _s2l(c.r) * 0.2126 + _s2l(c.g) * 0.7152 + _s2l(c.b) * 0.0722
	var l := _lstar(maxf(y, 1.0 / 255.0))
	var key: String = DIRS[_di][0]
	if not _rows.has(key):
		_rows[key] = {}
	_rows[key][_ti] = l

	_ti += 1
	if _ti >= 3:
		_ti = 0
		_di += 1
	if _di >= 6:
		_report()
		return true
	_build()
	return false

func _report() -> void:
	var mids: Array[float] = []
	print("-- 各朝向下三档 L* --")
	for d in DIRS:
		var k: String = d[0]
		var r: Dictionary = _rows[k]
		mids.append(r[1])
		print("%s  0.72=%.1f  1.00=%.1f  1.14=%.1f   d(1.00-0.72)=%.1f d(1.14-1.00)=%.1f" % [
			k, r[0], r[1], r[2], r[1] - r[0], r[2] - r[1]])
	mids.sort()
	print("LIGHTSPAN(1.00档) min=%.1f max=%.1f span=%.1f" % [mids[0], mids[5], mids[5] - mids[0]])

func _s2l(c: float) -> float:
	return c / 12.92 if c <= 0.04045 else pow((c + 0.055) / 1.055, 2.4)

func _lstar(y: float) -> float:
	return 116.0 * pow(y, 1.0 / 3.0) - 16.0 if y > 0.008856 else 903.3 * y
