"""把 quad 资产集逐个渲染成单张预览（Blender EEVEE），并拼 4×7 联系表。

用法：
  blender.exe --background --factory-startup --python preview_set.py -- --src <dir> [--out <dir>]
"""
import sys, os, math, glob
import bpy
from mathutils import Vector

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def arg(name, default=None):
    if name in ARGS:
        i = ARGS.index(name)
        if i + 1 < len(ARGS):
            return ARGS[i + 1]
    return default


SRC = arg("--src", r"D:\游戏\建模\godot\assets\quad")
OUT = arg("--out", r"D:\游戏\建模\_work\quad\set_preview")
ONLY = arg("--only", "")
os.makedirs(OUT, exist_ok=True)

# 干净场景
bpy.ops.object.select_all(action='SELECT')
bpy.ops.object.delete()
for c in list(bpy.data.collections):
    pass

# 世界
w = bpy.data.worlds.new("W")
bpy.context.scene.world = w
w.use_nodes = True
bg = w.node_tree.nodes["Background"]
bg.inputs[0].default_value = (0.30, 0.32, 0.36, 1)
bg.inputs[1].default_value = 0.55

# 太阳
sd = bpy.data.lights.new("Sun", type='SUN')
sd.energy = 3.6
sd.angle = math.radians(3.0)
sd.color = (1.0, 0.96, 0.90)
so = bpy.data.objects.new("Sun", sd)
bpy.context.scene.collection.objects.link(so)
so.rotation_euler = (math.radians(52), 0, math.radians(36))

sc = bpy.context.scene
sc.render.engine = 'BLENDER_EEVEE_NEXT'
sc.render.resolution_x, sc.render.resolution_y = 380, 460
sc.render.film_transparent = False
sc.render.image_settings.file_format = 'PNG'

files = sorted(glob.glob(os.path.join(SRC, "*.glb")))
if ONLY:
    files = [f for f in files if ONLY in os.path.basename(f)]

print(f"[preview] {len(files)} files")
for f in files:
    key = os.path.splitext(os.path.basename(f))[0]
    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.object.delete()
    for o in list(bpy.data.objects):
        if o.name.startswith(("Cam", "PrevGround")):
            bpy.data.objects.remove(o, do_unlink=True)
    try:
        bpy.ops.import_scene.gltf(filepath=f)
    except Exception as e:
        print(f"[fail] {f} {e}")
        continue
    objs = [o for o in bpy.context.selected_objects if o.type == 'MESH']
    if not objs:
        print(f"[empty] {f}")
        continue
    mn = [1e9] * 3
    mx = [-1e9] * 3
    for o in objs:
        for c in o.bound_box:
            wp = o.matrix_world @ Vector(c)
            for i in range(3):
                mn[i] = min(mn[i], wp[i])
                mx[i] = max(mx[i], wp[i])
    ctr = [(mn[i] + mx[i]) * 0.5 for i in range(3)]
    size = max(mx[i] - mn[i] for i in range(3)) or 1.0

    cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
    sc.collection.objects.link(cam)
    sc.camera = cam
    cam.data.lens = 55.0
    d = size * 2.5
    el, ang = math.radians(14), math.radians(34)
    cam.location = (ctr[0] + d * math.cos(el) * math.sin(ang),
                    ctr[1] - d * math.cos(el) * math.cos(ang),
                    ctr[2] + d * math.sin(el))
    cam.rotation_euler = (Vector(ctr) - cam.location).to_track_quat('-Z', 'Y').to_euler()

    bpy.ops.mesh.primitive_plane_add(size=size * 12,
                                     location=(ctr[0], ctr[1], mn[2] - 0.004))
    gp = bpy.context.object
    gp.name = "PrevGround"
    gm = bpy.data.materials.new("Ground")
    gm.use_nodes = True
    gm.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.10, 0.11, 0.10, 1)
    gm.node_tree.nodes["Principled BSDF"].inputs["Roughness"].default_value = 1.0
    gp.data.materials.append(gm)

    png = os.path.join(OUT, key + ".png")
    sc.render.filepath = png
    bpy.ops.render.render(write_still=True)
    print(f"[render] {png}")
print("[done]")
