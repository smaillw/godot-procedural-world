# -*- coding: utf-8 -*-
"""Preview the SHIPPED glb files (not a rebuild).

qt_rock_a/b/c and qt_fall are NOT produced by build_quad_set.py, so rendering
their builders there shows a different, much coarser mesh.  This script imports
the actual .glb from assets/quad, so what you see is what ships.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import bpy
import quad_lib as Q

ASSETS = os.environ.get("PV_ASSETS") or r"D:\游戏\建模\godot\assets\quad"
DOCS = r"D:\游戏\建模\docs"


def wipe():
    for ob in list(bpy.data.objects):
        bpy.data.objects.remove(ob, do_unlink=True)
    for m in list(bpy.data.meshes):
        if m.users == 0:
            bpy.data.meshes.remove(m)


def rebind_vcol(ob):
    """Point a plain vertex-colour material at whatever attribute the glTF
    importer created.  Without this the import renders black, because the
    generated Principled BSDF has no link from COLOR_0."""
    me = ob.data
    names = [a.name for a in me.color_attributes]
    if not names:
        return None
    attr = names[0]
    mat = bpy.data.materials.new("PV_" + ob.name)
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    bsdf.inputs["Roughness"].default_value = 0.94
    bsdf.inputs["Metallic"].default_value = 0.0
    vc = nt.nodes.new("ShaderNodeVertexColor")
    vc.layer_name = attr
    nt.links.new(vc.outputs["Color"], bsdf.inputs["Base Color"])
    me.materials.clear()
    me.materials.append(mat)
    return attr


def load(name, target, x, y, yaw=0.0):
    bpy.ops.import_scene.gltf(filepath=os.path.join(ASSETS, name + ".glb"))
    obs = [o for o in bpy.context.selected_objects if o.type == "MESH"]
    if not obs:
        obs = [o for o in bpy.data.objects if o.type == "MESH"]
    attrs = [rebind_vcol(o) for o in obs]
    print("      vcol attr for %s: %s" % (name, attrs))
    bpy.context.view_layer.update()
    d = max(max(o.dimensions) for o in obs) or 1.0
    k = target / d
    for o in obs:
        o.scale = (o.scale[0] * k, o.scale[1] * k, o.scale[2] * k)
    bpy.context.view_layer.update()
    for o in obs:
        o.location.x += x
        o.location.y += y
        o.rotation_euler.z += yaw
    bpy.context.view_layer.update()
    zs = [(o.matrix_world @ v.co).z for o in obs for v in o.data.vertices]
    dz = -min(zs)
    for o in obs:
        o.location.z += dz
    bpy.context.view_layer.update()
    tri = sum(len(o.data.polygons) * 2 for o in obs)
    print("   %-16s tris=%-5d h=%.3f" % (name, tri, max(o.dimensions.z for o in obs)))
    return obs


def render(png, objs, res, yaw, pitch, dist, lens, sun=3.4, fill=1.1):
    """Like Q.preview but with adjustable lights.

    The shipped rock vertex colours are genuinely dark (linear ~0.014-0.024),
    so at Q.preview's default energy they render almost black and you cannot
    judge hue.  Wood colours are ~0.15 linear and need the normal energies,
    otherwise they blow out to pale tan.
    """
    import math
    from mathutils import Vector
    sc = bpy.context.scene
    for o in list(bpy.data.objects):
        if o.name.startswith(("Cam", "Sun", "Fill", "PrevGround")):
            bpy.data.objects.remove(o, do_unlink=True)
    bpy.context.view_layer.update()
    mn = [1e9] * 3
    mx = [-1e9] * 3
    for o in objs:
        om = o.matrix_world
        for v in o.data.vertices:
            w = om @ v.co
            for i in range(3):
                mn[i] = min(mn[i], w[i])
                mx[i] = max(mx[i], w[i])
    ctr = [(mn[i] + mx[i]) * 0.5 for i in range(3)]
    size = max(mx[i] - mn[i] for i in range(3)) or 1.0
    cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
    sc.collection.objects.link(cam)
    sc.camera = cam
    cam.data.lens = lens
    d = size * dist
    el, ang = math.radians(pitch), math.radians(yaw)
    cam.location = (ctr[0] + d * math.cos(el) * math.sin(ang),
                    ctr[1] - d * math.cos(el) * math.cos(ang),
                    ctr[2] + d * math.sin(el))
    cam.rotation_euler = (Vector(ctr) - cam.location).to_track_quat("-Z", "Y").to_euler()
    for nm, en, rot in (("Sun", sun, (54, 0, 38)), ("Fill", fill, (-52, 0, -135))):
        ld = bpy.data.lights.new(nm, type="SUN")
        ld.energy = en
        ld.angle = math.radians(12.0)
        lo = bpy.data.objects.new(nm, ld)
        sc.collection.objects.link(lo)
        lo.rotation_euler = tuple(math.radians(a) for a in rot)
    w = bpy.data.worlds.new("W")
    sc.world = w
    w.use_nodes = True
    bg = w.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (0.42, 0.47, 0.52, 1)
    bg.inputs[1].default_value = 1.6
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.image_settings.file_format = "PNG"
    for eng in ("BLENDER_EEVEE_NEXT", "BLENDER_EEVEE", "CYCLES"):
        try:
            sc.render.engine = eng
            break
        except Exception:
            continue
    sc.render.filepath = png
    bpy.ops.render.render(write_still=True)


def main():
    wipe()
    allobs = []
    allobs += load("qt_rock_a", 0.95, -0.70, 0.00, yaw=0.4)
    allobs += load("qt_rock_b", 0.62, -0.05, 0.12, yaw=1.1)
    allobs += load("qt_rock_c", 0.90, 0.62, -0.10, yaw=2.0)
    render(os.path.join(DOCS, "pv9_stone_warm.png"),
           allobs, (1200, 620), 30, 16, 1.85, 52, sun=9.0, fill=3.0)
    wipe()

    obs = load("qt_deadwood", 1.95, 0.0, 0.0)
    render(os.path.join(DOCS, "pv9_deadwood.png"),
           obs, (1200, 640), 36, 20, 1.95, 55, sun=3.4, fill=1.1)
    wipe()


if __name__ == "__main__":
    main()
