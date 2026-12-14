"""小型游戏草丛生成器 — 异世界风 · 饥荒描边风 · 纯 bpy 管线。

与 game_tree.py 同一套技术栈（Inverted Hull 反壳描边 + 批处理合并 +
种子驱动 + 全 mesh 输出），尺度缩到游戏单位（0.3~1.0m 草簇）。

叶片为三列顶点（左缘 / 中脊 / 右缘）的弧弯 ribbon，中脊隆起形成 V 沟，
避免纸片感；每簇叶分内直外披两层。5 个变体与小树一一配套：

    verdant  苍翠禾草     ember    焰秋枯草     glowmoon 蓝月光草
    amethyst 紫晶草簇     blossom  绯花草簇

运行
====
    blender --background --factory-startup --python game_grass.py -- --all [--seed 1] [--outdir DIR]
    blender --background --factory-startup --python game_grass.py -- --variant glowmoon 7 --render out.png --export out.glb
"""

import colorsys
import copy
import math
import os
import random
import sys
import time

import bpy
from mathutils import Matrix, Vector, noise

# ================================================================ 基础参数

BASE_PARAMS = dict(
    h_range=(0.60, 0.90),     # 叶长范围（米；梢部二次下垂吃掉约 18%，净高≈0.55~0.72）
    n_blades=(26, 34),        # 每簇叶片数（26→34：远距离单丛才成"团"）
    width=0.0125,             # 叶片最大半宽（米；加宽 14% 补taper损失）
    segs=7,                   # 叶片沿长度分段
    bend=0.18,                # 弧弯量（相对叶长）
    droop=0.08,               # 叶尖下垂量（相对叶长）
    sway=0.04,                # S 形摆动（相对叶长）
    twist=0.70,               # 叶尖绕长轴最大扭转角（弧度）
    max_tilt=0.62,            # 外层叶最大倾角（弧度）
    h_falloff=0.42,           # 外层叶高度衰减比例
    base_spread=0.030,        # 叶基散布半径（米）
    base_sink=0.03,           # 叶基下沉地面以下（米），遮住汇聚黑块
    # ---- 结构改法 ①分蘖：一丛由 5~9 个分蘖基扇形抽出 ------------------
    tiller_n=(5, 9),          # 每丛分蘖数
    tiller_tilt=(0.17, 0.44), # 分蘖抽出倾角（10~25°）
    tiller_spread=0.052,      # 分蘖基散布半径（米）——脚盘变宽 → 远距离可读
    # ---- 结构改法 ②叶片弯曲：中段弧 + 梢部二次下垂（等效 3 段贝塞尔）---
    tip_knee=0.60,            # 梢部拐点 t
    tip_curl=0.14,            # 梢部外翻量（相对叶长）
    tip_drop=0.13,            # 梢部下垂量（相对叶长）
    # ---- 结构改法 ③叶宽根→梢变化 ------------------------------------
    w_base=0.45,              # 基部宽度（相对最宽）0 → 关闭（旧公式）
    w_peak=0.30,              # 最宽处 t
    # ---- 结构改法 ④随机倒伏 ------------------------------------------
    laid_p=0.10,              # 10% 叶片伏地（铺开脚盘轮廓）
    ao_base=0.60,             # 顶点色假 AO：贴地部分压暗到 60%（向上 ao_h 米回升）
    ao_h=0.24,
    noise_amp=0.012,          # 叶中线噪声扰动幅度（米）——顶点级几何噪声点
    noise_scale=9.0,          # 几何噪声频率（局部坐标）
    color_noise_amp=0.12,     # 色彩噪声：顶点亮度扰动幅度（倍数，≈±0.12）
    color_noise_scale=12.0,   # 色彩噪声频率（世界坐标）
    color_jitter=0.06,        # 单叶基础色调随机抖动（每通道 ±，产生色相微差）
    blade2_p=0.22,            # 次色叶（老叶）比例
    accent_p=0.0,             # 点缀色叶比例
    # 描边（饥荒风 Inverted Hull，草叶纤细，宽度小于树叶）
    outline_blade=0.0028,
    outline_deco=0.0035,
)

# ================================================================ 异世界变体（与小树配色配套）

VARIANTS = dict(
    verdant=dict(
        label="苍翠禾草",
        blade=(0.31, 0.42, 0.20), blade2=(0.43, 0.47, 0.22),
        accent=(0.55, 0.48, 0.20), accent_p=0.06,
        shape=dict(),
    ),
    ember=dict(
        label="焰秋枯草",
        blade=(0.52, 0.33, 0.14), blade2=(0.74, 0.52, 0.22),
        accent=(0.72, 0.27, 0.13), accent_p=0.22,
        shape=dict(h_range=(0.45, 0.75), width=0.011,
                   bend=0.34, droop=0.22, sway=0.09,
                   twist=1.50, blade2_p=0.30, max_tilt=0.85),
    ),
    glowmoon=dict(
        label="蓝月光草",
        blade=(0.14, 0.33, 0.37), blade2=(0.20, 0.42, 0.44),
        accent=(0.30, 0.55, 0.55), accent_p=0.0,
        glow=dict(color=(0.45, 0.85, 1.00), n=7),
        shape=dict(h_range=(0.70, 1.00), width=0.009,
                   bend=0.12, droop=0.06, sway=0.03,
                   twist=0.50, max_tilt=0.55, blade2_p=0.15),
    ),
    amethyst=dict(
        label="紫晶草簇",
        blade=(0.26, 0.33, 0.29), blade2=(0.32, 0.37, 0.36),
        accent=(0.42, 0.33, 0.55), accent_p=0.12,
        crystals=dict(color=(0.42, 0.18, 0.72), n=4, glow=0.5),
        shape=dict(h_range=(0.35, 0.55), width=0.012,
                   bend=0.10, droop=0.05, twist=0.45,
                   max_tilt=0.75, blade2_p=0.18),
    ),
    blossom=dict(
        label="绯花草簇",
        blade=(0.33, 0.45, 0.24), blade2=(0.40, 0.48, 0.28),
        accent=(0.50, 0.42, 0.20), accent_p=0.05,
        flowers=dict(petal=(0.92, 0.50, 0.60), center=(0.96, 0.80, 0.42), n=5),
        shape=dict(h_range=(0.40, 0.65), width=0.012,
                   bend=0.18, droop=0.10, max_tilt=0.68,
                   blade2_p=0.20),
    ),
)

PARAMS = BASE_PARAMS

# ================================================================ 材质系统

# ================================================================ 色彩对比度增益

# 全局色彩对比度增益（提高素材色彩对比度 → 更清晰、更立体的设计）：
# 饱和度提升让不同材质/部位的颜色互相拉开，明度对比拉伸拉开亮暗层次。
# 近黑的描边色与近白的高光会自动收敛到端点，不破坏黑描边与发光高光。
COLOR_SAT_BOOST = 1.40      # 饱和度增益（1.0 = 不提升）
COLOR_VAL_CONTRAST = 1.22   # 明度对比拉伸倍数（1.0 = 不拉伸）
COLOR_VAL_PIVOT = 0.50      # 明度对比中轴（暗于此变暗、亮于此变亮）


def _srgb(c):
    c = min(1.0, max(0.0, c))
    return 12.92 * c if c <= 0.0031308 else 1.055 * c ** (1.0 / 2.4) - 0.055


def _lin(c):
    c = min(1.0, max(0.0, c))
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def boost_color(color):
    """提高色彩对比度：在 sRGB 感知域做饱和度增益 + 明度对比拉伸。

    Blender 的 Base Color 是线性值，直接在 HSV 上做增益会失真；
    这里先转到 sRGB 感知域处理、再转回线性。
    """
    r, g, b = _srgb(color[0]), _srgb(color[1]), _srgb(color[2])
    h, s, v = colorsys.rgb_to_hsv(r, g, b)
    s = min(1.0, s * COLOR_SAT_BOOST)
    v = min(1.0, max(0.0, COLOR_VAL_PIVOT + (v - COLOR_VAL_PIVOT)
                       * COLOR_VAL_CONTRAST))
    r, g, b = colorsys.hsv_to_rgb(h, s, v)
    a = color[3] if len(color) > 3 else 1.0
    return (_lin(r), _lin(g), _lin(b), a)


def make_mat(name, color, rough=0.85, emission=None, emission_strength=1.0):
    """Principled BSDF 纯色材质（Blender 原生节点，零外部依赖）。"""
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
    if emission is not None:
        bsdf.inputs["Emission Color"].default_value = boost_color(emission)
        bsdf.inputs["Emission Strength"].default_value = emission_strength
    return m


def _add_vcol_mul(mat):
    """叶片材质接入顶点色：Base Color = 本体色 × 顶点色 Col（导出为 glTF COLOR_0）。"""
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    base = tuple(bsdf.inputs["Base Color"].default_value)
    vc = nt.nodes.new("ShaderNodeVertexColor")
    vc.layer_name = "Col"
    mix = nt.nodes.new("ShaderNodeMixRGB")
    mix.blend_type = "MULTIPLY"
    mix.inputs[0].default_value = 1.0            # Fac = 1
    mix.inputs[1].default_value = base           # Color1 = 本体色
    nt.links.new(vc.outputs["Color"], mix.inputs[2])   # Color2 = 顶点色
    nt.links.new(mix.outputs[0], bsdf.inputs["Base Color"])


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


def build_materials(v):
    mats = dict(
        blade=make_mat("GC_Blade", v["blade"], 0.85),
        blade2=make_mat("GC_Blade2", v["blade2"], 0.85),
        ground=make_mat("GC_Ground", (0.36, 0.38, 0.25), 0.95),
    )
    if v.get("accent_p", 0) > 0:
        mats["accent"] = make_mat("GC_Accent", v["accent"], 0.8)
    # 叶片材质接入顶点色乘算（色彩噪声 → 导出为 glTF COLOR_0）
    for k in ("blade", "blade2", "accent"):
        if k in mats:
            _add_vcol_mul(mats[k])
    if v.get("glow"):
        c = v["glow"]["color"]
        # 自发光强度上限 1.0：>1 在 ACES 色调映射后必然洗成纯白（全库自发光审计结论）
        mats["glow"] = make_mat("GC_Glow", c, 0.5, emission=c, emission_strength=1.0)
    if v.get("crystals"):
        c = v["crystals"]["color"]
        gs = v["crystals"].get("glow", 1.2)
        mats["crystal"] = make_mat("GC_Crystal", c, 0.25, emission=c,
                                   emission_strength=gs)
    if v.get("flowers"):
        f = v["flowers"]
        mats["flower_p"] = make_mat("GC_FlowerP", f["petal"], 0.7)
        mats["flower_c"] = make_mat("GC_FlowerC", f["center"], 0.6)
    # 描边材质：纯黑 emission + 背面剔除，只渲染外层黑边
    outline = make_mat("GC_Outline", (0.02, 0.02, 0.02, 1.0), rough=1.0,
                       emission=(0.02, 0.02, 0.02, 1.0), emission_strength=1.0)
    outline.use_backface_culling = True
    mats["outline"] = outline
    return mats


# ================================================================ 场景清理

def clear_scene():
    for obj in list(bpy.data.objects):
        bpy.data.objects.remove(obj, do_unlink=True)
    for coll in (bpy.data.meshes, bpy.data.curves, bpy.data.materials,
                 bpy.data.lights, bpy.data.cameras):
        for block in list(coll):
            coll.remove(block)


# ================================================================ 批处理几何

class MeshBatch:
    """同材质几何合并：flush 时每材质只建 1 个对象。"""

    def __init__(self):
        self.groups = {}

    def add(self, mat, verts, faces, loc=(0.0, 0.0, 0.0),
            scale=(1.0, 1.0, 1.0), rz=0.0, colors=None):
        g = self.groups.setdefault(
            mat.name, {"mat": mat, "verts": [], "faces": [], "colors": []})
        off = len(g["verts"])
        c, s = math.cos(rz), math.sin(rz)
        for v in verts:
            x = v[0] * scale[0]
            y = v[1] * scale[1]
            z = v[2] * scale[2]
            if rz:
                x, y = x * c - y * s, x * s + y * c
            g["verts"].append((x + loc[0], y + loc[1], z + loc[2]))
        if colors is None:
            g["colors"].extend([(1.0, 1.0, 1.0, 1.0)] * len(verts))
        else:
            g["colors"].extend((col[0], col[1], col[2], 1.0) for col in colors)
        for f in faces:
            g["faces"].append(tuple(i + off for i in f))

    def flush(self):
        objs = []
        for key, g in self.groups.items():
            mesh = bpy.data.meshes.new("GC_M_" + key)
            mesh.from_pydata(g["verts"], [], g["faces"])
            mesh.update()
            # 顶点色层（色彩噪声）：POINT 域，与顶点一一对应；缺省全白＝无变化
            ca = mesh.color_attributes.new("Col", "FLOAT_COLOR", "POINT")
            for i, col in enumerate(g["colors"]):
                ca.data[i].color = col
            mesh.materials.append(g["mat"])
            obj = bpy.data.objects.new("GC_M_" + key, mesh)
            bpy.context.scene.collection.objects.link(obj)
            objs.append(obj)
        self.groups.clear()
        return objs


def add_inverted_hull(mesh_obj, outline_mat, width):
    """Inverted Hull 反壳描边：顶点沿法线外移 → 面绕序翻转 → 黑色材质。"""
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
    # 重建后补回顶点色层（色彩噪声）：本体顶点沿用原色，描边顶点给白
    ca = mesh.color_attributes.new("Col", "FLOAT_COLOR", "POINT")
    for i in range(len(all_verts)):
        ca.data[i].color = (prev_cols[i] if (prev_cols and i < n)
                            else (1.0, 1.0, 1.0, 1.0))
    mesh.materials.append(mesh_obj.data.materials[0] if mesh_obj.data.materials else None)
    mesh.materials.append(outline_mat)

    for i in range(len(faces), len(all_faces)):
        mesh.polygons[i].material_index = 1

    old = mesh_obj.data
    mesh_obj.data = mesh
    if old.users == 0:
        bpy.data.meshes.remove(old)
    return mesh_obj


# ================================================================ 基础几何（纯数据）

def octa_geo():
    """八面体（晶体/花芯/珠），法线朝外。"""
    verts = [(0, 0, 1), (1, 0, 0), (0, 1, 0), (-1, 0, 0), (0, -1, 0), (0, 0, -1)]
    faces = [(0, 1, 2), (0, 2, 3), (0, 3, 4), (0, 4, 1),
             (5, 2, 1), (5, 3, 2), (5, 4, 3), (5, 1, 4)]
    return verts, faces


def sphere_geo(lat=4, lon=6):
    """低模球（面绕序朝外）。

    绕序必须朝外：EEVEE 渲染会自动翻转背面法线，绕序朝内时预览看不出异常；
    但 Inverted Hull 是沿 bmesh 顶点法线外扩，绕序朝内会让描边壳缩进体内、
    描边彻底失效（道具窗口 2026-10-14 实证，见 SKILL.md 踩坑 #12）。
    """
    verts, faces = [], []
    for i in range(lat + 1):
        th = math.pi * i / lat
        for j in range(lon):
            ph = 2.0 * math.pi * j / lon
            verts.append((math.sin(th) * math.cos(ph),
                          math.sin(th) * math.sin(ph),
                          math.cos(th)))
    for i in range(lat):
        for j in range(lon):
            a = i * lon + j
            b = i * lon + (j + 1) % lon
            c = (i + 1) * lon + (j + 1) % lon
            d = (i + 1) * lon + j
            faces.append((a, d, c, b))
    return verts, faces


# ================================================================ 草叶 ribbon

def blade_width(t, width, p):
    """叶宽剖面：根→中段→梢。

    w_base>0 时启用新剖面（基部 42% 宽、t≈0.30 最宽、梢部收尖），
    比旧的纯 sin 剖面在中下段宽一圈 → 单叶投影面积大、远处不化线；
    w_base<=0 时保持旧公式（灌木/采集脚本共用，避免串改）。
    """
    wb = p.get("w_base", 0.0)
    if wb <= 0.0:
        return width * math.sin(math.pi * t) ** 0.6 * (1.0 - 0.15 * t)
    wp = p.get("w_peak", 0.30)
    if t <= wp:
        k = wb + (1.0 - wb) * (t / wp) ** 0.70
    else:
        k = 1.0 - ((t - wp) / (1.0 - wp)) ** 1.45
    return width * max(0.0, k)


def blade_geometry(rng, h, width, p):
    """单片草叶（局部坐标：弧弯沿 +X，长度沿 +Z）。

    平 ribbon 两列顶点，叶面法线沿长轴随 t 连续扭转（无硬折棱，
    避免描边壳在折棱处撕裂露黑）；基部/尖部单顶点锥形收口。
    返回 (verts, faces, path)；path 为中线上 t∈{0,.82,1} 的局部点，
    供挂载花/光珠使用。
    """
    n = p["segs"]
    bend = (p["bend"] + rng.uniform(-0.05, 0.05)) * h
    droop = p["droop"] * h
    sway = p["sway"] * h
    phase = rng.uniform(0.0, 6.283)
    twist = rng.uniform(-1.0, 1.0) * p["twist"]
    # 梢部第二段（3 段贝塞尔等效）：拐点后额外外翻 + 下垂，
    # 让叶梢真正"垂"下来而不是一根直斜片。
    knee = p.get("tip_knee", 1.0)
    tip_curl = p.get("tip_curl", 0.0) * h
    tip_drop = p.get("tip_drop", 0.0) * h

    centers = []
    for i in range(n + 1):
        t = i / n
        tt = max(0.0, (t - knee) / (1.0 - knee)) if knee < 1.0 else 0.0
        x = (bend * t ** 1.7 + sway * math.sin(t * math.pi * 1.8 + phase) * t
             + tip_curl * tt ** 1.8)
        z = h * t - droop * t ** 3 - tip_drop * tt ** 1.6
        centers.append(Vector((x, 0.0, z)))

    # 噪声点：沿叶中线施加 fBm 扰动（基部权重 0 保持扎根，向叶尖渐强），
    # 让每片叶子不再过于规整、更自然（顶点级噪声，可随 GLB 导出）
    amp = p.get("noise_amp", 0.0)
    if amp > 0.0:
        scale = p.get("noise_scale", 9.0)
        off = Vector((rng.uniform(0.0, 64.0), rng.uniform(0.0, 64.0),
                      rng.uniform(0.0, 64.0)))
        for i, c in enumerate(centers):
            t = i / n
            centers[i] = c + noise.noise_vector(c * scale + off) * (amp * t ** 0.9)

    def tangent(i):
        if i == 0:
            d = centers[1] - centers[0]
        elif i == n:
            d = centers[n] - centers[n - 1]
        else:
            d = centers[i + 1] - centers[i - 1]
        return d.normalized()

    y_axis = Vector((0.0, 1.0, 0.0))
    verts = []
    rows = []
    for i, c in enumerate(centers):
        t = i / n
        if i == 0 or i == n:
            rows.append((len(verts),))
            verts.append(tuple(c))
            continue
        # 叶面法线：Y 绕切线滚转 phi；宽度轴 S = N × T
        tv = tangent(i)
        phi = twist * t
        nv = y_axis * math.cos(phi) + tv.cross(y_axis) * math.sin(phi)
        sv = nv.cross(tv)
        w = blade_width(t, width, p)
        iL, iR = len(verts), len(verts) + 1
        verts.append(tuple(c - sv * w))
        verts.append(tuple(c + sv * w))
        rows.append((iL, iR))

    faces = []
    for i in range(n):
        if i == 0:
            b = rows[0][0]
            l1, r1 = rows[1]
            faces.append((b, l1, r1))
        elif i == n - 1:
            l0, r0 = rows[n - 1]
            tip = rows[n][0]
            faces.append((l0, tip, r0))
        else:
            l0, r0 = rows[i]
            l1, r1 = rows[i + 1]
            faces += [(l0, l1, r1), (l0, r1, r0)]

    path = {t: tuple(centers[min(n, int(round(t * n)))]) for t in (0.82, 1.0)}
    return verts, faces, path


def transform_points(verts, tilt, azimuth):
    """先绕 Y 轴外倾 tilt，再绕 Z 轴转方位角 azimuth。"""
    ca, sa = math.cos(azimuth), math.sin(azimuth)
    ct, st = math.cos(tilt), math.sin(tilt)
    out = []
    for x, y, z in verts:
        x1 = x * ct + z * st
        z1 = -x * st + z * ct
        out.append((x1 * ca - y * sa, x1 * sa + y * ca, z1))
    return out


# ================================================================ 花 / 光珠 / 晶体

_OCTA = octa_geo()
_PETAL = sphere_geo(lat=2, lon=6)   # 圆润低模瓣片
_FLOWER_C = sphere_geo(lat=2, lon=5)  # 圆钝花芯（避免尖刺穿帮）


def add_flower(mesh, mats, loc, rng, scale=1.0):
    """五瓣杯状小花：圆钝扁球瓣从花芯外展微扬（任意角度都有体积感）。"""
    s = rng.uniform(0.026, 0.038) * scale
    mesh.add(mats["flower_c"], _FLOWER_C[0], _FLOWER_C[1],
             loc=(loc[0], loc[1], loc[2] + s * 0.15),
             scale=(s * 0.52, s * 0.52, s * 0.40))
    lift = rng.uniform(0.32, 0.55)          # 花瓣上扬角
    spin = rng.uniform(0.0, 6.283)
    v0, f0 = _PETAL
    for k in range(5):
        a = spin + 2.0 * math.pi * k / 5 + rng.uniform(-0.08, 0.08)
        ms = (Matrix.Rotation(a, 4, 'Z') @ Matrix.Rotation(-lift, 4, 'Y')
              @ Matrix.Scale(s * 1.05, 4, (1, 0, 0))
              @ Matrix.Scale(s * 0.80, 4, (0, 1, 0))
              @ Matrix.Scale(s * 0.26, 4, (0, 0, 1)))
        off = Vector((math.cos(a), math.sin(a), 0.0)) * (s * 0.42)
        off.z = s * 0.12
        tv = [tuple(ms @ Vector(vx) + Vector(loc) + off) for vx in v0]
        mesh.add(mats["flower_p"], tv, f0)


def add_glow_bead(mesh, mats, loc, rng, scale=1.0):
    """发光叶尖珠（小巧露珠感）。"""
    s = rng.uniform(0.022, 0.032) * scale
    mesh.add(mats["glow"], *sphere_geo(lat=4, lon=6), loc=loc,
             scale=(s, s, s))


def add_crystal_cluster(mesh, mats, loc, rng):
    """小晶簇：1 主 1~2 副竖直八面体，尺度压到草间点缀级别。"""
    s0 = rng.uniform(0.022, 0.040)
    mesh.add(mats["crystal"], _OCTA[0], _OCTA[1], loc=loc,
             scale=(s0, s0, s0 * rng.uniform(2.0, 3.0)),
             rz=rng.uniform(0, 6.283))
    for _ in range(rng.randint(0, 2)):
        s = s0 * rng.uniform(0.40, 0.65)
        a = rng.uniform(0, 6.283)
        d = s0 * rng.uniform(0.7, 1.3)
        loc_s = (loc[0] + math.cos(a) * d,
                 loc[1] + math.sin(a) * d,
                 s)
        mesh.add(mats["crystal"], _OCTA[0], _OCTA[1], loc=loc_s,
                 scale=(s, s, s * rng.uniform(1.6, 2.4)),
                 rz=rng.uniform(0, 6.283))


# ================================================================ 草簇构建

def blade_colors(verts, rng, p):
    """顶点级色彩噪声：单叶基础色调抖动 + 沿叶身 fBm 亮度扰动（倍数色）。

    ao_base>0 时额外叠加「假 AO」：贴地部分顶点色压暗到 ao_base，
    向上 ao_h 米内线性回升 —— 纯几何信息载体（顶点色），
    不新增三角就让远距离草团在底部实起来（不再是均匀亮的细线）。
    返回与 verts 顶点一一对齐的 RGBA 列表；全体关闭时返回 None（走默认白）。"""
    amp = p.get("color_noise_amp", 0.0)
    scale = p.get("color_noise_scale", 12.0)
    jit = p.get("color_jitter", 0.0)
    ao_b = p.get("ao_base", 0.0)
    ao_h = max(1e-6, p.get("ao_h", 0.22))
    if amp <= 0.0 and jit <= 0.0 and ao_b <= 0.0:
        return None
    tb = (1.0 + rng.uniform(-jit, jit), 1.0 + rng.uniform(-jit, jit),
          1.0 + rng.uniform(-jit, jit))         # 单叶整体色调微差
    off = Vector((rng.uniform(0.0, 64.0), rng.uniform(0.0, 64.0),
                  rng.uniform(0.0, 64.0)))
    out = []
    for x, y, z in verts:
        nv = 1.0 + amp * noise.noise_vector(Vector((x, y, z)) * scale + off).x
        if ao_b > 0.0:
            nv *= 1.0 - (1.0 - ao_b) * max(0.0, 1.0 - z / ao_h)
        out.append((max(0.0, tb[0] * nv), max(0.0, tb[1] * nv),
                    max(0.0, tb[2] * nv), 1.0))
    return out


def build_tuft(rng, mats, mesh, v, p):
    n = rng.randint(*p["n_blades"])
    h_lo, h_hi = p["h_range"]
    hosts = []   # 内层直叶的挂载点（花/光珠）

    # ① 分蘖：先定 5~9 个分蘖基（方位 / 半径 / 抽出倾角 10~25°），
    #    叶片按分蘖轮转分配 —— 同一分蘖的叶片同基点、同大方向扇形抽出，
    #    整体成"脚盘宽、梢部散"的团，而不是从一个点放射的细线束。
    nt = rng.randint(*p["tiller_n"])
    tillers = []
    for k in range(nt):
        ta = 2.0 * math.pi * k / nt + rng.uniform(-0.35, 0.35)
        td = p["tiller_spread"] * (0.12 + 0.88 * rng.random() ** 0.7)
        ttl = rng.uniform(*p["tiller_tilt"])
        tillers.append([ta, td, ttl, 0])

    for i in range(n):
        ti = i % nt
        ta, td, ttl, cnt = tillers[ti]
        tillers[ti][3] = cnt + 1
        ang = ta + rng.uniform(-0.75, 0.75)      # 分蘖内小角度扇开
        layer = rng.random() ** 1.2
        tilt = (ttl * rng.uniform(0.55, 1.05)    # 分蘖抽出倾角主导
                + p["max_tilt"] * 0.85 * layer ** 1.5
                + rng.uniform(-0.05, 0.05))
        tilt = max(0.05, min(tilt, 1.45))
        # 同一分蘖内第 1 片最高、后续叶依次变矮（叶鞘出叶高度递增）
        h = (rng.uniform(h_lo, h_hi) * (1.0 - p["h_falloff"] * layer)
             * rng.uniform(0.9, 1.1) * max(0.82, 1.0 - 0.05 * cnt))
        w0 = p["width"] * rng.uniform(0.80, 1.25)

        bp = p
        laid = rng.random() < p.get("laid_p", 0.0)
        if laid:
            # ④ 随机倒伏：近乎平铺的叶，去掉梢部下垂免得扎进地面，
            #    把脚盘轮廓压宽（远距离单丛不再是"一根竖线"）
            bp = dict(p, droop=0.035, tip_drop=0.0, tip_curl=0.05,
                      bend=0.06, sway=0.03)
            tilt = rng.uniform(1.30, 1.50)
            h *= rng.uniform(0.75, 0.95)

        # 叶基落在分蘖基点（同分蘖共用基点），并下沉埋地遮住汇聚黑块
        base = (math.cos(ta) * td, math.sin(ta) * td,
                (0.010 if laid else 0.0) - rng.random() * p["base_sink"])

        verts, faces, path = blade_geometry(rng, h, w0, bp)
        verts = transform_points(verts, tilt, ang)
        verts = [(x + base[0], y + base[1], z + base[2]) for x, y, z in verts]
        mesh.add(_pick_blade_mat(rng, mats, p), verts, faces,
                 colors=blade_colors(verts, rng, bp))

        if layer < 0.45 and tilt < 0.55:
            upper = transform_points([path[0.82]], tilt, ang)[0]
            tip = transform_points([path[1.0]], tilt, ang)[0]
            hosts.append(((upper[0] + base[0], upper[1] + base[1],
                           upper[2] + base[2]),
                          (tip[0] + base[0], tip[1] + base[1],
                           tip[2] + base[2])))

    # 花朵：开在内层直叶上部（高度在 0.7~1.0 段随机，避免齐平）
    if v.get("flowers"):
        nf = min(v["flowers"]["n"], len(hosts))
        for upper, tip in rng.sample(hosts, nf) if hosts else []:
            tt = rng.uniform(0.0, 1.0)
            loc = (upper[0] * (1 - tt) + tip[0] * tt + rng.uniform(-0.015, 0.015),
                   upper[1] * (1 - tt) + tip[1] * tt + rng.uniform(-0.015, 0.015),
                   upper[2] * (1 - tt) + tip[2] * tt + rng.uniform(0.01, 0.03))
            add_flower(mesh, mats, loc, rng)

    # 发光珠：挂在内层直叶尖
    if v.get("glow"):
        ng = min(v["glow"]["n"], len(hosts))
        for _upper, tip in rng.sample(hosts, ng) if hosts else []:
            add_glow_bead(mesh, mats, tip, rng)

    # 晶簇：嵌在草脚叶隙间
    if v.get("crystals"):
        for _ in range(v["crystals"]["n"]):
            a = rng.uniform(0, 6.283)
            d = rng.uniform(0.01, 0.10)
            add_crystal_cluster(mesh, mats,
                                (math.cos(a) * d, math.sin(a) * d, 0.02), rng)


def _pick_blade_mat(rng, mats, p):
    roll = rng.random()
    if roll < p.get("accent_p", 0.0) and "accent" in mats:
        return mats["accent"]
    if roll < p.get("accent_p", 0.0) + p["blade2_p"]:
        return mats["blade2"]
    return mats["blade"]


# ================================================================ 地面 / 相机 / 灯光

def add_ground(mats, mesh, radius):
    """大扁圆盘（仅预览用，导出时删除）。"""
    r, h = radius, 0.3
    verts, faces = [], []
    nn = 48
    for i in range(nn):
        a = 2.0 * math.pi * i / nn
        verts.append((math.cos(a) * r, math.sin(a) * r, 0.0))
        verts.append((math.cos(a) * r, math.sin(a) * r, -h))
    verts.append((0, 0, 0.0))
    verts.append((0, 0, -h))
    top_c, bot_c = 2 * nn, 2 * nn + 1
    for i in range(nn):
        j = (i + 1) % nn
        a0, b0 = 2 * i, 2 * i + 1
        a1, b1 = 2 * j, 2 * j + 1
        faces.append((top_c, a0, a1))
        faces.append((bot_c, b1, b0))
        faces.append((a0, b0, b1, a1))
    mesh.add(mats["ground"], verts, faces)


def setup_camera_lights(bbox_z, span_xy):
    cam_data = bpy.data.cameras.new("GC_Cam")
    cam_data.lens = 50.0
    cam_data.clip_start = 0.03
    cam_data.clip_end = 100.0
    cam = bpy.data.objects.new("GC_Cam", cam_data)
    bpy.context.scene.collection.objects.link(cam)
    dist = max(span_xy, bbox_z) * 1.7 + 0.5
    a = math.radians(20.0)
    cam.location = (math.cos(a) * dist, math.sin(a) * dist, bbox_z * 0.62 + 0.12)
    target = Vector((0.0, 0.0, bbox_z * 0.42))
    dirv = target - cam.location
    cam.rotation_euler = dirv.to_track_quat('-Z', 'Y').to_euler()
    bpy.context.scene.camera = cam

    sun_data = bpy.data.lights.new("GC_Sun", type="SUN")
    sun_data.energy = 4.2
    sun_data.color = (1.0, 0.92, 0.78)
    sun = bpy.data.objects.new("GC_Sun", sun_data)
    sun.rotation_euler = (math.radians(32), 0.0, math.radians(35))
    bpy.context.scene.collection.objects.link(sun)

    fill_data = bpy.data.lights.new("GC_Fill", type="SUN")
    fill_data.energy = 1.2
    fill_data.color = (0.65, 0.78, 1.0)
    fill = bpy.data.objects.new("GC_Fill", fill_data)
    fill.rotation_euler = (math.radians(50), 0.0, math.radians(-145))
    bpy.context.scene.collection.objects.link(fill)

    w = bpy.context.scene.world
    if w is None:
        w = bpy.data.worlds.new("GC_World")
        bpy.context.scene.world = w
    w.use_nodes = True
    nt = w.node_tree
    bg = nt.nodes.get("Background")
    tex = nt.nodes.new("ShaderNodeTexGradient")
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.elements[0].position = 0.0
    ramp.color_ramp.elements[0].color = (0.42, 0.58, 0.82, 1.0)
    ramp.color_ramp.elements[1].position = 1.0
    ramp.color_ramp.elements[1].color = (0.88, 0.84, 0.78, 1.0)
    nt.links.new(tex.outputs["Color"], ramp.inputs["Fac"])
    nt.links.new(ramp.outputs["Color"], bg.inputs[0])
    bg.inputs[1].default_value = 1.0
    mapping = nt.nodes.new("ShaderNodeMapping")
    coord = nt.nodes.new("ShaderNodeTexCoord")
    nt.links.new(coord.outputs["Generated"], mapping.inputs["Vector"])
    nt.links.new(mapping.outputs["Vector"], tex.inputs["Vector"])


def render_preview(path, res=(640, 720)):
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    sc = bpy.context.scene
    engines = [i.identifier for i in
               bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items]
    sc.render.engine = ("BLENDER_EEVEE_NEXT" if "BLENDER_EEVEE_NEXT" in engines
                        else "BLENDER_EEVEE")
    try:
        sc.eevee.use_gtao = True
        sc.eevee.gtao_distance = 1.0
    except Exception:
        pass
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)


# ================================================================ 主流程

def build_grass(seed, variant_key, render_path=None, export_path=None):
    """生成一丛草。返回统计 dict。"""
    global PARAMS
    v = VARIANTS[variant_key]
    p = copy.deepcopy(BASE_PARAMS)
    p.update({k: v[k] for k in ("blade2_p", "accent_p") if k in v})
    p.update(v["shape"])   # shape 优先级最高
    PARAMS = p

    t0 = time.time()
    rng = random.Random(seed)
    print(f"[game_grass] variant={variant_key}({v['label']}) seed={seed}")

    clear_scene()
    mats = build_materials(v)
    mesh = MeshBatch()
    build_tuft(rng, mats, mesh, v, p)

    # 反壳描边（叶/花加黑边；发光珠与水晶保持无描边，与树资产一致）
    for obj in mesh.flush():
        key = obj.data.materials[0].name if obj.data.materials else ""
        if key in ("GC_Blade", "GC_Blade2", "GC_Accent"):
            add_inverted_hull(obj, mats["outline"], p["outline_blade"])
        elif key in ("GC_FlowerP", "GC_FlowerC"):
            add_inverted_hull(obj, mats["outline"], p["outline_deco"])

    # 量尺寸（跳过地面）
    minx = miny = minz = 1e9
    maxx = maxy = maxz = -1e9
    n_vert = 0
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH" or "GC_Ground" in obj.name:
            continue
        obj.data.update()
        n_vert += len(obj.data.vertices)
        for vtx in obj.data.vertices:
            co = vtx.co
            minx = min(minx, co.x); maxx = max(maxx, co.x)
            miny = min(miny, co.y); maxy = max(maxy, co.y)
            minz = min(minz, co.z); maxz = max(maxz, co.z)

    span = max(maxx - minx, maxy - miny)
    print(f"[game_grass] verts={n_vert} "
          f"size: h={maxz:.2f}m span={span:.2f}m")

    if render_path:
        add_ground(mats, mesh, max(span * 0.9, 1.2) + 5.0)
        ground_objs = [o for o in mesh.flush() if "GC_Ground" in o.name]
        setup_camera_lights(maxz, span)
        render_preview(render_path)
        print(f"[game_grass] rendered {render_path}")
        for obj in ground_objs:
            bpy.data.objects.remove(obj, do_unlink=True)

    if export_path:
        for obj in list(bpy.context.scene.objects):
            if obj.type in ("CAMERA", "LIGHT") or "GC_Ground" in obj.name:
                bpy.data.objects.remove(obj, do_unlink=True)
        os.makedirs(os.path.dirname(os.path.abspath(export_path)), exist_ok=True)
        flatten_vcol_for_export()
        bpy.ops.export_scene.gltf(
            filepath=export_path, export_format="GLB",
            export_apply=True, use_selection=False)
        print(f"[game_grass] exported {export_path}")

    print(f"[game_grass] done in {time.time() - t0:.1f}s")
    return dict(variant=variant_key, seed=seed, h=round(maxz, 2),
                span=round(span, 2), verts=n_vert)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    seed = 1
    variant = None
    do_all = False
    render_path = None
    export_path = None
    outdir = None
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg == "--all":
            do_all = True
            i += 1
        elif arg == "--variant" and i + 1 < len(argv):
            variant = argv[i + 1]
            if variant not in VARIANTS:
                print(f"[game_grass] unknown --variant {variant!r}; "
                      f"legal variants = {sorted(VARIANTS)}", file=sys.stderr)
                raise SystemExit(64)
            i += 2
        elif arg == "--render" and i + 1 < len(argv):
            render_path = argv[i + 1]
            i += 2
        elif arg == "--export" and i + 1 < len(argv):
            export_path = argv[i + 1]
            i += 2
        elif arg == "--outdir" and i + 1 < len(argv):
            outdir = argv[i + 1]
            i += 2
        elif arg == "--seed" and i + 1 < len(argv):
            seed = int(argv[i + 1])
            i += 2
        else:
            seed = int(arg)
            i += 1

    script_dir = os.path.dirname(os.path.abspath(__file__))
    if outdir is None:
        outdir = os.path.normpath(os.path.join(script_dir, "..", "previews"))

    if do_all:
        keys = list(VARIANTS.keys())
        if variant and variant in VARIANTS:
            keys = [variant]
        results = []
        for k, key in enumerate(keys):
            results.append(build_grass(
                seed + k * 101, key,
                render_path=os.path.join(outdir, f"grass_{key}.png")))
        print("\n[game_grass] ===== 批量结果 =====")
        for r in results:
            print(f"  {VARIANTS[r['variant']]['label']:<6} "
                  f"seed={r['seed']:<5} h={r['h']}m span={r['span']}m "
                  f"verts={r['verts']}")
    else:
        if variant is None or variant not in VARIANTS:
            variant = "verdant"
        build_grass(seed, variant, render_path=render_path,
                    export_path=export_path)


if __name__ == "__main__":
    main()
