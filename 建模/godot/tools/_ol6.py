import io
p=r"D:\游戏\建模\godot\shaders\outline_edge.gdshader"
s=io.open(p,encoding="utf-8").read()
s=s.replace("render_mode unshaded, cull_disabled, depth_draw_never, depth_test_disabled, blend_mix, fog_disabled;",
            "render_mode unshaded, cull_disabled, depth_draw_never, depth_test_disabled, fog_disabled;")
# 关键: 一旦输出 ALPHA 就会进透明队列，而透明队列读不到深度纹理（实测全 0）。
# 改用 ALPHA_SCISSOR_THRESHOLD 做逐像素裁切，材质保持 opaque，深度纹理才可用。
s=s.replace("\t}\n\tALBEDO = edge_color;\n\tALPHA = e * strength;","\t}\n\tALBEDO = edge_color;\n\tALPHA = clamp(e * strength, 0.0, 1.0);\n\tALPHA_SCISSOR_THRESHOLD = 0.5;")
io.open(p,"w",encoding="utf-8",newline="").write(s)
print("shader ok", s.count("ALPHA_SCISSOR_THRESHOLD"))
