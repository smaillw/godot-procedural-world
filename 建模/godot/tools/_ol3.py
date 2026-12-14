import io
p=r"D:\游戏\建模\godot\shaders\outline_edge.gdshader"
s=io.open(p,encoding="utf-8").read()
s=s.replace("uniform float max_dist = 220.0;","uniform float max_dist = 220.0;\nuniform float debug_full = 0.0;")
s=s.replace("\tALBEDO = edge_color;\n\tALPHA = e * strength;","\tALBEDO = edge_color;\n\tALPHA = e * strength;\n\tif (debug_full > 0.5) {\n\t\tALBEDO = vec3(1.0, 0.0, 1.0);\n\t\tALPHA = 0.5;\n\t}")
io.open(p,"w",encoding="utf-8",newline="").write(s)
p2=r"D:\游戏\建模\godot\scripts\outline_pass.gd"
t=io.open(p2,encoding="utf-8").read()
t=t.replace('@export var max_dist: float = 220.0','@export var max_dist: float = 220.0\n@export var debug_full: float = 0.0')
t=t.replace('\t_mat.set_shader_parameter("max_dist", max_dist)','\t_mat.set_shader_parameter("max_dist", max_dist)\n\t_mat.set_shader_parameter("debug_full", debug_full)')
io.open(p2,"w",encoding="utf-8",newline="").write(t)
print("OK")
