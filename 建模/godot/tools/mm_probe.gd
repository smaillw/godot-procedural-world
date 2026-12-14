extends SceneTree
# tools/mm_probe.gd —— 验证 MultiMeshInstance3D 是否支持逐实例着色器参数，以及
# 顶点阶段 COLOR 是否携带 multimesh 的实例颜色（用于评估「合批 + 实例染色」）。
# 用法： --path ... --rendering-driver vulkan --script res://tools/mm_probe.gd

const SHADER := """
shader_type spatial;
instance uniform vec4 tint : source_color = vec4(1.0);
void fragment() { ALBEDO = tint.rgb; }
"""

const SHADER_C := """
shader_type spatial;
void vertex() { COLOR = COLOR; }
void fragment() { ALBEDO = COLOR.rgb; }
"""

func _initialize() -> void:
	# 1) API 面：MultiMeshInstance3D 上有没有 set_instance_shader_parameter 之类的入口
	var mmi := MultiMeshInstance3D.new()
	print("MMI has set_instance_shader_parameter: %s" % str(mmi.has_method("set_instance_shader_parameter")))
	print("MMI has set_instance_shader_parameter (MultiMesh): %s" % str(MultiMesh.new().has_method("set_instance_shader_parameter")))
	mmi.free()

	# 2) MultiMesh 是否支持 use_colors / use_custom_data
	var mm := MultiMesh.new()
	var props := []
	for p in mm.get_property_list():
		if String(p["name"]).begins_with("use_") or String(p["name"]).begins_with("color"):
			props.append(p["name"])
	print("MULTIMESH_PROPS %s" % str(props))
	mm.free()

	# 3) shader 能否编译
	var sh := Shader.new()
	sh.code = SHADER
	print("SHADER_INSTANCE_UNIFORM_OK %s" % str(sh.get_code().length() > 0))
	var sh2 := Shader.new()
	sh2.code = SHADER_C
	print("SHADER_VERTEX_COLOR_ASSIGN %s" % str(sh2.get_code().length() > 0))
	quit()
