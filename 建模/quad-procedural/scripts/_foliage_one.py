"""单棵树对比渲染：同样的相机与光照，一树一图，供 PIL 拼接。

用法：
  blender -b --factory-startup --python _foliage_one.py -- --src <dir> --name qt_fol_B_cards --out <png>
"""
import sys, os, math
import bpy
from mathutils import Vector

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def arg(name, default=None):
    if name in ARGS:
        i = ARGS.index(name)
        if i + 1 < len(ARGS):
            return ARGS[i + 1]
    return default


SRC = arg("--src", r"D:\游戏\_shots\foliage_exp")
NAME = arg("--name", "qt_fol_A_cubes")
OUT = arg("--out", r"D:\游戏\_shots\fol_one.png")

bpy.ops.object.select_all(action='SELECT')
bpy.ops.object.delete()

w = bpy.data.worlds.new("W")
bpy.context.scene.world = w
w.use_nodes = True
bg = w.node_tree.nodes["Background"]
bg.inputs[0].default_value = (0.50, 0.56, 0.62, 1)
bg.inputs[1].default_value = 1.0

sd = bpy.data.lights.new("Sun", type='SUN')
sd.energy = 3.4
sd.angle = math.radians(3.0)
so = bpy.data.objects.new("Sun", sd)
bpy.context.scene.collection.objects.link(so)
so.rotation_euler = (math.radians(50), 0, math.radians(32))

fd = bpy.data.lights.new("Fill", type='SUN')
fd.energy = 1.5
fd.angle = math.radians(55.0)
fo = bpy.data.objects.new("Fill", fd)
bpy.context.scene.collection.objects.link(fo)
fo.rotation_euler = (math.radians(-45), 0, math.radians(-125))

bpy.ops.import_scene.gltf(filepath=os.path.join(SRC, NAME + ".glb"))

bpy.ops.mesh.primitive_plane_add(size=60, location=(0, 0, -0.02))
gp = bpy.context.object
gm = bpy.data.materials.new("Ground")
gm.use_nodes = True
gb = gm.node_tree.nodes["Principled BSDF"]
gb.inputs["Base Color"].default_value = (0.36, 0.40, 0.33, 1)
gb.inputs["Roughness"].default_value = 1.0
gp.data.materials.append(gm)

cam_d = bpy.data.cameras.new("Cam")
cam_d.lens = 70
cam = bpy.data.objects.new("Cam", cam_d)
bpy.context.scene.collection.objects.link(cam)
bpy.context.scene.camera = cam
# 相机：按树高自动缩放，否则巨树会被裁掉、幼树又只占一角
import mathutils
bb = [Vector(c) for v in bpy.data.objects if v.type == 'MESH'
      for c in v.bound_box]
if bb:
    top = max(v.z for v in bb)
    lowc = min(v.z for v in bb)
else:
    top, lowc = 9.0, 0.0
aim_z = (top + lowc) * 0.5
dist = (top - lowc) * 2.05 + 3.0
pitch = math.radians(11)
yaw = math.radians(24)
cam.location = (dist * math.cos(pitch) * math.sin(yaw),
                -dist * math.cos(pitch) * math.cos(yaw),
                aim_z + dist * math.sin(pitch))
d = Vector((0.0, 0.0, aim_z)) - cam.location
cam.rotation_euler = d.to_track_quat('-Z', 'Y').to_euler()

sc = bpy.context.scene
sc.render.engine = 'BLENDER_EEVEE_NEXT'
sc.render.resolution_x, sc.render.resolution_y = 560, 760
sc.render.film_transparent = False
sc.render.image_settings.file_format = 'PNG'
sc.eevee.taa_render_samples = 48
sc.render.filepath = OUT
bpy.ops.render.render(write_still=True)
print("[one] saved", OUT)
