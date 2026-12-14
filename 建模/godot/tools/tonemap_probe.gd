extends SceneTree
# tools/tonemap_probe.gd —— 实测各 tone mapper 对「0.72 / 1.00 / 1.14 三档明度」的分离度。
# 做法：正交相机 + unshaded 色块（ALBEDO=线性色×档位），SubViewport 读回，
# 反推线性值并算相对亮度 L*，输出三档之间的 ΔL*。
# 用法： --path ... --rendering-driver vulkan --script res://tools/tonemap_probe.gd

const SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;
uniform vec3 c = vec3(0.5);
void fragment() { ALBEDO = c; }
"""

# 规范色板（hex → 线性）
const PAL := {
	"PLASTER": Color("#CFC6B4"),
	"STONE": Color("#6E6A62"),
	"LEAF": Color("#31411F"),
	"BARK_D": Color("#2B2119"),
	"GRASS": Color("#3F5226"),
}
const TIERS := [0.72, 1.00, 1.14]
const MODES := [
	["LINEAR", Environment.TONE_MAPPER_LINEAR],
	["REINHARDT", Environment.TONE_MAPPER_REINHARDT],
	["FILMIC", Environment.TONE_MAPPER_FILMIC],
	["ACES", Environment.TONE_MAPPER_ACES],
	["AGX", Environment.TONE_MAPPER_AGX],
]
const EXPOSURE := 1.0

var _vp: SubViewport
var _mats: Array[ShaderMaterial] = []
var _frame := 0
var _stage := 0
var _env: Environment
var _jobs: Array = []

func _initialize() -> void:
	# 任务表：每个 tone mapper × 每个色板
	for m in MODES:
		for k in PAL.keys():
			_jobs.append([m[0], m[1], k])

	_vp = SubViewport.new()
	_vp.size = Vector2i(200, 40)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_vp.msaa_3d = Viewport.MSAA_DISABLED
	_vp.use_hdr_2d = false
	get_root().add_child(_vp)

	var w := World3D.new()
	_env = Environment.new()
	_env.background_mode = Environment.BG_CANVAS
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	_env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	_env.tonemap_exposure = EXPOSURE
	_env.adjustment_enabled = false
	_env.fog_enabled = false
	w.environment = _env
	_vp.world_3d = w

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.keep_aspect = Camera3D.KEEP_HEIGHT
	cam.size = 1.0
	cam.position = Vector3(0, 0, 2.0)
	cam.current = true
	_vp.add_child(cam)

	var quad := QuadMesh.new()
	quad.size = Vector2(0.36, 0.9)
	for i in 3:
		var mi := MeshInstance3D.new()
		mi.mesh = quad
		mi.position = Vector3(-0.5 + float(i) * 0.5, 0, 0)
		var sm := ShaderMaterial.new()
		var sh := Shader.new()
		sh.code = SHADER
		sm.shader = sh
		mi.material_override = sm
		_mats.append(sm)
		_vp.add_child(mi)

	print("TM_PROBE exposure=%.2f  (px centers 60/100/140, y=20)" % EXPOSURE)
	_apply()

func _apply() -> void:
	var job: Array = _jobs[_stage]
	_env.tonemap_mode = job[1]
	var col: Color = PAL[job[2]]
	var lin := Color(col.srgb_to_linear())
	for i in 3:
		var t: float = TIERS[i]
		_mats[i].set_shader_parameter("c", Vector3(lin.r * t, lin.g * t, lin.b * t))

func _process(_d: float) -> bool:
	_frame += 1
	if _frame < 6:
		return false
	_frame = 0
	RenderingServer.force_draw()
	var img := _vp.get_texture().get_image()
	if img == null:
		print("NO_IMAGE")
		return true
	var ls: Array[float] = []
	for i in 3:
		var px := img.get_pixel(80 + i * 20, 20)
		var lv := _srgb_to_linear(px.r) * 0.2126 + _srgb_to_linear(px.g) * 0.7152 + _srgb_to_linear(px.b) * 0.0722
		ls.append(maxf(lv, 1.0 / 255.0))
	var job: Array = _jobs[_stage]
	var stars: Array[float] = []
	for v in ls:
		stars.append(_lstar(v))
	print("%-9s %-8s  Y=%.4f/%.4f/%.4f  L*=%.1f/%.1f/%.1f  dL*(.72-1)=%.1f dL*(1-1.14)=%.1f" % [
		job[0], job[2], ls[0], ls[1], ls[2],
		stars[0], stars[1], stars[2], stars[1] - stars[0], stars[2] - stars[1]])
	_stage += 1
	if _stage >= _jobs.size():
		return true
	_apply()
	return false

func _srgb_to_linear(c: float) -> float:
	return c / 12.92 if c <= 0.04045 else pow((c + 0.055) / 1.055, 2.4)

func _lstar(y: float) -> float:
	var t := y / 1.0
	if t > 0.008856:
		return 116.0 * pow(t, 1.0 / 3.0) - 16.0
	return 903.3 * t
