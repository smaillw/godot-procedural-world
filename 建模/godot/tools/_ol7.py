import io
p=r"D:\游戏\建模\godot\shaders\outline_edge.gdshader"
s=io.open(p,encoding="utf-8").read()
s=s.replace("render_mode unshaded, cull_disabled, depth_draw_never, depth_test_disabled, fog_disabled;",
            "render_mode unshaded, cull_disabled, depth_draw_never, depth_test_disabled, blend_mix, depth_prepass_alpha, fog_disabled;")
s=s.replace("\tALPHA = clamp(e, 0.0, 1.0);\n\t// 不做混合：a >= 0.5 才落笔，其余丢弃。\n\tALPHA_SCISSOR_THRESHOLD = strength;",
            "\tALPHA = clamp(e * strength, 0.0, 1.0);")
io.open(p,"w",encoding="utf-8",newline="").write(s)
print("mode:", "depth_prepass_alpha" in s, "scissor:", "ALPHA_SCISSOR_THRESHOLD" in s)
