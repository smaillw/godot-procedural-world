import io
p=r"D:\游戏\建模\godot\shaders\outline_edge.gdshader"
s=io.open(p,encoding="utf-8").read()
old="""	if (debug_full > 0.5) {
		ALBEDO = vec3(1.0, 0.0, 1.0);
		ALPHA = 0.5;
	}"""
new="""	if (debug_full > 2.5) {
		float raw = texture(depth_tex, uv).x;
		ALBEDO = vec3(raw);
		ALPHA = 1.0;
	} else if (debug_full > 1.5) {
		float lin = lin_depth(uv);
		ALBEDO = vec3(clamp(lin / 200.0, 0.0, 1.0));
		ALPHA = 1.0;
	} else if (debug_full > 0.5) {
		ALBEDO = vec3(1.0, 0.0, 1.0);
		ALPHA = 0.5;
	}"""
assert s.count(old)==1
s=s.replace(old,new)
io.open(p,"w",encoding="utf-8",newline="").write(s)
p2=r"D:\游戏\建模\godot\scenes\world.tscn"
t=io.open(p2,encoding="utf-8").read()
t=t.replace("debug_full = 1.0","debug_full = 2.0")
io.open(p2,"w",encoding="utf-8",newline="").write(t)
print("OK")
