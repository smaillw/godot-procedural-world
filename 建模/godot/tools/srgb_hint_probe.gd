extends SceneTree
# tools/srgb_hint_probe.gd —— 判定 source_color 提示 / instance uniform 在送 GPU 前是否做 sRGB→线性。
# 做法：unshaded 直出 ALBEDO=tint.rgb，等真实帧渲染后读 SubViewport 像素，
# 与「入参原值 0.5」「入参线性化 0.2140」比对。必须带 GPU 上下文（不能 --headless dummy）。
# 用法： --path ... --rendering-driver vulkan --script res://tools/srgb_hint_probe.gd

const SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled;

uniform vec4 plain_tint : source_color = vec4(1.0);
uniform vec4 plain_bare = vec4(1.0);
instance uniform vec4 inst_tint : source_color = vec4(1.0);
uniform int mode = 0;

void fragment() {
	vec3 c = plain_bare.rgb;
	if (mode == 1) { c = plain_tint.rgb; }
	if (mode == 2) { c = inst_tint.rgb; }
	ALBEDO = c;
}
"""

var _vp: SubViewport
var _mat: ShaderMaterial
var _mi: MeshInstance3D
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

	var sh := Shader.new()
	sh.code = SHADER
	_mat = ShaderMaterial.new()
	_mat.shader = sh

	_mi = MeshInstance3D.new()
	_mi.mesh = QuadMesh.new()
	_mi.material_override = _mat
	_vp.add_child(_mi)

	var src := 0.5
	print("SRGB_HINT in=%.6f linear_if_converted=%.6f" % [src, _pow_s2l(src)])
	_mat.set_shader_parameter("plain_bare", Color(src, src, src, 1.0))
	_mat.set_shader_parameter("plain_tint", Color(src, src, src, 1.0))
	_mi.set_instance_shader_parameter("inst_tint", Color(src, src, src, 1.0))

func _process(_d: float) -> bool:
	_frame += 1
	if _frame < 8:
		return false
	var labels := ["BARE ", "TINT ", "INST "]
	_mat.set_shader_parameter("mode", _stage)
	var v := _sample()
	print("%s read=%.6f  -> %s" % [
		labels[_stage], v,
		"RAW(未转换)" if absf(v - 0.5) < 0.01 else ("LINEAR(已转换)" if absf(v - _pow_s2l(0.5)) < 0.01 else "OTHER")])
	_stage += 1
	if _stage >= 3:
		return true
	_frame = 0
	return false

func _pow_s2l(c: float) -> float:
	return c / 12.92 if c <= 0.04045 else pow((c + 0.055) / 1.055, 2.4)

func _sample() -> float:
	RenderingServer.force_draw()
	var img := _vp.get_texture().get_image()
	if img == null:
		return -1.0
	var col := img.get_pixel(4, 4)
	return col.r
