import io
p=r"D:\游戏\建模\godot\shaders\outline_edge.gdshader"
s=io.open(p,encoding="utf-8").read()
s=s.replace("uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;",
            "uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;\nuniform sampler2D screen_tex : hint_screen_texture, filter_nearest;")
s=s.replace("""	if (debug_full > 2.5) {
		ALBEDO = vec3(clamp(texture(depth_tex, uv).x, 0.0, 1.0));
		ALPHA = 1.0;""","""	if (debug_full > 3.5) {
		ALBEDO = texture(screen_tex, uv).rgb;
		ALPHA = 1.0;
	} else if (debug_full > 2.5) {
		ALBEDO = vec3(clamp(texture(depth_tex, uv).x, 0.0, 1.0));
		ALPHA = 1.0;""")
io.open(p,"w",encoding="utf-8",newline="").write(s)
print("has screen:", "hint_screen_texture" in s, "has d4:", "debug_full > 3.5" in s)
