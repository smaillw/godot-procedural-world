"""Visual check for the v2 items / harvest assets.

Renders three PNGs into D:\\游戏\\建模\\docs:
  preview_harvest_v2.png  berry/shroom full vs depleted, 2x2
  preview_items_v2.png    the six carried items in a row
  preview_berry_pair.png  berry full|depleted, straight-on, same ground

Run:
  blender.exe --background --factory-startup --python preview_items_v2.py
"""
import sys, os, tempfile, bpy

HERE = r"D:\游戏\建模\quad-procedural\scripts"
OUT = r"D:\游戏\建模\docs"
# Import build_quad_set without letting its module-level export loop do anything.
sys.path.insert(0, HERE)
sys.argv = [sys.argv[0], "--", "--only", "__preview_none__",
            "--export", os.path.join(tempfile.gettempdir(), "_pv")]
import build_quad_set as B
import quad_lib as Q

os.makedirs(OUT, exist_ok=True)


def place(items, cols, dx, dy):
    """items: list of (label, builder). Lay them out on a grid, return objs."""
    objs = []
    for i, (label, fn) in enumerate(items):
        b, name = fn()
        ob = Q.build(name, b, B.MAT)
        r, c = divmod(i, cols)
        ob.location = ((c - (cols - 1) * 0.5) * dx, (r - 0.5) * dy, 0.0)
        objs.append(ob)
        print("[pv] %-24s tris=%4d" % (label, len(b.q) * 2))
    return objs


def wipe(objs):
    """Drop this group from the scene. Q.preview() only clears its own
    Cam/Sun/Fill/PrevGround rig, NOT the meshes - leaving them in makes the
    next group's bounding box (and camera) far too wide."""
    for o in objs:
        me = o.data
        bpy.data.objects.remove(o, do_unlink=True)
        if me.users == 0:
            bpy.data.meshes.remove(me)
    bpy.context.view_layer.update()


# 1) harvestables: full on the near row, depleted on the far row
har = place([("berry_full", B.build_harvest_berry_full),
             ("shroom_full", B.build_harvest_shroom_full),
             ("berry_depleted", B.build_harvest_berry_depleted),
             ("shroom_depleted", B.build_harvest_shroom_depleted)],
            cols=2, dx=1.35, dy=1.35)
p1 = os.path.join(OUT, "preview_harvest_v2.png")
Q.preview(p1, har, res=(1000, 820), yaw=30.0, pitch=24.0, dist=1.75, lens=52.0)
print("[pv] wrote", p1)
wipe(har)

# 2) carried items in a row
ham = [("item_log", B.build_item_log),
       ("item_flint", B.build_item_flint),
       ("item_berry", B.build_item_berry),
       ("item_mushroom", B.build_item_mushroom)]
its = place(ham, cols=4, dx=0.34, dy=0.34)
p2 = os.path.join(OUT, "preview_items_v2.png")
Q.preview(p2, its, res=(1200, 520), yaw=30.0, pitch=26.0, dist=1.55, lens=60.0)
print("[pv] wrote", p2)
wipe(its)

# 3) side-by-side state comparison, level camera, same ground plane
pair = place([("berry_full", B.build_harvest_berry_full),
              ("berry_depleted", B.build_harvest_berry_depleted)],
             cols=2, dx=1.30, dy=0.0)
p3 = os.path.join(OUT, "preview_berry_pair.png")
Q.preview(p3, pair, res=(1100, 620), yaw=0.0, pitch=12.0, dist=1.45, lens=58.0)
print("[pv] wrote", p3)
wipe(pair)

print("[pv] done")