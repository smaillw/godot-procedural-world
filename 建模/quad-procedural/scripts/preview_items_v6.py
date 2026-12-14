"""v6 合图预览：四件 item 归一化后并排一张，浆果两态一张。"""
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


def norm(fn, name, target, x):
    b, nm = B._mk(fn, name)
    ob = Q.build(nm, b, B.MAT)
    d = max(ob.dimensions.x, ob.dimensions.y) or 1.0
    k = target / d
    ob.scale = (k, k, k)
    ob.location = (x, 0.0, -ob.bound_box[0][2] * k)
    print("[pv] %-22s tris=%4d dims=(%.3f,%.3f,%.3f) k=%.2f"
          % (name, len(b.q) * 2, ob.dimensions.x, ob.dimensions.y,
             ob.dimensions.z, k))
    return ob


objs = []
objs.append(norm(B.build_item_log, "qt_item_log", 0.36, -0.72))
objs.append(norm(B.build_item_flint, "qt_item_flint", 0.36, -0.24))
objs.append(norm(B.build_item_berry, "qt_item_berry", 0.36, 0.24))
p = os.path.join(OUT, "pv6_grid.png")
Q.preview(p, objs, res=(1600, 620), yaw=20.0, pitch=26.0, dist=2.30, lens=55.0)
print("[pv] grid -> %s" % os.path.basename(p))
wipe(objs)

b, nm = B._mk(B.build_harvest_berry_full, "qt_harvest_berry_full")
o1 = Q.build(nm, b, B.MAT)
o1.location = (-0.62, 0.0, 0.0)
b2, nm2 = B._mk(B.build_harvest_berry_depleted, "qt_harvest_berry_depleted")
o2 = Q.build(nm2, b2, B.MAT)
o2.location = (0.62, 0.0, 0.0)
p = os.path.join(OUT, "pv6_berry_states.png")
Q.preview(p, [o1, o2], res=(1400, 700), yaw=8.0, pitch=18.0, dist=1.30, lens=52.0)
print("[pv] berry_states -> %s" % os.path.basename(p))
wipe([o1, o2])
print("[pv] done")