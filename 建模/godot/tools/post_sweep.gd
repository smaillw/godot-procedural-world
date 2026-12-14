extends SceneTree
# tools/post_sweep.gd —— 扫「tonemapper × exposure × adjustment」对三档明度的分离度。
# 对每个组合渲染 4 个色板的 3 档色块，读回像素 → L*，打印各档 ΔL*。
# 用法： --path ... --rendering-driver vulkan --script res://tools/post_sweep.gd

const SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;
uniform vec3 c = vec3(0.5);
void fragment() { ALBEDO = c; }
"""

const PAL := {
	"PLASTER": "#CFC6B4",
	"STONE": "#6E6A62",
	"LEAF": "#31411F",
	"BARK_D": "#2B2119",
}
const TIERS := [0.72, 1.00, 1.14]
const MODES := [
	["FILMIC", Environment.TONE_MAPPER_FILMIC],
	["ACES", Environment.TONE_MAPPER_ACES],
	["AGX", Environment.TONE_MAPPER_AGX],
]
const EXPOS := [0.86, 1.00]
const ADJ := [
	["adj_off", false, 1.0, 1.0],
	["c1.12_s1.32", true, 1.12, 1.32],
	["c1.00_s1.05", true, 1.00, 1.05],
]

var _vp: SubViewport
var _mats: Array[ShaderMaterial] = []
var _env: Environment
var _frame := 0
var _stage := 0
var _jobs: Array = []

func _initialize() -> void:
	for m in MODES:
		for e in EXPOS:
			for a in ADJ:
				for k in PAL.keys():
					_jobs.append([m[0], m[1], e, a[0], a[1], a[2], a[3], k])

	_vp = SubViewport.new()
	_vp.size = Vector2i(200, 40)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.msaa_3d = Viewport.MSAA_DISABLED
	_vp.use_hdr_2d = false
	get_root().add_child(_vp)

	var w := World3D.new()
	_env = Environment.new()
	_env.background_mode = Environment.BG_COLOR
	_env.background_color = Color(0, 0, 0)
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	_env.fog_enabled = false
	_env.glow_enabled = false
	w.environment = _env
	_vp.world_3d = w

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.keep_aspect = Camera3D.KEEP_HEIGHT
	cam.size = 1.0
	cam.position = Vector3(0, 0, 2)
	cam.current = true
	_vp.add_child(cam)

	var q := QuadMesh.new()
	q.size = Vector2(0.3, 0.8)
	for i in 3:
		var mi := MeshInstance3D.new()
		mi.mesh = q
		mi.position = Vector3(-0.4 + float(i) * 0.4, 0, 0)
		var sm := ShaderMaterial.new()
		var sh := Shader.new()
		sh.code = SHADER
		sm.shader = sh
		mi.material_override = sm
		_mats.append(sm)
		_vp.add_child(mi)
	_apply()

func _apply() -> void:
	var j: Array = _jobs[_stage]
	_env.tonemap_mode = j[1]
	_env.tonemap_exposure = j[2]
	_env.adjustment_enabled = j[4]
	if j[4]:
		_env.adjustment_contrast = j[5]
		_env.adjustment_saturation = j[6]
	var lin := Color(PAL[j[7]]).srgb_to_linear()
	for i in 3:
		var t: float = TIERS[i]
		_mats[i].set_shader_parameter("c", Vector3(lin.r * t, lin.g * t, lin.b * t))

func _process(_d: float) -> bool:
	_frame += 1
	if _frame < 5:
		return false
	_frame = 0
	RenderingServer.force_draw()
	var img := _vp.get_texture().get_image()
	var ls: Array[float] = []
	for i in 3:
		var px := img.get_pixel(80 + i * 20, 20)
		var y := _s2l(px.r) * 0.2126 + _s2l(px.g) * 0.7152 + _s2l(px.b) * 0.0722
		ls.append(_lstar(maxf(y, 1.0 / 255.0)))
	var j: Array = _jobs[_stage]
	print("%-7s e=%.2f %-12s %-8s L*=%.1f/%.1f/%.1f  dL1=%.1f dL2=%.1f" % [
		j[0], j[2], j[3], j[7], ls[0], ls[1], ls[2], ls[1] - ls[0], ls[2] - ls[1]])
	_stage += 1
	if _stage >= _jobs.size():
		return true
	_apply()
	return false

func _s2l(c: float) -> float:
	return c / 12.92 if c <= 0.04045 else pow((c + 0.055) / 1.055, 2.4)

func _lstar(y: float) -> float:
	return 116.0 * pow(y, 1.0 / 3.0) - 16.0 if y > 0.008856 else 903.3 * y
