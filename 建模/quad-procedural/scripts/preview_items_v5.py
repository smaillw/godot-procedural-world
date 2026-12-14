"""v5 单件紧构图预览：每件单独一张，近距离看清块面。"""
import sys, os, tempfile, bpy

HERE = r"D:\游戏\建模\quad-procedural\scripts"
OUT = r"D:\游戏\建模\docs"
sys.path.insert(0, HERE)
sys.argv = [sys.argv[0], "--", "--only", "__preview_none__",
            "--export", os.path.join(tempfile.gettempdir(), "_pv")]
import build_quad_set as B
import quad_lib as Q

os.makedirs(OUT, exist_ok=True)


def mk(fn, name):
    return lambda: B._mk(fn, name)


def wipe(objs):
    for o in objs:
        me = o.data
        bpy.data.objects.remove(o, do_unlink=True)
        if me.users == 0:
            bpy.data.meshes.remove(me)
    bpy.context.view_layer.update()


def solo(label, fn, dist, pitch, yaw, lens, res=(900, 900), name=None):
    b, nm = fn()
    ob = Q.build(nm, b, B.MAT)
    ob.location = (0.0, 0.0, 0.0)
    p = os.path.join(OUT, name or ("pv5_%s.png" % label))
    Q.preview(p, [ob], res=res, yaw=yaw, pitch=pitch, dist=dist, lens=lens)
    print("[pv] %-16s tris=%4d -> %s" % (label, len(b.q) * 2, os.path.basename(p)))
    wipe([ob])


solo("log", mk(B.build_item_log, "qt_item_log"), 2.35, 26.0, 36.0, 52.0)
solo("flint", mk(B.build_item_flint, "qt_item_flint"), 2.30, 32.0, 26.0, 52.0)
solo("berry", mk(B.build_item_berry, "qt_item_berry"), 2.45, 22.0, 40.0, 54.0)
solo("mushroom", B.build_item_mushroom, 2.30, 26.0, 34.0, 52.0)

# 浆果两态紧构图
b, nm = mk(B.build_harvest_berry_full, "qt_harvest_berry_full")()
o1 = Q.build(nm, b, B.MAT)
o1.location = (-0.62, 0.0, 0.0)
b2, nm2 = mk(B.build_harvest_berry_depleted, "qt_harvest_berry_depleted")()
o2 = Q.build(nm2, b2, B.MAT)
o2.location = (0.62, 0.0, 0.0)
p = os.path.join(OUT, "pv5_berry_states.png")
Q.preview(p, [o1, o2], res=(1400, 760), yaw=6.0, pitch=16.0, dist=1.30, lens=52.0)
print("[pv] berry_states -> %s" % os.path.basename(p))
wipe([o1, o2])

print("[pv] done")