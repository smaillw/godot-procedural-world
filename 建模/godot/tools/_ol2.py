import io
p=r"D:\游戏\建模\godot\shaders\outline_edge.gdshader"
s=io.open(p,encoding="utf-8").read()
s=s.replace("uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;",
 "uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;\n// 本引擎的 spatial shader 里没有 INV_PROJECTION_MATRIX 这个内建，\n// 由 GDScript 每帧从当前相机喂进来。\nuniform mat4 inv_proj;")
s=s.replace("\tvec4 view = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);","\tvec4 view = inv_proj * vec4(ndc, 1.0);")
io.open(p,"w",encoding="utf-8",newline="").write(s)

p2=r"D:\游戏\建模\godot\scripts\outline_pass.gd"
t=io.open(p2,encoding="utf-8").read()
t=t.replace("""func _apply_params() -> void:""","""func _process(_dt: float) -> void:
	# 相机的投影矩阵逐帧喂给 shader（spatial shader 里没有 INV_PROJECTION_MATRIX 内建）
	if _mat == null:
		return
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		_mat.set_shader_parameter("inv_proj", cam.get_camera_projection().inverse())


func _apply_params() -> void:""")
io.open(p2,"w",encoding="utf-8",newline="").write(t)
print("OK")
