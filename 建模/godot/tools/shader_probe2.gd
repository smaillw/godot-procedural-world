extends SceneTree
# tools/shader_probe2.gd —— 第二轮语法/能力验证
# 用法： --display-driver headless --rendering-driver vulkan --path ... --script res://tools/shader_probe2.gd --quit-after 2

const CASES := {
"P1_INSTANCE_CUSTOM_in_vertex": """shader_type spatial;
varying vec4 v_c;
void vertex() { v_c = INSTANCE_CUSTOM; }
void fragment() { ALBEDO = COLOR.rgb * v_c.rgb; }""",

"P2_INSTANCE_CUSTOM_in_fragment_EXPECT_FAIL": """shader_type spatial;
void fragment() { ALBEDO = COLOR.rgb * INSTANCE_CUSTOM.rgb; }""",

"P3_srgb_to_linear_fn": """shader_type spatial;
void fragment() { ALBEDO = srgb_to_linear(COLOR.rgb); }""",

"P4_linear_to_srgb_fn": """shader_type spatial;
void fragment() { ALBEDO = linear_to_srgb(COLOR.rgb); }""",

"P5_pow22_manual": """shader_type spatial;
void fragment() { ALBEDO = pow(COLOR.rgb, vec3(2.2)); }""",

"P6_no_uv_texture_OK": """shader_type spatial;
uniform sampler2D n : hint_normal;
void fragment() { ALBEDO = COLOR.rgb; NORMAL_MAP = texture(n, vec2(0.5)).rgb; }""",

"P7_vertex_color_in_vertex": """shader_type spatial;
varying vec3 v_col;
void vertex() { v_col = COLOR.rgb; }
void fragment() { ALBEDO = v_col; }""",

"P8_instance_uniform_17_should_warn": """shader_type spatial;
instance uniform float a0 = 1.0;
instance uniform float a1 = 1.0;
instance uniform float a2 = 1.0;
instance uniform float a3 = 1.0;
instance uniform vec4 a4 = vec4(1.0);
instance uniform vec4 a5 = vec4(1.0);
instance uniform vec4 a6 = vec4(1.0);
instance uniform vec4 a7 = vec4(1.0);
instance uniform vec4 a8 = vec4(1.0);
instance uniform vec4 a9 = vec4(1.0);
instance uniform vec4 a10 = vec4(1.0);
instance uniform vec4 a11 = vec4(1.0);
instance uniform vec4 a12 = vec4(1.0);
instance uniform vec4 a13 = vec4(1.0);
instance uniform vec4 a14 = vec4(1.0);
instance uniform vec4 a15 = vec4(1.0);
instance uniform vec4 a16 = vec4(1.0);
instance uniform vec4 a17 = vec4(1.0);
void fragment() { ALBEDO = COLOR.rgb * a0 * a4.rgb; }""",

"P9_flat_varying_vec3": """shader_type spatial;
varying flat vec3 v_n;
void vertex() { v_n = NORMAL; }
void fragment() { NORMAL = normalize(v_n); ALBEDO = COLOR.rgb; }""",

"P10_instance_uniform_source_color_hint": """shader_type spatial;
instance uniform vec4 tint : source_color = vec4(1.0, 1.0, 1.0, 1.0);
void fragment() { ALBEDO = COLOR.rgb * tint.rgb; }""",
}

func _init() -> void:
	print("PROBE2_BEGIN")
	for k in CASES:
		var sh := Shader.new()
		sh.code = CASES[k]
		var n := sh.get_shader_uniform_list(true).size()
		var iu: Array = []
		# instance uniform 列表
		if sh.has_method("get_shader_uniform_list"):
			pass
		print("PROBE2 %-46s uniforms=%d" % [k, n])
	print("PROBE2_END")
	quit(0)
