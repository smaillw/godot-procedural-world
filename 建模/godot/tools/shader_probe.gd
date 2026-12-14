extends SceneTree
# tools/shader_probe.gd —— 用真实 Vulkan 后端验证 blocky 管线需要的 shader 语言能力。
# 用法： Godot_v4.7.2-stable_win64_console.exe --display-driver headless --rendering-driver vulkan \
#          --path "D:\游戏\建模\godot" --script res://tools/shader_probe.gd --quit-after 2
# 判定方式：Shader 解析/编译失败会向 stderr 打印 "SHADER ERROR"；本脚本同时打印
# get_shader_uniform_list() 的结果（instance uniform 也出现在列表里，带 type 枚举）。

const CASES := {
"A_instance_uniform_vec4": """shader_type spatial;
instance uniform vec4 tint : source_color = vec4(1.0);
void fragment() { ALBEDO = COLOR.rgb * tint.rgb; }""",

"B_render_mode_vc_srgb": """shader_type spatial;
render_mode vertex_color_is_srgb;
void fragment() { ALBEDO = COLOR.rgb; }""",

"C_spatial_builtins": """shader_type spatial;
varying vec3 v_wpos;
void vertex() { v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() { ALBEDO = mix(COLOR.rgb, COLOR.rgb * 1.2, clamp(v_wpos.y * 0.1, 0.0, 1.0)); ROUGHNESS = 0.92; }""",

"D_instance_uniform_types": """shader_type spatial;
instance uniform float f = 1.0;
instance uniform vec3 v3 = vec3(1.0);
instance uniform vec4 v4 = vec4(1.0);
void fragment() { ALBEDO = COLOR.rgb * f * v3 * v4.rgb; }""",

"E_inst_custom": """shader_type spatial;
void fragment() { ALBEDO = COLOR.rgb * INSTANCE_CUSTOM.rgb; }""",

"F_outline_hull": """shader_type spatial;
render_mode cull_front, unshaded, shadows_disabled;
uniform float outline_width = 0.012;
void vertex() { VERTEX += NORMAL * outline_width; }
void fragment() { ALBEDO = vec3(0.12); }""",

"G_flat_normal_manual": """shader_type spatial;
varying flat vec3 v_face_n;
void vertex() { v_face_n = normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz); }
void fragment() { NORMAL = normalize(v_face_n); ALBEDO = COLOR.rgb; }""",

"H_vertex_color_is_srgb_missing_EXPECT_FAIL": """shader_type spatial;
void fragment() { ALBEDO = COLOR_VIS.rgb; }""",
}

func _init() -> void:
	print("PROBE_BEGIN")
	for k in CASES:
		var sh := Shader.new()
		sh.code = CASES[k]
		var lst: Array = sh.get_shader_uniform_list(true)
		var names: Array[String] = []
		for u in lst:
			names.append("%s:%d" % [String(u.get("name", "?")), int(u.get("type", -1))])
		print("PROBE %-38s uniforms=%s" % [k, str(names)])
	print("PROBE_END")
	quit(0)
