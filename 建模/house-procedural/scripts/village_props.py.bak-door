"""村落小件程序化生成：篝火 / 木栅围栏 / 高脚储物架。

沿用 house/tree/grass 管线：纯 bpy、MeshBatch 合批、Inverted Hull 描边。
CLI 同 game_house.py：--variant <key> <seed> --render/--export、--all、--outdir。
"""

import bpy
import bmesh
import colorsys
import math
import copy
import random
import os
import sys
import time
from mathutils import Vector
from mathutils import noise as _nz


# ================================================================ 通用工具

def _fbm(p, oct=3):
    """分形噪声（顶点色色彩噪声用），返回值约 [-1, 1]。"""
    v, amp, freq = 0.0, 0.5, 1.0
    for _ in range(oct):
        v += amp * _nz.noise(p * freq)
        amp *= 0.5
        freq *= 2.0
    return v

def clear_scene():
    for obj in list(bpy.context.scene.objects):
        bpy.data.objects.remove(obj, do_unlink=True)
    for m in list(bpy.data.meshes):
        if m.users == 0:
            bpy.data.meshes.remove(m)
    for mat in list(bpy.data.materials):
        if mat.users == 0:
            bpy.data.materials.remove(mat)


def sphere_geo(lat=4, lon=6):
    """极点用三角面收口的低模球。面绕序必须朝外。

    EEVEE 会自动翻转背面法线，绕序朝内也看不出异常；但 Inverted Hull
    沿 bmesh 顶点法线外扩，绕序朝内会让描边壳缩进体内、描边彻底失效。
    """
    verts, faces = [], []
    for i in range(lat + 1):
        for j in range(lon):
            th = math.pi * i / lat
            ph = 2.0 * math.pi * j / lon
            verts.append((math.sin(th) * math.cos(ph),
                          math.sin(th) * math.sin(ph),
                          math.cos(th)))
    for i in range(lat):
        for j in range(lon):
            a = i * lon + j
            b = i * lon + (j + 1) % lon
            c = (i + 1) * lon + j
            d = (i + 1) * lon + (j + 1) % lon
            if i == 0:
                faces.append((a, c, d))
            elif i == lat - 1:
                faces.append((a, d, b))
            else:
                faces.append((a, c, d, b))
    return verts, faces


def cone_geo(lon=6):
    verts, faces = [(0.0, 0.0, 1.0)], []
    for j in range(lon):
        ph = 2.0 * math.pi * j / lon
        verts.append((math.cos(ph), math.sin(ph), 0.0))
    for j in range(lon):
        faces.append((0, j + 1, 1 + (j + 1) % lon))
    return verts, faces


def box_geo():
    verts = [(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0),
             (0, 0, 1), (1, 0, 1), (1, 1, 1), (0, 1, 1)]
    faces = [(0, 1, 2, 3), (4, 7, 6, 5), (0, 4, 5, 1),
             (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)]
    return verts, faces


_SPHERE = sphere_geo(4, 6)
_CONE = cone_geo(6)
_BOX = box_geo()


def jitter_sphere(rng, lat, lon, amp):
    """径向抖动球（肉块/岩块的有机形状）。

    抖动系数按顶点坐标算出（位置相关），而不是逐顶点独立随机 —— 球体两极
    的 lon 个顶点坐标完全相同，独立随机会把它们抖散成尖刺；位置相关则让
    重合顶点得到同一个值，保持水密圆润。
    """
    v0, f0 = sphere_geo(lat, lon)
    o = (rng.uniform(0, 10), rng.uniform(0, 10), rng.uniform(0, 10))
    out = []
    for p in v0:
        k = 1.0 + amp * (math.sin((p[0] + o[0]) * 3.1) *
                         math.cos((p[1] + o[1]) * 2.7) *
                         math.sin((p[2] + o[2]) * 3.7))
        out.append((p[0] * k, p[1] * k, p[2] * k))
    return out, f0


def xform_geo(geo, loc=(0, 0, 0), scale=(1, 1, 1), rz=0.0, tilt=0.0, tlt_axis='X'):
    verts, faces = geo
    out = []
    cz, sz = math.cos(rz), math.sin(rz)
    for v in verts:
        x, y, z = v[0] * scale[0], v[1] * scale[1], v[2] * scale[2]
        x, y = x * cz - y * sz, x * sz + y * cz
        if tlt_axis == 'X':
            ct, st = math.cos(tilt), math.sin(tilt)
            y, z = y * ct - z * st, y * st + z * ct
        else:
            ct, st = math.cos(tilt), math.sin(tilt)
            x, z = x * ct + z * st, -x * st + z * ct
        out.append((x + loc[0], y + loc[1], z + loc[2]))
    return out, faces


def _transported_frames(points):
    tans = []
    for i in range(len(points) - 1):
        t = Vector(points[i + 1]) - Vector(points[i])
        tans.append(t.normalized())
    if len(points) > 1:
        tans.append(tans[-1])
    up = Vector((0, 0, 1))
    if abs(tans[0].dot(up)) > 0.95:
        up = Vector((1, 0, 0))
    n0 = up.cross(tans[0]).normalized()
    frames = [(n0, tans[0].cross(n0).normalized())]
    for i in range(1, len(tans)):
        n_prev = frames[-1][0]
        t = tans[i]
        n = n_prev - (n_prev.dot(t)) * t
        if n.length < 1e-6:
            n = up.cross(t).normalized()
        else:
            n = n.normalized()
        frames.append((n, t.cross(n).normalized()))
    return frames


def tube_path(points, r0, r1, sides=6, ref=None, caps=True):
    if len(points) < 2:
        return [], []
    frames = _transported_frames(points)
    verts, faces = [], []
    n = len(points)
    for i, p in enumerate(points):
        nrm, binm = frames[i]
        r = r0 + (r1 - r0) * (i / (n - 1))
        for j in range(sides):
            a = 2.0 * math.pi * j / sides
            off = nrm * (r * math.cos(a)) + binm * (r * math.sin(a))
            verts.append((p[0] + off.x, p[1] + off.y, p[2] + off.z))
    for i in range(n - 1):
        for j in range(sides):
            a = i * sides + j
            b = i * sides + (j + 1) % sides
            c = (i + 1) * sides + j
            d = (i + 1) * sides + (j + 1) % sides
            faces.append((a, b, d, c))
    if caps:
        for j in range(sides):
            faces.append((0, (j + 1) % sides, j))
        base = (n - 1) * sides
        for j in range(sides):
            faces.append((base, base + j, base + (j + 1) % sides))
    return verts, faces


class MeshBatch:
    """同材质几何合并 + 顶点色写入（色彩噪声随 .glb 导出为 COLOR_0）。

    材质带 "vcol_noise" 自定义属性时，按顶点世界坐标写 ±15% 明暗噪声，
    并做亮部偏暖/暗部偏冷的色相分离（手绘风体积感）；否则写纯白。
    """
    def __init__(self):
        self.buckets = {}

    def add(self, mat, verts, faces, shade=1.0):
        """shade: 生成期顶点色分层（1.0 = 不变），用于压深凹陷/提亮受光面。"""
        if not faces:
            return
        key = mat.name
        b = self.buckets.setdefault(key, dict(mat=mat, verts=[], faces=[],
                                              colors=[], base=0))
        off = b["base"]
        noisy = bool(mat.get("vcol_noise"))
        for v in verts:
            b["verts"].append(v)
            if noisy:
                n = _fbm(Vector(v) * 4.0)
                fac = (1.0 + n * 0.15) * shade
                b["colors"].append((fac + n * 0.04, fac,
                                    fac - n * 0.04, 1.0))
            else:
                b["colors"].append((shade, shade, shade, 1.0))
        b["faces"].extend(tuple(idx + off for idx in f) for f in faces)
        b["base"] += len(verts)

    def flush(self):
        objs = []
        for b in self.buckets.values():
            me = bpy.data.meshes.new("VP_M_" + b["mat"].name)
            me.from_pydata(b["verts"], [], b["faces"])
            me.update()
            ca = me.color_attributes.new("Col", "FLOAT_COLOR", "POINT")
            for i, c in enumerate(b["colors"]):
                ca.data[i].color = c
            ob = bpy.data.objects.new("VP_" + b["mat"].name, me)
            ob.data.materials.append(b["mat"])
            bpy.context.scene.collection.objects.link(ob)
            objs.append(ob)
        return objs


# ================================================================ 色彩对比度增益

# 全局色彩对比度增益：饱和度提升 + 明度对比拉伸（黑描边/高光自动收敛）。
# 参数与 grass 管线保持一致，保证全资产风格统一。
COLOR_SAT_BOOST = 1.40
COLOR_VAL_CONTRAST = 1.22
COLOR_VAL_PIVOT = 0.50


def _srgb(c):
    c = min(1.0, max(0.0, c))
    return 12.92 * c if c <= 0.0031308 else 1.055 * c ** (1.0 / 2.4) - 0.055


def _lin(c):
    c = min(1.0, max(0.0, c))
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def boost_color(color):
    """提高色彩对比度：sRGB 感知域饱和度增益 + 明度对比拉伸。"""
    r, g, b = _srgb(color[0]), _srgb(color[1]), _srgb(color[2])
    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    s = min(1.0, s * COLOR_SAT_BOOST)
    v = min(1.0, max(0.0, COLOR_VAL_PIVOT + (v - COLOR_VAL_PIVOT)
                       * COLOR_VAL_CONTRAST))
    r, g, b = colorsys.hsv_to_rgb(h, s, v)
    a = color[3] if len(color) > 3 else 1.0
    return (_lin(r), _lin(g), _lin(b), a)


def make_mat(name, color, rough=0.9, emission=None, emission_strength=1.0,
             spec=0.25):
    if len(color) == 3:
        color = (*color, 1.0)
    if emission is not None and len(emission) == 3:
        emission = (*emission, 1.0)
    color = boost_color(color)                       # 全局色彩对比度增益
    m = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    m.use_nodes = True
    bsdf = m.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = color
    bsdf.inputs["Roughness"].default_value = rough
    for key in ("Specular IOR Level", "Specular"):
        if key in bsdf.inputs:
            bsdf.inputs[key].default_value = spec
            break
    if emission is not None:
        bsdf.inputs["Emission Color"].default_value = emission
        bsdf.inputs["Emission Strength"].default_value = emission_strength
    return m


def add_inverted_hull(mesh_obj, outline_mat, width):
    """Inverted Hull：顶点沿法线外移 → 面绕序翻转 → 黑色材质槽。

    重建 mesh 会丢顶点色层，需补回：本体顶点沿用原色，描边顶点给白。
    """
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(mesh_obj.data)
    bm.normal_update()

    prev_ca = mesh_obj.data.color_attributes.get("Col")
    prev_cols = [tuple(d.color) for d in prev_ca.data] if prev_ca else None

    verts = [vx.co.copy() for vx in bm.verts]
    norms = [vx.normal.copy() for vx in bm.verts]
    n = len(verts)
    outline_verts = [vx + no * width for vx, no in zip(verts, norms)]
    faces = [[vx.index for vx in f.verts] for f in bm.faces]
    outline_faces = [list(reversed(f)) for f in faces]
    bm.free()

    all_verts = verts + outline_verts
    all_faces = faces + [tuple(i + n for i in f) for f in outline_faces]
    mesh = bpy.data.meshes.new(mesh_obj.name + "_outlined")
    mesh.from_pydata(all_verts, [], all_faces)
    mesh.update()
    ca = mesh.color_attributes.new("Col", "FLOAT_COLOR", "POINT")
    for i in range(len(all_verts)):
        ca.data[i].color = (prev_cols[i] if (prev_cols and i < n)
                            else (1.0, 1.0, 1.0, 1.0))
    base_mat = mesh_obj.data.materials[0] if mesh_obj.data.materials else None
    if base_mat is not None:
        mesh.materials.append(base_mat)
    mesh.materials.append(outline_mat)
    outline_idx = len(mesh.materials) - 1
    for i in range(len(faces), len(all_faces)):
        mesh.polygons[i].material_index = outline_idx
        mesh.polygons[i].use_smooth = True

    old = mesh_obj.data
    mesh_obj.data = mesh
    if old.users == 0:
        bpy.data.meshes.remove(old)
    return mesh_obj


# ================================================================ 变体与材质

VARIANTS = dict(
    campfire=dict(
        label="篝火",
        stone=(0.34, 0.31, 0.28),
        wood=(0.18, 0.12, 0.07),
        fire=(0.95, 0.32, 0.06),
        fire_core=(1.0, 0.82, 0.30),
        ember=(1.0, 0.40, 0.06),
        outline=(0.04, 0.03, 0.025),
    ),
    fence=dict(
        label="木栅围栏",
        wood=(0.32, 0.22, 0.13),
        wood2=(0.40, 0.28, 0.16),
        bind=(0.45, 0.35, 0.20),
        stone=(0.36, 0.33, 0.30),
        outline=(0.04, 0.03, 0.025),
    ),
    rack=dict(
        label="高脚储物架",
        wood=(0.31, 0.22, 0.13),
        wood2=(0.38, 0.27, 0.15),
        thatch=(0.62, 0.49, 0.20),
        thatch2=(0.48, 0.37, 0.15),
        clay=(0.55, 0.34, 0.18),
        bind=(0.44, 0.34, 0.20),
        outline=(0.04, 0.03, 0.025),
    ),
    totem=dict(
        label="图腾骨桩",
        wood=(0.22, 0.15, 0.08),
        wood2=(0.30, 0.20, 0.11),
        bone=(0.84, 0.79, 0.68),
        feather=(0.58, 0.44, 0.18),
        paint=(0.70, 0.22, 0.14),
        stone=(0.35, 0.32, 0.29),
        bind=(0.43, 0.33, 0.19),
        outline=(0.04, 0.03, 0.025),
    ),
    dryrack=dict(
        label="晾晒架",
        wood=(0.31, 0.22, 0.13),
        wood2=(0.39, 0.27, 0.15),
        hide=(0.52, 0.36, 0.20),
        meat=(0.40, 0.19, 0.11),
        bind=(0.44, 0.34, 0.20),
        outline=(0.04, 0.03, 0.025),
    ),
    grill=dict(
        label="烤肉架",
        wood=(0.30, 0.21, 0.12),
        wood2=(0.37, 0.26, 0.15),
        stone=(0.34, 0.31, 0.28),
        bone=(0.84, 0.79, 0.68),
        meat=(0.44, 0.18, 0.10),
        char=(0.16, 0.10, 0.07),
        fat=(0.76, 0.66, 0.50),
        fire=(0.95, 0.32, 0.06),
        fire_core=(1.0, 0.82, 0.30),
        ember=(1.0, 0.40, 0.06),
        outline=(0.04, 0.03, 0.025),
    ),
    # ---- 建筑构件：与 fence 共用柱脚/横栏参数，保证村落拼装时衔接 ----
    door_panel=dict(
        label="门扇",
        wood=(0.29, 0.20, 0.12),
        wood2=(0.38, 0.26, 0.15),
        bind=(0.45, 0.35, 0.20),
        outline=(0.04, 0.03, 0.025),
    ),
    fence_gate=dict(
        label="栅栏门",
        wood=(0.32, 0.22, 0.13),
        wood2=(0.40, 0.28, 0.16),
        bind=(0.45, 0.35, 0.20),
        stone=(0.36, 0.33, 0.30),
        outline=(0.04, 0.03, 0.025),
    ),
    fence_corner=dict(
        label="围栏转角",
        wood=(0.32, 0.22, 0.13),
        wood2=(0.40, 0.28, 0.16),
        bind=(0.45, 0.35, 0.20),
        stone=(0.36, 0.33, 0.30),
        outline=(0.04, 0.03, 0.025),
    ),
    ladder=dict(
        label="木梯",
        wood=(0.29, 0.20, 0.12),
        wood2=(0.38, 0.26, 0.15),
        bind=(0.45, 0.35, 0.20),
        stone=(0.36, 0.33, 0.30),
        outline=(0.04, 0.03, 0.025),
    ),
    bridge=dict(
        label="木桥",
        wood=(0.29, 0.20, 0.12),
        wood2=(0.38, 0.26, 0.15),
        bind=(0.45, 0.35, 0.20),
        stone=(0.36, 0.33, 0.30),
        outline=(0.04, 0.03, 0.025),
    ),
)


# ================================================================ 色彩对比度增益

NO_VCOL = {"fire", "fire_core", "ember"}   # 发光材质不做噪声/加深/对比拉伸


def _add_vcol_mul(mat):
    """顶点色 × 本色（色彩噪声，随 glb 导出为 COLOR_0）。

    注：Blender 4.5 的 BrightContrast 节点对暗色材质产生异常黄化色偏，
    且该节点不随 GLB 导出；对比度由顶点色 ±15% 噪声 + 暖冷色相分离承担。
    """
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    vcol = nt.nodes.new("ShaderNodeVertexColor")
    vcol.layer_name = "Col"
    mul = nt.nodes.new("ShaderNodeMixRGB")
    mul.blend_type = "MULTIPLY"
    mul.inputs["Fac"].default_value = 1.0
    orig_color = bsdf.inputs["Base Color"].default_value
    mul.inputs[2].default_value = orig_color
    nt.links.new(vcol.outputs["Color"], mul.inputs[1])
    nt.links.new(mul.outputs["Color"], bsdf.inputs["Base Color"])


def _vcol_mul_info(mat):
    """识别 Base Color ← MixRGB(MULTIPLY: VertexColor'Col' × 常量本色)。

    返回 (vertex_color_node, mix_node, base_rgba)；不匹配返回 None。
    """
    if mat is None or not mat.use_nodes:
        return None
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    if bsdf is None or not bsdf.inputs["Base Color"].is_linked:
        return None
    src = bsdf.inputs["Base Color"].links[0].from_node
    if src.type != "MIX_RGB" or src.blend_type != "MULTIPLY":
        return None
    vc_node = None
    base = None
    for k in (1, 2):
        sock = src.inputs[k]
        if sock.is_linked:
            fn = sock.links[0].from_node
            if fn.type == "VERTEX_COLOR" and fn.layer_name == "Col":
                vc_node = fn
        else:
            base = tuple(sock.default_value)
    if vc_node is None or base is None:
        return None
    return vc_node, src, base


def flatten_vcol_for_export():
    """导出前把「白色微差顶点色 × 本色」烘焙进 Col 层，材质改 VertexColor 直连。

    glTF 导出器不识别 MixRGB 乘法：Base Color 被乘法占用时本色丢失
    （baseColorFactor 不写入），而 COLOR_0 只是白色微差 → Godot 白模。
    烘焙后 COLOR_0 即最终色，直连节点导出器可识别；预览渲染不走此函数。
    """
    base_by_mat = {}
    for mat in bpy.data.materials:
        info = _vcol_mul_info(mat)
        if info:
            base_by_mat[mat.name] = info[2]
    for mesh in bpy.data.meshes:
        ca = mesh.color_attributes.get("Col")
        if ca is None or not mesh.materials:
            continue
        slot_verts = {}
        for poly in mesh.polygons:
            slot_verts.setdefault(poly.material_index, set()).update(poly.vertices)
        for slot_idx, mat in enumerate(mesh.materials):
            if mat is None or mat.name not in base_by_mat:
                continue
            col = base_by_mat[mat.name]
            for vi in slot_verts.get(slot_idx, ()):
                c = ca.data[vi].color
                ca.data[vi].color = (c[0] * col[0], c[1] * col[1],
                                     c[2] * col[2], 1.0)
    for mat in bpy.data.materials:
        info = _vcol_mul_info(mat)
        if info is None:
            continue
        vc, mix, _base = info
        nt = mat.node_tree
        bsdf = nt.nodes.get("Principled BSDF")
        nt.links.new(vc.outputs["Color"], bsdf.inputs["Base Color"])
        nt.nodes.remove(mix)


def _add_noise_bump(mat, strength=0.6, dist=0.03):
    """表面程序化凹凸：低频起伏 × 高频颗粒 → Bump，零贴图。"""
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    noise1 = nt.nodes.new("ShaderNodeTexNoise")
    noise1.inputs["Scale"].default_value = 7.0
    noise1.inputs["Detail"].default_value = 5.0
    noise2 = nt.nodes.new("ShaderNodeTexNoise")
    noise2.inputs["Scale"].default_value = 28.0
    noise2.inputs["Detail"].default_value = 4.0
    mix = nt.nodes.new("ShaderNodeMixRGB")
    mix.blend_type = "MULTIPLY"
    mix.inputs["Fac"].default_value = 0.5
    nt.links.new(noise1.outputs["Fac"], mix.inputs[1])
    nt.links.new(noise2.outputs["Fac"], mix.inputs[2])
    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = strength
    bump.inputs["Distance"].default_value = dist
    nt.links.new(mix.outputs["Color"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])


# 各材质粗糙度：木头要能出高光棱线，皮/泥偏哑。原来一律 0.95 读成塑料片。
ROUGH = {
    "wood": 0.68, "wood2": 0.62, "bind": 0.72,
    "hide": 0.78, "hide_patch": 0.80, "skin": 0.72,
    "stone": 0.82, "clay": 0.55, "pot": 0.60,
    "bone": 0.62, "feather": 0.65, "thatch": 0.95,
    "meat": 0.55, "char": 0.86, "fat": 0.45,
    "fire": 0.90, "fire_core": 0.90, "ember": 0.90,
    "outline": 0.60,
}


def build_materials(v):
    mats = dict(outline=make_mat("VP_Outline", v["outline"], rough=0.6,
                                 spec=0.1))
    for k, c in v.items():
        if k in ("label", "outline"):
            continue
        em = None
        if k == "fire":
            em = v["fire"]
        elif k == "fire_core":
            em = v["fire_core"]
        elif k == "ember":
            em = v["ember"]
        # 基色整体加深 13%：压低暗部基准，配合对比拉伸让亮部更突出
        if k not in NO_VCOL:
            c = tuple(x * 0.87 for x in c)
        m = make_mat("VP_" + k.capitalize(), c,
                     rough=ROUGH.get(k, 0.85),
                     emission=em,
                     emission_strength=1.4 if em else 1.0,
                     spec=0.1)
        if k not in NO_VCOL:
            m["vcol_noise"] = True
            _add_vcol_mul(m)
            _add_noise_bump(m)
        mats[k] = m
    return mats


# ================================================================ 部落道具（编织语言）

# ================================================================ 部落构筑语言
#
# 造型语言（11 件道具共用）：
#   弯杆骨架（不规则圆截面 + 轻微锥度 + 弯度 + 斜削/削平端头，没有完美圆柱）
#   + 水平编织墙（柔条在竖桩前/后真实交替穿越，端头绕桩折回）
#   + 层叠蒙皮板（正弦褶、下摆中点下垂、边缘 5mm 厚）
#   + 绑扎（细管螺旋缠绕）与压石。
#
# 旧造型（post-and-rail 横栏、尖顶木桩、立柱式图腾、双竖杆梯）整体废弃，
# 只复用底层工具：tube_path / arc_points / xform_geo / drape_sheet /
# _transported_frames / MeshBatch / VARIANTS 材质系统 / 导出与渲染流程。

TAU = math.tau


def put(mesh, mat, geo, shade=1.0):
    """统一入口：给几何加顶点色分层明暗。"""
    vv, ff = geo
    mesh.add(mat, vv, ff, shade=shade)


def _basis3(d, ref=None):
    """由轴向取正交基 (u, w)；ref 控制截面朝向（扁平件的宽面由它决定）。"""
    d = Vector(d)
    if d.length < 1e-9:
        d = Vector((0.0, 0.0, 1.0))
    d = d.normalized()
    if ref is None:
        ref = Vector((0.0, 0.0, 1.0)) if abs(d.z) < 0.9 else Vector((1.0, 0.0, 0.0))
    else:
        ref = Vector(ref)
    u = ref - d * ref.dot(d)
    if u.length < 1e-6:
        ref = Vector((1.0, 0.0, 0.0)) if abs(d.x) < 0.9 else Vector((0.0, 1.0, 0.0))
        u = ref - d * ref.dot(d)
    u.normalize()
    return u, d.cross(u)


def tube_var(points, radii, sides=5, caps=True, flat=1.0):
    """变半径细管：沿用 tube_path 的传送标架，逐点给半径（做锥形梢头）。"""
    pts = [Vector(p) for p in points]
    n = len(pts)
    if n < 2:
        return [], []
    frames = _transported_frames(pts)
    verts, faces = [], []
    for i, p in enumerate(pts):
        nrm, binm = frames[i]
        r = radii[i] if isinstance(radii, (list, tuple)) else radii
        for j in range(sides):
            a = TAU * j / sides
            off = nrm * (r * flat * math.cos(a)) + binm * (r * math.sin(a))
            verts.append((p.x + off.x, p.y + off.y, p.z + off.z))
    for i in range(n - 1):
        for j in range(sides):
            a = i * sides + j
            b = i * sides + (j + 1) % sides
            c = (i + 1) * sides + j
            d = (i + 1) * sides + (j + 1) % sides
            faces.append((a, b, d, c))
    if caps:
        for j in range(sides):
            faces.append((0, (j + 1) % sides, j))
        base = (n - 1) * sides
        for j in range(sides):
            faces.append((base, base + j, base + (j + 1) % sides))
    return verts, faces


def limb(p0, p1, r0, r1, sides=6, bend=0.0, bend_ref=None, n=4,
         wob=0.10, taper_wob=0.06, phase=None, rng=None, caps=False, flat=1.0):
    """弯木杆：不规则圆截面 + 轻微锥度 + 弯度。

    wob 让每一圈截面都不是正圆（手作木件的起伏），taper_wob 让锥度不均，
    flat < 1 把截面压扁成板（羽板 / 门框横木）。
    """
    p0 = Vector(p0)
    p1 = Vector(p1)
    d = p1 - p0
    L = d.length
    if L < 1e-7:
        return [], []
    if phase is None:
        phase = rng.uniform(0.0, TAU) if rng is not None else 0.0
    dirv = d / L
    u, w = _basis3(dirv, bend_ref)
    pts = []
    for i in range(n + 1):
        t = i / n
        s = math.sin(math.pi * t)
        off = u * (bend * s) + w * (bend * 0.30 * math.sin(TAU * t + phase))
        pts.append(p0 + d * t + off)
    frames = _transported_frames(pts)
    verts, faces = [], []
    for i, p in enumerate(pts):
        nrm, binm = frames[i]
        t = i / n
        r = (r0 + (r1 - r0) * t) * (1.0 + taper_wob * math.sin(3.1 * t + phase))
        for j in range(sides):
            a = TAU * j / sides + phase * 0.37
            f = 1.0 + wob * math.sin(2.3 * a + phase)
            off = nrm * (r * f * flat * math.cos(a)) + binm * (r * f * math.sin(a))
            verts.append((p.x + off.x, p.y + off.y, p.z + off.z))
    for i in range(n):
        for j in range(sides):
            a = i * sides + j
            b = i * sides + (j + 1) % sides
            c = (i + 1) * sides + j
            dd = (i + 1) * sides + (j + 1) % sides
            faces.append((a, b, dd, c))
    if caps:
        for j in range(sides):
            faces.append((0, (j + 1) % sides, j))
        base = n * sides
        for j in range(sides):
            faces.append((base, base + j, base + (j + 1) % sides))
    return verts, faces


def cut_cap(p, tangent, r, sides=6, slope=0.55, bevel=0.014, phase=0.0):
    """削平 / 斜削的杆头 + 1~2cm 倒角（旧造型的尖锥铅笔头彻底不做了）。"""
    p = Vector(p)
    t = Vector(tangent)
    t = t.normalized() if t.length > 1e-9 else Vector((0.0, 0.0, 1.0))
    u, w = _basis3(t)
    verts, faces = [], []
    for j in range(sides):
        a = TAU * (j + 0.5) / sides + phase
        ax = slope * r * math.cos(a)
        verts.append(tuple(p + t * ax + u * (r * math.cos(a)) + w * (r * math.sin(a))))
    for j in range(sides):
        a = TAU * (j + 0.5) / sides + phase
        rr = r * 0.80
        ax = slope * rr * math.cos(a) + bevel
        verts.append(tuple(p + t * ax + u * (rr * math.cos(a)) + w * (rr * math.sin(a))))
    verts.append(tuple(p + t * (bevel * 0.5)))
    top = len(verts) - 1
    for j in range(sides):
        n = (j + 1) % sides
        faces.append((j, n, sides + n, sides + j))
        faces.append((sides + j, sides + n, top))
    return verts, faces


def wrap(p, axis, rx, ry, turns=1.8, span=None, tube_r=0.0072, sides=3,
         phase=0.0, taper=0.66, u_ref=None):
    """螺旋绑扎：细管绕杆（或绕"杆束"）缠 2~4 圈。

    rx / ry 允许椭圆缠绕 —— 把柔条和桩一起捆住时 ry 要放大到柔条外侧。
    """
    p = Vector(p)
    ax = Vector(axis)
    ax = ax.normalized() if ax.length > 1e-9 else Vector((0.0, 0.0, 1.0))
    if span is None:
        span = tube_r * 3.0
    u, w = _basis3(ax, u_ref)
    k = max(7, int(turns * 5.0))
    pts = []
    for i in range(k + 1):
        t = i / k
        a = phase + TAU * turns * t
        along = (t - 0.5) * span
        o = u * (math.cos(a) * rx) + w * (math.sin(a) * ry)
        pts.append(p + ax * along + o)
    return tube_path(pts, tube_r, tube_r * taper, sides=sides, caps=True)


def ring_torus(c, R, r, seg=9, sides=3, normal=(0.0, 0.0, 1.0), phase=0.0):
    """环状饰件（颈饰 / 绳圈）：真实的环，不是贴片。"""
    c = Vector(c)
    nz = Vector(normal)
    nz = nz.normalized() if nz.length > 1e-9 else Vector((0.0, 0.0, 1.0))
    ux, uy = _basis3(nz)
    if isinstance(R, (tuple, list)):
        rx, ry = float(R[0]), float(R[1])
    else:
        rx = ry = float(R)
    verts, faces = [], []
    for i in range(seg):
        a = TAU * i / seg + phase
        cdir = ux * math.cos(a) + uy * math.sin(a)
        cen = c + ux * (rx * math.cos(a)) + uy * (ry * math.sin(a))
        for j in range(sides):
            b = TAU * j / sides
            off = cdir * (r * math.cos(b)) + nz * (r * math.sin(b))
            verts.append((cen.x + off.x, cen.y + off.y, cen.z + off.z))
    for i in range(seg):
        i2 = (i + 1) % seg
        for j in range(sides):
            j2 = (j + 1) % sides
            faces.append((i * sides + j, i2 * sides + j,
                          i2 * sides + j2, i * sides + j2))
    return verts, faces


def wall_off(a, a0, a1, bow):
    """整段轻微挠度：两端为 0、中点最大的弧线（不是直线）。"""
    if abs(a1 - a0) < 1e-6:
        return 0.0
    t = (a - a0) / (a1 - a0)
    t = max(0.0, min(1.0, t))
    return bow * math.sin(math.pi * t)


def hug_step(t, k=0.22):
    """编织过渡曲线：两端各留 k 的"贴桩段"，中间用 smoothstep 斜穿。

    直条/纯正弦都不像编织；先贴桩再斜穿，桩前桩后才读得出来。
    """
    if t <= 0.0:
        return 0.0
    if t >= 1.0:
        return 1.0
    u = (t - k) / max(1e-6, 1.0 - 2.0 * k)
    if u <= 0.0:
        return 0.0
    if u >= 1.0:
        return 1.0
    return u * u * (3.0 - 2.0 * u)


def weave(rng, mat, mesh, O, axA, axB, axC, cross_pos, amps, b_pos, span_a, r,
          bow=0.0, bow_span=None, fold_a=0.15, fold_b=0.15, sides=5,
          shade=1.0, per_span=4, k_shift=0, tip=0.55, hug=0.22):
    """一根柔条的真实穿越（本批核心）。

    O/axA/axB/axC: 墙的起点与「沿墙 / 杆件轴向 / 编织法向」三个正交轴；
    cross_pos: 竖桩沿 axA 的位置；amps: 各桩处的摆动幅值（桩半径+柔条半径+间隙）；
    b_pos: 该柔条在 axB 上的位置；span_a: 柔条沿 axA 的覆盖范围。

    柔条在桩前(s=+1)/桩后(s=-1)交替；桩间先贴桩再斜穿（hug_step），
    形成真实的编织起伏；两端以 200° 圆弧绕过端桩折回、梢头锥细并从桩背外露。
    """
    O = Vector(O)
    axA = Vector(axA).normalized()
    axB = Vector(axB).normalized()
    axC = Vector(axC).normalized()
    a0, a1 = span_a
    bs0, bs1 = bow_span if bow_span else (cross_pos[0], cross_pos[-1])

    def P(a, off):
        return O + axA * a + axB * b_pos + axC * (wall_off(a, bs0, bs1, bow) + off)

    pts, rad = [], []
    n = len(cross_pos)
    s0 = 1.0 if (k_shift % 2) == 0 else -1.0
    sN = 1.0 if ((n - 1 + k_shift) % 2) == 0 else -1.0

    def curl(a, R, sgn, steps=4):
        """绕端桩折回：±(90° → -110°)，半径 R，点序 = 从梢头回到桩。"""
        out = []
        for q in range(steps, 0, -1):
            t = q / steps
            phi = sgn * math.radians(90.0 - 200.0 * t)
            base = P(a, 0.0)
            out.append((base + axA * (R * math.cos(phi))
                        + axC * (R * math.sin(phi)),
                        r * (1.0 - (1.0 - tip) * t)))
        return out

    if fold_a > 0.0:
        for (p, rr) in curl(cross_pos[0], amps[0], s0):
            pts.append(p)
            rad.append(rr)
    else:
        pts.append(P(a0, -1.30 * s0 * amps[0]))
        rad.append(r * tip)
        pts.append(P(a0 + (cross_pos[0] - a0) * 0.34, -0.55 * s0 * amps[0]))
        rad.append(r * 0.85)
    for i in range(n):
        s = 1.0 if ((i + k_shift) % 2) == 0 else -1.0
        pts.append(P(cross_pos[i], s * amps[i]))
        rad.append(r)
        if i < n - 1:
            a = cross_pos[i]
            a2 = cross_pos[i + 1]
            o1 = s * amps[i]
            o2 = -s * amps[i + 1]
            for q in range(1, per_span):
                t = q / per_span
                e = hug_step(t, hug)
                aa = a + (a2 - a) * t
                bulge = 0.10 * amps[i] * math.sin(math.pi * t) * s
                pts.append(P(aa, o1 + (o2 - o1) * e + bulge))
                rad.append(r * (1.0 + 0.05 * math.sin(math.pi * t)))
    if fold_b > 0.0:
        for (p, rr) in curl(cross_pos[-1], amps[-1], sN):
            pts.append(p)
            rad.append(rr)
    vv, ff = tube_var(pts, rad, sides=sides, caps=True)
    mesh.add(mat, vv, ff, shade=shade)


def wavy_ring(rng, mat, mesh, c, R, cross_ang, amp, r, sides=4, shade=1.0,
              k_shift=0, per=3):
    """环形柔条绕筐：在竖条内/外侧交替（极坐标版编织）。"""
    c = Vector(c)
    n = len(cross_ang)
    pts, rad = [], []
    for i in range(n):
        s = 1.0 if ((i + k_shift) % 2) == 0 else -1.0
        a = cross_ang[i]
        pts.append(c + Vector((math.cos(a) * (R + s * amp),
                               math.sin(a) * (R + s * amp), 0.0)))
        rad.append(r)
        a2 = cross_ang[(i + 1) % n]
        if a2 <= a:
            a2 += TAU
        for q in range(1, per):
            t = q / per
            e = t * t * (3.0 - 2.0 * t)
            aa = a + (a2 - a) * t
            rr = R + s * amp - 2.0 * s * amp * e
            pts.append(c + Vector((math.cos(aa) * rr, math.sin(aa) * rr, 0.0)))
            rad.append(r)
    pts.append(pts[0])
    rad.append(r)
    vv, ff = tube_var(pts, rad, sides=sides, caps=False)
    mesh.add(mat, vv, ff, shade=shade)


def _box2():
    """绕序朝外的单位方块（box_geo 的绕序是反的，Inverted Hull 会失效）。"""
    v = [(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0),
         (0, 0, 1), (1, 0, 1), (1, 1, 1), (0, 1, 1)]
    f = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4),
         (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
    return v, f


_BOX2 = _box2()


def box_at(c, size, rz=0.0, tilt=0.0, tlt_axis='X'):
    """以中心点摆放的方块（_BOX2 是 0~1 角点方块，这里换算成中心）。"""
    return xform_geo(_BOX2,
                     loc=(c[0] - size[0] * 0.5, c[1] - size[1] * 0.5,
                          c[2] - size[2] * 0.5),
                     scale=size, rz=rz, tilt=tilt, tlt_axis=tlt_axis)


def stone_at(rng, mats, mesh, loc, size, shade=1.0, lat=3, lon=5, amp=0.24,
             rz=None, key="stone"):
    """压石 / 石圈石：不规则、扁平、带随机朝向。

    变体材质表不一定有 stone（架/晾架没有）→ 降级到 clay / wood2，
    保证「压石」这个语言要素在所有道具上都成立。
    """
    m = mats.get(key) or mats.get("clay") or mats.get("wood2") or mats["wood"]
    vv, ff = jitter_sphere(rng, lat, lon, amp)
    vv, ff = xform_geo((vv, ff), loc=loc, scale=size,
                       rz=rng.uniform(0.0, TAU) if rz is None else rz,
                       tilt=rng.uniform(-0.16, 0.16))
    mesh.add(m, vv, ff, shade=shade)


def half_log(p0, p1, r0, r1, n=6, narc=5, up=(0.0, 0.0, 1.0)):
    """半圆纵梁：平面朝下、圆背朝上的原木切半（桥用）。"""
    p0 = Vector(p0)
    p1 = Vector(p1)
    d = p1 - p0
    if d.length < 1e-7:
        return [], []
    dirv = d.normalized()
    upv = Vector(up)
    upv = upv - dirv * upv.dot(dirv)
    upv = upv.normalized() if upv.length > 1e-6 else Vector((0.0, 1.0, 0.0))
    side = dirv.cross(upv)
    verts, faces = [], []
    m = narc + 3
    for i in range(n + 1):
        t = i / n
        c = p0 + d * t
        r = r0 + (r1 - r0) * t
        verts.append(tuple(c - side * r - upv * (r * 0.34)))
        for k in range(narc + 1):
            a = math.pi * (1.0 - k / narc)
            verts.append(tuple(c + side * (r * math.cos(a))
                               + upv * (r * math.sin(a) - r * 0.34)))
        verts.append(tuple(c + side * r - upv * (r * 0.34)))
    for i in range(n):
        for k in range(m):
            a = i * m + k
            b = i * m + (k + 1) % m
            c = (i + 1) * m + k
            dd = (i + 1) * m + (k + 1) % m
            faces.append((a, b, dd, c))
    return verts, faces


def notch_log(rng, p0, p1, r0, r1, notch_ts, depth=0.048, notch_h=0.040,
              sides=7, front=(0.0, -1.0, 0.0), wob=0.07, phase=None,
              bend=0.02):
    """独木梯原木：缺口是沿 front 方向弦切出的真凹槽（深 depth、高 notch_h）。

    只在缺口区间的环上把 front 方向坐标 clamp 到 (r - depth)，
    环间面自然形成竖壁与槽底 —— 是真挖出来的，不是贴片。
    端点 t=0/1 必须保留，否则原木会短一截（旧版 bug）。
    """
    p0 = Vector(p0)
    p1 = Vector(p1)
    d = p1 - p0
    L = d.length
    if L < 1e-7:
        return [], []
    if phase is None:
        phase = rng.uniform(0.0, TAU)
    dirv = d / L
    u, w = _basis3(dirv, front)
    if u.dot(Vector(front)) < 0.0:
        u = -u
        w = -w
    ts = [0.0, 1.0]
    for tn in notch_ts:
        dh = (notch_h * 0.5) / L
        ts += [tn - dh * 1.30, tn - dh, tn + dh, tn + dh * 1.30]
    ts = sorted(set(round(t, 4) for t in ts if 0.0 <= t <= 1.0))
    verts, faces = [], []
    for t in ts:
        c = p0 + d * t + w * (bend * math.sin(math.pi * t))
        r = r0 + (r1 - r0) * t
        in_notch = False
        for tn in notch_ts:
            dh = (notch_h * 0.5) / L
            if tn - dh < t < tn + dh:
                in_notch = True
        for j in range(sides):
            a = TAU * j / sides + phase * 0.30
            f = 1.0 + wob * math.sin(2.2 * a + phase)
            cu = r * f * math.cos(a)
            cw = r * f * math.sin(a)
            if in_notch:
                cu = min(cu, r - depth)
            verts.append(tuple(c + u * cu + w * cw))
    nr = len(ts)
    for i in range(nr - 1):
        for j in range(sides):
            a = i * sides + j
            b = i * sides + (j + 1) % sides
            c = (i + 1) * sides + j
            dd = (i + 1) * sides + (j + 1) % sides
            faces.append((a, b, dd, c))
    for j in range(sides):
        faces.append((0, (j + 1) % sides, j))
    base = (nr - 1) * sides
    for j in range(sides):
        faces.append((base, base + j, base + (j + 1) % sides))
    return verts, faces

# ---------------------------------------------------------------- 蒙皮 / 编织面

def drape_sheet(rng, mesh, mat, x0, y0, z_top, W, H, ncol=24, nrow=4,
                jag=0.10, fold=0.035, thick=0.005, waves=0.0, amp=0.040,
                hem=0.040, phase=0.0, shade=1.0):
    """悬挂蒙皮：正弦褶 + 下摆中点下垂 + 0.5cm 边缘厚度，双面壳体。

    waves: 褶数（0 = 平滑）；amp: 褶幅；hem: 下摆中点额外下垂量；
    fold: 下缘向外张开的量（挂在横梁上时下摆离梁更远）。
    """
    cols = max(6, int(ncol))
    rows = max(2, int(nrow))
    if waves:
        lam = W / waves
        cols = max(cols, int(waves * 4))

    def pt(u, v, side):
        jit = (math.sin(u * 9.1 + phase) * 0.55
               + math.sin(u * 23.7 + phase * 2.3) * 0.45)
        Lc = H + hem * math.sin(math.pi * u) + H * jag * 0.06 * jit
        x = x0 + W * u + jag * 0.012 * math.sin(u * 17.0 + phase)
        pl = math.sin(TAU * waves * u + phase) if waves else 0.0
        y = (y0 + amp * pl * (0.30 + 0.70 * v)
             + fold * (v * v) - thick * 0.5 * side)
        z = z_top - Lc * v + jag * 0.010 * jit * v
        return (x, y, z)

    m = cols + 1
    verts = []
    for side in (-1.0, 1.0):
        for j in range(rows + 1):
            for i in range(m):
                verts.append(pt(i / cols, j / rows, side))
    fb = m * (rows + 1)
    faces = []
    for j in range(rows):
        for i in range(cols):
            a = j * m + i
            b = j * m + i + 1
            c = (j + 1) * m + i + 1
            d = (j + 1) * m + i
            faces.append((a, d, c, b))
            faces.append((fb + a, fb + b, fb + c, fb + d))
    for i in range(cols):
        a = i
        b = i + 1
        faces.append((a, b, fb + b, fb + a))
        a = rows * m + i
        b = rows * m + i + 1
        faces.append((a, b, fb + b, fb + a))
    for j in range(rows):
        a = j * m
        b = (j + 1) * m
        faces.append((a, b, fb + b, fb + a))
        a = j * m + cols
        b = (j + 1) * m + cols
        faces.append((a, b, fb + b, fb + a))
    mesh.add(mat, verts, faces, shade=shade)


# ---------------------------------------------------------------- 篝火

def build_campfire(rng, mats, mesh):
    """篝火：7~9 块不规则石圈 + 交叉堆叠的柴（碳化端）+ 灰烬堆 + 3 根斜插烤架棍。"""
    R = 0.33
    n_stone = rng.randint(7, 9)
    ang0 = rng.uniform(0.0, TAU)
    for i in range(n_stone):
        a = ang0 + TAU * i / n_stone + rng.uniform(-0.10, 0.10)
        rr = R + rng.uniform(-0.030, 0.030)
        rad = (rng.uniform(0.050, 0.070), rng.uniform(0.045, 0.062),
               rng.uniform(0.032, 0.046))
        stone_at(rng, mats, mesh,
                 (math.cos(a) * rr, math.sin(a) * rr, rad[2] * 0.34), rad,
                 shade=0.90 + rng.uniform(0.0, 0.16))
    # 灰烬堆：两层扁平塌陷的灰
    for k in range(2):
        rad = (rng.uniform(0.16, 0.20), rng.uniform(0.15, 0.19),
               rng.uniform(0.026, 0.038))
        vv, ff = jitter_sphere(rng, 3, 6, 0.30)
        vv, ff = xform_geo((vv, ff),
                           loc=(rng.uniform(-0.03, 0.03), rng.uniform(-0.03, 0.03),
                                0.010),
                           scale=rad, rz=rng.uniform(0.0, TAU))
        mesh.add(mats["stone"], vv, ff, shade=1.16)
    # 柴：两层交叉（下 2 根、上 2 根）
    logs = ((0.30, 0.058, 0.60, 0.026), (1.42, 0.054, 0.56, 0.024),
            (-0.62, 0.118, 0.48, 0.022), (2.55, 0.112, 0.44, 0.020))
    for k, (ang, zc, ln, rr) in enumerate(logs):
        ax = Vector((math.cos(ang), math.sin(ang), 0.0))
        off = Vector((-math.sin(ang), math.cos(ang), 0.0)) * rng.uniform(-0.05, 0.05)
        p0 = Vector((0.0, 0.0, zc)) - ax * (ln * 0.5) + off
        p1 = Vector((0.0, 0.0, zc)) + ax * (ln * 0.5) + off
        vv, ff = limb(p0, p1, rr, rr * 0.78, sides=5, bend=0.010,
                      bend_ref=(0.0, 0.0, 1.0), n=3, wob=0.10, rng=rng)
        mesh.add(mats["wood"], vv, ff, shade=0.80 + 0.10 * k)
        for sgn in (-1.0, 1.0):
            e0 = (p0 if sgn < 0 else p1)
            e1 = e0 + ax * (sgn * ln * 0.16)
            vv, ff = limb(e0, e1, rr * 0.80, rr * 0.70, sides=5, n=1,
                          wob=0.10, rng=rng, caps=True)
            mesh.add(mats["outline"], vv, ff, shade=0.85)
            for q in range(2):
                aq = rng.uniform(0.0, TAU)
                c = e0 + ax * (sgn * rng.uniform(0.02, 0.10))
                c = c + Vector((math.cos(aq), math.sin(aq), 0.0)) * (rr * 0.42)
                vv, ff = xform_geo(_SPHERE, loc=tuple(c),
                                   scale=(0.006, 0.006, rng.uniform(0.012, 0.022)))
                mesh.add(mats["ember"], vv, ff)
    # 火舌：6 片矮小的火苗（不做一个冲天大三角）
    tongues = ((0.050, 0.20, 1.20, 0.00), (0.040, 0.15, 3.00, 0.02),
               (0.034, 0.12, 4.80, -0.02), (0.030, 0.17, 0.60, 0.03),
               (0.026, 0.10, 2.20, -0.01))
    for k, (rr, hh, a, dy) in enumerate(tongues):
        vv, ff = xform_geo(_CONE,
                           loc=(math.cos(a) * 0.055 + dy, math.sin(a) * 0.048,
                                0.035),
                           scale=(rr, rr * 0.9, hh),
                           rz=rng.uniform(0.0, TAU),
                           tilt=rng.uniform(-0.14, 0.14))
        mesh.add(mats["fire"], vv, ff, shade=0.96 + 0.05 * k)
    vv, ff = xform_geo(_CONE, loc=(0.0, 0.0, 0.030), scale=(0.062, 0.056, 0.135),
                       rz=rng.uniform(0.0, TAU))
    mesh.add(mats["fire_core"], vv, ff)
    # 斜插烤架棍（3 根，一根带焦头）
    for k, a in enumerate((0.55, 2.10, 4.35)):
        rr = 0.40
        p0 = Vector((math.cos(a) * rr, math.sin(a) * rr, 0.040))
        p1 = Vector((math.cos(a) * 0.05, math.sin(a) * 0.05, 0.230))
        vv, ff = limb(p0, p1, 0.0085, 0.0065, sides=4,
                      bend=0.006, bend_ref=(0.0, 0.0, 1.0), n=3, rng=rng,
                      wob=0.10, caps=True)
        mesh.add(mats["wood"], vv, ff, shade=1.02)
        if k == 0:
            vv, ff = limb(p1, p1 + (p1 - p0).normalized() * 0.06,
                          0.0068, 0.0050, sides=4, n=1, rng=rng)
            mesh.add(mats["outline"], vv, ff)


# ---------------------------------------------------------------- 编篱（单段）

def build_fence(rng, mats, mesh):
    """编篱（单段 2.2m）：3 主桩 + 4 细编桩（桩距 0.367m，编织 7 根竖桩）
    + 4 道水平柔条真实穿越 + 端头绕桩折回并绑扎 + 桩脚埋深与压石 + 整段 2~3cm 挠度。

    柔条在每根桩前/后交替、先贴桩再斜穿（hug_step），两端 200° 圆弧绕过端桩。
    """
    L = 2.2
    bow = rng.uniform(0.024, 0.034) * rng.choice((-1.0, 1.0))
    O = Vector((-L * 0.5, 0.0, 0.0))
    axA = Vector((1.0, 0.0, 0.0))
    axB = Vector((0.0, 0.0, 1.0))
    axC = Vector((0.0, 1.0, 0.0))
    bury = 0.15
    # 7 根竖桩（距离 0.367m）：3 根主桩略高、4 根细编桩桩头顶出编织面
    stakes = ((0.000, 0.050, 1.10, "post"),
              (0.367, 0.024, 1.17, "withe"),
              (0.733, 0.023, 1.15, "withe"),
              (1.100, 0.053, 1.24, "post"),
              (1.467, 0.023, 1.16, "withe"),
              (1.833, 0.024, 1.18, "withe"),
              (2.200, 0.049, 1.12, "post"))
    rods = ((0.22, 0.017), (0.46, 0.017), (0.70, 0.016), (0.96, 0.016))
    for (s, rr, hh, kind) in stakes:
        off = wall_off(s, 0.0, L, bow)
        base = O + axA * s + axC * off + axB * (-bury)
        top = (O + axA * (s + rng.uniform(-0.014, 0.014))
               + axC * (off + rng.uniform(-0.012, 0.012)) + axB * hh)
        vv, ff = limb(base, top, rr * 1.06, rr * 0.90, sides=6,
                      bend=rng.uniform(0.008, 0.018), bend_ref=axC, n=4,
                      wob=0.11, taper_wob=0.07, rng=rng, caps=False)
        put(mesh, mats["wood"], (vv, ff), 0.84 + rng.uniform(0.0, 0.07))
        tg = (top - base).normalized()
        vv, ff = cut_cap(top, tg, rr * 0.90, sides=6,
                         slope=0.55 if kind == "post" else 0.90,
                         bevel=0.014 if kind == "post" else 0.008)
        put(mesh, mats["wood2"] if kind == "post" else mats["wood"],
            (vv, ff), 1.08)
    # 4 道水平柔条：真实穿越（先贴桩再斜穿，前后交替）
    cross_pos = [s for (s, _r, _h, _k) in stakes]
    amps = [rr + 0.018 + 0.012 for (_s, rr, _h, _k) in stakes]
    for k, (z, rr) in enumerate(rods):
        sh = 1.00 + 0.16 * z + rng.uniform(-0.02, 0.02)
        weave(rng, mats["wood2"], mesh, O, axA, axB, axC, cross_pos, amps, z,
              (0.0, L), rr, bow=bow, bow_span=(0.0, L), fold_a=0.15,
              fold_b=0.15, sides=4, shade=sh, per_span=4, k_shift=k)
    # 接头绑扎：每根主桩 × 每道柔条 = 12 道（绕「桩+柔条」整束）
    for (s, rr, _h, kind) in stakes:
        if kind != "post":
            continue
        off = wall_off(s, 0.0, L, bow)
        i_amp = cross_pos.index(s)
        for (z, rrod) in rods:
            p = Vector((O.x + s, off, z))
            vv, ff = wrap(p, axB, rr + 0.014, amps[i_amp] + rrod + 0.012,
                          turns=2.6, span=0.050, tube_r=0.0095, sides=4)
            put(mesh, mats["bind"], (vv, ff), 1.0 + rng.uniform(0.0, 0.07))
    # 压石：每根主桩脚下一块
    for (s, rr, _h, kind) in stakes:
        if kind != "post":
            continue
        off = wall_off(s, 0.0, L, bow)
        stone_at(rng, mats, mesh,
                 (O.x + s + rng.uniform(-0.02, 0.02),
                  off + rng.uniform(-0.09, 0.09), 0.032),
                 (rng.uniform(0.105, 0.125), rng.uniform(0.080, 0.100),
                  rng.uniform(0.045, 0.058)),
                 shade=1.02 + rng.uniform(0.0, 0.14))


# ---------------------------------------------------------------- 转角编篱

def build_fence_corner(rng, mats, mesh):
    """转角编篱：两段 1.4m 编织墙 90° 相接；转角是 3 桩捆成的一束（3 道绑扎），
    外角一根 45° 斜撑落在 1.0m 处（脚上有压石）。"""
    L = 1.4
    bury = 0.15
    bundle = ((-0.034, 0.032, 1.34, 0.044),
              (0.040, 0.010, 1.42, 0.041),
              (-0.002, -0.034, 1.28, 0.038))
    for (dx, dy, hh, rr) in bundle:
        base = Vector((dx, dy, -bury))
        top = Vector((dx + rng.uniform(-0.012, 0.012),
                      dy + rng.uniform(-0.012, 0.012), hh))
        vv, ff = limb(base, top, rr * 1.05, rr * 0.90, sides=6,
                      bend=rng.uniform(0.006, 0.014), bend_ref=(0.0, 1.0, 0.0),
                      n=4, wob=0.11, rng=rng, caps=False)
        put(mesh, mats["wood"], (vv, ff), 0.88 + rng.uniform(0.0, 0.06))
        tg = (top - base).normalized()
        put(mesh, mats["wood2"], cut_cap(top, tg, rr * 0.90, sides=6,
                                         slope=0.62, bevel=0.012), 1.08)
    # 3 道束绑扎
    for z in (0.32, 0.70, 1.06):
        vv, ff = wrap((0.0, 0.0, z), (0.0, 0.0, 1.0), 0.100, 0.098,
                      turns=2.7, span=0.056, tube_r=0.0100, sides=4,
                      u_ref=(0.0, 1.0, 0.0))
        put(mesh, mats["bind"], (vv, ff), 1.0 + rng.uniform(0.0, 0.06))
    # 两片墙（各 3 桩，桩距 0.47；外墙桩与束之间是编织跨）
    wall_rods = ((0.24, 0.015), (0.50, 0.015), (0.76, 0.015), (1.00, 0.014))
    for wall in ((Vector((0.0, 0.0, 0.0)), Vector((1.0, 0.0, 0.0)),
                  Vector((0.0, 1.0, 0.0))),
                 (Vector((0.0, 0.0, 0.0)), Vector((0.0, 1.0, 0.0)),
                  Vector((-1.0, 0.0, 0.0)))):
        O, axA, axC = wall
        axB = Vector((0.0, 0.0, 1.0))
        bow = rng.uniform(0.014, 0.024) * rng.choice((-1.0, 1.0))
        stakes = ((0.47, 0.044, 1.06, "post"),
                  (0.94, 0.026, 1.14, "withe"),
                  (1.40, 0.040, 1.02, "post"))
        for (s, rr, hh, kind) in stakes:
            off = wall_off(s, 0.0, L, bow)
            base = O + axA * s + axC * off + axB * (-bury)
            top = (O + axA * (s + rng.uniform(-0.012, 0.012))
                   + axC * (off + rng.uniform(-0.010, 0.010)) + axB * hh)
            vv, ff = limb(base, top, rr * 1.05, rr * 0.90, sides=6,
                          bend=rng.uniform(0.006, 0.014), bend_ref=axC, n=4,
                          wob=0.11, rng=rng, caps=False)
            put(mesh, mats["wood"], (vv, ff), 0.88 + rng.uniform(0.0, 0.07))
            tg = (top - base).normalized()
            put(mesh, mats["wood2"],
                cut_cap(top, tg, rr * 0.90, sides=6, slope=0.58, bevel=0.012),
                1.08)
        cross_pos = [s for (s, _r, _h, _k) in stakes]
        amps = [rr + 0.016 + 0.012 for (_s, rr, _h, _k) in stakes]
        for k, (z, rr) in enumerate(wall_rods):
            sh = 0.94 + 0.16 * z
            # 靠束的一端不绕桩折回（束在那里，柔条直接绑在束上）
            weave(rng, mats["wood2"], mesh, O, axA, axB, axC, cross_pos, amps,
                  z, (0.10, L), rr, bow=bow, bow_span=(0.0, L), fold_a=0.0,
                  fold_b=0.15, sides=4, shade=sh, per_span=4, k_shift=k)
            # 束处绑扎（把该道柔条也捆进束）
            vv, ff = wrap(O + axB * z, axB, 0.100, amps[0] + rr + 0.014,
                          turns=1.9, span=0.044, tube_r=0.0086, sides=4,
                          u_ref=(0.0, 1.0, 0.0))
            put(mesh, mats["bind"], (vv, ff), 0.98 + rng.uniform(0.0, 0.06))
        # 外墙桩处绑扎
        for (s, rr, _h, kind) in stakes:
            if kind != "post":
                continue
            off = wall_off(s, 0.0, L, bow)
            i_amp = cross_pos.index(s)
            for (z, rrod) in wall_rods:
                p = O + axA * s + axC * off + axB * z
                vv, ff = wrap(p, axB, rr + 0.014, amps[i_amp] + rrod + 0.012,
                              turns=2.4, span=0.048, tube_r=0.0090, sides=4)
                put(mesh, mats["bind"], (vv, ff), 1.0 + rng.uniform(0.0, 0.06))
        stone_at(rng, mats, mesh,
                 (O.x + axA.x * L + axC.x * 0.04,
                  O.y + axA.y * L + axC.y * 0.04, 0.030),
                 (0.100, 0.085, 0.048), shade=1.04)
    # 45° 斜撑：束顶 → 外角 1.0m 处
    foot = Vector((0.70, 0.70, 0.0))
    topb = Vector((0.0, 0.0, 1.00))
    vv, ff = limb(topb, foot, 0.034, 0.028, sides=6, bend=-0.018,
                  bend_ref=(0.0, 0.0, 1.0), n=4, wob=0.10, rng=rng)
    put(mesh, mats["wood"], (vv, ff), 0.94)
    put(mesh, mats["wood2"], cut_cap(foot, (topb - foot).normalized() * -1.0,
                                     0.028, sides=6, slope=0.36, bevel=0.010),
        1.06)
    vv, ff = wrap((0.0, 0.0, 0.96), (0.0, 0.0, 1.0), 0.108, 0.104,
                  turns=2.2, span=0.060, tube_r=0.0098, sides=4,
                  u_ref=(0.0, 1.0, 0.0))
    put(mesh, mats["bind"], (vv, ff), 1.0)
    vv, ff = wrap((0.10, 0.10, 0.86), (0.70, 0.70, -1.0), 0.048, 0.048,
                  turns=2.0, span=0.050, tube_r=0.0088, sides=4,
                  u_ref=(0.0, 0.0, 1.0))
    put(mesh, mats["bind"], (vv, ff), 1.0)
    stone_at(rng, mats, mesh, (0.72, 0.72, 0.030), (0.105, 0.090, 0.050),
             shade=1.02)


# ---------------------------------------------------------------- 编篱门

def _gate_leaf(rng, mats, mesh, hinge_x, seam_x, z_lo, z_hi):
    """一扇编织门扇：上下横木 + 两侧边梃 + 4 道横杆 + 7 根竖向细条真实穿越。"""
    # 边梃（铰链侧略粗，端头斜削）
    for (x, rr) in ((hinge_x, 0.031), (seam_x, 0.026)):
        vv, ff = limb((x, 0.0, z_lo - 0.030), (x, 0.0, z_hi),
                      rr, rr * 0.94, sides=5, bend=rng.uniform(0.004, 0.012),
                      bend_ref=(0.0, 1.0, 0.0), n=3, wob=0.08, rng=rng,
                      caps=False)
        put(mesh, mats["wood"], (vv, ff), 0.92)
        put(mesh, mats["wood2"], cut_cap((x, 0.0, z_hi), (0.0, 0.0, 1.0),
                                         rr * 0.94, sides=5, slope=0.45,
                                         bevel=0.010), 1.06)
    # 上下横木（贴前面板，是门扇的边框）
    for (z, rr) in ((z_hi - 0.02, 0.026), (z_lo + 0.004, 0.024)):
        vv, ff = limb((hinge_x + 0.03, -0.016, z),
                      (seam_x - 0.03, -0.016, z), rr, rr, sides=5,
                      bend=0.005, bend_ref=(0.0, 1.0, 0.0), n=3, wob=0.07,
                      rng=rng)
        put(mesh, mats["wood2"], (vv, ff), 1.02)
    # 4 道横杆（编织骨架）
    zs = (z_lo + 0.20, z_lo + 0.46, z_lo + 0.72, z_lo + 0.98)
    for z in zs:
        vv, ff = limb((min(hinge_x, seam_x) - 0.010, -0.008, z),
                      (max(hinge_x, seam_x) + 0.010, -0.008, z),
                      0.014, 0.014, sides=4, bend=0.004,
                      bend_ref=(0.0, 1.0, 0.0), n=3, wob=0.09, rng=rng)
        put(mesh, mats["wood2"], (vv, ff), 1.02)
    # 7 根竖向细条在 4 根横杆前/后穿越
    n_spl = 7
    xs = [seam_x + (hinge_x - seam_x) * ((i + 1) / (n_spl + 1))
          for i in range(n_spl)]
    amps = [0.033] * len(zs)
    for k, x in enumerate(xs):
        weave(rng, mats["wood2"], mesh, Vector((0.0, 0.0, 0.0)),
              Vector((0.0, 0.0, 1.0)), Vector((1.0, 0.0, 0.0)),
              Vector((0.0, 1.0, 0.0)), list(zs), amps, x,
              (z_lo + 0.02, z_hi - 0.02), 0.0115, bow=0.0, fold_a=0.0,
              fold_b=0.0, sides=4, shade=0.98 + 0.04 * (k % 2), per_span=3,
              k_shift=k)
    # 边梃处绑扎（每扇 4 处 × 2 侧）
    for z in zs:
        for x in (hinge_x, seam_x):
            rr = 0.033 if x == hinge_x else 0.028
            vv, ff = wrap((x, 0.0, z), (0.0, 0.0, 1.0), rr, rr,
                          turns=2.2, span=0.042, tube_r=0.0072, sides=4)
            put(mesh, mats["bind"], (vv, ff), 0.98 + rng.uniform(0.0, 0.07))


def build_fence_gate(rng, mats, mesh):
    """编篱门：两根加粗门柱（绑扎环 + 斜削杆头）+ 两扇 1.05×1.2 编织门扇
    + 绳圈铰链（每侧 5 圈水平绳环，把门扇边梃与门柱一起捆住）+ 横插木棍门闩。"""
    bury = 0.15
    posts = ((1.10, 1.54), (-1.10, 1.50))
    for (x, hh) in posts:
        base = Vector((x, 0.0, -bury))
        top = Vector((x + rng.uniform(-0.010, 0.010),
                      rng.uniform(-0.008, 0.008), hh))
        vv, ff = limb(base, top, 0.062, 0.053, sides=7,
                      bend=rng.uniform(0.008, 0.016), bend_ref=(0.0, 1.0, 0.0),
                      n=4, wob=0.09, taper_wob=0.07, rng=rng, caps=False)
        put(mesh, mats["wood"], (vv, ff), 0.88)
        put(mesh, mats["wood2"], cut_cap(top, (0.0, 0.0, 1.0), 0.053,
                                        sides=7, slope=0.50, bevel=0.014), 1.08)
        for z in (0.34, 0.74, 1.12):
            vv, ff = wrap((x, 0.0, z), (0.0, 0.0, 1.0), 0.064, 0.064,
                          turns=2.6, span=0.050, tube_r=0.0098, sides=4)
            put(mesh, mats["bind"], (vv, ff), 1.0 + rng.uniform(0.0, 0.06))
        stone_at(rng, mats, mesh, (x + rng.uniform(-0.02, 0.02), 0.06, 0.030),
                 (0.105, 0.085, 0.050), shade=1.02)
    z_lo, z_hi = 0.055, 1.20
    _gate_leaf(rng, mats, mesh, 1.005, -0.008, z_lo, z_hi)
    _gate_leaf(rng, mats, mesh, -1.005, 0.008, z_lo, z_hi)
    # 绳圈铰链：5 圈水平绳环，同时套住门柱(=1.10)与门扇边梃(=1.005)
    for sgn in (1.0, -1.0):
        for k in range(5):
            z = 0.845 + k * 0.038
            vv, ff = ring_torus((sgn * 1.054, -0.004, z), (0.132, 0.070),
                                0.0080, seg=7, sides=3,
                                normal=(0.0, 0.0, 1.0), phase=0.35 * k)
            put(mesh, mats["bind"], (vv, ff), 0.92 + 0.05 * k)
    # 门闩：横插木棍（穿过门缝，端头穿出）
    lz = 0.76
    vv, ff = limb((-0.40, -0.062, lz), (0.30, -0.058, lz + 0.012),
                  0.019, 0.016, sides=5, bend=0.006,
                  bend_ref=(0.0, 1.0, 0.0), n=3, wob=0.10, rng=rng)
    put(mesh, mats["wood"], (vv, ff), 1.04)
    put(mesh, mats["wood2"], cut_cap((0.30, -0.058, lz + 0.012),
                                     (0.70, 0.003, 0.012), 0.016, sides=5,
                                     slope=0.30, bevel=0.008), 1.06)
    for x in (0.17, -0.14):
        vv, ff = wrap((x, -0.060, lz), (1.0, 0.0, 0.0), 0.027, 0.027,
                      turns=2.4, span=0.042, tube_r=0.0070, sides=4)
        put(mesh, mats["bind"], (vv, ff), 1.0)

# ---------------------------------------------------------------- 层叠面具柱

def _mask(rng, mats, mesh, z0, z1, wid, shade=1.0):
    """一段面具：颅骨柱 + 外挂式面盘（比颅骨更宽，剪影上有台阶）
    + 眉脊（前伸压出阴影）+ 深色眼窝 + 大前伸鼻 + 深色嘴槽 + 下颌板 + 外翻颧骨板
    + 层叠唇环。

    旧版把五官埋在颅骨内部（前表面 y≈-0.23，眼窝却在 y≈-0.10），只看到
    "光滑柱子上贴几个瘤"。现在脸是一块独立的宽板，五官全部在板前面之外。
    """
    h = z1 - z0
    zc = (z0 + z1) * 0.5
    R = wid * 0.50
    fy = -R * 0.86                     # 颅骨前表面
    fp = fy - 0.050                    # 面盘前面
    # 颅骨柱
    vv, ff = limb((0.0, 0.010, z0), (0.012, -0.010, z1), R, R * 0.94, sides=8,
                  bend=0.012, bend_ref=(0.0, 1.0, 0.0), n=3, wob=0.08, rng=rng,
                  caps=True, flat=0.86)
    put(mesh, mats["wood"], (vv, ff), shade * 0.94)
    # 面盘：比颅骨更宽的厚板（外挂面具）
    vv, ff = box_at((0.0, fy + 0.045, zc), (wid * 0.88, 0.150, h * 0.70),
                    rz=rng.uniform(-0.02, 0.02), tilt=0.045)
    put(mesh, mats["wood2"], (vv, ff), shade * 1.03)
    # 眉脊：横过面盘上沿、前伸 0.11，把眼窝压进阴影
    vv, ff = box_at((0.0, fy - 0.095, zc + h * 0.255),
                    (wid * 0.96, 0.220, h * 0.130),
                    rz=rng.uniform(-0.03, 0.03), tilt=0.10)
    put(mesh, mats["wood"], (vv, ff), shade * 0.74)
    # 眼窝：深色内凹面（贴在面盘前面）+ 骨色上下眼睑条
    for sx in (-1.0, 1.0):
        ex = sx * wid * 0.215
        vv, ff = box_at((ex, fp - 0.010, zc + h * 0.085),
                        (wid * 0.255, 0.026, h * 0.140))
        put(mesh, mats["paint"], (vv, ff), 0.22)
        vv, ff = box_at((ex, fp - 0.008, zc + h * 0.180),
                        (wid * 0.290, 0.030, 0.022),
                        rz=sx * rng.uniform(0.02, 0.10))
        put(mesh, mats["bone"], (vv, ff), 1.15)
        vv, ff = box_at((ex, fp - 0.004, zc - h * 0.010),
                        (wid * 0.245, 0.026, 0.018),
                        rz=-sx * rng.uniform(0.02, 0.08))
        put(mesh, mats["bone"], (vv, ff), 1.08)
    # 鼻：大楔块，前伸到面盘前 0.22m（侧面剪影靠它）
    vv, ff = box_at((0.0, fy - 0.190, zc - h * 0.010),
                    (wid * 0.210, 0.280, h * 0.390),
                    rz=rng.uniform(-0.03, 0.03), tilt=-0.07)
    put(mesh, mats["wood2"], (vv, ff), shade * 1.07)
    # 鼻梁骨脊
    vv, ff = box_at((0.0, fy - 0.205, zc + h * 0.190),
                    (wid * 0.090, 0.300, h * 0.090), tilt=0.20)
    put(mesh, mats["bone"], (vv, ff), 1.04)
    # 鼻孔
    for sx in (-1.0, 1.0):
        vv, ff = box_at((sx * wid * 0.060, fy - 0.330, zc - h * 0.150),
                        (wid * 0.058, 0.022, h * 0.042))
        put(mesh, mats["paint"], (vv, ff), 0.40)
    # 嘴：鼻下的深色横槽
    vv, ff = box_at((0.0, fp - 0.012, zc - h * 0.250),
                    (wid * 0.330, 0.030, h * 0.046),
                    rz=rng.uniform(-0.03, 0.03))
    put(mesh, mats["paint"], (vv, ff), 0.28)
    # 下颌板
    vv, ff = box_at((0.0, fy - 0.020, zc - h * 0.350),
                    (wid * 0.560, 0.150, h * 0.105),
                    rz=rng.uniform(-0.04, 0.04), tilt=rng.uniform(-0.06, 0.06))
    put(mesh, mats["wood"], (vv, ff), shade * 0.90)
    # 外翻颧骨板（从面盘两侧翻出去，撑宽剪影）
    for sx in (-1.0, 1.0):
        vv, ff = limb((sx * wid * 0.48, fy - 0.020, zc - h * 0.060),
                      (sx * wid * 0.76, fy + 0.070, zc + h * 0.050),
                      wid * 0.105, wid * 0.048, sides=4, bend=0.016,
                      bend_ref=(0.0, 0.0, 1.0), n=3, wob=0.12, rng=rng,
                      flat=0.30)
        put(mesh, mats["wood2"], (vv, ff), shade * 1.00)
    # 层叠唇环：每段底部一圈更宽的木环（段与段之间才读得出"层叠"）
    angs = [TAU * i / 9 for i in range(9)]
    wavy_ring(rng, mats["wood2"], mesh, (0.0, 0.0, z0 + 0.028), wid * 0.560,
              angs, 0.018, 0.022, sides=4, shade=shade * 1.07,
              k_shift=int(round(z0 * 7)), per=2)


def build_totem(rng, mats, mesh):
    """层叠面具柱：总高 3.0m；3 段层叠面具（面盘/口鼻/眼窝/颧骨/唇环）
    + 段间绑扎与环状颈饰 + 两侧展开的羽状翼板 + 顶部骨角尖饰。"""
    segs = ((0.22, 1.00, 0.56), (1.03, 1.82, 0.60), (1.85, 2.62, 0.52))
    # 柱身（比面具细，让三段面具的台阶清楚）
    vv, ff = limb((0.0, 0.0, -0.15), (0.0, 0.0, 2.62), 0.132, 0.108,
                  sides=7, bend=0.020, bend_ref=(0.0, 1.0, 0.0), n=4,
                  wob=0.09, rng=rng, caps=False)
    put(mesh, mats["wood"], (vv, ff), 0.88)
    for k, (z0, z1, wid) in enumerate(segs):
        _mask(rng, mats, mesh, z0, z1, wid, shade=0.96 + 0.035 * k)
        if k > 0:
            zb = z0 - 0.014
            vv, ff = wrap((0.0, 0.0, zb), (0.0, 0.0, 1.0), 0.180, 0.180,
                          turns=2.4, span=0.070, tube_r=0.0100, sides=4)
            put(mesh, mats["bind"], (vv, ff), 1.0)
            ang = [TAU * i / 9 for i in range(9)]
            wavy_ring(rng, mats["wood2"], mesh, (0.0, 0.0, zb - 0.052),
                      0.262, ang, 0.020, 0.018, sides=4,
                      shade=1.05, k_shift=k, per=2)
            ang2 = [TAU * i / 9 + 0.17 for i in range(9)]
            wavy_ring(rng, mats["bind"], mesh, (0.0, 0.0, zb + 0.030),
                      0.266, ang2, 0.015, 0.013, sides=3,
                      shade=0.98, k_shift=k + 1, per=2)
    # 顶部：绑扎 + 骨环 + 骨/角尖饰（0.35m）
    vv, ff = wrap((0.0, 0.0, 2.590), (0.0, 0.0, 1.0), 0.126, 0.126,
                  turns=2.6, span=0.066, tube_r=0.0092, sides=4)
    put(mesh, mats["bind"], (vv, ff), 1.0)
    vv, ff = ring_torus((0.0, 0.0, 2.648), 0.112, 0.014, seg=7, sides=3)
    put(mesh, mats["bone"], (vv, ff), 1.02)
    vv, ff = limb((0.0, 0.005, 2.640), (0.030, -0.022, 2.992), 0.055, 0.006,
                  sides=5, bend=0.034, bend_ref=(0.0, 1.0, 0.0), n=4,
                  wob=0.10, rng=rng)
    put(mesh, mats["bone"], (vv, ff), 1.06)
    # 两侧展开的翼板：每侧 4 片羽状分叉（扁长羽板，顶端分叉）
    for sx in (-1.0, 1.0):
        for k, (ln, ang) in enumerate(((0.62, 0.10), (0.56, 0.46),
                                       (0.46, 0.80), (0.34, 1.10))):
            base = Vector((sx * 0.185, 0.045 + 0.018 * k, 2.06 + 0.062 * k))
            tip = base + Vector((sx * math.cos(ang) * ln * 0.92, 0.22 * ln * 0.75,
                                 math.sin(ang) * ln * 1.55))
            vv, ff = limb(base, tip, 0.125, 0.030, sides=4, bend=0.020,
                          bend_ref=(0.0, 1.0, 0.0), n=4, wob=0.13, rng=rng,
                          flat=0.20)
            put(mesh, mats["feather"], (vv, ff), 0.96 + 0.05 * k)
            vv, ff = wrap(base, (sx * 1.0, 0.0, 0.0), 0.058, 0.058,
                          turns=1.8, span=0.046, tube_r=0.0066, sides=3,
                          u_ref=(0.0, 0.0, 1.0))
            put(mesh, mats["bind"], (vv, ff), 1.0)
    # 底部压石
    for a in (0.6, 2.7, 4.9):
        stone_at(rng, mats, mesh,
                 (math.cos(a) * 0.20, math.sin(a) * 0.20, 0.032),
                 (0.098, 0.082, 0.046), shade=0.94)


# ---------------------------------------------------------------- 晾架（A 形弯杆 + 褶皱蒙皮）

def build_dryrack(rng, mats, mesh):
    """A 形弯杆架：两根弯杆在近顶部交叉 + 一根横梁 + 4 道绑扎，
    横梁上挂 2 片带正弦褶的蒙皮（褶幅 3~5cm、波长约 0.12m、下摆中点下垂 4cm）。"""
    for sgn in (-1.0, 1.0):
        foot = Vector((rng.uniform(-0.05, 0.05), sgn * 0.60, 0.0))
        top = Vector((rng.uniform(-0.04, 0.04), -sgn * 0.10, 1.74))
        vv, ff = limb(foot, top, 0.044, 0.031, sides=6,
                      bend=rng.uniform(0.020, 0.034), bend_ref=(0.0, 1.0, 0.0),
                      n=4, wob=0.09, taper_wob=0.07, rng=rng)
        put(mesh, mats["wood"], (vv, ff), 0.97)
        put(mesh, mats["wood2"],
            cut_cap(top, (top - foot).normalized(), 0.031, sides=6,
                    slope=0.50, bevel=0.012), 1.04)
        stone_at(rng, mats, mesh,
                 (foot.x + rng.uniform(-0.03, 0.03), foot.y + sgn * 0.03, 0.030),
                 (0.090, 0.075, 0.042), shade=0.94)
    # 横梁（沿 X）
    vv, ff = limb((-0.80, 0.0, 1.545), (0.80, 0.0, 1.545), 0.038, 0.031,
                  sides=5, bend=0.018, bend_ref=(0.0, 1.0, 0.0), n=4,
                  wob=0.08, rng=rng)
    put(mesh, mats["wood2"], (vv, ff), 1.02)
    for x in (-0.78, 0.78):
        put(mesh, mats["wood"],
            cut_cap((x, 0.0, 1.545), (-1.0 if x > 0 else 1.0, 0.0, 0.0),
                    0.031, sides=5, slope=0.40, bevel=0.010), 1.0)
    # 4 道绑扎：交叉束 1 + 横梁 2 + 杆头 1
    vv, ff = wrap((0.0, 0.0, 1.505), (0.0, 0.0, 1.0), 0.112, 0.098,
                  turns=2.6, span=0.075, tube_r=0.0090, sides=4)
    put(mesh, mats["bind"], (vv, ff), 1.0)
    for x in (-0.56, 0.56):
        vv, ff = wrap((x, 0.0, 1.545), (1.0, 0.0, 0.0), 0.044, 0.044,
                      turns=2.4, span=0.048, tube_r=0.0078, sides=4,
                      u_ref=(0.0, 0.0, 1.0))
        put(mesh, mats["bind"], (vv, ff), 1.0)
    vv, ff = wrap((0.0, -0.075, 1.66), (0.0, 0.0, 1.0), 0.068, 0.068,
                  turns=2.4, span=0.052, tube_r=0.0080, sides=4)
    put(mesh, mats["bind"], (vv, ff), 1.0)
    # 2 片褶皱蒙皮（每片 6 道正弦褶、波长约 0.105m、下摆中点下垂 4cm）
    drape_sheet(rng, mesh, mats["hide"], -0.72, 0.020, 1.540, 0.64, 1.00,
                ncol=30, nrow=4, jag=0.03, fold=0.016, thick=0.005,
                waves=6, amp=0.036, hem=0.040, phase=0.6, shade=0.98)
    drape_sheet(rng, mesh, mats["hide"], 0.04, 0.014, 1.545, 0.66, 1.06,
                ncol=30, nrow=4, jag=0.03, fold=0.020, thick=0.005,
                waves=6, amp=0.042, hem=0.040, phase=2.1, shade=1.04)


# ---------------------------------------------------------------- 编织搁板（水平柔条成面）

def _lattice_rod(a0, a1, b, offs, b_axis, sub=2, r=0.011, shade=1.0):
    """在 (a, b) 平面内、沿 b_axis 提起 offs 的编织杆（offs 交替 ±）。"""
    pts, rad = [], []
    n = len(offs)
    for k in range(n):
        t = k / (n - 1)
        pts.append(a0 + (a1 - a0) * t + b_axis * b + Vector((0.0, 0.0, offs[k])))
        rad.append(r)
        if k < n - 1:
            t2 = (k + 1) / (n - 1)
            for q in range(1, sub):
                tt = t + (t2 - t) * q / sub
                e = q / sub
                ec = e * e * (3.0 - 2.0 * e)
                zz = offs[k] + (offs[k + 1] - offs[k]) * ec
                pts.append(a0 + (a1 - a0) * tt + b_axis * b
                           + Vector((0.0, 0.0, zz)))
                rad.append(r)
    return tube_var(pts, rad, sides=3, caps=True)


def wattle_mat(rng, mats, mesh, x0, x1, y0, y1, z, nx=5, ny=4, r=0.011,
               amp=0.013, mat=None, shade=1.0):
    """水平编织面：一个方向的柔条从另一个方向的柔条前/后交替穿过。"""
    if mat is None:
        mat = mats["wood2"]
    xs = [x0 + (x1 - x0) * (i + 0.5) / nx for i in range(nx)]
    ys = [y0 + (y1 - y0) * (i + 0.5) / ny for i in range(ny)]
    for i, y in enumerate(ys):
        offs = [amp if (k + i) % 2 == 0 else -amp for k in range(nx)]
        vv, ff = _lattice_rod(Vector((xs[0] - 0.022, y, z)),
                              Vector((xs[-1] + 0.022, y, z)),
                              0.0, offs, Vector((0.0, 0.0, 1.0)),
                              sub=2, r=r)
        mesh.add(mat, vv, ff, shade=shade * (0.98 + 0.05 * (i % 2)))
    for i, x in enumerate(xs):
        offs = [amp if (k + i + 1) % 2 == 0 else -amp for k in range(ny)]
        vv, ff = _lattice_rod(Vector((x, ys[0] - 0.022, z)),
                              Vector((x, ys[-1] + 0.022, z)),
                              0.0, offs, Vector((1.0, 0.0, 0.0)),
                              sub=2, r=r)
        mesh.add(mat, vv, ff, shade=shade * (0.96 + 0.05 * (i % 2)))


def build_rack(rng, mats, mesh):
    """置物架：3 根立柱 + 2 层水平编织搁板（密集柔条成面）+ 层间斜撑。"""
    posts = ((-0.60, 0.28, 1.95), (0.60, 0.28, 1.95), (0.0, -0.36, 1.72))
    for (x, y, hh) in posts:
        base = Vector((x, y, -0.15))
        top = Vector((x + rng.uniform(-0.012, 0.012),
                      y + rng.uniform(-0.012, 0.012), hh))
        vv, ff = limb(base, top, 0.046, 0.034, sides=6,
                      bend=rng.uniform(0.010, 0.020), bend_ref=(0.0, 1.0, 0.0),
                      n=4, wob=0.10, taper_wob=0.07, rng=rng, caps=False)
        put(mesh, mats["wood"], (vv, ff), 0.96)
        put(mesh, mats["wood2"],
            cut_cap(top, (top - base).normalized(), 0.034, sides=6,
                    slope=0.52, bevel=0.012), 1.04)
        stone_at(rng, mats, mesh, (x + rng.uniform(-0.02, 0.02), y, 0.030),
                 (0.085, 0.070, 0.040), shade=0.94)
    shelves = ((0.66, 0.00), (1.34, 0.06))
    for (z, inset) in shelves:
        hw, hd = 0.66 - inset, 0.42 - inset
        for (py, _ax) in ((hd, 'x'), (-hd, 'x')):
            vv, ff = limb((-hw, py, z), (hw, py, z), 0.022, 0.020, sides=4,
                          bend=0.008, bend_ref=(0.0, 0.0, 1.0), n=3, wob=0.08,
                          rng=rng)
            put(mesh, mats["wood"], (vv, ff), 1.0)
        for (px, _ay) in ((hw, 'y'), (-hw, 'y')):
            vv, ff = limb((px, -hd, z), (px, hd, z), 0.022, 0.020, sides=4,
                          bend=0.008, bend_ref=(0.0, 0.0, 1.0), n=3, wob=0.08,
                          rng=rng)
            put(mesh, mats["wood"], (vv, ff), 1.0)
        wattle_mat(rng, mats, mesh, -hw + 0.03, hw - 0.03, -hd + 0.03,
                   hd - 0.03, z - 0.005, nx=8, ny=4, r=0.014, amp=0.015,
                   shade=1.0)
        for sx in (-1.0, 1.0):
            for sy in (-1.0, 1.0):
                vv, ff = wrap((sx * hw, sy * hd, z), (0.0, 0.0, 1.0),
                              0.030, 0.030, turns=2.0, span=0.048,
                              tube_r=0.0072, sides=4)
                put(mesh, mats["bind"], (vv, ff), 1.0)
    # 层间斜撑：从下层梁跨到上层梁（贴着两根侧柱之间，不再是悬空短棍）
    for sy in (-1.0, 1.0):
        hd = 0.42 - 0.06
        vv, ff = limb((-0.56, sy * hd, 0.70), (0.52, sy * hd, 1.30),
                      0.022, 0.019, sides=4, bend=0.012,
                      bend_ref=(0.0, 0.0, 1.0), n=3, wob=0.09, rng=rng)
        put(mesh, mats["wood2"], (vv, ff), 1.02)
        for (px, pz) in ((-0.56, 0.70), (0.52, 1.30)):
            vv, ff = wrap((px, sy * hd, pz), (0.0, 1.0, 0.0), 0.030, 0.030,
                          turns=1.8, span=0.040, tube_r=0.0066, sides=4)
            put(mesh, mats["bind"], (vv, ff), 1.0)


# ---------------------------------------------------------------- 栈桥

def build_bridge(rng, mats, mesh):
    """栈桥：9 块横板（板缝 2.4cm + 1.5% 起拱）+ 两侧半圆纵梁（在板下）
    + 两端桥台 + 4 根扶手立柱（带绑扎）。"""
    half = 1.30
    W = 0.92
    n_pl = 9
    gap = 0.024
    step = 2.0 * half / n_pl
    plen = step - gap
    rise = 0.045
    for k in range(n_pl):
        t = (k + 0.5) / n_pl
        x = -half + step * (k + 0.5)
        zt = 0.285 + rise * math.sin(math.pi * t)
        slope = -rise * math.pi * math.cos(math.pi * t) / half
        vv, ff = box_at((x, rng.uniform(-0.008, 0.008), zt - 0.021),
                        (plen, W + rng.uniform(-0.024, 0.016),
                         rng.uniform(0.038, 0.044)),
                        rz=rng.uniform(-0.014, 0.014),
                        tilt=-math.atan(slope) * 0.60, tlt_axis='Y')
        put(mesh, mats["wood"], (vv, ff), 0.94 + 0.05 * (k % 3))
    # 两侧半圆纵梁（在板下，两段折线做出起拱）
    for sy in (-1.0, 1.0):
        for (xa, za, xb, zb) in ((-half, 0.238, 0.0, 0.283),
                                 (0.0, 0.283, half, 0.238)):
            vv, ff = half_log((xa, sy * (W * 0.5 - 0.02), za),
                              (xb, sy * (W * 0.5 - 0.02), zb),
                              0.082, 0.078, n=4, narc=5, up=(0.0, 0.0, 1.0))
            put(mesh, mats["wood2"], (vv, ff), 0.76)
    # 两端桥台：两排石 + 横枕木（压在石上、托住板端）
    for sx in (-1.0, 1.0):
        for k in range(4):
            stone_at(rng, mats, mesh,
                     (sx * (half + 0.075 + 0.05 * (k % 2)),
                      (-0.30 if k < 2 else 0.30) + rng.uniform(-0.06, 0.06),
                      0.045 + 0.012 * (k // 2)),
                     (rng.uniform(0.095, 0.125), rng.uniform(0.085, 0.115),
                      rng.uniform(0.042, 0.058)),
                     shade=0.92 + rng.uniform(0.0, 0.10))
        vv, ff = limb((sx * (half + 0.010), -0.50, 0.196),
                      (sx * (half + 0.010), 0.50, 0.196), 0.052, 0.048,
                      sides=5, bend=0.010, bend_ref=(0.0, 0.0, 1.0), n=3,
                      wob=0.09, rng=rng)
        put(mesh, mats["wood"], (vv, ff), 0.95)
    # 4 根扶手立柱 + 2 根扶手 + 绑扎
    for sx in (-1.0, 1.0):
        for sy in (-1.0, 1.0):
            px = sx * (half - 0.30)
            py = sy * (W * 0.5 - 0.02)
            vv, ff = limb((px, py, 0.250), (px + rng.uniform(-0.010, 0.010),
                                            py + rng.uniform(-0.010, 0.010),
                                            1.030),
                          0.032, 0.026, sides=5,
                          bend=rng.uniform(0.008, 0.018),
                          bend_ref=(1.0, 0.0, 0.0), n=3, wob=0.10, rng=rng)
            put(mesh, mats["wood"], (vv, ff), 1.0)
            vv, ff = wrap((px, py, 0.300), (0.0, 0.0, 1.0), 0.038, 0.038,
                          turns=2.1, span=0.046, tube_r=0.0072, sides=4)
            put(mesh, mats["bind"], (vv, ff), 1.0)
            vv, ff = wrap((px, py, 0.960), (0.0, 0.0, 1.0), 0.032, 0.032,
                          turns=1.9, span=0.042, tube_r=0.0064, sides=4)
            put(mesh, mats["bind"], (vv, ff), 1.0)
    for sy in (-1.0, 1.0):
        vv, ff = limb((-1.05, sy * (W * 0.5 - 0.02), 0.995),
                      (1.05, sy * (W * 0.5 - 0.02), 0.995), 0.026, 0.022,
                      sides=4, bend=0.030, bend_ref=(0.0, 0.0, 1.0), n=4,
                      wob=0.08, rng=rng)
        put(mesh, mats["wood2"], (vv, ff), 1.02)


# ---------------------------------------------------------------- 三脚架吊架

def build_grill(rng, mats, mesh):
    """三脚架吊架：3 根弯杆三角架 + 顶部绑扎 + 吊绳 + 编织吊篮。"""
    cord = mats.get("bind") or mats.get("bone") or mats["wood2"]  # 该变体无 bind
    apex = Vector((0.0, 0.0, 1.26))
    for k, a in enumerate((0.55, 2.62, 4.66)):
        foot = Vector((math.cos(a) * 0.44, math.sin(a) * 0.44, 0.0))
        vv, ff = limb(foot, apex + Vector((0.0, 0.0, 0.02)), 0.030, 0.019,
                      sides=5, bend=0.026,
                      bend_ref=(math.cos(a), math.sin(a), 0.0), n=4,
                      wob=0.10, rng=rng)
        put(mesh, mats["wood"], (vv, ff), 0.96 + 0.02 * k)
        put(mesh, mats["wood2"],
            cut_cap(foot, (apex - foot).normalized() * -1.0, 0.019,
                    sides=5, slope=0.35, bevel=0.008), 1.02)
        stone_at(rng, mats, mesh, (foot.x, foot.y, 0.028),
                 (0.080, 0.068, 0.036), shade=0.94)
    vv, ff = wrap((0.0, 0.0, 1.195), (0.0, 0.0, 1.0), 0.062, 0.058,
                  turns=4.6, span=0.132, tube_r=0.0086, sides=4)
    put(mesh, cord, (vv, ff), 1.0)
    # 吊绳（细管）
    vv, ff = tube_path([Vector((0.0, 0.0, 1.21)), Vector((0.0, 0.0, 0.95)),
                        Vector((0.0, 0.0, 0.68))], 0.0060, 0.0055, sides=3,
                       caps=True)
    put(mesh, cord, (vv, ff), 1.0)
    # 编织吊篮：8 根竖条 + 3 道极坐标编织环 + 底
    n_st = 8
    angs = [TAU * i / n_st for i in range(n_st)]
    for a in angs:
        p0 = Vector((math.cos(a) * 0.100, math.sin(a) * 0.100, 0.300))
        p1 = Vector((math.cos(a) * 0.240, math.sin(a) * 0.240, 0.585))
        vv, ff = limb(p0, p1, 0.010, 0.009, sides=3, bend=0.008,
                      bend_ref=(math.cos(a), math.sin(a), 0.0), n=3,
                      wob=0.12, rng=rng)
        put(mesh, mats["wood"], (vv, ff), 0.98)
    for k, (z, R) in enumerate(((0.352, 0.135), (0.452, 0.185), (0.552, 0.228))):
        wavy_ring(rng, mats["wood2"], mesh, (0.0, 0.0, z), R,
                  [a + 0.06 for a in angs], 0.014, 0.0095, sides=3,
                  shade=1.02, k_shift=k, per=2)
    vv, ff = ring_torus((0.0, 0.0, 0.298), 0.100, 0.010, seg=8, sides=3)
    put(mesh, mats["wood2"], (vv, ff), 1.0)
    for ang in (0.0, math.pi * 0.5):
        vv, ff = limb((math.cos(ang) * -0.10, math.sin(ang) * -0.10, 0.296),
                      (math.cos(ang) * 0.10, math.sin(ang) * 0.10, 0.296),
                      0.009, 0.009, sides=3, n=2, wob=0.10, rng=rng)
        put(mesh, mats["wood"], (vv, ff), 0.96)
    # 提梁（3 根短绳到主绳末端）
    for a in (0.0, TAU / 3, 2.0 * TAU / 3):
        p0 = Vector((math.cos(a) * 0.240, math.sin(a) * 0.240, 0.585))
        vv, ff = tube_path([p0, Vector((math.cos(a) * 0.10, math.sin(a) * 0.10,
                                        0.665)),
                            Vector((0.0, 0.0, 0.680))],
                           0.0050, 0.0045, sides=3, caps=True)
        put(mesh, cord, (vv, ff), 1.0)


# ---------------------------------------------------------------- 独木梯

def build_ladder(rng, mats, mesh):
    """独木梯：一根带真缺口的原木（6 级、深 4.8cm、高 4cm）
    + 缺口内亮色踏板 + 顶部横绑杆。不是两根竖杆加横档。"""
    z0, z1 = 0.0, 2.30
    notch_z = [0.26 + 0.35 * i for i in range(6)]
    vv, ff = notch_log(rng, (0.0, 0.0, z0), (rng.uniform(-0.02, 0.02), 0.015, z1),
                       0.118, 0.104,
                       [(z - z0) / (z1 - z0) for z in notch_z],
                       depth=0.048, notch_h=0.040, sides=8,
                       front=(0.0, -1.0, 0.0),
                       wob=0.07, bend=0.022)
    put(mesh, mats["wood"], (vv, ff), 0.97)
    # 缺口里的踏板（亮色薄板，把"台阶"读出来）
    for z in notch_z:
        vv, ff = box_at((0.0, -0.058, z), (0.105, 0.018, 0.028),
                        rz=rng.uniform(-0.04, 0.04))
        put(mesh, mats["wood2"], (vv, ff), 1.14)
    # 顶部横绑杆（横穿原木顶端，两端穿出）
    vv, ff = limb((-0.40, -0.030, 2.262), (0.40, -0.036, 2.250), 0.026, 0.023,
                  sides=5, bend=0.010, bend_ref=(0.0, 1.0, 0.0), n=3,
                  wob=0.09, rng=rng)
    put(mesh, mats["wood2"], (vv, ff), 1.04)
    put(mesh, mats["wood2"], cut_cap((0.40, -0.036, 2.250), (1.0, -0.02, -0.02),
                                     0.023, sides=5, slope=0.35, bevel=0.008),
        1.06)
    for z in (2.215, 2.268):
        vv, ff = wrap((0.0, -0.010, z), (0.0, 0.0, 1.0), 0.125, 0.125,
                      turns=2.3, span=0.048, tube_r=0.0072, sides=4,
                      u_ref=(1.0, 0.0, 0.0))
        put(mesh, mats["bind"], (vv, ff), 1.0)
    # 原木根部绑扎（防劈）
    vv, ff = wrap((0.0, 0.0, 0.10), (0.0, 0.0, 1.0), 0.124, 0.124,
                  turns=2.4, span=0.055, tube_r=0.0078, sides=4)
    put(mesh, mats["bind"], (vv, ff), 1.0)
    stone_at(rng, mats, mesh, (0.10, 0.06, 0.030), (0.095, 0.080, 0.040),
             shade=0.93)


# ---------------------------------------------------------------- 门板

def build_door_panel(rng, mats, mesh):
    """门板：木框 + 竖向编织面 + 两片重叠蒙皮 + 绑扎 + 绳把手。"""
    hw = 0.48
    zb, zt = 0.02, 1.62
    # 竖框
    for sx in (-1.0, 1.0):
        vv, ff = limb((sx * hw, 0.0, zb), (sx * (hw - 0.010), 0.0, zt),
                      0.042, 0.034, sides=5, bend=0.008,
                      bend_ref=(0.0, 1.0, 0.0), n=4, wob=0.08, rng=rng,
                      caps=False)
        put(mesh, mats["wood"], (vv, ff), 0.97)
        put(mesh, mats["wood2"],
            cut_cap((sx * (hw - 0.010), 0.0, zt), (0.0, 0.0, 1.0), 0.034,
                    sides=5, slope=0.45, bevel=0.010), 1.04)
    # 横框（上/中/下）
    rails = (0.14, 0.82, 1.56)
    for z in rails:
        vv, ff = limb((-hw + 0.02, 0.0, z), (hw - 0.02, 0.0, z), 0.030,
                      0.028, sides=4, bend=0.006, bend_ref=(0.0, 0.0, 1.0),
                      n=3, wob=0.08, rng=rng)
        put(mesh, mats["wood"], (vv, ff), 1.0)
    # 竖向编织面：9 根细条在 3 根横框前/后穿越
    amps = [0.040] * len(rails)
    for k in range(9):
        x = -0.40 + 0.10 * k
        weave(rng, mats["wood2"], mesh, Vector((0.0, 0.0, 0.0)),
              Vector((0.0, 0.0, 1.0)), Vector((1.0, 0.0, 0.0)),
              Vector((0.0, 1.0, 0.0)), list(rails), amps, x,
              (0.10, 1.60), 0.0105, bow=0.0, fold_a=0.0, fold_b=0.0,
              sides=3, shade=0.98 + 0.03 * (k % 2), per_span=2, k_shift=k)
    # 两片重叠蒙皮
    drape_sheet(rng, mesh, mats["bind"], -0.50, -0.055, 1.42, 0.50, 0.78,
                ncol=20, nrow=3, jag=0.06, fold=0.016, thick=0.005,
                waves=3, amp=0.022, hem=0.030, phase=0.9, shade=0.80)
    drape_sheet(rng, mesh, mats["bind"], -0.05, -0.086, 1.38, 0.50, 0.70,
                ncol=20, nrow=3, jag=0.06, fold=0.020, thick=0.005,
                waves=4, amp=0.024, hem=0.030, phase=2.4, shade=0.86)
    # 绑扎：框角 4 处 + 蒙皮挂钩 2 处
    for sx in (-1.0, 1.0):
        for z in (0.16, 1.54):
            vv, ff = wrap((sx * hw, 0.0, z), (0.0, 0.0, 1.0), 0.048, 0.048,
                          turns=1.9, span=0.046, tube_r=0.0070, sides=3)
            put(mesh, mats["bind"], (vv, ff), 1.0)
    for x in (-0.28, 0.12):
        vv, ff = wrap((x, -0.045, 1.44), (1.0, 0.0, 0.0), 0.024, 0.024,
                      turns=1.6, span=0.036, tube_r=0.0058, sides=3,
                      u_ref=(0.0, 0.0, 1.0))
        put(mesh, mats["bind"], (vv, ff), 1.0)
    # 绳把手（真实小环 + 两根吊绳）
    hc = Vector((0.30, -0.115, 0.86))
    vv, ff = ring_torus(hc, (0.070, 0.058), 0.0095, seg=8, sides=3,
                        normal=(1.0, 0.0, 0.0))
    put(mesh, mats["bind"], (vv, ff), 1.0)
    for dz in (0.062, -0.062):
        vv, ff = tube_path([hc + Vector((0.0, 0.0, dz)),
                            hc + Vector((0.0, 0.040, dz * 1.5)),
                            hc + Vector((0.0, 0.070, dz * 1.8))],
                           0.0062, 0.0058, sides=3, caps=True)
        put(mesh, mats["bind"], (vv, ff), 1.0)


# ---------------------------------------------------------------- 旧接口保留

def reinforce(rng, mats, mesh, vk):
    """旧版集中补绑扎的入口。新造型的绑扎与压石已在各 builder 内就地生成
    （编织接头处、杆束处、桥柱脚处都有真实螺旋缠绕），这里不再添加任何几何。"""
    return


# ================================================================ 主流程


EMISSIVE = {"fire", "fire_core", "ember"}


def build_prop(seed, variant_key, render_path=None, export_path=None):
    v = VARIANTS[variant_key]
    t0 = time.time()
    rng = random.Random(seed)
    print(f"[village_props] variant={variant_key}({v['label']}) seed={seed}")

    clear_scene()
    mats = build_materials(v)
    mesh = MeshBatch()
    if variant_key == "campfire":
        build_campfire(rng, mats, mesh)
    elif variant_key == "fence":
        build_fence(rng, mats, mesh)
    elif variant_key == "rack":
        build_rack(rng, mats, mesh)
    elif variant_key == "totem":
        build_totem(rng, mats, mesh)
    elif variant_key == "dryrack":
        build_dryrack(rng, mats, mesh)
    elif variant_key == "grill":
        build_grill(rng, mats, mesh)
    elif variant_key == "door_panel":
        build_door_panel(rng, mats, mesh)
    elif variant_key == "fence_gate":
        build_fence_gate(rng, mats, mesh)
    elif variant_key == "fence_corner":
        build_fence_corner(rng, mats, mesh)
    elif variant_key == "ladder":
        build_ladder(rng, mats, mesh)
    elif variant_key == "bridge":
        build_bridge(rng, mats, mesh)
    reinforce(rng, mats, mesh, variant_key)
    objs = mesh.flush()

    # 描边
    for obj in objs:
        key = obj.data.materials[0].name if obj.data.materials else ""
        short = key.replace("VP_", "").lower()
        if short in EMISSIVE or short == "outline":
            continue
        w = 0.006 if short in ("bind", "stone") else 0.010
        add_inverted_hull(obj, mats["outline"], w)

    # 量尺寸
    minx = miny = minz = 1e9
    maxx = maxy = maxz = -1e9
    n_vert = 0
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH":
            continue
        obj.data.update()
        n_vert += len(obj.data.vertices)
        for vtx in obj.data.vertices:
            co = vtx.co
            minx = min(minx, co.x); maxx = max(maxx, co.x)
            miny = min(miny, co.y); maxy = max(maxy, co.y)
            minz = min(minz, co.z); maxz = max(maxz, co.z)
    span = max(maxx - minx, maxy - miny)
    print(f"[village_props] verts={n_vert} h={maxz:.2f}m span={span:.2f}m")

    if render_path:
        _add_ground(mats, span)
        _setup_cam(maxz, span)
        _render(render_path)
        print(f"[village_props] rendered {render_path}")

    if export_path:
        for obj in list(bpy.context.scene.objects):
            if obj.type in ("CAMERA", "LIGHT") or "VP_Ground" in obj.name:
                bpy.data.objects.remove(obj, do_unlink=True)
        flatten_vcol_for_export()
        os.makedirs(os.path.dirname(os.path.abspath(export_path)), exist_ok=True)
        bpy.ops.export_scene.gltf(filepath=export_path, export_format="GLB",
                                  export_apply=True, use_selection=False)
        print(f"[village_props] exported {export_path}")

    print(f"[village_props] done in {time.time() - t0:.1f}s")
    return dict(variant=variant_key, seed=seed, h=round(maxz, 2),
                span=round(span, 2), verts=n_vert)


def _add_ground(mats, span):
    gme = bpy.data.meshes.new("VP_Ground")
    s = max(span * 1.8, 2.0)
    gme.from_pydata([(-s, -s, 0), (s, -s, 0), (s, s, 0), (-s, s, 0)],
                    [], [(0, 1, 2, 3)])
    gob = bpy.data.objects.new("VP_Ground", gme)
    gob.data.materials.append(mats["outline"])  # 复用暗色
    bpy.context.scene.collection.objects.link(gob)


def _setup_cam(maxz, span):
    dist = max(span, maxz) * 2.4 + 1.0
    az = math.radians(-58)
    el = math.radians(14)
    target = Vector((0, 0, maxz * 0.45))
    cam_data = bpy.data.cameras.new("VP_Cam")
    cam_data.lens = 40
    cam = bpy.data.objects.new("VP_Cam", cam_data)
    cam.location = target + Vector((math.cos(el) * math.cos(az) * dist,
                                    math.cos(el) * math.sin(az) * dist,
                                    math.sin(el) * dist))
    cam.rotation_euler = (target - cam.location).to_track_quat('-Z', 'Y').to_euler()
    bpy.context.scene.camera = cam
    sun = bpy.data.objects.new("VP_Sun", bpy.data.lights.new("VP_Sun", "SUN"))
    sun.data.energy = 5.0
    sun.data.color = (1.0, 0.92, 0.78)
    sun.rotation_euler = (math.radians(35), 0, math.radians(40))
    bpy.context.scene.collection.objects.link(sun)
    fill = bpy.data.objects.new("VP_Fill", bpy.data.lights.new("VP_Fill", "SUN"))
    fill.data.energy = 0.9
    fill.data.color = (0.75, 0.84, 1.0)
    fill.rotation_euler = (math.radians(55), 0, math.radians(-150))
    bpy.context.scene.collection.objects.link(fill)
    w = bpy.context.scene.world or bpy.data.worlds.new("VP_World")
    bpy.context.scene.world = w
    w.use_nodes = True
    bg = w.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (0.78, 0.80, 0.82, 1.0)
    bg.inputs[1].default_value = 1.0


def _render(path, res=(720, 720)):
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    sc = bpy.context.scene
    engines = [i.identifier for i in
               bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items]
    sc.render.engine = ("BLENDER_EEVEE_NEXT" if "BLENDER_EEVEE_NEXT" in engines
                        else "BLENDER_EEVEE")
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    seed, variant, do_all = 1, None, False
    render_path = export_path = outdir = None
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg == "--all":
            do_all = True; i += 1
        elif arg == "--variant" and i + 1 < len(argv):
            variant = argv[i + 1]; i += 2
            if variant not in VARIANTS:
                print(f"[village_props] unknown --variant {variant!r}; "
                      f"legal variants = {sorted(VARIANTS)}", file=sys.stderr)
                raise SystemExit(64)
        elif arg == "--render" and i + 1 < len(argv):
            render_path = argv[i + 1]; i += 2
        elif arg == "--export" and i + 1 < len(argv):
            export_path = argv[i + 1]; i += 2
        elif arg == "--outdir" and i + 1 < len(argv):
            outdir = argv[i + 1]; i += 2
        elif arg == "--seed" and i + 1 < len(argv):
            seed = int(argv[i + 1]); i += 2
        else:
            seed = int(arg); i += 1

    script_dir = os.path.dirname(os.path.abspath(__file__))
    if outdir is None:
        outdir = os.path.normpath(os.path.join(script_dir, "..", "previews"))

    if do_all:
        keys = list(VARIANTS.keys())
        if variant and variant in VARIANTS:
            keys = [variant]
        results = []
        for k, key in enumerate(keys):
            results.append(build_prop(
                seed + k * 101, key,
                render_path=os.path.join(outdir, f"village_{key}.png")))
        print("\n[village_props] ===== 批量结果 =====")
        for r in results:
            print(f"  {VARIANTS[r['variant']]['label']:<8} "
                  f"seed={r['seed']:<5} h={r['h']}m span={r['span']}m "
                  f"verts={r['verts']}")
    else:
        if variant is None or variant not in VARIANTS:
            variant = "campfire"
        build_prop(seed, variant, render_path=render_path,
                   export_path=export_path)


main()
