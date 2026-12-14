# -*- coding: utf-8 -*-
"""game_char.py — 部落/森林风 程序化角色与生物资产生成器（自包含）

管线约定（复制自 grass-procedural/scripts/game_grass.py，未 import 外部目录）：
  * 顶点色 GFX 噪声烘焙：Col(POINT) 作为「白色微差 × 本色」的乘数，
    导出前 flatten_vcol_for_export() 把本色烘进 COLOR_0、材质改 VertexColor 直连。
  * 反壳描边 add_inverted_hull()：顶点沿法线外移 + 面绕序翻转 + 黑 emission +
    backface culling（导出 GLB 时*带壳*，与全库其他生成器一致；
    按 BRIEF §2 用 _work/design/strip_v2.py 剥掉）。
  * MeshBatch：同材质合并为 1 个对象。

用法：
  blender --background --factory-startup --python-exit-code 1 \
    --python game_char.py -- --variant villager_m 1 --export out.glb
  blender ... --python game_char.py -- --variant all --outdir <pngdir> [--export]
  blender ... --python game_char.py -- --stats              # 仅打印 GLB 统计

手工约定：面朝 -Y（Blender Z-up）；导出后 Godot 中面朝 +Z。基座 z=0。
"""
import math
import os
import sys
import time
import random

import bpy
from mathutils import Vector, Quaternion

# ---------------------------------------------------------------- 常量 / 调色
BLENDER = r"C:\Program Files\Blender Foundation\Blender 4.5\blender.exe"
GODOT_ASSETS = r"D:\游戏\建模\godot\assets\models\chars"

# 自然、低饱和的部落土色（世界后处理会 ×1.32 饱和 / ACES，不要预先加饱和）
PALETTE = {
    "skin":    (0.62, 0.45, 0.33),
    "hair":    (0.28, 0.20, 0.14),
    "cloth_a": (0.46, 0.37, 0.22),
    "cloth_b": (0.36, 0.21, 0.16),
    "leather": (0.30, 0.20, 0.13),
    "wood":    (0.41, 0.30, 0.18),
    "eye":     (0.06, 0.05, 0.04),
    "outline": (0.02, 0.02, 0.02),
}
# 描边宽度（米）——按身高比例给出，人形与兽形各一档
HULL_W = {"skin": 0.011, "hair": 0.011, "cloth_a": 0.011, "cloth_b": 0.011,
          "leather": 0.009, "wood": 0.008, "grain": 0.009, "hoof": 0.008,
          "tusk": 0.006}


# ================================================================ 颜色 / 材质
def _srgb(c):
    return tuple((v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4)
                 for v in c[:3])


def _lin(c):
    return tuple((v * 12.92 if v <= 0.0031308 else
                  1.055 * (v ** (1.0 / 2.4)) - 0.055) for v in c[:3])


def clamp01(x):
    return 0.0 if x < 0.0 else (1.0 if x > 1.0 else x)


def _add_vcol_mul(mat):
    """Base Color ← MixRGB(MULTIPLY: VertexColor('Col') × 本色常量)。

    与 game_grass/game_house 同一写法：导出器把常量写成 baseColorFactor，
    COLOR_0 只有白色微差；导出前 flatten_vcol_for_export() 把本色烘进 COLOR_0。
    """
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    vc = nt.nodes.new("ShaderNodeVertexColor")
    vc.layer_name = "Col"
    mix = nt.nodes.new("ShaderNodeMixRGB")
    mix.blend_type = "MULTIPLY"
    mix.inputs[0].default_value = 1.0                      # Fac = 1
    mix.inputs[1].default_value = tuple(_srgb(mat.diffuse_color)) + (1.0,)
    nt.links.new(vc.outputs["Color"], mix.inputs[2])
    nt.links.new(mix.outputs[0], bsdf.inputs["Base Color"])


def _vcol_mul_info(mat):
    """识别 Base Color ← MixRGB(MULTIPLY: VertexColor'Col' × 常量)。"""
    if mat is None or not mat.use_nodes:
        return None
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    if bsdf is None or not bsdf.inputs["Base Color"].is_linked:
        return None
    src = bsdf.inputs["Base Color"].links[0].from_node
    if src.type != "MIX_RGB" or src.blend_type != "MULTIPLY":
        return None
    vc_node, base = None, None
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
    （baseColorFactor 不写入），COLOR_0 只是白色微差 → Godot 白模。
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
                ca.data[vi].color = (clamp01(c[0] * col[0]),
                                     clamp01(c[1] * col[1]),
                                     clamp01(c[2] * col[2]), 1.0)
    for mat in bpy.data.materials:
        info = _vcol_mul_info(mat)
        if info is None:
            continue
        vc, mix, _base = info
        nt = mat.node_tree
        bsdf = nt.nodes.get("Principled BSDF")
        nt.links.new(vc.outputs["Color"], bsdf.inputs["Base Color"])
        nt.nodes.remove(mix)


def make_mat(name, color, rough=0.9, vcol=True, emission=None, emis_strength=0.0):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    for inp in ("Specular IOR Level", "Specular"):
        if inp in bsdf.inputs:
            bsdf.inputs[inp].default_value = 0.18
            break
    bsdf.inputs["Roughness"].default_value = rough
    bsdf.inputs["Metallic"].default_value = 0.0
    bsdf.inputs["Base Color"].default_value = tuple(color) + (1.0,)
    if emission is not None:
        bsdf.inputs["Emission Color"].default_value = tuple(emission) + (1.0,)
        bsdf.inputs["Emission Strength"].default_value = emis_strength
    mat.diffuse_color = tuple(color) + (1.0,)
    if vcol:
        _add_vcol_mul(mat)
    return mat


def build_materials():
    mats = {}
    for key in ("skin", "hair", "cloth_a", "cloth_b", "leather", "wood"):
        mats[key] = make_mat("CH_" + key, PALETTE[key])
    # 眼睛不单独建材质：任何 primitive 若缺 COLOR_0 会让下游脚本误判，眼睛改挂 hair
    # 兽形附加材质
    mats["grain"] = make_mat("CH_grain", (0.40, 0.29, 0.20))
    mats["hoof"] = make_mat("CH_hoof", (0.30, 0.24, 0.19))
    mats["tusk"] = make_mat("CH_tusk", (0.76, 0.72, 0.60))
    # 描边材质：纯黑 emission + 背面剔除（不接顶点色，避免导出 COLOR_1）
    outline = make_mat("CH_Outline", PALETTE["outline"], rough=1.0, vcol=False,
                       emission=PALETTE["outline"], emis_strength=1.0)
    outline.use_backface_culling = True
    mats["outline"] = outline
    return mats


# ================================================================ 噪声 / 颜色场
def hh(x, y, z, seed):
    """确定性伪随机 ∈[-1,1]，对种子稳定（不依赖 random 调用顺序）。"""
    return math.sin(x * 127.1 + y * 311.7 + z * 74.7 + seed * 2.399) * 43758.5453 \
        % 1.0 * 2.0 - 1.0


def settle_ao(base, center, radius, f=0.65, pow_=1.25):
    """环境光遮蔽点：返回 (base, center, r, f, pow)。RGB 乘 f 压暗。"""
    return (base, center, radius, f, pow_)


def ao_apply(rgb, p, ao_list):
    """p 落在若干 AO 球范围内时压暗 rgb（下限由 f 决定，不写死近黑）。"""
    r, g, b = rgb
    for (_base, c, rr, f, pw) in ao_list:
        dx, dy, dz = p[0] - c[0], p[1] - c[1], p[2] - c[2]
        d = math.sqrt(dx * dx + dy * dy + dz * dz)
        if d >= rr:
            continue
        t = 1.0 - (d / rr) ** pw
        k = 1.0 - (1.0 - f) * t
        r, g, b = r * k, g * k, b * k
    return (r, g, b)


# ================================================================ 几何原语
def box(center, size, taper_x=(1.0, 1.0), taper_y=(1.0, 1.0), shear_y=0.0):
    """矩形棱柱（上下加 taper，可选整体斜切）。返回 (verts, faces)。

    局部坐标以中心为原点：z ∈ [-sz/2, +sz/2]。
    底面 corner j：(-1,-1),( 1,-1),( 1, 1),(-1, 1)，侧面为四边形。
    """
    cx, cy, cz = center
    sx, sy, sz = size
    tx0, tx1 = taper_x
    ty0, ty1 = taper_y
    v = []
    for sz_, ti in ((-sz * 0.5, 0), (sz * 0.5, 1)):
        sh = shear_y * (sz_ / sz) if sz else 0.0
        for (ax, ay) in ((-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)):
            t = (tx0, ty0) if ti == 0 else (tx1, ty1)
            v.append((cx + ax * sx * 0.5 * t[0],
                      cy + ay * sy * 0.5 * t[1] + sh,
                      cz + sz_))
    f = [(0, 1, 2, 3), (7, 6, 5, 4), (0, 4, 5, 1), (1, 5, 6, 2),
         (2, 6, 7, 3), (3, 7, 4, 0)]
    return v, f


def box_between(a, b, h, d, up=(0.0, 1.0, 0.0), h1=None, d1=None):
    """两点之间的渐变长条（局部 z 从 a 指向 b）。a/b 为世界坐标。"""
    A, B = Vector(a), Vector(b)
    zax = (B - A)
    if zax.length < 1e-6:
        zax = Vector((0.0, 0.0, 1.0))
    zax = zax.normalized()
    yax = Vector(up) - zax * Vector(up).dot(zax)
    if yax.length < 1e-5:
        yax = Vector((0.0, 1.0, 0.0)) - zax * zax.y
    yax = yax.normalized()
    xax = yax.cross(zax).normalized()
    l = (B - A).length
    v, f = box((0.0, 0.0, 0.0), (h, d, l),
               taper_x=(h / h, h1 / h) if h1 else (1.0, 1.0),
               taper_y=(d / d, d1 / d) if d1 else (1.0, 1.0))
    mid = (A + B) * 0.5

    def tf(p):
        return tuple(mid + xax * p[0] + yax * p[1] + zax * p[2])
    return [tf(p) for p in v], f


def _ring_axes(p1, p2, p):
    """在中心线片段 (p1 → p2) 的轴向 p 上取 2D 横截面坐标系。"""
    d = p2 - p1
    dl = d.length
    if dl < 1e-6:
        d = Vector((1.0, 0.0, 0.0))
        dl = 1.0
    d = d / dl
    ax = Vector((d.z, 0.0, -d.x))
    if ax.length < 1e-4:
        ax = Vector((1.0, 0.0, 0.0))
    ax = ax.normalized()
    az = d.cross(ax).normalized()
    return d, ax, az


def tube(sections, n=5, phase=0.0):
    """沿中心线 loft 的闭合管（无端盖）。

    sections: [(px,py,pz, w, h)]，w/h 为该截面的 1/2 宽、1/2 高。
    返回 (verts, faces)，世界坐标直接写入。
    """
    P = [Vector(s[:3]) for s in sections]
    verts, faces, ring_size = [], [], n
    nseg = len(sections) - 1
    for i, s in enumerate(sections):
        if i == 0:
            d, ax, az = _ring_axes(P[0], P[1], P[0])
        elif i == nseg:
            d, ax, az = _ring_axes(P[-2], P[-1], P[-1])
        else:
            d1, ax1, _z1 = _ring_axes(P[i - 1], P[i], P[i])
            d2, ax2, _z2 = _ring_axes(P[i], P[i + 1], P[i])
            d, ax = (d1 + d2).normalized(), (ax1 + ax2).normalized()
            ax = ax.normalized()
            az = d.cross(ax).normalized()
        cx, cy, cz = P[i]
        w, h = s[3], s[4]
        for k in range(ring_size):
            a = phase + 2.0 * math.pi * k / ring_size
            verts.append((cx + math.cos(a) * w * ax.x + math.sin(a) * h * az.x,
                          cy + math.cos(a) * w * ax.y + math.sin(a) * h * az.y,
                          cz + math.cos(a) * w * ax.z + math.sin(a) * h * az.z))
    for i in range(nseg):
        a, b = i * ring_size, (i + 1) * ring_size
        for k in range(ring_size):
            k2 = (k + 1) % ring_size
            faces.append((a + k, a + k2, b + k2, b + k))
    return verts, faces


def ring_verts(center, rx, ry, n=5, phase=0.0, tilt=0.0):
    """XY 平面上的环（用于从头/肩盖住断面的补面），z 固定 + tilt 斜切。"""
    out = []
    for k in range(n):
        a = phase + 2.0 * math.pi * k / n
        out.append((center[0] + math.cos(a) * rx,
                    center[1] + math.sin(a) * ry + math.sin(a) * tilt,
                    center[2]))
    return out


def subdiv_geom(verts, faces, levels=1):
    """把四边形/三角形按边中点 + 面心细分（每级 1→4 面）。

    细分点只用**位置**生成，顶点色回调会在新顶点上重新求值 —— 所以 AO/噪声
    渐变在大面上自动变平滑，不需要插值旧的 COLOR_0。
    """
    for _ in range(max(0, int(levels))):
        nv = list(verts)
        nf = []
        cache = {}

        def mid(i, j):
            key = (i, j) if i < j else (j, i)
            idx = cache.get(key)
            if idx is None:
                a, b = verts[key[0]], verts[key[1]]
                nv.append(((a[0] + b[0]) * 0.5, (a[1] + b[1]) * 0.5,
                           (a[2] + b[2]) * 0.5))
                idx = len(nv) - 1
                cache[key] = idx
            return idx

        for fc in faces:
            n = len(fc)
            if n < 3 or n > 4:
                nf.append(tuple(fc))
                continue
            cx = sum(verts[k][0] for k in fc) / n
            cy = sum(verts[k][1] for k in fc) / n
            cz = sum(verts[k][2] for k in fc) / n
            nv.append((cx, cy, cz))
            ci = len(nv) - 1
            ms = [mid(fc[k], fc[(k + 1) % n]) for k in range(n)]
            for k in range(n):
                nf.append((fc[k], ms[k], ci, ms[k - 1]))
        verts, faces = nv, nf
    return verts, faces


# ================================================================ 批处理几何
class MeshBatch:
    """同材质几何合并：flush 时每材质只建 1 个对象。

    相比 grass 版增加：bulge（局部膨胀）、AO 球压暗、色彩噪声（导出为 COLOR_0）。
    """

    def __init__(self, seed=1):
        self.groups = {}
        self.seed = seed
        # 细分级数：0=关闭。大面（躯干 tube / 四肢 box）开 1 级可把三角数
        # 精确补进 2000-3000 区间，同时让顶点色 AO 渐变更平滑。
        self.sub = 0
        # ---------------- 骨骼蒙皮：每次 add 记一段「连续顶点区间 → 骨骼标签」
        # 细分在 append 之前做完，所以区间长度已经是最终顶点数；flush 用
        # from_pydata 保序，索引可直接建顶点组。
        self.bone = None
        self.spans = {}
        # 躯干/裙摆需要按高度混合，阈值由 build_character 传进来（P 空间）
        self.bone_z = None

    def _push(self, mat, verts, faces, vert_fn, colors):
        if self.sub:
            verts, faces = subdiv_geom(list(verts), list(faces), self.sub)
        g = self.groups.setdefault(
            mat.name, {"mat": mat, "verts": [], "faces": [], "colors": []})
        off = len(g["verts"])
        for v in verts:
            g["verts"].append(vert_fn(v))
        if colors is None:
            g["colors"].extend([(1.0, 1.0, 1.0, 1.0)] * len(verts))
        else:
            for v in verts:
                c = colors(v) if callable(colors) else colors
                g["colors"].append((clamp01(c[0]), clamp01(c[1]), clamp01(c[2]), 1.0))
        for f in faces:
            g["faces"].append(tuple(i + off for i in f))
        if os.environ.get("CH_DBG"):
            wv = g["verts"][off:]
            xs = [v[0] for v in wv]; ys = [v[1] for v in wv]
            zs = [v[2] for v in wv]
            print(f"[dbg] {mat.name:14s} n={len(wv):3d} "
                  f"x[{min(xs):7.3f},{max(xs):7.3f}] y[{min(ys):7.3f},{max(ys):7.3f}] "
                  f"z[{min(zs):7.3f},{max(zs):7.3f}]")
        if self.bone:
            self.spans.setdefault(mat.name, []).append(
                (off, off + len(verts), self.bone))

    def add(self, mat, verts, faces, loc=(0.0, 0.0, 0.0), scale=(1.0, 1.0, 1.0),
            rz=0.0, colors=None, bulge=None, bulge_scales=(1.0, 1.0, 1.0)):
        c, s = math.cos(rz), math.sin(rz)
        blends = []
        if bulge:
            for (bp, bs, bv) in bulge:
                if tuple(bs) == (0.0, 0.0, 0.0):
                    continue
                blends.append((Vector(bp), Vector(bs), bv))

        def vert_fn(v, _c=c, _s=s, _bl=blends):
            x, y, z = v[0], v[1], v[2]
            for (bp, bs, bv) in _bl:
                tx = (x - bp.x) / bs.x if bs.x else (0.0 if x == bp.x else 9.9)
                ty = (y - bp.y) / bs.y if bs.y else (0.0 if y == bp.y else 9.9)
                tz = (z - bp.z) / bs.z if bs.z else (0.0 if z == bp.z else 9.9)
                d = math.sqrt(tx * tx + ty * ty + tz * tz)
                if d < 1.0:
                    k = 1.0 - _s
                    x += bv * (x - bp.x) * k
                    y += bv * (y - bp.y) * k
                    z += bv * (z - bp.z) * k
            x *= scale[0]
            y *= scale[1]
            z *= scale[2]
            if rz:
                x, y = x * _c - y * _s, x * _s + y * _c
            return (x + loc[0], y + loc[1], z + loc[2])
        self._push(mat, verts, faces, vert_fn, colors)

    def add_world(self, mat, verts, faces, colors=None):
        self._push(mat, verts, faces, lambda v: (v[0], v[1], v[2]), colors)

    def flush(self, ao=None, noise=0.07, ns=3.1, name="CH"):
        objs = []
        ao = ao or []
        for key, g in self.groups.items():
            verts = g["verts"]
            cols = []
            for i, v in enumerate(verts):
                c = g["colors"][i]
                rgb = (c[0], c[1], c[2])
                k = 1.0 + noise * hh(v[0] * ns, v[1] * ns, v[2] * ns, self.seed)
                rgb = (rgb[0] * k, rgb[1] * k, rgb[2] * k)
                rgb = ao_apply(rgb, v, ao)
                # 明度地板 0.26：避免近黑（只等比抬亮，不改色调），上限由 clamp01 收在 1.0
                mx = rgb[0] if rgb[0] > rgb[1] else rgb[1]
                mx = mx if mx > rgb[2] else rgb[2]
                if 1e-6 < mx < 0.26:
                    s = 0.26 / mx
                    rgb = (rgb[0] * s, rgb[1] * s, rgb[2] * s)
                cols.append((clamp01(rgb[0]), clamp01(rgb[1]), clamp01(rgb[2]), 1.0))
            mesh = bpy.data.meshes.new(name + "_M_" + key)
            mesh.from_pydata(verts, [], g["faces"])
            mesh.update()
            ca = mesh.color_attributes.new("Col", "FLOAT_COLOR", "POINT")
            for i, col in enumerate(cols):
                ca.data[i].color = col
            mesh.materials.append(g["mat"])
            # 平滑法线（方块化手足靠显式分割顶点保持硬边）
            for p in mesh.polygons:
                p.use_smooth = True
            obj = bpy.data.objects.new(name + "_M_" + key, mesh)
            bpy.context.scene.collection.objects.link(obj)
            self._make_vgroups(obj, key, verts)
            objs.append(obj)
        self.groups.clear()
        self.spans.clear()
        return objs

    def _make_vgroups(self, obj, key, verts):
        """按区间把顶点分配到骨骼顶点组（权重 1.0），躯干/裙摆按高度混合。"""
        spans = self.spans.get(key, [])
        if not spans:
            return
        cache = {}

        def vg(nm):
            g = cache.get(nm)
            if g is None:
                g = obj.vertex_groups.get(nm) or obj.vertex_groups.new(name=nm)
                cache[nm] = g
            return g

        bz = self.bone_z or {}
        for (s, e, bn) in spans:
            idxs = list(range(s, e))
            if not idxs:
                continue
            if bn == "torso" and bz:
                z0, z1 = bz["hip"], bz["neck"]
                span = max(1e-6, z1 - z0)
                for i in idxs:
                    t = clamp01((verts[i][2] - z0) / span)
                    if t < 0.5:
                        w = t / 0.5
                        if w > 0.001:
                            vg("spine").add([i], w, 'REPLACE')
                        vg("hips").add([i], 1.0 - w, 'REPLACE')
                    else:
                        w = (t - 0.5) / 0.5
                        if w > 0.001:
                            vg("chest").add([i], w, 'REPLACE')
                        vg("spine").add([i], 1.0 - w, 'REPLACE')
            elif bn == "skirt" and bz:
                # 裙摆：上端跟髋，下摆按左右分给大腿（布料随腿摆）
                waist = bz["waist"]
                hem = bz.get("hem", waist - 0.1)
                span = max(1e-6, waist - hem)
                for i in idxs:
                    t = clamp01((waist - verts[i][2]) / span)
                    f = 0.55 * t * t
                    side = "thigh.L" if verts[i][0] > 0.0 else "thigh.R"
                    if f > 0.001:
                        vg(side).add([i], f, 'REPLACE')
                    vg("hips").add([i], 1.0 - f, 'REPLACE')
            else:
                vg(bn).add(idxs, 1.0, 'REPLACE')


def add_inverted_hull(mesh_obj, outline_mat, width):
    """Inverted Hull 反壳描边：顶点沿法线外移 → 面绕序翻转 → 黑色材质。"""
    me = mesh_obj.data
    nv = len(me.vertices)
    nrm = [Vector((0.0, 0.0, 0.0)) for _ in range(nv)]
    for poly in me.polygons:
        ns = poly.normal
        for vi in poly.vertices:
            nrm[vi] = nrm[vi] + ns
    verts, faces = [], []
    for i, v in enumerate(me.vertices):
        n = nrm[i]
        if n.length < 1e-6:
            n = Vector((0.0, 0.0, 1.0))
        n = n.normalized() * width
        verts.append((v.co.x + n.x, v.co.y + n.y, v.co.z + n.z))
    for poly in me.polygons:
        vs = list(poly.vertices)
        vs.reverse()
        faces.append(tuple(vs))
    mesh = bpy.data.meshes.new(mesh_obj.data.name + "_Outline")
    mesh.from_pydata(verts, [], faces)
    mesh.update()
    mesh.materials.append(outline_mat)
    obj = bpy.data.objects.new(mesh_obj.name + "_Outline", mesh)
    obj.hide_render = True                    # 预览图不含描边（与库里剥壳后一致）
    bpy.context.scene.collection.objects.link(obj)
    return obj


# ================================================================ 部件级构建
def color_fn(base, ao0=None, ao1=None, ao2=None, ao3=None, opacity=1.0):
    """返回 colors(v_local) 闭包：局部 z 线性渐变 + 可选 AO 球压暗。

    aoN = (center_local_or_world, radius, f)  —— 局部坐标下判定（add 时传局部）。
    """
    aos = [a for a in (ao0, ao1, ao2, ao3) if a]
    z0 = base[0][2]
    z1 = base[1][2]
    c0, c1 = base[0], base[1]

    def f(v):
        if z1 != z0:
            t = (v[2] - z0) / (z1 - z0)
        else:
            t = 0.0
        t = clamp01(t)
        rgb = (c0[0] + (c1[0] - c0[0]) * t,
               c0[1] + (c1[1] - c0[1]) * t,
               c0[2] + (c1[2] - c0[2]) * t)
        for (c, r, k) in aos:
            dx, dy, dz = v[0] - c[0], v[1] - c[1], v[2] - c[2]
            d = math.sqrt(dx * dx + dy * dy + dz * dz)
            if d < r:
                t2 = 1.0 - (d / r) ** 1.2
                m = 1.0 - (1.0 - k) * t2
                rgb = (rgb[0] * m, rgb[1] * m, rgb[2] * m)
        return (clamp01(rgb[0]), clamp01(rgb[1]), clamp01(rgb[2]))
    return f


def flat(c, k=1.0):
    """单色 vcol：显式 clamp ≤1.0（UNORM 外溢会变白斑）。"""
    return (clamp01(c[0] * k), clamp01(c[1] * k), clamp01(c[2] * k))


def fan_cap(center, rx, ry, n=6, phase=0.0, dir=(0, 0, 1)):
    """圆环 + 中心点的扇面封盖；dir=(0,0,1) 朝上，dir=(-1,0,0) 朝下。"""
    ring = ring_verts(center, rx, ry, n=n, phase=phase)
    idx = len(ring)
    verts = ring + [tuple(center)]
    faces = []
    for i in range(idx):
        j = (i + 1) % idx
        faces.append((i, idx, j) if dir[2] < 0 or (dir[2] == 0 and dir[0] < 0)
                     else (i, j, idx))
    return verts, faces


def build_limb_arm(mesh, mats, P, side):
    """一条手臂：上臂 / 前臂 / 肘 / 手 / 拇指。side=+1 左(+x)，-1 右(-x)。"""
    idx = 1 if side > 0 else 0
    sh = P["shoulder"][idx]
    el = P["elbow"][idx]
    wr = P["wrist"][idx]
    f = P["f"]
    skin = mats["skin"]
    skin_c = P["skin_c"]
    r0 = f["upper_arm_r"] * f["sx"]
    r1 = f["upper_arm_r"] * 0.92
    r2 = f["forearm_r"] * f["sx"]
    r3 = f["forearm_r"] * 0.82
    hl = f["hand_len"]
    up = (0.0, 1.0, 0.05 * side)
    sfx = ".L" if side > 0 else ".R"
    mesh.bone = "upperarm" + sfx
    v, fc = box_between(sh, el, r0 * 2.0, r0 * 1.75, up=up,
                        h1=r1 * 2.0, d1=r1 * 1.7)
    mesh.add_world(skin, v, fc, colors=color_fn(
        (flat(skin_c), flat(skin_c, 0.93))))
    mesh.bone = "forearm" + sfx
    v, fc = box_between(el, wr, r2 * 2.0, r2 * 1.8, up=up,
                        h1=r3 * 2.0, d1=r3 * 1.7)
    mesh.add_world(skin, v, fc, colors=color_fn(
        (flat(skin_c, 0.95), flat(skin_c, 0.99))))
    # 肘关节块 + 方块化的手 + 拇指
    v, fc = box(el, (r1 * 2.1, r1 * 1.9, r1 * 1.6))
    mesh.add_world(skin, v, fc, colors=flat(skin_c, 0.92))
    mesh.bone = "hand" + sfx
    hand = box(wr, (f["hand_w"] * f["sx"] * 1.0, f["hand_w"] * 0.80 * f["sx"], hl),
               taper_x=(1.0, 0.95), taper_y=(1.0, 0.95))
    mesh.add_world(skin, hand[0], hand[1], colors=flat(skin_c, 1.0))
    th = box((wr[0] - side * f["hand_w"] * 0.56 * f["sx"], wr[1] + 0.004 * P["h"],
              wr[2] - hl * 0.22),
             (f["hand_w"] * 0.36 * f["sx"], f["hand_w"] * 0.40 * f["sx"],
              f["hand_w"] * 0.52 * f["sx"]))
    mesh.add_world(skin, th[0], th[1], colors=flat(skin_c, 0.94))


def build_leg(mesh, mats, P, side):
    hip = P["hip"][side]
    kn = P["knee"][side]
    an = P["ankle"][side]
    f = P["f"]
    skin = mats["skin"]
    skin_c = P["skin_c"]
    r0 = f["thigh_r"]
    r1 = f["thigh_r"] * 0.86
    r2 = f["shin_r"]
    r3 = f["shin_r"] * 0.88
    up = (0.0, 1.0, 0.0)
    sfx = ".L" if side == 1 else ".R"
    mesh.bone = "thigh" + sfx
    v, fc = box_between(hip, kn, r0 * 2.3, r0 * 2.1, up=up,
                        h1=r1 * 2.3, d1=r1 * 2.0)
    mesh.add_world(skin, v, fc, colors=flat(skin_c, 0.96))
    v, fc = box(kn, (r1 * 2.1, r1 * 2.0, r1 * 1.5))
    mesh.add_world(skin, v, fc, colors=flat(skin_c, 0.91))
    mesh.bone = "shin" + sfx
    v, fc = box_between(kn, an, r2 * 2.2, r2 * 2.1, up=up,
                        h1=r3 * 2.2, d1=r3 * 2.0)
    mesh.add_world(skin, v, fc, colors=color_fn(
        (flat(skin_c, 0.94), flat(skin_c, 0.88))))
    # 部落细节：小腿草编绑腿（三圈束带）
    wrap_c = P["wrap_c"]
    for t in (0.06, 0.19, 0.32):
        zz = an[2] + (kn[2] - an[2]) * t
        rr = r3 + (r2 - r3) * t
        _v, _f = box((an[0], an[1], zz), (rr * 2.5, rr * 2.4, 0.025 * P["h"]))
        mesh.add_world(mats["cloth_b"], _v, _f, colors=color_fn(
            (flat(wrap_c, 0.88), flat(wrap_c))))


def build_boot(mesh, mats, P, side):
    """方块化的靴/脚：脚跟块 + 前掌块 + 脚踝筒，底面贴 z=0。"""
    _sub = mesh.sub
    mesh.sub = 0  # 靴为纯方块：细分只增三角、不改轮廓
    anc = P["ankle"][side]
    f = P["f"]
    fw = f["foot_w"]
    ft = f["foot_len"]
    wrap_c = P["wrap_c"]
    sfx = ".L" if side == 1 else ".R"
    mesh.bone = "foot" + sfx
    heel = box((anc[0], anc[1] + ft * 0.12, ft * 0.34 * 0.5),
               (fw, ft * 0.62, ft * 0.34))
    mesh.add_world(mats["leather"], heel[0], heel[1], colors=color_fn(
        (flat(wrap_c, 0.82), flat(wrap_c))))
    fore = box((anc[0], anc[1] - ft * 0.27, ft * 0.26 * 0.5),
               (fw * 0.96, ft * 0.56, ft * 0.26), taper_y=(0.90, 1.0))
    mesh.add_world(mats["leather"], fore[0], fore[1], colors=color_fn(
        (flat(wrap_c, 0.88), flat(wrap_c))))
    v, fc = box((anc[0], anc[1], ft * 0.34 + 0.010 * P["h"]),
                (fw * 0.88, ft * 0.46, ft * 0.26))
    mesh.bone = "shin" + sfx
    mesh.add_world(mats["skin"], v, fc, colors=flat(P["skin_c"], 0.88))
    mesh.sub = _sub


def build_human(mesh, mats, P, V):
    """构建人形：躯干 → 头 → 发 → 手臂 → 腿脚 → 服饰细节。"""
    f = P["f"]
    hip = P["hip"][0]
    knee = P["knee"][0]
    ank = P["ankle"][0]
    pelvis = P["pelvis"]
    waist = P["waist"]
    chest = P["chest"]
    neck_b = P["neck_b"]
    neck_t = P["neck_t"]
    hc = P["head_c"]
    skin = mats["skin"]
    sx = f["sx"]
    h = P["h"]
    skin_c = P["skin_c"]

    # ---------------- 躯干：骨盆 → 腰 → 胸 → 肩，多段渐变棱柱
    torso = [
        (0.0, 0.0, hip[2] - 0.012 * h, 0.092 * f["waist"], 0.068 * f["waist"]),
        (0.0, 0.0, hip[2] - 0.004 * h, 0.104 * f["waist"], 0.074 * f["waist"]),
        (0.0, 0.0, waist[2], 0.112 * f["waist"], 0.076 * f["waist"]),
        (0.0, 0.0, waist[2] + (chest[2] - waist[2]) * 0.55,
         0.146 * f["chest"], 0.090 * f["chest"]),
        (0.0, 0.0, chest[2], 0.168 * f["chest"] * sx, 0.088 * f["chest"]),
        (0.0, 0.0, neck_b[2] + 0.004 * h, 0.150 * f["chest"] * sx, 0.084 * f["chest"]),
    ]
    v, fc = tube(torso, n=6, phase=math.pi / 6.0)
    mesh.bone = "torso"
    mesh.add_world(skin, v, fc, colors=color_fn(
        (flat(skin_c, 0.95), flat(skin_c, 0.86))))
    # 骨盆底 / 肩口封盖（避免从上/下看见空壳）
    mesh.bone = "hips"
    mesh.add_world(skin, *fan_cap((0.0, 0.0, hip[2] - 0.012 * h),
                                  0.092 * f["waist"], 0.068 * f["waist"],
                                  n=6, dir=(-1, 0, 0)), colors=flat(skin_c, 0.78))
    mesh.bone = "chest"
    mesh.add_world(skin, *fan_cap((0.0, 0.0, neck_b[2] + 0.004 * h),
                                  0.150 * f["chest"] * sx, 0.084 * f["chest"],
                                  n=6, dir=(0, 0, 1)), colors=flat(skin_c, 0.74))

    # ---------------- 脖颈
    v, fc = tube([(0.0, 0.0, neck_b[2] - 0.010 * h, f["neck_r"] * 1.15, f["neck_r"] * 1.05),
                  (0.0, 0.0, neck_t[2], f["neck_r"], f["neck_r"] * 0.95)], n=5)
    mesh.add_world(skin, v, fc, colors=color_fn((flat(skin_c, 0.98), flat(skin_c, 0.82))))

    # ---------------- 头
    mesh.bone = "head"
    hh_ = f["head_h"]
    hw = f["head_w"]
    hd = f["head_d"]
    hz0 = P["head_z0"]; hz1 = P["head_z1"]
    skull = box((hc[0], hc[1], (hz0 + hz1) * 0.5),
                (hw, hd, hz1 - hz0),
                taper_x=(0.86, 1.0), taper_y=(0.94, 1.0))
    mesh.add_world(skin, skull[0], skull[1], colors=color_fn(
        (flat(skin_c, 0.94), flat(skin_c, 0.9))))
    # 下颌 / 颧
    jaw = box((hc[0], hc[1] - hd * 0.10, hz0 + (hz1 - hz0) * 0.20),
              (hw * 0.80, hd * 0.80, (hz1 - hz0) * 0.34),
              taper_x=(0.78, 1.0))
    mesh.add_world(skin, jaw[0], jaw[1], colors=flat(skin_c, 0.9))
    # 眉骨
    brow = box((hc[0], hc[1] - hd * 0.5 + 0.006, hz0 + (hz1 - hz0) * 0.70),
               (hw * 0.92, 0.022 * f["head_scale"], 0.020 * f["head_scale"]))
    mesh.add_world(skin, brow[0], brow[1], colors=flat(skin_c, 0.84))
    mesh.sub = 0  # 五官细节保持粗块（省三角、保住棱角）
    # 眼（暗色小方块，不透明、无 emissive；压暗用 vertex color 表现）
    for sgn in (1, -1):
        eye = box((hc[0] + sgn * hw * 0.26, hc[1] - hd * 0.5 + 0.004,
                   hz0 + (hz1 - hz0) * 0.615),
                  (hw * 0.24, 0.014 * f["head_scale"], 0.016 * f["head_scale"]),
                  taper_y=(1.0, 0.85))
        mesh.add_world(mats["hair"], eye[0], eye[1], colors=(0.75, 0.75, 0.75))
    # 鼻
    nose = box((hc[0], hc[1] - hd * 0.5 - 0.010, hz0 + (hz1 - hz0) * 0.50),
               (0.024 * f["head_scale"], 0.028, (hz1 - hz0) * 0.30),
               taper_y=(1.0, 0.7))
    mesh.add_world(skin, nose[0], nose[1], colors=flat(skin_c, 0.9))
    # 耳
    for sgn in (1, -1):
        ear = box((hc[0] + sgn * hw * 0.5, hc[1] + 0.004, hz0 + (hz1 - hz0) * 0.55),
                  (0.016 * f["head_scale"], 0.030 * f["head_scale"],
                   0.042 * f["head_scale"]))
        mesh.add_world(skin, ear[0], ear[1], colors=flat(skin_c, 0.88))

    mesh.sub = 1  # 恢复细分：头发 / 四肢 / 裙摆
    # ---------------- 头发（含变体轮廓特征）
    hairm = mats["hair"]
    hair_c = P["hair_c"]
    hz_ = hz1 - hh_ * 0.02
    hair_k = f.get("hair_cap_k", 0.40)
    cap = box((hc[0], hc[1] + 0.004 * h, hz_ - hh_ * hair_k * 0.5),
              (hw * 1.06, hd * 1.10, hh_ * hair_k),
              taper_x=(1.0, 0.88), taper_y=(1.0, 0.90))
    mesh.add_world(hairm, cap[0], cap[1], colors=color_fn(
        (flat(hair_c, 0.72), flat(hair_c))))
    # 发束（不对称 tuft）
    rng = random.Random(P["seed"] + 7)
    for i in range(V.get("tufts", 5)):
        a = rng.uniform(-0.9, 0.9)
        x = hc[0] + a * hw * 0.45
        ln = rng.uniform(0.30, 0.62) * hh_ * (1.0 + V.get("hair_len", 0.0))
        v2, f2 = box((x, hc[1] + hd * 0.52, hz_ - ln * 0.5),
                     (hw * 0.30, hd * 0.42, ln),
                     taper_x=(1.0, 0.45), taper_y=(1.0, 0.5))
        mesh.add_world(hairm, v2, f2, colors=color_fn((flat(hair_c), flat(hair_c, 0.8))))
    if V.get("long_hair"):
        # 女性长发：后披 + 两侧
        back = box((hc[0], hc[1] + hd * 0.62, hz0 - hh_ * 0.9),
                   (hw * 0.94, hd * 0.36, hh_ * 1.85),
                   taper_x=(1.0, 0.7), taper_y=(1.0, 0.5))
        mesh.add_world(hairm, back[0], back[1], colors=color_fn(
            (flat(hair_c, 0.55), flat(hair_c, 0.95))))
        for sgn in (1, -1):
            side = box((hc[0] + sgn * hw * 0.56, hc[1] + hd * 0.16,
                        hz0 - hh_ * 0.42),
                       (hw * 0.30, hd * 0.62, hh_ * 1.0),
                       taper_x=(1.0, 0.75), taper_y=(1.0, 0.7))
            mesh.add_world(hairm, side[0], side[1], colors=color_fn(
                (flat(hair_c, 0.6), flat(hair_c, 0.92))))
    if V.get("headband"):
        band = box((hc[0], hc[1] + 0.002 * h, hz_ - hh_ * 0.52),
                   (hw * 1.12, hd * 1.16, hh_ * 0.20))
        mesh.add_world(mats["cloth_b"], band[0], band[1],
                       colors=color_fn((flat(P["cloth_b_c"], 0.85), flat(P["cloth_b_c"]))))
    if V.get("feather"):
        for i, off in enumerate((-0.030, 0.0, 0.030)):
            ln = hh_ * (0.62 + 0.18 * (i % 2))
            fv, ff = box((hc[0] + 0.020 * h * sx, hc[1] + hd * 0.62, hz_ - ln * 0.42),
                         (hh_ * 0.10, hh_ * 0.16, ln),
                         taper_x=(1.0, 0.30), taper_y=(1.0, 0.40))
            mesh.add_world(mats["cloth_a"], fv, ff,
                           colors=color_fn((flat(P["cloth_a_c"]), flat(P["cloth_a_c"], 0.7))))
    if V.get("hood"):
        # 长者兜帽：脑后的多边形壳 + 额前皮革束带（轮廓特征）
        hood = box((hc[0], hc[1] + hd * 0.34, hz_ - hh_ * 0.10),
                   (hw * 1.30, hd * 1.34, hh_ * 1.06),
                   taper_x=(0.94, 0.52), taper_y=(0.94, 0.58))
        mesh.add_world(mats["cloth_b"], hood[0], hood[1],
                       colors=color_fn((flat(P["cloth_b_c"], 0.72), flat(P["cloth_b_c"], 0.9))))
        hb = box((hc[0], hc[1] - hd * 0.08, hz_ - hh_ * 0.60),
                 (hw * 1.14, hd * 1.20, hh_ * 0.17))
        mesh.add_world(mats["leather"], hb[0], hb[1],
                       colors=color_fn((flat(P["leather_c"], 0.86), flat(P["leather_c"]))))

    # ---------------- 手臂
    build_limb_arm(mesh, mats, P, +1)
    build_limb_arm(mesh, mats, P, -1)

    # ---------------- 腿脚
    for side in (0, 1):
        build_leg(mesh, mats, P, side)
        build_boot(mesh, mats, P, side)

    # ---------------- 服饰：束腰短袍 / 长裙
    cloth_a = mats["cloth_a"]
    cloth_b = mats["cloth_b"]
    if V.get("skirt"):
        hem_z = P["hem_z"]
        n_ring = 8
        secs = [
            (0.0, 0.0, waist[2] - 0.02 * h, 0.125 * f["waist"], 0.086 * f["waist"]),
            (0.0, 0.0, waist[2] - 0.02 * h - (waist[2] - hem_z) * 0.45,
             0.140 * V["skirt_flare"], 0.098 * V["skirt_flare"]),
            (0.0, 0.0, hem_z, 0.166 * V["skirt_flare"], 0.116 * V["skirt_flare"]),
        ]
        v, fc = tube(secs, n=n_ring, phase=math.pi / 8.0)
        mesh.bone = "skirt"
        mesh.add_world(cloth_a, v, fc, colors=color_fn(
            (flat(P["cloth_a_c"], 0.78), flat(P["cloth_a_c"], 0.86)),
            ((0.0, 0.0, hem_z - 0.06 * h), 0.26 * h, 0.72)))
        # 裙摆内衬（下沿往内翻，避免看见空壳/给内侧 AO 渐暗）
        ring_b = ring_verts((0.0, 0.0, hem_z - 0.035 * h), 0.112 * V["skirt_flare"],
                            0.080 * V["skirt_flare"], n=n_ring, phase=math.pi / 8.0)
        ring_t = ring_verts((0.0, 0.0, hem_z + 0.012 * h), 0.166 * V["skirt_flare"],
                            0.116 * V["skirt_flare"], n=n_ring, phase=math.pi / 8.0)
        verts = ring_t + ring_b
        faces = []
        for i in range(n_ring):
            j = (i + 1) % n_ring
            faces.append((i, j, n_ring + j, n_ring + i))
        mesh.add_world(cloth_b, verts, faces,
                       colors=color_fn((flat(P["cloth_b_c"], 0.55), flat(P["cloth_b_c"], 0.82))))
        # 腰带 / 束腰皮革
        mesh.bone = "hips"
        belt = box((0.0, 0.0, waist[2] - 0.008 * h),
                   (0.132 * f["waist"] * 2.0, 0.098 * f["waist"] * 2.0, 0.055 * h),
                   taper_x=(0.96, 0.96), taper_y=(0.96, 0.96))
        mesh.add_world(mats["leather"], belt[0], belt[1],
                       colors=color_fn((flat(P["leather_c"], 0.8), flat(P["leather_c"]))))
        # 腰带骨饰：正面 3 片小骨牌
        for off in (-0.045 * h * sx, 0.0, 0.045 * h * sx):
            b = box((off, -0.052 * f["waist"] - 0.008 * h, waist[2] - 0.008 * h),
                    (0.020 * h, 0.014 * h, 0.036 * h), taper_x=(1.0, 0.6))
            mesh.add_world(mats["tusk"], b[0], b[1],
                           colors=color_fn((flat(P["tusk_c"], 0.9), flat(P["tusk_c"]))))
        # 胸襟斜带（皮革束带 部落细节）
        mesh.bone = "torso"
        strap = box_between((P["chest"][0] + 0.10 * sx, P["chest"][1] - 0.06 * h,
                             P["chest"][2] + 0.02 * h),
                            (P["chest"][0] - 0.06 * sx, P["chest"][1] - 0.075 * h,
                             P["waist"][2] - 0.01 * h),
                            0.042 * h, 0.020 * h, up=(0.0, 0.0, 1.0))
        mesh.add_world(mats["leather"], strap[0], strap[1],
                       colors=color_fn((flat(P["leather_c"], 0.9), flat(P["leather_c"], 0.85))))
    if V.get("shawl"):
        sw = box((0.0, 0.010 * h, chest[2] + 0.015 * h),
                 (0.196 * sx * 2.0, 0.115 * 2.0, 0.075 * h), taper_x=(0.92, 1.0))
        mesh.bone = "chest"
        mesh.add_world(cloth_b, sw[0], sw[1],
                       colors=color_fn((flat(P["cloth_b_c"], 0.75), flat(P["cloth_b_c"]))))
        for sgn in (1, -1):
            dr = box((sgn * 0.086 * sx, 0.004 * h, chest[2] - 0.055 * h),
                     (0.052 * h, 0.100 * h, 0.14 * h), taper_x=(1.0, 0.82))
            mesh.add_world(cloth_b, dr[0], dr[1],
                           colors=color_fn((flat(P["cloth_b_c"], 0.72),
                                            flat(P["cloth_b_c"], 0.95))))
    if V.get("tunic"):
        # 儿童短罩衫
        tu = box((0.0, 0.0, chest[2] - f["chest"] * 0.10),
                 (0.176 * sx * 2.0, 0.110 * 2.0, f["chest"] * 0.30),
                 taper_x=(0.9, 1.0))
        mesh.bone = "torso"
        mesh.add_world(cloth_a, tu[0], tu[1],
                       colors=color_fn((flat(P["cloth_a_c"], 0.8), flat(P["cloth_a_c"]))))
    # ---------------- 颈下 / 腋下 AO 由主 ao() 列表统一处理
    return P


def build_staff(mesh, mats, P, V):
    """长者拐杖：与手掌相交（不悬空），顶端有骨饰。"""
    hand = P["hand_r"]
    top_z = P["hand_r"][2] + 0.10
    bot_z = 0.0
    x = hand[0] + 0.010
    y = hand[1] - 0.005
    v, fc = tube([(x, y, bot_z, 0.016, 0.016),
                  (x, y, bot_z + 0.35, 0.018, 0.018),
                  (x + 0.012, y, top_z - 0.18, 0.019, 0.019),
                  (x + 0.030, y - 0.010, top_z, 0.020, 0.020)], n=5)
    # 拐杖用 CH_tusk（浅骨木色）而非 CH_wood：长者因此仍是 6 个材质（brief 硬指标 3-6），
    # 乘数按 tusk/skin 基色调平，烘进 COLOR_0 的结果仍等于 wood_c ⇒ 外观与原来一致。
    _tb = (0.76, 0.72, 0.60)  # mats["tusk"] 的基色
    wc = tuple(min(1.0, P["wood_c"][k] / _tb[k]) for k in range(3))
    mesh.bone = "hand.L"
    mesh.add_world(mats["tusk"], v, fc, colors=color_fn(
        (flat(wc, 0.72), flat(wc))))
    # 手握处皮革缠带
    for t in (0.0, 0.045):
        b = box((x, y, hand[2] + t), (0.045, 0.042, 0.030))
        mesh.add_world(mats["leather"], b[0], b[1],
                       colors=color_fn((flat(P["leather_c"], 0.8), flat(P["leather_c"]))))
    # 顶端骨饰 / 羽饰
    for i, (dx, dy, dz) in enumerate(((0.0, 0.0, 0.045), (0.028, -0.01, 0.02))):
        b = box((x + 0.030 + dx, y - 0.010 + dy, top_z + 0.01 + dz),
                (0.020, 0.018, 0.050), taper_x=(1.0, 0.5), taper_y=(1.0, 0.55))
        mesh.add_world(mats["tusk"], b[0], b[1],
                       colors=color_fn((flat((0.80, 0.76, 0.64), 0.9),
                                        flat((0.80, 0.76, 0.64)))))


# ================================================================ 骨架 / 比例
def build_joints(f, h):
    """按比例字典算关节点（世界坐标，面朝 -Y，基座 z=0）。

    约定：F 中的 *_z / *_len / radius 类量都是「归一化到身高 1.0」的比例，
    这里统一 × h 转成米；sx（横向宽度系数）只作用在 X 上（儿童/女性窄肩）。
    """
    F = f
    sx = F["sx"]
    per = ("ankle_z", "foot_len", "foot_w", "leg_x", "knee_z", "hip_x", "hip_z",
           "waist_z", "chest_z", "neck_b_z", "neck_t_z", "head_c_z", "head_h",
           "head_w", "head_d", "shoulder_z", "shoulder_w", "arm_out",
           "upper_arm_len", "forearm_len", "hand_len", "upper_arm_r",
           "forearm_r", "hand_w", "thigh_r", "shin_r", "neck_r")
    for k in per:
        F[k] = F[k] * h
    F["hem_z"] = F.get("hem_frac", F.get("hem_z", 0.20)) * h
    P = dict(f=F, h=h)

    def j(x, y, z):
        return (x * sx, y, z)

    P["ankle"] = [j(-F["leg_x"], 0.010 * h, F["ankle_z"]),
                  j(F["leg_x"], 0.010 * h, F["ankle_z"])]
    P["knee"] = [j(-F["leg_x"] * 0.92, -0.006 * h, F["knee_z"]),
                 j(F["leg_x"] * 0.92, -0.006 * h, F["knee_z"])]
    P["hip"] = [j(-F["hip_x"], 0.0, F["hip_z"]), j(F["hip_x"], 0.0, F["hip_z"])]
    P["pelvis"] = (0.0, 0.0, F["hip_z"])
    P["waist"] = (0.0, 0.002 * h, F["waist_z"])
    P["chest"] = (0.0, -0.002 * h, F["chest_z"])
    P["neck_b"] = (0.0, -0.002 * h, F["neck_b_z"])
    P["neck_t"] = (0.0, -0.002 * h, F["neck_t_z"])
    aw = F["shoulder_w"] * sx
    P["shoulder"] = [(-aw * 0.5, -0.002 * h, F["shoulder_z"]),
                     (aw * 0.5, -0.002 * h, F["shoulder_z"])]
    # 手臂：略垂 + 肘微屈，左右不对称（避免僵直对称）
    asym = (0.012, -0.020)
    P["elbow"] = [None, None]
    P["wrist"] = [None, None]
    for i, sgn in enumerate((-1, 1)):
        sh = P["shoulder"][i]
        ex = sh[0] + sgn * F["arm_out"]
        ey = sh[1] - (0.012 + asym[i] * 0.4) * h
        ez = sh[2] - F["upper_arm_len"]
        P["elbow"][i] = (ex, ey, ez)
        wx = ex + sgn * 0.011 * h
        wy = ey - (0.024 - asym[i] * 0.6) * h
        wz = ez - F["forearm_len"]
        P["wrist"][i] = (wx, wy, wz)
    P["hand_r"] = P["wrist"][1]
    P["hand_l"] = P["wrist"][0]
    hc_z = F["head_c_z"]
    hh_ = F["head_h"]
    P["head_c"] = (0.0, -0.002 * h, hc_z)
    P["head_z0"] = hc_z - hh_ * 0.46
    P["head_z1"] = hc_z + hh_ * 0.54
    # 颈顶必须与下颌重叠，避免头颈断开（各变体通用）
    P["neck_t"] = (P["neck_t"][0], P["neck_t"][1],
                   max(P["neck_t"][2], P["head_z0"] + 0.006 * h))
    P["hem_z"] = F["hem_z"]
    return P


ZH = dict(
    skin_c=PALETTE["skin"], hair_c=PALETTE["hair"],
    cloth_a_c=PALETTE["cloth_a"], cloth_b_c=PALETTE["cloth_b"],
    leather_c=PALETTE["leather"], wood_c=PALETTE["wood"],
    tusk_c=(0.80, 0.76, 0.64), eye_c=PALETTE["eye"],
    wrap_c=(0.30, 0.21, 0.14),
)


def F_of(**kw):
    """基准比例：全部按「身高 1.0」归一（build_joints 里一次 × h）。"""
    f = dict(
        # 人体测量比例（身高 1.0；7.5 头身）：肩 0.82、髋 0.53、膝 0.285、踝 0.039
        sx=1.0, ankle_z=0.039, foot_len=0.135, foot_w=0.062,
        leg_x=0.050, knee_z=0.285, hip_x=0.052, hip_z=0.530,
        waist_z=0.600, chest_z=0.720, neck_b_z=0.815, neck_t_z=0.855,
        head_c_z=0.928, head_h=0.1333, head_w=0.082, head_d=0.098,
        shoulder_z=0.820, shoulder_w=0.160, arm_out=0.010,
        upper_arm_len=0.186, forearm_len=0.146, hand_len=0.105,
        upper_arm_r=0.0300, forearm_r=0.0245, hand_w=0.040,
        thigh_r=0.0336, shin_r=0.0287,
        neck_r=0.0270, chest=1.0, waist=1.0, head_scale=1.0,
        hem_frac=0.33, hair_cap_k=0.40,
    )
    f.update(kw)
    return f


# ================================================================ 变体
def variant_cfg(key):
    """返回每件的骨架比例 + 造型开关 + 目标身高（h 为脚底→轮廓顶）。"""
    # 所有 *_z/*_len/半径 都是「身高 1.0」的分数；几何一律在 h=1.725 的基准身高下建，
    # 变体差异只体现在这些分数上（不是整体缩放），最后再统一归一化到 target_h。
    common = dict(
        villager_m=dict(h=1.725, target_h=1.725,
                        body=dict(sx=1.045, chest=1.02, waist=1.0,
                                  head_h=0.1333, head_w=0.0835, head_d=0.100,
                                  shoulder_w=0.160, arm_out=0.010,
                                  hip_x=0.052, leg_x=0.050,
                                  hem_frac=0.33),
                        look=dict(skirt=True, skirt_flare=1.06,
                                  tufts=6, feather=True, headband=True, hood=False),
                        label="成年男性村民"),
        villager_f=dict(h=1.605, target_h=1.605,
                        body=dict(sx=0.94, chest=0.94, waist=0.86,
                                  head_h=0.137, head_w=0.0825, head_d=0.0975,
                                  shoulder_w=0.173, arm_out=0.010,
                                  hip_x=0.056, leg_x=0.048,
                                  waist_z=0.605, chest_z=0.715,
                                  neck_b_z=0.812, neck_t_z=0.852,
                                  head_c_z=0.926, shoulder_z=0.812,
                                  hem_frac=0.075),
                        look=dict(skirt=True, skirt_flare=1.12,
                                  tufts=6, long_hair=True, shawl=True,
                                  headband=True, hair_cap_k=0.42),
                        label="成年女性村民"),
        elder=dict(h=1.645, target_h=1.645,
                   body=dict(sx=1.0, chest=0.97, waist=0.98,
                             head_h=0.140, head_w=0.0845, head_d=0.100,
                             shoulder_w=0.159, arm_out=0.012,
                             shoulder_z=0.806,
                             neck_b_z=0.800, neck_t_z=0.842,
                             head_c_z=0.918, hunch=1.0,
                             hip_x=0.052, leg_x=0.052, hem_frac=0.30),
                   look=dict(skirt=True, skirt_flare=1.02,
                             tufts=5, hood=True, staff=True),
                   label="长者"),
        child=dict(h=1.100, target_h=1.100,
                   body=dict(sx=1.0, chest=0.90, waist=0.92,
                             head_h=0.222, head_w=0.135, head_d=0.150,
                             shoulder_w=0.160, shoulder_z=0.712,
                             neck_b_z=0.740, neck_t_z=0.790,
                             head_c_z=0.880, chest_z=0.630,
                             waist_z=0.520, hip_z=0.450,
                             hip_x=0.052, leg_x=0.052,
                             knee_z=0.255, ankle_z=0.036,
                             foot_len=0.150, foot_w=0.072,
                             arm_out=0.012, upper_arm_len=0.160,
                             forearm_len=0.130, hand_len=0.100,
                             upper_arm_r=0.033, forearm_r=0.028,
                             hand_w=0.048, thigh_r=0.042, shin_r=0.036,
                             neck_r=0.034, hair_cap_k=0.44,
                             hem_frac=0.45),
                   look=dict(skirt=True, skirt_flare=0.95,
                             tufts=7, tunic=False),
                   label="儿童"),
        boar=dict(h=1.0, target_shoulder_z=0.85,
                  body=dict(),
                  look=dict(),
                  label="野猪类生物"),
    )
    return common[key]


def hunch_y(z_frac, amt):
    """驼背：随高度（0=脚 1=头顶）的 Y 偏移（负 = 前倾）。"""
    if not amt:
        return 0.0
    return -amt * 0.052 * max(0.0, (z_frac - 0.60) / 0.40) ** 1.15


def apply_hunch(P, amt):
    if not amt:
        return P
    h = P["h"]
    scale = h * 1.0
    for k in ("pelvis", "waist", "chest", "neck_b", "neck_t", "head_c"):
        p = P[k]
        zf = p[2] / h
        P[k] = (p[0], p[1] + hunch_y(zf, amt) * scale, p[2])
    for i in (0, 1):
        for key in ("shoulder", "elbow", "wrist", "knee", "hip", "ankle"):
            p = P[key][i]
            zf = p[2] / h
            P[key][i] = (p[0], p[1] + hunch_y(zf, amt) * scale, p[2])
    P["head_z0"] += hunch_y(P["head_z0"] / h, amt) * scale
    P["head_z1"] += hunch_y(P["head_z1"] / h, amt) * scale
    return P


# ================================================================ 野猪
def build_boar(mesh, mats, seed):
    """四足野猪：肩高 0.80–0.90 m，有獠牙 + 背鬃。"""
    grain = mats["grain"]
    hoof = mats["hoof"]
    tusk = mats["tusk"]
    Z = ZH
    body_c = (0.37, 0.31, 0.24)
    # 截面 = (px 前进, py 侧偏, z 中心, 竖向半高, 侧向半宽)，米（归一化前）。
    # 注意 tube 的第 4/5 槽是**半尺寸**；背脊上沿 = z 中心 + 竖向半高。
    BODY = [(-0.500, 0.030, 0.500, 0.170, 0.140),   # 尾根
            (-0.320, 0.020, 0.520, 0.195, 0.175),   # 后臀
            (-0.100, 0.008, 0.525, 0.210, 0.192),   # 中腹
            (0.120, 0.000, 0.520, 0.215, 0.198),    # 胸最宽
            (0.280, -0.004, 0.515, 0.210, 0.188),   # 肩
            (0.380, -0.012, 0.540, 0.180, 0.160)]   # 颈根
    HEAD = [(0.400, -0.015, 0.575, 0.170, 0.150),   # 颈
            (0.520, -0.030, 0.615, 0.150, 0.135),   # 颅
            (0.620, -0.050, 0.640, 0.115, 0.100),   # 前颅
            (0.730, -0.072, 0.640, 0.078, 0.072),   # 吻
            (0.840, -0.086, 0.625, 0.048, 0.045)]   # 鼻端
    allsec = BODY + HEAD
    v, fc = tube(allsec, n=6, phase=math.pi / 6.0)

    def back_top(x):
        """背脊上沿 z（鬃毛贴体用）。"""
        xs = [s[0] for s in BODY]
        tp = [s[2] + s[3] for s in BODY]
        if x <= xs[0]:
            return tp[0]
        for i in range(len(xs) - 1):
            if x <= xs[i + 1]:
                u = (x - xs[i]) / (xs[i + 1] - xs[i])
                return tp[i] * (1.0 - u) + tp[i + 1] * u
        return tp[-1]

    def col(vv):
        # 背部更暗（鬃毛根部）、腹部浅。
        # 注意：这里返回的是**乘法器**（最终色 = 材质本色 × 此值），不是绝对色；
        # 写绝对色会再乘一次本色 → 最终接近黑（曾踩过）。
        t = clamp01((vv[2] - 0.38) / 0.36)
        base = [1.0 - 0.22 * t, 1.0 - 0.20 * t, 1.0 - 0.18 * t]
        if vv[0] > 0.36:                     # 头部略深、偏暖
            base = [0.86, 0.76, 0.70]
        if vv[0] > 0.74:                     # 鼻端深色
            base = [0.62, 0.58, 0.56]
        return (clamp01(base[0]), clamp01(base[1]), clamp01(base[2]))
    mesh.add_world(grain, v, fc, colors=col)
    # 鼻端圆盘 + 鼻孔
    nz = 0.625
    v, fc = box((0.865, -0.086, nz), (0.062, 0.030, 0.075),
                taper_x=(1.0, 0.8), taper_y=(1.0, 0.8))
    mesh.add_world(mats["skin"], v, fc, colors=flat((0.62, 0.52, 0.48)))
    # 眼睛（挂 hair 材质，避免出现缺 COLOR_0 的 primitive）
    for sgn in (1, -1):
        v, fc = box((0.665, -0.058 + sgn * 0.082, 0.672),
                    (0.020, 0.016, 0.018))
        mesh.add_world(mats["hair"], v, fc, colors=(0.50, 0.50, 0.50))
    # 耳朵（前倾三角片）
    for sgn in (1, -1):
        v, fc = box_between((0.520, -0.030 + sgn * 0.085, 0.700),
                            (0.430, -0.085 + sgn * 0.112, 0.792),
                            0.012, 0.062, up=(1.0, 0.0, 0.0))
        mesh.add_world(grain, v, fc, colors=flat((0.72, 0.68, 0.66)))
    # 獠牙（自下颌向前上翘）
    for sgn in (1, -1):
        v, fc = box_between((0.748, -0.074 + sgn * 0.050, 0.600),
                            (0.838, -0.092 + sgn * 0.056, 0.688),
                            0.030, 0.026, up=(0.0, 0.0, 1.0))
        mesh.add_world(tusk, v, fc, colors=flat((0.95, 0.94, 0.92)))
    # 背鬃（一列后倾尖刺，根部贴背脊）
    rng = random.Random(seed + 31)
    for i in range(13):
        x = -0.44 + i * 0.058
        zb = back_top(x) - 0.020
        ln = 0.055 + 0.085 * math.sin(clamp01((x + 0.50) / 0.80) * math.pi)
        ln *= rng.uniform(0.85, 1.15)
        a, b = (x, 0.012, zb), (x - 0.048, 0.058 + ln * 0.45, zb + ln)
        v, fc = box_between(a, b, 0.030, 0.026, up=(0.0, 1.0, 0.0))
        mesh.add_world(mats["hair"], v, fc,
                       colors=color_fn((flat((0.95, 0.92, 0.90)),
                                        flat((0.78, 0.74, 0.72)))))
    # 尾
    v, fc = tube([(-0.500, 0.030, 0.620, 0.026, 0.026),
                  (-0.580, 0.060, 0.560, 0.020, 0.020),
                  (-0.640, 0.090, 0.500, 0.014, 0.014)], n=5)
    mesh.add_world(grain, v, fc, colors=flat((0.85, 0.82, 0.80)))
    v, fc = box((-0.660, 0.100, 0.470), (0.040, 0.040, 0.055),
                taper_x=(1.0, 0.4), taper_y=(1.0, 0.4))
    mesh.add_world(mats["hair"], v, fc, colors=flat((0.80, 0.76, 0.74)))
    # 四足
    legs = [(0.28, 0.105, 0.95), (0.28, -0.105, 0.92),
            (-0.34, 0.105, 0.90), (-0.34, -0.105, 0.88)]
    for i, (x, y, w) in enumerate(legs):
        top = (x, y * 0.9, 0.660)
        knee = (x + (0.02 if i < 2 else -0.015), y * 0.95, 0.360)
        an = (x + (0.015 if i < 2 else -0.010), y * 0.98, 0.095)
        v, fc = box_between(top, knee, 0.105 * w, 0.115 * w,
                            up=(0.0, 1.0, 0.0), h1=0.075, d1=0.082)
        mesh.add_world(grain, v, fc, colors=color_fn(
            (flat((0.88, 0.85, 0.83)), flat((0.96, 0.93, 0.91)))))
        v, fc = box_between(knee, an, 0.070, 0.075, up=(0.0, 1.0, 0.0),
                            h1=0.058, d1=0.062)
        mesh.add_world(grain, v, fc, colors=flat((0.78, 0.75, 0.73)))
        v, fc = box((an[0], an[1] - 0.010, 0.045),
                    (0.070, 0.098, 0.090), taper_y=(1.0, 0.86))
        mesh.add_world(grain, v, fc, colors=flat((0.62, 0.58, 0.55)))
        v, fc = box((an[0], an[1] - 0.014, 0.026), (0.072, 0.092, 0.052))
        mesh.add_world(hoof, v, fc, colors=flat((0.94, 0.92, 0.90)))
    # 面朝 −Y：造型轴 +X（前进）→ 世界 −Y，造型侧向 +Y → 世界 +X。
    for g in mesh.groups.values():
        g["verts"] = [(v[1], -v[0], v[2]) for v in g["verts"]]
    return dict(shoulder_z=0.735, back_z=0.735)


# ================================================================ 场景
def clear_scene():
    for obj in list(bpy.data.objects):
        bpy.data.objects.remove(obj, do_unlink=True)
    for coll in (bpy.data.meshes, bpy.data.curves, bpy.data.materials,
                 bpy.data.lights, bpy.data.cameras):
        for block in list(coll):
            coll.remove(block)


def ao_list_for(P):
    """腋下 / 颈下 / 腰褶 的 AO 球（世界坐标）。"""
    hc = P["head_c"]
    hz0 = P["head_z0"]
    chest = P["chest"]
    waist = P["waist"]
    out = []
    for i in (0, 1):
        sh = P["shoulder"][i]
        out.append(settle_ao(None, (sh[0] + (-1 if i == 0 else 1) * 0.030,
                                    sh[1], sh[2] - 0.035), 0.085, 0.60))
    out.append(settle_ao(None, (0.0, 0.0, hz0 + 0.015), 0.075, 0.66))
    out.append(settle_ao(None, (0.0, 0.0, waist[2]), 0.090, 0.72))
    return out


def mesh_bounds():
    """当前场景可见网格（不含预览地面、不含描边壳）的 (minz, maxz)。

    必须跳过 hide_render 的描边壳，否则壳比本体多凸出 ~0.01 m，
    归一化会把「可见脚底」抬到 z>0（野猪曾因此 base=0.0103）。
    """
    lo, hi = 1e9, -1e9
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH" or obj.hide_render:
            continue
        if obj.name.startswith("CH_Ground"):
            continue
        for vtx in obj.data.vertices:
            z = vtx.co.z
            lo = min(lo, z); hi = max(hi, z)
    if lo > hi:
        return 0.0, 0.0
    return lo, hi


def vcol_range():
    """所有 COLOR_0 的 RGB 极值 + 每顶点明度（最亮通道）极值（验收用；必须 ≤1.0 且 ≥0）。"""
    lo, hi = 1e9, -1e9
    llo, lhi = 1e9, -1e9
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH":
            continue
        ca = obj.data.color_attributes.get("Col")
        if ca is None:
            continue
        for d in ca.data:
            c = d.color
            for x in (c[0], c[1], c[2]):
                lo = min(lo, x); hi = max(hi, x)
            m = c[0] if c[0] > c[1] else c[1]
            m = m if m > c[2] else c[2]
            llo = min(llo, m); lhi = max(lhi, m)
    if lo > hi:
        return 0.0, 0.0, 0.0, 0.0
    return lo, hi, llo, lhi


# ============================================================
#  骨骼 / 蒙皮 / 动作（让角色能走能站，Godot 侧按速度播放）
# ============================================================

def _kp(p, k, mn):
    """P 空间（脚底 z=0、面朝 -Y）→ 归一化后的场景空间。"""
    return Vector((p[0] * k, p[1] * k, (p[2] - mn) * k))


def build_rig(P, k, mn, name="CH_Rig"):
    """按 build_joints 的关节坐标建人形骨架（19 骨：髋/脊/胸/头 + 四肢 3 段）。"""
    h = P["h"]
    f = P["f"]
    arm = bpy.data.armatures.new(name)
    obj = bpy.data.objects.new(name, arm)
    bpy.context.scene.collection.objects.link(obj)
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    bpy.ops.object.mode_set(mode='EDIT')
    eb = arm.edit_bones

    def mk(nm, head, tail, parent=None, connect=False):
        b = eb.new(nm)
        b.head = _kp(head, k, mn)
        b.tail = _kp(tail, k, mn)
        if (b.tail - b.head).length < 1e-4:
            b.tail = b.head + Vector((0.0, 0.0, 0.01))
        if parent is not None:
            b.parent = eb[parent]
            b.use_connect = bool(connect)
        return b

    hipz = P["hip"][0][2]
    mk("hips", (0.0, 0.0, hipz), (0.0, 0.0, P["waist"][2]))
    mk("spine", (0.0, 0.0, P["waist"][2]), (0.0, 0.0, P["chest"][2]), "hips", True)
    mk("chest", (0.0, 0.0, P["chest"][2]), (0.0, 0.0, P["neck_b"][2]), "spine", True)
    mk("head", (0.0, 0.0, P["neck_b"][2]),
       (0.0, 0.0, max(P["head_z1"], P["neck_b"][2] + 0.10 * h)), "chest", True)
    for i, sfx in ((0, ".R"), (1, ".L")):
        sh = P["shoulder"][i]; el = P["elbow"][i]; wr = P["wrist"][i]
        mk("upperarm" + sfx, sh, el, "chest")
        mk("forearm" + sfx, el, wr, "upperarm" + sfx, True)
        mk("hand" + sfx, wr, (wr[0], wr[1] - 0.004 * h, wr[2] - f["hand_len"] * 0.95),
           "forearm" + sfx, True)
        hp = P["hip"][i]; kn = P["knee"][i]; an = P["ankle"][i]
        mk("thigh" + sfx, hp, kn, "hips")
        mk("shin" + sfx, kn, an, "thigh" + sfx, True)
        mk("foot" + sfx, an, (an[0], an[1] - f["foot_len"] * 0.78, an[2] - 0.015 * h),
           "shin" + sfx, True)
    bpy.ops.object.mode_set(mode='OBJECT')
    obj.select_set(False)
    return obj


def _bone_axis(pb, world_axis):
    """把世界轴换算到骨骼局部空间（绑定姿态就是世界朝向）。"""
    m = pb.bone.matrix_local.to_3x3()
    return (m.inverted() @ Vector(world_axis)).normalized()


def _pose(pb, *rots):
    q = Quaternion((1.0, 0.0, 0.0, 0.0))
    for (axis, ang) in rots:
        if abs(ang) < 1e-9:
            continue
        q = q @ Quaternion(_bone_axis(pb, axis), ang)
    pb.rotation_mode = 'QUATERNION'
    pb.rotation_quaternion = q


def skin_scene(rig_obj):
    """所有网格挂 Armature 修改器；描边壳从本体复制顶点组（同序同顶点数）。"""
    meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    for o in meshes:
        if o.name.endswith("_Outline"):
            src = bpy.context.scene.objects.get(o.name[:-len("_Outline")])
            if src is not None:
                for v in src.data.vertices:
                    for ge in v.groups:
                        nm = src.vertex_groups[ge.group].name
                        g = o.vertex_groups.get(nm) or o.vertex_groups.new(name=nm)
                        g.add([v.index], ge.weight, 'REPLACE')
        m = o.modifiers.new("Armature", 'ARMATURE')
        m.object = rig_obj
        m.use_vertex_groups = True
        o.parent = rig_obj
        o.matrix_parent_inverse = rig_obj.matrix_world.inverted()


def _new_action(rig, name):
    if rig.animation_data is None:
        rig.animation_data_create()
    act = bpy.data.actions.new(name)
    act.use_fake_user = True
    rig.animation_data.action = act
    return act


def make_walk_action(rig, fps=24, nframes=24):
    """走路：两腿反相摆动 + 摆臂 + 躯干反向扭动 + 髋部轻微起伏。"""
    act = _new_action(rig, "walk")
    pb = rig.pose.bones
    A = math.radians(25.0)     # 大腿摆幅
    K = math.radians(46.0)     # 摆腿期膝弯
    AR = math.radians(17.0)    # 摆臂幅度
    for fi in range(nframes + 1):
        ph = 2.0 * math.pi * fi / nframes
        sn = math.sin(ph)
        cs = math.cos(ph)
        # 每帧先把所有骨骼复位，避免「上一帧/上一个动作的残留姿态」被写进关键帧
        for p in pb:
            p.rotation_quaternion = (1.0, 0.0, 0.0, 0.0)
        # 腿（绕世界 X 轴，正角向后）
        _pose(pb["thigh.L"], ((1, 0, 0), -A * sn))
        _pose(pb["thigh.R"], ((1, 0, 0), +A * sn))
        kl = K * max(0.0, cs) ** 1.2 + math.radians(13.0) * max(0.0, -sn) ** 3 \
            + math.radians(4.0)
        kr = K * max(0.0, -cs) ** 1.2 + math.radians(13.0) * max(0.0, sn) ** 3 \
            + math.radians(4.0)
        _pose(pb["shin.L"], ((1, 0, 0), kl))
        _pose(pb["shin.R"], ((1, 0, 0), kr))
        _pose(pb["foot.L"], ((1, 0, 0), math.radians(-9.0) * max(0.0, cs)))
        _pose(pb["foot.R"], ((1, 0, 0), math.radians(-9.0) * max(0.0, -cs)))
        # 手臂（与同侧腿反相）+ 手肘微弯
        _pose(pb["upperarm.L"], ((1, 0, 0), +AR * sn), ((0, 1, 0), math.radians(-3.0)))
        _pose(pb["upperarm.R"], ((1, 0, 0), -AR * sn), ((0, 1, 0), math.radians(3.0)))
        _pose(pb["forearm.L"], ((1, 0, 0), math.radians(-14.0) - math.radians(8.0) * sn))
        _pose(pb["forearm.R"], ((1, 0, 0), math.radians(-14.0) + math.radians(8.0) * sn))
        # 躯干：前倾 + 反向扭转
        _pose(pb["spine"], ((1, 0, 0), math.radians(-4.0)), ((0, 0, 1), math.radians(4.0) * sn))
        _pose(pb["chest"], ((0, 0, 1), math.radians(3.0) * sn))
        _pose(pb["head"], ((1, 0, 0), math.radians(3.0)), ((0, 0, 1), math.radians(-3.0) * sn))
        _pose(pb["hips"], ((0, 1, 0), math.radians(2.5) * sn), ((0, 0, 1), math.radians(-3.0) * sn))
        rig.location = Vector((0.0, 0.0, -0.012 * (0.5 - 0.5 * math.cos(2.0 * ph))))
        rig.rotation_euler = (0.0, 0.0, math.radians(2.0) * sn)
        for p in pb:
            p.keyframe_insert("rotation_quaternion", frame=fi, group=p.name)
        rig.keyframe_insert("location", frame=fi)
        rig.keyframe_insert("rotation_euler", frame=fi)
    act.frame_range  # noqa: B018  (触发缓存更新)
    return act


def make_idle_action(rig, fps=24, nframes=48):
    """站立待机：呼吸起伏 + 轻微重心左右 + 头部微动。"""
    act = _new_action(rig, "idle")
    pb = rig.pose.bones
    for fi in range(nframes + 1):
        ph = 2.0 * math.pi * fi / nframes
        sn = math.sin(ph)
        br = math.sin(ph * 2.0)
        # 每帧先把所有骨骼复位：腿/手不再跟着 walk 的残留姿态走
        for p in pb:
            p.rotation_quaternion = (1.0, 0.0, 0.0, 0.0)
        _pose(pb["spine"], ((1, 0, 0), math.radians(-1.2) + math.radians(1.4) * br),
              ((0, 1, 0), math.radians(0.9) * sn))
        _pose(pb["chest"], ((1, 0, 0), math.radians(-0.8) * br),
              ((0, 0, 1), math.radians(1.2) * sn))
        _pose(pb["head"], ((0, 1, 0), math.radians(1.6) * sn),
              ((1, 0, 0), math.radians(-1.0) * br))
        _pose(pb["upperarm.L"], ((1, 0, 0), math.radians(1.6) * sn),
              ((0, 1, 0), math.radians(-1.2) - math.radians(1.0) * br))
        _pose(pb["upperarm.R"], ((1, 0, 0), math.radians(1.6) * sn),
              ((0, 1, 0), math.radians(1.2) + math.radians(1.0) * br))
        _pose(pb["forearm.L"], ((1, 0, 0), math.radians(-7.0) - math.radians(2.0) * br))
        _pose(pb["forearm.R"], ((1, 0, 0), math.radians(-7.0) + math.radians(2.0) * br))
        _pose(pb["hips"], ((0, 1, 0), math.radians(0.8) * sn))
        rig.location = Vector((0.0, 0.0, -0.004 * (0.5 - 0.5 * br)))
        for p in pb:
            p.keyframe_insert("rotation_quaternion", frame=fi, group=p.name)
        rig.keyframe_insert("location", frame=fi)
    return act


def build_character(key, seed, render_paths=None, export_path=None, stats=False):
    t0 = time.time()
    cfg = variant_cfg(key)
    V = dict(cfg["look"])
    V["seed"] = seed
    f = F_of(**cfg["body"])
    # 人类几何一律在 h=1.725 基准身高下建（躯干/头等绝对米常量都按该身高调校），
    # 变体差异只体现在分数化比例里；最后的 k 归一化负责落到 target_h（等比缩放不改形）。
    h = 1.725 if key != "boar" else 1.0
    if cfg["look"].get("hem_frac") is not None:
        f["hem_frac"] = cfg["look"]["hem_frac"]
    clear_scene()
    mats = build_materials()
    mesh = MeshBatch(seed=seed)
    # 一级细分：把方块化图元抬进 1200-3000 tri 区间（五官/腰饰等细节件在 build_human 内临时关掉）
    mesh.sub = int(cfg.get("sub", 1))
    P = build_joints(f, h)
    P["seed"] = seed
    if f.get("hunch"):
        apply_hunch(P, f["hunch"])
    P.update(ZH)
    # 躯干/裙摆的混合权重需要关节高度（在 flush 建顶点组时用到，必须先设）
    mesh.bone_z = dict(hip=P["hip"][0][2], waist=P["waist"][2],
                       chest=P["chest"][2], neck=P["neck_b"][2],
                       hem=P.get("hem_z", P["waist"][2] - 0.10))
    info = {}
    if key == "boar":
        info = build_boar(mesh, mats, seed)
        objs = mesh.flush(ao=[settle_ao(None, (0.0, 0.02, 0.44), 0.22, 0.70)])
    else:
        build_human(mesh, mats, P, V)
        if V.get("staff"):
            build_staff(mesh, mats, P, V)
        objs = mesh.flush(ao=ao_list_for(P))
    # 反壳描边
    hw = 0.011 * (h / 1.7) if key != "boar" else 0.010
    for obj in objs:
        mkey = obj.data.materials[0].name.replace("CH_", "")
        if mkey in ("eye",):
            continue
        w = HULL_W.get(mkey, 0.009) * (h / 1.7 if key != "boar" else 1.0)
        add_inverted_hull(obj, mats["outline"], w)
    # ---------------- 规格归一：脚底贴 z=0，并把总高（或肩高）精确落到目标值
    tgt = cfg.get("target_h")
    tgt_sh = cfg.get("target_shoulder_z")
    _mn, _mx = mesh_bounds()
    hh_now = _mx - _mn
    if tgt and hh_now > 1e-6:
        k = tgt / hh_now
    elif tgt_sh and info.get("shoulder_z", 0.0) > 1e-6:
        k = tgt_sh / info["shoulder_z"]
    else:
        k = 1.0
    if abs(_mn) > 1e-6:
        for obj in bpy.context.scene.objects:
            if obj.type == "MESH" and not obj.name.startswith("CH_Ground"):
                for vtx in obj.data.vertices:
                    vtx.co.z -= _mn
    if abs(k - 1.0) > 1e-6:
        for obj in bpy.context.scene.objects:
            if obj.type == "MESH" and not obj.name.startswith("CH_Ground"):
                for vtx in obj.data.vertices:
                    vtx.co.x *= k
                    vtx.co.y *= k
                    vtx.co.z *= k
    if key == "boar":
        info["shoulder_z"] = round(info["shoulder_z"] * k, 4)
    # ---------------- 骨骼：建人形骨架 → 网格挂修改器 → 走路 / 待机动作
    if key != "boar":
        rig = build_rig(P, k, _mn, name=f"CH_{key}_Rig")
        skin_scene(rig)
        make_walk_action(rig)
        make_idle_action(rig)
    # ---------------- 统计（排除预览地面）
    minx = miny = minz = 1e9
    maxx = maxy = maxz = -1e9
    tris = 0
    nv = 0
    used_mats = set()
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH" or obj.hide_render:
            continue
        if obj.name.startswith("CH_Ground"):
            continue
        obj.data.update()
        nv += len(obj.data.vertices)
        tris += sum(max(0, len(p.vertices) - 2) for p in obj.data.polygons)
        for m in obj.data.materials:
            if m and not m.name.endswith("_Outline"):
                used_mats.add(m.name)
        for vtx in obj.data.vertices:
            c = vtx.co
            minx = min(minx, c.x); maxx = max(maxx, c.x)
            miny = min(miny, c.y); maxy = max(maxy, c.y)
            minz = min(minz, c.z); maxz = max(maxz, c.z)
    vlo, vhi, llo, lhi = vcol_range()
    box_ = dict(min=(round(minx, 4), round(miny, 4), round(minz, 4)),
                max=(round(maxx, 4), round(maxy, 4), round(maxz, 4)))
    res = dict(key=key, label=cfg["label"], height=round(maxz - minz, 4),
               top=round(maxz, 4), bottom=round(minz, 4),
               width=round(maxx - minx, 4), depth=round(maxy - miny, 4),
               bbox=box_, tris=tris, verts=nv,
               mats=len(used_mats), mat_names=sorted(used_mats),
               vcol=vlo, vcol_max=vhi, vcol_lum=(llo, lhi))
    if key == "boar":
        res["shoulder_z"] = info["shoulder_z"]
    _sh = f" sh={info['shoulder_z']:.3f}" if key == "boar" else ""
    print(f"[game_char] {key} h={res['height']:.3f} top={maxz:.3f} base={minz:.4f} "
          f"tris={tris} verts={nv} mats={len(used_mats)} vcol=[{vlo:.3f},{vhi:.3f}] "
          f"lum=[{llo:.3f},{lhi:.3f}]{_sh} "
          f"span=({maxx - minx:.2f},{maxy - miny:.2f}) "
          f"mats:{','.join(sorted(m.replace('CH_', '') for m in used_mats))}")
    # 预览
    if render_paths:
        add_ground(mats, mesh, max(maxx - minx, maxy - miny) * 0.9 + 1.0)
        for (_lbl, path, dist_x, az, el, tz, res_px) in render_paths:
            render_shot(path, max(maxx - minx, maxy - miny, maxz - minz),
                        dist_x, az, el, tz, res_px)
            print(f"[game_char] rendered {path}")
    # 导出
    if export_path:
        for obj in list(bpy.context.scene.objects):
            if obj.type in ("CAMERA", "LIGHT") or obj.name.startswith("CH_Ground"):
                bpy.data.objects.remove(obj, do_unlink=True)
        os.makedirs(os.path.dirname(os.path.abspath(export_path)), exist_ok=True)
        flatten_vcol_for_export()
        bpy.ops.export_scene.gltf(filepath=export_path, export_format="GLB",
                                 export_apply=False, use_selection=False,
                                 export_animations=True,
                                 export_animation_mode="ACTIONS",
                                 export_skins=True,
                                 export_yup=True)
        print(f"[game_char] exported {export_path}")
    print(f"[game_char] done {key} in {time.time() - t0:.1f}s")
    return res


def add_ground(mats, mesh, radius):
    mat = make_mat("CH_Ground", (0.30, 0.33, 0.22), vcol=False)
    v, f = box((0.0, 0.0, -0.012), (radius * 2.0, radius * 2.0, 0.024))
    mesh.add_world(mat, v, f)
    return mat


def render_shot(path, span, dist_x, az, el, tz, res):
    """在已有场景里放相机（复用 shot_glb.py 的球坐标与光照思路）。"""
    sc = bpy.context.scene
    for obj in list(bpy.context.scene.objects):
        if obj.type in ("CAMERA", "LIGHT"):
            bpy.data.objects.remove(obj, do_unlink=True)
    objs = [o for o in sc.objects if o.type == "MESH" and not o.hide_render
            and "Ground" not in o.name]
    lo = Vector((1e9, 1e9, 1e9)); hi = Vector((-1e9, -1e9, -1e9))
    for ob in objs:
        for c in ob.bound_box:
            w = ob.matrix_world @ Vector(c)
            lo = Vector((min(lo.x, w.x), min(lo.y, w.y), min(lo.z, w.z)))
            hi = Vector((max(hi.x, w.x), max(hi.y, w.y), max(hi.z, w.z)))
    ctr = (lo + hi) * 0.5
    h_ = hi.z - lo.z
    spn = max(hi.x - lo.x, hi.y - lo.y)
    azr, elr = math.radians(az), math.radians(el)
    tgt = Vector((ctr.x, ctr.y, lo.z + (tz if tz >= 0 else h_ * 0.45)))
    dist = max(spn, h_) * dist_x + 0.35
    cd = bpy.data.cameras.new("CH_Cam")
    cd.lens = 40.0
    cd.clip_start = 0.02
    cam = bpy.data.objects.new("CH_Cam", cd)
    cam.location = tgt + Vector((math.cos(elr) * math.cos(azr) * dist,
                                 math.cos(elr) * math.sin(azr) * dist,
                                 math.sin(elr) * dist))
    cam.rotation_euler = (tgt - cam.location).to_track_quat('-Z', 'Y').to_euler()
    sc.collection.objects.link(cam)
    sc.camera = cam
    for (nm, en, colr, rot) in (("Sun", 4.6, (1.0, 0.93, 0.80), (35, 0, 40)),
                                ("Fill", 1.0, (0.76, 0.84, 1.0), (55, 0, -150)),
                                ("Rim", 1.4, (1.0, 0.96, 0.90), (-25, 0, 190))):
        li = bpy.data.lights.new(nm, "SUN")
        li.energy = en
        li.color = colr
        ob = bpy.data.objects.new(nm, li)
        ob.rotation_euler = (math.radians(rot[0]), math.radians(rot[1]),
                             math.radians(rot[2]))
        sc.collection.objects.link(ob)
    if sc.world is None:
        sc.world = bpy.data.worlds.new("CH_World")
    sc.world.use_nodes = True
    bg = sc.world.node_tree.nodes.get("Background")
    if bg:
        bg.inputs[0].default_value = (0.78, 0.80, 0.82, 1.0)
        bg.inputs[1].default_value = 1.0
    engines = [i.identifier for i in
               bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items]
    sc.render.engine = ("BLENDER_EEVEE_NEXT" if "BLENDER_EEVEE_NEXT" in engines
                        else "BLENDER_EEVEE")
    try:
        sc.eevee.use_gtao = True
        sc.eevee.gtao_distance = 0.6
    except Exception:
        pass
    sc.render.film_transparent = False
    sc.render.resolution_x = sc.render.resolution_y = res
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)


# ================================================================ 统计（GLB）
def stats_glb(path):
    if not os.path.isfile(path):
        print(f"[stats] MISSING {path}")
        return None
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=path)
    lo = Vector((1e9, 1e9, 1e9)); hi = Vector((-1e9, -1e9, -1e9))
    tris = verts = 0
    matnames = set()
    vmin, vmax = 1e9, -1e9
    for ob in bpy.context.scene.objects:
        if ob.type != "MESH":
            continue
        me = ob.data
        me.update()
        verts += len(me.vertices)
        tris += sum(max(0, len(p.vertices) - 2) for p in me.polygons)
        for m in me.materials:
            if m:
                matnames.add(m.name)
        ca = me.color_attributes.get("Col") or (
            me.color_attributes[0] if len(me.color_attributes) else None)
        if ca:
            for d in ca.data:
                vmin = min(vmin, d.color[0], d.color[1], d.color[2])
                vmax = max(vmax, d.color[0], d.color[1], d.color[2])
        for c in ob.bound_box:
            w = ob.matrix_world @ Vector(c)
            lo = Vector((min(lo.x, w.x), min(lo.y, w.y), min(lo.z, w.z)))
            hi = Vector((max(hi.x, w.x), max(hi.y, w.y), max(hi.z, w.z)))
    print(f"[stats] {os.path.basename(path)} tris={tris} verts={verts} "
          f"mats={len(matnames)} bbox_min=({lo.x:.3f},{lo.y:.3f},{lo.z:.3f}) "
          f"bbox_max=({hi.x:.3f},{hi.y:.3f},{hi.z:.3f}) "
          f"h={hi.z - lo.z:.3f} vcol=[{vmin:.3f},{vmax:.3f}] "
          f"names={sorted(matnames)}")
    return dict(tris=tris, verts=verts, mats=len(matnames), vmin=vmin, vmax=vmax,
                lo=tuple(round(v, 3) for v in lo), hi=tuple(round(v, 3) for v in hi))


# ================================================================ CLI
VARIANTS = ["villager_m", "villager_f", "elder", "child", "boar"]
SEEDS = {"villager_m": 1, "villager_f": 102, "elder": 203, "child": 304, "boar": 405}
CAMS = [("front", -90.0, 8.0, -1.0), ("side", 0.0, 8.0, -1.0),
        ("iso45", -58.0, 20.0, -1.0)]


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    variant = None
    do_all = False
    do_stats = False
    dry = False
    seed = None
    render_dir = None
    export_path = None
    export_dir = None
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--variant" and i + 1 < len(argv):
            variant = argv[i + 1]; i += 2
        elif a == "--all":
            do_all = True; i += 1
        elif a == "--stats":
            do_stats = True; i += 1
        elif a == "--dry":
            dry = True; i += 1
        elif a == "--seed" and i + 1 < len(argv):
            seed = int(argv[i + 1]); i += 2
        elif a == "--render" and i + 1 < len(argv):
            render_dir = None
            single_render = argv[i + 1]; i += 2
            render_dir = os.path.dirname(os.path.abspath(single_render))
        elif a == "--outdir" and i + 1 < len(argv):
            render_dir = argv[i + 1]; i += 2
        elif a == "--export" and i + 1 < len(argv):
            export_path = argv[i + 1]; i += 2
        elif a == "--export-dir" and i + 1 < len(argv):
            export_dir = argv[i + 1]; i += 2
        else:
            try:
                seed = int(a)
            except ValueError:
                print(f"[game_char] unknown arg {a!r}", file=sys.stderr)
                raise SystemExit(64)
            i += 1
    if variant == "all":
        do_all, variant = True, None
    if variant is not None and variant not in VARIANTS:
        print(f"[game_char] unknown --variant {variant!r}; legal={VARIANTS}",
              file=sys.stderr)
        raise SystemExit(64)

    if do_stats:
        for k in ([variant] if variant else VARIANTS):
            stats_glb(os.path.join(GODOT_ASSETS, k + ".glb"))
        return

    keys = VARIANTS if do_all else [variant or "villager_m"]
    if not do_all:
        keys = [keys[0]]
        if export_path is None and export_dir is None and render_dir is None:
            export_path = os.path.join(GODOT_ASSETS, keys[0] + ".glb")
    results = []
    for idx, k in enumerate(keys):
        sd = seed if seed is not None else SEEDS[k]
        if seed is not None and do_all:
            sd = seed + idx * 101
        rp = None
        if render_dir:
            rp = [(lbl, os.path.join(render_dir, f"{k}_{lbl}.png"), dx, az, el, tz, 560)
                  for (lbl, az, el, tz) in CAMS
                  for dx in (1.30,)]
        ep = export_path
        if export_dir:
            ep = os.path.join(export_dir, k + ".glb")
        if do_all and ep is None and render_dir is None:
            ep = None
        if dry:
            ep, rp = None, None
        results.append(build_character(k, sd, render_paths=rp, export_path=ep))
    print("\n[game_char] ===== 结果 =====")
    for r in results:
        print(f"  {r['key']:11s} h={r['height']:.3f} tris={r['tris']:5d} "
              f"verts={r['verts']:5d} mats={r['mats']} "
              f"bbox_min={r['bbox']['min']} bbox_max={r['bbox']['max']}")


if __name__ == "__main__":
    main()