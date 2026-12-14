"""Visual check for the v4 refined items / harvest assets.

Renders into D:\\游戏\\建模\\docs:
  preview_items_v4.png       the four refined items, 2x2 closeup
  preview_berry_v4.png       berry full|depleted straight-on
  preview_harvest_v4.png     berry/shroom full vs depleted, 2x2

v4 的 builder 签名是 build_xxx(b, rng=None) 且不返回 (b, name)，
所以这里统一用 build_quad_set._mk() 适配。

Run:
  blender.exe --background --factory-startup --python preview_items_v4.py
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


def mk(fn, name):
    return lambda: B._mk(fn, name)


def place(items, cols, dx, dy, dy0=-0.5):
    objs = []
    for i, (label, fn) in enumerate(items):
        b, name = fn()
        ob = Q.build(name, b, B.MAT)
        r, c = divmod(i, cols)
        ob.location = ((c - (cols - 1) * 0.5) * dx, (r - 0.5) * dy + dy0, 0.0)
        objs.append(ob)
        print("[pv] %-24s tris=%4d" % (label, len(b.q) * 2))
    return objs


def wipe(objs):
    for o in objs:
        me = o.data
        bpy.data.objects.remove(o, do_unlink=True)
        if me.users == 0:
            bpy.data.meshes.remove(me)
    bpy.context.view_layer.update()


# 1) the refined items, 2x2 closeup (log / flint / berry / mushroom)
its = place([("item_log", mk(B.build_item_log, "qt_item_log")),
             ("item_flint", mk(B.build_item_flint, "qt_item_flint")),
             ("item_berry", mk(B.build_item_berry, "qt_item_berry")),
             ("item_mushroom", B.build_item_mushroom)],
            cols=2, dx=0.46, dy=0.44)
p1 = os.path.join(OUT, "preview_items_v4.png")
Q.preview(p1, its, res=(1100, 1000), yaw=34.0, pitch=26.0, dist=1.15, lens=58.0)
print("[pv] wrote", p1)
wipe(its)

# 2) berry two states, straight-on
pair = place([("berry_full", mk(B.build_harvest_berry_full, "qt_harvest_berry_full")),
              ("berry_depleted", mk(B.build_harvest_berry_depleted, "qt_harvest_berry_depleted"))],
             cols=2, dx=1.30, dy=0.0, dy0=0.0)
p2 = os.path.join(OUT, "preview_berry_v4.png")
Q.preview(p2, pair, res=(1200, 660), yaw=0.0, pitch=11.0, dist=2.00, lens=58.0)
print("[pv] wrote", p2)
wipe(pair)

# 3) full vs depleted overview (all four states, mushroom untouched for reference)
har = place([("berry_full", mk(B.build_harvest_berry_full, "qt_harvest_berry_full")),
             ("shroom_full", B.build_harvest_shroom_full),
             ("berry_depleted", mk(B.build_harvest_berry_depleted, "qt_harvest_berry_depleted")),
             ("shroom_depleted", B.build_harvest_shroom_depleted)],
            cols=2, dx=1.35, dy=1.35, dy0=0.0)
p3 = os.path.join(OUT, "preview_harvest_v4.png")
Q.preview(p3, har, res=(1000, 820), yaw=30.0, pitch=24.0, dist=2.05, lens=52.0)
print("[pv] wrote", p3)
wipe(har)

print("[pv] done")