"""v9 预览：重做后的 qt_item_log（原木 / 木柴）。

pv9_log_iso.png          —— 等角 900x760（判断整体造型）
pv9_log_side.png         —— 纯侧视（判断收分 / 弯曲 / 端面对比）
pv9_log_end.png          —— 斧劈端面正视（判断年轮是不是同心环）
pv9_log_inworld_scale.png —— 三根同框、间隔 0.35 m、旁边配两丛草（模拟出生点摆法）

手法沿用 v6/v8：伪造 argv 把 --only 指到不存在的键让主循环空转
（build_quad_set 是"导入即执行"结构），再用 B._mk 拿 (b, name)。
注意 quad_lib.preview 的 dist 是"包围盒最大边"的倍数，不是米。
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
    print("[pv] %-18s tris=%4d dims=(%.3f,%.3f,%.3f)"
          % (name, len(b.q) * 2, ob.dimensions.x, ob.dimensions.y,
             ob.dimensions.z))
    return ob


def drop(ob):
    """把物体最低点落到 z=0。"""
    bpy.context.view_layer.update()
    zs = [(ob.matrix_world @ v.co).z for v in ob.data.vertices]
    ob.location.z -= min(zs)


# ---------------- 1) 等角 ----------------
ob = make(B.build_item_log, "qt_item_log")
drop(ob)
p = os.path.join(OUT, "pv9_log_iso.png")
Q.preview(p, [ob], res=(900, 760), yaw=38.0, pitch=22.0, dist=2.40, lens=55.0)
print("[pv] iso -> %s" % p)
wipe([ob])

# ---------------- 2) 纯侧视（yaw=0 -> 相机在 -Y，看 X-Z 平面）----------------
ob = make(B.build_item_log, "qt_item_log")
drop(ob)
p = os.path.join(OUT, "pv9_log_side.png")
Q.preview(p, [ob], res=(1000, 460), yaw=0.0, pitch=4.0, dist=2.40, lens=60.0)
print("[pv] side -> %s" % p)
wipe([ob])

# ---------------- 3) 斧劈端面正视（yaw=90 -> 相机在 +X 轴上）----------------
ob = make(B.build_item_log, "qt_item_log")
drop(ob)
p = os.path.join(OUT, "pv9_log_end.png")
Q.preview(p, [ob], res=(700, 700), yaw=90.0, pitch=7.0, dist=2.20, lens=90.0)
print("[pv] end -> %s" % p)
wipe([ob])

# ---------------- 4) 出生点摆法：三根 + 草，看"像不像柴堆" ----------------
# Blender 坐标系里 建模 x -> X、建模 z -> -Y、身高 -> Z
scene = []
for i in range(3):
    ob = make(B.build_item_log, "qt_item_log")
    ob.location = (0.0, -0.35 + i * 0.35, 0.0)
    # 三根各自随机一点 yaw，避免完全平行（真柴堆不会排成尺子）
    ob.rotation_euler = (0.0, 0.0, (0.10, -0.07, 0.16)[i])
    drop(ob)
    scene.append(ob)

# 草不放进这张图。原因不是省事：qt_grass 实测高 0.476 m，而这三根柴只有 0.15 m 高，
# 草一旦入画，要么挡住柴（放在前面），要么把包围盒撑到 1.7 m、逼相机后退到 5 m 让柴变成小点
# （放在后面时 quad_lib.preview 按整体包围盒算 dist）。两种都毁掉"三根并排像不像柴堆"这个判据。
# quad_lib.preview 自己会铺一块地面平面，柴就站在地上，尺寸关系交给 lead 用已知的
# 角色身高（qt_hero 1.7 m / 草 0.476 m）去心算即可。
p = os.path.join(OUT, "pv9_log_inworld_scale.png")
# dist 1.85、pitch 26：抬高俯角让 0.35 m 的间隔在画面上拉得开，同时柴占满画幅。
Q.preview(p, scene, res=(1000, 700), yaw=34.0, pitch=26.0, dist=1.85, lens=55.0)
print("[pv] inworld -> %s" % p)
wipe(scene)

print("[pv] done")
