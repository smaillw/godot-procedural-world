"""v8 合图预览。

pv8_items.png   —— 4 件 v8 新件各归一到同一尺寸后并排（比剪影与配色）
pv8_animals.png —— 三只动物按真实相对身高同框（鹿 1.05 / 狼 0.71 / 野猪 0.62）
pv8_deer.png / pv8_boar.png / pv8_wolf.png —— 三只动物各自近景

手法沿用 v6：伪造 argv 把 --only 指到一个不存在的键，让 build_quad_set
的主循环空转（它是"导入即执行"结构），然后直接用 B._mk 拿 (b, name)。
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
    return ob, len(b.q) * 2


def drop(ob):
    """把物体最低点落到 z=0，避免浮空或陷进地面。"""
    bpy.context.view_layer.update()
    zs = [(ob.matrix_world @ v.co).z for v in ob.data.vertices]
    ob.location.z -= min(zs)


# ---------------- 1) 四件并排：各自归一到 0.9 ----------------
SPEC = [(B.build_item_log, "qt_item_log"),
        (B.build_char_deer, "qt_char_deer"),
        (B.build_char_boar, "qt_char_boar"),
        (B.build_char_wolf, "qt_char_wolf")]

row = []
for i, (fn, nm) in enumerate(SPEC):
    ob, _ = make(fn, nm)
    d = max(ob.dimensions) or 1.0
    k = 0.9 / d
    ob.scale = (k, k, k)
    ob.location = (-1.05 + i * 0.70, 0.0, 0.0)
    drop(ob)
    row.append(ob)
p = os.path.join(OUT, "pv8_items.png")
Q.preview(p, row, res=(1600, 760), yaw=26.0, pitch=20.0, dist=1.95, lens=52.0)
print("[pv] items -> %s" % p)
wipe(row)

# ---------------- 2) 三只动物按真实相对身高同框 ----------------
ANIMALS = [(B.build_char_deer, "qt_char_deer", -0.80),
           (B.build_char_wolf, "qt_char_wolf", 0.00),
           (B.build_char_boar, "qt_char_boar", 0.78)]

herd = []
for fn, nm, x in ANIMALS:
    ob, _ = make(fn, nm)
    ob.location = (x, 0.0, 0.0)
    # 全部朝 +Z（工程约定），让相机从 +X 侧看过去时是"侧脸 + 前腿在前"
    ob.rotation_euler = (0.0, 0.0, -0.30)
    drop(ob)
    herd.append(ob)
p = os.path.join(OUT, "pv8_animals.png")
Q.preview(p, herd, res=(1600, 860), yaw=15.0, pitch=11.0, dist=2.65, lens=55.0)
print("[pv] animals -> %s" % p)
wipe(herd)

# ---------------- 3) 三只动物各自近景 ----------------
for fn, nm, tag in ((B.build_char_deer, "qt_char_deer", "deer"),
                    (B.build_char_boar, "qt_char_boar", "boar"),
                    (B.build_char_wolf, "qt_char_wolf", "wolf")):
    ob, _ = make(fn, nm)
    ob.rotation_euler = (0.0, 0.0, -0.42)
    drop(ob)
    p = os.path.join(OUT, "pv8_%s.png" % tag)
    Q.preview(p, [ob], res=(900, 900), yaw=32.0, pitch=17.0, dist=2.25, lens=58.0)
    print("[pv] %s -> %s" % (tag, p))
    wipe([ob])

print("[pv] done")