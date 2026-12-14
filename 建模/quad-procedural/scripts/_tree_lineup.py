"""把项目现有 10 种树并排渲染成选型对照图（只渲染，不改资产/游戏代码）。

用法：
  blender.exe --background --factory-startup --python _tree_lineup.py

输出：
  D:\\游戏\\_shots\\tree_lineup.png       （3/4 视角，带人体比例方块）
  D:\\游戏\\_shots\\tree_lineup_side.png  （正交侧视，剪影，比高度/冠幅）

摆位：左→右 broad birch young palm giant cypress conifer spruce snowpine snag，
间距 16 m，脚底贴 z=0，全部同一朝向；每棵树右侧 2.5 m 一个 0.5×0.4×1.8 m 浅灰方块。
灯光/天空/地面沿用 preview_set.py（太阳 52°/36° / 3.6，world 0.30,0.32,0.36 / 0.55）。
"""
import sys, os, math
import bpy
from mathutils import Vector
from bpy_extras.object_utils import world_to_camera_view

SRC = r"D:\游戏\建模\godot\assets\quad"
PNG_A = r"D:\游戏\_shots\tree_lineup.png"
PNG_B = r"D:\游戏\_shots\tree_lineup_side.png"
NAMES = ["qt_tree_broad", "qt_tree_birch", "qt_tree_young", "qt_tree_palm",
         "qt_tree_giant", "qt_tree_cypress", "qt_tree_conifer", "qt_tree_spruce",
         "qt_tree_snowpine", "qt_tree_snag"]
SPACING = 16.0
os.makedirs(os.path.dirname(PNG_A), exist_ok=True)

# ── 清场 ────────────────────────────────────────────────────────────
bpy.ops.object.select_all(action='SELECT')
bpy.ops.object.delete()
for o in list(bpy.data.objects):
    bpy.data.objects.remove(o, do_unlink=True)

sc = bpy.context.scene

# ── 世界 / 太阳（与 preview_set.py 完全一致）────────────────────────
w = bpy.data.worlds.new("W")
sc.world = w
w.use_nodes = True
bg = w.node_tree.nodes["Background"]
bg.inputs[0].default_value = (0.30, 0.32, 0.36, 1)
bg.inputs[1].default_value = 0.55

sd = bpy.data.lights.new("Sun", type='SUN')
sd.energy = 3.6
sd.angle = math.radians(3.0)
sd.color = (1.0, 0.96, 0.90)
sun = bpy.data.objects.new("Sun", sd)
sc.collection.objects.link(sun)
sun.rotation_euler = (math.radians(52), 0, math.radians(36))

sc.render.engine = 'BLENDER_EEVEE_NEXT'
sc.render.resolution_x, sc.render.resolution_y = 1920, 1080
sc.render.resolution_percentage = 100
sc.render.image_settings.file_format = 'PNG'
sc.render.film_transparent = False

# ── 地面 ───────────────────────────────────────────────────────────
bpy.ops.mesh.primitive_plane_add(size=1.0, location=(0, 0, -0.004))
ground = bpy.context.object
ground.name = "Ground"
ground.scale = (600, 600, 1)
gm = bpy.data.materials.new("GroundMat")
gm.use_nodes = True
gb = gm.node_tree.nodes["Principled BSDF"]
gb.inputs["Base Color"].default_value = (0.10, 0.11, 0.10, 1)
gb.inputs["Roughness"].default_value = 1.0
ground.data.materials.append(gm)

# ── 人体比例参照方块材质 ───────────────────────────────────────────
cm = bpy.data.materials.new("RefBox")
cm.use_nodes = True
cb = cm.node_tree.nodes["Principled BSDF"]
cb.inputs["Base Color"].default_value = (0.62, 0.62, 0.62, 1)
cb.inputs["Roughness"].default_value = 1.0

# ── 导入 + 摆位 ────────────────────────────────────────────────────
tree_meshes = []
rows = []
for i, nm in enumerate(NAMES):
    fp = os.path.join(SRC, nm + ".glb")
    if not os.path.isfile(fp):
        print(f"[miss] {fp}")
        continue
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=fp)
    new = [o for o in bpy.data.objects if o not in before]
    roots = [o for o in new if o.parent is None or o.parent not in new]
    meshes = [o for o in new if o.type == 'MESH']

    mn = [1e9, 1e9, 1e9]
    mx = [-1e9, -1e9, -1e9]
    for o in meshes:
        for c in o.bound_box:
            p = o.matrix_world @ Vector(c)
            for k in range(3):
                mn[k] = min(mn[k], p[k])
                mx[k] = max(mx[k], p[k])

    slot = (i - 4.5) * SPACING
    dx = slot - (mn[0] + mx[0]) * 0.5
    dz = -mn[2]
    for o in roots:
        o.location.x += dx
        o.location.z += dz
    bpy.context.view_layer.update()

    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(slot + 2.5, 0.0, 0.9))
    cube = bpy.context.object
    cube.name = f"Ref_{nm}"
    cube.scale = (0.25, 0.20, 0.90)     # 0.5 宽 × 0.4 深 × 1.8 高
    cube.data.materials.append(cm)

    tree_meshes.extend(meshes)
    rows.append((nm, mx[0] - mn[0], mx[2] - mn[2], mx[1] - mn[1]))
    print(f"[tree] {nm:18s} 冠幅×高×进深 = {mx[0]-mn[0]:5.2f} × {mx[2]-mn[2]:5.2f} × {mx[1]-mn[1]:5.2f}"
          f"  底 z={mn[2]:+.3f}  槽位 x={slot:+.1f}")

# ── 3/4 视角 ──────────────────────────────────────────────────────
# 注视点偏 +x 一点：18° 斜视下近端（右）透视放得更大，往右挪注视点才能让
# 整排落进画面中部，而不是贴着右边缘。
TARGET = Vector((16.0, 0.0, 8.0))
YAW, ELEV, LENS = 18.0, 10.0, 20.0
cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
sc.collection.objects.link(cam)
sc.camera = cam
cam.data.lens = LENS


def aim(c, target, dist, yaw_deg, elev_deg):
    el, ang = math.radians(elev_deg), math.radians(yaw_deg)
    c.location = (target[0] + dist * math.cos(el) * math.sin(ang),
                  target[1] - dist * math.cos(el) * math.cos(ang),
                  target[2] + dist * math.sin(el))
    c.rotation_euler = (Vector(target) - c.location).to_track_quat('-Z', 'Y').to_euler()


fit_objs = [o for o in bpy.data.objects if o.type == 'MESH' and o.name != "Ground"]
dist = 95.0
xs = ys = None
for _ in range(60):
    aim(cam, TARGET, dist, YAW, ELEV)
    bpy.context.view_layer.update()
    xs, ys = [], []
    for o in fit_objs:
        for c in o.bound_box:
            v = world_to_camera_view(sc, cam, o.matrix_world @ Vector(c))
            xs.append(v.x)
            ys.append(v.y)
    if min(min(xs), 1 - max(xs), min(ys), 1 - max(ys)) >= 0.05:
        break
    dist *= 1.03

print(f"[camA] dist={dist:.1f} yaw={YAW} elev={ELEV} lens={LENS} "
      f"ndc_x=[{min(xs):.3f},{max(xs):.3f}] ndc_y=[{min(ys):.3f},{max(ys):.3f}]")
sc.render.filepath = PNG_A
bpy.ops.render.render(write_still=True)
print(f"[render] {PNG_A}")

# ── 正交侧视（剪影：材料压黑、天空提亮、太阳减弱）──────────────────
sil = bpy.data.materials.new("Silhouette")
sil.use_nodes = True
sb = sil.node_tree.nodes["Principled BSDF"]
sb.inputs["Base Color"].default_value = (0.055, 0.060, 0.065, 1)
sb.inputs["Roughness"].default_value = 1.0
for o in tree_meshes:
    o.data.materials.clear()
    o.data.materials.append(sil)

# 参照方块改成自发光中灰：剪影里比底色深一档，1.8 m 的刻度才看得见
cm_nt = cm.node_tree
cm_nt.nodes.clear()
cout = cm_nt.nodes.new("ShaderNodeOutputMaterial")
cem = cm_nt.nodes.new("ShaderNodeEmission")
cem.inputs["Color"].default_value = (0.42, 0.42, 0.42, 1)
cem.inputs["Strength"].default_value = 1.0
cm_nt.links.new(cem.outputs[0], cout.inputs["Surface"])

bg.inputs[0].default_value = (0.82, 0.86, 0.92, 1)
bg.inputs[1].default_value = 1.0
sd.energy = 0.0

# 正交水平视时地面是「一条线」，靠一块竖背景板给剪影兜底
bpy.ops.mesh.primitive_plane_add(size=1.0, location=(0.0, 80.0, 20.0))
backdrop = bpy.context.object
backdrop.name = "SilBack"
backdrop.rotation_euler = (math.radians(90), 0.0, 0.0)
backdrop.scale = (320.0, 150.0, 1.0)
bm = bpy.data.materials.new("SilBackMat")
bm.use_nodes = True
bnt = bm.node_tree
bnt.nodes.clear()
bout = bnt.nodes.new("ShaderNodeOutputMaterial")
bem = bnt.nodes.new("ShaderNodeEmission")
bem.inputs["Color"].default_value = (0.84, 0.88, 0.93, 1)
bem.inputs["Strength"].default_value = 1.0
bnt.links.new(bem.outputs[0], bout.inputs["Surface"])
backdrop.data.materials.append(bm)

cam2 = bpy.data.objects.new("CamSide", bpy.data.cameras.new("CamSide"))
sc.collection.objects.link(cam2)
sc.camera = cam2
cam2.data.type = 'ORTHO'
cam2.data.ortho_scale = 168.0
cam2.location = (0.0, -300.0, 9.0)
cam2.rotation_euler = (math.radians(90), 0.0, 0.0)
print(f"[camB] ortho_scale={cam2.data.ortho_scale} loc={cam2.location}")
sc.render.filepath = PNG_B
bpy.ops.render.render(write_still=True)
print(f"[render] {PNG_B}")

print("[done] 左→右：" + " ".join(n.replace("qt_tree_", "") for n in NAMES))
