"""v14 侧视补充图：专门用来目视确认野猪的背鬃剪影、鹿的颈身比。

pv8_boar_side.png —— 野猪纯侧视（yaw=90 pitch=4），背脊锯齿轮廓必须能从剪影读出来
pv8_deer_side.png —— 鹿纯侧视，确认不再是长颈羊驼

手法与 preview_items_v8.py 相同：伪造 argv 让 build_quad_set 的主循环空转，
然后直接用 B._mk 拿 (b, name)，避免"导入即执行"跑一遍全库导出。
"""
import sys, os, tempfile, bpy

HERE = r"D:\游戏\建模\quad-procedural\scripts"
OUT = r"D:\游戏\建模\docs"
sys.path.insert(0, HERE)
sys.argv = [sys.argv[0], "--", "--only", "__preview_none__",
            "--export", os.path.join(tempfile.gettempdir(), "_pv")]
import build_quad_set as B
import quad_lib as Q

os.makedirs(OUT, exist_ok=True)


def wipe(objs):
    for o in objs:
        me = o.data
        bpy.data.objects.remove(o, do_unlink=True)
        if me.users == 0:
            bpy.data.meshes.remove(me)
    bpy.context.view_layer.update()


def make(fn, name):
    b, nm = B._mk(fn, name)
    ob = Q.build(nm, b, B.MAT)
    print("[pv] %-22s tris=%4d dims=(%.3f,%.3f,%.3f)"
          % (name, len(b.q) * 2, ob.dimensions.x, ob.dimensions.y,
             ob.dimensions.z))
    return ob


def drop(ob):
    bpy.context.view_layer.update()
    zs = [(ob.matrix_world @ v.co).z for v in ob.data.vertices]
    ob.location.z -= min(zs)


for fn, nm, tag in ((B.build_char_boar, "qt_char_boar", "boar"),
                    (B.build_char_deer, "qt_char_deer", "deer")):
    ob = make(fn, nm)
    # 动物朝 +Z 建；不转向，让相机绕 Y 转 90 度得到纯侧脸
    drop(ob)
    p = os.path.join(OUT, "pv8_%s_side.png" % tag)
    # dist 是"包围盒最大边"的倍数：野猪最长边 0.713 m，1.75 倍只有 1.25 m，
    # 相机比模型还近，会裁掉半个身子；2.9 倍才留出完整的侧视剪影。
    Q.preview(p, [ob], res=(1000, 640), yaw=90.0, pitch=6.0,
              dist=2.90, lens=60.0)
    print("[pv] %s_side -> %s" % (tag, p))
    wipe([ob])

print("[pv] done")
